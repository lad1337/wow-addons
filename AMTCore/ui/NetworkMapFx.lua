-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
---------------------------------------------------------------------------
-- Network map: the traffic
-- Dots travelling between players, lit lines, landing flashes, request ripples.
-- Fixed pools, runs only while open (30 fps cap), drops extras rather than queueing.
-- No random numbers, so it can't affect anything else.
---------------------------------------------------------------------------
local _, MR = ...
local Map = MR.NetMap
local COL = Map.COL

Map.COMETS = 40         -- moving dots at most
Map.TRAIL = 5           -- tail pieces behind each
Map.COMET_TIME = 0.75   -- seconds
Map.BURSTS = 12         -- landing flashes at most
Map.SPARKS = 6          -- sparks in a flash that brought prices
Map.RIPPLES = 6         -- price-request ripples at most
Map.FLOATS = 6          -- "+N" labels at most
Map.ARCS = 8            -- curves lit at once
Map.ARC_SEGS = 10       -- segments per curve
Map.DUST = 40
Map.FAN = 4             -- extra players shown for a broadcast
Map.FAN_RESERVE = 8     -- ...only while this many dots are free
Map.HEAT_FADE = 2.5     -- seconds for a line's glow to fade
Map.NAME_FOR = 2        -- seconds
Map.FPS = 30

local WHITE = { 1, 1, 1, 1 }

local function tex(parent, file, layer, size, color, sub)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub)
    t:SetTexture(file)
    if size then t:SetSize(size, size) end
    if color then t:SetVertexColor(unpack(color)) end
    return t
end

local function ease(u) return u * u * (3 - 2 * u) end

-- Straight along a spoke to/from you; between players, curved round the middle.
function Map:Bend(x1, y1, x2, y2)
    local mx, my = (x1 + x2) / 2, (y1 + y2) / 2
    if (x1 == 0 and y1 == 0) or (x2 == 0 and y2 == 0) then return mx, my end
    local R = self.R or 150
    local d = math.sqrt(mx * mx + my * my)
    if d < 5 then -- opposite: bend to one side
        local px, py = -(y2 - y1), x2 - x1
        local l = math.sqrt(px * px + py * py)
        if l == 0 then return mx, my end
        return mx + px / l * R * 0.95, my + py / l * R * 0.95
    end
    return mx + mx / d * R * 0.22, my + my / d * R * 0.22
end
local function bez(s, u)
    local a, b, c = (1 - u) * (1 - u), 2 * (1 - u) * u, u * u
    return a * s.x + b * s.kx + c * s.tx, a * s.y + b * s.ky + c * s.ty
end
Map.Bez = bez

