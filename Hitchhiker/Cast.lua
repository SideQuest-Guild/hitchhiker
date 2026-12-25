-- Hitchhiker/Cast.lua
-- Moves portal and summon rides along by watching the game, so nobody has to report what everyone can see:
--
--   as the Mage or Warlock   the rider joining your group (or you meeting them) starts the next step, your cast bar
--                            shows on the rider's card, and the finished spell opens the ride. You press the ride
--                            card's button to cast; no addon can do it for you.
--   as the rider             the summon window shows on the card, and landing at the destination ends the trip.
--
-- Unit, spell and summon values can be secret in fights and instances; then nothing moves by itself and the card's own
-- buttons do it.

local _, ns = ...
local HH = ns.HH
local S = ns.Services
local readable = HH.Readable

local C = {}
ns.Cast = C

C.MEET = 40 -- yards: a Mage and rider this close are together
C.BESIDE = 100 -- yards: a rider this close to their Warlock has landed
C.TEST_CAST = 4 -- seconds a pretend cast takes on a test ride

local offered -- the summon the game is offering you: { ride, ends (GetTime) }

--- Seconds left to accept the summon for `ride`, or nil when there's none to accept.
function C.Offered(ride)
    if not offered or offered.ride ~= ride then
        return nil
    end
    local left = offered.ends - GetTime()
    return left > 0 and left or nil
end

--- Take the summon the game is offering. True, or false and why. Call it from a click.
function C.Accept()
    if UnitAffectingCombat("player") or not PlayerCanTeleport() then
        return false, "You can't be summoned in a fight. Get clear, then try again."
    end
    C_SummonInfo.ConfirmSummon()
    StaticPopup_Hide("CONFIRM_SUMMON")
    return true
end

-- Whether you, the rider, are where `ride` goes: on the city's own map for a portal, since you can ask for one from
-- just outside its walls.
local function there(ride)
    local here = HH.Here()
    if ride.service == "portal" then
        return here.map == ride.to.map
    end
    local yards = HH.Yards(here, ride.to)
    return yards ~= nil and yards <= S.LANDED
end

local helpersSaid -- the helper count the rider last got

local function check()
    local ride = HH.state and HH.Ride()
    if not ride or ride.service == "ride" or ride.test then
        return
    end
    local carries = ride.service == "food" -- a Mage bringing something: only the meeting shows by itself
    local step = ns.Rides.ORDER[ride.state]
    if step < 1 or step > 3 then
        return
    end
    if ride.role == "rider" then
        if not carries and (ride.ahead or 0) == 0 and there(ride) then
            HH.Landed()
        elseif ride.via and ride.state == "assigned" then
            local unit = HH.PartyUnit(ride.partner)
            local yards = unit and (ride.service == "summon" and 0 or HH.Yards(nil, HH.UnitPlace(unit)))
            if yards and yards <= C.MEET then
                ns.Booking.Met(ride)
            end
        end
        return
    end
    local unit = HH.PartyUnit(ride.partner)
    if ride.state == "assigned" and unit then
        if ride.service == "summon" then
            HH.Advance("arrived")
        else
            local yards = HH.Yards(nil, HH.UnitPlace(unit))
            if yards and yards <= C.MEET then
                HH.Advance("arrived")
            end
        end
    elseif ride.service == "summon" and ride.state == "riding" and unit then
        -- Their copy says when they land; seeing them here does too, for when that got lost or they have no Hitchhiker.
        local yards = HH.Yards(nil, HH.UnitPlace(unit))
        if yards and yards <= C.BESIDE then
            HH.Advance("dropped")
            return
        end
    end
    if ride.service == "summon" and not ride.castAt then
        local n = math.min(S.Helpers(ride.partner), S.HELPERS)
        if helpersSaid ~= ride.id .. n then
            helpersSaid = ride.id .. n
            HH.Casting(0, n)
        end
    end
end

--- The ride you cast for and its spell, when `spellID` is that spell.
local function casting(spellID)
    local ride = HH.state and HH.Ride()
    if not ride or ride.role ~= "driver" or ride.service == "ride" or ride.service == "food" then
        return nil
    end
    local spell = S.Spell(ride)
    return spell and readable(spellID) == spell.spell and ride or nil
end

--- A test ride has no spell to cast: pretend, then open it (developer mode).
function C.Pretend(seat)
    local ride = HH.Ride(seat)
    HH.Casting(C.TEST_CAST, S.HELPERS, seat)
    C_Timer.After(C.TEST_CAST, function()
        if HH.Ride(seat) == ride and ride.castAt then
            HH.Advance("riding", seat)
        end
    end)
end

local handlers = {}
local castNow -- the cast on your bar, by its GUID: pressing the button again mid-cast fails under another one

function handlers.UNIT_SPELLCAST_START(_, cast, spellID)
    local ride = casting(spellID)
    if ride then
        castNow = readable(cast)
        HH.Casting(S.CAST[ride.service], math.min(S.Helpers(ride.partner), S.HELPERS))
    end
end

-- However it ended, it isn't being cast any more. Success comes with its own event, before or after this one.
local function stopped(_, cast, spellID)
    local ride = casting(spellID)
    if ride and ride.castAt and readable(cast) == castNow then
        HH.Casting(0, ride.helpers or 0)
    end
end
handlers.UNIT_SPELLCAST_STOP = stopped
handlers.UNIT_SPELLCAST_FAILED = stopped
handlers.UNIT_SPELLCAST_INTERRUPTED = stopped

function handlers.UNIT_SPELLCAST_SUCCEEDED(_, _, spellID)
    local ride = casting(spellID)
    if not ride then
        return
    end
    if ride.state == "riding" then -- cast again: the last portal closed, or the summon was missed
        HH.Reopen()
    else
        HH.Advance("riding")
    end
end

function handlers.CONFIRM_SUMMON()
    local ride = HH.state and HH.Ride()
    if not ride or ride.role ~= "rider" or ride.service ~= "summon" then
        return
    end
    local who = HH.Key(C_SummonInfo.GetSummonConfirmSummoner())
    if who and who ~= ride.partner and not (ride.via and HH.PartyUnit(who)) then
        return -- someone else in the group is summoning you (elsewhere, one of a crew does)
    end
    offered = { ride = ride, ends = GetTime() + (readable(C_SummonInfo.GetSummonConfirmTimeLeft()) or 120) }
    HH.Fire("Ride", "summon", ride, HH.state)
    HH.Fire("Changed")
end

function handlers.CANCEL_SUMMON()
    if offered then
        offered = nil
        HH.Fire("Changed")
    end
end

handlers.GROUP_ROSTER_UPDATE = check
handlers.ZONE_CHANGED_NEW_AREA = check

function handlers.PLAYER_LOGIN()
    C_Timer.NewTicker(1, check)
end

local events = CreateFrame("Frame")
for event in pairs(handlers) do
    if event:find("^UNIT_SPELLCAST") then
        events:RegisterUnitEvent(event, "player")
    else
        events:RegisterEvent(event)
    end
end
events:SetScript("OnEvent", function(_, event, ...)
    handlers[event](...)
end)
C.Handlers = handlers -- the tests call these directly
