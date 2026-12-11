-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.
-- Advanced Market Tool: price sharing between players who use the addon.
--
-- Slow and steady, never bursts. Prices always keep their original scan time.
-- Stale prices are asked about in small batches; one player with newer data
-- answers (random wait, quiet once someone else starts) and everyone hears
-- it. After a full scan a short notice speeds up others' asks for 45 min.
-- Prices seen at the AH and full scans are streamed out at the normal pace.
-- Latecomers ask once for a relay, with a checksum per slice of items so
-- slices they already have are skipped.
--
-- Hidden addon messages only. Game limit is a burst of 10 then 1/s per
-- addon; we use 6 then ~0.7/s, halved when busy. Paused in combat, instances
-- and chat lockdown (M+, PvP, boss fights).
--
-- Price records: item IDs as gaps, scan times as minutes before the newest,
-- min price and averages as differences from market value, base 62.
-- About 22 bytes an item.
--
-- Sent: item prices, addon version, realm/faction tag. Never character data.
-- History (graph) only for items opened in Browse, only the missing days.
local _, MR = ...
local DB = MR.Database

local Share = {}
MR.Share = Share

local PREFIX = "AMTshare"         -- addon message prefix (max 16 chars)
local VERSION = "2"               -- message format (2.6+)
local OLD_VERSION = "1"           -- 2.5 and earlier: their prices are still read, their requests aren't answered
local OLD_KINDS = { A = true, D = true, M = true, F = true } -- the 2.5 messages we can still read
local MAX_LEN = 250               -- addon messages are limited to 255 bytes
local BURST = 6                   -- messages we may send at once (the game allows 10; leave room for other addons)
local RATE = 0.7                  -- then this many a second (the game allows 1; some servers are stricter)
local MAX_BACKOFF = 30            -- longest wait after the game says we're too fast
local ASK_EVERY = 180             -- seconds between our requests (+ random jitter)
local ASK_JITTER = 60
local MAX_SHARE_AGE = 48 * 3600   -- never pass on prices older than this
local NEWER_BY = 3600             -- only answer with data at least 1h newer
local ITEM_RETRY = 2 * 3600       -- don't ask about the same item again for 2h
local HEARD_HOLD = 600            -- someone else asked: listen for 10 min instead
local MAX_ANSWER_MSGS = 3         -- an answer is at most 3 messages
local BUCKETS = 64                -- "what's new" requests walk the items in 64 slices
local BUSY_PER_MIN = 30           -- channel busier than this: hold our requests
local OUTLIER = 3                 -- price 3x off the known value needs a 2nd player
local HISTORY_DAYS = 30           -- one history request covers 30 days ("a page")
local HISTORY_PAGES = 3           -- pages 0-2: the graph's full 90 days
local HISTORY_MAX = HISTORY_DAYS * HISTORY_PAGES
local HISTORY_HAVE_ENOUGH = 25    -- don't ask about a page when we already have this many of its days
local HISTORY_MIN_FILL = 2        -- only answer when we can fill at least 2 missing days
local HISTORY_RETRY = 6 * 3600    -- ask about the same item's history at most every 6h
local HISTORY_GAP = 60            -- and at most one history request a minute
local CATCHUP_EVERY = 45          -- after someone's full scan: ask every 45-75s instead
local CATCHUP_JITTER = 30
local CATCHUP_FOR = 45 * 60       -- for at most 45 minutes
local BUCKET_ANSWER_MSGS = 5      -- a "what's new" answer can be up to 5 messages
local BUCKET_ANSWER_ITEMS = 40
local FRESH_WINDOW = 2 * 3600     -- prices this new count as fresh for skipping a scan
local FRESH_SHARE = 0.75          -- skip the automatic scan when 75% of prices are fresh
local FRESH_MIN_ITEMS = 200       -- ...and we know at least this many items
local PUSH_WAIT = 15              -- gather fresh prices this long before passing them on
local PUSH_GAP = 30               -- at most one pushed message every 30s
local PUSH_ITEMS = 10             -- items per pushed message
local PUSH_KEEP = 60              -- fresh prices waiting to go out, at most
local PUSH_MAX_AGE = 15 * 60      -- don't push a price that waited longer than this
local SWEEP_ITEMS = 24            -- items offered per scan-stream message (as many as fit are sent)
local SWEEP_FOR = 3 * 3600        -- stop streaming a scan after this long
local SYNC_ASK_GAP = 10 * 60      -- ask to be brought up to date at most every 10 min
local SYNC_FRESH = 20 * 60        -- up to date within this: no need to ask
local SYNC_NEWER = 30 * 60        -- only relay when our data is at least 30 min newer
local STREAM_QUIET = 120          -- a stream counts as running if heard this recently
local DIGEST_BUCKETS = 40         -- slices in the "what I already have" summary
local DIGEST_MOD = 238328         -- 62^3: each slice's checksum fits in 3 characters
-- The rest are kept on Share: this file is at Lua's limit of 200 locals.
Share.ANSWER_FALLBACK = 10        -- someone is streaming but nobody answered a catch-up ask in this long: we answer
Share.reqAnswered = {}            -- catch-up request id -> when an answer to it was heard
Share.FOLLOW_UP_WAIT = 120        -- a stream we only heard part of went quiet this long: ask for the rest
Share.FOLLOW_UP_GAP = 10 * 60     -- with any other catch-up ask: at most one every 10 minutes
Share.OUTLIER_OLD = 12 * 3600     -- our price older than this: an unusual price from one player is taken
Share.OUTLIER_AUCTIONS = 3        -- ...or it came from a full scan with at least this many auctions
Share.GONE_SHARE_FOR = 24 * 3600  -- "none listed" is passed on for a day after an item sold out
Share.ASK_QUIET = 60              -- channel quiet: ask about stale prices every 60-90s
Share.ASK_QUIET_JITTER = 30
Share.QUIET_PER_MIN = 10          -- "quiet": fewer messages than this heard in the last minute
Share.VERSION_EVERY = 60 * 60     -- say which version we run (one tiny message) once an hour
Share.peerVersions = {}           -- sender -> Advanced Market Tool version they told us
Share.streamedAt = {}             -- itemID -> when a stream or answer last carried it
Share.STREAM_RECENT = 90 * 60     -- a new stream sends items not carried this recently first
Share.HISTORY_RECENT = 7          -- ask when 2+ of the last 7 days are missing
Share.peerPlaces = {}             -- sender -> { realm, faction, at } from their "W" message

-- Unlisted names plus a password so nobody joins by accident. Never change
-- the password: every version has to land in the same channel.
local CHANNELS = { "AmtPriceNetQx", "AmtPriceNetQy", "AmtPriceNetQz" }
local CHANNEL_PASSWORD = "amtprice1"

