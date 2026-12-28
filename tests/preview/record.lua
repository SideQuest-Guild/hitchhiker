#!/usr/bin/env luajit
-- tests/preview/record.lua [name-filter]
--
-- Builds the real Hitchhiker UI code (Hitchhiker/UI/*.lua, unmodified) under tests/preview/stub.lua's fake
-- client, runs every scene in scenes.lua (a fresh client and a fresh copy of the addon each), and writes one
-- static HTML page per captured moment to tests/preview/html/*.html, painted in WoW's own order (strata,
-- frame level, draw layer, sublevel). `screenshot.mjs` turns those into tests/preview/out/*.png. This is a
-- LAYOUT AND LOOK check, not a pixel-identical render of the game: see README.md.

local SCRIPT_DIR = (arg and arg[0] and arg[0]:match("(.*/)")) or "./"
local ROOT = SCRIPT_DIR .. "../../"
local HTML_DIR = SCRIPT_DIR .. "html/"
local OUT_DIR = SCRIPT_DIR .. "out/"
os.execute("mkdir -p " .. HTML_DIR .. " " .. OUT_DIR .. " " .. SCRIPT_DIR .. "tex")

_G.PREVIEW_DIR = SCRIPT_DIR
local Stub = dofile(SCRIPT_DIR .. "stub.lua")

local FILTER = arg and arg[1]

