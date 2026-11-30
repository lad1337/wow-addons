-- Smart Tracker options page: the section list (drag to reorder) and an
-- editor for the selected section's rules. /smarttracker opens it.

local ADDON_NAME, ns = ...

local ROW_H = 26
local MAX_SECTIONS = 12
local LIST_W = 270

local function AddTooltip(widget, text)
    if not text then return end
    widget:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(text, nil, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    widget:HookScript("OnLeave", function() GameTooltip:Hide() end)
end

local function LabelOf(options, key)
    for _, o in ipairs(options) do
        if o[1] == key then return o[2] end
    end
    return tostring(key)
end

local function CreatePanel()
    local db = ns.db
    local panel = CreateFrame("Frame")
    panel:Hide()
    local selected = 1
    local refreshers = {}
    local count = 0
    local Redraw -- defined below

    local function Changed()
        ns.Refresh()
        Redraw()
    end

    local function Sel() return db.sections[selected] end

    -- widgets ---------------------------------------------------------------

    local function Label(parent, x, y, text, template)
        local fs = parent:CreateFontString(nil, "ARTWORK", template or "GameFontHighlight")
        fs:SetPoint("TOPLEFT", x, y)
        fs:SetJustifyH("LEFT")
        fs:SetText(text)
        return fs
    end

    local function Checkbox(x, y, text, tooltip, get, set)
        count = count + 1
        local cb = CreateFrame("CheckButton", "QuestieSmartTracker_CB" .. count, panel, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", x, y)
        _G[cb:GetName() .. "Text"]:SetText(text)
        cb:SetScript("OnClick", function(self)
            set(self:GetChecked() and true or false)
            Changed()
        end)
        AddTooltip(cb, tooltip)
        refreshers[#refreshers + 1] = function() cb:SetChecked(get() and true or false) end
        return cb
    end

    local function EditBox(x, y, width, tooltip, get, set)
        local eb = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
        eb:SetSize(width, 20)
        eb:SetPoint("TOPLEFT", x + 6, y)
        eb:SetAutoFocus(false)
        local function Save(self)
            set(self:GetText())
            Changed()
        end
        eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
        eb:SetScript("OnEditFocusLost", Save)
        eb:SetScript("OnEscapePressed", function(self)
            self:SetText(get() or "")
            self:ClearFocus()
        end)
        AddTooltip(eb, tooltip)
        refreshers[#refreshers + 1] = function()
            if not eb:HasFocus() then eb:SetText(get() or "") end
        end
        return eb
    end

    local function Dropdown(x, y, width, options, get, set)
        count = count + 1
        local dd = CreateFrame("Frame", "QuestieSmartTracker_DD" .. count, panel, "UIDropDownMenuTemplate")
        dd:SetPoint("TOPLEFT", x - 16, y + 4)
        UIDropDownMenu_SetWidth(dd, width)
        UIDropDownMenu_Initialize(dd, function()
            for _, o in ipairs(options) do
                local info = UIDropDownMenu_CreateInfo()
                info.text = o[2]
                info.checked = get() == o[1]
                info.func = function()
                    set(o[1])
                    UIDropDownMenu_SetText(dd, o[2])
                    Changed()
                end
                UIDropDownMenu_AddButton(info)
            end
        end)
        refreshers[#refreshers + 1] = function() UIDropDownMenu_SetText(dd, LabelOf(options, get())) end
        return dd
    end

    local function Button(x, y, width, text, tooltip, onClick)
        local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
        b:SetSize(width, 22)
        b:SetPoint("TOPLEFT", x, y)
        b:SetText(text)
        b:SetScript("OnClick", onClick)
        AddTooltip(b, tooltip)
        return b
    end

    -- header and general settings --------------------------------------------

    local x = 16
    local logo = panel:CreateTexture(nil, "ARTWORK")
    logo:SetTexture("Interface\\AddOns\\QuestieSmartTracker\\img\\logo")
    logo:SetSize(64, 64)
    logo:SetPoint("TOPRIGHT", -16, -10)
    Label(panel, x, -16, "Questie Smart Tracker", "GameFontNormalLarge")
    Label(panel, x, -40, "Splits Questie's tracker into your own sections. A quest goes into the first section, top to bottom,\n"
        .. "whose rules it matches; quests no section takes are hidden.", "GameFontHighlightSmall")

    local y = -72
    Checkbox(x, y, "Enabled", "Off: Questie's own tracker order.",
        function() return db.enabled end, function(v) db.enabled = v end)
    Checkbox(x + 130, y, "Also in dungeons", "Off: in dungeons and raids Questie's own order is used.",
        function() return db.inInstances end, function(v) db.inInstances = v end)
    Label(panel, x + 300, y - 7, "\"Nearby\" means within")
    EditBox(x + 440, y - 2, 50, "Objectives (or the turn-in NPC) this close count as \"My zone or nearby\", even across a zone border.",
        function() return tostring(db.radius) end,
        function(v) db.radius = math.max(0, tonumber(v) or db.radius) end)
    Label(panel, x + 502, y - 7, "yards")

    -- section list --------------------------------------------------------------

    y = -112
    Label(panel, x, y, "Sections", "GameFontNormal")
    Label(panel, x + 70, y - 1, "drag to reorder", "GameFontDisableSmall")

    local list = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    list:SetPoint("TOPLEFT", x, y - 18)
    list:SetSize(LIST_W, MAX_SECTIONS * ROW_H)
    list:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    list:SetBackdropColor(0, 0, 0, 0.3)
    list:SetBackdropBorderColor(0.4, 0.4, 0.4, 0.8)

    local slot = list:CreateTexture(nil, "BACKGROUND", nil, 1)
    slot:SetColorTexture(0.25, 0.75, 1, 0.25)
    slot:SetSize(LIST_W - 2, ROW_H)
    slot:Hide()

    local rows = {}
    local dragFrom, dragTo

    local function RowY(i) return -(i - 1) * ROW_H end

    local function DragUpdate()
        local row = rows[dragFrom]
        local _, cy = GetCursorPosition()
        cy = cy / list:GetEffectiveScale()
        local off = list:GetTop() - cy
        dragTo = math.max(1, math.min(#db.sections, math.floor(off / ROW_H) + 1))
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", list, "TOPLEFT", 1, -(off - ROW_H / 2))
        slot:ClearAllPoints()
        slot:SetPoint("TOPLEFT", list, "TOPLEFT", 1, RowY(dragTo))
        slot:Show()
    end

    local function Row(i)
        if rows[i] then return rows[i] end
        local row = CreateFrame("Button", nil, list)
        row:SetSize(LIST_W - 2, ROW_H)
        row:SetPoint("TOPLEFT", 1, RowY(i))
        row.index = i
        row.bg = row:CreateTexture(nil, "BACKGROUND")
        row.bg:SetAllPoints()
        row.bg:SetColorTexture(1, 0.82, 0, 0.2)
        row:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
        row:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.08)
        row.grip = row:CreateFontString(nil, "OVERLAY", "GameFontDisable")
        row.grip:SetPoint("LEFT", 6, 0)
        row.grip:SetText("=")
        row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.name:SetPoint("LEFT", 22, 0)
        row.name:SetPoint("RIGHT", -60, 0)
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)
        row.count = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.count:SetPoint("RIGHT", -8, 0)
        row:RegisterForClicks("LeftButtonUp")
        row:RegisterForDrag("LeftButton")
        row:SetScript("OnClick", function(self)
            selected = self.index
            Redraw()
        end)
        row:SetScript("OnDragStart", function(self)
            dragFrom, dragTo = self.index, self.index
            self:SetFrameLevel(list:GetFrameLevel() + 20)
            list:SetScript("OnUpdate", DragUpdate)
        end)
        row:SetScript("OnDragStop", function(self)
            list:SetScript("OnUpdate", nil)
            slot:Hide()
            self:SetFrameLevel(list:GetFrameLevel() + 1)
            if dragFrom and dragTo and dragFrom ~= dragTo then
                local sec = table.remove(db.sections, dragFrom)
                table.insert(db.sections, dragTo, sec)
                selected = dragTo
            else
                selected = self.index
            end
            dragFrom, dragTo = nil, nil
            Changed()
        end)
        rows[i] = row
        return row
    end

    local hiddenText = Label(panel, x, y - 22 - MAX_SECTIONS * ROW_H, "", "GameFontHighlightSmall")

    local by = y - 40 - MAX_SECTIONS * ROW_H
    local addButton = Button(x, by, 86, "Add", "Adds a section at the bottom.", function()
        if #db.sections >= MAX_SECTIONS then return end
        table.insert(db.sections, ns.NewSection())
        selected = #db.sections
        Changed()
    end)
    Button(x + 92, by, 86, "Delete", "Deletes the selected section.", function()
        if #db.sections <= 1 then return end
        table.remove(db.sections, selected)
        selected = math.min(selected, #db.sections)
        Changed()
    end)
    Button(x + 184, by, 86, "Defaults", "Back to the standard sections: Turn in, your zone, Other zones, Failed.", function()
        db.sections = ns.DefaultSections()
        selected = 1
        Changed()
    end)

    -- editor for the selected section -------------------------------------------

    local ex = x + LIST_W + 30
    local ey = y
    local editorTitle = Label(panel, ex, ey, "", "GameFontNormal")

    ey = ey - 26
    Label(panel, ex, ey - 4, "Header")
    EditBox(ex + 100, ey, 190,
        "The section's header in the tracker.\n\n|cffffd100{zone}|r is replaced by the zone you're in.",
        function() return Sel().name end,
        function(v) Sel().name = v end)
    ey = ey - 28
    Checkbox(ex - 4, ey, "Section is on", "Off: the section takes no quests, they go on to the sections below it.",
        function() return Sel().on end, function(v) Sel().on = v end)

    ey = ey - 34
    Label(panel, ex, ey, "Takes quests that are...", "GameFontNormalSmall")
    ey = ey - 22
    Label(panel, ex, ey - 4, "Status")
    Dropdown(ex + 100, ey, 160, ns.STATUS,
        function() return Sel().status end, function(v) Sel().status = v end)
    ey = ey - 32
    Label(panel, ex, ey - 4, "Where")
    Dropdown(ex + 100, ey, 160, ns.WHERE,
        function() return Sel().where end, function(v) Sel().where = v end)
    ey = ey - 32
    Label(panel, ex, ey - 4, "Name contains")
    EditBox(ex + 100, ey, 190, "Only quests whose name contains this text. Empty: any name.",
        function() return Sel().text or "" end,
        function(v) Sel().text = v ~= "" and v or nil end)

    ey = ey - 36
    Label(panel, ex, ey, "Shown as...", "GameFontNormalSmall")
    ey = ey - 22
    Label(panel, ex, ey - 4, "Sort by")
    Dropdown(ex + 100, ey, 160, ns.SORTS,
        function() return Sel().sort end, function(v) Sel().sort = v end)
    ey = ey - 30
    Checkbox(ex - 4, ey, "A header per zone",
        "Splits the section by zone, e.g. \"Turn in: Elwynn Forest\". Best with \"Zone, then distance\".",
        function() return Sel().zoneHeaders end, function(v) Sel().zoneHeaders = v end)
    ey = ey - 26
    Checkbox(ex - 4, ey, "Start folded",
        "The header starts closed the first time it shows up. Click a header in the tracker to open or close it.",
        function() return Sel().fold end, function(v) Sel().fold = v end)

    ey = ey - 34
    Button(ex, ey, 96, "Move up", nil, function()
        if selected > 1 then
            local s = db.sections
            s[selected], s[selected - 1] = s[selected - 1], s[selected]
            selected = selected - 1
            Changed()
        end
    end)
    Button(ex + 102, ey, 96, "Move down", nil, function()
        local s = db.sections
        if selected < #s then
            s[selected], s[selected + 1] = s[selected + 1], s[selected]
            selected = selected + 1
            Changed()
        end
    end)

    -- redraw ----------------------------------------------------------------

    Redraw = function()
        if not panel:IsVisible() then return end
        selected = math.max(1, math.min(selected, #db.sections))
        local counts, hidden = ns.Preview()
        local _, hereName = ns.PlayerZone()
        for i, sec in ipairs(db.sections) do
            local row = Row(i)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", list, "TOPLEFT", 1, RowY(i))
            row:SetFrameLevel(list:GetFrameLevel() + 1)
            row.name:SetText(ns.HeaderName(sec, hereName))
            row.name:SetTextColor(sec.on and 1 or 0.5, sec.on and 1 or 0.5, sec.on and 1 or 0.5)
            local n = counts[i] or 0
            row.count:SetText(sec.on and (n .. (n == 1 and " quest" or " quests")) or "off")
            row.bg:SetShown(i == selected)
            row:Show()
        end
        for i = #db.sections + 1, #rows do rows[i]:Hide() end
        hiddenText:SetText(hidden > 0 and ("|cffff9933" .. hidden .. (hidden == 1 and " quest matches" or " quests match")
            .. " no section and is hidden.|r") or "")
        if #db.sections >= MAX_SECTIONS then addButton:Disable() else addButton:Enable() end
        editorTitle:SetText("Section " .. selected .. ": " .. ns.HeaderName(Sel(), hereName))
        for _, refresh in ipairs(refreshers) do refresh() end
    end

    panel:SetScript("OnShow", function() Redraw() end)
    ns.OnRefresh = function() Redraw() end
    return panel
end

function ns.CreateOptions()
    local category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\QuestieSmartTracker\\img\\icon:16:16|t  Smart Tracker")
    Settings.RegisterAddOnCategory(category)

    local function OnOff(v) return v and "|cff00ff00on|r" or "|cffff5555off|r" end
    SLASH_QUESTIESMARTTRACKER1 = "/smarttracker"
    SLASH_QUESTIESMARTTRACKER2 = "/qst"
    SlashCmdList.QUESTIESMARTTRACKER = function(msg)
        local cmd = (msg or ""):lower():match("^%s*(%S*)")
        if cmd == "on" or cmd == "off" then
            ns.db.enabled = cmd == "on"
            ns.Print(OnOff(ns.db.enabled))
            ns.Refresh()
        elseif cmd == "why" then
            ns.Explain()
        else
            Settings.OpenToCategory(category:GetID())
        end
    end
end

function QuestieSmartTracker_OnAddonCompartmentClick()
    SlashCmdList.QUESTIESMARTTRACKER("")
end
