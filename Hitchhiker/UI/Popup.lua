-- Hitchhiker/UI/Popup.lua
-- The driver's request: while you're on duty, each new ride, portal, summon or order you could do pops up with the
-- fare, the rider, the route and a 30-second countdown, with a sound and a taskbar flash (Drive tab settings). With a
-- rider already, accepting puts the new one next in your line.
-- One at a time; a request taken by someone else or called off while it's up closes it. Declined ones and ones
-- left to run out don't come back.
--
-- In developer mode every request pops up, filters or not, and so do your own, for the test driver to take.

local _, ns = ...
local HH, W = ns.HH, ns.W
local R, S = ns.Rides, ns.Services

local WIDTH = 340
local TIMEOUT = 30

local frame
local queue, declined, showing = {}, {}, nil -- showing: the request up now

local function wanted(req)
    local seat = HH.SeatFor(req)
    if not seat or seat.open[req.id] ~= req or declined[req.id] or not R.Room(seat) then
        return false
    end
    if req.own or HH.Debug() then
        return true -- developer mode: everything, your own included
    end
    return HH.db.settings.driving and HH.Visible(req)
end

local showNext

local function close(answer)
    if not showing then
        return
    end
    local req = showing
    showing = nil
    frame:Hide()
    if answer then
        W.Result(HH.Offer(req.id, HH.SeatFor(req)))
    else
        declined[req.id] = true
    end
    C_Timer.After(0.2, showNext)
end

local function create()
    local th = W.Theme()
    frame = W.Panel("HitchhikerRequest", UIParent, "card")
    frame:SetSize(WIDTH, th.flat and 262 or 236)
    frame:SetFrameStrata("DIALOG")
    frame:SetPoint("TOP", 0, -120)
    frame:Hide()
    W.Movable(frame, "requestPoint")
    W.Place(frame, "requestPoint", { "TOP", UIParent, "TOP", 0, -120 })
    if _G.SideQuestPlane and type(_G.SideQuestPlane.RegisterMover) == "function" then
        frame.planeMover = _G.SideQuestPlane.RegisterMover("HitchhikerRequest", "Hitchhiker ride request", frame, {
            visibleOnly = true,
            flowOrder = 92,
            defaultPosition = function()
                W.Place(frame, "requestPoint", { "TOP", UIParent, "TOP", 0, -120 })
            end,
        })
    end

    frame.icon = W.Glyph(frame, "ride", 20, th.text)
    frame.icon:SetPoint("TOPLEFT", 16, -15)
    frame.kind = W.Label(frame, "body")
    frame.kind:SetPoint("LEFT", frame.icon, "RIGHT", 8, 0)

    frame.fare = W.Label(frame, "big")
    frame.fare:SetPoint("TOPLEFT", 16, -46)
    frame.sub = W.Label(frame, "muted")
    frame.sub:SetPoint("TOPLEFT", frame.fare, "BOTTOMLEFT", 0, -6)
    frame.sub:SetWidth(WIDTH - 32)

    frame.route = W.Route(frame, WIDTH - 32)
    frame.route:SetPoint("TOPLEFT", 16, th.flat and -116 or -106)

    -- Countdown: a bar that drains over TIMEOUT seconds.
    local bar = CreateFrame("StatusBar", nil, frame)
    bar:SetPoint("TOPLEFT", 16, th.flat and -176 or -164)
    bar:SetPoint("RIGHT", -16, 0)
    bar:SetHeight(4)
    bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    local c = th.flat and th.accent or { 1, 0.82, 0 }
    bar:SetStatusBarColor(c[1], c[2], c[3])
    local back = bar:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    local bc = th.flat and th.divider or { 0.2, 0.2, 0.2 }
    back:SetColorTexture(bc[1], bc[2], bc[3], 1)
    bar:SetMinMaxValues(0, TIMEOUT)
    frame.bar = bar

    if th.flat then
        local accept = W.Button(frame, "Accept", WIDTH - 32, function()
            close(true)
        end, "go")
        accept:SetHeight(48)
        accept:SetPoint("BOTTOMLEFT", 16, 16)
        frame.accept = accept
        local decline = CreateFrame("Button", nil, frame)
        decline:SetSize(30, 30)
        decline:SetPoint("TOPRIGHT", -12, -10)
        W.Fill(decline, th.input, 15, "BACKGROUND", 2)
        local x = W.Label(decline, "heading", "CENTER")
        x:SetPoint("CENTER", 0, 1)
        x:SetText("\195\151")
        decline:SetScript("OnClick", function()
            close(false)
        end)
        local map = W.Button(frame, "Map", 64, function()
            if showing and HH.ShowOnMap then
                HH.ShowOnMap(showing)
            end
        end, "secondary")
        map:SetHeight(30)
        map:SetPoint("RIGHT", decline, "LEFT", -8, 0)
    else
        local accept = W.Button(frame, ACCEPT or "Accept", 140, function()
            close(true)
        end)
        accept:SetPoint("BOTTOMLEFT", 16, 14)
        frame.accept = accept
        local decline = W.Button(frame, DECLINE or "Decline", 140, function()
            close(false)
        end)
        decline:SetPoint("BOTTOMRIGHT", -16, 14)
        local map = W.Button(frame, "Map", 60, function()
            if showing and HH.ShowOnMap then
                HH.ShowOnMap(showing)
            end
        end)
        map:SetPoint("TOPRIGHT", -14, -14)
    end

    frame:SetScript("OnUpdate", function(self)
        if not showing then
            return
        end
        local left = TIMEOUT - (GetTime() - self.shownAt)
        self.bar:SetValue(math.max(0, left))
        if left <= 0 then
            close(false)
        end
    end)
