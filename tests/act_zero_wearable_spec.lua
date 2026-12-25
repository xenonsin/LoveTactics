-- ONE EQUIP RULE, NO EXCEPTIONS (2026-12-22, the author): a body may equip a piece when its level in the
-- piece's class is at least the piece's level -- Character.canEquip, the same call the Loadout asks. Two
-- promises follow from it, and this file holds both with no waiver of any kind:
--
--   * everything Act 0 hands over can be worn by every body that walks out of it. Every one of them is
--     at class level 0, so every piece has to be level 0 -- pinned (Grade.SLOT_PINS) or split, as
--     Sweep was off Clear Out and the Acolyte's Staff off the Crozier.
--   * every companion can wear its own starting kit at the level it joins at. A piece in a grid keeps
--     working whatever the gate says (it stops the landing, not the wearing), so without this a kit
--     the body could never put back on would look fine until somebody took it off.
--
-- Both sets are READ rather than listed: what a skipped prologue leaves the company holding, and the
-- avatar, Rowan and every house's `companion` (data/vendors/). A new chest, gift or companion is covered
-- the day it lands.
local Player = require("models.player")
local Character = require("models.character")
local Item = require("models.item")
local Vendor = require("models.vendor")
local prologue = require("states.prologue")

local function gearOf(list, out, where)
    for _, it in ipairs(list or {}) do
        if type(it) == "table" and Item.defs[it.id] and it.type ~= "material" then
            out[#out + 1] = { item = it, where = where }
        end
    end
end

local function companions()
    local ids, seen = {}, {}
    local function add(id) if id and not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
    add("character_avatar")
    add("character_rowan")
    for _, def in pairs(Vendor.defs) do add(def.companion) end
    table.sort(ids)
    return ids
end

return {
    { name = "act 0 wearable: every piece Act 0 hands over can be worn by every body that leaves it", fn = function()
        local p = Player.new()
        prologue.skip(p)
        local pieces = {}
        for _, c in ipairs(p.roster) do gearOf(Character.eachItem(c), pieces, c.name .. "'s grid") end
        gearOf(p.stash, pieces, "the stash")
        gearOf(p.pack, pieces, "the bag")
        assert(#pieces > 5, "a skipped prologue left almost nothing -- the sweep is not reading Act 0")
        local bad, seen = {}, {}
        for _, entry in ipairs(pieces) do
            for _, c in ipairs(p.roster) do
                local key = entry.item.id .. "|" .. c.id
                if not seen[key] then
                    seen[key] = true
                    local ok, why = Character.canEquip(c, entry.item)
                    if not ok then bad[#bad + 1] = entry.item.id .. " (" .. entry.where .. "): " .. tostring(why) end
                end
            end
        end
        table.sort(bad)
        assert(#bad == 0, "\n  " .. table.concat(bad, "\n  "))
    end },

    { name = "act 0 wearable: every companion can wear its own starting kit at the level it joins at", fn = function()
        local ids = companions()
        assert(#ids >= 4, "found only " .. #ids .. " companions -- the collector is not reading data/vendors")
        local bad = {}
        for _, id in ipairs(ids) do
            local body = Character.instantiate(id)
            assert(body, "no blueprint for " .. id)
            for _, it in ipairs(Character.eachItem(body)) do
                local ok, why = Character.canEquip(body, it)
                if not ok then bad[#bad + 1] = id .. ": " .. tostring(why) end
            end
        end
        table.sort(bad)
        assert(#bad == 0, "\n  " .. table.concat(bad, "\n  "))
    end },

    -- NO WEAKER COPIES (2026-12-24, the author): a rung-0 piece that is a deep piece with smaller numbers
    -- was refused, so the pieces Act 0 and the companions carry are the REAL ones, pinned, or a piece
    -- with a different verb. These are the decisions the review landed on, named so a revert is loud.
    { name = "act 0 wearable: no rung-0 copy of a deep piece; the real ones are pinned instead", fn = function()
        assert(Item.defs.ability_sweep == nil, "Sweep was Clear Out smaller, and is gone")
        assert(Item.defs.weapon_acolytes_staff == nil, "the Acolyte's Staff was the Crozier smaller, and is gone")
        assert(Item.defs.ability_clear_out.unlockLevel == 0, "the village's Clear Out is pinned to 0")
        assert(Item.defs.weapon_crozier.unlockLevel == 0, "Xin's Crozier is pinned to 0")
        assert(Character.instantiate("character_xin").signatureWeapon == "weapon_crozier")
        assert(Character.instantiate("character_ren").signatureWeapon == "weapon_solvent_rod",
            "Ren's rod strips a blessing: a different verb from the Vitriol Wand's Acid")
        assert(Character.instantiate("character_clem").signatureAbility == "armor_stalkers_mantle")
        -- Cheap Shot MAKES a debuff (Blind) where Exploit Weakness pays one off.
        local cheap = Item.defs.ability_cheap_shot
        assert(cheap.description:find("Blind"), "Cheap Shot inflicts Blind")
        assert(not cheap.description:find("%%"), "and no longer scales against a debuff")
    end },
}
