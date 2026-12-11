-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Advanced Market Tool: earnings and purchases, with profit per sale.
-- Recorded from AH mail as you take it, so any window counts; buys made in our
-- windows are saved at once and their mail only ticks them off. Deposits are noted
-- at post time (Trade.lua). Profit is FIFO against purchases. Per character.
local _, MR = ...

local Ledger = {}
MR.Ledger = Ledger
local DB = MR.Database
local KEEP = 2000
local LOT_DAYS = 90
local DEPOSIT_DAYS = 35 -- days; auctions last 2, mail 30
local DAY = 86400
local DROP = 0.10 -- alert when market falls this far under cost

local function fresh()
    return { sold = {}, bought = {}, lots = {}, failed = {}, deps = {}, drops = {} }
end
local function upgrade(s)
    s.sold, s.bought, s.lots = s.sold or {}, s.bought or {}, s.lots or {}
    s.failed, s.deps, s.drops = s.failed or {}, s.deps or {}, s.drops or {}
    return s
end

local function store()
    local key = MR.Sales.CharKey()
    if not key then return nil end
    MR.db.ledger = MR.db.ledger or {}
    local s = MR.db.ledger[key]
    if not s then
        s = fresh()
        MR.db.ledger[key] = s
    end
    return upgrade(s)
end
Ledger.Store = store

local function num(v) return (type(v) == "number" and not MR.IsSecret(v)) and v or 0 end

-- Item ID for a name from auction mail. The game only resolves loaded items, so
-- fall back to our own records or a sale shows "?".
local byName, byNameAt = nil, nil
local function idFor(name)
    if not name or name == "" then return nil end
    if C_Item and C_Item.GetItemInfo then
        local ok, _, link = pcall(C_Item.GetItemInfo, name)
        local id = ok and MR.ItemID(link)
        if id then return id end
    end
    local s = MR.db and MR.db.ledger and MR.Sales.CharKey() and MR.db.ledger[MR.Sales.CharKey()]
    if s then
        for _, list in ipairs({ s.sold or {}, s.bought or {}, s.failed or {}, s.lots and s.lots[name] or {} }) do
            for i = #list, 1, -1 do
                if list[i].id and (list[i].name == nil or list[i].name == name) then return list[i].id end
            end
        end
    end
    local sales = MR.Sales.Store()
    if sales then
        for _, a in ipairs(sales.active or {}) do
            if a.itemID and MR.Ledger.NameOf(a.itemID) == name then return a.itemID end
        end
    end
    -- Rebuilt at most once a minute on a miss.
    local items = MR.market and MR.market.items
    if items and (not byName or (byName[name] == nil and GetTime() - byNameAt > 60)) then
        byName, byNameAt = {}, GetTime()
        for id, it in pairs(items) do
            if type(it) == "table" and it.n and not byName[it.n] then byName[it.n] = id end
        end
    end
    return byName and byName[name] or nil
end

-- Base name, as auction mail uses it.
local function nameOf(id)
    if not id then return nil end
    local info = MR.ItemInfo(id)
    return (info and info.name) or DB:Name(id)
end
Ledger.NameOf = nameOf
Ledger.IDFor = idFor

