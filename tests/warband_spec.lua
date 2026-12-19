-- The Warband (models/warband.lua): the shop, the combines, the route and what a fight pays.

local Warband = require("models.warband")
local Character = require("models.character")
local Item = require("models.item")
local Growth = require("models.growth")

local ROOTS = { "fighter", "knight", "mage", "priest", "rogue", "alchemist", "hunter" }

local function itemsOf(char)
    return Character.eachItem(char)
end

return {
    { name = "a new run deals four heroes and five items and opens with ten gold", fn = function()
        local run = Warband.new(7)
        assert(run.gold == Warband.START_GOLD)
        local function dealt(list) local n = 0 for _, e in ipairs(list) do if e then n = n + 1 end end return n end
        assert(dealt(run.shop.heroes) == Warband.HERO_SLOTS, "heroes: " .. dealt(run.shop.heroes))
        assert(dealt(run.shop.items) == Warband.ITEM_SLOTS, "items: " .. dealt(run.shop.items))
    end },

    { name = "the shop deals only gear from the classes the company has recruited, at most one ward, and still fills", fn = function()
        -- Every hero the shop can deal, alone in the company, on an early, a middle and the last floor.
        for _, floor in ipairs({ 1, 4, 8 }) do
            local probe = Warband.new(11)
            probe.floor = floor
            for _, id in ipairs(Warband.heroPool(probe)) do
                local run = Warband.new(11)
                run.floor, run.fight = floor, 1
                run.board, run.bench = {}, { Warband.makeHero(id) }
                local classes = Warband.recruitedClasses(run)
                assert(next(classes), id .. " stands for no class")
                local shop = Warband.roll(run)
                local filled = 0
                for _, e in ipairs(shop.items) do if e then filled = filled + 1 end end
                assert(filled == Warband.ITEM_SLOTS, id .. " on floor " .. floor .. " fills " .. filled)
                local wards = 0
                for _, e in ipairs(shop.items) do
                    if Warband.isWard(e.id) then wards = wards + 1 end
                    assert(wards <= Warband.WARDS_PER_DEAL, id .. "'s shop dealt " .. wards .. " Resistant wards")
                    local class = Item.defs[e.id].class
                    assert(classes[class], id .. "'s shop dealt " .. e.id .. " off the " .. tostring(class) .. " shelf")
                end
            end
        end
    end },

    { name = "a frozen shop card stays through a reroll and the next deal until it is bought or thawed", fn = function()
        local run = Warband.new(21)
        run.gold = 100
        local hero, item = run.shop.heroes[2], run.shop.items[3]
        assert(Warband.toggleFreeze(run, "hero", 2) == true)
        assert(Warband.toggleFreeze(run, "item", 3) == true)
        for _ = 1, 3 do
            assert(Warband.reroll(run))
            assert(run.shop.heroes[2] == hero, "a frozen hero was rerolled away")
            assert(run.shop.items[3] == item, "a frozen item was rerolled away")
            for i, e in ipairs(run.shop.items) do
                assert(e, "slot " .. i .. " was left empty")
                assert(i == 3 or e.id ~= item.id, "the deal repeated the frozen " .. item.id)
            end
        end
        -- The next fight's deal keeps it too (a new fight index, the same call the route makes).
        run.fight = run.fight + 1
        Warband.roll(run)
        assert(run.shop.heroes[2] == hero and run.shop.items[3] == item, "the next fight's deal dropped a frozen card")
        -- Thawed, it goes with the next reroll; bought, its slot is simply empty until the next deal.
        assert(Warband.toggleFreeze(run, "hero", 2) == false)
        assert(Warband.buyItem(run, 3))
        Warband.reroll(run)
        assert(run.shop.heroes[2] ~= hero, "a thawed hero stayed")
        assert(run.shop.items[3] and run.shop.items[3] ~= item, "a bought frozen item came back")
        assert(Warband.toggleFreeze(run, "item", 99) == nil, "an empty slot froze")
    end },

    { name = "a frozen ward is the deal's one ward", fn = function()
        local run = Warband.new(3)
        run.board, run.bench = {}, { Warband.makeHero("character_knight") }
        local Item = require("models.item")
        local ward = Item.instantiate("ability_ward_ice")
        run.shop.items[1] = { id = "ability_ward_ice", item = ward, price = 3, frozen = true }
        for _ = 1, 10 do
            run.rerolls = run.rerolls + 1
            Warband.roll(run)
            local wards = 0
            for _, e in ipairs(run.shop.items) do if e and Warband.isWard(e.id) then wards = wards + 1 end end
            assert(wards == 1, "a deal around a frozen ward dealt " .. wards)
        end
    end },

    { name = "the shop's items climb with the run: the rank rises every floor and old gear leaves the deal", fn = function()
        local Balance = require("models.balance")
        local cap = require("models.class").CLASS_LEVEL_CAP
        local run, last = Warband.new(2), 0
        run.board = {}
        run.bench = {}
        for i, root in ipairs(ROOTS) do
            local probe = Warband.new(2)
            for _, id in ipairs(Warband.heroPool(probe)) do
                if Warband.classOf(id) == root then run.bench[i] = Warband.makeHero(id) break end
            end
        end
        for floor = 1, Warband.FLOORS do
            for fight = 1, Warband.FIGHTS_PER_FLOOR + 1 do
                run.floor, run.fight = floor, fight
                local rank = Warband.itemRank(run)
                assert(rank >= last, "the rank fell at floor " .. floor .. " fight " .. fight)
                last = rank
                -- With every root recruited no shelf is thin, so the window holds: nothing older.
                for _, id in ipairs(Warband.itemCandidates(run)) do
                    local r = Balance.slotOf(Item.defs[id])
                    assert(r > rank - Warband.RANK_WINDOW and r <= rank,
                        ("floor %d fight %d (rank %d) deals %s at rank %d"):format(floor, fight, rank, id, r))
                end
            end
        end
        assert(last == cap, "the last boss deals rank " .. last .. ", not the top of the ladder")
    end },

    { name = "once the specialists open, the newest wave is dealt more often than the roots", fn = function()
        local run = Warband.new(4)
        assert(Warband.heroWeight(run, Warband.heroPool(run)[1]) == 1, "the opening wave is weighted")
        run.floor, run.fight = 3, 1
        local heavy, light = 0, 0
        for _, id in ipairs(Warband.heroPool(run)) do
            local w = Warband.heroWeight(run, id)
            if w > 1 then heavy = heavy + 1 else light = light + 1 end
            if Warband.classOf(id) and Warband.rootOf(Warband.classOf(id)) == Warband.classOf(id) then
                assert(w == 1, id .. " is a root and weighs " .. w)
            end
        end
        assert(heavy > 0 and light > 0, "floor three's deal is flat")
    end },

    { name = "a crossing keeps both parents' shelves, and an empty company shops for the heroes on offer", fn = function()
        local run = Warband.new(5)
        run.board, run.bench = {}, { Warband.makeHero("character_paladin") }
        local classes = Warband.recruitedClasses(run)
        assert(classes.knight and classes.priest, "a Paladin lost a parent's shelf")
        run.bench = {}
        local shop = Warband.roll(run)
        local offered = {}
        for _, e in ipairs(shop.heroes) do offered[Warband.classOf(e.id)] = true end
        for _, e in ipairs(shop.items) do
            assert(offered[Item.defs[e.id].class], e.id .. " belongs to no hero on offer")
        end
    end },

    { name = "every hero the shop can deal arrives holding two items: its weapon and a signature ability", fn = function()
        local run = Warband.new(3)
        for _, floor in ipairs({ 1, 4, 8 }) do
            run.floor = floor
            local pool = Warband.heroPool(run)
            assert(#pool >= Warband.HERO_SLOTS, "pool too thin on floor " .. floor)
            for _, id in ipairs(pool) do
                local hero = Warband.makeHero(id)
                local items = itemsOf(hero)
                assert(#items == 2, id .. " carries " .. #items .. " items")
                local weapon, sig = hero.inventory[1], hero.inventory[2]
                assert(weapon and Item.defs[weapon.id].type == "weapon", id .. " arrives without its weapon")
                assert(sig and sig.id == Warband.signatureOf(id), id .. " arrives without its signature")
                assert(Item.defs[sig.id].type == "ability", id .. "'s signature " .. sig.id .. " is not an ability")
            end
        end
    end },

    { name = "no two warband heroes share a signature ability", fn = function()
        -- Every body the mode can field: the shop's heroes on every floor, and every crossing.
        local heroes, run = {}, Warband.new(3)
        for floor = 1, Warband.FLOORS do
            run.floor = floor
            for _, id in ipairs(Warband.heroPool(run)) do heroes[id] = true end
        end
        for i = 1, #ROOTS do
            for j = i + 1, #ROOTS do heroes[select(2, Warband.crossingOf(ROOTS[i], ROOTS[j]))] = true end
        end
        local seen = {}
        for id in pairs(heroes) do
            local sig = Warband.signatureOf(id)
            assert(not seen[sig], id .. " and " .. tostring(seen[sig]) .. " both sign with " .. tostring(sig))
            seen[sig] = id
        end
    end },

    { name = "a crossing is made, never sold", fn = function()
        local run = Warband.new(3)
        run.floor = Warband.FLOORS
        for _, id in ipairs(Warband.heroPool(run)) do
            local root = Warband.rootOf(Warband.classOf(id))
            assert(root, id .. " is a crossing on the shelf")
        end
    end },

    { name = "every pair of root classes combines into a defined crossing", fn = function()
        for i = 1, #ROOTS do
            for j = i + 1, #ROOTS do
                local key, exemplar = Warband.crossingOf(ROOTS[i], ROOTS[j])
                assert(key and Character.defs[exemplar], ROOTS[i] .. " + " .. ROOTS[j] .. " makes nothing")
                assert(Warband.weaponOf(exemplar), exemplar .. " has no weapon to arrive with")
                local sig = Warband.signatureOf(exemplar)
                assert(sig and Item.defs[sig].type == "ability", exemplar .. " has no signature ability")
            end
        end
    end },

    { name = "two of the same hero combine one rank up and the kept one gains levels", fn = function()
        local run = Warband.new(5)
        local a, b = Warband.makeHero("character_fighter"), Warband.makeHero("character_fighter")
        Warband.levelHero(run, a)
        run.bench[1] = a
        local before = a.level
        local r = assert(Warband.combine(run, b, a))
        assert(r.kind == "merge" and r.char == a and a.rank == 2)
        assert(a.level == before + Warband.HERO_RANK_LEVELS, ("level %d -> %d"):format(before, a.level))
        -- The two kits were the same pieces: each combines a level up rather than piling up.
        local items = itemsOf(a)
        assert(#items == 2, "the kits piled up: " .. #items .. " items")
        assert((a.inventory[1].level or 0) == 1, "weapon did not combine")
        assert((a.inventory[2].level or 0) == 1, "signature did not combine")
    end },

    { name = "two root classes combine into their crossing, in the target's seat, with both kits", fn = function()
        local run = Warband.new(5)
        local knight, priest = Warband.makeHero("character_knight"), Warband.makeHero("character_priest")
        run.floor = 3 -- deep enough that a rank-1 hero has grown into a Paladin
        Warband.levelHero(run, knight)
        Warband.levelHero(run, priest)
        run.bench[3] = knight
        local key, exemplar = Warband.crossingOf("knight", "priest")
        local r = assert(Warband.combine(run, priest, knight))
        assert(r.kind == "cross" and r.char.id == exemplar, "made " .. tostring(r.char.id))
        assert(run.bench[3] == r.char, "the crossing does not hold the target's seat")
        assert(Warband.classOf(r.char.id) == key)
        local ids = {}
        for _, it in ipairs(itemsOf(r.char)) do ids[it.id] = true end
        assert(ids[Character.defs[exemplar].signatureAbility], "the crossing came without its own signature")
        assert(ids["ability_heal"] and ids[Warband.signatureOf("character_knight")],
            "the parents' signatures were not poured in")
    end },

    { name = "a crossing waits until both heroes reach the level its class requires", fn = function()
        local Class = require("models.class")
        local run = Warband.new(5)
        local knight, priest = Warband.makeHero("character_knight"), Warband.makeHero("character_priest")
        Warband.levelHero(run, knight)
        Warband.levelHero(run, priest)
        run.bench[1] = knight
        local key = Warband.crossingOf("knight", "priest")
        local need = Class.defs[key].requires.knight
        assert(knight.level < need, "floor one already grows a knight to " .. knight.level)
        local r, why = Warband.combine(run, priest, knight)
        assert(not r and why and why:find(tostring(need), 1, true), "crossed under level: " .. tostring(why))
        assert(run.bench[1] == knight, "a refused crossing moved the target")
        -- One short is still short; at the level it goes.
        Growth.resolve(knight, need)
        Growth.resolve(priest, need - 1)
        assert(not Warband.combine(run, priest, knight), "crossed with the priest a level short")
        Growth.resolve(priest, need)
        assert(Warband.combine(run, priest, knight), "refused at the level")
        -- A merge is never level-gated.
        local a, b = Warband.makeHero("character_mage"), Warband.makeHero("character_mage")
        run.bench[2] = a
        assert(Warband.combine(run, b, a), "a merge was refused")
    end },

    { name = "no fight fields more bodies than the company can, and the first two field fewer", fn = function()
        for seed = 1, 40 do
            local run = Warband.new(1765000000 + seed * 7919)
            for floor = 1, Warband.FLOORS do
                for fight = 1, Warband.FIGHTS_PER_FLOOR do
                    run.floor, run.fight, run.choice = floor, fight, nil
                    local c = Warband.currentFight(run)
                    local cap = Warband.enemyCap(run)
                    assert(#c.composition <= cap, ("floor %d fight %d fields %d against a cap of %d (%s)")
                        :format(floor, fight, #c.composition, cap, c.id))
                end
            end
            run.floor, run.fight = 1, 1
            assert(Warband.enemyCap(run) == 2)
            run.fight = 2
            assert(Warband.enemyCap(run) == 3)
        end
    end },

    { name = "floor one's ordinary fights field enemies at the heroes' own level", fn = function()
        local run = Warband.new(5)
        for fight = 1, Warband.FIGHTS_PER_FLOOR + 1 do
            run.fight = fight
            local hero = Warband.heroLevel(run, { rank = 1 })
            if fight < Warband.FIGHTS_PER_FLOOR then
                assert(Warband.enemyLevel(run) == hero, ("fight %d: %d against %d"):format(fight, Warband.enemyLevel(run), hero))
            else
                assert(Warband.enemyLevel(run) == hero + Warband.BASE_LAG, "the elite and boss lost their lead")
            end
        end
        run.floor, run.fight = 2, 1
        assert(Warband.enemyLevel(run) == Warband.heroLevel(run, { rank = 1 }) + Warband.BASE_LAG)
    end },

    { name = "a single-root discipline combines as its root", fn = function()
        local barbarian = Warband.makeHero("character_barbarian")
        local kind, exemplar = Warband.combineKind("character_knight", barbarian)
        local _, champion = Warband.crossingOf("fighter", "knight")
        assert(kind == "cross" and exemplar == champion)
        assert(Warband.combineKind("character_fighter", barbarian) == nil, "two fighters of different kinds combined")
    end },

    { name = "selling a hero refunds what it cost and sends its gear to the tray", fn = function()
        local run = Warband.new(9)
        local char = assert(Warband.buyHero(run, 1))
        run.bench[1] = char
        local gold = run.gold
        Warband.sellHero(run, char)
        assert(run.gold == gold + Warband.HERO_PRICE)
        assert(run.bench[1] == nil and #run.tray == 2, "tray holds " .. #run.tray)
    end },

    { name = "every fight on every floor rolls a fight with bodies in it", fn = function()
        local run = Warband.new(11)
        for floor = 1, Warband.FLOORS do
            for fight = 1, Warband.FIGHTS_PER_FLOOR + 1 do
                run.floor, run.fight, run.choice = floor, fight, nil
                local c = Warband.currentFight(run)
                assert(c and #c.composition > 0, ("floor %d fight %d has no fight"):format(floor, fight))
                for _, id in ipairs(c.composition) do assert(Character.defs[id], id) end
                assert(Warband.battleOpts(run, {}).encounter)
            end
        end
    end },

    { name = "a won fight pays gold and loot into the tray and moves on", fn = function()
        local run = Warband.new(13)
        local gold = run.gold
        local pay = Warband.payout(run)
        assert(#pay.loot == Warband.LOOT and pay.gold > 0)
        Warband.win(run, pay)
        assert(run.fight == 2 and run.gold == gold + pay.gold and #run.tray == Warband.LOOT)
    end },

    { name = "a won fight's loot comes off the encounter's loot list while it can fill the count", fn = function()
        local Item = require("models.item")
        local checked = 0
        for seed = 1, 40 do
            local run = Warband.new(seed)
            for _ = 1, Warband.FIGHTS_PER_FLOOR + 1 do
                local list = Warband.lootList(run)
                local onList = {}
                for _, id in ipairs(list) do onList[id] = true; assert(Item.defs[id], id) end
                local pay = Warband.payout(run, { "not_an_item" })
                local want = Warband.isBoss(run) and Warband.BOSS_LOOT or Warband.LOOT
                assert(#pay.loot == want)
                if #list >= want then
                    checked = checked + 1
                    for _, id in ipairs(pay.loot) do assert(onList[id], "off the list: " .. id) end
                end
                Warband.win(run, { gold = 0, loot = {} })
            end
        end
        assert(checked > 0, "no fight fielded a body with drops")
    end },

    { name = "a rolled drop on the encounter's list leads the payout; one off it is ignored", fn = function()
        for seed = 1, 40 do
            local run = Warband.new(seed)
            local list = Warband.lootList(run)
            if #list > 0 then
                local pick = list[#list]
                local pay = Warband.payout(run, { "weapon_nonexistent", pick })
                assert(pay.loot[1] == pick)
                return
            end
        end
        error("no seed fielded a first fight with drops")
    end },

    { name = "a lost boss stands; a lost fight is walked past; three losses end the run", fn = function()
        local run = Warband.new(17)
        Warband.lose(run)
        assert(run.fight == 2 and run.lives == Warband.LIVES - 1)
        run.fight = Warband.FIGHTS_PER_FLOOR + 1
        Warband.lose(run)
        assert(run.fight == Warband.FIGHTS_PER_FLOOR + 1 and run.floor == 1, "the boss was walked past")
        Warband.lose(run)
        assert(run.outcome == "lost")
    end },

    { name = "beating every boss breaks the Crown", fn = function()
        local run = Warband.new(19)
        for _ = 1, Warband.FLOORS * (Warband.FIGHTS_PER_FLOOR + 1) do
            assert(not run.outcome, "ended early")
            Warband.win(run, { gold = 0, loot = {} })
        end
        assert(run.outcome == "won")
    end },
}
