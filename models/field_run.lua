-- A FREE-ROAM FLOOR ON A DELVE RUN (2026-12-29, the author: "the overworld will now be not grid based but a
-- generated map with random fights and placed encounters"). The run container is still Delve's
-- (models/delve.lua): the bag, the relics, the quests, the haul and the battle opts are all its. What this
-- adds is the ground: the fifteen floors of the old rift, each one a generated field (models/field.lua) the
-- company walks (models/field_walk.lua), and the record of which floors the company may start from.
--
-- NOTHING RESETS (the author: "It's no longer roguelike"). A wipe injures who fell and sends the company
-- home with everything it carried; there is no haul to lose. A floor whose boss has fallen is open from the
-- town (`player.fieldBeaten`), and every walk of a floor is a fresh regeneration (`player.fieldVisits`).
--
-- The map is NOT kept on the run: `descentRun.delve` is saved wholesale, and a field is thousands of
-- tiles. It regenerates from (seed, floor) on demand and is cached here, weakly keyed by the run; the run
-- keeps only the walk's own small state (`run.field`).
local Delve = require("models.delve")
local Field = require("models.field")
local Walk = require("models.field_walk")

local FieldRun = {}

FieldRun.FLOORS = Field.FLOORS
-- The rift is walked on fields (the Gate opens FieldRun.begin, not Delve.begin). Off, the door-picked
-- delve comes back whole: nothing in models/delve.lua was taken away to make room for this.
FieldRun.ON = true

-- The circle a floor belongs to, by name (the Crown at the bottom).
function FieldRun.circleName(F)
    local Descent = require("models.descent")
    local sin = Descent.sinAt({ floor = F, shuffled = false }, F)
    return sin and (sin.name or sin.id) or "The Hollow Crown"
end

-- Which of the delve's eight floors a field floor reads as (the circle's two floors share one; the
-- fifteenth is the Crown).
function FieldRun.delveFloor(F)
    if F >= FieldRun.FLOORS then return Delve.FLOORS end
    return math.max(1, math.ceil(F / 2))
end

-- The deepest floor the company may start a walk from: one past the deepest boss it has beaten.
function FieldRun.openTo(player)
    return math.min(FieldRun.FLOORS, ((player and player.fieldBeaten) or 0) + 1)
end

local cache = setmetatable({}, { __mode = "k" })

-- The ground under a run, regenerated from its seed and cached.
function FieldRun.field(run)
    local st = run and run.field
    if not st then return nil end
    local c = cache[run]
    if c and c.floor == st.floor and c.seed == st.seed then return c.f end
    local f = st.authored and Field.authored(st.authored) or Field.forFloor(st.floor, st.seed)
    cache[run] = { floor = st.floor, seed = st.seed, f = f, walk = nil }
    return f
end

-- The live walk over that ground, rebuilt from the run's snapshot the first time it is asked.
function FieldRun.walk(run)
    local f = FieldRun.field(run)
    if not f then return nil end
    local c = cache[run]
    if not c.walk then
        local s = run.field.walk or {}
        c.walk = Walk.new(f, { seed = run.field.seed, at = s.at, cleared = s.cleared, picked = s.picked, beaten = s.beaten,
            meter = s.meter, next = s.next, explored = s.explored, sprung = s.sprung })
    end
    return c.walk
end

-- Write the walk back onto the run, ready to save.
function FieldRun.store(run)
    local c = cache[run]
    if c and c.walk and run.field then run.field.walk = Walk.snapshot(c.walk) end
end

local function seatFloor(player, run, F)
    player.fieldVisits = player.fieldVisits or {}
    local key = tostring(F)
    local visit = (player.fieldVisits[key] or 0) + 1
    player.fieldVisits[key] = visit
    run.fieldFloor = F
    run.floor = FieldRun.delveFloor(F)
    run.step = 0
    run.atStair = false
    run.doors, run.room = nil, nil
    run.levelUps = {}
    run.field = { floor = F, visit = visit, seed = Field.seedFor(player.seed or 1, F, visit), nodes = {} }
    cache[run] = nil
    local d = player.descentRun
    if d then d.floor = F end
    require("models.descent").reached(player, F)
end

