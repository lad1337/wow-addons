-- AMT Core: a column of numbers docked beside Advanced Market Tool's network map
-- (ui\NetworkMap.lua, copied unchanged). Everything comes from counters the
-- engine keeps anyway; nothing is sent. Redraws once a second while shown.
local _, MR = ...
local H = MR.Headless
if MR.standDown then return end

local Map, Net, Share, UI = MR.NetMap, MR.Net, MR.Share, MR.UI
local C = UI.C
local WIDTH = 320
local ROW = 16
local VALUE_W = 130

local function n(v) return MR.Commas(math.floor(v or 0)) end
local function pct(a, b) return b > 0 and (math.floor(a / b * 100 + 0.5) .. "%") or "--" end
local function stateWord(s)
    return ({ o = "|cff4fc259working|r", j = "|cffffa61ajoining|r", f = "|cffe5534bfailing|r",
        x = "not allowed", ["-"] = "|cff8a8a85not in it|r" })[s] or tostring(s)
end

-- "2.8 ×5 · 2.7.6 ×2" from the status messages of the last hour.
local function versions()
    local counts, t = {}, time()
    for _, p in pairs(Net.peers) do
        if p.ver and p.at and t - p.at < 3600 then counts[p.ver] = (counts[p.ver] or 0) + 1 end
    end
    local list = {}
    for v, c in pairs(counts) do list[#list + 1] = { v = v, c = c } end
    if #list == 0 then return "--" end
    table.sort(list, function(a, b) if a.c ~= b.c then return a.c > b.c end return a.v > b.v end)
    local out = {}
    for i = 1, math.min(3, #list) do out[i] = list[i].v .. " ×" .. list[i].c end
    return table.concat(out, " · ")
end

-- Sections of { label, fn() -> value }.
local SECTIONS = {
    { "Network", {
        { "Players sharing now", function()
            local list, quiet = Net:Active(), 0
            for _, a in ipairs(list) do if a.quiet then quiet = quiet + 1 end end
            return n(#list - quiet) .. (quiet > 0 and ("  |cff8a8a85+" .. quiet .. " quiet|r") or "")
        end },
        { "Heard in the last hour", function() local c = 0 for _ in pairs(Share.peers or {}) do c = c + 1 end return n(c) end },
        { "Their versions", versions },
        { "Newest scan by others", function() return MR.market and MR.market.netFull and MR.Ago(MR.market.netFull) or "--" end },
        { "Main channel", function() return stateWord(Net:MainState()) end },
        { "Backup channel", function() return stateWord(Net:BackupState()) end },
        { "Prices travel on", function() return Net.dataOn == "backup" and "backup channel" or "main channel" end },
    } },
    { "Your prices", {
        { "Items with prices", function() return n(H.cov and H.cov.total) end },
        { "Fresh (last 2 hours)", function()
            local c = H.cov
            return c and (n(c.fresh) .. "  (" .. pct(c.fresh, c.total) .. ")") or "--"
        end },
        { "...of those from others", function() local c = H.cov return c and pct(c.shared, c.fresh) or "--" end },
        { "From the network, last hour", function() return n(Net:PricesLastHour()) end },
        { "Your last full scan", function() return MR.market and MR.market.lastFull and MR.Ago(MR.market.lastFull) or "never" end },
        { "Read from your auction UI", function()
            return n(H.foreignScans) .. " scans, " .. n(H.searchesRead) .. " searches"
        end },
    } },
    { "This session", {
        { "Messages sent / received", function() return n(Share.stats.sent) .. " / " .. n(Share.stats.received) end },
        { "Prices taken from others", function() return n(Share.stats.updated) end },
        { "Held back as unusual", function() return n(Share.stats.ignored) end },
        { "Prices you passed on", function()
            return n((Share.stats.shared or 0) + (Share.stats.streamed or 0))
        end },
        { "Requests you sent", function() return n(Share.stats.asked) end },
        { "Requests you answered", function()
            local avg = Net:AnswerTime()
            return n(Share.stats.answered) .. (avg and string.format("  |cff8a8a85(%.1f s avg)|r", avg) or "")
        end },
        { "Graph days filled in", function() return n(Share.stats.historyDays) end },
        { "Relayed, already had", function() return n(Share.stats.digestSkipped) end },
        { "Slowed down by the game", function()
            return n(Share.stats.throttled) .. "×  |cff8a8a85queue " .. n(#(Share._queue or {})) .. "|r"
        end },
    } },
}
local TOP_SHARERS = 6

local function build(map)
    local p = CreateFrame("Frame", nil, map)
    p:SetWidth(WIDTH)
    p:SetFrameLevel(map:GetFrameLevel() + 5)
    p:EnableMouse(true)
    p.bg = UI.Tex(p, { C.bg[1], C.bg[2], C.bg[3], 1 })
    p.bg:SetAllPoints()
    UI.Border(p)

    local title = UI.Text(p, 15, C.title)
    title:SetPoint("TOPLEFT", 14, -14)
    title:SetText("Numbers")
    local rule = UI.Tex(p, C.border)
    rule:SetPoint("TOPLEFT", 1, -42)
    rule:SetPoint("TOPRIGHT", -1, -42)
    rule:SetHeight(1)

    p.rows = {}
    local y = -54
    local function header(text)
        local h = UI.Text(p, 11, C.muted)
        h:SetPoint("TOPLEFT", 14, y)
        h:SetText(text:upper())
        y = y - 18
    end
    local function row(fn, label)
        local l = UI.Text(p, 11, C.text2 or C.text)
        l:SetPoint("TOPLEFT", 14, y)
        l:SetText(label or "")
        local v = UI.Text(p, 11, C.text, "RIGHT")
        v:SetPoint("TOPRIGHT", -14, y)
        v:SetWidth(VALUE_W)
        l:SetWidth(WIDTH - 28 - VALUE_W - 6)
        l:SetWordWrap(false)
        v:SetWordWrap(false)
        p.rows[#p.rows + 1] = { label = l, value = v, fn = fn }
        y = y - ROW
        return p.rows[#p.rows]
    end
    for _, sec in ipairs(SECTIONS) do
        header(sec[1])
        for _, r in ipairs(sec[2]) do row(r[2], r[1]) end
        y = y - 8
    end
    header("Most prices from (this session)")
    p.sharers = {}
    for i = 1, TOP_SHARERS do p.sharers[i] = row(nil) end
    p.minHeight = -y + 10
    return p
end

local function place(p, map)
    p:ClearAllPoints()
    p:SetHeight(math.max(p.minHeight or 0, map:GetHeight() or 0))
    local room = (UIParent:GetRight() or 0) - (map:GetRight() or 0)
    if room >= WIDTH + 6 then
        p:SetPoint("TOPLEFT", map, "TOPRIGHT", 4, 0)
    else
        p:SetPoint("TOPRIGHT", map, "TOPLEFT", -4, 0)
    end
end

local function refresh(p)
    local ok, cov = pcall(Share.CountCoverage, Share)
    H.cov = ok and cov or nil
    for _, r in ipairs(p.rows) do
        if r.fn then
            local okV, v = pcall(r.fn)
            r.value:SetText(okV and tostring(v) or "?")
        end
    end
    local list = {}
    for sender, got in pairs(Net.fromPeer) do list[#list + 1] = { sender = sender, got = got } end
    table.sort(list, function(a, b) return a.got > b.got end)
    for i, r in ipairs(p.sharers) do
        local e = list[i]
        r.label:SetText(e and Net.FakeName(e.sender) or (i == 1 and "|cff8a8a85nobody yet|r" or ""))
        r.value:SetText(e and n(e.got) or "")
    end
end

local create = Map.Create
function Map:Create()
    local map = create(self)
    if not H.numbers then
        local ok, p = pcall(build, map)
        if ok then
            H.numbers = p
            local elapsed = 1
            p:SetScript("OnUpdate", function(_, dt)
                elapsed = elapsed + dt
                if elapsed < 1 then return end
                elapsed = 0
                pcall(refresh, p)
            end)
            map:HookScript("OnShow", function()
                place(p, map)
                elapsed = 1
            end)
            map:HookScript("OnDragStop", function() place(p, map) end)
            map:HookScript("OnSizeChanged", function() place(p, map) end)
            if map:IsShown() then place(p, map) end
        else
            MR:Debug("numbers panel: " .. tostring(p))
        end
    end
    return map
end
