-- Hitchhiker/Rides.lua
-- The ride state machine, for both seats. Pure: every call takes the time and returns what to send and what
-- happened, so tests/run_tests.lua drives whole rides between fake players without a client.
--
-- One ride at a time, as rider or driver, and as a driver up to R.LINE_MAX more waiting their turn (st.line, soonest
-- first): riders who are matched already and know how many are before them (P). When your ride ends the next one
-- starts by itself.
--
--   rider   searching -> assigned -> arrived -> riding -> dropped -> done
--   driver  offered   -> assigned -> arrived -> riding -> dropped -> done
--
-- A ride is one of four services (ride.service), each walking the same states:
--
--   ride     the driver comes to you and carries you there
--   portal   a Mage meets you (arrived), opens a portal (riding), and you step through (dropped)
--   summon   a Warlock already at your stop groups you (arrived), summons you (riding), and you land (dropped)
--   food     a Mage brings you conjured food and water (ride.order) and trades it for the fare (dropped)
--
-- For portals and summons the rider's copy says when they've landed (L), and the caster's says when the spell is on
-- its way (C) so both cards can show it. A portal is paid before stepping through: the Mage stays behind.
--
-- Either side can end a ride as cancelled from any state before done. The rider broadcasts the request
-- until a driver offers; the first offer wins and every later one is declined. The driver moves the ride forward
-- (arrived at the pickup, rider aboard, dropped off); the rider's copy follows. A ride is done once it is dropped
-- off and the fare is paid, or when either side presses Finish.
--
-- Fares have a floor set by the trip's length (R.MinFare), worked out from the request's two places so every copy
-- agrees: a rider can't ask for less, and a driver's copy hides any request that does. The driver's copy tells the
-- rider how long until pickup (in the offer, then every so often) and, once aboard, how long to the destination.
--
-- Returns: `out`, a list of { to = "CHANNEL" | key, msg = { kind, id, ... } }, and `events`, a list of
-- { name, data } for the window: request, requestGone, assigned, state, eta, cast, lost, cancelled, ended, paid,
-- queued (a rider took your offer to be next), next (their turn).

local _, ns = ...
local HH = ns.HH

local R = {}
ns.Rides = R

R.SEARCH_FOR = 600 -- a request stays up this long without a driver
R.REBROADCAST = 45 -- the rider repeats the request this often, for drivers who log in or turn on driving
R.OPEN_FOR = 120 -- a driver forgets a request not heard in this long
R.OFFER_WAIT = 30 -- a driver gives up on an offer the rider hasn't answered
R.RATE_WINDOW, R.RATE_MAX = 10, 8 -- messages one player may send us per window before we drop the rest
R.LOG_MAX = 40
R.CAST_GRACE = 5 -- seconds after a spell should have landed before we stop believing it's still being cast
R.ETA_EVERY = 20 -- seconds between the driver's time-to-pickup (or to-destination) updates
R.BASE_FARE = 1000 -- copper: the floor for any ride (10 silver)
R.PER_YARDS, R.PER_FARE = 200, 100 -- plus this much copper (1 silver) per this many yards, pickup to destination
R.FAR_FARE = 5000 -- copper added when the destination is on another continent (50 silver)
-- A portal costs the Mage a Rune of Portals (20 silver from a vendor), and a summon takes three people's time, so
-- both have one floor wherever they go: the rune and the base, or the base for each of the three.
R.CAST_FARE = 3000
R.STACK_FARE = 500 -- copper: the floor for each stack of conjured food or water (5 silver)
R.LINE_MAX = 3 -- riders a driver can have waiting

local ORDER = { searching = 0, offered = 0, assigned = 1, arrived = 2, riding = 3, dropped = 4, done = 5 }
R.ORDER = ORDER
local CASTS = { portal = true, summon = true } -- the services that land you with a spell

--- The least a ride may pay: R.BASE_FARE plus R.PER_FARE every R.PER_YARDS (`yards` straight between pickup
-- and destination), or plus R.FAR_FARE across continents (`far`). Rounded up to whole silver. Stormwind to
-- Sentinel Hill (1,870 yd) is 20s; Stormwind to Ironforge (4,340 yd) is 32s.
function R.MinFare(yards, far)
    local copper = R.BASE_FARE
    if far then
        copper = copper + R.FAR_FARE
    else
        copper = copper + math.max(0, tonumber(yards) or 0) * R.PER_FARE / R.PER_YARDS
    end
    return math.ceil(copper / 100) * 100
