-- The free-roam floor generator (models/field.lua): fifteen floors, one generator per biome over a shared
-- zone graph, two recipes per circle, regenerated fresh per descent.

local Field = require("models.field")
local Descent = require("models.descent")

local SEEDS = { 1, 77, 4242 }

local function hash(f)
    local h = 0
    for y = 1, f.h do
        for x = 1, f.w do h = (h * 31 + f.tiles[y][x] * (x + y * 131)) % 2147483647 end
    end
    return h
end

local function degree(f, id)
    local n = 0
    for _, e in ipairs(f.edges) do if e[1] == id or e[2] == id then n = n + 1 end end
    return n
end

local cases = {}
local function case(name, fn) cases[#cases + 1] = { name = name, fn = fn } end

case("every one of the fifteen floors generates a floor that passes its checks", function()
    for floorN = 1, Field.FLOORS do
        for _, seed in ipairs(SEEDS) do
            local f = Field.forFloor(floorN, seed)
            assert(not f.problems, ("floor %d seed %d: %s"):format(floorN, seed, table.concat(f.problems or {}, "; ")))
            assert(f.walk and f.walk > 0, "floor " .. floorN .. " has a walk to its lair")
        end
    end
end)

case("each circle wears the ground of the sin fielded there, two floors each, and the Crown is the underworld", function()
    for i = 1, 7 do
        local sin = Descent.sinAt({ floor = i * 2, shuffled = false }, i * 2)
        local a, ra = Field.biomeOf(i * 2 - 1)
        local b, rb = Field.biomeOf(i * 2)
        assert(a == sin.biome and b == sin.biome, "circle " .. i .. " wears " .. sin.biome)
        assert(ra == 1 and rb == 2, "a circle's floors take recipes 1 then 2")
    end
    assert(Field.biomeOf(15) == "underworld")
    assert(Field.biomeOf(1) == "forest" and Field.biomeOf(5) == "cave", "Gluttony is the wood, Greed the deeps")
end)

case("the same seed gives the same ground, and another seed other ground", function()
    local a, b = Field.forFloor(1, 99), Field.forFloor(1, 99)
    assert(hash(a) == hash(b), "deterministic")
    assert(hash(a) ~= hash(Field.forFloor(1, 100)), "a new seed regenerates")
end)

case("a replay is a fresh regen: the visit is part of the seed", function()
    assert(Field.seedFor(5, 3, 0) ~= Field.seedFor(5, 3, 1))
    assert(Field.seedFor(5, 3, 1) == Field.seedFor(5, 3, 1))
end)

case("a circle's two floors are two recipes, not the same floor twice", function()
    for _, biome in ipairs({ "forest", "cave", "swamp", "desert", "volcanic", "tundra", "spire" }) do
        local r1, r2 = Field.RECIPES[biome][1], Field.RECIPES[biome][2]
        assert(r1 ~= r2 and r1.terrain ~= r2.terrain, biome .. " has two recipes")
        local f1 = Field.generate({ biome = biome, recipe = 1, seed = 3 })
        local f2 = Field.generate({ biome = biome, recipe = 2, seed = 3 })
        assert(hash(f1) ~= hash(f2), biome .. "'s recipes differ on the same seed")
    end
end)

case("every biome of the fifteen floors has a generator of its own", function()
    local seen = {}
    for floorN = 1, Field.FLOORS do
        local biome = Field.biomeOf(floorN)
        local gen = Field.RECIPES[biome] and Field.RECIPES[biome][1].terrain.gen
        assert(gen == biome, "floor " .. floorN .. " (" .. biome .. ") walks on its own generator, not " .. tostring(gen))
        assert(not Field.forFloor(floorN, 1).standIn, "floor " .. floorN .. " is no stand-in")
        seen[gen] = true
    end
    local n = 0
    for _ in pairs(seen) do n = n + 1 end
    assert(n == 8, "eight grounds across the fifteen floors")
end)

case("the Reach's lakes are ice: walkable, and faster than snow", function()
    local t = Field.TERRAIN[Field.T.ICE]
    assert(t.walkable and t.speed > 1 and t.slide)
end)

case("pacing: a stair at the entry, a camp alone before the lair, the boss roaming the lair", function()
    for floorN = 1, Field.FLOORS do
        local f = Field.forFloor(floorN, 11)
        local n = f.recipe.main
        local kinds = {}
        for _, s in ipairs(f.spots) do kinds[s.kind] = (kinds[s.kind] or 0) + 1 end
        assert(kinds.stair == 1 and kinds.camp == 1, "floor " .. floorN .. ": one stair, one camp")
        local camp
        for _, s in ipairs(f.spots) do if s.kind == "camp" then camp = s end end
        assert(camp.zone == f.zones[n - 1].id, "the camp is the zone before the lair")
        local boss, elites = 0, 0
        for _, ro in ipairs(f.roamers) do
            if ro.kind == "boss" then boss = boss + 1; assert(ro.zone == f.zones[n].id, "the boss roams the lair") end
            if ro.kind == "elite" then elites = elites + 1 end
        end
        assert(boss == 1, "one boss")
        assert(elites == f.recipe.elites, "floor " .. floorN .. " fields its recipe's elites")
    end
end)

case("rewards sit at dead ends: every reward spot is in a branch with one corridor", function()
    for _, seed in ipairs(SEEDS) do
        local f = Field.forFloor(2, seed)
        for _, s in ipairs(f.spots) do
            if s.kind ~= "stair" and s.kind ~= "camp" then
                local z = f.zones[s.zone]
                assert(z.kind == "branch", s.kind .. " is in a branch")
                assert(degree(f, z.id) == 1, s.kind .. "'s branch is a dead end")
            end
        end
    end
end)

case("the fodder roll is off in the entry, the camp and the lair, and live on the way", function()
    local f = Field.forFloor(1, 5)
    assert(not Field.rollsAt(f, f.entry[1], f.entry[2]), "no roll at the entry")
    assert(not Field.rollsAt(f, f.lair[1], f.lair[2]), "no roll in the lair")
    local live = false
    for y = 1, f.h do
        for x = 1, f.w do
            if Field.walkable(f, x, y) and Field.rollsAt(f, x, y) then live = true end
        end
    end
    assert(live, "somewhere on the floor rolls")
end)

return cases
