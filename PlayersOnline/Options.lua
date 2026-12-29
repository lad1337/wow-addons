-- Players Online settings page (Settings -> Players Online). /online options opens it.

local ADDON_NAME, ns = ...

local OPTIONS = {
    { key = "shown", label = "Show the label", tip = "Same as /online. While it is hidden nothing is counted." },
    { key = "locked", label = "Lock position", tip = "When unlocked, drag the label to move it." },
    { key = "background", label = "Dark background" },
}

local function Percent(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end

local function CreatePanel()
    local panel = CreateFrame("Frame")
    panel:Hide()
    local logo = panel:CreateTexture(nil, "ARTWORK")
    logo:SetTexture("Interface\\AddOns\\PlayersOnline\\img\\logo")
    logo:SetSize(64, 64)
    logo:SetPoint("TOPRIGHT", -16, -12)

    local function Label(y, text, template)
        local fs = panel:CreateFontString(nil, "ARTWORK", template or "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", 16, y)
        fs:SetJustifyH("LEFT")
        fs:SetText(text)
    end
    Label(-16, "Players Online", "GameFontNormalLarge")
    Label(-40, "How busy it is online, compared with usual.")

    local checks = {}
    for i, opt in ipairs(OPTIONS) do
        local cb = CreateFrame("CheckButton", "PlayersOnline_CB" .. i, panel, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", 16, -44 - i * 26)
        _G[cb:GetName() .. "Text"]:SetText(opt.label)
        cb:SetScript("OnClick", function(self) ns.Set(opt.key, self:GetChecked() and true or false) end)
        if opt.tip then
            cb:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(opt.tip, nil, nil, nil, nil, true)
                GameTooltip:Show()
            end)
            cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
        checks[i] = cb
    end

    local s = CreateFrame("Slider", "PlayersOnline_Scale", panel, "OptionsSliderTemplate")
    s:SetPoint("TOPLEFT", 20, -172)
    s:SetWidth(200)
    s:SetMinMaxValues(0.6, 2)
    s:SetValueStep(0.05)
    s:SetObeyStepOnDrag(true)
    PlayersOnline_ScaleLow:SetText(Percent(0.6))
    PlayersOnline_ScaleHigh:SetText(Percent(2))
    s:SetScript("OnValueChanged", function(_, v)
        v = math.floor(v / 0.05 + 0.5) * 0.05
        PlayersOnline_ScaleText:SetText("Scale: " .. Percent(v))
        if math.abs(ns.Get("scale") - v) > 0.001 then ns.Set("scale", v) end
    end)

    local button = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    button:SetSize(140, 22)
    button:SetPoint("TOPLEFT", 16, -216)
    button:SetText("Reset position")
    button:SetScript("OnClick", function()
        ns.ResetPosition()
        ns.Set("shown", true)
        checks[1]:SetChecked(true)
    end)

    Label(-252, "The game gives addons no online total, and /who stops at 50 players. So ten small groups of your\n"
        .. "faction (such as one class and race at one level) are counted every 20 minutes and compared with\n"
        .. "the earlier counts. The first five counts are for learning what is usual.\n\n"
        .. "The game takes a /who only from a click, so the searches go out with your clicks in the world.\n"
        .. "Point at the label for the level ranges.\n\n"
        .. "/online shows or hides it; /online lock, reset, status, options.")

    panel:SetScript("OnShow", function()
        for i, opt in ipairs(OPTIONS) do checks[i]:SetChecked(ns.Get(opt.key)) end
        s:SetValue(ns.Get("scale"))
        PlayersOnline_ScaleText:SetText("Scale: " .. Percent(ns.Get("scale")))
    end)
    return panel
end

function ns.CreateOptions()
    ns.category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\PlayersOnline\\img\\icon:16:16|t  Players Online")
    Settings.RegisterAddOnCategory(ns.category)
end
