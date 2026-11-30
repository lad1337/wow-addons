-- Combat Frames: slides the player / target / focus frames to a combat layout
-- when a fight starts, and back when it ends.
--
-- The unit frames are protected: addon code can't move them during combat
-- lockdown. So the move into the combat layout is done by a secure state
-- handler ([combat] macro condition), which is allowed to reposition them. The
-- slide itself is only cosmetic: a Translation animation that starts at the old
-- spot and ends on the new one, so the frame is already where it belongs if the
-- animation can't run. The move back happens after combat, from normal code.
--
-- Offsets are stored in UIParent units, relative to wherever the frame normally
-- sits (Edit Mode, MoveAny...), and are re-read right before each fight.

local ADDON_NAME, ns = ...

-- Parts of a frame that other addons gave their own scale (BetterBlizzFrames:
-- level circle, 1.4x names, 0.72x bar texts, rings, icons...) aren't carried
-- the right distance by the frame's Translation animation. They're found by
-- scanning the frame (see Parts), so whatever those addons are set to is used.

ns.FRAMES = {
    { key = "player", label = "Player frame", frame = function() return PlayerFrame end,
      dx = 200, dy = 120 },
    { key = "target", label = "Target frame", frame = function() return TargetFrame end,
      dx = -200, dy = 120 },
    { key = "focus", label = "Focus frame", frame = function() return FocusFrame end,
      dx = 0, dy = 0, off = true },
}

ns.SPEEDS = { { 0.2, "Fast" }, { 0.35, "Normal" }, { 0.6, "Slow" } }

local function Defaults()
    local db = CombatFramesDB or {}
    CombatFramesDB = db
    if db.enabled == nil then db.enabled = true end
    if db.animate == nil then db.animate = true end
    db.duration = db.duration or 0.35
    db.frames = db.frames or {}
    for _, info in ipairs(ns.FRAMES) do
        local f = db.frames[info.key] or {}
        if f.on == nil then f.on = not info.off end
        f.dx = f.dx or info.dx
        f.dy = f.dy or info.dy
        db.frames[info.key] = f
    end
    return db
end

---------------------------------------------------------------------------
-- Positions
---------------------------------------------------------------------------

local orig = {}      -- index -> { point, relativeTo, relativePoint, x, y } outside combat
ns.displaced = false -- frames are in the combat layout right now

-- UIParent units -> a frame's (or texture's) own units
local function ToFrameUnits(obj, dx, dy)
    local ok, scale = pcall(obj.GetEffectiveScale, obj)
    if not ok or not scale or scale == 0 then
        local parent = obj:GetParent()
        scale = (parent and parent:GetEffectiveScale() or 1) * ((obj.GetScale and obj:GetScale()) or 1)
    end
    local k = UIParent:GetEffectiveScale() / scale
    return dx * k, dy * k
end
ns.ToFrameUnits = ToFrameUnits

local function Active(i)
    local info = ns.FRAMES[i]
    return CombatFramesDB.enabled and CombatFramesDB.frames[info.key].on and info.frame() ~= nil
end

-- Read the normal anchor of every frame (only while they're in their normal spot)
local function Capture()
    if ns.displaced then return end
    for i, info in ipairs(ns.FRAMES) do
        local frame = info.frame()
        if frame and frame:GetNumPoints() > 0 then
            local p, rel, rp, x, y = frame:GetPoint(1)
            if type(rel) ~= "table" or not rel.IsObjectType or not rel:IsObjectType("Frame") then
                rel = UIParent
            end
            orig[i] = { p, rel, rp, x, y }
        else
            orig[i] = nil
        end
    end
end

-- A region's own scale, if it has one other than 1 (nil otherwise, also for
-- values the client keeps secret)
local function OwnScale(r)
    if not (r and r.GetScale and r.CreateAnimationGroup) then return end
    local ok, scale = pcall(r.GetScale, r)
    if not ok or type(scale) ~= "number" then return end
    if issecretvalue and issecretvalue(scale) then return end
    local okMath, differs = pcall(function() return math.abs(scale - 1) > 0.001 end)
    if okMath and differs then return scale end
end