Share.stats = { sent = 0, received = 0, updated = 0, answered = 0, asked = 0, throttled = 0, ignored = 0, shared = 0 }
Share.peers = {}
local queue = {}
local tokens, tokenAt = BURST, nil -- messages we may send right now, and when that was worked out
local holdUntil = 0       -- GetTime() before which nothing is sent (game throttle, lockdown, refusals)
local backoff = 0         -- current wait after a throttle (doubles up to MAX_BACKOFF)
local paceScale = 1       -- 1 = full pace; each time the game says we're too fast this drops, then slowly recovers
local paceCalmAt = nil    -- clock() of the last throttle (or last recovery step)
local PACE_MIN = 0.35     -- never slower than about 1 message every 3.4 seconds
local PACE_RECOVER = 120  -- seconds without a throttle before the pace creeps back up
local heard = {}         -- receive times in the last minute (busy detection)
local seenReq = {}       -- sender..rid -> time (dedupe across guild + channel)
local jobs = {}          -- our pending answers by sender..rid
local askedAt = {}       -- itemID -> time we last asked
local heardAsk = {}      -- itemID -> time someone else asked
local heardBucket = {}   -- bucket -> time someone else asked
local myRequests = {}    -- rid -> { kind, bucket }
local pending = {}       -- outlier prices waiting for a second player
local readyAt            -- start a little after login
local channelIndex = 0
local channelName, channelID
local channelFailed
local recent = {}        -- items viewed recently (asked about first)
local askFlip = false
local historyAskedAt = {} -- itemID -> time we last asked for its history
local heardHistory = {}   -- itemID -> time someone else asked for its history
local lastHistoryAsk = 0
local othersBuckets = {}  -- rid -> { bucket, since } of "what's new" requests we overheard
local catchUpUntil = 0    -- someone has a newer full scan: ask faster until then
local outbox = {}         -- itemID -> scan time of a fresh price we'll pass on
local outboxN = 0
local lastPush = 0
local pushTimer
local sweep               -- our stream: { ts, minTs, relay, list, i, skip, carry, sent, seq }
local streamHeardAt = 0   -- last time we heard someone else's stream message
local streamsHeard = {}   -- sender + stream time -> { first, at, got = { seq = true }, n, max }
local syncAskedAt = 0     -- last time we asked to be brought up to date
local oldPeerAt = 0       -- last time we heard a player still on 2.5
local OLD_PEER_FOR = 30 * 60 -- while one was heard this recently, our asks also go out in their format
local syncHeardAt = 0     -- last time someone else asked
local relayWait           -- a relay we're about to start: { rid, at }
local refusedRow = 0      -- sends refused in a row (e.g. trial accounts can't send)
local channelBlocked      -- this game version doesn't allow addon messages in custom channels
local remote              -- our Remote Full Scan: { started, base, asked, rid, gotAt, count, reportAt, upToDate, complete, done, doneAt }

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local function b36(n)
    n = math.floor(n or 0)
    if n <= 0 then return "0" end
    local s = ""
    while n > 0 do
        local r = n % 36
        s = DIGITS:sub(r + 1, r + 1) .. s
        n = math.floor(n / 36)
    end
    return s
end
-- tonumber(s, 36) caps at 2^32-1 on Windows (~429k gold), so do long ones by hand.
local function n36(s)
    if not s or s == "" then return nil end
    if #s <= 6 then return tonumber(s, 36) end
    local n = 0
    for i = 1, #s do
        local c = s:byte(i)
        local d = (c >= 48 and c <= 57 and c - 48) or (c >= 97 and c <= 122 and c - 87) or (c >= 65 and c <= 90 and c - 55)
        if not d then return nil end
        n = n * 36 + d
    end
    return n
end

-- Base 62 for price records ("" is 0, so empty fields cost nothing).
local D62 = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
local V62 = {}
for i = 1, #D62 do V62[D62:byte(i)] = i - 1 end
local function e62(n)
    n = math.floor(n or 0)
    if n <= 0 then return "" end
    local s = ""
    while n > 0 do
        local r = n % 62
        s = D62:sub(r + 1, r + 1) .. s
        n = math.floor(n / 62)
    end
    return s
end
local function d62(s)
    if not s then return nil end
    local n = 0
    for i = 1, #s do
        local v = V62[s:byte(i)]
        if not v then return nil end
        n = n * 62 + v
    end
    return n
end
-- Signed numbers as unsigned (0, -1, 1, -2, 2 -> 0, 1, 2, 3, 4).
local function zz(d) d = math.floor(d) return d >= 0 and d * 2 or -d * 2 - 1 end
local function unzz(z) return z % 2 == 0 and z / 2 or -(z + 1) / 2 end

local function now() return time() end
local function clock() return GetTime() end

local function settings() return MR.db and MR.db.settings end
local function mode()
    local s = settings()
    return s and s.share or "off"
end

-- Short market tag so prices from different auction houses never mix.
local function hashTag(key)
    local h = 5381
    for i = 1, #key do h = (h * 33 + key:byte(i)) % 60466176 end -- 36^5
    return b36(h)
end
local tagCache = {}
-- Forever with no realm name yet: our market is "Unknown-<faction>". Borrow
-- the tag we hear from players around us until the real name shows up.
local adoptedTag
local heardTags = {}  -- tag -> { sender = true }
local function realmUnknown()
    if not MR.isForever then return false end
    local k = MR:MarketKey()
    return type(k) == "string" and (k:find("^Unknown%-") ~= nil or k:find("^%-") ~= nil)
end
-- Our own market's tag, from the realm name.
function Share.OwnTag()
    local key = MR:MarketKey()
    local t = tagCache[key]
    if not t then t = hashTag(key); tagCache[key] = t end
    return t
end
-- Forever often gives no realm name, and most players there share as
-- "Unknown-<faction>". We read that tag already; while we hear players
-- using it, we send in it too so they can read us back.
-- Two hours: quiet players still say their version about once an hour.
Share.UNKNOWN_KEEP = 2 * 60 * 60
Share.UNKNOWN_REMEMBER = 7 * 86400
function Share.UnknownTag()
    if Share.unknownTag ~= nil then return Share.unknownTag or nil end
    if not MR.isForever then Share.unknownTag = false return nil end
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    if MR.IsSecret(faction) or (faction ~= "Horde" and faction ~= "Alliance") then return nil end
    Share.unknownTag = hashTag("Unknown-" .. faction)
    Share.unknownFaction = faction
    return Share.unknownTag
end
-- Kept per faction in saved data, so a /reload or quick relog stays switched.
function Share.UnknownHeardAt()
    local saved = MR.db and MR.db.unknownHeard
    local f = Share.unknownFaction
    local s = type(saved) == "table" and f and saved[f]
    return math.max(Share.unknownHeardAt or 0, type(s) == "number" and s or 0)
end
-- Heard them in the last week: start switched, so nothing we send at login
-- goes out in our own tag (see ReplyTag).
function Share.UnknownAtLogin()
    if not Share.UnknownTag() then return end
    local saved = MR.db and MR.db.unknownHeard
    local s = type(saved) == "table" and saved[Share.unknownFaction]
    if type(s) == "number" and now() - s < Share.UNKNOWN_REMEMBER then Share.unknownHeardAt = now() end
end
function Share.NoteUnknownHeard()
    local t = now()
    Share.unknownHeardAt = t
    local f = Share.unknownFaction
    if MR.db and f then
        if type(MR.db.unknownHeard) ~= "table" then MR.db.unknownHeard = {} end
        MR.db.unknownHeard[f] = t
    end
end
local function marketTag()
    if realmUnknown() then return adoptedTag or Share.OwnTag() end
    local u = Share.UnknownTag()
    if u and now() - Share.UnknownHeardAt() < Share.UNKNOWN_KEEP then return u end
    return Share.OwnTag()
end
-- Answers go out in the asker's tag. While we speak the Unknown tag, never
-- send our own: 2.7.7 players with no realm name who hear it from someone
-- whose faction they know switch to it, and stop hearing the others.
function Share.ReplyTag(tag)
    if not tag or tag == Share.OwnTag() then return marketTag() end
    return tag
end
-- What 2.5 and earlier sent: the realm alone (no connected realms).
local function legacyTag()
    local key = MR:RealmKey()
    local t = tagCache["1|" .. key]
    if not t then t = hashTag(key); tagCache["1|" .. key] = t end
    return t
end

-- Forever 2.6.0 tags its own server ("CAMWOWUS1Realm7PvE-Horde"). Build the
-- tag of every server on our AH by swapping each number in our name (0-99).
local function foreverServerTags(out)
    local key = MR:RealmKey()
    local parts, nums = {}, 0
    for text, digits in key:gmatch("(%D*)(%d*)") do
        if text ~= "" then parts[#parts + 1] = text end
        if digits ~= "" then parts[#parts + 1] = false; nums = nums + 1 end
    end
    if nums == 0 or nums > 2 then return end
    local function walk(i, built)
        if i > #parts then out[hashTag(built)] = true return end
        if parts[i] then return walk(i + 1, built .. parts[i]) end
        for n = 0, 99 do walk(i + 1, built .. n) end
    end
    walk(1, "")
end

-- Other tags we read from players on our AH. Forever 2.6.0 tags its own
-- server; retail can tag the player's own realm before connected realms
-- load. Answers carry the asker's tag.
local acceptKey, acceptTags
local function tagAccepted(tag)
    if tag == marketTag() or tag == Share.OwnTag() then return true end
    local key = MR:MarketKey() .. "|" .. MR:RealmKey()
    if acceptKey ~= key then
        acceptKey, acceptTags = key, {}
        if MR.isForever then
            acceptTags[legacyTag()] = true
            foreverServerTags(acceptTags)
            -- 2.6.0 with no realm name tagged "Unknown-<faction>" or "-<faction>".
            local faction = MR:RealmKey():match("%-([^%-]+)$")
            if faction then
                acceptTags[hashTag("Unknown-" .. faction)] = true
                acceptTags[hashTag("-" .. faction)] = true
            end
        elseif MR.isRetail and MR:MarketKey() ~= "Realm" then
            for _, realm in ipairs(MR:ConnectedRealms()) do acceptTags[hashTag(realm)] = true end
        end
    end
    return acceptTags[tag] == true
end

-- The game echoes our own messages, and some servers mangle names (spaces),
-- so compare loosely and also match texts we sent in the last minute.
local myName
local function plainName(name)
    if type(name) ~= "string" then return nil end
    return (name:match("^[^-]+") or name):gsub("%s", ""):lower()
end
local function isMe(sender)
    if not sender then return false end
    if not myName then
        local n = UnitName and UnitName("player")
        myName = n
    end
    local short = Ambiguate and Ambiguate(sender, "none") or sender:match("^[^-]+")
    if short == myName or sender == myName then return true end
    local mine = plainName(myName)
    return mine ~= nil and mine ~= "" and plainName(sender) == mine
end

local sentTexts, sentCount = {}, 0
local function rememberSent(text)
    if sentCount > 300 then
        local cut = GetTime() - 60
        sentCount = 0
        for k, at in pairs(sentTexts) do
            if at < cut then sentTexts[k] = nil else sentCount = sentCount + 1 end
        end
    end
    if not sentTexts[text] then sentCount = sentCount + 1 end
    sentTexts[text] = GetTime()
end
local function isMyEcho(text)
    local at = sentTexts[text]
    return at ~= nil and GetTime() - at < 60
end

local function busyCount()
    local t, n = now() - 60, 0
    for i = #heard, 1, -1 do
        if heard[i] < t then table.remove(heard, i) else n = n + 1 end
    end
    return n
end

local function pausedReason()
    if mode() == "off" then return "sharing is off" end
    if not MR.market then return "loading" end
    if readyAt and now() < readyAt then return "starting" end
    if InCombatLockdown and InCombatLockdown() then return "in combat" end
    if IsInInstance then
        local inside = IsInInstance()
        if inside then return "in a dungeon, raid or battleground" end
    end
    -- Midnight locks addon messages in M+, PvP matches and boss fights.
    if Share.chatLockAt and clock() - Share.chatLockAt < 15 then
        return "addon messages are locked right now (Mythic+, PvP match or boss fight)"
    end
    if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
        local ok, locked = pcall(C_ChatInfo.InChatMessagingLockdown)
        if ok and locked == true then return "addon messages are locked right now (Mythic+, PvP match or boss fight)" end
    end
    return nil
end

---------------------------------------------------------------------------
-- Pace: BURST at once, then RATE/s (half when busy). Throttled: wait 1s,
-- 2s, 4s... up to 30s. Other addons share the limit, so each throttle also
-- slows us for the session; it creeps back up when things are quiet.
---------------------------------------------------------------------------
local function burstNow() return math.max(2, math.floor(BURST * paceScale + 0.5)) end
local function refill()
    local t = clock()
    if not tokenAt then tokenAt = t end
    if paceScale < 1 and paceCalmAt and t - paceCalmAt >= PACE_RECOVER then
        local steps = math.floor((t - paceCalmAt) / PACE_RECOVER)
        paceScale = math.min(1, paceScale + 0.1 * steps)
        paceCalmAt = paceCalmAt + steps * PACE_RECOVER
    end
    local rate = RATE * paceScale * (busyCount() > BUSY_PER_MIN and 0.5 or 1)
    tokens = math.min(burstNow(), tokens + (t - tokenAt) * rate)
    tokenAt = t
end
local function canSend()
    if Share.receiveOnly then return false end
    if clock() < holdUntil then return false end
    refill()
    return tokens >= 1
end
local function hold(seconds)
    holdUntil = math.max(holdUntil, clock() + seconds)
end

---------------------------------------------------------------------------
-- Realm channel (hidden)
---------------------------------------------------------------------------
local function isOurChannel(name)
    if type(name) ~= "string" or MR.IsSecret(name) then return false end
    if name:find("AmtPriceNet", 1, true) then return true end -- main and backup names
    for _, c in ipairs(CHANNELS) do
        if name == c or name:find(c, 1, true) then return true end
    end
    return false
end

local function hideChannel(name)
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        local frame = _G["ChatFrame" .. i]
        if frame then
            if ChatFrame_RemoveChannel then pcall(ChatFrame_RemoveChannel, frame, name) end
            if ChatFrameUtil and ChatFrameUtil.RemoveChannel then pcall(ChatFrameUtil.RemoveChannel, frame, name) end
        end
    end
end

-- Keep "Joined channel" notices and any stray text in our channel out of chat.
local function chatFilter(_, _, _, _, _, channelString, _, _, _, _, baseName)
    if isOurChannel(baseName) or isOurChannel(channelString) then return true end
    return false
end
local filtersAdded
local function addChatFilters()
    if filtersAdded then return end
    filtersAdded = true
    local add = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
    if not add then return end
    for _, ev in ipairs({ "CHAT_MSG_CHANNEL_NOTICE", "CHAT_MSG_CHANNEL_NOTICE_USER", "CHAT_MSG_CHANNEL",
        "CHAT_MSG_CHANNEL_JOIN", "CHAT_MSG_CHANNEL_LEAVE" }) do
        pcall(add, ev, chatFilter)
    end
    pcall(add, "CHAT_MSG_SYSTEM", function(_, _, msg) return Share.OurThrottleLine(msg) end)
end

-- The game asks for a password when anything joins our channel without it
-- (its own login rejoin, a chat addon, the Chat Channels list). We always
-- join with the password ourselves, so that box is never for the player.
Share.PW_POPUP = "CHAT_CHANNEL_PASSWORD"
function Share.HidePasswordBox(name)
    if not StaticPopup_Hide then return end
    local which = Share.PW_POPUP
    if isOurChannel(name) then pcall(StaticPopup_Hide, which, name) end
    for i = 1, (STATICPOPUP_NUMDIALOGS or 4) do
        local f = _G["StaticPopup" .. i]
        if type(f) == "table" and f.which == which then
            if isOurChannel(f.data) then
                pcall(StaticPopup_Hide, which, f.data)
            elseif f.data == nil and isOurChannel(f.text_arg1) and f.Hide then
                pcall(f.Hide, f) -- no data to match on; close just this one
            end
        end
    end
end
function Share.WatchPasswordBox()
    if Share.pwWatched then return end
    Share.pwWatched = true
    addChatFilters()
    if hooksecurefunc and StaticPopup_Show then
        hooksecurefunc("StaticPopup_Show", function(which, text1, _, data)
            if which ~= Share.PW_POPUP then return end
            if isOurChannel(data) then Share.HidePasswordBox(data)
            elseif isOurChannel(text1) then Share.HidePasswordBox(text1) end
        end)
    end
end

-- The event the game shows that box for, in case something got past the hook.
MR:On("CHANNEL_PASSWORD_REQUEST", function(name)
    if MR.IsSecret(name) or not isOurChannel(name) then return end
    C_Timer.After(0, function() Share.HidePasswordBox(name) end)
end)

-- The game's "messages to this channel are limited" line, caused by us.
function Share.OurThrottleLine(msg)
    local line = ERR_CHAT_THROTTLED
    if type(msg) ~= "string" or MR.IsSecret(msg) or type(line) ~= "string" or msg ~= line then return false end
    return Share.chanSentAt ~= nil and now() - Share.chanSentAt < 3
end

-- Channel number, only if we're really in it. After kicking us the game can
-- still resolve the old number by name, so check the reverse lookup too.
function Share._liveNumber(name)
    if type(name) ~= "string" then return nil end
    local ok, id = pcall(GetChannelName, name)
    if not ok or type(id) ~= "number" or MR.IsSecret(id) or id <= 0 then
        Share.lookupWhy, Share.lookupKind = "the game gave no number for it", "none"
        return nil
    end
    local ok2, id2, name2 = pcall(GetChannelName, id)
    if not ok2 or MR.IsSecret(id2) or MR.IsSecret(name2) then return id end -- can't tell: trust it
    if type(id2) ~= "number" or id2 <= 0 then                          -- nothing at that number
        Share.lookupWhy, Share.lookupKind = "it gave number " .. id .. ", but nothing is at " .. id, "empty"
        return nil
    end
    if type(name2) == "string" then
        local a, b = name2:lower(), name:lower()
        if a ~= b and not a:find(b, 1, true) then                       -- another channel has that number
            Share.lookupWhy, Share.lookupKind = "it gave number " .. id .. ", but " .. id .. " is " .. name2, "other"
            return nil
        end
    end
    return id
end

-- Proof we're in a channel: sent, heard or joined there. A failed lookup
-- alone doesn't take us out; only a leave notice or a refused send does.
Share.PROOF_FOR = 15 * 60
function Share._proof(which)
    if which == "backup" then
        if MR.Net then MR.Net.bk.proofAt, MR.Net.bk.workedAt = now(), now() end
    elseif which == "main" then
        Share.mainProofAt, Share.mainWorkedAt = now(), now()
    end
end
function Share._proofOK(at) return at ~= nil and now() - at < Share.PROOF_FOR end
-- Never reuse an old number: it may belong to another channel by now.
function Share._keepNumber() return false end

function Share._syncIndex()
    for i, c in ipairs(CHANNELS) do
        if c == channelName then channelIndex = i return end
    end
end

local function refreshChannelID()
    if not channelName then channelID = nil return end
    local was = channelID
    channelID = Share._liveNumber(channelName)
    if not channelID and Share._keepNumber(was, Share.mainProofAt) then
        channelID = was
        if MR.Net and (not Share.stickyAt or now() - Share.stickyAt > 600) then
            Share.stickyAt = now()
            MR.Net:Note("main channel %s: the game's lookup failed (%s), but messages work there: staying in it",
                channelName, Share.lookupWhy or "?")
        end
    end
    if channelID then Share._syncIndex() end
    if was and not channelID and MR.Net then
        MR.Net:Note("main channel %s: not in it any more (%s)", channelName, Share.lookupWhy or "?")
    end
end

function Share:JoinChannel()
    if mode() ~= "realm" or channelFailed or channelBlocked then return end
    addChatFilters()
    if channelID then return end
    channelIndex = channelIndex + 1
    local name = CHANNELS[channelIndex]
    if not name then
        channelFailed = "couldn't join a sharing channel (your chat channel slots may be full)"
        return
    end
    channelName = name
    if (Share.joinTries or 0) == 0 then Share.refusedName, Share.refusedN = nil, nil end -- a fresh start
    Share.joinTries = (Share.joinTries or 0) + 1
    Share.joiningAt = now()
    local join = JoinTemporaryChannel or JoinChannelByName
    if join then pcall(join, name, CHANNEL_PASSWORD) end
    C_Timer.After(3 * Share.joinTries, function()
        refreshChannelID()
        if channelID then
            Share.joinTries, Share.joiningAt = 0, nil
            Share.refusedName, Share.refusedN = nil, nil
            hideChannel(name)
        elseif channelName == name then
            local refused = Share.refusedName == name and Share.refusedN or 0
            if Share.joinTries < 4 and refused < 2 then
                -- Slow join (busy login): retry the same name so we don't split off.
                channelIndex = math.max(0, channelIndex - 1)
                channelName = nil
                Share:JoinChannel()
            else
                if refused >= 2 then
                    if MR.Net then MR.Net:Note("leaving %s: someone set another password on it", name) end
                    if channelIndex == 1 then Share.firstTakenAt = now() end -- don't keep trying it
                end
                Share.refusedName, Share.refusedN = nil, nil
                Share.joinTries = 0
                channelName = nil
                Share:JoinChannel() -- try the next name
            end
        end
    end)
end

-- The game rejoins channels a character was in at its last logout, without
-- the password, and asks for it. For a name of ours we're neither in nor
-- joining, leave it once: the game then has nothing to rejoin next login.
Share.forgotten = {}
function Share.Forget(name)
    local base = type(name) == "string" and name:match("AmtPriceNet%w+")
    if not base or Share.forgotten[base] or not LeaveChannelByName then return end
    Share.forgotten[base] = true
    if not base:find("AmtPriceNetB", 1, true) then Share.leavingAt = clock() end -- backup: Network.lua
    pcall(LeaveChannelByName, base)
    if MR.Net then MR.Net:Note("told the game to forget %s (it tried to rejoin it without the password)", base) end
end

-- "Wrong password" for one of our names. Only our own join, still waiting,
-- can be refused: the game's login rejoin, a chat addon or the Chat Channels
-- list join without the password and get this too, and that says nothing
-- about the name. Twice in a row on our join means someone else has it.
-- (The game hands out a number as soon as we ask, so that isn't proof.)
function Share.Refused(name)
    if type(name) ~= "string" or not channelName or not Share.joiningAt
        or not name:find(channelName, 1, true) then
        if MR.Net then MR.Net:Note("a join without our password was refused (%s); staying put", tostring(name)) end
        if not (channelName and type(name) == "string" and name:find(channelName, 1, true)) then Share.Forget(name) end
        return
    end
    if Share.refusedName ~= channelName then Share.refusedName, Share.refusedN = channelName, 0 end
    Share.refusedN = Share.refusedN + 1
end

-- Back to the first name, so players on a fallback drift back to everyone.
function Share:GoHome()
    if mode() ~= "realm" or channelBlocked then return end
    Share.leavingAt = clock()
    if channelName and LeaveChannelByName then pcall(LeaveChannelByName, channelName) end
    channelName, channelID, channelFailed = nil, nil, nil
    channelIndex = 0
    Share.joinTries = 0
    Share.wentHomeAt = now()
    Share:JoinChannel()
end

-- Join the name at this index (where the others are, if home was empty).
function Share:GoTo(index)
    if mode() ~= "realm" or channelBlocked or not CHANNELS[index] then return end
    Share.leavingAt = clock()
    if channelName and LeaveChannelByName then pcall(LeaveChannelByName, channelName) end
    channelName, channelID, channelFailed = nil, nil, nil
    channelIndex = index - 1
    Share.joinTries = 0
    Share:JoinChannel()
end

-- Same name again after the game dropped us, at most every 10s.
-- force: leave and rejoin even if the game still lists us.
function Share:Rejoin(force, why)
    if mode() ~= "realm" or channelBlocked then return end
    local t = clock()
    refreshChannelID()
    if channelID and not force then return end
    if not force and channelName and Share.joiningAt and now() - Share.joiningAt < 30 then return end
    if Share.rejoinAt and t - Share.rejoinAt < 10 then return end
    Share.rejoinAt = t
    Share.stats.rejoins = (Share.stats.rejoins or 0) + 1
    if MR.Net then
        MR.Net:Note("rejoining the main channel%s: %s", force and " (leave and join again)" or "",
            why or "not in it")
    end
    if channelName then
        if force and LeaveChannelByName then
            Share.leavingAt = t
            pcall(LeaveChannelByName, channelName)
        end
        channelIndex = math.max(0, channelIndex - 1) -- the same name again
    end
    channelName, channelID, channelFailed = nil, nil, nil
    Share.joinTries = 0
    if force then
        C_Timer.After(2, function() Share:JoinChannel() end)
    else
        self:JoinChannel()
    end
end

function Share:LeaveChannel()
    Share.leavingAt = clock()
    if channelName then
        if LeaveChannelByName then pcall(LeaveChannelByName, channelName) end
    end
    channelName, channelID = nil, nil
end

-- This client doesn't allow addon messages in custom channels: guild only.
function Share:ChannelNotAllowed()
    channelBlocked = true
    self:LeaveChannel()
    if MR.Net then MR.Net:LeaveBackup() end
    for i = #queue, 1, -1 do
        local q = queue[i]
        if q.dist == "CHANNEL" then
            if q.status and i > 1 then
                table.remove(queue, i) -- network status only makes sense in the channels
            else
                q.dist, q.target, q.chan = "GUILD", nil, nil
            end
        end
    end
end
function Share:ChannelAllowed() return not channelBlocked end

MR:On("CHAT_MSG_CHANNEL_NOTICE", function(kind, _, _, channelString, _, _, _, chanIndex, baseName)
    -- Secret values during chat lockdown.
    if MR.IsSecret(kind) or MR.IsSecret(channelString) or MR.IsSecret(baseName) then return end
    if not (isOurChannel(baseName) or isOurChannel(channelString)) then return end
    if kind == "WRONG_PASSWORD" then
        local name = isOurChannel(baseName) and baseName or channelString
        C_Timer.After(0, function() Share.HidePasswordBox(name) end)
    end
    if MR.Net and type(kind) == "string" then
        MR.Net:Note("game: %s (%s)", kind, tostring(type(baseName) == "string" and baseName ~= "" and baseName or channelString))
    end
    if kind == "THROTTLED" or (type(kind) == "string" and kind:find("PERMIT", 1, true)) then
        if MR.Guard then MR.Guard:StartCool("the game is limiting messages on the channel") end
        return
    end
    if MR.Net and (MR.Net:IsBackupName(baseName) or MR.Net:IsBackupName(channelString)) then
        MR.Net:OnNotice(kind, MR.Net:IsBackupName(baseName) and baseName or channelString,
            not MR.IsSecret(chanIndex) and tonumber(chanIndex) or nil)
        return
    end
    if kind == "BANNED" then
        Share:MoveOn()
    elseif kind == "WRONG_PASSWORD" then
        Share.Refused(isOurChannel(baseName) and baseName or channelString)
    elseif kind == "YOU_JOINED" or kind == "YOU_CHANGED" then
        -- Never trust the notice's number.
        refreshChannelID()
        if channelID then Share.joinTries, Share.joiningAt = 0, nil end
        if channelName then hideChannel(channelName) end
    elseif kind == "YOU_LEFT" or kind == "SUSPENDED" then
        if Share.leavingAt and clock() - Share.leavingAt < 5 then return end
        channelID, Share.mainProofAt, Share.mainWorkedAt = nil, nil, nil
        C_Timer.After(3, function() Share:Rejoin() end)
    end
end)

-- Someone else changing or policing our channel (see Guard.lua).
MR:On("CHAT_MSG_CHANNEL_NOTICE_USER", function(kind, actor, _, channelString, target, _, _, _, baseName)
    if MR.IsSecret(kind) or MR.IsSecret(actor) or MR.IsSecret(channelString) or MR.IsSecret(baseName) then return end
    if not MR.Guard or not (isOurChannel(baseName) or isOurChannel(channelString)) then return end
    local name = type(baseName) == "string" and baseName ~= "" and baseName or channelString
    if MR.Net then MR.Net:Note("game: %s by %s (%s)", tostring(kind), tostring(actor), tostring(name)) end
    MR.Guard:OnNoticeUser(kind, actor, target, name)
end)

-- Leave the main channel and join the next name (taken, banned, or taken
-- over). why: shown in the network log. name: only if it's still ours.
function Share:MoveOn(why, name)
    if name and channelName and not name:find(channelName, 1, true) then return end
    if why and MR.Net then MR.Net:Note("leaving %s: %s", tostring(channelName), why) end
    if channelName then
        Share.leavingAt = clock()
        pcall(LeaveChannelByName or function() end, channelName)
    end
    if channelIndex == 1 then Share.firstTakenAt = now() end -- don't keep trying it
    channelName, channelID = nil, nil
    Share.joinTries = 0
    Share:JoinChannel()
end

-- Midnight warns just before addon messages lock: stop at once. The regular
-- lockdown check decides when it ends, so this can't leave us stuck.
MR:On("ADDON_RESTRICTION_STATE_CHANGED", function(rtype, state)
    if MR.IsSecret(rtype) or MR.IsSecret(state) then return end
    local chat = Enum and Enum.AddOnRestrictionType and Enum.AddOnRestrictionType.Chat or 5
    if rtype ~= chat then return end
    Share.chatLockAt = (state == 1 or state == 2) and clock() or nil
end)

-- Channel cap is 10 including General and Trade. Don't walk every name.
MR:On("CHAT_MSG_SYSTEM", function(msg)
    if type(msg) ~= "string" or MR.IsSecret(msg) then return end
    if Share.OurThrottleLine(msg) then
        if MR.Guard then MR.Guard:Throttled() end
        return
    end
    local full = ERR_TOO_MANY_CHAT_CHANNELS
    if type(full) ~= "string" or msg ~= full then return end
    if MR.Net and MR.Net:NoSlots() then return end
    if channelName and not channelID and Share.joiningAt and now() - Share.joiningAt < 30 then
        channelName, channelID = nil, nil
        channelFailed = "your chat channel slots are full (10 at most) - sharing with your guild only"
    end
end)

MR:On("PLAYER_ENTERING_WORLD", function()
    hold(5) -- the game is touchy about addon messages right after a load
    -- Loading screens can drop us from channels: old proof no longer counts.
    local loadedAt = now()
    if Share.mainProofAt and Share.mainProofAt < loadedAt then Share.mainProofAt = nil end
    if MR.Net and MR.Net.bk.proofAt and MR.Net.bk.proofAt < loadedAt then MR.Net.bk.proofAt = nil end
    C_Timer.After(5, function()
        if MR.Net and MR.Net.bk.name and not MR.Net:BackupID() then MR.Net:RejoinBackup() end
        if channelName then
            refreshChannelID()
            if not channelID then Share:Rejoin() end
        end
    end)
end)

---------------------------------------------------------------------------
-- Sending (one message at a time, slowly)
---------------------------------------------------------------------------
-- Channel number, or 0 while we rejoin (the message waits).
function Share._channelTarget()
    if MR.Net then
        local id = MR.Net:DataChannel()
        if id then return id end
        if MR.Net.main.failingAt then return nil end -- the guild until it's tried again
    else
        refreshChannelID()
        if channelID then return channelID end
    end
    if channelName and not channelBlocked then
        Share:Rejoin()
        return 0
    end
end

-- Alternates realm channel and guild when both are there.
local function requestTarget()
    local m = mode()
    local guild = IsInGuild and IsInGuild()
    if m == "realm" then
        local chan = Share._channelTarget()
        if chan and guild then
            askFlip = not askFlip
            if askFlip then return "GUILD" end
            return "CHANNEL", chan
        end
        if chan then return "CHANNEL", chan end
    end
    if guild then return "GUILD" end
    return nil
end

-- Enum.SendAddonMessageResult codes: 3/8 throttle, 11 lockdown, 4 on CHANNEL
-- = custom channels not allowed, 7 on CHANNEL = stale channel number
-- (rejoin, retry once). Anything else is refused (e.g. trial accounts).
-- Share.lastCode keeps the raw code for AMT Monitor.
local function rawSend(text, dist, target)
    if #text > MAX_LEN then return "refused" end
    local send = C_ChatInfo and C_ChatInfo.SendAddonMessage or SendAddonMessage
    if not send then return "refused" end
    rememberSent(text)
    if dist == "CHANNEL" then Share.chanSentAt = now() end
    local ok, result = pcall(send, PREFIX, text, dist, target)
    if not ok then return "refused" end
    -- Older clients return a boolean.
    if result == false then return "throttle" end
    if type(result) ~= "number" or result == 0 then return "sent" end
    if result == 3 or result == 8 then return "throttle", result end
    Share.lastCode = { code = result, dist = dist, at = now() }
    if result == 11 then return "lockdown" end
    if dist == "CHANNEL" and result == 4 then return "nochannel" end
    if dist == "CHANNEL" and result == 7 then return "badchannel" end
    return "refused"
end

local function enqueue(item)
    if #queue >= 12 then return false end
    queue[#queue + 1] = item
    return true
end

-- Queued messages that can go now. Ones the guard is holding back don't
-- count, so they can't stall the price stream behind them.
function Share.Ready()
    local n, t = 0, clock()
    for i = 1, #queue do
        local w = queue[i].guardWait
        if not w or t >= w then n = n + 1 end
    end
    return n
end

-- Answers jump ahead of our unsent stream messages.
function Share._enqueueFirst(item)
    if #queue >= 12 then return false end
    -- queue[1] may be mid-send.
    for i = 2, #queue do
        local q = queue[i]
        if q.job and q.job.sweep then
            table.insert(queue, i, item)
            return true
        end
    end
    queue[#queue + 1] = item
    return true
end

-- Hand-asked requests (Browse Refresh) go ahead of everything unsent. A full
-- queue drops its last ordinary message so these are never lost.
function Share._enqueuePriority(item)
    if #queue >= 20 then
        local dropped = false
        for i = #queue, 2, -1 do
            if not queue[i].priority and not (queue[i].job and (queue[i].job.msgs or 0) > 0) then
                table.remove(queue, i)
                dropped = true
                break
            end
        end
        if not dropped then return false end
    end
    item.priority = true
    local pos = 1
    while queue[pos] and queue[pos].priority do pos = pos + 1 end
    table.insert(queue, pos, item)
    return true
end

-- { item, scanMinute, market, lowest, quantity, auctions, sold, avg7, avg30 }
-- 0 = unknown. sold is always 0 but kept so older versions parse the rest.
-- Only our own averages go out. lean (streams) drops the last three.
local function priceRecord(id, cur, lean)
    local s = lean and {} or DB:Stats(id) or {}
    local sold = 0
    local avg7 = (not s.avgShared and (s.days7 or 0) >= 2) and s.avg7 or 0
    local avg30 = (not s.avgShared and (s.days30 or 0) >= 3) and s.avg30 or 0
    local m = math.floor(cur.m)
    return { id, math.floor(cur.ts / 60), m, math.min(math.floor(cur.min or m), m),
        math.floor(cur.qty or 0), math.floor(cur.num or 0), sold, math.floor(avg7 or 0), math.floor(avg30 or 0) }
end

-- Average as tenths of a percent off market: 0 = unknown, else zz(diff) + 1.
local function avgCode(avg, m)
    if not avg or avg <= 0 or m <= 0 then return 0 end
    return zz(math.floor((avg - m) * 1000 / m + 0.5)) + 1
end
local function avgFrom(c, m)
    if not c or c == 0 then return 0 end
    local v = math.floor(m + m * unzz(c - 1) / 1000 + 0.5)
    return v > 0 and v or 0
end

-- Format 2 body, base 62 with "" for 0, trailing empties dropped:
--   newestMinute/entry;entry;...
--   entry = itemGap:minutesBeforeNewest:market:market-lowest:quantity:auctions:sold:avg7code:avg30code
-- Sorts recs in place.
local function encodeRecords(recs)
    table.sort(recs, function(a, b) return a[1] < b[1] end)
    local base = 0
    for _, r in ipairs(recs) do if r[2] > base then base = r[2] end end
    local parts, prev = {}, 0
    for i, r in ipairs(recs) do
        local f = { r[1] - prev, base - r[2], r[3], r[3] - r[4], r[5], r[6], r[7], avgCode(r[8], r[3]), avgCode(r[9], r[3]) }
        local n = #f
        while n > 3 and f[n] == 0 do f[n] = nil; n = n - 1 end
        for k = 1, n do f[k] = e62(f[k]) end
        parts[i] = table.concat(f, ":")
        prev = r[1]
    end
    return e62(base) .. "/" .. table.concat(parts, ";")
end

-- Either format. Stops at anything malformed.
local function decodeRecords(body, ver)
    local out = {}
    if ver == OLD_VERSION then
        -- 2.5: item:scanTime:market:lowest:quantity:auctions:sold:avg7:avg30, base 36
        for entry in body:gmatch("[^;]+") do
            local f = {}
            for part in entry:gmatch("[^:]+") do
                if not part:match("^%w+$") then f = nil break end
                f[#f + 1] = n36(part)
            end
            if f and #f >= 5 then
                out[#out + 1] = { f[1], f[2], f[3], f[4], f[5], f[6] or 0, f[7] or 0, f[8] or 0, f[9] or 0 }
            end
        end
        return out
    end
    local sb, rest = body:match("^(%w+)/(.*)$")
    local base = d62(sb)
    if not base or base <= 0 then return out end
    local prev = 0
    for entry in rest:gmatch("[^;]+") do
        local f = {}
        for part in (entry .. ":"):gmatch("([^:]*):") do
            local v = d62(part)
            if not v then return out end
            f[#f + 1] = v
        end
        if #f < 3 or #f > 9 then return out end
        local id = prev + f[1]
        prev = id
        local m = f[3]
        out[#out + 1] = { id, base - (f[2] or 0), m, m - (f[4] or 0), f[5] or 0, f[6] or 0, f[7] or 0, avgFrom(f[8], m), avgFrom(f[9], m) }
    end
    return out
end

-- History answer: item/baseDay/ then daysBack:market:lowest:quantity per day.
-- 2.6 and 2.7.0 may append the day's sales; we ignore them.
local function buildHistory(job)
    local it = DB:Item(job.id)
    if not it then return nil end
    local header = "D" .. VERSION .. "," .. Share.ReplyTag(job.tag) .. "," .. job.rid .. "," .. b36(job.id) .. "/" .. b36(job.base) .. "/"
    local parts, used, len = {}, {}, #header
    local byDay = {}
    DB.EachDay(it, job.base - HISTORY_MAX, function(day, m, lo, q) byDay[day] = { m, lo, q } end)
    while #job.items > 0 do
        local back = job.items[1]
        local d = byDay[job.base - back]
        local e = d and d[DB.D_MARKET] and table.concat({
            b36(back), b36(d[DB.D_MARKET]), b36(d[DB.D_MIN] or d[DB.D_MARKET]),
            b36(d[DB.D_QTY] or 0),
        }, ":")
        if e and len + #e + 1 > MAX_LEN then break end
        table.remove(job.items, 1)
        if e then
            parts[#parts + 1] = e
            used[#used + 1] = back
            len = len + #e + 1
        end
    end
    if #parts == 0 then return nil end
    return header .. table.concat(parts, ";"), used
end

-- Worst-case encoded size (full item ID, time counted from now), so we can
-- fill a message without re-encoding each time.
local function recordBound(r, nowMin)
    local m = r[3]
    local n = #e62(r[1]) + #e62(math.max(0, nowMin - r[2])) + #e62(m) + #e62(m - r[4]) + #e62(r[5]) + #e62(r[6])
        + #e62(r[7]) + #e62(avgCode(r[8], m)) + #e62(avgCode(r[9], m))
    return n + 9 -- 8 separators and the ";" between records
end

local function buildAnswer(job)
    if job.kind == "history" then return buildHistory(job) end
    local header = "A" .. VERSION .. "," .. Share.ReplyTag(job.tag) .. "," .. job.rid .. ","
    -- Allow 10 min of clock skew.
    local nowMin = math.floor(now() / 60) + 10
    local recs, used = {}, {}
    -- Keep a byte free for the stream's "Z" end marker.
    local bound = #header + 6 + (job.sweep and 1 or 0) -- "newestMinute/"
    local limit = MAX_LEN - (job.sweep and 1 or 0)
    local exact = false
    while #job.items > 0 do
        local id = table.remove(job.items, 1)
        local it = DB:Item(id)
        local cur = it and it.cur
        if cur and cur.m and cur.ts and (not cur.gone or cur.goneAt) then
            local rec = priceRecord(id, cur, job.sweep ~= nil)
            local add = recordBound(rec, nowMin)
            local fits = bound + add <= MAX_LEN
            if not fits then
                -- Near full: measure exactly.
                local try = {}
                for i, r in ipairs(recs) do try[i] = r end
                try[#try + 1] = rec
                local len = #header + #encodeRecords(try)
                fits = len <= limit
                if fits then add = len - bound; exact = true end
            end
            if not fits then
                table.insert(job.items, 1, id)
                break
            end
            recs[#recs + 1] = rec
            used[#used + 1] = id
            bound = bound + add
        end
    end
    if #recs == 0 then return nil end
    local text = header .. encodeRecords(recs)
    -- encodeRecords sorted recs, so find the last item taken by ID.
    while #text > limit and #recs > 1 do
        local id = table.remove(used)
        table.insert(job.items, 1, id)
        for i = #recs, 1, -1 do if recs[i][1] == id then table.remove(recs, i) break end end
        text = header .. encodeRecords(recs)
    end
    return text, used
end

-- Returns true when the queue moved, so the caller can try the next one.
local function sendNext()
    if #queue == 0 or pausedReason() or not canSend() then return false end
    local item = queue[1]
    -- Busy or cooling off: only urgent channel messages, which may jump ahead.
    if MR.Guard and not MR.Guard:MayChannel(item) then
        local pick
        for i = 2, #queue do
            if MR.Guard:MayChannel(queue[i]) then pick = i break end
        end
        if not pick then return false end
        item = table.remove(queue, pick)
        table.insert(queue, 1, item)
    end
    local text, used = item.text, nil
    if item.job then
        if item.job.cancelled then table.remove(queue, 1) return true end
        text, used = buildAnswer(item.job)
        if not text then table.remove(queue, 1) return true end
        -- Mark the stream's last message with "Z".
        local s = item.job.sweep
        if s and #item.job.items == 0 and #s.carry == 0 and s.i > #s.list then
            local head, rest = text:match("^([^,]+,[^,]+,[^,]+),(.*)$")
            if head then text = head .. "Z," .. rest end
        end
    end
    if item.dist == "CHANNEL" then
        -- Look the number up now; it can change after a loading screen.
        local id, on
        if item.chan == "backup" then
            id, on = MR.Net and MR.Net:BackupID(), "backup"
        elseif item.chan == "main" or not MR.Net then
            refreshChannelID()
            id, on = channelID, "main"
        else
            -- Replies stay on main while it works: older versions can't hear the backup.
            local job = item.job
            id, on = MR.Net:DataChannel(item.answers ~= nil or (job ~= nil and (job.reply or (job.sweep ~= nil and job.sweep.relay ~= nil))))
        end
        -- The number exists before the join completes; sends then are refused.
        if on == "main" and Share.joiningAt then id = nil end
        if on == "backup" and MR.Net and MR.Net.bk.joiningAt then id = nil end
        if id and id > 0 then
            item.target, item.sentOn, item.chanWait = id, on, nil
        else
            local function putBack()
                if used then for i = #used, 1, -1 do table.insert(item.job.items, 1, used[i]) end end
            end
            local canWait = not channelBlocked
                and (item.chan ~= nil or not (MR.Net and MR.Net.main.failingAt))
            item.chanWait = item.chanWait or clock()
            if canWait and clock() - item.chanWait < 20 then
                putBack()
                if item.chan == "backup" then MR.Net:RejoinBackup() else Share:Rejoin() end
                hold(2)
                return false
            end
            putBack()
            if item.probe and MR.Net then MR.Net:ProbeResult(item.chan, false) end
            if not item.status and IsInGuild and IsInGuild() then
                item.dist, item.target, item.chanWait, item.chan = "GUILD", nil, nil, nil
            else
                table.remove(queue, 1)
            end
            return true
        end
    end
    local result, code = rawSend(text, item.dist, item.target)
    if result ~= "sent" and used then
        for i = #used, 1, -1 do table.insert(item.job.items, 1, used[i]) end
    end
    if result == "throttle" then
        Share.stats.throttled = Share.stats.throttled + 1
        if MR.Guard then
            -- 8: the channel itself is limited, not just us.
            if code == 8 and item.dist == "CHANNEL" then
                MR.Guard:StartCool("the game is limiting messages on the channel")
            else
                MR.Guard:Throttled()
            end
        end
        tokens = 0
        paceScale = math.max(PACE_MIN, paceScale * 0.75)
        paceCalmAt = clock()
        backoff = backoff > 0 and math.min(MAX_BACKOFF, backoff * 2) or 1
        hold(backoff)
        return false
    elseif result == "lockdown" then
        hold(30)
        return false
    elseif result == "badchannel" then
        -- Rejoin and retry once.
        Share.stats.badChannel = (Share.stats.badChannel or 0) + 1
        local onBackup = item.sentOn == "backup"
        if item.probe then
            if MR.Net then MR.Net:ProbeResult(item.chan, false) end
            table.remove(queue, 1)
            return false
        end
        -- A refusal right after joining is normal. Failing means 3+ in a
        -- row over 20s or more, each after a fresh rejoin.
        Share.strikes = Share.strikes or {}
        local key = onBackup and "backup" or "main"
        local st = Share.strikes[key]
        if not st or now() - st.last > 120 then
            st = { n = 0, first = now() }
            Share.strikes[key] = st
        end
        st.n, st.last = st.n + 1, now()
        if st.n < 3 or now() - st.first < 20 then item.chanRetried = nil end
        if not item.chanRetried then
            item.chanRetried = true
            hold(5 * st.n)
            if onBackup then
                if MR.Net then MR.Net.bk.proofAt = nil end
            else
                Share.mainProofAt = nil
            end
            if MR.Net then
                MR.Net:Note("the game refused a message on the %s channel (invalid channel, %d in a row)",
                    onBackup and "backup" or "main", st.n)
            end
            if onBackup then
                MR.Net.bk.rejoinAt = nil
                MR.Net:LeaveBackup()
                MR.Net:RejoinBackup()
            else
                Share.rejoinAt = nil
                Share:Rejoin(true, "the game refused a message")
            end
            return false
        end
        item.chanRetried = nil
        Share.strikes[key] = nil
        if onBackup then
            MR.Net:BackupFailed(7)
            if item.status then table.remove(queue, 1) else item.chan = nil end
            return false
        end
        if not MR.Net then
            Share:ChannelNotAllowed()
        elseif MR.Net:MainFailed(7) then
            -- Backup carries prices; main is retried every 10 min.
            if item.chan == "main" then
                if item.status then table.remove(queue, 1) else item.chan = nil end
            end
            return false
        end
        if not item.status and IsInGuild and IsInGuild() then
            item.dist, item.target, item.chan = "GUILD", nil, nil
        else
            table.remove(queue, 1)
        end
        return false
    elseif result == "nochannel" then
        -- Blizzard disallows it on this client. Respect that; guild only.
        Share:ChannelNotAllowed()
        if not item.status and IsInGuild and IsInGuild() then
            item.dist, item.target = "GUILD", nil
        else
            table.remove(queue, 1)
        end
        return false
    elseif result == "refused" then
        -- e.g. trial accounts. Three in a row: stop sending for 10 min.
        Share.stats.refused = (Share.stats.refused or 0) + 1
        refusedRow = refusedRow + 1
        table.remove(queue, 1)
        if refusedRow >= 3 then
            refusedRow = 0
            wipe(queue)
            hold(600)
        end
        return false
    end
    refusedRow = 0
    backoff = 0
    tokens = tokens - 1
    Share.stats.sent = Share.stats.sent + 1
    if item.probe and MR.Net then MR.Net:ProbeResult(item.chan, true) end
    if item.dist == "CHANNEL" and Share.strikes then Share.strikes[item.sentOn == "backup" and "backup" or "main"] = nil end
    if item.dist == "CHANNEL" then Share._proof(item.sentOn == "backup" and "backup" or "main") end
    local sk = type(text) == "string" and text:sub(1, 1)
    if sk == "A" or sk == "M" or sk == "D" or sk == "F" then
        if sk == "A" and used then Share.stats.shared = (Share.stats.shared or 0) + #used end
        local was = Share.sentPricesAt
        Share.sentPricesAt = now()
        if not was or now() - was >= 1 then MR:Fire("NET_SENT", sk, item.job and item.job.sweep and true or nil) end
        -- Network map draws the answer going to the asker.
        if item.job and item.job.asker and item.job.asker ~= "" then MR:Fire("NET_SENT_TO", item.job.asker, item.job.rid) end
    elseif sk == "Q" or sk == "B" or sk == "H" or sk == "L" or sk == "R" then
        MR:Fire("NET_ASKED", sk)
    end
    if item.job and item.job.sweep then
        -- Items that didn't fit go back to the front.
        local s = item.job.sweep
        if s == sweep or s == Share.heldSweep then
            for _, id in ipairs(item.job.items) do s.carry[#s.carry + 1] = id end
            s.sent = s.sent + #(used or {})
        end
        Share.stats.streamed = (Share.stats.streamed or 0) + #(used or {})
        local t = now()
        for _, id in ipairs(used or {}) do Share.streamedAt[id] = t end
        table.remove(queue, 1)
        return true
    end
    if item.job then
        item.job.msgs = (item.job.msgs or 0) + 1
        if #item.job.items > 0 and item.job.msgs < (item.job.maxMsgs or MAX_ANSWER_MSGS) then return true end -- keep it queued
    end
    table.remove(queue, 1)
    return true
end

---------------------------------------------------------------------------
-- Answering other players
---------------------------------------------------------------------------
local function fresh(cur)
    if not (cur and cur.m and cur.ts and now() - cur.ts <= MAX_SHARE_AGE) then return false end
    return not cur.gone or (cur.goneAt ~= nil and now() - cur.goneAt <= Share.GONE_SHARE_FOR)
end

-- rid -> asker and when heard, for the network map. Cleared past 300.
Share.askedBy, Share.askedN, Share.askHeardAt = {}, 0, {}
function Share._noteAsker(rid, sender)
    if type(rid) ~= "string" or type(sender) ~= "string" or Share.askedBy[rid] then return end
    if Share.askedN >= 300 then Share.askedBy, Share.askedN, Share.askHeardAt = {}, 0, {} end
    Share.askedBy[rid] = sender
    Share.askHeardAt[rid] = GetTime()
    Share.askedN = Share.askedN + 1
end

local function scheduleAnswer(key, rid, tag, items, dist, target, extra)
    if #items == 0 then return end
    local job = { rid = rid, tag = tag, items = items, dist = dist, target = target, reply = true,
        asker = type(key) == "string" and type(rid) == "string" and key:sub(1, #key - #rid) or nil }
    for k, v in pairs(extra or {}) do job[k] = v end
    jobs[key] = job
    -- Random wait so only one player answers; hearing an answer cancels the
    -- rest. Whoever saw the prices most recently (themselves) goes first.
    local newest = 0
    for _, id in ipairs(items) do
        local it = DB:Item(id)
        if it and it.cur and it.cur.ts and not it.cur.net and it.cur.ts > newest then newest = it.cur.ts end
    end
    C_Timer.After(Share.AnswerWait((job.single or job.fresh) and newest or nil, job.single), function()
        jobs[key] = nil
        if job.cancelled or pausedReason() then return end
        local add = job.single and Share._enqueuePriority or Share._enqueueFirst
        if add({ job = job, dist = dist, target = target }) then
            Share.stats.answered = Share.stats.answered + 1
            Share._sendNow() -- so others hear it before their own timer fires
        end
    end)
end

-- Where an answer would go: the channel our prices use now (the backup
-- while the main channel is down). Nil when there's no channel to answer on.
function Share._answerTarget(dist)
    if dist ~= "CHANNEL" then return nil end
    if MR.Net then return (MR.Net:DataChannel(true)) end
    refreshChannelID()
    return channelID
end

local function onRequest(sender, rid, tag, body, dist)
    local key = sender .. rid
    if seenReq[key] then return end
    seenReq[key] = now()
    local target = Share._answerTarget(dist)
    if dist == "CHANNEL" and not target then return end
    local items, asked = {}, 0
    for entry in body:gmatch("[^;]+") do
        local sid, st = entry:match("^(%w+):(%w+)$")
        local id, t = n36(sid), n36(st)
        asked = asked + 1
        if id and t then
            heardAsk[id] = now()
            local it = DB:Item(id)
            local cur = it and it.cur
            if fresh(cur) and cur.ts >= t * 60 + NEWER_BY then items[#items + 1] = id end
        end
        if #items >= 24 then break end
    end
    scheduleAnswer(key, rid, tag, items, dist, target, asked == 1 and { single = true } or { fresh = true })
end

local function onBucketRequest(sender, rid, tag, body, dist)
    local key = sender .. rid
    if seenReq[key] then return end
    seenReq[key] = now()
    local target = Share._answerTarget(dist)
    if dist == "CHANNEL" and not target then return end
    local sb, ss = body:match("^(%w+),(%w+)$")
    local bucket, since = n36(sb), n36(ss)
    if not bucket or not since then return end
    heardBucket[bucket] = now()
    othersBuckets[rid] = { bucket, since }
    local after = math.max(since * 60, now() - MAX_SHARE_AGE)
    local list = {}
    for id, it in pairs(MR.market.items) do
        if id % BUCKETS == bucket and fresh(it.cur) and it.cur.ts > after + 59 then
            list[#list + 1] = { id, it.cur.ts }
        end
    end
    -- Oldest first so the asker can page forward with "since".
    table.sort(list, function(a, b) return a[2] < b[2] end)
    local items = {}
    for i = 1, math.min(#list, BUCKET_ANSWER_ITEMS) do items[i] = list[i][1] end
    scheduleAnswer(key, rid, tag, items, dist, target, { maxMsgs = BUCKET_ANSWER_MSGS })
end

-- Someone finished a full scan: ask a bit faster for a while.
local function onScanNews(sender, body, dist)
    local sts = body:match("^(%w+)")
    Share:OnVersion(sender, body:match("^%w+,%w*,([%d%.]+)$"))
    local tm = n36(sts)
    if not tm then return end
    local ts, t = tm * 60, now()
    if ts > t + 600 or ts < t - MAX_SHARE_AGE then return end
    local market = MR.market
    if ts > (market.netFull or 0) then market.netFull = ts end
    -- On the open channel it's believed once their stream carries prices
    -- (onStreamMessage), which may come before or after the news.
    local proven = Share.provenScans[sender]
    if dist ~= "CHANNEL" or (proven and math.abs(proven - ts) <= 600) then
        Share._catchUp(ts)
        return
    end
    Share.scanNews[sender] = { ts = ts, at = t }
    for who, n in pairs(Share.scanNews) do
        if t - n.at > 1800 then Share.scanNews[who] = nil end
    end
end
Share.scanNews = {}
Share.provenScans = {}
Share.ASK_KINDS = { Q = true, B = true, H = true, L = true, R = true, G = true }
Share.REPLY_KINDS = { A = true, M = true, D = true, U = true }

-- Someone has a newer full scan: ask more often for a while.
function Share._catchUp(ts)
    local t = now()
    if ts <= (MR.market.lastFull or 0) + 600 then return end
    local was = t < catchUpUntil
    catchUpUntil = t + CATCHUP_FOR
    if not was then
        C_Timer.After(20 + math.random() * 40, function() pcall(Share.Ask, Share) end)
    end
end

-- Bitmask of days we have in a 30-day page (page 0 = the 30 days back from base).
local function historyMask(it, base, page)
    page = page or 0
    local first = page * HISTORY_DAYS
    local mask, count = 0, 0
    DB.EachDay(it, base - (first + HISTORY_DAYS - 1), function(day, m)
        local i = base - day - first
        if m and i >= 0 and i < HISTORY_DAYS then
            mask = mask + 2 ^ i
            count = count + 1
        end
    end)
    return mask, count
end

local function hasBit(mask, back)
    return math.floor(mask / 2 ^ back) % 2 == 1
end

local function onHistoryRequest(sender, rid, tag, body, dist)
    local key = sender .. rid
    if seenReq[key] then return end
    seenReq[key] = now()
    local target = Share._answerTarget(dist)
    if dist == "CHANNEL" and not target then return end
    local sid, sbase, smask, spage = body:match("^(%w+),(%w+),(%w+),?(%w*)$")
    local id, base, mask = n36(sid), n36(sbase), n36(smask)
    local page = spage ~= "" and n36(spage) or 0
    if not id or not base or not mask or not page or page >= HISTORY_PAGES then return end
    if math.abs(base - MR.Today()) > 1 then return end
    if page == 0 then heardHistory[id] = now() end
    local it = DB:Item(id)
    if not it then return end
    local first = page * HISTORY_DAYS
    local days = {}
    DB.EachDay(it, base - (first + HISTORY_DAYS - 1), function(day, m)
        local back = base - day
        if m and back >= first and back < first + HISTORY_DAYS and not hasBit(mask, back - first) then days[#days + 1] = back end
    end)
    table.sort(days)
    if #days < HISTORY_MIN_FILL then return end
    scheduleAnswer(key, rid, tag, days, dist, target, { kind = "history", id = id, base = base })
end

---------------------------------------------------------------------------
-- Receiving prices
---------------------------------------------------------------------------
-- Last 200 price messages and what we did with them, for AMT Monitor.
Share.readLog = {}
Share.readOrder = {}
Share.readNote = function(rid, r)
    if not rid then return end
    if not Share.readLog[rid] then
        Share.readOrder[#Share.readOrder + 1] = rid
        if #Share.readOrder > 200 then Share.readLog[table.remove(Share.readOrder, 1)] = nil end
    end
    Share.readLog[rid] = r
end

local updateQueued
local function dataChanged()
    if updateQueued then return end
    updateQueued = true
    C_Timer.After(5, function()
        updateQueued = false
        MR:Fire("DATA_UPDATED")
    end)
end

local function nearPrice(value, price)
    return value and value > 0 and value <= price * OUTLIER and value >= price / OUTLIER
end

local function accept(id, ts, m, lo, qty, sender, extra)
    local it = DB:Item(id)
    local cur = it and it.cur
    if cur and cur.ts and cur.ts >= ts - 60 then return false, "had" end
    local known = cur and cur.m
    -- None listed: keep the last price, flag it gone.
    if qty == 0 then
        if known and known > 0 then
            if not cur.gone then cur.goneAt = ts end
            cur.qty, cur.num, cur.ts, cur.gone, cur.net = 0, 0, ts, true, true
            cur.dq, cur.dp, cur.fq, cur.fp = nil, nil, nil, nil
        else
            DB:Item(id, true).cur = { m = m, min = math.min(lo, m), qty = 0, num = 0, ts = ts, gone = true, goneAt = ts, net = true }
        end
        DB.Touch()
        Share.stats.updated = Share.stats.updated + 1
        if MR.Net then MR.Net:Updated() end
        return true
    end
    -- Outliers need a second player, unless ours is old or theirs is a
    -- full scan with several auctions.
    local alone = (cur and cur.ts and now() - cur.ts > Share.OUTLIER_OLD)
        or (extra.scan and (extra.num or 0) >= Share.OUTLIER_AUCTIONS)
    if known and known > 0 and not alone and (m > known * OUTLIER or m < known / OUTLIER) then
        local p = pending[id]
        if p and p.sender ~= sender and math.abs(p.m - m) <= m * 0.25 then
            pending[id] = nil
        else
            pending[id] = { sender = sender, m = m, at = now() }
            Share.stats.ignored = Share.stats.ignored + 1
            return false, "outlier"
        end
    end
    local num = (extra.num and extra.num > 0 and extra.num <= qty) and extra.num or 1
    DB:Record(id, { m, math.min(lo, m), qty, num }, ts, nil, nil, false)
    local rec = DB:Item(id)
    if rec and rec.cur then rec.cur.net = true end
    if MR.Guard then MR.Guard:Shared(id, sender, m, ts) end
    -- Their averages are kept apart from ours.
    local avg7 = nearPrice(extra.avg7, m) and extra.avg7 or nil
    local avg30 = nearPrice(extra.avg30, m) and extra.avg30 or nil
    if rec and (avg7 or avg30) then
        rec.ns = { ts = ts, a7 = avg7, a30 = avg30 }
        DB.Touch()
    end
    Share.stats.updated = Share.stats.updated + 1
    if MR.Net then MR.Net:Updated() end
    return true
end

-- Someone answered: drop the items they covered, unless ours is newer by
-- NewerThanAnswer(). No recs (history): drop the whole answer.
Share.NEWER_THAN_ANSWER = 600
Share.NEWER_THAN_ANSWER_CROWD = 3600 -- big crowd: only an hour newer is worth resending
function Share.NewerThanAnswer()
    local st = Share.crowdState
    return (st and st.answer) and Share.NEWER_THAN_ANSWER_CROWD or Share.NEWER_THAN_ANSWER
end
local function cancelAnswers(rid, recs)
    local heard
    if recs then
        heard = {}
        for _, f in ipairs(recs) do
            if f[1] and f[2] then heard[f[1]] = f[2] * 60 end
        end
    end
    local function trim(job)
        if not heard then job.cancelled = true return end
        local keep = {}
        for _, id in ipairs(job.items or {}) do
            local it = DB:Item(id)
            local ts = it and it.cur and it.cur.ts
            if not heard[id] or (ts and ts > heard[id] + Share.NewerThanAnswer()) then keep[#keep + 1] = id end
        end
        job.items = keep
        if #keep == 0 then job.cancelled = true end
    end
    for _, job in pairs(jobs) do
        if job.rid == rid then trim(job) end
    end
    for _, item in ipairs(queue) do
        -- A plain cancel only stops answers that haven't started.
        if item.job and item.job.rid == rid and (heard or (item.job.msgs or 0) == 0) then trim(item.job) end
    end
end

-- "a:b:c" -> { n36(a), n36(b), n36(c) }, or nil if any part isn't base 36.
local function fields(entry)
    local out = {}
    for part in entry:gmatch("[^:]+") do
        if not part:match("^%w+$") then return nil end
        out[#out + 1] = n36(part)
    end
    return out
end

function Share.IsMyRequest(rid) return type(rid) == "string" and myRequests[rid] ~= nil end

-- Stream ids: "s<scanTime>X<seq>", "Z" appended on the last. Hearing all of
-- one means we're up to date to that scan. A relay that skipped slices is
-- "p<scanTime>X<seq>Y<rid>[Z]": complete only for the asker.
-- A newer scan only takes over once STREAM_PROOF of its messages have
-- carried prices: one made-up message can't stop everyone's streams. Ours
-- then waits, and carries on if theirs stops before the end.
Share.STREAM_PROOF = 3
local function onStreamMessage(sender, rid, dist, priced)
    local sts, seq, last = rid:match("^s([0-9a-z]+)X([0-9a-z]+)(Z?)$")
    local req
    if not sts then sts, seq, req, last = rid:match("^p([0-9a-z]+)X([0-9a-z]+)Y([0-9a-z]+)(Z?)$") end
    sts, seq = n36(sts), n36(seq)
    if not sts or not seq then return end
    local t = now()
    streamHeardAt = t
    -- Complete only if every seq from 1 to "Z" arrived. Seq back to 1 later
    -- is a new run; seq carrying on after a quiet spell is a resume.
    local key = tostring(sender) .. "|" .. (req and (sts .. "Y" .. req) or sts)
    local st = streamsHeard[key]
    if not st or (seq <= st.max and (t - st.at > STREAM_QUIET * 2 or (seq == 1 and st.got[1] and t - st.at > 10))) then
        st = { first = seq, got = {}, n = 0, max = 0, priced = 0 }
        streamsHeard[key] = st
    end
    if not st.got[seq] then
        st.got[seq] = true
        st.n = st.n + 1
        if (priced or 0) > 0 then st.priced = (st.priced or 0) + 1 end
    end
    if seq > st.max then st.max = seq end
    if seq < st.first then st.first = seq end
    st.at = t
    st.handled = nil
    -- Per channel: a guild stream isn't heard by an asker on the realm channel.
    local heardTs = sts * 60
    local chan = dist == "CHANNEL" and "CHANNEL" or "GUILD"
    if heardTs <= t + 600 and (st.priced or 0) >= Share.STREAM_PROOF then
        local ns = Share.newerStream[chan]
        if not ns or heardTs >= ns.ts or t - ns.at > STREAM_QUIET then Share.newerStream[chan] = { ts = heardTs, at = t } end
        local function covered(sw) return heardTs > sw.ts + 60 and (sw.dist == nil or sw.dist == chan) end
        if sweep and covered(sweep) then
            if not Share.heldSweep and not sweep.answering then
                sweep.pausedAt = sweep.pausedAt or t
                sweep.yielded = true
                Share.heldSweep = sweep
            end
            sweep = nil
        end
        local h = Share.heldSweep
        if h and covered(h) then
            if last == "Z" then Share.heldSweep = nil else h.yielded = true end
        end
        -- Two relays on one channel: older data (tie: later name) stops.
        if sweep and sweep.relay and (sweep.dist == nil or sweep.dist == chan) then
            isMe(sender) -- fills in myName
            if heardTs > sweep.ts + 60 or (math.abs(heardTs - sweep.ts) <= 60 and sender < (myName or "")) then
                sweep = nil
            end
        end
        if not Share.provenScans[sender] then
            for who, ts in pairs(Share.provenScans) do
                if t - ts > 7200 then Share.provenScans[who] = nil end
            end
        end
        Share.provenScans[sender] = heardTs
        local news = Share.scanNews[sender]
        if news and math.abs(news.ts - heardTs) <= 600 then
            Share.scanNews[sender] = nil
            Share._catchUp(heardTs)
        end
    end
    if req then Share.reqAnswered[req] = t end
    local forUs = not req or (myRequests[req] and myRequests[req].kind == "sync")
    local whole = st.first <= 1 and st.n >= seq
    if last == "Z" then st.complete = whole and forUs end
    -- Partial streams: ask for the rest once it goes quiet.
    if not Share.followUpArmed then
        Share.followUpArmed = true
        C_Timer.After(Share.FOLLOW_UP_WAIT + math.random() * 30, function() pcall(Share.FollowUp, Share) end)
    end
    if last == "Z" and whole and forUs then
        local market = MR.market
        if sts * 60 > (market.syncedTo or 0) then market.syncedTo = sts * 60 end
    end
    if last == "Z" and req and remote and remote.rid == req then remote.complete = true end
end

local function onAnswer(sender, rid, body, ver, dist)
    local incoming = decodeRecords(body, ver)
    cancelAnswers(rid, incoming)
    do
        local t, streamed = now(), Share.streamedAt
        for _, f in ipairs(incoming) do if f[1] then streamed[f[1]] = t end end
    end
    local c1 = rid:sub(1, 1)
    if c1 == "s" or c1 == "p" then onStreamMessage(sender, rid, dist, #incoming) end
    local t0 = now()
    local mine = myRequests[rid]
    local newest = 0
    local changed = false
    local r = { new = 0, had = 0, outlier = 0, old = 0 }
    for _, f in ipairs(incoming) do
        local id, tm, m, lo, qty = f[1], f[2], f[3], f[4], f[5]
        if id and tm and m and lo and qty and id > 0 and m > 0 and m < 1e11 and lo >= 0 and qty >= 0 and qty < 1e7 then
            local ts = tm * 60
            local extra = { num = f[6], sold = f[7], avg7 = f[8], avg30 = f[9], scan = (c1 == "s" or c1 == "p") }
            if ts <= t0 + 600 and ts >= t0 - MAX_SHARE_AGE then
                if outbox[id] and ts >= outbox[id] - 60 then outbox[id] = nil; outboxN = outboxN - 1 end
                if sweep then
                    local own = DB:Item(id)
                    if not (own and own.cur and own.cur.ts and own.cur.ts > ts + 60) then sweep.skip[id] = true end
                end
                local ok, why = accept(id, ts, m, lo, qty, sender, extra)
                if ok then changed = true end
                r[ok and "new" or why] = (r[ok and "new" or why] or 0) + 1
                if tm > newest then newest = tm end
            else
                r.old = r.old + 1
            end
        end
    end
    -- Page forward through our bucket, or someone else's from the same point.
    local bucket
    if mine and mine.kind == "bucket" then
        bucket = mine.bucket
    else
        local o = othersBuckets[rid]
        local since = MR.market.shareSince
        if o and since and (since[o[1]] or 0) >= o[2] then bucket = o[1] end
    end
    if bucket and newest > 0 then
        MR.market.shareSince = MR.market.shareSince or {}
        local since = MR.market.shareSince
        if newest > (since[bucket] or 0) then since[bucket] = newest end
    end
    Share.readNote(rid, r)
    if changed then dataChanged() end
end

local function wantsHistory(id)
    for _, v in ipairs(recent) do
        if v == id then return true end
    end
    return false
end

-- Only fills empty days, and only for items we opened (keeps saved data small).
local function onHistoryAnswer(sender, rid, body, ver)
    cancelAnswers(rid)
    local sid, sbase, list = body:match("^(%w+)/(%w+)/(.*)$")
    local id, base = n36(sid), n36(sbase)
    if not id or not base or not list then return end
    if not (myRequests[rid] or wantsHistory(id)) then return end
    local today = MR.Today()
    if base > today + 1 then return end
    local known = DB:Value(id)
    local it = DB:Item(id, true)
    local added = 0
    local have = {}
    DB.EachDay(it, today - HISTORY_MAX, function(day, m, lo, q, s, c, w) have[day] = { m, lo, q, s, c, w } end)
    local writes = {}
    for entry in list:gmatch("[^;]+") do
        local f = fields(entry) or {}
        local back, m, lo, qty = f[1], f[2], f[3], f[4]
        local day = back and base - back
        local plausible = m and m > 0 and m < 1e11 and (not known or known <= 0 or nearPrice(m, known))
        if plausible and lo and qty and back < HISTORY_MAX and day <= today and day > today - HISTORY_MAX
            and qty < 1e7 then
            local d = have[day]
            if not d then
                writes[day] = { m, math.min(lo, m), qty, nil, 1 }
                added = added + 1
            else
                local r = { d[1], d[2], d[3], d[4], d[5], d[6] }
                local changed = false
                if not d[1] then
                    r[1], r[2], r[3], r[5] = m, math.min(lo, m), qty, math.max(d[5] or 0, 1)
                    changed = true
                end
                if changed then
                    writes[day] = r
                    added = added + 1
                end
            end
        end
    end
    if added > 0 then DB.SetDays(it, writes) end
    if added > 0 then
        Share.stats.historyDays = (Share.stats.historyDays or 0) + added
        MR:Fire("HISTORY_RECEIVED", id)
    end
end

MR:On("CHAT_MSG_ADDON", function(prefix, text, dist, sender, target, _, localID, chanName)
    if prefix ~= PREFIX or mode() == "off" or not MR.market then return end
    if dist == "CHANNEL" and MR.Guard then MR.Guard:Heard() end
    if dist == "CHANNEL" and MR.Net and not MR.IsSecret(sender) and isMe(sender) then
        pcall(function() Share._proof(MR.Net:ChannelOf(localID, target, chanName)) end)
    end
    if type(text) ~= "string" or isMe(sender) then return end
    if MR.IsSecret(text) or MR.IsSecret(sender) then return end
    if isMyEcho(text) then return end
    if MR.Guard and MR.Guard:Blocked(sender) then return end
    local kind, ver, tag, rid, body = text:match("^(%a)(%w),(%w+),(%w+),(.*)$")
    if not kind then return end
    if dist == "CHANNEL" and MR.Net then
        if mode() ~= "realm" then return end
        pcall(MR.Net.Heard, MR.Net, sender, localID, target, chanName)
    end
    if kind == "N" or kind == "X" then
        if ver == VERSION and dist == "CHANNEL" and MR.Net then MR.Net:OnMessage(kind, sender, body) end
        return
    end
    if ver == VERSION then
        if realmUnknown() and tag ~= marketTag() then
            -- Adopt the most common tag, counting only same-faction senders
            -- (from "W"): Forever keeps faction AHs apart.
            local ours = hashTag(MR:MarketKey())
            local place = Share.peerPlaces[sender]
            local myFaction = UnitFactionGroup and UnitFactionGroup("player")
            if MR.IsSecret(myFaction) then myFaction = nil end
            local sameFaction = place and type(myFaction) == "string" and place.faction == myFaction
            if tag ~= ours and sameFaction then
                local set = heardTags[tag] or {}
                heardTags[tag] = set
                set[sender] = true
                local best, bestN = nil, 0
                for t, s in pairs(heardTags) do
                    local n = 0
                    for _ in pairs(s) do n = n + 1 end
                    if n > bestN then best, bestN = t, n end
                end
                adoptedTag = best
            end
        end
        if not tagAccepted(tag) then
            if kind == "A" then Share.readNote(rid, { why = "tag" }) end
            return
        end
        -- Answers carry the asker's tag, so only the sender's own messages count.
        if not Share.REPLY_KINDS[kind] and MR.isForever and tag ~= Share.OwnTag()
            and tag == Share.UnknownTag() and not realmUnknown() then
            Share.NoteUnknownHeard()
        end
    elseif ver == OLD_VERSION then
        -- 2.5: read their prices, never answer their asks (they can't read
        -- ours). Hearing them makes our asks also go out in their format.
        if tag ~= legacyTag() then return end
        if not (dist == "CHANNEL" and mode() ~= "realm") then oldPeerAt = now() end
        if not OLD_KINDS[kind] then return end
    else
        return
    end
    if dist == "CHANNEL" and mode() ~= "realm" then
        if kind == "A" then Share.readNote(rid, { why = "channel" }) end
        return
    end
    heard[#heard + 1] = now()
    Share.stats.received = Share.stats.received + 1
    Share.peers[sender] = now()
    -- For the network map: who each answer is for.
    local to
    if kind == "Q" or kind == "B" or kind == "H" or kind == "L" or kind == "R" then
        Share._noteAsker(rid, sender)
    elseif kind == "A" or kind == "M" or kind == "D" then
        to = Share.askedBy[rid]
    end
    if MR.Net then pcall(MR.Net.Activity, MR.Net, sender, kind, rid, to) end
    if MR.Guard and Share.ASK_KINDS[kind] and not MR.Guard:AskAllowed(sender) then return end
    if kind == "A" then
        local before = Share.stats.updated
        onAnswer(sender, rid, body, ver, dist)
        local got = Share.stats.updated - before
        if got > 0 then MR:Fire("NET_PRICES", sender, got) end
    elseif kind == "U" then
        Share:OnUpToDate(sender, body)
    elseif kind == "M" then
        Share:OnListingAnswer(sender, rid, body)
    elseif kind == "D" then
        onHistoryAnswer(sender, rid, body, ver)
    elseif kind == "F" then
        onScanNews(sender, body, dist)
    elseif kind == "V" then
        Share:OnVersion(sender, body)
    elseif kind == "W" then
        Share:OnPlace(sender, body)
    elseif kind == "P" or kind == "K" then
        -- Buys.lua
        if MR.Buys then MR.Buys:OnMessage(kind, sender, rid, body, dist) end
    elseif pausedReason() then
        return
    elseif kind == "Q" then
        onRequest(sender, rid, tag, body, dist)
    elseif kind == "B" then
        onBucketRequest(sender, rid, tag, body, dist)
    elseif kind == "H" then
        onHistoryRequest(sender, rid, tag, body, dist)
    elseif kind == "R" then
        Share:OnSyncRequest(sender, rid, body, dist, tag)
    elseif kind == "L" then
        Share:OnListingRequest(sender, rid, body, dist, tag)
    elseif kind == "G" then
        if MR.Buys then MR.Buys:OnMessage(kind, sender, rid, body, dist) end
    end
end)

---------------------------------------------------------------------------
-- Asking for prices that have gone stale
---------------------------------------------------------------------------
local function newRid() return b36(math.random(36 ^ 3, 36 ^ 4 - 1)) end

-- 2.5 can't read our asks but can answer a copy in its own format, so send
-- one (own rid) while a 2.5 player was heard recently.
local function oldPeersAround() return oldPeerAt > 0 and now() - oldPeerAt < OLD_PEER_FOR end
local function askOldPeers(kind, body, mine, dist, target)
    if not oldPeersAround() then return end
    local rid = newRid()
    if mine then
        local copy = {}
        for k, v in pairs(mine) do copy[k] = v end
        myRequests[rid] = copy
    end
    seenReq["me" .. rid] = now()
    enqueue({ text = kind .. OLD_VERSION .. "," .. legacyTag() .. "," .. rid .. "," .. body, dist = dist, target = target })
end

-- pages: 30-day history pages to ask for (3 for the Browse graph, 1 elsewhere).
function Share:Viewed(id, pages)
    if not id then return end
    for i = #recent, 1, -1 do if recent[i] == id then table.remove(recent, i) end end
    table.insert(recent, 1, id)
    while #recent > 40 do table.remove(recent) end
    -- Still looking 2s later: fetch missing graph days.
    C_Timer.After(2, function()
        if recent[1] == id then pcall(Share.AskHistory, Share, id, pages) end
    end)
end

function Share:AskHistory(id, maxPages)
    if pausedReason() or #queue > 2 then return end
    if busyCount() > BUSY_PER_MIN then return end
    local t = now()
    if t - lastHistoryAsk < HISTORY_GAP then return end
    if historyAskedAt[id] and t - historyAskedAt[id] < HISTORY_RETRY then return end
    if heardHistory[id] and t - heardHistory[id] < HEARD_HOLD then return end
    local base = MR.Today()
    local it = DB:Item(id)
    local pages = {} -- one request per 30-day page that's short
    for page = 0, math.min(maxPages or HISTORY_PAGES, HISTORY_PAGES) - 1 do
        local mask, have = historyMask(it, base, page)
        local ask = have < HISTORY_HAVE_ENOUGH
        -- Latest page also if recent days are missing (a few days offline).
        if not ask and page == 0 then
            local missing = 0
            for back = 1, Share.HISTORY_RECENT do if not hasBit(mask, back) then missing = missing + 1 end end
            ask = missing >= HISTORY_MIN_FILL
        end
        if ask then pages[#pages + 1] = { page, mask } end
    end
    if #pages == 0 then return end
    local dist, target = requestTarget()
    if not dist then return end
    historyAskedAt[id], lastHistoryAsk = t, t
    for _, pg in ipairs(pages) do
        local rid = newRid()
        myRequests[rid] = { kind = "history", id = id }
        seenReq["me" .. rid] = t
        local text = "H" .. VERSION .. "," .. marketTag() .. "," .. rid .. "," .. b36(id) .. "," .. b36(base) .. "," .. b36(pg[2])
        if pg[1] > 0 then text = text .. "," .. b36(pg[1]) end
        enqueue({ text = text, dist = dist, target = target })
        if pg[1] == 0 then
            -- 2.5's format: last 30 days only.
            askOldPeers("H", b36(id) .. "," .. b36(base) .. "," .. b36((historyMask(it, base, 0))), myRequests[rid], dist, target)
        end
    end
    Share.stats.asked = Share.stats.asked + 1
end

local function staleAge() return ((settings() and settings().shareAge) or 6) * 3600 end

-- Bag items and recently viewed first, then the oldest of the rest. Keeps a
-- short sorted list rather than sorting thousands of items.
local STALE_PICK = 30
local function staleList()
    local t, limit = now(), staleAge()
    local first, oldest, seen = {}, {}, {}
    local function skip(id)
        return (askedAt[id] and t - askedAt[id] < ITEM_RETRY) or (heardAsk[id] and t - heardAsk[id] < HEARD_HOLD)
    end
    local function considerFirst(id)
        if seen[id] then return end
        seen[id] = true
        if #first >= STALE_PICK or skip(id) then return end
        local it = DB:Item(id)
        local ts = it and it.cur and it.cur.ts or 0
        if t - ts > limit then first[#first + 1] = { id, ts } end
    end
    if MR.Bags and MR.Bags.SellableIDs then
        local ok, ids = pcall(MR.Bags.SellableIDs, MR.Bags)
        if ok and type(ids) == "table" then for _, id in ipairs(ids) do considerFirst(id) end end
    end
    for _, id in ipairs(recent) do considerFirst(id) end
    table.sort(first, function(a, b) return a[2] < b[2] end)
    local room = STALE_PICK - #first
    if room > 0 then
        local cutoff = t - limit
        for id, it in pairs(MR.market.items) do
            local cur = it.cur
            local ts = cur and cur.ts
            if ts and ts < cutoff and not seen[id] and not skip(id)
                and (#oldest < room or ts < oldest[#oldest][2]) then
                local i = #oldest
                if i >= room then oldest[i] = nil; i = i - 1 end
                while i > 0 and oldest[i][2] > ts do oldest[i + 1] = oldest[i]; i = i - 1 end
                oldest[i + 1] = { id, ts }
            end
        end
    end
    for _, e in ipairs(oldest) do first[#first + 1] = e end
    return first
end

-- Share of known items with a fresh price, cached 30s. Lets us skip an auto scan.
local coverageAt, coverageCache = -1e9, nil
function Share:Coverage()
    local t = now()
    if coverageCache and t - coverageAt < 30 then return coverageCache end
    coverageCache = self:CountCoverage(t)
    coverageAt = t
    return coverageCache
end
-- Uncached, for the network map, so opening the map can't shift the cache.
function Share:CountCoverage(t)
    t = t or now()
    local total, freshN, shared = 0, 0, 0
    local cutoff = t - FRESH_WINDOW
    if MR.market then
        for _, it in pairs(MR.market.items) do
            local cur = it.cur
            if cur and cur.ts and cur.m and not cur.gone then
                total = total + 1
                if cur.ts >= cutoff then
                    freshN = freshN + 1
                    if cur.net then shared = shared + 1 end
                end
            end
        end
    end
    return { total = total, fresh = freshN, shared = shared, share = total > 0 and freshN / total or 0 }
end
function Share:ForgetCoverage() coverageCache = nil end

function Share:FreshEnough()
    local c = self:Coverage()
    return c.total >= self.FRESH_MIN_ITEMS and c.share >= self.FRESH_SHARE, c
end

-- Tell others we have a fresh full scan.
function Share:AnnounceScan(ts, items)
    if pausedReason() then return end
    local dist, target = requestTarget()
    if not dist then return end
    -- Version goes last; 2.6.2 reads only the scan time.
    local ver = Share.MyVersion()
    enqueue({ text = "F" .. VERSION .. "," .. marketTag() .. "," .. newRid() .. "," .. b36((ts or now()) / 60) .. "," .. b36(items or 0)
        .. (ver and ("," .. ver) or ""), dist = dist, target = target })
end

function Share:Ask()
    if pausedReason() or #queue > 0 then return end
    if busyCount() > BUSY_PER_MIN then return end
    local dist, target = requestTarget()
    if not dist then return end
    local tag, rid = marketTag(), newRid()

    local stale = staleList()
    if #stale > 0 then
        local header = "Q" .. VERSION .. "," .. tag .. "," .. rid .. ","
        local parts, len = {}, #header
        for _, s in ipairs(stale) do
            local e = b36(s[1]) .. ":" .. b36(s[2] / 60)
            if len + #e + 1 > MAX_LEN then break end
            parts[#parts + 1] = e
            len = len + #e + 1
            askedAt[s[1]] = now()
        end
        myRequests[rid] = { kind = "items" }
        seenReq["me" .. rid] = now()
        enqueue({ text = header .. table.concat(parts, ";"), dist = dist, target = target })
        askOldPeers("Q", table.concat(parts, ";"), myRequests[rid], dist, target)
        Share.stats.asked = Share.stats.asked + 1
        return
    end

    -- Nothing stale: ask what's new in the next bucket (how unseen items arrive).
    local market = MR.market
    market.shareSince = market.shareSince or {}
    local since = market.shareSince
    local bucket
    for _ = 1, BUCKETS do
        market.shareBucket = ((market.shareBucket or -1) + 1) % BUCKETS
        local b = market.shareBucket
        if not (heardBucket[b] and now() - heardBucket[b] < HEARD_HOLD) then bucket = b break end
    end
    if not bucket then return end
    local floor = math.floor((now() - MAX_SHARE_AGE) / 60)
    local s = math.max(since[bucket] or 0, floor)
    since[bucket] = s
    myRequests[rid] = { kind = "bucket", bucket = bucket }
    enqueue({ text = "B" .. VERSION .. "," .. tag .. "," .. rid .. "," .. b36(bucket) .. "," .. b36(s), dist = dist, target = target })
    askOldPeers("B", b36(bucket) .. "," .. b36(s), myRequests[rid], dist, target)
    Share.stats.asked = Share.stats.asked + 1
end

-- Ask about these items now, as a plain "Q" so 2.6.x answers too. Returns
-- the count asked. opts.skip: re-ask gap (120s). opts.newer: accept prices
-- this much newer instead of an hour (done by reporting ours as older).
-- opts.first: jump the queue.
function Share:AskItems(ids, opts)
    if mode() == "off" or pausedReason() or not MR.market then return 0 end
    local skip = opts and opts.skip or 120
    local older = opts and opts.newer and math.max(0, NEWER_BY - opts.newer) or 0
    local dist, target = requestTarget()
    if not dist then return 0 end
    local t = now()
    local header = "Q" .. VERSION .. "," .. marketTag() .. ","
    local rid = newRid()
    header = header .. rid .. ","
    local parts, len = {}, #header
    for _, id in ipairs(ids or {}) do
        if not (askedAt[id] and t - askedAt[id] < skip) then
            local it = DB:Item(id)
            local ts = it and it.cur and it.cur.ts or 0
            if ts > older then ts = ts - older end
            local e = b36(id) .. ":" .. b36(ts / 60)
            if len + #e + 1 > MAX_LEN then break end
            parts[#parts + 1] = e
            len = len + #e + 1
            askedAt[id] = t
        end
    end
    if #parts == 0 then return 0 end
    myRequests[rid] = { kind = "items" }
    seenReq["me" .. rid] = t
    local add = (opts and opts.first) and Share._enqueuePriority or enqueue
    if not add({ text = header .. table.concat(parts, ";"), dist = dist, target = target }) then
        for _, entry in ipairs(parts) do askedAt[n36(entry:match("^(%w+)"))] = nil end
        return 0
    end
    askOldPeers("Q", table.concat(parts, ";"), myRequests[rid], dist, target)
    Share.stats.asked = Share.stats.asked + 1
    return #parts
end

---------------------------------------------------------------------------
-- Live stream: pass on fresh prices we saw at the auction house
---------------------------------------------------------------------------
local function pushTarget()
    if mode() == "realm" then
        local chan = Share._channelTarget()
        if chan then return "CHANNEL", chan end
    end
    if IsInGuild and IsInGuild() then return "GUILD" end
    return nil
end

---------------------------------------------------------------------------
-- Listings: asked while an item page is open away from the AH, or on
-- Request update. One player with listings 2+ min newer answers.
--   L  item:ourListingTime
--   M  item:time:market:units:auctions:price:units:auctions;...
---------------------------------------------------------------------------
local LISTING_NEWER = 120        -- answer only with listings this much newer
local LISTING_MAX_AGE = 24 * 3600
local LISTING_ASK_GAP = 30       -- automatic asks per item, page open
local LISTING_MANUAL_GAP = 15    -- Request update button
local LISTING_HEARD_HOLD = 30    -- someone else just asked or answered: wait
local LISTING_ASKS_PER_MIN = 6
local LISTING_WAIT = 12          -- show "asking..." this long
local listingAsked, listingHeard, listingAnswered, listingJobs, listingAsks = {}, {}, {}, {}, {}

function Share:AskingListings(id)
    return id ~= nil and now() - (listingAsked[id] or 0) < LISTING_WAIT
end

-- Seconds until Request update may ask about this item again.
function Share:ListingAskWait(id)
    if not id then return 0 end
    return math.max(0, LISTING_MANUAL_GAP - (now() - (listingAsked[id] or 0)))
end

-- Our last ask for this item has had its answers and nothing newer came:
-- nobody online has a newer price. Shown for 10 minutes.
Share.listingChecks = {}
function Share._priceTimes(id)
    local snap, it = DB:Listings(id), DB:Item(id)
    return snap and snap.ts or 0, it and it.cur and it.cur.ts or 0
end
function Share:ListingsUpToDate(id)
    local c = id and Share.listingChecks[id]
    if not c then return false end
    local age = now() - c.at
    if age < LISTING_WAIT or age > 600 then return false end
    local snapTs, curTs = Share._priceTimes(id)
    return snapTs == c.snapTs and curTs == c.curTs
end

-- manual: the player pressed Request update. Returns ok, reason.
function Share:RequestListings(id, manual)
    if not id or mode() == "off" or not MR.market then return false, "Price sharing is off (Settings)." end
    if pausedReason() then return false, "Sharing is paused right now." end
    local t = now()
    if t - (listingAsked[id] or 0) < (manual and LISTING_MANUAL_GAP or LISTING_ASK_GAP) then
        return false, "Already asked - answers arrive within a few seconds."
    end
    local snap = DB:Listings(id)
    if not manual then
        if t - (listingHeard[id] or 0) < LISTING_HEARD_HOLD then return false end
        if snap and t - snap.ts < LISTING_NEWER then return false end -- nobody can be newer yet
    end
    local n = 0
    for i = #listingAsks, 1, -1 do
        if t - listingAsks[i] > 60 then table.remove(listingAsks, i) else n = n + 1 end
    end
    if n >= LISTING_ASKS_PER_MIN then return false, "Asked about a lot of items just now - try again in a minute." end
    local dist, target = pushTarget()
    if not dist then return false, "Not connected to other players yet (no guild or realm channel)." end
    local text = "L" .. VERSION .. "," .. marketTag() .. "," .. newRid() .. "," .. b36(id) .. ":" .. b36(snap and snap.ts or 0)
    if not Share._enqueuePriority({ text = text, dist = dist, target = target }) then return false, "Busy sending - try again in a moment." end
    Share._sendNow()
    listingAsked[id] = t
    listingAsks[#listingAsks + 1] = t
    local snapTs, curTs = Share._priceTimes(id)
    Share.listingChecks[id] = { at = t, snapTs = snapTs, curTs = curTs }
    Share.stats.asked = Share.stats.asked + 1
    return true
end

-- tag: the asker's; the answer carries it so they can read it.
function Share:OnListingRequest(sender, rid, body, dist, tag)
    local key = sender .. rid
    if seenReq[key] then return end
    seenReq[key] = now()
    local sid, sts = body:match("^(%w+):(%w+)$")
    local id, theirs = n36(sid), n36(sts)
    if not id or not theirs then return end
    local t = now()
    listingHeard[id] = t
    local target = Share._answerTarget(dist)
    if dist == "CHANNEL" and not target then return end
    local snap = DB:Listings(id)
    if not snap or snap.ts < theirs + LISTING_NEWER or t - snap.ts > LISTING_MAX_AGE then return end
    if t - (listingAnswered[id] or 0) < 20 then return end
    local job = { ts = snap.ts }
    listingJobs[id] = job
    C_Timer.After(Share.AnswerWait(snap.src == "" and snap.ts or nil, true), function()
        if listingJobs[id] == job then listingJobs[id] = nil end
        if job.cancelled or pausedReason() then return end
        local s = DB:Listings(id)
        if not s then return end
        local head = "M" .. VERSION .. "," .. Share.ReplyTag(tag) .. "," .. rid .. "," .. b36(id) .. ":" .. b36(s.ts) .. ":"
            .. b36(s.market or 0) .. ":" .. b36(s.total) .. ":" .. b36(s.num) .. ":"
        if Share._enqueuePriority({ text = head .. DB.EncodeTiers(s.tiers, MAX_LEN - #head), dist = dist, target = target, answers = rid }) then
            listingAnswered[id] = now()
            Share.stats.answered = Share.stats.answered + 1
            Share._sendNow()
        end
    end)
end

function Share:OnListingAnswer(sender, rid, body)
    local sid, sts, sm, stot, snum, tiers = body:match("^(%w+):(%w+):(%w*):(%w*):(%w*):(.*)$")
    local id, ts = n36(sid), n36(sts)
    if not id or not ts then return end
    local t = now()
    listingHeard[id] = t
    -- Someone answered: ours still goes only if clearly newer.
    local job = listingJobs[id]
    local newerBy = Share.NewerThanAnswer()
    if job and job.ts <= ts + newerBy then job.cancelled = true end
    local mine = DB:Listings(id)
    if not (mine and mine.src == "" and mine.ts > ts + newerBy) then Share:DropAnswers(rid) end
    if ts > t + 600 or t - ts > LISTING_MAX_AGE then return end
    local snap = { market = n36(sm), total = n36(stot) or 0, num = n36(snum) or 0, tiers = DB.DecodeTiers(tiers) }
    -- Never store the real sender. "~" marks a made-up name.
    local name = "~" .. ((MR.Net and MR.Net.FakeName and MR.Net.FakeName(sender)) or "another player")
    if not DB:SaveListings(id, ts, snap, name) then return end
    local lo = snap.tiers[1] and snap.tiers[1][1]
    if snap.market and snap.market > 0 and lo and snap.total > 0 then
        if accept(id, ts, snap.market, lo, snap.total, sender, { num = snap.num }) then dataChanged() end
    end
    DB.Touch()
    MR:Fire("LISTINGS_UPDATED", id, name)
end

function Share:Push()
    pushTimer = nil
    if outboxN <= 0 then return end
    local t = now()
    local function later(wait)
        if pushTimer then return end
        pushTimer = true
        C_Timer.After(wait, function() pcall(Share.Push, Share) end)
    end
    local gap = PUSH_GAP * Share.CrowdFactor()
    if pausedReason() or busyCount() > BUSY_PER_MIN or #queue > 2 then return later(gap) end
    if t - lastPush < gap then return later(gap - (t - lastPush) + 1) end
    local dist, target = pushTarget()
    -- Mid-rejoin: retry soon rather than wait for the next price.
    if not dist then return later(PUSH_GAP) end
    -- Newest first; drop what went stale while waiting.
    local list = {}
    for id, ts in pairs(outbox) do
        local it = DB:Item(id)
        local cur = it and it.cur
        if t - ts > PUSH_MAX_AGE or not cur or cur.net or cur.ts ~= ts or not fresh(cur) then
            outbox[id] = nil; outboxN = outboxN - 1
        else
            list[#list + 1] = { id, ts }
        end
    end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    local items = {}
    for i = 1, math.min(#list, PUSH_ITEMS) do
        items[i] = list[i][1]
        outbox[list[i][1]] = nil; outboxN = outboxN - 1
    end
    if #items == 0 then return end
    lastPush = t
    local job = { rid = newRid(), tag = marketTag(), items = items, maxMsgs = 1 }
    if enqueue({ job = job, dist = dist, target = target }) then
        Share.stats.pushed = (Share.stats.pushed or 0) + #items
    end
    if outboxN > 0 then later(gap) end
end

function Share:Seen(id)
    if mode() == "off" or not id then return end
    local it = DB:Item(id)
    local cur = it and it.cur
    if not cur or cur.net or not fresh(cur) then return end
    if not outbox[id] then
        if outboxN >= PUSH_KEEP then return end
        outboxN = outboxN + 1
    end
    outbox[id] = cur.ts
    if not pushTimer then
        pushTimer = true
        C_Timer.After(PUSH_WAIT, function() pcall(Share.Push, Share) end)
    end
end
MR:RegisterCallback("PRICE_SEEN", function(id) pcall(Share.Seen, Share, id) end)

local function streamable(cur, s)
    return cur and cur.ts and cur.ts >= s.minTs and fresh(cur) and (s.relay or not cur.net)
end

-- Relay digest: prices newer than since, split into DIGEST_BUCKETS by item
-- ID, each slice an order-independent sum of (item, scan minute) hashes.
local function itemPrint(id, ts)
    return (id * 7919 + math.floor(ts / 60) * 104729) % DIGEST_MOD
end
local function digestOf(since)
    local fp = {}
    for b = 0, DIGEST_BUCKETS - 1 do fp[b] = 0 end
    local s = { minTs = since + 61, relay = true }
    for id, it in pairs(MR.market.items) do
        local cur = it.cur
        if streamable(cur, s) then
            local b = id % DIGEST_BUCKETS
            fp[b] = (fp[b] + itemPrint(id, cur.ts)) % DIGEST_MOD
        end
    end
    return fp
end
local function encodeDigest(fp)
    local parts = {}
    for b = 0, DIGEST_BUCKETS - 1 do parts[b + 1] = e62(fp[b]) end
    return table.concat(parts, ".")
end
local function decodeDigest(s)
    if type(s) ~= "string" or s == "" then return nil end
    local fp, b = {}, 0
    for part in (s .. "."):gmatch("([^.]*)%.") do
        local v = d62(part)
        if not v or b >= DIGEST_BUCKETS then return nil end
        fp[b] = v
        b = b + 1
    end
    return b == DIGEST_BUCKETS and fp or nil
end

-- Stream prices to everyone, most-traded first. ts: scan time it brings
-- people up to. since: include prices after this. relay: include prices
-- from others. digest/req: the asker's summary and rid. tag: the asker's
-- (2.6.0 tags differently).
function Share:StartStream(ts, since, relay, digest, req, dist, target, tag)
    if mode() == "off" or not MR.market then return end
    local s = { ts = ts, minTs = since and (since + 61) or (ts - 60), relay = relay or nil, dist = dist, target = target, tag = tag }
    local list, ours = {}, nil
    if digest then
        ours = {}
        for b = 0, DIGEST_BUCKETS - 1 do ours[b] = 0 end
    end
    local t = now()
    local streamed = Share.streamedAt
    for id, it in pairs(MR.market.items) do
        local cur = it.cur
        if streamable(cur, s) then
            -- No stats lookups here, so starting a stream doesn't stutter.
            local score = math.min(cur.num or 0, 99999) * 1000 + math.min(cur.qty or 0, 999)
            -- Recently streamed items go last: pick up where that stream stopped.
            local at = streamed[id]
            if not (at and t - at < Share.STREAM_RECENT) then score = score + 1e9 end
            list[#list + 1] = { id, score }
            if ours then
                local b = id % DIGEST_BUCKETS
                ours[b] = (ours[b] + itemPrint(id, cur.ts)) % DIGEST_MOD
            end
        end
    end
    if ours then
        local kept = {}
        for _, e in ipairs(list) do
            local b = e[1] % DIGEST_BUCKETS
            if ours[b] ~= digest[b] then kept[#kept + 1] = e end
        end
        Share.stats.digestSkipped = (Share.stats.digestSkipped or 0) + (#list - #kept)
        list = kept
        s.req = req
    end
    table.sort(list, function(a, b)
        if a[2] ~= b[2] then return a[2] > b[2] end
        return a[1] < b[1]
    end)
    for i = 1, #list do list[i] = list[i][1] end
    if #list == 0 then
        sweep = nil
        -- Asker already has it all: one "U" so nobody else relays.
        if req then
            if not dist then dist, target = pushTarget() end
            if dist then
                enqueue({ text = "U" .. VERSION .. "," .. Share.ReplyTag(tag) .. "," .. newRid() .. "," .. req .. ":" .. b36(ts / 60),
                    dist = dist, target = target, answers = req })
            end
        end
        return
    end
    s.list, s.i, s.skip, s.carry, s.sent, s.seq, s.started = list, 1, {}, {}, 0, 0, now()
    sweep = s
end

function Share:OnUpToDate(sender, body)
    local req, sts = body:match("^(%w+):(%w+)$")
    local tm = n36(sts)
    if not req or not tm then return end
    local t = now()
    syncHeardAt = t
    if relayWait and relayWait.rid == req then relayWait = nil end
    Share.reqAnswered[req] = t
    local ts = tm * 60
    if ts > t + 600 then return end
    local mine = myRequests[req]
    if mine and mine.kind == "sync" then
        local market = MR.market
        if ts > (market.syncedTo or 0) then market.syncedTo = ts end
        if remote and remote.rid == req then remote.upToDate = true end
    end
end

-- Send ticker: queue the next stream message when the line is free.
local function feedStream()
    if not sweep then Share._resumeStream() end
    local s = sweep
    if not s then return end
    if mode() == "off" then sweep = nil return end
    -- Paused time doesn't count toward SWEEP_FOR.
    if pausedReason() then
        s.pausedAt = s.pausedAt or now()
        return
    end
    if s.pausedAt then
        s.started = s.started + (now() - s.pausedAt)
        s.pausedAt = nil
    end
    -- Only with spare tokens, so answers never wait behind the stream.
    if Share.Ready() > 0 or not canSend() or tokens < 1 + math.min(Share.STREAM_RESERVE, burstNow() - 1) then return end
    if MR.Guard and MR.Guard:Cooling() then return end
    if mode() == "off" or now() - s.started > SWEEP_FOR then sweep = nil return end
    local dist, target = s.dist, s.target
    if dist == "CHANNEL" then
        refreshChannelID()
        target = channelID
        if not target then dist = nil end
    end
    if not dist then dist, target = pushTarget() end
    if not dist then return end
    local items = {}
    while #items < SWEEP_ITEMS and (#s.carry > 0 or s.i <= #s.list) do
        local id
        if #s.carry > 0 then
            id = table.remove(s.carry, 1)
        else
            id = s.list[s.i]
            s.i = s.i + 1
        end
        if not s.skip[id] then
            local it = DB:Item(id)
            local cur = it and it.cur
            if streamable(cur, s) then items[#items + 1] = id end
        end
    end
    if #items == 0 then
        if s.i > #s.list and #s.carry == 0 then sweep = nil end
        return
    end
    s.seq = s.seq + 1
    -- "Z" is added at send time.
    local rid = s.req and ("p" .. b36(s.ts / 60) .. "X" .. b36(s.seq) .. "Y" .. s.req)
        or ("s" .. b36(s.ts / 60) .. "X" .. b36(s.seq))
    enqueue({ job = { rid = rid, tag = s.tag or marketTag(), items = items, sweep = s }, dist = dist, target = target })
end

-- Our last full scan, or the newest stream heard start to finish.
local function syncedTo()
    local m = MR.market
    return math.max(m and m.syncedTo or 0, m and m.lastFull or 0)
end

-- R body: sinceMinute,digest (digest dropped if it won't fit).
local function sendSyncRequest(since, dist, target)
    local sinceMin = math.floor(since / 60)
    local rid = newRid()
    local t = now()
    myRequests[rid] = { kind = "sync" }
    seenReq["me" .. rid] = t
    local text = "R" .. VERSION .. "," .. marketTag() .. "," .. rid .. "," .. b36(sinceMin) .. "," .. encodeDigest(digestOf(sinceMin * 60))
    if #text > MAX_LEN then text = "R" .. VERSION .. "," .. marketTag() .. "," .. rid .. "," .. b36(sinceMin) end
    enqueue({ text = text, dist = dist, target = target })
    -- 2.5 gets a plain catch-up, not tied to our rid.
    askOldPeers("R", b36(sinceMin), nil, dist, target)
    Share.stats.asked = Share.stats.asked + 1
    return rid
end

-- After login, or after missing a stream.
function Share:AskSync()
    if mode() == "off" or pausedReason() or not MR.market then return end
    local t = now()
    if sweep or relayWait then return end
    if t - syncAskedAt < SYNC_ASK_GAP then return end
    if t - streamHeardAt < STREAM_QUIET or t - syncHeardAt < STREAM_QUIET then return end
    local have = syncedTo()
    local since = math.max(have, t - MAX_SHARE_AGE)
    if t - since < SYNC_FRESH then return end
    local dist, target = pushTarget()
    if not dist then return end
    syncAskedAt = t
    sendSyncRequest(since, dist, target)
end

-- Remote Full Scan: a digest-based sync request for the last 6h, run until
-- prices stop arriving. Waits out a stream already coming in (nobody answers
-- a sync ask mid-stream) and speeds up stale asks for 15 min.
Share.REMOTE_GAP = 5 * 60
Share.REMOTE_SINCE = 6 * 3600
Share.REMOTE_STREAM_WAIT = 60      -- someone's stream is running: ask once it's been quiet this long
Share.REMOTE_NO_ANSWER = 90        -- asked and nothing arrived this long: nothing newer out there
Share.REMOTE_QUIET = 120           -- prices stopped arriving this long ago: finished
Share.REMOTE_MAX = 60 * 60
Share.REMOTE_REPORT = 3 * 60       -- chat update interval
Share.REMOTE_SHOW = 10 * 60        -- result stays in the footer this long
Share.REMOTE_CATCHUP = 15 * 60     -- faster stale-price asks for this long

Share.RS = {}
function Share.RS.count() return remote and (Share.stats.updated - remote.base) or 0 end

-- Kinds: "button", "login", "followup". Only the button one talks in chat.
function Share.RS.quiet(r) return r.kind ~= "button" end

function Share.RS.finish(reason)
    local r = remote
    if not r or r.done then return end
    r.done, r.doneAt = reason, now()
    local n = Share.RS.count()
    if Share.RS.quiet(r) then
        if r.kind == "login" and n > 0 then
            MR:Notice("Caught up: " .. MR.Commas(n) .. " prices updated from other players.")
        end
    elseif reason == "noone" then
        MR:Print("Remote Full Scan stopped: no one to ask (join a guild or turn on realm sharing in Settings).")
    elseif n > 0 then
        MR:Print("Remote Full Scan finished: " .. MR.Commas(n) .. " prices updated.")
    elseif reason == "uptodate" then
        MR:Print("Remote Full Scan finished: you already have every price the players online have.")
    else
        MR:Print("Remote Full Scan finished: no newer prices available from players online right now.")
    end
    MR:Fire("REMOTE_SCAN")
end

function Share.RS.tick()
    local r = remote
    if not r or r.done then return end
    local t = now()
    local n = Share.RS.count()
    if n ~= r.count then r.count, r.gotAt = n, t; MR:Fire("REMOTE_SCAN") end
    if mode() == "off" then return Share.RS.finish("off") end
    if t - r.started > Share.REMOTE_MAX then return Share.RS.finish("time") end
    if not r.asked then
        if not pausedReason() and t - streamHeardAt >= Share.REMOTE_STREAM_WAIT and not relayWait then
            local dist, target = pushTarget()
            if not dist then return Share.RS.finish("noone") end
            local since = math.max(t - MAX_SHARE_AGE, math.min(syncedTo(), t - Share.REMOTE_SINCE))
            syncAskedAt = t
            r.asked, r.rid = t, sendSyncRequest(since, dist, target)
            MR:Fire("REMOTE_SCAN")
        end
    else
        local heardAt = math.max(streamHeardAt, r.gotAt or 0)
        if r.complete and t - heardAt > 10 then return Share.RS.finish("complete") end
        if r.upToDate and t - heardAt > 30 then return Share.RS.finish("uptodate") end
        if heardAt < r.asked and t - r.asked > Share.REMOTE_NO_ANSWER then return Share.RS.finish("none") end
        if heardAt >= r.asked and t - heardAt > Share.REMOTE_QUIET then return Share.RS.finish("complete") end
    end
    if not Share.RS.quiet(r) and t - r.reportAt >= Share.REMOTE_REPORT then
        r.reportAt = t
        local receiving = t - math.max(streamHeardAt, r.gotAt or 0) < 30
        MR:Print(string.format("Remote Full Scan: %s prices updated so far%s.", MR.Commas(n),
            receiving and " - still receiving" or (r.asked and " - waiting for other players" or " - waiting to ask")))
    end
end

function Share.RS.loop()
    if not remote or remote.done then return end
    pcall(Share.RS.tick)
    C_Timer.After(1, Share.RS.loop)
end

-- base: stats.updated value to count from (login counts from login).
function Share.RS.start(kind, base)
    local t = now()
    local u = Share.stats.updated
    base = (type(base) == "number" and base >= 0 and base <= u) and base or u
    remote = { kind = kind, started = t, base = base, count = 0, reportAt = t }
    if catchUpUntil < t + Share.REMOTE_CATCHUP then
        catchUpUntil = t + Share.REMOTE_CATCHUP
        C_Timer.After(20 + math.random() * 20, function() pcall(Share.Ask, Share) end)
    end
    Share.RS.tick()
    C_Timer.After(1, Share.RS.loop)
    MR:Fire("REMOTE_SCAN")
end

-- Returns ok, message.
function Share:RequestRemoteScan()
    if mode() == "off" then return false, "Turn on price sharing in Settings to use Remote Full Scan." end
    local why = pausedReason()
    if why then return false, "Can't ask other players right now (" .. why .. ")." end
    local t = now()
    if remote and not remote.done then
        if Share.RS.quiet(remote) then
            -- Promote the quiet catch-up to a visible one.
            remote.kind, remote.reportAt = "button", t
            self.buttonAt = t
            MR:Fire("REMOTE_SCAN")
            return true, "Already catching up - " .. MR.Commas(Share.RS.count()) .. " prices updated so far. Progress shows at the bottom of the window."
        end
        return false, "A Remote Full Scan is already running - " .. MR.Commas(Share.RS.count()) .. " prices updated so far."
    end
    local wait = self:RemoteWait()
    if wait > 0 then
        return false, "You can start another Remote Full Scan in " .. MR.Clock(wait) .. "."
    end
    if not pushTarget() then return false, "No one to ask: join a guild or turn on realm sharing in Settings." end
    self.buttonAt = t
    local incoming = t - streamHeardAt < Share.REMOTE_STREAM_WAIT or relayWait
    Share.RS.start("button")
    if incoming then
        return true, "Remote Full Scan started: prices are already coming in from another player. Picking those up, then asking for the rest. Progress shows at the bottom of the window."
    end
    return true, "Remote Full Scan started: asking players online for every price you're missing. Progress shows at the bottom of the window, with an update here every few minutes."
end

-- Quiet version at login. since: stats.updated at login, so the footer
-- matches the network map's "this session".
function Share:CatchUpAtLogin(since)
    if mode() == "off" or not MR.market or (remote and not remote.done) then return end
    Share.RS.start("login", since)
end

-- Heard part of a stream: once it's quiet, ask for the rest.
function Share:FollowUp()
    Share.followUpArmed = nil
    if mode() == "off" or not MR.market then return end
    local t = now()
    local function rearm(wait)
        Share.followUpArmed = true
        C_Timer.After(wait, function() pcall(Share.FollowUp, Share) end)
    end
    if t - streamHeardAt < Share.FOLLOW_UP_WAIT or t - syncHeardAt < 60 or pausedReason() then
        return rearm(30 + math.random() * 30)
    end
    local missed = false
    for _, st in pairs(streamsHeard) do
        if t - st.at < 15 * 60 and not st.complete and not st.handled then missed = true end
    end
    if not missed or (remote and not remote.done) then return end
    local last = math.max(Share.followUpAt or 0, syncAskedAt)
    if t - last < Share.FOLLOW_UP_GAP then
        return rearm(Share.FOLLOW_UP_GAP - (t - last) + math.random() * 30)
    end
    for _, st in pairs(streamsHeard) do st.handled = true end
    Share.followUpAt = t
    Share.RS.start("followup")
end

-- Footer state, or nil. done: "complete", "uptodate", "none", "noone",
-- "time" or "off". waiting: "stream" or a pause reason.
function Share:RemoteProgress()
    local r = remote
    if not r then return nil end
    local t = now()
    if r.done and t - r.doneAt > Share.REMOTE_SHOW then return nil end
    if r.done and Share.RS.quiet(r) and Share.RS.count() == 0 then return nil end
    local waiting
    if not r.asked and not r.done then
        waiting = pausedReason() or ((t - streamHeardAt < Share.REMOTE_STREAM_WAIT or relayWait) and "stream") or nil
    end
    return { updated = Share.RS.count(), age = t - r.started, asked = r.asked ~= nil, done = r.done,
        receiving = not r.done and t - math.max(streamHeardAt, r.gotAt or 0) < 30,
        waiting = waiting, upToDate = r.upToDate or nil, quiet = Share.RS.quiet(r) }
end

-- Seconds until the button works again. Quiet catch-ups don't count.
function Share:RemoteWait()
    if remote and not remote.done and not Share.RS.quiet(remote) then return Share.REMOTE_GAP end
    if not self.buttonAt then return 0 end
    return math.max(0, Share.REMOTE_GAP - (now() - self.buttonAt))
end
function Share:RemoteRunning() return remote ~= nil and not remote.done and not Share.RS.quiet(remote) end

---------------------------------------------------------------------------
-- Versions: "V" at login and hourly, also appended to "F". 2.6.2 ignores both.
---------------------------------------------------------------------------
function Share.MyVersion()
    if Share.myVersion == nil then
        local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
        local ok, v = pcall(get or error, "AdvancedMarketTool", "Version")
        Share.myVersion = (ok and type(v) == "string" and v:match("^%d+%.%d+[%d%.]*$")) or false
    end
    return Share.myVersion or nil
end

-- "2.6.10" > "2.6.9", "2.6.2.5" > "2.6.2"
function Share._verNewer(a, b)
    local pa, pb = {}, {}
    for n in a:gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
    for n in b:gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x > y end
    end
    return false
end

-- Newest version heard is saved (db.newestSeen) for the login reminder.
-- Within two minor versions of ours one player is enough; further off
-- needs two, so one odd message can't nag everyone.
Share.verSenders = {}   -- version -> { sender = true }
function Share._verTrusted(ver, mine)
    local n = 0
    for _ in pairs(Share.verSenders[ver] or {}) do n = n + 1 end
    if n >= 2 then return true end
    local ma, mi = mine:match("^(%d+)%.(%d+)")
    local va, vi = ver:match("^(%d+)%.(%d+)")
    return ma ~= nil and va == ma and tonumber(vi) <= tonumber(mi) + 2
end
Share.NEWEST_KEEP = 21 * 86400 -- forgotten if not heard again
function Share.UpdateAvailable()
    local mine = Share.MyVersion()
    local seen = MR.db and MR.db.newestSeen
    if not (mine and type(seen) == "table" and type(seen.v) == "string") then return nil end
    if time() - (tonumber(seen.at) or 0) > Share.NEWEST_KEEP then return nil end
    if Share._verNewer(seen.v, mine) then return seen.v end
    return nil
end
-- Once per session.
function Share:RemindUpdate(live)
    local v = Share.UpdateAvailable()
    if not v or self.toldNewer then return end
    self.toldNewer = true
    MR:Print(string.format("Advanced Market Tool %s is out (you have %s)%s. Update to get the latest fixes and keep price sharing working with everyone.",
        v, Share.MyVersion(), live and " - players near you use it" or ""))
end

-- An older player just logged in: tell them ours now rather than in an
-- hour, unless someone on our version beats us to it.
Share.VERSION_REPLY_GAP = 10 * 60
function Share:ReplyVersion()
    local t = now()
    if Share.verReplyPending or (Share.verReplyAt and t - Share.verReplyAt < Share.VERSION_REPLY_GAP) then return end
    Share.verReplyPending = true
    C_Timer.After(5 + math.random() * 25, function()
        Share.verReplyPending = nil
        if Share.verHeardSameAt and Share.verHeardSameAt >= t then return end -- someone told them
        Share.verReplyAt = now()
        pcall(Share.SayVersion, Share)
    end)
end

function Share:OnVersion(sender, ver)
    if type(ver) ~= "string" or #ver > 15 or not ver:match("^%d+%.%d+[%d%.]*$") then return end
    self.peerVersions[sender] = ver
    local mine = Share.MyVersion()
    if mine then
        if Share._verNewer(mine, ver) then
            Share:ReplyVersion()
        else
            Share.verHeardSameAt = now()
        end
    end
    if not mine or not Share._verNewer(ver, mine) then return end
    local parts = 0
    for num in ver:gmatch("%d+") do
        parts = parts + 1
        if #num > 3 or parts > 4 then return end
    end
    local set = Share.verSenders[ver] or {}
    Share.verSenders[ver] = set
    set[sender] = true
    if not Share._verTrusted(ver, mine) then return end
    local db = MR.db
    local seen = db and db.newestSeen
    if db and (type(seen) ~= "table" or type(seen.v) ~= "string" or not Share.UpdateAvailable()
        or Share._verNewer(ver, seen.v)) then
        db.newestSeen = { v = ver, at = time() }
        MR:Fire("UPDATE_AVAILABLE", ver)
    elseif seen.v == ver then
        seen.at = time()
    end
    self:RemindUpdate(true)
end

function Share:CheckUpdateAtLogin()
    local db = MR.db
    if not db or type(db.newestSeen) ~= "table" then return end
    if Share.UpdateAvailable() then
        Share:RemindUpdate(false)
        MR:Fire("UPDATE_AVAILABLE", db.newestSeen.v)
    elseif Share.MyVersion() then
        db.newestSeen = nil -- updated, or not heard for 3 weeks
        MR:Fire("UPDATE_AVAILABLE", nil)
    end
end
MR:On("PLAYER_LOGIN", function()
    Share.WatchPasswordBox()
    Share.UnknownAtLogin()
    C_Timer.After(12, function() Share:CheckUpdateAtLogin() end)
end)

function Share:SayVersion()
    local ver = Share.MyVersion()
    if not ver or mode() == "off" or pausedReason() then return end
    local dist, target = pushTarget()
    if not dist then return end
    enqueue({ text = "V" .. VERSION .. "," .. marketTag() .. "," .. newRid() .. "," .. ver, dist = dist, target = target })
    -- Realm/faction in plain text for the monitor. Separate "W" kind: 2.6.3
    -- only reads "V" when it holds just the version.
    local place = Share.PlaceText()
    if place then
        enqueue({ text = "W" .. VERSION .. "," .. marketTag() .. "," .. newRid() .. "," .. place, dist = dist, target = target })
    end
end

---------------------------------------------------------------------------
-- Where: "H,Realm Name" - faction letter (H, A or N) and realm.
---------------------------------------------------------------------------
function Share.PlaceText()
    local realm = MR.RealmName()
    if MR.IsSecret(realm) then realm = nil end
    realm = realm or MR.SavedRealm()
    if type(realm) ~= "string" or realm == "" then return nil end
    realm = realm:gsub("[,|;:]", ""):sub(1, 40)
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    if MR.IsSecret(faction) or type(faction) ~= "string" then faction = "Neutral" end
    local f = (faction == "Horde" and "H") or (faction == "Alliance" and "A") or "N"
    return f .. "," .. realm
end

Share.FACTIONS = { H = "Horde", A = "Alliance", N = "Neutral" }
function Share:OnPlace(sender, body)
    if type(body) ~= "string" then return end
    local f, realm = body:match("^([HAN]),([^,|]+)$")
    if not f or #realm > 40 then return end
    self.peerPlaces[sender] = { realm = realm, faction = Share.FACTIONS[f], at = now() }
end
function Share._resetRemote() remote = nil; Share.buttonAt = nil end
function Share._resetSyncAsk() syncAskedAt = 0; Share.followUpAt = nil end -- for tests

-- Prices we'd relay after skipping matching slices. Lets players with no
-- recent full scan but plenty of fresh prices answer too.
Share.RELAY_MIN_ITEMS = 10
function Share._relayCount(since, digest)
    local s = { minTs = since + 61, relay = true }
    local sums, counts = {}, {}
    for b = 0, DIGEST_BUCKETS - 1 do sums[b], counts[b] = 0, 0 end
    for id, it in pairs(MR.market.items) do
        local cur = it.cur
        if streamable(cur, s) then
            local b = id % DIGEST_BUCKETS
            counts[b] = counts[b] + 1
            sums[b] = (sums[b] + itemPrint(id, cur.ts)) % DIGEST_MOD
        end
    end
    local n = 0
    for b = 0, DIGEST_BUCKETS - 1 do
        if not digest or digest[b] ~= sums[b] then n = n + counts[b] end
    end
    return n
end

-- One player with newer data relays; fresher data answers sooner.
function Share:OnSyncRequest(sender, rid, body, dist, tag)
    local ssince, sdigest = body:match("^(%w+),?([%w%.]*)$")
    local since = n36(ssince)
    if not since then return end
    since = since * 60
    -- No readable digest: send everything.
    local digest = rid:match("^[0-9a-z]+$") and decodeDigest(sdigest) or nil
    local t = now()
    syncHeardAt = t
    -- Answer where they asked: guild-only players can't hear the channel.
    local target
    if dist == "CHANNEL" then
        target = Share._channelTarget()
        if not target then return end
    elseif dist ~= "GUILD" then
        dist = nil
    end
    local have = syncedTo()
    if Share.NewerStreaming(have, dist) then return end
    local byScan = have >= since + SYNC_NEWER and have >= t - MAX_SHARE_AGE
    if not byScan and Share._relayCount(since, digest) < Share.RELAY_MIN_ITEMS then return end
    local args = { since = since, digest = digest, rid = rid, dist = dist, target = target, tag = tag }
    -- Mid-stream: set it aside, answer, then resume.
    if sweep then
        if sweep.answering then
            Share.nextAnswer = args
        elseif not Share.heldSweep then
            C_Timer.After(0.3 + math.random() * 0.7, function() Share._answerNow(args) end)
        end
        return
    end
    if relayWait then return end
    if t - streamHeardAt < 60 then
        -- The streamer answers first (2.6.4+). Older versions just keep
        -- streaming, so fall back to answering ourselves.
        local w = { rid = rid, at = t, fallback = true }
        relayWait = w
        C_Timer.After(Share.ANSWER_FALLBACK + math.random() * 4, function()
            if relayWait ~= w then return end
            relayWait = nil
            if Share.reqAnswered[rid] or sweep or pausedReason() or Share.NewerStreaming(syncedTo(), dist) then return end
            Share:StartStream(syncedTo(), since, true, digest, digest and rid or nil, dist, target, tag)
            if sweep then sweep.answering = true end
        end)
        return
    end
    local wait = byScan and (1 + math.random() * 3 + math.min(3, (t - have) / 3600)) or (6 + math.random() * 3)
    local w = { rid = rid, at = t }
    relayWait = w
    C_Timer.After(wait, function()
        if relayWait ~= w then return end
        relayWait = nil
        if streamHeardAt >= w.at or sweep or pausedReason() or Share.NewerStreaming(syncedTo(), dist) then return end
        Share:StartStream(syncedTo(), since, true, digest, digest and rid or nil, dist, target, tag)
        if sweep then sweep.answering = true end
    end)
end

-- Is a scan newer than ours streaming? dist: the asker's channel, nil = either.
Share.newerStream = {}
function Share.NewerStreaming(have, dist)
    local t = now()
    for key, ns in pairs(Share.newerStream) do
        if (dist == nil or dist == key) and t - ns.at < STREAM_QUIET and ns.ts > (have or 0) + 60 then return true end
    end
    return false
end

function Share._answerNow(a)
    if pausedReason() or mode() == "off" or Share.reqAnswered[a.rid] then return end
    if Share.NewerStreaming(syncedTo(), a.dist) then return end
    if sweep and not sweep.answering and not Share.heldSweep then
        Share.heldSweep = sweep
        sweep = nil
    end
    if sweep then Share.nextAnswer = a return end
    Share:StartStream(syncedTo(), a.since, true, a.digest, a.digest and a.rid or nil, a.dist, a.target, a.tag)
    if sweep then
        sweep.answering = true
    end
    Share.stats.answeredFirst = (Share.stats.answeredFirst or 0) + 1
end

-- Next waiting answer, else the stream we set aside.
function Share._resumeStream()
    if sweep then return end
    local a = Share.nextAnswer
    if a then
        Share.nextAnswer = nil
        if not Share.reqAnswered[a.rid] and not Share.NewerStreaming(syncedTo(), a.dist) then
            Share:StartStream(syncedTo(), a.since, true, a.digest, a.digest and a.rid or nil, a.dist, a.target, a.tag)
            if sweep then sweep.answering = true return end
        end
    end
    local h = Share.heldSweep
    if h and h.yielded and Share.NewerStreaming(h.ts, h.dist) then return end
    if h then
        Share.heldSweep = nil
        h.yielded = nil
        if h.pausedAt then
            h.started = h.started + (now() - h.pausedAt)
            h.pausedAt = nil
        end
        if mode() ~= "off" and now() - h.started <= SWEEP_FOR then
            sweep = h
        end
    end
end

function Share:Streaming()
    if not sweep then return nil end
    return { sent = sweep.sent, total = #sweep.list, left = #sweep.list - sweep.i + 1 + #sweep.carry }
end

---------------------------------------------------------------------------
-- Start / stop / status
---------------------------------------------------------------------------
function Share:CatchingUp() return now() < catchUpUntil end

local function scheduleAsk()
    local wait
    if Share:CatchingUp() then
        wait = CATCHUP_EVERY + math.random() * CATCHUP_JITTER
    elseif busyCount() < Share.QUIET_PER_MIN then
        wait = Share.ASK_QUIET + math.random() * Share.ASK_QUIET_JITTER
    else
        wait = ASK_EVERY + math.random() * ASK_JITTER
    end
    wait = wait * Share.CrowdFactor()
    C_Timer.After(wait, function()
        pcall(Share.Ask, Share)
        scheduleAsk()
    end)
end

function Share:Apply()
    Share.lastMode = mode()
    if mode() == "realm" then
        -- Join after General/Trade so our channel number doesn't shift.
        if MR.Net and not MR.Net:ChannelsSettled() and (Share.applyWaits or 0) < 5 then
            Share.applyWaits = (Share.applyWaits or 0) + 1
            C_Timer.After(3, function() if mode() == "realm" then Share:Apply() end end)
            return
        end
        Share.applyWaits = 0
        channelFailed = nil
        channelIndex = 0
        Share.joinTries = 0
        Share.applied = true
        self:JoinChannel()
    else
        self:LeaveChannel()
        if MR.Net then MR.Net:LeaveBackup() end
    end
end

local function tidy()
    local t = now()
    for k, v in pairs(seenReq) do if t - v > 3600 then seenReq[k] = nil end end
    for k, v in pairs(heardAsk) do if t - v > HEARD_HOLD then heardAsk[k] = nil end end
    for k, v in pairs(heardHistory) do if t - v > HEARD_HOLD then heardHistory[k] = nil end end
    for k, v in pairs(historyAskedAt) do if t - v > HISTORY_RETRY then historyAskedAt[k] = nil end end
    for k, v in pairs(myRequests) do if not seenReq["me" .. k] then myRequests[k] = nil end end
    othersBuckets = {}
    for k, v in pairs(pending) do if t - v.at > 86400 then pending[k] = nil end end
    for k, v in pairs(Share.peers) do if t - v > 3600 then Share.peers[k] = nil end end
    for k, v in pairs(streamsHeard) do if t - v.at > 3600 then streamsHeard[k] = nil end end
    for k, v in pairs(Share.reqAnswered) do if t - v > 3600 then Share.reqAnswered[k] = nil end end
    Share.Crowd(true)
end

MR:RegisterCallback("MARKET_READY", function()
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
        pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX)
    end
    readyAt = now() + 20
    -- Trial/Veteran accounts can't send addon messages (Forever 1.60.1+,
    -- Retail 12.1.7+).
    local function yes(f) if not f then return false end local ok, v = pcall(f) return ok and v == true end
    if yes(IsTrialAccount) or yes(IsVeteranTrialAccount) then
        Share.receiveOnly = "trial or veteran account: the game doesn't let these send addon messages, so you receive prices only"
    end
    C_Timer.After(25, function() Share:Apply() end)
    C_Timer.NewTicker(0.25, function()
        for _ = 1, BURST * 2 do
            pcall(feedStream)
            local ok, moved = pcall(sendNext)
            if not (ok and moved) then break end
        end
    end)
    C_Timer.NewTicker(300, tidy)
    -- Catch up on what we missed while offline.
    C_Timer.After(40 + math.random() * 40, function() pcall(Share.CatchUpAtLogin, Share, 0) end)
    C_Timer.After(90 + math.random() * 60 + Share.LoginSpread(), function() pcall(Share.SayVersion, Share) end)
    C_Timer.NewTicker(Share.VERSION_EVERY, function()
        local f = Share.CrowdFactor()
        if f <= 1 or math.random() * f <= 1 then pcall(Share.SayVersion, Share) end
    end)
    C_Timer.NewTicker(240, function()
        -- Big crowd: only 1 in CrowdFactor() runs.
        local f = Share.CrowdFactor()
        if f <= 1 or math.random() * f <= 1 then pcall(Share.AskSync, Share) end
    end)
    C_Timer.After(60 + math.random() * 60, function()
        pcall(Share.Ask, Share)
        scheduleAsk()
    end)
end)

MR:RegisterCallback("FULL_SCAN_DONE", function(ts, items)
    catchUpUntil = 0
    relayWait = nil
    pcall(Share.AnnounceScan, Share, ts, items)
    pcall(Share.StartStream, Share, ts)
end)
MR:RegisterCallback("DATA_UPDATED", function() coverageCache = nil end)

MR:RegisterCallback("SETTINGS_CHANGED", function()
    if not MR.market then return end
    local m = mode()
    if m ~= Share.lastMode then
        Share.lastMode = m
        if readyAt and now() >= readyAt then Share:Apply() end
    end
end)

function Share:Status()
    local m = mode()
    local label = m == "off" and "Off" or (m == "guild" and "Guild only" or "Guild and realm")
    local peers = 0
    for _ in pairs(self.peers) do peers = peers + 1 end
    refreshChannelID()
    local s = self.stats
    return {
        mode = label,
        paused = pausedReason(),
        channel = m == "realm" and (channelBlocked and "not allowed on this game version - sharing with your guild instead"
            or (channelID and "joined (hidden)" or (channelFailed or "joining..."))) or "not used",
        peers = peers,
        sent = s.sent, received = s.received, updated = s.updated, asked = s.asked, pushed = s.pushed or 0,
        streamed = s.streamed or 0, stream = self:Streaming(),
        answered = s.answered, throttled = s.throttled, ignored = s.ignored,
        historyDays = s.historyDays or 0,
        digestSkipped = s.digestSkipped or 0,
        backoff = backoff, held = math.max(0, holdUntil - clock()), queued = #queue,
        coverage = self:Coverage(), catchingUp = self:CatchingUp(),
        netFull = MR.market and MR.market.netFull,
        receiveOnly = Share.receiveOnly,
        net = MR.Net and MR.Net:Summary(),
    }
end

function Share:Report()
    local st = self:Status()
    MR:Print("Advanced Market Tool " .. tostring(MR.version))
    MR:Print("Price sharing: " .. st.mode .. (st.paused and ("  (paused: " .. st.paused .. ")") or ""))
    MR:Print("Realm channel: " .. st.channel)
    if st.receiveOnly then MR:Print("Receiving only: " .. st.receiveOnly) end
    if MR.Net and mode() == "realm" and not channelBlocked then
        for _, line in ipairs(MR.Net:ReportLines()) do MR:Print(line) end
    end
    MR:Print(string.format("Players seen in the last hour: %d", st.peers))
    MR:Print(string.format("Messages sent %d, received %d  -  requests %d, answers %d", st.sent, st.received, st.asked, st.answered))
    MR:Print(string.format("Prices updated from other players: %d  -  held back as unusual: %d", st.updated, st.ignored))
    MR:Print(string.format("Fresh prices you passed on: %d  -  from your full scans: %d", st.pushed, st.streamed))
    MR:Print("Up to date with scans from: " .. (syncedTo() > 0 and MR.Ago(syncedTo()) or "none yet"))
    if st.stream then
        MR:Print(string.format("Sharing your latest full scan: %d of %d items to go", st.stream.left, st.stream.total))
    end
    MR:Print(string.format("Graph days filled in by other players: %d", st.historyDays))
    MR:Print(string.format("Relayed prices skipped because you already had them: %d", st.digestSkipped))
    MR:Print(string.format("Throttled by the game: %d  -  pace: up to %d messages at once, then 1 every %.1fs%s",
        st.throttled, burstNow(), 1 / (RATE * paceScale), st.held > 0 and string.format("  (waiting %ds)", math.ceil(st.held)) or ""))
    local c = st.coverage
    MR:Print(string.format("Fresh prices (last hour): %d of %d items (%d%%), %d from other players",
        c.fresh, c.total, math.floor(c.share * 100 + 0.5), c.shared))
    MR:Print("Newest full scan by another player: " .. (st.netFull and MR.Ago(st.netFull) or "none heard yet")
        .. (st.catchingUp and "  -  catching up on its prices" or ""))
end

-- Exposed for tests.
Share._b36, Share._n36, Share._tag, Share.PREFIX, Share.VERSION = b36, n36, marketTag, PREFIX, VERSION
Share._historyMask = historyMask
Share._priceRecord, Share._encodeRecords, Share._decodeRecords = priceRecord, encodeRecords, decodeRecords
Share._buildAnswer = buildAnswer
Share._e62, Share._d62, Share._legacyTag = e62, d62, legacyTag
function Share._oldPeersAround() return oldPeersAround() end
Share._digestOf, Share._encodeDigest, Share._decodeDigest = digestOf, encodeDigest, decodeDigest
Share.BURST, Share.RATE, Share.DIGEST_BUCKETS = BURST, RATE, DIGEST_BUCKETS
function Share._pace() return paceScale end
-- Records in an "A" message, for tests and /amt.
function Share._answerRecords(text)
    local ver, body = text:match("^A(%w),%w+,%w+,(.*)$")
    if not ver then return {} end
    return decodeRecords(body, ver)
end
Share._queue = queue
Share._staleList = staleList
function Share._outbox() return outbox, outboxN end
Share.FRESH_SHARE, Share.FRESH_WINDOW, Share.FRESH_MIN_ITEMS = FRESH_SHARE, FRESH_WINDOW, FRESH_MIN_ITEMS
function Share._channel() return channelName, channelID end
-- For the network (Network.lua).
function Share._refreshMain() refreshChannelID() return channelID end
function Share._mainIndex() return channelName and channelIndex or nil end
function Share._paused() return pausedReason() end
Share._isMe, Share._isOurChannel = isMe, isOurChannel
Share._enqueue, Share._newRid, Share._hideChannel = enqueue, newRid, hideChannel

---------------------------------------------------------------------------
-- Other message kinds (Buys.lua). how: "push", "ask", or nil to use the
-- given dist/target. Returns the rid, or nil if it can't go out.
---------------------------------------------------------------------------
Share.MAX_LEN = MAX_LEN
function Share:SendKind(kind, body, how, dist, target, opts)
    if mode() == "off" or pausedReason() or not MR.market then return nil end
    if how == "push" then
        dist, target = pushTarget()
    elseif how == "ask" then
        dist, target = requestTarget()
    end
    if not dist or (dist == "CHANNEL" and not target) then return nil end
    local rid = newRid()
    local text = kind .. VERSION .. "," .. marketTag() .. "," .. rid .. "," .. body
    if #text > 255 then return nil end
    local item = { text = text, dist = dist, target = target, answers = opts and opts.answers }
    local add = (opts and opts.first) and Share._enqueuePriority or enqueue
    if not add(item) then return nil end
    if opts and opts.answers then Share._sendNow() end
    return rid
end

-- Don't wait for the next tick: others should hear our answer before their turn.
function Share._sendNow()
    pcall(sendNext)
end

Share.STREAM_RESERVE = 2 -- tokens a stream always leaves for answers
-- Answer wait: random, wider with more players. First timer wins, the rest
-- hear it and drop theirs.
Share.ANSWER_WAIT_MIN, Share.ANSWER_WAIT_MAX = 3.5, 15
Share.ANSWER_WAIT_PER_PEER = 1.0
-- Our own price from the last 15 min answers within ~1s. Relayed prices
-- don't count, or everyone who heard a stream would rush at once.
Share.ANSWER_FAST_FRESH, Share.ANSWER_FAST_MAX = 15 * 60, 1.0
-- Crowd = players heard in the last hour, with on/off hysteresis.
-- 100+: answer waits skew late, so 1-2 answer instead of ~9 at 300 players.
-- 200+: our asks and pushes are spaced by crowd/200; answers and streams
-- aren't. Login messages after a 200+ session are spread out too.
Share.CROWD_ANSWER_ON, Share.CROWD_ANSWER_OFF = 100, 75
Share.CROWD_CAP_ON, Share.CROWD_CAP_OFF = 200, 150
Share.ANSWER_FAST_CROWD_MAX = 5
Share.ANSWER_WAIT_CROWD_MAX, Share.ANSWER_WAIT_URGENT_MAX = 30, 11 -- urgent: inside the 12s "asking..."
Share.LOGIN_SPREAD_MAX = 1800
Share.crowdState = { answer = false, cap = false, n = 0, at = nil }
function Share.Crowd(force)
    local st, t = Share.crowdState, now()
    if not force and st.at and t - st.at < 10 then return st.n end
    local n = 0
    for _, seenAt in pairs(Share.peers) do if t - seenAt < 3600 then n = n + 1 end end
    st.n, st.at = n, t
    if n >= Share.CROWD_ANSWER_ON then st.answer = true elseif n < Share.CROWD_ANSWER_OFF then st.answer = false end
    if n >= Share.CROWD_CAP_ON then st.cap = true elseif n < Share.CROWD_CAP_OFF then st.cap = false end
    -- Saved for next login's spread, once we've run 15 min. An empty hour
    -- saves 0.
    st.since = st.since or t
    if MR.market and t - st.since >= 900 and (n > 0 or t - st.since >= 3600) then MR.market.crowd = n end
    return n
end
function Share.CrowdFactor()
    local n = Share.Crowd()
    if not Share.crowdState.cap then return 1 end
    return math.max(1, n / Share.CROWD_CAP_ON)
end
function Share.LoginSpread()
    local last = MR.market and tonumber(MR.market.crowd) or 0
    if last < Share.CROWD_CAP_ON then return 0 end
    return math.random() * math.min(Share.LOGIN_SPREAD_MAX, last * 1.5)
end
function Share.AnswerWait(freshTs, urgent)
    local t, n = now(), 0
    local crowd = Share.Crowd()
    local wide = Share.crowdState.answer
    -- Skew late; lam grows with the crowd.
    local function late(window)
        local lam = math.max(1, math.log(math.max(2, crowd)))
        return (window / lam) * math.log((math.exp(lam) - 1) * math.random() + 1)
    end
    if freshTs and freshTs > 0 and t - freshTs <= Share.ANSWER_FAST_FRESH then
        if wide then return 0.2 + late(Share.ANSWER_FAST_CROWD_MAX) end
        return 0.2 + math.random() * Share.ANSWER_FAST_MAX
    end
    if wide then
        return 0.5 + late(urgent and Share.ANSWER_WAIT_URGENT_MAX or Share.ANSWER_WAIT_CROWD_MAX)
    end
    for _, seenAt in pairs(Share.peers) do if t - seenAt < 900 then n = n + 1 end end
    local window = math.max(Share.ANSWER_WAIT_MIN, math.min(Share.ANSWER_WAIT_MAX, n * Share.ANSWER_WAIT_PER_PEER))
    return 0.5 + math.random() * window
end

-- Someone else answered rid: drop ours from the queue.
function Share:DropAnswers(rid)
    if not rid then return 0 end
    local n = 0
    for i = #queue, 1, -1 do
        if queue[i].answers == rid then table.remove(queue, i); n = n + 1 end
    end
    return n
end
function Share:ChannelID() return channelID end
Share._hashTag = hashTag
