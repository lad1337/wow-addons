-- Hides the game's "Auction created." for posts Advanced Market Tool reports
-- itself ("Posted 12x ... at ..."). The game says it once for every item that
-- doesn't stack, seconds after the post, without naming the item.
local _, ns = ...
local MR = ns.MR
local AH, Trade = C_AuctionHouse, MR.Trade

-- Was the last post, from any window, one AMT reports? Trade:Post calls the
-- game's function first, so its own hook has the last word.
local reported = false
for _, fn in ipairs({ "PostItem", "PostCommodity" }) do
    if AH and AH[fn] then hooksecurefunc(AH, fn, function() reported = false end) end
end
hooksecurefunc(Trade, "Post", function() if Trade.posting then reported = true end end)

function ns.HideCreated(msg)
    if not reported or not ns.Get("hideCreated") then return false end
    if MR.IsSecret(msg) or type(msg) ~= "string" or msg ~= ERR_AUCTION_STARTED then return false end
    -- In Blizzard's window AMT keeps quiet about posts that worked.
    return not (MR.DefaultAH and MR.DefaultAH:Active())
end

local add = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
if add then add("CHAT_MSG_SYSTEM", function(_, _, msg) return ns.HideCreated(msg) end) end
