-- Hitchhiker/UI/Minimap.lua
-- Ways in from the minimap: Hitchhiker's entry in the game's addon compartment (through the .toc's
-- AddonCompartmentFunc), and a button on the minimap rim drawn by LibDBIcon-1.0 from a LibDataBroker launcher, so
-- minimap button collectors and broker bars list it too. Left-click opens the window, right-click the Settings tab.
-- The rim button can be hidden on the Settings tab.

local _, ns = ...
local HH = ns.HH

local NAME = "Hitchhiker"
local SETTINGS_TAB = 4

local function click(mouseButton)
    HH.Toggle(mouseButton == "RightButton" and SETTINGS_TAB or 1)
end

function Hitchhiker_OnAddonCompartmentClick(_, mouseButton)
    click(mouseButton)
end

local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
local DBIcon = LibStub and LibStub("LibDBIcon-1.0", true)
if not (LDB and DBIcon) then
    return -- headless tests
end

local launcher = LDB:NewDataObject(NAME, {
    type = "launcher",
    label = NAME,
    icon = HH.ICON_SQUARE,
    OnClick = function(_, mouseButton)
        click(mouseButton)
    end,
    OnTooltipShow = function(tooltip)
        tooltip:AddLine(NAME)
        local ride = HH.Ride()
        if ride then
            tooltip:AddLine(("%s: %s"):format(ride.role == "rider" and "Your ride" or "Driving",
                HH.STATE_TEXT[ride.state] or ride.state), 1, 1, 1)
        elseif HH.db and HH.db.settings.driving then
            tooltip:AddLine("You're on duty.", 1, 1, 1)
        end
        if HH.state then
            local n = ns.Directory.Counts()
            tooltip:AddLine(("On duty: %d drivers, %d portals, %d summons, %d with food"):format(n.ride, n.portal,
                n.summon, n.food), 1, 1, 1)
        end
        local earned = HH.db and HH.Earnings()
        if earned and earned.today.gold > 0 then
            tooltip:AddLine("Earned today: " .. HH.Money(earned.today.gold), 1, 1, 1)
        end
        tooltip:AddLine("Click for the window, right-click for settings.", 0.7, 0.7, 0.7)
        tooltip:AddLine("Drag to move it round the minimap.", 0.7, 0.7, 0.7)
    end,
})

--- Show or hide the rim button (Settings tab) and remember it.
function HH.SetMinimapShown(shown)
    HH.db.minimap.hide = not shown
    DBIcon:Refresh(NAME, HH.db.minimap)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function()
    DBIcon:Register(NAME, launcher, HH.db.minimap)
end)
