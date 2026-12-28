-- Hitchhiker/Trade.lua
-- Paying the driver: an ordinary trade between the two of you. Hitchhiker opens it (Pay on the ride card), and a strip
-- under the trade window says what to type, counts what's in against the fare as you type, and warns when the trade is
-- with someone else. You type the gold and both of you press the game's Trade button: Forever lets no addon put gold
-- in a trade (C_TradeInfo.SetTradeMoney is ADDON_ACTION_FORBIDDEN, even from a click) or accept one.
--
-- For a summon or a portal it also says what flying the same way costs.
--
-- For food and water the strip also counts what's in the trade against the order, on both sides, and the trade that
-- pays for it ends the delivery.
--
-- When a trade with your ride partner completes, the gold that changed hands counts toward the fare on both sides
-- (anything over it is the tip). Read from the trade window while it's open, since it's empty by the time the game
-- says the trade completed.

local _, ns = ...
local HH = ns.HH

HH.TIPS = { 10, 20 } -- percent, suggested

local bar -- the strip under the trade window
local partnerTrade = false -- the ride the open trade is for: it's with that ride's partner
local flight -- what flying the open trade's trip costs, in words, or nil
local given, received = 0, 0 -- the open trade's gold, as last seen
local TRADE_SLOTS = 6

-- Whom `ride` is paid to and by: a crew elsewhere may collect through one of their own, once they're in your group.
local function other(ride)
    return ride.payee and HH.PartyUnit(ride.payee) and ride.payee or ride.partner
end
HH.Payee = other

local function money(fn)
    return HH.Readable(fn and fn()) or 0
end

--- Open a trade with your ride partner. They have to be in your party or targeted, and close by.
-- On a test ride (developer mode, you driving yourself) there's nobody to trade: both seats count the fare paid.
function HH.Pay()
    local ride = HH.Ride()
    if not ride or not ride.partner then
        return false, "You have no ride."
    end
    if ride.test and HH.test then
        HH.Paid(ride.fare, HH.state)
        HH.Paid(ride.fare, HH.test)
        return true
    end
    local who = other(ride)
    local unit = HH.PartyUnit(who)
    if not unit and UnitExists("target") and HH.UnitKey("target") == who then
        unit = "target"
    end
    if not unit then
        return false, "Group up with or target " .. HH.Display(who) .. " to trade."
    end
    InitiateTrade(unit)
    return true
end

--- What's left of the fare on `ride`, in copper.
function HH.Owed(ride)
    return math.max(0, (ride.fare or 0) - (ride.paid or 0))
end

--- `owed` plus `percent` of the whole `fare` as a tip, rounded to whole silver.
function HH.WithTip(owed, fare, percent)
    return owed + math.floor(fare * percent / 100 / 100 + 0.5) * 100
end

