-- Hitchhiker/Places.lua
-- "Where to?" by name: cities, zones, flight points and dungeon entrances, read from the game the first time they're
-- needed (so they're in your language and match your client's world), plus where you went before and your map pin.

local _, ns = ...
local HH = ns.HH
local readable = HH.Readable

local L = {}
ns.Places = L

L.RECENT = 4 -- places from your last rides offered before you type

local CONTINENT, ZONE = 2, 3 -- Enum.UIMapType
local HORDE, ALLIANCE = 1, 2 -- Enum.FlightPathFaction
local index -- { { place, kind, low (lower-cased name) } }, built once

local function call(fn, ...)
    if not fn then
        return {}
    end
    local ok, list = pcall(fn, ...)
    return ok and type(list) == "table" and list or {}
end

local function name(text)
    text = readable(text)
    return type(text) == "string" and text ~= "" and text or nil
end

-- The top of the map tree over `map` (Azeroth).
local function top(map)
    for _ = 1, 10 do
        local info = C_Map.GetMapInfo(map)
        local parent = info and readable(info.parentMapID)
        if type(parent) ~= "number" or parent == 0 then
            return map
        end
        map = parent
    end
    return map
end

local function build()
    local list, seen = {}, {}
    local function add(kind, map, x, y, text)
        text = HH.Clean(text)
        if text ~= "" and not seen[text] then
            seen[text] = true
            list[#list + 1] = { kind = kind, low = text:lower(), place = { map = map, x = x, y = y, text = text } }
        end
    end
    local here = readable(C_Map.GetBestMapForUnit("player"))
    if not here then
        return nil -- no map now (an instance): try again next time
    end
    local continents = {}
    for _, info in ipairs(call(C_Map.GetMapChildrenInfo, top(here), nil, true)) do
        local map, kind, text = readable(info.mapID), readable(info.mapType), name(info.name)
        if map and text and kind == CONTINENT then
            continents[#continents + 1] = map
        elseif map and text and kind == ZONE then
            local city = C_Map.IsCityMap and readable(C_Map.IsCityMap(map)) == true
                or ns.Services.PortalTo({ map = map }) ~= nil
            add(city and "city" or "zone", map, 0.5, 0.5, text)
            for _, d in ipairs(call(C_EncounterJournal and C_EncounterJournal.GetDungeonEntrancesForMap, map)) do
                local x, y = HH.XY(d.position)
                if x and name(d.name) then
                    add("dungeon", map, x, y, d.name .. ", " .. text)
                end
            end
        end
    end
    local other = HH.Faction() == "A" and HORDE or ALLIANCE
    for _, map in ipairs(continents) do
        for _, node in ipairs(call(C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap, map)) do
            local x, y = HH.XY(node.position)
            if x and name(node.name) and readable(node.faction) ~= other then
                add("flight", map, x, y, node.name)
            end
        end
    end
    return list
end

local function all()
    if not index or #index == 0 then
        index = build()
    end
    return index or {}
end

--- Every place of the kinds that are keys of `kinds` ("flight", "dungeon", ...): { { place, kind } }.
function L.Named(kinds)
    local out = {}
    for _, found in ipairs(all()) do
        out[#out + 1] = kinds[found.kind] and found or nil
    end
    return out
end

--- A flight point is placed on its continent's map, where a thousandth is some 35 yards. The same spot on its own
-- zone's map, when the game will say, so what goes on the wire is exact.
function L.Exact(place)
    local ok, info = pcall(C_Map.GetMapInfoAtPosition or error, place.map, place.x, place.y)
    local zone = ok and info and readable(info.mapID)
    if not zone or zone == place.map then
        return place
    end
    local continent, wx, wy = HH.World(place)
    if not continent then
        return place
    end
    local got, map, pos = pcall(C_Map.GetMapPosFromWorldPos, continent, CreateVector2D(wx, wy), zone)
    local x, y = HH.XY(got and pos)
    if readable(map) ~= zone or not x then
        return place
    end
    return { map = zone, x = x, y = y, text = place.text }
end

local KIND_ORDER = { city = 1, flight = 2, dungeon = 3, zone = 4 }

--- Places matching `text`, best first, at most `max`: names starting with it, then a word in the name starting with
-- it, then anywhere in it. { place, kind }.
function L.Find(text, max)
    local want = HH.Clean(text):lower()
    if want == "" then
        return {}
    end
    local found = {}
    for _, e in ipairs(all()) do
        local at = e.low:find(want, 1, true)
        if at then
            local rank = at == 1 and 1 or e.low:sub(at - 1, at - 1):find("[%s,'(-]") and 2 or 3
            found[#found + 1] = { place = e.place, kind = e.kind, rank = rank, low = e.low }
        end
    end
    table.sort(found, function(a, b)
        if a.rank ~= b.rank then
            return a.rank < b.rank
        elseif a.kind ~= b.kind then
            return KIND_ORDER[a.kind] < KIND_ORDER[b.kind]
        elseif #a.low ~= #b.low then
            return #a.low < #b.low
        end
        return a.low < b.low
    end)
    for i = #found, (max or 6) + 1, -1 do
        found[i] = nil
    end
    return found
end

-- What players call places in chat, and what the map calls them.
local SHORT = {
    sw = "stormwind", ["if"] = "ironforge", darn = "darnassus", darna = "darnassus", org = "orgrimmar",
    og = "orgrimmar", uc = "undercity", tb = "thunder bluff", bb = "booty bay", xroads = "crossroads",
    gadget = "gadgetzan", tanaris = "tanaris", winterspring = "everlook", wsp = "everlook", brm = "blackrock mountain",
    brd = "blackrock depths", ubrs = "blackrock spire", lbrs = "blackrock spire", brs = "blackrock spire",
    mc = "molten core", bwl = "blackwing lair", ony = "onyxia", strat = "stratholme", scholo = "scholomance",
    zf = "zul'farrak", mara = "maraudon", ulda = "uldaman", sm = "scarlet monastery", gnomer = "gnomeregan",
    rfd = "razorfen downs", rfk = "razorfen kraul", sfk = "shadowfang keep", bfd = "blackfathom deeps",
    wc = "wailing caverns", rfc = "ragefire chasm", st = "sunken temple", zg = "zul'gurub", aq = "ahn'qiraj",
    dme = "dire maul", dmw = "dire maul", dmn = "dire maul", epl = "eastern plaguelands", wpl = "western plaguelands",
    stv = "stranglethorn vale", sos = "swamp of sorrows", lhc = "light's hope chapel",
}

--- The place a line of chat names, as someone would type it: the longest place name in it, or a shorthand ("BRM").
-- Nil when it names none.
function L.In(text)
    local words = " " .. text:lower():gsub("[^%w'\128-\255]", " "):gsub("%s+", " ") .. " "
    local best, size
    for _, e in ipairs(all()) do
        local short = e.low:match("^(.-)[,(]") or e.low
        if #short >= 4 and (not size or #short > size) and words:find(" " .. short .. " ", 1, true) then
            best, size = e, #short
        end
    end
    if not best then
        for word in words:gmatch("[%w']+") do
            local full = SHORT[word]
            local found = full and L.Find(full, 1)[1]
            if found then
                return found.place
            end
        end
    end
    return best and best.place
end

--- What to offer before anything is typed: your map pin, then where your last rides as a rider went.
function L.Suggest(max)
    local list, seen = {}, {}
    local pin = HH.Pin()
    if pin then
        list[1] = { place = pin, kind = "pin" }
        seen[pin.text] = true
    end
    local history = HH.db.history
    for i = #history, 1, -1 do
        local ride = history[i]
        local to = ride.role == "rider" and ride.to
        if #list >= (max or L.RECENT + 1) then
            break
        elseif to and to.map and not seen[to.text] then
            seen[to.text] = true
            list[#list + 1] = { place = { map = to.map, x = to.x, y = to.y, text = to.text }, kind = "recent" }
        end
    end
    return list
end

--- Forget the index (the tests).
function L.Reset()
    index = nil
end
