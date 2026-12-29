-- Hitchhiker/UI/MapPins.lua
-- Who can take you where, on the maps: a round marker at every place a Mage or a Warlock offers right now
-- (Elsewhere.lua's E.Stops): a small gold-rimmed portal, violet for a summon, blue for a Mage's, both turning in it
-- where both do, with the best price on a tag behind it.
--
--   World map    on every map from a zone to all of Azeroth; places too close to tell apart share a marker. Hover one
--                for everyone there, click it for a card to book from. A round button in the map's top left corner,
--                under the game's and other addons', turns the markers on and off, and says so beside it while there
--                are none because another service hasn't been heard yet.
--   Flight map   the same behind the flight points themselves, so you can weigh a summon against the flight. The card
--                stands beside the map, for the flight point you last pointed at, or before that the one where the
--                summon saves you most.
--
-- The card has one big button that asks the best offer the way that seller takes it: on Hitchhiker, booked with their
-- own addon, or a whisper. The others are under it: click one to pick it instead.
--
-- Everything here is drawn over the game's own frames and never takes their clicks: the flight points work as always.

local _, ns = ...
local HH, W = ns.HH, ns.W
local S, E, M, B = ns.Services, ns.Elsewhere, ns.Routes, ns.Booking

-- The markers wear the game map's own colours, whatever the window's look: they sit on its paint.
local TINT = { summon = { 0.59, 0.43, 1 }, portal = { 0.24, 0.78, 1 } }
local PRICE = { 1, 0.91, 0.7 }
local NEAR = 1500 -- yards from a flight point that a place still belongs to it
local WORTH = 60 -- seconds a summon has to save over the flight to be suggested by itself
local PEOPLE = 6 -- lines in a tooltip
local OTHERS = 4 -- more offers on a card
local SIZE = 30 -- of a marker
local TAG, CAP = 27, 20.25 -- the tag strip's height with its shadow, and how much of its width each end takes
local TURN = 0.5 -- radians a second the portal turns
local MAPS = { true, true, true } -- C_Map's map types with places to show: the world, a continent, a zone
local TOGETHER = 22 -- closer than this on screen, two places are one marker

local function money(copper)
    return copper == 0 and "free" or copper and HH.Money(copper) or "ask"
end

local function from(row)
    return row.person and (row.person.from == "chat" and "in " .. row.person.source or "on " .. row.person.source)
        or "on Hitchhiker"
end

-- Where `p` (one of a stop's people) takes you.
local function goal(p)
    return p.portal and S.City(p.portal) or p.row.to
end

local function better(a, b)
    if (a.row.busy or false) ~= (b.row.busy or false) then
        return not a.row.busy
    end
    return (a.price or math.huge) < (b.price or math.huge)
end

---------------------------------------------------------------------------
-- A marker
---------------------------------------------------------------------------

-- One layer of a marker, centred.
local function layer(f, texture, size, level, sub, add)
    local t = f:CreateTexture(nil, level, nil, sub)
    t:SetTexture(HH.MEDIA .. texture)
    t:SetSize(size, size)
    t:SetPoint("CENTER")
    if add then
        t:SetBlendMode("ADD")
    end
    return t
end

-- The price in the look's type, and always the map's own colour.
local function letter(f)
    f.price:SetFontObject(ns.Theme.Font("small"))
    if W.Flat() then
        f.price:SetFont(HH.MEDIA .. "Inter-Bold.ttf", 11, "")
    end
    f.price:SetTextColor(PRICE[1], PRICE[2], PRICE[3])
end

-- A marker: a portal in a gold rim with a price tag behind it. `hollow` leaves the middle to an icon of the game's.
local function createPin(parent, hollow)
    local f = CreateFrame("Button", nil, parent)
    f:SetSize(SIZE, SIZE)
    f.tag = {}
    for i = 1, 3 do -- two round ends and what's between them
        local t = f:CreateTexture(nil, "BACKGROUND", nil, 1)
        t:SetTexture(HH.MEDIA .. "pin-tag")
        t:SetHeight(TAG)
        t:SetTexCoord(({ 0, 0.375, 0.625 })[i], ({ 0.375, 0.625, 1 })[i], 0, 1)
        f.tag[i] = t
    end
    f.tag[1]:SetWidth(CAP)
    f.tag[3]:SetWidth(CAP)
    f.tag[2]:SetPoint("LEFT", f.tag[1], "RIGHT")
    f.tag[3]:SetPoint("LEFT", f.tag[2], "RIGHT")
    f.price = W.Label(f, "small")
    letter(f)

    local shade = layer(f, "portal-glow", SIZE * 1.5, "BACKGROUND", 2)
    shade:SetPoint("CENTER", 0, -2)
    shade:SetVertexColor(0, 0, 0, 0.8)
    f.well = layer(f, "pin-well", SIZE, "BORDER", 0)
    f.swirls = { layer(f, "portal-swirl", SIZE * 0.84, "BORDER", 1, true),
        layer(f, "portal-swirl", SIZE * 0.84, "BORDER", 2, true) }
    layer(f, "pin-rim", SIZE, "ARTWORK", 0)
    if not hollow then
        f.glyph = layer(f, "summon", 16, "OVERLAY", 0)
        layer(f, "pin-rim", SIZE, "HIGHLIGHT", 0, true):SetAlpha(0.6)
    end
    f:SetScript("OnUpdate", function(self)
        if HH.db.settings.motion then
            local turn = GetTime() * TURN
            self.swirls[1]:SetRotation(turn)
            self.swirls[2]:SetRotation(1.2 - turn)
        end
    end)
    return f
end

local INSIDE = SIZE / 2 + 3 -- from a marker's middle to where the price starts
local EDGE = 9 -- the tag past the price
local SHADOW = 5 -- of the strip's ends that is only shadow

local function showPin(f, stop)
    local first = stop.people[1].row.service
    local both = stop.services.portal and stop.services.summon
    local other = first == "portal" and "summon" or "portal"
    local tint, second = TINT[first], TINT[other]
    f.well:SetVertexColor(tint[1], tint[2], tint[3])
    local shine = f.glyph and 0.5 or 1 -- our own icon is thin: the portal steps back for it
    f.swirls[1]:SetVertexColor(tint[1], tint[2], tint[3], shine)
    f.swirls[2]:SetVertexColor(second[1], second[2], second[3], shine)
    f.swirls[2]:SetShown(both or false)
    if f.glyph then
        f.glyph:SetTexture(HH.MEDIA .. first)
    end
    f.price:SetText(money(stop.price))
    f.width = INSIDE + f.price:GetStringWidth() + EDGE -- of the tag, from the marker's middle
    f:SetAlpha(stop.busy and 0.6 or 1)
    f.stop = stop
    f:Show()
end

-- Hangs the tag on marker `f`: out to one side ("RIGHT", "LEFT"), "BELOW" it, or nowhere (nil).
local function hang(f, side)
    for _, t in ipairs(f.tag) do
        t:SetShown(side ~= nil)
    end
    f.price:SetShown(side ~= nil)
    if not side then
        return
    end
    local width = side == "BELOW" and f.price:GetStringWidth() + EDGE * 2 or f.width
    f.tag[2]:SetWidth(math.max(0.1, width + SHADOW * 2 - CAP * 2))
    f.tag[1]:ClearAllPoints()
    f.price:ClearAllPoints()
    if side == "BELOW" then
        f.tag[1]:SetPoint("LEFT", f, "BOTTOM", -width / 2 - SHADOW, -6)
        f.price:SetPoint("CENTER", f, "BOTTOM", 0, -5)
    else
        f.tag[1]:SetPoint("LEFT", f, "CENTER", (side == "LEFT" and -width or 0) - SHADOW, -1)
        f.price:SetPoint(side == "LEFT" and "RIGHT" or "LEFT", f, "CENTER", side == "LEFT" and -INSIDE or INSIDE, 0)
    end
end

-- Hangs each marker's price where it covers nothing: right, left, else under it, or nowhere when it's packed. `pins`:
-- the ones shown, each with at = { x, y }, up the screen. `blocks`: other spots to keep clear, the same.
local SIDES = { "RIGHT", "LEFT", "BELOW" }
local function settle(pins, blocks)
    local taken = {}
    local function block(p, half)
        taken[#taken + 1] = { p.x - half, p.x + half, p.y - half, p.y + half }
    end
    for _, f in ipairs(pins) do
        block(f.at, SIZE / 2)
    end
    for _, p in ipairs(blocks or {}) do
        block(p, 8)
    end
    for _, f in ipairs(pins) do
        local x, y, side = f.at.x, f.at.y, nil
        local half = f.price:GetStringWidth() / 2 + EDGE
        local boxes = {
            RIGHT = { x + SIZE / 2, x + f.width, y - 9, y + 9 },
            LEFT = { x - f.width, x - SIZE / 2, y - 9, y + 9 },
            BELOW = { x - half, x + half, y - SIZE / 2 - 15, y - SIZE / 2 },
        }
        for _, try in ipairs(SIDES) do
            local box, free = boxes[try], true
            for _, t in ipairs(taken) do
                free = free and (box[1] >= t[2] or box[2] <= t[1] or box[3] >= t[4] or box[4] <= t[3])
            end
            if free then
                taken[#taken + 1], side = box, try
                break
            end
        end
        hang(f, side)
    end
end

-- Everyone at `stop`, as lines of the game's tooltip.
local function peopleLines(stop)
    for i, p in ipairs(stop.people) do
        if i > PEOPLE then
            GameTooltip:AddLine(("and %d more"):format(#stop.people - PEOPLE), 0.7, 0.7, 0.7)
            break
        end
        local c = W.Theme()[p.row.service]
        local what = p.row.service == "portal" and "Portal" or "Summon"
        GameTooltip:AddDoubleLine(("%s by %s"):format(stop.places and what .. " to " .. HH.ShortName(goal(p)) or what,
            HH.Display(p.row.key)), money(p.price) .. (p.row.busy and ", busy" or ""), c[1], c[2], c[3], 1, 1, 1)
        GameTooltip:AddLine("  " .. from(p.row) .. (p.row.pace and ", usually " .. HH.Duration(p.row.pace) or ""), 0.7,
            0.7, 0.7)
        local about = ns.Elsewhere.About(p.row.key, p.row.service)
        if about then
            GameTooltip:AddLine("  " .. about, 0.7, 0.7, 0.7, true)
        end
    end
end

---------------------------------------------------------------------------
-- The card
---------------------------------------------------------------------------

--- Ask `p` (one of a stop's people) to take you there: a request on Hitchhiker, a booking with their own addon, or a
-- whisper with the words ready. True, or false and why not.
function HH.Book(p)
    local row, fare, to = p.row, p.price or S.USUAL, goal(p)
    if row.person then
        if B.Can(row.person, p.price) and HH.Ride() then
            return false, "You already have a ride going."
        end
        return B.Buy(row.person, { service = row.service, to = to, portal = p.portal, fare = S.USUAL }, p.price)
    elseif fare > (HH.Readable(GetMoney()) or 0) then
        return false, ("You only have %s."):format(HH.Money(GetMoney()))
    end
    return HH.Request(fare, to, row.service)
end

-- Another offer on a card: who (and where to) on the left, the price on the right.
local function otherRow(card, i)
    local r = CreateFrame("Button", nil, card)
    r:SetHeight(20)
    r:SetPoint("LEFT", 38, 0)
    r:SetPoint("RIGHT", -8, 0)
    local wash = r:CreateTexture(nil, "HIGHLIGHT")
    wash:SetAllPoints()
    wash:SetColorTexture(1, 1, 1, 0.1)
    r.price = W.Label(r, "small", "RIGHT")
    r.price:SetPoint("RIGHT", -8, 0)
    r.name = W.Label(r, "muted")
    r.name:SetPoint("LEFT", 8, 0)
    r.name:SetPoint("RIGHT", r.price, "LEFT", -8, 0)
    r.name:SetWordWrap(false)
    r:SetScript("OnClick", function(self)
        card.key = self.key
        card:Draw()
    end)
    card.others[i] = r
    return r
end

local function id(p) -- one of a stop's people, to find again after an update
    return p.row.key .. " " .. p.row.service .. " " .. HH.ShortName(goal(p))
end

local function drawCard(card)
    local th, stop, best = W.Theme(), card.stop, nil
    for _, p in ipairs(stop.people) do
        best = best or not p.row.busy and p or nil
        if id(p) == card.key then
            best = p
            break
        end
    end
    best = best or stop.people[1]
    card.key = id(best)
    local service, to = best.row.service, goal(best)
    card.icon:SetTexture(HH.MEDIA .. service)
    card.icon:SetVertexColor(th[service][1], th[service][2], th[service][3])
    card.title:SetText((service == "portal" and "Portal to " or "Summon to ") .. HH.ShortName(to))
    local quick = best.row.seconds and HH.Duration(best.row.seconds):gsub("^%l", string.upper) .. ". " or ""
    card.line:SetText(quick .. card.compare(to))
    local about = { ("%s, %s"):format(HH.Display(best.row.key), from(best.row)) }
    for _, s in ipairs(ns.Elsewhere.Standing(best.row.key, best.row.service)) do
        about[#about + 1] = s[1]
    end
    card.who:SetText(table.concat(about, "  \194\183  "))

    local books = best.row.person and B.Can(best.row.person, best.price)
    local asks = best.price and HH.Money(best.price) or "ask the price"
    if best.row.person and not books then
        card.book:SetText("Whisper \194\183 " .. asks)
        card.book:SetEnabled(true)
    elseif HH.Ride() then
        card.book:SetText("You have a ride going")
        card.book:SetEnabled(false)
    else
        card.book:SetText(("%s \194\183 %s"):format(books and "Book on " .. best.row.person.source or "Request", asks))
        card.book:SetEnabled(HH.Connected() and not best.row.busy)
    end

    local n, y = 0, 14 + card.title:GetStringHeight() + 6 + card.line:GetStringHeight() + 5
        + card.who:GetStringHeight() + 12
    card.book:ClearAllPoints()
    card.book:SetPoint("TOPLEFT", 46, -y)
    y = y + card.book:GetHeight() + 12
    for _, p in ipairs(stop.people) do
        if p ~= best and n < OTHERS then
            n = n + 1
            local r = card.others[n] or otherRow(card, n)
            r.key = id(p)
            r.name:SetText(HH.Display(p.row.key) .. (stop.places and " to " .. HH.ShortName(goal(p))
                or p.row.service ~= service and (service == "portal" and ", summon" or ", portal") or ""))
            r.price:SetText(p.row.busy and "busy" or money(p.price))
            r:SetEnabled(not p.row.busy)
            r:SetAlpha(p.row.busy and 0.5 or 1)
            r:SetPoint("TOP", 0, -y + 4)
            r:Show()
            y = y + r:GetHeight()
        end
    end
    for i = n + 1, #card.others do
        card.others[i]:Hide()
    end
    card:SetHeight(y + (n > 0 and 6 or 2))
    card:Show()
end

-- A card on `parent`. `compare(place)`: what the trip takes without anyone. `onClose` runs when you close it or book.
local function createCard(name, parent, compare, onClose)
    local card = W.Panel(name, parent, "card")
    card.others, card.compare, card.Draw = {}, compare, drawCard
    card:SetFrameLevel(parent:GetFrameLevel() + 10) -- before anything is put on it
    card:SetWidth(288)
    card:EnableMouse(true)
    card.icon = W.Glyph(card, "summon", 22, W.Theme().summon)
    card.icon:SetPoint("TOPLEFT", 14, -15)
    card.title = W.Label(card, "heading")
    card.title:SetPoint("TOPLEFT", 46, -14)
    card.title:SetPoint("RIGHT", -34, 0)
    card.line = W.Label(card, "small")
    card.line:SetPoint("TOPLEFT", card.title, "BOTTOMLEFT", 0, -6)
    card.line:SetPoint("RIGHT", -14, 0)
    card.who = W.Label(card, "muted")
    card.who:SetPoint("TOPLEFT", card.line, "BOTTOMLEFT", 0, -5)
    card.who:SetPoint("RIGHT", -14, 0)
    card.who:SetWordWrap(false)
    local function close()
        card:Hide()
        if onClose then
            onClose()
        end
    end
    card.book = W.Button(card, "", 228, function()
        for _, p in ipairs(card.stop.people) do
            if id(p) == card.key then
                if W.Result(HH.Book(p)) then
                    close()
                end
                return
            end
        end
    end, "primary")
    card.close = CreateFrame("Button", nil, card)
    card.close:SetSize(24, 24)
    card.close:SetPoint("TOPRIGHT", -6, -8)
    local x = W.Label(card.close, "heading", "CENTER")
    x:SetPoint("CENTER", 0, 1)
    x:SetText("\195\151")
    card.close:SetScript("OnClick", close)
    card:Hide()
    return card
end

---------------------------------------------------------------------------
-- The world map
---------------------------------------------------------------------------

local world -- a frame on the map's canvas that holds the markers
local worldPins = {}
local worldCard
local toggle -- the round button in the map's corner

-- The few words beside the button (nil: none).
local function say(text)
    toggle.note:SetText(text or "")
    toggle.note:SetShown(text ~= nil)
    toggle.noteBack:SetShown(text ~= nil)
end

local function alone(to)
    local seconds = HH.Estimate(nil, to)
    return seconds and "On your own: " .. HH.Duration(seconds) .. "." or "No way there on your own."
end

local worldCards = W.Copies(function()
    local made = createCard("HitchhikerMapCard", WorldMapFrame, alone)
    made:SetFrameStrata("DIALOG")
    made:SetClampedToScreen(true)
    return made
end)

-- Stands the card beside marker `f`, on the side with more room.
local function openCard(f, key)
    worldCard = worldCard or worldCards()
    worldCard.stop, worldCard.key = f.stop, key
    local canvas = WorldMapFrame.ScrollContainer.Child
    local ratio = UIParent:GetEffectiveScale() / worldCard:GetEffectiveScale() -- from the marker's units to the card's
    local x, y = (f:GetCenter())
    local middle = WorldMapFrame.ScrollContainer:GetCenter() * WorldMapFrame.ScrollContainer:GetEffectiveScale()
    local right = x * f:GetEffectiveScale() < middle
    x, y = f.at.x * ratio, f.at.y * ratio
    worldCard:ClearAllPoints()
    worldCard:SetPoint(right and "TOPLEFT" or "TOPRIGHT", canvas, "TOPLEFT",
        x + (right and 1 or -1) * (SIZE / 2 + 8) * ratio, y + SIZE / 2 * ratio)
    worldCard:Draw()
end

local function worldPin(i)
    local f = worldPins[i]
    if not f then
        f = createPin(world)
        f:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        f:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(self.stop.places and self.stop.places .. " places" or self.stop.to.text)
            peopleLines(self.stop)
            GameTooltip:AddLine("Click to book. Right-click for the Ride tab.", 0.7, 0.7, 0.7)
            GameTooltip:Show()
        end)
        f:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
        f:SetScript("OnClick", function(self, button)
            GameTooltip:Hide()
            local best = self.stop.people[1]
            if button == "RightButton" then
                HH.GoThere(goal(best), best.row.service, best.row.key)
            elseif worldCard and worldCard:IsShown() and worldCard.stop == self.stop then
                worldCard:Hide()
            else
                openCard(self)
            end
        end)
        worldPins[i] = f
    end
    return f
end

-- Adds what `stop` offers to `other`'s: too close to it on this map for a marker of its own.
local function join(other, stop)
    if not other.places then -- a new one: E.Stops' stays as it is
        other = { to = other.to, people = { unpack(other.people) }, services = { portal = other.services.portal,
            summon = other.services.summon }, places = 1 }
    end
    other.places = other.places + 1
    for _, p in ipairs(stop.people) do
        table.insert(other.people, p)
    end
    for service in pairs(stop.services) do
        other.services[service] = true
    end
    table.sort(other.people, better)
    other.price, other.busy = other.people[1].price, other.people[1].row.busy or false
    return other
end

-- Puts `stop` in `places` ({ x, y, stop }) at `x`, `y`, or with one that's already almost there.
local function gather(places, stop, x, y)
    for _, p in ipairs(places) do
        if (p.x - x) ^ 2 + (p.y - y) ^ 2 < TOGETHER ^ 2 then
            p.stop = join(p.stop, stop)
            return
        end
    end
    places[#places + 1] = { x = x, y = y, stop = stop }
end

--- The markers, for the Ride tab's map (PickMap.lua).
ns.Pins = { New = createPin, Show = showPin, Settle = settle, Gather = gather, Tip = peopleLines, Goal = goal,
    Letter = letter }

local function updateWorld()
    if not (world and WorldMapFrame:IsShown()) then
        return
    end
    local shown, places, waiting = {}, {}, nil
    local mapID = WorldMapFrame:GetMapID()
    local info = mapID and C_Map.GetMapInfo(mapID)
    if HH.db.settings.worldOffers and info and MAPS[info.mapType] then
        local canvas = WorldMapFrame.ScrollContainer.Child
        local w, h = canvas:GetSize()
        -- The canvas grows as you zoom in; the markers keep their size on screen.
        local scale = UIParent:GetEffectiveScale() / canvas:GetEffectiveScale()
        world.scale = canvas:GetEffectiveScale()
        HH.RaiseOnMap(world, 20)
        for _, stop in ipairs(E.Stops(HH.Here())) do
            local x, y = HH.OnWorldMap(stop.to, mapID)
            if x then
                gather(places, stop, x * w / scale, -y * h / scale)
            end
        end
        for i, at in ipairs(places) do
            local f = worldPin(i)
            shown[i], f.at = f, at
            f:SetScale(scale)
            f:ClearAllPoints()
            f:SetPoint("CENTER", canvas, "TOPLEFT", at.x, at.y)
            showPin(f, at.stop)
        end
        settle(shown)
        if not shown[1] then
            waiting = select(2, HH.ListenStatus())
        end
    end
    say(waiting)
    for i = #shown + 1, #worldPins do
        worldPins[i]:Hide()
    end
    if worldCard and worldCard:IsShown() then -- still there?
        for _, f in ipairs(shown) do
            for _, p in ipairs(f.stop.people) do
                if id(p) == worldCard.key then
                    openCard(f, worldCard.key)
                    return
                end
            end
        end
        worldCard:Hide()
    end
end

-- Puts the round button in the first free spot of the column the map's own buttons and other addons' stand in, from the
-- top. Not simply under the lowest: another addon does that, and the two would chase each other down the map.
local function placeToggle()
    local container = WorldMapFrame.ScrollContainer
    local scale = toggle:GetEffectiveScale()
    local left, top = container:GetLeft(), container:GetTop()
    if not (left and top) then
        return
    end
    left, top = left * container:GetEffectiveScale() / scale, top * container:GetEffectiveScale() / scale
    local taken = {}
    for _, parent in ipairs({ WorldMapFrame, container }) do
        for _, f in ipairs({ parent:GetChildren() }) do
            if f ~= toggle and not f:IsForbidden() and f:IsShown() and f:GetLeft() then
                local k = f:GetEffectiveScale() / scale
                local width, height = f:GetWidth() * k, f:GetHeight() * k
                local y = top - f:GetTop() * k
                if width >= 12 and width <= 60 and height >= 12 and height <= 60 and y + height > 0
                    and math.abs(f:GetLeft() * k - left) < 40 then
                    taken[#taken + 1] = { y, y + height }
                end
            end
        end
    end
    table.sort(taken, function(a, b)
        return a[1] < b[1]
    end)
    local y = 2
    for _, t in ipairs(taken) do
        if t[1] < y + toggle:GetHeight() - 4 and t[2] > y + 4 then -- their art has a margin
            y = t[2]
        end
    end
    toggle:ClearAllPoints()
    toggle:SetPoint("TOPLEFT", container, "TOPLEFT", 3, -y)
end

local function paintToggle()
    local on = HH.db.settings.worldOffers
    toggle.icon:SetDesaturated(not on)
    toggle.icon:SetAlpha(on and 1 or 0.45)
end

local function toggleTip(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Hitchhiker")
    GameTooltip:AddLine(HH.db.settings.worldOffers and "Click to hide who can take you where."
        or "Click to show who can take you where.", 1, 1, 1, true)
    local waiting = HH.db.settings.worldOffers and HH.ListenStatus()
    if waiting then
        GameTooltip:AddLine(waiting, 1, 0.82, 0, true)
    end
    GameTooltip:AddLine("Right-click to open Hitchhiker.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
end

-- Looks like the game's own round map buttons, whatever the window's theme.
local function createToggle()
    toggle = CreateFrame("Button", "HitchhikerMapButton", WorldMapFrame)
    toggle:SetSize(32, 32)
    toggle:SetFrameStrata("HIGH")
    toggle:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local back = toggle:CreateTexture(nil, "BACKGROUND")
    back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    back:SetSize(25, 25)
    back:SetPoint("TOPLEFT", 3, -4)
    toggle.icon = toggle:CreateTexture(nil, "ARTWORK")
    toggle.icon:SetTexture(HH.MEDIA .. "icon")
    toggle.icon:SetSize(20, 20)
    toggle.icon:SetPoint("TOPLEFT", 7, -6)
    local border = toggle:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(54, 54)
    border:SetPoint("TOPLEFT")
    toggle:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")
    toggle.note = toggle:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    toggle.note:SetPoint("LEFT", toggle, "RIGHT", 8, 0)
    toggle.noteBack = toggle:CreateTexture(nil, "BACKGROUND")
    toggle.noteBack:SetColorTexture(0, 0, 0, 0.7)
    toggle.noteBack:SetPoint("TOPLEFT", toggle.note, -6, 5)
    toggle.noteBack:SetPoint("BOTTOMRIGHT", toggle.note, 6, -5)
    toggle:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            HH.Toggle(1)
            return
        end
        HH.db.settings.worldOffers = not HH.db.settings.worldOffers
        HH.UpdateMaps()
        ns.UpdateWindow() -- the same switch is on the Settings tab
        toggleTip(self)
    end)
    toggle:SetScript("OnEnter", toggleTip)
    toggle:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    paintToggle()
end

local function setupWorld()
    if world or not (WorldMapFrame and WorldMapFrame.ScrollContainer) then
        return
    end
    local canvas = WorldMapFrame.ScrollContainer.Child
    world = CreateFrame("Frame", nil, canvas)
    world:SetAllPoints()
    createToggle()
    hooksecurefunc(WorldMapFrame, "OnMapChanged", function()
        -- OpenMap changes the map underneath as you move about its picture: the card stays while its marker does.
        if worldCard and not (_G.OpenMapAPI and _G.OpenMapAPI.IsStitched and _G.OpenMapAPI.IsStitched()) then
            worldCard:Hide()
        end
        updateWorld()
    end)
    local function opened()
        HH.AskDuty()
        updateWorld()
        placeToggle()
        C_Timer.After(0, function() -- again once the others have put theirs, and OpenMap its picture
            updateWorld()
            placeToggle()
        end)
    end
    WorldMapFrame:HookScript("OnShow", opened)
    WorldMapFrame:HookScript("OnHide", function()
        if worldCard then
            worldCard:Hide()
        end
    end)
    local elapsed = 0
    world:SetScript("OnUpdate", function(_, dt) -- zooming, and prices and people as they come and go
        elapsed = elapsed + dt
        if elapsed >= 5 or elapsed >= 0.1 and world.scale ~= canvas:GetEffectiveScale() then
            elapsed = 0
            updateWorld()
        end
    end)
    if WorldMapFrame:IsShown() then
        opened()
    end
end

---------------------------------------------------------------------------
-- The flight map
---------------------------------------------------------------------------

local taxiPins = {}
local card -- the suggestion beside the flight map
local flights -- M.FlightsFrom where you are: the flight point's name -> { seconds, place }
local offers = {} -- TaxiButton's number -> { stop, index, name, fly (seconds, nil when you can't) }
local closed -- you closed the card: it stays away until the next flight map

local taxiCards = W.Copies(function()
    local made = createCard("HitchhikerFlightCard", TaxiFrame, function()
        return card.offer.fly and "Flying: " .. HH.Duration(card.offer.fly) .. "." or "You can't fly there."
    end, function()
        closed = true
    end)
    -- Wuber puts a card of its own at the top.
    made:SetPoint("TOPLEFT", TaxiFrame, "TOPRIGHT", 8, E.API() and -140 or 0)
    return made
end)

local function showCard(offer)
    if closed or not offer or offer.stop.busy then
        return
    end
    card = card or taxiCards()
    if not card.offer or card.offer.index ~= offer.index then
        card.key = nil -- another flight point: its best offer
    end
    card.offer, card.stop = offer, offer.stop
    card:Draw()
end

local function updateTaxi()
    if not (TaxiFrame and TaxiFrame:IsShown()) then
        return
    end
    wipe(offers)
    local here = HH.Here()
    local nodes, blocks = {}, {}
    for i = 1, HH.db.settings.mapOffers and NumTaxiNodes() or 0 do
        local kind, button = TaxiNodeGetType(i), _G["TaxiButton" .. i]
        local name = HH.Readable(TaxiNodeName(i))
        if kind == "CURRENT" and not flights then
            flights = M.FlightsFrom(name) or {}
        end
        if button and button:IsShown() then
            local x, y = button:GetCenter()
            blocks[#blocks + 1] = x and { x = x, y = y } or nil
            nodes[#nodes + 1] = { index = i, name = name, kind = kind, button = button }
        end
    end
    -- Each place goes to the flight point nearest to it.
    for _, stop in ipairs(nodes[1] and E.Stops(here) or {}) do
        local best, away
        for _, node in ipairs(nodes) do
            local flight = flights and flights[node.name]
            local yards = flight and flight.place and HH.Yards(flight.place, stop.to)
            if yards and yards <= NEAR and (not away or yards < away) then
                best, away = node, yards
            end
        end
        if best and best.kind ~= "CURRENT" then
            local had = offers[best.index]
            if not had or had.stop.busy and not stop.busy or had.stop.busy == stop.busy
                and (stop.price or math.huge) < (had.stop.price or math.huge) then
                offers[best.index] = { stop = stop, index = best.index, name = best.name, button = best.button,
                    fly = best.kind == "REACHABLE" and flights[best.name].seconds or nil }
            end
        end
    end
    local shown, most, saves = {}, nil, WORTH
    for _, node in ipairs(nodes) do
        local offer = offers[node.index]
        if offer then
            local f = taxiPins[#shown + 1] or createPin(TaxiRouteMap, true)
            taxiPins[#shown + 1], shown[#shown + 1] = f, f
            f:EnableMouse(false)
            f:SetFrameLevel(TaxiRouteMap:GetFrameLevel() + 1)
            offer.button:SetFrameLevel(TaxiRouteMap:GetFrameLevel() + 3) -- the game's icon stays on top, bright
            f:ClearAllPoints()
            f:SetPoint("CENTER", offer.button)
            local x, y = offer.button:GetCenter()
            f.at = { x = x, y = y }
            showPin(f, offer.stop)
            local seconds = offer.stop.people[1].row.seconds
            local saved = offer.fly and seconds and not offer.stop.busy and offer.fly - seconds or 0
            if saved >= saves then
                most, saves = offer, saved
            end
        end
    end
    settle(shown, blocks)
    for i = #shown + 1, #taxiPins do
        taxiPins[i]:Hide()
    end
    if card and card:IsShown() then
        local now = offers[card.offer.index]
        if now then
            showCard(now)
        else
            card:Hide()
        end
    else
        showCard(most)
    end
end

local function setupTaxi()
    if not TaxiFrame then
        return
    end
    TaxiFrame:HookScript("OnShow", function()
        flights, closed = nil, false
        if card then
            card:Hide()
        end
        HH.AskDuty()
        updateTaxi()
    end)
    hooksecurefunc("TaxiNodeOnButtonEnter", function(button)
        local offer = offers[button:GetID()]
        if offer then
            peopleLines(offer.stop)
            GameTooltip:Show()
            showCard(offer)
        end
    end)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

--- Draws both maps' markers again (a setting changed).
function HH.UpdateMaps()
    updateWorld()
    updateTaxi()
    if card and not HH.db.settings.mapOffers then
        card:Hide()
    end
    if toggle then
        paintToggle()
    end
end

HH.On("Duty", HH.UpdateMaps)

-- Another look: the open cards are drawn again in it the next time they're asked for.
HH.On("Theme", function()
    for _, open in ipairs({ worldCard or false, card or false }) do
        if open then
            open:Hide()
        end
    end
    worldCard, card = nil, nil
    for _, pins in ipairs({ worldPins, taxiPins }) do
        for _, f in ipairs(pins) do
            letter(f)
        end
    end
    HH.UpdateMaps()
end)

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(_, event, name)
    if event == "PLAYER_LOGIN" then
        setupWorld()
        setupTaxi()
    elseif name == "Blizzard_WorldMap" then
        setupWorld()
    end
end)
