-- A run: finds the items the rules are about, looks each one up on the auction
-- house (searches need no click), decides, and lists what to do. Engine:Go,
-- called by a click or key press, does the next action.
--
-- Only a few items are looked up ahead of the button, so prices are still
-- fresh when their turn comes; older ones are looked up again first.
local ADDON_NAME, ns = ...
local MR = ns.MR
local DB, Trade = MR.Database, MR.Trade
local Groups, Decide, Price = ns.Groups, ns.Decide, ns.Price
local AH = C_AuctionHouse

local Engine = { rows = {}, state = "idle", spent = 0 } -- idle, collect, run, done, preview
ns.Engine = Engine

Engine.BATCH = 5            -- lookups in a row, or actions ready, before it's your turn
Engine.LOOKUP_TIMEOUT = 18  -- AMT asks 3 times, 5 seconds each
Engine.FRESH = { post = 90, cancel = 90, buy = 45 } -- seconds a lookup is good for
Engine.MAX_FOUND = 100      -- most items a filter's buy rule looks up in one run
Engine.CANCEL_WAIT = 6
Engine.SAVED_FRESH = 600    -- a saved price this new can rule out a purchase by itself
Engine.FRAME_MS = 6
local TICK = 0.2
local KIND_ORDER = { cancel = 1, post = 2, buy = 3 }

local function changed() ns.Fire("RUN") end

---------------------------------------------------------------------------
-- What we have
---------------------------------------------------------------------------
-- itemID -> { n, suffix, saved }: what could be sold from the bags.
local function readBags()
    local out = {}
    local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
    for bag = 0, last do
        for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID and not info.isBound then
                local e = out[info.itemID]
                if not e then
                    e = { n = 0, saved = MR.Bags:IsSaved(info.itemID) }
                    out[info.itemID] = e
                end
                e.n = e.n + (info.stackCount or 1)
                if MR.LinkSuffix(info.hyperlink) ~= 0 then e.suffix = true end
            end
        end
    end
    return out
end

-- itemID -> { auctions } still running. Live at the auction house, else as last seen.
local function readOwned(live)
    local out, bids = {}, {}
    if live then
        for i = 1, (AH.GetNumOwnedAuctions() or 0) do
            local ok, a = pcall(AH.GetOwnedAuctionInfo, i)
            if ok and a and a.bidder and a.auctionID then bids[a.auctionID] = true end
        end
    end
    for _, a in ipairs(live and Trade.owned or MR.Sales:Active()) do
        local left = a.timeLeft or (a.ends and a.ends - time())
        if not a.sold and a.auctionID and a.itemID and (not left or left > 0) then
            out[a.itemID] = out[a.itemID] or {}
            table.insert(out[a.itemID], { auctionID = a.auctionID, unit = a.unit, qty = a.qty or 1, left = left,
                hasBid = bids[a.auctionID], suffix = MR.LinkSuffix(a.link) ~= 0 })
        end
    end
    return out
end

-- Bags, bank and bought ones still in the mail.
local function haveAll(id) return MR.Ledger.HaveCount(id) + MR.Ledger:InMail(id) end

-- What cancelling an auction loses: AMT notes each deposit when posting, by the
-- item's name. Else what the game asks for one like it now (only for what
-- stacks: the rest would have to be in the bags). nil = not known.
local function depositOf(id, qty, duration)
    local store = MR.Ledger.Store()
    local name = MR.Ledger.NameOf(id)
    local sum, n = 0, 0
    for _, e in ipairs(store and name and store.deps[name] or {}) do
        local left, each = e.left or e.q or 1, e.d / math.max(1, e.q or 1)
        if left == qty then return math.floor(each * qty + 0.5) end
        sum, n = sum + each * left, n + left
    end
    if n > 0 then return math.floor(sum / n * qty + 0.5) end
    local info = MR.ItemInfo(id)
    if info and (info.maxStack or 1) > 1 and Trade:Available() and AH.CalculateCommodityDeposit then
        local ok, v = pcall(AH.CalculateCommodityDeposit, id, duration, qty)
        if ok and type(v) == "number" and not MR.IsSecret(v) then return v end
    end
end

-- The most the next purchase may cost.
function Engine:Purse()
    local purse = GetMoney() or 0
    local reserve = ns.Get("reserve")
    if ns.Trim(reserve) ~= "" then
        -- A limit that can't be read stops purchases rather than being ignored.
        local v = Price.Value(reserve, 0)
        if not v then return 0 end
        purse = purse - v
    end
    local budget = ns.Get("budget")
    if ns.Trim(budget) ~= "" then
        purse = math.min(purse, (Price.Value(budget, 0) or 0) - self.spent)
    end
    return math.max(0, math.floor(purse))
