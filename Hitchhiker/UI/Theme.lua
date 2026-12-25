-- Hitchhiker/UI/Theme.lua
-- The looks the window, ride card, popup and rating panel can wear (Settings tab; applies on the next reload,
-- since frames are drawn once):
--   classic        the game's own frames and fonts
--   rideshare      a rideshare app's: white sheets, black type, grey inputs, black buttons, Inter
--   rideshareDark  the same app's dark mode: black sheets, white type, white buttons
-- Colours are { r, g, b } in 0..1. Fonts are the game's font objects (classic) or Inter from Media/. `ride`, `portal`,
-- `summon` and `food` tint the services: the theme's own ink, and the Mage's and Warlock's class colours, darkened
-- where they'd be too pale to read.

local _, ns = ...
local HH = ns.HH

local T = {}
ns.Theme = T

local function hex(s)
    return { tonumber(s:sub(1, 2), 16) / 255, tonumber(s:sub(3, 4), 16) / 255, tonumber(s:sub(5, 6), 16) / 255 }
end

T.ORDER = { "classic", "rideshare", "rideshareDark" }

T.THEMES = {
    classic = {
        name = "Classic",
        about = "The game's own frames and fonts.",
        flat = false,
        text = hex("ffffff"), muted = hex("9d9d9d"), title = hex("ffd100"),
        accent = hex("ffd100"), positive = hex("40ff40"), negative = hex("ff4040"),
        ride = hex("ffd100"), portal = hex("3fc7eb"), summon = hex("9a9bf2"), food = hex("3fc7eb"),
        track = hex("5c5c5c"),
        fonts = {
            title = "GameFontNormalLarge", heading = "GameFontNormal", body = "GameFontHighlight",
            small = "GameFontHighlightSmall", muted = "GameFontDisableSmall", big = "GameFontNormalHuge",
            button = "GameFontNormal",
        },
    },
    rideshare = {
        name = "Rideshare",
        about = "A rideshare app: white sheets, black type and buttons.",
        flat = true,
        bg = hex("ffffff"), surface = hex("f6f6f6"), input = hex("eeeeee"), divider = hex("e2e2e2"),
        text = hex("000000"), muted = hex("6b6b6b"), title = hex("000000"),
        accent = hex("276ef1"), positive = hex("05944f"), negative = hex("e11900"),
        ride = hex("000000"), portal = hex("0b7fa3"), summon = hex("5a5bc9"), food = hex("0b7fa3"),
        track = hex("d0d0d0"),
        primary = { bg = hex("000000"), hover = hex("333333"), fg = hex("ffffff") },
        secondary = { bg = hex("eeeeee"), hover = hex("e2e2e2"), fg = hex("000000") },
        danger = { bg = hex("eeeeee"), hover = hex("e2e2e2"), fg = hex("e11900") },
        go = { bg = hex("276ef1"), hover = hex("1e54b7"), fg = hex("ffffff") },
        raised = { bg = hex("ffffff"), hover = hex("f6f6f6"), fg = hex("000000") }, -- on an input or a map
        toggleOn = hex("000000"), knob = hex("ffffff"), star = hex("000000"), starOff = hex("cbcbcb"),
        radius = 8,
    },
    rideshareDark = {
        name = "Rideshare dark",
        about = "The same app in dark mode: black sheets, white type and buttons.",
        flat = true,
        bg = hex("000000"), surface = hex("141414"), input = hex("282828"), divider = hex("333333"),
        text = hex("ffffff"), muted = hex("a6a6a6"), title = hex("ffffff"),
        accent = hex("5b91f5"), positive = hex("06c167"), negative = hex("f25138"),
        ride = hex("ffffff"), portal = hex("3fc7eb"), summon = hex("9a9bf2"), food = hex("3fc7eb"),
        track = hex("4a4a4a"),
        primary = { bg = hex("ffffff"), hover = hex("e2e2e2"), fg = hex("000000") },
        secondary = { bg = hex("282828"), hover = hex("333333"), fg = hex("ffffff") },
        danger = { bg = hex("282828"), hover = hex("333333"), fg = hex("f25138") },
        go = { bg = hex("276ef1"), hover = hex("4b88f5"), fg = hex("ffffff") },
        raised = { bg = hex("000000"), hover = hex("141414"), fg = hex("ffffff") },
        toggleOn = hex("ffffff"), knob = hex("000000"), star = hex("ffffff"), starOff = hex("545454"),
        radius = 8,
    },
}

-- Inter weights and sizes for the flat themes, by role.
local FLAT_FONTS = {
    title = { "Inter-Bold", 20 },
    heading = { "Inter-Bold", 15 },
    body = { "Inter-Medium", 13 },
    small = { "Inter-Regular", 12 },
    muted = { "Inter-Regular", 12 },
    big = { "Inter-Bold", 30 },
    button = { "Inter-Medium", 14 },
}

local current

--- The theme in use: the saved setting, read (and its fonts made) the first time anything asks.
function T.Current()
    if not current and HH.db then
        T.Load()
    end
    return current or T.THEMES.classic
end

--- "|cffrrggbb" for one of the theme's colours ("muted", "accent", "positive", "negative", "title", "text", a service).
function T.Code(role)
    local c = T.Current()[role] or T.Current().text
    return ("|cff%02x%02x%02x"):format(c[1] * 255, c[2] * 255, c[3] * 255)
end

--- The font object for a role ("title", "heading", "body", "small", "muted", "big", "button").
function T.Font(role)
    local theme = T.Current()
    if not theme.flat then
        return theme.fonts[role] or "GameFontHighlight"
    end
    return "HitchhikerFont_" .. role
end

-- Makes the theme's font objects. Called once, after the saved setting is read.
function T.Load()
    current = T.THEMES[HH.db.settings.theme] or T.THEMES.classic
    if not current.flat then
        return
    end
    for role, spec in pairs(FLAT_FONTS) do
        local font = CreateFont("HitchhikerFont_" .. role)
        font:SetFont(HH.MEDIA .. spec[1] .. ".ttf", spec[2], "")
        local c = role == "muted" and current.muted or current.text
        font:SetTextColor(c[1], c[2], c[3])
        font:SetJustifyH("LEFT")
    end
end
