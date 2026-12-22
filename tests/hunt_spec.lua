-- QUESTS ARE HUNTS (docs/hunts.md, models/hunt.lua): a posting is walked on the overworld with the quarry
-- at the far end; the quarry is a lock the posting names; a lost hunt keeps what it found and records
-- what the fight showed; a win always drops a key and levels the company only the first time.

local Hunt = require("models.hunt")
local QuestRun = require("models.quest_run")
local Player = require("models.player")
local Character = require("models.character")
local Item = require("models.item")
local Save = require("models.save")
local Descent = require("models.descent")
local Overworld = require("models.overworld")

local function company(seed)
    local p = Player.new()
    p.seed = seed or 99
    p.descentRun = nil
    p.roster = { Character.instantiate("character_avatar") }
    return p
end

local function hunt(tier, seed)
    local p = company(seed)
    local run = QuestRun.begin(p, QuestRun.testPosting(tier or 1), seed or 5)
    return p, run, Hunt.floor(run, p)
end

-- A stand-in for the board: enough of a combat for the hunt's own reads.
local function fakeCombat(quarry, hp, max)
    local u = { side = "enemy", alive = true, char = { id = quarry, name = "Q",
        stats = { health = { current = hp, max = max } } } }
    return { units = { u }, hunt = { quarry = quarry } }, u
end

