-- Hitchhiker/UI/Stage.lua
-- The moving picture on the ride card: a dotted route from where you are to where you're going, which curls up into
-- a portal when a Mage or Warlock is about to open one. Everything it shows is real: how far the driver has come, how
-- much of the spell is cast, how many helpers a summon has, how long the portal stays open.
--
--   search   a light runs along the route while drivers are asked
--   route    the dots light up as far as the trip has come, with a marker at the front
--   portal   the route bent into a ring; the dots light up as the spell comes together, and once it's open the ring
--            fills with the portal and counts down
--
-- The bend is geometry, not a crossfade: a strip of length L bent through an angle A lies on a circle of radius L / A,
-- so easing A from 0 to a full turn curls the line into the ring and back. Dots are plain textures placed by hand; no
-- frame with text is ever scaled (the client draws text at the scaled size and leaves it there). It only runs while
-- its card is up, and with "Moving route" off (Settings tab) it jumps straight to each state.

local _, ns = ...
local HH, W = ns.HH, ns.W

local DOTS = 48
local DOT = 4
local RADIUS = 40
local TOP = 8 -- from the stage's top to the line, and to the top of the ring
local EDGE = 6 -- from the stage's sides to the ends of the line
local FLAT, RING = 38, TOP + RADIUS * 2 + 8 -- the stage's height for a route, and with room for the ring
local BEND_FOR, OPEN_FOR, BURST_FOR = 0.85, 0.45, 0.8 -- seconds
local TURN = 2 * math.pi

local function approach(value, target, step)
    if value < target then
        return math.min(target, value + step)
    end
    return math.max(target, value - step)
end

-- Starts and lands gently: the bend is something heavy moving.
local function smooth(t)
    return t * t * t * (t * (t * 6 - 15) + 10)
end

local function easeOut(t)
    return 1 - (1 - t) ^ 4
end

local Stage = {}

--- What to show: { mode, service, from, to (names at the ends), fill (0..1), open, time (text in the ring) }.
function Stage:Set(state)
    self.state = state
    local tint = W.Theme()[state.service]
    if tint ~= self.tint then
        self.tint, self.painted = tint, nil
        for _, t in ipairs({ self.swirl, self.back, self.glow, self.burst, self.mover }) do
            t:SetVertexColor(tint[1], tint[2], tint[3])
        end
    end
    self.from:SetText(state.from)
    self.to:SetText(state.to)
    local flat = state.service == "ride" or state.service == "food" -- no portal to make room for
    local wide = flat and self.width / 2 - 8 or self.width / 2 - RADIUS - 14
    self.from:SetWidth(wide)
    self.to:SetWidth(wide)
    self.time:SetText(state.time or "")
    self.eye:SetShown(state.time ~= nil)
    self:SetHeight(flat and FLAT or RING)
    if not HH.db.settings.motion or self.fresh then
        self:Jump()
    end
end

--- Forget the last ride: the next Set starts where it is instead of moving there.
function Stage:Reset()
    self.fresh = true
end

function Stage:Jump()
    local state = self.state
    self.fresh = nil
    self.bend = state.mode == "portal" and 1 or 0
    self.fill = state.fill
    self.open = state.open and 1 or 0
    self.burstAt, self.painted, self.placed = nil, nil, nil
    self.burst:SetAlpha(0)
    self:Draw()
end

-- Puts the dots, the two ends and the marker on the strip bent as far as `bend` (0 a line, 1 a ring).
function Stage:Place(bend, swell)
    local angle, length = TURN * bend, (self.width - EDGE * 2) * (1 - bend) + TURN * RADIUS * swell * bend
    local middle = self.width / 2
    local function at(s)
        if angle < 0.001 then
            return middle + (s - 0.5) * length, -TOP
        end
        local a, r = angle * (s - 0.5), length / angle
        return middle + math.sin(a) * r, -TOP + RADIUS * (swell - 1) * bend - (1 - math.cos(a)) * r
    end
    for i, dot in ipairs(self.dots) do
        dot:SetPoint("CENTER", self, "TOPLEFT", at((i - 0.5) / DOTS))
    end
    self.start:SetPoint("CENTER", self, "TOPLEFT", at(0))
    self.finish:SetPoint("CENTER", self, "TOPLEFT", at(1))
    self.at = at
end

-- Colours the dots: lit up to `fill`, or around the running light while searching.
function Stage:Paint()
    local off, on = W.Theme().track, self.tint
    local searching = self.state.mode == "search"
    for i, dot in ipairs(self.dots) do
        local s = (i - 0.5) / DOTS
        local lit
        if searching then
            lit = math.max(0, 1 - math.abs(s - self.light) / 0.14)
        else
            lit = math.min(1, math.max(0, (self.fill - s) * DOTS + 0.5))
        end
        dot:SetVertexColor(off[1] + (on[1] - off[1]) * lit, off[2] + (on[2] - off[2]) * lit,
            off[3] + (on[3] - off[3]) * lit)
    end
end

