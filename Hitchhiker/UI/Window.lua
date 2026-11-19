-- Hitchhiker/UI/Window.lua
-- The main window (/hh, the minimap button, or the addon compartment), in tabs:
--   Ride      ask for a ride: where to, and the fare you'll pay the driver by trade at the end.
--   Drive     turn driving on, filter what pops up, and take any open request from the list.
--   History   past rides: rate, report, copy the log, block or unblock.
--   Settings  the look (theme), the driver's arrow and map line, and the minimap button.
--   Debug     developer accounts only: developer mode, the test ride, and every message in and out.
--   Admin     developer accounts and admin characters: every player's public rating, each report and payment as
--             both sides' copies saw it, and bans (which only count from an admin character, HH.ADMINS).
-- The ride itself runs on the ride card (Card.lua).

local _, ns = ...
local HH, W, T = ns.HH, ns.W, ns.Theme

local ROW = 26
local window, tab, pickTab
local pages, updaters, tabNames = {}, {}, {}
local dest -- the destination: the map pin picked with "Use map pin" (a place), named by what's typed in the box
local requestRows, historyRows = {}, {}
local selected -- the history ride picked

local function size()
    if W.Flat() then
        return 620, 520
    end
    return 580, 450
end

local function contentWidth()
    return (size()) - 40
end

---------------------------------------------------------------------------
-- Ride tab
---------------------------------------------------------------------------

local function buildRide(page)
    local flat, width = W.Flat(), contentWidth()

    local intro = W.Label(page, flat and "heading" or "body")
    intro:SetPoint("TOPLEFT", 0, 0)
    intro:SetWidth(width)
    intro:SetText(flat and "Where to?" or ("Ask for a ride. Hitchhiker drivers get a popup, and the first to take it "
        .. "comes to you. You pay the driver yourself, by trade, when you get there."))

    -- The route: your pickup (dot) and where to (square).
    local box = W.Inset(page)
    box:SetPoint("TOPLEFT", 0, flat and -28 or -44)
    box:SetSize(width, flat and 104 or 84)
    local th = W.Theme()
    local c = flat and th.text or { 1, 0.82, 0 }
    local dot = W.Icon(box, "dot", 10, c)
    dot:SetPoint("TOPLEFT", 16, flat and -22 or -18)
    local pickupLabel = W.Label(box, "muted")
    pickupLabel:SetPoint("LEFT", dot, "RIGHT", 12, 0)
    pickupLabel:SetText("Pickup")
    page.pickup = W.Label(box, "body")
    page.pickup:SetPoint("LEFT", pickupLabel, "LEFT", 70, 0)
    local square = W.Icon(box, "square", 12, c)
    square:SetPoint("TOPLEFT", 15, flat and -68 or -54)
    local line = box:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(c[1], c[2], c[3], 0.5)
    line:SetWidth(1)
    line:SetPoint("TOP", dot, "BOTTOM", 0, -3)
    line:SetPoint("BOTTOM", square, "TOP", 0, 3)
    page.to = W.EditBox(box, width - 190, HH.MAX_TEXT, "Where to?")
    page.to:SetPoint("LEFT", square, "RIGHT", flat and 10 or 18, 0)
    page.to:HookScript("OnTextChanged", function(self, user) -- hooked: the placeholder hint uses it too
        if user and dest then
            local name = HH.Clean(self:GetText())
            dest.text = name ~= "" and name or dest.pinText -- typed over the pin: the same spot, your name for it
        end
    end)
    local pin = W.Button(box, "Use map pin", 120, function()
        local p = HH.Pin()
        if not p then
            W.Result(false, "Ctrl-click the world map where you're going to place a pin first.")
            return
        end
        p.pinText = p.text
        dest = p
        page.to:SetText(p.text)
        page.fare:SetText("")
        updaters.Ride(page)
    end)
    pin:SetPoint("LEFT", page.to, "RIGHT", 8, 0)

    local hint = W.Label(page, "muted")
    hint:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 2, -6)
    hint:SetText("Ctrl-click the world map where you're going, then Use map pin. Type over it to name the place.")

    local fareLabel = W.Label(page, "heading")
    fareLabel:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, flat and -40 or -36)
    fareLabel:SetText("Fare")
    page.fare = W.EditBox(page, 120, 12, "")
    page.fare:SetPoint("LEFT", fareLabel, "LEFT", 60, 0)
    page.fareHint = W.Label(page, "muted")
    page.fareHint:SetPoint("LEFT", page.fare, "RIGHT", 12, 0)
    page.fareHint:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    page.fareHint:SetJustifyH("LEFT")

    page.ask = W.Button(page, flat and "Request ride" or "Ask for a ride", flat and width or 160, function()
        local to = dest
        if not to then
            W.Result(false, "Where to? Ctrl-click the world map, then Use map pin.")
            return
        end
        local min = HH.MinFare(HH.Here(), to) or 0
        local typed = page.fare:GetText()
        local fare = typed == "" and min or HH.ParseMoney(typed)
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
    end, "primary")
    if flat then
        page.ask:SetHeight(48)
    end
    page.ask:SetPoint("TOPLEFT", fareLabel, "BOTTOMLEFT", 0, flat and -26 or -20)

    page.busy = W.Label(page, "body")
    page.busy:SetPoint("TOPLEFT", page.ask, "BOTTOMLEFT", 0, -10)

    local how = W.Label(page, "muted")
    how:SetPoint("BOTTOMLEFT", 0, 0)
    how:SetWidth(width)
    how:SetText("Your driver invites you to a group and comes to you. Get on their mount, or press Follow on the "
        .. "ride card. When you're there, press Pay: Hitchhiker opens a trade and fills in the fare, or the fare "
        .. "and a tip. Hitchhiker never holds anyone's gold.")
