-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Advanced Market Tool: price storage, market value math, history, and search.
local _, MR = ...

local DB = {}
MR.Database = DB

local DAY = MR.DAY
local floor, max, min, sqrt = math.floor, math.max, math.min, math.sqrt

-- Daily history:
--   it.t  today: { day, [1] market, [2] lowest, [3] qty, [4] sold, [5] scans, [6] watched }
--   it.h  earlier days, base 36, newest first: "day:market:lowest:qty:sold:scans[:watched];..."
-- watched = minutes the sales were measured over. sold without watched (2.6 and older) is ignored.
local D_MARKET, D_MIN, D_QTY, D_SOLD, D_COUNT, D_WATCH = 1, 2, 3, 4, 5, 6
DB.D_MARKET, DB.D_MIN, DB.D_QTY, DB.D_SOLD, DB.D_COUNT, DB.D_WATCH = D_MARKET, D_MIN, D_QTY, D_SOLD, D_COUNT, D_WATCH

local B36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local function b36(n)
    if not n then return "" end
    n = floor(n)
    if n <= 0 then return "0" end
    local s = ""
    while n > 0 do
        local r = n % 36
        s = B36:sub(r + 1, r + 1) .. s
        n = floor(n / 36)
    end
    return s
end
-- tonumber(s, 36) caps at 2^32-1 on Windows (~429k gold), so do it by hand.
local function n36(s)
    if not s or s == "" then return nil end
    if #s <= 6 then return tonumber(s, 36) end
    local n = 0
    for i = 1, #s do
        local c = s:byte(i)
        local d = (c >= 48 and c <= 57 and c - 48) or (c >= 97 and c <= 122 and c - 87) or (c >= 65 and c <= 90 and c - 55)
        if not d then return nil end
        n = n * 36 + d
    end
    return n
end
-- 7th field optional: 2.6 days still parse, and 2.6 skips it.
local ENTRY = "^(%w+):(%w*):(%w*):(%w*):(%w*):(%w*):?(%w*)"

local function encodeDay(day, m, lo, q, s, c, w)
    local e = b36(day) .. ":" .. b36(m) .. ":" .. b36(lo) .. ":" .. b36(q) .. ":" .. b36(s) .. ":" .. b36(c)
    if w then e = e .. ":" .. b36(w) end
    return e
end

