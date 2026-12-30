-- A BLESSED PIECE (models/blessing.lua): the mirror of a curse. It lands on gear, folds its item fields
-- into the bearer's totals, survives a save, comes out of the rift on a share of finds, and the Cathedral
-- sells one.
local Blessing = require("models.blessing")
local Item = require("models.item")
local Player = require("models.player")
local Character = require("models.character")
local Save = require("models.save")
local Building = require("models.building")

local function sword() return Item.instantiate("weapon_iron_sword") end

return {
    { name = "there are blessings, each declaring item fields", fn = function()
        local n = 0
        for id, def in pairs(Blessing.defs) do
            n = n + 1
            assert(def.name and def.description, id .. " names itself")
            assert(def.bonus or def.resist or def.maxBonus, id .. " gives something")
        end
        assert(n >= 5)
    end },

    { name = "gear takes one blessing, and a draught takes none", fn = function()
        local s = sword()
        assert(Blessing.canBless(s))
        assert(Blessing.bless(s, "blessing_steady_hand") == "blessing_steady_hand")
        assert(Blessing.isBlessed(s) and not Blessing.canBless(s), "one blessing a piece")
        local potion = Item.instantiate("consumable_healing_potion")
        assert(not Blessing.canBless(potion))
    end },

    { name = "a blessing folds into the bearer's totals beside the piece's own", fn = function()
        local s = sword()
        Blessing.bless(s, "blessing_the_warding")
        local unit = { bonus = {}, resist = {} }
        local maxBonus = {}
        Blessing.fold(s, unit, maxBonus)
        assert(unit.bonus.defense == 1 and unit.bonus.magicDefense == 1)
        local w = sword()
        Blessing.bless(w, "blessing_deep_well")
        Blessing.fold(w, unit, maxBonus)
        assert(maxBonus.mana == 10)
    end },

    { name = "a blessing survives a save", fn = function()
        local p = Player.new()
        local s = sword()
        Blessing.bless(s, "blessing_light_step")
        p.stash = { s }
        local q = Save.restore(Save.snapshot(p))
        local found
        for _, item in ipairs(q.stash or {}) do if item.id == "weapon_iron_sword" then found = item end end
        assert(found and found.blessing == "blessing_light_step")
    end },

    { name = "about one find in twelve comes out blessed, off a seeded roll", fn = function()
        local n, blessed = 400, 0
        for i = 1, n do
            local rng = require("models.combat").newRandom(i * 7919)
            if Blessing.maybeBless(sword(), rng) then blessed = blessed + 1 end
        end
        local share = blessed / n * 100
        assert(share > Blessing.CHANCE * 0.4 and share < Blessing.CHANCE * 1.8, "share " .. share)
    end },

    { name = "the Cathedral sells a blessing for gold", fn = function()
        local p = Player.new()
        p.gold = Blessing.PRICE + 5
        local s = sword()
        assert(Blessing.buy(p, s), "bought")
        assert(p.gold == 5 and Blessing.isBlessed(s))
        local poor = Player.new()
        poor.gold = 0
        assert(not Blessing.buy(poor, sword()), "a short purse buys nothing")
        local has = false
        for _, o in ipairs(Building.defs.cathedral.offers) do if o.answer == "bless" then has = true end end
        assert(has, "the Cathedral has a Bless room")
    end },
}
