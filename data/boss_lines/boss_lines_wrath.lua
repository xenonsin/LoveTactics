-- WHAT THIS GENERAL SAYS ON A REPEAT MEETING (models/boss_lines.lua). The AUTHOR writes these;
-- every "[Placeholder: ...]" is an unwritten line, shown in game as it stands. The first meeting
-- plays the circle's authored scene and is not in this bank.
--
-- Each slot is a list said in order, wrapping. Add as many lines to a slot as you like.
return {
    title = "Wrath",
    speaker = "character_general_wrath",
    meet = {
        "[Placeholder: Wrath, a repeat meeting 1]",
        "[Placeholder: Wrath, a repeat meeting 2]",
        "[Placeholder: Wrath, a repeat meeting 3]",
    },
    afterLoss = {
        "[Placeholder: Wrath, the company died here last time 1]",
        "[Placeholder: Wrath, the company died here last time 2]",
    },
    afterWin = {
        "[Placeholder: Wrath, the company has won here before 1]",
        "[Placeholder: Wrath, the company has won here before 2]",
    },
    -- A line about a companion in the company, said once per companion.
    brought = {
        character_gyeom = { "[Placeholder: Wrath, about Gyeom]" },
        character_clem = { "[Placeholder: Wrath, about Clem]" },
        character_ren = { "[Placeholder: Wrath, about Ren]" },
        character_saber = { "[Placeholder: Wrath, about Saber]" },
        character_kaya = { "[Placeholder: Wrath, about Kaya]" },
    },
}
