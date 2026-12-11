-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Undercut detection from prices we already have (scans, searches, shared),
-- so it works away from the AH. Only prices newer than the auction count.
local _, MR = ...
local DB = MR.Database

local U = {}
MR.Undercut = U
U.current = {}
local CHECK_GAP = 5

local function round(v) return math.floor((v or 0) + 0.5) end

local function ourPrices(active)
    local by = {}
    for _, a in ipairs(active) do
        if a.itemID and a.unit then
            by[a.itemID] = by[a.itemID] or {}
            by[a.itemID][round(a.unit)] = true
        end
    end
    return by
end

-- mine: our own unit prices, so our cheaper listings aren't counted.
function U.Lowest(a, mine)
    local since = a.seen or 0
    local best, when
    local it = DB:Item(a.itemID)
    local cur = it and it.cur
    if cur and type(cur.min) == "number" and cur.min > 0 and (cur.ts or 0) >= since and not mine[round(cur.min)] then
        best, when = round(cur.min), cur.ts
    end
    local L = DB:Listings(a.itemID)
    if L and L.ts >= since then
        for _, tier in ipairs(L.tiers or {}) do
            local u = round(tier[1])
            if u > 0 and not mine[u] then
                if not best or u < best then best, when = u, L.ts end
                break
            end
        end
    end
    return best, when
end

-- auctionID -> { price, when }
function U:Scan()
    local out = {}
    local active = MR.Sales:Active()
    local mineBy = ourPrices(active)
    local t = time()
    for _, a in ipairs(active) do
        if a.auctionID and a.itemID and a.unit and (not a.ends or a.ends > t) then
            local low, when = U.Lowest(a, mineBy[a.itemID] or {})
            if low and low < round(a.unit) then out[a.auctionID] = { price = low, when = when } end
        end
    end
    self.current = out
    return out
end

function U:Get(auctionID) return auctionID and self.current[auctionID] end

-- Alerts only on new or deeper undercuts, one chat line total.
function U:Check()
    local s = MR.Sales.Store()
    if not s then return end
    s.alerted = s.alerted or {}
    local found = self:Scan()
    local new = {}
    for id, u in pairs(found) do
        local prev = s.alerted[id]
        if not prev or u.price < prev then
            s.alerted[id] = u.price
            new[#new + 1] = id
        end
    end
    for id in pairs(s.alerted) do
        if not found[id] then s.alerted[id] = nil end
    end
    MR:Fire("UNDERCUT_UPDATED")
    if #new == 0 or not MR.db.settings.undercutAlert then return end
    local byID = {}
    for _, a in ipairs(MR.Sales:Active()) do byID[a.auctionID] = a end
    if #new == 1 then
        local a, u = byID[new[1]], found[new[1]]
        MR:Notice(string.format("Undercut: %s is now listed at %s each (yours: %s).",
            DB:Name(a.itemID) or "an item", MR.Money(u.price), MR.Money(a.unit)))
    else
        local names, seen = {}, {}
        for _, id in ipairs(new) do
            local n = DB:Name(byID[id].itemID) or "an item"
            if not seen[n] then
                seen[n] = true
                names[#names + 1] = n
            end
        end
        table.sort(names)
        if #names > 5 then names = { names[1], names[2], names[3], names[4], names[5], "..." } end
        MR:Notice(string.format("Undercut on %d auctions: %s. See the Auctions tab.", #new, table.concat(names, ", ")))
    end
end

-- Prices arrive in bursts; throttle to CHECK_GAP.
local dirty, nextRun = true, 0
local function mark() dirty = true end
for _, ev in ipairs({ "DATA_UPDATED", "ITEM_PRICE_UPDATED", "LISTINGS_UPDATED", "SALES_UPDATED", "MARKET_READY" }) do
    MR:RegisterCallback(ev, mark)
end
local ticker = CreateFrame("Frame")
ticker:SetScript("OnUpdate", function()
    if not dirty or not MR.db or not MR.market then return end
    local t = GetTime()
    if t < nextRun then return end
    nextRun, dirty = t + CHECK_GAP, false
    local ok, err = pcall(U.Check, U)
    if not ok then MR:Debug("undercut: " .. tostring(err)) end
end)
