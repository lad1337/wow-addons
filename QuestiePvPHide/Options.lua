-- Options panel: Esc > Options > AddOns > PvP Hide, or /pvphide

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
    local refreshers = {}
    local count = 0
    local x = 16

    local function Label(dx, y, text, template)
        local fs = panel:CreateFontString(nil, "ARTWORK", template or "GameFontHighlight")
        fs:SetPoint("TOPLEFT", dx, y)
        fs:SetJustifyH("LEFT")
        fs:SetText(text)
        return fs
    end

    local function Checkbox(dx, y, text, tooltip, get, set)
        count = count + 1
        local cb = CreateFrame("CheckButton", "QuestiePvPHide_CB" .. count, panel, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", dx, y)
        _G[cb:GetName() .. "Text"]:SetText(text)
        cb:SetScript("OnClick", function(self)
            set(self:GetChecked() and true or false)
            ns.Refresh()
        end)
        AddTooltip(cb, tooltip)
        refreshers[#refreshers + 1] = function() cb:SetChecked(get()) end
        return cb
    end

    local db = function() return QuestiePvPHideDB end

    local logo = panel:CreateTexture(nil, "ARTWORK")
    logo:SetSize(96, 96)
    logo:SetPoint("TOPRIGHT", -24, -8)
    logo:SetTexture("Interface\\AddOns\\QuestiePvPHide\\img\\logo")

    Label(x, -16, "PvP Hide", "GameFontNormalLarge")
    Label(x, -40, "Hides the chosen frames while you're in a PvP fight. They come back when combat ends.",
        "GameFontHighlightSmall"):SetWidth(480)

    -- When does a fight count as PvP
    local y = -70
    Label(x, y, "Count a fight as PvP when", "GameFontNormal")
    y = y - 22
    Checkbox(x, y, "In a battleground or arena",
        "Any combat inside a battleground or arena.",
        function() return db().detectInstance end, function(v) db().detectInstance = v end)
    y = y - 26
    Checkbox(x, y, "Fighting enemy players in the world",
        "Your target or focus is an enemy player, or an enemy player whose nameplate you can see is targeting you.",
        function() return db().detectWorld end, function(v) db().detectWorld = v end)

    -- What to hide
    y = y - 40
    Label(x, y, "Hide during PvP combat", "GameFontNormal")
    y = y - 22
    for _, item in ipairs(ns.ITEMS) do
        local exists = false
        for _, frame in pairs(item.frames()) do
            if frame then exists = true break end
        end
        -- Questie's tracker and Bartender4's bars are created after this panel: always list them
        if exists or item.key == "questie" or item.key == "bags" or item.key == "micromenu" then
            local key = item.key
            Checkbox(x, y, item.label, nil,
                function() return db().hide[key] end, function(v) db().hide[key] = v end)
            y = y - 26
        end
    end

    -- Any other frame by name
    y = y - 14
    Label(x, y, "Other frames (names separated by spaces or commas)", "GameFontNormal")
    y = y - 16
    Label(x, y, "Type /fstack in game and hover a frame to see its name. Example: PlayerFrame DBT_Bar_1",
        "GameFontHighlightSmall")
    y = y - 18
    local edit = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    edit:SetPoint("TOPLEFT", x + 6, y)
    edit:SetSize(500, 22)
    edit:SetAutoFocus(false)
    edit:SetMaxLetters(1000)
    local function SaveEdit(self)
        db().custom = self:GetText() or ""
        ns.Refresh()
    end
    edit:SetScript("OnEnterPressed", function(self) SaveEdit(self) self:ClearFocus() end)
    edit:SetScript("OnEditFocusLost", SaveEdit)
    edit:SetScript("OnEscapePressed", function(self)
        self:SetText(db().custom)
        self:ClearFocus()
    end)
    refreshers[#refreshers + 1] = function() edit:SetText(db().custom) end

    -- Preview
    y = y - 40
    local test = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    test:SetSize(200, 26)
    test:SetPoint("TOPLEFT", x, y)
    test:SetText("Test: hide for 5 seconds")
    AddTooltip(test, "Hides everything selected for 5 seconds so you can check it. Only works out of combat. Close the options window to see it.")
    test:SetScript("OnClick", function() ns.Test(5) end)

    panel:SetScript("OnShow", function()
        for _, refresh in ipairs(refreshers) do refresh() end
    end)
    return panel
end

function ns.CreateOptions()
    local category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\QuestiePvPHide\\img\\icon:16:16|t  PvP Hide")
    Settings.RegisterAddOnCategory(category)

    SLASH_QUESTIEPVPHIDE1 = "/pvphide"
    SlashCmdList.QUESTIEPVPHIDE = function() Settings.OpenToCategory(category:GetID()) end
end

-- Minimap addon menu (## AddonCompartmentFunc in the .toc)
function QuestiePvPHide_OnAddonCompartmentClick()
    local open = SlashCmdList and SlashCmdList.QUESTIEPVPHIDE
    if open then open("") end
end