-- AN AUTHORED MAP on a run (Act 0's floor: states/prologue.lua). The run keeps the layout itself -- an
-- authored run is held on the run and never saved, as Delve.authored's script is.
function FieldRun.seatAuthored(run, layout)
    run.field = { authored = layout, floor = 0, visit = 0, seed = 0, nodes = {} }
    cache[run] = nil
    return run
end

-- Open a walk on floor F: Delve's run container, with the field seated on it.
function FieldRun.begin(player, F, party, seed)
    F = math.max(1, math.min(FieldRun.openTo(player), F or 1))
    local d = Delve.begin(player, seed or ((player.seed or 1) + (player.runsStarted or 0) * 7919), party)
    seatFloor(player, d.delve, F)
    return d
end

function FieldRun.isField(run) return run ~= nil and run.field ~= nil end

-- The node a room handler is given for a spot, a roamer or a hidden fight, pinned on the run so a
-- resume, the preview and the fight agree (an encounter or a chest's contents ride on the node).
local SPOT_KIND = { chest = "treasure", event = "event", shrine = "shrine", merchant = "merchant",
    camp = "rest", companion = "companion" }

local function pinned(run, id, make)
    local nodes = run.field.nodes
    if not nodes[id] then nodes[id] = make() end
    return nodes[id]
end

function FieldRun.spotNode(run, index)
    local f = FieldRun.field(run)
    local s = f and f.spots[index]
    -- An authored map's spot holds a written room (Delve.authoredNode), or the guardian itself.
    if s and f.authored then
        return pinned(run, "authored_" .. index, function()
            local node = s.spec and Delve.authoredNode(s.spec) or { id = "authored_boss", kind = "boss" }
            node.spot = index
            return node
        end)
    end
    if not s or not SPOT_KIND[s.kind] then return nil end
    local st = run.field
    return pinned(run, ("field_%d_%d_spot%d"):format(st.floor, st.visit, index), function()
        local node = { id = ("field_%d_%d_spot%d"):format(st.floor, st.visit, index), kind = SPOT_KIND[s.kind],
            spot = index }
        -- The run's stranger (Delve.dealCompanion) waits at the first "?" on the floors of the circle it
        -- was dealt to.
        local c = run.companion
        if s.kind == "event" and c and not c.met and FieldRun.delveFloor(st.floor) == c.floor then
            c.met = true
            node.kind, node.quest = "companion", c.quest
        end
        return node
    end)
end

function FieldRun.roamerNode(run, index)
    local f = FieldRun.field(run)
    local ro = f and f.roamers[index]
    if not ro then return nil end
    local st = run.field
    local id = ("field_%d_%d_%s%d"):format(st.floor, st.visit, ro.kind, index)
    return pinned(run, id, function() return { id = id, kind = ro.kind, roamer = index } end)
end

-- An authored room's hidden fight (Field.authored's `ambush`), sprung on entering it. No `spot` on the
-- node: winning it must not spend the room's own encounter, which waits to be met after the fight.
function FieldRun.ambushNode(run, index)
    local f = FieldRun.field(run)
    local s = f and f.spots[index]
    if not (s and s.ambush) then return nil end
    return pinned(run, "authored_ambush_" .. index, function() return Delve.authoredNode(s.ambush) end)
end

-- A hidden fodder fight: a fresh node each time (the roll is the encounter), counted on the run.
function FieldRun.fodderNode(run)
    local st = run.field
    st.fights = (st.fights or 0) + 1
    run.step = st.fights
    return { id = ("field_%d_%d_fodder%d"):format(st.floor, st.visit, st.fights), kind = "fight", fodder = true }
end

-- A won fight on the field: a roamer leaves for the visit, a spot is spent.
function FieldRun.won(run, node)
    local w = FieldRun.walk(run)
    if not w then return end
    if node.roamer then Walk.beat(w, node.roamer) end
    if node.spot then Walk.clear(w, node.spot) end
    Walk.resume(w)
    FieldRun.store(run)
end

-- The boss is down: the floor counts as beaten (a start in town opens one deeper), and the stair is up
-- in the lair. Returns true when that was the Crown.
function FieldRun.bossDown(player, run)
    local F = run.fieldFloor or 1
    player.fieldBeaten = math.max(player.fieldBeaten or 0, F)
    local crown = Delve.guardianDown(player, run)
    run.atStair = false -- the stair is a place on the map now, not a screen
    run.field.bossDown = true
    return crown or F >= FieldRun.FLOORS
end

-- Down the lair's stair: the next floor, freshly generated.
function FieldRun.descend(player, run)
    local F = math.min(FieldRun.FLOORS, (run.fieldFloor or 1) + 1)
    Delve.standUp(run)
    seatFloor(player, run, F)
    return F
end

-- What the leader can do where it stands: the entry stair climbs out, the lair's stair (once the boss is
-- down) descends or climbs out, and any other spot opens its room.
function FieldRun.action(run)
    local w = FieldRun.walk(run)
    if not w then return nil end
    local f = w.field
    local s, i = Walk.nearSpot(w)
    if s then
        if s.kind == "stair" then return { kind = "climb", spot = i, label = "Climb out" } end
        return { kind = "spot", spot = i, node = FieldRun.spotNode(run, i), label = FieldRun.LABEL[s.kind] or s.kind }
    end
    if run.field.bossDown then
        local dx, dy = f.lair[1] + 0.5 - w.x, f.lair[2] + 0.5 - w.y
        if dx * dx + dy * dy <= Walk.TALK * Walk.TALK then
            return { kind = "lairStair", label = (run.fieldFloor or 1) >= FieldRun.FLOORS and "Climb out"
                or "The stair down" }
        end
    end
    return nil
