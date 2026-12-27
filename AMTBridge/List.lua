-- AMT Bridge: Crafter's Journal's shopping list on Advanced Market Tool's.
--
-- What each addon does by itself:
--   Crafter's Journal keeps what its lists need and works out what is missing
--   each time from your bags plus what you just bought at the auction house
--   (Shopping.Status, Ledger.OnWay: forgotten after 2 hours).
--   Advanced Market Tool has one Shopping List, amounts only (MR.Shop). Any
--   purchase made in its windows is subtracted from it (TRADE_DONE), and its
--   ledger knows what is still in the mailbox (Ledger:InMail, 31 days).
--
-- So this file never subtracts a purchase from the list. It sets each item to
-- what Crafter's Journal is still missing, worked out from scratch, and that
-- one way only: Crafter's Journal is never written to, so they can't chase
-- each other.
--
-- AMT has a single list, so your own entries share it. Per item we remember
--   c   = what Crafter's Journal needed when we last wrote it
--   adj = what you changed by hand, on top of (or, negative, below) that
-- and the list shows max(0, c + adj). Added by hand: stays on top. Lowered or
-- removed by hand: stays that much lower until Crafter's Journal no longer
-- needs the item. Items Crafter's Journal never asked for are not touched.

local _, ns = ...
local MR = _G.AdvancedMarketTool -- also AMT Core's, which has no MR.Shop

local max = math.max

local LOGIN_WAIT = 5  -- seconds after login: bags, professions
local BUY_WAIT = 3    -- after a purchase: both addons have seen it by then
local RETRY = 1       -- while you're in the middle of something

local ready, writing = false, false
local firstRun = true
local holdUntil = 0

local function States()
    if not AMTBridgeDB then return nil end
    if type(AMTBridgeDB.list) ~= "table" then AMTBridgeDB.list = {} end
    return AMTBridgeDB.list
end

local function HasAMT()
    return MR and MR.db and MR.Shop and MR.Shop.Get and MR.Shop.Set and true or false
end

local function Journal()
    local CJ = _G.CraftersJournal
    if type(CJ) == "table" and CJ.Shopping and CJ.Shopping.Status then return CJ end
    return nil
end

local function Expected(st) return max(0, st.c + st.adj) end

-- AMT took n off its list: first from what Crafter's Journal needs, the rest
-- from what you added yourself.
local function TakeOff(st, n)
    local c = max(0, st.c - n)
    local over = n - (st.c - c)
    if st.adj > 0 then st.adj = max(0, st.adj - over) end
    st.c = c
end

-- The list doesn't say what we wrote: you changed it. Returns true when you
-- took the item off completely.
local function Absorb(st, have)
    local expected = Expected(st)
    if have == expected then return false end
    if firstRun and have < expected then
        -- bought while this addon was off
        TakeOff(st, expected - have)
        return false
    end
    st.adj = have - st.c
    return have == 0 and st.c > 0
end

-- Bought in AMT and still in the mailbox, beyond what Crafter's Journal
-- itself counts as on its way.
local function ExtraMail(CJ, id)
    local L = MR.Ledger
    if not (L and L.InMail) then return 0 end
    local ok, mail = pcall(L.InMail, L, id)
    if not ok or type(mail) ~= "number" then return 0 end
    local known = 0
    if CJ.Ledger and CJ.Ledger.OnWay then
        local okW, n = pcall(CJ.Ledger.OnWay, id)
        if okW and type(n) == "number" then known = n end
    end
    return max(0, mail - known)
end

-- itemID -> how many Crafter's Journal still needs from the auction house
-- (every list together), or nil when it can't say yet. Its merchant materials
-- are left out, as its own Buy next does.
local function Needs(CJ)
    if not (CJ.db and CJ.charData) then return nil end
    local ok, status = pcall(CJ.Shopping.Status)
    if not ok or type(status) ~= "table" or type(status.lists) ~= "table" then
        ns.listError = not ok and tostring(status) or "no lists"
        return nil
    end
    ns.listError = nil
    local need = {}
    for _, s in ipairs(status.lists) do
        for _, e in ipairs(s.items or {}) do
            local id = e.it and e.it.itemID
            local left = tonumber(e.left) or 0
            if type(id) == "number" and e.it.source == "ah" and left > 0 then
                need[id] = (need[id] or 0) + left
            end
        end
    end
    for id, n in pairs(need) do
        n = math.ceil(n - 0.001) - ExtraMail(CJ, id)
        need[id] = n > 0 and n or nil
    end
    return need
end

local function Name(id)
    return MR.Database and MR.Database:Name(id) or ("item " .. id)
end

