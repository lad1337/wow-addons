-- Details Group Reset: the Details! damage meter only starts over when you
-- join a group, and its windows show everything since then.
--
-- Why this is needed on this client: Details reads each fight from the game's
-- built-in damage meter and then wipes that meter, so the meter's own "Overall"
-- only ever holds the last fight. Details' *own* Overall Data does add the
-- fights up, so after each fight we put the windows back on it.
--
-- /detailsreset          open the settings page (Options.lua)
-- /detailsreset now      reset Details right away
-- /detailsreset join     toggle resetting when you join a group
-- /detailsreset overall  toggle going back to Overall Data after each fight
-- /detailsreset keep     toggle stopping Details' own resets (new dungeon, raid boss, battleground)
-- /detailsreset quiet    toggle the chat message on reset

local ADDON_NAME, ns = ...

local db

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffDetails Group Reset:|r " .. msg)
end

local function OnOff(v) return v and "|cff00ff00on|r" or "|cffff5555off|r" end

local function DetailsReady()
    return Details and Details.ResetSegmentData and Details.GetAllInstances and Details.tabela_instancias
end

-- Put every open Details window on Details' own Overall Data
local function ShowOverall()
    if not db.overall or not DetailsReady() or InCombatLockdown() then return end
    local OVERALL = DETAILS_SEGMENTID_OVERALL or -1
    for _, instance in ipairs(Details:GetAllInstances()) do
        pcall(function()
            if not instance:IsEnabled() then return end
            -- source 0 = Details' own data (Details222.Apocalypse.TypeDetails, not a global)
            local onDetails = not instance.GetApocalypseSourceType
                or instance:GetApocalypseSourceType() == 0
            if onDetails and instance:GetSegmentId() == OVERALL then return end
            -- same steps Details uses itself to show overall after a dungeon
            instance:SetSegmentId(OVERALL)
            instance:RefreshCombat()
            Details:UpdateCombatObjectInUse(instance)
            Details:RefreshMainWindow(instance, true)
        end)
    end
end

-- Reset all Details data (segments and overall). Waits for the fight to end.
local resetPending = false
local function Reset(reason)
    if not DetailsReady() then return end
    if InCombatLockdown() or UnitAffectingCombat("player") then
        resetPending = reason or true
        return
    end
    resetPending = false
    local ok, err = pcall(Details.ResetSegmentData, Details)
    if not ok then
        Print("reset failed: " .. tostring(err))
        return
    end
    if db.announce and reason then Print(reason) end
    C_Timer.After(0.5, ShowOverall)
end
ns.Reset = Reset

------------------------------------------------------------------------
-- Details' own automatic resets
------------------------------------------------------------------------

-- Details settings that wipe the overall data on their own, and the value
-- that turns each one off. The user's values are kept in db.saved and put
-- back when "keep" is switched off.
local DETAILS_RESETS = {
    overall_clear_newboss = false,      -- new raid boss
    overall_clear_newchallenge = false, -- new mythic+ run
    overall_clear_pvp = false,          -- entering a battleground/arena
    segments_auto_erase = 1,            -- "erase data" on entering a new instance: manually
}

local function ApplyKeep()
    if not DetailsReady() then return end
    if db.keep then
        db.saved = db.saved or {}
        for key, off in pairs(DETAILS_RESETS) do
            if db.saved[key] == nil then db.saved[key] = Details[key] end
            Details[key] = off
        end
    elseif db.saved then
        for key in pairs(DETAILS_RESETS) do
            if db.saved[key] ~= nil then Details[key] = db.saved[key] end
        end
        db.saved = nil
    end
end

-- Entering a different dungeon/raid always wipes Details' overall data
-- (Details:CheckForAutoErase), whatever its settings say. While "keep" is on,
-- let that function run but skip the overall wipe.
local function HookAutoErase()
    if not Details or type(Details.CheckForAutoErase) ~= "function" or ns.autoEraseHooked then return end
    ns.autoEraseHooked = true
    local original = Details.CheckForAutoErase
    Details.CheckForAutoErase = function(self, ...)
        local history = Details.tabela_historico
        if not (db and db.keep and history) then
            return original(self, ...)
        end
        local own = rawget(history, "ResetOverallData")
        history.ResetOverallData = function() end
        local ok, err = pcall(original, self, ...)
        history.ResetOverallData = own -- nil again: back to the class method
        if not ok then geterrorhandler()(err) end
    end
