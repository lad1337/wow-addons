-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Advanced Market Tool: buying, posting and cancelling auctions.
-- Spending and posting calls are protected and need a hardware click, so these
-- only run from a button's OnClick. Commodities take two clicks (quote, confirm).
local _, MR = ...

local Trade = {}
MR.Trade = Trade

-- Exact auction links by "itemID:itemSuffix", saved across sessions.
local function linkStore()
    if MR.db then
        MR.db.exactLinks = MR.db.exactLinks or {}
        return MR.db.exactLinks
    end
    MR.pendingLinks = MR.pendingLinks or {}
    return MR.pendingLinks
end

function MR.ExactLink(itemID, itemKey)
    local suffix = type(itemKey) == "table" and itemKey.itemSuffix or 0
    return linkStore()[itemID .. ":" .. suffix]
end

function MR.RememberLink(itemID, suffix, link)
    if type(link) ~= "string" or not itemID then return end
    linkStore()[itemID .. ":" .. (suffix or 0)] = link
end

-- item:ID:ench:g1:g2:g3:g4:SUFFIX
function MR.LinkSuffix(link)
    local s = type(link) == "string" and link:match("item:%-?%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:(%-?%d+)")
    return tonumber(s) or 0
end

local AH = C_AuctionHouse
local DB = MR.Database
local SEARCH_TIMEOUT = 5
-- Buy now won't use listings older than this. Seconds.
Trade.LISTING_MAX_AGE = 60

local function fire() MR:Fire("TRADE_STATE") end
-- Default Style: errors in red at the top, no success lines (the game prints those).
local function say(msg, success)
    if MR.DefaultAH and MR.DefaultAH:Active() then
        if success then return end
        if UIErrorsFrame and UIErrorsFrame.AddExternalErrorMessage then
            UIErrorsFrame:AddExternalErrorMessage(msg)
            return
        end
    end
    MR:Print(msg)
end

function Trade:Available()
    return MR.Scanner.ahOpen and AH ~= nil
end

---------------------------------------------------------------------------
-- Live search. callback(result) or nil, err;
-- result = { itemID, commodity, listings = { {auctionID, unit, qty, total, own, timeLeft}, ... } }
-- Items with variants (ilvl, "of the Bear") only return listings for their full itemKey.
---------------------------------------------------------------------------
local SEARCH_TRIES = 3