---------------------------------------------------------------------------
-- Made once, when the window is
---------------------------------------------------------------------------
function Map:CreateFx(field)
    self.comets = {}
    for i = 1, Map.COMETS do
        local c = { trail = {} }
        for k = 1, Map.TRAIL do
            local t = tex(field, Map.GLOW, "OVERLAY", 12 - k * 1.4, nil, 2)
            t:SetBlendMode("ADD")
            t:Hide()
            c.trail[k] = t
        end
        c.glow = tex(field, Map.GLOW, "OVERLAY", 13, nil, 3)
        c.glow:SetBlendMode("ADD")
        c.glow:Hide()
        c.head = tex(field, Map.CIRCLE, "OVERLAY", 4, nil, 4)
        c.head:Hide()
        self.comets[i] = c
    end
    self.bursts = {}
    for i = 1, Map.BURSTS do
        local b = { ring = tex(field, Map.RING, "OVERLAY", 20, nil, 2), sparks = {} }
        b.ring:SetBlendMode("ADD")
        b.ring:Hide()
        for k = 1, Map.SPARKS do
            local s = tex(field, Map.CIRCLE, "OVERLAY", 3, nil, 3)
            s:SetBlendMode("ADD")
            s:Hide()
            b.sparks[k] = s
        end
        self.bursts[i] = b
    end
    self.ripples = {}
    for i = 1, Map.RIPPLES do
        local r = { rings = {} }
        for k = 1, 2 do
            local t = tex(field, Map.RING, "OVERLAY", 30, COL.ask, 1)
            t:SetBlendMode("ADD")
            t:Hide()
            r.rings[k] = t
        end
        self.ripples[i] = r
    end
    self.floats = {}
    for i = 1, Map.FLOATS do
        local t = MR.UI.Text(field, 12, WHITE)
        t:Hide()
        self.floats[i] = { text = t }
    end
    self.arcs = {}
    for i = 1, Map.ARCS do
        local a = { segs = {} }
        for j = 1, Map.ARC_SEGS do
            local l = field:CreateLine(nil, "BORDER")
            l:SetThickness(1.6)
            l:Hide()
            a.segs[j] = l
        end
        self.arcs[i] = a
    end
    self.dust = {}
    for i = 1, Map.DUST do
        -- Evenly spread, no random numbers.
        local fx = (i * 0.618034) % 1
        local fy = (i * 0.381966 + 0.13) % 1
        local s = 1.5 + (i % 3) * 0.6
        local t = tex(field, Map.CIRCLE, "BACKGROUND", s, { 0.85, 0.80, 0.65, 1 }, 1)
        t:SetAlpha(0.12)
        self.dust[i] = { t = t, fx = fx, fy = fy, speed = 2 + (i % 5), ph = i * 1.3 }
    end
    self.heat = {}
    self.fanAt = 0
end

---------------------------------------------------------------------------
-- Positions
---------------------------------------------------------------------------
-- Turn and drift are 0, so players stay put.
Map.TURN = 0
Map.DRIFT = 0     -- pixels
function Map:DotXY(d, t)
    t = t or GetTime()
    local a = (d.angle or 0) + t * Map.TURN
    local i = d.index or 1
    local dx = math.sin(t * 0.6 + i * 1.7) * Map.DRIFT
    local dy = math.cos(t * 0.5 + i * 2.3) * Map.DRIFT
    return math.cos(a) * (d.dist or 0) + dx, math.sin(a) * (d.dist or 0) * 0.94 + dy
end

-- Only re-anchor when it moves; re-anchoring every frame blinks.
function Map:PlaceDot(d, t)
    d.x, d.y = self:DotXY(d, t)
    if d.placedX == d.x and d.placedY == d.y then return end
    d.placedX, d.placedY = d.x, d.y
    d.holder:ClearAllPoints()
    d.holder:SetPoint("CENTER", self.field, "CENTER", d.x, d.y + Map.CY)
end

-- nil if not drawn.
function Map:Where(key)
    if key == "YOU" then return 0, 0 end
    local d = self.pos and self.pos[key]
    if d and d.x then return d.x, d.y end
end

---------------------------------------------------------------------------
-- Starting things moving
---------------------------------------------------------------------------
local function freeComets()
    local n = 0
    for _, c in ipairs(Map.comets or {}) do if not c.on then n = n + 1 end end
    return n
end
Map.FreeComets = freeComets

-- plus: prices it brought.
function Map:Comet(from, to, kind, plus)
    if not (self.frame and self.frame:IsShown() and self.comets) then return end
    local x1, y1 = self:Where(from)
    local x2, y2 = self:Where(to)
    if not (x1 and x2) or (from == to) then return end
    for _, c in ipairs(self.comets) do
        if not c.on then
            c.on, c.t, c.from, c.to, c.kind, c.plus, c.fan = true, 0, from, to, kind, plus, nil
            local col = COL[kind] or COL.status
            c.glow:SetVertexColor(col[1], col[2], col[3], 0.9)
            for k, tr in ipairs(c.trail) do tr:SetVertexColor(col[1], col[2], col[3], 0.75 - k * 0.12) end
            c.head:SetVertexColor(0.6 + col[1] * 0.4, 0.6 + col[2] * 0.4, 0.6 + col[3] * 0.4, 1)
            c.arc = nil
            if from ~= "YOU" and to ~= "YOU" then
                for _, a in ipairs(self.arcs) do
                    if not a.on then
                        a.on, a.t, a.col = true, 0, col
                        for _, l in ipairs(a.segs) do l:SetColorTexture(col[1], col[2], col[3], 1) end
                        c.arc = a
                        break
                    end
                end
            end
            -- Target lights up on arrival (Step). Lighting every target at once made the whole map blink.
            self:Heat(from)
            self:ShowName(from)
            return c
        end
    end
