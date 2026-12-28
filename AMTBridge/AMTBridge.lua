-- AMT Bridge: Advanced Market Tool's prices for addons that read Auctionator.
--
-- Some addons (Forever Portfolio) don't only ask Auctionator for a price
-- (Auctionator.API.v1, which Advanced Market Tool already answers while
-- Auctionator is off), they also read its price database directly
-- (Auctionator.Database.db: per item the last price "m" and per day the
-- lowest "l", highest "h" and quantity listed "a") and follow its scans
-- (Auctionator.EventBus, FullScan.Events.ScanComplete). This addon provides
-- those from Advanced Market Tool's data, in one of two ways:
--
--   Auctionator turned off (recommended, AMT is the auction tool): AMT's
--   stand-in "Auctionator" gets a Database whose entries are worked out from
--   AMT's prices and history when something reads them, and an EventBus that
--   says "full scan complete" when AMT finishes one. Addons that start
--   Auctionator's full scan (Crafter's Journal) start AMT's.
--
--   Auctionator turned on: AMT's prices (your scans and the ones other
--   players share) are written into Auctionator's real database, and days of
--   history Auctionator lacks are filled in from AMT's.
--
-- Nothing of Auctionator or Advanced Market Tool is changed on disk.
--
-- Mail.lua keeps AMT from counting one auction mail once per stack taken.
--
-- /amtbridge          status
-- /amtbridge list     Crafter's Journal's shopping list on AMT's (List.lua)
-- /amtbridge options  settings page (Options.lua)

local ADDON_NAME, ns = ...
local MR = _G.AdvancedMarketTool
local DB = MR and MR.Database

