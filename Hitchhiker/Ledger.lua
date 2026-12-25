-- Hitchhiker/Ledger.lua
-- What you keep after a ride: the history, your star ratings of the people you rode with, the problems you
-- reported and your blocklist. Your stars and reports are also shared with every copy (Network.lua), where they
-- make up each player's public rating; your blocklist and your notes stay yours.
--
-- Hitchhiker holds no gold, so it can't refund anyone. A report records what went wrong, blocks the player (their
-- requests and offers stop reaching you) and gives you the ride's log to paste into a ticket or a message.

local _, ns = ...
local HH = ns.HH

HH.REPORTS = {
    rider = { "Driver never came", "Driver left me partway", "Driver asked for more gold", "Rude or harassing",
        "Something else" },
    driver = { "Rider didn't show", "Rider didn't pay", "Rider paid less than the fare", "Rude or harassing",
        "Something else" },
}

--- The problems you can report about `ride`, naming who it was with: HH.REPORTS for your seat, in the same order (their
-- numbers go on the wire), with "Driver" and "Rider" said the way that service does.
function HH.Reasons(ride)
    local who = ns.Services.WHO[ride.service or "ride"]:gsub("^%l", string.upper)
    local out = {}
    for i, reason in ipairs(HH.REPORTS[ride.role] or {}) do
        if ride.service == "food" and reason == "Driver left me partway" then
            reason = "Driver brought the wrong things"
        end
        out[i] = reason:gsub("^Driver", who)
    end
    return out
end

local function person(key)
    local people = HH.db.people
    people[key] = people[key] or { rides = 0, stars = 0, rated = 0, reports = 0 }
    return people[key]
end

