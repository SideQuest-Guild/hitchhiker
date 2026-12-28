-- Hitchhiker/Earners.lua
-- Developer accounts only (HH.IsDev): about how much drivers make, and how fast, on Hitchhiker and on every service
-- Elsewhere.lua hears (the Earners tab).
--
-- Nobody says what they earn, so this counts what they do say, where everyone can hear it: how many trips they've done
-- and what they ask. When someone's count goes up between two of their announcements, those trips count at the price
-- they asked. That leaves out tips and trips nobody confirmed, and takes each addon's count at its word. A service that
-- only tells how many people rated someone (`rated`) gives a least: not everyone rates.
--
-- An hour is an hour they were heard on duty: the time between two announcements close enough together that they can't
-- have left. Trips made while you weren't listening count toward the gold, not toward the speed.
--
-- Nothing is sent and nobody is asked anything for this. Other copies record nothing.

local _, ns = ...
local HH = ns.HH
local E, D = ns.Elsewhere, ns.Directory

local M = {}
ns.Earners = M

M.DAYS = 8 -- days kept one by one, for "today" and "7 days"
M.KEEP = 60 * 86400 -- seconds without a word before someone is forgotten
M.MAX = 600 -- people kept
M.ENOUGH = 900 -- seconds heard on duty before a speed means anything
M.FASTEST = 20 -- seconds: a count that rises quicker than this a trip isn't trips (a restored backup, a made-up number)

local function book()
    local all = HH.db.earners
    if type(all) ~= "table" then
        all = { since = HH.Now(), people = {} }
        HH.db.earners = all
    end
    return all
end

local function blank()
    return { gold = 0, trips = 0, on = 0, timed = 0 } -- timed: the gold made while we were listening
end

local function add(to, gold, trips, on, timed)
    to.gold, to.trips, to.on, to.timed = to.gold + gold, to.trips + trips, to.on + on, to.timed + timed
end

-- Drops the days nobody asks about any more, and the people gone longest when there are too many.
local function prune(all, now)
    local first = date("%Y-%m-%d", now - M.DAYS * 86400)
    local n, oldest = 0, nil
    for id, p in pairs(all.people) do
        if now - p.at > M.KEEP then
            all.people[id] = nil
        else
            n = n + 1
            oldest = (not oldest or p.at < all.people[oldest].at) and id or oldest
            for day in pairs(p.days) do
                if day < first then
                    p.days[day] = nil
                end
            end
        end
    end
    if n > M.MAX then
        all.people[oldest] = nil
    end
end

--- `key` was heard on `from` ("Hitchhiker" or a source's key) at `now`: s = { service, count (trips, or ratings when
-- `least`), price (copper for one trip, when known), least, rank, keep (seconds until their next word is due) }.
function M.Saw(from, key, s, now)
    local all = book()
    local id = from .. " " .. key
    local p = all.people[id]
    if not p then
        p = { from = from, key = key, at = now, first = now, all = blank(), days = {} }
        all.people[id] = p
        prune(all, now)
    end
    local passed = math.max(0, now - p.at)
    local on = passed <= s.keep and passed or 0
    local trips = s.count and p.count and s.count - p.count or 0
    if trips < 0 or trips > 2 + passed / M.FASTEST then
        trips = 0 -- another count altogether: start from it
    end
    local gold = trips * (p.price or s.price or 0) -- what they asked while they made them
    if trips > 0 or on > 0 then
        local day = date("%Y-%m-%d", now)
        p.days[day] = p.days[day] or blank()
        for _, to in ipairs({ p.all, p.days[day] }) do
            add(to, gold, trips, on, on > 0 and gold or 0)
        end
    end
    p.at, p.service, p.rank, p.least = now, s.service, s.rank, s.least
    p.count, p.price = s.count or p.count, s.price or p.price
end

---------------------------------------------------------------------------
-- What to make of an announcement
---------------------------------------------------------------------------

local function mean(list)
    local total, n = 0, 0
    for _, v in pairs(list) do
        if v and v > 0 then
            total, n = total + v, n + 1
        end
    end
    return n > 0 and math.floor(total / n) or nil
end

