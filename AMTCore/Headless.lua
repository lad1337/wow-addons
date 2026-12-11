-- AMT Core: Advanced Market Tool's engine without its window.
-- The engine (engine\*.lua) is AMT's own code: price database, full scans,
-- sales/purchase records and the hidden price-sharing network. This file adapts
-- it to running in the background next to another auction UI (Auctionator,
-- Blizzard's): scans and searches those make are read too, and our own full
-- scan only runs while you're idle at the auction house.
local ADDON_NAME, MR = ...

local H = {}
MR.Headless = H

function AMTCore_OnAddonCompartmentClick() H:OpenOptions() end

function H:OpenOptions()
    if self.category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(self.category:GetID())
    end
end

-- AMT's network map (ui\NetworkMap.lua); when AMT itself runs, its own.
function H:ToggleMap()
    local e = _G.AdvancedMarketTool
    local map = (MR.standDown and type(e) == "table" and e.NetMap) or (not MR.standDown and MR.NetMap)
    if map and map.Toggle then pcall(map.Toggle, map) end
end

local function say(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff3987e5AMT Core|r: " .. tostring(msg)) end
H.Say = say

---------------------------------------------------------------------------
-- Advanced Market Tool is turned on too: it does the work. Put back the
-- globals our copy of its Core.lua took over, and keep our save in step with
-- AMT's so turning AMT off later starts from all its data.
---------------------------------------------------------------------------
if MR.standDown then
    local g = MR.amtGlobals
    if g.api then _G.AdvancedMarketTool = g.api end
    if g.slash and SlashCmdList then SlashCmdList.ADVANCEDMARKETTOOL = g.slash end
    AdvancedMarketTool_OnCompartmentClick = g.click or AdvancedMarketTool_OnCompartmentClick
    AdvancedMarketTool_OnCompartmentEnter = g.enter or AdvancedMarketTool_OnCompartmentEnter
    AdvancedMarketTool_OnCompartmentLeave = g.leave or AdvancedMarketTool_OnCompartmentLeave

    local mirror = CreateFrame("Frame")
    mirror:RegisterEvent("PLAYER_LOGOUT")
    mirror:SetScript("OnEvent", function()
        if type(AdvancedMarketToolDB) == "table" then AMTCoreDB = AdvancedMarketToolDB end
    end)

    SLASH_AMTCORE1 = "/amtcore"
    SlashCmdList.AMTCORE = function(msg)
        if (msg or ""):lower():match("map") then H:ToggleMap() else H:OpenOptions() end
    end
    return
end

local AH = C_AuctionHouse
local DB, Scanner, Trade, Share = MR.Database, MR.Scanner, MR.Trade, MR.Share

MR.defaults.tsmPrices = true   -- TSM.lua: answer TSM_API while TradeSkillMaster is off
MR.defaults.passiveScan = true -- read full scans and searches other addons make

-- The network compares versions: we speak as the AMT release we were copied from.
Share.myVersion = MR.version

local PREFIX = "|cff3987e5AMT Core|r: "
function MR:Print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. table.concat(parts, " "))
end

-- No window of our own. Automatic scans are allowed (autoScan setting) and
-- wait for a quiet moment instead (below).
function MR:ReplacesAH() return true end
function MR:ToggleWindow() H:OpenOptions() end
function MR:OpenView() H:OpenOptions() end

---------------------------------------------------------------------------
-- Full scan only while you're idle at the AH: a scan download keeps the
-- auction house busy, so it waits until the other UI has been quiet a while.
---------------------------------------------------------------------------
H.OPEN_WAIT = 10      -- seconds after opening the AH
Trade.ACTIVE_FOR = 45 -- seconds without searching, posting or buying

local autoScanWanted = Scanner.AutoScanWanted
function Scanner:AutoScanWanted()
    if GetTime() - (self.openedAt or 0) < H.OPEN_WAIT then return false end
    return autoScanWanted(self)
end

local function ours()
    return Scanner.state == "bags" or Trade.search ~= nil or Trade.browsing ~= nil
end

if AH and hooksecurefunc then
    local function busy() if not ours() then Trade.activeAt = GetTime() end end
    for _, fn in ipairs({ "SendSearchQuery", "SendSellSearchQuery", "SendBrowseQuery", "PostItem", "PostCommodity",
        "PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "CancelAuction" }) do
        if type(AH[fn]) == "function" then hooksecurefunc(AH, fn, busy) end
    end
end

---------------------------------------------------------------------------
-- Read what other addons fetch: a full scan (ReplicateItems) is the same
-- snapshot for everyone, and item searches give us that item's listings.
---------------------------------------------------------------------------
local function passiveOn()
    local s = MR.db and MR.db.settings
    return s and s.passiveScan ~= false and MR.market ~= nil
end

if AH and AH.ReplicateItems and hooksecurefunc then
    hooksecurefunc(AH, "ReplicateItems", function()
        -- Ours sets "waiting" before it asks.
        if Scanner.state == "waiting" or not passiveOn() then return end
        if Scanner.state ~= "idle" then Scanner:Stop() end
        Scanner.state = "waiting"
        Scanner.job = { requested = time(), gotEvent = false, lastNum = -1, stable = 0, polls = 0, manual = false, foreign = true }
        MR.db.lastReplicateTry = time()
        H.foreignScans = (H.foreignScans or 0) + 1
        MR:Debug("reading a full scan another addon asked for")
        MR:Fire("SCAN_STATE")
        Scanner.ticker = C_Timer.NewTicker(1, function() Scanner:PollReplicate() end)
    end)
end

H.searchesRead = 0
local recordedAt = {}
local function record(id, plain)
    local t = GetTime()
    if recordedAt[id] and t - recordedAt[id] < 10 then return end -- results come in several events
    recordedAt[id] = t
    local stats = DB:Analyze(id, plain)
    if not stats then return end
    local info = MR.ItemInfo(id)
    DB:Record(id, stats, time(), nil, info and { name = info.name, quality = info.quality, texture = info.texture } or nil, true)
    DB:SaveListings(id, time(), DB.ListingSnapshot(plain, stats[1]), "")
    H.searchesRead = H.searchesRead + 1
    MR:Fire("PRICE_SEEN", id)        -- passed on to other players
    MR:Fire("ITEM_PRICE_UPDATED", id)
end

local function full(fn, arg)
    if not fn then return true end
    local ok, v = pcall(fn, arg)
    return not ok or v ~= false
end

-- Empty answers are skipped: the server sometimes sends nothing for a listed
-- item, and "none listed" would be shared.
MR:On("COMMODITY_SEARCH_RESULTS_UPDATED", function(itemID)
    if type(itemID) ~= "number" or ours() or not passiveOn() then return end
    if not full(AH.HasFullCommoditySearchResults, itemID) then return end
    local plain = {}
    for i = 1, (AH.GetNumCommoditySearchResults(itemID) or 0) do
        local r = AH.GetCommoditySearchResultInfo(itemID, i)
        if r and r.unitPrice and r.unitPrice > 0 and r.quantity and r.quantity > 0 then
            plain[#plain + 1] = { r.unitPrice, r.quantity }
        end
    end
    if #plain > 0 then record(itemID, plain) end
end)

-- buyoutAmount can be per stack or per item: pick whichever is nearer the
-- known price (same rule as AMT's own searches).
local function perItemPrices(id, rows)
    local ref = DB:Value(id)
    if not ref or ref <= 0 then return false end
    local asTotal, asRaw
    for _, r in ipairs(rows) do
        local q = (r.quantity and r.quantity > 0) and r.quantity or 1
        if q > 1 then
            if not asTotal or r.buyoutAmount / q < asTotal then asTotal = r.buyoutAmount / q end
            if not asRaw or r.buyoutAmount < asRaw then asRaw = r.buyoutAmount end
        end
    end
    if not asTotal then return false end
    local function off(v) return math.abs(math.log(v / ref)) end
    return off(asRaw) < off(asTotal)
end

local function onItemResults(itemKey)
    if type(itemKey) ~= "table" or type(itemKey.itemID) ~= "number" or ours() or not passiveOn() then return end
    -- One "of the Bear" version isn't the item's price.
    if (itemKey.itemSuffix or 0) ~= 0 then return end
    if not full(AH.HasFullItemSearchResults, itemKey) then return end
    local rows = {}
    for i = 1, (AH.GetNumItemSearchResults(itemKey) or 0) do
        local r = AH.GetItemSearchResultInfo(itemKey, i)
        if r and r.buyoutAmount and r.buyoutAmount > 0 then rows[#rows + 1] = r end
    end
    if #rows == 0 then return end
    local perItem = perItemPrices(itemKey.itemID, rows)
    local plain = {}
    for _, r in ipairs(rows) do
        local q = (r.quantity and r.quantity > 0) and r.quantity or 1
        plain[#plain + 1] = { perItem and r.buyoutAmount or r.buyoutAmount / q, q }
    end
    record(itemKey.itemID, plain)
end
MR:On("ITEM_SEARCH_RESULTS_UPDATED", onItemResults)
MR:On("ITEM_SEARCH_RESULTS_ADDED", onItemResults)

---------------------------------------------------------------------------
-- Slash commands: /amt (AMT's name, as we stand in for it) and /amtcore
---------------------------------------------------------------------------
local function help()
    say("/amt - settings and status")
    say("/amt scan - full auction house scan now (AH open, once per 15 min)")
    say("/amt stop - stop the current scan")
    say("/amt bags - newer prices for your bag items (at the AH: searches them; elsewhere: asks other players)")
    say("/amt status - what the scanner sees")
    say("/amt map - the network map, with numbers")
    say("/amt share - price sharing network status in chat")
    say("/amt sales - sold auctions on their way to your mailbox")
    say("/amt buys - purchases collected from other players")
    say("/amt version, /amt debug")
end

local function slash(msg)
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if msg == "" or msg == "options" or msg == "settings" or msg == "config" then
        H:OpenOptions()
    elseif msg == "scan" then
        Scanner:StartFullScan(true)
    elseif msg == "stop" then
        Scanner:Stop("Scan stopped.")
    elseif msg == "bags" or msg == "quick" then
        MR.Bags:UpdatePrices()
    elseif msg == "status" then
        Scanner:Report()
    elseif msg == "map" or msg == "net" or msg == "network" then
        H:ToggleMap()
    elseif msg == "share" then
        Share:Report()
    elseif msg == "sales" then
        MR.Sales:CheckChat()
        MR.Sales:Report()
    elseif msg == "buys" then
        MR.Buys:Report()
    elseif msg == "version" or msg == "ver" then
        say(string.format("engine from Advanced Market Tool %s", tostring(MR.version)))
    elseif msg == "debug" then
        MR.db.settings.debug = not MR.db.settings.debug
        say("debug " .. (MR.db.settings.debug and "on" or "off"))
        for _, line in ipairs(MR.debugLog) do say(line) end
    else
        help()
    end
end
SlashCmdList.ADVANCEDMARKETTOOL = slash
SLASH_AMTCORE1 = "/amtcore"
SlashCmdList.AMTCORE = slash

-- Compartment entry AMT's TOC would have named.
AdvancedMarketTool_OnCompartmentClick = function() H:OpenOptions() end
