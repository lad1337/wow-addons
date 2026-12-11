-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
---------------------------------------------------------------------------
-- Network map
-- Status icon by the close button, plus the map window. Traffic animation lives in NetworkMapFx.lua.
-- Fixed pools of objects, nothing sent, redraws only while open.
---------------------------------------------------------------------------
local _, MR = ...
local UI = MR.UI
local C = UI.C
local Map = {}
MR.NetMap = Map

local MEDIA = "Interface\\AddOns\\AMTCore\\Media\\"
Map.CIRCLE, Map.RING, Map.GLOW = MEDIA .. "circle.tga", MEDIA .. "ring.tga", MEDIA .. "glow.tga"
Map.STREAM_FOR = 4         -- seconds after we send to show "sending"
Map.RIPPLE_TIME = 1.8      -- seconds for one ripple from the icon
Map.WEB_ALPHA = 0.22

local COL = {
    scan = { 0.94, 0.59, 0.16, 1 },   -- Full Scan
    live = { 0.31, 0.76, 0.35, 1 },   -- Sharing Prices
    ask = { 0.70, 0.47, 1, 1 },       -- Price Requests
    status = { 0.31, 0.61, 1, 1 },    -- Connected
}
Map.COL = COL
local LIGHT = { ok = { 0.31, 0.76, 0.35, 1 }, wait = { 1, 0.65, 0.1, 1 }, bad = { 0.90, 0.33, 0.29, 1 }, off = { 0.5, 0.5, 0.5, 1 } }
local GOLD = { 1, 0.82, 0, 1 }
local LINE = { 0.29, 0.25, 0.18, 1 }

local function tex(parent, file, layer, size, color, sub)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub)
    t:SetTexture(file)
    if size then t:SetSize(size, size) end
    if color then t:SetVertexColor(unpack(color)) end
    return t
end

local function ago(at)
    local d = math.max(0, time() - (at or 0))
    if d < 60 then return d .. "s ago" end
    if d < 3600 then return math.floor(d / 60) .. " min ago" end
    if d < 86400 then return math.floor(d / 3600) .. " h ago" end
    return math.floor(d / 86400) .. " days ago"
end
Map.Ago = ago

