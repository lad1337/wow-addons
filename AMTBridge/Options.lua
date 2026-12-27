-- AMT Bridge settings page (Settings -> AMT Bridge). /amtbridge options opens it.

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
    logo:SetTexture("Interface\\AddOns\\AMTBridge\\img\\logo")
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

    local function Check(y, name, label, tip, get, set)
        local cb = CreateFrame("CheckButton", "AMTBridge_" .. name, panel, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", x, y)
        _G[cb:GetName() .. "Text"]:SetText(label)
        cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
        AddTooltip(cb, tip)
        refreshers[#refreshers + 1] = function() cb:SetChecked(get()) end
        return cb
    end

    Label(x, -16, "AMT Bridge", "GameFontNormalLarge")
    Label(x, -40, "Advanced Market Tool's prices for addons that read Auctionator's (Forever Portfolio).",
        "GameFontHighlightSmall")

    local status = Label(x, -64, "", "GameFontHighlight", 560)
    refreshers[#refreshers + 1] = function() status:SetText(ns.StatusText()) end

    local y = -110
    Label(x, y, "Price", "GameFontNormal")
    y = y - 20
    Check(y, "BasisLowest", "Lowest buyout (what Auctionator records)",
        "The cheapest listing at each scan: the same meaning as Auctionator's prices, so flips and dips show as they would with Auctionator.",
        function() return ns.Get("basis") ~= "market" end,
        function() ns.Set("basis", "lowest") panel:GetScript("OnShow")() end)
    y = y - 26
    Check(y, "BasisMarket", "Market value (Advanced Market Tool's)",
        "AMT's market value: the realistic price from the cheapest part of the supply, so one mislisted item doesn't move it. Steadier for net worth and trends.",
        function() return ns.Get("basis") == "market" end,
        function() ns.Set("basis", "market") panel:GetScript("OnShow")() end)

    y = y - 40
    Label(x, y, "With Auctionator turned off", "GameFontNormal")
    y = y - 20
    Check(y, "NotifyScans", "Say \"scan complete\" when Advanced Market Tool finishes a full scan",
        "Addons that follow Auctionator's scans (Forever Portfolio's Market update) update right away.",
        function() return ns.Get("notifyScans") end, function(v) ns.Set("notifyScans", v) end)
    y = y - 26
    Check(y, "NotifyShared", "Also when prices from other players arrive (at most every 15 minutes)",
        "AMT gets prices other players share on its hidden channel all the time; this treats a batch of them as a scan.",
        function() return ns.Get("notifyShared") end, function(v) ns.Set("notifyShared", v) end)

    y = y - 40
    Label(x, y, "With Auctionator turned on", "GameFontNormal")
    y = y - 20
    Check(y, "FeedReal", "Write Advanced Market Tool's prices into Auctionator's database",
        "Each price AMT gets (your scans and shared ones) is saved in Auctionator's database too, and days of history Auctionator lacks are filled in from AMT's.",
        function() return ns.Get("feedReal") end, function(v) ns.Set("feedReal", v) end)

    y = y - 40
    Label(x, y, "Shopping list", "GameFontNormal")
    y = y - 20
    Check(y, "ListSync", "Put Crafter's Journal's shopping list on Advanced Market Tool's Shopping List",
        "What Crafter's Journal still needs from the auction house, kept up to date as you buy. Your own items on that list stay. Amounts you raise, lower or remove by hand stay that way until Crafter's Journal no longer needs the item (/amtbridge list reset puts them back).\n\nTurned off: its items are taken off the list again.",
        function() return ns.Get("listSync") end, function(v) ns.Set("listSync", v) end)

    y = y - 26
    Check(y, "RecipeHelp", "Profession window: show bag and bank amounts, and a button that adds missing reagents to the list",
        "Under each reagent: how many are in your bags, your bank and (bought in Advanced Market Tool) the mail. The button puts what is still missing for the recipe on Advanced Market Tool's Shopping List; for reagents you can craft, their materials.",
        function() return ns.Get("recipeHelp") end, function(v) ns.Set("recipeHelp", v) end)

    y = y - 44
    Label(x, y, "Advanced Market Tool is your auction tool; Forever Portfolio reads its prices through this bridge.\n\n"
        .. "Recommended: turn Auctionator off in the AddOns list. Advanced Market Tool then answers for it\n"
        .. "(its setting \"Prices for other addons\" must be on), and this bridge adds the price history and\n"
        .. "scan events Forever Portfolio also needs. In Forever Portfolio, Settings > Prices: Auctionator.\n\n"
        .. "With Auctionator on, both keep their own scans and this bridge adds AMT's prices to Auctionator's.", "GameFontHighlightSmall")

    panel:SetScript("OnShow", function()
        for _, refresh in ipairs(refreshers) do refresh() end
    end)
    return panel
end

function ns.CreateOptions()
    ns.category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\AMTBridge\\img\\icon:16:16|t  AMT Bridge")
    Settings.RegisterAddOnCategory(ns.category)
end
