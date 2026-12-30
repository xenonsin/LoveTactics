-- ACT 0 AS A PLACE (states/prologue.lua's FIELD_ROWS, models/field.lua's Field.authored): the door script's
-- rooms set down on one hand-drawn map, every one reachable from the start, the Champion a visible roamer
-- in its clearing, and the two scripted fights hidden in rooms, sprung on entering (2026-12-30).
local Field = require("models.field")
local FieldRun = require("models.field_run")
local Delve = require("models.delve")
local Walk = require("models.field_walk")

local function layout()
    local prologue = require("states.prologue")
    local quest = prologue.FLIGHT_QUEST or (prologue.flightQuest and prologue.flightQuest())
    assert(quest, "the flight leg's quest is exported")
    local script = prologue.doorScript(quest)
    return prologue.fieldLayout(script, quest.map.biome), script
end

return {
    { name = "the map validates: every room and the Champion reachable from the start", fn = function()
        local f = Field.authored(layout())
        assert(not f.problems, "problems: " .. table.concat(f.problems or {}, "; "))
        assert(f.entry and f.lair)
    end },

    { name = "every room of the door script stands on the map, once", fn = function()
        local lay, script = layout()
        local f = Field.authored(lay)
        local want = { [script.first.id] = true, [script.after[1].id] = true }
        for _, spec in ipairs(script.queue) do want[spec.id] = true end
        local seen = {}
        local function see(spec)
            assert(not seen[spec.id], spec.id .. " twice")
            seen[spec.id] = true
        end
        for _, s in ipairs(f.spots) do
            assert(s.spec, "every spot is a written room")
            assert(s.spec.kind ~= "fight", s.spec.id .. " is a fight standing on the map")
            see(s.spec)
            if s.ambush then
                assert(s.ambush.kind == "fight", "an ambush is a fight")
                assert(s.spec.kind ~= "rest", "no ambush at the camp")
                see(s.ambush)
            end
        end
        for id in pairs(want) do assert(seen[id], id .. " is not on the map") end
        assert(#f.roamers == 1 and f.roamers[1].kind == "boss", "one Champion, roaming in plain sight")
        local lair = f.zones[f.roamers[1].zone]
        assert(lair and math.abs(lair.x - (f.lair[1] + 0.5)) < 1e-6, "the Champion patrols its own clearing")
        for _, s in ipairs(f.spots) do
            local z = f.zoneAt[s.y][s.x]
            assert(z ~= f.roamers[1].zone, s.spec.id .. " stands inside the Champion's clearing")
        end
    end },

    { name = "each hidden fight's room is a small room holding its spot, away from the start", fn = function()
        local f = Field.authored(layout())
        local n = 0
        for i, s in ipairs(f.spots) do
            if s.ambush then
                n = n + 1
                assert(f.roomOf[s.y][s.x] == i, s.spec.id .. "'s spot is in its own room")
                local tiles = 0
                for y = 1, f.h do for x = 1, f.w do
                    if f.roomOf[y] and f.roomOf[y][x] == i then tiles = tiles + 1 end
                end end
                assert(tiles >= 9 and tiles <= 60, s.spec.id .. "'s room is " .. tiles .. " tiles")
            end
        end
        assert(n == 2, "two hidden fights, got " .. n)
        assert(not (f.roomOf[f.entry[2]] and f.roomOf[f.entry[2]][f.entry[1]]), "no ambush at the start")
    end },

    { name = "stepping into the room springs its fight once, and the room's encounter waits", fn = function()
        local lay = layout()
        local run = Delve.authored(select(2, layout()))
        FieldRun.seatAuthored(run, lay)
        local f, w = FieldRun.field(run), FieldRun.walk(run)
        for i, s in ipairs(f.spots) do
            if s.ambush then
                w.x, w.y, w.grace = s.x + 0.5, s.y + 0.5, 0
                local got
                for _, e in ipairs(Walk.update(w, 0.01, 0, 0)) do if e.type == "ambush" then got = e end end
                assert(got and got.spot == i, s.spec.id .. "'s room did not spring")
                local node = FieldRun.ambushNode(run, i)
                assert(node and node.kind == "fight" and node.id == s.ambush.id and node.spot == nil)
                FieldRun.won(run, node)
                assert(not w.cleared[i], "winning the ambush spends nothing of the room")
                w.grace = 0
                for _, e in ipairs(Walk.update(w, 0.01, 0, 0)) do assert(e.type ~= "ambush", "sprung twice") end
                assert(Walk.snapshot(w).sprung[i], "the save keeps what has sprung")
            end
        end
    end },

    { name = "every clearing on the map holds a room: none is walked into and found empty", fn = function()
        local f = Field.authored(layout())
        local holds = {}
        local function k(x, y) return y * 1000 + x end
        holds[k(f.entry[1], f.entry[2])] = true
        holds[k(f.lair[1], f.lair[2])] = true
        for _, s in ipairs(f.spots) do holds[k(s.x, s.y)] = true end
        local seen = {}
        for y = 1, f.h do for x = 1, f.w do
            if f.tiles[y][x] == Field.T.GROUND and not seen[k(x, y)] then
                local stack, found, size = { { x, y } }, false, 0
                seen[k(x, y)] = true
                while #stack > 0 do
                    local t = table.remove(stack)
                    size = size + 1
                    if holds[k(t[1], t[2])] then found = true end
                    for _, o in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                        local nx, ny = t[1] + o[1], t[2] + o[2]
                        if not seen[k(nx, ny)] and f.tiles[ny] and f.tiles[ny][nx] == Field.T.GROUND then
                            seen[k(nx, ny)] = true
                            stack[#stack + 1] = { nx, ny }
                        end
                    end
                end
                assert(found, ("an empty clearing of %d tiles at %d,%d"):format(size, x, y))
            end
        end end
    end },

    -- THE CORNER MAP COVERS A FIXED PATCH OF SCREEN and the camera centres the leader, so a marker a set
    -- offset up-right of the leader is drawn under it. Measured with the walk screen's own numbers
    -- (FieldView.camera, TILE, MINIMAP), from anywhere in every walkable tile, against every room's plate
    -- and every tile of the Champion's clearing, so a re-cut of the corner map re-asks the question.
    { name = "nothing on the map is ever drawn under the corner map, wherever the leader stands", fn = function()
        local FieldView = require("ui.field_view")
        local f = Field.authored(layout())
        local T, m = FieldView.TILE, FieldView.MINIMAP
        local Scale = require("scale")
        local marks = {}
        for _, s in ipairs(f.spots) do marks[#marks + 1] = { s.x, s.y, s.spec.id } end
        local lairZone = f.roamers[1].zone
        for y = 1, f.h do for x = 1, f.w do
            if f.zoneAt[y][x] == lairZone then marks[#marks + 1] = { x, y, "the Champion" } end
        end end
        local r = T * 0.75 -- the boss's ring, the largest mark the field draws
        for y = 1, f.h do for x = 1, f.w do
            if Field.walkable(f, x, y) then
                for _, ox in ipairs({ 0.2, 0.5, 0.8 }) do for _, oy in ipairs({ 0.2, 0.5, 0.8 }) do
                    local camX, camY = FieldView.camera(f, { x = x + ox, y = y + oy }, Scale.WIDTH, Scale.HEIGHT)
                    for _, mk in ipairs(marks) do
                        local sx, sy = (mk[1] + 0.5) * T - camX, (mk[2] + 0.5) * T - camY
                        assert(not (sx + r > m.x - 6 and sx - r < m.x + m.w + 6 and sy + r > m.y - 6
                            and sy - r < m.y + m.h + 6),
                            ("%s at %d,%d is under the corner map from %d,%d"):format(mk[3], mk[1], mk[2], x, y))
                    end
                end end
            end
        end end
    end },

    { name = "both hidden fights stand on the one road to the Champion: neither room can be walked round", fn = function()
        local f = Field.authored(layout())
        for i, s in ipairs(f.spots) do
            if s.ambush then
                local seen, stack = {}, { f.entry }
                local function key(x, y) return y * 1000 + x end
                seen[key(f.entry[1], f.entry[2])] = true
                local reached = false
                while #stack > 0 do
                    local t = table.remove(stack)
                    if t[1] == f.lair[1] and t[2] == f.lair[2] then reached = true break end
                    for _, o in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                        local nx, ny = t[1] + o[1], t[2] + o[2]
                        if not seen[key(nx, ny)] and Field.walkable(f, nx, ny)
                            and not (f.roomOf[ny] and f.roomOf[ny][nx] == i) then
                            seen[key(nx, ny)] = true
                            stack[#stack + 1] = { nx, ny }
                        end
                    end
                end
                assert(not reached, s.spec.id .. "'s room can be walked round")
            end
        end
    end },

    { name = "no fodder rolls on the authored map, and the bow chest is the nearest room", fn = function()
        local lay, script = layout()
        local f = Field.authored(lay)
        for y = 1, f.h do for x = 1, f.w do assert(not Field.rollsAt(f, x, y)) end end
        local dist = Field.distances(f, f.entry[1], f.entry[2])
        local best, bestD
        for _, s in ipairs(f.spots) do
            local d = dist[s.y] and dist[s.y][s.x]
            if d and (not bestD or d < bestD) then best, bestD = s, d end
        end
        assert(best.spec and best.spec.id == script.first.id, "the bow chest is first to hand")
    end },

    { name = "a run seated on it hands out the written rooms as nodes", fn = function()
        local lay, script = layout()
        local run = Delve.authored(script)
        FieldRun.seatAuthored(run, lay)
        local f = FieldRun.field(run)
        for i, s in ipairs(f.spots) do
            local node = FieldRun.spotNode(run, i)
            assert(node and node.spot == i)
            assert(node.id == s.spec.id and node.kind == s.spec.kind)
        end
        local boss = FieldRun.roamerNode(run, 1)
        assert(boss and boss.kind == "boss", "the roaming Champion is the guardian's fight")
    end },
}
