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
-- Returns: `out`, a list of { to = "CHANNEL" | key, msg = { kind, id, ... } }, and `events`, a list of
-- { name, data } for the window: request, requestGone, assigned, state, lost, cancelled, ended, paid.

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

local ORDER = { searching = 0, offered = 0, assigned = 1, arrived = 2, riding = 3, dropped = 4, done = 5 }
R.ORDER = ORDER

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

--- Ask for a ride. `req`: { fare (copper), from, to, faction, level }. Nil, reason when you already have a ride.
function R.Request(st, req, now)
    if active(st) then
        return nil, "You already have a ride."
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
-- `settings.otherFaction`, and paying at least `settings.minFare`.
function R.Visible(req, settings, myFaction, blocked)
    if blocked and blocked[req.sender] then
        return false
    end
    if not settings.otherFaction and req.faction ~= myFaction then
        return false
    end
    return (req.fare or 0) >= (settings.minFare or 0)
end

--- Offer to drive open request `id`. `me`: { faction, level }.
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
    }
    log(ride, now, "offered", HH.Money(ride.fare))
    st.ride = ride
    return { { to = req.sender, msg = { kind = "O", id = id, faction = me.faction, level = me.level } } }, {}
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
    log(ride, now, "assigned", sender)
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

function handlers.S(st, sender, m, now, _, events)
    local ride = active(st)
    if not ride or ride.role ~= "rider" or ride.id ~= m.id or ride.partner ~= sender then
        return
    end
    if ORDER[m.state] > ORDER[ride.state] and ORDER[ride.state] >= ORDER.assigned then
        ride.state = m.state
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
        ride.matched = nil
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
