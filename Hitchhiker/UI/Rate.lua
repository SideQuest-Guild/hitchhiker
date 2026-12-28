-- Hitchhiker/UI/Rate.lua
-- After a ride with someone ends: rate it 1 to 5 stars, or report a problem. A report blocks the player and shows
-- the ride's log to copy, since Hitchhiker holds no gold and can't refund anyone; a scam or harassment also goes to
-- the game's own Report. The History tab opens the same panel for any past ride.

local _, ns = ...
local HH, W = ns.HH, ns.W

local WIDTH = 360
local panel, current

local function show(m)
    panel.mode = m
    panel.rate:SetShown(m == "rate")
    panel.report:SetShown(m == "report")
    panel.log:SetShown(m == "log")
    local flat = W.Flat()
    panel:SetHeight(m == "rate" and (flat and 190 or 150) or m == "report" and (flat and 300 or 260) or 260)
    panel:Show()
end

local function title(ride)
    local who = ride.partner and HH.Display(ride.partner) or "?"
    if ride.order then
        return "Your order with " .. who, ns.Services.OrderText(ride.order)
    end
    return ("Your %s with %s"):format(ride.service or "ride", who), ("to %s"):format(ride.to and ride.to.text or "?")
end

local function paintStars(upTo)
    local th = W.Theme()
    local on = th.flat and th.star or { 1, 0.82, 0 }
    local off = th.flat and th.starOff or { 0.35, 0.35, 0.35 }
    for i, b in ipairs(panel.rate.stars) do
        local c = i <= (upTo or 0) and on or off
        b.tex:SetVertexColor(c[1], c[2], c[3])
    end
end

local function page(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetPoint("TOPLEFT", 0, -64)
    f:SetPoint("BOTTOMRIGHT")
    return f
end

local copy = W.Copies(function()
    local flat = W.Flat()
    panel = W.Panel("HitchhikerRate", UIParent, "card")
    local reasonButtons = {}
    panel.reasons = reasonButtons
    panel:SetSize(WIDTH, 150)
    panel:SetFrameStrata("DIALOG")
    panel:Hide()
    W.Dock(panel, "ratePoint", { "CENTER", UIParent, "CENTER", 0, 120 }, "HitchhikerRate", "Hitchhiker ride rating",
        { flowOrder = 94 })
    W.Closable("HitchhikerRate")

    panel.title = W.Label(panel, "heading")
    panel.title:SetPoint("TOPLEFT", 18, -18)
    panel.title:SetWidth(WIDTH - 70)
    panel.sub = W.Label(panel, "muted")
    panel.sub:SetPoint("TOPLEFT", panel.title, "BOTTOMLEFT", 0, -4)
    panel.sub:SetWidth(WIDTH - 70)
    local close = W.Button(panel, "\195\151", 30, function()
        panel:Hide()
    end)
    close:SetPoint("TOPRIGHT", -12, -12)

    -- Stars
    local rate = page(panel)
    panel.rate = rate
    local prompt = W.Label(rate, "body")
    prompt:SetPoint("TOPLEFT", 18, 0)
    prompt:SetText("How was it?")
    rate.stars = {}
    local size = flat and 34 or 28
    for n = 1, 5 do
        local b = CreateFrame("Button", nil, rate)
        b:SetSize(size, size)
        b:SetPoint("TOPLEFT", 16 + (n - 1) * (size + 8), -22)
        b.tex = W.Icon(b, "star", size)
        b.tex:SetAllPoints()
        b:SetScript("OnEnter", function()
            paintStars(n)
        end)
        b:SetScript("OnLeave", function()
            paintStars(current and current.stars)
        end)
        b:SetScript("OnClick", function()
            HH.Rate(current, n)
            panel:Hide()
        end)
        rate.stars[n] = b
    end
    local report = W.Button(rate, "Report a problem", 150, function()
        show("report")
    end, "danger")
    report:SetPoint("BOTTOMLEFT", 16, 16)
    local skip = W.Button(rate, "Skip", 90, function()
        panel:Hide()
    end)
    skip:SetPoint("BOTTOMRIGHT", -16, 16)

    -- Report
    local rep = page(panel)
    panel.report = rep
    local what = W.Label(rep, "body")
    what:SetPoint("TOPLEFT", 18, 0)
    what:SetText("What went wrong?")
    for i = 1, 5 do
        local c = W.Radio(rep)
        c:SetPoint("TOPLEFT", 18, -22 - (i - 1) * 24)
        c:SetScript("OnClick", function(self)
            for _, other in ipairs(reasonButtons) do
                other:SetChecked(other == self)
            end
        end)
        reasonButtons[i] = c
    end
    local noteLabel = W.Label(rep, "muted")
    noteLabel:SetPoint("TOPLEFT", 18, -146)
    noteLabel:SetText("Anything to add (only you see it):")
    rep.note = W.EditBox(rep, WIDTH - 40, 200)
    rep.note:SetPoint("TOPLEFT", flat and 16 or 22, flat and -164 or -162)
    local send = W.Button(rep, "Report and block", 160, function()
        local reason
        for _, c in ipairs(reasonButtons) do
            if c:GetChecked() then
                reason = c.label:GetText()
            end
        end
        if not reason then
            W.Result(false, "Pick what went wrong.")
            return
        end
        HH.Report(current, reason, rep.note:GetText())
        HH.ShowLog(current)
    end, "primary")
    send:SetPoint("BOTTOMLEFT", 16, 16)
    local back = W.Button(rep, "Back", 90, function()
        show("rate")
    end)
    back:SetPoint("BOTTOMRIGHT", -16, 16)

    -- Log to copy
    local log = page(panel)
    panel.log = log
    local hint = W.Label(log, "small")
    hint:SetPoint("TOPLEFT", 18, 0)
    hint:SetWidth(WIDTH - 36)
    hint:SetText("Ctrl+C copies the ride's log. Hitchhiker can't move gold back; for a scam or harassment, also "
        .. "right-click their name and choose Report.")
    local box = W.Inset(log)
    box:SetPoint("TOPLEFT", 14, -36)
    box:SetPoint("BOTTOMRIGHT", -14, 60)
    local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 8, -8)
    scroll:SetPoint("BOTTOMRIGHT", -28, 8)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetFontObject(ns.Theme.Font("small"))
    edit:SetWidth(WIDTH - 80)
    edit:SetAutoFocus(false)
    edit:SetScript("OnEscapePressed", function()
        panel:Hide()
    end)
    scroll:SetScrollChild(edit)
    log.box = edit
    local done = W.Button(log, CLOSE or "Close", 90, function()
        panel:Hide()
    end, "primary")
    done:SetPoint("BOTTOMRIGHT", -16, 16)
    return panel
end)

