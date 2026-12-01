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
    Label(panel, x + 70, y - 1, "drag to reorder · unticked: stays on the minimap", "GameFontHighlightSmall")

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

    -- Rows can be dragged (by the row, not the checkbox) to set the order in the drawer
    local slot = content:CreateTexture(nil, "BACKGROUND", nil, 1)
    slot:SetColorTexture(0.25, 0.75, 1, 0.25)
    slot:SetHeight(ROW)
    slot:Hide()

    local rows = {}
    local count = 0
    local dragRow, dragTo
    local function RowY(i) return -(i - 1) * ROW end

    local function DragUpdate()
        local _, cy = GetCursorPosition()
        cy = cy / content:GetEffectiveScale()
        -- scroll while the cursor is above / below the list
        local max = scroll:GetVerticalScrollRange()
        if cy > scroll:GetTop() then
            scroll:SetVerticalScroll(math.max(0, scroll:GetVerticalScroll() - 4))
        elseif cy < scroll:GetBottom() then
            scroll:SetVerticalScroll(math.min(max, scroll:GetVerticalScroll() + 4))
        end
        local off = content:GetTop() - cy
        dragTo = math.max(1, math.min(count, math.floor(off / ROW) + 1))
        dragRow:ClearAllPoints()
        dragRow:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(off - ROW / 2))
        dragRow:SetPoint("RIGHT", content, "RIGHT")
        slot:ClearAllPoints()
        slot:SetPoint("TOPLEFT", content, "TOPLEFT", 0, RowY(dragTo))
        slot:SetPoint("RIGHT", content, "RIGHT")
        slot:Show()
    end

    local function GetRow(i)
        if rows[i] then return rows[i] end
        local r = CreateFrame("Button", nil, content)
        r:SetHeight(ROW)
        r.index = i
        r:SetHighlightTexture("Interface\Buttons\WHITE8X8")
        r:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.08)
        r.bg = r:CreateTexture(nil, "BACKGROUND")
        r.bg:SetAllPoints()
        r.bg:SetColorTexture(1, 0.82, 0, 0.2)
        r.bg:Hide()
        r.grip = r:CreateFontString(nil, "OVERLAY", "GameFontDisable")
        r.grip:SetPoint("LEFT", 6, 0)
        r.grip:SetText("=")
        r.check = CreateFrame("CheckButton", "MinimapDrawer_Row" .. i, r, "InterfaceOptionsCheckButtonTemplate")
        r.check:SetPoint("LEFT", 18, 0)
        r.check:SetScript("OnClick", function(self)
            ns.SetCollect(r.name, self:GetChecked())
            C_Timer.After(0, ns.RefreshOptions)
        end)
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(18, 18)
        r.icon:SetPoint("LEFT", r.check, "RIGHT", 4, 1)
        r.label = r:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        r.label:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
        r.state = r:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
        r.state:SetPoint("LEFT", r.label, "RIGHT", 8, 0)
        r:RegisterForDrag("LeftButton")
        r:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(ns.DisplayName(self.name))
            GameTooltip:AddLine(self.name, 0.7, 0.7, 0.7)
            GameTooltip:AddLine("Drag to change its place in the drawer", 1, 0.82, 0)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r:SetScript("OnDragStart", function(self)
            GameTooltip:Hide()
            dragRow, dragTo = self, self.index
            self.bg:Show()
            self:SetFrameLevel(content:GetFrameLevel() + 20)
            content:SetScript("OnUpdate", DragUpdate)
        end)
        r:SetScript("OnDragStop", function(self)
            content:SetScript("OnUpdate", nil)
            slot:Hide()
            self.bg:Hide()
            self:SetFrameLevel(content:GetFrameLevel() + 1)
            if dragTo and dragTo ~= self.index then ns.MoveTo(self.name, dragTo) end
            dragRow, dragTo = nil, nil
            ns.RefreshOptions()
        end)
        rows[i] = r
        return r
    end

    function ns.RefreshOptions()
        if not panel:IsShown() or dragRow then return end
        local names = ns.OrderedNames()
        count = #names
        for i, name in ipairs(names) do
            local r = GetRow(i)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, RowY(i))
            r:SetPoint("RIGHT", content, "RIGHT")
            local btn = ns.known[name]
            r.name = name
            r.check:SetChecked(ns.SavedNames()[name] and true or false)
            r.label:SetText(ns.DisplayName(name))
            local tex = ns.IconOf(btn)
            r.icon:SetTexture(tex)
            r.icon:SetShown(tex ~= nil)
            if not btn then
                r.state:SetText("(not loaded)")
            elseif not btn:IsShown() then
                r.state:SetText("(hidden by its addon)")
            elseif ns.IsCollected(btn) then
                r.state:SetText("")
            else
                r.state:SetText("(on the minimap)")
            end
            r:Show()
        end
        for i = #names + 1, #rows do rows[i]:Hide() end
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
