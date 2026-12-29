-- tests/preview/scenes.lua
-- Every scene record.lua renders: the window on each tab with sample data loaded, the ride card searching and
-- as a driver, the request popup and the rating panel -- in all three themes. `scene(name, spec)` is defined
-- by record.lua; this file only calls it.

local THEMES = { "classic", "rideshareDark", "rideshare" }

local DEST = { map = 1429, x = 0.42, y = 0.55, text = "Goldshire, Elwynn Forest" }

--- Common start of every scene: pick the theme, enter developer mode, load Sample.lua's demo data, stand
-- somewhere with a known map position (Stormwind City).
local function base(env, theme)
    local HH = env.HH
    HH.db.settings.theme = theme
    HH.db.settings.debug = true
    env.setPlayer({ map = 1453, x = 0.42, y = 0.58, subZone = "Trade District" })
    HH.UpdateTestSeat()
    local ok, err = env.ns.Sample.Load()
    if not ok then
        error("Sample.Load: " .. tostring(err), 0)
    end
    env.advance(2) -- lets the sample riders' requests (queued, throttled sends) actually reach HH.test.open
end

local function openWindow(env, tabIndex)
    env.HH.Toggle(tabIndex)
    return _G.HitchhikerWindow
end

for _, theme in ipairs(THEMES) do
    local TABS = { Ride = 1, Drive = 2, History = 3, Settings = 4 }
    for tabName, tabIndex in pairs(TABS) do
        scene(theme .. "-" .. tabName:lower(), {
            theme = theme,
            setup = function(env)
                base(env, theme)
                return openWindow(env, tabIndex)
            end,
        })
    end

    -- The ride card while searching: ask for a ride as the rider, nobody has taken it yet.
    scene(theme .. "-card-searching", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            local ok, reason = env.HH.Request(3000, DEST)
            if not ok then
                error("HH.Request: " .. tostring(reason), 0)
            end
            return _G.HitchhikerCard
        end,
    })

    -- The ride card as a driver: ask for a test ride as yourself (the Debug tab's "Ask a test ride"), then
    -- take it with the test driver seat -- the only request the test driver ever sees (Comm.lua only loops a
    -- sample rider's broadcast back to you, the real player, never to the test seat).
    scene(theme .. "-card-driver", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            local ok, reason = env.HH.Request(3000, DEST)
            if not ok then
                error("HH.Request: " .. tostring(reason), 0)
            end
            env.advance(1)
            local req
            for _, r in pairs(env.HH.test.open) do
                req = req or r
            end
            if not req then
                error("the test driver never saw the self-test request", 0)
            end
            local ok2, reason2 = env.HH.Offer(req.id, env.HH.test)
            if not ok2 then
                error("HH.Offer: " .. tostring(reason2), 0)
            end
            return _G.HitchhikerTestCard
        end,
    })

    -- The Ride tab with somewhere to go: the three ways there.
    scene(theme .. "-trip", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            openWindow(env, 1)
            env.HH.GoTo("ironforge")
            return _G.HitchhikerWindow
        end,
    })
    -- ...a place a portal only gets you near.
    scene(theme .. "-trip-near", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            openWindow(env, 1)
            env.HH.GoTo("booty")
            return _G.HitchhikerWindow
        end,
    })
    -- ...and typing one.
    scene(theme .. "-typing", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            local window = openWindow(env, 1)
            env.type(window, "or")
            return window
        end,
    })

    -- Food and water: ordering it, the Mage's side while some is still to conjure, and a rider waiting behind.
    scene(theme .. "-order", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            openWindow(env, 1)
            env.HH.OrderFood()
            return _G.HitchhikerWindow
        end,
    })
    scene(theme .. "-food-mage", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            env.known[6127], env.known[6129], env.known[11416] = true, true, true
            env.items[3772], env.items[17032] = 10, 5
            env.HH.db.settings.debug = false
            env.HH.UpdateTestSeat()
            local P, here = env.ns.Protocol, env.HH.Here()
            local function hear(who, m, dist)
                env.HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, assert(P.Encode(m)), dist, who)
            end
            hear("Mira-Thistlewood", { kind = "R", id = "live1", service = "food", order = { water = 2, bread = 1 },
                fare = 3000, faction = "A", level = 31, from = here, to = here }, "CHANNEL")
            hear("Doran-Ashvale", { kind = "R", id = "live2", service = "portal", fare = 6500, faction = "A",
                level = 41, from = here, to = env.ns.Services.City(env.ns.Services.PORTALS[2]) }, "CHANNEL")
            assert(env.HH.Offer("live1"))
            hear("Mira-Thistlewood", { kind = "A", id = "live1", fare = 3000 }, "WHISPER")
            assert(env.HH.Offer("live2"))
            hear("Doran-Ashvale", { kind = "A", id = "live2", fare = 6500 }, "WHISPER")
            return _G.HitchhikerCard
        end,
        advance = 3,
        extra = "HitchhikerFollowButton",
    })
    -- Someone only another service has: the Warlock heard on Wuber.
    scene(theme .. "-trip-wuber", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            openWindow(env, 1)
            env.HH.GoTo("silverpine")
            return _G.HitchhikerWindow
        end,
    })
    -- Across the sea.
    scene(theme .. "-trip-far", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            openWindow(env, 1)
            env.HH.GoTo("theramore")
            return _G.HitchhikerWindow
        end,
    })
    -- A portal from the rider's side, over the test driver: matched, together, cast, open, through.
    local function portalRide(env)
        base(env, theme)
        env.HH.Request(5000, env.ns.Services.City(env.ns.Services.PORTALS[2]), "portal")
        env.advance(1)
        local req
        for _, r in pairs(env.HH.test.open) do
            req = r
        end
        assert(env.HH.Offer(req.id, env.HH.test))
        env.advance(1)
    end
    scene(theme .. "-portal-rider", {
        theme = theme,
        setup = function(env)
            portalRide(env)
            env.HH.Advance("arrived", env.HH.test)
            return _G.HitchhikerCard
        end,
        advance = 3,
    })
    scene(theme .. "-portal-strip", {
        theme = theme,
        setup = function(env)
            portalRide(env)
            env.HH.Advance("arrived", env.HH.test)
            env.advance(0.4)
            env.ns.Cast.Pretend(env.HH.test)
            return _G.HitchhikerCard
        end,
        strip = { 0.45, 0.7, 0.95, 2.4, 4.9, 5.1, 5.35, 7 },
    })
    -- The same as the Mage, with the rider in your group: the cast button.
    scene(theme .. "-portal-mage", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            env.known[11416], env.items[17032] = true, 7
            env.HH.db.settings.debug = false
            env.HH.UpdateTestSeat()
            local P = env.ns.Protocol
            env.HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, P.Encode({ kind = "R", id = "live1", service = "portal",
                fare = 6500, faction = "A", level = 31, from = env.HH.Here(),
                to = env.ns.Services.City(env.ns.Services.PORTALS[2]) }), "CHANNEL", "Mira-Thistlewood")
            assert(env.HH.Offer("live1"))
            env.HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, P.Encode({ kind = "A", id = "live1", fare = 6500 }),
                "WHISPER", "Mira-Thistlewood")
            env.party({ name = "Mira", second = "Thistlewood", at = env.HH.Here() })
            env.fire("GROUP_ROSTER_UPDATE")
            return _G.HitchhikerCard
        end,
        advance = 3,
        extra = "HitchhikerFollowButton",
    })
    -- On duty as a Mage and Warlock both, to see every price at once.
    scene(theme .. "-drive-all", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            env.known[11416], env.known[698], env.items[17032] = true, true, 7
            env.HH.db.settings.driving = true
            return openWindow(env, 2)
        end,
    })
    -- Who can take you where: on the continent's map, on a zone's, and around the flight points.
    for name, mapID in pairs({ azeroth = 947, continent = 1415, zone = 1455 }) do
        scene(theme .. "-map-" .. name, {
            theme = theme,
            setup = function(env)
                base(env, theme)
                return env.map(mapID)
            end,
            pad = 8,
        })
    end
    -- The card a marker opens, with another of its people picked; and the markers switched off in the corner.
    local function markers(env)
        local out = {}
        for _, f in ipairs({ WorldMapFrame.ScrollContainer.Child:GetChildren() }) do
            for _, pin in ipairs({ f:GetChildren() }) do
                out[#out + 1] = pin.stop and pin:IsShown() and pin or nil
            end
        end
        return out
    end
    scene(theme .. "-map-card", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            local map = env.map(947)
            local most
            for _, pin in ipairs(markers(env)) do
                most = (not most or #pin.stop.people > #most.stop.people) and pin or most
            end
            env.click(most)
            local card = _G.HitchhikerMapCard
            assert(card:IsShown() and #card.others > 0, "the card, with the others under it")
            local first = card.key
            env.click(card.others[1])
            assert(card.key ~= first, "picked")
            return map
        end,
        pad = 8,
    })
    -- Someone on Wuber: booked there, from the map.
    scene(theme .. "-map-book", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            env.HH.db.settings.debug = false
            env.HH.UpdateTestSeat()
            local function open()
                for _, pin in ipairs(markers(env)) do
                    if pin.stop.people[1].row.key == "Garnet-Ashwick" then
                        env.click(pin, "LeftButton")
                    end
                end
            end
            local map = env.map(947)
            open()
            local card = _G.HitchhikerMapCard
            env.click(card.book)
            assert(env.ns.Booking.Asking(env.HH.Ride()) == "Garnet-Ashwick" and not card:IsShown(), "asked on Wuber")
            env.HH.Cancel()
            open()
            assert(card:IsShown())
            return map
        end,
        pad = 8,
    })
    -- After their yes: booked, invited, and gone quiet.
    for _, step in ipairs({ "yes", "invited", "quiet" }) do
        scene(theme .. "-card-elsewhere-" .. step, {
            theme = theme,
            setup = function(env)
                env.HH.db.settings.theme = theme
                env.setPlayer({ map = 1447, x = 0.12, y = 0.77, subZone = "Talrendis Point" })
                local function says(text, dist)
                    env.fire("CHAT_MSG_ADDON", "WUBER", text, dist or "WHISPER", "Grimmlockk-Soulwrench", "", 0, 8, "WuberLiftA")
                end
                says("D~1~Light's Hope Chapel~1423~810~590~40000~~open~3~4~A~2.9.14", "CHANNEL")
                local E, B = env.ns.Elsewhere, env.ns.Booking
                local p
                for _, row in ipairs(E.People(env.HH.Here())) do
                    p = row.key == "Grimmlockk-Soulwrench" and row.person or p
                end
                assert(B.Buy(p, { service = "summon", to = p.to }, 40000))
                env.advance(3)
                local letters
                for _, m in ipairs(env.HH.log) do
                    letters = m.text:match("^R~1~(%a+)") or letters
                end
                says("A~1~" .. letters .. "~40000~90")
                env.advance(step == "quiet" and 170 or 20)
                if step == "invited" then
                    says("S~1~" .. letters .. "~invited")
                end
                return _G.HitchhikerCard
            end,
        })
    end
    scene(theme .. "-map-off", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            local map = env.map(947)
            assert(#markers(env) > 0)
            env.click(_G.HitchhikerMapButton, "LeftButton")
            assert(#markers(env) == 0 and not env.HH.db.settings.worldOffers, "off")
            return map
        end,
        pad = 8,
    })
    -- Just logged in: nobody's been heard yet, and the map says why it's empty until someone is.
    scene(theme .. "-map-listening", {
        theme = theme,
        setup = function(env)
            env.HH.db.settings.theme = theme
            env.setPlayer({ map = 1453, x = 0.42, y = 0.58, subZone = "Trade District" })
            local map, button = env.map(947), _G.HitchhikerMapButton
            assert(button.note:IsShown() and button.note:GetText() == "Listening for Wuber...", "says why")
            env.click(button, "LeftButton")
            assert(not button.note:IsShown(), "nothing to say while the markers are off")
            env.click(button, "LeftButton")
            env.fire("CHAT_MSG_ADDON", "WUBER", "D~1~Light's Hope Chapel~1423~810~590~40000~~open~3~4~A~2.9.31", "CHANNEL",
                "Grimmlockk-Soulwrench", "", 0, 8, "WuberLiftA")
            assert(#markers(env) == 1 and not button.note:IsShown(), "gone with the first marker")
            env.fire("CHAT_MSG_ADDON", "WUBER", "X~1", "CHANNEL", "Grimmlockk-Soulwrench", "", 0, 8, "WuberLiftA")
            assert(#markers(env) == 0 and button.note:IsShown(), "back when they leave")
            return map
        end,
        pad = 8,
    })
    -- OpenMap's picture covers the canvas up to level 300, and shows Azeroth past the map underneath (a zone).
    scene(theme .. "-map-openmap", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            _G.OpenMapAPI = {
                IsStitched = function() return true end,
                ArtTopLevel = function() return 300 end,
                WorldFromMap = function(mapID, x, y)
                    return select(2, C_Map.GetMapPosFromWorldPos(select(1, C_Map.GetWorldPosFromMapPos(mapID,
                        CreateVector2D(x, y))), select(2, C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(x, y))),
                        947)):GetXY()
                end,
                MapFromWorld = function(_, u, v) return u * 1.7 - 0.5, v * 1.7 - 0.5 end,
            }
            local map = env.map(1429)
            local pins, past = markers(env), 0
            for _, pin in ipairs(pins) do
                assert(pin:GetFrameLevel() > 300 and pin:GetParent():GetFrameLevel() > 300, "over the picture")
                past = past + ((pin.at.x < 0 or pin.at.x > 800 or pin.at.y > 0 or pin.at.y < -533) and 1 or 0)
            end
            assert(#pins > 0 and past > 0, "places past the map underneath")
            env.click(pins[1])
            WorldMapFrame:OnMapChanged()
            assert(_G.HitchhikerMapCard:IsShown(), "the card stays when the map underneath changes")
            env.HH.ShowOnMap({ from = { map = 1429, x = 0.4, y = 0.6, text = "Goldshire" },
                to = { map = 1453, x = 0.5, y = 0.5, text = "Stormwind" } })
            _G.OpenMapAPI = nil
            return map
        end,
        pad = 8,
    })
    scene(theme .. "-flight-map", {
        theme = theme,
        taxi = true,
        setup = function(env)
            base(env, theme)
            return env.taxi()
        end,
        pad = 8,
    })
    -- On your own, with the arrow on.
    scene(theme .. "-trip-going", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            local window = openWindow(env, 1)
            env.HH.GoTo("theramore")
            env.click(env.findText(window, "^On your own").parent)
            local go = env.findText(window, "^Show me the way")
            env.click(go.kind == "Button" and go or go.parent)
            return window
        end,
    })
    scene(theme .. "-arrow", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            env.HH.Travel(DEST)
            return _G.HitchhikerArrow
        end,
        advance = 2,
    })
    -- Your request is out, and someone on Wuber sells it.
    scene(theme .. "-card-seller", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            env.HH.db.settings.debug = false
            env.HH.UpdateTestSeat()
            assert(env.HH.Request(6000, env.ns.Sample.ELSEWHERE[1].to, "summon"))
            return _G.HitchhikerCard
        end,
        advance = 1,
    })
    -- ...she's been asked, and then she's said yes.
    for _, step in ipairs({ "asking", "booked" }) do
        scene(theme .. "-card-" .. step, {
            theme = theme,
            setup = function(env)
                base(env, theme)
                env.HH.db.settings.debug = false
                env.HH.UpdateTestSeat()
                assert(env.HH.Request(5000, env.ns.Sample.ELSEWHERE[1].to, "summon"))
                local E, B, ride = env.ns.Elsewhere, env.ns.Booking, env.HH.Ride()
                local p, asks = E.Seller(E.Wanted(ride))
                assert(B.Buy(p, E.Wanted(ride), asks, ride))
                if step == "booked" then
                    local wuber = E.Source("Wuber")
                    local reply = wuber.book.reply
                    wuber.book.reply = function() return "accepted", asks end
                    assert(B.Heard(wuber, p.key, ""))
                    wuber.book.reply = reply
                end
                return _G.HitchhikerCard
            end,
            advance = 1,
        })
    end
    -- Food and water when only someone on Wuber delivers.
    scene(theme .. "-order-elsewhere", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            env.ns.Directory.Reset()
            local window = openWindow(env, 1)
            env.HH.OrderFood()
            return window
        end,
    })
    -- The services page of the Debug tab.
    scene(theme .. "-debug", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            return openWindow(env, 5)
        end,
    })
    -- A new player: nobody on duty, nothing asked, no developer tabs.
    scene(theme .. "-empty", {
        theme = theme,
        dev = false,
        setup = function(env)
            env.setPlayer({ map = 1453, x = 0.42, y = 0.58, subZone = "Trade District" })
            return openWindow(env, 1)
        end,
        advance = 5,
    })
    -- Food with no fare typed, and Mages on Wuber to ask.
    scene(theme .. "-order-auto", {
        theme = theme,
        dev = false,
        setup = function(env)
            env.setPlayer({ map = 1455, x = 0.42, y = 0.58, subZone = "The Commons" })
            local window = openWindow(env, 1)
            for who, fee in pairs({ ["Cojo-Cheesefries"] = "5000", ["Coyote-Kojo"] = "10000" }) do
                env.fire("CHAT_MSG_ADDON", "WUBER", "E~1~e1~1~A~r~r~" .. fee .. "~1455~3~77", "CHANNEL", who, "", 0, 8,
                    "WuberLiftA")
            end
            env.advance(3)
            env.click(env.findText(window, "Food and water, brought to you"):GetParent())
            return window
        end,
        advance = 3,
    })
    -- The same for a member of the SideQuest guild who doesn't run its Companion.
    scene(theme .. "-empty-guild", {
        theme = theme,
        dev = false,
        setup = function(env)
            env.setPlayer({ map = 1453, x = 0.42, y = 0.58, subZone = "Trade District", guild = "SideQuest" })
            return openWindow(env, 1)
        end,
        advance = 5,
    })
    -- A busy evening, as another addon's Warlocks make it, from the middle of nowhere.
    local function crowd(env)
        env.setPlayer({ map = 1447, x = 0.12, y = 0.77, subZone = "Talrendis Point" })
        local function hear(who, dest, map, x, y, price, team, waiting, pace, trips)
            env.fire("CHAT_MSG_ADDON", "WUBER", table.concat({ "D", "1", dest, map, x, y, price, "", "open", team, "4",
                "A", "2.9.14", "", waiting, "", "", "", "", "", "", "", pace, trips }, "~"), "CHANNEL", who, "", 0, 8,
                "WuberLiftA")
        end
        hear("Gsquare Jr", "Ironforge", 1455, 200, 800, 7500, 3, "", 26, 59)
        hear("Wrecka Lock", "Ironforge", 1455, 200, 800, 10000, 3, 1, 30, 28)
        hear("Flaymar Warloga", "Stormwind City", 1453, 500, 500, 10000, 3, "", 45, 12)
        hear("Peegler Weegler", "Gadgetzan", 1446, 510, 280, 11500, 3, "", 33, 214)
        hear("Easybreezy Bcg", "Gadgetzan", 1446, 510, 280, 15000, 2, "", 40, 8)
        hear("Jackqss Imphugger", "Everlook", 1452, 610, 380, 20000, 3, 2, 52, 91)
        hear("Vox Archen", "Everlook", 1452, 610, 380, 17000, 3, "", 48, 17)
        hear("Kolacan Korndog", "Booty Bay", 1434, 270, 770, 20000, 3, "", "", "")
        hear("Scarlet Wittch", "Dire Maul", 1444, 590, 440, 30000, 3, "", 61, 33)
        env.HH.Like("Peegler-Weegler", true)
    end
    scene(theme .. "-crowd", {
        theme = theme,
        dev = false,
        setup = function(env)
            crowd(env)
            return openWindow(env, 1)
        end,
        advance = 5,
    })
    scene(theme .. "-crowd-near", {
        theme = theme,
        dev = false,
        setup = function(env)
            crowd(env)
            local window = openWindow(env, 1)
            env.click(env.findText(window, "^Everlook$").parent)
            return window
        end,
        advance = 5,
    })
    scene(theme .. "-crowd-trip", {
        theme = theme,
        dev = false,
        setup = function(env)
            crowd(env)
            local window = openWindow(env, 1)
            env.click(env.findText(window, "^Gadgetzan$").parent)
            -- Its name on the map gives the box back, and this returns to it.
            local goal
            for _, f in ipairs({ window.content:GetChildren() }) do
                for _, child in ipairs({ f:GetChildren() }) do
                    goal = goal or child.goal
                end
            end
            env.click(goal)
            assert(env.findText(window, "^Summons$"), "back to the list")
            env.HH.GoTo("gadgetzan")
            assert(env.findText(window, "^Choose a ride") and env.findText(window, "^Peegler"), "and to the same trip")
            return window
        end,
        advance = 5,
    })
    -- ...and what it says about portals when no Mage is around.
    scene(theme .. "-no-portals", {
        theme = theme,
        dev = false,
        setup = function(env)
            env.setPlayer({ map = 1453, x = 0.42, y = 0.58, subZone = "Trade District" })
            local window = openWindow(env, 1)
            local found = env.findText(window, "^Portals$") -- the button itself, or its label
            env.click(found.kind == "Button" and found or found.parent)
            return window
        end,
        advance = 5,
    })
    -- A summon as the rider: the Warlock's one helper short, then the summon is yours to take.
    local function summonRide(env)
        base(env, theme)
        env.HH.Request(8000, env.ns.Sample.DUTY[5].place, "summon")
        env.advance(1)
        local req
        for _, r in pairs(env.HH.test.open) do
            req = r
        end
        assert(env.HH.Offer(req.id, env.HH.test))
        env.advance(1)
        env.HH.Advance("arrived", env.HH.test)
        env.HH.Casting(0, 1, env.HH.test)
    end
    scene(theme .. "-summon-rider", {
        theme = theme,
        setup = function(env)
            summonRide(env)
            return _G.HitchhikerCard
        end,
        advance = 3,
    })
    scene(theme .. "-summon-offered", {
        theme = theme,
        setup = function(env)
            summonRide(env)
            env.HH.Advance("riding", env.HH.test)
            env.advance(1)
            env.fire("CONFIRM_SUMMON", 1, false)
            return _G.HitchhikerCard
        end,
        advance = 3,
    })
    -- Paying: the strip under the trade window.
    scene(theme .. "-trade", {
        theme = theme,
        setup = function(env)
            portalRide(env)
            return env.trade(env.HH, "Test", "Driver")
        end,
    })

    -- Paying a Warlock from elsewhere, once you've landed.
    scene(theme .. "-trade-summon", {
        theme = theme,
        setup = function(env)
            env.HH.db.settings.theme = theme
            env.setPlayer({ map = 1453, x = 0.42, y = 0.58, subZone = "Trade District" })
            env.HH.state.ride = { role = "rider", id = "abcdefgh", service = "summon", partner = "Dotty-Missile",
                state = "dropped", fare = 9000, paid = 0, via = "Wuber", created = env.HH.Now(), log = {},
                from = env.HH.Here(), to = { map = 1434, x = 0.27, y = 0.77, text = "Booty Bay" } }
            return env.trade(env.HH, "Dotty", "Missile")
        end,
    })

    -- A ride on its way: the driver part of the way to you.
    scene(theme .. "-ride-coming", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            env.HH.db.settings.debug = false
            env.HH.UpdateTestSeat()
            env.HH.Request(3000, DEST)
            local P, ride = env.ns.Protocol, env.HH.Ride()
            local function whisper(m)
                m.id = ride.id
                env.HH.CommHandlers.CHAT_MSG_ADDON(P.PREFIX, P.Encode(m), "WHISPER", "Corin-Valebright")
            end
            whisper({ kind = "O", faction = "A", level = 60, eta = 240,
                at = { map = 1429, x = 0.42, y = 0.64, text = "Goldshire" } })
            env.advance(1)
            whisper({ kind = "E", eta = 95, at = { map = 1429, x = 0.32, y = 0.5, text = "Elwynn Forest" } })
            return _G.HitchhikerCard
        end,
        advance = 2,
    })

    -- The driver's ride-request popup: driving is on, a fresh sample request comes in now.
    scene(theme .. "-popup", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            env.HH.db.settings.driving = true
            env.HH.ShowWaitingRequests()
            return _G.HitchhikerRequest
        end,
    })

    -- The rating panel: pick a finished ride from the sample history and open it to rate.
    scene(theme .. "-rate", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            local history = env.HH.db.history
            local ride
            for i = #history, 1, -1 do
                if history[i].state == "done" then
                    ride = history[i]
                    break
                end
            end
            if not ride then
                error("no finished ride in the sample history", 0)
            end
            env.HH.OpenRate(ride)
            return _G.HitchhikerRate
        end,
    })
