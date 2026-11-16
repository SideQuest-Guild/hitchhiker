-- Hitchhiker/UI/Popup.lua
-- The driver's popup: while you're driving and free, each new request that passes your filters pops up with
-- Accept and Decline, with a sound and a taskbar flash (Drive tab settings). One at a time; a request taken by
-- someone else or called off while it's up closes it. Declined ones don't come back.

local _, ns = ...
local HH = ns.HH

local WHICH = "HITCHHIKER_REQUEST"
local queue, declined, showing = {}, {}, nil

local function text(req)
    local lines = {
        ("%s wants a ride%s"):format(HH.Display(req.sender), req.level > 0 and (" (level " .. req.level .. ")") or ""),
        "",
        "From: " .. HH.Where(req.from),
        "To: " .. HH.Where(req.to),
        "Fare: " .. HH.Money(req.fare),
    }
    local rep = HH.Reputation(req.sender)
    if rep then
        lines[#lines + 1] = "You and them: " .. rep
    end
    return table.concat(lines, "\n")
end

local function wanted(req)
    return HH.db.settings.driving and not HH.Ride() and HH.state.open[req.id] == req and not declined[req.id]
        and ns.Rides.Visible(req, HH.db.settings, HH.Faction(), HH.db.blocked)
end

local showNext

StaticPopupDialogs[WHICH] = {
    text = "%s",
    button1 = ACCEPT or "Accept",
    button2 = DECLINE or "Decline",
    timeout = 30,
    whileDead = false,
    hideOnEscape = true,
    showAlert = true,
    OnAccept = function(_, id)
        showing = nil
        ns.W.Result(HH.Offer(id))
    end,
    OnCancel = function(_, id)
        showing = nil
        declined[id] = true
        C_Timer.After(0.2, showNext)
    end,
}

showNext = function()
    if showing then
        return
    end
    while queue[1] do
        local req = table.remove(queue, 1)
        if wanted(req) then
            showing = req.id
            StaticPopup_Show(WHICH, text(req), nil, req.id)
            if HH.db.settings.sound then
                PlaySound(SOUNDKIT and SOUNDKIT.READY_CHECK or 8960)
                if FlashClientIcon then
                    FlashClientIcon()
                end
            end
            return
        end
    end
end

HH.On("Ride", function(name, data)
    if name == "request" then
        queue[#queue + 1] = data
        showNext()
    elseif name == "requestGone" and showing == data.id then
        StaticPopup_Hide(WHICH, data.id)
        showing = nil
        showNext()
    end
end)

--- Turning driving on shows what's already waiting; turning it off or taking a ride closes the popup.
HH.On("Changed", function()
    if showing and (not HH.db.settings.driving or HH.Ride()) then
        StaticPopup_Hide(WHICH, showing)
        showing = nil
    end
end)

function HH.ShowWaitingRequests()
    for _, req in ipairs(HH.OpenRequests()) do
        queue[#queue + 1] = req
    end
    showNext()
end
