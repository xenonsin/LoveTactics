-- THE QUEST BOARD (2026-12-17): the city's front door, in the slot the Rift held (Building.GRID.city.gate).
-- The houses post work here; each posting opens a short map that always ends at a boss
-- (states/quest_board.lua, models/quest_board.lua). The Rift is parked behind the title screen's debug
-- column; its card is gone.
return {
    name = "Quest Board",
    order = 1,
    x = 490,
    y = 280,
    w = 300,
    h = 170,
    state = "quest_board",
    sprite = "assets/hub/quest_board.png", -- falls back to its name plate until art lands
    description = "Every house posts its work here, and the hardest of it is the story.",
    unlockPrestige = 1,
}
