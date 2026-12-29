-- A QUEST IN PROGRESS: one posting taken off the board, its map (models/quest_map.lua), where the
-- company stands on it, and the three ways it ends. Pure model -- no love.graphics -- so the spec can
-- walk a quest headless. states/quest_map.lua is the screen.
--
-- IT RIDES ON THE RIFT'S RUN CONTAINER, on purpose. `player.descentRun` is what the bag, the gold view
-- (Player.packOpen reads `descentRun.entry`), the wipe (Descent.wipe) and the party picker already read,
-- so a quest opens one (Descent.new) with its floor set to the posting's TIER and every one of those
-- keeps working unchanged. The tier IS the old depth axis renamed (approved B4): floorLevel, dangerLevel,
-- the encounter pool, the boss's size all read it through the same Descent calls a floor did.
--
-- WHAT A QUEST ENDS ON (approved U1/U2, and the author's U4 note, "need to win"):
--   * THE BOSS FALLS -- the bag comes home and the quest counts as a trip (Gate.homecoming).
--   * A WIPE -- the rift's rule, unchanged: the fallen are injured, the bag is lost, fallen hires die.
--     It does NOT count as a trip.
--   * ABANDONED between nodes -- the bag comes home, no reward, and it does not count either.
--
-- WHAT A FIGHT PAYS is what the battle rolls and hands to onWin, granted into the bag here. (The
-- author's M5 note -- a fight pays its bodies' authored drop lists ONLY, the depth-banded draw removed --
-- lands at models/spoils.lua in a later step, so it is one rule for every caller.)

local Character = require("models.character")
local Combat = require("models.combat")
local Descent = require("models.descent")
local Encounter = require("models.encounter")
local QuestMap = require("models.quest_map")

local QuestRun = {}

-- A posting is { id, name, house, tier, seed? }. The DEBUG one, until the board lands (step 3): the
-- authored boss of the tier, on its circle's ground, posted by that circle's house.
function QuestRun.testPosting(tier)
    tier = math.max(1, math.min(Descent.FLOORS, tier or 1))
    local sin = Descent.sinAt({ floor = tier }, tier)
    return {
        id = "posting_test_" .. tier,
        name = sin and ((Descent.guardianName(sin, Descent.isGeneralFloor(tier)) or sin.name) .. "'s ground")
            or "The Hollow Crown",
        house = sin and sin.vendor or nil,
        tier = tier,
    }
end

-- The descent-shaped context every Descent/Encounter call reads, for this quest's tier.
local function tierRun(run)
    return { floor = run.tier, seed = run.seed, shuffled = false }
end

-- WHOSE BOSS, AND WHOSE GROUND. A posting may name an earlier tier's boss (`bossTier`, approved B6),
-- and the map is fought on that boss's circle's ground (B7) at the posting's own tier.
local function bossTier(run)
    return (run.posting and run.posting.bossTier) or run.tier
end

function QuestRun.sin(run)
    return Descent.sinAt(tierRun(run), bossTier(run))
end

function QuestRun.biome(run)
    if run.posting and run.posting.biome then return run.posting.biome end
    local sin = QuestRun.sin(run)
    return (sin and sin.biome) or Descent.biomeAt(tierRun(run), bossTier(run))
end

-- An authored objective: the posting's own (the prologue's Champion), or its quest's
-- (data/story_spine.lua's `quest`).
function QuestRun.objective(run)
    if run.posting and run.posting.objective then return run.posting.objective end
    local id = run.posting and run.posting.quest
    local q = id and require("models.quest").defs[id]
    return q and q.map and q.map.objective or nil
end

-- Open a quest. `opts.map` overrides the generated lattice (the prologue's straight line).
function QuestRun.new(posting, seed, opts)
    opts = opts or {}
    seed = seed or posting.seed or 1
    return {
        posting = posting,
        tier = posting.tier or 1,
        seed = seed,
        map = opts.map or QuestMap.generate(seed),
        at = nil,          -- the node the company stands on; nil before the first step
        taken = {},        -- ids resolved, in order
        bossDown = false,
    }
end

function QuestRun.choices(run)
    return QuestMap.choices(run.map, run.at)
end

function QuestRun.canStep(run, id)
    for _, node in ipairs(QuestRun.choices(run)) do
        if node.id == id then return true end
    end
    return false
end

-- Move onto a node. Returns it, or nil when the step is not legal.
function QuestRun.step(run, id)
    if not QuestRun.canStep(run, id) then return nil end
    run.at = id
    run.taken[#run.taken + 1] = id
    return run.map.nodes[id]
end

-- ---------------------------------------------------------------------------
-- What stands on a node
-- ---------------------------------------------------------------------------

local function hash(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 2147483647 end
    return h
end

function QuestRun.ctx(run)
    local sin = QuestRun.sin(run)
    local d = tierRun(run)
    return {
        biome = QuestRun.biome(run),
        depth = run.tier,
        rung = Descent.floorWithinCircle(run.tier),
        quest = {
            sin = sin and sin.id,
            floorLevel = Descent.floorLevel(d),
            dangerLevel = Descent.dangerLevel(d),
        },
    }
end

local function rollComposition(def, ctx)
    local comp = def and def.composition
    if type(comp) == "function" then
        local ok, list = pcall(comp, ctx)
        if not ok then return nil end
        comp = list
    end
    if type(comp) ~= "table" or #comp == 0 then return nil end
    local copy = {}
    for i, id in ipairs(comp) do
        if type(id) ~= "string" or not Character.defs[id] then return nil end
        copy[i] = id
    end
    return copy
end

-- The fights a node of `kind` ("fight" or "elite") may roll, off the same pool a rift floor rolled from.
function QuestRun.candidates(run, kind)
    local want = (kind == "elite") and "elite" or "combat"
    local ctx = QuestRun.ctx(run)
    local out = {}
    for _, e in ipairs(Encounter.pool(ctx)) do
        if e.kind == want then
            local def = Encounter.get(e.id)
            -- An encounter with escorts of its own needs a quest's allies wiring a node does not carry.
            if def and not def.allies then
                out[#out + 1] = { id = e.id, weight = e.weight or 1, def = def }
            end
        end
    end
    return out, ctx
end

-- Roll (once) what stands on a fight or elite node, and keep it on the node so the preview, the fight
-- and a resumed save all agree. Returns { id, kind, name, composition } or nil.
function QuestRun.encounterFor(run, node)
    if node.enc then return node.enc end
    local kind = node.kind == "event" and node.as or node.kind
    if kind ~= "fight" and kind ~= "elite" then return nil end
    local list, ctx = QuestRun.candidates(run, kind)
    if #list == 0 and kind == "elite" then list, ctx = QuestRun.candidates(run, "fight") end
    local rng = Combat.newRandom((run.seed % 1000003) * 7919 + hash(node.id))
    for _ = 1, #list do
        local total = 0
        for _, e in ipairs(list) do total = total + e.weight end
        if total <= 0 then break end
        local roll = rng(math.max(1, math.floor(total * 100))) / 100
        local pickI = #list
        for i, e in ipairs(list) do
            roll = roll - e.weight
            if roll <= 0 then pickI = i break end
        end
        local e = table.remove(list, pickI)
        local comp = rollComposition(e.def, ctx)
        if comp then
            node.enc = { id = e.id, kind = e.def.kind or (kind == "elite" and "elite" or "combat"),
                name = e.def.name, composition = comp }
            return node.enc
        end
    end
    return nil
end

-- WHAT STANDS ON THE OTHER NODES, each pinned onto the node the first time it is asked so a look, the
-- panel and a resumed save agree. The contents come from models/stop.lua, the parts the parked
-- overworld shares.
function QuestRun.treasureFor(run, node, player)
    if node.loot then return node.loot end
    local ctx = QuestRun.ctx(run)
    node.loot = require("models.stop").cacheLoot(ctx, player, ctx.quest.floorLevel)
    return node.loot
end

function QuestRun.merchantFor(run, node)
    if node.stock then return node.stock end
    node.stock = require("models.stop").merchantStock({ floor = run.tier })
    return node.stock
end

-- WHAT A "?" TURNS OUT TO BE, dealt off the seed the first time it is stepped on and pinned as
-- `node.as`: one of the ground's event scenes when it has any, otherwise what Spire's unknown room is
-- when it deals no event -- usually a fight, sometimes a chest or a merchant. (The circle stops --
-- carcass, ferry, maw -- join this list when their context leaves states/game.lua, approved C3.)
QuestRun.UNKNOWN_WEIGHTS = { scene = 60, fight = 50, treasure = 30, merchant = 20 }

function QuestRun.unknownAs(run, node)
    if node.as then return node.as end
    local scenes = require("models.stop").events(QuestRun.ctx(run))
    local rng = Combat.newRandom((run.seed % 1000003) * 104729 + hash(node.id))
    local order = { "scene", "fight", "treasure", "merchant" }
    local total = 0
    for _, k in ipairs(order) do
        if k ~= "scene" or #scenes > 0 then total = total + QuestRun.UNKNOWN_WEIGHTS[k] end
    end
    local roll = rng(total)
    for _, k in ipairs(order) do
        if k ~= "scene" or #scenes > 0 then
            roll = roll - QuestRun.UNKNOWN_WEIGHTS[k]
            if roll <= 0 then node.as = k break end
        end
    end
    node.as = node.as or "fight"
    if node.as == "scene" then
        local e = scenes[rng(#scenes)]
        node.event = { id = e.id, name = e.name, conversation = e.conversation }
    end
    return node.as
end

-- The scene a "?" plays, or nil when it turned out to be something else.
function QuestRun.eventFor(run, node)
    if QuestRun.unknownAs(run, node) ~= "scene" then return nil end
    return node.event
end

-- The boss: the tier's authored stair boss, sized the way her stair sizes her (approved B6), or the
-- Crown's court at the bottom.
function QuestRun.boss(run)
    local objective = QuestRun.objective(run)
    if objective then
        local comp = objective.composition
        if type(comp) == "function" then
            local ok, list = pcall(comp, QuestRun.ctx(run))
            comp = ok and list or {}
        end
        return { name = objective.name or (run.posting and run.posting.name), composition = comp or {},
            win = objective.win, objective = objective }
    end
    local sin = QuestRun.sin(run)
    if not sin then
        return { name = "The Hollow Crown", composition = Descent.crownGuard(4), win = { type = "killAll" } }
    end
    -- Who: the boss tier's (her lieutenant on a circle's first floor, the sin on its second). How many:
    -- the posting's own tier, so an earlier boss posted deeper comes with a deeper guard.
    local general = Descent.isGeneralFloor(bossTier(run))
    local target = Descent.stairTarget(run.tier)
    local n = 1
    while n < Descent.GUARD_MAX and Descent.guardWorthOf(sin, general, run.tier, n) < target do
        n = n + 1
    end
    -- A posting may cap the guard outright (`posting.guardCap`, the delve's floor one: Delve.FIRST_FLOOR_GUARD).
    local cap = run.posting and run.posting.guardCap
    if cap then n = math.max(1, math.min(n, cap)) end
    return {
        name = Descent.guardianName(sin, general) or sin.name,
        composition = Descent.guardList(sin, general, run.tier, n),
        win = Descent.stairWin(sin, general),
    }
end

-- AN AUTHORED NODE: a fight named by its encounter id rather than rolled, pinned so the rest of the
-- run reads it like any rolled one. `extra` carries `loot` and `opening`.
function QuestRun.pinFight(node, encounterId, extra)
    local def = Encounter.get(encounterId)
    local comp = def and rollComposition(def, {})
    node.enc = { id = encounterId, kind = (def and def.kind) or "combat", name = def and def.name,
        composition = comp or {}, loot = extra and extra.loot, opening = extra and extra.opening }
    return node.enc
end

-- THE PROLOGUE'S FLIGHT LEG AS A LINEAR MAP (states/prologue.lua's FLIGHT_QUEST). The overworld walk it
-- replaces dealt its stops in this order -- the bow chest, the defend fight once it was opened, the two
-- scenes, the extract fight after the survivor, the Renewal chest, the fire -- so the line keeps it, and
-- ends on the Champion. Every stop's content is the authored one; nothing on it is rolled.
function QuestRun.prologue(quest)
    local enc = quest.map.encounters
    local always, prowl = enc.always, enc.prowl or {}
    local order = {
        { kind = "treasure", stop = always[1] },
        { kind = "fight", stop = prowl[1] },
        { kind = "event", stop = always[2] },
        { kind = "event", stop = always[3] },
        { kind = "fight", stop = prowl[2] },
        { kind = "treasure", stop = always[4] },
        { kind = "rest", stop = always[5] },
    }
    local kinds = {}
    for i, o in ipairs(order) do kinds[i] = o.kind end
    kinds[#kinds + 1] = "boss"
    local posting = { id = "prologue_flight", name = quest.name, tier = 1, biome = quest.map.biome,
        objective = quest.map.objective, prologue = true }
    local run = QuestRun.new(posting, 1, { map = QuestMap.linear(kinds) })
    for i, o in ipairs(order) do
        local node = run.map.rows[i][1]
        if o.kind == "treasure" then
            local loot = {}
            for _, id in ipairs(o.stop.loot or {}) do loot[#loot + 1] = id end
            node.loot = loot
        elseif o.kind == "event" then
            node.as = "scene"
            node.event = { conversation = o.stop.conversation }
        elseif o.kind == "fight" then
            QuestRun.pinFight(node, o.stop.id, { loot = o.stop.loot, opening = o.stop.opening })
        end
    end
    return run
end

-- What a node's marker says before it is taken (the screen's hover readout). A "?" says nothing.
function QuestRun.describe(run, node)
    if node.kind == "boss" then return QuestRun.boss(run).name end
    if node.kind == "event" then return nil end
    local enc = QuestRun.encounterFor(run, node)
    if enc then return enc.name or "A fight" end
    return nil
end

-- The opts states/battle.lua takes for a fight on `node`. `cb` carries onWin / onLoss.
function QuestRun.battleOpts(run, node, player, cb)
    cb = cb or {}
    local ctx = QuestRun.ctx(run)
    local sin = QuestRun.sin(run)
    local opts = {
        biome = ctx.biome,
        depth = run.tier,
        floorLevel = ctx.quest.floorLevel,
        -- THE ENEMY FOLLOWS THE COMPANY (2026-12-18, the author): every body the quest fields is minted
        -- at the company's level (Player.companyLevel -- one per quest won), and the tier's floor no
        -- longer props it up (`spawnFloor = false`). floorLevel stays: it is what the tier PAYS.
        enemyLevel = player and require("models.player").companyLevel(player) or ctx.quest.dangerLevel,
        spawnFloor = false,
        houseMaterial = nil,
        party = Descent.party(player and player.descentRun, player),
        player = player,
        stash = player and require("models.player").carryList(player),
        lossLabel = "Wake in the City",
        onWin = cb.onWin,
        onLoss = cb.onLoss,
    }
    if node.kind == "boss" then
        local boss = QuestRun.boss(run)
        local composition = boss.composition
        opts.encounter = { kind = "objective", music = "music.boss" }
        -- An authored quest's objective goes through whole -- its allies, its charge, its opening scene
        -- -- the way the campaign's quests always handed it to the battle.
        local objective = boss.objective or {
            name = boss.name,
            composition = function() return composition end,
            win = boss.win,
        }
        opts.objective = boss.objective
        opts.opening = boss.objective and boss.objective.opening or nil
        opts.quest = { sin = sin and sin.id, floorLevel = ctx.quest.floorLevel,
            dangerLevel = ctx.quest.dangerLevel, map = { biome = ctx.biome, objective = objective } }
    else
        local enc = QuestRun.encounterFor(run, node)
        if not enc then return nil end
        local composition = enc.composition
        -- `loot` and `opening` are an authored node's (the prologue's two fights): the exact piece it
        -- hands over, and the scene played over the board as it opens.
        opts.encounter = { kind = enc.kind, id = enc.id, name = enc.name, loot = enc.loot,
            composition = function() return composition end }
        opts.opening = enc.opening
        opts.rung = ctx.rung
        opts.quest = { sin = sin and sin.id, floorLevel = ctx.quest.floorLevel,
            dangerLevel = ctx.quest.dangerLevel }
    end
    return opts
end

-- ---------------------------------------------------------------------------
-- Opening and ending, against a live player
-- ---------------------------------------------------------------------------

-- Take a posting: open the run container (so the bag and the wipe work), empty anything left in the
-- bag onto the shelf, and photograph the company as it walks in -- the diff the wipe takes.
function QuestRun.begin(player, posting, seed, opts)
    local Player = require("models.player")
    local Save = require("models.save")
    local run = QuestRun.new(posting, seed, opts)
    local d = Descent.new(player, run.seed)
    d.floor = run.tier
    d.quest = posting.id
    Player.unpack(player)
    player.activeRun = nil
    player.descentRun = nil
    d.entry = Save.snapshot(player)
    player.descentRun = d
    player.questRun = run
    return run
end

-- Bank a won fight's spoils into the bag.
function QuestRun.grant(player, run, spoils)
    if not (player and spoils) then return end
    local Player = require("models.player")
    local Spoils = require("models.spoils")
    if (spoils.gold or 0) > 0 then Player.addGold(player, spoils.gold) end
    local floorLevel = Descent.floorLevel(tierRun(run))
    for _, id in ipairs(spoils.loot or {}) do
        Player.grantItem(player, id, Spoils.foundLevel(floorLevel))
    end
    for id, n in pairs(spoils.materials or {}) do Player.addMaterial(player, id, n) end
    -- The bench's levels (the fielded four resolved on the board, Experience.resolveOnBoard). A no-op
    -- while experience levelling is parked: a level is a quest won (QuestRun.complete).
    require("models.experience").resolveParty(player.roster)
end

local function close(player)
    player.descentRun = nil
    player.questRun = nil
    player.activeRun = nil
end

-- THE BOSS IS DOWN: the bag comes home, the posting pays (models/quest_board.lua -- a story posting
-- climbs the ladder), and the trip counts. Returns what was paid.
--
-- `opts.noLevel`: a hunt's quarry already brought down once is hunted again for its drops and never
-- levels the company twice (models/hunt.lua's Hunt.levels).
function QuestRun.complete(player, run, opts)
    local Player = require("models.player")
    run.bossDown = true
    local d = player.descentRun
    if d then d.bossDown = true end
    Player.recordFound(player)
    Player.unpack(player)
    require("models.gate").homecoming(player, d, false)
    close(player)
    -- THE VICTORY LEVELS THE COMPANY (Player.winQuest): the quest count climbs and every body takes the
    -- level -- before the posting pays, so a companion it hands over joins at the new level.
    local ups = (opts and opts.noLevel) and {} or Player.winQuest(player)
    local paid = require("models.quest_board").pay(player, run.posting or {})
    paid.advancement = ups
    return paid
end

-- ABANDONED between nodes: the bag comes home, nothing is paid, and the trip does not count.
function QuestRun.abandon(player, run)
    local Player = require("models.player")
    Player.recordFound(player)
    Player.unpack(player)
    close(player)
end

-- A LOST HUNT, or one walked out of (models/hunt.lua, docs/hunts.md): WHAT WAS FOUND STAYS FOUND. The
-- bag comes home onto the shelf, nothing is paid, nothing levels, and the trip does not count. The
-- fallen are injured by the caller, from the battle's own list, as on every fight.
function QuestRun.lose(player, run)
    local Player = require("models.player")
    Player.recordFound(player)
    Player.unpack(player)
    close(player)
end

-- A WIPE: the rift's rule (Descent.wipe), and no trip. `fallen` are the bodies the battle lost.
-- Returns the wipe's report ({ lost, gold, dead }).
function QuestRun.wipe(player, run, fallen)
    local Player = require("models.player")
    local Injury = require("models.injury")
    Injury.inflict(player, fallen or {})
    local out = Descent.wipe(player, player.descentRun)
    player.pendingDead, player.pendingGoldLost = out.dead, out.gold
    Player.unpack(player)
    close(player)
    return out
end

return QuestRun
