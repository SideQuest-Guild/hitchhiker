-- Hitchhiker/UI/Welcome.lua
-- The tour: how a trip goes from asking to paying, for each of the four services, what you could sell yourself, the
-- look you like, and where to start. A new player gets it once, the first time they open Hitchhiker; anyone else with
-- "How it works" on the Settings tab, or /hh tour.
--
-- The trip it plays is made of the ride card's own moving route (Stage.lua) and words, so what you see here is what you
-- get. It's an example: nobody is asked for anything, and nothing is sent.

local _, ns = ...
local HH, W = ns.HH, ns.W
local R, S = ns.Rides, ns.Services

local WIDTH = 560
local TOP = 70 -- from a page's top to what's under its title and line
local STEP_FOR = 4 -- seconds the example stays on each step

local tour -- the window, in the look in use
local page = 1
local trip = { service = "ride", step = 1, at = 0, still = false } -- the example; still: you clicked a step

---------------------------------------------------------------------------
-- The example
---------------------------------------------------------------------------

local HOME, AWAY = "Stormwind City", "Ironforge"

-- Each step: its name, the card's headline and line, and what the route shows (Stage.lua's state).
local TRIPS = {
    ride = { fare = 3200,
        { "Ask", "Looking for a driver", "Your request goes to everyone on duty for rides. The first to take it wins.",
            { mode = "search", from = HOME, to = AWAY, fill = 0 } },
        { "Matched", "Your driver arrives in 2 min", "They invite you to a group and come to where you are.",
            { mode = "route", from = "Your driver", to = HOME, fill = 0.7 } },
        { "Ride", "Riding to Ironforge", "Get on their mount, or press Follow your driver.",
            { mode = "route", from = HOME, to = AWAY, fill = 0.6 } },
        { "Pay", "You're there", "Press Pay and put the fare in the trade. It all goes to your driver.",
            { mode = "route", from = HOME, to = AWAY, fill = 1 } },
    },
    portal = { fare = S.USUAL,
        { "Ask", "Looking for a Mage", "Your request goes to every Mage on duty with a portal to that city.",
            { mode = "search", from = HOME, to = AWAY, fill = 0 } },
        { "Matched", "Your Mage arrives in 1 min", "They invite you to a group and come to where you are.",
            { mode = "route", from = "Your Mage", to = HOME, fill = 0.7 } },
        { "Pay", "Pay for the portal", "You pay before the cast, because the Mage stays behind.",
            { mode = "portal", from = HOME, to = AWAY, fill = 0.5 } },
        { "Step in", "The portal is open", "Click it to go. It stays open for a minute.",
            { mode = "portal", from = HOME, to = AWAY, fill = 1, open = true, time = "57" } },
    },
    summon = { fare = S.USUAL,
        { "Ask", "Looking for a Warlock", "Your request goes to the Warlocks who are already where you want to go.",
            { mode = "search", from = HOME, to = AWAY, fill = 0 } },
        { "Matched", "Stay where you are", "A Warlock invites you to a group. Two helpers click the summon with them.",
            { mode = "portal", from = HOME, to = AWAY, fill = 0.6 } },
        { "Step in", "Your summon is here", "Press Step through, and you're there.",
            { mode = "portal", from = HOME, to = AWAY, fill = 1, open = true, time = "115" } },
        { "Pay", "You're there", "The Warlock is standing next to you. Pay them by trade.",
            { mode = "route", from = HOME, to = AWAY, fill = 1 } },
    },
    food = { fare = S.USUAL_STACK * 3,
        { "Order", "Looking for a Mage", "Pick how many stacks of water and bread, and order.",
            { mode = "search", from = "2 water, 1 bread", to = "You", fill = 0 } },
        { "Matched", "Your Mage is conjuring", "You get the best your level can use.",
            { mode = "route", from = "Your Mage", to = "You", fill = 0.2 } },
        { "Delivery", "Your Mage arrives in 1 min", "They bring it to where you were when you ordered.",
            { mode = "route", from = "Your Mage", to = "You", fill = 0.75 } },
        { "Pay", "Trade the fare for the food", "The bar under the trade window counts what's in there for you.",
            { mode = "route", from = "Your Mage", to = "You", fill = 1 } },
    },
}

local function play(demo)
    local steps = TRIPS[trip.service]
    local now = steps[trip.step]
    for _, t in ipairs(demo.tiles) do
        t:SetPicked(t.service == trip.service)
    end
    for i, b in ipairs(demo.steps) do
        b.number:SetText(i .. "  " .. steps[i][1])
        b.number:SetTextColor(unpack(i == trip.step and W.Theme().text or W.Theme().muted))
        b.bar:SetColor(i <= trip.step and W.Theme()[trip.service] or W.Theme().track)
    end
    demo.headline:SetText(now[2])
    demo.fare:SetText(HH.Money(steps.fare))
    demo.line:SetText(now[3])
    local state = now[4]
    state.service = trip.service
    demo.stage:Set(state)
end

local function go(demo, step, still)
    trip.step, trip.at, trip.still = step, 0, still
    play(demo)
