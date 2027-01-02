-- A pretend game client: just enough for AMT's engine, and an auction house
-- with other sellers in it. World.* is what the tests set up and look at.
local ROOT = ...
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
tinsert, tremove = table.insert, table.remove
sqrt, floor, max, min = math.sqrt, math.floor, math.max, math.min
strsplit = function(sep, s) local o = {} for p in (s .. sep):gmatch("(.-)" .. sep) do o[#o + 1] = p end return unpack(o) end
function CopyTable(t) local o = {} for k, v in pairs(t) do o[k] = type(v) == "table" and CopyTable(v) or v end return o end
date = os.date

World = { now = 1000, epoch = 1798500000, chat = {}, errors = {}, bags = {}, bank = {}, items = {}, ah = {}, owned = {}, money = 1000000,
    timers = {}, nextAuction = 1, mail = {}, calls = {}, latency = 0.3, busyUntil = 0, open = false }
function GetTime() return World.now end
function time(t) if t then return os.time(t) end return math.floor(World.epoch + World.now) end
function debugprofilestop() return os.clock() * 1000 end

-- Frames: remember scripts, swallow the rest.
local frames = {}
World.frames = frames
local Frame = {}
local function noop() end
local fmeta = { __index = function(_, k) return Frame[k] or (type(k) == "string" and k:match("^%u") and noop or nil) end }
function World.NewFrame(kind, name, parent)
    local f = setmetatable({ __kind = kind, __name = name, __parent = parent, __s = {}, __ev = {}, __shown = true, __w = 1000, __h = 600, __text = "", __on = true }, fmeta)
    frames[#frames + 1] = f
    if name then _G[name] = f end
    return f
end
function Frame:RegisterEvent(e) self.__ev[e] = true end
function Frame:UnregisterAllEvents() self.__ev = {} end
function Frame:SetScript(k, fn) self.__s[k] = fn end
function Frame:HookScript(k, fn) local old = self.__s[k] self.__s[k] = old and function(...) old(...) fn(...) end or fn end
function Frame:GetScript(k) return self.__s[k] end
function Frame:Click(b) if self.__on and self.__s.OnClick then self.__s.OnClick(self, b or "LeftButton") end end
function Frame:CreateTexture() return World.NewFrame("Texture", nil, self) end
function Frame:CreateFontString() return World.NewFrame("FontString", nil, self) end
function Frame:GetObjectType() return self.__kind end
function Frame:GetParent() return self.__parent end
function Frame:Show() local was = self.__shown self.__shown = true if not was and self.__s.OnShow then self.__s.OnShow(self) end end
function Frame:Hide() local was = self.__shown self.__shown = false if was and self.__s.OnHide then self.__s.OnHide(self) end end
function Frame:SetShown(v) if v then self:Show() else self:Hide() end end
function Frame:IsShown() return self.__shown end
function Frame:IsVisible() local f = self while f do if not f.__shown then return false end f = f.__parent end return true end
function Frame:SetSize(w, h) self.__w, self.__h = w, h end
function Frame:SetWidth(w) self.__w = w end
function Frame:SetHeight(h) self.__h = h end
function Frame:GetWidth() return self.__w end
function Frame:GetHeight() return self.__h end
function Frame:GetStringWidth() return #self.__text * 6 end
function Frame:GetStringHeight() return 12 end
function Frame:GetPoint() return "CENTER", nil, "CENTER", 0, 0 end
function Frame:GetLeft() return 0 end
function Frame:GetTop() return 0 end
function Frame:GetEffectiveScale() return 1 end
function GetCursorPosition() return World.cursor[1], World.cursor[2] end
function IsMouseButtonDown() return World.mouseDown or false end
World.cursor = { 0, 0 }
function Frame:GetFrameLevel() return 1 end
function Frame:SetFont() return true end
function Frame:GetFont() return "x" end
function Frame:SetText(t)
    self.__text = tostring(t or "")
    if self.__s.OnTextChanged then self.__s.OnTextChanged(self, false) end
end
function Frame:GetText() return self.__text end
function Frame:HasFocus() return self.__focus or false end
function Frame:SetFocus() self.__focus = true end
function Frame:ClearFocus() if self.__focus then self.__focus = false if self.__s.OnEditFocusLost then self.__s.OnEditFocusLost(self) end end end
function Frame:IsEnabled() return self.__on end
function Frame:SetEnabled(v)
    if v == self.__on then return end
    self.__on = v
    local fn = self.__s[v and "OnEnable" or "OnDisable"]
    if fn then fn(self) end
end
function Frame:SetMinMaxValues(a, b) self.__min, self.__max = a, b end
function Frame:GetMinMaxValues() return self.__min or 0, self.__max or 0 end
function CreateFrame(kind, name, parent) return World.NewFrame(kind, name, parent) end
UIParent = World.NewFrame("Frame")
GameTooltip = World.NewFrame("GameTooltip")
GameTooltip_Hide = function() GameTooltip:Hide() end
UISpecialFrames, SlashCmdList = {}, {}
STANDARD_TEXT_FONT = "x"
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) World.chat[#World.chat + 1] = m end }
Settings = { RegisterCanvasLayoutCategory = function(p) return { GetID = function() return 1 end, panel = p } end, RegisterAddOnCategory = noop, OpenToCategory = noop }
local function after(fn, args, n, ...) fn(unpack(args, 1, n)) return ... end
function hooksecurefunc(t, k, fn)
    if type(t) == "string" then t, k, fn = _G, t, k end
    local old = t[k]
    t[k] = function(...) return after(fn, { ... }, select("#", ...), old(...)) end
end
function World.Event(ev, ...)
    for i = 1, #frames do
        local f = frames[i]
        if f.__ev[ev] and f.__s.OnEvent then f.__s.OnEvent(f, ev, ...) end
    end
end

-- Timers
C_Timer = {}
function C_Timer.After(d, fn) World.timers[#World.timers + 1] = { at = World.now + d, fn = fn } end
function C_Timer.NewTicker(d, fn)
    local t = {}
    function t:Cancel() self.off = true end
    local function again() if t.off then return end fn(t) if not t.off then C_Timer.After(d, again) end end
    C_Timer.After(d, again)
    return t
end
function World.Wait(sec)
    local stop = World.now + sec
    while true do
        local best, bi
        for i, t in ipairs(World.timers) do if t.at <= stop and (not best or t.at < best.at) then best, bi = t, i end end
        if not best then break end
        table.remove(World.timers, bi)
        World.now = math.max(World.now, best.at) + 0.0001
        best.fn()
    end
    World.now = math.max(World.now, stop)
end

-- Character, items, bags
function GetBuildInfo() return "1.60.1", "1", "", 16001 end
function UnitName() return "Tester" end
function UnitFactionGroup() return "Horde" end
function GetNormalizedRealmName() return "CAMWOWEU1Realm7PvP" end
GetRealmName = GetNormalizedRealmName
function GetMoney() return World.money end
NUM_BAG_SLOTS = 4
Enum = { AuctionHouseSortOrder = { Price = 0, Name = 1 }, ItemCommodityStatus = { Commodity = 2 }, AuctionHouseFilter = {} }
ERR_AUCTION_SOLD_S = "A buyer has been found for your auction of %s."
ERR_AUCTION_STARTED = "Auction created."
local function info(id) return World.items[type(id) == "string" and (tonumber(id:match("item:(%d+)")) or tonumber(id)) or id] end
local function link(id) return "|cffffffff|Hitem:" .. id .. "::::::0:|h[" .. (World.items[id] and World.items[id].name or id) .. "]|h|r" end
World.Link = link
C_Item = {}
function C_Item.GetItemInfo(id)
    local i = info(id)
    if not i then return nil end
    return i.name, link(i.id), i.quality or 1, i.ilvl or 1, i.req or 0, i.class or "Trade Goods", i.sub or "Cloth", i.stack or 20, "", 1, i.vendor or 0, 7, 5, 0
end
function C_Item.GetItemInfoInstant(id) local i = info(id) if i then return i.id, i.class or "Trade Goods", i.sub or "Cloth", "", 1, 7, 5 end end
function C_Item.GetItemCount(id, bank)
    local n = 0
    for _, s in pairs(World.bags) do if s.id == id then n = n + s.n end end
    return n + (bank and World.bank[id] or 0)
end
C_Container = {}
function C_Container.GetContainerNumSlots(bag) return bag == 0 and 40 or 0 end
function C_Container.GetContainerItemInfo(bag, slot)
    local s = bag == 0 and World.bags[slot]
    if s then return { itemID = s.id, stackCount = s.n, isBound = s.bound or false, hyperlink = s.link or link(s.id), quality = 1, iconFileID = 1 } end
end
ItemLocation = {}
function ItemLocation:CreateFromBagAndSlot(bag, slot) return { slot = slot, IsValid = function() return World.bags[slot] ~= nil end, GetBagAndSlot = function() return bag, slot end } end
C_Item.GetItemID = function(loc) return World.bags[loc.slot] and World.bags[loc.slot].id end

-- The auction house. World.ah[id] = { { u = price each, n = qty }, ... }: other
-- sellers. Ours are in World.owned. stack: its buyout is for the whole stack.
local AH = {}
C_AuctionHouse = AH
local results = {}
local function call(name, ...)
    World.calls[#World.calls + 1] = { name, ... }
    if World.now < World.busyUntil then return false end
    World.busyUntil = World.now + World.latency
    return true
end
local function answer(fn) C_Timer.After(World.latency, fn) end
function AH.IsThrottledMessageSystemReady() return World.now >= World.busyUntil end
function AH.MakeItemKey(id) return { itemID = id, itemSuffix = 0, itemLevel = 0 } end
function AH.SendSearchQuery(key)
    if not call("search", key.itemID) then return end
    local id = key.itemID
    answer(function()
        if World.silent then return end
        local rows = {}
        for _, l in ipairs(World.ah[id] or {}) do rows[#rows + 1] = { auctionID = l.id, unit = l.u, n = l.n, stack = l.stack, own = false, by = l.by } end
        for _, a in ipairs(World.owned) do if a.id == id then rows[#rows + 1] = { auctionID = a.auctionID, unit = a.u, n = a.n, own = true } end end
        if World.emptyOnce then rows, World.emptyOnce = {}, World.emptyOnce > 1 and World.emptyOnce - 1 or nil end
        table.sort(rows, function(a, b) return a.unit < b.unit end)
        results[id] = rows
        World.Event(World.items[id].single and "ITEM_SEARCH_RESULTS_UPDATED" or "COMMODITY_SEARCH_RESULTS_UPDATED", World.items[id].single and key or id)
    end)
end
function AH.GetNumCommoditySearchResults(id) return #(results[id] or {}) end
function AH.HasFullCommoditySearchResults() return true end
function AH.GetCommoditySearchResultInfo(id, i)
    local r = results[id][i]
    return { auctionID = r.auctionID, unitPrice = r.unit, quantity = r.n, numOwnerItems = r.own and r.n or 0, containsOwnerItem = r.own, owners = r.own and { "player" } or r.by or {} }
end
function AH.GetNumItemSearchResults(key) return #(results[key.itemID] or {}) end
function AH.HasFullItemSearchResults() return true end
function AH.GetItemSearchResultInfo(key, i)
    local r = results[key.itemID][i]
    return { auctionID = r.auctionID, buyoutAmount = r.stack or r.unit, quantity = r.n, containsOwnerItem = r.own, itemLink = link(key.itemID), owners = r.own and { "player" } or r.by or {} }
end
function AH.QueryOwnedAuctions() answer(function() World.Event("OWNED_AUCTIONS_UPDATED") end) end
function AH.GetNumOwnedAuctions() return #World.owned end
function AH.GetOwnedAuctionInfo(i)
    local a = World.owned[i]
    return { auctionID = a.auctionID, itemKey = { itemID = a.id }, itemLink = a.link or link(a.id), quantity = a.n, status = a.sold and 1 or 0,
        buyoutAmount = a.u, timeLeftSeconds = a.left or 20000, bidder = a.bidder }
end
function AH.GetItemCommodityStatus(loc) return World.items[World.bags[loc.slot].id].single and 1 or 2 end
function AH.IsSellItemValid(loc) return not World.items[World.bags[loc.slot].id].unsellable end
function AH.CanCancelAuction() return true end
local function take(id, n)
    for slot = 1, 40 do
        local s = World.bags[slot]
        if s and s.id == id and n > 0 then
            local t = math.min(n, s.n)
            s.n, n = s.n - t, n - t
            if s.n == 0 then World.bags[slot] = nil end
        end
    end
end
local function post(loc, duration, n, unit)
    local id = World.bags[loc.slot].id
    if not call("post", id, n, unit, duration) then return end
    if World.postConfirm and not World.confirmed then return true end
    answer(function()
        if World.refuse then World.Event("AUCTION_HOUSE_POST_ERROR") return end
        take(id, n)
        World.nextAuction = World.nextAuction + 1
        table.insert(World.owned, { auctionID = 9000 + World.nextAuction, id = id, n = n, u = unit })
        World.Event("AUCTION_HOUSE_AUCTION_CREATED", 9000 + World.nextAuction)
    end)
    return false
end
function AH.PostCommodity(loc, d, n, unit) return post(loc, d, n, unit) end
function AH.PostItem(loc, d, n, _, unit) return post(loc, d, n, unit) end
function AH.ConfirmPostCommodity(...) World.confirmed = true return post(...) end
function AH.CancelSell() end
function AH.CancelAuction(auctionID)
    if not call("cancel", auctionID) then return end
    answer(function()
        for i, a in ipairs(World.owned) do
            if a.auctionID == auctionID then
                table.remove(World.owned, i)
                World.Event("AUCTION_CANCELED", auctionID)
                return
            end
        end
    end)
end
local quote
function AH.StartCommoditiesPurchase(id, n)
    if not call("quote", id, n) then return end
    answer(function()
        local left, total = n, 0
        for _, l in ipairs(World.ah[id] or {}) do local t = math.min(left, l.n) total, left = total + t * l.u, left - t end
        if left > 0 then World.Event("COMMODITY_PRICE_UNAVAILABLE") return end
        quote = { id = id, n = n, total = total + (World.priceJump or 0) }
        World.Event("COMMODITY_PRICE_UPDATED", quote.total / n, quote.total)
    end)
end
function AH.CancelCommoditiesPurchase() quote = nil end
function AH.ConfirmCommoditiesPurchase(id, n)
    if not call("confirm", id, n) then return end
    local q = quote
    answer(function()
        local left = n
        while left > 0 do
            local l = World.ah[id][1]
            local t = math.min(left, l.n)
            l.n, left = l.n - t, left - t
            if l.n == 0 then table.remove(World.ah[id], 1) end
        end
        World.money = World.money - q.total
        World.Event("COMMODITY_PURCHASE_SUCCEEDED")
    end)
end
function AH.PlaceBid(auctionID, amount)
    if not call("bid", auctionID, amount) then return end
    answer(function()
        for id, list in pairs(World.ah) do
            for i, l in ipairs(list) do
                if l.id == auctionID then
                    l.n = l.n - math.floor(amount / l.u + 0.5)
                    if l.n <= 0 then table.remove(list, i) end
                    World.money = World.money - amount
                    World.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", auctionID)
                    return
                end
            end
        end
        World.Event("AUCTION_HOUSE_SHOW_ERROR", 1)
    end)
end
AH.PostItem, AH.PostCommodity = AH.PostItem, AH.PostCommodity

-- Files, in TOC order
function World.Load(addon, files, ns)
    for _, file in ipairs(files) do
        local fn, err = loadfile(ROOT .. "/" .. addon .. "/" .. file)
        if not fn then error(err, 0) end
        fn(addon, ns)
    end
end
function World.TocFiles(addon)
    local out = {}
    for line in io.lines(ROOT .. "/" .. addon .. "/" .. addon .. ".toc") do
        line = line:gsub("\r", ""):gsub("\\", "/")
        if line:match("%.lua$") and not line:match("^#") then out[#out + 1] = line end
    end
    return out
end
function UnitGUID() return "Creature-0-1465-0-12-8661-0000123456" end
-- "InterfaceOptionsCheckButtonTemplate" makes a <name>Text label.
do
    local make = CreateFrame
    function CreateFrame(kind, name, parent, template)
        local f = make(kind, name, parent)
        if template == "InterfaceOptionsCheckButtonTemplate" then _G[name .. "Text"] = f:CreateFontString() end
        if name then f.GetName = function() return name end end
        return f
    end
end
-- A merchant: World.merchant is whether its window is open. Using an item
-- anywhere else is a mistake the tests look for in World.used.
MerchantFrame = World.NewFrame("Frame", "MerchantFrame", UIParent)
MerchantFrame:Hide()
World.used, World.buyback = 0, {}
function World.Merchant(open)
    if open then MerchantFrame:Show() World.Event("MERCHANT_SHOW") else MerchantFrame:Hide() World.Event("MERCHANT_CLOSED") end
end
function C_Container.UseContainerItem(_, slot)
    if not MerchantFrame:IsShown() then World.used = World.used + 1 return end
    if World.wontBuy then return end
    C_Timer.After(World.latency, function()
        local s = World.bags[slot]
        if not s then return end
        World.bags[slot] = nil
        World.buyback[#World.buyback + 1] = { id = s.id, n = s.n }
        World.money = World.money + s.n * World.items[s.id].vendor
        World.Event("BAG_UPDATE_DELAYED")
    end)
end
function AH.CalculateCommodityDeposit(id, duration, n) return World.items[id].vendor * n * duration end
