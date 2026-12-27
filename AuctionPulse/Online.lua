-- Auction Pulse: how busy it is online, compared with usual.
--
-- There is no online count for addons, and a /who answers with 50 players at
-- most (its "total" stops there too); a whole level, or a class at level 60,
-- is always more than that. So no total: a few small groups are followed
-- instead, such as the level 24 troll mages. Each count asks for the same
-- groups, and what they come to is compared with the earlier counts.
--
-- The groups are found once, by asking for a level and narrowing it down (by
-- class, race, then zone, picked from the players in the answer) until it is
-- well under 50, and are then kept.
--
-- The game takes a /who only from a click, so a due search goes out with your
-- next click in the world or on the widget's header. It also takes only one
-- every few seconds and its answers don't say who asked, so we stay out of the
-- way of any other /who (typed, or WhoTip's and other addons' lookups): ours
-- waits, and is given up when another goes out.

local ADDON_NAME, ns = ...

local EVENT = "WHO_LIST_UPDATE"
local EVERY = 20 * 60        -- between two counts
local HELD_UP = 20 * 60      -- a count that takes longer is closed with the groups it has
local GAP, GAP_OTHER = 6, 12 -- after our own last /who, after anyone else's
local ANSWER = 8             -- how long an answer is waited for
local RETRY = 2 * 60         -- after a count that got no answers
local KEEP, KEEP_DAYS = 100, 14 -- earlier counts kept per group
local NEED = 5               -- earlier counts needed to know what is usual
local MOST = 50              -- the game never answers with more
local ROOM, FEW = 30, 5      -- a new group has at most / at least this many
local TRIES = 15             -- searches for one group before it is looked for afresh
local TRIES_NOW = 4          -- ... and of those in one count, so the others get their turn
local LEVELS = { 8, 16, 24, 32, 40, 48, 56, 60, 60, 60 } -- a group at each
local BANDS = { { 1, 29 }, { 30, 59 }, { 60, 60 } }      -- as shown

local function Readable(v)
    if v == nil or (issecretvalue and issecretvalue(v)) then return nil end
    return v
end
local function Text(v)
    v = Readable(v)
    return type(v) == "string" and v ~= "" and v or nil
end

-- Saved per realm and faction: { v, ts, runs, run, log, groups = { per LEVELS:
-- { level, class, race, zone, ready, tries, silent, hist = { { ts, n }, newest first } } } }
local VERSION = 3
local function Store()
    if not AuctionPulseDB then return nil end
    AuctionPulseDB.online = AuctionPulseDB.online or {}
    local key = (GetRealmName() or "?") .. "-" .. (UnitFactionGroup("player") or "?")
    local s = AuctionPulseDB.online[key]
    if not s or s.v ~= VERSION then
        s = { v = VERSION, runs = 0, groups = {}, log = {} }
        for i, level in ipairs(LEVELS) do s.groups[i] = { level = level, hist = {} } end
        AuctionPulseDB.online[key] = s
    end
    return s
end

-- What happened last, for /apulse online (saved, to be read after a /reload).
local function Note(text)
    local s = Store()
    if not s then return end
    table.insert(s.log, 1, date("%H:%M:%S ") .. text)
    s.log[31] = nil
end

local function ClassName(file)
    return LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[file] or file
end

-- The /who for a group, and its name in words
local function Query(g)
    local q = g.level .. "-" .. g.level
    if g.class then q = q .. ' c-"' .. ClassName(g.class) .. '"' end
    if g.race then q = q .. ' r-"' .. g.race .. '"' end
    if g.zone then q = q .. ' z-"' .. g.zone .. '"' end
    return q
end
local function Label(g)
    local t = "level " .. g.level
    if g.race then t = t .. " " .. g.race end
    if g.class then t = t .. " " .. ClassName(g.class) end
    if g.zone then t = t .. " in " .. g.zone end
    return t
end

---------------------------------------------------------------------------
-- Asking
---------------------------------------------------------------------------
local pending            -- the question out: { group, at }
local run                -- the running count: { i = group asked now, tries, values, at }, saved too
local choices = {}       -- per group: { attr, values } still to pick from
local misses = 0         -- questions in a row without an answer
local waitUntil = 0      -- GetTime() before which nothing is asked
local lastOurs, lastOther = -100, -100 -- GetTime() of the last /who
local ours = false       -- our own call is running (for the hooks)
local otherUiAt          -- GetTime() someone else last set where answers go
local hushed             -- Blizzard's Who list while its event is taken away

-- Blizzard's Who list opens itself on every answer: it doesn't hear ours.
local function Hush()
    local list = _G.LFGWhoListFrame
    if list and list:IsEventRegistered(EVENT) then
        list:UnregisterEvent(EVENT)
        hushed = list
    end
