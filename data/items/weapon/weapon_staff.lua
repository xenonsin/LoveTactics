-- The staff archetype: a staff swaps the holder's Wait into Focus (docs/weapons.md) -- end the turn
-- without attacking to recover mana instead, at a steep slice of the timeline. See Combat.waitBehavior
-- / Combat.focus; it is the same mechanism a shield uses to swap Wait into Defend, and the reason
-- data/items/utility/utility_focus_stone.lua exists as a charm for anyone who wants Focus without a staff.
--
-- That swap IS the weapon. A caster's real constraint is mana, not damage, and a staff is what lets a
-- mage refill it from the field instead of walking back to town -- at the price of a turn spent doing
-- nothing else. The staff's own strike is a deliberate afterthought: adjacent, magical, and feeble,
-- there so a mage backed into a corner is never entirely disarmed.
--
-- The Arcanum's entry-rank staff. data/items/weapon/weapon_parasitic_staff.lua is the same family taken
-- further: it refills mana ON THE HIT rather than only on Focus.
local Curve = require("models.curve")

return {
    name = "Staff",
    description = "Replaces Wait with Focus: end your turn to recover mana.",
    flavor = "The Arcanum's first staff. A mage's real constraint was never damage.",
    sprite = "assets/items/staff.png",
    type = "weapon",
    tags = { "staff", "magical", "melee" }, -- magical: routes through magicDamage / magicDefense
    class = "mage",
    price = 80,
    unlockLevel = 0, -- the family base: worn at class level 0 (tools/grade_report.lua anchors)
    -- The Focus swap: mana recovered per Focus, and the time it costs. Both climb with the forge --
    -- an upgraded staff meditates deeper, not faster.
    waitBehavior = { kind = "focus", mana = Curve.ramp(8, 18), speed = 10 },
    activeAbility = {
        target = "enemy",
        range = 1, -- adjacent only: a staff is not a wand
        speed = 4,
        cost = { stat = "stamina", amount = 6 }, -- stamina, so a cornered mage can always swing it
        damage = Curve.ramp(4, 14), -- feeble on purpose: the Focus swap is the weapon
        effect = function(fx)
            fx.damage(fx.target)
        end,
    },
}
