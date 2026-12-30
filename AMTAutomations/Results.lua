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

local function analyse(row)
    local best
    for _, r in ipairs(row.items) do
        if r.known > 0 then
            r.each = r.profit / r.known
            r.cost = (r.knownMoney - r.profit - r.lost) / r.known
        end
        local market = r.sold - r.vendor
        if market + r.back > 0 then r.rate = market / (market + r.back) end
        if r.profit and r.profit > 0 and (not best or r.profit > best.profit) then best = r end
    end
    if #row.items < 2 then best = nil end
    for _, r in ipairs(row.items) do r.note, r.warn = verdict(r, best) end
    table.sort(row.items, function(a, b)
        local x, y = a.profit or -math.huge, b.profit or -math.huge
        if x ~= y then return x > y end
        if a.money ~= b.money then return a.money > b.money end
        return tostring(a.id or a.name) < tostring(b.id or b.name)
    end)
end

-- Returns { rows, total, short }. A row: group (nil = in none), sold (items),
-- money (after the cut), profit (nil = not known for any), about (partly worked
-- out from today's material prices), unknown (sold items whose cost isn't
-- known), lost (deposits), cancelled, expired, bought (items), spent, vendor
-- (items sold to a merchant).
-- Profit has the lost deposits taken off. short: older records are gone.
-- Each row also has items: the same per item, the best earner first, with id
-- and name, sales (how many), back (items that came back unsold, ranOut of them
-- because the time was up), each (profit per item), cost (per item), rate (share
-- of the items put up that sold), and note, warn: what stands out.
function Results:Get(days)
    local since = time() - days * DAY
    local byGroup, rows = {}, {}
    local function new(group)
        return { group = group, sold = 0, money = 0, profit = 0, known = 0, unknown = 0, lost = 0, cancelled = 0, expired = 0,
            bought = 0, spent = 0, vendor = 0, sales = 0, back = 0, ranOut = 0, knownMoney = 0 }
    end
    local total = new()
    local groupOf, craft = {}, {}
    local function add(e, fn)
        local id = e.id
        local key = id or 0
        if groupOf[key] == nil then groupOf[key] = self:Group(id) or false end
        local group = groupOf[key]
        local r = byGroup[group]
        if not r then
            r = new(group or nil)
            r.items, r.byItem = {}, {}
            byGroup[group] = r
            rows[#rows + 1] = r
        end
        local which = id or e.name or 0
        local item = r.byItem[which]
        if not item then
            item = new(r.group)
            item.id, item.name = id, e.name
            r.byItem[which] = item
            r.items[#r.items + 1] = item
        end
        fn(r)
        fn(item)
        fn(total)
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
    return { rows = rows, total = total, short = short }
end
