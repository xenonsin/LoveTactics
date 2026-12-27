-- The item form of the Knight's Oathward: a warden's plate that binds its wearer to the same vow --
-- soak the first blow each turn on an adjacent ally. Any character who wears it becomes a guardian.
-- A knight-class chestpiece, sold at the Bastion; solid steel, so it is a shield in both senses.
local Curve = require("models.curve")

return {
    name = "Warden's Oath",
    description = "Takes the first hit each turn on an adjacent ally in their place, and adds what it took to your barrier.",
    flavor = "The Bastion will sell the vow to anyone. Keeping it is not included in the price.",
    sprite = "assets/items/wardens_oath.png",
    type = "armor",
    tags = { "plate" },
    class = "sentinel", -- the Intercept mechanic itself -- soak the blow aimed at the ally beside you
    unlockLevel = 10,
    -- THE SENTINEL'S RAMPART (docs/engines.md, 2026-11-18): a blow taken for an ally banks as barrier.
    traits = { "trait_oathward", "trait_guard_barrier" },
    bonus = { defense = Curve.ramp(6, 16), movement = -1 },
    resist = { physical = 2 },
}
