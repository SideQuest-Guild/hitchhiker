-- Hitchhiker/UI/Widgets.lua
-- Small builders the window, the ride card and the rating prompt share, all on the game's own templates.

local _, ns = ...
local HH = ns.HH

local W = {}
ns.W = W

W.GREEN, W.GREY, W.GOLD, W.RED = "|cff40ff40", "|cff9d9d9d", "|cffffd100", "|cffff4040"
-- The reputation star Blizzard's reputation panel draws (its lower-right quarter); empty stars are the same, tinted.
W.STAR = "|TInterface\\Common\\ReputationStar:14:14:0:0:32:32:16:32:16:32|t"
W.STAR_EMPTY = "|TInterface\\Common\\ReputationStar:14:14:0:0:32:32:16:32:16:32:70:70:70|t"

function W.Button(parent, text, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width or 100, 22)
    b:SetText(text)
    if onClick then
        b:SetScript("OnClick", onClick)
    end
    return b
end

function W.Label(parent, font, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    fs:SetJustifyH(justify or "LEFT")
    return fs
end

function W.EditBox(parent, width, maxLetters)
    local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    e:SetSize(width, 20)
    e:SetAutoFocus(false)
    e:SetMaxLetters(maxLetters or HH.MAX_TEXT)
    e:SetScript("OnEscapePressed", e.ClearFocus)
    e:SetScript("OnEnterPressed", e.ClearFocus)
    return e
end

--- A checkbox bound to HitchhikerDB.settings[key].
function W.Check(parent, label, key, onChange)
    local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    c:SetSize(24, 24)
    c.label = W.Label(c, "GameFontHighlight")
    c.label:SetPoint("LEFT", c, "RIGHT", 2, 0)
    c.label:SetText(label)
    c:SetScript("OnShow", function(self)
        self:SetChecked(HH.db.settings[key] and true or false)
    end)
    c:SetScript("OnClick", function(self)
        HH.db.settings[key] = self:GetChecked() and true or false
        if onChange then
            onChange(HH.db.settings[key])
        end
        HH.Fire("Changed")
    end)
    return c
end

--- "★★★★☆" for 1 to 5 stars.
function W.Stars(n)
    if not n then
        return ""
    end
    return W.STAR:rep(n) .. W.STAR_EMPTY:rep(5 - n)
end

--- Lets `frame` be dragged and keeps where it was left in HitchhikerDB.settings[key].
function W.Movable(frame, key, handle)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    handle = handle or frame
    handle:EnableMouse(true)
    handle:RegisterForDrag("LeftButton")
    handle:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    handle:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        local p, _, rp, x, y = frame:GetPoint()
        HH.db.settings[key] = { p, rp, x, y }
    end)
end

function W.Place(frame, key, default)
    local p = HH.db.settings[key]
    frame:ClearAllPoints()
    if type(p) == "table" and p[1] then
        frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        frame:SetPoint(unpack(default))
    end
end

--- A dark tooltip-style panel.
function W.Panel(name, parent)
    local f = CreateFrame("Frame", name, parent or UIParent, "BackdropTemplate")
    f:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    f:SetBackdropColor(0.05, 0.05, 0.08, 0.92)
    f:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
    return f
end

--- Shows `ok, reason` from an action: nothing when it worked, the reason in red over the screen when it didn't.
function W.Result(ok, reason)
    if not ok and reason then
        if UIErrorsFrame then
            UIErrorsFrame:AddMessage(reason, 1, 0.3, 0.3)
        else
            HH.Print(reason)
        end
    end
    return ok
end
