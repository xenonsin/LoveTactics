-- ACT 0 AS A PLACE (states/prologue.lua's FIELD_ROWS, models/field.lua's Field.authored): the door script's
-- rooms set down on one hand-drawn map, every one reachable from the start, the Champion in the lair, and
-- no hidden fights.
local Field = require("models.field")
local FieldRun = require("models.field_run")
local Delve = require("models.delve")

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
        local seen, boss = {}, 0
        for _, s in ipairs(f.spots) do
            if s.spec then
                assert(not seen[s.spec.id], s.spec.id .. " twice")
                seen[s.spec.id] = true
            elseif s.kind == "boss" then boss = boss + 1 end
        end
        for id in pairs(want) do assert(seen[id], id .. " is not on the map") end
        assert(boss == 1, "one Champion")
    end },

    { name = "no hidden fights on the authored map, and the bow chest is the nearest room", fn = function()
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
            if s.spec then assert(node.id == s.spec.id and node.kind == s.spec.kind) else assert(node.kind == "boss") end
        end
    end },
}
