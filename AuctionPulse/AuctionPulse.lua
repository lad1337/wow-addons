-- Auction Pulse: a small widget with your auctions and how they're doing.
--
-- All data comes from Advanced Market Tool (AMT): the auctions it saved at
-- your last auction house visit, and the prices it keeps getting - your own
-- scans and the ones other players share on its hidden channel - so the
-- widget stays current away from the auction house. Nothing here talks to
-- the auction house itself.
--
-- It's drawn like a quest tracker (OneMoreQuest / the game's own): a dark
-- header band with faint gold edges, sections you can fold like zones, item
-- titles in gold with a line under each telling how it's doing.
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
    collapsed = false,  -- header only
    hideEmpty = true,   -- hide while you have no auctions and no sold money on the way
    hideCombat = true,  -- hide in combat
    showSold = true,    -- list sold auctions with the mail countdown
    showOnline = true,  -- players online in the header (Online.lua)
    scale = 1,
    maxRows = 12,       -- items listed (auctions and sales)
}

local db
local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffe5b73bAuction Pulse:|r " .. msg)
end
ns.Print = Print

-- The quest tracker's colours
local C = {
    gold = { 1, 0.82, 0 },
    tan = { 0.85, 0.81, 0.66 },
    white = { 1, 1, 1 },
    grey = { 0.66, 0.66, 0.66 },
    green = { 0.49, 0.88, 0.49 },
    amber = { 1, 0.69, 0.25 },
    red = { 1, 0.3, 0.25 },
}
local function Hex(c) return string.format("|cff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255) end
local GOLD, TAN, WHITE, GREY, GREEN, AMBER, RED =
    Hex(C.gold), Hex(C.tan), Hex(C.white), Hex(C.grey), Hex(C.green), Hex(C.amber), Hex(C.red)

local IMG = "Interface\\AddOns\\AuctionPulse\\img\\"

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
    if not unit or not value or value <= 0 then return nil end
    local pct = round(unit / value * 100)
    local color = pct <= 100 and GREEN or (pct <= 125 and AMBER or RED)
    return color .. pct .. "%|r"
end

-- How many of the item are for sale on the auction house (yours included),
-- from AMT's last full scan or a price another player shared. When undercut,
-- how many of them are cheaper than yours comes first: "12/76".
local function ShortCount(num)
    if num >= 10000 then return math.floor(num / 1000) .. "k" end
    if num >= 1000 then return string.format("%.1fk", num / 1000) end
    return tostring(num)
end
local function ForSaleText(g)
    local num = g.stats and g.stats.qty
    local total = num and (TAN .. ShortCount(num) .. "|r") or (GREY .. "--|r")
    if g.state ~= "undercut" or not g.cheaper then return total end
    return RED .. ShortCount(g.cheaper) .. (g.cheaperMore and "+" or "") .. "|r" .. GREY .. "/|r" .. total
end

-- How many of the item other sellers list below this auction's price, from the
-- last seen listings (AMT keeps the ten lowest prices). Nil when no listings
-- came in since the auction went up, or they show nothing cheaper. Second
-- value: there may be more, all the kept prices being below yours.
local function CheaperThan(a, listings, mine)
    if not a.unit or not listings or (listings.ts or 0) < (a.seen or 0) then return nil end
    local price = round(a.unit)
    local count, kept, allBelow = 0, 0, true
    for _, tier in ipairs(listings.tiers or {}) do
        local unit = round(tier[1])
        kept = kept + tier[2]
        if unit >= price then
            allBelow = false
        elseif not mine[unit] then
            count = count + tier[2]
        end
    end
    if count == 0 then return nil end
    return count, allBelow and kept < (listings.total or 0)
end

-- What a sale brings: the auction house's total once it listed the sale; for
-- a sale only heard in chat, its price each (from your auction) times the
-- amount, the amount being one when not known yet. Second value: estimated.
function ns.SaleValue(r)
    if r.total and r.total > 0 then return r.total, false end
    if r.unit and r.unit > 0 then return r.unit * (r.qty or 1), true end
    return nil, true
end

local function SaleText(r)
    local v, est = ns.SaleValue(r)
    if not v then return GREY .. "?|r" end
    return (est and (GREY .. "~|r") or "") .. Short(v)
end

---------------------------------------------------------------------------
-- Data: your auctions grouped by item, with how each group is doing.
---------------------------------------------------------------------------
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

    -- Sold auctions whose money is on the way or in the mailbox. Sales heard
    -- in chat and not yet seen on the auction house list (no id) are still in
    -- the saved active list: count them per item to mark those as sold.
    local sold, heardBy = {}, {}
    for _, r in ipairs(Sales:List()) do
        sold[#sold + 1] = r
        if not r.id then
            local key = r.itemID or r.name
            if key then
                heardBy[key] = heardBy[key] or {}
                table.insert(heardBy[key], r.sold or 0)
            end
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
        -- Cheaper ones ahead of your cheapest auction that is undercut.
        local first
        for _, a in ipairs(g.auctions) do
            if g.low and a.unit and g.low < round(a.unit) and (not first or a.unit < first.unit) then first = a end
        end
        if first then
            g.cheaper, g.cheaperMore = CheaperThan(first, g.listings, mineBy[id] or {})
            g.cheaperWhen = g.listings and g.listings.ts
            -- Only a lower price came in, without the listings: at least one.
            if not g.cheaper then g.cheaper, g.cheaperMore, g.cheaperWhen = 1, true, g.lowWhen end
        end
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
            summary.n = summary.n + (g.n - g.sold)
            if g.state == "undercut" then summary.undercut = summary.undercut + g.undercut end
            summary.listed = summary.listed + (g.buyout or 0)
            if g.value then summary.market = summary.market + g.value * g.qty end
        end
    end

    table.sort(groups, function(x, y) return x.name < y.name end)

    -- Sold: waiting for the mail, or already in the mailbox.
    local waiting, inBox = {}, {}
    summary.waiting, summary.waitingN, summary.inBox, summary.inBoxN = 0, 0, 0, 0
    for _, r in ipairs(sold) do
        if (r.eta or 0) > now then
            waiting[#waiting + 1] = r
            summary.waiting, summary.waitingN = summary.waiting + (ns.SaleValue(r) or 0), summary.waitingN + 1
        else
            inBox[#inBox + 1] = r
            summary.inBox, summary.inBoxN = summary.inBox + (ns.SaleValue(r) or 0), summary.inBoxN + 1
        end
    end
    table.sort(waiting, function(a, b) return (a.eta or 0) < (b.eta or 0) end)

    -- Sold today and collected from the mail (AMT's ledger): count, money after the cut.
    if MR.Ledger and MR.Ledger.Totals and MR.Ledger.TodayStart then
        local ok, n, money = pcall(MR.Ledger.Totals, MR.Ledger, "sold", MR.Ledger.TodayStart())
        if ok then summary.todayN, summary.today = n or 0, money or 0 end
    end
    return groups, waiting, inBox, summary
end

---------------------------------------------------------------------------
-- Look: fonts with a soft shadow, as the quest tracker reads over the world
---------------------------------------------------------------------------
local function MakeFont(name, base)
    local f = CreateFont(name)
    f:CopyFontObject(_G[base] or GameFontNormal)
    local file, size = f:GetFont()
    f:SetFont(file, size, "")
    f:SetShadowOffset(1, -1)
    f:SetShadowColor(0, 0, 0, 0.85)
    return f
end
local FONT = {
    header = MakeFont("AuctionPulseFontHeader", _G.GameFontNormalMed2 and "GameFontNormalMed2" or "GameFontNormal"),
    title = MakeFont("AuctionPulseFontTitle", "GameFontNormal"),
    text = MakeFont("AuctionPulseFontText", "GameFontHighlightSmall"),
    zone = MakeFont("AuctionPulseFontZone", "GameFontNormalSmall"),
}

local WIDTH, HEADER_H, FOOT_LINE = 330, 24, 13
local ROW_H = { section = 18, cols = 13, item = 16, note = 15 }
local INDENT = 18 -- an item's name starts after its icon
-- The table's columns, right to left: width each (AH, the last, gets wider in
-- a row whose text needs it, "12/76"; that row's name gives up the space)
local COLS = { { "Left", 24 }, { "Status", 48 }, { "Mkt", 36 }, { "Yours", 46 }, { "AH", 26 } }
local COL_GAP = 4

-- The tracker header's band, as One More Quest draws it: darkest in the centre,
-- fading out a little past both ends, with faint gold edges.
local BAND_MARGIN, BAND_ALPHA = 8, 0.65
local function HeaderBand(owner)
    local clear, dark = CreateColor(0, 0, 0, 0), CreateColor(0, 0, 0, BAND_ALPHA)
    local l = owner:CreateTexture(nil, "BACKGROUND")
    l:SetColorTexture(1, 1, 1, 1)
    l:SetPoint("TOPLEFT", owner, "TOPLEFT", -BAND_MARGIN, 0)
    l:SetPoint("BOTTOMRIGHT", owner, "BOTTOM", 0, 0)
    l:SetGradient("HORIZONTAL", clear, dark)
    local r = owner:CreateTexture(nil, "BACKGROUND")
    r:SetColorTexture(1, 1, 1, 1)
    r:SetPoint("TOPLEFT", owner, "TOP", 0, 0)
    r:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", BAND_MARGIN, 0)
    r:SetGradient("HORIZONTAL", dark, clear)
    for _, edge in ipairs({ "TOP", "BOTTOM" }) do
        local line = owner:CreateTexture(nil, "BORDER")
        line:SetColorTexture(1, 0.82, 0, 0.33)
        line:SetHeight(1)
        line:SetPoint(edge .. "LEFT", owner, edge .. "LEFT", 0, 0)
        line:SetPoint(edge .. "RIGHT", owner, edge .. "RIGHT", 0, 0)
    end
end

local function Chevron(parent, size)
    local t = parent:CreateTexture(nil, "ARTWORK")
    t:SetSize(size, size)
    t:SetVertexColor(C.gold[1], C.gold[2], C.gold[3], 1)
    return t
end
local function SetChevron(t, open)
    t:SetTexture(IMG .. (open and "chevron_down" or "chevron_right"))
end

---------------------------------------------------------------------------
-- Tooltips and clicks
---------------------------------------------------------------------------
local function GroupTooltip(owner, g)
    GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
    local _, quality = ItemLook(g.itemID)
    local _, _, _, hex = MR.QualityColor(quality)
    GameTooltip:AddLine((hex or "|cffffffff") .. g.name .. "|r")
    GameTooltip:AddDoubleLine("Your price each", g.mineHigh and g.mineHigh ~= g.mine
        and (Full(g.mine) .. " - " .. Full(g.mineHigh)) or Full(g.mine), 1, 1, 1, 1, 1, 1)
    local st = g.stats
    if g.low then
        local color = g.state == "undercut" and RED or GREEN
        GameTooltip:AddDoubleLine("Lowest other seller", color .. MR.Money(g.low) .. "|r " .. GREY .. "(" .. MR.Ago(g.lowWhen) .. ")|r",
            1, 1, 1, 1, 1, 1)
    else
        GameTooltip:AddDoubleLine("Lowest other seller", GREY .. "no prices since you posted|r", 1, 1, 1, 1, 1, 1)
        if st and st.min then
            GameTooltip:AddDoubleLine("  last known lowest", Full(st.min) .. " " .. GREY .. "(" .. MR.Ago(st.ts) .. ")|r",
                0.7, 0.7, 0.7, 1, 1, 1)
        end
    end
    if g.state == "undercut" and g.cheaper then
        GameTooltip:AddDoubleLine("Cheaper than yours", RED .. MR.Commas(g.cheaper) .. (g.cheaperMore and "+" or "") .. "|r "
            .. GREY .. "(" .. MR.Ago(g.cheaperWhen) .. ")|r", 1, 1, 1, 1, 1, 1)
    end
    GameTooltip:AddDoubleLine("Market value", Full(g.value) .. "  " .. (PctText(g.mine, g.value) or ""), 1, 1, 1, 1, 1, 1)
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

local function SoldTooltip(owner, r)
    GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
    GameTooltip:AddLine(r.name or (r.itemID and ItemName(r.itemID)) or "Sold item")
    if r.qty then GameTooltip:AddDoubleLine("Quantity", MR.Commas(r.qty), 1, 1, 1, 1, 1, 1) end
    local value, est = ns.SaleValue(r)
    if value then
        GameTooltip:AddDoubleLine(est and "Worth (estimate)" or "Paid", Full(value), 1, 1, 1, 1, 1, 1)
        if est then
            GameTooltip:AddLine(GREY .. "Your price each times the amount; the exact total shows after your next auction house visit.|r", 1, 1, 1, true)
        end
    end
    local clock = function(t) return MR.TimeOfDay and MR.TimeOfDay(t) or date("%H:%M", t) end
    if r.sold then GameTooltip:AddDoubleLine("Sold", clock(r.sold), 1, 1, 1, 1, 1, 1) end
    if r.eta then
        GameTooltip:AddDoubleLine(r.exact and "Money arrives" or "Money arrives by", clock(r.eta), 1, 1, 1, 1, 1, 1)
    end
    GameTooltip:Show()
end

local function OpenItem(id, link)
    if IsModifiedClick and IsModifiedClick("CHATLINK") then
        local info = MR.ItemInfo(id)
        local l = link or (info and info.link)
        if l and ChatEdit_InsertLink then ChatEdit_InsertLink(l) end
        return
    end
    if MR.MainFrame and MR.MainFrame.ShowItem then
        local ok, err = pcall(MR.MainFrame.ShowItem, MR.MainFrame, id)
        if not ok then Print("couldn't open the item: " .. tostring(err)) end
    end
end

---------------------------------------------------------------------------
-- The widget
---------------------------------------------------------------------------
local frame, header, content, chevron, title, countText, statusText, foot1L, foot1R, foot2L, foot2R
local rows = {}
local dirty = true
local inCombat = false

local function SavePosition()
    -- Kept by the top left corner, so it grows downwards like a tracker.
    local left, top = frame:GetLeft(), frame:GetTop()
    if not left or not top then return end
    db.point = { "TOPLEFT", "BOTTOMLEFT", left, top }
end

local function ApplyPosition()
    frame:ClearAllPoints()
    local p = db.point
    if p and p[1] then
        frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        frame:SetPoint("TOPLEFT", UIParent, "CENTER", 150, 150)
    end
end

local function OpenOptions()
    if ns.category then Settings.OpenToCategory(ns.category:GetID()) end
end

-- Width of the table's cells with the gaps between them
local CELLS_W = COL_GAP * (#COLS - 1)
for _, col in ipairs(COLS) do CELLS_W = CELLS_W + col[2] end
local AMOUNT_GAP = 4 -- between an item's name and its amount

local function CreateRow(i)
    local row = CreateFrame("Button", nil, content)
    row:RegisterForClicks("LeftButtonUp")

    row.hl = row:CreateTexture(nil, "BACKGROUND")
    row.hl:SetAllPoints()
    row.hl:SetColorTexture(1, 1, 1, 0.07)
    row.hl:Hide()

    row.chevron = Chevron(row, 12)
    row.chevron:SetPoint("CENTER", row, "LEFT", 8, 0)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(14, 14)
    row.icon:SetPoint("LEFT", row, "LEFT", 1, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.right = row:CreateFontString(nil, "OVERLAY")
    row.right:SetFontObject(FONT.text)
    row.right:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.right:SetJustifyH("RIGHT")

    -- The table's cells, right to left (COLS)
    row.cells = {}
    local anchor, point = row, "RIGHT"
    for c, col in ipairs(COLS) do
        local fs = row:CreateFontString(nil, "OVERLAY")
        fs:SetFontObject(FONT.text)
        fs:SetWidth(col[2])
        fs:SetJustifyH("RIGHT")
        fs:SetWordWrap(false)
        fs:SetPoint("RIGHT", anchor, point, c == 1 and 0 or -COL_GAP, 0)
        anchor, point = fs, "LEFT"
        row.cells[c] = fs
    end

    row.left = row:CreateFontString(nil, "OVERLAY")
    row.left:SetFontObject(FONT.text)
    row.left:SetPoint("RIGHT", row.right, "LEFT", -6, 0)
    row.left:SetJustifyH("LEFT")
    row.left:SetWordWrap(false)

    -- The amount ("x10") after an item's name: its own text, so a long name is
    -- cut before it and never hides it.
    row.amount = row:CreateFontString(nil, "OVERLAY")
    row.amount:SetFontObject(FONT.text)
    row.amount:SetPoint("LEFT", row.left, "RIGHT", AMOUNT_GAP, 0)
    row.amount:SetJustifyH("LEFT")
    row.amount:SetWordWrap(false)

    row:SetScript("OnEnter", function(self)
        local s = self.spec
        if not s then return end
        if s.group then
            for _, r in ipairs(rows) do if r.spec and r.spec.group == s.group then r.hl:Show() end end
            GroupTooltip(self, s.group)
        elseif s.sale then
            self.hl:Show()
            SoldTooltip(self, s.sale)
        elseif s.tip then
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:AddLine(s.tip, 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    row:SetScript("OnLeave", function()
        for _, r in ipairs(rows) do r.hl:Hide() end
        GameTooltip:Hide()
    end)
    row:SetScript("OnClick", function(self)
        local s = self.spec
        if not s then return end
        if s.kind == "section" then
            db.closed[s.key] = not db.closed[s.key] or nil
            ns.Refresh()
            return
        end
        local id = (s.group and s.group.itemID) or (s.sale and s.sale.itemID)
        if id then OpenItem(id, (s.group and s.group.link) or (s.sale and s.sale.link)) end
    end)
    rows[i] = row
    return row
end

-- Puts one row at y (from the content's top) and returns its height.
local function PlaceRow(i, y, s)
    local row = rows[i] or CreateRow(i)
    row.spec = s
    local h = ROW_H[s.kind] or 15
    row:SetHeight(h)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
    row:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, -y)
    row.hl:Hide()

    local leftX = 0
    if s.kind == "section" then
        row.chevron:Show()
        SetChevron(row.chevron, not s.closed)
        leftX = 18
    else
        row.chevron:Hide()
    end
    if s.kind == "item" then
        row.icon:Show()
        row.icon:SetTexture(s.icon or 134400)
        leftX = INDENT
    else
        row.icon:Hide()
    end
    if s.kind == "cols" then leftX = INDENT end

    local font = s.kind == "section" and FONT.zone or FONT.text
    row.left:SetFontObject(font)
    row.right:SetFontObject(font)
    row.left:ClearAllPoints()
    row.left:SetPoint("LEFT", row, "LEFT", leftX, 0)
    if s.cells then
        row.left:SetPoint("RIGHT", row.cells[#COLS], "LEFT", -COL_GAP, 0)
    else
        row.left:SetPoint("RIGHT", row.right, "LEFT", -6, 0)
    end
    local c = s.color or C.white
    row.left:SetTextColor(c[1], c[2], c[3])
    row.right:SetTextColor(1, 1, 1)
    row.left:SetText(s.left or "")
    row.amount:SetText(s.amount or "")
    for i, fs in ipairs(row.cells) do
        fs:SetText(s.cells and s.cells[i] or "")
    end
    local ah, ahWidth = row.cells[#COLS], COLS[#COLS][2]
    local extra = math.max(0, math.ceil(ah:GetUnboundedStringWidth()) + 1 - ahWidth)
    ah:SetWidth(ahWidth + extra)
    if s.amount and s.cells then
        -- as wide as the name, at most what the amount leaves free
        local room = WIDTH - leftX - COL_GAP - CELLS_W - extra
            - AMOUNT_GAP - math.ceil(row.amount:GetStringWidth())
        local want = math.ceil(row.left:GetUnboundedStringWidth()) + 1
        row.left:ClearAllPoints()
        row.left:SetPoint("LEFT", row, "LEFT", leftX, 0)
        row.left:SetWidth(math.max(1, math.min(want, room)))
    else
        row.left:SetWidth(0) -- between its two anchors
    end
    row.right:SetText(s.cells and "" or (s.right or ""))
    row:EnableMouse(s.kind ~= "note" or s.tip ~= nil)
    row:Show()
    return h
end

-- Builds the list of rows to show.
local SECTIONS = {
    { key = "undercut", label = "Undercut", color = C.red },
    { key = "unknown", label = "No new prices", color = C.amber },
    { key = "lowest", label = "Lowest price", color = C.green },
    { key = "ended", label = "Expired", color = C.grey },
}

-- The Status cell: the price that undercut you, "lowest", or nothing new.
local function StatusCell(g)
    if g.state == "undercut" then return RED .. Short(g.low) .. "|r" end
    if g.state == "lowest" then return GREEN .. "lowest|r" end
    if g.state == "ended" then return GREY .. "expired|r" end
    return GREY .. "--|r"
end
local YELLOW_MAIL = GOLD .. "mailbox|r"

local function BuildSpecs(groups, waiting, inBox)
    local specs, shown, hidden = {}, 0, 0
    if #groups > 0 or #waiting > 0 or #inBox > 0 then
        local heads = {}
        for i, col in ipairs(COLS) do heads[i] = GREY .. col[1] .. "|r" end
        specs[1] = { kind = "cols", left = GREY .. "Item|r", cells = heads,
            tip = "AH: how many of the item are for sale on the auction house, yours included; when undercut, first how many of them are cheaper than yours (12/76; 1+ when only the lower price is known). Yours: your buyout each. Mkt: that as a percent of market value (over 100% sells slower). Status: the cheaper price someone listed since you posted (red), lowest (green), or -- when no prices came in yet. Left: time left." }
    end
    local max = db.maxRows or 12
    local byState = {}
    for _, g in ipairs(groups) do
        if g.state ~= "sold" then
            byState[g.state] = byState[g.state] or {}
            table.insert(byState[g.state], g)
        end
    end

    local function section(key, label, color, right, n)
        local closed = db.closed[key] and true or false
        specs[#specs + 1] = { kind = "section", key = key, left = label, color = color, right = right, closed = closed }
        return closed
    end

    for _, sec in ipairs(SECTIONS) do
        local list = byState[sec.key]
        if list and #list > 0 then
            local n = 0
            for _, g in ipairs(list) do n = n + (g.n - g.sold) end
            local closed = section(sec.key, sec.label, sec.color, TAN .. n .. "|r")
            if not closed then
                for _, g in ipairs(list) do
                    if shown >= max then
                        hidden = hidden + 1
                    else
                        shown = shown + 1
                        local texture, quality = ItemLook(g.itemID)
                        local _, _, _, hex = MR.QualityColor(quality)
                        if not quality or quality <= 1 then hex = GOLD end
                        local live = g.n - g.sold
                        local left = (hex or GOLD) .. g.name .. "|r"
                        local amount = live > 1 and (TAN .. "x" .. live .. "|r") or nil
                        if g.sold > 0 then
                            amount = (amount and amount .. " " or "") .. GREEN .. "+" .. g.sold .. " sold|r"
                        end
                        specs[#specs + 1] = { kind = "item", group = g, icon = texture, left = left, amount = amount, cells = {
                            g.state ~= "ended" and (GREY .. LeftText(g.left) .. "|r") or "",
                            StatusCell(g),
                            g.state ~= "ended" and (PctText(g.mine, g.value) or (GREY .. "--|r")) or "",
                            Short(g.mine),
                            g.state ~= "ended" and ForSaleText(g) or "",
                        } }
                    end
                end
            end
        end
    end

    if db.showSold then
        local function soldSection(key, label, list, isWaiting)
            if #list == 0 then return end
            local closed = section(key, label, isWaiting and C.green or C.gold, TAN .. #list .. "|r")
            if closed then return end
            for _, r in ipairs(list) do
                if shown >= max then
                    hidden = hidden + 1
                else
                    shown = shown + 1
                    local name = r.name or (r.itemID and ItemName(r.itemID)) or "Sold item"
                    local qty = r.qty and r.qty > 1 and (TAN .. "x" .. r.qty .. "|r") or nil
                    local status
                    if isWaiting then
                        status = GREEN .. (r.exact and "" or "<") .. MR.Sales.Countdown((r.eta or 0) - time()) .. "|r"
                    else
                        status = YELLOW_MAIL
                    end
                    specs[#specs + 1] = { kind = "item", sale = r, left = GOLD .. name .. "|r", amount = qty,
                        icon = r.itemID and (ItemLook(r.itemID)) or 133784,
                        cells = { "", status, "", SaleText(r) } }
                end
            end
        end
        soldSection("waiting", "Sold - waiting for mail", waiting, true)
        soldSection("mailbox", "In your mailbox", inBox, false)
    end

    if hidden > 0 then
        specs[#specs + 1] = { kind = "note", left = GREY .. "+" .. hidden .. " more - open Advanced Market Tool|r",
            tip = "Raise \"Items shown\" in Settings -> Auction Pulse to list more." }
    end
    if #groups == 0 and #waiting == 0 and #inBox == 0 then
        specs[#specs + 1] = { kind = "note", left = GREY .. "No auctions saved yet - visit the auction house once.|r" }
    end
    return specs
end

function ns.Refresh()
    if not frame then return end
    dirty = false
    if not db.shown or (db.hideCombat and inCombat) or not Ready() then
        frame:Hide()
        return
    end

    local ok, groups, waiting, inBox, summary = pcall(Collect)
    if not ok then
        frame:Hide()
        if MR.Debug then MR:Debug("AuctionPulse: " .. tostring(groups)) end
        return
    end
    ns.summary = summary

    local hasSold = db.showSold and (#waiting > 0 or #inBox > 0)
    if #groups == 0 and not hasSold and db.hideEmpty then
        frame:Hide()
        return
    end

    -- Header: count after the title, how things stand at the right.
    countText:SetText(summary.n > 0 and (WHITE .. summary.n .. "|r") or "")
    local s
    if summary.undercut > 0 then
        s = RED .. summary.undercut .. " undercut|r"
    elseif summary.waiting > 0 then
        s = GREEN .. Short(summary.waiting) .. " coming|r"
    elseif summary.n > 0 then
        s = GREEN .. "all lowest|r"
        for _, g in ipairs(groups) do
            if g.state == "unknown" then s = TAN .. summary.n .. " active|r" break end
        end
    else
        s = ""
    end
    local online, partial = ns.OnlineTotal()
    if online then
        s = TAN .. BreakUpLargeNumbers(online) .. (partial and "+" or "") .. " online|r" .. (s ~= "" and (GREY .. " · |r" .. s) or "")
    end
    statusText:SetText(s)
    SetChevron(chevron, not db.collapsed)

    local y, n = 4, 0
    if not db.collapsed then
        for _, spec in ipairs(BuildSpecs(groups, waiting, inBox)) do
            n = n + 1
            local h = PlaceRow(n, y, spec)
            y = y + h + (spec.kind == "section" and 1 or 0)
        end
    end
    for i = n + 1, #rows do
        rows[i]:Hide()
        rows[i].spec = nil
    end

    local showFoot = not db.collapsed
    for _, fs in ipairs({ foot1L, foot1R, foot2L, foot2R }) do fs:SetShown(showFoot) end
    content:SetShown(not db.collapsed)
    if showFoot then
        foot1L:SetText(TAN .. "Sold today|r " .. WHITE .. (summary.todayN or 0) .. "|r"
            .. ((summary.today or 0) > 0 and (TAN .. " · |r" .. Short(summary.today)) or ""))
        local mail = summary.waiting + summary.inBox
        foot1R:SetText(mail > 0 and (TAN .. "In the mail|r " .. Short(mail)) or "")
        foot2L:SetText(GREY .. "Listed " .. Short(summary.listed) .. " · market " .. Short(summary.market) .. "|r")
        foot2R:SetText(GREY .. "prices " .. (summary.fresh and MR.Ago(summary.fresh) or "--") .. "|r")
        y = y + 4
        content:SetHeight(y)
        frame:SetHeight(HEADER_H + y + 2 * FOOT_LINE + 6)
    else
        frame:SetHeight(HEADER_H)
    end
    frame:Show()
end

function ns.MarkDirty() dirty = true end

local function CreateWidget()
    frame = CreateFrame("Frame", "AuctionPulseFrame", UIParent)
    frame:SetSize(WIDTH, 100)
    frame:SetFrameStrata("LOW")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:SetScale(db.scale or 1)
    ApplyPosition()

    header = CreateFrame("Button", nil, frame)
    header:SetPoint("TOPLEFT")
    header:SetPoint("TOPRIGHT")
    header:SetHeight(HEADER_H)
    header:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    header:RegisterForDrag("LeftButton")
    HeaderBand(header)
    header:SetScript("OnDragStart", function(self)
        if db.locked then return end
        self.dragged = true
        frame:StartMoving()
    end)
    header:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePosition()
        ApplyPosition()
    end)
    header:SetScript("OnClick", function(self, button)
        if self.dragged then self.dragged = false return end
        ns.OnlineClick()
        if button == "RightButton" then
            OpenOptions()
        else
            db.collapsed = not db.collapsed
            ns.Refresh()
        end
    end)
    local function HeaderTooltip(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Auction Pulse")
        GameTooltip:AddLine("Click: fold / unfold. Right-click: settings." .. (db.locked and "" or " Drag: move."), 1, 1, 1, true)
        ns.OnlineTooltip(GameTooltip)
        GameTooltip:Show()
    end
    header:SetScript("OnEnter", HeaderTooltip)
    -- kept current while you look at it
    function ns.UpdateHeaderTooltip()
        if GameTooltip:IsOwned(header) and header:IsMouseOver() then HeaderTooltip(header) end
    end
    header:SetScript("OnLeave", function() GameTooltip:Hide() end)

    chevron = Chevron(header, 12)
    chevron:SetPoint("CENTER", header, "LEFT", 10, 0)
    local glow = header:CreateTexture(nil, "HIGHLIGHT")
    glow:SetAllPoints(chevron)
    glow:SetTexture(IMG .. "chevron_down")
    glow:SetBlendMode("ADD")
    glow:SetAlpha(0.6)

    title = header:CreateFontString(nil, "OVERLAY")
    title:SetFontObject(FONT.header)
    title:SetTextColor(C.gold[1], C.gold[2], C.gold[3])
    title:SetPoint("LEFT", header, "LEFT", 20, 0)
    title:SetText("Auctions")

    countText = header:CreateFontString(nil, "OVERLAY")
    countText:SetFontObject(FONT.text)
    countText:SetPoint("LEFT", title, "RIGHT", 6, 0)

    statusText = header:CreateFontString(nil, "OVERLAY")
    statusText:SetFontObject(FONT.text)
    statusText:SetPoint("RIGHT", header, "RIGHT", -6, 0)

    content = CreateFrame("Frame", nil, frame)
    content:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
    content:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, 0)
    content:SetHeight(1)

    local function footText(point, anchor, x, y)
        local fs = frame:CreateFontString(nil, "OVERLAY")
        fs:SetFontObject(FONT.text)
        fs:SetPoint(point, anchor, point == "TOPLEFT" and "BOTTOMLEFT" or "BOTTOMRIGHT", x, y)
        return fs
    end
    foot1L = footText("TOPLEFT", content, 0, 0)
    foot1R = footText("TOPRIGHT", content, 0, 0)
    foot2L = footText("TOPLEFT", content, 0, -FOOT_LINE)
    foot2R = footText("TOPRIGHT", content, 0, -FOOT_LINE)

    -- Refresh at most once a second when data changed; every second anyway
    -- while sold money is counting down, else every 30 seconds (time left).
    local nextRun, nextTick = 0, 0
    local updater = CreateFrame("Frame")
    updater:SetScript("OnUpdate", function()
        local t = GetTime()
        if t < nextRun then return end
        nextRun = t + 1
        if dirty or t >= nextTick then
            local ticking = frame:IsShown() and not db.collapsed and db.showSold
                and ns.summary and (ns.summary.waitingN or 0) > 0
            nextTick = t + (ticking and 1 or 30)
            ns.Refresh()
        end
    end)
end

function ns.ApplyScale()
    if not frame then return end
    frame:SetScale(db.scale or 1)
    ApplyPosition()
end

function ns.ResetPosition()
    db.point = nil
    if frame then ApplyPosition() end
end

function ns.Toggle()
    db.shown = not db.shown
    if db.shown and db.hideEmpty and Ready() then
        local ok, groups, waiting, inBox = pcall(Collect)
        if ok and #groups == 0 and #waiting == 0 and #inBox == 0 then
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
        "LISTINGS_UPDATED", "MARKET_READY", "NAMES_UPDATED", "LEDGER_UPDATED" }) do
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
        db.closed = db.closed or {}
        -- 1.0 saved the widget by any corner: start from the default place once.
        if db.point and db.point[1] ~= "TOPLEFT" then db.point = nil end
        if not MR then
            Print("needs Advanced Market Tool or AMT Core.")
            return
        end
        CreateWidget()
        ns.StartOnline()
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
    if msg == "online" then
        ns.OnlineStatus()
    elseif msg == "lock" then
        db.locked = not db.locked
        Print(db.locked and "locked." or "unlocked - drag the header to move it.")
    elseif msg == "reset" then
        ns.ResetPosition()
        db.shown = true
        ns.Refresh()
        Print("moved back to the middle of the screen.")
    elseif msg == "options" or msg == "config" then
        OpenOptions()
    else
        ns.Toggle()
    end
end

function AuctionPulse_OnAddonCompartmentClick(_, button)
    if not db then return end
    if button == "RightButton" then
        OpenOptions()
    else
        ns.Toggle()
    end
end