end

-- Broadcast: to you, plus a few others while dots are free.
function Map:Fan(from, kind)
    if from ~= "YOU" then self:Comet(from, "YOU", kind) end
    if freeComets() < Map.FAN_RESERVE then return end
    local n = self.count or 0
    if n == 0 then return end
    local sent = 0
    for step = 1, n do
        if sent >= Map.FAN then break end
        self.fanAt = (self.fanAt % n) + 1
        local d = self.dots[self.fanAt]
        if d and d.sender and d.sender ~= from then
            -- Doesn't light them on landing; they all land together.
            local c = self:Comet(from, d.sender, kind)
            if c then c.fan = true end
            sent = sent + 1
        end
    end
end

function Map:Ripple(key)
    if not (self.frame and self.frame:IsShown() and self.ripples) then return end
    if not self:Where(key) then return end
    for _, r in ipairs(self.ripples) do
        if not r.on then
            r.on, r.t, r.key = true, 0, key
            return r
        end
    end
end

function Map:Burst(key, kind, sparks)
    for _, b in ipairs(self.bursts or {}) do
        if not b.on then
            b.on, b.t, b.key, b.sparks_on = true, 0, key, sparks
            local col = COL[kind] or COL.status
            b.ring:SetVertexColor(col[1], col[2], col[3], 1)
            for _, s in ipairs(b.sparks) do s:SetVertexColor(col[1], col[2], col[3], 1) end
            return b
        end
    end
end

function Map:Float(n, kind)
    for _, f in ipairs(self.floats or {}) do
        if not f.on then
            f.on, f.t = true, 0
            local col = COL[kind] or COL.live
            f.text:SetTextColor(col[1], col[2], col[3], 1)
            f.text:SetText("+" .. tostring(n))
            return f
        end
    end
end

function Map:Heat(key)
    if key == "YOU" or not key then self.youHeat = math.min(3, (self.youHeat or 0) + 1) return end
    self.heat[key] = math.min(3, (self.heat[key] or 0) + 1)
end

function Map:ShowName(key)
    local d = key ~= "YOU" and self.pos and self.pos[key]
    if d then d.nameUntil = GetTime() + Map.NAME_FOR end
end

-- Late joiners grow in; if not drawn yet, on the next redraw (within 2 s).
Map.joining = {}
function Map:Join(sender)
    local d = self.pos and self.pos[sender]
    if d then
        d.joinT = 0
        if self.joining[sender] then self.joining[sender], self.joinN = nil, (self.joinN or 1) - 1 end
    else
        -- Joins never drawn would pile up: past 50, drop the expired ones.
        local t = GetTime()
        if (self.joinN or 0) > 50 then
            local n = 0
            for name, at in pairs(self.joining) do
                if t - at >= 2 then self.joining[name] = nil else n = n + 1 end
            end
            self.joinN = n
        end
        if not self.joining[sender] then self.joinN = (self.joinN or 0) + 1 end
        self.joining[sender] = t
    end
end
function Map:JoinPending(sender)
    local at = self.joining and self.joining[sender]
    if not at then return false end
    self.joining[sender], self.joinN = nil, (self.joinN or 1) - 1
    return GetTime() - at < 2
end

