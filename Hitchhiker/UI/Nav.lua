-- Hitchhiker/UI/Nav.lua
-- Getting somewhere yourself: an arrow and world-map lines, to the pickup and then the destination for a driver
-- (Travel.lua's HH.Goal), or to wherever you said you'd go on your own (HH.Travel).
--
-- The arrow is the best one installed (Location.lua's HH.PointArrow: Polestar's, then TomTom's, which is Questie's
-- too), else our own small movable one (HitchhikerArrow). Polestar takes the whole trip and routes it itself. Any
-- other arrow points in a straight line, so it gets the next stop of our own plan (Routes.lua): the flight master or
-- the dock, and from where that leaves you, the next.
--
-- A rider gets no arrow on the ride card's own account (nothing to walk to that moves), only the world-map overlay: the
-- driver's last reported position and a line to the pickup while assigned.

local _, ns = ...
local HH, W, M = ns.HH, ns.W, ns.Routes

local ARROW = HH.MEDIA .. "arrow"
local ESTIMATE_EVERY = 1.5 -- seconds between HH.Estimate calls while the arrow is up

---------------------------------------------------------------------------
-- The goal: where the driver, or you on your own, head now, and keeping an arrow on it
---------------------------------------------------------------------------

local currentGoal, currentLabel -- the place and label HH.Goal last returned
local arrowFrame
local arrowBy -- the installed arrow that has the goal (HH.PointArrow), or nil: ours
local trip -- where you're going on your own: { dest, goal, label }, or nil

local function navOn()
    return HH.db ~= nil and HH.db.settings.navigate == true
end

--- A small movable panel: a rotating arrow, the goal's label and place, distance and ETA.
local arrow = W.Copies(function()
    local f = W.Panel("HitchhikerArrow", UIParent, "panel")
    f:SetSize(170, 76)
    f:SetFrameStrata("MEDIUM")
    f:Hide()
    f:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" and trip then
            HH.Travel(nil)
        end
    end)
    f:SetScript("OnEnter", function(self)
        if trip then
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:AddLine("To " .. trip.dest.text)
            GameTooltip:AddLine("Drag to move it. Right-click to stop.", 0.7, 0.7, 0.7)
            GameTooltip:Show()
        end
    end)
    f:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    W.Dock(f, "arrowPoint", { "TOP", UIParent, "TOP", 0, -120 }, "HitchhikerArrow", "Hitchhiker arrow",
        { flowOrder = 93 })

    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetTexture(ARROW)
    f.icon:SetSize(28, 28)
    f.icon:SetPoint("TOP", 0, -10)

    f.label = W.Label(f, "small", "CENTER")
    f.label:SetPoint("TOPLEFT", 8, -42)
    f.label:SetPoint("TOPRIGHT", -8, -42)
    f.label:SetWordWrap(true)

    f.detail = W.Label(f, "muted", "CENTER")
    f.detail:SetPoint("TOPLEFT", f.label, "BOTTOMLEFT", 0, -6)
    f.detail:SetPoint("TOPRIGHT", f.label, "BOTTOMRIGHT", 0, -6)

    local elapsed, estAge, seconds = 0, ESTIMATE_EVERY, nil
    f:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.1 then
            return
        end
        elapsed = 0
        estAge = estAge + 0.1
        local goal, label = currentGoal, currentLabel
        if not goal then
            f:Hide()
            return
        end
        f.label:SetText((label and (W.Color("accent", label) .. ": ") or "") .. (goal.text or "?"))
        local yards = HH.Yards(nil, goal)
        if estAge >= ESTIMATE_EVERY then
            estAge = 0
            seconds = HH.Estimate(nil, goal)
        end
        if yards and yards <= HH.HERE_YARDS then
            f.icon:Hide()
            f.detail:SetText("You're here")
            return
        end
        local c1, wx1, wy1 = HH.World(HH.Here())
        local c2, wx2, wy2 = HH.World(goal)
        local facing = GetPlayerFacing and HH.Readable(GetPlayerFacing())
        if c1 and c2 and c1 == c2 and type(facing) == "number" then
            local bearing = math.atan2(wy2 - wy1, wx2 - wx1) -- y is west, x is north
            f.icon:SetRotation(bearing - facing)
            f.icon:Show()
        else
            f.icon:Hide()
        end
        local parts = {}
        if yards then
            parts[#parts + 1] = yards .. " yd"
        end
        if seconds then
            parts[#parts + 1] = "ETA " .. HH.Duration(seconds)
        end
        f.detail:SetText(table.concat(parts, "  "))
        f:SetHeight(42 + f.label:GetStringHeight() + 6 + f.detail:GetStringHeight() + 12)
    end)
    return f
end)

-- Shows or hides our own arrow: only with a goal no other arrow took.
local function updateArrowShown()
    if currentGoal and not arrowBy then
        arrowFrame = arrowFrame or arrow()
        arrowFrame:Show()
    elseif arrowFrame then
        arrowFrame:Hide()
    end
end

local overlayRedraw -- forward: the world-map overlay, defined below

local THERE = 40 -- yards from where you're going on your own that count as there
local LEG = { flight = "Flight to %s", boat = "Boat to %s", zeppelin = "Zeppelin to %s", tram = "Tram to %s" }

-- Where to head now on your own trip, and what for; nil once you're there.
local function tripGoal()
    if UnitOnTaxi and UnitOnTaxi("player") then
        return trip.goal, trip.label -- nothing to steer up there
    end
    local yards = HH.Yards(nil, trip.dest)
    if yards and yards <= THERE then
        HH.Print("You're at " .. HH.ShortName(trip.dest) .. ".")
        trip = nil
        return nil
    end
    local goal, label = trip.dest, nil
    if not HH.Polestar() then
        local _, _, plan = HH.Estimate(nil, trip.dest)
        local start = plan and M.Start(plan)
        for _, leg in ipairs(start and plan.legs or {}) do
            if LEG[leg.kind] then
                goal, label = start, LEG[leg.kind]:format(leg.to)
                break
            end
        end
    end
    local had = trip.goal
    if not (had and had.map == goal.map and had.text == goal.text) then -- the same stop, planned again, isn't news
        trip.goal = goal
    end
    trip.label = label
    return trip.goal, label
end

--- Works out where you head now; on a change (or when `force`d), points the arrow at it.
local function refreshGoal(force)
    local ride = HH.NavRide()
    local goal, label
    if ride and navOn() then
        goal, label = HH.Goal(ride)
    elseif trip then
        goal, label = tripGoal()
    end
    local changed = force or goal ~= currentGoal or label ~= currentLabel
    currentGoal, currentLabel = goal, label
    if changed then
        if goal and goal.map then
            arrowBy = HH.PointArrow(goal, (label and (label .. ": ") or "") .. (goal.text or ""))
        else
            arrowBy = nil
            HH.ClearArrow()
        end
        updateArrowShown()
        HH.Fire("Trip")
    end
    if overlayRedraw then
        overlayRedraw()
    end
end

--- Guides you to `p` on your own, stop by stop, until you're there or ask for somewhere else; nil stops. A ride you
-- drive comes first. The arrow that took it ("Polestar", "TomTom", "Hitchhiker's own"), or nil when there's none.
function HH.Travel(p)
    trip = p and p.map and { dest = p } or nil
    refreshGoal(true)
    return trip and (arrowBy or "Hitchhiker's own") or nil
end

--- Where you're being guided on your own, and by which arrow; nil when you aren't.
function HH.Traveling()
    if trip then
        return trip.dest, arrowBy or "Hitchhiker's own"
    end
    return nil
end

---------------------------------------------------------------------------
-- The world-map overlay: pickup, destination and the route, for your active ride(s)
---------------------------------------------------------------------------

local child -- WorldMapFrame.ScrollContainer.Child, found once Blizzard_WorldMap has loaded
local layer -- our frame on it, for the markers and lines
local markerPool, linePool = {}, {}
local usedMarkers, usedLines = 0, 0
local previewReq -- a request shown by HH.ShowOnMap, until a ride starts or the map closes

local MARKER_TEXTURE = {
    dot = HH.MEDIA .. "circle",
    square = HH.MEDIA .. "square",
    star = HH.MEDIA .. "star",
}

local function getChild()
    if not child and WorldMapFrame and WorldMapFrame.ScrollContainer then
        child = WorldMapFrame.ScrollContainer.Child
    end
    return child
end

-- OpenMap's functions while the world map shows its stitched picture, else nil.
local function openMap()
    local api = _G.OpenMapAPI
    return api and api.IsStitched and api.IsStitched() and api or nil
end

local OVER_ART = 20 -- levels from OpenMap's picture to ours: its own icons and Questie's are in between

--- Keeps `frame`, on the world map's canvas, `over` levels above the map, with what's on it one higher. OpenMap's
-- picture covers the canvas up to a level of its own, and anything under that can't be seen.
function HH.RaiseOnMap(frame, over)
    local canvas, api = getChild(), openMap()
    local base = canvas:GetFrameLevel()
    local art = api and api.ArtTopLevel and api.ArtTopLevel()
    if art then
        base = math.max(base, art + OVER_ART)
    end
    if frame:GetFrameLevel() ~= base + over then
        frame:SetFrameLevel(base + over)
        for _, f in ipairs({ frame:GetChildren() }) do
            f:SetFrameLevel(base + over + 1)
        end
    end
end

local function getLayer()
    if not layer then
        layer = CreateFrame("Frame", nil, getChild())
        layer:SetAllPoints()
    end
    return layer
end

local function setMarkerKind(m, kind, color)
    m.icon:SetTexture(MARKER_TEXTURE[kind] or kind)
    m.icon:SetVertexColor(color[1], color[2], color[3])
end

local function createMarker()
    local m = CreateFrame("Frame", nil, getLayer())
    m:SetSize(20, 20)
    m.icon = m:CreateTexture(nil, "ARTWORK")
    m.icon:SetAllPoints(m)
    m:EnableMouse(true)
    m:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.tipTitle then
            GameTooltip:SetText(self.tipTitle)
        end
        for _, line in ipairs(self.tipExtra or {}) do
            GameTooltip:AddLine(line, 1, 1, 1)
        end
        GameTooltip:Show()
    end)
    m:SetScript("OnLeave", GameTooltip.Hide)
    return m
