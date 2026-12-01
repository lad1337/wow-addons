-- Party Chat Tab settings page (Settings -> Party Chat). /partytab opens it.

local ADDON_NAME, ns = ...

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
    logo:SetTexture("Interface\\AddOns\\PartyChatTab\\img\\logo")
    logo:SetSize(64, 64)
    logo:SetPoint("TOPRIGHT", -16, -12)

    local refreshers = {}
    local x = 16

    local function Label(dx, y, text, template)
        local fs = panel:CreateFontString(nil, "ARTWORK", template or "GameFontHighlight")
        fs:SetPoint("TOPLEFT", dx, y)
        fs:SetJustifyH("LEFT")
        fs:SetText(text)
        return fs
    end

    Label(x, -16, "Party Chat Tab", "GameFontNormalLarge")
    Label(x, -40, "A chat tab with only group chat and loot, opened when you join a group.",
        "GameFontHighlightSmall")

    local y = -70
    for i, opt in ipairs(ns.OPTIONS) do
        local cb = CreateFrame("CheckButton", "PartyChatTab_CB" .. i, panel, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", x, y)
        _G[cb:GetName() .. "Text"]:SetText(opt.label)
        cb:SetScript("OnClick", function(self)
            ns.Set(opt.key, self:GetChecked() and true or false)
        end)
        AddTooltip(cb, opt.tip)
        refreshers[#refreshers + 1] = function() cb:SetChecked(ns.Get(opt.key)) end
        y = y - 26
    end

    y = y - 20
    Label(x, y, "Tab name")
    local name = CreateFrame("EditBox", "PartyChatTab_Name", panel, "InputBoxTemplate")
    name:SetSize(160, 22)
    name:SetPoint("TOPLEFT", x + 80, y + 5)
    name:SetAutoFocus(false)
    name:SetMaxLetters(24)
    local function Apply(self)
        ns.Rename(self:GetText())
        self:SetText(ns.Get("name"))
        self:ClearFocus()
    end
    name:SetScript("OnEnterPressed", Apply)
    name:SetScript("OnEditFocusLost", Apply)
    name:SetScript("OnEscapePressed", function(self)
        self:SetText(ns.Get("name"))
        self:ClearFocus()
    end)
    AddTooltip(name, "Renames the chat tab. Press Enter to apply.")
    refreshers[#refreshers + 1] = function() name:SetText(ns.Get("name")) end

    -- Tab to switch to after leaving the group (lists the open chat tabs)
    y = y - 36
    Label(x, y, "On leave")
    local NONE = "(don't switch)"
    local leave = CreateFrame("Frame", "PartyChatTab_LeaveTab", panel, "UIDropDownMenuTemplate")
    leave:SetPoint("TOPLEFT", x + 62, y + 8)
    UIDropDownMenu_SetWidth(leave, 140)
    local LAST = "(last one)"
    local function Display(v)
        if v == nil or v == "" then return NONE end
        if v == ns.LAST then return LAST end
        return v
    end
    local function LeaveText() return Display(ns.Get("leaveTab")) end
    UIDropDownMenu_Initialize(leave, function()
        local current = ns.Get("leaveTab") or ""
        local choices = ns.TabNames()
        local listed = false
        for _, n in ipairs(choices) do if n == current then listed = true end end
        -- keep a saved choice selectable even if that tab isn't open right now
        if current ~= "" and current ~= ns.LAST and not listed then table.insert(choices, 1, current) end
        table.insert(choices, 1, ns.LAST)
        table.insert(choices, 1, "")
        for _, value in ipairs(choices) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = Display(value)
            info.checked = value == current
            info.func = function()
                ns.Set("leaveTab", value)
                UIDropDownMenu_SetText(leave, LeaveText())
            end
            UIDropDownMenu_AddButton(info)
        end
    end)
    AddTooltip(leave, "When you leave the group, bring this chat tab to the front and set Enter back to /say.\n"
        .. "(last one): the tab you were on before the Party tab.")
    refreshers[#refreshers + 1] = function() UIDropDownMenu_SetText(leave, LeaveText()) end

    y = y - 40
    Label(x, y, "Tip: /partytab opens this page; /partytab keep, switch, raid, money, instance toggle from chat; /partytab leave <tab>.",
        "GameFontHighlightSmall")

    panel:SetScript("OnShow", function()
        for _, refresh in ipairs(refreshers) do refresh() end
    end)
    return panel
end

function ns.CreateOptions()
    ns.category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\PartyChatTab\\img\\icon:16:16|t  Party Chat")
    Settings.RegisterAddOnCategory(ns.category)
end
