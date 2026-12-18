-- WHAT A NON-FIGHT STOP IS MADE OF, shared by the quest map (states/quest_map.lua) and the parked
-- overworld (states/game.lua). Approved C3, 2026-12-17: the stops resolved inside game:openEncounter,
-- and a second copy on the map would have drifted from the first on the first change. This holds the
-- parts both hosts need and neither should own -- what a merchant stocks, what a chest holds, which
-- scene a "?" plays -- while each host keeps its own panel wiring. Pure: no love.graphics.

local Item = require("models.item")
local Spoils = require("models.spoils")
local Encounter = require("models.encounter")
local Character = require("models.character")

local Stop = {}

Stop.MERCHANT_WARES = 3

-- A merchant's shelf: priced wares off the shelf band at `deep` (a descent-shaped { floor = n }), each
-- at the underground asking price. The ROW shape game.lua's cell has always stored: { id, price, bought }.
function Stop.merchantStock(deep)
    local Descent = require("models.descent") -- lazy: descent requires half the models
    local stock = {}
    for _, id in ipairs(Spoils.shelf({ depth = Descent.depth(deep), floorLevel = Descent.floorLevel(deep),
        count = Stop.MERCHANT_WARES })) do
        stock[#stock + 1] = { id = id, price = Spoils.askingPrice(Item.defs[id].price), bought = false }
    end
    return stock
end

-- The merchant panel's "you already have" line for a ware.
function Stop.heldLine(player, entry)
    local Player = require("models.player")
    local total, stashed, worn = Player.ownedCount(player, entry.id)
    if total <= 0 then return "You have none." end
    local parts = {}
    if stashed > 0 then parts[#parts + 1] = stashed .. " on hand" end
    if worn > 0 then parts[#parts + 1] = worn .. " carried" end
    return "You have " .. total .. " already: " .. table.concat(parts, ", ") .. "."
end

local function rollComposition(def, ctx)
    local comp = def and def.composition
    if type(comp) == "function" then
        local ok, list = pcall(comp, ctx)
        if not ok then return nil end
        comp = list
    end
    return type(comp) == "table" and comp or nil
end

-- WHO LIVES ON THIS GROUND, as character ids: every body the ground's fights can field (`ctx` is an
-- Encounter.pool context). What a chest there holds is what they carry (Spoils.cache's `dropsFrom`),
-- which is the author's "each node pays the authored loot list" for a node with nobody standing on it.
function Stop.groundBodies(ctx)
    local seen, out = {}, {}
    for _, e in ipairs(Encounter.pool(ctx)) do
        if e.kind == "combat" or e.kind == "elite" then
            for _, id in ipairs(rollComposition(Encounter.get(e.id), ctx) or {}) do
                if type(id) == "string" and Character.defs[id] and not seen[id] then
                    seen[id] = true
                    out[#out + 1] = id
                end
            end
        end
    end
    table.sort(out)
    return out
end

-- What a chest on this ground holds: pieces off the ground's bodies' lists.
function Stop.cacheLoot(ctx, player, floorLevel)
    return Spoils.cache({ dropsFrom = Stop.groundBodies(ctx), player = player, floorLevel = floorLevel })
end

-- The scenes a "?" may play on this ground: event stops in the pool that carry a conversation.
function Stop.events(ctx)
    local out = {}
    for _, e in ipairs(Encounter.pool(ctx)) do
        local def = e.kind == "event" and Encounter.get(e.id)
        if def and def.conversation then
            out[#out + 1] = { id = e.id, name = def.name, conversation = def.conversation, weight = e.weight or 1 }
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

return Stop
