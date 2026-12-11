-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Advanced Market Tool: countdown to sold-auction money reaching the mailbox.
-- Sale time, best source first: the live "buyer has been found" message (event,
-- AH notice or chat frame), sold lines left in chat (10s sweep), the AH's time
-- left on a sold auction, else first time we see it sold ("approx").
local _, MR = ...

local Sales = {}
MR.Sales = Sales
-- One hour on Retail and Classic; measured per client once we have a few samples.
-- New mail alone isn't proof: returns and purchases would land early.
Sales.MAIL_DELAY = 3600
local LEARN_MIN, LEARN_KEEP = 3, 5

local function clientKey()
    return MR.isRetail and "retail" or (MR.isForever and "forever" or "other")
end

function Sales:Delay()
    local d = MR.db and MR.db.mailDelay and MR.db.mailDelay[clientKey()]
    if d and #d >= LEARN_MIN then
        local v = {}
        for i = 1, #d do v[i] = d[i] end
        table.sort(v)
        return v[math.floor((#v + 1) / 2)]
    end
    return self.MAIL_DELAY
end

function Sales:DelaySamples()
    return MR.db and MR.db.mailDelay and MR.db.mailDelay[clientKey()] or {}
end
Sales.KEEP_AFTER = 3600
local DONE_KEEP = 2 * 86400
-- Seconds. Long enough that a sold line still in chat is never counted twice.
local LOG_KEEP = 4 * 3600

local function logSale(s, name, at)
    s.log = s.log or {}
    s.log[#s.log + 1] = { n = name, t = at }
end

local function now() return time() end

-- Why a countdown moved more than 2 min, for /amt sales.
local MOVE_MIN, MOVE_KEEP = 120, 20
local function setEta(s, r, eta, why)
    local old = r.eta
    r.eta = eta
    if s and old and math.abs(eta - old) > MOVE_MIN then
        s.moves = s.moves or {}
        s.moves[#s.moves + 1] = { t = time(), n = r.name, by = math.floor(eta - old), why = why }
        while #s.moves > MOVE_KEEP do table.remove(s.moves, 1) end
    end
end

-- "Name@Realm-Faction", nil before login.
function Sales.CharKey()
    if not MR.db then return nil end
    local name = UnitName("player")
    if not name or MR.IsSecret(name) then return nil end
    return name .. "@" .. MR:RealmKey()
end

local function store()
    local key = Sales.CharKey()
    if not key then return nil end
    MR.db.sales = MR.db.sales or {}
    local s = MR.db.sales[key]
    if not s then
        s = { list = {}, done = {} }
        MR.db.sales[key] = s
    end
    return s
end
Sales.Store = store

function Sales:Active()
    local s = store()
    return s and s.active or {}
end

local function nameOf(link, itemID)
    if type(link) == "string" then
        local n = link:match("%[(.-)%]")
        if n then return n end
    end
    return itemID and MR.Database:Name(itemID) or nil
end

-- Suffix on either side still matches ("Tundra Necklace of the Hierophant").
local function sameItem(listed, sold)
    if not listed or not sold then return false end
    if listed == sold then return true end
    local a, b = listed:lower(), sold:lower()
    return a:sub(1, #b + 4) == b .. " of " or b:sub(1, #a + 4) == a .. " of "
end
Sales.SameItem = sameItem

-- Item and price from saved auctions. Quantity waits for the AH (partial stack buys).
local function fillFromActive(s, r)
    local unit, itemID, link, same = nil, nil, nil, true
    for _, a in ipairs(s.active or {}) do
        if sameItem(nameOf(a.link, a.itemID), r.name) then
            if unit and a.unit ~= unit then same = false end
            unit, itemID, link = unit or a.unit, itemID or a.itemID, link or a.link
        end
    end
    if not itemID then return end
    r.itemID, r.link = r.itemID or itemID, r.link or link
    if same and unit then r.unit = unit end
end

local function soldPattern()
    local fmt = ERR_AUCTION_SOLD_S
    if type(fmt) ~= "string" then return nil end
    local p = fmt:gsub("%%%d?%$?s", "\001")
    p = p:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
    p = p:gsub("\001", "(.+)")
    return "^" .. p .. "$"
end

function Sales:List()
    local s = store()
    if not s then return {} end
    self:Prune()
    table.sort(s.list, function(a, b) return (a.eta or 0) < (b.eta or 0) end)
    return s.list
end

function Sales:Next()
    local t, n, value = nil, 0, 0
    for _, r in ipairs(self:List()) do
        local left = r.eta - now()
        if left > 0 then
            n = n + 1
            value = value + (r.total or 0)
            if not t or left < t then t = left end
        end
    end
    return t, n, value
end

function Sales:Prune()
    local s = store()
    if not s then return end
    local t = now()
    for i = #s.list, 1, -1 do
        local r = s.list[i]
        if not r.eta or r.eta + self.KEEP_AFTER < t then
            if r.id then s.done[r.id] = t end
            table.remove(s.list, i)
        end
    end
    for id, at in pairs(s.done) do
        if at + DONE_KEEP < t then s.done[id] = nil end
    end
    if s.log then
        for i = #s.log, 1, -1 do
            if s.log[i].t + LOG_KEEP < t then table.remove(s.log, i) end
        end
    end
end

-- Sales seen as they happened. Their countdowns use the measured delay and feed it.
local function isLive(r) return r.live or r.src == "chat" end

function Sales:OnSold(name)
    local s = store()
    if not s or not name then return end
    name = name:match("|h%[(.-)%]|h") or name
    local t = now()
    local r = { name = name, sold = t, eta = t + self:Delay(), exact = true, src = "chat", live = true }
    fillFromActive(s, r)
    table.insert(s.list, r)
    logSale(s, name, t)
    self.lastHeard = t
    MR:Fire("SALES_UPDATED")
end

-- The same sale arrives several ways (event, notice, frame1..frame10). Count each
-- way separately for a few seconds and take the max.
Sales.HEAR_WINDOW = 3
function Sales:Heard(name, via)
    if not name then return end
    name = name:match("|h%[(.-)%]|h") or name
    local g = GetTime()
    self.bursts = self.bursts or {}
    local b = self.bursts[name]
    if not b or g - b.at > self.HEAR_WINDOW then
        b = { at = g, counts = {}, made = 0 }
        self.bursts[name] = b
    end
    b.counts[via] = (b.counts[via] or 0) + 1
    if b.counts[via] > b.made then
        b.made = b.made + 1
        self:OnSold(name)
    end
end

-- Timestamps and colour codes around the name are fine.
local function soldName(text)
    Sales.loose = Sales.loose or (soldPattern() or ""):gsub("^%^", ""):gsub("%$$", "")
    if Sales.loose == "" then return nil end
    -- Cheap test first, every chat line comes through here.
    if Sales.lead == nil then
        local lead = type(ERR_AUCTION_SOLD_S) == "string" and ERR_AUCTION_SOLD_S:match("^([^%%|]+)") or ""
        Sales.lead = #lead >= 6 and lead or false
    end
    if Sales.lead and not text:find(Sales.lead, 1, true) then return nil end
    local plain = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local name = plain:match(Sales.loose)
    if not name then return nil end
    return name:match("|h%[(.-)%]|h") or name
end
Sales.SoldName = soldName

-- "17:21" or "[05:21:48 PM]" at the start of a line, within the last day.
local function lineTime(text, t)
    local h, m, sec, ampm = text:match("^%[?(%d%d?):(%d%d):?(%d*)%s*([AaPp]?[Mm]?)%]?")
    h, m = tonumber(h), tonumber(m)
    if not h or not m or h > 23 or m > 59 then return nil end
    ampm = (ampm or ""):upper()
    if ampm == "PM" and h < 12 then h = h + 12 elseif ampm == "AM" and h == 12 then h = 0 end
    local d = date("*t", t)
    d.hour, d.min, d.sec = h, m, tonumber(sec) or 0
    local at = time(d)
    if at > t + 60 then at = at - 86400 end
    return at
end

-- Retail only.
local function bufferTime(f, j, text)
    local buf = f.historyBuffer
    if type(buf) ~= "table" or type(buf.GetEntryAtIndex) ~= "function" then return nil end
    local ok, at = pcall(function()
        local e = buf:GetEntryAtIndex(j)
        if type(e) ~= "table" or e.message ~= text or type(e.timestamp) ~= "number" then return nil end
        local ago = GetTime() - e.timestamp
        if ago < 0 or ago > 86400 then return nil end
        return time() - math.floor(ago)
    end)
    return ok and at or nil
end

-- Catches sales the live listeners missed. At 10s a fresh line is seconds old;
-- on the first check after login, pre-/reload lines count "within the hour".
Sales.CHECK_EVERY = 10
function Sales:CheckChat()
    local s = store()
    if not s then return 0 end
    self:Prune()
    local t = now()
    local recent = self.lastCheckAt and t - self.lastCheckAt <= self.CHECK_EVERY * 3
    self.lastCheckAt = t
    self.lineCount = self.lineCount or {}
    -- Same message can show in several windows; use the one with the most.
    local best = {}
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        local f = _G["ChatFrame" .. i]
        if f and f.GetNumMessages and f.GetMessageInfo then
            local ok, n = pcall(f.GetNumMessages, f)
            if ok and type(n) == "number" then
                local here = {}
                for j = 1, n do
                    local okM, text = pcall(f.GetMessageInfo, f, j)
                    if okM and type(text) == "string" and not MR.IsSecret(text) then
                        local name = soldName(text)
                        if name then
                            here[name] = here[name] or {}
                            table.insert(here[name], lineTime(text, t) or bufferTime(f, j, text) or false)
                        end
                    end
                end
                for name, lines in pairs(here) do
                    if not best[name] or #lines > #best[name] then best[name] = lines end
                end
            end
        end
    end
    local added = 0
    for name, lines in pairs(best) do
        local have = 0
        for _, e in ipairs(s.log or {}) do if e.n == name then have = have + 1 end end
        -- An old line still on screen after its sale aged out of the log isn't new.
        local from = have + 1
        if recent then from = math.max(from, (self.lineCount[name] or 0) + 1) end
        for k = from, #lines do
            local at = lines[k]
            if at and t - at > self:Delay() + self.KEEP_AFTER then
            elseif at then
                table.insert(s.list, { name = name, sold = at, eta = at + self:Delay(), exact = true, src = "history" })
                logSale(s, name, at)
                added = added + 1
            elseif recent then
                local at2 = t - math.floor(self.CHECK_EVERY / 2)
                table.insert(s.list, { name = name, sold = at2, eta = at2 + self:Delay(), exact = true, src = "recent", live = true })
                logSale(s, name, at2)
                added = added + 1
            else
                table.insert(s.list, { name = name, sold = t, eta = t + self:Delay(), src = "history" })
                logSale(s, name, t)
                added = added + 1
            end
        end
        self.lineCount[name] = #lines
    end
    for name in pairs(self.lineCount) do
        if not best[name] then self.lineCount[name] = nil end
    end
    if added > 0 then
        for _, r in ipairs(s.list) do
            if not r.id and not r.itemID then fillFromActive(s, r) end
        end
    end
    if added > 0 and recent then
        MR:Fire("SALES_UPDATED")
    elseif added > 0 then
        MR:Notice(string.format("Found %d sold auction%s in chat - %s countdown started (Auctions tab).",
            added, added == 1 and "" or "s", added == 1 and "its" or "their"))
        MR:Fire("SALES_UPDATED")
    end
    return added
end

local SOURCE = {
    chat = "seen when it sold", recent = "found in chat seconds after it sold",
    history = "found in chat", ah = "time from the auction house",
}
function Sales:Report()
    local list = self:List()
    MR:Print(string.format("Sold auctions waiting for the mailbox: %d.  Sold message %s.", #list,
        soldPattern() and "recognised" or "NOT available on this client"))
    for _, r in ipairs(list) do
        local left = r.eta - now()
        MR:Print(string.format("  %s%s - sold %s, %s (%s%s)", r.name or "?", r.qty and (" x" .. r.qty) or "",
            r.sold and date("%H:%M:%S", r.sold) or "?",
            left > 0 and ((r.exact and "mail in " or "mail within ") .. Sales.Countdown(left) .. " at " .. date("%H:%M", r.eta)) or "in your mailbox",
            SOURCE[r.src or ""] or "seen sold at the auction house, time approximate",
            r.id and ", matched to the auction house" or ""))
    end
    if self.lastHeard then MR:Print("  Last sold message heard " .. MR.Ago(self.lastHeard) .. ".") end
    local s = store()
    if s and s.moves and #s.moves > 0 then
        MR:Print("  Countdowns moved:")
        for _, m in ipairs(s.moves) do
            MR:Print(string.format("    %s: %s %s %s (%s)", MR.Ago(m.t), m.n or "?",
                m.by < 0 and "sooner by" or "later by", Sales.Countdown(math.abs(m.by)), m.why or "?"))
        end
    end
    local d = self:DelaySamples()
    local parts = {}
    for _, v in ipairs(d) do parts[#parts + 1] = Sales.Countdown(v) end
    MR:Print(string.format("  Mail delay used: %s%s.", Sales.Countdown(self:Delay()),
        #d > 0 and ("  (measured on this client: " .. table.concat(parts, ", ") .. ")") or "  (Blizzard's one hour - not measured yet)"))
end

function Sales:AddDelaySample(took)
    local s = store()
    if not s then return end
    MR.db.mailDelay = MR.db.mailDelay or {}
    local d = MR.db.mailDelay[clientKey()] or {}
    MR.db.mailDelay[clientKey()] = d
    d[#d + 1] = math.floor(took)
    while #d > LEARN_KEEP do table.remove(d, 1) end
    local delay = self:Delay()
    for _, r in ipairs(s.list) do
        if r.exact and isLive(r) and not r.arrived then setEta(s, r, r.sold + delay, "measured mail delay") end
    end
    MR:Fire("SALES_UPDATED")
end

-- Sale mail lasts 30 days, so days left gives arrival time. Matching a live-seen
-- sale measures the real delay.
Sales.MAIL_DAYS = 30
function Sales:ReadMailbox()
    local s = store()
    if not s or type(GetInboxNumItems) ~= "function" or type(GetInboxInvoiceInfo) ~= "function" then return 0 end
    local ok, n, total = pcall(GetInboxNumItems)
    if not ok or type(n) ~= "number" then return 0 end
    local t = now()
    local mails = {}
    for i = 1, n do
        local okH, _, _, _, _, _, _, daysLeft = pcall(GetInboxHeaderInfo, i)
        local okI, kind, name = pcall(GetInboxInvoiceInfo, i)
        if okH and okI and kind == "seller" and type(name) == "string" and not MR.IsSecret(name)
            and type(daysLeft) == "number" and daysLeft > 0 and daysLeft <= self.MAIL_DAYS then
            mails[#mails + 1] = { name = name, at = t - math.floor((self.MAIL_DAYS - daysLeft) * 86400) }
        end
    end
    local found = 0
    for _, m in ipairs(mails) do
        local used = false
        for _, r in ipairs(s.list) do
            if r.mailAt and sameItem(m.name, r.name) and math.abs(r.mailAt - m.at) <= 120 then used = true end
        end
        if not used then
            -- Same item, sold 5 min to 2 h before arrival, nearest the usual delay.
            local best, bestGap
            for _, r in ipairs(s.list) do
                if not r.mailAt and sameItem(m.name, r.name) and r.sold then
                    local took = m.at - r.sold
                    if took >= 5 * 60 and took <= 2 * 3600 then
                        local gap = math.abs(took - self:Delay())
                        if not best or gap < bestGap then best, bestGap = r, gap end
                    end
                end
            end
            if best then
                best.mailAt, best.arrived = m.at, m.at
                setEta(s, best, m.at, "seen in your mailbox")
                if best.exact and isLive(best) then self:AddDelaySample(m.at - best.sold) end
                found = found + 1
            end
        end
    end
    local taken = self:MoneyTaken(s, mails, n, total, t)
    if found > 0 or taken > 0 then MR:Fire("SALES_UPDATED") end
    return found
end

-- Mail seen before and now gone was collected; so was overdue money with no mail.
-- Skip when the inbox has more than the game shows.
Sales.TAKEN_GRACE = 15 * 60
function Sales:MoneyTaken(s, mails, n, total, t)
    if type(total) == "number" and total > n then return 0 end
    local function hasMail(r, exactAt)
        for _, m in ipairs(mails) do
            if sameItem(m.name, r.name) and (not exactAt or math.abs(m.at - exactAt) <= 120) then return true end
        end
        return false
    end
    local removed = 0
    for i = #s.list, 1, -1 do
        local r = s.list[i]
        local gone
        if r.mailAt then
            gone = not hasMail(r, r.mailAt)
        elseif r.eta and r.eta + self.TAKEN_GRACE < t then
            gone = not hasMail(r)
        end
        if gone then
            if r.id then s.done[r.id] = t end
            table.remove(s.list, i)
            removed = removed + 1
        end
    end
    return removed
end
MR:On("MAIL_SHOW", function() pcall(Sales.ReadMailbox, Sales) end)
MR:On("MAIL_INBOX_UPDATE", function() pcall(Sales.ReadMailbox, Sales) end)

MR:On("PLAYER_ENTERING_WORLD", function()
    C_Timer.After(5, function() pcall(Sales.CheckChat, Sales) end)
end)
-- Pre-2.7.4 delay samples included unrelated mail. Drop once.
MR:On("PLAYER_LOGIN", function()
    if not MR.db then return end
    if not MR.db.mailDelay274 then
        MR.db.mailDelay274 = true
        MR.db.mailDelay = nil
    end
end)

function Sales:OnOwned(owned)
    local s = store()
    if not s then return end
    self:Prune()
    local t = now()
    local byID, inList = {}, {}
    for _, r in ipairs(s.list) do if r.id then byID[r.id] = r end end
    for _, a in ipairs(owned) do
        if a.auctionID then inList[a.auctionID] = true end
        if a.sold and a.auctionID and not s.done[a.auctionID] then
            local rec = byID[a.auctionID]
            if not rec then
                local name = nameOf(a.link, a.itemID)
                -- Several of the same item: the one due closest to the AH's time left, else the
                -- oldest not yet due.
                local due = type(a.timeLeft) == "number" and a.timeLeft >= 0 and (t + a.timeLeft) or nil
                local function better(r, cur)
                    if not cur then return true end
                    if due then return math.abs(r.eta - due) < math.abs(cur.eta - due) end
                    local rOpen, cOpen = r.eta > t, cur.eta > t
                    if rOpen ~= cOpen then return rOpen end
                    return r.sold < cur.sold
                end
                for _, r in ipairs(s.list) do
                    if not r.id and sameItem(name, r.name) and better(r, rec) then rec = r end
                end
                if not rec then
                    rec = { name = name, sold = t, eta = t + self:Delay() }
                    table.insert(s.list, rec)
                    logSale(s, name, t)
                end
                rec.id, rec.itemID, rec.qty, rec.total, rec.link = a.auctionID, a.itemID, a.qty, a.buyout, a.link
                byID[a.auctionID] = rec
            end
            local left = a.timeLeft
            if type(left) == "number" and left >= 0 and left <= math.max(self:Delay(), self.MAIL_DELAY) + 120 and not rec.arrived then
                if isLive(rec) and rec.exact then
                    if not rec.measured then
                        rec.measured = true
                        local took = t + left - rec.sold
                        if took >= 5 * 60 and took <= 2 * 3600 then self:AddDelaySample(took) end
                    end
                elseif not rec.exact then
                    setEta(s, rec, t + left, "auction house time left")
                    rec.exact, rec.src = true, "ah"
                    rec.sold = rec.eta - self:Delay()
                end
            end
        end
    end
    -- Saved so undercut checks work away from the AH.
    s.seen = s.seen or {}
    local active = {}
    for _, a in ipairs(owned) do
        if not a.sold and a.auctionID then
            s.seen[a.auctionID] = s.seen[a.auctionID] or t
            active[#active + 1] = {
                auctionID = a.auctionID, itemID = a.itemID, link = a.link, qty = a.qty, unit = a.unit,
                buyout = a.buyout, bid = a.bid, ends = a.timeLeft and (t + a.timeLeft) or nil, seen = s.seen[a.auctionID],
            }
        end
    end
    for id in pairs(s.seen) do
        if not inList[id] then s.seen[id] = nil end
    end
    s.active = active
    -- An "approx" sale the AH doesn't list as sold was already mailed. Only on clients
    -- that list sold auctions.
    local soldNames, anySold = {}, false
    for _, a in ipairs(owned) do
        if a.sold then
            anySold = true
            local n = nameOf(a.link, a.itemID)
            if n then soldNames[n] = true end
        end
    end
    if anySold then s.listShowsSold = true end
    if s.listShowsSold then
        for i = #s.list, 1, -1 do
            local r = s.list[i]
            local listedSold = false
            for n in pairs(soldNames) do if sameItem(n, r.name) then listedSold = true break end end
            if not r.id and not r.exact and r.src == "history" and r.name and not listedSold then
                table.remove(s.list, i)
            end
        end
    end
    for i = #s.list, 1, -1 do
        local r = s.list[i]
        if r.id and not inList[r.id] then
            s.done[r.id] = t
            table.remove(s.list, i)
        end
    end
    MR:Fire("SALES_UPDATED")
end

function Sales:CheckArrivals()
    local s = store()
    if not s then return end
    local t, n, value = now(), 0, 0
    for _, r in ipairs(s.list) do
        if not r.told and r.eta <= t then
            r.told = true
            if r.eta + self.KEEP_AFTER > t then
                n, value = n + 1, value + (r.total or 0)
            end
        end
    end
    if n == 1 then
        MR:Notice("Money from a sold auction should now be in your mailbox" .. (value > 0 and (" (" .. MR.Money(value) .. ")") or "") .. ".")
    elseif n > 1 then
        MR:Notice(string.format("Money from %d sold auctions should now be in your mailbox%s.", n,
            value > 0 and (" (" .. MR.Money(value) .. ")") or ""))
    end
    if n > 0 then MR:Fire("SALES_UPDATED") end
end

MR:On("CHAT_MSG_SYSTEM", function(msg)
    if MR.IsSecret(msg) or type(msg) ~= "string" then return end
    Sales.pattern = Sales.pattern or soldPattern()
    local name = Sales.pattern and msg:match(Sales.pattern)
    if name then Sales:Heard(name, "event") end
end)

-- Newer AH clients send the sold message this way.
MR:On("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", function(...)
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if not MR.IsSecret(v) and type(v) == "string" then
            local name = soldName(v)
            if name then return Sales:Heard(name, "notice") end
        end
    end
end)

-- Read-only hook on AddMessage. Chat addons may replace it later, so the new one
-- gets hooked too; each hook counts as its own way (see Heard).
local hooked, hooks = {}, {}
function Sales.HookChat()
    if not hooksecurefunc then return end
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        local f = _G["ChatFrame" .. i]
        if f and type(f.AddMessage) == "function" and hooked[f] ~= f.AddMessage then
            hooks[f] = (hooks[f] or 0) + 1
            local via = "frame" .. i .. "#" .. hooks[f]
            hooksecurefunc(f, "AddMessage", function(_, text)
                if MR.IsSecret(text) or type(text) ~= "string" or not MR.db then return end
                local ok, name = pcall(soldName, text)
                if ok and name then pcall(Sales.Heard, Sales, name, via) end
            end)
            hooked[f] = f.AddMessage
        end
    end
end
MR:On("PLAYER_LOGIN", function() pcall(Sales.HookChat) end)

local ticker = CreateFrame("Frame")
local nextCheck = 0
ticker:SetScript("OnUpdate", function()
    local t = GetTime()
    if t < nextCheck then return end
    nextCheck = t + Sales.CHECK_EVERY
    if not MR.db then return end
    pcall(Sales.CheckArrivals, Sales)
    pcall(Sales.HookChat)
    if Sales.lastCheckAt then pcall(Sales.CheckChat, Sales) end
end)

-- 42:15, or 1:02:15
function Sales.Countdown(sec)
    sec = math.max(0, math.floor(sec))
    local h, m, s = math.floor(sec / 3600), math.floor(sec % 3600 / 60), sec % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
    return string.format("%d:%02d", m, s)
end
