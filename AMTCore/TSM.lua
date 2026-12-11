-- AMT Core: a stand-in for TradeSkillMaster's public API (TSM_API), answered
-- from Advanced Market Tool's prices, so addons that read TSM prices (Syndicator,
-- Baganator, ItemTree, LootTriage, DisenchantBuddy, ...) get them with TSM off.
-- Never installed while TradeSkillMaster itself is enabled. Works with AMT Core
-- or with Advanced Market Tool itself running (whichever is AdvancedMarketTool).
local ADDON_NAME, MR = ...

local floor = math.floor

local function engine()
    local e = _G.AdvancedMarketTool
    if type(e) == "table" and e.Database and e.API and e.market then return e end
    return nil
end

local function itemID(s)
    if type(s) == "number" then return s end
    if type(s) ~= "string" then return nil end
    return tonumber(s:match("^i:(%d+)") or s:match("item:(%d+)") or s:match("^(%d+)$"))
end

local function positive(v)
    if type(v) == "number" and v > 0 and v < math.huge then return v end
    return nil
end

local function stats(e, id)
    local ok, s = pcall(e.Database.Stats, e.Database, id)
    return ok and s or nil
end

local function vendorSell(e, id)
    local v = e.API.GetVendorPrice(id)
    if v then return v end
    local get = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local ok, price = pcall(function() return select(11, get(id)) end)
    return ok and positive(price) or nil
end

-- No region data on Forever: one AH per ruleset and faction, so the region
-- sources use this market's 30-day average.
local function avg30(e, id)
    local s = stats(e, id)
    return s and (s.avg30 or s.market) or e.API.GetMarketValue(id)
end