end

local function buildDemo(parent, width)
    local flat, th = W.Flat(), W.Theme()
    local demo = CreateFrame("Frame", nil, parent)
    demo:SetPoint("TOPLEFT", 0, -TOP)
    demo:SetPoint("BOTTOMRIGHT")
    demo.tiles = {}
    local tall, gap = flat and 72 or 50, 8
    local wide = (width - gap * 3) / 4
    for i, tile in ipairs({ { "ride", "Ride" }, { "portal", "Portal" }, { "summon", "Summon" }, { "food", "Food" } }) do
        local t = W.Tile(demo, wide, tall, tile[1], tile[2], function()
            trip.service = tile[1]
            demo.stage:Reset()
            go(demo, 1, false)
        end)
        t:SetPoint("TOPLEFT", (i - 1) * (wide + gap), 0)
        t.service = tile[1]
        demo.tiles[i] = t
    end

    local card = W.Inset(demo)
    card:SetPoint("TOPLEFT", 0, -tall - 12)
    card:SetSize(width, 212)
    demo.steps = {}
    local part = (width - 32 - gap * 3) / 4
    for i = 1, 4 do
        local b = CreateFrame("Button", nil, card)
        b:SetSize(part, 30)
        b:SetPoint("TOPLEFT", 16 + (i - 1) * (part + gap), -8)
        local bar = CreateFrame("Frame", nil, b)
        bar:SetPoint("BOTTOMLEFT")
        bar:SetPoint("BOTTOMRIGHT")
        bar:SetHeight(3)
        b.bar = W.Fill(bar, th.track, 0, "ARTWORK", 0)
        b.number = W.Label(b, "small")
        b.number:SetPoint("BOTTOMLEFT", 0, 9)
        b:SetScript("OnClick", function()
            go(demo, i, true)
        end)
        demo.steps[i] = b
    end
    demo.headline = W.Label(card, "heading")
    demo.headline:SetPoint("TOPLEFT", 16, -52)
    demo.fare = W.Label(card, "heading", "RIGHT")
    demo.fare:SetPoint("TOPRIGHT", -16, -52)
    demo.line = W.Label(card, "small")
    demo.line:SetPoint("TOPLEFT", demo.headline, "BOTTOMLEFT", 0, -6)
    demo.line:SetWidth(width - 32)
    demo.stage = W.Stage(card, width - 32)
    demo.stage:SetPoint("TOPLEFT", 16, -104)
    demo.note = W.Label(demo, "muted")
    demo.note:SetPoint("TOPLEFT", card, "BOTTOMLEFT", 0, -10)
    demo.note:SetWidth(width)
    demo.note:SetText("Just an example: nobody is asked for anything. Click a step to stop on it.")

    demo:SetScript("OnUpdate", function(_, dt)
        if trip.still or not HH.db.settings.motion then
            return
        end
        trip.at = trip.at + dt
        if trip.at >= STEP_FOR then
            go(demo, trip.step % 4 + 1, false)
        end
    end)
    return demo
end

---------------------------------------------------------------------------
-- The pages
---------------------------------------------------------------------------

local SELL = {
    { "ride", "Rides", "Anyone with a two-seat mount.", R.BASE_FARE },
    { "portal", "Portals", "Mages. You need a Rune of Portals for each.", R.CAST_FARE },
    { "summon", "Summons", "Warlocks. You need a Soul Shard and two helpers.", R.CAST_FARE },
    { "food", "Food and water", "Mages. You conjure it and bring it over.", R.STACK_FARE },
}

