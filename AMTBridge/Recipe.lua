-- AMT Bridge: in the profession window, what you have of each reagent (bags,
-- bank, mail) and a button that puts what's missing on AMT's Shopping List.
--
-- AMT has something like it in its crafting panel, but only for recipes that
-- make an item, so not for enchants. This reads the reagents from the game.
--
-- What's missing = needed (times the "how many" box) - bags - bank - bought
-- in AMT and still in the mailbox. A missing reagent this character can craft
-- (Bolt of Linen Cloth) is replaced by its own materials, less what you have
-- of those, and so on down. What is left to buy is added on top of what the list has,
-- so two recipes that share a reagent both get theirs. What each recipe put
-- there is remembered (AMTBridgeDB.recipes), so a second click only adds what
-- is still short, never the same again.

local _, ns = ...
local MR = _G.AdvancedMarketTool -- also AMT Core's, which has no MR.Shop

local max, min = math.max, math.min
local BASIC = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic or 1
local GREY, WHITE, GREEN = "|cff888888", "|cffffffff", "|cff60e060"

local form, button, driver
local texts = {} -- reagent slot -> our line under its name
local dirty = true
local lastCrafts

local function HasList()
    return MR and MR.db and MR.Shop and MR.Shop.Get and MR.Shop.Add and true or false
end

local function Name(id)
    return MR.Database and MR.Database:Name(id)
        or C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
        or ("item " .. id)
end

-- Bags, bank, mail of one item. The game knows the bank's contents away from it.
local function Count(id)
    local bags, bank, mail = 0, 0, 0
    local L = MR.Ledger
    if L and L.HaveSplit then
        local ok, b, k = pcall(L.HaveSplit, id)
        if ok then bags, bank = b or 0, k or 0 end
    end
    if L and L.InMail then
        local ok, n = pcall(L.InMail, L, id)
        if ok and type(n) == "number" then mail = n end
    end
    return bags, bank, mail
end

local function SoulboundOnPickup(id)
    local get = C_Item and C_Item.GetItemInfo or GetItemInfo
    return get and select(14, get(id)) == 1
end

---------------------------------------------------------------------------
-- The recipe shown
---------------------------------------------------------------------------
local function RecipeID()
    local ok, info = pcall(form.GetRecipeInfo, form)
    return ok and type(info) == "table" and info.recipeID or nil
end

local function Crafts()
    local page = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
    local box = page and page.CreateMultipleInputBox
    if type(box) ~= "table" or not box.GetValue or not box:IsShown() then return 1 end
    local ok, n = pcall(box.GetValue, box)
    n = ok and tonumber(n) or 1
    return max(1, math.floor(n))
end

