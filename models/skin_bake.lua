-- A token's SKIN drawn at load time, for a bundle that does not carry the composed file.
--
-- tools/char_compose.lua writes `<token>_bone.png` and `<token>_crowned.png` beside every one of the
-- ~400 body tokens, and Character.spriteOf draws a body carrying a `wearerSkin` item from that file.
-- That is 801 pictures, two thirds of every token byte the game ships -- and each one is a pure function
-- of its base token: the same flat silhouette, recoloured to old bone on a darker plate, with a small
-- disc struck in the low-left corner (char_compose's SKIN table, read there for the why).
--
-- So the DEBUG web bundle leaves them out (tools/web-build.ps1) and ships one cropped mark per skin
-- instead (`assets/chars/skins/<skin>.png`, cut by tools/web_shrink.py), and this rebuilds a variant
-- the first time a body asks for it. The release bundle and the desktop tree still carry every
-- composed file, which always wins: this is reached only when the file is not there.
--
-- HOW THE RECOLOUR WORKS. A composed token is two colours and the antialiasing between them: the plate
-- (#1b1f25) and the body's tint, which differs per body and is not recorded anywhere a runtime can read.
-- It is recovered from the picture -- the opaque pixel furthest from the plate IS the tint, because the
-- silhouette is one flat fill. Every pixel is then projected onto the plate->tint line and re-drawn at
-- the same position on the skin's plate->tint line, which carries the antialiased edge across intact.
-- A pixel well OFF that line is a third colour -- the gold boss disc -- and is left exactly as it was.
--
-- Tolerant like Sprite.load: no love.image, no love.graphics, no base token or no mark answers nil, and
-- Character.spriteOf falls back to the body's own sprite, which is what a missing variant always cost.

local Sprite = require("models.sprite")

local SkinBake = {}

local function hex(s)
    return tonumber(s:sub(2, 3), 16) / 255, tonumber(s:sub(4, 5), 16) / 255, tonumber(s:sub(6, 7), 16) / 255
end

-- Mirrors char_compose's SKIN table and its plate. If that table changes, re-check these two.
local PLATE = { hex("#1b1f25") }
local GOLD = { hex("#e6c14a") }
SkinBake.SKIN = {
    bone    = { tint = { hex("#d8c49a") }, plate = { hex("#12141c") } },
    crowned = { tint = { hex("#d8c49a") }, plate = { hex("#12141c") } },
}

-- Where the mark disc sits on a 256px token: char_compose draws it at (124, 396) r80 + a 10px stroke on
-- a 512 canvas, and the crop tools/web_shrink.py cuts is this square around it.
SkinBake.MARK_X, SkinBake.MARK_Y = 18, 154
SkinBake.MARK_DIR = "assets/chars/skins/"

local OFF_LINE = 0.08   -- distance from the plate->tint line past which a pixel is a third colour

local cache = {}

local function dist2(r, g, b, c)
    local dr, dg, db = r - c[1], g - c[2], b - c[3]
    return dr * dr + dg * dg + db * db
end

-- The body's tint: the opaque pixel furthest from the plate, skipping the boss gold.
local function tintOf(data)
    local w, h = data:getDimensions()
    local best, br, bg, bb = 0, nil, nil, nil
    for y = 0, h - 1, 2 do
        for x = 0, w - 1, 2 do
            local r, g, b, a = data:getPixel(x, y)
            if a > 0.99 and dist2(r, g, b, GOLD) > 0.02 then
                local d = dist2(r, g, b, PLATE)
                if d > best then best, br, bg, bb = d, r, g, b end
            end
        end
    end
    if best < 0.0025 then return nil end
    return { br, bg, bb }
end

function SkinBake.bake(basePath, skin)
    local coat = SkinBake.SKIN[skin]
    if not coat then return nil end
    local markPath = SkinBake.MARK_DIR .. skin .. ".png"
    if not (love and love.image and love.graphics and love.graphics.newImage) then return nil end
    if not (Sprite.exists(basePath) and Sprite.exists(markPath)) then return nil end

    local okBase, data = pcall(love.image.newImageData, basePath)
    local okMark, mark = pcall(love.image.newImageData, markPath)
    if not (okBase and okMark) then return nil end

    local tint = tintOf(data)
    if not tint then return nil end
    local P, T = PLATE, tint
    local dr, dg, db = T[1] - P[1], T[2] - P[2], T[3] - P[3]
    local len2 = dr * dr + dg * dg + db * db
    local NP, NT = coat.plate, coat.tint

    local w = data:getWidth()
    local s = w / 256
    local mw, mh = mark:getDimensions()
    local mx0, my0 = math.floor(SkinBake.MARK_X * s + 0.5), math.floor(SkinBake.MARK_Y * s + 0.5)
    local mx1, my1 = mx0 + math.floor(mw * s + 0.5), my0 + math.floor(mh * s + 0.5)

    data:mapPixel(function(x, y, r, g, b, a)
        if a > 0 then
            local t = ((r - P[1]) * dr + (g - P[2]) * dg + (b - P[3]) * db) / len2
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
            local er, eg, eb = r - (P[1] + t * dr), g - (P[2] + t * dg), b - (P[3] + t * db)
            if er * er + eg * eg + eb * eb <= OFF_LINE * OFF_LINE then
                r = NP[1] + t * (NT[1] - NP[1])
                g = NP[2] + t * (NT[2] - NP[2])
                b = NP[3] + t * (NT[3] - NP[3])
            end
        end
        if x >= mx0 and x < mx1 and y >= my0 and y < my1 then
            local mr, mg, mb, ma = mark:getPixel(
                math.min(mw - 1, math.floor((x - mx0) / s)), math.min(mh - 1, math.floor((y - my0) / s)))
            if ma > 0 then
                local oa = ma + a * (1 - ma)
                r = (mr * ma + r * a * (1 - ma)) / oa
                g = (mg * ma + g * a * (1 - ma)) / oa
                b = (mb * ma + b * a * (1 - ma)) / oa
                a = oa
            end
        end
        return r, g, b, a
    end)

    local ok, image = pcall(love.graphics.newImage, data)
    return ok and image or nil
end

-- The variant for `basePath` in `skin`, baked once and memoized; nil when it cannot be made.
function SkinBake.variant(basePath, skin)
    local key = basePath .. "#" .. skin
    local hit = cache[key]
    if hit == nil then
        hit = SkinBake.bake(basePath, skin) or false
        cache[key] = hit
    end
    return hit or nil
end

return SkinBake
