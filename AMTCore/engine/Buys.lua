-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Purchases shared by addon users, anonymously. Collected only for now (/amt buys).
-- Ours come from "You won an auction" mail and go out batched as "P".
-- "G" asks for missed ones, one player answers with "K".
-- Saved: market.buys[itemID] = "pid:qty:unit:minute;..." (base 36).
-- Pre-2.7.2 clients ignore all of it.
local _, MR = ...

local Buys = {}
MR.Buys = Buys

Buys.KEEP_DAYS = 60
Buys.SEND_DELAY_MIN, Buys.SEND_DELAY_MAX = 60, 600 -- seconds after the mail
Buys.OUTBOX_KEEP = 2 * 86400
Buys.PER_SENDER_DAY = 300
Buys.PRICE_RANGE = 20            -- reject unit prices off market value by more than 20x
Buys.MAX_QTY = 100000
Buys.ASK_ITEM_GAP = 600
Buys.LOGIN_ASK_DELAY = 90
Buys.CATCHUP_DAYS = 7
Buys.ANSWER_MSGS_ITEM, Buys.ANSWER_MSGS_ALL = 3, 6

local floor = math.floor
local function now() return time() end
local function nowMinute() return floor(now() / 60) end
local function b36(n) return MR.Share._b36(n) end
local function n36(s) return MR.Share._n36(s) end

local PID_CHARS = "0123456789abcdefghijklmnopqrstuvwxyz"
local function newPid()
    local t = {}
    for i = 1, 6 do
        local k = math.random(1, 36)
        t[i] = PID_CHARS:sub(k, k)
    end
    return table.concat(t)
end
Buys._newPid = newPid

---------------------------------------------------------------------------
-- Saved records
---------------------------------------------------------------------------
local function store()
    local m = MR.market
    if not m then return nil end
    if type(m.buys) ~= "table" then m.buys = {} end
    return m.buys
end

-- itemID -> { [pid] = true }
local seen = {}
local seenMarket

local function seenFor(id)
    if seenMarket ~= MR.market then seen, seenMarket = {}, MR.market end
    local s = seen[id]
    if s then return s end
    s = {}
    local str = (store() or {})[id]
    if type(str) == "string" then
        for pid in str:gmatch("(%w+):[^;]*") do s[pid] = true end
    end
    seen[id] = s
    return s
end

