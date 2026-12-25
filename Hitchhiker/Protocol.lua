-- Hitchhiker/Protocol.lua
-- The hidden addon messages riders and drivers trade (prefix "Hitchhiker"). Pure functions, no frames.
--
-- A message is fields joined with "~", the first two the protocol version and the kind:
--
--   To every Hitchhiker user (P.BROADCAST; Comm.lua picks the channel or whispers):
--     R  request   id ~ service ~ fare ~ faction ~ level ~ from (map ~ x ~ y ~ text) ~ to (map ~ x ~ y ~ text) ~ order
--                  `service`: C a ride (carried), P a Mage's portal, S a Warlock's summon, F a Mage's food and water.
--                  `order`: for F only, stacks of water then stacks of bread ("21"); its `to` is its `from`
--     G  gone      id ~ reason              the request is taken, cancelled or expired
--     V  vote      ride ~ who ~ role ~ stars ~ report ~ paid      the sender's say on `who` after ride `ride`:
--                  `role` what `who` was (D driver, R rider), `stars` 0-5 (0: none), `report` 0-5 (0: none, else
--                  the reason's number in HH.REPORTS), `paid` the copper the sender's copy saw change hands
--     Y  deny      ride ~ who               the sender never had ride `ride` with `who`: drop `who`'s vote on them
--     K  ask       who                      what does everyone think of `who`? Those who rode with them answer (V)
--     B  ban       who ~ on ~ at            from an admin character (HH.ADMINS) only: `who` is banned (on 1) or
--                                           not (on 0) as of server time `at`
--     H  on duty   services ~ faction ~ level ~ ahead ~ helpers ~ portal price ~ summon price ~ price per stack ~
--                  cities ~ conjures ~ pace ~ at (map ~ x ~ y ~ text)
--                                  the sender takes requests for these services (letters as in R, none: off duty).
--                                  `ahead`: riders they have already. `helpers`: how many could click a summon now.
--                                  `cities`: Services.lua's portal letters. `conjures`: the best rank of water, then
--                                  of bread, they can make ("54", 0: none). `pace`: seconds their summons usually take
--                                  (0: not known). Also whispered, as the answer to a Q
--     Q  who's on  (nothing more)  whoever is on duty answers with an H. Also whispered, to people the channel may
--                                  not reach; they may add an N
--   Whispered to someone who just asked (Q):
--     N  names     who, who, ...   others on duty the sender heard from themselves. Only a hint: ask them (Q) before
--                                  believing it
--   Whispered between one rider and one driver:
--     O  offer     id ~ faction ~ level ~ eta ~ at (map ~ x ~ y ~ text)   a driver takes the request, from `at`,
--                                                                         `eta` seconds from the pickup
--     A  assign    id ~ fare                the rider picks that driver
--     D  decline   id                       the rider picked someone else
--     S  state     id ~ state               the driver's progress: arrived, riding, dropped
--     E  eta       id ~ eta ~ at (map ~ x ~ y ~ text)   the driver's time to the pickup, or once the rider is
--                                                       aboard to the destination, and where they are
--     C  casting   id ~ seconds ~ helpers   the Mage or Warlock's spell lands in `seconds` (0: not casting), with
--                                           `helpers` people ready to click a summon
--     L  landed    id                       the rider is through the portal or the summon
--     P  in line   id ~ ahead               the driver has `ahead` riders before this one (0: it's their turn)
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
P.VERSION = "5" -- 5: portals, summons and food (R's service and order, C, L), a line (P), who's on duty (H, Q, N)
P.SERVICES = { ride = "C", portal = "P", summon = "S", food = "F" }
local LETTERS = { "ride", "portal", "summon", "food" } -- the order they're written in
P.BROADCAST = { R = true, G = true, V = true, Y = true, K = true, B = true, H = true, Q = true }
P.MAX_CAST = 60 -- seconds a C may announce
P.MAX_PACE = 1800 -- seconds an H may say its summons take
P.MAX_TRIPS = 99999 -- trips an H may say its sender has driven
P.MAX_NAMES = 6 -- names one N carries
P.ROLES = { D = true, R = true }
P.MAX_ETA = 6 * 3600
P.MAX_BYTES = 255 -- the client's limit for one addon message

P.STATES = { arrived = true, riding = true, dropped = true }
P.GONE = { taken = true, cancelled = true, expired = true }
P.CANCEL = { rider = true, driver = true, busy = true, expired = true }

local SEP = "~"
local SERVICE_OF = {}
for service, letter in pairs(P.SERVICES) do
    SERVICE_OF[letter] = service
end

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

--- `who` when it's a player key a message may carry ("First-Surname"), else nil.
function P.ValidWho(who)
    if type(who) ~= "string" or #who < 2 or #who > 48 or who:find("[~|%c]") or who:find("^%s") then
        return nil
    end
    return who
end

--- An order of food and water as the wire has it ("21": two stacks of water, one of bread), or nil when `order`
-- isn't one: { water = 2, bread = 1 }, one to six stacks, since a trade has six slots.
function P.Order(order)
    local water, bread = type(order) == "table" and int(order.water, 0, 6), type(order) == "table"
        and int(order.bread, 0, 6)
    if not (water and bread) or water + bread < 1 or water + bread > 6 then
        return nil
    end
    return water .. "" .. bread
end

--- The wire text for message `m` ({ kind = "R", id = ..., ... }), or nil when it doesn't fit or is malformed.
function P.Encode(m)
    local id = validID(m.id)
    if not id then
        return nil
    end
    local f = { P.VERSION, m.kind, id }
    if m.kind == "R" then
        f[#f + 1] = P.SERVICES[m.service or "ride"]
        f[#f + 1] = tostring(int(m.fare, 0, HH.MAX_FARE) or 0)
        f[#f + 1] = m.faction or "N"
        f[#f + 1] = tostring(int(m.level, 0) or 0)
        for _, v in ipairs(point(m.from)) do
            f[#f + 1] = v
        end
        for _, v in ipairs(point(m.to)) do
            f[#f + 1] = v
        end
        if m.service == "food" then
            f[#f + 1] = P.Order(m.order) or ""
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
    elseif m.kind == "C" then
        f[#f + 1] = tostring(int(m.seconds, 0, P.MAX_CAST) or 0)
        f[#f + 1] = tostring(int(m.helpers, 0, 39) or 0)
    elseif m.kind == "H" then
        local letters = ""
        for _, service in ipairs(LETTERS) do
            letters = letters .. (m.services and m.services[service] and P.SERVICES[service] or "")
        end
        f[#f + 1] = letters
        f[#f + 1] = m.faction or "N"
        f[#f + 1] = tostring(int(m.level, 0) or 0)
        f[#f + 1] = tostring(int(m.ahead, 0, 9) or 0)
        f[#f + 1] = tostring(int(m.helpers, 0, 39) or 0)
        f[#f + 1] = tostring(int(m.portalPrice, 0, HH.MAX_FARE) or 0)
        f[#f + 1] = tostring(int(m.summonPrice, 0, HH.MAX_FARE) or 0)
        f[#f + 1] = tostring(int(m.foodPrice, 0, HH.MAX_FARE) or 0)
        f[#f + 1] = (m.cities or ""):match("^%l*$") or ""
        f[#f + 1] = (m.conjures or ""):match("^%d%d$") or "00"
        f[#f + 1] = tostring(int(m.pace, 0, P.MAX_PACE) or 0)
        for _, v in ipairs(point(m.at)) do
            f[#f + 1] = v
        end
        f[#f + 1] = tostring(int(m.trips, 0, P.MAX_TRIPS) or 0) -- copies before this one stop reading at the place
    elseif m.kind == "V" or m.kind == "Y" or m.kind == "K" or m.kind == "B" then
        local who = P.ValidWho(m.who)
        if not who then
            return nil
        end
        f[#f + 1] = who
        if m.kind == "V" then
            if not P.ROLES[m.role] then
                return nil
            end
            f[#f + 1] = m.role
            f[#f + 1] = tostring(int(m.stars, 0, 5) or 0)
            f[#f + 1] = tostring(int(m.report, 0, 5) or 0)
            f[#f + 1] = tostring(int(m.paid, 0, HH.MAX_FARE * 2) or 0)
        elseif m.kind == "B" then
            f[#f + 1] = m.on and "1" or "0"
            f[#f + 1] = tostring(int(m.at, 0) or 0)
        end
    elseif m.kind == "P" then
        f[#f + 1] = tostring(int(m.ahead, 0, 9) or 0)
    elseif m.kind == "N" then
        local names, room = {}, P.MAX_BYTES - #table.concat(f, SEP) - 1
        for _, who in ipairs(m.names or {}) do
            if #names < P.MAX_NAMES and P.ValidWho(who) and not who:find(",", 1, true) and #who + 1 <= room then
                names[#names + 1], room = who, room - #who - 1
            end
        end
        if #names == 0 then
            return nil
        end
        f[#f + 1] = table.concat(names, ",")
    elseif m.kind ~= "D" and m.kind ~= "L" and m.kind ~= "Q" then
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
        m.service = SERVICE_OF[f[4]]
        m.fare = int(f[5], 0, HH.MAX_FARE)
        m.faction = (f[6] == "A" or f[6] == "H") and f[6] or "N"
        m.level = int(f[7], 0, 1000) or 0
        m.from, m.to = readPoint(f, 8), readPoint(f, 12)
        if not m.service or not m.fare or not m.from or not m.to or m.to.text == "" then
            return nil
        end
        if m.service == "food" then
            local water, bread = (f[16] or ""):match("^(%d)(%d)$")
            m.order = { water = tonumber(water), bread = tonumber(bread) }
            if not P.Order(m.order) then
                return nil
            end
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
    elseif m.kind == "C" then
        m.seconds, m.helpers = int(f[4], 0, P.MAX_CAST), int(f[5], 0, 39)
        if not (m.seconds and m.helpers) then
            return nil
        end
    elseif m.kind == "H" then
        m.services = {}
        for letter in (f[4] or ""):gmatch("%u") do
            if SERVICE_OF[letter] then
                m.services[SERVICE_OF[letter]] = true
            end
        end
        m.faction = (f[5] == "A" or f[5] == "H") and f[5] or "N"
        m.level = int(f[6], 0, 1000) or 0
        m.ahead = int(f[7], 0, 9) or 0
        m.helpers = int(f[8], 0, 39) or 0
        m.portalPrice, m.summonPrice = int(f[9], 0, HH.MAX_FARE) or 0, int(f[10], 0, HH.MAX_FARE) or 0
        m.foodPrice = int(f[11], 0, HH.MAX_FARE) or 0
        m.cities = (f[12] or ""):match("^%l*$") or ""
        m.conjures = (f[13] or ""):match("^%d%d$") or "00"
        m.pace = int(f[14], 0, P.MAX_PACE) or 0
        m.at = readPoint(f, 15)
        m.trips = int(f[19], 0, P.MAX_TRIPS) -- nil from a copy that doesn't say
        if not m.at then
            return nil
        end
    elseif m.kind == "V" or m.kind == "Y" or m.kind == "K" or m.kind == "B" then
        m.who = P.ValidWho(f[4])
        if not m.who then
            return nil
        end
        if m.kind == "V" then
            m.role = P.ROLES[f[5]] and f[5] or nil
            m.stars, m.report = int(f[6], 0, 5), int(f[7], 0, 5)
            m.paid = int(f[8], 0, HH.MAX_FARE * 2) or 0
            if not (m.role and m.stars and m.report) or (m.stars == 0 and m.report == 0) then
                return nil -- a vote says something
            end
        elseif m.kind == "B" then
            m.on, m.at = f[5] == "1", int(f[6], 0)
            if not (f[5] == "1" or f[5] == "0") or not m.at then
                return nil
            end
        end
    elseif m.kind == "P" then
        m.ahead = int(f[4], 0, 9)
        if not m.ahead then
            return nil
        end
    elseif m.kind == "N" then
        m.names = {}
        for who in (f[4] or ""):gmatch("[^,]+") do
            if #m.names < P.MAX_NAMES and P.ValidWho(who) then
                m.names[#m.names + 1] = who
            end
        end
    elseif m.kind ~= "D" and m.kind ~= "L" and m.kind ~= "Q" then
        return nil
    end
    if (m.kind == "G" or m.kind == "X") and not m.reason then
        return nil
    end
    return m
end
