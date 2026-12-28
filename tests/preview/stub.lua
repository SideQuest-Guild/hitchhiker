-- tests/preview/stub.lua
-- A headless stand-in for the WoW client, for `record.lua` only (`tests/run_tests.lua` keeps its own small
-- fake and is unaffected). Two halves:
--
-- 1. A small but real widget engine for CreateFrame/CreateTexture/CreateFontString/CreateLine: every object
--    holds LIVE state (current points, size, shown, alpha, scale, texture, texcoord, vertex colour, rotation,
--    blend mode, layer+sublevel, frame level/strata, font, text, justify, wrap, checked, value, ...), not a
--    call log, and resolves its own absolute rect from whatever SetPoint/SetAllPoints/SetSize calls are live
--    right now (a later SetPoint on the same corner replaces an earlier one; ClearAllPoints drops them all).
--    A method that doesn't exist on that widget kind in the real client (methods.lua, generated from
--    Blizzard's own API docs) raises an error naming it; one that exists but isn't implemented here no-ops.
--
-- 2. The engine-facing globals Hitchhiker's non-UI files need (C_Timer, C_Map, GetZoneText/UnitName/GetMoney/
--    BNGetInfo/..., frame event dispatch), enough to load and run every file in Hitchhiker.toc unmodified.
--
-- `Stub.NewClient()` resets every bit of this module's state (clock, frames, timers, world, player) so each
-- scene (record.lua) gets a client nobody has touched yet; combined with loading the addon into a fresh `ns`
-- table per scene, that's a fresh copy of Hitchhiker too.

local PREVIEW_DIR = _G.PREVIEW_DIR or "./"
local FONTS = dofile(PREVIEW_DIR .. "fonts.lua")
local METHODS = dofile(PREVIEW_DIR .. "methods.lua")

local Stub = {}
_G.Stub = Stub

---------------------------------------------------------------------------
-- Text measurement: real Inter advance widths (fonts.lua); classic fonts (any serif/condensed stand-in) use
-- a flat average advance, since what matters there is layout, not Inter's particular metrics.
---------------------------------------------------------------------------

local CLASSIC_ADVANCE = 0.56 -- em, a plain approximation for the game's own font

--- Strips `|cffrrggbb`/`|r` colour escapes and `|Tpath:h:w:...|t` icon escapes down to plain text, returning
-- also the total pixel width the icon escapes themselves take (their declared width field).
local function stripEscapes(s)
    s = tostring(s or "")
    local iconWidth = 0
    s = s:gsub("|T(.-)|t", function(body)
        local w = body:match("^[^:]*:[^:]*:(%-?%d+)")
        iconWidth = iconWidth + (tonumber(w) or 12)
        return ""
    end)
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    return s, iconWidth
end
Stub.PlainText = function(s) return (stripEscapes(s)) end