local function comma(n)
    local s = tostring(math.floor(n or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

---------------------------------------------------------------------------
-- The icon by the close button
---------------------------------------------------------------------------
function Map:MakeIcon(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(28, 28)
    b.bg = tex(b, Map.CIRCLE, "BACKGROUND", 24, { 0.12, 0.10, 0.07, 1 })
    b.bg:SetPoint("CENTER")
    b.edge = tex(b, Map.RING, "BORDER", 26, { 0.45, 0.38, 0.22, 1 })
    b.edge:SetPoint("CENTER")
    -- Centre ring with three nodes.
    local r = 6
    for i = 0, 2 do
        local a = -math.pi / 2 + i * 2 * math.pi / 3
        local x, y = math.cos(a) * r, -math.sin(a) * r
        local l = b:CreateLine(nil, "ARTWORK")
        l:SetThickness(1.4)
        l:SetColorTexture(unpack(GOLD))
        l:SetStartPoint("CENTER", b, 0, 0)
        l:SetEndPoint("CENTER", b, x, y)
        local n = tex(b, Map.CIRCLE, "OVERLAY", 5, GOLD)
        n:SetPoint("CENTER", b, "CENTER", x, y)
    end
    local core = tex(b, Map.CIRCLE, "OVERLAY", 6, GOLD, 1)
    core:SetPoint("CENTER")
    b.light = tex(b, Map.CIRCLE, "OVERLAY", 7, LIGHT.off, 2)
    b.light:SetPoint("CENTER", b, "CENTER", 9, 9)
    b.glow = tex(b, Map.GLOW, "BACKGROUND", 44, GOLD, -1)
    b.glow:SetPoint("CENTER")
    b.glow:SetBlendMode("ADD")
    b.glow:SetAlpha(0)
    b.out = tex(b, Map.RING, "OVERLAY", 26, GOLD, 3)
    b.out:SetPoint("CENTER")
    b.out:SetBlendMode("ADD")
    b.out:Hide()
    b.hover = tex(b, Map.CIRCLE, "HIGHLIGHT", 24, { 1, 1, 1, 0.08 })
    b.hover:SetPoint("CENTER")
    b:SetScript("OnClick", function() Map:Toggle() end)
    b:SetScript("OnEnter", function(self) Map:IconTooltip(self) end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    self.icon = b
    self:UpdateIcon()
    return b
end

function Map:UpdateIcon()
    local b = self.icon
    if not b or not MR.Net then return end
    local light = MR.Net:Light()
    b.light:SetVertexColor(unpack(LIGHT[light] or LIGHT.off))
end

function Map:IconTooltip(owner)
    local Net = MR.Net
    GameTooltip:SetOwner(owner, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine("Advanced Market Tool Network Monitor")
    if Net then
        local light, why = Net:Light()
        local c = LIGHT[light] or LIGHT.off
        local n = #Net:Active()
        GameTooltip:AddLine(why, c[1], c[2], c[3])
        GameTooltip:AddLine(string.format("%d player%s sharing now - %s prices in the last hour", n, n == 1 and "" or "s",
            comma(Net:PricesLastHour())), 1, 1, 1)
        local last = Net.feed[#Net.feed]
        if last then GameTooltip:AddLine(string.format("Last: %s %s, %s", last.who, last.text, ago(last.at)), 0.7, 0.7, 0.7) end
    end
    GameTooltip:AddLine("Click to open the network map", 0, 0.8, 1)
    GameTooltip:Show()
end

-- Glow on incoming prices, at most every 3 s, only while visible.
function Map:Pulse()
    local b = self.icon
    if not (b and b:IsVisible()) then return end
    local t = GetTime()
    if self.pulseAt and t - self.pulseAt < 3 then return end
    self.pulseAt = t
    local a = 0.9
    b.glow:SetAlpha(a)
    b:SetScript("OnUpdate", function(self2, elapsed)
        a = a - (elapsed or 0.016) * 0.8
        if a <= 0 then
            self2.glow:SetAlpha(0)
            self2:SetScript("OnUpdate", nil)
        else
            self2.glow:SetAlpha(a)
        end
    end)
end

function Map:Streaming()
    local at = MR.Share and MR.Share.sentPricesAt
    return at ~= nil and time() - at <= Map.STREAM_FOR
end

-- Breathing ring while we send. Separate frame so it doesn't fight the glow.
function Map:Breathe()
    local b = self.icon
    if not (b and b:IsVisible()) then return end
    b.breath = b.breath or CreateFrame("Frame", nil, b)
    if b.breath:GetScript("OnUpdate") then return end
    local ph = 0
    b.out:Show()
    b.breath:SetScript("OnUpdate", function(self2, elapsed)
        ph = ph + (elapsed or 0.016) / Map.RIPPLE_TIME
        if ph >= 1 then
            if Map:Streaming() and b:IsVisible() then
                ph = ph - 1
            else
                b.out:Hide()
                self2:SetScript("OnUpdate", nil)
                return
            end
        end
        b.out:SetSize(26 + 12 * ph, 26 + 12 * ph)
        b.out:SetAlpha(0.5 * (1 - ph))
    end)
end

---------------------------------------------------------------------------
-- The map window
-- Left: you in the middle, up to 25 players (made-up names). Right: figures,
-- last hour's prices, channels, activity. All from traffic we'd see anyway.
---------------------------------------------------------------------------
Map.WIDTH, Map.HEIGHT = 1050, 520 -- minimum size too
Map.SIDE = 450
Map.MAX_DOTS = 25     -- drawn; everyone still counted
Map.FEW = 6           -- at or below this, names show under each
Map.QUIET_ALPHA = 0.4 -- quiet 10+ min
Map.EDGE = 12         -- room for drift
Map.CY = 14           -- legend below
Map.FEED_MAX = 60
Map.BARS = 60

Map.DOING = { scan = "Full Scan", live = "Sharing Prices", ask = "Price Request", status = "Connected" }
-- e.g. "Full Scan - 10h old", "Passing on a scan - 27m old"
function Map.Doing(kind, quiet, at, scanTs, sender)
    if quiet then return "quiet " .. math.floor((time() - (at or time())) / 60) .. " min" end
    local s = Map.DOING[kind] or "Connected"
    if kind == "scan" and MR.Net.PassingOn(sender, scanTs) then s = "Passing on a scan" end
    if kind == "scan" and scanTs and MR.Net.AgeText then s = s .. " - " .. MR.Net.AgeText(scanTs) .. " old" end
    return s
end
Map.LEGEND = { { "scan", "Full Scan" }, { "live", "Sharing Prices" }, { "ask", "Price Requests" }, { "status", "Connected" } }
Map.FOOTNOTE = "*Not actual player names, except yours"

local function savePlace(f)
    local point, _, rel, x, y = f:GetPoint()
    MR.db.settings.netMap = { point = point, rel = rel, x = x, y = y, w = f:GetWidth(), h = f:GetHeight() }
end

local function tile(parent, w, accent)
    local p = UI.Panel(parent, C.panel2)
    p:SetSize(w, 64)
    p.bar = UI.Tex(p, accent, "ARTWORK")
    p.bar:SetPoint("TOPLEFT")
    p.bar:SetPoint("BOTTOMLEFT")
    p.bar:SetWidth(3)
    p.n = UI.Text(p, 20, C.text)
    p.n:SetPoint("TOPLEFT", 12, -7)
    p.l = UI.Text(p, 11, C.text)
    p.l:SetPoint("TOPLEFT", p.n, "BOTTOMLEFT", 0, -4)
    p.l:SetPoint("RIGHT", -8, 0)
    p.l:SetJustifyH("LEFT")
    p.l:SetWordWrap(true)
    p.s = UI.Text(p, 10, C.muted)
    p.s:SetPoint("TOPLEFT", p.l, "BOTTOMLEFT", 0, -2)
    p.s:SetPoint("RIGHT", -8, 0)
    p.s:SetJustifyH("LEFT")
    p.s:SetWordWrap(false)
    return p
end

function Map:Create()
    if self.frame then return self.frame end
    local f = CreateFrame("Frame", "AdvancedMarketToolNetworkMap", UIParent)
    self.frame = f
    local saved = MR.db and MR.db.settings.netMap or {}
    f:SetSize(math.max(Map.WIDTH, saved.w or 0), math.max(Map.HEIGHT, saved.h or 0))
    if saved.point then
        f:SetPoint(saved.point, UIParent, saved.rel or saved.point, saved.x or 0, saved.y or 0)
    else
        f:SetPoint("CENTER")
    end
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:SetResizable(true)
    local maxW = math.max(Map.WIDTH, math.floor((UIParent:GetWidth() or 0) > 0 and UIParent:GetWidth() or 2200))
    local maxH = math.max(Map.HEIGHT, math.floor((UIParent:GetHeight() or 0) > 0 and UIParent:GetHeight() or 1400))
    if f.SetResizeBounds then
        f:SetResizeBounds(Map.WIDTH, Map.HEIGHT, maxW, maxH)
    elseif f.SetMinResize then
        f:SetMinResize(Map.WIDTH, Map.HEIGHT)
        f:SetMaxResize(maxW, maxH)
    end
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self2) self2:StopMovingOrSizing() savePlace(self2) end)
    f.bg = UI.Tex(f, { C.bg[1], C.bg[2], C.bg[3], 1 }) -- opaque
    f.bg:SetAllPoints()
    UI.Border(f)
    UI.Decorate(f)
    f:Hide()
    tinsert(UISpecialFrames, "AdvancedMarketToolNetworkMap")

    local title = UI.Text(f, 15, C.title)
    title:SetPoint("TOPLEFT", 16, -14)
    title:SetText("Advanced Market Tool Network Monitor")
    self.live = tex(f, Map.CIRCLE, "ARTWORK", 8, COL.live)
    self.live:SetPoint("LEFT", title, "RIGHT", 12, 0)
    self.liveText = UI.Text(f, 9, COL.live)
    self.liveText:SetPoint("LEFT", self.live, "RIGHT", 4, 0)
    self.liveText:SetText("LIVE")
    local close = UI.Button(f, "x", 28, 24, "ghost")
    close:SetPoint("TOPRIGHT", -6, -8)
    close:SetScript("OnClick", function() f:Hide() end)
    UI.ClassicClose(f, close)
    local rule = UI.Tex(f, C.border)
    rule:SetPoint("TOPLEFT", 1, -42)
    rule:SetPoint("TOPRIGHT", -1, -42)
    rule:SetHeight(1)

    local field = CreateFrame("Frame", nil, f)
    field:SetPoint("TOPLEFT", 1, -43)
    field:SetPoint("BOTTOMLEFT", 1, 1)
    self.field = field
    local split = UI.Tex(f, C.border)
    split:SetPoint("TOPLEFT", field, "TOPRIGHT", 0, 0)
    split:SetPoint("BOTTOMLEFT", field, "BOTTOMRIGHT", 0, 0)
    split:SetWidth(1)
    self.back = tex(field, Map.GLOW, "BACKGROUND", 300, { 0.45, 0.36, 0.2, 0.18 }, -1)
    self.rings = {}
    for i = 1, 3 do self.rings[i] = tex(field, Map.RING, "BACKGROUND", 100, { 0.35, 0.30, 0.22, 0.30 }) end

    -- Fixed set, reused. Each player's parts sit on one frame so moving it moves everything.
    self.dots = {}
    for i = 1, Map.MAX_DOTS do
        local d = { index = i }
        d.spoke = field:CreateLine(nil, "BORDER")
        d.spoke:SetThickness(1.2)
        d.spoke:SetColorTexture(unpack(LINE))
        d.web = field:CreateLine(nil, "BORDER")
        d.web:SetThickness(1)
        d.web:SetColorTexture(unpack(LINE))
        local h = CreateFrame("Button", nil, field)
        h:SetSize(26, 26)
        h:SetPoint("CENTER", field, "CENTER", 0, 0)
        d.holder = h
        d.glow = tex(h, Map.GLOW, "BACKGROUND", 60, nil, 1)
        d.glow:SetPoint("CENTER")
        d.glow:SetBlendMode("ADD")
        d.fill = tex(h, Map.CIRCLE, "ARTWORK", 18, { 0.09, 0.08, 0.06, 1 }, -1)
        d.fill:SetPoint("CENTER")
        d.ring = tex(h, Map.RING, "ARTWORK", 20)
        d.ring:SetPoint("CENTER")
        d.core = tex(h, Map.CIRCLE, "ARTWORK", 7, nil, 1)
        d.core:SetPoint("CENTER")
        d.flash = tex(h, Map.RING, "OVERLAY", 30, { 1, 1, 1, 1 }, 2)
        d.flash:SetPoint("CENTER")
        d.flash:SetBlendMode("ADD")
        d.flash:Hide()
        d.name = UI.Text(h, 12, C.text)
        d.detail = UI.Text(h, 10, C.muted, "CENTER")
        h:SetScript("OnEnter", function() Map:ShowCard(d) end)
        h:SetScript("OnLeave", function() Map:HideCard(d) end)
        d.spoke:SetStartPoint("CENTER", field, 0, Map.CY)
        d.spoke:SetEndPoint("CENTER", h, 0, 0)
        h:Hide()
        d.spoke:Hide()
        d.web:Hide()
        self.dots[i] = d
    end

    -- You: own name and a dial that spins faster while we send.
    local you = CreateFrame("Frame", nil, field)
    you:SetSize(80, 80)
    you:SetPoint("CENTER", field, "CENTER", 0, Map.CY)
    self.you = you
    self.youGlow = tex(you, Map.GLOW, "BACKGROUND", 110, { 1, 0.82, 0, 0.22 })
    self.youGlow:SetPoint("CENTER")
    self.youGlow:SetBlendMode("ADD")
    self.dial = tex(you, MEDIA .. "dial.tga", "ARTWORK", 66, { 1, 0.82, 0, 0.8 })
    self.dial:SetPoint("CENTER")
    local youFill = tex(you, Map.CIRCLE, "OVERLAY", 42, { 0.17, 0.14, 0.09, 1 })
    youFill:SetPoint("CENTER")
    self.youRing = tex(you, Map.RING, "OVERLAY", 46, GOLD, 1)
    self.youRing:SetPoint("CENTER")
    local youText = UI.Text(you, 12, GOLD, "CENTER")
    youText:SetPoint("CENTER")
    youText:SetText("You")
    self.myName = UI.Text(you, 12, GOLD, "CENTER")
    self.myName:SetPoint("TOP", you, "CENTER", 0, -38)
    self.myName:SetWidth(220)
    self.held = UI.Text(you, 10, C.muted, "CENTER")
    self.held:SetPoint("TOP", self.myName, "BOTTOM", 0, -3)
    self.held:SetWidth(220)
    self.listening = UI.Text(you, 11, C.muted, "CENTER")
    self.listening:SetPoint("TOP", self.held, "BOTTOM", 0, -8)
    self.listening:SetWidth(260)
    self.listening:SetText("Listening for other players...")

    self.legend = {}
    local lx = 14
    for _, k in ipairs(Map.LEGEND) do
        local dot = tex(field, Map.CIRCLE, "ARTWORK", 8, COL[k[1]])
        dot:SetPoint("BOTTOMLEFT", lx, 14)
        local t = UI.Text(field, 11, C.muted)
        t:SetPoint("LEFT", dot, "RIGHT", 4, 0)
        t:SetText(k[2])
        self.legend[#self.legend + 1] = t
        lx = lx + 24 + (t:GetStringWidth() or 60)
    end
    self.footnote = UI.Text(field, 10, C.muted)
    self.footnote:SetPoint("BOTTOMLEFT", 14, 34)
    self.footnote:SetText(Map.FOOTNOTE)

    self:MakeCard(field)

    local side = CreateFrame("Frame", nil, f)
    side:SetPoint("TOPLEFT", field, "TOPRIGHT", 14, -12)
    side:SetPoint("BOTTOMRIGHT", -14, 24)
    self.side = side
    local bw = math.floor((Map.SIDE - 28 - 8) / 2)
    local accents = { COL.live, COL.ask, GOLD, COL.scan }
    self.stats = {}
    for i = 1, 4 do
        local box = tile(side, bw, accents[i])
        box:SetPoint("TOPLEFT", ((i - 1) % 2) * (bw + 8), -math.floor((i - 1) / 2) * 72)
        self.stats[i] = box
    end
    local chartTitle = UI.Text(side, 11, C.muted)
    chartTitle:SetPoint("TOPLEFT", 0, -148)
    chartTitle:SetText("Prices from the network - last hour")
    local chart = UI.Panel(side, C.panel2)
    chart:SetPoint("TOPLEFT", 0, -164)
    chart:SetPoint("RIGHT", side, "RIGHT", 0, 0)
    chart:SetHeight(44)
    self.chart = chart
    self.bars = {}
    for i = 1, Map.BARS do
        local b = UI.Tex(chart, COL.live, "ARTWORK")
        b:SetPoint("BOTTOMLEFT", 2, 3)
        b:SetSize(4, 1)
        b:Hide()
        self.bars[i] = b
    end
    local ago60 = UI.Text(side, 9, C.muted)
    ago60:SetPoint("TOPLEFT", chart, "BOTTOMLEFT", 0, -2)
    ago60:SetText("60 min ago")
    local nowT = UI.Text(side, 9, C.muted, "RIGHT")
    nowT:SetPoint("TOPRIGHT", chart, "BOTTOMRIGHT", 0, -2)
    nowT:SetText("now")
    self.lines = {}
    for i = 1, 3 do
        local dot = tex(side, Map.CIRCLE, "ARTWORK", 8)
        local t = UI.Text(side, 11, C.text)
        t:SetPoint("LEFT", dot, "RIGHT", 5, 0)
        t:SetWordWrap(false)
        self.lines[i] = { dot = dot, text = t }
    end
    self.lines[1].dot:SetPoint("TOPLEFT", 0, -230)
    self.lines[2].dot:SetPoint("LEFT", self.lines[1].text, "RIGHT", 14, 0)
    self.lines[3].dot:SetPoint("TOPLEFT", 0, -248)
    self.lines[3].text:SetPoint("RIGHT", side, "RIGHT", 0, 0)
    local feed = UI.Panel(side, C.panel2)
    feed:SetPoint("TOPLEFT", 0, -268)
    feed:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", 0, 0)
    self.feedBox = feed
    self.feedLines = {}
    for i = 1, Map.FEED_MAX do
        local dot = tex(feed, Map.CIRCLE, "ARTWORK", 7)
        dot:SetPoint("TOPLEFT", 9, -11 - (i - 1) * 18)
        local at = UI.Text(feed, 11, C.muted)
        at:SetPoint("LEFT", dot, "RIGHT", 6, 0)
        local t = UI.Text(feed, 11, C.text)
        t:SetWordWrap(false)
        self.feedLines[i] = { dot = dot, at = at, text = t }
    end

    local ver = UI.Text(f, 10, C.muted, "RIGHT")
    ver:SetPoint("BOTTOMRIGHT", -26, 7)
    ver:SetText("Advanced Market Tool " .. tostring(MR.version))
    self.version = ver

    -- Right-click resets size.
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip:SetFrameLevel((f:GetFrameLevel() or 1) + 20)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:RegisterForClicks("RightButtonUp")
    grip:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then f:StartSizing("BOTTOMRIGHT") end
    end)
    grip:SetScript("OnMouseUp", function()
        f:StopMovingOrSizing()
        savePlace(f)
    end)
    grip:SetScript("OnClick", function()
        f:SetSize(Map.WIDTH, Map.HEIGHT)
        savePlace(f)
    end)
    grip:SetScript("OnEnter", function(self2)
        GameTooltip:SetOwner(self2, "ANCHOR_TOP")
        GameTooltip:AddLine("Drag to resize")
        GameTooltip:AddLine("Right-click to reset size", 1, 1, 1)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", GameTooltip_Hide)
    self.grip = grip

    if self.CreateFx then self:CreateFx(field) end

    f:SetScript("OnSizeChanged", function() pcall(Map.Layout, Map) end)
    f:SetScript("OnShow", function()
        Map.cov = nil
        pcall(Map.Layout, Map)
        pcall(Map.Refresh, Map)
        Map.ticker = C_Timer.NewTicker(1, function() pcall(Map.Refresh, Map) end)
        if Map.StartFx then pcall(Map.StartFx, Map) end
    end)
    f:SetScript("OnHide", function()
        if Map.ticker then Map.ticker:Cancel() Map.ticker = nil end
        if Map.StopFx then pcall(Map.StopFx, Map) end
        Map.cardFor = nil
        if Map.card then Map.card:Hide() end
    end)
    self:Layout()
    return f
end

function Map:Toggle()
    local f = self:Create()
    if f:IsShown() then f:Hide() else f:Show() end
end

function Map:Layout()
    local f, field = self.frame, self.field
    if not f then return end
    local w = math.max(Map.WIDTH, f:GetWidth() or Map.WIDTH)
    local h = math.max(Map.HEIGHT, f:GetHeight() or Map.HEIGHT)
    self.fieldW = w - Map.SIDE - 2
    self.fieldH = h - 44
    field:SetWidth(self.fieldW)
    self.R = math.floor(math.min(self.fieldW - 140, self.fieldH - 120) / 2)
    self.back:SetSize(self.R * 2.2, self.R * 2.2)
    self.back:ClearAllPoints()
    self.back:SetPoint("CENTER", field, "CENTER", 0, Map.CY)
    for i, k in ipairs({ 0.38, 0.68, 0.98 }) do
        local r = self.rings[i]
        r:SetSize(self.R * 2 * k, self.R * 2 * k)
        r:ClearAllPoints()
        r:SetPoint("CENTER", field, "CENTER", 0, Map.CY)
    end
    local fh = (h - 43 - 12 - 24) - 268
    self.feedFit = math.max(1, math.min(Map.FEED_MAX, math.floor((fh - 14) / 18)))
    if self.frame:IsShown() then pcall(Map.Refresh, Map) end
end

-- Up to 6 players on one ring, names under. More: one ring (to 12) or two, names beside.
function Map:Place(i, n)
    local R = self.R or 150
    if n <= 3 then
        local angles = { { 180 }, { 200, -20 }, { 210, -30, 90 } }
        return math.rad(angles[n][i]), R * 0.78
    end
    if n <= 12 then
        return -math.pi / 2 + (i - 1) * 2 * math.pi / n, R * (n <= Map.FEW and 0.82 or 0.92)
    end
    local outer = math.ceil(n * 0.55)
    if i <= outer then
        return -math.pi / 2 + (i - 1) * 2 * math.pi / outer, R * 0.95
    end
    local inner = n - outer
    return -math.pi / 2 + (i - outer - 0.5) * 2 * math.pi / inner, R * 0.58
end

function Map.DotSize(sender, few)
    local got = MR.Net and MR.Net.fromPeer[sender] or 0
    local r = 8 + math.min(7, math.log10(1 + got) * 2.2)
    return few and r * 1.25 or r
end

function Map:Refresh()
    local Net = MR.Net
    if not (self.frame and self.frame:IsShown() and Net) then return end
    local list = Net:Active()
    local total = #list
    local n = math.min(total, Map.MAX_DOTS)
    local few = n <= Map.FEW
    self.few = few
    self.count = n
    self.pos = {}
    local half = (self.fieldW or 600) / 2 - Map.EDGE
    for i, d in ipairs(self.dots) do
        local p = list[i]
        if p and i <= n then
            local newSender = d.sender ~= p.sender
            d.sender, d.kind, d.quiet, d.at, d.scanTs = p.sender, p.kind, p.quiet, p.at, p.scanTs
            d.angle, d.dist = self:Place(i, n)
            -- Only touch what changed; re-setting the same values every second makes them blink.
            if self.PlaceDot then self:PlaceDot(d) else
                d.x, d.y = math.cos(d.angle) * d.dist, math.sin(d.angle) * d.dist * 0.94
                d.holder:ClearAllPoints()
                d.holder:SetPoint("CENTER", self.field, "CENTER", d.x, d.y + Map.CY)
            end
            local c = COL[p.kind] or COL.status
            local r = Map.DotSize(p.sender, few)
            d.r = r
            if d.sizedR ~= r then
                d.sizedR = r
                d.holder:SetSize(r * 2 + 8, r * 2 + 8)
                d.ring:SetSize(r * 2 + 6, r * 2 + 6)
                d.fill:SetSize(r * 2 + 3, r * 2 + 3)
                d.core:SetSize(r * 0.9, r * 0.9)
                d.glow:SetSize(r * 2 + 44, r * 2 + 44)
            end
            if d.col ~= c then
                d.col = c
                d.ring:SetVertexColor(unpack(c))
                d.core:SetVertexColor(unpack(c))
                d.glow:SetVertexColor(c[1], c[2], c[3], 1)
            end
            if d.nameText ~= p.name then d.nameText = p.name d.name:SetText(p.name) end
            -- Box ends inside the map so long names wrap instead of spilling over.
            local x = d.x or 0
            local key = (few and "few" or (x < 0 and "left" or "right")) .. ":" .. x .. ":" .. r .. ":" .. half
            if d.layoutKey ~= key then
                d.layoutKey = key
                d.name:ClearAllPoints()
                d.detail:ClearAllPoints()
                d.name:SetWordWrap(true)
                if few then
                    d.name:SetWidth(math.max(60, math.min(180, 2 * (half - math.abs(x)))))
                    d.name:SetJustifyH("CENTER")
                    d.name:SetPoint("TOP", d.holder, "CENTER", 0, -(r + 8))
                    d.detail:SetPoint("TOP", d.name, "BOTTOM", 0, -2)
                    d.detail:SetWidth(180)
                else
                    d.name:SetWidth(math.max(60, half - math.abs(x) - r - 10))
                    if x < 0 then
                        d.name:SetJustifyH("RIGHT")
                        d.name:SetPoint("RIGHT", d.holder, "CENTER", -(r + 8), 0)
                    else
                        d.name:SetJustifyH("LEFT")
                        d.name:SetPoint("LEFT", d.holder, "CENTER", r + 8, 0)
                    end
                end
            end
            if few then
                local doing = Map.Doing(p.kind, p.quiet, p.at, p.scanTs, p.sender)
                if d.detail:GetText() ~= doing then d.detail:SetText(doing) end
                local tc = p.kind == "scan" and not p.quiet and COL.scan or C.muted
                if d.detailCol ~= tc then d.detailCol = tc d.detail:SetTextColor(unpack(tc)) end
                if not d.detail:IsShown() then d.detail:Show() end
                if not d.name:IsShown() then d.name:Show() end
            else
                if d.detail:IsShown() then d.detail:Hide() end
                local show = Map.NameShown(d)
                if d.name:IsShown() ~= show then d.name:SetShown(show) end
                d.nameShown = show
            end
            if newSender then
                -- Just joined: grow in.
                if self.JoinPending and self:JoinPending(p.sender) then
                    d.joinT = 0
                else
                    d.joinT = nil
                    d.flash:Hide()
                end
            end
            if not d.holder:IsShown() then d.holder:Show() end
            if not d.spoke:IsShown() then d.spoke:Show() end
            local alpha = p.quiet and Map.QUIET_ALPHA or 1
            if not d.joinT and d.alphaSet ~= alpha then d.alphaSet = alpha d.holder:SetAlpha(alpha) end
            -- Match the animation's brightness so lines don't jump.
            local sa = Map.SpokeAlpha(d)
            if d.spokeA ~= sa then d.spokeA = sa d.spoke:SetAlpha(sa) end
            self.pos[p.sender] = d
        else
            if d.sender then d.sender = nil end
            if d.holder:IsShown() then d.holder:Hide() end
            if d.spoke:IsShown() then d.spoke:Hide() end
            if d.web:IsShown() then d.web:Hide() end
            d.webTo = nil
        end
    end
    -- Web: each player joined to the next on their ring (3+).
    for i = 1, n do
        local d = self.dots[i]
        local j = i % n + 1
        if n > 12 then
            local outer = math.ceil(n * 0.55)
            if i <= outer then j = i % outer + 1 else j = (i - outer) % (n - outer) + outer + 1 end
        end
        local e = self.dots[j]
        if n >= 3 and e and e ~= d then
            -- Anchored to both players; only reset when the pair changes.
            if d.webTo ~= e then
                d.webTo = e
                d.web:ClearAllPoints()
                d.web:SetStartPoint("CENTER", d.holder, 0, 0)
                d.web:SetEndPoint("CENTER", e.holder, 0, 0)
                d.web:SetAlpha(Map.WEB_ALPHA)
            end
            if not d.web:IsShown() then d.web:Show() end
        else
            if d.web:IsShown() then d.web:Hide() end
            d.webTo = nil
        end
    end

    self.myName:SetText(Net.MyName())
    -- Own count, separate from the status one.
    if not self.cov or GetTime() - (self.covAt or 0) >= 15 then
        local ok, cov = pcall(MR.Share.CountCoverage, MR.Share)
        self.cov, self.covAt = ok and type(cov) == "table" and cov or nil, GetTime()
    end
    local cov = self.cov
    self.held:SetText(cov and (comma(cov.total) .. " Items in Database") or "")
    self.listening:SetShown(n == 0)

    local st = MR.Share.stats
    local streaming = 0
    for _, p in ipairs(list) do if p.kind == "scan" and not p.quiet then streaming = streaming + 1 end end
    local avg = Net:AnswerTime()
    local sub4 = {}
    if total > Map.MAX_DOTS then sub4[#sub4 + 1] = Map.MAX_DOTS .. " shown" end
    if streaming > 0 then sub4[#sub4 + 1] = streaming .. " streaming a Full Scan" end
    local stats = {
        { comma(st.updated or 0), "prices from other players", "this session" },
        { comma(st.answered or 0), "requests you answered", avg and string.format("average %.1f s", avg) or "none yet this session" },
        { comma(st.shared or 0), "prices you shared", "this session" },
        { tostring(total), total == 1 and "player sharing now" or "players sharing now", table.concat(sub4, " - ") },
    }
    for i, box in ipairs(self.stats) do
        box.n:SetText(stats[i][1])
        box.l:SetText(stats[i][2])
        box.s:SetText(stats[i][3])
    end

    -- Newest bar still counting.
    local mins = {}
    for _, v in ipairs(Net.minutes) do mins[#mins + 1] = v end
    mins[#mins + 1] = math.max(0, (st.updated or 0) - (Net.updatedSeen or st.updated or 0))
    while #mins > Map.BARS do table.remove(mins, 1) end
    local top = 1
    for _, v in ipairs(mins) do if v > top then top = v end end
    local cw = (self.chart:GetWidth() or 400) - 4
    local step = cw / Map.BARS
    local ch = (self.chart:GetHeight() or 44) - 6
    for i, b in ipairs(self.bars) do
        local v = mins[#mins - (Map.BARS - i)]
        if v and v > 0 then
            b:ClearAllPoints()
            b:SetPoint("BOTTOMLEFT", self.chart, "BOTTOMLEFT", 2 + (i - 1) * step, 3)
            b:SetSize(math.max(1, step - 1), math.max(1, v / top * ch))
            b:Show()
        else
            b:Hide()
        end
    end
    self.newestBar = self.bars[Map.BARS]

    local s = Net:Summary()
    local light, why = Net:Light()
    local ST = Net.STATE_TEXT
    local function chan(label, state, okCol)
        local text = state == "o" and "Connected" or (ST[state] or "?")
        local c = state == "o" and okCol or LIGHT[(state == "f" or state == "x") and "bad" or "wait"]
        return c, label .. ": " .. text
    end
    local rows = {
        { chan("Main channel", s.main.state, LIGHT.ok) },
        { chan("Backup channel", s.backup.state, LIGHT.ok) },
        { LIGHT[light] or LIGHT.off, why },
    }
    for i, r in ipairs(self.lines) do
        r.dot:SetVertexColor(unpack(rows[i][1]))
        r.text:SetText(rows[i][2])
    end

    local out, others = {}, 0
    for i = #Net.feed, 1, -1 do
        local e = Net.feed[i]
        if not e.mine then others = others + 1 end
        out[#out + 1] = { at = e.at, kind = e.kind,
            text = e.who .. " " .. e.text .. ((e.n or 1) > 1 and string.format(" (x%d)", e.n) or "") }
    end
    -- Nobody heard yet.
    if others == 0 then
        local last = MR.db and MR.db.netLast
        if last and not last.f then last = nil end -- older saves hold a real name
        out[#out + 1] = { text = last and string.format("Last player heard: %s, %s", last.n, ago(last.at)) or "No other player heard yet" }
        local m = MR.market
        if m and (m.lastFull or 0) > 0 then out[#out + 1] = { text = "Your last full scan: " .. ago(m.lastFull) } end
        out[#out + 1] = { text = "Other players show up here as they come online." }
    end
    local fit = self.feedFit or 9
    for i, line in ipairs(self.feedLines) do
        local e = i <= fit and out[i]
        if e then
            line.dot:SetVertexColor(unpack(COL[e.kind] or C.muted))
            line.dot:SetShown(e.kind ~= nil)
            line.at:SetText(e.at and date("%H:%M:%S", e.at) or "")
            -- Lines without a time start at the left edge, under the dots.
            line.text:ClearAllPoints()
            if e.at then
                line.text:SetPoint("LEFT", line.at, "RIGHT", 8, 0)
            else
                line.text:SetPoint("LEFT", line.dot, "LEFT", 0, 0)
            end
            line.text:SetPoint("RIGHT", self.feedBox, "RIGHT", -8, 0)
            line.text:SetText(e.text)
            line.at:Show()
            line.text:Show()
        else
            line.dot:Hide()
            line.at:Hide()
            line.text:Hide()
        end
    end

    if self.cardFor then self:FillCard(self.cardFor) end
end

---------------------------------------------------------------------------
-- The player card (hover a player)
---------------------------------------------------------------------------
Map.CARD_ROWS = { "Version", "Prices they hold", "Their last full scan", "Sent you this session",
    "Their requests you answered", "Activity" }

function Map:MakeCard(field)
    local c = CreateFrame("Frame", nil, field)
    c:SetSize(240, 150)
    c:SetFrameLevel((field:GetFrameLevel() or 1) + 30)
    c.bg = UI.Tex(c, { 0.05, 0.05, 0.05, 0.96 })
    c.bg:SetAllPoints()
    UI.Border(c)
    c.title = UI.Text(c, 12, C.text)
    c.title:SetPoint("TOPLEFT", 10, -9)
    c.note = UI.Text(c, 9, C.muted)
    c.note:SetPoint("TOPLEFT", c.title, "BOTTOMLEFT", 0, -3)
    c.note:SetText("*Not actual player name")
    c.rows = {}
    for i, label in ipairs(Map.CARD_ROWS) do
        local k = UI.Text(c, 11, C.muted)
        k:SetPoint("TOPLEFT", 10, -44 - (i - 1) * 16)
        k:SetText(label)
        local v = UI.Text(c, 11, C.text, "RIGHT")
        v:SetPoint("TOPRIGHT", -10, -44 - (i - 1) * 16)
        c.rows[i] = v
    end
    c:Hide()
    self.card = c
end

-- Only what they told us plus our own counts; "-" if unknown.
function Map.CardValues(sender, kind, quiet, at, scanTs)
    local Net = MR.Net
    local st = Net.peers[sender]
    local ver = (st and st.ver) or (MR.Share.peerVersions and MR.Share.peerVersions[sender])
    local held = st and st.items and st.items > 0 and comma(st.items) or "-"
    local full = "-"
    if st and st.fullAgo and st.at then full = ago(st.at - st.fullAgo * 60) end
    local asked = Net.asksFrom[sender] or 0
    local doing = Map.Doing(kind, quiet, at, scanTs, sender)
    return {
        ver or "-", held, full,
        comma(Net.fromPeer[sender] or 0) .. " prices",
        asked > 0 and string.format("%d of %d", math.min(asked, Net.answeredFor[sender] or 0), asked) or "none asked",
        doing,
    }
end

function Map:FillCard(d)
    local c = self.card
    if not (c and d and d.sender) then return end
    c.title:SetText(MR.Net.FakeName(d.sender) .. "*")
    c.title:SetTextColor(unpack(COL[d.kind] or COL.status))
    for i, v in ipairs(Map.CardValues(d.sender, d.kind, d.quiet, d.at, d.scanTs)) do c.rows[i]:SetText(v) end
end

function Map:ShowCard(d)
    if not (d and d.sender and self.card) then return end
    self.cardFor = d
    self:FillCard(d)
    local c = self.card
    c:ClearAllPoints()
    local x, y = d.x or 0, (d.y or 0) + Map.CY
    local half = (self.fieldW or 600) / 2
    local fh = (self.fieldH or 476) / 2
    local cx = x < 0 and (x + d.r + 14) or (x - d.r - 14 - 240)
    cx = math.max(-half + 6, math.min(half - 246, cx))
    local cy = math.max(-fh + 156, math.min(fh - 6, y + 40))
    c:SetPoint("TOPLEFT", self.field, "CENTER", cx, cy)
    c:Show()
    if not self.few then d.name:Show() end
end

function Map:HideCard(d)
    if self.cardFor == d then self.cardFor = nil end
    if self.card then self.card:Hide() end
    if d and not self.few and d.name then d.name:SetShown(Map.NameShown(d)) end
end

-- Shared by the redraw and the animation.
function Map.SpokeAlpha(d)
    local h = (Map.heat and d.sender and Map.heat[d.sender]) or 0
    local lit = math.min(1, h / 2)
    return (d.quiet and Map.QUIET_ALPHA or 1) * (0.45 + 0.55 * lit)
end

function Map.NameShown(d)
    if Map.few then return true end
    if Map.cardFor == d then return true end
    if d.kind == "scan" and not d.quiet then return true end
    return d.nameUntil ~= nil and GetTime() < d.nameUntil
end

-- Recount right away instead of waiting up to 15 s.
MR:RegisterCallback("FULL_SCAN_DONE", function()
    Map.cov = nil
    if Map.frame and Map.frame:IsShown() then pcall(Map.Refresh, Map) end
end)

MR:RegisterCallback("NET_SENT", function()
    pcall(Map.Breathe, Map)
end)

-- Every 5 s, only while shown.
C_Timer.NewTicker(5, function()
    if Map.icon and Map.icon:IsVisible() then pcall(Map.UpdateIcon, Map) end
end)
