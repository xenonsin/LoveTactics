-- THE HUNT (docs/hunts.md, 2026-12-21): a quest walked on the overworld, with the quarry at the far end.
--
-- A posting used to open a seven-row node map (models/quest_map.lua) and the author's verdict on it was
-- that it "doesn't feel like anything": its choices traded nothing, because nothing builds up during a
-- quest. A hunt is a LOCK AND KEY instead. The quarry poses a problem the company's usual build does not
-- solve (its locks, named on the posting), the company reads it, re-tools, and goes again, and a lost
-- attempt still moves it forward:
--
--   * KNOWLEDGE. Every fight against the quarry records what it showed -- the abilities it used, the
--     weaknesses that were hit, how far down it was brought, whether it fled -- on `player.huntLog`,
--     which is saved and never forgotten (Hunt.recordFight).
--   * WHAT WAS FOUND STAYS FOUND. A lost hunt keeps the bag (QuestRun.lose), where the rift's wipe
--     emptied it.
--
-- A WIN always drops at least one of the quarry's own pieces (Hunt.guaranteeKey) -- its `drops` list is
-- the key chain to the locks further on -- and only a win levels the company. A quarry already brought
-- down can be hunted again for its drops; it never levels the company twice (Hunt.levels).
--
-- THE GROUND is a rift floor at the posting's tier (Descent.floorQuest, the old floor size), with four
-- things changed (Hunt.floor): its one end is the quarry, no circle gate bars it, the enemy follows the
-- company's level, and the field keeps one or two CAMPS (the Rest stop, extended with re-equipping and
-- potions in states/game.lua) and none of the rift's send-up stops. The way out stands on the place the
-- company walked in on; leaving keeps what a loss keeps (QuestRun.leave).
--
-- SOME QUARRIES FLEE (`flees = { below = 0.5 }` on the blueprint): at that share of its health the quarry
-- breaks off, the fight ends, and it stands on another place on the map, wounded. The damage is carried
-- (`run.quarryShare`) into the fight that finishes it, and it flees only once.
--
-- Pure logic, headless-safe: no love.graphics at require time.

local Character = require("models.character")
local Item = require("models.item")
local Seed = require("models.seed")

local Hunt = {}

