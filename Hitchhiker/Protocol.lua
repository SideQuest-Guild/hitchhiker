-- Hitchhiker/Protocol.lua
-- The hidden addon messages riders and drivers trade (prefix "Hitchhiker"). Pure functions, no frames.
--
-- A message is fields joined with "~", the first two the protocol version and the kind:
--
--   On the ride channel, to every Hitchhiker user:
--     R  request   id ~ fare ~ faction ~ level ~ from (map ~ x ~ y ~ text) ~ to (map ~ x ~ y ~ text)
--     G  gone      id ~ reason              the request is taken, cancelled or expired
--   Whispered between one rider and one driver:
--     O  offer     id ~ faction ~ level ~ eta ~ at (map ~ x ~ y ~ text)   a driver takes the request, from `at`,
--                                                                         `eta` seconds from the pickup
--     A  assign    id ~ fare                the rider picks that driver
--     D  decline   id                       the rider picked someone else
--     S  state     id ~ state               the driver's progress: arrived, riding, dropped
--     E  eta       id ~ eta ~ at (map ~ x ~ y ~ text)   the driver's time to the pickup, or once the rider is
--                                                       aboard to the destination, and where they are
--     X  cancel    id ~ reason              either side calls the ride off
--
-- An eta is whole seconds, empty when the driver's copy can't tell.
--
-- Fares are copper. Map positions are a uiMapID and x, y in thousandths of the map (0 map: no position). Place
-- names come from the sender, so they are cleaned (HH.Clean) on the way in and out.

local _, ns = ...
local HH = ns.HH

local P = {}
ns.Protocol = P

P.PREFIX = "Hitchhiker"
P.VERSION = "3" -- 3: the fare floor (Rides.MinFare) changed, so copies that work it out differently don't mix
P.MAX_ETA = 6 * 3600
P.MAX_BYTES = 255 -- the client's limit for one addon message

P.STATES = { arrived = true, riding = true, dropped = true }
P.GONE = { taken = true, cancelled = true, expired = true }
P.CANCEL = { rider = true, driver = true, busy = true, expired = true }

local SEP = "~"

local function int(v, lo, hi)
    v = tonumber(v)
    if not v or v ~= v then
        return nil
    end
    v = math.floor(v)
    if (lo and v < lo) or (hi and v > hi) then
        return nil
    end
    return v
end

local function validID(id)
    return type(id) == "string" and id:match("^[%w]+$") and #id <= 16 and id or nil
end

local function point(p)
    if type(p) ~= "table" then
        return { "0", "0", "0", "" }
    end
    return {
        tostring(int(p.map, 0) or 0),
        tostring(math.floor((tonumber(p.x) or 0) * 1000 + 0.5)),
        tostring(math.floor((tonumber(p.y) or 0) * 1000 + 0.5)),
        HH.Clean(p.text),
    }
end

local function readPoint(f, i)
    local map, x, y = int(f[i], 0), int(f[i + 1], 0, 1000), int(f[i + 2], 0, 1000)
    if not map or not x or not y then
        return nil
    end
    local p = { text = HH.Clean(f[i + 3]) }
    if map > 0 then
        p.map, p.x, p.y = map, x / 1000, y / 1000
    end
    return p
end

local function join(fields)
    local text = table.concat(fields, SEP)
    if #text > P.MAX_BYTES then
        return nil
    end
    return text
end

--- The wire text for message `m` ({ kind = "R", id = ..., ... }), or nil when it doesn't fit or is malformed.
function P.Encode(m)
    local id = validID(m.id)
    if not id then
        return nil
    end
    local f = { P.VERSION, m.kind, id }
    if m.kind == "R" then
        f[#f + 1] = tostring(int(m.fare, 0, HH.MAX_FARE) or 0)
        f[#f + 1] = m.faction or "N"
        f[#f + 1] = tostring(int(m.level, 0) or 0)
        for _, v in ipairs(point(m.from)) do
            f[#f + 1] = v
        end
        for _, v in ipairs(point(m.to)) do
            f[#f + 1] = v
        end
    elseif m.kind == "G" or m.kind == "X" then
        f[#f + 1] = m.reason or ""
    elseif m.kind == "O" or m.kind == "E" then
        if m.kind == "O" then
            f[#f + 1] = m.faction or "N"
            f[#f + 1] = tostring(int(m.level, 0) or 0)
        end
        local eta = int(m.eta, 0, P.MAX_ETA)
        f[#f + 1] = eta and tostring(eta) or ""
        for _, v in ipairs(point(m.at)) do
            f[#f + 1] = v
        end
    elseif m.kind == "A" then
        f[#f + 1] = tostring(int(m.fare, 0, HH.MAX_FARE) or 0)
    elseif m.kind == "S" then
        f[#f + 1] = m.state or ""
    elseif m.kind ~= "D" then
        return nil
    end
    return join(f)
end

--- Message `text` as a table ({ kind, id, ... }), or nil when it isn't one this version understands.
function P.Decode(text)
    if type(text) ~= "string" or #text > P.MAX_BYTES then
        return nil
    end
    local f = {}
    for field in (text .. SEP):gmatch("(.-)" .. SEP) do
        f[#f + 1] = field
    end
    if f[1] ~= P.VERSION then
        return nil
    end
    local m = { kind = f[2], id = validID(f[3]) }
    if not m.id then
        return nil
    end
    if m.kind == "R" then
        m.fare = int(f[4], 0, HH.MAX_FARE)
        m.faction = (f[5] == "A" or f[5] == "H") and f[5] or "N"
        m.level = int(f[6], 0, 1000) or 0
        m.from, m.to = readPoint(f, 7), readPoint(f, 11)
        if not m.fare or not m.from or not m.to or m.to.text == "" then
            return nil
        end
    elseif m.kind == "G" then
        m.reason = P.GONE[f[4]] and f[4] or nil
    elseif m.kind == "X" then
        m.reason = P.CANCEL[f[4]] and f[4] or nil
    elseif m.kind == "O" or m.kind == "E" then
        local i = 4
        if m.kind == "O" then
            m.faction = (f[4] == "A" or f[4] == "H") and f[4] or "N"
            m.level = int(f[5], 0, 1000) or 0
            i = 6
        end
        m.eta = int(f[i], 0, P.MAX_ETA)
        local at = readPoint(f, i + 1)
        m.at = at and (at.map or at.text ~= "") and at or nil
    elseif m.kind == "A" then
        m.fare = int(f[4], 0, HH.MAX_FARE)
        if not m.fare then
            return nil
        end
    elseif m.kind == "S" then
        m.state = P.STATES[f[4]] and f[4] or nil
        if not m.state then
            return nil
        end
    elseif m.kind ~= "D" then
        return nil
    end
    if (m.kind == "G" or m.kind == "X") and not m.reason then
        return nil
    end
    return m
end