end

local KIND = { ride = "Ride", portal = "Portal", summon = "Summon", food = "Food and water" }

local function fill(req)
    local kind = KIND[req.service]
    frame.kind:SetText(req.own and kind .. " (your test)" or kind)
    local tint = W.Theme()[req.service]
    frame.icon:SetTexture(HH.MEDIA .. req.service)
    frame.icon:SetVertexColor(tint[1], tint[2], tint[3])
    frame.fare:SetText(HH.Money(req.fare))
    local parts = { HH.Display(req.sender) }
    if req.level and req.level > 0 then
        parts[#parts + 1] = "level " .. req.level
    end
    if req.faction ~= HH.Faction() then
        parts[#parts + 1] = W.Color("negative", req.faction == "A" and "Alliance" or "Horde")
    end
    local rep = HH.Reputation(req.sender)
    parts[#parts + 1] = rep or "new to you"
    if req.filtered then
        parts[#parts + 1] = W.Color("negative", "hidden for you: " .. req.filtered)
    end
    frame.sub:SetText(table.concat(parts, "  \194\183  "))
    -- Pickup: how far and how long for you to get there (a Warlock doesn't). Destination: how long the trip is, or what
    -- it takes you.
    local away, note
    if req.service == "ride" then
        local trip = HH.Yards(req.from, req.to)
        away, note = HH.Away(req.from), trip and ("%d yd trip"):format(trip)
    elseif req.service == "food" then
        away = HH.Away(req.from)
    else
        away = req.service == "portal" and HH.Away(req.from) or nil
        note = S.Can(req.service) and S.Supplies(req.service)
        note = note and ("you have %d %s"):format(note, S.SupplyName(req.service, note))
    end
    frame.route:SetRoute(req.from.text .. (away and ("  \194\183  " .. away) or ""),
        (req.order and S.OrderText(req.order) or req.to.text) .. (note and ("  \194\183  " .. note) or ""))
    local ahead = R.Ahead(HH.SeatFor(req))
    frame.accept:SetText(ahead > 0 and ("Accept, after %s"):format(ahead == 1 and "this one" or "the others")
        or ACCEPT or "Accept")
end

showNext = function()
    if showing or not frame then
        return
    end
    while queue[1] do
        local req = table.remove(queue, 1)
        if wanted(req) then
            showing = req
            fill(req)
            frame.shownAt = GetTime()
            frame.bar:SetValue(TIMEOUT)
            frame:Show()
            W.Ping()
            return
        end
    end
end

HH.On("Ride", function(name, data)
    if name == "request" then
        queue[#queue + 1] = data
        showNext()
    elseif name == "requestGone" and showing == data then
        showing = nil
        frame:Hide()
        showNext()
    end
end)

--- Turning driving off or taking a ride closes the popup.
HH.On("Changed", function()
    if showing and not wanted(showing) then
        showing = nil
        frame:Hide()
    end
end)

-- Someone in chat wants what you sell while you're on duty: a line and a sound, no popup, since there's nothing to
-- accept.
local BUYER_GAP = 20 -- seconds between two of those
local buyerAt = 0
HH.On("Buyer", function(p)
    if not HH.db.settings.driving or GetTime() - buyerAt < BUYER_GAP then
        return
    end
    for _, buyer in ipairs(ns.Elsewhere.Buyers()) do
        if buyer == p then
            buyerAt = GetTime()
            HH.Print(("%s in %s: \"%s\". Whisper them from the Drive tab."):format(HH.Display(p.key), p.source, p.line))
            W.Ping()
            return
        end
    end
end)

function HH.ShowWaitingRequests()
    for _, req in ipairs(HH.OpenRequests()) do
        queue[#queue + 1] = req
    end
    showNext()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", create)
