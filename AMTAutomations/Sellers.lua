-- Who else sells what we sell. Every price lookup at the auction house (AMT's,
-- a run's, anyone's) brings the sellers' names along, if the game gives them.
-- Kept per seller: which of our items they list, and how often a new auction
-- of theirs came at our price or under it. Stays on this computer.
--
-- ns.db.sellers[name] = { first, last, same, under, items = { [itemID] =
--   { last, n = listed at the last look, unit = their lowest, top = newest
--     auctionID seen, same, under } } }
local _, ns = ...
local MR = ns.MR
local AH, Trade = C_AuctionHouse, MR.Trade

local Sellers = { rows = 0, named = 0, now = {} } -- rows of others looked at since login, and those with a name
ns.Sellers = Sellers

Sellers.KEEP = 60 * 86400 -- not seen this long: forgotten
Sellers.MOST = 500

local function plain(v, kind) return not MR.IsSecret(v) and type(v) == kind and v or nil end

-- Only what we sell: listed by us now, or in a group that is posted.
local function ours(id)
    for _, a in ipairs(Trade.owned or {}) do if a.itemID == id and not a.sold then return true end end
    local group = ns.Groups:Of(id)
    return group ~= nil and ns.Groups:Rule(group, "post") ~= nil
end

-- rows: every listing of the item, { unit, qty, auctionID, own, owners }
function Sellers:Look(id, rows)
    if not ns.db then return end
    -- Our cheapest price, and our oldest auction at it: only what was listed
    -- after that is an answer to it (auction IDs count up).
    local mine, since
    for _, r in ipairs(rows) do
        if r.own and (not mine or r.unit < mine) then mine, since = r.unit, r.auctionID
        elseif r.own and r.unit == mine and r.auctionID and (not since or r.auctionID < since) then since = r.auctionID end
    end
    local seen = {}
    local cheapest
    for _, r in ipairs(rows) do
        if not r.own then
            self.rows = self.rows + 1
            local names = {}
            for _, o in ipairs(r.owners or {}) do
                o = plain(o, "string")
                if o and o ~= "" and o ~= "player" then names[#names + 1] = o end
            end
            if #names > 0 then self.named = self.named + 1 end
            if not cheapest or r.unit < cheapest.unit then cheapest = { unit = r.unit, names = {} } end
            for _, name in ipairs(names) do
                if r.unit == cheapest.unit then cheapest.names[name] = true end
                local s = seen[name]
                if not s then s = { n = 0, ids = {} } seen[name] = s end
                s.n = s.n + (#names == 1 and r.qty or 1) -- several sellers in one line: the game doesn't say how many each
                if not s.unit or r.unit < s.unit then s.unit = r.unit end
                if r.auctionID then s.ids[#s.ids + 1] = { r.auctionID, r.unit } end
            end
        end
    end
    self.now[id] = cheapest
    local all, t = ns.db.sellers, time()
    for name, s in pairs(seen) do
        local e = all[name]
        if not e then e = { first = t, same = 0, under = 0, items = {} } all[name] = e end
        e.last = t
        local it = e.items[id]
        if not it then it = { same = 0, under = 0 } e.items[id] = it end
        local top, same, under = it.top, false, false
        for _, a in ipairs(s.ids) do
            if mine and since and a[1] > since and a[1] > (it.top or 0) then
                if a[2] < mine then under = true elseif a[2] == mine then same = true end
            end
            if not top or a[1] > top then top = a[1] end
        end
        it.last, it.n, it.unit, it.top = t, s.n, s.unit, top
        -- Ten auctions at once are one answer.
        if under then it.under, e.under = it.under + 1, e.under + 1
        elseif same then it.same, e.same = it.same + 1, e.same + 1 end
    end
    for name, e in pairs(all) do
        if e.items[id] and not seen[name] then e.items[id].n = 0 end
    end
    ns.Fire("SELLERS")
end

-- /who for one name. From a click: the game may not take it otherwise.
-- WhoTip Forever shows the answer in its window, else it comes in chat.
function Sellers:Who(name)
    local slash = SlashCmdList.WHOTIPFOREVER
    if slash then return slash(name) end
    if not (C_FriendList and C_FriendList.SendWho) then return ns.Print("This game version has no /who for addons.") end
    -- Without the realm, and quoted: names can have spaces.
    local ok = pcall(C_FriendList.SendWho, '"' .. (name:match("^(.+)%-[^%-]*$") or name) .. '"',
        Enum.SocialWhoOrigin and Enum.SocialWhoOrigin.Chat or nil)
    if not ok then ns.Print("The game didn't take the /who for " .. name .. ".") end
end

function Sellers:Forget(name)
    ns.db.sellers[name] = nil
    ns.Fire("SELLERS")
end

-- { { name, e, items = how many of ours, n = listed now }, ... }, the ones who
-- answer us most first.
function Sellers:List()
    local out = {}
    for name, e in pairs(ns.db.sellers) do
        local r = { name = name, e = e, items = 0, n = 0 }
        for _, it in pairs(e.items) do r.items, r.n = r.items + 1, r.n + (it.n or 0) end
        out[#out + 1] = r
    end
    table.sort(out, function(a, b)
        local x, y = a.e.same + a.e.under, b.e.same + b.e.under
        if x ~= y then return x > y end
        if a.e.last ~= b.e.last then return a.e.last > b.e.last end
        return a.name < b.name
    end)
    return out
end

-- "Ann, Bob" selling an item cheapest at the last look, or nil.
function Sellers:Cheapest(id)
    local c = self.now[id]
    local names = {}
    for name in pairs(c and c.names or {}) do names[#names + 1] = name end
    if #names == 0 then return nil end
    table.sort(names)
    local more = #names - 5
    return table.concat(names, ", ", 1, math.min(5, #names)) .. (more > 0 and " and " .. more .. " more" or ""), c.unit
end

function Sellers:Clean()
    local list = self:List()
    table.sort(list, function(a, b) return a.e.last > b.e.last end)
    for i, r in ipairs(list) do
        if i > Sellers.MOST or time() - r.e.last > Sellers.KEEP then ns.db.sellers[r.name] = nil end
    end
end

---------------------------------------------------------------------------
-- The game's answers
---------------------------------------------------------------------------
local function read(id, count, get, full, arg, price)
    if not plain(id, "number") or not ours(id) then return end
    -- Part of the listings would make the others look gone.
    if full then
        local ok, all = pcall(full, arg)
        if ok and all == false then return end
    end
    local rows = {}
    for i = 1, count(arg) or 0 do
        local r = get(arg, i)
        local unit = r and plain(r[price], "number")
        if unit and unit > 0 then
            local n, own = plain(r.quantity, "number") or 1, plain(r.numOwnerItems, "number") or 0
            rows[#rows + 1] = { unit = unit, qty = n, auctionID = plain(r.auctionID, "number"), owners = r.owners,
                own = (own > 0 or r.containsOwnerItem or r.containsAccountItem) and true or false }
        end
    end
    Sellers:Look(id, rows)
end

MR:On("COMMODITY_SEARCH_RESULTS_UPDATED", function(id)
    read(id, AH.GetNumCommoditySearchResults, AH.GetCommoditySearchResultInfo, AH.HasFullCommoditySearchResults, id, "unitPrice")
end)
local function onItem(key)
    if type(key) ~= "table" then return end
    -- One version of random-suffix gear ("of the Bear"), as AMT's Sell tab looks
    -- it up: the sellers of the other versions aren't gone.
    if (plain(key.itemSuffix, "number") or 0) ~= 0 then return end
    read(key.itemID, AH.GetNumItemSearchResults, AH.GetItemSearchResultInfo, AH.HasFullItemSearchResults, key, "buyoutAmount")
end
MR:On("ITEM_SEARCH_RESULTS_UPDATED", onItem)
MR:On("ITEM_SEARCH_RESULTS_ADDED", onItem)
