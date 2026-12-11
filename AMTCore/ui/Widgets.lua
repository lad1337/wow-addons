-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Small flat widget toolkit.
local _, MR = ...

local UI = {}
MR.UI = UI

-- Series colors come from a colorblind-checked dark palette.
UI.C = {
    bg       = { 0.071, 0.071, 0.078, 0.97 },
    panel    = { 0.102, 0.102, 0.098, 1 },
    panel2   = { 0.125, 0.125, 0.122, 1 },
    header   = { 0.086, 0.086, 0.094, 1 },
    border   = { 0.20, 0.20, 0.22, 1 },
    hover    = { 1, 1, 1, 0.05 },
    selected = { 0.224, 0.529, 0.898, 0.18 },
    accent   = { 0.224, 0.529, 0.898, 1 },  -- #3987e5
    orange   = { 0.851, 0.349, 0.149, 1 },  -- #d95926
    sold     = { 0.224, 0.529, 0.898, 0.85 }, -- graph bars
    text     = { 0.941, 0.937, 0.925, 1 },  -- #f0efec
    text2    = { 0.765, 0.761, 0.718, 1 },  -- #c3c2b7
    muted    = { 0.54, 0.54, 0.52, 1 },
    grid     = { 1, 1, 1, 0.06 },
    good     = { 0.31, 0.76, 0.35, 1 },
    bad      = { 0.90, 0.33, 0.29, 1 },
    title    = { 0.941, 0.937, 0.925, 1 }, -- window titles
    thumb    = { 1, 1, 1, 0.22 },          -- list scroll bar
    track    = { 1, 1, 1, 0.04 },
}
local C = UI.C

-- Window styles, applied at login (change needs /reload). Look only. Fields:
--   art "game" (game buttons/checkboxes/close), frame, font (when Font is
--   "Game default"), outline, primaryText, classAccent.
local MODERN = {}
for k, v in pairs(C) do MODERN[k] = { unpack(v) } end
local function palette(over)
    local p = {}
    for k, v in pairs(MODERN) do p[k] = { unpack(v) } end
    for k, v in pairs(over) do p[k] = v end
    return p
end
local GOLD4 = { 1, 0.82, 0, 1 }
local WHITE8 = "Interface\\Buttons\\WHITE8X8"