end

---------------------------------------------------------------------------
-- The tour, the earners, and changing looks
---------------------------------------------------------------------------

for _, theme in ipairs(THEMES) do
    for i, name in ipairs({ "how", "sell", "look", "start" }) do
        scene(theme .. "-welcome-" .. name, {
            theme = theme,
            dev = false,
            setup = function(env)
                env.setPlayer({ map = 1453, x = 0.42, y = 0.58, subZone = "Trade District" })
                env.known[11416] = true
                assert(env.HH.db.settings.welcomed == false, "a new player")
                local before = _G.HitchhikerWindow -- another scene's
                env.HH.Open(1)
                local tour = _G.HitchhikerWelcome
                assert(tour:IsShown() and _G.HitchhikerWindow == before, "the tour comes before the window")
                for _ = 2, i do
                    env.click(tour.next)
                end
                if i == 1 then
                    env.click(env.findText(tour, "^Portal$").parent)
                    env.click(env.findText(tour, "^4  Step in$").parent)
                end
                return tour
            end,
            advance = 3,
        })
    end

    -- Every driver's gold, on the three services.
    scene(theme .. "-earners", {
        theme = theme,
        setup = function(env)
            local HH = env.HH
            env.setPlayer({ map = 1453, x = 0.42, y = 0.58, subZone = "Trade District" })
            _G.HitchhikerAPI.AddSource({ key = "Muber", name = "Muber", prefix = "MUBER", channels = { "MuberNet" },
                read = function(text)
                    return { { service = "portal", portals = { [1453] = 5000, [1455] = 6000 }, rated = tonumber(text) } }
                end })
            local function round(n)
                for i, d in ipairs({ { "Gsquare Jr", 7500, 59, 4 }, { "Peegler Weegler", 11500, 214, 6 },
                    { "Easybreezy Bcg", 15000, 8, 1 }, { "Vox Archen", 17000, 17, 2 }, { "Jackqss Imphugger", 20000, 91, 1 } }) do
                    env.fire("CHAT_MSG_ADDON", "WUBER", table.concat({ "D", "1", "Gadgetzan", 1446, 510, 280, d[2], "",
                        "open", 3, "4", "A", "2.9.14", "", "", "", "", "", "", "", "", "", 40, d[3] + d[4] * n }, "~"),
                        "CHANNEL", d[1], "", 0, 8, "WuberLiftA")
                end
                env.fire("CHAT_MSG_ADDON", "MUBER", tostring(30 + 2 * n), "CHANNEL", "Coyote Kojo", "", 0, 8, "MuberNet")
            end
            for n = 0, 4 do
                round(n)
                HH.Worked(400, 9000, 1)
                env.advance(400, 5)
            end
            HH.Toggle(1)
            HH.Toggle(7)
            local window = _G.HitchhikerWindow
            assert(env.findText(window, "Peegler Weegler"), "listed")
            assert(env.findText(window, "Coyote Kojo"), "with the plugged-in service's")
            env.click(env.findText(window, "^Fastest$"))
            return window
        end,
    })

    -- From this look to each of the others with everything open, and back: the same place, words and ride, one of each
    -- frame up, and in a fight only once it's over.
    scene(theme .. "-switch", {
        theme = theme,
        setup = function(env)
            base(env, theme)
            local HH, T = env.HH, env.ns.Theme
            openWindow(env, 1)
            HH.GoTo("ironforge")
            HH.db.settings.driving = true
            for _, req in ipairs(HH.OpenRequests()) do -- a rider of yours, with room for the next one's request
                if req.service == "ride" and not HH.Ride() then
                    assert(HH.Offer(req.id))
                    env.advance(3)
                end
            end
            HH.ShowWaitingRequests()
            local ride = HH.Ride()
            for _, h in ipairs(HH.db.history) do
                if h.state == "done" then
                    HH.OpenReport(h)
                    break
                end
            end
            _G.HitchhikerRate.report.note:SetText("left me")
            local NAMES = { "HitchhikerWindow", "HitchhikerCard", "HitchhikerRequest", "HitchhikerRate", "HitchhikerArrow" }
            local first, seen = {}, {}
            for _, name in ipairs(NAMES) do
                first[name] = _G[name]
                assert(_G[name]:IsShown(), name .. " to begin with")
            end
            local all = { unpack(T.ORDER) }
            all[#all + 1] = theme
            for _, key in ipairs(all) do
                T.Pick(key)
                env.advance(0.6)
                assert(T.Current() == T.THEMES[key], "in " .. key)
                for _, name in ipairs(NAMES) do
                    seen[_G[name]] = name
                    assert(_G[name]:IsShown(), name .. " still up in " .. key)
                    for frame, was in pairs(seen) do
                        assert(was ~= name or frame == _G[name] or not frame:IsShown(), name .. " twice in " .. key)
                    end
                end
                assert(HH.Ride() == ride, "the same ride")
                assert(env.findText(_G.HitchhikerWindow, "^Choose a ride"), "the same place in " .. key)
                assert(_G.HitchhikerRate.report.note:GetText() == "left me", "what you typed in " .. key)
            end
            for _, name in ipairs(NAMES) do
                assert(_G[name] == first[name], name .. " is used again")
            end
            local fighting = _G.InCombatLockdown
            _G.InCombatLockdown = function() return true end
            local other = theme == "classic" and "rideshare" or "classic"
            T.Pick(other)
            assert(T.Current() == T.THEMES[theme] and _G.HitchhikerCard:IsShown(), "waits for the fight")
            HH.Toggle(4)
            assert(env.findText(_G.HitchhikerWindow, "after the fight"), "and says so")
            _G.InCombatLockdown = fighting
            env.fire("PLAYER_REGEN_ENABLED")
            assert(T.Current() == T.THEMES[other], "then changes")
            return _G.HitchhikerWindow
        end,
    })
end

---------------------------------------------------------------------------
-- The Ride tab's map view
---------------------------------------------------------------------------

for _, theme in ipairs(THEMES) do
    local function press(env, window, pattern) -- the button itself, or its label
        local found = env.findText(window, pattern)
        env.click(found.kind == "Button" and found or found.parent)
    end
    local function mapView(env)
        base(env, theme)
        local window = openWindow(env, 1)
        press(env, window, "^Map view$")
        local map
        for _, f in ipairs({ window.content:GetChildren() }) do
            map = map or f.map
        end
        assert(map and map:IsVisible() and map.map == 1415, "your continent")
        assert(env.findText(window, "^List view$") and not env.findText(window, "^Cities$"), "instead of the list")
        return window, map
    end
    -- On the continent: a marker, then a zone, then a spot in it, then back out as far as it goes.
    scene(theme .. "-pick-map", {
        theme = theme,
        setup = function(env)
            local window, map = mapView(env)
            local shown = 0
            for _, pin in ipairs(map.pins) do
                shown = shown + (pin:IsShown() and 1 or 0)
            end
            assert(shown > 0, "markers")
            env.point(map, 0.44, 0.66)
            env.advance(0.2)
            return window
        end,
    })
    scene(theme .. "-pick-zone", {
        theme = theme,
        setup = function(env)
            local window, map = mapView(env)
            -- Westfall's middle, on the continent.
            local x, y = env.HH.OnMap({ map = 1436, x = 0.5, y = 0.5 }, 1415)
            env.point(map, x, y)
            env.advance(0.2)
            assert(env.findText(window, "^Westfall$"), "its name under the cursor")
            env.click(map.view, "LeftButton")
            assert(map.map == 1436, "looked closer")
            assert(map.spots[1]:IsShown(), "with its flight point")
            env.point(map, 0.3, 0.4)
            env.advance(0.2)
            assert(env.findText(window, "^Go to Westfall %(30, 40%)$"), "and where a click goes")
            return window
        end,
    })
    scene(theme .. "-pick-spot", {
        theme = theme,
        setup = function(env)
            local window, map = mapView(env)
            assert(map:Open(1436))
            env.point(map, 0.3, 0.4)
            env.click(map.view, "LeftButton")
            assert(env.findText(window, "^Choose a ride") and env.findText(window, "Westfall %(30, 40%)"), "your ways there")
            -- Back to the map, on the same zone, and out of it: the continent, Azeroth, and no further.
            for _, f in ipairs({ window.content:GetChildren() }) do
                if f.trip then
                    env.click(f.trip.back)
                end
            end
            assert(map:IsVisible() and map.map == 1436, "the same map again")
            env.click(map.spots[1])
            assert(env.findText(window, "^Choose a ride") and env.findText(window, "Sentinel Hill"), "a flight point by name")
            env.HH.GoTo("ironforge")
            for _, f in ipairs({ window.content:GetChildren() }) do
                if f.trip then
                    env.click(f.trip.back)
                end
            end
            env.click(map.view, "RightButton")
            assert(map.map == 1415)
            env.click(map.back)
            assert(map.map == 947, "all of Azeroth")
            assert(not map:Out() and map.map == 947, "the top")
            env.point(map, 0.2, 0.5)
            env.click(map.view, "LeftButton")
            assert(map.map == 1414, "the other continent")
            env.click(map.near)
            assert(map.map == 1453, "where you are")
            -- A marker goes to its trip; the look changes with the map as it was; food has nothing to show on it.
            assert(map:Open(1415))
            for _, pin in ipairs(map.pins) do
                if pin:IsShown() and not pin.stop.places then
                    env.click(pin, "LeftButton")
                    break
                end
            end
            assert(env.findText(window, "^Choose a ride"), "a marker's trip")
            env.HH.Toggle(1)
            for _, f in ipairs({ window.content:GetChildren() }) do
                if f.trip then
                    env.click(f.trip.back)
                end
            end
            env.HH.Toggle(1)
            assert(map:Open(1436))
            local T = env.ns.Theme
            T.Pick(theme == "classic" and "rideshare" or "classic")
            local other
            for _, f in ipairs({ _G.HitchhikerWindow.content:GetChildren() }) do
                other = other or f.map
            end
            assert(other ~= map and other:IsVisible() and other.map == 1436, "the same zone in the other look")
            T.Pick(theme)
            env.click(env.findText(window, "^Food$").parent)
            assert(not map:IsVisible() and env.findText(window, "^Brought to you"), "food in the list")
            press(env, window, "^Map view$")
            return window
        end,
    })
end