end

------------------------------------------------------------------------
-- Settings shared by the slash command and the options panel (Options.lua)
------------------------------------------------------------------------

ns.OPTIONS = {
    { key = "join",     cmd = "join",    label = "Reset Details when you join a group",
      tip = "Clears all Details segments and the overall data when you go from solo to a group." },
    { key = "overall",  cmd = "overall", label = "Show Overall Data after each fight",
      tip = "Details shows the live fight while you're in combat; afterwards the windows go back to "
        .. "Overall Data, which adds up every fight since the last reset." },
    { key = "keep",     cmd = "keep",    label = "Keep Overall Data until you join a group",
      tip = "Stops Details' own resets of the overall data: entering a new dungeon or raid, a new raid "
        .. "boss, a battleground. Switching this off puts your Details settings back." },
    { key = "announce", cmd = "quiet",   label = "Say so in chat when Details is reset" },
}

function ns.Get(key) return db[key] end

function ns.Set(key, value)
    db[key] = value
    if key == "keep" then ApplyKeep()
    elseif key == "overall" and value then ShowOverall() end
end

function ns.OpenSettings()
    if ns.category then Settings.OpenToCategory(ns.category:GetID()) end
end

SLASH_DETAILSGROUPRESET1 = "/detailsreset"
SlashCmdList.DETAILSGROUPRESET = function(msg)
    local cmd = (msg or ""):match("^%s*(%S*)"):lower()
    for _, opt in ipairs(ns.OPTIONS) do
        if cmd == opt.cmd then
            ns.Set(opt.key, not db[opt.key])
            Print(opt.label:lower() .. ": " .. OnOff(db[opt.key]))
            return
        end
    end
    if cmd == "now" then
        Reset("Details data reset.")
    elseif cmd == "" then
        ns.OpenSettings()
    else
        Print("/detailsreset (settings) | now | join | overall | keep | quiet")
    end
end

function DetailsGroupReset_OnAddonCompartmentClick()
    ns.OpenSettings()
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------

local wasInGroup -- nil until the first check after login/reload

local function CheckGroup()
    local inGroup = IsInGroup()
    -- after login or /reload just note where we are: being in a group
    -- already is not "joining" one
    if wasInGroup == false and inGroup and db.join then
        Reset("you joined a group – Details data reset.")
    end
    wasInGroup = inGroup
end

local function OnDetailsCombatEnd()
    -- Details is still filing the fight away; switch a moment later
    C_Timer.After(1, ShowOverall)
end

local pending = false
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        DetailsGroupResetDB = DetailsGroupResetDB or {}
        db = DetailsGroupResetDB
        if db.join == nil then db.join = true end
        if db.overall == nil then db.overall = true end
        if db.keep == nil then db.keep = true end
        if db.announce == nil then db.announce = true end
        HookAutoErase()
        ns.CreateOptions()
        self:UnregisterEvent("ADDON_LOADED")
        return
    end
    if not db then return end

    if event == "PLAYER_ENTERING_WORLD" then
        -- Details loads its saved settings on login: apply ours after it
        C_Timer.After(3, function()
            HookAutoErase()
            ApplyKeep()
            if Details and Details.CreateEventListener and not ns.listener then
                ns.listener = Details:CreateEventListener()
                ns.listener:RegisterEvent("COMBAT_PLAYER_LEAVE", OnDetailsCombatEnd)
            end
            ShowOverall()
        end)
    elseif event == "PLAYER_REGEN_ENABLED" then
        if resetPending then
            local reason = resetPending ~= true and resetPending or nil
            C_Timer.After(1, function() Reset(reason) end)
        end
        return
    end

    -- GROUP_ROSTER_UPDATE comes in bursts: handle it once, shortly after
    if pending then return end
    pending = true
    C_Timer.After(1, function()
        pending = false
        CheckGroup()
    end)
end)
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
