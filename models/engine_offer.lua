-- ENGINE PIECES AS CHOICES (2026-12-29, review round wiz_r5, every row approved as written). A build in a
-- run needs its engine (docs/engines.md: a build-up, a multiplier and a payoff), and every engine's pieces
-- sit at rank 5 to 9 -- above anything floor one's hauls can reach. So floor one hands them out at three
-- MOMENTS (Delve.ENGINE_MOMENTS): the first elite beaten, the room-9 Chest and the guardian. At each, every
-- body in the company picks ONE of three engine pieces (the author: "Let the engine pieces be choices so
-- the player can choose which direction to build"):
--
--   * the first moment offers the body's SIGNATURE piece -- the one approved per body in round wiz_r4,
--     matched to what its signature item already does -- beside pieces of two other engines;
--   * the later moments LEAN on what was taken: two pieces of an engine the body already holds a piece
--     of, and one of a new engine, as Spire offers cards that fit the deck and one that turns it.
--
-- The pieces are the real items at their real ranks. Every body wears every item
-- (Character.EQUIP_GATE_PARKED), so an offer may cross any shelf. A piece anybody in the company holds
-- (grids or bag) is never offered again, and never drawn into a haul either (Spoils' dropsOnlyDrawer asks
-- EngineOffer.isPiece): two Rampart Buckles do nothing one does not.
--
-- Headless: the state opens ui/panels/engine_pick.lua over `run.engineOffer`; tests/engine_offer_spec.lua.
local Item = require("models.item")

local EngineOffer = {}

-- THE CATALOGUE, read off docs/engines.md's tables (the engines and the leaves that compound them). A
-- piece's `role` is what it does in its engine; the offer reads only the engine. Pieces above MAX_RANK
-- stay out of the offers (they are deep-floor finds), so a floor-one pick never hands over a rank-13 piece.
EngineOffer.MAX_RANK = 9
EngineOffer.ENGINES = {
    { id = "bloodletting", name = "Bloodletting", pieces = {
        { id = "utility_serrated_whetstone", role = "grid" },
        { id = "ability_widen_the_wound", role = "multiplier" },
        { id = "ability_exsanguinate", role = "payoff" },
        { id = "utility_opportunists_charm", role = "twist" },
    } },
    { id = "tempo", name = "Tempo", pieces = {
        { id = "utility_afterimage_cloak", role = "multiplier" },
        { id = "ability_omnislash", role = "payoff" },
        { id = "utility_whetted_edge", role = "grid" },
        { id = "ability_coup_droit", role = "payoff" },
        { id = "ability_harrying_strike", role = "twist" },
    } },
    { id = "blood", name = "Blood Price", pieces = {
        { id = "ability_red_tithe", role = "payoff" },
        { id = "utility_scab", role = "payoff" },
        { id = "utility_butchers_tally", role = "payoff" },
        { id = "utility_wound_gift", role = "grid" },
    } },
    { id = "reaper", name = "Reaper", pieces = {
        { id = "utility_reapers_ledger", role = "grid" },
        { id = "ability_carrion_mark", role = "payoff" },
    } },
    { id = "storm", name = "Storm Vessel", pieces = {
        { id = "utility_resonance_prism", role = "grid" },
        { id = "utility_deep_vessel", role = "multiplier" },
        { id = "utility_focus_stone", role = "multiplier" },
        { id = "ability_jolt", role = "payoff" },
    } },
    { id = "overflow", name = "Overflow", pieces = {
        { id = "armor_warding_chasuble", role = "multiplier" },
        { id = "utility_reliquary_of_tallies", role = "payoff" },
        { id = "ability_judgement", role = "payoff" },
        { id = "utility_votive_flame", role = "payoff" },
        { id = "utility_overflowing_cup", role = "payoff" },
        { id = "ability_aegis_of_plenty", role = "twist" },
    } },
    { id = "rampart", name = "Rampart", pieces = {
        { id = "utility_relief_order", role = "grid" },
        { id = "utility_closed_entry", role = "multiplier" },
        { id = "ability_entrench", role = "multiplier" },
        { id = "utility_forty_one_marks", role = "payoff" },
    } },
    { id = "reactions", name = "Reactions", pieces = {
        { id = "armor_reagent_vest", role = "grid" },
        { id = "consumable_oil_flask", role = "build-up" },
        { id = "weapon_arc_rod", role = "payoff" },
        { id = "utility_reactive_salts", role = "twist" },
    } },
    { id = "grid", name = "Grid jokers", pieces = {
        { id = "utility_mirror_shard", role = "grid" },
        { id = "utility_quickened_sigil", role = "grid" },
        { id = "utility_keystone", role = "grid" },
    } },
}

-- THE SIGNATURE PIECE per body (round wiz_r4, all seven approved as written): the engine its signature
-- item already leans toward. A body not named here (the avatar, a hire) gets three engines at random.
EngineOffer.SIGNATURE = {
    character_rowan = "utility_relief_order",          -- Sworn Aegis is hit for an ally: Rampart
    character_xin = "armor_warding_chasuble",          -- the Kept Trust counts heals: Overflow
    character_gyeom = "utility_resonance_prism",       -- the Ledger waits for one strike: Storm Vessel
    character_kaya = "utility_reapers_ledger",         -- the horn roots foes to kill: Reaper
    character_clem = "utility_serrated_whetstone",     -- Borrowed Time is a dagger on the wounded: Bloodletting
    character_ren = "armor_reagent_vest",              -- Reactions
    character_saber = "utility_afterimage_cloak",      -- Tempo
}

EngineOffer.PER_BODY = 3

local engineOfPiece, engineById = {}, {}
for _, e in ipairs(EngineOffer.ENGINES) do
    engineById[e.id] = e
    for _, p in ipairs(e.pieces) do engineOfPiece[p.id] = e.id end
end

-- The engine a piece belongs to, or nil when it is not an engine piece.
function EngineOffer.engineOf(id) return engineOfPiece[id] end
function EngineOffer.isPiece(id) return engineOfPiece[id] ~= nil end
function EngineOffer.engine(id) return engineById[id] end

local function rankOf(id)
    local def = Item.defs[id]
    if not def then return math.huge end
    return require("models.spoils").depthOf(def)
end

local function offerable(id, held)
    return Item.defs[id] ~= nil and not held[id] and rankOf(id) <= EngineOffer.MAX_RANK
end

-- Every item id the company holds: every roster body's grid and the bag.
function EngineOffer.held(player)
    local Character = require("models.character")
    local held = {}
    for _, char in ipairs((player and player.roster) or {}) do
        for _, item in ipairs(Character.eachItem(char)) do held[item.id] = true end
    end
    for _, item in ipairs((player and player.pack) or {}) do
        if type(item) == "table" and item.id then held[item.id] = true end
    end
    return held
end

-- The engines a body holds a piece of, in a stable order.
local function enginesHeldBy(char)
    local Character = require("models.character")
    local seen, list = {}, {}
    for _, item in ipairs(Character.eachItem(char)) do
        local e = engineOfPiece[item.id]
        if e and not seen[e] then seen[e] = true; list[#list + 1] = e end
    end
    table.sort(list)
    return list
end

-- A seeded rng (1..n) for one body at one moment, so a resumed run deals the same three.
local function rngFor(seed, salt)
    local h = (tonumber(seed) or 0) % 2147483647
    for i = 1, #salt do h = (h * 31 + salt:byte(i)) % 2147483647 end
    if h == 0 then h = 1 end
    return function(n)
        h = (h * 48271) % 2147483647
        return (h % n) + 1
    end
end

local function shuffle(list, rng)
    for i = #list, 2, -1 do
        local j = rng(i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

-- The pieces of engine `e` still offerable, shuffled.
local function piecesOf(e, held, rng)
    local out = {}
    for _, p in ipairs(engineById[e].pieces) do
        if offerable(p.id, held) then out[#out + 1] = p.id end
    end
    return shuffle(out, rng)
end

-- Up to `n` pieces, one from each of `n` engines not in `skip`.
local function fromNewEngines(n, skip, held, rng)
    local engines = {}
    for _, e in ipairs(EngineOffer.ENGINES) do
        if not skip[e.id] then engines[#engines + 1] = e.id end
    end
    shuffle(engines, rng)
    local out = {}
    for _, e in ipairs(engines) do
        if #out >= n then break end
        local p = piecesOf(e, held, rng)[1]
        if p then out[#out + 1] = p; skip[e] = true end
    end
    return out
end

-- WHAT A BODY HAS FIRST CALL ON at moment `index`: at the first moment its signature piece; at a later one
-- up to two pieces of an engine it already holds a piece of (lean on what was taken). Dealt for every body
-- before anybody's fresh pieces, so another body's "new engine" can never take the piece this one deepens.
local function priorityFor(char, index, held, rng)
    local mine = enginesHeldBy(char)
    if index <= 1 or #mine == 0 then
        local sig = EngineOffer.SIGNATURE[char.id]
        if index <= 1 and sig and offerable(sig, held) then return { sig } end
        return {}
    end
    local deepen = {}
    for _, e in ipairs(mine) do
        for _, p in ipairs(piecesOf(e, held, rng)) do deepen[#deepen + 1] = p end
    end
    local out = {}
    for i = 1, math.min(2, #deepen) do out[i] = deepen[i] end
    return out
end

-- The engines a body's offer must not repeat: those of its first-call pieces and those it already holds.
local function skipFor(char, first)
    local skip = {}
    for _, e in ipairs(enginesHeldBy(char)) do skip[e] = true end
    for _, id in ipairs(first) do skip[engineOfPiece[id]] = true end
    return skip
end

-- The three pieces offered to `char` at moment number `index` (1 = the first), on its own: its first-call
-- pieces, then pieces of new engines. `held` is what nobody may be offered. EngineOffer.deal deals a whole
-- company in two passes instead, so no two bodies are offered the same piece.
function EngineOffer.choicesFor(char, index, held, seed)
    local rng = rngFor(seed, (char.id or "body") .. "#" .. tostring(index))
    local out = priorityFor(char, index, held, rng)
    for _, p in ipairs(fromNewEngines(EngineOffer.PER_BODY - #out, skipFor(char, out), held, rng)) do
        out[#out + 1] = p
    end
    return out
end

-- DEAL THE OFFER for `moment` ("elite", "chest" or "boss") on the run's floor, once. Writes
-- `run.engineOffer = { moment, index, bodies = { { id = charId, ids = {...} } } }` and returns it; nil
-- when the floor deals no such moment, it was dealt already, or nobody can be offered anything.
function EngineOffer.deal(run, player, moment)
    if not (run and player) or run.script then return nil end
    local Delve = require("models.delve")
    local moments = Delve.ENGINE_MOMENTS[run.floor]
    if not (moments and moments[moment]) then return nil end
    run.engineMoments = run.engineMoments or {}
    local key = tostring(run.floor) .. ":" .. moment
    if run.engineMoments[key] then return nil end
    run.engineMoments[key] = true
    run.engineIndex = (run.engineIndex or 0) + 1
    local index = run.engineIndex
    local held = EngineOffer.held(player)
    local party = Delve.party(run, player)
    -- PASS ONE, first call: every body's signature (or deepening) pieces, set aside before anybody is dealt
    -- a fresh one. A body's own rng, so a resumed run deals the same.
    local rngs, firsts = {}, {}
    for i, char in ipairs(party) do
        rngs[i] = rngFor(run.seed, (char.id or "body") .. "#" .. tostring(index))
        firsts[i] = priorityFor(char, index, held, rngs[i])
        for _, id in ipairs(firsts[i]) do held[id] = true end
    end
    -- PASS TWO: each body's offer filled out with pieces of engines new to it.
    local bodies = {}
    for i, char in ipairs(party) do
        local ids = {}
        for _, id in ipairs(firsts[i]) do ids[#ids + 1] = id end
        for _, p in ipairs(fromNewEngines(EngineOffer.PER_BODY - #ids, skipFor(char, ids), held, rngs[i])) do
            ids[#ids + 1] = p
            held[p] = true
        end
        if #ids > 0 then bodies[#bodies + 1] = { id = char.id, ids = ids } end
    end
    if #bodies == 0 then return nil end
    run.engineOffer = { moment = moment, index = index, bodies = bodies }
    return run.engineOffer
end

-- ANSWER the waiting offer. `picks` maps a body's id to the piece it took (or nil: it took nothing). Each
-- piece goes into that body's grid, or the bag when the grid is full. Returns the number granted.
function EngineOffer.answer(run, player, picks)
    local offer = run and run.engineOffer
    if not offer then return 0 end
    local Character = require("models.character")
    local Player = require("models.player")
    local granted = 0
    for _, body in ipairs(offer.bodies) do
        local id = picks and picks[body.id]
        local ok = false
        for _, c in ipairs(body.ids) do if c == id then ok = true end end
        if ok then
            local item = Item.instantiate(id)
            local char
            for _, c in ipairs(player.roster or {}) do if c.id == body.id then char = c end end
            if not (char and Character.addItem(char, item)) then Player.stow(player, item) end
            granted = granted + 1
        end
    end
    run.engineOffer = nil
    return granted
end

return EngineOffer
