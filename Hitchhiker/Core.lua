-- Hitchhiker/Core.lua
-- Shared helpers and the saved data. No frames are drawn here, so tests/run_tests.lua loads it outside the game.
--
-- Names: Forever has no realms. A character is "First Surname", and the game's whisper, invite and trade calls
-- take the link form "First-Surname" (CHARACTERNAME_LINK_SEPARATOR). HH.Key folds every shape the client hands
-- back into that one form, which is what the addon stores, compares and sends to.

local _, ns = ...

local HH = {}
ns.HH = HH

HH.MAX_TEXT = 40 -- longest place name a message carries
HH.MAX_FARE = 100000 * 10000 -- 100,000 gold, in copper
HH.HISTORY = 200 -- rides kept in the history

--- `v`, or nil when the client hands back a secret value.
function HH.Readable(v)
    if issecretvalue and issecretvalue(v) then
        return nil
    end
    return v
end
local readable = HH.Readable

--- True while the game blocks an addon's channel joins and leaves: in combat, or while any addon restriction
-- (C_RestrictedActions: combat, an encounter, a keystone, a PvP match, a restricted map, chat) is on. On
-- build 71309 a JoinTemporaryChannel then fails as ADDON_ACTION_BLOCKED "UNKNOWN()".
function HH.Restricted()
    if InCombatLockdown and InCombatLockdown() then
        return true
    end
    if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then
        return true
    end
    local active = C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive
    local types = Enum and Enum.AddOnRestrictionType
    if active and types then
        for _, t in pairs(types) do
            if active(t) then
                return true
            end
        end
    end
    return false
end

