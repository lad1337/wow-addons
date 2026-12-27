-- WhoTip Forever: click (or shift-click) a player name in chat and their /who result
-- (level, race, class, guild, zone) shows in a window, wherever the chat tab
-- is, instead of only as a line in the system chat. Idea from WhoTip (Retail).
--
-- How a lookup runs:
--   * The chat click is caught after the game handled it (SetItemRef post-hook).
--   * If the game sent its own /who for the click (seen through a hook on
--     C_FriendList.SendWho in the same frame), its answer arrives as system
--     chat lines: they are read (who list first, then the line text).
--   * Otherwise, or when the game's query did not find the player (names with
--     spaces need the quoted form), we ask ourselves: `/who "Full Name"` with
--     the answer sent to the UI, read from WHO_LIST_UPDATE. While our question
--     is out, Blizzard's Who list (LFGWhoListFrame) loses that event so it
--     does not pop open (same trick as LFGForever's core/wholookup.lua).
--
-- /whotip            toggle where the window opens (cursor / where it was last)
-- /whotip click      cycle what a plain click on a name does
-- /whotip reset      forget the window position
-- /whotip <name>     look a player up
-- /whotip options    open the settings page (Options.lua)

local ADDON_NAME, ns = ...

local db
-- clickMode, for a plain click on a name: "window" (window only), "both"
-- (window and the game's whisper), "whisper" (whisper only; shift-click opens it)
local DEFAULTS = { clickMode = "window", atCursor = false, hideChat = false }
local ANSWER_SECONDS = 5
local WHO_EVENT = "WHO_LIST_UPDATE"

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffWhoTip:|r " .. msg)
end

-- A value we may read (not a secret value), else nil
local function Readable(v)
    if v == nil then return nil end
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

-- "Name-Realm" -> "Name"; lower-cased key for comparing
local function ShortName(name)
    name = Readable(name)
    if type(name) ~= "string" or name == "" then return nil end
    return name:match("^(.+)%-[^%-]*$") or name
end
local function Key(name)
    local short = ShortName(name)
    return short and short:lower()
end

------------------------------------------------------------------------
-- Turning Blizzard format strings into patterns
------------------------------------------------------------------------
local function FormatToPattern(fmt)
    if type(fmt) ~= "string" then return nil end
    fmt = fmt:gsub("|4[^;]*;", "\001")            -- grammar "|4player:players;"
    fmt = fmt:gsub("%%%d?%$?([sd])", "\002%1")     -- %s, %d, %1$s
    fmt = fmt:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    fmt = fmt:gsub("\001", ".-"):gsub("\002s", "(.-)"):gsub("\002d", "(%%d+)")
    return "^" .. fmt .. "$"
end

local PAT_GUILD = FormatToPattern(WHO_LIST_GUILD_FORMAT)
    or "^|Hplayer:(.-)|h%[(.-)%]|h: Level (%d+) (.-) (.-) <(.-)> %- (.-)$"
local PAT_PLAIN = FormatToPattern(WHO_LIST_FORMAT)
    or "^|Hplayer:(.-)|h%[(.-)%]|h: Level (%d+) (.-) (.-) %- (.-)$"
local PAT_TOTAL = FormatToPattern(WHO_NUM_RESULTS) or "^(%d+) .-$"

-- Localized class name -> class file ("Warrior" -> "WARRIOR")
local function ClassFile(className)
    if type(className) ~= "string" then return nil end
    for _, list in ipairs({ LOCALIZED_CLASS_NAMES_MALE, LOCALIZED_CLASS_NAMES_FEMALE }) do
        if type(list) == "table" then
            for file, loc in pairs(list) do
                if loc == className then return file end
            end
        end
    end
    return className:upper()
end

-- A system chat line from /who -> info table, or nil
local function ParseLine(msg)
    if type(msg) ~= "string" then return nil end
    local _, name, level, race, class, guild, zone = msg:match(PAT_GUILD)
    if not name then
        _, name, level, race, class, zone = msg:match(PAT_PLAIN)
        guild = nil
    end
    if not name then return nil end
    return {
        fullName = name, fullGuildName = guild, level = tonumber(level),
        raceStr = race, classStr = class, area = zone, filename = ClassFile(class),
    }
end

-- The player's row in the client's who list, or nil
local function FindInList(key)
    local ok, count = pcall(C_FriendList.GetNumWhoResults)
    count = ok and Readable(count) or 0
    for i = 1, math.min(count or 0, 50) do
        local okInfo, info = pcall(C_FriendList.GetWhoInfo, i)
        if okInfo and type(info) == "table" and Key(info.fullName) == key then
            return {
                fullName = Readable(info.fullName),
                fullGuildName = Readable(info.fullGuildName),
                level = Readable(info.level),
                raceStr = Readable(info.raceStr),
                classStr = Readable(info.classStr),
                area = Readable(info.area),
                filename = Readable(info.filename),
            }
        end
    end
    return nil
end

------------------------------------------------------------------------
-- The tooltip
------------------------------------------------------------------------
-- A persistent window like the one an item link opens (ItemRefTooltip): it
-- stays until closed (X or Escape), can be dragged, and has Target / Inspect /
-- Whisper / Invite.
local tip = CreateFrame("GameTooltip", "WhoTipForeverTooltip", UIParent, "GameTooltipTemplate")
tip:SetClampedToScreen(true)
tip:SetFrameStrata("TOOLTIP")
tip:SetMovable(true)
tip:EnableMouse(true)
tip:RegisterForDrag("LeftButton")
tinsert(UISpecialFrames, "WhoTipForeverTooltip") -- Escape closes it

-- Where the window was last: its top-left corner, kept in WhoTipForeverDB.pos
local function SavePosition()
    if not db then return end
    local left, top = tip:GetLeft(), tip:GetTop()
    if left and top then db.pos = { left = left, top = top } end
end
tip:SetScript("OnDragStart", function(self) self:StartMoving() end)
tip:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    SavePosition()
end)
tip:HookScript("OnHide", SavePosition) -- HookScript: the template has its own OnHide

local BUTTON_ROWS = 55 -- room under the text for the two rows of buttons
local close = CreateFrame("Button", nil, tip, "UIPanelCloseButton")
close:SetSize(26, 26)
close:SetPoint("TOPRIGHT", 1, 0)
close:SetScript("OnClick", function() tip:Hide() end)

local function TipButton(text, point, x, y)
    local b = CreateFrame("Button", nil, tip, "UIPanelButtonTemplate")
    b:SetSize(78, 22)
    b:SetPoint(point, x, y)
    b:SetText(text)
    return b
end
local whisperButton = TipButton(WHISPER or "Whisper", "BOTTOMLEFT", 10, 9)
local inviteButton = TipButton(INVITE or "Invite", "BOTTOMRIGHT", -10, 9)

local shownName -- full name of the player in the window, for the buttons
whisperButton:SetScript("OnClick", function()
    if not shownName then return end
    if ChatFrameUtil and ChatFrameUtil.SendTell then
        ChatFrameUtil.SendTell(shownName)
    elseif ChatFrame_SendTell then
        ChatFrame_SendTell(shownName)
    end
    -- a name with a space can end up cut at the space ("/w First Last"
    -- parses as a whisper to "First"): set the whole name as the target
    local eb = ns.ActiveEditBox and ns.ActiveEditBox()
    local target = eb and ns.TellTarget(eb)
    if eb and shownName:find(" ") and target ~= shownName and eb.SetAttribute then
        eb:SetAttribute("chatType", "WHISPER")
        eb:SetAttribute("tellTarget", shownName)
        eb:SetText("")
        if ChatEdit_UpdateHeader then pcall(ChatEdit_UpdateHeader, eb) end
    end
end)
inviteButton:SetScript("OnClick", function()
    if not shownName then return end
    if C_PartyInfo and C_PartyInfo.InviteUnit then
        C_PartyInfo.InviteUnit(shownName)
    elseif InviteUnit then
        InviteUnit(shownName)
    end
end)

-- Target / Inspect. Targeting is protected, so these are secure buttons that run
-- a macro. A secure button inside the window would lock the whole window in
-- combat (no opening, closing or moving), so they are not its children: the
-- window has plain greyed-out stand-ins, and the secure buttons lie on top of
-- those while out of combat. In combat only the greyed-out ones are left.
local targetStandIn = TipButton(TARGET or "Target", "BOTTOMLEFT", 10, 34)
local inspectStandIn = TipButton(INSPECT or "Inspect", "BOTTOMRIGHT", -10, 34)
targetStandIn:Disable()
inspectStandIn:Disable()

-- "First Surname" and "First-Surname" are the same player on this client. A
-- /targetexact that finds nobody keeps the current target.
local function TargetMacro(name)
    local spaced = name:gsub("%-", " ")
    local dashed = name:gsub(" ", "-")
    local macro = "/targetexact " .. spaced
    if dashed ~= spaced then macro = macro .. "\n/targetexact " .. dashed end
    return macro
end

-- Is the current target the player with this name? (UnitName's second return
-- is the surname here)
local function IsTarget(name)
    local first, surname = (UnitNameUnmodified or UnitName)("target")
    first, surname = Readable(first), Readable(surname)
    if not first or not Readable(UnitIsPlayer("target")) then return false end
    if surname and surname ~= "" then first = first .. " " .. surname end
    return first:gsub("%-", " "):lower() == name:gsub("%-", " "):lower()
end

local function SecureTipButton(standIn, afterClick)
    local b = CreateFrame("Button", nil, UIParent, "SecureActionButtonTemplate,UIPanelButtonTemplate")
    b:Hide()
    b:SetFrameStrata("TOOLTIP")
    b:SetSize(standIn:GetSize())
    b:SetText(standIn:GetText())
    b:RegisterForClicks("LeftButtonUp")
    b:SetAttribute("useOnKeyDown", false)
    b:SetAttribute("type", "macro")
    b:SetScript("PostClick", function()
        if not shownName then return end
        if not IsTarget(shownName) then
            Print(shownName .. " is not close enough to target.")
        elseif afterClick then
            afterClick()
        end
    end)
    b.standIn = standIn
    return b
end

local secureButtons = {
    SecureTipButton(targetStandIn),
    SecureTipButton(inspectStandIn, function()
        if CanInspect and Readable(CanInspect("target")) == false
            or CheckInteractDistance and Readable(CheckInteractDistance("target", 1)) == false then
            Print(shownName .. " is too far away to inspect.")
        elseif InspectUnit then
            InspectUnit("target")
        end
    end),
}

-- Keep the secure buttons on their stand-ins (the window can be dragged, resized
-- by its text or closed at any time)
local inCombat = InCombatLockdown()
local function HideSecure()
    if InCombatLockdown() then return end
    for _, b in ipairs(secureButtons) do b:Hide() end
end
local function SyncSecure()
    if inCombat or InCombatLockdown() then return end
    for _, b in ipairs(secureButtons) do
        local at = b.standIn
        local left, bottom = Readable(at:GetLeft()), Readable(at:GetBottom())
        if shownName and at:IsVisible() and left and bottom then
            if b.name ~= shownName then
                b.name = shownName
                b:SetAttribute("macrotext", TargetMacro(shownName))
            end
            local scale = at:GetEffectiveScale() / UIParent:GetEffectiveScale()
            if b.left ~= left or b.bottom ~= bottom or b.scale ~= scale then
                b.left, b.bottom, b.scale = left, bottom, scale
                b:SetScale(scale)
                b:ClearAllPoints()
                b:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom)
            end
            local level = at:GetFrameLevel() + 5
            if b:GetFrameLevel() ~= level then b:SetFrameLevel(level) end
            if not b:IsShown() then b:Show() end
        elseif b:IsShown() then
            b:Hide()
        end
    end
