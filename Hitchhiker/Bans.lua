-- Hitchhiker/Bans.lua
-- Players banned from Hitchhiker, shipped with every release so every copy knows them, online with an admin or not.
-- Key -> server time of the ban. An admin's live unban newer than that lifts it (Network.lua). To update: an admin
-- character's Admin tab, "Copy ban list", paste it over the table below, release.

local _, ns = ...
local HH = ns.HH

HH.SHIPPED_BANS = {
}
