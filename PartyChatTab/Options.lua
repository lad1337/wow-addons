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

    y = y - 40
    Label(x, y, "Tip: /partytab opens this page; /partytab keep, switch, raid, money, instance toggle from chat.",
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
