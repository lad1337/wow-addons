-- PvP Hide: hides the Questie tracker and other chosen frames during PvP combat only.
--
-- A fight counts as PvP when, while you are in combat:
--   * you are in a battleground or arena            (option: detectInstance), or
--   * your target or focus is an enemy player, or
--     an enemy player with a visible nameplate is targeting you (option: detectWorld).
-- Everything comes back as soon as you leave combat.
--
-- Protected frames (anything holding secure buttons, e.g. Questie's quest-item
-- buttons) can't be hidden once combat lockdown has started. They are hidden
-- outright when PvP is detected right at the start of combat
-- (PLAYER_REGEN_DISABLED fires just before lockdown); when detected mid-fight
-- they are made invisible (alpha 0) instead, and stay clickable.

local ADDON_NAME, ns = ...

-- Built-in things that can be hidden. frames() returns the frames that exist on
-- this client; entries with none are left out of the options panel.
ns.ITEMS = {
    { key = "questie", label = "Questie quest tracker", default = true,
      frames = function() return { _G.Questie_BaseFrame } end },
    { key = "objectives", label = "Blizzard quest / objective tracker",
      frames = function() return { _G.ObjectiveTrackerFrame or _G.WatchFrame or _G.QuestWatchFrame } end },
    { key = "minimap", label = "Minimap",
      frames = function() return { _G.MinimapCluster } end },
    { key = "chat", label = "Chat windows",
      frames = function()
          local list = { _G.GeneralDockManager, _G.ChatFrameMenuButton, _G.ChatFrameChannelButton,
              _G.QuickJoinToastButton, _G.ChatFrameToggleVoiceDeafenButton, _G.ChatFrameToggleVoiceMuteButton }
          for i = 1, (NUM_CHAT_WINDOWS or 10) do
              list[#list + 1] = _G["ChatFrame" .. i]
              list[#list + 1] = _G["ChatFrame" .. i .. "Tab"]
              list[#list + 1] = _G["ChatFrame" .. i .. "ButtonFrame"]
          end
          return list
      end },
    { key = "buffs", label = "Buffs and debuffs (top right)",
      frames = function() return { _G.BuffFrame, _G.DebuffFrame, _G.TemporaryEnchantFrame } end },
    -- Bartender4 moves the Blizzard bag and micro buttons into its own bars
    -- (BT4BarBagBar, BT4BarMicroMenu), so those have to be hidden as well
    { key = "bags", label = "Bag buttons (Blizzard or Bartender4)",
      frames = function()
          return { _G.BagsBar, _G.BT4BarBagBar,
              _G.MicroButtonAndBagsBar and _G.MicroButtonAndBagsBar.BagBarExpandToggle or nil }
      end },
    { key = "micromenu", label = "Micro menu (Blizzard or Bartender4)",
      frames = function()
          return { _G.MicroMenuContainer or _G.MicroButtonAndBagsBar, _G.BT4BarMicroMenu, _G.BT4BarQueueStatus }
      end },
}

local function Defaults()
    local db = QuestiePvPHideDB or {}
    QuestiePvPHideDB = db
    if db.detectInstance == nil then db.detectInstance = true end
    if db.detectWorld == nil then db.detectWorld = true end
    db.hide = db.hide or {}
    -- 1.1 had a single "micro menu and bag buttons" option
    if db.hide.bags == nil and db.hide.micromenu ~= nil then db.hide.bags = db.hide.micromenu end
    for _, item in ipairs(ns.ITEMS) do
        if db.hide[item.key] == nil then db.hide[item.key] = item.default or false end
    end
    db.custom = db.custom or ""
    return db
end

---------------------------------------------------------------------------
-- PvP detection
---------------------------------------------------------------------------

-- Unit API results can be secret values on this client; a boolean test on
-- one errors, so every check is wrapped and treated as "no" on failure.
local function Check(fn, ...)
    local ok, result = pcall(fn, ...)
    return ok and result == true
end

local function IsEnemyPlayer(unit)
    return Check(function()
        return (UnitExists(unit) and UnitIsPlayer(unit) and UnitCanAttack("player", unit)) and true or false
    end)
end

local function InPvPInstance()
    local _, instanceType = IsInInstance()
    return instanceType == "pvp" or instanceType == "arena"
end

local function EnemyPlayerTargetingMe()
    if not C_NamePlate or not C_NamePlate.GetNamePlates then return false end
    for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
        local unit = plate.namePlateUnitToken
        if unit and IsEnemyPlayer(unit) and Check(function()
            return UnitIsUnit(unit .. "target", "player") and true or false
        end) then
            return true
        end
    end
    return false
end

local function IsPvPFight()
    local db = QuestiePvPHideDB
    if db.detectInstance and InPvPInstance() then return true end
    if db.detectWorld then
        return IsEnemyPlayer("target") or IsEnemyPlayer("focus") or EnemyPlayerTargetingMe()
    end
    return false
end

---------------------------------------------------------------------------
-- Hiding and restoring frames
---------------------------------------------------------------------------

local active = false -- frames are suppressed right now
local state = {}     -- frame -> { alpha = previous alpha, hidden = we called Hide() }
local hooked = {}

local function CanHide(frame)
    return not InCombatLockdown() or not frame:IsProtected()
end

-- Every frame that should be hidden with the current settings
local function WantedFrames()
    local db, list, seen = QuestiePvPHideDB, {}, {}
    local function Add(frame, restore)
        if type(frame) == "table" and frame.SetAlpha and frame.Hide and not seen[frame] then
            seen[frame] = true
            list[#list + 1] = { frame = frame, restore = restore }
        end
    end
    for _, item in ipairs(ns.ITEMS) do
        if db.hide[item.key] then
            for _, frame in pairs(item.frames()) do Add(frame, item.restore) end
        end
    end
    for name in db.custom:gmatch("[%w_%.]+") do
        Add(_G[name])
    end
    return list
end

-- Questie decides itself whether its tracker should be visible again (empty
-- tracker, its own hide-in-instance option...)
local function ShowQuestie(frame)
    local loader = _G.QuestieLoader
    local ok, tracker = pcall(function() return loader and loader:ImportModule("QuestieTracker") end)
    if ok and tracker and tracker.Show then tracker:Show() else frame:Show() end
end
ns.ITEMS[1].restore = ShowQuestie

local function Suppress(frame, restore)
    if state[frame] then return end
    state[frame] = { alpha = frame:GetAlpha(), restore = restore }
    if not hooked[frame] then
        hooked[frame] = true
        -- Their own code may show them again mid-fight: keep them hidden
        frame:HookScript("OnShow", function(self)
            local s = state[self]
            if not s then return end
            self:SetAlpha(0)
            if CanHide(self) then
                self:Hide()
                s.hidden = true
            end
        end)
    end
    frame:SetAlpha(0)
    if frame:IsShown() and CanHide(frame) then
        frame:Hide()
        state[frame].hidden = true
    end
end

local function Restore(frame)
    local s = state[frame]
    if not s then return end
    -- Can't be shown during lockdown: leave it for the end of combat
    if s.hidden and InCombatLockdown() and frame:IsProtected() then return end
    state[frame] = nil
    frame:SetAlpha(s.alpha or 1)
    if s.hidden then
        if s.restore then s.restore(frame) else frame:Show() end
    end
end

local function SuppressAll()
    active = true
    for _, entry in ipairs(WantedFrames()) do Suppress(entry.frame, entry.restore) end
end

local function RestoreAll()
    active = false
    for frame in pairs(state) do Restore(frame) end
end

-- Settings changed (or a test): bring the hidden set in line with the options
function ns.Refresh()
    if not active then return end
    local wanted = {}
    for _, entry in ipairs(WantedFrames()) do wanted[entry.frame] = entry end
    for frame in pairs(state) do
        if not wanted[frame] then Restore(frame) end
    end
    for frame, entry in pairs(wanted) do Suppress(frame, entry.restore) end
end

---------------------------------------------------------------------------
-- Test from the options panel: hide for a few seconds out of combat
---------------------------------------------------------------------------

local inCombat = false
local testing = false

function ns.Test(seconds)
    if inCombat or active then return end
    testing = true
    SuppressAll()
    C_Timer.After(seconds, function()
        if testing and not inCombat then RestoreAll() end
        testing = false
    end)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        Defaults()
        ns.CreateOptions()
        self:UnregisterEvent("ADDON_LOADED")
    elseif event == "PLAYER_REGEN_DISABLED" then
        inCombat = true
        testing = false
        if active then RestoreAll() end
        if IsPvPFight() then SuppressAll() end
    elseif event == "PLAYER_REGEN_ENABLED" then
        inCombat = false
        RestoreAll()
    elseif inCombat and not active and IsPvPFight() then
        -- target/focus/nameplate changed mid-fight and it turned into PvP
        SuppressAll()
    end
end)
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterEvent("PLAYER_FOCUS_CHANGED")
events:RegisterEvent("NAME_PLATE_UNIT_ADDED")
events:RegisterEvent("UNIT_TARGET")
