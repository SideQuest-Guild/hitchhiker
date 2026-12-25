-- Hitchhiker/Routes.lua
-- The fastest way somewhere on your own: walk or ride to a flight point, fly, take a boat, a zeppelin or the tram, and
-- walk the rest. RouteData.lua has every flight, ship and dock, from the client's own tables (tools/routes.py); the
-- game says which flight points you know and what they're called.
--
-- A plan is { seconds, copper, legs = { { kind, from, to, seconds, copper } } }: `kind` is "walk", "flight", "boat",
-- "zeppelin" or "tram". Flights that follow each other are one leg, since you book them as one, and so are two stops on
-- the same ship. The copper is the price before any reputation discount.

local _, ns = ...
local HH = ns.HH
local readable = HH.Readable

local M = {}
ns.Routes = M

M.TAXI = 32 -- yards a second on a flight path
M.BOARD = 5 -- seconds to talk to a flight master
M.DOCKED = 60 -- seconds a ship lies at a dock
local KNOWN_FOR = 60 -- seconds the list of flight points you know is trusted
local CONTINENTS = { 1415, 1414 } -- the maps of the Eastern Kingdoms and Kalimdor

local graphs = {} -- side ("A", "H", "N") -> the stops that side can use, built once
local points, pointsAt = nil, nil -- node ID -> { name, known }, as the game last said

