-- An item's role in a build sets the rank and the weight a RUN draws it at (models/build_role.lua, review
-- round wiz_r6), and leaves the shelf rank alone.
local Item = require("models.item")
local Spoils = require("models.spoils")
local Class = require("models.class")
local BuildRole = require("models.build_role")
local Delve = require("models.delve")
local Player = require("models.player")
local Character = require("models.character")

local function each(fn)
    for id, def in pairs(Item.defs) do
        if def.unlockLevel ~= nil and not def.bound and def.class ~= "creature" then fn(id, def) end
    end
end

return {
    { name = "a root-class piece's run rank sits in its role's window; everything else keeps its shelf rank", fn = function()
        local seen = {}
        each(function(id, def)
            local role, run, shelf = BuildRole.of(id, def), BuildRole.runRank(id, def), Spoils.depthOf(def)
            local band = BuildRole.RANKS[role]
            if Class.isRoot(def.class) and band then
                seen[role] = true
                assert(run >= band[1] and run <= band[2],
                    ("%s (%s, shelf %d) runs at %d, outside %d-%d"):format(id, role, shelf, run, band[1], band[2]))
            else
                assert(run == shelf, ("%s (%s, %s) keeps its shelf rank %d, got %d"):format(id, role,
                    tostring(def.class), shelf, run))
            end
        end)
        assert(seen["stat piece"], "some root-class stat piece was ranked")
        assert(seen["engine:payoff"] or seen["engine:multiplier"], "some root-class engine piece was ranked")
    end },

    { name = "the run rank keeps a role's pieces in shelf order and never writes the blueprint", fn = function()
        local before = {}
        each(function(id, def) before[id] = def.unlockLevel end)
        local pairsSeen = 0
        each(function(a, da)
            if Class.isRoot(da.class) and BuildRole.of(a, da) == "stat piece" then
                each(function(b, db)
                    if Class.isRoot(db.class) and BuildRole.of(b, db) == "stat piece"
                        and Spoils.depthOf(da) < Spoils.depthOf(db) then
                        pairsSeen = pairsSeen + 1
                        assert(BuildRole.runRank(a, da) <= BuildRole.runRank(b, db), a .. " ranks past " .. b)
                    end
                end)
            end
        end)
        assert(pairsSeen > 0, "stat pieces to compare")
        each(function(id, def) assert(def.unlockLevel == before[id], id .. "'s shelf rank moved") end)
    end },

    { name = "haul weights follow the role: build-ups and grid 1/2, multipliers and payoffs 1/4, the rest 1", fn = function()
        local want = { ["engine:build-up"] = 0.5, ["engine:grid"] = 0.5, ["engine:multiplier"] = 0.25,
            ["engine:payoff"] = 0.25 }
        each(function(id, def)
            local w = BuildRole.weight(id, def)
            if Class.isRoot(def.class) then
                assert(w == (want[BuildRole.of(id, def)] or 1), id .. " weighs " .. w)
            else
                assert(w == 1, "a discipline's piece is not reweighed yet: " .. id)
            end
        end)
    end },

    { name = "a delve haul draws by the run rank: floor one never pays a root-class stat piece", fn = function()
        local player = Player.new()
        Delve.begin(player, 4)
        for seed = 1, 40 do
            love.math.setRandomSeed(seed)
            local units = {}
            for k = 1, 3 do units[k] = { char = Character.instantiate("character_ember_newt") } end
            local s = Spoils.roll({ enemyUnits = units, floorLevel = Delve.tierOf(1), kind = "combat",
                haul = Delve.haulSpec("fight", 1, 0), player = player })
            for _, id in ipairs(s.loot) do
                local def = Item.defs[id]
                assert(not (Class.isRoot(def.class) and BuildRole.of(id, def) == "stat piece"),
                    "floor one paid a stat piece: " .. id)
                assert(BuildRole.runRank(id, def) <= 1, id .. " runs at " .. BuildRole.runRank(id, def))
            end
        end
    end },
}
