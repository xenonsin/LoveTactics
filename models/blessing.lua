-- A BLESSED PIECE: the mirror of a curse (models/curse.lua), unparked with the free-roam rift (2026-12-29,
-- the author: "Unpark forging, cursed and blessed items, etc.").
--
-- A curse works against its bearer; a blessing works FOR it, in the same vocabulary. A blueprint under
-- data/blessings/ declares the fields an ITEM declares (`bonus`, `resist`, `maxBonus`), and the combat
-- fold sums them beside the piece's own at Combat.applyUnitPassives, as it sums a hex -- so a blessing's
-- +1 defense is the same quantity a coat's is, and there is no second balance axis.
--
-- One per piece, and a piece may wear a blessing AND a curse: the two are separate fields (`item.blessing`,
-- `item.curse`) because a rite that lifts the hex must not take the blessing with it.
--
-- Arrives two ways: a find comes out of the rift blessed now and then (Blessing.CHANCE, rolled where a find
-- is granted: Blessing.maybeBless), and the Cathedral blesses a piece for gold (Blessing.PRICE, its Bless
-- room).
local Registry = require("models.registry")

local Blessing = {}

Blessing.defs = Registry.load("data/blessings", "data.blessings")

-- What a blessing may land on: the gear a body wears, as a hex may.
Blessing.BLESSABLE = { weapon = true, armor = true, utility = true }

-- The share of finds that come out of the rift blessed, in percent.
Blessing.CHANCE = 8

-- What the Cathedral asks to bless one piece.
Blessing.PRICE = 90

function Blessing.of(item)
    if type(item) ~= "table" then return nil end
    if (item.unidentified or 0) > 0 then return nil end -- a seal withholds it, as it withholds a hex
    local id = item.blessing
    if type(id) ~= "string" then return nil end
    return Blessing.defs[id]
end

function Blessing.isBlessed(item) return Blessing.of(item) ~= nil end

function Blessing.canBless(item)
    if type(item) ~= "table" then return false end
    if not Blessing.BLESSABLE[item.type] then return false end
    if item.noSteal then return false end
    if (item.unidentified or 0) > 0 then return false end
    return not Blessing.isBlessed(item)
end

function Blessing.name(item)
    local def = Blessing.of(item)
    return def and def.name or "Blessed"
end

function Blessing.description(item)
    local def = Blessing.of(item)
    return def and def.description or ""
end

-- The blessing ids in a stable order (sorted), so a roll off a seed is reproducible.
function Blessing.ids()
    local ids = {}
    for id in pairs(Blessing.defs) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

-- Put blessing `id` (or one rolled with `rng`, a function n -> 1..n) on `item`. Returns the id, or nil.
function Blessing.bless(item, id, rng)
    if not Blessing.canBless(item) then return nil end
    if not id then
        local ids = Blessing.ids()
        if #ids == 0 then return nil end
        id = ids[(rng and rng(#ids)) or math.random(#ids)]
    end
    if not Blessing.defs[id] then return nil end
    item.blessing = id
    return id
end

-- A find, maybe blessed: Blessing.CHANCE in a hundred. `rng` is a function n -> 1..n.
function Blessing.maybeBless(item, rng)
    rng = rng or math.random
    if not Blessing.canBless(item) then return nil end
    if rng(100) > Blessing.CHANCE then return nil end
    return Blessing.bless(item, nil, rng)
end

-- Fold a piece's blessing into a unit's totals, beside its own fields (Combat.applyUnitPassives).
function Blessing.fold(item, unit, maxBonus)
    local def = Blessing.of(item)
    if not def then return end
    for stat, amount in pairs(def.bonus or {}) do unit.bonus[stat] = (unit.bonus[stat] or 0) + amount end
    for tag, amount in pairs(def.resist or {}) do unit.resist[tag] = (unit.resist[tag] or 0) + amount end
    for stat, amount in pairs(def.maxBonus or {}) do maxBonus[stat] = (maxBonus[stat] or 0) + amount end
end

-- Every unblessed piece the company could take to the Cathedral: each body's grid, then the stash (the
-- order and shape of Curse.kit, so the two rooms list alike).
function Blessing.kit(player)
    local Character = require("models.character")
    local out = {}
    for _, char in ipairs((player and player.roster) or {}) do
        for _, item in ipairs(Character.eachItem(char)) do
            if Blessing.canBless(item) then out[#out + 1] = { char = char, item = item } end
        end
    end
    for _, item in ipairs((player and player.stash) or {}) do
        if Blessing.canBless(item) then out[#out + 1] = { char = nil, item = item } end
    end
    return out
end

-- The Cathedral's rite: pay the price, bless the piece. Returns the blessing's id, or nil and why.
function Blessing.buy(player, item, rng)
    if not Blessing.canBless(item) then return nil, "cannot be blessed" end
    local Player = require("models.player")
    if not Player.spendGold(player, Blessing.PRICE) then return nil, "not enough gold" end
    return Blessing.bless(item, nil, rng)
end

return Blessing
