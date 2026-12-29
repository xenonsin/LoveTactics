-- QUICK DELVE: the condensed run (models/delve.lua) with nothing kept, for testing the loop.
--
-- A test bench rather than a campaign. Pick four of the authored cast (the avatar does not walk); every
-- body starts at level 1 in its blueprint's own kit, the run is the rift's eight floors of doors, and
-- when it ends (a climb or a wipe) the screen comes back to the pick with the result and nothing
-- written to disk. The next run builds a fresh player, so gear, gold, relics and levels all reset.
--
-- What is deliberately NOT here: any persistence -- no Renown, no class ranks, no roster that outlives
-- a run. That design is still being argued (memory: goal-wizardry-roguelike-with-meta); this is the
-- bench it is argued on.
--
-- Headless on purpose: states/quick_delve.lua is the screen, and tests/quick_delve_spec.lua drives this.
local Player = require("models.player")
local Character = require("models.character")
local Delve = require("models.delve")

local QuickDelve = {}

-- The cast a company is picked from, in the order the screen lists them. The avatar is left out on
-- purpose: Descent.party seats it only when it is on the roster, so without it four picks fill the party.
QuickDelve.CAST = {
    "character_rowan", "character_xin", "character_gyeom", "character_kaya",
    "character_clem", "character_ren", "character_saber",
}
QuickDelve.PICK = 4 -- Descent.PARTY_MAX

-- A fresh player that is never saved (`ephemeral`, read by Player.save). The flags a played prologue
-- sets come from prologue.skip, so the run screens find the city they expect; its finds and gold are
-- then thrown away and the roster rebuilt from the blueprints: the picked ids and nobody else, each at
-- level 1 in its starting kit. The run deals no Stranger: the whole cast was on offer at the fire (start).
function QuickDelve.newPlayer(ids, seed)
    local player = Player.new()
    player.seed = seed or os.time()
    player.ephemeral = true
    player.saveFile = nil
    require("states.prologue").skip(player)
    local joins = require("models.conversation").pendingJoins
    if joins then for i = #joins, 1, -1 do joins[i] = nil end end

    player.roster = {}
    for _, id in ipairs(ids or {}) do
        player.roster[#player.roster + 1] = Character.instantiate(id)
    end
    -- The prologue's purse and finds: a run starts with nothing but the kit.
    -- (rawset: `gold` is a view onto the coin stack in these lists, Player.bindGold.)
    rawset(player, "stash", {})
    rawset(player, "pack", {})
    Player.restore(player)
    return player
end

-- Build the player and begin the run. Returns the player; its `descentRun` is the run.
function QuickDelve.start(ids, seed)
    seed = seed or os.time()
    local player = QuickDelve.newPlayer(ids, seed)
    local d = Delve.begin(player, seed, ids)
    -- NO STRANGER (2026-12-28, the author: "Remove the recruitment rooms since they're all unlocked at the
    -- start"). The whole cast is on offer at the fire, so a run deals no companion to recruit.
    if d and d.delve then d.delve.companion = nil end
    return player
end

-- How a finished run reads on the pick screen: the deepest floor reached (as a delve floor, 1-8) and
-- how it ended. nil when no run has finished.
function QuickDelve.result(player)
    if not player or player.descentRun then return nil end
    local tier = player.deepest or 0
    local floor = 1
    for n = 1, Delve.FLOORS or 8 do
        if Delve.tierOf(n) <= tier then floor = n end
    end
    -- Delve.wipe leaves `pendingRout` (the floor the company fell on) for the city's notice.
    return { floor = floor, wiped = player.pendingRout ~= nil }
end

return QuickDelve
