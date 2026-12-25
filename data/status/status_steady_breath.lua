-- Steady Breath (data/items/ability/ability_steady_breath.lua, Saber's signature since 2026-12-24): the
-- next wind-up its holder commits to hangs 2 ticks shorter on the timeline. Read and spent in
-- Combat.useItem's channel branch, beside Haste's discount on the same `timeTicks`: the TELL shortens, the
-- commitment the blow is scored on does not, so a held First Motion lands as hard and sooner.
return {
    name = "Steady Breath",
    abbr = "Brth",
    description = "Your next wind-up lands 2 ticks sooner.",
    color = { 0.85, 0.74, 0.45 }, -- badge tint (sand: the Colosseum's floor)
    duration = 12, -- ~2 turns at Status.TICKS_PER_TURN: drawn for the swing it comes before, not banked
}
