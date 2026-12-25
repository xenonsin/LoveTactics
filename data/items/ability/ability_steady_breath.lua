-- Steady Breath: Saber's signature ability (2026-12-24, the author's pick on the Act 0 review). A quick
-- breath before the swing: her next wind-up lands 2 ticks sooner (status_steady_breath).
--
-- WHY IT EXISTS. Saber joins at level 0, and the Bolas she used to walk in with needs Poacher 14, so the
-- class-level equip gate refused her own signature. A weaker Bolas was refused (a low piece must DO
-- something different, not be the deep one smaller), and so were the Nets, Snare and The Thrill of the
-- Hunt. Bolas existed so a foe stayed put while she held the First Motion; this answers the same problem
-- from her side -- she shortens the hold instead of pinning the foe. Patience as a skill, not a wait.
--
-- The only piece that speeds a wind-up up. Its neighbours do other things to a channel: Vigil Beads makes
-- one uninterruptible, Second Utterance skips the next one's wind-up after a channel lands, Haste halves
-- every cost for turns. The discount is on the TELL only (Combat.useItem's `timeTicks`); the commitment
-- the blow is scored on is untouched, so the held swing lands no softer.
return {
    name = "Steady Breath",
    description = "Your next wind-up lands 2 ticks sooner.",
    flavor = "She has never once hurried a swing. She has learned to breathe faster.",
    sprite = "assets/items/ability_steady_breath.png",
    type = "ability",
    tags = { "physical" },
    class = "fighter",
    price = 80,
    unlockLevel = 0, -- pinned: Saber's signature, worn from the day she joins (Grade.SLOT_PINS)
    activeAbility = {
        target = "self",
        range = 0,
        support = true,
        speed = 1, -- a breath, not an action: it must not cost the hold it buys back
        cost = { stat = "stamina", amount = 4 },
        effect = function(fx)
            fx.applyStatus(fx.user, "status_steady_breath")
        end,
    },
}
