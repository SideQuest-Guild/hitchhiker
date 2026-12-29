-- Hitchhiker/Comm.lua
-- Carries every message: what's for everyone (P.BROADCAST: requests, who's on duty, ratings) on the ride channel,
-- and whispers for everything between one rider and one driver. All hidden addon messages (prefix "Hitchhiker");
-- nothing shows in chat.
--
-- Live Forever realms have been seen to refuse addon messages in custom channels: the send says it worked, and nobody
-- gets it. The game echoes a delivered channel message back to its sender, so a message with no echo within ECHO_WAIT
-- seconds means the channel is mute. From then on this copy whispers instead: to everyone in the channel's member
-- list (they all run Hitchhiker) and to the guild. A request goes first to those on duty for it, so it reaches the
-- people who can take it before the game's send limit slows it down. Every RETEST seconds one message goes out both
-- ways, and an echo switches back to the channel.
--
-- An echo only proves the channel works where you are, and Forever splits each server into layers. So a working channel
-- isn't trusted to reach everyone either:
--
--   * Your copy remembers who it has heard Hitchhiker from (HH.db.peers). Asking who's on duty also whispers a few of
--     those the channel has been silent about. They answer for themselves, and name others on duty they've heard (N).
--   * A name is only a hint. Your copy whispers each one the same question and lists them on their own answer, so
--     nobody can put a player on duty but that player. Names count only from someone you asked a moment ago.
--   * A request is also whispered to those on duty for it who were never heard on your channel.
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
-- The actions the window calls (HH.Request, HH.Offer, HH.Advance, HH.Landed, HH.Cancel, HH.Finish, HH.Paid) live
-- here, so that what they return is always sent and announced the same way. Each takes the seat last (default: yours).

local _, ns = ...
local HH = ns.HH
local P, R, Net = ns.Protocol, ns.Rides, ns.Network
local S, D, E, B = ns.Services, ns.Directory, ns.Elsewhere, ns.Booking

-- Who to ignore: those you blocked and those an admin banned (Network.lua). Rides.lua reads it like a table.
HH.Shunned = setmetatable({}, {
    __index = function(_, key)
        return HH.db and (HH.db.blocked[key] or (Net.IsBanned(key) and { banned = true })) or nil
    end,
})
local NET_KINDS = { V = true, Y = true, K = true, B = true } -- Network.lua's messages

HH.CHANNELS = { "HitchhikerRides", "HitchhikerRides2", "HitchhikerRides3" }
HH.TEST_KEY = "Test-Driver" -- the test driver's name, as your seat sees it
local JOIN_DELAY = 8 -- seconds after login: let the game take General, Trade and the rest first
local JOIN_CHECK = 3 -- seconds to wait before deciding a join failed
local SEND_GAP = 0.25 -- seconds between our messages
local LOOP_DELAY = 0.4 -- seconds a message between your two seats takes, like a real whisper
local TICK = 5
local LOG_MAX = 300
local ECHO_WAIT = 6 -- seconds a channel message has to come back to us
local RETEST = 600 -- seconds a mute channel is left alone before it's tried again
local ROSTER_FOR = 60 -- seconds the channel's member list is trusted
local PEERS_MAX = 60 -- most players one message is whispered to
local TRIES = 8 -- sends of one message the game throttles before we give up on it
local GONE_FOR = 600 -- seconds a player the game says isn't on gets no whispers
local WHISPERED_FOR = 30 -- seconds after our whisper that its "No player named" line is ours to hide
local NEAR_FOR = 600 -- seconds since a player was heard on the channel that it's trusted to reach them
local PEERS_KEPT, PEERS_FOR = 80, 14 * 86400 -- players remembered to ask, and seconds after we last heard them
local ASK_PEERS, ASK_NAMES = 6, 5 -- of them asked at once, and of the names one answer brings...
local ASK_ROUND = 15 -- ...and of all the names your asking around brings
local ASK_AGAIN = 600 -- seconds before the same player is asked again
local NAMES_FOR = 60 -- seconds after we ask around that names count
local LISTEN_FOR = 900 -- seconds after login, or after you last looked for someone, that we listen to other services
local ASK_FOR = 90 -- seconds after you last looked for someone that we ask around other services' people
local REJOIN = 60 -- seconds before a channel we left, or that wouldn't let us in, is tried again
local FORGET = 60 -- seconds between clearing out old notes on who was heard and asked

