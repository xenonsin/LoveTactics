-- Engine pieces as choices on floor one (models/engine_offer.lua; review round wiz_r5).
local EngineOffer = require("models.engine_offer")
local QuickDelve = require("models.quick_delve")
local Delve = require("models.delve")
local Item = require("models.item")
local Character = require("models.character")

local IDS = { "character_rowan", "character_xin", "character_gyeom", "character_kaya" }

local function start(seed)
    local player = QuickDelve.start(IDS, seed)
    return player, Delve.current(player)
end

local function bodyOf(player, id)
    for _, c in ipairs(player.roster) do if c.id == id then return c end end
end

return {
    { name = "every catalogue piece is a real item, and every signature piece is in the catalogue", fn = function()
        local seen = {}
        for _, e in ipairs(EngineOffer.ENGINES) do
            for _, p in ipairs(e.pieces) do
                assert(Item.defs[p.id], p.id .. " is an item")
                assert(not seen[p.id], p.id .. " sits in one engine only")
                seen[p.id] = true
            end
        end
        for char, id in pairs(EngineOffer.SIGNATURE) do
            assert(Character.defs[char], char .. " is a body")
            assert(EngineOffer.isPiece(id), char .. "'s signature piece " .. id .. " is an engine piece")
        end
    end },

    { name = "the first moment offers each body three engines, its signature's among them, and no piece twice", fn = function()
        for seed = 1, 10 do
            local player, run = start(seed)
            local offer = EngineOffer.deal(run, player, "elite")
            assert(offer and #offer.bodies == 4, "every body is offered")
            local across = {}
            for _, body in ipairs(offer.bodies) do
                assert(#body.ids == 3, body.id .. " is offered three, got " .. #body.ids)
                local engines = {}
                for _, id in ipairs(body.ids) do
                    local e = EngineOffer.engineOf(id)
                    assert(e and not engines[e], body.id .. ": three different engines")
                    engines[e] = true
                    assert(not across[id], "no two bodies are offered " .. id)
                    across[id] = true
                end
                local sig = EngineOffer.SIGNATURE[body.id]
                local has = false
                for _, id in ipairs(body.ids) do if id == sig then has = true end end
                assert(has, body.id .. " is offered its signature piece " .. sig)
            end
        end
    end },

    { name = "a piece taken goes onto its body, and the next moment leans on that engine", fn = function()
        local player, run = start(3)
        local offer = EngineOffer.deal(run, player, "elite")
        local picks = {}
        for _, body in ipairs(offer.bodies) do picks[body.id] = EngineOffer.SIGNATURE[body.id] end
        assert(EngineOffer.answer(run, player, picks) == 4, "four pieces granted")
        assert(run.engineOffer == nil, "the offer is spent")
        local rowan = bodyOf(player, "character_rowan")
        local holds = false
        for _, item in ipairs(Character.eachItem(rowan)) do
            if item.id == "utility_relief_order" then holds = true end
        end
        assert(holds, "Rowan wears the Rampart Buckle")
        local second = EngineOffer.deal(run, player, "chest")
        assert(second and second.index == 2, "the chest is the second moment")
        local held = EngineOffer.held(player)
        for _, body in ipairs(second.bodies) do
            local mine = EngineOffer.engineOf(EngineOffer.SIGNATURE[body.id])
            local deepen, fresh = 0, 0
            for _, id in ipairs(body.ids) do
                assert(not held[id], body.id .. " is not offered a piece the company holds: " .. id)
                if EngineOffer.engineOf(id) == mine then deepen = deepen + 1 else fresh = fresh + 1 end
            end
            local left = 0
            for _, p in ipairs(EngineOffer.engine(mine).pieces) do
                if not held[p.id] and Item.defs[p.id] and require("models.spoils").depthOf(Item.defs[p.id]) <= EngineOffer.MAX_RANK then left = left + 1 end
            end
            assert(deepen == math.min(2, left), body.id .. ": two pieces of " .. mine .. " when it has them, got " .. deepen)
            assert(fresh >= 1, body.id .. ": one piece of a new engine")
        end
    end },

    { name = "a moment deals once, floor one only, and the guardian's fall deals the last", fn = function()
        local player, run = start(5)
        assert(EngineOffer.deal(run, player, "elite"), "the first elite deals")
        EngineOffer.answer(run, player, {})
        assert(EngineOffer.deal(run, player, "elite") == nil, "the second elite does not")
        run.floor = 2
        assert(EngineOffer.deal(run, player, "chest") == nil, "floor two deals no engine moment")
        run.floor = 1
        run.step = Delve.roomsOf(run)
        Delve.guardianDown(player, run)
        assert(run.engineOffer and run.engineOffer.moment == "boss", "Gula's fall deals the pick")
    end },

    { name = "the chest row's Chest never has teeth", fn = function()
        for seed = 1, 60 do
            local _, run = start(seed)
            local node = { id = "f1r9d2", kind = "treasure", row = true }
            assert(Delve.chestKind(run, node) == "plain", "seed " .. seed)
        end
    end },

    { name = "a haul never draws an engine piece the company holds", fn = function()
        local Spoils = require("models.spoils")
        local Player = require("models.player")
        local player = QuickDelve.start(IDS, 9)
        -- Shield Slam is a rank-1 Rampart payoff, in floor one's pool; hand it over, then haul.
        Player.stow(player, Item.instantiate("utility_forty_one_marks"))
        for seed = 1, 60 do
            local units = {}
            for k = 1, 4 do units[k] = { char = Character.instantiate("character_ember_newt") } end
            local s = Spoils.roll({ enemyUnits = units, floorLevel = Delve.tierOf(1), kind = "combat",
                haul = Delve.haulSpec("fight", 1, 14), player = player, day = seed })
            for _, id in ipairs(s.loot) do
                assert(id ~= "utility_forty_one_marks", "seed " .. seed .. ": a held engine piece was drawn again")
            end
        end
    end },
}
