-- Hitchhiker/UI/RouteMap.lua
-- W.Map: a piece of the game's own map with a trip on it, from where you are (dot) to where you're going (square),
-- zoomed to fit both. The continent's map when both are on it and fit, else all of Azeroth's. The flat themes take the
-- colour out of the game's art so the route is what you see.

local _, ns = ...
local HH, W = ns.HH, ns.W

local WIDTH, HEIGHT, TILE, ACROSS = 1002, 668, 256, 4 -- how the client cuts a map's art
local STEPS = 18 -- pieces the route is drawn in
local BEND = 0.16 -- how far it bows, as a part of its length
local CLOSE = 1.9 -- the most it zooms in

-- The map of the continent both places are on (nil when they aren't on one), and the map above it.
local function mapsOf(from, to)
    local a, b = ns.Elsewhere.Continent(from.map), ns.Elsewhere.Continent(to.map)
    local info = a and C_Map.GetMapInfo(a)
    return a == b and a or nil, b and info and HH.Readable(info.parentMapID)
end

-- Where the two are on `map` and how far in it can zoom for a view of `width` by `height` to show both; nil when they
-- aren't on it.
local function fit(from, to, map, width, height)
    local ax, ay = HH.OnMap(from, map)
    local bx, by = HH.OnMap(to, map)
    if not (map and ax and bx) then
        return nil
    end
    local wide, tall = math.abs(ax - bx) * WIDTH, math.abs(ay - by) * HEIGHT
    return math.min((width - 190) / math.max(wide, 1), (height - 70) / math.max(tall, 1), CLOSE), ax, ay, bx, by
end

local function chip(parent)
    local flat, th = W.Flat(), W.Theme()
    local c = CreateFrame("Button", nil, parent)
    c:SetHeight(26)
    if flat then
        W.Fill(c, th.raised.bg, 6, "BACKGROUND", 1)
    else
        W.Surface(c, "card")
    end
    c.text = W.Label(c, flat and "body" or "small", "CENTER")
    c.text:SetPoint("CENTER")
    function c:Set(text)
        self.text:SetText(text)
        self:SetWidth(self.text:GetStringWidth() + 22)
    end
    return c
end

--- A map `width` by `height`. f:SetTrip(from, to) shows the two places on it, and says whether it could. f.goal is the
-- button with the destination's name.
function W.Map(parent, width, height)
    local flat, th = W.Flat(), W.Theme()
    local f = CreateFrame("ScrollFrame", nil, parent) -- it cuts off what doesn't fit
    f:SetSize(width, height)
    local view = CreateFrame("Frame", nil, f)
    view:SetSize(width, height)
    f:SetScrollChild(view)
    local tiles, ink, paper = {}, flat and th.text or th.title, flat and th.bg or { 0, 0, 0 }
    for i = 1, 12 do
        tiles[i] = view:CreateTexture(nil, "BACKGROUND")
        if flat then
            local shade = th.bg[1] < 0.5 and 0.42 or 1
            tiles[i]:SetDesaturated(true)
            tiles[i]:SetVertexColor(shade, shade, shade * 1.06)
        end
    end
    local sea = view:CreateTexture(nil, "BACKGROUND", nil, -1) -- past the map's edge
    sea:SetAllPoints()
    sea:SetColorTexture(0.09, 0.09, 0.1)
    if flat and th.bg[1] > 0.5 then
        sea:SetColorTexture(0.62, 0.62, 0.62)
    end
    local veil = view:CreateTexture(nil, "BACKGROUND", nil, 1)
    veil:SetAllPoints()
    veil:SetColorTexture(paper[1], paper[2], paper[3], flat and (paper[1] > 0.5 and 0.5 or 0.25) or 0.1)

    local top = CreateFrame("Frame", nil, view)
    top:SetAllPoints()
    local casing, route = {}, {}
    for i = 1, STEPS do
        for sub, set in ipairs({ casing, route }) do
            local l = top:CreateLine(nil, "BORDER", nil, sub)
            local c = set == casing and paper or ink
            l:SetColorTexture(c[1], c[2], c[3], 1)
            l:SetThickness(set == casing and 8 or 4)
            set[i] = l
        end
    end
    local function spot(kind, size)
        local rim = W.Icon(top, kind, size + 6, paper)
        rim:SetDrawLayer("ARTWORK", 1)
        local body = W.Icon(top, kind, size, ink)
        body:SetDrawLayer("ARTWORK", 2)
        body:SetPoint("CENTER", rim)
        local eye = W.Icon(top, kind, size * 0.4, paper)
        eye:SetDrawLayer("ARTWORK", 3)
        eye:SetPoint("CENTER", rim)
        return rim
    end
    local dot, square = spot("dot", 14), spot("square", 14)
    local a, b = chip(top), chip(top)
    f.goal = b -- for a click on it

    -- Puts chip `c` beside the spot at `x`, `y`, away from the other one at `x2` and inside the map.
    local function label(c, x, y, x2)
        local w = c:GetWidth()
        local left = x < x2 and x - w - 14 >= 6 or x >= x2 and x + w + 14 > width - 6
        local at = left and math.max(6, x - w - 14) or math.min(width - w - 6, x + 14)
        c:ClearAllPoints()
        c:SetPoint("LEFT", top, "TOPLEFT", at, -math.max(20, math.min(height - 34, y)))
    end

    function f:SetTrip(from, to)
        if not (from and from.map and to and to.map) then
            return false
        end
        local map, above = mapsOf(from, to)
        local cover = math.max(width / WIDTH, height / HEIGHT)
        local scale, ax, ay, bx, by = fit(from, to, map, width, height)
        if not scale or scale < cover then -- too far apart for the continent's map
            map, scale, ax, ay, bx, by = above, fit(from, to, above, width, height)
        end
        local ok, art = pcall(C_Map.GetMapArtLayerTextures, map or 0, 1)
        if not (scale and ok and type(art) == "table" and art[12]) then
            return false
        end
        -- In the middle, but not past the map's edge where there's more of it than fits.
        local function shift(middle, size, seen)
            local all = size * scale
            return all <= seen and (all - seen) / 2 or math.max(0, math.min(all - seen, middle * all - seen / 2))
        end
        local left = shift((ax + bx) / 2, WIDTH, width)
        local up = shift((ay + by) / 2, HEIGHT, height - 14) -- a sheet covers the last of it
        for i, t in ipairs(tiles) do
            local column, row = (i - 1) % ACROSS, math.floor((i - 1) / ACROSS)
            t:SetTexture(art[i])
            if flat then
                local shade = th.bg[1] < 0.5 and 0.42 or 1
                t:SetVertexColor(shade, shade, shade * 1.06)
            end
            t:SetSize(TILE * scale, TILE * scale)
            t:SetPoint("TOPLEFT", column * TILE * scale - left, -(row * TILE * scale - up))
        end
        local x1, y1 = ax * WIDTH * scale - left, ay * HEIGHT * scale - up
        local x2, y2 = bx * WIDTH * scale - left, by * HEIGHT * scale - up
        -- Bowed to the side, like a way somebody flies you.
        local side = x2 >= x1 and 1 or -1
        local cx, cy = (x1 + x2) / 2 + (y2 - y1) * BEND * side, (y1 + y2) / 2 - (x2 - x1) * BEND * side
        local px, py = x1, y1
        for i = 1, STEPS do
            local t = i / STEPS
            local u = 1 - t
            local x, y = u * u * x1 + 2 * u * t * cx + t * t * x2, u * u * y1 + 2 * u * t * cy + t * t * y2
            for _, set in ipairs({ casing, route }) do
                set[i]:SetStartPoint("TOPLEFT", top, px, -py)
                set[i]:SetEndPoint("TOPLEFT", top, x, -y)
            end
            px, py = x, y
        end
        dot:SetPoint("CENTER", top, "TOPLEFT", x1, -y1)
        square:SetPoint("CENTER", top, "TOPLEFT", x2, -y2)
        a:Set(HH.ShortName(from))
        b:Set(HH.ShortName(to))
        label(a, x1, y1, x2)
        label(b, x2, y2, x1)
        return true
    end
    return f
end
