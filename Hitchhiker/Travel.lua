-- Hitchhiker/Travel.lua
-- How far and how long: yards between places, the time to get somewhere, and the fare floor for a trip.
--
-- The time is the fastest of three guesses:
--   * Our own planner (Routes.lua): flight paths, boats, zeppelins and the tram, from the client's own tables.
--   * Polestar's route planner, when Polestar is installed (Polestar.Nav.API.Estimate, called at runtime only:
--     Polestar is GPL and none of its code is copied here). It knows flight paths you have, boats and zeppelins,
--     and, from where you stand, your Hearthstone. It times every walk at running speed.
--   * Straight there at your best speed: flying where you can fly, else your mount, else running with the best
--     speed spell you know (Aspect of the Cheetah, Travel Form, Ghost Wolf). Speeds are learned from the game as you
--     play (GetUnitSpeed while mounted, flying or running), per character; until then, typical values.
--
-- The fare floor (Rides.MinFare) depends only on the two places, so every copy works out the same number: riders
-- can't ask for less, and drivers never see a request that does.

local _, ns = ...
local HH = ns.HH
local R = ns.Rides
local readable = HH.Readable

local RUN = 7 -- yd/s, running
local MOUNT = 11.2 -- yd/s, a 60% mount, until we've seen yours
local MOUNT_UP = 3 -- seconds to summon a mount
local GROUND_DETOUR, AIR_DETOUR = 1.25, 1.05 -- roads bend; the air mostly doesn't
local CACHE_FOR = 3 -- seconds an estimate is reused

-- Spells that speed up running, by spell ID, and how much (Forever IDs unverified: the learned speed covers it).
local SPEED_SPELLS = {
    [5118] = 1.3, -- Aspect of the Cheetah
    [13159] = 1.3, -- Aspect of the Pack
    [783] = 1.4, -- Travel Form
    [2645] = 1.4, -- Ghost Wolf
}

---------------------------------------------------------------------------
-- Places
---------------------------------------------------------------------------

