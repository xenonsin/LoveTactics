-- THE RIFT, CONDENSED (2026-12-22, docs/rift.md): eight floors, each a short chain of ROOMS picked by
-- DOORS, Tiny Rogues style. After each room the company sees two or three doors, each naming the kind of
-- room behind it, and only ever one step ahead. Five rooms, then the floor's guardian; after the guardian
-- the stair, where the company descends or climbs out. Every run starts at floor 1.
--
-- WHAT IT IS BUILT FROM. The rooms are the quest map's node kinds (models/quest_run.lua): the fight and
-- elite rolls, the chest's loot, the merchant's shelf, the "?" scene. Only the screen that drew a whole
-- route is parked. Each floor is read through a QuestRun-shaped VIEW (Delve.view) at the old 15-floor
-- axis -- floor N stands at tier 2N, the general's floor of circle N, and the Crown at the bottom -- so the
-- danger curve, the drop band and the 0-15 item ladder are the parked rift's, squeezed onto eight floors
-- with no number re-cut (approved: ladder-15, danger-curve).
--
-- IT RIDES ON THE RIFT'S RUN CONTAINER (`player.descentRun`, opened by Descent.new), as a quest did, so
-- the bag, the gold view, the wipe and the save all work unchanged; the delve's own state is the plain
-- table `descentRun.delve`, which Descent.snapshot carries.
--
-- THE AUTHOR'S RULES, from the review (rift_r1, rift_r2):
--   * a set of doors always holds a fight, and about three of a floor's five rooms end up fights
--   * at most one Camp a floor; the mini boss is one more elite in its own floor's pool
--   * wounds, statuses and the bag carry room to room; a body that falls stays down until a Camp or the
--     stair (Delve.downed)
--   * the company can only climb out at the stair, so every run ends at a stair or in a wipe, and both
--     count as a trip (Gate.homecoming)
--   * relics: an elite pays one, a guardian's first fall offers a pick of three, the Merchant and the
--     Shrine deal them, and they end with the run
--
-- Pure model -- no love.graphics -- so tests/delve_spec.lua walks a run headless. states/delve.lua is
-- the screen.

local Combat = require("models.combat")
local Descent = require("models.descent")
local QuestRun = require("models.quest_run")
local RiftQuest = require("models.rift_quest")

local Delve = {}

-- The live mode. The Gate's stair opens a delve while this is true; false puts the overworld floors back.
Delve.ON = true