local function open(ride, m)
    panel = copy()
    current = ride
    local t, sub = title(ride)
    panel.title:SetText(t)
    panel.sub:SetText(sub)
    paintStars(ride.stars)
    local reasons = HH.Reasons(ride)
    for i, c in ipairs(panel.reasons) do
        c.label:SetText(reasons[i] or "")
        c:SetShown(reasons[i] ~= nil)
        c:SetChecked(false)
    end
    panel.report.note:SetText("")
    show(m)
end

function HH.OpenRate(ride)
    open(ride, "rate")
end

function HH.OpenReport(ride)
    open(ride, "report")
end

function HH.ShowLog(ride)
    open(ride, "log")
    panel.log.box:SetText(HH.LogText(ride))
    panel.log.box:HighlightText()
    panel.log.box:SetFocus()
end

-- Another look: the panel that's up moves over, with what you'd picked and typed.
HH.On("Theme", function()
    local old = panel
    if not old then
        return
    end
    local shown = old:IsShown()
    old:Hide()
    panel = copy()
    panel:Settle()
    if shown and old.mode == "log" then
        HH.ShowLog(current)
    elseif shown then
        open(current, old.mode)
        panel.report.note:SetText(old.report.note:GetText())
        for i, c in ipairs(panel.reasons) do
            c:SetChecked(old.reasons[i]:GetChecked())
        end
    end
end)

-- Ask after every ride of yours that got as far as a driver; not after a request nobody took, and not for the
-- test driver's seat.
HH.On("Ride", function(name, ride, seat)
    if seat and seat ~= HH.state then
        return
    end
    if name == "ended" and ride.via then
        return -- someone from another addon: Hitchhiker's ratings are for its own people
    elseif name == "ended" and ride.matched and not ride.waited then
        HH.OpenRate(ride)
    elseif name == "cancelled" then
        HH.Print(("%s called off the ride."):format(HH.Display(ride.partner)))
    elseif name == "lost" then
        HH.Print("Someone else got that one first.")
    elseif name == "queued" then
        HH.Print(("%s is in your line (%s, %s). They know they're waiting."):format(HH.Display(ride.partner),
            ns.Services.For(ride), HH.Money(ride.fare)))
    elseif name == "next" then
        HH.Print(("Next: %s, %s for %s."):format(HH.Display(ride.partner), ns.Services.For(ride), HH.Money(ride.fare)))
    elseif name == "assigned" and ride.via then
        return -- Booking.lua says it, with what they said
    elseif name == "assigned" and ride.role == "rider" then
        HH.Print((ride.service == "summon" and "%s will summon you. Stay where you are." or "%s is coming to you.")
            :format(HH.Display(ride.partner)))
    elseif name == "assigned" then
        HH.Print(HH.Display(ride.partner) .. " confirmed. " .. (ride.service == "summon"
            and "Invite them, then summon them." or "Head to " .. ride.from.text .. "."))
    elseif name == "state" and ride.role == "rider" and ride.state == "arrived" and ride.service ~= "summon" then
        HH.Print(("%s is at your pickup."):format(HH.Display(ride.partner)))
    end
end)
