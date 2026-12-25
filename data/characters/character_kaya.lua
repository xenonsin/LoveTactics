-- Kaya, the hunter companion (temperance), and the answer to Gluttony at the head of the Hunter's Lodge
-- line (docs/story.md, "The Hunter's Lodge"). A woman, a gender-neutral name, the virtue buried and not
-- stamped: Kaya is Arabic kifaya -- sufficiency, "it is enough" -- the way Saber's name is patience and
-- Xin's is a trust (character_saber.lua, character_xin.lua). The models are Golden Kamuy's Asirpa and
-- Mononoke's San, who runs with wolves as Kaya runs with the one on her horn.
--
-- THE ANSWER TO THE GENERAL SHE FACES, but not her kin. Gula (character_general_gluttony.lua) is a Grand
-- Hunter who hunted the sacred past need and became the beast; Kaya is the hunter who never took past
-- need and so the wild never turned on her. Same craft, opposite answer: gluttony never stops,
-- temperance is the hunt that knows when to stop. She is the one hunter the curse can never claim -- proof
-- the beast is a choice, not a fate.
--
-- SHE IS RECRUITED AS A GUIDE, NOT A KILL. Unlike Xin or Saber she is never a boss objective: the
-- Lodge's board pushes the player deeper than any outsider can go, and Kaya and her wolf turn back the
-- wild that would swallow them, then she agrees to lead them to the beast at the wood's heart
-- (data/quests/the_guide.lua). So no `boss = true`: nothing ever fights her.
--
-- HER KIT IS TEMPERANCE MADE MECHANICAL, built around the Wolfsong Horn in the center
-- (data/items/utility/utility_wolfsong_horn.lua, already forged): a wolf fields itself at her side at the
-- first bell (data/traits/trait_wolf_companion.lua), and while it lives the horn's Quieting Howl ROOTS
-- the ring around her or the wolf -- "the hunt that knows when to stop" turned on the enemy. Read as
-- tactics against Gula: root the ring, break the long trade, and a heal-on-hit foe is starved rather
-- than fed.
--
-- TODO (see docs/story.md): the temperance-immunity fold-in -- Gula's hunger finding no purchase on Kaya
-- because there is nothing on her to eat -- is deferred with the general's devour mechanic it answers.
return {
    name = "Kaya",
    race = "human",
    tier = 2,
    sprite = "assets/chars/kaya.png",
    portrait = "assets/portraits/kaya.png", -- large VN portrait for conversations (falls back if missing)
    class = "hunter",
    -- The hunter root's posture (character_archer.lua): a bow keeps its distance and shoots from it.
    archetype = "skirmish",
    -- PERSONAL GROWTH (models/growth.lua): two points a level she keeps in any class, both of them on
    -- the shot. Temperance is not frailty -- she takes no more than the shot needs, and the answer to
    -- that over a career is that the shot needs less. Spent on one stat rather than spread, which is
    -- the same restraint said in how the points are allocated.
    personalGrowth = { damage = 2 },
    stats = {
        health = 66, mana = 20, stamina = 15,
        staminaRegen = 2,
        damage = 16, magicDamage = 0, -- a clean shot, and no more than the shot needs
        defense = 8, magicDefense = 8,
        movement = 4, -- she covers ground; the wild is hers
        speed = 5,
        -- Accuracy (docs/accuracy.md): skill raises Hit and Crit, luck raises Avoid and blunts an
        -- attacker's crit. Authored, and never grown -- these are what this body IS.
        skill = 9, luck = 5,
    },
    -- The 3x3 loadout grid (row-major); false = an empty cell. The Wolfsong Horn is the build-around in
    -- the center; a longbow to keep the distance a kiter needs, a Snare to stop
    -- what closes it anyway (Pinning Shot until 2026-12-24: a companion wears her kit at the level she
    -- joins at, and that was Hunter 11), and a potion for the long night in the wood.
    startingItems = {
        "weapon_iron_longbow", "ability_snare",         "consumable_healing_potion",
        false,                 "utility_wolfsong_horn", false,
        false,                 false,                   false,
    },
    defaultAction = "weapon_iron_longbow",
    -- THE TWO ITEMS THAT ARE THIS UNIT, named for the same reason every hall hero names them: a base
    -- class is met at their house's own posting on a floor now (models/errand.lua) and joins at that
    -- house's counter (models/vendor_visit.lua), and this is the pair its card is written from.
    signatureWeapon  = "weapon_iron_longbow",
    signatureAbility = "utility_wolfsong_horn",
    -- Basic tactics (models/ai.lua), the hunter root's own (character_archer.lua): a hunter picks off the
    -- wounded -- from the kept distance, spend the shot on the foe already closest to falling. The horn
    -- and the wolf carry her control themselves.
    ai = {
        -- HER BOUND RELIC (utility_wolfsong_horn): Root on every foe within two tiles of her or the
        -- wolf. Above the shot, because a rooted foe is what the shot wants -- and it asks only that
        -- something has closed to the howl's radius. Its own gates do the rest: it stays silent until
        -- the wolf has drawn blood, and for good once the wolf is gone (Combat.itemBlockReason), so
        -- this rule simply does not fire on a turn the horn has nothing to say.
        { priority = "high", act = "cast", item = "utility_wolfsong_horn",
          when = { subject = "any_foe", test = "within", value = 2 } },
        { priority = "high", act = "attack", targetPref = "lowest_hp",
          when = { subject = "foe_lowest_hp", test = "hp_pct_below", value = 0.5 } },
    },
}
