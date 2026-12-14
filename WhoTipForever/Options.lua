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
    Label(x, -40, "Click a player name in chat to see their /who result in a window, with Whisper and Invite.",
        "GameFontHighlightSmall")

    local y = -70
    Label(x, y, "A click on a player name in chat:", "GameFontNormal")
    y = y - 20
    local radios = {}
    for i, mode in ipairs(ns.CLICK_MODES) do
        local rb = CreateFrame("CheckButton", "WhoTipForever_Click" .. i, panel, "UIRadioButtonTemplate")
        rb:SetPoint("TOPLEFT", x + 8, y)
        local label = _G[rb:GetName() .. "Text"] or rb.text
        if not label then
            label = rb:CreateFontString(nil, "ARTWORK")
            label:SetPoint("LEFT", rb, "RIGHT", 4, 0)
        end
        label:SetFontObject("GameFontHighlight")
        label:SetText(mode.label)
        rb:SetScript("OnClick", function()
            ns.Set("clickMode", mode.value)
            for _, other in ipairs(radios) do other:SetChecked(other == rb) end
        end)
        AddTooltip(rb, mode.tip)
        radios[i] = rb
        refreshers[#refreshers + 1] = function() rb:SetChecked(ns.Get("clickMode") == mode.value) end
        y = y - 22
    end
    y = y - 12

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

    y = y - 12
    local reset = CreateFrame("Button", "WhoTipForever_ResetPos", panel, "UIPanelButtonTemplate")
    reset:SetSize(160, 22)
    reset:SetPoint("TOPLEFT", x, y)
    reset:SetText("Reset window position")
    reset:SetScript("OnClick", function() SlashCmdList.WHOTIPFOREVER("reset") end)
    AddTooltip(reset, "The window opens in the default tooltip corner again, until you drag it.")

    y = y - 40
    Label(x, y, "Tip: /whotip toggles cursor / last position, /whotip click cycles the click, /whotip <name> looks a player up.",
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