HH.state = nil -- your seat (Rides.lua state), made at login
HH.test = nil -- the test driver's seat, in developer mode
HH.samples = {} -- developer mode's sample riders (Sample.lua): key -> seat, played here like the test driver
HH.log = {} -- the Debug tab's messages in and out, newest last; kept over a /reload (HH.db.log)
-- mute: nil not known yet, true our messages don't come back, false they do. waiting: { msgs } sent and not heard back.
local channel = { name = nil, index = nil, tries = 0, mute = nil, waiting = nil, members = {}, membersAt = nil }
local whispered, gone = {}, {} -- key -> when we last whispered them; when the game said they aren't on
local near, asked = {}, {} -- key -> when the channel brought them; when we asked who's on duty
local round = { at = 0, left = 0, named = {} } -- our last asking around: when, names left to ask, who has named some
local answeredNames = {} -- key -> when we last answered their question
-- source key (Elsewhere.lua) -> channel name -> { at (when we joined), heard (when it last spoke), joined }
local listening = {}
local tried = {} -- channel name -> when we gave up on it
local listenUntil = 0 -- when we leave those channels again, unless you look for someone before
local askUntil = 0 -- when we stop asking other services' people, unless you look for someone before
local crowded = false -- you're in so many channels that there's none to spare for another
local queue, sending = {}, false
local held -- start or join, put off while the game blocks channel joins; run once it allows them

function HH.Connected()
    return channel.index ~= nil
end

--- True while messages for everyone go by whisper, because the channel delivers nothing.
function HH.Mute()
    return channel.mute == true
end

--- True while the ride channel join waits for the game to allow it (combat, an instance).
function HH.JoinHeld()
    return held ~= nil
end

function HH.ChannelName()
    return channel.name, channel.index
end

local function now()
    return GetServerTime()
end
HH.Now = now -- the clock rides run on (ride.etaAt and the log's times)

--- The Debug tab's message log, kept whether or not developer mode is on, so there's something to look back at: `dir`
--- is "in", "out" or "test", `text` the wire text.
function HH.Log(dir, dist, who, text, note)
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
    [RESULT.AddOnMessageLockdown or 11] = true,
}
local RESULT_NAME = {}
for name, value in pairs(RESULT) do
    RESULT_NAME[value] = name
end

local muted -- forward: the channel didn't deliver `msg`

local function sendOne(item)
    local text = item.raw or P.Encode(item.msg)
    if not text or (gone[item.to] and now() - gone[item.to] < GONE_FOR) then
        return true
    end
    local dist, target = "WHISPER", item.to
    if item.to == "CHANNEL" then
        if not channel.index then
            return true -- not on the channel yet; the rider's request repeats once we are
        end
        dist, target = "CHANNEL", tostring(channel.index)
    elseif item.to == "GUILD" then
        dist, target = "GUILD", nil
    end
    if dist == "CHANNEL" and channel.waiting then
        table.insert(channel.waiting, item.msg)
    elseif dist == "CHANNEL" then -- before the send: the echo can come back inside it
        local waiting = { item.msg }
        channel.waiting = waiting
        C_Timer.After(ECHO_WAIT, function()
            if channel.waiting == waiting then
                muted()
            end
        end)
    end
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, item.prefix or P.PREFIX, text, dist, target)
    HH.Log("out", dist, item.to, text, ok and (RESULT_NAME[result] or tostring(result))
        or ("error: " .. tostring(result)))
    if ok and RETRY[result] and (item.tries or 0) < TRIES then
        item.tries = (item.tries or 0) + 1
        if dist == "CHANNEL" and channel.waiting then -- it never went out, so there's no echo to wait for
            table.remove(channel.waiting)
            if not channel.waiting[1] then
                channel.waiting = nil
            end
        end
        return false
    end
    if dist == "WHISPER" then
        whispered[item.to] = now()
    end
    return true
end

local function pump()
    local item = table.remove(queue, 1)
    if not item then
        sending = false
        return
    end
    if sendOne(item) then
        C_Timer.After(SEND_GAP, pump)
    else
        table.insert(queue, 1, item)
        C_Timer.After(1, pump) -- throttled: try the same message again in a second
    end
end

-- Start on the queue, unless it's already going.
local function kick()
    if not sending and queue[1] then
        sending = true
        pump()
    end
end

-- Adds `item` to the queue: one player's ride before anything for everyone.
local function enqueue(item)
    local at = #queue + 1
    if not item.bulk then
        while at > 1 and queue[at - 1].bulk do
            at = at - 1
        end
    end
    table.insert(queue, at, item)
end

--- Whispers `text` to `key` with another addon's `prefix`: a booking (Booking.lua).
function HH.SendOther(prefix, key, text)
    enqueue({ to = key, raw = text, prefix = prefix })
    kick()
end

-- A few more of those another service's people are known by, asked by whisper while you're looking: that reaches every
-- layer. Not on top of a queue that's already behind.
local function askElsewhere()
    local t = now()
    if t >= askUntil or #queue > 4 or HH.Restricted() then
        return
    end
    for _, src in ipairs(E.SOURCES) do
        if src.question and E.On(src.key) then
            for _, key in ipairs(E.Ask(t)) do
                enqueue({ to = key, raw = src.question, prefix = src.prefix, bulk = true })
            end
        end
    end
    kick()
end

---------------------------------------------------------------------------
-- Everyone, one whisper at a time (the channel is mute)
---------------------------------------------------------------------------

-- The channel's place in the client's own channel list, which its member list is asked for by.
local function displayIndex()
    for i = 1, GetNumDisplayChannels() or 0 do
        local name, header, _, _, count = GetChannelDisplayInfo(i)
        name = HH.Readable(name)
        if not header and type(name) == "string" and name:lower() == channel.name:lower() then
            return i, tonumber(HH.Readable(count)) or 0
        end
    end
    return nil
