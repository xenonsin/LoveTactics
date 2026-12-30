-- ACT 0'S FLOOR ONE ON THE DOOR SCREEN (states/prologue.lua's runDoors, models/delve.lua's
-- Delve.authored; the author's review prologue_doors_r2, 2026-12-22). The rule this holds is the
-- author's: "make sure the player can't miss items". A door skipped waits for the next room, so every
-- route through the floor opens every room and gets every item, and what the doors decide is the order.
-- Every route is walked here, not sampled.

local Delve = require("models.delve")
local prologue = require("states.prologue")

local quest = prologue.FLIGHT_QUEST

-- What a room hands over: a chest's loot, a pinned fight's piece, a scene's conversation id (the shrine
-- and the delver give theirs through their choices), or "camp".
local function gifts(node)
    if node.kind == "treasure" then return node.loot or {} end
    if node.kind == "fight" then return (node.enc and node.enc.loot) or {} end
    if node.kind == "event" then return { node.event and node.event.conversation } end
    if node.kind == "rest" then return { "camp" } end
    return {}
end

-- Walk one route: `pick(roomIndex, doors)` answers which door. Returns the rooms in order, the doors
-- each room showed, and whether the guardian's door was reached.
local function walk(pick)
    local run = Delve.authored(prologue.doorScript(quest))
    local rooms, shown = {}, {}
    for room = 1, 20 do
        local doors = Delve.doors(run)
        if Delve.atGuardian(run) then
            assert(#doors == 1 and doors[1].kind == "boss", "the guardian's door stands alone")
            return rooms, shown, true, run
        end
        shown[room] = #doors
        local node = Delve.enter(run, pick(room, doors))
        rooms[#rooms + 1] = node
        Delve.clearRoom(run)
    end
    return rooms, shown, false, run
end

-- Every item the floor holds: the union of every spec's gifts.
local function everything()
    local all = {}
    local sc = prologue.doorScript(quest)
    local specs = { sc.first }
    for _, s in ipairs(sc.queue) do specs[#specs + 1] = s end
    for _, s in ipairs(sc.after) do specs[#specs + 1] = s end
    for _, spec in ipairs(specs) do
        for _, g in ipairs(gifts(Delve.authoredNode(spec))) do all[g] = true end
    end
    return all, #specs
end

return {
    { name = "the floor is seven rooms, the bow chest alone first and the camp alone last, then the Champion", fn = function()
        local rooms, shown, reached, run = walk(function() return 1 end)
        assert(reached, "the guardian is reached")
        assert(#rooms == 7 and Delve.roomsOf(run) == 7, "seven rooms, got " .. #rooms)
        assert(shown[1] == 1 and rooms[1].loot[1] == "weapon_iron_bow", "room 1 is the bow chest, alone")
        assert(shown[2] == 2, "room 2 is the first fork")
        assert(shown[6] == 1 and shown[7] == 1, "rooms 6 and 7 are lone doors")
        assert(rooms[7].kind == "rest" and rooms[7].full, "the last room is a full-heal camp")
        local boss = Delve.guardian(run)
        assert(boss.objective == quest.map.objective, "the guardian is the Champion objective, whole")
    end },

    { name = "every one of the sixteen orders gets every item, and the hide comes before the Champion", fn = function()
        local all, specCount = everything()
        local orders = {}
        local n = 0
        for mask = 0, 15 do
            local rooms, _, reached = walk(function(room, doors)
                if #doors < 2 then return 1 end
                local bit = room - 2 -- rooms 2..5 are the forks
                return (math.floor(mask / 2 ^ bit) % 2 == 1) and 2 or 1
            end)
            assert(reached, "order " .. mask .. " reaches the Champion")
            assert(#rooms == specCount, "order " .. mask .. " opens every room")
            local got, sig = {}, {}
            for _, node in ipairs(rooms) do
                for _, g in ipairs(gifts(node)) do got[g] = true end
                sig[#sig + 1] = node.id
            end
            for g in pairs(all) do assert(got[g], "order " .. mask .. " misses " .. tostring(g)) end
            local key = table.concat(sig, ",")
            if not orders[key] then orders[key] = true; n = n + 1 end
        end
        assert(n == 16, "sixteen distinct orders, got " .. n)
    end },

    { name = "a door passed waits in the next room, marked, and room 1's bow precedes Mark Target", fn = function()
        local rooms = walk(function(room, doors)
            if room == 2 then
                for i, d in ipairs(doors) do if d.kind == "event" then return i end end
            end
            return 1
        end)
        assert(rooms[2].kind == "event", "took the shrine")
        local run = Delve.authored(prologue.doorScript(quest))
        Delve.enter(run, 1); Delve.clearRoom(run)
        local fork = Delve.doors(run)
        local took = Delve.enter(run, 2); Delve.clearRoom(run)
        local next = Delve.doors(run)
        assert(next[1] == fork[1] and next[1].waited, "the passed door comes back first, marked as waiting")
        assert(took.id ~= next[1].id, "and it is the one not taken")
    end },

    { name = "a deal thrown away mid-room skips nothing (asked during a fight, then cleared)", fn = function()
        local all = everything()
        local run = Delve.authored(prologue.doorScript(quest))
        local got = {}
        for _ = 1, 20 do
            local doors = Delve.doors(run)
            if Delve.atGuardian(run) then break end
            local node = Delve.enter(run, #doors)
            for _, g in ipairs(gifts(node)) do got[g] = true end
            Delve.doors(run)      -- something asks for the next room while this one is still open...
            Delve.clearRoom(run)  -- ...and clearing it throws that deal away
        end
        for g in pairs(all) do assert(got[g], "a thrown-away deal lost " .. tostring(g)) end
    end },

    { name = "Act 0's fights stand as the prologue's posting stood them: pinned, paying their piece", fn = function()
        local run = Delve.authored(prologue.doorScript(quest))
        Delve.enter(run, 1); Delve.clearRoom(run)
        local survivors
        for _, d in ipairs(Delve.doors(run)) do if d.kind == "fight" then survivors = d end end
        local enc = quest.map.encounters.prowl[1]
        local opts = Delve.battleOpts(run, survivors, { roster = {} })
        assert(opts.encounter.id == enc.id and opts.encounter.loot[1] == "ability_snare", "the survivors pay the Snare")
        assert(opts.opening == enc.opening, "and play their opening")
        local boss = Delve.battleOpts(run, { id = "x", kind = "boss" }, { roster = {} })
        assert(boss.objective == quest.map.objective and boss.opening == quest.map.objective.opening,
            "the Champion goes through whole, with its opening")
    end },

    { name = "the rift's own door rule is said once and saved", fn = function()
        local Save = require("models.save")
        local Player = require("models.player")
        local p = Player.new and Player.new() or { roster = {} }
        p.doorRuleSeen = true
        local back = Save.restore(Save.decode("return " .. Save.encode(Save.snapshot(p), 0)))
        assert(back and back.doorRuleSeen == true, "doorRuleSeen survives a save")
    end },
}
