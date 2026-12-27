-- Auction Pulse: how many players of your faction are online, by level range.
--
-- There is no online count for addons, but the answer to a /who carries the
-- real number of matches next to its (at most 50) rows. So one /who per level
-- range, a while apart, gives the ranges and their sum. The sum goes in the
-- widget's header, the rest in its tooltip.
--
-- The game takes only one /who every few seconds and its answers don't say who
-- asked, so we stay out of the way of any other /who (typed, or WhoTip's and
-- other addons' lookups): ours waits, and is given up when another goes out.

local ADDON_NAME, ns = ...

local EVENT = "WHO_LIST_UPDATE"
local EVERY = 10 * 60        -- between two counts
local GAP = 10               -- between two /who, ours or anyone's
local ANSWER = 8             -- how long an answer is waited for
local RETRY = 2 * 60         -- after a count that got no answers
local KEEP, KEEP_DAYS = 300, 14 -- earlier counts kept, for "usual"
local MAX_LEVEL = math.max(60, GetMaxPlayerLevel and GetMaxPlayerLevel() or 60)
local RANGES = { { 1, 19 }, { 20, 39 }, { 40, 59 }, { 60, MAX_LEVEL } }

local function Readable(v)
    if v == nil or (issecretvalue and issecretvalue(v)) then return nil end
    return v
end

-- Saved per realm and faction: { ts, total, by = { per range }, hist = { { ts, total } } }
local function Store()
    if not AuctionPulseDB then return nil end
    AuctionPulseDB.online = AuctionPulseDB.online or {}
    local key = (GetRealmName() or "?") .. "-" .. (UnitFactionGroup("player") or "?")
    local s = AuctionPulseDB.online[key]
    if not s then
        s = { hist = {} }
        AuctionPulseDB.online[key] = s
    end
    return s
end

---------------------------------------------------------------------------
-- Asking
---------------------------------------------------------------------------
local pending            -- the question out: { lo, hi, at }
local counts, countsAt   -- the running count: numbers per range, when it began
local misses = 0         -- questions in a row without an answer
local waitUntil = 0      -- GetTime() before which nothing is asked
local lastWho = -GAP     -- GetTime() of the last /who, anyone's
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
    lastWho = GetTime()
    if ours or not pending then return end
    -- someone else asks while our question is out: theirs goes first
    pending = nil
    if otherUiAt == GetTime() then
        -- an addon that wants the answer itself; the Who list stays shut for it
        C_Timer.After(5, GiveBack)
    else
        Release()
    end
end)

local function Ask(range)
    pending = { lo = range[1], hi = range[2], at = GetTime() }
    Hush()
    ToUi(true)
    ours = true
    pcall(C_FriendList.SendWho, range[1] .. "-" .. range[2],
        Enum.SocialWhoOrigin and Enum.SocialWhoOrigin.Social or 1)
    ours = false
end

local function Done()
    local s = Store()
    if not s then return end
    local total, t = 0, time()
    for _, n in ipairs(counts) do total = total + n end
    s.ts, s.total, s.by = t, total, counts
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
    if type(n) ~= "number" then return end
    -- the answer to another question has players outside our levels
    for i = 1, math.min(n, 50) do
        local okInfo, info = pcall(C_FriendList.GetWhoInfo, i)
        local level = okInfo and type(info) == "table" and Readable(info.level)
        if type(level) == "number" and level > 0 and (level < q.lo or level > q.hi) then return end
    end
    pending, misses = nil, 0
    if not counts then counts, countsAt = {}, GetTime() end
    counts[#counts + 1] = math.max(n, type(total) == "number" and total or 0)
    if #counts == #RANGES then Done() end
    -- a frame later, so the Who list doesn't get this very answer
    C_Timer.After(0, function() if not pending then Release() end end)
end)

local function Tick()
    local t = GetTime()
    if pending then
        if t - pending.at < ANSWER then return end
        pending = nil
        Release()
        misses = misses + 1
        if misses >= 3 then
            counts, misses, waitUntil = nil, 0, t + RETRY
        end
        return
    end
    if t < waitUntil or t - lastWho < GAP then return end
    if not ns.Get("showOnline") or InCombatLockdown() then return end
    if not (_G.AuctionPulseFrame and AuctionPulseFrame:IsShown()) then return end
    if C_GameRules and C_GameRules.IsGameRuleActive and Enum.GameRule and Enum.GameRule.IngameWhoListDisabled
        and C_GameRules.IsGameRuleActive(Enum.GameRule.IngameWhoListDisabled) then return end
    local list = _G.LFGWhoListFrame
    if list and list:IsVisible() then return end -- you're using it
    local s = Store()
    if not s then return end
    if counts and t - countsAt > 5 * 60 then counts = nil end -- held up too long (combat)
    if not counts and s.ts and time() - s.ts < EVERY then return end
    Ask(RANGES[counts and #counts + 1 or 1])
end

function ns.StartOnline()
    waitUntil = GetTime() + 15 -- let the login settle
    C_Timer.NewTicker(2, Tick)
end

---------------------------------------------------------------------------
-- Showing
---------------------------------------------------------------------------
-- The number for the header, or nil when there is none from the last hour.
function ns.OnlineTotal()
    if not ns.Get("showOnline") then return nil end
    local s = Store()
    if not s or not s.total or time() - s.ts > 3600 then return nil end
    return s.total
end

local function Ago(ts)
    local min = math.floor((time() - ts) / 60)
    return min < 1 and "just now" or (min .. "m ago")
end

function ns.OnlineTooltip(tip)
    if not ns.Get("showOnline") then return end
    local total, s = ns.OnlineTotal(), Store()
    tip:AddLine(" ")
    if not total then
        tip:AddLine("Players online: counting...", 0.7, 0.7, 0.7)
        return
    end
    tip:AddDoubleLine((UnitFactionGroup("player") and select(2, UnitFactionGroup("player")) or "Players") .. " online",
        BreakUpLargeNumbers(total), 1, 0.82, 0, 1, 1, 1)
    for i, range in ipairs(RANGES) do
        local n = s.by and s.by[i]
        if n then
            local label = range[1] == range[2] and ("Level " .. range[1]) or ("Level " .. range[1] .. " - " .. range[2])
            local pct = total > 0 and math.floor(n / total * 100 + 0.5) or 0
            tip:AddDoubleLine(label, BreakUpLargeNumbers(n) .. "  |cffa8a8a8" .. pct .. "%|r", 1, 1, 1, 1, 1, 1)
        end
    end
    -- against the average of the earlier counts, once there are a few
    local sum, n = 0, 0
    for i = 2, #s.hist do sum, n = sum + s.hist[i][2], n + 1 end
    if n >= 5 and sum > 0 then
        local usual = sum / n
        local pct = math.floor((total / usual - 1) * 100 + 0.5)
        tip:AddDoubleLine("Usual when you play", BreakUpLargeNumbers(math.floor(usual + 0.5)) .. "  "
            .. (pct >= 0 and "|cff7de07d+" or "|cffff4d40") .. pct .. "%|r", 1, 1, 1, 1, 1, 1)
    end
    tip:AddDoubleLine("Counted", Ago(s.ts), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
end
