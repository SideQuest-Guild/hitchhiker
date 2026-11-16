-- Hitchhiker/UI/Card.lua
-- The ride card: a small panel that stays up for the whole ride, for rider and driver, with what's happening and
-- the next buttons. Drag it anywhere.
--
-- Follow is a secure button running "/follow party1" (the driver's party slot): the game only follows from a key
-- press or click, and only lets addons change such a button out of combat, so it updates after a fight.

local _, ns = ...
local HH, W = ns.HH, ns.W

local WIDTH = 320
local card, follow
local buttons = {}

local function partnerName(ride)
    return ride.partner and HH.Display(ride.partner) or "your driver"
end

local function confirm(text, fn)
    StaticPopup_Show("HITCHHIKER_CONFIRM", text, nil, fn)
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

local function cancel()
    local ride = HH.Ride()
    if ride and ride.partner then
        confirm(("Cancel your ride with %s?"):format(HH.Display(ride.partner)), function()
            W.Result(HH.Cancel())
        end)
    else
        W.Result(HH.Cancel())
    end
end

local function finish()
    local ride = HH.Ride()
    if ride and (ride.paid or 0) < (ride.fare or 0) then
        local who = ride.role == "rider" and "You've paid" or "You've been paid"
        confirm(("%s %s of the %s fare. Finish anyway?"):format(who, HH.Money(ride.paid), HH.Money(ride.fare)),
            function()
                W.Result(HH.Finish())
            end)
    else
        W.Result(HH.Finish())
    end
end

local function guide(p)
    if not HH.Guide(p) then
        HH.Print(("There's no map spot for %s; ask in whispers."):format(p and p.text or "that place"))
    end
end

local ACTIONS = {
    cancel = { "Cancel", cancel },
    finish = { "Finish", finish },
    pay = { "Pay", function()
        W.Result(HH.Pay())
    end },
    invite = { "Invite", function()
        local ride = HH.Ride()
        if ride and ride.partner then
            C_PartyInfo.InviteUnit(ride.partner)
        end
    end },
    whisper = { "Whisper", function()
        local ride = HH.Ride()
        if ride and ride.partner and ChatFrameUtil and ChatFrameUtil.SendTell then
            ChatFrameUtil.SendTell(ride.partner)
        end
    end },
    toPickup = { "Guide me", function()
        local ride = HH.Ride()
        guide(ride and ride.from)
    end },
    toDestination = { "Guide me", function()
        local ride = HH.Ride()
        guide(ride and ride.to)
    end },
    arrived = { "I'm here", function()
        W.Result(HH.Advance("arrived"))
    end },
    riding = { "Rider aboard", function()
        W.Result(HH.Advance("riding"))
    end },
    dropped = { "Dropped off", function()
        W.Result(HH.Advance("dropped"))
    end },
}

-- What the card says and which buttons it shows, by seat and step.
local function layout(ride)
    local who, to, from = partnerName(ride), ride.to.text, ride.from.text
    if ride.role == "rider" then
        if ride.state == "searching" then
            return ("Looking for a driver to %s (%s left)."):format(to,
                HH.Ago(ns.Rides.SEARCH_FOR - (GetServerTime() - ride.created))), { "cancel" }
        elseif ride.state == "assigned" then
            return ("%s is coming to pick you up. Stay near %s."):format(who, from), { "whisper", "pay", "cancel" }
        elseif ride.state == "arrived" then
            return ("%s is at your pickup. Get on their mount, or press Follow."):format(who),
                { "whisper", "pay", "cancel" }
        elseif ride.state == "riding" then
            return ("On the way to %s with %s."):format(to, who), { "whisper", "pay", "cancel" }
        end
        return ("You're at %s. Pay %s %s (a tip is welcome)."):format(to, who, HH.Money(ride.fare)),
            { "pay", "finish" }
    end
    if ride.state == "offered" then
        return ("Waiting for %s to confirm..."):format(who), { "cancel" }
    elseif ride.state == "assigned" then
        return ("Pick up %s at %s."):format(who, from), { "invite", "toPickup", "arrived", "cancel" }
    elseif ride.state == "arrived" then
        return ("Waiting for %s to get on or follow you."):format(who), { "invite", "whisper", "riding", "cancel" }
    elseif ride.state == "riding" then
        return ("Take %s to %s."):format(who, to), { "toDestination", "whisper", "dropped", "cancel" }
    end
    return ("Waiting for %s to pay: %s of %s."):format(who, HH.Money(ride.paid), HH.Money(ride.fare)),
        { "whisper", "finish" }
end

local function wantsFollow(ride)
    return ride and ride.role == "rider" and (ride.state == "assigned" or ride.state == "arrived"
        or ride.state == "riding") and HH.PartyUnit(ride.partner) or nil
end

-- The Follow button can only change out of combat; after a fight the next update catches up.
local function updateFollow(ride)
    if not follow or InCombatLockdown() then
        return
    end
    local unit = card:IsShown() and wantsFollow(ride)
    follow:SetAttribute("macrotext", unit and ("/follow " .. unit) or nil)
    follow:SetShown(unit ~= nil)
end

local function update()
    if not card then
        return
    end
    local ride = HH.Ride()
    card:SetShown(ride ~= nil)
    if ride then
        local seat = ride.role == "rider" and "Your ride" or "You're driving"
        card.title:SetText(("%s  %s%s|r"):format(seat, W.GREY, HH.Money(ride.fare)))
        local status, actions = layout(ride)
        card.status:SetText(status)
        local rep = ride.partner and HH.Reputation(ride.partner)
        card.rep:SetText(rep and ("You and " .. partnerName(ride) .. ": " .. rep) or "")
        for i, b in ipairs(buttons) do
            local action = ACTIONS[actions[i]]
            b:SetShown(action ~= nil)
            if action then
                b:SetText(action[1])
                b.run = action[2]
            end
        end
        local followRow = wantsFollow(ride) and 26 or 0
        -- 34 above the text, 4 between the lines, 44 for the button row below
        card:SetHeight(34 + card.status:GetStringHeight() + 4 + card.rep:GetStringHeight() + 44 + followRow)
    end
    updateFollow(ride)
end
HH.UpdateCard = update

local function create()
    card = W.Panel("HitchhikerCard")
    card:SetSize(WIDTH, 110)
    card:SetFrameStrata("MEDIUM")
    card:Hide()
    W.Place(card, "cardPoint", { "TOP", UIParent, "TOP", 0, -140 })
    W.Movable(card, "cardPoint")
    card:SetScript("OnDragStart", function()
        if not InCombatLockdown() then -- the Follow button hangs off it, and can't move in a fight
            card:StartMoving()
        end
    end)

    local icon = card:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("TOPLEFT", 10, -9)
    icon:SetTexture(W.ICON)
    card.title = W.Label(card, "GameFontNormal")
    card.title:SetPoint("LEFT", icon, "RIGHT", 6, 0)
    card.status = W.Label(card, "GameFontHighlight")
    card.status:SetPoint("TOPLEFT", 12, -34)
    card.status:SetWidth(WIDTH - 24)
    card.status:SetWordWrap(true)
    card.rep = W.Label(card, "GameFontDisableSmall")
    card.rep:SetPoint("TOPLEFT", card.status, "BOTTOMLEFT", 0, -4)
    card.rep:SetWidth(WIDTH - 24)

    for i = 1, 4 do
        local b = W.Button(card, "", 72, function(self)
            if self.run then
                self.run()
            end
        end)
        b:SetPoint("BOTTOMLEFT", 10 + (i - 1) * 75, 10)
        buttons[i] = b
    end

    follow = CreateFrame("Button", "HitchhikerFollowButton", UIParent,
        "SecureActionButtonTemplate,UIPanelButtonTemplate")
    follow:SetSize(WIDTH - 20, 22)
    follow:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 10, 36)
    follow:SetText("Follow your driver")
    follow:SetFrameStrata("MEDIUM")
    follow:SetFrameLevel(card:GetFrameLevel() + 5)
    follow:RegisterForClicks("LeftButtonUp")
    follow:SetAttribute("useOnKeyDown", false)
    follow:SetAttribute("type", "macro")
    follow:Hide()

    -- Count down the search once a second.
    local elapsed = 0
    card:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed >= 1 then
            elapsed = 0
            local ride = HH.Ride()
            if ride and ride.state == "searching" then
                card.status:SetText((layout(ride)))
            end
        end
    end)
end

HH.On("Changed", update)

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        create()
    end
    update()
end)
