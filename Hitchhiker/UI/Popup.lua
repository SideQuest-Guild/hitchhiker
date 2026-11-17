-- Hitchhiker/UI/Popup.lua
-- The driver's ride request: while you're driving and free, each new request that passes your filters pops up with
-- the fare, the rider, the route and a 30-second countdown, with a sound and a taskbar flash (Drive tab settings).
-- One at a time; a request taken by someone else or called off while it's up closes it. Declined ones and ones
-- left to run out don't come back.
--
-- In developer mode every request pops up, filters or not, and so do your own, for the test driver to take.

local _, ns = ...
local HH, W = ns.HH, ns.W

local WIDTH = 340
local TIMEOUT = 30

local frame
local queue, declined, showing = {}, {}, nil -- showing: the request up now

local function wanted(req)
    local seat = HH.SeatFor(req)
    if not seat or seat.open[req.id] ~= req or declined[req.id] or HH.Ride(seat) then
        return false
    end
    if req.own or HH.Debug() then
        return true -- developer mode: everything, your own included
    end
    return HH.db.settings.driving and not HH.Ride()
        and ns.Rides.Visible(req, HH.db.settings, HH.Faction(), HH.db.blocked)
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

    frame.kind = W.Label(frame, "small")
    frame.kind:SetPoint("TOPLEFT", 18, -18)
    if th.flat then
        local chip = CreateFrame("Frame", nil, frame)
        chip:SetPoint("TOPLEFT", 12, -12)
        chip:SetSize(96, 24)
        W.Fill(chip, th.input, 12, "BACKGROUND", 2)
        frame.kind:ClearAllPoints()
        frame.kind:SetPoint("CENTER", chip, "CENTER")
        frame.chip = chip
    end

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

local function fill(req)
    frame.kind:SetText(req.own and "Your request (test)" or "Hitchhiker")
    if frame.chip then
        frame.chip:SetWidth(frame.kind:GetStringWidth() + 24)
    end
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
    -- Pickup: how far and how long for you to get there. Destination: how long the trip is.
    local away = HH.Away(req.from)
    local trip = HH.Yards(req.from, req.to)
    frame.route:SetRoute((req.from.text or "?") .. (away and ("  \194\183  " .. away) or ""),
        (req.to.text or "?") .. (trip and ("  \194\183  %d yd trip"):format(trip) or ""))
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
            if HH.db.settings.sound then
                PlaySound(SOUNDKIT and SOUNDKIT.READY_CHECK or 8960)
                if FlashClientIcon then
                    FlashClientIcon()
                end
            end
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

function HH.ShowWaitingRequests()
    for _, req in ipairs(HH.OpenRequests()) do
        queue[#queue + 1] = req
    end
    showNext()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", create)
