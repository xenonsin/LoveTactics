-- SHORTER FIGHTS, NOT TRIVIAL BOSSES (2026-12-28). The author asked for shorter fights "without making all
-- fights, especially bosses, trivial", and the answer was to split the enemy health scale by rank
-- (Growth.ENEMY_HEALTH_SCALE_BY_TIER) rather than cut it flat. These cases hold the shape of that answer, so
-- a later tweak to one rung cannot quietly invert it.
local Growth = require("models.growth")
local Character = require("models.character")
local Settings = require("models.settings")

local function scaleOf(tier) return Growth.enemyHealthScale({ tier = tier }) end

return {
    {
        name = "a boss keeps the whole health raise, and no rung below it carries more than the rung above",
        fn = function()
            assert(scaleOf(4) == Growth.ENEMY_HEALTH_SCALE,
                "a boss must keep the full enemy health scale -- the cut was for the bodies that fill a fight")
            for tier = 1, 4 do
                assert(scaleOf(tier) >= scaleOf(tier - 1), string.format(
                    "tier %d carries less health scale (%.2f) than tier %d (%.2f)", tier, scaleOf(tier),
                    tier - 1, scaleOf(tier - 1)))
            end
            assert(scaleOf(2) < scaleOf(4), "the line is shorter than the boss, or nothing was shortened")
        end,
    },
    {
        name = "a body that opts out of scaling keeps its authored health, and an unnamed tier falls back to the boss's",
        fn = function()
            assert(Growth.enemyHealthScale({ tier = 2, scaling = false }) == 1,
                "scaling = false is the load-bearing opt-out (the prologue's grunt)")
            assert(Growth.enemyHealthScale({ tier = 9 }) == Growth.ENEMY_HEALTH_SCALE)
            assert(Growth.enemyHealthScale(nil) == Growth.ENEMY_HEALTH_SCALE)
        end,
    },
    {
        name = "every authored general is spawned with the boss's scale",
        fn = function()
            local n = 0
            for id, def in pairs(Character.defs) do
                if def.tier == 4 and def.scaling ~= false then
                    n = n + 1
                    assert(Growth.enemyHealthScale(def) == Growth.ENEMY_HEALTH_SCALE, id .. " lost the boss scale")
                end
            end
            assert(n > 0, "no tier-4 body found -- this case is measuring nothing")
        end,
    },
    {
        name = "the battle speed is a standing preference that opens at 2x",
        fn = function()
            local def
            for _, d in ipairs(Settings.defs) do if d.key == "battle_speed" then def = d end end
            assert(def, "the battle_speed option is gone")
            assert(def.default == 2 and def.min == 1 and def.max == 3, "battle speed runs 1x-3x and opens at 2x")
            assert(def.unit == "x", "and it reads as a speed, never as Off")
        end,
    },
}
