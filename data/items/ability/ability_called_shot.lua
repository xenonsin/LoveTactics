-- Called Shot: the hunter's follow-up to Mark Target, and the one item that SPENDS a Mark.
--
-- REDESIGNED 2026-11-20 (the author's call). It used to double its damage against a Marked foe, which
-- was the fourth "hit a Marked foe harder" on the shelf -- the Marksman's Lens does it passively, Exploit
-- Weakness does it for any debuff, and the Mark's own Defense cut already does it for everybody. So it
-- now cashes the Mark in: against a Marked foe the arrow never misses, ignores Defense, hits for double,
-- and the Mark is gone. That is the decision the shelf lacked -- leave the Mark on so the whole company
-- hits a softened body, or spend it on one sure, armour-blind shot from anywhere you can see.
--
-- AGAINST ANYONE ELSE IT IS A SCRATCH: a quarter of its own number, flat (fx.flatDamage -- the bearer's
-- Attack does not add, armour does not subtract). The flat path is the point: an ordinary blow is mostly
-- the attacker's stat, so halving the ability's own figure would still have been a full-sized shot.
--
-- Its reach is the BOW'S, not its own: `rangeFromAdjacent` hands it the longest range among the bows
-- beside it (Combat.borrowedRange), the same borrow Mark Target makes -- the shot goes as far as the
-- bow it is loosed from. The authored 3 below is the floor every bow in the game clears, so the shelf
-- quoting it without a grid to read never overstates the reach. (The 2026-11-20 redesign briefly made
-- it "anywhere in sight", range 30; the author put the bow's reach back on 2026-12-01.)
--
-- The damage lands BEFORE the Mark is cleared, so a killing shot still fells a Marked foe (Thrill of
-- the Hunt hands the turn back). Requires an adjacent bow in the grid.
local Curve = require("models.curve")

return {
    name = "Called Shot",
    description = "Never misses. Consumes a Mark for double damage through Defense; unmarked foes take a scratch. Reaches as far as a bow.",
    flavor = "The Lodge calls the shot before it takes it. The calling is most of the skill.",
    sprite = "assets/items/ability_called_shot.png",
    type = "ability",
    tags = { "pierce", "physical" },
    class = "hunter",
    price = 390,
    unlockLevel = 7,
    activeAbility = {
        target = "enemy",
        range = 3,
        rangeFromAdjacent = { type = "weapon", tag = "bow" },
        minRange = 2,
        requiresSight = true,
        alwaysHits = true,
        speed = 4,
        cost = { stat = "stamina", amount = 8 },
        requiresAdjacent = { type = "weapon", tag = "bow" },
        damage = Curve.ramp(11, 21),
        effect = function(fx)
            local t = fx.target
            if not t then return end
            if fx.hasStatus(t, "status_mark") then
                fx.damage(t, { amount = fx.amount * 2, raw = true })
                fx.clearStatus(t, "status_mark")
            else
                fx.flatDamage(t, math.max(1, math.floor(fx.amount / 4)), { "pierce", "physical" })
            end
        end,
    },
}
