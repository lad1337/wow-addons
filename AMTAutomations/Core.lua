-- AMT Automations: rules that say what to do with items at the auction house,
-- on top of Advanced Market Tool (AMT). Like TradeSkillMaster's groups and
-- operations: items sit in groups, and a group has a post, a cancel and a buy
-- rule (its own, or its parent group's).
--
--   Price.lua    price expressions ("max(70% avg7, 120% vendorsell)")
--   Groups.lua   groups, their items, filters and rules
--   Decide.lua   what a rule says to do, from prices and listings (no game calls)
--   Engine.lua   a run: looks items up, builds the list, does one action per press
--   Sellers.lua  who else sells what we sell
--   Results.lua  what each group and each of its items earned, from AMT's records
--   Vendor.lua   the button at a merchant for what was bought under vendor price
--   UI.lua       the Automations tab in AMT's window
--   Options.lua  settings page
--   Chat.lua     hides "Auction created." when AMT says what was posted
--
-- The game allows one post, cancel or purchase per key press or click, so
-- nothing here acts by itself: a run works out the actions and each press of
-- "Do next" does one of them.
--
-- Nothing of Advanced Market Tool is changed on disk. Its Trade.lua does the
-- posting, cancelling and buying, so its records stay right.
--
-- /auto          the Automations tab
-- /auto preview  what would be done with saved prices (works anywhere)
-- /auto options  settings page

local ADDON_NAME, ns = ...
local MR = _G.AdvancedMarketTool
ns.MR = MR

ns.DEFAULTS = {
    doPost = true, doCancel = true, doBuy = true, -- what a run does
    budget = "",         -- most to spend per auction house visit ("" = no limit)
    reserve = "",        -- gold a purchase never goes below ("" = none)
    notice = true,       -- a chat line with what there is to do when the AH opens
    autoRun = false,     -- start checking by itself when the AH opens
    hideCreated = true,  -- no "Auction created." for posts AMT reports itself
    vendorButton = true, -- at a merchant: sell what was bought for less than it pays
    resultDays = 7,      -- how far back Results looks
    resultGraph = "profit", -- what its graphs show: profit, money, sold, or off
    showSkipped = false, -- list items the rules leave alone, with the reason
}

local PREFIX = "|cff3987e5AMT Automations|r: "
function ns.Print(msg) DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(msg)) end

function ns.Get(key)
    local v = ns.db and ns.db.settings[key]
    if v == nil then return ns.DEFAULTS[key] end
    return v
end
function ns.Set(key, value)
    ns.db.settings[key] = value
    ns.Fire("SETTINGS")
end

-- Our own small message bus: GROUPS, RUN, SETTINGS, LOG, SELLERS.
local listeners = {}
function ns.On(name, fn)
    listeners[name] = listeners[name] or {}
    table.insert(listeners[name], fn)
end
function ns.Fire(name, ...)
    for _, fn in ipairs(listeners[name] or {}) do
        local ok, err = pcall(fn, ...)
        if not ok then MR:Debug("automations " .. name .. ": " .. tostring(err)) end
    end
end

function ns.Trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

function ns.ItemName(id) return MR.Database:Name(id) or ("item " .. tostring(id)) end

---------------------------------------------------------------------------
-- History: what the button did. Newest last.
---------------------------------------------------------------------------
ns.LOG_KEEP = 400
-- group: the one it was done for (see Results.lua).
function ns.Log(kind, id, qty, unit, group)
    local log = ns.db.log
    if group then ns.db.lastGroup[id] = group end
    log[#log + 1] = { t = time(), k = kind, id = id, q = qty, u = unit }
    while #log > ns.LOG_KEEP do table.remove(log, 1) end
    ns.Fire("LOG")
end

function ns.InitDB()
    AMTAutomationsDB = type(AMTAutomationsDB) == "table" and AMTAutomationsDB or {}
    local db = AMTAutomationsDB
    db.version = 1
    db.settings = type(db.settings) == "table" and db.settings or {}
    db.groups = type(db.groups) == "table" and db.groups or {}
    db.nextID = db.nextID or 1
    db.log = type(db.log) == "table" and db.log or {}
    db.sellers = type(db.sellers) == "table" and db.sellers or {}
    db.lastGroup = type(db.lastGroup) == "table" and db.lastGroup or {}          -- itemID -> group that last did something with it
    db.vendored = type(db.vendored) == "table" and db.vendored or {}             -- sold to a merchant by our button
    db.vendoredLots = type(db.vendoredLots) == "table" and db.vendoredLots or {} -- how much of a purchase that was
    ns.db = db
    ns.Sellers:Clean()
    ns.Vendor:Clean()
end

---------------------------------------------------------------------------
-- Start-up and slash commands
---------------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:SetScript("OnEvent", function(_, _, name)
    if name ~= ADDON_NAME then return end
    f:UnregisterAllEvents()
    ns.InitDB()
    ns.Groups:Changed()
    if ns.CreateOptions then ns.CreateOptions() end
end)

function ns.OpenOptions()
    if ns.category then Settings.OpenToCategory(ns.category:GetID()) end
end

function AMTAutomations_OnAddonCompartmentClick() ns.OpenUI() end

SLASH_AMTAUTOMATIONS1 = "/auto"
SLASH_AMTAUTOMATIONS2 = "/amtauto"
SlashCmdList.AMTAUTOMATIONS = function(msg)
    msg = ns.Trim(msg):lower()
    if msg == "options" or msg == "settings" or msg == "config" then
        ns.OpenOptions()
    elseif msg == "preview" then
        ns.OpenUI("run")
        ns.Engine:Preview()
    elseif msg == "groups" then
        ns.OpenUI("groups")
    elseif msg == "sellers" then
        ns.OpenUI("sellers")
    elseif msg == "results" then
        ns.OpenUI("results")
    elseif msg == "help" then
        ns.Print("/auto - the Automations tab")
        ns.Print("/auto preview - what the rules would do with saved prices (works away from the auction house)")
        ns.Print("/auto groups - your groups and their rules")
        ns.Print("/auto sellers - who else sells what you sell")
        ns.Print("/auto results - what each group earned")
        ns.Print("/auto options - settings")
        ns.Print("A key or the mouse wheel for \"Do next\": Key Bindings > AMT Automations, or a macro with /click AMTAutomationsGoButton")
    else
        ns.OpenUI()
    end
end