---------------------------------------------------------------------------
-- Every frame (while the window is open)
---------------------------------------------------------------------------
local acc, slow = 0, 0
function Map:Step(dt)
    local t = GetTime()
    local field = self.field
    local CY = Map.CY
    for _, d in ipairs(self.dots) do
        if d.sender then
            self:PlaceDot(d, t)
            if d.joinT then
                d.joinT = d.joinT + dt / 0.6
                local g = ease(math.min(1, d.joinT))
                d.flash:SetSize((d.r or 10) * 2 + 8 + (1 - g) * 50, (d.r or 10) * 2 + 8 + (1 - g) * 50)
                d.flash:SetAlpha(1 - math.min(1, d.joinT))
                d.flash:Show()
                d.holder:SetAlpha(g * (d.quiet and Map.QUIET_ALPHA or 1))
                d.alphaSet = nil -- redraw sets it after grow-in
                if d.joinT >= 1.3 then d.joinT = nil d.flash:Hide() end
            end
        end
    end
    for _, c in ipairs(self.comets) do
        if c.on then
            local x1, y1 = self:Where(c.from)
            local x2, y2 = self:Where(c.to)
            c.t = c.t + dt / Map.COMET_TIME
            if not (x1 and x2) then
                c.t = 2 -- player left the map
            end
            if c.t >= 1 then
                if c.t < 2 and not c.fan then
                    self:Burst(c.to, c.kind, c.plus ~= nil)
                    if c.plus and c.to == "YOU" then self:Float(c.plus, c.kind) end
                    self:Heat(c.to)
                end
                c.on = nil
                if c.arc then c.arc.t = 1 end
                c.arc = nil
                c.head:Hide() c.glow:Hide()
                for _, tr in ipairs(c.trail) do tr:Hide() end
            else
                local s = c.s or {}
                c.s = s
                s.x, s.y, s.tx, s.ty = x1, y1, x2, y2
                s.kx, s.ky = self:Bend(x1, y1, x2, y2)
                local u = ease(c.t)
                local x, y = bez(s, u)
                c.head:ClearAllPoints() c.head:SetPoint("CENTER", field, "CENTER", x, y + CY) c.head:Show()
                c.glow:ClearAllPoints() c.glow:SetPoint("CENTER", field, "CENTER", x, y + CY) c.glow:Show()
                for k, tr in ipairs(c.trail) do
                    local tx, ty = bez(s, math.max(0, u - k * 0.03))
                    tr:ClearAllPoints()
                    tr:SetPoint("CENTER", field, "CENTER", tx, ty + CY)
                    tr:Show()
                end
                if c.arc then
                    c.arc.t = math.min(0.99, c.t)
                    c.arc.s = s
                end
            end
        end
    end
    for _, a in ipairs(self.arcs) do
        if a.on then
            local alpha
            if a.t < 1 then
                alpha = 0.55 * math.min(1, a.t * 3)
            else
                a.t = a.t + dt / 0.8
                alpha = 0.55 * math.max(0, 2 - a.t)
            end
            if a.t >= 2 or not a.s then
                a.on, a.s = nil, nil
                for _, l in ipairs(a.segs) do l:Hide() end
            else
                local px, py = a.s.x, a.s.y
                for j, l in ipairs(a.segs) do
                    local x, y = bez(a.s, j / Map.ARC_SEGS)
                    l:SetStartPoint("CENTER", field, px, py + CY)
                    l:SetEndPoint("CENTER", field, x, y + CY)
                    l:SetAlpha(alpha)
                    l:Show()
                    px, py = x, y
                end
            end
        end
    end
    for _, b in ipairs(self.bursts) do
        if b.on then
            b.t = b.t + dt / 0.7
            local x, y = self:Where(b.key)
            if b.t >= 1 or not x then
                b.on = nil
                b.ring:Hide()
                for _, s in ipairs(b.sparks) do s:Hide() end
            else
                local size = 18 + b.t * 44
                b.ring:SetSize(size, size)
                b.ring:SetAlpha(0.9 * (1 - b.t))
                b.ring:ClearAllPoints()
                b.ring:SetPoint("CENTER", field, "CENTER", x, y + CY)
                b.ring:Show()
                for k, s in ipairs(b.sparks) do
                    if b.sparks_on then
                        local ang = k * 2 * math.pi / Map.SPARKS + 0.4
                        local r = 10 + b.t * 30
                        s:ClearAllPoints()
                        s:SetPoint("CENTER", field, "CENTER", x + math.cos(ang) * r, y + math.sin(ang) * r + CY)
                        s:SetAlpha(1 - b.t)
                        s:Show()
                    else
                        s:Hide()
                    end
                end
            end
        end
    end
    for _, r in ipairs(self.ripples) do
        if r.on then
            r.t = r.t + dt / 1.1
            local x, y = self:Where(r.key)
            if r.t >= 1.3 or not x then
                r.on = nil
                for _, ring in ipairs(r.rings) do ring:Hide() end
            else
                for k, ring in ipairs(r.rings) do
                    local ph = r.t - (k - 1) * 0.25
                    if ph > 0 and ph < 1 then
                        local size = 28 + ph * 100
                        ring:SetSize(size, size)
                        ring:SetAlpha(0.9 * (1 - ph))
                        ring:ClearAllPoints()
                        ring:SetPoint("CENTER", field, "CENTER", x, y + CY)
                        ring:Show()
                    else
                        ring:Hide()
                    end
                end
            end
        end
    end
    for _, f in ipairs(self.floats) do
        if f.on then
            f.t = f.t + dt / 0.9
            if f.t >= 1 then
                f.on = nil
                f.text:Hide()
            else
                f.text:ClearAllPoints()
                f.text:SetPoint("LEFT", field, "CENTER", 30, CY + 18 + f.t * 30)
                f.text:SetAlpha(1 - f.t)
                f.text:Show()
            end
        end
    end
    local sending = (self.youSendAt and t - self.youSendAt < 1.5) or (self.Streaming and self:Streaming())
    self.dialAngle = ((self.dialAngle or 0) - dt * (sending and 4.5 or 0.8)) % (2 * math.pi)
    if self.dial.SetRotation then self.dial:SetRotation(self.dialAngle) end
    local pulse = 0.55 + 0.45 * math.sin(t * 4)
    self.live:SetAlpha(pulse)
    if self.newestBar then self.newestBar:SetAlpha(0.55 + 0.45 * math.sin(t * 6)) end

    -- 10 Hz: traffic glow, names, dust.
    slow = slow + dt
    if slow >= 0.1 then
        local sdt = slow
        slow = 0
        local fade = math.exp(-sdt / Map.HEAT_FADE)
        for _, d in ipairs(self.dots) do
            if d.sender then
                local h = (self.heat[d.sender] or 0) * fade
                if h < 0.01 then h = 0 end
                self.heat[d.sender] = h > 0 and h or nil
                local lit = math.min(1, h / 2)
                -- Only when changed (blinks otherwise).
                local ga, sa = 0.12 + 0.4 * lit, Map.SpokeAlpha(d)
                if d.glowA ~= ga then d.glowA = ga d.glow:SetAlpha(ga) end
                if d.spokeA ~= sa then d.spokeA = sa d.spoke:SetAlpha(sa) end
                if not self.few then
                    local show = Map.NameShown(d)
                    if show ~= d.nameShown then d.nameShown = show d.name:SetShown(show) end
                end
            end
        end
        self.youHeat = (self.youHeat or 0) * fade
        self.youGlow:SetAlpha(0.18 + 0.25 * math.min(1, self.youHeat / 2))
        local fw, fh = self.fieldW or 600, self.fieldH or 476
        for _, s in ipairs(self.dust) do
            local x = ((s.fx * fw + t * s.speed) % fw) - fw / 2
            local y = (s.fy - 0.5) * (fh - 60) + math.sin(t * 0.3 + s.ph) * 4
            s.t:ClearAllPoints()
            s.t:SetPoint("CENTER", field, "CENTER", x, y + 10)
            s.t:SetAlpha(0.08 + 0.07 * math.sin(t * 0.5 + s.ph))
        end
    end
