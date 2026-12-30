-- Conversation authored inline (English); localization ids (`tag`) are stamped by
-- tools/extract_strings.lua and must not be hand-edited. See models/conversation.lua.
-- This header survives a re-stamp: the tool reads the leading run of `--` lines back off disk and
-- re-emits it (tools/extract_strings.lua, `headerLines`). A comment further DOWN the file does not.
--
-- Played the first time two doors stand side by side on Act 0's floor one (room 2; states/delve.lua's
-- update, `forkScene` in states/prologue.lua's runDoors). The door labels already say what is behind
-- them, so the scene says only the one thing the screen does not: the door not taken waits for the next
-- room (Delve.authoredDoors). The rift's own doors do not, and its first door screen says so once.
--
-- One line, the author's to write (review prologue_doors_r2, row p-forkline).
return {
    title = "Two Doors",
    cast  = { "character_rowan", "character_avatar" },

    script = {
        { "character_rowan", "PLACEHOLDER -- pick a door; the other one will still be here after.", tag = 1 },
    },
}
