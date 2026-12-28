-- AMT Bridge: auction mail with several stacks counts once in AMT's records.
--
-- AMT (2.9.1) knows a mail it has counted by its content, the items still in
-- it included. Taken stack by stack, a mail of 6 x 20 Silk Cloth looks new
-- after each one, so AMT records a purchase of 120, 100, 80 ... each at the
-- mail's full price. Expired and cancelled auctions are counted again the
-- same way. Two parts:
--
--   Guard: Ledger:AddPurchase and Ledger:AddFailed are skipped for what is
--   left of a mail they already had. Mails begun are kept in
--   AMTBridgeDB.taken, so a /reload between two stacks changes nothing.
--
--   Cleanup, once: repeats among the saved purchases are removed, and the
--   cost of sales and of what's still held is worked out again for those
--   items. What was removed or changed is kept in AMTBridgeDB.repeats.
--   (Expired and cancelled ones have no price to tell them by: left alone.)

local _, ns = ...
local MR = _G.AdvancedMarketTool -- also AMT Core's
local L = MR and MR.Ledger
if not (L and L.AddPurchase and L.AddFailed and MR.RegisterCallback) then return end

local floor, abs = math.floor, math.abs
local DAY = 86400
local SAME_MAIL = 15 * 60 -- how far apart two readings of one mail's expiry can be
local REPEAT_GAP = 60     -- cleanup: most seconds between two stacks of one mail

---------------------------------------------------------------------------
-- Guard
---------------------------------------------------------------------------
-- AMTBridgeDB.taken[key] = list of { ends = when the mail runs out,
-- left = { ["itemID x count"] = stacks }, max = most units it can still hold }
local last -- { key, entry, failed } of the take that is running

local function StackKey(id, count) return tostring(id or 0) .. "x" .. tostring(count or 1) end

local function StacksOf(m)
    local stacks, units, n = {}, 0, 0
    for _, it in ipairs(m.items or {}) do
        local k = StackKey(it.id, it.count)
        stacks[k] = (stacks[k] or 0) + 1
        units, n = units + (it.count or 1), n + 1
    end
    return stacks, units, n
end

local function Within(stacks, left)
    for k, n in pairs(stacks) do
        if n > (left[k] or 0) then return false end
    end
    return true
end

local function Forget(key, entry)
    local taken = AMTBridgeDB.taken
    local list = taken and taken[key]
    if not list then return end
    for i = #list, 1, -1 do
        if list[i] == entry then table.remove(list, i) end
    end
    if #list == 0 then taken[key] = nil end
end

-- True when m is the rest of a mail that has been counted.
local function Counted(m)
    if not AMTBridgeDB then return false end
    local stacks, units, n = StacksOf(m)
    if n == 0 then return false end
    AMTBridgeDB.taken = AMTBridgeDB.taken or {}
    local taken = AMTBridgeDB.taken
    local key = table.concat({ UnitName("player") or "?", m.kind or "?", m.name or "?", m.bid or 0, m.buyout or 0 }, "|")
    local ends = m.ends or (time() + (m.daysLeft or 0) * DAY)
    local failed = m.kind ~= "buyer"
    local best, bestGap
    for _, e in ipairs(taken[key] or {}) do
        local gap = abs(e.ends - ends)
        if gap <= SAME_MAIL and units <= e.max and Within(stacks, e.left) and (not best or gap < bestGap) then
            best, bestGap = e, gap
        end
    end
    if best then
        best.left, best.max = stacks, units - 1
        last = { key = key, entry = best, failed = failed }
        return true
    end
    if n > 1 then
        local e = { ends = ends, left = stacks, max = units - 1 }
        taken[key] = taken[key] or {}
        table.insert(taken[key], e)
        last = { key = key, entry = e, failed = failed }
    end
    return false
end

for _, name in ipairs({ "AddPurchase", "AddFailed" }) do
    local add = L[name]
    L[name] = function(self, m, ...)
        last = nil
        local ok, counted = pcall(Counted, m)
        if ok and counted then return end
        if not ok and MR.Debug then MR:Debug("AMT Bridge mail: " .. tostring(counted)) end
        return add(self, m, ...)
    end
end

-- AMT hooked these before us, so its call to the functions above is done and
-- the mail still shows the stack being taken.
if type(TakeInboxItem) == "function" then
    hooksecurefunc("TakeInboxItem", function(i, a)
        local t = last
        last = nil
        if not t then return end
        local ok, name, id, _, count = pcall(GetInboxItem, i, a or 1)
        if not ok or name == nil then return end
        local left = t.entry.left
        local k = StackKey(tonumber(id), tonumber(count) or 1)
        if left[k] then
            left[k] = left[k] > 1 and left[k] - 1 or nil
            if next(left) == nil then Forget(t.key, t.entry) end
        end
    end)
end
if type(AutoLootMailItem) == "function" then
    hooksecurefunc("AutoLootMailItem", function()
        local t = last
        last = nil
        -- Everything was taken. With no price to go by, a smaller auction
        -- of the same item cancelled with it would pass for its rest.
        if t and t.failed then Forget(t.key, t.entry) end
    end)
end

local function PruneTaken()
    local taken = AMTBridgeDB.taken
    if type(taken) ~= "table" then return end
    local now = time()
    for key, list in pairs(taken) do
        for i = #list, 1, -1 do
            if list[i].ends < now then table.remove(list, i) end
        end
        if #list == 0 then taken[key] = nil end
    end
end

