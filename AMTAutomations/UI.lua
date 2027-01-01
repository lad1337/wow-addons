-- The Automations tab in Advanced Market Tool's window: Run, Groups, Sellers, Results, History.
-- With AMT's "Default Style AH" that window only shows its settings, so the
-- same views then open in a window of their own.
local ADDON_NAME, ns = ...
local MR = ns.MR
local UI, DB = MR.UI, MR.Database
local C = UI.C
local Engine, Groups, Price = ns.Engine, ns.Groups, ns.Price

local KIND = { post = "Post", cancel = "Cancel", buy = "Buy" }
local BAD = "|cffe5534b"
local function K() return math.max(1, UI.FontScale()) end

---------------------------------------------------------------------------
-- Small pieces
---------------------------------------------------------------------------
local function label(parent, text, size, color)
    local t = UI.Text(parent, size or 12, color or C.text2)
    t:SetText(text or "")
    return t
end

local function tip(widget, title, text)
    widget:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(title)
        GameTooltip:AddLine(type(text) == "function" and text() or text, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    widget:HookScript("OnLeave", GameTooltip_Hide)
end

-- Plain box. onCommit(text) on Enter or when it loses focus after typing;
-- onType(text) while typing.
local function field(parent, width, onCommit, onType)
    local holder = UI.Panel(parent, C.panel2)
    holder:SetSize(width, 24)
    local e = CreateFrame("EditBox", nil, holder)
    e:SetPoint("TOPLEFT", 6, 0)
    e:SetPoint("BOTTOMRIGHT", -6, 0)
    UI.RegisterFont(e, 12)
    e:SetTextColor(unpack(C.text))
    e:SetAutoFocus(false)
    e:SetMaxLetters(300)
    for _, key in ipairs({ "OnEnterPressed", "OnEscapePressed", "OnTabPressed" }) do
        e:SetScript(key, function(self) self:ClearFocus() end)
    end
    e:SetScript("OnTextChanged", function(self, user)
        if user then holder.dirty = true end
        if onType then onType(self:GetText()) end
    end)
    e:SetScript("OnEditFocusLost", function(self)
        if holder.dirty then
            holder.dirty = false
            onCommit(ns.Trim(self:GetText()))
        end
    end)
    holder.edit = e
    function holder:Set(t)
        if e:HasFocus() then return end -- being typed in
        if e:GetText() ~= (t or "") then e:SetText(t or "") e:SetCursorPosition(0) end
        self.dirty = false
        if onType then onType(e:GetText()) end
    end
    return holder
end

local function number(parent, width, onCommit)
    local box = UI.NumberBox(parent, width, function() end)
    box.edit:HookScript("OnTextChanged", function(_, user) if user then box.dirty = true end end)
    box.edit:SetScript("OnEditFocusLost", function()
        if box.dirty then
            box.dirty = false
            onCommit(box:GetValue())
        end
    end)
    function box:Set(v)
        if self.edit:HasFocus() then return end
        self:SetValue(v or 0)
        self.dirty = false
    end
    return box
end

-- First press asks, second does it.
local function confirmButton(parent, text, width, fn)
    local b = UI.Button(parent, text, width, 24, "ghost")
    b:SetScript("OnClick", function(self)
        if self.armed then
            self.armed = nil
            self:SetText(text)
            return fn()
        end
        self.armed = true
        self:SetText("Click to confirm")
        C_Timer.After(4, function() if self.armed then self.armed = nil self:SetText(text) end end)
    end)
    return b
end

local function coloredName(id)
    local e = MR.ItemEntry(id)
    local _, _, _, hex = MR.QualityColor(e.quality)
    return (hex or "|cffffffff") .. (e.name or ("Item " .. id)) .. "|r", e
end

local function itemTip(id, row)
    GameTooltip:SetOwner(row, "ANCHOR_CURSOR_RIGHT", 16, -8)
    pcall(GameTooltip.SetItemByID, GameTooltip, id)
end

local function plural(n, one) return MR.Commas(n) .. " " .. one .. (n == 1 and "" or "s") end

local function priceHelp()
    local t = { "An amount like 12g 50s, or a price from this list, with + - * / and %:\n" }
    for _, s in ipairs(Price.LIST) do t[#t + 1] = "|cffffd100" .. s[1] .. "|r  " .. s[2] end
    t[#t + 1] = "\nFunctions: min, max, first (the first one known), avg, round, roundup, rounddown, check, ifgt, ifgte, iflt, iflte, ifeq."
    t[#t + 1] = "\nExample: max(70% avg7, 120% vendorsell)\nTradeSkillMaster's dbmarket, dbminbuyout, dbrecent, dbhistorical, crafting, vendorsell and avgbuy work too."
    return table.concat(t, "\n")
end

local FILTER_HELP = "Items that fit are in this group by themselves. Conditions with commas between, all must hold:\n\n"
    .. "|cffffd100class:|r trade goods\n|cffffd100type:|r cloth\n|cffffd100name:|r scroll\n|cffffd100craftable|r\n|cffffd100not|r name: scroll\n"
    .. "|cffffd100quality >= 2|r, |cffffd100reqlevel < 30|r, |cffffd100dbminbuyout < vendorsell|r (any price from the Post page's list)\n\n"
    .. "Items put in a group by hand stay there, whatever the filters say. Subgroups are asked before their parent."

---------------------------------------------------------------------------
-- Run
---------------------------------------------------------------------------
local STATUS = {
    wait = { "waiting", C.muted }, check = { "checking price", C.muted }, ready = { "ready", C.accent },
    busy = { "sent...", C.accent }, confirm = { "confirm", C.accent }, done = { "done", C.good },
    skip = { "left alone", C.muted }, fail = { "didn't work", { 0.9, 0.33, 0.29, 1 } }, plan = { "would do", C.accent },
}
local SHOW_ORDER = { confirm = 1, busy = 1, ready = 2, plan = 2, check = 3, wait = 4, fail = 5, done = 6, skip = 7 }

local function runView(parent)
    local view = CreateFrame("Frame", nil, parent)
    view:SetAllPoints()

    local prev
    for _, o in ipairs({
        { "doCancel", "Cancel", "Cancel auctions the cancel rules don't want to keep: undercut ones, or ones that could now ask more." },
        { "doPost", "Post", "Post what is in your bags, by the post rules." },
        { "doBuy", "Buy", "Buy what is listed under the buy rules' maximum price." },
    }) do
        local c = UI.Check(view, o[2], function() return ns.Get(o[1]) end, function(v) ns.Set(o[1], v) end, o[3])
        c:SetWidth(84 * K())
        if prev then c:SetPoint("LEFT", prev, "RIGHT", 4, 0) else c:SetPoint("TOPLEFT", 2, -2) end
        prev = c
    end
    local skipped = UI.Check(view, "Show items left alone", function() return ns.Get("showSkipped") end,
        function(v) ns.Set("showSkipped", v) end, "Also list the items the rules do nothing with, and why.")
    skipped:SetWidth(190 * K())
    skipped:SetPoint("LEFT", prev, "RIGHT", 16, 0)

    local go = UI.Button(view, "Start", 420, 34, "primary")
    go:SetPoint("TOPLEFT", 0, -32)
    go:SetScript("OnClick", function() Engine:Go() end)
    tip(go, "Do next", "Each press does one thing: the game takes one post, cancel or purchase per click or key press.\n\nA key for it: Key Bindings > AMT Automations. Or a macro: /click AMTAutomationsGoButton")
    local stop = UI.Button(view, "Stop", 80, 34)
    stop:SetPoint("LEFT", go, "RIGHT", 8, 0)
    stop:SetScript("OnClick", function() Engine:Stop() end)
    local preview = UI.Button(view, "Preview", 90, 34)
    preview:SetPoint("LEFT", stop, "RIGHT", 8, 0)
    preview:SetScript("OnClick", function() Engine:Preview() end)
    tip(preview, "Preview", "What the rules would do with the prices you have saved. Works anywhere, does nothing.")
    view.go, view.stop, view.preview = go, stop, preview

    local status = UI.Text(view, 12, C.text2)
    status:SetPoint("TOPLEFT", go, "BOTTOMLEFT", 2, -8)
    status:SetPoint("RIGHT", view, "RIGHT", -4, 0)
    view.status = status

    local list = UI.List(view, {
        rowHeight = 28,
        linkOf = function(r) return r.id end,
        createRow = function(row)
            row.icon = UI.Icon(row, 20)
            row.icon:SetPoint("LEFT", 6, 0)
            row.state = UI.Text(row, 11, C.muted, "RIGHT")
            row.view = UI.Button(row, "View", 52, 22)
            row.view:SetPoint("RIGHT", -6, 0)
            row.view:SetScript("OnClick", function() if row.item then MR.MainFrame:ShowItem(row.item.id) end end)
            tip(row.view, "View", "Opens the item in Browse: everything listed, and its price history. This list stays as it is; come back to the Automations tab to go on.")
            row.state:SetPoint("RIGHT", row.view, "LEFT", -8, 0)
            row.state:SetWidth(96 * K())
            row.name = UI.Text(row, 12, C.text)
            row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
            row.name:SetWidth(210)
            row.act = UI.Text(row, 12, C.text2)
            row.act:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
            row.act:SetWidth(230)
            row.why = UI.Text(row, 11, C.muted)
            row.why:SetPoint("LEFT", row.act, "RIGHT", 8, 0)
            row.why:SetPoint("RIGHT", row.state, "LEFT", -8, 0)
        end,
        updateRow = function(row, r)
            local name, e = coloredName(r.id)
            row.icon:Set(e.texture or MR.ItemIcon(r.id), e.quality)
            row.name:SetText(name)
            local act = KIND[r.kind]
            if r.qty then act = act .. " " .. MR.Commas(r.qty) end
            if r.price and r.status ~= "skip" then act = act .. " at " .. MR.Money(r.price, true) end
            if r.kind == "post" and (r.count or 0) > 1 and r.status ~= "done" then act = act .. " in " .. r.count end
            row.act:SetText(act)
            row.why:SetText(r.reason or "")
            local s = STATUS[r.status]
            row.state:SetText(s[1])
            row.state:SetTextColor(unpack(s[2]))
        end,
        onClick = function(r, button)
            if button == "RightButton" then Engine:LeaveOut(r) end
        end,
        onEnter = function(r, row)
            itemTip(r.id, row)
            local g = Groups:Of(r.id)
            GameTooltip:AddLine(" ")
            if g then GameTooltip:AddLine("Group: " .. Groups:Path(g), 0.8, 0.8, 0.8) end
            if r.reason then GameTooltip:AddLine(r.reason, 1, 1, 1, true) end
            local who, at = ns.Sellers:Cheapest(r.id)
            if who then GameTooltip:AddLine("Cheapest other seller at " .. MR.Money(at) .. ": " .. who, 0.8, 0.8, 0.8, true) end
            if Engine:CanLeaveOut(r) then GameTooltip:AddLine("Right-click: leave it out of this run", 0.6, 0.6, 0.6) end
            GameTooltip:Show()
        end,
    })
    list:SetPoint("TOPLEFT", status, "BOTTOMLEFT", -2, -8)
    list:SetPoint("BOTTOMRIGHT")
    list.empty:SetWidth(460)
    view.list = list

    -- Deposits that the cancels still to do would lose.
    local function deposits()
        local sum = 0
        for _, r in ipairs(Engine.rows) do
            if r.kind == "cancel" and (r.status == "ready" or r.status == "plan") then sum = sum + (r.deposit or 0) end
        end
        return sum > 0 and " (loses " .. MR.Money(sum) .. " in deposits)" or ""
    end
    local function statusText()
        local c = Engine:Counts()
        local parts = {}
        local function add(n, what) if n > 0 then parts[#parts + 1] = MR.Commas(n) .. " " .. what end end
        if Engine.state == "preview" then
            if c.plan == 0 then return "Nothing to do with the prices you have saved." end
            add(c.cancel, "to cancel" .. deposits()) add(c.post, "to post") add(c.buy, "to buy")
            return "With saved prices: " .. table.concat(parts, ", ") .. ". The real run looks every price up first."
        end
        add(c.ready, "ready" .. deposits()) add(c.wait, "to check") add(c.done, "done") add(c.fail, "didn't work") add(c.skip, "left alone")
        if Engine.spent > 0 then parts[#parts + 1] = "spent " .. MR.Money(Engine.spent) end
        if (Engine.lost or 0) > 0 then parts[#parts + 1] = "lost " .. MR.Money(Engine.lost) .. " in deposits" end
        if Engine.state == "done" and c.ready == 0 then
            local s = "Finished: " .. (#parts > 0 and table.concat(parts, ", ") or "nothing to do")
            if (Engine.cancelled or 0) > 0 then s = s .. ". Cancelled items are in your mailbox: collect them and press Start to post them again" end
            return s .. "."
        end
        return table.concat(parts, "  -  ")
    end

    function view:Button()
        local text, on = Engine:GoText()
        go:SetText(text)
        if go:IsEnabled() ~= on then go:SetEnabled(on) end
    end

    function view:Refresh()
        skipped:Refresh()
        self:Button()
        stop:SetEnabled(Engine:Active())
        preview:SetEnabled(not Engine:Active())
        status:SetText(statusText())
        local data, hidden = {}, 0
        for _, r in ipairs(Engine.rows) do
            if r.status ~= "skip" or ns.Get("showSkipped") then data[#data + 1] = r else hidden = hidden + 1 end
        end
        table.sort(data, function(a, b)
            local x, y = SHOW_ORDER[a.status], SHOW_ORDER[b.status]
            if x ~= y then return x < y end
            return Engine.Before(a, b)
        end)
        if Groups:Count() == 0 then
            list.empty:SetText("No groups yet.\n\nGo to Groups, make one, put items in it and give it a post, cancel or buy rule. Then come back here: Start checks the prices and lists what to do, and each press of the button does the next thing.")
        elseif hidden > 0 then
            list.empty:SetText("The rules leave all " .. plural(hidden, "item") .. " alone.\n\nTick \"Show items left alone\" to see why.")
        elseif Engine.state == "idle" then
            list.empty:SetText("Press Start at the auction house, or Preview anywhere.")
        elseif Engine.state == "collect" then
            list.empty:SetText("Looking for items...")
        else
            list.empty:SetText("Nothing to do: none of your items are in a group with a rule for it.")
        end
        list:SetData(data)
    end

    -- "One moment" goes away by itself.
    local since = 0
    view:SetScript("OnUpdate", function(_, dt)
        since = since + dt
        if since > 0.2 then since = 0 view:Button() end
    end)
    return view
end

---------------------------------------------------------------------------
-- Groups
---------------------------------------------------------------------------
-- What each rule page asks. kind: price, amount (or share), count (or share), number, choice, check
local PAGES = {
    post = {
        about = "Posts what is in your bags.",
        { "price", "min", "Minimum price", "Never posted for less. What a vendor pays (after the auction house cut) always counts as a minimum too. Blank: only that." },
        { "price", "normal", "Normal price", "Asked when no one else sells it.", needed = true },
        { "price", "max", "Maximum price", "Never posted for more, even if the cheapest listing is far above. Blank: no maximum." },
        { "amount", "undercut", "Undercut by", "How far under the cheapest listing: an amount like 1c, or a share like 2%." },
        { "choice", "below", "Cheapest is under minimum", "What to do when someone sells it for less than your minimum price.",
            { { label = "Don't post", value = "skip" }, { label = "At minimum", value = "min" }, { label = "At normal", value = "normal" } }, 100 },
        { "choice", "own", "You're the cheapest already", "When your own auction is the cheapest (or as cheap as the next seller's) and you have more to post.\n\nSame price: as your other auction.\nUndercut others: as if yours weren't there, under the cheapest other seller.\nDon't post: wait until it sold or someone undercuts you.",
            { { label = "Same price", value = "same" }, { label = "Undercut others", value = "undercut" }, { label = "Don't post", value = "skip" } }, 116 },
        { "choice", "duration", "Duration", "How long the auctions run.", "durations", 84 },
        { "number", "per", "Items per auction", "0 puts everything in one auction. Several smaller auctions take one press each." },
        { "number", "cap", "Listed at most", "Never more of an item than this listed at once. 0: no limit.", beside = 280 },
        { "number", "keep", "Keep in bags", "This many stay in your bags.", beside = 460 },
    },
    cancel = {
        about = "Cancels your auctions so they can be posted again. The deposit is lost, and the items come back by mail.",
        { "check", "undercut", "Cancel when undercut", "When someone sells it for less, and the post rule would go under them. Stays up when the cheapest is under your minimum price." },
        { "amount", "by", "...by at least", "Smaller undercuts are left alone: an amount like 1s, or a share of your auction's price like 2%. Blank: cancel for any undercut, even 1c." },
        { "check", "tied", "...or at the same price", "Also when someone else asks exactly the same as you: of equal prices the newest auction sells first, so yours would wait. Posted again under them. Needs \"Cancel when undercut\" on and \"...by at least\" blank." },
        { "count", "size", "...if they sell at least", "Leaves yours up while only a few are ahead of them: they sell out soon. Counts everything others sell for less than your auction, and at the same price if that is ticked above.\n\nA number like 5, or a share of how many you have listed: with 10 listed, 50% means 5 and 100% means as many as you. Blank: any number." },
        { "amount", "fee", "...if the deposit is at most", "Cancelling loses the auction's deposit. With this it stays up when that costs too much, whichever reason there is to cancel it: a share of what the whole auction asks, like 5%, or an amount like 50s for the whole auction. Stays up too when the deposit isn't known. Blank: cancel whatever it costs.\n\nThe list on Run shows what each one loses." },
        { "check", "higher", "Cancel to ask more", "When the post rule would now ask clearly more than your auction does." },
        { "amount", "higherBy", "...at least this much more", "An amount, or a share of your auction's price like 20%." },
        { "number", "minLeft", "Not in the last (minutes)", "Auctions that end this soon are left alone." },
    },
    buy = {
        about = "Buys what is listed cheaply enough.",
        { "price", "max", "Most to pay for one", "Nothing is ever bought for more. If the price went up by the time you buy, the purchase is dropped and the item looked up again.", needed = true },
        { "number", "stock", "Have this many", "Buys until you have this many in bags, bank and mail. 0: buys everything under the maximum price." },
    },
}

local function rulePage(parent, kind, state, commitAll)
    local spec = PAGES[kind]
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()
    local about = label(page, spec.about, 11, C.muted)
    about:SetPoint("TOPLEFT", 0, -2)

    local mode = UI.Segmented(page, { { label = "From parent", value = "inherit" }, { label = "Own rule", value = "own" }, { label = "Off", value = "off" } },
        function() return state.selected and Groups:Mode(state.selected, kind) end,
        function(v) if state.selected then commitAll() Groups:SetMode(state.selected, kind, v) end end, 110)
    mode:SetPoint("TOPLEFT", 0, -22)
    local from = label(page, "", 11, C.muted)
    from:SetPoint("LEFT", mode, "RIGHT", 12, 0)
    from:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    page.mode, page.from = mode, from

    local body = CreateFrame("Frame", nil, page)
    body:SetPoint("TOPLEFT", 0, -58)
    body:SetPoint("BOTTOMRIGHT")
    -- Over the fields while they aren't this group's own.
    local cover = CreateFrame("Button", nil, page)
    cover:SetAllPoints(body)
    cover:SetFrameLevel((page:GetFrameLevel() or 1) + 20)

    local inputs = {}
    page.inputs = inputs
    local function set(key, v)
        if state.selected and Groups:Mode(state.selected, kind) == "own" then Groups:SetField(state.selected, kind, key, v) end
    end
    local LBL, STEP = 180 * K(), 28 * K()
    local line = -1
    for _, f in ipairs(spec) do
        local how, key, title, help = f[1], f[2], f[3], f[4]
        -- "beside" shares the line of the field before, so the page fits AMT's smallest window.
        if not f.beside then line = line + 1 end
        local x, y = f.beside and f.beside * K() or 0, -line * STEP
        local cap = label(body, title)
        cap:SetPoint("TOPLEFT", x, y - 5)
        UI.HelpTip(cap, title, (how == "price") and function() return help .. "\n\n" .. priceHelp() end or help)
        local w
        if how == "price" or how == "amount" then
            local out = UI.Text(body, 11, C.muted)
            w = field(body, how == "price" and 330 or 110, function(t) set(key, t) end, function(t)
                t = ns.Trim(t)
                local err = t ~= "" and not (how == "amount" and t:match("^%d+%.?%d*%s*%%$")) and Price.Error(t)
                if t == "" then
                    out:SetText(f.needed and (BAD .. "needed: the rule does nothing without it|r") or "")
                elseif err then
                    out:SetText(BAD .. err .. "|r")
                else
                    local id = state.example
                    local v = id and Price.Value(t, id)
                    if how == "amount" and t:find("^%d+%.?%d*%s*%%$") then
                        out:SetText("")
                    elseif not id then
                        out:SetText("")
                    elseif v then
                        out:SetText("= " .. MR.Money(math.floor(v + 0.5)) .. " for " .. ns.ItemName(id))
                    else
                        out:SetText("not known yet for " .. ns.ItemName(id))
                    end
                end
            end)
            w.out = out
            out:SetPoint("LEFT", w, "RIGHT", 10, 0)
            out:SetPoint("RIGHT", body, "RIGHT", 0, 0)
            function w:Put(v) self:Set(v) end
        elseif how == "count" then
            local out = UI.Text(body, 11, C.muted)
            w = field(body, 110, function(t) set(key, t) end, function(t)
                out:SetText(ns.Trim(t) ~= "" and not ns.Decide.Size(t) and (BAD .. "a number like 5, or a share like 50%|r") or "")
            end)
            w.out = out
            out:SetPoint("LEFT", w, "RIGHT", 10, 0)
            out:SetPoint("RIGHT", body, "RIGHT", 0, 0)
            function w:Put(v) self:Set(v) end
        elseif how == "number" then
            w = number(body, 70, function(v) set(key, v) end)
            function w:Put(v) self:Set(v) end
        elseif how == "check" then
            local value = false
            w = UI.Check(body, "", function() return value end, function(v) value = v set(key, v) end)
            w:SetWidth(30)
            function w:Put(v) value = v and true or false self:Refresh() end
        else
            local value
            local opts = f[5]
            if opts == "durations" then
                opts = {}
                for d = 1, 3 do opts[d] = { label = MR.Trade.DurationLabel(d), value = d } end
            end
            w = UI.Segmented(body, opts, function() return value end, function(v) value = v set(key, v) end, f[6] * K())
            function w:Put(v) value = v self:Refresh() end
        end
        w:SetPoint("TOPLEFT", f.beside and x + 110 * K() or LBL, y)
        inputs[key] = w
    end

    function page:Commit()
        for _, w in pairs(inputs) do if w.edit then w.edit:ClearFocus() end end
    end

    function page:Refresh()
        local id = state.selected
        local g = id and Groups:Get(id)
        if not g then return end
        local how = Groups:Mode(id, kind)
        local rule, source = Groups:Rule(id, kind)
        mode.buttons[1]:SetText(g.parent and "From parent" or "None")
        mode:Refresh()
        if how == "own" then
            from:SetText("")
        elseif how == "off" then
            from:SetText("Off for this group" .. (g.parent and ", whatever its parent does." or "."))
        elseif rule then
            from:SetText("Uses the rule of " .. Groups:Path(source) .. ". Own rule starts with a copy of it.")
        elseif source then
            from:SetText("Turned off in " .. Groups:Path(source) .. ".")
        else
            from:SetText("No rule: press Own rule to make one.")
        end
        body:SetShown(rule ~= nil)
        body:SetAlpha(how == "own" and 1 or 0.45)
        cover:SetShown(rule ~= nil and how ~= "own")
        if rule then
            for key, w in pairs(inputs) do
                local v = rule[key]
                if v == nil then v = Groups.RULE[kind][key] end -- a setting newer than the rule
                w:Put(v)
            end
        end
    end
    return page
end

-- Items the filters of a group take now, from everything AMT has saved.
-- done(ids, more) is called later; a newer call replaces an older one.
local MATCH_KEEP = 200
local function findMatches(state, group, done)
    local token = {}
    state.matching = token
    local g = Groups:Get(group)
    if not g or ns.Trim(g.filter) == "" or Price.FilterError(g.filter) then return done({}, 0) end
    local ids, out, total, i = {}, {}, 0, 0
    for id in pairs(MR.market and MR.market.items or {}) do if type(id) == "number" then ids[#ids + 1] = id end end
    local clock = debugprofilestop or function() return GetTime() * 1000 end
    local function step()
        if state.matching ~= token then return end
        local start = clock()
        while i < #ids and clock() - start < Engine.FRAME_MS do
            i = i + 1
            local of, how = Groups:Of(ids[i])
            if how == "filter" and of == group then
                total = total + 1
                if #out < MATCH_KEEP then out[#out + 1] = ids[i] end
            end
        end
        if i < #ids then return C_Timer.After(0, step) end
        table.sort(out, function(a, b) return (DB:Name(a) or "~") < (DB:Name(b) or "~") end)
        done(out, total)
    end
    C_Timer.After(0, step)
end

local function itemsPage(parent, state, say)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()
    local LBL = 60 * K()

    local addCap = label(page, "Add")
    addCap:SetPoint("TOPLEFT", 0, -6)
    local addHolder, addBox = UI.EditBox(page, 330, 24, "Shift-click an item, or type its name or ID")
    addHolder:SetPoint("TOPLEFT", LBL, 0)
    addBox:SetMaxLetters(4000) -- pasted lists
    tip(addBox, "Add items", "An item link (Shift-click), a name, an ID, or a TradeSkillMaster list like i:2589,i:2592.")
    local addBtn = UI.Button(page, "Add", 54, 24)
    addBtn:SetPoint("LEFT", addHolder, "RIGHT", 6, 0)
    local bagBtn = UI.Button(page, "From bags...", 110, 24, "toggle")
    bagBtn:SetPoint("LEFT", addBtn, "RIGHT", 6, 0)
    page.addBox, page.addBtn, page.bagBtn = addBox, addBtn, bagBtn

    local filterCap = label(page, "Filter")
    filterCap:SetPoint("TOPLEFT", 0, -6 - 32 * K())
    UI.HelpTip(filterCap, "Filter", FILTER_HELP)
    local info = UI.Text(page, 11, C.muted)
    local filter = field(page, 330, function(t)
        if state.selected then Groups:SetFilter(state.selected, t) end
    end, function(t)
        local err = ns.Trim(t) ~= "" and Price.FilterError(t)
        if err then info:SetText(BAD .. err .. "|r")
        elseif ns.Trim(t) == "" then info:SetText("adds items by itself, like  type: cloth, quality >= 2")
        else info:SetText(page.matchText or "") end
    end)
    filter:SetPoint("TOPLEFT", LBL, -32 * K())
    tip(filter.edit, "Filter", FILTER_HELP)
    info:SetPoint("LEFT", filter, "RIGHT", 10, 0)
    info:SetPoint("RIGHT", page, "RIGHT")
    page.filter, page.info = filter, info

    local function add(ids)
        local n, moved = 0, 0
        for _, id in ipairs(ids) do
            local was, how = Groups:Of(id)
            if not (was == state.selected and how == "hand") then
                if was and how == "hand" then moved = moved + 1 end
                Groups:Assign(id, state.selected, true)
                n = n + 1
            end
        end
        Groups:Changed()
        say(n == 0 and "Already in this group." or ("Added " .. (n == 1 and ns.ItemName(ids[1]) or plural(n, "item"))
            .. (moved > 0 and (" (" .. moved .. " from another group)") or "") .. "."), n > 0)
    end
    local function addText(text)
        if not state.selected or ns.Trim(text) == "" then return end
        local ids, why = Groups:ReadItems(text)
        if not ids then return say(why) end
        addBox:SetText("")
        add(ids)
    end
    page.AddText = addText
    addBtn:SetScript("OnClick", function() addText(addBox:GetText()) addBox:ClearFocus() end)
    addBox:SetScript("OnEnterPressed", function(e) addText(e:GetText()) end)
    local function onInsertLink(link)
        if addBox:HasFocus() and type(link) == "string" and MR.ItemID(link) then addText(link) end
    end
    if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", onInsertLink) end
    if ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", onInsertLink) end
    bagBtn:SetScript("OnClick", function()
        state.picking = not state.picking
        page:Refresh()
    end)

    local list = UI.List(page, {
        rowHeight = 24,
        linkOf = function(it) return it.id end,
        createRow = function(row)
            row.icon = UI.Icon(row, 18)
            row.icon:SetPoint("LEFT", 4, 0)
            row.note = UI.Text(row, 11, C.muted, "RIGHT")
            row.note:SetPoint("RIGHT", -30, 0)
            row.note:SetWidth(300)
            row.name = UI.Text(row, 12, C.text)
            row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
            row.name:SetPoint("RIGHT", row.note, "LEFT", -8, 0)
            row.remove = CreateFrame("Button", nil, row)
            row.remove:SetSize(20, 20)
            row.remove:SetPoint("RIGHT", -4, 0)
            row.remove.t = UI.Text(row.remove, 14, C.muted, "CENTER")
            row.remove.t:SetPoint("CENTER")
            row.remove.t:SetText("x")
            row.remove:SetScript("OnClick", function() if row.item then Groups:Assign(row.item.id, nil) end end)
        end,
        updateRow = function(row, it)
            local name, e = coloredName(it.id)
            row.icon:Set(e.texture or MR.ItemIcon(it.id), e.quality)
            row.name:SetText(name)
            row.remove:SetShown(it.how == "hand")
            if it.how == "bag" then
                local g = Groups:Of(it.id)
                row.note:SetText(it.n .. " in your bags" .. (g and ("  -  in " .. Groups:Path(g)) or ""))
            else
                local st = DB:Stats(it.id)
                row.note:SetText((it.how == "filter" and "by the filter  -  " or "")
                    .. (st and st.avg7 and ("7 days: " .. MR.Money(st.avg7, true)) or "no price yet"))
            end
        end,
        onClick = function(it) if it.how == "bag" and state.selected then add({ it.id }) end end,
        onEnter = function(it, row)
            itemTip(it.id, row)
            if it.how == "bag" then GameTooltip:AddLine("Click to put it in this group", 0.6, 0.6, 0.6) end
            GameTooltip:Show()
        end,
    })
    list:SetPoint("TOPLEFT", 0, -72 * K())
    list:SetPoint("BOTTOMRIGHT")
    list.empty:SetWidth(380)
    page.list = list

    local function bagItems()
        local out, byID = {}, {}
        for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
            for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
                local i = C_Container.GetContainerItemInfo(bag, slot)
                if i and i.itemID and not i.isBound then
                    local e = byID[i.itemID]
                    if not e then
                        e = { id = i.itemID, how = "bag", n = 0 }
                        byID[i.itemID] = e
                        out[#out + 1] = e
                    end
                    e.n = e.n + (i.stackCount or 1)
                end
            end
        end
        -- Those without a group first.
        table.sort(out, function(a, b)
            local x, y = Groups:Of(a.id) and 1 or 0, Groups:Of(b.id) and 1 or 0
            if x ~= y then return x < y end
            return (DB:Name(a.id) or "~") < (DB:Name(b.id) or "~")
        end)
        return out
    end

    function page:Commit() filter.edit:ClearFocus() end

    local function show(matches)
        if state.picking then
            list.empty:SetText("Nothing in your bags that can be sold.")
            return list:SetData(bagItems())
        end
        local data = {}
        for _, id in ipairs(Groups:Items(state.selected)) do data[#data + 1] = { id = id, how = "hand" } end
        table.sort(data, function(a, b) return (DB:Name(a.id) or "~") < (DB:Name(b.id) or "~") end)
        for _, id in ipairs(matches or {}) do data[#data + 1] = { id = id, how = "filter" } end
        list.empty:SetText("No items yet. Add them above, or write a filter that picks them.")
        list:SetData(data)
    end

    function page:Refresh()
        local g = state.selected and Groups:Get(state.selected)
        if not g then return end
        bagBtn:SetActive(state.picking)
        bagBtn:SetText(state.picking and "Done adding" or "From bags...")
        -- Not again for a change that can't matter: the list would flicker.
        self.matchText = self.matchText or ""
        filter:Set(g.filter or "")
        show(self.matches)
        local group = state.selected
        findMatches(state, group, function(ids, total)
            if state.selected ~= group then return end
            self.matches = ids
            self.matchText = "takes " .. plural(total, "item") .. " AMT has prices for"
                .. (total > #ids and (" (first " .. #ids .. " shown)") or "")
            if not filter.edit:HasFocus() then filter:Set(Groups:Get(group).filter or "") end
            show(ids)
        end)
    end
    function page:Clear() self.matches, self.matchText = nil, nil end
    return page
end

local function groupsView(parent)
    local view = CreateFrame("Frame", nil, parent)
    view:SetAllPoints()
    local state = { page = "items" }
    view.state = state

    local left = UI.Panel(view, C.panel)
    left:SetPoint("TOPLEFT")
    left:SetPoint("BOTTOMLEFT")
    left:SetWidth(250)
    local title = label(left, "Your groups", 13, C.text)
    title:SetPoint("TOPLEFT", 12, -10)
    local hint = UI.Text(left, 10, C.muted, "RIGHT")
    hint:SetPoint("TOPRIGHT", -12, -12)
    hint:SetPoint("LEFT", title, "RIGHT", 8, 0)
    hint:SetText("drag to reorder")

    local drag -- { id, node, where } while a group is dragged
    local dragStart, dragStop -- below
    local tree = UI.List(left, {
        rowHeight = 32,
        createRow = function(row)
            row.name = UI.Text(row, 12, C.text)
            row.sub = UI.Text(row, 10, C.muted)
            row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -2)
            row.sub:SetPoint("RIGHT", row, "RIGHT", -4, 0)
            row:RegisterForDrag("LeftButton")
            row:SetScript("OnDragStart", function(self) if self.item then dragStart(self.item.id) end end)
            row:SetScript("OnDragStop", function() dragStop(true) end)
        end,
        updateRow = function(row, node)
            local g = Groups:Get(node.id)
            row:SetAlpha(drag and drag.id == node.id and 0.4 or 1)
            row.name:ClearAllPoints()
            row.name:SetPoint("TOPLEFT", 10 + node.depth * 14, -4)
            row.name:SetPoint("RIGHT", row, "RIGHT", -4, 0)
            row.name:SetText(g and g.name or "?")
            local n = #Groups:Items(node.id)
            local parts = { plural(n, "item") .. (ns.Trim(g and g.filter) ~= "" and " + filter" or "") }
            local rules = {}
            for _, kind in ipairs(Groups.KINDS) do if Groups:Rule(node.id, kind) then rules[#rules + 1] = kind end end
            parts[#parts + 1] = #rules > 0 and table.concat(rules, ", ") or "no rules"
            row.sub:SetText(table.concat(parts, "  -  "))
        end,
        isSelected = function(node) return node.id == state.selected end,
        onClick = function(node)
            if state.moving then return view:MoveTo(node.id) end
            view:Select(node.id)
        end,
    })
    tree:SetPoint("TOPLEFT", 0, -34)
    tree:SetPoint("BOTTOMRIGHT", left, "BOTTOMRIGHT", -1, 72)
    tree.empty:SetWidth(220)
    tree.empty:SetText("No groups yet.\n\nA group is a set of items with rules for posting, cancelling and buying them. Groups inside a group use its rules unless they have their own.")
    view.tree = tree

    -- Dragging a group: a line shows where it lands, a box that it goes inside.
    local mark = CreateFrame("Frame", nil, tree)
    mark:SetFrameLevel(tree:GetFrameLevel() + 10)
    local r, g, b = unpack(C.accent)
    mark.fill = UI.Tex(mark, { r, g, b, 0.25 })
    mark.fill:SetAllPoints()
    mark.line = UI.Tex(mark, { r, g, b, 1 })
    mark.line:SetAllPoints()
    mark:Hide()

    -- Where it would land: node, where, row number, how far down that row the line is.
    local function dropAt()
        local scale, left_, top = tree:GetEffectiveScale(), tree:GetLeft(), tree:GetTop()
        if not left_ or not top then return end
        local x, y = GetCursorPosition()
        x, y = x / scale - left_, (top - y / scale) / tree.rowHeight
        local visible = tree:Visible()
        if x < 0 or x > tree:GetWidth() or y < -1 or y > visible + 1 then return end
        y = math.max(0, math.min(y, visible - 0.01))
        local row = math.floor(y) + 1
        local at, part = row + tree.offset, y % 1
        local node, where = tree.data[at], "into"
        if not node then
            -- Under the last one: to the end, at the top level.
            for _, n in ipairs(tree.data) do if n.depth == 0 then node = n end end
            row, where, part = #tree.data - tree.offset, "after", 1
        elseif part < 0.3 then
            where, part = "before", 0
        elseif part > 0.7 then
            where, part = "after", 1
            -- Between a group and its first subgroup: that is inside it.
            local nxt = tree.data[at + 1]
            if nxt and nxt.depth > node.depth then node, where = nxt, "before" end
        end
        if not node or Groups:IsInside(node.id, drag.id) then return end
        return node, where, row, part
    end

    local WHERE = { before = "before ", after = "after ", into = "into " }
    local function dragMove()
        local node, where, row, part = dropAt()
        drag.node, drag.where = node, where
        mark:SetShown(node ~= nil)
        if node then
            local h, into = tree.rowHeight, where == "into"
            mark.fill:SetShown(into)
            mark.line:SetShown(not into)
            mark:ClearAllPoints()
            mark:SetPoint("TOPLEFT", into and 0 or 10 + node.depth * 14, -(row - 1) * h - (into and 0 or part * h - 1))
            mark:SetPoint("RIGHT", tree, "RIGHT", -12, 0)
            mark:SetHeight(into and h or 2)
        end
        local target = node and Groups:Get(node.id)
        local text = target and "Goes " .. WHERE[where] .. target.name or "Drop it on the list to move it"
        if drag.text ~= text then
            drag.text = text
            GameTooltip:SetOwner(tree, "ANCHOR_CURSOR_RIGHT", 16, -8)
            GameTooltip:AddLine((Groups:Get(drag.id) or {}).name or "?")
            GameTooltip:AddLine(text, 1, 1, 1)
            GameTooltip:Show()
        end
    end

    -- Held at the upper or lower edge, a long list scrolls.
    local function dragScroll(dt)
        drag.since = (drag.since or 0) + dt
        if drag.since < 0.15 then return end
        drag.since = 0
        local _, y = GetCursorPosition()
        local top = tree:GetTop()
        if not top then return end
        y = top - y / tree:GetEffectiveScale()
        local step = y < 6 and -1 or y > tree:GetHeight() - 6 and 1 or 0
        local _, most = tree.bar:GetMinMaxValues()
        local to = math.max(0, math.min(most, tree.offset + step))
        if to ~= tree.offset then tree.bar:SetValue(to) end
    end

    function dragStop(drop)
        local d = drag
        if not d then return end
        drag = nil
        tree:SetScript("OnUpdate", nil)
        mark:Hide()
        GameTooltip:Hide()
        tree:Render()
        if drop and d.node then Groups:Place(d.id, d.node.id, d.where) end
    end
    function dragStart(id)
        view:StartDrag()
        drag = { id = id }
        tree:Render()
        tree:SetScript("OnUpdate", function(_, dt)
            -- In case the row never hears of the button being let go.
            if not IsMouseButtonDown("LeftButton") then return dragStop(true) end
            dragScroll(dt)
            dragMove()
        end)
        dragMove()
    end
    tree:HookScript("OnHide", function() dragStop(false) end)

    local newBtn = UI.Button(left, "New group", 112, 24, "primary")
    newBtn:SetPoint("BOTTOMLEFT", 10, 40)
    local subBtn = UI.Button(left, "New subgroup", 112, 24)
    subBtn:SetPoint("LEFT", newBtn, "RIGHT", 6, 0)
    local importBtn = UI.Button(left, "Import AMT's posting rules", 230, 24, "ghost")
    importBtn:SetPoint("BOTTOMLEFT", 10, 10)
    tip(importBtn, "Import", "Makes a group of each of your posting rules in Advanced Market Tool, with its items. AMT's own rules stay as they are.")
    view.newBtn, view.subBtn, view.importBtn = newBtn, subBtn, importBtn

    local right = UI.Panel(view, C.panel)
    right:SetPoint("TOPLEFT", left, "TOPRIGHT", 12, 0)
    right:SetPoint("BOTTOMRIGHT")
    local form = CreateFrame("Frame", nil, right)
    form:SetPoint("TOPLEFT", 12, -10)
    form:SetPoint("BOTTOMRIGHT", -12, 10)
    local none = UI.Text(right, 12, C.muted, "CENTER")
    none:SetPoint("CENTER")
    none:SetWidth(360)
    none:SetWordWrap(true)
    none:SetText("Pick a group on the left, or make one.")
    view.form = form

    local message = UI.Text(form, 11, C.muted)
    message:SetPoint("BOTTOMLEFT", 0, 6)
    message:SetPoint("RIGHT", form, "RIGHT", -240, 0)
    view.message = message
    local function say(text, good)
        message:SetText(text or "")
        message:SetTextColor(unpack(good and C.good or C.muted))
    end

    local nameBox = field(form, 240, function(t)
        if state.selected and t ~= "" then Groups:Rename(state.selected, t) else view:Refresh() end
    end)
    nameBox:SetPoint("TOPLEFT")
    nameBox.edit:SetMaxLetters(40)
    view.nameBox = nameBox
    local path = label(form, "", 11, C.muted)
    path:SetPoint("LEFT", nameBox, "RIGHT", 10, 0)
    path:SetPoint("RIGHT", form, "RIGHT")

    local pages = {}
    view.pages = pages
    local function commitAll()
        nameBox.edit:ClearFocus()
        for _, p in pairs(pages) do p:Commit() end
    end
    local tabs = UI.Segmented(form, { { label = "Items", value = "items" }, { label = "Post", value = "post" }, { label = "Cancel", value = "cancel" }, { label = "Buy", value = "buy" } },
        function() return state.page end,
        function(v) commitAll() state.page = v say("") view:Refresh() end, 90)
    tabs:SetPoint("TOPLEFT", 0, -34)
    view.tabs = tabs
    local area = CreateFrame("Frame", nil, form)
    area:SetPoint("TOPLEFT", 0, -70)
    area:SetPoint("BOTTOMRIGHT", 0, 34)
    pages.items = itemsPage(area, state, say)
    for _, kind in ipairs(Groups.KINDS) do pages[kind] = rulePage(area, kind, state, commitAll) end

    local delBtn = confirmButton(form, "Delete group", 116, function()
        if not state.selected then return end
        local parentID = Groups:Get(state.selected).parent
        Groups:Delete(state.selected)
        state.selected = nil
        view:Select(parentID)
    end)
    delBtn:SetPoint("BOTTOMRIGHT")
    tip(delBtn, "Delete group", "Its subgroups go too. The items themselves are only taken out of the group.")
    local moveBtn = UI.Button(form, "Move...", 110, 24, "ghost")
    moveBtn:SetPoint("RIGHT", delBtn, "LEFT", -6, 0)
    view.delBtn, view.moveBtn = delBtn, moveBtn

    -- Move: the next click in the tree says where to; the button itself means the top.
    moveBtn:SetScript("OnClick", function()
        if not state.selected then return end
        if state.moving then return view:MoveTo(nil) end
        state.moving = true
        moveBtn:SetText("To top level")
        say("Click the group it should go into, or \"To top level\".")
    end)
    local function stopMoving()
        state.moving = nil
        moveBtn:SetText("Move...")
    end
    function view:MoveTo(target)
        stopMoving()
        if target == state.selected then return say("") end
        if Groups:Move(state.selected, target) == false then
            say("A group can't go into itself or its own subgroups.")
        else
            say("Moved.", true)
        end
    end

    function view:StartDrag()
        commitAll()
        stopMoving()
        say("")
    end
    function view:Select(id)
        commitAll() -- what was being typed belongs to the group before
        stopMoving()
        state.selected, state.picking = id, nil
        pages.items:Clear()
        say("")
        self:Refresh()
    end
    local function make(parentID)
        commitAll()
        local id = Groups:New(parentID and "New subgroup" or "New group", parentID)
        view:Select(id)
        nameBox.edit:SetFocus()
        nameBox.edit:HighlightText()
    end
    newBtn:SetScript("OnClick", function() make(nil) end)
    subBtn:SetScript("OnClick", function() if state.selected then make(state.selected) end end)
    importBtn:SetScript("OnClick", function()
        local made, added = Groups:ImportAMT()
        if made == 0 then return ns.Print("Advanced Market Tool has no posting rules to import (My Bags > Posting rules).") end
        ns.Print("Made " .. plural(made, "group") .. " with " .. plural(added, "item") .. " from Advanced Market Tool's posting rules.")
    end)

    -- An item to show prices for: one of this group's, or its subgroups'.
    local function example()
        for _, node in ipairs(Groups:Tree()) do
            if Groups:IsInside(node.id, state.selected) then
                local id = Groups:Items(node.id)[1]
                if id then return id end
            end
        end
        return pages.items.matches and pages.items.matches[1]
    end

    function view:Refresh()
        if state.selected and not Groups:Get(state.selected) then state.selected = nil end
        local nodes = Groups:Tree()
        if not state.selected and nodes[1] then state.selected = nodes[1].id end
        tree:SetData(nodes)
        local g = state.selected and Groups:Get(state.selected)
        subBtn:SetEnabled(g ~= nil)
        form:SetShown(g ~= nil)
        none:SetShown(g == nil)
        if not g then return end
        nameBox:Set(g.name)
        path:SetText(g.parent and ("in " .. Groups:Path(g.parent)) or "")
        state.example = example()
        tabs:Refresh()
        for key, p in pairs(pages) do p:SetShown(key == state.page) end
        pages[state.page]:Refresh()
    end
    return view
end

---------------------------------------------------------------------------
-- History
---------------------------------------------------------------------------
local function historyView(parent)
    local view = CreateFrame("Frame", nil, parent)
    view:SetAllPoints()
    local sum = UI.Text(view, 12, C.text2)
    sum:SetPoint("TOPLEFT", 2, -4)
    sum:SetPoint("RIGHT", view, "RIGHT", -4, 0)
    view.sum = sum
    local DONE = { post = "Posted", cancel = "Cancelled", buy = "Bought", vendor = "Sold to a merchant:" }
    local list = UI.List(view, {
        rowHeight = 24,
        linkOf = function(e) return e.id end,
        createRow = function(row)
            row.icon = UI.Icon(row, 18)
            row.icon:SetPoint("LEFT", 4, 0)
            row.when = UI.Text(row, 11, C.muted, "RIGHT")
            row.when:SetPoint("RIGHT", -8, 0)
            row.when:SetWidth(110)
            row.name = UI.Text(row, 12, C.text)
            row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
            row.name:SetWidth(260)
            row.what = UI.Text(row, 12, C.text2)
            row.what:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
            row.what:SetPoint("RIGHT", row.when, "LEFT", -8, 0)
        end,
        updateRow = function(row, e)
            local name, i = coloredName(e.id)
            row.icon:Set(i.texture or MR.ItemIcon(e.id), i.quality)
            row.name:SetText(name)
            row.what:SetText(string.format("%s %s%s", DONE[e.k] or e.k, MR.Commas(e.q or 1), e.u and (" at " .. MR.Money(math.floor(e.u + 0.5), true)) or ""))
            row.when:SetText(MR.Ago(e.t))
        end,
        onEnter = function(e, row) itemTip(e.id, row) GameTooltip:Show() end,
    })
    list:SetPoint("TOPLEFT", 0, -28 * K())
    list:SetPoint("BOTTOMRIGHT")
    list.empty:SetText("Nothing done yet.")
    view.list = list

    function view:Refresh()
        local data, week = {}, { post = 0, cancel = 0, buy = 0, spent = 0 }
        local log = ns.db.log
        for i = #log, 1, -1 do
            local e = log[i]
            data[#data + 1] = e
            if time() - e.t < 7 * 86400 and week[e.k] then
                week[e.k] = week[e.k] + 1
                if e.k == "buy" then week.spent = week.spent + (e.q or 1) * (e.u or 0) end
            end
        end
        sum:SetText(string.format("Last 7 days: %d posted, %d cancelled, %d bought%s.", week.post, week.cancel, week.buy,
            week.spent > 0 and (" for " .. MR.Money(math.floor(week.spent + 0.5))) or ""))
        list:SetData(data)
    end
    return view
end

---------------------------------------------------------------------------
-- Sellers
---------------------------------------------------------------------------
local function sellersView(parent)
    local Sellers = ns.Sellers
    local view = CreateFrame("Frame", nil, parent)
    view:SetAllPoints()
    local sum = UI.Text(view, 12, C.text2)
    sum:SetPoint("TOPLEFT", 2, -4)
    sum:SetPoint("RIGHT", view, "RIGHT", -4, 0)
    view.sum = sum
    local list = UI.List(view, {
        rowHeight = 24,
        createRow = function(row)
            row.when = UI.Text(row, 11, C.muted, "RIGHT")
            row.who = UI.Button(row, "Who", 48, 20)
            row.who:SetPoint("RIGHT", -6, 0)
            row.who:SetScript("OnClick", function() if row.item then Sellers:Who(row.item.name) end end)
            tip(row.who, "Who", "Looks the player up with /who: level, class, guild and zone, if they are online. The game takes one every few seconds.")
            row.when:SetPoint("RIGHT", row.who, "LEFT", -8, 0)
            row.when:SetWidth(130)
            row.name = UI.Text(row, 12, C.text)
            row.name:SetPoint("LEFT", 8, 0)
            row.name:SetWidth(210)
            row.has = UI.Text(row, 12, C.text2)
            row.has:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
            row.has:SetWidth(230)
            row.what = UI.Text(row, 12, C.text2)
            row.what:SetPoint("LEFT", row.has, "RIGHT", 8, 0)
            row.what:SetPoint("RIGHT", row.when, "LEFT", -8, 0)
        end,
        updateRow = function(row, r)
            row.name:SetText(r.name)
            row.has:SetText(plural(r.items, "item") .. " of yours, " .. (r.n > 0 and MR.Commas(r.n) .. " listed" or "none listed now"))
            local parts = {}
            if r.e.same > 0 then parts[#parts + 1] = "matched you " .. r.e.same .. "x" end
            if r.e.under > 0 then parts[#parts + 1] = "undercut you " .. r.e.under .. "x" end
            row.what:SetText(table.concat(parts, ", "))
            row.when:SetText("seen " .. MR.Ago(r.e.last))
        end,
        onClick = function(r, button) if button == "RightButton" then Sellers:Forget(r.name) end end,
        onEnter = function(r, row)
            GameTooltip:SetOwner(row, "ANCHOR_CURSOR_RIGHT", 16, -8)
            GameTooltip:AddLine(r.name)
            GameTooltip:AddLine("First seen " .. MR.Ago(r.e.first), 0.6, 0.6, 0.6)
            local ids = {}
            for id in pairs(r.e.items) do ids[#ids + 1] = id end
            table.sort(ids, function(a, b)
                local x, y = r.e.items[a], r.e.items[b]
                if x.last ~= y.last then return x.last > y.last end
                return a < b
            end)
            for i, id in ipairs(ids) do
                if i > 15 then GameTooltip:AddLine("and " .. (#ids - 15) .. " more", 0.6, 0.6, 0.6) break end
                local it = r.e.items[id]
                GameTooltip:AddDoubleLine((coloredName(id)), (it.n or 0) > 0 and (it.n .. " from " .. MR.Money(it.unit, true)) or "none now", 1, 1, 1, 1, 1, 1)
            end
            GameTooltip:AddLine("Right-click: forget this seller", 0.6, 0.6, 0.6)
            GameTooltip:Show()
        end,
    })
    list:SetPoint("TOPLEFT", 0, -28 * K())
    list:SetPoint("BOTTOMRIGHT")
    list.empty:SetWidth(460)
    view.list = list

    function view:Refresh()
        local data = Sellers:List()
        sum:SetText(plural(#data, "seller") .. " of the same items as you, noted whenever prices are looked up. \"Matched\" and \"undercut\": a new auction at your price, or under it.")
        if Sellers.rows > 0 and Sellers.named == 0 then
            list.empty:SetText("The game doesn't say who sells these: " .. plural(Sellers.rows, "listing") .. " looked at, none with a name.")
        else
            list.empty:SetText("No one yet.\n\nFilled in when prices are looked up at the auction house for items you have listed or that a post rule covers: press Start, or open one in Browse.")
        end
        list:SetData(data)
    end
    return view
end

---------------------------------------------------------------------------
-- Results
---------------------------------------------------------------------------
local function resultsView(parent)
    local view = CreateFrame("Frame", nil, parent)
    view:SetAllPoints()
    local pick = UI.Segmented(view, { { label = "7 days", value = 7 }, { label = "30 days", value = 30 } },
        function() return ns.Get("resultDays") end, function(v) ns.Set("resultDays", v) view:Refresh() end, 76)
    pick:SetPoint("TOPLEFT", 0, 0)
    view.pick = pick
    local back = UI.Button(view, "< All groups", 96, 22, "ghost")
    back:SetPoint("LEFT", pick, "RIGHT", 8, 0)
    back:SetScript("OnClick", function() view:Open(nil) end)
    view.back = back
    local sum = UI.Text(view, 12, C.text2)
    view.sum = sum

    -- The graphs: what they show, and the two of them above the list.
    local graphText = label(view, "Graphs", 11, C.muted)
    local measure = UI.Segmented(view, { { label = "Profit", value = "profit" }, { label = "Income", value = "money" }, { label = "Sold", value = "sold" }, { label = "Off", value = "off" } },
        function() return ns.Get("resultGraph") end, function(v) ns.Set("resultGraph", v) view:Refresh() end, 64)
    measure:SetPoint("TOPLEFT", 50 * K(), -30)
    graphText:SetPoint("RIGHT", measure, "LEFT", -8, 0)
    view.measure = measure
    local GRAPH_TOP, GRAPH_H = 60, 140 * K()
    local graphs = CreateFrame("Frame", nil, view)
    graphs:SetPoint("TOPLEFT", 0, -GRAPH_TOP)
    graphs:SetPoint("RIGHT")
    graphs:SetHeight(GRAPH_H)
    view.graphs = graphs
    local daily, ranking = ns.Charts.Days(graphs), ns.Charts.Ranking(graphs)
    daily:SetPoint("TOPLEFT")
    daily:SetPoint("BOTTOMRIGHT", graphs, "BOTTOM", -10, 0)
    ranking:SetPoint("TOPLEFT", graphs, "TOP", 10, 0)
    ranking:SetPoint("BOTTOMRIGHT", -12, 0)
    graphs.daily, graphs.ranking = daily, ranking

    local function cash(v) return (v or 0) ~= 0 and MR.Money(math.floor(v + 0.5), true) or "-" end
    local function signed(r, v)
        local text = (r.about and "~" or "") .. MR.Money(math.floor(v + 0.5), true)
        return v < 0 and (BAD .. "loss|r " .. text) or text
    end
    local function profit(r)
        if not r.profit then return r.sold > 0 and "?" or "-" end
        return signed(r, r.profit)
    end
    local function count(n) return n > 0 and MR.Commas(n) or "-" end
    local function groupName(group) return group and Groups:Path(group) or "Not in a group" end
    local function itemName(r) return r.id and (coloredName(r.id)) or r.name or "Unknown item" end

    -- What a row's tooltip says about its numbers.
    local function line(text) GameTooltip:AddLine(text, 1, 1, 1, true) end
    local function details(r)
        if r.sold > 0 then line(plural(r.sold, "item") .. " sold" .. (r.vendor > 0 and ", " .. MR.Commas(r.vendor) .. " of them to a merchant" or "")) end
        if r.bought > 0 then line(plural(r.bought, "item") .. " bought") end
        if r.cancelled + r.expired > 0 then line(plural(r.cancelled, "auction") .. " cancelled, " .. MR.Commas(r.expired) .. " expired") end
    end
    local function caveats(r)
        if r.about then line("~ Partly worked out: for items you didn't buy but can craft, what the materials cost today.") end
        if r.unknown > 0 then line("What " .. plural(r.unknown, "sold item") .. " cost you isn't known (found, or bought before AMT kept records): not in the profit.") end
    end

    -- A list under column titles. columns: from the right, { key, title, width,
    -- text(row), sort value(row), help }; what is left goes to the first one, main.
    local function makeList(main, columns, opts)
        local box = CreateFrame("Frame", nil, view)
        function box:Under(y) -- y: how far down the list starts
            self:ClearAllPoints()
            self:SetPoint("TOPLEFT", 0, -y)
            self:SetPoint("BOTTOMRIGHT", 0, 48 * K())
        end
        box:Under(GRAPH_TOP)
        local function lay(row, make)
            local at = -8
            for _, col in ipairs(columns) do
                local t = make(col, col.side or "RIGHT")
                t:SetPoint("RIGHT", row, "RIGHT", at, 0)
                t:SetWidth(col[3] * K())
                row[col[1]] = t
                at = at - (col[3] + 8) * K()
            end
            row.name = make(main, "LEFT")
            row.name:SetPoint("LEFT", row, "LEFT", 8, 0)
            row.name:SetPoint("RIGHT", row, "RIGHT", at, 0)
        end
        local head = CreateFrame("Frame", nil, box)
        head:SetPoint("TOPLEFT")
        head:SetPoint("RIGHT", box, "RIGHT", -12, 0) -- as the rows, beside the scroll bar
        head:SetHeight(20 * K())
        box.head = head
        lay(head, function(col, side)
            local b = CreateFrame("Button", nil, head)
            b:SetHeight(20 * K())
            b.t = UI.Text(b, 11, C.muted, side)
            b.t:SetAllPoints()
            b.t:SetText(col[2])
            if opts.sorts then
                b:SetScript("OnClick", function()
                    if box.by == col then box.up = not box.up else box.by, box.up = col, col == main end
                    box:SetRows(box.rows)
                end)
            end
            if col.help then UI.ColumnHelp(b, col.help, opts.sorts) end
            return b
        end)
        local list = UI.List(box, {
            rowHeight = 26,
            createRow = function(row)
                lay(row, function(col, side) return UI.Text(row, 12, col == main and C.text or C.text2, side) end)
            end,
            updateRow = function(row, r)
                row.name:SetText(main[4](r))
                for _, col in ipairs(columns) do row[col[1]]:SetText(col[4](r)) end
            end,
            onClick = opts.onClick,
            onEnter = opts.onEnter,
        })
        list:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
        list:SetPoint("BOTTOMRIGHT")
        list.empty:SetWidth(460)
        box.list = list

        function box:SetRows(rows)
            self.rows = rows
            local by = self.by
            if by then
                local data, place = {}, {}
                for i, r in ipairs(rows) do data[i], place[r] = r, i end
                table.sort(data, function(a, b)
                    local x, y = by[5](a), by[5](b)
                    if x == y then return place[a] < place[b] end
                    if x == nil or y == nil then return y == nil end -- not known: last
                    if self.up then return x < y end
                    return x > y
                end)
                rows = data
            end
            for _, col in ipairs(columns) do head[col[1]].t:SetTextColor(unpack(col == by and C.text or C.muted)) end
            head.name.t:SetTextColor(unpack(main == by and C.text or C.muted))
            list:SetData(rows)
        end
        return box
    end

    local function groupTip(r)
        GameTooltip:AddLine(groupName(r.group))
        details(r)
        caveats(r)
        GameTooltip:AddLine("Click: its items", 0.6, 0.6, 0.6)
    end
    local groups = makeList({ "name", "Group", nil, function(r) return groupName(r.group) end }, {
        { "spent", "Spent buying", 104, function(r) return cash(r.spent) end },
        { "lost", "Deposits lost", 100, function(r) return cash(r.lost) end },
        { "profit", "Profit", 116, profit },
        { "money", "Income", 110, function(r) return cash(r.money) end },
        { "sold", "Sold", 64, function(r) return count(r.sold) end },
    }, {
        onClick = function(r) view:Open({ group = r.group }) end,
        onEnter = function(r, row)
            GameTooltip:SetOwner(row, "ANCHOR_CURSOR_RIGHT", 16, -8)
            groupTip(r)
            GameTooltip:Show()
        end,
    })
    view.list = groups.list

    local function name(r) return (r.id and MR.ItemEntry(r.id).name or r.name or ""):lower() end
    local W = ns.Results.WEIGHTS
    local function scoreText(v) return (v >= 65 and "|cff40c057" or v >= 45 and "|cffffd100" or BAD) .. math.floor(v + 0.5) .. "|r" end
    local function pair(text, v) if v then GameTooltip:AddDoubleLine(text, v, 0.6, 0.6, 0.6, 1, 1, 1) end end
    local function itemDetails(r)
        GameTooltip:AddLine(itemName(r))
        details(r)
        pair("Sold for, each (after the cut)", r.sold > 0 and cash(r.money / r.sold))
        pair("Cost, each", r.cost and (r.about and "~" or "") .. cash(r.cost))
        pair("Profit on what it cost", r.cost and r.cost > 0 and math.floor(100 * r.each / r.cost + 0.5) .. "%")
        pair("Bought for, each", r.bought > 0 and cash(r.spent / r.bought))
        pair("Spent buying", r.spent > 0 and cash(r.spent))
        pair("Deposits lost", r.lost > 0 and cash(r.lost))
        if r.points then
            GameTooltip:AddLine("Score " .. math.floor(r.score + 0.5) .. " of 100", 1, 0.82, 0)
            for _, p in ipairs({ { "each", "Profit each" }, { "sold", "How many sold" }, { "rate", "How much of it sells" }, { "kept", "Not lost to deposits" } }) do
                pair(p[2], ("%.0f of %d"):format(r.points[p[1]], W[p[1]]))
            end
        end
        caveats(r)
        if r.id then GameTooltip:AddLine("Click: open it in Browse", 0.6, 0.6, 0.6) end
    end
    local function openItem(r) if r.id then MR.MainFrame:ShowItem(r.id) end end
    local items = makeList({ "name", "Item", nil, itemName, name }, {
        { "note", "Stands out", 124, function(r) return r.warn and BAD .. r.note .. "|r" or r.note end,
            function(r) return r.note ~= "" and (r.warn and 1 or 0) or nil end, side = "LEFT",
            help = "Red: worth a look at the group's rules, or at whether to sell this at all.\n\nSells at a loss: less came in than the items cost, with the lost deposits.\nCame back unsold: auctions came back and none sold.\nDeposits eat ...%: that much of the profit went to lost deposits (from 25%).\nMostly expires: more ran out of time than sold.\nBest earner: the most profit in this group." },
        { "score", "Score", 48, function(r) return r.score and scoreText(r.score) or "-" end, function(r) return r.score end,
            help = "0 to 100: how much this is worth making and posting again, next to the other items in this group.\n\n"
                .. "Profit each, against the group's best: up to " .. W.each .. "\nHow many sold, against the group's best: up to " .. W.sold
                .. "\nHow much of it sells: up to " .. W.rate .. "\nProfit not lost to deposits: up to " .. W.kept
                .. "\n\nWith few auctions, how much of it sells counts more carefully. At a loss, or none sold: 0. Point at an item to see its points." },
        { "rate", "Sells", 56, function(r) return r.rate and math.floor(100 * r.rate + 0.5) .. "%" or "-" end, function(r) return r.rate end,
            help = "Of the items that sold or ran out of time, how many sold. Auctions you cancelled don't count, however often you post them again." },
        { "each", "Profit each", 96, function(r) return r.each and signed(r, r.each) or r.sold > 0 and "?" or "-" end, function(r) return r.each end,
            help = "Profit per item sold, with the lost deposits taken off." },
        { "profit", "Profit", 112, profit, function(r) return r.profit end },
        { "money", "Income", 100, function(r) return cash(r.money) end, function(r) return r.money end },
        { "sold", "Sold", 56, function(r) return count(r.sold) end, function(r) return r.sold end },
    }, {
        sorts = true,
        onClick = openItem,
        onEnter = function(r, row)
            GameTooltip:SetOwner(row, "ANCHOR_CURSOR_RIGHT", 16, -8)
            itemDetails(r)
            GameTooltip:Show()
        end,
    })
    view.items = items
    local note = UI.Text(view, 11, C.muted)
    note:SetPoint("BOTTOMLEFT", 2, 4)
    note:SetPoint("RIGHT", view, "RIGHT", -4, 0)
    note:SetWordWrap(true)
    view.note = note

    local GRAPH = { profit = "Profit", money = "Income", sold = "Items sold" }
    local function short(v)
        if ns.Get("resultGraph") == "sold" then return MR.Commas(v) end
        v = math.floor(v + 0.5)
        return v == 0 and "0" or v < 0 and "-" .. MR.MoneyShort(-v) or MR.MoneyShort(v)
    end
    -- total: the group's row, or all together; rows: what it is made of.
    local function drawGraphs(key, total, rows, starts, isItems)
        local value = ns.Results.DayValue
        local function color(v) return key ~= "profit" and C.accent or v < 0 and C.bad or C.good end
        local values, any = {}, false
        for i = 1, #starts do
            values[i] = total and total.days[i] and value(total.days[i], key) or 0
            any = any or values[i] ~= 0
        end
        local none
        if key == "profit" and total and total.sold > 0 and not total.profit then none = "What the sold items cost isn't known."
        elseif not any then none = "Nothing to show in this time." end
        local function nameOf(r) return isItems and itemName(r) or groupName(r.group) end
        daily:SetData({
            title = GRAPH[key] .. " per day", values = values, format = short, color = color, empty = none,
            day = function(i) return i == #starts and "today" or date("%b %d", starts[i] + 43200) end,
            tip = function(i)
                GameTooltip:AddLine(date("%A, %b %d", starts[i] + 43200))
                local d = total.days[i]
                if not d then return line("Nothing sold, bought or lost.") end
                local p = value(d, "profit")
                pair("Profit", p and signed(d, p) or "?")
                pair("Income", cash(d.money))
                pair("Deposits lost", d.lost > 0 and cash(d.lost))
                pair("Spent buying", d.spent > 0 and cash(d.spent))
                details(d)
                local most = {}
                for _, r in ipairs(rows) do
                    local v = r.days[i] and value(r.days[i], key)
                    if v and v ~= 0 then most[#most + 1] = { nameOf(r), v } end
                end
                table.sort(most, function(a, b)
                    if a[2] ~= b[2] then return a[2] > b[2] end
                    return a[1] < b[1]
                end)
                if #most > 0 then GameTooltip:AddLine(GRAPH[key] .. (isItems and " by item" or " by group"), 1, 0.82, 0) end
                for n = 1, math.min(5, #most) do pair(most[n][1], short(most[n][2])) end
                if #most > 5 then GameTooltip:AddLine((#most - 5) .. " more", 0.6, 0.6, 0.6) end
                caveats(d)
            end,
        })
        local bars = {}
        for _, r in ipairs(rows) do
            local v = r[key]
            if v and v ~= 0 then
                bars[#bars + 1] = { name = nameOf(r), value = v,
                    tip = function() if isItems then itemDetails(r) else groupTip(r) end end,
                    click = function() if isItems then openItem(r) else view:Open({ group = r.group }) end end }
            end
        end
        ranking:SetData({ title = GRAPH[key] .. (isItems and " by item" or " by group"), rows = bars, format = short, color = color,
            empty = #bars == 0 and (none or "Nothing to show in this time.") or nil })
    end

    -- at: { group = id, or nil for "Not in a group" }; nil: all groups.
    function view:Open(at)
        self.at = at
        items.list.offset = 0
        self:Refresh()
    end

    function view:Refresh()
        pick:Refresh()
        local at = self.at
        if at and at.group and not Groups:Get(at.group) then at = nil self.at = nil end
        local res = ns.Results:Get(ns.Get("resultDays"))
        local t, title = res.total, "All together"
        if at then
            t, title = nil, groupName(at.group)
            for _, r in ipairs(res.rows) do if r.group == at.group then t = r end end
        end
        back:SetShown(at ~= nil)
        groups:SetShown(not at)
        items:SetShown(at ~= nil)
        sum:ClearAllPoints()
        sum:SetPoint("LEFT", at and back or pick, "RIGHT", 12, 0)
        sum:SetPoint("RIGHT", view, "RIGHT", -4, 0)
        local some = t and #res.rows > 0
        sum:SetText(some and title .. ": income " .. cash(t.money) .. ", profit " .. profit(t) .. ", deposits lost " .. cash(t.lost) .. ", spent " .. cash(t.spent)
            or at and title or "")
        note:SetText("This character, from AMT's records; mail counts once you take it. Income is after the auction house cut. Profit is what is left after what the sold items cost and the lost deposits; what you bought and still have isn't in it."
            .. (res.short and " " .. BAD .. "AMT keeps the last " .. MR.Commas(ns.Results.KEPT) .. " records, so the oldest days are missing here.|r" or ""))
        local none = "Nothing sold, bought or lost in this time.\n\nSales count once you take their money from the mailbox."
        groups.list.empty:SetText(none)
        items.list.empty:SetText(none)
        local key = ns.Get("resultGraph")
        measure:Refresh()
        graphs:SetShown(key ~= "off")
        local under = GRAPH_TOP + (key ~= "off" and GRAPH_H + 8 or 0)
        groups:Under(under)
        items:Under(under)
        local rows = at and (t and t.items or {}) or res.rows
        if key ~= "off" then drawGraphs(key, t, rows, res.starts, at ~= nil) end
        if at then items:SetRows(rows) else groups:SetRows(rows) end
    end
    return view
end

---------------------------------------------------------------------------
-- All of them together, in AMT's tab or our own window
---------------------------------------------------------------------------
local hosts = {}

local function build(frame)
    local host = { view = "run", views = {} }
    hosts[#hosts + 1] = host
    frame.auto = host
    host.frame = frame
    local pick = UI.Segmented(frame, { { label = "Run", value = "run" }, { label = "Groups", value = "groups" }, { label = "Sellers", value = "sellers" }, { label = "Results", value = "results" }, { label = "History", value = "history" } },
        function() return host.view end, function(v) host:Show(v) end, 88)
    pick:SetPoint("TOPLEFT")
    local options = UI.Button(frame, "Settings", 84, 22, "ghost")
    options:SetPoint("TOPRIGHT")
    options:SetScript("OnClick", function() ns.OpenOptions() end)
    local area = CreateFrame("Frame", nil, frame)
    area:SetPoint("TOPLEFT", 0, -34)
    area:SetPoint("BOTTOMRIGHT")
    local make = { run = runView, groups = groupsView, sellers = sellersView, results = resultsView, history = historyView }

    function host:Show(v)
        if v then self.view = v end
        if not self.views[self.view] then self.views[self.view] = make[self.view](area) end
        for key, w in pairs(self.views) do w:SetShown(key == self.view) end
        pick:Refresh()
        self.views[self.view]:Refresh()
    end
    function host:Update(...)
        if not frame:IsVisible() then return end
        for i = 1, select("#", ...) do
            if self.view == select(i, ...) then return self.views[self.view] and self.views[self.view]:Refresh() end
        end
    end
    function frame:OnShow() host:Show() end
    return host
end

-- Several changes in a row are drawn once.
local pending = {}
local function update(...)
    local names, n = { ... }, select("#", ...)
    for i = 1, n do
        local key = names[i]
        if not pending[key] then
            pending[key] = true
            C_Timer.After(0, function()
                pending[key] = nil
                for _, h in ipairs(hosts) do h:Update(key) end
            end)
        end
    end
end
ns.On("RUN", function() update("run") end)
ns.On("SETTINGS", function() update("run") end)
ns.On("GROUPS", function() update("groups", "run", "results") end)
ns.On("SELLERS", function() update("sellers") end)
ns.On("LOG", function() update("history", "results") end)
MR:RegisterCallback("LEDGER_UPDATED", function() update("results") end)
MR:RegisterCallback("AH_STATE", function() update("run") end)

local Main = MR.MainFrame
Main.ORDER.automations = 6.5 -- before Settings
Main:AddTab("automations", "Automations", build)

local window
local function ownWindow()
    if window then return window end
    if not UI.styleApplied then UI.ApplyStyle() end
    local f = CreateFrame("Frame", "AMTAutomationsFrame", UIParent)
    window = f
    f:SetSize(1000, 640)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, rel, x, y = self:GetPoint()
        ns.db.window = { point, rel, x, y }
    end)
    local at = ns.db.window or { "CENTER", "CENTER", 0, 0 }
    f:SetPoint(at[1], UIParent, at[2], at[3], at[4])
    UI.Tex(f, C.bg or C.panel):SetAllPoints()
    UI.Border(f)
    UI.Decorate(f)
    local t = label(f, "Automations", 14, C.text)
    t:SetPoint("TOPLEFT", 14, -12)
    local x = UI.Button(f, "x", 24, 22, "ghost")
    x:SetPoint("TOPRIGHT", -8, -8)
    x:SetScript("OnClick", function() f:Hide() end)
    UI.ClassicClose(f, x)
    local inner = CreateFrame("Frame", nil, f)
    inner:SetPoint("TOPLEFT", 14, -40)
    inner:SetPoint("BOTTOMRIGHT", -14, 14)
    build(inner)
    f.inner = inner
    f:Hide()
    f:SetScript("OnShow", function() inner:OnShow() end)
    table.insert(UISpecialFrames, "AMTAutomationsFrame")
    return f
end

-- view: "run", "groups", "sellers", "results", "history", or nil for the one open last.
function ns.OpenUI(view)
    if not MR.db or not ns.db then return end
    if MR.DefaultAH and MR.DefaultAH:Active() then
        local f = ownWindow()
        if view then f.inner.auto.view = view end
        if f:IsShown() then f.inner:OnShow() else f:Show() end
        return
    end
    local f = Main:Create()
    local tab = Main.tabs.automations.frame
    if view and tab and tab.auto then tab.auto.view = view end
    Main:Select("automations")
    f:Show()
end
