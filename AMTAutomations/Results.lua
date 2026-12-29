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

-- Returns { rows, total, short }. A row: group (nil = in none), sold (items),
-- money (after the cut), profit (nil = not known for any), about (partly worked
-- out from today's material prices), unknown (sold items whose cost isn't
-- known), lost (deposits), cancelled, expired, bought (items), spent, vendor
-- (items sold to a merchant).
-- Profit has the lost deposits taken off. short: older records are gone.
function Results:Get(days)
    local since = time() - days * DAY
    local byGroup, rows = {}, {}
    local function new(group)
        return { group = group, sold = 0, money = 0, profit = 0, known = 0, unknown = 0, lost = 0, cancelled = 0, expired = 0,
            bought = 0, spent = 0, vendor = 0 }
    end
    local total = new()
    local groupOf, craft = {}, {}
    local function add(id, fn)
        local key = id or 0
        if groupOf[key] == nil then groupOf[key] = self:Group(id) or false end
        local group = groupOf[key]
        local r = byGroup[group]
        if not r then
            r = new(group or nil)
            byGroup[group] = r
            rows[#rows + 1] = r
        end
        fn(r)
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
        add(e.id, function(r)
            r.sold, r.money = r.sold + qty, r.money + net
            if profit then r.profit, r.known = r.profit + profit, r.known + qty - rest end
            if cost then
                r.profit, r.known, r.about = r.profit + net * rest / qty - cost * rest, r.known + rest, true
            else
                r.unknown = r.unknown + rest
            end
        end)
    end)
    each(MR.Ledger:Failed(), function(e)
        add(e.id, function(r)
            r.lost = r.lost + (e.deposit or 0)
            local kind = e.kind == "cancelled" and "cancelled" or "expired"
            r[kind] = r[kind] + 1
        end)
    end)
    each(MR.Ledger:Bought(), function(e)
        add(e.id, function(r) r.bought, r.spent = r.bought + (e.qty or 1), r.spent + (e.paid or 0) end)
    end)
    local me = MR.Sales.CharKey()
    each(ns.db.vendored, function(e)
        if e.c ~= me then return end
        add(e.id, function(r)
            r.sold, r.vendor, r.money = r.sold + e.n, r.vendor + e.n, r.money + e.money
            r.profit, r.known = r.profit + e.money - e.cost, r.known + e.n
        end)
    end)

    local function finish(r)
        -- Sales whose cost isn't known say nothing about profit.
        if r.known > 0 or (r.sold == 0 and r.lost > 0) then r.profit = r.profit - r.lost else r.profit = nil end
    end
    finish(total)
    for _, r in ipairs(rows) do finish(r) end
    table.sort(rows, function(a, b)
        local x, y = Groups:Rank(a.group), Groups:Rank(b.group)
        return x < y
    end)
    return { rows = rows, total = total, short = short }
end
