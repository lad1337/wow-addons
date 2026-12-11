-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Advanced Market Tool: core namespace, saved variables, events, and shared helpers.
local ADDON_NAME, MR = ...
_G.AdvancedMarketTool = MR

MR.name = ADDON_NAME
MR.version = "2.8"

local DAY = 86400

-- Retail (12.x) and Forever (1.60.x) share the modern AH API.
local _, _, _, tocVersion = GetBuildInfo()
MR.toc = tocVersion or 0
MR.isRetail = MR.toc >= 100000
MR.isForever = MR.toc >= 16000 and MR.toc < 20000

MR.defaults = {
    tooltip = true,
    tooltipStack = true,
    tooltipVendor = true,
    tooltipAdvice = true,    -- "Sell on AH" / "Vendor it"
    tooltipPost = true,
    tooltipHistory = true,   -- 7-day average and trend
    tooltipAge = true,
    tooltipShift = false,
    tooltipCraft = true,
    craftPanel = true,
    craftOverlay = true,
    replaceAH = true,
    detailHoverTips = false,
    openWithAH = true,
    shopPopup = true,
    pendingPopup = true,
    altClickSell = true,
    ahTab = "browse",
    ahCut = 0.05,
    fontScale = 1.15,
    fontFace = "default",    -- default, lato, poppins, arial, lsm:<name>
    uiStyle = "modern",      -- modern, classic (needs /reload)
    defaultAH = false,       -- needs /reload
    tooltipFontFace = false,
    tooltipScale = 1.15,
    autoScan = true,
    autoRescan = true,
    skipFreshScan = true,    -- skip while most prices < 2h old, unless our own scan is > 45 min old
    undercutAlert = true,
    priceDropAlert = true,   -- 10% under what you paid
    chatMessages = true,     -- the chat lines we say on our own (MR:Notice)
    tooltipMine = true,
    historyDays = 90,
    scanBudgetMs = 8,        -- per frame
    share = "realm",         -- "off", "guild", "realm"
    shareBuys = true,
    auctionatorPrices = true, -- only while Auctionator isn't installed
    shareAge = 6,            -- hours
    minimap = { hide = false, angle = 215 },
    hideSoulbound = false,
    bagHideSaved = true,
    bagHideQuest = true,
    frame = nil,
}

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local listeners = {}

function MR:On(event, fn)
    if MR.standDown then return end -- AMT Core: AMT itself is running
    if not listeners[event] then
        listeners[event] = {}
        -- Unknown events throw on some clients.
        pcall(eventFrame.RegisterEvent, eventFrame, event)
    end
    table.insert(listeners[event], fn)
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = listeners[event]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], ...)
        if not ok then MR:Debug(event .. ": " .. tostring(err)) end
    end
end)

-- Internal message bus.
local callbacks = {}
function MR:RegisterCallback(name, fn)
    callbacks[name] = callbacks[name] or {}
    table.insert(callbacks[name], fn)
end
function MR:Fire(name, ...)
    local list = callbacks[name]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], ...)
        if not ok then MR:Debug(name .. ": " .. tostring(err)) end
    end
end

---------------------------------------------------------------------------
-- Printing
---------------------------------------------------------------------------
local PREFIX = "|cff3987e5Advanced Market Tool|r: "
function MR:Print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. table.concat(parts, " "))
end
-- Lines we say on our own, not in reply to a click. Settings can turn them off.
function MR:Notice(...)
    local s = self.db and self.db.settings
    if s and s.chatMessages == false then return end
    self:Print(...)
end

MR.debugLog = {}
function MR:Debug(msg)
    table.insert(self.debugLog, date("%H:%M:%S") .. " " .. tostring(msg))
    if #self.debugLog > 50 then table.remove(self.debugLog, 1) end
    if self.db and self.db.settings.debug then self:Print("|cff888888" .. tostring(msg) .. "|r") end
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
function MR.IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

function MR.Today()
    return math.floor(time() / DAY)
end
MR.DAY = DAY

local GOLD_ICON = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t"
local SILVER_ICON = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t"
local COPPER_ICON = "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t"

local function commas(n)
    local s = tostring(n)
    local formatted, k = s, 0
    repeat
        formatted, k = formatted:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
    until k == 0
    return formatted
end
MR.Commas = commas

