-- CLASSES PARKED, LEVELS ARE QUESTS WON (2026-12-18, the author): "characters are unable to change
-- class, they just come with a native attribute growth chart similar to fire emblem. The character
-- levels will be equal to the quests completed. After each victory everyone levels up."
--
-- Held through the models: Player.companyLevel / winQuest / levelCompany, Growth.chartOf and its seeded
-- bonus (Growth.bonusFor), the parked equip gate, and the parked first pick.

local Class = require("models.class")
local Growth = require("models.growth")
local Character = require("models.character")
local Experience = require("models.experience")
local Player = require("models.player")
local Item = require("models.item")
local Save = require("models.save")

local function company(ids)
    local p = Player.new()
    p.descentRun = nil
    p.seed = 424242
    p.roster = {}
    for _, id in ipairs(ids) do p.roster[#p.roster + 1] = Character.instantiate(id) end
    return p
end

local function sum(t)
    local n = 0
    for _, v in pairs(t or {}) do n = n + v end
    return n
end

-- UN-PARKED 2026-12-22 (the condensed rift, docs/rift.md): classes, technique, experience and the equip
-- gate are live again. The cases below are the PARKED game, held under its flags for their own length
-- (tests/support/parked.lua), so it stays one flag from coming back and does not rot.
local live = {
    { name = "technique, experience and changing class are live; the equip gate is parked", fn = function()
        -- Parked again 2026-12-26, and un-parked 2026-12-29 (the author: "We will unpark changing classes").
        assert(Class.CHANGE_PARKED == false, "changing class is live")
        assert(Class.TECHNIQUE_PARKED == false, "technique is banked again")
        assert(Experience.PARKED == false, "experience levels a body again")
        -- Parked again 2026-12-26: every body wears every item (a find refused by class felt bad).
        assert(Character.EQUIP_GATE_PARKED == true, "the class-level equip gate is parked")
    end },
}

local cases = require("tests.support.parked")({

    { name = "the company's level is one more than the quests it has won", fn = function()
        local p = company({ "character_avatar" })
        assert(Player.companyLevel(p) == 1, "a company that has won nothing is level 1")
        p.questsWon = 4
        assert(Player.companyLevel(p) == 5, "four quests won is level 5")
        p.questsWon = 10000
        assert(Player.companyLevel(p) == Growth.LEVEL_CAP, "clamped to the cap")
    end },

    { name = "a quest won levels EVERY body on the roster by one, bench included", fn = function()
        local p = company({ "character_avatar", "character_rowan", "character_xin", "character_gyeom",
            "character_avatar" })
        p.roster[5] = Character.instantiate("character_rowan") -- a fifth body: the bench
        local ups = Player.winQuest(p)
        assert(p.questsWon == 1, "the count climbed")
        assert(#ups == #p.roster, "every body levelled, got " .. #ups)
        for _, char in ipairs(p.roster) do
            assert(char.level == 2, (char.name or char.id) .. " should be level 2, is " .. tostring(char.level))
        end
    end },

    { name = "experience earned in a fight levels nobody", fn = function()
        local p = company({ "character_rowan" })
        local char = p.roster[1]
        Experience.award(char, Experience.totalFor(10))
        assert(Experience.resolve(char) == nil and char.level == 1, "xp is banked but read into nothing")
        assert(#Experience.resolveParty(p.roster) == 0, "the post-fight seam levels nobody")
    end },

    { name = "a level is the native chart plus BONUS_POINTS rolled onto the chart's own stats", fn = function()
        local p = company({ "character_rowan" })
        local char = p.roster[1]
        local chart = Growth.chartOf(char, true)
        local ups = Player.winQuest(p)
        local gains = ups[1].gains
        assert(sum(gains) == sum(chart) + Growth.BONUS_POINTS,
            "gains " .. sum(gains) .. " should be the chart's " .. sum(chart) .. " + " .. Growth.BONUS_POINTS)
        for stat, amount in pairs(gains) do
            assert(chart[stat], "a bonus point landed on " .. stat .. ", which the chart does not grow")
            assert(amount >= chart[stat], stat .. " gained less than its chart")
        end
    end },

    { name = "the bonus is seeded: the same save rolls the same, another save may not", fn = function()
        local a = Character.instantiate("character_xin")
        local rolls = {}
        for level = 2, 30 do
            local one = Growth.bonusFor(a, level, 99)
            local two = Growth.bonusFor(a, level, 99)
            for stat, n in pairs(one) do assert(two[stat] == n, "the same seed rolled differently") end
            local key = {}
            for stat, n in pairs(one) do key[#key + 1] = stat .. n end
            table.sort(key)
            rolls[table.concat(key)] = true
        end
        local kinds = 0
        for _ in pairs(rolls) do kinds = kinds + 1 end
        assert(kinds > 1, "twenty-nine levels rolled one outcome: that is not a roll")
        assert(next(Growth.bonusFor(a, 2, nil)) == nil, "no seed, no bonus (enemies, drafts, netplay)")
    end },

    { name = "the avatar grows by her own authored chart, meeting the class floors", fn = function()
        local def = Character.defs.character_avatar
        assert(def.growthChart, "the avatar's blueprint carries a growthChart")
        local char = Character.instantiate("character_avatar")
        local chart = Growth.chartOf(char, true)
        for stat, amount in pairs(def.growthChart) do
            assert(chart[stat] == amount, "chartOf should read the authored chart for " .. stat)
        end
        assert(sum(chart) ~= sum(Growth.defs.novice), "the avatar no longer grows by the Novice's table")
        assert(Growth.meetsSurvivabilityFloor(chart, false) and Growth.meetsSurvivabilityFloor(chart, true),
            "the avatar's chart must clear the survivability floor on both channels")
        assert(Growth.meetsLethalityFloor(chart), "the avatar's chart must clear the lethality floor")
    end },

    { name = "a stale declaration does not move a body's chart while class change is parked", fn = function()
        local char = Character.instantiate("character_rowan")
        local before = Growth.chartOf(char, true)
        char.declaredClass = "mage"
        local after = Growth.chartOf(char, true)
        for stat, amount in pairs(before) do assert(after[stat] == amount, stat .. " moved with the declaration") end
        assert(sum(after) == sum(before), "the chart is the blueprint's")
    end },

    { name = "a newcomer joins at the company's level", fn = function()
        local p = company({ "character_avatar" })
        p.questsWon = 3
        Player.levelCompany(p)
        local joined = Player.recruit(p, "character_rowan")
        assert(joined and joined.level == 4, "a recruit joins at level 4, got " .. tostring(joined and joined.level))
    end },

    { name = "levels and rolled gains survive a save, and nothing levels down", fn = function()
        local p = company({ "character_rowan" })
        Player.winQuest(p)
        Player.winQuest(p)
        local hp = p.roster[1].stats.health.max
        local back = Save.restore(Save.snapshot(p))
        assert(back.questsWon == 2, "the count is saved")
        local char = back.roster[1]
        assert(char.level == 3 and char.stats.health.max == hp, "the level and its rolled gains come back")
        back.questsWon = 0
        Player.levelCompany(back)
        assert(char.level == 3, "a body is never levelled down")
    end },

    { name = "anyone may equip anything: the class-level gate is parked", fn = function()
        local char = Character.instantiate("character_rowan")
        local gated
        for id, def in pairs(Item.defs) do
            local item = Item.instantiate(id)
            local class, need = Character.levelRequirement(item)
            if class and need > 3 and Character.canCarry(char, item) then gated = item break end
        end
        assert(gated, "expected some piece with a level requirement")
        assert(Character.canEquip(char, gated), "a level-gated piece equips while the gate is parked")
    end },

    { name = "no first pick is owed while class change is parked", fn = function()
        local p = company({ "character_avatar" })
        p.classPick = true
        assert(not Class.pickOwed(p, p.roster[1]), "a parked pick is never owed")
    end },
    { name = "a quest's enemies spawn at the company's level, whatever the tier", fn = function()
        local QuestRun = require("models.quest_run")
        local p = company({ "character_avatar", "character_rowan", "character_xin", "character_gyeom" })
        p.questsWon = 2
        local run = QuestRun.new(QuestRun.testPosting(15), 15)
        local fight
        for _, node in pairs(run.map.nodes) do
            if node.kind == "fight" and (not fight or node.id < fight.id) then fight = node end
        end
        assert(fight, "a tier-15 map deals a fight")
        local opts = QuestRun.battleOpts(run, fight, p, {})
        assert(opts and opts.enemyLevel == 3, "enemies follow the company (level 3), got "
            .. tostring(opts and opts.enemyLevel))
        assert(opts.spawnFloor == false, "the tier's floor no longer props the enemy up")
        assert((opts.floorLevel or 0) > 3, "the tier still pays as tier 15 (floorLevel is the purse)")
        assert(Growth.spawn("character_bandit", opts.enemyLevel, opts.spawnFloor).level == 3,
            "a body minted for the fight stands at the company's level")
    end },

    { name = "technique is parked: a class level is the body's level, in every class", fn = function()
        assert(Class.TECHNIQUE_PARKED == true, "technique is parked")
        local char = Character.instantiate("character_rowan")
        char.level = 6
        assert(Class.classLevel(char, "knight") == 5 and Class.classLevel(char, "mage") == 5,
            "level 6 holds rung 5 in every class")
        char.level = 99
        assert(Class.classLevel(char, "knight") == Class.CLASS_LEVEL_CAP, "capped at the class cap")
        local p = company({ "character_rowan" })
        Player.winQuest(p)
        Player.winQuest(p)
        assert(Class.rosterLevel(p, "mage") == 2, "two quests won open rung 2 on every shelf")
        assert(Player.standing(p) == 3, "standing counts each body's rung once")
    end },

    { name = "the forge bills gold where it billed technique, and every house forges", fn = function()
        local Forge = require("models.forge")
        local gold, tech = Forge.due({ gold = 10, technique = 5 }, "technique")
        assert(tech == 0 and gold == 10 + 5 * Forge.GOLD_PER_TECHNIQUE, "a technique track is paid in gold")
        assert(not Forge.untrained(Player.new(), "ninja"), "no class needs unlocking to forge its gear")
    end },
})

table.insert(cases, 1, live[1])
return cases
