-- Solvent Rod: Ren's signature weapon (2026-12-24, the author's pick on the Act 0 review). A wand bolt
-- that washes one blessing off the foe it hits.
--
-- WHY IT EXISTS. Ren joins at Alchemist 0, and the Vitriol Wand she used to walk in with needs 13, so the
-- class-level equip gate refused her own signature. A weaker Vitriol Wand (a smaller Acid) was refused
-- too: a low piece must DO something different, not be the deep one smaller. So this is a different
-- verb on the same trade -- the Vitriol Wand eats the foe's armour; the rod unmakes what was CAST on it
-- (Regeneration, a barrier, Blessing) -- and the Vitriol Wand stays at 13 as a piece she grows into.
--
-- Built on fx.dispelUnit, the same strip the inquisitor's The Question and Sentence use; the difference
-- is the payoff. Those take the blessing for themselves or scale a blow off it; this only denies it.
-- Damage sits under a plain wand's for the same reason the Vitriol Wand's does: the strip is the point.
local Curve = require("models.curve")

return {
    name = "Solvent Rod",
    description = "Strips one blessing from the foe it hits.",
    flavor = "Whatever they prayed for, it comes off with a little scrubbing.",
    sprite = "assets/items/weapon_solvent_rod.png",
    type = "weapon",
    tags = { "wand", "magical", "acid", "ranged" },
    class = "alchemist",
    unlockLevel = 0, -- pinned: Ren's signature, worn from the day she joins (Grade.SLOT_PINS)
    activeAbility = {
        target = "enemy",
        range = 3,
        requiresSight = true, -- a bolt needs a clear line, as every wand's does
        speed = 3,
        cost = { stat = "mana", amount = 5 },
        damage = Curve.ramp(4, 14), -- under a plain wand's: what it washes off is the point
        effect = function(fx)
            local t = fx.target
            if not t then return end
            fx.damage(t)
            if t.alive then fx.dispelUnit(t, 1) end
        end,
    },
}
