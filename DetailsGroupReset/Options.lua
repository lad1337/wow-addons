-- Details Group Reset settings page (Settings -> Details Reset). /detailsreset opens it.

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
    logo:SetTexture("Interface\\AddOns\\DetailsGroupReset\\img\\logo")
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

    Label(x, -16, "Details Group Reset", "GameFontNormalLarge")
    Label(x, -40, "The Details! damage meter starts over when you join a group, not on every fight.",
        "GameFontHighlightSmall")

    local y = -70
    for i, opt in ipairs(ns.OPTIONS) do
        local cb = CreateFrame("CheckButton", "DetailsGroupReset_CB" .. i, panel, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", x, y)
        _G[cb:GetName() .. "Text"]:SetText(opt.label)
        cb:SetScript("OnClick", function(self)
            ns.Set(opt.key, self:GetChecked() and true or false)
        end)
        AddTooltip(cb, opt.tip)
        refreshers[#refreshers + 1] = function() cb:SetChecked(ns.Get(opt.key)) end
        y = y - 26
    end

    y = y - 16
    local button = CreateFrame("Button", "DetailsGroupReset_ResetNow", panel, "UIPanelButtonTemplate")
    button:SetSize(140, 22)
    button:SetPoint("TOPLEFT", x, y)
    button:SetText("Reset Details now")
    button:SetScript("OnClick", function() ns.Reset("Details data reset.") end)
    AddTooltip(button, "Clears all Details segments and the overall data (waits until the fight ends).")

    y = y - 40
    Label(x, y, "Tip: /detailsreset opens this page; /detailsreset now, join, overall, keep, quiet from chat.",
        "GameFontHighlightSmall")

    panel:SetScript("OnShow", function()
        for _, refresh in ipairs(refreshers) do refresh() end
    end)
    return panel
end

function ns.CreateOptions()
    ns.category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\DetailsGroupReset\\img\\icon:16:16|t  Details Reset")
    Settings.RegisterAddOnCategory(ns.category)
end
