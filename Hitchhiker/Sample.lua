-- Hitchhiker/Sample.lua
-- Developer mode's sample data, for trying every screen (and taking screenshots) with nobody else around:
--
--   * Riders asking for rides, portals and summons right now. This client plays them (Comm.lua's sample seats), so you
--     can take one and drive it end to end: they accept, wait at the pickup, climb aboard (or step through) and pay.
--   * Drivers, Mages and Warlocks on duty, so the Ride tab has prices, waits and places to leave for.
--   * A ride history: rides you gave and took over the last two weeks, rated, one cancelled, one reported.
--   * What other players say: public ratings for all of them and for you, a report, and payment records from both
--     sides of a ride (one that matches, one that doesn't) for the Admin tab.
--
-- Every player in it is made up, nothing of it leaves the client, and Clear takes it all away again.

local _, ns = ...
local HH = ns.HH
local Net = ns.Network
local D, E = ns.Directory, ns.Elsewhere

local S = {}
ns.Sample = S

local DAY = 86400

-- Riders asking now. pickup/dest: map fractions from where you stand. extra: paid over the trip's floor up front;
-- tip: added at drop-off.
S.RIDERS = {
    { key = "Mira-Thistlewood", level = 24, pickup = { 0.05, -0.03 }, dest = { 0.22, 0.14 }, tip = 500 },
    { key = "Doran-Ashvale", level = 41, pickup = { -0.08, 0.04 }, dest = { -0.25, 0.2 }, extra = 2000 },
    { key = "Kessa-Brightwater", level = 17, pickup = { 0.11, 0.09 }, dest = { 0.3, -0.12 } },
    { key = "Tobin-Ironmantle", level = 58, pickup = { -0.04, -0.1 }, dest = { 0.1, -0.3 }, otherFaction = true },
    { key = "Edda-Runewright", level = 36, pickup = { 0.03, 0.05 }, service = "portal", extra = 2000 },
    { key = "Jory-Saltmarsh", level = 52, pickup = { 0.2, 0.2 }, dest = { 0.004, 0.004 }, service = "summon",
        extra = 7000 },
    { key = "Bree-Honeywell", level = 28, pickup = { 0.02, -0.04 }, service = "food", order = { water = 2, bread = 1 },
        extra = 1500, tip = 300 },
}

-- On duty now. offset: map fractions from where you stand; place: somewhere else. cities: how many portals.
S.DUTY = {
    { key = "Nyla-Swiftwind", level = 60, services = { ride = true, portal = true, food = true },
        offset = { 0.02, 0.03 }, cities = 3, portalPrice = 5000, conjures = "76", foodPrice = 1000, trips = 41 },
    { key = "Orla-Spellwright", level = 46, services = { portal = true, food = true }, offset = { -0.06, 0.02 },
        cities = 2, portalPrice = 6500, conjures = "55", foodPrice = 800, ahead = 1, trips = 6 },
    { key = "Corin-Valebright", level = 60, services = { ride = true }, offset = { 0.08, -0.06 }, trips = 0 },
    { key = "Vex-Hollowgrave", level = 60, services = { summon = true }, helpers = 2, summonPrice = 10000, pace = 75,
        trips = 132, place = { map = 1428, x = 0.29, y = 0.38, text = "Blackrock Mountain, Burning Steppes" } },
    { key = "Sable-Nightthorn", level = 57, services = { summon = true }, helpers = 2, summonPrice = 8000,
        place = { map = 1434, x = 0.27, y = 0.77, text = "Booty Bay, Stranglethorn Vale" } },
    { key = "Dorn-Ashgrave", level = 49, services = { summon = true }, helpers = 1, summonPrice = 7500,
        place = { map = 1446, x = 0.39, y = 0.2, text = "Zul'Farrak, Tanaris" } },
}

-- Heard elsewhere: in chat, and on Wuber.
S.ELSEWHERE = {
    { key = "Garnet-Ashwick", service = "summon", side = "sell", price = 6000, pace = 95, source = "Wuber",
        helpers = 2, trips = 59, rank = "Black Cab",
        to = { map = 1421, x = 0.44, y = 0.68, text = "Shadowfang Keep, Silverpine Forest" } },
    { key = "Hobb-Tanglebeard", service = "portal", side = "sell", price = 4000, source = "Trade", city = true,
        line = "WTS ports all cities 40s pst" },
    { key = "Wynn-Copperpot", service = "food", side = "sell", price = 3000, ranks = "77", source = "Wuber",
        rank = "Crumb Courier", atLeast = 5 },
    { key = "Pell-Marlowe", service = "portal", side = "buy", price = 4500, source = "Trade", city = true,
        line = "WTB port 45s, at the bank" },
    { key = "Runa-Skyfall", service = "summon", side = "buy", source = "General", line = "anyone summoning here?" },
}

-- What driving has earned you, by hour of the day: minutes on duty, silver, trips.
S.WORK = { [12] = { 60, 55, 2 }, [13] = { 60, 80, 2 }, [17] = { 60, 90, 3 }, [18] = { 120, 260, 6 },
    [19] = { 180, 510, 11 }, [20] = { 180, 620, 13 }, [21] = { 120, 330, 7 }, [22] = { 60, 95, 2 } }

-- Your past rides. role: yours. report: index into HH.REPORTS[role].
S.PAST = {
    { key = "Lysa-Fernhollow", role = "driver", hours = 3, minutes = 4, fare = 2000, tip = 500, stars = 5,
        from = "Trade District, Stormwind City", to = "Sentinel Hill, Westfall", theirStars = 5 },
    { key = "Corin-Valebright", role = "rider", hours = 26, minutes = 6, fare = 2300, stars = 5,
        from = "Goldshire, Elwynn Forest", to = "Darkshire, Duskwood", theirStars = 5 },
    { key = "Pip-Copperkettle", role = "driver", hours = 50, minutes = 5, fare = 3200, tip = 1000, stars = 4,
        from = "The Commons, Ironforge", to = "Thelsamar, Loch Modan", theirStars = 5 },
    { key = "Bram-Oakhurst", role = "driver", hours = 75, minutes = 2, fare = 2600, cancelled = "rider",
        from = "Lakeshire, Redridge Mountains", to = "Stormwind Harbor, Stormwind City" },
    { key = "Nyla-Swiftwind", role = "rider", hours = 122, minutes = 7, fare = 3800, tip = 400, stars = 5,
        from = "Auberdine, Darkshore", to = "Astranaar, Ashenvale", theirStars = 4 },
    { key = "Ulric-Frostmane", role = "driver", hours = 196, minutes = 6, fare = 3500, paid = 2000, stars = 1,
        report = 3, note = "Paid 20s of the 35s fare, then logged off.", theirReport = 3,
        from = "Menethil Harbor, Wetlands", to = "Gates of Ironforge, Dun Morogh" },
    { key = "Ivy-Larkspur", role = "rider", hours = 290, minutes = 9, fare = 2900, stars = 4,
        from = "Booty Bay, Stranglethorn Vale", to = "Grom'gol Base Camp, Stranglethorn Vale", theirStars = 5 },
}

-- Other players who rode with them; their stars make up the public ratings.
S.VOTERS = { "Aldric-Stonebrook", "Wren-Hollowmere", "Garrick-Duskbane", "Sela-Moonrise", "Hal-Embermoor",
    "Tess-Marrowfield", "Ansel-Greyford", "Rowan-Kettleby", "Elsie-Pennywhistle", "Fenn-Briarwood",
    "Maren-Coldwater", "Oswin-Thatcher" }

-- How many of the voters rated each one, and their stars in turn.
local VOTES = { ["Mira-Thistlewood"] = 9, ["Doran-Ashvale"] = 4, ["Kessa-Brightwater"] = 3,
    ["Tobin-Ironmantle"] = 6, ["Lysa-Fernhollow"] = 11, ["Corin-Valebright"] = 12, ["Pip-Copperkettle"] = 5,
    ["Bram-Oakhurst"] = 2, ["Nyla-Swiftwind"] = 8, ["Ulric-Frostmane"] = 3, ["Ivy-Larkspur"] = 7,
    ["Orla-Spellwright"] = 4, ["Vex-Hollowgrave"] = 12, ["Sable-Nightthorn"] = 6, ["Dorn-Ashgrave"] = 3 }
local STARS = { 5, 5, 4, 5, 5, 3, 5, 4, 5, 5, 4, 5 }

local keys -- every made-up name, as a set

function S.Keys()
    if not keys then
        keys = {}
        for _, list in ipairs({ S.RIDERS, S.PAST, S.DUTY, S.ELSEWHERE }) do
            for _, p in ipairs(list) do
                keys[p.key] = true
            end
        end
        for _, v in ipairs(S.VOTERS) do
            keys[v] = true
        end
    end
    return keys
end

--- Whether `key` is one of the made-up sample players.
function HH.IsSample(key)
    return key ~= nil and S.Keys()[key] == true
end

local function otherFaction()
    return HH.Faction() == "H" and "A" or "H"
end

-- A spot `d` (map fractions) from `here`, named like a map pin.
local function spot(here, d)
    local x = math.min(math.max(here.x + d[1], 0.03), 0.97)
    local y = math.min(math.max(here.y + d[2], 0.03), 0.97)
    local name = HH.MapName(here.map) or "Map"
    return { map = here.map, x = x, y = y, text = HH.Clean(("%s (%d, %d)"):format(name, x * 100, y * 100)) }
end

local function vote(who, voter, v)
    local votes = Net.DB().votes
    votes[who] = votes[who] or {}
    votes[who][voter] = { ride = v.ride, role = v.role, stars = v.stars or 0, report = v.report or 0,
        paid = v.paid or 0, at = v.at }
end

local function pastRide(p, i, now)
    local ended = now - p.hours * 3600
    local start = ended - p.minutes * 60 - 90
    local paid = p.cancelled and 0 or (p.paid or (p.fare + (p.tip or 0)))
    local ride = {
        id = "sample" .. i, role = p.role, partner = p.key, fare = p.fare, paid = paid,
        from = { text = p.from }, to = { text = p.to }, faction = HH.Faction(), partnerFaction = HH.Faction(),
        state = p.cancelled and "cancelled" or "done", reason = p.cancelled, created = start, matched = start + 40,
        ended = ended, updated = ended, stars = p.stars, test = true, sample = true, record = true,
    }
    local steps = { { "requested", HH.Money(p.fare) }, { "assigned", p.key } }
    if p.cancelled then
        steps[#steps + 1] = { "cancelled", p.cancelled }
    else
        for _, s in ipairs({ { "arrived" }, { "riding" }, { "dropped" }, { "paid", HH.Money(paid) }, { "done" } }) do
            steps[#steps + 1] = s
        end
    end
    ride.log = {}
    for n, s in ipairs(steps) do
        local t = n == #steps and ended or start + (n - 1) * math.floor((ended - start) / #steps)
        ride.log[n] = { t = t, e = s[1], note = s[2] }
    end
    if p.report then
        ride.report = { reason = HH.REPORTS[p.role][p.report], note = p.note or "", at = ended + 60 }
    end
    return ride
end

-- The letters of your faction's portals (Services.lua).
local function cityLetters()
    local letters = ""
    for _, portal in ipairs(ns.Services.PORTALS) do
        letters = letters .. (portal.faction == HH.Faction() and portal.key or "")
    end
    return letters
end

-- One of your faction's cities that isn't the one you're in.
local function city(here)
    for _, portal in ipairs(ns.Services.PORTALS) do
        if portal.faction == HH.Faction() and portal.map ~= here.map then
            return ns.Services.City(portal)
        end
    end
end

--- Developer mode: fill Hitchhiker with the sample data (replacing any from before). True, or false and why.
function S.Load()
    if not (HH.state and HH.Debug()) then
        return false, "Developer mode only."
    end
    local here = HH.Here()
    if not here.map then
        return false, "The game won't say where you are here. Step outside and try again."
    end
    S.Clear()
    local now, me = HH.Now(), HH.state.me

    -- Riders asking now.
    for _, r in ipairs(S.RIDERS) do
        local from = spot(here, r.pickup)
        local to = r.order and from or r.dest and spot(here, r.dest) or city(here)
        local min = HH.MinFare(from, to, r.service, r.order)
        if not min then
            return false, "No distances on this map. Try another zone."
        end
        HH.SampleRequest(r.key, {
            service = r.service, order = r.order, fare = min + (r.extra or 0), min = min, from = from, to = to,
            level = r.level,
            faction = r.otherFaction and otherFaction() or HH.Faction(),
        }, r.tip)
    end

    -- On duty now.
    for _, d in ipairs(S.DUTY) do
        D.Heard(d.key, {
            services = d.services, faction = HH.Faction(), level = d.level, ahead = d.ahead or 0,
            helpers = d.helpers or 0, portalPrice = d.portalPrice or 0, summonPrice = d.summonPrice or 0,
            foodPrice = d.foodPrice or 0, conjures = d.conjures or "00", pace = d.pace or 0,
            cities = d.cities and cityLetters():sub(1, d.cities) or "", at = d.place or spot(here, d.offset),
            trips = d.trips,
        }, now, true)
    end

    -- Everyone else's drivers and riders.
    for _, p in ipairs(S.ELSEWHERE) do
        local portals = {}
        for _, portal in ipairs(p.city and p.side == "sell" and ns.Services.PORTALS or {}) do
            portals[#portals + 1] = portal.faction == HH.Faction() and portal or nil
        end
        E.Sample({ key = p.key, service = p.service, side = p.side, price = p.price, pace = p.pace, source = p.source,
            from = p.source == "Wuber" and "Wuber" or "chat", ranks = p.ranks, map = p.ranks and here.map,
            at = p.ranks and HH.MapName(here.map),
            to = p.to, line = p.line, helpers = p.helpers, trips = p.trips, rank = p.rank, atLeast = p.atLeast,
            portals = portals, heard = now })
    end

    -- What driving has earned you.
    S.work = { days = {}, hours = {} }
    for hour, w in pairs(S.WORK) do
        S.work.hours[hour] = { on = w[1] * 60, gold = w[2] * 100, trips = w[3] }
    end
    S.work.days[date("%Y-%m-%d", now)] = { on = 5400, gold = 28500, trips = 6 }
    S.work.days[date("%Y-%m-%d", now - 2 * DAY)] = { on = 10800, gold = 54000, trips = 12 }

    -- Your history, your say on each partner, and theirs on you.
    local history, people = HH.db.history, HH.db.people
    for i = #S.PAST, 1, -1 do -- the oldest first, as they'd have been recorded
        local p = S.PAST[i]
        local ride = pastRide(p, i, now)
        history[#history + 1] = ride
        local mine = { rides = 0, stars = 0, rated = 0, reports = 0, last = ride.ended }
        if ride.state == "done" then
            mine.rides = 1
        end
        local theirRole, myRole = p.role == "driver" and "R" or "D", p.role == "driver" and "D" or "R"
        if p.stars or p.report then
            mine.stars, mine.rated = p.stars or 0, p.stars and 1 or 0
            mine.reports = p.report and 1 or 0
            vote(p.key, me, { ride = ride.id, role = theirRole, stars = p.stars, report = p.report,
                paid = ride.paid, at = ride.ended + 60 })
        end
        if p.theirStars or p.theirReport then
            vote(me, p.key, { ride = ride.id, role = myRole, stars = p.theirStars, report = p.theirReport,
                paid = ride.paid, at = ride.ended + 120 })
        end
        people[p.key] = mine
        if p.report then
            HH.db.blocked[p.key] = { at = ride.ended + 60, reason = ride.report.reason }
        end
    end
    while #history > HH.HISTORY do
        table.remove(history, 1)
    end

    -- Everyone else's say: the public ratings.
    local subjects = {}
    local listed = {}
    for _, list in ipairs({ S.RIDERS, S.PAST, S.DUTY }) do
        for _, p in ipairs(list) do
            if not listed[p.key] then
                listed[p.key] = true
                local role = (list == S.RIDERS or p.role == "driver") and "R" or "D"
                subjects[#subjects + 1] = { key = p.key, role = role, n = VOTES[p.key] or 3, i = #subjects + 1 }
            end
        end
    end
    for _, s in ipairs(subjects) do
        for j = 1, s.n do
            local voter = S.VOTERS[j]
            vote(s.key, voter, { ride = ("sv%dn%d"):format(s.i, j), role = s.role,
                stars = STARS[(s.i + j) % #STARS + 1], paid = 1800 + ((s.i * 7 + j * 3) % 20) * 100,
                at = now - ((j * 5 + s.i) % 170 + 1) * DAY })
        end
    end
    -- A rude rider: one report among the stars.
    vote("Tobin-Ironmantle", S.VOTERS[2], { ride = "sv4n2", role = "R", stars = 1, report = 4, paid = 2400,
        at = now - 2 * DAY })
    -- A payment both sides' copies saw the same...
    vote("Mira-Thistlewood", S.VOTERS[1], { ride = "smira1", role = "R", stars = 5, paid = 2200, at = now - DAY })
    vote(S.VOTERS[1], "Mira-Thistlewood", { ride = "smira1", role = "D", stars = 5, paid = 2200, at = now - DAY })
    -- ...and one they didn't: the driver says 15s came, the rider's copy saw 25s go.
    vote("Doran-Ashvale", S.VOTERS[3], { ride = "sdoran1", role = "R", stars = 2, report = 3, paid = 1500,
        at = now - 4 * DAY })
    vote(S.VOTERS[3], "Doran-Ashvale", { ride = "sdoran1", role = "D", stars = 3, paid = 2500,
        at = now - 4 * DAY })

    HH.Fire("Network")
    HH.Fire("Changed")
    HH.Print(("Sample data: %d riders asking near you, %d past rides, ratings for %d players. Clear it on the "
        .. "Debug tab."):format(#S.RIDERS, #S.PAST, #subjects + 1))
    return true
end

--- Take every trace of the sample data away: its riders, rides, history, ratings, blocks and votes.
function S.Clear()
    local set = S.Keys()
    local yours = HH.state and HH.Ride(HH.state)
    HH.DropSampleSeats()
    if yours and set[yours.partner or ""] and _G.HitchhikerRate then
        _G.HitchhikerRate:Hide() -- no rating for a ride that's being cleared away
    end
    for _, d in ipairs(S.DUTY) do
        D.Forget(d.key)
    end
    E.Reset(true)
    S.work = nil
    local history = HH.db.history
    for i = #history, 1, -1 do
        if history[i].sample or set[history[i].partner or ""] then
            table.remove(history, i)
        end
    end
    for key in pairs(set) do
        HH.db.people[key] = nil
        HH.db.blocked[key] = nil
    end
    local net = Net.DB()
    for _, field in ipairs({ "votes", "denied" }) do
        for who, voters in pairs(net[field]) do
            if set[who] then
                net[field][who] = nil
            else
                for voter in pairs(voters) do
                    if set[voter] then
                        voters[voter] = nil
                    end
                end
                if next(voters) == nil then
                    net[field][who] = nil
                end
            end
        end
    end
    for _, field in ipairs({ "mine", "sent" }) do
        for who in pairs(net[field]) do
            if set[who] then
                net[field][who] = nil
            end
        end
    end
    HH.Fire("Network")
    HH.Fire("Changed")
    return true
end

--- Whether any sample data is loaded.
function S.Loaded()
    if next(HH.samples or {}) then
        return true
    end
    for _, ride in ipairs(HH.db.history) do
        if ride.sample then
            return true
        end
    end
    local votes = Net.DB().votes
    for _, r in ipairs(S.RIDERS) do
        if votes[r.key] then
            return true
        end
    end
    return false
end
