-- The free-roam town's keepers (models/keeper.lua): each house card reads its keeper's job, and stays a
-- locked plate until the company has found something that keeper works on.

local Player = require("models.player")
local Building = require("models.building")
local Offer = require("models.offer")
local Keeper = require("models.keeper")

local function card(player, id)
    for _, b in ipairs(Building.list(player)) do
        if b.id == id then return b end
    end
    return nil
end

local function open(player, id) local b = card(player, id); return b ~= nil and not b.locked end

local function roomOpen(player, houseId, answer)
    return Offer.openSet(player, Building.defs[houseId])[answer] == true
end

-- A rift run in progress, as far as the find seams care: finds go to the bag.
local function underground(player) player.descentRun = { entry = { stash = {} } } end

return {
    {
        name = "every house card is named for its keeper's job",
        fn = function()
            assert(Offer.FIELD_TOWN, "this spec is about the free-roam town")
            local p = Player.new()
            for id, job in pairs(Keeper.JOB) do
                local b = card(p, id)
                assert(b, id .. " is on the board")
                assert(b.name == job, id .. " should read " .. job .. ", got " .. tostring(b.name))
            end
        end,
    },
    {
        name = "every room has a trigger, and every trigger names a real room",
        fn = function()
            local answers = {}
            for id, def in pairs(Building.defs) do
                if def.offers and #def.offers > 0 then
                    assert(Keeper.JOB[id], id .. " keeps rooms but has no keeper's job")
                end
                for _, offer in ipairs(def.offers or {}) do
                    answers[offer.answer] = true
                    if offer.answer ~= "shelf" then
                        assert(Keeper.GATE[offer.answer], id .. "'s " .. offer.answer .. " room opens on nothing")
                    end
                end
            end
            for answer in pairs(Keeper.GATE) do
                assert(answers[answer], "Keeper.GATE names a room no house has: " .. answer)
            end
        end,
    },
    {
        name = "a fresh company finds every keeper locked and the Rift and Armory open",
        fn = function()
            local p = Player.new()
            for id in pairs(Keeper.JOB) do
                assert(not open(p, id), id .. " should wait for something to bring it")
            end
            assert(open(p, "the_gate") and open(p, "armory"), "the stair and the Armory are always open")
        end,
    },
    {
        name = "the Merchant opens after the first delve",
        fn = function()
            local p = Player.new()
            assert(not open(p, "undercroft"))
            p.tripsCounted = 1
            assert(open(p, "undercroft"), "one counted trip home opens the market")
            assert(roomOpen(p, "undercroft", "counter"))
        end,
    },
    {
        name = "salvage found underground opens the Blacksmith; coin and town grants do not",
        fn = function()
            local p = Player.new()
            Player.addMaterial(p, "material_iron_scrap", 2)
            assert(not open(p, "bastion"), "stock handed over in town is not a find")
            underground(p)
            Player.addMaterial(p, "material_gold", 10)
            assert(not open(p, "bastion"), "coin is not forging stock")
            Player.addMaterial(p, "material_iron_scrap", 1)
            p.descentRun = nil
            assert(open(p, "bastion") and roomOpen(p, "bastion", "forge"), "salvage opens the forge, and it stays")
        end,
    },
    {
        name = "an injury opens the Priest's mending, and only that room",
        fn = function()
            local p = Player.new()
            Keeper.notice(p, "salvage") -- unrelated fact, to show rooms open one by one
            assert(not open(p, "cathedral"))
            p.flags = p.flags or {}
            local Injury = require("models.injury")
            local stub = Injury.everInjured
            Injury.everInjured = function() return true end
            local ok, err = pcall(function()
                assert(open(p, "cathedral"), "somebody hurt opens the Priest")
                assert(roomOpen(p, "cathedral", "mend"))
                assert(not roomOpen(p, "cathedral", "bless"), "bless waits for a blessed find")
            end)
            Injury.everInjured = stub
            if not ok then error(err, 0) end
        end,
    },
    {
        name = "the first floor boss opens the Innkeeper and the Arena Master",
        fn = function()
            local p = Player.new()
            assert(not open(p, "hunters_lodge") and not open(p, "colosseum"))
            p.fieldBeaten = 1
            assert(open(p, "hunters_lodge") and roomOpen(p, "hunters_lodge", "supper") and roomOpen(p, "hunters_lodge", "hire"))
            assert(open(p, "colosseum") and roomOpen(p, "colosseum", "duel"))
        end,
    },
    {
        name = "a saved Stray Delver opens the hiring desk before the supper",
        fn = function()
            local p = Player.new()
            Keeper.notice(p, "delver")
            assert(roomOpen(p, "hunters_lodge", "hire"))
            assert(not roomOpen(p, "hunters_lodge", "supper"))
        end,
    },
    {
        name = "an ability found in the rift opens the Scholar's study; an elite opens the bestiary",
        fn = function()
            local p = Player.new()
            Player.grantItem(p, "ability_aegis")
            assert(not open(p, "arcanum"), "an ability handed over in town is not a find")
            underground(p)
            Player.grantItem(p, "ability_aegis", 0)
            p.descentRun = nil
            assert(roomOpen(p, "arcanum", "study"))
            assert(not roomOpen(p, "arcanum", "bestiary"))
            Keeper.notice(p, "elite")
            assert(roomOpen(p, "arcanum", "bestiary"))
        end,
    },
    {
        name = "a noticed fact is one-way and rides the save's flags",
        fn = function()
            local p = Player.new()
            assert(Keeper.notice(p, "blessed") == true)
            assert(Keeper.notice(p, "blessed") == false, "stamped once")
            assert(p.flags.keeper_blessed == true, "kept in player.flags, which the save writes")
            assert(roomOpen(p, "cathedral", "bless"))
        end,
    },
}