-- English fallbacks if the client lacks the globals.
local failPatterns
local function getFailPatterns()
    if failPatterns then return failPatterns end
    failPatterns = {}
    for _, f in ipairs({
        { "expired", "AUCTION_EXPIRED_MAIL_SUBJECT", "Auction expired: %s" },
        { "cancelled", "AUCTION_REMOVED_MAIL_SUBJECT", "Auction cancelled: %s" },
    }) do
        local fmt = _G[f[2]]
        if type(fmt) ~= "string" or fmt == "" or not fmt:find("%s", 1, true) then fmt = f[3] end
        local pat = "^" .. fmt:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"):gsub("%%%%s", "(.+)") .. "$"
        failPatterns[#failPatterns + 1] = { f[1], pat }
    end
    return failPatterns
end

local function readItems(i, m)
    if type(GetInboxItem) ~= "function" then return end
    for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
        local okI, nm, id, _, count = pcall(GetInboxItem, i, a)
        if okI and type(nm) == "string" then
            m.items[#m.items + 1] = { id = tonumber(id), count = tonumber(count) or 1 }
        end
    end
end

local function readMail(i)
    if type(GetInboxHeaderInfo) ~= "function" then return nil end
    local ok, _, _, _, subject, money, _, daysLeft = pcall(GetInboxHeaderInfo, i)
    if not ok then return nil end
    subject = (type(subject) == "string" and not MR.IsSecret(subject)) and subject or ""
    local r = type(GetInboxInvoiceInfo) == "function" and { pcall(GetInboxInvoiceInfo, i) } or {}
    local kind = r[1] and r[2]
    if kind == "seller" or kind == "buyer" then
        local name = r[3]
        if type(name) ~= "string" or MR.IsSecret(name) then return nil end
        local m = {
            kind = kind, name = name, bid = num(r[5]), buyout = num(r[6]), deposit = num(r[7]), cut = num(r[8]),
            money = num(money), subject = subject, items = {},
            daysLeft = type(daysLeft) == "number" and daysLeft or nil,
        }
        if kind == "buyer" then readItems(i, m) end
        return m
    end
    for _, p in ipairs(getFailPatterns()) do
        local name = subject:match(p[2])
        if name then
            local qty = tonumber(name:match("%((%d+)%)%s*$"))
            name = name:gsub("%s*%(%d+%)%s*$", "")
            local m = { kind = p[1], name = name, qty = qty, subject = subject, money = num(money), items = {},
                daysLeft = type(daysLeft) == "number" and daysLeft or nil }
            readItems(i, m)
            return m
        end
    end
    return nil
end

-- A mail can be taken twice before the inbox catches up: Open All and a second
-- click both retry one that still shows its item, and the inbox is re-read in
-- between. So what's been counted follows the mail's content, not one reading:
-- claims[sig] = when each counted mail still in the inbox runs out.
local claims, seen = {}, {}

local function sigOf(m)
    if not m.sig then
        local parts = { m.kind, m.name, m.money, m.bid or 0, m.buyout or 0 }
        for _, it in ipairs(m.items) do parts[#parts + 1] = (it.id or 0) .. "x" .. it.count end
        m.sig = table.concat(parts, "|")
        m.ends = time() + (m.daysLeft or 0) * DAY
    end
    return m.sig
end

local function nearest(ends, mails, skip)
    local best, gap = nil, math.huge
    for k, m in ipairs(mails) do
        local d = math.abs(m.ends - ends)
        if not (skip and skip[k]) and d < gap then best, gap = k, d end
    end
    return best, gap
end

-- Counted mails that left take their claims with them; the rest mark theirs.
local function settle(groups)
    for sig, list in pairs(claims) do
        local mails = groups[sig] or {}
        local gone = (seen[sig] or #mails) - #mails
        while #list > 0 and gone > 0 do
            local far, farGap = #list, -1
            for k, e in ipairs(list) do
                local _, gap = nearest(e, mails)
                if gap > farGap then far, farGap = k, gap end
            end
            table.remove(list, far)
            gone = gone - 1
        end
        local used = {}
        for _, e in ipairs(list) do
            local k = nearest(e, mails, used)
            if k then used[k], mails[k].done = true, true end
        end
        if #list == 0 then claims[sig] = nil end
    end
    seen = {}
    for sig, mails in pairs(groups) do seen[sig] = #mails end
end

local function claim(m)
    local sig = sigOf(m)
    claims[sig] = claims[sig] or {}
    table.insert(claims[sig], m.ends)
end

local cache = {}
local function rebuild()
    cache = {}
    if type(GetInboxNumItems) ~= "function" then return end
    local ok, n = pcall(GetInboxNumItems)
    if not ok or type(n) ~= "number" then return end
    local groups = {}
    for i = 1, n do
        local m = readMail(i)
        cache[i] = m or false
        if m then
            local sig = sigOf(m)
            groups[sig] = groups[sig] or {}
            table.insert(groups[sig], m)
        end
    end
    settle(groups)
end
MR:On("MAIL_SHOW", rebuild)
MR:On("MAIL_INBOX_UPDATE", rebuild)

local function trim(list)
    while #list > KEEP do table.remove(list, 1) end
end

-- FIFO cost: returns cost, units covered.
local function takeCost(s, name, qty)
    local lots = s.lots[name]
    if not lots or not qty or qty <= 0 then return nil, 0 end
    local cost, got = 0, 0
    while got < qty and lots[1] do
        local l = lots[1]
        local use = math.min(l.n, qty - got)
        cost, got = cost + use * l.u, got + use
        l.n = l.n - use
        if l.n <= 0 then table.remove(lots, 1) end
    end
    if #lots == 0 then s.lots[name] = nil end
    if got == 0 then return nil, 0 end
    return math.floor(cost + 0.5), got
end

-- Entries are { d = amount, q = posted, left, t }. A sale returns its share of the
-- deposit; an expired/cancelled one loses it. minAge: sale money takes an hour,
-- auctions run 2+ hours. nil when no post matches (pre-2.6 or another addon).
local SALE_MIN_AGE = 55 * 60
local EXPIRE_MIN_AGE = 115 * 60
local function takeDeposit(s, name, qty, minAge)
    local list = name and s.deps[name]
    if not list or #list == 0 then return nil end
    local cutoff = time() - (minAge or 0)
    local pick
    for i, e in ipairs(list) do
        e.left = e.left or e.q or 1
        if e.t <= cutoff then
            if qty and e.left == qty then pick = i break end
            if not pick and (not qty or e.left >= qty) then pick = i end
        end
    end
    if not pick then
        for i, e in ipairs(list) do if e.t <= cutoff then pick = i break end end
    end
    if not pick then return nil end
    local e = list[pick]
    local q = math.max(1, e.q or 1)
    local n = math.min(qty or e.left, e.left)
    local share = math.floor(e.d * n / q + 0.5)
    e.left = e.left - n
    if e.left <= 0 then table.remove(list, pick) end
    if #list == 0 then s.deps[name] = nil end
    return share
end
Ledger._takeDeposit = takeDeposit

---------------------------------------------------------------------------
-- Recording
---------------------------------------------------------------------------
-- p = { id, qty, deposit }
function Ledger:AddDeposit(p)
    local s = store()
    local name = p and nameOf(p.id)
    if not s or not name or not p.deposit or p.deposit <= 0 then return end
    s.deps[name] = s.deps[name] or {}
    table.insert(s.deps[name], { d = math.floor(p.deposit), q = p.qty or 1, left = p.qty or 1, t = time() })
    MR:Fire("LEDGER_UPDATED")
end

function Ledger:AddSale(m)
    local s = store()
    if not s then return end
    local gross = m.money - m.deposit + m.cut
    if gross <= 0 then gross = m.bid > 0 and m.bid or m.buyout end
    -- "Auction successful: Linen Cloth (20)"; no count = 1.
    local qty = tonumber(m.subject:match("%((%d+)%)%s*$"))
    local pending, id = MR.Sales.Store(), nil
    if pending then
        -- The mail can name the version ("... of the Monkey") the countdown
        -- row doesn't, or the other way round. Best: same name, then same money.
        local best, bestScore = nil, 0
        for i, r in ipairs(pending.list) do
            if MR.Sales.SameItem(r.name, m.name) then
                local score = (r.name == m.name and 2 or 0) + (r.total == gross and 1 or 0) + 1
                if score > bestScore then best, bestScore = i, score end
            end
        end
        if best then
            local r = table.remove(pending.list, best)
            if r.id then pending.done[r.id] = time() end
            id, qty = r.itemID, qty or r.qty
            MR:Fire("SALES_UPDATED")
        end
    end
    qty = qty or 1
    takeDeposit(s, m.name, qty, SALE_MIN_AGE)
    local cost, covered = takeCost(s, m.name, qty)
    local rec = { t = time(), name = m.name, id = id or idFor(m.name), qty = qty, gross = gross, cut = m.cut,
        cost = cost, covered = covered > 0 and covered or nil }
    s.sold[#s.sold + 1] = rec
    trim(s.sold)
    MR:Fire("LEDGER_UPDATED")
    return rec
end

-- A buy made in our windows is saved straight away; `left` is how many units
-- still wait for their "You won" mail, which then only ticks them off.
function Ledger:AddBuy(id, qty, paid)
    local s = store()
    local name = nameOf(id)
    if not s or not name or type(qty) ~= "number" or type(paid) ~= "number" or MR.IsSecret(paid) then return end
    if qty <= 0 or paid <= 0 then return end
    local t = time()
    local rec = { t = t, name = name, id = id, qty = qty, paid = paid, left = qty }
    s.bought[#s.bought + 1] = rec
    if MR.Buys then
        local okB, errB = pcall(MR.Buys.AddOwn, MR.Buys, id, qty, paid, t)
        if not okB then MR:Debug("buys: " .. tostring(errB)) end
    end
    trim(s.bought)
    s.lots[name] = s.lots[name] or {}
    table.insert(s.lots[name], { n = qty, u = paid / qty, t = t, id = id })
    MR:Fire("LEDGER_UPDATED")
    return rec
end

Ledger.MATCH_DAYS = 31 -- won-auction mail lasts 30 days

-- The oldest buy still waiting for mail of this item, or nil.
local function waitingBuy(s, id, name)
    local cutoff = time() - Ledger.MATCH_DAYS * DAY
    for _, r in ipairs(s.bought) do
        if r.left and r.left > 0 and r.t >= cutoff and ((id and r.id == id) or r.name == name) then return r end
    end
end

local function lotOf(s, r)
    for i, l in ipairs(s.lots[r.name] or {}) do
        if l.t == r.t and l.id == r.id then return l, i end
    end
end

-- n units of buy r came in a mail for `got`. The mail is what was really
-- paid, and it can name the version ("... of the Monkey") that sales are
-- matched to their cost by, so the buy and its lot take both.
local function tickOff(s, r, n, got, name)
    r.q0 = r.q0 or r.paid
    r.paid = math.max(1, r.paid + got - math.floor(r.q0 * n / r.qty + 0.5))
    r.left = r.left - n
    if r.left <= 0 then r.left, r.q0 = nil, nil end
    local l, i = lotOf(s, r)
    if l then
        l.u = r.paid / r.qty
        if r.name ~= name then
            table.remove(s.lots[r.name], i)
            if #s.lots[r.name] == 0 then s.lots[r.name] = nil end
            s.lots[name] = s.lots[name] or {}
            table.insert(s.lots[name], l)
        end
    end
    r.name = name
end

function Ledger:AddPurchase(m)
    local s = store()
    if not s then return end
    local paid = m.bid > 0 and m.bid or m.buyout
    local qty, id = 0, nil
    for _, it in ipairs(m.items) do
        qty = qty + it.count
        id = id or it.id
    end
    if qty <= 0 or paid <= 0 then return end
    id = id or idFor(m.name)
    -- Already saved when bought: tick it off, more than once if the buy came
    -- in several mails. Units past what was waiting are a separate buy.
    local w = waitingBuy(s, id, m.name)
    while w and qty > 0 do
        local n = math.min(qty, w.left)
        local got = math.floor(paid * n / qty + 0.5)
        tickOff(s, w, n, got, m.name)
        paid, qty = paid - got, qty - n
        if qty > 0 then w = waitingBuy(s, id, m.name) end
    end
    if qty <= 0 or paid <= 0 then
        MR:Fire("LEDGER_UPDATED")
        return w
    end
    local t = time()
    local rec = { t = t, name = m.name, id = id, qty = qty, paid = paid }
    s.bought[#s.bought + 1] = rec
    -- Shared via Buys.lua. Days left on the mail dates the purchase.
    if MR.Buys and id then
        local at = t
        if m.daysLeft and m.daysLeft > 0 and m.daysLeft <= 30 then at = math.min(t, t - math.floor((30 - m.daysLeft) * 86400)) end
        local okB, errB = pcall(MR.Buys.AddOwn, MR.Buys, id, qty, paid, at)
        if not okB then MR:Debug("buys: " .. tostring(errB)) end
    end
    trim(s.bought)
    s.lots[m.name] = s.lots[m.name] or {}
    table.insert(s.lots[m.name], { n = qty, u = paid / qty, t = t, id = id })
    MR:Fire("LEDGER_UPDATED")
    return rec
end

-- kind: "expired" or "cancelled"
function Ledger:AddFailed(m)
    local s = store()
    if not s or not m.name then return end
    local qty, id = 0, nil
    for _, it in ipairs(m.items or {}) do
        qty = qty + (it.count or 1)
        id = id or it.id
    end
    if qty <= 0 then qty = m.qty or 1 end
    local rec = { t = time(), name = m.name, id = id or idFor(m.name), qty = qty, kind = m.kind,
        deposit = takeDeposit(s, m.name, qty, m.kind == "expired" and EXPIRE_MIN_AGE or 0) }
    s.failed[#s.failed + 1] = rec
    trim(s.failed)
    MR:Fire("LEDGER_UPDATED")
    return rec
end

-- Runs after the game's take-mail functions (hooks below).
function Ledger:Took(i, what)
    if cache[i] == nil then rebuild() end
    local m = cache[i]
    if not m or m.done then return end
    local add
    if m.kind == "seller" and (what == "money" or what == "all") and m.money > 0 then
        add = self.AddSale
    elseif m.kind == "buyer" and (what == "item" or what == "all") and #m.items > 0 then
        add = self.AddPurchase
    elseif (m.kind == "expired" or m.kind == "cancelled") and (what == "item" or what == "all") then
        add = self.AddFailed
    end
    if not add then return end
    m.done = true
    claim(m)
    add(self, m)
end

for _, h in ipairs({ { "TakeInboxMoney", "money" }, { "AutoLootMailItem", "all" }, { "TakeInboxItem", "item" } }) do
    if type(_G[h[1]]) == "function" then
        hooksecurefunc(h[1], function(i)
            local ok, err = pcall(Ledger.Took, Ledger, i, h[2])
            if not ok then MR:Debug("ledger: " .. tostring(err)) end
        end)
    end
end

---------------------------------------------------------------------------
-- Reading
---------------------------------------------------------------------------
-- net, profit (nil if not bought on the AH), partial
function Ledger.SaleResult(r)
    local net = (r.gross or 0) - (r.cut or 0)
    if not r.cost or not r.covered then return net, nil, false end
    if r.covered >= r.qty then return net, net - r.cost, false end
    return net, math.floor(net * r.covered / r.qty - r.cost + 0.5), true
end

function Ledger:Sold() local s = store(); return s and s.sold or {} end
function Ledger:Bought() local s = store(); return s and s.bought or {} end
function Ledger:Failed() local s = store(); return s and s.failed or {} end

-- total, count
function Ledger:Lost(since)
    local total, n = 0, 0
    for _, r in ipairs(self:Failed()) do
        if r.t >= (since or 0) then
            n = n + 1
            total = total + (r.deposit or 0)
        end
    end
    return total, n
end

-- count, money, profit (known-cost sales minus lost deposits), lost deposits
function Ledger:Totals(kind, since)
    if kind == "failed" then
        local lost, n = self:Lost(since)
        return n, lost, nil, lost
    end
    local n, money, profit, withProfit = 0, 0, 0, 0
    local list = kind == "sold" and self:Sold() or self:Bought()
    for _, r in ipairs(list) do
        if r.t >= (since or 0) then
            n = n + 1
            if kind == "sold" then
                local net, p = Ledger.SaleResult(r)
                money = money + net
                if p then profit, withProfit = profit + p, withProfit + 1 end
            else
                money = money + (r.paid or 0)
            end
        end
    end
    if kind ~= "sold" then return n, money, nil end
    local lost = self:Lost(since)
    if withProfit == 0 and lost == 0 then return n, money, nil, 0 end
    return n, money, profit - lost, lost
end

function Ledger.TodayStart()
    local d = date("*t")
    d.hour, d.min, d.sec = 0, 0, 0
    return time(d)
end

---------------------------------------------------------------------------
-- Per-item record across this realm's characters. Rebuilt only on new records.
---------------------------------------------------------------------------
local statsIndex
MR:RegisterCallback("LEDGER_UPDATED", function() statsIndex = nil end)
MR:RegisterCallback("MARKET_READY", function() statsIndex = nil end)

local function buildIndex()
    local idx = {}
    local suffix = "@" .. MR:RealmKey()
    local function get(name)
        local e = idx[name]
        if not e then
            e = { sold = 0, soldQty = 0, expired = 0, cancelled = 0, lost = 0 }
            idx[name] = e
        end
        return e
    end
    for key, s in pairs(MR.db and MR.db.ledger or {}) do
        if type(key) == "string" and key:sub(-#suffix) == suffix and type(s) == "table" then
            for _, r in ipairs(s.sold or {}) do
                local e = get(r.name)
                e.sold, e.soldQty = e.sold + 1, e.soldQty + (r.qty or 1)
                if not e.soldT or r.t > e.soldT then e.soldT, e.soldEach = r.t, (r.gross or 0) / math.max(1, r.qty or 1) end
            end
            for _, r in ipairs(s.bought or {}) do
                local e = get(r.name)
                if not e.boughtT or r.t > e.boughtT then e.boughtT, e.boughtEach = r.t, (r.paid or 0) / math.max(1, r.qty or 1) end
            end
            for _, r in ipairs(s.failed or {}) do
                local e = get(r.name)
                if r.kind == "cancelled" then e.cancelled = e.cancelled + 1 else e.expired = e.expired + 1 end
                e.lost = e.lost + (r.deposit or 0)
            end
        end
    end
    for _, e in pairs(idx) do
        local tries = e.sold + e.expired + e.cancelled
        e.rate = tries > 0 and e.sold / tries or nil
    end
    return idx
end

function Ledger:ItemStats(item)
    if not MR.db then return nil end
    local name = type(item) == "number" and nameOf(item) or item
    if not name then return nil end
    statsIndex = statsIndex or buildIndex()
    return statsIndex[name]
end

-- "8 sold, 2 expired (80% sold)"
function Ledger.RecordText(e)
    if not e then return nil end
    local parts = { e.sold .. " sold" }
    if e.expired > 0 then parts[#parts + 1] = e.expired .. " expired" end
    if e.cancelled > 0 then parts[#parts + 1] = e.cancelled .. " cancelled" end
    local text = table.concat(parts, ", ")
    if e.rate and (e.expired + e.cancelled) > 0 then text = text .. string.format(" (%d%% sold)", math.floor(e.rate * 100 + 0.5)) end
    return text
end

---------------------------------------------------------------------------
-- Holdings and price-drop alerts
---------------------------------------------------------------------------
-- name -> { id, qty, cost, each }. Cached; tooltips hit this on every item.
local holdingsCache
MR:RegisterCallback("LEDGER_UPDATED", function() holdingsCache = nil end)
MR:RegisterCallback("MARKET_READY", function() holdingsCache = nil end)
function Ledger:Holdings()
    local s = store()
    if not s then return {} end
    if holdingsCache and holdingsCache.store == s then return holdingsCache.list end
    local out = {}
    for name, lots in pairs(s.lots) do
        local qty, cost, id = 0, 0, nil
        for _, l in ipairs(lots) do
            qty, cost = qty + l.n, cost + l.n * l.u
            id = id or l.id
        end
        if not id then
            for i = #s.bought, 1, -1 do if s.bought[i].name == name and s.bought[i].id then id = s.bought[i].id break end end
        end
        if qty > 0 then out[name] = { id = id, qty = qty, cost = cost, each = cost / qty } end
    end
    holdingsCache = { store = s, list = out }
    return out
end

-- Older clients ignore the extra GetItemCount args.
local function haveCount(id)
    local get = (C_Item and C_Item.GetItemCount) or GetItemCount
    if get then
        local ok, n = pcall(get, id, true, false, true, true)
        if ok and type(n) == "number" and not MR.IsSecret(n) then return n end
    end
    local _, n = MR.Trade:FindItem(id)
    return n or 0
end
Ledger.HaveCount = haveCount

function Ledger.HaveSplit(id)
    local total = haveCount(id)
    local get = (C_Item and C_Item.GetItemCount) or GetItemCount
    local bags
    if get then
        local ok, n = pcall(get, id, false, false, false, false)
        if ok and type(n) == "number" and not MR.IsSecret(n) then bags = n end
    end
    if not bags then
        local _, n = MR.Trade:FindItem(id)
        bags = n or 0
    end
    bags = math.min(bags, total)
    return bags, total - bags
end

-- Alert once at a 10% drop; again after another 10% or a recovery.
function Ledger:CheckPriceDrops()
    local s = store()
    local settings = MR.db and MR.db.settings
    if not s or not settings or not MR.market then return {} end
    local hits = {}
    for name, h in pairs(self:Holdings()) do
        local market = h.id and DB:Value(h.id)
        if market and market > 0 then
            local held = math.min(h.qty, haveCount(h.id))
            local was = s.drops[name]
            if held > 0 and market < h.each * (1 - DROP) then
                if not was or market < was * (1 - DROP) then
                    s.drops[name] = market
                    hits[#hits + 1] = { name = name, id = h.id, market = market, each = h.each, held = held }
                end
            elseif was and market >= h.each then
                s.drops[name] = nil
            end
        end
    end
    for name in pairs(s.drops) do if not s.lots[name] then s.drops[name] = nil end end
    if #hits == 0 or not settings.priceDropAlert then return hits end
    table.sort(hits, function(a, b) return (a.each - a.market) * a.held > (b.each - b.market) * b.held end)
    if #hits <= 2 then
        for _, h in ipairs(hits) do
            local link = (MR.ItemInfo(h.id) or {}).link or h.name
            MR:Notice(string.format("|cffe5534bPrice drop|r: %s is now %s each - you paid %s (you have %d, %d%% under).",
                link, MR.Money(h.market), MR.Money(h.each), h.held, math.floor((1 - h.market / h.each) * 100 + 0.5)))
        end
    else
        local names = {}
        for i = 1, math.min(4, #hits) do names[i] = hits[i].name end
        MR:Notice(string.format("|cffe5534bPrice drops|r on %d items you bought: %s%s. See Auctions > Purchases.",
            #hits, table.concat(names, ", "), #hits > 4 and ", ..." or ""))
    end
    MR:Fire("PRICE_DROPS", hits)
    return hits
end

local dropTimer, lastDropCheck = nil, 0
local function dropsSoon()
    if dropTimer then return end
    dropTimer = true
    local wait = math.max(10, 30 - (GetTime() - lastDropCheck))
    C_Timer.After(wait, function()
        dropTimer = nil
        lastDropCheck = GetTime()
        local ok, err = pcall(Ledger.CheckPriceDrops, Ledger)
        if not ok then MR:Debug("price drops: " .. tostring(err)) end
    end)
end
MR:RegisterCallback("DATA_UPDATED", dropsSoon)
MR:RegisterCallback("LEDGER_UPDATED", dropsSoon)

function Ledger:Prune()
    local s = store()
    if not s then return end
    local cutoff = time() - LOT_DAYS * DAY
    for name, lots in pairs(s.lots) do
        for i = #lots, 1, -1 do
            if lots[i].t < cutoff then table.remove(lots, i) end
        end
        if #lots == 0 then s.lots[name] = nil end
    end
    holdingsCache = nil
    local dcut = time() - DEPOSIT_DAYS * DAY
    for name, list in pairs(s.deps) do
        for i = #list, 1, -1 do
            if list[i].t < dcut then table.remove(list, i) end
        end
        if #list == 0 then s.deps[name] = nil end
    end
end
MR:RegisterCallback("MARKET_READY", function()
    pcall(Ledger.Prune, Ledger)
    C_Timer.After(60, dropsSoon)
end)
