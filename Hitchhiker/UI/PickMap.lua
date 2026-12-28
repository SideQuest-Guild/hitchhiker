-- Hitchhiker/UI/PickMap.lua
-- W.PickMap: the Ride tab's map view. The game's own maps, with the markers of the world map (MapPins.lua) on them: who
-- can take you where right now, and what for. Click a marker to see your ways there, or any spot of a zone to go to it.
--
-- It starts on your continent. Click a zone (or turn the wheel) to look closer, right-click to step back, up to all of
-- Azeroth. A zone also has its flight points and dungeons, by name. Everything here is drawn in our window: the game's
-- own world map stays as it is.

local _, ns = ...
local HH, W = ns.HH, ns.W
local L, E, S = ns.Places, ns.Elsewhere, ns.Services
local P = ns.Pins

local WORLD, ZONE = 1, 3 -- Enum.UIMapType
local ICON = { flight = "place-flight", dungeon = "place-dungeon" }

--- The map to open on: your continent's, or any when the game won't say where you are.
local function home()
    local here = HH.Here()
    return E.Continent(here.map or S.City(S.PORTALS[1]).map)
end

--- A map `width` by `height`. `go(place, service, seller)` runs when a way or a spot is picked. f:Open(map) shows a
-- map, f:Update(from, stops) the markers (E.Stops'), f.map is the one it's on.
function W.PickMap(parent, width, height, go)
    local flat, th = W.Flat(), W.Theme()
    local f = CreateFrame("ScrollFrame", nil, parent) -- it cuts off what doesn't fit
    f:SetSize(width, height)
    local view = CreateFrame("Button", nil, f)
    view:SetSize(width, height)
    view:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    f:SetScrollChild(view)
    f.view, f.pins, f.spots = view, {}, {}
    local art = W.MapArt(view, true)
    local scale = math.min(width / W.MAP_WIDTH, height / W.MAP_HEIGHT)
    local wide, tall = W.MAP_WIDTH * scale, W.MAP_HEIGHT * scale
    local left, top = (width - wide) / 2, (height - tall) / 2

    local you = W.Icon(view, "dot", 16, flat and th.bg or { 0, 0, 0 })
    you:SetDrawLayer("ARTWORK", 1)
    local core = W.Icon(view, "dot", 10, th.accent)
    core:SetDrawLayer("ARTWORK", 2)
    core:SetPoint("CENTER", you)

    -- What's under the cursor, or what you can do here, along the bottom; where you are in the maps, at the top.
    local over = CreateFrame("Frame", nil, view)
    over:SetAllPoints()
    over:SetFrameLevel(view:GetFrameLevel() + 8)
    local say = W.Chip(over)
    say:EnableMouse(false)
    say:SetPoint("BOTTOMLEFT", 8, 8) -- no land in that corner of any continent
    f.back = W.Chip(over)
    f.back:SetPoint("TOPLEFT", 8, -8)
    f.near = W.Chip(over)
    f.near:SetPoint("TOPRIGHT", -8, -8)

    local function kind(map)
        local info = map and C_Map.GetMapInfo(map)
        return info and HH.Readable(info.mapType)
    end

    local function parentOf(map)
        local info = C_Map.GetMapInfo(map)
        local above = info and HH.Readable(info.parentMapID)
        return kind(above) and kind(above) >= WORLD and above or nil
    end

    -- The cursor on the map, 0 to 1 across and down; nil off its edge.
    local function cursor()
        local x, y = GetCursorPosition()
        local k, l, t = view:GetEffectiveScale(), view:GetLeft(), view:GetTop()
        if not (l and t) then
            return nil
        end
        x, y = (x / k - l - left) / wide, (t - y / k - top) / tall
        if x < 0 or x > 1 or y < 0 or y > 1 then
            return nil
        end
        return x, y
    end

    -- What the spot at `x`, `y` is: on a zone's map a place to go, on a bigger one the map to look closer at.
    local function at(x, y)
        if kind(f.map) == ZONE then
            local text = ("%s (%d, %d)"):format(HH.MapName(f.map) or "Map", x * 100 + 0.5, y * 100 + 0.5)
            return { map = f.map, x = x, y = y, text = HH.Clean(text) }
        end
        local ok, info = pcall(C_Map.GetMapInfoAtPosition, f.map, x, y)
        local map = ok and info and HH.Readable(info.mapID)
        if map and map ~= f.map and (kind(map) or 0) > kind(f.map) and kind(map) <= ZONE then
            return nil, map
        end
    end

    local function hint()
        local x, y = nil, nil
        if view:IsMouseOver() then
            x, y = cursor()
        end
        local place, map
        if x then
            place, map = at(x, y)
        end
        if f.pointed then
            say:Set(f.pointed)
        elseif place then
            say:Set("Go to " .. place.text)
        elseif map then
            say:Set(HH.MapName(map) or "?")
        elseif f.none then
            say:Set("Nobody offers a trip here right now. Pick any spot and ask.")
        else
            say:Set(kind(f.map) == ZONE and "Click a marker, or any spot to go to it"
                or "Click a marker, or a zone to look closer")
        end
    end

    -- The zone's flight points and dungeons.
    local function showSpots()
        local n = 0
        for _, found in ipairs(kind(f.map) == ZONE and L.Named(ICON) or {}) do
            local x, y = HH.OnMap(found.place, f.map)
            if x and x > 0 and x < 1 and y > 0 and y < 1 then
                n = n + 1
                local b = f.spots[n]
                if not b then
                    b = CreateFrame("Button", nil, view)
                    b:SetSize(24, 24)
                    b:SetFrameLevel(view:GetFrameLevel() + 2)
                    local rim = W.Icon(b, "dot", 24, flat and th.bg or { 0.08, 0.075, 0.07 })
                    rim:SetPoint("CENTER")
                    b.icon = W.Glyph(b, ICON.flight, 15, flat and th.text or th.title)
                    b.icon:SetDrawLayer("ARTWORK", 2)
                    b.icon:SetPoint("CENTER")
                    b:SetScript("OnEnter", function(self)
                        f.pointed = "Go to " .. self.place.text
                        hint()
                    end)
                    b:SetScript("OnLeave", function()
                        f.pointed = nil
                        hint()
                    end)
                    b:SetScript("OnClick", function(self)
                        go(self.kind == "flight" and L.Exact(self.place) or self.place)
                    end)
                    f.spots[n] = b
                end
                b.place, b.kind = found.place, found.kind
                b.icon:SetTexture(HH.MEDIA .. ICON[found.kind])
                b.icon:SetVertexColor(unpack(flat and th.text or th.title))
                b:SetPoint("CENTER", view, "TOPLEFT", left + x * wide, -top - y * tall)
                b:Show()
            end
        end
        for i = n + 1, #f.spots do
            f.spots[i]:Hide()
        end
    end

    --- Shows `map`; false when the game has no picture of it.
    function f:Open(map)
        if not (map and kind(map) and art:Draw(map, scale, -left, -top)) then
            return false
        end
        self.map, self.pointed = map, nil
        local above = parentOf(map)
        self.back:Set((above and "<  " or "") .. (HH.MapName(map) or "Map"))
        local here = HH.Here().map
        self.near:Set("Where you are")
        self.near:SetShown(here ~= nil and here ~= map and kind(here) == ZONE)
        showSpots()
        if self.stops then
            self:Update(self.from, self.stops)
        end
        return true
    end

    local function pin(i)
        local p = f.pins[i]
        if p then
            return p
        end
        p = P.New(view)
        p:SetFrameLevel(view:GetFrameLevel() + 4)
        p:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        p:SetScript("OnEnter", function(self)
            local stop = self.stop
            f.pointed = stop.places and stop.places .. " places: click to look closer"
                or "See your ways to " .. HH.ShortName(stop.to)
            hint()
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(stop.places and stop.places .. " places" or stop.to.text)
            P.Tip(stop)
            GameTooltip:Show()
        end)
        p:SetScript("OnLeave", function()
            f.pointed = nil
            hint()
            GameTooltip:Hide()
        end)
        p:SetScript("OnClick", function(self, button)
            GameTooltip:Hide()
            local best = self.stop.people[1]
            local to = P.Goal(best)
            if button == "RightButton" then
                f:Out()
            elseif not (self.stop.places and kind(f.map) ~= ZONE and f:Open(to.map)) then
                go(to, best.row.service, best.row.person and best.row.key)
            end
        end)
        f.pins[i] = p
        return p
    end

    --- The markers for `stops`, and you at `from`.
    function f:Update(from, stops)
        self.from, self.stops = from, stops
        if not self.map and not self:Open(home()) then
            return
        end
        local x, y = HH.OnMap(from, self.map)
        local on = x ~= nil and x >= 0 and x <= 1 and y >= 0 and y <= 1
        you:SetShown(on)
        core:SetShown(on)
        if on then
            you:SetPoint("CENTER", view, "TOPLEFT", left + x * wide, -top - y * tall)
        end
        local places, shown = {}, {}
        for _, stop in ipairs(stops) do
            local sx, sy = HH.OnMap(stop.to, self.map)
            if sx and sx >= 0 and sx <= 1 and sy >= 0 and sy <= 1 then
                P.Gather(places, stop, left + sx * wide, -top - sy * tall)
            end
        end
        for i, place in ipairs(places) do
            local p = pin(i)
            shown[i], p.at = p, place
            p:SetPoint("CENTER", view, "TOPLEFT", place.x, place.y)
            P.Show(p, place.stop)
        end
        P.Settle(shown)
        for i = #shown + 1, #self.pins do
            self.pins[i]:Hide()
        end
        self.none = #shown == 0
        hint()
    end

    --- Steps back to the map around this one.
    function f:Out()
        local above = self.map and parentOf(self.map)
        return above ~= nil and self:Open(above)
    end

    local function closer()
        local x, y = cursor()
        local place, map
        if x then
            place, map = at(x, y)
        end
        if map then
            f:Open(map)
        end
        return place
    end

    view:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            f:Out()
            return
        end
        local place = closer()
        if place then
            go(place)
        end
    end)
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(_, delta)
        if delta > 0 then
            closer()
        else
            f:Out()
        end
    end)
    f.back:SetScript("OnClick", function()
        f:Out()
    end)
    f.near:SetScript("OnClick", function()
        f:Open(HH.Here().map)
    end)
    local elapsed = 0
    f:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed >= 0.05 and f.map then
            elapsed = 0
            hint()
        end
    end)
    return f
end
