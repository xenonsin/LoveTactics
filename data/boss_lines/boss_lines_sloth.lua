-- WHAT THIS GENERAL SAYS ON A REPEAT MEETING (models/boss_lines.lua). The AUTHOR writes these;
-- every "[Placeholder: ...]" is an unwritten line, shown in game as it stands. The first meeting
-- plays the circle's authored scene and is not in this bank.
--
-- Each slot is a list said in order, wrapping. Add as many lines to a slot as you like.
return {
    title = "Sloth",
    speaker = "character_general_sloth",
    meet = {
        "[Placeholder: Sloth, a repeat meeting 1]",
        "[Placeholder: Sloth, a repeat meeting 2]",
        "[Placeholder: Sloth, a repeat meeting 3]",
    },
    afterLoss = {
        "[Placeholder: Sloth, the company died here last time 1]",
        "[Placeholder: Sloth, the company died here last time 2]",
    },
    afterWin = {
        "[Placeholder: Sloth, the company has won here before 1]",
        "[Placeholder: Sloth, the company has won here before 2]",
    },
    -- A line about a companion in the company, said once per companion.
    brought = {
        character_gyeom = { "[Placeholder: Sloth, about Gyeom]" },
        character_clem = { "[Placeholder: Sloth, about Clem]" },
        character_ren = { "[Placeholder: Sloth, about Ren]" },
        character_saber = { "[Placeholder: Sloth, about Saber]" },
        character_kaya = { "[Placeholder: Sloth, about Kaya]" },
    },
}