-- POSTINGS ARE HUNTS ON THE OVERWORLD. False puts them back on the node map (states/quest_map.lua),
-- (the prologue's flight leg walked it until 2026-12-22; it is on the door screen now, Delve.authored).
-- PARKED WITH THE BOARD (2026-12-22): the Quest Board is off the plaza, so no posting is taken and no hunt
-- is walked. This stays true so the board comes back with its hunts if it comes back (docs/rift.md).
Hunt.ON = true

-- One or two camps on a hunting ground, each used once (docs/hunts.md).
Hunt.CAMPS = { min = 1, max = 2 }

-- The rift's stops a hunt does not carry: the hoist and the mule send a haul up out of a run, and a
-- hunt's haul is never at risk (a loss keeps it).
local NOT_ON_A_HUNT = { hoist = true, mule = true }

-- ---------------------------------------------------------------------------
-- The quarry
-- ---------------------------------------------------------------------------

local function entryId(e)
    if type(e) == "string" then return e end
    if type(e) == "table" then return e.id or e.char or e[1] end
    return nil
end

-- The quarry's blueprint id: the lead of the boss's composition (Descent.guardList puts it first).
function Hunt.quarryOf(run)
    local boss = require("models.quest_run").boss(run)
    local comp = boss and boss.composition
    if type(comp) == "function" then
        local ok, list = pcall(comp, require("models.quest_run").ctx(run))
        comp = ok and list or nil
    end
    return comp and entryId(comp[1]) or nil, boss
end

-- How a blueprint flees, or nil: `flees = { below = share }`.
function Hunt.fleeShare(charId)
    local def = charId and Character.defs[charId]
    local f = def and def.flees
    if type(f) ~= "table" then return nil end
    local s = tonumber(f.below)
    if not s or s <= 0 or s >= 1 then return nil end
    return s
end

-- WHAT THE POSTING NAMES: the quarry's locks, as short phrases and never as numbers (the numbers are
-- what attempts reveal). An authored `locks` list wins; otherwise they are read off the blueprint, so
-- every quarry in the game has some without a line of authoring. The reading is deliberately coarse.
function Hunt.locks(charId, boss)
    local def = charId and Character.defs[charId]
    if not def then return {} end
    if type(def.locks) == "table" then
        local out = {}
        for i, l in ipairs(def.locks) do out[i] = l end
        return out
    end
    local out = {}
    local function add(s) out[#out + 1] = s end
    local best = 0
    for _, v in pairs(def.resist or {}) do
        if type(v) == "number" and v > best then best = v end
    end
    if best >= 3 then add("A hard hide: some blows barely land") end
    local st = def.stats or {}
    local def_, mdef = tonumber(st.defense) or 0, tonumber(st.magicDefense) or 0
    if def_ >= mdef + 4 then add("Heavy armor") elseif mdef >= def_ + 4 then add("Warded against magic") end
    local fp = def.footprint
    if fp and (fp.w or 1) * (fp.h or 1) > 1 then add("Huge: a blast hits it once") end
    local phases, immune = false, false
    for _, id in ipairs(def.startingItems or {}) do
        local item = id and Item.defs[id]
        if item then
            for _, t in ipairs(item.traits or {}) do
                if t == "trait_boss_phases" or (type(t) == "table" and t.id == "trait_boss_phases") then phases = true end
            end
            if item.statusImmunity then immune = true end
        end
    end
    if phases then add("Changes shape when hurt") end
    if immune then add("Shrugs off some conditions") end
    local win = boss and boss.win
    if win and type(win.waves) == "table" and #win.waves > 0 then add("Calls its brood") end
    if Hunt.fleeShare(charId) then add("Flees when hurt") end
    if #out == 0 then add("No single trick: a straight fight") end
    return out
end

-- ---------------------------------------------------------------------------
-- The ground
-- ---------------------------------------------------------------------------

-- THE HUNTING GROUND for `run` (models/quest_run.lua), on the descent container QuestRun.begin opened
-- (`player.descentRun`, floor = the tier). A rift floor's descriptor with the four changes the header
-- names.
function Hunt.floor(run, player, d)
    local Descent = require("models.descent")
    local Player = require("models.player")
    d = d or player.descentRun
    -- What a resume needs to rebuild this ground (Descent.snapshot carries it).
    d.hunt = d.hunt or { posting = run.posting, seed = run.seed }
    local q = Descent.floorQuest(d, player)
    local quarry, boss = Hunt.quarryOf(run)
    local posting = run.posting or {}
    q.hunt = true
    q.huntRun = run
    q.name = posting.name or q.name
    q.description = "The hunt."
    q.endsDescent = nil
    -- THE ENEMY FOLLOWS THE COMPANY (QuestRun.battleOpts' rule): grown to the company's level, with the
    -- tier's floor no longer propping it up. floorLevel still prices the purse.
    q.dangerLevel = Player.companyLevel(player)
    q.spawnFloor = false
    q.enemyCap = nil
    local map = q.map
    map.dropCount = nil -- no hole to a floor below: a hunt has one floor
    -- ONE OR TWO CAMPS, dealt off the run's seed so a resumed hunt agrees with itself.
    local camps = Hunt.CAMPS.min + (Seed.mix(run.seed or 0, 77) % (Hunt.CAMPS.max - Hunt.CAMPS.min + 1))
    map.guarantee = map.guarantee or {}
    map.guarantee.rest = { count = camps }
    local kinds = {}
    for _, k in ipairs(map.guaranteeKinds or {}) do
        if not NOT_ON_A_HUNT[k] then kinds[#kinds + 1] = k end
    end
    map.guaranteeKinds = kinds
    -- THE ONE END IS THE QUARRY, sized the way QuestRun.boss sizes it (the tier's stair, or the posting's
    -- authored objective). No errand, no ward, no lead-in.
    local spec = boss and boss.objective
    local objective = {
        name = (spec and spec.name) or (boss and boss.name) or "The Quarry",
        opening = (spec and spec.opening) or (map.objective and map.objective.opening) or nil,
        composition = (spec and spec.composition) or (boss and boss.composition) or {},
        enemyCap = false,
        win = (spec and spec.win) or (boss and boss.win) or { type = "killAll" },
        floorLevel = q.floorLevel,
        hunt = { quarry = quarry, run = d },
    }
    map.objective = objective
    map.objectives = { objective }
    return q
end

-- The floor's encounter pool, less what a hunt seats by count or not at all: the camps (seated by the
-- guarantee alone, which reads the registry when the pool has none) and the rift's send-up stops.
function Hunt.poolFor(pool)
    local out = {}
    for _, e in ipairs(pool or {}) do
        if e.kind ~= "rest" and not NOT_ON_A_HUNT[e.kind] then out[#out + 1] = e end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- The fight against the quarry
-- ---------------------------------------------------------------------------

-- The unit on `combat` that is the quarry, through a transform (a general that sheds its body is the
-- same quarry in a new shape).
function Hunt.quarryUnit(combat, quarry)
    if not (combat and quarry) then return nil end
    local Transform = require("models.transform")
    for _, u in ipairs(combat.units or {}) do
        if u.side == "enemy" and not u.summoned and u.char then
            local orig = Transform.originalChar(u)
            if u.char.id == quarry or (orig and orig.id == quarry) then return u end
        end
    end
    return nil
end

-- DRESS THE FIGHT (states/battle.lua, straight after Combat.new): the damage a fled quarry carries, and
-- whether it may flee in this one. `spec` is the objective's `hunt` table.
function Hunt.prepareCombat(combat, spec)
    if not (combat and spec and spec.quarry) then return end
    local run = spec.run
    local u = Hunt.quarryUnit(combat, spec.quarry)
    combat.hunt = {
        quarry = spec.quarry,
        -- It flees once: a quarry that already broke off stands its ground in the fight that finishes it.
        fleeBelow = not (run and run.quarryFled) and Hunt.fleeShare(spec.quarry) or nil,
    }
    local share = run and tonumber(run.quarryShare)
    local hp = u and u.char and u.char.stats and u.char.stats.health
    if share and hp and hp.max and share > 0 and share < 1 then
        hp.current = math.max(1, math.ceil(hp.max * share))
    end
end

-- Asked after every action (Combat.settleObjective): has the quarry broken off? Marks the unit gone and
-- `combat.fled`, which Combat.outcomeFor reads as the end of the fight. Returns true when it fled.
function Hunt.checkFlee(combat)
    local h = combat and combat.hunt
    if not (h and h.fleeBelow) or combat.fled then return false end
    local u = Hunt.quarryUnit(combat, h.quarry)
    local hp = u and u.alive and u.char.stats.health
    if not (hp and hp.max and hp.max > 0) then return false end
    if hp.current / hp.max > h.fleeBelow then return false end
    u.alive, u.escaped, u.fledQuarry = false, true, true
    combat.fled = u
    h.fledShare = hp.current / hp.max
    return true
end

-- ---------------------------------------------------------------------------
-- Knowledge
-- ---------------------------------------------------------------------------

function Hunt.log(player, quarry)
    if not (player and quarry) then return nil end
    player.huntLog = player.huntLog or {}
    local e = player.huntLog[quarry]
    if not e then
        e = { attempts = 0, wins = 0, seen = {}, weak = {}, low = 1 }
        player.huntLog[quarry] = e
    end
    e.seen, e.weak = e.seen or {}, e.weak or {}
    return e
end

-- WHAT THE FIGHT SHOWED, written into the quarry's entry. Called at every ending of a fight against the
-- quarry: a win, a flight, a rout and a wipe. `outcome` is "win", "fled" or "loss".
function Hunt.recordFight(player, quarry, combat, outcome)
    local e = Hunt.log(player, quarry)
    if not e then return nil end
    e.attempts = (e.attempts or 0) + 1
    if outcome == "win" then e.wins = (e.wins or 0) + 1 end
    local u = Hunt.quarryUnit(combat, quarry)
    if u then
        for id in pairs(u.castSeen or {}) do e.seen[id] = true end
        for tag in pairs(u.weakSeen or {}) do e.weak[tag] = true end
        local hp = u.char and u.char.stats and u.char.stats.health
        local share = (outcome == "win") and 0 or (hp and hp.max and hp.max > 0 and hp.current / hp.max) or 1
        if u.fledQuarry and combat.hunt and combat.hunt.fledShare then share = combat.hunt.fledShare end
        if share < (e.low or 1) then e.low = share end
        if require("models.transform").isTransformed(u) then e.shifted = true end
        if u.fledQuarry then e.fled = true end
    end
    return e
end

local function itemName(id)
    local def = Item.defs[id]
    return (def and def.name) or id
end

-- The entry as readout lines, for the posting and the bestiary. Empty until the quarry has been fought.
function Hunt.knowledgeLines(player, quarry)
    local e = player and player.huntLog and player.huntLog[quarry]
    if not e or (e.attempts or 0) == 0 then return {} end
    local lines = {}
    local tries = e.attempts == 1 and "1 attempt" or (e.attempts .. " attempts")
    lines[#lines + 1] = (e.wins or 0) > 0 and (tries .. ", brought down " .. e.wins .. "x") or tries
    local seen = {}
    for id in pairs(e.seen or {}) do seen[#seen + 1] = itemName(id) end
    table.sort(seen)
    if #seen > 0 then lines[#lines + 1] = "Uses: " .. table.concat(seen, ", ") end
    local weak = {}
    for tag in pairs(e.weak or {}) do weak[#weak + 1] = tag end
    table.sort(weak)
    if #weak > 0 then lines[#lines + 1] = "Weak to: " .. table.concat(weak, ", ") end
    if (e.wins or 0) == 0 and (e.low or 1) < 1 then
        lines[#lines + 1] = ("Brought down to %d%% health"):format(math.floor((e.low or 1) * 100 + 0.5))
    end
    if e.shifted then lines[#lines + 1] = "Changes shape" end
    if e.fled then lines[#lines + 1] = "Breaks off and flees when hurt" end
    return lines
end

-- ---------------------------------------------------------------------------
-- The pay
-- ---------------------------------------------------------------------------

-- A WIN DROPS AT LEAST ONE KEY: when none of the quarry's own `drops` came out of the fight, one is
-- picked off the seed. Returns the id to grant, or nil when one already dropped or the quarry has none.
function Hunt.guaranteeKey(quarry, droppedIds, seed, attempt)
    local def = quarry and Character.defs[quarry]
    local list = def and def.drops
    if type(list) ~= "table" or #list == 0 then return nil end
    local own = {}
    for _, id in ipairs(list) do own[id] = true end
    for _, id in ipairs(droppedIds or {}) do
        if own[id] then return nil end
    end
    local pool = {}
    for _, id in ipairs(list) do
        if Item.defs[id] then pool[#pool + 1] = id end
    end
    if #pool == 0 then return nil end
    return pool[(Seed.mix(seed or 0, Seed.text(quarry), attempt or 0) % #pool) + 1]
end

-- Does bringing this quarry down level the company? Only the first time (docs/hunts.md): a solved quarry
-- is hunted again for its drops.
function Hunt.levels(player, quarry)
    local e = player and player.huntLog and player.huntLog[quarry]
    return not (e and (e.wins or 0) > 0)
end

return Hunt
