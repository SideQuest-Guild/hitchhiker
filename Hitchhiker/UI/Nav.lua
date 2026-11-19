-- Hitchhiker/UI/Nav.lua
-- Driver navigation: an arrow and world-map lines to the pickup, then the destination (Travel.lua's HH.Goal).
--
-- With Polestar installed, its arrow and route lines do the work: this file only calls Polestar.Nav.API and
-- draws the ride's pickup/destination on the world map (Polestar draws its own route there already, so no
-- player-to-goal line in that case). Without Polestar, a small movable arrow (HitchhikerArrow) points at the
-- goal, and the world-map overlay adds a line from the player to it.
--
-- The rider side gets no arrow (nothing to walk to that moves), only the world-map overlay: the driver's last
-- reported position and a line to the pickup while assigned.

local _, ns = ...
local HH, W = ns.HH, ns.W

local ARROW = HH.MEDIA .. "arrow"
local ESTIMATE_EVERY = 1.5 -- seconds between HH.Estimate calls while the arrow is up

---------------------------------------------------------------------------
-- The goal: what the driver heads to now, and keeping Polestar/the game's waypoint pointed at it
---------------------------------------------------------------------------

local currentGoal, currentLabel -- the place and label HH.Goal last returned
local arrowFrame

local function navOn()
    return HH.db ~= nil and HH.db.settings.navigate == true
end

--- A small movable panel: a rotating arrow, the goal's label and place, distance and ETA.
local function createArrow()
    if arrowFrame then
        return arrowFrame
    end
    local f = W.Panel("HitchhikerArrow", UIParent, "panel")
    f:SetSize(170, 76)
    f:SetFrameStrata("MEDIUM")
    f:Hide()
    W.Place(f, "arrowPoint", { "TOP", UIParent, "TOP", 0, -120 })
    W.Movable(f, "arrowPoint")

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
    end)
    arrowFrame = f
    return f
end

-- Shows or hides the own arrow: only without Polestar (which draws its own), with a goal, and navigate on.
local function updateArrowShown()
    if currentGoal and navOn() and not HH.Polestar() then
        createArrow():Show()
    elseif arrowFrame then
        arrowFrame:Hide()
    end
end

local overlayRedraw -- forward: the world-map overlay, defined below

--- Re-reads the driver's goal; on a change (or when `force`d), points Polestar (or the game's own waypoint) at
-- it. Polestar is another addon: its calls are guarded so an error there never breaks a ride here.
local function refreshGoal(force)
    local ride = HH.NavRide()
    local goal, label
    if ride and navOn() then
        goal, label = HH.Goal(ride)
    end
    local changed = force or (goal ~= currentGoal) or (label ~= currentLabel)
    currentGoal, currentLabel = goal, label
    if changed then
        local api = HH.Polestar()
        if goal and goal.map then
            if api then
                pcall(api.Navigate, HH.POLESTAR_OWNER, goal.map, goal.x, goal.y,
                    (label and (label .. ": ") or "") .. (goal.text or ""))
            else
                HH.Guide(goal)
            end
        elseif api then
            pcall(api.Cancel, HH.POLESTAR_OWNER)
        end
        updateArrowShown()
    end
    if overlayRedraw then
        overlayRedraw()
    end
end

---------------------------------------------------------------------------
-- The world-map overlay: pickup, destination and the route, for your active ride(s)
---------------------------------------------------------------------------

local child -- WorldMapFrame.ScrollContainer.Child, found once Blizzard_WorldMap has loaded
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

local function setMarkerKind(m, kind, color)
    m.icon:SetTexture(MARKER_TEXTURE[kind] or kind)
    m.icon:SetVertexColor(color[1], color[2], color[3])
end

local function createMarker()
    local m = CreateFrame("Frame", nil, getChild())
    m:SetSize(20, 20)
    m:SetFrameLevel(getChild():GetFrameLevel() + 2)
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
    local l = getChild():CreateLine(nil, "ARTWORK")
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
    usedMarkers, usedLines = 0, 0
    local accent = W.Theme().accent or { 1, 0.82, 0 }

    local function anchor(x, y)
        return x * w, -(y * h)
    end

    local function marker(place, kind, extra)
        local x, y = toMap(place, mapID)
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
        local ax, ay = toMap(a, mapID)
        local bx, by = toMap(b, mapID)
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
                local extra = { "Your driver" }
                local left = ride.eta and HH.Now and math.max(0, ride.eta - (HH.Now() - (ride.etaAt or 0)))
                if left then
                    extra[#extra + 1] = "ETA " .. HH.Duration(left)
                end
                marker(ride.driverAt, "star", extra)
                route(ride.driverAt, ride.from)
            end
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
    WorldMapFrame:HookScript("OnShow", overlayRedraw)
    WorldMapFrame:HookScript("OnHide", function()
        previewReq = nil
    end)
    overlayRedraw()
end

---------------------------------------------------------------------------
-- The window's and Card's entry points
---------------------------------------------------------------------------

--- Refreshes the goal (Polestar/the waypoint) and the world-map overlay; `force` points at the goal again even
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
    end
end)

HH.On("Changed", function()
    refreshGoal()
end)
