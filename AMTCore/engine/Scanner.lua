-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Advanced Market Tool: auction house scanning.
-- Full scan uses ReplicateItems (server allows ~1 per 15 min, AH open only),
-- processed a few ms per frame. Bag scan searches items one by one and has no cooldown.
local _, MR = ...

local Scanner = {}
MR.Scanner = Scanner

local AH = C_AuctionHouse
local DB = MR.Database
local FULL_COOLDOWN = 15 * 60
local WAIT_TIMEOUT = 90

Scanner.state = "idle"     -- idle | waiting | processing | finishing | bags
Scanner.ahOpen = false
Scanner.progress = 0
Scanner.status = ""

local worker = CreateFrame("Frame")
worker:Hide()

local function now() return debugprofilestop and debugprofilestop() or (GetTime() * 1000) end

local function setStatus(text, progress)
    Scanner.status = text or ""
    if progress then Scanner.progress = progress end
    MR:Fire("SCAN_PROGRESS")
end

function Scanner:IsBusy() return self.state ~= "idle" end

-- The 15 min limit starts after a scan succeeds, is shared with other addons and
-- survives /reload. No data back usually means we're still inside it.
local RETRY_STEPS = { 60, 5 * 60, 15 * 60 }
-- Retail: an unanswered request seems to restart the 15 min wait, so quick
-- retries can lock scans out for good. Wait it out fully.
Scanner.RETAIL_RETRY = 16 * 60
local function retryCooldown()
    if not MR.isForever then return Scanner.RETAIL_RETRY end
    local fails = (MR.db and MR.db.replicateFails) or 0
    if fails <= 0 then return RETRY_STEPS[1] end
    return RETRY_STEPS[math.min(fails, #RETRY_STEPS)]
end
function Scanner:CooldownLeft()
    local db = MR.db or {}
    local sinceOK = time() - (db.lastReplicate or 0)
    local sinceTry = time() - (db.lastReplicateTry or 0)
    return math.max(0, FULL_COOLDOWN - sinceOK, retryCooldown() - sinceTry)
end

-- Errors stop the scan with a message instead of a silent freeze.
local function guarded(fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then
            MR:Debug("scan: " .. tostring(err))
            Scanner:Stop("Scan error: " .. tostring(err) .. "  (type /amt status and send this to the author)")
        end
    end
end

-- Retail: Blizzard's hidden AH frame sends its own requests on open and a scan
-- sent then gets no answer. Seconds.
Scanner.RETAIL_SETTLE = 8
function Scanner:AHFree()
    if not AH or not AH.IsThrottledMessageSystemReady then return true end
    local ok, ready = pcall(AH.IsThrottledMessageSystemReady)
    return not ok or ready ~= false
end
function Scanner:RetailReady()
    if MR.isForever then return true end
    if GetTime() - (self.openedAt or 0) < self.RETAIL_SETTLE then return false end
    return self:AHFree()
end

function Scanner:CanFullScan()
    return self.ahOpen and self.state == "idle" and self:CooldownLeft() == 0 and AH and AH.ReplicateItems ~= nil
end

function Scanner:Stop(reason)
    worker:Hide()
    worker:SetScript("OnUpdate", nil)
    if self.ticker then self.ticker:Cancel(); self.ticker = nil end
    local was = self.state
    -- Retail: still counts against the 15 min if data had started arriving.
    if was == "waiting" and not MR.isForever and self.job and (self.job.lastNum or 0) > 0 then
        MR.db.lastReplicate = self.job.requested
    end
    self.state = "idle"
    self.job = nil
    self.bagJob = nil
    setStatus(reason or "", 0)
    if was ~= "idle" and reason then MR:Print(reason) end
    MR:Fire("SCAN_STATE")
end

-- Downloads block posting/buying. A stopped full scan resumes once trading goes quiet.
function Scanner:PauseForTrade()
    if self.state ~= "waiting" and self.state ~= "bags" then return false end
    local wasFull = self.state == "waiting"
    self:Stop()
    if wasFull then self.resumeScan = true end
    setStatus("Scan stopped while you sell or buy - it runs again when you're done", 0)
    return true
end

---------------------------------------------------------------------------
-- Full scan
---------------------------------------------------------------------------
function Scanner:StartFullScan(manual)
    if not AH or not AH.ReplicateItems then
        if manual then MR:Print("This client does not support full auction house scans.") end
        return
    end
    if not self.ahOpen then
        if manual then MR:Print("Open the auction house to scan.") end
        return
    end
    if self.state ~= "idle" then
        if manual then MR:Print("A scan is already running.") end
        return
    end
    local left = self:CooldownLeft()
    if left > 0 then
        if manual then
            MR:Print("Full scan available in " .. MR.Clock(left) .. ". Use Scan Bags for a quick refresh of your items.")
        end
        return
    end
    if manual and not MR.isForever and not self:AHFree() then
        MR:Print("The auction house is busy - click Full Scan again in a moment.")
        return
    end

    self.state = "waiting"
    self.job = { requested = time(), gotEvent = false, lastNum = -1, stable = 0, polls = 0, manual = manual }
    MR.db.lastReplicateTry = time()
    setStatus("Requesting auction data...", 0)
    if manual then
        MR:Print("Scanning the auction house... prices fill in when it finishes (watch the bar at the bottom of the window).")
    end
    MR:Fire("SCAN_STATE")

    local ok, err = pcall(AH.ReplicateItems)
    if not ok then
        self:Stop("Full scan failed: " .. tostring(err))
        return
    end

    -- Poll until the count settles. The update event can fire many times, or never.
    self.ticker = C_Timer.NewTicker(1, function() Scanner:PollReplicate() end)
end

function Scanner:PollReplicate()
    local job = self.job
    if self.state ~= "waiting" or not job then return end
    job.polls = job.polls + 1
    local ok, num = pcall(AH.GetNumReplicateItems)
    num = ok and num or 0
    if num > 0 and num == job.lastNum then
        job.stable = job.stable + 1
    else
        job.stable = 0
    end
    job.lastNum = num
    setStatus(num > 0 and ("Receiving auction data... " .. MR.Commas(num) .. " listings") or "Waiting for the server...", 0)

    local needed = job.gotEvent and 2 or 4
    if num > 0 and job.stable >= needed then
        if self.ticker then self.ticker:Cancel(); self.ticker = nil end
        self:BeginProcessing(num)
    -- Retail sends hundreds of thousands of listings; keep waiting up to 5 min while they arrive.
    elseif job.polls >= ((not MR.isForever and num > 0) and 300 or WAIT_TIMEOUT) then
        MR.db.replicateFails = (MR.db.replicateFails or 0) + 1
        -- Count from now, not the request, or the next try fires immediately forever.
        MR.db.lastReplicateTry = time()
        local wait = MR.Clock(retryCooldown())
        local msg = "The server didn't send auction data. It allows one full scan every 15 minutes, shared with other addons. Next try in "
            .. wait .. " - or use Scan Bags."
        if job.manual or MR.db.replicateFails == 1 then
            self:Stop(msg)
        else
            self:Stop()
            setStatus("No auction data from the server - next try in " .. wait, 0)
        end
    end
end

MR:On("REPLICATE_ITEM_LIST_UPDATE", function()
    if Scanner.state == "waiting" and Scanner.job then Scanner.job.gotEvent = true end
end)

local GetInfo = AH and AH.GetReplicateItemInfo
local GetTimeLeft = AH and AH.GetReplicateItemTimeLeft

-- Type-checked; itemID falls back to the link in case the return order differs.
local function readListing(i)
    local r = { pcall(GetInfo, i) }
    if not r[1] then return nil end
    if i == 0 then Scanner.lastShape = r end
    -- name, texture, count, quality, usable, level, levelType, minBid, minIncrement,
    -- buyout, bidAmount, highBidder, bidderFullName, owner, ownerFullName, saleStatus, itemID, hasAllInfo
    local name, texture, count, quality, minBid, buyout, itemID, hasAll = r[2], r[3], r[4], r[5], r[9], r[11], r[18], r[19]
    if type(itemID) ~= "number" and AH.GetReplicateItemLink then
        local okL, link = pcall(AH.GetReplicateItemLink, i)
        itemID = okL and MR.ItemID(link) or nil
    end
    if type(count) ~= "number" or count < 1 then count = 1 end
    if type(buyout) ~= "number" then buyout = 0 end
    if type(minBid) ~= "number" then minBid = 0 end
    if type(name) ~= "string" then name = nil end
    -- Bonus versions ("of Spirit") keep their own link so tooltips show the right stats.
    local job = Scanner.job
    if name and itemID and job and AH.GetReplicateItemLink then
        job.seenNames = job.seenNames or {}
        if not job.seenNames[name] then
            job.seenNames[name] = true
            local base = MR.Database:Name(itemID)
            if base and base ~= name then
                local okL, link = pcall(AH.GetReplicateItemLink, i)
                if okL and link then MR.RememberLink(itemID, MR.LinkSuffix(link), link) end
            end
        end
    end
    return itemID, name, texture, count, quality, minBid, buyout, hasAll, r
end
Scanner.ReadListing = readListing

function Scanner:BeginProcessing(num)
    local job = self.job
    job.num = num
    job.index = 0
    job.groups = {}
    job.started = time()
    job.missing = 0
    self.state = "processing"
    MR.db.lastReplicate = job.requested -- server accepted it
    MR.db.replicateFails = 0
    MR:Fire("SCAN_STATE")

    local budget = MR.db.settings.scanBudgetMs or 8
    worker:SetScript("OnUpdate", guarded(function()
        local t0 = now()
        local groups = job.groups
        while job.index < job.num do
            local i = job.index
            local itemID, name, texture, count, quality, minBid, buyout, hasAll, raw = readListing(i)
            if itemID then
                local g = groups[itemID]
                if not g then
                    g = { list = {} }
                    groups[itemID] = g
                end
                count = (count and count > 0) and count or 1
                local band, known = 1, false
                if GetTimeLeft then
                    local okT, tl = pcall(GetTimeLeft, i)
                    if okT and type(tl) == "number" then
                        -- Forever bands are 1-4, Retail 0-3.
                        if MR.isForever then tl = tl - 1 end
                        band, known = math.max(0, math.min(3, math.floor(tl))), true
                    end
                end
                if buyout and buyout > 0 then
                    local unit = buyout / count
                    -- Names only where they differ: suffix versions ("of the Monkey").
                    local other
                    if name and not g.first then
                        g.first = name
                    elseif name and name ~= g.first then
                        other = name
                        g.versions = true
                    end
                    g.list[#g.list + 1] = { unit, count, other }
                    if known and (not g.minUnit or unit < g.minUnit) then g.minUnit, g.tl = unit, band end
                end
                if hasAll and name and name ~= "" and not g.name then
                    g.name, g.quality, g.texture = name, quality, texture
                end
            else
                job.missing = job.missing + 1
            end
            job.index = i + 1
            if now() - t0 > budget then break end
        end

        setStatus(string.format("Reading listings %s / %s", MR.Commas(job.index), MR.Commas(job.num)), job.index / job.num * 0.8)

        if job.index >= job.num then
            -- Mostly failed reads = AH closed and the snapshot is gone.
            if job.missing > job.num * 0.5 then
                Scanner:Stop(string.format("Scan stopped: %s of %s listings couldn't be read. Keep the auction house open until the scan finishes (type /amt status for details).",
                    MR.Commas(job.missing), MR.Commas(job.num)))
                return
            end
            Scanner:FinishFull()
        end
    end))
    worker:Show()
end

function Scanner:FinishFull()
    local job = self.job
    self.state = "finishing"
    local ts = job.requested
    local market = MR.market

    -- Also items that were listed before and aren't now.
    local ids = {}
    for id in pairs(job.groups) do ids[#ids + 1] = id end
    for id, it in pairs(market.items) do
        if not job.groups[id] and it.cur and (it.cur.qty or 0) > 0 then ids[#ids + 1] = id end
    end

    local k, total = 0, #ids
    local budget = MR.db.settings.scanBudgetMs or 8

    -- No sales estimate from full scans; diffing two scans wasn't accurate enough.
    local function recordOne(id)
        local g = job.groups[id]
        local stats
        if g and #g.list > 0 then
            stats = DB:Analyze(id, g.list)
            if stats then stats[9] = g.tl end
        end
        local meta = g and g.name and { name = g.name, quality = g.quality, texture = g.texture } or nil
        DB:Record(id, stats, ts, nil, meta, true)
        DB:SaveListings(id, ts, DB.ListingSnapshot(g and g.list, stats and stats[1]), "")
        DB:RecordVersions(id, g and g.list, g and g.first, ts, g and g.versions)
    end

    worker:SetScript("OnUpdate", guarded(function()
        local t0 = now()
        while k < total do
            k = k + 1
            local ok, err = pcall(recordOne, ids[k])
            if not ok then
                job.errors = (job.errors or 0) + 1
                if job.errors <= 3 then MR:Debug("item " .. tostring(ids[k]) .. ": " .. tostring(err)) end
            end
            if now() - t0 > budget then break end
        end
        setStatus(string.format("Updating prices %d%%", math.floor(k / math.max(total, 1) * 100)), 0.8 + 0.2 * k / math.max(total, 1))

        if k >= total then
            worker:SetScript("OnUpdate", nil)
            worker:Hide()
            market.lastFull = ts
            local nItems = 0
            for _ in pairs(job.groups) do nItems = nItems + 1 end
            DB:LogScan({ ts = ts, kind = "full", auctions = job.num, items = nItems,
                unread = job.missing > 0 and job.missing or nil, secs = time() - job.started })
            Scanner.state = "idle"
            Scanner.job = nil
            setStatus("", 0)
            MR:Notice(string.format("Scan complete: %s listings, %s items priced.", MR.Commas(job.num), MR.Commas(nItems)))
            MR:Fire("SCAN_STATE")
            MR:Fire("DATA_UPDATED")
            MR:Fire("FULL_SCAN_DONE", ts, nItems)
            Scanner:ResolveNames()
        end
    end))
    worker:Show()
end

---------------------------------------------------------------------------
-- /amt status
---------------------------------------------------------------------------
function Scanner:Report()
    local p = function(...) MR:Print(...) end
    local db = MR.db
    p(string.format("Client: interface %s (%s)  -  market %s", tostring(MR.toc), MR.isForever and "Forever" or (MR.isRetail and "Retail" or "other"), MR:MarketLabel()))
    local function shown(f)
        local ok, v = pcall(f or function() return nil end)
        if not ok then return "error" end
        if MR.IsSecret(v) then return "hidden" end
        return v == nil and "nil" or ("'" .. tostring(v) .. "'")
    end
    local fromGame = MR.RealmName()
    local realm = MR:RealmKey():match("^(.*)%-[^%-]+$") or MR:RealmKey()
    local source = fromGame and "from the game" or "the game gives no name right now: using the saved one"
    if MR.isForever then
        p(string.format("Your server: %s (%s)  -  shares prices with every Forever server of %s",
            MR.ServerLabel(realm), source, MR:MarketLabel()))
    else
        p(string.format("Your realm: %s (%s)", realm, source))
    end
    p(string.format("  game says: normalized %s, name %s  -  market key %s", shown(GetNormalizedRealmName), shown(GetRealmName),
        tostring(MR:MarketKey())))
    p(string.format("Auction house open: %s  -  scanner: %s %s", tostring(self.ahOpen), self.state, self.status ~= "" and ("(" .. self.status .. ")") or ""))
    p(string.format("Items with prices: %s  -  last full scan: %s  -  next allowed in %s",
        MR.Commas(MR.Database:Count()), MR.Ago(MR.market and MR.market.lastFull), MR.Clock(self:CooldownLeft())))
    p(string.format("Last scan request: %s  -  last accepted: %s  -  unanswered tries in a row: %d",
        MR.Ago(db.lastReplicateTry), MR.Ago(db.lastReplicate), db.replicateFails or 0))
    local scans = MR.market and MR.market.scans or {}
    if scans[1] then
        local s = scans[1]
        p(string.format("Last logged scan: %s, %s, %s listings, %s items", s.kind, MR.Ago(s.ts), MR.Commas(s.auctions or 0), MR.Commas(s.items or 0)))
    else
        p("No scans logged yet.")
    end
    if AH then
        p(string.format("API: ReplicateItems=%s SendSearchQuery=%s SendBrowseQuery=%s",
            tostring(AH.ReplicateItems ~= nil), tostring(AH.SendSearchQuery ~= nil), tostring(AH.SendBrowseQuery ~= nil)))
        local ok, n = pcall(AH.GetNumReplicateItems)
        p("Replicate listings available right now: " .. tostring(ok and n or ("error: " .. tostring(n))))
        if ok and n and n > 0 then readListing(0) end
    end
    local r = self.lastShape
    if r then
        local parts = {}
        for i = 2, math.min(#r, 20) do
            local v = r[i]
            parts[#parts + 1] = (i - 1) .. "=" .. (type(v) == "string" and ('"' .. v:sub(1, 12) .. '"') or tostring(v))
        end
        p("First listing fields: " .. table.concat(parts, " "))
    end
    local log = MR.debugLog
    for i = math.max(1, #log - 4), #log do p("log: " .. log[i]) end
end

---------------------------------------------------------------------------
-- Names arrive async; fill them in so search works.
local nameFlush = false
function Scanner:ResolveNames()
    local queue = {}
    for id, it in pairs(MR.market.items) do
        if not it.n or not it.v then queue[#queue + 1] = id end
    end
    local i = 0
    if Scanner.resolver then Scanner.resolver:Cancel() end
    local resolver = C_Timer.NewTicker(0.1, function(t)
        for _ = 1, 40 do
            i = i + 1
            local id = queue[i]
            if not id then t:Cancel(); return end
            DB:Name(id)
        end
    end)
    Scanner.resolver = resolver
end

MR:On("ITEM_DATA_LOAD_RESULT", function(itemID, success)
    if not success or not MR.market then return end
    local it = MR.market.items[itemID]
    if it and not it.n then
        DB:Name(itemID)
        if not nameFlush then
            nameFlush = true
            C_Timer.After(1, function()
                nameFlush = false
                MR:Fire("NAMES_UPDATED")
            end)
        end
    end
end)

---------------------------------------------------------------------------
-- Bag scan (per-item search)
---------------------------------------------------------------------------
local SEARCH_TIMEOUT = 4

function Scanner.JobName(label)
    if label == "watchlist" then return "Watchlist" end
    if label == "lists" then return "My Lists" end
    if label == "recipe" then return "Recipe" end
    return "Bag"
end

-- label: "bags", "lists", "recipe"
function Scanner:StartBagScan(ids, label)
    label = label or "bags"
    if not AH or not AH.SendSearchQuery then
        MR:Print("This client does not support item searches.")
        return
    end
    if not self.ahOpen then
        MR:Print("Open the auction house to scan your " .. label .. ".")
        return
    end
    if self.state ~= "idle" then
        MR:Print("A scan is already running.")
        return
    end
    if MR.Trade and MR.Trade:IsSearching() then
        MR:Print("Wait for the current auction house search to finish.")
        return
    end
    ids = ids or MR.Bags:SellableIDs()
    if #ids == 0 then
        MR:Print(label == "bags" and "Nothing in your bags can be sold on the auction house." or ("Your " .. label .. " is empty."))
        return
    end
    self.state = "bags"
    self.bagJob = { ids = ids, i = 0, priced = 0, started = time(), label = label }
    setStatus("Scanning " .. label .. " 0 / " .. #ids, 0)
    MR:Fire("SCAN_STATE")
    self:NextBagItem()
end

local function commodityListings(itemID)
    local listings = {}
    local n = AH.GetNumCommoditySearchResults(itemID) or 0
    for i = 1, n do
        local r = AH.GetCommoditySearchResultInfo(itemID, i)
        if r and r.unitPrice and r.unitPrice > 0 then
            listings[#listings + 1] = { r.unitPrice, r.quantity or 1 }
        end
    end
    return listings
end

local function itemListings(itemKey)
    local listings = {}
    local n = AH.GetNumItemSearchResults(itemKey) or 0
    for i = 1, n do
        local r = AH.GetItemSearchResultInfo(itemKey, i)
        if r and r.buyoutAmount and r.buyoutAmount > 0 then
            local q = (r.quantity and r.quantity > 0) and r.quantity or 1
            listings[#listings + 1] = { r.buyoutAmount / q, q }
        end
    end
    return listings
end

local finishBagItem

function Scanner:NextBagItem()
    local job = self.bagJob
    if self.state ~= "bags" or not job then return end
    if not self.ahOpen then
        self:Stop(Scanner.JobName(Scanner.bagJob and Scanner.bagJob.label) .. " scan stopped: the auction house was closed.")
        return
    end
    if AH.IsThrottledMessageSystemReady and not AH.IsThrottledMessageSystemReady() then
        C_Timer.After(0.25, function() Scanner:NextBagItem() end)
        return
    end
    job.i = job.i + 1
    local id = job.ids[job.i]
    if not id then
        self.state = "idle"
        self.bagJob = nil
        setStatus("", 0)
        DB:LogScan({ ts = time(), kind = "bags", items = job.priced, secs = time() - job.started })
        MR:Notice(string.format("%s scan complete: %d of %d items have listings.",
            Scanner.JobName(job.label), job.priced, #job.ids))
        MR:Fire("SCAN_STATE")
        MR:Fire("DATA_UPDATED")
        return
    end
    setStatus(string.format("Scanning %s %d / %d", job.label == "lists" and "My Lists" or job.label or "bags", job.i, #job.ids), (job.i - 1) / #job.ids)

    local key = AH.MakeItemKey(id)
    job.current = id
    job.key = key
    job.token = (job.token or 0) + 1
    local token = job.token
    local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
    local ok = pcall(AH.SendSearchQuery, key, sorts, true)
    if not ok then
        C_Timer.After(0.2, function() Scanner:NextBagItem() end)
        return
    end
    -- No answer in time: skip the item and keep what we knew. Recording
    -- "none listed" here would mark it gone (and share that) when the
    -- server was only slow.
    C_Timer.After(SEARCH_TIMEOUT, function()
        if Scanner.bagJob ~= job or job.token ~= token then return end
        -- The answer may be complete without an update (nothing listed).
        local function full(fn, arg)
            if not fn then return false end
            local ok, has = pcall(fn, arg)
            return ok and has == true
        end
        if full(AH.HasFullCommoditySearchResults, id) then
            finishBagItem(commodityListings(id))
        elseif full(AH.HasFullItemSearchResults, key) then
            finishBagItem(itemListings(key))
        else
            job.current = nil
            job.timedOut = (job.timedOut or 0) + 1
            Scanner:NextBagItem()
        end
    end)
end

function finishBagItem(listings)
    local job = Scanner.bagJob
    local id = job.current
    -- The game can report results for one search more than once.
    job.current = nil
    job.token = (job.token or 0) + 1
    local stats = DB:Analyze(id, listings)
    if stats then job.priced = job.priced + 1 end
    local info = MR.ItemInfo(id)
    local meta = info and { name = info.name, quality = info.quality, texture = info.texture } or nil
    DB:Record(id, stats, time(), nil, meta, true)
    DB:SaveListings(id, time(), DB.ListingSnapshot(listings, stats and stats[1]), "")
    if stats then MR:Fire("PRICE_SEEN", id) end
    C_Timer.After(0.1, function() Scanner:NextBagItem() end)
end

MR:On("COMMODITY_SEARCH_RESULTS_UPDATED", function(itemID)
    local job = Scanner.bagJob
    if Scanner.state ~= "bags" or not job or not itemID or itemID ~= job.current then return end
    finishBagItem(commodityListings(itemID))
end)

MR:On("ITEM_SEARCH_RESULTS_UPDATED", function(itemKey)
    local job = Scanner.bagJob
    if Scanner.state ~= "bags" or not job or not itemKey or itemKey.itemID ~= job.current then return end
    finishBagItem(itemListings(itemKey))
end)

---------------------------------------------------------------------------
-- Auction house open/close and background auto-scanning
---------------------------------------------------------------------------
local autoTicker

-- Blizzard's window needs the connection; drop a waiting automatic scan.
MR:RegisterCallback("SETTINGS_CHANGED", function()
    if MR.db and not MR:ReplacesAH() and Scanner.state == "waiting"
        and Scanner.job and not Scanner.job.manual then
        Scanner:Stop()
    end
end)

-- Seconds.
Scanner.FULL_DUE = 45 * 60
function Scanner:FullScanDue()
    local last = MR.market and MR.market.lastFull
    return not last or time() - last >= self.FULL_DUE
end

-- Skip when shared or recent prices already cover most items. Buying always
-- searches live first, so it never relies on these.
function Scanner:AutoScanWanted()
    local s = MR.db.settings
    if not MR:ReplacesAH() or not self:CanFullScan() then return false end
    if not self:RetailReady() then return false end
    if MR.Trade and MR.Trade.RecentlyActive and MR.Trade:RecentlyActive() then
        local text = "Full scan waits while you're selling or buying"
        if self.status ~= text then setStatus(text, 0) end
        return false
    end
    if self:FullScanDue() then return true end
    if s.skipFreshScan and MR.Share and MR.Share.FreshEnough then
        local ok, fresh, c = pcall(MR.Share.FreshEnough, MR.Share)
        if ok and fresh then
            local text = string.format("Prices are fresh (%d%% updated in the last 2 hours%s) - no full scan needed",
                math.floor(c.share * 100 + 0.5), c.shared > 0 and ", shared by other players" or "")
            if self.state == "idle" and self.status ~= text then setStatus(text, 0) end
            self.skippedFresh = (self.skippedFresh or 0) + 1
            return false
        end
    end
    return true
end

MR:On("AUCTION_HOUSE_SHOW", function()
    Scanner.ahOpen = true
    Scanner.openedAt = GetTime()
    MR:Fire("AH_STATE")
    local s = MR.db.settings
    -- Only auto-scan while our window replaces Blizzard's; its searches would go unanswered.
    Scanner.openScanDue = s.autoScan and MR:ReplacesAH() and Scanner:FullScanDue() or nil
    if s.autoScan and MR:ReplacesAH() then
        local function try(n)
            if not Scanner.ahOpen then return end
            if Scanner:AutoScanWanted() then
                Scanner:StartFullScan(false)
            elseif not MR.isForever and Scanner:CanFullScan() and not Scanner:RetailReady() and n < 15 then
                C_Timer.After(2, function() try(n + 1) end)
            end
        end
        C_Timer.After(MR.isForever and 1.5 or Scanner.RETAIL_SETTLE, function() try(0) end)
    end
    if autoTicker then autoTicker:Cancel() end
    autoTicker = C_Timer.NewTicker(5, function()
        if not Scanner.ahOpen then return end
        MR:Fire("SCAN_TICK")
        if Scanner.openScanDue and not Scanner:FullScanDue() then Scanner.openScanDue = nil end
        if (MR.db.settings.autoRescan or Scanner.openScanDue or Scanner.resumeScan) and Scanner:AutoScanWanted() then
            Scanner.resumeScan = nil
            Scanner:StartFullScan(false)
        end
    end)
end)

MR:On("AUCTION_HOUSE_CLOSED", function()
    Scanner.ahOpen = false
    Scanner.resumeScan = nil
    if autoTicker then autoTicker:Cancel(); autoTicker = nil end
    if Scanner.state == "waiting" then
        Scanner:Stop("Scan cancelled: the auction house was closed.")
    elseif Scanner.state == "bags" then
        Scanner:Stop(Scanner.JobName(Scanner.bagJob and Scanner.bagJob.label) .. " scan stopped: the auction house was closed.")
    end
    MR:Fire("AH_STATE")
end)