return {
    { name = "postings are hunts, and the hunting ground is a rift floor with one end: the quarry", fn = function()
        assert(Hunt.ON == true, "postings walk the overworld")
        for tier = 1, 15 do
            local p, run, q = hunt(tier, 10 + tier)
            assert(q.hunt == true and q.huntRun == run, "tier " .. tier .. ": the descriptor is a hunt")
            local objs = q.map.objectives
            assert(#objs == 1 and objs[1] == q.map.objective, "tier " .. tier .. ": one end and no errand or ward")
            local quarry = Hunt.quarryOf(run)
            assert(quarry and Character.defs[quarry], "tier " .. tier .. ": the quarry is a real body")
            assert(objs[1].hunt.quarry == quarry, "tier " .. tier .. ": the end names its quarry")
            assert(objs[1].hunt.run == p.descentRun, "tier " .. tier .. ": ...and the run its damage rides on")
            assert(q.map.dropCount == nil, "tier " .. tier .. ": no hole to a floor below")
            assert(q.map.exitAtStart == true, "tier " .. tier .. ": the way out stands where the company walked in")
            assert(q.spawnFloor == false and q.dangerLevel == Player.companyLevel(p),
                "tier " .. tier .. ": the enemy follows the company")
            local camps = q.map.guarantee.rest.count
            assert(camps >= Hunt.CAMPS.min and camps <= Hunt.CAMPS.max, "tier " .. tier .. ": one or two camps")
            for _, k in ipairs(q.map.guaranteeKinds) do
                assert(k ~= "hoist" and k ~= "mule", "tier " .. tier .. ": no send-up stop on a hunt")
            end
            assert(p.descentRun.hunt and p.descentRun.hunt.posting == run.posting,
                "tier " .. tier .. ": the run carries what a resume rebuilds the ground from")
        end
    end },

    { name = "the board a hunt generates holds its quarry, a way out, and one or two camps", fn = function()
        local pool = { { kind = "combat", weight = 5 }, { kind = "rest", weight = 5 },
            { kind = "hoist", weight = 5 }, { kind = "cache", weight = 1 } }
        for seed = 1, 12 do
            local _, _, q = hunt(1 + seed % 15, seed)
            local mp = q.map
            local grid = Overworld.generate({
                seed = seed, biome = mp.biome, cols = mp.cols, rows = mp.rows, keyCount = mp.keyCount,
                objective = mp.objective, objectives = mp.objectives,
                encounterCount = { min = 8, max = 11 }, encounters = Hunt.poolFor(pool),
                combatBudget = mp.combatBudget, guaranteeKinds = mp.guaranteeKinds, guarantee = mp.guarantee,
                exitAtStart = true, ascent = true,
            })
            local rests, ascents, objectives = 0, 0, 0
            for y = 1, grid.rows do
                for x = 1, grid.cols do
                    local e = grid.cells[y][x].encounter
                    if e and e.kind == "rest" then rests = rests + 1 end
                    if e and e.kind == "ascent" then ascents = ascents + 1 end
                    if e and e.kind == "objective" then objectives = objectives + 1 end
                    assert(not (e and e.kind == "hoist"), "seed " .. seed .. ": the pool's hoist was filtered out")
                end
            end
            assert(rests >= 1 and rests <= mp.guarantee.rest.count, "seed " .. seed .. ": " .. rests .. " camps")
            assert(ascents == 1, "seed " .. seed .. ": one way out")
            assert(objectives == 1, "seed " .. seed .. ": one quarry")
        end
    end },

    { name = "every quarry on the board names at least one lock, and an authored list wins", fn = function()
        for tier = 1, 15 do
            local run = QuestRun.new(QuestRun.testPosting(tier), 3)
            local quarry, boss = Hunt.quarryOf(run)
            local locks = Hunt.locks(quarry, boss)
            assert(#locks >= 1, "tier " .. tier .. ": " .. tostring(quarry) .. " names no lock")
            for _, l in ipairs(locks) do
                assert(not l:find("%d"), "tier " .. tier .. ": a lock is named, never numbered: " .. l)
            end
        end
        local def = Character.defs["character_the_sated"]
        local saved = def.locks
        def.locks = { "Eats the fallen" }
        local ok, err = pcall(function()
            local l = Hunt.locks("character_the_sated")
            assert(#l == 1 and l[1] == "Eats the fallen", "the authored list is the list")
        end)
        def.locks = saved
        assert(ok, err)
        local has = false
        for _, l in ipairs(Hunt.locks("character_the_sated")) do
            if l == "Flees when hurt" then has = true end
        end
        assert(has, "a quarry that flees says so on the posting")
    end },

    { name = "a fleeing quarry breaks off at its share of health, once, and carries the damage in", fn = function()
        assert(Hunt.fleeShare("character_the_sated") == 0.5, "the Sated flees at half health")
        assert(Hunt.fleeShare("character_avatar") == nil, "a body without the trait never flees")
        local combat, u = fakeCombat("character_the_sated", 80, 100)
        combat.hunt.fleeBelow = 0.5
        assert(not Hunt.checkFlee(combat), "above the share it stands")
        u.char.stats.health.current = 50
        assert(Hunt.checkFlee(combat), "at the share it breaks off")
        assert(u.alive == false and combat.fled == u and combat.hunt.fledShare == 0.5, "it left the board")
        assert(not Hunt.checkFlee(combat), "and only once")

        local run = { quarryShare = 0.5, quarryFled = true }
        local c2, u2 = fakeCombat("character_the_sated", 100, 100)
        Hunt.prepareCombat(c2, { quarry = "character_the_sated", run = run })
        assert(u2.char.stats.health.current == 50, "the damage it fled with is still on it")
        assert(c2.hunt.fleeBelow == nil, "a quarry that already fled stands its ground")
        local c3 = fakeCombat("character_the_sated", 100, 100)
        Hunt.prepareCombat(c3, { quarry = "character_the_sated", run = {} })
        assert(c3.hunt.fleeBelow == 0.5, "the first fight may flee")
    end },

    { name = "a fight against the quarry records what it showed, and the posting reads it back", fn = function()
        local p = company()
        assert(#Hunt.knowledgeLines(p, "character_the_sated") == 0, "nothing known before a hunt")
        local combat, u = fakeCombat("character_the_sated", 40, 100)
        u.castSeen = { ability_retch = true }
        u.weakSeen = { slash = true }
        Hunt.recordFight(p, "character_the_sated", combat, "loss")
        local e = p.huntLog["character_the_sated"]
        assert(e.attempts == 1 and e.wins == 0 and e.low == 0.4, "one attempt, brought to 40%")
        local text = table.concat(Hunt.knowledgeLines(p, "character_the_sated"), " | ")
        assert(text:find("1 attempt"), text)
        assert(text:find(Item.defs.ability_retch.name, 1, true), "the ability it used is named: " .. text)
        assert(text:find("slash"), "the weakness it showed is named: " .. text)
        assert(text:find("40%%"), "how far it was brought down is named: " .. text)
        assert(Hunt.levels(p, "character_the_sated"), "an unbeaten quarry levels the company")
        Hunt.recordFight(p, "character_the_sated", fakeCombat("character_the_sated", 0, 100), "win")
        assert(e.attempts == 2 and e.wins == 1, "the win is counted")
        assert(not Hunt.levels(p, "character_the_sated"), "a quarry brought down never levels the company twice")
    end },

    { name = "a win always drops at least one of the quarry's own pieces", fn = function()
        local q = "character_the_sated"
        local drops = Character.defs[q].drops
        assert(Hunt.guaranteeKey(q, { drops[2] }, 1, 1) == nil, "one already fell: nothing added")
        local seen = {}
        for s = 1, 40 do
            local k = Hunt.guaranteeKey(q, { "weapon_nothing" }, s, 1)
            assert(k and Item.defs[k], "a key is picked")
            local own = false
            for _, id in ipairs(drops) do if id == k then own = true end end
            assert(own, "the key is the quarry's own piece")
            seen[k] = true
        end
        local n = 0
        for _ in pairs(seen) do n = n + 1 end
        assert(n > 1, "the pick moves with the seed")
        assert(Hunt.guaranteeKey(q, {}, 7, 2) == Hunt.guaranteeKey(q, {}, 7, 2), "the same seed, the same key")
        assert(Hunt.guaranteeKey("character_avatar", {}, 1, 1) == nil, "a body with no drops pays no key")
    end },

    { name = "a lost hunt keeps what it found, pays nothing, levels nobody, and counts no trip", fn = function()
        local p, run = hunt(1, 4)
        assert(Player.packOpen(p), "the bag is open on a hunt")
        local trips = p.tripsCounted or 0
        Player.grantItem(p, "ability_retch")
        QuestRun.lose(p, run)
        assert(p.descentRun == nil and p.questRun == nil, "the hunt is closed")
        local kept = false
        for _, it in ipairs(p.stash or {}) do
            if it.id == "ability_retch" then kept = true end
        end
        assert(kept, "the find came home onto the shelf")
        assert((p.questsWon or 0) == 0, "no level")
        assert((p.tripsCounted or 0) == trips, "no trip")
    end },

    { name = "a quarry already brought down pays without levelling the company again", fn = function()
        local p, run = hunt(1, 6)
        QuestRun.complete(p, run, { noLevel = true })
        assert((p.questsWon or 0) == 0, "noLevel: the company stays where it was")
        local p2, run2 = hunt(1, 7)
        QuestRun.complete(p2, run2)
        assert(p2.questsWon == 1, "a first kill levels it")
    end },

    { name = "the hunt log and a hunt in progress survive a save", fn = function()
        local p, run = hunt(1, 8)
        Hunt.recordFight(p, "character_the_sated", fakeCombat("character_the_sated", 30, 100), "loss")
        p.descentRun.quarryShare, p.descentRun.quarryFled = 0.3, true
        local back = Save.restore(Save.snapshot(p))
        local e = back.huntLog and back.huntLog["character_the_sated"]
        assert(e and e.attempts == 1 and e.low == 0.3, "the log came back")
        local d = back.descentRun
        assert(d and d.hunt and d.hunt.posting and d.hunt.posting.id == run.posting.id, "the hunt's posting came back")
        assert(d.hunt.seed == run.seed, "...and its seed")
        assert(d.quarryShare == 0.3 and d.quarryFled == true, "...and the quarry's carried damage")
        local rebuilt = Hunt.floor(QuestRun.new(d.hunt.posting, d.hunt.seed), back, d)
        assert(rebuilt.hunt and rebuilt.map.objective.hunt.quarry == Hunt.quarryOf(run), "a resume rebuilds the same hunt")
    end },
}