-- The item IDs a required slot takes (several: any of them will do), or nil.
local function SlotItems(s)
    if type(s) ~= "table" or type(s.reagents) ~= "table" then return nil end
    if s.required == false or (s.reagentType ~= nil and s.reagentType ~= BASIC) then return nil end
    if (s.quantityRequired or 0) <= 0 then return nil end
    local ids = {}
    for _, r in ipairs(s.reagents) do
        if r.itemID then ids[#ids + 1] = r.itemID end
    end
    return ids[1] and ids or nil
end

local function CountAll(ids)
    local bags, bank, mail = 0, 0, 0
    for _, id in ipairs(ids) do
        local b, k, m = Count(id)
        bags, bank, mail = bags + b, bank + k, mail + m
    end
    return bags, bank, mail
end

-- { out = what one craft makes, reagents = { { ids, q } } } when this character
-- has learned to make the item (AMT saves that from the profession windows),
-- else nil. Not for daily cooldowns, nor for two items made from each other.
local function CraftOf(id, inner)
    local C = MR.Crafting
    local d = C and C.CharData and C:CharData()
    if not (d and d.learned) then return nil end
    local learned = false
    for _, list in pairs(d.learned) do
        if type(list) == "table" and list[id] then learned = true end
    end
    local r = learned and C:Get(id)
    if type(r) ~= "table" or type(r.r) ~= "table" or #r.r == 0 then return nil end
    if r.rid and GetSpellBaseCooldown then
        local ok, ms = pcall(GetSpellBaseCooldown, r.rid)
        if ok and type(ms) == "number" and ms > 60000 then return nil end
    end
    for _, m in ipairs(r.r) do
        for _, mid in ipairs(m.ids) do
            if mid == id then return nil end
            local back = not inner and CraftOf(mid, true)
            for _, bm in ipairs(back and back.reagents or {}) do
                if tContains(bm.ids, id) then return nil end
            end
        end
    end
    return { out = max(1, math.floor(tonumber(r.n) or 1)), reagents = r.r }
end

-- rows: { id, need, have, missing, craft } per reagent of the recipe;
-- craft = you can make the missing ones.
-- buy: { id, missing, bound, listed, add } per item to buy for it; add = what
-- a click would put on the list.
-- make: { id, n } per item to craft first.
local function Materials(recipeID, crafts)
    local rows, buy, make = {}, {}, {}
    local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if not ok or type(schematic) ~= "table" then return rows, buy, make end
    local mine = AMTBridgeDB.recipes and AMTBridgeDB.recipes[recipeID] or {}
    local stock, buyByID, makeByID = {}, {}, {}

    local function Listed(id) return HasList() and MR.Shop:Get(id) or 0 end
    -- what you have of it is used once, whatever asks for it
    local function Take(ids, n)
        for _, id in ipairs(ids) do
            if not stock[id] then
                local bags, bank, mail = Count(id)
                stock[id] = bags + bank + mail
            end
            local use = min(stock[id], n)
            stock[id], n = stock[id] - use, n - use
        end
        return n
    end
    local function Buy(id, n)
        local b = buyByID[id]
        if not b then
            b = { id = id, missing = 0 }
            buyByID[id] = b
            buy[#buy + 1] = b
        end
        b.missing = b.missing + n
    end
    -- n of it are missing: from its materials if you can craft it
    local function Get(id, n, path, depth)
        local r = not path[id] and depth < 6 and CraftOf(id)
        if not r then Buy(id, n) return false end
        -- this recipe already put it on the list itself: that many are bought
        local listed = min(mine[id] or 0, Listed(id), n)
        if listed > 0 then
            Buy(id, listed)
            n = n - listed
            if n == 0 then return false end
        end
        local times = math.ceil(n / r.out)
        local m = makeByID[id]
        if not m then
            m = { id = id, n = 0 }
            makeByID[id] = m
        end
        m.n = m.n + times * r.out
        stock[id] = (stock[id] or 0) + times * r.out - n -- made too many: left over
        path[id] = true
        for _, reagent in ipairs(r.reagents) do
            local left = Take(reagent.ids, reagent.q * times)
            if left > 0 then Get(reagent.ids[1], left, path, depth + 1) end
        end
        path[id] = nil
        if not m.listed then -- after its materials: the order to craft in
            m.listed = true
            make[#make + 1] = m
        end
        return true
    end

    local byID = {}
    for _, s in ipairs(schematic.reagentSlotSchematics or {}) do
        local ids = SlotItems(s)
        if ids then
            local r = byID[ids[1]]
            if not r then
                r = { id = ids[1], ids = ids, need = 0 }
                byID[r.id] = r
                rows[#rows + 1] = r
            end
            r.need = r.need + s.quantityRequired * crafts
        end
    end
    -- the recipe's own reagents first, then what is left goes into crafting
    for _, r in ipairs(rows) do r.missing = Take(r.ids, r.need) end
    for _, r in ipairs(rows) do
        if r.missing > 0 then r.craft = Get(r.id, r.missing, {}, 0) end
    end
    for _, b in ipairs(buy) do
        b.bound = SoulboundOnPickup(b.id)
        b.listed = Listed(b.id)
        b.add = b.bound and 0 or max(0, b.missing - min(mine[b.id] or 0, b.listed))
    end
    return rows, buy, make
end

---------------------------------------------------------------------------
-- The button
---------------------------------------------------------------------------
-- Forget what's no longer on the list (bought, or taken off).
local function Prune(recipes)
    for recipeID, mine in pairs(recipes) do
        for id in pairs(mine) do
            if MR.Shop:Get(id) == 0 then mine[id] = nil end
        end
        if not next(mine) then recipes[recipeID] = nil end
    end
end

local function OnClick()
    local recipeID = RecipeID()
    if not (recipeID and HasList()) then return end
    if type(AMTBridgeDB.recipes) ~= "table" then AMTBridgeDB.recipes = {} end
    local recipes = AMTBridgeDB.recipes
    Prune(recipes)
    local added = {}
    local _, buy, make = Materials(recipeID, Crafts())
    for _, r in ipairs(buy) do
        if r.add > 0 then
            recipes[recipeID] = recipes[recipeID] or {}
            recipes[recipeID][r.id] = r.missing
            MR.Shop:Add(r.id, r.add)
            added[#added + 1] = r.add .. " " .. Name(r.id)
        end
    end
    if #added > 0 then
        local text = "On AMT's Shopping List: " .. table.concat(added, ", ") .. "."
        if #make > 0 then
            local first = {}
            for i, m in ipairs(make) do first[i] = m.n .. " " .. Name(m.id) end
            text = text .. " Craft first: " .. table.concat(first, ", ") .. "."
        end
        ns.Print(text)
    end
    dirty = true
end

local function ShowTooltip(self)
    local recipeID = RecipeID()
    if not recipeID then return end
    local crafts = Crafts()
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Missing reagents" .. (crafts > 1 and (" for " .. crafts .. " crafts") or ""))
    local rows, buy = Materials(recipeID, crafts)
    for _, r in ipairs(rows) do
        local right = r.missing == 0 and (GREEN .. "you have enough|r")
            or r.craft and (r.missing .. " missing, you can craft it") or (r.missing .. " missing")
        GameTooltip:AddDoubleLine(r.need .. " " .. Name(r.id), right, 1, 1, 1, 1, 0.82, 0)
    end
    if #buy > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("To buy")
        for _, b in ipairs(buy) do
            local right = b.bound and "can't be bought" or b.add == 0 and "on the list" or ("adds " .. b.add)
            GameTooltip:AddDoubleLine(b.missing .. " " .. Name(b.id), right, 1, 1, 1, 1, 0.82, 0)
        end
    end
    GameTooltip:AddLine("Counts your bags, your bank, and what you bought in Advanced Market Tool that is still in the mail. For reagents you can craft, their materials are added instead. "
        .. "Added on top of what's already on its Shopping List.", 0.7, 0.7, 0.7, true)
    GameTooltip:Show()
end

local function CreateButton()
    button = CreateFrame("Button", nil, form, "UIPanelButtonTemplate")
    button:SetHeight(20)
    button:SetNormalFontObject("GameFontNormalSmall")
    button:SetHighlightFontObject("GameFontHighlightSmall")
    button:SetDisabledFontObject("GameFontDisableSmall")
    button:SetMotionScriptsWhileDisabled(true)
    button:SetScript("OnClick", OnClick)
    button:SetScript("OnEnter", ShowTooltip)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- Beside the "Reagents:" heading; without one, at the bottom left.
local function PlaceButton()
    local label = type(form.Reagents) == "table" and form.Reagents.Label
    button:ClearAllPoints()
    if type(label) == "table" and label.GetStringWidth then
        button:SetPoint("LEFT", label, "LEFT", (label:GetStringWidth() or 60) + 14, 0)
    else
        button:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 24, 14)
    end
end

local function UpdateButton(rows, buy, make)
    local add, listed = false, false
    for _, b in ipairs(buy) do
        if b.add > 0 then add = true elseif not b.bound then listed = true end
    end
    button:SetShown(#rows > 0 and HasList())
    button:SetText(add and "Add missing to shopping list"
        or listed and "Missing: on the shopping list"
        or #buy > 0 and "Missing: can't be bought"
        or #make > 0 and "You can craft what's missing" or "Nothing missing")
    button:SetEnabled(add)
    button:SetWidth((button:GetFontString():GetStringWidth() or 150) + 24)
    PlaceButton()
    if GameTooltip:IsOwned(button) then ShowTooltip(button) end
end

---------------------------------------------------------------------------
-- The line under each reagent
---------------------------------------------------------------------------
local function Part(label, n)
    return GREY .. label .. "|r " .. (n > 0 and WHITE or GREY) .. n .. "|r"
end

local function UpdateSlots(on)
    for _, fs in pairs(texts) do fs:Hide() end
    if not on or type(form.reagentSlots) ~= "table" then return end
    for _, list in pairs(form.reagentSlots) do
        for _, slot in ipairs(type(list) == "table" and list or {}) do
            local name = slot.Name or type(slot.Button) == "table" and slot.Button.Name
            local s = slot.GetReagentSlotSchematic and slot:GetReagentSlotSchematic() or slot.reagentSlotSchematic
            local ids = slot:IsShown() and type(name) == "table" and SlotItems(s)
            if ids then
                local fs = texts[slot]
                if not fs then
                    fs = slot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                    fs:SetJustifyH("LEFT")
                    fs:SetWordWrap(false)
                    texts[slot] = fs
                end
                local bags, bank, mail = CountAll(ids)
                local text = Part("Bags", bags) .. "  " .. Part("Bank", bank)
                if mail > 0 then text = text .. "  " .. Part("Mail", mail) end
                fs:SetText(text)
                fs:ClearAllPoints()
                -- the name's box has room for two lines: go by its text
                local h = name.GetStringHeight and name:GetStringHeight() or 0
                fs:SetPoint("TOPLEFT", name, "LEFT", 0, -math.ceil(h / 2) - 1)
                fs:Show()
            end
        end
    end
end

---------------------------------------------------------------------------
-- When
---------------------------------------------------------------------------
local function Update()
    dirty = false
    lastCrafts = Crafts()
    local recipeID = AMTBridgeDB and AMTBridgeDB.recipeHelp and MR.db and RecipeID()
    if recipeID then
        UpdateButton(Materials(recipeID, lastCrafts))
    else
        button:Hide()
    end
    UpdateSlots(recipeID and true or false)
end

function ns.RecipeChanged() dirty = true end

local function Attach()
    if form then dirty = true return end
    local page = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
    local f = page and page.SchematicForm
    if not (f and f.GetRecipeInfo and f.Init and C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic) then return end
    form = f
    CreateButton()
    -- a child of the form, so it only runs while a recipe is on screen
    driver = CreateFrame("Frame", nil, form)
    local elapsed = 0
    driver:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.2 then return end
        elapsed = 0
        if dirty or Crafts() ~= lastCrafts then Update() end
    end)
    -- another recipe, or the same one redrawn: the slots are reused
    hooksecurefunc(form, "Init", Update)
    Update()
end

if not MR then return end

local events = CreateFrame("Frame")
events:RegisterEvent("TRADE_SKILL_SHOW")
events:RegisterEvent("BAG_UPDATE_DELAYED")
pcall(events.RegisterEvent, events, "PLAYERBANKSLOTS_CHANGED")
events:SetScript("OnEvent", function(_, event)
    dirty = true
    if event == "TRADE_SKILL_SHOW" then
        C_Timer.After(0, Attach)
        if not form then C_Timer.After(0.6, Attach) end
    end
end)
if MR.RegisterCallback then
    MR:RegisterCallback("SHOP_CHANGED", ns.RecipeChanged)
    MR:RegisterCallback("LEDGER_UPDATED", ns.RecipeChanged)
end
