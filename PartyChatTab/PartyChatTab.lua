-- Party Chat Tab: while you're in a group, a chat tab that shows only group
-- chat (party, raid, instance) and loot. It opens when you join a group, comes
-- to the front with Enter set to party chat, and (optionally) stays after you leave.
--
-- /partytab           open the settings page (Options.lua)
-- /partytab money     toggle gold drops in the tab
-- /partytab raid      toggle also opening it in raids
-- /partytab keep      toggle keeping the tab after leaving the group
-- /partytab switch    toggle switching to the tab + group chat on join
-- /partytab instance  toggle using /instance chat in instance groups (default off)
-- /partytab name X    rename the tab (default "Party")
-- /partytab leave X   on leaving the group, switch to chat tab X (default "General");
--                     "last" = the tab you were on before; /partytab leave alone turns it off

local ADDON_NAME, ns = ...

local GROUP_CHAT = {
    "PARTY", "PARTY_LEADER",
    "RAID", "RAID_LEADER", "RAID_WARNING",
    "INSTANCE_CHAT", "INSTANCE_CHAT_LEADER",
}
local LOOT = { "LOOT" }
local MONEY = { "MONEY" }

local db

-- The chat API moved between client versions: use whichever form exists
local function AddGroup(frame, group)
    if ChatFrame_AddMessageGroup then ChatFrame_AddMessageGroup(frame, group)
    elseif frame.AddMessageGroup then frame:AddMessageGroup(group) end
end

local function ClearGroupsAndChannels(frame)
    if ChatFrame_RemoveAllMessageGroups then ChatFrame_RemoveAllMessageGroups(frame)
    elseif frame.RemoveAllMessageGroups then frame:RemoveAllMessageGroups()
    elseif frame.messageTypeList then
        for _, group in pairs(CopyTable(frame.messageTypeList)) do
            if ChatFrame_RemoveMessageGroup then ChatFrame_RemoveMessageGroup(frame, group)
            elseif frame.RemoveMessageGroup then frame:RemoveMessageGroup(group) end
        end
    end
    if ChatFrame_RemoveAllChannels then ChatFrame_RemoveAllChannels(frame)
    elseif frame.RemoveAllChannels then frame:RemoveAllChannels() end
end

local function WindowInfo(i)
    if FCF_GetChatWindowInfo then return FCF_GetChatWindowInfo(i) end
    return GetChatWindowInfo(i)
end

-- Our tab, if it is open (chat windows are remembered across sessions)
local function FindTab()
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        local name, _, _, _, _, _, shown, _, docked = WindowInfo(i)
        local frame = _G["ChatFrame" .. i]
        if name == db.name and frame and (shown or docked or frame.isDocked) then
            return frame
        end
    end
end

local function Configure(frame)
    ClearGroupsAndChannels(frame)
    for _, group in ipairs(GROUP_CHAT) do AddGroup(frame, group) end
    for _, group in ipairs(LOOT) do AddGroup(frame, group) end
    if db.money then
        for _, group in ipairs(MONEY) do AddGroup(frame, group) end
    end
end

local function Open()
    local frame = FindTab()
    if not frame then
        frame = FCF_OpenNewWindow(db.name)
        frame = frame or FindTab()
        if not frame then return end -- all chat windows in use: the client says so itself
    end
    Configure(frame)
end

local function Close()
    local frame = FindTab()
    -- never close the main chat window, whatever it's called
    if frame and frame ~= DEFAULT_CHAT_FRAME and frame ~= ChatFrame1 then
        FCF_Close(frame)
    end
end

local function WantTab()
    if not IsInGroup() then return false end
    if IsInRaid() and not db.raid then return false end
    return true
end

-- The chat type to switch to on join (instance chat only if enabled)
local function GroupChatType()
    if db.instance and LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE)
        and not IsInGroup(LE_PARTY_CATEGORY_HOME) then
        return "INSTANCE_CHAT"
    end
    if IsInRaid() then return "RAID" end
    return "PARTY"
end

local function EditBoxOf(frame)
    if not frame then return end
    return frame.editBox or _G[(frame:GetName() or "") .. "EditBox"]
end

local function SetChatType(editBox, chatType)
    if not editBox then return end
    editBox:SetAttribute("chatType", chatType)
    if editBox:IsShown() and ChatEdit_UpdateHeader then ChatEdit_UpdateHeader(editBox) end
end

-- Bring our tab to the front and make Enter talk to the group
local function SwitchToGroup()
    local frame = FindTab()
    if frame then
        if frame.isDocked and FCF_SelectDockFrame then
            FCF_SelectDockFrame(frame)
        elseif not frame:IsShown() then
            frame:Show()
        end
    end
    local chatType = GroupChatType()
    SetChatType(EditBoxOf(frame), chatType)
    SetChatType(EditBoxOf(DEFAULT_CHAT_FRAME), chatType)
end