-- `copper` the way the trade window's three boxes take it: "90 in silver", "1 in gold, 20 in silver".
local function boxes(copper)
    local parts = {}
    for _, box in ipairs({ { math.floor(copper / 10000), "gold" }, { math.floor(copper / 100) % 100, "silver" },
        { copper % 100, "copper" } }) do
        if box[1] > 0 then
            parts[#parts + 1] = box[1] .. " in " .. box[2]
        end
    end
    return table.concat(parts, ", ")
end

--- What flying costs instead of the summon or portal `ride`, against its fare: "The flight costs about 7s 10c, 82s
--- 90c less." Nil when it's another service, you're the one paid, or no flight goes there. The price is the one before
--- any reputation discount.
function HH.FlightText(ride)
    if ride.role ~= "rider" or ride.service ~= "summon" and ride.service ~= "portal" or not ride.from.map
        or (ride.fare or 0) == 0 then
        return nil
    end
    local plan = ns.Routes.Plan(ride.from, ride.to)
    if not plan or plan.copper == 0 then
        return nil
    end
    local more = ride.fare - plan.copper
    return ("The flight costs about %s%s."):format(HH.Money(plan.copper), more == 0 and ", the same"
        or (", %s %s"):format(HH.Money(math.abs(more)), more > 0 and "less" or "more"))
end

-- How much conjured water and bread the Mage's side of the open trade holds: "In the trade: 40 of 40 water, 0 of 20
-- bread." Nil when `ride` is no delivery.
local function goods(ride)
    if not ride.order then
        return nil
    end
    local link = ride.role == "rider" and GetTradeTargetItemLink or GetTradePlayerItemLink
    local info = ride.role == "rider" and GetTradeTargetItemInfo or GetTradePlayerItemInfo
    local n = { water = 0, bread = 0 }
    for slot = 1, TRADE_SLOTS do
        local item = HH.Readable(link and link(slot))
        local kind = type(item) == "string" and ns.Services.KindOf(tonumber(item:match("item:(%d+)")))
        if kind then
            n[kind] = n[kind] + (tonumber(HH.Readable((select(3, info(slot))))) or 0)
        end
    end
    local parts = {}
    for _, kind in ipairs(ns.Services.KINDS) do
        if ride.order[kind] > 0 then
            parts[#parts + 1] = ("%d of %d %s"):format(n[kind], ride.order[kind] * ns.Services.STACK, kind)
        end
    end
    return "In the trade: " .. table.concat(parts, ", ") .. "."
end

--- What the strip says for `ride` with `gold` copper in the trade: the line, its colour role, and the line under it.
-- Exact, over (a tip) and short all read differently, and three times the fare gets a warning: that's a typo.
function HH.TradeText(ride, gold)
    local owed, rider = HH.Owed(ride), ride.role == "rider"
    local who = HH.Display(other(ride))
    if owed == 0 then
        return "The fare is paid", "positive", rider and "Anything more is a tip." or "Anything more is a tip for you."
    elseif gold == 0 then
        local tips = {}
        for _, percent in ipairs(HH.TIPS) do
            tips[#tips + 1] = ("%s with a %d%% tip"):format(HH.Money(HH.WithTip(owed, ride.fare, percent)), percent)
        end
        if rider then
            return ("Type %s, then press Trade"):format(boxes(owed)), "title",
                ("%s to %s. Or %s."):format(HH.Money(owed), who, table.concat(tips, ", "))
        end
        return ("%s owes %s"):format(who, HH.Money(owed)), "title", "Nothing in the trade yet."
    elseif gold < owed then
        return ("%s of %s"):format(HH.Money(gold), HH.Money(owed)), "negative",
            ("%s short."):format(HH.Money(owed - gold))
    elseif rider and gold >= owed * 3 then
        return ("%s is a lot more than %s"):format(HH.Money(gold), HH.Money(owed)), "negative",
            "Check the amount before you press Trade."
    elseif gold > owed then
        return ("The fare and a %s tip"):format(HH.Money(gold - owed)), "positive",
            rider and "Press Trade when you're both ready." or "Check it, then press Trade."
    end
    return "That's the fare", "positive", rider and "Press Trade when you're both ready."
        or "Check it, then press Trade."
end

local bars -- gives the strip in the look in use

local function makeBar()
    local W = ns.W
    local made = W.Panel(nil, TradeFrame, "card")
    made:SetPoint("TOPLEFT", TradeFrame, "BOTTOMLEFT", 0, -6)
    made:SetPoint("TOPRIGHT", TradeFrame, "BOTTOMRIGHT", 0, -6)
    made.line = W.Label(made, "heading", "CENTER")
    made.line:SetPoint("TOPLEFT", 14, -12)
    made.line:SetPoint("TOPRIGHT", -14, -12)
    made.note = W.Label(made, "muted", "CENTER")
    made.note:SetPoint("TOPLEFT", made.line, "BOTTOMLEFT", 0, -5)
    made.note:SetPoint("TOPRIGHT", made.line, "BOTTOMRIGHT", 0, -5)
    made.extra = W.Label(made, "muted", "CENTER")
    made.extra:SetPoint("TOPLEFT", made.note, "BOTTOMLEFT", 0, -5)
    made.extra:SetPoint("TOPRIGHT", made.note, "BOTTOMRIGHT", 0, -5)
    return made
end

local function showBar(line, role, note, extra)
    if not TradeFrame then
        return
    end
    bars = bars or ns.W.Copies(makeBar)
    bar = bar or bars()
    bar.line:SetText(ns.W.Color(role, line))
    bar.note:SetText(note)
    bar.extra:SetText(extra or "")
    bar:SetHeight(12 + bar.line:GetStringHeight() + 5 + bar.note:GetStringHeight()
        + (extra and 5 + bar.extra:GetStringHeight() or 0) + 12)
    bar:Show()
end

local function refresh()
    local ride = HH.Ride()
    if partnerTrade and partnerTrade == ride then
        local line, role, note = HH.TradeText(ride, ride.role == "rider" and given or received)
        local stock = goods(ride)
        if stock and ride.role == "driver" then
            stock = stock .. " Right-click a stack in your bags to add it."
        end
        showBar(line, role, stock or note, flight)
    end
end

local handlers = {}

function handlers.TRADE_SHOW()
    local ride = HH.Ride()
    partnerTrade = ride and ride.partner and HH.UnitKey("NPC") == other(ride) and ride or false
    given, received = 0, 0
    flight = partnerTrade and HH.FlightText(partnerTrade) or nil
    if partnerTrade then
        refresh()
    elseif ride and ride.partner and ride.role == "rider" and HH.Owed(ride) > 0 then
        showBar("This isn't " .. HH.Display(other(ride)), "negative", "Your fare goes to them, not to this player.")
    elseif bar then
        bar:Hide()
    end
end

local function snapshot()
    if partnerTrade then
        given, received = money(GetPlayerTradeMoney), money(GetTargetTradeMoney)
        refresh()
    end
end
handlers.TRADE_MONEY_CHANGED = snapshot
handlers.PLAYER_TRADE_MONEY = snapshot
handlers.TRADE_ACCEPT_UPDATE = snapshot
handlers.TRADE_TARGET_ITEM_CHANGED = refresh
handlers.TRADE_PLAYER_ITEM_CHANGED = refresh

function handlers.TRADE_CLOSED()
    if bar then
        bar:Hide()
    end
end

function handlers.UI_INFO_MESSAGE(_, text)
    if not partnerTrade or HH.Readable(text) ~= ERR_TRADE_COMPLETE then
        return
    end
    local ride = partnerTrade
    partnerTrade = false
    if ride == HH.Ride() then -- called off meanwhile, the gold isn't the next rider's
        local gold = ride.role == "rider" and given or received
        if ride.service == "food" and ride.role == "driver" and gold >= HH.Owed(ride) then
            HH.Advance("dropped") -- paid for and handed over
        elseif ride.service == "food" and ride.via and gold >= HH.Owed(ride) then
            ns.Booking.Delivered(ride) -- their copy doesn't say so
        end
        HH.Paid(gold)
    end
end

HH.On("Theme", function()
    if bar then
        local shown = bar:IsShown()
        bar:Hide()
        bar = nil
        if shown and partnerTrade then
            refresh()
        elseif shown then
            handlers.TRADE_SHOW()
        end
    end
end)

local events = CreateFrame("Frame")
for event in pairs(handlers) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(_, event, ...)
    handlers[event](...)
end)
HH.TradeHandlers = handlers