-- key -> { TSM's spelling, description, fn(engine, itemID) }
local SOURCES = {}
local ORDER = {}
local function source(name, desc, fn)
    SOURCES[name:lower()] = { name = name, desc = desc, fn = fn }
    ORDER[#ORDER + 1] = name
end
source("DBMarket", "Market value (Advanced Market Tool)", function(e, id) return e.API.GetMarketValue(id) end)
source("DBMinBuyout", "Lowest buyout at the last scan (Advanced Market Tool)", function(e, id) return e.API.GetPrice(id) end)
source("DBRecent", "3-day average market value (Advanced Market Tool)", function(e, id)
    local s = stats(e, id)
    return s and (s.avg3 or s.market) or e.API.GetMarketValue(id)
end)
source("DBHistorical", "30-day average market value (Advanced Market Tool)", avg30)
source("DBRegionMarketAvg", "30-day average market value (Advanced Market Tool, this market)", avg30)
source("DBRegionHistorical", "30-day average market value (Advanced Market Tool, this market)", avg30)
source("DBRegionMinBuyoutAvg", "30-day average market value (Advanced Market Tool, this market)", avg30)
source("DBRegionSaleAvg", "30-day average market value (Advanced Market Tool, this market)", avg30)
source("VendorSell", "Vendor sell price", vendorSell)

---------------------------------------------------------------------------
-- Custom price strings: sources, numbers, gold (1g50s), percent (80% DBMarket),
-- + - * / ( ), and min, max, first, avg, round, roundup, rounddown, check.
-- Missing values: arithmetic gives nothing, min/max/first/avg skip them.
---------------------------------------------------------------------------
local function tokenize(s)
    local tokens, i, n = {}, 1, #s
    while i <= n do
        local c = s:sub(i, i)
        if c:match("%s") then
            i = i + 1
        elseif c:match("[%+%-%*/%(%),]") then
            tokens[#tokens + 1] = { k = c }
            i = i + 1
        else
            local money = s:match("^[%d%.]+[gsc][%d%.gsc]*", i)
            local copper
            if money then
                copper = 0
                for v, unit in money:gmatch("([%d%.]+)([gsc])") do
                    copper = copper + tonumber(v) * (unit == "g" and 10000 or unit == "s" and 100 or 1)
                end
                -- "1g50" or "2.5.3g" doesn't read as gold
                if money:gsub("[%d%.]+[gsc]", "") ~= "" then return nil end
                tokens[#tokens + 1] = { k = "num", v = copper }
                i = i + #money
            elseif c:match("[%d%.]") then
                local num = s:match("^%d*%.?%d+", i) or s:match("^%d+", i)
                if not num then return nil end
                i = i + #num
                if s:sub(i, i) == "%" then
                    tokens[#tokens + 1] = { k = "pct", v = tonumber(num) / 100 }
                    i = i + 1
                else
                    tokens[#tokens + 1] = { k = "num", v = tonumber(num) }
                end
            elseif c:match("[%a_]") then
                local word = s:match("^[%w_]+", i)
                tokens[#tokens + 1] = { k = "id", v = word:lower() }
                i = i + #word
            else
                return nil
            end
        end
    end
    return tokens
end

local FUNCS = {}
local function present(args)
    local out = {}
    for i = 1, args.n do
        if args[i] ~= nil then out[#out + 1] = args[i] end
    end
    return out
end
function FUNCS.min(args)
    local best
    for _, v in ipairs(present(args)) do if not best or v < best then best = v end end
    return best
end
function FUNCS.max(args)
    local best
    for _, v in ipairs(present(args)) do if not best or v > best then best = v end end
    return best
end
function FUNCS.first(args)
    for i = 1, args.n do
        if positive(args[i]) then return args[i] end
    end
    return nil
end
function FUNCS.avg(args)
    local list, sum = present(args), 0
    if #list == 0 then return nil end
    for _, v in ipairs(list) do sum = sum + v end
    return sum / #list
end
local function roundTo(args, how)
    local v, step = args[1], args[2] or 1
    if v == nil or step <= 0 then return nil end
    return how(v / step) * step
end
function FUNCS.round(args) return roundTo(args, function(x) return floor(x + 0.5) end) end
function FUNCS.roundup(args) return roundTo(args, math.ceil) end
function FUNCS.rounddown(args) return roundTo(args, floor) end
function FUNCS.check(args)
    if args[1] ~= nil and args[1] > 0 then return args[2] end
    return args[3]
end

-- Returns fn(engine, itemID) -> number or nil; or nil, error.
local function compile(text)
    local tokens = tokenize(text)
    if not tokens or #tokens == 0 then return nil, "invalid custom price" end
    local pos = 1
    local function peek() return tokens[pos] end
    local function take(k)
        local t = tokens[pos]
        if t and (k == nil or t.k == k) then pos = pos + 1 return t end
        return nil
    end
    local expr

    local function arith(a, op, b)
        return function(e, id)
            local x, y = a(e, id), b(e, id)
            if x == nil or y == nil then return nil end
            if op == "+" then return x + y end
            if op == "-" then return x - y end
            if op == "*" then return x * y end
            if y == 0 then return nil end
            return x / y
        end
    end

    local function factor()
        local t = take()
        if not t then error("unexpected end", 0) end
        if t.k == "-" then
            local f = factor()
            return function(e, id) local v = f(e, id) return v and -v end
        elseif t.k == "num" then
            local v = t.v
            return function() return v end
        elseif t.k == "pct" then
            local p = t.v
            local nxt = peek()
            if nxt and (nxt.k == "id" or nxt.k == "(" or nxt.k == "num" or nxt.k == "pct") then
                return arith(function() return p end, "*", factor())
            end
            return function() return p end
        elseif t.k == "(" then
            local inner = expr()
            if not take(")") then error("missing )", 0) end
            return inner
        elseif t.k == "id" then
            local fn = FUNCS[t.v]
            if fn then
                if not take("(") then error(t.v .. " needs (", 0) end
                local args = {}
                if not take(")") then
                    repeat args[#args + 1] = expr() until not take(",")
                    if not take(")") then error("missing )", 0) end
                end
                return function(e, id)
                    local vals = { n = #args }
                    for i, a in ipairs(args) do vals[i] = a(e, id) end
                    return fn(vals)
                end
            end
            local src = SOURCES[t.v]
            if not src then error("unknown price source " .. t.v, 0) end
            local get = src.fn
            return function(e, id)
                local ok, v = pcall(get, e, id)
                return ok and positive(v) or nil
            end
        end
        error("unexpected " .. tostring(t.k), 0)
    end

    local function term()
        local left = factor()
        while true do
            local t = peek()
            if t and (t.k == "*" or t.k == "/") then
                pos = pos + 1
                left = arith(left, t.k, factor())
            else
                return left
            end
        end
    end

    function expr()
        local left = term()
        while true do
            local t = peek()
            if t and (t.k == "+" or t.k == "-") then
                pos = pos + 1
                left = arith(left, t.k, term())
            else
                return left
            end
        end
    end

    local ok, fn = pcall(expr)
    if not ok then return nil, "invalid custom price: " .. tostring(fn) end
    if pos <= #tokens then return nil, "invalid custom price: unexpected " .. tostring(tokens[pos].k) end
    return fn
end

local compiled = {}
local function compiledFor(text)
    local key = text:lower()
    local c = compiled[key]
    if c == nil then
        local fn, err = compile(key)
        c = fn and { fn = fn } or { err = err }
        compiled[key] = c
    end
    return c.fn, c.err
end

---------------------------------------------------------------------------
-- TSM_API
---------------------------------------------------------------------------
local function build()
    local api = {}

    function api.ToItemString(item)
        local id = itemID(item)
        return id and ("i:" .. id) or nil
    end

    function api.ToItemLink(itemString)
        local id = itemID(itemString)
        if not id then return nil end
        local get = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        local ok, _, link = pcall(get, id)
        return ok and link or nil
    end

    function api.GetCustomPriceValue(customPriceStr, itemStr)
        if type(customPriceStr) ~= "string" then return nil, "invalid custom price" end
        local fn, err = compiledFor(customPriceStr)
        if not fn then return nil, err end
        local id = itemID(itemStr)
        local e = engine()
        if not (id and e) then return nil end
        local ok, v = pcall(fn, e, id)
        v = ok and positive(v) or nil
        return v and floor(v + 0.5) or nil
    end

    function api.IsCustomPriceValid(customPriceStr)
        if type(customPriceStr) ~= "string" then return false, "invalid custom price" end
        local fn, err = compiledFor(customPriceStr)
        return fn ~= nil, err
    end

    function api.GetPriceSourceKeys(result)
        result = type(result) == "table" and result or {}
        for _, name in ipairs(ORDER) do result[#result + 1] = name end
        return result
    end

    function api.GetPriceSourceDescription(key)
        local s = type(key) == "string" and SOURCES[key:lower()]
        return s and s.desc or nil
    end

    function api.FormatMoneyString(value)
        return GetCoinTextureString and GetCoinTextureString(floor(tonumber(value) or 0)) or tostring(value)
    end

    -- No groups, operations or inventory tracking here.
    function api.GetGroupPaths(result) return type(result) == "table" and result or {} end
    function api.GetGroupPathByItem() return nil end
    function api.FormatGroupPath(path) return type(path) == "string" and (path:gsub("`", " -> ")) or path end
    function api.SplitGroupPath(path)
        if type(path) ~= "string" then return nil end
        local parent, name = path:match("^(.*)`([^`]*)$")
        return parent, name or path
    end
    function api.GetProfiles(result) local r = type(result) == "table" and result or {} r[#r + 1] = "Default" return r end
    function api.GetActiveProfile() return "Default" end
    function api.IsUIVisible() return false end
    function api.GetPlayerTotals() return 0, 0, 0, 0 end
    function api.GetGuildTotal() return 0 end
    function api.GetAuctionQuantity() return 0 end

    return api
end

local function tsmWillLoad()
    local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    if loaded and loaded("TradeSkillMaster") then return true end
    local info = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
    if info then
        local ok, name, _, _, loadable = pcall(info, "TradeSkillMaster")
        if ok and name and loadable then return true end
    end
    return false
end

-- Must exist before the addons that read it load (they load after us).
local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:SetScript("OnEvent", function(_, _, name)
    if name ~= ADDON_NAME then return end
    f:UnregisterAllEvents()
    local s = type(AMTCoreDB) == "table" and AMTCoreDB.settings
    if s and s.tsmPrices == false then return end
    if TSM_API ~= nil or tsmWillLoad() then return end
    TSM_API = build()
    MR.TSMStandIn = TSM_API
end)

function MR.Headless.TSMStandInActive()
    return MR.TSMStandIn ~= nil and TSM_API == MR.TSMStandIn
end
MR.Headless.CompileCustomPrice = compile -- for /run tests
