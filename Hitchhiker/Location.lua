-- Hitchhiker/Location.lua
-- Where you are, where your map pin is, and the game's own waypoint marker for the driver. A place is
-- { map = uiMapID, x = 0..1, y = 0..1, text = "Valley of Honor, Orgrimmar" }; map is nil when the client won't say
-- (instances, or a position it keeps secret). Distances and travel times are in Travel.lua.

local _, ns = ...
local HH = ns.HH
local readable = HH.Readable

local function mapName(map)
    local info = map and C_Map.GetMapInfo(map)
    return info and readable(info.name) or nil
end
HH.MapName = mapName

--- A position's x and y: a Vector2D's GetXY or, on Forever, a plain { x, y } table (the user waypoint's position,
-- among others, has no GetXY). Nil when it isn't one, or the client keeps the numbers secret.
function HH.XY(pos)
    if type(pos) ~= "table" then
        return nil
    end
    local x, y
    if type(pos.GetXY) == "function" then
        x, y = pos:GetXY()
    else
        x, y = pos.x, pos.y
    end
    x, y = readable(x), readable(y)
    if type(x) ~= "number" or type(y) ~= "number" then
        return nil
    end
    return x, y
end

-- A map position, where 0, 0 means the client doesn't know.
local function xy(pos)
    local x, y = HH.XY(pos)
    if not x or (x == 0 and y == 0) then
        return nil
    end
    return x, y
end

--- Your spot: the subzone and zone by name, and the map position when there is one.
function HH.Here()
    local zone, sub = readable(GetZoneText()) or "", readable(GetSubZoneText()) or ""
    local text = (sub ~= "" and sub ~= zone) and (sub .. ", " .. zone) or zone
    local p = { text = HH.Clean(text) }
    local map = readable(C_Map.GetBestMapForUnit("player"))
    if map then
        local x, y = xy(C_Map.GetPlayerMapPosition(map, "player"))
        if x then
            p.map, p.x, p.y = map, x, y
        end
    end
    if p.text == "" then
        p.text = HH.Clean(mapName(p.map) or "Somewhere")
    end
    return p
end

--- Where a group member is, or nil when the client won't say (it only knows you and your group).
function HH.UnitPlace(unit)
    local map = readable(C_Map.GetBestMapForUnit(unit))
    if not map then
        return nil
    end
    local x, y = xy(C_Map.GetPlayerMapPosition(map, unit))
    return x and { map = map, x = x, y = y, text = HH.Clean(mapName(map)) } or nil
end

--- A place's name without its zone: "Goldshire" of "Goldshire, Elwynn Forest".
function HH.ShortName(place)
    local text = place and place.text or "?"
    if text:find("(", 1, true) then
        return text -- a map pin: "Mulgore (50, 75)"
    end
    return text:match("^(.-),") or text
end

--- Your map pin (the one you place with ctrl-click on the world map), or nil.
function HH.Pin()
    local point = C_Map.GetUserWaypoint and C_Map.GetUserWaypoint()
    if not point then
        return nil
    end
    local map = readable(point.uiMapID)
    local x, y = xy(point.position)
    if not map or not x then
        return nil
    end
    local name = mapName(map) or "Map pin"
    return { map = map, x = x, y = y, text = HH.Clean(("%s (%d, %d)"):format(name, x * 100, y * 100)) }
end

---------------------------------------------------------------------------
-- Arrows
---------------------------------------------------------------------------

local OWNER = "Hitchhiker"
local waypoint -- the TomTom waypoint we set, to take it off again

-- Every arrow we can hand a place to, best first. Questie has none of its own: it steers TomTom's, so with both
-- installed that one arrow is the answer for both.
local ARROWS = {
    {
        name = function()
            return "Polestar"
        end,
        point = function(p, title)
            local api = HH.Polestar()
            if not (api and api.Navigate) then
                return false
            end
            local ok, took = pcall(api.Navigate, OWNER, p.map, p.x, p.y, title)
            return ok and took ~= false
        end,
        clear = function()
            local api = HH.Polestar()
            if api and api.Cancel then
                pcall(api.Cancel, OWNER)
            end
        end,
    },
    {
        name = function()
            return type(Questie) == "table" and "Questie's arrow (TomTom)" or "TomTom"
        end,
        point = function(p, title)
            if not (type(TomTom) == "table" and TomTom.AddWaypoint) then
                return false
            end
            local ok, uid = pcall(TomTom.AddWaypoint, TomTom, p.map, p.x, p.y,
                { title = title, from = OWNER, crazy = true, persistent = false })
            waypoint = ok and uid or nil
            return waypoint ~= nil
        end,
        clear = function()
            if waypoint and type(TomTom) == "table" and TomTom.RemoveWaypoint then
                pcall(TomTom.RemoveWaypoint, TomTom, waypoint)
            end
            waypoint = nil
        end,
    },
}
local pointing -- the one of them that has our place

--- Takes our place off whichever arrow has it.
function HH.ClearArrow()
    if pointing then
        pointing.clear()
        pointing = nil
    end
end

--- Points the best arrow installed at `p`: its name, or nil when it's up to our own (UI/Nav.lua).
function HH.PointArrow(p, title)
    HH.ClearArrow() -- TomTom keeps every waypoint it's given
    for _, arrow in ipairs(ARROWS) do
        if arrow.point(p, title) then
            pointing = arrow
            return arrow.name()
        end
    end
    return nil
end