end
local function GiveBack()
    if hushed then
        hushed:RegisterEvent(EVENT)
        hushed = nil
    end
end
local function ToUi(on)
    ours = true
    pcall(C_FriendList.SetWhoToUi, on)
    ours = false
end
local function Release()
    GiveBack()
    local list = _G.LFGWhoListFrame
    if not (list and list:IsVisible()) then ToUi(false) end -- an open list wants them
end

hooksecurefunc(C_FriendList, "SetWhoToUi", function()
    if not ours then otherUiAt = GetTime() end
end)
hooksecurefunc(C_FriendList, "SendWho", function()
    if ours then lastOurs = GetTime() return end
    lastOther = GetTime()
    if not pending then return end
    -- someone else asks while our question is out: theirs goes first
    pending = nil
    if otherUiAt == GetTime() then
        -- an addon that wants the answer itself; the Who list stays shut for it
        C_Timer.After(5, GiveBack)
    else
        Release()
    end
end)

local function Ask(g)
    pending = { group = g, at = GetTime() }
    Hush()
    ToUi(true)
    ours = true
    local ok, err = pcall(C_FriendList.SendWho, Query(g),
        Enum.SocialWhoOrigin and Enum.SocialWhoOrigin.Social or 1)
    ours = false
    lastOurs = GetTime()
    if not ok then Note("can't ask " .. Query(g) .. ": " .. tostring(err)) end
end

---------------------------------------------------------------------------
-- Finding the groups
---------------------------------------------------------------------------
local ATTRS = { { "class", "filename" }, { "race", "raceStr" }, { "zone", "area" } }

