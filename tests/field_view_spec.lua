-- THE WALK SCREEN'S SPLIT (ui/field_view.lua): the field is drawn in the VIEW, the corner map and the
-- lantern live in the SIDE column, and the two never overlap -- so on any floor, generated or authored,
-- nothing the field draws can sit under the corner map (2026-12-30).
local FieldView = require("ui.field_view")
local Scale = require("scale")

local function inside(a, b) -- rect a within rect b
    return a.x >= b.x and a.y >= b.y and a.x + a.w <= b.x + b.w and a.y + a.h <= b.y + b.h
end

local function overlap(a, b)
    return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

return {
    { name = "the view and the side column split the band between the top bar and the tray", fn = function()
        local v, sd, band = FieldView.VIEW, FieldView.SIDE, FieldView.BAND
        assert(not overlap(v, sd), "the view and the side column overlap")
        assert(v.x == 0 and v.x + v.w == sd.x and sd.x + sd.w == Scale.WIDTH, "the two span the width")
        assert(v.y == band.top and sd.y == band.top and v.h == band.bottom - band.top and sd.h == v.h)
    end },

    { name = "the corner map and the lantern sit in the side column, clear of the view", fn = function()
        local m, sd = FieldView.MINIMAP, FieldView.SIDE
        -- the corner map's backing plate is drawn 6 px proud of its rect
        local plate = { x = m.x - 6, y = m.y - 6, w = m.w + 12, h = m.h + 12 }
        assert(inside(plate, sd), "the corner map's plate leaves the side column")
        assert(not overlap(plate, FieldView.VIEW), "the corner map's plate overlaps the view")
        local l = FieldView.LANTERN
        assert(inside({ x = l.x - 18, y = l.y - 18, w = 36, h = 36 }, sd), "the lantern's glow leaves the side column")
        assert(l.y - 18 > plate.y + plate.h, "the lantern sits under the corner map, not on it")
    end },

    { name = "the camera centres the leader in the view, wherever it stands", fn = function()
        local v, T = FieldView.VIEW, FieldView.TILE
        for _, at in ipairs({ { 1.5, 1.5 }, { 40.2, 12.7 }, { 99.5, 67.5 } }) do
            local camX, camY = FieldView.camera(nil, { x = at[1], y = at[2] })
            local sx, sy = at[1] * T - camX, at[2] * T - camY
            assert(math.abs(sx - (v.x + v.w / 2)) < 1e-6 and math.abs(sy - (v.y + v.h / 2)) < 1e-6)
        end
    end },

    { name = "a press in the side column does nothing", fn = function()
        local fv = FieldView.new()
        local sd = FieldView.SIDE
        assert(fv:mousepressed(sd.x + 40, sd.y + 40) == nil and fv.stick == nil and fv.press == nil)
        assert(fv:mousepressed(FieldView.VIEW.w / 2, sd.y + 100) == "press" and fv.press)
    end },

    -- CLICK TO WALK, HOLD FOR THE STICK (2026-12-30).
    { name = "a quick tap sets a goal on the tile under the pointer, and the leader is pulled toward it", fn = function()
        local fv, T = FieldView.new(), FieldView.TILE
        local w = { x = 20.5, y = 10.5 }
        fv:input(w) -- learns the camera
        local v = FieldView.VIEW
        local cx, cy = v.x + v.w / 2, v.y + v.h / 2
        fv:mousepressed(cx + 3 * T, cy)
        assert(fv.stick == nil, "a press is not the stick until held or dragged")
        fv:mousereleased()
        assert(fv.goal and math.abs(fv.goal.x - 23.5) < 1e-6 and math.abs(fv.goal.y - 10.5) < 1e-6, "the goal is three tiles right")
        local ix, iy = fv:input(w)
        assert(ix > 0.99 and math.abs(iy) < 1e-6, "the pull points at the goal")
        w.x = 23.45
        ix = fv:input(w)
        assert(fv.goal == nil and ix == 0, "arriving drops the goal")
    end },

    { name = "a drag past the slop, or a hold past HOLD, brings up the stick and sets no goal", fn = function()
        local fv = FieldView.new()
        local w = { x = 20.5, y = 10.5 }
        fv:input(w)
        fv:mousepressed(300, 300)
        fv:mousemoved(300 + FieldView.TAP_SLOP + 5, 300)
        assert(fv.stick and fv.press == nil, "a drag is the stick")
        fv:mousereleased()
        assert(fv.stick == nil and fv.goal == nil, "letting the stick go sets no goal")

        local real = FieldView.now
        local clock = 100
        FieldView.now = function() return clock end
        fv:mousepressed(300, 300)
        clock = clock + FieldView.HOLD + 0.01
        fv:input(w)
        FieldView.now = real
        assert(fv.stick and fv.stick.ox == 300, "a hold is the stick, planted where it was pressed")
        fv:mousereleased()
        assert(fv.goal == nil)
    end },

    { name = "one click at the lair walks the leader there from the entry, round every wall", fn = function()
        local Field = require("models.field")
        local Walk = require("models.field_walk")
        for _, n in ipairs({ 1, 6, 12 }) do
            local f = Field.forFloor(n, 4242)
            local w = Walk.new(f, { seed = 1 })
            w.roamers, w.grace = {}, math.huge
            local fv = FieldView.new()
            fv.goal = { x = f.lair[1] + 0.5, y = f.lair[2] + 0.5 }
            for _ = 1, 60 * 120 do
                local ix, iy = fv:input(w)
                if not fv.goal then break end
                Walk.update(w, 1 / 60, ix, iy)
            end
            assert(math.floor(w.x) == f.lair[1] and math.floor(w.y) == f.lair[2],
                "floor " .. n .. ": the click did not reach the lair, stopped at " .. w.x .. "," .. w.y)
        end
    end },

    { name = "any other input takes the leader back from a goal", fn = function()
        local fv, T = FieldView.new(), FieldView.TILE
        local w = { x = 20.5, y = 10.5 }
        fv:input(w)
        fv.goal = { x = 25, y = 10.5 }
        fv.stick = { ox = 300, oy = 300, x = 300, y = 300 + FieldView.STICK_R }
        local ix, iy = fv:input(w)
        assert(fv.goal == nil and math.abs(ix) < 1e-6 and iy > 0.99, "the stick wins and the goal is dropped")
    end },
}
