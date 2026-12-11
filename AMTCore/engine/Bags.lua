-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Bag contents and their value.
local _, MR = ...

local Bags = {}
MR.Bags = Bags

local function bagRange()
    local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
    return 0, last
end

local GetNumSlots = C_Container and C_Container.GetContainerNumSlots or GetContainerNumSlots
local GetSlotInfo = C_Container and C_Container.GetContainerItemInfo
local GetQuestInfo = C_Container and C_Container.GetContainerItemQuestInfo

local function slotInfo(bag, slot)
    if GetSlotInfo then
        local ok, info = pcall(GetSlotInfo, bag, slot)
        if ok then return info end
        return nil
    end
    -- Clients without C_Container.GetContainerItemInfo
    local texture, count, locked, quality, readable, lootable, link, filtered, noValue, itemID = GetContainerItemInfo(bag, slot)
    if not texture then return nil end
    return { iconFileID = texture, stackCount = count, quality = quality, hyperlink = link, hasNoValue = noValue, itemID = itemID }
end

-- One entry per item, best value first; plus totals.
function Bags:Scan()
    local byID, list = {}, {}
    local first, last = bagRange()
    for bag = first, last do
        local ok, slots = pcall(GetNumSlots, bag)
        for slot = 1, (ok and slots or 0) do
            local info = slotInfo(bag, slot)
            if info and info.itemID then
                local id = info.itemID
                local e = byID[id]
                if not e then
                    e = {
                        itemID = id, count = 0, link = info.hyperlink, texture = info.iconFileID,
                        quality = info.quality, bound = false, noValue = info.hasNoValue,
                    }
                    byID[id] = e
                    list[#list + 1] = e
                end
                e.count = e.count + (info.stackCount or 1)
                if info.isBound then e.bound = true end
                if not e.quest and GetQuestInfo then
                    local okQ, q = pcall(GetQuestInfo, bag, slot)
                    if okQ and type(q) == "table" and (q.isQuestItem or q.questID) then e.quest = true end
                end
            end
        end
    end

    local DB = MR.Database
    local totals = { market = 0, vendor = 0, best = 0, ahGain = 0, priced = 0, sellable = 0, items = #list, toAH = 0, toVendor = 0 }
    for _, e in ipairs(list) do
        local item = MR.ItemInfo(e.itemID)
        e.name = item and item.name or DB:Name(e.itemID)
        e.vendor = item and item.vendor or DB:Vendor(e.itemID) or 0
        e.quality = e.quality or (item and item.quality)
        e.texture = e.texture or (item and item.texture)
        e.stats = DB:Stats(e.itemID)
        e.unit = DB:Value(e.itemID)
        e.total = (not e.bound and e.unit) and e.unit * e.count or nil
        e.vendorTotal = (e.vendor or 0) * e.count
        e.advice = DB:Advice(e.itemID, e.bound, e.stats)
        -- Class 12 is Quest; bindType 4 is quest-bound.
        local classID = item and item.classID or DB:Class(e.itemID)
        if classID == 12 or (item and item.bindType == 4) then e.quest = true end
        e.quest = e.quest or false
        e.ahSellable = not e.bound
        e.saved = Bags:IsSaved(e.itemID)

        -- AH after the cut, or vendor, whichever pays more.
        local a = e.advice
        if a.verdict == "ah" then
            e.bestTotal = a.net * e.count
            totals.toAH = totals.toAH + 1
            totals.ahGain = totals.ahGain + (a.gain or 0) * e.count
        else
            e.bestTotal = e.vendorTotal
            if e.vendorTotal > 0 then totals.toVendor = totals.toVendor + 1 end
        end
        totals.best = totals.best + e.bestTotal
        totals.vendor = totals.vendor + e.vendorTotal
        if not e.bound then
            totals.sellable = totals.sellable + 1
            if e.total then
                totals.market = totals.market + e.total
                totals.priced = totals.priced + 1
            end
        end
    end

    table.sort(list, function(a, b)
        if a.bestTotal ~= b.bestTotal then return a.bestTotal > b.bestTotal end
        return (a.name or "") < (b.name or "")
    end)

    return list, totals
end

-- "Save" marks are account-wide.
function Bags:IsSaved(itemID)
    local s = MR.db and MR.db.bagSaved
    return s ~= nil and itemID ~= nil and s[itemID] == true
end
function Bags:SetSaved(itemID, on)
    if not (MR.db and itemID) then return end
    MR.db.bagSaved = MR.db.bagSaved or {}
    MR.db.bagSaved[itemID] = on and true or nil
    MR:Fire("BAGS_CHANGED")
end

-- Returns shown entries and { saved, quest } hidden counts.
function Bags:Filter(items)
    local s = MR.db and MR.db.settings or {}
    local shown, hid = {}, { saved = 0, quest = 0 }
    for _, e in ipairs(items) do
        if e.ahSellable then
            if e.saved and s.bagHideSaved ~= false then
                hid.saved = hid.saved + 1
            elseif e.quest and s.bagHideQuest ~= false then
                hid.quest = hid.quest + 1
            else
                shown[#shown + 1] = e
            end
        end
    end
    return shown, hid
end

function Bags:SellableIDs()
    local ids = {}
    for _, e in ipairs((self:Filter(self:Scan()))) do
        if (e.quality or 1) >= 1 then ids[#ids + 1] = e.itemID end
    end
    return ids
end

-- At the AH: search each item. Elsewhere: ask other players, a few messages at most.
Bags.ASK_MESSAGES = 5
Bags.ASK_GAP = 30 -- seconds between Scan Bags asks away from the AH

-- Seconds until Scan Bags may ask other players again.
function Bags:AskWait()
    if not self.askedAt then return 0 end
    return math.max(0, Bags.ASK_GAP - (time() - self.askedAt))
end
function Bags:UpdatePrices()
    if MR.Scanner.ahOpen then return MR.Scanner:StartBagScan() end
    local Share = MR.Share
    if not Share or (MR.db.settings.share or "off") == "off" then
        MR:Print("Away from the auction house, Scan Bags asks other players for prices. Turn on price sharing in Settings to use it.")
        return
    end
    if self:AskWait() > 0 then
        MR:Print(string.format("Already asked other players - you can ask again in %ds.", math.ceil(self:AskWait())))
        return 0
    end
    local ids = self:SellableIDs()
    if #ids == 0 then
        MR:Print("Nothing on your My Bags list to price.")
        return
    end
    -- Stalest first.
    local DB = MR.Database
    local function age(id)
        local it = DB:Item(id)
        return it and it.cur and it.cur.ts or 0
    end
    table.sort(ids, function(a, b) return age(a) < age(b) end)
    local asked = 0
    for _ = 1, self.ASK_MESSAGES do
        local n = Share:AskItems(ids, { skip = Bags.ASK_GAP })
        if n == 0 then break end
        asked = asked + n
    end
    if asked == 0 then
        MR:Print("Couldn't ask other players right now (no guild or sharing channel, or asked in the last 2 minutes).")
    else
        self.askedAt = time()
        C_Timer.After(Bags.ASK_GAP + 0.5, function() MR:Fire("BAGS_CHANGED") end)
        MR:Print(string.format("Asked other players for newer prices of %d of %d items in your bags. Prices come in over the next minute or two.",
            asked, #ids))
    end
    return asked
end

-- Debounce bag event bursts.
local pending = false
local function bagsChanged()
    if pending then return end
    pending = true
    C_Timer.After(0.3, function()
        pending = false
        MR:Fire("BAGS_CHANGED")
    end)
end
MR:On("BAG_UPDATE_DELAYED", bagsChanged)
MR:On("PLAYER_ENTERING_WORLD", bagsChanged)
