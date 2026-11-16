-- Hitchhiker/UI/Window.lua
-- The main window (/hitchhiker, /hh, or the addon compartment): three tabs.
--   Ride     ask for a ride: where to, and the fare you'll pay the driver by trade at the end.
--   Drive    turn driving on, filter what pops up, and take any open request from the list.
--   History  past rides: rate, report, copy the log, block or unblock.
-- The ride itself runs on the ride card (Card.lua).

local _, ns = ...
local HH, W = ns.HH, ns.W

local WIDTH, HEIGHT = 560, 420
local ROW = 24
local MAX_ROWS = 11

local window, tab
local dest -- the destination picked with "Use map pin" (a place), while the box still shows its text
local requestRows, historyRows = {}, {}
local selected -- the history ride picked

local function money(text)
    return HH.ParseMoney(text)
end

---------------------------------------------------------------------------
-- Ride tab
---------------------------------------------------------------------------

local function buildRide(page)
    local intro = W.Label(page, "GameFontHighlight")
    intro:SetPoint("TOPLEFT", 4, -4)
    intro:SetWidth(WIDTH - 50)
    intro:SetText("Ask for a ride. Hitchhiker drivers get a popup, and the first to take it comes to you. You pay "
        .. "the driver yourself, by trade, when you get there.")

    local pickupLabel = W.Label(page, "GameFontNormal")
    pickupLabel:SetPoint("TOPLEFT", 4, -54)
    pickupLabel:SetText("Pickup")
    page.pickup = W.Label(page, "GameFontHighlight")
    page.pickup:SetPoint("LEFT", pickupLabel, "LEFT", 110, 0)

    local toLabel = W.Label(page, "GameFontNormal")
    toLabel:SetPoint("TOPLEFT", 4, -86)
    toLabel:SetText("Destination")
    page.to = W.EditBox(page, 240)
    page.to:SetPoint("LEFT", toLabel, "LEFT", 116, 0)
    page.to:SetScript("OnTextChanged", function(self, user)
        if user and dest and self:GetText() ~= dest.text then
            dest = nil -- typed over the pin: a place by name only
        end
    end)
    local pin = W.Button(page, "Use map pin", 110, function()
        local p = HH.Pin()
        if not p then
            W.Result(false, "Ctrl-click the world map to place a pin first.")
            return
        end
        dest = p
        page.to:SetText(p.text)
    end)
    pin:SetPoint("LEFT", page.to, "RIGHT", 8, 0)
    local toHint = W.Label(page, "GameFontDisableSmall")
    toHint:SetPoint("TOPLEFT", page.to, "BOTTOMLEFT", -4, -4)
    toHint:SetText("A place name, or a map pin so your driver gets an arrow to it.")

    local fareLabel = W.Label(page, "GameFontNormal")
    fareLabel:SetPoint("TOPLEFT", 4, -142)
    fareLabel:SetText("Fare")
    page.fare = W.EditBox(page, 90, 12)
    page.fare:SetPoint("LEFT", fareLabel, "LEFT", 116, 0)
    local fareHint = W.Label(page, "GameFontDisableSmall")
    fareHint:SetPoint("LEFT", page.fare, "RIGHT", 10, 0)
    fareHint:SetText("in gold, like 25 or 2.5 or 1g 50s. Free rides are fine too: 0.")

    page.ask = W.Button(page, "Ask for a ride", 140, function()
        local to = dest or { text = HH.Clean(page.to:GetText()) }
        if to.text == "" then
            W.Result(false, "Where to?")
            return
        end
        local fare = money(page.fare:GetText())
        if not fare then
            W.Result(false, "The fare isn't an amount of gold.")
            return
        end
        if fare > (HH.Readable(GetMoney()) or 0) then
            W.Result(false, ("You only have %s."):format(HH.Money(GetMoney())))
            return
        end
        if W.Result(HH.Request(fare, to)) then
            window:Hide()
        end
    end)
    page.ask:SetPoint("TOPLEFT", 120, -184)

    page.busy = W.Label(page, "GameFontNormal")
    page.busy:SetPoint("LEFT", page.ask, "RIGHT", 12, 0)

    local how = W.Label(page, "GameFontDisableSmall")
    how:SetPoint("BOTTOMLEFT", 4, 4)
    how:SetWidth(WIDTH - 50)
    how:SetText("How a ride goes: your driver invites you to a group and comes to you. Get on their mount, or press "
        .. "Follow on the ride card. When you're there, press Pay: Hitchhiker opens a trade and fills in the fare, "
        .. "or the fare and a tip. Then rate the ride. Hitchhiker never holds anyone's gold.")
