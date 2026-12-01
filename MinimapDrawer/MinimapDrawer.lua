-- Minimap Drawer: collects the addon buttons around the minimap into a drawer
-- that opens when you click the drawer's own minimap button.
--
-- Buttons you don't want collected stay on the minimap (settings page, Options.lua).
-- Left-click the drawer button: open/close. Right-click: settings. Drag: move it around the minimap.
--
-- /drawer          open the settings page
-- /drawer open     open/close the drawer
-- /drawer scan     look for new minimap buttons now
-- /drawer reset    let every button go back to the minimap and forget the choices

local ADDON_NAME, ns = ...

local db
local captured = {}   -- button -> saved state (parent, points, ...) to put it back
local hooked = {}     -- button -> true once our OnShow/OnHide/OnClick hooks are on
ns.known = {}         -- name -> button, every candidate seen this session

local BUTTON_ART = "Interface\\AddOns\\MinimapDrawer\\img\\button"   -- logo without its ring
local CELL = 36       -- grid cell size of the drawer
local PAD = 8

-- Raw frame methods: captured buttons get no-op SetPoint/ClearAllPoints/SetParent
-- so their addon can't pull them back onto the minimap; we position them with these.
local proto = CreateFrame("Frame")
local RawSetPoint = proto.SetPoint
local RawClearAllPoints = proto.ClearAllPoints
local RawSetParent = proto.SetParent
local function noop() end

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffMinimap Drawer:|r " .. msg)
end

-- Blizzard's own minimap widgets: never collected
local IGNORE = {
    MinimapZoomIn = true, MinimapZoomOut = true, MiniMapTracking = true, MiniMapTrackingButton = true,
    MiniMapTrackingFrame = true, GameTimeFrame = true, TimeManagerClockButton = true,
    MiniMapMailFrame = true, MiniMapWorldMapButton = true, MinimapZoneTextButton = true,
    MiniMapBattlefieldFrame = true, MiniMapLFGFrame = true, LFGMinimapFrame = true,
    QueueStatusMinimapButton = true, QueueStatusButton = true, ExpansionLandingPageMinimapButton = true,
    GarrisonLandingPageMinimapButton = true, AddonCompartmentFrame = true, MinimapBackdrop = true,
    MiniMapInstanceDifficulty = true, GuildInstanceDifficulty = true, MiniMapChallengeMode = true,
    MiniMapVoiceChatFrame = true, MiniMapMeetingStoneFrame = true, MinimapToggleButton = true,
    MiniMapRecordingButton = true, HelpOpenTicketButton = true, HelpOpenWebTicketButton = true,
    MinimapCluster = true, MiniMapBattlefieldIcon = true, MinimapNorthTag = true,
    MinimapCompassTexture = true, MinimapBorder = true, MinimapBorderTop = true,
}
-- Map pins and other non-button minimap children (by name pattern)
local IGNORE_PATTERNS = {
    "^Mini[Mm]ap",              -- Blizzard (addon buttons named like this are rare)
    "^MinimapDrawer",
    "^Questie", "^GatherMate", "^Gatherer", "^HandyNotes", "^TomTom", "^Carbonite",
    "^Routes", "^HereBeDragons", "^HBD", "^DBMHudMap", "^ElvUI", "Pin",
}

-- Short readable name for a button ("LibDBIcon10_Details" -> "Details")
function ns.DisplayName(name)
    local s = name:gsub("^LibDBIcon10_", "")
    s = s:gsub("_?[Mm]ini[Mm]ap_?[Bb]utton$", ""):gsub("_?[Mm]ini[Mm]ap$", ""):gsub("_?Button$", "")
    if s == "" then s = name end
    return s
end

-- Best guess at the button's icon texture (for the settings list)
function ns.IconOf(btn)
    if not btn then return nil end
    local ok, tex = pcall(function()
        local t = btn.icon or btn.Icon or (btn.GetNormalTexture and btn:GetNormalTexture())
        if t and t.GetTexture then return t:GetTexture() end
        for _, region in ipairs({ btn:GetRegions() }) do
            if region:IsObjectType("Texture") and region:GetDrawLayer() == "ARTWORK" then
                return region:GetTexture()
            end
        end
    end)
    if ok then return tex end
end

local toggle, drawer