---------------------------------------------------------------------------
-- The addon's own file list, in Hitchhiker.toc's order (never a hard-coded list): someone else edits these
-- files while this script runs. `Libs\` is skipped per the assignment (LibStub absent is a supported path).
---------------------------------------------------------------------------

local function addonFiles()
    local files = {}
    for line in io.lines(ROOT .. "Hitchhiker/Hitchhiker.toc") do
        local f = line:match("^([^#%s].-)%s*$")
        if f and f ~= "" and not f:find("^Libs") then
            files[#files + 1] = (f:gsub("\\", "/"))
        end
    end
    return files
end
local ADDON_FILES = addonFiles()

--- Loads a fresh copy of Hitchhiker into a brand new `ns` table (every file takes `(addonName, ns)`, so
-- nothing but what's passed in is shared between scenes), and returns it.
local function loadAddon()
    local ns = {}
    for _, f in ipairs(ADDON_FILES) do
        local chunk, err = loadfile(ROOT .. "Hitchhiker/" .. f)
        if not chunk then error("loading " .. f .. ": " .. tostring(err), 0) end
        local ok, runerr = pcall(chunk, "Hitchhiker", ns)
        if not ok then error("running " .. f .. ": " .. tostring(runerr), 0) end
    end
    return ns
end

---------------------------------------------------------------------------
-- HTML emission helpers
---------------------------------------------------------------------------

local function esc(s)
    s = tostring(s or "")
    return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function css(c)
    return ("rgba(%d,%d,%d,%.3f)"):format((c[1] or 1) * 255, (c[2] or 1) * 255, (c[3] or 1) * 255, c[4] or 1)
end

--- The CSS family name for an addon font role (an Inter-* key from stub.lua's fontFamily, or nil for a
-- classic GameFont*, which gets a plain serif/condensed stand-in -- the look, not Blizzard's exact font).
local FONT_FAMILY_CSS = {
    ["Inter-Regular"] = "'Inter', sans-serif", ["Inter-Medium"] = "'Inter Medium', 'Inter', sans-serif",
    ["Inter-Bold"] = "'Inter', sans-serif",
}
local FONT_WEIGHT_CSS = { ["Inter-Regular"] = 400, ["Inter-Medium"] = 500, ["Inter-Bold"] = 700 }

local function fontCss(family)
    if not family then
        return "'Friz Quadrata', 'Georgia', serif", 400
    end
    return FONT_FAMILY_CSS[family] or "'Inter', sans-serif", FONT_WEIGHT_CSS[family] or 400
end

--- A texture's WoW path -> a tex/*.png the HTML can <img>/background-image. Hitchhiker's own Media/*.tga
-- (decoded once by gen_textures.py) resolve by base name; a solid-colour sentinel ("Interface\Buttons\
-- WHITE8X8") draws as a flat fill from the region's own vertex colour, not an image; anything else (a
-- Blizzard atlas/icon path we don't have art for) is a neutral placeholder square naming the file.
local function texBaseName(path)
    return path and path:match("([^\\/]+)$")
end

local function isWhiteSentinel(path)
    return path and path:upper():find("WHITE8X8", 1, true) ~= nil
end

---------------------------------------------------------------------------
-- Draw order: strata, then frame level, then draw layer, then sublevel, then creation order (ties).
---------------------------------------------------------------------------

local function drawKey(obj)
    local ownerLevel = obj.kind == "Texture" or obj.kind == "FontString" or obj.kind == "MaskTexture"
        or obj.kind == "Line"
    local owner = ownerLevel and obj.parent or obj
    return {
        strata = Stub.STRATA_RANK[owner and owner:GetFrameStrata() or "MEDIUM"] or 3,
        level = owner and owner.frameLevel or 0,
        layer = Stub.LAYER_RANK[obj.layer or "ARTWORK"] or 3,
        sub = obj.sublevel or 0,
        seq = obj.seq,
    }
end

local function drawsBefore(a, b)
    local ka, kb = drawKey(a), drawKey(b)
    if ka.strata ~= kb.strata then return ka.strata < kb.strata end
    if ka.level ~= kb.level then return ka.level < kb.level end
    if ka.layer ~= kb.layer then return ka.layer < kb.layer end
    if ka.sub ~= kb.sub then return ka.sub < kb.sub end
    return ka.seq < kb.seq
end

--- Every visible (IsVisible) descendant of `root`, root included, in WoW's paint order.
local function visibleDescendants(root)
    local list = {}
    local function walk(f)
        if not f.shown then return end
        list[#list + 1] = f
        for _, c in ipairs(f.children or {}) do
            walk(c)
        end
    end
    walk(root)
    table.sort(list, drawsBefore)
    return list
end

---------------------------------------------------------------------------
-- Rich text: |cffrrggbbtext|r and |Tpath:h:w:...:r:g:b|t inline in FontString/Button text.
---------------------------------------------------------------------------

local function textureImgTag(path, w, h, r, g, b)
    local base = texBaseName(path)
    local name = base and base:gsub("%.%w+$", "")
    local src = SCRIPT_DIR .. "tex/" .. (name or "?") .. ".png"
    local f = io.open(src, "r")
    if f then
        f:close()
        local filter = ""
        if r and (r ~= 255 or g ~= 255 or b ~= 255) then
            filter = (" style=\"filter:brightness(0) saturate(100%%) invert(1) sepia(1) saturate(10000%%) " ..
                "hue-rotate(0deg);background-color:rgb(%d,%d,%d);-webkit-mask-image:url(../tex/%s.png);" ..
                "mask-image:url(../tex/%s.png);-webkit-mask-size:contain;mask-size:contain;\""):format(r, g, b,
                name, name)
            return ('<span class="icon-mask" style="width:%dpx;height:%dpx;background-color:rgb(%d,%d,%d);' ..
                '-webkit-mask-image:url(../tex/%s.png);mask-image:url(../tex/%s.png);-webkit-mask-size:contain;' ..
                'mask-size:contain;display:inline-block;vertical-align:middle;"></span>'):format(w, h, r, g, b,
                name, name)
        end
        return ('<img src="../tex/%s.png" width="%d" height="%d" style="vertical-align:middle">'):format(name, w, h)
    end
    return ('<span class="placeholder-icon" style="width:%dpx;height:%dpx;font-size:6px;display:inline-flex;' ..
        'align-items:center;justify-content:center;background:#333;color:#aaa;vertical-align:middle;' ..
        'overflow:hidden;">%s</span>'):format(w, h, esc((name or "?"):sub(1, 10)))
end

--- `text` (possibly with |c.. / |T..|t escapes) as an HTML fragment, `defaultColor` ({r,g,b}, 0..1) for the
-- parts with no |c override.
local function richText(text, defaultColor)
    text = tostring(text or "")
    local out = {}
    local color = defaultColor
    local function openSpan()
        out[#out + 1] = ('<span style="color:%s">'):format(css({ color[1], color[2], color[3], 1 }))
    end
    openSpan()
    local i, n = 1, #text
    while i <= n do
        local cs, ce, hex = text:find("|c(%x%x%x%x%x%x%x%x)", i)
        local ts, te, body = text:find("|T(.-)|t", i)
        local rs = text:find("|r", i, true)
        local nextEnd = n + 1
        -- not `for _, s in ipairs({cs, ts, rs})`: when the middle one is nil (no |T match, the common case)
        -- ipairs stops at that hole and never sees `rs` after it.
        if cs and cs < nextEnd then nextEnd = cs end
        if ts and ts < nextEnd then nextEnd = ts end
        if rs and rs < nextEnd then nextEnd = rs end
        if nextEnd > i then
            out[#out + 1] = esc(text:sub(i, nextEnd - 1))
        end
        if cs == nextEnd then
            out[#out + 1] = "</span>"
            -- |cAARRGGBB: the first byte pair is alpha, not red (hex:sub(1,2))
            local r, g, b = hex:sub(3, 4), hex:sub(5, 6), hex:sub(7, 8)
            color = { tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255 }
            openSpan()
            i = ce + 1
        elseif rs == nextEnd then
            out[#out + 1] = "</span>"
            color = defaultColor
            openSpan()
            i = nextEnd + 2
        elseif ts == nextEnd then
            local parts = {}
            for p in (body .. ":"):gmatch("([^:]*):") do parts[#parts + 1] = p end
            local path, h, w = parts[1], tonumber(parts[2]) or 16, tonumber(parts[3]) or 16
            local r, g, b = tonumber(parts[12] or ""), tonumber(parts[13] or ""), tonumber(parts[14] or "")
            out[#out + 1] = textureImgTag(path, w, h, r, g, b)
            i = te + 1
        else
            break
        end
    end
    out[#out + 1] = "</span>"
    return table.concat(out)
end

---------------------------------------------------------------------------
-- SVG colour-tint filters for SetVertexColor on a non-white texture (CSS has no single tint-multiply
-- property; an <feColorMatrix> diagonal multiply does exactly what SetVertexColor does: multiply the
-- texture's own RGB). One <defs> block per page, filters deduped by colour.
---------------------------------------------------------------------------

local tintFilters, tintOrder
local function resetTintFilters() tintFilters, tintOrder = {}, {} end
local function tintFilterId(r, g, b, a)
    r, g, b, a = r or 1, g or 1, b or 1, a or 1
    if r >= 0.995 and g >= 0.995 and b >= 0.995 then return nil end -- white: no tint needed
    local key = ("%.3f-%.3f-%.3f"):format(r, g, b)
    if not tintFilters[key] then
        local id = "tint" .. (#tintOrder + 1)
        tintFilters[key] = id
        tintOrder[#tintOrder + 1] = { id = id, r = r, g = g, b = b }
    end
    return tintFilters[key]
end

---------------------------------------------------------------------------
-- A texture/mask-texture region's CSS background (image, crop via SetTexCoord, tint via SetVertexColor,
-- rotation, blend mode) or its flat colour fill (SetColorTexture / a WHITE8X8 sentinel).
---------------------------------------------------------------------------

local pngSizeCache = {}
local function pngNaturalSize(path)
    if pngSizeCache[path] then return pngSizeCache[path].w, pngSizeCache[path].h end
    local f = io.open(path, "rb")
    if not f then return nil end
    f:seek("set", 16)
    local data = f:read(8)
    f:close()
    if not data or #data < 8 then return nil end
    local w = data:byte(1) * 16777216 + data:byte(2) * 65536 + data:byte(3) * 256 + data:byte(4)
    local h = data:byte(5) * 16777216 + data:byte(6) * 65536 + data:byte(7) * 256 + data:byte(8)
    pngSizeCache[path] = { w = w, h = h }
    return w, h
end

--- CSS properties ADDED to a texture's already-absolutely-positioned outer div (background/colour, crop,
-- tint filter, rotation, blend mode, opacity) -- never its own position/size, which the caller already set.
local function textureStyle(obj, boxW, boxH)
    local parts = {}
    local transforms = {}
    if obj.rotation and obj.rotation ~= 0 then
        -- the game's SetRotation is counter-clockwise; CSS rotate() is clockwise for a positive angle
        transforms[#transforms + 1] = ("rotate(%.4frad)"):format(-obj.rotation)
    end
    if #transforms > 0 then
        parts[#parts + 1] = "transform:" .. table.concat(transforms, " ") .. ";"
    end
    if obj.blendMode == "ADD" then
        parts[#parts + 1] = "mix-blend-mode:plus-lighter;"
    elseif obj.blendMode == "MOD" or obj.blendMode == "MODULATE" then
        parts[#parts + 1] = "mix-blend-mode:multiply;"
    end
    local vc = obj.vertexColor
    local alpha = (obj.alpha or 1) * (vc and vc[4] or 1)
    if obj.isBorderOutline then
        return ("box-sizing:border-box;border:1px solid %s;border-radius:4px;"):format(css({ vc[1], vc[2], vc[3], alpha }))
    end
    if (obj.texture == nil or isWhiteSentinel(obj.texture)) then
        local c = vc or { 1, 1, 1, 1 }
        parts[#parts + 1] = ("background-color:%s;"):format(css({ c[1], c[2], c[3], alpha }))
        return table.concat(parts)
    end
    local base = texBaseName(obj.texture)
    local name = base and base:gsub("%.%w+$", "")
    local src = SCRIPT_DIR .. "tex/" .. (name or "?") .. ".png"
    local f = io.open(src, "r")
    if not f then
        parts[#parts + 1] = ("background:repeating-linear-gradient(45deg,#333,#333 4px,#222 4px,#222 8px);" ..
            "display:flex;align-items:center;justify-content:center;color:#999;font-size:7px;overflow:hidden;")
        return table.concat(parts), name
    end
    f:close()
    parts[#parts + 1] = ("background-image:url(../tex/%s.png);"):format(name)
    local tc = obj.texCoordN and obj.texCoordN >= 4 and obj.texCoord
    if tc and #tc == 4 then
        local nw, nh = pngNaturalSize(src)
        if nw and nh then
            local l, r, t, b = tc[1], tc[2], tc[3], tc[4]
            local cw, ch = math.max(1e-6, (r - l)), math.max(1e-6, (b - t))
            local sizeX, sizeY = boxW / cw, boxH / ch
            local posX, posY = -l * sizeX, -t * sizeY
            parts[#parts + 1] = ("background-size:%.3fpx %.3fpx;background-position:%.3fpx %.3fpx;" ..
                "background-repeat:no-repeat;"):format(sizeX, sizeY, posX, posY)
        end
    else
        parts[#parts + 1] = "background-size:100% 100%;background-repeat:no-repeat;"
    end
    local filterId = tintFilterId(vc and vc[1], vc and vc[2], vc and vc[3])
    if filterId or obj.gray then
        parts[#parts + 1] = ("filter:%s%s;"):format(obj.gray and "grayscale(1) " or "",
            filterId and "url(#" .. filterId .. ")" or "")
    end
    if alpha < 1 then
        parts[#parts + 1] = ("opacity:%.3f;"):format(alpha)
    end
    return table.concat(parts), nil
end

---------------------------------------------------------------------------
-- One region -> an absolutely positioned <div>, relative to the view's stage origin.
---------------------------------------------------------------------------

--- What a scrolled list shows of a region: the CSS that cuts it to its ScrollFrame, or false when it's out of sight.
local function scrollClip(obj, l, t, w, h)
    local at = obj
    while at and not (at.parent and at.parent.scrollChild == at) do at = at.parent end
    if not at then return "" end
    local sl, st, sw, sh = at.parent:GetRect()
    local left, top = math.max(0, sl - l), math.max(0, st - t)
    local right, bottom = math.max(0, l + w - sl - sw), math.max(0, t + h - st - sh)
    if left + right >= w or top + bottom >= h then return false end
    if left + top + right + bottom == 0 then return "" end
    return ("clip-path:inset(%.2fpx %.2fpx %.2fpx %.2fpx);"):format(top, right, bottom, left)
end

local function regionHtml(obj, originL, originT, hovered)
    local l, t, w, h = obj:GetRect()
    local clip = scrollClip(obj, l, t, w, h)
    if not clip then return nil end
    local style = ("position:absolute;left:%.2fpx;top:%.2fpx;width:%.2fpx;height:%.2fpx;%s"):format(
        l - originL, t - originT, w, h, clip)
    if obj.layer == "HIGHLIGHT" and not hovered[obj.parent] then
        return nil -- HIGHLIGHT layer regions only paint while their owner is hovered
    end
    if obj.kind == "Texture" or obj.kind == "MaskTexture" then
        local inner, placeholderName = textureStyle(obj, w, h)
        if placeholderName then
            return ('<div style="%s%s">%s</div>'):format(style, inner, esc(placeholderName))
        end
        return ('<div style="%s%s"></div>'):format(style, inner)
    elseif obj.kind == "FontString" or (obj.fontStringChild == nil and obj.__text ~= nil and
        (obj.kind == "Button" or obj.kind == "EditBox" or obj.kind == "CheckButton")) then
        local family, size = (function()
            local fo = Stub.ResolveFont(obj.fontObject)
            return obj.fontFamily or (fo and fo.family), obj.fontSize or (fo and fo.size) or 12
        end)()
        local fam, weight = fontCss(family)
        local color = obj.textColor or (Stub.ResolveFont(obj.fontObject) and Stub.ResolveFont(obj.fontObject).color)
            or { 1, 1, 1 }
        local justify = (obj.justifyH or "LEFT"):lower()
        local lines = obj.__lines or { obj.__text or "" }
        if obj.multiLine then -- as tall as its text, like the game's
            lines = {}
            for line in (obj.__text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
            style = style .. ("min-height:%.0fpx;"):format(#lines * size * 1.3)
        end
        local lineHeight = size * 1.3
        if obj.kind == "EditBox" and not obj.multiLine then -- one line, centred, inside the text insets
            local inset = obj.textInsets and obj.textInsets[1] or 6
            return ('<div style="%sfont-family:%s;font-weight:%d;font-size:%.1fpx;color:%s;box-sizing:border-box;'
                .. 'padding-left:%dpx;line-height:%.1fpx;overflow:hidden;white-space:pre">%s</div>'):format(style, fam,
                weight, size, css({ color[1], color[2], color[3], 1 }), inset, h, richText(obj.__text or "", color))
        end
        local body = {}
        for _, line in ipairs(lines) do
            body[#body + 1] = ('<div style="height:%.2fpx;line-height:%.2fpx;white-space:pre;">%s</div>'):format(
                lineHeight, lineHeight, richText(line, color))
        end
        return ('<div style="%sfont-family:%s;font-weight:%d;font-size:%.1fpx;text-align:%s;color:%s;' ..
            'overflow:hidden;">%s</div>'):format(style, fam, weight, size, justify, css({ color[1], color[2],
            color[3], 1 }), table.concat(body))
    elseif obj.kind == "Line" then
        return nil -- drawn separately: needs both endpoints, not just its own rect
    end
    return nil
end

local function lineHtml(obj, originL, originT)
    if not (obj.lineStart and obj.lineEnd) then return nil end
    local function pt(a)
        local rl, rt = a.rel:GetRect()
        local rw, rh = a.rel:GetWidth(), a.rel:GetHeight()
        local LINE_FRAC = { TOPLEFT = { 0, 0 }, TOP = { 0.5, 0 }, TOPRIGHT = { 1, 0 }, LEFT = { 0, 0.5 },
            CENTER = { 0.5, 0.5 }, RIGHT = { 1, 0.5 }, BOTTOMLEFT = { 0, 1 }, BOTTOM = { 0.5, 1 },
            BOTTOMRIGHT = { 1, 1 } }
        local f = LINE_FRAC[a.point] or { 0.5, 0.5 }
        return rl + f[1] * rw + a.x - originL, rt + f[2] * rh - a.y - originT
    end
    local x1, y1 = pt(obj.lineStart)
    local x2, y2 = pt(obj.lineEnd)
    local len = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
    local angle = math.atan2(y2 - y1, x2 - x1)
    local th = obj.thickness or 1
    local vc = obj.vertexColor or { 1, 1, 1, 1 }
    return ('<div style="position:absolute;left:%.2fpx;top:%.2fpx;width:%.2fpx;height:%.2fpx;' ..
        'transform-origin:0 50%%;transform:rotate(%.4frad);background-color:%s;"></div>'):format(
        x1, y1 - th / 2, len, th, angle, css(vc))
end

---------------------------------------------------------------------------
-- Out-of-bounds / truncation checks (stderr), per scene
---------------------------------------------------------------------------

local function checkBounds(sceneName, root, list)
    local rl, rt, rw, rh = root:GetRect()
    for _, obj in ipairs(list) do
        if obj ~= root and (obj.kind == "FontString" or obj.kind == "Button") and (obj.__text or "") ~= "" then
            local l, t, w, h = obj:GetRect()
            if l < rl - 0.5 or t < rt - 0.5 or l + w > rl + rw + 0.5 or t + h > rt + rh + 0.5 then
                Stub.Warn("%s %q sticks out of its root frame (%.0f,%.0f %.0fx%.0f vs root %.0f,%.0f %.0fx%.0f)",
                    obj.kind, Stub.PlainText(obj.__text), l, t, w, h, rl, rt, rw, rh)
            end
        end
    end
end

---------------------------------------------------------------------------
-- Scene API (scenes.lua and record.lua only)
---------------------------------------------------------------------------

local CAPTURE_SCALE = 1 -- record.lua always renders at 1x; screenshot.mjs captures at devicePixelRatio 2
local SCENES = {}
local galleryNames = {}

--- `env` passed to a scene's `setup(env)`.
local PARCHMENT, LAND = { 0.42, 0.36, 0.26 }, { 0.62, 0.47, 0.22 }

-- The game's map of `mapID` on a frame of its size: no art, just where things go.
local function canvas(name, width, height)
    local f = CreateFrame("Frame", name, UIParent)
    f:SetSize(width, height)
    f:SetPoint("CENTER")
    local back = f:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    back:SetColorTexture(PARCHMENT[1], PARCHMENT[2], PARCHMENT[3])
    local land = f:CreateTexture(nil, "BORDER")
    land:SetPoint("TOPLEFT", width * 0.2, -20)
    land:SetPoint("BOTTOMRIGHT", -width * 0.2, 20)
    land:SetColorTexture(LAND[1], LAND[2], LAND[3])
    return f
end

local function makeWorldMap(client, mapID)
    _G.WorldMapFrame = canvas("WorldMapFrame", 800, 533)
    WorldMapFrame.ScrollContainer = CreateFrame("Frame", nil, WorldMapFrame)
    WorldMapFrame.ScrollContainer:SetAllPoints()
    WorldMapFrame.ScrollContainer.Child = CreateFrame("Frame", nil, WorldMapFrame.ScrollContainer)
    WorldMapFrame.ScrollContainer.Child:SetSize(800, 533)
    WorldMapFrame.ScrollContainer.Child:SetPoint("TOPLEFT")
    function WorldMapFrame:GetMapID() return mapID end
    function WorldMapFrame.OnMapChanged() end
    -- The game's pin button and two other addons' in the corner.
    for i = 0, 2 do
        local b = CreateFrame("Button", nil, WorldMapFrame)
        b:SetSize(32, 32)
        b:SetPoint("TOPLEFT", WorldMapFrame.ScrollContainer, "TOPLEFT", 3, -i * 32)
        local t = b:CreateTexture(nil, "ARTWORK")
        t:SetTexture("Interface\\AddOns\\Hitchhiker\\Media\\ring")
        t:SetPoint("TOPLEFT", 4, -4)
        t:SetSize(24, 24)
    end
    client.Fire("ADDON_LOADED", "Blizzard_WorldMap")
    return WorldMapFrame
end

-- The flight master's map as the game builds it, standing at Stormwind: one TaxiButton for each flight point.
function _G.makeTaxiMap()
    local size, nodes = 580, {}
    for _, n in ipairs(C_TaxiMap.GetTaxiNodesForMap(1415)) do
        if n.faction ~= 1 then
            nodes[#nodes + 1] = n
        end
    end
    _G.TaxiFrame = canvas("TaxiFrame", size, size)
    TaxiFrame:Hide()
    _G.TaxiRouteMap = CreateFrame("Frame", "TaxiRouteMap", TaxiFrame)
    TaxiRouteMap:SetAllPoints()
    function _G.NumTaxiNodes() return #nodes end
    function _G.TaxiNodeName(i) return nodes[i].name end
    function _G.TaxiNodeGetType(i)
        return nodes[i].name:find("^Stormwind") and "CURRENT" or i % 7 == 0 and "UNREACHABLE" or "REACHABLE"
    end
    function _G.TaxiNodeOnButtonEnter() end
    for i, n in ipairs(nodes) do
        local b = CreateFrame("Button", "TaxiButton" .. i, TaxiRouteMap)
        b:SetSize(16, 16)
        b:SetID(i)
        b:SetPoint("CENTER", TaxiFrame, "TOPLEFT", n.position.x * size, -n.position.y * size)
        local t = b:CreateTexture(nil, "ARTWORK")
        t:SetTexture("Interface\\AddOns\\Hitchhiker\\Media\\place-flight")
        t:SetAllPoints()
    end
end

local function makeEnv(client, ns)
    local HH = ns.HH
    return {
        ns = ns,
        HH = HH,
        fire = client.Fire,
        click = function(frame, ...) frame:SimClick(...) end,
        setPlayer = client.SetPlayer,
        advance = client.Advance,
        -- Points at `x`, `y` (0 to 1 across and down) of a Ride tab map's art.
        point = function(map, x, y)
            local w, h = map.view:GetSize()
            local scale = math.min(w / 1002, h / 668)
            local k = map.view:GetEffectiveScale()
            Stub.SetCursor((map.view:GetLeft() + (w - 1002 * scale) / 2 + x * 1002 * scale) * k,
                (map.view:GetTop() - (h - 668 * scale) / 2 - y * 668 * scale) * k)
            map.view.__hovered = true
        end,
        known = client.known,
        items = client.items,
        party = client.SetParty,
        taxi = function() -- the flight map, with room beside it for the card
            local stage = CreateFrame("Frame", nil, UIParent)
            stage:SetSize(870, 580)
            stage:SetPoint("CENTER")
            TaxiFrame:SetParent(stage)
            TaxiFrame:ClearAllPoints()
            TaxiFrame:SetPoint("LEFT")
            TaxiFrame:Show()
            return stage
        end,
        map = function(mapID)
            return makeWorldMap(client, mapID)
        end,
        -- Types `text` into the window's "Where to?" box as a player would.
        type = function(window, text)
            for _, obj in ipairs(visibleDescendants(window)) do
                if obj.kind == "EditBox" then
                    obj:SetFocus()
                    obj:SetText(text)
                    local typed = obj:GetScript("OnTextChanged")
                    typed(obj, true)
                    return
                end
            end
        end,
        -- Opens a trade with `name` `second`, `gold` copper in it from you; returns a frame around the trade window.
        trade = function(_, name, second, gold)
            local stage = CreateFrame("Frame", nil, UIParent)
            stage:SetSize(344, 150)
            stage:SetPoint("CENTER")
            _G.TradeFrame = CreateFrame("Frame", "TradeFrame", stage)
            _G.TradeFrame:SetSize(336, 60)
            _G.TradeFrame:SetPoint("TOP")
            client.trade.name, client.trade.second, client.trade.gold = name, second, 0
            HH.TradeHandlers.TRADE_SHOW()
            client.trade.gold = gold or 0
            HH.TradeHandlers.TRADE_MONEY_CHANGED()
            return stage
        end,
        findText = function(root, pattern)
            for _, obj in ipairs(visibleDescendants(root)) do
                if obj.__text and Stub.PlainText(obj.__text):find(pattern) then
                    return obj
                end
            end
            return nil
        end,
    }
end

function _G.scene(name, spec)
    SCENES[#SCENES + 1] = { name = name, spec = spec }
end

--- Renders one already-built root frame to an HTML page at `path`.
local function writePage(name, root, pad, extra)
    resetTintFilters()
    local list = visibleDescendants(root)
    checkBounds(name, root, list)
    if extra and _G[extra] then -- a frame that sits on the root without being its child (the card's secure button)
        for _, obj in ipairs(visibleDescendants(_G[extra])) do
            list[#list + 1] = obj
        end
        table.sort(list, drawsBefore)
    end
    local rl, rt, rw, rh = root:GetRect()
    local hovered = {}
    for _, obj in ipairs(list) do
        if obj.__hovered then hovered[obj] = true end
    end
    local body = {}
    for _, obj in ipairs(list) do
        local html = regionHtml(obj, rl - pad, rt - pad, hovered)
        local faded, up = 1, obj.parent -- a frame's alpha fades everything in it
        while up do faded, up = faded * (up.alpha or 1), up.parent end
        if html and faded < 1 then html = ("<div style=\"opacity:%.3f\">%s</div>"):format(faded, html) end
        if html then body[#body + 1] = html end
        if obj.kind == "Line" then
            local lh = lineHtml(obj, rl - pad, rt - pad)
            if lh then body[#body + 1] = lh end
        end
    end
    local defs = {}
    for _, t in ipairs(tintOrder) do
        defs[#defs + 1] = ('<filter id="%s" color-interpolation-filters="sRGB"><feColorMatrix type="matrix" '
            .. 'values="%.3f 0 0 0 0 0 %.3f 0 0 0 0 0 ' ..
            '%.3f 0 0 0 0 0 1 0"/></filter>'):format(t.id, t.r, t.g, t.b)
    end
    local stageW, stageH = rw + pad * 2, rh + pad * 2
    local html = ([[<!doctype html><html><head><meta charset="utf-8"><title>%s</title>
<style>
@font-face { font-family: 'Inter'; src: url('../../../Hitchhiker/Media/Inter-Regular.ttf'); font-weight: 400; }
@font-face { font-family: 'Inter'; src: url('../../../Hitchhiker/Media/Inter-Medium.ttf'); font-weight: 500; }
@font-face { font-family: 'Inter'; src: url('../../../Hitchhiker/Media/Inter-Bold.ttf'); font-weight: 700; }
body { margin: 0; background: #2b2420; }
.stage { position: relative; width: %.0fpx; height: %.0fpx; overflow: visible; }
</style></head><body>
<svg width="0" height="0" style="position:absolute"><defs>%s</defs></svg>
<div class="stage">%s</div>
</body></html>]]):format(esc(name), stageW, stageH, table.concat(defs), table.concat(body))
    local fh = io.open(HTML_DIR .. name .. ".html", "w")
    fh:write(html)
    fh:close()
    print("wrote " .. HTML_DIR .. name .. ".html")
    galleryNames[#galleryNames + 1] = name
end

--- Runs one scene end to end: a fresh client and addon copy, past the ride-channel join, `setup`, then
-- `advance` seconds of C_Timer/OnUpdate in `step` increments, then a single capture or a `strip` of them.
local function runScene(name, spec)
    if FILTER and not name:find(FILTER, 1, true) then return end
    Stub.SetSceneName(name)
    local client = Stub.NewClient({ dev = spec.dev })
    _G.HitchhikerDB, _G.WorldMapFrame, _G.TaxiFrame = nil, nil, nil
    local ns = loadAddon()
    ns.HH.InitDB()
    ns.HH.db.settings.theme = spec.theme or "classic" -- before login: the card is built then
    client.Fire("ADDON_LOADED", "Hitchhiker")
    if spec.taxi then
        makeTaxiMap()
    end
    client.Fire("PLAYER_LOGIN")
    client.Advance(13) -- past the ride-channel join (JOIN_DELAY=8s) and BNGetInfo answering
    local env = makeEnv(client, ns)
    local root = spec.setup(env)
    if not root then
        error("scene '" .. name .. "': setup() returned nothing to capture", 0)
    end
    local pad = spec.pad or 24

    local function capture(at, suffix)
        if at and at > 0 then client.Advance(at, spec.step or 1 / 30) end
        for _, obj in ipairs(Stub.AllObjects()) do obj.__rect = nil end -- re-resolve anchors fresh each capture
        writePage(name .. (suffix or ""), root, pad, spec.extra)
    end

    if spec.strip then
        local prev = 0
        for i, t in ipairs(spec.strip) do
            capture(t - prev, i > 1 and ("-" .. i) or "")
            prev = t
        end
    else
        capture(spec.advance or 0)
    end
end

---------------------------------------------------------------------------
-- Run every scene
---------------------------------------------------------------------------

dofile(SCRIPT_DIR .. "scenes.lua")

local failures = 0
for _, s in ipairs(SCENES) do
    local ok, err = pcall(runScene, s.name, s.spec)
    if not ok then
        failures = failures + 1
        io.stderr:write("FAILED scene '" .. s.name .. "': " .. tostring(err) .. "\n")
    end
end

local gallery = {}
for _, n in ipairs(galleryNames) do
    gallery[#gallery + 1] = ('<a href="html/%s.html" target="preview">%s</a>'):format(n, n)
end
local idx = io.open(SCRIPT_DIR .. "index.html", "w")
idx:write(([[<!doctype html><html><head><meta charset="utf-8"><title>Hitchhiker preview</title>
<style>body{font-family:sans-serif;margin:0;display:flex}nav{width:220px;padding:10px;overflow:auto;
height:100vh;box-sizing:border-box}nav a{display:block;padding:3px 0;font-size:12px}iframe{flex:1;border:0;
height:100vh}</style></head><body><nav>%s</nav><iframe name="preview" src="html/%s.html"></iframe>
</body></html>]]):format(table.concat(gallery, "\n"), galleryNames[1] or ""))
idx:close()

print(("Preview HTML generation complete: %d view(s)%s."):format(#galleryNames,
    failures > 0 and (", " .. failures .. " scene(s) FAILED") or ""))
if failures > 0 then os.exit(1) end
