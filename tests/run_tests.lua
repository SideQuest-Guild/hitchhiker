-- luajit tests/run_tests.lua (from the hitchhiker/ directory)
-- Runs Hitchhiker outside the game against a small fake of the WoW API. UI/*.lua is not loaded: it's owned by
-- someone else and not under test here.

local failures, count = 0, 0
local function test(name, fn)
    count = count + 1
    local ok, err = pcall(fn)
    if not ok then
        failures = failures + 1
        print("FAIL " .. name .. "\n  " .. tostring(err))
    end
end
local function eq(got, want, what)
    if got ~= want then
        error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2)
    end
end

---------------------------------------------------------------------------
-- Fake client
---------------------------------------------------------------------------

local SECRET = setmetatable({}, { __tostring = function() return "<secret>" end })
function issecretvalue(v) return v == SECRET end

date = os.date -- the client has no `os`, but exposes `date` as a global

-- A single fake clock every test advances by hand. GetServerTime() is the one source of truth Comm.lua,
-- Ledger.lua and the Rides network harness below all read from.
local clock = 1000
function GetServerTime() return clock end

-- C_Timer: a list of pending items, each either one-shot (fired once, removed) or a ticker (re-armed on fire).
local timers = {}
C_Timer = {
    After = function(delay, fn)
        timers[#timers + 1] = { at = clock + delay, fn = fn }
    end,
    NewTicker = function(interval, fn)
        local t = { at = clock + interval, fn = fn, interval = interval }
        timers[#timers + 1] = t
        return { Cancel = function() t.cancelled = true end }
    end,
}

-- Runs every timer due by `clock + seconds`, in order, re-arming tickers, then lands the clock exactly there.
local function advance(seconds)
    local target = clock + seconds
    while true do
        local soonest, idx
        for i, t in ipairs(timers) do
            if not t.cancelled and (not soonest or t.at < soonest.at) then
                soonest, idx = t, i
            end
        end
        if not soonest or soonest.at > target then
            break
        end
        clock = soonest.at
        if soonest.interval then
            soonest.at = clock + soonest.interval
        else
            table.remove(timers, idx)
        end
        soonest.fn()
    end
    clock = target
end

-- Units: token -> { name, second, faction, level }. "player" is you; "NPC" is whoever the trade window is open
-- with; "party1".."party4" are party members.
local units
local function resetUnits()
    units = { player = { name = "Me", faction = "Alliance", level = 10 } }
end
resetUnits()
function UnitExists(u) return units[u] ~= nil end
function UnitName(u)
    local unit = units[u]
    return unit and unit.name, unit and unit.second
end
function UnitFactionGroup(u)
    local unit = units[u]
    return unit and unit.faction
end
function UnitLevel(u)
    local unit = units[u]
    return unit and unit.level or 0
end
UNKNOWNOBJECT = "Unknown"

-- Chat channels. `channelIndexes` is name -> number for channels you're in, as GetChannelName reports; a join
-- puts you in at the number the test set in `joinGives` (0 or nil: the join fails).
local channelIndexes, joinGives = {}, {}
function GetChannelName(name) return channelIndexes[name] or 0 end
local joinedChannels, leftChannels = {}, {}
function JoinTemporaryChannel(name)
    joinedChannels[#joinedChannels + 1] = name
    channelIndexes[name] = joinGives[name]
end
function LeaveChannelByName(name)
    leftChannels[#leftChannels + 1] = name
    channelIndexes[name] = nil
end
function GetChannelList()
    local list = {}
    for name, n in pairs(channelIndexes) do
        if n > 0 then
            list[#list + 1] = { n, name }
        end
    end
    table.sort(list, function(a, b) return a[1] < b[1] end)
    local out = {}
    for _, c in ipairs(list) do
        out[#out + 1], out[#out + 2], out[#out + 3] = c[1], c[2], false
    end
    return unpack(out)
end
NUM_CHAT_WINDOWS = 0 -- no chat frames in the fake client; Comm.lua's hideChannel loop does nothing

-- Outgoing addon messages, captured instead of sent.
local sentAddon = {}
C_ChatInfo = {
    RegisterAddonMessagePrefix = function() end,
    SendAddonMessage = function(prefix, text, dist, target)
        sentAddon[#sentAddon + 1] = { prefix = prefix, text = text, dist = dist, target = target }
        return true
    end,
    SwapChatChannelsByChannelIndex = function(a, b)
        for name, n in pairs(channelIndexes) do
            if n == a then
                channelIndexes[name] = b
            elseif n == b then
                channelIndexes[name] = a
            end
        end
    end,
}

-- CreateFrame: enough of a frame for Comm.lua and Trade.lua's top-level `CreateFrame("Frame")` + RegisterEvent +
-- SetScript("OnEvent", ...), and for Trade.lua's bar (never built in these tests: TradeFrame stays nil).
local function newFrame()
    local f = { scripts = {} }
    function f:RegisterEvent() end
    function f:UnregisterEvent() end
    function f:SetScript(script, fn) self.scripts[script] = fn end
    return f
end
function CreateFrame(...) return newFrame() end
UIParent = newFrame()
TradeFrame = nil -- no trade window up by default; Trade.lua's showBar no-ops without one

-- Trade: the gold on each side of an open trade, as Trade.lua would read it live.
local tradeMoney = { given = 0, received = 0 }
function GetPlayerTradeMoney() return tradeMoney.given end
function GetTargetTradeMoney() return tradeMoney.received end
function GetMoney() return 10000000 end
ERR_TRADE_COMPLETE = "Trade complete."
C_TradeInfo = { SetTradeMoney = function() end }
function InitiateTrade() end

-- A small world: uiMapID -> its continent, where its corner sits in world yards, and its size. HH.Here() reads
-- `playerAt` ({ map, x, y }, or nil for no position known).
local WORLD = {
    [1429] = { continent = 0, x = 0, y = 0, w = 3000, h = 2000, name = "Elwynn Forest" },
    [1453] = { continent = 0, x = -2000, y = 0, w = 1500, h = 1000, name = "Stormwind City" },
    [1411] = { continent = 1, x = 0, y = 0, w = 4000, h = 4000, name = "Durotar" },
}
local playerAt
function GetZoneText() return "" end
function GetSubZoneText() return "" end
function CreateVector2D(x, y) return { x = x, y = y } end
function GetTime() return clock end
C_Map = {
    GetBestMapForUnit = function() return playerAt and playerAt.map end,
    GetPlayerMapPosition = function() return playerAt and { x = playerAt.x, y = playerAt.y } end,
    GetMapInfo = function(map) return WORLD[map] and { name = WORLD[map].name } end,
    GetWorldPosFromMapPos = function(map, v)
        local m = WORLD[map]
        if not m then
            return nil
        end
        return m.continent, { x = m.x + v.x * m.w, y = m.y + v.y * m.h }
    end,
}

function InCombatLockdown() return false end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end

local ns = {}
assert(loadfile("Hitchhiker/Core.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Protocol.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Rides.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Location.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Travel.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Bans.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Network.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Ledger.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Sample.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Trade.lua"))("Hitchhiker", ns)
local HH, P, R = ns.HH, ns.Protocol, ns.Rides

---------------------------------------------------------------------------
-- Protocol
---------------------------------------------------------------------------

test("every message kind round-trips", function()
    local cases = {
        { kind = "R", id = "abc123", fare = 50000, faction = "H", level = 12,
            from = { map = 1, x = 0.123, y = 0.456, text = "Here" },
            to = { map = 2, x = 0.789, y = 0.012, text = "There" } },
        { kind = "G", id = "abc123", reason = "expired" },
        { kind = "O", id = "abc123", faction = "A", level = 5, eta = 95,
            at = { map = 1429, x = 0.25, y = 0.5, text = "Goldshire" } },
        { kind = "O", id = "abc123", faction = "H", level = 7 }, -- no time, no position
        { kind = "E", id = "abc123", eta = 40, at = { map = 1453, x = 0.6, y = 0.7, text = "Trade District" } },
        { kind = "A", id = "abc123", fare = 20000 },
        { kind = "D", id = "abc123" },
        { kind = "S", id = "abc123", state = "arrived" },
        { kind = "X", id = "abc123", reason = "rider" },
    }
    for _, m in ipairs(cases) do
        local text = P.Encode(m)
        assert(text, "encoded " .. m.kind)
        local back = P.Decode(text)
        assert(back, "decoded " .. m.kind)
        eq(back.kind, m.kind, m.kind .. " kind")
        eq(back.id, m.id, m.kind .. " id")
        if m.kind == "R" then
            eq(back.fare, m.fare, "fare")
            eq(back.faction, m.faction, "faction")
            eq(back.level, m.level, "level")
            eq(back.from.map, m.from.map, "from.map")
            eq(back.from.x, m.from.x, "from.x")
            eq(back.from.y, m.from.y, "from.y")
            eq(back.from.text, m.from.text, "from.text")
            eq(back.to.map, m.to.map, "to.map")
            eq(back.to.x, m.to.x, "to.x")
            eq(back.to.y, m.to.y, "to.y")
            eq(back.to.text, m.to.text, "to.text")
        elseif m.kind == "G" or m.kind == "X" then
            eq(back.reason, m.reason, "reason")
        elseif m.kind == "O" or m.kind == "E" then
            if m.kind == "O" then
                eq(back.faction, m.faction, "faction")
                eq(back.level, m.level, "level")
            end
            eq(back.eta, m.eta, m.kind .. " eta")
            eq(back.at and back.at.map, m.at and m.at.map, m.kind .. " at.map")
            eq(back.at and back.at.x, m.at and m.at.x, m.kind .. " at.x")
            eq(back.at and back.at.text, m.at and m.at.text, m.kind .. " at.text")
        elseif m.kind == "A" then
            eq(back.fare, m.fare, "fare")
        elseif m.kind == "S" then
            eq(back.state, m.state, "state")
        end
    end
end)

test("a field containing ~ or | cannot inject extra fields", function()
    local text = P.Encode({ kind = "R", id = "evil1", fare = 100, faction = "A", level = 1,
        from = { text = "a~2~G~taken~X" }, to = { text = "b|cff00ff00~R~x" } })
    local m = assert(P.Decode(text))
    eq(m.kind, "R", "stayed one R message")
    assert(not m.from.text:find("~", 1, true), "from.text still has a separator")
    assert(not m.from.text:find("|", 1, true), "from.text still has a colour escape")
    assert(not m.to.text:find("~", 1, true), "to.text still has a separator")
    assert(not m.to.text:find("|", 1, true), "to.text still has a colour escape")
    eq(m.to.text ~= "", true, "to.text wasn't wiped out")
end)

test("oversized, malformed and wrong-version text decodes to nil", function()
    eq(P.Decode(("1~R~id~"):rep(50)), nil, "over MAX_BYTES")
    eq(P.Decode("not a protocol message at all"), nil, "malformed: no version field matches")
    eq(P.Decode("1~R~abc~100~A~1~0~0~0~~0~0~0~To"), nil, "an older version's request")
    eq(P.Decode(nil), nil, "not a string")
    eq(P.Decode(42), nil, "not a string")
    eq(P.Decode(P.VERSION .. "~Z~abc"), nil, "unknown kind")
end)

test("coordinates round-trip to the thousandth", function()
    local m = { kind = "R", id = "xy1", fare = 1, faction = "A", level = 1,
        from = { map = 1, x = 0.1234, y = 0.1235, text = "" }, to = { map = 1, x = 0.9999, y = 0, text = "There" } }
    local back = P.Decode(P.Encode(m))
    eq(back.from.x, 0.123, "x truncates below half a thousandth")
    eq(back.from.y, 0.124, "y rounds up at half a thousandth")
    eq(back.to.x, 1, "x rounds up to 1")
    eq(back.to.y, 0, "y stays 0")
end)

---------------------------------------------------------------------------
-- Core
---------------------------------------------------------------------------

test("ParseMoney reads the typed shapes and rejects the rest", function()
    eq(HH.ParseMoney("25"), 250000, "plain gold")
    eq(HH.ParseMoney("25g"), 250000, "gold suffix")
    eq(HH.ParseMoney("2.5"), 25000, "decimal gold")
    eq(HH.ParseMoney("1g 20s"), 12000, "gold and silver")
    eq(HH.ParseMoney("75s"), 7500, "silver only")
    eq(HH.ParseMoney("0"), 0, "zero")
    eq(HH.ParseMoney("abc"), nil, "not a number")
    eq(HH.ParseMoney("1x"), nil, "unknown unit")
    eq(HH.ParseMoney(tostring(HH.MAX_FARE / 10000 + 1) .. "g"), nil, "over the max")
end)

test("Money formats copper without zero parts", function()
    eq(HH.Money(123456), "12g 34s 56c", "all three parts")
    eq(HH.Money(0), "0g", "nothing")
    eq(HH.Money(50), "50c", "copper only")
end)

test("Key folds every name shape into First-Surname", function()
    eq(HH.Key("First Surname"), "First-Surname", "space-separated")
    eq(HH.Key("First", "Surname"), "First-Surname", "name plus second return")
    eq(HH.Key("First-Surname"), "First-Surname", "already linked")
    eq(HH.Key(SECRET, "Surname"), nil, "a secret name")
end)

test("Clean strips | and ~ and cuts UTF-8 without splitting a character", function()
    eq(HH.Clean("a|b~c"), "a b c", "pipe and tilde become spaces, runs collapse")
    eq(HH.Clean("ab\228\184\150", 4), "ab", "a 3-byte UTF-8 character at the cut is dropped whole")
    eq(#HH.Clean("ab\228\184\150", 4), 2, "never splits the character's bytes")
end)

---------------------------------------------------------------------------
-- Rides: a tiny network of simulated players, through real Encode/Decode
---------------------------------------------------------------------------

local function mkClient(key)
    return { key = key, st = R.New(key), events = {}, blocked = {} }
end

-- Delivers `out` (what a Rides.lua call returned) from `fromKey`'s client across `net`, decoding every message
-- through the wire exactly as Comm.lua would, and recursively delivers whatever that provokes.
local net
local deliver
local function deliverOne(fromKey, toKey, dist, msg, now)
    local text = assert(P.Encode(msg), "message failed to encode")
    local decoded = P.Decode(text)
    if not decoded then
        return
    end
    local c = net[toKey]
    if not c then
        return
    end
    local out, events = R.Receive(c.st, fromKey, dist, decoded, now, c.blocked)
    for _, e in ipairs(events) do
        c.events[#c.events + 1] = e
    end
    deliver(toKey, out, now)
end
deliver = function(fromKey, out, now)
    for _, item in ipairs(out) do
        if item.to == "CHANNEL" then
            for key in pairs(net) do
                if key ~= fromKey then
                    deliverOne(fromKey, key, "CHANNEL", item.msg, now)
                end
            end
        else
            deliverOne(fromKey, item.to, "WHISPER", item.msg, now)
        end
    end
end

local function lastEvent(c, name)
    for i = #c.events, 1, -1 do
        if c.events[i][1] == name then
            return c.events[i][2]
        end
    end
end

test("happy path (rider+driver), first offer wins, cancel, trade, done", function()
    net = { ["Rider-A"] = mkClient("Rider-A"), ["Driver-B"] = mkClient("Driver-B"),
        ["Driver-C"] = mkClient("Driver-C") }
    local rider, driverB, driverC = net["Rider-A"], net["Driver-B"], net["Driver-C"]
    local now = 2000

    deliver("Rider-A", assert(R.Request(rider.st, { fare = 100000, from = { text = "A" }, to = { text = "B" },
        faction = "A", level = 10 }, now)), now)
    local id = next(driverB.st.open)
    assert(id, "driver heard the request")
    assert(next(driverC.st.open), "other driver heard it too")

    -- Both drivers offer before either one hears the other is taken (concurrent, as on a real channel).
    local outB = assert(R.Offer(driverB.st, id, { faction = "A", level = 12 }, now))
    local outC = assert(R.Offer(driverC.st, id, { faction = "A", level = 9 }, now))

    -- Driver B's offer is delivered first and wins; the rider assigns B and tells the channel it's taken.
    deliver("Driver-B", outB, now)
    eq(rider.st.ride.partner, "Driver-B", "rider assigned to the first offer")
    eq(rider.st.ride.state, "assigned", "rider ride now assigned")
    eq(driverC.st.open[id], nil, "driver C's open request was taken down by the channel G")

    -- Driver C's offer, already made and now delivered, arrives too late: the rider declines it.
    deliver("Driver-C", outC, now)
    -- the rider's D reply reaches driver C and ends its ride as lost
    eq(driverC.st.ride, nil, "driver C's ride was cleared by the rider's decline")
    eq(lastEvent(driverC, "lost") ~= nil, true, "driver C got a lost event")

    -- The ride runs to dropped off.
    now = now + 10
    deliver("Driver-B", assert(R.Advance(driverB.st, "arrived", now)), now)
    now = now + 10
    deliver("Driver-B", assert(R.Advance(driverB.st, "riding", now)), now)
    now = now + 10
    deliver("Driver-B", assert(R.Advance(driverB.st, "dropped", now)), now)
    eq(rider.st.ride.state, "dropped", "rider followed to dropped")

    -- Paid in full on both sides: the ride closes done for both.
    now = now + 5
    R.Paid(driverB.st, 100000, now)
    eq(driverB.st.ride, nil, "driver's ride closed once paid")
    R.Paid(rider.st, 100000, now)
    eq(rider.st.ride, nil, "rider's ride closed once paid too")
end)

test("unanswered offer is lost after OFFER_WAIT", function()
    net = { ["Rider-A"] = mkClient("Rider-A"), ["Driver-B"] = mkClient("Driver-B") }
    local rider, driver = net["Rider-A"], net["Driver-B"]
    local now = 3000
    deliver("Rider-A", assert(R.Request(rider.st, { fare = 100000, from = { text = "A" }, to = { text = "B" },
        faction = "A", level = 1 }, now)), now)
    local id = next(driver.st.open)
    -- the driver offers, but the offer is dropped in transit (simulating no reply ever arriving)
    assert(R.Offer(driver.st, id, { faction = "A", level = 1 }, now))
    eq(driver.st.ride.state, "offered", "driver waiting on an answer")

    R.Tick(driver.st, now + R.OFFER_WAIT - 1)
    eq(driver.st.ride ~= nil, true, "not yet given up")
    local out, events = R.Tick(driver.st, now + R.OFFER_WAIT)
    eq(driver.st.ride, nil, "gave up on the unanswered offer")
    eq(events[1][1], "lost", "lost event fired")
    eq(#out, 0, "nothing to send on giving up")
end)

test("a request rebroadcasts at REBROADCAST and expires at SEARCH_FOR with a channel G", function()
    net = { ["Rider-A"] = mkClient("Rider-A") }
    local rider = net["Rider-A"]
    local now = 4000
    deliver("Rider-A", assert(R.Request(rider.st, { fare = 1, from = { text = "A" }, to = { text = "B" },
        faction = "A", level = 1 }, now)), now)
    local id = rider.st.ride.id

    local out = select(1, R.Tick(rider.st, now + R.REBROADCAST))
    eq(#out, 1, "rebroadcast one message")
    eq(out[1].to, "CHANNEL", "rebroadcast on the channel")
    eq(out[1].msg.kind, "R", "rebroadcast is a request")
    eq(rider.st.ride.state, "searching", "still searching after a rebroadcast")

    out = select(1, R.Tick(rider.st, now + R.SEARCH_FOR))
    eq(#out, 1, "one message on expiry")
    eq(out[1].msg.kind, "G", "a gone message")
    eq(out[1].msg.id, id, "for the right ride")
    eq(out[1].msg.reason, "expired", "expired reason")
    eq(rider.st.ride, nil, "rider's ride ended")
end)

test("rider cancel while searching sends a channel G and drivers drop the open request", function()
    net = { ["Rider-A"] = mkClient("Rider-A"), ["Driver-B"] = mkClient("Driver-B") }
    local rider, driver = net["Rider-A"], net["Driver-B"]
    local now = 5000
    deliver("Rider-A", assert(R.Request(rider.st, { fare = 1, from = { text = "A" }, to = { text = "B" },
        faction = "A", level = 1 }, now)), now)
    local id = next(driver.st.open)
    assert(id, "driver saw the request")

    deliver("Rider-A", assert(R.Cancel(rider.st, now)), now)
    eq(driver.st.open[id], nil, "driver dropped the open request")
    eq(lastEvent(driver, "requestGone") ~= nil, true, "driver got a requestGone event")
    eq(rider.st.ride, nil, "rider's own ride ended")
end)

test("cancel mid-ride notifies the partner, whose ride ends cancelled", function()
    net = { ["Rider-A"] = mkClient("Rider-A"), ["Driver-B"] = mkClient("Driver-B") }
    local rider, driver = net["Rider-A"], net["Driver-B"]
    local now = 6000
    deliver("Rider-A", assert(R.Request(rider.st, { fare = 1, from = { text = "A" }, to = { text = "B" },
        faction = "A", level = 1 }, now)), now)
    local id = next(driver.st.open)
    deliver("Driver-B", assert(R.Offer(driver.st, id, { faction = "A", level = 1 }, now)), now)
    eq(driver.st.ride.state, "assigned", "driver assigned")

    deliver("Driver-B", assert(R.Cancel(driver.st, now)), now)
    eq(driver.st.ride, nil, "driver's own ride ended")
    local ended = lastEvent(rider, "cancelled")
    assert(ended, "rider got a cancelled event")
    eq(rider.st.ride, nil, "rider's ride ended too")
end)

test("a driver's busy X returns the rider to searching and rebroadcasts", function()
    net = { ["Rider-A"] = mkClient("Rider-A"), ["Driver-B"] = mkClient("Driver-B") }
    local rider, driver = net["Rider-A"], net["Driver-B"]
    local now = 7000
    deliver("Rider-A", assert(R.Request(rider.st, { fare = 1, from = { text = "A" }, to = { text = "B" },
        faction = "A", level = 1 }, now)), now)
    local id = next(driver.st.open)
    deliver("Driver-B", assert(R.Offer(driver.st, id, { faction = "A", level = 1 }, now)), now)
    eq(rider.st.ride.state, "assigned", "rider assigned to the driver")

    -- The driver's copy of that ride is gone (e.g. it cancelled first); the rider's A now lands on nothing,
    -- so the driver side answers "busy" automatically (handlers.A's fallback).
    driver.st.ride = nil
    local out, events = R.Receive(driver.st, "Rider-A", "WHISPER", { kind = "A", id = id, fare = 1 }, now, {})
    eq(#events, 0, "no event on the driver's side for an unmatched assign")
    deliver("Driver-B", out, now)

    eq(rider.st.ride.state, "searching", "rider back to searching")
    eq(rider.st.ride.partner, nil, "no partner any more")
end)

test("messages on the wrong dist are ignored", function()
    local st = R.New("Driver-B")
    -- an offer ("O") only ever travels by whisper; arriving on the channel is ignored
    local out, events = R.Receive(st, "Rider-A", "CHANNEL", { kind = "O", id = "x1", faction = "A", level = 1 },
        8000, {})
    eq(#out, 0, "nothing sent")
    eq(#events, 0, "nothing happened")
end)

test("S and X from someone other than your partner are ignored", function()
    local st = R.New("Rider-A")
    st.ride = { role = "rider", id = "ride1", partner = "Driver-B", state = "assigned", fare = 100, paid = 0 }
    local _, events = R.Receive(st, "Imposter-Z", "WHISPER", { kind = "S", id = "ride1", state = "arrived" },
        9000, {})
    eq(#events, 0, "state message from a non-partner ignored")
    eq(st.ride.state, "assigned", "ride state unchanged")

    _, events = R.Receive(st, "Imposter-Z", "WHISPER", { kind = "X", id = "ride1", reason = "driver" }, 9000, {})
    eq(#events, 0, "cancel from a non-partner ignored")
    eq(st.ride ~= nil, true, "ride survives")
end)

test("a backward state is ignored", function()
    local st = R.New("Rider-A")
    st.ride = { role = "rider", id = "ride1", partner = "Driver-B", state = "riding", fare = 100, paid = 0 }
    local _, events = R.Receive(st, "Driver-B", "WHISPER", { kind = "S", id = "ride1", state = "arrived" },
        9100, {})
    eq(#events, 0, "earlier state ignored")
    eq(st.ride.state, "riding", "ride stays at the further-along state")
end)

test("a gone message from someone other than the requester is ignored", function()
    local st = R.New("Driver-B")
    st.open.r1 = { id = "r1", sender = "Rider-A", fare = 1, faction = "A", level = 1, seen = 1, heard = 1 }
    local _, events = R.Receive(st, "Imposter-Z", "CHANNEL", { kind = "G", id = "r1", reason = "cancelled" },
        9200, {})
    eq(#events, 0, "ignored")
    eq(st.open.r1 ~= nil, true, "request still open")
end)

test("a request id reused by another sender is ignored", function()
    local st = R.New("Driver-B")
    R.Receive(st, "Rider-A", "CHANNEL",
        { kind = "R", id = "r1", fare = 100, faction = "A", level = 1, from = { text = "A" }, to = { text = "B" } },
        9300, {})
    eq(st.open.r1.sender, "Rider-A", "first request accepted")
    local _, events = R.Receive(st, "Imposter-Z", "CHANNEL",
        { kind = "R", id = "r1", fare = 999, faction = "A", level = 1, from = { text = "C" }, to = { text = "D" } },
        9300, {})
    eq(#events, 0, "the reuse produced no event")
    eq(st.open.r1.sender, "Rider-A", "original request untouched")
    eq(st.open.r1.fare, 100, "original fare untouched")
end)

test("a blocked sender's messages are ignored entirely", function()
    local st = R.New("Driver-B")
    local blocked = { ["Rider-A"] = true }
    local out, events = R.Receive(st, "Rider-A", "CHANNEL",
        { kind = "R", id = "r1", fare = 100, faction = "A", level = 1, from = { text = "A" }, to = { text = "B" } },
        9400, blocked)
    eq(#out, 0, "nothing sent")
    eq(#events, 0, "nothing happened")
    eq(st.open.r1, nil, "never recorded")
end)

test("a sender's messages beyond RATE_MAX in RATE_WINDOW are dropped", function()
    local st = R.New("Driver-B")
    local now = 9500
    local allowed = 0
    for i = 1, R.RATE_MAX + 3 do
        if R.Allow(st, "Spammer-X", now) then
            allowed = allowed + 1
        end
    end
    eq(allowed, R.RATE_MAX, "only RATE_MAX messages let through in the window")
    -- outside the window, the count resets
    eq(R.Allow(st, "Spammer-X", now + R.RATE_WINDOW), true, "a new window allows again")
end)

test("Visible filters by faction, minFare and the blocklist", function()
    local req = { sender = "Rider-A", faction = "A", fare = 50000 }
    eq(R.Visible(req, { otherFaction = false, minFare = 0 }, "A", nil), true, "same faction, no minimum")
    eq(R.Visible(req, { otherFaction = false, minFare = 0 }, "H", nil), false, "other faction, filtered out")
    eq(R.Visible(req, { otherFaction = true, minFare = 0 }, "H", nil), true, "other faction allowed when opted in")
    eq(R.Visible(req, { otherFaction = false, minFare = 60000 }, "A", nil), false, "below the minimum fare")
    eq(R.Visible(req, { otherFaction = false, minFare = 50000 }, "A", nil), true, "exactly the minimum fare")
    eq(R.Visible(req, { otherFaction = false, minFare = 0 }, "A", { ["Rider-A"] = true }), false, "blocked sender")
end)

test("the fare floor grows with the trip, rounds up to whole silver, and is flat across continents", function()
    eq(R.MinFare(0), 1000, "no distance: the 10s base")
    eq(R.MinFare(1870), 2000, "Stormwind to Sentinel Hill, 1,870 yd: 10s plus 1s a 200 yards, rounded up: 20s")
    eq(R.MinFare(4342), 3200, "Stormwind to Ironforge, 4,342 yd: 32s")
    eq(R.MinFare(201), 1200, "a part of a silver rounds up")
    eq(R.MinFare(nil, true), 6000, "another continent: the base plus 50s")
end)

test("a fare under the trip's floor can't be asked, and a driver's copy hides one that is", function()
    local st = R.New("Rider-A")
    local out, why = R.Request(st, { fare = 1900, min = 2000, from = { text = "A" }, to = { text = "B" } }, 100)
    eq(out, nil, "refused under the floor")
    assert(why:find(HH.Money(2000), 1, true), "the reason names the floor: " .. tostring(why))
    assert(R.Request(st, { fare = 2000, min = 2000, from = { text = "A" }, to = { text = "B" } }, 100),
        "exactly the floor is fine")

    local settings = { otherFaction = false, minFare = 0 }
    eq(R.Visible({ sender = "R", faction = "A", fare = 1900, min = 2000 }, settings, "A"), false, "under the floor")
    eq(R.Visible({ sender = "R", faction = "A", fare = 2000, min = 2000 }, settings, "A"), true, "at the floor")
end)

test("the driver's time to the pickup reaches the rider with the offer and each update, and resets per step",
    function()
        net = { ["Rider-A"] = mkClient("Rider-A"), ["Driver-B"] = mkClient("Driver-B") }
        local rider, driver = net["Rider-A"], net["Driver-B"]
        local now = 3000
        local pickup = { map = 1429, x = 0.5, y = 0.5, text = "Goldshire" }
        deliver("Rider-A", assert(R.Request(rider.st, { fare = 5000, from = pickup,
            to = { map = 1453, x = 0.5, y = 0.5, text = "Trade District" }, faction = "A", level = 10 }, now)), now)
        local id = next(driver.st.open)
        local at = { map = 1429, x = 0.1, y = 0.2, text = "Northshire" }
        deliver("Driver-B", assert(R.Offer(driver.st, id, { faction = "A", level = 20, eta = 95, at = at }, now)),
            now)
        local ride = rider.st.ride
        eq(ride.state, "assigned", "matched")
        eq(ride.eta, 95, "time to pickup from the offer")
        eq(ride.etaAt, now, "as of when it came")
        eq(ride.driverAt and ride.driverAt.text, "Northshire", "where the driver is")

        now = now + R.ETA_EVERY
        deliver("Driver-B", R.Eta(driver.st, 40, { map = 1429, x = 0.4, y = 0.4, text = "Closer" }, now), now)
        eq(ride.eta, 40, "updated")
        eq(ride.etaAt, now, "as of the update")
        eq(ride.driverAt.text, "Closer", "moved")
        assert(lastEvent(rider, "eta"), "the rider's window heard")

        -- Someone else claiming to be on the way changes nothing.
        deliverOne("Stranger-C", "Rider-A", "WHISPER", { kind = "E", id = id, eta = 1 }, now)
        eq(ride.eta, 40, "a stranger's update is ignored")

        deliver("Driver-B", assert(R.Advance(driver.st, "arrived", now)), now)
        eq(ride.eta, nil, "at the pickup: no time left to show")
        eq(#R.Eta(driver.st, 10, at, now), 0, "nothing to send while waiting at the pickup")

        deliver("Driver-B", assert(R.Advance(driver.st, "riding", now)), now)
        deliver("Driver-B", R.Eta(driver.st, 300, at, now), now)
        eq(ride.eta, 300, "now the time to the destination")
    end)

test("Finish is refused before riding", function()
    local st = R.New("Rider-A")
    st.ride = { role = "rider", id = "r1", partner = "Driver-B", state = "assigned", fare = 100, paid = 0 }
    local out, reason = R.Finish(st, 9600)
    eq(out, nil, "refused")
    assert(reason, "a reason was given")
    eq(st.ride ~= nil, true, "ride still open")

    st.ride.state = "arrived"
    out = select(1, R.Finish(st, 9600))
    eq(out, nil, "still refused before riding")

    st.ride.state = "riding"
    local events = select(2, R.Finish(st, 9600))
    eq(st.ride, nil, "finished once riding or past it")
    eq(events[1][1], "ended", "ended event fired")
end)

test("a tip over the fare counts and settles the ride once dropped", function()
    local st = R.New("Driver-B")
    st.ride = { role = "driver", id = "r1", partner = "Rider-A", state = "dropped", fare = 100000, paid = 0 }
    local _, events = R.Paid(st, 120000, 9700)
    eq(st.ride, nil, "a tip over the fare still settles the ride")
    eq(events[1][1], "paid", "paid event fired")
    eq(events[2][1], "ended", "and it closed right after")
end)

---------------------------------------------------------------------------
-- Ledger
---------------------------------------------------------------------------

local function freshDB()
    HitchhikerDB = nil
    HH.InitDB()
end

test("Record caps history at HH.HISTORY and counts rides only for done rides", function()
    freshDB()
    for i = 1, HH.HISTORY + 5 do
        HH.Record({ id = "r" .. i, partner = "Partner-" .. i, state = "done", ended = i })
    end
    eq(#HH.db.history, HH.HISTORY, "capped at HH.HISTORY")
    eq(HH.db.history[1].id, "r6", "the oldest 5 were dropped")
    eq(HH.db.people["Partner-6"].rides, 1, "a done ride counts")

    HH.Record({ id = "cancelled1", partner = "Partner-cancel", state = "cancelled", ended = 9999 })
    eq(HH.db.people["Partner-cancel"], nil, "a cancelled ride doesn't create a person record")
end)

test("Rate replaces earlier stars and keeps the average right", function()
    freshDB()
    local ride1 = { partner = "Partner-X", state = "done" }
    local ride2 = { partner = "Partner-X", state = "done" }
    HH.Rate(ride1, 5)
    HH.Rate(ride2, 3)
    local p = HH.db.people["Partner-X"]
    eq(p.stars / p.rated, 4, "average of 5 and 3")

    HH.Rate(ride1, 2) -- re-rating ride1 replaces its 5, not adds another rating
    eq(p.stars / p.rated, 2.5, "average of 2 and 3")
end)

test("Report blocks the partner", function()
    freshDB()
    local ride = { partner = "Partner-Bad", state = "cancelled" }
    eq(HH.IsBlocked("Partner-Bad"), false, "not blocked yet")
    HH.Report(ride, "rider", "did not show")
    eq(HH.IsBlocked("Partner-Bad"), true, "blocked after a report")
    eq(HH.db.people["Partner-Bad"].reports, 1, "report counted")
end)

test("Reputation is nil for a stranger", function()
    freshDB()
    eq(HH.Reputation("Never-Met"), nil, "no history at all")
end)

---------------------------------------------------------------------------
-- Location
---------------------------------------------------------------------------

test("the map pin reads both a plain { x, y } position (Forever) and a vector's GetXY", function()
    -- The pin under a fake C_Map; the real stub comes back even if reading the pin throws.
    local function pinAt(position)
        local saved = C_Map
        C_Map = {
            GetUserWaypoint = function() return { uiMapID = 85, position = position } end,
            GetMapInfo = function() return { name = "Orgrimmar" } end,
        }
        local ok, pin = pcall(HH.Pin)
        C_Map = saved
        assert(ok, pin)
        return pin
    end

    local pin = assert(pinAt({ x = 0.4406, y = 0.6608 }), "plain position gave no pin") -- Forever's shape
    eq(pin.map, 85, "map")
    eq(pin.x, 0.4406, "x")
    eq(pin.text, "Orgrimmar (44, 66)", "text")

    pin = pinAt({ GetXY = function() return 0.25, 0.5 end })
    eq(pin and pin.y, 0.5, "vector position")
end)

---------------------------------------------------------------------------
-- Comm
---------------------------------------------------------------------------

test("PLAYER_LOGIN then advancing past the join delay joins HitchhikerRides", function()
    freshDB()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns) -- fresh channel/queue state
    clock, timers, sentAddon = 20000, {}, {}
    channelIndexes, joinGives = {}, { HitchhikerRides = 7 }
    HH.CommHandlers.PLAYER_LOGIN()
    eq(HH.Connected(), false, "not yet connected right after login")
    advance(8) -- JOIN_DELAY
    eq(HH.ChannelName(), "HitchhikerRides", "started joining the first channel")
    advance(3) -- JOIN_CHECK
    eq(HH.Connected(), true, "connected once the join check succeeds")
    eq(HH.ChannelName(), "HitchhikerRides", "stayed on the first channel")
end)

test("a first channel name reporting 0 falls back to HitchhikerRides2", function()
    freshDB()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    clock, timers, sentAddon = 21000, {}, {}
    channelIndexes, joinGives = {}, { HitchhikerRides = 0, HitchhikerRides2 = 11 }
    HH.CommHandlers.PLAYER_LOGIN()
    advance(8)
    advance(3) -- first join check fails (index 0), retries with the next name
    eq(HH.ChannelName(), "HitchhikerRides2", "fell back to the second name")
    advance(3)
    eq(HH.Connected(), true, "connected on the fallback")
end)

test("the ride channel steps behind General and Trade, and leaves an old permanent join once", function()
    freshDB()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    clock, timers, sentAddon, joinedChannels, leftChannels = 25000, {}, {}, {}, {}
    -- An earlier version left you in the ride channel for good: the client rejoined it at login as /1, ahead of
    -- General (now /2) and Trade (/3).
    channelIndexes = { HitchhikerRides = 1, ["General - Elwynn Forest"] = 2, ["Trade - City"] = 3 }
    joinGives = { HitchhikerRides = 4 } -- left and joined again, it gets the next free number
    HH.CommHandlers.PLAYER_LOGIN()
    advance(8)
    eq(leftChannels[1], "HitchhikerRides", "left the old permanent join")
    advance(2 + 3)
    eq(joinedChannels[1], "HitchhikerRides", "joined again, as a temporary channel")
    eq(HH.Connected(), true, "connected")
    eq(channelIndexes["General - Elwynn Forest"], 2, "General untouched for now")

    -- The game joins a zone's General after us: it lands ahead, and ours steps behind it.
    channelIndexes = { HitchhikerRides = 1, ["General - Elwynn Forest"] = 2, ["Trade - City"] = 3 }
    for _ = 1, 3 do
        HH.CommHandlers.CHANNEL_UI_UPDATE() -- the game says so after each swap
    end
    eq(channelIndexes["General - Elwynn Forest"], 1, "General back to /1")
    eq(channelIndexes["Trade - City"], 2, "Trade /2")
    eq(channelIndexes.HitchhikerRides, 3, "the ride channel last")
    eq(select(2, HH.ChannelName()), 3, "and Hitchhiker sends on its new number")

    -- Next login, nothing to leave: it just joins.
    leftChannels, channelIndexes, joinGives = {}, { HitchhikerRides = 5 }, { HitchhikerRides = 5 }
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    HH.CommHandlers.PLAYER_LOGIN()
    advance(11)
    eq(#leftChannels, 0, "the old join is only left once")
end)

test("CHAT_MSG_ADDON with a request on CHANNEL lands in HH.OpenRequests()", function()
    freshDB()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    clock, timers, sentAddon = 22000, {}, {}
    channelIndexes, joinGives = {}, { HitchhikerRides = 3 }
    HH.CommHandlers.PLAYER_LOGIN()
    advance(11)
    assert(HH.Connected(), "connected for this test")

    local text = assert(P.Encode({ kind = "R", id = "wire1", fare = 50000, faction = "A", level = 20,
        from = { text = "Somewhere" }, to = { text = "Elsewhere" } }))
    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, text, "CHANNEL", "Other-Player")
    local open = HH.OpenRequests()
    eq(#open, 1, "one open request")
    eq(open[1].id, "wire1", "the request we sent in")
    eq(open[1].sender, "Other-Player", "keyed by the sender")
end)

-- Two places in Elwynn 1,200 yd apart: a 10s + 6s = 16s floor.
local GOLDSHIRE = { map = 1429, x = 0.1, y = 0.1, text = "Goldshire" }
local TOWER = { map = 1429, x = 0.5, y = 0.1, text = "Tower of Azora" }

test("a request on the channel gets this copy's fare floor, and one paying less stays hidden", function()
    freshDB()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    clock, timers, sentAddon = 22500, {}, {}
    channelIndexes, joinGives = {}, { HitchhikerRides = 3 }
    HH.CommHandlers.PLAYER_LOGIN()
    advance(11)
    for id, fare in pairs({ cheap1 = 1500, fair1 = 1600 }) do
        HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "R", id = id, fare = fare, faction = "A",
            level = 20, from = GOLDSHIRE, to = TOWER })), "CHANNEL", "Rider-" .. id)
    end
    eq(HH.state.open.cheap1.min, 1600, "the floor this copy worked out")
    local open = HH.OpenRequests()
    eq(#open, 1, "only the one paying the floor shows")
    eq(open[1].id, "fair1", "the fair one")
    assert(HH.WhyHidden(HH.state.open.cheap1):find("minimum", 1, true), "and the cheap one says why")
end)

test("as driver, your time to the pickup goes out with the offer and again every ETA_EVERY seconds", function()
    freshDB()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    clock, timers, sentAddon = 22700, {}, {}
    channelIndexes, joinGives = {}, { HitchhikerRides = 3 }
    playerAt = { map = 1429, x = 0.1, y = 0.1 }
    HH.CommHandlers.PLAYER_LOGIN()
    advance(11)
    local pickup = { map = 1429, x = 0.1, y = 0.45, text = "Pickup" } -- 700 yd south of you
    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "R", id = "ride1", fare = 9000,
        faction = "A", level = 20, from = pickup, to = TOWER })), "CHANNEL", "Rider-Z")

    local function lastWhisper(kind)
        for i = #sentAddon, 1, -1 do
            local m = sentAddon[i].dist == "WHISPER" and P.Decode(sentAddon[i].text)
            if m and m.kind == kind then
                return m
            end
        end
    end
    eq(HH.Offer("ride1"), true, "offered")
    advance(1)
    local offer = assert(lastWhisper("O"), "the offer went out")
    eq(offer.eta, 125, "700 yd running, roads bending: 700 * 1.25 / 7 s")
    eq(offer.at and offer.at.map, 1429, "with where you are")

    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "A", id = "ride1", fare = 9000 })),
        "WHISPER", "Rider-Z")
    eq(HH.Ride().state, "assigned", "the rider took you")
    playerAt = { map = 1429, x = 0.1, y = 0.3 } -- you've come 400 yd closer
    advance(R.ETA_EVERY + 5)
    local update = assert(lastWhisper("E"), "an update went out")
    eq(update.eta, 54, "300 yd left: 300 * 1.25 / 7 s")
    playerAt = nil
end)

test("HH.Request needs both places on the map and the trip's floor, then goes out on the channel", function()
    freshDB()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    clock, timers, sentAddon = 23000, {}, {}
    channelIndexes, joinGives = {}, { HitchhikerRides = 9 }
    HH.CommHandlers.PLAYER_LOGIN()
    advance(11)
    assert(HH.Connected(), "connected for this test")

    eq(HH.Request(50000, TOWER), false, "refused while the game won't say where you are")
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    eq(HH.Request(50000, { text = "Destination" }), false, "refused: a destination by name only")
    eq(HH.Request(1500, TOWER), false, "refused: under the 16s floor")
    eq(#sentAddon, 0, "nothing sent for any of those")
    eq(HH.Request(1600, TOWER), true, "the floor itself is accepted")
    eq(#sentAddon, 1, "one addon message sent")
    eq(sentAddon[1].dist, "CHANNEL", "sent on the channel")
    eq(sentAddon[1].target, "9", "target is the channel index, as a string")
    eq(sentAddon[1].prefix, P.PREFIX, "right prefix")
    playerAt = nil
end)

test("developer mode: you drive your own request as the test driver, and nothing of it leaves the client", function()
    freshDB()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    clock, timers, sentAddon = 24000, {}, {}
    channelIndexes, joinGives = {}, { HitchhikerRides = 4 }
    BNGetInfo = function() return 1, "BadMessages#1130" end -- a developer account (HH.DEVELOPERS)
    HH.CommHandlers.PLAYER_LOGIN()
    advance(11)
    assert(HH.Debug(), "developer mode on for a developer account")
    assert(HH.test, "the test driver seat exists")

    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    eq(HH.Request(HH.MinFare(HH.Here(), TOWER), TOWER), true, "asked")
    advance(1)
    local own
    for _, req in ipairs(HH.OpenRequests()) do
        if req.own then
            own = req
        end
    end
    assert(own, "your own request is listed for the test driver")
    eq(HH.Offer(own.id, HH.SeatFor(own)), true, "the test driver takes it")
    advance(1)
    eq(HH.Ride().partner, HH.TEST_KEY, "you're matched with the test driver")
    eq(HH.Ride(HH.test).state, "assigned", "the test driver is assigned")
    for _, step in ipairs({ "arrived", "riding", "dropped" }) do
        eq(HH.Advance(step, HH.test), true, step)
        advance(1)
        eq(HH.Ride().state, step, "your seat follows: " .. step)
    end
    eq(HH.Pay(), true, "a test ride pays without a trade")
    eq(HH.Ride(), nil, "your ride is done")
    eq(HH.Ride(HH.test), nil, "the test driver's ride is done")
    local rec = HH.db.history[#HH.db.history]
    eq(rec.test, true, "kept in the history as a test")
    eq(HH.db.people[HH.TEST_KEY] and HH.db.people[HH.TEST_KEY].rides or 0, 0, "not counted as a real ride")
    for _, m in ipairs(sentAddon) do
        eq(m.dist, "CHANNEL", "only the request itself went out; no whisper to the test driver")
    end
    BNGetInfo, playerAt = nil, nil
end)

test("developer mode: sample riders drive end to end on this client only, and Clear takes every trace away", function()
    freshDB()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    clock, timers, sentAddon = 24500, {}, {}
    channelIndexes, joinGives = {}, { HitchhikerRides = 4 }
    BNGetInfo = function() return 1, "BadMessages#1130" end
    HH.CommHandlers.PLAYER_LOGIN()
    advance(11)
    sentAddon = {}
    playerAt = { map = 1429, x = 0.5, y = 0.5 }
    local Sample, Net = ns.Sample, ns.Network
    eq(Sample.Load(), true, "loaded")
    advance(1)

    local mira
    for _, req in ipairs(HH.OpenRequests()) do
        if req.sender == "Mira-Thistlewood" then
            mira = req
        end
    end
    assert(mira, "a sample rider's request reaches your Drive list")
    eq(HH.SeatFor(mira), HH.state, "taken as yourself, like a real one")
    assert((HH.Reputation(mira.sender) or ""):find("stars from 9", 1, true), "the rider has a public rating")
    eq(HH.Offer(mira.id), true, "you take it")
    advance(1)
    eq(HH.Ride().partner, "Mira-Thistlewood", "matched with the sample rider")
    for _, step in ipairs({ "arrived", "riding", "dropped" }) do
        eq(HH.Advance(step), true, step)
        advance(1)
    end
    advance(4) -- the rider pays at drop-off
    eq(HH.Ride(), nil, "paid, so the ride is done")
    local rec = HH.db.history[#HH.db.history]
    eq(rec.partner, "Mira-Thistlewood", "in your history")
    eq(rec.paid, rec.fare + 500, "the fare and the rider's tip")
    eq(rec.sample, true, "marked as sample")

    local check
    for _, entry in ipairs(Net.Players()) do
        for _, v in ipairs(entry.who == "Doran-Ashvale" and entry.votes or {}) do
            if v.theirPaid then
                check = v
            end
        end
    end
    assert(check, "the Admin tab gets a payment seen from both sides")
    eq(check.paid .. "/" .. check.theirPaid, "1500/2500", "and they disagree")
    eq(Sample.Load(), true, "loading again replaces it")
    advance(1)

    local set = Sample.Keys()
    for _, m in ipairs(sentAddon) do
        for key in pairs(set) do
            assert(not m.text:find(key, 1, true), "a sample player went on the wire: " .. m.text)
        end
        assert(m.target == nil or not set[m.target], "a whisper to a sample player went out")
    end
    HH.ADMINS[HH.state.me] = true
    eq(HH.Ban("Doran-Ashvale", true), false, "not even an admin bans a made-up player")
    HH.ADMINS[HH.state.me] = nil

    eq(Sample.Clear(), true, "cleared")
    advance(1)
    for _, req in ipairs(HH.OpenRequests()) do
        assert(not set[req.sender], "a sample request is still listed: " .. req.sender)
    end
    for _, ride in ipairs(HH.db.history) do
        assert(not set[ride.partner or ""], "a sample ride is still in the history")
    end
    for who, voters in pairs(Net.DB().votes) do
        assert(not set[who], "votes about a sample player are left: " .. who)
        for voter in pairs(voters) do
            assert(not set[voter], "a sample player's vote is left: " .. voter)
        end
    end
    eq(next(HH.db.people), nil, "no sample people")
    eq(next(HH.db.blocked), nil, "no sample blocks")
    eq(Sample.Loaded(), false, "nothing loaded")
    BNGetInfo, playerAt = nil, nil
end)

---------------------------------------------------------------------------
-- Network: shared ratings, ride receipts, bans
---------------------------------------------------------------------------

local Net = ns.Network

-- A fresh login on the ride channel; returns a function that plays a channel message from `sender`.
local function netLogin(at)
    freshDB()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    clock, timers, sentAddon = at, {}, {}
    channelIndexes, joinGives = {}, { HitchhikerRides = 6 }
    HH.CommHandlers.PLAYER_LOGIN()
    advance(11)
    sentAddon = {}
    return function(sender, m)
        HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode(m)), "CHANNEL", sender)
    end
end

local function vote(ride, who, role, stars, report, paid)
    return { kind = "V", id = ride, who = who, role = role, stars = stars, report = report or 0, paid = paid or 0 }
end

local function sentKinds(kind)
    local list = {}
    for _, s in ipairs(sentAddon) do
        local m = P.Decode(s.text)
        if m and m.kind == kind then
            list[#list + 1] = m
        end
    end
    return list
end

test("votes heard on the channel make a public rating: one per voter, newest wins, none for yourself", function()
    local hear = netLogin(30000)
    hear("Ann-A", vote("r1", "Dee-D", "D", 5))
    hear("Bob-B", vote("r2", "Dee-D", "D", 3, 2))
    hear("Ann-A", vote("r3", "Dee-D", "D", 4)) -- Ann's newer ride with Dee replaces her first say
    hear("Dee-D", vote("r4", "Dee-D", "D", 5)) -- Dee voting for herself counts for nothing
    local s = HH.PublicRating("Dee-D")
    eq(s.voters, 2, "two people")
    eq(s.stars, 3.5, "Ann's 4 and Bob's 3")
    eq(s.reports, 1, "Bob reported")
    assert(HH.Reputation("Dee-D"):find("3.5 stars from 2, 1 report", 1, true), HH.Reputation("Dee-D"))
end)

test("a vote about you naming a ride you never had gets denied, and every copy drops it", function()
    local hear = netLogin(31000)
    local me = HH.state.me
    HH.Record({ id = "real1", partner = "Ann-A", role = "rider", state = "done", matched = 1, ended = 1, paid = 900 })
    hear("Ann-A", vote("real1", me, "R", 5)) -- a real ride: stands
    hear("Troll-T", vote("fake1", me, "R", 1, 4)) -- never rode with Troll
    local denials = sentKinds("Y")
    eq(#denials, 1, "one denial went out")
    eq(denials[1].id, "fake1", "naming the made-up ride")
    eq(denials[1].who, "Troll-T", "and the voter")
    local s = HH.PublicRating(me)
    eq(s.voters, 1, "only Ann's vote counts")
    eq(s.reports, 0, "Troll's report doesn't")
    hear("Troll-T", vote("fake1", me, "R", 1, 4))
    eq(#sentKinds("Y"), 1, "the same made-up vote is only denied once")

    -- A third party's view: Dee denies Troll's vote about her, so it stops counting.
    hear("Troll-T", vote("fake2", "Dee-D", "D", 1, 1))
    eq(HH.PublicRating("Dee-D").reports, 1, "counted until denied")
    hear("Dee-D", { kind = "Y", id = "fake2", who = "Troll-T" })
    eq(HH.PublicRating("Dee-D").reports, 0, "dropped once Dee says the ride never happened")
    hear("Mallory-M", { kind = "Y", id = "real1", who = "Ann-A" }) -- Mallory "denies" Ann's real vote about you
    eq(HH.PublicRating(me).voters, 1, "only the player voted on can deny")
end)

test("rating a ride shares your vote with the gold you saw, and repeats it when they ask for a ride", function()
    local hear = netLogin(32000)
    local ride = { id = "ride7", partner = "Dee-D", role = "rider", state = "done", matched = 1, paid = 2400 }
    HH.Record(ride)
    HH.Rate(ride, 4)
    local votes = sentKinds("V")
    eq(#votes, 1, "your vote went out")
    eq(votes[1].who, "Dee-D", "about your driver")
    eq(votes[1].role, "D", "as a driver")
    eq(votes[1].paid, 2400, "with the gold your copy saw change hands")

    sentAddon = {}
    hear("Dee-D", { kind = "R", id = "req1", fare = 2000, faction = "A", level = 20, from = GOLDSHIRE, to = TOWER })
    advance(Net.ANSWER_DELAY + 1)
    eq(#sentKinds("V"), 0, "not again so soon")
    advance(Net.ANSWER_EVERY)
    hear("Cat-C", { kind = "K", id = "0", who = "Dee-D" })
    advance(Net.ANSWER_DELAY + 1)
    eq(#sentKinds("V"), 1, "asked about later, your vote goes out again")
    eq(HH.Rate({ id = "t1", partner = HH.TEST_KEY, role = "rider", matched = 1, test = true }, 5), nil)
    eq(#sentKinds("V"), 1, "a test ride's rating stays home")
end)

test("both sides' copies of the gold for one ride can be compared", function()
    local hear = netLogin(33000)
    hear("Ann-A", vote("pay1", "Dee-D", "D", 5, 0, 2000)) -- Ann, the rider: paid 20s
    hear("Dee-D", vote("pay1", "Ann-A", "R", 0, 2, 0)) -- Dee, the driver: "Rider didn't pay", saw nothing
    local ann
    for _, entry in ipairs(Net.Players()) do
        if entry.who == "Ann-A" then
            ann = entry
        end
    end
    local v = assert(ann and ann.votes[1], "Dee's say on Ann is listed")
    eq(v.reason, "Rider didn't pay", "the report's reason")
    eq(v.paid, 0, "Dee's copy saw no gold")
    eq(v.theirPaid, 2000, "Ann's copy says 20s: the two disagree")
end)

test("bans count only from admin characters, hide the player everywhere, and a newer unban lifts them", function()
    local hear = netLogin(34000)
    hear("Bad-B", vote("x0", "Cat-C", "D", 1, 4)) -- said before the ban
    hear("Ann-A", { kind = "B", id = "0", who = "Bad-B", on = true, at = 100 })
    eq(HH.IsBanned("Bad-B"), false, "a player who isn't an admin can't ban")
    hear("Sir-Escrow", { kind = "B", id = "0", who = "Bad-B", on = true, at = 100 })
    eq(HH.IsBanned("Bad-B"), true, "an admin can")
    eq(HH.PublicRating("Cat-C").voters, 0, "what they said before the ban stops counting")

    hear("Bad-B", { kind = "R", id = "badreq", fare = 9000, faction = "A", level = 9, from = GOLDSHIRE, to = TOWER })
    eq(#HH.OpenRequests(), 0, "a banned player's request never shows")
    hear("Bad-B", vote("x1", "Ann-A", "D", 1, 4))
    eq(HH.PublicRating("Ann-A").voters, 0, "nor do their votes")
    eq(HH.Reputation("Bad-B"):sub(1, 6), "BANNED", "and everyone sees why")

    hear("Sir-Escrow", { kind = "B", id = "0", who = "Bad-B", on = false, at = 50 })
    eq(HH.IsBanned("Bad-B"), true, "an older unban arriving late changes nothing")
    hear("Overlord-Escrow", { kind = "B", id = "0", who = "Bad-B", on = false, at = 200 })
    eq(HH.IsBanned("Bad-B"), false, "a newer unban lifts it")

    HH.SHIPPED_BANS["Old-Scammer"] = 10
    eq(HH.IsBanned("Old-Scammer"), true, "the list shipped with the addon counts without an admin online")
    hear("Sir-Escrow", { kind = "B", id = "0", who = "Old-Scammer", on = false, at = 20 })
    eq(HH.IsBanned("Old-Scammer"), false, "until an admin lifts it")
    assert(not Net.BanListText():find("Old-Scammer", 1, true), "and the next list leaves them out")
    HH.SHIPPED_BANS["Old-Scammer"] = nil
end)

test("a banned character can't ask for a ride, and an admin's ban goes out on the channel", function()
    local hear = netLogin(35000)
    local me = HH.state.me
    hear("Sir-Escrow", { kind = "B", id = "0", who = me, on = true, at = 1 })
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    local ok, why = HH.Request(5000, TOWER)
    eq(ok, false, "refused")
    assert(why:find("banned", 1, true), why)
    playerAt = nil

    eq(HH.Ban("Bad-B", true), false, "you aren't on an admin character")
    HH.ADMINS[me] = true
    eq(HH.Ban("Bad-B", true), true, "now you are")
    local bans = sentKinds("B")
    eq(#bans, 1, "the ban went out")
    eq(bans[1].who, "Bad-B", "for that player")
    HH.ADMINS[me] = nil
end)

---------------------------------------------------------------------------
-- Travel
---------------------------------------------------------------------------

test("an estimate takes Polestar's route when it's quicker and the straight run when that is", function()
    clock = clock + 10 -- past any estimate an earlier test left in the cache
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    local answer, why
    Polestar = { Nav = { API = { version = 1, Estimate = function() return answer, why end } } }
    local run = math.floor(1200 * 1.25 / 7 + 0.5) -- 214 s: running to the tower, 1,200 yd away

    answer = 100 -- say, a flight path you have
    eq(HH.Estimate(nil, TOWER), 100, "Polestar's quicker route")
    eq(select(2, HH.Estimate(nil, TOWER)), "polestar", "and says so")

    clock = clock + 10 -- past the cache
    answer = 900
    eq(HH.Estimate(nil, TOWER), run, "the straight run beats a slow route")

    clock = clock + 10
    answer, why = nil, "busy" -- Polestar's planner has spent this frame
    eq(HH.Estimate(nil, TOWER), run, "busy: still an answer")

    local durotar = { map = 1411, x = 0.5, y = 0.5, text = "Razor Hill" }
    eq(HH.Yards(nil, durotar), nil, "no straight line to another continent")
    answer, why = 1500, nil
    eq(HH.Estimate(nil, durotar), 1500, "only Polestar knows the boat")
    Polestar = nil
    clock = clock + 10
    eq(HH.Estimate(nil, durotar), nil, "without Polestar, nobody knows")
    playerAt = nil
end)

---------------------------------------------------------------------------
-- Trade
---------------------------------------------------------------------------

test("a completed trade with the ride partner calls Paid with the gold that changed hands", function()
    freshDB()
    HH.state = R.New("Rider-A")
    HH.state.ride = { role = "rider", id = "t1", partner = "Driver-B", state = "dropped", fare = 100000, paid = 0 }
    units.NPC = { name = "Driver", second = "B" } -- HH.Key("Driver", "B") == "Driver-B", matching the partner

    local paidCalls = {}
    local realPaid = HH.Paid
    HH.Paid = function(copper) paidCalls[#paidCalls + 1] = copper; return realPaid(copper) end

    HH.TradeHandlers.TRADE_SHOW()
    tradeMoney.given, tradeMoney.received = 100000, 0
    HH.TradeHandlers.TRADE_MONEY_CHANGED()
    HH.TradeHandlers.UI_INFO_MESSAGE(nil, ERR_TRADE_COMPLETE)

    eq(#paidCalls, 1, "Paid was called once")
    eq(paidCalls[1], 100000, "with what the rider gave (read while the trade window was open)")
    eq(HH.state.ride, nil, "the ride settled once paid in full")

    HH.Paid = realPaid
    units.NPC = nil
end)

test("a trade with someone else never calls Paid", function()
    freshDB()
    HH.state = R.New("Rider-A")
    HH.state.ride = { role = "rider", id = "t2", partner = "Driver-B", state = "dropped", fare = 100000, paid = 0 }
    units.NPC = { name = "Stranger", second = "Z" }

    local paidCalls = {}
    local realPaid = HH.Paid
    HH.Paid = function(copper) paidCalls[#paidCalls + 1] = copper; return realPaid(copper) end

    HH.TradeHandlers.TRADE_SHOW()
    tradeMoney.given, tradeMoney.received = 100000, 0
    HH.TradeHandlers.TRADE_MONEY_CHANGED()
    HH.TradeHandlers.UI_INFO_MESSAGE(nil, ERR_TRADE_COMPLETE)

    eq(#paidCalls, 0, "Paid was never called")
    eq(HH.state.ride ~= nil, true, "the ride is untouched")

    HH.Paid = realPaid
    units.NPC = nil
end)

print(("%d tests, %d failed"):format(count, failures))
os.exit(failures == 0 and 0 or 1)
