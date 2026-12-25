-- Hitchhiker/Services.lua
-- What players do for each other, and what your character can do of it: three ways to get someone somewhere, and lunch.
--
--   ride     anyone: go to the rider and carry them.
--   portal   a Mage who knows a portal spell, at the cost of a Rune of Portals. Everyone in the Mage's group can step
--            through, but only from where the Mage stands, so the Mage comes to the rider like a driver would.
--   summon   a Warlock who knows Ritual of Summoning, at the cost of a Soul Shard. The Warlock has to be at the
--            destination already, with two helpers in the group to click the ritual; the rider doesn't move.
--   food     a Mage who can conjure food or water good enough for the rider's level brings up to six stacks (a trade
--            has six slots) and trades them for the fare.
--
-- Spell and item numbers checked against the Forever client's data (build 1.60.1.71619): each portal takes 10 seconds
-- to cast, has a one-minute cooldown and stays open a minute; the ritual takes 5 seconds. Dalaran has a teleport but
-- no portal. Spell names and icons come from the game, so they're right in every language.

local _, ns = ...
local HH = ns.HH
local readable = HH.Readable

local S = {}
ns.Services = S

S.ORDER = { "ride", "portal", "summon" } -- the ways to travel
S.ALL = { "ride", "portal", "summon", "food" }
S.WHO = { ride = "driver", portal = "Mage", summon = "Warlock", food = "Mage" }
S.RITUAL = 698 -- Ritual of Summoning
S.ITEM = { portal = 17032, summon = 6265 } -- Rune of Portals, Soul Shard
S.CAST = { portal = 10, summon = 5 } -- seconds
S.OPEN = 60 -- seconds a portal stays open
S.HELPERS = 2 -- people besides the Warlock and the rider who have to click the ritual
S.SUMMON_NEAR = 500 -- yards: a Warlock this close to a destination can take someone there
S.LANDED = 600 -- yards from the destination that count as there (more than S.SUMMON_NEAR: you land at the Warlock)
S.HELPER_NEAR = 60 -- yards: this close to the Warlock counts as ready to click
S.CITY_NEAR = 5000 -- yards: a portal's city can be this far from where you're going...
S.CITY_SHARE = 0.5 -- ...but no more than this part of the whole trip
S.USUAL = 5000 -- copper: what a portal or summon goes for when nobody on duty has named a price...
S.USUAL_STACK = 1000 -- ...and a stack of conjured food or water
S.STACK = 20 -- in a stack
S.STACKS_MAX = 6 -- a trade has six slots

-- What a Mage conjures, worst first: the spell, what it makes and the level that may eat or drink it.
S.CONJURE = {
    water = {
        { spell = 5504, item = 5350, level = 1 }, { spell = 5505, item = 2288, level = 5 },
        { spell = 5506, item = 2136, level = 15 }, { spell = 6127, item = 3772, level = 25 },
        { spell = 10138, item = 8077, level = 35 }, { spell = 10139, item = 8078, level = 45 },
        { spell = 10140, item = 8079, level = 55 },
    },
    bread = {
        { spell = 587, item = 5349, level = 1 }, { spell = 597, item = 1113, level = 5 },
        { spell = 990, item = 1114, level = 15 }, { spell = 6129, item = 1487, level = 25 },
        { spell = 10144, item = 8075, level = 35 }, { spell = 10145, item = 8076, level = 45 },
        { spell = 28612, item = 22895, level = 55 },
    },
}
S.KINDS = { "water", "bread" }