end

-- WHAT A PICKUP HOLDS (Field.scatter places them; the walk takes them). Rolled off the floor's seed and the
-- pickup's index, so a resumed walk and a fresh one agree, and paid where every find goes (Player.stow:
-- the bag underground). Small on purpose: a hidden fight's roll is the bigger find, and these are what
-- keep the walk between the rewards from being empty.
--   gold       a purse, growing with the floor
--   material   forging stock of the floor's tier (Iron Scrap, then Steel, then Mythril)
--   draught    a healing or a mana potion
FieldRun.PICKUP_SHARES = { { "gold", 45 }, { "material", 35 }, { "draught", 20 } }
FieldRun.PICKUP_STOCK = { { 5, "material_iron_scrap" }, { 10, "material_steel_ingot" }, { 15, "material_mythril" } }
FieldRun.PICKUP_DRAUGHTS = { "consumable_healing_potion", "consumable_mana_potion" }

function FieldRun.pickupRoll(run, index)
    local st = run.field
    -- Scrambled, never a bare counter: an affine seed walks a fixed stride (Seed.scramble's header).
    local rng = require("models.combat").newRandom(
        require("models.seed").scramble(require("models.seed").mix(st.seed or 0, st.floor or 0, index)))
    local F = math.max(1, st.floor or 1)
    local total, roll = 0, nil
    for _, e in ipairs(FieldRun.PICKUP_SHARES) do total = total + e[2] end
    roll = rng(total)
    local kind = FieldRun.PICKUP_SHARES[#FieldRun.PICKUP_SHARES][1]
    for _, e in ipairs(FieldRun.PICKUP_SHARES) do
        if roll <= e[2] then kind = e[1] break end
        roll = roll - e[2]
    end
    if kind == "gold" then return { kind = "gold", amount = 4 + 2 * F + rng(4 + 2 * F) } end
    if kind == "material" then
        local id = FieldRun.PICKUP_STOCK[#FieldRun.PICKUP_STOCK][2]
        for _, e in ipairs(FieldRun.PICKUP_STOCK) do if F <= e[1] then id = e[2] break end end
        return { kind = "material", id = id, amount = rng(2) }
    end
    return { kind = "draught", id = FieldRun.PICKUP_DRAUGHTS[rng(#FieldRun.PICKUP_DRAUGHTS)], amount = 1 }
end

-- Take pickup `index`: pay it and say what it was.
function FieldRun.pickup(player, run, index)
    local got = FieldRun.pickupRoll(run, index)
    local Item = require("models.item")
    if got.kind == "gold" then
        player.gold = (player.gold or 0) + got.amount
        return ("Found %d gold."):format(got.amount)
    end
    if got.kind == "material" then
        local Player = require("models.player")
        Player.addMaterial(player, got.id, got.amount)
        local def = require("models.material").get(got.id)
        local name = def and def.name or got.id
        return got.amount > 1 and ("Found %s x%d."):format(name, got.amount) or ("Found %s."):format(name)
    end
    local Player = require("models.player")
    local item = Player.grantItem(player, got.id)
    return ("Found a %s."):format(item and item.name or (Item.defs and Item.defs[got.id] and Item.defs[got.id].name) or got.id)
end

FieldRun.LABEL = { boss = "Face the Champion", treasure = "Open the chest", fight = "Step in", rest = "Make camp",
    chest = "Open the chest", event = "Look closer", shrine = "Kneel at the shrine",
    merchant = "Trade", camp = "Make camp", companion = "Someone needs help" }

-- A WIPE KEEPS EVERYTHING (nothing resets): who fell is injured, the relics end, the bag comes home, and
-- the trip counts. No haul is lost and no hire dies.
function FieldRun.wipe(player, run, fallen)
    local Player = require("models.player")
    local d = player.descentRun
    require("models.rift_quest").fail(run)
    require("models.injury").inflict(player, fallen or {})
    require("models.relic").endTrip(d, player)
    Player.recordFound(player)
    Player.unpack(player)
    require("models.gate").homecoming(player, d, true)
    player.pendingRout = run and run.fieldFloor or 1
    player.descentRun, player.questRun, player.activeRun = nil, nil, nil
end

return FieldRun
