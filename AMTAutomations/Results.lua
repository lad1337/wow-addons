-- What the groups earned: AMT's own records of sales, purchases and lost
-- deposits (this character's), added up per group. Reads them, changes nothing.
local _, ns = ...
local MR = ns.MR
local Groups, Price = ns.Groups, ns.Price

local Results = {}
ns.Results = Results

Results.KEPT = 2000 -- records of each kind AMT keeps
local DAY = 86400

-- A filter like "dbminbuyout < vendorsell" lets go of an item once its price
-- changes, so what was done for a group stays with that group.
function Results:Group(id)
    if not id then return nil end
    local now, how = Groups:Of(id)
    if how == "hand" then return now end
    local last = ns.db.lastGroup[id]
    if last and Groups:Get(last) then return last end
    return now
end

-- What stands out about an item: a short text, and whether it is a problem.
local function verdict(r, best)
    local market = r.sold - r.vendor
    if r.profit and r.profit < 0 and r.sold > 0 then return "sells at a loss", true end
    if market == 0 and r.back > 0 then return "came back unsold", true end
    if r.sold == 0 then return r.bought > 0 and "bought, none sold" or "" end
    -- profit has the deposits taken off already
    if r.profit and r.lost > 0 and r.lost >= 0.25 * (r.profit + r.lost) then
        return "deposits eat " .. math.floor(100 * r.lost / (r.profit + r.lost) + 0.5) .. "%", true
    end
    if r.ranOut > market then return "mostly expires", true end
    if not r.profit then return "cost not known" end
    if r == best then return "best earner" end
    return ""
end

-- The score, 0 to 100: how much an item is worth making and posting again next
-- to the others in its group. Points at most for each part. Income and profit
-- aren't parts: they are "each" times "sold" and would count those twice.
-- Weighed by hand, not fitted: tried on three weeks of real sales, fitted
-- weights didn't foretell the days left out. The order barely changes with them
-- (85 weightings tried: most items keep their place, give or take one or two).
Results.WEIGHTS = { each = 35, sold = 30, rate = 25, kept = 10 }

local function score(items)
    local bestEach, bestSold, n = 0, 0, 0
    for _, r in ipairs(items) do
        if r.each then
            n = n + 1
            bestEach, bestSold = math.max(bestEach, r.each), math.max(bestSold, r.sold)
        end
    end
    if n < 2 then return end -- nothing to compare with
    for _, r in ipairs(items) do
        if r.each and r.each <= 0 then
            r.score = 0
        elseif r.each then
            local part = {
                each = r.each / bestEach,
                sold = r.sold / bestSold,
                -- As if one more had sold and one more expired: 3 of 3 says less than 30 of 30.
                rate = (r.sold + 1) / (r.sold + r.ranOut + 2),
                kept = r.profit / (r.profit + r.lost),
            }
            r.score, r.points = 0, {}
            for key, most in pairs(Results.WEIGHTS) do
                r.points[key] = most * part[key]
                r.score = r.score + r.points[key]
            end
        elseif r.sold == 0 and r.ranOut > 0 then
            r.score = 0
        end
    end
end

local function analyse(row)
    local best
    for _, r in ipairs(row.items) do
        if r.known > 0 then
            r.each = r.profit / r.known
            r.cost = (r.knownMoney - r.profit - r.lost) / r.known
        end
        local market = r.sold - r.vendor
        if market + r.ranOut > 0 then r.rate = market / (market + r.ranOut) end
        if r.profit and r.profit > 0 and (not best or r.profit > best.profit) then best = r end
    end
    if #row.items < 2 then best = nil end
    for _, r in ipairs(row.items) do r.note, r.warn = verdict(r, best) end
    score(row.items)
    table.sort(row.items, function(a, b)
        local p, q = a.score or -1, b.score or -1
        if p ~= q then return p > q end
        local x, y = a.profit or -math.huge, b.profit or -math.huge
        if x ~= y then return x > y end
        if a.money ~= b.money then return a.money > b.money end
        return tostring(a.id or a.name) < tostring(b.id or b.name)
    end)
end

-- When each of the last so many days began, the oldest first, today last.
function Results.Days(days)
    local d = date("*t", time())
    local noon = time({ year = d.year, month = d.month, day = d.day, hour = 12 })
    local out = {}
    for i = 1, days do -- from noon, so an hour more or less by the clock change stays in the day
        d = date("*t", noon - (days - i) * DAY)
        out[i] = time({ year = d.year, month = d.month, day = d.day, hour = 0 })
    end
    return out
end

-- What a day, a group or an item earned for the graphs; nil = not known.
-- key: profit, money or sold.
function Results.DayValue(day, key)
    if key ~= "profit" then return day[key] end
    if day.known == 0 and day.sold > 0 and day.lost == 0 then return nil end
    return day.profit - day.lost
end

-- Whole days, today and those before it. Returns { rows, total, short, starts }
-- (starts: when each day began). A row: group (nil = in none), sold (items),
-- money (after the cut), profit (nil = not known for any), about (partly worked
-- out from today's material prices), unknown (sold items whose cost isn't
-- known), lost (deposits), cancelled, expired, bought (items), spent, vendor
-- (items sold to a merchant).
-- Profit has the lost deposits taken off. short: older records are gone.
-- Each row also has items: the same per item, the best score first, with id
-- and name, sales (how many), back (items that came back unsold, ranOut of them
-- because the time was up), each (profit per item), cost (per item), rate (share
-- sold of what sold or ran out of time; cancelled ones say nothing about that),
-- score (nil = can't tell) with its points, and note, warn: what stands out.
-- Rows, items and total have days: [1 = the oldest] = the same numbers for that
-- day alone, with the lost deposits still in its profit (see DayValue); nil = nothing.
function Results:Get(days)
    local starts = Results.Days(days)
    local since = starts[1]
    local byGroup, rows = {}, {}
    local function new(group)
        return { group = group, sold = 0, money = 0, profit = 0, known = 0, unknown = 0, lost = 0, cancelled = 0, expired = 0,
            bought = 0, spent = 0, vendor = 0, sales = 0, back = 0, ranOut = 0, knownMoney = 0 }
    end
    local total = new()
    total.days = {}
    local groupOf, craft = {}, {}
    local function add(e, fn)
        local id = e.id
        local key = id or 0
        if groupOf[key] == nil then groupOf[key] = self:Group(id) or false end
        local group = groupOf[key]
        local r = byGroup[group]
        if not r then
            r = new(group or nil)
            r.items, r.byItem, r.days = {}, {}, {}
            byGroup[group] = r
            rows[#rows + 1] = r
        end
        local which = id or e.name or 0
        local item = r.byItem[which]
        if not item then
            item = new(r.group)
            item.id, item.name, item.days = id, e.name, {}
            r.byItem[which] = item
            r.items[#r.items + 1] = item
        end
        local day = days
        while day > 1 and e.t < starts[day] do day = day - 1 end
        for _, x in ipairs({ r, item, total }) do
            x.days[day] = x.days[day] or new()
            fn(x)
            fn(x.days[day])
        end
    end
    local function crafting(id)
        if not id then return nil end
        if craft[id] == nil then craft[id] = Price.Value("crafting", id) or false end
        return craft[id] or nil
    end
    local short = false
    local function each(list, fn)
        if #list >= Results.KEPT and list[1].t > since then short = true end
        for _, e in ipairs(list) do if e.t >= since then fn(e) end end
    end

    each(MR.Ledger:Sold(), function(e)
        local net, profit = MR.Ledger.SaleResult(e)
        local qty = math.max(1, e.qty or 1)
        local rest = qty - (profit and math.min(e.covered or 0, qty) or 0)
        local cost = rest > 0 and crafting(e.id)
        add(e, function(r)
            r.sold, r.money, r.sales = r.sold + qty, r.money + net, r.sales + 1
            if profit then
                r.profit, r.known, r.knownMoney = r.profit + profit, r.known + qty - rest, r.knownMoney + net * (qty - rest) / qty
            end
            if cost then
                r.profit, r.known, r.about = r.profit + net * rest / qty - cost * rest, r.known + rest, true
                r.knownMoney = r.knownMoney + net * rest / qty
            else
                r.unknown = r.unknown + rest
            end
        end)
    end)
    each(MR.Ledger:Failed(), function(e)
        add(e, function(r)
            r.lost = r.lost + (e.deposit or 0)
            local kind = e.kind == "cancelled" and "cancelled" or "expired"
            r[kind] = r[kind] + 1
            r.back = r.back + (e.qty or 1)
            if kind == "expired" then r.ranOut = r.ranOut + (e.qty or 1) end
        end)
    end)
    each(MR.Ledger:Bought(), function(e)
        add(e, function(r) r.bought, r.spent = r.bought + (e.qty or 1), r.spent + (e.paid or 0) end)
    end)
    local me = MR.Sales.CharKey()
    each(ns.db.vendored, function(e)
        if e.c ~= me then return end
        add(e, function(r)
            r.sold, r.vendor, r.money = r.sold + e.n, r.vendor + e.n, r.money + e.money
            r.profit, r.known = r.profit + e.money - e.cost, r.known + e.n
            r.knownMoney = r.knownMoney + e.money
        end)
    end)

    local function finish(r)
        -- Sales whose cost isn't known say nothing about profit.
        if r.known > 0 or (r.sold == 0 and r.lost > 0) then r.profit = r.profit - r.lost else r.profit = nil end
    end
    finish(total)
    for _, r in ipairs(rows) do
        finish(r)
        for _, item in ipairs(r.items) do finish(item) end
        r.byItem = nil
        analyse(r)
    end
    table.sort(rows, function(a, b)
        local x, y = Groups:Rank(a.group), Groups:Rank(b.group)
        return x < y
    end)
    return { rows = rows, total = total, short = short, starts = starts }
end
