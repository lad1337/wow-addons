-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Channel safety.
--   Load: every AMT message on the channel counts (any realm, faction or
--     version), ours included. Over BUSY_PER_MIN only urgent messages and
--     price streams go, over FULL_PER_MIN nothing but our status does.
--   Cool-off: the game saying "too fast" a few times, the channel being
--     throttled (code 8 or its notice) pauses all but urgent messages.
--   Takeover: someone changing the password, moderating, or kicking and
--     banning players moves us to the next channel name, and their addon
--     messages are ignored for a week. Nothing is ever done to them.
--   Asks: each player gets a few answered requests a minute.
--   Prices: someone whose shared prices keep disagreeing with our own
--     scans is ignored for a week too.
-- Urgent: answers for an item someone is looking at, listings answers,
-- requests our player asked for by hand, and the network status.
local MR = AdvancedMarketTool
local Guard = { stats = { paused = 0, cools = 0, takeovers = 0, blocked = 0 } }
MR.Guard = Guard

Guard.BUSY_PER_MIN = 400   -- a login rush of a few hundred players reaches this
Guard.FULL_PER_MIN = 800   -- even urgent messages wait
Guard.COOL_THROTTLES = 3
Guard.COOL_WINDOW = 300
Guard.COOL_FIRST = 300
Guard.COOL_MAX = 1800
Guard.COOL_RESET = 3600
Guard.KICKS_TO_MOVE = 3
Guard.KICK_WINDOW = 600
Guard.BLOCK_FOR = 7 * 86400
Guard.ASKS_PER_MIN = 10     -- requests answered per player; a flood beyond this is ignored
Guard.PRICE_OFF = 2         -- shared price this many times above or below our scan
Guard.PRICE_STRIKES = 8     -- ...this often, and in at least half the checks
Guard.PRICE_WITHIN = 3600   -- only compare scans this close together

-- AMT messages on the channel, one slot per second of the last minute, so
-- counting costs the same however busy it gets.
local heard, heardAt = {}, {}
local throttles = {}  -- GetTime() of each "too fast" from the game
local kicks = {}      -- channel name -> times other players were kicked or banned
Guard.coolUntil = 0

local function clock() return GetTime() end

function Guard:Heard()
    local sec = math.floor(clock())
    local i = sec % 60 + 1
    if heardAt[i] ~= sec then heardAt[i], heard[i] = sec, 0 end
    heard[i] = heard[i] + 1
end

function Guard:Load()
    local sec, n = math.floor(clock()), 0
    for i = 1, 60 do
        local at = heardAt[i]
        if at and sec - at < 60 then n = n + heard[i] end
    end
    return n
end

function Guard:Cooling() return clock() < self.coolUntil end
function Guard:CoolMinutes()
    local left = self.coolUntil - clock()
    return left > 0 and math.ceil(left / 60) or 0
end

function Guard:StartCool(why)
    local t = clock()
    local len = Guard.COOL_FIRST
    if self.coolLen and self.coolAt and t - self.coolAt < Guard.COOL_RESET then
        len = math.min(Guard.COOL_MAX, self.coolLen * 2)
    end
    self.coolLen, self.coolAt = len, t
    self.coolUntil = math.max(self.coolUntil, t + len)
    self.stats.cools = self.stats.cools + 1
    if MR.Net then MR.Net:Note("cooling off for %d min: %s", math.floor(len / 60), why) end
end