-- Names of the open chat tabs, in window order (for the leave-tab picker)
function ns.TabNames()
    local names = {}
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        local name, _, _, _, _, _, shown, _, docked = WindowInfo(i)
        local frame = _G["ChatFrame" .. i]
        if name and name ~= "" and frame and (shown or docked or frame.isDocked) then
            names[#names + 1] = name
        end
    end
    return names
end

local function FindTabByName(tabName)
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        local name, _, _, _, _, _, shown, _, docked = WindowInfo(i)
        local frame = _G["ChatFrame" .. i]
        if name == tabName and frame and (shown or docked or frame.isDocked) then
            return frame
        end
    end
end

local GROUP_TYPES = {
    PARTY = true, RAID = true, RAID_WARNING = true, INSTANCE_CHAT = true,
}

-- After leaving: bring the chosen tab to the front and stop Enter talking to
-- a group that no longer exists
-- leaveTab value meaning "the tab you were on before the Party tab"
ns.LAST = "@last"

-- The last docked tab you had in front that isn't ours
local lastTab

local function SelectedDockFrame()
    local dock = GENERAL_CHAT_DOCK
    if dock and FCFDock_GetSelectedWindow then return FCFDock_GetSelectedWindow(dock) end
    return SELECTED_DOCK_FRAME
end

local function Remember(frame)
    if frame and frame ~= FindTab() then lastTab = frame end
end

-- Every way of selecting a docked tab ends up in one of these
if FCFDock_SelectWindow then
    hooksecurefunc("FCFDock_SelectWindow", function(_, frame) if db then Remember(frame) end end)
elseif FCF_SelectDockFrame then
    hooksecurefunc("FCF_SelectDockFrame", function(frame) if db then Remember(frame) end end)
end

local function LastTabFrame()
    if lastTab and lastTab ~= FindTab() and (lastTab:IsShown() or lastTab.isDocked) then
        return lastTab
    end
end

local function SwitchAway()
    local frame
    if db.leaveTab == ns.LAST then frame = LastTabFrame()
    else frame = FindTabByName(db.leaveTab) end
    frame = frame or DEFAULT_CHAT_FRAME
    if frame.isDocked and FCF_SelectDockFrame then
        FCF_SelectDockFrame(frame)
    elseif not frame:IsShown() then
        frame:Show()
    end
    for _, f in ipairs({ frame, DEFAULT_CHAT_FRAME }) do
        local editBox = EditBoxOf(f)
        if editBox and GROUP_TYPES[editBox:GetAttribute("chatType")] then
            SetChatType(editBox, "SAY")
        end
    end
end

local wasGrouped = false
local wasInGroup = false

local function Update()
    local grouped = WantTab()
    if grouped then
        -- note the tab in front before opening ours (opening can select it)
        local before = not wasGrouped and SelectedDockFrame()
        Open()
        if before then Remember(before) end
        if not wasGrouped and db.switch then SwitchToGroup() end
    elseif not db.keep then
        Close()
    end
    wasGrouped = grouped
    local inGroup = IsInGroup()
    if wasInGroup and not inGroup and db.leaveTab ~= "" then SwitchAway() end
    wasInGroup = inGroup
end

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffParty Chat Tab:|r " .. msg)
end

local function OnOff(v) return v and "|cff00ff00on|r" or "|cffff5555off|r" end

-- Settings shared by the slash command and the options panel (Options.lua)
ns.OPTIONS = {
    { key = "switch",   label = "Switch to the tab when you join a group",
      tip = "Brings the tab to the front and sets Enter to party chat (raid chat in a raid)." },
    { key = "keep",     label = "Keep the tab after leaving the group",
      tip = "Off: the tab closes when you leave the group." },
    { key = "raid",     label = "Also open it in raids" },
    { key = "money",    label = "Show gold drops in the tab" },
    { key = "instance", label = "Use instance chat in instance groups",
      tip = "Dungeon finder groups: Enter talks in /instance instead of /party." },
}

function ns.Get(key) return db[key] end

function ns.Set(key, value)
    db[key] = value
    if key == "money" then
        local frame = FindTab()
        if frame then Configure(frame) end
    elseif key == "raid" or key == "keep" then
        Update()
    end
end

function ns.Rename(name)
    name = name and name:match("^%s*(.-)%s*$") or ""
    if name == "" or name == db.name then return end
    Close()
    db.name = name
    Update()
end

function ns.OpenSettings()
    if ns.category then Settings.OpenToCategory(ns.category:GetID()) end
end

SLASH_PARTYCHATTAB1 = "/partytab"
SlashCmdList.PARTYCHATTAB = function(msg)
    local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    cmd = cmd:lower()
    for _, opt in ipairs(ns.OPTIONS) do
        if cmd == opt.key then
            ns.Set(opt.key, not db[opt.key])
            Print(opt.label:lower() .. ": " .. OnOff(db[opt.key]))
            return
        end
    end
    if cmd == "name" and rest ~= "" then
        ns.Rename(rest)
        Print("tab name is now \"" .. db.name .. "\"")
    elseif cmd == "leave" then
        if rest:lower() == "last" then rest = ns.LAST end
        db.leaveTab = rest
        if rest == "" then
            Print("switch tab on leaving the group: " .. OnOff(false))
        elseif rest == ns.LAST then
            Print("on leaving the group, switch back to the tab you were on before")
        else
            Print("on leaving the group, switch to \"" .. rest .. "\"")
        end
    elseif cmd == "" then
        ns.OpenSettings()
    else
        Print("/partytab (settings) | switch | keep | raid | money | instance | name <tab name> | leave [tab name]")
    end
end

function PartyChatTab_OnAddonCompartmentClick()
    ns.OpenSettings()
end

local pending = false
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        PartyChatTabDB = PartyChatTabDB or {}
        db = PartyChatTabDB
        if db.money == nil then db.money = true end
        if db.raid == nil then db.raid = true end
        if db.keep == nil then db.keep = true end
        if db.switch == nil then db.switch = true end
        if db.instance == nil then db.instance = false end
        db.name = db.name or "Party"
        db.leaveTab = db.leaveTab or "General"
        ns.CreateOptions()
        self:UnregisterEvent("ADDON_LOADED")
        return
    end
    if not db then return end
    -- GROUP_ROSTER_UPDATE comes in bursts, and chat windows are restored a
    -- moment after login: handle it once, shortly after
    if pending then return end
    pending = true
    C_Timer.After(1, function()
        pending = false
        Update()
    end)
end)
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
