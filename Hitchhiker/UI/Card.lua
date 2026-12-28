-- Hitchhiker/UI/Card.lua
-- The ride card: a small panel that stays up for the whole ride, for rider and driver: a headline, what's going on,
-- the moving route (Stage.lua), who you're riding with, and the next buttons. Drag it anywhere.
--
-- Two things only the game's own secure buttons may do sit on the card too, one at a time:
--   Follow   a rider being carried: "/follow party1" (the driver's slot).
--   Cast     a Mage or Warlock: the portal, or the ritual on the rider.
--   Conjure  a Mage bringing food and water: what's still missing of the order.
-- They're one secure button running a macro. The game lets addons change it only out of combat, so it updates after
-- a fight.
--
-- Every other next step is an ordinary button in the very same place, as wide as the card, so there's always one big
-- button and it always says what it does. The small ones under it are for everything else.
--
-- The secure button is never anchored to the card. A frame a secure button hangs off becomes protected itself, and
-- then showing, hiding or resizing the card in a fight is blocked (ADDON_ACTION_BLOCKED). So the button sits on
-- UIParent at the card's spot, placed again out of combat whenever the card changes or is dragged.
--
-- In developer mode a second card, for the test driver seat (Comm.lua), sits beside yours.

local _, ns = ...
local HH, W = ns.HH, ns.W
local R, S, Cast, E, D, B = ns.Rides, ns.Services, ns.Cast, ns.Elsewhere, ns.Directory, ns.Booking

local WIDTH, PAD = 360, 16
local cards = {}
local secure -- the secure button, on your own card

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

-- Guide me: the arrow (UI/Nav.lua) back on `p`: as the driver's own goal, or as a trip of yours.
local function guide(p)
    if not (p and p.map) then
        HH.Print(("There's no map spot for %s; ask in whispers."):format(p and p.text or "that place"))
        return
    end
    if HH.NavRide() and HH.db.settings.navigate then
        HH.UpdateNav(true)
    else
        HH.Travel(p)
    end
end

local function advance(state)
    return function(seat)
        W.Result(HH.Advance(state, seat))
    end
end

local function pay()
    W.Result(HH.Pay())
end

-- Someone outside Hitchhiker who sells what your request asks for: the cheapest you haven't asked yet. And their price.
local function seller(ride)
    if ride.test or B.Asking(ride) then
        return nil
    end
    local option = E.Wanted(ride)
    for _, p in ipairs(E.Sellers(option)) do
        if not (ride.tried and ride.tried[p.key]) then
            return E.Seller(option, p.key)
        end
    end
    return nil
end

-- The buttons, by name: { label (or a function of the ride), kind, run(seat, ride) }.
local ACTIONS = {
    cancel = { "Cancel", "danger", function(seat, ride)
        if ride.partner then
            confirm(("Cancel your %s with %s?"):format(ride.order and "order" or ride.service,
                HH.Display(ride.partner)), function()
                if HH.Ride(seat) == ride then -- not the one that came after it while the question was up
                    W.Result(HH.Cancel(seat))
                end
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
                    if HH.Ride(seat) == ride then
                        W.Result(HH.Finish(seat))
                    end
                end)
        else
            W.Result(HH.Finish(seat))
        end
    end },
    pay = { "Pay", "primary", pay },
    payEarly = { "Pay now", "secondary", pay },
    trade = { "Open the trade", "primary", function(seat, ride)
        if ride.test then
            W.Result(HH.Advance("dropped", seat)) -- nothing to trade: handed over, and the other side pays
        else
            pay()
        end
    end },
    seller = { function(ride)
        local p, asks = seller(ride)
        return ("%s %s%s"):format(B.Can(p, asks) and "Book" or "Whisper", HH.Display(p.key),
            asks and " \194\183 " .. HH.Money(asks) or "")
    end, "primary", function(_, ride)
        local p, asks = seller(ride)
        if p and W.Result(B.Buy(p, E.Wanted(ride), asks, ride)) then
            ride.tried = ride.tried or {}
            ride.tried[p.key] = true -- the next press is for the next one
            HH.UpdateCard()
        end
    end },
    another = { "Someone else", "primary", function(_, ride)
        W.Result(B.Next(ride))
    end },
    askChat = { "Ask in chat too", "secondary", function(_, ride)
        E.Post(E.WantLine(ride))
    end },
    invite = { "Invite", "primary", function(_, ride)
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
    toMage = { "Guide me", "secondary", function(_, ride)
        guide(ride.driverAt)
    end },
    arrived = { "I'm here", "primary", advance("arrived") },
    riding = { "Rider aboard", "primary", advance("riding") },
    dropped = { "Dropped off", "primary", advance("dropped") },
    through = { "They're through", "secondary", advance("dropped") },
    accept = { "Step through", "primary", function()
        W.Result(Cast.Accept())
    end },
    landed = { "I'm through", "secondary", function(seat)
        W.Result(HH.Landed(seat))
    end },
    pretend = { "Cast (test)", "primary", function(seat)
        Cast.Pretend(seat)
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

-- Seconds the portal of `ride` stays open, or nil when it isn't.
local function openLeft(ride)
    if ride.service ~= "portal" or ride.state ~= "riding" or not ride.stateAt then
        return nil
    end
    local left = S.OPEN - (HH.Now() - ride.stateAt)
    return left > 0 and left or nil
end

local function helpersText(ride)
    return ("%d of %d helpers"):format(math.min(ride.helpers or 0, S.HELPERS), S.HELPERS)
end

---------------------------------------------------------------------------
-- What the card says: a headline, the longer line, and the buttons, by service, seat and step
---------------------------------------------------------------------------

local rider, driver = {}, {}

-- Your driver has others first: how long that takes is theirs to say, so only how many.
local function inLine(ride, who)
    local eta = etaLeft(ride)
    return ride.ahead == 1 and "You're next" or ("%d riders before you"):format(ride.ahead),
        ("%s is with someone else first, then it's %s%s. You can leave the line any time."):format(who,
            ride.ahead == 1 and "you" or "your turn after them", eta and ", " .. eta or ""), { "whisper", "cancel" }
end

function rider.food(ride, who, from)
    if ride.state == "assigned" then
        local eta = etaLeft(ride)
        return eta and ("Your order arrives " .. eta) or "Your order is on the way",
            ("%s is bringing %s to %s."):format(who, S.OrderText(ride.order), from), { "whisper", "toMage", "cancel" }
    end
    return "Your order is here", ("Trade with %s: check it's all there, and pay %s."):format(who,
        HH.Money(HH.Owed(ride))), { "pay", "whisper", "cancel" }
end

function rider.ride(ride, who, from, to)
    if ride.state == "assigned" then
        local eta = etaLeft(ride)
        local yards = ride.driverAt and HH.Yards(ride.driverAt, ride.from)
        return eta and ("Your driver arrives " .. eta) or "Your driver is on the way",
            ("%s is %scoming to %s. They'll invite you to a group."):format(who,
                yards and (yards .. " yd away, ") or "", from), { "whisper", "payEarly", "cancel" }
    elseif ride.state == "arrived" then
        return "Your driver is here", "Get on their mount, or press Follow.", { "whisper", "payEarly", "cancel" }
    end
    local eta = etaLeft(ride)
    return eta and ("Arriving " .. eta) or "On your way", ("Heading to %s with %s."):format(to, who),
        { "whisper", "payEarly", "cancel" }
end

function rider.portal(ride, who, from, to)
    local owed = HH.Owed(ride)
    if ride.state == "assigned" then
        local eta = etaLeft(ride)
        local yards = ride.driverAt and HH.Yards(nil, ride.driverAt)
        return eta and ("Your Mage arrives " .. eta) or "Your Mage is on the way",
            ("%s is coming to %s%s. Meet them on the way if you like."):format(who, from,
                yards and (", " .. yards .. " yd from you") or ""), { "whisper", "toMage", "cancel" }
    elseif ride.castAt then
        return "Your portal is opening", owed > 0 and ("Pay %s %s before you step through."):format(who, HH.Money(owed))
            or "Stand by. Click it as soon as it opens.", owed > 0 and { "pay", "whisper" } or { "whisper" }
    elseif ride.state == "arrived" then
        if owed > 0 then
            return "Your Mage is here", ("Pay %s %s, then they open the portal."):format(who, HH.Money(owed)),
                { "pay", "whisper", "cancel" }
        end
        return "Paid. Portal next", ("%s opens the portal to %s now."):format(who, to), { "whisper", "cancel" }
    end
    local left = openLeft(ride)
    if left then
        return "Step through", ("Click the portal to %s before it closes.%s"):format(to,
            owed > 0 and (" You still owe " .. HH.Money(owed) .. ".") or ""),
            owed > 0 and { "pay", "landed" } or { "landed" }
    end
    return "The portal closed", ("Ask %s to open it again, or say you made it."):format(who), { "whisper", "landed",
        "cancel" }
end

-- A summon booked elsewhere, until you're in their group: what they've said, and how long ago.
local function invited(ride, who, from, to)
    local stalled, since = B.Stalled(ride), B.Since(ride)
    if stalled == "quiet" then
        return "They've gone quiet", ("%s said yes, then nothing for %s. Wait a little longer, or let someone else "
            .. "do it."):format(who, HH.Duration(since)), { "another", "whisper", "cancel" }
    elseif stalled then
        return "The invite ran out", ("%s invited you, but you're not in their group. Whisper them for another.")
            :format(who), { "another", "whisper", "cancel" }
    elseif ride.state == "arrived" then
        return "Accept the invite", ("%s invited you to a group. Press Accept, and stay near %s."):format(who, from),
            { "whisper", "cancel" }
    end
    local eta = etaLeft(ride)
    return "Booked. Stay where you are", ("%s said yes and invites you%s, for a summon to %s. Last word %s."):format(
        who, eta and " " .. eta or " to a group", to, since >= 5 and HH.Ago(since) .. " ago" or "just now"),
        { "whisper", "cancel" }
end

function rider.summon(ride, who, from, to)
    if B.Since(ride) and (ride.state == "assigned" or ride.state == "arrived") and not ride.castAt
        and #HH.GroupUnits() == 0 then
        return invited(ride, who, from, to)
    elseif ride.state == "assigned" then
        return "Stay where you are", ("%s is at %s and will invite you to a group. Accept it and wait here."):format(
            who, to), { "whisper", "cancel" }
    end
    local left = Cast.Offered(ride)
    if left then
        return "Step through", ("%s is summoning you to %s."):format(who, to), { "accept", "whisper" }
    elseif ride.castAt or ride.state == "riding" then
        return "Your summon is opening", ("%s's helpers are clicking the portal. Stay near %s."):format(who, from),
            ride.test and { "landed" } or { "whisper", "landed", "cancel" }
    end
    if ride.via then -- they don't say how many helpers they have
        return "You're next", ("%s summons you to %s as soon as their helpers are in place. Stay near %s."):format(who,
            to, from), { "whisper", "cancel" }
    end
    local ready = (ride.helpers or 0) >= S.HELPERS
    return ready and "You're next" or "Getting helpers together",
        ("A summon takes two people besides %s: %s so far."):format(who, helpersText(ride)), { "whisper", "cancel" }
end

function driver.ride(ride, who, from, to)
    if ride.state == "assigned" then
        local away = HH.Away(ride.from)
        return "Pick up " .. who, ("Head to %s%s."):format(from, away and (": " .. away) or ""),
            { "invite", "arrived", "toPickup", "cancel" }
    elseif ride.state == "arrived" then
        return "Waiting for " .. who, "They get on your mount or follow you.", { "riding", "whisper", "cancel" }
    end
    local away = HH.Away(ride.to)
    return "Drive to the destination", ("Take %s to %s%s."):format(who, to, away and (": " .. away) or ""),
        { "dropped", "toDestination", "whisper", "cancel" }
end

function driver.food(ride, who, from)
    local todo = not ride.test and S.ToConjure(ride)
    local away = HH.Away(ride.from)
    local order = S.OrderText(ride.order)
    if todo then
        return ("Conjure %s"):format(order), ("You carry %d of %d %s for %s, level %d."):format(todo.have, todo.need,
            todo.kind, who, ride.partnerLevel or 0), { "invite", "whisper", "cancel" }
    elseif ride.state == "assigned" then
        return "Bring " .. who .. " their order", ("%s, at %s%s."):format(order, from,
            away and (": " .. away) or ""), { "invite", "arrived", "toPickup", "cancel" }
    end
    return "Hand it over", ("Trade %s to %s for %s."):format(order, who, HH.Money(HH.Owed(ride))),
        { "trade", "whisper", "cancel" }
end

function driver.portal(ride, who, from, to)
    local owed = HH.Owed(ride)
    local paid = owed == 0 and ("%s has paid."):format(who)
        or ("%s pays %s before stepping through."):format(who, HH.Money(owed))
    if ride.castAt then
        return "Opening the portal", paid, { "whisper" }
    elseif ride.state == "assigned" then
        local away = HH.Away(ride.from)
        return "Meet " .. who, ("They're at %s%s."):format(from, away and (": " .. away) or ""),
            { "invite", "arrived", "toPickup", "cancel" }
    elseif ride.state == "arrived" then
        return "Open the portal to " .. to, paid, { ride.test and "pretend" or "invite", "whisper", "cancel" }
    end
    if openLeft(ride) then
        return "Your portal is open", paid, { "whisper", "through" }
    end
    return "The portal closed", ("Open it again if %s missed it."):format(who), { "whisper", "through", "cancel" }
end

function driver.summon(ride, who, _, to)
    if ride.state == "assigned" then
        return "Invite " .. who, ("They wait where they are. You summon them to %s."):format(to),
            { ride.test and "arrived" or "invite", "whisper", "cancel" }
    elseif ride.castAt then
        return "Summoning " .. who, "Your two helpers click the portal when it opens.", { "whisper" }
    elseif ride.state == "arrived" then
        if ride.test then
            return "Summon " .. who, "A test ride: pretend to cast.", { "pretend", "cancel" }
        end
        local n = S.Helpers(ride.partner)
        if n < S.HELPERS then
            return n == 0 and "You need two helpers" or "You need one more helper",
                "Two people in your group have to click the portal, besides you and the rider.", { "whisper", "cancel" }
        end
        return "Summon " .. who, "Your helpers are here. Cast, and they click the portal.", { "whisper", "cancel" }
    end
    return "Waiting for " .. who, "They accept the summon on their side. Cast again if it runs out.",
        { "whisper", "through", "cancel" }
end

-- A rider already in someone else's group can't be invited: they have to do the inviting, or leave it.
local function strangersGroup(ride)
    return ride.role == "rider" and ride.state == "assigned" and ride.service ~= "food" and not ride.test
        and #HH.GroupUnits() > 0 and not HH.PartyUnit(ride.partner)
end

local function layout(ride)
    local who = ride.partner and HH.Display(ride.partner) or "your driver"
    local from, to = HH.ShortName(ride.from), HH.ShortName(ride.to)
    local role = S.WHO[ride.service]
    if ride.state == "searching" then
        local left = HH.Ago(R.SEARCH_FOR - (HH.Now() - ride.created))
        local whom, where, price, wait = B.Asking(ride)
        if whom then
            return "Asking " .. HH.Display(whom), ("They're on %s, for %s. They have %d seconds to say yes. If they "
                .. "don't, the next one is asked."):format(where, HH.Money(price), wait), { "askChat", "cancel" }
        end
        local asked = #D.Takers(ride.service)
        local line = asked > 0 and ("%d on duty on Hitchhiker got your request."):format(asked)
            or ("No %s on Hitchhiker is on duty yet. Your request waits for one."):format(role)
        if ride.answer then
            line = ride.answer .. " " .. (asked > 0 and line or "Your request is still up.")
        end
        local p = seller(ride)
        if p then
            line = line .. (" %s sells it %s %s."):format(HH.Display(p.key), p.from == "chat" and "in" or "on",
                p.source)
        end
        local actions = ride.service == "ride" and { "cancel" } or { "askChat", "cancel" }
        if p then
            table.insert(actions, 1, "seller")
        end
        return "Finding your " .. role, line .. " " .. left .. " left.", actions
    elseif ride.role == "rider" and ride.state == "assigned" and (ride.ahead or 0) > 0 and not B.Stalled(ride) then
        return inLine(ride, who)
    elseif strangersGroup(ride) then
        return "You're in a group already", ("%s can't invite you until you leave it. Or invite them to yours."):format(
            who), { "invite", "whisper", "cancel" }
    elseif ride.state == "offered" then
        return "Waiting for the rider", ("Waiting for %s to confirm."):format(who), { "cancel" }
    elseif ride.state == "dropped" then
        local owed = HH.Owed(ride)
        if ride.role == "driver" then
            return owed > 0 and "Collect the fare" or "Done", ("%s has paid %s of %s."):format(who, HH.Money(ride.paid),
                HH.Money(ride.fare)), { "finish", "whisper" }
        elseif ride.service == "portal" and owed > 0 then
            return "You made it to " .. to, ("You still owe %s the %s fare. Whisper them to settle it."):format(who,
                HH.Money(owed)), { "finish", "whisper" }
        elseif ride.order then
            return "Enjoy", ("Pay %s the %s fare. A tip is welcome."):format(who, HH.Money(ride.fare)),
                { "pay", "finish" }
        end
        return "You made it to " .. to, ("Pay %s the %s fare. A tip is welcome."):format(
            ride.role == "rider" and HH.Display(HH.Payee(ride)) or who, HH.Money(ride.fare)),
            { "pay", "finish" }
    end
    return (ride.role == "rider" and rider or driver)[ride.service](ride, who, from, to)
end

---------------------------------------------------------------------------
-- The moving route
---------------------------------------------------------------------------

local legs = {} -- [ride ID .. leg] = yards it was when first seen, to tell how far along it is

-- How far along the leg from `a` to `b` is, by the yards left; 0 when the client can't say.
local function along(ride, leg, a, b)
    local yards = HH.Yards(a, b)
    if not yards then
        return 0
    end
    local key = ride.id .. leg
    legs[key] = math.max(legs[key] or 0, yards, 1)
    return 1 - yards / legs[key]
end

-- How much of the spell is cast (0..1).
local function castDone(card, ride)
    if not ride.castAt then
        card.castAt = nil
        return 0
    end
    if card.castAt ~= ride.castAt then -- the wire has whole seconds; count from when it reached us
        card.castAt, card.castFrom = ride.castAt, GetTime()
    end
    return math.min(1, (GetTime() - card.castFrom) / ride.castFor)
end

local function stageState(card, ride)
    local from, to = HH.ShortName(ride.from), ride.order and S.OrderText(ride.order) or HH.ShortName(ride.to)
    local st = { service = ride.service, from = from, to = to, mode = "route", fill = 0 }
    local step = ride.state
    if step == "searching" or step == "offered" then
        st.mode = "search"
    elseif step == "dropped" or ride.service == "food" and step ~= "assigned" then
        st.fill = 1
    elseif step == "assigned" and ride.service ~= "summon" then
        -- The driver's way to the pickup.
        local at = ride.driverAt
        if ride.role == "driver" then
            at = nil -- where you are now
        end
        st.from, st.to = ride.role == "driver" and "You" or HH.Display(ride.partner), from
        if ride.role == "driver" or at then
            st.fill = along(ride, "pickup", at, ride.from)
        end
    elseif ride.service == "ride" then
        st.fill = step == "riding" and along(ride, "trip", nil, ride.to) or 0
    elseif step ~= "assigned" then
        st.mode = "portal"
        local cast = castDone(card, ride)
        if ride.service == "portal" then
            local left = openLeft(ride)
            st.open = left ~= nil
            st.fill = step == "riding" and (left and 1 or 0) or cast
            st.time = left and tostring(math.ceil(left)) or nil
        else
            -- Half the ring for the two helpers, half for the spell.
            local left = Cast.Offered(ride)
            local ready = math.min(ride.helpers or 0, S.HELPERS) / S.HELPERS
            st.open = left ~= nil or (ride.role == "driver" or ride.test) and step == "riding"
            st.fill = (st.open or step == "riding") and 1 or (ready + cast) / 2
            st.time = left and tostring(math.ceil(left)) or nil
        end
    end
    return st
end

---------------------------------------------------------------------------
-- The secure button
---------------------------------------------------------------------------

-- What the secure button does for `ride` now: its label and macro, or nil. No macro: it's there to say why not.
local function secureFor(card, ride)
    if not (card.isMain and ride) or ride.test then
        return nil
    end
    local step = R.ORDER[ride.state]
    if ride.role == "driver" and ride.service == "food" and step >= 1 and step <= 2 then
        local spell = S.Spell(ride)
        if not spell then
            return nil
        end
        return ("%s (%d of %d)"):format(spell.name, spell.todo.have, spell.todo.need), spell.macro
    end
    local unit = step >= 1 and step <= 3 and HH.PartyUnit(ride.partner)
    if not unit then
        return nil
    elseif ride.role == "rider" then
        if ride.service == "ride" then
            return "Follow your driver", "/follow " .. unit
        end
        return nil
    elseif ride.service == "ride" or ride.castAt or openLeft(ride) then
        return nil
    end
    local spell = S.Spell(ride)
    if not spell then
        return nil
    elseif S.Supplies(ride.service) == 0 then
        return "You're out of " .. S.SupplyName(ride.service)
    end
    local wait = S.Cooldown(spell.spell)
    return "Cast " .. spell.name .. (wait > 0 and (" in %d s"):format(math.ceil(wait)) or ""), spell.macro
end

-- The secure button can only change out of combat; after a fight the next update catches up. It goes where the
-- card keeps a row for it, by screen position (see the top of the file for why it isn't anchored to the card).
local function updateSecure(card, ride)
    if not secure or InCombatLockdown() then
        return
    end
    local label, macro
    if card:IsShown() then
        label, macro = secureFor(card, ride)
    end
    local left, bottom = card:GetLeft(), card:GetBottom()
    if label and left and bottom then
        local scale = card:GetEffectiveScale() / secure:GetEffectiveScale()
        secure:ClearAllPoints()
        secure:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * scale + PAD,
            bottom * scale + 14 + card.buttonHeight + 8)
        secure:SetText(label)
        secure:SetEnabled(macro ~= nil)
    else
        label = nil -- the card isn't laid out yet: no spot to put the button
    end
    secure:SetAttribute("macrotext", label and macro or nil)
    secure:SetShown(label ~= nil)
end

---------------------------------------------------------------------------
-- The card
---------------------------------------------------------------------------

-- The next step, on the big button, unless the secure one has it. Returns the rest for the small row.
local function label(action, ride)
    return type(action[1]) == "function" and action[1](ride) or action[1]
end

local function placeNext(card, names, secured, ride)
    local action = not secured and names[1] and ACTIONS[names[1]]
    local big = action and action[2] == "primary"
    card.next:SetShown(big or false)
    if not big then
        return names
    end
    card.next.run = action[3]
    card.next:SetText(label(action, ride))
    local rest = {}
    for i = 2, #names do
        rest[#rest + 1] = names[i]
    end
    return rest
end

-- Share the row between the buttons shown by how long their words are.
local function placeButtons(card, names)
    local gap, room, total = 6, WIDTH - PAD * 2 - 6 * (#names - 1), 0
    for i, b in ipairs(card.buttons) do
        local action = ACTIONS[names[i]]
        b:SetShown(action ~= nil)
        if action then
            b.run = action[3]
            b:SetText(action[1])
            if b.style then
                W.Restyle(b, action[2] == "primary" and "secondary" or action[2])
            end
            b.need = b:GetTextWidth() + 20
            total = total + b.need
        end
    end
    local x = PAD
    for i = 1, #names do
        local b = card.buttons[i]
        local width = b.need + (room - total) / #names
        b:SetWidth(width)
        b:ClearAllPoints()
        b:SetPoint("BOTTOMLEFT", x, 14)
        x = x + width + gap
    end
end

local function update(card)
    local seat = card.seat()
    local ride = seat and HH.Ride(seat)
    if card.ride ~= ride then
        card.ride = ride
        card.stage:Reset()
        if not ride then
            wipe(legs)
        end
    end
    card:SetShown(ride ~= nil)
    if ride then
        local headline, line, actions = layout(ride)
        if ride.test or HH.PartyUnit(ride.partner) then -- grouped already: no inviting left to do
            for i = #actions, 1, -1 do
                if actions[i] == "invite" then
                    table.remove(actions, i)
                end
            end
        end
        card.headline:SetText(headline)
        card.fare:SetText(HH.Money(ride.fare))
        card.line:SetText(line)
        local partner = ""
        if ride.partner then
            local rep = (not ride.test or ride.sample) and (ride.role == "rider"
                and E.About(ride.partner, ride.service) or HH.Reputation(ride.partner))
            partner = W.Color("title", HH.Display(ride.partner)) .. (rep and ("  \194\183  " .. rep) or "")
                .. ((ride.paid or 0) > 0 and ("  \194\183  paid " .. HH.Money(ride.paid)) or "")
        end
        card.partner:SetText(partner)
        card.stage:Set(stageState(card, ride))
        local secured = secureFor(card, ride) ~= nil
        actions = placeNext(card, actions, secured, ride)
        placeButtons(card, actions)

        local waiting = card.isMain and ride.role == "driver" and seat.line or {}
        local lineHeight = 0
        card.waiting:SetShown(#waiting > 0)
        if #waiting > 0 then
            local first = waiting[1]
            card.waiting.text:SetText(("Then %s, %s, %s%s"):format(HH.Display(first.partner), S.For(first),
                HH.Money(first.fare), #waiting > 1 and (", and %d more"):format(#waiting - 1) or ""))
            lineHeight = card.waiting:GetHeight() + 10
        end

        local bigRow = (secured or card.next:IsShown()) and card.buttonHeight + 8 or 0
        local top = PAD + card.headline:GetStringHeight() + 6 + card.line:GetStringHeight()
        local mid = 16 + card.stage:GetHeight() + (partner ~= "" and (8 + card.partner:GetStringHeight()) or 0)
        card:SetHeight(top + mid + lineHeight + 14 + bigRow + card.buttonHeight + 14)
        if card.isMain and secure:IsShown() and InCombatLockdown() then
            card.next:Hide() -- the secure button is stuck there until the fight is over
        end
    end
    if card.isMain then
        updateSecure(card, ride)
    end
end

local function updateAll()
    for _, card in ipairs(cards) do
        update(card)
    end
end
HH.UpdateCard = updateAll

local create = {} -- [isMain]: gives that card in the look in use

local function build(isMain)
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
    W.Dock(card, key, { "TOPLEFT", UIParent, "TOPLEFT", isMain and 80 or 80 + WIDTH + 16, -80 }, name,
        isMain and "Hitchhiker ride card" or "Hitchhiker test ride card", {
            flowOrder = isMain and 90 or 91,
            flowLocked = isMain, -- the secure button can't be moved in combat either
            afterFlow = isMain and function()
                local seat = card.seat()
                updateSecure(card, seat and HH.Ride(seat))
            end or nil,
        })
    card.dragLocked = InCombatLockdown -- the secure button can't follow it in a fight
    card:HookScript("OnDragStart", function()
        if secure and card.isMain and not InCombatLockdown() then
            secure:Hide() -- back in place when the drag ends
        end
    end)
    card:HookScript("OnDragStop", function()
        if card.isMain then
            local seat = card.seat()
            updateSecure(card, seat and HH.Ride(seat))
        end
    end)
    card.buttonHeight = th.flat and 32 or 22

    card.headline = W.Label(card, "heading")
    card.headline:SetPoint("TOPLEFT", PAD, -PAD)
    card.headline:SetPoint("RIGHT", -90, 0)
    card.fare = W.Label(card, "heading", "RIGHT")
    card.fare:SetPoint("TOPRIGHT", -PAD, -PAD)
    card.line = W.Label(card, "small")
    card.line:SetPoint("TOPLEFT", card.headline, "BOTTOMLEFT", 0, -6)
    card.line:SetWidth(WIDTH - PAD * 2)
    card.line:SetWordWrap(true)
    card.stage = W.Stage(card, WIDTH - PAD * 2)
    card.stage:SetPoint("TOPLEFT", card.line, "BOTTOMLEFT", 0, -16)
    card.partner = W.Label(card, "small")
    card.partner:SetPoint("TOPLEFT", card.stage, "BOTTOMLEFT", 0, -8)
    card.partner:SetWidth(WIDTH - PAD * 2)
    if not isMain then
        local tag = W.Label(card, "muted", "RIGHT")
        tag:SetPoint("BOTTOMRIGHT", card, "TOPRIGHT", -6, 4)
        tag:SetText("Test driver (developer mode)")
    end

    -- Who's next in your line, with a way to let them go.
    card.waiting = CreateFrame("Frame", nil, card)
    card.waiting:SetSize(WIDTH - PAD * 2, 20)
    card.waiting:SetPoint("TOPLEFT", card.partner, "BOTTOMLEFT", 0, -8)
    card.waiting:Hide()
    local letGo = W.Button(card.waiting, "Let go", 60, function()
        local first = HH.state.line[1]
        if first then
            confirm(("Tell %s you can't make it?"):format(HH.Display(first.partner)), function()
                if HH.state.line[1] == first then
                    W.Result(HH.Drop(1))
                end
            end)
        end
    end, "danger")
    letGo:SetHeight(20)
    letGo:SetPoint("RIGHT")
    card.waiting.text = W.Label(card.waiting, "small")
    card.waiting.text:SetPoint("LEFT")
    card.waiting.text:SetPoint("RIGHT", letGo, "LEFT", -8, 0)
    card.waiting.text:SetWordWrap(false)

    local function run(self)
        local seat = card.seat()
        local ride = seat and HH.Ride(seat)
        if self.run and ride then
            self.run(seat, ride)
        end
    end
    card.next = W.Button(card, "", WIDTH - PAD * 2, run, "primary")
    card.next:SetPoint("BOTTOMLEFT", PAD, 14 + card.buttonHeight + 8)
    card.buttons = {}
    for i = 1, 4 do
        card.buttons[i] = W.Button(card, "", 72, run)
    end

    if isMain then
        secure = CreateFrame("Button", "HitchhikerFollowButton", UIParent,
            th.flat and "SecureActionButtonTemplate" or "SecureActionButtonTemplate,UIPanelButtonTemplate")
        secure:SetSize(WIDTH - PAD * 2, card.buttonHeight)
        secure:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0) -- placed for real by updateSecure
        if th.flat then
            W.FlatButton(secure, "go")
        end
        secure:SetFrameStrata("MEDIUM")
        secure:SetFrameLevel(card:GetFrameLevel() + 5)
        secure:RegisterForClicks("LeftButtonUp")
        secure:SetAttribute("useOnKeyDown", false)
        secure:SetAttribute("type", "macro")
        secure:Hide()
        card.secure = secure
    end

    -- The countdowns, the yards left, the spell on its way.
    local elapsed = 0
    card:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed >= 0.5 then
            elapsed = 0
            update(card)
        end
    end)
    return card
end
create[true] = W.Copies(function()
    return build(true)
end)
create[false] = W.Copies(function()
    return build(false)
end)

-- Both cards in the look in use.
local function deal()
    cards = { create[true](), create[false]() }
    secure = cards[1].secure
    updateAll()
end

HH.On("Changed", updateAll)

-- Another look, never in a fight (Theme.lua): the ride goes on, on the other cards.
HH.On("Theme", function()
    if not cards[1] then
        return
    end
    secure:Hide()
    secure:SetAttribute("macrotext", nil)
    for _, card in ipairs(cards) do
        card:Hide()
        card.ride = nil
    end
    cards = {}
    create[true]():Settle()
    create[false]():Settle()
    deal()
    _G[secure:GetName()] = secure
end)

-- Someone took your request, or it's your turn: the portal is open, or the summon is yours to take. Worth hearing from
-- another window.
HH.On("Ride", function(name, ride, seat)
    if seat ~= HH.state or ride.role ~= "rider" then
        return
    end
    if name == "assigned" or name == "queued" or name == "summon" or name == "stalled"
        or name == "state" and ride.service == "summon" and ride.state == "arrived" and ride.via
        or name == "state" and ride.service == "portal" and ride.state == "riding" then
        W.Ping()
    end
end)

-- While your request is out: someone elsewhere who sells it. Once for each of them, and no more than a few.
local PINGS = 3
local told, tellings = {}, 0 -- key -> true, for the request `told.ride`
local function tellSellers()
    local ride = HH.Ride()
    if not (ride and ride.role == "rider" and ride.state == "searching") then
        return
    elseif told.ride ~= ride.id then
        told, tellings = { ride = ride.id }, 0
    end
    for _, p in ipairs(E.Sellers(E.Wanted(ride))) do
        local _, asks = E.Seller(E.Wanted(ride), p.key)
        if not told[p.key] and tellings < PINGS and not (ride.tried and ride.tried[p.key])
            and not (B.Can(p, asks) and asks <= B.UpTo(ride)) then -- else they're asked without you
            told[p.key], tellings = true, tellings + 1
            HH.Print(("%s sells it %s %s%s. %s them from the card."):format(HH.Display(p.key),
                p.from == "chat" and "in" or "on", p.source, asks and " for " .. HH.Money(asks) or "",
                B.Can(p, asks) and "Book" or "Whisper"))
            if tellings == 1 then
                W.Ping()
            end
        end
    end
end
HH.On("Changed", tellSellers)
HH.On("Duty", function()
    tellSellers()
    updateAll()
end)

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        deal()
    end
    updateAll()
end)
