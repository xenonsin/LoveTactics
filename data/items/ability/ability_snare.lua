-- Snare: a loop of wire pegged into the ground. The first enemy to cross it stops where it stands
-- (data/traps/snare_trap.lua: Root, then the trap breaks).
--
-- ACT 0's TRAP LESSON (2026-12-22, the author's pick on the review). It replaced the Shout as the spoils
-- of the first rescue fight, once the class-level equip gate came back and a Bulwark 15 piece handed to
-- a level-0 company became a piece nobody could put back on. The Shout taught that an item can decide
-- what the ENEMY does; the Snare teaches the other half of that sentence -- that it can decide it
-- BEFORE the enemy arrives. Every action the route has taught so far lands on the turn it is cast; this
-- one is laid on ground nobody is standing on yet, and pays when somebody walks onto it. The second
-- rescue fight and the Champion's lane both come after it, so the lesson has two places to land.
--
-- The plain version of the Lodge's trap line, and it sits under it on purpose: no bow beside it (the
-- Snare Stake's gate, at Trapper 12), no damage (the spike trap's), and the shortest hold -- the trap's
-- own Root, which the forge does not lengthen. It is the idea, at rung 0; the stake is what a trapper
-- grows it into.
return {
    name = "Snare",
    description = "Plants a trap that inflicts Root on the first enemy across it.",
    flavor = "Wire, a peg, and the patience to let the other side do the rest.",
    sprite = "assets/items/ability_snare.png",
    type = "ability",
    tags = { "physical" },
    class = "hunter",
    price = 80,
    unlockLevel = 0, -- pinned: Act 0 hands it over (Grade.SLOT_PINS)
    activeAbility = {
        -- The planner can lay it too, as it lays the Snare Stake (models/ai_aims.lua, models/ai.lua).
        aiAims = function(combat, unit) return require("models.ai_aims").besideFoes(combat, unit) end,
        aiPlants = true,
        target = "tile",
        range = 2,
        speed = 3,
        cost = { stat = "stamina", amount = 6 },
        support = false, -- a trap laid for the enemy previews red
        effect = function(fx)
            fx.placeTrap(fx.tx, fx.ty, "snare_trap")
        end,
    },
}
