-- Hitchhiker/UI/Window.lua
-- The main window (/hh, the minimap button, or the addon compartment), in tabs:
--   Ride      where to, then who: everyone who can take you there, on Hitchhiker or heard elsewhere (Elsewhere.lua),
--             with what each costs and takes, asking everyone, and getting there on your own (an arrow). Before you
--             pick a place it lists where someone can take you right now, by continent, cities, then zones.
--   Drive     what today brought, go on duty, say what you offer and for how much, and take any open request.
--   History   what driving earns you, and past rides: rate, report, copy the log, block or unblock.
--   Settings  the look (Theme.lua), the tour (Welcome.lua), the moving route, the driver's arrow and map line, the
--             maps, the minimap button, and which other services to listen to.
--   Debug     developer accounts only: developer mode, the test ride, what every service brings in, and every message
--             in and out.
--   Admin     developer accounts and admin characters: every player's public rating, each report and payment as
--             both sides' copies saw it, and bans (which only count from an admin character, HH.ADMINS).
--   Earners   developer accounts only: about how much each driver makes and how fast, on every service (Earners.lua).
-- The ride itself runs on the ride card (Card.lua).

local _, ns = ...
local HH, W, T = ns.HH, ns.W, ns.Theme
local R, S, D, L = ns.Rides, ns.Services, ns.Directory, ns.Places
local E, M, B = ns.Elsewhere, ns.Routes, ns.Booking

local ROW = 26 -- a line of the Admin tab's list
local window, tab, pickTab
local pages, updaters, tabNames = {}, {}, {} -- a page keeps its own rows: page.rows, page.choices, page.listed
local dest -- where to: a place
local chosen -- the choice picked for it (an id of choices()), or nil for the first
local pickedSeller -- whom you picked food from, when they aren't on Hitchhiker: a key
local filter -- the service the list of people is narrowed to, or nil
local ordering = false -- the food and water panel is up...
local order = { water = 1, bread = 1 } -- ...asking for this
local selected -- the history ride picked

local function size()
    if W.Flat() then
        return 620, 700
    end
    return 580, 584
end

local function contentWidth()
    return (size()) - 40
end

-- As W.Window leaves it. Counted, not asked: a frame that isn't placed yet has no height.
local function contentHeight()
    return select(2, size()) - (W.Flat() and 62 + 74 or 66 + 34)
end

---------------------------------------------------------------------------
-- Ride tab: where to
---------------------------------------------------------------------------

local SUGGESTIONS = 6

--- Go to `place` (nil: nowhere yet), by `service` (nil: the best on offer), from `seller` (nil: the cheapest).
local function setDest(page, place, service, seller)
    dest, chosen, pickedSeller, ordering = place, service and (seller or "") .. service, nil, false
    page.to:SetText(place and place.text or "")
    page.to:ClearFocus()
    page.trip.fare:SetText("")
    updaters.Ride(page)
end

-- Order food and water (or stop: `on` false).
local function setOrdering(page, on, seller)
    dest, pickedSeller, ordering = nil, seller, on
    page.to:SetText("")
    page.to:ClearFocus()
    page.order.fare:SetText("")
    updaters.Ride(page)
end

local HUNGRY = { "food", "water", "bread", "drink", "eat", "mage food" }

local function isHungry(text)
    text = text:lower()
    for _, word in ipairs(HUNGRY) do
        if #text >= 3 and word:sub(1, #text) == text then
            return true
        end
    end
    return false
end

