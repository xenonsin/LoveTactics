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