UI.STYLES = {
    modern = MODERN,
    classic = {
        bg       = { 0.075, 0.058, 0.043, 0.97 },
        panel    = { 0.118, 0.094, 0.067, 1 },
        panel2   = { 0.165, 0.129, 0.090, 1 },
        header   = { 0.098, 0.075, 0.051, 1 },
        border   = { 0.50, 0.39, 0.20, 1 },
        hover    = { 1, 0.82, 0, 0.07 },
        selected = { 1, 0.82, 0, 0.17 },
        accent   = { 1, 0.82, 0, 1 },
        orange   = { 0.851, 0.349, 0.149, 1 },
        sold     = { 0.224, 0.529, 0.898, 0.85 },
        text     = { 0.96, 0.94, 0.88, 1 },
        text2    = { 1, 0.82, 0, 1 },
        muted    = { 0.64, 0.58, 0.47, 1 },
        grid     = { 1, 0.9, 0.6, 0.07 },
        good     = { 0.31, 0.76, 0.35, 1 },
        bad      = { 0.90, 0.33, 0.29, 1 },
        title    = { 1, 0.82, 0, 1 },
        thumb    = { 0.80, 0.63, 0.25, 0.55 },
        track    = { 1, 0.85, 0.5, 0.06 },
    },
    -- Pixel Flat: charcoal, hard black edges, outlined narrow text.
    pixel = palette({
        bg = { 0.102, 0.102, 0.102, 0.97 }, panel = { 0.102, 0.102, 0.102, 1 }, panel2 = { 0.13, 0.13, 0.13, 1 },
        header = { 0.08, 0.08, 0.08, 1 }, border = { 0, 0, 0, 1 },
        accent = { 0.090, 0.518, 0.820, 1 }, selected = { 0.090, 0.518, 0.820, 0.22 }, sold = { 0.090, 0.518, 0.820, 0.85 },
        text = { 1, 1, 1, 1 }, text2 = { 0.85, 0.85, 0.85, 1 }, muted = { 0.55, 0.55, 0.55, 1 }, title = { 1, 1, 1, 1 },
    }),
    -- Translucent: see-through black, class-colour highlight.
    translucent = palette({
        bg = { 0, 0, 0, 0.62 }, panel = { 0, 0, 0, 0.35 }, panel2 = { 0.25, 0.25, 0.25, 0.35 },
        header = { 0, 0, 0, 0.45 }, border = { 0, 0, 0, 1 },
        accent = { 0.78, 0.61, 0.43, 1 }, selected = { 0.78, 0.61, 0.43, 0.22 }, hover = { 1, 1, 1, 0.06 },
        text = { 0.95, 0.95, 0.95, 1 }, text2 = { 0.82, 0.82, 0.82, 1 }, muted = { 0.62, 0.62, 0.62, 1 }, title = { 1, 1, 1, 1 },
    }),
    minimal = palette({
        bg = { 0, 0, 0, 0.5 }, panel = { 0, 0, 0, 0.3 }, panel2 = { 1, 1, 1, 0.07 },
        header = { 0, 0, 0, 0.7 }, border = { 0, 0, 0, 0 },
        selected = { 0.224, 0.529, 0.898, 0.45 }, hover = { 1, 1, 1, 0.07 },
        text = { 1, 1, 1, 1 }, text2 = { 0.80, 0.80, 0.80, 1 }, muted = { 0.62, 0.62, 0.62, 1 }, title = { 1, 1, 1, 1 },
    }),
    glass = palette({
        bg = { 0.051, 0.067, 0.090, 0.62 }, panel = { 1, 1, 1, 0.03 }, panel2 = { 1, 1, 1, 0.07 },
        header = { 1, 1, 1, 0.05 }, border = { 1, 1, 1, 0.14 },
        accent = { 0.31, 0.765, 0.969, 1 }, selected = { 0.31, 0.765, 0.969, 0.22 }, sold = { 0.31, 0.765, 0.969, 0.8 },
        hover = { 1, 1, 1, 0.06 },
        text = { 0.93, 0.95, 0.97, 1 }, text2 = { 0.75, 0.80, 0.86, 1 }, muted = { 0.58, 0.63, 0.69, 1 }, title = { 1, 1, 1, 1 },
    }),
    -- Tooltip navy, silver edge, gold headings.
    tooltip = palette({
        bg = { 0.09, 0.09, 0.19, 0.93 }, panel = { 0.10, 0.10, 0.12, 0.55 }, panel2 = { 0.15, 0.15, 0.24, 0.9 },
        header = { 0.06, 0.06, 0.14, 0.9 }, border = { 0.40, 0.40, 0.45, 1 },
        accent = GOLD4, selected = { 1, 0.82, 0, 0.17 }, hover = { 1, 1, 1, 0.06 },
        text = { 1, 1, 1, 1 }, text2 = GOLD4, muted = { 0.62, 0.62, 0.70, 1 }, title = GOLD4,
        thumb = { 0.8, 0.8, 0.85, 0.4 },
    }),
    neon = palette({
        bg = { 0.04, 0.04, 0.04, 0.94 }, panel = { 0.06, 0.06, 0.07, 1 }, panel2 = { 0.09, 0.09, 0.10, 1 },
        header = { 0.03, 0.03, 0.03, 1 }, border = { 0, 0.898, 1, 0.45 },
        accent = { 0, 0.898, 1, 1 }, selected = { 0, 0.898, 1, 0.15 }, hover = { 0, 0.898, 1, 0.07 },
        sold = { 0, 0.898, 1, 0.75 },
        text = { 0.90, 0.98, 1, 1 }, text2 = { 0.55, 0.78, 0.82, 1 }, muted = { 0.45, 0.56, 0.59, 1 },
        title = { 0, 0.898, 1, 1 }, thumb = { 0, 0.898, 1, 0.45 },
    }),
    warm = palette({
        bg = { 0.169, 0.149, 0.125, 0.97 }, panel = { 0.133, 0.118, 0.098, 1 }, panel2 = { 0.227, 0.192, 0.157, 1 },
        header = { 0.110, 0.094, 0.078, 1 }, border = { 0.353, 0.298, 0.220, 1 },
        accent = { 0.753, 0.541, 0.243, 1 }, selected = { 0.753, 0.541, 0.243, 0.22 }, hover = { 1, 0.9, 0.7, 0.05 },
        sold = { 0.753, 0.541, 0.243, 0.8 },
        text = { 0.91, 0.843, 0.69, 1 }, text2 = { 0.80, 0.72, 0.56, 1 }, muted = { 0.60, 0.53, 0.42, 1 },
        title = { 0.94, 0.85, 0.63, 1 }, grid = { 1, 0.9, 0.7, 0.06 }, thumb = { 0.75, 0.6, 0.4, 0.5 },
    }),
    -- Blizzard: today's game windows.
    blizzard = palette({
        bg = { 0.05, 0.05, 0.05, 0.97 }, panel = { 0.035, 0.035, 0.035, 0.92 }, panel2 = { 0.12, 0.12, 0.13, 1 },
        header = { 0.14, 0.14, 0.15, 1 }, border = { 0.35, 0.35, 0.37, 1 },
        accent = GOLD4, selected = { 1, 0.82, 0, 0.17 }, hover = { 1, 1, 1, 0.05 },
        text = { 1, 1, 1, 1 }, text2 = GOLD4, muted = { 0.60, 0.60, 0.60, 1 }, title = GOLD4,
        thumb = { 0.7, 0.7, 0.72, 0.45 },
    }),
    charcoal = palette({
        bg = { 0.118, 0.118, 0.118, 0.98 }, panel = { 0.078, 0.078, 0.078, 1 }, panel2 = { 0.165, 0.165, 0.165, 1 },
        header = { 0.078, 0.078, 0.078, 1 }, border = { 0.16, 0.16, 0.16, 1 },
        accent = { 1, 0.702, 0, 1 }, selected = { 1, 0.702, 0, 0.18 }, hover = { 1, 1, 1, 0.05 },
        sold = { 1, 0.702, 0, 0.75 },
        text = { 0.91, 0.91, 0.91, 1 }, text2 = { 0.62, 0.62, 0.62, 1 }, muted = { 0.50, 0.50, 0.50, 1 }, title = { 1, 1, 1, 1 },
    }),
    parchment = palette({
        bg = { 0.30, 0.22, 0.13, 1 }, panel = { 0.18, 0.12, 0.07, 0.93 }, panel2 = { 0.26, 0.18, 0.10, 1 },
        header = { 0.29, 0.18, 0.08, 1 }, border = { 0.79, 0.64, 0.31, 1 },
        accent = GOLD4, selected = { 1, 0.82, 0, 0.18 }, hover = { 1, 0.9, 0.6, 0.07 },
        text = { 0.96, 0.92, 0.82, 1 }, text2 = { 0.95, 0.80, 0.45, 1 }, muted = { 0.70, 0.62, 0.48, 1 },
        title = GOLD4, grid = { 1, 0.9, 0.6, 0.07 }, thumb = { 0.80, 0.63, 0.25, 0.55 }, track = { 1, 0.85, 0.5, 0.06 },
    }),
    stone = palette({
        bg = { 0.227, 0.212, 0.196, 0.98 }, panel = { 0.10, 0.09, 0.08, 0.86 }, panel2 = { 0.17, 0.15, 0.13, 1 },
        header = { 0.24, 0.19, 0.12, 1 }, border = { 0.54, 0.48, 0.37, 1 },
        accent = GOLD4, selected = { 1, 0.82, 0, 0.17 }, hover = { 1, 0.9, 0.6, 0.06 },
        text = { 0.90, 0.84, 0.69, 1 }, text2 = GOLD4, muted = { 0.62, 0.57, 0.47, 1 }, title = GOLD4,
        grid = { 1, 0.9, 0.6, 0.07 }, thumb = { 0.75, 0.65, 0.45, 0.5 },
    }),
}