function Guard:Throttled()
    local t = clock()
    local keep = {}
    for _, at in ipairs(throttles) do if t - at < Guard.COOL_WINDOW then keep[#keep + 1] = at end end
    keep[#keep + 1] = t
    throttles = keep
    if #throttles >= Guard.COOL_THROTTLES and not self:Cooling() then
        throttles = {}
        self:StartCool("the game said we were sending too fast")
    end
end

function Guard.Urgent(item)
    return item.priority or item.status or item.answers ~= nil or (item.job ~= nil and item.job.single == true)
end

-- May this queued message go on the channel now? Price streams keep going
-- when the channel is only busy: holding them makes everyone ask instead.
-- A held message tries again after a random wait, so a crowd doesn't
-- release everything in the same second.
function Guard:MayChannel(item)
    if not item or item.dist ~= "CHANNEL" then return true end
    local t = clock()
    if item.guardWait and t < item.guardWait then return false end
    local ok
    if item.status then
        ok = not self:Cooling()
    else
        local load = self:Load()
        local stream = item.job ~= nil and item.job.sweep ~= nil
        ok = load <= Guard.FULL_PER_MIN and (Guard.Urgent(item)
            or (not self:Cooling() and (stream or load <= Guard.BUSY_PER_MIN)))
    end
    if ok then
        item.guardWait = nil
        return true
    end
    if not item.guardHeld then
        item.guardHeld = true
        self.stats.paused = self.stats.paused + 1
    end
    if Guard.Urgent(item) then
        item.guardWait = t + 1 + math.random() * 2
    else
        item.guardWait = t + 5 + math.random() * 55
    end
    return false
end

-- Each player's requests draw on a small allowance (ASKS_PER_MIN, refilling
-- each minute), so one player can't make everyone answer non-stop.
local askers, askersN = {}, 0
function Guard:AskAllowed(sender)
    if type(sender) ~= "string" then return false end
    local t = clock()
    local a = askers[sender]
    if not a then
        if askersN > 500 then
            for name, e in pairs(askers) do
                if t - e.at > 600 then askers[name] = nil askersN = askersN - 1 end
            end
        end
        a = { left = Guard.ASKS_PER_MIN, at = t }
        askers[sender] = a
        askersN = askersN + 1
    end
    a.left = math.min(Guard.ASKS_PER_MIN, a.left + (t - a.at) * Guard.ASKS_PER_MIN / 60)
    a.at = t
    if a.left < 1 then
        if not a.noted then
            a.noted = true
            self.stats.askFlood = (self.stats.askFlood or 0) + 1
            if MR.Net then MR.Net:Note("%s is asking very often: some requests not answered", MR.Net.FakeName(sender)) end
        end
        return false
    end
    a.left = a.left - 1
    a.noted = nil
    return true
end

---------------------------------------------------------------------------
-- Blocked players: their addon messages are ignored. Only players the
-- game itself reports changing or policing our channel end up here.
---------------------------------------------------------------------------
local function blockList()
    if not MR.db then return nil end
    MR.db.netBlocked = MR.db.netBlocked or {}
    return MR.db.netBlocked
end

local function key(name)
    if type(name) ~= "string" or name == "" or MR.IsSecret(name) then return nil end
    return name:gsub("%s", ""):lower()
end

function Guard:Block(name, why)
    local list, k = blockList(), key(name)
    if not list or not k then return end
    if not list[k] then self.stats.blocked = self.stats.blocked + 1 end
    list[k] = { why = why, at = time(), name = name }
    if MR.Net then MR.Net:Note("ignoring %s: %s", MR.Net.FakeName(name), why) end
end

function Guard:Blocked(name)
    local list, k = blockList(), key(name)
    if not list or not k then return false end
    local b = list[k]
    if not b and not k:find("-", 1, true) then
        -- The same player can arrive with or without the realm.
        for other, e in pairs(list) do
            if other:match("^[^-]+") == k then b = e break end
        end
    end
    if not b then return false end
    if time() - (b.at or 0) > Guard.BLOCK_FOR then
        list[k] = nil
        return false
    end
    return true
end

function Guard:BlockedCount()
    local list, n = blockList(), 0
    if not list then return 0 end
    for _, b in pairs(list) do
        if type(b) == "table" and time() - (b.at or 0) <= Guard.BLOCK_FOR then n = n + 1 end
    end
    return n
end

function Guard:Prune()
    local list = blockList()
    if not list then return end
    for k, b in pairs(list) do
        if type(b) ~= "table" or time() - (b.at or 0) > Guard.BLOCK_FOR then list[k] = nil end
    end
end

---------------------------------------------------------------------------
-- Shared prices vs our own scans
---------------------------------------------------------------------------
local sharedBy, sharedN, checks = {}, 0, {}

-- A price we took from someone else.
function Guard:Shared(id, sender, m, ts)
    if not id or type(sender) ~= "string" or not m or m <= 0 then return end
    if not sharedBy[id] then
        if sharedN >= 5000 then sharedBy, sharedN = {}, 0 end
        sharedN = sharedN + 1
    end
    sharedBy[id] = { s = sender, m = m, ts = ts }
end

-- Our own scan priced the item: was the last shared price close?
function Guard:OwnPrice(id, m, ts)
    local e = sharedBy[id]
    if not e then return end
    sharedBy[id], sharedN = nil, sharedN - 1
    if not m or m <= 0 or math.abs((ts or 0) - (e.ts or 0)) > Guard.PRICE_WITHIN then return end
    local c = checks[e.s]
    if not c then c = { n = 0, off = 0 } checks[e.s] = c end
    c.n = c.n + 1
    if m > e.m * Guard.PRICE_OFF or m < e.m / Guard.PRICE_OFF then c.off = c.off + 1 end
    if c.off >= Guard.PRICE_STRIKES and c.off * 2 >= c.n and not self:Blocked(e.s) then
        self:Block(e.s, "prices didn't match the auction house")
    end
end

---------------------------------------------------------------------------
-- Channel notices about other players (CHAT_MSG_CHANNEL_NOTICE_USER):
-- kind, the player who did it, and who it was done to.
---------------------------------------------------------------------------
local TAKEOVER = { PASSWORD_CHANGED = "changed the channel password", MODERATION_ON = "turned on moderation" }
local POLICING = { PLAYER_KICKED = "kicked a player", PLAYER_BANNED = "banned a player" }

local function moveOn(chanName, why)
    Guard.stats.takeovers = Guard.stats.takeovers + 1
    kicks[chanName] = nil
    if MR.Net and MR.Net:IsBackupName(chanName) then
        MR.Net:Note("leaving backup channel: %s", why)
        MR.Net:LeaveBackup()
        MR.Net:JoinBackup()
    elseif MR.Share and MR.Share.MoveOn then
        MR.Share:MoveOn(why, chanName)
    end
end

function Guard:OnNoticeUser(kind, actor, target, chanName)
    if type(kind) ~= "string" or type(chanName) ~= "string" then return end
    local isMe = MR.Share and MR.Share._isMe
    local byMe = isMe and actor and isMe(actor)
    if TAKEOVER[kind] then
        if byMe then return end
        if actor and actor ~= "" then self:Block(actor, TAKEOVER[kind]) end
        moveOn(chanName, (actor or "someone") .. " " .. TAKEOVER[kind])
    elseif POLICING[kind] then
        if byMe then return end
        if actor and actor ~= "" then self:Block(actor, POLICING[kind]) end
        local t = clock()
        local list = {}
        for _, at in ipairs(kicks[chanName] or {}) do if t - at < Guard.KICK_WINDOW then list[#list + 1] = at end end
        list[#list + 1] = t
        kicks[chanName] = list
        if #list >= Guard.KICKS_TO_MOVE then
            moveOn(chanName, (actor or "someone") .. " is kicking or banning players")
        end
    end
end

function Guard._reset()
    heard, heardAt, throttles, kicks, askers, askersN = {}, {}, {}, {}, {}, 0
    sharedBy, sharedN, checks = {}, 0, {}
    Guard.coolUntil, Guard.coolLen, Guard.coolAt = 0, nil, nil
end
