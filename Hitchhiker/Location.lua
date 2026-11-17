-- Hitchhiker/Location.lua
-- Where you are, where your map pin is, and the game's own waypoint arrow for the driver. A place is
-- { map = uiMapID, x = 0..1, y = 0..1, text = "Valley of Honor, Orgrimmar" }; map is nil when the client won't say
-- (instances, or a position it keeps secret).

local _, ns = ...
local HH = ns.HH
local readable = HH.Readable

local function mapName(map)
    local info = map and C_Map.GetMapInfo(map)
    return info and readable(info.name) or nil
end
HH.MapName = mapName

-- A map position: a Vector2D (GetPlayerMapPosition) or, on Forever, a plain { x, y } table (the user waypoint's
-- position has no GetXY).
local function xy(pos)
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
    if type(x) ~= "number" or type(y) ~= "number" or (x == 0 and y == 0) then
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

--- Puts the game's waypoint arrow on `p`. False when `p` has no map position or that map takes no pins.
function HH.Guide(p)
    if not (p and p.map and UiMapPoint and C_Map.SetUserWaypoint) then
        return false
    end
    if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(p.map) then
        return false
    end
    local ok = pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(p.map, p.x, p.y))
    if ok and C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
    end
    return ok
end

--- Yards from you to `p`, when you're both on the same map and the client gives its size; else nil.
function HH.Distance(p)
    if not (p and p.map and C_Map.GetMapWorldSize) then
        return nil
    end
    local here = HH.Here()
    if here.map ~= p.map then
        return nil
    end
    local w, h = C_Map.GetMapWorldSize(p.map)
    w, h = readable(w), readable(h)
    if type(w) ~= "number" or type(h) ~= "number" or w == 0 then
        return nil
    end
    local dx, dy = (here.x - p.x) * w, (here.y - p.y) * h
    return math.floor(math.sqrt(dx * dx + dy * dy) + 0.5)
end

--- "From" and "to" for a list row: the place name, plus "350 yd" when it's on your map.
function HH.Where(p)
    local d = HH.Distance(p)
    if d then
        return ("%s (%d yd)"):format(p.text, d)
    end
    return p and p.text or "?"
end
