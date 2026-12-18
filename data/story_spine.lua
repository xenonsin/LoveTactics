-- THE STORY SPINE: one story posting per tier, in order (2026-12-17, the quest board's return). Beating
-- tier N's story posting opens tier N+1 for every house; an ordinary posting can be farmed at any open
-- tier and opens nothing (models/quest_board.lua). Every companion recruit is a story quest.
--
-- An entry is { house, quest? , name? }:
--   house   the vendor id that posts it.
--   quest   an authored quest blueprint (data/quests/...): its objective is the boss, its biome the
--           ground, its rewardCharacter / rewardGold / outro what finishing it pays and plays.
--   name    the card's title, when there is no quest to take one from.
-- An entry with no quest is that tier's authored stair boss on its circle's ground (QuestRun.boss).
--
-- THIS IS A FIRST CUT, laid out by machine for the author to rearrange: each companion's quest sits on
-- the first tier of the circle whose ground its blueprint is set on (forest = Gluttony, cave = Greed,
-- desert = Envy, volcanic = Wrath, tundra = Sloth), and every other tier posts its own boss through the
-- circle's house. Reordering this list is the whole of re-cutting the story.
return {
    [1] = { house = "arcanum", quest = "quest_arcanum_slot_01" },             -- Gyeom
    [2] = { house = "hunters_lodge" },
    [3] = { house = "cathedral" },
    [4] = { house = "cathedral" },
    [5] = { house = "undercroft", quest = "quest_undercroft_slot_01" },       -- Clem
    [6] = { house = "undercroft" },
    [7] = { house = "alchemist", quest = "quest_alchemist_slot_01" },         -- Ren
    [8] = { house = "alchemist" },
    [9] = { house = "colosseum", quest = "quest_colosseum_slot_01" },         -- Saber
    [10] = { house = "colosseum" },
    [11] = { house = "hunters_lodge", quest = "quest_hunters_lodge_slot_01" }, -- Kaya
    [12] = { house = "bastion" },
    [13] = { house = "arcanum" },
    [14] = { house = "arcanum" },
    [15] = { house = "bastion", name = "The Hollow Crown" },
}
