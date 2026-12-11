-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Prices for other addons: our own API, plus a stand-in for Auctionator.API.v1
-- (many addons only read prices through it). Only the signatures follow
-- Auctionator; never installed when the real Auctionator is enabled.
local _, MR = ...
local DB = MR.Database

local API = {}
MR.API = API

local floor = math.floor

local function idOf(item)
    if type(item) == "number" then return item end
    if type(item) == "string" then return tonumber(item:match("item:(%d+)")) end
    return nil
end

local function current(item)
    local id = idOf(item)
    local it = id and DB:Item(id)
    return it and it.cur
end

---------------------------------------------------------------------------
-- AdvancedMarketTool.API
---------------------------------------------------------------------------
-- Lowest buyout at the last scan, copper each.
function API.GetPrice(item)
    local cur = current(item)
    local p = cur and (cur.min or cur.m)
    if type(p) == "number" and p > 0 then return floor(p) end
    return nil
end

function API.GetMarketValue(item)
    local id = idOf(item)
    local v = id and DB:Value(id)
    if type(v) == "number" and v > 0 then return floor(v) end
    return nil
end

-- Seconds.
function API.GetPriceAge(item)
    local cur = current(item)
    if not (cur and cur.ts and API.GetPrice(item)) then return nil end
    return math.max(0, time() - cur.ts)
end

function API.GetVendorPrice(item)
    local id = idOf(item)
    local v = id and DB:Vendor(id)
    if type(v) == "number" and v > 0 then return v end
    return nil
end

