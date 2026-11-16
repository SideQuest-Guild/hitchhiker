-- Hitchhiker/UI/Rate.lua
-- After a ride with someone ends: rate it 1 to 5 stars, or report a problem. A report blocks the player and shows
-- the ride's log to copy, since Hitchhiker holds no gold and can't refund anyone; a scam or harassment also goes to
-- the game's own Report. The History tab opens the same panel for any past ride.

local _, ns = ...
local HH, W = ns.HH, ns.W

local WIDTH = 340
local panel, current
local reasonButtons = {}

local function show(m)
    panel.rate:SetShown(m == "rate")
    panel.report:SetShown(m == "report")
    panel.log:SetShown(m == "log")
    panel:SetHeight(m == "rate" and 128 or m == "report" and 250 or 230)
    panel:Show()
end

local function title(ride)
    local who = ride.partner and HH.Display(ride.partner) or "?"
    return ("Your ride with %s to %s"):format(who, ride.to and ride.to.text or "?")
end

local function create()
    panel = W.Panel("HitchhikerRate")
    panel:SetSize(WIDTH, 128)
    panel:SetFrameStrata("DIALOG")
    panel:SetPoint("CENTER", 0, 120)
    panel:Hide()
    W.Movable(panel, "ratePoint")
    table.insert(UISpecialFrames, "HitchhikerRate")

    panel.title = W.Label(panel, "GameFontNormal")
    panel.title:SetPoint("TOPLEFT", 12, -12)
    panel.title:SetWidth(WIDTH - 40)
    local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)

    -- Stars
    local rate = CreateFrame("Frame", nil, panel)
    rate:SetPoint("TOPLEFT", 0, -34)
    rate:SetPoint("BOTTOMRIGHT")
    panel.rate = rate
    local prompt = W.Label(rate, "GameFontHighlight")
    prompt:SetPoint("TOPLEFT", 12, 0)
    prompt:SetText("How was it?")
    for n = 1, 5 do
        local b = CreateFrame("Button", nil, rate)
        b:SetSize(28, 28)
        b:SetPoint("TOPLEFT", 12 + (n - 1) * 32, -18)
        b.tex = b:CreateTexture(nil, "ARTWORK")
        b.tex:SetAllPoints()
        b.tex:SetTexture("Interface\\Common\\ReputationStar")
        b.tex:SetTexCoord(0.5, 1, 0.5, 1)
        b:SetScript("OnEnter", function()
            for i, other in ipairs(rate.stars) do
                other.tex:SetDesaturated(i > n)
            end
        end)
        b:SetScript("OnClick", function()
            HH.Rate(current, n)
            panel:Hide()
        end)
        rate.stars = rate.stars or {}
        rate.stars[n] = b
    end
    local report = W.Button(rate, "Report a problem", 140, function()
        show("report")
    end)
    report:SetPoint("BOTTOMLEFT", 10, 12)
    local skip = W.Button(rate, "Skip", 80, function()
        panel:Hide()
    end)
    skip:SetPoint("BOTTOMRIGHT", -10, 12)

    -- Report
    local rep = CreateFrame("Frame", nil, panel)
    rep:SetPoint("TOPLEFT", 0, -34)
    rep:SetPoint("BOTTOMRIGHT")
    panel.report = rep
    local what = W.Label(rep, "GameFontHighlight")
    what:SetPoint("TOPLEFT", 12, 0)
    what:SetText("What went wrong?")
    for i = 1, 5 do
        local c = CreateFrame("CheckButton", nil, rep, "UIRadioButtonTemplate")
        c:SetPoint("TOPLEFT", 14, -16 - (i - 1) * 20)
        c.label = W.Label(c, "GameFontHighlightSmall")
        c.label:SetPoint("LEFT", c, "RIGHT", 4, 0)
        c:SetScript("OnClick", function(self)
            for _, other in ipairs(reasonButtons) do
                other:SetChecked(other == self)
            end
        end)
        reasonButtons[i] = c
    end
    local noteLabel = W.Label(rep, "GameFontHighlightSmall")
    noteLabel:SetPoint("TOPLEFT", 14, -122)
    noteLabel:SetText("Anything to add (only you see it):")
    rep.note = W.EditBox(rep, WIDTH - 40, 200)
    rep.note:SetPoint("TOPLEFT", 20, -138)
    local send = W.Button(rep, "Report and block", 140, function()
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
    end)
    send:SetPoint("BOTTOMLEFT", 10, 12)
    local back = W.Button(rep, "Back", 80, function()
        show("rate")
    end)
    back:SetPoint("BOTTOMRIGHT", -10, 12)

    -- Log to copy
    local log = CreateFrame("Frame", nil, panel)
    log:SetPoint("TOPLEFT", 0, -34)
    log:SetPoint("BOTTOMRIGHT")
    panel.log = log
    local hint = W.Label(log, "GameFontHighlightSmall")
    hint:SetPoint("TOPLEFT", 12, 0)
    hint:SetWidth(WIDTH - 24)
    hint:SetText("Ctrl+C copies the ride's log. Hitchhiker can't move gold back; for a scam or harassment, also "
        .. "right-click their name and choose Report.")
    local scroll = CreateFrame("ScrollFrame", nil, log, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -34)
    scroll:SetPoint("BOTTOMRIGHT", -32, 42)
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetFontObject("GameFontHighlightSmall")
    box:SetWidth(WIDTH - 50)
    box:SetAutoFocus(false)
    box:SetScript("OnEscapePressed", function()
        panel:Hide()
    end)
    scroll:SetScrollChild(box)
    log.box = box
    local done = W.Button(log, CLOSE or "Close", 80, function()
        panel:Hide()
    end)
    done:SetPoint("BOTTOMRIGHT", -10, 12)
end

local function open(ride, m)
    if not panel then
        create()
    end
    current = ride
    panel.title:SetText(title(ride))
    for i, b in ipairs(panel.rate.stars) do
        b.tex:SetDesaturated(ride.stars == nil or i > ride.stars)
    end
    local reasons = HH.REPORTS[ride.role] or HH.REPORTS.rider
    for i, c in ipairs(reasonButtons) do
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

-- Ask after every ride that got as far as a driver; not after a request nobody took.
HH.On("Ride", function(name, ride)
    if name == "ended" and ride.matched then
        HH.OpenRate(ride)
    elseif name == "cancelled" then
        HH.Print(("%s called off the ride."):format(HH.Display(ride.partner)))
    elseif name == "lost" then
        HH.Print("Another driver got that ride first.")
    elseif name == "assigned" and ride.role == "rider" then
        HH.Print(("%s is coming to pick you up."):format(HH.Display(ride.partner)))
    elseif name == "assigned" then
        HH.Print(("%s confirmed. Head to %s."):format(HH.Display(ride.partner), ride.from.text))
    elseif name == "state" and ride.role == "rider" and ride.state == "arrived" then
        HH.Print(("%s is at your pickup."):format(HH.Display(ride.partner)))
    end
end)
