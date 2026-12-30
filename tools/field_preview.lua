-- FIELD PREVIEW: draw generated floors (models/field.lua) to a PNG sheet, to judge their shapes by eye.
--
--   & "E:\LOVE\lovec.exe" . field-preview [seed=N] [floors=1,2,5,6] [out=field_preview.png]
--
-- Needs a window (love.graphics), so it is a tool rather than a spec. Writes into the save directory and
-- prints the path. Each panel is one floor: terrain, the zone graph's spots, the elites' patrols, the
-- boss, and a caption with the walk to the lair and how many rolls it took.
local Field = require("models.field")

local M = {}

-- One palette with the game: the screen's own (ui/field_view.lua).
local FieldView = require("ui.field_view")
local PAL, SPOT = FieldView.PAL, FieldView.SPOT

local function rgb(hex)
    return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

local function drawField(f, ox, oy, px, font)
    local g = love.graphics
    local pal = f.standIn and PAL.standIn or PAL[f.biome] or PAL.standIn
    for y = 1, f.h do
        for x = 1, f.w do
            g.setColor(rgb(pal[f.tiles[y][x]] or "ff00ff"))
            g.rectangle("fill", ox + (x - 1) * px, oy + (y - 1) * px, px, px)
        end
    end
    local function at(x, y) return ox + (x - 0.5) * px, oy + (y - 0.5) * px end
    for _, ro in ipairs(f.roamers) do
        g.setColor(rgb(ro.kind == "boss" and "ff3b3b" or "e0724f"))
        local pts = {}
        for _, p in ipairs(ro.patrol) do local a, b = at(p[1], p[2]); pts[#pts + 1] = a; pts[#pts + 1] = b end
        if #pts >= 6 then g.setLineWidth(2); g.polygon("line", pts) end
        local cx, cy = at(ro.patrol[1][1], ro.patrol[1][2])
        g.circle("fill", cx, cy, ro.kind == "boss" and px * 1.6 or px * 1.1)
    end
    for _, s in ipairs(f.spots) do
        local cx, cy = at(s.x, s.y)
        g.setColor(0, 0, 0)
        g.rectangle("fill", cx - px * 1.3, cy - px * 1.3, px * 2.6, px * 2.6)
        g.setColor(rgb(SPOT[s.kind] or "ffffff"))
        g.rectangle("fill", cx - px, cy - px, px * 2, px * 2)
    end
    g.setColor(rgb("ece4d4"))
    g.setFont(font)
    local name = ("Floor %d  %s  recipe %d%s"):format(f.floor or 0, f.biome, f.recipeIndex, f.standIn and "  (stand-in)" or "")
    local stats = ("walk %s tiles  ·  %d roll%s%s"):format(tostring(f.walk), f.attempts, f.attempts == 1 and "" or "s",
        f.problems and ("  ·  FAILED: " .. table.concat(f.problems, ", ")) or "")
    g.print(name, ox, oy - 40)
    g.print(stats, ox, oy - 20)
end

function M.run(args)
    local opts = {}
    for _, a in ipairs(args or {}) do
        local k, v = a:match("^(%w+)=(.+)$")
        if k then opts[k] = v end
    end
    local seed = tonumber(opts.seed) or 1
    local floors = {}
    for n in (opts.floors or "1,2,5,6"):gmatch("%d+") do floors[#floors + 1] = tonumber(n) end
    local out = opts.out or "field_preview.png"

    local px, cols = 6, 2
    local cellW, cellH = 100 * px + 40, 68 * px + 70
    local rows = math.ceil(#floors / cols)
    local canvas = love.graphics.newCanvas(cellW * cols + 20, cellH * rows + 20)
    local font = love.graphics.newFont(14)
    love.graphics.setCanvas(canvas)
    love.graphics.clear(rgb("0b0c0e"))
    for i, n in ipairs(floors) do
        local f = Field.forFloor(n, Field.seedFor(seed, n, 0))
        local c, r = (i - 1) % cols, math.floor((i - 1) / cols)
        drawField(f, 20 + c * cellW, 60 + r * cellH, px, font)
    end
    love.graphics.setCanvas()
    canvas:newImageData():encode("png", out)
    print("FIELD PREVIEW: " .. love.filesystem.getSaveDirectory() .. "/" .. out)
end

return M
