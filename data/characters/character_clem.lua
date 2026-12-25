-- Clem, the rogue companion (charity), and the answer to Greed at the head of the Undercroft's line
-- (docs/story.md, "The Undercroft"). A woman, a gender-neutral name, the virtue buried and not stamped:
-- Clem is Latin clementia -- mercy, clemency, the power to release a debt or a sentence -- the one
-- companion root drawn from the West rather than the East, and it reads as a plain nickname, hard as a
-- blade with mercy underneath (the way Saber's name is patience, Kaya's is enough, Ren's is humaneness).
--
-- THE ANSWER TO THE GENERAL SHE FACES, but not her kin. Aurea (character_general_greed.lua) pacted never
-- to owe again -- to be the one everyone owes, forever. Clem was the Bank's own finest blade until she
-- broke on a contract she could not fulfil, and turned the craft around: she now cancels debt, burns
-- notes, spirits the ruined away. The collector became the jubilee. Like Kaya and Ren she shares no
-- origin with the general; she is simply the one who would not keep calling it normal.
--
-- HER ANSWER IS NOT AN IMMUNITY, IT IS TEMPO (docs/story.md flags this departure). Greed is a contest
-- over a resource, so the foil is a contest: Aurea BUYS time out of her hoard; Clem MINTS it and gives it
-- away. Her Borrowed Time (data/items/weapon/weapon_borrowed_time.lua) turns a kill into the whole party's
-- speed and keeps none. She is the party's tempo, not its shield -- you could win without her, only slower.
--
-- The loop IS the character: bleed and grit to soften (the dagger, Cheap Shot) -> mercy-stroke to kill
-- (Borrowed Time) -> the whole party hastes -> act again. The Stalker's Mantle is her engage (a critical
-- from cover); the smoke bomb is her way out of the middle of the board she strikes into.
--
-- `boss = true` gives the recruit fight its integrity (immune to execute + Charm); best her and she is
-- yours (Player.recruit), exactly as the Cathedral keeps Xin and the Colosseum keeps Saber. Inert once
-- she is an ally.
--
-- TODO (see docs/story.md): her flaw -- she forgives every debt but her own -- and the Borrowed Time's
-- slot-8 keep-the-tempo second form are deferred with the mid-line.
return {
    name = "Clem",
    race = "human",
    tier = 2,
    sprite = "assets/chars/clem.png",
    portrait = "assets/portraits/clem.png", -- large VN portrait for conversations (falls back if missing)
    class = "rogue",
    boss = true,
    -- The rogue root's posture (character_rogue.lua): a glass-cannon skirmisher keeps the distance she
    -- opened the wound from. She finishes; she does not stand and trade.
    archetype = "skirmish",
    -- The rogue base (character_rogue.lua) with the fixer's edge: harder hand, thinner stamina, faster
    -- regen, a point more speed. The magic side is the base's UNTOUCHED, which is the companion
    -- convention (Rowan holds the knight base's 15/4). It used to read 0/0, and zero is not "she is a
    -- knife", it is an EQUIP GATE: class never gates gear (docs/classes.md -- anyone can carry
    -- anything), so an empty pool silently made every mana-costed item unusable on her. Her whole loop
    -- is stamina (kris 5, Borrowed Time 8, the shadow kit 4 each -- which is what the 17/+3 buys), and
    -- the rogue growth table grows neither mana nor magicDamage, so this is a floor she never climbs.
    -- PERSONAL GROWTH (models/growth.lua): two points a level she keeps in any class. The fixer's edge
    -- and the wind to keep using it -- her whole loop is stamina (the note above says so) and her whole
    -- job is opening the wound. Nothing defensive: she must never be caught, not survive being caught.
    personalGrowth = { damage = 1, stamina = 1 },
    stats = {
        health = 54, mana = 8, stamina = 17,
        staminaRegen = 3,
        damage = 18, magicDamage = 3, -- high, fragile: the fixer who must never be caught
        defense = 8, magicDefense = 8,
        movement = 4,
        speed = 6, -- the fastest hand on the floor
        -- Accuracy (docs/accuracy.md): skill raises Hit and Crit, luck raises Avoid and blunts an
        -- attacker's crit. Authored, and never grown -- these are what this body IS.
        skill = 6, luck = 8,
    },
    -- The 3x3 loadout grid (row-major); false = an empty cell. Borrowed Time is the build-around in the
    -- center; the dagger's Bleed and Cheap Shot's Blind soften a foe into the band the mercy-stroke lands
    -- in, the Stalker's Mantle makes her opening blow from cover a critical, and the smoke is how she gets
    -- back out. Rebuilt 2026-12-24: she joins at level 0 and the Envenomed Kris (Alchemist 14), Shadow
    -- Strike (Assassin 9) and Shadow Step (Rogue 12) were pieces she could not wear; they stay where they
    -- are graded, for her to grow into.
    startingItems = {
        "weapon_iron_dagger",    "armor_stalkers_mantle", "consumable_smoke_bomb",
        "ability_cheap_shot",    "weapon_borrowed_time",  "utility_feather_boots",
        false,                   false,                   false,
    },
    defaultAction = "weapon_iron_dagger",
    -- THE TWO ITEMS THAT ARE THIS UNIT, named for the same reason every hall hero names them: a base
    -- class is met at their house's own posting on a floor now (models/errand.lua) and joins at that
    -- house's counter (models/vendor_visit.lua), and this is the pair its card is written from.
    signatureWeapon  = "weapon_borrowed_time",
    signatureAbility = "armor_stalkers_mantle",
    -- Basic tactics (models/ai.lua), the rogue root's own (character_rogue.lua): spend the strike on the
    -- foe already closest to falling. Naming no weapon is deliberate -- she carries two, and the scorer
    -- picks between the kris and Borrowed Time rather than a rule pinning the lesser one.
    ai = {
        -- HER BOUND RELIC (weapon_borrowed_time): its damage climbs with the mark's MISSING health, so
        -- it is the one blade that is worth more the closer the thing is to falling -- and every third
        -- kill it collects hands the whole party Haste. Deeper than the rule under it on purpose: above
        -- two fifths the ordinary strike is the better trade, below it nothing she carries is.
        { priority = "high", act = "attack", item = "weapon_borrowed_time", targetPref = "lowest_hp",
          when = { subject = "foe_lowest_hp", test = "hp_pct_below", value = 0.4 } },
        { priority = "high", act = "attack", targetPref = "lowest_hp",
          when = { subject = "foe_lowest_hp", test = "hp_pct_below", value = 0.5 } },
    },
}
