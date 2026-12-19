-- THE CAMPFIRE RUN: a quick, self-contained roguelike mode reached from the title screen, separate
-- from the campaign behind New Game. A test iteration, borrowed from two places on purpose:
--
--   * the LOOP is Tiny Rogues' -- a company is picked at a campfire, then the run goes room by room.
--     When a room is done, two doors open and the player picks which to take. A few rooms make a floor
--     and the floor's boss stands behind the last. Beat every floor's boss and the run is won; lose any
--     fight and it is over.
--   * the SCREENS lean on Teamfight Tactics (states/rogue.lua): a bench of units, a row of slots you
--     drag them into, a unit card on hover, and the next fight's enemies shown before you commit.
--
-- IT REUSES THE RIFT'S CONTENT AND NONE OF ITS PROGRESSION. Each floor is one of the descent's circles,
-- its rooms are rolled out of the same encounter pool a rift floor rolls from (Encounter.pool, at the
-- circle's biome and depth), its boss is that circle's general seated the way her stair seats her
-- (Descent.guardList / stairWin), its finds come off the same depth-banded draw (Spoils), and its relics
-- are the rift's shelf (Relic). Nothing here touches the campaign's save, stash, gold, injuries or class
-- levels. The run keeps its own small file, and so does the list of disciplines it has unlocked.
--
-- WHAT A RUN IS MADE OF, in the order a player meets it:
--   * a ROUTE of four floors: one circle drawn from each of three bands (shallow, middle, deep) and the
--     Crown under them, so no two runs walk the same circles but every run gets harder as it goes.
--   * DOORS that say what they pay. A fight pays a pick of three finds; an elite pays a better pick, a
--     relic and a level; the boss pays a pick of three relics, a level, a full heal and a recruit. Some
--     doors are not fights at all: a rest, a merchant, an altar, a chest, a stranger who would join.
--   * LEVELS IN TWO PARTS. The floor raises the company to one under its own level (the baseline, so a
--     company that only takes plain fights is never hopeless), and every elite and boss won adds an EDGE
--     level on top of that -- each of which deals a pick of three company-wide boons.
--   * A COMPANY OF UP TO SIX, four fielded. A body that falls in a fight is lost for the run, and the
--     bench is what a run spends to survive that.
--
-- Pure model: no love.graphics, so it loads under the headless tests (tests/rogue_run_spec.lua).

local Character = require("models.character")
local Growth = require("models.growth")
local Encounter = require("models.encounter")
local Descent = require("models.descent")
local Combat = require("models.combat")
local Item = require("models.item")
local Relic = require("models.relic")

local RogueRun = {}

local spendRoom -- defined with the stops, called by closeOffer

RogueRun.PARTY_MAX = 4       -- fielded
RogueRun.BENCH_MAX = 2       -- waiting; the company is at most PARTY_MAX + BENCH_MAX
RogueRun.ROOMS_PER_FLOOR = 5 -- rooms before the boss; the boss is room ROOMS_PER_FLOOR + 1
RogueRun.CHOICES = 2
RogueRun.ITEM_PICK = 3       -- finds dealt after a won room
RogueRun.BOSS_RELICS = 3     -- relics dealt by a beaten boss
RogueRun.BASE_LAG = 1        -- the baseline sits this many levels under the floor's own

-- WHO SITS AT THE FIRE: the seven root classes, on their own blueprints with their own authored kits --
-- this mode has no shop at the fire, so a body arrives armed. A discipline joins the fire once a run has
-- unlocked it (RogueRun.unlockAfterBoss); its exemplar body sits beside the roots from then on.
RogueRun.ROSTER = {
    "character_fighter", "character_knight", "character_mage", "character_priest",
    "character_rogue", "character_alchemist", "character_archer",
}

-- The fire's ids: the roots, then every unlocked discipline's exemplar, skipping unknown ids.
function RogueRun.rosterIds(unlocked)
    local ids = {}
    for _, id in ipairs(RogueRun.ROSTER) do
        if Character.defs[id] then ids[#ids + 1] = id end
    end
    for _, d in ipairs(RogueRun.disciplines()) do
        if unlocked and unlocked[d.id] and Character.defs[d.exemplar] then ids[#ids + 1] = d.exemplar end
    end
    return ids
end

-- The roster as fresh, level-1 bodies.
function RogueRun.campfire(unlocked)
    local out = {}
    for _, id in ipairs(RogueRun.rosterIds(unlocked)) do out[#out + 1] = Character.instantiate(id) end
    return out
end

-- ---------------------------------------------------------------------------
-- Disciplines: what playing unlocks
-- ---------------------------------------------------------------------------

-- Every discipline that has a body to field: { id, name, exemplar, requires = { root = n } }, sorted.
function RogueRun.disciplines()
    local Class = require("models.class")
    local out = {}
    for id, def in pairs(Class.defs) do
        if def.requires and def.exemplar and Character.defs[def.exemplar] then
            out[#out + 1] = { id = id, name = def.name or id, exemplar = def.exemplar, requires = def.requires }
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

-- The root class a body stands in, for the unlock check. A discipline exemplar is authored on its root
-- (character_paladin is a knight), which is exactly what the check wants.
local function classOf(char)
    local def = Character.defs[char.id]
    return char.class or (def and def.class)
end

-- A BEATEN BOSS UNLOCKS ONE DISCIPLINE, and it has to be one the company could have grown into: every
-- root the discipline requires has to have been in the company that won (a crossing needs both parents
-- there). One per boss rather than all that qualify, so the fire fills over several runs and each unlock
-- is announced on its own. Returns the discipline (and marks `unlocked`), or nil.
function RogueRun.unlockAfterBoss(run, unlocked)
    if not unlocked then return nil end
    local have = {}
    for _, char in ipairs(RogueRun.company(run)) do
        local c = classOf(char)
        if c then have[c] = true end
    end
    local open = {}
    for _, d in ipairs(RogueRun.disciplines()) do
        if not unlocked[d.id] then
            local ok = true
            for root in pairs(d.requires) do if not have[root] then ok = false break end end
            if ok then open[#open + 1] = d end
        end
    end
    if #open == 0 then return nil end
    local rng = Combat.newRandom(run.seed * 13 + run.floor * 977)
    local d = open[rng(#open)]
    unlocked[d.id] = true
    return d
end

-- ---------------------------------------------------------------------------
-- The route
-- ---------------------------------------------------------------------------

-- THREE BANDS AND THE CROWN. A run draws one circle from each band, so the circle varies run to run
-- while the depth climbs floor by floor -- drawing three circles from all seven could put Pride first.
RogueRun.BANDS = {
    { "gluttony", "lust" },
    { "greed", "wrath" },
    { "sloth", "envy", "pride" },
}

local function sinById(id)
    for _, sin in ipairs(Descent.SINS) do if sin.id == id then return sin end end
    return nil
end

-- One circle's floor: its name, sin, biome and the two rift depths it owns. A circle's rooms are rolled
-- at the shallower depth for the first half of the floor and the deeper one for the rest and the boss.
function RogueRun.circleFloor(id)
    local sin = sinById(id)
    if not sin then return nil end
    local index
    for i, sid in ipairs(Descent.INFERNO) do if sid == id then index = i end end
    local deep = (index or 1) * Descent.FLOORS_PER_CIRCLE
    return { name = sin.name or id, id = id, sin = sin, biome = sin.biome,
        depths = { deep - Descent.FLOORS_PER_CIRCLE + 1, deep } }
end

function RogueRun.crownFloor()
    return { name = "The Crown", id = "crown", crown = true, biome = "underworld",
        depths = { Descent.FLOORS, Descent.FLOORS } }
end

-- Every floor a run could walk: each band's circles, then the Crown. The spec sweeps this.
function RogueRun.allFloors()
    local out = {}
    for _, band in ipairs(RogueRun.BANDS) do
        for _, id in ipairs(band) do
            local f = RogueRun.circleFloor(id)
            if f then out[#out + 1] = f end
        end
    end
    out[#out + 1] = RogueRun.crownFloor()
    return out
end

-- The route a seed walks: one circle per band, then the Crown.
function RogueRun.route(seed)
    local rng = Combat.newRandom((seed or 1) * 7 + 3)
    local floors = {}
    for _, band in ipairs(RogueRun.BANDS) do
        local f = RogueRun.circleFloor(band[rng(#band)])
        if f then floors[#floors + 1] = f end
    end
    floors[#floors + 1] = RogueRun.crownFloor()
    return floors
end

function RogueRun.floorOf(run) return run.floors[run.floor] end

-- Is the next room the floor's boss?
function RogueRun.bossNext(run)
    return run.room >= RogueRun.ROOMS_PER_FLOOR
end

-- The rift depth the next room is fought at (sets the enemy level and the encounter pool's band).
function RogueRun.depthOf(run)
    local floor = RogueRun.floorOf(run)
    if RogueRun.bossNext(run) then return floor.depths[2] end
    local half = math.ceil(RogueRun.ROOMS_PER_FLOOR / 2)
    return run.room < half and floor.depths[1] or floor.depths[2]
end

-- The enemies' level at a depth, rounded.
function RogueRun.enemyLevel(depth)
    return math.max(1, math.floor(Descent.dangerLevel({ floor = depth }) + 0.5))
end

-- The company's level for a fight at `depth`: the baseline (a level under the enemies) plus the edge
-- the run has earned off elites and bosses.
function RogueRun.partyLevel(depth, edge)
    return math.max(1, RogueRun.enemyLevel(depth) - RogueRun.BASE_LAG + (edge or 0))
end

-- ---------------------------------------------------------------------------
-- A run
-- ---------------------------------------------------------------------------

-- A new run around the chosen bodies (1..PARTY_MAX). `seed` drives every door and the route.
function RogueRun.new(party, seed)
    seed = seed or os.time()
    local run = {
        party = {},          -- fielded, 1..PARTY_MAX
        bench = {},          -- waiting, 1..BENCH_MAX
        lost = {},           -- fell in a fight: gone for the run
        floors = RogueRun.route(seed),
        floor = 1,
        room = 0,            -- rooms spent on this floor (fights, rests, stops alike)
        cleared = 0,         -- fights won in the whole run
        seed = seed,
        rolls = 0,
        gold = 0,
        edge = 0,            -- levels earned above the baseline
        relics = Relic.newState(),
        boons = { bonus = {}, maxBonus = {}, taken = {} },
        pending = {},        -- offers waiting to be answered, first first
        outcome = nil,       -- "won" | "lost" once the run is decided
    }
    for i = 1, math.min(#party, RogueRun.PARTY_MAX) do run.party[i] = party[i] end
    RogueRun.rollChoices(run)
    RogueRun.levelParty(run)
    return run
end

-- Everyone in the company, fielded first.
function RogueRun.company(run)
    local out = {}
    for _, c in ipairs(run.party) do out[#out + 1] = c end
    for _, c in ipairs(run.bench or {}) do out[#out + 1] = c end
    return out
end

function RogueRun.companySize(run) return #run.party + #(run.bench or {}) end

-- The pool context a room is rolled from, shaped like a rift floor's.
local function roomCtx(run, depth)
    local floor = RogueRun.floorOf(run)
    return {
        biome = floor.biome,
        depth = depth,
        rung = Descent.floorWithinCircle(depth),
        quest = {
            sin = floor.sin and floor.sin.id,
            floorLevel = Descent.floorLevel({ floor = depth }),
            dangerLevel = Descent.dangerLevel({ floor = depth }),
        },
    }
end

-- Roll a room's composition up front (so the door can preview it and the fight seats exactly that).
local function rollComposition(def, ctx)
    if not def or not def.composition then return nil end
    local comp = def.composition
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

-- The fights a room may be: combat and elite stops whose bodies can be rolled. Exposed for the spec.
function RogueRun.candidates(run, depth)
    local ctx = roomCtx(run, depth)
    local out = {}
    for _, e in ipairs(Encounter.pool(ctx)) do
        if e.kind == "combat" or e.kind == "elite" then
            local def = Encounter.get(e.id)
            -- An encounter with escorts of its own needs a quest's allies wiring this mode does not have.
            if def and not def.allies then
                out[#out + 1] = { id = e.id, kind = e.kind, name = e.name, weight = e.weight, def = def }
            end
        end
    end
    return out, ctx
end

-- Weighted pick without replacement.
local function pick(rng, list)
    local total = 0
    for _, e in ipairs(list) do total = total + e.weight end
    if total <= 0 then return nil end
    local roll = (rng(1000000) / 1000000) * total
    for i, e in ipairs(list) do
        roll = roll - e.weight
        if roll <= 0 then return table.remove(list, i) end
    end
    return table.remove(list, #list)
end

-- The boss room for the current floor: the circle's general and her guard, sized the way her stair is,
-- or the Crown's court at the bottom.
function RogueRun.bossChoice(run)
    local floor = RogueRun.floorOf(run)
    local depth = floor.depths[2]
    if floor.crown then
        return {
            boss = true, kind = "boss", name = "The Hollow Crown", depth = depth,
            composition = Descent.crownGuard(4), win = { type = "killAll" },
        }
    end
    local sin = floor.sin
    local target = Descent.stairTarget(depth)
    local n = 1
    while n < Descent.GUARD_MAX and Descent.guardWorthOf(sin, true, depth, n) < target do
        n = n + 1
    end
    return {
        boss = true, kind = "boss",
        name = Descent.guardianName(sin, true) or floor.name,
        depth = depth,
        composition = Descent.guardList(sin, true, depth, n),
        win = Descent.stairWin(sin, true),
    }
end

-- ---------------------------------------------------------------------------
-- Doors that are not fights
-- ---------------------------------------------------------------------------

-- THE RIFT'S OWN STOPS, dealt as doors. Each borrows its name from the rift's blueprint and keeps the
-- rift's verb where the rift has one:
--   rest      the camp's free verb -- half of everything missing back (Player.camp), bench included
--   merchant  relics and finds for the gold the fights paid
--   altar     a pick of two relics, paid for in blood: every body gives a fifth of its health
--   treasure  a pick of three finds a rank deeper than the floor's, and a little gold
--   recruit   a stranger at the fire: a pick of two bodies, only while the company has room
RogueRun.STOPS = {
    rest = { id = "encounter_rest", name = "Rest" },
    merchant = { id = "encounter_merchant", name = "Merchant" },
    altar = { id = "encounter_shrine", name = "Sin's Altar" },
    treasure = { id = "encounter_treasure", name = "Treasure Chest" },
    recruit = { name = "A Stranger at the Fire" },
}
RogueRun.REST_CHANCE = 0.25    -- per deal, on rooms REST_FROM .. the second-to-last
RogueRun.REST_FROM = 2         -- never on the floor's first rooms: nothing has been spent yet
RogueRun.STOP_CHANCE = 0.40    -- per deal, that one door is a merchant, altar, chest or stranger
RogueRun.STOP_WEIGHTS = { merchant = 3, altar = 2, treasure = 3, recruit = 2 }
RogueRun.STOP_ORDER = { "merchant", "altar", "treasure", "recruit" }
RogueRun.ALTAR_TOLL = 0.2      -- of max health, from every body in the company
RogueRun.TREASURE_GOLD = 15    -- per floor

-- Does this deal offer the rest door? `roll` is a draw in [0, 1). Always on the last room before the
-- boss, so the boss can be met fresh by a company that gave up a fight for it.
function RogueRun.offersRest(run, roll)
    if run.room == RogueRun.ROOMS_PER_FLOOR - 1 then return true end
    return run.room >= RogueRun.REST_FROM and roll < RogueRun.REST_CHANCE
end

local function stopName(kind)
    local s = RogueRun.STOPS[kind]
    local def = s and s.id and Encounter.get(s.id)
    return (def and def.name) or (s and s.name) or kind
end

function RogueRun.restChoice()
    return { rest = true, stop = "rest", kind = "rest", id = RogueRun.STOPS.rest.id, name = stopName("rest") }
end

local function stopChoice(kind)
    return { stop = kind, kind = kind, name = stopName(kind) }
end

-- Which stops this deal may draw. A stranger only knocks while there is room in the company and a body
-- left at the fire to send.
local function stopPool(run, unlocked)
    local out = {}
    for _, kind in ipairs(RogueRun.STOP_ORDER) do
        local ok = true
        if kind == "recruit" then
            ok = RogueRun.companySize(run) < RogueRun.PARTY_MAX + RogueRun.BENCH_MAX
                and #RogueRun.strangers(run, unlocked) > 0
        end
        if ok then out[#out + 1] = { kind = kind, weight = RogueRun.STOP_WEIGHTS[kind] } end
    end
    return out
end

-- The party as the camp's arithmetic wants it: a player whose roster is the whole company.
local function campPlayer(run) return { roster = RogueRun.company(run) } end

-- What resting would do: one row per body, { char, from, to, max } for health (Player.campForecast).
function RogueRun.restForecast(run)
    return require("models.player").campForecast(campPlayer(run))
end

-- Spend the room a stop took and deal the next doors.
function spendRoom(run)
    run.room = run.room + 1
    RogueRun.rollChoices(run)
    RogueRun.levelParty(run)
end

function RogueRun.rest(run)
    require("models.player").camp(campPlayer(run))
    spendRoom(run)
    return run
end

-- ---------------------------------------------------------------------------
-- Finds
-- ---------------------------------------------------------------------------

-- May a find be offered at all? Gear and consumables only -- not forging stock or coin, which this mode
-- has no use for -- and only pieces at least one body in the company may carry (a race item for a
-- people nobody here is).
local function offerable(run, id)
    local def = Item.defs[id]
    if not def or def.type == "material" or def.currency then return false end
    for _, char in ipairs(RogueRun.company(run)) do
        if Character.canCarry(char, def) then return true end
    end
    return false
end

-- A seeded stand-in for the shared generator, so a deal replays off the run's seed.
local function rngFor(run, salt)
    run.rolls = run.rolls + 1
    return Combat.newRandom(run.seed * 31 + run.rolls * 7919 + (salt or 0))
end

-- Up to `n` distinct offerable finds: `first` (a fight's own drops) ahead of the floor's draw at
-- `floorLevel`.
function RogueRun.dealFinds(run, n, floorLevel, first)
    local Spoils = require("models.spoils")
    local out, seen = {}, {}
    local function add(id)
        if #out < n and not seen[id] and offerable(run, id) then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    for _, id in ipairs(first or {}) do add(id) end
    for _ = 1, 6 do
        if #out >= n then break end
        for _, id in ipairs(Spoils.cache({ floorLevel = floorLevel, count = n * 2 })) do add(id) end
    end
    return out
end

-- The level a find is drawn at for the current room, `bump` ranks deeper.
local function findLevel(run, bump)
    return math.floor(Descent.floorLevel({ floor = RogueRun.depthOf(run) }) + (bump or 0))
end

-- Put a find on a body: into its first free cell, or over `replace` (a cell index) when the grid is
-- full. The piece it displaces is dropped. Returns true when it landed.
function RogueRun.giveItem(run, char, id, replace)
    local def = Item.defs[id]
    if not (char and def) then return false end
    if not Character.canCarry(char, def) then return false end
    local item = Item.instantiate(id)
    if replace then
        local old = char.inventory[replace]
        if old and Item.isBound and Item.isBound(old) then return false end
        char.inventory[replace] = item
        return true
    end
    return Character.addItem(char, item)
end

-- How many free cells a body has.
function RogueRun.freeCells(char)
    local n = 0
    for i = 1, Character.MAX_INVENTORY do if not char.inventory[i] then n = n + 1 end end
    return n
end

-- ---------------------------------------------------------------------------
-- Offers: what a run is waiting on the player to answer
-- ---------------------------------------------------------------------------

-- An offer is one of:
--   { type = "items",  ids = {...}, source }        take one find, or skip
--   { type = "relics", ids = {...}, source, toll }  take one relic (toll: altar blood), or skip
--   { type = "boon",   ids = {...} }                take one company boon (no skip: a level is a level)
--   { type = "recruit", ids = {...} }               take one body, or skip
--   { type = "merchant", stock = {...} }            buy any, then leave
--   { type = "unlock", discipline }                 a notice, dismissed
-- Rooms do not deal doors past an offer: the screen opens the first one and the doors wait behind it.
function RogueRun.offer(run) return run.pending[1] end

local function push(run, offer) run.pending[#run.pending + 1] = offer end

-- Close the waiting offer. When it was the last thing a stop dealt, the stop is done and its room spent.
function RogueRun.closeOffer(run)
    table.remove(run.pending, 1)
    if run.stopOpen and #run.pending == 0 then
        run.stopOpen = nil
        spendRoom(run)
    end
end

-- Answer the waiting offer with `id` (nil skips, where skipping is allowed). `target` names the body an
-- item goes to and `replace` a cell to put it over. Returns true when the offer is done with.
function RogueRun.answer(run, id, target, replace)
    local offer = run.pending[1]
    if not offer then return false end
    if offer.type == "items" then
        if id and not RogueRun.giveItem(run, target, id, replace) then return false end
    elseif offer.type == "relics" then
        if id then
            Relic.grant(run.relics, id)
            if offer.toll then RogueRun.payToll(run, offer.toll) end
        end
    elseif offer.type == "boon" then
        if not id then return false end
        RogueRun.takeBoon(run, id)
    elseif offer.type == "recruit" then
        if id then RogueRun.recruit(run, id) end
    end
    RogueRun.closeOffer(run)
    return true
end

-- The altar's price: `share` of max health from every body, never below 1.
function RogueRun.payToll(run, share)
    for _, char in ipairs(RogueRun.company(run)) do
        local hp = char.stats and char.stats.health
        if type(hp) == "table" then
            hp.current = math.max(1, hp.current - math.floor(hp.max * share + 0.5))
        end
    end
end

-- ---------------------------------------------------------------------------
-- Boons: what an edge level deals
-- ---------------------------------------------------------------------------

-- COMPANY-WIDE, and folded into the same bag the relics fold into (battle's relicBonus), so a boon is a
-- relic with no card. Magnitudes scale with the floor the level was earned on, since a +2 that matters
-- at level 4 is noise at level 40. `once` boons leave the pool when taken.
RogueRun.BOONS = {
    { id = "might", name = "Might", stat = "damage", per = 2, what = "Attack" },
    { id = "focus", name = "Focus", stat = "magicDamage", per = 2, what = "Magic" },
    { id = "hide", name = "Thick Hide", stat = "defense", per = 2, what = "Defense" },
    { id = "ward", name = "Inner Ward", stat = "magicDefense", per = 2, what = "Magic Defense" },
    { id = "vigour", name = "Vigour", stat = "health", per = 8, pool = true, what = "max Health" },
    { id = "depth", name = "Deep Well", stat = "mana", per = 4, pool = true, what = "max Mana" },
    { id = "quick", name = "Quickness", stat = "speed", per = 1, what = "Speed" },
    { id = "stride", name = "Long Stride", stat = "movement", per = 1, flat = true, once = true, what = "Movement" },
}

local function boonById(id)
    for _, b in ipairs(RogueRun.BOONS) do if b.id == id then return b end end
    return nil
end

-- The amount a boon grants on the run's current floor.
function RogueRun.boonAmount(run, b)
    if b.flat then return b.per end
    return b.per * run.floor
end

-- The boon's line, as its card says it: "+4 Attack to the company".
function RogueRun.boonText(run, id)
    local b = boonById(id)
    if not b then return id end
    return ("+%d %s"):format(RogueRun.boonAmount(run, b), b.what)
end

function RogueRun.boonName(id)
    local b = boonById(id)
    return b and b.name or id
end

local function dealBoons(run)
    local pool = {}
    for _, b in ipairs(RogueRun.BOONS) do
        if not (b.once and run.boons.taken[b.id]) then pool[#pool + 1] = { id = b.id, weight = 1 } end
    end
    local rng = rngFor(run, 41)
    local ids = {}
    while #ids < 3 and #pool > 0 do ids[#ids + 1] = pick(rng, pool).id end
    return ids
end

function RogueRun.takeBoon(run, id)
    local b = boonById(id)
    if not b then return end
    local field = b.pool and "maxBonus" or "bonus"
    run.boons[field][b.stat] = (run.boons[field][b.stat] or 0) + RogueRun.boonAmount(run, b)
    run.boons.taken[b.id] = (run.boons.taken[b.id] or 0) + 1
end

-- Earn an edge level: one more level over the baseline, and a boon to pick.
local function earnEdge(run)
    run.edge = run.edge + 1
    push(run, { type = "boon", ids = dealBoons(run) })
end

-- ---------------------------------------------------------------------------
-- The company: recruits, the bench, the lost
-- ---------------------------------------------------------------------------

-- Fire bodies not already in (or lost from) the company, as ids.
function RogueRun.strangers(run, unlocked)
    local taken = {}
    for _, c in ipairs(RogueRun.company(run)) do taken[c.id] = true end
    for _, c in ipairs(run.lost or {}) do taken[c.id] = true end
    local out = {}
    for _, id in ipairs(RogueRun.rosterIds(unlocked or run.unlocked)) do
        if not taken[id] then out[#out + 1] = id end
    end
    return out
end

local function dealStrangers(run, n)
    local pool = {}
    for _, id in ipairs(RogueRun.strangers(run)) do pool[#pool + 1] = { id = id, weight = 1 } end
    local rng = rngFor(run, 77)
    local ids = {}
    while #ids < n and #pool > 0 do ids[#ids + 1] = pick(rng, pool).id end
    return ids
end

-- A stranger joins: fielded if a slot is open, else benched, at the company's level and full health.
function RogueRun.recruit(run, id)
    if RogueRun.companySize(run) >= RogueRun.PARTY_MAX + RogueRun.BENCH_MAX then return nil end
    if not Character.defs[id] then return nil end
    local char = Character.instantiate(id)
    Growth.resolve(char, RogueRun.partyLevel(RogueRun.depthOf(run), run.edge))
    local hp = char.stats.health
    if type(hp) == "table" then hp.current = hp.max end
    if #run.party < RogueRun.PARTY_MAX then run.party[#run.party + 1] = char
    else run.bench[#run.bench + 1] = char end
    return char
end

-- Swap two company seats. A seat is { where = "party"|"bench", index }. Moving a body onto an empty
-- seat moves it; the fielded row never drops below one.
function RogueRun.swap(run, a, b)
    local la, lb = run[a.where], run[b.where]
    local ca, cb = la[a.index], lb[b.index]
    if not ca then return false end
    if a.where == b.where and a.index == b.index then return false end
    local cap = { party = RogueRun.PARTY_MAX, bench = RogueRun.BENCH_MAX }
    if b.index > cap[b.where] then return false end
    if cb then
        la[a.index], lb[b.index] = cb, ca
    else
        if a.where == "party" and b.where == "bench" and #run.party <= 1 then return false end
        table.remove(la, a.index)
        table.insert(lb, math.min(b.index, #lb + 1), ca)
    end
    return true
end

-- THE FALLEN ARE LOST FOR THE RUN. The battle stands every fallen body back up on a win
-- (Combat.reviveFallenParty) -- that mercy is the campaign's, where an injury is the price. Here the
-- bench is the price: a body that went down leaves the company, and the first benched body steps up.
function RogueRun.loseBodies(run, fallen)
    if not fallen or #fallen == 0 then return {} end
    local gone = {}
    for _, f in ipairs(fallen) do gone[f] = true end
    local out = {}
    for _, list in ipairs({ run.party, run.bench }) do
        for i = #list, 1, -1 do
            if gone[list[i]] then
                out[#out + 1] = list[i]
                run.lost[#run.lost + 1] = table.remove(list, i)
            end
        end
    end
    while #run.party < RogueRun.PARTY_MAX and #run.bench > 0 do
        run.party[#run.party + 1] = table.remove(run.bench, 1)
    end
    return out
end

-- ---------------------------------------------------------------------------
-- Dealing doors
-- ---------------------------------------------------------------------------

-- Deal the doors for the next room: the boss alone when the floor is done, else CHOICES doors. At most
-- one of them is not a fight, and the last room before the boss always offers the rest. Stamped on
-- run.choices.
function RogueRun.rollChoices(run)
    if RogueRun.bossNext(run) then
        run.choices = { RogueRun.bossChoice(run) }
        return run.choices
    end
    local depth = RogueRun.depthOf(run)
    local list, ctx = RogueRun.candidates(run, depth)
    local rng = rngFor(run)
    local special
    if RogueRun.offersRest(run, (rng(1000) - 1) / 1000) then
        special = RogueRun.restChoice()
    elseif run.room >= 1 and (rng(1000) - 1) / 1000 < RogueRun.STOP_CHANCE then
        local pool = stopPool(run)
        local s = #pool > 0 and pick(rng, pool)
        if s then special = stopChoice(s.kind) end
    end
    local fights = special and (RogueRun.CHOICES - 1) or RogueRun.CHOICES
    local choices = {}
    while #choices < fights and #list > 0 do
        local e = pick(rng, list)
        if not e then break end
        local comp = rollComposition(e.def, ctx)
        if comp then
            choices[#choices + 1] = {
                id = e.id, kind = e.kind, name = e.name or e.id,
                depth = depth, rung = ctx.rung, composition = comp,
            }
        end
    end
    if special then choices[#choices + 1] = special end
    run.choices = choices
    return choices
end

-- WHAT A DOOR PROMISES, as the lines its face prints. One reader for the door and the spec alike.
function RogueRun.payout(choice)
    if choice.boss then return { "Pick 1 of 3 relics", "+1 level, full heal", "A stranger may join" } end
    if choice.kind == "elite" then return { "Pick 1 of 3 finds, a rank deeper", "A relic", "+1 level" } end
    if choice.kind == "combat" then return { "Pick 1 of 3 finds", "Gold" } end
    return {}
end

-- Raise every body to the level the next room is minted at. Returns Growth.resolve's records.
function RogueRun.levelParty(run, depth)
    local target = RogueRun.partyLevel(depth or RogueRun.depthOf(run), run.edge)
    local ups = {}
    for _, char in ipairs(RogueRun.company(run)) do
        local up = Growth.resolve(char, target)
        if up then ups[#ups + 1] = up end
    end
    return ups
end

-- Every body back to full health.
function RogueRun.healParty(run)
    for _, char in ipairs(RogueRun.company(run)) do
        local hp = char.stats and char.stats.health
        if type(hp) == "table" then hp.current = hp.max end
    end
end

-- ---------------------------------------------------------------------------
-- Taking a door
-- ---------------------------------------------------------------------------

-- A stop door was taken. Rest acts and spends the room; the others push their offer, and the room is
-- spent when that offer closes (RogueRun.leaveStop), so a quit mid-shop resumes in the shop.
function RogueRun.enterStop(run, choice, unlocked)
    local kind = choice.stop
    if kind == "rest" then return RogueRun.rest(run) end
    local Spoils = require("models.spoils")
    local depth = RogueRun.depthOf(run)
    if kind == "treasure" then
        run.gold = run.gold + RogueRun.TREASURE_GOLD * run.floor
        push(run, { type = "items", source = "treasure", ids = RogueRun.dealFinds(run, RogueRun.ITEM_PICK, findLevel(run, 2)) })
    elseif kind == "altar" then
        local ids = Relic.slate({ depth = depth, sin = RogueRun.floorOf(run).id, rng = function()
            return (rngFor(run, 13)(1000000) - 1) / 1000000 end }, 2)
        push(run, { type = "relics", source = "altar", ids = ids, toll = RogueRun.ALTAR_TOLL })
    elseif kind == "merchant" then
        local stock = {}
        local rid = Relic.slate({ depth = depth, rng = function()
            return (rngFor(run, 17)(1000000) - 1) / 1000000 end }, Relic.MERCHANT_SLATE)
        for _, id in ipairs(rid) do
            stock[#stock + 1] = { relic = id, price = Spoils.askingPrice(Relic.price(id, depth)) }
        end
        for _, id in ipairs(RogueRun.dealFinds(run, 3, findLevel(run, 1))) do
            stock[#stock + 1] = { item = id, price = RogueRun.itemPrice(id) }
        end
        push(run, { type = "merchant", stock = stock })
    elseif kind == "recruit" then
        push(run, { type = "recruit", ids = dealStrangers(run, 2) })
    end
    run.stopOpen = true
    return run
end

-- What the merchant asks for a find: its authored price where it has one, else by its rank.
function RogueRun.itemPrice(id)
    local def = Item.defs[id]
    if not def then return 0 end
    local Spoils = require("models.spoils")
    if def.price then return Spoils.askingPrice(def.price) end
    return Spoils.askingPrice(25 + 12 * (def.unlockLevel or 0))
end

-- Buy stock row `i` from the open merchant. An item goes to `target` (over `replace` when full). Returns
-- true on a sale.
function RogueRun.buy(run, i, target, replace)
    local offer = run.pending[1]
    if not (offer and offer.type == "merchant") then return false end
    local row = offer.stock[i]
    if not row or row.sold or run.gold < row.price then return false end
    if row.item then
        if not RogueRun.giveItem(run, target, row.item, replace) then return false end
    else
        Relic.grant(run.relics, row.relic)
    end
    run.gold = run.gold - row.price
    row.sold = true
    return true
end

-- Close a stop's offer and walk on.
function RogueRun.leaveStop(run)
    if run.pending[1] then RogueRun.closeOffer(run) end
end

-- The opts states/battle.lua takes for `choice`. `callbacks` carries onWin / onLoss.
function RogueRun.battleOpts(run, choice, callbacks)
    callbacks = callbacks or {}
    local floor = RogueRun.floorOf(run)
    RogueRun.levelParty(run, choice.depth)
    local opts = {
        biome = floor.biome,
        depth = choice.depth,
        prestige = run.floor,
        party = run.party,
        onWin = callbacks.onWin,
        onLoss = callbacks.onLoss,
        lossLabel = "Back to the Fire",
        resolveOpening = function(deployed, front) return RogueRun.opening(run, deployed, front) end,
    }
    if choice.boss then
        local composition = choice.composition
        opts.encounter = { kind = "objective", music = "music.boss" }
        opts.quest = { sin = floor.sin and floor.sin.id, map = { biome = floor.biome, objective = {
            name = choice.name,
            composition = function() return composition end,
            win = choice.win,
        } } }
    else
        opts.encounter = { kind = choice.kind, id = choice.id, composition = choice.composition }
        opts.rung = choice.rung
        opts.quest = { sin = floor.sin and floor.sin.id }
    end
    return opts
end

local function addInto(into, from)
    for k, v in pairs(from or {}) do into[k] = (into[k] or 0) + v end
    return into
end

-- WHAT THE COMPANY ARRIVES WEARING: the relics and the boons, as one bag in battle's relicBonus shape,
-- and the relics' traits and opening boons through the same dispatch the rift fires. Only battleStart
-- fires here -- a relic whose whole effect is between fights (a toll, a stop) does nothing in this mode.
function RogueRun.opening(run, deployed, front)
    local state = run.relics
    local boons = {}
    local ok, ctx = pcall(Relic.dispatch, "battleStart", {
        state = state, party = deployed, player = { roster = run.party, gold = run.gold },
        depth = run.floor, frontRow = function() return front or deployed end, notify = function() end,
    })
    if ok then boons = Relic.openingBoons(ctx) end
    return {
        openingBoons = boons,
        relicTraits = Relic.combatTraitsByChar(state, nil, run.party, front or deployed),
        relicBonus = {
            bonus = addInto(addInto({}, Relic.statBonus(state)), run.boons.bonus),
            maxBonus = addInto(addInto({}, Relic.maxBonus(state)), run.boons.maxBonus),
            resist = Relic.resistBonus(state),
            parts = Relic.bonusParts(state),
            rules = Relic.resolvedRules(state),
        },
    }
end

-- A room was won: pay it, step forward, and either deal the next doors or close the run. `spoils` is
-- what the battle rolled (gold, and the bodies' own drops, which lead the pick); `fallen` the bodies
-- that went down, who are lost.
function RogueRun.win(run, choice, spoils, fallen, unlocked)
    run.cleared = run.cleared + 1
    RogueRun.loseBodies(run, fallen)
    run.gold = run.gold + math.floor((spoils and spoils.gold) or 0)
    if choice and choice.boss then
        RogueRun.healParty(run)
        local ids = Relic.slate({ depth = choice.depth, sin = RogueRun.floorOf(run).id, rng = function()
            return (rngFor(run, 19)(1000000) - 1) / 1000000 end }, RogueRun.BOSS_RELICS)
        if #ids > 0 then push(run, { type = "relics", source = "boss", ids = ids }) end
        earnEdge(run)
        if RogueRun.companySize(run) < RogueRun.PARTY_MAX + RogueRun.BENCH_MAX then
            local who = dealStrangers(run, 2)
            if #who > 0 then push(run, { type = "recruit", ids = who }) end
        end
        local d = RogueRun.unlockAfterBoss(run, unlocked)
        if d then push(run, { type = "unlock", discipline = d.id, name = d.name, exemplar = d.exemplar }) end
        run.floor = run.floor + 1
        run.room = 0
        if run.floor > #run.floors then
            run.floor = #run.floors
            run.outcome = "won"
            run.choices = {}
            return run
        end
    else
        local elite = choice and choice.kind == "elite"
        local ids = RogueRun.dealFinds(run, RogueRun.ITEM_PICK, findLevel(run, elite and 3 or 0),
            spoils and spoils.loot)
        if #ids > 0 then push(run, { type = "items", source = elite and "elite" or "fight", ids = ids }) end
        if elite then
            local rid = Relic.roll(Relic.pool({ depth = choice.depth, sin = RogueRun.floorOf(run).id }),
                function() return (rngFor(run, 23)(1000000) - 1) / 1000000 end)
            if rid then push(run, { type = "relics", source = "elite", ids = { rid } }) end
            earnEdge(run)
        end
        run.room = run.room + 1
    end
    RogueRun.rollChoices(run)
    -- Raised as the doors are dealt, so the level the party shows is the level the doors quote.
    RogueRun.levelParty(run)
    return run
end

function RogueRun.lose(run)
    run.outcome = "lost"
    run.choices = {}
    run.pending = {}
    return run
end

-- ---------------------------------------------------------------------------
-- Save and resume
-- ---------------------------------------------------------------------------

-- A run as plain data. Bodies go through the campaign's own character snapshot (level, growth, grid,
-- placement) plus the pools' CURRENT values, which that snapshot leaves out because the campaign rests
-- a body to full on load.
local function snapBody(char)
    local Save = require("models.save")
    local s = Save.snapshotCharacter(char)
    s.pools = {}
    for _, pool in ipairs({ "health", "mana", "stamina" }) do
        local p = char.stats and char.stats[pool]
        if type(p) == "table" then s.pools[pool] = p.current end
    end
    return s
end

local function restoreBody(s)
    local Save = require("models.save")
    local char = Save.restoreCharacter(s)
    for pool, v in pairs(s.pools or {}) do
        local p = char.stats and char.stats[pool]
        if type(p) == "table" then p.current = math.min(v, p.max) end
    end
    return char
end

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

function RogueRun.snapshot(run)
    local s = {
        version = 1,
        floors = {}, floor = run.floor, room = run.room, cleared = run.cleared, seed = run.seed,
        rolls = run.rolls, gold = run.gold, edge = run.edge, stopOpen = run.stopOpen,
        relics = copy(run.relics), boons = copy(run.boons), pending = copy(run.pending),
        choices = copy(run.choices), party = {}, bench = {}, lost = {},
    }
    for i, f in ipairs(run.floors) do s.floors[i] = f.id end
    for i, c in ipairs(run.party) do s.party[i] = snapBody(c) end
    for i, c in ipairs(run.bench) do s.bench[i] = snapBody(c) end
    for i, c in ipairs(run.lost) do s.lost[i] = c.id end
    return s
end

-- The run back from RogueRun.snapshot, or nil when it does not fit this build (a circle renamed, a body
-- deleted).
function RogueRun.restore(s)
    if type(s) ~= "table" or s.version ~= 1 then return nil end
    local ok, run = pcall(function()
        local floors = {}
        for i, id in ipairs(s.floors) do
            floors[i] = (id == "crown") and RogueRun.crownFloor() or RogueRun.circleFloor(id)
            assert(floors[i], "unknown floor " .. tostring(id))
        end
        local run = {
            floors = floors, floor = s.floor, room = s.room, cleared = s.cleared, seed = s.seed,
            rolls = s.rolls, gold = s.gold, edge = s.edge, stopOpen = s.stopOpen,
            relics = s.relics or Relic.newState(), boons = s.boons, pending = s.pending or {},
            choices = s.choices or {}, party = {}, bench = {}, lost = {},
        }
        for i, b in ipairs(s.party) do run.party[i] = restoreBody(b) end
        for i, b in ipairs(s.bench or {}) do run.bench[i] = restoreBody(b) end
        for i, id in ipairs(s.lost or {}) do run.lost[i] = { id = id } end
        return run
    end)
    return ok and run or nil
end

return RogueRun
