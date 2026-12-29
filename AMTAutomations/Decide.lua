-- What the rules say to do. Works from numbers handed in, asks the game
-- nothing and changes nothing, so a preview and a real run decide the same.
local _, ns = ...
local MR = ns.MR
local DB = MR.Database
local Price = ns.Price

local Decide = {}
ns.Decide = Decide

local floor, max, min = math.floor, math.max, math.min
local function money(c) return MR.Money(c) end
local function whole(c) return floor(c + 0.5) end

-- "" = not set (fine); text that gives no price = unknown (the rule can't be
-- followed). Returns value, unknown.
local function limit(text, id)
    if ns.Trim(text) == "" then return nil, false end
    local v = Price.Value(text, id)
    if not v or v <= 0 then return nil, true end
    return v, false
end

---------------------------------------------------------------------------
-- Post: the price a rule asks for.
--   other  cheapest listing of someone else, each (nil = none)
--   mine   our own cheapest listing, each (nil = none)
-- Returns price, reason; or nil, reason when the rule says not to post.
---------------------------------------------------------------------------
function Decide.PostPrice(r, id, other, mine)
    local low, lowUnknown = limit(r.min, id)
    local normal = limit(r.normal, id)
    local high, highUnknown = limit(r.max, id)
    if not normal then return nil, "its normal price isn't known yet" end
    if lowUnknown then return nil, "its minimum price isn't known yet" end
    if highUnknown then return nil, "its maximum price isn't known yet" end
    -- Never for less than a vendor pays (after the auction house cut).
    local floorPrice = DB:VendorFloor(id)
    low = max(low or 1, floorPrice)
    normal = max(normal, low)
    high = max(high or math.huge, normal)

    local round, step = MR.Trade.RoundPrice, MR.Trade.PriceStep()
    local function up(v) -- rounding must not end under the minimum
        local p = round(v)
        if p < low then p = round(math.ceil(low / step) * step) end
        return p
    end

    -- What to do when we are the cheapest already is up to the rule.
    if mine and mine >= low and (not other or mine <= other) then
        if r.own == "skip" then return nil, "you are the cheapest already" end
        if r.own == "undercut" then mine = nil end
    end
    if not other then
        if mine and mine >= low and mine <= high then return up(mine), "same price as your other auction" end
        return up(normal), "no one else sells it: normal price"
    end
    if other < low then
        if r.below == "min" then return up(low), "cheapest (" .. money(other) .. ") is under your minimum: posted at the minimum" end
        if r.below == "normal" then return up(normal), "cheapest (" .. money(other) .. ") is under your minimum: posted at the normal price" end
        return nil, "cheapest (" .. money(other) .. ") is under your minimum (" .. money(low) .. ")"
    end
    if mine and mine <= other and mine >= low then
        return up(min(mine, high)), "you are the cheapest: same price as your other auction"
    end
    local cut = max(step, Price.Amount(r.undercut, id, other) or step)
    local p = other - cut
    if p > high then return up(high), "maximum price (cheapest is " .. money(other) .. ")" end
    if p < low then return up(low), "minimum price (cheapest is " .. money(other) .. ")" end
    p = up(p)
    local by = whole(other) - p
    return p, "undercuts " .. money(other) .. (by > 0 and " by " .. money(by) or "")
end

-- have: in the bags; listed: how many we have on the auction house.
-- Returns { price, qty, count, last, duration, reason } (count auctions of
-- qty, the last one of `last`), or nil and why not.
function Decide.Post(r, id, m, have, listed)
    local n = have - (r.keep or 0)
    if n <= 0 then return nil, have > 0 and ("keeps " .. r.keep .. " in your bags") or "none in your bags" end
    if (r.cap or 0) > 0 then
        n = min(n, r.cap - (listed or 0))
        if n <= 0 then return nil, "already " .. listed .. " listed (limit " .. r.cap .. ")" end
    end
    local price, why = Decide.PostPrice(r, id, m.other, m.mine)
    if not price then return nil, why end
    local per = (r.per or 0) > 0 and min(r.per, n) or n
    local count = math.ceil(n / per)
    return { price = price, qty = per, count = count, last = n - per * (count - 1), total = n,
        duration = r.duration or 2, reason = why }
end