local function IsCandidate(f)
    if f == toggle or f == drawer or captured[f] then return captured[f] ~= nil end
    if type(f) ~= "table" or not f.GetName or not f.IsObjectType then return false end
    local name = f:GetName()
    if type(name) ~= "string" or IGNORE[name] then return false end
    if f.IsForbidden and f:IsForbidden() then return false end
    -- ourselves, also as a copy another addon made (Leatrix Plus: LeaPlusCustomIcon_MinimapDrawerButton)
    if name:find("MinimapDrawer") then return false end
    if name:find("^LibDBIcon10_") then return true end
    for _, pattern in ipairs(IGNORE_PATTERNS) do
        if name:find(pattern) then return false end
    end
    if name:find("%d$") then return false end   -- numbered = pins / pooled frames
    local ok, w, h = pcall(f.GetSize, f)
    if not ok or not w or w < 14 or w > 64 or h < 14 or h > 64 then return false end
    if f:IsObjectType("Button") then return true end
    local lname = name:lower()
    return f:IsObjectType("Frame") and f:IsMouseEnabled()
        and (lname:find("button") or lname:find("minimap")) and true or false
end

-- ---------------------------------------------------------------- drawer frame

local QueueLayout

-- Every button name we know (seen this session or saved), in the user's order;
-- names never ordered go last, alphabetically
function ns.OrderedNames()
    local set, names, rank = {}, {}, {}
    for name in pairs(db.collect) do set[name] = true end
    for name in pairs(ns.known) do set[name] = true end
    for name in pairs(set) do names[#names + 1] = name end
    for i, name in ipairs(db.order) do rank[name] = rank[name] or i end
    table.sort(names, function(a, b)
        local ra, rb = rank[a], rank[b]
        if ra and rb then return ra < rb end
        if ra or rb then return ra ~= nil end
        return ns.DisplayName(a):lower() < ns.DisplayName(b):lower()
    end)
    return names
end

-- Put a button at position j of the order (settings page drag and drop)
function ns.MoveTo(name, j)
    local names = ns.OrderedNames()
    for k, n in ipairs(names) do
        if n == name then table.remove(names, k) break end
    end
    table.insert(names, math.max(1, math.min(#names + 1, j)), name)
    db.order = names
    QueueLayout()
end

local function Layout()
    if not drawer then return end
    local list = {}
    for _, name in ipairs(ns.OrderedNames()) do
        local btn = ns.known[name]
        if btn and captured[btn] and btn:IsShown() then list[#list + 1] = btn end
    end
    local cols = math.max(1, math.min(db.columns, #list))
    local rows = math.max(1, math.ceil(#list / cols))
    for i, btn in ipairs(list) do
        local c, r = (i - 1) % cols, math.floor((i - 1) / cols)
        local w, h = btn:GetSize()
        local scale = 1
        local big = math.max(w or 0, h or 0)
        if big > CELL - 4 then scale = (CELL - 4) / big end
        btn:SetScale(scale)
        -- some buttons pin their strata/level (e.g. to stay under the minimap border): unpin in the drawer
        if btn.SetFixedFrameStrata then btn:SetFixedFrameStrata(false) end
        if btn.SetFixedFrameLevel then btn:SetFixedFrameLevel(false) end
        btn:SetFrameStrata(drawer:GetFrameStrata())
        btn:SetFrameLevel(drawer:GetFrameLevel() + 5)
        if btn.fadeOut then pcall(btn.fadeOut.Stop, btn.fadeOut) end
        btn:SetAlpha(1)
        RawClearAllPoints(btn)
        RawSetPoint(btn, "CENTER", drawer, "TOPLEFT",
            (PAD + c * CELL + CELL / 2) / scale, -(PAD + r * CELL + CELL / 2) / scale)
    end
    if #list == 0 then
        drawer.empty:Show()
        drawer:SetSize(170, 40)
    else
        drawer.empty:Hide()
        drawer:SetSize(PAD * 2 + cols * CELL, PAD * 2 + rows * CELL)
    end
end

local layoutPending = false
QueueLayout = function()
    if layoutPending then return end
    layoutPending = true
    C_Timer.After(0, function()
        layoutPending = false
        Layout()
    end)
end

-- Open toward the middle of the screen from wherever the drawer button sits
local function AnchorDrawer()
    drawer:ClearAllPoints()
    local x, y = toggle:GetCenter()
    if not x then
        drawer:SetPoint("CENTER")
        return
    end
    local s = toggle:GetEffectiveScale() / UIParent:GetEffectiveScale()
    x, y = x * s, y * s
    local right = x > UIParent:GetWidth() / 2
    local top = y > UIParent:GetHeight() / 2
    drawer:SetPoint((top and "TOP" or "BOTTOM") .. (right and "RIGHT" or "LEFT"), toggle,
        (top and "BOTTOM" or "TOP") .. (right and "LEFT" or "RIGHT"), 0, 0)
end

local function CreateDrawer()
    drawer = CreateFrame("Frame", "MinimapDrawerFrame", UIParent)
    drawer:SetFrameStrata("HIGH")
    drawer:SetClampedToScreen(true)
    drawer:EnableMouse(true)
    drawer:Hide()
    -- Background and border (option) live on their own frame one stratum lower, so the
    -- collected buttons (HIGH) are always drawn on top of it whatever their frame levels.
    local bg = CreateFrame("Frame", nil, drawer, "BackdropTemplate")
    bg:SetAllPoints()
    bg:SetFrameStrata("MEDIUM")
    bg:SetFrameLevel(1)
    bg:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    bg:SetBackdropColor(0.05, 0.05, 0.1, 0.92)
    bg:SetBackdropBorderColor(0.85, 0.7, 0.3, 1)
    bg:SetShown(db.background)
    drawer.bg = bg
    drawer.empty = drawer:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    drawer.empty:SetPoint("CENTER")
    drawer.empty:SetText("No buttons in the drawer")
    table.insert(UISpecialFrames, "MinimapDrawerFrame")   -- Escape closes it

    -- close when the mouse has been away for a moment (option)
    local away = 0
    drawer:SetScript("OnShow", function() away = 0 end)
    drawer:SetScript("OnUpdate", function(self, elapsed)
        if not db.closeOnLeave then return end
        -- frame:IsMouseOver(), not the global MouseIsOver(): that one errors on this client
        local ok, over = pcall(function() return self:IsMouseOver() or toggle:IsMouseOver() end)
        if not ok or over then
            away = 0
        else
            away = away + elapsed
            if away > 1 then self:Hide() end
        end
    end)
end

-- ---------------------------------------------------------------- capture / release

local function Capture(btn)
    if captured[btn] then return end
    if InCombatLockdown() and btn:IsProtected() then return end   -- try again after combat
    local s = {
        parent = btn:GetParent(),
        points = {},
        strata = btn:GetFrameStrata(),
        level = btn:GetFrameLevel(),
        scale = btn:GetScale(),
        alpha = btn:GetAlpha(),
        draggable = btn:GetScript("OnDragStart") ~= nil,
        SetPoint = rawget(btn, "SetPoint"),
        ClearAllPoints = rawget(btn, "ClearAllPoints"),
        SetParent = rawget(btn, "SetParent"),
        RegisterForDrag = rawget(btn, "RegisterForDrag"),
        showOnMouseover = btn.showOnMouseover,
        fixedStrata = btn.HasFixedFrameStrata and btn:HasFixedFrameStrata(),
        fixedLevel = btn.HasFixedFrameLevel and btn:HasFixedFrameLevel(),
    }
    for i = 1, btn:GetNumPoints() do s.points[i] = { btn:GetPoint(i) } end
    captured[btn] = s
    -- LibDBIcon "show on mouseover" (Leatrix Plus "Hide addon buttons" turns it on):
    -- off while in the drawer, or the button stays invisible there
    btn.showOnMouseover = false

    RawSetParent(btn, drawer)
    if btn.RegisterForDrag then btn:RegisterForDrag() end   -- no dragging inside the drawer
    btn.SetPoint, btn.ClearAllPoints, btn.SetParent, btn.RegisterForDrag = noop, noop, noop, noop

    if not hooked[btn] then
        hooked[btn] = true
        btn:HookScript("OnShow", function(self) if captured[self] then QueueLayout() end end)
        btn:HookScript("OnHide", function(self) if captured[self] then QueueLayout() end end)
        if btn:HasScript("OnClick") then
            btn:HookScript("OnClick", function(self)
                if captured[self] and db.closeOnClick and drawer:IsShown() then drawer:Hide() end
            end)
        end
        -- LibDBIcon "show on mouseover" fades buttons out: keep them visible in the drawer
        if btn.fadeOut then
            pcall(btn.fadeOut.HookScript, btn.fadeOut, "OnFinished", function()
                if captured[btn] then btn:SetAlpha(1) end
            end)
        end
    end
    QueueLayout()
end

local function Release(btn)
    local s = captured[btn]
    if not s then return end
    if InCombatLockdown() and btn:IsProtected() then return end
    captured[btn] = nil
    btn.SetPoint, btn.ClearAllPoints, btn.SetParent, btn.RegisterForDrag =
        s.SetPoint, s.ClearAllPoints, s.SetParent, s.RegisterForDrag
    RawSetParent(btn, s.parent)
    RawClearAllPoints(btn)
    for _, p in ipairs(s.points) do RawSetPoint(btn, unpack(p)) end
    btn:SetScale(s.scale)
    btn:SetFrameStrata(s.strata)
    btn:SetFrameLevel(s.level)
    if btn.SetFixedFrameStrata then btn:SetFixedFrameStrata(s.fixedStrata and true or false) end
    if btn.SetFixedFrameLevel then btn:SetFixedFrameLevel(s.fixedLevel and true or false) end
    btn.showOnMouseover = s.showOnMouseover
    btn:SetAlpha(s.showOnMouseover and 0 or s.alpha)
    if s.draggable and btn.RegisterForDrag then btn:RegisterForDrag("LeftButton") end
    QueueLayout()
end

-- Collect or release a known button according to its saved choice
local function Apply(name)
    local btn = ns.known[name]
    if not btn then return end
    if db.collect[name] then Capture(btn) else Release(btn) end
end

local function Consider(f)
    if not IsCandidate(f) then return end
    local name = f:GetName()
    if ns.known[name] ~= f then
        ns.known[name] = f
        if db.collect[name] == nil then db.collect[name] = db.autoCollect end
    end
    Apply(name)
end

local function LDBI()
    return LibStub and LibStub("LibDBIcon-1.0", true)
end

function ns.Scan()
    if not db or not drawer then return end
    for _, parent in ipairs({ Minimap, MinimapBackdrop }) do
        if parent then
            for _, child in ipairs({ parent:GetChildren() }) do Consider(child) end
        end
    end
    local lib = LDBI()
    if lib and lib.GetButtonList then
        for _, name in ipairs(lib:GetButtonList()) do Consider(lib:GetMinimapButton(name)) end
    end
    if ns.UpdateFade then ns.UpdateFade() end
    if ns.RefreshOptions then ns.RefreshOptions() end
end

-- Settings page: change one button's choice
function ns.SetCollect(name, on)
    db.collect[name] = on and true or false
    Apply(name)
    QueueLayout()
end

function ns.IsCollected(btn) return captured[btn] ~= nil end

-- ---------------------------------------------------------------- drawer button on the minimap

-- On the minimap's edge at db.angle; follows the edge of a square minimap too
-- (Leatrix Plus and others report the shape through GetMinimapShape)
local function PlaceToggle()
    local a = math.rad(db.angle)
    local r = Minimap:GetWidth() / 2 + 10
    local x, y = math.cos(a), math.sin(a)
    if GetMinimapShape and GetMinimapShape() == "SQUARE" then
        local d = math.sqrt(2) * r
        x = math.max(-r, math.min(r, x * d))
        y = math.max(-r, math.min(r, y * d))
    else
        x, y = x * r, y * r
    end
    -- in Minimap's coordinates, since the button isn't Minimap's child
    local s = Minimap:GetEffectiveScale() / toggle:GetEffectiveScale()
    toggle:ClearAllPoints()
    toggle:SetPoint("CENTER", Minimap, "CENTER", x * s, y * s)
end

function ns.ToggleDrawer()
    if drawer:IsShown() then
        drawer:Hide()
    else
        ns.Scan()
        Layout()
        AnchorDrawer()
        drawer:Show()
    end
end

-- ---------------------------------------------------------------- hide like the other buttons
-- With LibDBIcon "show on mouseover" (what Leatrix Plus "Hide addon buttons" turns on) the
-- other buttons stay invisible until the mouse is over the minimap. Ours follows (option "fade").

local fader

local function OthersHide()
    local lib = LDBI()
    if not (lib and lib.objects) then return false end
    for _, b in pairs(lib.objects) do
        local s = captured[b]
        if (s and s.showOnMouseover) or (not s and b.showOnMouseover) then return true end
    end
    return false
end

local function Hovered()
    local ok, over = pcall(function()
        return Minimap:IsMouseOver() or toggle:IsMouseOver() or drawer:IsShown()
    end)
    return not ok or over
end

local function FadeIn()
    if not fader then return end
    fader:Stop()
    toggle:SetAlpha(1)
end

local function FadeOutLater()
    if fader and db.fade and OthersHide() and not Hovered() then fader:Play() end
end

function ns.UpdateFade()
    if not fader then return end
    fader:Stop()
    toggle:SetAlpha((db.fade and OthersHide() and not Hovered()) and 0 or 1)
end

local function CreateToggle()
    -- Deliberately NOT a child of Minimap: minimap addons (Leatrix Plus "replace non-standard
    -- buttons") hide every named Minimap child button and make their own copy of it.
    -- MinimapCluster still hides it together with the minimap.
    toggle = CreateFrame("Button", "MinimapDrawerButton", MinimapCluster or UIParent)
    toggle:SetSize(31, 31)
    toggle:SetFrameStrata("MEDIUM")
    toggle:SetFrameLevel(8)
    toggle:SetScale(Minimap:GetEffectiveScale() / toggle:GetParent():GetEffectiveScale())
    Minimap:HookScript("OnShow", function() toggle:Show() end)
    Minimap:HookScript("OnHide", function() toggle:Hide() if drawer then drawer:Hide() end end)
    if not Minimap:IsShown() then toggle:Hide() end
    toggle:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    toggle:RegisterForDrag("LeftButton")
    toggle:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    -- same look as LibDBIcon buttons (client with the addon compartment): 50px tracking
    -- border, 24px dark disc, 18px icon (ring-less art: img\button), all centred
    local bg = toggle:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetSize(24, 24)
    bg:SetPoint("CENTER")
    local icon = toggle:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(BUTTON_ART)
    icon:SetSize(18, 18)
    icon:SetPoint("CENTER")
    icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
    toggle.icon = icon
    local border = toggle:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(50, 50)
    border:SetPoint("TOPLEFT")

    toggle:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then ns.OpenSettings() else ns.ToggleDrawer() end
    end)
    toggle:SetScript("OnMouseDown", function() icon:SetTexCoord(0, 1, 0, 1) end)
    toggle:SetScript("OnMouseUp", function() icon:SetTexCoord(0.05, 0.95, 0.05, 0.95) end)
    toggle:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("Minimap Drawer")
        local n = 0
        for _ in pairs(captured) do n = n + 1 end
        GameTooltip:AddLine(n .. " button" .. (n == 1 and "" or "s") .. " in the drawer", 1, 1, 1)
        GameTooltip:AddLine("|cffffd200Left-click|r open / close", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("|cffffd200Right-click|r settings", 0.8, 0.8, 0.8)
        if not db.lock then GameTooltip:AddLine("|cffffd200Drag|r move", 0.8, 0.8, 0.8) end
        GameTooltip:Show()
        FadeIn()
    end)
    toggle:SetScript("OnLeave", function()
        GameTooltip:Hide()
        FadeOutLater()
    end)

    -- same timing as LibDBIcon: fade out 1s after the mouse leaves, over 0.2s
    fader = toggle:CreateAnimationGroup()
    local anim = fader:CreateAnimation("Alpha")
    anim:SetFromAlpha(1)
    anim:SetToAlpha(0)
    anim:SetDuration(0.2)
    anim:SetStartDelay(1)
    fader:SetToFinalAlpha(true)
    Minimap:HookScript("OnEnter", FadeIn)
    Minimap:HookScript("OnLeave", FadeOutLater)
    drawer:HookScript("OnShow", FadeIn)
    drawer:HookScript("OnHide", FadeOutLater)

    toggle:SetScript("OnDragStart", function(self)
        if db.lock then return end
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            local dx, dy = cx / scale - mx, cy / scale - my
            db.angle = math.deg(math.atan2(dy, dx))
            PlaceToggle()
            if drawer:IsShown() then AnchorDrawer() end
        end)
    end)
    toggle:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    PlaceToggle()
    -- minimap addons reshape/resize the minimap after login
    Minimap:HookScript("OnSizeChanged", PlaceToggle)
    C_Timer.After(2, PlaceToggle)
end

-- ---------------------------------------------------------------- settings shared with Options.lua

ns.OPTIONS = {
    { key = "autoCollect",  label = "Collect new buttons automatically",
      tip = "Buttons from addons you install later go into the drawer.\nOff: they stay on the minimap until you tick them below." },
    { key = "closeOnClick", label = "Close the drawer after clicking a button" },
    { key = "closeOnLeave", label = "Close the drawer when the mouse leaves it",
      tip = "Closes about a second after the mouse leaves the drawer. Escape always closes it." },
    { key = "background",   label = "Show a background and border behind the buttons" },
    { key = "fade",         label = "Hide the drawer button like the other addon buttons",
      tip = "When your other minimap buttons only show while the mouse is over the minimap\n(Leatrix Plus \"Hide addon buttons\"), the drawer button does the same." },
    { key = "lock",         label = "Lock the drawer button",
      tip = "Off: drag the drawer button around the minimap." },
}

function ns.Get(key) return db[key] end

function ns.Set(key, value)
    db[key] = value
    if key == "columns" then QueueLayout() end
    if key == "background" and drawer then drawer.bg:SetShown(value) end
    if key == "fade" then ns.UpdateFade() end
end

function ns.SetAll(on)
    for name in pairs(ns.known) do ns.SetCollect(name, on) end
    if ns.RefreshOptions then ns.RefreshOptions() end
end

function ns.SavedNames()
    return db.collect
end

function ns.OpenSettings()
    if ns.category then Settings.OpenToCategory(ns.category:GetID()) end
end

function MinimapDrawer_OnAddonCompartmentClick()
    ns.ToggleDrawer()
end

SLASH_MINIMAPDRAWER1 = "/drawer"
SlashCmdList.MINIMAPDRAWER = function(msg)
    local cmd = (msg or ""):match("^%s*(%S*)"):lower()
    if cmd == "" then
        ns.OpenSettings()
    elseif cmd == "open" or cmd == "toggle" then
        ns.ToggleDrawer()
    elseif cmd == "scan" then
        ns.Scan()
        local n = 0
        for _ in pairs(ns.known) do n = n + 1 end
        Print(n .. " minimap button" .. (n == 1 and "" or "s") .. " found")
    elseif cmd == "reset" then
        for btn in pairs(captured) do Release(btn) end
        wipe(db.collect)
        wipe(db.order)
        for name in pairs(ns.known) do db.collect[name] = db.autoCollect end
        for name in pairs(ns.known) do Apply(name) end
        Print("button choices and order reset")
        if ns.RefreshOptions then ns.RefreshOptions() end
    else
        Print("/drawer (settings) | open | scan | reset")
    end
end

-- ---------------------------------------------------------------- events

local scanPending = false
local function QueueScan(delay)
    if scanPending then return end
    scanPending = true
    C_Timer.After(delay or 0.5, function()
        scanPending = false
        ns.Scan()
    end)
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        MinimapDrawerDB = MinimapDrawerDB or {}
        db = MinimapDrawerDB
        db.collect = db.collect or {}
        db.columns = db.columns or 5
        db.angle = db.angle or 200
        db.order = db.order or {}
        -- forget copies of our own button (e.g. made by Leatrix Plus before 1.1)
        for name in pairs(db.collect) do
            if name:find("MinimapDrawer") then db.collect[name] = nil end
        end
        for i = #db.order, 1, -1 do
            if db.order[i]:find("MinimapDrawer") then table.remove(db.order, i) end
        end
        if db.autoCollect == nil then db.autoCollect = true end
        if db.closeOnClick == nil then db.closeOnClick = true end
        if db.closeOnLeave == nil then db.closeOnLeave = false end
        if db.lock == nil then db.lock = false end
        if db.background == nil then db.background = false end
        if db.fade == nil then db.fade = true end
        ns.CreateOptions()
    elseif event == "PLAYER_LOGIN" then
        CreateDrawer()
        CreateToggle()
        local lib = LDBI()
        if lib and lib.RegisterCallback then
            pcall(lib.RegisterCallback, ns, "LibDBIcon_IconCreated", function() QueueScan(0.1) end)
        end
        -- Leatrix Plus / others switch "show on mouseover" on and off through LibDBIcon: remember it
        -- for buttons in the drawer (they stay visible there) and let our button follow it
        if lib and lib.ShowOnEnter then
            hooksecurefunc(lib, "ShowOnEnter", function(_, name, value)
                local b = lib:GetMinimapButton(name)
                local s = b and captured[b]
                if s then
                    s.showOnMouseover = value
                    b.showOnMouseover = false
                    if b.fadeOut then pcall(b.fadeOut.Stop, b.fadeOut) end
                    b:SetAlpha(1)
                end
                ns.UpdateFade()
            end)
        end
        -- addons create their buttons at different times after login
        ns.Scan()
        for _, t in ipairs({ 1, 3, 8, 20 }) do C_Timer.After(t, ns.Scan) end
    elseif event == "ADDON_LOADED" then
        if toggle then QueueScan() end   -- load-on-demand addons
    elseif event == "PLAYER_REGEN_ENABLED" then
        QueueScan()                       -- protected buttons skipped during combat
    end
end)
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
