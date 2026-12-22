-- WHAT THIS GENERAL SAYS ON A REPEAT MEETING (models/boss_lines.lua). The AUTHOR writes these;
-- every "[Placeholder: ...]" is an unwritten line, shown in game as it stands. The first meeting
-- plays the circle's authored scene and is not in this bank.
--
-- Each slot is a list said in order, wrapping. Add as many lines to a slot as you like.
return {
    title = "The Hollow Crown",
    speaker = "character_demon_lord",
    meet = {
        "[Placeholder: The Hollow Crown, a repeat meeting 1]",
        "[Placeholder: The Hollow Crown, a repeat meeting 2]",
        "[Placeholder: The Hollow Crown, a repeat meeting 3]",
    },
    afterLoss = {
        "[Placeholder: The Hollow Crown, the company died here last time 1]",
        "[Placeholder: The Hollow Crown, the company died here last time 2]",
    },
    afterWin = {
        "[Placeholder: The Hollow Crown, the company has won here before 1]",
        "[Placeholder: The Hollow Crown, the company has won here before 2]",
    },
    -- A line about a companion in the company, said once per companion.
    brought = {
        character_gyeom = { "[Placeholder: The Hollow Crown, about Gyeom]" },
        character_clem = { "[Placeholder: The Hollow Crown, about Clem]" },
        character_ren = { "[Placeholder: The Hollow Crown, about Ren]" },
        character_saber = { "[Placeholder: The Hollow Crown, about Saber]" },
        character_kaya = { "[Placeholder: The Hollow Crown, about Kaya]" },
    },
}
