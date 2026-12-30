-- The delve simulator: run with
--
--     & "E:\LOVE\lovec.exe" . delve-sim [runs=5] [saves=4] [seed=S] [doors=smart|seek|avoid] [quests=N]
--                                       [maxFloor=N] [rooms=N] [nohaul] [verbose]
--
-- WHAT A RUN OF THE CONDENSED RIFT (docs/rift.md) ACTUALLY COSTS A FRESH SAVE, played end to end: how deep a
-- company gets, where it dies, how many fights a floor really holds once a player picks the doors, how long
-- those fights run, and what the company looks like after a few trips. tools/run_sim.lua answers the same
-- question for the parked fifteen-floor overworld; nothing measured the delve until this.
--
-- THE SCREEN IS THE GAME'S OWN. The run is driven through states/delve.lua's own `press` (fetched off its
-- keypress handler as an upvalue, so the screen file carries no hook for this tool): taking a door, the
-- stair's Descend and Climb out. Every room's logic -- the chest and its mimic, the merchant's relics, the
-- altar, the camp, the "?", the stranger's quest, the general's lines, the elite's relic, Delve.won, the
-- wipe and the climb -- runs exactly as it does on screen. What is replaced:
--
--   * Every pop-up panel's constructor, by a stub that records what it offered; the POLICY below answers it.
--   * states/battle.lua, by a headless twin (SimBattle) that builds the fight through EncounterBattle as
--     Battle.enter does, plays it through models/autobattle.lua with the dice live (Combat.FORCE_HIT off),
--     ticks waves and settles objectives between unit-turns, and then does battle.lua's win()/lose()/
--     finishBattle() bookkeeping (xp, bonds, class deeds and the company tally, spoils, the fallen) before
--     handing back to the delve's own onWin/onLoss.
--   * Conversations are skipped (every scene "accepts", so a "?" scene's choices are not taken). Saving
--     and sound are off.
--   * Between runs, the city's bookkeeping the loop reads: the hub's Player.restore and the Ward (rest an
--     injury off, or pay it off while the purse allows). Shopping, forging, hiring and the supper are NOT
--     simulated.
--
-- WHAT IT DOES NOT DO, so the table is read for what it is:
--   * NOBODY RE-EQUIPS. Finds land in the bag and go home to the stash; the company fights every run in
--     what a skipped Act 0 left in its grids. Growth here is levels and relics only, so depth is
--     UNDER-read against a player who wears what they find.
--   * The camp's Potions row is never opened; draughts are drunk only if the autobattle AI drinks them.
--   * Autobattle plays the company with the enemy's planner, which is defensible rather than optimal
--     (docs: campaign-ai-is-not-optimal); a human usually does better.
--
-- SEEDED, BUT NOT BIT-FOR-BIT REPEATABLE ACROSS PROCESSES, for run_sim's reason: this LuaJIT randomises
-- `pairs` order per process and combat ties ride it. Read the table as a sample.

local Character = require("models.character")
local Class = require("models.class")
local Combat = require("models.combat")
local Delve = require("models.delve")
local Descent = require("models.descent")
local EncounterBattle = require("models.encounter_battle")
local Experience = require("models.experience")
local Injury = require("models.injury")
local Item = require("models.item")
local Player = require("models.player")
local Relic = require("models.relic")
local RiftQuest = require("models.rift_quest")
local Seed = require("models.seed")

local M = {}

M.SEED_BASE = 20261227

-- THE POLICY. Printed at the top of every report; change it here or on the command line.
M.POLICY = {
    doors = "smart",        -- smart | seek (always a fight, elites first) | avoid (a fight only when forced)
    campBelow = 0.60,       -- smart: take a Camp door when the company's health share is under this...
    eliteAbove = 0.70,      -- ...an Elite door when it is over this...
    fightAbove = 0.50,      -- ...a plain fight over this (under it, any non-fight door first)
    errandAbove = 0.50,     -- a rift quest's marked door when health is over this
    climbBelow = 0.40,      -- at a stair, climb out under this health share (the Crown always climbs)
    quests = 4,             -- postings taken at the Gate, up to RiftQuest.MAX_TAKEN
    altar = true,           -- pay a Sin's Altar when the purse allows
    stone = false,          -- take the Weeping Stone's bargain
    buyRelics = true,       -- buy the merchant's relics, cheapest first, while the purse allows
    treatCost = true,       -- the Ward: pay an injury off while the purse allows, else rest it
    maxTurns = 400,         -- a fight undecided after this many unit-turns is a stall, played as a loss
    maxFloor = nil,         -- climb out at this floor's stair whatever the health (a quick check)
}

local function fmt(...) return string.format(...) end

-- ---------------------------------------------------------------------------
-- The harness: stubs in, stubs out
-- ---------------------------------------------------------------------------

local saved = {}
local function swap(tbl, key, value)
    saved[#saved + 1] = { tbl = tbl, key = key, value = tbl[key] }
    tbl[key] = value
end
local function restoreAll()
    for i = #saved, 1, -1 do
        local s = saved[i]
        s.tbl[s.key] = s.value
    end
    saved = {}
end

local sim -- the live simulation state (one save at a time)

local function fakeFont()
    local f = {}
    function f.getHeight() return 16 end
    function f.getWidth(_, s) return #(tostring(s or "")) * 8 end
    function f.getWrap(_, s, w)
        s = tostring(s or "")
        local lines = {}
        for line in s:gmatch("[^\n]+") do lines[#lines + 1] = line end
        return math.min(#s * 8, w or 0), lines
    end
    function f.getLineHeight() return 1 end
    function f.setLineHeight() end
    function f.setFilter() end
    function f.getAscent() return 12 end
    function f.getDescent() return 4 end
    function f.getBaseline() return 12 end
    function f.hasGlyphs() return true end
    function f.setFallbacks() end
    return f
end

local function stubPanels()
    local items = love.filesystem.getDirectoryItems("ui/panels")
    table.sort(items)
    for _, file in ipairs(items) do
        local name = file:match("^(.+)%.lua$")
        if name then
            local ok, mod = pcall(require, "ui.panels." .. name)
            if ok and type(mod) == "table" and type(mod.new) == "function" then
                swap(mod, "new", function(a, b)
                    local opts = (type(a) == "table" and a ~= mod) and a or b
                    return { simKind = name, opts = opts or {} }
                end)
            end
        end
    end
end

-- An upvalue of `fn` by name, or an error naming it: the tool reaches the screen's own locals this way,
-- and a rename there should fail here loudly rather than drive something else.
local function upvalue(fn, name)
    for i = 1, 200 do
        local n, v = debug.getupvalue(fn, i)
        if not n then break end
        if n == name then return v end
    end
    error("delve_sim: states/delve.lua no longer has a local `" .. name .. "` reachable from its keypress handler")
end

-- ---------------------------------------------------------------------------
-- The company
-- ---------------------------------------------------------------------------

local function run() return (Delve.current(sim.player)) end

-- The expedition's health share, a body down since the last Camp counting as empty.
local function companyHealth()
    local r = run()
    local cur, max = 0, 0
    for _, c in ipairs(Descent.party(sim.player.descentRun, sim.player)) do
        local hp = c.stats and c.stats.health
        if type(hp) == "table" then
            max = max + (hp.max or 0)
            if not (r and r.downed and r.downed[c.id]) then
                cur = cur + math.min(hp.max or 0, math.max(0, hp.current or 0)) -- an overheal is not extra health
            end
        end
    end
    return max > 0 and cur / max or 0
end

local function anyDowned()
    local r = run()
    return r and r.downed and next(r.downed) ~= nil
end

local function shortName(char)
    return (tostring(char.name or char.id):gsub("^character_", "")):sub(1, 2)
end

local function companySnapshot(player)
    local levels, injuries = {}, {}
    for _, c in ipairs(player.roster or {}) do
        local n = shortName(c)
        levels[#levels + 1] = n .. (c.level or 1)
        local k = Injury.count(player, c.id)
        if k > 0 then injuries[#injuries + 1] = n .. k end
    end
    return { levels = table.concat(levels, " "),
        injuries = #injuries > 0 and table.concat(injuries, " ") or "-", roster = #(player.roster or {}) }
end

local function questsDone(player)
    local n = 0
    for _, v in pairs(player.questsDone or {}) do n = n + (v or 0) end
    return n
end

local function freshSave(seed)
    local prologue = require("states.prologue")
    local player = Player.new()
    player.seed = seed
    prologue.skip(player)
    local joins = require("models.conversation").pendingJoins
    if joins then for i = #joins, 1, -1 do joins[i] = nil end end
    Player.restore(player)
    return player
end

-- The Ward between trips: pay each injury off while the purse allows (policy), then rest what is left.
local function ward()
    local player = sim.player
    local paid, rested = 0, 0
    for _, entry in ipairs(Injury.injured(player)) do
        local id = entry.char.id
        if Injury.resting(player, id) <= 0 then
            while M.POLICY.treatCost and Injury.count(player, id) > 0 and (player.gold or 0) >= Injury.TREAT_COST do
                if not Injury.treat(player, id) then break end
                paid = paid + 1
            end
            if Injury.count(player, id) > 0 and Injury.rest(player, id) > 0 then rested = rested + 1 end
        end
    end
    Player.restore(player)
    return paid, rested
end

-- ---------------------------------------------------------------------------
-- SimBattle: states/battle.lua with nobody watching
-- ---------------------------------------------------------------------------

local SimBattle = {}

local function releaseParty(combat)
    for _, unit in ipairs(combat.units) do
        if unit.side == "party" then Combat.releaseClaims(unit.char) end
    end
end

function SimBattle.enter(self, opts)
    local Autobattle = require("models.autobattle")
    local Waves = require("models.waves")
    local Status = require("models.status")
    SimBattle.combat, SimBattle.fallen, SimBattle.routed, SimBattle.lastTally = nil, nil, nil, nil
    sim.fightIndex = sim.fightIndex + 1
    local seed = Seed.mix(sim.saveSeed, sim.fightIndex)
    local r = run()
    local floor = r and r.floor or 0
    local hpBefore = companyHealth()

    local bopts = {}
    for k, v in pairs(opts) do bopts[k] = v end
    bopts.seed = seed
    local player = opts.player
    local built = EncounterBattle.build(bopts)
    local combat = built.combat
    combat.xpCeiling = opts.xpCeiling
    combat.noClassCredit = opts.classCredit == false or nil
    combat.bonds = (player and opts.classCredit ~= false) and require("models.bond").snapshot(player) or nil
    combat.purse = {
        get = function() return (player and player.gold) or 0 end,
        spend = function(n)
            local have = (player and player.gold) or 0
            local take = math.max(0, math.min(math.floor(tonumber(n) or 0), have))
            if take > 0 then Player.spendGold(player, take) end
            return take
        end,
        add = function(n) Player.addGold(player, n) end,
        unit = "g",
    }
    combat.playerSide = "party"
    combat.stash = opts.stash
    combat.waveState = {}

    -- The deploy phase, committed as the player's auto-placement would (battle.lua's commitDeploy).
    local deployed, front = EncounterBattle.autoDeploy(combat, built.arena, opts.party or {})
    local resolved = opts.resolveOpening and opts.resolveOpening(deployed, front) or {}
    local traits, relicBonus = resolved.relicTraits, resolved.relicBonus
    for _, u in ipairs(combat.units) do
        if u.side == "party" and u.char then
            u.relicTraits = traits and traits[u.char] or nil
            u.meal = opts.meal
            u.relicBonus = relicBonus
        end
    end
    for _, entry in ipairs(combat.bench or {}) do
        entry.relicTraits = traits and traits[entry.char] or nil
        entry.meal, entry.relicBonus = opts.meal, relicBonus
    end
    if relicBonus then
        Combat.applyPassives(combat)
        Combat.applyUnitRules(combat)
    end
    Player.noteDeployed(player, deployed)
    Combat.openBattle(combat)
    for _, boon in ipairs(resolved.openingBoons or {}) do
        if boon.side then
            Combat.dressSide(combat, boon.side, boon.id, boon.opts)
        else
            for _, unit in ipairs(combat.units) do
                if unit.side == "party" and unit.char == boon.char and unit.alive then
                    Status.apply(combat, unit, boon.id, boon.opts)
                    break
                end
            end
        end
    end
    for _, unit in ipairs(combat.units) do
        if unit.alive and unit.char then
            for _, it in ipairs(Character.eachItem(unit.char)) do
                for _, b in ipairs(require("models.curse").openingBoons(it)) do
                    Status.apply(combat, unit, b.id, b.opts)
                end
            end
        end
    end
    local obj = combat.objective
    if obj and obj.type and obj.type ~= "killAll" then
        for _, u in ipairs(combat.units) do
            if u.side == "party" and Combat.isPlayerControlled(u) then u.postureOverride = "objective" end
        end
    end
    SimBattle.combat = combat

    local depth = opts.depth or 1
    local ctx = { depth = depth, rung = opts.rung, biome = opts.biome, quest = opts.quest,
        encounterKind = opts.encounter and opts.encounter.kind,
        encounterCap = require("models.encounter").capOf(opts.encounter) }
    local grow = { level = opts.enemyLevel, floor = opts.floorLevel }
    local calls, partyTurns = 0, 0
    -- WHOSE TURN: Autobattle opens every turn through Combat.startTurn, so a turn the company's body takes
    -- is counted there -- each one is a decision a player would have made by hand.
    local startTurn = Combat.startTurn
    Combat.startTurn = function(c, ...)
        local u = startTurn(c, ...)
        if u and u.side == "party" and Combat.isPlayerControlled(u) then partyTurns = partyTurns + 1 end
        return u
    end
    local ok, result, turns = xpcall(function() return Autobattle.run(combat, {
        maxTurns = M.POLICY.maxTurns,
        between = function(c)
            calls = calls + 1
            Waves.tick(c, ctx, grow)
            Combat.settleObjective(c)
        end,
    }) end, debug.traceback)
    Combat.startTurn = startTurn
    local crash
    if not ok then
        crash = tostring(result)
        result, turns = "crash", calls - 1
    end

    local foes = 0
    for _, spec in ipairs(built.enemyUnits or {}) do if spec.char then foes = foes + 1 end end
    -- A guardian's fight carries no encounter name; its objective does (QuestRun.battleOpts).
    local objName = opts.quest and opts.quest.map and opts.quest.map.objective and opts.quest.map.objective.name
    local rec = { id = objName or (opts.encounter and (opts.encounter.name or opts.encounter.id)) or "?",
        door = sim.door or "?", floor = floor, turns = turns or 0, partyTurns = partyTurns,
        result = result, foes = foes, hpBefore = hpBefore }
    sim.run.fights[#sim.run.fights + 1] = rec
    Combat.returnStripped(combat)

    local function report(extra)
        rec.hpAfter = companyHealth()
        if not sim.verbose then return end
        local down = {}
        for _, u in ipairs(combat.units) do
            if u.side == "party" and Combat.isPlayerControlled(u) and not u.alive then
                down[#down + 1] = tostring(u.char and u.char.name)
            end
        end
        print(fmt("      f%d %-9s %-36s %-5s %3d turns (%3d ours) %d foes, hp %3d%%%s%s", floor, rec.door,
            tostring(rec.id):sub(1, 36), tostring(rec.result), rec.turns, partyTurns, foes, math.floor(hpBefore * 100),
            #down > 0 and (" [" .. table.concat(down, ", ") .. " down]") or "", extra or ""))
    end

    if result == "win" then
        -- battle.lua's win()
        local saved_, ofMany = Combat.protectedCount(combat)
        local rescue = { saved = saved_, of = ofMany, delvers = require("models.delver").survivors(combat) }
        if player and opts.xpOnWin then
            combat.xpCeiling = nil
            for _, u in ipairs(combat.units or {}) do
                if u.char and Combat.isPlayerControlled(u) and not u.summoned and (u.char.xp or 0) < opts.xpOnWin then
                    Experience.credit(combat, u.char, opts.xpOnWin - (u.char.xp or 0))
                end
            end
        end
        if player and combat.xpByChar then Experience.resolveOnBoard(combat.units, player.roster) end
        if player and combat.bonds then
            require("models.bond").settle(player, combat.units, combat.bondDeeds)
        end
        SimBattle.fallen = Combat.reviveFallenParty(combat)
        if obj and (obj.type ~= "killAll" or combat.escaped or combat.fled) then Combat.rout(combat) end
        releaseParty(combat)
        -- battle.lua's finishBattle("win")
        if player then
            Class.bankDeeds(combat, player)
            SimBattle.lastTally = Class.companyTally(combat, player)
        end
        local paying = built.enemyUnits
        local gone = combat.escaped
        if gone then
            paying = {}
            for _, spec in ipairs(built.enemyUnits or {}) do
                if spec.char ~= gone.char then paying[#paying + 1] = spec end
            end
        end
        local spoils = EncounterBattle.spoils({
            encounter = opts.encounter, enemyUnits = paying, depth = depth, floorLevel = opts.floorLevel,
            houseMaterial = opts.houseMaterial, combat = combat, rescue = rescue, player = player,
            run = player and player.descentRun or nil,
        })
        if spoils and opts.objectiveReward then spoils.awarded = opts.objectiveReward() end
        if spoils and rescue.delvers and #rescue.delvers > 0 then spoils.delvers = rescue.delvers end
        if opts.spoilsFor then spoils = opts.spoilsFor(spoils) end
        if player and combat.xpByChar then
            local fielded = {}
            for _, u in ipairs(combat.units or {}) do
                if u.char and Combat.isPlayerControlled(u) and not u.summoned then fielded[#fielded + 1] = u.char end
            end
            Experience.payBench(player.roster, fielded, combat.xpByChar)
        end
        rec.gold = (spoils and spoils.gold) or 0
        rec.loot = spoils and spoils.loot and #spoils.loot or 0
        sim.run.pieces = sim.run.pieces + rec.loot
        report(fmt(", +%dg, %d piece(s)", rec.gold, rec.loot))
        if opts.onWin then opts.onWin(spoils) end
        return
    end

    -- battle.lua's lose(); an undecided fight is a stall, and with no fleeing in the rift it ends the run.
    if result == nil then rec.result = "stall" end
    if result == "crash" then
        local where = crash:match("^[^\n]*") or crash
        sim.run.notes[#sim.run.notes + 1] = "engine error in " .. tostring(rec.id) .. ": " .. where
        sim.crashTraces[#sim.crashTraces + 1] = crash
    end
    SimBattle.fallen = Combat.fallenParty(combat)
    for _, char in ipairs(Combat.spentParty(combat)) do SimBattle.fallen[#SimBattle.fallen + 1] = char end
    SimBattle.routed = not Combat.eliminated(combat, "party")
    -- A loss with somebody standing is an objective lost (a charge killed, a clock run out), not a wipe.
    if rec.result == "loss" and SimBattle.routed then rec.result = "objective lost" end
    sim.run.endedBy = fmt("%s on floor %d (%s)", tostring(rec.id), floor, rec.result)
    report()
    releaseParty(combat)
    if opts.onLoss then opts.onLoss() end
end

function SimBattle.update() end
function SimBattle.draw() end

-- ---------------------------------------------------------------------------
-- Answering the screen
-- ---------------------------------------------------------------------------

local function call(fn, ...) if type(fn) == "function" then fn(...) return true end return false end
local function note(text) if sim.verbose then print("        " .. text) end end

local function answer(panel)
    local kind, o = panel.simKind, panel.opts
    local player = sim.player
    if kind == "loot_reveal" then
        return call(o.onCollect) or call(o.onCancel)
    elseif kind == "relic_offer" then
        if o.offer and o.offer[1] then
            note("relic: took " .. tostring(o.offer[1].id))
            sim.run.relicsTaken = sim.run.relicsTaken + 1
            return call(o.onTake, o.offer[1])
        end
        return call(o.onLeave)
    elseif kind == "relic_reveal" then
        local priced = o.priceLabel ~= nil
        local stone = priced and tostring(o.priceLabel):find("maximum health")
        local want = not priced or (stone and M.POLICY.stone) or (not stone and M.POLICY.altar)
        if want and o.canPay ~= false then
            note("relic: took " .. tostring(o.relic and o.relic.id) .. (priced and (" (" .. o.priceLabel .. ")") or ""))
            sim.run.relicsTaken = sim.run.relicsTaken + 1
            return call(o.onTake)
        end
        return call(o.onLeave)
    elseif kind == "merchant" then
        if M.POLICY.buyRelics then
            local rows = {}
            for _, row in ipairs(o.stock or {}) do
                if row.relic and not row.bought then rows[#rows + 1] = row end
            end
            table.sort(rows, function(a, b) return (a.price or 0) < (b.price or 0) end)
            for _, row in ipairs(rows) do
                if (player.gold or 0) >= (row.price or math.huge) and o.onBuy and o.onBuy(row) then
                    note(fmt("merchant: bought %s for %dg", tostring(row.id), row.price or 0))
                    sim.run.relicsTaken = sim.run.relicsTaken + 1
                    sim.run.spent = sim.run.spent + (row.price or 0)
                end
            end
        end
        return call(o.onClose)
    elseif kind == "rest_choice" then
        return call(o.onHeal) or call(o.onClose)
    elseif kind == "choice" then
        -- The stair's quest report: every option goes home.
        local opts = o.options or {}
        local last = opts[#opts]
        if last then return call(last.cb) end
        return call(o.onClose)
    end
    sim.unknown[kind] = (sim.unknown[kind] or 0) + 1
    return call(o.onClose) or call(o.onLeave) or call(o.onCancel) or call(o.onDone) or call(o.onCollect)
end

local function settle()
    local dv = require("states.delve")
    for _ = 1, 40 do
        if sim.ended then dv.panel = nil return end
        local p = dv.panel
        if not p then return end
        if type(p) ~= "table" or not p.simKind then dv.panel = nil return end
        answer(p)
        if dv.panel == p then dv.panel = nil end
    end
    dv.panel = nil
end

-- ---------------------------------------------------------------------------
-- The policy's picks
-- ---------------------------------------------------------------------------

local FIGHTS = { fight = true, elite = true, companion = true, boss = true }

local function firstOf(doors, kinds)
    for _, want in ipairs(kinds) do
        for i, d in ipairs(doors) do
            if want == "errand" and d.riftQuest then return i end
            if d.kind == want and not d.riftQuest then return i end
        end
    end
    return nil
end

local NONFIGHT = { "treasure", "merchant", "shrine", "event", "rest" }

function M.pickDoor(doors, health, downed, policy)
    policy = policy or M.POLICY
    if #doors == 1 then return 1 end
    local mode = policy.doors
    if mode == "seek" then
        return firstOf(doors, { "elite", "errand", "fight", "companion" }) or 1
    elseif mode == "avoid" then
        return firstOf(doors, { "rest", "treasure", "merchant", "shrine", "event" })
            or firstOf(doors, { "fight", "errand", "elite" }) or 1
    end
    -- smart
    if (health < policy.campBelow or downed) then
        local i = firstOf(doors, { "rest" })
        if i then return i end
    end
    if health >= policy.errandAbove then
        local i = firstOf(doors, { "errand" })
        if i then return i end
    end
    if health >= policy.eliteAbove then
        local i = firstOf(doors, { "elite" })
        if i then return i end
    end
    if health >= policy.fightAbove then
        local i = firstOf(doors, { "fight", "treasure", "event", "merchant", "shrine" })
        if i then return i end
    end
    return firstOf(doors, NONFIGHT) or firstOf(doors, { "fight", "errand", "elite" }) or 1
end

-- ---------------------------------------------------------------------------
-- A run
-- ---------------------------------------------------------------------------

local function playRun(index)
    local State = require("states")
    local dv = require("states.delve")
    local press = upvalue(dv.keypressed, "press")
    local player = sim.player

    sim.run = { index = index, fights = {}, rooms = {}, notes = {}, relicsTaken = 0, spent = 0, pieces = 0,
        floor = 1, stairs = 0 }
    sim.ended, sim.door = nil, nil

    -- THE CITY between trips: the hub's restore, then the Ward.
    if index > 1 then
        Player.restore(player)
        sim.run.wardPaid, sim.run.wardRested = ward()
    end
    sim.run.goldStart = player.gold or 0
    sim.run.questsBefore = questsDone(player)

    -- THE GATE: take postings (states/gate.lua's toggle), then Go down (its descend()).
    local taken = {}
    for _, p in ipairs(RiftQuest.board(player)) do
        if #RiftQuest.taken(player) >= math.min(M.POLICY.quests, RiftQuest.MAX_TAKEN) then break end
        if not p.taken and RiftQuest.take(player, p.id) then taken[#taken + 1] = p.title or p.id end
    end
    sim.run.quests = taken
    if not Descent.gateCoached(player) then Descent.markGateCoached(player) end
    player.descentRun = nil
    Player.unpack(player)
    Delve.begin(player, Seed.mix(sim.saveSeed, 31, index), nil)
    sim.run.party = #Descent.party(player.descentRun, player)
    Player.active = player
    note(fmt("run %d: party %d, gold %d, quests: %s", index, sim.run.party, sim.run.goldStart,
        #taken > 0 and table.concat(taken, "; ") or "none"))
    State.switch(dv, { player = player })
    settle()

    local guard = 0
    while not sim.ended do
        guard = guard + 1
        local r = run()
        if not r or guard > 400 then
            sim.run.notes[#sim.run.notes + 1] = "driver lost the run"
            break
        end
        sim.run.floor = r.floor
        if r.atStair then
            sim.run.stairs = r.floor
            local health = companyHealth()
            local leave = Delve.isCrown(r.floor) or health < M.POLICY.climbBelow
                or (M.POLICY.maxFloor and r.floor >= M.POLICY.maxFloor)
            note(fmt("stair %d: health %d%%, %s", r.floor, math.floor(health * 100), leave and "climb out" or "descend"))
            if leave then
                sim.climbing = true
                press({ kind = "climb" })
            else
                press({ kind = "descend" })
            end
        else
            local doors = Delve.doors(r)
            local i = M.pickDoor(doors, companyHealth(), anyDowned())
            local d = doors[i]
            sim.door = d and (d.riftQuest and "errand" or d.kind) or "?"
            local row = sim.run.rooms[r.floor] or {}
            row[#row + 1] = sim.door
            sim.run.rooms[r.floor] = row
            press({ kind = "door", index = i })
        end
        settle()
    end
    sim.climbing = false

    sim.run.ending = sim.ended or "?"
    -- A STALL IS THE PLANNER'S, NOT THE GAME'S: the rift has no fleeing, so an undecided fight ends the run
    -- here exactly as a loss would, but it is named apart so it never reads as a wipe the game dealt.
    local last = sim.run.fights[#sim.run.fights]
    if sim.run.ending == "wipe" and last and (last.result == "stall" or last.result == "crash") then
        sim.run.ending = last.result
    end
    sim.run.goldLost = player.pendingGoldLost or 0
    player.pendingGoldLost = nil
    Player.restore(player)
    player.pendingRout, player.pendingDead = nil, nil
    sim.run.goldEnd = player.gold or 0
    sim.run.questsBanked = questsDone(player) - sim.run.questsBefore
    sim.run.company = companySnapshot(player)
    local wins = 0
    for _, f in ipairs(sim.run.fights) do if f.result == "win" then wins = wins + 1 end end
    sim.run.battles, sim.run.wins = #sim.run.fights, wins
    return sim.run
end

-- One fresh save played for `runs` delves.
function M.simulateSave(saveSeed, runs, verbose, opts)
    local State = require("states")
    local Arena = require("models.arena")
    local Sound = require("models.sound")
    local Conversation = require("models.conversation")

    opts = opts or {}
    local policyBefore = {}
    for k, v in pairs(M.POLICY) do policyBefore[k] = v end
    for k, v in pairs(opts.policy or {}) do M.POLICY[k] = v end

    sim = { saveSeed = saveSeed, fightIndex = 0, verbose = verbose, unknown = {}, runs = {}, crashTraces = {} }
    math.randomseed(saveSeed)
    if love.math and love.math.setRandomSeed then love.math.setRandomSeed(saveSeed) end

    local ok, err = xpcall(function()
        if not (love.window and love.window.isOpen and love.window.isOpen()) and love.graphics then
            swap(love.graphics, "newFont", function() return fakeFont() end)
            -- THE THEME CACHES EVERY FACE IT MAKES, for the life of the process, so a stub font made through it
            -- here would be what every later spec's Theme.body(24) got back. The getters are swapped instead,
            -- and their caches are never written.
            local Theme = require("ui.theme")
            for _, k in ipairs({ "display", "body", "displayItalic", "bodyItalic" }) do
                swap(Theme, k, function() return fakeFont() end)
            end
        end
        swap(Player, "save", function() end)
        swap(Player, "active", Player.active)
        swap(Combat, "FORCE_HIT", false)
        swap(Sound, "play", function() end)
        swap(Sound, "music", function() end)
        swap(Conversation, "play", function(_, onDone)
            if type(onDone) == "function" then onDone("accept") end
        end)
        swap(Arena, "randomSeed", function()
            sim.fightIndex = sim.fightIndex + 1
            return Seed.mix(saveSeed, 7777, sim.fightIndex)
        end)
        stubPanels()
        swap(package.loaded, "states.battle", SimBattle)
        local dv = require("states.delve")
        local hub, credits = require("states.hub"), require("states.credits")
        local realSwitch = State.switch
        swap(State, "current", State.current)
        swap(State, "switch", function(state, ...)
            if state == dv or state == SimBattle then return realSwitch(state, ...) end
            State.current = state
            if state == hub then
                sim.ended = sim.player.pendingRout and "wipe" or (sim.climbing and "climb" or "home")
                if sim.ended == "climb" and sim.run and Delve.FLOORS <= (sim.run.stairs or 0) then sim.ended = "crown" end
            elseif state == credits then
                sim.ended = "crown"
            else
                sim.ended = "other"
            end
        end)

        sim.player = freshSave(saveSeed)
        sim.start = companySnapshot(sim.player)
        for r = 1, runs do sim.runs[r] = playRun(r) end
    end, debug.traceback)
    restoreAll()
    for k in pairs(M.POLICY) do M.POLICY[k] = policyBefore[k] end
    local joins = Conversation.pendingJoins
    if joins then for i = #joins, 1, -1 do joins[i] = nil end end
    local dv = package.loaded["states.delve"]
    if dv then dv.panel, dv.player, dv.act0 = nil, nil, nil end
    if not ok then error(err, 0) end
    return { seed = saveSeed, runs = sim.runs, unknown = sim.unknown, start = sim.start,
        crashTraces = sim.crashTraces, final = companySnapshot(sim.player) }
end

-- ---------------------------------------------------------------------------
-- The report
-- ---------------------------------------------------------------------------

local function median(list)
    if #list == 0 then return nil end
    local t = {}
    for i, v in ipairs(list) do t[i] = v end
    table.sort(t)
    return t[math.floor((#t + 1) / 2)]
end

function M.policyLines()
    local keys = {}
    for k in pairs(M.POLICY) do keys[#keys + 1] = k end
    table.sort(keys)
    local out, line = {}, "  "
    for _, k in ipairs(keys) do
        local piece = k .. "=" .. tostring(M.POLICY[k]) .. "  "
        if #line + #piece > 110 then out[#out + 1] = line; line = "  " end
        line = line .. piece
    end
    out[#out + 1] = line
    return out
end

function M.report(args)
    args = args or {}
    local runs, saves, seed, verbose = 5, 4, M.SEED_BASE, false
    local policy = {}
    for _, a in ipairs(args) do
        a = tostring(a)
        local v
        v = a:match("^runs=(%d+)$"); if v then runs = tonumber(v) end
        v = a:match("^saves=(%d+)$"); if v then saves = tonumber(v) end
        v = a:match("^seed=(%d+)$"); if v then seed = tonumber(v) end
        v = a:match("^doors=(%a+)$"); if v then policy.doors = v end
        v = a:match("^quests=(%d+)$"); if v then policy.quests = tonumber(v) end
        v = a:match("^maxFloor=(%d+)$"); if v then policy.maxFloor = tonumber(v) end
        v = a:match("^climbBelow=([%d%.]+)$"); if v then policy.climbBelow = tonumber(v) end
        -- `nohaul`: fights pay the old chance rolls rather than Delve.HAUL, for a before/after.
        if a == "nohaul" then Delve.HAUL = {} end
        -- `rooms=N`: rooms before each guardian, for measuring a floor length before shipping one.
        v = a:match("^rooms=(%d+)$"); if v then Delve.ROOMS = tonumber(v) end
        if a == "verbose" then verbose = true end
    end
    for k, val in pairs(policy) do M.POLICY[k] = val end
    local t0 = os.clock()
    print(fmt("DELVE SIM -- %d save(s) x %d run(s), seed %d, dice live", saves, runs, seed))
    print("POLICY")
    for _, l in ipairs(M.policyLines()) do print(l) end
    print("  (nobody re-equips: the company fights in what it walked down with -- see the header)")
    print("")

    local results = {}
    for s = 1, saves do
        local saveSeed = Seed.mix(seed, s)
        if verbose then print(fmt("save %d (seed %d)", s, saveSeed)) end
        local res = M.simulateSave(saveSeed, runs, verbose, { policy = policy })
        results[s] = res
        print(fmt("save %d  seed %-9d start: %s", s, saveSeed, res.start.levels))
        print(fmt("  %-3s %-6s %5s %7s %6s %6s %7s %6s %6s %5s  %s", "run", "end", "floor", "fights", "turns", "ours",
            "relics", "drops", "gold", "qst", "why"))
        for r, run in ipairs(res.runs) do
            local turns, ours = 0, 0
            for _, f in ipairs(run.fights) do turns, ours = turns + f.turns, ours + f.partyTurns end
            print(fmt("  %-3d %-6s %5d %3d/%-3d %6d %6d %7d %6d %+6d %2d/%-2d %s", r, run.ending, run.floor, run.wins,
                run.battles, turns, ours, run.relicsTaken, run.pieces, run.goldEnd - run.goldStart,
                run.questsBanked, #run.quests, run.endedBy or ""))
            print(fmt("      levels %s | injured %s%s", run.company.levels, run.company.injuries,
                run.wardPaid and fmt(" | ward before: %d paid, %d rested", run.wardPaid, run.wardRested) or ""))
            if #run.notes > 0 then print("      notes: " .. table.concat(run.notes, "; ")) end
        end
        local unk = {}
        for k, v in pairs(res.unknown) do unk[#unk + 1] = k .. " x" .. v end
        table.sort(unk)
        if #unk > 0 then print("  panels closed unanswered: " .. table.concat(unk, ", ")) end
    end

    print("")
    print("BY RUN, ACROSS SAVES")
    print(fmt("  %-4s %7s %7s %7s %7s %13s %12s %12s", "run", "wipes", "stalls", "climbs", "crowns", "median floor",
        "mean fights", "fights/floor"))
    for r = 1, runs do
        local wipes, stalls, climbs, crowns, floors, fights, floorsSeen = 0, 0, 0, 0, {}, 0, 0
        for _, res in ipairs(results) do
            local run = res.runs[r]
            if run.ending == "wipe" then wipes = wipes + 1 end
            if run.ending == "stall" or run.ending == "crash" then stalls = stalls + 1 end
            if run.ending == "climb" then climbs = climbs + 1 end
            if run.ending == "crown" then crowns = crowns + 1 end
            floors[#floors + 1] = run.floor
            fights = fights + run.battles
            floorsSeen = floorsSeen + run.floor
        end
        print(fmt("  %-4d %3d/%-3d %3d/%-3d %3d/%-3d %3d/%-3d %13s %12.1f %12.1f", r, wipes, saves, stalls, saves,
            climbs, saves, crowns, saves,
            tostring(median(floors)), fights / saves, fights / math.max(1, floorsSeen)))
    end

    -- Per floor: the fights a company actually met there, how they went, and what they cost.
    print("")
    print("BY FLOOR, EVERY RUN")
    print(fmt("  %-5s %6s %6s %8s %10s %9s %8s %9s  %s", "floor", "fights", "won", "turns/f", "ours/f", "foes/f",
        "hp in", "hp out", "rooms taken (share)"))
    for floor = 1, Delve.FLOORS do
        local n, won, turns, ours, foes, hpIn, hpOut = 0, 0, 0, 0, 0, 0, 0
        local rooms, roomN = {}, 0
        for _, res in ipairs(results) do
            for _, run in ipairs(res.runs) do
                for _, f in ipairs(run.fights) do
                    if f.floor == floor then
                        n = n + 1
                        if f.result == "win" then won = won + 1 end
                        turns, ours, foes = turns + f.turns, ours + f.partyTurns, foes + f.foes
                        hpIn, hpOut = hpIn + (f.hpBefore or 0), hpOut + (f.hpAfter or 0)
                    end
                end
                for _, k in ipairs(run.rooms[floor] or {}) do
                    rooms[k] = (rooms[k] or 0) + 1
                    roomN = roomN + 1
                end
            end
        end
        if n > 0 or roomN > 0 then
            local parts = {}
            for k, v in pairs(rooms) do parts[#parts + 1] = { k = k, v = v } end
            table.sort(parts, function(a, b) return a.v > b.v or (a.v == b.v and a.k < b.k) end)
            local txt = {}
            for _, p in ipairs(parts) do txt[#txt + 1] = fmt("%s %d%%", p.k, math.floor(p.v / roomN * 100 + 0.5)) end
            local d = math.max(1, n)
            print(fmt("  %-5d %6d %5d%% %8.0f %10.0f %9.1f %7d%% %8d%%  %s", floor, n, math.floor(won / d * 100 + 0.5),
                turns / d, ours / d, foes / d, math.floor(hpIn / d * 100 + 0.5), math.floor(hpOut / d * 100 + 0.5),
                table.concat(txt, ", ")))
        end
    end

    local seen, any = {}, false
    for _, res in ipairs(results) do
        for _, trace in ipairs(res.crashTraces or {}) do
            local head = trace:match("^[^\n]*") or trace
            if not seen[head] then
                seen[head] = true
                if not any then print(""); print("ENGINE ERRORS (a fight threw; played as a loss)"); any = true end
                local lines, n = {}, 0
                for line in trace:gmatch("[^\n]+") do
                    n = n + 1
                    if n <= 7 then lines[#lines + 1] = "    " .. line end
                end
                print(table.concat(lines, "\n"))
            end
        end
    end
    print(fmt("  took %.1fs", os.clock() - t0))
    return results
end

-- A headless LÖVE error looks like a hang, so the report runs under a traceback and prints a failure.
function M.run(args)
    local ok, res = xpcall(function() return M.report(args) end, debug.traceback)
    if not ok then print("DELVE SIM FAILED: " .. tostring(res)) return nil end
    return res
end

return M
