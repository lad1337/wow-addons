-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
---------------------------------------------------------------------------
-- Sharing network: two hidden channels. Main carries prices (older versions
-- use it too); backup carries status ("N") and takes over prices if main
-- fails for us or 3+ players report it failing ("X"). 2.7.5+ listens on both.
---------------------------------------------------------------------------
local _, MR = ...
local Share = MR.Share
local Net = {}
MR.Net = Net

Net.MAIN = { "AmtPriceNetQx", "AmtPriceNetQy", "AmtPriceNetQz" } -- must match Share.lua; older versions use these
Net.BACKUP = { "AmtPriceNetBx", "AmtPriceNetBy", "AmtPriceNetBz" }
Net.PASSWORD = "amtprice1"
Net.STATUS_EVERY = 5 * 60
Net.STATUS_JITTER = 60
Net.STATUS_PER_PEER = 6     -- seconds per player; keeps it ~10 statuses/min network-wide
Net.STATUS_GAP = 60
Net.REPORT_FOR = 15 * 60
Net.CONFIRM = 3             -- reports needed before everyone moves off main
Net.RECHECK = 10 * 60
Net.HOME_EVERY = 15 * 60    -- on a fallback name, retry the first this often
Net.HOME_SOON = 2 * 60      -- ...or this soon if someone says it works
Net.JOIN_WAIT = 3           -- seconds, times the try count
Net.JOIN_TRIES = 4
Net.NOSLOT_RETRY = 30 * 60
Net.HOME_CHECK = 5 * 60
Net.HOME_BLOCK = 30 * 60
Net.TICK = 30
Net.SETTLE_WAIT = 2 * 60    -- a gap in the channel numbers can last forever (Community channels)

Net.peers = {}    -- sender -> last status
Net.reports = {}  -- sender -> { at, which ("m"/"b"), idx, code }
Net.heardOn = { main = {}, backup = {} }
Net.log = {}
Net.stats = { statusSent = 0, statusHeard = 0, reportsSent = 0, reportsHeard = 0, switches = 0, homeTries = 0, probes = 0 }
Net.dataOn = "main"

local bk = { index = 0, tries = 0 }
Net.bk = bk
local main = { lastProbe = 0 }
Net.main = main

local function now() return time() end
local function clock() return GetTime() end
local function b36(n) return Share._b36(n) end
local function n36(s) return Share._n36(s) end