-- Narrow the group down by a value it wasn't tried with yet. By chance, so
-- common ones come up more often. False: none left.
local function Pick(i, g)
    local c = choices[i]
    if not c or #c.values == 0 then return false end
    local value = c.values[math.random(#c.values)]
    for k = #c.values, 1, -1 do
        if c.values[k] == value then table.remove(c.values, k) end
    end
    g[c.attr] = value
    return true
end

-- The group is too big: what its players could be told apart by next.
local function Narrow(i, g, rows)
    for _, attr in ipairs(ATTRS) do
        local key, field = attr[1], attr[2]
        if not g[key] then
            local taken = {}
            if key == "class" then -- groups of the same level each get their own
                for _, other in ipairs(Store().groups) do
                    if other ~= g and other.level == g.level and other.class then taken[other.class] = true end
                end
            end
            local values = {}
            for _, row in ipairs(rows) do
                local v = Text(row[field])
                if v and not v:find('"', 1, true) and not taken[v] then values[#values + 1] = v end
            end
            choices[i] = { attr = key, values = values }
            if Pick(i, g) then return true end
        end
    end
    return Pick(i, g)
end

local function StartOver(i, g)
    g.class, g.race, g.zone, g.ready, g.full = nil, nil, nil, nil, nil
    g.tries, g.silent = nil, nil
    g.hist = {}
    choices[i] = nil
end

---------------------------------------------------------------------------
-- Counting
---------------------------------------------------------------------------
local function Usual(g) -- average of the counts before the last; how many
    local sum, n = 0, #g.hist - 1
    for i = 2, #g.hist do sum = sum + g.hist[i][2] end
    return n > 0 and sum / n or 0, math.max(n, 0)
end

local function Done()
    local s, t = Store(), time()
    local values = run.values
    run, s.run = nil, nil
    local any = false
    for i, g in ipairs(s.groups) do
        local n = values[i]
        if n then
            any = true
            table.insert(g.hist, 1, { t, n })
            for k = #g.hist, 1, -1 do
                if k > KEEP or g.hist[k][1] < t - KEEP_DAYS * 86400 then table.remove(g.hist, k) end
            end
            local usual, counts = Usual(g)
            if n >= MOST then
                -- full: can't show more. Twice in a row: it needs narrowing down.
                g.full = (g.full or 0) + 1
                if g.full >= 2 then g.ready, g.full, g.hist = nil, nil, {} end
            else
                g.full = nil
                if counts >= 8 and usual < 2 then StartOver(i, g) end -- died out
            end
        end
    end
    if any then
        s.ts, s.runs = t, s.runs + 1
    else
        waitUntil = GetTime() + RETRY
    end
    Note(any and ("count " .. s.runs .. " done") or "count without a single group")
    ns.MarkDirty()
end

local function NextGroup(value)
    run.values[run.i] = value
    run.i, run.tries = run.i + 1, 0
    if run.i > #LEVELS then Done() end
end

-- An answer for the group asked: n players, rows as the game gave them.
-- rows nil: there was no answer, twice.
local function Answer(n, rows)
    local i = run.i
    local g = Store().groups[i]
    if g.ready then
        if rows then
            g.silent = nil
            NextGroup(n)
        else -- unknown rather than 0
            g.silent = (g.silent or 0) + 1
            if g.silent >= 3 then StartOver(i, g) end
            NextGroup(false)
        end
        return
    end
    run.tries = run.tries + 1
    g.tries = (g.tries or 0) + 1
    if g.tries >= TRIES then
        Note("no good group at level " .. g.level .. " for now")
        StartOver(i, g)
        NextGroup(false)
        return
    end
    -- still looking: goes on from here in the next count when it takes long
    local function Later()
        if run.tries >= TRIES_NOW then NextGroup(false) end
    end
    if n > ROOM then
        if rows and Narrow(i, g, rows) then return Later() end
        if n >= MOST then
            local tries = g.tries
            StartOver(i, g) -- nothing left to narrow it by: another way down
            g.tries = tries
            return Later()
        end
    elseif n < FEW then
        if Pick(i, g) then return Later() end
        if not rows then -- silence, and nothing else to try: not a group
            StartOver(i, g)
            NextGroup(false)
            return
        end
    end
    g.ready, g.tries = true, nil
    choices[i] = nil
    Note("group: " .. Label(g) .. " (" .. n .. ")")
    NextGroup(n)
end

local events = CreateFrame("Frame")
events:RegisterEvent(EVENT)
events:SetScript("OnEvent", function()
    local q = pending
    if not q or not run then return end
    local g = q.group
    local ok, n, total = pcall(C_FriendList.GetNumWhoResults)
    n, total = ok and Readable(n), ok and Readable(total)
    if type(n) ~= "number" then Note("answer can't be read") return end
    local rows = {}
    for i = 1, math.min(n, MOST) do
        local okInfo, info = pcall(C_FriendList.GetWhoInfo, i)
        info = okInfo and type(info) == "table" and info or {}
        -- the answer to another question has players of another level or class
        local level, class = Readable(info.level), Text(info.filename)
        if (type(level) == "number" and level > 0 and level ~= g.level)
            or (g.class and class and class ~= g.class) then
            Note("answer has level " .. tostring(level) .. " " .. tostring(class) .. ", asked " .. Query(g))
            return
        end
        rows[#rows + 1] = info
    end
    pending, misses = nil, 0
    n = math.max(n, type(total) == "number" and total or 0)
    Note(Query(g) .. ": " .. n)
    Answer(n, rows)
    ns.MarkDirty()
    -- a frame later, so the Who list doesn't get this very answer
    C_Timer.After(0, function() if not pending then Release() end end)
end)

-- Is a search due and allowed right now?
local function Due()
    local t = GetTime()
    if pending or t < waitUntil or t - lastOurs < GAP or t - lastOther < GAP_OTHER then return false end
    if not ns.Get("showOnline") or InCombatLockdown() then return false end
    if not (_G.AuctionPulseFrame and AuctionPulseFrame:IsShown()) then return false end
    if C_GameRules and C_GameRules.IsGameRuleActive and Enum.GameRule and Enum.GameRule.IngameWhoListDisabled
        and C_GameRules.IsGameRuleActive(Enum.GameRule.IngameWhoListDisabled) then return false end
    local list = _G.LFGWhoListFrame
    if list and list:IsVisible() then return false end -- you're using it
    local s = Store()
    if not s then return false end
    if run and time() - run.at > HELD_UP then -- few clicks, combat: keep what there is
        Done()
        return false
    end
    return run ~= nil or not s.ts or time() - s.ts >= EVERY
end

-- From a click of yours (the world, the header): the game takes a /who then.
function ns.OnlineClick()
    if not Due() then return end
    local s = Store()
    if not run then
        run = { i = 1, tries = 0, values = {}, at = time() }
        s.run = run -- a /reload goes on with it
    end
    Ask(s.groups[run.i])
end

local function Tick()
    if ns.UpdateHeaderTooltip then ns.UpdateHeaderTooltip() end
    if not pending or GetTime() - pending.at < ANSWER then return end
    local g = pending.group
    pending = nil
    Release()
    misses = misses + 1
    if misses >= 6 then
        Note("no answers, trying again later")
        misses, waitUntil = 0, GetTime() + RETRY -- the count goes on then
    elseif misses % 2 == 0 and run then
        -- the game may stay silent when nobody matches
        Note(Query(g) .. ": no answer")
        Answer(0, nil)
        ns.MarkDirty()
    end
end

function ns.StartOnline()
    waitUntil = GetTime() + 15 -- let the login settle
    local s = Store()
    if s then
        if type(s.run) == "table" and time() - s.run.at <= HELD_UP then run = s.run else s.run = nil end
        for i, g in ipairs(s.groups) do
            -- what was left to try is not saved: look afresh
            if not g.ready then StartOver(i, g) end
        end
    end
    C_Timer.NewTicker(1, Tick)
    WorldFrame:HookScript("OnMouseDown", ns.OnlineClick)
end

---------------------------------------------------------------------------
-- Showing
---------------------------------------------------------------------------
local GREY, TAN, GREEN, RED = "|cffa8a8a8", "|cffd9cfa8", "|cff7de07d", "|cffff4d40"

-- The last count against the usual one in percent, for the groups of these
-- levels. Nil while there are too few earlier counts.
local function Busy(s, lo, hi)
    if not s.ts then return nil end
    local now, usual = 0, 0
    for _, g in ipairs(s.groups) do
        local last = g.hist[1]
        if last and last[1] == s.ts and g.level >= lo and g.level <= hi then
            local average, counts = Usual(g)
            if counts >= NEED then now, usual = now + last[2], usual + average end
        end
    end
    if usual <= 0 then return nil end
    return math.floor((now / usual - 1) * 100 + 0.5)
end

local function BusyText(pct)
    if pct >= 10 then return GREEN .. "busy +" .. pct .. "%|r" end
    if pct <= -10 then return RED .. "quiet " .. pct .. "%|r" end
    return TAN .. "as usual|r"
end

-- Counts so far, by the group that has the most.
local function Counts(s)
    local most = 0
    for _, g in ipairs(s.groups) do most = math.max(most, #g.hist) end
    return most
end

-- For the widget's header, or nil when there is nothing recent to say.
function ns.OnlineHeadline()
    if not ns.Get("showOnline") then return nil end
    local s = Store()
    if not s then return nil end
    local counts = Counts(s)
    if counts <= NEED then return GREY .. "learning " .. counts .. "/" .. NEED .. "|r" end
    if not s.ts or time() - s.ts > 3600 then return nil end
    local pct = Busy(s, 1, 60)
    return pct and BusyText(pct)
end

-- What the counter is doing, in words. Nil: up to date.
local function Doing()
    if pending then return "searching..." end
    local s, t = Store(), GetTime()
    if not run and s.ts and time() - s.ts < EVERY then return nil end
    if t < waitUntil then return "starts in " .. math.ceil(waitUntil - t) .. "s" end
    local left = math.max(GAP - (t - lastOurs), GAP_OTHER - (t - lastOther))
    if left > 0 then return "next search in " .. math.ceil(left) .. "s" end
    return "next search with your next click"
end

local function Progress()
    return run and ("group " .. run.i .. " of " .. #LEVELS .. ", ") or ""
end

function ns.OnlineStatus()
    local s = Store()
    if not s then return end
    ns.Print("busy meter: " .. s.runs .. " counts; " .. Progress() .. (Doing() or "up to date")
        .. "; last: " .. (s.log[1] or "nothing yet"))
    for _, g in ipairs(s.groups) do
        local average, counts = Usual(g)
        ns.Print((g.ready and Label(g) or ("level " .. g.level .. " (still looking)"))
            .. (g.hist[1] and (": " .. g.hist[1][2]) or "")
            .. (counts > 0 and string.format(", usually %.1f", average) or ""))
    end
end

local function Ago(ts)
    local min = math.floor((time() - ts) / 60)
    if min < 1 then return "just now" end
    return min < 60 and (min .. "m ago") or (math.floor(min / 60) .. "h ago")
end

function ns.OnlineTooltip(tip)
    if not ns.Get("showOnline") then return end
    local s = Store()
    if not s then return end
    tip:AddLine(" ")
    local counts = Counts(s)
    if counts <= NEED then
        tip:AddDoubleLine("Players online", "learning, " .. counts .. " of " .. NEED .. " counts", 1, 0.82, 0, 1, 1, 1)
        tip:AddLine("Follows a few small groups of players to tell how busy it is compared with your earlier counts.",
            0.7, 0.7, 0.7, true)
    else
        local pct = Busy(s, 1, 60)
        tip:AddDoubleLine("Players online", pct and BusyText(pct) or (GREY .. "--|r"), 1, 0.82, 0, 1, 1, 1)
        for _, band in ipairs(BANDS) do
            local p = Busy(s, band[1], band[2])
            if p then
                tip:AddDoubleLine(band[1] == band[2] and ("Level " .. band[1]) or ("Level " .. band[1] .. " - " .. band[2]),
                    BusyText(p), 1, 1, 1, 1, 1, 1)
            end
        end
    end
    if s.ts then tip:AddDoubleLine("Last count", Ago(s.ts), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7) end
    local doing = Doing()
    if doing then tip:AddDoubleLine("Counting", Progress() .. doing, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7) end
end
