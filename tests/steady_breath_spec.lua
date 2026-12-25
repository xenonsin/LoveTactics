-- STEADY BREATH (data/items/ability/ability_steady_breath.lua): Saber's signature since 2026-12-24. Her next
-- wind-up's TELL hangs 2 ticks shorter, the breath is spent by it, and the commitment the blow is scored on
-- is untouched -- the same split Haste makes (Combat.useItem's `timeTicks` against `ticks`).
local Combat = require("models.combat")
local Status = require("models.status")
local Character = require("models.character")
local Fixture = require("tests.support.fixture")

-- Saber swings the First Motion at depth `depth`, with or without a breath drawn first; returns her unit.
local function swing(depth, breathe)
    local map = Fixture.new(8, 8)
    local combat = Fixture.combat(map, Fixture.unit("character_saber", 4, 4), Fixture.unit("character_bandit", 4, 5))
    local s = combat.units[1]
    if breathe then Status.apply(combat, s, "status_steady_breath") end
    Fixture.openTurn(combat, s)
    assert(Combat.useItem(combat, s, Fixture.itemNamed(s.char, "weapon_first_motion"), 4, 5, depth),
        "she begins the wind-up")
    assert(s.channel, "and it is a channel")
    return s
end

return {
    {
        name = "steady breath: Saber carries it as her signature, at level 0",
        fn = function()
            local def = Character.defs.character_saber
            assert(def.signatureAbility == "ability_steady_breath")
            local saber = Character.instantiate("character_saber")
            local found
            for _, it in ipairs(Character.eachItem(saber)) do
                if it.id == "ability_steady_breath" then found = it end
            end
            assert(found and (found.unlockLevel or 0) == 0, "in her grid, and wearable at level 0")
        end,
    },
    {
        name = "steady breath: the next tell is 2 ticks shorter, the depth is not, and the breath is spent",
        fn = function()
            local plain = swing(5, false)
            local quick = swing(5, true)
            local tellPlain = Status.get(plain, "status_channeling").remaining
            local tellQuick = Status.get(quick, "status_channeling").remaining
            assert(math.abs(tellQuick - (tellPlain - 2)) < 1e-6,
                string.format("the tell hangs %.3f ticks with a breath, %.3f without", tellQuick, tellPlain))
            assert(quick.channel.windup == plain.channel.windup and quick.channel.held == plain.channel.held,
                "the commitment the blow is scored on is the same")
            assert(not Status.has(quick, "status_steady_breath"), "the breath is spent by the swing")
        end,
    },
}
