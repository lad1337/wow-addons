-- Groups: a name, a parent, items put in by hand, an optional filter that adds
-- items by itself, and up to three rules (post, cancel, buy).
--
-- A rule a group doesn't have comes from its parent. An item is in one group:
-- the one it was put in by hand, else the first group whose filter takes it
-- (subgroups are asked before their parent).
local _, ns = ...
local MR = ns.MR
local DB = MR.Database

local Groups = {}
ns.Groups = Groups

Groups.KINDS = { "post", "cancel", "buy" }

-- What a new rule starts with. Text fields are price expressions.
Groups.RULE = {
    post = {
        on = true,
        min = "max(70% first(avg7, dbmarket), 120% vendorsell)",
        normal = "first(avg7, dbmarket)",
        max = "200% first(avg7, dbmarket)",
        undercut = "1c",
        below = "skip",   -- cheapest under min: skip, min (post at min), normal
        own = "same",     -- we are the cheapest already: same (price), undercut (the others), skip
        duration = 2,     -- 1-3, as AMT: short, middle, long
        per = 0,          -- items per auction, 0 = all in one
        cap = 0,          -- most items listed at once, 0 = no limit
        keep = 0,         -- stay in the bags
    },
    cancel = {
        on = true,
        undercut = true,  -- someone is cheaper, and the post rule would go under them
        by = "",          -- only when undercut by at least this much ("" = any)
        tied = false,     -- also when someone asks the same (newer auctions sell first)
        size = "",        -- only when at least this many are ahead of ours: "5", or "50%" of what we list ("" = any)
        fee = "",         -- only when the deposit lost is at most this: "5%" of what the auction asks ("" = any)
        higher = false,   -- the post rule would now ask at least this much more
        higherBy = "20%",
        minLeft = 30,     -- minutes: auctions about to end are left alone
    },
    buy = {
        on = true,
        max = "70% avg7", -- most to pay for one
        stock = 20,       -- have this many (bags, bank, mail), 0 = everything under max
    },
}

local function groups() return ns.db and ns.db.groups or {} end

-- Items and tree order are worked out once per change.
local index
function Groups:Changed()
    index = nil
    ns.Fire("GROUPS")
end

