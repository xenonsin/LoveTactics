-- Cheap Shot: the rogue's first lesson, and the gift a body collects for unlocking Rogue. A light cut with
-- a fistful of grit behind it: the foe is Blinded. Needs a melee weapon beside it in the grid.
--
-- IT SETS THE TABLE RATHER THAN EATING AT IT (2026-12-24, the author's pick on the Act 0 review). Its
-- first form was +50% against a debuffed foe -- Exploit Weakness (Rogue 9) with a smaller multiplier,
-- which the author refused: a low piece must DO something different, not be the deep one smaller. So
-- the rogue's first piece now MAKES the debuff its later piece pays off: Blind is on Exploit Weakness's
-- list, so a rogue who grows into it already carries its opener.
local Curve = require("models.curve")

return {
    name = "Cheap Shot",
    description = "A light cut that inflicts Blind. Needs a melee weapon adjacent.",
    flavor = "The Undercroft does not teach fairness. It teaches timing.",
    sprite = "assets/items/ability_cheap_shot.png",
    type = "ability",
    tags = { "guile", "physical" },
    class = "rogue",
    price = 80,
    unlockLevel = 0, -- pinned: the rogue's unlock gift (Grade.SLOT_PINS)
    activeAbility = {
        target = "enemy",
        range = 1,
        speed = 4,
        cost = { stat = "stamina", amount = 6 },
        requiresAdjacent = { type = "weapon", tag = "melee" },
        damage = Curve.ramp(6, 16), -- a rung-0 blow: the grit rides on top of it
        effect = function(fx)
            fx.damage(fx.target, { inflicts = "status_blind" })
        end,
    },
}