end

-- "At least 20s for 1870 yd, about 3 min": the trip's floor and how long it takes at your speed.
local function tripText(from, to)
    local min = HH.MinFare(from, to)
    if not min then
        return "Pick where you're going to see the fare."
    end
    local yards = HH.Yards(from, to)
    local secs = HH.Estimate(from, to)
    return ("At least %s%s%s. More is a tip up front."):format(HH.Money(min),
        yards and (" for %d yd"):format(yards) or " (another continent)",
        secs and (", about " .. HH.Duration(secs)) or "")
end

updaters.Ride = function(page)
    local here = HH.Here()
    page.pickup:SetText(here.text)
    page.fareHint:SetText(tripText(here, dest))
    local min = dest and HH.MinFare(here, dest)
    if page.fare.hint then -- flat themes: the floor shows in grey in the empty box, and is what an empty box pays
        page.fare.hint:SetText(min and HH.Money(min) or "")
    end
    local ride = HH.Ride()
    page.ask:SetEnabled(ride == nil and (HH.Connected() or HH.test ~= nil))
    if ride then
        page.busy:SetText("You have a ride going: see the ride card.")
    elseif not HH.Connected() then
        page.busy:SetText(W.Color("negative", "Not on the ride channel yet."))
    else
        page.busy:SetText("")
    end
end

---------------------------------------------------------------------------
-- Drive tab
---------------------------------------------------------------------------