local function build()
    if index then return index end
    index = { items = {}, children = {}, order = {}, rank = {}, filtered = {} }
    local all = groups()
    for id, g in pairs(all) do
        local parent = g.parent and all[g.parent] and g.parent or 0
        index.children[parent] = index.children[parent] or {}
        table.insert(index.children[parent], id)
        for item in pairs(g.items) do index.items[item] = id end
    end
    local function walk(parent, depth)
        local list = index.children[parent]
        if not list then return end
        -- Put in order by hand first; those that never were come after, A-Z.
        table.sort(list, function(a, b)
            local x, y = all[a].pos or math.huge, all[b].pos or math.huge
            if x ~= y then return x < y end
            x, y = all[a].name:lower(), all[b].name:lower()
            if x ~= y then return x < y end
            return a < b
        end)
        for _, id in ipairs(list) do
            index.order[#index.order + 1] = { id = id, depth = depth }
            index.rank[id] = #index.order
            walk(id, depth + 1)
            if ns.Trim(all[id].filter) ~= "" then table.insert(index.filtered, id) end
        end
    end
    walk(0, 0)
    return index
end

function Groups:Get(id) return id and groups()[id] end
-- { { id, depth }, ... } as a tree, in the order you gave it.
function Groups:Tree() return build().order end
-- Its place in that list; groups that are gone come last.
function Groups:Rank(id) return id and build().rank[id] or math.huge end
function Groups:Count() return #build().order end

function Groups:New(name, parent)
    local db = ns.db
    local id = db.nextID
    db.nextID = id + 1
    local g = { name = name or ("Group " .. id), parent = parent, items = {}, filter = "", rules = {} }
    db.groups[id] = g
    -- A group on its own starts with rules to edit; a subgroup takes its parent's.
    if not parent then
        g.rules.post = self:Fresh("post")
        g.rules.cancel = self:Fresh("cancel")
    end
    self:Changed()
    return id
end

function Groups:Rename(id, name)
    local g = self:Get(id)
    name = ns.Trim(name)
    if not g or name == "" then return false end
    g.name = name
    self:Changed()
    return true
end

-- Subgroups go with it. Items are only taken out of the groups.
function Groups:Delete(id)
    if not self:Get(id) then return end
    for _, child in ipairs(CopyTable(build().children[id] or {})) do self:Delete(child) end
    groups()[id] = nil
    self:Changed()
end

function Groups:IsInside(id, other)
    while id do
        if id == other then return true end
        local g = self:Get(id)
        id = g and g.parent
    end
    return false
end

-- parent nil: to the top. False when that would put a group inside itself.
function Groups:Move(id, parent)
    local g = self:Get(id)
    if not g or (parent and (not self:Get(parent) or self:IsInside(parent, id))) then return false end
    g.parent, g.pos = parent, nil
    self:Changed()
    return true
end

-- Next to another group ("before", "after") or "into" it. False when that would
-- put a group inside itself.
function Groups:Place(id, target, where)
    if where == "into" then return target ~= nil and self:Move(id, target) end
    local g, t = self:Get(id), self:Get(target)
    if not g or not t or self:IsInside(target, id) then return false end
    local list = {}
    for _, other in ipairs(build().children[t.parent and self:Get(t.parent) and t.parent or 0]) do
        if other == target and where == "before" then list[#list + 1] = id end
        if other ~= id then list[#list + 1] = other end
        if other == target and where == "after" then list[#list + 1] = id end
    end
    g.parent = t.parent
    for n, other in ipairs(list) do self:Get(other).pos = n end
    self:Changed()
    return true
end

-- "Cloth > Bolts"
function Groups:Path(id)
    local parts = {}
    while id do
        local g = self:Get(id)
        if not g then break end
        table.insert(parts, 1, g.name)
        id = g.parent
    end
    return table.concat(parts, " > ")
end

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------
-- group nil takes the item out.
function Groups:Assign(item, group, quiet)
    local was = build().items[item]
    if was and groups()[was] then groups()[was].items[item] = nil end
    if group and self:Get(group) then self:Get(group).items[item] = true end
    index.items[item] = group
    if not quiet then self:Changed() end
    return was
end

function Groups:Items(id)
    local g, out = self:Get(id), {}
    if not g then return out end
    for item in pairs(g.items) do out[#out + 1] = item end
    local names = {}
    for _, item in ipairs(out) do names[item] = DB:Name(item) or "~" end
    table.sort(out, function(a, b)
        if names[a] ~= names[b] then return names[a] < names[b] end
        return a < b
    end)
    return out
end

function Groups:SetFilter(id, text)
    local g = self:Get(id)
    if not g then return end
    g.filter = ns.Trim(text)
    self:Changed()
end

-- The item's group and "hand" or "filter".
function Groups:Of(item)
    local idx = build()
    local id = idx.items[item]
    if id then return id, "hand" end
    for _, gid in ipairs(idx.filtered) do
        if ns.Price.Matches(groups()[gid].filter, item) then return gid, "filter" end
    end
end

-- Text with item links, IDs, TSM's "i:2589,i:2592", or one item's name.
-- Returns a list of item IDs, or nil and what's wrong.
function Groups:ReadItems(text)
    text = ns.Trim(text)
    local out, seen = {}, {}
    local function add(id)
        id = tonumber(id)
        if id and not seen[id] then seen[id] = true out[#out + 1] = id end
    end
    for id in text:gmatch("item:(%d+)") do add(id) end
    if #out == 0 then for id in text:gmatch("%f[%w]i:(%d+)") do add(id) end end
    if #out == 0 and text:match("^[%d%s,;]+$") then for id in text:gmatch("%d+") do add(id) end end
    if #out > 0 then return out end
    local id, why = MR.Watch:Resolve(text)
    if id then return { id } end
    return nil, why
end

---------------------------------------------------------------------------
-- Rules
---------------------------------------------------------------------------
function Groups:Fresh(kind) return CopyTable(Groups.RULE[kind]) end

-- The rule that counts for a group and the group it comes from; nil when
-- there is none, or it is turned off.
function Groups:Rule(id, kind)
    while id do
        local g = self:Get(id)
        if not g then return nil end
        local r = g.rules[kind]
        if r then
            if r.on == false then return nil, id end
            return r, id
        end
        id = g.parent
    end
end

-- "inherit" (or "none" at the top), "own", "off"
function Groups:Mode(id, kind)
    local g = self:Get(id)
    local r = g and g.rules[kind]
    if not r then return "inherit" end
    return r.on == false and "off" or "own"
end

function Groups:SetMode(id, kind, mode)
    local g = self:Get(id)
    if not g then return end
    if mode == "inherit" then
        g.rules[kind] = nil
    else
        -- Its own copy starts as what counted so far.
        local r = g.rules[kind]
        if not r then
            local from = self:Rule(g.parent, kind)
            r = from and CopyTable(from) or self:Fresh(kind)
            g.rules[kind] = r
        end
        r.on = mode == "own"
    end
    self:Changed()
end

function Groups:SetField(id, kind, field, value)
    local g = self:Get(id)
    local r = g and g.rules[kind]
    if not r then return end
    r[field] = value
    self:Changed()
end

---------------------------------------------------------------------------
-- AMT's posting rules as groups. Items already in a group stay where they are.
-- Returns groups made, items added.
---------------------------------------------------------------------------
local function specText(spec)
    if not spec then return "" end
    if spec.k == "pct" then return MR.Rules.SpecText(spec) .. " dbmarket" end
    return MR.Rules.SpecText(spec)
end

function Groups:ImportAMT()
    local made, added = 0, 0
    for _, rid in ipairs(MR.Rules and MR.Rules:IDs() or {}) do
        local r = MR.Rules:Get(rid)
        local id = self:New(r.name)
        local p = self:Get(id).rules.post
        p.min, p.normal, p.max = specText(r.low), specText(r.normal), specText(r.high)
        if p.normal == "" then p.normal = "dbmarket" end
        p.undercut = MR.Rules.SpecText(r.undercut)
        p.below = r.below == "lowest" and "min" or r.below or "normal"
        p.duration, p.keep = r.duration or 2, r.keep or 0
        for _, item in ipairs(MR.Rules:Items(rid)) do
            if not build().items[item] then
                self:Assign(item, id, true)
                added = added + 1
            end
        end
        made = made + 1
    end
    self:Changed()
    return made, added
end