end

function Map:StartFx()
    if not self.field then return end
    acc, slow = 0, 1
    self.field:SetScript("OnUpdate", function(_, elapsed)
        acc = acc + (elapsed or 0.016)
        if acc < 1 / Map.FPS then return end
        local dt = math.min(0.25, acc)
        acc = 0
        local ok, err = pcall(Map.Step, Map, dt)
        if not ok then
            -- Stop on error instead of failing every frame.
            Map.field:SetScript("OnUpdate", nil)
            MR:Debug("network map: " .. tostring(err))
        end
    end)
end

function Map:StopFx()
    if not self.field then return end
    self.field:SetScript("OnUpdate", nil)
    for _, c in ipairs(self.comets or {}) do
        c.on, c.arc = nil, nil
        c.head:Hide() c.glow:Hide()
        for _, tr in ipairs(c.trail) do tr:Hide() end
    end
    for _, a in ipairs(self.arcs or {}) do a.on, a.s = nil, nil for _, l in ipairs(a.segs) do l:Hide() end end
    for _, b in ipairs(self.bursts or {}) do b.on = nil b.ring:Hide() for _, s in ipairs(b.sparks) do s:Hide() end end
    for _, r in ipairs(self.ripples or {}) do r.on = nil for _, ring in ipairs(r.rings) do ring:Hide() end end
    for _, f in ipairs(self.floats or {}) do f.on = nil f.text:Hide() end
    self.heat = {}
    self.youHeat = 0
