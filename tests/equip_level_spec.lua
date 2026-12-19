-- Tests for THE CLASS-LEVEL EQUIP GATE (Character.canEquip, 2026-11-23).
--
-- A piece above rung 0 needs its wearer to hold that level in the piece's OWN class -- exactly that
-- class, never a parent or a crossing built on it. Consumables are exempt, a class nobody can climb
-- (Creature) asks nothing, and the gate lives beside Character.canCarry rather than inside it: canCarry
-- is how a FIGHT moves gear too (a steal, a summon's kit, an enemy's drop list), and none of those
-- bodies has climbed anything.

local Character = require("models.character")
local Class = require("models.class")
local Item = require("models.item")

-- The first blueprint that matches `want`, in id order so the pick is stable across runs.
local function first(want)
    local ids = {}
    for id, def in pairs(Item.defs) do
        if want(def) then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids[1]
end

-- A body standing at `level` in `class` and nothing anywhere else.
local function bodyAt(class, level)
    local char = Character.instantiate("character_knight")
    char.technique = { [class] = Class.classLevelCost(level) }
    return char
end

local function gatedRoot(class)
    return first(function(def)
        return def.class == class and (def.unlockLevel or 0) >= 2 and def.type ~= "consumable"
            and def.type ~= "material" and not def.race
    end)
end

return require("tests.support.unparked")({
    { name = "a piece above rung 0 needs that level in its own class", fn = function()
        local id = gatedRoot("rogue")
        assert(id, "no gated rogue piece to test with")
        local need = Item.defs[id].unlockLevel
        local item = Item.instantiate(id)
        local class, n = Character.levelRequirement(item)
        assert(class == "rogue" and n == need, "requirement read " .. tostring(class) .. " " .. tostring(n))

        local ok, why = Character.canEquip(bodyAt("rogue", need - 1), item)
        assert(not ok, id .. " landed on a rogue one level short")
        assert(why:find("needs Rogue " .. need, 1, true) and why:find("Rogue " .. (need - 1), 1, true),
            "the refusal does not name the level and the gap: " .. tostring(why))
        assert(Character.canEquip(bodyAt("rogue", need), item), id .. " refused a rogue at its level")
    end },

    { name = "exactly the item's class: another class's level does not count", fn = function()
        local id = gatedRoot("rogue")
        local need = Item.defs[id].unlockLevel
        assert(not Character.canEquip(bodyAt("mage", Class.CLASS_LEVEL_CAP), Item.instantiate(id)),
            "a capped mage wore a rogue piece")
        -- A crossing built on rogue does not stand in for it either (the author, 2026-11-23).
        assert(not Character.canEquip(bodyAt("ninja", math.max(need, 1)), Item.instantiate(id)),
            "a ninja's level stood in for rogue")
    end },

    { name = "rung 0, consumables and the Creature bucket ask nothing", fn = function()
        local fresh = bodyAt("fighter", 0)
        local opener = first(function(def)
            return (def.unlockLevel or 0) == 0 and def.class and def.type == "weapon" and not def.race
        end)
        assert(Character.canEquip(fresh, Item.instantiate(opener)), "a rung-0 piece was gated")
        local draught = first(function(def) return def.type == "consumable" and (def.unlockLevel or 0) > 0 end)
        if draught then
            assert(Character.levelRequirement(Item.instantiate(draught)) == nil, draught .. " was gated")
        end
        local claw = first(function(def) return def.class == "creature" and (def.unlockLevel or 0) > 0 end)
        if claw then
            assert(Character.levelRequirement(Item.instantiate(claw)) == nil, claw .. " was gated")
        end
    end },

    { name = "the gate is not canCarry: a fight still moves gear onto anyone", fn = function()
        local id = gatedRoot("knight")
        local fresh = bodyAt("fighter", 0)
        assert(Character.canCarry(fresh, Item.instantiate(id)), "canCarry took on the level gate")
        assert(Character.addItem(fresh, Item.instantiate(id)), "addItem refused a gated piece")
    end },
})
