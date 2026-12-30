-- The quick delve: a no-persistence test run of the condensed rift (models/quick_delve.lua).
local QuickDelve = require("models.quick_delve")
local Player = require("models.player")
local Save = require("models.save")
local Delve = require("models.delve")
local Descent = require("models.descent")
local State = require("states")

local IDS = { "character_rowan", "character_xin", "character_gyeom", "character_kaya" }

return {
    { name = "a quick run seats the four picked and no avatar, all at level 1", fn = function()
        local player = QuickDelve.start(IDS, 4242)
        assert(player.descentRun and player.descentRun.delve, "the run has begun")
        local party = Descent.party(player.descentRun, player)
        assert(#party == 4, "four walk, got " .. #party)
        for i, id in ipairs(IDS) do
            assert(party[i].id == id, "seat " .. i .. " is " .. id .. ", got " .. tostring(party[i].id))
        end
        for _, char in ipairs(player.roster) do
            assert((char.level or 1) == 1, char.id .. " is level " .. tostring(char.level))
        end
        assert(#player.roster == 4, "only the company is on the roster, got " .. #player.roster)
    end },

    { name = "every body starts with its signature piece, one weapon and one class ability", fn = function()
        local Character = require("models.character")
        local Item = require("models.item")
        local player = QuickDelve.newPlayer(QuickDelve.CAST, 7)
        assert(#player.roster == #QuickDelve.CAST, "the whole cast built")
        for _, char in ipairs(player.roster) do
            local kit = QuickDelve.KIT[char.id]
            assert(kit, char.id .. " has a kit")
            local sig = Character.defs[char.id].signatureAbility
            local weapons, classAbilities, held = 0, 0, {}
            for _, item in ipairs(Character.eachItem(char)) do
                local def = Item.defs[item.id]
                held[item.id] = true
                if def.type == "weapon" then weapons = weapons + 1 end
                if def.type == "ability" and item.id ~= sig then
                    assert(def.class == char.class, char.id .. "'s " .. item.id .. " is a " .. tostring(def.class) .. " ability, not " .. tostring(char.class))
                    classAbilities = classAbilities + 1
                end
                assert(def.type ~= "consumable", char.id .. " starts with no consumables: " .. item.id)
                assert(item.id == sig or item.id == kit.weapon or item.id == kit.ability or def.bound,
                    char.id .. " carries something off its kit: " .. item.id)
            end
            assert(held[sig] and held[kit.weapon] and held[kit.ability], char.id .. " is missing a kit piece")
            assert(weapons == 1, char.id .. " starts with one weapon, got " .. weapons)
            assert(classAbilities == 1, char.id .. " starts with one class ability, got " .. classAbilities)
        end
    end },

    { name = "a quick run deals no Stranger: the whole cast was at the fire", fn = function()
        for seed = 1, 10 do
            local player = QuickDelve.start(IDS, seed)
            assert(Delve.current(player).companion == nil, "seed " .. seed .. " dealt a companion")
        end
    end },

    { name = "the run starts with nothing but the kit: no gold, empty bag and stash", fn = function()
        local player = QuickDelve.start(IDS, 7)
        assert((player.gold or 0) == 0, "no purse, got " .. tostring(player.gold))
        assert(#(rawget(player, "stash") or {}) == 0, "the prologue's finds are gone")
        assert(#(rawget(player, "pack") or {}) == 0, "the bag starts empty")
    end },

    { name = "nothing is written while a quick run's player is active", fn = function()
        local player = QuickDelve.start(IDS, 9)
        local writes = 0
        local real = Save.write
        Save.write = function() writes = writes + 1 end
        local was = Player.active
        Player.active = player
        local ok, err = pcall(Player.save)
        Player.active = was
        Save.write = real
        assert(ok, err)
        assert(writes == 0, "Player.save wrote " .. writes .. " time(s)")
    end },

    { name = "a wipe reads back as the floor the company fell on", fn = function()
        local player = QuickDelve.start(IDS, 11)
        assert(QuickDelve.result(player) == nil, "no result while the run is under way")
        local run = Delve.current(player)
        Delve.wipe(player, run, {})
        local res = QuickDelve.result(player)
        assert(res and res.wiped and res.floor == 1, "wiped on floor 1")
    end },

    { name = "State.reroute may answer another state for the one asked for", fn = function()
        local a, b = {}, { entered = 0 }
        function b.enter(self) self.entered = self.entered + 1 end
        local was, cur = State.reroute, State.current
        State.reroute = function(s) if s == a then return b end end
        local ok, err = pcall(State.switch, a)
        State.reroute = was
        local landed = State.current
        State.current = cur
        assert(ok, err)
        assert(landed == b and b.entered == 1, "the switch landed on the reroute's answer")
    end },
}
