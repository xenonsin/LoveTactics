local Curve = require("models.curve")

return {
    name = "Parasitic Staff",
    description = "Restores mana on hit. Replaces Wait with Focus: end your turn to recover mana.",
    flavor = "It is hungry, and it is honest about that. The Arcanum finds the honesty restful.",
    sprite = "assets/items/parasitic_staff.png",
    type = "weapon",
    tags = { "staff", "impact", "physical", "melee" }, -- physical: a blunt blow through damage / defense, the Iron Crook's routing; strikes at melee range
    -- The Arcanum's, and now stocked by it. The `class` was always doing a second job -- it is what the
    -- strike TALLIES for growth (Combat.useItem -> Character.recordUse), which is why the mage and the
    -- priest are both issued one and both grow a little more arcane for leaning on it (models/growth.lua).
    -- The `price` is the new half: rank 2, one rung above the plain Staff, because siphoning on the hit
    -- is the smallest real step past "Focus is your only recourse" and belongs early on the shelf rather
    -- than late. Pricing it also puts it in the spoils pool (models/spoils.lua), which is where an
    -- ordinary field staff should be findable.
    class = "mage",
    unlockLevel = 11,
    -- Every staff swaps Wait into Focus (docs/weapons.md). This one is the family taken further: it
    -- also siphons mana on the HIT below, so it can refill while still attacking -- Focus is its floor,
    -- not its only recourse. It focuses deeper than a plain staff, befitting the rarer weapon.
    waitBehavior = { kind = "focus", mana = Curve.ramp(12, 22), speed = 10 },
    activeAbility = {
        target = "enemy",
        range = 1, -- adjacent only (Manhattan distance)
        speed = 4, -- time cost: feeds initiative + pushes the actor back
        cost = { stat = "stamina", amount = 6 }, -- spends the renewable resource...
        damage = Curve.ramp(12, 22), -- damage = power + the wielder's Damage, minus Defense
        effect = function(fx)
            fx.damage(fx.target)          -- physical hit (tags default to the item's)
            fx.restore(fx.user, "mana", 5) -- ...to refill the scarce one
        end,
    },
}
