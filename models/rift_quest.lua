-- RIFT QUESTS (2026-12-23, the author's review rift_quests_r1/r2; docs/rift.md, "Quests"). The houses post
-- work that CHANGES THE NEXT RUN, on one board at the Gate beside the receptionist. A posting is generated:
-- one GOAL, one BURDEN and one BOON (the author: "quests are randomly generated. create a system that pairs
-- boons, burdens, and goals"). The company takes up to four, and Go down carries them onto the run.
--
-- WHAT A QUEST PAYS is a rung on its house's shelf: a house's shelf rung IS the number of its quests
-- completed (Quest.shelfRung reads RiftQuest.completed), replacing the class level that opened rows before
-- (the author: "instead of rows gating by class level, it's quest completion total"). The forge's ceiling for
-- a root house's gear reads the same count. Wearing a piece asks nothing since 2026-12-26 (the equip gate is
-- parked), and no shelf greys a ware for its class (Vendor.CLASS_GATE_PARKED).
--
-- THE RULES, all approved as written:
--   * a met goal COUNTS ONLY WHEN THE COMPANY CLIMBS OUT AT A STAIR; a wipe loses every carried quest
--   * climbing out with a goal unmet drops that quest too -- a quest belongs to one run
--   * the board re-deals what was not taken every counted trip home
--   * every completed quest counts 1 toward its house, whatever it asked
--   * a goal's floor is dealt from 1 to one past the deepest stair the company has ever beaten
--   * each house leans to two burdens and two boons, used in about half its postings
--   * burdens and boons stack; a title is plain and generated, leading with the floor
--
-- STATE, all saved (models/save.lua):
--   player.questBoard  = { trip = n, postings = { posting, ... } }  -- four, in fixed slots, `taken` flagged
--   player.questsDone  = { [vendorId] = n }
--   player.deepestStair = n                                         -- the deepest guardian ever beaten
--   run.quests         = { { posting = posting, met = bool, elites = n }, ... }  -- on descentRun.delve
--
-- Pure model -- no love.graphics. The screens (the Gate board, the errand door, the burden/boon line, the
-- battle banner) belong to the UI session; this file hands them finished strings and flags.

local Combat = require("models.combat")

local RiftQuest = {}

RiftQuest.BOARD_SIZE = 4
RiftQuest.MAX_TAKEN = 4
RiftQuest.TITLE_MAX = 28
RiftQuest.LEAN_SHARE = 50       -- percent of a house's postings that use its lean
RiftQuest.ELITE_GOAL = 2        -- elite rooms a run must win for the "elites" goal
RiftQuest.RUNG_CAP = 15         -- a shelf's top rung (Class.CLASS_LEVEL_CAP)

-- The seven class houses, in a fixed order so a seed deals the same board on every machine. Each id is a
-- vendor id ui/vendor_icons.lua carries a mark for.
RiftQuest.HOUSES = { "bastion", "colosseum", "arcanum", "cathedral", "alchemist", "hunters_lodge", "undercroft" }

-- ---------------------------------------------------------------------------
-- The menu (approved in round 1, every piece)
-- ---------------------------------------------------------------------------

-- A burden or boon names the mod it moves and by how much; stacking sums the amounts (multipliers add
-- their excess: two +20% health burdens are +40%, not 1.2 * 1.2).
RiftQuest.BURDENS = {
    hp      = { mod = "enemyHealth", amount = 0.20 },
    dmg     = { mod = "enemyDamage", amount = 0.15 },
    crowd   = { mod = "extraBody", amount = 1 },
    nocamp  = { mod = "noCamp", amount = 1 },
    elite   = { mod = "eliteWeight", amount = 1 },     -- +100% elite door weight per copy
    guard   = { mod = "guardianHealth", amount = 0.30 },
}
RiftQuest.BOONS = {
    drop    = { mod = "dropChance", amount = 0.25 },
    gold    = { mod = "gold", amount = 0.30 },
    relic   = { mod = "relicPicks", amount = 1 },
    shrine  = { mod = "shrineCost", amount = 0.5 },    -- a share off; floored at nothing
    camp    = { mod = "campFull", amount = 1 },
    merch   = { mod = "merchantDoor", amount = 1 },
}
RiftQuest.BURDEN_ORDER = { "hp", "dmg", "crowd", "nocamp", "elite", "guard" }
RiftQuest.BOON_ORDER = { "drop", "gold", "relic", "shrine", "camp", "merch" }

-- Each house's lean: two burdens and two boons it reaches for about half the time (approved g-lean).
RiftQuest.LEAN = {
    bastion       = { burdens = { "guard", "hp" },     boons = { "camp", "relic" } },
    colosseum     = { burdens = { "crowd", "dmg" },    boons = { "drop", "gold" } },
    arcanum       = { burdens = { "elite", "hp" },     boons = { "relic", "shrine" } },
    cathedral     = { burdens = { "nocamp", "elite" }, boons = { "shrine", "camp" } },
    alchemist     = { burdens = { "dmg", "nocamp" },   boons = { "merch", "drop" } },
    hunters_lodge = { burdens = { "crowd", "guard" },  boons = { "drop", "merch" } },
    undercroft    = { burdens = { "dmg", "elite" },    boons = { "gold", "merch" } },
}

-- The goals (approved g-goal-fight, g-goal-guard, g-goal-elite). A DEED goal (2026-12-26, the author: "the
-- house quests should have goals similar to the class changing goals") asks the company to do the house's
-- own kind of thing on the run -- the deeds data/class_requirements.lua used to ask for a class change, now
-- that changing class is parked. Listed three times so about half of all postings are deeds.
RiftQuest.GOALS = { "deed", "deed", "deed", "fight", "guardian", "elites" }

-- A deed goal asks this share of what the class unlock asked (that was a career; this is one run),
-- counted from the goal's floor down, over the whole company.
RiftQuest.DEED_SHARE = 0.5

-- The short line each deed reads as on a posting (the title leads "Floor N+: " and stops at TITLE_MAX).
-- A deed with no line here is never dealt. Keyed by Combat.tally event name (data/class_requirements.lua).
RiftQuest.DEED_TEXT = {
    killMelee = "%d melee kills", killFlanked = "%d flanked kills", killWounded = "%d kills when hurt",
    tauntDrawn = "%d taunts drawn", slammed = "%d slams", guarded = "%d blows guarded",
    hitControlled = "%d stun/root hits", disarmApplied = "%d disarms", killExecute = "%d executions",
    goldEarned = "%d gold earned",
    killSpell = "%d spell kills", weaknessHit = "%d weak spots hit", revived = "%d revives",
    summoned = "%d summons cast",
    healGiven = "%d HP healed", killUndead = "%d undead felled", unarmedHit = "%d unarmed blows",
    killRanged = "%d ranged kills", charmBeast = "%d beasts charmed", healBeast = "%d beast heals",
    rootApplied = "%d roots",
    consumed = "%d consumables", areaTriple = "%d triple blasts", poisonApplied = "%d poisonings",
}

-- The deeds a house may ask for: its own class's and every subclass grown straight out of it (a crossing
-- needs two houses' kit at once, so it is left to neither). In a fixed order, so a seed deals the same.
function RiftQuest.deedsFor(house)
    local ok, Vendor = pcall(require, "models.vendor")
    local def = ok and Vendor.get(house)
    local root = def and def.class
    if not root then return {} end
    local Class = require("models.class")
    local classes = { root }
    local subs = {}
    for id in pairs(Class.defs) do
        local parents = Class.parents(id)
        if #parents == 1 and parents[1] == root and id ~= root then subs[#subs + 1] = id end
    end
    table.sort(subs)
    for _, id in ipairs(subs) do classes[#classes + 1] = id end
    local out = {}
    for _, id in ipairs(classes) do
        local req = Class.requirements[id]
        if req and RiftQuest.DEED_TEXT[req.deed] then
            out[#out + 1] = { deed = req.deed, count = math.max(1, math.ceil(req.count * RiftQuest.DEED_SHARE)) }
        end
    end
    return out
end

-- The marked fight's win: kill-all, or one of the rolled shapes the dressing can build against any
-- ordinary roster (models/dressing.lua). Protect and rescue need a charge on the board, which an ordinary
-- encounter does not carry, so they are not dealt here.
RiftQuest.FIGHT_SHAPES = { "killall", "hold", "assassinate", "survive", "reach" }

-- ---------------------------------------------------------------------------
-- Words
-- ---------------------------------------------------------------------------

-- The English lives HERE, as the inline source Locale.get falls back to (the stable-ID model,
-- docs/localization.md). The keys are not stamped into data/lang/strings.lua by hand: that file is
-- regenerated by tools/extract_strings.lua, which would erase a row it did not write.
local function S(key, fallback, ...)
    local ok, Locale = pcall(require, "models.locale")
    local s = (ok and Locale and Locale.get) and Locale.get(key, fallback) or fallback
    if type(s) ~= "string" then s = fallback end
    if select("#", ...) > 0 then return s:format(...) end
    return s
end

RiftQuest.BURDEN_TEXT = {
    hp = "Enemies have %d%% more health",
    dmg = "Enemies deal %d%% more damage",
    crowd = "Fights field %d more bod%s",
    nocamp = "No Camp doors",
    elite = "Elites come up %dx as often",
    guard = "Guardians have %d%% more health",
}
RiftQuest.BOON_TEXT = {
    drop = "%d%% better drop chance",
    gold = "Fights pay %d%% more gold",
    relic = "Relic picks show %d",
    shrine = "Shrine trades cost %d%% less",
    camp = "Camps heal fully",
    merch = "A Merchant door every floor",
}
RiftQuest.SHAPE_TEXT = {
    killall = "win the fight", hold = "hold the ground", assassinate = "kill the leader",
    survive = "survive the fight", reach = "cross the board",
}

local function pct(x) return math.floor(x * 100 + 0.5) end

-- The line for one burden or boon at a stacked amount `n` copies deep.
local function burdenText(id, n)
    n = n or 1
    local b = RiftQuest.BURDENS[id]
    local t = RiftQuest.BURDEN_TEXT[id]
    if id == "crowd" then return S("riftquest.burden.crowd", t, n, n == 1 and "y" or "ies") end
    if id == "nocamp" then return S("riftquest.burden.nocamp", t) end
    if id == "elite" then return S("riftquest.burden.elite", t, 1 + n) end
    return S("riftquest.burden." .. id, t, pct(b.amount * n))
end

local function boonText(id, n)
    n = n or 1
    local b = RiftQuest.BOONS[id]
    local t = RiftQuest.BOON_TEXT[id]
    if id == "relic" then return S("riftquest.boon.relic", t, 3 + n) end
    if id == "shrine" then return S("riftquest.boon.shrine", t, math.min(100, pct(b.amount * n))) end
    if id == "camp" or id == "merch" then return S("riftquest.boon." .. id, t) end
    return S("riftquest.boon." .. id, t, pct(b.amount * n))
end

RiftQuest.burdenText, RiftQuest.boonText = burdenText, boonText

-- "Floor 2: hold the marked fight" -- the floor first, because that is what a player scans for, and never
-- past TITLE_MAX characters (the Gate tile cuts there).
function RiftQuest.titleOf(goal)
    local t
    if goal.kind == "fight" then
        local shape = goal.objective or "killall"
        t = S("riftquest.title.fight." .. shape, "Floor %d: " .. (RiftQuest.SHAPE_TEXT[shape] or "win the fight"),
            goal.floor)
    elseif goal.kind == "guardian" then
        t = S("riftquest.title.guardian", "Floor %d: beat the guardian", goal.floor)
    elseif goal.kind == "deed" then
        local what = S("riftquest.deed." .. (goal.deed or ""), RiftQuest.DEED_TEXT[goal.deed] or "%d deeds",
            goal.count or 1)
        t = S("riftquest.title.deed", "Floor %d+: %s", goal.floor, what)
    else
        t = S("riftquest.title.elites", "Floor %d+: win %d elites", goal.floor, goal.count or RiftQuest.ELITE_GOAL)
    end
    return t
end

local function houseName(id)
    local ok, Vendor = pcall(require, "models.vendor")
    local def = ok and Vendor.get(id)
    return (def and def.name) or id
end

-- Fill in the display strings a posting carries, from its data. Called on every posting the board deals
-- and again on restore, so a string-table change reaches a save's board.
function RiftQuest.dress(p)
    p.houseName = houseName(p.house)
    p.burden.text = burdenText(p.burden.id)
    p.boon.text = boonText(p.boon.id)
    p.title = RiftQuest.titleOf(p.goal)
    p.runText = p.burden.text .. " · " .. p.boon.text
    p.paysText = S("riftquest.pays", "+1 toward %s's shelf", p.houseName)
    return p
end

-- ---------------------------------------------------------------------------
-- The board
-- ---------------------------------------------------------------------------

local function hash(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 2147483647 end
    return h
end

local function trips(player) return (player and player.tripsCounted) or 0 end

-- The houses whose door is open in the city. A house posts nothing before its door is (approved: "a
-- house's first posting needs its door open"). With none open the board is empty.
function RiftQuest.openHouses(player)
    local Building = require("models.building")
    local out = {}
    for _, id in ipairs(RiftQuest.HOUSES) do
        local def = Building.defs[id]
        if def and not Building.locked(player, def) then out[#out + 1] = id end
    end
    return out
end

-- The deepest floor a goal may name: one past the deepest stair ever beaten, never past the Crown.
function RiftQuest.floorCap(player)
    local Delve = require("models.delve")
    return math.max(1, math.min(Delve.FLOORS, ((player and player.deepestStair) or 0) + 1))
end

local function pickFrom(rng, list) return list[rng(#list)] end

-- One posting, dealt off `rng` for `house`. Pure given the rng.
function RiftQuest.deal(rng, house, floorCap, slotId)
    local lean = RiftQuest.LEAN[house] or {}
    local leaning = rng(100) <= RiftQuest.LEAN_SHARE
    local burden = (leaning and lean.burdens) and pickFrom(rng, lean.burdens) or pickFrom(rng, RiftQuest.BURDEN_ORDER)
    local boon = (leaning and lean.boons) and pickFrom(rng, lean.boons) or pickFrom(rng, RiftQuest.BOON_ORDER)
    local kind = pickFrom(rng, RiftQuest.GOALS)
    local deeds = kind == "deed" and RiftQuest.deedsFor(house) or nil
    if deeds and #deeds == 0 then kind = "elites" end
    local goal = { kind = kind, floor = rng(math.max(1, floorCap)) }
    if kind == "deed" then
        local d = pickFrom(rng, deeds)
        goal.deed, goal.count = d.deed, d.count
    elseif kind == "fight" then
        goal.objective = pickFrom(rng, RiftQuest.FIGHT_SHAPES)
    elseif kind == "elites" then
        goal.count = RiftQuest.ELITE_GOAL
    end
    return RiftQuest.dress({ id = slotId, house = house, goal = goal,
        burden = { id = burden }, boon = { id = boon }, taken = false })
end

-- True when no two untaken postings share a house (a board stamped before the one-per-house rule is
-- re-dealt rather than shown).
local function onePerHouse(postings)
    local count, loose = {}, {}
    for _, p in ipairs(postings) do
        count[p.house] = (count[p.house] or 0) + 1
        if not p.taken then loose[p.house] = true end
    end
    for house, n in pairs(count) do
        if n > 1 and loose[house] then return false end
    end
    return true
end

-- The board for this trip home: four postings in fixed slots, each flagged `taken`. Dealt once per counted
-- trip off the save's seed (approved c-redeal: what was not taken is re-dealt every time you come home);
-- a posting still taken when the trip turns is kept in its slot.
function RiftQuest.board(player)
    if not player then return {} end
    local trip = trips(player)
    local b = player.questBoard
    if b and b.trip == trip and b.postings and onePerHouse(b.postings) then return b.postings end
    local Seed = require("models.seed")
    local cap = RiftQuest.floorCap(player)
    local rng = Combat.newRandom((Seed.base(player) % 1000003) * 7919 + hash("riftquest" .. trip))
    rng(1000) -- the first draw tracks the seed almost linearly; spend it so neighbouring trips differ
    -- ONE POSTING PER HOUSE (the author, 2026-12-25: "only 1 quest per house should be displayed"). A
    -- posting still taken keeps its slot and its house; every other slot draws a house nobody on the
    -- board holds yet, without replacement, so a city with fewer open houses than slots shows fewer quests.
    local kept, used = {}, {}
    for i = 1, RiftQuest.BOARD_SIZE do
        local old = b and b.postings and b.postings[i]
        if old and old.taken then kept[i] = old; used[old.house] = true end
    end
    local houses = {}
    for _, h in ipairs(RiftQuest.openHouses(player)) do
        if not used[h] then houses[#houses + 1] = h end
    end
    local postings = {}
    for i = 1, RiftQuest.BOARD_SIZE do
        if kept[i] then
            postings[i] = kept[i]
        elseif #houses > 0 then
            local k = rng(#houses)
            local house = table.remove(houses, k)
            postings[i] = RiftQuest.deal(rng, house, cap, ("rq:%d:%d"):format(trip, i))
        end
    end
    -- A board with fewer open houses than slots deals fewer; `postings` may be shorter than four.
    local dense = {}
    for i = 1, RiftQuest.BOARD_SIZE do if postings[i] then dense[#dense + 1] = postings[i] end end
    player.questBoard = { trip = trip, postings = dense }
    return dense
end

local function find(player, id)
    for _, p in ipairs(RiftQuest.board(player)) do
        if p.id == id then return p end
    end
    return nil
end

-- The postings taken, in slot order.
function RiftQuest.taken(player)
    local out = {}
    for _, p in ipairs(RiftQuest.board(player)) do
        if p.taken then out[#out + 1] = p end
    end
    return out
end

-- Take a posting. Returns true, or false and "full" | "gone".
function RiftQuest.take(player, id)
    local p = find(player, id)
    if not p then return false, "gone" end
    if p.taken then return true end
    if #RiftQuest.taken(player) >= RiftQuest.MAX_TAKEN then return false, "full" end
    p.taken = true
    return true
end

function RiftQuest.untake(player, id)
    local p = find(player, id)
    if p then p.taken = false end
    return true
end

-- ---------------------------------------------------------------------------
-- On the run
-- ---------------------------------------------------------------------------

-- Go down: the taken postings leave the board and ride on the run (Delve.begin calls this). The slots
-- they leave are dealt fresh on the next trip home.
function RiftQuest.carry(player, run)
    local quests = {}
    local keep = {}
    for _, p in ipairs(RiftQuest.board(player)) do
        if p.taken then
            p.taken = false
            quests[#quests + 1] = { posting = p, met = false, elites = 0, deeds = 0 }
        else
            keep[#keep + 1] = p
        end
    end
    if player.questBoard then player.questBoard.postings = keep end
    run.quests = quests
    return quests
end

function RiftQuest.active(run)
    return (run and run.quests) or {}
end

-- How many copies of each burden and boon the run carries.
local function counts(run)
    local burdens, boons = {}, {}
    for _, q in ipairs(RiftQuest.active(run)) do
        local p = q.posting
        burdens[p.burden.id] = (burdens[p.burden.id] or 0) + 1
        boons[p.boon.id] = (boons[p.boon.id] or 0) + 1
    end
    return burdens, boons
end

-- THE RUN'S MODS, every carried burden and boon summed (approved t-stack). Always a full table, so a reader
-- never nil-checks a field: multipliers are 1 when nothing moves them.
function RiftQuest.mods(run)
    local m = { enemyHealth = 1, enemyDamage = 1, extraBody = 0, noCamp = false, eliteWeight = 1,
        guardianHealth = 1, dropChance = 1, gold = 1, relicPicks = 0, shrineCost = 1, campFull = false,
        merchantDoor = false }
    local burdens, boons = counts(run)
    for id, n in pairs(burdens) do
        local b = RiftQuest.BURDENS[id]
        if b.mod == "noCamp" then m.noCamp = true
        elseif b.mod == "extraBody" then m.extraBody = m.extraBody + b.amount * n
        else m[b.mod] = m[b.mod] + b.amount * n end
    end
    for id, n in pairs(boons) do
        local b = RiftQuest.BOONS[id]
        if b.mod == "campFull" then m.campFull = true
        elseif b.mod == "merchantDoor" then m.merchantDoor = true
        elseif b.mod == "relicPicks" then m.relicPicks = m.relicPicks + b.amount * n
        elseif b.mod == "shrineCost" then m.shrineCost = math.max(0, m.shrineCost - b.amount * n)
        else m[b.mod] = m[b.mod] + b.amount * n end
    end
    return m
end

-- The run's burdens then boons as lines, deduplicated with stacked amounts summed. The door screen's line
-- under the floor track and the battle's opening banner both read this (approved t-show). Empty when
-- nothing is carried.
function RiftQuest.lines(run)
    local burdens, boons = counts(run)
    local out = {}
    for _, id in ipairs(RiftQuest.BURDEN_ORDER) do
        if burdens[id] then out[#out + 1] = burdenText(id, burdens[id]) end
    end
    for _, id in ipairs(RiftQuest.BOON_ORDER) do
        if boons[id] then out[#out + 1] = boonText(id, boons[id]) end
    end
    return out
end

-- The errand doors this floor owes: one per carried, unmet "fight" goal on this floor. A node in the
-- door list, marked `riftQuest` and `house` so the screen draws the house's mark on it.
function RiftQuest.errandsOn(run)
    local out = {}
    for _, q in ipairs(RiftQuest.active(run)) do
        local g = q.posting.goal
        if g.kind == "fight" and g.floor == run.floor and not q.met and not q.doorTaken then
            out[#out + 1] = q
        end
    end
    return out
end

function RiftQuest.errandNode(run, q)
    local p = q.posting
    return { id = ("f%dq%s"):format(run.floor, p.id), kind = "fight", riftQuest = p.id, house = p.house,
        objective = p.goal.objective, waited = q.dealtBefore or nil }
end

local function questOf(run, id)
    for _, q in ipairs(RiftQuest.active(run)) do
        if q.posting.id == id then return q end
    end
    return nil
end
RiftQuest.questOf = questOf

-- A door was dealt this step: the errands not taken are marked as having waited (the screen's "Still
-- here"), and an errand taken is spent as a door.
function RiftQuest.noteDealt(run, doors, takenIndex)
    for i, node in ipairs(doors or {}) do
        if node.riftQuest then
            local q = questOf(run, node.riftQuest)
            if q then
                if i == takenIndex then q.doorTaken = true else q.dealtBefore = true end
            end
        end
    end
end

-- A won fight on the run: the marked fight's errand is met, an elite room counts toward the elites goal, and
-- `tally` (the company's Combat.tally for the fight, Class.companyTally) feeds the deed goals.
function RiftQuest.noteWin(run, node, kind, tally)
    for _, q in ipairs(RiftQuest.active(run)) do
        local g = q.posting.goal
        if g.kind == "fight" and node and node.riftQuest == q.posting.id then q.met = true end
        if g.kind == "deed" and tally and (run.floor or 1) >= (g.floor or 1) then
            q.deeds = (q.deeds or 0) + (tally[g.deed] or 0)
            if q.deeds >= (g.count or 1) then q.met = true end
        end
        if g.kind == "elites" and kind == "elite" and (run.floor or 1) >= (g.floor or 1) then
            q.elites = (q.elites or 0) + 1
            if q.elites >= (g.count or RiftQuest.ELITE_GOAL) then q.met = true end
        end
    end
end

-- Where an unmet quest stands, as "3 of 8", or nil for a goal that is all-or-nothing.
function RiftQuest.progressText(q)
    local g = q and q.posting and q.posting.goal
    if not g then return nil end
    if g.kind == "deed" then return ("%d of %d"):format(math.min(q.deeds or 0, g.count or 1), g.count or 1) end
    if g.kind == "elites" then
        return ("%d of %d"):format(math.min(q.elites or 0, g.count or RiftQuest.ELITE_GOAL), g.count or RiftQuest.ELITE_GOAL)
    end
    return nil
end

-- A guardian is down on `floor`: a guardian goal there is met, and the deepest stair is recorded.
function RiftQuest.noteGuardian(player, run, floor)
    for _, q in ipairs(RiftQuest.active(run)) do
        local g = q.posting.goal
        if g.kind == "guardian" and g.floor == floor then q.met = true end
    end
    if player then player.deepestStair = math.max(player.deepestStair or 0, floor or 0) end
end

-- ---------------------------------------------------------------------------
-- Ending the run
-- ---------------------------------------------------------------------------

-- CLIMBING OUT AT A STAIR: every met quest counts 1 toward its house (approved c-alive, g-count) and an
-- unmet one is dropped (c-unmet). Returns the report the stair screen and the city read:
-- { { posting, house, opened = Quest.markOpenedStock report | nil }, ... }.
function RiftQuest.bank(player, run)
    local Quest = require("models.quest")
    local report = {}
    for _, q in ipairs(RiftQuest.active(run)) do
        if q.met then
            local house = q.posting.house
            local before = Quest.shelf(player, house)
            player.questsDone = player.questsDone or {}
            player.questsDone[house] = (player.questsDone[house] or 0) + 1
            report[#report + 1] = { posting = q.posting, house = house,
                opened = Quest.markOpenedStock(player, house, before) }
        end
    end
    if run then run.quests = {} end
    return report
end

-- A WIPE: every carried quest is lost, met or not (approved c-alive, c-wipe).
function RiftQuest.fail(run)
    local lost = RiftQuest.active(run)
    if run then run.quests = {} end
    return lost
end

-- ---------------------------------------------------------------------------
-- The shelf
-- ---------------------------------------------------------------------------

function RiftQuest.completed(player, vendorId)
    return math.min(RiftQuest.RUNG_CAP, ((player and player.questsDone) or {})[vendorId or ""] or 0)
end

-- How many more quests for `vendorId` open a row gated at `rung` (0 when it is open already).
function RiftQuest.toNext(player, vendorId, rung)
    return math.max(0, (rung or 0) - RiftQuest.completed(player, vendorId))
end

-- ---------------------------------------------------------------------------
-- Save
-- ---------------------------------------------------------------------------

local function cleanPosting(p)
    if type(p) ~= "table" or type(p.goal) ~= "table" or type(p.burden) ~= "table" or type(p.boon) ~= "table" then
        return nil
    end
    if not (RiftQuest.BURDENS[p.burden.id] and RiftQuest.BOONS[p.boon.id] and RiftQuest.LEAN[p.house]) then
        return nil
    end
    if p.goal.kind == "deed" and not RiftQuest.DEED_TEXT[p.goal.deed or ""] then return nil end
    local goal = { kind = p.goal.kind, floor = tonumber(p.goal.floor) or 1, objective = p.goal.objective,
        count = tonumber(p.goal.count), deed = p.goal.deed }
    return RiftQuest.dress({ id = tostring(p.id), house = p.house, goal = goal,
        burden = { id = p.burden.id }, boon = { id = p.boon.id }, taken = p.taken == true })
end

-- Plain data for the save: the board and the run's quests carry only ids and numbers; strings are re-dressed.
function RiftQuest.snapshotBoard(board)
    if type(board) ~= "table" then return nil end
    local out = { trip = board.trip, postings = {} }
    for _, p in ipairs(board.postings or {}) do
        out.postings[#out.postings + 1] = { id = p.id, house = p.house, goal = p.goal,
            burden = { id = p.burden.id }, boon = { id = p.boon.id }, taken = p.taken or nil }
    end
    return out
end

function RiftQuest.restoreBoard(snap)
    if type(snap) ~= "table" then return nil end
    local out = { trip = tonumber(snap.trip) or 0, postings = {} }
    for _, p in ipairs(snap.postings or {}) do
        local c = cleanPosting(p)
        if c then out.postings[#out.postings + 1] = c end
    end
    return out
end

-- The run's quests, re-dressed after a load (Descent.restore hands back descentRun.delve as saved).
function RiftQuest.restoreRun(run)
    if not (run and type(run.quests) == "table") then return end
    local out = {}
    for _, q in ipairs(run.quests) do
        local c = cleanPosting(q.posting)
        if c then
            out[#out + 1] = { posting = c, met = q.met == true, elites = tonumber(q.elites) or 0,
                deeds = tonumber(q.deeds) or nil,
                doorTaken = q.doorTaken == true or nil, dealtBefore = q.dealtBefore == true or nil }
        end
    end
    run.quests = out
end

function RiftQuest.restoreDone(snap)
    if type(snap) ~= "table" then return nil end
    local out = {}
    for _, id in ipairs(RiftQuest.HOUSES) do
        local n = tonumber(snap[id])
        if n and n > 0 then out[id] = math.floor(n) end
    end
    return next(out) and out or nil
end

return RiftQuest
