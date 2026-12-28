-- Hitchhiker/Elsewhere.lua
-- Everyone who trades rides, portals, summons and food without Hitchhiker: people asking and advertising in public
-- chat (by hand or with any other addon), and Wuber's Warlocks.
--
--   Chat    Trade, General, Say and Yell are read for "WTB portal to SW" and "WTS summons BRM 50s". A seller shows on
--           the Ride tab where they can take you, a buyer on the Drive tab when you could serve them. Hitchhiker
--           answers nobody by itself: a button opens a whisper with the words ready, and you press Enter.
--   Asking  "Ask in chat" and "Advertise" open the chat box on Trade with your line in it, for you to send. That's how
--           the other addons' Mages and Warlocks hear of you: they all watch chat.
--   Wuber   heard two ways, the same whether or not you have Wuber yourself.
--           Asked: a hidden whisper crosses layers, a channel doesn't. While you're looking, the Warlocks we know of
--           are whispered Wuber's own question, a few at a time, the last heard first (E.Ask). One who's driving
--           answers with what they'd announce, anyone else with names of drivers they've heard. We know those we've
--           heard before (HH.db.warlocks), those we're told of, and the public list SideQuest Companion fetches, for
--           those who have it (the SideQuest_Drivers addon). A name is only a hint: nobody's listed but by their word.
--           Heard: we join the channel they announce themselves on, only to listen: nothing of ours goes there. Their
--           channel moves on to the next name when one goes bad, so we listen on two at once until one speaks, and a
--           name that stays silent makes way for the next. They speak when something changes, and else only every
--           five to nine minutes, which is why this starts at login and is kept over a /reload. Its Mages' food is
--           only on the channel. Both are booked by hidden whispers to their Wuber (Booking.lua).
--           Wuber's riders can come to you too, through the driver slot WuberAPI offers other addons (E.Bridge).
--
--   Others  another addon can add a service of its own through HitchhikerAPI.AddSource (below).
--
-- Each of these is a source (E.SOURCES) with a switch on the Settings tab, and one switch turns all of them off.
-- E.People and E.Stops join them with Hitchhiker's own people: the Ride tab, the world map and the flight map all
-- show those two lists.
--
-- None of them are Hitchhiker's drivers: they're listed apart, never rated, counted or passed on, and there's no ride
-- card for a deal made in chat. One you book through their addon gets the card.

local _, ns = ...
local HH = ns.HH
local S, R, D, L = ns.Services, ns.Rides, ns.Directory, ns.Places
local readable = HH.Readable

local E = {}
ns.Elsewhere = E

E.KEEP = { buy = 180, sell = 600 } -- seconds someone in chat stays listed after they last said so
E.MAX = 120 -- people kept
E.SILENT_FOR = 400 -- seconds a source's channel may say nothing before we try its next name
E.CHANNELS_MAX = 18 -- in this many channels already, leave the rest to you: the game allows 20
local TRADE, GENERAL = 2, 1 -- the game's numbers for its own channels, whatever they're called and wherever they sit

