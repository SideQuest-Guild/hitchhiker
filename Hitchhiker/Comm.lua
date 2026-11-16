-- Hitchhiker/Comm.lua
-- Carries Rides.lua's messages: the ride channel for requests, whispers for everything between one rider and one
-- driver. All hidden addon messages (prefix "Hitchhiker"); nothing shows in chat.
--
-- The ride channel is a custom chat channel every copy joins a few seconds after login, then takes out of every
-- chat window so it stays invisible. Custom channels can be locked by whoever creates them first, so when the first
-- name won't let us in, every copy moves on to the same next name.
--
-- The actions the window calls (HH.Request, HH.Offer, HH.Advance, HH.Cancel, HH.Finish) live here too, so that
-- what they return is always sent and announced the same way.

local _, ns = ...
local HH = ns.HH
local P, R = ns.Protocol, ns.Rides

HH.CHANNELS = { "HitchhikerRides", "HitchhikerRides2", "HitchhikerRides3" }
local JOIN_DELAY = 8 -- seconds after login: let the game take General, Trade and the rest first
local JOIN_CHECK = 3 -- seconds to wait before deciding a join failed
local SEND_GAP = 0.25 -- seconds between our messages
local TICK = 5

HH.state = nil -- Rides.lua's state, made at login
local channel = { name = nil, index = nil, tries = 0 }
local queue, sending = {}, false

function HH.Connected()
    return channel.index ~= nil
end

function HH.ChannelName()
    return channel.name
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------

local RETRY = {
    [Enum and Enum.SendAddonMessageResult and Enum.SendAddonMessageResult.AddonMessageThrottle or 3] = true,
    [Enum and Enum.SendAddonMessageResult and Enum.SendAddonMessageResult.ChannelThrottle or 8] = true,
}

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

local function send(out)
    for _, item in ipairs(out or {}) do
        queue[#queue + 1] = item
    end
    if not sending and queue[1] then
        sending = true
        pump()
    end
end

-- Send what a Rides.lua call returned and tell the window what happened.
local function apply(out, events)
    send(out)
    for _, e in ipairs(events or {}) do
        if e[1] == "ended" and e[2].matched and HH.Record then
            HH.Record(e[2])
        end
        HH.Fire("Ride", e[1], e[2])
    end
    HH.Fire("Changed")
end
HH.Apply = apply

local function now()
    return GetServerTime()
end

---------------------------------------------------------------------------
-- Actions (the window's buttons). Each returns true, or false and a reason to show.
---------------------------------------------------------------------------

local function act(out, events)
    if not out then
        return false, events -- events is the reason here
    end
    apply(out, events)
    return true
end

--- Ask for a ride to `to` (a place) paying `fare` copper, picked up where you stand.
function HH.Request(fare, to)
    if not channel.index then
        return false, "Not connected to the ride channel yet."
    end
    return act(R.Request(HH.state, {
        fare = fare, from = HH.Here(), to = to, faction = HH.Faction(), level = UnitLevel("player"),
    }, now()))
end

function HH.Offer(id)
    return act(R.Offer(HH.state, id, { faction = HH.Faction(), level = UnitLevel("player") }, now()))
end

function HH.Advance(state)
    return act(R.Advance(HH.state, state, now()))
end

function HH.Cancel()
    return act(R.Cancel(HH.state, now()))
end

function HH.Finish()
    return act(R.Finish(HH.state, now()))
end

function HH.Paid(copper)
    return act(R.Paid(HH.state, copper, now()))
end

function HH.Ride()
    return HH.state and R.Active(HH.state)
end

--- Open requests that pass your filters, newest first.
function HH.OpenRequests()
    local list, settings = {}, HH.db.settings
    for _, req in pairs(HH.state and HH.state.open or {}) do
        if R.Visible(req, settings, HH.Faction(), HH.db.blocked) then
            list[#list + 1] = req
        end
    end
    table.sort(list, function(a, b)
        return a.seen > b.seen
    end)
    return list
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

local function checkJoin()
    local index = GetChannelName(channel.name)
    index = HH.Readable(index)
    if type(index) == "number" and index > 0 then
        channel.index = index
        hideChannel(channel.name)
        local ride = HH.Ride()
        if ride and ride.state == "searching" then
            send({ { to = "CHANNEL", msg = R.RequestMessage(ride) } })
        end
        HH.Fire("Changed")
        return
    end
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
    pcall(JoinChannelByName, channel.name)
    C_Timer.After(JOIN_CHECK, checkJoin)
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
    C_ChatInfo.RegisterAddonMessagePrefix(P.PREFIX)
    C_Timer.After(JOIN_DELAY, join)
    C_Timer.NewTicker(TICK, function()
        apply(R.Tick(HH.state, now()))
    end)
end

function handlers.CHAT_MSG_ADDON(prefix, text, dist, sender)
    if prefix ~= P.PREFIX or not HH.state then
        return
    end
    if dist == "CHANNEL" or dist == "WHISPER" then
        local m = P.Decode(HH.Readable(text))
        local who = HH.Key(sender)
        if m and who then
            apply(R.Receive(HH.state, who, dist, m, now(), HH.db.blocked))
        end
    end
end

-- The channel's number changes when you join or leave others; keep ours current, and rejoin if we were dropped.
function handlers.CHANNEL_UI_UPDATE()
    if not channel.name then
        return
    end
    local index = HH.Readable(GetChannelName(channel.name))
    channel.index = (type(index) == "number" and index > 0) and index or nil
end

local events = CreateFrame("Frame")
for event in pairs(handlers) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(_, event, ...)
    handlers[event](...)
end)
HH.CommHandlers = handlers -- the tests call these directly
