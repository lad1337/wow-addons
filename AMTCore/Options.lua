-- AMT Core settings page (Settings -> AMT Core). /amt or /amtcore opens it.
local ADDON_NAME, MR = ...
local H = MR.Headless

local GREY, GREEN, YELLOW = "|cff9d9d9d", "|cff33dd55", "|cffffd100"

local function yes(v, onText, offText)
    return v and (GREEN .. (onText or "yes") .. "|r") or (GREY .. (offText or "no") .. "|r")
end

local function standIns()
    local auc = Auctionator ~= nil and Auctionator == MR.AuctionatorStandIn
    local aucNote = auc and "answered by AMT Core" or (Auctionator and "Auctionator itself (or AMT Bridge)" or "off")
    local tsm = H.TSMStandInActive and H.TSMStandInActive()
    local tsmNote = tsm and "answered by AMT Core" or (TSM_API and "TradeSkillMaster itself" or "off")
    return string.format("For other addons:  Auctionator prices %s  ·  TSM prices %s",
        (auc and GREEN or YELLOW) .. aucNote .. "|r", (tsm and GREEN or YELLOW) .. tsmNote .. "|r")
end

function H.StatusText()
    if MR.standDown then
        return YELLOW .. "Advanced Market Tool is turned on, so it does the work and AMT Core stays asleep.|r\n"
            .. "Its prices still reach TSM readers through AMT Core. To use AMT Core instead, turn Advanced Market Tool\n"
            .. "off in the AddOns list and /reload: AMT's data is copied to AMT Core each time you log out or /reload.\n\n"
            .. standIns()
    end
    if not (MR.db and MR.market) then return GREY .. "Starting..." .. "|r" end
    local lines = {}
    lines[#lines + 1] = string.format("Engine: Advanced Market Tool %s  ·  market %s", tostring(MR.version), MR:MarketLabel())

    local ok, cov = pcall(MR.Share.CountCoverage, MR.Share)
    cov = ok and cov or { total = 0, fresh = 0, shared = 0, share = 0 }
    lines[#lines + 1] = string.format("Prices: %s items, %d%% updated in the last 2 hours (%s from other players)  ·  last full scan %s",
        MR.Commas(cov.total), math.floor(cov.share * 100 + 0.5), MR.Commas(cov.shared), MR.Ago(MR.market.lastFull))

    local okS, st = pcall(MR.Share.Status, MR.Share)
    if okS and st then
        local net = st.mode
        if st.paused then net = net .. GREY .. " (paused: " .. st.paused .. ")|r" end
        lines[#lines + 1] = string.format("Network: %s  ·  realm channel %s  ·  %d players heard in the last hour  ·  %s prices taken from them",
            net, st.channel, st.peers or 0, MR.Commas(st.updated or 0))
    end

    local S = MR.Scanner
    local scan = S.state ~= "idle" and (S.status ~= "" and S.status or S.state) or (S.ahOpen and "idle at the auction house" or "idle")
    lines[#lines + 1] = string.format("Scanner: %s  ·  read from other addons: %d full scans, %d searches",
        scan, H.foreignScans or 0, H.searchesRead or 0)
    lines[#lines + 1] = standIns()
    return table.concat(lines, "\n")
end

local function AddTooltip(widget, text)
    if not text then return end
    widget:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(text, nil, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function setting(key) return MR.db and MR.db.settings and MR.db.settings[key] end
local function set(key, v)
    if not (MR.db and MR.db.settings) then return end
    MR.db.settings[key] = v
    MR:Fire("SETTINGS_CHANGED")
end

local function CreatePanel()
    local panel = CreateFrame("Frame")
    panel:Hide()
    local logo = panel:CreateTexture(nil, "ARTWORK")
    logo:SetTexture("Interface\\AddOns\\AMTCore\\img\\logo")
    logo:SetSize(64, 64)
    logo:SetPoint("TOPRIGHT", -16, -12)

    local refreshers, controls = {}, {}
    local x = 16

    local function Label(dx, y, text, template, width)
        local fs = panel:CreateFontString(nil, "ARTWORK", template or "GameFontHighlight")
        fs:SetPoint("TOPLEFT", dx, y)
        fs:SetJustifyH("LEFT")
        if width then fs:SetWidth(width); fs:SetWordWrap(true) end
        fs:SetText(text)
        return fs
    end

    local function Check(dx, y, name, label, tip, get, onSet)
        local cb = CreateFrame("CheckButton", "AMTCore_" .. name, panel, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", dx, y)
        _G[cb:GetName() .. "Text"]:SetText(label)
        cb:SetScript("OnClick", function(self)
            onSet(self:GetChecked() and true or false)
            panel:GetScript("OnShow")()
        end)
        AddTooltip(cb, tip)
        refreshers[#refreshers + 1] = function() cb:SetChecked(get() and true or false) end
        controls[#controls + 1] = cb
        return cb
    end
    local function Setting(dx, y, key, label, tip, reload)
        return Check(dx, y, key, label .. (reload and (GREY .. "  (/reload)|r") or ""), tip,
            function() return setting(key) ~= false end, function(v) set(key, v) end)
    end

    Label(x, -16, "AMT Core", "GameFontNormalLarge")
    Label(x, -40, "Advanced Market Tool's prices and price-sharing network in the background, without its window.",
        "GameFontHighlightSmall")

    local status = Label(x, -62, "", "GameFontHighlightSmall", 600)
    status:SetSpacing(3)
    refreshers[#refreshers + 1] = function() status:SetText(H.StatusText()) end

    local y = -166
    Label(x, y, "Price sharing with other players", "GameFontNormal")
    y = y - 20
    local SHARE = { { "off", "Off" }, { "guild", "Guild only" }, { "realm", "Guild and realm (hidden channel)" } }
    local dx = x
    for _, m in ipairs(SHARE) do
        Check(dx, y, "Share_" .. m[1], m[2],
            m[1] == "realm" and "Everyone on this auction house who runs Advanced Market Tool or AMT Core shares prices on a hidden channel: you get their scans and they get yours."
                or (m[1] == "guild" and "Only your guild's addon channel." or "No sharing: only your own scans and searches."),
            function() return (setting("share") or "off") == m[1] end, function() set("share", m[1]) end)
        dx = dx + (m[1] == "realm" and 0 or 130)
    end

    y = y - 34
    Label(x, y, "Scanning", "GameFontNormal")
    y = y - 20
    Setting(x, y, "autoScan", "Full scan when you're idle at the auction house (at most every 45 minutes)",
        "Starts once you haven't searched, posted or bought for 45 seconds, so it never gets in the way of your auction window. The server allows one full scan per 15 minutes, shared by all addons.")
    y = y - 24
    Setting(x + 20, y, "skipFreshScan", "Skip it while most prices are fresh anyway",
        "No full scan while 75% of prices are under 2 hours old (usually thanks to other players' scans).")
    y = y - 24
    Setting(x, y, "passiveScan", "Read the full scans and searches other addons make (Auctionator, Blizzard's)",
        "Their full scans and the listings of items you look at are saved as prices and passed on to other players, like Advanced Market Tool's own.")

    y = y - 34
    Label(x, y, "Prices for other addons", "GameFontNormal")
    y = y - 20
    Setting(x, y, "auctionatorPrices", "Answer for Auctionator while it's turned off", "Addons that read Auctionator.API get these prices. AMT Bridge adds Auctionator's price history on top.", true)
    y = y - 24
    Setting(x, y, "tsmPrices", "Answer for TradeSkillMaster while it's turned off",
        "TSM_API: DBMarket (market value), DBMinBuyout (lowest buyout), DBRecent, DBHistorical and the region averages (this market's 30 days), VendorSell; also custom prices like first(DBMinBuyout, DBMarket).", true)

    y = y - 34
    Label(x, y, "Your auctions", "GameFontNormal")
    y = y - 20
    Setting(x, y, "undercutAlert", "Tell me when my auctions are undercut", "Checked against new prices, also the ones other players share.")
    y = y - 24
    Setting(x, y, "priceDropAlert", "Tell me when something I bought drops 10% below what I paid")
    y = y - 24
    Setting(x, y, "shareBuys", "Share my purchases (no names)", "Helps everyone's sales estimates.")
    y = y - 24
    Setting(x, y, "chatMessages", "Chat messages (scan complete, money in the mail, ...)")

    y = y - 36
    local scanBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    scanBtn:SetSize(130, 22)
    scanBtn:SetPoint("TOPLEFT", x, y)
    scanBtn:SetText("Full scan now")
    scanBtn:SetScript("OnClick", function() MR.Scanner:StartFullScan(true) end)
    AddTooltip(scanBtn, "Needs the auction house open; once per 15 minutes.")
    controls[#controls + 1] = scanBtn
    local bagBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    bagBtn:SetSize(160, 22)
    bagBtn:SetPoint("LEFT", scanBtn, "RIGHT", 8, 0)
    bagBtn:SetText("Update my bag prices")
    bagBtn:SetScript("OnClick", function() MR.Bags:UpdatePrices() end)
    AddTooltip(bagBtn, "At the auction house: searches your bag items. Elsewhere: asks other players for newer prices.")
    controls[#controls + 1] = bagBtn
    local mapBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    mapBtn:SetSize(120, 22)
    mapBtn:SetPoint("LEFT", bagBtn, "RIGHT", 8, 0)
    mapBtn:SetText("Network map")
    mapBtn:SetScript("OnClick", function() H:ToggleMap() end)
    AddTooltip(mapBtn, "Advanced Market Tool's network map: who is sharing what right now, plus a column of numbers.")
    Label(x, y - 30, "/amt map · scan · bags · status · share · sales", "GameFontDisableSmall")

    local elapsed = 0
    panel:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 2 then return end
        elapsed = 0
        status:SetText(H.StatusText())
    end)
    panel:SetScript("OnShow", function()
        elapsed = 0
        for _, refresh in ipairs(refreshers) do refresh() end
        for _, c in ipairs(controls) do
            if MR.standDown then c:Disable() else c:Enable() end
        end
    end)
    return panel
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function()
    if not (Settings and Settings.RegisterCanvasLayoutCategory) then return end
    H.category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\AMTCore\\img\\icon:16:16|t  AMT Core")
    Settings.RegisterAddOnCategory(H.category)
end)