--- Pixel width of `text` in `fontFamily` (an Inter-* key, or nil for a classic font) at `size`, 1.05x (the
-- game draws text about 5% wider than its own font metrics).
--- LuaJIT has no `utf8` library (that's Lua 5.3+): decodes UTF-8 byte-by-byte into codepoints.
local function utf8Codepoints(s)
    local out, i, n = {}, 1, #s
    while i <= n do
        local b = s:byte(i)
        local cp, len
        if b < 0x80 then
            cp, len = b, 1
        elseif b >= 0xF0 then
            cp, len = b - 0xF0, 4
        elseif b >= 0xE0 then
            cp, len = b - 0xE0, 3
        elseif b >= 0xC0 then
            cp, len = b - 0xC0, 2
        else
            cp, len = b, 1 -- a stray continuation byte: treat as one Latin-1-ish codepoint, not worth failing on
        end
        for k = 1, len - 1 do
            local cb = s:byte(i + k)
            if not cb then break end
            cp = cp * 64 + (cb - 0x80)
        end
        out[#out + 1] = cp
        i = i + len
    end
    return out
end

local function textWidth(fontFamily, size, text)
    local plain, iconWidth = stripEscapes(text)
    local table_ = fontFamily and FONTS[fontFamily]
    local em = 0
    if table_ then
        for _, cp in ipairs(utf8Codepoints(plain)) do
            em = em + (table_[cp] or FONTS.DEFAULT_ADVANCE)
        end
    else
        -- byte-count is close enough for a flat per-character approximation (classic font, no real metrics)
        em = #plain * CLASSIC_ADVANCE
    end
    return em * size * 1.05 + iconWidth
end
Stub.TextWidth = textWidth

--- Greedy word-wrap of `text` into lines no wider than `maxWidth` px; returns the line list.
local function wrapLines(fontFamily, size, text, maxWidth)
    local lines = {}
    for paragraph in (text .. "\n"):gmatch("(.-)\n") do
        local line = ""
        for word in (paragraph .. " "):gmatch("(%S*)%s") do
            if line == "" then
                line = word
            elseif textWidth(fontFamily, size, line .. " " .. word) <= maxWidth then
                line = line .. " " .. word
            else
                lines[#lines + 1] = line
                line = word
            end
        end
        lines[#lines + 1] = line
    end
    return lines
end

--- `text` cut to fit `maxWidth` px, with "..." appended, or `text` unchanged if it already fits.
local function truncate(fontFamily, size, text, maxWidth)
    if textWidth(fontFamily, size, text) <= maxWidth then
        return text, false
    end
    local plain = stripEscapes(text)
    local lo, hi = 0, #plain
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if textWidth(fontFamily, size, plain:sub(1, mid) .. "...") <= maxWidth then
            lo = mid
        else
            hi = mid - 1
        end
    end
    return plain:sub(1, lo) .. "...", true
end

---------------------------------------------------------------------------
-- Font objects: GameFont* (classic, real sizes/colours) and CreateFont (flat themes, Inter).
---------------------------------------------------------------------------

local fontObjects -- name -> { family (nil for classic), size, color = {r,g,b}, justifyH }

local GAME_FONTS = {
    GameFontNormal = { size = 12, color = { 1, 0.82, 0 } },
    GameFontHighlight = { size = 12, color = { 1, 1, 1 } },
    GameFontNormalLarge = { size = 16, color = { 1, 0.82, 0 } },
    GameFontNormalHuge = { size = 20, color = { 1, 0.82, 0 } },
    GameFontHighlightSmall = { size = 10, color = { 1, 1, 1 } },
    GameFontDisableSmall = { size = 10, color = { 0.5, 0.5, 0.5 } },
}

local FontObject = {}
FontObject.__index = FontObject
function FontObject:SetFont(path, size, flags)
    assert(type(size) == "number", "Usage: font:SetFont(fontFile, height, flags)")
    self.path, self.size = path, size
    for key, spec in pairs({ ["Inter-Regular.ttf"] = "Inter-Regular", ["Inter-Medium.ttf"] = "Inter-Medium",
        ["Inter-Bold.ttf"] = "Inter-Bold" }) do
        if path and path:find(key, 1, true) then self.family = spec end
    end
end
function FontObject:SetTextColor(r, g, b) self.color = { r, g, b } end
function FontObject:GetTextColor() return self.color[1], self.color[2], self.color[3] end
function FontObject:SetJustifyH(j) self.justifyH = j end
function FontObject:SetFontObject(parent) -- CopyFontObject-style: start from another font object's settings
    local p = resolveFont(parent)
    if p then
        self.size, self.color, self.family, self.justifyH = p.size, p.color, p.family, p.justifyH
    end
end
function FontObject:GetFont() return self.path, self.size end

function _G.CreateFont(name)
    local f = setmetatable({ size = 12, color = { 1, 1, 1 }, justifyH = "LEFT" }, FontObject)
    fontObjects[name] = f
    _G[name] = name -- the game exposes font objects as globals too, by name
    return f
end

local function resolveFont(fontObjectOrName)
    if type(fontObjectOrName) == "table" then
        return fontObjectOrName
    end
    return fontObjects[fontObjectOrName]
end
Stub.ResolveFont = resolveFont

---------------------------------------------------------------------------
-- The widget engine
---------------------------------------------------------------------------

local FRAC = {
    TOPLEFT = { 0, 0 }, TOP = { 0.5, 0 }, TOPRIGHT = { 1, 0 },
    LEFT = { 0, 0.5 }, CENTER = { 0.5, 0.5 }, RIGHT = { 1, 0.5 },
    BOTTOMLEFT = { 0, 1 }, BOTTOM = { 0.5, 1 }, BOTTOMRIGHT = { 1, 1 },
}
local STRATA_RANK = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6,
    FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }
Stub.STRATA_RANK = STRATA_RANK
Stub.LAYER_RANK = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5 }

local Region = {}
local seq, allObjects, eventFrames = 0, {}, {}
Stub.AllObjects = function() return allObjects end

local sceneName = "?"
function Stub.SetSceneName(name) sceneName = name end

local function warn(fmt, ...)
    io.stderr:write(("[%s] " .. fmt .. "\n"):format(sceneName, ...))
end
Stub.Warn = warn

--- The chain of methods tables (strict dispatch) a kind is checked against; built once from methods.lua.
local function strictIndex(kind)
    return METHODS[kind] or METHODS.Frame
end

local RegionMeta = {}
RegionMeta.__index = function(t, k)
    local fn = rawget(Region, k)
    if fn ~= nil then
        return fn
    end
    -- Only a CamelCase key (every WoW widget method; a plain data field is always lowercase/"__"-prefixed
    -- here) is checked against methods.lua; anything else is a live-state field nobody has set yet (nil).
    if type(k) ~= "string" or not k:match("^%u") then
        return nil
    end
    if strictIndex(rawget(t, "kind"))[k] then
        return function() end -- a real, valid method this stub doesn't implement: a silent no-op
    end
    error(("%s is not a valid method on a %s (strict stub, methods.lua)"):format(tostring(k),
        rawget(t, "kind")), 2)
end

local function newRegion(kind, parent)
    seq = seq + 1
    local o = setmetatable({
        kind = kind, parent = parent, seq = seq, points = {}, shown = true, alpha = 1, scale = 1,
        frameLevel = (parent and parent.frameLevel or 0) + 1,
        layer = "ARTWORK", sublevel = 0, __scripts = {}, __events = {}, children = {},
    }, RegionMeta)
    if parent then
        parent.children[#parent.children + 1] = o
    end
    allObjects[#allObjects + 1] = o
    return o
end

---------------------------------------------------------------------------
-- Points / anchors
---------------------------------------------------------------------------

--- Every shape the real client's SetPoint(point, ...) comes in: (point), (point, x, y), (point, relativeTo),
-- (point, relativeTo, relativePoint), (point, relativeTo, x, y) and (point, relativeTo, relativePoint, x, y).
local function normalizePoint(self, point, a2, a3, a4, a5)
    if a2 == nil then
        return point, self.parent, point, 0, 0
    elseif type(a2) == "number" then
        return point, self.parent, point, a2, a3 or 0
    end
    -- a2 is a region (relativeTo)
    if type(a3) == "string" then
        return point, a2, a3, a4 or 0, a5 or 0
    elseif type(a3) == "number" then
        return point, a2, point, a3, a4 or 0
    end
    return point, a2, point, 0, 0
end

function Region:SetPoint(a1, a2, a3, a4, a5)
    assert(FRAC[a1], "SetPoint: unknown anchor point " .. tostring(a1))
    local point, relativeTo, relativePoint, x, y = normalizePoint(self, a1, a2, a3, a4, a5)
    self.allPointsRel = nil
    self.points[point] = { point = point, rel = relativeTo, relPoint = relativePoint, x = x, y = y }
    self.__rect = nil
end

function Region:ClearAllPoints()
    self.points = {}
    self.allPointsRel = nil
    self.__rect = nil
end

function Region:SetAllPoints(relTo)
    self.allPointsRel = relTo or self.parent
    self.points = {}
    self.__rect = nil
end

function Region:GetNumPoints()
    local n = 0
    for _ in pairs(self.points) do n = n + 1 end
    return n
end

function Region:GetPoint(i)
    local list = {}
    for _, a in pairs(self.points) do list[#list + 1] = a end
    table.sort(list, function(a, b) return a.point < b.point end)
    local a = list[i or 1]
    if not a then return nil end
    return a.point, a.rel, a.relPoint, a.x, a.y
end

function Region:SetSize(w, h)
    self.w, self.h = w, h
    self.wSet, self.hSet = w ~= nil, h ~= nil
    self.__rect = nil
end
function Region:SetWidth(w)
    self.w, self.wSet = w, w ~= nil
    self.__rect = nil
end
function Region:SetHeight(h)
    self.h, self.hSet = h, h ~= nil
    self.__rect = nil
end
function Region:GetSize()
    return self:GetWidth(), self:GetHeight()
end

local function anchorXY(a)
    local relLeft, relTop = a.rel:GetRect()
    local f = FRAC[a.relPoint] or FRAC.CENTER
    return relLeft + f[1] * a.rel:GetWidth() + a.x, relTop + f[2] * a.rel:GetHeight() - a.y
end

-- Every point in creation order, as a tie-break: WoW resolves an ambiguous frame deterministically too, but
-- which anchor "wins" when more than one could fix the same axis rarely matters for a layout/look check.
local POINT_ORDER = { "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM",
    "BOTTOMRIGHT" }

--- The first live anchor (in POINT_ORDER) whose own corner has exactly `frac` on `axis` (1 for x, 2 for y).
local function anchorWithFrac(self, axis, frac)
    for _, k in ipairs(POINT_ORDER) do
        local a = self.points[k]
        if a and FRAC[k][axis] == frac then return a, FRAC[k] end
    end
    return nil
end
local function anyAnchorAtAll(self)
    for _, k in ipairs(POINT_ORDER) do
        if self.points[k] then return self.points[k], FRAC[k] end
    end
    return nil
end

--- Natural (unwrapped) text metrics for a FontString: family/size from its font object, and the measured
-- plain-text width.
local function fontStringMetrics(self)
    local fo = resolveFont(self.fontObject) or { size = self.fontSize or 12, family = nil }
    local family = self.fontFamily or fo.family
    local size = self.fontSize or fo.size or 12
    return family, size
end

--- Computes and memoizes self.__rect = { left, top, width, height }. Width/height, in priority order: explicit
-- SetSize/SetWidth/SetHeight, then anchors implying the opposite edge, then (FontString only) the text's own
-- measured size -- wrapped against an implied width when SetWordWrap(true), else truncated with "..." (and a
-- stderr warning) when an *explicit* width is too small for it.
function Region:GetRect()
    if self.__rect then
        return self.__rect.left, self.__rect.top, self.__rect.width, self.__rect.height
    end
    local left, top, width, height

    if self.allPointsRel then
        local rl, rt = self.allPointsRel:GetRect()
        left, top = rl, rt
        width, height = self.allPointsRel:GetWidth(), self.allPointsRel:GetHeight()
    else
        -- Per axis: an anchor at frac 0 (TOPLEFT/LEFT/BOTTOMLEFT) and one at frac 1 (.../RIGHT/...) together
        -- fix both edges -- the anchor span wins over an explicit SetWidth/SetHeight, exactly like the real
        -- client (anchoring both sides of a frame that also calls SetWidth: the anchors win, not the size).
        local loX, loXf = anchorWithFrac(self, 1, 0)
        local hiX, hiXf = anchorWithFrac(self, 1, 1)
        local loY, loYf = anchorWithFrac(self, 2, 0)
        local hiY, hiYf = anchorWithFrac(self, 2, 1)
        local anyAnchor = next(self.points) ~= nil

        if loX and hiX then
            width = select(1, anchorXY(hiX)) - select(1, anchorXY(loX))
        elseif self.wSet then
            width = self.w
        end
        if loY and hiY then
            height = select(2, anchorXY(hiY)) - select(2, anchorXY(loY))
        elseif self.hSet then
            height = self.h
        end

        if self.kind == "FontString" then
            local family, size = fontStringMetrics(self)
            local text = self.__text or ""
            if text ~= "" then
                if self.wordWrap ~= false and width then
                    local lines = wrapLines(family, size, text, width)
                    self.__lines = lines
                    height = height or (#lines * size * 1.3)
                else
                    self.__lines = { text }
                    local natural = textWidth(family, size, text)
                    if width and natural > width then -- a set width and one from anchors on both sides cut alike
                        local cut, did = truncate(family, size, text, width)
                        self.__lines = { cut }
                        if did then
                            warn("truncated %dpx text to fit %dpx: %q", math.ceil(natural), math.floor(width),
                                Stub.PlainText(text))
                        end
                    end
                    if not width then
                        width = natural
                    end
                    height = height or (size * 1.3)
                end
            else
                self.__lines = {}
                width = width or 0
                height = height or (size * 1.3)
            end
        elseif self.kind == "Line" then
            width, height = width or 1, height or 1
        end

        width = width or 0
        height = height or 0

        -- left = this anchor's absolute X minus (self's own corner fracX) * width; any live anchor fixes X
        -- this way (frac 0: left itself; frac 1: the right edge; frac 0.5: the horizontal centre).
        if loX then
            left = select(1, anchorXY(loX))
        elseif hiX then
            left = select(1, anchorXY(hiX)) - width
        else
            local a, f = anyAnchorAtAll(self)
            if a then left = select(1, anchorXY(a)) - f[1] * width end
        end
        if loY then
            top = select(2, anchorXY(loY))
        elseif hiY then
            top = select(2, anchorXY(hiY)) - height
        else
            local a, f = anyAnchorAtAll(self)
            if a then top = select(2, anchorXY(a)) - f[2] * height end
        end
        left, top = left or 0, top or 0
        if not anyAnchor and not self.allPointsRel then
            left, top = 0, 0
        end
    end
    self.__rect = { left = left, top = top, width = width, height = height }
    return left, top, width, height
end

function Region:GetWidth() return (select(3, self:GetRect())) end
function Region:GetHeight() return (select(4, self:GetRect())) end
function Region:GetLeft() return (self:GetRect()) end
-- The client counts up from the bottom of the screen; the rects here count down from its top.
function Region:GetTop() return 1000 - (select(2, self:GetRect())) end
function Region:GetRight() local l, _, w = self:GetRect() return l + w end
function Region:GetBottom() local _, t, _, h = self:GetRect() return 1000 - (t + h) end
function Region:GetScaledRect() return self:GetRect() end
function Region:GetCenter()
    local l, t, w, h = self:GetRect()
    return l + w / 2, 1000 - (t + h / 2)
end

---------------------------------------------------------------------------
-- Visibility / hierarchy
---------------------------------------------------------------------------

-- OnShow and OnHide run on every frame that comes into or goes out of view, children included.
local function tellVisible(region, kind)
    local script = region.__scripts and region.__scripts[kind]
    if script then script(region) end
    for _, c in ipairs({ unpack(region.children or {}) }) do
        if c.shown then tellVisible(c, kind) end
    end
end
function Region:SetShown(v)
    local now = v and true or false
    if self.shown == now then return end
    self.shown = now
    if not self.parent or self.parent:IsVisible() then
        tellVisible(self, now and "OnShow" or "OnHide")
    end
end
function Region:Show() self:SetShown(true) end
function Region:Hide() self:SetShown(false) end
function Region:IsShown() return self.shown end
function Region:IsVisible()
    local o = self
    while o do
        if not o.shown then return false end
        o = o.parent
    end
    return true
end
function Region:SetParent(p)
    local old = self.parent
    if old then
        for i, c in ipairs(old.children) do
            if c == self then table.remove(old.children, i) break end
        end
    end
    self.parent = p
    if p then p.children[#p.children + 1] = self end
    self.frameLevel = (p and p.frameLevel or 0) + 1
end
function Region:GetParent() return self.parent end
function Region:GetChildren()
    local out = {}
    for _, c in ipairs(self.children) do
        if c.kind ~= "Texture" and c.kind ~= "FontString" and c.kind ~= "Line" then
            out[#out + 1] = c
        end
    end
    return unpack(out)
end
function Region:GetNumChildren()
    local n = 0
    for _, c in ipairs(self.children) do
        if c.kind ~= "Texture" and c.kind ~= "FontString" and c.kind ~= "Line" then n = n + 1 end
    end
    return n
end
function Region:IsObjectType(t)
    if self.kind == t then return true end
    if t == "Region" or t == "ScriptObject" then return true end
    return t == "Frame" and self.kind ~= "Texture" and self.kind ~= "FontString" and self.kind ~= "Line"
end
function Region:GetName() return self.name end
function Region:SetID(id) self.id = id end
function Region:GetID() return self.id or 0 end

function Region:SetFrameStrata(s) self.strata = s end
--- Not snapshotted at creation: a frame that never calls SetFrameStrata itself tracks its parent's strata
-- live (matching a WoW template's XML frameStrata attribute, already in effect before any of the template's
-- Lua-created children exist -- so a later `w:SetFrameStrata("HIGH")` call in ordinary script code, after
-- children were already created, still covers them all the same, rather than leaving earlier children
-- stuck at a stale default and rendering behind the frame's own now-restrata'd chrome).
function Region:GetFrameStrata()
    if self.strata then return self.strata end
    if self.parent then return self.parent:GetFrameStrata() end
    return "MEDIUM"
end
function Region:SetFrameLevel(l) self.frameLevel = l end
function Region:GetFrameLevel() return self.frameLevel or 1 end
function Region:SetToplevel() end
function Region:SetClipsChildren(v) self.clips = v end
function Region:IsMouseOver() return self.__hovered == true end
function Region:SetAlpha(a) self.alpha = a end
function Region:GetAlpha() return self.alpha or 1 end
function Region:SetScale(s) self.scale = s end
function Region:GetScale() return self.scale or 1 end
function Region:GetEffectiveScale()
    return self:GetScale() * (self.parent and self.parent:GetEffectiveScale() or 1)
end

---------------------------------------------------------------------------
-- Scripts / events / mouse / keyboard
---------------------------------------------------------------------------

function Region:SetScript(kind, fn)
    assert(fn == nil or type(fn) == "function", "Usage: self:SetScript(scriptTypeName [, script])")
    self.__scripts[kind] = fn
end
function Region:GetScript(kind) return self.__scripts[kind] end
function Region:HookScript(kind, fn)
    assert(type(fn) == "function", "Usage: self:HookScript(scriptTypeName, script)")
    local prev = self.__scripts[kind]
    self.__scripts[kind] = function(...)
        if prev then prev(...) end
        return fn(...)
    end
end
function Region:RegisterEvent(ev)
    self.__events[ev] = true
    if not self.__registered then
        self.__registered = true
        eventFrames[#eventFrames + 1] = self
    end
end
function Region:RegisterUnitEvent(ev) self:RegisterEvent(ev) end
function Region:UnregisterEvent(ev) self.__events[ev] = nil end
function Region:UnregisterAllEvents() self.__events = {} end
function Region:EnableMouse(v) self.mouseEnabled = v end
function Region:EnableMouseWheel() end
function Region:EnableKeyboard() end
function Region:SetPropagateKeyboardInput() end
function Region:RegisterForDrag() end
function Region:RegisterForClicks() end
function Region:SetMovable(v) self.movable = v end
function Region:SetClampedToScreen() end
function Region:IsForbidden() return false end
function Region:StartMoving() end
function Region:StopMovingOrSizing() end
function Region:SetAttribute(k, v) self.attrs = self.attrs or {}; self.attrs[k] = v end
function Region:GetAttribute(k) return self.attrs and self.attrs[k] end
function Region:SetHitRectInsets() end
function Region:Click() if self.__scripts.OnClick then self.__scripts.OnClick(self, "LeftButton", true) end end
--- Not part of the real API: a convenience for record.lua/scenes.lua to simulate a mouse click without
-- reaching into `self.__scripts` directly.
function Region:SimClick(...) if self.enabled ~= false and self.__scripts.OnClick then self.__scripts.OnClick(self, ...) end end
function Region:Disable() self.enabled = false; if self.__scripts.OnDisable then self.__scripts.OnDisable(self) end end
function Region:Enable() self.enabled = true; if self.__scripts.OnEnable then self.__scripts.OnEnable(self) end end
function Region:SetEnabled(v) if v then self:Enable() else self:Disable() end end
function Region:IsEnabled() return self.enabled ~= false end
function Region:SetAutoFocus() end
function Region:ClearFocus()
    if not self.focused then return end
    self.focused = false
    if self.__scripts.OnEditFocusLost then self.__scripts.OnEditFocusLost(self) end
end
function Region:SetFocus()
    self.focused = true
    if self.__scripts.OnEditFocusGained then self.__scripts.OnEditFocusGained(self) end
end
function Region:HasFocus() return self.focused == true end
function Region:HighlightText(a, b) self.selection = { a or 0, b or #(self.__text or "") } end
function Region:SetNumeric() end
function Region:SetMaxLetters(n) self.maxLetters = n end
function Region:SetMultiLine(v) self.multiLine = v end
function Region:SetHyperlinksEnabled() end
function Region:SetFontString(fs) self.fontStringChild = fs end
function Region:GetFontString() return self.fontStringChild end
function Region:SetCheckedTexture(tex)
    self.checkedTexture = tex
    tex:SetShown(self.checked == true)
end
--- A CheckButton's checked-texture overlay shows automatically while checked, with no Lua needed, exactly as
-- the real client draws it.
function Region:SetChecked(v)
    self.checked = v and true or false
    if self.checkedTexture then
        self.checkedTexture:SetShown(self.checked)
    end
end
function Region:GetChecked() return self.checked and true or false end

---------------------------------------------------------------------------
-- Text / colour / texture live state
---------------------------------------------------------------------------

--- Button:SetFontString(fs) links `fs` as the button's label; SetText/GetText then read and write through
-- it (the button's own `.__text` field is never what's drawn in that case), matching the real client.
function Region:SetText(t)
    if self.fontStringChild then
        self.fontStringChild:SetText(t)
    end
    local changed = self.__text ~= t
    self.__text = t
    if self.multiLine then -- grows with its text
        self:SetHeight((select(2, (t or ""):gsub("\n", "")) + 1) * 15.6)
    end
    if changed and self.kind == "EditBox" and self.__scripts.OnTextChanged then
        self.__scripts.OnTextChanged(self, false)
    end
    self.__rect = nil
end
function Region:GetText()
    if self.fontStringChild then
        return self.fontStringChild:GetText()
    end
    return self.__text or ""
end
function Region:SetFont(path, size, flags)
    assert(type(size) == "number", "Usage: self:SetFont(fontFile, height, flags)")
    self.fontPath, self.fontSize = path, size
    for key, spec in pairs({ ["Inter-Regular.ttf"] = "Inter-Regular", ["Inter-Medium.ttf"] = "Inter-Medium",
        ["Inter-Bold.ttf"] = "Inter-Bold" }) do
        if path and path:find(key, 1, true) then self.fontFamily = spec end
    end
    self.__rect = nil
end
function Region:SetFontObject(font)
    assert(type(font) == "table" or (type(font) == "string" and fontObjects[font] ~= nil),
        "Usage: self:SetFontObject(font)")
    self.fontObject = font
    self.__rect = nil
end
function Region:GetFontObject() return self.fontObject end
function Region:SetTextColor(r, g, b, a) self.textColor = { r, g, b, a or 1 } end
function Region:GetTextColor()
    local c = self.textColor or { 1, 1, 1, 1 }
    return c[1], c[2], c[3], c[4]
end
function Region:SetJustifyH(j) self.justifyH = j end
function Region:SetJustifyV(j) self.justifyV = j end
function Region:SetWordWrap(v) self.wordWrap = v and true or false; self.__rect = nil end
function Region:SetTextInsets(l, r, t, b) self.textInsets = { l, r, t, b } end
function Region:SetMaxLines(n) self.maxLines = n end
function Region:GetStringWidth()
    local family, size = fontStringMetrics(self)
    return textWidth(family, size, self.__text or "")
end
function Region:GetStringHeight()
    local _, _, _, h = self:GetRect()
    return h
end
--- Button:GetTextWidth(): the width of its own label text (its internal font string, or itself when it is
-- one -- SetFontString never got called, e.g. a Button created without a template).
function Region:GetTextWidth()
    local fs = self.fontStringChild
    if fs then return fs:GetStringWidth() end
    return self:GetRect() and self.kind == "FontString" and self:GetStringWidth() or textWidth(nil, 12, self.__text)
end

function Region:SetTexture(tex) self.texture = tex; self.vertexColor = nil end
function Region:GetTexture() return self.texture end
function Region:SetColorTexture(r, g, b, a) self.texture = nil; self.vertexColor = { r, g, b, a or 1 } end
function Region:SetVertexColor(r, g, b, a) self.vertexColor = { r, g, b, a or 1 } end
function Region:GetVertexColor()
    local c = self.vertexColor or { 1, 1, 1, 1 }
    return c[1], c[2], c[3], c[4]
end
function Region:SetTexCoord(...)
    local n = select("#", ...)
    self.texCoord = { ... }
    self.texCoordN = n
end
function Region:SetTextureSliceMargins(l, r, t, b) self.sliceMargins = { l, r, t, b } end
function Region:SetTextureSliceMode(m) self.sliceMode = m end
function Region:SetRotation(rad) self.rotation = rad or 0 end
function Region:SetDesaturated(on) self.gray = on and true or nil end
function Region:SetBlendMode(m) self.blendMode = m end
function Region:SetDrawLayer(layer, sub) self.layer, self.sublevel = layer, sub or 0 end
function Region:GetDrawLayer() return self.layer, self.sublevel end
function Region:SetAtlas() end -- Hitchhiker draws no Blizzard atlases; present so a stray call no-ops

function Region:CreateTexture(name, layer, template, sub)
    local t = newRegion("Texture", self)
    t.name, t.layer, t.sublevel = name, layer or "ARTWORK", sub or 0
    return t
end
function Region:CreateFontString(name, layer, fontObject)
    local fs = newRegion("FontString", self)
    fs.name, fs.layer = name, layer or "ARTWORK"
    if fontObject then fs:SetFontObject(fontObject) end
    return fs
end
function Region:CreateMaskTexture(name, layer)
    local m = newRegion("MaskTexture", self)
    m.name, m.layer = name, layer or "ARTWORK"
    return m
end
function Region:AddMaskTexture(mask) self.masks = self.masks or {}; table.insert(self.masks, mask) end
function Region:CreateLine(name, layer)
    local l = newRegion("Line", self)
    l.name, l.layer = name, layer or "ARTWORK"
    return l
end
function Region:SetStartPoint(point, rel, x, y)
    self.lineStart = { point = point, rel = rel or self.parent, x = x or 0, y = y or 0 }
end
function Region:SetEndPoint(point, rel, x, y)
    self.lineEnd = { point = point, rel = rel or self.parent, x = x or 0, y = y or 0 }
end
function Region:SetThickness(t) self.thickness = t end

---------------------------------------------------------------------------
-- StatusBar / Slider
---------------------------------------------------------------------------

function Region:SetStatusBarTexture(tex) self.texture = tex end
function Region:SetStatusBarColor(r, g, b, a) self.barColor = { r, g, b, a or 1 } end
function Region:SetMinMaxValues(lo, hi) self.min, self.max = lo, hi end
function Region:GetMinMaxValues() return self.min or 0, self.max or 1 end
function Region:SetValue(v) self.value = v end
function Region:GetValue() return self.value or 0 end
function Region:SetOrientation(o) self.orientation = o end

---------------------------------------------------------------------------
-- ScrollFrame
---------------------------------------------------------------------------

function Region:SetScrollChild(c)
    self.scrollChild = c
    c:SetParent(self)
    c:ClearAllPoints()
    c:SetPoint("TOPLEFT")
end
function Region:GetScrollChild() return self.scrollChild end
function Region:SetVerticalScroll(v) self.scrollV = v end
function Region:GetVerticalScroll() return self.scrollV or 0 end
function Region:SetHorizontalScroll(v) self.scrollH = v end
function Region:GetHorizontalScroll() return self.scrollH or 0 end
function Region:UpdateScrollChildRect() end

---------------------------------------------------------------------------
-- Animations: enough that Fade-style helpers can build one without erroring. A still preview has no real
-- transition to show, so Play() jumps straight to OnFinished.
---------------------------------------------------------------------------

local Animation = setmetatable({ kind = "Animation" }, { __index = Region })
local AnimationMeta = { __index = function(t, k)
    local fn = rawget(Animation, k) or rawget(Region, k)
    if fn ~= nil then return fn end
    if type(k) ~= "string" or not k:match("^%u") then return nil end
    if strictIndex("Animation")[k] then return function() end end
    error(tostring(k) .. " is not a valid method on an Animation", 2)
end }
function Animation:SetFromAlpha(a) self.fromAlpha = a end
function Animation:SetToAlpha(a) self.toAlpha = a end
function Animation:SetDuration(d) self.duration = d end
function Animation:SetOrder() end
function Animation:SetSmoothing() end

local AnimationGroup = setmetatable({ kind = "AnimationGroup" }, { __index = Region })
local AnimationGroupMeta = { __index = function(t, k)
    local fn = rawget(AnimationGroup, k) or rawget(Region, k)
    if fn ~= nil then return fn end
    if type(k) ~= "string" or not k:match("^%u") then return nil end
    if strictIndex("AnimationGroup")[k] then return function() end end
    error(tostring(k) .. " is not a valid method on an AnimationGroup", 2)
end }
function AnimationGroup:CreateAnimation(kind)
    local a = setmetatable({ kind = kind, parent = self, __scripts = {} }, AnimationMeta)
    self.animations[#self.animations + 1] = a
    return a
end
function AnimationGroup:Play()
    if self.__scripts.OnFinished then self.__scripts.OnFinished(self) end
end
function AnimationGroup:Stop() end
function AnimationGroup:IsPlaying() return false end
function AnimationGroup:SetScript(k, fn) self.__scripts[k] = fn end
function Region:CreateAnimationGroup()
    return setmetatable({ parent = self, animations = {}, __scripts = {} }, AnimationGroupMeta)
end

---------------------------------------------------------------------------
-- Backdrop (BackdropTemplateMixin): dark fill + a border colour, close enough for a layout/colour check.
---------------------------------------------------------------------------

function Region:SetBackdrop(info)
    self.backdropInfo = info
    if info then
        if not self.__bg then
            self.__bg = self:CreateTexture(nil, "BACKGROUND", nil, -2)
            self.__bg:SetAllPoints(self)
        end
        if not self.__border then
            self.__border = {}
            -- not drawn as 4 real border strips (no 9-slice here): a single outline rect is close enough
            self.__borderTex = self:CreateTexture(nil, "BORDER", nil, -1)
            self.__borderTex:SetAllPoints(self)
        end
        self.__bg:SetColorTexture(0.05, 0.05, 0.08, 0.92)
        self.__borderTex:SetColorTexture(0.6, 0.6, 0.6, 1)
        self.__borderTex.isBorderOutline = true
    end
end
function Region:GetBackdrop() return self.backdropInfo end
function Region:SetBackdropColor(r, g, b, a)
    if self.__bg then self.__bg:SetColorTexture(r, g, b, a or 1) end
end
function Region:GetBackdropColor() return self.__bg and self.__bg:GetVertexColor() end
function Region:SetBackdropBorderColor(r, g, b, a)
    if self.__borderTex then self.__borderTex:SetColorTexture(r, g, b, a or 1) end
end
function Region:GetBackdropBorderColor() return self.__borderTex and self.__borderTex:GetVertexColor() end

---------------------------------------------------------------------------
-- Classic templates: approximate chrome built from ordinary textures/font strings, so the HTML emitter needs
-- no special cases for them. Colours per the game's stone-and-bronze look: dark red buttons, gold text,
-- bronze border, dark stone panel body.
---------------------------------------------------------------------------

local STONE_BODY = { 0.11, 0.09, 0.07, 0.96 }
local BRONZE_BORDER = { 0.55, 0.42, 0.18, 1 }
local BUTTON_RED = { 0.35, 0.07, 0.07, 1 }
local BUTTON_RED_DOWN = { 0.45, 0.1, 0.1, 1 }
local INPUT_BODY = { 0.03, 0.03, 0.03, 0.9 }

local function stoneBorder(f)
    local bg = f:CreateTexture(nil, "BACKGROUND", nil, -2)
    bg:SetAllPoints(f)
    bg:SetColorTexture(unpack(STONE_BODY))
    local border = f:CreateTexture(nil, "BORDER", nil, -1)
    border:SetAllPoints(f)
    border:SetColorTexture(unpack(BRONZE_BORDER))
    local inner = f:CreateTexture(nil, "BORDER")
    inner:SetPoint("TOPLEFT", 2, -2)
    inner:SetPoint("BOTTOMRIGHT", -2, 2)
    inner:SetColorTexture(unpack(STONE_BODY))
    return bg
end

local function templateButton(b)
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(b)
    bg:SetColorTexture(unpack(BUTTON_RED))
    local border = b:CreateTexture(nil, "BORDER")
    border:SetAllPoints(b)
    border:SetColorTexture(unpack(BRONZE_BORDER))
    local inner = b:CreateTexture(nil, "BORDER")
    inner:SetPoint("TOPLEFT", 2, -2)
    inner:SetPoint("BOTTOMRIGHT", -2, 2)
    inner:SetColorTexture(unpack(BUTTON_RED))
    local label = b:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    label:SetPoint("CENTER")
    label:SetJustifyH("CENTER")
    b.fontStringChild = label
    local origSetText, origGetText = b.SetText, b.GetText
    function b:SetText(t) label:SetText(t) end
    function b:GetText() return label:GetText() end
    b:HookScript("OnMouseDown", function(self) bg:SetColorTexture(unpack(BUTTON_RED_DOWN)) end)
    b:HookScript("OnMouseUp", function(self) bg:SetColorTexture(unpack(BUTTON_RED)) end)
end

local function templateCheck(c, radio)
    local size = c:GetWidth() > 0 and c:GetWidth() or 24
    local ring = c:CreateTexture(nil, "ARTWORK")
    ring:SetAllPoints(c)
    ring:SetColorTexture(0.2, 0.2, 0.2, 1)
    local check = c:CreateTexture(nil, "OVERLAY")
    check:SetPoint("TOPLEFT", 3, -3)
    check:SetPoint("BOTTOMRIGHT", -3, 3)
    check:SetColorTexture(radio and 0.85 or 0.95, radio and 0.7 or 0.82, 0, 1)
    local origSetChecked = c.SetChecked
    function c:SetChecked(v)
        self.checked = v and true or false
        check:SetShown(self.checked)
    end
    check:SetShown(false)
end

local function templateInput(e)
    local bg = e:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(e)
    bg:SetColorTexture(unpack(INPUT_BODY))
    local border = e:CreateTexture(nil, "BORDER")
    border:SetAllPoints(e)
    border:SetColorTexture(0.4, 0.4, 0.4, 1)
    local inner = e:CreateTexture(nil, "BORDER")
    inner:SetPoint("TOPLEFT", 1, -1)
    inner:SetPoint("BOTTOMRIGHT", -1, 1)
    inner:SetColorTexture(unpack(INPUT_BODY))
    e:SetFontObject("GameFontHighlight")
    local label = e:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("LEFT", 6, 0)
    label:SetPoint("RIGHT", -6, 0)
    local origSetText = e.SetText
    function e:SetText(t) self.__text = t; label:SetText(t) end
end

local function templateScroll(s)
    local track = s:CreateTexture(nil, "BACKGROUND")
    track:SetPoint("TOPRIGHT", 0, -16)
    track:SetPoint("BOTTOMRIGHT", 0, 16)
    track:SetWidth(16)
    track:SetColorTexture(0.1, 0.1, 0.1, 0.6)
    local thumb = s:CreateTexture(nil, "ARTWORK")
    thumb:SetPoint("TOP", track, "TOP", 0, 0)
    thumb:SetSize(16, 40)
    thumb:SetColorTexture(unpack(BRONZE_BORDER))
end

local function templatePortrait(w, title)
    stoneBorder(w)
    local portrait = w:CreateTexture(nil, "ARTWORK")
    portrait:SetPoint("TOPLEFT", 6, -6)
    portrait:SetSize(42, 42)
    portrait:SetColorTexture(unpack(BRONZE_BORDER))
    w.portrait = portrait
    w.TitleContainer = newRegion("Frame", w)
    w.TitleContainer:SetPoint("TOPLEFT", 50, -6)
    w.TitleContainer:SetPoint("TOPRIGHT", -30, -6)
    w.TitleContainer:SetHeight(30)
    local label = w:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    label:SetPoint("LEFT", w.TitleContainer, "LEFT", 0, 0)
    w.titleText = label
    function w:SetTitle(t) label:SetText(t) end
    function w:SetPortraitToAsset(path) portrait:SetTexture(path) end
    local close = newRegion("Button", w)
    close:SetSize(24, 24)
    close:SetPoint("TOPRIGHT", -4, -4)
    close:SetScript("OnClick", function() w:Hide() end)
    local closeLabel = close:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    closeLabel:SetPoint("CENTER")
    closeLabel:SetText("x")
end

local function templateTab(t)
    local bg = t:CreateTexture(nil, "BACKGROUND")
    bg:SetPoint("TOPLEFT", 0, 0)
    bg:SetPoint("BOTTOMRIGHT", 0, 0)
    bg:SetColorTexture(unpack(BUTTON_RED))
    local label = t:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    label:SetPoint("CENTER")
    t.fontStringChild = label
    function t:SetText(txt) label:SetText(txt) end
    function t:GetText() return label:GetText() end
end

local TEMPLATE_HANDLERS = {
    UIPanelButtonTemplate = templateButton,
    PanelTabButtonTemplate = templateTab,
    UICheckButtonTemplate = function(c) templateCheck(c, false) end,
    UIRadioButtonTemplate = function(c) templateCheck(c, true) end,
    InputBoxTemplate = templateInput,
    InsetFrameTemplate = stoneBorder,
    UIPanelScrollFrameTemplate = templateScroll,
    PortraitFrameTemplate = templatePortrait,
    BackdropTemplate = function() end, -- a real mixin: its methods are already on every Frame (see methods.lua)
    SecureActionButtonTemplate = function() end, -- no visual chrome: an attribute-driven click target
}

---------------------------------------------------------------------------
-- CreateFrame / top level
---------------------------------------------------------------------------

local uiParent
function _G.CreateFrame(kind, name, parent, template)
    local f = newRegion(kind or "Frame", parent or uiParent)
    f.name = name
    if name and name ~= "" then _G[name] = f end
    for one in (template or ""):gmatch("[^,%s]+") do
        local handler = TEMPLATE_HANDLERS[one]
        if handler then
            f.template = (f.template and (f.template .. ",") or "") .. one
            handler(f)
        end
    end
    return f
end

function _G.Mixin(obj, ...)
    for _, mixin in ipairs({ ... }) do
        for k, v in pairs(mixin) do obj[k] = v end
    end
    return obj
end
_G.BackdropTemplateMixin = {} -- SetBackdrop/.../GetBackdropBorderColor already live on every Region/Frame

function _G.hooksecurefunc(a, b, c)
    local tbl, name, hook = a, b, c
    if type(a) == "string" then
        tbl, name, hook = _G, a, b
    end
    local orig = tbl[name]
    tbl[name] = function(...)
        local r = { orig and orig(...) }
        hook(...)
        return unpack(r)
    end
end

---------------------------------------------------------------------------
-- Client state: clock, timers, events, player, world
---------------------------------------------------------------------------

local clock, timers, nextTimer
local player
local devAccountEnabled = true
local known, items, party, trade = {}, {}, {}, {} -- spells, item counts, "party1" -> { name, second, at }, the open trade
local SCRIPT_DIR = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local ITEMS = { [3772] = "Conjured Spring Water", [1487] = "Conjured Pumpernickel", [8078] = "Conjured Sparkling Water",
    [8076] = "Conjured Sweet Roll", [8079] = "Conjured Crystal Water", [22895] = "Conjured Cinnamon Roll" }
local SPELLS = { [6127] = "Conjure Water", [6129] = "Conjure Food", [698] = "Ritual of Summoning", [10059] = "Portal: Stormwind", [11416] = "Portal: Ironforge",
    [11419] = "Portal: Darnassus" }
local WORLD -- uiMapID -> { name, continent, x, y, w, h }; filled in below, forward-declared for GetZoneText

function _G.issecretvalue() return false end
_G.date = os.date
function _G.GetServerTime() return math.floor(clock) end
function _G.GetTime() return clock end
function _G.wipe(t) for k in pairs(t) do t[k] = nil end; return t end
_G.UNKNOWNOBJECT = "Unknown"
_G.SlashCmdList = {}
_G.STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
_G.UISpecialFrames = {}
_G.YES, _G.NO, _G.ACCEPT, _G.DECLINE, _G.CLOSE = "Yes", "No", "Accept", "Decline", "Close"
_G.ERR_TRADE_COMPLETE = "Trade complete."
_G.Enum = { AddOnRestrictionType = { Combat = 0, Encounter = 1, ChallengeMode = 2, PvPMatch = 3, Map = 4, Chat = 5 } }
_G.C_RestrictedActions = { IsAddOnRestrictionActive = function() return false end }
function _G.InCombatLockdown() return false end
function _G.UnitAffectingCombat() return false end
function _G.IsShiftKeyDown() return false end
function _G.IsControlKeyDown() return false end
function _G.IsAltKeyDown() return false end
function _G.GetBindingText(k) return k end
function _G.geterrorhandler() return function(err) error(err, 0) end end

function _G.BNGetInfo()
    if not devAccountEnabled then return nil end
    return 1, "BadMessages#1130"
end

_G.StaticPopupDialogs = {}
function _G.StaticPopup_Show(which, text, _, data)
    _G.StaticPopupDialogs[which].__shown = { text = text, data = data }
end
function _G.StaticPopup_Hide() end

_G.UIErrorsFrame = nil -- Widgets.lua's W.Result falls back to HH.Print when this is nil, which is fine here

_G.GameTooltip = {
    lines = {},
    SetOwner = function(self) self.lines = {} end,
    AddLine = function(self, text) self.lines[#self.lines + 1] = text end,
    SetText = function(self, text) self.lines = { text } end,
    Show = function() end,
    Hide = function() end,
}

---------------------------------------------------------------------------
-- Channels / addon messages
---------------------------------------------------------------------------

local channelIndexes = {}
function _G.JoinTemporaryChannel(name) channelIndexes[name] = (channelIndexes[name] or 0) + 1 end
function _G.LeaveChannelByName(name) channelIndexes[name] = nil end
function _G.GetChannelName(name) return channelIndexes[name] or 0 end
function _G.GetChannelList() return end
_G.NUM_CHAT_WINDOWS = 0
_G.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return true end,
    SendAddonMessage = function() return 0 end,
    SwapChatChannelsByChannelIndex = function() end,
    InChatMessagingLockdown = function() return false end,
    AreOutgoingAddonChatMessagesRestricted = function() return false end,
    GetChannelRosterInfo = function() return {} end,
}
_G.GetNumDisplayChannels = function() return 0 end
_G.GetChannelDisplayInfo = function() end
_G.GetSelectedDisplayChannel = function() end

---------------------------------------------------------------------------
-- Units / party / guild / combat log
---------------------------------------------------------------------------

function _G.UnitExists(u) return u == "player" or party[u] ~= nil end
function _G.UnitName(u)
    local who = u == "player" and player or u == "NPC" and trade or party[u]
    if who then return who.name, who.second end
    return nil
end
function _G.PlayerCanTeleport() return true end
function _G.UnitFactionGroup(u) if u == "player" then return player.faction end end
function _G.UnitClass(u) if u == "player" then return player.class, player.class, 1 end end
function _G.UnitLevel(u) if u == "player" then return player.level end end
function _G.UnitIsConnected() return true end
function _G.UnitIsUnit(a, b) return a == b end
function _G.UnitIsVisible() return true end
function _G.IsInGroup() return false end
function _G.IsInRaid() return false end
function _G.IsResting() return true end
function _G.IsInGuild() return player.guild ~= nil end
function _G.GetGuildInfo() return player.guild end
function _G.UnitGUID() return "Player-6929-0ABCDEF0" end
function _G.GetMoney() return player.money or 0 end
function _G.GetZoneText() return (player.map and WORLD[player.map] and WORLD[player.map].name) or "" end
function _G.GetSubZoneText() return player.subZone or "" end
function _G.GetUnitSpeed() return 0, 7, 0, 0 end
function _G.IsMounted() return false end
function _G.IsFlying() return false end
function _G.IsFlyableArea() return false end
local cursorX, cursorY = 0, 0
function _G.GetCursorPosition() return cursorX, cursorY end
function Stub.SetCursor(x, y) cursorX, cursorY = x, y end
function _G.GetPlayerFacing() return 0 end
_G.C_PartyInfo = { InviteUnit = function() end, LeaveParty = function() end }
_G.C_SpellBook = { IsSpellKnown = function(id) return known[id] == true end }
_G.C_Spell = { GetSpellCooldown = function() return { startTime = 0, duration = 0 } end,
    GetSpellName = function(id) return SPELLS[id] end, GetSpellSubtext = function() return "Rank 4" end }
_G.C_MountJournal = { GetMountIDs = function() return {} end, GetMountInfoByID = function() end }
_G.C_Item = { GetItemCount = function(id) return items[id] or 0 end, GetItemNameByID = function(id) return ITEMS[id] end }
_G.C_SummonInfo = { ConfirmSummon = function() end, GetSummonConfirmSummoner = function() end,
    GetSummonConfirmTimeLeft = function() return 117 end }
_G.C_EncounterJournal = { GetDungeonEntrancesForMap = function() return {} end }
_G.ChatFrameUtil = { SendTell = function() end, AddMessageEventFilter = function() end }
_G.PlaySound = function() end
_G.SOUNDKIT = { READY_CHECK = 8960 }
_G.FlashClientIcon = function() end
_G.InitiateTrade = function() end
_G.GetPlayerTradeMoney = function() return trade.gold or 0 end
_G.GetTargetTradeMoney = function() return 0 end
_G.C_TradeInfo = { SetTradeMoney = function() end }
_G.TradeFrame = nil
_G.C_UI = { Reload = function() end }
_G.ShowUIPanel = function() end
_G.C_NameUtil = { ReplaceSurnameSeparatorWithLinkSeparator = function(s) return (s:gsub(" ", "-", 1)) end }
--- Real signature: PanelTemplates_TabResize(tab, padding, minWidth, ...). The real client auto-sizes a tab's
-- background art to its label; the stub has no tab art to measure, so it sizes the frame itself from the
-- label's measured width plus chrome padding, with a sane minimum.
_G.PanelTemplates_TabResize = function(tab, padding)
    local label = tab.fontStringChild
    local w = (label and label:GetStringWidth() or 40) + (padding or 0) + 32
    tab:SetSize(math.max(w, 70), 32)
end
_G.PanelTemplates_SetNumTabs = function() end
_G.PanelTemplates_SetTab = function() end

---------------------------------------------------------------------------
-- World map: the zones, cities and flight points of the real client (world.lua), under a fake C_Map.
---------------------------------------------------------------------------

local world = dofile(SCRIPT_DIR .. "world.lua")
WORLD = world.maps
WORLD[947] = { name = "Azeroth", type = 1, parent = 0 }
-- Where each continent sits on Azeroth's map: left, top, right, bottom, then yards east, west, south, north
-- (UiMapAssignment, build 1.60.1.71619).
local AZEROTH = { [0] = { 0.5505, 0.0994, 0.8966, 0.8691, -7466.7, 8000, -16000, 6933.3 },
    [1] = { 0.0399, 0.0855, 0.4083, 0.9234, -9600, 6933.3, -12800, 12266.7 } }

local function vec(x, y)
    return { x = x, y = y, GetXY = function(self) return self.x, self.y end }
end
_G.CreateVector2D = vec
_G.UiMapPoint = { CreateFromCoordinates = function(mapID, x, y) return { uiMapID = mapID, position = vec(x, y) } end }

local function mapInfo(mapID)
    local m = WORLD[mapID]
    return m and { name = m.name, mapID = mapID, mapType = m.type, parentMapID = m.parent }
end
-- Yards (x north, y west) to a spot on map `m`, and back.
local function onMap(m, x, y)
    return (m.west - y) / (m.west - m.east), (m.north - x) / (m.north - m.south)
end
local function placeOf(unit)
    local at = unit == "player" and player or party[unit] and party[unit].at
    return at and at.map and at
end

_G.C_Map = {
    GetBestMapForUnit = function(unit) local at = placeOf(unit); return at and at.map end,
    GetPlayerMapPosition = function(_, unit) local at = placeOf(unit); return at and vec(at.x, at.y) end,
    GetMapInfo = mapInfo,
    GetMapInfoAtPosition = function(mapID, u, v)
        local c, best = WORLD[mapID], nil
        if mapID == 947 then
            for id, m in pairs(WORLD) do
                local a = m.type == 2 and AZEROTH[m.continent]
                if a and u >= a[1] and u <= a[3] and v >= a[2] and v <= a[4] then return mapInfo(id) end
            end
            return mapInfo(947)
        end
        local x, y = c.north - v * (c.north - c.south), c.west - u * (c.west - c.east)
        for id, m in pairs(WORLD) do
            if m.type == 3 and m.continent == c.continent and x <= m.north and x >= m.south and y <= m.west
                and y >= m.east and (not best or m.north - m.south < WORLD[best].north - WORLD[best].south) then
                best = id
            end
        end
        return mapInfo(best or mapID)
    end,
    GetMapChildrenInfo = function(mapID)
        local out = {}
        for id in pairs(WORLD) do
            if id ~= mapID then out[#out + 1] = mapInfo(id) end
        end
        table.sort(out, function(a, b) return a.mapID < b.mapID end)
        return out
    end,
    GetMapArtLayerTextures = function(mapID)
        local out = {}
        for i = 1, 12 do out[i] = ("Interface\\AddOns\\Hitchhiker\\Media\\map-%d-%d"):format(mapID, i) end
        return out
    end,
    IsCityMap = function(mapID) return mapID >= 1453 and mapID <= 1458 end,
    OpenWorldMap = function() end,
    GetWorldPosFromMapPos = function(mapID, v)
        local m = WORLD[mapID]
        if not (m and m.continent) then return nil end
        return m.continent, vec(m.north - v.y * (m.north - m.south), m.west - v.x * (m.west - m.east))
    end,
    GetMapPosFromWorldPos = function(continent, v, mapID)
        if not mapID then -- the smallest zone there
            for id, m in pairs(WORLD) do
                if m.type == 3 and m.continent == continent and v.x <= m.north and v.x >= m.south and v.y <= m.west
                    and v.y >= m.east and (not mapID or m.north - m.south < WORLD[mapID].north - WORLD[mapID].south) then
                    mapID = id
                end
            end
        end
        local a = mapID == 947 and AZEROTH[continent]
        if a then
            return mapID, vec(a[1] + (a[6] - v.y) / (a[6] - a[5]) * (a[3] - a[1]),
                a[2] + (a[8] - v.x) / (a[8] - a[7]) * (a[4] - a[2]))
        end
        local m = WORLD[mapID]
        if not m or m.continent ~= continent then return nil end
        return mapID, vec(onMap(m, v.x, v.y))
    end,
    GetUserWaypoint = function() return player.waypoint end,
    SetUserWaypoint = function(point) player.waypoint = point end,
    CanSetUserWaypointOnMap = function() return true end,
}
-- A made-up explored part in every zone, so the preview draws the overlay's path too.
_G.C_MapExplorationInfo = { GetExploredMapTextures = function(mapID)
    return WORLD[mapID].type == 3 and { { textureWidth = 300, textureHeight = 200, offsetX = 350, offsetY = 200,
        fileDataIDs = { "explored-1", "explored-2" } } } or nil
end }
_G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
_G.C_TaxiMap = {
    GetTaxiNodesForMap = function(mapID)
        local m, out = WORLD[mapID], {}
        for _, f in ipairs(world.flights) do
            if m.type == 2 and f.continent == m.continent then
                out[#out + 1] = { nodeID = f.id, name = f.name, position = vec(onMap(m, f.x, f.y)), faction = f.faction }
            end
        end
        return out
    end,
}
_G.WorldMapFrame = nil -- never open during a static capture; Nav.lua's overlay no-ops without it

---------------------------------------------------------------------------
-- Clock / timers / events
---------------------------------------------------------------------------

_G.C_Timer = {
    After = function(delay, fn) timers[#timers + 1] = { at = clock + delay, fn = fn } end,
    NewTicker = function(interval, fn)
        local t = { at = clock + interval, fn = fn, interval = interval }
        timers[#timers + 1] = t
        return { Cancel = function() t.cancelled = true end }
    end,
}

--- Runs every timer due by `clock + seconds` (in order), then every visible frame's OnUpdate in `step`
-- increments, landing the clock exactly `seconds` later.
function Stub.Advance(seconds, step)
    step = step or 1 / 30
    local target = clock + seconds
    while clock < target do
        local dt = math.min(step, target - clock)
        clock = clock + dt
        while true do
            local soonest, idx
            for i, t in ipairs(timers) do
                if not t.cancelled and (not soonest or t.at < soonest.at) and t.at <= clock then
                    soonest, idx = t, i
                end
            end
            if not soonest then break end
            if soonest.interval then soonest.at = clock + soonest.interval else table.remove(timers, idx) end
            soonest.fn()
        end
        for _, f in ipairs(allObjects) do
            if f.kind ~= "Texture" and f.kind ~= "FontString" and f.kind ~= "Line" and f.__scripts.OnUpdate
                and f:IsVisible() then
                f.__scripts.OnUpdate(f, dt)
            end
        end
    end
end

function Stub.FireEvent(event, ...)
    for _, f in ipairs(eventFrames) do
        if f.__events[event] and f.__scripts.OnEvent then
            f.__scripts.OnEvent(f, event, ...)
        end
    end
end

---------------------------------------------------------------------------
-- NewClient: resets every bit of module state for a fresh scene.
---------------------------------------------------------------------------

function Stub.NewClient(opts)
    opts = opts or {}
    seq, allObjects, eventFrames = 0, {}, {}
    timers = {}
    clock = 1735000000
    fontObjects = {}
    for name, spec in pairs(GAME_FONTS) do
        fontObjects[name] = { size = spec.size, color = spec.color, justifyH = "LEFT" }
        _G[name] = name
    end
    player = {
        name = "Demo", second = "Hero", faction = "Alliance", class = "WARRIOR", level = 60, money = 500000,
        map = 1453, x = 0.5, y = 0.5,
    }
    devAccountEnabled = opts.dev ~= false
    known, items, party, trade = {}, {}, {}, {}
    _G.TradeFrame = nil
    uiParent = newRegion("Frame", nil)
    uiParent.name = "UIParent"
    uiParent:SetSize(1600, 1000)
    _G.UIParent = uiParent
    return {
        SetPlayer = function(fields)
            for k, v in pairs(fields) do
                if k == "map" or k == "x" or k == "y" then player[k] = v else player[k] = v end
            end
        end,
        Player = function() return player end,
        known = known,
        items = items,
        trade = trade,
        SetParty = function(...)
            for i, who in ipairs({ ... }) do
                party["party" .. i] = who
            end
        end,
        Fire = Stub.FireEvent,
        Advance = Stub.Advance,
        Now = function() return clock end,
        SetTime = function(t) clock = t end,
    }
end

return Stub