--- `p` in world yards: continent ID, x (north), y (west). Nil when it has no map position or the client won't say.
function HH.World(p)
    if not (p and p.map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then
        return nil
    end
    local ok, continent, pos = pcall(C_Map.GetWorldPosFromMapPos, p.map, CreateVector2D(p.x, p.y))
    continent = ok and readable(continent)
    if type(continent) ~= "number" then
        return nil
    end
    local x, y = HH.XY(pos)
    if not x then
        return nil
    end
    return continent, x, y
end

--- Straight-line yards from `a` to `b` when both are on one continent; `a` nil means you.
function HH.Yards(a, b)
    a = a or HH.Here()
    local ca, ax, ay = HH.World(a)
    local cb, bx, by = HH.World(b)
    if not ca or ca ~= cb then
        return nil
    end
    local dx, dy = bx - ax, by - ay
    return math.floor(math.sqrt(dx * dx + dy * dy) + 0.5)
end

--- The least `service` (default: a ride) from `from` to `to` may pay, in copper (Rides.Floor). Nil when either has no
-- position.
function HH.MinFare(from, to, service, order)
    if not (from and from.map and to and to.map) then
        return nil
    end
    if service and service ~= "ride" then
        return R.Floor(service, nil, nil, order)
    end
    local ca = HH.World(from)
    local cb = HH.World(to)
    if ca and cb and ca ~= cb then
        return R.MinFare(nil, true)
    end
    return R.MinFare(HH.Yards(from, to) or 0)
end

---------------------------------------------------------------------------
-- Your speed
---------------------------------------------------------------------------

local function speeds()
    local db = HH.db
    if not db then
        return {}
    end
    db.speeds = type(db.speeds) == "table" and db.speeds or {}
    local me = HH.UnitKey("player") or "?"
    db.speeds[me] = type(db.speeds[me]) == "table" and db.speeds[me] or {}
    return db.speeds[me]
end

local function known(spell)
    local fn = C_SpellBook and C_SpellBook.IsSpellKnown
    if not fn then
        return false
    end
    local ok, yes = pcall(fn, spell)
    return ok and readable(yes) == true
end

local mountCount -- usable mounts you own, counted once (and again when you learn one)
local function hasMount()
    if mountCount == nil then
        mountCount = 0
        local J = C_MountJournal
        local ok, ids = pcall(function()
            return J and J.GetMountIDs and J.GetMountIDs()
        end)
        for _, id in ipairs(ok and type(ids) == "table" and ids or {}) do
            -- name, spellID, icon, isActive, isUsable, sourceType, isFavorite, isFactionSpecific, faction,
            -- shouldHideOnChar, isCollected (isUsable is false indoors, so it isn't asked)
            local got, _, _, _, _, _, _, _, _, _, hidden, collected = pcall(J.GetMountInfoByID, id)
            if got and readable(collected) == true and readable(hidden) ~= true then
                mountCount = mountCount + 1
                break
            end
        end
    end
    return mountCount > 0
end

--- Your best speeds in yd/s: { run, mount (nil without one), fly (nil where you can't fly or never have) }.
function HH.Speeds()
    local learned = speeds()
    local run = RUN
    for spell, factor in pairs(SPEED_SPELLS) do
        if known(spell) then
            run = math.max(run, RUN * factor)
        end
    end
    run = math.max(run, learned.run or 0)
    local mount = hasMount() and math.max(learned.mount or MOUNT, run) or nil
    local fly
    if learned.fly and mount and IsFlyableArea and readable(IsFlyableArea()) == true then
        fly = learned.fly
    end
    return { run = run, mount = mount, fly = fly }
end

-- Learn from what the game says you're doing: the fastest you've run, ridden and flown.
local function learn()
    if not (HH.db and GetUnitSpeed) then
        return
    end
    local ok, _, run, flight = pcall(GetUnitSpeed, "player")
    run, flight = ok and readable(run), ok and readable(flight)
    if type(run) ~= "number" then
        return
    end
    local learned = speeds()
    local mounted = IsMounted and readable(IsMounted()) == true
    local flying = IsFlying and readable(IsFlying()) == true
    if flying and type(flight) == "number" and flight > RUN then
        learned.fly = math.max(learned.fly or 0, math.min(flight, 60))
    elseif mounted and run > RUN then
        learned.mount = math.max(learned.mount or 0, math.min(run, 30))
    elseif not mounted and run >= RUN then
        learned.run = math.max(learned.run or 0, math.min(run, RUN * 1.5))
    end
end

---------------------------------------------------------------------------
-- Estimates
---------------------------------------------------------------------------

--- Polestar's public API (Polestar.Nav.API, version 1 or later), when Polestar is installed and loaded.
function HH.Polestar()
    local api = type(Polestar) == "table" and type(Polestar.Nav) == "table" and Polestar.Nav.API
    if type(api) == "table" and (tonumber(api.version) or 0) >= 1 and type(api.Estimate) == "function" then
        return api
    end
    return nil
end

local walkAt, walkSpeed, walkUp -- your best speed off a flight path, once a moment: a plan asks hundreds of times

--- Seconds between two spots on one continent (world yards), at your best speed.
function HH.WalkTime(ax, ay, bx, by)
    if walkAt ~= GetTime() then
        local s = HH.Speeds()
        walkAt, walkSpeed, walkUp = GetTime(), (s.mount or s.run) / GROUND_DETOUR, s.mount and MOUNT_UP or 0
    end
    local dx, dy = ax - bx, ay - by
    return math.sqrt(dx * dx + dy * dy) / walkSpeed + walkUp
end

--- Straight there at your best speed: seconds and how, or nil when the places aren't on one continent.
function HH.DirectTime(from, to)
    local yards = HH.Yards(from, to)
    if not yards then
        return nil
    end
    local s = HH.Speeds()
    local mounted = IsMounted and readable(IsMounted()) == true
    local up = (from == nil and mounted) and 0 or MOUNT_UP
    if s.fly then
        return yards * AIR_DETOUR / s.fly + up, "flying"
    elseif s.mount and yards > 150 then
        return yards * GROUND_DETOUR / s.mount + up, "mounted"
    end
    return yards * GROUND_DETOUR / s.run, "running"
end

local cache = {}
-- A place to within a few yards; you (`p` nil) by where you stand now, so moving refreshes your estimates.
local function key(p)
    local prefix = ""
    if not p then
        p, prefix = HH.Here(), "you@"
    end
    return ("%s%s:%d:%d"):format(prefix, tostring(p.map), math.floor((p.x or 0) * 500),
        math.floor((p.y or 0) * 500))
end

--- Seconds for a driver to carry someone from `from` to `to`: straight there, or over a ship when they have to.
function HH.CarriedTime(from, to)
    local seconds, how = HH.DirectTime(from, to)
    if not seconds then
        local plan = ns.Routes.Plan(from, to, true)
        seconds, how = plan and plan.seconds, "route"
    end
    return seconds and math.floor(seconds + 0.5), how
end

--- Seconds to get from `from` to `to` (`from` nil: from you, Hearthstone included) and how ("polestar", "route",
-- "flying", "mounted", "running"), and with "route" its plan (Routes.lua); nil when no guess knows. Cached a few
-- seconds, so call it as often as you redraw.
function HH.Estimate(from, to)
    if not (to and to.map) then
        return nil
    end
    local k = key(from) .. ">" .. key(to)
    local t = GetTime()
    local hit = cache[k]
    if hit and t - hit.at < CACHE_FOR then
        return hit.seconds, hit.how, hit.plan
    end
    local seconds, how = HH.DirectTime(from, to)
    local plan = ns.Routes.Plan(from, to)
    if plan and #plan.legs > 1 and (not seconds or plan.seconds < seconds) then
        seconds, how = plan.seconds, "route"
    else
        plan = nil
    end
    local api = HH.Polestar()
    if api then
        local ok, ps, why = pcall(api.Estimate, from and from.map, from and from.x, from and from.y, to.map, to.x,
            to.y)
        if ok and type(ps) == "number" and (not seconds or ps < seconds) then
            seconds, how, plan = ps, "polestar", nil
        elseif ok and why == "busy" and hit then
            return hit.seconds, hit.how, hit.plan -- Polestar's budget for this frame is spent: keep the last answer
        end
    end
    if not seconds then
        return nil
    end
    seconds = math.floor(seconds + 0.5)
    if next(cache) and hit == nil then
        for old, v in pairs(cache) do
            if t - v.at >= CACHE_FOR then
                cache[old] = nil
            end
        end
    end
    cache[k] = { at = t, seconds = seconds, how = how, plan = plan }
    return seconds, how, plan
end

--- "under a minute", "4 min", "1 h 10 min". No seconds: "45 s" beside a "45s" fare reads as money.
function HH.Duration(seconds)
    seconds = math.max(0, math.floor(tonumber(seconds) or 0))
    if seconds < 60 then
        return "under a minute"
    elseif seconds < 3600 then
        return ("%d min"):format(math.floor(seconds / 60 + 0.5))
    end
    return ("%d h %d min"):format(math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

HH.HERE_YARDS = 10 -- this close counts as being there

--- How far `p` is from you: "2140 yd, 6 min" (just the yards when it's under a minute, just the time when it's on
-- another continent), "where you are" within HH.HERE_YARDS; nil when unknown.
function HH.Away(p)
    local yards, secs = HH.Yards(nil, p), HH.Estimate(nil, p)
    if yards and yards <= HH.HERE_YARDS then
        return "where you are"
    elseif yards and secs and secs >= 60 then
        return ("%d yd, %s"):format(yards, HH.Duration(secs))
    end
    return yards and ("%d yd"):format(yards) or secs and HH.Duration(secs) or nil
end

---------------------------------------------------------------------------
-- The ride's goal
---------------------------------------------------------------------------

--- Where the driver heads now: the pickup until the rider is aboard, then the destination. A Mage only goes to the
-- pickup, and a Warlock stays put. Place and label, or nil.
function HH.Goal(ride)
    if not ride or ride.service == "summon" or (ride.service ~= "ride" and ride.state == "riding") then
        return nil
    end
    if ride.state == "assigned" or ride.state == "arrived" or ride.state == "offered" then
        return ride.from, "Pickup"
    elseif ride.state == "riding" then
        return ride.to, "Destination"
    end
    return nil
end

--- The ride to navigate: your own as driver, or in developer mode the test driver's. Ride and seat, or nil.
function HH.NavRide()
    for _, seat in ipairs({ HH.state, HH.test }) do
        local ride = seat and HH.Ride(seat)
        if ride and ride.role == "driver" and ride.state ~= "offered" and ride.service ~= "summon" then
            return ride, seat
        end
    end
    return nil
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
pcall(events.RegisterEvent, events, "NEW_MOUNT_ADDED")
pcall(events.RegisterEvent, events, "COMPANION_LEARNED")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        C_Timer.NewTicker(2, learn)
    else
        mountCount = nil
    end
end)
