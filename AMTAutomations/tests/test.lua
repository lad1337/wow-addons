local ROOT = ...
assert(loadfile(ROOT .. "/AMTAutomations/tests/stub.lua"))(ROOT)
local out, bad, count = {}, 0, 0
local function say(s) out[#out + 1] = s end

-- Advanced Market Tool as it is on disk, without sharing over the network.
local MR = {}
local skip = { ["Share.lua"] = 1, ["HistoryRun.lua"] = 1, ["Network.lua"] = 1, ["Compat.lua"] = 1, ["Alarms.lua"] = 1, ["Guard.lua"] = 1,
    ["Tooltip.lua"] = 1, ["Data/ForeverRecipes.lua"] = 1 }
local files = {}
for _, f in ipairs(World.TocFiles("AdvancedMarketTool")) do
    if not skip[f] and not f:match("^Libs/") and (not f:match("^UI/") or f == "UI/Widgets.lua") then files[#files + 1] = f end
end
World.Load("AdvancedMarketTool", files, MR)
-- Sharing is left out; purchases only borrow its number format.
MR.Share = { _b36 = function(n) return tostring(n) end, _n36 = tonumber, SendKind = function() end, DropAnswers = function() end, Queue = function() end }
AdvancedMarketTool.Debug = function(_, m) World.errors[#World.errors + 1] = tostring(m) end
function MR.ItemEntry(id) return { name = MR.Database:Name(id), quality = 1, texture = 1 } end
MR.MainFrame = { tabs = {}, order = {}, ORDER = { queue = 6, settings = 7 } }
function MR.MainFrame:AddTab(key, label, build) self.tabs[key] = { key = key, label = label, build = build } table.insert(self.order, key) end
function MR.MainFrame:Create() return UIParent end
function MR.MainFrame:Select() end
World.Event("ADDON_LOADED", "AdvancedMarketTool")
World.Event("PLAYER_LOGIN")
MR.db.settings.autoScan, MR.db.settings.autoRescan = false, false

local ns = {}
World.Load("AMTAutomations", World.TocFiles("AMTAutomations"), ns)
World.Event("ADDON_LOADED", "AMTAutomations")
World.Wait(1)
local DB, G, D, P, E = MR.Database, ns.Groups, ns.Decide, ns.Price, ns.Engine

local function check(what, got, want)
    count = count + 1
    if got ~= want then
        bad = bad + 1
        say("FAIL " .. what .. ": got " .. tostring(got) .. ", wanted " .. tostring(want))
    end
end
local function has(what, text, part)
    count = count + 1
    if not tostring(text):find(part, 1, true) then bad = bad + 1 say("FAIL " .. what .. ": \"" .. tostring(text) .. "\" lacks \"" .. part .. "\"") end
end
local function test(name, fn)
    local ok, err = xpcall(fn, function(e) return debug.traceback(e, 2) end)
    if not ok then bad = bad + 1 say("FAIL " .. name .. " stopped: " .. tostring(err)) end
end

-- Items: linen usually 1s (100c), sells to a vendor for 10c.
local LINEN, SWORD, WOOL, GEAR = 2589, 1001, 2592, 1002
World.items = {
    [LINEN] = { id = LINEN, name = "Linen Cloth", vendor = 10 },
    [WOOL] = { id = WOOL, name = "Wool Cloth", vendor = 30 },
    [SWORD] = { id = SWORD, name = "Big Sword", vendor = 100, single = true, stack = 1, class = "Weapon", sub = "Sword", quality = 2, ilvl = 20 },
    [GEAR] = { id = GEAR, name = "Odd Relic", vendor = 0, single = true, stack = 1, class = "Armor", sub = "Misc", quality = 3 },
}
local function price(id, market)
    local days = {}
    local it = DB:Item(id, true)
    for d = 1, 10 do DB.SetDay(it, MR.Today() - d, { market, market, 50, 0, 1, 0 }) end
    DB:Record(id, { market, market, 50, 5 }, time() - 7200, nil, { name = World.items[id].name, quality = 1 }, true)
end
for id, m in pairs({ [LINEN] = 100, [WOOL] = 300, [SWORD] = 5000, [GEAR] = 9000 }) do price(id, m) end

local function reset()
    if World.open then World.Event("AUCTION_HOUSE_CLOSED") end
    for id in pairs(CopyTable(ns.db.groups)) do G:Delete(id) end
    World.bags, World.owned, World.ah, World.calls, World.chat, World.bank = {}, {}, {}, {}, {}, {}
    World.money, World.refuse, World.silent, World.postConfirm, World.confirmed, World.priceJump, World.emptyOnce = 1000000
    MR.db.ledger, MR.db.sales = {}, {}
    MR:Fire("LEDGER_UPDATED")
    for k, v in pairs(ns.DEFAULTS) do ns.db.settings[k] = v end
    ns.db.settings.notice = false
    for id, m in pairs({ [LINEN] = 100, [WOOL] = 300, [SWORD] = 5000, [GEAR] = 9000 }) do price(id, m) end
    World.open = true
    World.Event("AUCTION_HOUSE_SHOW")
    World.Wait(5)
end
local function group(name, items, rules)
    local id = G:New(name)
    for _, i in ipairs(items) do G:Assign(i, id) end
    for kind, fields in pairs(rules or {}) do
        G:SetMode(id, kind, "own")
        for k, v in pairs(fields) do G:SetField(id, kind, k, v) end
    end
    return id
end
local function row(kind, id)
    for _, r in ipairs(E.rows) do if r.kind == kind and (not id or r.id == id) then return r end end
    return {}
end
local function calls(name)
    local n, last = 0, nil
    for _, c in ipairs(World.calls) do if c[1] == name then n, last = n + 1, c end end
    return n, last
end
-- Press the button every half second until the run is over.
local function play(presses)
    E:Start()
    World.Wait(2)
    for _ = 1, presses or 60 do
        if E.state ~= "run" and E.state ~= "collect" then break end
        E:Go()
        World.Wait(0.5)
    end
end

test("prices", function()
    check("money", P.Value("12g 50s", LINEN), 125000)
    check("money joined", P.Value("1g2s3c", LINEN), 10203)
    check("percent", P.Value("90% avg7", LINEN), 90)
    check("percent of", P.Value("50% of avg7", LINEN), 50)
    check("order of operations", P.Value("1c + 2 * 3c - 4c / 2", LINEN), 5)
    check("max", P.Value("max(70% avg7, 120% vendorsell)", LINEN), 70)
    check("unknown sum", P.Value("avgbuy + 1c", LINEN), nil)
    check("unknown left out", P.Value("max(avgbuy, 5c)", LINEN), 5)
    check("first", P.Value("first(avgbuy, avg7)", LINEN), 100)
    check("ifgt", P.Value("ifgt(avg7, 50c, 1s, 2s)", LINEN), 100)
    check("case", P.Value("  AVG7 ", LINEN), 100)
    check("amount share", P.Amount("5%", LINEN, 200), 10)
    for _, t in ipairs({ "", "70%% avg7", "max(1g", "foo", "1x", "avg7 avg7", "+", "avg7)", "1g ' 2" }) do
        check("wrong: " .. t, P.Error(t) ~= nil, true)
    end
    check("all defaults read", P.Error(G.RULE.post.min) or P.Error(G.RULE.post.normal) or P.Error(G.RULE.post.max) or P.Error(G.RULE.buy.max), nil)
end)

test("filters", function()
    check("class", P.Matches("class: trade goods", LINEN), true)
    check("both", P.Matches("type: cloth, name: wool", LINEN), false)
    check("not", P.Matches("type: cloth, not name: wool", LINEN), true)
    check("compare", P.Matches("quality >= 2, avg7 > max(1s, 2s)", SWORD), true)
    check("compare no", P.Matches("quality >= 3", SWORD), false)
    check("empty takes nothing", P.Matches("", LINEN), false)
    check("bad takes nothing", P.Matches("colour: red", LINEN), false)
    check("bad says so", P.FilterError("colour: red") ~= nil, true)
end)

test("groups", function()
    reset()
    local top = G:New("Cloth")
    local sub = G:New("Good cloth", top)
    G:Assign(LINEN, top) G:Assign(WOOL, sub)
    check("inherits", select(2, G:Rule(sub, "post")), top)
    G:SetMode(sub, "post", "own")
    G:SetField(sub, "post", "keep", 5)
    check("own rule", G:Rule(sub, "post").keep, 5)
    check("parent unchanged", G:Rule(top, "post").keep, 0)
    G:SetMode(sub, "post", "off")
    check("off", G:Rule(sub, "post"), nil)
    G:SetMode(sub, "post", "own")
    check("off and on keeps it", G:Rule(sub, "post").keep, 5)
    check("not into itself", G:Move(top, sub), false)
    G:SetFilter(top, "type: sword")
    check("filter", G:Of(SWORD), top)
    G:Assign(SWORD, sub)
    check("hand before filter", G:Of(SWORD), sub)
    G:Assign(LINEN, sub)
    check("one group only", #G:Items(top), 0)
    check("tsm list", #G:ReadItems("i:2589,i:2592,i:2589"), 2)
    check("links", #G:ReadItems(World.Link(LINEN) .. World.Link(SWORD)), 2)
    check("name", (G:ReadItems("wool cloth") or {})[1], WOOL)
    G:Delete(top)
    check("subgroups go too", G:Count(), 0)
    check("no group", G:Of(LINEN), nil)
end)

test("order of groups", function()
    reset()
    local function names()
        local t = {}
        for _, n in ipairs(G:Tree()) do t[#t + 1] = (">"):rep(n.depth) .. G:Get(n.id).name end
        return table.concat(t, " ")
    end
    local c, a, b = G:New("C"), G:New("A"), G:New("B")
    check("A-Z at first", names(), "A B C")
    G:Place(c, a, "before") check("before", names(), "C A B")
    G:Place(c, b, "after") check("after", names(), "A B C")
    G:Place(c, a, "after") check("between", names(), "A C B")
    G:Rename(c, "Z") check("a new name keeps its place", names(), "A Z B")
    local n = G:New("0") check("new ones last", names(), "A Z B 0")
    G:Place(n, a, "into") check("into", names(), "A >0 Z B")
    check("not into itself", G:Place(a, n, "before"), false)
    check("not next to itself", G:Place(a, a, "after"), false)
    check("nothing changed", names(), "A >0 Z B")
    local m = G:New("M", a)
    G:Place(m, n, "before") check("among subgroups", names(), "A >M >0 Z B")
    G:Place(m, b, "before") check("out of a group", names(), "A >0 Z M B")
    check("rank", G:Rank(b), 5) check("rank of none", G:Rank(nil), math.huge)
    G:SetFilter(b, "type: sword") G:SetFilter(c, "type: sword")
    check("first filter wins", G:Of(SWORD), c)
    G:Place(b, c, "before") check("and follows the order", G:Of(SWORD), b)
end)

test("a run goes by the order of groups", function()
    reset()
    local sell, buy = G:New("Sell"), G:New("Buy")
    G:Assign(LINEN, sell) G:Assign(WOOL, buy)
    G:SetMode(buy, "post", "off") G:SetMode(buy, "cancel", "off") G:SetMode(buy, "buy", "own")
    G:SetField(buy, "buy", "max", "1g")
    World.bags = { { id = LINEN, n = 3 } }
    World.ah[LINEN] = { { id = 1, u = 95, n = 10 } }
    World.ah[WOOL] = { { id = 2, u = 20, n = 5 } }
    local function first()
        World.open = true
        E:Start() World.Wait(4)
        local text = E:GoText()
        E:Stop()
        return text
    end
    G:Place(sell, buy, "before") has("posts first", first(), "Post Linen")
    G:Place(buy, sell, "before") has("buys first", first(), "Buy Wool")
end)

test("cheap ones sell while buying", function()
    reset()
    local g = G:New("Snipe")
    G:Assign(LINEN, g)
    G:SetMode(g, "post", "off") G:SetMode(g, "cancel", "off") G:SetMode(g, "buy", "own")
    G:SetField(g, "buy", "max", "10c") G:SetField(g, "buy", "stock", 0)
    local function buyRow() for _, r in ipairs(E.rows) do if r.kind == "buy" then return r end end end
    -- 20 at 5c; before the press 5 of them go, and the next ones cost 15c:
    -- 7c50 on average, but five over the maximum.
    World.ah[LINEN] = { { id = 1, u = 5, n = 20 }, { id = 2, u = 15, n = 100 } }
    E:Start() World.Wait(4)
    check("plans the cheap ones", buyRow().qty, 20)
    World.ah[LINEN][1].n = 15
    local money = World.money
    E:Go() World.Wait(0.8)
    check("nothing paid", World.money, money)
    check("no price to confirm", buyRow().status ~= "confirm", true)
    World.Wait(3)
    check("only the cheap ones now", buyRow().qty, 15)
    E:Go() World.Wait(0.8) E:Go() World.Wait(2)
    check("paid the low price", money - World.money, 75)
    check("the dear ones stay", World.ah[LINEN][1].u, 15)
    -- All gone: nothing is bought.
    World.ah[LINEN] = { { id = 3, u = 5, n = 20 }, { id = 4, u = 15, n = 100 } }
    E:Start() World.Wait(4)
    table.remove(World.ah[LINEN], 1)
    money = World.money
    E:Go() World.Wait(0.8) E:Go() World.Wait(4)
    check("gone: nothing paid", World.money, money)
    check("gone: left alone", buyRow().status, "skip")
end)

test("presses aren't swallowed by lookups", function()
    reset()
    local ids = {}
    for i = 1, 24 do
        local id = 5000 + i
        ids[i] = id
        World.items[id] = { id = id, name = "Piece " .. i, vendor = 5, single = true, stack = 1, class = "Armor", sub = "Cloth", quality = 2 }
        price(id, 1000)
        World.ah[id] = { { id = i, u = 900, n = 1 } }
        World.bags[i] = { id = id, n = 1 }
    end
    group("Pieces", ids)
    World.latency = 1
    local function posts()
        local n = 0
        for _, c in ipairs(World.calls) do if c[1] == "post" then n = n + 1 end end
        return n
    end
    E:Start() World.Wait(18)
    local lost = 0
    for _ = 1, 100 do
        local _, on = E:GoText()
        if on and E.state == "run" then
            local n = posts()
            E:Go()
            if posts() == n then lost = lost + 1 end
        end
        World.Wait(2.5)
    end
    check("all posted", posts(), 24)
    check("no press lost", lost, 0)
    -- Another scan has the auction house: the button says so.
    reset()
    World.bags = { { id = LINEN, n = 5 } }
    World.ah[LINEN] = { { id = 1, u = 95, n = 10 } }
    group("Cloth", { LINEN })
    E:Start() World.Wait(4)
    local was = MR.Scanner.state
    MR.Scanner.state = "waiting"
    local text, on = E:GoText()
    has("says it waits", text, "scan") check("can't be pressed", on, false)
    MR.Scanner.state = was
    text, on = E:GoText()
    has("back again", text, "Post Linen") check("can be pressed", on, true)
    E:Stop()
    World.latency = 0.3
    for _, id in ipairs(ids) do World.items[id] = nil end
end)

test("import", function()
    reset()
    MR.db.postRules = nil
    local r = MR.Rules:New("Mats")
    MR.Rules:Set(r, "below", "lowest")
    MR.Rules:Assign(LINEN, r)
    local made, added = G:ImportAMT()
    check("made", made, 1) check("added", added, 1)
    local rule = G:Rule(G:Of(LINEN), "post")
    check("min", P.Value(rule.min, LINEN), 80)
    check("below", rule.below, "min")
    -- Same price as AMT's own rule would give.
    check("same as AMT", D.PostPrice(rule, LINEN, 95), MR.Rules:Suggest(LINEN, 95, 1, MR.Trade.RoundPrice).price)
    MR.db.postRules = nil
end)

test("post price", function()
    local r = CopyTable(G.RULE.post)
    check("undercut", D.PostPrice(r, LINEN, 95), 94)
    check("alone", D.PostPrice(r, LINEN, nil), 100)
    check("max", D.PostPrice(r, LINEN, 500), 200)
    check("under min", D.PostPrice(r, LINEN, 60), nil)
    r.below = "min" check("at min", D.PostPrice(r, LINEN, 60), 70)
    r.below = "normal" check("at normal", D.PostPrice(r, LINEN, 60), 100)
    check("just over min", D.PostPrice(r, LINEN, 70), 70)
    r.undercut = "10%" check("share", D.PostPrice(r, LINEN, 100), 90)
    has("says by how much", select(2, D.PostPrice(r, LINEN, 100)), "undercuts " .. MR.Money(100) .. " by " .. MR.Money(10))
    check("own is cheapest", D.PostPrice(r, LINEN, 100, 96), 96)
    r.undercut = "2c"
    check("tied, same", D.PostPrice(r, LINEN, 95, 95), 95)
    r.own = "undercut" check("tied, undercut", D.PostPrice(r, LINEN, 95, 95), 93)
    check("alone, ignore mine", D.PostPrice(r, LINEN, nil, 90), 100)
    r.own = "skip" check("tied, wait", D.PostPrice(r, LINEN, 95, 95), nil)
    check("undercut, so post", D.PostPrice(r, LINEN, 90, 95), 88)
    r.own = nil check("older rule", D.PostPrice(r, LINEN, 95, 95), 95)
    r.min, r.below = "1c", "skip"
    check("never under vendor", D.PostPrice(r, LINEN, 5), nil)
    r.min = "avgbuy" check("unknown min", D.PostPrice(r, LINEN, 95), nil)
end)

test("cancel", function()
    local r, p = CopyTable(G.RULE.cancel), CopyTable(G.RULE.post)
    local a = { unit = 100, qty = 5, left = 9999 }
    check("undercut", D.Cancel(r, p, LINEN, { other = 90 }, a) ~= nil, true)
    check("fine", D.Cancel(r, p, LINEN, { other = 101 }, a), nil)
    check("tie", D.Cancel(r, p, LINEN, { other = 100 }, a), nil)
    check("market under min", D.Cancel(r, p, LINEN, { other = 50 }, a), nil)
    r.by = "5c" check("small undercut", D.Cancel(r, p, LINEN, { other = 96 }, a), nil)
    check("big enough", D.Cancel(r, p, LINEN, { other = 95 }, a) ~= nil, true)
    r.by = "10%" check("share", D.Cancel(r, p, LINEN, { other = 91 }, a), nil)
    r.by = "nonsense" check("unreadable cancels nothing", D.Cancel(r, p, LINEN, { other = 75 }, a), nil)
    r.by = nil check("older rule", D.Cancel(r, p, LINEN, { other = 99 }, a) ~= nil, true)
    r.tied = true
    has("tied", D.Cancel(r, p, LINEN, { other = 100 }, a), "next time " .. MR.Money(99))
    check("tied, one of ours stays there", D.Cancel(r, p, LINEN, { other = 100, kept = 100 }, a), nil)
    check("tied, not tied", D.Cancel(r, p, LINEN, { other = 101 }, a), nil)
    check("tied, alone", D.Cancel(r, p, LINEN, {}, a), nil)
    check("tied at the minimum", D.Cancel(r, p, LINEN, { other = 70 }, { unit = 70, qty = 5, left = 9999 }), nil)
    check("tied under the minimum", D.Cancel(r, p, LINEN, { other = 60 }, { unit = 60, qty = 5, left = 9999 }), nil)
    r.by = "2%" check("tied, least undercut set", D.Cancel(r, p, LINEN, { other = 100 }, a), nil)
    r.by, r.undercut = "", false check("tied, undercut off", D.Cancel(r, p, LINEN, { other = 100 }, a), nil)
    r.undercut, r.tied = true, nil
    check("bid", D.Cancel(r, p, LINEN, { other = 90 }, { unit = 100, qty = 5, hasBid = true }), nil)
    check("ends soon", D.Cancel(r, p, LINEN, { other = 90 }, { unit = 100, qty = 5, left = 60 }), nil)
    p.below = "normal"
    check("nothing gained", D.Cancel(r, p, LINEN, { other = 50 }, a), nil)
    check("higher off", D.Cancel(r, p, LINEN, { other = 190 }, a), nil)
    r.higher = true
    check("higher", D.Cancel(r, p, LINEN, { other = 190 }, a) ~= nil, true)
    check("not enough higher", D.Cancel(r, p, LINEN, { other = 115 }, a), nil)
end)

test("cancel: how many are ahead", function()
    local r, p = CopyTable(G.RULE.cancel), CopyTable(G.RULE.post)
    local a = { unit = 100, qty = 1, left = 9999 }
    local function m(low, same)
        return { other = low > 0 and 99 or 100, ours = 10, listings = { { unit = 99, qty = low }, { unit = 100, qty = same }, { unit = 100, qty = 10, own = true }, { unit = 101, qty = 50 } } }
    end
    r.size = "50%"
    local yes, why = D.Cancel(r, p, LINEN, m(2, 0), a)
    check("two of ten", yes, nil) has("says so", why, "only 2 ahead of your 10")
    check("half", D.Cancel(r, p, LINEN, m(5, 0), a) ~= nil, true)
    check("ties don't count", D.Cancel(r, p, LINEN, m(2, 9), a), nil)
    r.tied = true
    check("ties count", D.Cancel(r, p, LINEN, m(2, 3), a) ~= nil, true)
    check("small tie", D.Cancel(r, p, LINEN, m(0, 2), a), nil)
    check("big tie", D.Cancel(r, p, LINEN, m(0, 10), a) ~= nil, true)
    r.size = "3" check("number", D.Cancel(r, p, LINEN, m(2, 0), a), nil)
    check("number reached", D.Cancel(r, p, LINEN, m(3, 0), a) ~= nil, true)
    r.size = "many" check("unreadable cancels nothing", D.Cancel(r, p, LINEN, m(50, 0), a), nil)
    r.size = nil check("older rule", D.Cancel(r, p, LINEN, m(1, 0), a) ~= nil, true)
end)

test("run: how many are ahead", function()
    reset()
    group("Cloth", { LINEN }, { cancel = { size = "100%" } })
    World.owned = { { auctionID = 11, id = LINEN, n = 4, u = 100 }, { auctionID = 12, id = LINEN, n = 6, u = 100 } }
    World.ah[LINEN] = { { id = 1, u = 95, n = 9 } }
    play()
    check("nine against ten", calls("cancel"), 0)
    World.ah[LINEN] = { { id = 1, u = 95, n = 9 }, { id = 2, u = 96, n = 1 } }
    play()
    check("ten against ten, both go", calls("cancel"), 2)
end)

test("buy", function()
    local r = CopyTable(G.RULE.buy)
    local m = { commodity = true, listings = { { unit = 50, qty = 5, own = true }, { unit = 60, qty = 5 }, { unit = 70, qty = 100 }, { unit = 71, qty = 9 } } }
    local d = D.Buy(r, LINEN, m, 0, nil)
    check("qty", d.qty, 20) check("total", d.total, 5 * 60 + 15 * 70)
    r.stock = 0 check("everything under max", D.Buy(r, LINEN, m, 0, nil).qty, 105)
    check("purse", D.Buy(r, LINEN, m, 0, 370).qty, 6)
    check("no money", D.Buy(r, LINEN, m, 0, 59), nil)
    r.stock = 20 check("enough", D.Buy(r, LINEN, m, 20, nil), nil)
    r.max = "avgbuy" check("unknown max", D.Buy(r, LINEN, m, 0, nil), nil)
    r.max = "" check("no max", D.Buy(r, LINEN, m, 0, nil), nil)
end)

test("run: post", function()
    reset()
    group("Cloth", { LINEN }, { post = { keep = 4, per = 10 } })
    World.bags = { { id = LINEN, n = 20 }, { id = LINEN, n = 9 }, { id = LINEN, n = 7, bound = true } }
    World.ah[LINEN] = { { id = 1, u = 95, n = 10 } }
    play()
    check("auctions", calls("post"), 3)
    check("price", World.owned[1].u, 94)
    check("last one", World.owned[3].n, 5)
    check("kept", World.bags[2].n + (World.bags[1] and World.bags[1].n or 0), 4)
    check("row", row("post").status, "done") check("row qty", row("post").qty, 25)
    check("over", E.state, "done")
    check("logged", ns.db.log[#ns.db.log].q, 5)
    -- Again: ours is the cheapest, nothing left to post.
    play()
    check("nothing more", calls("post"), 3)
end)

test("chat: auction created", function()
    reset()
    group("Cloth", { LINEN })
    World.bags = { { id = LINEN, n = 5 } }
    play()
    check("AMT says it", ns.HideCreated(ERR_AUCTION_STARTED), true)
    check("other lines", ns.HideCreated("Auction cancelled."), false)
    ns.Set("hideCreated", false) check("off", ns.HideCreated(ERR_AUCTION_STARTED), false)
    ns.Set("hideCreated", nil)
    World.bags = { { id = LINEN, n = 5 } }
    C_AuctionHouse.PostItem({ slot = 1 }, 2, 1, nil, 100) World.Wait(3)
    check("another window", ns.HideCreated(ERR_AUCTION_STARTED), false)
end)

test("run: cap, confirm, refusal", function()
    reset()
    group("Cloth", { LINEN }, { post = { cap = 12 } })
    World.bags = { { id = LINEN, n = 20 } }
    World.owned = { { auctionID = 5, id = LINEN, n = 5, u = 90 } }
    World.ah[LINEN] = { { id = 1, u = 95, n = 10 } }
    World.postConfirm = true
    play()
    local _, last = calls("post")
    check("cap", last[3], 7) check("own price", last[4], 90)
    check("confirmed", row("post").status, "done")
    reset()
    group("Cloth", { LINEN })
    World.bags = { { id = LINEN, n = 20 } }
    World.refuse = true
    play()
    check("gives up", row("post").status, "fail")
    check("three tries", calls("post"), 3)
end)

test("run: cancel", function()
    reset()
    group("Cloth", { LINEN, WOOL })
    World.owned = { { auctionID = 11, id = LINEN, n = 5, u = 100 }, { auctionID = 12, id = WOOL, n = 5, u = 300 },
        { auctionID = 13, id = LINEN, n = 5, u = 100, bidder = "X" }, { auctionID = 14, id = LINEN, n = 5, u = 100, sold = true } }
    World.ah[LINEN] = { { id = 1, u = 95, n = 10 } }
    World.ah[WOOL] = { { id = 2, u = 310, n = 10 } }
    play()
    local n, last = calls("cancel")
    check("one", n, 1) check("the undercut one", last[2], 11)
    check("done", row("cancel", LINEN).status, "done")
    has("reason", row("cancel", WOOL).reason, "still the cheapest")
    check("three left", #World.owned, 3)
end)

test("run: same price as someone else", function()
    reset()
    local g = group("Cloth", { LINEN })
    World.owned = { { auctionID = 11, id = LINEN, n = 1, u = 95 }, { auctionID = 12, id = LINEN, n = 1, u = 95 } }
    World.ah[LINEN] = { { id = 1, u = 95, n = 1 } }
    play()
    check("off: left alone", calls("cancel"), 0)
    G:SetField(g, "cancel", "tied", true)
    play()
    check("both cancelled", calls("cancel"), 2)
    World.bags = { { id = LINEN, n = 2 } }
    play()
    check("posted under them", World.owned[1].u, 94)
    play()
    check("then it stays", calls("cancel"), 2)
end)

test("run: tied with one of ours", function()
    reset()
    local g = group("Cloth", { LINEN }, { post = { undercut = "2c" } })
    World.owned = { { auctionID = 11, id = LINEN, n = 1, u = 100 }, { auctionID = 12, id = LINEN, n = 1, u = 95 } }
    World.bags = { { id = LINEN, n = 3 } }
    World.ah[LINEN] = { { id = 1, u = 95, n = 1 } }
    E:Start() World.Wait(3)
    has("says our own price", row("cancel").reason, "next time " .. MR.Money(95))
    check("and posts at it", row("post").price, 95)
    G:SetField(g, "post", "own", "undercut")
    E:Start() World.Wait(3)
    has("says the undercut price", row("cancel").reason, "next time " .. MR.Money(93))
    check("posts at that", row("post").price, 93)
    G:SetField(g, "post", "own", "skip")
    E:Start() World.Wait(3)
    check("not cancelled for nothing", row("cancel").status, "skip")
    check("waits", row("post").status, "skip")
    E:Stop()
end)

test("run: buy commodity", function()
    reset()
    group("Cloth", { LINEN }, { buy = { stock = 30 } })
    World.bags = { { id = LINEN, n = 5 } } World.bank = { [LINEN] = 5 }
    G:SetMode(G:Of(LINEN), "post", "off")
    World.ah[LINEN] = { { id = 1, u = 50, n = 8 }, { id = 2, u = 65, n = 50 }, { id = 3, u = 90, n = 50 } }
    play()
    check("spent", 1000000 - World.money, 8 * 50 + 12 * 65)
    check("row", row("buy").status, "done")
    check("counted", E.spent, 8 * 50 + 12 * 65)
    -- What is in the mail counts as had.
    play()
    check("not twice", calls("confirm"), 1)
end)

test("run: buy limits", function()
    reset()
    group("Cloth", { LINEN }, { buy = { stock = 0 } })
    ns.db.settings.budget = "5s"
    World.ah[LINEN] = { { id = 1, u = 50, n = 100 } }
    play()
    check("budget", 1000000 - World.money, 500)
    play()
    check("budget is per visit", 1000000 - World.money, 500)
    reset()
    group("Cloth", { LINEN }, { buy = { stock = 0 } })
    ns.db.settings.reserve = "99g 99s"
    World.ah[LINEN] = { { id = 1, u = 50, n = 100 } }
    play()
    check("reserve", World.money, 999900)
    reset()
    group("Cloth", { LINEN }, { buy = { stock = 0 } })
    ns.db.settings.reserve = "lots"
    World.ah[LINEN] = { { id = 1, u = 50, n = 100 } }
    play()
    check("a limit it can't read stops buying", World.money, 1000000)
    -- The quote is dearer than the listings were.
    reset()
    group("Cloth", { LINEN }, { buy = { stock = 10 } })
    World.ah[LINEN] = { { id = 1, u = 60, n = 100 } }
    World.priceJump = 200
    play()
    check("price went up", World.money, 1000000)
    check("given up", row("buy").status, "fail")
end)

test("run: buy items, by filter", function()
    reset()
    local g = G:New("Cheap blades")
    G:SetFilter(g, "type: sword")
    G:SetMode(g, "buy", "own") G:SetField(g, "buy", "stock", 2)
    World.ah[SWORD] = { { id = 21, u = 2000, n = 1 }, { id = 22, u = 3000, n = 1 }, { id = 23, u = 3100, n = 1 } }
    play()
    check("not looked at: saved price is over the maximum", calls("search"), 0)
    DB:Record(SWORD, { 5000, 2000, 3, 3 }, time(), nil, nil, true)
    play()
    check("two", calls("bid"), 2) check("paid", 1000000 - World.money, 5000)
    check("row qty", row("buy").qty, 2)
end)

test("run: careful", function()
    -- No answer at all.
    reset()
    group("Cloth", { LINEN })
    World.bags = { { id = LINEN, n = 5 } }
    World.silent = true
    E:Start() World.Wait(50)
    check("no answer, no post", row("post").status, "fail")
    -- "None listed" once for something listed a moment ago.
    reset()
    DB:Record(LINEN, { 100, 95, 50, 5 }, time(), nil, nil, true)
    group("Cloth", { LINEN })
    World.bags = { { id = LINEN, n = 5 } }
    World.ah[LINEN] = { { id = 1, u = 95, n = 10 } }
    World.emptyOnce = 2 -- AMT asks twice by itself
    play()
    check("asked again", World.owned[1].u, 94)
    -- An old lookup is done again before posting.
    reset()
    group("Cloth", { LINEN })
    World.bags = { { id = LINEN, n = 5 } }
    World.ah[LINEN] = { { id = 1, u = 95, n = 10 } }
    E:Start() World.Wait(3)
    check("ready", row("post").status, "ready")
    World.ah[LINEN][1].u = 85
    World.now = World.now + 200
    E:Go() World.Wait(2) E:Go() World.Wait(2) E:Go() World.Wait(1)
    check("new price", World.owned[1] and World.owned[1].u, 84)
    -- You search for something else meanwhile.
    reset()
    group("Cloth", { LINEN })
    World.bags = { { id = LINEN, n = 5 } }
    E:Start() World.Wait(1)
    MR.Trade:Search(WOOL, function() end)
    World.Wait(6)
    check("goes on", row("post").status, "ready")
    -- Random bonus, saved and unsellable items stay out of it.
    reset()
    group("All", { SWORD, GEAR, WOOL })
    World.items[GEAR].unsellable = true
    MR.Bags:SetSaved(WOOL, true)
    World.bags = { { id = SWORD, n = 1, link = "|cffffffff|Hitem:1001::::::589:|h[Big Sword of the Bear]|h|r" }, { id = GEAR, n = 1 }, { id = WOOL, n = 1 } }
    play()
    check("none posted", calls("post"), 0)
    has("bonus", row("post", SWORD).reason, "random bonus")
    has("saved", row("post", WOOL).reason, "Save")
    has("unsellable", row("post", GEAR).reason, "can't be auctioned")
    MR.Bags:SetSaved(WOOL, false)
    -- The auction house closes in the middle.
    reset()
    group("Cloth", { LINEN })
    World.bags = { { id = LINEN, n = 5 } }
    E:Start() World.Wait(3)
    World.Event("AUCTION_HOUSE_CLOSED") World.open = false
    check("stopped", E.state, "done")
    E:Go()
    check("nothing sent", calls("post"), 0)
end)

test("sellers", function()
    reset()
    ns.db.sellers = {}
    group("Swords", { SWORD })
    local S = ns.Sellers
    local function look() MR.Trade:Search(SWORD, function() end) World.Wait(3) end
    World.owned = { { auctionID = 50, id = SWORD, n = 1, u = 5000 }, { auctionID = 51, id = SWORD, n = 1, u = 5000 } }
    World.ah[SWORD] = { { id = 10, u = 5000, n = 2, by = { "Old" } }, { id = 60, u = 5000, n = 3, by = { "Copy" } }, { id = 61, u = 5000, n = 1, by = { "Copy" } },
        { id = 62, u = 4999, n = 1, by = { "Low" } }, { id = 63, u = 6000, n = 1, by = { "High" } }, { id = 64, u = 6000, n = 1 } }
    look()
    local all = ns.db.sellers
    check("was there before us", all.Old.same, 0)
    check("one answer", all.Copy.same, 1) check("not under", all.Copy.under, 0)
    check("listed", all.Copy.items[SWORD].n, 4)
    check("undercut", all.Low.under, 1) check("dearer", all.High.same + all.High.under, 0)
    check("not us", all.player, nil)
    check("cheapest", S:Cheapest(SWORD), "Low")
    look()
    check("counted once", all.Copy.same, 1)
    World.ah[SWORD] = { { id = 70, u = 5000, n = 4, by = { "Copy" } } }
    look()
    check("again", all.Copy.same, 2) check("gone now", all.Low.items[SWORD].n, 0)
    check("worst first", S:List()[1].name, "Copy")
    World.ah[WOOL] = { { id = 71, u = 300, n = 4, by = { "Other" } } }
    MR.Trade:Search(WOOL, function() end) World.Wait(3)
    check("not something we sell", all.Other, nil)
    all.Low.last = time() - 100 * 86400
    S:Clean() check("forgotten", all.Low, nil) check("kept", all.Copy ~= nil, true)
end)

test("deposit of a cancel", function()
    local p, r = G:Fresh("post"), G:Fresh("cancel")
    local function a(d) return { unit = 100, qty = 5, left = 9999, deposit = d } end
    has("said", D.Cancel(r, p, LINEN, { other = 90 }, a(40)), "loses the " .. MR.Money(40) .. " deposit")
    check("none, not said", D.Cancel(r, p, LINEN, { other = 90 }, a(0)):find("deposit"), nil)
    check("not known, no limit", D.Cancel(r, p, LINEN, { other = 90 }, a()) ~= nil, true)
    r.fee = "5%" -- of 5s for all five: 25c
    check("at the limit", D.Cancel(r, p, LINEN, { other = 90 }, a(25)) ~= nil, true)
    local yes, why = D.Cancel(r, p, LINEN, { other = 90 }, a(26))
    check("over the limit", yes, nil) has("why", why, "it would lose the " .. MR.Money(26))
    yes, why = D.Cancel(r, p, LINEN, { other = 90 }, a())
    check("not known", yes, nil) has("why not known", why, "deposit isn't known")
    r.fee = "30c" check("an amount", D.Cancel(r, p, LINEN, { other = 90 }, a(30)) ~= nil, true)
    r.fee = "nonsense" check("unreadable cancels nothing", D.Cancel(r, p, LINEN, { other = 90 }, a(1)), nil)
    r.fee, r.undercut, r.higher = "5%", false, true
    check("also to ask more", D.Cancel(r, p, LINEN, { other = 190 }, a(26)), nil)
    r.fee = nil check("older rule", D.Cancel(r, p, LINEN, { other = 190 }, a(26)) ~= nil, true)

    reset()
    group("Cloth", { LINEN, WOOL }, { post = {}, cancel = { fee = "10%" } })
    World.owned = { { auctionID = 50, id = LINEN, n = 5, u = 100 }, { auctionID = 51, id = LINEN, n = 10, u = 100 }, { auctionID = 52, id = WOOL, n = 1, u = 300 } }
    World.ah[LINEN], World.ah[WOOL] = { { u = 95, n = 50 } }, { { u = 290, n = 50 } }
    MR.Ledger:AddDeposit({ id = LINEN, qty = 5, deposit = 20 })
    MR.Ledger:AddDeposit({ id = LINEN, qty = 10, deposit = 300 })
    MR.Trade:QueryOwned() World.Wait(1)
    play()
    local by = {}
    for _, x in ipairs(E.rows) do if x.kind == "cancel" then by[x.auctionID] = x end end
    check("cheap one", by[50].status, "done") check("dear one stays", by[51].status, "skip")
    check("noted when posting", by[51].deposit, 300)
    check("else what the game asks now", by[52].deposit, 60) check("too much", by[52].status, "skip")
    check("counted", E.lost, 20)
end)

test("preview", function()
    reset()
    World.Event("AUCTION_HOUSE_CLOSED") World.open = false
    group("Cloth", { LINEN }, { buy = { stock = 20 } })
    World.bags = { { id = LINEN, n = 5 } }
    DB:Record(LINEN, { 100, 60, 50, 5 }, time(), nil, nil, true)
    DB:SaveListings(LINEN, time(), DB.ListingSnapshot({ { 60, 3 }, { 100, 40 } }, 100), "")
    E:Preview() World.Wait(1)
    check("buy planned", row("buy").status, "plan") check("three", row("buy").qty, 3)
    check("not posted under the minimum", row("post").status, "skip")
    check("asks nothing", #World.calls, 0)
    local c
    E:Preview(function(x) c = x end) World.Wait(1)
    check("quiet count", c.buy, 1)
end)

local ui = assert(loadfile(ROOT .. "/AMTAutomations/tests/ui.lua"))()
test("window", function() ui({ MR = MR, ns = ns, check = check, has = has, reset = reset, group = group, LINEN = LINEN, WOOL = WOOL, SWORD = SWORD }) end)

for i, e in ipairs(World.errors) do
    if i <= 8 then say("FAIL error caught by AMT: " .. e) end
    bad = bad + 1
end
say(string.format("%d checks, %d failed", count, bad))
print(table.concat(out, "\n"))
os.exit(bad == 0 and 0 or 1)