--- Keep a finished or cancelled ride in the history (newest last, at most HH.HISTORY).
function HH.Record(ride)
    local history = HH.db.history
    ride.record = true
    ride.castFor, ride.castAt, ride.helpers, ride.stateAt, ride.ahead = nil, nil, nil, nil, nil -- the ride card's
    history[#history + 1] = ride
    while #history > HH.HISTORY do
        table.remove(history, 1)
    end
    if ride.partner and ride.state == "done" and not ride.test then
        local p = person(ride.partner)
        p.rides = p.rides + 1
        p.last = ride.ended
        if ride.role == "driver" then
            HH.Worked(0, ride.paid or 0, 1)
        end
    end
    ns.Network.Receipt(ride) -- so your copy can tell a real vote about you from a made-up one
end

---------------------------------------------------------------------------
-- What driving earns you
---------------------------------------------------------------------------

local WORK_DAYS = 60 -- days kept
local ENOUGH = 1800 -- seconds on duty before an hour of the day counts toward your best

local function work()
    local db = HH.db
    db.work = type(db.work) == "table" and db.work or {}
    db.work.days = db.work.days or {} -- ["2026-12-25"] = { on (seconds on duty), gold (copper), trips }
    db.work.hours = db.work.hours or {} -- [0..23] = the same, for that hour of any day
    return db.work
end

--- You were on duty `seconds` longer, earned `copper` or finished `trips` just now.
function HH.Worked(seconds, copper, trips)
    local w, now = work(), GetServerTime()
    local day, hour = date("%Y-%m-%d", now), tonumber(date("%H", now))
    for _, at in ipairs({ { w.days, day }, { w.hours, hour } }) do
        local list, key = at[1], at[2]
        if not list[key] then
            list[key] = { on = 0, gold = 0, trips = 0 }
            local oldest, n = nil, 0
            for d in pairs(w.days) do
                n = n + 1
                oldest = (not oldest or d < oldest) and d or oldest
            end
            if n > WORK_DAYS then
                w.days[oldest] = nil
            end
        end
        local e = list[key]
        e.on, e.gold, e.trips = e.on + seconds, e.gold + copper, e.trips + trips
    end
end

--- The trips you've driven for others, on any of your characters.
function HH.Trips()
    local n = 0
    for _, e in pairs(work().hours) do
        n = n + e.trips
    end
    return n
end

-- What a driver, Mage or Warlock is called on Hitchhiker after so many trips.
HH.RANKS = { { 0, "Newcomer" }, { 1, "Thumb Up" }, { 5, "Backpacker" }, { 25, "Navigator" }, { 100, "Trailblazer" },
    { 250, "Road Captain" }, { 1000, "Legend of the Road" } }

--- The rank for `trips`, and the next one's name and trips (nil at the top).
function HH.RankOf(trips)
    local at = 1
    for i, rank in ipairs(HH.RANKS) do
        at = trips >= rank[1] and i or at
    end
    local after = HH.RANKS[at + 1]
    return HH.RANKS[at][2], after and after[2], after and after[1]
end

local function perHour(e)
    return e.on > 0 and e.gold / e.on * 3600 or 0
end

--- What you've made driving: { today, week, all ({ on, gold, trips, rate (copper an hour on duty) }), hours ([0..23] =
-- copper an hour, nil until you've been on duty then for ENOUGH), best (your best hour, or nil) }. Nil when you never
-- have.
function HH.Earnings()
    local w = ns.Sample and ns.Sample.work or work()
    if next(w.hours) == nil then
        return nil
    end
    local out = { hours = {} }
    local function sum(from)
        local s = { on = 0, gold = 0, trips = 0 }
        for day, e in pairs(w.days) do
            if day >= from then
                s.on, s.gold, s.trips = s.on + e.on, s.gold + e.gold, s.trips + e.trips
            end
        end
        s.rate = perHour(s)
        return s
    end
    local now = GetServerTime()
    out.today = sum(date("%Y-%m-%d", now))
    out.week = sum(date("%Y-%m-%d", now - 6 * 86400))
    out.all = { on = 0, gold = 0, trips = 0 }
    for hour, e in pairs(w.hours) do
        out.all.on, out.all.gold, out.all.trips = out.all.on + e.on, out.all.gold + e.gold, out.all.trips + e.trips
        if e.on >= ENOUGH then
            out.hours[hour] = perHour(e)
            if e.gold > 0 and (not out.best or out.hours[hour] > out.hours[out.best]) then
                out.best = hour
            end
        end
    end
    out.all.rate = perHour(out.all)
    return out
end

local PACE_OF = 10 -- your last summons that count

--- Seconds your summons usually take, from the match to the landing. Nil until you've done three.
function HH.Pace()
    local total, n = 0, 0
    for i = #HH.db.history, 1, -1 do
        local ride = HH.db.history[i]
        if ride.role == "driver" and ride.service == "summon" and ride.state == "done" and not ride.test then
            local from, to
            for _, entry in ipairs(ride.log or {}) do
                from = entry.e == "assigned" and entry.t or from
                to = entry.e == "dropped" and entry.t or to
            end
            if from and to and to > from then
                total, n = total + to - from, n + 1
            end
            if n == PACE_OF then
                break
            end
        end
    end
    return n >= 3 and math.floor(total / n + 0.5) or nil
end

--- Rate the ride 1 to 5 stars; rating it again replaces your earlier stars.
function HH.Rate(ride, stars)
    if not ride.partner or stars < 1 or stars > 5 then
        return
    end
    local p = person(ride.partner)
    if ride.stars then
        p.stars, p.rated = p.stars - ride.stars, p.rated - 1
    end
    ride.stars = stars
    p.stars, p.rated = p.stars + stars, p.rated + 1
    HH.ShareVote(ride)
    HH.Fire("Changed")
end

--- Record a problem with the ride and block the other player.
function HH.Report(ride, reason, note)
    if not ride.partner then
        return
    end
    ride.report = { reason = reason, note = HH.Clean(note, 200), at = GetServerTime() }
    local p = person(ride.partner)
    p.reports = p.reports + 1
    HH.ShareVote(ride)
    HH.Block(ride.partner, reason)
end

function HH.Block(key, reason)
    HH.db.blocked[key] = { at = GetServerTime(), reason = reason }
    HH.Fire("Changed")
end

function HH.Unblock(key)
    HH.db.blocked[key] = nil
    HH.Fire("Changed")
end

function HH.IsBlocked(key)
    return HH.db.blocked[key] ~= nil
end

--- What's known of `key`: the public rating from everyone who rode with them ("4.8 stars from 23, 1 report"),
-- then your own rides with them ("you: 3 rides, 5.0"). "Banned" first when an admin banned them. Nil for a stranger.
function HH.Reputation(key)
    local parts = {}
    local s = HH.PublicRating(key)
    if s.banned then
        parts[#parts + 1] = "BANNED"
    end
    if s.stars then
        parts[#parts + 1] = ("%.1f stars from %d"):format(s.stars, s.rated)
    end
    if s.reports > 0 then
        parts[#parts + 1] = s.reports == 1 and "1 report" or (s.reports .. " reports")
    end
    local p = HH.db.people[key]
    if p and (p.rides > 0 or p.rated > 0) then
        local mine = p.rides == 1 and "you: 1 ride" or ("you: " .. p.rides .. " rides")
        if p.rated > 0 then
            mine = mine .. (", %.1f"):format(p.stars / p.rated)
        end
        parts[#parts + 1] = mine
    end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

local STATE_TEXT = {
    requested = "Requested", offered = "Offered to drive", assigned = "Matched", arrived = "Driver at pickup",
    riding = "Rider aboard", dropped = "Dropped off", paid = "Paid", done = "Done", cancelled = "Cancelled",
    lost = "Another driver took it", ["driver busy"] = "Driver dropped out",
}
HH.STATE_TEXT = STATE_TEXT

--- The ride as plain text, for a ticket or a message: who, where, what was paid and every step with its time.
function HH.LogText(ride)
    local who = ns.Services.WHO[ride.service or "ride"]
    local lines = {
        ("Hitchhiker %s %s"):format(ride.service or "ride", ride.id or "?"),
        ("You were the %s. %s: %s"):format(ride.role == "rider" and "rider" or who,
            ride.role == "rider" and who:gsub("^%l", string.upper) or "Rider",
            ride.partner and HH.Display(ride.partner) or "none"),
        ("From: %s"):format(ride.from and ride.from.text or "?"),
        ride.order and "Order: " .. ns.Services.OrderText(ride.order)
            or ("To: %s"):format(ride.to and ride.to.text or "?"),
        ("Fare: %s. Paid by trade: %s."):format(HH.Money(ride.fare), HH.Money(ride.paid)),
    }
    for _, entry in ipairs(ride.log or {}) do
        lines[#lines + 1] = ("%s  %s%s"):format(date("%Y-%m-%d %H:%M:%S", entry.t), STATE_TEXT[entry.e] or entry.e,
            entry.note and (" (" .. HH.Display(entry.note) .. ")") or "")
    end
    if ride.report then
        lines[#lines + 1] = ("Reported: %s%s"):format(ride.report.reason,
            ride.report.note ~= "" and (". " .. ride.report.note) or "")
    end
    return table.concat(lines, "\n")
end