-- { pid, qty, unit, minute }, oldest first.
function Buys:Records(id)
    local out = {}
    local str = (store() or {})[id]
    if type(str) ~= "string" then return out end
    for pid, q, u, m in str:gmatch("(%w+):(%w+):(%w+):(%w+)") do
        local qty, unit, minute = n36(q), n36(u), n36(m)
        if qty and unit and minute then out[#out + 1] = { pid, qty, unit, minute } end
    end
    table.sort(out, function(a, b) return a[4] < b[4] end)
    return out
end

-- trusted: our own, skips the price check.
function Buys.Valid(id, pid, qty, unit, minute, trusted)
    if type(id) ~= "number" or id <= 0 or id ~= floor(id) then return false end
    if type(pid) ~= "string" or not pid:match("^%w%w%w%w%w?%w?%w?%w?$") then return false end
    if type(qty) ~= "number" or qty < 1 or qty > Buys.MAX_QTY then return false end
    if type(unit) ~= "number" or unit < 1 or unit > 1e11 then return false end
    local t = nowMinute()
    if type(minute) ~= "number" or minute > t + 10 or minute < t - Buys.KEEP_DAYS * 1440 then return false end
    if not trusted then
        local v = MR.Database:Value(id)
        if v and v > 0 and (unit > v * Buys.PRICE_RANGE or unit * Buys.PRICE_RANGE < v) then return false end
    end
    return true
end

-- True when new.
function Buys:Add(id, pid, qty, unit, minute, trusted)
    if not Buys.Valid(id, pid, qty, unit, minute, trusted) then return false end
    local s = store()
    if not s then return false end
    local have = seenFor(id)
    if have[pid] then return false end
    have[pid] = true
    local rec = pid .. ":" .. b36(qty) .. ":" .. b36(floor(unit + 0.5)) .. ":" .. b36(minute)
    s[id] = (type(s[id]) == "string" and s[id] ~= "") and (s[id] .. ";" .. rec) or rec
    Buys.added = (Buys.added or 0) + 1
    return true
end

function Buys:Prune()
    local s = store()
    if not s then return end
    local cutoff = nowMinute() - Buys.KEEP_DAYS * 1440
    for id, str in pairs(s) do
        if type(str) ~= "string" then
            s[id] = nil
        else
            local keep = {}
            for rec in str:gmatch("[^;]+") do
                local m = n36(rec:match("^%w+:%w+:%w+:(%w+)$") or "")
                if m and m >= cutoff then keep[#keep + 1] = rec end
            end
            s[id] = #keep > 0 and table.concat(keep, ";") or nil
        end
    end
    seen, seenMarket = {}, MR.market
end

function Buys:Totals()
    local n, units, items = 0, 0, 0
    for id in pairs(store() or {}) do
        local r = self:Records(id)
        if #r > 0 then items = items + 1 end
        for _, x in ipairs(r) do n, units = n + 1, units + x[2] end
    end
    return n, units, items
end

---------------------------------------------------------------------------
-- Our purchases
---------------------------------------------------------------------------
local function outbox()
    if not MR.db then return {} end
    if type(MR.db.buysOutbox) ~= "table" then MR.db.buysOutbox = {} end
    return MR.db.buysOutbox
end

function Buys.ShareOn()
    local s = MR.db and MR.db.settings
    return s and s.shareBuys ~= false and (s.share or "off") ~= "off"
end

-- paid: total, not each.
function Buys:AddOwn(id, qty, paid, t)
    if not id or not qty or qty <= 0 or not paid or paid <= 0 then return end
    local unit = floor(paid / qty + 0.5)
    local minute = floor((t or now()) / 60)
    local pid = newPid()
    if not self:Add(id, pid, qty, unit, minute, true) then return end
    MR.db.buysMine = (MR.db.buysMine or 0) + 1
    if not Buys.ShareOn() then return end
    local box = outbox()
    box[#box + 1] = { id = id, pid = pid, q = qty, u = unit, m = minute, at = now() }
    self:ScheduleSend()
end

function Buys:ScheduleSend(delay)
    if self.sendAt then return end
    delay = delay or math.random(Buys.SEND_DELAY_MIN, Buys.SEND_DELAY_MAX)
    self.sendAt = now() + delay
    C_Timer.After(delay, function()
        Buys.sendAt = nil
        pcall(Buys.Flush, Buys)
    end)
end

local function recText(id, q, u, m, pid)
    return b36(id) .. ":" .. b36(q) .. ":" .. b36(u) .. ":" .. b36(m) .. ":" .. pid
end

-- Records are "id:q:u:m:pid".
local function pack(list, prefix, maxMsgs)
    local msgs, cur, len = {}, {}, #prefix
    local limit = (MR.Share.MAX_LEN or 250) - 24 -- header
    local used = 0
    for _, r in ipairs(list) do
        if len + #r + 1 > limit and #cur > 0 then
            msgs[#msgs + 1] = prefix .. table.concat(cur, ";")
            if #msgs >= maxMsgs then return msgs, used end
            cur, len = {}, #prefix
        end
        cur[#cur + 1] = r
        len = len + #r + 1
        used = used + 1
    end
    if #cur > 0 then msgs[#msgs + 1] = prefix .. table.concat(cur, ";") end
    return msgs, used
end
Buys._pack = pack

-- At most 3 messages per flush.
function Buys:Flush()
    local box = outbox()
    local t = now()
    for i = #box, 1, -1 do
        if t - (box[i].at or 0) > Buys.OUTBOX_KEEP then table.remove(box, i) end
    end
    if #box == 0 then return 0 end
    if not Buys.ShareOn() then return 0 end
    local list = {}
    for _, r in ipairs(box) do list[#list + 1] = recText(r.id, r.q, r.u, r.m, r.pid) end
    local msgs = pack(list, "", 3)
    local n = 0
    for _, body in ipairs(msgs) do
        if not MR.Share:SendKind("P", body, "push") then break end
        for _ in body:gmatch("[^;]+") do n = n + 1 end
    end
    if n == 0 then
        self:ScheduleSend(300)
        return 0
    end
    for _ = 1, math.min(n, #box) do table.remove(box, 1) end
    if #box > 0 then self:ScheduleSend(30) end
    return n
end

---------------------------------------------------------------------------
-- Incoming
---------------------------------------------------------------------------
local fromSender = {}

local function takeList(sender, body)
    local day = floor(now() / 86400)
    local c = fromSender[sender]
    if not c or c.day ~= day then
        c = { day = day, n = 0 }
        fromSender[sender] = c
    end
    local added = 0
    for rec in body:gmatch("[^;]+") do
        if c.n >= Buys.PER_SENDER_DAY then break end
        local sid, sq, su, sm, pid = rec:match("^(%w+):(%w+):(%w+):(%w+):(%w+)$")
        if sid then
            c.n = c.n + 1
            if Buys:Add(n36(sid), pid, n36(sq), n36(su), n36(sm)) then added = added + 1 end
        end
    end
    if added > 0 then
        local m = MR.market
        if m then m.buysHeard = nowMinute() end
        Buys.heard = (Buys.heard or 0) + added
        MR:Fire("BUYS_UPDATED")
    end
    return added
end
Buys._takeList = takeList

local answered = {}  -- rid -> true

-- K body: rid/records
function Buys:OnMessage(kind, sender, rid, body, dist)
    if type(body) ~= "string" then return end
    if kind == "P" then
        takeList(sender, body)
    elseif kind == "K" then
        local req, list = body:match("^(%w+)/(.*)$")
        if not req then return end
        answered[req] = true
        MR.Share:DropAnswers(req) -- someone beat us to it
        takeList(sender, list)
    elseif kind == "G" then
        self:OnAsk(sender, rid, body, dist)
    end
end

-- G body: item:sinceMinute (base 36, item 0 = all).
function Buys:OnAsk(sender, rid, body, dist)
    local sid, ssince = body:match("^(%w+):(%w+)$")
    local id, since = n36(sid or ""), n36(ssince or "")
    if not id or not since then return end
    local list = {}
    local function addItem(item)
        for _, r in ipairs(self:Records(item)) do
            if r[4] >= since then list[#list + 1] = { r[4], recText(item, r[2], r[3], r[4], r[1]) } end
        end
    end
    if id == 0 then
        for item in pairs(store() or {}) do addItem(item) end
    else
        addItem(id)
    end
    if #list == 0 then return end
    table.sort(list, function(a, b) return a[1] > b[1] end)
    local recs = {}
    for i, x in ipairs(list) do recs[i] = x[2] end
    local maxMsgs = id == 0 and Buys.ANSWER_MSGS_ALL or Buys.ANSWER_MSGS_ITEM
    local target = MR.Share._answerTarget(dist)
    if dist == "CHANNEL" and not target then return end
    -- Random wait so only one player answers.
    C_Timer.After(MR.Share.AnswerWait(), function()
        if answered[rid] then return end
        answered[rid] = true
        local msgs = pack(recs, rid .. "/", maxMsgs)
        for _, m in ipairs(msgs) do
            if not MR.Share:SendKind("K", m, nil, dist, target, { answers = rid, first = id ~= 0 }) then break end
        end
    end)
end

function Buys:Ask(id, since)
    if (MR.db and MR.db.settings.share or "off") == "off" then return nil end
    local rid = MR.Share:SendKind("G", b36(id or 0) .. ":" .. b36(math.max(0, since or 0)), "ask")
    if rid then answered[rid] = true end -- don't answer our own ask
    return rid
end

local askedItem = {}
function Buys:Viewed(id)
    if not id then return end
    local t = now()
    if askedItem[id] and t - askedItem[id] < Buys.ASK_ITEM_GAP then return end
    askedItem[id] = t
    local r = self:Records(id)
    local since = #r > 0 and (r[#r][4] - 60) or (nowMinute() - Buys.KEEP_DAYS * 1440)
    return self:Ask(id, since)
end

function Buys:LoginAsk()
    local m = MR.market
    if not m then return end
    local floorMin = nowMinute() - Buys.CATCHUP_DAYS * 1440
    local since = math.max(floorMin, (m.buysHeard or floorMin) - 60)
    return self:Ask(0, since)
end

MR:RegisterCallback("MARKET_READY", function()
    pcall(Buys.Prune, Buys)
    if #outbox() > 0 then Buys:ScheduleSend(Buys.LOGIN_ASK_DELAY + 30) end
end)
MR:On("PLAYER_LOGIN", function()
    C_Timer.After(Buys.LOGIN_ASK_DELAY + math.random(0, 30), function()
        -- Spread out more after a crowded session.
        local extra = MR.Share and MR.Share.LoginSpread and MR.Share.LoginSpread() or 0
        if extra > 0 then
            C_Timer.After(extra, function() pcall(Buys.LoginAsk, Buys) end)
        else
            pcall(Buys.LoginAsk, Buys)
        end
    end)
end)

-- /amt buys
function Buys:Report()
    local n, units, items = self:Totals()
    MR:Print(string.format("Purchases collected from players using Advanced Market Tool: %s purchases (%s units) of %s items, last %d days.",
        MR.Commas(n), MR.Commas(units), MR.Commas(items), Buys.KEEP_DAYS))
    MR:Print(string.format("Yours recorded: %s%s. Sharing your purchases is %s (Settings).",
        MR.Commas(MR.db.buysMine or 0), #outbox() > 0 and (", " .. #outbox() .. " waiting to go out") or "",
        Buys.ShareOn() and "on" or "off"))
end
