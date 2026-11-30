-- Questie Smart Tracker: keeps Questie (its database, map pins, party sync,
-- tracker frame) and only changes what its tracker lists, and in what order.
--
-- The tracker is split into sections you define (options page: /smarttracker).
-- Each quest goes into the FIRST section, top to bottom, whose rules it
-- matches. A quest no section takes is hidden. Each section has its own sort
-- order and can split itself up by zone.
--
-- Nothing in Questie's saved tracking is changed: switch it off and you get
-- Questie's normal list back.

local ADDON_NAME, ns = ...

ns.STATUS = {
    { "any", "Any" },
    { "done", "Finished (turn in)" },
    { "notdone", "Not finished" },
    { "failed", "Failed" },
}
ns.WHERE = {
    { "any", "Anywhere" },
    { "here", "My zone or nearby" },
    { "elsewhere", "Somewhere else" },
}
ns.SORTS = {
    { "distance", "Distance" },
    { "zone", "Zone, then distance" },
    { "level", "Level" },
    { "name", "Name" },
}

function ns.DefaultSections()
    return {
        { name = "Turn in", on = true, status = "done", where = "any", sort = "distance" },
        { name = "{zone}", on = true, status = "notdone", where = "here", sort = "distance" },
        { name = "Other zones", on = true, status = "notdone", where = "elsewhere", sort = "zone", fold = true },
        { name = "Failed", on = true, status = "failed", where = "any", sort = "distance" },
    }
end

function ns.NewSection()
    return { name = "New section", on = true, status = "any", where = "any", sort = "distance" }
end

local db
local TrackerUtils, TrackerData, DistanceUtils, ZoneDB, QuestieTracker

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff40c0ffSmart Tracker:|r " .. msg)
end
ns.Print = Print

---------------------------------------------------------------------------
-- Where things are
---------------------------------------------------------------------------

-- The zone a map belongs to (walks up from caves, buildings, sub-zones)
local function ZoneMap(uiMapId)
    local id = uiMapId
    local info = id and C_Map.GetMapInfo(id)
    while info and info.mapType and info.mapType > 3 and info.parentMapID and info.parentMapID ~= 0 do
        id = info.parentMapID
        info = C_Map.GetMapInfo(id)
    end
    if info then return id, info.name end
end

local function PlayerZone()
    return ZoneMap(C_Map.GetBestMapForUnit("player"))
end
ns.PlayerZone = PlayerZone

local function AreaZone(areaId)
    if type(areaId) ~= "number" or areaId <= 0 then return end
    local ok, uiMapId = pcall(ZoneDB.GetUiMapIdByAreaId, ZoneDB, areaId)
    if ok and uiMapId then return ZoneMap(uiMapId) end
end

---------------------------------------------------------------------------
-- Rules
---------------------------------------------------------------------------

-- Everything the rules and sorting look at, for one quest
local function Describe(questId, quest, here)
    local complete = quest:IsComplete()
    local status
    if complete == -1 then
        status = "failed"
    elseif complete == 1 or quest.isComplete == true then
        status = "done"
    else
        status = "notdone"
    end
    -- Where you have to go next: the nearest unfinished objective, or the
    -- turn-in NPC once the quest is done. Quests whose objectives have no
    -- location (talk to / deliver to someone, scripted events...) go by their
    -- turn-in NPC too. Only with no location at all does the quest's own zone
    -- (where it was picked up) count.
    local function Valid(ok, area, dist)
        return ok and area and type(dist) == "number" and dist < 999999999
    end
    local ok, _, area, _, dist = pcall(DistanceUtils.GetNearestSpawnForQuest, quest)
    local target = "objective"
    if not Valid(ok, area, dist) and quest.Finisher then
        ok, _, area, _, dist = pcall(DistanceUtils.GetNearestFinisherOrStarter, quest.Finisher)
        target = "turn-in"
    end
    if not Valid(ok, area, dist) then
        area, dist, target = nil, nil, "quest zone"
    end
    if status == "done" and target == "objective" then target = "turn-in" end
    local zone, zoneName
    if area then zone, zoneName = AreaZone(area) end
    if not zone then zone, zoneName = AreaZone(quest.zoneOrSort) end
    return {
        id = questId,
        status = status,
        target = target,
        dist = dist,
        zone = zone,
        zoneName = zoneName or "Unknown zone",
        near = (here ~= nil and zone == here) or (dist ~= nil and dist <= db.radius),
        level = quest.level or 0,
        name = quest.name or "",
    }
