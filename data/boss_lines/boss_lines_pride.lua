-- WHAT THIS GENERAL SAYS ON A REPEAT MEETING (models/boss_lines.lua). The AUTHOR writes these;
-- every "[Placeholder: ...]" is an unwritten line, shown in game as it stands. The first meeting
-- plays the circle's authored scene and is not in this bank.
--
-- Each slot is a list said in order, wrapping. Add as many lines to a slot as you like.
return {
    title = "Pride",
    speaker = "character_general_pride",
    meet = {
        "[Placeholder: Pride, a repeat meeting 1]",
        "[Placeholder: Pride, a repeat meeting 2]",
        "[Placeholder: Pride, a repeat meeting 3]",
    },
    afterLoss = {
        "[Placeholder: Pride, the company died here last time 1]",
        "[Placeholder: Pride, the company died here last time 2]",
    },
    afterWin = {
        "[Placeholder: Pride, the company has won here before 1]",
        "[Placeholder: Pride, the company has won here before 2]",
    },
    -- A line about a companion in the company, said once per companion.
    brought = {
        character_gyeom = { "[Placeholder: Pride, about Gyeom]" },
        character_clem = { "[Placeholder: Pride, about Clem]" },
        character_ren = { "[Placeholder: Pride, about Ren]" },
        character_saber = { "[Placeholder: Pride, about Saber]" },
        character_kaya = { "[Placeholder: Pride, about Kaya]" },
    },
}
