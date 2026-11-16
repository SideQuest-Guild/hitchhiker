-- Hitchhiker/Trade.lua
-- Paying the driver: an ordinary trade between the two of you. Hitchhiker opens it (Pay on the ride card), and on
-- the rider's side puts buttons over the trade window that fill in the fare, or the fare with a tip. Both of you
-- still press the game's own Trade button: the game lets no addon accept a trade.
--
-- When a trade with your ride partner completes, the gold that changed hands counts toward the fare on both sides
-- (anything over it is the tip). Read from the trade window while it's open, since it's empty by the time the game
-- says the trade completed.

local _, ns = ...
local HH = ns.HH

HH.TIPS = { 0, 10, 20 } -- percent

local bar -- the buttons over the trade window
local partnerTrade = false -- the open trade is with your ride partner
local given, received = 0, 0 -- the open trade's gold, as last seen

local function money(fn)
    return HH.Readable(fn and fn()) or 0
end

--- Open a trade with your ride partner. They have to be in your party or targeted, and close by.
function HH.Pay()
    local ride = HH.Ride()
    if not ride or not ride.partner then
        return false, "You have no ride."
    end
    local unit = HH.PartyUnit(ride.partner)
    if not unit and UnitExists("target") and HH.UnitKey("target") == ride.partner then
        unit = "target"
    end
    if not unit then
        return false, "Group up with or target " .. HH.Display(ride.partner) .. " to trade."
    end
    InitiateTrade(unit)
    return true
end

--- The fare plus `percent` tip, rounded to whole silver, never more than you have.
function HH.WithTip(fare, percent)
    local amount = fare + math.floor(fare * percent / 100 / 100 + 0.5) * 100
    return math.min(amount, money(GetMoney))
end

local function makeBar()
    bar = CreateFrame("Frame", nil, TradeFrame, "BackdropTemplate")
    bar:SetSize(300, 54)
    bar:SetPoint("TOP", TradeFrame, "BOTTOM", 0, -2)
    bar:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    bar:SetBackdropColor(0, 0, 0, 0.85)
    bar.text = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    bar.text:SetPoint("TOP", 0, -7)
    bar.buttons = {}
    for i, percent in ipairs(HH.TIPS) do
        local b = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
        b:SetSize(92, 22)
        b:SetPoint("BOTTOMLEFT", 8 + (i - 1) * 96, 6)
        b.percent = percent
        b:SetScript("OnClick", function(self)
            local ride = HH.Ride()
            if ride and C_TradeInfo and C_TradeInfo.SetTradeMoney then
                C_TradeInfo.SetTradeMoney(HH.WithTip(ride.fare, self.percent))
            end
        end)
        bar.buttons[i] = b
    end
end

local function showBar(ride)
    if not TradeFrame then
        return
    end
    if not bar then
        makeBar()
    end
    local rider = ride.role == "rider"
    bar.text:SetText(("Hitchhiker: fare %s%s"):format(HH.Money(ride.fare),
        (ride.paid or 0) > 0 and (", paid " .. HH.Money(ride.paid)) or ""))
    for _, b in ipairs(bar.buttons) do
        local amount = HH.WithTip(ride.fare, b.percent)
        b:SetText(b.percent == 0 and ("Fare " .. HH.Money(amount)) or ("+" .. b.percent .. "% tip"))
        b:SetShown(rider)
    end
    bar:SetHeight(rider and 54 or 24)
    bar:Show()
end

local handlers = {}

function handlers.TRADE_SHOW()
    local ride = HH.Ride()
    partnerTrade = ride and ride.partner and HH.UnitKey("NPC") == ride.partner or false
    given, received = 0, 0
    if partnerTrade then
        showBar(ride)
    elseif bar then
        bar:Hide()
    end
end

local function snapshot()
    if partnerTrade then
        given, received = money(GetPlayerTradeMoney), money(GetTargetTradeMoney)
    end
end
handlers.TRADE_MONEY_CHANGED = snapshot
handlers.TRADE_ACCEPT_UPDATE = snapshot

function handlers.TRADE_CLOSED()
    if bar then
        bar:Hide()
    end
end

function handlers.UI_INFO_MESSAGE(_, text)
    if not partnerTrade or HH.Readable(text) ~= ERR_TRADE_COMPLETE then
        return
    end
    partnerTrade = false
    local ride = HH.Ride()
    if ride then
        HH.Paid(ride.role == "rider" and given or received)
    end
end

local events = CreateFrame("Frame")
for event in pairs(handlers) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(_, event, ...)
    handlers[event](...)
end)
HH.TradeHandlers = handlers