function Net:Note(fmt, ...)
    local ok, text = pcall(string.format, fmt, ...)
    self.log[#self.log + 1] = { at = now(), text = ok and text or fmt }
    while #self.log > 40 do table.remove(self.log, 1) end
end

function Net:Enabled()
    local s = MR.db and MR.db.settings
    return s and s.share == "realm" and Share:ChannelAllowed() and not Share.receiveOnly and true or false
end

---------------------------------------------------------------------------
-- The backup channel
---------------------------------------------------------------------------
local function bkRefresh()
    if not bk.name then bk.id = nil return nil end
    local was = bk.id
    bk.id = Share._liveNumber(bk.name)
    if not bk.id and Share._keepNumber(was, bk.proofAt) then
        bk.id = was -- lookup failed but messages still get through
        if not bk.stickyAt or now() - bk.stickyAt > 600 then
            bk.stickyAt = now()
            Net:Note("backup channel %s: the game's lookup failed (%s), but messages work there: staying in it",
                bk.name, Share.lookupWhy or "?")
        end
    end
    if was and not bk.id and not bk.joiningAt then
        Net:Note("backup channel %s: not in it any more (%s)", bk.name, Share.lookupWhy or "?")
    end
    return bk.id
end
function Net:BackupID() return bkRefresh() end

function Net:IsBackupName(s)
    return type(s) == "string" and not MR.IsSecret(s) and s:find("AmtPriceNetB", 1, true) ~= nil
end
function Net:IsMainName(s)
    return type(s) == "string" and not MR.IsSecret(s) and s:find("AmtPriceNetQ", 1, true) ~= nil
end

-- sameName: retry the current name instead of moving down the list.
function Net:JoinBackup(sameName)
    if not self:Enabled() then return end
    if bk.noSlotAt and now() - bk.noSlotAt < Net.NOSLOT_RETRY then return end
    if bkRefresh() then return end
    if not sameName or bk.index == 0 then
        bk.index = bk.index + 1
        bk.tries, bk.refused = 0, 0
    end
    local name = Net.BACKUP[bk.index]
    if not name then
        bk.index, bk.name, bk.joiningAt = 0, nil, nil
        bk.retryAt = now() + Net.RECHECK
        self:Note("couldn't join a backup channel; trying again in 10 minutes")
        return
    end
    bk.name, bk.joiningAt = name, now()
    bk.tries = bk.tries + 1
    local join = JoinTemporaryChannel or JoinChannelByName
    if join then pcall(join, name, Net.PASSWORD) end
    C_Timer.After(Net.JOIN_WAIT * bk.tries, function()
        if bk.name ~= name then return end
        if bkRefresh() then
            bk.refused = 0
            if bk.joiningAt then
                bk.joiningAt = nil
                if Share._hideChannel then Share._hideChannel(name) end
                Net:Note("joined the backup channel (%s)", name)
                Net:StatusSoon()
            end
        elseif bk.tries < Net.JOIN_TRIES and (bk.refused or 0) < 2 then
            Net:JoinBackup(true) -- same name, so players don't drift apart
        else
            if (bk.refused or 0) >= 2 then Net:Note("the backup name %s is taken; moving to the next", name) end
            bk.name = nil
            Net:JoinBackup()
        end
    end)
end

function Net:RejoinBackup()
    if not self:Enabled() then return end
    local t = clock()
    if bk.rejoinAt and t - bk.rejoinAt < 10 then return end
    bk.rejoinAt = t
    if bkRefresh() then return end
    if bk.joiningAt and now() - bk.joiningAt < 30 then return end
    bk.tries, bk.refused = 0, 0
    self:Note("rejoining the backup channel")
    self:JoinBackup(bk.index > 0)
end

function Net:LeaveBackup()
    if bk.name and LeaveChannelByName then
        bk.leavingAt = clock()
        pcall(LeaveChannelByName, bk.name)
    end
    bk.name, bk.id, bk.joiningAt = nil, nil, nil
end

-- Backup-channel notices, forwarded by Share.lua.
function Net:OnNotice(kind, name, num)
    if kind == "BANNED" then
        if bk.name and name:find(bk.name, 1, true) then
            self:Note("banned from the backup name %s; moving to the next", bk.name)
            self:LeaveBackup()
            self:JoinBackup()
        end
    elseif kind == "WRONG_PASSWORD" then
        -- Same rule as the main channel (Share.Refused): only our own join,
        -- still waiting, counts; two refusals and the join timer moves on.
        if bk.name and bk.joiningAt and name:find(bk.name, 1, true) then
            bk.refused = (bk.refused or 0) + 1
        else
            self:Note("a join without our password was refused (%s); staying put", name)
            if not (bk.name and name:find(bk.name, 1, true)) and Share.Forget then
                bk.leavingAt = clock()
                Share.Forget(name)
            end
        end
    elseif kind == "YOU_JOINED" or kind == "YOU_CHANGED" then
        bkRefresh() -- don't trust the notice's number
        if bk.name and Share._hideChannel then Share._hideChannel(bk.name) end
    elseif kind == "YOU_LEFT" or kind == "SUSPENDED" then
        if bk.leavingAt and clock() - bk.leavingAt < 5 then return end
        bk.id, bk.proofAt, bk.workedAt = nil, nil, nil
        self:Note("the game took us out of the backup channel; rejoining")
        C_Timer.After(3, function() Net:RejoinBackup() end)
    end
end

-- "Too many channels" (game cap is 10, General/Trade included).
-- True if it hit our backup join.
function Net:NoSlots()
    if bk.joiningAt then
        bk.noSlotAt = now()
        bk.name, bk.id, bk.joiningAt = nil, nil, nil
        bk.index = math.max(0, bk.index - 1)
        self:Note("your chat channel slots are full: no backup channel (tries again in 30 minutes)")
        return true
    end
    return false
end

---------------------------------------------------------------------------
-- Channel state letters: o working, j joining, f failing, x not allowed,
-- - not in it.
---------------------------------------------------------------------------
-- Working = a message sent or heard there recently. A failed lookup or one
-- refusal doesn't count against it.
Net.WORKING_FOR = 5 * 60
function Net:Worked(which)
    local at = which == "backup" and bk.workedAt or Share.mainWorkedAt
    return at ~= nil and now() - at < Net.WORKING_FOR
end

function Net:MainState()
    local s = MR.db and MR.db.settings
    if not (s and s.share == "realm") then return "-" end
    if not Share:ChannelAllowed() then return "x" end
    if main.failingAt then return "f" end
    local name, id = Share._channel()
    if id or self:Worked("main") then return "o" end
    if name then return "j" end
    return "-"
end

function Net:BackupState()
    if not Share:ChannelAllowed() then return "x" end
    if bk.failingAt then return "f" end
    if bkRefresh() or (bk.index > 0 and self:Worked("backup")) then return "o" end
    if bk.name then return "j" end
    return "-"
end


-- A report only counts from someone who was there when we logged in or
-- has been around a while; a few fresh characters can't move everyone.
Net.TRUST_AFTER = 10 * 60
function Net:Trusted(sender, at)
    local first = self.firstHeard[sender]
    if not first then return false end
    if self.startAt and first - self.startAt < Net.JOIN_QUIET then return true end
    return (at or now()) - first >= Net.TRUST_AFTER
end

-- Distinct players saying channel which/idx fails. A later "o" status
-- cancels their report.
function Net:Votes(which, idx)
    local t, who, n = now(), {}, 0
    for s, r in pairs(self.reports) do
        if t - r.at < Net.REPORT_FOR and r.which == which and r.idx == idx and self:Trusted(s, r.at) then
            local p = self.peers[s]
            local fine = p and p.at >= r.at and p[which] == "o" and p[which .. "i"] == idx
            if not fine then who[s] = true end
        end
    end
    for s, p in pairs(self.peers) do
        if t - p.at < Net.REPORT_FOR and p[which] == "f" and p[which .. "i"] == idx and self:Trusted(s, p.at) then who[s] = true end
    end
    for _ in pairs(who) do n = n + 1 end
    return n
end

function Net:MainDown()
    if main.failingAt then return true, "it keeps failing for you" end
    local idx = Share._mainIndex()
    if idx and idx > 0 and self:Votes("m", idx) >= Net.CONFIRM then
        return true, string.format("%d players report it failing", self:Votes("m", idx))
    end
    return false
end

-- Returns channel number, "main"|"backup".
function Net:DataChannel(reply)
    local mid = Share._refreshMain()
    if reply and mid and not main.failingAt then return mid, "main" end
    local down, why = self:MainDown()
    if mid and not down then
        if self.dataOn ~= "main" then
            self.dataOn = "main"
            self.stats.switches = self.stats.switches + 1
            self:Note("prices are back on the main channel")
            self:StatusSoon()
        end
        return mid, "main"
    end
    if down then
        local bid = bkRefresh()
        if bid and not bk.failingAt then
            if self.dataOn ~= "backup" then
                self.dataOn = "backup"
                self.stats.switches = self.stats.switches + 1
                self:Note("prices moved to the backup channel: the main channel %s", why or "isn't working")
                self:StatusSoon()
            end
            return bid, "backup"
        end
        if mid and not main.failingAt then return mid, "main" end -- no backup to move to
    end
    return nil
end

---------------------------------------------------------------------------
-- Channel refused us again right after a rejoin
---------------------------------------------------------------------------
-- True when the backup can carry prices.
function Net:MainFailed(code)
    if not main.failingAt then
        main.failingAt = now()
        main.lastProbe = now()
        self:Note("the main channel keeps refusing messages (game code %s); trying it again every 10 minutes", tostring(code))
        self:SendReport("m", Share._mainIndex() or 0, code)
        self:StatusSoon()
    end
    return bkRefresh() ~= nil and not bk.failingAt
end

function Net:BackupFailed(code)
    if not bk.failingAt then
        bk.failingAt = now()
        bk.lastProbe = now()
        self:Note("the backup channel keeps refusing messages (game code %s); trying it again every 10 minutes", tostring(code))
        self:SendReport("b", bk.index, code)
    end
end

function Net:ProbeResult(which, ok)
    local c = which == "backup" and bk or main
    if ok then
        if c.failingAt then
            c.failingAt = nil
            self:Note("the %s channel works again", which)
            self:StatusSoon()
        end
    else
        c.lastProbe = now()
        self:Note("the %s channel still isn't working; next try in 10 minutes", which)
    end
end

---------------------------------------------------------------------------
-- Messages: status ("N") and channel reports ("X")
---------------------------------------------------------------------------
local function header(kind) return kind .. Share.VERSION .. "," .. Share._tag() .. "," .. Share._newRid() .. "," end

function Net:StatusBody()
    local st, lc = Share.stats, Share.lastCode
    local m = MR.market
    local full = m and m.lastFull and math.max(0, math.floor((now() - m.lastFull) / 60)) or nil
    local items, G = 0, MR.Guard
    local ok, cov = pcall(Share.Coverage, Share)
    if ok and type(cov) == "table" then items = cov.total or 0 end
    local f = {
        tostring(MR.version or "?"),
        self:MainState(), b36(Share._mainIndex() or 0),
        self:BackupState(), b36(bk.index or 0),
        self.dataOn == "backup" and "b" or "m",
        lc and lc.code and b36(lc.code) or "",
        lc and lc.at and b36(math.max(0, now() - lc.at)) or "",
        b36(st.throttled or 0), b36(st.refused or 0), b36(st.rejoins or 0),
        full and b36(full) or "",
        b36(items), b36(#Share._queue),
        b36(G and G:CoolMinutes() or 0), b36(G and G:BlockedCount() or 0), b36(self:UpdatedLastHour()),
    }
    return table.concat(f, ":")
end

-- Prices we took from other players, by minute, for the last hour.
Net.updated = {}
function Net:Updated()
    local m = math.floor(time() / 60)
    self.updated[m] = (self.updated[m] or 0) + 1
end
function Net:UpdatedLastHour()
    local m, n = math.floor(time() / 60), 0
    for k, v in pairs(self.updated) do
        if m - k < 60 then n = n + v else self.updated[k] = nil end
    end
    return n
end

local function parseStatus(body)
    local f = {}
    for v in (body .. ":"):gmatch("([^:]*):") do f[#f + 1] = v end
    if #f < 6 then return nil end
    local function num(i) local v = f[i] if v and v ~= "" then return n36(v) end end
    return {
        ver = f[1], m = f[2], mi = num(3), b = f[4], bi = num(5), d = f[6],
        code = num(7), codeAgo = num(8), throttled = num(9), refused = num(10), rejoins = num(11),
        fullAgo = num(12), items = num(13), backlog = num(14),
        cool = num(15), blocked = num(16), updatedHour = num(17),
    }
end
Net._parseStatus = parseStatus

-- probe: "main"/"backup" to send on a failing channel as a test.
function Net:SendStatus(probe)
    if not self:Enabled() or Share._paused() then return false end
    local chan = probe
    if not chan then
        if bkRefresh() and not bk.failingAt then chan = "backup"
        elseif Share._refreshMain() and not main.failingAt then chan = "main"
        else return false end
    end
    local ok = Share._enqueue({ text = header("N") .. self:StatusBody(), dist = "CHANNEL", target = 0,
        chan = chan, status = true, probe = probe and true or nil })
    if ok then
        self.statusAt = now()
        self.stats.statusSent = self.stats.statusSent + 1
        if probe then self.stats.probes = self.stats.probes + 1 end
    end
    return ok
end

function Net:StatusSoon()
    local t = now()
    if self.soonAt and t - self.soonAt < Net.STATUS_GAP then return end
    self.soonAt = t
    C_Timer.After(5 + math.random() * 10, function() pcall(Net.SendStatus, Net) end)
end

-- Sent on the other channel. Body: which:idx:code (base 36).
function Net:SendReport(which, idx, code)
    if not self:Enabled() then return end
    local chan
    if which == "m" then
        if not (bkRefresh() and not bk.failingAt) then return end
        chan = "backup"
    else
        if not (Share._refreshMain() and not main.failingAt) then return end
        chan = "main"
    end
    local text = header("X") .. which .. ":" .. b36(idx or 0) .. ":" .. b36(tonumber(code) or 0)
    if Share._enqueue({ text = text, dist = "CHANNEL", target = 0, chan = chan, status = true }) then
        self.stats.reportsSent = self.stats.reportsSent + 1
    end
end

function Net:PeerCount(window)
    local t, n = now(), 0
    for _, p in pairs(self.peers) do if t - p.at < (window or Net.REPORT_FOR) then n = n + 1 end end
    return n
end

function Net:ScheduleStatus(first)
    local base = math.max(Net.STATUS_EVERY, self:PeerCount() * Net.STATUS_PER_PEER)
    local wait = first and (60 + math.random() * base) or (base + math.random() * Net.STATUS_JITTER)
    C_Timer.After(wait, function()
        if not Net.statusAt or now() - Net.statusAt >= Net.STATUS_EVERY * 0.8 then pcall(Net.SendStatus, Net) end
        Net:ScheduleStatus()
    end)
end

-- Called before Share's market check: channels are shared across markets.
function Net:OnMessage(kind, sender, body)
    if type(body) ~= "string" then return end
    if kind == "N" then
        local p = parseStatus(body)
        if not p then return end
        p.at = now()
        self.peers[sender] = p
        self.stats.statusHeard = self.stats.statusHeard + 1
        self:Activity(sender, "N")
        self:CheckHome()
    elseif kind == "X" then
        local which, idx, code = body:match("^([mb]):(%w+):(%w+)")
        if not which then return end
        idx, code = n36(idx), n36(code)
        local before = which == "m" and self:Votes("m", idx) or 0
        self.reports[sender] = { at = now(), which = which, idx = idx, code = code }
        self.stats.reportsHeard = self.stats.reportsHeard + 1
        self:Note("%s reports the %s channel failing (game code %s)", Net.FakeName(sender),
            which == "m" and "main" or "backup", tostring(code))
        if which == "m" and before < Net.CONFIRM and self:Votes("m", idx) >= Net.CONFIRM and idx == Share._mainIndex() then
            self:Note("%d players report the main channel failing: prices move to the backup", Net.CONFIRM)
        end
    end
end

function Net:ChannelOf(localID, target, name)
    local which
    if type(localID) == "number" and localID > 0 and not MR.IsSecret(localID) then
        local _, mid = Share._channel()
        if localID == mid then which = "main" elseif localID == bk.id then which = "backup" end
    end
    if not which then
        for _, s in ipairs({ target, name }) do
            if self:IsBackupName(s) then which = "backup" break end
            if self:IsMainName(s) then which = "main" break end
        end
    end
    return which
end

-- Any message heard also proves we're still in that channel.
function Net:Heard(sender, localID, target, name)
    local which = self:ChannelOf(localID, target, name)
    if which then
        self.heardOn[which][sender] = now()
        Share._proof(which)
    end
end

function Net:HeardCount(which, window)
    local t, n = now(), 0
    for _, at in pairs(self.heardOn[which]) do if t - at < (window or Net.REPORT_FOR) then n = n + 1 end end
    return n
end

---------------------------------------------------------------------------
-- Keeping everyone together on the first names
---------------------------------------------------------------------------
function Net:PeerOnLower(which, idx)
    local t, n = now(), 0
    for _, p in pairs(self.peers) do
        if t - p.at < Net.REPORT_FOR and p[which] == "o" and p[which .. "i"] and p[which .. "i"] > 0
            and p[which .. "i"] < idx then
            n = n + 1
        end
    end
    return n
end

-- Older versions send no status and only change names on login, so
-- leaving them on main cuts them off.
Net.OLD_WINDOW = 30 * 60
function Net:OlderOnMain()
    local t, n = now(), 0
    for s, at in pairs(self.heardOn.main) do
        local p = self.peers[s]
        if t - at < Net.OLD_WINDOW and not (p and t - p.at < Net.OLD_WINDOW) then n = n + 1 end
    end
    return n
end

function Net:CheckHome()
    if not self:Enabled() then return end
    local t = now()
    local mi = Share._mainIndex()
    local _, mid = Share._channel()
    -- Went home to an empty channel: rejoin the crowd on the later name.
    if mi == 1 and mid and Share.wentHomeAt and t - Share.wentHomeAt > Net.HOME_CHECK
        and self:HeardCount("main", Net.HOME_CHECK) == 0 then
        local best, bestN = nil, 0
        local counts = {}
        for _, p in pairs(self.peers) do
            if t - p.at < Net.REPORT_FOR and p.m == "o" and p.mi and p.mi > 1 then
                counts[p.mi] = (counts[p.mi] or 0) + 1
                if counts[p.mi] > bestN then best, bestN = p.mi, counts[p.mi] end
            end
        end
        Share.wentHomeAt = nil
        if best then
            Share.firstTakenAt = t
            self:Note("nobody on the first main name; back to name %d with the others", best)
            Share:GoTo(best)
            return
        end
    end
    if mi and Share.firstTakenAt and t - Share.firstTakenAt < Net.HOME_BLOCK and self:PeerOnLower("m", mi) == 0 then mi = nil end
    if mi and mi > 1 and mid then
        main.homeAt = main.homeAt or t
        local lower = self:PeerOnLower("m", mi)
        local wait = lower > 0 and Net.HOME_SOON or Net.HOME_EVERY
        -- Don't strand older clients unless most have already moved.
        if self:OlderOnMain() > 0 and lower < Net.CONFIRM then
            main.homeAt = t
        elseif t - main.homeAt >= wait then
            main.homeAt = t
            self.stats.homeTries = self.stats.homeTries + 1
            self:Note("on fallback main name %s: trying the first name again", Net.MAIN[mi] or "?")
            Share:GoHome()
        end
    elseif mi == 1 then
        main.homeAt = nil
    end
    if bk.index > 1 and bkRefresh() then
        bk.homeAt = bk.homeAt or t
        local wait = self:PeerOnLower("b", bk.index) > 0 and Net.HOME_SOON or Net.HOME_EVERY
        if t - bk.homeAt >= wait then
            bk.homeAt = t
            self.stats.homeTries = self.stats.homeTries + 1
            self:Note("on fallback backup name %s: trying the first name again", bk.name or "?")
            self:LeaveBackup()
            bk.index = 0
            self:JoinBackup()
        end
    elseif bk.index == 1 then
        bk.homeAt = nil
    end
end

function Net:Tick()
    if not self:Enabled() then return end
    local t = now()
    local mname, mid = Share._channel()
    if not bk.name and not bk.joiningAt and (not bk.retryAt or t >= bk.retryAt) and Share.applied
        and (mid or not mname) then
        local settled = self:ChannelsSettled()
        if settled then
            bk.unsettledAt = nil
        else
            bk.unsettledAt = bk.unsettledAt or t
            if t - bk.unsettledAt >= Net.SETTLE_WAIT then
                settled = true
                self:Note("your chat channel numbers skip one; joining the backup channel anyway")
            end
        end
        if settled then
            bk.retryAt = nil
            self:JoinBackup(bk.index > 0)
        end
    end
    if main.failingAt and t - main.lastProbe >= Net.RECHECK then
        main.lastProbe = t
        self:Note("trying the main channel again")
        Share:Rejoin(true, "trying a failing channel again")
        C_Timer.After(8, function() pcall(Net.SendStatus, Net, "main") end)
    end
    if bk.failingAt and t - (bk.lastProbe or 0) >= Net.RECHECK then
        bk.lastProbe = t
        self:Note("trying the backup channel again")
        self:LeaveBackup()
        C_Timer.After(2, function() Net:JoinBackup(true) end)
        C_Timer.After(10, function() pcall(Net.SendStatus, Net, "backup") end)
    end
    self:CheckHome()
    -- No periodic rejoin; only a failed send triggers one.
    for s, p in pairs(self.peers) do if t - p.at > 3600 then self.peers[s] = nil end end
    for s, r in pairs(self.reports) do if t - r.at > 3600 then self.reports[s] = nil end end
    for _, list in pairs(self.heardOn) do
        for s, at in pairs(list) do if t - at > 3600 then list[s] = nil end end
    end
end

-- Wait for General/Trade etc. first, or our channel number can shift.
function Net:ChannelsSettled()
    if not GetChannelList then return true end
    local ok, a = pcall(function() return { GetChannelList() } end)
    if not ok or type(a) ~= "table" or #a == 0 then return false end
    local want = 1
    for i = 1, #a, 3 do
        local id = a[i]
        if MR.IsSecret(id) or type(id) ~= "number" then return true end
        if id ~= want then return false end
        want = want + 1
    end
    return true
end

---------------------------------------------------------------------------
-- Reports for /amt share and AMT Monitor
---------------------------------------------------------------------------
local STATE_TEXT = { o = "working", j = "joining", f = "not working right now (tried every 10 min)", x = "not allowed", ["-"] = "not joined" }
Net.STATE_TEXT = STATE_TEXT

function Net:Summary()
    local mname = Share._channel()
    return {
        main = { name = mname, state = self:MainState(), idx = Share._mainIndex(), heard = self:HeardCount("main"),
            votes = (Share._mainIndex() or 0) > 0 and self:Votes("m", Share._mainIndex()) or 0 },
        backup = { name = bk.name, state = self:BackupState(), idx = bk.index, heard = self:HeardCount("backup"),
            votes = bk.index > 0 and self:Votes("b", bk.index) or 0 },
        dataOn = self.dataOn,
        statusFrom = self:PeerCount(),
        stats = self.stats,
        log = self.log,
        guard = MR.Guard and { cool = MR.Guard:CoolMinutes(), blocked = MR.Guard:BlockedCount(),
            stats = MR.Guard.stats, load = MR.Guard:Load() },
        updatedHour = self:UpdatedLastHour(),
    }
end

-- "Cooling off 4 min, ignoring 2 players", or nil when there's nothing to say.
function Net:GuardText()
    local G = MR.Guard
    if not G then return nil end
    local cool, blocked = G:CoolMinutes(), G:BlockedCount()
    local parts = {}
    if cool > 0 then parts[#parts + 1] = string.format("cooling off %d min (the channel is busy)", cool) end
    if blocked > 0 then parts[#parts + 1] = string.format("ignoring %d player%s", blocked, blocked == 1 and "" or "s") end
    if #parts == 0 then return nil end
    local text = table.concat(parts, ", ")
    return text:sub(1, 1):upper() .. text:sub(2)
end

function Net:ReportLines()
    local s = self:Summary()
    local out = {}
    out[#out + 1] = string.format("Main channel: %s%s  -  backup channel: %s%s",
        STATE_TEXT[s.main.state] or "?", s.main.name and (" (" .. s.main.name .. ")") or "",
        STATE_TEXT[s.backup.state] or "?", s.backup.name and (" (" .. s.backup.name .. ")") or "")
    out[#out + 1] = string.format("Prices go on the %s channel  -  players heard (15 min): %d on main, %d on backup  -  status from %d",
        s.dataOn, s.main.heard, s.backup.heard, s.statusFrom)
    if s.main.votes > 0 or s.backup.votes > 0 then
        out[#out + 1] = string.format("Players reporting trouble: main %d, backup %d (%d needed to move prices)",
            s.main.votes, s.backup.votes, Net.CONFIRM)
    end
    out[#out + 1] = string.format("Prices updated from other players in the last hour: %d", s.updatedHour)
    if s.guard then
        out[#out + 1] = string.format("Channel traffic: %d AMT messages a minute (busy above %d)%s", s.guard.load,
            MR.Guard.BUSY_PER_MIN, self:GuardText() and ("  -  " .. self:GuardText()) or "")
        for _, b in pairs(MR.db and MR.db.netBlocked or {}) do
            if type(b) == "table" and time() - (b.at or 0) <= MR.Guard.BLOCK_FOR then
                out[#out + 1] = string.format("  ignoring %s: %s (%s)", Net.FakeName(b.name or "?"), b.why or "?", date("%b %d", b.at))
            end
        end
    end
    if #self.log > 0 then
        out[#out + 1] = "Latest network events:"
        for i = math.max(1, #self.log - 9), #self.log do
            local e = self.log[i]
            out[#out + 1] = "  " .. date("%H:%M:%S", e.at) .. "  " .. e.text
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Network map activity. Built from traffic we get anyway; sends nothing.
---------------------------------------------------------------------------
Net.act = {}        -- sender -> { at, kind = "scan"/"live"/"status"/"ask" }
Net.feed = {}
Net.FEED_KEEP = 60 -- enough to fill the map's feed box at any window size
Net.ACTIVE_FOR = 30 * 60
Net.QUIET_AFTER = 10 * 60 -- shown dimmed after this
Net.DOING_HOLD = 120      -- seconds an activity label lingers
Net.minutes = {}    -- per-minute update counts, last hour
Net.updatedSeen = 0  -- so the first minute after login counts

local function shortName(sender)
    return (tostring(sender or "?"):match("^[^-]+")) or "?"
end
Net.ShortName = shortName

-- The map never shows real names. Fake ones last one session, are never
-- sent or saved, and never match a real name we've seen.
Net.fake, Net.fakeUsed = {}, {}
local FAKE_A = { "Ar", "Bel", "Bram", "Cael", "Cor", "Dar", "Dun", "Eir", "El", "Fal", "Fen", "Gal",
    "Gor", "Hal", "Ith", "Jor", "Kal", "Lor", "Mor", "Nim", "Or", "Pel", "Quel", "Ren", "Sar", "Syl",
    "Thal", "Tor", "Ul", "Val", "Wyn", "Zan", "Bal", "Bri", "Dra", "Ely", "Gar", "Har", "Ivo",
    "Kel", "Lan", "Mal", "Nor", "Os", "Sel", "Tam", "Ves", "Yor" }
local FAKE_B = { "", "", "", "a", "e", "i", "o", "an", "en", "il", "or" }
local FAKE_C = { "dor", "wen", "ric", "mar", "is", "eth", "ion", "ra", "dan", "mir", "gar", "las",
    "nor", "wyn", "rik", "del", "bek", "tha", "ros", "ven", "thas", "lyn", "dris", "mond", "rin",
    "wick", "dell", "stan", "vir", "zar", "brin", "kas", "lo", "mere", "tus" }
-- Syllables can run together into these.
local FAKE_BLOCK = { "ass", "sex", "fag", "cum", "tit", "nig", "rap", "dick", "cock", "shit", "fuck",
    "porn", "anal", "nazi", "slut", "whore", "piss", "twat", "cunt", "homo", "gay", "kill", "die",
    "poo", "pee", "butt", "boob", "hoe", "hore", "bitch", "hell", "turd", "fart", "nude", "lust",
    "jew", "kike", "coon", "dyke", "wank", "pus", "tard", "vag", "clit", "isis", "kkk" }
local function blocked(p)
    for _, b in ipairs(FAKE_BLOCK) do if p:find(b, 1, true) then return true end end
    return false
end
local function plain(s) return (tostring(s or ""):match("^[^-]+") or ""):gsub("%s", ""):lower() end
local function fakeWord()
    return FAKE_A[math.random(#FAKE_A)] .. FAKE_B[math.random(#FAKE_B)] .. FAKE_C[math.random(#FAKE_C)]
end
local function isReal(p)
    if p == plain(UnitName and UnitName("player")) then return true end
    for s in pairs(Net.act) do if plain(s) == p then return true end end
    for s in pairs(Net.peers) do if plain(s) == p then return true end end
    for s in pairs(Share.peers or {}) do if plain(s) == p then return true end end
    return false
end
function Net.FakeName(sender)
    if type(sender) ~= "string" then return "A player" end
    local f = Net.fake[sender]
    if f then return f end
    for _ = 1, 40 do
        local name = MR.isForever and (fakeWord() .. " " .. fakeWord()) or fakeWord()
        local p = plain(name)
        if not Net.fakeUsed[p] and not blocked(p) and not isReal(p) then
            f = name
            break
        end
    end
    f = f or ("Player " .. (#Net.fakeList + 1))
    Net.fake[sender], Net.fakeUsed[plain(f)] = f, true
    Net.fakeList[#Net.fakeList + 1] = f
    return f
end
Net.fakeList = {}

-- Map counters: local, this session only.
Net.fromPeer = {}     -- sender -> prices of theirs we took
Net.asksFrom = {}
Net.answeredFor = {}
Net.answerTimes = {}  -- seconds, heard to answered
Net.ANSWER_KEEP = 20
Net.askRids = { ids = {}, n = 0 }
Net.answeredRids = { ids = {}, n = 0 }
Net.firstHeard = {}
Net.JOIN_QUIET = 120  -- no "joined" lines this soon after login
Net.startAt = nil

-- Shown locally only, never sent.
function Net.MyName()
    local n = UnitName and UnitName("player")
    return (type(n) == "string" and n ~= "") and n or "You"
end

-- Repeats within 30s collapse into one counted line.
function Net:Feed(who, text, kind, mine)
    local t = now()
    local last = self.feed[#self.feed]
    if last and last.who == who and last.text == text and t - last.at < 30 then
        last.at, last.n = t, (last.n or 1) + 1
    else
        self.feed[#self.feed + 1] = { at = t, who = who, text = text, kind = kind, n = 1, mine = mine }
        while #self.feed > Net.FEED_KEEP do table.remove(self.feed, 1) end
    end
end

-- Marks rid seen. Set resets at 300 to stay small.
local function ridSeen(set, rid)
    if type(rid) ~= "string" then return false end
    if set.ids[rid] then return true end
    if set.n >= 300 then set.ids, set.n = {}, 0 end
    set.ids[rid] = true
    set.n = set.n + 1
    return false
end

-- "25m", "10h", "2d"
function Net.AgeText(ts)
    local d = math.max(0, now() - (ts or 0))
    if d < 3600 then return math.max(1, math.floor(d / 60)) .. "m" end
    if d < 86400 then return math.floor(d / 3600) .. "h" end
    return math.floor(d / 86400) .. "d"
end

-- Scan rids: "s<minute>X..." or "p<minute>X...Y<request>" (minute in base 36).
function Net.ScanTime(rid)
    local m = type(rid) == "string" and rid:match("^[sp]([0-9a-z]+)X")
    m = m and #m <= 6 and tonumber(m, 36)
    if not m or m * 60 > now() + 300 then return nil end
    return m * 60
end

-- Sending a scan that isn't their own? Only sure once their status, heard
-- after that scan, gives a different time for their own last scan.
function Net.PassingOn(sender, scanTs)
    local st = sender and scanTs and Net.peers[sender]
    if not (st and st.fullAgo and st.at and st.at >= scanTs) then return false end
    return math.abs((st.at - st.fullAgo * 60) - scanTs) > 600
end

-- to: who asked, for answers. "s" rids are a broadcast scan, "p" a scan
-- sent for someone's request.
function Net:Activity(sender, kind, rid, to)
    if type(sender) ~= "string" then return end
    local t = now()
    local k, text, scanTs
    if kind == "A" and type(rid) == "string" and rid:match("^[sp][0-9a-z]+X") then
        k = "scan"
        scanTs = Net.ScanTime(rid)
        local age = scanTs and (" (" .. Net.AgeText(scanTs) .. " old)") or ""
        local whom
        if rid:sub(1, 1) == "p" then
            local req = rid:match("Y([0-9a-z]+)Z?$")
            local asker = req and Share.askedBy and Share.askedBy[req]
            whom = asker and Net.FakeName(asker)
                or (req and Share.IsMyRequest and Share.IsMyRequest(req) and "you") or nil
            text = "is sending a Full Scan" .. age .. (whom and (" to " .. whom) or "")
        else
            text = "is streaming a Full Scan" .. age
        end
        if Net.PassingOn(sender, scanTs) then
            text = "is passing on a scan" .. age .. (whom and (" to " .. whom) or "")
        end
    elseif kind == "F" then
        k, text = "scan", "finished a Full Scan"
    elseif (kind == "A" or kind == "M" or kind == "D") and type(to) == "string" and to ~= sender then
        k, text = "live", "answered " .. Net.FakeName(to)
    elseif kind == "A" or kind == "M" or kind == "D" then
        k, text = "live", "shared price updates"
    elseif kind == "N" then
        k, text = "status", "sent network status"
    elseif kind == "Q" or kind == "B" or kind == "R" or kind == "L" or kind == "H" then
        k, text = "ask", "asked for prices"
        if not ridSeen(self.askRids, rid) then self.asksFrom[sender] = (self.asksFrom[sender] or 0) + 1 end
    else
        k = "status"
    end
    local a = self.act[sender]
    if not a then a = {} self.act[sender] = a end
    a.at = t
    -- Asks and statuses don't overwrite scan/live.
    if k == "scan" or k == "live" or k == a.kind or not a.kind or t - (a.kindAt or 0) > 120 then
        a.kind, a.kindAt = k, t
    end
    if scanTs then a.scanTs = scanTs end
    local who = Net.FakeName(sender)
    if MR.db then MR.db.netLast = { n = who, at = t, f = 1 } end
    -- Right after login everyone is "new"; skip the joined line then.
    local joined = false
    if not self.firstHeard[sender] then
        self.firstHeard[sender] = t
        if self.startAt and t - self.startAt >= Net.JOIN_QUIET then
            joined = true
            a.joinedAt = t
            self:Feed(who, "joined the network", "status")
        end
    end
    if text then self:Feed(who, text, k) end
    MR:Fire("NET_ACTIVITY", sender, k, to ~= sender and to or nil)
    if joined then MR:Fire("NET_JOINED", sender) end
end

MR:RegisterCallback("NET_PRICES", function(sender, n)
    if type(sender) == "string" and type(n) == "number" and n > 0 then
        Net.fromPeer[sender] = (Net.fromPeer[sender] or 0) + n
    end
end)

MR:RegisterCallback("NET_SENT", function(sk, scan)
    if sk == "F" then
        Net:Feed(Net.MyName(), "finished a Full Scan", "scan", true)
    elseif scan then
        Net:Feed(Net.MyName(), "is streaming a Full Scan", "scan", true)
    else
        Net:Feed(Net.MyName(), "shared price updates", "live", true)
    end
end)
MR:RegisterCallback("NET_ASKED", function()
    Net:Feed(Net.MyName(), "asked for prices", "ask", true)
end)
-- Once per request.
MR:RegisterCallback("NET_SENT_TO", function(asker, rid)
    if type(asker) ~= "string" or ridSeen(Net.answeredRids, rid) then return end
    Net.answeredFor[asker] = (Net.answeredFor[asker] or 0) + 1
    local heard = type(rid) == "string" and Share.askHeardAt and Share.askHeardAt[rid]
    local took
    if heard then
        took = math.max(0, GetTime() - heard)
        local list = Net.answerTimes
        list[#list + 1] = took
        while #list > Net.ANSWER_KEEP do table.remove(list, 1) end
    end
    Net:Feed(Net.MyName(), "answered " .. Net.FakeName(asker) .. (took and string.format(" in %.1f s", took) or ""), "live", true)
end)

function Net:AnswerTime()
    local list = self.answerTimes
    if #list == 0 then return nil end
    local s = 0
    for _, v in ipairs(list) do s = s + v end
    return s / #list
end

-- Players for the map, sorted by fake name.
function Net:Active()
    local t, list = now(), {}
    for s, a in pairs(self.act) do
        if t - a.at < Net.ACTIVE_FOR then
            local kind = a.kind
            if kind ~= "status" and t - (a.kindAt or 0) > Net.DOING_HOLD then kind = "status" end
            list[#list + 1] = { sender = s, name = Net.FakeName(s), at = a.at, kind = kind,
                scanTs = kind == "scan" and a.scanTs or nil, quiet = t - a.at >= Net.QUIET_AFTER }
        end
    end
    table.sort(list, function(x, y) return x.name < y.name end)
    return list
end

-- Runs once a minute.
function Net:SampleMinute()
    local u = Share.stats.updated or 0
    if self.updatedSeen then
        self.minutes[#self.minutes + 1] = math.max(0, u - self.updatedSeen)
        while #self.minutes > 60 do table.remove(self.minutes, 1) end
    end
    self.updatedSeen = u
    local t = now()
    for s, a in pairs(self.act) do if t - a.at > 3600 then self.act[s] = nil end end
end
function Net:PricesLastHour()
    local n = 0
    for _, v in ipairs(self.minutes) do n = n + v end
    return n + math.max(0, (Share.stats.updated or 0) - (self.updatedSeen or Share.stats.updated or 0))
end

-- "ok" green, "wait" amber, "bad" red, "off" grey.
function Net:Light()
    local s = MR.db and MR.db.settings
    local m = s and s.share or "off"
    if m == "off" then return "off", "Price sharing is off" end
    if Share.receiveOnly then return "wait", "Receiving only (trial or veteran account)" end
    if m == "guild" then return "wait", "Sharing with your guild only" end
    local st = self:MainState()
    if st == "o" then
        if self.dataOn == "backup" then return "wait", "Prices are on the backup channel for now" end
        local guard = self:GuardText()
        if MR.Guard and MR.Guard:Cooling() then return "wait", "Sharing slowly: " .. guard:sub(1, 1):lower() .. guard:sub(2) end
        return "ok", "Sharing with your guild and realm" .. (guard and (" - " .. guard:sub(1, 1):lower() .. guard:sub(2)) or "")
    end
    if st == "j" then return "wait", "Joining the sharing channel..." end
    if st == "x" then return "bad", "The game doesn't allow channel sharing - guild only" end
    if st == "f" then
        -- Still sharing via backup or guild, so amber.
        if self.dataOn == "backup" and self:BackupState() == "o" then
            return "wait", "Prices are going through the backup channel for now"
        end
        if IsInGuild and IsInGuild() then
            return "wait", "The sharing channels aren't working right now - sharing with your guild"
        end
        return "bad", "The sharing channels aren't working right now - trying again every 10 minutes"
    end
    return "wait", "Not in the sharing channel yet"
end

MR:RegisterCallback("MARKET_READY", function()
    Net.startAt = Net.startAt or now()
    C_Timer.NewTicker(60, function() pcall(Net.SampleMinute, Net) end)
    C_Timer.NewTicker(Net.TICK, function() pcall(Net.Tick, Net) end)
    C_Timer.After(30, function() Net:ScheduleStatus(true) end)
end)
