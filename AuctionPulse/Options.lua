-- Auction Pulse settings page (Settings -> Auction Pulse). /apulse options opens it.

local ADDON_NAME, ns = ...

local OPTIONS = {
    { key = "shown", label = "Show the widget", tip = "Same as /apulse." },
    { key = "locked", label = "Lock position", tip = "When unlocked, drag the widget by its header to move it." },
    { key = "hideEmpty", label = "Hide when there's nothing to show",
      tip = "Hides the widget while you have no auctions and no sold money on the way." },
    { key = "hideCombat", label = "Hide in combat" },
    { key = "showSold", label = "Show sold auctions",
      tip = "Lists sold auctions with a countdown until the money reaches your mailbox." },
    { key = "showOnline", label = "Show how busy it is online",
      tip = "Compares your faction's players online with your earlier counts, from about 10 small /who searches every 20 minutes. They go out with your clicks in the world. Level ranges are in the header's tooltip." },
}

local function AddTooltip(widget, text)
    if not text then return end
    widget:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(text, nil, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function Slider(panel, name, x, y, label, minV, maxV, step, key, fmt)
    local s = CreateFrame("Slider", name, panel, "OptionsSliderTemplate")
    s:SetPoint("TOPLEFT", x, y)
    s:SetWidth(200)
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(step)
    s:SetObeyStepOnDrag(true)
    _G[name .. "Low"]:SetText(fmt(minV))
    _G[name .. "High"]:SetText(fmt(maxV))
    local text = _G[name .. "Text"]
    s:SetScript("OnValueChanged", function(self, v)
        v = math.floor(v / step + 0.5) * step
        text:SetText(label .. ": " .. fmt(v))
        if ns.Get(key) ~= v then ns.Set(key, v) end
    end)
    return function()
        s:SetValue(ns.Get(key))
        text:SetText(label .. ": " .. fmt(ns.Get(key)))
    end
end

local function CreatePanel()
    local panel = CreateFrame("Frame")
    panel:Hide()
    local logo = panel:CreateTexture(nil, "ARTWORK")
    logo:SetTexture("Interface\\AddOns\\AuctionPulse\\img\\logo")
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

    Label(x, -16, "Auction Pulse", "GameFontNormalLarge")
    Label(x, -40, "Your auctions and how they're doing, from Advanced Market Tool's prices.",
        "GameFontHighlightSmall")

    local y = -70
    for i, opt in ipairs(OPTIONS) do
        local cb = CreateFrame("CheckButton", "AuctionPulse_CB" .. i, panel, "InterfaceOptionsCheckButtonTemplate")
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
    refreshers[#refreshers + 1] = Slider(panel, "AuctionPulse_Scale", x + 4, y, "Scale", 0.6, 1.6, 0.05, "scale",
        function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end)
    y = y - 50
    refreshers[#refreshers + 1] = Slider(panel, "AuctionPulse_Rows", x + 4, y, "Items shown", 3, 25, 1, "maxRows",
        function(v) return tostring(math.floor(v + 0.5)) end)

    y = y - 44
    local button = CreateFrame("Button", "AuctionPulse_ResetPos", panel, "UIPanelButtonTemplate")
    button:SetSize(140, 22)
    button:SetPoint("TOPLEFT", x, y)
    button:SetText("Reset position")
    button:SetScript("OnClick", function()
        ns.ResetPosition()
        ns.Set("shown", true)
    end)

    y = y - 36
    Label(x, y, "The widget shows the auctions Advanced Market Tool saw at your last auction house visit,\n"
        .. "checked against every price it gets since - your scans and the ones other players share.\n"
        .. "Red: someone listed cheaper since you posted. Green: you're the lowest. Orange: no new prices yet.\n"
        .. "Click an item to open it in Advanced Market Tool, Shift-click to link it. Click a section to fold it.\n"
        .. "Click the header to fold the widget, right-click it for these settings.\n\n"
        .. "/apulse shows or hides it; /apulse lock, reset, options.", "GameFontHighlightSmall")

    panel:SetScript("OnShow", function()
        for _, refresh in ipairs(refreshers) do refresh() end
    end)
    return panel
end

function ns.CreateOptions()
    ns.category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\AuctionPulse\\img\\icon:16:16|t  Auction Pulse")
    Settings.RegisterAddOnCategory(ns.category)
end
