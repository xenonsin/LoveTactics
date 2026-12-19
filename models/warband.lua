-- THE WARBAND: a shop-and-board run reached from the title screen, beside the Draft and separate from
-- the campaign behind New Game. Draft mode's economy, with Teamfight Tactics' board:
--
--   * THE BUY PHASE IS THE BATTLE SCREEN. There is no shop screen in front of the fight. The next fight's
--     board is built, its enemies stand on the far half (greyed out and untouchable), and the shop sits
--     under the board: two heroes and five items. Heroes are dragged onto the near half of the board or
--     onto the bench; items onto a hero or into the open hero's grid. Anything owned dragged back down
--     onto the shop is sold. ui/warband_phase.lua is that screen, standing in for the battle's own
--     deployment phase (states/battle.lua's `deployPhase` opt).
--   * A HERO ARRIVES WITH TWO ITEMS: ITS WEAPON (Warband.weaponOf) and ITS SIGNATURE ABILITY, the one its
--     blueprint names (Warband.signatureOf). Everything else it carries is bought.
--   * TWO OF THE SAME HERO COMBINE INTO ONE A RANK UP, and each rank is HERO_RANK_LEVELS levels on top of
--     the floor's baseline (Warband.heroLevel). TWO DIFFERENT ROOT CLASSES COMBINE INTO THEIR CROSSING --
--     the discipline data/classes/ defines over exactly that pair (knight + priest is a Paladin) --
--     fielded as that discipline's exemplar body. A single-root discipline (a Barbarian) counts as its
--     root for this, so a Barbarian and a Knight still make a Champion. A crossing combines no further
--     except with its own kind. See Warband.combineKind.
--   * EIGHT FLOORS OF FIVE FIGHTS AND A BOSS. Floors one to seven are the descent's seven circles, in the
--     rift's order, each fought at the circle's own two depths; floor eight is the Crown. A circle's boss
--     is its general, seated the way her stair seats her (Descent.guardList / stairWin).
--   * GOLD AND LOOT AFTER EVERY FIGHT. Income on a win or a loss, interest on what is banked, a bonus for
--     a win and more for a boss; finds off the encounter's loot list (its authored `loot` and its bodies'
--     `drops`, Warband.lootList; the run's shelf only tops up a list too short) land in the item tray. Gold banks between fights here, unlike the Draft.
--   * THREE LIVES. A lost fight costs one. A lost ordinary fight is walked past; a lost boss stands until
--     it is beaten. The run ends at zero lives or with the Crown broken.
--
-- IT REUSES THE DRAFT'S CONTENT AND NONE OF THE CAMPAIGN'S PROGRESSION. Heroes come off the draft's pool
-- waves (DraftRun.pool), items off the draft's per-run shelf at the draft's prices (DraftShop), fights out
-- of the rift's encounter pools. Nothing touches the save, the stash, gold, injuries or class levels.
--
-- Pure model: no love.graphics, so it loads under the headless tests (tests/warband_spec.lua).

local Character = require("models.character")
local Item = require("models.item")
local Growth = require("models.growth")
local Breach = require("models.breach")
local Combat = require("models.combat")
local Descent = require("models.descent")
local Encounter = require("models.encounter")
local DraftRun = require("models.draft_run")
local DraftShop = require("models.draft_shop")

local Warband = {}

Warband.FLOORS = 8
Warband.FIGHTS_PER_FLOOR = 5   -- ordinary fights; the boss is fight FIGHTS_PER_FLOOR + 1
Warband.LIVES = 3
Warband.START_GOLD = 10
Warband.HERO_SLOTS = 4   -- four on offer against a purse that buys two: the opening is a pick, not a sweep
Warband.ITEM_SLOTS = 5
Warband.HERO_PRICE = 3
Warband.REROLL_COST = 1
Warband.BENCH_MAX = 8
Warband.TRAY_MAX = 10
Warband.MAX_RANK = 5
-- Levels a rank is worth. The far side is minted at Descent.dangerLevel for its depth (4 on floor one,
-- 50 under the Crown); a rank-1 hero stands BASE_LAG under that, so a fresh body is a little behind and
-- a rank-2 one is a little ahead. FLOOR ONE'S ORDINARY FIGHTS ARE THE EXCEPTION: there the far side is
-- minted at the heroes' own level, because a company of one or two fresh bodies against a lead it cannot
-- buy back is a loss before the first move (Warband.enemyLevel).
Warband.HERO_RANK_LEVELS = 3
Warband.BASE_LAG = 2

-- HOW MANY BODIES THE FAR SIDE MAY FIELD: never more than the company can stand on the board, and on
-- floor one's opening fights fewer still -- ten gold buys two heroes, so the first fight is two against
-- two and the second at most three (Warband.enemyCap). The rift's pool is balanced for a company of four.
Warband.OPENING_CAPS = { 2, 3 }

-- Income, Teamfight-Tactics shaped: a flat wage, one coin per INTEREST_STEP banked (to INTEREST_MAX),
-- and a little more for a win.
Warband.INCOME = 5
Warband.INTEREST_STEP = 10
Warband.INTEREST_MAX = 5
Warband.WIN_BONUS = 1
Warband.BOSS_BONUS = 4
Warband.LOOT = 1        -- finds paid by an ordinary win
Warband.BOSS_LOOT = 3   -- ...and by a boss

-- ---------------------------------------------------------------------------
-- Classes: what a hero is, and what two of them make
-- ---------------------------------------------------------------------------

local exemplarClass -- character id -> the class it is the exemplar of
local function classDefs() return require("models.class").defs end

local function exemplars()
    if not exemplarClass then
        exemplarClass = {}
        for key, def in pairs(classDefs()) do
            if def.exemplar then exemplarClass[def.exemplar] = key end
        end
    end
    return exemplarClass
end

-- The class a hero id STANDS FOR. A discipline's exemplar body is authored on its root class
-- (character_paladin is a knight), so the exemplar map is asked first; the plain class templates
-- (character_fighter) answer with their own class.
function Warband.classOf(id)
    local key = exemplars()[id]
    if key then return key end
    local def = Character.defs[id]
    if def and def.class then return def.class end
    -- A template that names no class (character_trapper) is the class its id names.
    local named = type(id) == "string" and id:match("^character_(.+)$")
    if named and classDefs()[named] then return named end
    return nil
end

local function requiresList(key)
    local def = classDefs()[key]
    local out = {}
    for root in pairs((def and def.requires) or {}) do out[#out + 1] = root end
    table.sort(out)
    return out
end

-- The ROOT a class combines as: itself for a root, its one parent for a single-root discipline, nil for
-- a crossing (which already is two roots).
function Warband.rootOf(key)
    if not key or not classDefs()[key] then return nil end
    local req = requiresList(key)
    if #req == 0 then return key end
    if #req == 1 then return req[1] end
    return nil
end

-- The crossing defined over roots `a` and `b` (in either order), as (class key, exemplar id), or nil.
function Warband.crossingOf(a, b)
    if not a or not b or a == b then return nil end
    local keys = {}
    for key in pairs(classDefs()) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local def = classDefs()[key]
        local req = requiresList(key)
        if #req == 2 and def.exemplar and Character.defs[def.exemplar]
            and ((req[1] == a and req[2] == b) or (req[1] == b and req[2] == a)) then
            return key, def.exemplar
        end
    end
    return nil
end

local function isCrossing(id)
    return #requiresList(Warband.classOf(id) or "") >= 2
end

-- WHAT DROPPING HERO-ID `sourceId` ON `target` DOES: "merge" (same hero, the target ranks up),
-- "cross" (two roots that define a crossing; returns its exemplar id too), or nil.
function Warband.combineKind(sourceId, target)
    if not (sourceId and target) then return nil end
    if sourceId == target.id then
        if (target.rank or 1) < Warband.MAX_RANK then return "merge" end
        return nil
    end
    local a = Warband.rootOf(Warband.classOf(sourceId))
    local b = Warband.rootOf(Warband.classOf(target.id))
    local _, exemplar = Warband.crossingOf(a, b)
    if exemplar then return "cross", exemplar end
    return nil
end

-- THE LEVEL A CROSSING ASKS. A discipline's `requires` names the level each of its two parent classes
-- must reach (data/classes/), and here that is the level each parent HERO must stand at to make it --
-- the same numbers, so a Paladin is made of a level-11 Knight and a level-11 Priest. Returns the
-- crossing's class key and the two levels (source's, target's), or nil when the two do not cross.
function Warband.crossLevels(sourceId, target)
    local kind, exemplar = Warband.combineKind(sourceId, target)
    if kind ~= "cross" then return nil end
    local a = Warband.rootOf(Warband.classOf(sourceId))
    local b = Warband.rootOf(Warband.classOf(target.id))
    local key = Warband.crossingOf(a, b)
    local req = (key and classDefs()[key].requires) or {}
    return key, req[a] or 1, req[b] or 1, exemplar
end

-- Why `source` cannot be combined into `target` yet, or nil when it can (a merge always can).
function Warband.crossShortfall(source, target)
    local key, needA, needB = Warband.crossLevels(source and source.id, target)
    if not key then return nil end
    if (source.level or 1) >= needA and (target.level or 1) >= needB then return nil end
    local function cname(char) return Warband.className(char.id) end
    local name = classDefs()[key].name or key
    if needA == needB then
        return ("A %s needs a %s and a %s at level %d."):format(name, cname(source), cname(target), needA)
    end
    return ("A %s needs a level %d %s and a level %d %s."):format(name, needA, cname(source), needB, cname(target))
end

-- The class's display name, for a card.
function Warband.className(id)
    local key = Warband.classOf(id)
    local def = key and classDefs()[key]
    return (def and def.name) or (key and (key:gsub("_", " "):gsub("^%l", string.upper))) or "Hero"
end

-- ---------------------------------------------------------------------------
-- Heroes
-- ---------------------------------------------------------------------------

local function isWeapon(id)
    local def = id and Item.defs[id]
    return def and def.type == "weapon"
end

-- THE ONE ITEM A HERO ARRIVES WITH: its authored signature weapon, else its default action when that is
-- a weapon, else the first weapon in its blueprint's grid.
function Warband.weaponOf(id)
    local def = Character.defs[id]
    if not def then return nil end
    if isWeapon(def.signatureWeapon) then return def.signatureWeapon end
    if isWeapon(def.defaultAction) then return def.defaultAction end
    for cell = 1, Character.MAX_INVENTORY do
        local entry = def.startingItems and def.startingItems[cell]
        local wid = type(entry) == "table" and (entry.id or entry[1]) or entry
        if isWeapon(wid) then return wid end
    end
    return nil
end

-- THE SECOND PIECE IS ALWAYS AN ABILITY. Most blueprints sign with one; the few that sign with a shield
-- or a draught (the campaign's own reading of `signatureAbility`, left alone), and the three crossings
-- that name no signature at all, are handed the ability below instead -- chosen by hand, because their
-- own class shelves have nothing low enough or nothing at all. The table wins over the blueprint, and
-- no two heroes the mode fields sign with the same piece (tests/warband_spec.lua).
Warband.SIGNATURE_ABILITY = {
    character_knight = "ability_brace",              -- the buckler's stance, as a verb
    character_alchemist = "ability_quick_brew",
    character_poisoner = "ability_seal_poison",      -- proof against its own venoms
    character_warbrewer = "ability_heave",           -- a brawler: grabs a body or a barrel and throws it
    character_plague_knight = "ability_ward_poison", -- plate against the rot it carries
    character_skirmisher = "ability_harrying_strike",
    character_ninja = "ability_vanishing_strike",
    character_apothecary = "ability_transfusion",
    -- And one whose own signature an earlier body already signs with: the Poacher keeps the Bolas (it is
    -- on the Poacher's shelf), the Trapper takes the trap off its own.
    character_trapper = "ability_bear_trap",
}

function Warband.signatureOf(id)
    local def = Character.defs[id]
    if not def then return nil end
    local sig = Warband.SIGNATURE_ABILITY[id] or def.signatureAbility
    local sdef = sig and Item.defs[sig]
    if not (sdef and sdef.type == "ability") then return nil end
    if not (sig and Item.defs[sig]) or sig == Warband.weaponOf(id) then return nil end
    return sig
end

-- A hero body: the blueprint, its grid emptied, its weapon in the first cell and its signature in the
-- second.
function Warband.makeHero(id, rank)
    if not Character.defs[id] then return nil end
    local char = Character.instantiate(id)
    for cell = 1, Character.MAX_INVENTORY do char.inventory[cell] = nil end
    local weapon = Warband.weaponOf(id)
    if weapon then
        char.inventory[1] = Item.instantiate(weapon)
        char.defaultActionSlot = 1
    else
        char.defaultActionSlot = nil
    end
    local sig = Warband.signatureOf(id)
    if sig then char.inventory[2] = Item.instantiate(sig) end
    char.chassis = true -- the Draft's latch: never strip this body again
    char.rank = rank or 1
    char.worth = Warband.HERO_PRICE
    return char
end

-- The ids the shop may deal now: the draft pool's waves at the run's tier, less every crossing (a
-- crossing is made, never bought) and less any body with no weapon to arrive holding.
-- HOW OFTEN A HERO IS DEALT, by when its wave opened. Once the specialists' waves open, the newest
-- weighs NEWEST_WAVE_WEIGHT against everything older's one, so the shop leans toward what the run has
-- just earned (TFT's odds shifting with level) while the roots -- which every crossing is made from --
-- stay in the deal. The opening wave alone is dealt flat.
Warband.NEWEST_WAVE_WEIGHT = 2
local waveOf -- id -> the round its wave opens
function Warband.heroWeight(run, id)
    if not waveOf then
        waveOf = {}
        for _, wave in ipairs(DraftRun.poolWaves) do
            for _, wid in ipairs(wave.ids or {}) do
                waveOf[wid] = math.min(waveOf[wid] or math.huge, wave.round or 1)
            end
        end
    end
    local newest = 1
    for _, hid in ipairs(Warband.heroPool(run)) do newest = math.max(newest, waveOf[hid] or 1) end
    if newest > 1 and (waveOf[id] or 1) == newest then return Warband.NEWEST_WAVE_WEIGHT end
    return 1
end

function Warband.heroPool(run)
    local out = {}
    for _, id in ipairs(DraftRun.pool(Warband.tier(run))) do
        if not isCrossing(id) and Warband.weaponOf(id) then out[#out + 1] = id end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- The route
-- ---------------------------------------------------------------------------

local function sinById(id)
    for _, sin in ipairs(Descent.SINS) do if sin.id == id then return sin end end
    return nil
end

-- Floor `f`'s ground: { name, id, sin, biome, depths = { shallow, deep }, crown }.
function Warband.floorInfo(f)
    if f >= Warband.FLOORS then
        return { name = "The Crown", id = "crown", crown = true, biome = "underworld",
            depths = { Descent.FLOORS, Descent.FLOORS } }
    end
    local id = Descent.INFERNO[f]
    local sin = sinById(id) or {}
    local deep = f * Descent.FLOORS_PER_CIRCLE
    return { name = sin.name or id, id = id, sin = sin, biome = sin.biome,
        depths = { deep - Descent.FLOORS_PER_CIRCLE + 1, deep } }
end

function Warband.isBoss(run) return run.fight > Warband.FIGHTS_PER_FLOOR end

-- The rift depth the current fight is fought at: the circle's shallow floor for the first fights, its
-- deep floor for the last two and the boss.
function Warband.depthOf(run)
    local info = Warband.floorInfo(run.floor)
    if Warband.isBoss(run) or run.fight > Warband.FIGHTS_PER_FLOOR - 2 then return info.depths[2] end
    return info.depths[1]
end

-- Fights played before this one, from 0.
function Warband.fightIndex(run)
    return (run.floor - 1) * (Warband.FIGHTS_PER_FLOOR + 1) + (run.fight - 1)
end

-- THE RUN'S TIER, 1..12: the Draft's round, which opens its hero waves and its item shelf. Forty-eight
-- fights over the draft's twelve rounds is one round per four fights.
function Warband.tier(run)
    return math.min(DraftShop.SHELF_BANDS, 1 + math.floor(Warband.fightIndex(run) / 4))
end

-- The rift's own level for the current fight's depth.
function Warband.dangerLevel(run)
    return math.max(1, math.floor(Descent.dangerLevel({ floor = Warband.depthOf(run) }) + 0.5))
end

-- Is this one of floor one's ordinary fights (not its elite, not its boss)?
function Warband.isOpening(run)
    return run.floor == 1 and run.fight < Warband.FIGHTS_PER_FLOOR
end

function Warband.enemyLevel(run)
    local level = Warband.dangerLevel(run)
    if Warband.isOpening(run) then level = level - Warband.BASE_LAG end
    return math.max(1, level)
end

function Warband.heroLevel(run, char)
    local base = math.max(1, Warband.dangerLevel(run) - Warband.BASE_LAG)
    return base + ((char and char.rank or 1) - 1) * Warband.HERO_RANK_LEVELS
end

-- How many heroes may stand on the board: four, and one more every second floor.
function Warband.boardCap(run)
    return 4 + math.floor((run.floor - 1) / 2)
end

-- How many bodies an ordinary or elite fight may field (a boss is seated by its own rule).
function Warband.enemyCap(run)
    local cap = Warband.boardCap(run)
    if run.floor == 1 and Warband.OPENING_CAPS[run.fight] then
        cap = math.min(cap, Warband.OPENING_CAPS[run.fight])
    end
    return cap
end

-- ---------------------------------------------------------------------------
-- A run
-- ---------------------------------------------------------------------------

function Warband.new(seed)
    seed = seed or os.time()
    local run = {
        seed = seed, rngSeed = seed,  -- rngSeed: what DraftShop.shelf reads
        floor = 1, fight = 1,
        lives = Warband.LIVES,
        gold = Warband.START_GOLD,
        rerolls = 0,
        bench = {},     -- slot (1..BENCH_MAX) -> hero, sparse
        board = {},     -- { { char, x, y } }: where each fielded hero stood last
        tray = {},      -- loose items, a list (TRAY_MAX)
        shop = nil,
        outcome = nil,  -- "won" | "lost"
        wins = 0, losses = 0,
        news = nil,     -- what the last fight paid, for the next buy phase's banner
    }
    run.round = Warband.tier(run)
    Warband.roll(run)
    return run
end

-- Every hero the run owns, board first.
function Warband.heroes(run)
    local out = {}
    for _, p in ipairs(run.board) do out[#out + 1] = p.char end
    for slot = 1, Warband.BENCH_MAX do
        if run.bench[slot] then out[#out + 1] = run.bench[slot] end
    end
    return out
end

function Warband.benchSlotOf(run, char)
    for slot = 1, Warband.BENCH_MAX do
        if run.bench[slot] == char then return slot end
    end
    return nil
end

function Warband.firstFreeBench(run)
    for slot = 1, Warband.BENCH_MAX do
        if not run.bench[slot] then return slot end
    end
    return nil
end

function Warband.boardEntryOf(run, char)
    for i, p in ipairs(run.board) do
        if p.char == char then return p, i end
    end
    return nil
end

-- Take a hero out of wherever it stands (bench or board). Returns true when it was there.
function Warband.unseat(run, char)
    local slot = Warband.benchSlotOf(run, char)
    if slot then run.bench[slot] = nil return true end
    local _, i = Warband.boardEntryOf(run, char)
    if i then table.remove(run.board, i) return true end
    return false
end

-- ---------------------------------------------------------------------------
-- The shop
-- ---------------------------------------------------------------------------

-- Up to `k` distinct entries of `list`, each draw weighted by `weight(entry)` (whole numbers).
local function weightedSample(rng, list, k, weight)
    local pool, out = {}, {}
    for i, v in ipairs(list) do pool[i] = v end
    for _ = 1, math.min(k, #pool) do
        local total = 0
        for _, v in ipairs(pool) do total = total + weight(v) end
        local roll, pick = rng(total), #pool
        for i, v in ipairs(pool) do
            roll = roll - weight(v)
            if roll <= 0 then pick = i break end
        end
        out[#out + 1] = table.remove(pool, pick)
    end
    return out
end

local function sample(rng, list, k)
    local pool = {}
    for i, v in ipairs(list) do pool[i] = v end
    local out = {}
    for i = 1, math.min(k, #pool) do
        local j = i + (rng(#pool - i + 1) - 1)
        pool[i], pool[j] = pool[j], pool[i]
        out[i] = pool[i]
    end
    return out
end

-- THE CLASSES THE COMPANY HAS RECRUITED, as a set of class keys: each owned hero's class and the
-- classes it was made from (a Paladin keeps the knight's and the priest's shelves; a single-root
-- discipline keeps its root's). Before anybody is bought the shop's own hero cards stand in for the
-- company, so the opening deal shows gear for the heroes on offer rather than an empty rack.
function Warband.recruitedClasses(run, shop)
    local set = {}
    local function add(id)
        local key = Warband.classOf(id)
        if not key then return end
        set[key] = true
        for _, root in ipairs(requiresList(key)) do set[root] = true end
    end
    for _, char in ipairs(Warband.heroes(run)) do add(char.id) end
    shop = shop or run.shop
    if next(set) == nil and shop then
        for _, e in ipairs(shop.heroes or {}) do if e then add(e.id) end end
    end
    return set
end

-- What the shop and the loot deal from: every priced piece whose rank the floor's tier admits AND
-- whose shelf belongs to a class the company has recruited. The whole catalogue rather than the
-- Draft's per-run shelf (DraftShop.shelf, six a band): cut by class, that sample would leave a root
-- with one or two pieces to its name.
-- THE RESISTANT WARDS (ability_ward_<element>) ARE CAPPED PER DEAL. Every class shelf holds one or two
-- of them at rank 1, so a floor-one rack of five to eight pieces was a quarter wards, two in five for a
-- lone knight. In the campaign a ward is bought against a floor whose element you already know; here
-- the buy phase does not show the next fight, so a rack of them is filler crowding out the build.
Warband.WARDS_PER_DEAL = 1
function Warband.isWard(id)
    return type(id) == "string" and id:match("^ability_ward_") ~= nil
end

-- THE RANK THE SHOP DEALS AT, 1..Class.CLASS_LEVEL_CAP: where the run stands on the item ladder. The
-- run's fights are laid across the WHOLE ladder -- about two ranks a floor, the last boss at the top --
-- rather than the Draft's twelve rounds, which never reached the deepest three ranks at all.
function Warband.itemRank(run)
    local cap = require("models.class").CLASS_LEVEL_CAP
    local total = Warband.FLOORS * (Warband.FIGHTS_PER_FLOOR + 1)
    return math.max(1, math.min(cap, math.ceil(cap * (Warband.fightIndex(run) + 1) / total)))
end

-- AND THE WINDOW UNDER IT. The shop deals the RANK_WINDOW ranks at and below the run's rank, not
-- everything below: a pool that only grew kept every floor-one piece in the draw, so at the run's
-- middle half of each deal was opening gear (measured: 51 of 104 pieces at tier 9 sat at rank 0-2).
Warband.RANK_WINDOW = 3

local warbandGear
function Warband.itemCandidates(run, shop)
    run.round = Warband.tier(run)
    if not warbandGear then
        warbandGear = {}
        for id, def in pairs(Item.defs) do
            if def.price and not def.bound and def.class and def.type ~= "material" and not def.currency
                and not def.race then
                warbandGear[#warbandGear + 1] = id
            end
        end
        table.sort(warbandGear)
    end
    -- A single shelf can be thin inside the window (a lone priest owns two pieces at rank 1), so the
    -- window widens until the rack can be filled: down first, toward what the run has already passed,
    -- then up, toward what it has not reached.
    local Balance = require("models.balance")
    local top = require("models.class").CLASS_LEVEL_CAP
    local classes = Warband.recruitedClasses(run, shop)
    local hi = Warband.itemRank(run)
    local lo = math.max(0, hi - Warband.RANK_WINDOW + 1)
    local out
    while true do
        out = {}
        for _, id in ipairs(warbandGear) do
            local def = Item.defs[id]
            local rank = Balance.slotOf(def)
            if classes[def.class] and rank >= lo and rank <= hi then out[#out + 1] = id end
        end
        local wards = 0
        for _, id in ipairs(out) do if Warband.isWard(id) then wards = wards + 1 end end
        local dealable = #out - wards + math.min(wards, Warband.WARDS_PER_DEAL)
        if dealable >= Warband.ITEM_SLOTS or (lo <= 0 and hi >= top) then break end
        if lo > 0 then lo = lo - 1 else hi = hi + 1 end
    end
    return out, DraftShop.gearLevel(run.round)
end

function Warband.itemPrice(item)
    return DraftShop.gearPrice(item and item.level or 0)
end

function Warband.itemSellValue(item)
    return DraftShop.gearSellValue(item)
end

-- Deal the shop: HERO_SLOTS heroes and ITEM_SLOTS items. A slot bought empty stays empty until the
-- next deal. Deterministic off (seed, fight, rerolls).
--
-- A FROZEN card (Warband.toggleFreeze) keeps its slot through every deal -- a reroll and the next
-- fight's alike -- and the rest are dealt around it; it stays frozen until it is bought or thawed. A
-- frozen hero is re-levelled to the floor it now stands on, as a bought one would be; a frozen item
-- keeps the level and the price it was dealt at, which is the bargain the freeze was for. A frozen
-- ward counts against the deal's one ward, and the deal never repeats a frozen item.
function Warband.roll(run)
    local rng = Combat.newRandom(run.seed * 13 + Warband.fightIndex(run) * 1009 + run.rerolls * 7919)
    local old = run.shop or { heroes = {}, items = {} }
    local shop = { heroes = {}, items = {} }
    local open = {}
    for i = 1, Warband.HERO_SLOTS do
        local e = old.heroes[i]
        if e and e.frozen then
            Warband.levelHero(run, e.char)
            Warband.restore(e.char)
            shop.heroes[i] = e
        else
            shop.heroes[i] = false
            open[#open + 1] = i
        end
    end
    local pool, weights = Warband.heroPool(run), {}
    for _, id in ipairs(pool) do weights[id] = Warband.heroWeight(run, id) end
    for n, id in ipairs(weightedSample(rng, pool, #open, function(id) return weights[id] end)) do
        local char = Warband.makeHero(id)
        Warband.levelHero(run, char)
        Warband.restore(char)
        shop.heroes[open[n]] = { id = id, price = Warband.HERO_PRICE, char = char }
    end

    local wards, held = 0, {}
    open = {}
    for i = 1, Warband.ITEM_SLOTS do
        local e = old.items[i]
        if e and e.frozen then
            shop.items[i] = e
            held[e.id] = true
            if Warband.isWard(e.id) then wards = wards + 1 end
        else
            shop.items[i] = false
            open[#open + 1] = i
        end
    end
    local ids, level = Warband.itemCandidates(run, shop)
    local n = 0
    for _, id in ipairs(sample(rng, ids, #ids)) do
        if n >= #open then break end
        local ward = Warband.isWard(id)
        if not held[id] and (not ward or wards < Warband.WARDS_PER_DEAL) then
            if ward then wards = wards + 1 end
            n = n + 1
            local item = Item.instantiate(id, nil, level)
            shop.items[open[n]] = { id = id, item = item, price = Warband.itemPrice(item) }
        end
    end
    run.shop = shop
    return shop
end

-- Freeze or thaw shop card `i` on shelf `kind` ("hero" or "item"). Free, and only a dealt card can
-- be frozen. Returns the new state, or nil and why.
function Warband.toggleFreeze(run, kind, i)
    local list = run.shop and (kind == "hero" and run.shop.heroes or run.shop.items)
    local e = list and list[i]
    if not e then return nil, "That slot is empty." end
    e.frozen = not e.frozen or nil
    return e.frozen == true
end

function Warband.reroll(run)
    if run.gold < Warband.REROLL_COST then return false, "Not enough gold." end
    run.gold = run.gold - Warband.REROLL_COST
    run.rerolls = run.rerolls + 1
    Warband.roll(run)
    return true
end

-- Buy shop hero `i`. The hero comes back UNSEATED: the caller stands it on the board or the bench (or
-- combines it), because where it goes is the drop's question, not the shop's. Levelled to the floor.
function Warband.buyHero(run, i)
    local entry = run.shop and run.shop.heroes[i]
    if not entry then return nil, "That slot is empty." end
    if run.gold < entry.price then return nil, "Not enough gold." end
    run.gold = run.gold - entry.price
    run.shop.heroes[i] = false
    local char = entry.char
    Warband.levelHero(run, char)
    return char
end

-- Buy shop item `i`. Comes back loose; the caller puts it somewhere.
function Warband.buyItem(run, i)
    local entry = run.shop and run.shop.items[i]
    if not entry then return nil, "That slot is empty." end
    if run.gold < entry.price then return nil, "Not enough gold." end
    run.gold = run.gold - entry.price
    run.shop.items[i] = false
    entry.item.worth = entry.price
    return entry.item
end

-- ---------------------------------------------------------------------------
-- Items
-- ---------------------------------------------------------------------------

function Warband.trayFull(run) return #run.tray >= Warband.TRAY_MAX end

function Warband.toTray(run, item)
    if Warband.trayFull(run) then return false end
    run.tray[#run.tray + 1] = item
    return true
end

function Warband.fromTray(run, item)
    for i, it in ipairs(run.tray) do
        if it == item then table.remove(run.tray, i) return true end
    end
    return false
end

-- Put `item` on `char`: onto a copy of itself (the two combine a level up), else into `cell` when named
-- and free, else the first free cell. Returns true when it landed.
function Warband.equip(char, item, cell)
    if not (char and item) then return false end
    if not Character.canCarry(char, item) then return false end
    for c = 1, Character.MAX_INVENTORY do
        local held = char.inventory[c]
        if held and DraftRun.canMergeItems(held, item) and not Item.isStackable(held) then
            char.inventory[c] = DraftRun.mergeItems(held, item)
            char.inventory[c].worth = (held.worth or 0) + (item.worth or 0)
            return true
        end
    end
    if cell and not char.inventory[cell] then
        char.inventory[cell] = item
        return true
    end
    return Character.addItem(char, item)
end

function Warband.sellItem(run, item)
    local value = Warband.itemSellValue(item)
    run.gold = run.gold + value
    return value
end

-- ---------------------------------------------------------------------------
-- Combining and selling heroes
-- ---------------------------------------------------------------------------

-- Every item `from` carries goes to `to` (combining where it can), and what does not fit to the tray;
-- what the tray cannot hold is sold. Returns the gold that overflow paid.
local function pourItems(run, from, to)
    local paid = 0
    for cell = 1, Character.MAX_INVENTORY do
        local item = from.inventory[cell]
        if item then
            from.inventory[cell] = nil
            if not (to and Warband.equip(to, item)) and not Warband.toTray(run, item) then
                paid = paid + Warband.sellItem(run, item)
            end
        end
    end
    return paid
end

-- COMBINE `source` INTO `target`. `source` must already be out of its seat (or never seated -- a hero
-- just bought); `target` keeps its seat, which is handed back holding the result. Returns
-- { char, kind, fromRank, toRank } or nil + reason.
--   merge  the same hero: target ranks up, source's gear pours into it.
--   cross  two roots: a fresh exemplar of their crossing, at the higher rank of the two, holding its
--          own weapon and signature and then both bodies' gear.
function Warband.combine(run, source, target)
    local kind, exemplar = Warband.combineKind(source and source.id, target)
    if not kind then return nil, "Those two do not combine." end
    local short = Warband.crossShortfall(source, target)
    if short then return nil, short end
    local fromRank = target.rank or 1
    local result
    if kind == "merge" then
        result = target
        result.rank = math.min(Warband.MAX_RANK, fromRank + 1)
        result.worth = (target.worth or 0) + (source.worth or 0)
        pourItems(run, source, result)
    else
        result = Warband.makeHero(exemplar, math.max(fromRank, source.rank or 1))
        result.worth = (target.worth or 0) + (source.worth or 0)
        pourItems(run, target, result)
        pourItems(run, source, result)
        -- Hand the new body the target's seat.
        local slot = Warband.benchSlotOf(run, target)
        if slot then run.bench[slot] = result end
        local p = Warband.boardEntryOf(run, target)
        if p then p.char = result end
    end
    Warband.levelHero(run, result)
    Warband.restore(result)
    return { char = result, kind = kind, fromRank = fromRank, toRank = result.rank, replaced = target }
end

-- SELL a hero: what was paid for it back, its gear to the tray (overflow sold). Unseats it.
function Warband.sellHero(run, char)
    Warband.unseat(run, char)
    local value = char.worth or Warband.HERO_PRICE
    run.gold = run.gold + value
    return value + pourItems(run, char, nil)
end

-- ---------------------------------------------------------------------------
-- Levels and health
-- ---------------------------------------------------------------------------

function Warband.levelHero(run, char)
    Growth.resolve(char, Warband.heroLevel(run, char))
end

function Warband.restore(char)
    for _, stat in ipairs(Character.RESOURCE_STATS) do
        local pool = char.stats and char.stats[stat]
        if type(pool) == "table" then pool.current = pool.max end
    end
end

-- Every hero to the floor's level and full health, and every drunk draught back on the shelf -- a round
-- is a whole match, as it is in the Draft.
-- DEBUG Breach health (models/breach.lua) is cut off a hero for one fight and handed back here.
function Warband.restoreHeroes(run)
    for _, char in ipairs(Warband.heroes(run)) do Breach.restore(char) end
end

function Warband.readyHeroes(run)
    for _, char in ipairs(Warband.heroes(run)) do
        Breach.restore(char)
        Warband.levelHero(run, char)
        Warband.restore(char)
        for cell = 1, Character.MAX_INVENTORY do
            local item = char.inventory[cell]
            if item and Item.isStackable(item) then
                item.stock = item.stock or item.quantity
                item.quantity = math.max(item.quantity or 0, item.stock)
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- The fight
-- ---------------------------------------------------------------------------

local function poolCtx(run, depth)
    local info = Warband.floorInfo(run.floor)
    return {
        biome = info.biome,
        depth = depth,
        rung = Descent.floorWithinCircle(depth),
        quest = {
            sin = info.sin and info.sin.id,
            floorLevel = Descent.floorLevel({ floor = depth }),
            dangerLevel = Descent.dangerLevel({ floor = depth }),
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
    local out = {}
    for i, id in ipairs(comp) do
        if type(id) ~= "string" or not Character.defs[id] then return nil end
        out[i] = id
    end
    return out
end

-- The fights the pool offers at `depth`: ordinary fights, and elites for the floor's last fight.
function Warband.candidates(run, depth, kind)
    local ctx = poolCtx(run, depth)
    local out = {}
    for _, e in ipairs(Encounter.pool(ctx)) do
        if e.kind == kind then
            local def = Encounter.get(e.id)
            if def and not def.allies then
                out[#out + 1] = { id = e.id, kind = e.kind, name = e.name, weight = e.weight or 1, def = def }
            end
        end
    end
    return out, ctx
end

function Warband.bossChoice(run)
    local info = Warband.floorInfo(run.floor)
    local depth = info.depths[2]
    if info.crown then
        return { boss = true, kind = "boss", name = "The Hollow Crown", depth = depth,
            composition = Descent.crownGuard(4), win = { type = "killAll" } }
    end
    local sin = info.sin
    local target = Descent.stairTarget(depth)
    local n = 1
    while n < Descent.GUARD_MAX and Descent.guardWorthOf(sin, true, depth, n) < target do n = n + 1 end
    return { boss = true, kind = "boss", name = Descent.guardianName(sin, true) or info.name, depth = depth,
        composition = Descent.guardList(sin, true, depth, n), win = Descent.stairWin(sin, true) }
end

-- The current fight, rolled once and kept until it is won or walked past. The floor's last ordinary
-- fight is an elite where the pool has one.
function Warband.currentFight(run)
    if run.choice then return run.choice end
    if Warband.isBoss(run) then
        run.choice = Warband.bossChoice(run)
        return run.choice
    end
    local depth = Warband.depthOf(run)
    local rng = Combat.newRandom(run.seed * 31 + Warband.fightIndex(run) * 977)
    local kinds = (run.fight == Warband.FIGHTS_PER_FLOOR) and { "elite", "combat" } or { "combat" }
    -- A roll that fields more bodies than the cap is set aside, and the next drawn; when nothing fits,
    -- the smallest roll seen is fought (Warband.enemyCap).
    local cap, smallest = Warband.enemyCap(run), nil
    for _, kind in ipairs(kinds) do
        local list, ctx = Warband.candidates(run, depth, kind)
        while #list > 0 do
            local total = 0
            for _, e in ipairs(list) do total = total + e.weight end
            local roll = (rng(1000000) / 1000000) * total
            local pick = #list
            for i, e in ipairs(list) do
                roll = roll - e.weight
                if roll <= 0 then pick = i break end
            end
            local e = table.remove(list, pick)
            local comp = rollComposition(e.def, ctx)
            if comp then
                local choice = { id = e.id, kind = e.kind, name = e.name or e.id, depth = depth,
                    rung = ctx.rung, composition = comp }
                if #comp <= cap then
                    run.choice = choice
                    return run.choice
                end
                if not smallest or #comp < #smallest.composition then smallest = choice end
            end
        end
    end
    run.choice = smallest
    return smallest
end

-- The fight's heading, as the battle screen's encounter line prints it.
function Warband.fightTitle(run)
    local info = Warband.floorInfo(run.floor)
    local choice = Warband.currentFight(run)
    local step = Warband.isBoss(run) and "Boss" or ("Fight " .. run.fight .. " of " .. Warband.FIGHTS_PER_FLOOR)
    return ("Floor %d: %s  -  %s  -  %s"):format(run.floor, info.name, step, choice and choice.name or "?")
end

-- ---------------------------------------------------------------------------
-- What a fight pays
-- ---------------------------------------------------------------------------

function Warband.interest(run)
    return math.min(Warband.INTEREST_MAX, math.floor(math.max(0, run.gold) / Warband.INTEREST_STEP))
end

function Warband.income(run, won, boss)
    local n = Warband.INCOME + Warband.interest(run)
    if won then n = n + Warband.WIN_BONUS end
    if won and boss then n = n + Warband.BOSS_BONUS end
    return n
end

-- Bound and no-steal pieces are a body's own and never handed over, the rule the campaign's draw keeps
-- (Spoils' rankCandidates).
local function lootable(id)
    local def = Item.defs[id]
    return def and def.type ~= "material" and not def.currency and not def.race
        and not def.bound and not def.noSteal
end

-- THE ENCOUNTER'S LOOT LIST: what the fight's blueprint authors (`loot`) and then every body in the
-- rolled composition's own `drops`, in composition order, deduplicated. A boss has no blueprint, so
-- its list is its guard's drops alone.
function Warband.lootList(run, choice)
    choice = choice or Warband.currentFight(run)
    local out, seen = {}, {}
    local function add(id)
        if not seen[id] and lootable(id) then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    if not choice then return out end
    local def = choice.id and Encounter.get(choice.id)
    for _, id in ipairs((def and type(def.loot) == "table" and def.loot) or {}) do add(id) end
    for _, charId in ipairs(choice.composition or {}) do
        local body = Character.defs[charId]
        for _, id in ipairs((body and body.drops) or {}) do add(id) end
    end
    return out
end

-- WHAT A WON FIGHT PAYS, decided once: the gold, and the finds. The finds come off the encounter's
-- loot list (Warband.lootList): whatever the battle rolled (`dropped`) that is ON the list leads, the
-- rest is drawn from the list off the run's seed. Only a list too short to fill the count tops up from
-- the run's shelf, so a fight of bodies that drop nothing still pays. Returns { gold, loot = { ids } }.
function Warband.payout(run, dropped)
    local boss = Warband.isBoss(run)
    local want = boss and Warband.BOSS_LOOT or Warband.LOOT
    local list = Warband.lootList(run)
    local onList = {}
    for _, id in ipairs(list) do onList[id] = true end
    local loot, seen = {}, {}
    local function take(id)
        if #loot < want and not seen[id] then
            seen[id] = true
            loot[#loot + 1] = id
        end
    end
    for _, id in ipairs(dropped or {}) do
        if onList[id] then take(id) end
    end
    local rng = Combat.newRandom(run.seed * 7 + Warband.fightIndex(run) * 131)
    for _, id in ipairs(sample(rng, list, #list)) do take(id) end
    if #loot < want then
        for _, id in ipairs(sample(rng, (Warband.itemCandidates(run)), want)) do take(id) end
    end
    return { gold = Warband.income(run, true, boss), loot = loot }
end

-- Step past the current fight to the next one (or the next floor's first; or the end of the run).
local function advance(run)
    run.choice = nil
    if Warband.isBoss(run) then
        run.floor = run.floor + 1
        run.fight = 1
        if run.floor > Warband.FLOORS then
            run.floor = Warband.FLOORS
            run.outcome = "won"
        end
    else
        run.fight = run.fight + 1
    end
    run.rerolls = 0
    run.round = Warband.tier(run)
end

-- A won fight, paying `pay` (Warband.payout's table). The finds land in the tray; whatever the tray
-- cannot hold is sold on the spot. Returns the run.
function Warband.win(run, pay)
    Warband.restoreHeroes(run)
    pay = pay or Warband.payout(run)
    run.wins = run.wins + 1
    run.gold = run.gold + (pay.gold or 0)
    local level = select(2, Warband.itemCandidates(run))
    local landed, sold = {}, 0
    for _, id in ipairs(pay.loot or {}) do
        local item = Item.instantiate(id, nil, level)
        item.worth = Warband.itemPrice(item)
        if Warband.toTray(run, item) then landed[#landed + 1] = item.name or id
        else sold = sold + Warband.sellItem(run, item) end
    end
    local boss = Warband.isBoss(run)
    run.news = { won = true, boss = boss, gold = pay.gold or 0, loot = landed, sold = sold }
    advance(run)
    if not run.outcome then Warband.roll(run) end
    return run
end

-- A lost fight: a life, and the wage. A boss is not walked past.
function Warband.lose(run)
    Warband.restoreHeroes(run)
    run.losses = run.losses + 1
    run.lives = run.lives - 1
    local boss = Warband.isBoss(run)
    local gold = Warband.income(run, false, boss)
    run.gold = run.gold + gold
    run.news = { won = false, boss = boss, gold = gold, loot = {}, sold = 0 }
    if run.lives <= 0 then
        run.outcome = "lost"
        return run
    end
    if boss then
        run.rerolls = 0
    else
        advance(run)
    end
    Warband.roll(run)
    return run
end

-- The opts states/battle.lua takes for the current fight. `cb` carries onWin / onLoss, and
-- `phase(opts)` builds the buy phase in place of the battle's deployment phase.
function Warband.battleOpts(run, cb)
    cb = cb or {}
    local info = Warband.floorInfo(run.floor)
    local choice = Warband.currentFight(run)
    local opts = {
        biome = info.biome,
        depth = choice.depth,
        enemyLevel = Warband.enemyLevel(run),
        prestige = run.floor,
        party = {},          -- filled by the phase with the heroes it fields, at the bell
        onWin = cb.onWin,
        onLoss = cb.onLoss,
        lossLabel = "Continue",
        routedLabel = "Continue",
        deployPhase = cb.phase,
        -- DEBUG: the lethal-board playtest (models/breach.lua). Asked at the bell, not now, so the buy
        -- phase's toggle takes the fight it is pressed before.
        breach = function() return Breach.enabled end,
        -- The victory panel says what the RUN pays, not what the campaign would have.
        spoilsFor = function(spoils)
            local pay = Warband.payout(run, spoils and spoils.loot)
            run.pendingPay = pay
            return { gold = pay.gold, loot = pay.loot }
        end,
    }
    if choice.boss then
        local composition = choice.composition
        opts.encounter = { kind = "objective", music = "music.boss", name = choice.name }
        opts.quest = { sin = info.sin and info.sin.id, map = { biome = info.biome, objective = {
            name = choice.name,
            composition = function() return composition end,
            win = choice.win,
        } } }
    else
        opts.encounter = { kind = choice.kind, id = choice.id, name = choice.name, composition = choice.composition }
        opts.rung = choice.rung
        opts.quest = { sin = info.sin and info.sin.id }
    end
    return opts
end

return Warband