-- Fires at most every few seconds.
local listeners = {}
function API.RegisterForUpdates(callback)
    if type(callback) ~= "function" then
        error("AdvancedMarketTool.API.RegisterForUpdates(callback): callback must be a function", 2)
    end
    listeners[#listeners + 1] = callback
end
MR:RegisterCallback("DATA_UPDATED", function()
    for i = 1, #listeners do
        local ok, err = pcall(listeners[i])
        -- One bad listener mustn't stop the rest.
        if not ok then
            local report = geterrorhandler and geterrorhandler()
            if report then pcall(report, err) end
        end
    end
end)

---------------------------------------------------------------------------
-- Auctionator's published functions, answered from Advanced Market Tool
---------------------------------------------------------------------------
local function auctionatorInstalled()
    if Auctionator ~= nil then return true end
    local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    if loaded and loaded("Auctionator") then return true end
    local info = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
    if info then
        -- Enabled but not loaded yet still counts.
        local ok, name, _, _, loadable = pcall(info, "Auctionator")
        if ok and name and loadable then return true end
    end
    return false
end

-- Errors name the calling addon.
local function needs(callerID, usage)
    error(string.format("%s: wrong arguments to Auctionator.API.v1.%s (answered by Advanced Market Tool)",
        tostring(callerID), usage), 0)
end
local function caller(callerID)
    if type(callerID) ~= "string" or callerID == "" then
        error("Auctionator.API.v1: the first argument must be the calling addon's name", 0)
    end
end
local function itemArg(callerID, item, kind, fn)
    caller(callerID)
    if type(item) ~= kind then needs(callerID, fn .. "(callerID, " .. (kind == "number" and "itemID" or "itemLink") .. ")") end
end

-- Auctionator returns nil past 21 days.
local function ageDays(item)
    local s = API.GetPriceAge(item)
    if not s then return nil end
    local d = floor(s / 86400)
    if d > 21 then return nil end
    return d
end

-- Auctionator search string: name;field;field... (name quoted = exact).
local FIELDS = { "categoryKey", "minItemLevel", "maxItemLevel", "minLevel", "maxLevel", "minCraftedLevel",
    "maxCraftedLevel", "minPrice", "maxPrice", "quality", "tier", "expansion", "quantity" }
local function toSearchString(term)
    local parts = { term.isExact and ('"' .. term.searchString .. '"') or term.searchString }
    for i, key in ipairs(FIELDS) do
        local v = term[key]
        if (key == "minPrice" or key == "maxPrice") and type(v) == "number" then v = v / 10000 end
        if key == "quantity" and v == 0 then v = nil end
        parts[i + 1] = v ~= nil and tostring(v) or ""
    end
    return table.concat(parts, ";")
end
local function fromSearchString(s)
    local parts, i = {}, 0
    for part in (s .. ";"):gmatch("([^;]*);") do
        i = i + 1
        parts[i] = part
    end
    local name = parts[1] or ""
    local term = { searchString = (name:gsub('^"(.*)"$', "%1")), isExact = name:match('^".*"$') ~= nil }
    for k, key in ipairs(FIELDS) do
        local v = parts[k + 1]
        if v and v ~= "" then
            if key == "categoryKey" then
                term[key] = v
            else
                term[key] = tonumber(v)
                if term[key] and (key == "minPrice" or key == "maxPrice") then term[key] = term[key] * 10000 end
            end
        end
    end
    term.categoryKey = term.categoryKey or ""
    return term
end

-- Other addons' lists, kept apart from ours.
local function lists()
    MR.db.otherLists = type(MR.db.otherLists) == "table" and MR.db.otherLists or {}
    return MR.db.otherLists
end
local function listOf(callerID, name, fn)
    caller(callerID)
    if type(name) ~= "string" then needs(callerID, fn .. "(callerID, listName, ...)") end
    local l = lists()[name]
    if not l then error("Auctionator.API.v1." .. fn .. ": no shopping list named " .. name, 0) end
    return l
end

local function ahOpen()
    return MR.Scanner ~= nil and MR.Scanner.ahOpen == true
end
-- Browse takes one name, so only the first term is searched.
local function search(callerID, names)
    if not ahOpen() then error("Auctionator.API.v1: the auction house is not open", 0) end
    local first = names[1]
    if not first or not MR.MainFrame then return end
    pcall(function()
        MR.MainFrame:Create():Show()
        MR.MainFrame:Select("browse")
        local browse = MR.MainFrame.tabs.browse and MR.MainFrame.tabs.browse.frame
        if browse and browse.SearchFor then browse:SearchFor(first) end
    end)
end
local function namesOf(callerID, terms, fn)
    caller(callerID)
    if type(terms) ~= "table" then needs(callerID, fn .. "(callerID, terms)") end
    local names = {}
    for _, t in ipairs(terms) do
        local s = type(t) == "table" and t.searchString or (type(t) == "string" and fromSearchString(t).searchString)
        if type(s) == "string" and s ~= "" then names[#names + 1] = s end
    end
    return names
end

local function buildV1()
    local v1 = {}
    function v1.GetAuctionPriceByItemID(c, id) itemArg(c, id, "number", "GetAuctionPriceByItemID") return API.GetPrice(id) end
    function v1.GetAuctionPriceByItemLink(c, link) itemArg(c, link, "string", "GetAuctionPriceByItemLink") return API.GetPrice(link) end
    function v1.GetAuctionAgeByItemID(c, id) itemArg(c, id, "number", "GetAuctionAgeByItemID") return ageDays(id) end
    function v1.GetAuctionAgeByItemLink(c, link) itemArg(c, link, "string", "GetAuctionAgeByItemLink") return ageDays(link) end
    function v1.GetVendorPriceByItemID(c, id) itemArg(c, id, "number", "GetVendorPriceByItemID") return API.GetVendorPrice(id) end
    function v1.GetVendorPriceByItemLink(c, link) itemArg(c, link, "string", "GetVendorPriceByItemLink") return API.GetVendorPrice(link) end
    function v1.IsAuctionDataExactByItemID(c, id) itemArg(c, id, "number", "IsAuctionDataExactByItemID") return API.GetPrice(id) ~= nil end
    function v1.IsAuctionDataExactByItemLink(c, link) itemArg(c, link, "string", "IsAuctionDataExactByItemLink") return API.GetPrice(link) ~= nil end
    -- No disenchant values.
    function v1.GetDisenchantPriceByItemID(c, id) itemArg(c, id, "number", "GetDisenchantPriceByItemID") return nil end
    function v1.GetDisenchantPriceByItemLink(c, link) itemArg(c, link, "string", "GetDisenchantPriceByItemLink") return nil end
    function v1.RegisterForDBUpdate(c, callback)
        caller(c)
        if type(callback) ~= "function" then needs(c, "RegisterForDBUpdate(callerID, callback)") end
        API.RegisterForUpdates(callback)
    end
    function v1.MultiSearch(c, terms) search(c, namesOf(c, terms, "MultiSearch")) end
    function v1.MultiSearchExact(c, terms) search(c, namesOf(c, terms, "MultiSearchExact")) end
    function v1.MultiSearchAdvanced(c, terms) search(c, namesOf(c, terms, "MultiSearchAdvanced")) end
    function v1.ConvertToSearchString(c, term)
        if type(term) ~= "table" or type(term.searchString) ~= "string" then needs(c, "ConvertToSearchString(callerID, term)") end
        return toSearchString(term)
    end
    function v1.ConvertFromSearchString(c, s)
        if type(s) ~= "string" then needs(c, "ConvertFromSearchString(callerID, searchString)") end
        return fromSearchString(s)
    end
    function v1.GetShoppingListItems(c, name)
        local l = listOf(c, name, "GetShoppingListItems")
        local copy = {}
        for i, s in ipairs(l) do copy[i] = s end
        return copy
    end
    function v1.CreateShoppingList(c, name, strings)
        caller(c)
        if type(name) ~= "string" or type(strings) ~= "table" then needs(c, "CreateShoppingList(callerID, listName, searchStrings)") end
        local l = {}
        for _, s in ipairs(strings) do if type(s) == "string" then l[#l + 1] = s end end
        lists()[name] = l
    end
    function v1.DeleteShoppingListItem(c, name, s)
        local l = listOf(c, name, "DeleteShoppingListItem")
        if type(s) ~= "string" then needs(c, "DeleteShoppingListItem(callerID, listName, searchString)") end
        for i, have in ipairs(l) do
            if have == s then table.remove(l, i) return end
        end
    end
    function v1.AlterShoppingListItem(c, name, old, new)
        local l = listOf(c, name, "AlterShoppingListItem")
        if type(old) ~= "string" or type(new) ~= "string" then
            needs(c, "AlterShoppingListItem(callerID, listName, oldSearchString, newSearchString)")
        end
        for i, have in ipairs(l) do
            if have == old then l[i] = new return end
        end
        error("Auctionator.API.v1.AlterShoppingListItem: not on the list " .. name .. ": " .. old, 0)
    end
    return v1
end

-- Must exist before dependent addons (loading after us) look for it.
MR:RegisterCallback("DB_READY", function()
    local s = MR.db and MR.db.settings
    if s and s.auctionatorPrices == false then return end
    if auctionatorInstalled() then return end
    Auctionator = { API = { v1 = buildV1() } }
    MR.AuctionatorStandIn = Auctionator
end)

function API.StandInActive()
    return MR.AuctionatorStandIn ~= nil and Auctionator == MR.AuctionatorStandIn
end
