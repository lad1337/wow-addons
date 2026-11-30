-- Combat Frames UI: options panel, unlock mode (drag boxes to set the combat
-- spots) and a test toggle. /combatframes, /combatframes unlock, /combatframes test

local ADDON_NAME, ns = ...

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffff8040Combat Frames:|r " .. msg)
end

---------------------------------------------------------------------------
-- Unlock mode
---------------------------------------------------------------------------

local unlocked = false
local ghosts = {}
local bar -- floating "drag the boxes / Test / Lock" bar
local refreshPanel = function() end

-- Frame rectangle in UIParent units (left, bottom, width, height)
local function Rect(frame)
    local l, b, w, h = frame:GetRect()
    if not l then return end
    local s = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    return l * s, b * s, w * s, h * s
end

local function MakeBox(r, g, b, a, label, level)
    local box = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    box:SetFrameStrata("DIALOG")
    box:SetFrameLevel(level)
    box:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 2 })
    box:SetBackdropColor(r, g, b, a)
    box:SetBackdropBorderColor(r, g, b, 0.9)
    box.text = box:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    box.text:SetPoint("CENTER")
    box.text:SetText(label)
    box:Hide()
    return box
end

local function GhostFor(i)
    local g = ghosts[i]
    if g then return g end
    local info = ns.FRAMES[i]
    g = {}
    g.normal = MakeBox(0.5, 0.5, 0.5, 0.15, "|cffaaaaaa" .. info.label .. "\n(normal)|r", 10)
    g.combat = MakeBox(1, 0.35, 0.1, 0.35, info.label .. "\n|cffffffffin combat - drag me|r", 20)
    local box = g.combat
    box:SetMovable(true)
    box:SetClampedToScreen(true)
    box:EnableMouse(true)
    box:RegisterForDrag("LeftButton")
    box:SetScript("OnDragStart", box.StartMoving)
    box:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local f = CombatFramesDB.frames[info.key]
        f.dx = math.floor(self:GetLeft() - g.left + 0.5)
        f.dy = math.floor(self:GetBottom() - g.bottom + 0.5)
        ns.Prepare()
    end)
    ghosts[i] = g
    return g
end

local function PlaceGhosts()
    for i, info in ipairs(ns.FRAMES) do
        local frame = info.frame()
        local f = CombatFramesDB.frames[info.key]
        local show = unlocked and frame and f.on
        local l, b, w, h
        if show then l, b, w, h = Rect(frame) end
        local g = (show or ghosts[i]) and GhostFor(i)
        if show and not l then
            -- no rectangle (e.g. no target yet): put it in the middle of the screen
            w, h = 190, 70
            l = UIParent:GetWidth() / 2 - w / 2 + (i - 2) * 220
            b = UIParent:GetHeight() / 2 - h / 2
        end
        if g then
            if show then
                g.left, g.bottom = l, b
                g.normal:SetSize(w, h)
                g.normal:ClearAllPoints()
                g.normal:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", l, b)
                g.combat:SetSize(w, h)
                g.combat:ClearAllPoints()
                g.combat:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", l + f.dx, b + f.dy)
            end
            g.normal:SetShown(show)
            g.combat:SetShown(show)
        end
    end
end

local function MakeBar()
    bar = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    bar:SetFrameStrata("DIALOG")
    bar:SetSize(500, 64)
    bar:SetPoint("TOP", 0, -120)
    bar:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    bar:SetBackdropColor(0, 0, 0, 0.8)
    bar:SetBackdropBorderColor(1, 0.5, 0.25, 1)
    local text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("TOP", 0, -8)
    text:SetText("|cffff8040Combat Frames|r - drag the orange boxes to where the frames go in combat")
    local test = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
    test:SetSize(120, 22)
    test:SetPoint("BOTTOMRIGHT", bar, "BOTTOM", -6, 8)
    test:SetText("Test")
    test:SetScript("OnClick", function() ns.ToggleTest() end)
    local lock = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
    lock:SetSize(120, 22)
    lock:SetPoint("BOTTOMLEFT", bar, "BOTTOM", 6, 8)
    lock:SetText("Lock")
    lock:SetScript("OnClick", function() ns.SetUnlocked(false) end)
end

function ns.SetUnlocked(on)
    if on and InCombatLockdown() then
        Print("can't unlock during combat.")
        return
    end
    if on then ns.Restore(false) end -- measure from the normal spots
    unlocked = on
    if on and not bar then MakeBar() end
    if bar then bar:SetShown(on) end
    PlaceGhosts()
    refreshPanel()
end

function ns.ToggleTest()
    if InCombatLockdown() then
        Print("can't test during combat.")
        return
    end
    local wasUnlocked = unlocked
    if wasUnlocked then
        -- hide the boxes while the frames slide, so the layout can be seen
        for _, g in pairs(ghosts) do g.normal:Hide() g.combat:Hide() end
    end
    local on = ns.TestToggle()
    if wasUnlocked and not on then PlaceGhosts() end
    refreshPanel()
end

function ns.OnCombatStart()
    if unlocked then ns.SetUnlocked(false) end
end

