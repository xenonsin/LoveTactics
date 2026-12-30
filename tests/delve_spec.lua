-- THE CONDENSED RIFT (docs/rift.md, models/delve.lua): eight floors of rooms picked by doors, the guardian
-- at the end of each, climbing out only at a stair, relics back, the generals' lines picked per meeting.

local Delve = require("models.delve")
local BossLines = require("models.boss_lines")
local Descent = require("models.descent")
local Player = require("models.player")
local Character = require("models.character")
local Relic = require("models.relic")
local Save = require("models.save")
local Building = require("models.building")

local function company(seed)
    local p = Player.new()
    p.seed = seed or 99
    p.descentRun = nil
    p.roster = { Character.instantiate("character_avatar"), Character.instantiate("character_knight"),
        Character.instantiate("character_priest"), Character.instantiate("character_archer") }
    return p
end

local function delve(seed)
    local p = company(seed)
    local d = Delve.begin(p, seed or 7)
    return p, d.delve, d
end

local function count(t) local n = 0 for _ in pairs(t or {}) do n = n + 1 end return n end

return {
    { name = "the rift is the live mode, behind the Rift's card, and the board's card is gone", fn = function()
        assert(Delve.ON == true, "the stair opens a delve")
        assert(Building.defs.the_gate and Building.defs.the_gate.state == "gate", "the Rift is on the plaza")
        assert(Building.defs.quest_board == nil, "the Quest Board's card is parked")
        assert(Relic.PARKED == false, "relics are back")
    end },

    { name = "eight floors on the old axis: circle N at its general's tier, floor one at tier 1, the Crown at the bottom", fn = function()
        assert(Delve.FLOORS == 8, "eight floors")
        for f = 1, 7 do
            assert(Delve.bossTierOf(f) == f * 2, "floor " .. f .. "'s circle is read at tier " .. (f * 2))
            assert(Descent.isGeneralFloor(Delve.bossTierOf(f)), "floor " .. f .. "'s guardian is its circle's general")
            local want = f == 1 and 1 or f * 2
            assert(Delve.tierOf(f) == want, "floor " .. f .. " is as hard as tier " .. want)
            assert(Delve.floorOfTier(Delve.tierOf(f)) == f, "floor " .. f .. " round-trips")
        end
        -- Floor one is as hard as the old tier 1 and still belongs to circle one's general.
        local run = Delve.newState(5)
        local view = Delve.view(run)
        assert(view.tier == 1 and view.posting.bossTier == 2, "floor one: tier 1, the general's circle")
        local boss = Delve.guardian(run)
        assert(boss and boss.name and #boss.composition > 0, "floor one has a guardian")
        assert(Descent.isGeneralFloor(view.posting.bossTier), "and it is the general")
        assert(Delve.tierOf(8) == Descent.FLOORS and Delve.floorOfTier(Descent.FLOORS) == 8, "the Crown")
        assert(Delve.floorOfTier(0) == 0, "nowhere yet")
        -- The danger climbs floor to floor, on the old curve.
        local last = -1
        for f = 1, 8 do
            local lvl = Descent.dangerLevel({ floor = Delve.tierOf(f) })
            assert(lvl >= last, "danger never falls going down")
            last = lvl
        end
    end },

    { name = "a run opens the rift's container with the company photographed and floor one ahead", fn = function()
        local p, run, d = delve(11)
        assert(p.descentRun == d and d.delve == run, "the delve rides the run container")
        assert(d.entry ~= nil, "the wipe's diff is taken at the mouth")
        assert(run.floor == 1 and run.step == 0 and not run.atStair, "floor one, first room")
        assert(p.runsStarted == 1, "a run begun")
        assert(Descent.deepest(p) == Delve.tierOf(1), "the depth record is set on arrival")
        assert(run.companion and run.companion.quest == "quest_arcanum_slot_01" and run.companion.floor == 1,
            "a fresh company meets Gyeom on floor one")
    end },

    { name = "a floor opens on one fight, mixes in the middle, offers the Camp before the guardian, and stands it alone", fn = function()
        for seed = 1, 40 do
            local p, run = delve(seed)
            local c = run.companion
            for floor = 1, Delve.FLOORS do
                run.floor = floor
                local rooms = Delve.roomsOf(run)
                for step = 0, rooms do
                    run.floor, run.step, run.doors = floor, step, nil
                    local doors = Delve.doors(run)
                    if step == rooms then
                        assert(#doors == 1 and doors[1].kind == "boss", "the guardian's step is one door")
                    elseif step == rooms - 1 then
                        assert(#doors == 1 and doors[1].kind == "rest", "floor " .. floor .. ": the Camp stands alone before the guardian")
                    elseif c and c.floor == floor and step == Delve.COMPANION_STEP then
                        assert(#doors == 1 and doors[1].kind == "companion" and doors[1].quest == c.quest,
                            "the Stranger stands alone, with nothing offered beside it")
                    else
                        for _, n in ipairs(doors) do
                            assert(n.kind ~= "companion", "the Stranger only on its own step")
                        end
                        if step == 0 then
                            assert(#doors == 1 and doors[1].kind == "fight", "the opening room is one fight door")
                        else
                            assert(#doors >= Delve.DOORS_MIN and #doors <= Delve.DOORS_MAX, "two or three doors")
                        end
                        local seen, fights = {}, 0
                        for _, n in ipairs(doors) do
                            assert(not seen[n.kind], "no kind twice in a set: " .. n.kind)
                            seen[n.kind] = true
                            if n.kind == "fight" then fights = fights + 1 end
                        end
                        assert(fights == 1, "a fight behind one door")
                        local mid = Delve.MID_CAMP[floor]
                        assert(not seen.rest or (mid and step + 1 >= mid),
                            "floor " .. floor .. " step " .. step .. ": no Camp before the last room but the mid-floor one")
                        if Delve.CHEST_ROOM[floor] == step + 1 then
                            assert(#doors == 2 and seen.fight and seen.treasure, "floor " .. floor .. "'s chest row is a fight and a Chest")
                        end
                    end
                end
            end
        end
    end },

    { name = "Gyeom is met after the first room, and the chests deal mimics and no traps", fn = function()
        local _, run = delve(5)
        assert(run.companion and run.companion.floor == 1, "Gyeom is dealt onto floor one")
        for _, n in ipairs(Delve.doors(run)) do
            assert(n.kind ~= "companion", "not in the first room")
        end
        assert(Delve.COMPANION_STEP == 1, "the second room")
        local mimics = 0
        for seed = 1, 200 do
            local _, r = delve(seed)
            local kind = Delve.chestKind(r, { id = "chest" .. seed })
            assert(kind ~= "trapped", "trapped chests are parked")
            if kind == "mimic" then mimics = mimics + 1 end
        end
        assert(mimics > 10 and mimics < 55, "about 15% mimics, got " .. mimics .. "/200")
        assert(Delve.MINIBOSS_CHANCE == 20, "the author's mini boss figure")
    end },

    { name = "the doors are dealt once and pinned, and the same seed deals the same doors", fn = function()
        local _, a = delve(21)
        local _, b = delve(21)
        local da, db = Delve.doors(a), Delve.doors(b)
        assert(#da == #db, "same count")
        for i = 1, #da do assert(da[i].kind == db[i].kind and da[i].id == db[i].id, "same doors") end
        assert(Delve.doors(a) == da, "pinned until a door is taken")
    end },

    { name = "floor one stands fifteen rooms with a fight door before its Camp, as a Spire act does", fn = function()
        for seed = 1, 20 do
            local _, run = delve(seed)
            run.companion = nil
            run.floor = 1
            assert(Delve.roomsOf(run) == 16, "fifteen paying rooms and the Camp before Gula")
            local paying = 0
            for step = 0, Delve.roomsOf(run) - 1 do
                run.step, run.doors = step, nil
                for _, n in ipairs(Delve.doors(run)) do
                    if n.kind == "fight" then paying = paying + 1 break end
                end
            end
            assert(paying == 15, "seed " .. seed .. ": " .. paying .. " rooms with a fight door")
            run.floor = 2
            assert(Delve.roomsOf(run) == Delve.ROOMS, "the deeper floors keep their length")
        end
    end },

    { name = "a camp is offered at most once a floor, and floor one's mid-floor Camp once more", fn = function()
        local sawMid = false
        for seed = 1, 60 do
            local _, run = delve(seed)
            run.companion = nil
            local camps = 0
            for _ = 1, Delve.roomsOf(run) do
                local doors = Delve.doors(run)
                local pick = 1
                for i, n in ipairs(doors) do if n.kind == "rest" then pick = i end end
                local node = Delve.enter(run, pick)
                if node.kind == "rest" then camps = camps + 1 end
                Delve.clearRoom(run)
            end
            local allowed = Delve.MID_CAMP[run.floor] and 2 or 1
            assert(camps <= allowed, "seed " .. seed .. ": " .. camps .. " camps on one floor")
            if camps == 2 then sawMid = true end
            -- Taking the mid-floor Camp never spends the one before the guardian.
            assert(run.step == Delve.roomsOf(run), "at the guardian")
        end
        assert(sawMid, "a company that always camps meets floor one's mid-floor Camp and still the last one")
    end },

    { name = "floor one's hauls reach deeper as the act goes on", fn = function()
        local want = { [0] = 1, [4] = 1, [5] = 2, [9] = 2, [10] = 3, [14] = 3, [16] = 3 }
        for step, hi in pairs(want) do
            local lo, h = Delve.haulRanks(1, step)
            assert(lo == 0 and h == hi, "floor one room " .. (step + 1) .. " draws 0-" .. hi .. ", got " .. lo .. "-" .. h)
        end
        local lo, hi = Delve.haulRanks(2, 4)
        assert(lo == 2 and hi == 3, "floor two does not climb")
        local spec = Delve.haulSpec("fight", 1, 12)
        assert(spec.lo == 0 and spec.hi == 3, "the spec carries the room's ranks")
    end },

    { name = "floor one's general stands with a guard of two, and no other floor's guard is capped", fn = function()
        local run = Delve.newState(7)
        local g = Delve.guardian(run)
        assert(#g.composition == 1 + Delve.FIRST_FLOOR_GUARD, "floor one: the general and her guard of "
            .. Delve.FIRST_FLOOR_GUARD .. ", got " .. #g.composition)
        assert(g.composition[1] == "character_general_gluttony", "and she is still the general")
        for floor = 2, Delve.FLOORS do
            run.floor = floor
            assert(Delve.view(run).posting.guardCap == nil, "floor " .. floor .. " caps its guard")
        end
    end },

    { name = "what stands behind a fight, an elite and the guardian is real bodies, on every floor", fn = function()
        local sawMini = false
        for seed = 1, 30 do
            local p, run = delve(seed)
            for floor = 1, Delve.FLOORS do
                run.floor = floor
                local f = Delve.encounterFor(run, { id = "t" .. floor .. "f", kind = "fight" })
                assert(f and #f.composition > 0, "floor " .. floor .. ": a fight")
                for _, id in ipairs(f.composition) do assert(Character.defs[id], "a real body: " .. id) end
                local e = Delve.encounterFor(run, { id = "t" .. floor .. "e", kind = "elite" })
                assert(e and #e.composition > 0, "floor " .. floor .. ": an elite")
                if e.miniboss then sawMini = true end
                local g = Delve.guardian(run)
                assert(g and #(g.composition or {}) > 0, "floor " .. floor .. ": a guardian")
            end
        end
        assert(sawMini, "a mini boss turns up behind an elite door")
    end },

    { name = "a room fight stands at the floor's danger, fields only who is standing, and wears the relics", fn = function()
        local p, run = delve(3)
        local node = { id = "x", kind = "fight" }
        Delve.markDowned(run, { p.roster[2] })
        local opts = Delve.battleOpts(run, node, p, {})
        assert(opts, "a fight")
        assert(opts.enemyLevel == Descent.dangerLevel({ floor = Delve.tierOf(1) }), "the floor's danger")
        for _, c in ipairs(opts.party) do assert(c ~= p.roster[2], "a downed body sits out") end
        assert(#opts.party == 3, "the other three fight")
        local opened = opts.resolveOpening(opts.party, opts.party)
        assert(opened.relicBonus and opened.openingBoons, "the relics and injuries ride into the fight")
        Delve.standUp(run)
        assert(#Delve.battleOpts(run, { id = "y", kind = "fight" }, p, {}).party == 4, "a camp stands them up")
    end },

    { name = "a win counts, the guardian opens the stair and three relics, and the stair goes down", fn = function()
        local p, run, d = delve(5)
        Delve.won(p, run, { gold = 10, loot = {} }, { p.roster[3] })
        assert((d.fightsWon or 0) == 1, "the win makes the trip count")
        assert(run.downed[p.roster[3].id], "the fallen stay down")
        local crown = Delve.guardianDown(p, run)
        assert(not crown and run.atStair, "the stair is up")
        assert(count(run.downed) == 0, "the stair stands everyone up")
        local offer = Relic.stateOf(d).offer
        assert(offer and offer.source == "stair" and #offer.ids == Relic.STAIR_SLATE, "a pick of three")
        Delve.descend(p, run)
        assert(run.floor == 2 and run.step == 0 and not run.atStair, "floor two")
        assert(d.floor == Delve.tierOf(2) and Descent.deepest(p) == Delve.tierOf(2), "the record moves")
    end },

    { name = "every elite room pays a relic", fn = function()
        local p, run, d = delve(8)
        local state = Relic.stateOf(d)
        assert(Delve.eliteRelic(p, run, { id = "e1" }), "the first elite pays")
        Relic.answerOffer(state, state.offer.ids[1])
        assert(Delve.eliteRelic(p, run, { id = "e2" }), "and the next one on the same floor")
    end },

    { name = "climbing out banks the bag, ends the relics and counts the trip; a wipe counts too", fn = function()
        local p, run, d = delve(9)
        Relic.grant(Relic.stateOf(d), (Relic.slate({ depth = 2 }, 1))[1])
        Delve.won(p, run, { gold = 0, loot = {} }, {})
        Delve.guardianDown(p, run)
        local before = p.tripsCounted or 0
        Delve.climbOut(p, run)
        assert(p.descentRun == nil, "the run is over")
        assert((p.tripsCounted or 0) == before + 1, "climbing out counts")
        assert(d.relicState == nil, "relics end with the run")

        local q, qrun = delve(10)
        local b2 = q.tripsCounted or 0
        Delve.wipe(q, qrun, {})
        assert(q.descentRun == nil and (q.tripsCounted or 0) == b2 + 1, "a wipe counts")
    end },

    { name = "a run in progress survives a save and a load", fn = function()
        local p, run = delve(12)
        local doors = Delve.doors(run)
        Delve.enter(run, 1)
        Delve.clearRoom(run)
        run.campUsed["1"] = true
        local snap = Save.snapshot(p)
        local back = Save.restore(Save.decode("return " .. Save.encode(snap, 0)))
        local r2 = Delve.current(back)
        assert(r2 and r2.floor == 1 and r2.step == 1 and r2.campUsed["1"], "the delve is restored")
        assert(#doors > 0, "it had doors")
    end },

    { name = "a general speaks the authored scene first, then a different line each meeting", fn = function()
        local p, run = delve(13)
        local id = BossLines.idFor(run)
        assert(id == "gluttony", "floor one is Gluttony's")
        assert(BossLines.defs["boss_lines_" .. id], "the bank exists")
        local first = BossLines.opening(p, run, {})
        assert(first == BossLines.firstScene(id), "the first meeting plays the circle's scene")
        local second = BossLines.opening(p, run, {})
        assert(second == BossLines.LIVE_ID, "a repeat meeting plays a line from the bank")
        local Conversation = require("models.conversation")
        local line1 = Conversation.defs[BossLines.LIVE_ID].script[1][2]
        assert(BossLines.isPlaceholder(line1), "unwritten lines are marked")
        BossLines.opening(p, run, {})
        local line2 = Conversation.defs[BossLines.LIVE_ID].script[1][2]
        assert(line1 ~= line2, "a different line each meeting")
        BossLines.note(p, id, "killedYou")
        local text, slot = BossLines.pick(p, id, {})
        assert(slot == "afterLoss" and text, "a company she killed hears about it")
        local gyeom = { id = "character_gyeom" }
        local _, s1 = BossLines.pick(p, id, { gyeom })
        local _, s2 = BossLines.pick(p, id, { gyeom })
        assert(s1 == "brought" and s2 ~= "brought", "a companion is remarked on once")
    end },

    { name = "every circle and the Crown has a bank, and every bank's speaker is a real body", fn = function()
        local ids = { "crown" }
        for _, sin in ipairs(Descent.SINS) do ids[#ids + 1] = sin.id end
        for _, id in ipairs(ids) do
            local bank = BossLines.defs["boss_lines_" .. id]
            assert(bank, "a bank for " .. id)
            assert(Character.defs[bank.speaker], id .. ": the speaker is a body")
            assert(#(bank.meet or {}) > 0, id .. ": something to say on a repeat meeting")
        end
    end },

    { name = "a won fight pays a guaranteed haul off the bodies' lists and the party's own classes", fn = function()
        local Spoils = require("models.spoils")
        local Item = require("models.item")
        assert(Spoils.haulCount(Delve.HAUL.fight, 1) == 2 and Spoils.haulCount(Delve.HAUL.fight, 9) == 4, "fight: 2..4")
        assert(Spoils.haulCount(Delve.HAUL.elite, 3) == 4, "elite: one more")
        assert(Spoils.haulCount(nil, 3) == nil, "no spec, no haul")
        -- Ember newts carry only their own spit (bound): the party's shelves pay the haul instead.
        -- A REAL COMPANY (round wiz_r6): the run ranks by role, and one class's shelf alone holds three
        -- pieces at some floor's window -- the four-class quick-delve company the run is played with never
        -- fewer than twelve.
        local QuickDelve = require("models.quick_delve")
        local player = QuickDelve.start({ QuickDelve.CAST[1], QuickDelve.CAST[2], QuickDelve.CAST[3], QuickDelve.CAST[4] }, 4)
        local classes = Spoils.partyClasses(player)
        assert(next(classes), "the company has classes")
        for floor = 1, Delve.FLOORS do
            local lo, hi = Delve.haulRanks(floor)
            assert(lo == (floor - 1) * 2 and hi == lo + 1, "floor " .. floor .. " draws two rungs from " .. ((floor - 1) * 2))
            for seed = 1, 10 do
                local units = {}
                for k = 1, 3 do units[k] = { char = Character.instantiate("character_ember_newt") } end
                local s = Spoils.roll({ enemyUnits = units, floorLevel = Delve.tierOf(floor), kind = "combat",
                    haul = Delve.haulSpec("fight", floor), player = player })
                assert(#s.loot == 3, "three bodies, three pieces on floor " .. floor .. ", got " .. #s.loot)
                local seen = {}
                for _, id in ipairs(s.loot) do
                    local def = Item.defs[id]
                    assert(def and classes[def.class], id .. " (" .. tostring(def and def.class) .. ") is on a party class's shelf")
                    local r = require("models.build_role").runRank(id, def) -- the run's rank (round wiz_r6)
                    assert(r >= lo and r <= hi, id .. " is rank " .. r .. ", outside floor " .. floor .. "'s " .. lo .. "-" .. hi)
                    assert(not seen[id], "no repeats inside one haul: " .. id)
                    assert(not Spoils.buildsNothing(id), "a ward or seal is no build piece: " .. id)
                    seen[id] = true
                end
            end
        end
    end },

    { name = "the guardian's fall heals the company in full, as Spire heals between acts", fn = function()
        local player = Player.new()
        Delve.begin(player, 6)
        local run = Delve.current(player)
        for _, char in ipairs(player.roster) do
            for _, stat in ipairs({ "health", "mana" }) do
                local r = char.stats[stat]
                if type(r) == "table" and (r.max or 0) > 1 then r.current = 1 end
            end
        end
        Delve.guardianDown(player, run)
        for _, char in ipairs(player.roster) do
            for _, stat in ipairs({ "health", "mana" }) do
                local r = char.stats[stat]
                if type(r) == "table" and (r.max or 0) > 1 then
                    assert(r.current == r.max, char.id .. "'s " .. stat .. " is full at the stair: " .. r.current .. "/" .. r.max)
                end
            end
        end
    end },

    { name = "every delve fight carries its haul: fights, elites and the guardian", fn = function()
        local player = Player.new()
        Delve.begin(player, 3)
        local run = Delve.current(player)
        for _, node in ipairs(Delve.doors(run)) do
            if node.kind == "fight" or node.kind == "elite" or node.kind == "boss" then
                local opts = Delve.battleOpts(run, node, player, {})
                local want, got = Delve.HAUL[node.kind], opts and opts.encounter and opts.encounter.haul
                assert(got and got.min == want.min and got.max == want.max and got.plus == want.plus,
                    node.kind .. " carries Delve.HAUL." .. node.kind)
                assert(got.lo == 0 and got.hi == 1, node.kind .. ": floor one draws ranks 0-1")
            end
        end
        local opts = Delve.battleOpts(run, { id = "delve_x_boss", kind = "boss" }, player, {})
        assert(opts and opts.encounter.haul and opts.encounter.haul.min == Delve.HAUL.boss.min, "the guardian carries the boss haul")
    end },
}