end

local function acquireMarker()
    usedMarkers = usedMarkers + 1
    local m = markerPool[usedMarkers] or createMarker()
    markerPool[usedMarkers] = m
    m:Show()
    return m
end

local function createLine()
    local l = getLayer():CreateLine(nil, "ARTWORK")
    l:SetTexture("Interface\\Buttons\\WHITE8X8")
    l:SetThickness(3)
    return l
end

local function acquireLine()
    usedLines = usedLines + 1
    local l = linePool[usedLines] or createLine()
    linePool[usedLines] = l
    l:Show()
    return l
end

local function releasePool()
    for i = usedMarkers + 1, #markerPool do
        markerPool[i]:Hide()
    end
    for i = usedLines + 1, #linePool do
        linePool[i]:Hide()
    end
end

--- `place` as an x, y on `mapID` (0..1), or nil when it isn't on that map at all.
local function toMap(place, mapID)
    if not (place and place.map) then
        return nil
    end
    local x, y = place.x, place.y
    if place.map ~= mapID then
        local continent, wx, wy = HH.World(place)
        if not (continent and CreateVector2D) then
            return nil
        end
        local ok, uiMapID, pos = pcall(C_Map.GetMapPosFromWorldPos, continent, CreateVector2D(wx, wy), mapID)
        if not ok or HH.Readable(uiMapID) ~= mapID then
            return nil
        end
        x, y = HH.XY(pos) -- a Vector2D, or on Forever possibly a plain { x, y }
    end
    if type(x) ~= "number" or type(y) ~= "number" or x < 0 or x > 1 or y < 0 or y > 1 then
        return nil
    end
    return x, y
