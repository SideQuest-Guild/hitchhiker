-- Hitchhiker/UI/Card.lua
-- The ride card: a small panel that stays up for the whole ride, for rider and driver: a headline, what's going on,
-- who you're riding with, the route, and the next buttons. Drag it anywhere.
--
-- Follow is a secure button running "/follow party1" (the driver's party slot): the game only follows from a key
-- press or click, and only lets addons change such a button out of combat, so it updates after a fight. It shows
-- only while you're a rider with a driver in your group.
--
-- The Follow button is never anchored to the card. A frame a secure button hangs off becomes protected itself, and
-- then showing, hiding or resizing the card in a fight is blocked (ADDON_ACTION_BLOCKED). So the button sits on
-- UIParent at the card's spot, placed again out of combat whenever the card changes or is dragged.
--
-- In developer mode a second card, for the test driver seat (Comm.lua), sits beside yours.

local _, ns = ...
local HH, W = ns.HH, ns.W

local WIDTH = 340
local cards = {}
local follow -- the secure Follow button, on your own card

local function partnerName(ride)
    return ride.partner and HH.Display(ride.partner) or "your driver"
end

StaticPopupDialogs.HITCHHIKER_CONFIRM = {
    text = "%s",
    button1 = YES or "Yes",
    button2 = NO or "No",
    timeout = 0,
    hideOnEscape = true,
    OnAccept = function(_, fn)
        fn()
    end,
}

local function confirm(text, fn)
    StaticPopup_Show("HITCHHIKER_CONFIRM", text, nil, fn)
end

-- Guide me: the arrow (Polestar's or ours, UI/Nav.lua) back on `p`, and the game's own waypoint on it.
local function guide(p)
    if not (p and p.map) then
        HH.Print(("There's no map spot for %s; ask in whispers."):format(p and p.text or "that place"))
        return
    end
    if HH.db.settings.navigate and HH.UpdateNav then
        HH.UpdateNav(true)
    end
    HH.Guide(p)
end

-- The buttons, by name: { label, kind, run(seat, ride) }.
local ACTIONS = {
    cancel = { "Cancel", "danger", function(seat, ride)
        if ride.partner then
            confirm(("Cancel your ride with %s?"):format(HH.Display(ride.partner)), function()
                W.Result(HH.Cancel(seat))
            end)
        else
            W.Result(HH.Cancel(seat))
        end
    end },
    finish = { "Finish", "primary", function(seat, ride)
        if (ride.paid or 0) < (ride.fare or 0) then
            local who = ride.role == "rider" and "You've paid" or "You've been paid"
            confirm(("%s %s of the %s fare. Finish anyway?"):format(who, HH.Money(ride.paid), HH.Money(ride.fare)),
                function()
                    W.Result(HH.Finish(seat))
                end)
        else
            W.Result(HH.Finish(seat))
        end
    end },
    pay = { "Pay", "primary", function()
        W.Result(HH.Pay())
    end },
    payEarly = { "Pay now", "secondary", function()
        W.Result(HH.Pay())
    end },
    invite = { "Invite", "secondary", function(_, ride)
        if ride.test then
            HH.Print("Test ride: nobody to invite.")
        elseif ride.partner then
            C_PartyInfo.InviteUnit(ride.partner)
        end
    end },
    whisper = { "Whisper", "secondary", function(_, ride)
        if ride.partner and not ride.test and ChatFrameUtil and ChatFrameUtil.SendTell then
            ChatFrameUtil.SendTell(ride.partner)
        end
    end },
    toPickup = { "Guide me", "secondary", function(_, ride)
        guide(ride.from)
    end },
    toDestination = { "Guide me", "secondary", function(_, ride)
        guide(ride.to)
    end },
    arrived = { "I'm here", "primary", function(seat)
        W.Result(HH.Advance("arrived", seat))
    end },
    riding = { "Rider aboard", "primary", function(seat)
        W.Result(HH.Advance("riding", seat))
    end },
    dropped = { "Dropped off", "primary", function(seat)
        W.Result(HH.Advance("dropped", seat))
    end },
}

-- "in 3 min" from what the driver last said (seconds as of ride.etaAt), or nil when they haven't.
local function etaLeft(ride)
    if not (ride.eta and ride.etaAt) then
        return nil
    end
    local left = ride.eta - (HH.Now() - ride.etaAt)
    return left > 15 and ("in " .. HH.Duration(left)) or "any moment"
end

-- Headline, the longer line, and the buttons, by seat and step.
local function layout(ride)
    local who, to, from = partnerName(ride), ride.to.text, ride.from.text
    if ride.role == "rider" then
        if ride.state == "searching" then
            local left = HH.Ago(ns.Rides.SEARCH_FOR - (GetServerTime() - ride.created))
            return "Finding your driver", ("Asking drivers for a ride to %s. %s left."):format(to, left),
                { "cancel" }
        elseif ride.state == "assigned" then
            local eta = etaLeft(ride)
            local yards = ride.driverAt and HH.Yards(ride.driverAt, ride.from)
            return eta and ("Your driver arrives " .. eta) or "Your driver is on the way",
                ("%s is %scoming to %s. They'll invite you to a group."):format(who,
                    yards and (yards .. " yd away, ") or "", from),
                { "whisper", "payEarly", "cancel" }
        elseif ride.state == "arrived" then
            return "Your driver is here", "Get on their mount, or press Follow.", { "whisper", "payEarly", "cancel" }
        elseif ride.state == "riding" then
            local eta = etaLeft(ride)
            return eta and ("Arriving " .. eta) or "On your way", ("Heading to %s with %s."):format(to, who),
                { "whisper", "payEarly", "cancel" }
        end
        return "You've arrived", ("Pay %s the %s fare. A tip is welcome."):format(who, HH.Money(ride.fare)),
            { "pay", "finish" }
    end
    if ride.state == "offered" then
        return "Waiting for the rider", ("Waiting for %s to confirm..."):format(who), { "cancel" }
    elseif ride.state == "assigned" then
        local away = HH.Away(ride.from)
        return "Pick up " .. who, ("Head to %s%s."):format(from, away and (": " .. away) or ""),
            { "invite", "toPickup", "arrived", "cancel" }
    elseif ride.state == "arrived" then
        return "Waiting for " .. who, "They get on your mount or follow you.", { "invite", "whisper", "riding",
            "cancel" }
    elseif ride.state == "riding" then
        local away = HH.Away(ride.to)
        return "Drive to the destination", ("Take %s to %s%s."):format(who, to, away and (": " .. away) or ""),
            { "toDestination", "whisper", "dropped", "cancel" }
    end
    return "Collect the fare", ("%s has paid %s of %s."):format(who, HH.Money(ride.paid), HH.Money(ride.fare)),
        { "whisper", "finish" }
end

local function wantsFollow(card, ride)
    return card.isMain and ride and not ride.test and ride.role == "rider" and (ride.state == "assigned"
        or ride.state == "arrived" or ride.state == "riding") and HH.PartyUnit(ride.partner) or nil
end

-- The Follow button can only change out of combat; after a fight the next update catches up. It goes where the
-- card keeps a row for it, by screen position (see the top of the file for why it isn't anchored to the card).
local function updateFollow(card, ride)
    if not follow or InCombatLockdown() then
        return
    end
    local unit = card:IsShown() and wantsFollow(card, ride) or nil
    local left, bottom = card:GetLeft(), card:GetBottom()
    if unit and left and bottom then
        local scale = card:GetEffectiveScale() / follow:GetEffectiveScale()
        follow:ClearAllPoints()
        follow:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * scale + 16,
            bottom * scale + 14 + card.buttonHeight + 8)
    else
        unit = nil -- the card isn't laid out yet: no spot to put the button
    end
    follow:SetAttribute("macrotext", unit and ("/follow " .. unit) or nil)
    follow:SetShown(unit ~= nil)
end

local function update(card)
    local seat = card.seat()
    local ride = seat and HH.Ride(seat)
    card:SetShown(ride ~= nil)
    if ride then
        local headline, line, actions = layout(ride)
        card.headline:SetText(headline)
        card.fare:SetText(HH.Money(ride.fare))
        card.line:SetText(line)
        local partner = ""
        if ride.partner then
            local rep = (not ride.test or ride.sample) and HH.Reputation(ride.partner)
            partner = W.Color("title", partnerName(ride)) .. (rep and ("  \194\183  " .. rep) or "")
                .. ((ride.paid or 0) > 0 and ("  \194\183  paid " .. HH.Money(ride.paid)) or "")
        end
        card.partner:SetText(partner)
        card.route:SetRoute(ride.from.text, ride.to.text)

        local shown = {}
        for _, name in ipairs(actions) do
            shown[#shown + 1] = ACTIONS[name]
        end
        local gap = 6
        local width = (WIDTH - 32 - gap * (#shown - 1)) / math.max(1, #shown)
        for i, b in ipairs(card.buttons) do
            local action = shown[i]
            b:SetShown(action ~= nil)
            if action then
                b:SetText(action[1])
                b:SetWidth(width)
                b:ClearAllPoints()
                b:SetPoint("BOTTOMLEFT", 16 + (i - 1) * (width + gap), 14)
                b.run = action[3]
                if b.style then
                    b.style = W.Theme()[action[2]]
                    b.fill:SetColor(b.style.bg)
                    b.label:SetTextColor(b.style.fg[1], b.style.fg[2], b.style.fg[3])
                end
            end
        end

        local followRow = wantsFollow(card, ride) and (card.buttonHeight + 8) or 0
        local top = 16 + card.headline:GetStringHeight() + 6 + card.line:GetStringHeight()
        local mid = (partner ~= "" and (10 + card.partner:GetStringHeight()) or 0) + 12 + card.route:GetHeight()
        card:SetHeight(top + mid + 14 + followRow + card.buttonHeight + 14)
    end
    if card.isMain then
        updateFollow(card, ride)
    end
end

local function updateAll()
    for _, card in ipairs(cards) do
        update(card)
    end
end
HH.UpdateCard = updateAll

local function create(isMain)
    local th = W.Theme()
    local name = isMain and "HitchhikerCard" or "HitchhikerTestCard"
    local key = isMain and "cardPoint" or "testCardPoint"
    local card = W.Panel(name, UIParent, "card")
    card.isMain = isMain
    card.seat = isMain and function()
        return HH.state
    end or function()
        return HH.test
    end
    card:SetSize(WIDTH, 160)
    card:SetFrameStrata("MEDIUM")
    card:Hide()
    W.Place(card, key, isMain and { "TOPLEFT", UIParent, "TOPLEFT", 80, -80 }
        or { "TOPLEFT", UIParent, "TOPLEFT", 80 + WIDTH + 16, -80 })
    W.Movable(card, key)
    card.dragLocked = InCombatLockdown -- the Follow button can't follow it in a fight
    card:HookScript("OnDragStart", function()
        if follow and card.isMain and not InCombatLockdown() then
            follow:Hide() -- back in place when the drag ends
        end
    end)
    card:HookScript("OnDragStop", function()
        if card.isMain then
            local seat = card.seat()
            updateFollow(card, seat and HH.Ride(seat))
        end
    end)
    card.buttonHeight = th.flat and 32 or 22

    card.headline = W.Label(card, "heading")
    card.headline:SetPoint("TOPLEFT", 16, -16)
    card.headline:SetPoint("RIGHT", -90, 0)
    card.fare = W.Label(card, "heading", "RIGHT")
    card.fare:SetPoint("TOPRIGHT", -16, -16)
    card.line = W.Label(card, "small")
    card.line:SetPoint("TOPLEFT", card.headline, "BOTTOMLEFT", 0, -6)
    card.line:SetWidth(WIDTH - 32)
    card.line:SetWordWrap(true)
    card.partner = W.Label(card, "small")
    card.partner:SetPoint("TOPLEFT", card.line, "BOTTOMLEFT", 0, -10)
    card.partner:SetWidth(WIDTH - 32)
    card.route = W.Route(card, WIDTH - 32)
    card.route:SetPoint("TOPLEFT", card.partner, "BOTTOMLEFT", 0, -12)
    if not isMain then
        local tag = W.Label(card, "muted", "RIGHT")
        tag:SetPoint("BOTTOMRIGHT", card, "TOPRIGHT", -6, 4)
        tag:SetText("Test driver (developer mode)")
    end

    card.buttons = {}
    for i = 1, 4 do
        local b = W.Button(card, "", 72, function(self)
            local seat = card.seat()
            local ride = seat and HH.Ride(seat)
            if self.run and ride then
                self.run(seat, ride)
            end
        end)
        card.buttons[i] = b
    end

    if isMain then
        follow = CreateFrame("Button", "HitchhikerFollowButton", UIParent,
            th.flat and "SecureActionButtonTemplate" or "SecureActionButtonTemplate,UIPanelButtonTemplate")
        follow:SetSize(WIDTH - 32, card.buttonHeight)
        follow:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0) -- placed for real by updateFollow
        if th.flat then
            W.FlatButton(follow, "primary")
        end
        follow:SetText("Follow your driver")
        follow:SetFrameStrata("MEDIUM")
        follow:SetFrameLevel(card:GetFrameLevel() + 5)
        follow:RegisterForClicks("LeftButtonUp")
        follow:SetAttribute("useOnKeyDown", false)
        follow:SetAttribute("type", "macro")
        follow:Hide()
    end

    -- Once a second: the search countdown, the time until the driver's there, the yards left.
    local elapsed = 0
    card:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed >= 1 then
            elapsed = 0
            local seat = card.seat()
            local ride = seat and HH.Ride(seat)
            if ride then
                local headline, line = layout(ride)
                card.headline:SetText(headline)
                card.line:SetText(line)
            end
        end
    end)
    cards[#cards + 1] = card
end

HH.On("Changed", updateAll)

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        create(true)
        create(false)
    end
    updateAll()
end)