end

---------------------------------------------------------------------------
-- What sets things moving: messages heard and sent (see Network.lua, Share.lua)
---------------------------------------------------------------------------
local function open() return Map.frame ~= nil and Map.frame:IsShown() end

MR:RegisterCallback("NET_ACTIVITY", function(sender, kind, to)
    if kind == "scan" or kind == "live" then pcall(Map.Pulse, Map) end
    if not open() then return end
    -- Redraw at most twice a second so a flood doesn't redraw per message.
    if not (Map.pos and Map.pos[sender]) and GetTime() - (Map.forcedAt or -1) >= 0.5 then
        Map.forcedAt = GetTime()
        pcall(Map.Refresh, Map)
    end
    if to then
        pcall(Map.Comet, Map, sender, to, "live")
    elseif kind == "ask" then
        -- Ripple plus one dot to you. Not to every player: most requests get no answer and the mass landing blinked.
        pcall(Map.Ripple, Map, sender)
        pcall(Map.Comet, Map, sender, "YOU", "ask")
    elseif kind == "scan" or kind == "live" then
        pcall(Map.Fan, Map, sender, kind)
    else
        pcall(Map.Comet, Map, sender, "YOU", "status")
    end
end)

MR:RegisterCallback("NET_PRICES", function(sender, n)
    if not open() or not Map.comets then return end
    for _, c in ipairs(Map.comets) do
        if c.on and c.from == sender and c.to == "YOU" and not c.plus then c.plus = n return end
    end
    pcall(Map.Burst, Map, "YOU", "live", true)
    pcall(Map.Float, Map, n, "live")
end)

MR:RegisterCallback("NET_SENT", function(sk, scan)
    if not open() then return end
    Map.youSendAt = GetTime()
    pcall(Map.Fan, Map, "YOU", (scan or sk == "F") and "scan" or "live")
end)

MR:RegisterCallback("NET_SENT_TO", function(asker)
    if not open() then return end
    Map.youSendAt = GetTime()
    if Map.pos and Map.pos[asker] then pcall(Map.Comet, Map, "YOU", asker, "live") end
end)

-- Answers draw coming back from whoever answers.
MR:RegisterCallback("NET_ASKED", function()
    if not open() then return end
    Map.youSendAt = GetTime()
    pcall(Map.Ripple, Map, "YOU")
end)

MR:RegisterCallback("NET_JOINED", function(sender)
    if not open() then return end
    -- Throttled the same way (realm restarts bring a crowd at once).
    if not (Map.pos and Map.pos[sender]) and GetTime() - (Map.forcedAt or -1) >= 0.5 then
        Map.forcedAt = GetTime()
        pcall(Map.Refresh, Map)
    end
    pcall(Map.Join, Map, sender)
end)