-- 12g 34s 56c. Copper dropped above 100g.
function MR.Money(copper, noIcons)
    if not copper then return "|cff666666--|r" end
    if copper < 0 then return "-" .. MR.Money(-copper, noIcons) end
    copper = math.floor(copper + 0.5)
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local gi, si, ci = GOLD_ICON, SILVER_ICON, COPPER_ICON
    if noIcons then
        gi, si, ci = "|cffffd100g|r", "|cffc7c7cfs|r", "|cffeda55fc|r"
    end
    local out = {}
    if g > 0 then out[#out + 1] = commas(g) .. gi end
    if s > 0 or (g > 0 and c > 0 and g < 100) then out[#out + 1] = s .. si end
    if (c > 0 and g < 100) or #out == 0 then out[#out + 1] = c .. ci end
    return table.concat(out, " ")
end

-- Compact money for axis labels: 1.2kg, 35g, 4.5s, 80c
function MR.MoneyShort(copper)
    if not copper then return "" end
    if copper >= 10000000 then return string.format("%.1fkg", copper / 10000000) end
    if copper >= 10000 then
        local g = copper / 10000
        if g >= 100 then return string.format("%dg", math.floor(g + 0.5)) end
        return (string.format("%.1fg", g):gsub("%.0g", "g"))
    end
    if copper >= 100 then return (string.format("%.1fs", copper / 100):gsub("%.0s", "s")) end
    return string.format("%dc", math.floor(copper + 0.5))
end

function MR.Ago(ts)
    if not ts then return "never" end
    local d = time() - ts
    if d < 60 then return "just now" end
    if d < 3600 then return math.floor(d / 60) .. "m ago" end
    if d < DAY then return math.floor(d / 3600) .. "h ago" end
    return math.floor(d / DAY) .. "d ago"
end

-- "3:42 PM" today, else "Nov 20 3:42 PM".
function MR.TimeOfDay(ts)
    if not ts then return "never" end
    local clock = date("%I:%M %p", ts):gsub("^0", "")
    if date("%Y%m%d", ts) == date("%Y%m%d") then return clock end
    return (date("%b %d", ts):gsub(" 0", " ")) .. " " .. clock
end

-- "45 min", "1.5 hours", "12 hours"
function MR.Watched(minutes)
    minutes = math.floor((minutes or 0) + 0.5)
    if minutes < 90 then return minutes .. " min" end
    local h = minutes / 60
    if h < 10 then return (string.format("%.1f", h):gsub("%.0$", "")) .. " hours" end
    return math.floor(h + 0.5) .. " hours"
end

function MR.Clock(seconds)
    seconds = math.max(0, math.floor(seconds))
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

function MR.ItemID(item)
    if type(item) == "number" then return item end
    if type(item) ~= "string" then return nil end
    local id = item:match("item:(%d+)")
    return id and tonumber(id) or tonumber(item)
end

local GetItemInfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
-- Cached forever once loaded. Shared table: don't modify it.
local itemInfoCache = {}
function MR.ItemInfo(itemID)
    if not itemID then return nil end
    local cached = itemInfoCache[itemID]
    if cached then return cached end
    local ok, name, link, quality, ilvl, reqLevel, class, subclass, maxStack, equipLoc, texture, vendor, classID, subclassID, bindType =
        pcall(GetItemInfoFn, itemID)
    if not ok or not name then return nil end
    local info = {
        name = name, link = link, quality = quality, ilvl = ilvl, reqLevel = reqLevel,
        class = class, subclass = subclass, maxStack = maxStack, texture = texture,
        vendor = vendor, classID = classID, subclassID = subclassID, bindType = bindType, equipLoc = equipLoc,
    }
    itemInfoCache[itemID] = info
    return info
end

-- GetItemStats key -> label ("ITEM_MOD_SPIRIT_SHORT", "RESISTANCE4_NAME").
local RESISTANCES = { "Holy", "Fire", "Nature", "Frost", "Shadow", "Arcane" }
function MR.StatLabel(key)
    local label = _G[key]
    if type(label) == "string" and label ~= "" then return label end
    local school = key:match("^RESISTANCE(%d)_NAME$")
    if school and RESISTANCES[tonumber(school)] then return RESISTANCES[tonumber(school)] .. " Resistance" end
    return (key:gsub("^ITEM_MOD_", ""):gsub("_SHORT$", ""):gsub("_", " "):lower())
end

-- Icons don't wait on the server like names do.
function MR.ItemIcon(itemID)
    if not itemID then return nil end
    local get = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
    if not get then return nil end
    local ok, icon = pcall(get, itemID)
    return ok and icon or nil
end

function MR.RequestItem(itemID)
    if C_Item and C_Item.RequestLoadItemDataByID then
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
end

function MR.QualityColor(q)
    local c = (ITEM_QUALITY_COLORS and q and ITEM_QUALITY_COLORS[q])
    if c then return c.r, c.g, c.b, c.hex or "|cffffffff" end
    return 1, 1, 1, "|cffffffff"
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
local function applyDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if type(v) == "table" then
            if type(target[k]) ~= "table" then target[k] = {} end
            applyDefaults(target[k], v)
        elseif target[k] == nil then
            target[k] = v
        end
    end
end

-- Nil around loading screens, when the game returns nothing or "".
function MR.RealmName()
    local realm = GetNormalizedRealmName and GetNormalizedRealmName()
    if MR.IsSecret(realm) then return realm end
    if type(realm) ~= "string" or realm == "" then
        realm = GetRealmName and GetRealmName()
        if MR.IsSecret(realm) then return realm end
        realm = MR.NormRealm(realm)
    end
    if type(realm) ~= "string" or realm == "" then return nil end
    return realm
end

local function charName()
    local n = UnitName and UnitName("player")
    if type(n) ~= "string" or MR.IsSecret(n) or n == "" then return nil end
    return n
end
-- Forever can go a whole session without a realm name. Use the last one
-- seen for this character, else guess from the biggest saved server market.
function MR.SavedRealm()
    local db = MR.db
    if not db then return nil end
    local n = charName()
    local saved = n and db.charRealm and db.charRealm[n]
    if saved then return saved end
    if not (MR.isForever and type(db.markets) == "table") then return nil end
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    if type(faction) ~= "string" or MR.IsSecret(faction) then return nil end
    local best, bestN, groups = nil, -1, {}
    for k, m in pairs(db.markets) do
        local realm, f = k:match("^(.+)%-([^%-]+)$")
        if realm and f == faction and realm:find("%d") and realm:find("%a") then
            groups[MR.ForeverMarket(k)] = true
            local count = 0
            for _ in pairs(type(m) == "table" and m.items or {}) do count = count + 1 end
            if count > bestN then best, bestN = realm, count end
        end
    end
    local distinct = 0
    for _ in pairs(groups) do distinct = distinct + 1 end
    if distinct == 1 then return best end
    return nil
end

-- Keys per-character data. Retail AH is cross-faction, so realm only;
-- elsewhere realm-faction.
function MR:RealmKey()
    local realm = MR.RealmName()
    if not realm then realm = MR.SavedRealm() end
    -- Save even a guessed name: after the merge there's nothing left to guess from.
    if realm and not MR.IsSecret(realm) then
        local n, db = charName(), MR.db
        if n and db then
            db.charRealm = db.charRealm or {}
            if db.charRealm[n] ~= realm then db.charRealm[n] = realm end
        end
    end
    realm = realm or "Unknown"
    if MR.IsSecret(realm) then realm = MR.isForever and "Forever" or "Realm" end
    if MR.isRetail then return realm end
    local faction = UnitFactionGroup("player") or "Neutral"
    if MR.IsSecret(faction) then faction = "Neutral" end
    return realm .. "-" .. faction
end

-- "Aerie Peak" -> "AeriePeak"
function MR.NormRealm(name)
    return type(name) == "string" and (name:gsub("[%s%-]", "")) or nil
end

-- Sorted, own realm included. Retail only; elsewhere just our realm.
function MR:ConnectedRealms()
    local own = self:RealmKey()
    if not MR.isRetail then return { own } end
    local list, seen = {}, {}
    local ok, realms = pcall(GetAutoCompleteRealms or function() return nil end)
    if ok and type(realms) == "table" then
        for _, r in ipairs(realms) do
            local n = not MR.IsSecret(r) and MR.NormRealm(r)
            if n and n ~= "" and not seen[n] then seen[n] = true; list[#list + 1] = n end
        end
    end
    local mine = MR.NormRealm(own)
    if mine and not seen[mine] then list[#list + 1] = mine end
    table.sort(list)
    return list
end

-- Forever: one AH per region/ruleset/faction, but players who trade together
-- see different server names. Strip the digits:
-- "CAMWOWUS1Realm7PvE-Horde" -> "CAMWOWUSRealmPvE-Horde".
function MR.ForeverMarket(realmKey)
    if type(realmKey) ~= "string" then return nil end
    local realm, faction = realmKey:match("^(.+)%-([^%-]+)$")
    if not realm then return realmKey end
    local shared = realm:gsub("%d+", "")
    if shared == "" then return realmKey end
    return shared .. "-" .. faction
end

-- "Forever PvE - Horde"; ServerLabel gives "server US1-7".
function MR.ForeverLabel(key)
    local realm, faction = (key or ""):match("^(.*)%-([^%-]+)$")
    if not realm then return key end
    if realm == "" or realm == "Unknown" then return "Forever (realm unknown) - " .. faction end
    local ruleset = realm:match("[Rr]ealm%d*(%a+)$")
    if ruleset then return "Forever " .. ruleset .. " - " .. faction end
    return key
end
function MR.ServerLabel(realm)
    if type(realm) ~= "string" then return tostring(realm) end
    local region, cluster, server = realm:match("^CAMWOW(%a%a)(%d*)[Rr]ealm(%d+)")
    if region then return "server " .. region .. cluster .. "-" .. server end
    return realm
end

-- Retail: first realm (A-Z) of the connected group, so the whole group
-- shares one key. Fixed at login.
function MR:MarketKey()
    if self.marketKey then return self.marketKey end
    if MR.isForever then return MR.ForeverMarket(self:RealmKey()) end
    if not MR.isRetail then return self:RealmKey() end
    local own = self:RealmKey()
    if own == "Realm" then return own end -- realm name hidden: don't guess
    return self:ConnectedRealms()[1] or own
end

-- "Area52 + 2 connected realms"
function MR:MarketLabel()
    if self.marketKey and self.marketLabel then return self.marketLabel end
    local key = self:MarketKey()
    local label = key
    if MR.isRetail then
        local n = #self:ConnectedRealms() - 1
        if n > 0 then label = key .. " + " .. n .. " connected realm" .. (n == 1 and "" or "s") end
    elseif MR.isForever then
        label = MR.ForeverLabel(key)
    end
    if self.marketKey then self.marketLabel = label end
    return label
end

MR:On("ADDON_LOADED", function(name)
    if name ~= ADDON_NAME then return end
    -- Old addon name was "Market Review".
    if not AMTCoreDB and type(MarketReviewDB) == "table" then
        AMTCoreDB = MarketReviewDB
    end
    MarketReviewDB = nil
    AMTCoreDB = AMTCoreDB or {}
    local db = AMTCoreDB
    db.version = 1
    db.settings = db.settings or {}
    applyDefaults(db.settings, MR.defaults)
    -- Pre-2.4.0 defaulted to Guild; move those to Realm once.
    if not db.settings.realmShareDefault then
        db.settings.realmShareDefault = true
        if db.settings.share == "guild" then db.settings.share = "realm" end
    end
    db.markets = db.markets or {}
    MR.db = db
    MR:Fire("DB_READY")
end)

local function openMarket()
    MR.marketKey, MR.marketLabel = nil, nil
    MR.marketKey = MR:MarketKey()
    -- Pre-2.6 saved per realm; pre-2.6.1 Forever saved per server.
    if MR.isRetail then MR.Database:MergeConnected(MR.marketKey, MR:ConnectedRealms()) end
    if MR.isForever then MR.Database:MergeForever(MR.marketKey) end
    MR.market = MR.Database:GetMarket(MR.marketKey)
    MR.Database:Prune()
    MR:Fire("MARKET_READY")
end

-- Wait up to 10s for a realm name rather than open the wrong market.
MR:On("PLAYER_LOGIN", function()
    local tries = 0
    local function try()
        tries = tries + 1
        if MR.RealmName() or MR.SavedRealm() or tries > 40 or not (C_Timer and C_Timer.After) then
            openMarket()
        else
            C_Timer.After(0.25, try)
        end
    end
    try()
end)

---------------------------------------------------------------------------
-- Slash commands and addon compartment
---------------------------------------------------------------------------
SLASH_ADVANCEDMARKETTOOL1 = "/amt"
SLASH_ADVANCEDMARKETTOOL2 = "/mr"
SLASH_ADVANCEDMARKETTOOL3 = "/advancedmarket"
SlashCmdList.ADVANCEDMARKETTOOL = function(msg)
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if msg == "scan" then
        MR.Scanner:StartFullScan(true)
    elseif msg == "bags" or msg == "quick" then
        MR.Bags:UpdatePrices()
    elseif msg == "stop" then
        MR.Scanner:Stop("Scan stopped.")
    elseif msg == "status" then
        MR.Scanner:Report()
    elseif msg == "sales" then
        MR.Sales:CheckChat()
        MR.Sales:Report()
    elseif msg == "buys" then
        MR.Buys:Report()
    elseif msg == "version" or msg == "ver" then
        MR:Print("Advanced Market Tool " .. tostring(MR.version))
    elseif msg == "share" or msg == "share status" then
        MR.Share:Report()
    elseif msg == "network" or msg == "net" then
        if MR.NetMap then MR.NetMap:Toggle() end
    elseif msg == "settings" or msg == "options" or msg == "config" then
        MR:ToggleWindow("settings")
    elseif msg == "ideas" then
        MR:OpenView("sell", "ideas")
    elseif msg == "sell" then
        MR:OpenView("sell", "sell")
    elseif msg == "pending" then
        if MR.PendingWindow then MR.PendingWindow:Open(true) end
    elseif msg == "mybags" then
        MR:ToggleWindow("bags")
    elseif msg == "watch" or msg == "watchlist" or msg == "shop" or msg == "shopping" or msg == "list" or msg == "lists" then
        MR:OpenView("lists", "list")
    elseif msg == "queue" or msg == "craft" or msg == "crafting" then
        MR:OpenView("lists", "queue")
    elseif msg == "rules" or msg == "rule" then
        MR:OpenView("bags", "rules")
    elseif msg == "expired" or msg == "earnings" or msg == "purchases" then
        MR:OpenView("auctions", msg)
    elseif msg == "minimap" then
        MR.db.settings.minimap.hide = not MR.db.settings.minimap.hide
        MR:Fire("SETTINGS_CHANGED")
    elseif msg == "debug" then
        MR.db.settings.debug = not MR.db.settings.debug
        MR:Print("debug", MR.db.settings.debug and "on" or "off")
        for _, line in ipairs(MR.debugLog) do MR:Print(line) end
    elseif msg == "help" then
        MR:Print("/amt - toggle window")
        MR:Print("/amt settings - settings (including Default Style Auction House)")
        MR:Print("/amt scan - full auction house scan (AH must be open)")
        MR:Print("/amt bags - price the items on your My Bags list (at the AH: searches it; elsewhere: asks other players)")
        MR:Print("/amt stop - stop the current scan")
        MR:Print("/amt status - what the scanner sees (for troubleshooting)")
        MR:Print("/amt sales - sold auctions and when their money reaches your mailbox")
        MR:Print("/amt share - price sharing status")
        MR:Print("/amt network - the sharing network map (also the icon by the close button)")
        MR:Print("/amt version - which version of Advanced Market Tool you have")
        MR:Print("/amt buys - purchases collected from players using the addon")
        MR:Print("/amt sell - the Sell tab")
        MR:Print("/amt pending - your pending posts (set up away from the auction house)")
        MR:Print("/amt ideas - what to sell, deals and best sellers")
        MR:Print("/amt mybags - value of everything in your bags")
        MR:Print("/amt lists - My Lists: your watchlist and shopping list (also /amt watch, /amt shop)")
        MR:Print("/amt queue - your crafting queue")
        MR:Print("/amt rules - your posting rules")
        MR:Print("/amt earnings, /amt purchases, /amt expired - your auction records")
        MR:Print("/amt minimap - toggle minimap button")
    elseif msg ~= "" then
        MR:ToggleWindow("browse", msg)
    else
        MR:ToggleWindow()
    end
end

function AdvancedMarketTool_OnCompartmentClick()
    MR:ToggleWindow()
end
function AdvancedMarketTool_OnCompartmentEnter(_, button)
    GameTooltip:SetOwner(button or UIParent, "ANCHOR_LEFT")
    GameTooltip:AddLine("Advanced Market Tool")
    GameTooltip:AddLine("Click to open the market window.", 1, 1, 1)
    GameTooltip:Show()
end
function AdvancedMarketTool_OnCompartmentLeave()
    GameTooltip:Hide()
end

function MR:ReplacesAH()
    local s = self.db and self.db.settings
    if not s then return false end
    return s.replaceAH or (self.DefaultAH ~= nil and self.DefaultAH:Active()) or false
end

function MR:ToggleWindow(tab, search)
    if not self.MainFrame then return end
    self.MainFrame:Toggle(tab, search)
end

function MR:OpenView(tab, view)
    local Main = self.MainFrame
    if not Main then return end
    -- Default AH mode hides our tabs.
    if self.DefaultAH and self.DefaultAH:Active() and tab ~= "settings" then
        return self.DefaultAH:Open()
    end
    Main:Create():Show()
    Main:Select(tab)
    -- Old tab names ("shopping", "ideas") still resolve.
    local real, aliasView = Main:Resolve(tab)
    local t = Main.tabs[real] and Main.tabs[real].frame
    if t and t.ShowView then t:ShowView(view or aliasView) end
end
