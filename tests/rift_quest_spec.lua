-- RIFT QUESTS (models/rift_quest.lua; the author's review rift_quests_r1/r2, 2026-12-23): the Gate's board of
-- four generated postings, each a goal, a burden and a boon; carried onto a delve, counted only when the
-- company climbs out alive; and a house's shelf rung is how many of its quests are done.

local RiftQuest = require("models.rift_quest")
local Delve = require("models.delve")
local Player = require("models.player")
local Character = require("models.character")
local Quest = require("models.quest")
local Forge = require("models.forge")
local Save = require("models.save")
local Relic = require("models.relic")
local Combat = require("models.combat")
local EncounterBattle = require("models.encounter_battle")
local Encounter = require("models.encounter")

-- Every class house open, so a fresh save deals a full board (the door rule has its own case below).
local function withAllOpen(fn)
    local real = RiftQuest.openHouses
    RiftQuest.openHouses = function() return RiftQuest.HOUSES end
    local ok, err = pcall(fn)
    RiftQuest.openHouses = real
    if not ok then error(err, 0) end
end

local function company(seed)
    local p = Player.new()
    p.seed = seed or 99
    p.descentRun = nil
    p.roster = { Character.instantiate("character_avatar"), Character.instantiate("character_knight"),
        Character.instantiate("character_priest"), Character.instantiate("character_archer") }
    return p
end

-- A run carrying exactly these postings (built by hand, so a case names its burdens and boons).
local function posting(id, house, goal, burden, boon)
    return RiftQuest.dress({ id = id, house = house, goal = goal, burden = { id = burden }, boon = { id = boon } })
end

local function runWith(p, postings)
    local d = Delve.begin(p, 7)
    local run = d.delve
    run.quests = {}
    for _, q in ipairs(postings) do run.quests[#run.quests + 1] = { posting = q, met = false, elites = 0 } end
    return run, d
end

local function vendorMarks()
    local f = io.open("ui/vendor_icons.lua", "r")
    if not f and love and love.filesystem then return love.filesystem.read("ui/vendor_icons.lua") end
    if not f then return nil end
    local s = f:read("*a") f:close()
    return s
end

return {
    { name = "every posting is a goal, a burden and a boon, from a marked house, titled within 28", fn = function()
        withAllOpen(function()
            local marks = vendorMarks()
            for seed = 1, 40 do
                local p = company(seed)
                p.deepestStair = 7
                for trip = 0, 3 do
                    p.tripsCounted = trip
                    local board = RiftQuest.board(p)
                    assert(#board == RiftQuest.BOARD_SIZE, "four postings")
                    for _, q in ipairs(board) do
                        assert(RiftQuest.BURDENS[q.burden.id] and RiftQuest.BOONS[q.boon.id], "a burden and a boon")
                        assert(q.goal.kind == "fight" or q.goal.kind == "guardian" or q.goal.kind == "elites"
                            or q.goal.kind == "deed",
                            "a goal of the approved kinds")
                        assert(#q.title <= RiftQuest.TITLE_MAX, "title too long: " .. q.title)
                        assert(q.title:match("^Floor %d"), "the title leads with the floor: " .. q.title)
                        assert(q.burden.text and q.boon.text and q.runText and q.paysText, "the display strings")
                        if marks then
                            assert(marks:find("function Marks%." .. q.house .. "%("), q.house .. " has a mark")
                        end
                    end
                end
            end
        end)
    end },

    { name = "the board holds its slots through take and untake, and stops at four taken", fn = function()
        withAllOpen(function()
            local p = company(5)
            local board = RiftQuest.board(p)
            local ids = {}
            for i, q in ipairs(board) do ids[i] = q.id end
            for i = 1, 4 do assert(RiftQuest.take(p, ids[i]) == true, "took " .. i) end
            assert(#RiftQuest.taken(p) == 4, "four taken")
            RiftQuest.untake(p, ids[2])
            local again = RiftQuest.board(p)
            for i, q in ipairs(again) do assert(q.id == ids[i], "slot " .. i .. " did not move") end
            assert(again[2].taken == false and again[1].taken == true, "flagged in place")
            assert(select(2, RiftQuest.take(p, "nope")) == "gone", "an unknown posting is gone")
            local saved = RiftQuest.MAX_TAKEN
            RiftQuest.MAX_TAKEN = 3
            local ok, why = RiftQuest.take(p, ids[2])
            RiftQuest.MAX_TAKEN = saved
            assert(ok == false and why == "full", "the cap refuses")
        end)
    end },

    { name = "the board is dealt once a trip, re-dealt next trip, and names no floor past one beyond the deepest stair", fn = function()
        withAllOpen(function()
            local p = company(8)
            local a = RiftQuest.board(p)
            assert(RiftQuest.board(p) == a, "the same board within a trip")
            for _, q in ipairs(a) do assert(q.goal.floor == 1, "no stair beaten: floor one only") end
            p.deepestStair = 3
            p.tripsCounted = 1
            local b = RiftQuest.board(p)
            assert(b ~= a, "a new trip deals a new board")
            for seed = 1, 30 do
                local p2 = company(seed)
                p2.deepestStair = 3
                for _, q in ipairs(RiftQuest.board(p2)) do assert(q.goal.floor <= 4, "one past the deepest stair") end
            end
        end)
    end },

    { name = "a board shows one quest per house, and fewer quests when fewer houses are open", fn = function()
        withAllOpen(function()
            for seed = 1, 40 do
                local p = company(seed)
                local seen = {}
                local board = RiftQuest.board(p)
                assert(#board == RiftQuest.BOARD_SIZE, "seven open houses fill four slots")
                for _, q in ipairs(board) do
                    assert(not seen[q.house], q.house .. " posts twice on seed " .. seed)
                    seen[q.house] = true
                end
            end
        end)
        local real = RiftQuest.openHouses
        RiftQuest.openHouses = function() return { "cathedral", "colosseum" } end
        local ok, err = pcall(function()
            local p = company(5)
            local board = RiftQuest.board(p)
            assert(#board == 2, "two open houses post two quests, not four")
            assert(board[1].house ~= board[2].house, "and not the same house twice")
            -- A board stamped before the rule, with a house twice, is re-dealt rather than shown.
            board[2].house = board[1].house
            local again = RiftQuest.board(p)
            assert(again[1].house ~= again[2].house, "an old board with a house twice is re-dealt")
            -- A taken posting keeps its slot and its house; the other slot draws a different house.
            assert(RiftQuest.take(p, again[1].id))
            p.tripsCounted = (p.tripsCounted or 0) + 1
            local next = RiftQuest.board(p)
            assert(next[1] == again[1], "the taken posting stays")
            assert(#next == 2 and next[2].house ~= next[1].house, "the other slot draws the other house")
        end)
        RiftQuest.openHouses = real
        if not ok then error(err, 0) end
    end },

    { name = "a house posts nothing until its door is open", fn = function()
        local p = company(3)
        local open = {}
        for _, id in ipairs(RiftQuest.openHouses(p)) do open[id] = true end
        for _, q in ipairs(RiftQuest.board(p)) do assert(open[q.house], q.house .. " is shut and posted") end
    end },

    { name = "each house leans to its own burdens and boons about half the time and more", fn = function()
        local leaned, total = 0, 0
        -- ONE stream, as the board draws: the first draw of Combat.newRandom moves almost linearly with
        -- its seed, so a fresh generator per deal measures the seed, not the lean.
        local rng = Combat.newRandom(4242)
        for seed = 1, 400 do
            local q = RiftQuest.deal(rng, "bastion", 4, "t" .. seed)
            local lean = RiftQuest.LEAN.bastion
            total = total + 1
            if q.burden.id == lean.burdens[1] or q.burden.id == lean.burdens[2] then leaned = leaned + 1 end
        end
        local share = leaned / total
        assert(share > 0.5 and share < 0.85, "the lean shows in about half its postings (" .. share .. ")")
    end },

    { name = "Go down carries the taken postings onto the run, and burdens and boons stack", fn = function()
        withAllOpen(function()
            local p = company(4)
            local board = RiftQuest.board(p)
            RiftQuest.take(p, board[1].id)
            RiftQuest.take(p, board[3].id)
            local d = Delve.begin(p, 7)
            assert(#RiftQuest.active(d.delve) == 2, "two carried")
            assert(#RiftQuest.board(p) == 2, "the taken postings left the board")
        end)
        local p = company(4)
        local run = runWith(p, {
            posting("a", "bastion", { kind = "guardian", floor = 1 }, "hp", "drop"),
            posting("b", "colosseum", { kind = "guardian", floor = 1 }, "hp", "camp"),
        })
        local m = RiftQuest.mods(run)
        assert(math.abs(m.enemyHealth - 1.4) < 1e-9, "two health burdens add up")
        assert(m.dropChance == 1.25 and m.campFull, "the boons")
        local lines = RiftQuest.lines(run)
        assert(#lines == 3 and lines[1] == "Enemies have 40% more health", "one line per piece, summed: " .. tostring(lines[1]))
    end },

    { name = "the errand's door stands beside the dealt doors until it is taken, and winning it meets the quest", fn = function()
        local p = company(6)
        local run = runWith(p, { posting("e", "bastion", { kind = "fight", floor = 1, objective = "hold" }, "dmg", "gold") })
        local function errandIndex()
            for i, n in ipairs(Delve.doors(run)) do if n.riftQuest then return i, n end end
        end
        local i, node = errandIndex()
        assert(i and node.house == "bastion" and node.kind == "fight", "the marked door, with its house")
        -- Pass it: take another door, clear the room, and it is still there, marked as having waited.
        local other = (i == 1) and 2 or 1
        Delve.enter(run, other)
        Delve.clearRoom(run)
        run.room = nil
        if Delve.doors(run)[1].kind ~= "companion" then
            local j, again = errandIndex()
            assert(j and again.waited, "still here")
            Delve.enter(run, j)
        else
            -- The Stranger's lone door: take it and look again.
            Delve.enter(run, 1) Delve.clearRoom(run) run.room = nil
            local j = errandIndex()
            assert(j, "still here after the Stranger")
            Delve.enter(run, j)
        end
        assert(run.room.riftQuest == "e", "in the errand's room")
        local enc = Delve.encounterFor(run, run.room)
        assert(enc, "a fight stands there")
        Delve.won(p, run, { gold = 0, loot = {} }, {})
        assert(RiftQuest.active(run)[1].met, "met")
        Delve.clearRoom(run)
        run.room = nil
        assert(errandIndex() == nil, "the door is spent")
    end },

    { name = "only climbing out counts: met quests raise their house's shelf, unmet ones drop, a wipe loses all", fn = function()
        local p = company(9)
        local run = runWith(p, {
            posting("m", "bastion", { kind = "guardian", floor = 1 }, "hp", "drop"),
            posting("u", "arcanum", { kind = "guardian", floor = 3 }, "hp", "drop"),
        })
        assert(Quest.shelfRung(p, "bastion") == 0, "rung 0 from the start")
        Delve.guardianDown(p, run)
        assert(RiftQuest.active(run)[1].met and not RiftQuest.active(run)[2].met, "floor one's guardian")
        assert(p.deepestStair == 1, "the deepest stair is recorded")
        local report = Delve.climbOut(p, run, false)
        assert(#report == 1 and report[1].house == "bastion", "one quest counted")
        assert(RiftQuest.completed(p, "bastion") == 1 and RiftQuest.completed(p, "arcanum") == 0, "the ledger")
        assert(Quest.shelfRung(p, "bastion") == 1, "the shelf rung IS the count")
        assert(RiftQuest.toNext(p, "bastion", 3) == 2, "two more for rung 3")

        local p2 = company(10)
        local run2 = runWith(p2, { posting("w", "bastion", { kind = "guardian", floor = 1 }, "hp", "drop") })
        Delve.guardianDown(p2, run2)
        Delve.wipe(p2, run2, {})
        assert(RiftQuest.completed(p2, "bastion") == 0, "a wipe loses a met quest")
    end },

    { name = "the forge's ceiling for a house's gear climbs with its quests", fn = function()
        local p = company(12)
        local item
        for id, def in pairs(require("models.item").defs) do
            if def.class == "knight" and def.type == "weapon" then item = require("models.item").instantiate(id) break end
        end
        assert(item, "a knight weapon")
        local before = Forge.ceilingFor(p, item)
        p.questsDone = { bastion = 15 }
        assert(Forge.ceilingFor(p, item) > before, "a finished line opens the bench")
    end },

    { name = "the burdens and boons reach the doors, the camp, the shrine and the stair", fn = function()
        local p = company(13)
        local run = runWith(p, {
            posting("a", "cathedral", { kind = "guardian", floor = 9 }, "nocamp", "merch"),
            posting("b", "cathedral", { kind = "guardian", floor = 9 }, "elite", "shrine"),
            posting("c", "bastion", { kind = "guardian", floor = 9 }, "guard", "relic"),
        })
        local sawMerchant = false
        for step = 0, Delve.roomsOf(run) - 1 do
            run.step, run.doors = step, nil
            for _, n in ipairs(Delve.doors(run)) do
                assert(n.kind ~= "rest", "no Camp doors")
                if n.kind == "merchant" then sawMerchant = true end
            end
        end
        assert(sawMerchant, "a Merchant door on the floor")
        run.step, run.doors = 0, nil
        local base = 20 + Delve.tierOf(run.floor) * 8
        assert(Delve.altarPrice(run) == math.floor(base * 0.5 + 0.5), "the altar costs half")
        assert(math.abs(Delve.stoneShare(run) - Relic.STONE_SHARE * 0.5) < 1e-9, "the stone cuts half")
        local campRun = runWith(company(14), { posting("k", "bastion", { kind = "guardian", floor = 9 }, "hp", "camp") })
        campRun.doors = { { id = "x", kind = "rest" } }
        assert(Delve.enter(campRun, 1).full == true, "a Camp heals fully")
        run.step = Delve.roomsOf(run)
        run.doors = nil
        Delve.guardianDown(p, run)
        local offer = Relic.stateOf(p.descentRun).offer
        if offer then assert(#offer.ids <= 4 and offer.slate == 4, "relic picks show four") end
    end },

    { name = "a fight carries the burdens onto the far side's units", fn = function()
        local id
        for eid, def in pairs(Encounter.defs or {}) do
            if def.kind == "combat" and not def.objective and not def.allies then id = eid break end
        end
        assert(id, "an ordinary encounter")
        local function build(mods)
            return EncounterBattle.build({
                encounter = { id = id, kind = "combat", enemyMods = mods },
                biome = "forest", depth = 3, party = { Character.instantiate("character_rowan") }, seed = 31,
            })
        end
        local plain, hard = build(nil), build({ health = 1.5, damage = 1.2 })
        local function firstEnemy(b)
            for _, u in ipairs(b.combat.units) do if u.side == "enemy" then return u end end
        end
        local a, b = firstEnemy(plain), firstEnemy(hard)
        assert(a and b and a.char.id == b.char.id, "the same board")
        assert(b.char.stats.health.max > a.char.stats.health.max, "more health")
        assert(b.char.stats.health.current == b.char.stats.health.max, "standing at it")
        Combat.openBattle(hard.combat)
        assert(b.rules and b.rules.damageMultiplier == 1.2, "their blows carry the burden")
    end },

    { name = "the board, the ledger and the deepest stair survive a save", fn = function()
        withAllOpen(function()
            local p = company(15)
            local board = RiftQuest.board(p)
            RiftQuest.take(p, board[2].id)
            p.questsDone = { bastion = 3 }
            p.deepestStair = 4
            local back = Save.restore(Save.snapshot(p))
            assert(back.questsDone.bastion == 3 and back.deepestStair == 4, "the ledger and the stair")
            assert(#back.questBoard.postings == #board, "the board")
            assert(back.questBoard.postings[2].taken == true, "taken stays taken")
            assert(back.questBoard.postings[2].title == board[2].title, "re-dressed")
        end)
    end },

    { name = "a deed goal asks the house's own class deeds, counts the company's tally from its floor, and saves", fn = function()
        -- 2026-12-26: changing class is parked, so the deeds that unlocked a class are a house's quest goals.
        local Class = require("models.class")
        for _, house in ipairs(RiftQuest.HOUSES) do
            local deeds = RiftQuest.deedsFor(house)
            assert(#deeds >= 2, house .. " has fewer than two deeds to ask")
            for _, d in ipairs(deeds) do
                assert(RiftQuest.DEED_TEXT[d.deed] and d.count >= 1, house .. " deals an unworded deed " .. d.deed)
                local t = RiftQuest.titleOf({ kind = "deed", floor = 8, deed = d.deed, count = d.count })
                assert(#t <= RiftQuest.TITLE_MAX, "title too long: " .. t)
            end
        end
        local melee = RiftQuest.deedsFor("colosseum")[1]
        assert(melee.deed == "killMelee", "the Colosseum leads with its own class's deed")
        assert(melee.count == math.ceil(Class.requirements.fighter.count * RiftQuest.DEED_SHARE), "a run asks the share")

        local p = company()
        local q = posting("d1", "colosseum", { kind = "deed", floor = 2, deed = "killMelee", count = 3 }, "hp", "gold")
        local run = { floor = 1, quests = { { posting = q, met = false, elites = 0, deeds = 0 } } }
        RiftQuest.noteWin(run, { kind = "fight" }, "fight", { killMelee = 5 })
        assert(run.quests[1].deeds == 0, "a deed above the goal's floor does not count")
        run.floor = 2
        RiftQuest.noteWin(run, { kind = "fight" }, "fight", { killMelee = 2, killSpell = 4 })
        assert(not run.quests[1].met and RiftQuest.progressText(run.quests[1]) == "2 of 3", "counted, not met")
        RiftQuest.noteWin(run, { kind = "fight" }, "fight", { killMelee = 1 })
        assert(run.quests[1].met, "met at the count")

        p.questBoard = { trip = 0, postings = { q } }
        local back = RiftQuest.restoreBoard(RiftQuest.snapshotBoard(p.questBoard))
        assert(back.postings[1].goal.deed == "killMelee" and back.postings[1].goal.count == 3, "a deed goal survives a save")
    end },

    { name = "about half the board's postings are deed goals", fn = function()
        withAllOpen(function()
            local deeds, total = 0, 0
            for seed = 1, 60 do
                local p = company(seed)
                for _, posting in ipairs(RiftQuest.board(p)) do
                    total = total + 1
                    if posting.goal.kind == "deed" then deeds = deeds + 1 end
                end
            end
            assert(deeds > total * 0.3 and deeds < total * 0.7, ("deeds %d of %d"):format(deeds, total))
        end)
    end },
}
