-- Price expressions, in TradeSkillMaster's spelling where it has one:
--   12g 50s        money (g, s, c)          90% avg7      a share of a price
--   dbmarket       a price source           + - * / ( )
--   min max first avg round(price, step) roundup rounddown
--   check(a, b, c) b when a is over 0, else c
--   ifgt(a, b, c, d) c when a > b, else d (also ifgte, iflt, iflte, ifeq)
-- A price that isn't known gives nothing: sums with it are unknown too, while
-- min, max, first and avg leave it out.
local _, ns = ...
local MR = ns.MR
local DB = MR.Database
local floor = math.floor

local Price = {}
ns.Price = Price

local function positive(v)
    if type(v) == "number" and v > 0 and v < math.huge then return v end
end

---------------------------------------------------------------------------
-- Sources: fn(itemID) -> copper (or a count / level), or nil
---------------------------------------------------------------------------
local SOURCES = {}
Price.LIST = {} -- { name, what it is }, for the help tooltip
local function source(names, desc, fn)
    for name in names:gmatch("%S+") do SOURCES[name] = fn end
    if desc then Price.LIST[#Price.LIST + 1] = { names:match("^%S+"), desc } end
end
local function stat(key)
    return function(id)
        local s = DB:Stats(id)
        return s and positive(s[key])
    end
end

source("avg7 dbrecent", "average market value of the last 7 days (steady: best for rules)", stat("avg7"))
source("avg30 dbhistorical dbregionmarketavg", "average market value of the last 30 days", stat("avg30"))
source("dbmarket", "market value right now", function(id) return positive(DB:Value(id)) end)
source("dbminbuyout", "lowest buyout right now", function(id)
    local s = DB:Stats(id)
    return s and not s.gone and positive(s.min)
end)
source("high30", "highest market value in 30 days", stat("high30"))
source("low30", "lowest price in 30 days", stat("low30"))
source("vendorsell", "what a vendor pays you", function(id) return positive(DB:Vendor(id)) end)
source("vendorbuy", "what a merchant charges (seen, or AMT's list)", function(id)
    return MR.Merchant and positive((MR.Merchant:Known(id)))
end)
source("crafting", "cost of the materials, for items you can craft", function(id)
    local a = MR.Crafting and MR.Crafting:Analyze(id)
    if not a or a.missing > 0 or a.cost <= 0 then return nil end
    return a.cost / math.max(1, a.yield or 1)
end)
source("avgbuy", "what you paid on average for the ones you have", function(id)
    local h = MR.Ledger:Holdings()[DB:Name(id) or ""]
    return h and positive(h.each)
end)
source("listed", "how many are listed", function(id)
    local s = DB:Stats(id)
    if not s then return nil end
    return s.gone and 0 or s.qty
end)
source("quality", "0 poor, 1 common, 2 uncommon, 3 rare, 4 epic", function(id)
    local info = MR.ItemInfo(id)
    local s = not info and DB:Stats(id)
    return info and info.quality or s and s.quality or nil
end)
source("itemlevel", "item level", function(id) local i = MR.ItemInfo(id) return i and i.ilvl end)
source("reqlevel", "level needed to use it", function(id) local i = MR.ItemInfo(id) return i and i.reqLevel end)

---------------------------------------------------------------------------
-- Reading an expression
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
        elseif c:match("[%d%.]") then
            local num = s:match("^%d+%.?%d*", i) or s:match("^%.%d+", i)
            if not num then error("\"" .. c .. "\" isn't a number", 0) end
            i = i + #num
            local unit = s:match("^[%a_]+", i)
            local value = tonumber(num)
            if unit then
                -- "12g50s" and "12g 50s": further parts are joined below.
                local mult = ({ g = 10000, s = 100, c = 1 })[unit]
                if not mult then error("\"" .. num .. unit .. "\" isn't an amount (use g, s, c)", 0) end
                i = i + 1
                local last = tokens[#tokens]
                if last and last.unit and mult < last.unit then
                    last.v, last.unit = last.v + value * mult, mult
                else
                    tokens[#tokens + 1] = { k = "num", v = value * mult, unit = mult }
                end
            elseif s:match("^%s*%%", i) then
                i = i + #s:match("^%s*%%", i)
                tokens[#tokens + 1] = { k = "pct", v = value / 100 }
            else
                tokens[#tokens + 1] = { k = "num", v = value }
            end
        elseif c:match("[%a_]") then
            local word = s:match("^[%w_]+", i)
            tokens[#tokens + 1] = { k = "id", v = word }
            i = i + #word
        else
            error("\"" .. c .. "\" doesn't belong in a price", 0)
        end
    end
    return tokens
end

local FUNCS = {}
local function fold(pick)
    return function(a)
        local best
        for i = 1, a.n do
            local v = a[i]
            if v ~= nil and (best == nil or pick(v, best)) then best = v end
        end
        return best
    end
end
FUNCS.min = { 1, fold(function(v, b) return v < b end) }
FUNCS.max = { 1, fold(function(v, b) return v > b end) }
FUNCS.first = { 1, function(a) for i = 1, a.n do if positive(a[i]) then return a[i] end end end }
FUNCS.avg = { 1, function(a)
    local sum, n = 0, 0
    for i = 1, a.n do if a[i] ~= nil then sum, n = sum + a[i], n + 1 end end
    return n > 0 and sum / n or nil
end }
local function rounding(how)
    return { 1, function(a)
        local step = a.n >= 2 and a[2] or 1
        if a[1] == nil or not step or step <= 0 then return nil end
        return how(a[1] / step) * step
    end }
end
FUNCS.round = rounding(function(x) return floor(x + 0.5) end)
FUNCS.roundup = rounding(math.ceil)
FUNCS.rounddown = rounding(floor)
FUNCS.check = { 2, function(a) if a[1] ~= nil and a[1] > 0 then return a[2] end return a[3] end }
local function compare(test)
    return { 3, function(a)
        if a[1] == nil or a[2] == nil then return nil end
        if test(a[1], a[2]) then return a[3] end
        return a[4]
    end }
end
FUNCS.ifgt = compare(function(x, y) return x > y end)
FUNCS.ifgte = compare(function(x, y) return x >= y end)
FUNCS.iflt = compare(function(x, y) return x < y end)
FUNCS.iflte = compare(function(x, y) return x <= y end)
FUNCS.ifeq = compare(function(x, y) return x == y end)

local function arith(op, a, b)
    return function(id)
        local x, y = a(id), b(id)
        if x == nil or y == nil then return nil end
        if op == "+" then return x + y end
        if op == "-" then return x - y end
        if op == "*" then return x * y end
        if y == 0 then return nil end
        return x / y
    end
end

local function compile(text)
    local tokens = tokenize(text)
    if #tokens == 0 then error("empty", 0) end
    local pos = 1
    local function peek(k) local t = tokens[pos] return t and (k == nil or t.k == k) and t or nil end
    local function take(k) local t = peek(k) if t then pos = pos + 1 end return t end
    local expr

    local function factor()
        local t = take()
        if not t then error("something is missing at the end", 0) end
        if t.k == "-" then
            local f = factor()
            return function(id) local v = f(id) return v and -v end
        elseif t.k == "num" then
            return function() return t.v end
        elseif t.k == "pct" then
            local nxt = peek()
            if nxt and (nxt.k == "id" or nxt.k == "(" or nxt.k == "num") then
                -- "90% of avg7" reads as "90% avg7".
                if nxt.v == "of" then pos = pos + 1 end
                return arith("*", function() return t.v end, factor())
            end
            return function() return t.v end
        elseif t.k == "(" then
            local inner = expr()
            if not take(")") then error("a ) is missing", 0) end
            return inner
        elseif t.k == "id" then
            local fn = FUNCS[t.v]
            if fn then
                if not take("(") then error(t.v .. " needs ( )", 0) end
                local args = {}
                repeat args[#args + 1] = expr() until not take(",")
                if not take(")") then error("a ) is missing after " .. t.v, 0) end
                if #args < fn[1] then error(t.v .. " needs at least " .. fn[1] .. " values", 0) end
                return function(id)
                    local vals = { n = #args }
                    for i, a in ipairs(args) do vals[i] = a(id) end
                    return fn[2](vals)
                end
            end
            local src = SOURCES[t.v]
            if not src then error("\"" .. t.v .. "\" isn't a price AMT knows", 0) end
            return function(id)
                local ok, v = pcall(src, id)
                return ok and type(v) == "number" and v or nil
            end
        end
        error("\"" .. tostring(t.k) .. "\" is in the wrong place", 0)
    end
    local function chain(sub, ops)
        return function()
            local left = sub()
            while peek() and ops[peek().k] do
                local op = take().k
                left = arith(op, left, sub())
            end
            return left
        end
    end
    expr = chain(chain(factor, { ["*"] = true, ["/"] = true }), { ["+"] = true, ["-"] = true })

    local fn = expr()
    if pos <= #tokens then error("something is missing before \"" .. tostring(tokens[pos].v or tokens[pos].k) .. "\"", 0) end
    return fn
end

local cache = {}
local function get(text)
    local key = ns.Trim(text):lower()
    local c = cache[key]
    if not c then
        local ok, fn = pcall(compile, key)
        c = ok and { fn = fn } or { err = tostring(fn) }
        cache[key] = c
    end
    return c
end

-- nil when the text reads as a price, else what's wrong with it.
function Price.Error(text) return get(text).err end

-- The value for an item, not rounded; nil when unknown or not a valid price.
function Price.Value(text, id)
    local c = get(text)
    if not c.fn then return nil end
    local ok, v = pcall(c.fn, id)
    if ok and type(v) == "number" and v == v and v < math.huge and v > -math.huge then return v end
end

-- An amount: "5%" alone is that share of base ("undercut by 1%"), anything
-- else a price expression.
local function share(text) return tonumber(ns.Trim(text):match("^(%d+%.?%d*)%s*%%$")) end
function Price.Amount(text, id, base)
    local pct = share(text)
    if pct then return base and base * pct / 100 or nil end
    return Price.Value(text, id)
end

---------------------------------------------------------------------------
-- Filters: conditions with commas between, all of which must hold.
--   class: trade goods     type: cloth     name: ore     craftable
--   not name: scroll       quality >= 2    dbminbuyout < vendorsell
-- Words match part of the game's own (translated) class, type or name.
---------------------------------------------------------------------------
local OPS = {
    [">="] = function(x, y) return x >= y end, ["<="] = function(x, y) return x <= y end,
    [">"] = function(x, y) return x > y end, ["<"] = function(x, y) return x < y end,
    ["="] = function(x, y) return x == y end,
}
local function instant(id)
    local fn = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
    if not fn then return nil end
    local ok, _, class, sub = pcall(fn, id)
    if ok then return class, sub end
end
local WORDS = {
    class = function(id) return (instant(id)) end,
    type = function(id) return (select(2, instant(id))) end,
    name = function(id) return DB:Name(id) end,
}

-- Commas inside ( ) belong to a function.
local function split(text)
    local parts, depth, from = {}, 0, 1
    for i = 1, #text do
        local c = text:sub(i, i)
        if c == "(" then depth = depth + 1 elseif c == ")" then depth = depth - 1
        elseif c == "," and depth == 0 then
            parts[#parts + 1] = text:sub(from, i - 1)
            from = i + 1
        end
    end
    parts[#parts + 1] = text:sub(from)
    return parts
end

local function condition(text)
    local negate = text:match("^not%s+(.+)$")
    if negate then
        local inner = condition(negate)
        return function(id) return not inner(id) end
    end
    if text == "craftable" then
        return function(id) return MR.Crafting ~= nil and MR.Crafting:Get(id) ~= nil end
    end
    local key, want = text:match("^(%a+)%s*:%s*(.+)$")
    if key then
        local read = WORDS[key]
        if not read then error("\"" .. key .. ":\" isn't a filter (use class:, type: or name:)", 0) end
        return function(id)
            local v = read(id)
            return type(v) == "string" and v:lower():find(want, 1, true) ~= nil
        end
    end
    local a, op, b = text:match("^([^<>=]+)([<>]=?)([^<>=]+)$")
    if not a then a, op, b = text:match("^([^<>=]+)(=)([^<>=]+)$") end
    if not a then error("\"" .. text .. "\" isn't a condition", 0) end
    for _, side in ipairs({ a, b }) do
        local err = Price.Error(side)
        if err then error(err, 0) end
    end
    local test = OPS[op]
    return function(id)
        local x, y = Price.Value(a, id), Price.Value(b, id)
        return x ~= nil and y ~= nil and test(x, y)
    end
end

local filters = {}
local function getFilter(text)
    local key = ns.Trim(text):lower()
    local c = filters[key]
    if not c then
        local ok, res = pcall(function()
            local tests = {}
            for _, part in ipairs(split(key)) do
                part = ns.Trim(part)
                if part ~= "" then tests[#tests + 1] = condition(part) end
            end
            return tests
        end)
        c = ok and { tests = res } or { err = tostring(res) }
        filters[key] = c
    end
    return c
end

function Price.FilterError(text) return getFilter(text).err end

-- An empty or broken filter matches nothing.
function Price.Matches(text, id)
    local tests = getFilter(text).tests
    if not tests or #tests == 0 then return false end
    for _, test in ipairs(tests) do
        local ok, yes = pcall(test, id)
        if not ok or not yes then return false end
    end
    return true
end
