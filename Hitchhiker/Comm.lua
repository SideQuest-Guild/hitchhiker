-- Hitchhiker/Comm.lua
-- Carries Rides.lua's messages: the ride channel for requests, whispers for everything between one rider and one
-- driver. All hidden addon messages (prefix "Hitchhiker"); nothing shows in chat.
--
-- The ride channel is a custom chat channel every copy joins a few seconds after login, then takes out of every
-- chat window so it stays invisible. Custom channels can be locked by whoever creates them first, so when the first
-- name won't let us in, every copy moves on to the same next name.
--
-- The game numbers channels in the order they're joined, taking the lowest free number. So the ride channel is
-- joined as a temporary channel (the client doesn't rejoin it by itself at the next login, ahead of General), and
-- once in, it's moved behind every other channel: General stays /1, Trade /2 and so on, even when the game joins
-- them after us (logging in, changing zones).
--
-- Seats: HH.state is yours. In developer mode (HH.Debug) a second one, HH.test, is the test driver: your own
-- requests reach it and it can take them, so one client plays both sides of a ride. Its messages never leave the
-- client; they go through the wire format and back (Protocol.lua) so the test exercises it.
--
-- The actions the window calls (HH.Request, HH.Offer, HH.Advance, HH.Cancel, HH.Finish, HH.Paid) live here, so
-- that what they return is always sent and announced the same way. Each takes the seat last (default: yours).

local _, ns = ...
local HH = ns.HH
local P, R, Net = ns.Protocol, ns.Rides, ns.Network

-- Who to ignore: those you blocked and those an admin banned (Network.lua). Rides.lua reads it like a table.
HH.Shunned = setmetatable({}, {
    __index = function(_, key)
        return HH.db and (HH.db.blocked[key] or (Net.IsBanned(key) and { banned = true })) or nil
    end,
})
local NET_KINDS = { V = true, Y = true, K = true, B = true } -- Network.lua's messages, all on the channel

HH.CHANNELS = { "HitchhikerRides", "HitchhikerRides2", "HitchhikerRides3" }
HH.TEST_KEY = "Test-Driver" -- the test driver's name, as your seat sees it
local JOIN_DELAY = 8 -- seconds after login: let the game take General, Trade and the rest first
local JOIN_CHECK = 3 -- seconds to wait before deciding a join failed
local SEND_GAP = 0.25 -- seconds between our messages
local LOOP_DELAY = 0.4 -- seconds a message between your two seats takes, like a real whisper
local TICK = 5
local LOG_MAX = 300

HH.state = nil -- your seat (Rides.lua state), made at login
HH.test = nil -- the test driver's seat, in developer mode
HH.samples = {} -- developer mode's sample riders (Sample.lua): key -> seat, played here like the test driver
HH.log = {} -- developer mode: every message in and out, newest last
local channel = { name = nil, index = nil, tries = 0 }
local queue, sending = {}, false

function HH.Connected()
    return channel.index ~= nil
end

function HH.ChannelName()
    return channel.name, channel.index
end

local function now()
    return GetServerTime()
end
HH.Now = now -- the clock rides run on (ride.etaAt and the log's times)

--- Developer mode's message log: `dir` is "in", "out" or "test", `text` the wire text.
function HH.Log(dir, dist, who, text, note)
    if not HH.Debug() then
        return
    end
    local log = HH.log
    if #log >= LOG_MAX then
        table.remove(log, 1)
    end
    log[#log + 1] = { t = now(), dir = dir, dist = dist, who = who, text = text, note = note }
    HH.Fire("Log")
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------

local RESULT = Enum and Enum.SendAddonMessageResult or {}
local RETRY = {
    [RESULT.AddonMessageThrottle or 3] = true,
    [RESULT.ChannelThrottle or 8] = true,
}
local RESULT_NAME = {}
for name, value in pairs(RESULT) do
    RESULT_NAME[value] = name
end

local function sendOne(item)
    local text = P.Encode(item.msg)
    if not text then
        return true
    end
    local ok, result
    if item.to == "CHANNEL" then
        if not channel.index then
            return true -- not on the channel yet; the rider's request repeats once we are
        end
        ok, result = pcall(C_ChatInfo.SendAddonMessage, P.PREFIX, text, "CHANNEL", tostring(channel.index))
    else
        ok, result = pcall(C_ChatInfo.SendAddonMessage, P.PREFIX, text, "WHISPER", item.to)
    end
    HH.Log("out", item.to == "CHANNEL" and "CHANNEL" or "WHISPER", item.to, text,
        ok and (RESULT_NAME[result] or tostring(result)) or ("error: " .. tostring(result)))
    if ok and RETRY[result] and (item.tries or 0) < 3 then
        item.tries = (item.tries or 0) + 1
        return false
    end
    return true
end

local function pump()
    local item = queue[1]
    if not item then
        sending = false
        return
    end
    if sendOne(item) then
        table.remove(queue, 1)
        C_Timer.After(SEND_GAP, pump)
    else
        C_Timer.After(1, pump) -- throttled: try the same message again in a second
    end
end

local apply

-- The client-played seat named `key`, if any: the test driver or a sample rider. Never a real player.
local function localSeat(key)
    if key == nil then
        return nil
    end
    return (key == HH.TEST_KEY and HH.test) or HH.samples[key]
end
HH.LocalSeat = localSeat

-- A message between seats this client plays: encoded and decoded like a real one, delivered a moment later.
local function loop(item, toSeat, sender, dist)
    local text = P.Encode(item.msg)
    local m = text and P.Decode(text)
    HH.Log("test", dist, sender .. " > " .. (toSeat == HH.state and "you" or toSeat.me), text or "?")
    if not m then
        return
    end
    C_Timer.After(LOOP_DELAY, function()
        if toSeat == HH.state or localSeat(toSeat.me) == toSeat then -- a seat cleared meanwhile hears nothing
            apply(toSeat, R.Receive(toSeat, sender, dist, m, now(), HH.Shunned))
        end
    end)
end

local function send(seat, out)
    local me = HH.state and HH.state.me
    for _, item in ipairs(out or {}) do
        if item.delay and item.delay > 0 then
            local later = item.delay
            item.delay = nil
            C_Timer.After(later, function()
                send(seat, { item })
            end)
        elseif seat ~= HH.state then -- the test driver or a sample rider: it only ever talks to you
            if item.to == me then
                loop(item, HH.state, seat.me, "WHISPER")
            elseif item.to == "CHANNEL" and seat ~= HH.test then
                loop(item, HH.state, seat.me, "CHANNEL") -- a sample rider's request
            end
        elseif localSeat(item.to) then
            loop(item, localSeat(item.to), me, "WHISPER")
        else
            if item.to == "CHANNEL" and HH.test then
                loop(item, HH.test, me, "CHANNEL") -- your request reaches your test driver too
            end
            queue[#queue + 1] = item
        end
    end
    if not sending and queue[1] then
        sending = true
        pump()
    end
end

-- Send what a Rides.lua call on `seat` returned, and tell the window what happened.
apply = function(seat, out, events)
    send(seat, out)
    for _, e in ipairs(events or {}) do
        local ride = e[2]
        if ride and (seat ~= HH.state or localSeat(ride.partner) or localSeat(ride.sender)) then
            ride.test = true
            ride.sample = (HH.samples[seat.me] or HH.samples[ride.partner or ""] or HH.samples[ride.sender or ""])
                and true or nil
        end
        if seat == HH.test and (e[1] == "request" or e[1] == "requestGone") then
            ride.own = true -- an open request the test driver heard: your own
        end
        if e[1] == "request" then
            ride.min = HH.MinFare(ride.from, ride.to) -- the trip's floor, as this copy works it out
            if seat == HH.state and not ride.test then
                send(seat, Net.Answer(ride.sender, now())) -- what you think of this rider, for the drivers
            end
        end
        if e[1] == "state" and ride.state == "dropped" and HH.samples[seat.me] == seat then
            local amount = (ride.fare or 0) + (seat.tip or 0)
            C_Timer.After(3, function() -- a sample rider pays at drop-off, with its tip; no gold moves
                local yours = HH.state.ride
                if HH.samples[seat.me] == seat and seat.ride == ride and yours and yours.partner == seat.me then
                    HH.Paid(amount, seat)
                    HH.Paid(amount, HH.state)
                end
            end)
        end
        if e[1] == "assigned" and seat == HH.state and ride.role == "rider" and not ride.test then
            send(seat, Net.Ask(ride.partner)) -- what everyone thinks of your driver
        end
        if e[1] == "ended" and ride.matched and HH.Record and seat == HH.state then
            HH.Record(ride)
        end
        HH.Fire("Ride", e[1], ride, seat)
    end
    HH.Fire("Changed")
end
HH.Apply = apply

---------------------------------------------------------------------------
-- Actions (the window's buttons). Each returns true, or false and a reason to show.
---------------------------------------------------------------------------

local function act(seat, out, events)
    if not out then
        return false, events -- events is the reason here
    end
    apply(seat, out, events)
    return true
end

local function seatOf(seat)
    return seat or HH.state
end

--- Ask for a ride to `to` (a place) paying `fare` copper, picked up where you stand. The fare can't be under the
-- trip's floor (HH.MinFare), so both places need a map position.
function HH.Request(fare, to)
    if not channel.index and not HH.test then
        return false, "Not connected to the ride channel yet."
    end
    if Net.IsBanned(HH.state.me) then
        return false, "This character is banned from Hitchhiker."
    end
    local from = HH.Here()
    if not from.map then
        return false, "The game won't say where you are here. Step outside and try again."
    elseif not (to and to.map) then
        return false, "Pick where you're going on the map: ctrl-click the world map, then Use map pin."
    end
    return act(HH.state, R.Request(HH.state, {
        fare = fare, min = HH.MinFare(from, to), from = from, to = to, faction = HH.Faction(),
        level = UnitLevel("player"),
    }, now()))
end

function HH.Offer(id, seat)
    seat = seatOf(seat)
    if seat == HH.state and Net.IsBanned(HH.state.me) then
        return false, "This character is banned from Hitchhiker."
    end
    local req = seat and seat.open[id]
    local eta = req and HH.Estimate(nil, req.from)
    return act(seat, R.Offer(seat, id, {
        faction = HH.Faction(), level = UnitLevel("player"), eta = eta, at = HH.Here(),
    }, now()))
end

--- Your stars and report for a finished ride, shared with every copy (Network.lua). Nothing for a test ride.
function HH.ShareVote(ride)
    if HH.state then
        send(HH.state, Net.Share(ride, now(), HH.state.me))
    end
end

--- Admins: ban or unban `who` for every copy.
function HH.Ban(who, on)
    if HH.IsSample and HH.IsSample(who) then
        return false, "That's a made-up sample player: nothing to ban."
    end
    return act(HH.state, Net.Ban(who, on, now(), HH.state.me))
end

--- Ask the channel what everyone thinks of `who`; answers come in over the next few seconds.
function HH.AskAbout(who)
    send(HH.state, Net.Ask(who))
    return true
end

-- As driver, tell the rider how long until you're there (or, once they're aboard, at the destination): every
-- R.ETA_EVERY seconds, and right after each step.
local function sendEta(seat, force)
    local ride = seat and R.Active(seat)
    if not ride or ride.role ~= "driver" or not (ride.state == "assigned" or ride.state == "riding") then
        return
    end
    if not force and ride.etaSent and now() - ride.etaSent < R.ETA_EVERY then
        return
    end
    local goal = HH.Goal(ride)
    apply(seat, R.Eta(seat, HH.Estimate(nil, goal), HH.Here(), now()))
end

function HH.Advance(state, seat)
    seat = seatOf(seat)
    local ok, why = act(seat, R.Advance(seat, state, now()))
    if ok then
        sendEta(seat, true)
    end
    return ok, why
end

function HH.Cancel(seat)
    seat = seatOf(seat)
    return act(seat, R.Cancel(seat, now()))
end

function HH.Finish(seat)
    seat = seatOf(seat)
    return act(seat, R.Finish(seat, now()))
end

function HH.Paid(copper, seat)
    seat = seatOf(seat)
    return act(seat, R.Paid(seat, copper, now()))
end

function HH.Ride(seat)
    seat = seatOf(seat)
    return seat and R.Active(seat)
end

--- Open requests for the Drive tab and the popup, newest first. Normally those that pass your filters; in developer
-- mode every one, each with `filtered` saying what would hide it, and your own (for the test driver) with `own`.
function HH.OpenRequests()
    local list, settings, debug = {}, HH.db.settings, HH.Debug()
    for _, req in pairs(HH.state and HH.state.open or {}) do
        local visible = R.Visible(req, settings, HH.Faction(), HH.Shunned)
        if visible or debug then
            req.filtered = not visible and HH.WhyHidden(req) or nil
            list[#list + 1] = req
        end
    end
    for _, req in pairs(debug and HH.test and HH.test.open or {}) do
        req.own = true
        list[#list + 1] = req
    end
    table.sort(list, function(a, b)
        return a.seen > b.seen
    end)
    return list
end

--- Why your filters hide `req`: "banned", "blocked", "other faction" or a fare under a minimum.
function HH.WhyHidden(req)
    if Net.IsBanned(req.sender) then
        return "banned"
    elseif HH.db.blocked[req.sender] then
        return "blocked"
    elseif not HH.db.settings.otherFaction and req.faction ~= HH.Faction() then
        return "other faction"
    elseif req.min and (req.fare or 0) < req.min then
        return "under the trip's minimum " .. HH.Money(req.min)
    end
    return "fare under your minimum"
end

--- The seat a request is taken from: the test driver's for your own, yours otherwise.
function HH.SeatFor(req)
    return req.own and HH.test or HH.state
end

--- Developer mode: sample rider `key` (Sample.lua), played by this client, asks for a ride with `req` (as
-- R.Request takes it) and pays `tip` on top at drop-off. Its messages never leave the client.
function HH.SampleRequest(key, req, tip)
    if not (HH.state and HH.Debug()) then
        return false, "Developer mode only."
    end
    local seat = HH.samples[key] or R.New(key)
    HH.samples[key] = seat
    seat.tip = tip
    return act(seat, R.Request(seat, req, now()))
end

--- Developer mode: the sample riders leave; any ride they have is cancelled.
function HH.DropSampleSeats()
    for key, seat in pairs(HH.samples) do
        if R.Active(seat) then
            apply(seat, R.Cancel(seat, now()))
        end
        HH.samples[key] = nil
    end
end

--- Developer mode on or off: the test driver seat comes and goes with it, and the sample riders go with it.
function HH.UpdateTestSeat()
    if HH.Debug() and HH.state then
        HH.test = HH.test or R.New(HH.TEST_KEY)
    else
        if HH.test and R.Active(HH.test) then
            apply(HH.test, R.Cancel(HH.test, now()))
        end
        HH.test = nil
        HH.DropSampleSeats()
    end
    HH.Fire("Changed")
end

---------------------------------------------------------------------------
-- The ride channel
---------------------------------------------------------------------------

-- Keep the channel out of every chat window, so its (empty) traffic and join notices never show.
local function hideChannel(name)
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        local frame = _G["ChatFrame" .. i]
        if frame and frame.RemoveChannel then
            pcall(frame.RemoveChannel, frame, name)
        end
    end
end

local join

-- Every channel number in use, lowest first.
local function channelNumbers()
    local list, numbers = { pcall(GetChannelList) }, {}
    if not table.remove(list, 1) then
        return numbers
    end
    for i = 1, #list, 3 do -- number, name, disabled
        local n = HH.Readable(list[i])
        if type(n) == "number" then
            numbers[#numbers + 1] = n
        end
    end
    table.sort(numbers)
    return numbers
end

-- One step of moving the ride channel to the back: swap it with the next channel after it. The rest keep their
-- order and each move up a number, so General goes back to /1. The game confirms with CHANNEL_UI_UPDATE, which
-- calls this again until the ride channel is last.
local function moveBack()
    local mine = channel.index
    if not mine or not (C_ChatInfo and C_ChatInfo.SwapChatChannelsByChannelIndex) then
        return
    end
    for _, n in ipairs(channelNumbers()) do
        if n > mine then
            pcall(C_ChatInfo.SwapChatChannelsByChannelIndex, mine, n)
            HH.Log("in", "CHANNEL", channel.name, "", ("moved from /%d behind /%d"):format(mine, n))
            return
        end
    end
end

local function checkJoin()
    local index = GetChannelName(channel.name)
    index = HH.Readable(index)
    if type(index) == "number" and index > 0 then
        channel.index = index
        hideChannel(channel.name)
        HH.Log("in", "CHANNEL", channel.name, "", "joined as channel " .. index)
        moveBack()
        local ride = HH.Ride()
        if ride and ride.state == "searching" then
            send(HH.state, { { to = "CHANNEL", msg = R.RequestMessage(ride) } })
        end
        if not channel.replayed then
            channel.replayed = true
            send(HH.state, Net.Replay(HH.state.me)) -- admins: every ban again, for copies that missed them
        end
        HH.Fire("Changed")
        return
    end
    HH.Log("in", "CHANNEL", channel.name, "", "couldn't join")
    channel.tries = channel.tries + 1
    if channel.tries < #HH.CHANNELS then
        join()
    else
        HH.Fire("Changed")
    end
end

join = function()
    channel.name = HH.CHANNELS[channel.tries + 1]
    channel.index = nil
    pcall(JoinTemporaryChannel, channel.name)
    C_Timer.After(JOIN_CHECK, checkJoin)
end

-- Earlier versions joined for good, so the client rejoined the ride channel at login, ahead of General. Once per
-- character: leave it, so this session's temporary join is the only one.
local function forgetOldJoin()
    local me = HH.UnitKey("player") or "?"
    HH.db.temporaryChannel = type(HH.db.temporaryChannel) == "table" and HH.db.temporaryChannel or {}
    if HH.db.temporaryChannel[me] then
        return false
    end
    HH.db.temporaryChannel[me] = true
    local left = false
    for _, name in ipairs(HH.CHANNELS) do
        local n = HH.Readable(GetChannelName(name))
        if type(n) == "number" and n > 0 then
            pcall(LeaveChannelByName, name)
            left = true
        end
    end
    return left
end

local function start()
    if forgetOldJoin() then
        C_Timer.After(2, join) -- let the leave go through first
    else
        join()
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local handlers = {}

function handlers.ADDON_LOADED(name)
    if name ~= "Hitchhiker" then
        return
    end
    HH.InitDB()
end

function handlers.PLAYER_LOGIN()
    HH.state = R.New(HH.UnitKey("player"))
    Net.Prune(now())
    C_ChatInfo.RegisterAddonMessagePrefix(P.PREFIX)
    C_Timer.After(JOIN_DELAY, start)
    C_Timer.After(JOIN_DELAY, HH.UpdateTestSeat) -- Battle.net answers BNGetInfo by then
    C_Timer.NewTicker(TICK, function()
        apply(HH.state, R.Tick(HH.state, now()))
        sendEta(HH.state)
        if HH.test then
            apply(HH.test, R.Tick(HH.test, now()))
            sendEta(HH.test)
        end
        for _, seat in pairs(HH.samples) do
            apply(seat, R.Tick(seat, now()))
        end
    end)
end

function handlers.CHAT_MSG_ADDON(prefix, text, dist, sender)
    if prefix ~= P.PREFIX or not HH.state then
        return
    end
    if dist == "CHANNEL" or dist == "WHISPER" then
        text = HH.Readable(text)
        local m = P.Decode(text)
        local who = HH.Key(sender)
        if who ~= HH.state.me then
            HH.Log("in", dist, who or "?", text or "?", m and nil or "not understood")
        end
        if m and who and NET_KINDS[m.kind] then
            if dist == "CHANNEL" and who ~= HH.state.me and R.Allow(HH.state, who, now()) then
                send(HH.state, Net.Heard(who, m, now(), HH.state.me))
            end
        elseif m and who then
            apply(HH.state, R.Receive(HH.state, who, dist, m, now(), HH.Shunned))
        end
    end
end

-- The channel's number changes when you join or leave others; keep ours current.
function handlers.CHANNEL_UI_UPDATE()
    if not channel.name then
        return
    end
    local index = HH.Readable(GetChannelName(channel.name))
    channel.index = (type(index) == "number" and index > 0) and index or nil
    moveBack() -- a channel the game joined after ours (a new zone's General) goes ahead of it
end

local events = CreateFrame("Frame")
for event in pairs(handlers) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(_, event, ...)
    handlers[event](...)
end)
HH.CommHandlers = handlers -- the tests call these directly
