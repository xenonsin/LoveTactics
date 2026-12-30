-- WHAT A FIELD FLOOR PAYS, BETWEEN ITS FIGHTS AND IN THEM (2026-12-29). The author, playing floor one:
-- "the only random encounters im getting are exploding shrooms", "fights are paying too much", and "there
-- should be resource pick ups scattered throughout the map". Three answers, held here:
--   * a hidden fight's roll is a ROLL -- it spreads over the floor's pool instead of walking a stride
--   * a hidden fight pays the ordinary chance roll, not the guaranteed haul; elites and the boss keep it
--   * every generated floor has resource pickups lying on it, taken by walking over them
local FieldRun = require("models.field_run")
local Field = require("models.field")
local Walk = require("models.field_walk")
local Delve = require("models.delve")
local Player = require("models.player")
local Character = require("models.character")

local function company(seed)
    local p = Player.new()
    p.seed = seed or 99
    p.descentRun = nil
    p.roster = { Character.instantiate("character_avatar"), Character.instantiate("character_knight"),
        Character.instantiate("character_priest"), Character.instantiate("character_archer") }
    return p
end

local NO_CB = { onWin = function() end, onLoss = function() end }

return {
    { name = "every generated floor scatters its pickups on open ground, clear of the spots", fn = function()
        for F = 1, Field.FLOORS do
            local f = Field.forFloor(F, Field.seedFor(7, F, 1))
            assert(#f.pickups >= Field.PICKUPS - 2, ("floor %d scattered only %d pickups"):format(F, #f.pickups))
            for i, p in ipairs(f.pickups) do
                assert(Field.walkable(f, p.x, p.y), ("floor %d pickup %d is on a wall"):format(F, i))
                for _, s in ipairs(f.spots) do
                    local d2 = (s.x - p.x) ^ 2 + (s.y - p.y) ^ 2
                    assert(d2 >= Field.PICKUP_CLEAR ^ 2, ("floor %d pickup %d sits on a %s"):format(F, i, s.kind))
                end
            end
        end
    end },

    { name = "an authored map has no pickups: what is on it was written", fn = function()
        local f = Field.authored({ biome = "forest", rows = { "#####", "#@.C#", "#####" } })
        assert(f.pickups and #f.pickups == 0)
    end },

    { name = "walking over a pickup takes it once, pays it, and a save remembers it", fn = function()
        local p = company(31)
        local r = FieldRun.begin(p, 1).delve
        p.descentRun = p.descentRun or { delve = r }
        local f, w = FieldRun.field(r), FieldRun.walk(r)
        local pk = f.pickups[1]
        w.x, w.y, w.grace = pk.x + 0.5, pk.y + 0.5, 99
        local events = Walk.update(w, 0.016, 0, 0)
        local took
        for _, e in ipairs(events) do if e.type == "pickup" then took = e.index end end
        assert(took == 1, "standing on pickup 1 takes it")
        local line = FieldRun.pickup(p, r, took)
        assert(type(line) == "string" and line:find("^Found"), "a pickup says what it was: " .. tostring(line))
        for _, e in ipairs(Walk.update(w, 0.016, 0, 0)) do assert(e.type ~= "pickup", "a pickup is taken once") end
        FieldRun.store(r)
        assert(r.field.walk.picked[1] == true, "the snapshot carries what was taken")
    end },

    { name = "a pickup's contents follow its shares, and neighbours do not walk a stride", fn = function()
        local p = company(5)
        local kinds, golds, runs = {}, {}, 0
        for s = 1, 12 do
            p.seed, p.descentRun = 500 + s * 37, nil
            local r = FieldRun.begin(p, 1).delve
            local last, streak = nil, 0
            for i = 1, #FieldRun.field(r).pickups do
                local g = FieldRun.pickupRoll(r, i)
                kinds[g.kind] = (kinds[g.kind] or 0) + 1
                if g.kind == "gold" then golds[#golds + 1] = g.amount end
                streak = (g.kind == last) and streak + 1 or 1
                last = g.kind
                if streak > runs then runs = streak end
                assert(g.amount and g.amount >= 1)
            end
        end
        for _, e in ipairs(FieldRun.PICKUP_SHARES) do assert((kinds[e[1]] or 0) > 0, "no " .. e[1] .. " ever rolled") end
        assert(runs < 9, "a floor rolled " .. runs .. " of one kind in a row: the roll is walking a stride")
        local rising = 0
        for i = 2, #golds do if golds[i] == golds[i - 1] + 1 then rising = rising + 1 end end
        assert(rising < #golds / 3, "gold amounts climb one at a time: an affine seed")
    end },

    { name = "a floor's hidden fights spread over its pool rather than repeating two", fn = function()
        local p = company(77)
        local r = FieldRun.begin(p, 1).delve
        local seen, n = {}, 0
        for _ = 1, 20 do
            local enc = Delve.encounterFor(r, FieldRun.fodderNode(r))
            assert(enc, "every hidden fight finds an encounter")
            if not seen[enc.id] then seen[enc.id], n = true, n + 1 end
        end
        assert(n >= 6, ("twenty hidden fights met only %d different encounters"):format(n))
    end },

    { name = "a hidden fight pays the ordinary roll; an elite keeps the guaranteed haul", fn = function()
        local p = company(13)
        local r = FieldRun.begin(p, 1).delve
        local fodder = Delve.battleOpts(r, FieldRun.fodderNode(r), p, NO_CB)
        assert(fodder and fodder.encounter, "a hidden fight opens")
        assert(fodder.encounter.haul == nil, "a hidden fight carries no haul")
        local f = FieldRun.field(r)
        local eliteIndex
        for i, ro in ipairs(f.roamers) do if ro.kind == "elite" then eliteIndex = i end end
        assert(eliteIndex, "floor one fields an elite")
        local elite = Delve.battleOpts(r, FieldRun.roamerNode(r, eliteIndex), p, NO_CB)
        assert(elite and elite.encounter and elite.encounter.haul, "an elite still pays its haul")
    end },
}
