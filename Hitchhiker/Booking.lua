-- Hitchhiker/Booking.lua
-- Booking someone who sells through another addon (Elsewhere.lua's sources with a `book`): their addon gets the
-- request it understands, in a hidden whisper, and what it answers moves your ride card like a Hitchhiker driver's
-- words would. Nobody types anything.
--
--   request   Your request goes out on Hitchhiker as always. While nobody there takes it, B.Auto asks the sellers
--             elsewhere, the cheapest first, up to what the request may cost (ride.upTo: a fare you typed is the limit,
--             else the autoPay setting). One who asks more is only asked when you press Book. One seller at a time,
--             each once per request. No gold moves by itself: you still type the fare into the trade.
--   yes       The ride is theirs, at their price: the ride state machine hears it as an offer (HH.Inject), so
--             Hitchhiker's own drivers are told it's taken. ride.via is the service's name from then on.
--   food      The Mage has to find you, so while they're on their way each side tells the other where it is, and the
--             trade that pays for the order says you have it.
--   no        The card says why, and the next one is asked. After a yes, your request goes back up as it was.
--   silence   A yes is only words. Every step is said in chat too, and when they go quiet, or you're not in their group
--             a minute after the invite, the card says so and offers the next one (B.Stalled, B.Next).
--
-- We never claim to be the other addon: no version of it goes out, and nothing goes to its channel. Someone booked
-- this way isn't on Hitchhiker, so they're never rated or asked about.

local _, ns = ...
local HH = ns.HH
local E, R, S, D = ns.Elsewhere, ns.Rides, ns.Services, ns.Directory

local B = {}
ns.Booking = B

B.PATIENCE = 30 -- seconds Hitchhiker's own people on duty get before anyone elsewhere is asked
B.PLACE_EVERY, B.PLACE_AGAIN, B.PLACES = 15, 30, 40 -- seconds between two places we send, when it's the same one, and
-- how many a Mage gets for one order
B.IGNORED, B.IGNORED_FOR = 25, 900 -- a seller who's had this many seconds and said nothing is asked last for this long
B.INVITED_FOR = 60 -- seconds an invite stands before the game takes it back
B.SETTLE = 2 -- seconds after "paid" from their side: our own trade window tells it better, tip included

-- The one booking: { ride, key, src, o (what was asked, for src.book), at, again (asked twice), on (they said yes),
-- fare, to (your request's own, for when they back out), heard (their last word), told (you know they've stalled) }.
local booking
local orders = {} -- source key .. service -> when we asked, for services that allow only so many
local ignored = {} -- key -> when they last let a request of yours pass without a word
local picking = false -- you've just pressed Book: Auto keeps out of it

--- Whether `p` (Elsewhere.lua's) can be booked at `fare` without a word typed.
function B.Can(p, fare)
    local src = p and E.Source(p.from)
    return src ~= nil and src.book ~= nil and src.book.services[p.service] ~= nil and fare ~= nil
end

-- How `src` wants its people asked for `service`: wait, again, most (in ten minutes).
local function manners(src, service)
    local how = src.book.services[service]
    return type(how) == "table" and how or src.book
end

-- Whether another one may be asked now, and counts it when `add`.
local function allowed(src, service, add)
    local most, key, t = manners(src, service).most, src.key .. service, HH.Now()
    local times = orders[key] or {}
    orders[key] = times
    while times[1] and t - times[1] >= 600 do
        table.remove(times, 1)
    end
    if most and #times >= most then
        return false
    elseif add then
        times[#times + 1] = t
    end
    return true
end

--- Whom `ride` is waiting on for an answer, where they are ("Wuber"), their price and the seconds they have left to
--- answer, or nil.
function B.Asking(ride)
    if booking and booking.ride == ride and not booking.on then
        return booking.key, booking.src.name, booking.o.price,
            math.max(0, (manners(booking.src, booking.o.service).wait or 40) - (HH.Now() - booking.at))
    end
    return nil
end

-- The other addon's words, from its source: someone else's code when it came by AddSource.
local function words(name, ...)
    local fn = booking.src.book[name]
    if not fn then
        return nil
    end
    local ok, a, b, c = pcall(fn, ...)
    if ok then
        return a, b, c
    end
    return nil
end

local function say(name, ...)
    local text = words(name, booking.o, ...)
    if type(text) == "string" and not HH.IsSample(booking.key) then
        HH.SendOther(booking.src.prefix, booking.key, text)
    end
    return text ~= nil
end

local function callOff(late)
    if not booking.on and HH.Now() - booking.at >= B.IGNORED then
        ignored[booking.key] = HH.Now()
    end
    if not say("cancel", late) and booking.on then
        HH.Print(("%s can't be told by %s: whisper %s that you've called it off."):format(
            HH.Display(booking.key), booking.src.name, HH.Display(booking.key)))
    end
end

local function refused(ride, key, why)
    ride.answer = ("%s %s."):format(HH.Display(key), why)
    HH.Print(ride.answer)
    HH.Fire("Changed")
end

local function letters()
    local out = {}
    for i = 1, 6 do
        out[i] = string.char(math.random(2) == 1 and math.random(65, 90) or math.random(97, 122))
    end
    return table.concat(out)
end

--- Ask `p` for your request at `fare`. True, or false and why not.
function B.Ask(p, fare)
    local ride = HH.Ride()
    if not (ride and ride.role == "rider" and ride.state == "searching") then
        return false, "Request it first."
    elseif booking then
        return false, ("You're waiting for %s to answer."):format(HH.Display(booking.key))
    elseif p.service ~= "food" and #HH.GroupUnits() > 0 and not HH.PartyUnit(p.key) then
        return false, "You're in a group, so they can't invite you. Leave it first."
    elseif fare > (HH.Readable(GetMoney()) or 0) then
        return false, ("You only have %s."):format(HH.Money(GetMoney()))
    end
    local src = E.Source(p.from)
    if not allowed(src, p.service) then
        return false, ("That's enough orders on %s for now. Try again in a few minutes."):format(src.name)
    end
    local portal = ride.service == "portal" and S.PortalTo(ride.to) or nil
    booking = {
        ride = ride, key = p.key, src = src, at = HH.Now(), place = p.to, fare = ride.fare, to = ride.to,
        o = { id = letters(), service = p.service, price = fare, faction = HH.Faction(),
            map = portal and portal.map or ride.order and HH.Here().map, to = p.wire or p.to and p.to.text,
            order = ride.order, level = UnitLevel("player"), seller = p },
    }
    ride.tried = ride.tried or {}
    ride.tried[p.key], ride.answer = true, nil
    if not say("request") then
        booking = nil
        return false, HH.Display(p.key) .. " can't do this one after all."
    end
    allowed(src, p.service, true)
    HH.Print(("Asking %s on %s, for %s."):format(HH.Display(p.key), src.name, HH.Money(fare)))
    HH.Fire("Changed")
    return true
end

--- What a seller's button does: books `p` for option `o` at `fare`, or opens a whisper with the words ready when their
-- side takes no bookings. `ride`: your request that's out already, if it's for that one.
function B.Buy(p, o, fare, ride)
    if not B.Can(p, fare) then
        E.Whisper(p.key, E.AskText(p, o, fare or ride and ride.fare or o.fare))
        return true
    end
    if not ride then
        local to = p.to or o.to
        picking = true
        local least = HH.MinFare(HH.Here(), to or HH.Here(), o.service, o.order) or 0
        local ok, why = HH.Request(math.max(fare, least), to, o.service, o.order, B.Limit())
        picking = false
        if not ok then
            return false, why
        end
    end
    return B.Ask(p, fare)
end

--- The most a request may cost without asking you, when you name no fare yourself.
function B.Limit()
    return HH.db.settings.autoPay
end

-- Whether a Mage as far as `p` may be sent for: on your continent, or we don't know where they are.
local function near(p)
    return p.map == nil or p.map == HH.Here().map or E.Continent(p.map) == E.Continent(HH.Here().map)
end

--- The seller who'd be asked first without you for option `o`, and their price: the cheapest (for food, those in your
--- zone before the rest) who takes bookings and wants no more than `limit`, none of `tried`. Those who've just let a
--- request of yours pass come last. Nil when there's none.
function B.First(o, limit, tried)
    limit = math.min(limit, HH.Readable(GetMoney()) or 0)
    local last, lastAsks
    for _, p in ipairs(E.Sellers(o)) do
        local asks = E.Asks(p, o)
        if B.Can(p, asks) and asks <= limit and not (tried and tried[p.key]) and not HH.IsSample(p.key)
            and (p.service ~= "food" or near(p)) then
            if not ignored[p.key] or HH.Now() - ignored[p.key] >= B.IGNORED_FOR then
                return p, asks
            elseif not last then
                last, lastAsks = p, asks
            end
        end
    end
    return last, lastAsks
end

--- What `ride` may cost without asking you.
function B.UpTo(ride)
    return math.max(ride.fare or 0, ride.upTo or 0)
end

--- Asks the next one, when there's nobody to wait for.
function B.Auto()
    local ride = HH.Ride()
    if booking or picking or not ride or ride.role ~= "rider" or ride.state ~= "searching" or ride.test
        or ride.service ~= "food" and #HH.GroupUnits() > 0
        or #D.Takers(ride.service) > 0 and HH.Now() - ride.created < B.PATIENCE then
        return
    end
    local p, asks = B.First(E.Wanted(ride), B.UpTo(ride), ride.tried)
    if p then
        B.Ask(p, asks)
    end
end

local function inject(m)
    m.id = booking.ride.id
    HH.Inject(booking.key, m, "WHISPER", booking.src.name)
end

local replies = {}

-- How long they say it takes: the card counts it down.
local function wait(seconds)
    if seconds and seconds >= 0 and seconds <= 3600 then
        booking.ride.eta, booking.ride.etaAt = math.floor(seconds), HH.Now()
    end
end

local YES = { summon = "They'll invite you to a group: accept it, and stay where you are.",
    portal = "They're coming to you.", food = "They're bringing it to you." }

function replies.accepted(price, seconds)
    if booking.on then
        return
    end
    local ride, key, asked = booking.ride, booking.key, booking.o.price
    if price and price > asked then
        callOff()
        booking = nil
        refused(ride, key, ("wants %s now, not %s"):format(HH.Money(price), HH.Money(asked)))
        return
    end
    booking.on = true
    ride.fare, ride.to, ride.via = price or asked, booking.place or ride.to, booking.src.name
    inject({ kind = "O", faction = HH.Faction(), level = 0 })
    wait(seconds)
    HH.Print(("%s said yes on %s, for %s. %s"):format(HH.Display(key), ride.via, HH.Money(ride.fare),
        YES[ride.service] or ""))
end

function replies.declined(why)
    local ride, key, on = booking.ride, booking.key, booking.on
    why = (on and "backed out" or "said no") .. (why and ": " .. HH.Clean(why, 60) or "")
    if on then -- they had said yes
        ride.fare, ride.to, ride.via, ride.payee = booking.fare, booking.to, nil, nil
        inject({ kind = "X", reason = ride.state == "assigned" and "busy" or "driver" })
    end
    booking, ignored[key] = nil, nil
    refused(ride, key, why)
end

function replies.place(ahead, seconds)
    if booking.on and type(ahead) == "number" then
        local ride, before = booking.ride, booking.ride.ahead
        inject({ kind = "P", ahead = math.max(0, math.min(ahead, 9)) })
        wait(seconds)
        if ride.ahead ~= before then
            HH.Print(ride.ahead == 0 and ("You're next in %s's line."):format(HH.Display(booking.key))
                or ("%d before you in %s's line."):format(ride.ahead, HH.Display(booking.key)))
        end
    end
end

function replies.at(place, here)
    local ride = booking.ride
    if not booking.on or ride.state ~= "assigned" then
        return
    end
    if place then
        place.text = HH.MapName(place.map) or ""
        inject({ kind = "E", eta = HH.Estimate(place, HH.Here()), at = place })
    end
    if here then
        inject({ kind = "S", state = "arrived" })
    end
end

local stages = {}

local function step(state)
    return function()
        inject({ kind = "S", state = state })
    end
end
stages.riding, stages.dropped = step("riding"), step("dropped")

function stages.arrived()
    inject({ kind = "S", state = "arrived" })
    if booking.ride.service == "summon" and #HH.GroupUnits() == 0 then
        HH.Print(HH.Display(booking.key) .. " invited you to a group. Press Accept.")
    end
end

function stages.casting()
    HH.Print(HH.Display(booking.key) .. " is summoning you. Take it when the game asks.")
    inject({ kind = "C", seconds = S.CAST[booking.ride.service] or 5, helpers = S.HELPERS })
end

function stages.stopped()
    HH.Print("The summon didn't go through. " .. HH.Display(booking.key) .. " can cast it again.")
    inject({ kind = "C", seconds = 0, helpers = S.HELPERS })
end

-- Their side saw the fare, or ended the ride. Ours counts the trade itself, a moment later at most.
local function settled(ended)
    return function()
        local ride = booking.ride
        C_Timer.After(B.SETTLE, function()
            if HH.Ride() ~= ride then
                return
            elseif not ended then
                HH.Paid(HH.Owed(ride))
            else
                if R.ORDER[ride.state] < R.ORDER.dropped then
                    HH.Landed()
                end
                if HH.Ride() == ride then
                    HH.Finish()
                end
            end
        end)
    end
end
stages.paid, stages.done = settled(false), settled(true)

function stages.gift()
    local ride = booking.ride
    ride.fare = 0
    HH.Print(HH.Display(booking.key) .. " covers this one: you owe nothing.")
    if ride.state == "dropped" then
        HH.Finish()
    end
end

function replies.stage(stage, payee)
    if booking.on and stages[stage] then
        booking.ride.payee = payee and HH.Key(payee) or booking.ride.payee
        stages[stage]()
    end
end

--- A whisper with `src`'s prefix from `key`. True when it was about your booking.
function B.Heard(src, key, text)
    if not (booking and booking.src == src and booking.key == key) then
        return false
    end
    local kind, a, b = words("reply", text, booking.o)
    if not replies[kind or ""] then
        return false
    end
    booking.heard, booking.told = HH.Now(), nil
    replies[kind](a, b)
    return true
end

--- Seconds since whoever does `ride` last said anything, or nil when it isn't booked elsewhere.
function B.Since(ride)
    return booking and booking.on and booking.ride == ride and HH.Now() - booking.heard or nil
end

--- What's wrong with a booking they said yes to: "quiet" (no word for too long), "invite" (the group invite ran out),
-- or nil.
function B.Stalled(ride)
    local since = B.Since(ride)
    local quiet = since and booking.src.book.quiet
    if not since or #HH.GroupUnits() > 0 then
        return nil
    elseif ride.state == "assigned" then
        return quiet and quiet[ride.service] and since >= quiet[ride.service] and "quiet" or nil
    end
    return ride.state == "arrived" and ride.service == "summon" and HH.Now() - ride.stateAt >= B.INVITED_FOR
        and "invite" or nil
end

--- Gives up on whoever said yes: they're told, and your request goes back up, so the next one is asked.
function B.Next(ride)
    if not B.Since(ride) then
        return false, "They've moved on already."
    end
    local key, from = booking.key, ride.state
    callOff()
    ride.fare, ride.to, ride.via, ride.payee = booking.fare, booking.to, nil, nil
    if from ~= "assigned" then
        ride.state = "assigned" -- you never got into their group, so nothing has happened yet
    end
    inject({ kind = "X", reason = "busy" })
    booking = nil
    refused(ride, key, "didn't come through")
    return true
end

--- You and whoever you booked are together, for services that don't say so themselves.
function B.Met(ride)
    if booking and booking.on and booking.ride == ride then
        inject({ kind = "S", state = "arrived" })
    end
end

--- Food you've booked was traded to you: it's here.
function B.Delivered(ride)
    if booking and booking.on and booking.ride == ride and ride.order then
        inject({ kind = "S", state = "dropped" })
    end
end

--- Our own message `m` to `key`: said their way when that's whom you booked (true), so nothing of ours goes to them.
function B.Sent(key, m)
    if not (booking and booking.on and booking.key == key) then
        return false
    elseif m.kind == "X" then
        callOff()
    end
    return true
end

--- `key` isn't on any more.
function B.Gone(key)
    if booking and booking.key == key and not booking.on then
        local ride = booking.ride
        booking = nil
        refused(ride, key, "isn't on any more")
    end
end

-- Tells whoever is on their way to you where you are now.
local function track(now)
    local ride, since = booking.ride, now - (booking.placedAt or 0)
    if R.ORDER[ride.state] >= R.ORDER.dropped or since < B.PLACE_EVERY or (booking.places or 0) >= B.PLACES then
        return
    end
    local here = HH.Here()
    if not here.map then
        return
    end
    local spot = ("%d %.3f %.3f"):format(here.map, here.x, here.y)
    local n = (booking.places or 0) + 1
    if (spot ~= booking.placed or since >= B.PLACE_AGAIN) and say("position", here, n == B.PLACES) then
        booking.places, booking.placed, booking.placedAt = n, spot, now
    end
end

--- Asks once more, gives up on someone who doesn't answer, and moves on to the next (Comm.lua's ticker).
function B.Tick(now)
    if booking and booking.on then
        track(now)
        if not booking.told and B.Stalled(booking.ride) then
            booking.told = true
            HH.Print(HH.Display(booking.key)
                .. " has gone quiet. Wait, whisper them, or press Someone else on the card.")
            HH.Fire("Ride", "stalled", booking.ride, HH.state)
            HH.Fire("Changed")
        end
    elseif booking then
        local book, waited = manners(booking.src, booking.o.service), now - booking.at
        if waited >= (book.wait or 40) then
            local ride, key = booking.ride, booking.key
            callOff(true)
            booking = nil
            refused(ride, key, "didn't answer")
        elseif book.again and not booking.again and waited >= book.again then
            booking.again = true
            say("request")
        end
    end
    B.Auto()
end

--- A new login.
function B.Reset()
    booking, orders, ignored = nil, {}, {}
end

HH.On("Ride", function(name, ride, seat)
    if not booking or seat ~= HH.state or booking.ride ~= ride then
        return
    elseif name == "ended" or name == "assigned" and not booking.on then
        if not booking.on then
            callOff() -- you called it off, or someone on Hitchhiker was first
        elseif ride.state == "done" and booking.src.book.received then
            say((ride.paid or 0) > 0 and "received" or "cancel")
        end
        booking = nil
    end
end)
HH.On("Changed", B.Auto)
HH.On("Duty", B.Auto)
