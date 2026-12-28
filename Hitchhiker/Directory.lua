-- Hitchhiker/Directory.lua
-- Who's on duty right now, and where they can take you. Everyone on duty says so (Protocol.lua's H) when they start,
-- when something riders care about changes, and every D.EVERY seconds; opening the window asks (Q) and each of them
-- answers. The Ride tab reads it for its three ways to travel, their prices and waits, and Elsewhere.lua joins it with
-- everyone heard outside Hitchhiker into who's available (E.People) and where they can take you (E.Stops).
--
-- Being listed promises nothing: a request still goes out to everyone, and the first to take it gets the ride.

local _, ns = ...
local HH = ns.HH
local R, S = ns.Rides, ns.Services

local D = {}
ns.Directory = D

D.EVERY = 120 -- seconds between your duty messages...
D.GAP = 10 -- ...and at least this many after a change
D.KEEP = 300 -- seconds before someone gone quiet leaves the list
D.ASK_GAP = 60 -- seconds before the window asks who's on duty again
D.ANSWER_GAP = 30 -- seconds before you answer the same player again
D.MOVED = 200 -- yards: a Mage or Warlock who's come this far says so
D.NEAR = 1500 -- yards from a Warlock to where you're going that still make the summon worth it
D.MEET_MAX = 3600 -- seconds away at which a Mage or driver isn't worth listing as nearby

local entries = {} -- key -> the H message, with key, heard, busy and (developer mode) sample
local mine = { sig = nil, at = nil, sent = 0, off = true } -- your own last duty message
local asked, answered = 0, {}

--- `sender` said what they're on duty for.
function D.Heard(sender, m, now, sample)
    if next(m.services) == nil then
        entries[sender] = nil
    else
        entries[sender] = {
            key = sender, services = m.services, faction = m.faction, level = m.level, ahead = m.ahead,
            busy = m.ahead > 0, helpers = m.helpers, portalPrice = m.portalPrice, summonPrice = m.summonPrice,
            foodPrice = m.foodPrice, cities = m.cities, conjures = m.conjures, pace = m.pace > 0 and m.pace or nil,
            at = m.at, trips = m.trips, heard = now, sample = sample,
        }
        if not sample then
            HH.Fire("OnDuty", sender, m, now)
        end
    end
    HH.Fire("Duty")
end

function D.Forget(key)
    if entries[key] then
        entries[key] = nil
        HH.Fire("Duty")
    end
end

--- Whether `key` told us they're on duty.
function D.Knows(key)
    return entries[key] ~= nil
end

--- How many trips `key`, on duty, says they've driven. Nil when they don't say.
function D.Trips(key)
    return entries[key] and entries[key].trips
end