end
local sync = CreateFrame("Frame", nil, tip) -- a child: runs only while the window is open
sync:SetScript("OnUpdate", SyncSecure)
sync:SetScript("OnHide", HideSecure)
sync:RegisterEvent("PLAYER_REGEN_DISABLED") -- comes just before the lockdown
sync:RegisterEvent("PLAYER_REGEN_ENABLED")
sync:SetScript("OnEvent", function(_, event)
    inCombat = event == "PLAYER_REGEN_DISABLED"
    if inCombat then HideSecure() end
end)

local anchorX, anchorY

local function PlaceTip()
    if tip:IsShown() then
        -- already open: stays where it is (maybe dragged), like the item window
        tip:SetOwner(UIParent, "ANCHOR_PRESERVE")
        return
    end
    tip:SetOwner(UIParent, "ANCHOR_NONE")
    tip:ClearAllPoints()
    if db.atCursor and anchorX then
        tip:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", anchorX + 14, anchorY + 10)
    elseif db.pos then
        tip:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", db.pos.left, db.pos.top)
    elseif GameTooltip_SetDefaultAnchor then
        GameTooltip_SetDefaultAnchor(tip, UIParent)
    else
        tip:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -CONTAINER_OFFSET_X - 13, CONTAINER_OFFSET_Y)
    end
