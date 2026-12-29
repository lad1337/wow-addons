-- AMT Automations settings page (Settings -> Automations). /auto options opens it.
local ADDON_NAME, ns = ...

local function AddTooltip(widget, text)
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
    logo:SetTexture("Interface\\AddOns\\AMTAutomations\\img\\logo")
    logo:SetSize(64, 64)
    logo:SetPoint("TOPRIGHT", -16, -12)

    local refreshers = {}
    local x = 16
    local function Label(dx, y, text, template, width)
        local fs = panel:CreateFontString(nil, "ARTWORK", template or "GameFontHighlight")
        fs:SetPoint("TOPLEFT", dx, y)
        fs:SetJustifyH("LEFT")
        if width then fs:SetWidth(width); fs:SetWordWrap(true) end
        fs:SetText(text)
        return fs
    end
    local function Check(y, key, label, tip)
        local cb = CreateFrame("CheckButton", "AMTAutomations_" .. key, panel, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", x, y)
        _G[cb:GetName() .. "Text"]:SetText(label)
        cb:SetScript("OnClick", function(self) ns.Set(key, self:GetChecked() and true or false) end)
        AddTooltip(cb, tip)
        refreshers[#refreshers + 1] = function() cb:SetChecked(ns.Get(key)) end
    end
    local function Money(y, key, label, tip)
        Label(x + 4, y - 5, label)
        local e = CreateFrame("EditBox", "AMTAutomations_" .. key, panel, "InputBoxTemplate")
        e:SetSize(110, 22)
        e:SetPoint("TOPLEFT", 270, y)
        e:SetAutoFocus(false)
        e:SetMaxLetters(40)
        local out = Label(392, y - 5, "", "GameFontHighlightSmall")
        local function show()
            local t = ns.Trim(e:GetText())
            if t == "" then return out:SetText("no limit") end
            local err = ns.Price.Error(t)
            local v = not err and ns.Price.Value(t, 0)
            out:SetText(v and ("= " .. ns.MR.Money(v)) or "|cffe5534bnot an amount: nothing will be bought. Write it like 50g.|r")
        end
        local function save()
            if ns.Trim(e:GetText()) ~= ns.Get(key) then ns.Set(key, ns.Trim(e:GetText())) end
        end
        e:SetScript("OnTextChanged", show)
        e:SetScript("OnEditFocusLost", save)
        e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
        e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        AddTooltip(e, tip)
        refreshers[#refreshers + 1] = function() e:SetText(ns.Get(key)) e:SetCursorPosition(0) show() end
    end

    Label(x, -16, "AMT Automations", "GameFontNormalLarge")
    Label(x, -40, "Groups with rules for posting, cancelling and buying, on top of Advanced Market Tool.", "GameFontHighlightSmall")

    local y = -80
    Label(x, y, "Buying", "GameFontNormal")
    y = y - 22
    Money(y, "budget", "Spend at most, per auction house visit", "What the buy rules may spend until you leave the auction house. Blank: no limit.")
    y = y - 28
    Money(y, "reserve", "Always keep at least", "Buy rules never take your gold below this. Blank: no limit.")

    y = y - 46
    Label(x, y, "At the auction house", "GameFontNormal")
    y = y - 20
    Check(y, "notice", "Say in chat how much there is to do", "One line when you open the auction house, worked out from saved prices. Only when there is something to do.")
    y = y - 26
    Check(y, "autoRun", "Start checking prices right away", "As if you pressed Start. Posting, cancelling and buying still wait for your button presses.")
    y = y - 26
    Check(y, "hideCreated", "Hide \"Auction created.\" in chat", "The game repeats it for every single item. Only hidden for posts Advanced Market Tool reports itself (\"Posted 12x ...\"); auctions from other windows still show it.")

    y = y - 26
    Check(y, "vendorButton", "At a merchant: button to sell what you bought for less than it pays", "Shown on top of the merchant's window when there is something to sell. Sells only what you bought at the auction house for less than a merchant pays.")

    y = y - 46
    Label(x, y, "The \"Do next\" button", "GameFontNormal")
    y = y - 20
    Label(x, y, "The game takes one post, cancel or purchase per click or key press, so each press does the next one.\n\n"
        .. "Give it a key under Key Bindings > AMT Automations, or make a macro with\n"
        .. "|cffffd100/click AMTAutomationsGoButton|r\n\n"
        .. "|cffffd100/auto|r opens the Automations tab, |cffffd100/auto preview|r shows what would be done, anywhere.", "GameFontHighlightSmall", 600)

    local open = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    open:SetSize(150, 24)
    open:SetPoint("TOPLEFT", x, y - 100)
    open:SetText("Open Automations")
    open:SetScript("OnClick", function()
        if SettingsPanel and SettingsPanel:IsShown() then pcall(HideUIPanel, SettingsPanel) end
        ns.OpenUI()
    end)

    panel:SetScript("OnShow", function() for _, refresh in ipairs(refreshers) do refresh() end end)
    return panel
end

function ns.CreateOptions()
    ns.category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\AMTAutomations\\img\\icon:16:16|t  Automations")
    Settings.RegisterAddOnCategory(ns.category)
end
