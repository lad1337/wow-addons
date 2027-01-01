-- Two small graphs for Results: a bar per day, and a bar per group or item.
-- Plain textures, no library. Both redraw when their frame changes size.
local _, ns = ...
local UI = ns.MR.UI
local C = UI.C

local Charts = {}
ns.Charts = Charts

local function K() return math.max(1, UI.FontScale()) end

-- The next round step (1, 2 or 5 and zeros) for about so many lines over range.
function Charts.Step(range, lines)
    local raw = range / lines
    if raw <= 1 then return 1 end
    local mag = 10 ^ math.floor(math.log(raw) / math.log(10) + 1e-9)
    for _, m in ipairs({ 1, 2, 5 }) do if raw <= m * mag * (1 + 1e-9) then return m * mag end end
    return 10 * mag
end

local function box(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.title = UI.Text(f, 11, C.muted)
    f.title:SetPoint("TOPLEFT")
    f.none = UI.Text(f, 11, C.muted, "CENTER")
    f.none:SetPoint("LEFT", 8, 0)
    f.none:SetPoint("RIGHT", -8, 0)
    f.none:SetWordWrap(true)
    f:SetScript("OnSizeChanged", function(self) if self.data then self:Draw() end end)
    function f:SetData(data)
        self.data = data
        self.title:SetText(data.title)
        self:Draw()
    end
    return f
end

-- The i-th of a kind of piece, made when first needed; rest(n) hides those after n.
local function pool(make)
    local all = {}
    return function(i)
        all[i] = all[i] or make()
        all[i]:Show()
        return all[i]
    end, function(n) for i = n + 1, #all do all[i]:Hide() end end, all
end

local function hoverable(parent)
    local b = CreateFrame("Button", nil, parent)
    local glow = b:CreateTexture(nil, "HIGHLIGHT")
    glow:SetAllPoints()
    glow:SetColorTexture(unpack(C.hover))
    b:SetScript("OnEnter", function(self)
        if not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT", 16, -8)
        self.tip()
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    return b
end

-- data: title, values (one per day, oldest first), day(i) = text under it,
-- format(v), color(v), tip(i) fills the tooltip, empty (text, instead of bars).
function Charts.Days(parent)
    local f = box(parent)
    local plot = CreateFrame("Frame", nil, f)
    f.plot = plot
    local line, linesAfter = pool(function() return plot:CreateTexture(nil, "BACKGROUND") end)
    local mark, marksAfter = pool(function() return UI.Text(f, 10, C.muted, "RIGHT") end)
    local under, underAfter = pool(function() return UI.Text(f, 10, C.muted, "CENTER") end)
    local slot, slotsAfter, slots = pool(function()
        local b = hoverable(plot)
        b.bar = b:CreateTexture(nil, "ARTWORK")
        return b
    end)
    f.slots = slots

    function f:Draw()
        local d, k = self.data, K()
        local left, bottom = 46 * k, 14 * k
        plot:ClearAllPoints()
        plot:SetPoint("TOPLEFT", left, -18 * k)
        plot:SetPoint("BOTTOMRIGHT", 0, bottom)
        local w, h = self:GetWidth() - left, self:GetHeight() - 18 * k - bottom
        self.none:SetText(d.empty or "")
        plot:SetShown(not d.empty)
        if d.empty or w <= 0 or h <= 0 then
            marksAfter(0) underAfter(0)
            return
        end
        local lo, hi = 0, 0
        for _, v in ipairs(d.values) do lo, hi = math.min(lo, v), math.max(hi, v) end
        local step = Charts.Step(math.max(hi - lo, 1), 3)
        lo, hi = math.floor(lo / step), math.max(math.ceil(hi / step), 0)
        if lo == hi then hi = 1 end
        local unit = h / (hi - lo) -- pixels per step
        local zero = -lo * unit
        local n = 0
        for at = lo, hi do
            n = n + 1
            local y = (at - lo) * unit
            local l, m = line(n), mark(n)
            l:SetColorTexture(1, 1, 1, at == 0 and 0.22 or C.grid[4])
            l:ClearAllPoints()
            l:SetPoint("BOTTOMLEFT", 0, y)
            l:SetPoint("BOTTOMRIGHT", 0, y)
            l:SetHeight(1)
            m:ClearAllPoints()
            m:SetPoint("RIGHT", plot, "BOTTOMLEFT", -6, y)
            m:SetText(at == 0 and "0" or d.format(at * step))
        end
        linesAfter(n) marksAfter(n)

        local days = #d.values
        local each = w / days
        local wide = math.max(2, math.min(24 * k, each - 2))
        local every = math.max(1, math.ceil(46 * k / each)) -- days between two dates
        local dates = 0
        for i, v in ipairs(d.values) do
            local b = slot(i)
            b:ClearAllPoints()
            b:SetPoint("BOTTOMLEFT", (i - 1) * each, 0)
            b:SetSize(each, h)
            b.tip = function() d.tip(i) end
            b.bar:SetShown(v ~= 0)
            if v ~= 0 then
                local tall = math.max(1, math.abs(v) / step * unit)
                b.bar:SetColorTexture(unpack(d.color(v)))
                b.bar:ClearAllPoints()
                b.bar:SetPoint(v > 0 and "BOTTOM" or "TOP", b, "BOTTOM", 0, zero)
                b.bar:SetSize(wide, tall)
            end
            if (days - i) % every == 0 then -- counted from today
                dates = dates + 1
                local t = under(dates)
                t:ClearAllPoints()
                -- The last one ends with the graph, so it can't be cut off.
                if i == days and each < 46 * k then t:SetPoint("TOPRIGHT", plot, "BOTTOMRIGHT", 0, -3)
                else t:SetPoint("TOP", plot, "BOTTOMLEFT", (i - 0.5) * each, -3) end
                t:SetText(d.day(i))
            end
        end
        slotsAfter(days) underAfter(dates)
    end
    return f
end

-- data: title, rows = { { name, value, tip(), click() }, ... }, format(v),
-- color(v), empty. Shows what fits, the biggest ones; the others as one.
function Charts.Ranking(parent)
    local f = box(parent)
    local row, rowsAfter, rows = pool(function()
        local b = hoverable(f)
        b.name = UI.Text(b, 11, C.text2)
        b.value = UI.Text(b, 11, C.text, "RIGHT")
        b.bar = b:CreateTexture(nil, "ARTWORK")
        b.zero = b:CreateTexture(nil, "BACKGROUND")
        b.zero:SetColorTexture(1, 1, 1, 0.22)
        b:SetScript("OnClick", function(self) if self.click then self.click() end end)
        return b
    end)
    f.rows = rows

    function f:Draw()
        local d, k = self.data, K()
        local w, h = self:GetWidth(), self:GetHeight() - 18 * k
        local high = 17 * k
        local fit = math.floor(h / high)
        self.none:SetText(d.empty or "")
        if d.empty or w <= 0 or fit < 2 then return rowsAfter(0) end

        local list, place = {}, {}
        for i, r in ipairs(d.rows) do list[i], place[r] = r, i end
        table.sort(list, function(a, b)
            local x, y = math.abs(a.value), math.abs(b.value)
            if x ~= y then return x > y end
            return place[a] < place[b]
        end)
        local rest
        if #list > fit then
            rest = { value = 0 }
            local n = 0
            while #list >= fit do rest.value, n = rest.value + table.remove(list).value, n + 1 end
            rest.name = "|cff8a8a85" .. n .. " others|r"
        end
        table.sort(list, function(a, b)
            if a.value ~= b.value then return a.value > b.value end
            return place[a] < place[b]
        end)
        list[#list + 1] = rest
        local lo, hi = 0, 0
        for _, r in ipairs(list) do lo, hi = math.min(lo, r.value), math.max(hi, r.value) end
        local nameW, valueW = w * 0.36, 62 * k
        local unit = math.max(1, w - nameW - valueW - 16) / math.max(hi - lo, 1)
        local zero = nameW + 8 - lo * unit
        for i, r in ipairs(list) do
            local b = row(i)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", 0, -18 * k - (i - 1) * high)
            b:SetSize(w, high)
            b.tip, b.click = r.tip, r.click
            b.name:ClearAllPoints()
            b.name:SetPoint("LEFT")
            b.name:SetWidth(nameW)
            b.name:SetText(r.name)
            b.value:ClearAllPoints()
            b.value:SetPoint("RIGHT", -2, 0)
            b.value:SetWidth(valueW)
            b.value:SetText(d.format(r.value))
            b.zero:ClearAllPoints()
            b.zero:SetPoint("TOPLEFT", zero, 0)
            b.zero:SetSize(1, high)
            b.bar:SetShown(r.value ~= 0)
            if r.value ~= 0 then
                b.bar:SetColorTexture(unpack(d.color(r.value)))
                b.bar:ClearAllPoints()
                b.bar:SetPoint(r.value > 0 and "LEFT" or "RIGHT", b, "LEFT", zero, 0)
                b.bar:SetSize(math.max(1, math.abs(r.value) * unit), high - 6 * k)
            end
        end
        rowsAfter(#list)
    end
    return f
end
