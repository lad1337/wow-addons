-- Drives the window with pretend clicks and typing.
return function(t)
    local ns, MR, check, has = t.ns, t.MR, t.check, t.has
    local G, E = ns.Groups, ns.Engine
    local tab = MR.MainFrame.tabs.automations
    local frame = CreateFrame("Frame", nil, UIParent)
    tab.build(frame)
    local host = frame.auto
    local function type_(box, text)
        local e = box.edit or box
        e:SetFocus()
        e.__text = text
        e.__s.OnTextChanged(e, true)
        e:ClearFocus()
    end
    local function settle() World.Wait(0.1) end
    local LINEN, WOOL, SWORD = t.LINEN, t.WOOL, t.SWORD

    t.reset()
    frame:OnShow()
    local run = host.views.run
    has("empty", run.list.empty:GetText(), "No groups yet")

    host:Show("groups")
    local v = host.views.groups
    check("nothing picked", v.form:IsShown(), false)
    v.newBtn:Click() settle()
    local top = v.state.selected
    type_(v.nameBox, "Cloth") settle()
    check("renamed", G:Get(top).name, "Cloth")
    local items = v.pages.items
    items.addBox:SetText("Linen Cloth") items.addBtn:Click() settle()
    check("added", G:Of(LINEN), top)
    items.addBox:SetText("nonsense") items.addBtn:Click()
    has("not found", v.message:GetText(), "No saved item")
    items.addBox:SetText("")
    World.bags = { { id = WOOL, n = 7 }, { id = LINEN, n = 7 } }
    items.bagBtn:Click()
    check("bag list, ungrouped first", items.list.data[1].id, WOOL)
    items.list.rows[1]:Click() settle()
    check("from the bags", G:Of(WOOL), top)
    items.bagBtn:Click() settle()
    check("listed", #items.list.data, 2)
    items.list.rows[2].remove:Click() settle()
    check("taken out", G:Of(WOOL), nil)
    type_(items.filter, "type: sword") settle()
    check("filter kept", G:Get(top).filter, "type: sword")
    check("filter shows its items", items.list.data[2] and items.list.data[2].id, SWORD)
    has("counted", items.info:GetText(), "takes 1 item")
    type_(items.filter, "typ: sword") settle()
    has("filter error", items.info:GetText(), "isn't a filter")
    type_(items.filter, "") settle()

    -- Rule pages
    v.tabs.buttons[2]:Click() settle()
    local post = v.pages.post
    has("example", post.inputs.normal.out:GetText(), "for Linen Cloth")
    type_(post.inputs.min, "60% avg7") settle()
    check("saved", G:Rule(top, "post").min, "60% avg7")
    has("worked out", post.inputs.min.out:GetText(), "60")
    type_(post.inputs.min, "60% avg8")
    has("price error", post.inputs.min.out:GetText(), "avg8")
    type_(post.inputs.min, "60% avg7")
    post.inputs.below.buttons[2]:Click() settle()
    check("choice", G:Rule(top, "post").below, "min")
    post.inputs.per.edit.__text = "5" post.inputs.per.edit.__focus = true
    post.inputs.per.edit.__s.OnTextChanged(post.inputs.per.edit, true) post.inputs.per.edit:ClearFocus() settle()
    check("number", G:Rule(top, "post").per, 5)

    -- Typing, then picking another group: it belongs to the first.
    v.subBtn:Click() settle()
    local sub = v.state.selected
    check("inside", G:Get(sub).parent, top)
    has("inherits", post.from:GetText(), "Uses the rule of Cloth")
    check("shown", post.inputs.min.edit:GetText(), "60% avg7")
    type_(post.inputs.min, "1g") settle()
    check("inherited isn't edited", G:Rule(top, "post").min, "60% avg7")
    post.mode.buttons[2]:Click() settle()
    local e = post.inputs.min.edit
    e:SetFocus() e.__text = "50% avg7" e.__s.OnTextChanged(e, true)
    v.tree.rows[1]:Click() settle()
    check("went to the first group", v.state.selected, top)
    check("kept for the subgroup", G:Rule(sub, "post").min, "50% avg7")
    check("not the parent", G:Rule(top, "post").min, "60% avg7")
    v.tabs.buttons[3]:Click() settle()
    type_(v.pages.cancel.inputs.by, "2%") settle()
    check("least undercut", G:Rule(top, "cancel").by, "2%")
    type_(v.pages.cancel.inputs.size, "half") has("how many, unreadable", v.pages.cancel.inputs.size.out:GetText(), "a number")
    type_(v.pages.cancel.inputs.size, "50%") settle()
    check("how many", G:Rule(top, "cancel").size, "50%") check("no complaint", v.pages.cancel.inputs.size.out:GetText(), "")
    v.pages.cancel.inputs.higher:Click() settle()
    check("tick", G:Rule(top, "cancel").higher, true)
    v.tabs.buttons[4]:Click() settle()
    has("no buy rule", v.pages.buy.from:GetText(), "No rule")
    v.pages.buy.mode.buttons[2]:Click() settle()
    check("buy rule", G:Rule(top, "buy") ~= nil, true)
    -- Drag: rows are 32 high, the first at the top (y 0, down is negative)
    local other = G:New("Zebra") settle()
    v:Refresh()
    local h = v.tree.rowHeight
    local function dragTo(from, y, x)
        local row = v.tree.rows[from]
        World.mouseDown = true
        World.cursor = { x or 20, -y * h }
        row.__s.OnDragStart(row)
        v.tree.__s.OnUpdate(v.tree, 0.01)
        World.mouseDown = false
        row.__s.OnDragStop(row)
        settle()
    end
    local function order()
        local t = {}
        for _, n in ipairs(v.tree.data) do t[#t + 1] = (">"):rep(n.depth) .. G:Get(n.id).name end
        return table.concat(t, ",")
    end
    local subName = G:Get(sub).name
    check("before dragging", order(), "Cloth,>" .. subName .. ",Zebra")
    dragTo(3, 0.1) check("dragged up", order(), "Zebra,Cloth,>" .. subName)
    dragTo(1, 1.5) check("dropped on one: inside", G:Get(other).parent, top)
    check("not by itself: outside the list", (function() dragTo(1, 1.5, -50) return G:Get(top).parent end)(), nil)
    for i, n in ipairs(v.tree.data) do if n.id == other then dragTo(i, 10) break end end
    check("under the last: top level", order(), "Cloth,>" .. subName .. ",Zebra")
    dragTo(3, 0.9) check("under a group with subgroups: its first", order(), "Cloth,>Zebra,>" .. subName)
    dragTo(1, 1.5) check("not into its own", order(), "Cloth,>Zebra,>" .. subName)
    check("drag is over", v.tree.__s.OnUpdate, nil)
    G:Delete(other) settle()
    -- Move and delete
    v:Select(sub)
    v.moveBtn:Click() v.moveBtn:Click() settle()
    check("to the top", G:Get(sub).parent, nil)
    v:Select(sub) v.moveBtn:Click()
    for _, r in ipairs(v.tree.rows) do if r.item and r.item.id == top then r:Click() break end end
    check("back in", G:Get(sub).parent, top)
    v:Select(sub) v.delBtn:Click()
    check("asks first", G:Get(sub) ~= nil, true)
    v.delBtn:Click() settle()
    check("deleted", G:Get(sub), nil)
    check("parent picked", v.state.selected, top)

    -- A run by the window's button
    host:Show("run")
    G:SetMode(top, "buy", "off")
    World.ah[LINEN] = { { id = 1, u = 95, n = 10 } }
    settle()
    run.go:Click() World.Wait(3)
    run:Button()
    has("says what", run.go.label:GetText(), "Post Linen Cloth x5")
    has("status", run.status:GetText(), "1 ready")
    run.go:Click() World.Wait(1) run.go:Click() World.Wait(2)
    check("posted all", #World.owned, 2)
    has("finished", run.status:GetText(), "Finished")
    host:Show("history") settle()
    check("history", host.views.history.list.data[1].id, LINEN)
    ns.db.sellers = {} ns.Sellers.rows, ns.Sellers.named = 94, 0
    host:Show("sellers") settle()
    has("says there are no names", host.views.sellers.list.empty:GetText(), "none with a name")
    ns.Sellers:Look(LINEN, { { unit = 90, qty = 5, auctionID = 1, own = true }, { unit = 90, qty = 5, auctionID = 2, owners = { "Ann" } } })
    settle()
    local ann = host.views.sellers.list.rows[1]
    has("matched", ann.what:GetText(), "matched you 1x")
    ann.__s.OnEnter(ann)
    local asked
    C_FriendList = { SendWho = function(q) asked = q end }
    ann.who:Click()
    check("who", asked, '"Ann"')
    ns.Sellers:Who("Two Words-Some Realm") check("without the realm", asked, '"Two Words"')
    SlashCmdList.WHOTIPFOREVER = function(n) asked = "tip " .. n end
    ann.who:Click() check("WhoTip's window", asked, "tip Ann")
    SlashCmdList.WHOTIPFOREVER = nil
    ann:Click("RightButton") settle()
    check("forgotten", ns.db.sellers.Ann, nil)
    host:Show("run") settle()
    local shown
    MR.MainFrame.ShowItem = function(_, id) shown = id end
    run.list.rows[1].view:Click()
    check("view", shown, LINEN)
    -- Leaving one out
    host:Show("run")
    World.bags = { { id = LINEN, n = 3 } }
    run.go:Click() World.Wait(3)
    run.list.rows[1]:Click("RightButton") World.Wait(2)
    check("left out", E.state, "done")
    check("not posted", #World.owned, 2)
    ns.Set("showSkipped", true) settle()
    local why
    for _, r in ipairs(run.list.data) do if r.left then why = r.reason end end
    has("shown why", why, "left out")
    -- Results
    MR.db.ledger, ns.db.vendored = {}, {}
    MR:Fire("LEDGER_UPDATED")
    host:Show("results") settle()
    local res = host.views.results
    has("nothing yet", res.list.empty:GetText(), "Nothing sold")
    table.insert(MR.Ledger:Sold(), { t = time(), id = LINEN, name = "Linen Cloth", qty = 3, gross = 300, cut = 15, cost = 100, covered = 3 })
    MR:Fire("LEDGER_UPDATED") settle()
    has("group", res.list.rows[1].name:GetText(), "Cloth")
    check("profit", res.list.rows[1].profit:GetText(), MR.Money(185, true))
    has("all together", res.sum:GetText(), MR.Money(285, true))
    res.pick.buttons[2]:Click() check("30 days", ns.Get("resultDays"), 30)
    -- Graphs
    local daily, rank = res.graphs.daily, res.graphs.ranking
    check("a bar per day", #daily.slots, 30) check("today's bar", daily.slots[30].bar:IsShown(), true)
    check("no bar", daily.slots[29].bar:IsShown(), false)
    check("bar of the group", rank.rows[1].value:GetText(), "1.9s")
    daily.slots[30].__s.OnEnter(daily.slots[30]) daily.slots[1].__s.OnEnter(daily.slots[1]) rank.rows[1].__s.OnEnter(rank.rows[1])
    res.pick.buttons[1]:Click() check("7 left", daily.slots[8]:IsShown(), false) res.pick.buttons[2]:Click()
    res.measure.buttons[3]:Click() check("sold", rank.rows[1].value:GetText(), "3") has("its title", daily.title:GetText(), "Items sold per day")
    res.measure.buttons[4]:Click() check("off", res.graphs:IsShown(), false)
    res.measure.buttons[1]:Click() check("on again", res.graphs:IsShown(), true)
    local function bars(...)
        local r = {}
        for i, v in ipairs({ ... }) do r[i] = { name = "i" .. i, value = v } end
        rank:SetData({ title = "", rows = r, format = tostring, color = function() return { 1, 1, 1, 1 } end })
        local out = {}
        for _, b in ipairs(rank.rows) do if b:IsShown() then out[#out + 1] = b.value:GetText() end end
        return table.concat(out, " ")
    end
    rank:SetSize(400, (18 + 17 * 4) * math.max(1, MR.UI.FontScale()) + 1)
    check("all fit", bars(1, -9, 5, 3), "5 3 1 -9") check("biggest, the others as one", bars(1, -9, 5, 3, 2), "5 3 -9 3")
    rank:SetSize(1000, 600)
    rank:SetData({ title = "", rows = {}, empty = "none" }) check("no bars", rank.rows[1]:IsShown(), false)
    res:Refresh()
    rank.rows[1]:Click() check("a bar opens its group", res.items:IsShown(), true) res.back:Click()
    -- A group's items
    table.insert(MR.Ledger:Sold(), { t = time(), id = WOOL, name = "Wool Cloth", qty = 1, gross = 9000, cut = 0 })
    local home = G:Of(LINEN)
    local other = G:Of(WOOL)
    G:Assign(WOOL, home)
    MR:Fire("LEDGER_UPDATED") settle()
    check("groups first", res.items:IsShown(), false)
    res.list.rows[1]:Click()
    check("opened", res.items:IsShown(), true) check("groups gone", res.back:IsShown(), true)
    local il = res.items.list
    check("both", #il.data, 2) check("known profit first", il.data[1].id, LINEN)
    has("its name", il.rows[1].name:GetText(), "Linen Cloth")
    check("its profit each", il.rows[1].each:GetText(), MR.Money(62, true))
    check("all sold", il.rows[1].rate:GetText(), "100%")
    check("nothing to compare with", il.rows[1].score:GetText(), "-")
    table.insert(MR.Ledger:Sold(), { t = time(), id = SWORD, name = "Sword", qty = 1, gross = 50, cut = 0, cost = 10, covered = 1 })
    local swords = G:Of(SWORD) G:Assign(SWORD, home) settle()
    has("score", il.rows[1].score:GetText(), "95") -- 35 + 30 + 25 * 4/5 + 10
    il.rows[1].__s.OnEnter(il.rows[1])
    G:Assign(SWORD, swords) table.remove(MR.Ledger:Sold()) MR:Fire("LEDGER_UPDATED") settle()
    has("summed", res.sum:GetText(), "Cloth: income")
    res.items.head.money:Click() check("by income", il.data[1].id, WOOL)
    res.items.head.money:Click() check("the other way", il.data[1].id, LINEN)
    res.items.head.profit:Click() res.items.head.profit:Click() check("unknown stays last", il.data[2].id, WOOL)
    res.items.head.name:Click() check("by name", il.data[1].id, LINEN)
    il.rows[1]:Click() check("in Browse", shown, LINEN)
    il.rows[1].__s.OnEnter(il.rows[1])
    MR.db.ledger = {} MR:Fire("LEDGER_UPDATED") settle()
    check("nothing left", #il.data, 0) check("still in the group", res.back:IsShown(), true)
    res.back:Click()
    check("back", res.items:IsShown(), false) check("no way back needed", res.back:IsShown(), false)
    G:Assign(WOOL, other)
    -- Every row's tooltip, the help and the settings page
    for _, f in ipairs(World.frames) do
        if f.__s.OnEnter then f.__s.OnEnter(f) end
        if f.__s.OnUpdate and f == run then f.__s.OnUpdate(f, 1) end
    end
    ns.category.panel:Show()
    ns.category.panel:Hide() ns.category.panel:Show()
    -- Our own window, when AMT's is out of use
    local was = MR.DefaultAH
    MR.DefaultAH = { Active = function() return true end }
    ns.OpenUI("groups")
    check("own window", AMTAutomationsFrame:IsShown(), true)
    check("its view", AMTAutomationsFrame.inner.auto.view, "groups")
    MR.DefaultAH = was
    SlashCmdList.AMTAUTOMATIONS("help")
end