-- key .. service -> { key, service, side, from (the source's key), source (where, as it reads on screen), portals,
-- prices (by portal key, when they differ), to, at (where they are, in words), price, pace, busy, heard, line }
local people = {}

---------------------------------------------------------------------------
-- Sources
---------------------------------------------------------------------------

--- Where people outside Hitchhiker are heard: { key, name, setting (its switch), about, keep (seconds someone stays
-- listed), prefix, channels (names to try, in turn), hear(sender, text, now), heard, last (its messages so far and when
-- the last one came), book (how its people are asked, see API.AddSource) }.
E.SOURCES = {
    { key = "chat", name = "Public chat", setting = "chat", about = "Trade, General, Say and Yell", heard = 0 },
}

local function source(key)
    for _, src in ipairs(E.SOURCES) do
        if src.key == key then
            return src
        end
    end
    return nil
end

E.Source = source

--- Whether to listen to source `key`: its own switch, under the one for all of them.
function E.On(key)
    local src = source(key)
    return src ~= nil and HH.db.settings.elsewhere and HH.db.settings[src.setting] == true
end

--- The source whose addon messages carry `prefix`, or nil.
function E.ByPrefix(prefix)
    for _, src in ipairs(E.SOURCES) do
        if src.prefix == prefix then
            return src
        end
    end
    return nil
end

local function count(src, now)
    src.heard, src.last = src.heard + 1, now
end

--- An addon message of source `src` from `sender`.
function E.Message(src, sender, text, now)
    if sender and sender ~= HH.state.me and E.On(src.key) then
        count(src, now)
        if not HH.Shunned[sender] then
            src.hear(sender, text, now)
        end
    end
end

---------------------------------------------------------------------------
-- Reading a line of chat
---------------------------------------------------------------------------

local SERVICE = {
    port = "portal", ports = "portal", portal = "portal", portals = "portal", porting = "portal", teleport = "portal",
    summon = "summon", summons = "summon", summoning = "summon", summ = "summon", summs = "summon", sums = "summon",
    water = "food", mage = "mage", conjured = "mage",
}
local FOOD = { food = true, bread = true, foods = true }
local BUY = { wtb = true, lf = true, need = true, needing = true, buying = true, anyone = true, looking = true,
    want = true, iso = true, any = true }
local SELL = { wts = true, selling = true, sell = true, offering = true, cheap = true, pst = true, tips = true,
    tip = true, taxi = true }
-- Somebody putting a group together, not buying a trip.
local GROUP = { lfm = true, lfg = true, tank = true, healer = true, heals = true, dps = true, boost = true,
    boosts = true, guild = true, recruiting = true, resummon = true }

local function price(text)
    local g, s = text:match("(%d+%.?%d*)%s?g%f[%A]"), text:match("(%d+)%s?s%f[%A]")
    local copper = (tonumber(g) or 0) * 10000 + (tonumber(s) or 0) * 100
    return copper > 0 and copper <= HH.MAX_FARE and math.floor(copper) or nil
end

-- What players call the portal cities, by Services.lua's letters.
local CITY_WORDS = { a = { "sw", "stormwind" }, b = { "if", "ironforge" }, c = { "darn", "darnassus" },
    d = { "org", "og", "orgrimmar" }, e = { "uc", "undercity" }, f = { "tb", "thunder", "bluff" } }

local function cityWord(words, key)
    for _, word in ipairs(CITY_WORDS[key]) do
        if words:find(" " .. word .. " ", 1, true) then
            return true
        end
    end
    return false
end

--- What a line of public chat is about: { side ("buy" or "sell"), services = { portal = true, ... }, portals (the ones
-- it names), to (a place it names), price }, or nil when it's something else.
function E.Parse(text)
    local tag = text:lower():find("[wuber", 1, true) ~= nil -- "[Wuber]" or "[Wuber Eats]"
    if text:find("|Hitem:", 1, true) then
        return nil -- selling an item, whatever else it says
    end
    local plain = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):lower()
    -- Where they are, not where they go: "I'm in Stormwind City", "mage in org", "from SW to IF", "SW > IF".
    local route = (" " .. plain):gsub(" i'm [ai][tn] [^.,!?]*", " "):gsub(" from thunder bluff", " ")
        :gsub(" from [%w']+", " "):gsub(" in [%w']+", " "):gsub(" out of [%w']+", " "):gsub(" [%w']+ ?%-?> ?", " ")
    local services, buy, sell, mage, food = {}, false, tag, false, false
    for word in plain:gmatch("[%w']+") do
        if GROUP[word] or word:find("^lf%d") then
            return nil
        end
        local service = SERVICE[word]
        if service == "mage" then
            mage = true
        elseif service then
            services[service] = true
        end
        food = food or FOOD[word]
        buy, sell = buy or BUY[word], sell or SELL[word]
    end
    if food and mage then -- a Mage's food; anyone may be selling fish
        services.food = true
    end
    if services.food and sell and plain:find("+", 1, true) and not services.portal then
        for _, portal in ipairs(S.PORTALS) do -- "WTS SW / IF + conjured water": the cities are portals
            services.portal = services.portal or cityWord((" " .. route:gsub("[^%w']", " ") .. " "), portal.key) or nil
        end
    end
    if not next(services) then
        return nil
    end
    if tag then
        buy = false
    elseif buy and sell then -- "WTS ports, need anything?": whichever comes first
        local b, s = plain:find("%f[%a]wtb%f[%A]") or plain:find("%f[%a]lf%f[%A]"), plain:find("%f[%a]wts%f[%A]")
            or plain:find("selling")
        buy = not s or b ~= nil and b < s
    elseif not buy and not sell then
        buy = plain:find("?", 1, true) ~= nil -- "port to org?"
        if not buy then
            return nil
        end
    end
    local out = { side = buy and "buy" or "sell", services = services, price = price(plain), portals = {} }
    out.to = L.In(route) -- "port to UC from Org" is about UC
    -- "20s a stack" is by the stack, "up to 6 stacks for 1g" isn't.
    out.each = services.food and out.price and plain:find("stack", 1, true) ~= nil
        and not plain:find("stacks? for %d") and out.side == "sell" or nil
    if services.portal then
        local words = " " .. route:gsub("[^%w'\128-\255]", " ") .. " "
        for _, portal in ipairs(S.PORTALS) do
            local name = S.City(portal).text:lower():match("^%S+") -- as the game calls it, whatever the language
            if words:find(" " .. name .. " ", 1, true) or cityWord(words, portal.key) then
                out.portals[#out.portals + 1] = portal
            end
        end
        if not buy and #out.portals == 0 then -- "WTS ports": wherever a Mage of your side can open one
            for _, portal in ipairs(S.PORTALS) do
                out.portals[#out.portals + 1] = portal.faction == HH.Faction() and portal or nil
            end
        end
    end
    return out
end

local function stale(p, now)
    local src = source(p.from)
    return now - p.heard > (p.keep or src and src.keep or E.KEEP[p.side])
end

local function prune(now)
    local n, oldest = 0, nil
    for id, p in pairs(people) do
        if stale(p, now) and not p.sample then
            people[id] = nil
        else
            n = n + 1
            oldest = (not oldest or p.heard < people[oldest].heard) and id or oldest
        end
    end
    if n > E.MAX then
        people[oldest] = nil
    end
end

local function keep(p)
    people[p.key .. " " .. p.service] = p
    prune(p.heard)
    if not p.sample then
        HH.Fire("Heard", p)
    end
    HH.Fire("Duty")
end

E.tags = {} -- "[Some Addon]" at the head of a line in chat that sells or asks -> how many: which addons are about

--- `sender` said `text` where everyone can hear it. `where`: as it reads on screen ("Trade").
function E.Heard(sender, text, where, now)
    if not E.On("chat") or not sender or sender == HH.state.me or HH.Shunned[sender] then
        return
    end
    local said = E.Parse(text)
    if not said then
        return
    end
    count(source("chat"), now)
    local tag = text:match("^%s*[%[<{]([%a][%w ]+)[%]>}]")
    if tag then
        E.tags[HH.Clean(tag)] = (E.tags[HH.Clean(tag)] or 0) + 1
    end
    if tag and tag:lower():find("^wuber") and said.side == "sell" and E.On("Wuber") then
        E.Tagged(sender, said, now)
    end
    for service in pairs(said.services) do
        local had = people[sender .. " " .. service]
        if not had or had.from == "chat" then -- what their addon says of them is better than a line of chat
            local p = {
                key = sender, service = service, side = said.side, portals = said.portals, to = said.to,
                price = said.price, each = service == "food" and said.each or nil, heard = now, from = "chat",
                source = where, line = HH.Clean(text, 120),
            }
            keep(p)
            if said.side == "buy" and not had then
                HH.Fire("Buyer", p)
            end
        end
    end
end

---------------------------------------------------------------------------
-- Who can take you, and who's asking
---------------------------------------------------------------------------

-- Hitchhiker's own drivers and riders aren't listed twice.
local function known(key)
    if D.Knows(key) then
        return true
    end
    for _, req in pairs(HH.state and HH.state.open or {}) do
        if req.sender == key then
            return true
        end
    end
    return false
end

--- What `key`'s own addon says of their work, then Hitchhiker: rank, trips and stars, each { short (for a row), full }.
-- `service`: which of their offers. Theirs are their addon's word, ours are counted by their own copy; the stars on
-- Hitchhiker come from everyone who rode with them.
function E.Standing(key, service)
    local out = {}
    local p = people[key .. " " .. (service or "")]
    for _, any in ipairs(p and {} or S.ALL) do
        p = p or people[key .. " " .. any]
    end
    if p and p.side == "sell" then
        local unit = ({ summon = "summon", food = "delivery" })[p.service] or "trip"
        local n = p.trips or p.atLeast
        local howMany = n and n .. (p.trips and "" or "+")
        local many = n and howMany .. " " .. (howMany == "1" and unit or unit == "delivery" and "deliveries"
            or unit .. "s")
        if p.rank then
            out[1] = { p.rank .. (n and (" (%s)"):format(howMany) or ""),
                p.rank .. " on " .. p.source .. (n and ", " .. many or "") }
        elseif n then
            out[1] = { many, many .. " on " .. p.source }
        end
        if p.stars then
            out[#out + 1] = { ("%.1f stars%s"):format(p.stars, p.rated and (" (%d)"):format(p.rated) or ""),
                ("%.1f stars%s on %s"):format(p.stars, p.rated and " from " .. p.rated or "", p.source) }
        end
    end
    local trips = D.Trips(key)
    if trips then
        local rank = HH.RankOf(trips)
        out[#out + 1] = { rank .. (trips > 0 and (" (%d)"):format(trips) or ""), rank .. " on Hitchhiker, " .. trips
            .. (trips == 1 and " trip" or " trips") }
    end
    local public = HH.PublicRating(key)
    if public.stars then
        out[#out + 1] = { ("%.1f stars (%d)"):format(public.stars, public.rated) } -- in full: HH.Reputation
    end
    return out
end

--- All there is on `key`'s standing, in a line: their addon's word, Hitchhiker's, and your own rides with them. Nil
-- when there's nothing.
function E.About(key, service)
    local parts = {}
    for _, s in ipairs(E.Standing(key, service)) do
        parts[#parts + 1] = s[2]
    end
    parts[#parts + 1] = HH.Reputation(key)
    return parts[1] and table.concat(parts, ". ") or nil
end

local function list(side)
    local out, now = {}, HH.Now()
    for _, p in pairs(people) do
        if p.side == side and E.On(p.from) and not HH.Shunned[p.key] and not known(p.key) and not stale(p, now) then
            out[#out + 1] = p
        end
    end
    table.sort(out, function(a, b)
        if (a.busy or false) ~= (b.busy or false) then
            return not a.busy
        elseif (a.price or math.huge) ~= (b.price or math.huge) then
            return (a.price or math.huge) < (b.price or math.huge)
        elseif a.heard ~= b.heard then
            return a.heard > b.heard
        end
        return a.key < b.key
    end)
    return out
end

-- What `p` asks for option `o`: for its portal, for its whole order when they sell by the stack, else their price.
local function asked(p, o)
    if o and o.portal and p.prices then
        return p.prices[o.portal.key] or p.price
    elseif o and o.order and p.each and p.price then
        return p.price * R.Stacks(o.order)
    end
    return p.price
end
E.Asks = asked

--- Everyone selling option `o` of Directory.lua's D.Options (or D.Food), cheapest first: Mages with that portal,
-- Warlocks near its stop. Nobody who's busy.
function E.Sellers(o)
    local out = {}
    for _, p in ipairs(o.why == nil and list("sell") or {}) do
        if p.service == o.service and not p.busy then
            if p.service == "portal" then
                for _, portal in ipairs(p.portals) do
                    if portal == o.portal then
                        out[#out + 1] = p
                    end
                end
            elseif p.service == "summon" then
                local yards = p.to and HH.Yards(p.to, o.to)
                if yards and yards <= D.NEAR then
                    out[#out + 1] = p
                end
            else
                local src = source(p.from)
                if not (o.order and src and src.fills) or src.fills(p, o.order, UnitLevel("player")) then
                    out[#out + 1] = p
                end
            end
        end
    end
    if o.portal or o.order then
        local here = o.order and HH.Here().map
        table.sort(out, function(a, b)
            if here and (a.map == here) ~= (b.map == here) then
                return a.map == here -- a Mage in your zone before one who has to travel
            end
            local x, y = asked(a, o) or math.huge, asked(b, o) or math.huge
            return x < y or x == y and a.key < b.key
        end)
    end
    return out
end

--- The one to ask for `o`: `prefer` (a key) when they sell it, else the cheapest; and what they ask. Nil when nobody.
function E.Seller(o, prefer)
    local sellers = E.Sellers(o)
    for _, p in ipairs(sellers) do
        if p.key == prefer then
            return p, asked(p, o)
        end
    end
    return sellers[1], sellers[1] and asked(sellers[1], o)
end

--- Your request `ride` as an option E.Sellers takes.
function E.Wanted(ride)
    return { service = ride.service, to = ride.to, order = ride.order,
        portal = ride.service == "portal" and S.PortalTo(ride.to) or nil }
end

--- How many people outside Hitchhiker sell something now.
function E.Count()
    local seen, n = {}, 0
    for _, p in ipairs(list("sell")) do
        n = n + (seen[p.key] and 0 or 1)
        seen[p.key] = true
    end
    return n
end

local FIRST = { summon = 1, portal = 2, food = 3, ride = 4 }

--- Everyone who can do something for you at `from`, on Hitchhiker or not: summons, portals, food, then rides, and in
-- each the free ones first, then the cheap, then the quick. The rows of D.People, those from elsewhere with `person`
-- (and no `seconds` when nobody can say).
function E.People(from)
    local out = D.People(from)
    for _, p in ipairs(list("sell")) do
        local row = { key = p.key, service = p.service, price = p.price, busy = p.busy, pace = p.pace, person = p }
        if p.service == "portal" then
            row.portals = {}
            for _, portal in ipairs(p.portals) do
                if portal.map ~= from.map and portal.faction == HH.Faction() then
                    row.portals[#row.portals + 1] = portal
                end
            end
        elseif p.service == "summon" and p.to then
            row.to, row.seconds = p.to, D.SummonTime(p)
            row.helpers, row.ahead, row.trips = p.helpers, p.ahead, p.trips
        end
        local yards = row.to and HH.Yards(from, row.to)
        if not (row.portals and not row.portals[1]) and not (yards and yards <= S.LANDED) then
            out[#out + 1] = row
        end
    end
    table.sort(out, function(a, b)
        if a.service ~= b.service then
            return FIRST[a.service] < FIRST[b.service]
        elseif (a.busy or false) ~= (b.busy or false) then
            return not a.busy
        elseif (a.price or math.huge) ~= (b.price or math.huge) then
            return (a.price or math.huge) < (b.price or math.huge)
        elseif (a.seconds or math.huge) ~= (b.seconds or math.huge) then
            return (a.seconds or math.huge) < (b.seconds or math.huge)
        end
        return a.key < b.key
    end)
    return out
end

--- The places someone can take you from `from`, for the maps: { to, portal (the portal, for a city), people (rows of
-- E.People, the best first), services = { portal, summon }, price (the best one's), busy (everyone there is) }.
-- Warlocks near each other, or in a portal's city, are one place.
function E.Stops(from)
    local stops = {}
    local function add(to, portal, row, copper)
        local stop
        for _, s in ipairs(stops) do
            local apart = HH.Yards(s.to, to)
            if s.to.map == to.map and s.portal or apart and apart <= S.SUMMON_NEAR then
                stop = s
                break
            end
        end
        if not stop then
            stop = { to = to, people = {}, services = {}, price = copper, busy = row.busy or false }
            stops[#stops + 1] = stop
        end
        stop.portal = stop.portal or portal
        stop.services[row.service] = true
        table.insert(stop.people, { row = row, price = copper, portal = portal })
    end
    local rows = E.People(from)
    for _, row in ipairs(rows) do -- cities first, so a Warlock in one joins it
        for _, portal in ipairs(row.portals or {}) do
            add(S.City(portal), portal, row, row.person and asked(row.person, { portal = portal }) or row.price)
        end
    end
    for _, row in ipairs(rows) do
        if row.service == "summon" and row.to then
            add(row.to, nil, row, row.price)
        end
    end
    for _, stop in ipairs(stops) do
        table.sort(stop.people, function(a, b)
            if (a.row.busy or false) ~= (b.row.busy or false) then
                return not a.row.busy
            elseif (a.price or math.huge) ~= (b.price or math.huge) then
                return (a.price or math.huge) < (b.price or math.huge)
            end
            return a.row.key < b.row.key
        end)
        stop.price, stop.busy = stop.people[1].price, stop.people[1].row.busy or false
    end
    return stops
end

-- The continent `map` is on: its map and name.
local function continentOf(map)
    for _ = 1, 10 do
        local info = map and C_Map.GetMapInfo(map)
        if not info then
            return nil
        elseif readable(info.mapType) == 2 then
            return map, HH.Clean(info.name)
        end
        map = readable(info.parentMapID)
    end
    return nil
end

E.Continent = continentOf

--- E.Stops for a list to read: { { map, name (the continent's), n (people), cities, towns } }, yours first. Capitals
-- and other places apart, each by zone and then by name; a stop has its `zone` and whether you `like` someone there.
-- `service` narrows it to one.
function E.Atlas(from, service)
    local out, byMap, home = {}, {}, continentOf(from.map)
    for _, stop in ipairs(E.Stops(from)) do
        local map, name = continentOf(stop.to.map)
        if map and (not service or stop.services[service]) then
            local c = byMap[map]
            if not c then
                c = { map = map, name = name, n = 0, cities = {}, towns = {} }
                byMap[map], out[#out + 1] = c, c
            end
            stop.zone = HH.MapName(stop.to.map) or ""
            for _, p in ipairs(stop.people) do
                c.n, stop.like = c.n + 1, stop.like or HH.Likes(p.row.key)
            end
            table.insert(stop.portal and c.cities or S.PortalTo(stop.to) and c.cities or c.towns, stop)
        end
    end
    local function byZone(a, b)
        if a.zone ~= b.zone then
            return a.zone < b.zone
        end
        return a.to.text < b.to.text
    end
    for _, c in ipairs(out) do
        table.sort(c.cities, byZone)
        table.sort(c.towns, byZone)
    end
    table.sort(out, function(a, b)
        if (a.map == home) ~= (b.map == home) then
            return a.map == home
        end
        return a.name < b.name
    end)
    return out
end

--- Whether `key` is one of your favourites, and making them one or not.
function HH.Likes(key)
    return HH.db.favourites ~= nil and HH.db.favourites[key] == true
end

function HH.Like(key, on)
    HH.db.favourites = HH.db.favourites or {}
    HH.db.favourites[key] = on and true or nil
    HH.Fire("Duty")
end

--- Those asking for something you offer and could do, newest first.
function E.Buyers()
    local out = {}
    for _, p in ipairs(list("buy")) do
        local can = S.Offers(p.service)
        if can and p.service == "portal" then
            can = #p.portals == 0 -- they didn't say where: worth asking
            for _, portal in ipairs(p.portals) do
                can = can or S.Knows(portal.spell)
            end
        elseif can and p.service == "summon" then
            local yards = p.to and HH.Yards(nil, p.to)
            can = p.to == nil or yards ~= nil and yards <= D.NEAR
        end
        if can then
            out[#out + 1] = p
        end
    end
    table.sort(out, function(a, b)
        return a.heard > b.heard
    end)
    return out
end

---------------------------------------------------------------------------
-- Talking to them: words in the chat box, for you to send
---------------------------------------------------------------------------

--- Opens a whisper to `key` with `text` typed in. You press Enter.
function E.Whisper(key, text)
    if HH.IsSample(key) then
        HH.Print("A made-up sample player: nobody to whisper. It would say: " .. text)
    else
        ChatFrameUtil.SendTellWithMessage(key, text)
    end
end

-- Portal Forever, PortalShop and their like answer lines in chat and whispers by themselves. These words are the ones
-- they and people both read right: short, stacks as numbers, and no city beside food, which they take for a portal's.

-- The zone you're in, for someone who has to find you.
local function zoneOf(place)
    return place.text:match("([^,]+)$"):gsub("^%s+", "")
end

-- "2 stacks mage water, 1 food"
local function stacks(order)
    local parts = {}
    for _, kind in ipairs(S.KINDS) do
        local n, name = order[kind], kind == "bread" and "food" or kind
        if n > 0 then
            parts[#parts + 1] = (n .. (parts[1] and " " or n == 1 and " stack mage " or " stacks mage ")) .. name
        end
    end
    return table.concat(parts, ", ")
end

-- " Trade District.", or nothing when all you could say is a city's name.
local function spot(place)
    local name = HH.ShortName(place)
    for _, portal in ipairs(S.PORTALS) do
        if name == S.City(portal).text then
            return ""
        end
    end
    return " " .. name .. "."
end

--- The whisper that asks `p`, who sells `o` (an option, or D.Food's), for it at `fare` from where you stand.
function E.AskText(p, o, fare)
    if o.service == "summon" then -- Wuber's driver mode knows exactly these words; people read them fine
        return ("WTB summon to %s for %s"):format(HH.ShortName(p.to or o.to), HH.Money(fare))
    elseif o.service == "food" then
        return ("WTB %s, %s, lvl%d.%s"):format(stacks(o.order), HH.Money(fare), UnitLevel("player"), spot(HH.Here()))
    end
    return ("WTB portal to %s, %s. I'm in %s."):format(HH.ShortName(o.to), HH.Money(fare), zoneOf(HH.Here()))
end

--- The whisper that offers buyer `p` what they asked for.
function E.OfferText(p)
    local settings = HH.db.settings
    if p.service == "summon" then
        return ("Hi! I can summon you to %s for %s. Want it?"):format(HH.ShortName(HH.Here()),
            HH.Money(math.max(settings.summonPrice, R.CAST_FARE)))
    elseif p.service == "food" then
        return ("Hi! I can bring you conjured food and water, %s a stack. How much, and where are you?"):format(
            HH.Money(math.max(settings.foodPrice, R.STACK_FARE)))
    end
    local asks = HH.Money(math.max(settings.portalPrice, R.CAST_FARE))
    for _, portal in ipairs(p.portals) do
        if S.Knows(portal.spell) then
            return ("Hi! I can open a portal to %s for %s. Where are you?"):format(HH.ShortName(S.City(portal)), asks)
        end
    end
    return ("Hi! I sell portals for %s. Where to, and where are you?"):format(asks)
end

--- The line that asks everyone in chat for your request `ride`.
function E.WantLine(ride)
    if ride.service == "food" then
        return ("WTB %s, %s.%s"):format(stacks(ride.order), HH.Money(ride.fare), spot(ride.from))
    end
    local from = ride.service == "ride" and " I'm at " .. ride.from.text .. "."
        or ride.service == "portal" and " I'm in " .. zoneOf(ride.from) .. "." or ""
    local what = ({ ride = "a ride", portal = "portal", summon = "summon" })[ride.service]
    return ("WTB %s %s, %s.%s"):format(what, S.For(ride), HH.Money(ride.fare), from)
end

--- The line that advertises what you offer, or nil when you offer nothing people buy in chat.
function E.Advert()
    local settings, parts = HH.db.settings, {}
    if S.Offers("portal") then
        local cities = {}
        for _, portal in ipairs(S.PORTALS) do
            if S.Knows(portal.spell) then
                cities[#cities + 1] = HH.ShortName(S.City(portal))
            end
        end
        parts[#parts + 1] = ("portals to %s %s"):format(table.concat(cities, ", "),
            HH.Money(math.max(settings.portalPrice, R.CAST_FARE)))
    end
    if S.Offers("summon") then
        parts[#parts + 1] = ("summons to %s %s"):format(HH.ShortName(HH.Here()),
            HH.Money(math.max(settings.summonPrice, R.CAST_FARE)))
    end
    if S.Offers("food") then
        parts[#parts + 1] = ("mage food and water %s a stack"):format(
            HH.Money(math.max(settings.foodPrice, R.STACK_FARE)))
    end
    if #parts == 0 then
        return nil
    end
    return "WTS " .. table.concat(parts, "; ") .. ". Whisper me, or ask on Hitchhiker."
end

-- The number of the game's own channel `kind` (TRADE or GENERAL) for you, or nil when you're not in it.
local function channelNumber(kind)
    local found = { pcall(GetChannelList) }
    for i = 2, #found, 3 do
        local n = readable(found[i])
        local ok, info = pcall(C_ChatInfo.GetChannelInfoFromIdentifier, tostring(n))
        if n and ok and info and readable(info.zoneChannelID) == kind then
            return n
        end
    end
    return nil
end

--- Opens the chat box on Trade (General where there's none, Say as a last resort) with `line` in it. You press Enter.
function E.Post(line)
    local n = channelNumber(TRADE) or channelNumber(GENERAL)
    ChatFrameUtil.OpenChat((n and "/" .. n or "/s") .. " " .. line)
end

---------------------------------------------------------------------------
-- Wuber's Warlocks
---------------------------------------------------------------------------

--- Wuber's public API, when Wuber is installed: only for its riders to come to you (E.Bridge).
function E.API()
    local api = _G.WuberAPI
    return type(api) == "table" and type(api.SetDriver) == "function" and api or nil
end

local EATS_KEEP = 200 -- its Mages speak every minute
local WUBER_KEEP = 660 -- its people may go nine minutes between two words
-- What Wuber calls a Warlock after so many summons its riders confirmed, and an Eats Mage by the rank they announce (0
-- to 6) with the deliveries it takes: the titles its players know each other by.
local WUBER_RANKS = { { 0, "Learner" }, { 10, "Cabbie" }, { 50, "Black Cab" }, { 250, "Chauffeur" },
    { 1000, "Has The Knowledge" }, { 2000, "Been Busy, Mate?" }, { 3000, "2 Mins Away" }, { 4000, "Free Mints" },
    { 5000, "Knows a Shortcut" }, { 10000, "Card Machine's Broken" }, { 20000, "High Mileage" },
    { 30000, "Epic Wuber Driver" }, { 40000, "The Dispatcher" }, { 50000, "Lord of the Rift" },
    { 75000, "Cosmic Cabbie" }, { 99999, "Literally Uber" } }
local EATS_RANKS = { [0] = { 0, "Unpaid Intern" }, { 1, "Water Boy" }, { 5, "Crumb Courier" }, { 15, "Muffin Mule" },
    { 30, "Senior Water Boy" }, { 60, "Assistant to the Regional Baker" }, { 120, "Employee of the Month (Unpaid)" } }
local WUBER_WORDS = { "Ride", "Lift", "Road", "Trip" } -- "Wuber" .. word .. faction: the names its copies move along

local function warlock(key, d, now)
    local to = d.map and { map = d.map, x = d.x or 0.5, y = d.y or 0.5, text = HH.Clean(d.dest) } or L.In(d.dest or "")
    if not key or key == HH.state.me or not to or to.text == "" then
        return
    end
    if d.state ~= "open" and d.state ~= "busy" then
        people[key .. " summon"] = nil
        return
    end
    local rank
    for _, r in ipairs(d.trips and WUBER_RANKS or {}) do
        rank = d.trips >= r[1] and r[2] or rank
    end
    keep({ key = key, service = "summon", side = "sell", portals = {}, to = to, price = d.price, pace = d.pace,
        rank = rank,
        busy = d.state == "busy", heard = now, from = "Wuber", source = "Wuber", wire = d.dest,
        helpers = d.team and math.max(0, d.team - 1) or nil, ahead = d.ahead, trips = d.trips })
end

local function copper(v)
    v = tonumber(v)
    return v and v > 0 and v <= HH.MAX_FARE and v or nil
end

local QUESTION = "Q~1~0" -- "are you driving?"; 0: we may not hear you on the channel, so whisper the answer
local ASK_ROUND = 4 -- Warlocks asked at once (every Comm.lua TICK, while you're looking)
local ASK_AGAIN = 300 -- seconds before the same one is asked again...
local AWAY_FOR = 1800 -- ...and one the game says isn't on
local ANSWER_FOR = 60 -- seconds after we ask someone that the names they send count
local KNOWN_FOR, KNOWN_MAX = 14 * 86400, 150 -- how long, and how many, we remember for the next time
local LISTED_FOR = 2 * 86400 -- seconds since a Warlock on the Companion's list was last seen driving
local NAMED_STALE = 30 -- a name passed on as seen this many minutes ago has usually logged off

local lastAsked = {} -- key -> { at (when we last asked), again (when we may next) }
local named = {} -- key -> when someone we asked named them

-- Those of your faction heard driving before: key -> when. The other faction's can't be whispered.
local function warlocks()
    local all = HH.db.warlocks
    if type(all) ~= "table" then
        all = {}
        HH.db.warlocks = all
    end
    local mine = HH.Faction()
    all[mine] = all[mine] or {}
    return all[mine]
end

-- This server's number, as in every player's GUID: what SideQuest Companion picks its lists by.
local function server()
    local guid = readable(UnitGUID("player"))
    return tonumber(type(guid) == "string" and guid:match("^Player%-(%d+)%-") or nil)
end

--- The Warlocks to ask now: at most ASK_ROUND, the last known to be driving first. They count as asked.
function E.Ask(now)
    local at = {}
    local function add(key, when)
        if key and key ~= HH.state.me and (at[key] or 0) < when then
            at[key] = when
        end
    end
    for key, when in pairs(warlocks()) do
        add(key, when)
    end
    for key, when in pairs(named) do
        add(key, when)
    end
    local data = _G.SideQuestDrivers
    local lists = type(data) == "table" and type(data.servers) == "table" and data.servers[server() or 0]
    local names = type(lists) == "table" and lists[HH.Faction()]
    for name, when in pairs(type(names) == "table" and names or {}) do
        if type(name) == "string" and type(when) == "number" and now - when < LISTED_FOR then
            add(HH.Key(name), math.min(when, now))
        end
    end
    local keys = {}
    for key in pairs(at) do
        local listed = people[key .. " summon"]
        if not HH.Shunned[key] and not (lastAsked[key] and now < lastAsked[key].again)
            and not (listed and listed.from == "Wuber" and now - listed.heard < ASK_AGAIN) then
            keys[#keys + 1] = key
        end
    end
    table.sort(keys, function(a, b)
        return at[a] > at[b] or at[a] == at[b] and a < b
    end)
    for i = #keys, 1, -1 do
        if i > ASK_ROUND then
            keys[i] = nil
        else
            lastAsked[keys[i]] = { at = now, again = now + ASK_AGAIN }
        end
    end
    return keys
end

--- Wuber's own advert in chat, from `sender`: their addon takes a booking, so nobody has to whisper. A Warlock is asked
-- for the rest like any other. A Mage only says it on the channel: until then they carry some, who knows where.
function E.Tagged(sender, said, now)
    if said.services.summon then
        named[sender] = now
    end
    local had = people[sender .. " food"]
    if said.services.food and said.price and not (had and had.from == "Wuber") then
        keep({ key = sender, service = "food", side = "sell", portals = {}, price = said.price, heard = now,
            have = { water = "r", bread = "r" }, from = "Wuber", source = "Wuber" })
    end
end

--- The game says `key` isn't on.
function E.Gone(key, now)
    if lastAsked[key] then
        lastAsked[key].again = now + AWAY_FOR
    end
end

-- Names of drivers `sender` has heard ("Name Surname", or "Name Surname:12", minutes ago), if we asked them.
local function heardNames(sender, f, now)
    if not (lastAsked[sender] and now - lastAsked[sender].at < ANSWER_FOR) then
        return
    end
    for i = 3, math.min(#f, 10) do
        local name, ago = f[i]:match("^(.-):?(%d*)$")
        local key = name ~= "" and HH.Key(name)
        if key and (tonumber(ago) or 0) < NAMED_STALE then
            named[key] = now
        end
    end
end

-- A message with Wuber's prefix: fields joined with "~". A Warlock's announcement (D) has the kind and version, then
-- place, map, x and y in thousandths, copper, a title, a state, team (them and their helpers), seats, faction, and
-- further on riders waiting (15, or 30 while open), the seconds their summons usually take (23) and how many they've
-- done (24); X is them leaving, K names of drivers they've heard, in answer to us. A Mage's (E) has kind, version,
-- "e1", delivering or not, faction, water and food carried ("r": some), copper for an order, the zone's map, a title,
-- and the best ranks they make ("77").
local function heardWuber(sender, text, now)
    local f = {}
    for field in (text .. "~"):gmatch("(.-)~") do
        f[#f + 1] = field
    end
    if f[1] == "E" and f[3] == "e1" and (f[4] == "0" or f[4] == "1") and f[5] == HH.Faction() then
        local ranks = f[11] and f[11]:match("^[0-7][0-7]$")
        if f[4] == "0" or f[6] == "0" and f[7] == "0" and (ranks or "00") == "00" then
            people[sender .. " food"] = nil
            HH.Fire("Duty")
        else
            local rank = EATS_RANKS[tonumber(f[10]) or -1]
            keep({ key = sender, service = "food", side = "sell", portals = {}, price = copper(f[8]), heard = now,
                rank = rank and rank[2], atLeast = rank and rank[1] > 0 and rank[1] or nil,
                at = HH.MapName(tonumber(f[9])), map = tonumber(f[9]), ranks = ranks,
                have = { water = f[6], bread = f[7] }, keep = EATS_KEEP, from = "Wuber", source = "Wuber" })
        end
    elseif f[1] == "K" then
        heardNames(sender, f, now)
    elseif f[1] == "X" then
        people[sender .. " summon"] = nil
        HH.Fire("Duty")
    elseif f[1] == "D" and (f[12] == HH.Faction() or f[12] == "") then
        local map, x, y = tonumber(f[4]), tonumber(f[5]), tonumber(f[6])
        local pace = tonumber(f[23])
        warlocks()[sender] = now
        warlock(sender, {
            dest = f[3], map = map and map > 0 and map or nil, x = x and x / 1000, y = y and y / 1000,
            price = copper(f[7]), state = f[9], pace = pace and pace >= 20 and pace <= 900 and pace or nil,
            team = tonumber(f[10]), ahead = tonumber(f[15]) or tonumber(f[30]), trips = tonumber(f[24]),
        }, now)
    end
end

-- Booking a Warlock, in hidden whispers: we ask (R: our ID for it, the place as they announced it, copper, and that we
-- have no Wuber history), they say yes (A: ID, copper) or no (N: ID, a reason), our place in their line (P: ID, 1 for
-- next) and how it's going (S: ID, a stage, whom to pay). C calls it off.
local WUBER_NO = { busy = "they're busy", full = "their line is full", closed = "they've stopped",
    price = "their price just changed", hold = "they can't invite right now", helper = "you're one of their helpers",
    crew = "you're in their crew" }
local WUBER_STAGE = { invited = "arrived", summoning = "casting", portal = "riding", waiting = "riding",
    arrived = "dropped", failed = "stopped", paid = "paid", done = "done", gift = "gift", crew = "gift" }

-- Ordering from one of its Mages ("Wuber Eats") is all kind O with a letter: we order (o: our ID, your zone, items and
-- stacks, your level, whether you rest at an inn), they accept (a) or don't (d, a reason), each tells the other where
-- they are until it's handed over (w ours, m theirs with a stage, places in thousandths), g is "I got it" and x "never
-- mind".
local EATS_NO = { b = "they're busy", f = "their line is full", n = "no answer", s = "they're out of stock" }
local EATS_OFF = { o = "they stopped delivering", r = "they couldn't reach you", h = "they handed the order back",
    t = "it took too long" }
local EATS_WORD = { water = "w", bread = "f" } -- for "whatever you carry"

-- What to order from `p` for `order` at `level`: "8079x2,22895x1", the best you can use and they can make (one rank
-- under will do), or whatever they carry when they don't say what they make. Nil when they can't fill it.
local function eatsRows(p, order, level)
    local rows = {}
    for i, kind in ipairs(S.KINDS) do
        local n = order[kind]
        if n > 0 then
            local makes, best = tonumber(p.ranks and p.ranks:sub(i, i)) or 0, S.Rank(kind, level)
            local have = p.have and p.have[kind]
            if makes >= math.max(1, best - 1) then
                rows[#rows + 1] = S.CONJURE[kind][math.min(makes, best)].item .. "x" .. n
            elseif makes == 0 and (have == "r" or (tonumber(have) or 0) >= n * S.STACK) then
                rows[#rows + 1] = EATS_WORD[kind] .. "x" .. n
            else
                return nil
            end
        end
    end
    return table.concat(rows, ",")
end

local function eats(letter, o, ...)
    return table.concat({ "O", "1", letter, "e1", o.id, ... }, "~")
end

local function thousandths(v)
    return tostring(math.floor(v * 1000 + 0.5))
end

local function resting()
    return readable(IsResting()) == true and "1" or "0"
end

local function eatsReply(text, o)
    local f = {}
    for field in (text .. "~"):gmatch("(.-)~") do
        f[#f + 1] = field
    end
    if f[1] ~= "O" or f[4] ~= "e1" or f[5] ~= o.id then
        return nil
    elseif f[3] == "a" then
        return "accepted"
    elseif f[3] == "d" then
        return "declined", EATS_NO[f[6]]
    elseif f[3] == "x" then
        return "declined", EATS_OFF[f[6]]
    elseif f[3] == "m" then
        local map, x, y = tonumber(f[7]), tonumber(f[8]), tonumber(f[9])
        return "at", map and x and y and { map = map, x = x / 1000, y = y / 1000 } or nil, f[6] == "h"
    end
    return nil
end

local function wuberReply(text, o)
    if o.service == "food" then
        return eatsReply(text, o)
    end
    local kind, id, a, b = text:match("^(%u)~%d+~(%a+)~?([^~]*)~?([^~]*)") -- b: seconds, for A and P
    if id ~= o.id then
        return nil
    elseif kind == "A" then
        return "accepted", tonumber(a), tonumber(b)
    elseif kind == "N" then
        return "declined", WUBER_NO[a]
    elseif kind == "P" and tonumber(a) then
        return "place", math.floor(tonumber(a)) - 1, tonumber(b)
    elseif kind == "S" and WUBER_STAGE[a] then
        return "stage", WUBER_STAGE[a], b ~= "" and WUBER_STAGE[a] ~= "gift" and b or nil
    end
    return nil
end

table.insert(E.SOURCES, {
    book = {
        -- Its Mages answer by hand, and take four orders in ten minutes from one player.
        services = { summon = true, food = { wait = 45, most = 4 } },
        wait = 40, again = 8, reply = wuberReply,
        quiet = { summon = 150 }, -- a rider in their line is told their place every minute
        request = function(o)
            if o.service == "food" then
                local rows = eatsRows(o.seller, o.order, o.level)
                return rows and eats("o", o, o.map, rows, math.min(o.level, 99), resting())
            end
            return ("R~1~%s~%s~%d~0"):format(o.id, o.to, o.price)
        end,
        cancel = function(o, late)
            return o.service == "food" and eats("x", o, late and "t" or "c") or "C~1~" .. o.id
        end,
        position = function(o, place, last)
            return o.service == "food" and eats("w", o, place.map, thousandths(place.x), thousandths(place.y),
                last and "1" or "", resting()) or nil
        end,
        received = function(o)
            return o.service == "food" and eats("g", o) or nil
        end,
    },
    fills = eatsRows,
    key = "Wuber", name = "Wuber", setting = "wuber", about = "Warlocks and Mages", keep = WUBER_KEEP, heard = 0,
    prefix = "WUBER", hear = heardWuber, question = QUESTION,
    channels = function()
        local names = {}
        for i, word in ipairs(HH.Faction() ~= "N" and WUBER_WORDS or {}) do
            names[i] = "Wuber" .. word .. HH.Faction()
        end
        return names
    end,
})

--- The channel names to listen on for `src`, the one its people were last heard on first. Empty when it has none or
-- it's off.
function E.Channels(src)
    local names = src.channels and E.On(src.key) and src.channels() or {}
    local last = HH.db.heardOn and HH.db.heardOn[src.key]
    for i, name in ipairs(names) do
        if name == last then
            table.insert(names, 1, table.remove(names, i))
            break
        end
    end
    return names
end

---------------------------------------------------------------------------
-- Services other addons add
---------------------------------------------------------------------------

local function offers(src, sender, said, now)
    for service in pairs(S.WHO) do -- what they say now is all they offer
        local had = people[sender .. " " .. service]
        if had and had.from == src.key then
            people[sender .. " " .. service] = nil
        end
    end
    for _, o in ipairs(said) do
        local p = { key = sender, service = o.service, side = "sell", portals = {}, price = copper(o.price),
            busy = o.busy == true, pace = tonumber(o.pace), at = o.at and HH.Clean(o.at) or nil,
            line = o.note and o.note ~= "" and HH.Clean(o.note, 120) or nil, heard = now, from = src.key,
            rank = o.rank and HH.Clean(o.rank, 40) or nil, trips = tonumber(o.trips), rated = tonumber(o.rated),
            stars = tonumber(o.stars) and math.max(0, math.min(5, tonumber(o.stars))) or nil,
            source = src.name }
        for _, portal in ipairs(S.PORTALS) do
            local fare = o.portals and o.portals[portal.map]
            if fare then
                p.portals[#p.portals + 1], p.prices = portal, p.prices or {}
                p.prices[portal.key] = copper(fare) or 0
                p.price = math.min(p.price or math.huge, p.prices[portal.key])
            end
        end
        p.to = o.service == "summon" and (type(o.to) == "table" and o.to or L.In(tostring(o.to or ""))) or nil
        if S.WHO[o.service] and (o.service ~= "portal" or p.portals[1]) and (o.service ~= "summon" or p.to) then
            keep(p)
        end
    end
    HH.Fire("Duty")
end

--- For other addons, once Hitchhiker has loaded: HitchhikerAPI.AddSource(def) lists the people your service announces.
--   key, name   a short name for the settings, and what players call it
--   about       a few words on who it lists
--   prefix      its addon message prefix; channels: the names of the channels it uses, tried in turn
--   keep        seconds someone stays listed after their last message (default 180)
--   read(text)  what a message offers: nil when it's something else, or a list of { service ("portal", "summon" or
--               "food"), price (copper), portals = { [city's map ID] = copper }, to (a summon's place), at, note,
--               busy, and what your addon says of them: rank (its title), trips, stars (0 to 5), rated (by how
--               many) }.
--               An empty list: they've stopped.
--   book        optional: how your people are booked, in hidden whispers with your prefix. Without it players get an
--               ordinary whisper with the words ready.
--                 services     the ones that can be: { portal = true }
--                 request(o)   the message that asks: o = { id (6 letters), service, price (copper), faction ("A" or
--                              "H"), map (a portal's city, or your zone for food), to (a summon's place, in words),
--                              order ({ water, bread } in stacks), level }
--                 reply(text, o)   what an answer means: "accepted" and the price in copper (or nil: as asked)
--                              and seconds until it's your turn (or nil), "declined" and why, "place", how many are
--                              before you and seconds, "stage" and one of "arrived",
--                              "casting", "stopped", "riding" (open), "dropped", "paid", "done" or "gift", "at" and
--                              their { map, x, y } and whether they're with you. Nil: not about this one
--                 cancel(o, late)  optional: the message that calls it off (`late`: they never answered)
--                 position(o, place, last)  optional: the one that says where you are, sent while they're on their way
--                 received(o)  optional: the one that says you have it
--                 quiet        optional, { [service] = seconds }: this long without a word after their yes means
--                              they're gone, for a service that keeps the rider posted
--                 wait, again  seconds until we give up (40), and until we ask once more (never)
-- Hitchhiker joins the channel to listen and sends nothing there. True when it was added.
local API = { version = 1 }
_G.HitchhikerAPI = API

function API.AddSource(def)
    if type(def) ~= "table" or type(def.key) ~= "string" or type(def.prefix) ~= "string"
        or type(def.read) ~= "function" or source(def.key) or E.ByPrefix(def.prefix) then
        return false
    end
    local src = { key = def.key, name = def.name or def.key, setting = "from" .. def.key, about = def.about,
        keep = def.keep or 180, prefix = def.prefix, heard = 0,
        book = type(def.book) == "table" and type(def.book.services) == "table" and type(def.book.request) == "function"
            and type(def.book.reply) == "function" and def.book or nil }
    function src.channels()
        return { unpack(def.channels or {}) } -- a copy: E.Channels puts them in order
    end
    function src.hear(sender, text, now)
        local ok, said = pcall(def.read, text)
        if ok and type(said) == "table" then
            offers(src, sender, said, now)
        end
    end
    if HH.db.settings[src.setting] == nil then
        HH.db.settings[src.setting] = true
    end
    table.insert(E.SOURCES, src)
    return true
end

---------------------------------------------------------------------------
-- Wuber's riders, through the driver slot its API offers
---------------------------------------------------------------------------

E.riders = {} -- key -> Wuber's own record of that rider's request

--- Offer yourself to Wuber's riders while you're on duty for summons, or stop: with the setting on, Wuber (installed)
-- shows you to them as one of its drivers and hands their requests over.
function E.Bridge()
    local api = E.API()
    if not api or type(api.SetDriver) ~= "function" then
        return
    end
    local on = E.On("Wuber") and HH.db.settings.wuberRiders and HH.db.settings.driving and S.Offers("summon")
    if on == E.bridged then
        return
    end
    E.bridged = on
    pcall(api.SetDriver, on and {
        name = "Hitchhiker",
        beacon = function()
            local here = HH.Here()
            return {
                dest = HH.ShortName(here), mapID = here.map, x = here.x, y = here.y, service = "Hitchhiker",
                price = math.max(HH.db.settings.summonPrice, 5000), -- 50s: the least Wuber lists
                state = R.Room(HH.state) and "open" or "busy", team = 1 + math.min(S.Helpers(), S.HELPERS),
                queue = #HH.state.line,
            }
        end,
        onRequest = function(r)
            local key = type(r) == "table" and HH.Key(r.buyer or r.name)
            local here = HH.Here()
            if key and here.map then
                E.riders[key] = r
                HH.Inject(key, {
                    kind = "R", id = r.id, service = "summon", fare = tonumber(r.price) or 0, faction = HH.Faction(),
                    level = 0, from = { text = "Asked on Wuber" }, to = here,
                }, "CHANNEL")
            end
        end,
        onCancel = function(id, buyer)
            local key = HH.Key(buyer)
            if key and E.riders[key] then
                HH.Inject(key, { kind = "G", id = id, reason = "cancelled" }, "CHANNEL")
                HH.Inject(key, { kind = "X", id = id, reason = "rider" }, "WHISPER")
                E.riders[key] = nil
            end
        end,
        onRating = function() end,
    } or nil)
end

-- Calls WuberAPI[name] about rider `r`: another addon's code, so nothing it does stops ours.
local function tell(name, r, ...)
    local api = E.API()
    if api and type(api[name]) == "function" then
        pcall(api[name], r.id, r.buyer, ...)
    end
end

--- Says to a rider of Wuber's what our message `m` says, the way Wuber says it. True when `key` is one.
function E.ToWuber(key, m)
    local r = E.riders[key]
    if not r or r.id ~= m.id then
        return false
    end
    if m.kind == "O" then
        tell("Accept", r, 10, r.price)
        HH.Inject(key, { kind = "A", id = r.id, fare = tonumber(r.price) or 0 }, "WHISPER") -- asking us was their yes
    elseif m.kind == "P" then
        tell("Queue", r, m.ahead + 1, m.ahead * (HH.Pace() or 60))
    elseif m.kind == "S" then
        tell("Status", r, ({ arrived = "invited", riding = "portal", dropped = "arrived" })[m.state])
    elseif m.kind == "C" and m.seconds > 0 then
        tell("Status", r, "summoning")
    elseif m.kind == "X" then
        tell("Decline", r, "busy")
        E.riders[key] = nil
    end
    return true
end

HH.On("Ride", function(name, ride, seat)
    local r = seat == HH.state and name == "ended" and E.riders[ride.partner or ""]
    if r and r.id == ride.id then
        if ride.state == "done" then
            tell("Status", r, "done")
        end
        E.riders[ride.partner] = nil
    end
end)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

--- Forget those gone quiet (Comm.lua's ticker), and see whether Wuber's riders may come.
function E.Tick(now)
    prune(now)
    E.Bridge()
end

-- Remember this server, so SideQuest Companion fetches its lists, and forget Warlocks not heard for long (at login).
local function tidy(now)
    HH.db.servers = type(HH.db.servers) == "table" and HH.db.servers or {}
    local id = server()
    if id then
        HH.db.servers[id] = true
    end
    local before, keys = warlocks(), {}
    for key, at in pairs(before) do
        if now - at > KNOWN_FOR then
            before[key] = nil
        else
            keys[#keys + 1] = key
        end
    end
    table.sort(keys, function(a, b)
        return before[a] > before[b]
    end)
    for i = KNOWN_MAX + 1, #keys do
        before[keys[i]] = nil
    end
end

--- Keeps who's been heard over a /reload (HH.db.heardPeople): their next word can be minutes away.
function E.Save(now)
    local kept = {}
    for _, p in pairs(people) do
        if not p.sample and not stale(p, now) then
            local copy, portals = {}, {}
            for k, v in pairs(p) do
                copy[k] = v
            end
            for i, portal in ipairs(p.portals) do
                portals[i] = portal.key
            end
            copy.portals = portals
            kept[#kept + 1] = copy
        end
    end
    HH.db.heardPeople = { faction = HH.Faction(), list = kept }
end

--- Takes them back at login, those still fresh and of your faction.
function E.Load(now)
    tidy(now)
    local kept = HH.db.heardPeople
    HH.db.heardPeople = nil
    for _, p in ipairs(type(kept) == "table" and kept.faction == HH.Faction() and kept.list or {}) do
        local portals = {}
        for _, key in ipairs(p.portals) do
            for _, portal in ipairs(S.PORTALS) do
                portals[#portals + 1] = portal.key == key and portal or nil
            end
        end
        p.portals = portals
        if p.key ~= HH.state.me and source(p.from) and not stale(p, now) then
            people[p.key .. " " .. p.service] = p
        end
    end
end

--- Whether source `key` lists anyone now.
function E.Lists(key)
    for _, p in pairs(people) do
        if p.from == key and p.side == "sell" and E.On(key) and not stale(p, HH.Now()) then
            return true
        end
    end
    return false
end

--- Developer mode's sample data: `p` as if heard just now.
function E.Sample(p)
    p.sample, p.portals = true, p.portals or {}
    keep(p)
end

-- Other addons that move or feed people, by what they say of themselves.
local ABOUT = { "portal", "summon", "conjur", "mage food", "teleport", "taxi" }

local function installed()
    local out, api = {}, C_AddOns
    for i = 1, api and api.GetNumAddOns() or 0 do
        local name, title, notes = api.GetAddOnInfo(i)
        local text = ((title or "") .. " " .. (notes or "")):lower()
        for _, word in ipairs(ABOUT) do
            if name ~= "Hitchhiker" and text:find(word, 1, true) then
                out[#out + 1] = ("%s %s (%s)"):format(name, api.GetAddOnMetadata(name, "Version") or "",
                    api.IsAddOnLoaded(name) and "loaded" or "not loaded")
                break
            end
        end
    end
    return out
end

--- The Debug tab's page on every source: what's on, where we listen, what came in, and who it lists. `listening(key)`:
-- the channel we're in for it.
function E.Report(now, listening)
    local lines, own = {}, D.Counts()
    local function add(...)
        lines[#lines + 1] = select("#", ...) > 1 and string.format(...) or ...
    end
    add("Hitchhiker: %d on duty (%d rides, %d portals, %d summons, %d food)", own.all, own.ride, own.portal, own.summon,
        own.food)
    for _, src in ipairs(E.SOURCES) do
        local sell, buy, by = 0, 0, {}
        for _, p in pairs(people) do
            if p.from == src.key and not stale(p, now) then
                sell, buy = sell + (p.side == "sell" and 1 or 0), buy + (p.side == "buy" and 1 or 0)
                by[p.service] = (by[p.service] or 0) + 1
            end
        end
        local parts = {}
        for _, service in ipairs(S.ALL) do
            parts[#parts + 1] = by[service] and by[service] .. " " .. service or nil
        end
        add("")
        add("%s: %s", src.name, E.On(src.key) and "on" or "off")
        if src.prefix then
            local where, full = listening(src.key)
            add("  channel: %s", where or full and "none free: you're in too many chat channels" or "not joined")
        end
        if src.question then
            local before, out, data = 0, 0, _G.SideQuestDrivers
            for _ in pairs(warlocks()) do
                before = before + 1
            end
            for _ in pairs(lastAsked) do
                out = out + 1
            end
            local made = type(data) == "table" and tonumber(data.made)
            add("  asked by whisper: %d, known from before: %d", out, before)
            add("  Companion's list: %s, server %s", made and "made " .. HH.Ago(now - made) .. " ago" or "none",
                tostring(server()))
        end
        add("  heard: %d message%s%s", src.heard, src.heard == 1 and "" or "s",
            src.last and ", the last " .. HH.Ago(now - src.last) .. " ago" or "")
        add("  listed: %d selling, %d asking%s", sell, buy, parts[1] and " (" .. table.concat(parts, ", ") .. ")" or "")
        for _, p in pairs(people) do
            if p.from == src.key and not stale(p, now) then
                add("    %s  %s%s  %s  %s%s", HH.Display(p.key), p.side == "buy" and "wants " or "", p.service,
                    p.to and p.to.text or p.at or #p.portals > 0 and #p.portals .. " cities" or "",
                    p.price and HH.Money(p.price) or "no price", p.busy and "  busy" or "")
            end
        end
    end
    local tags = {}
    for tag, n in pairs(E.tags) do
        tags[#tags + 1] = ("%s (%d)"):format(tag, n)
    end
    table.sort(tags)
    add("")
    add("Addon names seen in chat adverts: %s", tags[1] and table.concat(tags, ", ") or "none")
    local addons = installed()
    add("Travel, summon and food addons installed: %s", addons[1] and table.concat(addons, ", ") or "none")
    return table.concat(lines, "\n")
end

--- Start over: a new login, Sample.lua's Clear (`samples` only), or the tests.
function E.Reset(samples)
    for id, p in pairs(people) do
        if p.sample or not samples then
            people[id] = nil
        end
    end
    if not samples then
        lastAsked, named = {}, {}
    end
end

--- Whether to say that SideQuest Companion would bring more people: only to members of the SideQuest guild, and only
-- when no trace of it is here.
function E.WantsCompanion()
    if not (E.On("Wuber") and IsInGuild() and readable((GetGuildInfo("player"))) == "SideQuest") then
        return false
    end
    local there = C_AddOns and C_AddOns.DoesAddOnExist
    return _G.SideQuestDrivers == nil and _G.SideQuestCompanionInbox == nil
        and not (there and (there("SideQuest_Drivers") or there("SideQuest_Inbox")))
end

local handlers = {}

local function hear(where)
    return function(text, sender)
        text = readable(text)
        if HH.state and type(text) == "string" then
            E.Heard(HH.Key(sender), text, where, HH.Now())
        end
    end
end
handlers.CHAT_MSG_SAY = hear("Say")
handlers.CHAT_MSG_YELL = hear("Yell")

function handlers.CHAT_MSG_CHANNEL(text, sender, _, _, _, _, zone, _, name)
    if (tonumber(readable(zone)) or 0) > 0 then -- one of the game's own; a private channel's talk stays there
        name = readable(name)
        hear(type(name) == "string" and name:match("^[^%-]+"):gsub("%s+$", "") or "chat")(text, sender)
    end
end

local events = CreateFrame("Frame")
for event in pairs(handlers) do
    events:RegisterEvent(event)
end
events:SetScript("OnEvent", function(_, event, ...)
    handlers[event](...)
end)
E.Handlers = handlers -- the tests call these directly
