-- Hitchhiker/UI/Widgets.lua
-- The builders every frame is made of, in the theme in use (Theme.lua). Classic uses the game's own templates;
-- the flat themes draw rounded shapes from Media/circle.tga and plain colour, with Inter for type.

local _, ns = ...
local HH, T = ns.HH, ns.Theme

local W = {}
ns.W = W

local CIRCLE = HH.MEDIA .. "circle"
local SQUARE = HH.MEDIA .. "square"
local STAR = HH.MEDIA .. "star"
local SHADOW = HH.MEDIA .. "shadow"

local function theme()
    return T.Current()
end
W.Theme = theme

function W.Flat()
    return theme().flat
end

---------------------------------------------------------------------------
-- Shapes
---------------------------------------------------------------------------

local Fill = {}
Fill.__index = Fill

function Fill:SetColor(c, a)
    for _, t in ipairs(self.bands) do
        t:SetColorTexture(c[1], c[2], c[3], a or 1)
    end
    for _, t in ipairs(self.corners) do
        t:SetVertexColor(c[1], c[2], c[3], a or 1)
    end
end

function Fill:SetShown(shown)
    for _, t in ipairs(self.bands) do
        t:SetShown(shown)
    end
    for _, t in ipairs(self.corners) do
        t:SetShown(shown)
    end
end