---------------------------------------------------------------------------
-- Options panel
---------------------------------------------------------------------------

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
    logo:SetTexture("Interface\\AddOns\\CombatFrames\\img\\logo")
    logo:SetSize(64, 64)
    logo:SetPoint("TOPRIGHT", -16, -12)
    local refreshers = {}
    local count = 0
    local x = 16
    local db = function() return CombatFramesDB end

    local function Label(dx, y, text, template)
        local fs = panel:CreateFontString(nil, "ARTWORK", template or "GameFontHighlight")
        fs:SetPoint("TOPLEFT", dx, y)
        fs:SetJustifyH("LEFT")
        fs:SetText(text)
        return fs
    end

    local function Checkbox(dx, y, text, tooltip, get, set)
        count = count + 1
        local cb = CreateFrame("CheckButton", "CombatFrames_CB" .. count, panel, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", dx, y)
        _G[cb:GetName() .. "Text"]:SetText(text)
        cb:SetScript("OnClick", function(self)
            set(self:GetChecked() and true or false)
            ns.Apply()
            PlaceGhosts()
        end)
        AddTooltip(cb, tooltip)
        refreshers[#refreshers + 1] = function() cb:SetChecked(get()) end
        return cb
    end

    local function Button(dx, y, width, text, tooltip, onClick)
        local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
        b:SetSize(width, 26)
        b:SetPoint("TOPLEFT", dx, y)
        b:SetText(text)
        b:SetScript("OnClick", onClick)
        AddTooltip(b, tooltip)
        return b
    end

    Label(x, -16, "Combat Frames", "GameFontNormalLarge")
    Label(x, -40, "Slides your unit frames to a combat layout when a fight starts, and back when it ends.",
        "GameFontHighlightSmall")

    local y = -70
    Checkbox(x, y, "Enabled", nil,
        function() return db().enabled end, function(v) db().enabled = v end)
    y = y - 26
    Checkbox(x, y, "Animate (slide)", "Off: the frames jump to their combat spots instead of sliding.",
        function() return db().animate end, function(v) db().animate = v end)

    y = y - 34
    Label(x, y, "Speed")
    local speed = CreateFrame("Frame", "CombatFrames_Speed", panel, "UIDropDownMenuTemplate")
    speed:SetPoint("TOPLEFT", x + 50, y + 8)
    UIDropDownMenu_SetWidth(speed, 120)
    local function SpeedLabel()
        for _, s in ipairs(ns.SPEEDS) do
            if math.abs(s[1] - db().duration) < 0.01 then return s[2] end
        end
        return string.format("%.2fs", db().duration)
    end
    UIDropDownMenu_Initialize(speed, function()
        for _, s in ipairs(ns.SPEEDS) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = s[2]
            info.checked = math.abs(s[1] - db().duration) < 0.01
            info.func = function()
                db().duration = s[1]
                UIDropDownMenu_SetText(speed, s[2])
            end
            UIDropDownMenu_AddButton(info)
        end
    end)
    refreshers[#refreshers + 1] = function() UIDropDownMenu_SetText(speed, SpeedLabel()) end

    y = y - 44
    Label(x, y, "Frames to move", "GameFontNormal")
    y = y - 22
    for _, info in ipairs(ns.FRAMES) do
        if info.frame() then
            local key = info.key
            Checkbox(x, y, info.label, nil,
                function() return db().frames[key].on end, function(v) db().frames[key].on = v end)
            y = y - 26
        end
    end

    y = y - 20
    local unlock = Button(x, y, 160, "Unlock",
        "Shows a box for each frame: drag it to where that frame should go in combat. Close this window to see them.",
        function() ns.SetUnlocked(not unlocked) end)
    local test = Button(x + 170, y, 160, "Test",
        "Slides the frames to the combat layout (or back) right now, out of combat.",
        function() ns.ToggleTest() end)
    Button(x + 340, y, 160, "Reset positions", "Back to the default combat spots.", function()
        if InCombatLockdown() then return end
        for _, info in ipairs(ns.FRAMES) do
            local f = db().frames[info.key]
            f.dx, f.dy = info.dx, info.dy
        end
        ns.Apply()
        PlaceGhosts()
    end)
    y = y - 34
    Label(x, y, "Tip: /combatframes unlock and /combatframes test work from chat too.", "GameFontHighlightSmall")

    refreshPanel = function()
        unlock:SetText(unlocked and "Lock" or "Unlock")
        test:SetText(ns.testing and "Stop test" or "Test")
    end
    refreshers[#refreshers + 1] = refreshPanel

    panel:SetScript("OnShow", function()
        for _, refresh in ipairs(refreshers) do refresh() end
    end)
    return panel
end

function ns.CreateOptions()
    local category = Settings.RegisterCanvasLayoutCategory(CreatePanel(),
        "|TInterface\\AddOns\\CombatFrames\\img\\icon:16:16|t  Combat Frames")
    Settings.RegisterAddOnCategory(category)

    SLASH_COMBATFRAMES1 = "/combatframes"
    SLASH_COMBATFRAMES2 = "/cframes"
    SlashCmdList.COMBATFRAMES = function(msg)
        msg = (msg or ""):lower():match("^%s*(%S*)")
        if msg == "unlock" or msg == "lock" then
            ns.SetUnlocked(msg == "unlock" or not unlocked)
        elseif msg == "test" then
            ns.ToggleTest()
        elseif msg == "debug" then
            ns.Debug()
        else
            Settings.OpenToCategory(category:GetID())
        end
    end
end

function CombatFrames_OnAddonCompartmentClick()
    SlashCmdList.COMBATFRAMES("")
end