end

-- playerName: show the buttons for this player
local function ShowTip(fill, playerName)
    PlaceTip()
    tip:ClearLines()
    shownName = playerName
    -- right padding for the close button, bottom padding for the buttons
    pcall(tip.SetPadding, tip, 18, playerName and BUTTON_ROWS or 0)
    pcall(tip.SetMinimumWidth, tip, playerName and 176 or 0)
    fill(tip)
    tip:Show()
    whisperButton:SetShown(playerName ~= nil)
    inviteButton:SetShown(playerName ~= nil)
    targetStandIn:SetShown(playerName ~= nil)
    inspectStandIn:SetShown(playerName ~= nil)
    SyncSecure()
end

local function ShowLooking(name)
    ShowTip(function(t)
        t:AddLine(name, 1, 1, 1)
        t:AddLine(SEARCHING or "Searching...", 0.6, 0.6, 0.6)
    end)
end

local function ShowNotFound(name, why)
    ShowTip(function(t)
        t:AddLine(name, 1, 1, 1)
        t:AddLine(why or "Not online (or not found).", 1, 0.3, 0.3, true)
    end)
end

local function ShowResult(info)
    local color = info.filename and (C_ClassColor and C_ClassColor.GetClassColor(info.filename)
        or RAID_CLASS_COLORS and RAID_CLASS_COLORS[info.filename])
    local r, g, b = 1, 1, 1
    if color then r, g, b = color.r, color.g, color.b end
    ShowTip(function(t)
        t:AddLine(info.fullName or "?", r, g, b)
        if info.fullGuildName and info.fullGuildName ~= "" then
            t:AddLine("<" .. info.fullGuildName .. ">", 0.25, 1, 0.25)
        end
        local classText = info.classStr or ""
        if color and classText ~= "" then
            classText = ("|cff%02x%02x%02x%s|r"):format(r * 255, g * 255, b * 255, classText)
        end
        local parts = { LEVEL or "Level", tostring(info.level or "?") }
        if info.raceStr and info.raceStr ~= "" then parts[#parts + 1] = info.raceStr end
        if classText ~= "" then parts[#parts + 1] = classText end
        t:AddLine(table.concat(parts, " "), 1, 1, 1)
        if info.area and info.area ~= "" then
            t:AddLine(info.area, 0.75, 0.75, 0.75)
        end
    end, info.fullName)
end

------------------------------------------------------------------------
-- Keeping Blizzard's Who list shut while we ask (see LFGForever)
------------------------------------------------------------------------
local hushed
local function Hush()
    local list = _G.LFGWhoListFrame
    if list and not list:IsVisible() and list:IsEventRegistered(WHO_EVENT) then
        list:UnregisterEvent(WHO_EVENT)
        hushed = list
    end
end
local function Unhush()
    if hushed then
        hushed:RegisterEvent(WHO_EVENT)
        hushed = nil
    end
    local list = _G.LFGWhoListFrame
    if not (list and list:IsVisible()) then
        pcall(C_FriendList.SetWhoToUi, false)
    end
end

------------------------------------------------------------------------
-- The question
------------------------------------------------------------------------
local question         -- { name, key, mode = "game"|"own", lines = {}, total, retried, timer }
local ownSending = false
local gameWhoTime      -- GetTime() of the last /who the game sent itself
local suppressKey, suppressUntil

local function WhoDisabled()
    return C_GameRules and C_GameRules.IsGameRuleActive and Enum.GameRule
        and Enum.GameRule.IngameWhoListDisabled
        and C_GameRules.IsGameRuleActive(Enum.GameRule.IngameWhoListDisabled)
end

local function Finish(q)
    if question ~= q then return end
    question = nil
    if q.timer then q.timer:Cancel() end
    if q.hushed then C_Timer.After(0, Unhush) end
end

-- Another /who (an addon's, or typed) went out just before ours: the game takes
-- only one every few seconds, and the answer we got may be the other's. Ask once
-- more a little later. Returns true when that is going to happen.
local SendOwn
local function AskAgain(q)
    if q.mode ~= "own" or q.again or not gameWhoTime or gameWhoTime == q.gameWho
        or q.sentAt - gameWhoTime > 6 then return false end
    q.again, q.waiting = true, true
    if q.timer then q.timer:Cancel() end
    C_Timer.After(5.5, function()
        if question == q then SendOwn(q) end
    end)
    return true
end

local function StartTimer(q)
    if q.timer then q.timer:Cancel() end
    q.timer = C_Timer.NewTimer(ANSWER_SECONDS, function()
        if question == q and not AskAgain(q) then
            ShowNotFound(q.name, "No answer from /who.")
            Finish(q)
        end
    end)
end

-- Ask with `/who "Name"`, answer to the UI (WHO_LIST_UPDATE)
function SendOwn(q)
    q.mode = "own"
    q.hushed = true
    q.sentAt, q.waiting = GetTime(), false
    Hush()
    pcall(C_FriendList.SetWhoToUi, true)
    ownSending = true
    local origin = Enum.SocialWhoOrigin and (Enum.SocialWhoOrigin.Social or Enum.SocialWhoOrigin.Chat)
    local ok = pcall(C_FriendList.SendWho, '"' .. q.name .. '"', origin)
    ownSending = false
    StartTimer(q)
    return ok
end

local function Ask(name, gameSent)
    local short = ShortName(name)
    if not short then return end
    if WhoDisabled() then
        ShowNotFound(short, "/who is switched off here.")
        return
    end
    if question then Finish(question) end
    local q = { name = short, key = short:lower(), lines = {} }
    question = q
    suppressKey, suppressUntil = q.key, GetTime() + ANSWER_SECONDS
    ShowLooking(short)
    if gameSent then
        q.mode = "game"
        q.gameWho = gameWhoTime -- the click's own /who
        StartTimer(q)
    else
        SendOwn(q)
    end
end
ns.Ask = Ask

-- Read what has come back for the question
local function Resolve(q, fromList)
    if question ~= q then return end
    local info = FindInList(q.key)
    if not info then
        for _, line in ipairs(q.lines) do
            local parsed = ParseLine(line)
            if parsed and Key(parsed.fullName) == q.key then info = parsed break end
        end
    end
    if info then
        ShowResult(info)
        Finish(q)
        return
    end
    if fromList or q.total then
        -- the game's own query missed: try the quoted name once
        if q.mode == "game" and not q.retried then
            q.retried = true
            q.lines, q.total = {}, nil
            SendOwn(q)
            return
        end
        if q.waiting or AskAgain(q) then return end
        ShowNotFound(q.name)
        Finish(q)
    end
end

------------------------------------------------------------------------
-- Catching the click on a name
------------------------------------------------------------------------
-- A plain click: the game has already opened a whisper to the player (we only
-- hook after it). Depending on clickMode the window opens too ("both"), or
-- instead ("window": that whisper box is closed again; the window's Whisper
-- button does the same), or not at all ("whisper"). A shift-click is the
-- game's /who, shown in the window too.
hooksecurefunc(C_FriendList, "SendWho", function()
    if not ownSending then gameWhoTime = GetTime() end
end)

-- The chat box being typed in, or nil
function ns.ActiveEditBox()
    if ChatFrameUtil and ChatFrameUtil.GetActiveWindow then
        local ok, eb = pcall(ChatFrameUtil.GetActiveWindow)
        if ok and eb then return eb end
    end
    local eb = ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()
    if eb then return eb end
    for i = 1, NUM_CHAT_WINDOWS or 10 do
        eb = _G["ChatFrame" .. i .. "EditBox"]
        if eb and eb:HasFocus() then return eb end
    end
    return nil
end
local ActiveEditBox = ns.ActiveEditBox

local function TellTarget(eb)
    if eb.GetTellTarget then
        local ok, v = pcall(eb.GetTellTarget, eb)
        if ok and v then return v end
    end
    return eb.GetAttribute and eb:GetAttribute("tellTarget")
end
ns.TellTarget = TellTarget

local function Trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Is this chat box a fresh whisper to the player (key = lower-case name)?
-- A name with a space ("Firstname Surname") can come out of the game's
-- "/w Name" parsing as target "Firstname" with "Surname" left in the text.
local function FreshWhisperTo(eb, key)
    local text = Trim((eb:GetText() or ""):lower())
    local rest = text:match("^/[%a]+%s*(.*)$")
    if rest then -- "/w Name " not parsed yet
        return rest == "" or key:find(rest, 1, true) == 1
    end
    local chatType = eb.GetAttribute and eb:GetAttribute("chatType")
    if chatType and chatType ~= "WHISPER" then return false end
    local target = TellTarget(eb)
    if type(target) ~= "string" or target == "" then return false end
    if key:find(Key(target) or "", 1, true) ~= 1 then return false end
    return text == "" or key:find(text, 1, true) ~= nil
end

local function CloseWhisperBox(eb)
    eb:SetText("")
    local escape = eb:GetScript("OnEscapePressed")
    if escape then
        pcall(escape, eb)
    else
        eb:ClearFocus()
    end
end

-- Close the whisper box the plain click opened for this player: now, and a
-- frame later in case the game opens it after us.
local function CloseWhisperTo(key)
    local function try()
        local eb = ActiveEditBox()
        if eb and FreshWhisperTo(eb, key) then CloseWhisperBox(eb) end
    end
    try()
    C_Timer.After(0, try)
end

local function OnLinkClick(link, button)
    if type(link) ~= "string" or button == "RightButton" or not db then return end
    local name = link:match("^player:([^:]+)") or link:match("^playerGM:([^:]+)")
    if not name then return end
    local gameSent
    if IsShiftKeyDown() and not IsControlKeyDown() and not IsAltKeyDown() then
        if ActiveEditBox() then return end -- shift-click put the name into the chat box
        gameSent = gameWhoTime == GetTime()
    elseif not IsModifierKeyDown() and db.clickMode ~= "whisper" then
        if db.clickMode == "window" then CloseWhisperTo(Key(name)) end
        gameSent = false
    else
        return
    end
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    anchorX, anchorY = x / scale, y / scale
    Ask(name, gameSent)
end

if type(SetItemRef) == "function" then
    hooksecurefunc("SetItemRef", function(link, _, button) OnLinkClick(link, button) end)
else
    for i = 1, NUM_CHAT_WINDOWS or 10 do
        local cf = _G["ChatFrame" .. i]
        if cf then
            cf:HookScript("OnHyperlinkClick", function(_, link, _, button) OnLinkClick(link, button) end)
        end
    end
end

-- Optionally keep the /who lines of our lookup out of chat
local function ChatFilter(_, _, msg)
    if not (db and db.hideChat and suppressKey and GetTime() < (suppressUntil or 0)) then return false end
    if type(msg) ~= "string" then return false end
    local parsed = ParseLine(msg)
    if parsed and Key(parsed.fullName) == suppressKey then return true end
    if msg:match(PAT_TOTAL) then return true end
    return false
end

------------------------------------------------------------------------
-- Settings, slash command
------------------------------------------------------------------------
ns.CLICK_MODES = {
    { value = "window", label = "Open the window (no whisper)",
      tip = "The window's Whisper button starts the whisper when you want one." },
    { value = "both", label = "Open the window and start a whisper" },
    { value = "whisper", label = "Only start a whisper (shift-click opens the window)" },
}

ns.OPTIONS = {
    { key = "atCursor", label = "Open the window at the mouse cursor",
      tip = "Off: it opens where it was last (drag it where you want it)." },
    { key = "hideChat", label = "Hide the /who answer from chat",
      tip = "The /who lines of a lookup don't show in chat; the window has it all." },
}

function ns.Get(key) return db[key] end
function ns.Set(key, value) db[key] = value end

function ns.OpenSettings()
    if ns.category then Settings.OpenToCategory(ns.category:GetID()) end
end

SLASH_WHOTIPFOREVER1 = "/whotip"
SlashCmdList.WHOTIPFOREVER = function(msg)
    msg = (msg or ""):match("^%s*(.-)%s*$")
    local lower = msg:lower()
    if lower == "" or lower == "anchor" then
        db.atCursor = not db.atCursor
        Print("window opens at: " .. (db.atCursor and "the cursor" or "where it was last"))
    elseif lower == "click" then
        local order = { window = "both", both = "whisper", whisper = "window" }
        db.clickMode = order[db.clickMode] or "window"
        for _, m in ipairs(ns.CLICK_MODES) do
            if m.value == db.clickMode then Print("click on a name: " .. m.label:lower()) end
        end
    elseif lower == "reset" then
        db.pos = nil
        tip:Hide()
        db.pos = nil -- OnHide saved it again
        Print("window position reset.")
    elseif lower == "options" or lower == "config" then
        ns.OpenSettings()
    elseif lower == "help" then
        Print("click a name in chat. /whotip (toggle cursor/last position), /whotip click, /whotip reset, /whotip <name>, /whotip options")
    else
        local x, y = GetCursorPosition()
        local scale = UIParent:GetEffectiveScale()
        anchorX, anchorY = x / scale, y / scale
        Ask(msg, false)
    end
end

function WhoTipForever_OnAddonCompartmentClick()
    ns.OpenSettings()
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent(WHO_EVENT)
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        WhoTipForeverDB = WhoTipForeverDB or {}
        db = WhoTipForeverDB
        -- settings of earlier versions
        if db.click == false and db.clickMode == nil then db.clickMode = "whisper" end
        db.click, db.cursor, db.duration = nil, nil, nil
        for k, v in pairs(DEFAULTS) do
            if db[k] == nil then db[k] = v end
        end
        local addFilter = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
            or ChatFrame_AddMessageEventFilter
        if addFilter then addFilter("CHAT_MSG_SYSTEM", ChatFilter) end
        if ns.CreateOptions then ns.CreateOptions() end
        self:UnregisterEvent("ADDON_LOADED")
        return
    end
    local q = question
    if not q then return end
    if event == WHO_EVENT then
        Resolve(q, true)
    elseif event == "CHAT_MSG_SYSTEM" and q.mode == "game" then
        local msg = Readable(arg1)
        if type(msg) ~= "string" then return end
        if ParseLine(msg) then
            q.lines[#q.lines + 1] = msg
        elseif msg:match(PAT_TOTAL) then
            q.total = true
        else
            return
        end
        C_Timer.After(0, function() Resolve(q, false) end)
    end
end)