-- Every stop for `side`: flight points and docks, { node or name, c (continent), x, y, rides = { { to, kind, line
-- (which ship, or "flight"), seconds, wait (to get on), stay (at the stop when you're on it already), copper } } }.
local function graph(side)
    if graphs[side] then
        return graphs[side]
    end
    local data, stops, byNode, byDock = ns.RouteData, {}, {}, {}
    local function open(whose)
        return whose == "N" or whose == side
    end
    for node, n in pairs(data.nodes) do
        if open(n[4]) then
            local stop = { node = node, c = n[1], x = n[2], y = n[3], rides = {} }
            stops[#stops + 1], byNode[node] = stop, stop
        end
    end
    for i = 1, #data.flights, 4 do
        local a, b = byNode[data.flights[i]], byNode[data.flights[i + 1]]
        if a and b then
            a.rides[#a.rides + 1] = { to = b, kind = "flight", line = "flight", seconds = data.flights[i + 3] / M.TAXI,
                wait = M.BOARD, stay = 0, copper = data.flights[i + 2] }
        end
    end
    local function dock(name, c, x, y)
        local key = c .. ":" .. x .. ":" .. y
        if not byDock[key] then
            local stop = { name = name, c = c, x = x, y = y, rides = {} }
            stops[#stops + 1], byDock[key] = stop, stop
        end
        return byDock[key]
    end
    for _, s in ipairs(data.ships) do
        if open(s[2]) then
            local a, b = dock(s[3], s[4], s[5], s[6]), dock(s[7], s[8], s[9], s[10])
            a.rides[#a.rides + 1] = { to = b, kind = s[1], line = s[13], seconds = s[11], wait = s[12], stay = M.DOCKED,
                copper = 0 }
        end
    end
    graphs[side] = stops
    return stops
end

-- What the game says of each flight point: its name, and whether you've been there.
local function flightPoints()
    if points and GetTime() - pointsAt < KNOWN_FOR then
        return points
    end
    points, pointsAt = {}, GetTime()
    for _, map in ipairs(CONTINENTS) do
        local ok, list = pcall(C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap or error, map)
        for _, n in ipairs(ok and type(list) == "table" and list or {}) do
            local node, name = readable(n.nodeID), readable(n.name)
            if node then
                points[node] = {
                    full = type(name) == "string" and name or nil,
                    name = type(name) == "string" and (name:match("^(.-),") or name) or nil,
                    known = readable(n.isUndiscovered) ~= true,
                }
            end
        end
    end
    return points
end

--- The fastest way from `from` (nil: from you, by the flight points you know) to `to`, or nil when there's none.
-- `carried`: with a driver, who can take you on a ship but not on a flight path.
function M.Plan(from, to, carried)
    local fc, fx, fy = HH.World(from or HH.Here())
    local tc, tx, ty = HH.World(to)
    if not (fc and tc) then
        return nil
    end
    local mine = from == nil and not carried and flightPoints() or nil
    local stops, walk = graph(HH.Faction()), HH.WalkTime
    local best, cameBy, done = {}, {}, {} -- stop -> seconds, { from stop, ride (nil: on foot) }, settled
    local finish, last = fc == tc and walk(fx, fy, tx, ty) or math.huge, nil
    for _, stop in ipairs(stops) do
        local point = mine and stop.node and mine[stop.node]
        local shut = stop.node and (carried or point and not point.known)
        if shut then
            done[stop] = true
        elseif stop.c == fc then
            best[stop] = walk(fx, fy, stop.x, stop.y)
        end
    end
    while true do
        local at
        for _, stop in ipairs(stops) do
            if best[stop] and not done[stop] and (not at or best[stop] < best[at]) then
                at = stop
            end
        end
        if not at or best[at] >= finish then
            break
        end
        done[at] = true
        local seconds, by = best[at], cameBy[at]
        if at.c == tc then
            local there = seconds + walk(at.x, at.y, tx, ty)
            if there < finish then
                finish, last = there, at
            end
        end
        local function reach(stop, when, ride)
            if not done[stop] and when < (best[stop] or math.huge) then
                best[stop], cameBy[stop] = when, { at, ride }
            end
        end
        for _, ride in ipairs(at.rides) do
            local aboard = by and by[2] and by[2].line == ride.line
            reach(ride.to, seconds + ride.seconds + (aboard and ride.stay or ride.wait), ride)
        end
        if by and by[2] then -- off a flight or a ship: on foot to the next one
            for _, stop in ipairs(stops) do
                if stop.c == at.c and stop ~= at then
                    reach(stop, seconds + walk(at.x, at.y, stop.x, stop.y))
                end
            end
        end
    end
    if finish == math.huge then
        return nil
    end

    local plan = { seconds = finish, copper = 0, legs = {} }
    local function name(stop)
        local point = stop.node and flightPoints()[stop.node]
        return stop.name or point and point.name or "the flight point"
    end
    local function leg(ride, a, b, seconds)
        local first, copper = plan.legs[1], ride and ride.copper or 0
        plan.copper = plan.copper + copper
        if ride and first and first.line == ride.line then
            first.from, first.seconds, first.copper = a, first.seconds + seconds, first.copper + copper
        else
            table.insert(plan.legs, 1, { kind = ride and ride.kind or "walk", line = ride and ride.line, from = a,
                to = b, seconds = seconds, copper = copper })
        end
    end
    local stop = last
    if stop then
        leg(nil, name(stop), nil, finish - best[stop])
    else
        leg(nil, nil, nil, finish)
    end
    while stop do
        local by = cameBy[stop]
        if not by then
            leg(nil, nil, name(stop), best[stop])
            plan.start = { c = stop.c, x = stop.x, y = stop.y, text = name(stop) }
            break
        end
        leg(by[2], name(by[1]), name(stop), best[stop] - best[by[1]])
        stop = by[1]
    end
    return plan
end

local ON = { boat = "boat to %s", zeppelin = "zeppelin to %s", tram = "tram to %s" }

--- `plan` in a few words: "Fly from Stormwind to Ironforge", "Boat to Ratchet, fly to Orgrimmar". Nil when it's
-- all on foot or your mount.
function M.Describe(plan)
    local parts = {}
    for _, leg in ipairs(plan.legs) do
        if leg.kind == "flight" then
            parts[#parts + 1] = #parts == 0 and ("fly from %s to %s"):format(leg.from, leg.to) or "fly to " .. leg.to
        elseif ON[leg.kind] then
            parts[#parts + 1] = ON[leg.kind]:format(leg.to)
        end
    end
    if #parts == 0 then
        return nil
    end
    return (table.concat(parts, ", "):gsub("^%l", string.upper))
end

-- World spot `s` ({ c, x, y, text }) as a place on the map, or nil when the game can't say.
local function place(s)
    local ok, map, pos = pcall(C_Map.GetMapPosFromWorldPos, s.c, CreateVector2D(s.x, s.y))
    local x, y = HH.XY(ok and pos)
    map = ok and readable(map)
    return x and map and { map = map, x = x, y = y, text = s.text } or nil
end

--- Where `plan` starts, as a place an arrow can point at: its first flight point or dock. Nil on foot all the
-- way.
function M.Start(plan)
    return plan.start and place(plan.start)
end

--- Every flight from the flight point the game calls `name` ("Ironforge, Dun Morogh"), by the fastest chain of paths:
-- the game's name of each -> { seconds, place }. Nil when we don't know it.
function M.FlightsFrom(name)
    local stops, start = graph(HH.Faction()), nil
    local called = flightPoints()
    for _, stop in ipairs(stops) do
        if stop.node and called[stop.node] and called[stop.node].full == name then
            start = stop
        end
    end
    if not start then
        return nil
    end
    local best, done, out = { [start] = M.BOARD }, {}, {}
    while true do
        local at
        for stop, seconds in pairs(best) do
            if not done[stop] and (not at or seconds < best[at]) then
                at = stop
            end
        end
        if not at then
            return out
        end
        done[at] = true
        local point = called[at.node]
        if point and point.full then
            out[point.full] = { seconds = best[at], place = place({ c = at.c, x = at.x, y = at.y, text = point.name }) }
        end
        for _, ride in ipairs(at.rides) do
            local when = best[at] + ride.seconds
            if ride.kind == "flight" and when < (best[ride.to] or math.huge) then
                best[ride.to] = when
            end
        end
    end
end

--- Forget what the game said and what was built from it (the tests).
function M.Reset()
    graphs, points = {}, nil
end
