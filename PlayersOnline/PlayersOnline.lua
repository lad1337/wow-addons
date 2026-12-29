-- Players Online: a small label with how busy it is online, compared with
-- usual ("Online  busy +30%"). The counting is in Count.lua.
--
-- /online           show / hide the label (hidden: no searches either)
-- /online lock      lock / unlock its position
-- /online reset     move it back to the top of the screen
-- /online status    what is being counted, in chat
-- /online options   open the settings page (Options.lua)

local ADDON_NAME, ns = ...

local DEFAULTS = {
    shown = true,
    locked = false,
    background = true, -- the dark band behind the text
    scale = 1,
}

local HEIGHT, PAD = 20, 8
local db, frame, text
local band = {}

function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff7de07dPlayers Online:|r " .. msg)
end

---------------------------------------------------------------------------
-- Position: kept by the side of the screen it is nearest to, so that the
-- label grows away from that side when its text gets longer. Saved in
-- UIParent's units, so the scale doesn't move it.
---------------------------------------------------------------------------
local function ApplyPosition()
    frame:ClearAllPoints()
    local p, scale = db.point, frame:GetScale()
    if p then
        frame:SetPoint(p[1], UIParent, p[1], p[2] / scale, p[3] / scale)
    else
        frame:SetPoint("TOP", UIParent, "TOP", 0, -40 / scale)
    end
end

local function SavePosition()
    local x, y = frame:GetCenter()
    if not x then return end
    local scale, width = frame:GetScale(), UIParent:GetWidth()
    local left, right = frame:GetLeft() * scale, frame:GetRight() * scale
    x, y = x * scale, y * scale - UIParent:GetHeight() / 2
    if x < width / 3 then
        db.point = { "LEFT", left, y }
    elseif x > width * 2 / 3 then
        db.point = { "RIGHT", right - width, y }
    else
        db.point = { "CENTER", x - width / 2, y }
    end
end

function ns.ResetPosition()
    db.point = nil
    ApplyPosition()
end

---------------------------------------------------------------------------
-- The label
---------------------------------------------------------------------------
local function OpenOptions()
    if ns.category then Settings.OpenToCategory(ns.category:GetID()) end
end

local function ShowTooltip()
    GameTooltip:SetOwner(frame, "ANCHOR_BOTTOM")
    ns.FillTooltip(GameTooltip)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine((db.locked and "" or "Drag: move. ") .. "Right-click: settings.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
end

-- Dark in the middle, fading out at both ends, with faint gold edges.
local function CreateBand()
    local clear, dark = CreateColor(0, 0, 0, 0), CreateColor(0, 0, 0, 0.65)
    local l = frame:CreateTexture(nil, "BACKGROUND")
    l:SetColorTexture(1, 1, 1, 1)
    l:SetPoint("TOPLEFT")
    l:SetPoint("BOTTOMRIGHT", frame, "BOTTOM")
    l:SetGradient("HORIZONTAL", clear, dark)
    local r = frame:CreateTexture(nil, "BACKGROUND")
    r:SetColorTexture(1, 1, 1, 1)
    r:SetPoint("TOPLEFT", frame, "TOP")
    r:SetPoint("BOTTOMRIGHT")
    r:SetGradient("HORIZONTAL", dark, clear)
    band = { l, r }
    for _, edge in ipairs({ "TOP", "BOTTOM" }) do
        local line = frame:CreateTexture(nil, "BORDER")
        line:SetColorTexture(1, 0.82, 0, 0.33)
        line:SetHeight(1)
        line:SetPoint(edge .. "LEFT", PAD, 0)
        line:SetPoint(edge .. "RIGHT", -PAD, 0)
        band[#band + 1] = line
    end
end

local function CreateLabel()
    frame = CreateFrame("Button", "PlayersOnlineFrame", UIParent)
    frame:SetSize(120, HEIGHT)
    frame:SetFrameStrata("LOW")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    frame:RegisterForDrag("LeftButton")
    CreateBand()

    text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("CENTER")
    text:SetShadowOffset(1, -1)
    text:SetShadowColor(0, 0, 0, 0.85)

    frame:SetScript("OnDragStart", function(self)
        if db.locked then return end
        self.moving = true
        GameTooltip:Hide()
        self:StartMoving()
    end)
    local function Drop(self)
        if not self.moving then return end
        self.moving = false
        self:StopMovingOrSizing()
        SavePosition()
        ApplyPosition()
    end
    frame:SetScript("OnDragStop", Drop)
    frame:SetScript("OnHide", Drop)
    frame:SetScript("OnClick", function(_, button)
        ns.Click()
        if button == "RightButton" then OpenOptions() end
    end)
    frame:SetScript("OnEnter", ShowTooltip)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- Every second, and when a search was answered.
function ns.Update()
    if not frame or not frame:IsShown() then return end
    text:SetText("|cffffd100Online|r  " .. ns.Headline())
    if not frame.moving then
        frame:SetWidth(math.ceil(text:GetStringWidth()) + 2 * PAD)
        if GameTooltip:IsOwned(frame) and frame:IsMouseOver() then ShowTooltip() end
    end
end

local function Apply()
    frame:SetScale(db.scale)
    ApplyPosition()
    for _, t in ipairs(band) do t:SetShown(db.background) end
    frame:SetShown(db.shown)
    ns.Update()
end

function ns.Get(key) return db[key] end
function ns.Set(key, value)
    db[key] = value
    Apply()
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
-- The counting used to be part of Auction Pulse: its counts move over once.
local function TakeOver()
    local old = _G.AuctionPulseDB
    if type(old) ~= "table" then return end
    if not db.counts and type(old.online) == "table" then db.counts = old.online end
    old.online, old.showOnline = nil, nil
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(self, _, name)
    if name ~= ADDON_NAME then return end
    self:UnregisterEvent("ADDON_LOADED")
    PlayersOnlineDB = PlayersOnlineDB or {}
    db = PlayersOnlineDB
    for k, v in pairs(DEFAULTS) do
        if db[k] == nil then db[k] = v end
    end
    TakeOver()
    CreateLabel()
    ns.Start()
    Apply()
    ns.CreateOptions()
end)

SLASH_PLAYERSONLINE1 = "/online"
SLASH_PLAYERSONLINE2 = "/playersonline"
SlashCmdList.PLAYERSONLINE = function(msg)
    if not frame then return end
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "lock" then
        ns.Set("locked", not db.locked)
        ns.Print(db.locked and "locked." or "unlocked - drag the label to move it.")
    elseif msg == "reset" then
        ns.ResetPosition()
        ns.Set("shown", true)
    elseif msg == "status" then
        ns.Status()
    elseif msg == "options" or msg == "config" then
        OpenOptions()
    else
        ns.Set("shown", not db.shown)
        if not db.shown then ns.Print("hidden, and not counting. /online shows it again.") end
    end
end

function PlayersOnline_OnAddonCompartmentClick(_, button)
    if not frame then return end
    if button == "RightButton" then
        OpenOptions()
    else
        ns.Set("shown", not db.shown)
    end
end
