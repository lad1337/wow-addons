-- Auction Pulse: about how many players of your faction are online, by level.
--
-- There is no online count for addons, and a /who answers with 50 players at
-- most (its "total" stops there too). So small searches are used as samples:
-- every fifth level, the levels between filled in from their neighbours, and
-- level 60 class by class. The estimate goes in the widget's header, the level
-- ranges in its tooltip, as the samples come in.
--
-- The first search goes out by itself. If it isn't answered, the game wants a
-- /who to come from a click: from then on (this session) a due search goes out
-- with your next click in the world or on the widget's header.
--
-- The game takes only one /who every few seconds and its answers don't say who
-- asked, so we stay out of the way of any other /who (typed, or WhoTip's and
-- other addons' lookups): ours waits, and is given up when another goes out.

local ADDON_NAME, ns = ...

local EVENT = "WHO_LIST_UPDATE"
local EVERY = 20 * 60        -- between two counts
local HELD_UP = 20 * 60      -- a count that takes longer is started over
local MOST = 50              -- the game never answers with more
local GAP, GAP_OTHER = 6, 12 -- after our own last /who, after anyone else's
local ANSWER = 8             -- how long an answer is waited for
local RETRY = 2 * 60         -- after a count that got no answers
local KEEP, KEEP_DAYS = 300, 14 -- earlier counts kept, for "usual"
local TOP = 60
local RANGES = { { 1, 19 }, { 20, 39 }, { 40, 59 }, { TOP, TOP } } -- as shown

-- The searches of one count, in order
local SAMPLES = {}
for level = 5, TOP - 5, 5 do SAMPLES[#SAMPLES + 1] = { level = level } end
for _, class in ipairs({ "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }) do
    SAMPLES[#SAMPLES + 1] = { level = TOP, class = class }
end

local function Readable(v)
    if v == nil or (issecretvalue and issecretvalue(v)) then return nil end
    return v
end

-- Saved per realm and faction: { v, ts, total, more, by = { per range },
-- byMore = { per range }, hist = { { ts, total } }, log }
local VERSION = 2 -- 1 added up searches that were cut off at 50
local function Store()
    if not AuctionPulseDB then return nil end
    AuctionPulseDB.online = AuctionPulseDB.online or {}
    local key = (GetRealmName() or "?") .. "-" .. (UnitFactionGroup("player") or "?")
    local s = AuctionPulseDB.online[key]
    if not s or s.v ~= VERSION then
        s = { v = VERSION, hist = {} }
        AuctionPulseDB.online[key] = s
    end
    return s
end

-- What the samples so far (numbers in SAMPLES order, false: no answer) come to:
-- total, may there be more, the same per range (nil: not reached yet).
local function Estimate(samples)
    local known, byMore, top, reached = {}, {}, nil, 0
    for i, n in ipairs(samples) do
        local sample = SAMPLES[i]
        if sample.class then
            top = (top or 0) + (n or 0)
        else
            reached = sample.level
            if n then known[#known + 1] = { sample.level, n } end
        end
        if n and n >= MOST then
            for r, range in ipairs(RANGES) do
                if sample.level >= range[1] and sample.level <= range[2] then byMore[r] = true end
            end
        end
    end
    if reached == TOP - 5 then reached = TOP - 1 end -- the last ones like level 55

    local function at(level)
        local before
        for _, k in ipairs(known) do
            if k[1] >= level then
                if not before then return k[2] end
                return before[2] + (k[2] - before[2]) * (level - before[1]) / (k[1] - before[1])
            end
            before = k
        end
        return before and before[2] or 0
    end

    local by, total = {}, 0
    for r, range in ipairs(RANGES) do
        local n
        if range[1] == TOP then
            n = top
        elseif reached >= range[1] then
            n = 0
            for level = range[1], math.min(range[2], reached) do n = n + at(level) end
        end
        if n then
            by[r] = math.floor(n + 0.5)
            total = total + by[r]
        end
    end
    return total, next(byMore) ~= nil, by, byMore
end

---------------------------------------------------------------------------
-- Asking
---------------------------------------------------------------------------
local pending            -- the question out: { sample, at, clicked }
local counts, countsAt   -- the running count: numbers per sample, when it began
local misses = 0         -- questions in a row without an answer
local waitUntil = 0      -- GetTime() before which nothing is asked
local lastOurs, lastOther = -100, -100 -- GetTime() of the last /who
local needClick = false  -- a search of ours without a click went unanswered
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

-- What happened last, for /apulse online (saved, to be read after a /reload).
local function Note(text)
    local s = Store()
    if not s then return end
    s.log = s.log or {}
    table.insert(s.log, 1, date("%H:%M:%S ") .. text)
    s.log[9] = nil
end

local function Label(sample)
    return "level " .. sample.level
        .. (sample.class and (" " .. (LOCALIZED_CLASS_NAMES_MALE[sample.class] or sample.class)) or "")
end

local function Ask(sample, clicked)
    pending = { sample = sample, at = GetTime(), clicked = clicked }
    local query = sample.level .. "-" .. sample.level
    if sample.class then
        query = query .. (' c-"%s"'):format(LOCALIZED_CLASS_NAMES_MALE[sample.class] or sample.class)
    end
    Hush()
    ToUi(true)
    ours = true
    local ok, err = pcall(C_FriendList.SendWho, query,
        Enum.SocialWhoOrigin and Enum.SocialWhoOrigin.Social or 1)
    ours = false
    lastOurs = GetTime()
    Note("asked " .. query .. (clicked and " (click)" or " (by itself)")
        .. (ok and "" or ": " .. tostring(err)))
end

local function Done()
    local s = Store()
    if not s then return end
    local t = time()
    local total, more, by, byMore = Estimate(counts)
    s.ts, s.total, s.more, s.by, s.byMore = t, total, more, by, byMore
    table.insert(s.hist, 1, { t, total })
    for i = #s.hist, 1, -1 do
        if i > KEEP or s.hist[i][1] < t - KEEP_DAYS * 86400 then table.remove(s.hist, i) end
    end
    counts = nil
    ns.MarkDirty()
end

local events = CreateFrame("Frame")
events:RegisterEvent(EVENT)
events:SetScript("OnEvent", function()
    local q = pending
    if not q then return end
    local ok, n, total = pcall(C_FriendList.GetNumWhoResults)
    n, total = ok and Readable(n), ok and Readable(total)
    if type(n) ~= "number" then Note("answer can't be read") return end
    -- the answer to another question has players of another level or class
    for i = 1, math.min(n, 50) do
        local okInfo, info = pcall(C_FriendList.GetWhoInfo, i)
        info = okInfo and type(info) == "table" and info or {}
        local level, class = Readable(info.level), Readable(info.filename)
        if (type(level) == "number" and level > 0 and level ~= q.sample.level)
            or (q.sample.class and type(class) == "string" and class ~= "" and class:upper() ~= q.sample.class) then
            Note("answer has level " .. tostring(level) .. " " .. tostring(class) .. ", asked " .. Label(q.sample))
            return
        end
    end
    pending, misses = nil, 0
    if not counts then counts, countsAt = {}, GetTime() end
    counts[#counts + 1] = math.max(n, type(total) == "number" and total or 0)
    Note(Label(q.sample) .. ": " .. n .. " rows, total " .. tostring(total))
    if #counts == #SAMPLES then Done() end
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
    if counts and t - countsAt > HELD_UP then counts = nil end -- held up too long (combat)
    return counts ~= nil or not s.ts or time() - s.ts >= EVERY
end

local function Next(clicked)
    Ask(SAMPLES[counts and #counts + 1 or 1], clicked)
end

-- From a click of yours (the world, the header): the game takes a /who then.
function ns.OnlineClick()
    if needClick and Due() then Next(true) end
end

local function Tick()
    local t = GetTime()
    if ns.UpdateHeaderTooltip then ns.UpdateHeaderTooltip() end
    if pending then
        if t - pending.at < ANSWER then return end
        local clicked = pending.clicked
        pending = nil
        Release()
        if not clicked then
            needClick = true
            return
        end
        misses = misses + 1
        if misses == 2 and counts then
            -- this one stays unanswered: go on without it
            counts[#counts + 1] = false
            Note("no answer for " .. Label(SAMPLES[#counts]))
            if #counts == #SAMPLES then misses = 0 Done() end
        elseif misses >= 4 or not counts and misses >= 2 then
            counts, misses, waitUntil = nil, 0, t + RETRY
        end
        return
    end
    if not needClick and Due() then Next(false) end
end

function ns.StartOnline()
    waitUntil = GetTime() + 15 -- let the login settle
    C_Timer.NewTicker(1, Tick)
    WorldFrame:HookScript("OnMouseDown", ns.OnlineClick)
end

---------------------------------------------------------------------------
-- Showing
---------------------------------------------------------------------------
-- The number for the header, or nil when there is none from the last hour.
-- Second value: there are more (still counting, or a sample was full).
-- Third value: true while it is only the samples taken so far.
function ns.OnlineTotal()
    if not ns.Get("showOnline") then return nil end
    local s = Store()
    if s and s.total and time() - s.ts <= 3600 then return s.total, s.more, false end
    if not counts then return nil end
    return (Estimate(counts)), true, true
end

-- An estimate shows two digits: "~1,900", "~340+"
function ns.OnlineText(n, more)
    local step = 1
    while n / step >= 100 do step = step * 10 end
    n = math.floor(n / step + 0.5) * step
    return "~" .. BreakUpLargeNumbers(n) .. (more and "+" or "")
end

-- What the counter is doing, in words.
local function Doing()
    if pending then return "searching " .. Label(pending.sample) .. "..." end
    local s, t = Store(), GetTime()
    if not counts and s and s.ts and time() - s.ts < EVERY then return nil end
    if t < waitUntil then return "starts in " .. math.ceil(waitUntil - t) .. "s" end
    local left = math.max(GAP - (t - lastOurs), GAP_OTHER - (t - lastOther))
    if left > 0 then return "next search in " .. math.ceil(left) .. "s" end
    if needClick then return "next search with your next click in the world" end
    return "waiting"
end

function ns.OnlineStatus()
    local s = Store()
    ns.Print("online count: " .. (counts and #counts or 0) .. " of " .. #SAMPLES .. " samples; " .. (Doing() or "up to date")
        .. "; needs clicks: " .. (needClick and "yes" or "no") .. "; last: " .. (s and s.log and s.log[1] or "nothing yet"))
end

local function Ago(ts)
    local min = math.floor((time() - ts) / 60)
    return min < 1 and "just now" or (min .. "m ago")
end

function ns.OnlineTooltip(tip)
    if not ns.Get("showOnline") then return end
    local total, more, partial = ns.OnlineTotal()
    local s, doing = Store(), Doing()
    tip:AddLine(" ")
    if not total then
        tip:AddLine("Players online: " .. (doing or "counting..."), 0.7, 0.7, 0.7)
        return
    end
    tip:AddDoubleLine((UnitFactionGroup("player") and select(2, UnitFactionGroup("player")) or "Players") .. " online",
        ns.OnlineText(total, more), 1, 0.82, 0, 1, 1, 1)
    local by, byMore = s.by, s.byMore
    if partial then by, byMore = select(3, Estimate(counts)) end
    for i, range in ipairs(RANGES) do
        local n = by and by[i]
        local text = n and ns.OnlineText(n, byMore and byMore[i])
        local label = range[1] == range[2] and ("Level " .. range[1]) or ("Level " .. range[1] .. " - " .. range[2])
        if partial then
            tip:AddDoubleLine(label, text or "|cffa8a8a8...|r", 1, 1, 1, 1, 1, 1)
        elseif n then
            local pct = total > 0 and math.floor(n / total * 100 + 0.5) or 0
            tip:AddDoubleLine(label, text .. "  |cffa8a8a8" .. pct .. "%|r", 1, 1, 1, 1, 1, 1)
        end
    end
    if partial then
        tip:AddDoubleLine("Sampled " .. #counts .. " of " .. #SAMPLES, doing or "", 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
        return
    end
    -- against the average of the earlier counts, once there are a few
    local sum, n = 0, 0
    for i = 2, #s.hist do sum, n = sum + s.hist[i][2], n + 1 end
    if n >= 5 and sum > 0 then
        local usual = sum / n
        local pct = math.floor((total / usual - 1) * 100 + 0.5)
        tip:AddDoubleLine("Usual when you play", ns.OnlineText(usual) .. "  "
            .. (pct >= 0 and "|cff7de07d+" or "|cffff4d40") .. pct .. "%|r", 1, 1, 1, 1, 1, 1)
    end
    tip:AddDoubleLine("Counted", Ago(s.ts), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
    if doing then tip:AddDoubleLine("New count", doing, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7) end
end