-- restore: put back what you lowered or removed by hand.
local function Sync(restore)
    local states = States()
    if not (states and HasAMT()) then return end
    local Shop, CJ = MR.Shop, Journal()
    local need = {} -- turned off, or no Crafter's Journal: take our part back
    if CJ and AMTBridgeDB.listSync then
        need = Needs(CJ)
        if not need then return end
    end

    local removed = {}
    for id, st in pairs(states) do
        if Absorb(st, Shop:Get(id)) and need[id] then removed[#removed + 1] = Name(id) end
        if restore and st.adj < 0 then st.adj = 0 end
    end
    firstRun = false
    for id in pairs(need) do
        -- already on the list before we came: yours, ours goes on top
        if not states[id] then states[id] = { c = 0, adj = Shop:Get(id) } end
    end

    local ids = {}
    for id in pairs(states) do ids[#ids + 1] = id end
    for _, id in ipairs(ids) do
        local st = states[id]
        st.c = need[id] or 0
        local want = Expected(st)
        if st.c == 0 then states[id] = nil end -- what's left, if any, is yours
        if Shop:Get(id) ~= want then
            writing = true
            pcall(Shop.Set, Shop, id, want)
            writing = false
        end
    end

    if #removed > 0 then
        ns.Print("Crafter's Journal still needs " .. table.concat(removed, ", ")
            .. ". Staying off the shopping list as you removed it; /amtbridge list reset puts it back.")
    end
end

---------------------------------------------------------------------------
-- When
---------------------------------------------------------------------------
-- Not while a purchase runs, while you type an amount, or while the mouse is
-- on AMT's buy window (rows would move under it).
local function Busy()
    if InCombatLockdown() then return true end
    if not MR then return false end
    if MR.Trade and MR.Trade.buying then return true end
    local dialog = MR.ShopDialog and MR.ShopDialog.frame
    if dialog and dialog:IsShown() then return true end
    local win = MR.ShopWindow and MR.ShopWindow.frame
    return win and win:IsShown() and win:IsMouseOver() and true or false
end

local dueAt
local wantRestore = false
local function Tick()
    if not dueAt then return end
    local now = GetTime()
    if now + 0.05 < dueAt then return end -- a later timer does it
    if now < holdUntil or Busy() then
        dueAt = now + RETRY
        C_Timer.After(RETRY, Tick)
        return
    end
    dueAt = nil
    local restore = wantRestore
    wantRestore = false
    Sync(restore)
end

local function Schedule(delay)
    if not ready then return end
    local at = GetTime() + delay
    if dueAt and dueAt <= at then return end
    dueAt = at
    C_Timer.After(delay, Tick)
end

function ns.ListSync(restore)
    if restore then wantRestore = true end
    Schedule(0)
end

if MR and MR.RegisterCallback then
    MR:RegisterCallback("SHOP_CHANGED", function()
        if not writing then Schedule(1) end
    end)
    -- AMT subtracts the purchase from its list itself; keep our numbers in
    -- step so it isn't taken for a change by hand.
    MR:RegisterCallback("TRADE_DONE", function(kind, id, got)
        if kind ~= "buy" or not id then return end
        local states = States()
        local st = states and states[id]
        if st then TakeOff(st, got or 1) end
        holdUntil = GetTime() + BUY_WAIT
        Schedule(BUY_WAIT)
    end)
    -- mail taken, or units that were on their way have settled in the bags
    MR:RegisterCallback("LEDGER_UPDATED", function() Schedule(2) end)
    MR:RegisterCallback("CRAFT_QUEUE_MATS", function() Schedule(3) end)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("BAG_UPDATE_DELAYED")
events:RegisterEvent("SKILL_LINES_CHANGED")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:SetScript("OnEvent", function(_, event)
    if not HasAMT() and event ~= "PLAYER_LOGIN" then return end
    if event == "PLAYER_LOGIN" then
        if not (MR and MR.Shop) then
            events:UnregisterAllEvents()
            return
        end
        -- Crafter's Journal redraws its list after every change to it
        local CJ = Journal()
        if CJ and CJ.RenderShopping then
            hooksecurefunc(CJ, "RenderShopping", function() Schedule(1) end)
        end
        C_Timer.After(LOGIN_WAIT, function()
            ready = true
            Schedule(0)
        end)
    elseif event == "PLAYER_LOGOUT" then
        -- a change by hand in the last second
        local states = ready and not firstRun and States()
        if states then
            for id, st in pairs(states) do Absorb(st, MR.Shop:Get(id)) end
        end
    elseif event == "AUCTION_HOUSE_SHOW" then
        Schedule(0.5) -- before AMT's shopping list window opens (2.5 seconds)
    else
        Schedule(3)
    end
end)

---------------------------------------------------------------------------
-- Status
---------------------------------------------------------------------------
function ns.ListStatusText()
    if not (MR and MR.Shop) then
        return "Shopping list: needs Advanced Market Tool itself (AMT Core has no lists)."
    end
    if not Journal() then return "Shopping list: Crafter's Journal isn't loaded." end
    if not (AMTBridgeDB and AMTBridgeDB.listSync) then
        return "Shopping list: not copying Crafter's Journal's (turned off)."
    end
    local on, lowered = 0, 0
    for _, st in pairs(States()) do
        if Expected(st) > 0 then on = on + 1 end
        if st.adj < 0 then lowered = lowered + 1 end
    end
    local s = string.format("Shopping list: %d %s from Crafter's Journal on AMT's Shopping List.", on, on == 1 and "item" or "items")
    if lowered > 0 then s = s .. string.format(" You lowered or removed %d.", lowered) end
    if ns.listError then s = s .. " |cffff5050Crafter's Journal's list couldn't be read:|r " .. ns.listError end
    return s
end

-- /amtbridge list
function ns.PrintList()
    ns.Print(ns.ListStatusText())
    local CJ = Journal()
    if not (HasAMT() and CJ) then return end
    for id, st in pairs(States() or {}) do
        local s = string.format("  %s: Crafter's Journal needs %d, on AMT's list %d", Name(id), st.c, MR.Shop:Get(id))
        if st.adj ~= 0 then s = s .. string.format(", yours %+d", st.adj) end
        ns.Print(s)
    end
end