-- Textures / font strings anywhere inside `frame` with a scale of their own.
-- Every step is guarded on its own: one odd child must not end the search.
local function ScaledRegions(frame, list, seen, depth)
    if depth > 12 then return end
    local ok, regions = pcall(function() return { frame:GetRegions() } end)
    if ok then
        for _, r in ipairs(regions) do
            if not seen[r] and OwnScale(r) then
                seen[r] = true
                list[#list + 1] = r
            end
        end
    end
    local okKids, children = pcall(function() return { frame:GetChildren() } end)
    if okKids then
        for _, child in ipairs(children) do
            pcall(ScaledRegions, child, list, seen, depth + 1)
        end
    end
end

-- Parts we know need it, in case the search misses them
local function KnownExtras(frame)
    local main = frame.PlayerFrameContent and frame.PlayerFrameContent.PlayerFrameContentMain
        or frame.TargetFrameContent and frame.TargetFrameContent.TargetFrameContentMain
    return { main and main.LevelBackgroundCircle }
end

-- The frame and its scaled parts (re-scanned each time: other addons may
-- change them at any moment)
local function Parts(i)
    local frame = ns.FRAMES[i].frame()
    local list, seen = { frame }, {}
    if not frame then return list end
    local ok, known = pcall(KnownExtras, frame)
    if ok then
        for _, r in pairs(known) do
            if OwnScale(r) and not seen[r] then
                seen[r] = true
                list[#list + 1] = r
            end
        end
    end
    pcall(ScaledRegions, frame, list, seen, 0)
    return list
end
ns.Parts = Parts

local function CombatPoint(i)
    local o, info = orig[i], ns.FRAMES[i]
    if not o then return end
    local f = CombatFramesDB.frames[info.key]
    local dx, dy = ToFrameUnits(info.frame(), f.dx, f.dy)
    return o[1], o[2], o[3], o[4] + dx, o[5] + dy
end

---------------------------------------------------------------------------
-- Slide animation (cosmetic): from `fromX, fromY` (frame units, relative to
-- where the frame is now) back to 0
---------------------------------------------------------------------------

local anims = {}

local function Slide(frame, fromX, fromY)
    if not CombatFramesDB.animate or (fromX == 0 and fromY == 0) then return end
    local a = anims[frame]
    if not a then
        a = {}
        a.group = frame:CreateAnimationGroup()
        a.jump = a.group:CreateAnimation("Translation")
        a.jump:SetOrder(1)
        a.jump:SetDuration(0)
        a.slide = a.group:CreateAnimation("Translation")
        a.slide:SetOrder(2)
        a.slide:SetSmoothing("OUT")
        anims[frame] = a
    end
    a.group:Stop()
    a.jump:SetOffset(fromX, fromY)
    a.slide:SetOffset(-fromX, -fromY)
    a.slide:SetDuration(CombatFramesDB.duration)
    pcall(a.group.Play, a.group)
end

---------------------------------------------------------------------------
-- Fallback when the secure move doesn't happen: a Translation animation that
-- slides the frame by (dx, dy) and then keeps playing (a long "hold" step), so
-- the frame is drawn at the combat spot for the whole fight. It only moves the
-- picture: clicks on the frame may still land on its normal spot.
---------------------------------------------------------------------------

local holds = {}
ns.holding = false

local function Hold(frame, dx, dy)
    local h = holds[frame]
    if not h then
        h = {}
        h.group = frame:CreateAnimationGroup()
        h.move = h.group:CreateAnimation("Translation")
        h.move:SetOrder(1)
        h.move:SetSmoothing("OUT")
        h.hold = h.group:CreateAnimation("Translation")
        h.hold:SetOrder(2)
        h.hold:SetOffset(0, 0)
        h.hold:SetDuration(86400)
        holds[frame] = h
    end
    h.group:Stop()
    h.dx, h.dy = dx, dy
    h.move:SetOffset(dx, dy)
    h.move:SetDuration(CombatFramesDB.animate and CombatFramesDB.duration or 0.001)
    local ok, err = pcall(h.group.Play, h.group)
    if not ok then ns.LogError("hold: " .. tostring(err)) end
end

-- Run fn(part, dx, dy) for the frame and its extras, with frame i's combat
-- offset converted into each part's own units (times sign)
-- The frame's animation does carry a scaled texture, but by its own scale
-- (a 0.8-scaled circle travels 80% of the way): extras only get the rest.
local function EachPart(i, sign, fn)
    local f = CombatFramesDB.frames[ns.FRAMES[i].key]
    for n, obj in ipairs(Parts(i)) do
        local dx, dy = ToFrameUnits(obj, f.dx, f.dy)
        local k = 1
        if n > 1 then
            local scale = obj.GetScale and obj:GetScale() or 1
            k = 1 - scale
        end
        if k ~= 0 then fn(obj, sign * k * dx, sign * k * dy) end
    end
end

local function ReleaseHolds(animate)
    if not ns.holding then return end
    ns.holding = false
    for frame, h in pairs(holds) do
        if h.group:IsPlaying() then
            h.group:Stop()
            if animate ~= false then Slide(frame, h.dx, h.dy) end
        end
    end
end
ns.ReleaseHolds = ReleaseHolds

---------------------------------------------------------------------------
-- Secure mover
---------------------------------------------------------------------------

local header = CreateFrame("Frame", "CombatFramesHeader", UIParent, "SecureHandlerStateTemplate")

header:SetAttribute("_onstate-combat", [[
    -- dbg: what happened on the last run, read by /combatframes debug
    self:SetAttribute("dbg", "state " .. tostring(newstate))
    if newstate ~= "1" or not self:GetAttribute("enabled") then return end
    local moved = false
    for i = 1, 3 do
        if self:GetAttribute("on" .. i) then
            local f, rel = self:GetFrameRef("f" .. i), self:GetFrameRef("r" .. i)
            self:SetAttribute("dbg", self:GetAttribute("dbg") .. " | " .. i .. ": refs " .. tostring(f ~= nil) .. "/" .. tostring(rel ~= nil))
            if f and rel then
                f:ClearAllPoints()
                f:SetPoint(self:GetAttribute("p" .. i), rel, self:GetAttribute("rp" .. i),
                    self:GetAttribute("x" .. i), self:GetAttribute("y" .. i))
                self:SetAttribute("dbg", self:GetAttribute("dbg") .. " moved")
                moved = true
            end
        end
    end
    if moved then self:CallMethod("OnCombatMoved") end
    self:SetAttribute("dbg", self:GetAttribute("dbg") .. " | done")
]])

-- Called from the secure snippet, right after the frames were moved
function header:OnCombatMoved()
    ReleaseHolds(false)
    ns.displaced = true
    ns.testing = false
    for i, info in ipairs(ns.FRAMES) do
        if Active(i) and orig[i] then
            EachPart(i, -1, Slide)
        end
    end
end

-- Hand the current combat layout to the secure handler (out of combat only)
local function Prepare()
    if InCombatLockdown() then return end
    Capture()
    header:SetAttribute("enabled", CombatFramesDB.enabled)
    header:SetFrameRef("ui", UIParent)
    for i, info in ipairs(ns.FRAMES) do
        local on = Active(i) and orig[i] ~= nil
        header:SetAttribute("on" .. i, on)
        if on then
            local p, rel, rp, x, y = CombatPoint(i)
            header:SetFrameRef("f" .. i, info.frame())
            header:SetFrameRef("r" .. i, rel)
            header:SetAttribute("p" .. i, p)
            header:SetAttribute("rp" .. i, rp)
            header:SetAttribute("x" .. i, x)
            header:SetAttribute("y" .. i, y)
        end
    end
end
ns.Prepare = Prepare

-- Back to the normal layout (out of combat only)
local function Restore(animate)
    if not ns.displaced or InCombatLockdown() then return end
    ns.displaced = false
    ns.testing = false
    for i, info in ipairs(ns.FRAMES) do
        local frame, o = info.frame(), orig[i]
        if frame and o then
            local p, rel, rp, x, y = frame:GetPoint(1)
            frame:ClearAllPoints()
            frame:SetPoint(o[1], o[2], o[3], o[4], o[5])
            if animate ~= false and p and rel == o[2] and (x ~= o[4] or y ~= o[5]) then
                EachPart(i, 1, Slide)
            end
        end
    end
end
ns.Restore = Restore

---------------------------------------------------------------------------
-- Test: show the combat layout out of combat (same moves, from normal code)
---------------------------------------------------------------------------

function ns.TestToggle()
    if InCombatLockdown() then return end
    if ns.displaced then
        Restore()
        return false
    end
    Capture()
    ns.displaced = true
    ns.testing = true
    for i, info in ipairs(ns.FRAMES) do
        if Active(i) and orig[i] then
            local frame = info.frame()
            frame:ClearAllPoints()
            frame:SetPoint(CombatPoint(i))
            EachPart(i, -1, Slide)
        end
    end
    return true
end

-- Settings changed
function ns.Apply()
    if InCombatLockdown() then return end
    if CombatFramesDB.enabled then
        RegisterStateDriver(header, "combat", "[combat] 1; 0")
    else
        UnregisterStateDriver(header, "combat")
    end
    Prepare()
end

---------------------------------------------------------------------------
-- Debug report: /combatframes debug (best typed during a fight)
---------------------------------------------------------------------------

local blocked = {} -- ADDON_ACTION_BLOCKED / FORBIDDEN that named us, and our Lua errors

function ns.LogError(msg)
    if #blocked >= 8 then table.remove(blocked, 1) end
    blocked[#blocked + 1] = msg
end

-- Errors in the secure snippet don't reach us directly: catch the ones that
-- mention this addon on their way to the normal error handler
do
    local previous = geterrorhandler()
    seterrorhandler(function(msg, ...)
        if type(msg) == "string" and msg:find("CombatFrames") then ns.LogError("error: " .. msg) end
        return previous(msg, ...)
    end)
end

local function Fmt(v)
    if type(v) == "number" then return string.format("%.1f", v) end
    if type(v) == "table" and v.GetName then return v:GetName() or "?" end
    return tostring(v)
end

function ns.Debug()
    local out = {}
    local function Add(s) out[#out + 1] = s end
    Add("in combat lockdown: " .. tostring(InCombatLockdown()) .. ", displaced: " .. tostring(ns.displaced)
        .. ", fallback holding: " .. tostring(ns.holding))
    Add("driver state: " .. tostring(header:GetAttribute("state-combat")) .. ", enabled attr: " .. tostring(header:GetAttribute("enabled")))
    Add("last secure run: " .. tostring(header:GetAttribute("dbg")))
    for i, info in ipairs(ns.FRAMES) do
        local frame = info.frame()
        if frame then
            local p, rel, rp, x, y = frame:GetPoint(1)
            Add(string.format("%s: on=%s, protected=%s, now %s %s %s %s,%s, combat x,y=%s,%s",
                info.key, tostring(header:GetAttribute("on" .. i)), tostring(frame:IsProtected()),
                Fmt(p), Fmt(rel), Fmt(rp), Fmt(x), Fmt(y),
                Fmt(header:GetAttribute("x" .. i)), Fmt(header:GetAttribute("y" .. i))))
            local scaled = {}
            for n, obj in ipairs(Parts(i)) do
                if n > 1 then
                    local name = (obj.GetDebugName and obj:GetDebugName()) or obj:GetName() or "?"
                    scaled[#scaled + 1] = name:match("[^%.]+$") .. string.format("=%.2f", obj:GetScale())
                end
            end
            if #scaled > 0 then Add("  scaled parts that follow along: " .. table.concat(scaled, ", ")) end
        end
    end
    for _, b in ipairs(blocked) do Add("BLOCKED: " .. b) end
    for _, line in ipairs(out) do
        DEFAULT_CHAT_FRAME:AddMessage("|cffff8040Combat Frames:|r " .. line)
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(self, event, arg1, ...)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        Defaults()
        ns.CreateOptions()
        self:UnregisterEvent("ADDON_LOADED")
    elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        if arg1 == ADDON_NAME then
            local fn = ...
            ns.LogError(event .. " " .. tostring(fn))
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        -- last moment before lockdown: a test layout goes back first, then
        -- the normal spots are read again (Edit Mode etc. may have moved them)
        -- (if the secure handler already moved them, they stay: ns.testing is false then)
        if ns.OnCombatStart then ns.OnCombatStart() end
        if ns.testing then Restore(false) end
        Prepare()
        -- if the secure handler hasn't moved the frames shortly after, use the
        -- animation fallback for this fight. Once that was needed, later fights
        -- (this session) start it right away instead of waiting.
        C_Timer.After(ns.secureFailed and 0 or 0.4, function()
            if not InCombatLockdown() or ns.displaced or ns.holding or not CombatFramesDB.enabled then return end
            ns.secureFailed = true
            ns.holding = true
            for i, info in ipairs(ns.FRAMES) do
                if Active(i) and orig[i] then
                    EachPart(i, 1, Hold)
                end
            end
        end)
    elseif event == "PLAYER_REGEN_ENABLED" then
        ReleaseHolds()
        Restore()
        Prepare()
    else -- PLAYER_ENTERING_WORLD, EDIT_MODE_LAYOUTS_UPDATED
        C_Timer.After(0.5, function()
            if not InCombatLockdown() and not ns.displaced then ns.Apply() end
        end)
    end
end)
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
pcall(events.RegisterEvent, events, "EDIT_MODE_LAYOUTS_UPDATED")
events:RegisterEvent("ADDON_ACTION_BLOCKED")
events:RegisterEvent("ADDON_ACTION_FORBIDDEN")