end

---------------------------------------------------------------------------
-- Rows: one line in the list. status: wait, check, ready, busy, confirm,
-- done, skip, fail, plan (preview)
---------------------------------------------------------------------------
-- group: kept from the start, as a filter may let go of the item when its price changes.
local function addRow(self, kind, id, status, reason, group)
    local row = { kind = kind, id = id, status = status, reason = reason, n = #self.rows + 1, group = group or Groups:Of(id) }
    self.rows[#self.rows + 1] = row
    return row
end

function Engine:Counts()
    local c = { ready = 0, done = 0, skip = 0, fail = 0, wait = 0, plan = 0, post = 0, cancel = 0, buy = 0 }
    for _, r in ipairs(self.rows) do
        local s = r.status
        if s == "check" then s = "wait" elseif s == "busy" or s == "confirm" then s = "ready" end
        c[s] = c[s] + 1
        if s == "ready" or s == "plan" then c[r.kind] = c[r.kind] + 1 end
    end
    return c
end

---------------------------------------------------------------------------
-- Finding the items. done(work) gets { { id, post, cancel = {auctions}, buy }, ... }
---------------------------------------------------------------------------
local function ruleFor(id, kind)
    local group = Groups:Of(id)
    if not group then return nil end
    return (Groups:Rule(group, kind)), group
end

-- Items a buy rule is about: those put in groups by hand, and everything
-- saved that a filter takes and that was last seen under its maximum.
function Engine:FindBuys(token, done)
    local out = {}
    for _, node in ipairs(Groups:Tree()) do
        if Groups:Rule(node.id, "buy") then
            for _, id in ipairs(Groups:Items(node.id)) do out[#out + 1] = id end
        end
    end
    local wanted = false
    for _, node in ipairs(Groups:Tree()) do
        if Groups:Rule(node.id, "buy") and ns.Trim(Groups:Get(node.id).filter) ~= "" then wanted = true end
    end
    if not wanted then return done(out) end
    local ids, found, i = {}, {}, 0
    for id, it in pairs(MR.market and MR.market.items or {}) do
        local cur = type(it) == "table" and it.cur
        if type(id) == "number" and cur and not cur.gone and cur.min and cur.min > 0 then ids[#ids + 1] = id end
    end
    local clock = debugprofilestop or function() return GetTime() * 1000 end
    local function step()
        if self.token ~= token then return end
        local start = clock()
        while i < #ids do
            i = i + 1
            local id = ids[i]
            local group, how = Groups:Of(id)
            local rule = how == "filter" and Groups:Rule(group, "buy")
            if rule then
                local st, most = DB:Stats(id), Price.Value(rule.max, id)
                if most and st and st.min and st.min <= most then found[#found + 1] = { id = id, part = st.min / most } end
            end
            if clock() - start > Engine.FRAME_MS then break end
        end
        if i < #ids then return C_Timer.After(0, step) end
        table.sort(found, function(a, b)
            if a.part ~= b.part then return a.part < b.part end
            return a.id < b.id
        end)
        for n = 1, math.min(#found, Engine.MAX_FOUND) do out[#out + 1] = found[n].id end
        done(out)
    end
    step()
end

function Engine:Collect(live, what, token, done)
    local work, byID = {}, {}
    local function item(id)
        local w = byID[id]
        if not w then
            w = { id = id, rows = {}, group = Groups:Of(id) }
            byID[id] = w
            work[#work + 1] = w
        end
        return w
    end
    local bags, owned = readBags(), readOwned(live)
    self.owned = owned
    if what.cancel then
        for id, list in pairs(owned) do
            local rule = ruleFor(id, "cancel")
            if rule then
                if list[1].suffix then
                    addRow(self, "cancel", id, "skip", "random bonus (\"of the ...\"): its versions have their own prices, look at it by hand")
                else
                    item(id).cancel = list
                end
            end
        end
    end
    if what.post then
        for id, b in pairs(bags) do
            local rule = ruleFor(id, "post")
            if rule then
                if b.suffix then
                    addRow(self, "post", id, "skip", "random bonus (\"of the ...\"): its versions have their own prices, sell it by hand")
                elseif b.saved then
                    addRow(self, "post", id, "skip", "marked Save in AMT's My Bags")
                elseif b.n <= (rule.keep or 0) then
                    addRow(self, "post", id, "skip", "keeps " .. rule.keep .. " in your bags")
                else
                    item(id).post = b.n
                end
            end
        end
    end
    local function finish()
        table.sort(work, function(a, b)
            local x, y = Groups:Rank(a.group), Groups:Rank(b.group)
            if x ~= y then return x < y end
            x = a.cancel and 1 or a.post and 2 or 3
            y = b.cancel and 1 or b.post and 2 or 3
            if x ~= y then return x < y end
            if x == 3 then return a.order < b.order end
            local m, n = DB:Name(a.id) or "~", DB:Name(b.id) or "~"
            if m ~= n then return m < n end
            return a.id < b.id
        end)
        done(work)
    end
    if not what.buy then return finish() end
    self:FindBuys(token, function(ids)
        for order, id in ipairs(ids) do
            local rule = ruleFor(id, "buy")
            local have = haveAll(id)
            local st = DB:Stats(id)
            local most = rule and Price.Value(rule.max, id)
            if not rule then
                -- its group changed meanwhile
            elseif (rule.stock or 0) > 0 and have >= rule.stock then
                addRow(self, "buy", id, "skip", "you have " .. have .. " (wanted " .. rule.stock .. ")")
            elseif live and most and st and st.min and not st.gone and st.ts and time() - st.ts < Engine.SAVED_FRESH and st.min > most then
                addRow(self, "buy", id, "skip", "cheapest (" .. MR.Money(st.min) .. ", " .. MR.Ago(st.ts) .. ") is over your maximum (" .. MR.Money(most) .. ")")
            else
                local w = item(id)
                w.buy, w.order = true, order
            end
        end
        finish()
    end)
end

---------------------------------------------------------------------------
-- Deciding about one item. m: { listings, commodity, at }
---------------------------------------------------------------------------
local function put(self, w, key, kind, status, reason)
    local row = w.rows[key]
    if not row then
        row = addRow(self, kind, w.id, status, reason, w.group)
        row.w = w
        w.rows[key] = row
    end
    if row.left then status, reason = "skip", "left out by you" end
    row.status, row.reason = status, reason
    return row
end

local function partial(l) return Trade.BuysSingleItems(l) end

local function decideBuy(self, w, ready)
    local rule = ruleFor(w.id, "buy")
    if not rule then return put(self, w, "buy", "buy", "skip", "no buy rule any more") end
    local d, why = Decide.Buy(rule, w.id, w.m, haveAll(w.id), self:Purse(), partial, Trade.BidFor)
    local old = w.rows.buy
    if old and old.status == "fail" then return old end
    if not d and old and (old.bought or 0) > 0 then
        old.status, old.reason, old.buy = "done", "bought " .. old.bought, nil
        return old
    end
    local row = put(self, w, "buy", "buy", d and ready or "skip", d and d.reason or why)
    row.buy = d
    if d then row.qty, row.price, row.total = d.qty, d.total / d.qty, d.total end
    return row
end

local function others(m)
    for _, l in ipairs(m.listings) do
        -- One commodity row can hold ours and someone else's.
        if not l.own or ((l.ownQty or 0) > 0 and l.ownQty < l.qty) then return l.unit end
    end
end

local function decide(self, w, ready)
    local id, m = w.id, w.m
    local mine, listed = nil, 0
    m.other = others(m)
    local post = ruleFor(id, "post")
    local going = {}
    if w.cancel then
        local rule = ruleFor(id, "cancel")
        m.ours = 0
        for _, a in ipairs(w.cancel) do
            m.ours = m.ours + a.qty
            a.deposit = depositOf(id, a.qty, post and post.duration or 2)
        end
        -- Ours that nobody undercuts and that stay up.
        m.kept = nil
        local kept
        for _, a in ipairs(w.cancel) do
            local was = w.rows["c" .. a.auctionID]
            if a.unit and m.other and a.unit <= m.other and not (was and was.status == "done")
                and not (rule and Decide.Cancel(rule, post, id, m, a)) and (not kept or a.unit < kept) then
                kept = a.unit
            end
        end
        m.kept = kept
        for _, a in ipairs(w.cancel) do
            local key = "c" .. a.auctionID
            local was = w.rows[key]
            if was and (was.status == "done" or was.status == "fail") then
                going[a.auctionID] = true
            else
                local yes, no
                if rule then yes, no = Decide.Cancel(rule, post, id, m, a) else no = "no cancel rule any more" end
                local row = put(self, w, key, "cancel", yes and ready or "skip", yes or no)
                row.auctionID, row.qty, row.price, row.deposit = a.auctionID, a.qty, a.unit, a.deposit
                if yes and not row.left then going[a.auctionID] = true end
            end
        end
    end
    for _, a in ipairs(self.owned[id] or {}) do
        if a.unit and not going[a.auctionID] then
            listed = listed + a.qty
            if not mine or a.unit < mine then mine = a.unit end
        end
    end
    m.mine = mine
    local was = w.rows.post
    if w.post and not (was and (was.status == "done" or was.status == "fail")) then
        local d, why
        local rule = post
        if rule then
            local n, max = w.post, nil
            if ready == "ready" then
                -- The game says what it takes: whether it can be auctioned, and
                -- how many of something that doesn't stack go in one auction.
                local loc, have = Trade:FindItem(id)
                n = have
                if loc and AH.IsSellItemValid then
                    local ok, valid = pcall(AH.IsSellItemValid, loc, false)
                    if ok and valid == false then n, why = 0, "can't be auctioned" end
                end
                local info = MR.ItemInfo(id)
                if loc and info and info.maxStack == 1 and AH.GetAvailablePostCount then
                    local ok, v = pcall(AH.GetAvailablePostCount, loc)
                    if ok and type(v) == "number" and v > 0 then max = v end
                end
            end
            if max and ((rule.per or 0) == 0 or rule.per > max) then
                rule = CopyTable(rule)
                rule.per = max
            end
            if not why then d, why = Decide.Post(rule, id, m, n, listed + (was and was.posted or 0)) end
        else
            why = "no post rule any more"
        end
        if not d and was and (was.posted or 0) > 0 then
            was.status, was.reason, was.post = "done", "posted " .. was.posted, nil
        else
            local row = put(self, w, "post", "post", d and ready or "skip", d and d.reason or why)
            row.post = d
            if d then row.qty, row.price, row.count = d.total, d.price, d.count end
        end
    end
    if w.buy then decideBuy(self, w, ready) end
end

---------------------------------------------------------------------------
-- Preview: the same decisions from saved prices
---------------------------------------------------------------------------
local function savedMarket(self, id)
    local st = DB:Stats(id)
    if not st or not st.ts then return nil end
    local m = { listings = {}, commodity = true }
    if st.gone then return m end
    local ours = {}
    for _, a in ipairs(self.owned[id] or {}) do if a.unit then ours[math.floor(a.unit + 0.5)] = true end end
    local L = DB:Listings(id)
    if L and #L.tiers > 0 and (L.ts >= st.ts or L.tiers[1][1] == st.min) then
        for _, t in ipairs(L.tiers) do m.listings[#m.listings + 1] = { unit = t[1], qty = t[2], own = ours[t[1]] or false } end
    elseif st.min then
        m.listings[1] = { unit = st.min, qty = math.max(1, st.qty or 1), own = ours[st.min] or false }
    end
    return m
end

-- quiet(counts): called instead of showing the list (the line in chat).
function Engine:Preview(quiet)
    if self.state == "run" or self.state == "collect" then return end
    local target = quiet and setmetatable({ rows = {}, spent = self.spent }, { __index = self }) or self
    local token = {}
    target.token, target.rows = token, {}
    target.state = "collect"
    if not quiet then changed() end
    target:Collect(false, { post = ns.Get("doPost"), cancel = ns.Get("doCancel"), buy = ns.Get("doBuy") }, token, function(work)
        for _, w in ipairs(work) do
            w.m = savedMarket(target, w.id)
            if w.m then
                decide(target, w, "plan")
            else
                addRow(target, w.cancel and "cancel" or w.post and "post" or "buy", w.id, "skip", "no prices saved yet")
            end
        end
        target.state = "preview"
        if quiet then quiet(target:Counts()) else changed() end
    end)
end

---------------------------------------------------------------------------
-- A run
---------------------------------------------------------------------------
function Engine:Active() return self.state == "run" or self.state == "collect" end

function Engine:Start()
    if not Trade:Available() then return self:Preview() end
    if self.current then return end
    self:Stop()
    local what = { post = ns.Get("doPost"), cancel = ns.Get("doCancel"), buy = ns.Get("doBuy") }
    local token = {}
    self.token, self.rows, self.queue, self.state = token, {}, {}, "collect"
    Trade:NoteActivity() -- a full scan waits until we're done
    changed()
    local begun = false
    local function begin()
        if begun or self.token ~= token then return end
        begun, self.onOwned = true, nil
        self:Collect(true, what, token, function(work)
            for _, w in ipairs(work) do
                -- A first line for each, so the list shows what is coming.
                if w.cancel then for _, a in ipairs(w.cancel) do
                    local row = put(self, w, "c" .. a.auctionID, "cancel", "wait")
                    row.auctionID, row.qty, row.price = a.auctionID, a.qty, a.unit
                end end
                if w.post then put(self, w, "post", "post", "wait").qty = w.post end
                if w.buy then put(self, w, "buy", "buy", "wait") end
                self.queue[#self.queue + 1] = w
            end
            self.state = "run"
            if self.ticker then self.ticker:Cancel() end
            self.ticker = C_Timer.NewTicker(TICK, function() self:Tick() end)
            changed()
        end)
    end
    -- Your auctions first. An answer that doesn't come: go by the last one.
    self.onOwned = begin
    Trade:QueryOwned()
    C_Timer.After(4, begin)
end

local settle -- below

function Engine:Stop()
    if self.ticker then self.ticker:Cancel() self.ticker = nil end
    self.token, self.looking, self.onOwned, self.queue, self.filling = nil, nil, nil, {}, nil
    local cur = self.current
    if cur and cur.row.status == "confirm" then
        if cur.row.kind == "post" then Trade:CancelPost() else Trade:CancelPurchase() end
        self.current = nil
    elseif cur then
        -- Already sent: its answer still counts, for a while.
        C_Timer.After(10, function()
            if self.current == cur then settle(self, "fail", "no answer - see My Auctions and your mailbox") end
        end)
    end
    if self:Active() then
        for _, r in ipairs(self.rows) do
            if not (self.current and self.current.row == r) and r.status ~= "done" and r.status ~= "skip" and r.status ~= "fail" then
                r.status, r.reason = "skip", "stopped"
            end
        end
        self.state = "done"
    end
    changed()
end

local function setRows(w, from, status, reason)
    for _, r in pairs(w.rows) do
        if from[r.status] then r.status, r.reason = status, reason or r.reason end
    end
end
local OPEN = { wait = true, check = true, ready = true }

local function lookUp(self, w)
    local id, look = w.id, { w = w, at = GetTime() }
    self.looking = look
    setRows(w, OPEN, "check")
    local before = DB:Stats(id)
    local listedBefore = self.owned[id] ~= nil
        or (before and not before.gone and (before.qty or 0) > 0 and before.ts and time() - before.ts < 3600)
    Trade.activeAt = GetTime()
    Trade:Search(id, function(result)
        if self.looking ~= look then return end
        self.looking = nil
        local bad = not result or result.timedOut
        -- "None listed" for something that was just there: ask again before
        -- posting it as the only one.
        if not bad and #result.listings == 0 and listedBefore and not w.askedAgain then
            w.askedAgain = true
            table.insert(self.queue, 1, w)
            return setRows(w, OPEN, "wait")
        end
        if bad then
            w.failed = (w.failed or 0) + 1
            if w.failed < 2 then
                self.queue[#self.queue + 1] = w
                setRows(w, OPEN, "wait")
            else
                setRows(w, OPEN, "fail", "the auction house gave no answer")
            end
            return changed()
        end
        w.m = { listings = result.listings, commodity = result.commodity, at = GetTime() }
        decide(self, w, "ready")
        changed()
    end)
    look.job = Trade.search
    changed()
end

-- Look an item up again before anything else.
local function recheck(self, w)
    for i = #self.queue, 1, -1 do if self.queue[i] == w then table.remove(self.queue, i) end end
    table.insert(self.queue, 1, w)
    w.again = true -- doesn't wait for the next batch
    setRows(w, OPEN, "wait")
    changed()
end

-- Group by group, in their order; cancel, post, buy within one. The list shows
-- its lines the same way.
function Engine.Before(a, b)
    local x, y = Groups:Rank(a.group), Groups:Rank(b.group)
    if x ~= y then return x < y end
    if a.kind ~= b.kind then return KIND_ORDER[a.kind] < KIND_ORDER[b.kind] end
    return a.n < b.n
end

local function nextReady(self)
    local best
    for _, r in ipairs(self.rows) do
        if r.status == "ready" and (not best or Engine.Before(r, best)) then best = r end
    end
    return best
end

local function stale(row) return GetTime() - row.w.m.at > Engine.FRESH[row.kind] end

-- Someone else's click in AMT, or a scan, has the auction house.
local function otherBusy()
    return Trade.posting or Trade.buying or Trade.browsing or Trade:IsSearching() or MR.Scanner.state == "bags"
end

function Engine:Tick()
    if self.state ~= "run" then return end
    if not Trade:Available() then return self:Stop() end
    Trade.activeAt = GetTime()
    if self.current then return self:Watch() end
    if self.looking then
        -- Another search took its place (you looked something up): AMT never
        -- answers the first one.
        if Trade.search ~= self.looking.job or GetTime() - self.looking.at > Engine.LOOKUP_TIMEOUT then
            local w = self.looking.w
            self.looking = nil
            recheck(self, w)
        end
        return
    end
    local ready = nextReady(self)
    if otherBusy() then return end
    if ready and stale(ready) then return recheck(self, ready.w) end
    -- In batches: a press can do nothing while a lookup is under way, so one
    -- after every action would swallow every few presses. The button waits for a
    -- batch, then nothing gets in its way. A purchase can't wait: others want it.
    if not ready then
        if not self.filling then self.filling, self.looked = true, 0 end
    elseif #self.queue == 0 or ready.kind == "buy" or self.looked >= Engine.BATCH or self:Counts().ready >= Engine.BATCH then
        self.filling = false
    end
    local w = self.queue[1]
    if w and (self.filling or w.again) then
        w.again, self.looked = nil, (self.looked or 0) + 1
        return lookUp(self, table.remove(self.queue, 1))
    end
    if #self.queue == 0 and not ready then
        self.ticker:Cancel()
        self.ticker, self.state = nil, "done"
        changed()
    end
end

---------------------------------------------------------------------------
-- Doing: one protected call per press
---------------------------------------------------------------------------
local function begin(self, row)
    self.current = { row = row, at = GetTime() }
    row.status = "busy"
end

function settle(self, status, reason)
    local row = self.current.row
    self.current = nil
    row.status, row.reason = status, reason or row.reason
    changed()
    return row
end

-- Didn't work: look the item up again, twice at most.
local function failed(self, reason)
    local cur = self.current
    local row = settle(self, "ready")
    local w = row.w
    if row.kind == "buy" then self.late = { row = row, qty = cur.qty, total = cur.total, at = GetTime() } end
    w.tries = (w.tries or 0) + 1
    if w.tries > 2 then
        row.status, row.reason = "fail", reason
        return changed()
    end
    recheck(self, w)
end

local ACT = {}

function ACT.cancel(self, row)
    Trade.cancelling = nil
    Trade:CancelAuction(row.auctionID)
    if Trade.cancelling then
        begin(self, row)
    else
        row.status, row.reason = "fail", "the auction house won't cancel it (sold or ended?)"
    end
end

function ACT.post(self, row)
    local d = row.post
    local qty = d.count == 1 and d.last or d.qty
    local _, have = Trade:FindItem(row.id)
    if have < qty then
        row.w.post = have
        return recheck(self, row.w)
    end
    Trade:Post(row.id, qty, d.price, d.duration)
    if Trade.posting then
        begin(self, row)
        self.current.qty = qty
        if Trade.posting.state == "confirm" then row.status = "confirm" end
    end
end

function ACT.buy(self, row)
    -- Money and stock may have changed since it was decided.
    row = decideBuy(self, row.w, "ready")
    local d = row.buy
    if row.status ~= "ready" or not d then return end
    if row.w.m.commodity then
        Trade:StartCommodity(row.id, d.qty, d.total)
    else
        Trade:BuyAuction(row.id, d.listing, d.qty)
    end
    if Trade.buying then
        begin(self, row)
        local b = Trade.buying
        self.current.trade, self.current.qty, self.current.total = b, d.qty, d.total
        -- What it did bid: AMT buys one if it only now learns the item can't stack.
        if not row.w.m.commodity then self.current.qty, self.current.total = b.got or d.qty, b.total or d.total end
    end
end

-- The quote is the real price; the list was only what we expected. More than the
-- list came to means cheap ones sold meanwhile. The quote is a total, so dearer
-- ones over the maximum could hide in it: never pay it, look again instead.
-- Returns whether it was turned down.
local function refuseQuote(self)
    local cur, b = self.current, Trade.buying
    local row = cur.row
    if b.total and b.total <= cur.total and b.total <= self:Purse() then return false end
    Trade:CancelPurchase()
    ns.Print(string.format("%s: %s now cost %s instead of %s - not bought, checking again.", ns.ItemName(row.id),
        MR.Commas(cur.qty), MR.Money(b.total or 0), MR.Money(cur.total)))
    failed(self, "the price went up")
    return true
end

-- The second press for posts and purchases the game wants confirmed.
local function confirm(self)
    local cur = self.current
    local row = cur.row
    if row.kind == "post" then
        Trade:ConfirmPost()
        if Trade.posting and Trade.posting.state == "wait" then row.status = "busy" end
        return
    end
    local b = Trade.buying
    if not b or b ~= cur.trade or b.state ~= "confirm" then return end
    if refuseQuote(self) then return end
    cur.total = b.total
    row.status = "busy"
    Trade:ConfirmCommodity()
end

-- From a click or key press only.
function Engine:Go()
    if not Trade:Available() then
        ns.Print("Open the auction house first.")
        return
    end
    if self.state == "collect" then return end
    if self.state ~= "run" then return self:Start() end
    if self.current then
        if self.current.row.status == "confirm" and Trade:Ready() then confirm(self) changed() end
        return
    end
    local row = nextReady(self)
    if not row then return end
    if self.looking or self.filling or Trade.posting or Trade.buying or not Trade:Ready() then return changed() end
    if stale(row) then return recheck(self, row.w) end
    ACT[row.kind](self, row)
    changed()
end

-- Right-click in the list: not this one, for this run.
function Engine:CanLeaveOut(row)
    local s = row.status
    return self.state == "run" and row.w ~= nil and (s == "wait" or s == "check" or s == "ready")
end
function Engine:LeaveOut(row)
    if not self:CanLeaveOut(row) then return end
    row.left, row.status, row.reason = true, "skip", "left out by you"
    changed()
end

-- Label for the button, and whether a press does something.
local VERB = { post = "Post", cancel = "Cancel", buy = "Buy" }
function Engine:GoText()
    if not Trade:Available() then return "Open the auction house", false end
    if self.state == "collect" then return "Checking...", false end
    if self.state ~= "run" then return "Start", true end
    local cur = self.current
    local row = cur and cur.row or nextReady(self)
    if not cur and MR.Scanner.state == "waiting" then return "Waiting for an auction house scan...", false end
    if not row then return "Checking prices...", false end
    if cur and row.status == "busy" then return "One moment...", false end
    -- Say so when a press would do nothing.
    if not cur then
        if self.looking or self.filling then return "Checking prices... (" .. self:Counts().ready .. " ready)", false end
        if Trade.posting or Trade.buying or not Trade:Ready() then return "One moment...", false end
    end
    local qty, price = row.qty, row.price
    if row.kind == "post" then
        qty = row.post.count == 1 and row.post.last or row.post.qty
    elseif cur and row.kind == "buy" and Trade.buying then
        qty, price = Trade.buying.qty, (Trade.buying.total or 0) / math.max(1, Trade.buying.qty or 1)
    end
    return string.format("%s%s %s x%s at %s", cur and "Confirm: " or "", VERB[row.kind], ns.ItemName(row.id),
        MR.Commas(qty or 1), MR.Money(price, true)), true
end

---------------------------------------------------------------------------
-- What became of it
---------------------------------------------------------------------------
-- Every tick while an action is under way.
function Engine:Watch()
    local cur = self.current
    local row, t = cur.row, GetTime()
    if row.kind == "cancel" then
        if t - cur.at > Engine.CANCEL_WAIT then
            Trade:QueryOwned()
            settle(self, "fail", "no answer - see My Auctions")
        end
        return
    end
    local p
    if row.kind == "post" then p = Trade.posting else p = Trade.buying end
    if p and (row.kind == "post" or p == cur.trade) then
        cur.goneAt = nil
        -- At once, so there is no press to confirm a price that is too high.
        if row.kind == "buy" and p.state == "confirm" and refuseQuote(self) then return end
        local want = p.state == "confirm" and "confirm" or "busy"
        if row.status ~= want then
            row.status = want
            changed()
        end
        return
    end
    -- AMT let go of it. When it worked TRADE_DONE comes at once.
    cur.goneAt = cur.goneAt or t
    if t - cur.goneAt >= 1 then
        failed(self, row.kind == "post" and "the auction house didn't take it" or "it was gone or changed")
    end
end

local function finishPost(self, row, qty)
    local d = row.post
    row.posted = (row.posted or 0) + qty
    ns.Log("post", row.id, qty, d.price, row.group)
    d.count = d.count - 1
    if d.count > 0 then
        row.count, row.qty = d.count, row.qty - qty
        settle(self, "ready")
    else
        row.qty = row.posted
        settle(self, "done", "posted")
    end
end

local function finishBuy(self, row, qty, total)
    self.spent = self.spent + total
    row.bought = (row.bought or 0) + qty
    ns.Log("buy", row.id, qty, total / qty, row.group)
    local w, d = row.w, row.buy
    row.paid = (row.paid or 0) + total
    if w.m.commodity or not d or not d.listing then
        row.qty, row.price = row.bought, row.paid / row.bought
        settle(self, "done", "bought")
        return
    end
    -- Take it off the listings we know and see whether the next one is wanted.
    for i, l in ipairs(w.m.listings) do
        if l == d.listing then
            l.qty = l.qty - qty
            if l.qty <= 0 then table.remove(w.m.listings, i) end
            break
        end
    end
    settle(self, "ready")
    decideBuy(self, w, "ready")
    if row.status == "done" then row.qty, row.price = row.bought, row.paid / row.bought end
    changed()
end

MR:RegisterCallback("TRADE_DONE", function(kind, id, got)
    local self, cur = Engine, Engine.current
    if cur and cur.row.kind == kind and cur.row.id == id then
        if kind == "post" then return finishPost(self, cur.row, cur.qty) end
        if kind == "buy" then return finishBuy(self, cur.row, got or cur.qty, cur.total) end
        return
    end
    -- One we had given up on went through after all: it still counts.
    local late = self.late
    if kind == "buy" and late and late.row.id == id and GetTime() - late.at < 120 then
        self.late = nil
        self.spent = self.spent + late.total
        late.row.bought = (late.row.bought or 0) + late.qty
        late.row.paid = (late.row.paid or 0) + late.total
        ns.Log("buy", id, late.qty, late.total / late.qty, late.row.group)
        if self.state == "run" then recheck(self, late.row.w) end
    end
end)

MR:On("AUCTION_CANCELED", function(auctionID)
    local cur = Engine.current
    if not cur or cur.row.kind ~= "cancel" then return end
    local row = cur.row
    if type(auctionID) == "number" and auctionID ~= 0 and auctionID ~= row.auctionID then return end
    ns.Log("cancel", row.id, row.qty, row.price, row.group)
    Engine.cancelled = (Engine.cancelled or 0) + 1
    Engine.lost = (Engine.lost or 0) + (row.deposit or 0)
    settle(Engine, "done", "cancelled - it's on its way to your mailbox")
end)

MR:RegisterCallback("TRADE_STATE", function() if Engine:Active() then changed() end end)
MR:RegisterCallback("OWNED_UPDATED", function() if Engine.onOwned then Engine.onOwned() end end)

-- The other auction house (Blackwater) has its own prices: check again with those.
MR:RegisterCallback("HOUSE_CHANGED", function()
    if Engine:Active() and Trade:Available() and not Engine.current then Engine:Start() end
end)

MR:On("AUCTION_HOUSE_CLOSED", function()
    Engine.current = nil
    if Engine:Active() then Engine:Stop() end
    Engine.spent, Engine.cancelled, Engine.lost, Engine.visit = 0, 0, 0, nil
    changed()
end)

---------------------------------------------------------------------------
-- Arriving at the auction house
---------------------------------------------------------------------------
Engine.ARRIVAL = 3 -- seconds: AMT and the game ask for things first
MR:On("AUCTION_HOUSE_SHOW", function()
    local visit = {}
    Engine.visit, Engine.spent = visit, 0
    C_Timer.After(Engine.ARRIVAL, function()
        if Engine.visit ~= visit or not MR.market or Engine:Active() or Groups:Count() == 0 then return end
        if ns.Get("autoRun") then return Engine:Start() end
        if not ns.Get("notice") then return end
        Engine:Preview(function(c)
            if c.plan == 0 then return end
            local parts = {}
            if c.cancel > 0 then parts[#parts + 1] = c.cancel .. " to cancel" end
            if c.post > 0 then parts[#parts + 1] = c.post .. " to post" end
            if c.buy > 0 then parts[#parts + 1] = c.buy .. " to buy" end
            ns.Print(table.concat(parts, ", ") .. " with the prices you have. /auto")
        end)
    end)
end)

---------------------------------------------------------------------------
-- The button a key binding or a /click macro presses. The one in the window
-- calls Engine:Go too.
---------------------------------------------------------------------------
_G["BINDING_NAME_CLICK AMTAutomationsGoButton:LeftButton"] = "Do next"
local go = CreateFrame("Button", "AMTAutomationsGoButton", UIParent)
go:RegisterForClicks("LeftButtonUp")
go:SetScript("OnClick", function() Engine:Go() end)