local function unpackAll(h)
    local out = {}
    if not h or h == "" then return out end
    for entry in h:gmatch("[^;]+") do
        local day, m, lo, q, s, c, w = entry:match(ENTRY)
        if day then out[#out + 1] = { n36(day), n36(m), n36(lo), n36(q), n36(s), n36(c), n36(w) } end
    end
    return out
end

local function packAll(list)
    table.sort(list, function(a, b) return a[1] > b[1] end)
    local parts = {}
    for i, e in ipairs(list) do parts[i] = encodeDay(e[1], e[2], e[3], e[4], e[5], e[6], e[7]) end
    return #parts > 0 and table.concat(parts, ";") or nil
end

-- Per-item totals over earlier days. Memory only, rebuilt daily.
local pastCache = setmetatable({}, { __mode = "k" })

-- Old saves with one table per day in it.d.
local function migrate(it)
    local d = it.d
    it.d = nil
    if type(d) ~= "table" or not next(d) then return end
    local list = unpackAll(it.h)
    local have = {}
    for _, e in ipairs(list) do have[e[1]] = e end
    if it.t and it.t.day then
        local t = it.t
        list[#list + 1] = { t.day, t[1], t[2], t[3], t[4], t[5], t[6] }
        have[t.day] = list[#list]
        it.t = nil
    end
    for day, r in pairs(d) do
        if type(day) == "number" and type(r) == "table" then
            local e = have[day]
            if e then
                e[2], e[3], e[4] = e[2] or r[1], e[3] or r[2], e[4] or r[3]
                e[5], e[6] = e[5] or r[4], e[6] or r[5]
            else
                list[#list + 1] = { day, r[1], r[2], r[3], r[4], r[5] }
            end
        end
    end
    table.sort(list, function(a, b) return a[1] > b[1] end)
    local today = MR.Today()
    if list[1] and list[1][1] == today then
        local e = table.remove(list, 1)
        it.t = { day = e[1], e[2], e[3], e[4], e[5], e[6], e[7] }
    end
    it.h = packAll(list)
    pastCache[it] = nil
end
DB.Migrate = migrate

local function roll(it, today)
    local t = it.t
    if not t or not t.day or t.day >= today then return end
    local e = encodeDay(t.day, t[1], t[2], t[3], t[4], t[5], t[6])
    if it.h and it.h ~= "" then
        local newest = n36(it.h:match("^(%w+):") or "")
        if newest and newest >= t.day then
            local list = unpackAll(it.h)
            local merged = false
            for _, x in ipairs(list) do
                if x[1] == t.day then
                    x[2], x[3], x[4] = t[1] or x[2], t[2] or x[3], t[3] or x[4]
                    if t[6] or not x[7] then x[5], x[7] = t[4], t[6] end
                    x[6] = t[5] or x[6]
                    merged = true
                end
            end
            if not merged then list[#list + 1] = { t.day, t[1], t[2], t[3], t[4], t[5], t[6] } end
            it.h = packAll(list)
        else
            it.h = e .. ";" .. it.h
        end
    else
        it.h = e
    end
    it.t = nil
    pastCache[it] = nil
end

-- fn(day, market, lowest, qty, sold, count, watched), newest first.
-- Stops before fromDay, or when fn returns true.
function DB.EachDay(it, fromDay, fn)
    if not it then return end
    if it.d then migrate(it) end
    fromDay = fromDay or 0
    local t = it.t
    if t and t.day and t.day >= fromDay then
        if fn(t.day, t[1], t[2], t[3], t[4], t[5], t[6]) then return end
    end
    local h = it.h
    if not h or h == "" then return end
    for entry in h:gmatch("[^;]+") do
        local day, m, lo, q, s, c, w = entry:match(ENTRY)
        if day then
            local dn = n36(day)
            if dn < fromDay then return end
            if not (t and t.day == dn) then
                if fn(dn, n36(m), n36(lo), n36(q), n36(s), n36(c), n36(w)) then return end
            end
        end
    end
end

function DB.GetDay(it, day)
    local out
    DB.EachDay(it, day, function(d, m, lo, q, s, c, w)
        if d == day then out = { m, lo, q, s, c, w } return true end
    end)
    return out
end

-- days = { [day] = { market, lowest, qty, sold, count, watched } }
function DB.SetDays(it, days)
    if it.d then migrate(it) end
    local today = MR.Today()
    roll(it, today)
    local past = false
    for day, r in pairs(days) do
        if day == today then
            it.t = { day = day, r[1], r[2], r[3], r[4], r[5], r[6] }
        elseif day < today then
            past = true
        end
    end
    if past then
        local list = unpackAll(it.h)
        local at = {}
        for _, e in ipairs(list) do at[e[1]] = e end
        for day, r in pairs(days) do
            if day < today then
                local e = at[day]
                if e then
                    e[2], e[3], e[4], e[5], e[6], e[7] = r[1], r[2], r[3], r[4], r[5], r[6]
                else
                    list[#list + 1] = { day, r[1], r[2], r[3], r[4], r[5], r[6] }
                end
            end
        end
        it.h = packAll(list)
        pastCache[it] = nil
    end
    DB.Touch()
end
function DB.SetDay(it, day, r) DB.SetDays(it, { [day] = r }) end

local function pastTotals(it, today)
    local c = pastCache[it]
    if c and c.day == today then return c end
    c = { day = today, sum30 = 0, n30 = 0, sum7 = 0, n7 = 0, sum3 = 0, n3 = 0, sumP = 0, nP = 0,
        sold7 = 0, soldSum = 0, watch = 0 }
    if it.d then migrate(it) end
    local function add(day, m, lo, sold, watched)
        local back = today - day
        if back < 1 or back > 29 then return end
        if m then
            c.sum30, c.n30 = c.sum30 + m, c.n30 + 1
            if back < 7 then c.sum7, c.n7 = c.sum7 + m, c.n7 + 1 end
            if back < 3 then c.sum3, c.n3 = c.sum3 + m, c.n3 + 1 end
            if back <= 7 then c.sumP, c.nP = c.sumP + m, c.nP + 1 end
            if not c.hi30 or m > c.hi30 then c.hi30 = m end
            local l = lo or m
            if not c.lo30 or l < c.lo30 then c.lo30 = l end
        end
    end
    local t = it.t
    if t and t.day and t.day < today then add(t.day, t[1], t[2], t[4], t[6]) end
    local h = it.h
    if h and h ~= "" then
        local fromDay = today - 29
        for entry in h:gmatch("[^;]+") do
            local day, m, lo, sold, w = entry:match("^(%w+):(%w*):(%w*):%w*:(%w*):%w*:?(%w*)")
            local dn = day and n36(day)
            if dn then
                if dn < fromDay then break end
                if not (t and t.day == dn) then
                    add(dn, n36(m), n36(lo),
                        n36(sold), n36(w))
                end
            end
        end
    end
    pastCache[it] = c
    return c
end
DB.PastTotals = pastTotals

local function todayRec(it, today)
    local t = it.t
    if t and t.day == today then return t end
    return nil
end

local function avgRecent(it, days)
    local today = MR.Today()
    local p = pastTotals(it, today)
    local sum, n
    if days >= 30 then sum, n = p.sum30, p.n30 elseif days >= 8 then sum, n = p.sumP, p.nP else sum, n = p.sum7, p.n7 end
    local t = todayRec(it, today)
    if t and t[1] then sum, n = sum + t[1], n + 1 end
    return n > 0 and floor(sum / n + 0.5) or nil, n
end

DB.SHARED_STATS_AGE = 7 * 86400 -- seconds

function DB:GetMarket(key)
    local markets = MR.db.markets
    if not markets[key] then
        markets[key] = { items = {}, scans = {} }
    end
    local m = markets[key]
    m.items = m.items or {}
    m.scans = m.scans or {}
    return m
end

-- Newer current price wins; history days we lack are filled in.
local function mergeItem(dst, src)
    if src.d then migrate(src) end
    if dst.d then migrate(dst) end
    if src.cur and src.cur.ts and (not dst.cur or not dst.cur.ts or src.cur.ts > dst.cur.ts) then dst.cur = src.cur end
    local function lts(l) return l and tonumber(l:match("^(%w+)|") or "", 36) end
    if src.l and (not dst.l or (lts(src.l) or 0) > (lts(dst.l) or 0)) then dst.l = src.l end
    if src.ns and src.ns.ts and (not dst.ns or (dst.ns.ts or 0) < src.ns.ts) then dst.ns = src.ns end
    for label, v in pairs(src.vs or {}) do
        dst.vs = dst.vs or {}
        local mine = dst.vs[label]
        if not mine or (v.ts or 0) > (mine.ts or 0) then dst.vs[label] = v end
    end
    for _, k in ipairs({ "n", "q", "tx", "v", "c", "sc" }) do
        if dst[k] == nil then dst[k] = src[k] end
    end
    local have = {}
    DB.EachDay(dst, 0, function(day, m, lo, q, s, c, w) have[day] = { m, lo, q, s, c, w } end)
    local writes, any = {}, false
    DB.EachDay(src, 0, function(day, m, lo, q, s, c, w)
        local d = have[day]
        if not d then
            if m or w then
                writes[day] = { m, lo, q, s, c, w }
                any = true
            end
        else
            local r = { d[1], d[2], d[3], d[4], d[5], d[6] }
            local changed = false
            if m and not d[1] then
                -- only had sales for that day
                r[1], r[2], r[3], r[5] = m, lo, q, math.max(d[5] or 0, c or 0)
                changed = true
            end
            -- Longer measurement wins. Both markets may have watched the same hours.
            if w and w > (d[6] or 0) then
                r[4], r[6] = s or 0, w
                changed = true
            end
            if changed then
                writes[day] = r
                any = true
            end
        end
    end)
    if any then DB.SetDays(dst, writes) end
    pastCache[dst] = nil
end

-- Items only in src move over. Shared ones merge now, or get queued on `later`.
function DB:MergeMarket(dst, src, later)
    dst.items = dst.items or {}
    for id, it in pairs(src.items or {}) do
        local mine = dst.items[id]
        if not mine then
            dst.items[id] = it
        elseif later then
            later[#later + 1] = { id, it }
        else
            mergeItem(mine, it)
        end
    end
    if (src.lastFull or 0) > (dst.lastFull or 0) then
        dst.lastFull, dst.snap = src.lastFull, src.snap
    end
    for _, k in ipairs({ "syncedTo", "netFull" }) do
        if (src[k] or 0) > (dst[k] or 0) then dst[k] = src[k] end
    end
    dst.scans = dst.scans or {}
    for _, e in ipairs(src.scans or {}) do dst.scans[#dst.scans + 1] = e end
    table.sort(dst.scans, function(a, b) return (a.ts or 0) > (b.ts or 0) end)
    while #dst.scans > 30 do table.remove(dst.scans) end
    dst.shareSince, dst.shareBucket = nil, nil
    if not (dst.baseNames and src.baseNames) then dst.baseNames = nil end
    DB.Touch()
end

-- Retail: connected realms share one AH. Returns markets merged.
local mergeWhere
function DB:MergeConnected(key, realms)
    local inGroup = {}
    for _, r in ipairs(realms or {}) do inGroup[MR.NormRealm(r)] = true end
    return mergeWhere(key, function(k) return inGroup[MR.NormRealm(k)] end)
end

-- Forever: one AH per region/ruleset/faction. Before 2.6.1 markets were
-- saved per server ("...Realm7PvE-Horde").
function DB:MergeForever(key)
    -- 2.6.1's first build could save "-Horde" before the realm name was known.
    local faction = key:match("%-([^%-]+)$")
    return mergeWhere(key, function(k)
        return MR.ForeverMarket(k) == key or (faction ~= nil and (k == "-" .. faction or k == "Unknown-" .. faction))
    end)
end

mergeWhere = function(key, belongs)
    local markets = MR.db and MR.db.markets
    if not markets or not key then return 0 end
    local old = {}
    for k in pairs(markets) do
        if k ~= key and belongs(k) then old[#old + 1] = k end
    end
    table.sort(old)
    for _, k in ipairs(old) do
        if markets[key] then
            local p = MR.db.mergePending
            if not p or p.key ~= key then
                p = { key = key, items = {} }
                MR.db.mergePending = p
            end
            DB:MergeMarket(markets[key], markets[k], p.items)
        else
            markets[key] = markets[k]
        end
        markets[k] = nil
    end
    if #old > 0 then MR.mergedMarkets = old end
    return #old
end

-- A few hundred per frame. Leftovers are saved and finish next login.
function DB:RunPendingMerge(done)
    local p = MR.db and MR.db.mergePending
    if not p then if done then done() end return end
    local dst = MR.db.markets[p.key]
    if not dst or MR:MarketKey() ~= p.key then
        if done then done() end
        return
    end
    dst.items = dst.items or {}
    local function step()
        local list = MR.db.mergePending and MR.db.mergePending.items
        if not list then return end
        local n = 0
        while #list > 0 and n < 300 do
            local e = table.remove(list)
            local mine = dst.items[e[1]]
            if mine then mergeItem(mine, e[2]) else dst.items[e[1]] = e[2] end
            n = n + 1
        end
        if #list > 0 then
            C_Timer.After(0, step)
        else
            MR.db.mergePending = nil
            DB.Touch()
            MR:Fire("DATA_UPDATED")
            if done then done() end
        end
    end
    step()
end
MR:RegisterCallback("MARKET_READY", function()
    C_Timer.After(2, function() DB:RunPendingMerge() end)
end)

function DB:Item(itemID, create)
    local items = MR.market and MR.market.items
    if not items then return nil end
    local it = items[itemID]
    if not it and create then
        it = {}
        items[itemID] = it
    end
    if it and it.d then migrate(it) end
    return it
end

---------------------------------------------------------------------------
-- Market value: cheapest 15-30% of supply (stop at a 20% price jump), drop
-- outliers past 1.5 SD, weighted mean. listings is sorted in place.
---------------------------------------------------------------------------
function DB.CalcMarket(listings)
    local n = #listings
    if n == 0 then return nil end
    table.sort(listings, function(a, b) return a[1] < b[1] end)

    local total = 0
    for i = 1, n do
        if not listings[i][2] or listings[i][2] < 1 then listings[i][2] = 1 end
        total = total + listings[i][2]
    end
    local lowCut, highCut = total * 0.15, total * 0.30

    local picked, used = {}, 0
    for i = 1, n do
        local price, qty = listings[i][1], listings[i][2]
        if used >= lowCut and #picked > 0 then
            local prev = picked[#picked][1]
            if used >= highCut or price > prev * 1.2 then break end
        end
        picked[#picked + 1] = listings[i]
        used = used + qty
    end

    local function wmean(set)
        local sum, w = 0, 0
        for i = 1, #set do sum = sum + set[i][1] * set[i][2]; w = w + set[i][2] end
        return w > 0 and sum / w or nil, w
    end

    local mean, w = wmean(picked)
    local var = 0
    for i = 1, #picked do var = var + picked[i][2] * (picked[i][1] - mean) ^ 2 end
    local sd = sqrt(var / w)

    local kept = {}
    for i = 1, #picked do
        if math.abs(picked[i][1] - mean) <= 1.5 * sd then kept[#kept + 1] = picked[i] end
    end
    if #kept == 0 then kept = picked end

    local market = wmean(kept)
    return floor(market + 0.5), listings[1][1], total, n
end

-- deal = listed at <= 70% of baseline; flip = listed under vendor price.
-- Call after CalcMarket (list is sorted).
DB.DEAL_RATIO = 0.70

function DB.FindDeals(listings, baseline, vendor, cut)
    local dq, dp, fq, fp = 0, 0, 0, 0
    cut = cut or 0.05
    for i = 1, #listings do
        local price, qty = listings[i][1], listings[i][2]
        local hit = false
        if baseline and baseline > 0 and price <= baseline * DB.DEAL_RATIO then
            dq = dq + qty
            dp = dp + (baseline * (1 - cut) - price) * qty
            hit = true
        end
        if vendor and vendor > 0 and price < vendor then
            fq = fq + qty
            fp = fp + (vendor - price) * qty
            hit = true
        end
        if not hit then break end -- sorted: nothing further can qualify
    end
    return dq, floor(dp), fq, floor(fp)
end

---------------------------------------------------------------------------
-- Recording
---------------------------------------------------------------------------
-- Typical price before this scan.
function DB:Baseline(itemID, market)
    local it = self:Item(itemID)
    local prev = it and (avgRecent(it, 8))
    if prev and market then return math.min(prev, market) end
    return prev or market
end

function DB:Analyze(itemID, listings)
    if #listings == 0 then return nil end
    local m, lo, qty, n = DB.CalcMarket(listings)
    local vendor = self:Vendor(itemID)
    local cut = MR.db and MR.db.settings.ahCut or 0.05
    local dq, dp, fq, fp = DB.FindDeals(listings, self:Baseline(itemID, m), vendor, cut)
    return { m, lo, qty, n, dq, dp, fq, fp }
end

-- stats = { market, min, quantity, listings, dealQty, dealProfit, flipQty, flipProfit, timeLeftBand }
-- sold and watched come together or not at all.
function DB:Record(itemID, stats, ts, sold, meta, isFull, watched)
    DB.Touch()
    local it = self:Item(itemID, true)
    if meta then
        -- Listing name can be a bonus version ("Durable Hat of Magic"); prefer the base name.
        if meta.name and meta.name ~= "" and not it.v then it.n = meta.name end
        if meta.quality and meta.quality >= 0 then it.q = meta.quality end
        if meta.texture then it.tx = meta.texture end
    end
    local day = floor(ts / DAY)
    local today = MR.Today()
    local d
    if day == today then
        roll(it, today)
        d = it.t
    end
    local pastDay = day ~= today
    if pastDay then d = DB.GetDay(it, day) end

    if stats then
        if isFull and MR.Guard then MR.Guard:OwnPrice(itemID, stats[1], ts) end
        local prevTl, prevTlTs = it.cur and it.cur.tl, it.cur and it.cur.tlTs
        it.cur = { m = stats[1], min = stats[2], qty = stats[3], num = stats[4], ts = ts, full = isFull or nil }
        if (stats[5] or 0) > 0 then it.cur.dq, it.cur.dp = stats[5], stats[6] end
        if (stats[7] or 0) > 0 then it.cur.fq, it.cur.fp = stats[7], stats[8] end
        if stats[9] then
            it.cur.tl, it.cur.tlTs = stats[9], ts
        elseif prevTl then
            it.cur.tl, it.cur.tlTs = prevTl, prevTlTs
        end
        if not d then
            d = { stats[1], stats[2], stats[3], nil, 0 }
            if not pastDay then
                d.day = day
                it.t = d
            end
        end
        local c = d[D_COUNT] or 0
        if d[D_MARKET] then
            d[D_MARKET] = floor((d[D_MARKET] * c + stats[1]) / (c + 1) + 0.5)
            d[D_QTY] = floor(((d[D_QTY] or 0) * c + stats[3]) / (c + 1) + 0.5)
            d[D_MIN] = min(d[D_MIN] or stats[2], stats[2])
        else
            d[D_MARKET], d[D_MIN], d[D_QTY] = stats[1], stats[2], stats[3]
        end
        d[D_COUNT] = c + 1
    elseif isFull and it.cur then
        -- Gone: supply 0, keep last price. goneAt is shared for a day.
        if not it.cur.gone then it.cur.goneAt = ts end
        it.cur.qty, it.cur.num, it.cur.ts, it.cur.full = 0, 0, ts, true
        it.cur.gone = true
        it.cur.dq, it.cur.dp, it.cur.fq, it.cur.fp = nil, nil, nil, nil
    end

    if sold and watched and watched > 0 then
        if not d then
            d = { nil, nil, nil, nil, 0 }
            if not pastDay then
                d.day = day
                it.t = d
            end
        end
        -- pre-2.7.0 sold without watched
        if not d[D_WATCH] then d[D_SOLD] = nil end
        d[D_SOLD] = (d[D_SOLD] or 0) + sold
        d[D_WATCH] = (d[D_WATCH] or 0) + watched
    end
    if pastDay and d and day < today then DB.SetDay(it, day, d) end
end

---------------------------------------------------------------------------
-- Random-suffix gear ("Ranger Cloak of the Monkey"): each version keeps its
-- own price beside the all-versions one. it.vs[label] = { m, min, qty, ts, d }
-- with d[day] = that day's price, last 7 days only.
---------------------------------------------------------------------------
DB.VERSION_KEEP = 30 * 86400
DB.VERSION_DAYS = 7

-- "of the Monkey" from the base name and the listing's full name.
function DB.VersionLabel(base, name)
    if type(base) ~= "string" or type(name) ~= "string" or MR.IsSecret(name) then return nil end
    if #name <= #base + 1 or name:sub(1, #base + 1) ~= base .. " " then return nil end
    return name:sub(#base + 2)
end

-- list: a full scan's { unit, count, name } (name only where it differs from
-- firstName; mixed says some do). nil list: the item wasn't listed at all.
function DB:RecordVersions(itemID, list, firstName, ts, mixed)
    local it = self:Item(itemID)
    if not it then return end
    local by
    local base = list and firstName and self:Name(itemID)
    if list and firstName and not base then return end -- name not loaded yet: next scan
    if list and firstName and (mixed or firstName ~= base) then
        for i = 1, #list do
            local l = list[i]
            local label = DB.VersionLabel(base, l[3] or firstName)
            if label then
                by = by or {}
                local v = by[label]
                if not v then v = {}; by[label] = v end
                v[#v + 1] = { l[1], l[2] }
            end
        end
    end
    if not by and not it.vs then return end
    local vs = it.vs or {}
    local day = floor(ts / DAY)
    for label, l in pairs(by or {}) do
        local m, lo, qty = DB.CalcMarket(l)
        local v = vs[label]
        if not v then v = {}; vs[label] = v end
        v.m, v.min, v.qty, v.ts = m, lo, qty, ts
        v.d = v.d or {}
        v.d[day] = v.d[day] and floor((v.d[day] + m) / 2 + 0.5) or m
        for dd in pairs(v.d) do
            if dd <= day - DB.VERSION_DAYS then v.d[dd] = nil end
        end
    end
    for label, v in pairs(vs) do
        if not (by and by[label]) then
            if ts - (v.ts or 0) > DB.VERSION_KEEP then vs[label] = nil else v.qty = 0 end
        end
    end
    it.vs = next(vs) and vs or nil
    DB.Touch()
end

-- That version's numbers, or nil if it hasn't been seen.
function DB:VersionStats(itemID, label)
    local it = label and self:Item(itemID)
    local v = it and it.vs and it.vs[label]
    if not v or not v.m then return nil end
    local sum, n = 0, 0
    local today = MR.Today()
    for dd, m in pairs(v.d or {}) do
        if dd > today - DB.VERSION_DAYS then sum, n = sum + m, n + 1 end
    end
    return { market = v.m, min = v.min, qty = v.qty or 0, ts = v.ts, gone = (v.qty or 0) == 0,
        avg7 = n > 0 and floor(sum / n + 0.5) or nil }
end

function DB:LogScan(entry)
    local scans = MR.market.scans
    table.insert(scans, 1, entry)
    while #scans > 30 do table.remove(scans) end
end

local function trimOld(h, cutoff)
    if not h or h == "" then return h end
    local tail = h:match("([^;]+)$")
    local oldest = tail and n36(tail:match("^(%w+):") or "")
    if not oldest or oldest >= cutoff then return h end
    local pos, keep = 1, 0
    while true do
        local s, e, day = h:find("(%w+):[^;]*", pos)
        if not s then break end
        if n36(day) < cutoff then break end
        keep = e
        pos = e + 2
    end
    return keep > 0 and h:sub(1, keep) or nil
end

---------------------------------------------------------------------------
-- Last seen listings, shown while the AH is closed. One string per item, base 36:
--   "time|source|market:units:auctions|price:units:auctions;..."
---------------------------------------------------------------------------
local LISTING_TIERS = 10
DB.LISTING_KEEP = 3 * DAY

function DB.ListingSnapshot(list, market)
    local by, tiers, total, num = {}, {}, 0, 0
    for _, l in ipairs(list or {}) do
        local u, q = floor((l[1] or 0) + 0.5), floor(l[2] or 1)
        if u > 0 and q > 0 then
            local t = by[u]
            if not t then
                t = { u, 0, 0 }
                by[u] = t
                tiers[#tiers + 1] = t
            end
            t[2], t[3] = t[2] + q, t[3] + 1
            total, num = total + q, num + 1
        end
    end
    table.sort(tiers, function(a, b) return a[1] < b[1] end)
    for i = #tiers, LISTING_TIERS + 1, -1 do tiers[i] = nil end
    return { market = market, total = total, num = num, tiers = tiers }
end

function DB.EncodeTiers(tiers, maxLen)
    local parts, len = {}, 0
    for _, t in ipairs(tiers or {}) do
        local e = b36(t[1]) .. ":" .. b36(t[2]) .. ":" .. b36(t[3])
        if maxLen and len + #e + 1 > maxLen then break end
        parts[#parts + 1] = e
        len = len + #e + 1
    end
    return table.concat(parts, ";")
end

function DB.DecodeTiers(s)
    local tiers = {}
    for u, a, n in (s or ""):gmatch("(%w+):(%w+):(%w+)") do
        u, a, n = n36(u), n36(a), n36(n)
        if u and a and n and u > 0 and a > 0 and n > 0 then tiers[#tiers + 1] = { u, a, n } end
        if #tiers >= LISTING_TIERS then break end
    end
    table.sort(tiers, function(x, y) return x[1] < y[1] end)
    return tiers
end

local function listingTime(l) return l and tonumber(l:match("^(%w+)|") or "", 36) end

-- src: "" for ours, else the sharer's name.
function DB:SaveListings(itemID, ts, snap, src)
    if not itemID or not ts or not snap then return false end
    local it = self:Item(itemID, true)
    if not it then return false end
    local old = listingTime(it.l)
    if old and old > ts then return false end
    src = (src or ""):gsub("[|;:]", "")
    it.l = b36(ts) .. "|" .. src .. "|" .. b36(snap.market or 0) .. ":" .. b36(snap.total or 0) .. ":"
        .. b36(snap.num or 0) .. "|" .. DB.EncodeTiers(snap.tiers)
    return true
end

-- Real names saved by older versions are never shown.
function DB.ListingSource(snap)
    local src = snap and snap.src or ""
    if src == "" then return "(your scan)" end
    local fake = src:match("^~(.+)$")
    return "(shared by " .. (fake or "another player") .. ")"
end

function DB:Listings(itemID)
    local it = itemID and self:Item(itemID)
    local s = it and it.l
    if not s then return nil end
    local ts, src, m, total, num, tiers = s:match("^(%w+)|([^|]*)|(%w*):(%w*):(%w*)|(.*)$")
    if not ts then return nil end
    local market = n36(m)
    return { ts = n36(ts), src = src, market = (market and market > 0) and market or nil,
        total = n36(total) or 0, num = n36(num) or 0, tiers = DB.DecodeTiers(tiers) }
end

function DB:Prune()
    if not MR.db then return end
    DB.Touch()
    local today = MR.Today()
    local cutoff = today - (MR.db.settings.historyDays or 90)
    for _, market in pairs(MR.db.markets) do
        for id, it in pairs(market.items or {}) do
            if it.d then
                -- Old per-day table; packed later by MigrateAll.
                for day in pairs(it.d) do
                    if type(day) ~= "number" or day < cutoff then it.d[day] = nil end
                end
                if not next(it.d) then it.d = nil end
            end
            roll(it, today)
            local h = trimOld(it.h, cutoff)
            if h ~= it.h then it.h = h; pastCache[it] = nil end
            if it.l then
                local lts = listingTime(it.l)
                if not lts or lts < time() - DB.LISTING_KEEP then it.l = nil end
            end
            if it.vs then
                for label, v in pairs(it.vs) do
                    if type(v) ~= "table" or time() - (v.ts or 0) > DB.VERSION_KEEP then it.vs[label] = nil end
                end
                if not next(it.vs) then it.vs = nil end
            end
            if not it.cur and not it.t and not it.h and not it.d and not it.l then market.items[id] = nil end
        end
    end
end

function DB:MigrateAll(done)
    local queue = {}
    for _, market in pairs(MR.db.markets) do
        for _, it in pairs(market.items or {}) do
            if it.d then queue[#queue + 1] = it end
        end
    end
    if #queue == 0 then if done then done() end return end
    local i = 0
    local function step()
        local stop = math.min(#queue, i + 400)
        while i < stop do
            i = i + 1
            if queue[i].d then migrate(queue[i]) end
        end
        if i < #queue then C_Timer.After(0, step) else
            DB.Touch()
            collectgarbage("collect")
            if done then done() end
        end
    end
    step()
end
-- Spread over frames so the first tooltip of the day doesn't stall.
function DB:WarmTotals()
    local items = MR.market and MR.market.items
    if not items then return end
    local list = {}
    for _, it in pairs(items) do list[#list + 1] = it end
    local i, today = 0, MR.Today()
    local function step()
        if MR.Today() ~= today then return end
        local stop = math.min(#list, i + 300)
        while i < stop do
            i = i + 1
            pastTotals(list[i], today)
        end
        if i < #list then C_Timer.After(0, step) end
    end
    step()
end

MR:RegisterCallback("MARKET_READY", function()
    C_Timer.After(5, function() DB:MigrateAll(function() DB:WarmTotals() end) end)
end)

function DB:Name(itemID)
    local it = self:Item(itemID)
    if it and it.n and it.v then return it.n end
    local info = MR.ItemInfo(itemID)
    if info then
        if it then
            if it.n ~= info.name or it.q ~= info.quality or it.tx ~= info.texture then DB.Touch() end
            it.n, it.q, it.tx, it.v = info.name, info.quality, info.texture, info.vendor or 0
        end
        return info.name
    end
    MR.RequestItem(itemID)
    return it and it.n or nil
end

function DB:Class(itemID)
    local it = self:Item(itemID)
    if it and it.c then return it.c, it.sc end
    local info = MR.ItemInfo(itemID)
    if info and info.classID then
        if it then it.c, it.sc = info.classID, info.subclassID end
        return info.classID, info.subclassID
    end
    return nil
end

-- 0 = can't be vendored.
function DB:Vendor(itemID)
    local info = MR.ItemInfo(itemID)
    if info then
        local it = self:Item(itemID)
        if it then it.v = info.vendor or 0 end
        return info.vendor or 0
    end
    local it = self:Item(itemID)
    return it and it.v or nil
end

-- Undercut the cheapest listing if it's near market, else post at market.
-- Never below vendor price after the cut.
function DB:PostPrice(itemID, st)
    st = st or self:Stats(itemID)
    if not st or not st.market then return nil end
    local cut = MR.db.settings.ahCut or 0.05
    local price = st.market
    if st.min and not st.gone and st.min >= st.market * 0.9 then
        price = st.min - 1
    end
    local vendor = self:Vendor(itemID) or 0
    local floorPrice = vendor > 0 and math.ceil(vendor / (1 - cut)) + 1 or 1
    return math.max(price, floorPrice)
end

-- verdict: "ah" | "vendor" | "bound" | "none"
function DB:Advice(itemID, bound, st)
    st = st or self:Stats(itemID)
    local vendor = self:Vendor(itemID) or 0
    local market = st and (st.market or st.avg30)
    local cut = MR.db.settings.ahCut or 0.05
    local a = { market = market, vendor = vendor }
    if bound then
        a.verdict = vendor > 0 and "bound" or "none"
        return a
    end
    if not market then
        a.verdict = vendor > 0 and "vendor" or "none"
        a.noData = true
        return a
    end
    a.net = floor(market * (1 - cut))
    a.gain = a.net - vendor
    a.ratio = vendor > 0 and market / vendor or nil
    if vendor == 0 or a.net >= vendor * 1.15 then
        a.verdict = "ah"
    else
        a.verdict = "vendor"
    end
    return a
end

function DB:History(itemID, days)
    local it = self:Item(itemID)
    local out = {}
    if not it then return out end
    DB.EachDay(it, MR.Today() - (days - 1), function(day, m, lo, q)
        out[#out + 1] = { day = day, m = m, min = lo, qty = q }
    end)
    table.sort(out, function(a, b) return a.day < b.day end)
    return out
end

-- Cached until DB.Touch or day rollover. Read-only.
local statsCache = setmetatable({}, { __mode = "k" })
local dataVersion = 0
function DB.Touch() dataVersion = dataVersion + 1 end

function DB:Stats(itemID)
    local it = self:Item(itemID)
    if not it then return nil end
    local today = MR.Today()
    local c = statsCache[it]
    if c and c.v == dataVersion and c.day == today then return c.s end

    local s = { itemID = itemID }
    local cur = it.cur
    if cur then
        s.market, s.min, s.qty, s.num, s.ts, s.gone = cur.m, cur.min, cur.qty, cur.num, cur.ts, cur.gone
        s.dealQty, s.dealProfit, s.flipQty, s.flipProfit = cur.dq, cur.dp, cur.fq, cur.fp
    end

    local p = pastTotals(it, today)
    local sum3, n3, sum7, n7, sum30, n30 = p.sum3, p.n3, p.sum7, p.n7, p.sum30, p.n30
    local sumP, nP = p.sumP, p.nP
    local hi30, lo30 = p.hi30, p.lo30
    local d = todayRec(it, today)
    if d then
        local m = d[D_MARKET]
        if m then
            sum30, n30 = sum30 + m, n30 + 1
            sum7, n7 = sum7 + m, n7 + 1
            sum3, n3 = sum3 + m, n3 + 1
            if not hi30 or m > hi30 then hi30 = m end
            local lo = d[D_MIN] or m
            if not lo30 or lo < lo30 then lo30 = lo end
        end
    end
    s.avg3 = n3 > 0 and floor(sum3 / n3 + 0.5) or nil
    s.avg7, s.days7 = n7 > 0 and floor(sum7 / n7 + 0.5) or nil, n7
    s.avg30, s.days30 = n30 > 0 and floor(sum30 / n30 + 0.5) or nil, n30
    local prev7 = nP > 0 and floor(sumP / nP + 0.5) or nil
    if s.market and prev7 and prev7 > 0 then
        s.trend = (s.market - prev7) / prev7
    end
    s.high30, s.low30 = hi30, lo30
    s.name, s.quality, s.texture = it.n, it.q, it.tx

    -- Shared stats only fill gaps in ours.
    local ns = it.ns
    if ns and ns.ts and time() - ns.ts < DB.SHARED_STATS_AGE then
        if (s.days7 or 0) < 2 and ns.a7 then
            s.avg7, s.avgShared = ns.a7, true
        end
        if (s.days30 or 0) < 3 and ns.a30 then
            s.avg30, s.avgShared = ns.a30, true
        end
    end
    statsCache[it] = { v = dataVersion, day = today, s = s }
    return s
end

function DB:Value(itemID)
    local it = self:Item(itemID)
    if not it then return nil end
    if it.cur and it.cur.m then return it.cur.m end
    return (avgRecent(it, 30))
end

function DB:Search(query, classID, subclassID)
    local out = {}
    local items = MR.market and MR.market.items
    if not items then return out end
    query = (query or ""):lower()
    local wantID = tonumber(query)
    for id, it in pairs(items) do
        local inCategory = true
        if classID then
            local c, sc = self:Class(id)
            inCategory = c == classID and (subclassID == nil or sc == subclassID)
        end
        if not inCategory then
        elseif query == "" or wantID == id then
            out[#out + 1] = id
        else
            local name = it.n or self:Name(id)
            if name and name:lower():find(query, 1, true) then out[#out + 1] = id end
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Ideas: "rising", "deals", "flips"
---------------------------------------------------------------------------
DB.DEAL_MAX_AGE = 6 * 3600
DB.RISING_MIN_LISTINGS = 3

function DB:Insights(kind)
    local out = {}
    local items = MR.market and MR.market.items
    if not items then return out end
    local freshAfter = time() - DB.DEAL_MAX_AGE
    for id, it in pairs(items) do
        local cur = it.cur
        local e
        if kind == "deals" then
            if cur and cur.dq and cur.ts >= freshAfter then
                e = { profit = cur.dp, units = cur.dq }
            end
        elseif kind == "flips" then
            if cur and cur.fq and cur.ts >= freshAfter then
                e = { profit = cur.fp, units = cur.fq }
            end
        else
            local st = self:Stats(id)
            local market = st.market or st.avg7
            -- 3 of the last 7 days and several sellers, so one odd listing isn't a trend.
            if kind == "rising" then
                if market and st.trend and st.trend >= 0.15 and (st.days7 or 0) >= 3
                    and (st.num or 0) >= DB.RISING_MIN_LISTINGS then
                    e = { st = st, score = st.trend }
                end
            end
        end
        if e then
            e.itemID = id
            e.name, e.quality, e.texture = it.n, it.q, it.tx
            e.st = e.st or self:Stats(id)
            e.score = e.score or e.profit
            out[#out + 1] = e
        end
    end
    table.sort(out, function(a, b)
        if a.score ~= b.score then return (a.score or 0) > (b.score or 0) end
        return a.itemID < b.itemID
    end)
    while #out > 250 do table.remove(out) end
    return out
end

function DB:Count()
    local n = 0
    if MR.market then for _ in pairs(MR.market.items) do n = n + 1 end end
    return n
end

-- Pre-2.7.1 cleanup: drop the old previous scan and shared sales.
MR:RegisterCallback("MARKET_READY", function()
    local market = MR.market
    if not market or market.noSales271 then return end
    market.snap = nil
    if MR.db then MR.db.scanCheck = nil end -- old /amt scancheck
    for _, it in pairs(market.items or {}) do
        local ns = it.ns
        if ns and ns.spd then
            ns.spd = nil
            if not ns.a7 and not ns.a30 then it.ns = nil end
        end
    end
    market.noSales271 = true
    DB.Touch()
end)

-- Pre-2.7.0 cleanup: shared sales used an older estimate and the old scan
-- format can't be compared. Our own old sold figures stay but don't count.
MR:RegisterCallback("MARKET_READY", function()
    local market = MR.market
    if not market or market.sold270 then return end
    for _, it in pairs(market.items or {}) do
        local ns = it.ns
        if ns and ns.spd then
            ns.spd = nil
            if not ns.a7 and not ns.a30 then it.ns = nil end
        end
    end
    if market.snap and market.snap.v ~= 2 then market.snap = nil end
    market.sold270 = true
    DB.Touch()
end)

-- Older versions could save a bonus name as the item name. Re-fetch, a few at a time.
MR:RegisterCallback("MARKET_READY", function()
    local market = MR.market
    if not market or market.baseNames then return end
    for _, it in pairs(market.items) do it.v = nil end
    market.baseNames = true
    DB.Touch()
    C_Timer.After(10, function()
        if MR.Scanner and MR.Scanner.ResolveNames then MR.Scanner:ResolveNames() end
    end)
end)