---------------------------------------------------------------------------
-- Cancel. a: { unit, qty, left (seconds, nil = unknown), hasBid }
-- post: the item's post rule, which says what it would be listed for again.
-- m.kept: our cheapest auction that stays up (nil = none), which the post rule
-- may want to match.
-- Returns reason (cancel it), or nil and why it stays.
---------------------------------------------------------------------------
function Decide.Cancel(r, post, id, m, a)
    if not a.unit then return nil, "has no buyout" end
    if a.hasBid then return nil, "someone has bid on it" end
    if a.left and a.left < (r.minLeft or 0) * 60 then return nil, "ends soon" end
    local unit = whole(a.unit)
    local undercut = m.other and whole(m.other) < unit
    if undercut and r.undercut then
        if ns.Trim(r.by) ~= "" then
            local least = Price.Amount(r.by, id, unit)
            if not least then return nil, "undercut, but how much it takes to cancel isn't known yet" end
            local gap = unit - whole(m.other)
            if gap < least then return nil, "undercut by only " .. money(gap) end
        end
        if not post then return "undercut at " .. money(m.other) end
        local again, why = Decide.PostPrice(post, id, m.other, m.kept)
        if not again then return nil, "undercut, but " .. why end
        -- "Post at normal" can ask as much as now: nothing gained.
        if again >= unit then return nil, "undercut, but it would be posted at " .. money(again) .. " again" end
        return "undercut at " .. money(m.other) .. ", next time " .. money(again)
    end
    if undercut then return nil, "undercut at " .. money(m.other) end
    -- Same price as someone else: of equal prices the newest auction sells first.
    local stays = m.other and "still the cheapest" or "no one else sells it"
    if r.undercut and r.tied and m.other and whole(m.other) == unit then
        local tie = "someone else asks the same"
        if ns.Trim(r.by) ~= "" then
            stays = tie .. ", but the rule only cancels when undercut by " .. ns.Trim(r.by)
        elseif not post then
            return tie
        else
            local again, why = Decide.PostPrice(post, id, m.other, m.kept)
            if again and again < unit then return tie .. ", next time " .. money(again) end
            stays = tie .. ", but " .. (again and "it would be posted at " .. money(again) .. " again" or why)
        end
    end
    if r.higher and post then
        local again = Decide.PostPrice(post, id, m.other, nil)
        local gain = Price.Amount(r.higherBy, id, unit)
        if again and gain and again >= unit + max(1, gain) then
            return "could be " .. money(again) .. " now"
        end
    end
    return nil, stays
end

---------------------------------------------------------------------------
-- Buy. listings: cheapest first, { unit, qty, own, auctionID, ... }
-- have: what we own; purse: the most this purchase may cost (nil = no limit).
-- partial(listing): can part of that auction be bought?
-- Returns { qty, total, max, worst, listing (items only), reason } or nil, why.
---------------------------------------------------------------------------
function Decide.Buy(r, id, m, have, purse, partial)
    local most, unknown = limit(r.max, id)
    if not most then return nil, unknown and "its maximum price isn't known yet" or "no maximum price set" end
    most = floor(most)
    if most < 1 then return nil, "its maximum price is under 1c" end
    local need = math.huge
    if (r.stock or 0) > 0 then
        need = r.stock - have
        if need <= 0 then return nil, "you have " .. have .. " (wanted " .. r.stock .. ")" end
    end
    local cheapest
    if m.commodity then
        local qty, total, worst, poor = 0, 0, nil, false
        for _, l in ipairs(m.listings) do
            if not l.own then
                cheapest = cheapest or l.unit
                if l.unit > most then break end
                local n = min(l.qty, need - qty)
                if purse then
                    local can = floor((purse - total) / l.unit)
                    if can < n then n, poor = can, true end
                end
                if n > 0 then qty, total, worst = qty + n, total + n * l.unit, l.unit end
                if poor or qty >= need then break end
            end
        end
        if qty > 0 then
            return { qty = qty, total = whole(total), max = most, worst = worst,
                reason = "under your maximum of " .. money(most) }
        end
        if poor then return nil, "over what may still be spent" end
    else
        local tooMany, poor
        for _, l in ipairs(m.listings) do
            if not l.own then
                cheapest = cheapest or l.unit
                -- What the bid comes to: AMT rounds the price each to whole copper.
                local each = whole(l.unit)
                if each > most then break end
                local n = l.qty
                if partial and partial(l) then n = min(n, need) end
                if n > need then
                    tooMany = true
                else
                    local afford = purse and floor(purse / each) or n
                    if afford < n and partial and partial(l) then n = afford end
                    if n < 1 or n > afford then
                        poor = true
                    else
                        return { qty = n, total = each * n, max = most, worst = each, listing = l,
                            reason = "under your maximum of " .. money(most) }
                    end
                end
            end
        end
        if poor then return nil, "over what may still be spent" end
        if tooMany then return nil, "only sold in larger amounts than you need" end
    end
    if not cheapest then return nil, "none listed" end
    return nil, "cheapest (" .. money(cheapest) .. ") is over your maximum (" .. money(most) .. ")"
end