--- Up to `max` names of those on duty who told us so themselves, for a player who asked: never blocked, banned, made-up
-- or `except`.
function D.Names(max, except)
    local list = {}
    for key, e in pairs(entries) do
        if #list < max and key ~= except and not e.sample and not HH.Shunned[key] then
            list[#list + 1] = key
        end
    end
    return list
end

--- Everyone on duty you could ride with: not blocked or banned, your faction unless you allow both.
function D.OnDuty()
    local list, faction = {}, HH.Faction()
    for key, e in pairs(entries) do
        if not HH.Shunned[key] and (e.faction == faction or HH.db.settings.otherFaction) then
            list[#list + 1] = e
        end
    end
    return list
end

--- How many are on duty, and for each service.
function D.Counts()
    local n = { all = 0, ride = 0, portal = 0, summon = 0, food = 0 }
    for _, e in ipairs(D.OnDuty()) do
        n.all = n.all + 1
        for service in pairs(e.services) do
            n[service] = n[service] + 1
        end
    end
    return n
end

local function price(e, service)
    local asks = service == "portal" and e.portalPrice or service == "summon" and e.summonPrice or 0
    return math.max(asks, R.CAST_FARE)
end

-- Free before busy, then cheap before dear, then near before far.
local function better(a, b)
    if a.busy ~= b.busy then
        return not a.busy
    elseif a.price ~= b.price then
        return a.price < b.price
    end
    return (a.seconds or math.huge) < (b.seconds or math.huge)
end

--- The Mages on duty who know `portal`, best first: { key, price, seconds (until you're together), busy }.
function D.Mages(portal, from)
    local list = {}
    for _, e in ipairs(D.OnDuty()) do
        if e.services.portal and e.cities:find(portal.key, 1, true) then
            local seconds = HH.DirectTime(e.at, from)
            if seconds and seconds <= D.MEET_MAX then
                list[#list + 1] = {
                    key = e.key, price = price(e, "portal"), seconds = seconds, busy = e.busy, ahead = e.ahead,
                    at = e.at,
                }
            end
        end
    end
    table.sort(list, better)
    return list
end

--- The Warlocks on duty near `to`, best first: { key, price, yards (from them to `to`), helpers, busy, at }.
function D.Warlocks(to)
    local list = {}
    for _, e in ipairs(D.OnDuty()) do
        local yards = e.services.summon and HH.Yards(e.at, to)
        if yards and yards <= D.NEAR then
            list[#list + 1] = {
                key = e.key, price = price(e, "summon"), yards = yards, seconds = HH.DirectTime(e.at, to),
                helpers = e.helpers, busy = e.busy, ahead = e.ahead, pace = e.pace, at = e.at,
            }
        end
    end
    table.sort(list, better)
    return list
end

--- The drivers on duty who could reach `from`, best first: { key, seconds, busy }.
function D.Drivers(from)
    local list = {}
    for _, e in ipairs(D.OnDuty()) do
        local seconds = e.services.ride and HH.DirectTime(e.at, from)
        if seconds and seconds <= D.MEET_MAX then
            list[#list + 1] = { key = e.key, price = 0, seconds = seconds, busy = e.busy, ahead = e.ahead, at = e.at }
        end
    end
    table.sort(list, better)
    return list
end

--- The Mages on duty who can bring `order` to `from` for someone of `level`, best first: { key, price (for all of it),
-- seconds, busy, ahead }.
function D.Cooks(order, from, level)
    local list = {}
    for _, e in ipairs(D.OnDuty()) do
        if e.services.food and S.Feeds(e.conjures, order, level) then
            local seconds = HH.DirectTime(e.at, from)
            if seconds and seconds <= D.MEET_MAX then
                list[#list + 1] = {
                    key = e.key, price = math.max(e.foodPrice, R.STACK_FARE) * R.Stacks(order), seconds = seconds,
                    busy = e.busy, ahead = e.ahead, at = e.at,
                }
            end
        end
    end
    table.sort(list, better)
    return list
end

--- What ordering `order` to `from` costs and takes: { service, order, min, fare, on, wait }.
function D.Food(order, from, level)
    local cooks = D.Cooks(order, from, level)
    return {
        service = "food", order = order, min = R.Floor("food", nil, nil, order), on = #cooks, people = cooks,
        fare = cooks[1] and cooks[1].price or S.USUAL_STACK * R.Stacks(order), wait = cooks[1] and cooks[1].seconds,
    }
end

local CAST_AND_CLICK = 20 -- seconds a portal or summon takes once everyone is together

--- Seconds a summon by `w` takes: what theirs usually do, for you and everyone before you.
function D.SummonTime(w)
    return (w and w.pace or CAST_AND_CLICK) * (1 + (w and w.ahead or 0))
end

--- The ways to get from `from` to `to`, in S.ORDER: { service, to (where it drops you), fare (what to offer), min,
-- wait (seconds until they're with you), seconds (door to door, when known), left (yards on foot after it), on (how
-- many are on duty for it), people (who they are, best first), helpers }. One that can't do the trip has `why` instead
-- of a fare.
function D.Options(from, to)
    local out = {}
    for _, service in ipairs(S.ORDER) do
        local o = { service = service, to = to, on = 0 }
        out[#out + 1] = o
        o.min = HH.MinFare(from, to, service)
        if not o.min then
            o.why = "The game won't say where you are"
        elseif service == "ride" then
            local drivers = D.Drivers(from)
            local trip = HH.CarriedTime(from, to)
            o.on, o.people, o.fare = #drivers, drivers, o.min
            o.wait = drivers[1] and drivers[1].seconds
            o.seconds = trip and trip + (o.wait or 0)
        elseif service == "portal" then
            local portal, left = S.PortalFor(from, to, HH.Faction())
            if not portal then
                o.why = left
            else
                local mages = D.Mages(portal, from)
                o.to = left > 0 and S.City(portal) or to
                o.on, o.people, o.left, o.portal = #mages, mages, left, portal
                o.fare = mages[1] and mages[1].price or S.USUAL
                o.wait = mages[1] and mages[1].seconds
                local walk = left > 0 and HH.Estimate(o.to, to) or 0
                o.seconds = walk and (o.wait or 0) + CAST_AND_CLICK + walk
            end
        else
            local yards = HH.Yards(from, to)
            if yards and yards <= S.LANDED then
                o.why = "You're almost there already"
            else
                local warlocks = D.Warlocks(to)
                local w = warlocks[1]
                if w and w.yards > S.SUMMON_NEAR then
                    o.to, o.left = w.at, w.yards -- a Warlock nearby: land with them, then walk
                else
                    o.left = 0
                end
                o.on, o.people, o.helpers = #warlocks, warlocks, w and w.helpers
                o.fare = w and w.price or S.USUAL
                o.seconds = D.SummonTime(w) + (o.left > 0 and w.seconds or 0)
                local toThem = o.left > 0 and HH.Yards(from, o.to)
                if toThem and toThem <= S.LANDED then
                    o.why = "The nearest Warlock on duty is right by you"
                end
            end
        end
    end
    return out
end

--- Everyone on duty with something for you at `from`, a row for each service: { key, service, price, busy, ahead, pace,
-- seconds (until you're there, or they're with you), helpers, to (a Warlock's stop), portals (a Mage's) }.
function D.People(from)
    local list = {}
    for _, e in ipairs(D.OnDuty()) do
        local near = HH.DirectTime(e.at, from)
        near = near and near <= D.MEET_MAX and near or nil
        local function add(service, row)
            row.key, row.service, row.busy, row.ahead = e.key, service, e.busy, e.ahead
            list[#list + 1] = row
        end
        if e.services.ride and near then
            add("ride", { price = 0, seconds = near })
        end
        if e.services.portal and near then
            local portals = {}
            for _, portal in ipairs(S.PORTALS) do
                if portal.map ~= from.map and e.cities:find(portal.key, 1, true) then
                    portals[#portals + 1] = portal
                end
            end
            if portals[1] then
                add("portal", { price = price(e, "portal"), seconds = near + CAST_AND_CLICK, portals = portals })
            end
        end
        local yards = e.services.summon and HH.Yards(from, e.at)
        if e.services.summon and e.at.map and not (yards and yards <= S.LANDED) then
            add("summon", { price = price(e, "summon"), seconds = D.SummonTime(e), pace = e.pace, helpers = e.helpers,
                to = e.at })
        end
        if e.services.food and near then
            add("food", { price = math.max(e.foodPrice, R.STACK_FARE), seconds = near })
        end
    end
    return list
end

---------------------------------------------------------------------------
-- Your own duty
---------------------------------------------------------------------------

-- What you're on duty for, as the message others get. Off duty: no services.
local function duty()
    local m = { kind = "H", id = "0", services = {}, faction = HH.Faction(), level = UnitLevel("player") }
    if HH.db.settings.driving and not HH.IsBanned(HH.state.me) then
        for _, service in ipairs(S.ALL) do
            if S.Offers(service) and S.Supplies(service) ~= 0 then
                m.services[service] = true
            end
        end
    end
    m.ahead = R.Ahead(HH.state)
    m.helpers = m.services.summon and S.Helpers() or 0
    m.portalPrice, m.summonPrice = HH.db.settings.portalPrice, HH.db.settings.summonPrice
    m.foodPrice = HH.db.settings.foodPrice
    m.cities = m.services.portal and S.MyCities() or ""
    m.conjures = m.services.food and S.MyConjures() or "00"
    m.pace = m.services.summon and HH.Pace() or 0
    m.at = HH.Here()
    m.trips = HH.Trips()
    return m
end

--- Your duty message when it's time to send one: something changed (at least D.GAP after the last), or D.EVERY has
-- passed. Off duty is said once. Nil otherwise.
function D.Due(now)
    local m = duty()
    local off = next(m.services) == nil
    if off and mine.off then
        return nil
    end
    local sig = {}
    for _, service in ipairs(S.ALL) do
        sig[#sig + 1] = tostring(m.services[service] == true)
    end
    sig = table.concat(sig, ",") .. ("|%d|%d|%d|%d|%d|%s%s"):format(m.ahead, math.min(m.helpers, S.HELPERS),
        m.portalPrice, m.summonPrice, m.foodPrice, m.cities, m.conjures)
    local moved = false
    if (m.services.portal or m.services.summon or m.services.food) and mine.at then
        local yards = HH.Yards(mine.at, m.at)
        moved = not yards or yards >= D.MOVED
    end
    local due = (sig ~= mine.sig or moved) and D.GAP or D.EVERY
    if not off and now - mine.sent < due then
        return nil
    end
    mine.sig, mine.at, mine.sent, mine.off = sig, m.at, now, off
    return { to = "CHANNEL", msg = m }
end

--- Your answer to `who` asking who's on duty: whispered, after a short random wait. Nothing when you're off duty.
function D.Answer(who, now)
    if answered[who] and now - answered[who] < D.ANSWER_GAP then
        return {}
    end
    local m = duty()
    if next(m.services) == nil then
        return {}
    end
    answered[who] = now
    return { { to = who, msg = m, delay = math.random() * 3 } }
end

--- Ask who's on duty, unless you just did.
function D.Ask(now)
    if now - asked < D.ASK_GAP then
        return {}
    end
    asked = now
    return { { to = "CHANNEL", msg = { kind = "Q", id = "0" } } }
end

--- Forget those gone quiet.
function D.Tick(now)
    local gone = false
    for key, e in pairs(entries) do
        if now - e.heard > D.KEEP and not e.sample then
            entries[key], gone = nil, true
        end
    end
    for who, at in pairs(answered) do
        if now - at > D.ANSWER_GAP then
            answered[who] = nil
        end
    end
    if gone then
        HH.Fire("Duty")
    end
end

--- Everyone taking requests for `service`, by key: who a request has to reach (Comm.lua, when the channel is mute).
-- Never a made-up sample player: these names get real whispers.
function D.Takers(service)
    local keys = {}
    for _, e in ipairs(D.OnDuty()) do
        if e.services[service] and not e.sample then
            keys[#keys + 1] = e.key
        end
    end
    return keys
end

--- Start over: a new login, or the tests.
function D.Reset()
    entries, answered, asked = {}, {}, 0
    mine = { sig = nil, at = nil, sent = 0, off = true }
end
