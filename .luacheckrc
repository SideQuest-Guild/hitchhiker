std = "lua51"
max_line_length = 120
unused_args = false -- WoW handler signatures are fixed

globals = {
    "HitchhikerDB", "SLASH_HITCHHIKER1", "SLASH_HITCHHIKER2", "Hitchhiker_OnAddonCompartmentClick",
}

-- The WoW client API the addon reads.
local client = {
    "issecretvalue", "CreateFrame", "UnitExists", "UnitFactionGroup", "UnitLevel", "UnitName", "GetServerTime",
    "GetSubZoneText", "GetZoneText", "GetChannelName", "GetMoney", "GetPlayerTradeMoney",
    "GetTargetTradeMoney", "InCombatLockdown", "InitiateTrade", "FlashClientIcon", "PlaySound",
    "PanelTemplates_SetNumTabs", "PanelTemplates_SetTab", "PanelTemplates_TabResize", "StaticPopup_Hide",
    "StaticPopup_Show", "C_ChatInfo", "C_Timer", "C_Map", "C_TradeInfo", "C_PartyInfo", "ChatFrameUtil",
    "UiMapPoint", "C_NameUtil", "Enum", "TradeFrame", "UIParent", "NUM_CHAT_WINDOWS", "UNKNOWNOBJECT",
    "ERR_TRADE_COMPLETE", "SOUNDKIT", "ACCEPT", "DECLINE", "date", "wipe", "geterrorhandler", "C_SuperTrack",
    "YES", "NO", "CLOSE", "UIErrorsFrame", "GameTooltip", "GetCursorPosition", "C_MapExplorationInfo", -- the Ride tab's map
    "BNGetInfo", "C_UI", "CreateFont", "Mixin", "BackdropTemplateMixin", "LibStub", "GetTime", -- dev mode, themes
    "CreateVector2D", "C_SpellBook", "C_MountJournal", "IsFlyableArea", "GetUnitSpeed", "IsMounted", "IsFlying",
    "Polestar", -- travel estimates (Travel.lua; Polestar is optional)
    "GetPlayerFacing", "WorldMapFrame", "hooksecurefunc", "ShowUIPanel", -- the driver's arrow, the map overlay
    "JoinTemporaryChannel", "LeaveChannelByName", "GetChannelList", -- the ride channel, kept behind General
    "C_RestrictedActions", -- joins wait while the game blocks them
    "GetNumDisplayChannels", "GetChannelDisplayInfo", "GetSelectedDisplayChannel", "SetSelectedDisplayChannel",
    "IsInGuild", "GetGuildInfo", "UnitGUID", "ERR_CHAT_PLAYER_NOT_FOUND_S", -- whispering when the channel is mute
    "C_Spell", "C_Item", "C_SummonInfo", "C_TaxiMap", "C_EncounterJournal", "IsInRaid", "UnitIsUnit", "UnitIsConnected",
    "UnitIsVisible", "UnitAffectingCombat", "PlayerCanTeleport", -- portals, summons and places
    "C_AddOns", "TomTom", "Questie", "UnitOnTaxi", "TaxiFrame", "TaxiRouteMap", "NumTaxiNodes", "TaxiNodeName",
    "TaxiNodeGetType", "IsResting", -- other addons, arrows, the flight map
    "GetTradeTargetItemLink", "GetTradePlayerItemLink", "GetTradeTargetItemInfo", "GetTradePlayerItemInfo", -- food
}

read_globals = {
    SlashCmdList = { fields = { HITCHHIKER = { read_only = false } } },
    StaticPopupDialogs = { read_only = false, other_fields = true },
    UISpecialFrames = { read_only = false, other_fields = true },
    _G = { other_fields = true, read_only = false },
}
for _, name in ipairs(client) do
    table.insert(read_globals, name)
end

-- The WoW client has no `os` or `io`.
files["Hitchhiker/"] = { not_globals = { "os", "io" } }
-- Third-party libraries, kept exactly as their authors ship them.
exclude_files = { "Hitchhiker/Libs/" }
-- The tests define the fake client.
files["tests/"] = { globals = client }
files["tests/"].globals[#client + 1] = "SlashCmdList"
files["tests/"].globals[#client + 2] = "StaticPopupDialogs"
files["tests/"].globals[#client + 3] = "UISpecialFrames"
-- The preview is a whole fake client: it defines the globals the addon reads.
files["tests/preview/"] = { global = false, max_line_length = false, unused = false }
exclude_files[#exclude_files + 1] = "tests/preview/methods.lua" -- generated
exclude_files[#exclude_files + 1] = "tests/preview/fonts.lua"
exclude_files[#exclude_files + 1] = "tests/preview/world.lua"
