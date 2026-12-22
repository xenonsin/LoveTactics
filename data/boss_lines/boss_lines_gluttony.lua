-- WHAT THIS GENERAL SAYS ON A REPEAT MEETING (models/boss_lines.lua). The AUTHOR writes these;
-- every "[Placeholder: ...]" is an unwritten line, shown in game as it stands. The first meeting
-- plays the circle's authored scene and is not in this bank.
--
-- Each slot is a list said in order, wrapping. Add as many lines to a slot as you like.
return {
    title = "Gluttony",
    speaker = "character_general_gluttony",
    meet = {
        "[Placeholder: Gluttony, a repeat meeting 1]",
        "[Placeholder: Gluttony, a repeat meeting 2]",
        "[Placeholder: Gluttony, a repeat meeting 3]",
    },
    afterLoss = {
        "[Placeholder: Gluttony, the company died here last time 1]",
        "[Placeholder: Gluttony, the company died here last time 2]",
    },
    afterWin = {
        "[Placeholder: Gluttony, the company has won here before 1]",
        "[Placeholder: Gluttony, the company has won here before 2]",
    },
    -- A line about a companion in the company, said once per companion.
    brought = {
        character_gyeom = { "[Placeholder: Gluttony, about Gyeom]" },
        character_clem = { "[Placeholder: Gluttony, about Clem]" },
        character_ren = { "[Placeholder: Gluttony, about Ren]" },
        character_saber = { "[Placeholder: Gluttony, about Saber]" },
        character_kaya = { "[Placeholder: Gluttony, about Kaya]" },
    },
}