--- A rounded rectangle filling `frame`: four quarter circles in the corners and three bands between them.
function W.Fill(frame, color, radius, layer, sub)
    layer, sub = layer or "BACKGROUND", sub or 0
    local f = setmetatable({ bands = {}, corners = {} }, Fill)
    radius = radius or 0
    if radius <= 0 then
        local t = frame:CreateTexture(nil, layer, nil, sub)
        t:SetAllPoints(frame)
        f.bands[1] = t
    else
        local quarters = {
            { "TOPLEFT", 0, 0.5, 0, 0.5 }, { "TOPRIGHT", 0.5, 1, 0, 0.5 },
            { "BOTTOMLEFT", 0, 0.5, 0.5, 1 }, { "BOTTOMRIGHT", 0.5, 1, 0.5, 1 },
        }
        for _, q in ipairs(quarters) do
            local t = frame:CreateTexture(nil, layer, nil, sub)
            t:SetTexture(CIRCLE)
            t:SetTexCoord(q[2], q[3], q[4], q[5])
            t:SetSize(radius, radius)
            t:SetPoint(q[1])
            f.corners[#f.corners + 1] = t
        end
        local middle = frame:CreateTexture(nil, layer, nil, sub)
        middle:SetPoint("TOPLEFT", radius, 0)
        middle:SetPoint("BOTTOMRIGHT", -radius, 0)
        local left = frame:CreateTexture(nil, layer, nil, sub)
        left:SetPoint("TOPLEFT", 0, -radius)
        left:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", radius, radius)
        local right = frame:CreateTexture(nil, layer, nil, sub)
        right:SetPoint("TOPRIGHT", 0, -radius)
        right:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT", -radius, radius)
        f.bands = { middle, left, right }
    end
    f:SetColor(color or { 1, 1, 1 })
    return f
end

--- A soft shadow around `frame` (flat themes).
function W.Shadow(frame, spread)
    spread = spread or 14
    local s = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
    s:SetTexture(SHADOW)
    s:SetPoint("TOPLEFT", -spread, spread - 4)
    s:SetPoint("BOTTOMRIGHT", spread, -spread - 4)
    s:SetVertexColor(0, 0, 0, theme().bg[1] > 0.5 and 0.9 or 0.6)
    return s
end

--- Gives `frame` the look of a surface: "window", "card" (the ride card, the popup) or "panel" (inside a window).
function W.Surface(frame, kind)
    local th = theme()
    if not th.flat then
        if not frame.SetBackdrop then
            Mixin(frame, BackdropTemplateMixin)
        end
        frame:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        frame:SetBackdropColor(0.05, 0.05, 0.08, kind == "panel" and 0.5 or 0.92)
        frame:SetBackdropBorderColor(0.6, 0.6, 0.6, kind == "panel" and 0.6 or 1)
        return
    end
    if kind == "panel" then
        frame.fill = W.Fill(frame, th.surface, th.radius, "BACKGROUND", 1)
    else
        frame.fill = W.Fill(frame, th.bg, kind == "window" and 12 or th.radius + 4, "BACKGROUND", 0)
        W.Shadow(frame)
    end
end

--- A frame drawn as a surface (W.Surface): the ride card, the popup, the rating panel.
function W.Panel(name, parent, kind)
    local f = CreateFrame("Frame", name, parent or UIParent, theme().flat and nil or "BackdropTemplate")
    W.Surface(f, kind or "card")
    return f
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------

--- A font string in a role: "title", "heading", "body", "small", "muted", "big".
function W.Label(parent, role, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", T.Font(role or "body"))
    fs:SetJustifyH(justify or "LEFT")
    return fs
end

--- `text` in one of the theme's colours ("muted", "accent", "positive", "negative", "title").
function W.Color(role, text)
    return T.Code(role) .. text .. "|r"
end

--- A small icon: "dot" (pickup), "square" (destination), "star", or a texture path.
function W.Icon(parent, kind, size, color)
    local t = parent:CreateTexture(nil, "ARTWORK")
    t:SetSize(size, size)
    local th = theme()
    if kind == "dot" then
        t:SetTexture(CIRCLE)
    elseif kind == "square" then
        t:SetTexture(SQUARE)
    elseif kind == "star" then
        t:SetTexture(STAR)
    else
        t:SetTexture(kind)
        return t
    end
    color = color or (th.flat and th.text or { 1, 0.82, 0 })
    t:SetVertexColor(color[1], color[2], color[3])
    return t
end

--- "★★★★☆" as inline textures, for a list row.
function W.Stars(n)
    if not n then
        return ""
    end
    local th = theme()
    local on = th.flat and th.star or { 1, 0.82, 0 }
    local off = th.flat and th.starOff or { 0.3, 0.3, 0.3 }
    local function star(c)
        return ("|T%s:12:12:0:0:32:32:0:32:0:32:%d:%d:%d|t"):format(STAR, c[1] * 255, c[2] * 255, c[3] * 255)
    end
    return star(on):rep(n) .. star(off):rep(5 - n)
end

---------------------------------------------------------------------------
-- Controls
---------------------------------------------------------------------------

local function paint(b)
    local style = b.style
    local c = b.hover and b:IsEnabled() and style.hover or style.bg
    b.fill:SetColor(c)
    local fg = style.fg
    b.label:SetTextColor(fg[1], fg[2], fg[3])
    b:SetAlpha(b:IsEnabled() and 1 or 0.4)
end

--- Makes `b` (any Button, secure ones too) a flat pill in `kind`: "primary", "secondary", "danger" or "go".
function W.FlatButton(b, kind)
    local th = theme()
    b.style = th[kind or "secondary"] or th.secondary
    b.fill = W.Fill(b, b.style.bg, th.radius, "BACKGROUND", 1)
    b.label = b:CreateFontString(nil, "OVERLAY", T.Font("button"))
    b.label:SetPoint("LEFT", 8, 0)
    b.label:SetPoint("RIGHT", -8, 0)
    b.label:SetJustifyH("CENTER")
    b:SetFontString(b.label)
    b:HookScript("OnEnter", function(self)
        self.hover = true
        paint(self)
    end)
    b:HookScript("OnLeave", function(self)
        self.hover = false
        paint(self)
    end)
    b:HookScript("OnEnable", paint)
    b:HookScript("OnDisable", paint)
    paint(b)
    return b
end

--- A button. `kind` picks its weight in the flat themes: "primary" (the main action), "secondary" (default),
-- "danger" (cancel, report) or "go" (accept a ride).
function W.Button(parent, text, width, onClick, kind)
    local flat = theme().flat
    local b = CreateFrame("Button", nil, parent, not flat and "UIPanelButtonTemplate" or nil)
    b:SetSize(width or 100, flat and 32 or 22)
    if flat then
        W.FlatButton(b, kind)
    end
    b:SetText(text)
    if onClick then
        b:SetScript("OnClick", onClick)
    end
    return b
end

--- A text box. `placeholder` shows in grey while it's empty (flat themes).
function W.EditBox(parent, width, maxLetters, placeholder)
    local th = theme()
    local e
    if th.flat then
        e = CreateFrame("EditBox", nil, parent)
        e:SetSize(width, 34)
        W.Fill(e, th.input, th.radius, "BACKGROUND", 1)
        e:SetFontObject(T.Font("body"))
        e:SetTextInsets(12, 12, 0, 0)
        if placeholder then
            e.hint = W.Label(e, "muted")
            e.hint:SetPoint("LEFT", 12, 0)
            e.hint:SetText(placeholder)
            local function update(self)
                self.hint:SetShown(self:GetText() == "" and not self:HasFocus())
            end
            e:HookScript("OnTextChanged", update)
            e:HookScript("OnEditFocusGained", update)
            e:HookScript("OnEditFocusLost", update)
        end
    else
        e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
        e:SetSize(width, 20)
    end
    e:SetAutoFocus(false)
    e:SetMaxLetters(maxLetters or HH.MAX_TEXT)
    e:SetScript("OnEscapePressed", e.ClearFocus)
    e:SetScript("OnEnterPressed", e.ClearFocus)
    return e
end

--- A switch (flat) or checkbox (classic) bound to HitchhikerDB.settings[key]; `key` may instead be
-- { get = fn, set = fn }.
function W.Check(parent, label, key, onChange)
    local th = theme()
    local get = type(key) == "table" and key.get or function()
        return HH.db.settings[key]
    end
    local set = type(key) == "table" and key.set or function(v)
        HH.db.settings[key] = v
    end
    local c
    if th.flat then
        c = CreateFrame("CheckButton", nil, parent)
        c:SetSize(40, 24)
        c.track = W.Fill(c, th.input, 12, "BACKGROUND", 1)
        c.knob = c:CreateTexture(nil, "ARTWORK")
        c.knob:SetTexture(CIRCLE)
        c.knob:SetSize(18, 18)
        c.paint = function(self)
            local on = self:GetChecked()
            self.track:SetColor(on and th.toggleOn or th.divider)
            local k = on and th.knob or { 1, 1, 1 }
            self.knob:SetVertexColor(k[1], k[2], k[3])
            self.knob:ClearAllPoints()
            self.knob:SetPoint(on and "RIGHT" or "LEFT", on and -3 or 3, 0)
        end
        c.label = W.Label(c, "body")
        c.label:SetPoint("LEFT", c, "RIGHT", 10, 0)
    else
        c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
        c:SetSize(24, 24)
        c.label = W.Label(c, "body")
        c.label:SetPoint("LEFT", c, "RIGHT", 2, 0)
    end
    c.label:SetText(label)
    c:SetScript("OnShow", function(self)
        self:SetChecked(get() and true or false)
        if self.paint then
            self:paint()
        end
    end)
    c:SetScript("OnClick", function(self)
        set(self:GetChecked() and true or false)
        if self.paint then
            self:paint()
        end
        if onChange then
            onChange(self:GetChecked() and true or false)
        end
        HH.Fire("Changed")
    end)
    return c
end

--- A radio button: a ring that fills when picked (flat), or the game's radio (classic). Group them yourself.
function W.Radio(parent, label)
    local th = theme()
    local r
    if th.flat then
        r = CreateFrame("CheckButton", nil, parent)
        r:SetSize(20, 20)
        local ring = r:CreateTexture(nil, "ARTWORK")
        ring:SetTexture(HH.MEDIA .. "ring")
        ring:SetAllPoints()
        ring:SetVertexColor(th.text[1], th.text[2], th.text[3])
        local dot = r:CreateTexture(nil, "OVERLAY")
        dot:SetTexture(CIRCLE)
        dot:SetSize(10, 10)
        dot:SetPoint("CENTER")
        dot:SetVertexColor(th.text[1], th.text[2], th.text[3])
        r:SetCheckedTexture(dot)
    else
        r = CreateFrame("CheckButton", nil, parent, "UIRadioButtonTemplate")
    end
    r.label = W.Label(r, "small")
    r.label:SetPoint("LEFT", r, "RIGHT", 6, 0)
    r.label:SetText(label or "")
    return r
end

--- A box for a list: the game's inset (classic) or a soft grey panel (flat).
function W.Inset(parent)
    if theme().flat then
        local f = CreateFrame("Frame", nil, parent)
        W.Surface(f, "panel")
        return f
    end
    local f = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")
    return f
end

--- A one-pixel line in the theme's divider colour.
function W.Divider(parent)
    local t = parent:CreateTexture(nil, "ARTWORK")
    local th = theme()
    local c = th.flat and th.divider or { 0.4, 0.4, 0.4 }
    t:SetColorTexture(c[1], c[2], c[3], 1)
    t:SetHeight(1)
    return t
end

--- The pickup dot and destination square joined by a line, with the two place names: the route block on the ride
-- card and the popup. Returns the frame; set the text with :SetRoute(from, to).
function W.Route(parent, width)
    local th = theme()
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(width, 46)
    local c = th.flat and th.text or { 1, 0.82, 0 }
    local dot = W.Icon(f, "dot", 9, c)
    dot:SetPoint("TOPLEFT", 4, -5)
    local square = W.Icon(f, "square", 11, c)
    square:SetPoint("TOPLEFT", 3, -30)
    local line = f:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(c[1], c[2], c[3], 0.6)
    line:SetWidth(1)
    line:SetPoint("TOP", dot, "BOTTOM", 0, -2)
    line:SetPoint("BOTTOM", square, "TOP", 0, 1)
    f.from = W.Label(f, "body")
    f.from:SetPoint("LEFT", dot, "RIGHT", 10, 0)
    f.from:SetPoint("RIGHT", f, "RIGHT", 0, 0)
    f.from:SetWordWrap(false)
    f.to = W.Label(f, "body")
    f.to:SetPoint("LEFT", square, "RIGHT", 9, 0)
    f.to:SetPoint("RIGHT", f, "RIGHT", 0, 0)
    f.to:SetWordWrap(false)
    function f:SetRoute(from, to)
        self.from:SetText(from)
        self.to:SetText(to)
    end
    return f
end

---------------------------------------------------------------------------
-- Placement
---------------------------------------------------------------------------

--- Lets `frame` be dragged by `handle` and keeps where it was left in HitchhikerDB.settings[key].
function W.Movable(frame, key, handle)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    handle = handle or frame
    handle:EnableMouse(true)
    handle:RegisterForDrag("LeftButton")
    handle:SetScript("OnDragStart", function()
        if frame.dragLocked and frame.dragLocked() then
            return
        end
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

---------------------------------------------------------------------------
-- Windows and tabs
---------------------------------------------------------------------------

--- A window: the game's portrait frame (classic) or a rounded sheet with a header and close button (flat).
-- Returns it with .content (the area to build in) and .status (a line along the bottom).
function W.Window(name, title, width, height)
    local th = theme()
    local w
    if th.flat then
        w = CreateFrame("Frame", name, UIParent)
        w:SetSize(width, height)
        W.Surface(w, "window")
        local icon = w:CreateTexture(nil, "ARTWORK")
        icon:SetTexture(HH.ICON)
        icon:SetSize(28, 28)
        icon:SetPoint("TOPLEFT", 18, -16)
        w.title = W.Label(w, "title")
        w.title:SetPoint("LEFT", icon, "RIGHT", 10, 0)
        w.title:SetText(title)
        local close = CreateFrame("Button", nil, w)
        close:SetSize(30, 30)
        close:SetPoint("TOPRIGHT", -14, -15)
        local cfill = W.Fill(close, th.input, 15, "BACKGROUND", 1)
        local x = W.Label(close, "heading", "CENTER")
        x:SetPoint("CENTER", 0, 1)
        x:SetText("\195\151") -- U+00D7 multiplication sign
        close:SetScript("OnEnter", function()
            cfill:SetColor(th.divider)
        end)
        close:SetScript("OnLeave", function()
            cfill:SetColor(th.input)
        end)
        close:SetScript("OnClick", function()
            w:Hide()
        end)
        w.header = CreateFrame("Frame", nil, w)
        w.header:SetPoint("TOPLEFT")
        w.header:SetPoint("TOPRIGHT", -50, 0)
        w.header:SetHeight(58)
        w.content = CreateFrame("Frame", nil, w)
        w.content:SetPoint("TOPLEFT", 20, -104)
        w.content:SetPoint("BOTTOMRIGHT", -20, 40)
        w.status = W.Label(w, "muted")
        w.status:SetPoint("BOTTOMLEFT", 22, 16)
    else
        w = CreateFrame("Frame", name, UIParent, "PortraitFrameTemplate")
        w:SetSize(width, height)
        w:SetTitle(title)
        if w.SetPortraitToAsset then
            w:SetPortraitToAsset(HH.ICON_SQUARE)
        end
        w.header = w.TitleContainer or w
        w.content = CreateFrame("Frame", nil, w)
        w.content:SetPoint("TOPLEFT", 18, -66)
        w.content:SetPoint("BOTTOMRIGHT", -18, 34)
        w.status = W.Label(w, "small")
        w.status:SetPoint("BOTTOMLEFT", 18, 12)
    end
    w:SetFrameStrata("HIGH")
    w:SetToplevel(true)
    w:EnableMouse(true)
    w:Hide()
    table.insert(UISpecialFrames, name)
    return w
end

--- Tabs for window `w`: pills under the header (flat) or the game's tabs along the bottom (classic). `onSelect(i)`
-- runs on a click. Returns a function that shows tab i as picked, and the tab buttons.
function W.Tabs(w, names, onSelect)
    local th = theme()
    local tabs = {}
    if th.flat then
        local x = 20
        for i, name in ipairs(names) do
            local t = CreateFrame("Button", nil, w)
            t.fill = W.Fill(t, th.input, 16, "BACKGROUND", 1)
            t.label = W.Label(t, "button", "CENTER")
            t.label:SetPoint("CENTER")
            t.label:SetText(name)
            t:SetSize(t.label:GetStringWidth() + 32, 32)
            t:SetPoint("TOPLEFT", x, -62)
            x = x + t:GetWidth() + 8
            t:SetScript("OnClick", function()
                onSelect(i)
            end)
            tabs[i] = t
        end
        return function(picked)
            for i, t in ipairs(tabs) do
                local style = i == picked and th.primary or th.secondary
                t.fill:SetColor(style.bg)
                t.label:SetTextColor(style.fg[1], style.fg[2], style.fg[3])
            end
        end, tabs
    end
    local name = w:GetName()
    for i, label in ipairs(names) do
        local t = CreateFrame("Button", name .. "Tab" .. i, w, "PanelTabButtonTemplate")
        t:SetID(i)
        t:SetText(label)
        if i == 1 then
            t:SetPoint("TOPLEFT", w, "BOTTOMLEFT", 12, 2)
        else
            t:SetPoint("LEFT", tabs[i - 1], "RIGHT", -16, 0)
        end
        t:SetScript("OnClick", function()
            onSelect(i)
        end)
        if PanelTemplates_TabResize then
            PanelTemplates_TabResize(t, 0)
        end
        tabs[i] = t
    end
    PanelTemplates_SetNumTabs(w, #names)
    return function(picked)
        PanelTemplates_SetTab(w, picked)
    end, tabs
end

---------------------------------------------------------------------------
-- Messages
---------------------------------------------------------------------------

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
