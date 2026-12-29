-- luajit tests/run_tests.lua (from the hitchhiker/ directory)
-- Runs Hitchhiker outside the game against a small fake of the WoW API. UI/*.lua is not loaded: it's owned by
-- someone else and not under test here.

local ns = {} -- the addon's own table, filled as its files load; the fakes answer through it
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
-- Addon restrictions (build 71309): while one is on, the game blocks an addon's channel joins and leaves
-- (ADDON_ACTION_BLOCKED "UNKNOWN()"); `blockedCalls` counts them.
local restricted, blockedCalls = {}, 0
Enum = { AddOnRestrictionType = { Combat = 0, Encounter = 1, ChallengeMode = 2, PvPMatch = 3, Map = 4, Chat = 5 } }
C_RestrictedActions = { IsAddOnRestrictionActive = function(t) return restricted[t] == true end }
function JoinTemporaryChannel(name)
    if next(restricted) then
        blockedCalls = blockedCalls + 1
        return
    end
    joinedChannels[#joinedChannels + 1] = name
    channelIndexes[name] = joinGives[name]
end
function LeaveChannelByName(name)
    if next(restricted) then
        blockedCalls = blockedCalls + 1
        return
    end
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

-- The client's channel list and a channel's members: channelMembers is what the game would list for the ride channel.
local channelMembers = {}
function GetNumDisplayChannels() return 1 end
function GetChannelDisplayInfo() return "HitchhikerRides", false, false, 3, #channelMembers end
function GetSelectedDisplayChannel() return 0 end
local rosterAsked = 0
function SetSelectedDisplayChannel(index)
    rosterAsked = rosterAsked + 1
    ns.HH.CommHandlers.CHANNEL_ROSTER_UPDATE(index)
end
local inGuild = false
function IsInGuild() return inGuild end
local guildName, playerGUID
function GetGuildInfo() return guildName end
function UnitGUID() return playerGUID end
local isResting = false
function IsResting() return isResting end
ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."

-- Outgoing addon messages, captured instead of sent. A delivered channel message comes back to its sender; with
-- `channelMute` the channel says it took it and delivers nothing, as live Forever realms do.
local sentAddon, channelMute = {}, false
C_ChatInfo = {
    RegisterAddonMessagePrefix = function() end,
    GetChannelRosterInfo = function(_, i) return channelMembers[i], false, false, "" end,
    SendAddonMessage = function(prefix, text, dist, target)
        sentAddon[#sentAddon + 1] = { prefix = prefix, text = text, dist = dist, target = target }
        if dist == "CHANNEL" and not channelMute then
            ns.HH.CommHandlers.CHAT_MSG_ADDON(prefix, text, "CHANNEL", "Me")
        end
        return 0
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
    function f:RegisterUnitEvent() end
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
-- `playerAt` ({ map, x, y }, or nil for no position known); `unitAt` is the same for group members.
local WORLD = {
    [947] = { name = "Azeroth", type = 1, parent = 0 },
    [1414] = { continent = 1, x = -20000, y = -20000, w = 40000, h = 40000, name = "Kalimdor", type = 2, parent = 947 },
    [1415] = { continent = 0, x = -20000, y = -20000, w = 40000, h = 40000, name = "Eastern Kingdoms", type = 2,
        parent = 947 },
    [1429] = { continent = 0, x = 0, y = 0, w = 3000, h = 2000, name = "Elwynn Forest", type = 3, parent = 1415 },
    [1453] = { continent = 0, x = -2000, y = 0, w = 1500, h = 1000, name = "Stormwind City", type = 3, parent = 1415 },
    [1455] = { continent = 0, x = 9000, y = 9000, w = 800, h = 600, name = "Ironforge", type = 3, parent = 1415 },
    [1434] = { continent = 0, x = -9000, y = 0, w = 6000, h = 4000, name = "Stranglethorn Vale", type = 3,
        parent = 1415 },
    [1411] = { continent = 1, x = 0, y = 0, w = 4000, h = 4000, name = "Durotar", type = 3, parent = 1414 },
    [1454] = { continent = 1, x = 0, y = -2000, w = 1500, h = 1000, name = "Orgrimmar", type = 3, parent = 1414 },
    [1457] = { continent = 1, x = -9000, y = 9000, w = 1000, h = 700, name = "Darnassus", type = 3, parent = 1414 },
}
local playerAt
local unitAt = {}

-- Spells and items: what the player knows and carries. Group units answer as connected and in sight.
local knownSpells, items = {}, {}
C_SpellBook = { IsSpellKnown = function(id) return knownSpells[id] == true end }
C_Item = { GetItemCount = function(id) return items[id] or 0 end }
C_Spell = {
    GetSpellName = function(id)
        return ({ [698] = "Ritual of Summoning", [10059] = "Portal: Stormwind" })[id] or "?"
    end,
    GetSpellCooldown = function() return { startTime = 0, duration = 0 } end,
    GetSpellSubtext = function(id) return id == 6127 and "Rank 4" or "" end,
}
function UnitIsConnected(u) return units[u] ~= nil end
function UnitIsVisible(u) return units[u] ~= nil and unitAt[u] ~= nil end
function UnitAffectingCombat() return false end
function PlayerCanTeleport() return true end
function StaticPopup_Hide() end
local summonedBy, summonAccepted = nil, 0
C_SummonInfo = {
    GetSummonConfirmSummoner = function() return summonedBy end,
    GetSummonConfirmTimeLeft = function() return 120 end,
    ConfirmSummon = function() summonAccepted = summonAccepted + 1 end,
}
function GetZoneText() return "" end
function GetSubZoneText() return "" end
function CreateVector2D(x, y) return { x = x, y = y } end
function GetTime() return clock end
C_Map = {
    GetBestMapForUnit = function(unit)
        local at = unit == "player" and playerAt or unitAt[unit]
        return at and at.map
    end,
    GetPlayerMapPosition = function(_, unit)
        local at = unit == "player" and playerAt or unitAt[unit]
        return at and { x = at.x, y = at.y }
    end,
    GetMapInfo = function(map)
        local m = WORLD[map]
        return m and { mapID = map, name = m.name, mapType = m.type, parentMapID = m.parent }
    end,
    GetMapChildrenInfo = function(map)
        local list = {}
        for id, m in pairs(WORLD) do
            if id ~= map then
                list[#list + 1] = { mapID = id, name = m.name, mapType = m.type, parentMapID = m.parent }
            end
        end
        return list
    end,
    -- The zone under a spot on a continent's map.
    GetMapInfoAtPosition = function(map, x, y)
        local c = WORLD[map]
        local wx, wy = c.x + x * c.w, c.y + y * c.h
        for id, m in pairs(WORLD) do
            if m.type == 3 and m.continent == c.continent and wx >= m.x and wx <= m.x + m.w and wy >= m.y
                and wy <= m.y + m.h then
                return { mapID = id, name = m.name, mapType = 3, parentMapID = map }
            end
        end
        return { mapID = map, name = c.name, mapType = c.type, parentMapID = c.parent }
    end,
    GetMapPosFromWorldPos = function(continent, v, map)
        map = map or continent == 0 and 1415 or 1414
        local m = WORLD[map]
        return map, { x = (v.x - m.x) / m.w, y = (v.y - m.y) / m.h }
    end,
    GetWorldPosFromMapPos = function(map, v)
        local m = WORLD[map]
        if not m then
            return nil
        end
        return m.continent, { x = m.x + v.x * m.w, y = m.y + v.y * m.h }
    end,
}

C_TaxiMap = {
    GetTaxiNodesForMap = function(map)
        return map == 1415 and {
            { name = "Goldshire, Elwynn Forest", position = { x = 0.5375, y = 0.525 }, faction = 2 },
            { name = "Grom'gol, Stranglethorn", position = { x = 0.35, y = 0.55 }, faction = 1 },
            { name = "Booty Bay, Stranglethorn", position = { x = 0.32, y = 0.58 }, faction = 0 },
        } or {}
    end,
}

function InCombatLockdown() return false end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end

assert(loadfile("Hitchhiker/Core.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Protocol.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Rides.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Location.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Travel.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Services.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/RouteData.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Routes.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Places.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Bans.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Network.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Directory.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Ledger.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Elsewhere.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Earners.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Booking.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
assert(loadfile("Hitchhiker/Cast.lua"))("Hitchhiker", ns)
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
        { kind = "L", id = "abc123" },
        { kind = "Q", id = "0" },
        { kind = "R", id = "abc123", service = "portal", fare = 5000, faction = "A", level = 12,
            from = { map = 1429, x = 0.5, y = 0.5, text = "Goldshire" },
            to = { map = 1453, x = 0.5, y = 0.5, text = "Stormwind City" } },
    }
    for _, m in ipairs(cases) do
        local text = P.Encode(m)
        assert(text, "encoded " .. m.kind)
        local back = P.Decode(text)
        assert(back, "decoded " .. m.kind)
        eq(back.kind, m.kind, m.kind .. " kind")
        eq(back.id, m.id, m.kind .. " id")
        if m.kind == "R" then
            eq(back.service, m.service or "ride", "service")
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

test("a duty message and a cast message round-trip, and junk in them is refused", function()
    local duty = assert(P.Decode(P.Encode({ kind = "H", id = "0", services = { ride = true, summon = true },
        faction = "A", level = 60, ahead = 1, helpers = 2, portalPrice = 5000, summonPrice = 10000, cities = "ab",
        at = { map = 1428, x = 0.29, y = 0.38, text = "Blackrock Mountain" } })))
    eq(duty.services.ride and duty.services.summon and not duty.services.portal, true, "the two services")
    eq(duty.ahead, 1, "a rider already")
    eq(duty.helpers, 2, "helpers")
    eq(duty.summonPrice, 10000, "price")
    eq(duty.cities, "ab", "cities")
    eq(duty.at.text, "Blackrock Mountain", "where")
    local cast = assert(P.Decode(P.Encode({ kind = "C", id = "r1", seconds = 10, helpers = 1 })))
    eq(cast.seconds .. "/" .. cast.helpers, "10/1", "cast")
    eq(P.Decode(P.VERSION .. "~C~r1~9999~1"), nil, "an endless cast")
    eq(P.Decode(P.VERSION .. "~R~r1~Z~100~A~1~0~0~0~~0~0~0~To"), nil, "a service nobody has")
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
    eq(R.Floor("portal", 9000), R.CAST_FARE, "a portal costs the same wherever it goes")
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

test("a portal: paid before the cast, shown while it's cast, and done when the rider lands", function()
    net = { ["Rider-A"] = mkClient("Rider-A"), ["Mage-B"] = mkClient("Mage-B") }
    local rider, mage = net["Rider-A"], net["Mage-B"]
    local now = 3100
    deliver("Rider-A", assert(R.Request(rider.st, { service = "portal", fare = 5000, from = { text = "Goldshire" },
        to = { text = "Stormwind City" }, faction = "A", level = 10 }, now)), now)
    local id = next(mage.st.open)
    eq(mage.st.open[id].service, "portal", "the Mage sees it's a portal")
    deliver("Mage-B", assert(R.Offer(mage.st, id, { faction = "A", level = 60 }, now)), now)
    deliver("Mage-B", assert(R.Advance(mage.st, "arrived", now)), now)
    R.Paid(rider.st, 5000, now)
    R.Paid(mage.st, 5000, now)
    eq(rider.st.ride.state, "arrived", "paying up front doesn't end it")

    deliver("Mage-B", assert(R.Casting(mage.st, 10, 0, now)), now)
    eq(rider.st.ride.castFor, 10, "the rider sees the cast")
    deliver("Mage-B", assert(R.Casting(mage.st, 0, 0, now + 3)), now + 3)
    eq(rider.st.ride.castFor, nil, "and that it was interrupted")
    deliver("Mage-B", assert(R.Casting(mage.st, 10, 0, now + 4)), now + 4)
    R.Tick(rider.st, now + 14)
    eq(rider.st.ride.castFor, 10, "still time for it to land")
    R.Tick(rider.st, now + 20)
    eq(rider.st.ride.castFor, nil, "no word came: it isn't being cast any more")

    deliver("Mage-B", assert(R.Advance(mage.st, "riding", now + 20)), now + 20)
    eq(rider.st.ride.stateAt, now + 20, "open from then")
    deliver("Mage-B", assert(R.Reopen(mage.st, now + 90)), now + 90)
    eq(rider.st.ride.stateAt, now + 90, "a second portal starts the minute again")

    deliverOne("Stranger-C", "Mage-B", "WHISPER", { kind = "L", id = id }, now + 95)
    eq(mage.st.ride.state, "riding", "a stranger can't land for the rider")
    deliver("Rider-A", assert(R.Landed(rider.st, now + 100)), now + 100)
    eq(rider.st.ride, nil, "landed and paid: done for the rider")
    eq(mage.st.ride, nil, "and for the Mage")
end)

test("a carried ride has nothing to land from or to cast", function()
    local st = R.New("Rider-A")
    st.ride = { role = "rider", service = "ride", id = "r1", partner = "Driver-B", state = "riding", fare = 1 }
    eq(R.Landed(st, 1), nil, "the driver drops you off")
    st.ride.role = "driver"
    eq(R.Casting(st, 5, 0, 1), nil, "nothing to cast")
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
    channelMute, channelMembers, inGuild = false, {}, false
    knownSpells, items, unitAt = {}, {}, {}
    resetUnits()
    restricted = {} -- a test that failed mid-restriction doesn't block the next one's joins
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

test("in combat or an instance the ride channel join waits, and goes through once the game allows it", function()
    freshDB()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    clock, timers, sentAddon, joinedChannels, blockedCalls = 22000, {}, {}, {}, 0
    channelIndexes, joinGives = {}, { HitchhikerRides = 7 }
    restricted = { [Enum.AddOnRestrictionType.Map] = true } -- /reload inside a dungeon
    HH.CommHandlers.PLAYER_LOGIN()
    advance(20)
    eq(blockedCalls, 0, "no join the game would block")
    eq(#joinedChannels, 0, "nothing joined yet")
    eq(HH.JoinHeld(), true, "the join waits")

    restricted = {}
    HH.CommHandlers.ADDON_RESTRICTION_STATE_CHANGED(Enum.AddOnRestrictionType.Map, 0)
    advance(3) -- JOIN_CHECK
    eq(HH.Connected(), true, "joined once the game allowed it")
    eq(HH.JoinHeld(), false)
    eq(blockedCalls, 0)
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

    -- Two of them waiting in your line when everything's cleared away.
    local taken = 0
    for _, req in ipairs(HH.OpenRequests()) do
        if req.sender and set[req.sender] and req.service == "ride" and taken < 3 then
            assert(HH.Offer(req.id))
            taken = taken + 1
            advance(1)
        end
    end
    eq(#HH.state.line, 2, "two in line")
    sentAddon = {}
    eq(Sample.Clear(), true, "cleared")
    advance(2)
    eq(HH.Ride() == nil and #HH.state.line, 0, "your seat is free")
    for _, m in ipairs(sentAddon) do
        assert(not set[m.target or ""], "a whisper to a sample player went out while clearing")
    end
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
-- A mute channel: everyone by whisper
---------------------------------------------------------------------------

test("a channel that delivers nothing is noticed, and the request is whispered, those on duty for it first", function()
    local hear = netLogin(40000)
    channelMute, inGuild = true, true
    channelMembers = { "Zed Rider", "Me", "Far Driver", "Mia Mage" }
    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "H", id = "0", services = { portal = true },
        faction = "A", level = 60, portalPrice = 5000, cities = "a", at = GOLDSHIRE })), "WHISPER", "Mia-Mage")
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    eq(HH.Request(5000, { map = 1453, x = 0.5, y = 0.5, text = "Stormwind City" }, "portal"), true, "asked")
    eq(#sentAddon, 1, "on the channel, as always")
    advance(5)
    eq(HH.Mute(), false, "still listening for it to come back")
    advance(4)
    eq(HH.Mute(), true, "it never did")
    local targets = {}
    for i = 2, #sentAddon do
        eq(P.Decode(sentAddon[i].text).kind, "R", "the same request")
        targets[#targets + 1] = sentAddon[i].dist == "GUILD" and "guild" or sentAddon[i].target
    end
    eq(table.concat(targets, " "), "Mia-Mage guild Zed-Rider Far-Driver",
        "the Mage on duty at once, since the channel never brought us to her, then guild and the rest, once each")

    -- What comes back by whisper counts like it came on the channel.
    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "R", id = "wh1", fare = 9000, faction = "A",
        level = 9, from = GOLDSHIRE, to = TOWER })), "WHISPER", "Zed-Rider")
    assert(HH.state.open.wh1, "a whispered request is a request")

    -- Later the channel works: the next retest hears itself and goes back to it.
    channelMute = false
    advance(610)
    eq(HH.Mute(), true, "nothing tried yet")
    HH.AskDuty()
    advance(1)
    eq(HH.Mute(), false, "back on the channel once a message came back")
    hear("Ann-A", { kind = "Q", id = "0" })
    playerAt = nil
end)

test("a request called off before the channel proves mute is never whispered", function()
    netLogin(41000)
    channelMute, channelMembers = true, { "Zed Rider" }
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    HH.Request(5000, TOWER)
    advance(2)
    HH.Cancel()
    HH.Request(6000, TOWER)
    advance(12)
    local whispers = {}
    for _, m in ipairs(sentAddon) do
        if m.dist == "WHISPER" then
            whispers[#whispers + 1] = P.Decode(m.text)
        end
    end
    eq(#whispers, 1, "one request to whisper, not the dead one")
    eq(whispers[1].fare, 6000, "the one that stands")
    playerAt = nil
end)

test("sample players on duty never get a whisper, even with the channel mute", function()
    BNGetInfo = function() return 1, "BadMessages#1130" end
    netLogin(41500)
    channelMute = true
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    eq(ns.Sample.Load(), true, "loaded")
    HH.Request(5000, { map = 1453, x = 0.5, y = 0.5, text = "Stormwind City" }, "portal")
    advance(20)
    eq(HH.Mute(), true, "whispering")
    for _, m in ipairs(sentAddon) do
        assert(not HH.IsSample(m.target), "whispered a made-up player: " .. tostring(m.target))
    end
    ns.Sample.Clear()
    BNGetInfo, playerAt = nil, nil
end)

test("a server refusal switches at once, and ride talk goes ahead of a long round of whispers", function()
    netLogin(42000)
    channelMute = true
    for i = 1, 30 do
        channelMembers[i] = "Peer" .. i .. " Name"
    end
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    HH.Request(5000, TOWER)
    HH.CommHandlers.CHAT_MSG_CHANNEL_NOTICE("NOT_ALLOWED_IN_CHANNEL", "", "", "", "", "", 0, 6, "HitchhikerRides")
    eq(HH.Mute(), true, "no waiting")
    advance(2) -- the member list, then a few whispers
    local before = #sentAddon
    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "O", id = HH.Ride().id, faction = "A",
        level = 9 })), "WHISPER", "Peer1-Name")
    advance(0.5)
    eq(P.Decode(sentAddon[before + 1].text).kind, "A", "your answer to the driver goes next")
    playerAt = nil
end)

test("a whispered player who isn't on is left alone, and only our own whispers' lines are hidden", function()
    netLogin(44000)
    channelMute = true
    channelMembers = { "Gone Player" }
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    HH.Request(5000, TOWER)
    advance(10)
    local line = "No player named 'Gone Player' is currently playing."
    eq(HH.NotOn(line), "Gone-Player", "ours")
    eq(HH.NotOn("No player named 'Someone Else' is currently playing."), nil, "the player's own /w keeps its line")
    HH.CommHandlers.CHAT_MSG_SYSTEM(line)
    sentAddon = {}
    advance(R.REBROADCAST + 5)
    for _, m in ipairs(sentAddon) do
        assert(m.target ~= "Gone-Player", "whispered someone the game says isn't on")
    end
    playerAt = nil
end)

---------------------------------------------------------------------------
-- Services, who's on duty, and where they go
---------------------------------------------------------------------------

local S, D = ns.Services, ns.Directory
local STORMWIND = { map = 1453, x = 0.5, y = 0.5, text = "Stormwind City" }
local BOOTY_BAY = { map = 1434, x = 0.5, y = 0.5, text = "Booty Bay" }

local function onDuty(key, m)
    m.kind, m.id, m.faction, m.level = "H", "0", m.faction or "A", 60
    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode(m)), "CHANNEL", key)
end

test("the three ways to travel: prices and waits from who's on duty, and why one can't do the trip", function()
    netLogin(50000)
    local from = { map = 1429, x = 0.1, y = 0.1, text = "Goldshire" }
    onDuty("Mia-Mage", { services = { portal = true }, portalPrice = 7000, cities = "ab", at = from })
    onDuty("Moe-Mage", { services = { portal = true }, portalPrice = 6000, cities = "a", at = from })
    onDuty("Vex-Lock", { services = { summon = true }, summonPrice = 9000, helpers = 2, at = BOOTY_BAY })
    onDuty("Horde-Mage", { services = { portal = true }, portalPrice = 100, cities = "a", at = from, faction = "H" })

    local ride, portal, summon = unpack(D.Options(from, STORMWIND))
    eq(ride.fare, HH.MinFare(from, STORMWIND), "a ride by the yard")
    eq(ride.on, 0, "nobody drives")
    eq(portal.on, 2, "both your faction's Mages")
    eq(portal.fare, 6000, "the cheaper one's price")
    eq(portal.left, 0, "right there")
    eq(summon.on, 0, "no Warlock in Stormwind")
    eq(summon.fare, S.USUAL, "the going rate when nobody names one")

    summon = D.Options(from, { map = 1429, x = 0.25, y = 0.1, text = "The next farm" })[3]
    assert(summon.why, "450 yd is no trip for a Warlock: you'd have landed before you left")
    local farm = { map = 1429, x = 0.3, y = 0.1, text = "Farm" }
    onDuty("Nan-Lock", { services = { summon = true }, helpers = 2, at = farm })
    summon = D.Options(from, { map = 1429, x = 0.5, y = 0.1, text = "Tower" })[3] -- 1,200 yd off, the Warlock halfway
    assert(summon.why, "a summon to a Warlock 600 yd away would count as landed at once")
    onDuty("Nan-Lock", { services = {}, at = from })
    summon = D.Options(from, { map = 1434, x = 0.52, y = 0.5, text = "The pier" })[3]
    eq(summon.on, 1, "the Warlock in Booty Bay is close enough")
    eq(summon.to.text, "The pier", "and takes you to your spot")

    -- From far off, a portal gets you most of the way to a place outside its city.
    local far = { map = 1455, x = 0.5, y = 0.5, text = "Ironforge" }
    portal = D.Options(far, from)[2]
    eq(portal.to.text, "Stormwind City", "the nearest city")
    assert(portal.left > 0, "and says what's left")
    portal = D.Options(from, TOWER)[2]
    assert(portal.why, "no portal for a walk across the woods")
    portal = D.Options(STORMWIND, STORMWIND)[2]
    assert(portal.why:find("already", 1, true), portal.why)

    local function places()
        local names = {}
        for _, stop in ipairs(ns.Elsewhere.Stops(from)) do
            names[#names + 1] = stop.to.text .. " " .. HH.Money(stop.price)
        end
        table.sort(names)
        return table.concat(names, ", ")
    end
    assert(places():find("Booty Bay", 1, true) and places():find("Ironforge", 1, true)
        and places():find("Stormwind City", 1, true), "where you can go now: " .. places())
    onDuty("Vex-Lock", { services = {}, at = BOOTY_BAY })
    assert(not places():find("Booty Bay", 1, true), "gone once they're off duty")
end)

test("you only see requests you can do, and taking one needs its reagent", function()
    netLogin(51000)
    HH.db.settings.debug = false -- developer mode shows everything
    local function ask(id, service, to)
        HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "R", id = id, service = service, fare = 9000,
            faction = "A", level = 20, from = GOLDSHIRE, to = to })), "CHANNEL", "Rider-" .. id)
    end
    playerAt = { map = 1434, x = 0.5, y = 0.5 }
    ask("p1", "portal", STORMWIND)
    ask("s1", "summon", BOOTY_BAY)
    ask("s2", "summon", TOWER)
    eq(#HH.OpenRequests(), 0, "a Warrior sees none of them")
    knownSpells[698] = true
    eq(#HH.OpenRequests(), 1, "a Warlock at the stop sees that one")
    eq(HH.OpenRequests()[1].id, "s1", "not the one across the world")
    local ok, why = HH.Offer("s1")
    eq(ok, false, "no Soul Shard")
    assert(why:find("Soul Shard", 1, true), why)
    items[6265] = 3
    eq(HH.Offer("s1"), true, "with one, taken")
    playerAt = nil
end)

test("your duty goes out when you start, when it changes, every D.EVERY, and once when you stop", function()
    netLogin(52000)
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    advance(30)
    eq(#sentKinds("H"), 0, "off duty says nothing")
    HH.db.settings.driving = true
    HH.UpdateDuty()
    eq(#sentKinds("H"), 1, "on duty")
    advance(60)
    eq(#sentKinds("H"), 1, "nothing new to say")
    knownSpells[10059], items[17032] = true, 5
    advance(5)
    eq(#sentKinds("H"), 2, "you can open portals now")
    eq(sentKinds("H")[2].cities, "a", "to Stormwind")
    advance(D.EVERY)
    eq(#sentKinds("H"), 3, "still here")
    HH.db.settings.driving = false
    HH.UpdateDuty()
    advance(D.EVERY * 2)
    eq(#sentKinds("H"), 4, "off duty, once")
    eq(next(sentKinds("H")[4].services), nil, "for nothing")
    playerAt = nil
end)

---------------------------------------------------------------------------
-- Casting and landing
---------------------------------------------------------------------------

local Cast = ns.Cast

test("a Warlock's ride moves by itself: grouped, helpers counted, cast shown, opened", function()
    netLogin(53000)
    knownSpells[698], items[6265] = true, 3
    playerAt = { map = 1434, x = 0.5, y = 0.5 }
    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "R", id = "sum1", service = "summon", fare = 9000,
        faction = "A", level = 20, from = GOLDSHIRE, to = BOOTY_BAY })), "CHANNEL", "Rider-Z")
    eq(HH.Offer("sum1"), true, "offered")
    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "A", id = "sum1", fare = 9000 })), "WHISPER",
        "Rider-Z")
    eq(HH.Ride().state, "assigned", "matched")
    eq(S.Spell(HH.Ride()).macro, nil, "nothing to cast at until they're in the group")

    units.party1, units.party2 = { name = "Rider", second = "Z" }, { name = "Ann", second = "A" }
    unitAt.party1, unitAt.party2 = GOLDSHIRE, { map = 1434, x = 0.501, y = 0.5 }
    Cast.Handlers.GROUP_ROSTER_UPDATE()
    eq(HH.Ride().state, "arrived", "in the group")
    eq(HH.Ride().helpers, 1, "one helper beside you; the rider doesn't count")
    eq(S.Spell(HH.Ride()).macro, "/target [@party1]\n/cast Ritual of Summoning", "targets the rider")

    Cast.Handlers.UNIT_SPELLCAST_START("player", "c0", 12345)
    eq(HH.Ride().castFor, nil, "some other spell")
    Cast.Handlers.UNIT_SPELLCAST_START("player", "c1", 698)
    eq(HH.Ride().castFor, S.CAST.summon, "casting")
    Cast.Handlers.UNIT_SPELLCAST_FAILED("player", "c2", 698)
    eq(HH.Ride().castFor, S.CAST.summon, "pressing it again mid-cast changes nothing")
    Cast.Handlers.UNIT_SPELLCAST_FAILED("player", "c1", 698)
    eq(HH.Ride().castFor, nil, "it failed: the button comes back")
    Cast.Handlers.UNIT_SPELLCAST_START("player", "c3", 698)
    Cast.Handlers.UNIT_SPELLCAST_STOP("player", "c3", 698)
    Cast.Handlers.UNIT_SPELLCAST_SUCCEEDED("player", "c3", 698)
    eq(HH.Ride().state, "riding", "opened")
    playerAt = nil
end)

test("a rider accepts only their Warlock's summon, and landing ends the trip", function()
    netLogin(54000)
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    HH.Request(9000, BOOTY_BAY, "summon")
    local id = HH.Ride().id
    local function whisper(m)
        m.id = id
        HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode(m)), "WHISPER", "Vex-Lock")
    end
    whisper({ kind = "O", faction = "A", level = 60, at = BOOTY_BAY })
    whisper({ kind = "S", state = "arrived" })
    whisper({ kind = "S", state = "riding" })
    summonedBy = "Someone Else"
    Cast.Handlers.CONFIRM_SUMMON()
    eq(Cast.Offered(HH.Ride()), nil, "not from your Warlock")
    summonedBy = "Vex Lock"
    Cast.Handlers.CONFIRM_SUMMON()
    eq(Cast.Offered(HH.Ride()), 120, "yours to take")
    eq(Cast.Accept(), true, "taken")
    eq(summonAccepted, 1, "once")
    Cast.Handlers.ZONE_CHANGED_NEW_AREA()
    eq(HH.Ride().state, "riding", "still loading")
    playerAt = { map = 1434, x = 0.58, y = 0.5 } -- the Warlock can stand up to S.SUMMON_NEAR (500 yd) from your stop
    Cast.Handlers.ZONE_CHANGED_NEW_AREA()
    eq(HH.Ride().state, "dropped", "landed")
    advance(1)
    eq(#sentKinds("L"), 1, "and the Warlock hears it")
    playerAt, summonedBy = nil, nil
end)

---------------------------------------------------------------------------
-- Places
---------------------------------------------------------------------------

test("a place is found by name: starting with it, then a word in it, never the other faction's flights", function()
    freshDB()
    HH.state = R.New("Me")
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    local L = ns.Places
    L.Reset()
    local found = L.Find("str", 6)
    eq(found[1].place.text, "Stranglethorn Vale", "the zone starts with it")
    eq(found[2].place.text, "Booty Bay, Stranglethorn", "then the word inside")
    eq(#found, 2, "and not Grom'gol, a Horde flight point")
    eq(L.Find("STORM", 6)[1].kind, "city", "any case, and Stormwind is a city")
    eq(#L.Find("", 6), 0, "nothing for nothing")

    local exact = L.Exact(L.Find("goldshire", 1)[1].place)
    eq(exact.map, 1429, "placed on its own zone's map")
    eq(math.floor(exact.x * 100 + 0.5), 50, "at the same spot")
    eq(exact.text, "Goldshire, Elwynn Forest", "same name")

    HH.db.history = { { role = "rider", to = TOWER }, { role = "driver", to = BOOTY_BAY },
        { role = "rider", to = TOWER } }
    local suggest = L.Suggest()
    eq(#suggest, 1, "where you rode, once each, not where you drove")
    eq(suggest[1].place.text, "Tower of Azora", "the tower")
    playerAt = nil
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
    answer, why = 300, nil
    eq(HH.Estimate(nil, durotar), 300, "Polestar's way over the sea")
    Polestar = nil
    clock = clock + 10
    local seconds, how, plan = HH.Estimate(nil, durotar)
    assert(seconds > 300 and how == "route" and #plan.legs > 1, "without Polestar, our own planner's")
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

test("the trade strip says what to type, counts it, and catches a typo", function()
    local ride = { role = "rider", partner = "Driver-B", fare = 5000, paid = 0 }
    local line, role, note = HH.TradeText(ride, 0)
    eq(line, "Type 50 in silver, then press Trade", "which box to type it in")
    assert(note:find("^50s to Driver B%. "), note)
    assert(note:find("55s with a 10% tip", 1, true), note)
    eq(role, "title", "calmly")
    line, role = HH.TradeText(ride, 2000)
    eq(line .. " " .. role, "20s of 50s negative", "short")
    eq(HH.TradeText(ride, 5000), "That's the fare", "exact")
    eq(HH.TradeText(ride, 6000), "The fare and a 10s tip", "over")
    eq(select(2, HH.TradeText(ride, 500000)), "negative", "50g for a 50s ride is a typo")
    ride.paid = 5000
    eq(HH.TradeText(ride, 0), "The fare is paid", "nothing owed")
    eq(HH.TradeText({ role = "rider", partner = "Driver-B", fare = 12005, paid = 0 }, 0),
        "Type 1 in gold, 20 in silver, 5 in copper, then press Trade", "every box it takes")
end)

test("paying for a summon or portal, the strip says what flying costs", function()
    local routes, plan, copper = ns.Routes, ns.Routes.Plan, 710
    routes.Plan = function() return copper and { copper = copper } end
    local ride = { role = "rider", service = "summon", fare = 9000, from = GOLDSHIRE, to = BOOTY_BAY }
    eq(HH.FlightText(ride), "The flight costs about 7s 10c, 82s 90c less.")
    ride.fare = 500
    eq(HH.FlightText(ride), "The flight costs about 7s 10c, 2s 10c more.")
    ride.fare = 710
    eq(HH.FlightText(ride), "The flight costs about 7s 10c, the same.")
    ride.role = "driver"
    eq(HH.FlightText(ride), nil, "not to the one who's paid")
    ride.role, ride.service = "rider", "food"
    eq(HH.FlightText(ride), nil, "food doesn't fly")
    ride.service, copper = "portal", 0
    eq(HH.FlightText(ride), nil, "all on foot")
    copper = nil
    eq(HH.FlightText(ride), nil, "no way there")
    routes.Plan = plan
end)

---------------------------------------------------------------------------
-- A driver's line, and food
---------------------------------------------------------------------------

test("a driver takes more riders while driving: they know how many are before them, and the next starts by itself",
    function()
        net = { ["Rider-A"] = mkClient("Rider-A"), ["Rider-B"] = mkClient("Rider-B"),
            ["Rider-C"] = mkClient("Rider-C"), ["Mage-M"] = mkClient("Mage-M") }
        local mage, now = net["Mage-M"].st, 9000
        local function ask(key)
            local st = net[key].st
            deliver(key, assert(R.Request(st, { service = "portal", fare = 5000, from = { text = "Here" },
                to = { text = "There" }, faction = "A", level = 20 }, now)), now)
            deliver("Mage-M", assert(R.Offer(mage, st.ride.id, { faction = "A", level = 60, eta = 30 }, now)), now)
        end
        ask("Rider-A")
        ask("Rider-B")
        ask("Rider-C")
        eq(mage.ride.partner, "Rider-A", "the first is in progress")
        eq(#mage.line, 2, "two waiting")
        eq(net["Rider-B"].st.ride.state, "assigned", "matched all the same")
        eq(net["Rider-B"].st.ride.ahead .. "/" .. net["Rider-C"].st.ride.ahead, "1/2", "and told who's before them")
        eq(net["Rider-B"].st.ride.eta, nil, "nobody's on the way to them yet")
        eq(R.Ahead(mage), 3, "three riders in all")
        eq(R.Landed(net["Rider-B"].st, now), nil, "nobody lands before their turn")

        deliver("Rider-B", assert(R.Cancel(net["Rider-B"].st, now)), now)
        eq(#mage.line, 1, "one leaves the line")
        eq(net["Rider-C"].st.ride.ahead, 1, "the one behind moves up")

        deliver("Mage-M", assert(R.Advance(mage, "riding", now)), now)
        deliver("Rider-A", assert(R.Landed(net["Rider-A"].st, now)), now)
        local out, events = R.Paid(mage, 5000, now)
        deliver("Mage-M", out, now)
        eq(events[#events][1], "next", "paid, so the next one's turn")
        eq(mage.ride.partner, "Rider-C", "right away")
        eq(net["Rider-C"].st.ride.ahead, 0, "and they know")
        eq(R.Drop(mage, 1, now), nil, "nobody left in line")
        local left = lastEvent(net["Mage-M"], "ended")
        eq(left.partner .. " " .. left.state, "Rider-B cancelled", "and the one who left is kept, so they can be rated")

        for i = 1, R.LINE_MAX + 1 do
            net["Late-" .. i] = mkClient("Late-" .. i)
        end
        for i = 1, R.LINE_MAX do
            ask("Late-" .. i)
        end
        eq(R.Room(mage), false, "a full line")
        deliver("Late-4", assert(R.Request(net["Late-4"].st, { service = "portal", fare = 5000, from = { text = "H" },
            to = { text = "T" } }, now)), now)
        eq(R.Offer(mage, net["Late-4"].st.ride.id, {}, now), nil, "takes no more")
        deliver("Mage-M", assert(R.Drop(mage, 1, now)), now)
        eq(net["Late-1"].st.ride, nil, "let go, and told so")
        eq(net["Late-2"].st.ride.ahead, 1, "everyone moves up")
    end)

test("an offer to be next that the rider never answers leaves the line", function()
    local st, now = R.New("Mage-M"), 9500
    R.Receive(st, "Rider-A", "CHANNEL", { kind = "R", id = "a1", fare = 1, from = {}, to = { text = "T" } }, now)
    R.Receive(st, "Rider-B", "CHANNEL", { kind = "R", id = "b1", fare = 1, from = {}, to = { text = "T" } }, now)
    assert(R.Offer(st, "a1", {}, now))
    R.Receive(st, "Rider-A", "WHISPER", { kind = "A", id = "a1", fare = 1 }, now)
    assert(R.Offer(st, "b1", {}, now))
    local out = R.Receive(st, "Rider-B", "WHISPER", { kind = "D", id = "nope" }, now)
    eq(#out, 0, "an answer to something else changes nothing")
    local _, events = R.Tick(st, now + R.OFFER_WAIT)
    eq(events[1][1], "lost", "given up on")
    eq(#st.line, 0, "and out of the line")
    eq(st.ride.partner, "Rider-A", "the ride in progress goes on")
end)

test("food orders: what fits a trade, the floor by the stack, and only good enough food", function()
    freshDB()
    local m = assert(P.Decode(P.Encode({ kind = "R", id = "f1", service = "food", order = { water = 4, bread = 2 },
        fare = 3000, faction = "A", level = 33, from = { text = "Here" }, to = { text = "Here" } })))
    eq(m.order.water .. "/" .. m.order.bread, "4/2", "the order gets across")
    for _, bad in ipairs({ { water = 0, bread = 0 }, { water = 4, bread = 3 }, { water = -1, bread = 2 }, {} }) do
        eq(P.Order(bad), nil, "not an order")
    end
    eq(P.Decode(P.VERSION .. "~R~f1~F~100~A~1~0~0~0~A~0~0~0~A~99"), nil, "no hundred stacks over the wire either")
    eq(R.Floor("food", nil, nil, { water = 2, bread = 1 }), 1500, "5s a stack")

    eq(S.Rank("water", 34) .. "/" .. S.Rank("water", 35), "4/5", "the best a level can drink")
    eq(S.Feeds("40", { water = 1, bread = 0 }, 60), false, "level 25 water is no use at 60")
    eq(S.Feeds("60", { water = 1, bread = 0 }, 60), true, "one rank under the best will do")
    eq(S.Feeds("60", { water = 1, bread = 1 }, 60), false, "but no bread at all won't")

    knownSpells[5504], knownSpells[6127], knownSpells[587], items[2136], items[3772] = true, true, true, 99, 20
    local ride = { service = "food", order = { water = 2, bread = 1 }, partnerLevel = 60 }
    local todo = S.ToConjure(ride)
    eq(todo.spell .. " " .. todo.have .. "/" .. todo.need, "6127 20/40", "the best you can make; weaker water isn't it")
    eq(S.Spell(ride).macro, "/cast ?(Rank 4)", "at its own rank")
    items[3772] = 40
    eq(S.ToConjure(ride).kind, "bread", "then the bread")
    items[5349] = 20
    eq(S.Spell(ride), nil, "nothing left to cast")
end)

test("only a ride's own partner can call it off, and nobody a request that has none", function()
    local st, now = R.New("Rider-A"), 9800
    assert(R.Request(st, { fare = 1, from = { text = "A" }, to = { text = "B" } }, now))
    R.Receive(st, "Mallory-M", "WHISPER", { kind = "X", id = st.ride.id, reason = "driver" }, now)
    eq(st.ride and st.ride.state, "searching", "still asking")
end)

test("gold traded for a ride that's called off meanwhile isn't counted for the next rider", function()
    netLogin(59000)
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    local function hear(who, m, dist)
        HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode(m)), dist, who)
    end
    for id, who in pairs({ one = "Rider-A", two = "Rider-B" }) do
        hear(who, { kind = "R", id = id, fare = 9000, faction = "A", level = 9, from = GOLDSHIRE, to = TOWER },
            "CHANNEL")
    end
    HH.Offer("one")
    hear("Rider-A", { kind = "A", id = "one", fare = 9000 }, "WHISPER")
    HH.Offer("two")
    hear("Rider-B", { kind = "A", id = "two", fare = 9000 }, "WHISPER")
    units.NPC = { name = "Rider", second = "A" }
    HH.TradeHandlers.TRADE_SHOW()
    tradeMoney.received = 9000
    HH.TradeHandlers.TRADE_MONEY_CHANGED()
    hear("Rider-A", { kind = "X", id = "one", reason = "rider" }, "WHISPER")
    eq(HH.Ride().partner, "Rider-B", "the next rider's turn")
    HH.TradeHandlers.UI_INFO_MESSAGE(0, ERR_TRADE_COMPLETE)
    eq(HH.Ride().paid, 0, "who hasn't paid anything")
    playerAt = nil
end)

test("a delivery runs from the order to the trade that pays for it", function()
    netLogin(60000)
    knownSpells[10140], knownSpells[28612] = true, true
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "R", id = "eat1", service = "food",
        order = { water = 1, bread = 1 }, fare = 2000, faction = "A", level = 60, from = GOLDSHIRE, to = GOLDSHIRE })),
        "CHANNEL", "Hungry-H")
    eq(HH.Offer("eat1"), true, "taken")
    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "A", id = "eat1", fare = 2000 })), "WHISPER",
        "Hungry-H")
    units.party1, unitAt.party1 = { name = "Hungry", second = "H" }, GOLDSHIRE
    Cast.Handlers.GROUP_ROSTER_UPDATE()
    eq(HH.Ride().state, "arrived", "beside them")
    units.NPC = { name = "Hungry", second = "H" }
    HH.TradeHandlers.TRADE_SHOW()
    tradeMoney.received = 500
    HH.TradeHandlers.TRADE_MONEY_CHANGED()
    HH.TradeHandlers.UI_INFO_MESSAGE(0, ERR_TRADE_COMPLETE)
    eq(HH.Ride().state, "arrived", "a part payment doesn't end it")
    HH.TradeHandlers.TRADE_SHOW()
    tradeMoney.received = 1500
    HH.TradeHandlers.TRADE_MONEY_CHANGED()
    HH.TradeHandlers.UI_INFO_MESSAGE(0, ERR_TRADE_COMPLETE)
    eq(HH.Ride(), nil, "the rest does")
    eq(HH.db.history[1].paid, 2000, "all of it counted")
    eq(HH.Earnings().today.gold, 2000, "and earned")
    playerAt = nil
end)

test("each rune and shard is promised to one rider", function()
    netLogin(61000)
    knownSpells[10059], items[17032] = true, 1
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    for i = 1, 2 do
        HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode({ kind = "R", id = "p" .. i, service = "portal",
            fare = 9000, faction = "A", level = 9, from = GOLDSHIRE, to = STORMWIND })), "CHANNEL", "Rider-" .. i)
    end
    eq(HH.Offer("p1"), true, "the first gets the rune")
    local ok, why = HH.Offer("p2")
    eq(ok, false, "there's none for the second")
    assert(why:find("for the riders you have", 1, true), why)
    playerAt = nil
end)

---------------------------------------------------------------------------
-- Reaching drivers our channel doesn't
---------------------------------------------------------------------------

test("drivers on another layer are found by asking players we know, and only believed first-hand", function()
    netLogin(62000)
    HH.db.peers["Pat-Peer"] = clock - 3600
    HH.db.peers["Old-Ghost"] = clock - 30 * 86400
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    local function whisper(who, m)
        HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode(m)), "WHISPER", who)
    end
    local function askedOf()
        local list = {}
        for _, s in ipairs(sentAddon) do
            if s.dist == "WHISPER" and P.Decode(s.text).kind == "Q" then
                list[#list + 1] = s.target
            end
        end
        table.sort(list)
        return table.concat(list, " ")
    end
    whisper("Mallory-M", { kind = "N", id = "0", names = { "Victim-V" } })
    advance(2)
    eq(askedOf(), "", "names from someone we never asked are ignored")

    HH.AskDuty()
    advance(3)
    eq(askedOf(), "Mallory-M Pat-Peer", "the players heard lately, not the one from last month")
    whisper("Pat-Peer", { kind = "N", id = "0", names = { "Dee-Driver", "Me" } })
    advance(3)
    eq(askedOf(), "Dee-Driver Mallory-M Pat-Peer", "the name Pat gave is asked, and never ourselves")
    eq(D.Knows("Dee-Driver"), false, "a name alone puts nobody on duty")
    whisper("Dee-Driver", { kind = "H", id = "0", services = { ride = true }, faction = "A", level = 60,
        at = GOLDSHIRE })
    eq(D.Knows("Dee-Driver"), true, "her own word does")

    sentAddon = {}
    HH.Request(5000, TOWER)
    advance(2)
    eq(sentAddon[1].dist .. " " .. sentAddon[2].dist .. " " .. sentAddon[2].target, "CHANNEL WHISPER Dee-Driver",
        "the request goes out on the channel, and to her by whisper")
    HH.Cancel()
    advance(2)
    eq(#sentKinds("G"), 2, "and both hear it's off")

    -- However many names one player sends, we whisper only so many people, once.
    advance(100)
    HH.AskDuty()
    advance(3)
    sentAddon = {}
    for round = 1, 4 do
        local names = {}
        for i = 1, 6 do
            names[i] = ("Victim-V%d%d"):format(round, i)
        end
        whisper("Pat-Peer", { kind = "N", id = "0", names = names })
    end
    advance(10)
    eq(#sentKinds("Q"), 5, "five of the first six, and none of the rest")

    -- Someone whispers us the same question: they may hear nobody else, so they get the names we have.
    sentAddon = {}
    whisper("New-Rider", { kind = "Q", id = "0" })
    advance(8)
    eq(#sentKinds("N"), 1, "one answer")
    eq(sentKinds("N")[1].names[1], "Dee-Driver", "naming her")
    playerAt = nil
end)

---------------------------------------------------------------------------
-- Everyone who isn't on Hitchhiker
---------------------------------------------------------------------------

local E = ns.Elsewhere

test("a line of chat is read as buying or selling, or left alone", function()
    netLogin(63000)
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    ns.Places.Reset()
    local function read(text)
        local m = E.Parse(text)
        if not m then
            return "nothing"
        end
        local parts = { m.side }
        for _, service in ipairs(S.ALL) do
            parts[#parts + 1] = m.services[service] and service or nil
        end
        for _, portal in ipairs(m.portals) do
            parts[#parts + 1] = portal.key
        end
        parts[#parts + 1] = not m.services.portal and m.to and m.to.text or nil
        parts[#parts + 1] = m.price and HH.Money(m.price) or nil
        return table.concat(parts, " ")
    end
    for text, want in pairs({
        ["WTB port to SW 50s"] = "buy portal a 50s",
        ["wts ports sw/if/darn 1g50s pst"] = "sell portal a b c 1g 50s",
        ["WTS ports, tips welcome"] = "sell portal a b c",
        ["any mage port to ironforge?"] = "buy portal b",
        ["port to UC from Org pls?"] = "buy portal e",
        ["WTB summon to Booty Bay for 80s"] = "buy summon Booty Bay, Stranglethorn 80s",
        ["[Wuber] Selling summons to Booty Bay, 1g. Whisper me"] = "sell summon Booty Bay, Stranglethorn 1g",
        ["LF mage food and water"] = "buy food",
        ["WTB mage food"] = "buy food",
        ["WTB food"] = "nothing",
        -- What Portal Forever, PortalShop and Mage Services put in chat for their Mages, and what we put there.
        ["WTS port SW 2 IF / Darn + lvl 55 water & food. 50s, /w me 'inv' :)"] = "sell portal food a b c 50s",
        ["WTS IF / Darn + conjured water & food! 50s. /w me 'inv' :)"] = "sell portal food b c 50s",
        ["WTS Portals from Stormwind to Ironforge, Darnassus - 50s each. Whisper me the city"] = "sell portal b c 50s",
        ["WTS Portal Stormwind > Ironforge, 50s. Whisper me \"inv\""] = "sell portal b 50s",
        ["WTS Portals out of Stormwind: Ironforge, 50s each."] = "sell portal b 50s",
        ["WTS Conjured Water and Food, 5s per stack of 20. /w me and trade me."] = "sell food 5s",
        ["Mage in Stormwind selling portals to IF and Darn, plus food and water. Whisper me!"] = "sell portal food b c",
        ["WTB portal to Ironforge, 50s. I'm in Stormwind City."] = "buy portal b 50s",
        ["WTB 2 stacks mage water, 1 food, 30s. Goldshire."] = "buy food Goldshire, Elwynn Forest 30s",
        ["LF2M BRD summon ready"] = "nothing",
        ["LF tank, have summons"] = "nothing",
        ["guild recruiting, free portals"] = "nothing",
        ["the portal is broken"] = "nothing",
        ["WTS |cffffffff|Hitem:123::|h[Portal Dust]|h|r port"] = "nothing",
        ["selling my soul"] = "nothing",
    }) do
        eq(read(text), want, text)
    end
    playerAt = nil
end)

test("sellers and buyers in chat are listed where they help, and gone when they go quiet", function()
    netLogin(64000)
    ns.Places.Reset()
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    local function say(who, text, zone)
        E.Handlers.CHAT_MSG_CHANNEL(text, who, "", "", "", "", zone or 2, 2, "Trade - City")
    end
    say("Sam Seller", "WTS port SW 40s")
    say("Sue Summoner", "WTS summons to Booty Bay 60s")
    say("Bob Buyer", "WTB port to SW")
    say("Me", "WTS port SW 1s")
    say("Pri Vate", "WTS port SW 1s", 0) -- a private channel's talk isn't ours to use
    say(SECRET, SECRET)

    local options = D.Options(HH.Here(), STORMWIND)
    local seller = E.Seller(options[2])
    eq(seller.key .. " " .. seller.price .. " " .. seller.source, "Sam-Seller 4000 Trade", "a Mage for that portal")
    eq(E.AskText(seller, options[2], 4000), "WTB portal to Stormwind City, 40s. I'm in Elwynn Forest.",
        "with the words ready")
    options = D.Options(HH.Here(), ns.Places.Find("booty", 1)[1].place)
    eq(E.Seller(options[3]).key, "Sue-Summoner", "a Warlock near the stop")
    eq(#E.Stops(HH.Here()), 2, "both places on offer")
    eq(E.Count(), 2, "both sellers counted")

    eq(#E.Buyers(), 0, "you can't open portals")
    knownSpells[10059] = true
    eq(E.Buyers()[1].key, "Bob-Buyer", "now you can, so Bob's worth a whisper")
    assert(E.OfferText(E.Buyers()[1]):find("portal to Stormwind City for 50s", 1, true), E.OfferText(E.Buyers()[1]))
    eq(E.Advert(), "WTS portals to Stormwind City 50s. Whisper me, or ask on Hitchhiker.", "your own line")
    eq(D.Counts().all, 0, "none of them count as on duty")
    HH.Block("Sam-Seller", "test")
    eq(E.Seller(D.Options(HH.Here(), STORMWIND)[2]), nil, "blocked is blocked")
    HH.db.settings.chat = false
    eq(#E.Buyers(), 0, "off means off")
    HH.db.settings.chat = true
    advance(E.KEEP.buy + 10)
    eq(#E.Buyers(), 0, "Bob went quiet")
    for _, s in ipairs(sentAddon) do
        assert(s.dist == "CHANNEL", "nothing was sent to anyone in chat")
    end
    playerAt = nil
end)

test("Wuber's Warlocks are heard on its channel, and nothing is ever sent there", function()
    netLogin(65000)
    for i = 1, 12 do -- as busy a chat as the one that kept this silent
        channelIndexes["Mine" .. i] = i + 20
    end
    joinGives.WuberRideA, joinGives.WuberLiftA = 7, 8
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    advance(80) -- a name that wouldn't let us in is tried again after a minute
    eq(HH.ListeningOn("Wuber"), "WuberLiftA, WuberRideA", "both names, from login, though you're in 13 already")
    assert(HH.ListenStatus():find("Listening for Wuber", 1, true), HH.ListenStatus())
    eq(select(2, HH.ListenStatus()), "Listening for Wuber...", "in short, for the map")
    local function hear(who, fields)
        HH.CommHandlers.CHAT_MSG_ADDON("WUBER", table.concat(fields, "~"), "CHANNEL", who, "", 0, 8, "WuberLiftA")
    end
    local open = { "D", "1", "Booty Bay", "1434", "500", "500", "6000", "Lyra's Rides", "open", "1", "4", "A", "2.9.12",
        "", "", "", "", "", "", "", "", "", "95" }
    hear("Lyra-Lock", open)
    local option = D.Options(HH.Here(), BOOTY_BAY)[3]
    local p = E.Seller(option)
    eq(p.key .. " " .. p.source .. " " .. p.price .. " " .. p.pace, "Lyra-Lock Wuber 6000 95", "listed as Wuber's")
    eq(E.AskText(p, option, p.price), "WTB summon to Booty Bay for 60s", "in the words her addon takes a booking in")
    open[12] = "H"
    hear("Horde-Lock", open)
    hear("Junk-Junk", { "D", "1", "", "x", "", "", "-5" })
    eq(#E.Stops(HH.Here()), 1, "not the other faction's, nor junk")
    open[9], open[12] = "busy", "A"
    hear("Lyra-Lock", open)
    eq(E.Seller(option), nil, "nobody to ask while she's busy")
    eq(E.People(HH.Here())[1].busy, true, "but still on the list")

    hear("Mara-Mage", { "E", "1", "e1", "1", "A", "40", "r", "3000", "1453", "2" })
    local food = E.Seller({ service = "food" })
    eq(food.key .. " " .. food.price .. " " .. food.at, "Mara-Mage 3000 Stormwind City", "its Mages' food too")
    hear("Mara-Mage", { "E", "1", "e1", "0", "A", "0", "0", "3000", "1453", "2" })
    eq(E.Seller({ service = "food" }), nil, "until she stops")

    -- They speak every five minutes: she stays listed in between, and we stay where she speaks.
    open[9] = "open"
    hear("Lyra-Lock", open)
    eq(HH.ListenStatus(), nil, "nothing to explain any more")
    advance(320)
    HH.AskDuty()
    eq(E.Seller(option).key, "Lyra-Lock", "still there five minutes on")
    hear("Lyra-Lock", open)
    advance(E.SILENT_FOR - 300)
    eq(HH.ListeningOn("Wuber"), "WuberLiftA", "out of the silent one")
    eq(leftChannels[#leftChannels], "WuberRideA")

    -- A /reload in between: she's still there, and we go straight to her channel.
    HH.CommHandlers.PLAYER_LOGOUT()
    assert(loadfile("Hitchhiker/Comm.lua"))("Hitchhiker", ns)
    timers, joinedChannels = {}, {}
    HH.CommHandlers.PLAYER_LOGIN()
    eq(E.Seller(option).key, "Lyra-Lock", "kept over a reload")
    eq(HH.db.heardPeople, nil, "and not kept twice")
    advance(15)
    eq(joinedChannels[2], "WuberLiftA", "the one that spoke last, first")

    for _, s in ipairs(sentAddon) do
        assert(s.prefix == P.PREFIX or s.dist == "WHISPER", "only our own messages go out on a channel")
    end
    HH.StopListening("Wuber")
    eq(HH.ListeningOn("Wuber"), nil, "out again when you turn it off")

    -- Nobody looks for anyone: give the seats back. Too many channels of your own: say so.
    HH.AskDuty()
    advance(4)
    assert(HH.ListeningOn("Wuber"), "back when you look")
    local isDev = HH.IsDev
    HH.IsDev = function() return true end
    advance(1000)
    assert(HH.ListeningOn("Wuber"), "a developer's copy stays, for the Earners tab")
    HH.IsDev = function() return false end
    advance(100)
    eq(HH.ListeningOn("Wuber"), nil, "anyone else's leaves after a while")
    HH.IsDev = isDev
    for i = 13, 18 do
        channelIndexes["Mine" .. i] = i + 20
    end
    HH.AskDuty()
    eq(HH.ListeningOn("Wuber"), nil)
    assert(HH.ListenStatus():find("the game allows 20", 1, true), HH.ListenStatus())
    eq(select(2, HH.ListenStatus()), "No free chat channel for Wuber", "in short, for the map")
    channelIndexes = {}
    playerAt = nil
end)

-- Booking elsewhere: a Warlock on Wuber, your request, and what goes between the two.
local function bookingSetup(at, price)
    netLogin(at)
    ns.Places.Reset()
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    local function warlock(who, copper)
        HH.CommHandlers.CHAT_MSG_ADDON("WUBER", table.concat({ "D", "1", "Booty Bay", "1434", "500", "500", copper, "",
            "open", "1", "4", "A", "2.9.14" }, "~"), "CHANNEL", who, "", 0, 8, "WuberLiftA")
    end
    warlock("Lyra-Lock", price)
    advance(1)
    sentAddon = {}
    local function sent() -- what went out with Wuber's prefix since last asked, "R 6000 > Lyra-Lock", and the last ID
        local out, id = {}, nil
        for _, s in ipairs(sentAddon) do
            if s.prefix == "WUBER" then
                eq(s.dist, "WHISPER", "never on its channel")
                local kind, i, rest = s.text:match("^(%u)~1~(%a%a%a%a%a%a)~?(.*)$")
                id = i
                out[#out + 1] = kind .. " " .. rest .. " > " .. s.target
            else
                assert(s.target ~= "Lyra-Lock" and s.target ~= "Mia-Lock", "nothing of ours to them: " .. s.text)
            end
        end
        sentAddon = {}
        return table.concat(out, ", "), id
    end
    local function says(text, who)
        HH.CommHandlers.CHAT_MSG_ADDON("WUBER", text, "WHISPER", who or "Lyra-Lock")
        advance(1)
    end
    return sent, says, warlock
end

test("offers are listed by continent, capitals apart, by zone, with what a Warlock's addon says of them", function()
    netLogin(79000)
    ns.Places.Reset()
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    local function hear(who, dest, map, team, waiting, trips)
        HH.CommHandlers.CHAT_MSG_ADDON("WUBER", table.concat({ "D", "1", dest, map, "500", "500", "6000", "",
            "open", team, "4", "A", "2.9.14", "", waiting, "", "", "", "", "", "", "", "26", trips }, "~"), "CHANNEL",
            who, "", 0, 8, "WuberLiftA")
    end
    hear("Lyra-Lock", "Booty Bay", "1434", "3", "2", "59")
    hear("Mia-Lock", "Ironforge", "1455", "1", "", "")
    local atlas = E.Atlas(HH.Here())
    eq(#atlas, 1)
    local c = atlas[1]
    eq(c.name .. " " .. c.n .. " " .. #c.cities .. " " .. #c.towns, "Eastern Kingdoms 2 1 1")
    eq(c.cities[1].to.text, "Ironforge", "a capital apart from the rest")
    local row = c.towns[1].people[1].row
    eq(row.helpers .. " " .. row.ahead .. " " .. row.trips .. " " .. row.person.pace, "2 2 59 26")
    eq(c.towns[1].like, false)
    HH.Like("Lyra-Lock", true)
    eq(E.Atlas(HH.Here())[1].towns[1].like, true, "a favourite")
    HH.Like("Lyra-Lock", false)
    eq(HH.Likes("Lyra-Lock"), false)
    eq(#E.Atlas(HH.Here(), "portal"), 0, "narrowed to a service nobody offers")
    playerAt = nil
end)

test("someone on Wuber is booked with their own addon's words, and the ride card follows theirs", function()
    local B = ns.Booking
    local sent, says = bookingSetup(80000, "20000")
    eq(HH.Request(6000, BOOTY_BAY, "summon"), true)
    advance(6)
    eq(sent(), "", "she wants more than you offered: that's yours to decide")
    local ride = HH.Ride()
    local p, asks = E.Seller(E.Wanted(ride))
    eq(B.Can(p, asks), true)
    eq(B.Buy(p, E.Wanted(ride), asks, ride), true)
    advance(1)
    local text, id = sent()
    eq(text, "R Booty Bay~20000~0 > Lyra-Lock", "her place as she wrote it, her price, no version of theirs claimed")
    eq(B.Asking(ride) .. " " .. ride.state, "Lyra-Lock searching", "still up for others")
    says("A~1~" .. id .. "~20000~10", "Mallory-X")
    says("A~1~zzzzzz~20000~10")
    eq(ride.state, "searching", "only her yes, to this one")

    says("A~1~" .. id .. "~20000~10")
    eq(ride.state .. " " .. ride.partner .. " " .. ride.fare .. " " .. ride.via, "assigned Lyra-Lock 20000 Wuber")
    says("P~1~" .. id .. "~3~180")
    eq(ride.ahead, 2, "two before you")
    says("S~1~" .. id .. "~invited~Cory Crew")
    eq(ride.state .. " " .. tostring(ride.ahead), "arrived nil")
    eq(HH.Payee(ride), "Lyra-Lock", "not in your group: the fare isn't his")
    units.party1, units.party2 = { name = "Lyra", second = "Lock" }, { name = "Cory", second = "Crew" }
    eq(HH.Payee(ride), "Cory-Crew", "whoever she says collects")
    says("S~1~" .. id .. "~summoning")
    assert(ride.castAt, "the bar runs")
    says("S~1~" .. id .. "~failed")
    eq(ride.castAt, nil, "and stops")
    says("S~1~" .. id .. "~portal")
    eq(ride.state, "riding")
    says("S~1~" .. id .. "~arrived")
    eq(ride.state, "dropped")
    says("S~1~" .. id .. "~paid")
    HH.Paid(21000) -- our own trade window, a moment later
    eq(ride.state .. " " .. ride.paid, "done 21000", "tip and all, once")
    advance(5)
    eq((sent()), "", "nothing more to say")
    eq(HH.Ride(), nil)
    units.party1, units.party2, playerAt = nil, nil, nil
end)

test("after a yes elsewhere you hear every step, and silence isn't left standing", function()
    local B = ns.Booking
    local sent, says, warlock = bookingSetup(83000, "6000")
    warlock("Mia-Lock", "7000")
    local lines, pr = {}, HH.Print
    HH.Print = function(text) lines[#lines + 1] = text end
    local function heard()
        local text = table.concat(lines, " | ")
        lines = {}
        return text
    end
    HH.Request(8000, BOOTY_BAY, "summon")
    advance(1)
    local ride, id = HH.Ride(), select(2, sent())
    heard()
    says("A~1~" .. id .. "~6000~120")
    eq(heard(), "Lyra Lock said yes on Wuber, for 60s. They'll invite you to a group: accept it, and stay where you "
        .. "are.")
    eq(ride.eta, 120, "as long as she said")
    says("P~1~" .. id .. "~2~60")
    eq(heard(), "1 before you in Lyra Lock's line.")
    says("P~1~" .. id .. "~2~60")
    eq(heard(), "", "the same place again is no news")
    says("P~1~" .. id .. "~1~0")
    eq(heard(), "You're next in Lyra Lock's line.")
    advance(140)
    eq(B.Stalled(ride), nil, "every minute they'd say something")
    eq(heard(), "")
    advance(20)
    eq(B.Stalled(ride), "quiet")
    assert(heard():find("^Lyra Lock has gone quiet"), "said once")
    advance(20)
    eq(heard(), "")
    says("P~1~" .. id .. "~1~0")
    eq(B.Stalled(ride), nil, "she's back")
    says("S~1~" .. id .. "~invited")
    eq(heard(), "Lyra Lock invited you to a group. Press Accept.")
    advance(65)
    eq(B.Stalled(ride), "invite", "never in her group: the game took the invite back")
    warlock("Mia-Lock", "7000")
    sent()
    heard()
    eq(B.Next(ride), true)
    advance(1)
    eq((sent()), "C  > Lyra-Lock, R Booty Bay~7000~0 > Mia-Lock", "told, and the next one asked")
    eq(ride.state .. " " .. ride.fare .. " " .. tostring(ride.via), "searching 8000 nil", "as you asked it")
    eq(heard(), "Lyra Lock didn't come through. | Asking Mia Lock on Wuber, for 70s.")
    eq((B.Next(ride)), false, "nobody has said yes")

    local seen = false
    for _, e in ipairs(HH.log) do
        seen = seen or e.dir == "in" and e.dist == "Wuber" and e.text:find("~invited", 1, true) ~= nil
    end
    eq(seen, true, "in the Debug tab's log, developer mode or not")
    HH.CommHandlers.PLAYER_LOGOUT()
    eq(#HH.db.log > 0, true, "and still there after a reload")
    HH.Print = pr
    HH.Cancel()
    playerAt = nil
end)

test("asked by itself when they want no more than you offered: refusals, silence and second thoughts", function()
    local sent, says, warlock = bookingSetup(82000, "6000")
    warlock("Mia-Lock", "7000")
    eq(HH.Request(8000, BOOTY_BAY, "summon"), true)
    advance(1)
    local ride = HH.Ride()
    local text, id = sent()
    eq(text, "R Booty Bay~6000~0 > Lyra-Lock", "the cheapest, at once, at her price")
    says("N~1~" .. id .. "~full")
    text, id = sent()
    eq(text, "R Booty Bay~7000~0 > Mia-Lock", "so the next")
    says("A~1~" .. id .. "~7000~10", "Mia-Lock")
    eq(ride.state .. " " .. ride.fare, "assigned 7000")
    says("N~1~" .. id .. "~closed", "Mia-Lock")
    eq(ride.state .. " " .. ride.fare .. " " .. tostring(ride.via), "searching 8000 nil", "up again as you asked it")
    eq(ride.answer, "Mia Lock backed out: they've stopped.")
    advance(60)
    eq((sent()), "", "nobody is asked twice")
    HH.Cancel()

    -- No answer: once more after a while, then called off.
    HH.Request(6000, BOOTY_BAY, "summon")
    advance(20)
    eq((sent()), "R Booty Bay~6000~0 > Lyra-Lock, R Booty Bay~6000~0 > Lyra-Lock")
    advance(30)
    eq((sent()), "C  > Lyra-Lock", "so she doesn't invite you later")
    eq(HH.Ride().answer, "Lyra Lock didn't answer.")
    HH.Cancel()

    -- More than she said: not without you.
    HH.Request(6000, BOOTY_BAY, "summon")
    advance(1)
    id = select(2, sent())
    says("A~1~" .. id .. "~9000~10")
    eq(HH.Ride().state, "searching")
    eq((sent()), "C  > Lyra-Lock")
    HH.Cancel()

    -- Called off, before and after her yes.
    HH.Request(6000, BOOTY_BAY, "summon")
    advance(1)
    sent()
    HH.Cancel()
    advance(1)
    eq((sent()), "C  > Lyra-Lock")
    HH.Request(6000, BOOTY_BAY, "summon")
    advance(1)
    id = select(2, sent())
    says("A~1~" .. id .. "~6000~10")
    HH.Cancel()
    advance(1)
    eq((sent()), "C  > Lyra-Lock", "once")

    -- Someone on Hitchhiker is quicker.
    HH.Request(6000, BOOTY_BAY, "summon")
    advance(1)
    id = select(2, sent())
    HH.Apply(HH.state, R.Receive(HH.state, "Own-Lock", "WHISPER", { kind = "O", id = HH.Ride().id, faction = "A",
        level = 60 }, HH.Now()))
    advance(1)
    eq((sent()), "C  > Lyra-Lock")
    says("A~1~" .. id .. "~6000~10")
    eq(HH.Ride().partner, "Own-Lock", "her late yes changes nothing")
    HH.Cancel()

    -- In someone's group nobody can invite you, and she's not on.
    units.party1 = { name = "Some", second = "Body" }
    HH.Request(6000, BOOTY_BAY, "summon")
    advance(6)
    eq((sent()), "", "not while you're grouped")
    units.party1 = nil
    advance(6)
    eq((sent()), "R Booty Bay~6000~0 > Lyra-Lock")
    HH.CommHandlers.CHAT_MSG_SYSTEM("No player named 'Lyra-Lock' is currently playing.")
    eq(HH.Ride().answer, "Lyra Lock isn't on any more.")
    HH.Cancel()
    playerAt = nil
end)

test("a Mage on Wuber takes an order: found, followed to you, paid by trade", function()
    netLogin(84000)
    ns.Places.Reset()
    playerAt = { map = GOLDSHIRE.map, x = 0.4205, y = 0.65 }
    local function mage(who, map, ranks, fee, water)
        HH.CommHandlers.CHAT_MSG_ADDON("WUBER", table.concat({ "E", "1", "e1", "1", "A", water or "0", "0", fee, map,
            "0", ranks, "0", "0" }, "~"), "CHANNEL", who, "", 0, 8, "WuberLiftA")
    end
    local function sent()
        local out = {}
        for _, s in ipairs(sentAddon) do
            if s.prefix == "WUBER" then
                eq(s.dist, "WHISPER")
                out[#out + 1] = s.text .. " > " .. s.target
            end
        end
        sentAddon = {}
        return table.concat(out, ", ")
    end
    local function says(text)
        HH.CommHandlers.CHAT_MSG_ADDON("WUBER", text, "WHISPER", "Mara-Mage")
        advance(1)
    end
    local order, level = { water = 2, bread = 1 }, UnitLevel("player")
    mage("Farah-Off", "1454", "77", "1000")
    mage("Weak-Mage", GOLDSHIRE.map .. "", "70", "500") -- no food
    mage("Mara-Mage", GOLDSHIRE.map .. "", "77", "3000")
    mage("Bags-Mage", GOLDSHIRE.map .. "", "", "4000", "40")
    local o = D.Food(order, HH.Here(), level)
    local names = {}
    for i, p in ipairs(E.Sellers(o)) do
        names[i] = p.key
    end
    eq(table.concat(names, " "), "Mara-Mage Farah-Off", "your zone first, and only those who can fill it")
    eq(E.Seller({ service = "food", order = { water = 2, bread = 0 } }, "Bags-Mage").key, "Bags-Mage", "from her bags")

    sentAddon = {}
    local p, asks = E.Seller(o)
    eq(ns.Booking.Buy(p, o, asks), true, "no request out yet: this makes one")
    advance(1)
    local ride = HH.Ride()
    local text = sent()
    local id = text:match("^O~1~o~e1~(%a+)~")
    local water, bread = S.CONJURE.water[S.Rank("water", level)].item, S.CONJURE.bread[S.Rank("bread", level)].item
    eq(text, ("O~1~o~e1~%s~%d~%dx2,%dx1~%d~0 > Mara-Mage"):format(id, GOLDSHIRE.map, water, bread, level))
    says("O~1~a~e1~zzzzzz~0")
    eq(ride.state, "searching", "not this order")
    says("O~1~a~e1~" .. id .. "~0")
    eq(ride.state .. " " .. ride.fare .. " " .. ride.partner, "assigned 3000 Mara-Mage")
    advance(6)
    eq(sent(), ("O~1~w~e1~%s~%d~421~650~~0 > Mara-Mage"):format(id, GOLDSHIRE.map), "where to bring it")
    advance(20)
    eq(sent(), "", "once while you stand still")
    isResting = true
    playerAt.x = 0.5
    advance(6)
    eq(sent(), ("O~1~w~e1~%s~%d~500~650~~1 > Mara-Mage"):format(id, GOLDSHIRE.map), "you moved, to an inn")
    says("O~1~m~e1~" .. id .. "~r~" .. GOLDSHIRE.map .. "~520~650~~0")
    eq(ride.driverAt.x, 0.52)
    assert(ride.eta, "and how long she'll be")
    says("O~1~m~e1~" .. id .. "~n~~~~~0")
    eq(ride.state, "assigned")
    says("O~1~m~e1~" .. id .. "~h~" .. GOLDSHIRE.map .. "~500~650~~0")
    eq(ride.state, "arrived")
    sent()

    units.NPC = { name = "Mara", second = "Mage" }
    tradeMoney.given = 3500
    HH.TradeHandlers.TRADE_SHOW()
    HH.TradeHandlers.TRADE_MONEY_CHANGED()
    HH.TradeHandlers.UI_INFO_MESSAGE(1, ERR_TRADE_COMPLETE)
    advance(1)
    eq(ride.state .. " " .. ride.paid, "done 3500", "handed over and paid, tip and all")
    eq(sent(), "O~1~g~e1~" .. id .. " > Mara-Mage", "and she hears you have it")
    units.NPC, tradeMoney.given, isResting = nil, 0, false

    -- Backing out, by either side, and four orders in ten minutes at the most.
    HH.Request(3000, nil, "food", order)
    advance(1)
    id = sent():match("^O~1~o~e1~(%a+)~")
    says("O~1~a~e1~" .. id)
    says("O~1~x~e1~" .. id .. "~r")
    eq(HH.Ride().state .. ": " .. HH.Ride().answer, "searching: Mara Mage backed out: they couldn't reach you.")
    HH.Cancel()
    sent()
    HH.Request(3000, nil, "food", order)
    advance(50)
    id = select(2, sent():match("^(O~1~o~e1~(%a+)~.*), O~1~x~e1~%2~t > Mara%-Mage$"))
    assert(id, "asked once, and told when we gave up")
    eq(HH.Ride().answer, "Mara Mage didn't answer.")
    HH.Cancel()
    mage("Mara-Mage", GOLDSHIRE.map .. "", "77", "3000")
    HH.Request(3000, nil, "food", order)
    advance(1)
    HH.Cancel()
    advance(1)
    assert(sent():find("O~1~x~e1~%a+~c > Mara%-Mage$"), "called off")
    HH.Request(3000, nil, "food", order)
    advance(6)
    eq(sent(), "", "enough for now")
    local ok, why = ns.Booking.Ask(E.Seller(o), 3000)
    eq(tostring(ok) .. " " .. why, "false That's enough orders on Wuber for now. Try again in a few minutes.")
    HH.Cancel()

    eq(E.WantLine({ service = "food", order = order, fare = 3000, from = { text = "Trade District, Stormwind City" } }),
        "WTB 2 stacks mage water, 1 food, 30s. Trade District.", "no city: their addons would sell you a portal there")
    eq(E.WantLine({ service = "food", order = { water = 0, bread = 1 }, fare = 1000, from = { text = "Ironforge" } }),
        "WTB 1 stack mage food, 10s.")
    playerAt = nil
end)

test("Wuber's Warlocks are asked by whisper, whatever layer they're on, while you look", function()
    netLogin(67000)
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    playerGUID = "Player-6929-0ABCDEF0"
    HH.db.warlocks = { A = { ["Old-Lock"] = 60000, ["Lyra-Lock"] = 66000 }, H = { ["Horde-Lock"] = 66900 } }
    _G.SideQuestDrivers = { v = 1, made = 66990, servers = {
        [6929] = { A = { ["Zed Lock"] = 66950, ["Lyra Lock"] = 100, ["Gone Lock"] = -200000 },
            H = { ["Orc Lock"] = 66990 } },
        [6922] = { A = { ["Else Where"] = 66990 } },
    } }
    local function hear(who, text, dist)
        HH.CommHandlers.CHAT_MSG_ADDON("WUBER", text, dist or "WHISPER", who)
    end
    local function askedNow() -- whom Wuber's question went to since last asked
        local list = {}
        for _, s in ipairs(sentAddon) do
            if s.prefix == "WUBER" then
                eq(s.dist .. " " .. s.text, "WHISPER Q~1~0", "a whisper, never the channel")
                list[#list + 1] = s.target
            end
        end
        sentAddon = {}
        return table.concat(list, ", ")
    end
    advance(20)
    eq(askedNow(), "", "nobody is asked until you look")
    HH.AskDuty()
    advance(4)
    eq(askedNow(), "Zed-Lock, Lyra-Lock, Old-Lock", "the last seen driving first; your faction and server only")

    local option = D.Options(HH.Here(), BOOTY_BAY)[3]
    local d = "D~1~Booty Bay~1434~500~500~6000~Rides~open~1~4~A~2.9.14"
    hear("Zed-Lock", d)
    eq(E.Seller(option).key, "Zed-Lock", "listed on their own answer")
    hear("Stranger-Danger", "K~1~Bad Name")
    hear("Lyra-Lock", "K~1~Mia Lock~Late Lock:45~Fay Lock:12")
    advance(6)
    eq(askedNow(), "Fay-Lock, Mia-Lock", "names from someone we asked, unless they're old")
    eq(E.Seller({ service = "summon", to = BOOTY_BAY }).key, "Zed-Lock", "a name alone lists nobody")

    -- Old isn't on: left alone for half an hour. The rest are asked again after five minutes, if they've gone quiet.
    HH.CommHandlers.CHAT_MSG_SYSTEM(ERR_CHAT_PLAYER_NOT_FOUND_S:format("Old Lock"))
    advance(300)
    hear("Zed-Lock", d)
    sentAddon = {}
    HH.AskDuty()
    advance(6)
    eq(askedNow(), "Fay-Lock, Mia-Lock, Lyra-Lock", "not Zed, just heard, nor Old")

    HH.db.settings.wuber = false
    advance(400)
    sentAddon = {}
    HH.AskDuty()
    advance(6)
    eq(askedNow(), "", "nobody with the switch off")
    eq(HH.db.warlocks.A["Zed-Lock"] > 67000, true, "remembered for next time")

    HH.CommHandlers.PLAYER_LOGIN()
    eq(HH.db.servers[6929], true, "for the Companion to pick its lists by")
    _G.SideQuestDrivers, playerGUID, playerAt = nil, nil, nil
end)

test("only SideQuest members without the Companion are told about it", function()
    netLogin(68000)
    eq(E.WantsCompanion(), false, "no guild")
    inGuild, guildName = true, "Some Other Guild"
    eq(E.WantsCompanion(), false, "another guild")
    guildName = nil
    eq(E.WantsCompanion(), false, "not known yet")
    guildName = "SideQuest"
    eq(E.WantsCompanion(), true)
    _G.SideQuestCompanionInbox = {}
    eq(E.WantsCompanion(), false, "an older Companion is here")
    _G.SideQuestCompanionInbox, _G.SideQuestDrivers = nil, { v = 1 }
    eq(E.WantsCompanion(), false, "so is its list")
    _G.SideQuestDrivers, inGuild, guildName = nil, false, nil
end)

test("with no fare typed, sellers elsewhere are asked in turn, up to your limit, without a click", function()
    local sent, says, warlock = bookingSetup(86000, "9000")
    warlock("Mia-Lock", "20000")
    warlock("Dear-Lock", "90000")
    local B = ns.Booking
    eq(B.Limit(), 50000, "5g unless you say otherwise")
    local p, asks = B.First({ service = "summon", to = BOOTY_BAY }, B.Limit())
    eq(p.key .. " " .. asks, "Lyra-Lock 9000")
    HH.Request(3000, BOOTY_BAY, "summon", nil, B.Limit())
    advance(1)
    local text, id = sent()
    eq(text, "R Booty Bay~9000~0 > Lyra-Lock", "over the fare, within the limit")
    says("N~1~" .. id .. "~busy")
    text, id = sent()
    eq(text, "R Booty Bay~20000~0 > Mia-Lock")
    says("N~1~" .. id .. "~busy", "Mia-Lock")
    eq(B.Asking(HH.Ride()), nil, "she said no")
    eq((sent()), "", "9g is yours to decide")
    eq(E.Seller(E.Wanted(HH.Ride()), "Dear-Lock").key, "Dear-Lock", "but she's there to book")
    HH.Cancel()
    advance(1)
    sent()
    HH.Request(3000, BOOTY_BAY, "summon")
    advance(1)
    eq((sent()), "", "a fare you typed is the limit")
    HH.Cancel()

    -- She says nothing: the next time she's asked last. Cancelling on her counts too, once she's had a while.
    warlock("Lyra-Lock", "9000")
    warlock("Mia-Lock", "20000")
    HH.Request(3000, BOOTY_BAY, "summon", nil, B.Limit())
    advance(1)
    assert(sent():find("> Lyra%-Lock$"))
    eq(select(4, B.Asking(HH.Ride())), 39, "seconds she has left")
    advance(30)
    HH.Cancel()
    advance(1)
    sent()
    warlock("Lyra-Lock", "9000")
    warlock("Mia-Lock", "20000")
    HH.Request(3000, BOOTY_BAY, "summon", nil, B.Limit())
    advance(1)
    text, id = sent()
    assert(text:find("> Mia%-Lock$"), text)
    says("N~1~" .. id .. "~busy", "Mia-Lock")
    assert(sent():find("> Lyra%-Lock$"), "but she's still asked")
    HH.Cancel()
    playerAt = nil
end)

test("Wuber's own adverts in chat are booked, not whispered", function()
    netLogin(87000)
    ns.Places.Reset()
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    E.Heard("Doc-Mage", "[Wuber Eats] Conjured food & water, up to 6 stacks for 1g. I come to you. Whisper me.",
        "Trade", HH.Now())
    E.Heard("Sum-Lock", "[Wuber] Selling summons to Booty Bay, 1g. Whisper me", "Trade", HH.Now())
    local o = D.Food({ water = 2, bread = 0 }, HH.Here(), UnitLevel("player"))
    local p, asks = E.Seller(o)
    eq(p.key .. " " .. p.from .. " " .. asks, "Doc-Mage Wuber 10000", "1g for the order, not for a stack")
    sentAddon = {}
    HH.Request(o.fare, nil, "food", o.order, ns.Booking.Limit())
    advance(1)
    local text = sentAddon[#sentAddon]
    for _, s in ipairs(sentAddon) do
        text = s.prefix == "WUBER" and s or text
    end
    assert(text.text:find("^O~1~o~e1~%a+~%d+~wx2~") and text.target == "Doc-Mage", text.text)
    HH.Cancel()
    sentAddon = {}
    HH.AskDuty()
    advance(1)
    local lock = false
    for _, s in ipairs(sentAddon) do
        lock = lock or s.text == "Q~1~0" and s.target == "Sum-Lock"
    end
    eq(lock, true, "the Warlock is asked what he charges and where he is")
    playerAt = nil
end)

test("everyone's rank, trips and stars show, from their own addon and from Hitchhiker", function()
    local heard = netLogin(88000)
    ns.Places.Reset()
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    local function wuber(...)
        HH.CommHandlers.CHAT_MSG_ADDON("WUBER", table.concat({ ... }, "~"), "CHANNEL", "Lyra-Lock", "", 0, 8,
            "WuberLiftA")
    end
    local function short(key, service)
        local out = {}
        for i, s in ipairs(E.Standing(key, service)) do
            out[i] = s[1]
        end
        return table.concat(out, ", ")
    end
    wuber("D", "1", "Booty Bay", "1434", "500", "500", "6000", "", "open", "3", "4", "A", "2.9.14", "", "", "", "", "",
        "", "", "", "", "", "59")
    eq(short("Lyra-Lock", "summon"), "Black Cab (59)")
    eq(E.About("Lyra-Lock"), "Black Cab on Wuber, 59 summons")
    wuber("E", "1", "e1", "1", "A", "r", "0", "3000", "1453", "3", "77")
    eq(short("Lyra-Lock", "food"), "Muffin Mule (15+)")
    eq(E.About("Lyra-Lock", "food"), "Muffin Mule on Wuber, 15+ deliveries")
    wuber("D", "1", "Booty Bay", "1434", "500", "500", "6000", "", "open", "3", "4", "A", "2.9.14")
    eq(short("Lyra-Lock", "summon"), "", "nothing said, nothing shown")

    HH.db.settings.fromTest = nil
    _G.HitchhikerAPI.AddSource({ key = "Test", name = "Test Taxi", prefix = "TTAXI", read = function()
        return { { service = "portal", portals = { [1453] = 5000 }, stars = "4.3", rated = "12" } }
    end })
    HH.CommHandlers.CHAT_MSG_ADDON("TTAXI", "hi", "WHISPER", "Tess-Mage")
    eq(short("Tess-Mage", "portal") .. " / " .. E.About("Tess-Mage"),
        "4.3 stars (12) / 4.3 stars from 12 on Test Taxi")
    table.remove(E.SOURCES)

    -- Hitchhiker's own: trips you've driven go out with your duty message.
    HH.Worked(0, 100, 30)
    eq(HH.Trips(), 30)
    eq(table.concat({ HH.RankOf(30) }, " "), "Navigator Trailblazer 100")
    eq(table.concat({ HH.RankOf(5000) }, " "), "Legend of the Road")
    heard("Nyla-Mage", { kind = "H", id = "0", services = { ride = true }, faction = "A", level = 60, trips = 30,
        at = GOLDSHIRE })
    eq(short("Nyla-Mage", "ride"), "Navigator (30)")
    eq(E.About("Nyla-Mage"), "Navigator on Hitchhiker, 30 trips")
    local old = P.Encode({ kind = "H", id = "0", services = { ride = true }, at = GOLDSHIRE }):gsub("~%d+$", "")
    local m = P.Decode(old)
    eq(m.at.map .. " " .. tostring(m.trips), GOLDSHIRE.map .. " nil", "an older copy is still understood")
    playerAt = nil
end)

test("with Wuber installed too, nothing changes but that its riders can come to you", function()
    netLogin(66000)
    ns.Places.Reset()
    playerAt = { map = 1434, x = 0.5, y = 0.5 }
    knownSpells[698], items[6265] = true, 3
    local calls, provider = {}, nil
    local function call(name)
        return function(id, buyer, what)
            calls[#calls + 1] = name .. " " .. id .. " " .. buyer .. " " .. tostring(what)
        end
    end
    _G.WuberAPI = {
        SetDriver = function(p) provider = p end,
        Accept = call("accept"), Decline = call("decline"), Status = call("status"), Queue = call("queue"),
    }
    HH.StopListening("Wuber")
    channelIndexes.WuberRideA = 7 -- Wuber is in one already
    joinGives.WuberRideA, joinGives.WuberLiftA = 7, 8
    HH.AskDuty()
    advance(4)
    eq(HH.ListeningOn("Wuber"), "WuberLiftA, WuberRideA", "listening like without it")
    HH.CommHandlers.CHAT_MSG_ADDON("WUBER", "D~1~Booty Bay~1434~500~500~6000~Rides~open~1~4~A~2.9.14", "CHANNEL",
        "Lyra-Lock", "", 0, 8, "WuberLiftA")
    channelIndexes.WuberLiftA = nil -- Wuber's window shuts, and it leaves
    advance(6)
    eq(HH.ListeningOn("Wuber"), "WuberRideA", "put out")
    advance(75)
    eq(HH.ListeningOn("Wuber"), "WuberLiftA, WuberRideA", "and back a minute later")
    leftChannels = {}
    HH.StopListening("Wuber")
    eq(table.concat(leftChannels, ","), "WuberLiftA", "not out of the one Wuber was in first")
    HH.db.settings.driving = true
    advance(6)
    eq(provider, nil, "you haven't said Wuber's riders may come")
    HH.db.settings.wuberRiders = true
    advance(6)
    eq(provider.beacon().state .. " " .. provider.beacon().price, "open 5000", "now you're one of its drivers")
    eq(#E.Stops({ map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }), 1, "its Warlocks")

    provider.onRequest({ id = "AbCdEf", buyer = "Rae Rider", name = "Rae Rider", price = 6000 })
    eq(#HH.OpenRequests(), 1, "a request like any other")
    sentAddon = {}
    eq(HH.Offer("AbCdEf"), true, "taken")
    eq(HH.Ride().state, "assigned", "matched at once: they had picked you")
    units.party1, unitAt.party1 = { name = "Rae", second = "Rider" }, GOLDSHIRE
    Cast.Handlers.GROUP_ROSTER_UPDATE()
    HH.Advance("riding")
    eq(HH.Ride().state, "riding", "opened")
    unitAt.party1 = playerAt
    Cast.Handlers.GROUP_ROSTER_UPDATE()
    eq(HH.Ride().state, "dropped", "seen beside you, so they've landed")
    HH.Paid(6000)
    eq(HH.Ride(), nil, "paid and done")
    eq(table.concat(calls, ", "), "accept AbCdEf Rae Rider 10, status AbCdEf Rae Rider invited, "
        .. "status AbCdEf Rae Rider portal, status AbCdEf Rae Rider arrived, status AbCdEf Rae Rider done",
        "told in Wuber's own steps")
    advance(1)
    for _, s in ipairs(sentAddon) do
        assert(s.target ~= "Rae-Rider", "no Hitchhiker message to someone without it")
    end
    HH.db.settings.driving = false
    advance(6)
    eq(provider, nil, "off duty, Wuber gets its driver mode back")
    _G.WuberAPI, playerAt = nil, nil
end)

test("one switch leaves only Hitchhiker, and each service has its own", function()
    netLogin(67000)
    ns.Places.Reset()
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    local handler = E.Handlers.CHAT_MSG_CHANNEL
    local function say(who, text)
        handler(text, who, "", "", "", "", 2, 2, "Trade - City")
    end
    say("Sam Seller", "WTS port SW 40s")
    eq(E.Count(), 1)
    HH.db.settings.elsewhere = false
    eq(E.Count(), 0, "off: nobody from outside")
    eq(#E.People(HH.Here()), 0)
    say("Sue Seller", "WTS port SW 30s")
    HH.db.settings.elsewhere = true
    eq(E.Count(), 1, "and nobody was listened to meanwhile")
    HH.db.settings.chat = false
    eq(E.Count(), 0, "chat's own switch")
    HH.db.settings.chat = true
    playerAt = nil
end)

test("another addon's service plugs in: listened to, listed at its own prices, never written to", function()
    netLogin(68000)
    ns.Places.Reset()
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    joinGives.DemoNet = 9
    local before = #E.SOURCES
    local def = { key = "Demo", name = "Demo Ports", prefix = "DEMO", channels = { "DemoNet" }, read = function(text)
        if text == "boom" then
            error("bad message")
        elseif text == "bye" then
            return {}
        elseif text == "ports" then
            return { { service = "portal", portals = { [1453] = 9000, [1455] = 2000, [1454] = 1 }, at = "Goldshire" },
                { service = "food", price = 500 } }
        end
    end }
    eq(_G.HitchhikerAPI.AddSource(def), true)
    eq(_G.HitchhikerAPI.AddSource(def), false, "once")
    eq(_G.HitchhikerAPI.AddSource({ key = "Half" }), false, "not without a prefix and a reader")
    HH.AskDuty()
    advance(4)
    eq(HH.ListeningOn("Demo"), "DemoNet", "joined to listen")
    local function hear(who, text, dist)
        HH.CommHandlers.CHAT_MSG_ADDON("DEMO", text, dist or "CHANNEL", who)
    end
    sentAddon = {}
    hear("Pia-Porter", "ports")
    hear("Pia-Porter", "hello")
    hear("Pia-Porter", "boom")
    hear("Me", "ports")
    hear("Raid-Er", "ports", "RAID")
    local p, asks = E.Seller(D.Options(HH.Here(), STORMWIND)[2])
    eq(p.key .. " " .. asks .. " " .. p.source, "Pia-Porter 9000 Demo Ports", "this city's own price")
    local stops = {}
    for _, stop in ipairs(E.Stops(HH.Here())) do
        stops[#stops + 1] = stop.to.text .. " " .. stop.price
    end
    table.sort(stops)
    eq(table.concat(stops, ", "), "Ironforge 2000, Stormwind City 9000", "your faction's cities, each at its price")
    eq(E.Count(), 1, "one person, whatever they sell")
    assert(E.Report(HH.Now(), HH.ListeningOn):find("Demo Ports: on\n  channel: DemoNet\n  heard: 3 messages", 1, true),
        E.Report(HH.Now(), HH.ListeningOn))
    hear("Pia-Porter", "bye")
    eq(E.Count(), 0, "they stopped")
    eq(#sentAddon, 0, "nothing sent, least of all in its name")
    table.remove(E.SOURCES, before + 1)

    -- One that says how its people are booked.
    def.book = { services = { portal = true }, request = function(o)
        return "want " .. o.map .. " " .. o.price
    end, reply = function(text)
        if text == "crash" then
            error("bad answer")
        end
        return text == "yes" and "accepted" or nil
    end }
    eq(_G.HitchhikerAPI.AddSource(def), true)
    hear("Pia-Porter", "ports")
    eq(HH.Request(9000, STORMWIND, "portal"), true)
    advance(1)
    eq(sentAddon[#sentAddon].text .. " " .. sentAddon[#sentAddon].target, "want 1453 9000 Pia-Porter")
    hear("Pia-Porter", "crash", "WHISPER")
    hear("Pia-Porter", "yes", "WHISPER")
    eq(HH.Ride().state .. " " .. HH.Ride().fare, "assigned 9000")
    units.party1, unitAt.party1 = { name = "Pia", second = "Porter" }, GOLDSHIRE
    Cast.Handlers.GROUP_ROSTER_UPDATE()
    eq(HH.Ride().state, "arrived", "met, though their addon doesn't say so")
    units.party1, unitAt.party1 = nil, nil
    HH.Cancel()
    table.remove(E.SOURCES, before + 1)
    playerAt = nil
end)

test("a Warlock in a portal's city shares its marker, and the free one comes before the cheaper busy one", function()
    netLogin(69000)
    playerAt = { map = GOLDSHIRE.map, x = GOLDSHIRE.x, y = GOLDSHIRE.y }
    local function sample(p)
        p.side, p.from, p.source, p.heard = "sell", "Wuber", "Wuber", HH.Now()
        E.Sample(p)
    end
    local ironforge = { map = 1455, x = 0.2, y = 0.8, text = "Ironforge" }
    sample({ key = "Ada-Mage", service = "portal", portals = { S.PORTALS[2] }, price = 9000 })
    sample({ key = "Bo-Lock", service = "summon", to = ironforge, price = 7000 })
    sample({ key = "Cy-Lock", service = "summon", to = ironforge, price = 5000, busy = true })
    local stops = E.Stops(HH.Here())
    eq(#stops, 1, "one place")
    eq(stops[1].services.portal and stops[1].services.summon, true, "with both services")
    eq(stops[1].people[1].row.key .. " " .. stops[1].price, "Bo-Lock 7000", "the best one you can have now")
    eq(#stops[1].people, 3)
    eq(stops[1].busy, false)
    E.Reset()
    playerAt = nil
end)

test("the arrow goes to Polestar, then TomTom (which is Questie's), and never leaves one behind", function()
    local calls = {}
    local function note(text)
        calls[#calls + 1] = text
    end
    local answer = true
    Polestar = { Nav = { API = { version = 1, Estimate = function() end,
        Navigate = function(owner) note("polestar " .. owner) return answer end,
        Cancel = function() note("cancel") end } } }
    TomTom = { AddWaypoint = function(_, map) note("tomtom " .. map) return "uid" end,
        RemoveWaypoint = function(_, uid) note("remove " .. uid) end }
    eq(HH.PointArrow(GOLDSHIRE, "x"), "Polestar")
    answer = false
    eq(HH.PointArrow(GOLDSHIRE, "x"), "TomTom", "Polestar turned it down")
    Questie = {}
    eq(HH.PointArrow(GOLDSHIRE, "x"), "Questie's arrow (TomTom)", "the one Questie steers")
    Polestar, TomTom.AddWaypoint = nil, nil
    eq(HH.PointArrow(GOLDSHIRE, "x"), nil, "ours")
    eq(table.concat(calls, ", "), "polestar Hitchhiker, cancel, polestar Hitchhiker, tomtom 1429, remove uid, "
        .. "polestar Hitchhiker, tomtom 1429, remove uid", "each gives it up before the next takes it")
    TomTom, Questie = nil, nil
end)

---------------------------------------------------------------------------
-- Getting there on your own, and what driving pays
---------------------------------------------------------------------------

test("the planner flies what you know, sails, and never puts someone being carried on a flight path", function()
    freshDB()
    local M, real, realTaxi = ns.Routes, ns.RouteData, C_TaxiMap
    -- World yards of the fake maps: Elwynn is x 0..3000, y 0..2000 of continent 0; Durotar 0..4000 of continent 1.
    ns.RouteData = {
        nodes = { [1] = { 0, 100, 100, "A" }, [2] = { 0, 20000, 100, "N" }, [3] = { 0, 60000, 100, "A" },
            [4] = { 0, 200, 100, "H" } },
        flights = { 1, 2, 110, 16000, 2, 3, 200, 32000, 4, 3, 1, 32 },
        ships = { { "boat", "N", "The Pier", 0, 300, 100, "Far Dock", 1, 100, 100, 60, 90, 7 } },
    }
    local undiscovered
    C_TaxiMap = { GetTaxiNodesForMap = function(map)
        return map == 1415 and { { nodeID = 1, name = "Home, Elwynn" }, { nodeID = 2, name = "Middle, Hills" },
            { nodeID = 3, name = "Away, Far", isUndiscovered = undiscovered } } or {}
    end }
    M.Reset()
    playerAt = { map = 1429, x = 0.04, y = 0.05 }
    local away = { map = 1415, x = 1, y = 0.5025, text = "Away" } -- continent 0, 20,000 yards along
    local plan = M.Plan(nil, away)
    eq(M.Describe(plan), "Fly from Home to Middle", "the flight that gets you nearest")
    eq(plan.copper, 110, "at its price")
    local start = M.Start(plan)
    eq(start and start.text, "Home", "starting at the flight master")
    eq(#M.Plan(nil, away, true).legs, 1, "a driver can't take you on a flight")
    clock = clock + 100
    M.Reset()

    local over = { map = 1411, x = 0.5, y = 0.5, text = "Durotar" }
    eq(M.Describe(M.Plan(nil, over)), "Boat to Far Dock", "over the sea")
    eq(M.Describe(M.Plan(nil, over, true)), "Boat to Far Dock", "a driver comes along on the boat")
    assert(HH.CarriedTime(nil, over) > 150, "with the wait and the crossing in it")
    eq(M.Plan({ map = 1411, x = 0.5, y = 0.5 }, GOLDSHIRE), nil, "no boat back, no plan")

    local flights = M.FlightsFrom("Home, Elwynn")
    eq(math.floor(flights["Middle, Hills"].seconds), 505, "16,000 yards at 32 a second, and boarding")
    eq(math.floor(flights["Away, Far"].seconds), 1505, "by way of the middle")
    eq(M.FlightsFrom("Nowhere"), nil)

    -- Staying on a ship for its next stop is one leg, and costs its time at the dock, not another wait.
    ns.RouteData.ships = { { "boat", "N", "The Pier", 0, 300, 100, "Half Way", 0, 9000, 9000, 50, 90, 7 },
        { "boat", "N", "Half Way", 0, 9000, 9000, "Far Dock", 1, 100, 100, 50, 90, 7 } }
    M.Reset()
    plan = M.Plan(nil, over)
    eq(M.Describe(plan), "Boat to Far Dock", "one boat")
    eq(math.floor(plan.legs[2].seconds + 0.5), 90 + 50 + M.DOCKED + 50, "one wait, two crossings and a stop")

    -- A second flight joins the first as one leg, unless you've never been there.
    ns.RouteData.nodes[3][2] = 19000
    ns.RouteData.flights[8] = 3200
    ns.RouteData.nodes[2][2] = 10000
    M.Reset()
    clock = clock + 100
    eq(M.Describe(M.Plan(nil, { map = 1415, x = 0.975, y = 0.5025, text = "Near Away" })), "Fly from Home to Away",
        "booked as one flight")
    undiscovered = true
    M.Reset()
    clock = clock + 100
    eq(M.Describe(M.Plan(nil, { map = 1415, x = 0.975, y = 0.5025, text = "Near Away" })), "Fly from Home to Middle",
        "only as far as you know")
    ns.RouteData, C_TaxiMap, playerAt = real, realTaxi, nil
    M.Reset()
end)

test("what driving pays: by day, by the hour on duty, and the best hour once there's enough to go on", function()
    freshDB()
    eq(HH.Earnings(), nil, "nothing for someone who never drove")
    clock = os.time({ year = 2026, month = 12, day = 20, hour = 14, min = 0 })
    HH.Worked(3600, 0, 0)
    HH.Record({ id = "e1", partner = "A-A", role = "driver", state = "done", ended = 1, paid = 5000 })
    HH.Record({ id = "e2", partner = "B-B", role = "rider", state = "done", ended = 1, paid = 900000 })
    HH.Record({ id = "e3", partner = "C-C", role = "driver", state = "done", ended = 1, paid = 900000, test = true })
    clock = clock + 6 * 3600 -- 8 pm
    HH.Worked(1200, 9000, 1)
    local e = HH.Earnings()
    eq(e.today.gold, 14000, "your own real rides as a driver")
    eq(e.best, 14, "twenty minutes at 8 pm isn't enough to call it best")
    HH.Worked(1200, 0, 0)
    e = HH.Earnings()
    eq(e.best, 20, "forty is")
    eq(math.floor(e.hours[20]), 13500, "90s in 40 minutes")
    clock = clock + 8 * 86400
    e = HH.Earnings()
    eq(e.today.gold .. "/" .. e.week.gold .. "/" .. e.all.gold, "0/0/14000", "last week's is history")
    clock = 70000
end)

test("only someone new to Hitchhiker gets the tour", function()
    freshDB()
    eq(HH.db.settings.welcomed, false, "no saved data: new")
    HitchhikerDB = { settings = { theme = "rideshare" } }
    HH.InitDB()
    eq(HH.db.settings.welcomed, true, "played before the tour existed")
    HitchhikerDB = nil
    HH.InitDB()
    HH.InitDB()
    eq(HH.db.settings.welcomed, false, "still new at the next login, until they've seen it")
end)

test("the developer's board: trips announced between two words, at the price asked, and the speed on duty", function()
    BNGetInfo = function() return 1, "BadMessages#1130" end
    local at = os.time({ year = 2026, month = 12, day = 20, hour = 14, min = 0 })
    netLogin(at)
    local Earners = ns.Earners
    -- Wuber: price in the 7th field, trips in the 24th.
    local function wuber(who, trips, price)
        local f = { "D", "1", "Booty Bay", "1434", "500", "500", tostring(price or 6000), "", "open", "3", "4", "A",
            "2.9.12", "", "", "", "", "", "", "", "", "", "40", trips and tostring(trips) or "" }
        HH.CommHandlers.CHAT_MSG_ADDON("WUBER", table.concat(f, "~"), "CHANNEL", who, "", 0, 8, "WuberLiftA")
    end
    local function row(key, period)
        for _, r in ipairs((Earners.Board(period or "today", false))) do
            if r.key == key then
                return r
            end
        end
    end
    wuber("Lyra-Lock", 100)
    eq(row("Lyra-Lock"), nil, "the first word is only where the count starts")
    clock = clock + 600
    wuber("Lyra-Lock", 104, 9000)
    local r = row("Lyra-Lock")
    eq(r.trips .. " " .. r.gold, "4 24000", "at the price they had while they made them")
    eq(r.rate, nil, "ten minutes says nothing about an hour")
    clock = clock + 600
    wuber("Lyra-Lock", 106, 9000)
    r = row("Lyra-Lock")
    eq(r.gold .. " " .. r.rate, "42000 126000", "42s in 20 minutes")

    clock = clock + 5 * 3600
    wuber("Lyra-Lock", 116, 9000)
    r = row("Lyra-Lock")
    eq(r.gold, 132000, "what they made while you weren't listening counts...")
    eq(r.rate, 126000, "...but not toward the speed: nobody knows when")

    clock = clock + 60
    wuber("Lyra-Lock", 5000, 9000)
    eq(row("Lyra-Lock").trips, 16, "nobody does 4,884 trips in a minute")
    wuber("Lyra-Lock", 3, 9000)
    wuber("Lyra-Lock", 4, 9000)
    eq(row("Lyra-Lock").trips, 17, "a count that starts over is followed from there")
    wuber("Mum-Word")
    wuber("Mum-Word")
    eq(row("Mum-Word"), nil, "no count, nothing to say")

    -- A service that only says how many people rated someone: at least that many trips.
    ns.Elsewhere.Reset()
    _G.HitchhikerAPI.AddSource({ key = "Rated", name = "Rated", prefix = "RATED", channels = { "RatedNet" }, keep = 180,
        read = function(text)
            return { { service = "portal", portals = { [1453] = 5000, [1455] = 7000 }, rated = tonumber(text) },
                { service = "food", price = 100, rated = tonumber(text) } }
        end })
    HH.CommHandlers.CHAT_MSG_ADDON("RATED", "10", "CHANNEL", "Mog-Mage", "", 0, 8, "RatedNet")
    clock = clock + 120
    HH.CommHandlers.CHAT_MSG_ADDON("RATED", "12", "CHANNEL", "Mog-Mage", "", 0, 8, "RatedNet")
    r = row("Mog-Mage")
    eq(r.trips .. " " .. tostring(r.least), "2 true", "counted once, though they sell two things")
    eq(r.gold > 0 and r.from, "Rated")

    -- Hitchhiker's own: what riders' copies saw paid comes before the asking price.
    local function duty(trips)
        local m = { kind = "H", id = "0", services = { portal = true }, faction = "A", level = 60, ahead = 0,
            helpers = 0, portalPrice = 4000, summonPrice = 0, foodPrice = 0, cities = "ab", conjures = "00", pace = 0,
            trips = trips, at = { map = 1453, x = 0.5, y = 0.5, text = "Stormwind City" } }
        HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, P.Encode(m), "CHANNEL", "Nyla-Swift")
    end
    duty(7)
    clock = clock + 120
    duty(8)
    eq(row("Nyla-Swift").gold, 4000, "asked")
    HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, P.Encode({ kind = "V", id = "x1", who = "Nyla-Swift", role = "D",
        stars = 5, report = 0, paid = 5500 }), "CHANNEL", "Rider-One")
    clock = clock + 120
    duty(9)
    clock = clock + 120
    duty(10)
    eq(row("Nyla-Swift").gold, 4000 + 4000 + 5500, "then paid")

    -- You, exactly.
    HH.Worked(3600, 12345, 1)
    r = row(HH.state.me)
    eq(r.you and r.gold .. " " .. r.rate, "12345 12345")
    local rows, sums = Earners.Board("today", true, "Hitchhiker")
    eq(#rows .. " " .. sums.Hitchhiker.people .. " " .. sums.Wuber.trips, "2 2 17", "one service's people, all sums")
    clock = clock + 2 * 86400
    eq(row("Lyra-Lock"), nil, "not today's any more")
    eq(row("Lyra-Lock", "week").trips .. " " .. row("Lyra-Lock", "all").trips, "17 17")

    -- Nobody else's copy keeps any of it.
    BNGetInfo = function() return 1, "Someone#1234" end
    local isDev = HH.IsDev
    HH.IsDev = function() return false end
    HH.db.earners = nil
    wuber("Lyra-Lock", 10)
    duty(11)
    eq(HH.db.earners, nil, "nothing recorded on an ordinary account")
    eq(HH.Watching(), false)
    HH.IsDev, BNGetInfo, playerAt = isDev, nil, nil
    clock = 70000
end)


print(("%d tests, %d failed"):format(count, failures))
os.exit(failures == 0 and 0 or 1)