-- What a Hitchhiker driver gets for a trip: what their riders' copies saw them paid, else what they ask. A carried ride
-- has no asking price.
local function fare(key, m)
    local paid = {}
    for voter, vote in pairs(ns.Network.DB().votes[key] or {}) do
        paid[voter] = vote.role == "D" and vote.paid or nil
    end
    return mean(paid) or mean({ m.services.portal and m.portalPrice, m.services.summon and m.summonPrice })
        or m.services.food and m.foodPrice > 0 and m.foodPrice * 2 or nil -- one water, one bread
end

HH.On("OnDuty", function(key, m, now)
    if HH.IsDev() then
        local service
        for _, any in ipairs(ns.Services.ALL) do
            service = m.services[any] and any or service
        end
        M.Saw("Hitchhiker", key, { service = service, count = m.trips, price = fare(key, m), keep = D.KEEP }, now)
    end
end)

HH.On("Heard", function(p)
    local src = E.Source(p.from)
    -- A line of chat says nothing of trips. A Mage who also sells food says the same count twice: the portals have it.
    if src and src.prefix and p.side == "sell" and (p.trips or p.rated) and HH.IsDev() then
        M.Saw(p.from, p.key, { service = p.service, count = p.trips or p.rated, least = not p.trips,
            price = p.prices and mean(p.prices) or p.price, rank = p.rank, keep = p.keep or src.keep }, p.heard)
    end
end)

---------------------------------------------------------------------------
-- Reading it
---------------------------------------------------------------------------

M.PERIODS = { { "today", "Today" }, { "week", "7 days" }, { "all", "All" } }

local function sum(p, period, now)
    if period == "all" then
        return p.all
    end
    local s, from = blank(), date("%Y-%m-%d", period == "today" and now or now - 6 * 86400)
    for day, d in pairs(p.days) do
        if day >= from then
            add(s, d.gold, d.trips, d.on, d.timed)
        end
    end
    return s
end

local function rate(s)
    return s.on >= M.ENOUGH and s.timed / s.on * 3600 or nil
end

-- You, from your own ledger: the gold that came in, tips and all.
local function you(period)
    local earned = HH.Earnings()
    local s = earned and earned[period]
    if not s or s.trips == 0 then
        return nil
    end
    return { from = "Hitchhiker", key = HH.state.me, you = true, gold = s.gold, trips = s.trips,
        rate = s.on >= M.ENOUGH and s.rate or nil, service = "ride", at = HH.Now(), count = HH.Trips() }
end

--- Who made something in `period` ("today", "week" or "all"), the most gold first, or the fastest (`fast`):
-- { from, key, service, gold, trips, rate (copper an hour, nil when not heard for long enough), price, count, least,
-- rank, at, you }. `from` narrows it to one service. Then the sums for each service, { gold, trips, people, least }, by
-- its key, and how many people are being watched.
function M.Board(period, fast, from)
    local now, rows, sums, watched = HH.Now(), {}, {}, 0
    local function put(row)
        local s = sums[row.from] or { gold = 0, trips = 0, people = 0 }
        sums[row.from] = s
        s.gold, s.trips, s.people = s.gold + row.gold, s.trips + row.trips, s.people + 1
        s.least = s.least or row.least
        if not from or row.from == from then
            rows[#rows + 1] = row
        end
    end
    local mine = you(period)
    if mine then
        put(mine)
    end
    for _, p in pairs(book().people) do
        watched = watched + 1
        local s = sum(p, period, now)
        if s.trips > 0 then
            put({ from = p.from, key = p.key, service = p.service, gold = s.gold, trips = s.trips, rate = rate(s),
                on = s.on, price = p.price, count = p.count, least = p.least, rank = p.rank, at = p.at })
        end
    end
    table.sort(rows, function(a, b)
        local x, y = a.gold, b.gold
        if fast then
            x, y = a.rate or -1, b.rate or -1
        end
        if x ~= y then
            return x > y
        elseif a.gold ~= b.gold then
            return a.gold > b.gold
        end
        return a.key < b.key
    end)
    return rows, sums, watched
end

--- When the watching began (server time).
function M.Since()
    return book().since
end

--- Forget everyone and start over.
function M.Clear()
    HH.db.earners = nil
    HH.Fire("Changed")
end

--- Whether to stay in the other services' channels all the time you're logged in, not only while you look for someone.
function HH.Watching()
    return HH.IsDev() and HH.db.settings.watch == true
end