-- `key` is the letter a duty message carries (Protocol.lua's H): never reuse one for another city.
S.PORTALS = {
    { key = "a", spell = 10059, map = 1453, faction = "A" }, -- Stormwind
    { key = "b", spell = 11416, map = 1455, faction = "A" }, -- Ironforge
    { key = "c", spell = 11419, map = 1457, faction = "A" }, -- Darnassus
    { key = "d", spell = 11417, map = 1454, faction = "H" }, -- Orgrimmar
    { key = "e", spell = 11418, map = 1458, faction = "H" }, -- Undercity
    { key = "f", spell = 11420, map = 1456, faction = "H" }, -- Thunder Bluff
}
local byMap = {}
for _, portal in ipairs(S.PORTALS) do
    byMap[portal.map] = portal
end

---------------------------------------------------------------------------
-- What your character can do
---------------------------------------------------------------------------

function S.Knows(spell)
    local fn = C_SpellBook and C_SpellBook.IsSpellKnown
    local ok, yes = pcall(fn or error, spell)
    return ok and readable(yes) == true
end

--- The letters of the portals you know.
function S.MyCities()
    local letters = ""
    for _, portal in ipairs(S.PORTALS) do
        if S.Knows(portal.spell) then
            letters = letters .. portal.key
        end
    end
    return letters
end

--- The best rank of `kind` ("water" or "bread") a player of `level` can use.
function S.Rank(kind, level)
    local best = 1
    for rank, r in ipairs(S.CONJURE[kind]) do
        if (level or 1) >= r.level then
            best = rank
        end
    end
    return best
end

--- The best rank of `kind` you can conjure, 0 for none.
function S.MyRank(kind)
    local ranks = S.CONJURE[kind]
    for rank = #ranks, 1, -1 do
        if S.Knows(ranks[rank].spell) then
            return rank
        end
    end
    return 0
end

--- Your best ranks of water and bread, as a duty message carries them: "54".
function S.MyConjures()
    return S.MyRank("water") .. "" .. S.MyRank("bread")
end

--- Whether ranks `conjures` ("54") are good enough for `order` at `level`: the best that level can use, or one under.
function S.Feeds(conjures, order, level)
    for i, kind in ipairs(S.KINDS) do
        if order[kind] > 0 and (tonumber(conjures:sub(i, i)) or 0) < math.max(1, S.Rank(kind, level) - 1) then
            return false
        end
    end
    return true
end

--- What you'd bring someone of `level`: the best `kind` you can make that they can use. { spell, item, level }, and how
-- many you carry. Nil when you can't make any.
function S.Bring(kind, level)
    local rank = math.min(S.MyRank(kind), S.Rank(kind, level))
    local r = S.CONJURE[kind][rank]
    if not r then
        return nil
    end
    return r, tonumber(readable(C_Item.GetItemCount(r.item))) or 0
end

--- "water" or "bread" for a conjured item's number, else nil.
function S.KindOf(item)
    for kind, ranks in pairs(S.CONJURE) do
        for _, r in ipairs(ranks) do
            if r.item == item then
                return kind
            end
        end
    end
    return nil
end

--- "40 water and 20 bread".
function S.OrderText(order)
    local parts = {}
    for _, kind in ipairs(S.KINDS) do
        if order[kind] > 0 then
            parts[#parts + 1] = order[kind] * S.STACK .. " " .. kind
        end
    end
    return table.concat(parts, " and ")
end

--- What `trip` (a ride or a request) is for, in a few words: where it goes, or what's brought.
function S.For(trip)
    return trip.order and S.OrderText(trip.order) or "to " .. HH.ShortName(trip.to)
end

--- Whether your character could do `service` at all.
function S.Can(service)
    if service == "portal" then
        return S.MyCities() ~= ""
    elseif service == "summon" then
        return S.Knows(S.RITUAL)
    elseif service == "food" then
        return S.MyConjures() ~= "00"
    end
    return true
end

local SETTING = { ride = "offerRide", portal = "offerPortal", summon = "offerSummon", food = "offerFood" }
S.SETTING = SETTING

--- Whether you take requests for `service` while on duty.
function S.Offers(service)
    return HH.db.settings[SETTING[service]] == true and S.Can(service)
end

--- How many Runes of Portals or Soul Shards you carry. Nil for a ride, which needs nothing.
function S.Supplies(service)
    local item = S.ITEM[service]
    if not item then
        return nil
    end
    return tonumber(readable(C_Item.GetItemCount(item))) or 0
end

--- "Rune of Portals" or "Soul Shard" for `n` of them.
function S.SupplyName(service, n)
    if service == "portal" then
        return n == 1 and "Rune of Portals" or "Runes of Portals"
    end
    return n == 1 and "Soul Shard" or "Soul Shards"
end

--- Seconds until `spell` can be cast again (0: now, or the client won't say).
function S.Cooldown(spell)
    local info = C_Spell.GetSpellCooldown(spell)
    local start = info and readable(info.startTime)
    local duration = info and readable(info.duration)
    if type(start) ~= "number" or type(duration) ~= "number" or duration <= 1.5 then
        return 0 -- the global cooldown isn't worth saying
    end
    return math.max(0, start + duration - GetTime())
end

--- How many people in your group are here to click a summon, not counting `except` (the rider's key).
function S.Helpers(except)
    local n, here = 0, HH.Here()
    for _, unit in ipairs(HH.GroupUnits()) do
        if HH.UnitKey(unit) ~= except and readable(UnitIsConnected(unit)) == true then
            local yards = HH.Yards(here, HH.UnitPlace(unit))
            if yards and yards <= S.HELPER_NEAR or not yards and readable(UnitIsVisible(unit)) == true then
                n = n + 1
            end
        end
    end
    return n
end

---------------------------------------------------------------------------
-- Which portal or Warlock gets you there
---------------------------------------------------------------------------

function S.City(portal)
    return { map = portal.map, x = 0.5, y = 0.5, text = HH.Clean(HH.MapName(portal.map) or "?") }
end

--- The portal to the city `place` is in, or nil.
function S.PortalTo(place)
    return place and place.map and byMap[place.map] or nil
end

--- The portal that helps most on the way from `from` to `to`, and the yards left from its city (0: it goes right
-- there). Nil, and why, when none does.
function S.PortalFor(from, to, faction)
    local direct = S.PortalTo(to)
    if direct and from.map == direct.map then
        return nil, "You're already in " .. HH.ShortName(S.City(direct))
    elseif direct then
        if direct.faction ~= faction then
            return nil, "No portal there for your faction"
        end
        return direct, 0
    end
    local best, left
    for _, portal in ipairs(S.PORTALS) do
        if portal.faction == faction and portal.map ~= from.map then
            local yards = HH.Yards(S.City(portal), to)
            if yards and yards <= S.CITY_NEAR and (not left or yards < left) then
                best, left = portal, yards
            end
        end
    end
    local trip = HH.Yards(from, to) -- nil across continents, where any portal on the right one helps
    if best and trip and left > trip * S.CITY_SHARE then
        best = nil
    end
    if not best then
        return nil, "No portal lands near there"
    end
    return best, left
end

--- Whether you can take open request `req` now; when you can't, why.
function S.CanTake(req)
    local service = req.service or "ride"
    if not S.Can(service) then
        return false, ({ portal = "you don't know any portals", summon = "you can't summon",
            food = "you can't conjure" })[service]
    elseif HH.db.settings[SETTING[service]] ~= true then
        return false, "you don't offer " .. (service == "food" and service or service .. "s")
    end
    if service == "food" and not S.Feeds(S.MyConjures(), req.order, req.level) then
        return false, "what you conjure is too weak for their level"
    end
    if service == "portal" then
        local portal = S.PortalTo(req.to)
        if not portal or not S.Knows(portal.spell) then
            return false, "you don't know a portal to " .. HH.ShortName(req.to)
        end
    elseif service == "summon" then
        local yards = HH.Yards(nil, req.to)
        if not yards or yards > S.SUMMON_NEAR then
            return false, yards and ("you're %d yd from their stop"):format(yards) or "you're nowhere near their stop"
        end
    end
    return true
end

--- What's still to conjure for `ride`: { kind, spell, item, have, need }, or nil when you carry all of it.
function S.ToConjure(ride)
    for _, kind in ipairs(S.KINDS) do
        local need = ride.order and ride.order[kind] * S.STACK or 0
        if need > 0 then
            local r, have = S.Bring(kind, ride.partnerLevel)
            if r and have < need then
                return { kind = kind, spell = r.spell, item = r.item, have = have, need = need }
            end
        end
    end
    return nil
end

--- What the driver of `ride` casts for it now: { spell, name, macro }, or nil for nothing. The macro is for a secure
-- button: the ritual summons your target, so it targets the rider's group slot first; conjuring names its rank, since
-- a plain name casts the best one, which a low level can't use.
function S.Spell(ride)
    if ride.service == "portal" then
        local portal = S.PortalTo(ride.to)
        local name = portal and C_Spell.GetSpellName(portal.spell)
        return name and { spell = portal.spell, name = name, macro = "/cast " .. name } or nil
    elseif ride.service == "summon" then
        local name, unit = C_Spell.GetSpellName(S.RITUAL), HH.PartyUnit(ride.partner)
        return name and {
            spell = S.RITUAL, name = name,
            macro = unit and ("/target [@%s]\n/cast %s"):format(unit, name) or nil,
        } or nil
    elseif ride.service == "food" then
        local todo = S.ToConjure(ride)
        local name = todo and C_Spell.GetSpellName(todo.spell)
        if not name then
            return nil
        end
        local rank = C_Spell.GetSpellSubtext and readable(C_Spell.GetSpellSubtext(todo.spell))
        local full = type(rank) == "string" and rank ~= "" and ("%s(%s)"):format(name, rank) or name
        return { spell = todo.spell, name = name, macro = "/cast " .. full, todo = todo }
    end
    return nil
end