end

local function Matches(sec, d)
    if not sec.on then return false end
    if sec.status ~= "any" and sec.status ~= d.status then return false end
    if sec.where == "here" and not d.near then return false end
    if sec.where == "elsewhere" and d.near then return false end
    if sec.text and sec.text ~= "" and not d.name:lower():find(sec.text:lower(), 1, true) then return false end
    return true
end

local function SectionFor(d)
    for i, sec in ipairs(db.sections) do
        if Matches(sec, d) then return i end
    end
end

function ns.HeaderName(sec, hereName)
    local name = sec.name ~= "" and sec.name or "Quests"
    return (name:gsub("{zone}", function() return hereName or "This zone" end))
end

-- Sorts and labels the given quests. quests: { [questId] = quest }
-- Returns the ordered list of descriptions (hidden quests left out) and how
-- many were hidden.
local function Arrange(quests)
    local here, hereName = PlayerZone()
    local list, hidden = {}, 0
    for questId, quest in pairs(quests) do
        local d = Describe(questId, quest, here)
        d.section = SectionFor(d)
        if d.section then list[#list + 1] = d else hidden = hidden + 1 end
    end

    -- for "zone" sorting: zones ordered by their nearest quest
    local zoneDist = {}
    for _, d in ipairs(list) do
        local key = d.section .. ":" .. d.zoneName
        if d.dist and (not zoneDist[key] or d.dist < zoneDist[key]) then zoneDist[key] = d.dist end
    end

    local function ByDistance(a, b)
        if a.dist and b.dist and a.dist ~= b.dist then return a.dist < b.dist end
        if a.dist and not b.dist then return true end
        if b.dist and not a.dist then return false end
        if a.level ~= b.level then return a.level < b.level end
        return a.id < b.id
    end
    table.sort(list, function(a, b)
        if a.section ~= b.section then return a.section < b.section end
        local sort = db.sections[a.section].sort
        if sort == "zone" then
            if a.zoneName ~= b.zoneName then
                local za, zb = zoneDist[a.section .. ":" .. a.zoneName], zoneDist[b.section .. ":" .. b.zoneName]
                if za and zb and za ~= zb then return za < zb end
                if za and not zb then return true end
                if zb and not za then return false end
                return a.zoneName < b.zoneName
            end
        elseif sort == "level" then
            if a.level ~= b.level then return a.level < b.level end
        elseif sort == "name" then
            if a.name ~= b.name then return a.name < b.name end
        end
        return ByDistance(a, b)
    end)

    for _, d in ipairs(list) do
        local sec = db.sections[d.section]
        d.header = ns.HeaderName(sec, hereName)
        if sec.zoneHeaders then d.header = d.header .. ": " .. d.zoneName end
        d.fold = sec.fold
    end
    return list, hidden
end

-- For the options page: quests per section right now
function ns.Preview()
    local counts, hidden = {}, 0
    if not (db and TrackerData and Questie and Questie.db) then return counts, hidden end
    local ok, quests = pcall(TrackerData.GetQuests)
    if not ok or type(quests) ~= "table" then return counts, hidden end
    local okArrange, list, h = pcall(Arrange, quests)
    if not okArrange then return counts, hidden end
    for _, d in ipairs(list) do counts[d.section] = (counts[d.section] or 0) + 1 end
    return counts, h
end

-- /qst why: what each quest is sorted by
function ns.Explain()
    local ok, quests = pcall(TrackerData.GetQuests)
    if not ok or type(quests) ~= "table" then return Print("Questie's tracker isn't ready yet.") end
    local list, hidden = Arrange(quests)
    for _, d in ipairs(list) do
        local dist = d.dist and (d.dist >= 500000 and "other continent" or string.format("%d yd", d.dist)) or "no location"
        Print(string.format("|cffffd100%s|r  [%s]  -> %s in %s, %s", d.name, d.header, d.target, d.zoneName, dist))
    end
    if hidden > 0 then Print(hidden .. " quest(s) match no section (hidden).") end
end

local function Regroup(sortedQuestIds, questDetails)
    if IsInInstance() and not db.inInstances then return end
    local quests = {}
    for _, questId in ipairs(sortedQuestIds) do
        local detail = questDetails[questId]
        if not (detail and detail.quest) then return end
        quests[questId] = detail.quest
    end
    local list = Arrange(quests)

    local order = {}
    local collapsed = Questie.db.char.collapsedZones
    db.foldApplied = db.foldApplied or {}
    for i, d in ipairs(list) do
        order[i] = d.id
        questDetails[d.id].zoneName = d.header
        -- "start folded": fold a header the first time it shows up
        if d.fold and collapsed and not db.foldApplied[d.header] then
            collapsed[d.header] = true
            db.foldApplied[d.header] = true
        end
    end
    return order
end

local function Hook()
    local original = TrackerUtils.GetSortedQuestIds
    TrackerUtils.GetSortedQuestIds = function(self, ...)
        local sortedQuestIds, questDetails = original(self, ...)
        if db.enabled and sortedQuestIds and questDetails then
            local ok, order = pcall(Regroup, sortedQuestIds, questDetails)
            if ok and order then return order, questDetails end
            if not ok and not ns.errorShown then
                ns.errorShown = true
                Print("couldn't sort the tracker, showing Questie's order: " .. tostring(order))
            end
        end
        return sortedQuestIds, questDetails
    end
end

---------------------------------------------------------------------------
-- Keeping it current
---------------------------------------------------------------------------

-- (Questie doesn't redraw its tracker in combat: do it once afterwards)
local pending = false
function ns.Refresh()
    if not (Questie and Questie.db and Questie.db.profile and Questie.db.profile.trackerEnabled) then return end
    if InCombatLockdown() then
        pending = true
        return
    end
    pending = false
    pcall(QuestieTracker.Update, QuestieTracker)
    if ns.OnRefresh then ns.OnRefresh() end
end

-- Re-sort after moving a bit
local lastX, lastY, lastZone
local function CheckMoved()
    if not db.enabled or (IsInInstance() and not db.inInstances) then return end
    local zone = PlayerZone()
    local moved = false
    local ok, y, x = pcall(UnitPosition, "player")
    if ok and x and y then
        local okDist, far = pcall(function()
            return not lastX or ((x - lastX) ^ 2 + (y - lastY) ^ 2) > db.step ^ 2
        end)
        moved = okDist and far
        if moved then lastX, lastY = x, y end
    end
    if zone ~= lastZone then
        lastZone = zone
        moved = true
    end
    if moved then ns.Refresh() end
end

---------------------------------------------------------------------------
-- Saved settings
---------------------------------------------------------------------------

local function Defaults()
    QuestieSmartTrackerDB = QuestieSmartTrackerDB or {}
    db = QuestieSmartTrackerDB
    ns.db = db
    if db.enabled == nil then db.enabled = true end
    db.radius = db.radius or 300
    db.step = db.step or 30
    if type(db.sections) ~= "table" or #db.sections == 0 then
        db.sections = ns.DefaultSections()
        -- 1.0 had a "turnin" switch: all finished quests in "Turn in" (now the default)
        db.allTurnIns = nil
    end
    for _, sec in ipairs(db.sections) do
        sec.status = sec.status or "any"
        sec.where = sec.where or "any"
        sec.sort = sec.sort or "distance"
        if sec.on == nil then sec.on = true end
    end
    db.folded = nil
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        Defaults()
        TrackerUtils = QuestieLoader:ImportModule("TrackerUtils")
        TrackerData = QuestieLoader:ImportModule("TrackerData")
        DistanceUtils = QuestieLoader:ImportModule("DistanceUtils")
        ZoneDB = QuestieLoader:ImportModule("ZoneDB")
        QuestieTracker = QuestieLoader:ImportModule("QuestieTracker")
        Hook()
        if ns.CreateOptions then ns.CreateOptions() end
        self:UnregisterEvent("ADDON_LOADED")
    elseif event == "PLAYER_ENTERING_WORLD" then
        C_Timer.After(3, function()
            lastZone = nil
            CheckMoved()
        end)
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pending then ns.Refresh() end
    else -- zone changes
        CheckMoved()
    end
end)
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
events:RegisterEvent("ZONE_CHANGED")
events:RegisterEvent("ZONE_CHANGED_INDOORS")

C_Timer.NewTicker(3, function()
    if db then CheckMoved() end
end)