UI.STYLE_INFO = {
    modern = { name = "Modern", tip = "The flat dark look (default)." },
    classic = { name = "Classic", art = "game", tip = "Gold dialog border, red game buttons, gold headings.",
        frame = { edge = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border", size = 24, inset = 7 } },
    blizzard = { name = "Blizzard", art = "game", tip = "Like the game's own windows: grey metal edge, dark inset, red buttons.",
        frame = { edge = "Interface\\DialogFrame\\UI-DialogBox-Border", size = 24, inset = 7 } },
    stone = { name = "Stone", art = "game", tip = "Rock background, grey dialog edge, gold headings, red buttons.",
        frame = { edge = "Interface\\DialogFrame\\UI-DialogBox-Border", size = 24, inset = 7,
            bg = "Interface\\FrameGeneral\\UI-Background-Rock", tile = true, tint = { 0.75, 0.72, 0.68, 1 } } },
    parchment = { name = "Parchment", art = "game", tip = "Old paper with a gold frame, dark leather panels.",
        frame = { edge = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border", size = 24, inset = 7,
            bg = "Interface\\AchievementFrame\\UI-Achievement-Parchment-Horizontal", tint = { 0.48, 0.40, 0.29, 1 } } },
    tooltip = { name = "Tooltip", art = "game", tip = "The game tooltip look: navy, rounded silver edge, gold headings.",
        frame = { edge = "Interface\\Tooltips\\UI-Tooltip-Border", size = 16, inset = 4, color = { 0.8, 0.8, 0.85, 1 } } },
    pixel = { name = "Pixel Flat", font = "Fonts\\ARIALN.TTF", outline = "OUTLINE",
        tip = "Charcoal with hard 1px black edges and outlined text (like ElvUI).",
        frame = { edge = WHITE8, size = 1, inset = 1, color = { 0, 0, 0, 1 }, glow = 3, glowColor = { 0, 0, 0, 0.45 } } },
    translucent = { name = "Translucent", classAccent = true,
        tip = "See-through black panels, highlights in your class colour.",
        frame = { edge = WHITE8, size = 1, inset = 1, color = { 0, 0, 0, 1 }, glow = 3, glowColor = { 0, 0, 0, 0.4 } } },
    minimal = { name = "Minimal Bars", font = "Fonts\\ARIALN.TTF", outline = "OUTLINE",
        tip = "No borders: a thin dark title strip and bar-like rows (like Details!)." },
    glass = { name = "Glass", tip = "Frosted, see-through panels with white hairline edges and a cyan accent.",
        frame = { edge = WHITE8, size = 1, inset = 1, color = { 1, 1, 1, 0.16 }, glow = 4, glowColor = { 0, 0, 0, 0.35 } } },
    neon = { name = "Neon", font = "Fonts\\ARIALN.TTF", primaryText = { 0, 0.06, 0.08, 1 },
        tip = "Near-black with a glowing cyan edge.",
        frame = { edge = WHITE8, size = 1, inset = 1, color = { 0, 0.898, 1, 1 }, glow = 3, glowColor = { 0, 0.898, 1, 0.3 } } },
    warm = { name = "Warm Dark", tip = "Brown-black panels, parchment-coloured text, amber accent.",
        frame = { edge = WHITE8, size = 1, inset = 1, color = { 0.353, 0.298, 0.220, 1 } } },
    charcoal = { name = "Charcoal", primaryText = { 0.07, 0.07, 0.07, 1 },
        tip = "App-like charcoal layers with amber main buttons." },
}
UI.STYLE_ORDER = { "modern", "classic", "blizzard", "stone", "parchment", "tooltip",
    "pixel", "translucent", "minimal", "glass", "neon", "warm", "charcoal" }
UI.classic = false
UI.style = UI.STYLE_INFO.modern
UI.styleKey = "modern"

-- Colors change in place, so windows built afterwards pick them up.
function UI.ApplyStyle()
    local key = MR.db and MR.db.settings and MR.db.settings.uiStyle or "modern"
    if not (UI.STYLES[key] and UI.STYLE_INFO[key]) then key = "modern" end
    local style, info = UI.STYLES[key], UI.STYLE_INFO[key]
    for k, v in pairs(style) do
        C[k] = C[k] or {}
        for i = 1, 4 do C[k][i] = v[i] end
    end
    if info.classAccent and RAID_CLASS_COLORS and UnitClass then
        local _, cls = UnitClass("player")
        local cc = cls and RAID_CLASS_COLORS[cls]
        if cc and type(cc.r) == "number" then
            C.accent[1], C.accent[2], C.accent[3] = cc.r, cc.g, cc.b
            C.selected[1], C.selected[2], C.selected[3] = cc.r, cc.g, cc.b
            C.sold[1], C.sold[2], C.sold[3] = cc.r, cc.g, cc.b
        end
    end
    UI.daylightLive = nil
    if key == "daylight" and UI.Daylight then
        local ok, live = pcall(UI.Daylight.Apply, C, info)
        UI.daylightLive = ok and live or nil
    end
    UI.styleKey, UI.style = key, info
    UI.classic = info.art == "game"
    UI.styleApplied = true
    if UI.ResetFontCache then UI.ResetFontCache() end
end

-- The style's own, else dark text on a light accent (Priest white, Glass
-- cyan) and white on a dark one.
function UI.PrimaryText()
    if UI.style and UI.style.primaryText then return UI.style.primaryText end
    local a = C.accent
    local lum = 0.2126 * a[1] + 0.7152 * a[2] + 0.0722 * a[3]
    if lum > 0.55 then return { 0.07, 0.07, 0.07, 1 } end
    return { 1, 1, 1, 1 }
end

-- Game-art styles: the game's red close button replaces the flat "x".
function UI.ClassicClose(f, flat, onClick)
    if not UI.classic then return nil end
    local x = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    x:SetSize(30, 30)
    x:SetPoint("TOPRIGHT", -2, -2)
    x:SetScript("OnClick", onClick or function() f:Hide() end)
    if f.__decor then x:SetFrameLevel(f.__decor:GetFrameLevel() + 1) end
    if flat then flat:Hide() end
    return x
end

function UI.Hex(key)
    local c = C[key] or C.text
    return string.format("|cff%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

-- A style can draw a widget its own way (UI.Looks[look], e.g. StyleDaylight.lua).
-- An error there leaves the widget in the plain look.
local function dress(kind, ...)
    local look = UI.style and UI.style.look
    local fn = look and UI.Looks and UI.Looks[look] and UI.Looks[look][kind]
    if not fn then return end
    local ok, err = pcall(fn, ...)
    if not ok then MR:Debug("style " .. look .. " " .. kind .. ": " .. tostring(err)) end
end
UI.Dress = dress

-- Core's ADDON_LOADED runs first, so settings exist; no window is built yet.
MR:On("ADDON_LOADED", function(name)
    if name == "AMTCore" and MR.db then UI.ApplyStyle() end
end)

-- Border or line, outer glow / shadow and background picture. Returns the
-- border frame so corner buttons can sit above it, or nil.
local function edgeFrame(f, file, size, inset, color, level)
    local e = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
    if not e.SetBackdrop then e:Hide() return nil end
    e:SetPoint("TOPLEFT", -inset, inset)
    e:SetPoint("BOTTOMRIGHT", inset, -inset)
    e:SetBackdrop({ edgeFile = file, edgeSize = size })
    if color and e.SetBackdropBorderColor then e:SetBackdropBorderColor(unpack(color)) end
    e:SetFrameLevel(level)
    e:EnableMouse(false)
    return e
end
function UI.Decorate(f)
    local fr = UI.style and UI.style.frame
    if not fr then return nil end
    if fr.bg then
        local t = f:CreateTexture(nil, "BACKGROUND", nil, 1)
        t:SetAllPoints()
        -- Rock tiles; parchment stretches.
        local ok
        if fr.tile then
            ok = pcall(t.SetTexture, t, fr.bg, "REPEAT", "REPEAT")
            if ok and t.SetHorizTile then t:SetHorizTile(true); t:SetVertTile(true) end
        else
            ok = pcall(t.SetTexture, t, fr.bg)
        end
        if fr.tint then t:SetVertexColor(unpack(fr.tint)) end
        if not ok or (t.GetTexture and t:GetTexture() == nil) then t:Hide() end
        f.__styleBg = t
    end
    if fr.glow then
        local g = edgeFrame(f, WHITE8, fr.glow, (fr.inset or 0) + fr.glow, fr.glowColor, math.max(0, f:GetFrameLevel() - 1))
        f.__glow = g
    end
    local e = edgeFrame(f, fr.edge, fr.size, fr.inset or 0, fr.color, f:GetFrameLevel() + 40)
    f.__decor = e
    -- Accent line along the top edge (Daylight).
    if fr.topLine and e then
        local line = e:CreateTexture(nil, "OVERLAY")
        line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
        line:SetPoint("TOPLEFT", e, "TOPLEFT", 1, -1)
        line:SetPoint("TOPRIGHT", e, "TOPRIGHT", -1, -1)
        line:SetHeight(fr.topLine)
        f.__topLine = line
    end
    dress("Window", f, e)
    return e
end

-- Fonts: the game's, two bundled (Media/Fonts, OFL), plus LibSharedMedia ones.
local MEDIA = "Interface\\AddOns\\AMTCore\\Media\\Fonts\\"
UI.FONT_CHOICES = {
    { key = "default", name = "Game default", file = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF" },
    { key = "lato", name = "Lato", file = MEDIA .. "Lato-Regular.ttf" },
    { key = "poppins", name = "Poppins", file = MEDIA .. "Poppins-Regular.ttf" },
    { key = "arial", name = "Arial Narrow", file = "Fonts\\ARIALN.TTF" },
}

function UI.FontChoices()
    local list = {}
    for _, f in ipairs(UI.FONT_CHOICES) do list[#list + 1] = f end
    local LSM = LibStub and LibStub("LibSharedMedia-3.0", true)
    if LSM then
        local seen = {}
        for _, f in ipairs(list) do seen[f.file:lower()] = true end
        for _, name in ipairs(LSM:List("font") or {}) do
            local file = LSM:Fetch("font", name, true)
            if type(file) == "string" and not seen[file:lower()] then
                seen[file:lower()] = true
                list[#list + 1] = { key = "lsm:" .. name, name = name, file = file }
            end
        end
    end
    return list
end

function UI.FontFile()
    local key = MR.db and MR.db.settings.fontFace or "default"
    -- A style with its own font overrides "Game default" (Pixel Flat: narrow).
    if key == "default" and UI.style and UI.style.font then return UI.style.font end
    for _, f in ipairs(UI.FontChoices()) do
        if f.key == key then return f.file end
    end
    return UI.FONT_CHOICES[1].file
end

function UI.Tex(parent, color, layer, sub)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
    t:SetColorTexture(unpack(color))
    return t
end

function UI.Border(frame, color)
    color = color or C.border
    local edges = {}
    for i = 1, 4 do edges[i] = UI.Tex(frame, color, "BORDER") end
    edges[1]:SetPoint("TOPLEFT"); edges[1]:SetPoint("TOPRIGHT"); edges[1]:SetHeight(1)
    edges[2]:SetPoint("BOTTOMLEFT"); edges[2]:SetPoint("BOTTOMRIGHT"); edges[2]:SetHeight(1)
    edges[3]:SetPoint("TOPLEFT"); edges[3]:SetPoint("BOTTOMLEFT"); edges[3]:SetWidth(1)
    edges[4]:SetPoint("TOPRIGHT"); edges[4]:SetPoint("BOTTOMRIGHT"); edges[4]:SetWidth(1)
    frame.__border = edges
    return edges
end

function UI.Panel(parent, color, border)
    local f = CreateFrame("Frame", nil, parent)
    f.bg = UI.Tex(f, color or C.panel)
    f.bg:SetAllPoints()
    if border ~= false then UI.Border(f) end
    return f
end

-- Text size: font strings remember their base size so the window can re-render.
UI.fonts = {}
UI.lists = {}
UI.tabs = {}
UI.TEXT_SIZES = { 0.9, 1.0, 1.15, 1.3, 1.45 }

function UI.FontScale()
    return (MR.db and MR.db.settings.fontScale) or 1
end

local currentFont
function UI.ResetFontCache() currentFont = nil end
local function applyFont(obj)
    local size = math.floor(obj.__mrSize * UI.FontScale() + 0.5)
    local flags = obj.__mrFlags or (UI.style and UI.style.outline) or ""
    currentFont = currentFont or UI.FontFile()
    -- A missing font file makes SetFont fail: fall back.
    local ok = obj:SetFont(currentFont, size, flags)
    if ok == false or (ok == nil and obj.GetFont and not obj:GetFont()) then
        obj:SetFont(UI.FONT_CHOICES[1].file, size, flags)
    end
end

function UI.SetFontFace(key)
    MR.db.settings.fontFace = key
    currentFont = UI.FontFile()
    for _, fs in ipairs(UI.fonts) do applyFont(fs) end
    for _, tab in ipairs(UI.tabs) do tab:SetWidth(math.max(70, tab.label:GetStringWidth() + 28)) end
    MR:Fire("FONT_CHANGED")
end

function UI.RegisterFont(obj, size, flags)
    obj.__mrSize, obj.__mrFlags = size or 12, flags
    UI.fonts[#UI.fonts + 1] = obj
    applyFont(obj)
end

-- Grows with the text so larger fonts never clip.
function UI.ScaledRow(base)
    return math.floor(base * math.max(1, 0.35 + 0.65 * UI.FontScale()) + 0.5)
end

function UI.SetFontScale(scale)
    MR.db.settings.fontScale = scale
    for _, fs in ipairs(UI.fonts) do applyFont(fs) end
    for _, tab in ipairs(UI.tabs) do tab:SetWidth(math.max(70, tab.label:GetStringWidth() + 28)) end
    for _, list in ipairs(UI.lists) do list:SetRowHeight(UI.ScaledRow(list.baseRowHeight)) end
    MR:Fire("FONT_CHANGED")
end

function UI.StepFontScale(dir)
    local cur, idx = UI.FontScale(), 2
    for i, v in ipairs(UI.TEXT_SIZES) do
        if math.abs(v - cur) < 0.01 then idx = i end
    end
    idx = math.max(1, math.min(#UI.TEXT_SIZES, idx + dir))
    UI.SetFontScale(UI.TEXT_SIZES[idx])
end

function UI.Text(parent, size, color, justify, flags)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    UI.RegisterFont(fs, size or 12, flags)
    fs:SetTextColor(unpack(color or C.text))
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

-- button.disabledReason (string or function): shown on hover while disabled,
-- under the button's tooltip, or with its name as title.
local REASON_COLOR = { 1, 0.55, 0.4 }

function UI.DisabledReason(b)
    if b:IsEnabled() then return nil end
    local r = b.disabledReason
    if type(r) == "function" then r = r(b) end
    if type(r) ~= "string" or r == "" then return nil end
    return r
end

local function tipOwnedBy(b)
    if not GameTooltip:IsShown() then return false end
    if GameTooltip.IsOwned then return GameTooltip:IsOwned(b) and true or false end
    return GameTooltip.GetOwner and GameTooltip:GetOwner() == b
end

function UI.WithReason(b)
    if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
    local setScript = b.SetScript
    local userEnter, userLeave
    local function enter(self, ...)
        if userEnter then userEnter(self, ...) end
        local r = UI.DisabledReason(self)
        if not r then return end
        if not (userEnter and tipOwnedBy(self)) then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            local title = self.tipTitle or (self.label and self.label:GetText()) or ""
            if title ~= "" then GameTooltip:AddLine(title, 1, 1, 1) end
        end
        GameTooltip:AddLine(r, REASON_COLOR[1], REASON_COLOR[2], REASON_COLOR[3], true)
        GameTooltip:Show()
    end
    local function leave(self, ...)
        if userLeave then userLeave(self, ...) end
        if tipOwnedBy(self) then GameTooltip:Hide() end
    end
    function b:SetScript(name, fn)
        if name == "OnEnter" then userEnter = fn; return setScript(self, name, enter) end
        if name == "OnLeave" then userLeave = fn; return setScript(self, name, leave) end
        return setScript(self, name, fn)
    end
    setScript(b, "OnEnter", enter)
    setScript(b, "OnLeave", leave)
    -- Toggled while hovered: redraw the tooltip.
    local function redraw(self)
        if tipOwnedBy(self) then
            GameTooltip:Hide()
            enter(self)
        end
    end
    b:HookScript("OnEnable", redraw)
    b:HookScript("OnDisable", redraw)
    function b:Allow(on, reason)
        if not on then self.disabledReason = reason end
        self:SetEnabled(on and true or false)
    end
    return b
end

-- Flat button. style: "primary" | "ghost" | nil
-- Game-art styles: normal buttons use the red panel button; small ones,
-- toggles and "ghost" are dark boxes with gold edge and text.
local GOLD, GREYED = { 1, 0.82, 0, 1 }, { 0.5, 0.5, 0.5, 1 }
local function classicButton(parent, text, width, height, style)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width or 90, height or 24)
    -- Template text stays empty; ours is drawn over it.
    if type(b.Text) == "table" and b.Text.SetText then b.Text:SetText("") end
    local fsOk, fs = pcall(function() return b:GetFontString() end)
    if fsOk and type(fs) == "table" and fs.SetText then fs:SetText("") end
    b.bg = UI.Tex(b, { 0, 0, 0, 0 })
    b.bg:SetAllPoints()
    b.hl = UI.Tex(b, { 0, 0, 0, 0 }, "HIGHLIGHT")
    b.hl:SetAllPoints()
    b.active = false
    b.activeTex = UI.Tex(b, { 1, 0.82, 0, 0.22 }, "OVERLAY")
    b.activeTex:SetPoint("TOPLEFT", 3, -3)
    b.activeTex:SetPoint("BOTTOMRIGHT", -3, 3)
    b.activeTex:Hide()
    b.label = UI.Text(b, 12, GOLD, "CENTER")
    b.label:SetPoint("CENTER", 0, 1)
    b.label:SetText(text or "")
    b.style = style
    function b:SetText(t) self.label:SetText(t) end
    function b:SetActive(on)
        self.active = on
        self.activeTex:SetShown(on and true or false)
        if self:IsEnabled() then self.label:SetTextColor(unpack(on and { 1, 1, 1, 1 } or GOLD)) end
    end
    b:HookScript("OnEnable", function(self)
        self.label:SetTextColor(unpack(self.active and { 1, 1, 1, 1 } or GOLD))
    end)
    b:HookScript("OnDisable", function(self) self.label:SetTextColor(unpack(GREYED)) end)
    UI.WithReason(b)
    return b
end

function UI.Button(parent, text, width, height, style)
    if UI.classic and style ~= "ghost" and style ~= "toggle" and (width or 90) >= 44 and (height or 24) >= 20 then
        return classicButton(parent, text, width, height, style)
    end
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 90, height or 24)
    if UI.classic then
        local base = style == "ghost" and { 0, 0, 0, 0 } or C.panel2
        b.bg = UI.Tex(b, base)
        b.bg:SetAllPoints()
        if style ~= "ghost" then UI.Border(b) end
        b.hl = UI.Tex(b, { 1, 0.82, 0, 0.12 }, "HIGHLIGHT")
        b.hl:SetAllPoints()
        b.label = UI.Text(b, 12, GOLD, "CENTER")
        b.label:SetPoint("CENTER")
        b.label:SetText(text or "")
        b.style = style
        function b:SetText(t) self.label:SetText(t) end
        function b:SetActive(on)
            self.active = on
            self.bg:SetColorTexture(unpack(on and C.selected or base))
            if self:IsEnabled() then self.label:SetTextColor(unpack(on and { 1, 1, 1, 1 } or GOLD)) end
        end
        b:HookScript("OnEnable", function(self)
            self.label:SetTextColor(unpack(self.active and { 1, 1, 1, 1 } or GOLD))
            self.bg:SetAlpha(1)
        end)
        b:HookScript("OnDisable", function(self)
            self.label:SetTextColor(unpack(GREYED))
            self.bg:SetAlpha(0.45)
        end)
        UI.WithReason(b)
        return b
    end
    local base = style == "primary" and C.accent or (style == "ghost" and { 0, 0, 0, 0 } or C.panel2)
    b.bg = UI.Tex(b, base)
    b.bg:SetAllPoints()
    if style ~= "primary" then UI.Border(b) end
    b.hl = UI.Tex(b, { 1, 1, 1, 0.08 }, "HIGHLIGHT")
    b.hl:SetAllPoints()
    b.label = UI.Text(b, 12, style == "primary" and UI.PrimaryText() or C.text, "CENTER")
    b.label:SetPoint("CENTER")
    b.label:SetText(text or "")
    b.style = style

    function b:SetText(t) self.label:SetText(t) end
    function b:SetActive(on)
        self.active = on
        if style == "tab" or self.isTab then return end
        if on then
            self.bg:SetColorTexture(unpack(C.selected))
            self.label:SetTextColor(unpack(C.text))
        else
            self.bg:SetColorTexture(unpack(base))
        end
    end
    b:HookScript("OnEnable", function(self)
        self.label:SetTextColor(unpack(style == "primary" and UI.PrimaryText() or C.text))
        if style == "primary" and not self.active then self.bg:SetColorTexture(unpack(base)) end
        self.bg:SetAlpha(1)
        self.hl:Show()
    end)
    b:HookScript("OnDisable", function(self)
        self.label:SetTextColor(unpack(C.muted))
        -- Greyed primary buttons lose their colour too, so they never look clickable.
        if style == "primary" then self.bg:SetColorTexture(unpack(C.panel2)) end
        self.bg:SetAlpha(0.45)
        self.hl:Hide()
    end)
    UI.WithReason(b)
    dress(style == "toggle" and "Chip" or "Button", b, style)
    return b
end

function UI.Tab(parent, text, onClick)
    local b = CreateFrame("Button", nil, parent)
    b.isTab = true
    b.label = UI.Text(b, 13, C.text2, "CENTER")
    b.label:SetPoint("CENTER", 0, 1)
    b.label:SetText(text)
    b:SetSize(math.max(70, b.label:GetStringWidth() + 28), 34)
    UI.tabs[#UI.tabs + 1] = b
    b.line = UI.Tex(b, C.accent, "ARTWORK")
    b.line:SetPoint("BOTTOMLEFT", 10, 0)
    b.line:SetPoint("BOTTOMRIGHT", -10, 0)
    b.line:SetHeight(2)
    b.line:Hide()
    b:SetScript("OnEnter", function(self) if not self.active then self.label:SetTextColor(unpack(C.text)) end end)
    b:SetScript("OnLeave", function(self) if not self.active then self.label:SetTextColor(unpack(C.text2)) end end)
    b:SetScript("OnClick", onClick)
    function b:SetActive(on)
        self.active = on
        self.line:SetShown(on)
        self.label:SetTextColor(unpack(on and C.text or C.text2))
    end
    dress("Tab", b)
    return b
end

function UI.EditBox(parent, width, height, placeholder)
    local holder = UI.Panel(parent, C.panel2)
    holder:SetSize(width or 200, height or 26)
    local e = CreateFrame("EditBox", nil, holder)
    e:SetPoint("TOPLEFT", 24, 0)
    e:SetPoint("BOTTOMRIGHT", -22, 0)
    UI.RegisterFont(e, 12)
    e:SetTextColor(unpack(C.text))
    e:SetAutoFocus(false)
    e:SetMaxLetters(80)
    local icon = holder:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\Common\\UI-Searchbox-Icon")
    icon:SetSize(14, 14)
    icon:SetPoint("LEFT", 6, 0)
    icon:SetVertexColor(unpack(C.muted))
    local ph = UI.Text(holder, 12, C.muted)
    ph:SetPoint("LEFT", e, "LEFT", 0, 0)
    ph:SetText(placeholder or "")
    local clear = CreateFrame("Button", nil, holder)
    clear:SetSize(18, 18)
    clear:SetPoint("RIGHT", -4, 0)
    clear.t = UI.Text(clear, 14, C.muted, "CENTER")
    clear.t:SetPoint("CENTER")
    clear.t:SetText("x")
    clear:SetScript("OnClick", function() e:SetText(""); e:ClearFocus() end)
    clear:Hide()
    local function refresh()
        local has = e:GetText() ~= ""
        ph:SetShown(not has and not e:HasFocus())
        clear:SetShown(has)
    end
    e:HookScript("OnTextChanged", refresh)
    e:HookScript("OnEditFocusGained", refresh)
    e:HookScript("OnEditFocusLost", refresh)
    e:SetScript("OnEscapePressed", e.ClearFocus)
    e:SetScript("OnEnterPressed", e.ClearFocus)
    holder.edit = e
    dress("EditBox", holder, e)
    return holder, e
end

function UI.NumberBox(parent, width, onChanged)
    local holder = UI.Panel(parent, C.panel2)
    holder:SetSize(width or 60, 24)
    local e = CreateFrame("EditBox", nil, holder)
    e:SetPoint("TOPLEFT", 6, 0)
    e:SetPoint("BOTTOMRIGHT", -6, 0)
    UI.RegisterFont(e, 12)
    e:SetTextColor(unpack(C.text))
    e:SetAutoFocus(false)
    e:SetNumeric(true)
    e:SetMaxLetters(9)
    e:SetJustifyH("RIGHT")
    e:SetScript("OnEscapePressed", e.ClearFocus)
    e:SetScript("OnEnterPressed", e.ClearFocus)
    e:SetScript("OnTabPressed", e.ClearFocus)
    e:SetScript("OnTextChanged", function(_, user) if user and onChanged then onChanged() end end)
    holder.edit = e
    function holder:GetValue() return tonumber(e:GetText()) or 0 end
    function holder:SetValue(v) e:SetText(tostring(math.floor(v or 0))) end
    return holder
end

function UI.MoneyInput(parent, onChanged)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(220, 24)
    local parts = {}
    local icons = { "Interface\\MoneyFrame\\UI-GoldIcon", "Interface\\MoneyFrame\\UI-SilverIcon", "Interface\\MoneyFrame\\UI-CopperIcon" }
    local widths = { 80, 44, 44 }
    local prev
    for i = 1, 3 do
        local box = UI.NumberBox(f, widths[i], onChanged)
        if i > 1 then box.edit:SetMaxLetters(2) end
        if prev then box:SetPoint("LEFT", prev, "RIGHT", 18, 0) else box:SetPoint("LEFT") end
        local icon = f:CreateTexture(nil, "ARTWORK")
        icon:SetTexture(icons[i])
        icon:SetSize(13, 13)
        icon:SetPoint("LEFT", box, "RIGHT", 3, 0)
        parts[i] = box
        prev = box
    end
    function f:GetValue()
        return parts[1]:GetValue() * 10000 + math.min(99, parts[2]:GetValue()) * 100 + math.min(99, parts[3]:GetValue())
    end
    function f:SetValue(copper)
        copper = math.floor(copper or 0)
        parts[1]:SetValue(math.floor(copper / 10000))
        parts[2]:SetValue(math.floor(copper % 10000 / 100))
        parts[3]:SetValue(copper % 100)
    end
    return f
end

function UI.Check(parent, label, getter, setter, tip)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(260, 22)
    local box, mark
    if UI.classic then
        box = CreateFrame("Frame", nil, b)
        box:SetSize(22, 22)
        box:SetPoint("LEFT", -3, 0)
        box:EnableMouse(false)
        local up = box:CreateTexture(nil, "ARTWORK")
        up:SetTexture("Interface\\Buttons\\UI-CheckBox-Up")
        up:SetAllPoints()
        mark = box:CreateTexture(nil, "OVERLAY")
        mark:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
        mark:SetAllPoints()
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture("Interface\\Buttons\\UI-CheckBox-Highlight")
        hl:SetBlendMode("ADD")
        hl:SetAllPoints(box)
    else
        box = UI.Panel(b, C.panel2)
        box:SetSize(16, 16)
        box:SetPoint("LEFT")
        box:EnableMouse(false)
        mark = UI.Tex(box, C.accent, "ARTWORK")
        mark:SetPoint("TOPLEFT", 3, -3)
        mark:SetPoint("BOTTOMRIGHT", -3, 3)
    end
    local text = UI.Text(b, 12, C.text)
    text:SetPoint("LEFT", box, "RIGHT", UI.classic and 5 or 8, 0)
    b.box, b.mark = box, mark
    text:SetText(label)
    function b:Refresh() mark:SetShown(getter() and true or false) end
    b:SetScript("OnClick", function(self)
        setter(not getter())
        self:Refresh()
        MR:Fire("SETTINGS_CHANGED")
    end)
    if tip then
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(label)
            GameTooltip:AddLine(tip, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
    if not UI.classic then dress("Check", b) end
    b:Refresh()
    return b
end

function UI.Segmented(parent, options, getter, setter, width)
    local f = CreateFrame("Frame", nil, parent)
    local w = width or 46
    f:SetSize(w * #options, 22)
    f.buttons = {}
    for i, opt in ipairs(options) do
        local b = UI.Button(f, opt.label, w, 22, "toggle")
        b:SetPoint("LEFT", (i - 1) * (w - 1), 0)
        b:SetScript("OnClick", function()
            setter(opt.value)
            f:Refresh()
        end)
        b.value = opt.value
        f.buttons[i] = b
    end
    function f:Refresh()
        local v = getter()
        for _, b in ipairs(self.buttons) do b:SetActive(b.value == v) end
    end
    f:Refresh()
    return f
end

-- Virtual list: fixed row pool over a data array.
-- opts: rowHeight, createRow(row), updateRow(row, item, index), onClick(item)
function UI.List(parent, opts)
    local list = CreateFrame("Frame", nil, parent)
    list.opts = opts
    list.baseRowHeight = opts.rowHeight or 24
    list.rowHeight = UI.ScaledRow(list.baseRowHeight)
    UI.lists[#UI.lists + 1] = list
    list.data = {}
    list.offset = 0
    list.rows = {}

    local bar = CreateFrame("Slider", nil, list)
    bar:SetPoint("TOPRIGHT", -2, -2)
    bar:SetPoint("BOTTOMRIGHT", -2, 2)
    bar:SetWidth(6)
    bar:SetOrientation("VERTICAL")
    bar:SetMinMaxValues(0, 0)
    bar:SetValueStep(1)
    bar:SetObeyStepOnDrag(true)
    local track = UI.Tex(bar, C.track)
    track:SetAllPoints()
    local thumb = bar:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(unpack(C.thumb))
    thumb:SetSize(6, 40)
    bar:SetThumbTexture(thumb)
    list.track, list.thumb = track, thumb
    bar:SetScript("OnValueChanged", function(_, v)
        v = math.floor(v + 0.5)
        if v ~= list.offset then
            list.offset = v
            list:Render()
        end
    end)
    list.bar = bar
    dress("List", list)

    list.empty = UI.Text(list, 12, C.muted, "CENTER")
    list.empty:SetPoint("TOP", 0, -40)
    list.empty:SetWidth(260)
    list.empty:SetWordWrap(true)

    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta)
        local _, maxV = bar:GetMinMaxValues()
        bar:SetValue(math.max(0, math.min(maxV, list.offset - delta * 3)))
    end)

    function list:Visible()
        return math.max(1, math.floor((self:GetHeight() or 0) / self.rowHeight))
    end

    -- Text size changed.
    function list:SetRowHeight(h)
        self.rowHeight = h
        for i, row in ipairs(self.rows) do
            row:SetHeight(h)
            row:SetPoint("TOPLEFT", 0, -(i - 1) * h)
        end
        self:SetData(self.data)
    end

    function list:EnsureRows()
        local need = self:Visible()
        for i = #self.rows + 1, need do
            local row = CreateFrame("Button", nil, self)
            row:SetHeight(self.rowHeight)
            row:SetPoint("TOPLEFT", 0, -(i - 1) * self.rowHeight)
            row:SetPoint("RIGHT", bar, "LEFT", -4, 0)
            row.hl = UI.Tex(row, C.hover, "HIGHLIGHT")
            row.hl:SetAllPoints()
            row.sel = UI.Tex(row, C.selected, "BACKGROUND")
            row.sel:SetAllPoints()
            row.sel:Hide()
            row.stripe = UI.Tex(row, { 1, 1, 1, 0.018 }, "BACKGROUND", -1)
            row.stripe:SetAllPoints()
            row.stripe:SetShown(i % 2 == 0)
            row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            row:SetScript("OnClick", function(r, button)
                if r.item and opts.onClick then opts.onClick(r.item, button, r) end
            end)
            if opts.onEnter then
                row:SetScript("OnEnter", function(r) if r.item then opts.onEnter(r.item, r) end end)
                row:SetScript("OnLeave", function() GameTooltip:Hide() end)
            end
            opts.createRow(row)
            self.rows[i] = row
        end
    end

    function list:SetData(data)
        self.data = data or {}
        local maxOffset = math.max(0, #self.data - self:Visible())
        self.bar:SetMinMaxValues(0, maxOffset)
        self.bar:SetShown(maxOffset > 0)
        if self.offset > maxOffset then self.offset = maxOffset end
        self.bar:SetValue(self.offset)
        self:Render()
    end

    function list:Render()
        self:EnsureRows()
        local visible = self:Visible()
        for i, row in ipairs(self.rows) do
            local idx = self.offset + i
            local item = self.data[idx]
            if i <= visible and item then
                row.item = item
                row.sel:SetShown(opts.isSelected and opts.isSelected(item) or false)
                opts.updateRow(row, item, idx)
                row:Show()
            else
                row.item = nil
                row:Hide()
            end
        end
        self.empty:SetShown(#self.data == 0)
    end

    list:SetScript("OnSizeChanged", function(self) self:SetData(self.data) end)
    return list
end

function UI.Icon(parent, size)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(size, size)
    f.tex = f:CreateTexture(nil, "ARTWORK")
    f.tex:SetPoint("TOPLEFT", 1, -1)
    f.tex:SetPoint("BOTTOMRIGHT", -1, 1)
    f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    f.edges = UI.Border(f, C.border)
    function f:Set(texture, quality)
        self.tex:SetTexture(texture or 134400) -- question mark
        local r, g, b = MR.QualityColor(quality)
        if quality == nil or quality <= 1 then r, g, b = 0.3, 0.3, 0.32 end
        for _, e in ipairs(self.edges) do e:SetColorTexture(r, g, b, 1) end
    end
    return f
end

-- Label above a value.
function UI.Stat(parent, label, width)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(width or 140, 40)
    f.label = UI.Text(f, 11, C.muted)
    f.label:SetPoint("TOPLEFT")
    f.label:SetText(label)
    f.value = UI.Text(f, 14, C.text)
    f.value:SetPoint("TOPLEFT", f.label, "BOTTOMLEFT", 0, -4)
    f.value:SetPoint("RIGHT", f, "RIGHT")
    f.sub = UI.Text(f, 10, C.muted)
    f.sub:SetPoint("TOPLEFT", f.value, "BOTTOMLEFT", 0, -2)
    function f:Set(value, sub)
        self.value:SetText(value or "|cff666666--|r")
        self.sub:SetText(sub or "")
    end
    return f
end
