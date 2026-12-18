-- The quest map's promises (models/quest_map.lua) and the quest run's endings (models/quest_run.lua).
-- Swept over many seeds: a lattice that is fine on one seed and broken on the next is exactly the bug a
-- single fixture would never show.

local QuestMap = require("models.quest_map")
local QuestRun = require("models.quest_run")
local Player = require("models.player")
local Gate = require("models.gate")
local Spoils = require("models.spoils")
local Stop = require("models.stop")
local Relic = require("models.relic")
local Character = require("models.character")

local SEEDS = 200

local function eachMap(fn)
    for seed = 1, SEEDS do fn(QuestMap.generate(seed), seed) end
end

-- Every node reachable from row 1, by walking links.
local function reachable(map)
    local seen, stack = {}, {}
    for _, n in ipairs(map.rows[1]) do stack[#stack + 1] = n.id end
    while #stack > 0 do
        local id = table.remove(stack)
        if not seen[id] then
            seen[id] = true
            for _, up in ipairs(map.nodes[id].links) do stack[#stack + 1] = up end
        end
    end
    return seen
end

-- Can the boss be reached from some row-1 node without passing an elite?
local function cleanPathExists(map)
    local ok = {}
    for r = map.rowCount + 1, 1, -1 do
        for _, n in ipairs(map.rows[r]) do
            if n.kind == "boss" then
                ok[n.id] = true
            elseif n.kind ~= "elite" then
                for _, up in ipairs(n.links) do
                    if ok[up] then ok[n.id] = true break end
                end
            end
        end
    end
    for _, n in ipairs(map.rows[1]) do
        if ok[n.id] then return true end
    end
    return false
end

return {
    {
        name = "every node is reachable from row 1 and every node climbs to the boss",
        fn = function()
            eachMap(function(map, seed)
                local seen = reachable(map)
                for id in pairs(map.nodes) do
                    assert(seen[id], "seed " .. seed .. ": " .. id .. " cannot be reached")
                end
                for id, node in pairs(map.nodes) do
                    if node.kind ~= "boss" then
                        assert(#node.links > 0, "seed " .. seed .. ": " .. id .. " is a dead end")
                    end
                end
                assert(map.boss and map.boss.kind == "boss", "seed " .. seed .. ": no boss")
            end)
        end,
    },
    {
        name = "links only climb one row, and no two links cross",
        fn = function()
            eachMap(function(map, seed)
                for _, node in pairs(map.nodes) do
                    for _, up in ipairs(node.links) do
                        local to = map.nodes[up]
                        assert(to.row == node.row + 1, "seed " .. seed .. ": " .. node.id .. " skips a row")
                        if to.kind ~= "boss" then
                            assert(math.abs(to.col - node.col) <= 1, "seed " .. seed .. ": a link jumps columns")
                            if to.col ~= node.col then
                                -- The mirror link would be (row, to.col) -> (row+1, node.col).
                                local mirror = map.nodes[node.row .. ":" .. to.col]
                                if mirror then
                                    for _, m in ipairs(mirror.links) do
                                        assert(m ~= (node.row + 1) .. ":" .. node.col,
                                            "seed " .. seed .. ": links cross at row " .. node.row)
                                    end
                                end
                            end
                        end
                    end
                end
            end)
        end,
    },
    {
        name = "row 1 is fights with a real choice, the treasure row and the rest row hold, elites stay high",
        fn = function()
            eachMap(function(map, seed)
                assert(#map.rows[1] >= 2, "seed " .. seed .. ": row 1 offers no choice")
                for _, n in ipairs(map.rows[1]) do assert(n.kind == "fight", "seed " .. seed .. ": row 1 not a fight") end
                for _, n in ipairs(map.rows[QuestMap.TREASURE_ROW]) do
                    assert(n.kind == "treasure", "seed " .. seed .. ": the treasure row broke")
                end
                for _, n in ipairs(map.rows[map.rowCount]) do
                    assert(n.kind == "rest", "seed " .. seed .. ": the row before the boss is not rest")
                end
                for r = 1, QuestMap.ELITE_FROM - 1 do
                    for _, n in ipairs(map.rows[r]) do
                        assert(n.kind ~= "elite", "seed " .. seed .. ": an elite below row " .. QuestMap.ELITE_FROM)
                    end
                end
            end)
        end,
    },
    {
        name = "some path to the boss carries no elite",
        fn = function()
            eachMap(function(map, seed)
                assert(cleanPathExists(map), "seed " .. seed .. ": every path meets an elite")
            end)
        end,
    },
    {
        name = "a map survives a save round trip, kinds and links intact",
        fn = function()
            local map = QuestMap.generate(42)
            local back = QuestMap.fromData(QuestMap.toData(map))
            for id, node in pairs(map.nodes) do
                local b = back.nodes[id]
                assert(b and b.kind == node.kind and #b.links == #node.links, id .. " changed in the round trip")
            end
            assert(back.boss and back.boss.id == "boss", "the boss is lost in the round trip")
        end,
    },
    {
        name = "the linear map is one node a row ending on the boss",
        fn = function()
            local map = QuestMap.linear({ "treasure", "fight", "event", "rest", "boss" })
            local at, steps = nil, 0
            while true do
                local next_ = QuestMap.choices(map, at)
                if #next_ == 0 then break end
                assert(#next_ == 1, "a straight line offers one way on")
                at = next_[1].id
                steps = steps + 1
            end
            assert(steps == 5 and at == "boss", "the line should end on the boss after five steps")
        end,
    },
    {
        name = "a run only steps along links, and every tier names a boss with bodies",
        fn = function()
            local run = QuestRun.new(QuestRun.testPosting(1), 7)
            local first = run.map.rows[1][1]
            assert(QuestRun.step(run, "boss") == nil, "the boss is not a legal first step")
            assert(QuestRun.step(run, first.id) == first, "a row-1 node is a legal first step")
            for tier = 1, 15 do
                local r = QuestRun.new(QuestRun.testPosting(tier), tier)
                local boss = QuestRun.boss(r)
                assert(boss.name and #boss.composition > 0, "tier " .. tier .. " has no boss")
            end
        end,
    },
    {
        name = "fight nodes roll a composition from the tier's pool, stable across asks",
        fn = function()
            for tier = 1, 15 do
                local run = QuestRun.new(QuestRun.testPosting(tier), tier * 3)
                local node = run.map.rows[1][1]
                local enc = QuestRun.encounterFor(run, node)
                assert(enc and #enc.composition > 0, "tier " .. tier .. ": no fight rolled")
                assert(QuestRun.encounterFor(run, node) == enc, "a node's fight is rolled once")
                assert(QuestRun.battleOpts(run, node, nil, {}), "tier " .. tier .. ": no battle opts")
            end
        end,
    },
    {
        name = "a quest counts as a trip only when the boss falls",
        fn = function()
            local p = Player.new()
            local before = p.tripsCounted or 0
            local run = QuestRun.begin(p, QuestRun.testPosting(1), 3)
            assert(p.descentRun and p.descentRun.entry, "a quest opens the run container with its entry snapshot")
            Gate.markWon(p.descentRun)
            QuestRun.abandon(p, run)
            assert((p.tripsCounted or 0) == before, "an abandoned quest counts for nothing, fights won or not")
            assert(p.descentRun == nil and p.questRun == nil, "abandoning closes the run")

            local posting = QuestRun.testPosting(2)
            run = QuestRun.begin(p, posting, 4)
            QuestRun.complete(p, run)
            assert((p.tripsCounted or 0) == before + 1, "a boss down counts as a trip")
            assert((p.questTier or 0) == 0, "an ordinary posting climbs no tier")
            posting.story = true
            run = QuestRun.begin(p, posting, 5)
            QuestRun.complete(p, run)
            assert(p.questTier == 2, "a story posting raises the highest tier cleared")
        end,
    },

    {
        -- The author's M5 note: a node pays the AUTHORED loot list. A chest holds only what the ground's
        -- bodies carry, and a fight pays only off its bodies' drops.
        name = "a chest holds only pieces the ground's bodies list or carry",
        fn = function()
            assert(Spoils.DROPS_ONLY, "the depth-banded draw is off")
            for tier = 1, 15 do
                local run = QuestRun.new(QuestRun.testPosting(tier), tier)
                local ctx = QuestRun.ctx(run)
                local listed = {}
                for _, id in ipairs(Stop.groundBodies(ctx)) do
                    for _, item in ipairs(Character.defs[id].drops or {}) do listed[item] = true end
                    -- ...and what the body carries, which is authored too (its blueprint's kit).
                    for _, item in ipairs(Character.eachItem(Character.instantiate(id)) or {}) do
                        listed[item.id] = true
                    end
                end
                for _ = 1, 5 do
                    for _, id in ipairs(Stop.cacheLoot(ctx, nil, ctx.quest.floorLevel)) do
                        assert(listed[id], "tier " .. tier .. ": the chest dealt " .. id .. ", which no body there carries")
                    end
                end
            end
            assert(#Spoils.cache({ dropsFrom = {} }) == 0, "a chest with nobody behind it is empty")
        end,
    },
    {
        name = "a fight pays only off its bodies' drop lists",
        fn = function()
            local withDrops
            for id, def in pairs(Character.defs) do
                if def.drops and #def.drops > 0 and def.stats then withDrops = id break end
            end
            assert(withDrops, "some body carries a drop list")
            local body = Character.instantiate(withDrops)
            local listed = {}
            for _, item in ipairs(Character.defs[withDrops].drops) do listed[item] = true end
            -- What the body carries is authored too (its blueprint's kit).
            for _, item in ipairs(Character.eachItem(body) or {}) do listed[item.id] = true end
            for _ = 1, 40 do
                local out = Spoils.roll({ enemyUnits = { { char = body } }, kind = "elite", floorLevel = 8 })
                for _, id in ipairs(out.loot) do
                    assert(listed[id], "the fight paid " .. id .. ", off no body's list")
                end
            end
        end,
    },
    {
        name = "relics are parked, and every tier deals a merchant shelf",
        fn = function()
            assert(Relic.PARKED, "relics are parked")
            for tier = 1, 15 do
                local run = QuestRun.new(QuestRun.testPosting(tier), tier)
                local node = { id = "x", kind = "merchant", links = {} }
                assert(#QuestRun.merchantFor(run, node) > 0, "tier " .. tier .. ": the merchant has nothing")
            end
        end,
    },
    {
        name = "a ? settles once into something the map can play",
        fn = function()
            local seen = {}
            for tier = 1, 15 do
                for seed = 1, 6 do
                    local run = QuestRun.new(QuestRun.testPosting(tier), seed * 31 + tier)
                    local node = { id = "3:1", kind = "event", links = {} }
                    local as = QuestRun.unknownAs(run, node)
                    seen[as] = true
                    assert(QuestRun.unknownAs(run, node) == as, "a ? settles once")
                    if as == "scene" then assert(node.event and node.event.conversation, "a scene carries its conversation") end
                    if as == "fight" then
                        assert(QuestRun.encounterFor(run, node), "tier " .. tier .. ": a ? that is a fight rolls one")
                    end
                end
            end
            assert(seen.fight and seen.treasure and seen.merchant, "a ? deals each of what it can be")
        end,
    },
    {
        name = "the prologue's leg is a line of its authored stops, in the walk's order, ending on the Champion",
        fn = function()
            local quest = require("states.prologue").FLIGHT_QUEST
            local run = QuestRun.prologue(quest)
            local want = { "treasure", "fight", "event", "event", "fight", "treasure", "rest", "boss" }
            local enc = quest.map.encounters
            for r, kind in ipairs(want) do
                local row = run.map.rows[r]
                assert(row and #row == 1, "row " .. r .. " is one node: the line has no forks")
                assert(row[1].kind == kind, "row " .. r .. " is a " .. kind .. ", got " .. tostring(row[1].kind))
            end
            local rows = run.map.rows
            assert(rows[1][1].loot[1] == "weapon_iron_bow", "the first chest is the bow")
            assert(rows[6][1].loot[1] == "ability_renewal", "the second chest is Renewal")
            assert(rows[3][1].event.conversation == enc.always[2].conversation, "the shrine scene")
            assert(rows[4][1].event.conversation == enc.always[3].conversation, "the survivor scene")
            local defend = QuestRun.battleOpts(run, rows[2][1], { roster = {} })
            assert(defend.encounter.id == enc.prowl[1].id and defend.encounter.loot[1] == "ability_shout",
                "the defend fight pays Shout")
            assert(defend.opening == enc.prowl[1].opening, "the defend fight plays its opening")
            local extract = QuestRun.battleOpts(run, rows[5][1], { roster = {} })
            assert(extract.encounter.loot[1] == "armor_salamander_hide", "the extract fight pays the hide")
            local boss = QuestRun.battleOpts(run, run.map.boss, { roster = {} })
            assert(boss.objective == quest.map.objective, "the boss is the Champion objective, whole")
            assert(boss.opening == quest.map.objective.opening, "the Champion's opening plays")
        end,
    },
}
