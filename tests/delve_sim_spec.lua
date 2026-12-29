-- Tests for tools/delve_sim.lua: one fresh save, one delve, climbing out at floor one's stair if it gets
-- that far, so it stays quick.
--
-- What is held here is the TOOL's contract, not the balance it measures: the report carries every field
-- the printout reads, the numbers are the kind they claim to be, the door policy answers the way its
-- header says, and the harness puts back every stub it swapped in -- a sim that left states.battle,
-- Player.save or Combat.FORCE_HIT replaced would quietly change every spec that runs after this one.

local DelveSim = require("tools.delve_sim")
local Combat = require("models.combat")
local Player = require("models.player")

local cached
local function result()
    if not cached then
        cached = DelveSim.simulateSave(DelveSim.SEED_BASE, 1, false, { policy = { maxFloor = 1 } })
    end
    return cached
end

return {
    { name = "one delve of one save reports every field, and sanely", fn = function()
        local battleBefore = package.loaded["states.battle"]
        local saveBefore, forceBefore, startBefore = Player.save, Combat.FORCE_HIT, Combat.startTurn
        local res = result()
        assert(res and res.runs and #res.runs == 1, "no run came back")
        local run = res.runs[1]
        for _, field in ipairs({ "ending", "floor", "battles", "wins", "fights", "rooms", "relicsTaken",
                                 "pieces", "goldStart", "goldEnd", "party", "company", "quests", "questsBanked" }) do
            assert(run[field] ~= nil, "the report has no " .. field)
        end
        local endings = { climb = true, wipe = true, crown = true, stall = true, crash = true }
        assert(endings[run.ending], "the run ended in an unknown way: " .. tostring(run.ending))
        assert(run.floor == 1, "a maxFloor=1 run left floor one: " .. tostring(run.floor))
        assert(run.battles >= 1, "a delve ended without a fight")
        assert(run.wins <= run.battles, "more wins than fights")
        assert(run.party >= 1 and run.party <= 4, "an expedition of " .. run.party)
        local known = { win = true, loss = true, ["objective lost"] = true, stall = true, crash = true }
        for _, f in ipairs(run.fights) do
            assert(known[f.result], "a fight resolved as " .. tostring(f.result))
            assert(f.turns >= 0 and f.partyTurns >= 0 and f.partyTurns <= f.turns + 1,
                "turn counts out of shape: " .. f.turns .. " / " .. f.partyTurns)
            assert(f.hpBefore >= 0 and f.hpBefore <= 1, "health share outside 0..1: " .. tostring(f.hpBefore))
        end
        -- The harness put the world back.
        assert(package.loaded["states.battle"] == battleBefore, "states.battle is still the sim's stub")
        assert(Player.save == saveBefore, "Player.save is still stubbed")
        assert(Combat.FORCE_HIT == forceBefore, "Combat.FORCE_HIT was not restored")
        assert(Combat.startTurn == startBefore, "Combat.startTurn is still the turn counter")
        assert(DelveSim.POLICY.maxFloor == nil, "the per-call policy leaked into the module's")
    end },

    { name = "the door policy: a camp when hurt, an elite when fresh, a fight dodged when low", fn = function()
        local doors = { { kind = "fight" }, { kind = "elite" }, { kind = "rest" } }
        local function kind(i) return doors[i].kind end
        assert(kind(DelveSim.pickDoor(doors, 0.40, false)) == "rest", "hurt: camp")
        assert(kind(DelveSim.pickDoor(doors, 0.95, false)) == "elite", "fresh: elite")
        assert(kind(DelveSim.pickDoor(doors, 0.95, true)) == "rest", "somebody down: camp")
        local two = { { kind = "fight" }, { kind = "treasure" } }
        assert(two[DelveSim.pickDoor(two, 0.30, false)].kind == "treasure", "low with no camp: not the fight")
        local errand = { { kind = "fight" }, { kind = "fight", riftQuest = "q1" } }
        assert(errand[DelveSim.pickDoor(errand, 0.90, false)].riftQuest, "a carried quest's door is taken")
        local seek = DelveSim.pickDoor(two, 0.10, false, { doors = "seek" })
        assert(two[seek].kind == "fight", "seek always fights")
        local avoid = DelveSim.pickDoor(two, 1, false, { doors = "avoid" })
        assert(two[avoid].kind == "treasure", "avoid takes the other door")
    end },
}