---------------------------------------------------------------------------
-- Cleanup
---------------------------------------------------------------------------
-- A repeat has the item and the exact total of a purchase seconds before it,
-- and fewer units.
local function FindRepeats(bought)
    local isRepeat, n = {}, 0
    for i = 2, #bought do
        local r = bought[i]
        if not r.left then
            for j = i - 1, 1, -1 do
                local p = bought[j]
                if p.name == r.name and p.paid == r.paid and (p.qty or 0) > (r.qty or 0) then
                    if abs(r.t - p.t) <= REPEAT_GAP then
                        isRepeat[r] = true
                        n = n + 1
                    end
                    break
                end
            end
        end
    end
    return isRepeat, n
end

-- AMT's own first bought, first sold for one item, from the start.
-- Returns sale -> { cost, covered }, and the lots left.
local function Replay(bought, sold, name, skip)
    local events = {}
    for i, r in ipairs(bought) do
        if r.name == name and not (skip and skip[r]) and (r.qty or 0) > 0 then
            events[#events + 1] = { t = r.t, k = 0, i = i, r = r }
        end
    end
    for i, r in ipairs(sold) do
        if r.name == name then events[#events + 1] = { t = r.t, k = 1, i = i, r = r } end
    end
    table.sort(events, function(a, b)
        if a.t ~= b.t then return a.t < b.t end
        if a.k ~= b.k then return a.k < b.k end
        return a.i < b.i
    end)
    local lots, costs = {}, {}
    for _, e in ipairs(events) do
        local r = e.r
        if e.k == 0 then
            lots[#lots + 1] = { n = r.qty, u = r.paid / r.qty, t = r.t, id = r.id }
        else
            local cost, got, want = 0, 0, r.qty or 1
            while got < want and lots[1] do
                local l = lots[1]
                local use = math.min(l.n, want - got)
                cost, got = cost + use * l.u, got + use
                l.n = l.n - use
                if l.n <= 0 then table.remove(lots, 1) end
            end
            costs[r] = got > 0 and { floor(cost + 0.5), got } or {}
        end
    end
    return costs, lots
end

-- Does the replay give what AMT saved? Not if records were removed by hand
-- or lots aged out: then those stay as they are.
local function Matches(costs, lots, savedLots)
    for r, c in pairs(costs) do
        if r.covered ~= c[2] or abs((r.cost or 0) - (c[1] or 0)) > 1 then return false end
    end
    savedLots = savedLots or {}
    if #lots ~= #savedLots then return false end
    for i, l in ipairs(lots) do
        if l.n ~= savedLots[i].n or l.t ~= savedLots[i].t then return false end
    end
    return true
end

-- Purchases waiting to be shared with other players.
local function DropFromOutbox(r)
    local box = MR.db.buysOutbox
    if type(box) ~= "table" then return end
    local unit = floor(r.paid / r.qty + 0.5)
    for i = #box, 1, -1 do
        local b = box[i]
        if b.id == r.id and b.q == r.qty and b.u == unit then
            table.remove(box, i)
            return
        end
    end
end

local function CleanCharacter(s)
    local bought, sold = s.bought or {}, s.sold or {}
    s.lots = s.lots or {}
    local isRepeat, n = FindRepeats(bought)
    if n == 0 then return nil end
    local log = { removed = {}, sales = {}, lots = {} }
    local names = {}
    for r in pairs(isRepeat) do names[r.name] = true end

    for name in pairs(names) do
        local old = s.lots[name]
        log.lots[name] = old
        local before, beforeLots = Replay(bought, sold, name)
        if Matches(before, beforeLots, old) then
            local costs, lots = Replay(bought, sold, name, isRepeat)
            for r, c in pairs(costs) do
                if r.cost ~= c[1] or r.covered ~= c[2] then
                    log.sales[#log.sales + 1] = { t = r.t, name = name, qty = r.qty, cost = r.cost, covered = r.covered }
                    r.cost, r.covered = c[1], c[2]
                end
            end
            s.lots[name] = #lots > 0 and lots or nil
        elseif old then
            -- Only take out the repeats' own lots.
            local drop, keep = {}, {}
            for r in pairs(isRepeat) do
                if r.name == name then drop[#drop + 1] = r end
            end
            for _, l in ipairs(old) do
                local hit
                for i, r in ipairs(drop) do
                    if l.t == r.t and abs(l.u - r.paid / r.qty) < 0.01 then hit = i break end
                end
                if hit then table.remove(drop, hit) else keep[#keep + 1] = l end
            end
            s.lots[name] = #keep > 0 and keep or nil
        end
    end

    local copper = 0
    for i = #bought, 1, -1 do
        local r = bought[i]
        if isRepeat[r] then
            table.remove(bought, i)
            table.insert(log.removed, 1, r)
            copper = copper + r.paid
            DropFromOutbox(r)
        end
    end
    return log, n, copper
end

local function Cleanup()
    if not AMTBridgeDB or AMTBridgeDB.repeats or not (MR.db and type(MR.db.ledger) == "table") then return end
    local done = { at = time(), chars = {} }
    AMTBridgeDB.repeats = done -- once, whatever happens below
    local n, copper = 0, 0
    for char, s in pairs(MR.db.ledger) do
        if type(s) == "table" then
            local ok, log, count, paid = pcall(CleanCharacter, s)
            if not ok then
                ns.Print("Couldn't clean up AMT's purchases of " .. tostring(char) .. ": " .. tostring(log))
            elseif log then
                done.chars[char] = log
                n, copper = n + count, copper + paid
            end
        end
    end
    if n == 0 then return end
    MR:Fire("LEDGER_UPDATED")
    ns.Print(string.format("Removed %d purchases Advanced Market Tool had counted more than once (%s).",
        n, MR.Money and MR.Money(copper) or floor(copper / 10000) .. "g"))
end

MR:RegisterCallback("MARKET_READY", function()
    if not AMTBridgeDB then return end
    PruneTaken()
    Cleanup()
end)