Delve.FLOORS = 8   -- seven circles and the Crown (the author's note on "fifteen floors": "8 floors")
-- Rooms before the guardian's. FIVE until 2026-12-28 (approved: rooms-per-floor), cut to three when the author
-- asked for shorter fights: a full clear was ~48 fights (six a floor), which at five to eight minutes a fight
-- is a four-to-six hour run -- longer than an uncondensed Wizardry, never mind a roguelike's. Three rooms and
-- the guardian is four fights a floor at most, ~32 a run, and about two a floor for a company that ducks
-- the optional doors. The doors, the kinds and the weights are unchanged; there are only fewer steps.
-- BACK TO FIVE (2026-12-29, the author: "the floors are too short ... not enough rooms to create a build").
-- Three rooms was an opening fight, ONE choice and the Camp -- one decision a floor, and about three
-- hauls to kit four bodies from. Five is the opening fight, three choices (each with its fight door) and
-- the Camp: up to five fights a floor with the guardian, ~15 pieces for a company that takes them. The
-- fights are shorter than when five was cut (the enemy plays at double speed, one-press holds).
Delve.ROOMS = 5

-- FLOOR ONE IS A WHOLE SPIRE ACT (2026-12-29, the author: "I'd like the same pacing when teaching the first
-- boss. 15 loot opportunities before going to the first boss"; a loot opportunity is a ROOM that pays).
-- Slay the Spire's first act is fifteen floors and then the boss, and its fifteen card rewards are where a
-- deck stops being the starter. So floor one is fifteen rooms that each stand a fight door -- the opening
-- fight and fourteen mixed sets -- then the lone Camp, then Gula: 16 rooms before the guardian. The deeper
-- floors keep Delve.ROOMS. Read through Delve.roomsOf; nothing else counts steps.
Delve.FLOOR_ROOMS = { [1] = 16 }

-- FLOOR ONE'S ACT, FILLED IN (2026-12-29, round wiz_r4, approved as written):
--   CLIMB     its rooms reach deeper as the act goes on, as Spire's rewards do: rooms 1-5 draw ranks 0-1,
--             6-10 up to 2, 11-15 (and Gula) up to 3 -- `every` rooms raise the top rung one, at most `max`.
--   MID_CAMP  a second Camp may be dealt among the mixed doors from this room on, once (fifteen fights on
--             one heal was harsher than Spire's act, which deals rest sites from about floor 6).
--   CHEST_ROOM this room is always a Chest door beside the fight, as Spire's treasure row is.
Delve.CLIMB = { [1] = { every = 5, max = 2 } }
Delve.MID_CAMP = { [1] = 7 }
Delve.CHEST_ROOM = { [1] = 9 }
-- THE ENGINE MOMENTS (round wiz_r5): where models/engine_offer.lua deals every body a pick of three engine
-- pieces -- the first elite beaten, the chest row's Chest, and the guardian. Floor one only.
Delve.ENGINE_MOMENTS = { [1] = { elite = true, chest = true, boss = true } }

-- WHAT A WON FIGHT PAYS: A GUARANTEED HAUL (2026-12-28, the author's pick). About one piece per body that
-- stood against the company -- every one drawn from those bodies' own lists and kits at the floor's rank,
-- so the bestiary still decides what drops -- and the choice is who wears it, at the loadout. The old roll
-- (a 55% chance of one piece and 18% of a second) left fights optional: a company could dodge every one and
-- lose nothing it could count on. An elite pays one more (and still its relic); the guardian pays the most.
-- { min, max, plus }: the enemy count clamped to min..max, then plus. Spoils.haulCount reads it.
Delve.HAUL = {
    fight = { min = 2, max = 4 },
    elite = { min = 2, max = 4, plus = 1 },
    boss = { min = 4, max = 5 },
}

-- WHICH RANKS A FLOOR'S HAUL DRAWS (2026-12-28, the author: "drop 0 and 1, adjust the tiers to match"). Two
-- rungs a floor, on the 0-15 ladder the old fifteen floors rode: floor one 0-1, floor two 2-3 ... the Crown
-- 14-15. An elite reaches one rung deeper (Spoils.haulBand). It replaces the floor-level ramp for hauls,
-- which gave floor one rung 0 alone -- ten pieces across a four-class party -- and let floor two reach back
-- to it.
-- `step` (0-based, optional) is the room on the floor: a floor with a CLIMB raises its top rung as it goes.
function Delve.haulRanks(floor, step)
    local cap = require("models.class").CLASS_LEVEL_CAP
    floor = math.max(1, math.min(Delve.FLOORS, floor or 1))
    local lo = math.min(cap, (floor - 1) * 2)
    local hi = lo + 1
    local climb = Delve.CLIMB[floor]
    if climb and step then hi = hi + math.min(climb.max, math.floor(math.max(0, step) / climb.every)) end
    return lo, math.min(cap, hi)
end

-- The haul spec for a room on `floor` (at `step`): Delve.HAUL's count with the floor's ranks stamped on.
function Delve.haulSpec(kind, floor, step)
    local base = (kind == "boss") and Delve.HAUL.boss or (kind == "elite") and Delve.HAUL.elite or Delve.HAUL.fight
    if not base then return nil end
    local spec = {}
    for k, v in pairs(base) do spec[k] = v end
    spec.lo, spec.hi = Delve.haulRanks(floor, step)
    return spec
end

-- How many doors a step offers, and how likely each kind is behind a door that is not the guaranteed
-- fight. Fights lead so that, with the guaranteed door, about three rooms in five are fights (two of three).
Delve.DOORS_MIN, Delve.DOORS_MAX = 2, 3
Delve.KIND_WEIGHTS = {
    { "fight", 34 }, { "elite", 14 }, { "event", 14 }, { "treasure", 12 },
    { "merchant", 9 }, { "shrine", 8 }, { "rest", 9 },
}
Delve.LABEL = {
    fight = "Fight", elite = "Elite", event = "?", treasure = "Chest", merchant = "Merchant",
    shrine = "Shrine", rest = "Camp", boss = "Guardian", companion = "Stranger",
}

-- A chest is not always a chest. Shares out of 100. The author set them on 2026-12-22 (review round 3):
-- 15% a mimic, and trapped chests PARKED -- TRAPPED_CHANCE 0 deals none, and the trapped branch below
-- stays wired so a non-zero share brings them back (Descent.TRAPPED_CHEST_CHANCE was the old figure, 33).
Delve.TRAPPED_CHANCE = 0
Delve.MIMIC_CHANCE = 15
-- A trapped lid bites every body in the company for this share of its maximum health (parked with it).
Delve.TRAP_SHARE = 0.15

-- How often an elite door on a circle floor turns out to be that circle's mini boss, the guardian of its
-- first floor in the fifteen-floor rift (the author: "the mini boss could just be another random elite
-- fight"). Once a floor per run. 20 is the author's figure (review round 3; it shipped at 35).
Delve.MINIBOSS_CHANCE = 20

-- ---------------------------------------------------------------------------
-- The floor axis
-- ---------------------------------------------------------------------------

-- WHO STANDS ON A FLOOR: the old fifteen-floor tier of circle N's general, and the Crown's. The guardian,
-- the circle (its sin, biome and name) and the mini boss are read here.
function Delve.bossTierOf(floor)
    floor = math.max(1, math.min(Delve.FLOORS, floor or 1))
    if floor >= Delve.FLOORS then return Descent.FLOORS end
    return math.min(Descent.CIRCLE_FLOORS, floor * Descent.FLOORS_PER_CIRCLE)
end

-- HOW HARD A FLOOR IS: the old tier its danger, drop band and encounter rung are read at. The general's
-- tier, except floor one, which reads at the old tier 1 (the author, 2026-12-27, after tools/delve_sim.lua
-- measured tier 2 there: level-7 bodies against the level-2 company Act 0 hands over, and no company in 60
-- runs beat the floor). Its guardian is still the circle's general (Delve.bossTierOf), fought at tier 1.
Delve.FIRST_FLOOR_TIER = 1

-- HOW MANY STAND BESIDE FLOOR ONE'S GENERAL (2026-12-28, the author: "shrink Gula's guard"). Her stair sized
-- itself off the worth target like every other, which seated four bodies, and tools/delve_sim.lua measured no
-- company of 60 beating her: they reached her at 13-64% health and lost even from 99%. The guard is capped
-- at two (her lieutenant's own stock and one more); she herself is unchanged, and so is every other floor.
Delve.FIRST_FLOOR_GUARD = 2
function Delve.tierOf(floor)
    floor = math.max(1, math.min(Delve.FLOORS, floor or 1))
    if floor == 1 then return Delve.FIRST_FLOOR_TIER end
    return Delve.bossTierOf(floor)
end

function Delve.isCrown(floor) return (floor or 1) >= Delve.FLOORS end

-- ...and back: the delve floor a tier on the old axis falls on (0 for none). The depth record is kept
-- on the old axis (Descent.reached), so the city's plate reads it through this.
function Delve.floorOfTier(tier)
    tier = tier or 0
    if tier <= 0 then return 0 end
    if tier >= Descent.FLOORS then return Delve.FLOORS end
    return math.min(Delve.FLOORS - 1, math.ceil(tier / Descent.FLOORS_PER_CIRCLE))
end

local function hash(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 2147483647 end
    return h
end

local function rngFor(run, salt)
    return Combat.newRandom(((run.seed or 1) % 1000003) * 7919 + hash(salt))
end

-- THE FLOOR AS A QUEST RUN: the table every QuestRun content function reads (tier, seed, posting).
-- Built fresh each call; it holds nothing the delve does not.
function Delve.view(run, opts)
    local sc = run.script
    if sc then
        -- ACT 0's floor reads as the quest map's prologue posting did: tier 1, its own biome and name, and
        -- the Champion as an authored objective (QuestRun.objective reads `posting.objective`).
        local tier = sc.tier or 1
        return { posting = { id = "prologue_doors", tier = tier, name = sc.name, biome = sc.biome,
            objective = sc.objective, prologue = true }, tier = tier, seed = run.seed or 1 }
    end
    local tier = Delve.tierOf(run.floor)
    local bossTier = Delve.bossTierOf(run.floor)
    -- A FREE-ROAM FLOOR (models/field_run.lua) is one of the old rift's fifteen, so it reads at its own
    -- tier: a circle's first floor fields the lieutenant, its second the general, the fifteenth the Crown.
    local F = run.fieldFloor
    if F then
        tier, bossTier = F, F
        local posting = { id = "field_" .. F, tier = F, bossTier = F, quest = opts and opts.quest or nil,
            guardCap = F == 1 and Delve.FIRST_FLOOR_GUARD or nil }
        local sin = Descent.sinAt({ floor = F, seed = run.seed, shuffled = false }, F)
        posting.name = sin and (sin.name or sin.id) or "The Hollow Crown"
        local visit = run.field and run.field.visit or 0
        return { posting = posting, tier = F, seed = (run.seed or 1) + F * 104729 + visit * 7907 }
    end
    -- `tier` is how hard the floor is; `bossTier` is whose it is (QuestRun reads the circle, the guardian
    -- and the biome off it), so floor one keeps its general while reading at the old tier 1.
    local posting = { id = "delve_" .. (run.floor or 1), tier = tier, bossTier = bossTier,
        quest = opts and opts.quest or nil,
        guardCap = (run.floor or 1) == 1 and Delve.FIRST_FLOOR_GUARD or nil }
    local sin = Descent.sinAt({ floor = bossTier, seed = run.seed, shuffled = false }, bossTier)
    posting.name = sin and (sin.name or sin.id) or "The Hollow Crown"
    return { posting = posting, tier = tier, seed = (run.seed or 1) + (run.floor or 1) * 104729 }
end

function Delve.sin(run) return QuestRun.sin(Delve.view(run)) end

-- ---------------------------------------------------------------------------
-- Opening a run
-- ---------------------------------------------------------------------------

function Delve.newState(seed)
    return {
        floor = 1,
        step = 0,          -- rooms cleared on this floor; the guardian's room is step ROOMS + 1
        seed = seed or 1,
        doors = nil,       -- the doors on offer now (nodes), dealt on first ask
        room = nil,        -- the room the company stands in, while something in it is still open
        atStair = false,   -- the guardian is down and the stair is up
        campUsed = {},     -- floor (as a string) -> true
        miniMet = {},      -- floor (as a string) -> true: the mini boss has stood behind a door
        downed = {},       -- char id -> true: fell this floor and is out until a Camp or the stair
        levelUps = {},     -- names levelled this floor, for the stair's readout
        companion = nil,   -- { quest, floor } -- the stranger this run deals, if any
    }
end

-- The companions' quests in the order the story deals them (data/story_spine.lua's order).
Delve.COMPANION_QUESTS = {
    "quest_arcanum_slot_01", "quest_undercroft_slot_01", "quest_alchemist_slot_01",
    "quest_colosseum_slot_01", "quest_hunters_lodge_slot_01",
}

local function hasOnRoster(player, charId)
    for _, c in ipairs((player and player.roster) or {}) do
        if c.id == charId then return true end
    end
    return false
end

-- WHO THIS RUN DEALS (approved: companions-floors). The first companion not yet recruited: Gyeom on
-- floor 1, the second on floor 2, and the rest on a seeded floor of the circles below, at the parked
-- rift's chance.
function Delve.dealCompanion(player, state)
    local Quest = require("models.quest")
    local recruited = 0
    for _, qid in ipairs(Delve.COMPANION_QUESTS) do
        local q = Quest.defs[qid]
        if q and q.rewardCharacter and hasOnRoster(player, q.rewardCharacter) then recruited = recruited + 1 end
    end
    for _, qid in ipairs(Delve.COMPANION_QUESTS) do
        local q = Quest.defs[qid]
        if q and q.rewardCharacter and not hasOnRoster(player, q.rewardCharacter) then
            local floor
            if qid == Delve.COMPANION_QUESTS[1] then floor = 1
            elseif recruited <= 1 then floor = 2
            else
                local rng = rngFor(state, "companion")
                if rng(100) > Descent.COMPANION_CHANCE then return nil end
                floor = 1 + rng(Delve.FLOORS - 2) -- 2..7
            end
            return { quest = qid, floor = floor }
        end
    end
    return nil
end

-- Open a delve: the rift's run container, the bag emptied onto the shelf, the company photographed as it
-- walks in (the wipe's diff), and the delve's own state on it. Returns the run container.
function Delve.begin(player, seed, party)
    local Player = require("models.player")
    local Save = require("models.save")
    seed = seed or 1
    local d = Descent.new(player, seed)
    d.floor = Delve.tierOf(1)
    d.delve = Delve.newState(seed)
    d.delve.companion = Delve.dealCompanion(player, d.delve)
    -- The postings taken at the Gate's board ride on the run (models/rift_quest.lua).
    RiftQuest.carry(player, d.delve)
    if party then d.party = party end
    Player.unpack(player)
    player.activeRun = nil
    player.questRun = nil
    player.descentRun = nil
    d.entry = Save.snapshot(player)
    player.descentRun = d
    player.runsStarted = (player.runsStarted or 0) + 1
    Descent.reached(player, Delve.tierOf(1))
    return d
end

-- The delve under way on `player`, or nil.
function Delve.current(player)
    local d = player and player.descentRun
    return d and d.delve or nil, d
end

-- ---------------------------------------------------------------------------
-- Doors
-- ---------------------------------------------------------------------------

local function key(n) return tostring(n or 1) end

-- `eliteWeight` multiplies the Elite door's weight (a rift quest's burden: "elites come up twice as often").
local function pickKind(rng, banned, eliteWeight)
    local function w(kw)
        if kw[1] == "elite" then return math.floor(kw[2] * (eliteWeight or 1) + 0.5) end
        return kw[2]
    end
    local total = 0
    for _, kw in ipairs(Delve.KIND_WEIGHTS) do
        if not banned[kw[1]] then total = total + w(kw) end
    end
    if total <= 0 then return "fight" end
    local roll = rng(total)
    for _, kw in ipairs(Delve.KIND_WEIGHTS) do
        if not banned[kw[1]] then
            roll = roll - w(kw)
            if roll <= 0 then return kw[1] end
        end
    end
    return "fight"
end

-- The step (0-based) whose one door is the Stranger's, on the floor the companion is dealt to.
Delve.COMPANION_STEP = 1

-- How many rooms stand before this floor's guardian: the floor's own count (Delve.FLOOR_ROOMS, floor one's
-- sixteen) or Delve.ROOMS, or an authored floor's own count.
function Delve.roomsOf(run)
    local sc = run and run.script
    if sc then return 1 + #(sc.queue or {}) + #(sc.after or {}) end
    return (run and Delve.FLOOR_ROOMS[run.floor]) or Delve.ROOMS
end

-- The guardian's room is the step after the last room.
function Delve.atGuardian(run) return (run.step or 0) >= Delve.roomsOf(run) end

-- A FLOOR IS PACED LIKE A SLAY THE SPIRE ACT (2026-12-28, the author: "Merchant should never be the first you
-- see. Copy slay the spire progression. Start with fights"). Spire's act opens on monsters only, mixes
-- elites, events, shops and treasure in the middle, and stands a row of rest sites before the boss. On a
-- five-room floor (open, three mixed, rest):
--   "open"  the first room: ONE door, a fight. Nothing to buy or rest from before the company has fought.
--   "mix"   the rooms between: a fight door beside the dealt kinds -- elite, "?", chest, Merchant, shrine --
--           but never a Camp, which is saved for the end.
--   "rest"  the room before the guardian: the floor's Camp ALONE, as Spire's row of rest sites is (the
--           author: "Put a camp solo room before the boss"). A `noCamp` burden deals it as a mixed set.
function Delve.phaseOf(run)
    local step = run and run.step or 0
    if step == 0 then return "open" end
    if step >= Delve.roomsOf(run) - 1 then return "rest" end
    return "mix"
end

-- DEAL THE DOORS for the next step, once, and pin them. Rules (approved: doors, fight-door, kind-camp):
-- the first door is always a fight; no kind shows twice in one set; a Camp only while this floor's is
-- unspent, and only before the guardian; the opening room is a fight alone (Delve.phaseOf); the guardian's
-- step is one door, and so is the Stranger's.
function Delve.doors(run)
    if run.atStair then return {} end
    if run.doors then return run.doors end
    local doors = {}
    local prefix = ("f%dr%d"):format(run.floor, run.step + 1)
    if Delve.atGuardian(run) then
        doors[1] = { id = prefix .. "boss", kind = "boss" }
        run.doors = doors
        return doors
    end
    if run.script then
        run.doors = Delve.authoredDoors(run)
        return run.doors
    end
    -- THE STRANGER'S DOOR: the run's companion stands alone behind the second step of the floor it is
    -- dealt to -- floor one included, so Gyeom is met after the first room, not in it -- and nothing else
    -- is offered beside it (the author, review round 3: "upon meeting a companion no other choices is
    -- presented to you"). The companion's room is a fight, so "a fight behind one door" still holds.
    local c = run.companion
    if c and not c.met and c.floor == run.floor and run.step == Delve.COMPANION_STEP then
        doors[1] = { id = prefix .. "d1", kind = "companion", quest = c.quest }
        run.doors = doors
        return doors
    end
    local rng = rngFor(run, prefix)
    local mods = RiftQuest.mods(run)
    local phase = Delve.phaseOf(run)
    local n = Delve.DOORS_MIN + rng(Delve.DOORS_MAX - Delve.DOORS_MIN + 1) - 1
    if phase == "open" then n = 1 end
    local banned = { fight = true }
    local campOpen = not (run.campUsed[key(run.floor)] or mods.noCamp)
    -- The Camp is the room before the guardian (Spire's rest row); the middle deals one only where the floor
    -- has a MID_CAMP, from that room on, once.
    local midAt = Delve.MID_CAMP[run.floor]
    local midOpen = phase == "mix" and midAt and run.step + 1 >= midAt and not mods.noCamp
        and not (run.midCampUsed and run.midCampUsed[key(run.floor)])
    if not (midOpen or (campOpen and phase == "rest")) then banned.rest = true end
    -- THE CAMP STANDS ALONE BEFORE THE GUARDIAN (the author, 2026-12-28: "Put a camp solo room before the
    -- boss"). Only a quest burden that shuts the camps (`noCamp`) deals this room as a mixed set instead.
    -- A carried quest's marked fight still stands beside it, since that door never shuts until taken.
    if phase == "rest" and campOpen then
        doors[1] = { id = prefix .. "d1", kind = "rest" }
        for _, q in ipairs(RiftQuest.errandsOn(run)) do doors[#doors + 1] = RiftQuest.errandNode(run, q) end
        run.doors = doors
        return doors
    end
    doors[1] = { id = prefix .. "d1", kind = "fight" }
    -- THE CHEST ROW (Delve.CHEST_ROOM): a Chest beside the fight, and nothing else dealt.
    if phase == "mix" and Delve.CHEST_ROOM[run.floor] == run.step + 1 then
        doors[2] = { id = prefix .. "d2", kind = "treasure", row = true }
        n = 2
    end
    for i = #doors + 1, n do
        local kind = pickKind(rng, banned, mods.eliteWeight)
        banned[kind] = true
        doors[i] = { id = prefix .. "d" .. i, kind = kind }
    end
    -- A RIFT QUEST'S BOON: a Merchant door on every floor. It stands in the first set dealt on the floor
    -- that has none, taking the last non-fight door's place (or a door of its own on a two-door set) --
    -- never in the opening room, which is a fight alone.
    run.merchantDealt = run.merchantDealt or {}
    if mods.merchantDoor and phase ~= "open" and not run.merchantDealt[key(run.floor)] then
        local has = false
        for _, d in ipairs(doors) do if d.kind == "merchant" then has = true end end
        if not has then
            if #doors < Delve.DOORS_MAX then doors[#doors + 1] = { id = prefix .. "d" .. (#doors + 1), kind = "merchant" }
            else doors[#doors].kind = "merchant" end
        end
    end
    for _, d in ipairs(doors) do
        if d.kind == "merchant" then run.merchantDealt[key(run.floor)] = true end
    end
    -- Shuffle so the guaranteed fight is not always the left door.
    for i = #doors, 2, -1 do
        local j = rng(i)
        doors[i], doors[j] = doors[j], doors[i]
    end
    -- THE ERRAND DOORS (models/rift_quest.lua; approved e-door): a carried "marked fight" on this floor
    -- stands beside the dealt doors at every step until it is taken, and fills one of the floor's rooms.
    -- Last in the row, after the shuffle, so it keeps its place step to step.
    for _, q in ipairs(RiftQuest.errandsOn(run)) do
        doors[#doors + 1] = RiftQuest.errandNode(run, q)
    end
    run.doors = doors
    return doors
end

-- Go through door `i`. Returns the room's node, or nil. The doors are spent; the room becomes `run.room`.
function Delve.enter(run, i)
    local doors = Delve.doors(run)
    local node = doors[i]
    if not node then return nil end
    run.doors = nil
    run.room = node
    -- AN AUTHORED FLOOR KEEPS THE DOOR NOT TAKEN: it waits in the next room (Delve.authoredDoors).
    if run.script then
        local other
        for j, n in ipairs(doors) do
            if n.fromQueue then run.nextNew = math.max(run.nextNew, n.fromQueue + 1) end
            if n.fromAfter then run.afterAt = math.max(run.afterAt, n.fromAfter + 1) end
            if j ~= i then other = n end
        end
        if other then other.waited = true end
        run.waiting = other
    end
    if node.kind == "rest" then
        -- The mid-floor Camp (Delve.MID_CAMP) spends its own mark, so the Camp before the guardian still stands.
        if not run.script and Delve.phaseOf(run) == "mix" then
            run.midCampUsed = run.midCampUsed or {}
            run.midCampUsed[key(run.floor)] = true
        else
            run.campUsed[key(run.floor)] = true
        end
        -- A rift quest's boon: Camps heal fully (the screen reads `node.full`, as Act 0's camp does).
        if RiftQuest.mods(run).campFull then node.full = true end
    end
    if node.kind == "companion" and run.companion then run.companion.met = true end
    if not run.script then RiftQuest.noteDealt(run, doors, i) end
    return node
end

-- The room is done: the step counts and the next doors are dealt on the next ask. A room left open
-- (a chest not emptied, a merchant walked away from) stays `run.room` until the next door is taken.
function Delve.clearRoom(run)
    run.step = (run.step or 0) + 1
    run.doors = nil
end

-- ---------------------------------------------------------------------------
-- An authored floor (Act 0)
-- ---------------------------------------------------------------------------

-- ACT 0'S FLOOR ONE (docs/rift.md, "Act 0"; the author's review, prologue_doors_r2, 2026-12-22). The same
-- door screen, with the doors written rather than dealt, and one rule a rift floor does not have: A DOOR
-- YOU SKIP WAITS. It comes back in the next room beside the next new door, so every route opens every
-- room and gets every item -- the author's "make sure the player can't miss items" -- and what the doors
-- decide is the ORDER. The script:
--
--   { name, tier, biome, objective,     -- the floor as the prologue posting was (Delve.view)
--     first = spec,                     -- room 1, alone
--     queue = { spec, ... },            -- the new doors, two in room 2 and one a room after
--     after = { spec, ... } }           -- lone rooms once the queue and the waiting door are spent
--
-- A spec is { id, kind = "treasure" | "fight" | "event" | "rest", loot, encounter, opening, conversation,
-- full }. It is held on the run and never saved: a quit mid-floor replays the leg from its top, as the
-- line it replaced did.
function Delve.authored(script, seed)
    local s = Delve.newState(seed or 1)
    s.script = script
    s.nextNew = 1      -- the next spec in script.queue to put behind a door
    s.afterAt = 1      -- the next spec in script.after
    s.waiting = nil    -- the node behind the door not taken last room
    return s
end

-- A spec made into a node the rest of the screen reads like a dealt one: a chest's exact loot, a "?"
-- already settled on its scene, a fight pinned (QuestRun.pinFight) with its piece and its opening.
function Delve.authoredNode(spec)
    local node = { id = spec.id, kind = spec.kind, full = spec.full }
    if spec.kind == "treasure" then
        node.loot = {}
        for i, id in ipairs(spec.loot or {}) do node.loot[i] = id end
        node.chest = "plain"
    elseif spec.kind == "event" then
        node.as = "scene"
        node.event = { conversation = spec.conversation }
    elseif spec.kind == "fight" then
        QuestRun.pinFight(node, spec.encounter, { loot = spec.loot, opening = spec.opening })
    end
    return node
end

-- The doors of the room ahead, dealt in order: room 1 alone, then the waiting door (if any) and new doors
-- from the queue up to two, then the lone `after` rooms.
function Delve.authoredDoors(run)
    local sc = run.script
    local doors = {}
    if (run.step or 0) == 0 then
        doors[1] = Delve.authoredNode(sc.first)
        return doors
    end
    -- DEALING MOVES NOTHING: the run's place in the script advances only when a door is TAKEN
    -- (Delve.enter). A deal that is thrown away -- clearRoom drops the pinned doors, and anything may ask
    -- for them while a fight is still on -- would otherwise skip a queued room, and its item, for good.
    if run.waiting then doors[1] = run.waiting end
    local queue = sc.queue or {}
    local at = run.nextNew
    while #doors < 2 and at <= #queue do
        local node = Delve.authoredNode(queue[at])
        node.fromQueue = at
        doors[#doors + 1] = node
        at = at + 1
    end
    if #doors == 0 and (sc.after or {})[run.afterAt] then
        local node = Delve.authoredNode(sc.after[run.afterAt])
        node.fromAfter = run.afterAt
        doors[1] = node
    end
    return doors
end

-- ---------------------------------------------------------------------------
-- What stands behind a door
-- ---------------------------------------------------------------------------

-- The chest's nature, rolled once and pinned: "plain", "trapped" or "mimic".
function Delve.chestKind(run, node)
    if node.chest then return node.chest end
    -- The chest row's Chest is a promise (it holds the engine pick), so it never has teeth.
    if node.row then node.chest = "plain" return node.chest end
    local rng = rngFor(run, node.id .. "chest")
    local roll = rng(100)
    if roll <= Delve.MIMIC_CHANCE then node.chest = "mimic"
    elseif roll <= Delve.MIMIC_CHANCE + Delve.TRAPPED_CHANCE then node.chest = "trapped"
    else node.chest = "plain" end
    return node.chest
end

-- Which shrine: the Altar (a relic you do not see first, for gold) or the Weeping Stone (a rare relic
-- for a cut to every maximum health, until the run ends).
function Delve.shrineKind(run, node)
    if node.shrine then return node.shrine end
    node.shrine = (rngFor(run, node.id .. "shrine")(2) == 1) and "altar" or "stone"
    return node.shrine
end

function Delve.altarPrice(run)
    return math.floor((20 + Delve.tierOf(run.floor) * 8) * RiftQuest.mods(run).shrineCost + 0.5)
end

-- The Weeping Stone's cut, as a share of every maximum health: a rift quest's shrine boon halves it too.
-- Pass it to Relic.stoneToll(roster, share).
function Delve.stoneShare(run)
    local Relic = require("models.relic")
    return Relic.STONE_SHARE * RiftQuest.mods(run).shrineCost
end

-- The mini boss: the guardian of the circle's first floor in the fifteen-floor rift, sized to stand
-- against the floor the way an elite does.
local function miniBoss(run)
    if Delve.isCrown(run.floor) then return nil end
    local sin = Delve.sin(run)
    if not sin then return nil end
    local tier = Delve.tierOf(run.floor)
    local target = Descent.stairTarget(tier - 1)
    local n = 1
    while n < Descent.GUARD_MAX and Descent.guardWorthOf(sin, false, tier, n) < target do n = n + 1 end
    local comp = Descent.guardList(sin, false, tier, n)
    if not comp or #comp == 0 then return nil end
    return { id = "delve_miniboss_" .. sin.id, kind = "elite",
        name = Descent.guardianName(sin, false) or sin.name, composition = comp, miniboss = true }
end

-- What stands behind a fight or elite door, rolled once and pinned (the preview, the fight and a resume
-- agree). An elite door on a circle floor may be the mini boss, once per floor.
function Delve.encounterFor(run, node)
    if node.enc then return node.enc end
    if node.kind == "elite" and not run.miniMet[key(run.floor)] then
        if rngFor(run, node.id .. "mini")(100) <= Delve.MINIBOSS_CHANCE then
            local mb = miniBoss(run)
            if mb then
                run.miniMet[key(run.floor)] = true
                node.enc = mb
                return mb
            end
        end
    end
    local enc = QuestRun.encounterFor(Delve.view(run), node)
    if enc and not enc.questDressed then
        enc.questDressed = true
        -- THE ERRAND'S SHAPE: the marked fight wins on its rolled objective when the roster can carry it
        -- (models/dressing.lua), and on kill-all otherwise.
        local shape = node.objective
        if node.riftQuest and shape and shape ~= "killall" then
            local Dressing = require("models.dressing")
            if Dressing.compatible(shape, enc.composition) then enc.dressing = { objective = shape } end
        end
        -- A RIFT QUEST'S BURDEN: an ordinary fight fields more bodies -- copies of the bodies already
        -- standing there, so the fight keeps its own cast.
        local extra = RiftQuest.mods(run).extraBody
        if extra > 0 and node.kind == "fight" and enc.composition and #enc.composition > 0 then
            local comp = {}
            for i, id in ipairs(enc.composition) do comp[i] = id end
            local rng = rngFor(run, node.id .. "crowd")
            for _ = 1, extra do comp[#comp + 1] = enc.composition[rng(#enc.composition)] end
            enc.composition = comp
        end
    end
    return enc
end

-- What a door says before it is opened: its kind, and for a fight who stands there and how many.
function Delve.describe(run, node)
    local label = Delve.LABEL[node.kind] or node.kind
    if node.kind == "fight" or node.kind == "elite" then
        local enc = Delve.encounterFor(run, node)
        if enc then
            return label, ("%s, %d foe%s"):format(enc.name or "A fight", #(enc.composition or {}),
                #(enc.composition or {}) == 1 and "" or "s")
        end
    elseif node.kind == "boss" then
        return label, Delve.guardian(run).name
    elseif node.kind == "companion" then
        local q = require("models.quest").defs[node.quest or ""]
        return label, q and q.name or "Someone needs help"
    elseif node.kind == "event" then
        return label, "Anything"
    end
    return label, nil
end

-- The floor's guardian: the circle's general, or the Crown's court at the bottom.
function Delve.guardian(run)
    return QuestRun.boss(Delve.view(run))
end

-- ---------------------------------------------------------------------------
-- The company
-- ---------------------------------------------------------------------------

-- WHO FIGHTS: the four who walked down, less anybody down since the last Camp or stair.
function Delve.party(run, player)
    local d = player and player.descentRun
    local all = Descent.party(d, player)
    local out = {}
    for _, char in ipairs(all) do
        if not (run.downed and char.id and run.downed[char.id]) then out[#out + 1] = char end
    end
    return out
end

-- The fallen of a won fight stay down (approved: carry-rooms).
function Delve.markDowned(run, fallen)
    run.downed = run.downed or {}
    for _, char in ipairs(fallen or {}) do
        if char.id then run.downed[char.id] = true end
    end
end

-- A Camp or the stair stands them back up.
function Delve.standUp(run) run.downed = {} end

-- THE OPENING EVERY ROOM FIGHT IS HANDED (the parked rift's resolveOpening, without a board): the run's
-- relics as traits, a flat-stat bag and their battleStart boons, and every injured body's statuses.
function Delve.opening(player, d)
    local Relic = require("models.relic")
    local Injury = require("models.injury")
    return function(deployed, front)
        local state = Relic.stateOf(d)
        local frontRow = function() return front or deployed end
        local ctx = Relic.dispatch("battleStart", {
            player = player, party = player and player.roster, state = state,
            depth = d and d.floor, notify = function() end, frontRow = frontRow,
        })
        local boons = Relic.openingBoons(ctx)
        for _, char in ipairs((player and player.roster) or {}) do
            for _, effect in ipairs(Injury.combatEffects(player, char.id, char)) do
                boons[#boons + 1] = { char = char, id = effect.id, opts = effect.opts }
            end
        end
        return {
            openingBoons = boons,
            relicTraits = Relic.combatTraitsByChar(state, player, player and player.roster, front or deployed),
            relicBonus = {
                bonus = Relic.statBonus(state),
                maxBonus = Relic.maxBonus(state),
                resist = Relic.resistBonus(state),
                parts = Relic.bonusParts(state),
                rules = Relic.resolvedRules(state),
            },
        }
    end
end

-- The opts states/battle.lua takes for the fight behind `node`. Enemies stand at the floor's danger on
-- the old curve (approved: danger-curve), not at the company's level, which retired with the board.
function Delve.battleOpts(run, node, player, cb)
    -- Act 0's fights stand as the quest map's prologue stood them (QuestRun.battleOpts whole); the
    -- prologue then dresses them (states/prologue.lua's runDoors).
    if run.script then return QuestRun.battleOpts(Delve.view(run), node, player, cb) end
    local view
    local shim = node
    if node.kind == "companion" then
        view = Delve.view(run, { quest = node.quest })
        shim = { kind = "boss", id = node.id }
    else
        view = Delve.view(run)
        if node.kind == "fight" or node.kind == "elite" or (node.kind == "event") then
            local enc = (node.kind == "event") and QuestRun.encounterFor(view, node) or Delve.encounterFor(run, node)
            if not enc then return nil end
            node.enc = enc
        end
    end
    local opts = QuestRun.battleOpts(view, shim, player, cb)
    if not opts then return nil end
    local ctx = QuestRun.ctx(view)
    opts.enemyLevel = ctx.quest.dangerLevel
    opts.spawnFloor = nil
    opts.party = Delve.party(run, player)
    opts.resolveOpening = Delve.opening(player, player and player.descentRun)
    opts.lossLabel = "Wake in the City"
    if node.enc and node.enc.carried then opts.encounter.carried = node.enc.carried end
    if node.enc and node.enc.trophy then opts.encounter.trophy = node.enc.trophy end
    if node.enc and node.enc.dressing and opts.encounter then opts.encounter.dressing = node.enc.dressing end
    -- THE RUN'S QUESTS ON THIS FIGHT (models/rift_quest.lua): the enemy's health and blows (a guardian's
    -- health burden stacks on top), and the drop and gold boons on what it pays. On a copy of the
    -- encounter, so the pinned one in the save is never written to.
    local mods = RiftQuest.mods(run)
    if opts.encounter and #RiftQuest.active(run) > 0 then
        local enc = {}
        for k, v in pairs(opts.encounter) do enc[k] = v end
        local health = mods.enemyHealth
        if node.kind == "boss" then health = health + (mods.guardianHealth - 1) end
        if health ~= 1 or mods.enemyDamage ~= 1 then enc.enemyMods = { health = health, damage = mods.enemyDamage } end
        if mods.dropChance ~= 1 then enc.dropMult = mods.dropChance end
        if mods.gold ~= 1 then enc.goldMult = mods.gold end
        opts.encounter = enc
    end
    -- THE HAUL (Delve.HAUL): on a copy of the encounter for the same reason as the quests' mods above.
    -- A FIELD'S HIDDEN FIGHT PAYS NO HAUL (2026-12-29, the author: "fights are paying too much"). The haul
    -- was priced for a door floor of three rooms; a field deals a hidden fight every forty-odd steps, so
    -- the same guarantee there was a dozen pieces a floor before the elite. Those fights take the ordinary
    -- roll instead (Spoils.rollLoot's chance of a piece, and of a second); elites and the boss keep it, and
    -- the floor's steady trickle is the pickups lying on it (Field.scatter).
    if opts.encounter then
        local spec = (not node.fodder) and Delve.haulSpec(node.kind, run.floor, run.step) or nil
        local enc = {}
        for k, v in pairs(opts.encounter) do enc[k] = v end
        enc.haul = spec
        opts.encounter = enc
    end
    -- The burden and boon lines the battle shows once at the bell (approved t-show).
    opts.questLines = RiftQuest.lines(run)
    return opts
end

-- ---------------------------------------------------------------------------
-- Payouts
-- ---------------------------------------------------------------------------

-- A won fight: the spoils into the bag, the fallen down until a Camp, the win counted (so the trip
-- counts), and the bench's level-ups noted for the stair.
function Delve.won(player, run, spoils, fallen, tally)
    local d = player and player.descentRun
    local Experience = require("models.experience")
    -- Resolved BEFORE the grant, which resolves the roster too and would leave nothing to report.
    for _, s in ipairs(Experience.resolveParty(player and player.roster)) do
        local name = s.char and s.char.name
        if name then run.levelUps[#run.levelUps + 1] = ("%s reached level %d"):format(name, s.toLevel or 0) end
    end
    QuestRun.grant(player, Delve.view(run), spoils)
    require("models.gate").markWon(d)
    -- A Stray Delver walked out alive: the Innkeeper's hiring desk opens on it (models/keeper.lua).
    if spoils and spoils.delvers and spoils.delvers[1] then require("models.keeper").notice(player, "delver") end
    -- The run's quests read the win: the marked fight's errand, an elite room toward the elites goal, and
    -- the company's deeds (`tally`, Class.companyTally) toward a deed goal.
    local room = run.room
    if room then RiftQuest.noteWin(run, room, room.kind, tally) end
    Delve.markDowned(run, fallen)
    -- THE BETWEEN-FIGHT HALF: the relics and the gear that act on a cleared fight (the Deep Larder feeds,
    -- a Tithe takes its cut), fired as the overworld fired them, relics first. `notes` collects what
    -- they said, for the screen to show.
    local notes = {}
    local ctx = { player = player, party = player and player.roster, depth = d and d.floor, spoils = spoils,
        notify = function(text) notes[#notes + 1] = text end }
    local Relic = require("models.relic")
    if d then
        ctx.state = Relic.stateOf(d)
        Relic.dispatch("encounterCleared", ctx)
    end
    ctx.state = nil
    require("models.item_hook").dispatch("encounterCleared", ctx)
    run.notes = notes
end

-- The relic an elite room pays (approved: relic-elite). Dealt onto the run's relic state as an offer the
-- screen opens; nil when relics are parked.
function Delve.eliteRelic(player, run, node)
    -- The first elite put down opens the Scholar's bestiary in town (models/keeper.lua).
    require("models.keeper").notice(player, "elite")
    local Relic = require("models.relic")
    local state = Relic.stateOf(player.descentRun)
    -- Keyed by the room rather than the floor: every elite room pays, not one a floor.
    local sin = Delve.sin(run)
    return Relic.eliteDrop(state, node.id, { depth = Delve.tierOf(run.floor), sin = sin and sin.id })
end

-- The guardian is down: the stair is up, the guardian's first fall this run offers three relics
-- (approved: relic-guardian), and the company stands back up, fully healed. Returns true on the Crown (the run is won).
function Delve.guardianDown(player, run)
    local Relic = require("models.relic")
    run.atStair = true
    run.doors = nil
    run.room = nil
    Delve.standUp(run)
    -- The guardian is floor one's last engine moment (models/engine_offer.lua; the state opens the pick).
    require("models.engine_offer").deal(run, player, "boss")
    -- A FULL HEAL AT THE STAIR (2026-12-28), as Slay the Spire heals to full between acts: every body's
    -- health and mana back to their maximum (Player.camp at a share of one, so an injury still caps it).
    require("models.player").camp(player, 1)
    local sin = Delve.sin(run)
    RiftQuest.noteGuardian(player, run, run.floor)
    local picks = RiftQuest.mods(run).relicPicks
    Relic.offerStair(Relic.stateOf(player.descentRun), player, Delve.tierOf(run.floor),
        { depth = Delve.tierOf(run.floor), sin = sin and sin.id,
          slate = picks > 0 and (Relic.STAIR_SLATE + picks) or nil })
    local BossLines = require("models.boss_lines")
    BossLines.note(player, BossLines.idFor(run), "beaten")
    return Delve.isCrown(run.floor)
end

-- DOWN THE STAIR: the next floor, fresh doors. Returns the new floor.
function Delve.descend(player, run)
    run.floor = math.min(Delve.FLOORS, (run.floor or 1) + 1)
    run.step = 0
    run.atStair = false
    run.doors = nil
    run.room = nil
    run.levelUps = {}
    Delve.standUp(run)
    local d = player and player.descentRun
    if d then d.floor = Delve.tierOf(run.floor) end
    Descent.reached(player, Delve.tierOf(run.floor))
    return run.floor
end

local function close(player)
    player.descentRun = nil
    player.questRun = nil
    player.activeRun = nil
end

-- CLIMBING OUT, from the stair only (the author: "player cannot climb out without defeating the
-- guardian"). The bag comes home, the relics end, and the trip counts. `crown` marks a finished run.
-- The run's met quests count here and nowhere else (models/rift_quest.lua): the report is returned and
-- kept as `player.pendingQuestReport` for the screen that shows what opened.
function Delve.climbOut(player, run, crown)
    local Player = require("models.player")
    local Relic = require("models.relic")
    local d = player.descentRun
    local report = RiftQuest.bank(player, run)
    player.pendingQuestReport = (#report > 0) and report or nil
    Relic.endTrip(d, player)
    Player.recordFound(player)
    Player.unpack(player)
    require("models.gate").homecoming(player, d, false)
    if crown and Player.finishCampaign then Player.finishCampaign(player) end
    close(player)
    return report
end

-- A WIPE: the rift's rule (Descent.wipe), the relics end, and the trip counts. Returns the wipe's report.
function Delve.wipe(player, run, fallen)
    local Player = require("models.player")
    local Injury = require("models.injury")
    local Relic = require("models.relic")
    local d = player.descentRun
    RiftQuest.fail(run)
    Injury.inflict(player, fallen or {})
    Relic.endTrip(d, player)
    local out = Descent.wipe(player, d)
    require("models.gate").homecoming(player, d, true)
    player.pendingDead, player.pendingGoldLost = out.dead, out.gold
    player.pendingRout = run and run.floor or 1
    Player.unpack(player)
    close(player)
    return out
end

return Delve