end

local function readRoster()
    local index, count = displayIndex()
    if not index then
        return
    end
    local members = {}
    for i = 1, count do
        local key = HH.Key(C_ChatInfo.GetChannelRosterInfo(index, i))
        if key and key ~= (HH.state and HH.state.me) then
            members[#members + 1] = key
        end
    end
    channel.members, channel.membersAt = members, now()
end

-- Ask the game for the member list (CHANNEL_ROSTER_UPDATE answers). It's asked for by selecting the channel, so the
-- player's own pick in the chat channel window is put back a second later.
local function askRoster()
    local index = displayIndex()
    if not index then
        return
    end
    local picked = HH.Readable(GetSelectedDisplayChannel())
    pcall(SetSelectedDisplayChannel, index)
    if type(picked) == "number" and picked > 0 and picked ~= index then
        C_Timer.After(1, function()
            pcall(SetSelectedDisplayChannel, picked)
        end)
    end
end

-- Who `msg` should reach, those who can act on it first. `scope` narrows it: "duty" for everyone on duty, or one key.
local function audience(msg, scope)
    local list, seen = {}, { [HH.state.me] = true }
    for key in pairs(msg.told or {}) do
        seen[key] = true -- whispered already, before the channel turned out to be mute
    end
    local function add(keys)
        for _, key in ipairs(keys) do
            if not seen[key] and #list < PEERS_MAX then
                seen[key] = true
                list[#list + 1] = key
            end
        end
    end
    if scope and scope ~= "duty" then
        return { scope }
    end
    if msg.kind == "R" then
        add(D.Takers(msg.service))
    elseif scope == "duty" then
        for _, service in ipairs(S.ALL) do
            add(D.Takers(service))
        end
        return list
    end
    add(channel.members)
    return list
end

local function whisperAll(msg, scope)
    if not scope and IsInGuild() then
        enqueue({ to = "GUILD", msg = msg, bulk = true })
    end
    for _, key in ipairs(audience(msg, scope)) do
        enqueue({ to = key, msg = msg, bulk = true })
    end
    kick()
end

-- Send `msg` to everyone by whisper, with a fresh member list when ours is old.
local function toEveryone(msg, scope)
    if scope or channel.membersAt and now() - channel.membersAt < ROSTER_FOR then
        whisperAll(msg, scope)
        return
    end
    askRoster()
    C_Timer.After(1, function() -- the member list takes a moment
        whisperAll(msg)
    end)
end

muted = function()
    local waiting = channel.waiting
    channel.waiting, channel.testedAt = nil, now()
    if channel.mute ~= true then -- on a retest, the message already went by whisper
        channel.mute = true
        HH.Log("in", "CHANNEL", channel.name, "", "nothing came back: whispering instead")
        HH.Fire("Changed")
        local calledOff = {} -- requests called off while we listened: nobody heard of them, and nobody needs to
        for _, msg in ipairs(waiting) do
            calledOff[msg.id] = calledOff[msg.id] or msg.kind == "G"
        end
        for _, msg in ipairs(waiting) do
            if not ((msg.kind == "R" or msg.kind == "G") and calledOff[msg.id]) then
                toEveryone(msg)
            end
        end
    end
end

--- The name in the game's "No player named 'X' is currently playing." when it's about a whisper of ours: hidden,
-- since the player never typed it, and that player gets no more for a while.
function HH.NotOn(text)
    text = HH.Readable(text)
    if type(text) ~= "string" or not ERR_CHAT_PLAYER_NOT_FOUND_S then
        return nil
    end
    local before, after = ERR_CHAT_PLAYER_NOT_FOUND_S:match("^(.-)%%s(.*)$")
    if not before or text:sub(1, #before) ~= before or #text <= #before + #after then
        return nil
    end
    local key = HH.Key(text:sub(#before + 1, #text - #after))
    if key and whispered[key] and now() - whispered[key] <= WHISPERED_FOR then
        return key
    end
    return nil
end

if ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter then
    ChatFrameUtil.AddMessageEventFilter("CHAT_MSG_SYSTEM", function(_, _, text)
        return HH.NotOn(text) ~= nil
    end)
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
        if sender ~= HH.state.me and not localSeat(sender) then
            return -- cleared away meanwhile: nothing more comes from them
        elseif toSeat == HH.state or localSeat(toSeat.me) == toSeat then -- a seat cleared meanwhile hears nothing
            apply(toSeat, R.Receive(toSeat, sender, dist, m, now(), HH.Shunned))
        end
    end)
end

-- Those on duty for the request `msg` (or, called off, for anything) whom our channel has never brought us.
local function beyond(msg)
    local list, seen, t = {}, {}, now()
    for _, service in ipairs(msg.kind == "R" and { msg.service } or S.ALL) do
        for _, key in ipairs(D.Takers(service)) do
            if not seen[key] and not (near[key] and t - near[key] < NEAR_FOR) then
                seen[key] = true
                list[#list + 1] = key
            end
        end
    end
    return list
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
        elseif E.ToWuber(item.to, item.msg) then
            HH.Log("out", "Wuber", item.to, P.Encode(item.msg) or "?")
        elseif B.Sent(item.to, item.msg) then
            HH.Log("out", "booking", item.to, P.Encode(item.msg) or "?")
        else
            if item.to == "CHANNEL" and HH.test then
                loop(item, HH.test, me, "CHANNEL") -- your request reaches your test driver too
            end
            if item.to == "CHANNEL" and channel.mute then
                toEveryone(item.msg, item.scope)
            end
            if item.to ~= "CHANNEL" or not channel.mute or now() - channel.testedAt >= RETEST then
                enqueue({ to = item.to, msg = item.msg, bulk = item.to == "CHANNEL" })
            end
            if item.to == "CHANNEL" and not channel.mute and (item.msg.kind == "R" or item.msg.kind == "G") then
                item.msg.told = {}
                for _, key in ipairs(beyond(item.msg)) do
                    item.msg.told[key] = true
                    enqueue({ to = key, msg = item.msg, bulk = true })
                end
            end
        end
    end
    kick()
end

-- A sample rider pays the fare and its tip; no gold moves.
local function samplePays(seat, ride, delay)
    C_Timer.After(delay, function()
        local yours = HH.state.ride
        if HH.samples[seat.me] == seat and seat.ride == ride and yours and yours.partner == seat.me
            and (ride.paid or 0) == 0 then
            local amount = (ride.fare or 0) + (seat.tip or 0)
            HH.Paid(amount, HH.state) -- yours first: the sample's ride can close with this
            HH.Paid(amount, seat)
        end
    end)
end

-- What a sample rider does by itself as its ride moves on: pay the Mage before the portal, step through what's opened,
-- and pay at the end.
local function samplePlays(seat, ride)
    if ride.service == "portal" and ride.state == "arrived" then
        samplePays(seat, ride, 2)
    elseif (ride.service == "portal" or ride.service == "summon") and ride.state == "riding" then
        C_Timer.After(5, function()
            if HH.samples[seat.me] == seat and seat.ride == ride then
                HH.Landed(seat)
            end
        end)
    elseif ride.state == "dropped" then
        samplePays(seat, ride, 3)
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
            ride.min = E.riders[ride.sender] and 0 -- Wuber has its own floor
                or HH.MinFare(ride.from, ride.to, ride.service, ride.order) -- the trip's, as this copy works it out
            if seat == HH.state and not ride.test then
                send(seat, Net.Answer(ride.sender, now(), "duty")) -- what you think of this rider, for the drivers
            end
        end
        if e[1] == "state" and HH.samples[seat.me] == seat then
            samplePlays(seat, ride)
        end
        if e[1] == "assigned" and seat == HH.state and ride.role == "rider" and not ride.test and not ride.via then
            send(seat, Net.Ask(ride.partner)) -- what everyone thinks of your driver
        end
        if e[1] == "ended" and ride.matched and HH.Record and seat == HH.state then
            HH.Record(ride)
        end
        HH.Fire("Ride", e[1], ride, seat)
        if e[1] == "next" then
            HH.SendEta(seat) -- on the way to them now
        end
    end
    HH.Fire("Changed")
end
HH.Apply = apply

--- Message `m` as if it had just come from `key` by `dist`: someone with another addon (`via`), spoken for by
-- Elsewhere.lua or Booking.lua.
function HH.Inject(key, m, dist, via)
    local text = P.Encode(m)
    local back = text and P.Decode(text)
    HH.Log("in", via or "Wuber", key, text or "?", not back and "not understood" or nil)
    if back then
        apply(HH.state, R.Receive(HH.state, key, dist, back, now(), HH.Shunned))
    end
end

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

--- Ask for `service` (default: a ride) to `to` (a place) paying `fare` copper, from where you stand. The fare can't be
-- under the trip's floor (HH.MinFare), so both places need a map position. Food comes to you: no `to`, but an `order`
-- ({ water, bread } in stacks). `upTo`: what sellers elsewhere may be booked at without you, when that's more than
-- `fare` (Booking.lua).
function HH.Request(fare, to, service, order, upTo)
    if not channel.index and not HH.test then
        return false, "Not connected to the ride channel yet."
    end
    if Net.IsBanned(HH.state.me) then
        return false, "This character is banned from Hitchhiker."
    end
    local from = HH.Here()
    if not from.map then
        return false, "The game won't say where you are here. Step outside and try again."
    elseif service == "food" then
        if not P.Order(order) then
            return false, "Order one to six stacks: that's what a trade holds."
        end
        to = from
    elseif not (to and to.map) then
        return false, "Pick where you're going first: type a place, or put a pin on the world map."
    end
    return act(HH.state, R.Request(HH.state, {
        service = service, fare = fare, upTo = upTo, min = HH.MinFare(from, to, service, order), from = from, to = to,
        order = service == "food" and order or nil, faction = HH.Faction(), level = UnitLevel("player"),
    }, now()))
end

-- How many Runes of Portals or Soul Shards the riders you already have will take.
local function promised(seat, service)
    local ride, n = R.Active(seat), 0
    if ride and ride.service == service and R.ORDER[ride.state] < R.ORDER.riding then
        n = 1
    end
    for _, waiting in ipairs(seat.line) do
        n = n + (waiting.service == service and 1 or 0)
    end
    return n
end

function HH.Offer(id, seat)
    seat = seatOf(seat)
    if seat == HH.state and Net.IsBanned(HH.state.me) then
        return false, "This character is banned from Hitchhiker."
    end
    local req = seat and seat.open[id]
    if req and seat == HH.state and not localSeat(req.sender) then
        local can, why = S.CanTake(req)
        if not can then
            return false, why:gsub("^%l", string.upper) .. "."
        end
        local supplies = S.Supplies(req.service)
        if supplies and supplies <= promised(seat, req.service) then
            return false, supplies == 0 and ("You're out of %s."):format(S.SupplyName(req.service))
                or ("Your %s are for the riders you have."):format(S.SupplyName(req.service))
        end
    end
    local eta = req and req.service ~= "summon" and HH.Estimate(nil, req.from) or nil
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
    if goal then
        local eta = (ride.state == "riding" and HH.CarriedTime or HH.Estimate)(nil, goal)
        apply(seat, R.Eta(seat, eta, HH.Here(), now()))
    end
end
function HH.SendEta(seat)
    sendEta(seat, true)
end

--- Let the rider at place `i` of your line go.
function HH.Drop(i)
    return act(HH.state, R.Drop(HH.state, i, now()))
end

function HH.Advance(state, seat)
    seat = seatOf(seat)
    local ok, why = act(seat, R.Advance(seat, state, now()))
    if ok then
        sendEta(seat, true)
    end
    return ok, why
end

--- As the rider: you're through the portal or the summon.
function HH.Landed(seat)
    seat = seatOf(seat)
    return act(seat, R.Landed(seat, now()))
end

--- As the Mage or Warlock: your spell lands in `seconds` (0: not casting), with `helpers` ready to click.
function HH.Casting(seconds, helpers, seat)
    seat = seatOf(seat)
    return act(seat, R.Casting(seat, seconds, helpers, now()))
end

--- As the Mage or Warlock: you cast it again, so it's open from now.
function HH.Reopen(seat)
    seat = seatOf(seat)
    return act(seat, R.Reopen(seat, now()))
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

--- Whether open request `req` is one for you: it passes your filters and it's a trip you can do.
function HH.Visible(req)
    return R.Visible(req, HH.db.settings, HH.Faction(), HH.Shunned) and S.CanTake(req)
end

--- Say you're on or off duty now, when something about it changed.
function HH.UpdateDuty()
    if HH.state then
        send(HH.state, { D.Due(now()) })
    end
end

-- Ask `key` who they are and whom they know. False when we did lately or they aren't on.
local function askOne(key)
    local t = now()
    if key == HH.state.me or HH.Shunned[key] or asked[key] and t - asked[key] < ASK_AGAIN
        or gone[key] and t - gone[key] < GONE_FOR then
        return false
    end
    asked[key] = t
    enqueue({ to = key, msg = { kind = "Q", id = "0" }, bulk = true })
    return true
end

-- Whisper a few of the players we remember whom the channel has said nothing about, the last heard first.
local function askPeers()
    local list, t = {}, now()
    for key, at in pairs(HH.db.peers) do
        if t - at > PEERS_FOR then
            HH.db.peers[key] = nil
        elseif not (near[key] and t - near[key] < NEAR_FOR) then
            list[#list + 1] = key
        end
    end
    table.sort(list, function(a, b)
        return HH.db.peers[a] > HH.db.peers[b]
    end)
    local n = 0
    for _, key in ipairs(list) do
        n = n + (askOne(key) and 1 or 0)
        if n == ASK_PEERS then
            break
        end
    end
    kick()
end

--- Ask everyone who's on duty; answers come in over the next few seconds (HH.On("Duty")).
function HH.AskDuty()
    if not HH.state then
        return
    end
    local out = D.Ask(now())
    send(HH.state, out)
    if out[1] then
        round = { at = now(), left = ASK_ROUND, named = {} }
        askPeers()
    end
    HH.ListenElsewhere()
    askUntil = now() + ASK_FOR
    askElsewhere()
end

-- `who` asked who's on duty: name those we've heard. One who whispered may hear nobody else, so they get everyone; on
-- the channel only those it hasn't brought us are news, and only a few of us need say so.
local function nameOthers(who, dist)
    local names = D.Names(20, who)
    if dist ~= "WHISPER" then
        local crowd = math.max(1, #channel.members)
        for i = #names, 1, -1 do
            if near[names[i]] then
                table.remove(names, i)
            end
        end
        if #names == 0 or math.random() > 3 / crowd then
            return
        end
    end
    if #names > 0 then
        send(HH.state, { { to = who, msg = { kind = "N", id = "0", names = names }, delay = 1 + math.random() * 4 } })
    end
end

-- Names from `who`: ask each we don't know ourselves. Only while we're asking around, once from each player, and only
-- so many in all: otherwise anyone could have us whisper whoever they name.
local function heardNames(who, names)
    if now() - round.at > NAMES_FOR or round.named[who] then
        return
    end
    round.named[who] = true
    local n = 0
    for _, name in ipairs(names) do
        local key = HH.Key(name)
        if key and n < ASK_NAMES and round.left > 0 and not D.Knows(key) and askOne(key) then
            n, round.left = n + 1, round.left - 1
        end
    end
    kick()
end

-- Drop what's too old to matter from the tables above, so a long evening doesn't grow them.
local function forget()
    local t = now()
    for list, keep in pairs({ [near] = NEAR_FOR, [asked] = ASK_AGAIN, [gone] = GONE_FOR, [whispered] = WHISPERED_FOR,
        [answeredNames] = D.ANSWER_GAP }) do
        for key, at in pairs(list) do
            if t - at > keep then
                list[key] = nil
            end
        end
    end
end

-- Remember `who` runs Hitchhiker.
local function remember(who, dist)
    local t, peers = now(), HH.db.peers
    if dist == "CHANNEL" then
        near[who] = t
    end
    local new = peers[who] == nil
    peers[who] = t
    if not new then
        return
    end
    local n, oldest = 0, nil
    for key, at in pairs(peers) do
        n = n + 1
        oldest = (not oldest or at < peers[oldest]) and key or oldest
    end
    if n > PEERS_KEPT then
        peers[oldest] = nil
    end
end

--- Open requests for the Drive tab and the popup, newest first. Normally those that pass your filters; in developer
-- mode every one, each with `filtered` saying what would hide it, and your own (for the test driver) with `own`.
function HH.OpenRequests()
    local list, debug = {}, HH.Debug()
    for _, req in pairs(HH.state and HH.state.open or {}) do
        local visible = HH.Visible(req)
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

--- Why `req` is hidden from you: "banned", "blocked", "other faction", a fare under a minimum, or a trip you can't do.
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
    local can, why = S.CanTake(req)
    return can and "fare under your minimum" or why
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

--- Developer mode: the sample riders leave, with whatever ride, place in your line or request they had. Taken out here
-- rather than by their own messages: those arrive later, when nothing knows any more that they aren't real players.
function HH.DropSampleSeats()
    local seat = HH.state
    for i = seat and #seat.line or 0, 1, -1 do
        if HH.samples[seat.line[i].partner] then
            table.remove(seat.line, i)
        end
    end
    local ride = seat and R.Active(seat)
    if ride and HH.samples[ride.partner or ""] then
        apply(seat, R.Cancel(seat, now()))
    end
    for id, req in pairs(seat and seat.open or {}) do
        if HH.samples[req.sender] then
            seat.open[id] = nil
            HH.Fire("Ride", "requestGone", req, seat)
        end
    end
    wipe(HH.samples)
end

--- Developer mode on or off: the test driver seat comes and goes with it, and the sample riders go with it.
function HH.UpdateTestSeat()
    if HH.Debug() and HH.state then
        HH.test = HH.test or R.New(HH.TEST_KEY)
    else
        local ride = HH.state and R.Active(HH.state)
        if ride and ride.partner == HH.TEST_KEY then
            apply(HH.state, R.Cancel(HH.state, now()))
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

-- One step of moving our hidden channels to the back: swap one with the next channel of yours after it. The rest keep
-- their order and each move up a number, so General goes back to /1. The game confirms with CHANNEL_UI_UPDATE, which
-- calls this again until ours are last.
local function moveBack()
    if not channel.index or not (C_ChatInfo and C_ChatInfo.SwapChatChannelsByChannelIndex) then
        return
    end
    local ours = { [channel.index] = true }
    for _, on in pairs(listening) do
        for name in pairs(on) do
            ours[HH.Readable(GetChannelName(name)) or 0] = true
        end
    end
    local last -- the hidden channel before the one we're looking at
    for _, n in ipairs(channelNumbers()) do
        if ours[n] then
            last = n
        elseif last then
            pcall(C_ChatInfo.SwapChatChannelsByChannelIndex, last, n)
            HH.Log("in", "CHANNEL", channel.name, "", ("moved from /%d behind /%d"):format(last, n))
            return
        end
    end
end

-- Join channel `name` to hear `src`'s people, hidden like ours.
local function listen(src, name)
    local on = listening[src.key] or {}
    local had = HH.Readable(GetChannelName(name))
    local l = { at = now(), theirs = type(had) == "number" and had > 0 } -- theirs: their own addon is in it already
    listening[src.key], on[name] = on, l
    pcall(JoinTemporaryChannel, name)
    C_Timer.After(JOIN_CHECK, function()
        if on[name] ~= l or listening[src.key] ~= on then
            return -- left again meanwhile
        end
        local index = HH.Readable(GetChannelName(name))
        if type(index) == "number" and index > 0 then
            l.joined = true
            hideChannel(name)
            moveBack()
        else
            on[name], tried[name] = nil, now()
        end
        HH.Log("in", "CHANNEL", name, "", l.joined and "listening for " .. src.name or "couldn't join")
        HH.Fire("Duty")
    end)
end

local function leave(on, name)
    if not on[name].theirs then
        pcall(LeaveChannelByName, name)
    end
    on[name], tried[name] = nil, now()
end

--- Keeps us in the channels other services announce their people on, to listen (Elsewhere.lua): two of a service's
-- names until one of them speaks, then that one. A name that stays silent makes way for the one we left longest ago.
-- Leaves them all once you haven't looked for anyone for a while: a channel only has so many seats.
function HH.KeepListening()
    if not channel.index or HH.Restricted() then
        return
    end
    local t = now()
    crowded = false
    for _, src in ipairs(E.SOURCES) do
        local names = (t < listenUntil or HH.Watching()) and E.Channels(src) or {}
        local on, wanted, n, speaks = listening[src.key] or {}, {}, 0, false
        for _, name in ipairs(names) do
            wanted[name] = true
        end
        for name, l in pairs(on) do
            if l.joined and (HH.Readable(GetChannelName(name)) or 0) == 0 then
                on[name], tried[name] = nil, t -- put out: their own addon leaves it when its window shuts
            elseif not wanted[name] or names[2] and t - (l.heard or l.at) > E.SILENT_FOR then
                leave(on, name)
            else
                n, speaks = n + 1, speaks or l.heard ~= nil
            end
        end
        if src.prefix and not src.registered then
            src.registered = true
            pcall(C_ChatInfo.RegisterAddonMessagePrefix, src.prefix)
        end
        for _ = n + 1, math.min(speaks and 1 or 2, #names) do
            local pick
            for _, name in ipairs(names) do
                local last = tried[name] or 0
                if not on[name] and t - last >= REJOIN and (not pick or last < (tried[pick] or 0)) then
                    pick = name
                end
            end
            if #channelNumbers() >= E.CHANNELS_MAX then
                crowded = true
            elseif pick then
                listen(src, pick)
                on = listening[src.key]
            end
        end
    end
end

--- You're looking for someone (or just logged in): listen to the other services for a while.
function HH.ListenElsewhere()
    listenUntil = now() + LISTEN_FOR
    HH.KeepListening()
end

--- Leaves the channels of source `key` (every one: nil) when it's switched off.
function HH.StopListening(key)
    if not HH.Restricted() then -- else the next KeepListening does
        for of, on in pairs(listening) do
            for name in pairs(key == nil and on or of == key and on or {}) do
                leave(on, name)
                tried[name] = nil -- back at once when it's switched on again
            end
        end
    end
    HH.Fire("Duty")
end

--- The channels we hear source `key` on ("WuberLiftA"), or nil, and whether that's because you have none to spare.
function HH.ListeningOn(key)
    local names = {}
    for name, l in pairs(listening[key] or {}) do
        names[#names + 1] = l.joined and name or nil
    end
    table.sort(names)
    return names[1] and table.concat(names, ", ") or nil, crowded
end

--- Why the list of people from other services may still be empty, in words and in a few, or nil when there's nothing to
-- say.
function HH.ListenStatus()
    local waiting = {}
    for _, src in ipairs(E.SOURCES) do
        if src.prefix and E.On(src.key) and not E.Lists(src.key) and E.Channels(src)[1] then
            waiting[#waiting + 1] = src.name
        end
    end
    if not waiting[1] then
        return nil
    end
    local who = table.concat(waiting, " and ")
    if crowded then
        return ("You're in %d chat channels and the game allows 20, so there's no room to listen for %s. Leave a few "
            .. "to see their people here."):format(#channelNumbers(), who), "No free chat channel for " .. who
    end
    return ("Listening for %s. Their people announce themselves every five minutes or so, so this list fills up while "
        .. "you wait."):format(who), "Listening for " .. who .. "..."
end

local function checkJoin()
    channel.mute, channel.waiting, channel.membersAt = nil, nil, nil -- a new channel: find out again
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
        HH.ListenElsewhere() -- their people speak minutes apart, so start before you look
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
    if HH.Restricted() then
        held = join
        return
    end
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
    if HH.Restricted() then
        held = start -- forgetOldJoin's leave would be blocked too
        return
    end
    if forgetOldJoin() then
        C_Timer.After(2, join) -- let the leave go through first
    else
        join()
    end
end

-- Every restriction reads as off while ADDON_RESTRICTION_STATE_CHANGED is dispatched, so check once it's over.
local function resume()
    local fn = held
    held = nil
    if fn then
        fn() -- puts itself back in `held` if the game still blocks joins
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
    HH.log = type(HH.db.log) == "table" and HH.db.log or HH.log
    HH.db.log = nil
    HH.db.peers = type(HH.db.peers) == "table" and HH.db.peers or {} -- key -> when we last heard Hitchhiker from them
    D.Reset()
    E.Reset()
    B.Reset()
    E.Load(now())
    HH.db.heardOn = type(HH.db.heardOn) == "table" and HH.db.heardOn or {} -- source key -> the channel that last spoke
    Net.Prune(now())
    C_ChatInfo.RegisterAddonMessagePrefix(P.PREFIX)
    C_Timer.After(JOIN_DELAY, start)
    C_Timer.After(JOIN_DELAY, HH.UpdateTestSeat) -- Battle.net answers BNGetInfo by then
    C_Timer.NewTicker(FORGET, forget)
    C_Timer.NewTicker(TICK, function()
        apply(HH.state, R.Tick(HH.state, now()))
        sendEta(HH.state)
        D.Tick(now())
        E.Tick(now())
        B.Tick(now())
        HH.KeepListening()
        askElsewhere()
        if channel.index or HH.db.settings.driving then
            HH.UpdateDuty()
        end
        if HH.db.settings.driving then
            HH.Worked(TICK, 0, 0)
        end
        if HH.test then
            apply(HH.test, R.Tick(HH.test, now()))
            sendEta(HH.test)
        end
        for _, seat in pairs(HH.samples) do
            apply(seat, R.Tick(seat, now()))
        end
    end)
end

function handlers.PLAYER_LOGOUT()
    if HH.state then
        E.Save(now())
        HH.db.log = HH.log
    end
end

-- Channel `name` spoke for source `key`: that's the one to stay in.
local function spoke(key, name)
    for of, l in pairs(listening[key] or {}) do
        if type(name) ~= "string" or of:lower() == name:lower() then
            l.heard = now()
            HH.db.heardOn[key] = of
        end
    end
end

function handlers.CHAT_MSG_ADDON(prefix, text, dist, sender, _, _, _, channelName)
    local other = E.ByPrefix(prefix)
    if other and HH.state then
        text = HH.Readable(text)
        if type(text) == "string" and (dist == "CHANNEL" or dist == "WHISPER") then
            if dist == "CHANNEL" then
                spoke(other.key, HH.Readable(channelName))
            end
            local who = HH.Key(sender)
            gone[who or ""] = nil
            if dist == "WHISPER" then
                HH.Log("in", other.name, who or "?", text)
            end
            if not (dist == "WHISPER" and B.Heard(other, who, text)) then
                E.Message(other, who, text, now())
            end
        end
        return
    elseif prefix ~= P.PREFIX or not HH.state then
        return
    end
    if dist ~= "CHANNEL" and dist ~= "WHISPER" and dist ~= "GUILD" then
        return
    end
    text = HH.Readable(text)
    local m = P.Decode(text)
    local who = HH.Key(sender)
    if who == HH.state.me then
        if dist == "CHANNEL" then -- our own came back: the channel delivers
            channel.waiting = nil
            if channel.mute ~= false then
                channel.mute = false
                HH.Fire("Changed")
            end
        end
        return
    end
    HH.Log("in", dist, who or "?", text or "?", not m and "not understood" or nil)
    if not (m and who) or (dist == "GUILD" and not P.BROADCAST[m.kind]) then
        return
    end
    gone[who] = nil
    remember(who, dist)
    if NET_KINDS[m.kind] then
        if R.Allow(HH.state, who, now()) then
            send(HH.state, Net.Heard(who, m, now(), HH.state.me))
        end
    elseif m.kind == "H" or m.kind == "Q" or m.kind == "N" then
        if not R.Allow(HH.state, who, now()) or HH.Shunned[who] then
            return
        elseif m.kind == "H" then
            D.Heard(who, m, now())
        elseif m.kind == "N" then
            heardNames(who, dist == "WHISPER" and m.names or {})
        elseif not answeredNames[who] or now() - answeredNames[who] >= D.ANSWER_GAP then
            answeredNames[who] = now()
            send(HH.state, D.Answer(who, now()))
            nameOthers(who, dist)
        end
    else
        -- A message for everyone counts the same whichever way it came: the game vouches for the sender either way.
        apply(HH.state, R.Receive(HH.state, who, P.BROADCAST[m.kind] and "CHANNEL" or dist, m, now(), HH.Shunned))
    end
end

-- The server says no: don't wait for an echo that isn't coming.
function handlers.CHAT_MSG_CHANNEL_NOTICE(notice, _, _, _, _, _, _, _, name)
    if HH.Readable(notice) == "NOT_ALLOWED_IN_CHANNEL" and HH.Readable(name) == channel.name and channel.waiting then
        muted()
    end
end

function handlers.CHAT_MSG_SYSTEM(text)
    local key = HH.NotOn(text)
    if key then
        gone[key] = now()
        D.Forget(key)
        E.Gone(key, now())
        B.Gone(key)
    end
end

function handlers.CHANNEL_ROSTER_UPDATE(index)
    if channel.name and index == displayIndex() then
        readRoster()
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

function handlers.ADDON_RESTRICTION_STATE_CHANGED(_, state)
    if state == 0 and held then
        C_Timer.After(0, resume)
    end
end

function handlers.PLAYER_REGEN_ENABLED()
    if held then
        resume()
    end
end

local events = CreateFrame("Frame")
for event in pairs(handlers) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(_, event, ...)
    handlers[event](...)
end)
HH.CommHandlers = handlers -- the tests call these directly