local function requestRow(parent, i)
    local r = CreateFrame("Frame", nil, parent)
    r:SetHeight(ROW + 8)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * (ROW + 10))
    r:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    r.fare = W.Label(r, "heading")
    r.fare:SetPoint("LEFT", 8, 0)
    r.fare:SetWidth(90)
    r.text = W.Label(r, "small")
    r.text:SetPoint("LEFT", 104, 0)
    r.text:SetPoint("RIGHT", -96, 0)
    r.text:SetWordWrap(false)
    r.take = W.Button(r, "Take it", 84, function(self)
        local req = self:GetParent().req
        if req then
            W.Result(HH.Offer(req.id, HH.SeatFor(req)))
        end
    end, "go")
    r.take:SetPoint("RIGHT", -4, 0)
    r:EnableMouse(true)
    r:SetScript("OnMouseUp", function(self)
        if self.req and HH.ShowOnMap then
            HH.ShowOnMap(self.req)
        end
    end)
    r:SetScript("OnEnter", function(self)
        local req = self.req
        if not req then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(HH.Display(req.sender))
        GameTooltip:AddLine("Pickup: " .. (req.from.text or "?") .. (HH.Away(req.from) and
            (", " .. HH.Away(req.from)) or ""), 1, 1, 1)
        local trip = HH.Yards(req.from, req.to)
        GameTooltip:AddLine("To: " .. (req.to.text or "?") .. (trip and (", %d yd trip"):format(trip) or ""), 1, 1, 1)
        GameTooltip:AddLine("Fare: " .. HH.Money(req.fare), 1, 1, 1)
        local rep = HH.Reputation(req.sender)
        if rep then
            GameTooltip:AddLine("You and them: " .. rep, 0.7, 0.7, 0.7)
        end
        if req.filtered then
            GameTooltip:AddLine("Your filters hide this: " .. req.filtered, 1, 0.4, 0.4)
        end
        GameTooltip:AddLine("Click to see it on the map.", 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    return r
end

local function buildDrive(page)
    local flat = W.Flat()
    local gap = flat and 32 or 24
    local driving = W.Check(page, "I'm driving: pop up new ride requests", "driving", function(on)
        if on then
            HH.ShowWaitingRequests()
        end
    end)
    driving:SetPoint("TOPLEFT", 0, 0)
    local sound = W.Check(page, "Sound and taskbar flash for a new request", "sound")
    sound:SetPoint("TOPLEFT", 0, -gap)
    local other = W.Check(page, "Show the other faction's requests too", "otherFaction")
    other:SetPoint("TOPLEFT", 0, -gap * 2)

    local minLabel = W.Label(page, "body")
    minLabel:SetPoint("TOPLEFT", 4, -gap * 3 - 14)
    minLabel:SetText("Only fares of at least")
    page.min = W.EditBox(page, 90, 12, "any")
    page.min:SetPoint("LEFT", minLabel, "RIGHT", 12, 0)
    page.min:HookScript("OnEditFocusLost", function(self)
        HH.db.settings.minFare = HH.ParseMoney(self:GetText()) or 0
        self:SetText(HH.db.settings.minFare > 0 and HH.Money(HH.db.settings.minFare) or "")
        HH.Fire("Changed")
    end)

    local inset = W.Inset(page)
    inset:SetPoint("TOPLEFT", 0, -gap * 3 - 40)
    inset:SetPoint("BOTTOMRIGHT", 0, 0)
    page.list = CreateFrame("Frame", nil, inset)
    page.list:SetPoint("TOPLEFT", 6, -6)
    page.list:SetPoint("BOTTOMRIGHT", -6, 6)
    page.empty = W.Label(inset, "muted", "CENTER")
    page.empty:SetPoint("CENTER")
end

updaters.Drive = function(page)
    if not page.min:HasFocus() then
        local m = HH.db.settings.minFare or 0
        page.min:SetText(m > 0 and HH.Money(m) or "")
    end
    local list = HH.OpenRequests()
    local shown = math.min(#list, 7)
    for i = 1, shown do
        local r = requestRows[i] or requestRow(page.list, i)
        requestRows[i] = r
        local req = list[i]
        r.req = req
        r.take:SetEnabled(not HH.Ride(HH.SeatFor(req)))
        r.fare:SetText(HH.Money(req.fare))
        local tags = {}
        if req.own then
            tags[#tags + 1] = W.Color("accent", "you (test)")
        end
        if req.faction ~= HH.Faction() then
            tags[#tags + 1] = W.Color("negative", "other faction")
        end
        if req.filtered then
            tags[#tags + 1] = W.Color("negative", "hidden: " .. req.filtered)
        end
        local away = HH.Away(req.from)
        r.text:SetText(("%s  %s to %s  %s%s"):format(HH.Display(req.sender),
            away and W.Color("accent", away) or req.from.text, req.to.text,
            W.Color("muted", HH.Ago(GetServerTime() - req.seen) .. " ago"),
            #tags > 0 and ("  " .. table.concat(tags, "  ")) or ""))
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
    local th = W.Theme()
    local sc = th.flat and th.divider or { 1, 0.82, 0 }
    r.sel:SetColorTexture(sc[1], sc[2], sc[3], th.flat and 1 or 0.18)
    r.sel:Hide()
    local hl = r:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(0.5, 0.5, 0.5, 0.12)
    r.text = W.Label(r, "small")
    r.text:SetPoint("LEFT", 8, 0)
    r.text:SetPoint("RIGHT", -96, 0)
    r.text:SetWordWrap(false)
    r.stars = W.Label(r, "small", "RIGHT")
    r.stars:SetPoint("RIGHT", -8, 0)
    r:SetScript("OnClick", function(self)
        selected = self.ride
        ns.UpdateWindow()
    end)
    return r
end

local function buildHistory(page)
    local flat = W.Flat()
    local inset = W.Inset(page)
    inset:SetPoint("TOPLEFT", 0, 0)
    inset:SetPoint("BOTTOMRIGHT", 0, flat and 44 or 32)
    local scroll = CreateFrame("ScrollFrame", nil, inset, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", -28, 6)
    page.list = CreateFrame("Frame", nil, scroll)
    page.list:SetSize(contentWidth() - 40, ROW)
    scroll:SetScrollChild(page.list)
    page.empty = W.Label(inset, "muted", "CENTER")
    page.empty:SetPoint("CENTER")
    page.empty:SetText("Your rides show here once you've had one.")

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

local function historyText(ride)
    local seat = ride.role == "rider" and "Rode with" or "Drove"
    local outcome = ride.state == "done" and "" or W.Color("muted", " (" .. (ride.reason == "expired" and "expired"
        or "cancelled") .. ")")
    local paid = (ride.paid or 0) > 0 and HH.Money(ride.paid) or "unpaid"
    local flag = HH.IsBlocked(ride.partner) and W.Color("negative", " blocked") or ""
    local test = ride.test and not ride.sample and W.Color("accent", " test") or ""
    return ("%s  %s %s to %s  %s%s%s%s"):format(W.Color("muted", date("%b %d", ride.ended or ride.created)), seat,
        HH.Display(ride.partner), ride.to and ride.to.text or "?", paid, outcome, flag, test)
end

updaters.History = function(page)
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
-- Settings tab
---------------------------------------------------------------------------

local function buildSettings(page)
    local heading = W.Label(page, "heading")
    heading:SetPoint("TOPLEFT", 0, 0)
    heading:SetText("Theme")
    page.themes = {}
    for i, key in ipairs(T.ORDER) do
        local info = T.THEMES[key]
        local r = W.Radio(page, info.name)
        r:SetPoint("TOPLEFT", 4, -24 - (i - 1) * 44)
        r.label:SetFontObject(T.Font("body"))
        local about = W.Label(page, "muted")
        about:SetPoint("TOPLEFT", r.label, "BOTTOMLEFT", 0, -3)
        about:SetText(info.about)
        r.key = key
        r:SetScript("OnClick", function()
            HH.db.settings.theme = key
            ns.UpdateWindow()
        end)
        page.themes[i] = r
    end
    local y = -24 - #T.ORDER * 44 - 6
    page.reload = W.Button(page, "Reload to apply", 160, function()
        C_UI.Reload()
    end, "primary")
    page.reload:SetPoint("TOPLEFT", 0, y)
    page.pending = W.Label(page, "muted")
    page.pending:SetPoint("LEFT", page.reload, "RIGHT", 12, 0)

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
end

updaters.Settings = function(page)
    local picked = HH.db.settings.theme
    for _, r in ipairs(page.themes) do
        r:SetChecked(r.key == picked)
    end
    local inUse = T.Current() == T.THEMES[picked]
    page.reload:SetShown(not inUse)
    page.pending:SetText(inUse and "" or "The new look shows after a reload.")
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

    local ask = W.Button(page, "Ask a test ride", 140, function()
        local here = HH.Here()
        local to = HH.Pin()
        if not to and here.map then -- no pin: a spot a little east of you
            to = { map = here.map, x = math.min(here.x + 0.03, 1), y = here.y, text = "Test destination" }
        end
        -- The trip's floor, so the ride waits for Pay like a real one (test Pay moves no gold).
        W.Result(HH.Request(to and HH.MinFare(here, to) or 0, to))
    end, "primary")
    ask:SetPoint("TOPLEFT", 0, -82)
    local clear = W.Button(page, "Clear log", 100, function()
        wipe(HH.log)
        ns.UpdateWindow()
    end)
    clear:SetPoint("LEFT", ask, "RIGHT", 8, 0)
    local hint = W.Label(page, "muted")
    hint:SetPoint("LEFT", clear, "RIGHT", 12, 0)
    hint:SetText("Then take it on the Drive tab or the popup.")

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
        index and (" (#" .. index .. ")") or " (not joined)", seatText(HH.state), seatText(HH.test)))
    page.empty:SetEnabled(ns.Sample.Loaded())
    if not page.log:HasFocus() then
        page.log:SetText(logText())
    end
end

---------------------------------------------------------------------------
-- Admin tab
---------------------------------------------------------------------------

local adminRows, adminPick = {}, nil -- adminPick: the player picked in the list (a key)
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
        local r = adminRows[i] or adminRow(page.list, i)
        adminRows[i] = r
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
    for i = shown + 1, #adminRows do
        adminRows[i]:Hide()
    end
    page.empty:SetShown(#players == 0)
    if not page.copying and not page.detail:HasFocus() then
        page.detail:SetText(adminDetail(pickedEntry))
    end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

local BUILDERS = { Ride = buildRide, Drive = buildDrive, History = buildHistory, Settings = buildSettings,
    Debug = buildDebug, Admin = buildAdmin }

function ns.UpdateWindow()
    if not window or not window:IsShown() then
        return
    end
    local name = tabNames[tab]
    updaters[name](pages[tab])
    local status = HH.Connected() and W.Color("positive", "On the ride channel")
        or W.Color("negative", "Not on the ride channel")
    local blocked = 0
    for _ in pairs(HH.db.blocked) do
        blocked = blocked + 1
    end
    local parts = { status }
    if blocked > 0 then
        parts[#parts + 1] = blocked .. " blocked"
    end
    if HH.Debug() then
        parts[#parts + 1] = W.Color("accent", "developer mode")
    end
    window.status:SetText(table.concat(parts, "  \194\183  "))
end

local function selectTab(i)
    tab = i
    pickTab(i)
    for j, page in ipairs(pages) do
        page:SetShown(j == i)
    end
    ns.UpdateWindow()
end

local function create()
    local width, height = size()
    window = W.Window("HitchhikerWindow", "Hitchhiker", width, height)
    W.Place(window, "windowPoint", { "CENTER", UIParent, "CENTER", 0, 40 })
    W.Movable(window, "windowPoint", window.header)

    tabNames = { "Ride", "Drive", "History", "Settings" }
    if HH.IsDev() then
        tabNames[#tabNames + 1] = "Debug"
    end
    if HH.IsDev() or HH.IsAdmin() then
        tabNames[#tabNames + 1] = "Admin"
    end
    for i, name in ipairs(tabNames) do
        local page = CreateFrame("Frame", nil, window.content)
        page:SetAllPoints()
        page:Hide()
        BUILDERS[name](page)
        pages[i] = page
    end
    pickTab = W.Tabs(window, tabNames, selectTab)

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

HH.On("Changed", ns.UpdateWindow)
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