end

local function updateRide(page)
    page.pickup:SetText(HH.Here().text)
    local ride = HH.Ride()
    page.ask:SetEnabled(ride == nil and HH.Connected())
    if ride then
        page.busy:SetText("You have a ride going: see the ride card.")
    elseif not HH.Connected() then
        page.busy:SetText(W.RED .. "Not on the ride channel yet.|r")
    else
        page.busy:SetText("")
    end
end

---------------------------------------------------------------------------
-- Drive tab
---------------------------------------------------------------------------

local function requestRow(parent, i)
    local r = CreateFrame("Frame", nil, parent)
    r:SetHeight(ROW)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
    r:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    r.text = W.Label(r, "GameFontHighlightSmall")
    r.text:SetPoint("LEFT", 6, 0)
    r.text:SetPoint("RIGHT", -84, 0)
    r.text:SetWordWrap(false)
    r.take = W.Button(r, "Take it", 74, function(self)
        W.Result(HH.Offer(self.id))
    end)
    r.take:SetPoint("RIGHT", -4, 0)
    r:EnableMouse(true)
    r:SetScript("OnEnter", function(self)
        if not self.req then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(HH.Display(self.req.sender))
        GameTooltip:AddLine("From: " .. HH.Where(self.req.from), 1, 1, 1)
        GameTooltip:AddLine("To: " .. HH.Where(self.req.to), 1, 1, 1)
        GameTooltip:AddLine("Fare: " .. HH.Money(self.req.fare), 1, 1, 1)
        local rep = HH.Reputation(self.req.sender)
        if rep then
            GameTooltip:AddLine("You and them: " .. rep, 0.7, 0.7, 0.7)
        end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    return r
end

local function buildDrive(page)
    local driving = W.Check(page, "I'm driving: pop up new ride requests", "driving", function(on)
        if on then
            HH.ShowWaitingRequests()
        end
    end)
    driving:SetPoint("TOPLEFT", 0, 0)
    local sound = W.Check(page, "Sound and taskbar flash for a new request", "sound")
    sound:SetPoint("TOPLEFT", 0, -24)
    local other = W.Check(page, "Show the other faction's requests too", "otherFaction")
    other:SetPoint("TOPLEFT", 0, -48)

    local minLabel = W.Label(page, "GameFontHighlight")
    minLabel:SetPoint("TOPLEFT", 6, -82)
    minLabel:SetText("Only fares of at least")
    page.min = W.EditBox(page, 70, 12)
    page.min:SetPoint("LEFT", minLabel, "RIGHT", 10, 0)
    page.min:SetScript("OnEditFocusLost", function(self)
        HH.db.settings.minFare = money(self:GetText()) or 0
        self:SetText(HH.db.settings.minFare > 0 and HH.Money(HH.db.settings.minFare) or "")
        HH.Fire("Changed")
    end)
    local minHint = W.Label(page, "GameFontDisableSmall")
    minHint:SetPoint("LEFT", page.min, "RIGHT", 8, 0)
    minHint:SetText("(empty: any fare)")

    local inset = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
    inset:SetPoint("TOPLEFT", 0, -110)
    inset:SetPoint("BOTTOMRIGHT", 0, 0)
    page.list = CreateFrame("Frame", nil, inset)
    page.list:SetPoint("TOPLEFT", 4, -4)
    page.list:SetPoint("BOTTOMRIGHT", -4, 4)
    page.empty = W.Label(inset, "GameFontDisable", "CENTER")
    page.empty:SetPoint("CENTER")
end

local function updateDrive(page)
    if not page.min:HasFocus() then
        local m = HH.db.settings.minFare or 0
        page.min:SetText(m > 0 and HH.Money(m) or "")
    end
    local list = HH.OpenRequests()
    local busy = HH.Ride() ~= nil
    local shown = math.min(#list, 8)
    for i = 1, shown do
        local r = requestRows[i] or requestRow(page.list, i)
        requestRows[i] = r
        local req = list[i]
        r.req = req
        r.take.id = req.id
        r.take:SetEnabled(not busy)
        local other = req.faction == HH.Faction() and "" or (W.RED .. " (other faction)|r")
        r.text:SetText(("%s%s|r  %s: %s to %s%s  %s%s ago|r"):format(W.GOLD, HH.Money(req.fare),
            HH.Display(req.sender), req.from.text, req.to.text, other, W.GREY, HH.Ago(GetServerTime() - req.seen)))
        r:Show()
    end
    for i = shown + 1, #requestRows do
        requestRows[i]:Hide()
        requestRows[i].req = nil
    end
    if not HH.Connected() then
        page.empty:SetText("Not on the ride channel yet.")
    elseif shown == 0 then
        page.empty:SetText("Nobody is asking for a ride right now.")
    else
        page.empty:SetText("")
    end
end

---------------------------------------------------------------------------
-- History tab
---------------------------------------------------------------------------

local function historyRow(parent, i)
    local r = CreateFrame("Button", nil, parent)
    r:SetHeight(ROW)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
    r:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    r.sel = r:CreateTexture(nil, "BACKGROUND")
    r.sel:SetAllPoints()
    r.sel:SetColorTexture(1, 0.82, 0, 0.18)
    r.sel:Hide()
    local hl = r:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)
    r.text = W.Label(r, "GameFontHighlightSmall")
    r.text:SetPoint("LEFT", 6, 0)
    r.text:SetPoint("RIGHT", -96, 0)
    r.text:SetWordWrap(false)
    r.stars = W.Label(r, "GameFontHighlightSmall", "RIGHT")
    r.stars:SetPoint("RIGHT", -6, 0)
    r:SetScript("OnClick", function(self)
        selected = self.ride
        ns.UpdateWindow()
    end)
    return r
end

local function buildHistory(page)
    local inset = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
    inset:SetPoint("TOPLEFT", 0, 0)
    inset:SetPoint("BOTTOMRIGHT", 0, 32)
    local scroll = CreateFrame("ScrollFrame", nil, inset, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 4, -4)
    scroll:SetPoint("BOTTOMRIGHT", -26, 4)
    page.list = CreateFrame("Frame", nil, scroll)
    page.list:SetSize(WIDTH - 70, ROW * MAX_ROWS)
    scroll:SetScrollChild(page.list)
    page.empty = W.Label(inset, "GameFontDisable", "CENTER")
    page.empty:SetPoint("CENTER")
    page.empty:SetText("Your rides show here once you've had one.")

    page.rate = W.Button(page, "Rate", 80, function()
        HH.OpenRate(selected)
    end)
    page.rate:SetPoint("BOTTOMLEFT", 0, 2)
    page.report = W.Button(page, "Report", 80, function()
        HH.OpenReport(selected)
    end)
    page.report:SetPoint("LEFT", page.rate, "RIGHT", 4, 0)
    page.log = W.Button(page, "Copy log", 90, function()
        HH.ShowLog(selected)
    end)
    page.log:SetPoint("LEFT", page.report, "RIGHT", 4, 0)
    page.block = W.Button(page, "Block", 90, function()
        if HH.IsBlocked(selected.partner) then
            HH.Unblock(selected.partner)
        else
            HH.Block(selected.partner, "Blocked from history")
        end
    end)
    page.block:SetPoint("LEFT", page.log, "RIGHT", 4, 0)
end

local function historyText(ride)
    local seat = ride.role == "rider" and "Rode with" or "Drove"
    local outcome = ride.state == "done" and "" or (W.GREY .. " (" .. (ride.reason == "expired" and "expired"
        or "cancelled") .. ")|r")
    local paid = (ride.paid or 0) > 0 and HH.Money(ride.paid) or "unpaid"
    local flag = HH.IsBlocked(ride.partner) and (W.RED .. " blocked|r") or ""
    return ("%s%s|r  %s %s to %s  %s%s%s"):format(W.GREY, date("%b %d", ride.ended or ride.created), seat,
        HH.Display(ride.partner), ride.to and ride.to.text or "?", paid, outcome, flag)
end

local function updateHistory(page)
    local history = HH.db.history
    local n = #history
    page.list:SetHeight(math.max(1, n) * ROW)
    for i = 1, n do
        local ride = history[n - i + 1] -- newest first
        local r = historyRows[i] or historyRow(page.list, i)
        historyRows[i] = r
        r.ride = ride
        r.text:SetText(historyText(ride))
        r.stars:SetText(W.Stars(ride.stars))
        r.sel:SetShown(ride == selected)
        r:Show()
    end
    for i = n + 1, #historyRows do
        historyRows[i]:Hide()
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
-- Window
---------------------------------------------------------------------------

local pages = {}
local builders = { buildRide, buildDrive, buildHistory }
local updaters = { updateRide, updateDrive, updateHistory }
local TAB_NAMES = { "Ride", "Drive", "History" }

function ns.UpdateWindow()
    if not window or not window:IsShown() then
        return
    end
    updaters[tab](pages[tab])
    local status = HH.Connected() and (W.GREEN .. "On the ride channel|r") or (W.RED .. "Not on the ride channel|r")
    local blocked = 0
    for _ in pairs(HH.db.blocked) do
        blocked = blocked + 1
    end
    window.status:SetText(status .. (blocked > 0 and ("  ·  " .. blocked .. " blocked") or ""))
end

local function selectTab(i)
    tab = i
    PanelTemplates_SetTab(window, i)
    for j, page in ipairs(pages) do
        page:SetShown(j == i)
    end
    ns.UpdateWindow()
end

local function create()
    window = CreateFrame("Frame", "HitchhikerWindow", UIParent, "PortraitFrameTemplate")
    window:SetSize(WIDTH, HEIGHT)
    window:SetFrameStrata("HIGH")
    window:SetToplevel(true)
    window:EnableMouse(true)
    window:Hide()
    window:SetTitle("Hitchhiker")
    if window.SetPortraitToAsset then
        window:SetPortraitToAsset(W.ICON)
    end
    W.Place(window, "windowPoint", { "CENTER", UIParent, "CENTER", 0, 40 })
    W.Movable(window, "windowPoint", window.TitleContainer or window)
    table.insert(UISpecialFrames, "HitchhikerWindow")

    for i, name in ipairs(TAB_NAMES) do
        local page = CreateFrame("Frame", nil, window)
        page:SetPoint("TOPLEFT", 18, -66)
        page:SetPoint("BOTTOMRIGHT", -18, 34)
        page:Hide()
        builders[i](page)
        pages[i] = page

        local t = CreateFrame("Button", "HitchhikerWindowTab" .. i, window, "PanelTabButtonTemplate")
        t:SetID(i)
        t:SetText(name)
        if i == 1 then
            t:SetPoint("TOPLEFT", window, "BOTTOMLEFT", 12, 2)
        else
            t:SetPoint("LEFT", _G["HitchhikerWindowTab" .. (i - 1)], "RIGHT", -16, 0)
        end
        t:SetScript("OnClick", function()
            selectTab(i)
        end)
        if PanelTemplates_TabResize then
            PanelTemplates_TabResize(t, 0)
        end
    end
    PanelTemplates_SetNumTabs(window, #TAB_NAMES)

    window.status = W.Label(window, "GameFontHighlightSmall")
    window.status:SetPoint("BOTTOMLEFT", 18, 12)

    -- The pickup and the request ages move while the window is up.
    local elapsed = 0
    window:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed >= 2 then
            elapsed = 0
            ns.UpdateWindow()
        end
    end)
    window:SetScript("OnShow", ns.UpdateWindow)
    selectTab(1)
end

--- Open the window on a tab (1 Ride, 2 Drive, 3 History), or close it if it's up on that tab.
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

HH.On("Changed", ns.UpdateWindow)

function Hitchhiker_OnAddonCompartmentClick()
    HH.Toggle()
end

local HELP = {
    "/hh  open the window",
    "/hh drive  turn driving on or off",
    "/hh cancel  call off your ride",
    "/hh unblock First Surname  unblock a player",
}

SLASH_HITCHHIKER1, SLASH_HITCHHIKER2 = "/hitchhiker", "/hh"
SlashCmdList.HITCHHIKER = function(msg)
    local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    cmd = cmd:lower()
    if cmd == "" then
        HH.Toggle(1)
    elseif cmd == "drive" then
        HH.db.settings.driving = not HH.db.settings.driving
        HH.Print(HH.db.settings.driving and "You're driving: new requests pop up." or "You're off duty.")
        if HH.db.settings.driving then
            HH.ShowWaitingRequests()
        end
        HH.Fire("Changed")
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