end

--- How many stacks `order` is.
function R.Stacks(order)
    return order and order.water + order.bread or 0
end

--- The least a `service` may pay for a trip (R.MinFare for a ride), or for an `order` of food and water.
function R.Floor(service, yards, far, order)
    if service == "portal" or service == "summon" then
        return R.CAST_FARE
    elseif service == "food" then
        return R.STACK_FARE * math.max(1, R.Stacks(order))
    end
    return R.MinFare(yards, far)
end

local CHANNEL_KINDS = { R = true, G = true }

function R.New(me)
    return { me = me, ride = nil, line = {}, open = {}, heard = {} }
end

local function log(ride, now, event, note)
    ride.log = ride.log or {}
    if #ride.log >= R.LOG_MAX then
        table.remove(ride.log, 1)
    end
    ride.log[#ride.log + 1] = { t = now, e = event, note = note }
    ride.updated = now
end

local function active(st)
    local ride = st.ride
    return ride and ride.state ~= "done" and ride.state ~= "cancelled" and ride or nil
end
R.Active = active

-- The ride is over: hand it to the window for the history and clear the seat.
local function close(st, events, state, now, reason)
    local ride = st.ride
    ride.state = state
    ride.reason = reason
    ride.ended = now
    log(ride, now, state, reason)
    st.ride = nil
    events[#events + 1] = { "ended", ride }
end

-- The ride `id` with `partner`, in progress or waiting its turn, and its place in the line (nil: it's in progress).
local function find(st, id, partner)
    local ride = active(st)
    if ride and ride.id == id and ride.partner == partner then
        return ride
    end
    for i, waiting in ipairs(st.line) do
        if waiting.id == id and waiting.partner == partner then
            return waiting, i
        end
    end
    return nil
end

-- Tell everyone matched and waiting how many are before them now.
local function tellLine(st, out)
    for i, waiting in ipairs(st.line) do
        if waiting.state == "assigned" and waiting.ahead ~= i then
            waiting.ahead = i
            out[#out + 1] = { to = waiting.partner, msg = { kind = "P", id = waiting.id, ahead = i } }
        end
    end
end

-- Your ride is over: the first in line is next. Every call that can end a ride returns through here.
local function onward(st, out, events, now)
    if not active(st) and st.line[1] then
        local ride = table.remove(st.line, 1)
        st.ride = ride
        ride.updated = now
        if ride.state == "assigned" then
            ride.ahead = 0
            out[#out + 1] = { to = ride.partner, msg = { kind = "P", id = ride.id, ahead = 0 } }
            events[#events + 1] = { "next", ride }
        end
        tellLine(st, out)
    end
    return out, events
end

-- A ride that ends while it waits: kept in the history like any other once it was matched, so your copy has its
-- receipt.
local function leaveLine(st, i, out, events, reason, now)
    local ride = table.remove(st.line, i)
    ride.state, ride.reason, ride.ended, ride.waited = "cancelled", reason, now, true
    log(ride, now, "cancelled", reason)
    if ride.matched then
        events[#events + 1] = { "ended", ride }
    end
    tellLine(st, out)
    return ride
end

--- Whether you could take one more: you're free, or driving with room in your line.
function R.Room(st)
    local ride = active(st)
    return not ride or ride.role == "driver" and #st.line < R.LINE_MAX
end

--- How many riders you have, the one in progress included.
function R.Ahead(st)
    local ride = active(st)
    return ride and ride.role == "driver" and 1 + #st.line or ride and 1 or 0
end

local function settle(st, events, now)
    local ride = st.ride
    if ride and ride.state == "dropped" and (ride.paid or 0) >= (ride.fare or 0) then
        close(st, events, "done", now)
    end
end

--- Whether `sender` may send another message now (and counts this one).
function R.Allow(st, sender, now)
    local h = st.heard[sender]
    if not h or now - h.start >= R.RATE_WINDOW then
        h = { start = now, n = 0 }
        st.heard[sender] = h
    end
    h.n = h.n + 1
    return h.n <= R.RATE_MAX
end

---------------------------------------------------------------------------
-- Rider
---------------------------------------------------------------------------

--- Ask for a ride. `req`: { service, order (food only), fare (copper), min (the fare floor, HH.MinFare), from, to,
-- faction, level }. Nil, reason when you already have a ride or the fare is under the floor.
function R.Request(st, req, now)
    if active(st) then
        return nil, "You already have a ride."
    end
    if req.min and (req.fare or 0) < req.min then
        return nil, ("This trip pays at least %s."):format(HH.Money(req.min))
    end
    local ride = {
        id = req.id or HH.NewID(),
        role = "rider",
        service = req.service or "ride",
        order = req.order,
        fare = req.fare,
        upTo = req.upTo, -- the most you'd pay someone elsewhere (Booking.lua)
        from = req.from,
        to = req.to,
        faction = req.faction,
        level = req.level,
        state = "searching",
        created = now,
        broadcast = now,
        paid = 0,
    }
    log(ride, now, "requested", HH.Money(ride.fare))
    st.ride = ride
    return { { to = "CHANNEL", msg = R.RequestMessage(ride) } }, {}
end

function R.RequestMessage(ride)
    return {
        kind = "R", id = ride.id, service = ride.service, fare = ride.fare, faction = ride.faction, level = ride.level,
        from = ride.from, to = ride.to, order = ride.order,
    }
end

--- The rider is through the portal or the summon: tell the caster, and settle up if it's paid.
function R.Landed(st, now)
    local ride = active(st)
    if not ride or ride.role ~= "rider" or not CASTS[ride.service] or ORDER[ride.state] < ORDER.assigned
        or ORDER[ride.state] >= ORDER.dropped then
        return nil, "There's nothing to land from."
    elseif (ride.ahead or 0) > 0 then
        return nil, "It isn't your turn yet."
    end
    ride.state = "dropped"
    ride.eta, ride.etaAt, ride.castFor, ride.castAt = nil, nil, nil, nil
    log(ride, now, "dropped")
    local events = { { "state", ride } }
    local out = { { to = ride.partner, msg = { kind = "L", id = ride.id } } }
    settle(st, events, now)
    return out, events
end

---------------------------------------------------------------------------
-- Driver
---------------------------------------------------------------------------

--- Whether an open request shows for you: not yours, not from someone you blocked, your faction unless
-- `settings.otherFaction`, paying at least what you ask for that service (`settings.minFare` for rides) and at least
-- the trip's floor (`req.min`, which Comm.lua works out when the request arrives).
function R.Visible(req, settings, myFaction, blocked)
    if blocked and blocked[req.sender] then
        return false
    end
    if not settings.otherFaction and req.faction ~= myFaction then
        return false
    end
    if req.min and (req.fare or 0) < req.min then
        return false
    end
    return (req.fare or 0) >= R.Asking(settings, req.service, req.order)
end

--- What you ask at least for `service`, by your settings; for food, for the whole `order`.
function R.Asking(settings, service, order)
    if service == "portal" then
        return settings.portalPrice or 0
    elseif service == "summon" then
        return settings.summonPrice or 0
    elseif service == "food" then
        return (settings.foodPrice or 0) * math.max(1, R.Stacks(order))
    end
    return settings.minFare or 0
end

--- Offer to drive open request `id`, next in your line when you're driving already. `me`: { faction, level, eta
-- (seconds to the pickup, or nil), at (your place) }.
function R.Offer(st, id, me, now)
    if not R.Room(st) then
        return nil, active(st).role == "driver" and "You have enough riders waiting."
            or "Finish your current ride first."
    end
    local req = st.open[id]
    if not req then
        return nil, "That request is gone."
    end
    st.open[id] = nil
    local ride = {
        id = id,
        role = "driver",
        service = req.service or "ride",
        order = req.order,
        partner = req.sender,
        partnerFaction = req.faction,
        partnerLevel = req.level,
        fare = req.fare,
        from = req.from,
        to = req.to,
        state = "offered",
        created = now,
        paid = 0,
        eta = me.eta,
        etaAt = me.eta and now,
        driverAt = me.at,
    }
    log(ride, now, "offered", HH.Money(ride.fare))
    if active(st) then
        ride.eta, ride.etaAt = nil, nil -- not on the way yet
        me = { faction = me.faction, level = me.level, at = me.at }
        st.line[#st.line + 1] = ride
    else
        st.ride = ride
    end
    return { { to = req.sender, msg = {
        kind = "O", id = id, faction = me.faction, level = me.level, eta = me.eta, at = me.at,
    } } }, {}
end

--- The driver's time to the pickup (until the rider is aboard) or the destination (after), from place `at`: kept
-- on the ride and sent to the rider. Nothing to send when the ride isn't on its way to either.
function R.Eta(st, eta, at, now)
    local ride = active(st)
    if not ride or ride.role ~= "driver" or not (ride.state == "assigned" or ride.state == "riding") then
        return {}, {}
    end
    ride.eta, ride.etaAt, ride.driverAt, ride.etaSent = eta, eta and now, at, now
    return { { to = ride.partner, msg = { kind = "E", id = ride.id, eta = eta, at = at } } }, { { "eta", ride } }
end

--- The driver moves the ride on: "arrived" (at the pickup), "riding" (rider aboard), "dropped" (at the destination).
function R.Advance(st, state, now)
    local ride = active(st)
    if not ride or ride.role ~= "driver" then
        return nil, "You aren't driving anyone."
    end
    if not ORDER[state] or ORDER[state] <= ORDER[ride.state] or ORDER[ride.state] < ORDER.assigned
        or state == "done" then
        return nil, "That isn't the next step."
    end
    ride.state = state
    ride.stateAt = now
    ride.castFor, ride.castAt = nil, nil
    ride.eta, ride.etaAt, ride.etaSent = nil, nil, nil -- Comm.lua sends the time to the next goal right away
    log(ride, now, state)
    local events = { { "state", ride } }
    local out = { { to = ride.partner, msg = { kind = "S", id = ride.id, state = state } } }
    settle(st, events, now)
    return onward(st, out, events, now)
end

--- The Mage or Warlock's spell lands in `seconds` (0: it isn't being cast), with `helpers` people ready to click.
function R.Casting(st, seconds, helpers, now)
    local ride = active(st)
    if not ride or ride.role ~= "driver" or not CASTS[ride.service] or ORDER[ride.state] < ORDER.assigned
        or ORDER[ride.state] >= ORDER.dropped then
        return nil, "There's nobody to cast for."
    end
    ride.castFor, ride.castAt = seconds > 0 and seconds or nil, seconds > 0 and now or nil
    ride.helpers = helpers
    return { { to = ride.partner, msg = { kind = "C", id = ride.id, seconds = seconds, helpers = helpers } } },
        { { "cast", ride } }
end

--- The Mage cast the portal again (the last one closed), or the Warlock the summon: it's open from now.
function R.Reopen(st, now)
    local ride = active(st)
    if not ride or ride.role ~= "driver" or ride.state ~= "riding" or not CASTS[ride.service] then
        return nil, "There's nothing to open again."
    end
    ride.stateAt, ride.castFor, ride.castAt = now, nil, nil
    return { { to = ride.partner, msg = { kind = "S", id = ride.id, state = "riding" } } }, { { "cast", ride } }
end

---------------------------------------------------------------------------
-- Both
---------------------------------------------------------------------------

--- Call the ride off. A rider still searching takes the request down; otherwise the other side is told.
function R.Cancel(st, now)
    local ride = active(st)
    if not ride then
        return nil, "You have no ride."
    end
    local out, events = {}, {}
    if ride.state == "searching" then
        out[1] = { to = "CHANNEL", msg = { kind = "G", id = ride.id, reason = "cancelled" } }
    elseif ride.partner then
        out[1] = { to = ride.partner, msg = { kind = "X", id = ride.id, reason = ride.role } }
    end
    close(st, events, "cancelled", now, "you")
    return onward(st, out, events, now)
end

--- Let the rider at place `i` of your line go.
function R.Drop(st, i, now)
    local ride = st.line[i]
    if not ride then
        return nil, "They're not in your line any more."
    end
    local out, events = { { to = ride.partner, msg = { kind = "X", id = ride.id, reason = "driver" } } }, {}
    leaveLine(st, i, out, events, "you", now)
    return out, events
end

--- End a dropped-off ride now, paid or not (the window asks first when it isn't).
function R.Finish(st, now)
    local ride = active(st)
    if not ride or ORDER[ride.state] < ORDER.riding then
        return nil, "The ride isn't over yet."
    end
    local events = {}
    close(st, events, "done", now)
    return onward(st, {}, events, now)
end

--- A trade with your partner completed: `copper` changed hands (paid by the rider, received by the driver).
function R.Paid(st, copper, now)
    local ride = active(st)
    if not ride or not copper or copper <= 0 then
        return {}, {}
    end
    ride.paid = (ride.paid or 0) + copper
    log(ride, now, "paid", HH.Money(copper))
    local events = { { "paid", ride } }
    settle(st, events, now)
    return onward(st, {}, events, now)
end

---------------------------------------------------------------------------
-- Incoming
---------------------------------------------------------------------------

local handlers = {}

function handlers.R(st, sender, m, now, out, events)
    local known = st.open[m.id]
    if known then
        if known.sender ~= sender then
            return -- someone reusing another rider's ID
        end
        known.heard = now
        return
    end
    st.open[m.id] = {
        id = m.id, sender = sender, service = m.service or "ride", order = m.order, fare = m.fare, faction = m.faction,
        level = m.level, from = m.from, to = m.to, seen = now, heard = now,
    }
    events[#events + 1] = { "request", st.open[m.id] }
end

function handlers.G(st, sender, m, _, _, events)
    local req = st.open[m.id]
    if req and req.sender == sender then
        st.open[m.id] = nil
        events[#events + 1] = { "requestGone", req }
    end
end

function handlers.O(st, sender, m, now, out, events)
    local ride = active(st)
    if not ride or ride.role ~= "rider" or ride.id ~= m.id then
        return
    end
    if ride.state ~= "searching" then
        if ride.partner ~= sender then
            out[#out + 1] = { to = sender, msg = { kind = "D", id = m.id } }
        end
        return
    end
    ride.partner, ride.partnerFaction, ride.partnerLevel = sender, m.faction, m.level
    ride.state, ride.matched = "assigned", now
    ride.eta, ride.etaAt, ride.driverAt = m.eta, m.eta and now, m.at
    log(ride, now, "assigned", m.eta and ("%s, %d s away"):format(sender, m.eta) or sender)
    out[#out + 1] = { to = sender, msg = { kind = "A", id = ride.id, fare = ride.fare } }
    out[#out + 1] = { to = "CHANNEL", msg = { kind = "G", id = ride.id, reason = "taken" } }
    events[#events + 1] = { "assigned", ride }
end

function handlers.A(st, sender, m, now, out, events)
    local ride, waiting = find(st, m.id, sender)
    if ride and ride.role == "driver" then
        if ride.state == "offered" then
            ride.state, ride.matched = "assigned", now
            ride.fare = m.fare
            log(ride, now, "assigned", sender)
            events[#events + 1] = { waiting and "queued" or "assigned", ride }
            tellLine(st, out)
        end
        return
    end
    -- An answer to an offer we gave up on, or we're busy: let the rider look again.
    out[#out + 1] = { to = sender, msg = { kind = "X", id = m.id, reason = "busy" } }
end

function handlers.D(st, sender, m, now, out, events)
    local ride, waiting = find(st, m.id, sender)
    if ride and ride.role == "driver" and ride.state == "offered" then
        log(ride, now, "lost")
        if waiting then
            table.remove(st.line, waiting)
            tellLine(st, out)
        else
            st.ride = nil
        end
        events[#events + 1] = { "lost", ride }
    end
end

-- How many riders your driver has before you.
function handlers.P(st, sender, m, _, _, events)
    local ride = active(st)
    if ride and ride.role == "rider" and ride.id == m.id and ride.partner == sender then
        ride.ahead = m.ahead
        events[#events + 1] = { "eta", ride }
    end
end

-- The driver's time to the pickup or the destination, and where they are.
function handlers.E(st, sender, m, now, _, events)
    local ride = active(st)
    if not ride or ride.role ~= "rider" or ride.id ~= m.id or ride.partner ~= sender then
        return
    end
    if ride.state == "assigned" or ride.state == "arrived" or ride.state == "riding" then
        ride.eta, ride.etaAt, ride.driverAt = m.eta, m.eta and now, m.at or ride.driverAt
        events[#events + 1] = { "eta", ride }
    end
end

function handlers.S(st, sender, m, now, _, events)
    local ride = active(st)
    if not ride or ride.role ~= "rider" or ride.id ~= m.id or ride.partner ~= sender then
        return
    end
    ride.ahead = nil -- it's your turn, whatever got lost on the way
    if m.state == "riding" and ride.state == "riding" and CASTS[ride.service] then
        ride.stateAt, ride.castFor, ride.castAt = now, nil, nil -- opened again
        events[#events + 1] = { "cast", ride }
    elseif ORDER[m.state] > ORDER[ride.state] and ORDER[ride.state] >= ORDER.assigned then
        ride.state = m.state
        ride.stateAt = now
        ride.castFor, ride.castAt = nil, nil
        ride.eta, ride.etaAt = nil, nil -- the next update counts to the new goal
        log(ride, now, m.state)
        events[#events + 1] = { "state", ride }
        settle(st, events, now)
    end
end

-- The caster's spell is on its way (or stopped), and how many people are ready to click a summon.
function handlers.C(st, sender, m, now, _, events)
    local ride = active(st)
    if not ride or ride.role ~= "rider" or ride.id ~= m.id or ride.partner ~= sender or not CASTS[ride.service] then
        return
    end
    ride.castFor, ride.castAt = m.seconds > 0 and m.seconds or nil, m.seconds > 0 and now or nil
    ride.helpers = m.helpers
    events[#events + 1] = { "cast", ride }
end

-- The rider is through.
function handlers.L(st, sender, m, now, _, events)
    local ride = active(st)
    if not ride or ride.role ~= "driver" or ride.id ~= m.id or ride.partner ~= sender or not CASTS[ride.service] then
        return
    end
    if ORDER[ride.state] >= ORDER.assigned and ORDER[ride.state] < ORDER.dropped then
        ride.state, ride.stateAt = "dropped", now
        ride.castFor, ride.castAt = nil, nil
        log(ride, now, "dropped")
        events[#events + 1] = { "state", ride }
        settle(st, events, now)
    end
end

function handlers.X(st, sender, m, now, out, events)
    local ride, waiting = find(st, m.id, sender)
    if not ride then
        return
    elseif waiting then
        leaveLine(st, waiting, out, events, m.reason, now)
        events[#events + 1] = { "cancelled", ride }
        return
    end
    if m.reason == "busy" and ride.role == "rider" and ride.state == "assigned" then
        -- The driver dropped out before setting off: search again.
        log(ride, now, "driver busy", sender)
        ride.state, ride.partner, ride.partnerFaction, ride.partnerLevel = "searching", nil, nil, nil
        ride.matched, ride.eta, ride.etaAt, ride.driverAt, ride.helpers, ride.ahead = nil, nil, nil, nil, nil, nil
        ride.broadcast = now
        out[#out + 1] = { to = "CHANNEL", msg = R.RequestMessage(ride) }
        events[#events + 1] = { "state", ride }
        return
    end
    close(st, events, "cancelled", now, m.reason == "busy" and "driver" or m.reason)
    events[#events + 1] = { "cancelled", ride }
end

--- A decoded message `m` from `sender` arrived by `dist` ("CHANNEL" or "WHISPER").
function R.Receive(st, sender, dist, m, now, blocked)
    local out, events = {}, {}
    if not sender or sender == st.me or not m or not handlers[m.kind] then
        return out, events
    end
    if (dist == "CHANNEL") ~= (CHANNEL_KINDS[m.kind] == true) then
        return out, events -- requests only on the channel, ride talk only in whispers
    end
    if blocked and blocked[sender] then
        return out, events
    end
    if not R.Allow(st, sender, now) then
        return out, events
    end
    handlers[m.kind](st, sender, m, now, out, events)
    return onward(st, out, events, now)
end

--- Timers: repeat or expire your request, give up on an unanswered offer, forget requests gone quiet.
function R.Tick(st, now)
    local out, events = {}, {}
    local ride = active(st)
    if ride and ride.state == "searching" then
        if now - ride.created >= R.SEARCH_FOR then
            out[#out + 1] = { to = "CHANNEL", msg = { kind = "G", id = ride.id, reason = "expired" } }
            close(st, events, "cancelled", now, "expired")
        elseif now - ride.broadcast >= R.REBROADCAST then
            ride.broadcast = now
            out[#out + 1] = { to = "CHANNEL", msg = R.RequestMessage(ride) }
        end
    elseif ride and ride.state == "offered" and now - ride.updated >= R.OFFER_WAIT then
        log(ride, now, "lost")
        st.ride = nil
        events[#events + 1] = { "lost", ride }
    elseif ride and ride.castAt and now - ride.castAt > ride.castFor + R.CAST_GRACE then
        ride.castFor, ride.castAt = nil, nil -- the word that it stopped got lost
        events[#events + 1] = { "cast", ride }
    end
    for i = #st.line, 1, -1 do
        local waiting = st.line[i]
        if waiting.state == "offered" and now - waiting.updated >= R.OFFER_WAIT then
            log(waiting, now, "lost")
            table.remove(st.line, i)
            events[#events + 1] = { "lost", waiting }
        end
    end
    tellLine(st, out)
    for id, req in pairs(st.open) do
        if now - req.heard >= R.OPEN_FOR then
            st.open[id] = nil
            events[#events + 1] = { "requestGone", req }
        end
    end
    return onward(st, out, events, now)
end
