-- Minimap Drawer settings page (Settings -> Minimap Drawer). /drawer opens it.

local ADDON_NAME, ns = ...

local ROW = 24

local function AddTooltip(widget, text)
    if not text then return end
    widget:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(text, nil, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function CreatePanel()
    local panel = CreateFrame("Frame")
    panel:Hide()
    local logo = panel:CreateTexture(nil, "ARTWORK")
    logo:SetTexture("Interface\\AddOns\\MinimapDrawer\\img\\logo")
    logo:SetSize(64, 64)
    logo:SetPoint("TOPRIGHT", -16, -12)

    local refreshers = {}
    local x = 16

    local function Label(parent, dx, y, text, template)
        local fs = parent:CreateFontString(nil, "ARTWORK", template or "GameFontHighlight")
        fs:SetPoint("TOPLEFT", dx, y)
        fs:SetJustifyH("LEFT")
        fs:SetText(text)
        return fs
    end

    Label(panel, x, -16, "Minimap Drawer", "GameFontNormalLarge")
    Label(panel, x, -40, "Collects the addon buttons around the minimap into a drawer that opens from its own button.",
        "GameFontHighlightSmall")

    local y = -66
    for i, opt in ipairs(ns.OPTIONS) do
        local cb = CreateFrame("CheckButton", "MinimapDrawer_CB" .. i, panel, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", x, y)
        _G[cb:GetName() .. "Text"]:SetText(opt.label)
        cb:SetScript("OnClick", function(self)
            ns.Set(opt.key, self:GetChecked() and true or false)
        end)
        AddTooltip(cb, opt.tip)
        refreshers[#refreshers + 1] = function() cb:SetChecked(ns.Get(opt.key)) end
        y = y - 26
    end

    -- columns: - / + stepper
    y = y - 8
    Label(panel, x + 4, y - 4, "Buttons per row")
    local value = Label(panel, x + 170, y - 4, "", "GameFontNormal")
    local function Step(delta)
        local n = math.max(1, math.min(12, (ns.Get("columns") or 5) + delta))
        ns.Set("columns", n)
        value:SetText(n)
    end
    local minus = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    minus:SetSize(24, 22)
    minus:SetPoint("TOPLEFT", x + 136, y)
    minus:SetText("-")
    minus:SetScript("OnClick", function() Step(-1) end)
    local plus = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    plus:SetSize(24, 22)
    plus:SetPoint("TOPLEFT", x + 192, y)
    plus:SetText("+")
    plus:SetScript("OnClick", function() Step(1) end)
    refreshers[#refreshers + 1] = function() value:SetText(ns.Get("columns")) end

    -- button list
    y = y - 40
    Label(panel, x, y, "Buttons", "GameFontNormal")
    Label(panel, x + 70, y - 1, "arrows: order · unticked: stays on the minimap", "GameFontHighlightSmall")

    local function SmallButton(text, dx, onClick, tip)
        local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
        b:SetSize(70, 22)
        b:SetPoint("TOPRIGHT", dx, y + 5)
        b:SetText(text)
        b:SetScript("OnClick", onClick)
        AddTooltip(b, tip)
        return b
    end
    SmallButton("Rescan", -16, function() ns.Scan() end, "Look for new minimap buttons now.")
    SmallButton("None", -90, function() ns.SetAll(false) end, "Put every button back on the minimap.")
    SmallButton("All", -164, function() ns.SetAll(true) end, "Put every button in the drawer.")

    y = y - 22
    local box = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    box:SetPoint("TOPLEFT", x, y)
    box:SetPoint("BOTTOMRIGHT", -16, 16)
    box:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    box:SetBackdropColor(0, 0, 0, 0.4)
    box:SetBackdropBorderColor(0.5, 0.5, 0.5, 1)

    local ok, scroll = pcall(CreateFrame, "ScrollFrame", "MinimapDrawer_Scroll", box, "UIPanelScrollFrameTemplate")
    if not ok then scroll = CreateFrame("ScrollFrame", "MinimapDrawer_Scroll", box) end
    scroll:SetPoint("TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", -28, 6)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local max = self:GetVerticalScrollRange()
        local v = math.max(0, math.min(max, self:GetVerticalScroll() - delta * ROW * 2))
        self:SetVerticalScroll(v)
    end)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(400, ROW)
    scroll:SetScrollChild(content)
    scroll:SetScript("OnSizeChanged", function(self, w) content:SetWidth(w) end)

    local empty = Label(content, 8, -6, "No minimap buttons found yet.", "GameFontDisableSmall")

    local rows = {}
    local function GetRow(i)
        if rows[i] then return rows[i] end
        -- up / down arrows: order in the drawer (shift-click: to the top / bottom)
        local function Arrow(dir, dx)
            local a = CreateFrame("Button", nil, content)
            a:SetSize(22, 22)
            a:SetPoint("TOPLEFT", dx, -(i - 1) * ROW - 1)
            local tex = "Interface\\ChatFrame\\UI-ChatIcon-Scroll" .. (dir < 0 and "Up" or "Down")
            a:SetNormalTexture(tex .. "-Up")
            a:SetPushedTexture(tex .. "-Down")
            a:SetDisabledTexture(tex .. "-Disabled")
            a:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
            a:SetScript("OnClick", function()
                local row = rows[i]
                if IsShiftKeyDown() then
                    ns.Move(row.name, dir < 0 and "top" or "bottom")
                else
                    ns.Move(row.name, dir)
                end
                ns.RefreshOptions()
            end)
            AddTooltip(a, dir < 0 and "Move up in the drawer\n|cffffd200Shift-click|r: to the top"
                or "Move down in the drawer\n|cffffd200Shift-click|r: to the bottom")
            return a
        end
        local up = Arrow(-1, 2)
        local down = Arrow(1, 24)

        local r = CreateFrame("CheckButton", "MinimapDrawer_Row" .. i, content, "InterfaceOptionsCheckButtonTemplate")
        r:SetPoint("TOPLEFT", 50, -(i - 1) * ROW)
        r:SetHitRectInsets(0, -300, 0, 0)
        r.up, r.down = up, down
        r.icon = content:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(18, 18)
        r.icon:SetPoint("LEFT", r, "RIGHT", 4, 1)
        r.label = content:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        r.label:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
        r.state = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
        r.state:SetPoint("LEFT", r.label, "RIGHT", 8, 0)
        r:SetScript("OnClick", function(self)
            ns.SetCollect(self.name, self:GetChecked())
            C_Timer.After(0, ns.RefreshOptions)
        end)
        r:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(ns.DisplayName(self.name))
            GameTooltip:AddLine(self.name, 0.7, 0.7, 0.7)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        rows[i] = r
        return r
    end

    function ns.RefreshOptions()
        if not panel:IsShown() then return end
        local names = ns.OrderedNames()
        for i, name in ipairs(names) do
            local r = GetRow(i)
            r.up:Show() r.down:Show()
            r.up:SetEnabled(i > 1)
            r.down:SetEnabled(i < #names)
            local btn = ns.known[name]
            r.name = name
            r:SetChecked(ns.SavedNames()[name] and true or false)
            r.label:SetText(ns.DisplayName(name))
            local tex = ns.IconOf(btn)
            if tex then r.icon:SetTexture(tex) r.icon:Show() else r.icon:Hide() end
            if not btn then
                r.state:SetText("(not loaded)")
            elseif not btn:IsShown() then
                r.state:SetText("(hidden by its addon)")
            elseif ns.IsCollected(btn) then
                r.state:SetText("")
            else
                r.state:SetText("(on the minimap)")
            end
            r:Show() r.icon:SetShown(tex ~= nil) r.label:Show() r.state:Show()
        end
        for i = #names + 1, #rows do
            rows[i]:Hide() rows[i].icon:Hide() rows[i].label:Hide() rows[i].state:Hide()
            rows[i].up:Hide() rows[i].down:Hide()
        end
        empty:SetShown(#names == 0)
        content:SetHeight(math.max(ROW, #names * ROW))
    end

    panel:SetScript("OnShow", function()
        for _, refresh in ipairs(refreshers) do refresh() end
        ns.Scan()   -- also refreshes the list
    end)
    return panel
end

function ns.CreateOptions()
    ns.category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\MinimapDrawer\\img\\icon:16:16|t  Minimap Drawer")
    Settings.RegisterAddOnCategory(ns.category)
end
