-- At a merchant: one button that sells what was bought at the auction house for
-- less than a merchant pays, and nothing else.
--
-- AMT remembers each purchase and what it cost ("lots") until it is sold at the
-- auction house. It doesn't hear of sales to a merchant, so how much of a lot
-- went that way is kept here (db.vendoredLots).
local _, ns = ...
local MR = ns.MR
local DB, Ledger = MR.Database, MR.Ledger
local Groups = ns.Groups

local Vendor = { open = false }
ns.Vendor = Vendor

Vendor.STACKS = 12 -- per press: as many as the merchant's buyback can give back
Vendor.WAIT = 3    -- seconds for a stack to be taken
Vendor.KEEP = 2000
local TICK = 0.2
local LOT_DAYS = 92 -- AMT forgets a lot after 90

local function lotKey(l) return tostring(l.id) .. "-" .. tostring(l.t) end

-- What is left of a purchase, less what went to a merchant.
local function left(l) return l.n - (ns.db.vendoredLots[lotKey(l)] or 0) end

-- Version and all ("... of the Monkey"), as the purchase is named.
local function nameIn(info)
    local link = info.hyperlink
    return type(link) == "string" and not MR.IsSecret(link) and link:match("%[(.-)%]") or DB:Name(info.itemID)
end

-- Purchases of this item that a merchant pays more for, oldest first.
local function cheapLots(name, vendor)
    local out, n = {}, 0
    local store = Ledger.Store()
    for _, l in ipairs(store and store.lots[name] or {}) do
        if l.id and l.u < vendor and left(l) > 0 then
            out[#out + 1] = l
            n = n + left(l)
        end
    end
    return out, n
end

local function costOf(lots, n)
    local cost = 0
    for _, l in ipairs(lots) do
        local use = math.min(n, left(l))
        cost, n = cost + use * l.u, n - use
        if n <= 0 then break end
    end
    return cost
end

-- A buy rule that never pays what a merchant does, going by that very price, is
-- there to sell to one. Its "Have this many" only says how many to buy.
local function toResell(rule, id, vendor)
    if not tostring(rule.max or ""):lower():find("vendorsell", 1, true) then return false end
    local most = ns.Price.Value(rule.max, id)
    return most ~= nil and most < vendor
end

-- { { id, name, n, money, cost, stacks = { { bag, slot, n } }, over } }, and the
-- totals n, money, cost. over: bought cheaply too, but in a stack with others.
function Vendor:Find()
    local out = { n = 0, money = 0, cost = 0 }
    local store = ns.db and Ledger.Store()
    if not store then return out end
    local bags = {}
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
        for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID and not info.isBound and not info.isLocked then
                local name = nameIn(info)
                if name and store.lots[name] then
                    local e = bags[name] or { id = info.itemID, name = name, stacks = {} }
                    bags[name] = e
                    e.stacks[#e.stacks + 1] = { bag = bag, slot = slot, n = info.stackCount or 1 }
                end
            end
        end
    end
    for name, e in pairs(bags) do
        local vendor = DB:Vendor(e.id) or 0
        local lots, want = cheapLots(name, vendor)
        local group = ns.Results:Group(e.id)
        local buy = group and Groups:Rule(group, "buy")
        -- "Have this many": bought to be kept.
        if buy and (buy.stock or 0) > 0 and not toResell(buy, e.id, vendor) then want = math.min(want, Ledger.HaveCount(e.id) - buy.stock) end
        -- A post rule already says what to do with it.
        if want > 0 and not (group and Groups:Rule(group, "post")) and not MR.Bags:IsSaved(e.id) then
            -- Whole stacks only: the largest that fit.
            table.sort(e.stacks, function(a, b)
                if a.n ~= b.n then return a.n > b.n end
                if a.bag ~= b.bag then return a.bag < b.bag end
                return a.slot < b.slot
            end)
            local have, take = 0, {}
            e.n = 0
            for _, s in ipairs(e.stacks) do
                have = have + s.n
                if e.n + s.n <= want then
                    e.n = e.n + s.n
                    take[#take + 1] = s
                end
            end
            e.stacks, e.over, e.vendor = take, math.min(want, have) - e.n, vendor
            e.money, e.cost = e.n * vendor, costOf(lots, e.n)
            if e.n > 0 then
                out[#out + 1] = e
                out.n, out.money, out.cost = out.n + e.n, out.money + e.money, out.cost + e.cost
            end
        end
    end
    table.sort(out, function(a, b)
        local x, y = a.money - a.cost, b.money - b.cost
        if x ~= y then return x > y end
        return a.name < b.name
    end)
    return out
end

-- One stack went: note it with what it had cost.
local function record(s)
    local lots = cheapLots(s.name, s.vendor)
    local cost, n = costOf(lots, s.n), s.n
    for _, l in ipairs(lots) do
        local use = math.min(n, left(l))
        local key = lotKey(l)
        ns.db.vendoredLots[key] = (ns.db.vendoredLots[key] or 0) + use
        n = n - use
        if n <= 0 then break end
    end
    local list = ns.db.vendored
    list[#list + 1] = { t = time(), id = s.id, n = s.n, money = s.n * s.vendor, cost = math.floor(cost + 0.5), c = MR.Sales.CharKey() }
    while #list > Vendor.KEEP do table.remove(list, 1) end
    ns.Log("vendor", s.id, s.n, s.vendor)
    return cost
end

-- Using an item sells it only while the merchant's window is open; otherwise it
-- would be eaten or put on. So look every single time.
function Vendor:AtMerchant()
    return self.open and MerchantFrame ~= nil and MerchantFrame:IsShown()
end

local function finish(self, why)
    local run = self.run
    self.run = nil
    if run.ticker then run.ticker:Cancel() end
    if run.n > 0 then
        ns.Print(string.format("Sold %s to the merchant for %s: %s more than you paid.", MR.Commas(run.n) .. (run.n == 1 and " item" or " items"),
            MR.Money(run.money), MR.Money(run.money - run.cost)))
    end
    if why then ns.Print(why) end
    self:Refresh()
end

local function step(self)
    local run = self.run
    if not run then return end
    local s = run.sent
    if s then
        local info = C_Container.GetContainerItemInfo(s.bag, s.slot)
        local gone = not info or info.itemID ~= s.id or (info.stackCount or 1) ~= s.n
        if gone and (GetMoney() or 0) > s.purse then
            run.sent = nil
            run.n, run.money, run.cost = run.n + s.n, run.money + s.n * s.vendor, run.cost + record(s)
        elseif GetTime() - s.at > Vendor.WAIT then
            return finish(self, "Stopped: no answer from the merchant for " .. ns.ItemName(s.id) .. ".")
        else
            return
        end
    end
    if not self:AtMerchant() then return finish(self) end
    s = table.remove(run.queue, 1)
    if not s then return finish(self) end
    local info = C_Container.GetContainerItemInfo(s.bag, s.slot)
    -- Moved meanwhile: leave it, the button offers it again.
    if not info or info.itemID ~= s.id or (info.stackCount or 1) ~= s.n or info.isLocked or info.isBound or nameIn(info) ~= s.name then return end
    s.purse, s.at = GetMoney() or 0, GetTime()
    run.sent = s
    C_Container.UseContainerItem(s.bag, s.slot)
end

function Vendor:Sell()
    if self.run or not self:AtMerchant() then return end
    local queue = {}
    for _, e in ipairs(self:Find()) do
        for _, s in ipairs(e.stacks) do
            if #queue < Vendor.STACKS then
                queue[#queue + 1] = { id = e.id, name = e.name, vendor = e.vendor, bag = s.bag, slot = s.slot, n = s.n }
            end
        end
    end
    if #queue == 0 then return self:Refresh() end
    self.run = { queue = queue, n = 0, money = 0, cost = 0 }
    self.run.ticker = C_Timer.NewTicker(TICK, function() step(self) end)
    step(self)
    self:Refresh()
end

---------------------------------------------------------------------------
-- The button, on top of the merchant's window
---------------------------------------------------------------------------
local button
local function showTip(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Bought for less than a merchant pays")
    local found = Vendor:Find()
    for i, e in ipairs(found) do
        if i > 15 then GameTooltip:AddLine("and " .. (#found - 15) .. " more", 0.6, 0.6, 0.6) break end
        GameTooltip:AddDoubleLine(e.name .. " x" .. e.n, MR.Money(e.money, true) .. " (paid " .. MR.Money(e.cost, true) .. ")", 1, 1, 1, 1, 1, 1)
        if e.over > 0 then GameTooltip:AddLine("  " .. e.over .. " more share a stack with others: split it to sell them", 0.6, 0.6, 0.6, true) end
    end
    GameTooltip:AddLine("Sells only these, " .. Vendor.STACKS .. " stacks per press at most, so you can still buy them all back. Left out: items with a post rule, the number a buy rule wants you to have (unless its maximum is set below vendorsell), and what is marked Save in AMT's My Bags.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end

function Vendor:Refresh()
    if not (self:AtMerchant() and ns.db and ns.Get("vendorButton")) then
        if button then button:Hide() end
        return
    end
    local found = self:Find()
    if #found == 0 and not self.run then
        if button then button:Hide() end
        return
    end
    if not button then
        button = CreateFrame("Button", "AMTAutomationsVendorButton", MerchantFrame, "UIPanelButtonTemplate")
        button:SetPoint("BOTTOMRIGHT", MerchantFrame, "TOPRIGHT", 0, 2)
        button:SetScript("OnClick", function() Vendor:Sell() end)
        button:SetScript("OnEnter", showTip)
        button:SetScript("OnLeave", GameTooltip_Hide)
    end
    button:SetText(self.run and "Selling..." or "Sell " .. MR.Commas(found.n) .. " cheap buys: +" .. MR.Money(found.money - found.cost, true))
    button:SetSize(math.max(150, (button:GetTextWidth() or 0) + 28), 24)
    button:SetEnabled(not self.run)
    button:Show()
end

-- Bags change in bursts; look once they settle.
local queued
local function soon()
    if queued or not Vendor.open then return end
    queued = true
    C_Timer.After(0.1, function() queued = nil Vendor:Refresh() end)
end
MR:On("MERCHANT_SHOW", function() Vendor.open = true soon() end)
MR:On("MERCHANT_CLOSED", function()
    Vendor.open = false
    Vendor:Refresh()
end)
MR:On("BAG_UPDATE_DELAYED", soon)
MR:RegisterCallback("LEDGER_UPDATED", soon)
ns.On("GROUPS", soon)
ns.On("SETTINGS", soon)

function Vendor:Clean()
    local cutoff = time() - LOT_DAYS * 86400
    for key in pairs(ns.db.vendoredLots) do
        if (tonumber(key:match("%-(%d+)$")) or 0) < cutoff then ns.db.vendoredLots[key] = nil end
    end
end
