-- A ROOT'S FIRST RUNG (2026-11-13): the day a class is unlocked it stands at level 0, and its house sells
-- what Act 0 handed the company, what the unlock itself gives, and (since 2026-12-24) the plain weapon of
-- each family, and what a companion walks in wearing (she joins at level 0, 2026-12-24) -- nothing else. All three are level 0 IN THE DATA: there is no shop-side exception
-- (Class.opensFirst is gone), so what opens on rung 0 is exactly what a level-0 body can wear.
local Class = require("models.class")
local Item = require("models.item")
local Vendor = require("models.vendor")

local function rootShelf(class) return Vendor.forClass(class) end

-- What the company owns when Act 0 ends, by blueprint id -- read off a skipped prologue, so a beat that
-- hands over a new thing is counted without this file being touched. Since 2026-12-22 there is no list
-- of these in the model (Class.ACT0_KIT is gone): every piece is level 0 and opens on rung 0 by the
-- plain rule. tests/act_zero_wearable_spec.lua holds that.
local function actZeroOwned()
    local Player = require("models.player")
    local Character = require("models.character")
    local prologue = require("states.prologue")
    local p = Player.new()
    prologue.skip(p)
    local owned = {}
    local function add(it)
        local id = type(it) == "table" and it.id or it
        if id and Item.defs[id] then owned[id] = true end
    end
    for _, c in ipairs(p.roster) do for _, it in ipairs(Character.eachItem(c)) do add(it) end end
    for _, it in ipairs(p.stash or {}) do add(it) end
    for _, it in ipairs(p.pack or {}) do add(it) end
    -- ...and every companion's starting kit: a companion joins at level 0 in every class and wears what
    -- she walks in with, so those pieces are rung 0 too (tests/act_zero_wearable_spec.lua).
    for _, def in pairs(Vendor.defs) do
        local body = def.companion and Character.instantiate(def.companion)
        if body then for _, it in ipairs(Character.eachItem(body)) do add(it) end end
    end
    return owned
end

return {
    {
        name = "a root unlocked at level 0 sells only Act 0's kit, its unlock gift and the family bases",
        fn = function()
            local bad = {}
            local act0 = actZeroOwned()
            local bases = {}
            for _, id in pairs(require("models.balance").FAMILY_BASE) do bases[id] = true end
            for class in pairs(Class.defs) do
                if Class.isRoot(class) and Class.isPlayable(class) then
                    local vendorId = rootShelf(class)
                    assert(vendorId, "no house shelves " .. class)
                    local open = {}
                    for _, row in ipairs(Vendor.stock(vendorId, 0, nil, {}, {})) do
                        if not row.locked and row.class == class then open[row.id] = true end
                    end
                    for id in pairs(open) do
                        if Class.ROOT_GIFTS[class] ~= id and not act0[id] and not bases[id] then
                            bad[#bad + 1] = class .. " opens " .. id .. " on rung 0"
                        end
                    end
                    for _, gift in ipairs({ Class.ROOT_GIFTS[class] }) do
                        if gift and Item.defs[gift] and not open[gift] then
                            bad[#bad + 1] = class .. " does not sell its gift " .. gift .. " on rung 0"
                        end
                    end
                end
            end
            table.sort(bad)
            assert(#bad == 0, table.concat(bad, "\n  "))
        end,
    },
    {
        name = "every unlock gift is level 0 in the data, so the body that unlocks the class can wear it",
        fn = function()
            local bad = {}
            for class, gift in pairs(Class.ROOT_GIFTS) do
                local def = Item.defs[gift]
                if not def then
                    bad[#bad + 1] = class .. "'s gift " .. gift .. " has no blueprint"
                elseif (def.unlockLevel or 0) ~= 0 or def.class ~= class then
                    bad[#bad + 1] = class .. "'s gift " .. gift .. " is " .. tostring(def.class)
                        .. " " .. tostring(def.unlockLevel)
                end
            end
            table.sort(bad)
            assert(#bad == 0, table.concat(bad, "\n  "))
        end,
    },
    {
        name = "the Lodge's first rung is Mark Target, beside what Act 0 carried, and Called Shot waits",
        fn = function()
            local open = {}
            for _, row in ipairs(Vendor.stock(rootShelf("hunter"), 0, nil, {}, {})) do
                if not row.locked then open[row.id] = true end
            end
            assert(open.ability_mark_target, "the hunter's gift is on sale")
            -- Called Shot was the avatar's own hunter gift until 2026-12-22; every body collects Mark
            -- Target now, so Called Shot (graded 7) opens where it was graded rather than on rung 0.
            assert(not open.ability_called_shot, "Called Shot is no longer a gift")
            assert(open.weapon_iron_longbow, "the longbow is a family base, worn at 0 (2026-12-24)")
            assert(not open.consumable_net and not open.utility_endurance,
                "the rest of the old opening rack waits for rung 2")
            local two = {}
            for _, row in ipairs(Vendor.stock(rootShelf("hunter"), 2, nil, {}, {})) do
                if not row.locked then two[row.id] = true end
            end
            assert(two.consumable_net and two.utility_endurance,
                "and opens there")
        end,
    },
}
