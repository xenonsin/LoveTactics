-- The campfire run (models/rogue_run.lua): every floor deals its doors, every boss seats, the run's
-- counter walks rooms -> boss -> next floor -> won, and what each door promises is what it pays.

local RogueRun = require("models.rogue_run")
local Relic = require("models.relic")

local function party()
    local fire = RogueRun.campfire()
    return { fire[1], fire[2], fire[3], fire[4] }
end

-- Answer every offer the cheapest way: the first card, the first body that has room.
local function settle(run)
    local guard = 0
    while run.pending[1] and guard < 20 do
        guard = guard + 1
        local o = run.pending[1]
        if o.type == "merchant" or o.type == "unlock" then RogueRun.leaveStop(run)
        elseif o.type == "items" then
            local who = run.party[1]
            RogueRun.answer(run, o.ids[1], who, RogueRun.freeCells(who) == 0 and 9 or nil)
        else RogueRun.answer(run, o.ids and o.ids[1]) end
    end
end

-- A run with its route pinned to `floors` (from RogueRun.allFloors), so a sweep reaches every circle.
local function runOn(floor, room)
    local run = RogueRun.new(party(), 7)
    run.floors = { floor }
    run.floor, run.room = 1, room
    return run
end

return {
    { name = "the campfire seats every root, and an unlocked discipline joins it", fn = function()
        assert(#RogueRun.campfire() == #RogueRun.ROSTER)
        local d = RogueRun.disciplines()[1]
        assert(d, "no discipline has an exemplar")
        assert(#RogueRun.campfire({ [d.id] = true }) == #RogueRun.ROSTER + 1)
    end },

    { name = "a route is three circles that climb, then the Crown", fn = function()
        for seed = 1, 20 do
            local floors = RogueRun.route(seed)
            assert(#floors == 4 and floors[4].crown, "seed " .. seed)
            for i = 2, 3 do assert(floors[i].depths[1] > floors[i - 1].depths[2], "floors climb") end
        end
    end },

    { name = "every floor a run can walk deals full doors on both of its depths", fn = function()
        for _, f in ipairs(RogueRun.allFloors()) do
            for _, room in ipairs({ 0, RogueRun.ROOMS_PER_FLOOR - 1 }) do
                for seed = 1, 6 do
                    local run = runOn(f, room)
                    run.seed = seed
                    local choices = RogueRun.rollChoices(run)
                    assert(#choices == RogueRun.CHOICES, ("%s room %d dealt %d doors"):format(f.name, room, #choices))
                    local fights = 0
                    for _, c in ipairs(choices) do
                        if not c.stop then fights = fights + 1 assert(#c.composition > 0, c.id .. " rolled nobody") end
                    end
                    assert(fights >= 1, "every deal keeps a fight")
                end
            end
        end
    end },

    { name = "every floor's boss seats a guard", fn = function()
        for _, f in ipairs(RogueRun.allFloors()) do
            local run = runOn(f, RogueRun.ROOMS_PER_FLOOR)
            local choices = RogueRun.rollChoices(run)
            assert(#choices == 1 and choices[1].boss, f.name .. " deals its boss alone")
            assert(#choices[1].composition >= 2, f.name .. " boss has a guard")
            local opts = RogueRun.battleOpts(run, choices[1], {})
            assert(opts.encounter.kind == "objective")
            assert(#opts.quest.map.objective.composition() == #choices[1].composition)
        end
    end },

    { name = "a run walks its rooms, a boss, and on to the next floor", fn = function()
        local run = RogueRun.new(party(), 3)
        for _ = 1, RogueRun.ROOMS_PER_FLOOR do
            assert(not run.choices[1].boss)
            local fight = run.choices[1]
            RogueRun.win(run, fight, { gold = 5 })
            settle(run)
        end
        assert(run.choices[1].boss, "the boss follows the last room")
        RogueRun.win(run, run.choices[1])
        settle(run)
        assert(run.floor == 2 and run.room == 0)
        assert(run.gold == 5 * RogueRun.ROOMS_PER_FLOOR)
    end },

    { name = "beating the Crown wins the run", fn = function()
        local run = RogueRun.new(party(), 3)
        run.floor, run.room = #run.floors, RogueRun.ROOMS_PER_FLOOR
        RogueRun.rollChoices(run)
        RogueRun.win(run, run.choices[1])
        assert(run.outcome == "won")
    end },

    { name = "a won fight deals a pick of finds, and the pick lands on the body chosen", fn = function()
        local run = RogueRun.new(party(), 3)
        local fight = { kind = "combat", depth = 1 }
        RogueRun.win(run, fight)
        local o = RogueRun.offer(run)
        assert(o and o.type == "items" and #o.ids == RogueRun.ITEM_PICK, "dealt " .. tostring(o and #o.ids))
        local who = run.party[1]
        local before = RogueRun.freeCells(who)
        assert(before > 0, "the fighter has room")
        -- Take a find that needs a cell of its own. A draught the body already carries stacks onto it and
        -- takes none, which is right -- and which failed this case one run in three, whenever a healing
        -- potion was dealt first, because the deal is drawn off love.math.random (Spoils.cache), which LOVE
        -- seeds from the clock, so it is not the same from run to run.
        local Item = require("models.item")
        local pick = o.ids[1]
        for _, id in ipairs(o.ids) do
            local it = Item.instantiate(id)
            if it and it.type ~= "consumable" then pick = id break end
        end
        assert(RogueRun.answer(run, pick, who))
        local after = RogueRun.freeCells(who)
        if Item.instantiate(pick).type == "consumable" then
            assert(after == before or after == before - 1, "a draught stacks or takes one cell")
        else
            assert(after == before - 1, "the find takes one cell")
        end
        assert(not RogueRun.offer(run))
    end },

    { name = "a full grid takes a find over a cell", fn = function()
        local run = RogueRun.new(party(), 3)
        local who = run.party[1]
        local Item = require("models.item")
        for i = 1, 9 do if not who.inventory[i] then who.inventory[i] = Item.instantiate("consumable_healing_potion") end end
        RogueRun.win(run, { kind = "combat", depth = 1 })
        -- A find that needs a cell: a dealt draught would stack onto one already carried and be taken
        -- without a cell, and the deal is drawn off love.math.random (Spoils.cache), so it is not the same
        -- from run to run -- this case failed whenever a healing potion came up first.
        local ids = RogueRun.offer(run).ids
        local id
        for _, cand in ipairs(ids) do
            if Item.instantiate(cand).type ~= "consumable" then id = cand break end
        end
        if not id then return end -- an all-draught deal has nothing to refuse; the case cannot speak
        assert(not RogueRun.answer(run, id, who), "no room and no cell named")
        assert(RogueRun.answer(run, id, who, 9))
        assert(who.inventory[9].id == id)
    end },

    { name = "an elite pays finds, a relic and an edge level with its boon", fn = function()
        local run = RogueRun.new(party(), 3)
        local lv = run.party[1].level
        RogueRun.win(run, { kind = "elite", depth = 1 })
        local kinds = {}
        for _, o in ipairs(run.pending) do kinds[#kinds + 1] = o.type end
        assert(table.concat(kinds, ",") == "items,relics,boon", table.concat(kinds, ","))
        assert(run.edge == 1)
        assert(run.party[1].level == lv + 1, "the edge raised the company")
        RogueRun.leaveStop(run)
        RogueRun.answer(run, run.pending[1].ids[1])
        assert(Relic.total(run.relics) == 1)
        local boon = run.pending[1].ids[1]
        assert(not RogueRun.answer(run, nil), "a boon cannot be skipped")
        RogueRun.answer(run, boon)
        local opening = RogueRun.opening(run, run.party)
        local bag = opening.relicBonus
        local any = next(bag.bonus) or next(bag.maxBonus)
        assert(any, "the boon reaches the fight's bonus bag")
    end },

    { name = "a beaten boss pays relics, a full heal, a recruit and a discipline", fn = function()
        local run = RogueRun.new(party(), 3)
        run.room = RogueRun.ROOMS_PER_FLOOR
        RogueRun.rollChoices(run)
        run.party[1].stats.health.current = 1
        local unlocked = {}
        RogueRun.win(run, run.choices[1], nil, nil, unlocked)
        local hp = run.party[1].stats.health
        assert(hp.current == hp.max, "a beaten boss heals the company")
        local kinds = {}
        for _, o in ipairs(run.pending) do kinds[#kinds + 1] = o.type end
        assert(table.concat(kinds, ",") == "relics,boon,recruit,unlock", table.concat(kinds, ","))
        assert(#run.pending[1].ids == RogueRun.BOSS_RELICS)
        assert(next(unlocked), "a discipline unlocked")
        RogueRun.answer(run, run.pending[1].ids[1])
        RogueRun.answer(run, run.pending[1].ids[1])
        RogueRun.answer(run, run.pending[1].ids[1])
        assert(#run.bench == 1, "the recruit was benched")
    end },

    { name = "a fallen body is lost and the bench steps up", fn = function()
        local fire = RogueRun.campfire()
        local run = RogueRun.new({ fire[1], fire[2], fire[3], fire[4] }, 3)
        run.bench[1] = fire[5]
        local down = run.party[2]
        RogueRun.win(run, { kind = "combat", depth = 1 }, nil, { down })
        assert(#run.party == 4 and #run.bench == 0)
        assert(run.lost[1] == down)
        for _, c in ipairs(run.party) do assert(c ~= down) end
        local ids = RogueRun.strangers(run)
        for _, id in ipairs(ids) do assert(id ~= down.id, "the lost do not come back as strangers") end
    end },

    { name = "health carries between rooms", fn = function()
        local run = RogueRun.new(party(), 3)
        local hp = run.party[1].stats.health
        hp.current = 5
        RogueRun.battleOpts(run, run.choices[1], {})
        assert(hp.current == 5, "setting up a fight left health at " .. hp.current)
        RogueRun.win(run, { kind = "combat", depth = run.floors[1].depths[1] })
        assert(hp.current == 5, "an ordinary room healed to " .. hp.current)
    end },

    { name = "the last room before the boss always offers the rest door, beside a fight", fn = function()
        local run = RogueRun.new(party(), 3)
        run.room = RogueRun.ROOMS_PER_FLOOR - 1
        local choices = RogueRun.rollChoices(run)
        assert(#choices == 2, "dealt " .. #choices)
        assert(not choices[1].stop and choices[2].rest, "a fight and the rest")
    end },

    { name = "the first room never offers a stop", fn = function()
        for seed = 1, 30 do
            local run = RogueRun.new(party(), seed)
            for _, c in ipairs(run.choices) do assert(not c.stop, "seed " .. seed .. " opened on a " .. tostring(c.stop)) end
        end
    end },

    { name = "resting heals half of what is missing, bench included, and spends the room", fn = function()
        local fire = RogueRun.campfire()
        local run = RogueRun.new(party(), 3)
        run.bench[1] = fire[6]
        run.room = 3
        local hp = run.party[1].stats.health
        hp.current = hp.max - 20
        local bhp = fire[6].stats.health
        bhp.current = bhp.max - 20
        RogueRun.rest(run)
        assert(hp.current == hp.max - 10, "rested to " .. hp.current)
        assert(bhp.current == bhp.max - 10, "the bench rested to " .. bhp.current)
        assert(run.room == 4 and run.cleared == 0)
    end },

    { name = "every stop deals its offer and spends its room when left", fn = function()
        for _, kind in ipairs(RogueRun.STOP_ORDER) do
            local run = RogueRun.new(party(), 3)
            run.room = 2
            run.gold = 1000
            RogueRun.enterStop(run, { stop = kind })
            local o = RogueRun.offer(run)
            assert(o, kind .. " dealt nothing")
            if kind == "merchant" then
                assert(#o.stock >= 3, "merchant stock " .. #o.stock)
                local relicRow
                for i, row in ipairs(o.stock) do if row.relic then relicRow = i end end
                assert(RogueRun.buy(run, relicRow), "bought a relic")
                assert(run.gold < 1000 and Relic.total(run.relics) == 1)
            end
            settle(run)
            assert(run.room == 3, kind .. " left the room at " .. run.room)
        end
    end },

    { name = "the altar's relic costs a fifth of every body's health", fn = function()
        local run = RogueRun.new(party(), 3)
        -- Room 0 -> 1 stays on the floor's first depth, so no level lands to lift health back up.
        RogueRun.enterStop(run, { stop = "altar" })
        local hp = run.party[1].stats.health
        local before = hp.current
        RogueRun.answer(run, run.pending[1].ids[1])
        assert(hp.current == before - math.floor(hp.max * RogueRun.ALTAR_TOLL + 0.5))
    end },

    { name = "the company sits a level under the enemy until it earns an edge", fn = function()
        local run = RogueRun.new(party(), 3)
        local opts = RogueRun.battleOpts(run, run.choices[1], {})
        local want = RogueRun.enemyLevel(run.choices[1].depth) - RogueRun.BASE_LAG
        for _, char in ipairs(opts.party) do
            assert(char.level == want, char.id .. " at " .. tostring(char.level) .. ", want " .. want)
        end
    end },

    { name = "a run saves and resumes as it stood", fn = function()
        local run = RogueRun.new(party(), 3)
        RogueRun.win(run, { kind = "elite", depth = 1 }, { gold = 12 })
        run.party[1].stats.health.current = 7
        local snap = RogueRun.snapshot(run)
        local back = RogueRun.restore(snap)
        assert(back, "restored")
        assert(back.gold == run.gold and back.edge == run.edge and back.room == run.room)
        assert(#back.pending == #run.pending and back.pending[1].type == "items")
        assert(back.party[1].stats.health.current == 7)
        assert(back.party[1].level == run.party[1].level)
        assert(back.floors[1].id == run.floors[1].id)
        assert(#back.choices == #run.choices)
    end },
}
