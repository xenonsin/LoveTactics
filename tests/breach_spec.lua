-- BREACH MODE (models/breach.lua): the debug lethal-board playtest. Health is scaled per fight, one
-- factor per group, so the group's median body falls in the hits Breach.HITS names; it only ever
-- shrinks, and a hero gets every point back when the fight is booked.

local Breach = require("models.breach")
local Warband = require("models.warband")
local Combat = require("models.combat")
local EncounterBattle = require("models.encounter_battle")

local function openFight(seed, breach)
    local run = Warband.new(seed)
    for i = 1, 2 do
        local c = Warband.buyHero(run, i)
        if c then run.bench[Warband.firstFreeBench(run)] = c end
    end
    Warband.readyHeroes(run)
    local opts = Warband.battleOpts(run, {})
    local heroes = Warband.heroes(run)
    opts.party, opts.seed = heroes, seed
    local built = EncounterBattle.build(opts)
    EncounterBattle.autoDeploy(built.combat, built.arena, heroes)
    Combat.openBattle(built.combat)
    local before = {}
    for _, u in ipairs(built.combat.units) do before[u] = Combat.unreservedMax(u.char, "health") end
    if breach then Breach.apply(built.combat) end
    return run, built.combat, before
end

return {
    { name = "each group's median body falls in the hits it should, and a tank stays tankier", fn = function()
        local _, combat, before = openFight(4242, true)
        local groups = {}
        for _, u in ipairs(combat.units) do
            local max = Combat.unreservedMax(u.char, "health")
            assert(max <= before[u], u.char.id .. " grew")
            assert(u.char.stats.health.current == max, u.char.id .. " opens short of its fitted pool")
            local hit = Breach.typicalHit(combat, u)
            if hit then
                local g = Breach.groupOf(combat, u)
                groups[g] = groups[g] or {}
                table.insert(groups[g], { was = before[u] / hit, now = max / hit })
            end
        end
        assert(groups.party and groups.ordinary, "the fight fielded no party or no foes")
        for g, list in pairs(groups) do
            table.sort(list, function(x, y) return x.was < y.was end)
            local mid = list[math.ceil(#list / 2)]
            -- Rounded to a whole point of health, so the median sits within one hit's worth of the aim.
            assert(math.abs(mid.now - math.min(mid.was, Breach.HITS[g])) <= 1,
                ("%s median takes %.2f hits, wanted %.2f"):format(g, mid.now, Breach.HITS[g]))
            for i = 2, #list do
                assert(list[i].now >= list[i - 1].now - 1, g .. ": the cut reordered who lasts longest")
            end
        end
    end },

    { name = "off, nothing is touched", fn = function()
        local _, combat, before = openFight(4242, false)
        for _, u in ipairs(combat.units) do
            assert(Combat.unreservedMax(u.char, "health") == before[u])
            assert(not u.char.breachCut)
        end
    end },

    { name = "a hero gets every point back when the fight is booked, so the next fight is untouched", fn = function()
        -- Heroes already fall in about three hits on an early floor, so ask for one to be sure of a cut.
        local was = Breach.HITS.party
        Breach.HITS.party = 1
        local run, combat = openFight(4242, true)
        Breach.HITS.party = was
        local cutHero
        for _, u in ipairs(combat.units) do
            if u.side == "party" and u.char.breachCut then cutHero = u.char end
        end
        assert(cutHero, "no hero was cut")
        local cut = cutHero.breachCut
        local max = cutHero.stats.health.max
        Warband.win(run, { gold = 0, loot = {} })
        assert(not cutHero.breachCut)
        assert(cutHero.stats.health.max == max + cut)
        Breach.restore(cutHero) -- twice is harmless
        assert(cutHero.stats.health.max == max + cut)
    end },

    { name = "a body that walks on mid-fight takes its group's factor", fn = function()
        local _, combat = openFight(4242, true)
        local foe
        for _, u in ipairs(combat.units) do if u.side ~= "party" then foe = u break end end
        local factor = combat.breachFactor[Breach.groupOf(combat, foe)]
        assert(factor and factor < 1, "the foes were not cut")
        local Character = require("models.character")
        local char = Character.instantiate(foe.char.id:match("^[^@]+"), { level = foe.char.level })
        local full = char.stats.health.max
        Combat.addUnit(combat, char, "enemy", 1, 1)
        assert(char.stats.health.max == math.max(1, math.floor(full * factor + 0.5)))
    end },

    { name = "the Warband asks for Breach at the bell, so the buy phase's toggle takes the coming fight", fn = function()
        local was = Breach.enabled
        local opts = Warband.battleOpts(Warband.new(7), {})
        Breach.enabled = false
        assert(opts.breach() == false)
        Breach.enabled = true
        assert(opts.breach() == true)
        Breach.enabled = was
    end },
}
