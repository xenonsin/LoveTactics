-- AN ITEM'S ROLE IN A BUILD, AND WHAT A RUN READS OFF IT (2026-12-29, review round wiz_r6, every row approved
-- as written). The loot is no longer ranked by power but by how vital a piece is to a build:
--
--   c-run-rank   "The run reads its own rank field, worked out from the role, and leaves the item's shelf
--                 rank alone." -- BuildRole.runRank. Spoils.depthOf (the shelf) is untouched.
--   c-ranks      engine build-ups and grid pieces 0-3; multipliers and payoffs 2-7; works-alone pieces,
--                abilities and weapons keep their rank; stat pieces 8-15.
--   c-weights    stat pieces, plain weapons and works-alone pieces 1; abilities and effect weapons 1;
--                engine build-up and grid pieces 1/2; multipliers and payoffs 1/4.
--   c-roots-first  the seven root classes first (what the Quick Delve cast draws from), then the
--                disciplines -- so a discipline's piece still reads its shelf rank at full weight.
--
-- Read by the delve's haul (Spoils' drops-only drawer, when a rank window is given) and by the
-- `. build-roles` report. A role the rows do not name (a consumable, an engine's twist) keeps its rank
-- and full weight.
local Item = require("models.item")
local EngineOffer = require("models.engine_offer")

local BuildRole = {}

-- The rank window a role's pieces are spread over, the shelf rank (0..cap) laid onto it in order.
BuildRole.RANKS = {
    ["engine:build-up"] = { 0, 3 },
    ["engine:grid"] = { 0, 3 },
    ["engine:multiplier"] = { 2, 7 },
    ["engine:payoff"] = { 2, 7 },
    ["stat piece"] = { 8, 15 },
}

BuildRole.WEIGHTS = {
    ["engine:build-up"] = 1 / 2,
    ["engine:grid"] = 1 / 2,
    ["engine:multiplier"] = 1 / 4,
    ["engine:payoff"] = 1 / 4,
}

local function effectful(def)
    return (def.traits and #def.traits > 0) or def.aura or def.charge or def.rules or def.openingBoon
        or def.statusImmunity or def.immune or def.encounterCleared or def.gatherCharge or def.relay
        or def.curseWard or def.haulBonus or def.manaShield or def.healthReserve or def.waitBehavior
        or def.moveBehavior or def.trail or def.incense
end

local pieceRole
local function roleInCatalogue(id)
    if not pieceRole then
        pieceRole = {}
        for _, e in ipairs(EngineOffer.ENGINES) do
            for _, p in ipairs(e.pieces) do pieceRole[p.id] = p.role end
        end
    end
    return pieceRole[id]
end

-- engine:<role> | consumable | ability | weapon | plain weapon | works alone | stat piece
function BuildRole.of(id, def)
    def = def or Item.defs[id]
    if not def then return nil end
    local role = roleInCatalogue(id)
    if role then return "engine:" .. role end
    if def.type == "consumable" then return "consumable" end
    if def.type == "ability" then return "ability" end
    if def.type == "weapon" then return effectful(def) and "weapon" or "plain weapon" end
    return effectful(def) and "works alone" or "stat piece"
end

-- Does the role table speak for this piece yet? Only a root class's, for now (c-roots-first).
function BuildRole.applies(def)
    return def ~= nil and require("models.class").isRoot(def.class)
end

-- THE RANK A RUN DRAWS THIS PIECE AT. A root-class piece in a named role is laid onto its role's window
-- by its shelf rank, so two build-ups keep their order inside 0-3; everything else answers its shelf rank.
function BuildRole.runRank(id, def)
    def = def or Item.defs[id]
    if not def then return math.huge end
    local Spoils = require("models.spoils")
    local shelf = Spoils.depthOf(def)
    if not BuildRole.applies(def) then return shelf end
    local band = BuildRole.RANKS[BuildRole.of(id, def)]
    if not band then return shelf end
    local cap = require("models.class").CLASS_LEVEL_CAP
    local lo, hi = band[1], band[2]
    local s = math.max(0, math.min(cap, shelf))
    return lo + math.floor(s * (hi - lo + 1) / (cap + 1))
end

-- How often the haul draws this piece against the others at its rank (1 = an ordinary piece).
function BuildRole.weight(id, def)
    def = def or Item.defs[id]
    if not BuildRole.applies(def) then return 1 end
    return BuildRole.WEIGHTS[BuildRole.of(id, def)] or 1
end

return BuildRole