end

HH.OnMap = toMap

--- `place` on the world map's canvas while it shows `mapID`. The same as HH.OnMap, but OpenMap's picture goes on past
-- the edges of the map underneath, so there x and y can be under 0 or over 1.
local function onWorldMap(place, mapID)
    local api = place and place.map and openMap()
    if api and api.WorldFromMap and api.MapFromWorld then
        local u, v = api.WorldFromMap(place.map, place.x, place.y)
        if u then
            local x, y = api.MapFromWorld(mapID, u, v)
            if x then
                return x, y
            end
        end
    end
    return toMap(place, mapID)
end

HH.OnWorldMap = onWorldMap

--- The active rides to draw: yours as driver or rider, and in developer mode the test driver's.
local function activeRides()
    local out = {}
    if HH.state then
        local ride = HH.Ride(HH.state)
        if ride then
            out[#out + 1] = ride
        end
    end
    if HH.test then
        local ride = HH.Ride(HH.test)
        if ride then
            out[#out + 1] = ride
        end
    end
    return out
end

overlayRedraw = function()
    local host = getChild()
    if not (host and WorldMapFrame and WorldMapFrame:IsShown()) then
        releasePool()
        return
    end
    local mapID = WorldMapFrame:GetMapID()
    local w, h = host:GetSize()
    if not (mapID and w and h and w > 0 and h > 0) then
        releasePool()
        return
    end
    HH.RaiseOnMap(getLayer(), 1)
    usedMarkers, usedLines = 0, 0
    local accent = W.Theme().accent or { 1, 0.82, 0 }

    local function anchor(x, y)
        return x * w, -(y * h)
    end

    local function marker(place, kind, extra)
        local x, y = onWorldMap(place, mapID)
        if not x then
            return
        end
        local m = acquireMarker()
        m:ClearAllPoints()
        m:SetPoint("CENTER", host, "TOPLEFT", anchor(x, y))
        setMarkerKind(m, kind, accent)
        m.tipTitle, m.tipExtra = place.text, extra
    end

    local function route(a, b)
        a, b = a or HH.Here(), b or HH.Here()
        local ax, ay = onWorldMap(a, mapID)
        local bx, by = onWorldMap(b, mapID)
        if not (ax and bx) then
            return
        end
        local l = acquireLine()
        local apx, apy = anchor(ax, ay)
        local bpx, bpy = anchor(bx, by)
        l:ClearAllPoints()
        l:SetStartPoint("TOPLEFT", host, apx, apy)
        l:SetEndPoint("TOPLEFT", host, bpx, bpy)
        l:SetVertexColor(accent[1], accent[2], accent[3])
    end

    local rides = activeRides()
    if #rides > 0 then
        previewReq = nil
        for _, ride in ipairs(rides) do
            marker(ride.from, "dot")
            marker(ride.to, "square")
            route(ride.from, ride.to)
            if ride.role == "driver" and not HH.Polestar() then
                local goal = HH.Goal(ride)
                if goal then
                    route(nil, goal)
                end
            elseif ride.role == "rider" and ride.state == "assigned" and ride.driverAt then
                local extra = { "Your " .. ns.Services.WHO[ride.service] }
                local left = ride.eta and HH.Now and math.max(0, ride.eta - (HH.Now() - (ride.etaAt or 0)))
                if left then
                    extra[#extra + 1] = "ETA " .. HH.Duration(left)
                end
                marker(ride.driverAt, "star", extra)
                route(ride.driverAt, ride.from)
            end
        end
    elseif trip then
        marker(trip.dest, "square")
        if not HH.Polestar() then
            route(nil, currentGoal)
        end
    elseif previewReq then
        marker(previewReq.from, "dot")
        marker(previewReq.to, "square")
        route(previewReq.from, previewReq.to)
    end

    releasePool()
end

local mapHooked = false
local function setupMap()
    if mapHooked or not (WorldMapFrame and WorldMapFrame.ScrollContainer) then
        return
    end
    mapHooked = true
    hooksecurefunc(WorldMapFrame, "OnMapChanged", overlayRedraw)
    WorldMapFrame:HookScript("OnShow", function()
        overlayRedraw()
        C_Timer.After(0, overlayRedraw) -- again once OpenMap has put its picture up
    end)
    WorldMapFrame:HookScript("OnHide", function()
        previewReq = nil
    end)
    overlayRedraw()
end

---------------------------------------------------------------------------
-- The window's and Card's entry points
---------------------------------------------------------------------------

--- Refreshes the goal (and its arrow) and the world-map overlay; `force` points at the goal again even
-- when it hasn't changed (the card's Guide me).
function HH.UpdateNav(force)
    refreshGoal(force)
end

--- Opens the world map on `req.from.map` and overlays its pickup, destination and route as a preview, until a
-- ride starts or the map is closed.
function HH.ShowOnMap(req)
    if not (req and req.from and req.from.map) then
        return
    end
    previewReq = req
    if C_Map.OpenWorldMap and not InCombatLockdown() then
        C_Map.OpenWorldMap(req.from.map)
    elseif WorldMapFrame then
        ShowUIPanel(WorldMapFrame)
        if WorldMapFrame.SetMapID then
            WorldMapFrame:SetMapID(req.from.map)
        end
    end
    setupMap()
    overlayRedraw()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name ~= "Blizzard_WorldMap" then
        return
    end
    setupMap()
    if event == "PLAYER_LOGIN" then
        HH.UpdateNav()
        C_Timer.NewTicker(2, function() -- the next stop comes up as you travel
            if trip then
                refreshGoal()
            end
        end)
    end
end)

HH.On("Theme", function()
    if arrowFrame then
        arrowFrame:Hide()
        arrowFrame = arrow()
        arrowFrame:Settle()
        updateArrowShown()
    end
    overlayRedraw()
end)

HH.On("Changed", function()
    refreshGoal()
end)