--- Text from another player, made safe to show and to send: no "|" (it starts the client's colour, texture and
-- link escapes), no "~" (the message field separator), no control characters, trimmed and cut to `max` bytes
-- without splitting a UTF-8 character.
function HH.Clean(text, max)
    text = tostring(readable(text) or "")
    text = text:gsub("[|~%c]", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    max = max or HH.MAX_TEXT
    if #text > max then
        local cut = max
        -- back up past UTF-8 continuation bytes (10xxxxxx) so the cut lands on a character boundary
        while cut > 0 and text:byte(cut + 1) and text:byte(cut + 1) >= 0x80 and text:byte(cut + 1) < 0xC0 do
            cut = cut - 1
        end
        text = text:sub(1, cut)
    end
    return text
end

--- The one key a character is stored, compared and messaged under: "First-Surname". `second` is UnitName's
-- surname return when there is one. Nil for a secret or empty name.
function HH.Key(name, second)
    name, second = readable(name), readable(second)
    if type(name) ~= "string" or name == "" then
        return nil
    end
    if type(second) == "string" and second ~= "" and not name:find("[ %-]") then
        return name .. "-" .. (second:match("^([^-]+)") or second):gsub("%s", "")
    end
    local full = name
    if full:find(" ", 1, true) then
        if C_NameUtil and C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator then
            local ok, linked = pcall(C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator, full)
            linked = ok and readable(linked)
            if type(linked) == "string" and linked ~= "" then
                full = linked
            end
        end
        full = full:gsub(" ", "-", 1)
    end
    local first, last = full:match("^([^-]+)-([^-]+)")
    if first then
        return first .. "-" .. last
    end
    return full
end

--- How a key reads on screen: "First-Surname" -> "First Surname".
function HH.Display(key)
    if type(key) ~= "string" then
        return "?"
    end
    local first, last = key:match("^(.-)%-(.+)$")
    if first then
        return first .. " " .. last
    end
    return key
end

--- The key of a unit ("player", "party1"), or nil while its name is secret or unknown.
function HH.UnitKey(unit)
    local name, second = UnitName(unit)
    name = readable(name)
    if not name or name == "" or name == UNKNOWNOBJECT then
        return nil
    end
    return HH.Key(name, second)
end

--- The unit tokens of everyone in your group but you ("party1", or "raid7" in a raid).
function HH.GroupUnits()
    local units, raid = {}, IsInRaid and IsInRaid()
    for i = 1, raid and 40 or 4 do
        local unit = (raid and "raid" or "party") .. i
        if UnitExists(unit) and not (raid and UnitIsUnit(unit, "player")) then
            units[#units + 1] = unit
        end
    end
    return units
end

--- The unit token of `key` in your group, or nil when they aren't in it.
function HH.PartyUnit(key)
    if not key then
        return nil
    end
    for _, unit in ipairs(HH.GroupUnits()) do
        if HH.UnitKey(unit) == key then
            return unit
        end
    end
    return nil
end

--- "A" (Alliance), "H" (Horde) or "N" (anything else) for the player.
function HH.Faction()
    local faction = readable(UnitFactionGroup("player"))
    if faction == "Alliance" then
        return "A"
    elseif faction == "Horde" then
        return "H"
    end
    return "N"
end

--- Copper as "12g 50s 3c", leaving out zero parts ("0g" for nothing).
function HH.Money(copper)
    copper = math.floor(tonumber(copper) or 0)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then
        parts[#parts + 1] = g .. "g"
    end
    if s > 0 then
        parts[#parts + 1] = s .. "s"
    end
    if c > 0 then
        parts[#parts + 1] = c .. "c"
    end
    return #parts > 0 and table.concat(parts, " ") or "0g"
end

--- Typed money to copper: "25" or "25g" (gold), "2.5" (2g 50s), "1g 20s", "75s", "0". Nil when it isn't money
-- or is over HH.MAX_FARE.
function HH.ParseMoney(text)
    text = tostring(text or ""):lower():gsub("%s+", "")
    if text == "" then
        return nil
    end
    local copper
    local plain = text:match("^(%d+%.?%d*)$") or text:match("^(%d*%.%d+)$")
    if plain then
        copper = math.floor(tonumber(plain) * 10000 + 0.5)
    else
        local rest, total = text, 0
        for amount, unit in text:gmatch("(%d+)([gsc])") do
            total = total + tonumber(amount) * ({ g = 10000, s = 100, c = 1 })[unit]
        end
        rest = rest:gsub("%d+[gsc]", "")
        if rest ~= "" then
            return nil
        end
        copper = total
    end
    if copper > HH.MAX_FARE then
        return nil
    end
    return copper
end

--- Seconds as "42s", "3m" or "2h".
function HH.Ago(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    if seconds < 60 then
        return seconds .. "s"
    elseif seconds < 3600 then
        return math.floor(seconds / 60) .. "m"
    elseif seconds < 86400 then
        return math.floor(seconds / 3600) .. "h"
    end
    return math.floor(seconds / 86400) .. "d"
end

--- A short random ride ID (letters and digits).
function HH.NewID()
    local chars, out = "abcdefghijkmnopqrstuvwxyz23456789", {}
    for i = 1, 8 do
        local n = math.random(#chars)
        out[i] = chars:sub(n, n)
    end
    return table.concat(out)
end

---------------------------------------------------------------------------
-- Developer mode
---------------------------------------------------------------------------

-- Accounts that get the Debug tab, by a hash of the lower-cased BattleTag (so the tag itself isn't in the code).
-- Developer mode only changes what this one client shows and lets it drive its own requests; it sends nothing
-- other copies would treat differently, so editing this list gains nobody anything over other players.
HH.DEVELOPERS = {
    [3781056812] = true,
}

--- djb2 over the bytes of `text`, as a 32-bit number.
function HH.Hash(text)
    local h = 5381
    for i = 1, #text do
        h = (h * 33 + text:byte(i)) % 4294967296
    end
    return h
end

local devAccount -- nil: not checked yet

--- True on a developer's Battle.net account (HH.DEVELOPERS).
function HH.IsDev()
    if devAccount == nil then
        local tag = BNGetInfo and readable(select(2, BNGetInfo()))
        if type(tag) ~= "string" or tag == "" then
            return false -- Battle.net not connected yet: ask again later
        end
        devAccount = HH.DEVELOPERS[HH.Hash(tag:lower())] == true
    end
    return devAccount
end

--- Developer mode is on: every request shows, unfiltered, your own included, and you can drive your own ride as the
-- test driver.
function HH.Debug()
    return HH.IsDev() and HH.db ~= nil and HH.db.settings.debug == true
end

HH.MEDIA = "Interface\\AddOns\\Hitchhiker\\Media\\"
HH.ICON = HH.MEDIA .. "icon" -- the route tile: rounded corners, for the window and the ride card
HH.ICON_SQUARE = HH.MEDIA .. "icon-square" -- the same, square, for round masks (minimap, portrait)

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------

HH.DEFAULTS = {
    driving = false, -- on duty: take requests, and tell everyone you do (Drive tab)
    offerRide = true, -- on duty for rides...
    offerPortal = true, -- ...portals (a Mage who knows one)...
    offerSummon = true, -- ...summons (a Warlock who knows the ritual)...
    offerFood = true, -- ...and food and water (a Mage who can conjure)
    portalPrice = 5000, -- copper: what you ask for a portal...
    summonPrice = 5000, -- ...for a summon...
    foodPrice = 1000, -- ...and for a stack of food or water
    elsewhere = true, -- show people outside Hitchhiker at all (Elsewhere.lua)...
    chat = true, -- ...those buying and selling in public chat...
    wuber = true, -- ...and Wuber's. A service another addon adds has "from" and its key
    autoPay = 50000, -- copper: the most a seller elsewhere may want to be booked without you (Booking.lua)
    worldOffers = true, -- who can take you where, on the world map (UI/MapPins.lua)...
    mapOffers = true, -- ...and on the flight map
    wuberRiders = false, -- with Wuber installed: take its riders on duty, in place of its own driver mode
    sound = true, -- play a sound and flash the taskbar for a new request
    otherFaction = false, -- also show requests from the other faction
    minFare = 0, -- copper: hide rides that pay less
    motion = true, -- the ride card's moving route and portal (UI/Stage.lua)
    theme = "classic", -- Theme.lua
    mapView = false, -- the Ride tab shows who can take you where on a map instead of in a list (UI/PickMap.lua)
    watch = true, -- on developer accounts only: always listen, for the Earners tab (Earners.lua)
    debug = true, -- developer mode, on developer accounts only (HH.IsDev)
    navigate = true, -- driving: an arrow and map line to the pickup, then the destination (UI/Nav.lua)
    cardPoint = nil, -- where the ride card was dragged to
    arrowPoint = nil, -- where the driver's arrow was dragged to (UI/Nav.lua)
    windowPoint = nil,
}

--- Fills HitchhikerDB with what's missing. Account-wide: settings, the blocklist, your ratings of other players
-- and your ride history are shared by your characters.
function HH.InitDB()
    HitchhikerDB = type(HitchhikerDB) == "table" and HitchhikerDB or {}
    local db = HitchhikerDB
    local new = type(db.settings) ~= "table"
    db.settings = type(db.settings) == "table" and db.settings or {}
    for k, v in pairs(HH.DEFAULTS) do
        if db.settings[k] == nil then
            db.settings[k] = v
        end
    end
    if db.settings.welcomed == nil then
        db.settings.welcomed = not new -- the tour is for new players (UI/Welcome.lua)
    end
    db.blocked = type(db.blocked) == "table" and db.blocked or {} -- key -> { at = time, reason = text }
    db.people = type(db.people) == "table" and db.people or {} -- key -> { rides, stars, rated, reports }
    db.history = type(db.history) == "table" and db.history or {} -- newest last
    db.minimap = type(db.minimap) == "table" and db.minimap or {} -- LibDBIcon's: hide, minimapPos
    HH.db = db
    return db
end

---------------------------------------------------------------------------
-- Events between the addon's files: HH.On("RideChanged", fn), HH.Fire("RideChanged", ride)
---------------------------------------------------------------------------

local listeners = {}

function HH.On(name, fn)
    listeners[name] = listeners[name] or {}
    table.insert(listeners[name], fn)
end

function HH.Fire(name, ...)
    for _, fn in ipairs(listeners[name] or {}) do
        local ok, err = pcall(fn, ...)
        if not ok and geterrorhandler then
            geterrorhandler()(err)
        end
    end
end

function HH.Print(text)
    print("|cff33ccffHitchhiker|r: " .. text)
end