ns.DEFAULTS = {
    basis = "lowest",     -- "lowest": lowest buyout (Auctionator's meaning); "market": AMT's market value
    notifyScans = true,   -- tell Auctionator readers when AMT finishes a full scan (Auctionator off)
    notifyShared = false, -- ... and when other players' prices arrive (at most every 15 minutes)
    feedReal = true,      -- Auctionator on: write AMT's prices into its database
    listSync = true,      -- Crafter's Journal's shopping list on AMT's Shopping List (List.lua)
    recipeHelp = true,    -- bag and bank amounts and the shopping list button in the profession window (Recipe.lua)
}

local floor, max = math.floor, math.max
local DAY = 86400
-- Auctionator counts days from local midnight, 1 January 2020; AMT counts
-- UTC days since 1970. An AMT day is put on the Auctionator day its noon
-- falls in, so different days never land on the same one.
local SCAN_DAY_0 = time({ year = 2020, month = 1, day = 1, hour = 0 })
local function AucDayOfTime(t) return floor((t - SCAN_DAY_0) / DAY) end
local function AucDay(amtDay) return AucDayOfTime(amtDay * DAY + DAY / 2) end
local function AucToday() return AucDayOfTime(time()) end

local db
local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff3987e5AMT Bridge:|r " .. msg)
end
ns.Print = Print

local function Ready()
    return MR and MR.db and MR.market and MR.market.items and DB and DB.EachDay and true or false
end

---------------------------------------------------------------------------
-- Prices in Auctionator's terms
---------------------------------------------------------------------------
local function Basis() return db and db.basis or ns.DEFAULTS.basis end

-- The current price of an item from AMT's it.cur, in copper.
local function CurPrice(cur)
    if not cur then return nil end
    local p
    if Basis() == "market" then p = cur.m or cur.min else p = cur.min or cur.m end
    if type(p) == "number" and p > 0 then return floor(p) end
    return nil
end

-- One AMT day (market value, lowest) as Auctionator's (lowest, highest).
local function DayPrices(m, lo)
    if Basis() == "market" then
        local p = m or lo
        return p, p
    end
    local p, top = lo or m, m or lo
    if p and top and top < p then top = p end
    return p, top
end

-- Every day AMT has for an item, as Auctionator's h / l / a tables.
-- fromAucDay: skip days before it (nil = all).
local function DaysOf(it, fromAucDay, h, l, a)
    local newest
    DB.EachDay(it, nil, function(day, m, lo, q)
        local ad = AucDay(day)
        if fromAucDay and ad < fromAucDay then return true end -- newest first: the rest are older
        local p, top = DayPrices(m, lo)
        if p and p > 0 then
            local k = tostring(ad)
            h[k] = floor(top)
            if p < top then l[k] = floor(p) end
            if q then a[k] = floor(q) end
            newest = newest or p
        end
    end)
    return newest
end

---------------------------------------------------------------------------
-- Auctionator off: a Database and EventBus for AMT's stand-in
---------------------------------------------------------------------------
-- Entries look like Auctionator's ({ m, h, l, a }) but are worked out from
-- AMT's data the first time one of those fields is read, and again after
-- AMT's prices change. The db table itself only ever gains keys, so an
-- addon walking it with next() over several frames never loses its place.
local entries = {}          -- Auctionator.Database.db
local itemOf = setmetatable({}, { __mode = "k" }) -- entry -> itemID
local built = setmetatable({}, { __mode = "k" })  -- entry -> { v, m, h, l, a }
local version, entryCount = 0, 0

local FIELDS = { m = true, h = true, l = true, a = true }

local function Build(e)
    local c = built[e]
    if c and c.v == version then return c end
    c = { v = version, h = {}, l = {}, a = {} }
    local it = Ready() and DB:Item(itemOf[e])
    if it then
        local newest = DaysOf(it, nil, c.h, c.l, c.a)
        c.m = CurPrice(it.cur) or newest
    end
    built[e] = c
    return c
end

local entryMeta = {
    __index = function(e, k)
        if not FIELDS[k] then return nil end
        return Build(e)[k]
    end,
    __newindex = function() end, -- read-only, like a view
}

-- Add an entry for every item AMT knows that isn't there yet.
local function RefreshKeys()
    if not Ready() then return end
    for id in pairs(MR.market.items) do
        local n = tonumber(id)
        if n then
            local k = tostring(n)
            if not entries[k] then
                local e = setmetatable({}, entryMeta)
                itemOf[e] = n
                rawset(entries, k, e)
                entryCount = entryCount + 1
            end
        end
    end
end

local Database = { db = entries }
function Database:GetPrice(dbKey)
    local e = self.db[dbKey]
    return e and e.m
end
function Database:GetFirstPrice(dbKeys)
    for _, k in ipairs(dbKeys or {}) do
        local p = self:GetPrice(k)
        if p then return p end
    end
    return nil
end
function Database:GetItemCount() return entryCount end
function Database:GetPriceAge(dbKey)
    local e = self.db[dbKey]
    if not e then return nil end
    local newest
    for day in pairs(e.h) do
        local n = tonumber(day)
        if n and (not newest or n > newest) then newest = n end
    end
    return newest and (AucToday() - newest) or nil
end
function Database:GetPriceHistory(dbKey)
    local e = self.db[dbKey]
    if not e then return {} end
    local days = {}
    for day in pairs(e.h) do days[#days + 1] = tonumber(day) end
    table.sort(days, function(x, y) return x > y end)
    local out = {}
    for _, d in ipairs(days) do
        local k = tostring(d)
        out[#out + 1] = {
            date = date("%Y-%m-%d", d * DAY + SCAN_DAY_0), rawDay = d,
            minSeen = e.l[k] or e.h[k], maxSeen = e.h[k], available = e.a[k],
        }
    end
    return out
end
function Database:GetMeanPrice(dbKey, days)
    local e = self.db[dbKey]
    if not e or not days or days < 0 then return nil end
    local today, total, count = AucToday(), 0, 0
    for d = today - days + 1, today do
        local k = tostring(d)
        local v = e.l[k] or e.h[k]
        if v then total, count = total + v, count + 1 end
    end
    return count > 0 and floor(total / count) or nil
end

-- Auctionator's event bus: listener:ReceiveEvent(eventName, ...).
local SCAN_COMPLETE = "full_scan_complete"
local listeners = {}
local EventBus = {}
function EventBus:Register(listener, eventNames)
    for _, ev in ipairs(eventNames or {}) do
        listeners[ev] = listeners[ev] or {}
        table.insert(listeners[ev], listener)
    end
    return self
end
function EventBus:Unregister(listener, eventNames)
    for _, ev in ipairs(eventNames or {}) do
        local list = listeners[ev]
        for i = list and #list or 0, 1, -1 do
            if list[i] == listener then table.remove(list, i) end
        end
    end
    return self
end
function EventBus:Fire(_, ev, ...)
    local list = listeners[ev]
    if not list then return end
    for i = 1, #list do
        local l = list[i]
        if l and l.ReceiveEvent then
            local ok, err = pcall(l.ReceiveEvent, l, ev, ...)
            if not ok then
                local report = geterrorhandler and geterrorhandler()
                if report then pcall(report, err) end
            end
        end
    end
end

-- Is the real Auctionator loaded / turned on for this character?
local function AuctionatorLoaded()
    local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    return f and f("Auctionator") and true or false
end
local function AuctionatorEnabled()
    local who = UnitName("player")
    if C_AddOns and C_AddOns.GetAddOnEnableState then
        local ok, st = pcall(C_AddOns.GetAddOnEnableState, "Auctionator", who)
        if ok and type(st) == "number" then return st > 0 end
    end
    if GetAddOnEnableState then
        local ok, st = pcall(GetAddOnEnableState, who, "Auctionator")
        if ok and type(st) == "number" then return st > 0 end
    end
    return false
end
ns.AuctionatorLoaded, ns.AuctionatorEnabled = AuctionatorLoaded, AuctionatorEnabled

-- Which Auctionator other addons see.
local ownStandIn -- ours, when AMT didn't make one
local function Mode()
    if Auctionator == nil then return "none" end
    if AuctionatorLoaded() and Auctionator ~= ownStandIn and Auctionator ~= (MR and MR.AuctionatorStandIn) then
        return "real"
    end
    if Auctionator.Database == Database then return "standin" end
    if Auctionator == ownStandIn or (MR and Auctionator == MR.AuctionatorStandIn) then return "standin" end
    return "real"
end
ns.Mode = Mode

-- Auctionator's published price functions answered from AMT, for when AMT
-- didn't set up its own stand-in (it decides at its load whether
-- Auctionator is installed; Forever's client can answer that differently).
local function BuildV1()
    local API = MR.API
    local function idOf(item)
        if type(item) == "number" then return item end
        if type(item) == "string" then return tonumber(item:match("item:(%d+)")) end
    end
    local function price(item)
        local id = idOf(item)
        if not id then return nil end
        if Basis() == "market" and API.GetMarketValue then
            local v = API.GetMarketValue(id)
            if v then return v end
        end
        return API.GetPrice and API.GetPrice(id) or nil
    end
    local function age(item)
        local s = API.GetPriceAge and API.GetPriceAge(idOf(item) or 0)
        if not s then return nil end
        local d = floor(s / DAY)
        return d <= 21 and d or nil
    end
    local function vendor(item)
        local id = idOf(item)
        return id and API.GetVendorPrice and API.GetVendorPrice(id) or nil
    end
    local function search(_, terms)
        if not (MR.Scanner and MR.Scanner.ahOpen and MR.MainFrame) or type(terms) ~= "table" then return end
        local first = terms[1]
        if type(first) == "table" then first = first.searchString end
        if type(first) ~= "string" or first == "" then return end
        first = first:match('^"?([^";]*)') or first
        pcall(function()
            MR.MainFrame:Create():Show()
            MR.MainFrame:Select("browse")
            local browse = MR.MainFrame.tabs.browse and MR.MainFrame.tabs.browse.frame
            if browse and browse.SearchFor then browse:SearchFor(first) end
        end)
    end
    local v1 = {}
    v1.GetAuctionPriceByItemID = function(_, id) return price(id) end
    v1.GetAuctionPriceByItemLink = function(_, link) return price(link) end
    v1.GetAuctionAgeByItemID = function(_, id) return age(id) end
    v1.GetAuctionAgeByItemLink = function(_, link) return age(link) end
    v1.GetVendorPriceByItemID = function(_, id) return vendor(id) end
    v1.GetVendorPriceByItemLink = function(_, link) return vendor(link) end
    v1.IsAuctionDataExactByItemID = function(_, id) return price(id) ~= nil end
    v1.IsAuctionDataExactByItemLink = function(_, link) return price(link) ~= nil end
    v1.GetDisenchantPriceByItemID = function() return nil end
    v1.GetDisenchantPriceByItemLink = function() return nil end
    v1.RegisterForDBUpdate = function(_, cb)
        if type(cb) == "function" and API.RegisterForUpdates then API.RegisterForUpdates(cb) end
    end
    v1.MultiSearch, v1.MultiSearchExact, v1.MultiSearchAdvanced = search, search, search
    return v1
end

-- With "market value", the stand-in's current price follows it too, so the
-- price and the history agree.
local wrapped = false
local function WrapPrices(v1)
    if wrapped or not v1 then return end
    wrapped = true
    local byID, byLink = v1.GetAuctionPriceByItemID, v1.GetAuctionPriceByItemLink
    if byID then
        v1.GetAuctionPriceByItemID = function(c, id)
            local p = byID(c, id) -- also checks the arguments
            if Basis() == "market" and MR.API and MR.API.GetMarketValue then
                return MR.API.GetMarketValue(id) or p
            end
            return p
        end
    end
    if byLink then
        v1.GetAuctionPriceByItemLink = function(c, link)
            local p = byLink(c, link)
            if Basis() == "market" and MR.API and MR.API.GetMarketValue then
                return MR.API.GetMarketValue(link) or p
            end
            return p
        end
    end
end

-- Auctionator's full scan frame, for addons that start its scan themselves
-- (Crafter's Journal's Scan button): starts AMT's full scan instead. They
-- hook C_AuctionHouse.ReplicateItems and read the same listings.
-- No "inProgress" field: Crafter's Journal, when set to scan on its own,
-- skips scans marked that way, and it should keep reading AMT's.
local FullScanFrame = {}
-- Crafter's Journal asks as the auction house opens and may not ask again, so
-- passing states don't count as "no": AMT not having seen it open yet, or a
-- bag scan (InitiateScan stops that one).
function FullScanFrame:CanInitiate()
    local S = MR and MR.Scanner
    if not (S and S.StartFullScan and S.CooldownLeft and MR.db) then return false end
    return (S.state == "idle" or S.state == "bags") and S:CooldownLeft() == 0
end
function FullScanFrame:InitiateScan()
    if not self:CanInitiate() then return end
    local S = MR.Scanner
    if S.state == "bags" then S:Stop() end
    S:StartFullScan(true)
end

-- Give other addons an Auctionator with a Database, EventBus and full scan.
-- force: at login every addon has loaded, so no Auctionator by now means
-- none is coming, whatever its enable state says.
local attached = false
local function Attach(force)
    if attached and Auctionator and Auctionator.Database == Database then return true end
    if not (MR and MR.API) then return false end
    if Auctionator == nil then
        if AuctionatorLoaded() then return false end
        if AuctionatorEnabled() and not force then return false end -- it loads after us
        ownStandIn = { API = { v1 = BuildV1() } }
        Auctionator = ownStandIn
    elseif Mode() == "real" then
        return false
    end
    local A = Auctionator
    A.Database = A.Database or Database
    A.EventBus = A.EventBus or EventBus
    A.FullScan = A.FullScan or { Events = { ScanComplete = SCAN_COMPLETE } }
    A.State = A.State or {}
    A.State.FullScanFrameRef = A.State.FullScanFrameRef or FullScanFrame
    if A ~= ownStandIn then WrapPrices(A.API and A.API.v1) end
    attached = true
    return true
end

local function TellScanDone()
    if Mode() ~= "standin" then return end
    EventBus:Fire(nil, SCAN_COMPLETE)
end

---------------------------------------------------------------------------
-- Auctionator on: write AMT's prices into its database
---------------------------------------------------------------------------
local pushed = {}     -- itemID -> AMT price time already written (this session)
local backfilled = {} -- itemID -> history already filled in (this session)
local feeding, feedAgain = false, false
ns.lastFeed = 0

local function HistoryDays()
    local C = Auctionator and Auctionator.Config
    local ok, d = pcall(function() return C.Get(C.Options.PRICE_HISTORY_DAYS) end)
    return ok and tonumber(d) or 21
end

local function FeedOne(adb, id, it, today, fromDay)
    local key = tostring(id)
    local cur = it.cur
    if not backfilled[id] then
        backfilled[id] = true
        local e = adb.db[key]
        local h, l, a = {}, {}, {}
        local newest = DaysOf(it, fromDay, h, l, a)
        if next(h) then
            if not e then
                e = { l = {}, h = {}, a = {}, m = CurPrice(cur) or newest or 0 }
                adb.db[key] = e
            end
            e.l, e.h = e.l or {}, e.h or {}
            e.a = e.a or {}
            -- only days Auctionator lacks, and never today (SetPrice does today)
            for k, v in pairs(h) do
                if e.h[k] == nil and tonumber(k) < today then
                    e.h[k], e.l[k], e.a[k] = v, l[k], a[k]
                end
            end
        end
    end
    local p = CurPrice(cur)
    if p and cur.ts and AucDayOfTime(cur.ts) == today then
        adb:SetPrice(key, p, cur.qty and floor(cur.qty) or nil)
    elseif p and adb.db[key] and (adb.db[key].m or 0) == 0 then
        adb.db[key].m = p
    end
end

local function FeedReal()
    if not (db and db.feedReal) or Mode() ~= "real" or not Ready() then return end
    local adb = Auctionator.Database
    if not (adb and type(adb.db) == "table" and adb.SetPrice) then return end
    if feeding then feedAgain = true return end
    local todo = {}
    for id, it in pairs(MR.market.items) do
        local n = tonumber(id)
        local ts = it.cur and it.cur.ts
        if n and ts and pushed[n] ~= ts then
            pushed[n] = ts
            todo[#todo + 1] = n
        end
    end
    if #todo == 0 then return end
    feeding = true
    local today = AucToday()
    local fromDay = today - HistoryDays()
    local i = 1
    local function step()
        local stop = math.min(i + 299, #todo)
        for j = i, stop do
            local it = MR.market.items[todo[j]]
            if it then
                local ok, err = pcall(FeedOne, adb, todo[j], DB:Item(todo[j]) or it, today, fromDay)
                if not ok and MR.Debug then MR:Debug("AMT Bridge: " .. tostring(err)) end
            end
        end
        i = stop + 1
        if i <= #todo then
            C_Timer.After(0, step)
        else
            feeding = false
            ns.lastFeed, ns.lastFeedCount = time(), #todo
            if feedAgain then feedAgain = false; C_Timer.After(1, FeedReal) end
        end
    end
    step()
end

---------------------------------------------------------------------------
-- Keeping up with AMT
---------------------------------------------------------------------------
function ns.Sync()
    version = version + 1
    local mode = Mode()
    if mode == "standin" then
        RefreshKeys()
    elseif mode == "real" then
        FeedReal()
    end
end

local pending = false
local function Schedule()
    if pending then return end
    pending = true
    C_Timer.After(2, function()
        pending = false
        ns.Sync()
    end)
end

-- Settings that change how prices read take effect on the next read.
function ns.SettingChanged(key)
    if key == "basis" then
        version = version + 1
        wipe(pushed) -- Auctionator on: write the current prices again
    end
    Schedule()
end

function ns.ItemCount()
    if Mode() == "standin" then return entryCount end
    local adb = Auctionator and Auctionator.Database
    if adb and type(adb.db) == "table" and adb.GetItemCount then
        local ok, n = pcall(adb.GetItemCount, adb)
        if ok then return n end
    end
    return 0
end

function ns.StatusText()
    local mode = Mode()
    if not MR then return "|cffff5050Advanced Market Tool (or AMT Core) isn't loaded.|r" end
    if mode == "standin" then
        return string.format("|cff60e060Auctionator is off:|r other addons read Advanced Market Tool's prices as Auctionator's (%d items).", entryCount)
    elseif mode == "real" then
        local s = string.format("|cffffc040Auctionator is on:|r Advanced Market Tool's prices are %s Auctionator's database (%d items there).",
            (db and db.feedReal) and "written into" or "|cffff5050not|r written into", ns.ItemCount())
        if ns.lastFeed > 0 then s = s .. string.format(" Last %d written at %s.", ns.lastFeedCount or 0, date("%H:%M", ns.lastFeed)) end
        return s
    end
    return "|cffff5050No Auctionator for other addons yet.|r /amtbridge sync tries again, /amtbridge debug shows why."
end

if MR and MR.RegisterCallback then
    -- AMT's stand-in is made when its settings load (DB_READY).
    MR:RegisterCallback("DB_READY", Attach)
    MR:RegisterCallback("MARKET_READY", function()
        Attach()
        ns.Sync()
    end)
    MR:RegisterCallback("DATA_UPDATED", Schedule)
    MR:RegisterCallback("ITEM_PRICE_UPDATED", Schedule)
    MR:RegisterCallback("FULL_SCAN_DONE", function()
        ns.Sync()
        if db and db.notifyScans then TellScanDone() end
    end)
    local lastShared = 0
    MR:RegisterCallback("NET_PRICES", function()
        Schedule()
        if db and db.notifyShared and GetTime() - lastShared > 900 then
            lastShared = GetTime()
            C_Timer.After(3, TellScanDone) -- after Schedule's sync
        end
    end)
    Attach() -- the stand-in may already be there
end

---------------------------------------------------------------------------
-- Settings, slash command, compartment
---------------------------------------------------------------------------
function ns.Get(key) return db[key] end
function ns.Set(key, value)
    db[key] = value
    if key == "listSync" then
        ns.ListSync()
        return
    end
    if key == "recipeHelp" then
        ns.RecipeChanged()
        return
    end
    ns.SettingChanged(key)
end

local function OpenOptions()
    if ns.category then Settings.OpenToCategory(ns.category:GetID()) end
end
ns.OpenOptions = OpenOptions

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        AMTBridgeDB = AMTBridgeDB or {}
        db = AMTBridgeDB
        for k, v in pairs(ns.DEFAULTS) do
            if db[k] == nil then db[k] = v end
        end
        if ns.CreateOptions then ns.CreateOptions() end
        events:UnregisterEvent("ADDON_LOADED")
    elseif event == "PLAYER_LOGIN" then
        Attach(true)
        if MR and Mode() == "none" then Print(ns.StatusText()) end
        if Ready() then ns.Sync() end
        -- Auctionator sets up its database late, and AMT may still wait for the realm name
        C_Timer.After(5, Schedule)
        C_Timer.After(20, Schedule)
        if not MR then Print("Advanced Market Tool (or AMT Core) isn't loaded, nothing to bridge.") end
    end
end)

SLASH_AMTBRIDGE1 = "/amtbridge"
SlashCmdList.AMTBRIDGE = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "options" or msg == "config" then
        OpenOptions()
    elseif msg == "sync" then
        Attach(true)
        ns.Sync()
        ns.ListSync()
        Print("Synced. " .. ns.StatusText())
    elseif msg == "list" then
        ns.PrintList()
    elseif msg == "list reset" then
        ns.ListSync(true)
        Print("What you lowered or removed by hand is going back on AMT's Shopping List.")
    elseif msg == "debug" then
        local function yn(v) return v and "|cff60e060yes|r" or "|cffff5050no|r" end
        local A = Auctionator
        Print("mode: " .. Mode()
            .. " · Auctionator loaded: " .. yn(AuctionatorLoaded())
            .. " · turned on: " .. yn(AuctionatorEnabled()))
        Print("Auctionator table: " .. yn(A ~= nil)
            .. " · AMT's stand-in: " .. yn(A ~= nil and MR and A == MR.AuctionatorStandIn)
            .. " · ours: " .. yn(A ~= nil and A == ownStandIn)
            .. " · Database: " .. yn(A and A.Database) .. " (bridge's: " .. yn(A and A.Database == Database) .. ")"
            .. " · EventBus: " .. yn(A and A.EventBus)
            .. " · full scan: " .. yn(A and A.State and A.State.FullScanFrameRef))
        Print("AMT market ready: " .. yn(Ready()) .. " · items bridged: " .. entryCount)
    else
        Print(ns.StatusText())
        Print(ns.ListStatusText())
        Print("/amtbridge options · /amtbridge sync · /amtbridge list · /amtbridge list reset · /amtbridge debug")
    end
end

function AMTBridge_OnAddonCompartmentClick()
    OpenOptions()
end
