-- Auction Pulse: a small widget with your auctions and how they're doing.
--
-- All data comes from Advanced Market Tool (AMT): the auctions it saved at
-- your last auction house visit, and the prices it keeps getting - your own
-- scans and the ones other players share on its hidden channel - so the
-- widget stays current away from the auction house. Nothing here talks to
-- the auction house itself.
--
-- /apulse           show / hide the widget
-- /apulse lock      lock / unlock its position
-- /apulse reset     move it back to the middle of the screen
-- /apulse options   open the settings page (Options.lua)

local ADDON_NAME, ns = ...
local MR = _G.AdvancedMarketTool

ns.DEFAULTS = {
    shown = true,       -- widget visible (the toggle)
    locked = false,     -- can't be dragged
    collapsed = false,  -- title bar only
    hideEmpty = true,   -- hide while you have no auctions and no sold money on the way
    hideCombat = true,  -- hide in combat
    showSold = true,    -- list sold auctions with the mail countdown
    scale = 1,
    maxRows = 12,
}

local db
local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffe5b73bAuction Pulse:|r " .. msg)
end
ns.Print = Print

local GREEN, RED, YELLOW, GREY, ORANGE = "|cff4fc35a", "|cffe5534b", "|cffffd100", "|cff888888", "|cffff9933"

local function round(v) return math.floor((v or 0) + 0.5) end

local function Ready()
    return MR and MR.db and MR.market and MR.Sales and MR.Database and MR.Undercut and true or false
end

local function Short(c)
    if not c then return GREY .. "--|r" end
    return MR.MoneyShort(c)
end

local function Full(c)
    if not c then return GREY .. "--|r" end
    return MR.Money(c)
end

local function LeftText(sec)
    if not sec then return "" end
    if sec <= 0 then return "ended" end
    if sec >= 86400 then return math.floor(sec / 86400) .. "d" end
    if sec >= 3600 then return math.floor(sec / 3600) .. "h" end
    return math.max(1, math.floor(sec / 60)) .. "m"
end

local function ItemName(id, link)
    local name = MR.Database:Name(id)
    if not name and type(link) == "string" then name = link:match("%[(.-)%]") end
    return name or ("Item " .. id)
end

local function ItemLook(id)
    local it = MR.Database:Item(id)
    local info = MR.ItemInfo(id)
    local quality = (it and it.q) or (info and info.quality)
    local texture = (it and it.tx) or (info and info.texture) or MR.ItemIcon(id)
    return texture, quality
end

-- Your price as a percent of market value: above 100% sells slower.
local function PctText(unit, value)
    if not unit or not value or value <= 0 then return GREY .. "--|r" end
    local pct = round(unit / value * 100)
    local color = pct <= 100 and GREEN or (pct <= 125 and YELLOW or RED)
    return color .. pct .. "%|r"
end

---------------------------------------------------------------------------
-- Data: your auctions grouped by item, with how each group is doing.
---------------------------------------------------------------------------
local STATE_ORDER = { undercut = 1, unknown = 2, lowest = 3, sold = 4, ended = 5 }