function Stage:Draw()
    local state = self.state
    local bend = smooth(self.bend)
    local swell = 1
    if self.burstAt then -- the ring takes the shock of opening and settles
        swell = 1 + 0.14 * math.exp(-6 * self.burstAt) * math.cos(13 * self.burstAt)
    end
    if self.placed ~= bend or self.burstAt then
        self.placed = bend
        self:Place(bend, swell)
    end
    if state.mode == "search" or self.painted ~= self.fill then
        self.painted = state.mode ~= "search" and self.fill or nil
        self:Paint()
    end
    local ends = math.max(0, 1 - bend * 1.6)
    self.start:SetAlpha(ends)
    self.finish:SetAlpha(ends)
    self.mover:SetAlpha(state.mode == "search" and 0 or ends)
    self.mover:SetPoint("CENTER", self, "TOPLEFT", self.at(math.min(1, math.max(0, self.fill))))
    -- The portal shows faintly while it's being cast, then fills the ring.
    local open = math.max(easeOut(self.open), bend * self.fill * 0.3)
    self.swirl:SetAlpha(open)
    self.back:SetAlpha(open * 0.45)
    self.glow:SetAlpha(easeOut(self.open) * 0.5)
end

function Stage:Tick(dt)
    local state = self.state
    if not state or not HH.db.settings.motion then
        return
    end
    dt = math.min(dt, 0.1) -- a loading screen isn't an animation
    self.bend = approach(self.bend, state.mode == "portal" and 1 or 0, dt / BEND_FOR)
    self.fill = self.fill + (state.fill - self.fill) * (1 - math.exp(-7 * dt))
    if math.abs(state.fill - self.fill) < 0.002 then
        self.fill = state.fill
    end
    local wasOpen = self.open
    -- It opens only once the line has closed into a ring.
    self.open = approach(self.open, state.open and self.bend == 1 and 1 or 0, dt / OPEN_FOR)
    if wasOpen == 0 and self.open > 0 and state.open then
        self.burstAt = 0
    end
    if state.mode == "search" then
        self.clock = (self.clock + dt / 1.7) % 1
        self.light = smooth(self.clock) * 1.3 - 0.15
    end
    if self.open > 0 or self.fill > 0 and self.bend > 0 then
        self.spin = (self.spin + dt * (0.9 + 1.6 * self.open)) % TURN
        self.swirl:SetRotation(-self.spin)
        self.back:SetRotation(self.spin * 2)
    end
    if self.burstAt then
        self.burstAt = self.burstAt + dt
        local t = self.burstAt / BURST_FOR
        if t >= 1 then
            self.burstAt, self.placed = nil, nil
            self.burst:SetAlpha(0)
        else
            local size = RADIUS * 2 * (1 + 1.3 * easeOut(t))
            self.burst:SetSize(size, size)
            self.burst:SetAlpha((1 - t) ^ 2)
        end
    end
    self:Draw()
end

--- The stage, `width` wide. Set what it shows with :Set(state); it moves there by itself.
function W.Stage(parent, width)
    local f = Mixin(CreateFrame("Frame", nil, parent), Stage)
    f:SetSize(width, FLAT)
    f.width = width
    f.bend, f.fill, f.open, f.spin, f.clock, f.light, f.fresh = 0, 0, 0, 0, 0, -0.15, true
    local th = W.Theme()
    local ink = th.flat and th.text or th.title

    local function portal(name, size, sub)
        local t = f:CreateTexture(nil, "ARTWORK", nil, sub)
        t:SetTexture(HH.MEDIA .. "portal-" .. name)
        -- Light adds up on a dark card; on a white one it would vanish, so there it's laid on like ink.
        t:SetBlendMode(th.flat and th.bg[1] > 0.5 and "BLEND" or "ADD")
        t:SetSize(size, size)
        t:SetPoint("CENTER", f, "TOP", 0, -TOP - RADIUS)
        t:SetAlpha(0)
        return t
    end
    f.glow = portal("glow", RADIUS * 4, 0)
    f.back = portal("swirl", RADIUS * 1.5, 1)
    f.swirl = portal("swirl", RADIUS * 2, 2)
    f.burst = portal("burst", RADIUS * 2, 3)

    -- A dark eye in the middle of the portal, for the seconds left.
    f.eye = W.Icon(f, "dot", 30, th.flat and th.bg or { 0.05, 0.05, 0.08 })
    f.eye:SetDrawLayer("ARTWORK", 5)
    f.eye:SetPoint("CENTER", f, "TOP", 0, -TOP - RADIUS)
    f.eye:SetAlpha(0.85)
    f.eye:Hide()
    f.time = W.Label(f, "heading", "CENTER")
    f.time:SetPoint("CENTER", f, "TOP", 0, -TOP - RADIUS)

    f.dots = {}
    for i = 1, DOTS do
        f.dots[i] = W.Icon(f, "dot", DOT, th.track)
    end
    f.start = W.Icon(f, "dot", 9, ink)
    f.finish = W.Icon(f, "square", 10, ink)
    f.mover = W.Icon(f, "dot", 12, ink)
    for _, t in ipairs({ f.start, f.finish, f.mover }) do
        t:SetDrawLayer("OVERLAY", 1)
    end

    f.from = W.Label(f, "small")
    f.from:SetPoint("TOPLEFT", 0, -TOP - 12)
    f.from:SetWordWrap(false)
    f.to = W.Label(f, "small", "RIGHT")
    f.to:SetPoint("TOPRIGHT", 0, -TOP - 12)
    f.to:SetWordWrap(false)

    f:SetScript("OnUpdate", f.Tick)
    return f
end