local PAGES = {
    { title = "Get anywhere with other players' help",
        line = "Say where you're going. Someone takes you there, and you pay them yourself. Hitchhiker takes no cut.",
        build = function(f, width)
            local demo = buildDemo(f, width)
            f.update = function()
                play(demo)
            end
        end },
    { title = "Or earn gold taking people",
        line = "Go on duty on the Drive tab and name your prices. Requests you can do pop up, and you have 30 seconds "
            .. "to accept.",
        build = function(f, width)
            local flat = W.Flat()
            local tall = flat and 60 or 52
            f.rows = {}
            for i, sell in ipairs(SELL) do
                local r = W.PickRow(f, tall)
                r:SetPoint("TOPLEFT", 0, -TOP - (i - 1) * (tall + 6))
                r:SetPoint("RIGHT")
                r:EnableMouse(false)
                r:SetGlyph(sell[1])
                r.sub:SetText(sell[3])
                r.amount:SetText(HH.Money(sell[4]))
                r.after:SetText(sell[1] == "food" and "a stack, at least" or "at least")
                f.rows[i] = r
            end
            local note = W.Label(f, "muted")
            note:SetPoint("TOPLEFT", 0, -TOP - #SELL * (tall + 6) - 8)
            note:SetWidth(width)
            note:SetText("After every trip you both give stars. Everyone sees them, and reports too.")
            f.update = function()
                for i, r in ipairs(f.rows) do
                    local can = SELL[i][1] ~= "ride" and S.Can(SELL[i][1])
                    r.name:SetText(SELL[i][2] .. (can and "  " .. W.Color("positive", "you can do this") or ""))
                end
            end
        end },
    { title = "Pick your look",
        line = "Click one and everything changes to it right away. You can change it again on the Settings tab.",
        build = function(f, width)
            local looks = W.Looks(f, width, 190)
            looks:SetPoint("TOPLEFT", 0, -TOP - 8)
            f.about = W.Label(f, "body", "CENTER")
            f.about:SetPoint("TOP", looks, "BOTTOM", 0, -18)
            f.update = function()
                looks:Update()
                f.about:SetText(ns.Theme.THEMES[HH.db.settings.theme].about)
            end
        end },
    { title = "Where to first?",
        line = "Hitchhiker is on the button by your minimap, and /hh opens it too.",
        build = function(f)
            local function choice(i, glyph, name, line, run)
                local tall = W.Flat() and 66 or 54
                local r = W.PickRow(f, tall, function()
                    tour:Hide()
                    run()
                end)
                r:SetPoint("TOPLEFT", 0, -TOP - (i - 1) * (tall + 8))
                r:SetPoint("RIGHT")
                r:SetGlyph(glyph, "text")
                r.name:SetText(name)
                r.sub:SetText(line)
            end
            choice(1, "search", "Find a way somewhere", "Type a place and see everyone who can take you.", function()
                HH.Toggle(1)
            end)
            choice(2, "food", "Order food and water", "A Mage brings it to where you are.", HH.OrderFood)
            choice(3, "wheel", "Set up what you sell", "Your prices, and the switch that puts you on duty.", function()
                HH.Toggle(2)
            end)
            choice(4, "place-pin", "Look at the world map", "Small portals mark where someone can take you now.",
                function()
                    ShowUIPanel(WorldMapFrame)
                end)
        end },
}

local show

local windows = W.Copies(function()
    local flat, th = W.Flat(), W.Theme()
    local w = W.Window("HitchhikerWelcome", "Hitchhiker", WIDTH, flat and 562 or 526)
    W.Movable(w, "welcomePoint", w.header)
    w.content:ClearAllPoints()
    w.content:SetPoint("TOPLEFT", 20, flat and -66 or -72)
    w.content:SetPoint("BOTTOMRIGHT", -20, flat and 72 or 52)
    w.pages, w.dots = {}, {}
    for i, info in ipairs(PAGES) do
        local f = CreateFrame("Frame", nil, w.content)
        f:SetAllPoints()
        local title = W.Label(f, "title")
        title:SetPoint("TOPLEFT")
        title:SetText(info.title)
        local line = W.Label(f, "muted")
        line:SetPoint("TOPLEFT", 0, flat and -28 or -22)
        line:SetWidth(WIDTH - 40)
        line:SetText(info.line)
        info.build(f, WIDTH - 40)
        f:Hide()
        w.pages[i] = f
        local dot = W.Icon(w, "dot", 8, th.track)
        dot:SetPoint("CENTER", w, "BOTTOM", (i - (#PAGES + 1) / 2) * 18, flat and 36 or 28)
        w.dots[i] = dot
    end
    w.back = W.Button(w, "", 110, function()
        if page == 1 then
            w:Hide()
            HH.Toggle(1)
        else
            show(page - 1)
        end
    end)
    w.back:SetPoint("BOTTOMLEFT", 20, flat and 20 or 17)
    w.next = W.Button(w, "", 110, function()
        if page == #PAGES then
            w:Hide()
        else
            show(page + 1)
        end
    end, "primary")
    w.next:SetPoint("BOTTOMRIGHT", -20, flat and 20 or 17)
    return w
end)

show = function(i)
    page = i
    local th = W.Theme()
    for n, f in ipairs(tour.pages) do
        f:SetShown(n == i)
        local c = n == i and (th.flat and th.text or th.title) or th.track
        tour.dots[n]:SetVertexColor(c[1], c[2], c[3])
    end
    if tour.pages[i].update then
        tour.pages[i].update()
    end
    tour.back:SetText(i == 1 and "Skip" or "Back")
    tour.next:SetText(i == #PAGES and "Done" or "Next")
end

local function open()
    tour = windows()
    _G.HitchhikerWelcome = tour
    W.Place(tour, "welcomePoint", { "CENTER", UIParent, "CENTER", 0, 40 })
    show(page)
    tour:Show()
end

--- The tour, from the start.
function HH.Welcome()
    HH.db.settings.welcomed = true
    page = 1
    trip.step, trip.at, trip.still = 1, 0, false
    open()
end

-- Another look: the same page in the other window.
HH.On("Theme", function()
    if tour then
        local shown = tour:IsShown()
        tour:Hide()
        if shown then
            open()
        end
    end
end)

HH.On("Changed", function() -- a look picked in a fight waits, and says so
    if tour and tour:IsShown() then
        show(page)
    end
end)

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function()
    if not HH.db.settings.welcomed then
        HH.Print("New here? Click the button by your minimap, or type /hh, to see how it works.")
    end
end)
