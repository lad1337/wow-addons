-- WhoTip Forever settings page (Settings -> WhoTip). /whotip options opens it.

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
    logo:SetTexture("Interface\\AddOns\\WhoTipForever\\img\\logo")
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

    Label(x, -16, "WhoTip Forever", "GameFontNormalLarge")
    Label(x, -40, "Shift-click a player name in chat to see their /who result in a tooltip.",
        "GameFontHighlightSmall")

    local y = -70
    for i, opt in ipairs(ns.OPTIONS) do
        local cb = CreateFrame("CheckButton", "WhoTipForever_CB" .. i, panel, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", x, y)
        _G[cb:GetName() .. "Text"]:SetText(opt.label)
        cb:SetScript("OnClick", function(self)
            ns.Set(opt.key, self:GetChecked() and true or false)
        end)
        AddTooltip(cb, opt.tip)
        refreshers[#refreshers + 1] = function() cb:SetChecked(ns.Get(opt.key)) end
        y = y - 26
    end

    y = y - 24
    local name = "WhoTipForever_Duration"
    local s = CreateFrame("Slider", name, panel, "OptionsSliderTemplate")
    s:SetPoint("TOPLEFT", x + 4, y)
    s:SetWidth(200)
    s:SetMinMaxValues(2, 30)
    s:SetValueStep(1)
    s:SetObeyStepOnDrag(true)
    _G[name .. "Low"]:SetText("2s")
    _G[name .. "High"]:SetText("30s")
    local text = _G[name .. "Text"]
    s:SetScript("OnValueChanged", function(_, v)
        v = math.floor(v + 0.5)
        text:SetText("Tooltip shows for: " .. v .. "s")
        if ns.Get("duration") ~= v then ns.Set("duration", v) end
    end)
    refreshers[#refreshers + 1] = function()
        s:SetValue(ns.Get("duration"))
        text:SetText("Tooltip shows for: " .. ns.Get("duration") .. "s")
    end

    y = y - 50
    Label(x, y, "Tip: /whotip toggles the anchor, /whotip <name> looks a player up.",
        "GameFontHighlightSmall")

    panel:SetScript("OnShow", function()
        for _, refresh in ipairs(refreshers) do refresh() end
    end)
    return panel
end

function ns.CreateOptions()
    ns.category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\WhoTipForever\\img\\icon:16:16|t  WhoTip")
    Settings.RegisterAddOnCategory(ns.category)
end