-- The list under the box: places by name as you type, your pin and last places before you do. Up, Down and Enter work.
local function buildSuggestions(page)
    local flat, th = W.Flat(), W.Theme()
    local list = W.Panel(nil, page, "card")
    list:SetFrameLevel(page:GetFrameLevel() + 20)
    list:SetPoint("TOPLEFT", page.to, "BOTTOMLEFT", flat and 0 or -8, -4)
    list:SetPoint("TOPRIGHT", page.to, "BOTTOMRIGHT", 0, -4)
    list:EnableMouse(true)
    list:Hide()
    local height = flat and 34 or 26
    list.rows = {}
    for i = 1, SUGGESTIONS do
        local r = CreateFrame("Button", nil, list)
        r:SetHeight(height)
        r:SetPoint("TOPLEFT", 6, -6 - (i - 1) * height)
        r:SetPoint("RIGHT", -6, 0)
        r.on = W.Fill(r, th.flat and th.input or { 0.35, 0.3, 0.1 }, th.flat and 6 or 0, "BACKGROUND", 2)
        r.icon = W.Glyph(r, "place-pin", 18, th.muted)
        r.icon:SetPoint("LEFT", 8, 0)
        r.away = W.Label(r, "muted", "RIGHT")
        r.away:SetPoint("RIGHT", -10, 0)
        r.text = W.Label(r, "body")
        r.text:SetPoint("LEFT", 36, 0)
        r.text:SetPoint("RIGHT", r.away, "LEFT", -8, 0)
        r.text:SetWordWrap(false)
        r:SetScript("OnEnter", function()
            list:Point(i)
        end)
        r:SetScript("OnClick", function()
            list:Pick(i)
        end)
        list.rows[i] = r
    end

    function list:Point(i)
        self.at = i
        for n, r in ipairs(self.rows) do
            r.on:SetShown(n == i)
        end
    end

    function list:Pick(i)
        local found = self.found and self.found[i]
        if found and found.kind == "food" then
            setOrdering(page, true)
        elseif found then
            setDest(page, found.kind == "flight" and L.Exact(found.place) or found.place, found.service, found.seller)
        end
    end

    function list:Fill(text)
        local room = self.named and SUGGESTIONS - 1 or SUGGESTIONS
        local found = text == "" and L.Suggest(SUGGESTIONS) or L.Find(text, room)
        if text ~= "" and self.named then -- a spot picked before you typed: the text can be its new name
            local p = self.named
            table.insert(found, #found + 1, {
                kind = "pin", place = { map = p.map, x = p.x, y = p.y, text = HH.Clean(text) },
                label = ("Call %s \"%s\""):format(HH.ShortName(p), HH.Clean(text)),
            })
        end
        if isHungry(text) then
            table.insert(found, 1, { kind = "food", label = "Food and water, brought to you" })
            found[SUGGESTIONS + 1] = nil
        end
        self:List(found)
    end

    --- Shows `found`: rows as Places.lua's L.Find gives them, with the `service` and `seller` picking one means.
    function list:List(found)
        self.found = found
        local here = HH.Here()
        for i, r in ipairs(self.rows) do
            local f = found[i]
            r:SetShown(f ~= nil)
            if f then
                r.icon:SetTexture(HH.MEDIA .. (f.kind == "food" and "food" or "place-" .. f.kind))
                r.icon:SetVertexColor(th.muted[1], th.muted[2], th.muted[3])
                r.text:SetText(f.label or f.kind == "pin" and "Your map pin: " .. f.place.text or f.place.text)
                local yards = f.place and HH.Yards(here, f.place)
                r.away:SetText(yards and ("%d yd"):format(yards) or "")
            end
        end
        self:Point(1)
        self:SetHeight(12 + math.max(1, #found) * height)
        self:SetShown(#found > 0)
    end
    page.list = list

    page.to:HookScript("OnTextChanged", function(self, user) -- hooked: the placeholder hint uses it too
        if user then
            if dest then
                list.named, dest = dest, nil -- the text no longer says where you're going
                updaters.Ride(page)
            end
            list:Fill(self:GetText())
        end
    end)
    page.to:HookScript("OnEditFocusGained", function(self)
        list.named = nil
        self:HighlightText()
        list:Fill(dest and "" or self:GetText())
    end)
    page.to:HookScript("OnEditFocusLost", function(self)
        self:HighlightText(0, 0)
        C_Timer.After(0.15, function() -- a click on a row gets there first
            if not self:HasFocus() then
                list:Hide()
            end
        end)
    end)
    page.to:HookScript("OnArrowPressed", function(_, key)
        local n = list.found and #list.found or 0
        if n > 0 and (key == "UP" or key == "DOWN") then
            list:Point((list.at - 1 + (key == "UP" and -1 or 1)) % n + 1)
        end
    end)
    page.to:SetScript("OnEnterPressed", function(self)
        if list:IsShown() then
            list:Pick(list.at)
        end
        self:ClearFocus()
    end)
end

---------------------------------------------------------------------------
-- Ride tab: how
---------------------------------------------------------------------------

local function people(n, one, many)
    return n == 1 and ("1 " .. one) or (n .. " " .. many)
end

local function from(p)
    return (p.from == "chat" and "in " or "on ") .. p.source
end

-- Who's behind an option or a row, best first, as a tooltip: names, what others say, price and how long.
local TOOLTIP_PEOPLE = 8

local function peopleTooltip(owner, list, seller)
    if not (list and list[1]) and not seller then
        return
    end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    if list and list[1] then
        GameTooltip:AddLine("On duty now")
    end
    for i, p in ipairs(list or {}) do
        if i > TOOLTIP_PEOPLE then
            GameTooltip:AddLine(("and %d more"):format(#list - TOOLTIP_PEOPLE), 0.7, 0.7, 0.7)
            break
        end
        local parts = { HH.Display(p.key) }
        if p.price > 0 then
            parts[#parts + 1] = HH.Money(p.price)
        end
        if p.pace then
            parts[#parts + 1] = ("usually %s"):format(p.pace < 60 and "under a minute" or HH.Duration(p.pace))
        end
        if (p.ahead or 0) > 0 then
            parts[#parts + 1] = p.ahead == 1 and "1 rider first" or p.ahead .. " riders first"
        end
        GameTooltip:AddLine(table.concat(parts, "  \194\183  "), 1, 1, 1)
        local about = E.About(p.key)
        if about then
            GameTooltip:AddLine("   " .. about, 0.7, 0.7, 0.7, true)
        end
    end
    if seller then
        GameTooltip:AddLine(("%s, %s, %s ago"):format(HH.Display(seller.key), from(seller),
            HH.Ago(HH.Now() - seller.heard)), 1, 1, 1)
        local about = E.About(seller.key, seller.service)
        if about then
            GameTooltip:AddLine(about, 0.7, 0.7, 0.7, true)
        end
        if seller.line then
            GameTooltip:AddLine("\"" .. seller.line .. "\"", 0.7, 0.7, 0.7, true)
        end
        if not B.Can(seller, 0) then
            GameTooltip:AddLine("Not on Hitchhiker: you whisper them, and settle it between you.", 0.7, 0.7, 0.7, true)
        end
    end
    GameTooltip:Show()
end

local function hideTooltip()
    GameTooltip:Hide()
end

local FLOOR = {
    ride = "At least %s for this trip. More is a tip up front.",
    portal = "At least %s: the Mage's rune costs 20s of it.",
    summon = "At least %s: it takes a Warlock and two helpers.",
    food = "At least %s: 5s a stack.",
}
local HOW = {
    ride = "Your driver invites you, comes to you and carries you there. Pay by trade when you arrive.",
    portal = "Your Mage invites you and comes to you. Pay by trade, then step through the portal.",
    summon = "Stay put: your Warlock invites you, then summons you. Pay by trade when you land.",
    food = "Your Mage conjures it, brings it to where you are now, and trades it for the fare.",
}
local AUTO = "Asks sellers in turn, up to %s. Or type a fare."
local ASK = { ride = "Request ride", portal = "Request portal", summon = "Request summon", food = "Order" }

-- What the fare box asks for: what's typed, or the option's price when it's empty. Nil when it isn't money.
local function typedFare(c, o)
    local typed = c.fare:GetText()
    if typed == "" then
        return o.fare
    end
    return HH.ParseMoney(typed)
end

-- When you've typed no fare: whom Order or Request asks first elsewhere, and their price. Nil when someone on
-- Hitchhiker is on duty for it, or nobody elsewhere can be booked within your limit.
local function first(c, o)
    if c.fare:GetText() ~= "" or o.on > 0 then
        return nil
    end
    return B.First(o, B.Limit())
end

local function request(c)
    local o = c.option
    local fare = typedFare(c, o)
    if not fare then
        W.Result(false, "The fare isn't an amount of gold. Try 50s or 1g 20s.")
        return
    end
    if fare > (HH.Readable(GetMoney()) or 0) then
        W.Result(false, ("You only have %s."):format(HH.Money(GetMoney())))
        return
    end
    if W.Result(HH.Request(fare, o.to, o.service, o.order, c.fare:GetText() == "" and B.Limit() or nil)) then
        window:Hide()
    end
end

-- The fare, the big button and what happens then, `y` down `c`: the end of the trip panel and of the food one. Next to
-- the button, when someone elsewhere sells it too: that one, booked or whispered.
local function buildCheckout(c, y)
    local flat, width = W.Flat(), contentWidth()
    local fareLabel = W.Label(c, "heading")
    fareLabel:SetPoint("TOPLEFT", 0, -y - (flat and 8 or 3))
    fareLabel:SetText("Fare")
    c.fare = W.EditBox(c, 110, 12, "")
    c.fare:SetPoint("LEFT", fareLabel, "LEFT", flat and 48 or 54, 0)
    c.fare:HookScript("OnTextChanged", function(_, user)
        if user then
            ns.UpdateWindow()
        end
    end)
    c.fareHint = W.Label(c, "muted")
    c.fareHint:SetPoint("LEFT", c.fare, "RIGHT", 12, 0)
    c.fareHint:SetPoint("RIGHT", c, "RIGHT", 0, 0)
    c.fareHint:SetWordWrap(false)
    c.ask = W.Button(c, "", width, function()
        request(c)
    end, "primary")
    c.ask:SetHeight(flat and 48 or 28)
    c.ask:SetPoint("TOPLEFT", 0, -y - (flat and 48 or 32))
    c.other = W.Button(c, "", (width - 8) / 2, function()
        local p, o = c.seller, c.option
        local books = B.Can(p, c.asks)
        if W.Result(B.Buy(p, o, c.asks or not books and typedFare(c, o) or nil)) and books then
            window:Hide()
        end
    end)
    c.other:SetHeight(flat and 48 or 28)
    c.other:SetPoint("LEFT", c.ask, "RIGHT", 8, 0)
    c.other:HookScript("OnEnter", function(self)
        peopleTooltip(self, nil, c.seller)
    end)
    c.other:HookScript("OnLeave", hideTooltip)
    c.how = W.Label(c, "muted")
    c.how:SetPoint("TOPLEFT", c.ask, "BOTTOMLEFT", 0, -10)
    c.how:SetWidth(width)
end

local function showCheckout(c, o)
    c.option = o
    local fare = typedFare(c, o)
    local auto, price = first(c, o)
    if c.fare.hint then -- flat themes: the price shows in grey in the empty box, and is what an empty box pays
        c.fare.hint:SetText(HH.Money(price or o.fare))
    end
    local ok = fare ~= nil and o.min ~= nil and fare >= o.min
    if auto then
        c.fareHint:SetText(AUTO:format(HH.Money(B.Limit())))
    elseif fare and ok and o.on > 0 and fare < o.fare then
        c.fareHint:SetText(W.Color("negative", ("Nobody on duty does it for less than %s."):format(
            HH.Money(o.fare))))
    else
        c.fareHint:SetText(o.min and FLOOR[o.service]:format(HH.Money(o.min)) or o.why or "")
    end
    local seller, asks = E.Seller(o, pickedSeller)
    if auto and not pickedSeller then -- the big button asks them all in turn
        seller, asks = nil, nil
    end
    c.seller, c.asks = seller, asks
    c.how:SetText(HOW[o.service])

    local ride, width = HH.Ride(), contentWidth()
    local ready = HH.Connected() or HH.test ~= nil
    c.ask:SetEnabled(ride == nil and ready and ok and not o.why)
    c.ask:SetWidth(seller and (width - 8) / 2 or width)
    c.ask:SetText(ride and "You already have a ride going" or not ready and "Connecting to other players..."
        or fare and ("%s \194\183 %s"):format(ASK[o.service], HH.Money(price or fare)) or ASK[o.service])
    c.other:SetShown(seller ~= nil)
    if seller then
        local books = B.Can(seller, asks)
        c.other:SetEnabled(not (books and (ride or not ready)))
        c.other:SetText(("%s %s%s"):format(books and "Book" or "Whisper", HH.Display(seller.key):match("^%S+"),
            asks and " \194\183 " .. HH.Money(asks) or ""))
    end
end

local HOW_ALONE = { polestar = "By Polestar's route", flying = "Flying yourself", mounted = "Riding all the way",
    running = "On foot all the way" }

-- A box with how many stacks of `kind`, and buttons for fewer and more.
local function buildStacks(parent, kind, y)
    local flat = W.Flat()
    local box = W.Inset(parent)
    box:SetPoint("TOPLEFT", 0, -y)
    box:SetSize(contentWidth(), flat and 56 or 44)
    local icon = W.Glyph(box, "food", 24, W.Theme().food)
    icon:SetPoint("LEFT", 14, 0)
    box.name = W.Label(box, "body")
    box.name:SetPoint("BOTTOMLEFT", box, "LEFT", 52, 1)
    box.sub = W.Label(box, "muted")
    box.sub:SetPoint("TOPLEFT", box, "LEFT", 52, -3)
    local function step(by)
        return function()
            local other = kind == "water" and order.bread or order.water
            order[kind] = math.max(other == 0 and 1 or 0, math.min(S.STACKS_MAX - other, order[kind] + by))
            ns.UpdateWindow()
        end
    end
    box.more = W.Button(box, "+", 34, step(1))
    box.more:SetPoint("RIGHT", -12, 0)
    box.count = W.Label(box, "heading", "CENTER")
    box.count:SetPoint("RIGHT", box.more, "LEFT", -8, 0)
    box.count:SetWidth(30)
    box.less = W.Button(box, "-", 34, step(-1))
    box.less:SetPoint("RIGHT", box.count, "LEFT", -8, 0)
    box.kind = kind
    return box
end

---------------------------------------------------------------------------
-- Ride tab: who can take you where, before you pick a place
---------------------------------------------------------------------------

-- Why there may be nobody, where that isn't plain.
local NOBODY = {
    portal = "No Mage you can hear is selling portals right now. Most advertise in Trade chat, which you only hear "
        .. "in a city; anyone heard there stays listed for 10 minutes. A summon to a city gets you there too.",
}
local TILES = { { "summon", "Summons" }, { "portal", "Portals" }, { "food", "Food" }, { "ride", "Rides" } }
-- "about 26 sec", "about 3 min"
local function roughly(seconds)
    return "about " .. (seconds < 90 and ("%d sec"):format(seconds) or HH.Duration(seconds))
end

-- What there is to know of someone (a row of E.People's), best first.
local function details(row)
    local out = {}
    if row.busy then
        out[1] = "busy right now"
    elseif row.pace or row.person and row.person.pace then
        out[1] = roughly(row.pace or row.person.pace)
    elseif row.seconds and row.service ~= "summon" then
        out[1] = HH.Duration(row.seconds) .. " away"
    end
    if row.service == "summon" and row.helpers then
        local short = S.HELPERS - row.helpers
        out[#out + 1] = short <= 0 and "no helpers needed" or ("%d more helper%s needed"):format(short,
            short == 1 and "" or "s")
    end
    if (row.ahead or 0) > 0 then
        out[#out + 1] = row.ahead .. " waiting"
    end
    for _, s in ipairs(E.Standing(row.person and row.person.key or row.key, row.service)) do
        out[#out + 1] = s[1]
    end
    return out
end

local function sentence(parts)
    return (table.concat(parts, "  \194\183  "):gsub("^%l", string.upper))
end

local function listRow(page, kind)
    local pool = page.listed[kind] or { n = 0 }
    page.listed[kind] = pool
    pool.n = pool.n + 1
    local f = pool[pool.n]
    if f then
        return f
    end
    local flat, list = W.Flat(), page.leaving.list
    if kind == "row" then
        f = W.PickRow(list, flat and 56 or 44, function(self)
            self.run()
        end)
        f:SetPoint("RIGHT")
        f.like = W.Glyph(f, "heart-on", 12, W.Theme().negative)
        f.like:SetPoint("LEFT", f.icon, "RIGHT", -4, 8)
        f:HookScript("OnEnter", function(self)
            if self.row then
                peopleTooltip(self, not self.row.person and { self.row } or nil, self.row.person)
            end
        end)
        f:HookScript("OnLeave", hideTooltip)
    else
        f = CreateFrame("Frame", nil, list)
        f:SetHeight(kind == "heading" and 30 or 22)
        f:SetPoint("RIGHT")
        f.name = W.Label(f, kind == "heading" and "heading" or "muted")
        f.name:SetPoint("BOTTOMLEFT", 2, kind == "heading" and 7 or 5)
        f.count = W.Label(f, "muted", "RIGHT")
        f.count:SetPoint("BOTTOMRIGHT", -2, kind == "heading" and 8 or 5)
    end
    pool[pool.n] = f
    return f
end

-- A place on the list: its zone, who's there and the best price.
local function showStop(page, r, stop)
    local best, n = stop.people[1], { summon = 0, portal = 0 }
    for _, p in ipairs(stop.people) do
        n[p.row.service] = n[p.row.service] + 1
    end
    r.row = #stop.people == 1 and best.row or nil
    r:SetGlyph(best.row.service)
    local name = HH.ShortName(stop.to)
    r.name:SetText(name)
    local parts = {}
    if stop.zone ~= "" and stop.zone:sub(1, #name) ~= name then
        parts[1] = stop.zone
    end
    if #stop.people == 1 then
        parts[#parts + 1] = HH.Display(best.row.key)
    else
        parts[#parts + 1] = n.summon > 0 and people(n.summon, "Warlock", "Warlocks") or nil
        parts[#parts + 1] = n.portal > 0 and people(n.portal, "Mage", "Mages") or nil
    end
    local quick = details(best.row)[1]
    parts[#parts + 1] = quick
    r.sub:SetText(table.concat(parts, "  \194\183  "))
    r.amount:SetText(best.price == 0 and "free" or best.price and HH.Money(best.price) or "")
    r.after:SetText(#stop.people > 1 and "cheapest" or best.row.person and from(best.row.person) or "on Hitchhiker")
    r.like:SetShown(stop.like)
    r:SetAlpha(stop.busy and 0.6 or 1)
    r.run = function()
        setDest(page, best.portal and S.City(best.portal) or best.row.to or stop.to)
    end
end

-- Someone on the list by name: they bring food, drive, or want to be asked where they summon to.
local function showPerson(page, r, row)
    r.row = row
    r:SetGlyph(row.service)
    r.name:SetText(HH.Display(row.key))
    local parts = details(row)
    if row.person and row.person.at then
        table.insert(parts, 1, "in " .. row.person.at)
    end
    r.sub:SetText(sentence(parts))
    r.amount:SetText(row.service == "ride" and "" or row.price == 0 and "free" or row.price
        and HH.Money(row.price) or "")
    r.after:SetText(row.person and from(row.person) or "on Hitchhiker")
    r.like:SetShown(HH.Likes(row.key))
    r:SetAlpha(row.busy and 0.6 or 1)
    r.run = function()
        if row.service == "food" then
            setOrdering(page, true, row.person and row.key)
        elseif row.service == "summon" then
            E.Whisper(row.key, "Hi! Where can you summon me to, and for how much?")
        else
            page.to:SetFocus() -- a driver: say where to
        end
    end
end

-- The markers for what's picked: a summon, a portal, or both.
local function showMap(page, here)
    local stops = {}
    for _, stop in ipairs(here.map and E.Stops(here) or {}) do
        stops[#stops + 1] = (filter == nil or stop.services[filter]) and stop or nil
    end
    page.map:Update(here, stops)
end

local function showLeaving(page, here)
    local onMap = HH.db.settings.mapView and filter ~= "food"
    page.view:SetText(onMap and "List view" or "Map view")
    page.map:SetShown(onMap)
    page.leaving.scroll:SetShown(not onMap)
    local everyone = here.map and E.People(here) or {}
    local counts, by = {}, { food = {}, ride = {}, summon = {} }
    for _, row in ipairs(everyone) do
        counts[row.service] = (counts[row.service] or 0) + 1
        if by[row.service] and (row.service ~= "summon" or not row.to) then
            table.insert(by[row.service], row)
        end
    end
    for _, t in ipairs(page.leaving.tiles) do
        local n = counts[t.service] or 0
        t:SetPicked(t.service == filter)
        t.count:SetText(n > 0 and n or "")
        t:SetAlpha((n > 0 or t.service == filter) and 1 or 0.55) -- nobody there: it still opens, and says why
    end
    if onMap then
        showMap(page, here)
        return
    end

    for _, pool in pairs(page.listed) do
        pool.n = 0
    end
    local y, shown = 0, 0
    local function put(kind, gap)
        local f = listRow(page, kind)
        y = y + (y > 0 and gap or 0)
        f:SetPoint("TOPLEFT", 0, -y)
        y = y + f:GetHeight()
        f:Show()
        return f
    end
    local gap = W.Flat() and 4 or 2
    local function titled(kind, text, count)
        local f = put(kind, kind == "heading" and 14 or 4)
        f.name:SetText(text)
        f.count:SetText(count or "")
    end
    local function persons(title, list)
        if list[1] then
            titled("heading", title, people(#list, "person", "people"))
            for _, row in ipairs(list) do
                shown = shown + 1
                showPerson(page, put("row", gap), row)
            end
        end
    end

    if filter == "food" then
        persons("Brought to you", by.food)
    elseif not filter then -- one row for all of them: which Mage only matters once you order
        local r, best = put("row", gap), by.food[1]
        r.row = nil
        r:SetGlyph("food")
        r.name:SetText("Food and water, brought to you")
        r.sub:SetText(best and people(#by.food, "Mage", "Mages") .. " delivering"
            or "Ask a Mage to bring some to where you are")
        r.amount:SetText(best and best.price and HH.Money(best.price) or HH.Money(S.USUAL_STACK))
        r.after:SetText(best and best.person and best.price and "cheapest" or "a stack")
        r.like:Hide()
        r:SetAlpha(1)
        r.run = function()
            setOrdering(page, true)
        end
    end
    if filter ~= "food" and filter ~= "ride" then
        for _, c in ipairs(here.map and E.Atlas(here, filter) or {}) do
            titled("heading", c.name, people(c.n, "person", "people"))
            for _, group in ipairs({ { "Cities", c.cities }, { "Zones, A to Z", c.towns } }) do
                if group[2][1] then
                    titled("group", group[1])
                    for _, stop in ipairs(group[2]) do
                        shown = shown + 1
                        showStop(page, put("row", gap), stop)
                    end
                end
            end
        end
        if filter ~= "portal" then
            persons("Ask where to", by.summon)
        end
    end
    if not filter or filter == "ride" then
        persons("Drivers, to anywhere", by.ride)
    end
    for _, pool in pairs(page.listed) do
        for i = pool.n + 1, #pool do
            pool[i]:Hide()
        end
    end

    local empty, companion = page.leaving.empty, E.WantsCompanion()
    local waiting = here.map and HH.ListenStatus()
    empty:SetShown(shown == 0 or companion or waiting ~= nil)
    if empty:IsShown() then
        empty:SetPoint("TOPLEFT", 2, -y - 14)
        local text = shown == 0 and (NOBODY[filter] or "Nobody is offering that right now.")
            .. " Pick where you're going and ask: your request "
            .. "stays up for 10 minutes, and you hear a sound when someone can do it." or ""
        if waiting then
            text = text .. (text ~= "" and "\n\n" or "") .. waiting
        end
        if companion then
            text = text .. (text ~= "" and "\n\n" or "") .. "SideQuest Companion isn't installed. It brings the list "
                .. "of Warlocks to ask on every layer. Get it at sidequest-guild.com/companion."
        end
        empty:SetText(text)
        y = y + empty:GetStringHeight() + 24
    end
    page.leaving.list:SetHeight(math.max(1, y))
end

---------------------------------------------------------------------------
-- Ride tab: choose a ride
---------------------------------------------------------------------------

-- Every way to `dest`: { id, service, o (D.Options'), p and asks (someone elsewhere) }. Who can take you now first,
-- your favourites and then the cheapest on top; then what you can ask everyone for; then going yourself.
local function choices(here)
    local out, ask = {}, {}
    for _, o in ipairs(D.Options(here, dest)) do
        if not o.why then
            for _, p in ipairs(E.Sellers(o)) do
                out[#out + 1] = { id = p.key .. o.service, service = o.service, o = o, p = p, asks = E.Asks(p, o),
                    like = HH.Likes(p.key) }
            end
            table.insert(o.on > 0 and out or ask, { id = o.service, service = o.service, o = o, asks = o.fare,
                like = false })
        end
    end
    table.sort(out, function(a, b)
        if a.like ~= b.like then
            return a.like
        elseif (a.asks or math.huge) ~= (b.asks or math.huge) then
            return (a.asks or math.huge) < (b.asks or math.huge)
        end
        return a.id < b.id
    end)
    for _, c in ipairs(ask) do
        out[#out + 1] = c
    end
    out[#out + 1] = { id = "own", service = "own" }
    return out
end

local GROUP = { ride = { "driver", "drivers" }, portal = { "Mage", "Mages" }, summon = { "Warlock", "Warlocks" } }
local NAME = { ride = "Ride", portal = "Portal", summon = "Summon" }

local function showChoice(r, c)
    local o, p = c.o, c.p
    r.choice = c
    r.heart:SetShown(p ~= nil)
    if p then
        r:SetGlyph(c.service)
        r.name:SetText(HH.Display(p.key))
        local parts = details({ service = c.service, person = p, helpers = p.helpers, ahead = p.ahead,
            key = p.key })
        if p.at then
            parts[#parts + 1] = "in " .. p.at
        end
        r.sub:SetText(parts[1] and sentence(parts) or NAME[c.service])
        r.amount:SetText(c.asks and HH.Money(c.asks) or "ask")
        r.after:SetText(from(p))
        r.heart.icon:SetTexture(HH.MEDIA .. (c.like and "heart-on" or "heart"))
        local th = W.Theme()
        local color = c.like and th.negative or th.muted
        r.heart.icon:SetVertexColor(color[1], color[2], color[3])
    elseif o then
        r:SetGlyph(c.service)
        r.name:SetText(NAME[c.service] .. " with Hitchhiker")
        local many = GROUP[c.service]
        local text = o.on > 0 and people(o.on, many[1], many[2]) .. " on duty"
            .. (o.wait and ", the nearest " .. HH.Duration(o.wait) .. " away" or "")
            or ("No %s on duty yet: asks everyone for 10 minutes"):format(many[1])
        if (o.left or 0) > S.SUMMON_NEAR then
            text = text .. (", then %d yd on foot"):format(o.left)
        end
        r.sub:SetText(text)
        r.amount:SetText(HH.Money(o.fare))
        r.after:SetText(o.seconds and (o.on > 0 or c.service == "ride") and HH.Duration(o.seconds) or "")
    else
        local seconds, how, plan = HH.Estimate(nil, dest)
        r.plan = plan
        local going, arrow = HH.Traveling()
        going = going == dest
        r:SetGlyph("place-flight", going and "accent" or "muted")
        r.name:SetText(going and "On your own: " .. arrow .. (arrow:find("arrow") and "" or " arrow") .. " is on"
            or "On your own")
        r.sub:SetText(plan and M.Describe(plan) or HOW_ALONE[how] or "No way there that the game's maps show")
        r.amount:SetText(plan and plan.copper > 0 and "about " .. HH.Money(plan.copper) or "")
        r.after:SetText(seconds and HH.Duration(seconds) or "")
    end
end

local function choiceRow(page, i)
    local flat = W.Flat()
    local height = flat and 60 or 46
    local r = W.PickRow(page.trip.list, height, function(self)
        chosen = self.choice.id
        page.trip.fare:SetText("")
        updaters.Ride(page)
    end)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * (height + 4))
    r:SetPoint("RIGHT")
    r.heart = W.IconButton(r, "heart", 16, function()
        HH.Like(r.choice.p.key, not r.choice.like)
    end)
    r.heart:SetPoint("RIGHT", -104, 0)
    r.name:SetPoint("RIGHT", r, "RIGHT", -136, 0)
    r.sub:SetPoint("RIGHT", r, "RIGHT", -136, 0)
    r:HookScript("OnEnter", function(self)
        local c = self.choice
        if c.o then
            peopleTooltip(self, not c.p and c.o.people or nil, c.p)
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("On your own")
        for _, leg in ipairs(self.plan and self.plan.legs or {}) do
            local what = leg.kind == "walk" and (leg.to and "To " .. leg.to or "To where you're going")
                or ("%s to %s"):format(leg.kind == "flight" and "Fly" or leg.kind:gsub("^%l", string.upper), leg.to)
            GameTooltip:AddDoubleLine(what, HH.Duration(leg.seconds), 1, 1, 1, 0.7, 0.7, 0.7)
        end
        GameTooltip:AddLine("Boats and zeppelins count half their round trip as waiting.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    r:HookScript("OnLeave", hideTooltip)
    page.choices[i] = r
    return r
end

-- What the big button does with choice `c`.
local function take(page)
    local c = page.trip.choice
    if c.p then
        local books = B.Can(c.p, c.asks)
        if W.Result(B.Buy(c.p, c.o, c.asks)) and books then
            window:Hide()
        end
    elseif c.o then
        request(page.trip)
    elseif HH.Traveling() == dest then
        HH.Travel(nil)
    else
        local arrow = HH.Travel(dest)
        HH.Print(arrow and ("%s arrow takes you to %s, stop by stop. /hh stop ends it."):format(
            arrow == "Polestar" and "Polestar's" or arrow == "TomTom" and "TomTom's" or arrow, HH.ShortName(dest))
            or "You're there already.")
    end
end

local function showTrip(page, here)
    local trip, list = page.trip, choices(here)
    local current = list[1]
    for i, c in ipairs(list) do
        current = c.id == chosen and c or current
        showChoice(page.choices[i] or choiceRow(page, i), c)
        page.choices[i]:Show()
    end
    for i = #list + 1, #page.choices do
        page.choices[i]:Hide()
    end
    for i, c in ipairs(list) do
        page.choices[i]:SetPicked(c == current)
    end
    trip.list:SetHeight(#list * (page.choices[1]:GetHeight() + 4))

    -- The fare and the button.
    trip.choice, trip.option = current, current.o
    local ride, ready, o = HH.Ride(), HH.Connected() or HH.test ~= nil, current.o
    local asksAll = o ~= nil and not current.p
    trip.fare:SetShown(asksAll)
    trip.fareLabel:SetShown(o ~= nil)
    trip.fareLabel:SetText(asksAll and "Fare" or current.asks and "Fare  " .. HH.Money(current.asks)
        or "Fare: ask them")
    local hint, on, text = "", true
    if asksAll then
        local fare = typedFare(trip, o)
        local auto, price = first(trip, o)
        if trip.fare.hint then -- flat themes: the price shows in grey in the empty box, and is what an empty box pays
            trip.fare.hint:SetText(HH.Money(price or o.fare))
        end
        local ok = fare ~= nil and o.min ~= nil and fare >= o.min
        hint = auto and AUTO:format(HH.Money(B.Limit())) or fare and ok and o.on > 0 and fare < o.fare
            and W.Color("negative", ("Nobody on duty does it for less than %s."):format(HH.Money(o.fare)))
            or o.min and FLOOR[o.service]:format(HH.Money(o.min)) or ""
        text = fare and ("%s \194\183 %s"):format(ASK[o.service], HH.Money(price or fare)) or ASK[o.service]
        on = ok
    elseif o then
        local books = B.Can(current.p, current.asks)
        text = ("%s %s%s"):format(books and "Book" or "Whisper", HH.Display(current.p.key),
            current.asks and " \194\183 " .. HH.Money(current.asks) or "")
        hint = books and "" or "They take a whisper: it's typed for you."
        asksAll = books
    else
        text = HH.Traveling() == dest and "Stop the arrow" or "Show me the way"
    end
    if asksAll and (ride or not ready) then
        text, on = ride and "You already have a ride going" or "Connecting to other players...", false
    end
    trip.hint:ClearAllPoints()
    trip.hint:SetPoint("LEFT", trip.fare:IsShown() and trip.fare or trip.fareLabel, "RIGHT", 12, 0)
    trip.hint:SetPoint("RIGHT", trip, "RIGHT", 0, 0)
    trip.hint:SetText(hint)
    trip.go:SetText(text)
    trip.go:SetEnabled(on)
    trip.how:SetText(o and HOW[o.service] or "An arrow points the way, stop by stop.")
end

---------------------------------------------------------------------------
-- Ride tab: the page
---------------------------------------------------------------------------

local function buildTrip(page)
    local flat, width, th = W.Flat(), contentWidth(), W.Theme()
    local trip = CreateFrame("Frame", nil, page)
    page.trip = trip
    -- The map, edge to edge, and a sheet that comes up over it.
    local tall = flat and 200 or 130
    trip.map = W.Map(page, flat and (size()) or width, tall)
    trip.map:SetPoint("TOP")
    trip:SetPoint("TOPLEFT", flat and -20 or 0, flat and 14 - tall or -tall - 4)
    trip:SetPoint("BOTTOMRIGHT", flat and 20 or 0, 0)
    trip:SetFrameLevel(trip.map:GetFrameLevel() + 6)
    trip:EnableMouse(true)
    if flat then
        W.Fill(trip, th.bg, 14, "BACKGROUND", 0)
        local handle = trip:CreateTexture(nil, "ARTWORK")
        handle:SetColorTexture(th.divider[1], th.divider[2], th.divider[3])
        handle:SetSize(44, 4)
        handle:SetPoint("TOP", 0, -7)
    end
    local sheet = trip
    trip = CreateFrame("Frame", nil, sheet)
    page.trip, trip.sheet, trip.map = trip, sheet, sheet.map
    trip:SetPoint("TOPLEFT", flat and 20 or 0, flat and -10 or 0)
    trip:SetPoint("BOTTOMRIGHT", flat and -20 or 0, 0)
    trip.title = W.Label(trip, "heading", "CENTER")
    trip.title:SetPoint("TOP", 0, -8)
    trip.title:SetText("Choose a ride")
    page.alone = W.Label(trip, "muted", "RIGHT")
    page.alone:SetPoint("TOPRIGHT", 0, -9)
    trip.back = W.Button(page, "", flat and 40 or 26, function()
        setDest(page, nil)
    end, "raised")
    trip.back:SetHeight(flat and 40 or 24)
    trip.back:SetPoint("TOPLEFT", flat and -8 or 6, flat and -10 or -6)
    trip.back:SetFrameLevel(sheet:GetFrameLevel() + 2)
    trip.map.goal:SetScript("OnClick", function() -- another place, or your own name for this spot
        local spot = dest
        setDest(page, nil)
        page.to:SetText(spot.text)
        page.to:SetFocus()
        page.list.named = spot
    end)
    local arrow = W.Glyph(trip.back, "back", flat and 22 or 14, th.text)
    arrow:SetDrawLayer("OVERLAY", 7)
    arrow:SetPoint("CENTER")

    trip.how = W.Label(trip, "muted")
    trip.how:SetPoint("BOTTOMLEFT", 0, flat and 6 or 2)
    trip.how:SetWidth(width)
    trip.how:SetWordWrap(false)
    trip.go = W.Button(trip, "", width, function()
        take(page)
    end, "primary")
    trip.go:SetHeight(flat and 50 or 28)
    trip.go:SetPoint("BOTTOMLEFT", 0, flat and 28 or 20)
    trip.fareLabel = W.Label(trip, "heading")
    trip.fareLabel:SetPoint("BOTTOMLEFT", 0, flat and 97 or 57)
    trip.fare = W.EditBox(trip, 110, 12, "")
    trip.fare:SetPoint("LEFT", trip, "BOTTOMLEFT", flat and 48 or 54, flat and 104 or 63)
    trip.fare:HookScript("OnTextChanged", function(_, user)
        if user then
            ns.UpdateWindow()
        end
    end)
    trip.hint = W.Label(trip, "muted")
    trip.hint:SetWordWrap(false)
    local line = W.Divider(trip)
    line:SetPoint("BOTTOMLEFT", 0, flat and 126 or 80)
    line:SetPoint("BOTTOMRIGHT", 0, flat and 126 or 80)
    local scroll
    scroll, trip.list = W.Scroll(trip, width - (flat and 0 or 26))
    scroll:SetPoint("TOPLEFT", 0, -34)
    scroll:SetPoint("BOTTOMRIGHT", flat and 0 or -26, flat and 132 or 86)
end

local function buildRide(page)
    local flat, width, th = W.Flat(), contentWidth(), W.Theme()

    -- Where to, over where you are.
    local box = flat and CreateFrame("Frame", nil, page) or W.Inset(page)
    local boxHeight = flat and 50 or 40
    box:SetPoint("TOPLEFT")
    box:SetSize(width, boxHeight)
    if flat then
        W.Fill(box, th.input, 12, "BACKGROUND", 1)
    end
    local glass = W.Glyph(box, "search", 20, flat and th.text or th.title)
    glass:SetPoint("LEFT", 16, 0)
    page.to = W.EditBox(box, width - 170, HH.MAX_TEXT, "Where to?")
    page.to:SetPoint("LEFT", glass, "RIGHT", flat and 2 or 14, 0)
    if page.to.hint then
        page.to.hint:SetFontObject(T.Font("heading"))
        page.to:SetFontObject(T.Font("heading"))
    end
    page.view = W.Button(box, "", 96, function()
        HH.db.settings.mapView = not HH.db.settings.mapView
        if filter == "food" then
            filter = nil -- it comes to you: nothing to show on a map
        end
        updaters.Ride(page)
    end, "raised")
    page.view:SetPoint("RIGHT", flat and -9 or -10, 0)
    page.pickup = W.Label(page, "muted")
    page.pickup:SetPoint("TOPLEFT", box, "BOTTOMLEFT", flat and 18 or 4, -8)
    page.pickup:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    page.pickup:SetWordWrap(false)
    local top = boxHeight + (flat and 34 or 28)

    -- Before a place is picked: where someone can take you now.
    page.leaving = CreateFrame("Frame", nil, page)
    page.leaving:SetPoint("TOPLEFT", 0, -top)
    page.leaving:SetPoint("BOTTOMRIGHT")
    page.leaving.tiles = {}
    local tall, gap = flat and 76 or 50, flat and 8 or 6
    local wide = (width - gap * (#TILES - 1)) / #TILES
    for i, tile in ipairs(TILES) do
        local service = tile[1]
        local t = W.Tile(page.leaving, wide, tall, service, tile[2], function()
            filter = filter ~= service and service or nil
            updaters.Ride(page)
        end)
        t:SetPoint("TOPLEFT", (i - 1) * (wide + gap), 0)
        t.service = service
        page.leaving.tiles[i] = t
    end
    local scroll
    scroll, page.leaving.list = W.Scroll(page.leaving, width - (flat and 0 or 26))
    local under = tall + (flat and 16 or 10)
    scroll:SetPoint("TOPLEFT", 0, -under)
    scroll:SetPoint("BOTTOMRIGHT", flat and 0 or -26, 0)
    page.leaving.scroll = scroll
    -- The same on a map, as big as the page leaves room for.
    page.map = W.PickMap(page.leaving, width, contentHeight() - top - under, function(...)
        setDest(page, ...)
    end)
    page.map:SetPoint("TOPLEFT", 0, -under)
    page.leaving.empty = W.Label(page.leaving.list, "muted")
    page.leaving.empty:SetWidth(width - 30)

    -- Food and water instead of a trip.
    page.order = CreateFrame("Frame", nil, page)
    page.order:SetPoint("TOPLEFT", 0, -top)
    page.order:SetPoint("BOTTOMRIGHT")
    local back = W.IconButton(page.order, "back", 20, function()
        setOrdering(page, false)
    end)
    back:SetPoint("TOPLEFT", -6, 2)
    local orderTitle = W.Label(page.order, "heading", "CENTER")
    orderTitle:SetPoint("TOP", 0, -7)
    orderTitle:SetText("Food and water, brought to you")
    page.order.who = W.Label(page.order, "muted", "CENTER")
    page.order.who:SetPoint("TOP", 0, -28)
    local stackHeight = flat and 62 or 48
    page.order.stacks = {}
    for i, kind in ipairs(S.KINDS) do
        page.order.stacks[i] = buildStacks(page.order, kind, 54 + (i - 1) * stackHeight)
    end
    buildCheckout(page.order, 54 + #S.KINDS * stackHeight + (flat and 12 or 8))

    buildTrip(page)
    page.search = { box, page.pickup }
    buildSuggestions(page) -- last: it covers the rest
end

local function showOrder(page, here)
    local level = UnitLevel("player")
    local o = D.Food({ water = order.water, bread = order.bread }, here, level)
    local seller = o.on == 0 and E.Seller(o, pickedSeller)
    local who = "No Mage on duty nearby yet, but you can ask"
    if seller then
        who = ("%s %s %s%s"):format(HH.Display(seller.key), seller.from == "chat" and "sells it" or "delivers",
            from(seller), seller.at and ", now in " .. seller.at or "")
    elseif o.on > 0 then
        who = ("%s on duty who can make it, the nearest %s away"):format(people(o.on, "Mage", "Mages"),
            HH.Duration(o.wait))
    end
    page.order.who:SetText(who)
    for _, box in ipairs(page.order.stacks) do
        local r = S.CONJURE[box.kind][S.Rank(box.kind, level)]
        local name = HH.Readable(C_Item.GetItemNameByID(r.item))
        box.name:SetText(type(name) == "string" and name or "Conjured " .. box.kind)
        box.sub:SetText(("%d, the best for your level"):format(order[box.kind] * S.STACK))
        box.count:SetText(tostring(order[box.kind]))
        box.less:SetEnabled(order[box.kind] > 0 and order.water + order.bread > 1)
        box.more:SetEnabled(order.water + order.bread < S.STACKS_MAX)
    end
    showCheckout(page.order, o)
end

updaters.Ride = function(page)
    local here = HH.Here()
    page.pickup:SetText("From " .. here.text)
    page.leaving:SetShown(dest == nil and not ordering)
    page.order:SetShown(ordering)
    page.trip.sheet:SetShown(dest ~= nil)
    page.trip.back:SetShown(dest ~= nil)
    page.trip.map:SetShown(dest ~= nil)
    for _, f in ipairs(page.search) do
        f:SetShown(dest == nil)
    end
    if dest then
        page.trip.map:SetTrip(here, dest)
        local yards = HH.Yards(here, dest)
        page.alone:SetText(yards and ("%d yd away"):format(yards) or "Another continent")
        showTrip(page, here)
    elseif ordering then
        showOrder(page, here)
    else
        showLeaving(page, here)
    end
end

---------------------------------------------------------------------------
-- Drive tab
---------------------------------------------------------------------------

local REQUESTS = 20 -- at most this many on the list

local function requestRow(parent, i)
    local flat = W.Flat()
    local height = flat and 46 or 38
    local r = W.PickRow(parent, height, function(self)
        if HH.ShowOnMap and self.req then
            HH.ShowOnMap(self.req)
        end
    end)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * (height + 4))
    r:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    r.take = W.Button(r, "Take it", 84, function()
        if r.buyer then
            E.Whisper(r.buyer.key, E.OfferText(r.buyer))
        else
            W.Result(HH.Offer(r.req.id, HH.SeatFor(r.req)))
        end
    end, "go")
    r.take:SetPoint("RIGHT", -8, 0)
    r.amount:ClearAllPoints()
    r.amount:SetPoint("RIGHT", r.take, "LEFT", -12, 0)
    for _, line in ipairs({ r.name, r.sub }) do
        line:SetPoint("RIGHT", r, "RIGHT", -176, 0)
    end
    r:HookScript("OnEnter", function(self)
        local req = self.req
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.buyer then
            GameTooltip:AddLine(HH.Display(self.buyer.key))
            GameTooltip:AddLine("\"" .. self.buyer.line .. "\"", 1, 1, 1, true)
            GameTooltip:AddLine("Not on Hitchhiker: Whisper opens a message to them with your offer in it.", 0.7, 0.7,
                0.7, true)
            GameTooltip:Show()
            return
        end
        GameTooltip:AddLine(HH.Display(req.sender))
        local away = HH.Away(req.from)
        GameTooltip:AddLine("From: " .. req.from.text .. (away and (", " .. away) or ""), 1, 1, 1)
        local trip = HH.Yards(req.from, req.to)
        GameTooltip:AddLine(req.order and "Order: " .. S.OrderText(req.order)
            or "To: " .. req.to.text .. (trip and (", %d yd trip"):format(trip) or ""), 1, 1, 1)
        GameTooltip:AddLine("Fare: " .. HH.Money(req.fare), 1, 1, 1)
        local rep = HH.Reputation(req.sender)
        if rep then
            GameTooltip:AddLine(rep, 0.7, 0.7, 0.7)
        end
        if req.filtered then
            GameTooltip:AddLine("Hidden without developer mode: " .. req.filtered, 1, 0.4, 0.4)
        end
        GameTooltip:AddLine("Click to see it on the map.", 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    r:HookScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    return r
end

-- What you ask for each service, next to its switch. `empty`: what an empty box means.
local PRICES = {
    ride = { label = "Rides from", key = "minFare", empty = "any fare" },
    portal = { label = "Portals from", key = "portalPrice", empty = "30s" },
    summon = { label = "Summons from", key = "summonPrice", empty = "30s" },
    food = { label = "Food, a stack", key = "foodPrice", empty = "5s" },
}
local LEAST = { ride = 0, portal = R.CAST_FARE, summon = R.CAST_FARE, food = R.STACK_FARE }

-- What today brought, and the button that puts you on duty.
local function buildDuty(page)
    local flat, th = W.Flat(), W.Theme()
    local label = W.Label(page, "muted")
    label:SetPoint("TOPLEFT", 0, -2)
    label:SetText("Today")
    page.today = W.Label(page, "big")
    page.today:SetPoint("TOPLEFT", 0, flat and -18 or -16)
    page.trips = W.Label(page, "muted")
    page.trips:SetPoint("TOPLEFT", page.today, "BOTTOMLEFT", 0, -4)

    local function toggle()
        HH.db.settings.driving = not HH.db.settings.driving
        HH.UpdateDuty()
        if HH.db.settings.driving then
            HH.ShowWaitingRequests()
        end
        HH.Fire("Changed")
    end
    if flat then
        page.go = CreateFrame("Button", nil, page)
        page.go:SetSize(76, 76)
        page.go.ring = W.Fill(page.go, th.go.bg, 38, "BACKGROUND", 0)
        page.go.gap = W.Fill(page.go, th.bg, 35, "BACKGROUND", 1, 3)
        page.go.fill = W.Fill(page.go, th.go.bg, 33, "BACKGROUND", 2, 5)
        page.go.label = W.Label(page.go, "heading", "CENTER")
        page.go.label:SetPoint("CENTER")
        page.go:SetScript("OnClick", toggle)
        for script, over in pairs({ OnEnter = true, OnLeave = false }) do
            page.go:SetScript(script, function(self)
                self.over = over
                self:Paint()
            end)
        end
        function page.go:Paint()
            local on = HH.db.settings.driving
            local style = on and th.danger or th.go
            self.ring:SetColor(on and th.divider or style.bg)
            self.fill:SetColor(self.over and style.hover or style.bg)
            self.label:SetText(on and "Stop" or "Go")
            self.label:SetTextColor(style.fg[1], style.fg[2], style.fg[3])
        end
    else
        page.go = W.Button(page, "", 110, toggle)
        page.go:SetHeight(32)
        function page.go:Paint()
            self:SetText(HH.db.settings.driving and "Go off duty" or "Go on duty")
        end
    end
    page.go:SetPoint("TOPRIGHT", 0, 0)
    page.state = W.Label(page, "heading", "RIGHT")
    page.state:SetPoint("BOTTOMRIGHT", page.go, "LEFT", -16, 1)
    page.stateNote = W.Label(page, "muted", "RIGHT")
    page.stateNote:SetPoint("TOPRIGHT", page.go, "LEFT", -16, -4)
end

local function buildDrive(page)
    local flat = W.Flat()
    local gap = flat and 36 or 26
    buildDuty(page)
    local top = flat and 98 or 68
    local sound = W.Check(page, "Sound and taskbar flash", "sound")
    sound:SetPoint("TOPLEFT", 0, -top)
    local other = W.Check(page, "The other faction too", "otherFaction")
    other:SetPoint("TOPLEFT", 0, -top - gap)
    local chat = W.Check(page, "People asking in chat too", "chat")
    chat:SetPoint("TOPLEFT", 0, -top - gap * 2)

    -- What you offer, and from how much.
    page.offers = {}
    local x = flat and 278 or 252
    for i, service in ipairs(S.ALL) do
        local info = PRICES[service]
        local offer = { service = service, key = info.key, x = x, top = top, gap = gap }
        offer.check = W.Check(page, info.label, S.SETTING[service], HH.UpdateDuty)
        offer.price = W.EditBox(page, 84, 12, info.empty)
        offer.price:SetPoint("LEFT", offer.check, "LEFT", flat and 154 or 126, 0)
        offer.price:HookScript("OnEditFocusLost", function(self)
            HH.db.settings[info.key] = math.max(HH.ParseMoney(self:GetText()) or 0, LEAST[service])
            HH.UpdateDuty()
            HH.Fire("Changed")
        end)
        offer.supplies = W.Label(page, "muted")
        offer.supplies:SetPoint("LEFT", offer.price, "RIGHT", 8, 0)
        page.offers[i] = offer
    end

    page.title = W.Label(page, "heading")
    page.title:SetPoint("TOPLEFT", 0, -top - gap * 4 - 12)
    page.title:SetText("Asking now")
    page.advert = W.Button(page, "Advertise in chat", 150, function()
        E.Post(E.Advert())
    end)
    page.advert:SetPoint("TOPRIGHT", 0, -top - gap * 4 - (flat and 4 or 6))
    page.advert:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Tell Trade what you sell")
        GameTooltip:AddLine(E.Advert() or "", 1, 1, 1, true)
        GameTooltip:AddLine("It opens in your chat box. Change it if you like, then press Enter.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    page.advert:HookScript("OnLeave", hideTooltip)
    local scroll
    scroll, page.list = W.Scroll(page, contentWidth() - (flat and 0 or 26))
    scroll:SetPoint("TOPLEFT", 0, -top - gap * 4 - (flat and 44 or 34))
    scroll:SetPoint("BOTTOMRIGHT", flat and 0 or -26, 0)
    page.empty = W.Label(page.list, "muted")
    page.empty:SetPoint("TOPLEFT", 0, -4)
    page.empty:SetWidth(contentWidth())
end

-- A row for someone asking in chat: nothing to accept, a whisper to send.
local function showBuyer(r, p)
    r.req, r.buyer = nil, p
    r:SetGlyph(p.service)
    r.take:SetText("Whisper")
    r.take:SetEnabled(true)
    r.amount:SetText(p.price and HH.Money(p.price) or "")
    r.name:SetText(("%s, %s"):format(HH.Display(p.key), from(p)))
    r.sub:SetText(("%s ago  \194\183  \"%s\""):format(HH.Ago(HH.Now() - p.heard), p.line or ""))
    r:Show()
end

updaters.Drive = function(page)
    local earned, on = HH.Earnings(), HH.db.settings.driving
    local today = earned and earned.today or { gold = 0, trips = 0 }
    page.today:SetText(HH.Money(today.gold))
    page.trips:SetText(people(today.trips, "trip", "trips")
        .. (today.rate and "  \194\183  " .. HH.Money(today.rate) .. " an hour" or ""))
    page.go:Paint()
    page.state:SetText(on and W.Color("positive", "You're on duty") or "You're off duty")
    page.stateNote:SetText(on and "New requests pop up" or "Go to get requests")
    page.advert:SetShown(E.Advert() ~= nil)
    local row = 0
    for _, offer in ipairs(page.offers) do
        local can = S.Can(offer.service)
        if can then
            offer.check:SetPoint("TOPLEFT", offer.x, -offer.top - offer.gap * row)
            row = row + 1
        end
        offer.check:SetShown(can)
        offer.price:SetShown(can)
        offer.supplies:SetText("")
        if can then
            local asks = HH.db.settings[offer.key] or 0
            if not offer.price:HasFocus() then
                offer.price:SetText(asks > 0 and HH.Money(asks) or "")
            end
            local n = S.Supplies(offer.service)
            if n then
                local text = offer.service == "portal" and people(n, "rune", "runes") or people(n, "shard", "shards")
                offer.supplies:SetText(n == 0 and W.Color("negative", text) or text)
            end
        end
    end

    local list = HH.OpenRequests()
    local shown = math.min(#list, REQUESTS)
    for i = 1, shown do
        local r = page.rows[i] or requestRow(page.list, i)
        page.rows[i] = r
        local req = list[i]
        r.req, r.buyer = req, nil
        r:SetGlyph(req.service)
        local seat = HH.SeatFor(req)
        r.take:SetEnabled(R.Room(seat))
        r.take:SetText(R.Ahead(seat) > 0 and R.Room(seat) and "Take next" or "Take it")
        r.amount:SetText(HH.Money(req.fare))
        r.name:SetText(req.order and ("%s, %s"):format(HH.Display(req.sender), S.OrderText(req.order))
            or ("%s to %s"):format(HH.Display(req.sender), HH.ShortName(req.to)))
        local parts = {}
        if req.own then
            parts[#parts + 1] = W.Color("accent", "your test")
        end
        local away = req.service ~= "summon" and HH.Away(req.from)
        parts[#parts + 1] = away or HH.ShortName(req.from)
        parts[#parts + 1] = HH.Ago(HH.Now() - req.seen) .. " ago"
        if req.filtered then
            parts[#parts + 1] = W.Color("negative", req.filtered)
        elseif req.faction ~= HH.Faction() then
            parts[#parts + 1] = W.Color("negative", "other faction")
        end
        r.sub:SetText(table.concat(parts, "  \194\183  "))
        r:Show()
    end
    for _, p in ipairs(E.Buyers()) do
        if shown < REQUESTS then
            shown = shown + 1
            page.rows[shown] = page.rows[shown] or requestRow(page.list, shown)
            showBuyer(page.rows[shown], p)
        end
    end
    for i = shown + 1, #page.rows do
        page.rows[i]:Hide()
    end
    page.list:SetHeight(math.max(30, shown > 0 and shown * (page.rows[1]:GetHeight() + 4) or 0))
    page.empty:SetShown(shown == 0)
    if not HH.Connected() then
        page.empty:SetText("Connecting to other players...")
    elseif HH.db.settings.driving then
        page.empty:SetText("Nobody is asking for something you offer. You'll get a popup when someone does.")
    else
        page.empty:SetText("Nobody is asking right now. Go on duty to get a popup when someone does.")
    end
end

---------------------------------------------------------------------------
-- History tab
---------------------------------------------------------------------------

local function historyHeight()
    return W.Flat() and 48 or 40
end

local function historyRow(parent, i)
    local height = historyHeight()
    local r = W.PickRow(parent, height, function(self)
        selected = self.ride
        ns.UpdateWindow()
    end)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * (height + 4))
    r:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    return r
end

local HOURS_WIDTH, BAR_HEIGHT = 216, 40 -- the chart of what each hour of the day pays

-- What driving earns: today, the week, an hour on duty, and which hours of the day pay best.
local function buildWork(page)
    local flat, th = W.Flat(), W.Theme()
    local work = W.Inset(page)
    work:SetPoint("TOPLEFT")
    work:SetSize(contentWidth(), flat and 92 or 84)
    work.stats = {}
    for i, name in ipairs({ "Today", "Last 7 days", "An hour on duty" }) do
        local x = 16 + (i - 1) * (flat and 112 or 100)
        local label = W.Label(work, "muted")
        label:SetPoint("TOPLEFT", x, -16)
        label:SetText(name)
        local value = W.Label(work, "heading")
        value:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -6)
        work.stats[i] = value
    end
    work.trips = W.Label(work, "muted")
    work.trips:SetPoint("BOTTOMLEFT", 16, 12)
    work.bars = {}
    local step = HOURS_WIDTH / 24
    for hour = 0, 23 do
        local bar = work:CreateTexture(nil, "ARTWORK")
        bar:SetWidth(step - 3)
        bar:SetPoint("BOTTOMLEFT", work, "BOTTOMRIGHT", -HOURS_WIDTH - 12 + hour * step, 30)
        work.bars[hour] = bar
    end
    for hour = 0, 18, 6 do
        local label = W.Label(work, "muted")
        label:SetPoint("TOPLEFT", work, "BOTTOMRIGHT", -HOURS_WIDTH - 12 + hour * step, 24)
        label:SetText(({ [0] = "12a", [6] = "6a", [12] = "12p", [18] = "6p" })[hour])
    end
    work.on = th.flat and th.accent or th.title
    work.off = th.track
    page.work = work
end

local function clockHour(hour)
    return ("%d %s"):format((hour + 11) % 12 + 1, hour < 12 and "am" or "pm")
end

local function showWork(work, earned)
    work.stats[1]:SetText(HH.Money(earned.today.gold))
    work.stats[2]:SetText(HH.Money(earned.week.gold))
    work.stats[3]:SetText(HH.Money(math.floor(earned.all.rate / 100) * 100))
    local rank, after, at = HH.RankOf(earned.all.trips)
    work.trips:SetText(("%s, %s%s%s"):format(rank, people(earned.all.trips, "trip", "trips"),
        after and (" (%d to %s)"):format(at - earned.all.trips, after) or "",
        earned.best and ", best around " .. clockHour(earned.best) or ""))
    local most = earned.best and earned.hours[earned.best] or 1
    for hour, bar in pairs(work.bars) do
        local rate = earned.hours[hour]
        local c = hour == earned.best and work.on or work.off
        bar:SetHeight(rate and math.max(3, BAR_HEIGHT * rate / most) or 2)
        bar:SetColorTexture(c[1], c[2], c[3], rate and 1 or 0.5)
    end
end

local function buildHistory(page)
    local flat = W.Flat()
    buildWork(page)
    local scroll
    scroll, page.list = W.Scroll(page, contentWidth() - (flat and 0 or 26))
    scroll:SetPoint("BOTTOMRIGHT", flat and 0 or -26, flat and 46 or 34)
    page.scroll = scroll
    page.empty = W.Label(page, "muted")
    page.empty:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, -4)
    page.empty:SetText("Your rides, portals, summons and orders show here once you've had one.")

    page.rate = W.Button(page, "Rate", 90, function()
        HH.OpenRate(selected)
    end)
    page.rate:SetPoint("BOTTOMLEFT", 0, 2)
    page.report = W.Button(page, "Report", 90, function()
        HH.OpenReport(selected)
    end, "danger")
    page.report:SetPoint("LEFT", page.rate, "RIGHT", 6, 0)
    page.log = W.Button(page, "Copy log", 100, function()
        HH.ShowLog(selected)
    end)
    page.log:SetPoint("LEFT", page.report, "RIGHT", 6, 0)
    page.block = W.Button(page, "Block", 100, function()
        if HH.IsBlocked(selected.partner) then
            HH.Unblock(selected.partner)
        else
            HH.Block(selected.partner, "Blocked from history")
        end
    end)
    page.block:SetPoint("LEFT", page.log, "RIGHT", 6, 0)
end

local DID = {
    rider = { ride = "Rode with", portal = "Portal by", summon = "Summoned by", food = "Order from" },
    driver = { ride = "Drove", portal = "Portal for", summon = "Summoned", food = "Order for" },
}

local function showHistory(r, ride)
    local service = ride.service or "ride"
    r:SetGlyph(service)
    r.name:SetText(DID[ride.role][service] .. " " .. HH.Display(ride.partner))
    local parts = { (date("%b %d", ride.ended or ride.created):gsub(" 0", " ")), S.For(ride) }
    if ride.state ~= "done" then
        parts[#parts + 1] = "cancelled"
    end
    if ride.test and not ride.sample then
        parts[#parts + 1] = W.Color("accent", "test")
    end
    if HH.IsBlocked(ride.partner) then
        parts[#parts + 1] = W.Color("negative", "blocked")
    end
    r.sub:SetText(table.concat(parts, "  \194\183  "))
    r.amount:SetText((ride.paid or 0) > 0 and HH.Money(ride.paid) or ride.state == "done" and "unpaid" or "")
    r.after:SetText(W.Stars(ride.stars))
end

updaters.History = function(page)
    local earned = HH.Earnings()
    page.work:SetShown(earned ~= nil)
    page.scroll:SetPoint("TOPLEFT", 0, earned and -page.work:GetHeight() - 10 or 0)
    if earned then
        showWork(page.work, earned)
    end
    local history = HH.db.history
    local n = #history
    page.list:SetHeight(math.max(1, n * (historyHeight() + 4)))
    for i = 1, n do
        local ride = history[n - i + 1] -- newest first
        local r = page.rows[i] or historyRow(page.list, i)
        page.rows[i] = r
        r.ride = ride
        showHistory(r, ride)
        r:SetPicked(ride == selected)
        r:Show()
    end
    for i = n + 1, #page.rows do
        page.rows[i]:Hide()
    end
    page.empty:SetShown(n == 0)
    local has = selected ~= nil and selected.partner ~= nil
    page.rate:SetEnabled(has)
    page.report:SetEnabled(has and selected.report == nil)
    page.log:SetEnabled(has)
    page.block:SetEnabled(has)
    page.block:SetText(has and HH.IsBlocked(selected.partner) and "Unblock" or "Block")
end

---------------------------------------------------------------------------
-- Settings tab
---------------------------------------------------------------------------

local function buildSettings(page)
    local heading = W.Label(page, "heading")
    heading:SetPoint("TOPLEFT", 0, 0)
    heading:SetText("Look")
    page.looks = W.Looks(page, math.min(contentWidth(), 480))
    page.looks:SetPoint("TOPLEFT", 0, -26)
    local y = -114
    local tour = W.Button(page, "How it works", 130, function()
        window:Hide()
        HH.Welcome()
    end)
    tour:SetPoint("TOPRIGHT", 0, y - 50)

    local mm = W.Label(page, "heading")
    mm:SetPoint("TOPLEFT", 0, y - 56)
    mm:SetText("Minimap")
    local minimap = W.Check(page, "Show the minimap button", {
        get = function()
            return not HH.db.minimap.hide
        end,
        set = function(v)
            if HH.SetMinimapShown then
                HH.SetMinimapShown(v)
            end
        end,
    })
    minimap:SetPoint("TOPLEFT", 0, y - 80)

    local nav = W.Label(page, "heading")
    nav:SetPoint("TOPLEFT", 0, y - 124)
    nav:SetText("Driving")
    local arrow = W.Check(page, "Arrow and map line to the pickup, then the destination", "navigate", function()
        if HH.UpdateNav then
            HH.UpdateNav()
        end
    end)
    arrow:SetPoint("TOPLEFT", 0, y - 148)
    local motion = W.Check(page, "Moving route and portal on the ride card", "motion")
    motion:SetPoint("TOPLEFT", 0, y - (W.Flat() and 180 or 172))

    local step = W.Flat() and 30 or 24
    local onWorld = W.Check(page, "Offers on the world map", "worldOffers", HH.UpdateMaps)
    onWorld:SetPoint("TOPLEFT", 0, y - (W.Flat() and 212 or 196))
    page.onWorld = onWorld
    local onFlights = W.Check(page, "Offers on the flight map", "mapOffers", HH.UpdateMaps)
    onFlights:SetPoint("TOPLEFT", math.floor(contentWidth() / 2), y - (W.Flat() and 212 or 196))

    local top = y - (W.Flat() and 256 or 236)
    local others = W.Label(page, "heading")
    others:SetPoint("TOPLEFT", 0, top)
    others:SetText("Other services")
    local all = W.Check(page, "Show people from outside Hitchhiker (off: Hitchhiker only)", "elsewhere", function(on)
        if on then
            HH.ListenElsewhere()
        else
            HH.StopListening()
        end
        E.Bridge()
        HH.Fire("Duty")
    end)
    all:SetPoint("TOPLEFT", 0, top - 22)
    page.sources = {}
    local function under(check, i)
        check:SetPoint("TOPLEFT", (i % 2) * math.floor(contentWidth() / 2) + 22, top - 22 - step
            - math.floor(i / 2) * step)
        page.sources[#page.sources + 1] = check
    end
    for i, src in ipairs(E.SOURCES) do
        under(W.Check(page, src.name, src.setting, function(on)
            if on then
                HH.ListenElsewhere()
            else
                HH.StopListening(src.key)
            end
            E.Bridge()
            HH.Fire("Duty")
        end), i - 1)
    end
    if E.API() then
        under(W.Check(page, "Take Wuber's riders on duty", "wuberRiders", E.Bridge), #E.SOURCES)
    end
    local limit = W.Label(page, "body")
    limit:SetPoint("TOPLEFT", 22, top - 22 - step - math.ceil(#page.sources / 2) * step - 8)
    limit:SetText("Book their sellers for me, up to")
    page.limit = W.EditBox(page, 84, 12, "never")
    page.limit:SetPoint("LEFT", limit, "RIGHT", 12, 0)
    page.limit:HookScript("OnEditFocusLost", function(self)
        HH.db.settings.autoPay = HH.ParseMoney(self:GetText()) or 0
        HH.Fire("Changed")
    end)
end

updaters.Settings = function(page)
    page.onWorld:SetChecked(HH.db.settings.worldOffers) -- the button on the map switches it too
    if page.onWorld.paint then
        page.onWorld:paint()
    end
    page.looks:Update()
    if not page.limit:HasFocus() then
        local copper = HH.db.settings.autoPay
        page.limit:SetText(copper > 0 and HH.Money(copper) or "")
    end
    for _, check in ipairs(page.sources) do
        check:SetEnabled(HH.db.settings.elsewhere)
        check:SetAlpha(HH.db.settings.elsewhere and 1 or 0.4)
    end
end

---------------------------------------------------------------------------
-- Debug tab (developer accounts)
---------------------------------------------------------------------------

local function seatText(seat)
    if not seat then
        return "off"
    end
    local ride = HH.Ride(seat)
    local open = 0
    for _ in pairs(seat.open) do
        open = open + 1
    end
    return (ride and (ride.role .. " " .. ride.state .. " " .. ride.id) or "no ride") .. ", " .. open .. " open"
end

local function logText()
    local lines = {}
    for i = #HH.log, 1, -1 do
        local e = HH.log[i]
        lines[#lines + 1] = ("%s %-4s %-7s %s  %s%s"):format(date("%H:%M:%S", e.t), e.dir, e.dist or "",
            tostring(e.who or ""), e.text or "", e.note and ("  [" .. e.note .. "]") or "")
    end
    return table.concat(lines, "\n")
end

local function buildDebug(page)
    local debug = W.Check(page, "Developer mode: see every request, take your own as the test driver", "debug",
        function()
            HH.UpdateTestSeat()
        end)
    debug:SetPoint("TOPLEFT", 0, 0)
    page.info = W.Label(page, "small")
    page.info:SetPoint("TOPLEFT", 0, -34)
    page.info:SetWidth(contentWidth())

    local test = W.Button(page, "Ask a test ride", 140, function()
        local here = HH.Here()
        local to = HH.Pin()
        if not to and here.map then -- no pin: a spot a little east of you
            to = { map = here.map, x = math.min(here.x + 0.03, 1), y = here.y, text = "Test destination" }
        end
        -- The trip's floor, so the ride waits for Pay like a real one (test Pay moves no gold).
        W.Result(HH.Request(to and HH.MinFare(here, to) or 0, to))
    end, "primary")
    test:SetPoint("TOPLEFT", 0, -82)
    local clear = W.Button(page, "Clear log", 100, function()
        wipe(HH.log)
        ns.UpdateWindow()
    end)
    page.view = W.Button(page, "", 160, function()
        page.messages = not page.messages
        page.log:ClearFocus()
        ns.UpdateWindow()
    end)
    page.view:SetPoint("TOPRIGHT", 0, -82)
    clear:SetPoint("LEFT", test, "RIGHT", 8, 0)
    page.fill = W.Button(page, "Fill with sample data", 180, function()
        W.Result(ns.Sample.Load())
    end)
    page.fill:SetPoint("TOPLEFT", 0, -122)
    page.empty = W.Button(page, "Clear sample data", 160, function()
        W.Result(ns.Sample.Clear())
    end, "danger")
    page.empty:SetPoint("LEFT", page.fill, "RIGHT", 8, 0)
    local about = W.Label(page, "muted")
    about:SetPoint("LEFT", page.empty, "RIGHT", 12, 0)
    about:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    about:SetJustifyH("LEFT")
    about:SetText("Made-up riders near you, a history and ratings. Never sent.")

    local box = W.Inset(page)
    box:SetPoint("TOPLEFT", 0, -162)
    box:SetPoint("BOTTOMRIGHT", 0, 0)
    local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 8, -8)
    scroll:SetPoint("BOTTOMRIGHT", -28, 8)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetFontObject(T.Font("small"))
    edit:SetWidth(contentWidth() - 50)
    edit:SetAutoFocus(false)
    edit:SetScript("OnEscapePressed", edit.ClearFocus)
    scroll:SetScrollChild(edit)
    page.log = edit
end

updaters.Debug = function(page)
    local name, index = HH.ChannelName()
    page.info:SetText(("Channel: %s%s.  You: %s.  Test driver: %s."):format(name or "none",
        index and (" (#" .. index .. (HH.Mute() and ", mute: whispering" or "") .. ")") or " (not joined)",
        seatText(HH.state), seatText(HH.test)))
    page.empty:SetEnabled(ns.Sample.Loaded())
    page.view:SetText(page.messages and "Show services" or "Show messages")
    if not page.log:HasFocus() then -- selecting text to copy: leave it alone
        page.log:SetText(page.messages and logText() or E.Report(HH.Now(), HH.ListeningOn))
    end
end

---------------------------------------------------------------------------
-- Admin tab
---------------------------------------------------------------------------

local adminPick -- the player picked in the list (a key)
local ADMIN_ROWS = 8

local function adminRow(parent, i)
    local r = CreateFrame("Button", nil, parent)
    r:SetHeight(ROW - 4)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * (ROW - 4))
    r:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    r.sel = r:CreateTexture(nil, "BACKGROUND")
    r.sel:SetAllPoints()
    local th = W.Theme()
    local sc = th.flat and th.divider or { 1, 0.82, 0 }
    r.sel:SetColorTexture(sc[1], sc[2], sc[3], th.flat and 1 or 0.18)
    r.sel:Hide()
    local hl = r:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(0.5, 0.5, 0.5, 0.12)
    r.text = W.Label(r, "small")
    r.text:SetPoint("LEFT", 8, 0)
    r.text:SetPoint("RIGHT", -8, 0)
    r.text:SetWordWrap(false)
    r:SetScript("OnClick", function(self)
        adminPick = self.who
        ns.UpdateWindow()
    end)
    return r
end

-- One line per vote about the picked player: who said it, stars, report, and the gold each side's copy saw.
local function adminDetail(entry)
    if not entry then
        return "Pick a player, or type a name above."
    end
    local s = entry.summary
    local lines = { ("%s%s: %s from %d, %d %s"):format(HH.Display(entry.who), s.banned and "  (BANNED)" or "",
        s.stars and ("%.1f stars"):format(s.stars) or "no stars", s.rated, s.reports,
        s.reports == 1 and "report" or "reports"), "" }
    for _, v in ipairs(entry.votes) do
        local pay = HH.Money(v.paid)
        if v.theirPaid then
            pay = v.theirPaid == v.paid and ("both copies saw " .. pay)
                or ("their copy saw %s, %s's saw %s: DIFFERENT"):format(pay, HH.Display(entry.who),
                    HH.Money(v.theirPaid))
        else
            pay = "their copy saw " .. pay
        end
        lines[#lines + 1] = ("%s  %s (as %s), ride %s: %s%s; %s%s"):format(date("%b %d %H:%M", v.at),
            HH.Display(v.voter), v.role == "D" and "rider" or "driver", v.ride,
            v.stars > 0 and (v.stars .. " stars") or "no stars",
            v.reason and (", reported: " .. v.reason) or "", pay,
            v.denied and "  [doesn't count: denied or voter banned]" or "")
    end
    if #entry.votes == 0 then
        lines[#lines + 1] = "Nobody you've heard has said anything about them."
    end
    return table.concat(lines, "\n")
end

-- The top row's buttons: Ban, Unban, Ask about and Copy ban list, and the gaps after the name box and between them.
local ADMIN_BUTTONS = 70 + 76 + 96 + 120 + 8 + 6 + 6 + 6

local function buildAdmin(page)
    local width = contentWidth()
    -- The name box takes what the buttons leave, so the row ends at the window's edge in every look.
    page.who = W.EditBox(page, width - ADMIN_BUTTONS - 8, 48, "First Surname")
    page.who:SetPoint("TOPLEFT", 0, 0)
    page.who:HookScript("OnEnterPressed", function(self)
        local key = HH.Key(self:GetText())
        if key then
            adminPick = key
            self:ClearFocus()
            ns.UpdateWindow()
        end
    end)
    local function picked()
        local typed = HH.Key(page.who:GetText())
        return typed or adminPick
    end
    page.ban = W.Button(page, "Ban", 70, function()
        local who = picked()
        if who then
            W.Result(HH.Ban(who, true))
        end
    end, "danger")
    page.ban:SetPoint("LEFT", page.who, "RIGHT", 8, 0)
    page.unban = W.Button(page, "Unban", 76, function()
        local who = picked()
        if who then
            W.Result(HH.Ban(who, false))
        end
    end)
    page.unban:SetPoint("LEFT", page.ban, "RIGHT", 6, 0)
    local ask = W.Button(page, "Ask about", 96, function()
        local who = picked()
        if who then
            adminPick = who
            HH.AskAbout(who)
            HH.Print(("Asked the ride channel about %s; answers come in over a few seconds."):format(HH.Display(who)))
        end
    end)
    ask:SetPoint("LEFT", page.unban, "RIGHT", 6, 0)
    local copy = W.Button(page, "Copy ban list", 120, function()
        page.copying = true
        page.detail:SetText(ns.Network.BanListText())
        page.detail:HighlightText()
        page.detail:SetFocus()
    end)
    copy:SetPoint("LEFT", ask, "RIGHT", 6, 0)
    page.status = W.Label(page, "muted")
    page.status:SetPoint("TOPLEFT", page.who, "BOTTOMLEFT", 0, -8)
    page.status:SetWidth(width)

    local list = W.Inset(page)
    list:SetPoint("TOPLEFT", 0, -62)
    list:SetSize(width, ADMIN_ROWS * (ROW - 4) + 12)
    page.list = CreateFrame("Frame", nil, list)
    page.list:SetPoint("TOPLEFT", 6, -6)
    page.list:SetPoint("BOTTOMRIGHT", -6, 6)
    page.empty = W.Label(list, "muted", "CENTER")
    page.empty:SetPoint("CENTER")
    page.empty:SetText("Nothing heard yet: ratings come in as players rate rides and ask for them.")

    local box = W.Inset(page)
    box:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 0, -8)
    box:SetPoint("BOTTOMRIGHT", 0, 0)
    local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 8, -8)
    scroll:SetPoint("BOTTOMRIGHT", -28, 8)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetFontObject(T.Font("small"))
    edit:SetWidth(width - 50)
    edit:SetAutoFocus(false)
    edit:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        page.copying = false
    end)
    scroll:SetScrollChild(edit)
    page.detail = edit
end

updaters.Admin = function(page)
    local admin = HH.IsAdmin()
    page.ban:SetEnabled(admin)
    page.unban:SetEnabled(admin)
    page.status:SetText(admin and "You're on an admin character: bans you set go to every copy."
        or W.Color("negative", "Bans only count from an admin character (Sir Escrow, Overlord Escrow, or your mains in "
            .. "HH.ADMINS). You can still look."))
    local players = ns.Network.Players()
    local shown = math.min(#players, ADMIN_ROWS)
    local pickedEntry
    for _, entry in ipairs(players) do
        if entry.who == adminPick then
            pickedEntry = entry
        end
    end
    if adminPick and not pickedEntry then
        pickedEntry = { who = adminPick, summary = HH.PublicRating(adminPick), votes = {} }
    end
    for i = 1, shown do
        local entry = players[i]
        local r = page.rows[i] or adminRow(page.list, i)
        page.rows[i] = r
        r.who = entry.who
        local s = entry.summary
        r.text:SetText(("%s   %s   %s%s"):format(HH.Display(entry.who),
            s.stars and ("%.1f stars (%d)"):format(s.stars, s.rated) or W.Color("muted", "no stars"),
            s.reports > 0 and W.Color("negative", s.reports .. (s.reports == 1 and " report" or " reports"))
                or W.Color("muted", "no reports"),
            s.banned and ("   " .. W.Color("negative", "BANNED")) or ""))
        r.sel:SetShown(entry.who == adminPick)
        r:Show()
    end
    for i = shown + 1, #page.rows do
        page.rows[i]:Hide()
    end
    page.empty:SetShown(#players == 0)
    if not page.copying and not page.detail:HasFocus() then
        page.detail:SetText(adminDetail(pickedEntry))
    end
end

---------------------------------------------------------------------------
-- Earners tab (developer accounts)
---------------------------------------------------------------------------

local board = { period = "today", fast = false, from = nil } -- what the list shows

-- An estimate, to the silver, or yours to the copper; "+" when it's at least that.
local function about(copper, r)
    if r and r.you then
        return HH.Money(copper)
    end
    return "~" .. HH.Money(math.floor(copper / 100 + 0.5) * 100) .. (r and r.least and "+" or "")
end

-- "31 trips", or "31 ratings" where only those are counted.
local function tally(n, least)
    return least and people(n, "rating", "ratings") or people(n, "trip", "trips")
end

local function earnerTip(self)
    local r = self.row
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(HH.Display(r.key))
    if r.you then
        GameTooltip:AddLine("From your own history: what you were paid, tips too.", 1, 1, 1, true)
    else
        local each = r.price and " at " .. HH.Money(r.price) .. " each" or ""
        GameTooltip:AddLine(tally(r.trips, r.least) .. " heard" .. each .. ".", 1, 1, 1, true)
        GameTooltip:AddLine(("Heard on duty for %s, last %s ago."):format(HH.Duration(r.on), HH.Ago(HH.Now() - r.at)),
            1, 1, 1, true)
        if r.count then
            GameTooltip:AddLine(("Ever, by their addon's count: %s%s."):format(tally(r.count, r.least),
                r.price and ", " .. about(r.count * r.price, r) .. " at today's price" or ""), 1, 1, 1, true)
        end
        if r.least then
            GameTooltip:AddLine("Not everyone rates, so it's at least this.", 0.7, 0.7, 0.7, true)
        end
    end
    GameTooltip:Show()
end

local function earnerRow(page, i)
    local height = historyHeight()
    local r = W.PickRow(page.list, height)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * (height + 4))
    r:SetPoint("RIGHT", page.list, "RIGHT", 0, 0)
    r.name:SetPoint("RIGHT", r, "RIGHT", -170, 0)
    r.sub:SetPoint("RIGHT", r, "RIGHT", -170, 0)
    r:HookScript("OnEnter", earnerTip)
    r:HookScript("OnLeave", hideTooltip)
    return r
end

local function buildEarners(page)
    local flat, width = W.Flat(), contentWidth()
    page.periods = W.Choice(page, ns.Earners.PERIODS, 70, function(period)
        board.period = period
        ns.UpdateWindow()
    end)
    page.periods:SetPoint("TOPLEFT")
    page.order = W.Choice(page, { { false, "Most gold" }, { true, "Fastest" } }, 92, function(fast)
        board.fast = fast
        ns.UpdateWindow()
    end)
    page.order:SetPoint("TOPRIGHT")

    -- A total for each service; click one for its people only.
    page.sums = {}
    local n = 1
    for _, src in ipairs(E.SOURCES) do
        n = n + (src.prefix and 1 or 0)
    end
    local wide, tall = (width - 8 * (n - 1)) / n, flat and 66 or 62
    local function total(key, name)
        local i = #page.sums
        local t = CreateFrame("Button", nil, page)
        t:SetSize(wide, tall)
        t:SetPoint("TOPLEFT", i * (wide + 8), flat and -42 or -30)
        local box = W.Inset(t)
        box:SetAllPoints()
        box:SetFrameLevel(t:GetFrameLevel())
        t.key = key
        t.name = W.Label(t, "muted")
        t.name:SetPoint("TOPLEFT", 12, -9)
        t.name:SetText(name)
        t.gold = W.Label(t, "heading")
        t.gold:SetPoint("TOPLEFT", t.name, "BOTTOMLEFT", 0, -3)
        t.who = W.Label(t, "muted")
        t.who:SetPoint("TOPLEFT", t.gold, "BOTTOMLEFT", 0, -3)
        t.who:SetPoint("RIGHT", -8, 0)
        t.who:SetWordWrap(false)
        t:SetScript("OnClick", function()
            board.from = board.from ~= key and key or nil
            ns.UpdateWindow()
        end)
        page.sums[i + 1] = t
    end
    total("Hitchhiker", "Hitchhiker")
    for _, src in ipairs(E.SOURCES) do
        if src.prefix then
            total(src.key, src.name)
        end
    end

    local watch = W.Check(page, "Keep listening while I'm logged in", "watch", HH.KeepListening)
    watch:SetPoint("BOTTOMLEFT", 0, 2)
    page.forget = W.Button(page, "Start over", 100, function()
        ns.Earners.Clear()
    end, "danger")
    page.forget:SetPoint("BOTTOMRIGHT", 0, 0)
    page.note = W.Label(page, "muted")
    page.note:SetPoint("BOTTOMLEFT", 0, flat and 40 or 30)
    page.note:SetWidth(width)
    page.note:SetWordWrap(false)
    local scroll
    scroll, page.list = W.Scroll(page, width - (flat and 0 or 26))
    scroll:SetPoint("TOPLEFT", 0, (flat and -42 or -30) - tall - 10)
    scroll:SetPoint("BOTTOMRIGHT", flat and 0 or -26, flat and 64 or 50)
    page.empty = W.Label(page.list, "muted")
    page.empty:SetPoint("TOPLEFT", 0, -4)
    page.empty:SetWidth(width - 30)
    page.empty:SetText("Nobody's count has gone up yet. A driver needs to be heard twice, with a trip in between, and "
        .. "most of them speak every five to nine minutes.")
end

updaters.Earners = function(page)
    page.periods:SetPicked(board.period)
    page.order:SetPicked(board.fast)
    local rows, sums, watched = ns.Earners.Board(board.period, board.fast, board.from)
    for _, t in ipairs(page.sums) do
        local s = sums[t.key]
        t.gold:SetText(s and about(s.gold, s) or "-")
        t.who:SetText(s and people(s.people, "driver", "drivers") .. ", " .. tally(s.trips, s.least) or "nothing yet")
        t:SetAlpha((board.from == nil or board.from == t.key) and 1 or 0.45)
    end
    for i, row in ipairs(rows) do
        local r = page.rows[i] or earnerRow(page, i)
        page.rows[i], r.row = r, row
        r:SetGlyph(row.service or "ride")
        r.name:SetText(("%d.  %s%s"):format(i, HH.Display(row.key), row.you and W.Color("accent", "  you") or ""))
        local src = E.Source(row.from)
        r.sub:SetText(table.concat({ src and src.name or row.from, tally(row.trips, row.least), row.rank },
            "  \194\183  "))
        r.amount:SetText(row.gold > 0 and about(row.gold, row) or "price unknown")
        r.after:SetText(row.rate and about(row.rate, row) .. " an hour" or "heard too briefly")
        r:SetPicked(row.you)
        r:Show()
    end
    for i = #rows + 1, #page.rows do
        page.rows[i]:Hide()
    end
    page.list:SetHeight(math.max(40, #rows * (historyHeight() + 4)))
    page.empty:SetShown(#rows == 0)
    page.note:SetText(("Estimates: trips they announce, at the price they ask. %s heard since %s."):format(
        people(watched, "driver", "drivers"), (date("%b %d", ns.Earners.Since()):gsub(" 0", " "))))
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

local BUILDERS = { Ride = buildRide, Drive = buildDrive, History = buildHistory, Settings = buildSettings,
    Debug = buildDebug, Admin = buildAdmin, Earners = buildEarners }

function ns.UpdateWindow()
    if not window or not window:IsShown() then
        return
    end
    local name = tabNames[tab]
    updaters[name](pages[tab])
    local status = HH.Connected() and W.Color("positive", "Connected")
        or HH.JoinHeld() and W.Color("negative", "Connects after the fight or instance")
        or W.Color("negative", "Not connected")
    local n = D.Counts()
    local outside = E.Count()
    local parts = { status, n.all .. " on duty" }
    if HH.db.settings.elsewhere then
        parts[#parts + 1] = outside .. " elsewhere"
    end
    window.status:SetText(table.concat(parts, "  \194\183  "))
end

--- Open the Ride tab on food and water.
function HH.OrderFood()
    if not (window and window:IsShown() and tab == 1) then
        HH.Toggle(1)
    end
    setOrdering(pages[1], true)
end

local function selectTab(i)
    tab = i
    pickTab(i)
    for j, page in ipairs(pages) do
        page:SetShown(j == i)
    end
    ns.UpdateWindow()
end

-- The window in the look in use: { window, pages, names, pick }.
local windows = W.Copies(function()
    local width, height = size()
    local made = { pages = {}, names = { "Ride", "Drive", "History", "Settings" } }
    window = W.Window("HitchhikerWindow", "Hitchhiker", width, height)
    made.window = window
    W.Movable(window, "windowPoint", window.header)

    if HH.IsDev() then
        table.insert(made.names, "Debug")
    end
    if HH.IsDev() or HH.IsAdmin() then
        table.insert(made.names, "Admin")
    end
    if HH.IsDev() then
        table.insert(made.names, "Earners")
    end
    for i, name in ipairs(made.names) do
        local page = CreateFrame("Frame", nil, window.content)
        page.rows, page.choices, page.listed = {}, {}, {}
        page:SetAllPoints()
        page:Hide()
        BUILDERS[name](page)
        made.pages[i] = page
    end
    made.pick = W.Tabs(window, made.names, selectTab)

    -- The pickup and the request ages move while the window is up.
    local elapsed = 0
    window:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed >= 2 then
            elapsed = 0
            ns.UpdateWindow()
        end
    end)
    window:SetScript("OnShow", function()
        HH.AskDuty()
        ns.UpdateWindow()
    end)
    return made
end)

local function create()
    local made = windows()
    window, pages, tabNames, pickTab = made.window, made.pages, made.names, made.pick
    _G.HitchhikerWindow = window
    W.Place(window, "windowPoint", { "CENTER", UIParent, "CENTER", 0, 40 })
    selectTab(math.min(tab or 1, #pages))
end

-- Another look: the same tab, place and words in the other window.
HH.On("Theme", function()
    if not window then
        return
    end
    local old, was, shown = window, pages[1], window:IsShown()
    old:Hide()
    create()
    local ride = pages[1]
    ride.to:SetText(was.to:GetText())
    ride.list.named = was.list.named
    if was.map.map then
        ride.map:Open(was.map.map)
    end
    ride.list:Hide()
    ride.trip.fare:SetText(was.trip.fare:GetText())
    ride.order.fare:SetText(was.order.fare:GetText())
    if shown then
        window:Show()
    end
end)

--- Open the window on a tab (1 Ride, 2 Drive, 3 History, 4 Settings), or close it if it's up on that tab.
function HH.Toggle(i)
    if not window then
        create()
    end
    i = i or tab
    if window:IsShown() and tab == i then
        window:Hide()
        return
    end
    window:Show()
    selectTab(i)
end

--- What the ways in from the minimap and /hh open: the tour for a new player, once, else the window.
function HH.Open(i)
    if i == 1 and not HH.db.settings.welcomed then
        HH.Welcome()
    else
        HH.Toggle(i)
    end
end

--- Open the Ride tab on the best match for `text`.
function HH.GoTo(text)
    local found = L.Find(text, 1)[1]
    if not found then
        W.Result(false, ("There's no place called \"%s\"."):format(HH.Clean(text)))
        return
    end
    if not (window and window:IsShown() and tab == 1) then
        HH.Toggle(1)
    end
    setDest(pages[1], found.kind == "flight" and L.Exact(found.place) or found.place)
end

--- Open the Ride tab on `place` by `service`, from `seller` (a key, when they're not on Hitchhiker): a map marker.
function HH.GoThere(place, service, seller)
    if not (window and window:IsShown() and tab == 1) then
        HH.Toggle(1)
    end
    setDest(pages[1], place, service, seller)
end

HH.On("Changed", ns.UpdateWindow)
HH.On("Duty", ns.UpdateWindow)
HH.On("Trip", ns.UpdateWindow)
HH.On("Log", function()
    if window and window:IsShown() and tabNames[tab] == "Debug" then
        ns.UpdateWindow()
    end
end)
HH.On("Network", function()
    if window and window:IsShown() and tabNames[tab] == "Admin" then
        ns.UpdateWindow()
    end
end)

local HELP = {
    "/hh  open the window",
    "/hh to Booty Bay  how to get there",
    "/hh food  order food and water",
    "/hh tour  how it works, and the looks",
    "/hh stop  stop the arrow that takes you somewhere on your own",
    "/hh drive  go on or off duty",
    "/hh cancel  call off your ride",
    "/hh unblock First Surname  unblock a player",
}

SLASH_HITCHHIKER1, SLASH_HITCHHIKER2 = "/hitchhiker", "/hh"
SlashCmdList.HITCHHIKER = function(msg)
    local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    cmd = cmd:lower()
    if cmd == "" then
        HH.Open(1)
    elseif cmd == "welcome" or cmd == "tour" then
        HH.Welcome()
    elseif cmd == "drive" then
        HH.db.settings.driving = not HH.db.settings.driving
        HH.Print(HH.db.settings.driving and "You're on duty: new requests pop up." or "You're off duty.")
        HH.UpdateDuty()
        if HH.db.settings.driving then
            HH.ShowWaitingRequests()
        end
        HH.Fire("Changed")
    elseif cmd == "to" and rest ~= "" then
        HH.GoTo(rest)
    elseif cmd == "food" or cmd == "water" then
        HH.OrderFood()
    elseif cmd == "stop" then
        HH.Travel(nil)
    elseif cmd == "cancel" then
        W.Result(HH.Cancel())
    elseif cmd == "unblock" and rest ~= "" then
        local key = HH.Key(rest)
        if key and HH.IsBlocked(key) then
            HH.Unblock(key)
            HH.Print(HH.Display(key) .. " is unblocked.")
        else
            HH.Print("Nobody by that name is blocked.")
        end
    else
        for _, line in ipairs(HELP) do
            HH.Print(line)
        end
    end
end
