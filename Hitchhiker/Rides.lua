-- Hitchhiker/Rides.lua
-- The ride state machine, for both seats. Pure: every call takes the time and returns what to send and what
-- happened, so tests/run_tests.lua drives whole rides between fake players without a client.
--
-- One ride at a time, as rider or driver:
--
--   rider   searching -> assigned -> arrived -> riding -> dropped -> done
--   driver  offered   -> assigned -> arrived -> riding -> dropped -> done
--
-- and either can end as cancelled from any state before done. The rider broadcasts the request on the ride channel
-- until a driver offers; the first offer wins and every later one is declined. The driver moves the ride forward
-- (arrived at the pickup, rider aboard, dropped off); the rider's copy follows. A ride is done once it is dropped
-- off and the fare is paid, or when either side presses Finish.
--
-- Fares have a floor set by the trip's length (R.MinFare), worked out from the request's two places so every copy
-- agrees: a rider can't ask for less, and a driver's copy hides any request that does. The driver's copy tells the
-- rider how long until pickup (in the offer, then every so often) and, once aboard, how long to the destination.
--
-- Returns: `out`, a list of { to = "CHANNEL" | key, msg = { kind, id, ... } }, and `events`, a list of
-- { name, data } for the window: request, requestGone, assigned, state, eta, lost, cancelled, ended, paid.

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
R.ETA_EVERY = 20 -- seconds between the driver's time-to-pickup (or to-destination) updates
R.BASE_FARE = 1000 -- copper: the floor for any ride (10 silver)
R.PER_YARDS, R.PER_FARE = 200, 100 -- plus this much copper (1 silver) per this many yards, pickup to destination
R.FAR_FARE = 5000 -- copper added when the destination is on another continent (50 silver)

local ORDER = { searching = 0, offered = 0, assigned = 1, arrived = 2, riding = 3, dropped = 4, done = 5 }
R.ORDER = ORDER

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

local CHANNEL_KINDS = { R = true, G = true }

function R.New(me)
    return { me = me, ride = nil, open = {}, heard = {} }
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

--- Ask for a ride. `req`: { fare (copper), min (the fare floor, HH.MinFare), from, to, faction, level }. Nil,
-- reason when you already have a ride or the fare is under the floor.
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
        fare = req.fare,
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
        kind = "R", id = ride.id, fare = ride.fare, faction = ride.faction, level = ride.level,
        from = ride.from, to = ride.to,
    }
end

---------------------------------------------------------------------------
-- Driver
---------------------------------------------------------------------------

--- Whether an open request shows for you: not yours, not from someone you blocked, your faction unless
-- `settings.otherFaction`, paying at least `settings.minFare` and at least the trip's floor (`req.min`, which
-- Comm.lua works out when the request arrives).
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
    return (req.fare or 0) >= (settings.minFare or 0)
end

--- Offer to drive open request `id`. `me`: { faction, level, eta (seconds to the pickup, or nil), at (your
-- place) }.
function R.Offer(st, id, me, now)
    if active(st) then
        return nil, "Finish your current ride first."
    end
    local req = st.open[id]
    if not req then
        return nil, "That request is gone."
    end
    st.open[id] = nil
    local ride = {
        id = id,
        role = "driver",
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
    st.ride = ride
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
    ride.eta, ride.etaAt, ride.etaSent = nil, nil, nil -- Comm.lua sends the time to the next goal right away
    log(ride, now, state)
    local events = { { "state", ride } }
    local out = { { to = ride.partner, msg = { kind = "S", id = ride.id, state = state } } }
    settle(st, events, now)
    return out, events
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
    return {}, events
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
    return {}, events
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
        id = m.id, sender = sender, fare = m.fare, faction = m.faction, level = m.level, from = m.from, to = m.to,
        seen = now, heard = now,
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
    local ride = active(st)
    if ride and ride.role == "driver" and ride.id == m.id and ride.partner == sender then
        if ride.state == "offered" then
            ride.state, ride.matched = "assigned", now
            ride.fare = m.fare
            log(ride, now, "assigned", sender)
            events[#events + 1] = { "assigned", ride }
        end
        return
    end
    -- An answer to an offer we gave up on, or we're busy: let the rider look again.
    out[#out + 1] = { to = sender, msg = { kind = "X", id = m.id, reason = "busy" } }
end

function handlers.D(st, sender, m, now, _, events)
    local ride = active(st)
    if ride and ride.role == "driver" and ride.state == "offered" and ride.id == m.id and ride.partner == sender then
        log(ride, now, "lost")
        st.ride = nil
        events[#events + 1] = { "lost", ride }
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
    if ORDER[m.state] > ORDER[ride.state] and ORDER[ride.state] >= ORDER.assigned then
        ride.state = m.state
        ride.eta, ride.etaAt = nil, nil -- the next update counts to the new goal
        log(ride, now, m.state)
        events[#events + 1] = { "state", ride }
        settle(st, events, now)
    end
end

function handlers.X(st, sender, m, now, out, events)
    local ride = active(st)
    if not ride or ride.id ~= m.id or ride.partner ~= sender then
        return
    end
    if m.reason == "busy" and ride.role == "rider" and ride.state == "assigned" then
        -- The driver dropped out before setting off: search again.
        log(ride, now, "driver busy", sender)
        ride.state, ride.partner, ride.partnerFaction, ride.partnerLevel = "searching", nil, nil, nil
        ride.matched, ride.eta, ride.etaAt, ride.driverAt = nil, nil, nil, nil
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
    return out, events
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
    end
    for id, req in pairs(st.open) do
        if now - req.heard >= R.OPEN_FOR then
            st.open[id] = nil
            events[#events + 1] = { "requestGone", req }
        end
    end
    return out, events
end