-- opts.sell = Sell-tab search (all ilvls); opts.together = own auctions mixed in.
function Trade:Search(itemID, callback, itemKey, refPrice, sorts, opts)
    if not self:Available() then return callback(nil, "Open the auction house first.") end
    if MR.Scanner.state == "bags" then return callback(nil, "Wait for the bag scan to finish.") end
    local key = itemKey
    if type(key) ~= "table" or key.itemID ~= itemID then key = AH.MakeItemKey(itemID) end
    local job = { itemID = itemID, key = key, callback = callback, tries = 0, refPrice = refPrice, sorts = sorts, opts = opts or {} }
    self.search = job
    self.browsing = nil
    fire()

    local function send()
        if self.search ~= job then return end
        if AH.IsThrottledMessageSystemReady and not AH.IsThrottledMessageSystemReady() then
            C_Timer.After(0.05, send)
            return
        end
        job.tries = job.tries + 1
        local sorts = job.sorts or { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
        local separate = not job.opts.together
        local ok, err
        if job.opts.sell and AH.SendSellSearchQuery then
            ok, err = pcall(AH.SendSellSearchQuery, job.key, sorts, separate)
        else
            ok, err = pcall(AH.SendSearchQuery, job.key, sorts, separate)
        end
        if not ok then
            self.search = nil
            fire()
            return callback(nil, "Search failed: " .. tostring(err))
        end
        local try = job.tries
        C_Timer.After(SEARCH_TIMEOUT, function()
            if self.search ~= job or job.tries ~= try then return end
            -- AH busy, no answer.
            if job.tries < SEARCH_TRIES then return send() end
            self.search = nil
            fire()
            callback({ itemID = itemID, listings = job.partial or {}, commodity = job.commodity, timedOut = not job.partial })
        end)
    end
    job.send = send
    send()
end

function Trade:IsSearching(itemID)
    return self.search ~= nil and (itemID == nil or self.search.itemID == itemID)
end

-- Refresh button clicks, per item. Timed and automatic searches don't count.
Trade.CLICK_GAP = 5
local clickedAt = {}

function Trade:ClickWait(itemID)
    local at = itemID and clickedAt[itemID]
    if not at then return 0 end
    return math.max(0, self.CLICK_GAP - (GetTime() - at))
end

function Trade:Clicked(itemID)
    if itemID then clickedAt[itemID] = GetTime() end
end

local function finishSearch(listings, commodity)
    local job = Trade.search
    if not job then return end
    Trade.search = nil
    table.sort(listings, function(a, b) return a.unit < b.unit end)
    local plain = {}
    for _, l in ipairs(listings) do plain[#plain + 1] = { l.unit, l.qty } end
    local stats = DB:Analyze(job.itemID, plain)
    local info = MR.ItemInfo(job.itemID)
    DB:Record(job.itemID, stats, time(), nil, info and { name = info.name, quality = info.quality, texture = info.texture } or nil, true)
    DB:SaveListings(job.itemID, time(), DB.ListingSnapshot(plain, stats and stats[1]), "")
    if stats then MR:Fire("PRICE_SEEN", job.itemID) end
    fire()
    job.callback({ itemID = job.itemID, listings = listings, commodity = commodity })
    MR:Fire("ITEM_PRICE_UPDATED", job.itemID)
end

-- Answers can come in pieces; an empty first piece doesn't mean nothing's listed.
local function complete(hasFull, requestMore, arg, count)
    if count > 0 then return true end
    -- The server sometimes returns nothing for a listed item. Ask once more.
    local job = Trade.search
    if job and not job.askedAgain and job.send then
        job.askedAgain = true
        C_Timer.After(0.3, job.send)
        return false
    end
    if not hasFull then return true end
    local ok, full = pcall(hasFull, arg)
    if not ok or full ~= false then return true end
    if requestMore then pcall(requestMore, arg) end
    return false
end

-- buyoutAmount may be per stack or per item. Pick whichever matches the known price.
local function perItemPrices(job, rows)
    local ref = job.refPrice or DB:Value(job.itemID)
    if not ref or ref <= 0 then return false end
    local cheapestTotal, cheapestRaw
    for _, r in ipairs(rows) do
        local q = (r.quantity and r.quantity > 0) and r.quantity or 1
        if q > 1 then
            local asTotal = r.buyoutAmount / q
            if not cheapestTotal or asTotal < cheapestTotal then cheapestTotal = asTotal end
            if not cheapestRaw or r.buyoutAmount < cheapestRaw then cheapestRaw = r.buyoutAmount end
        end
    end
    if not cheapestTotal then return false end
    local function off(v) return math.abs(math.log(v / ref)) end
    return off(cheapestRaw) < off(cheapestTotal)
end

MR:On("COMMODITY_SEARCH_RESULTS_UPDATED", function(itemID)
    local job = Trade.search
    if not job or itemID ~= job.itemID then return end
    local n = AH.GetNumCommoditySearchResults(itemID) or 0
    if not complete(AH.HasFullCommoditySearchResults, AH.RequestMoreCommoditySearchResults, itemID, n) then
        job.commodity = true
        return
    end
    local listings = {}
    for i = 1, (AH.GetNumCommoditySearchResults(itemID) or 0) do
        local r = AH.GetCommoditySearchResultInfo(itemID, i)
        if r and r.unitPrice and r.quantity and r.quantity > 0 then
            listings[#listings + 1] = {
                auctionID = r.auctionID, unit = r.unitPrice, qty = r.quantity, total = r.unitPrice * r.quantity,
                own = (r.numOwnerItems or 0) > 0 or r.containsOwnerItem or false, ownQty = r.numOwnerItems or 0,
                timeLeft = r.timeLeftSeconds,
            }
        end
    end
    finishSearch(listings, true)
end)

local function onItemResults(itemKey)
    local job = Trade.search
    if not job or type(itemKey) ~= "table" or itemKey.itemID ~= job.itemID then return end
    local n = AH.GetNumItemSearchResults(itemKey) or 0
    if not complete(AH.HasFullItemSearchResults, AH.RequestMoreItemSearchResults, itemKey, n) then
        job.commodity = false
        return
    end
    local rows = {}
    for i = 1, n do
        local r = AH.GetItemSearchResultInfo(itemKey, i)
        if r and r.buyoutAmount and r.buyoutAmount > 0 then rows[#rows + 1] = r end
    end
    -- The AH's link is the only reliable way to show a suffix item's stats.
    local suffix = job.key and job.key.itemSuffix or 0
    for _, r in ipairs(rows) do
        if type(r.itemLink) == "string" then
            MR.RememberLink(job.itemID, suffix, r.itemLink)
            break
        end
    end
    local perItem = perItemPrices(job, rows)
    local listings = {}
    for _, r in ipairs(rows) do
        local q = (r.quantity and r.quantity > 0) and r.quantity or 1
        local unit = perItem and r.buyoutAmount or r.buyoutAmount / q
        listings[#listings + 1] = {
            auctionID = r.auctionID, unit = unit, qty = q, total = unit * q, buyout = r.buyoutAmount,
            own = r.containsOwnerItem or false, timeLeft = r.timeLeft, link = r.itemLink,
        }
    end
    finishSearch(listings, false)
end
MR:On("ITEM_SEARCH_RESULTS_UPDATED", onItemResults)
MR:On("ITEM_SEARCH_RESULTS_ADDED", onItemResults)

---------------------------------------------------------------------------
-- Live browse, like Blizzard's search. callback(results, err, done) per batch;
-- results = { {itemID, key, itemKey, minPrice, qty, own}, ... }
---------------------------------------------------------------------------
local QUALITY_FILTERS = { "PoorQuality", "CommonQuality", "UncommonQuality", "RareQuality", "EpicQuality", "LegendaryQuality", "ArtifactQuality" }
local MAX_PAGES = 4

-- opts: qualities, minLevel/maxLevel, invTypes (to split Armor > Cloth by slot).
function Trade:Browse(text, classID, subClassID, callback, opts)
    if not self:Available() or not AH.SendBrowseQuery then return callback(nil, "closed") end
    opts = opts or {}
    local filters = {}
    local F = Enum.AuctionHouseFilter
    for i, name in ipairs(QUALITY_FILTERS) do
        if not opts.qualities or opts.qualities[i - 1] then
            filters[#filters + 1] = (F and F[name]) or (5 + i) -- 6..12
        end
    end
    local classFilters = {}
    if classID then
        if opts.invTypes and #opts.invTypes > 0 then
            for _, inv in ipairs(opts.invTypes) do
                classFilters[#classFilters + 1] = { classID = classID, subClassID = subClassID, inventoryType = inv }
            end
        else
            classFilters[1] = { classID = classID, subClassID = subClassID }
        end
    end
    local query = {
        searchString = text or "",
        sorts = {
            { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
            { sortOrder = (Enum.AuctionHouseSortOrder.Name or 1), reverseSort = false },
        },
        filters = filters,
        itemClassFilters = classFilters,
    }
    if opts.minLevel and opts.minLevel > 0 then query.minLevel = opts.minLevel end
    if opts.maxLevel and opts.maxLevel > 0 then query.maxLevel = opts.maxLevel end
    local job = { callback = callback, pages = 0 }
    self.browsing = job
    local function send()
        if self.browsing ~= job then return end
        if AH.IsThrottledMessageSystemReady and not AH.IsThrottledMessageSystemReady() then
            C_Timer.After(0.05, send)
            return
        end
        local ok, err = pcall(AH.SendBrowseQuery, query)
        if not ok then
            self.browsing = nil
            return callback(nil, tostring(err))
        end
        C_Timer.After(8, function()
            if self.browsing == job and not job.got then
                self.browsing = nil
                callback({}, nil, true)
            end
        end)
    end
    send()
end

local function readBrowse(final)
    local job = Trade.browsing
    if not job then return end
    job.got = true
    local byID, list = {}, {}
    local ok, results = pcall(AH.GetBrowseResults)
    for _, r in ipairs(ok and results or {}) do
        local id = r.itemKey and r.itemKey.itemID
        if id then
            local key = id .. ":" .. (r.itemKey.itemSuffix or 0) .. ":" .. (r.itemKey.itemLevel or 0)
            local e = byID[key]
            if not e then
                e = { itemID = id, key = key, itemKey = r.itemKey, minPrice = r.minPrice, qty = 0, own = false }
                byID[key] = e
                list[#list + 1] = e
            end
            e.qty = e.qty + (r.totalQuantity or 0)
            if r.minPrice and (not e.minPrice or r.minPrice < e.minPrice) then e.minPrice = r.minPrice end
            if r.containsOwnerItem then e.own = true end
        end
    end
    local full = true
    if AH.HasFullBrowseResults then
        local okF, v = pcall(AH.HasFullBrowseResults)
        full = not okF or v
    end
    local done = final or full or job.pages >= MAX_PAGES
    if not done and AH.RequestMoreBrowseResults then
        job.pages = job.pages + 1
        pcall(AH.RequestMoreBrowseResults)
    end
    if done then Trade.browsing = nil end
    job.callback(list, nil, done)
end

MR:On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function() readBrowse(false) end)
MR:On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function() readBrowse(false) end)
MR:On("AUCTION_HOUSE_BROWSE_FAILURE", function()
    local job = Trade.browsing
    if not job then return end
    Trade.browsing = nil
    job.callback(nil, "The auction house couldn't complete that search. Try again in a moment.")
end)

function Trade.KeyInfo(itemKey)
    if itemKey and AH.GetItemKeyInfo then
        local ok, info = pcall(AH.GetItemKeyInfo, itemKey)
        if ok and info and info.itemName then return info.itemName, info.quality, info.iconFileID end
    end
    local item = itemKey and MR.ItemInfo(itemKey.itemID)
    if item then return item.name, item.quality, item.texture end
    if itemKey then MR.RequestItem(itemKey.itemID) end
    return nil, nil, itemKey and MR.ItemIcon(itemKey.itemID)
end

function Trade.CommodityCost(listings, qty)
    local left, total = qty, 0
    for _, l in ipairs(listings) do
        if not l.own then
            local take = math.min(left, l.qty)
            total = total + take * l.unit
            left = left - take
            if left <= 0 then break end
        end
    end
    return total, qty - math.max(left, 0)
end

---------------------------------------------------------------------------
-- Buying (OnClick only)
---------------------------------------------------------------------------
-- Forever sells part of a stacked auction: bidding N items' price buys N.
function Trade.BuysSingleItems(listing)
    return MR.isForever and listing and (listing.qty or 1) > 1
end

function Trade.ItemBid(listing)
    return math.floor(listing.unit + 0.5)
end

function Trade:BuyAuction(itemID, listing, count)
    if not self:Available() then return say("Open the auction house first.") end
    self:NoteActivity()
    local partial = Trade.BuysSingleItems(listing)
    local n = partial and math.max(1, math.min(count or 1, listing.qty)) or nil
    -- Bid exactly what the server reported, like Blizzard's window.
    local bid = partial and Trade.ItemBid(listing) * n or (listing.buyout or listing.total)
    local ok, err = pcall(AH.PlaceBid, listing.auctionID, bid)
    if not ok then return say("Purchase failed: " .. tostring(err)) end
    local b = { kind = "item", itemID = itemID, auctionID = listing.auctionID, total = bid,
        qty = n, got = n or listing.qty or 1, partial = partial, state = "wait" }
    self.buying = b
    fire()
    -- Some failures only show a red error. Reload instead of waiting forever.
    C_Timer.After(5, function()
        if Trade.buying ~= b then return end
        Trade.buying = nil
        Trade.lateBuy, b.gaveUpAt = b, time()
        say("That auction is no longer there - listings reloaded.")
        fire()
        MR:Fire("TRADE_FAILED", itemID)
    end)
end

function Trade:PlaceBid(itemID, auctionID, amount, isBuyout)
    if not self:Available() then return say("Open the auction house first.") end
    if not auctionID or not amount or amount <= 0 then return end
    self:NoteActivity()
    local ok, err = pcall(AH.PlaceBid, auctionID, amount)
    if not ok then return say((isBuyout and "Purchase failed: " or "Bid failed: ") .. tostring(err)) end
    if not isBuyout then return true end
    local b = { kind = "item", itemID = itemID, auctionID = auctionID, total = amount, got = 1, state = "wait" }
    self.buying = b
    fire()
    C_Timer.After(5, function()
        if Trade.buying ~= b then return end
        Trade.buying = nil
        Trade.lateBuy, b.gaveUpAt = b, time()
        fire()
        MR:Fire("TRADE_FAILED", itemID)
    end)
    return true
end

-- expected: the on-screen total, to catch a price rise.
function Trade:StartCommodity(itemID, qty, expected)
    if not self:Available() then return say("Open the auction house first.") end
    self:NoteActivity()
    local ok, err = pcall(AH.StartCommoditiesPurchase, itemID, qty)
    if not ok then return say("Purchase failed: " .. tostring(err)) end
    self.buying = { kind = "commodity", itemID = itemID, qty = qty, state = "quote", expected = expected }
    fire()
end

function Trade:ConfirmCommodity()
    local b = self.buying
    if not b or b.kind ~= "commodity" or b.state ~= "confirm" then return end
    local ok, err = pcall(AH.ConfirmCommoditiesPurchase, b.itemID, b.qty)
    if not ok then
        self.buying = nil
        fire()
        return say("Purchase failed: " .. tostring(err))
    end
    b.state = "wait"
    fire()
end

function Trade:CancelPurchase()
    local b = self.buying
    if b and b.kind == "commodity" and AH.CancelCommoditiesPurchase then pcall(AH.CancelCommoditiesPurchase) end
    self.buying = nil
    fire()
end

MR:On("COMMODITY_PRICE_UPDATED", function(unitPrice, totalPrice)
    local b = Trade.buying
    if not b or b.kind ~= "commodity" then return end
    b.unit, b.total, b.state = unitPrice, totalPrice, "confirm"
    fire()
end)

MR:On("COMMODITY_PRICE_UNAVAILABLE", function()
    if Trade.buying and Trade.buying.kind == "commodity" then
        Trade.buying = nil
        say("Those listings are gone - search again.")
        fire()
    end
end)

local function bought(b)
    local name = DB:Name(b.itemID) or ("item " .. b.itemID)
    say(string.format("Bought %s%s for %s.", b.qty and (b.qty .. "x ") or "", name, MR.Money(b.total or 0)), true)
    if MR.Ledger then
        local ok, err = pcall(MR.Ledger.AddBuy, MR.Ledger, b.itemID, b.got or b.qty or 1, b.total)
        if not ok then MR:Debug("ledger: " .. tostring(err)) end
    end
    if Trade.buying == b then Trade.buying = nil end
    if Trade.lateBuy == b then Trade.lateBuy = nil end
    fire()
    MR:Fire("TRADE_DONE", "buy", b.itemID, b.got or b.qty or 1)
end

MR:On("COMMODITY_PURCHASE_SUCCEEDED", function()
    local b = Trade.buying
    if b and b.kind == "commodity" then bought(b) end
end)
MR:On("COMMODITY_PURCHASE_FAILED", function()
    if Trade.buying and Trade.buying.kind == "commodity" then
        Trade.buying = nil
        say("Purchase failed - prices may have changed. Search again.")
        fire()
    end
end)
-- A buy we gave up on can still go through (slow server): count it then.
MR:On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(auctionID)
    local b = Trade.buying
    if b and b.kind == "item" and (auctionID == nil or auctionID == b.auctionID) then return bought(b) end
    local late = Trade.lateBuy
    if late and time() - late.gaveUpAt > 60 then Trade.lateBuy, late = nil, nil end
    if late and (auctionID == late.auctionID or (auctionID == nil and not b)) then bought(late) end
end)
local function buyFailed()
    local b = Trade.buying
    if not b then return end
    Trade.buying = nil
    if b.kind == "item" then Trade.lateBuy, b.gaveUpAt = b, time() end
    say("That listing just changed or sold - listings reloaded, try again.")
    fire()
    MR:Fire("TRADE_FAILED", b.itemID)
end
MR:On("AUCTION_HOUSE_SHOW_ERROR", buyFailed)
MR:On("UI_ERROR_MESSAGE", function(_, msg)
    if Trade.buying and Trade.buying.kind == "item" and type(msg) == "string"
        and (msg:lower():find("auction") or msg:lower():find("item not found")) then
        buyFailed()
    end
end)

---------------------------------------------------------------------------
-- Selling (OnClick only)
---------------------------------------------------------------------------
function Trade.DurationLabel(d)
    local g = ({ _G.AUCTION_DURATION_ONE, _G.AUCTION_DURATION_TWO, _G.AUCTION_DURATION_THREE })[d]
    if type(g) == "string" and g ~= "" then return g end
    if MR.isForever then return ({ "2 Hours", "8 Hours", "24 Hours" })[d] end
    return ({ "12 Hours", "24 Hours", "48 Hours" })[d]
end

function Trade:FindItem(itemID)
    local loc, total = nil, 0
    local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
    for bag = 0, last do
        for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID == itemID and not info.isBound then
                total = total + (info.stackCount or 1)
                if not loc and ItemLocation then loc = ItemLocation:CreateFromBagAndSlot(bag, slot) end
            end
        end
    end
    return loc, total
end

function Trade:IsCommodity(loc)
    if not loc or not AH.GetItemCommodityStatus then return false end
    local ok, status = pcall(AH.GetItemCommodityStatus, loc)
    local commodity = (Enum.ItemCommodityStatus and Enum.ItemCommodityStatus.Commodity) or 2
    return ok and status == commodity
end

function Trade.RoundPrice(copper)
    copper = math.floor(copper or 0)
    -- Forever takes copper prices.
    local copperOK = MR.isForever
    if not copperOK and AH and AH.SupportsCopperValues then
        local ok, v = pcall(AH.SupportsCopperValues)
        copperOK = ok and v
    end
    if copperOK then return math.max(1, copper) end
    return math.max(100, math.floor(copper / 100) * 100)
end

function Trade:Deposit(itemID, loc, duration, qty)
    if not loc then return nil end
    local ok, v
    if self:IsCommodity(loc) and AH.CalculateCommodityDeposit then
        ok, v = pcall(AH.CalculateCommodityDeposit, itemID, duration, qty)
    elseif AH.CalculateItemDeposit then
        ok, v = pcall(AH.CalculateItemDeposit, loc, duration, qty)
    end
    return ok and v or nil
end

local function post(confirm, p)
    local fn
    if p.commodity then
        fn = confirm and AH.ConfirmPostCommodity or AH.PostCommodity
        return pcall(fn, p.loc, p.duration, p.qty, p.unit)
    end
    fn = confirm and AH.ConfirmPostItem or AH.PostItem
    return pcall(fn, p.loc, p.duration, p.qty, p.bid, p.unit)
end

-- Seconds. Auto scans wait while trading; a download blocks posts.
Trade.ACTIVE_FOR = 120
function Trade:NoteActivity()
    self.activeAt = GetTime()
    if MR.Scanner and MR.Scanner.PauseForTrade then MR.Scanner:PauseForTrade() end
end
function Trade:RecentlyActive()
    if self.posting or self.buying then return true end
    return self.activeAt ~= nil and GetTime() - self.activeAt < self.ACTIVE_FOR
end

-- One request at a time. Posts sent while busy get dropped, so wait like Blizzard's window does.
function Trade:Ready()
    if MR.Scanner and MR.Scanner.state == "waiting" then return false end
    if not AH or not AH.IsThrottledMessageSystemReady then return true end
    local ok, ready = pcall(AH.IsThrottledMessageSystemReady)
    return not ok or ready ~= false
end

-- Seconds.
Trade.POST_TIMEOUT = 20
local function watchPost(p)
    p.sentAt = GetTime()
    local sentAt = p.sentAt
    C_Timer.After(Trade.POST_TIMEOUT, function()
        if Trade.posting ~= p or p.sentAt ~= sentAt or p.state ~= "wait" then return end
        Trade.posting = nil
        local _, have = Trade:FindItem(p.itemID)
        if (have or 0) < (p.haveBefore or 0) then
            say("The auction house didn't confirm the post, but the items left your bags: check My Auctions.")
            MR:Fire("TRADE_DONE", "post", p.itemID)
        else
            say("The auction house didn't answer - the item wasn't posted. Click Post again.")
        end
        fire()
    end)
end

-- opts: loc = bag slot, bid = starting bid. unitPrice nil = bid-only.
function Trade:Post(itemID, qty, unitPrice, duration, opts)
    if not self:Available() then return say("Open the auction house first.") end
    if self.posting then return end
    self:NoteActivity()
    if not self:Ready() then return say("The auction house is still busy - click Post again in a moment.") end
    local loc, have = self:FindItem(itemID)
    if opts and opts.loc and opts.loc.IsValid and opts.loc:IsValid() then loc = opts.loc end
    if not loc then return say("That item is no longer in your bags.") end
    qty = math.max(1, math.min(qty or 1, have))
    local p = {
        itemID = itemID, loc = loc, qty = qty, unit = unitPrice and Trade.RoundPrice(unitPrice) or nil, duration = duration or 2,
        commodity = self:IsCommodity(loc), haveBefore = have,
        bid = opts and opts.bid and opts.bid > 0 and Trade.RoundPrice(opts.bid) or nil,
    }
    Trade.preDeposit = { id = itemID, qty = qty, deposit = self:Deposit(itemID, loc, p.duration, qty), at = GetTime() }
    local ok, needsConfirm = post(false, p)
    if not ok then return say("Posting failed: " .. tostring(needsConfirm)) end
    if needsConfirm then
        p.state = "confirm"
    else
        p.state = "wait"
    end
    self.posting = p
    if p.state == "wait" then watchPost(p) end
    fire()
end

function Trade:ConfirmPost()
    local p = self.posting
    if not p or p.state ~= "confirm" then return end
    self:NoteActivity()
    if not self:Ready() then return say("The auction house is still busy - click Confirm again in a moment.") end
    local ok, err = post(true, p)
    if not ok then
        self.posting = nil
        fire()
        return say("Posting failed: " .. tostring(err))
    end
    p.state = "wait"
    watchPost(p)
    fire()
end

MR:On("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
    local p = Trade.posting
    if p and p.state == "wait" and p.sentAt and GetTime() - p.sentAt < 5 then
        Trade.posting = nil
        table.remove(Trade.pendingDeposits)
        say("The auction house was busy and didn't take the post. Click Post again.")
    end
    fire()
end)
for _, ev in ipairs({ "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED", "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED" }) do
    MR:On(ev, fire)
end

function Trade:CancelPost()
    if AH.CancelSell then pcall(AH.CancelSell) end
    self.posting = nil
    fire()
end

---------------------------------------------------------------------------
-- Deposits for the Ledger. Posts from any window are watched (hooked, never
-- changed) and saved once the auction exists.
---------------------------------------------------------------------------
local function locItemID(loc)
    if not loc then return nil end
    if C_Item and C_Item.GetItemID then
        local ok, id = pcall(C_Item.GetItemID, loc)
        if ok and type(id) == "number" and not MR.IsSecret(id) then return id end
    end
    if type(loc) == "table" and loc.GetBagAndSlot then
        local ok, bag, slot = pcall(loc.GetBagAndSlot, loc)
        if ok and bag and slot then
            local info = C_Container.GetContainerItemInfo(bag, slot)
            return info and info.itemID
        end
    end
end
Trade.pendingDeposits = {}
local function notePost(commodity, loc, duration, qty)
    local id = locItemID(loc)
    if not id then return end
    local dep
    -- The item may already be locked; use the sell panel's figure if it has one.
    local pre = Trade.preDeposit
    Trade.preDeposit = nil
    if pre and pre.id == id and pre.qty == qty and GetTime() - pre.at < 5 then dep = pre.deposit end
    if not dep then
        local ok, v
        if commodity and AH.CalculateCommodityDeposit then
            ok, v = pcall(AH.CalculateCommodityDeposit, id, duration, qty)
        elseif AH.CalculateItemDeposit then
            ok, v = pcall(AH.CalculateItemDeposit, loc, duration, qty)
        end
        if ok and type(v) == "number" and not MR.IsSecret(v) then dep = v end
    end
    local list = Trade.pendingDeposits
    while list[1] and GetTime() - list[1].at > 120 do table.remove(list, 1) end
    list[#list + 1] = { id = id, qty = qty, deposit = dep, at = GetTime() }
end
if AH and hooksecurefunc then
    if AH.PostItem then
        hooksecurefunc(AH, "PostItem", function(loc, duration, qty) pcall(notePost, false, loc, duration, qty) end)
    end
    if AH.PostCommodity then
        hooksecurefunc(AH, "PostCommodity", function(loc, duration, qty) pcall(notePost, true, loc, duration, qty) end)
    end
end
MR:On("AUCTION_HOUSE_AUCTION_CREATED", function()
    local d = table.remove(Trade.pendingDeposits, 1)
    if d and d.deposit and GetTime() - d.at < 120 and MR.Ledger then MR.Ledger:AddDeposit(d) end
end)

MR:On("AUCTION_HOUSE_AUCTION_CREATED", function()
    local p = Trade.posting
    if not p then return end
    local name = DB:Name(p.itemID) or ("item " .. p.itemID)
    if p.unit then
        say(string.format("Posted %dx %s at %s each.", p.qty, name, MR.Money(p.unit)), true)
    else
        say(string.format("Posted %dx %s (bid %s).", p.qty, name, MR.Money(p.bid or 0)), true)
    end
    Trade.posting = nil
    fire()
    MR:Fire("TRADE_DONE", "post", p.itemID)
end)
-- Refresh owned auctions shortly after any post so the Auctions tab stays current.
-- Batched; skipped during a full scan or while the AH is busy.
function Trade:OwnedSoon(tries)
    tries = tries or 0
    Trade.ownedToken = (Trade.ownedToken or 0) + 1
    local my = Trade.ownedToken
    C_Timer.After(tries == 0 and 2 or 5, function()
        if Trade.ownedToken ~= my or not Trade:Available() then return end
        local S = MR.Scanner
        if S and (S.job or not S:AHFree()) then
            if tries < 3 then Trade:OwnedSoon(tries + 1) end
            return
        end
        Trade:QueryOwned()
    end)
end
MR:On("AUCTION_HOUSE_AUCTION_CREATED", function() pcall(Trade.OwnedSoon, Trade) end)

MR:On("AUCTION_HOUSE_POST_ERROR", function()
    table.remove(Trade.pendingDeposits, 1)
    if Trade.posting then
        Trade.posting = nil
        say("The auction house refused the post.")
        fire()
    end
end)
MR:On("AUCTION_HOUSE_POST_WARNING", function()
    local p = Trade.posting
    if p and p.state == "wait" then
        p.state = "confirm"
        fire()
    end
end)

---------------------------------------------------------------------------
-- Your auctions
---------------------------------------------------------------------------
Trade.owned = {}

function Trade:QueryOwned()
    if not self:Available() or not AH.QueryOwnedAuctions then return end
    pcall(AH.QueryOwnedAuctions, {})
end

MR:On("OWNED_AUCTIONS_UPDATED", function()
    local list = {}
    for i = 1, (AH.GetNumOwnedAuctions() or 0) do
        local a = AH.GetOwnedAuctionInfo(i)
        if a and a.itemKey then
            local qty = (a.quantity and a.quantity > 0) and a.quantity or 1
            local sold = a.status == 1
            -- Active auctions are per item, sold ones are the total.
            local unit, total
            if a.buyoutAmount then
                if sold then
                    total, unit = a.buyoutAmount, a.buyoutAmount / qty
                else
                    unit, total = a.buyoutAmount, a.buyoutAmount * qty
                end
            end
            list[#list + 1] = {
                auctionID = a.auctionID, itemID = a.itemKey.itemID, link = a.itemLink, qty = qty,
                buyout = total, unit = unit,
                bid = a.bidAmount, sold = sold, timeLeft = a.timeLeftSeconds,
            }
        end
    end
    Trade.owned = list
    Trade.ownedTime = time()
    if MR.Sales then MR.Sales:OnOwned(list) end
    MR:Fire("OWNED_UPDATED")
end)

function Trade:CancelCost(auctionID)
    if not AH.GetCancelCost then return nil end
    local ok, v = pcall(AH.GetCancelCost, auctionID)
    return ok and v or nil
end

-- OnClick only.
function Trade:CancelAuction(auctionID)
    if not self:Available() then return say("Open the auction house first.") end
    self:NoteActivity()
    if AH.CanCancelAuction then
        local ok, can = pcall(AH.CanCancelAuction, auctionID)
        if ok and not can then return say("That auction can't be cancelled.") end
    end
    local ok, err = pcall(AH.CancelAuction, auctionID)
    if not ok then return say("Cancel failed: " .. tostring(err)) end
    Trade.cancelling = true
end

-- Also fires on a partial stack purchase.
MR:On("AUCTION_CANCELED", function()
    if not Trade.cancelling then return end
    Trade.cancelling = nil
    say("Auction cancelled.", true)
    C_Timer.After(0.5, function() Trade:QueryOwned() end)
end)

MR:On("AUCTION_HOUSE_CLOSED", function()
    Trade.search, Trade.buying, Trade.posting, Trade.browsing = nil, nil, nil, nil
    fire()
end)