local function Collect()
    local DB, Sales, U = MR.Database, MR.Sales, MR.Undercut
    local now = time()
    local active = Sales:Active()

    -- Your own prices per item, so they're never taken for a competitor.
    local mineBy = {}
    for _, a in ipairs(active) do
        if a.itemID and a.unit then
            mineBy[a.itemID] = mineBy[a.itemID] or {}
            mineBy[a.itemID][round(a.unit)] = true
        end
    end

    -- Sold auctions whose money is on the way. Sales heard in chat and not
    -- yet seen on the auction house list (no id) are still in the saved
    -- active list: count them per item to mark those as sold.
    local sold, heardBy = {}, {}
    for _, r in ipairs(Sales:List()) do
        sold[#sold + 1] = r
        if not r.id then
            local key = r.itemID or r.name
            if key then heardBy[key] = heardBy[key] or {} ; table.insert(heardBy[key], r.sold or 0) end
        end
    end

    local groups, byItem = {}, {}
    local summary = { n = 0, undercut = 0, listed = 0, market = 0, fresh = nil }
    for _, a in ipairs(active) do
        local id = a.itemID
        if id then
            local g = byItem[id]
            if not g then
                g = { itemID = id, link = a.link, auctions = {}, n = 0, qty = 0, undercut = 0, sold = 0 }
                byItem[id] = g
                groups[#groups + 1] = g
            end
            g.auctions[#g.auctions + 1] = a
            g.n = g.n + 1
            g.qty = g.qty + (a.qty or 1)
            g.buyout = (g.buyout or 0) + (a.buyout or 0)
            if a.unit and (not g.mine or a.unit < g.mine) then g.mine = a.unit end
            if a.unit and (not g.mineHigh or a.unit > g.mineHigh) then g.mineHigh = a.unit end
            if a.ends then
                local left = a.ends - now
                if not g.left or left < g.left then g.left = left end
            end
            -- Lowest price from other sellers seen since this auction went up.
            local low, when = U.Lowest(a, mineBy[id] or {})
            if low and (not g.low or low < g.low) then g.low, g.lowWhen = low, when end
            if low and a.unit and low < round(a.unit) then g.undercut = g.undercut + 1 end
        end
    end

    for _, g in ipairs(groups) do
        local id = g.itemID
        g.name = ItemName(id, g.link)
        g.value = DB:Value(id)
        g.stats = DB:Stats(id)
        g.listings = DB:Listings(id)
        -- Newest price data we have for the item, from anyone.
        local ts = g.stats and g.stats.ts
        if g.listings and g.listings.ts and (not ts or g.listings.ts > ts) then ts = g.listings.ts end
        g.ts = ts
        if ts and (not summary.fresh or ts > summary.fresh) then summary.fresh = ts end

        local earliest = math.huge
        for _, a in ipairs(g.auctions) do earliest = math.min(earliest, a.seen or 0) end
        for _, key in ipairs({ id, g.name }) do
            for _, t in ipairs(heardBy[key] or {}) do
                if t >= earliest then g.sold = g.sold + 1 end
            end
            heardBy[key] = nil -- count a sale once (by id or by name)
        end
        g.sold = math.min(g.sold, g.n)

        if g.sold >= g.n then
            g.state = "sold"
        elseif g.left and g.left <= 0 then
            g.state = "ended"
        elseif g.undercut > 0 then
            g.state = "undercut"
        elseif g.low then
            g.state = "lowest"
        else
            g.state = "unknown"
        end

        if g.state ~= "sold" and g.state ~= "ended" then
            local live = g.n - g.sold
            summary.n = summary.n + live
            if g.state == "undercut" then summary.undercut = summary.undercut + g.undercut end
            summary.listed = summary.listed + (g.buyout or 0)
            if g.value then summary.market = summary.market + g.value * g.qty end
        end
    end

    table.sort(groups, function(x, y)
        local ox, oy = STATE_ORDER[x.state] or 9, STATE_ORDER[y.state] or 9
        if ox ~= oy then return ox < oy end
        return x.name < y.name
    end)

    local onWay, onWayN, nextMail = 0, 0, nil
    for _, r in ipairs(sold) do
        local left = (r.eta or 0) - now
        if left > 0 then
            onWay, onWayN = onWay + (r.total or 0), onWayN + 1
            if not nextMail or left < nextMail then nextMail = left end
        end
    end
    summary.onWay, summary.onWayN, summary.nextMail = onWay, onWayN, nextMail
    return groups, sold, summary
end

---------------------------------------------------------------------------
-- The widget
---------------------------------------------------------------------------
local WIDTH, ROW_H, HEAD_H, COLHEAD_H, FOOT_H = 330, 18, 22, 14, 18
local COL_STATUS, COL_PCT, COL_MINE = 96, 38, 54

local frame, rows, title, summaryText, footLeft, footRight, colHead, collapseBtn = nil, {}, nil, nil, nil, nil, nil, nil
local dirty = true
local inCombat = false
local lastRows = {}

local function SavePosition()
    local point, _, relPoint, x, y = frame:GetPoint(1)
    db.point = { point, relPoint, x, y }
end

local function ApplyPosition()
    frame:ClearAllPoints()
    local p = db.point
    if p and p[1] then
        frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 300, 100)
    end
end

local function SmallButton(parent, text, tip)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(16, 16)
    b.t = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.t:SetAllPoints()
    b.t:SetText(text)
    b:SetScript("OnEnter", function(self)
        self.t:SetTextColor(1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(tip)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self)
        self.t:SetTextColor(1, 0.82, 0)
        GameTooltip:Hide()
    end)
    return b
end

local function GroupTooltip(row, g)
    GameTooltip:SetOwner(row, "ANCHOR_LEFT")
    local texture, quality = ItemLook(g.itemID)
    local _, _, _, hex = MR.QualityColor(quality)
    GameTooltip:AddLine((hex or "|cffffffff") .. g.name .. "|r")
    GameTooltip:AddDoubleLine("Your price each", g.mineHigh and g.mineHigh ~= g.mine
        and (Full(g.mine) .. " - " .. Full(g.mineHigh)) or Full(g.mine), 1, 1, 1, 1, 1, 1)
    if g.low then
        local color = g.state == "undercut" and RED or GREEN
        GameTooltip:AddDoubleLine("Lowest other seller", color .. MR.Money(g.low) .. "|r " .. GREY .. "(" .. MR.Ago(g.lowWhen) .. ")|r",
            1, 1, 1, 1, 1, 1)
    else
        local st = g.stats
        GameTooltip:AddDoubleLine("Lowest other seller", GREY .. "no prices since you posted|r", 1, 1, 1, 1, 1, 1)
        if st and st.min then
            GameTooltip:AddDoubleLine("  last known lowest", Full(st.min) .. " " .. GREY .. "(" .. MR.Ago(st.ts) .. ")|r",
                0.7, 0.7, 0.7, 1, 1, 1)
        end
    end
    GameTooltip:AddDoubleLine("Market value", Full(g.value) .. "  " .. PctText(g.mine, g.value), 1, 1, 1, 1, 1, 1)
    local st = g.stats
    if st then
        if st.avg7 then GameTooltip:AddDoubleLine("7-day average", Full(st.avg7), 1, 1, 1, 1, 1, 1) end
        if st.trend then
            local pct = round(st.trend * 100)
            GameTooltip:AddDoubleLine("Trend vs last week", (pct >= 0 and (GREEN .. "+") or RED) .. pct .. "%|r", 1, 1, 1, 1, 1, 1)
        end
        if st.qty and st.qty > 0 then
            GameTooltip:AddDoubleLine("On the market", MR.Commas(st.qty) .. " in " .. MR.Commas(st.num or 0) .. " auctions",
                1, 1, 1, 1, 1, 1)
        end
    end
    if g.ts then
        local src = g.listings and g.listings.ts == g.ts and MR.Database.ListingSource
            and (" " .. MR.Database.ListingSource(g.listings)) or ""
        GameTooltip:AddDoubleLine("Prices updated", MR.Ago(g.ts) .. src, 1, 1, 1, 0.7, 0.7, 0.7)
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Your auctions", 1, 0.82, 0)
    local now = time()
    for i, a in ipairs(g.auctions) do
        if i > 8 then
            GameTooltip:AddLine(GREY .. "... and " .. (#g.auctions - 8) .. " more|r")
            break
        end
        local left = a.ends and (a.ends - now)
        local mark = ""
        if g.low and a.unit and g.low < round(a.unit) then mark = RED .. " undercut|r" end
        GameTooltip:AddDoubleLine("x" .. (a.qty or 1) .. " at " .. Full(a.unit) .. mark,
            left and (left > 0 and (LeftText(left) .. " left") or "ended") or "", 1, 1, 1, 0.7, 0.7, 0.7)
    end
    if g.sold > 0 then
        GameTooltip:AddLine(GREEN .. g.sold .. " sold since your last auction house visit|r")
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(GREY .. "Click: open in Advanced Market Tool. Shift-click: link in chat.|r")
    GameTooltip:Show()
end

local function SoldTooltip(row, r)
    GameTooltip:SetOwner(row, "ANCHOR_LEFT")
    GameTooltip:AddLine(r.name or (r.itemID and ItemName(r.itemID)) or "Sold item")
    if r.qty then GameTooltip:AddDoubleLine("Quantity", MR.Commas(r.qty), 1, 1, 1, 1, 1, 1) end
    if r.total then GameTooltip:AddDoubleLine("Paid", Full(r.total), 1, 1, 1, 1, 1, 1) end
    local clock = function(t) return MR.TimeOfDay and MR.TimeOfDay(t) or date("%H:%M", t) end
    if r.sold then GameTooltip:AddDoubleLine("Sold", clock(r.sold), 1, 1, 1, 1, 1, 1) end
    if r.eta then
        GameTooltip:AddDoubleLine(r.exact and "Money arrives" or "Money arrives by", clock(r.eta), 1, 1, 1, 1, 1, 1)
    end
    GameTooltip:Show()
end

local function OpenItem(id, link)
    if IsModifiedClick and IsModifiedClick("CHATLINK") then
        local l = link or (MR.ItemInfo(id) and MR.ItemInfo(id).link)
        if l and ChatEdit_InsertLink then ChatEdit_InsertLink(l) end
        return
    end
    if MR.MainFrame and MR.MainFrame.ShowItem then
        local ok, err = pcall(MR.MainFrame.ShowItem, MR.MainFrame, id)
        if not ok then Print("couldn't open the item: " .. tostring(err)) end
    end
end

local function CreateRow(i)
    local row = CreateFrame("Button", nil, frame)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, -(HEAD_H + COLHEAD_H + (i - 1) * ROW_H))
    row:SetPoint("RIGHT", frame, "RIGHT", -4, 0)
    row:RegisterForClicks("LeftButtonUp")

    row.hl = row:CreateTexture(nil, "HIGHLIGHT")
    row.hl:SetAllPoints()
    row.hl:SetColorTexture(1, 1, 1, 0.08)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", 2, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.status = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.status:SetPoint("RIGHT", -2, 0)
    row.status:SetWidth(COL_STATUS)
    row.status:SetJustifyH("RIGHT")

    row.pct = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.pct:SetPoint("RIGHT", row.status, "LEFT", -4, 0)
    row.pct:SetWidth(COL_PCT)
    row.pct:SetJustifyH("RIGHT")

    row.mine = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.mine:SetPoint("RIGHT", row.pct, "LEFT", -4, 0)
    row.mine:SetWidth(COL_MINE)
    row.mine:SetJustifyH("RIGHT")

    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
    row.name:SetPoint("RIGHT", row.mine, "LEFT", -4, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row:SetScript("OnEnter", function(self)
        if self.group then GroupTooltip(self, self.group)
        elseif self.sale then SoldTooltip(self, self.sale) end
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row:SetScript("OnClick", function(self)
        local id = (self.group and self.group.itemID) or (self.sale and self.sale.itemID)
        if id then OpenItem(id, (self.group and self.group.link) or (self.sale and self.sale.link)) end
    end)
    rows[i] = row
    return row
end

local function SetRow(i, kind, data)
    local row = rows[i] or CreateRow(i)
    row.group, row.sale = nil, nil
    row.icon:Show()
    row.name:SetTextColor(1, 1, 1)
    row.mine:SetText("")
    row.pct:SetText("")
    row.status:SetText("")
    row:EnableMouse(kind ~= "label")

    if kind == "label" then
        row.icon:Hide()
        row.name:SetPoint("LEFT", row, "LEFT", 2, 0)
        row.name:SetText(data)
    else
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
    end

    if kind == "group" then
        local g = data
        row.group = g
        local texture, quality = ItemLook(g.itemID)
        row.icon:SetTexture(texture or 134400)
        local _, _, _, hex = MR.QualityColor(quality)
        local live = g.n - g.sold
        local count = live > 1 and (" " .. GREY .. "x" .. live .. "|r") or ""
        row.name:SetText((hex or "|cffffffff") .. g.name .. "|r" .. count)
        row.name:SetAlpha((g.state == "sold" or g.state == "ended") and 0.6 or 1)
        row.mine:SetText(Short(g.mine))
        row.pct:SetText(PctText(g.mine, g.value))
        local s
        if g.state == "undercut" then
            s = RED .. Short(g.low) .. "|r"
            if g.n > 1 then s = RED .. g.undercut .. "/" .. g.n .. "|r " .. s end
            s = s .. " " .. GREY .. LeftText(g.left) .. "|r"
        elseif g.state == "lowest" then
            s = GREEN .. "lowest|r " .. GREY .. LeftText(g.left) .. "|r"
        elseif g.state == "sold" then
            s = GREEN .. "sold|r"
        elseif g.state == "ended" then
            s = GREY .. "expired|r"
        else
            s = ORANGE .. "no news|r " .. GREY .. LeftText(g.left) .. "|r"
        end
        if g.sold > 0 and g.state ~= "sold" then s = GREEN .. g.sold .. " sold|r " .. s end
        row.status:SetText(s)
    elseif kind == "sold" then
        local r = data
        row.sale = r
        local texture = r.itemID and select(1, ItemLook(r.itemID)) or nil
        row.icon:SetTexture(texture or 133784) -- coin icon
        local name = r.name or (r.itemID and ItemName(r.itemID)) or "Sold item"
        row.name:SetText(name .. (r.qty and r.qty > 1 and (" " .. GREY .. "x" .. r.qty .. "|r") or ""))
        row.name:SetAlpha(1)
        row.mine:SetText(r.total and Short(r.total) or "")
        local left = (r.eta or 0) - time()
        if left > 0 then
            row.status:SetText(GREEN .. (r.exact and "mail " or "mail <") .. MR.Sales.Countdown(left) .. "|r")
        else
            row.status:SetText(YELLOW .. "in mailbox|r")
        end
    elseif kind == "label" then
        row.name:SetAlpha(1)
    end
    row:Show()
end

function ns.Refresh()
    if not frame then return end
    dirty = false
    if not db.shown or (db.hideCombat and inCombat) then
        frame:Hide()
        return
    end
    if not Ready() then
        frame:Hide()
        return
    end

    local ok, groups, sold, summary = pcall(Collect)
    if not ok then
        frame:Hide()
        if MR.Debug then MR:Debug("AuctionPulse: " .. tostring(groups)) end
        return
    end

    local hasSold = db.showSold and #sold > 0
    if #groups == 0 and not hasSold and db.hideEmpty then
        frame:Hide()
        return
    end

    -- Title: how things stand at a glance.
    local s
    if summary.undercut > 0 then
        s = RED .. summary.undercut .. " undercut|r"
    elseif summary.n > 0 then
        s = GREEN .. "all lowest|r"
        for _, g in ipairs(groups) do
            if g.state == "unknown" then s = GREY .. summary.n .. " active|r" break end
        end
    else
        s = GREY .. "no auctions|r"
    end
    if summary.onWayN > 0 then s = s .. "  " .. YELLOW .. Short(summary.onWay) .. "|r" end
    summaryText:SetText(s)

    local n = 0
    if not db.collapsed then
        local max = db.maxRows or 12
        for _, g in ipairs(groups) do
            if n >= max then break end
            n = n + 1
            SetRow(n, "group", g)
        end
        if #groups > max then
            -- the overflow line replaces the last row
            SetRow(n, "label", GREY .. "+" .. (#groups - max + 1) .. " more items - open Advanced Market Tool|r")
        end
        if #groups == 0 then
            n = n + 1
            SetRow(n, "label", GREY .. "No auctions saved. Visit the auction house once.|r")
        end
        if hasSold and n < max + 4 then
            n = n + 1
            SetRow(n, "label", YELLOW .. "Sold|r " .. GREY .. "- money on the way|r")
            for _, r in ipairs(sold) do
                if n >= max + 4 then break end
                n = n + 1
                SetRow(n, "sold", r)
            end
        end
    end
    for i = n + 1, #rows do rows[i]:Hide() end
    lastRows.n = n

    colHead:SetShown(not db.collapsed)
    footLeft:SetShown(not db.collapsed)
    footRight:SetShown(not db.collapsed)
    if not db.collapsed then
        footLeft:SetText(GREY .. "Listed|r " .. Short(summary.listed) .. GREY .. "  market|r " .. Short(summary.market))
        footRight:SetText(GREY .. "prices " .. (summary.fresh and MR.Ago(summary.fresh) or "--") .. "|r")
        frame:SetHeight(HEAD_H + COLHEAD_H + n * ROW_H + FOOT_H + 4)
    else
        frame:SetHeight(HEAD_H + 2)
    end
    collapseBtn.t:SetText(db.collapsed and "+" or "-")
    frame:Show()
end

function ns.MarkDirty() dirty = true end

local function CreateWidget()
    frame = CreateFrame("Frame", "AuctionPulseFrame", UIParent, "BackdropTemplate")
    frame:SetSize(WIDTH, 100)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    frame:SetBackdropColor(0.05, 0.05, 0.07, 0.85)
    frame:SetBackdropBorderColor(0, 0, 0, 1)
    frame:SetScript("OnDragStart", function(self)
        if not db.locked then self:StartMoving() end
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePosition()
    end)
    frame:SetScale(db.scale or 1)
    ApplyPosition()

    local bar = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", -1, -1)
    bar:SetHeight(HEAD_H - 2)
    bar:SetColorTexture(0.18, 0.14, 0.05, 0.9)

    local icon = frame:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\AddOns\\AuctionPulse\\img\\icon")
    icon:SetSize(16, 16)
    icon:SetPoint("TOPLEFT", 4, -3)

    title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("LEFT", icon, "RIGHT", 4, 0)
    title:SetText("My Auctions")

    local close = SmallButton(frame, "x", "Hide (/apulse to show again)")
    close:SetPoint("TOPRIGHT", -3, -3)
    close:SetScript("OnClick", function()
        db.shown = false
        ns.Refresh()
        Print("hidden. /apulse shows it again.")
    end)
    collapseBtn = SmallButton(frame, "-", "Collapse / expand")
    collapseBtn:SetPoint("RIGHT", close, "LEFT", -2, 0)
    collapseBtn:SetScript("OnClick", function()
        db.collapsed = not db.collapsed
        ns.Refresh()
    end)

    summaryText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    summaryText:SetPoint("RIGHT", collapseBtn, "LEFT", -6, 0)
    summaryText:SetJustifyH("RIGHT")

    colHead = CreateFrame("Frame", nil, frame)
    colHead:SetPoint("TOPLEFT", 4, -HEAD_H)
    colHead:SetPoint("TOPRIGHT", -4, -HEAD_H)
    colHead:SetHeight(COLHEAD_H)
    local function head(text, width, anchor, x)
        local fs = colHead:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        fs:SetJustifyH("RIGHT")
        if width then fs:SetWidth(width) end
        fs:SetPoint("RIGHT", anchor, anchor == colHead and "RIGHT" or "LEFT", x, 0)
        fs:SetText(text)
        return fs
    end
    local hStatus = head("Lowest / left", COL_STATUS, colHead, -2)
    local hPct = head("Mkt", COL_PCT, hStatus, -4)
    local hMine = head("Yours", COL_MINE, hPct, -4)
    local hItem = colHead:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hItem:SetPoint("LEFT", 22, 0)
    hItem:SetText("Item")
    local tipFrame = CreateFrame("Frame", nil, colHead)
    tipFrame:SetAllPoints()
    tipFrame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Columns")
        GameTooltip:AddLine("Yours: your buyout each. Mkt: that as a percent of market value (over 100% sells slower). Lowest: the cheapest other seller seen since you posted - red when it's under yours. Prices come from your scans and the ones other players share through Advanced Market Tool.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    tipFrame:SetScript("OnLeave", function() GameTooltip:Hide() end)


    footLeft = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    footLeft:SetPoint("BOTTOMLEFT", 6, 4)
    footRight = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    footRight:SetPoint("BOTTOMRIGHT", -6, 4)

    -- Refresh at most once a second when data changed; every second anyway
    -- while sold money is counting down, else every 30 seconds (time left).
    local nextRun, nextTick = 0, 0
    local updater = CreateFrame("Frame")
    updater:SetScript("OnUpdate", function()
        local t = GetTime()
        if t < nextRun then return end
        nextRun = t + 1
        local tickEvery = (db.showSold and frame:IsShown() and not db.collapsed) and 1 or 30
        if dirty or t >= nextTick then
            nextTick = t + tickEvery
            ns.Refresh()
        end
    end)
end

function ns.ApplyScale()
    if frame then frame:SetScale(db.scale or 1) end
end

function ns.ResetPosition()
    db.point = nil
    if frame then ApplyPosition() end
end

function ns.Toggle()
    db.shown = not db.shown
    if db.shown and db.hideEmpty then
        local ok, groups, sold = false, nil, nil
        if Ready() then ok, groups, sold = pcall(Collect) end
        if ok and type(groups) == "table" and #groups == 0 and #sold == 0 then
            Print("no auctions to show yet - visit the auction house once so Advanced Market Tool sees them.")
        end
    end
    ns.Refresh()
end

function ns.Get(key) return db[key] end
function ns.Set(key, value)
    db[key] = value
    if key == "scale" then ns.ApplyScale() end
    ns.Refresh()
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
if MR and MR.RegisterCallback then
    for _, ev in ipairs({ "UNDERCUT_UPDATED", "SALES_UPDATED", "DATA_UPDATED", "ITEM_PRICE_UPDATED",
        "LISTINGS_UPDATED", "MARKET_READY", "NAMES_UPDATED" }) do
        MR:RegisterCallback(ev, ns.MarkDirty)
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        AuctionPulseDB = AuctionPulseDB or {}
        db = AuctionPulseDB
        for k, v in pairs(ns.DEFAULTS) do
            if db[k] == nil then db[k] = v end
        end
        if not MR then
            Print("needs Advanced Market Tool.")
            return
        end
        CreateWidget()
        if ns.CreateOptions then ns.CreateOptions() end
        events:UnregisterEvent("ADDON_LOADED")
    elseif frame then
        -- combat start/end: hide or bring back
        inCombat = (event == "PLAYER_REGEN_DISABLED")
        ns.Refresh()
    end
end)

SLASH_AUCTIONPULSE1 = "/apulse"
SLASH_AUCTIONPULSE2 = "/auctionpulse"
SlashCmdList.AUCTIONPULSE = function(msg)
    if not db or not frame then return end
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "lock" then
        db.locked = not db.locked
        Print(db.locked and "locked." or "unlocked - drag the widget to move it.")
    elseif msg == "reset" then
        ns.ResetPosition()
        db.shown = true
        ns.Refresh()
        Print("moved back to the middle of the screen.")
    elseif msg == "options" or msg == "config" then
        if ns.category then Settings.OpenToCategory(ns.category:GetID()) end
    else
        ns.Toggle()
    end
end

function AuctionPulse_OnAddonCompartmentClick(_, button)
    if not db then return end
    if button == "RightButton" then
        if ns.category then Settings.OpenToCategory(ns.category:GetID()) end
    else
        ns.Toggle()
    end
end
