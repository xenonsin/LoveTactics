-- Walking a free-roam floor (models/field_walk.lua): the leader moves and collides, the company trails,
-- the hidden roll fires only off safe ground, roamers chase and touch, and a snapshot restores the walk.
local Field = require("models.field")
local Walk = require("models.field_walk")

local function floorOne() return Field.forFloor(1, 4242) end

-- Walk the leader toward a target tile centre for up to `secs`, returning every event seen.
local function walkTo(w, tx, ty, secs)
    local events = {}
    for _ = 1, math.floor((secs or 4) * 60) do
        local dx, dy = tx - w.x, ty - w.y
        if dx * dx + dy * dy < 0.05 then break end
        for _, e in ipairs(Walk.update(w, 1 / 60, dx, dy)) do events[#events + 1] = e end
    end
    return events
end

return {
    { name = "a walk starts at the entry with every roamer out", fn = function()
        local f = floorOne()
        local w = Walk.new(f, { seed = 1 })
        assert(math.floor(w.x) == f.entry[1] and math.floor(w.y) == f.entry[2])
        assert(#w.roamers == #f.roamers)
        assert(Walk.danger(w) == "quiet", "the entry is safe ground")
    end },

    { name = "the leader moves on open ground and never stands in a wall", fn = function()
        local f = floorOne()
        local w = Walk.new(f, { seed = 1 })
        w.roamers = {}
        local x0, y0 = w.x, w.y
        for i = 1, 600 do
            local a = i * 0.05
            Walk.update(w, 1 / 60, math.cos(a), math.sin(a * 0.7))
            assert(Field.walkable(f, math.floor(w.x), math.floor(w.y)), "the leader entered a wall")
        end
        assert((w.x - x0) ^ 2 + (w.y - y0) ^ 2 > 0.5, "the leader did not move")
    end },

    { name = "the company trails behind the leader", fn = function()
        local f = floorOne()
        local w = Walk.new(f, { seed = 1 })
        w.roamers = {}
        for _ = 1, 90 do Walk.update(w, 1 / 60, 1, 0) end
        local fx, fy = Walk.follower(w, 1)
        local gx, gy = Walk.follower(w, 3)
        local d1 = (fx - w.x) ^ 2 + (fy - w.y) ^ 2
        local d3 = (gx - w.x) ^ 2 + (gy - w.y) ^ 2
        assert(d1 > 0, "the first follower stands on the leader")
        assert(d3 >= d1, "the last follower is nearer than the first")
    end },

    { name = "the followers walk, never hop: no frame moves one farther than the leader's own step", fn = function()
        local f = floorOne()
        local w = Walk.new(f, { seed = 1 })
        w.roamers, w.grace = {}, math.huge
        local dirs = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 1, 1 } }
        local prev = {}
        for frame = 1, 480 do
            local d = dirs[math.floor((frame - 1) / 120) + 1]
            local ox, oy = w.x, w.y
            Walk.update(w, 1 / 60, d[1], d[2])
            local lead = math.sqrt((w.x - ox) ^ 2 + (w.y - oy) ^ 2)
            for k = 1, Walk.FOLLOWERS do
                local x, y = Walk.follower(w, k)
                if prev[k] then
                    local step = math.sqrt((x - prev[k][1]) ^ 2 + (y - prev[k][2]) ^ 2)
                    assert(step <= lead + 1e-6, ("frame %d: follower %d moved %.3f, the leader %.3f"):format(frame, k, step, lead))
                end
                prev[k] = { x, y }
            end
        end
    end },

    { name = "the hidden roll fires off safe ground and never on it", fn = function()
        local f = floorOne()
        local w = Walk.new(f, { seed = 3 })
        w.roamers = {}
        -- forced: a meter one step from full, standing on rolling ground
        w.grace, w.next, w.meter = 0, 1, 0.999
        local found
        for y = 1, f.h do
            for x = 1, f.w do
                if not found and Field.walkable(f, x, y) and Field.walkable(f, x + 1, y) and Field.walkable(f, x - 1, y)
                    and Field.walkable(f, x, y + 1) and Field.walkable(f, x, y - 1) and Field.rollsAt(f, x, y)
                    and Field.rollsAt(f, x + 1, y) then
                    found = { x, y }
                end
            end
        end
        assert(found, "no rolling ground on the floor")
        w.x, w.y = found[1] + 0.5, found[2] + 0.5
        local fired = false
        for _ = 1, 30 do
            for _, e in ipairs(Walk.update(w, 1 / 60, 1, 0)) do if e.type == "fodder" then fired = true end end
        end
        assert(fired, "the roll never fired")
        assert(w.grace > 0, "a fight leaves a grace")
        -- on the entry the meter never moves
        local w2 = Walk.new(f, { seed = 3 })
        w2.roamers, w2.grace, w2.next, w2.meter = {}, 0, 1, 0.999
        Walk.update(w2, 1 / 60, 0.2, 0)
        assert(w2.meter == 0.999, "the meter counted on safe ground")
    end },

    { name = "a roamer that sees the company chases and touches it", fn = function()
        local f = floorOne()
        local w = Walk.new(f, { seed = 5 })
        local ro = w.roamers[1]
        assert(ro and ro.kind == "elite", "floor one fields an elite")
        -- stand the leader next to the elite on its own (unsafe) ground
        w.grace = 0
        w.x, w.y = ro.x + 0.6, ro.y
        local touched
        for _ = 1, 120 do
            for _, e in ipairs(Walk.update(w, 1 / 60, 0, 0)) do if e.type == "roamer" then touched = e end end
            if touched then break end
        end
        assert(touched and touched.index == ro.index and touched.kind == "elite", "the elite never touched")
        Walk.beat(w, ro.index)
        assert(w.beaten[ro.index], "a beaten roamer is recorded")
        for _, r in ipairs(w.roamers) do assert(r.index ~= ro.index, "a beaten roamer still walks") end
    end },

    { name = "grace holds off contact after a fight", fn = function()
        local f = floorOne()
        local w = Walk.new(f, { seed = 5 })
        local ro = w.roamers[1]
        Walk.resume(w)
        w.x, w.y = ro.x + 0.3, ro.y
        local events = Walk.update(w, 1 / 60, 0, 0)
        for _, e in ipairs(events) do assert(e.type ~= "roamer", "contact inside the grace") end
    end },

    { name = "a spot near the leader is offered, and a cleared one is not", fn = function()
        local f = floorOne()
        local w = Walk.new(f, { seed = 1 })
        local s, i = Walk.nearSpot(w)
        assert(s and s.kind == "stair", "the entry stair is in reach at the start")
        Walk.clear(w, i)
        local s2 = Walk.nearSpot(w)
        assert(not s2 or s2 ~= s, "a cleared spot is still offered")
    end },

    { name = "a snapshot restores position, beaten roamers and cleared spots", fn = function()
        local f = floorOne()
        local w = Walk.new(f, { seed = 1 })
        w.roamers = {}
        for _ = 1, 60 do Walk.update(w, 1 / 60, 1, 0.3) end
        w.beaten[1] = true
        Walk.clear(w, 2)
        local snap = Walk.snapshot(w)
        local w2 = Walk.new(f, { seed = 1, at = snap.at, cleared = snap.cleared, beaten = snap.beaten,
            meter = snap.meter, next = snap.next, explored = snap.explored })
        assert(math.abs(w2.x - w.x) < 1e-9 and math.abs(w2.y - w.y) < 1e-9)
        assert(w2.cleared[2] and w2.beaten[1])
        assert(#w2.roamers == #f.roamers - 1, "the beaten roamer came back")
        assert(Walk.seen(w2, math.floor(w.x), math.floor(w.y)), "explored ground forgotten")
    end },

    { name = "the company can walk from the entry to the lair", fn = function()
        local f = floorOne()
        local w = Walk.new(f, { seed = 1 })
        w.roamers = {}
        -- follow the BFS distances downhill toward the lair
        local dist = Field.distances(f, f.lair[1], f.lair[2])
        for _ = 1, 4000 do
            local x, y = math.floor(w.x), math.floor(w.y)
            if x == f.lair[1] and y == f.lair[2] then break end
            local best
            for _, o in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                local d = dist[y + o[2]] and dist[y + o[2]][x + o[1]]
                if d and (not best or d < best[1]) then best = { d, x + o[1] + 0.5, y + o[2] + 0.5 } end
            end
            walkTo(w, best[2], best[3], 1)
        end
        assert(math.floor(w.x) == f.lair[1] and math.floor(w.y) == f.lair[2], "the lair was not reached")
    end },

    -- PATHS (Walk.path, 2026-12-30): a click walks round walls.
    { name = "a path goes round a wall, every leg walkable, and ends on the goal", fn = function()
        -- a 12x8 room with a wall down column 6 from row 1 to row 6, open at the bottom
        local rows = {}
        for y = 1, 8 do
            rows[y] = {}
            for x = 1, 12 do
                local edge = x == 1 or x == 12 or y == 1 or y == 8
                rows[y][x] = (edge or (x == 6 and y <= 6)) and Field.T.ROCK or Field.T.GROUND
            end
        end
        local f = { w = 12, h = 8, tiles = rows }
        local p = Walk.path(f, 3.5, 3.5, 9.5, 3.5)
        assert(p and #p >= 2, "a route round the wall has corners")
        local last = p[#p]
        assert(last[1] == 9.5 and last[2] == 3.5, "the route ends on the goal")
        local cx, cy = 3.5, 3.5
        for _, pt in ipairs(p) do
            assert(Walk.clearLine(f, cx, cy, pt[1], pt[2], Walk.RADIUS), "a leg of the route crosses a wall")
            cx, cy = pt[1], pt[2]
        end
        -- a straight shot is one point
        local s = Walk.path(f, 2.5, 7.5, 10.5, 7.5)
        assert(#s == 1, "an open line needs no corners")
        -- a goal in the wall walks to the nearest open tile beside it
        local q = Walk.path(f, 3.5, 3.5, 6.5, 2.5)
        local e = q[#q]
        assert(Field.walkable(f, math.floor(e[1]), math.floor(e[2])), "the route ends on open ground")
        assert(math.abs(e[1] - 6.5) <= 1.01, "and next to the wall that was clicked")
    end },
}
