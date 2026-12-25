-- Feather Boots: tread so light that traps never spring underfoot. A passive keyed off the "ignore
-- traps" tag, which Combat.ignoresTraps scans for at the trap chokepoint (Combat.enterTile) -- so the
-- wearer crosses any trap unharmed, whether it walked, was shoved, or was conjured onto one. Hazards
-- (fire, quicksand) still bite: the boots dodge blades, not the ground itself.
return {
    name = "Feather Boots",
    description = "Traps never spring underfoot. Yours or the enemy's.",
    flavor = "They dodge blades, not the ground itself. Quicksand remains unimpressed.",
    sprite = "assets/items/feather_boots.png",
    type = "utility",
    tags = { "boots", "ignore traps" },
    class = "rogue",
    unlockLevel = 0, -- pinned: in Clem's kit from the day she joins (Grade.SLOT_PINS)
    -- footwear; the traps that do not spring are the wake
    bonus = { movement = 1 },
}
