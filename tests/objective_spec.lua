-- The tile-based win types (`reach`, `hold`) and the tick-counted time-based ones (`survive`,
-- `hold`), whose `duration` is a count of ticks -- the unit the clock keeps and the HUD quotes.
-- (`defend` is wave-based, not timed: it wins by clearing every wave -- see tests/flight_leg_spec.lua.)
-- See Combat.evaluate and Arena.resolveRegion.

-- THE QUEST BLUEPRINTS ARE GONE, AND SO IS WHAT THEY WERE COVERING. data/quests was deleted
-- with the seven house postings (92ff549d), which took companion recruitment, the market's openers,
-- Saber's debut and every `slot_01` with it. The cases below had no data left to run against and
-- were removed on 2026-09-23 rather than left red. Each one is listed so the hole is findable:
--
--   * the grimoire fight is won on the monster and lost on Gyeom, in that order
--
-- Nothing above is a rule that was decided against; it is coverage that lost its subject. When the
-- replacement for the postings lands, these are the cases it owes back.

local Arena = require("models.arena")
local Combat = require("models.combat")

-- A bare combat-like table is enough for Combat.evaluate: it reads units, objective, clock and
-- heldTicks and nothing else. Building a real Combat here would drag in a board, an AI and a
-- timeline to test four branches of one function.
local function fakeCombat(units, objective)
    return { units = units, objective = objective, clock = 0, heldTicks = 0 }
end

local function unit(side, x, y, alive)
    return { side = side, x = x, y = y, alive = alive ~= false, char = { stats = { health = { current = 10 } } } }
end

-- The same, carrying a blueprint id -- what `who`, `protect` and `assassinate` all match on.
local function named(side, x, y, id)
    local u = unit(side, x, y)
    u.char.id = id
    return u
end

-- A flat layout with no obstacles and the party seated on the bottom rows, which is what
-- Arena.generateLayout produces.
local function flatLayout(cols, rows)
    local tiles = {}
    for y = 1, rows do
        tiles[y] = {}
        for x = 1, cols do tiles[y][x] = "ground" end
    end
    return {
        cols = cols, rows = rows, tiles = tiles,
        partySpawns = { { x = 1, y = rows }, { x = 2, y = rows } },
        enemySpawns = { { x = 1, y = 1 } },
    }
end

return {
    {
        name = "the far region is the edge the party did not land on",
        fn = function()
            local tiles = Arena.resolveRegion("far", flatLayout(8, 8))
            assert(#tiles == 8, "a clear far edge should offer every column, got " .. #tiles)
            for _, t in ipairs(tiles) do
                assert(t.y == 1, "party spawned at the bottom, so the far edge is row 1")
            end
        end,
    },
    {
        name = "the far region flips when the party spawns at the top instead",
        fn = function()
            local layout = flatLayout(8, 8)
            layout.partySpawns = { { x = 1, y = 1 }, { x = 2, y = 1 } }
            local tiles = Arena.resolveRegion("far", layout)
            assert(tiles[1].y == 8, "party at the top makes row 8 the far edge, got " .. tiles[1].y)
        end,
    },
    {
        name = "the rally region sits just ahead of the party's line, not mid-board",
        fn = function()
            -- Party on the bottom rows (rows 8): rally steps two rows toward the centre -> row 6, close
            -- enough for the party to interpose (unlike `center`, which the enemy reaches first).
            local tiles = Arena.resolveRegion("rally", flatLayout(8, 8))
            assert(#tiles == 8, "a clear rally row should offer every column, got " .. #tiles)
            for _, t in ipairs(tiles) do
                assert(t.y == 6, "party at the bottom (row 8) makes row 6 the rally line, got " .. t.y)
            end
        end,
    },
    {
        name = "the rally region flips inward when the party spawns at the top instead",
        fn = function()
            local layout = flatLayout(8, 8)
            layout.partySpawns = { { x = 1, y = 1 }, { x = 2, y = 1 } }
            local tiles = Arena.resolveRegion("rally", layout)
            assert(tiles[1].y == 3, "party at the top (row 1) steps rally inward to row 3, got " .. tiles[1].y)
        end,
    },
    {
        name = "an unwalkable region still resolves rather than becoming unwinnable",
        fn = function()
            local layout = flatLayout(8, 8)
            -- Bury the whole centre under obstacles: a generated board is allowed to be unlucky.
            for y = 4, 5 do
                for x = 4, 5 do layout.tiles[y][x] = "mountain" end
            end
            local tiles = Arena.resolveRegion("center", layout)
            assert(#tiles > 0, "a buried region must fall back to some walkable tile, not empty")
            for _, t in ipairs(tiles) do
                assert(layout.tiles[t.y][t.x] ~= "mountain", "never hand back a tile nobody can stand on")
            end
        end,
    },
    {
        -- The forest board in the play pass: mountains at the heart, and the old fallback scanned from
        -- (1,1) and put a ONE-tile hold in the corner beside the enemy line.
        name = "a buried centre falls back to a full patch on the midline, away from both sides' rows",
        fn = function()
            local layout = flatLayout(8, 8)
            layout.enemySpawns = { { x = 2, y = 1 }, { x = 4, y = 1 }, { x = 6, y = 1 } }
            for y = 4, 5 do
                for x = 3, 6 do layout.tiles[y][x] = "mountain" end
            end
            local tiles = Arena.resolveRegion("center", layout)
            assert(#tiles == 4, "the fallback owes the centre's own four tiles, got " .. #tiles)
            local set = {}
            for _, t in ipairs(tiles) do
                assert(layout.tiles[t.y][t.x] ~= "mountain", "never hand back a tile nobody can stand on")
                assert(t.y > 2, "never on or beside the enemy spawn row, got row " .. t.y)
                assert(t.y < 7, "never on or beside the party's spawn row, got row " .. t.y)
                assert(math.abs(t.x - 4.5) <= 3 and math.abs(t.y - 4.5) <= 2,
                    "the patch sits near the middle, got " .. t.x .. "," .. t.y)
                set[t.y * 100 + t.x] = true
            end
            -- Contiguous: every tile touches another one of the patch.
            for _, t in ipairs(tiles) do
                assert(set[t.y * 100 + t.x - 1] or set[t.y * 100 + t.x + 1]
                    or set[(t.y - 1) * 100 + t.x] or set[(t.y + 1) * 100 + t.x],
                    "the patch is one piece of ground, " .. t.x .. "," .. t.y .. " stands alone")
            end
            -- Deterministic.
            local again = Arena.resolveRegion("center", layout)
            for i, t in ipairs(tiles) do
                assert(again[i].x == t.x and again[i].y == t.y, "the same board resolves the same patch")
            end
        end,
    },
    {
        name = "a fallback uses a side's spawn rows only when nothing else is walkable",
        fn = function()
            local layout = flatLayout(6, 6)
            layout.enemySpawns = { { x = 1, y = 1 } }
            for y = 3, 6 do
                for x = 1, 6 do layout.tiles[y][x] = "mountain" end
            end
            local tiles = Arena.resolveRegion("center", layout)
            assert(#tiles > 0, "rows 1-2 are all that is walkable, so the fallback must use them")
            for _, t in ipairs(tiles) do
                assert(t.y <= 2, "only rows 1-2 stand clear of the mountains, got row " .. t.y)
            end
        end,
    },
    {
        -- The sides are not mirrored about the board: the enemy lands on row 1 and the party on row 6 of
        -- ten, so the board's centre (row 5.5) sits on the party's doorstep. The fallback is measured
        -- from the MIDLINE between them (row 3.5), and with that ground blocked it must still keep off
        -- both sides' rows rather than slide onto the party's.
        name = "a blocked midline keeps the fallback off both sides' spawn rows",
        fn = function()
            local layout = flatLayout(8, 10)
            layout.enemySpawns = { { x = 3, y = 1 }, { x = 6, y = 1 } }
            layout.partySpawns = { { x = 3, y = 6 }, { x = 6, y = 6 } }
            -- Bury the board's centre (the region's own ground) and the middle of the midline with it.
            for y = 3, 6 do
                for x = 3, 6 do layout.tiles[y][x] = "mountain" end
            end
            local tiles = Arena.resolveRegion("center", layout)
            assert(#tiles == 4, "the fallback owes the centre's own four tiles, got " .. #tiles)
            for _, t in ipairs(tiles) do
                assert(layout.tiles[t.y][t.x] ~= "mountain", "never hand back a tile nobody can stand on")
                assert(math.abs(t.y - 1) > 1, "on or beside the enemy's spawn row: " .. t.x .. "," .. t.y)
                assert(math.abs(t.y - 6) > 1, "on or beside the party's spawn row: " .. t.x .. "," .. t.y)
                assert(t.y == 3 or t.y == 4,
                    "the patch sits on the midline between the sides, got row " .. t.y)
            end
        end,
    },
    {
        -- A crate on a Hold tile is a hold nobody can stand on until it is broken. The objective's ground
        -- is resolved after the furniture is laid, so Arena.build clears every prop off it -- an authored
        -- one as surely as a rolled one -- and leaves the curated blueprint's own list untouched.
        name = "an authored prop on the hold is cleared off it, and the blueprint keeps its list",
        fn = function()
            local id = "__spec_props_on_hold"
            local tiles = {}
            for y = 1, 8 do
                tiles[y] = {}
                for x = 1, 8 do tiles[y][x] = "ground" end
            end
            local def = {
                cols = 8, rows = 8, tiles = tiles, fixed = true,
                partySpawns = { { x = 3, y = 8 }, { x = 4, y = 8 } },
                enemySpawns = { { x = 3, y = 1 }, { x = 6, y = 1 } },
                props = { { id = "prop_crate", x = 1, y = 4 } },
            }
            for _, t in ipairs(Arena.resolveRegion("center", def)) do
                def.props[#def.props + 1] = { id = "prop_crate", x = t.x, y = t.y }
            end
            local authored = #def.props
            assert(authored > 1, "the spec must stand a crate on the hold to mean anything")
            Arena.defs[id] = def
            local ok, arena = pcall(Arena.build, {}, {
                layout = id, seed = 7, party = { "character_rowan" },
                composition = function() return { "character_bandit" } end,
                objective = { type = "hold", duration = 6 },
            })
            Arena.defs[id] = nil
            assert(ok, tostring(arena))
            local on = {}
            for _, t in ipairs(arena.objective.tiles) do on[t.y * 100 + t.x] = true end
            for _, p in ipairs(arena.props) do
                assert(not on[p.y * 100 + p.x], "a prop stands on the hold at " .. p.x .. "," .. p.y)
            end
            assert(#arena.props == 1 and arena.props[1].x == 1 and arena.props[1].y == 4,
                "the crate off the hold stays where it was authored, got " .. #arena.props .. " props")
            assert(#def.props == authored, "the curated blueprint's own prop list is never edited")
        end,
    },
    {
        name = "a rolled board never leaves a prop on hold or reach ground",
        fn = function()
            local cleared = 0
            for seed = 1, 60 do
                for _, obj in ipairs({ { type = "hold", duration = 6 }, { type = "reach", region = "far" } }) do
                    local spec = {
                        biome = "forest", seed = seed, party = { "character_rowan", "character_rowan" },
                        composition = function() return { "character_bandit", "character_bandit" } end,
                        objective = obj,
                    }
                    local arena = Arena.build({}, spec)
                    local on = {}
                    for _, t in ipairs(arena.objective.tiles) do on[t.y * 100 + t.x] = true end
                    for _, p in ipairs(arena.props) do
                        assert(not on[p.y * 100 + p.x], "seed " .. seed .. " stood a prop on the "
                            .. obj.type .. " ground at " .. p.x .. "," .. p.y)
                    end
                    spec.objective = nil
                    cleared = cleared + (#Arena.build({}, spec).props - #arena.props)
                end
            end
            assert(cleared > 0, "sixty seeds never rolled a prop onto the objective's ground, "
                .. "so this sweep proves nothing; widen it")
        end,
    },
    {
        -- A road you WALK across can't be won by clearing the field, so a reach objective is handed an
        -- endless reinforcement drawn from its own opening roster (Arena.reachWave). See spawnWaves.
        name = "a reach objective is dealt endless reinforcements from its own roster",
        fn = function()
            local arena = Arena.build({}, {
                party = { "character_rowan" },
                composition = function() return { "character_bandit", "character_bandit", "character_bandit", "character_bandit" } end,
                objective = { type = "reach", region = "far" }, seed = 3,
            })
            local waves = arena.objective.waves
            assert(waves and #waves == 1, "a reach fight should carry one synthesized wave")
            local w = waves[1]
            assert(w.every == Arena.PRESSURE_WAVE_PERIOD, "the wave recurs on the pressure cadence")
            assert(w.maxAlive == 4, "it tops the board up toward the opening strength of four")
            assert(#w.composition == 2, "the trickle is half the opening line, rounded up")
            assert(w.composition[1] == "character_bandit", "drawn from the encounter's own roster")
        end,
    },
    {
        name = "an authored wave list is left alone, and a killAll gets none",
        fn = function()
            local authored = { { at = 5, composition = { "character_bandit" } } }
            local reach = Arena.build({}, {
                party = { "character_rowan" }, composition = function() return { "character_bandit" } end,
                objective = { type = "reach", region = "far", waves = authored }, seed = 4,
            })
            assert(reach.objective.waves == authored, "an authored wave list is never overwritten")

            local kill = Arena.build({}, {
                party = { "character_rowan" }, composition = function() return { "character_bandit" } end,
                objective = { type = "killAll" }, seed = 4,
            })
            assert(kill.objective.waves == nil,
                "only the two pressure objectives get the endless-wave default")
        end,
    },
    {
        -- A survive whose opening line can be killed is a killAll wearing a stopwatch. The tide is what
        -- the duration is a duration OF, so the same endless reinforcement a reach fight gets is handed
        -- to a survive -- and an author who wants a finite one opts out with an explicit `waves` list.
        name = "a survive is dealt the same endless tide, and can opt out of it",
        fn = function()
            local arena = Arena.build({}, {
                party = { "character_rowan" },
                composition = function() return { "character_wolf_grunt", "character_wolf_grunt" } end,
                objective = { type = "survive", duration = 36 }, seed = 5,
            })
            local w = arena.objective.waves and arena.objective.waves[1]
            assert(w, "a survive fight should carry a synthesized wave")
            assert(w.every == Arena.PRESSURE_WAVE_PERIOD, "it recurs rather than firing once")
            assert(w.count == nil, "and it is uncapped -- the tide does not run out")
            assert(w.maxAlive == 2, "topping the board up toward the opening strength")
            assert(w.composition[1] == "character_wolf_grunt", "drawn from the wood's own roster")

            local finite = Arena.build({}, {
                party = { "character_rowan" },
                composition = function() return { "character_wolf_grunt" } end,
                objective = { type = "survive", duration = 36, waves = {} }, seed = 5,
            })
            assert(#finite.objective.waves == 0, "an explicit empty list is an opt-out, not an absence")
        end,
    },
    {
        name = "resolving an objective copies it rather than writing tiles into the blueprint",
        fn = function()
            -- The shape a quest blueprint hands over -- immutable, and reused next run.
            local blueprint = { type = "reach", region = "far" }
            local arena = Arena.build({}, {
                party = { "character_rowan" },
                composition = function() return { "character_bandit" } end,
                objective = blueprint, seed = 7,
            })
            assert(#arena.objective.tiles > 0, "the built arena should carry resolved tiles")
            assert(blueprint.tiles == nil, "the blueprint must not have been mutated")
        end,
    },
    {
        name = "reach is won by any one body on the ground, not the whole party",
        fn = function()
            local goal = { { x = 3, y = 1 } }
            local combat = fakeCombat({ unit("party", 3, 8), unit("party", 4, 8) },
                { type = "reach", tiles = goal })
            assert(Combat.evaluate(combat) == nil, "nobody across yet")

            combat.units[1].x, combat.units[1].y = 3, 1
            assert(Combat.evaluate(combat) == "win", "one body across ends it; stragglers do not matter")
        end,
    },
    {
        name = "an enemy standing on the ground contests it and stops the hold count",
        fn = function()
            local ground = { { x = 4, y = 4 } }
            local combat = fakeCombat({ unit("party", 4, 4), unit("enemy", 9, 9) }, { type = "hold", tiles = ground })
            assert(Combat.holdsGround(combat, ground), "party alone on the tile holds it")

            combat.units[2].x, combat.units[2].y = 4, 4 -- an enemy boot on the same ground
            assert(not Combat.holdsGround(combat, ground), "a contested tile is not held")

            combat.units[2].alive = false
            assert(Combat.holdsGround(combat, ground), "a corpse contests nothing")
        end,
    },
    {
        name = "hold banks only the ticks the ground was actually held",
        fn = function()
            local ground = { { x = 4, y = 4 } }
            local combat = fakeCombat({ unit("party", 1, 1), unit("enemy", 9, 9) }, { type = "hold", tiles = ground, duration = 10 })

            Combat.accrueHold(combat, 5) -- nobody on it: banks nothing
            assert(combat.heldTicks == 0, "time off the ground must not count, got " .. combat.heldTicks)

            combat.units[1].x, combat.units[1].y = 4, 4
            Combat.accrueHold(combat, 5)
            assert(combat.heldTicks == 5, "time on the ground counts, got " .. combat.heldTicks)
            assert(Combat.evaluate(combat) == nil, "the duration is 10 ticks; 5 is not there yet")

            Combat.accrueHold(combat, 5)
            assert(Combat.evaluate(combat) == "win", "10 banked ticks is the duration asked for")
        end,
    },
    {
        name = "a hold without orKillAll still ends on a cleared board, once no wave is owed",
        fn = function()
            -- The High Glade: every body felled and lying on its downed countdown, six ticks still on the
            -- hold, nobody on the ground. Nothing is left to contest it, so the clock measures nothing.
            local ground = { { x = 4, y = 4 } }
            local foe = unit("enemy", 9, 9)
            local combat = fakeCombat({ unit("party", 1, 1), foe }, { type = "hold", tiles = ground, duration = 30 })
            assert(Combat.evaluate(combat) == nil, "a foe still standing keeps the hold open")
            foe.alive = false
            assert(Combat.evaluate(combat) == "win", "a cleared board with nothing owed is decided")

            -- ...but a wave still to come is somebody left to contest it.
            local owed = fakeCombat({ unit("party", 1, 1), unit("enemy", 9, 9) },
                { type = "hold", tiles = ground, duration = 30, waves = { { at = 50, composition = { "character_bandit" } } } })
            owed.units[2].alive = false
            assert(Combat.evaluate(owed) == nil, "a lull before a wave lands is not a win")
        end,
    },
    {
        name = "a timed objective counts its duration in ticks, the clock's own unit",
        fn = function()
            -- `duration` is quoted in the same unit `combat.clock` accumulates (elapsed initiative),
            -- so a designer's number means the ticks it says and the HUD countdown reads the same.
            -- A foe is left standing so the CLOCK is what this measures: an emptied board is its own
            -- ending (the next case), and would otherwise answer before the tick ever mattered.
            local combat = fakeCombat({ unit("party", 1, 1), unit("enemy", 8, 8) },
                { type = "survive", duration = 15 })
            combat.clock = 14
            assert(Combat.evaluate(combat) == nil, "one tick short of the duration is not done")

            combat.clock = 15
            assert(Combat.evaluate(combat) == "win", "the clock reaching the tick duration ends it")
        end,
    },
    {
        -- The other way out of a survive: there is nothing left to outlast. Standing on an empty field
        -- pressing Wait at nobody is not a fight, so the clock stops mattering the moment the last enemy
        -- falls -- see the survive branch of Combat.outcomeFor.
        name = "a cleared board ends a survive without waiting out its clock",
        fn = function()
            local combat = fakeCombat({ unit("party", 1, 1), unit("enemy", 8, 8) },
                { type = "survive", duration = 40 })
            assert(Combat.evaluate(combat) == nil, "a foe still stands, so there is still something to outlast")

            combat.units[2].alive = false
            assert(combat.clock < 40, "and the clock is nowhere near the duration")
            assert(Combat.evaluate(combat) == "win", "with the board cleared the fight is over")
        end,
    },
    {
        -- ...but not in the lull before the next muster. A waved survive is a rising tide, and clearing
        -- one set of it is not clearing the fight. states/battle.lua pulls that wave FORWARD on an empty
        -- board rather than making the player wait for its tick, which is why "arrived" is read off the
        -- wave's firing state here and not off the clock (Combat.allWavesArrived).
        name = "a survive with a wave still owed is not won by clearing the board",
        fn = function()
            local obj = { type = "survive", duration = 40, waves = { { at = 12, composition = {} } } }
            local combat = fakeCombat({ unit("party", 1, 1), unit("enemy", 8, 8, false) }, obj)
            assert(Combat.evaluate(combat) == nil, "the wave has not walked on yet")

            -- Pulled forward and fired at tick 4, well short of its authored 12: the reinforcement has
            -- arrived even though the clock says otherwise, and the board it landed on is clear again.
            combat.clock = 4
            combat.waveState = { { fires = 1, nextAt = math.huge } }
            assert(Combat.evaluate(combat) == "win", "every muster spent and nobody standing ends it")
        end,
    },
    {
        -- An endless `every` wave is never spent -- it is authored to keep coming -- so a fight carrying
        -- one is never won by emptying the board, only by its own clock.
        name = "an endless recurring wave is never spent",
        fn = function()
            local wave = { every = 12, composition = {} }
            assert(not Combat.waveSpent(wave, { fires = 3 }), "an uncapped recurrence keeps sending")
            assert(Combat.waveSpent({ every = 12, count = 3, composition = {} }, { fires = 3 }),
                "a capped one is done once it has fired its count")
            assert(Combat.waveSpent({ at = 6, composition = {} }, { fires = 1 }),
                "a one-shot is spent the moment it fires")
            assert(not Combat.waveSpent({ at = 6, composition = {} }, { fires = 0 }),
                "and is still owed until then")
        end,
    },
    {
        name = "a party wipe still loses a tile objective it was about to win",
        fn = function()
            local goal = { { x = 3, y = 1 } }
            local combat = fakeCombat({ unit("party", 3, 1, false) }, { type = "reach", tiles = goal })
            assert(Combat.evaluate(combat) == "loss", "the wipe check comes first, whatever the objective")
        end,
    },
    {
        -- An escort is a reach whose ARRIVAL matters, not whose breakthrough does. Without `who`,
        -- the player wins by sprinting a scout across and leaving the wagons standing in the road.
        name = "an escorted reach is won only by the body the objective names",
        fn = function()
            local goal = { { x = 3, y = 1 } }
            local scout = named("party", 3, 8, "character_rowan")
            local driver = named("party", 4, 8, "character_caravan_driver")
            local combat = fakeCombat({ scout, driver },
                { type = "reach", tiles = goal, who = "character_caravan_driver" })

            scout.x, scout.y = 3, 1
            assert(Combat.evaluate(combat) == nil, "the escort is not finished by whoever got there first")

            driver.x, driver.y = 3, 1
            assert(Combat.evaluate(combat) == "win", "the named charge across the line ends it")
        end,
    },
    {
        name = "a summoned duplicate cannot finish an escort for the charge it copies",
        fn = function()
            local goal = { { x = 3, y = 1 } }
            local fake = named("party", 3, 1, "character_caravan_driver")
            fake.summoned = true
            local combat = fakeCombat({ fake, named("party", 4, 8, "character_caravan_driver") },
                { type = "reach", tiles = goal, who = "character_caravan_driver" })
            assert(Combat.evaluate(combat) == nil,
                "a summon sharing the charge's id must not deliver the column for it")
        end,
    },
    {
        -- The positional handle an escortee walks on. `objectiveUnit` cannot serve here: a column is
        -- not closing on a body, it is closing on the exit.
        name = "an escort reads the objective's ground, and falls back when there is none",
        fn = function()
            local AI = require("models.ai")
            -- Seated hard left so the two candidate tiles are not equidistant (a tie would make the
            -- assertion depend on list order rather than on distance).
            local walker = named("party", 2, 8, "character_caravan_driver")

            local combat = fakeCombat({ walker }, { type = "reach", tiles = { { x = 9, y = 1 }, { x = 1, y = 1 } } })
            local tile = AI.objectiveTile(combat, walker)
            assert(tile and tile.x == 1 and tile.y == 1, "it walks at the NEAREST tile of the ground")

            assert(AI.objectiveTile(fakeCombat({ walker }, { type = "killAll" }), walker) == nil,
                "an objective naming no ground gives no tile, so `advance` falls back to approach")
            assert(AI.POSTURES.escort and AI.POSTURES.escort.move == "advance",
                "the escort posture walks for the exit")
        end,
    },

    -- -----------------------------------------------------------------------
    -- Point of view
    --
    -- Combat.evaluate answers for the side the local player is running. It used to be able to speak
    -- only for the party, which is fine while the party is always ours and never enough for a duel,
    -- where the same board has to read as a win to one player and a loss to the other.
    -- -----------------------------------------------------------------------
    {
        name = "a wipe is a loss for whoever was wiped, and killAll reads from either chair",
        fn = function()
            local partyDown = fakeCombat({ unit("party", 1, 8, false), unit("enemy", 1, 1) },
                { type = "killAll" })
            assert(Combat.outcomeFor(partyDown, "party") == "loss", "the wiped party lost")
            assert(Combat.outcomeFor(partyDown, "enemy") == "win", "the side still standing won")

            local enemyDown = fakeCombat({ unit("party", 1, 8), unit("enemy", 1, 1, false) },
                { type = "killAll" })
            assert(Combat.outcomeFor(enemyDown, "party") == "win", "the party cleared the board")
            assert(Combat.outcomeFor(enemyDown, "enemy") == "loss", "the cleared side lost")

            local ongoing = fakeCombat({ unit("party", 1, 8), unit("enemy", 1, 1) }, { type = "killAll" })
            assert(Combat.outcomeFor(ongoing, "party") == nil, "a live fight is undecided")
            assert(Combat.outcomeFor(ongoing, "enemy") == nil, "undecided from both chairs")
        end,
    },
    {
        name = "evaluate speaks for combat.playerSide, and still defaults to the party",
        fn = function()
            local c = fakeCombat({ unit("party", 1, 8), unit("enemy", 1, 1, false) }, { type = "killAll" })
            assert(Combat.evaluate(c) == "win", "with no side named it answers for the party")

            c.playerSide = "enemy"
            assert(Combat.evaluate(c) == "loss", "holding the enemy side, that board is a defeat")

            c.playerSide = "party"
            assert(Combat.evaluate(c) == "win", "and back again")
        end,
    },
    {
        -- An authored objective belongs to the party; the other side's job is only to stop it. So
        -- its standing is the party's, mirrored -- not its own separate pursuit of the same goal.
        name = "an authored objective reads to the other side as the mirror of the party's",
        fn = function()
            local walker = named("party", 1, 1, "character_rowan")
            local won = fakeCombat({ walker, unit("enemy", 5, 5) },
                { type = "reach", tiles = { { x = 1, y = 1 } } })
            assert(Combat.outcomeFor(won, "party") == "win", "the party reached the ground")
            assert(Combat.outcomeFor(won, "enemy") == "loss", "so the side meant to stop it failed")

            local open = fakeCombat({ named("party", 4, 4, "character_rowan"), unit("enemy", 5, 5) },
                { type = "reach", tiles = { { x = 1, y = 1 } } })
            assert(Combat.outcomeFor(open, "party") == nil, "still walking")
            assert(Combat.outcomeFor(open, "enemy") == nil, "still stopping them")
        end,
    },

    -- -----------------------------------------------------------------------
    -- The marked ground, read for the UI
    --
    -- Combat.objectiveGround is the ONE answer to "which tiles is this fight decided on": the board
    -- washes exactly those (ui/battle_map.lua drawObjective) and the hover tooltip describes exactly
    -- those (Combat.objectiveTileInfo -> ui/tile_tooltip.lua), so the wash and the box can never
    -- disagree about what a tile is.
    -- -----------------------------------------------------------------------
    {
        name = "objectiveGround names the tiles per type, and nothing for a body-based objective",
        fn = function()
            local ground = { { x = 4, y = 4 } }
            local hold = fakeCombat({ unit("party", 1, 1) }, { type = "hold", tiles = ground })
            assert(Combat.objectiveGround(hold)[1].x == 4, "hold marks its authored ground")

            local reach = fakeCombat({ unit("party", 1, 1) }, { type = "reach", tiles = ground })
            assert(#Combat.objectiveGround(reach) == 1, "so does reach")

            -- A defend follows the body it is fought over, since the charge WALKS.
            local driver = named("party", 6, 7, "character_caravan_driver")
            local defend = fakeCombat({ driver },
                { type = "defend", tiles = ground, protect = "character_caravan_driver" })
            local marked = Combat.objectiveGround(defend)
            assert(#marked == 1 and marked[1].x == 6 and marked[1].y == 7,
                "a defend marks where the charge stands, not the anchor region")
            driver.alive = false
            assert(#Combat.objectiveGround(defend) == 0, "a fallen charge leaves nothing to mark")

            assert(#Combat.objectiveGround(fakeCombat({}, { type = "killAll" })) == 0,
                "a fight decided on bodies marks no ground")
        end,
    },
    {
        name = "objectiveTileInfo reads only marked tiles, and reports the contest over them",
        fn = function()
            local ground = { { x = 4, y = 4 } }
            local enemy = unit("enemy", 9, 9)
            local combat = fakeCombat({ unit("party", 4, 4), enemy },
                { type = "hold", tiles = ground, duration = 10 })

            assert(Combat.objectiveTileInfo(combat, 5, 4) == nil, "an ordinary tile has no objective read")

            local info = Combat.objectiveTileInfo(combat, 4, 4)
            assert(info and info.type == "hold", "the marked tile reads as the hold")
            assert(info.holder == "party" and info.party and not info.enemy,
                "the party stands on it alone, so it holds it")
            assert(info.remaining == 10, "the whole duration is still owed, got " .. tostring(info.remaining))

            -- An enemy boot on the same ground: occupied by both, held by neither -- the distinction
            -- the board's single amber wash cannot make, and the reason the tooltip exists.
            enemy.x, enemy.y = 4, 4
            info = Combat.objectiveTileInfo(combat, 4, 4)
            assert(info.holder == nil and info.party and info.enemy, "a contested tile is held by nobody")

            combat.heldTicks = 4
            assert(Combat.objectiveTileInfo(combat, 4, 4).remaining == 6,
                "the countdown quotes the ticks still owed, not the ticks banked")
        end,
    },
    {
        name = "a reach/defend tile read carries the body the objective is pointed at",
        fn = function()
            local reach = fakeCombat({ named("party", 1, 8, "character_caravan_driver") },
                { type = "reach", tiles = { { x = 3, y = 1 } }, who = "character_caravan_driver" })
            local info = Combat.objectiveTileInfo(reach, 3, 1)
            assert(info.who == "character_caravan_driver", "the crossing names the charge that must cross")
            assert(info.remaining == nil, "a reach has no clock to quote")

            local defend = fakeCombat({ named("party", 6, 7, "character_caravan_driver") },
                { type = "defend", tiles = { { x = 4, y = 4 } }, protect = "character_caravan_driver" })
            assert(Combat.objectiveTileInfo(defend, 6, 7).protect == "character_caravan_driver",
                "the defended tile names the body being kept alive")
        end,
    },
    -- WHAT THE WORK IS, in one phrase (Combat.objectiveGoal). Two surfaces read it and they must agree:
    -- the battle HUD's objective line and the day's checklist over the overworld map, which lists one row
    -- per piece of work standing on the ground.
    {
        name = "every win type phrases its work, and a protect clause rides on top of it",
        fn = function()
            assert(Combat.objectiveGoal({ type = "killAll" }) == "Defeat every enemy",
                "a fight that names no enemy falls back to the line that is at least still true")
            assert(Combat.objectiveGoal(nil) == "Defeat every enemy", "no spec at all is still a killAll")
            assert(Combat.objectiveGoal({ type = "hold" }) == "Hold the marked ground")
            assert(Combat.objectiveGoal({ type = "control" }) == "Hold the moving node")
            assert(Combat.objectiveGoal({ type = "defend" }) == "Clear every wave")
            assert(Combat.objectiveGoal({ type = "survive" }) == "Survive")
            assert(Combat.objectiveGoal({ type = "reach" }) == "Get anyone to the far side")

            -- A body is named by its blueprint's name, never by its id.
            local hunt = Combat.objectiveGoal({ type = "assassinate", target = "character_miller_ghost" })
            assert(hunt == "Defeat The Miller's Ghost", "got " .. hunt)

            -- The rescue: clear the board WITHOUT losing the body you came for. Both halves are on the
            -- line, because either one alone is a different fight.
            local rescue = Combat.objectiveGoal({ type = "killAll", protect = "character_survivor" })
            assert(rescue == "Defeat every enemy, keep Delver alive", "got " .. rescue)

            -- ...and when the body that must cross is the body that must live, the clause folds instead
            -- of naming it twice.
            local escort = Combat.objectiveGoal({
                type = "reach", who = "character_survivor", protect = "character_survivor",
            })
            assert(escort == "Get Delver to the far side, alive", "got " .. escort)

            -- An objective that states its own line keeps it (the overruled fight's second act).
            assert(Combat.objectiveGoal({ type = "killAll", text = "The house has sent its patron" })
                == "The house has sent its patron")
        end,
    },
    -- WHO THE ENEMY IS. killAll and survive are the two win types that name nothing on their own, so each
    -- carries an authored collective for what is standing there -- and every campaign fight of either
    -- kind must author one, or the checklist is back to telling the player nothing.
    {
        name = "a killAll or survive says who it is against",
        fn = function()
            assert(Combat.objectiveGoal({ type = "killAll", enemy = "the collection party" })
                == "Defeat the collection party")
            assert(Combat.objectiveGoal({ type = "survive", enemy = "the roused wood" })
                == "Survive the roused wood")
            -- ...and the loss condition still rides on top of it.
            local goal = Combat.objectiveGoal({ type = "killAll", enemy = "the Lodge's runners",
                protect = "character_dire_bear" })
            assert(goal == "Defeat the Lodge's runners, keep Dire Bear alive", "got " .. goal)
        end,
    },
    {
        name = "every campaign fight with nothing else to name names its enemy",
        fn = function()
            local Quest = require("models.quest")
            for id, def in pairs(Quest.defs) do
                local spec = (def.map or {}).objective
                local win = spec and spec.win or {}
                local kind = win.type or "killAll"
                if spec and not spec.meet and (kind == "killAll" or kind == "survive") then
                    local enemy = win.enemy
                    assert(type(enemy) == "string" and #enemy > 0,
                        id .. " is a " .. kind .. " and names no enemy: it would read \"Defeat every " ..
                        "enemy\", which names nobody. Give its win an `enemy` collective")
                    -- The phrase supplies the verb; the collective must not bring its own.
                    assert(not enemy:find("^[DdSs]efeat") and not enemy:find("^[Ss]urvive"),
                        id .. "'s enemy repeats the verb: " .. enemy)
                end
            end
        end,
    },
    {
        name = "a mark two quests share is named by what it is doing, not by its blueprint",
        fn = function()
            local Quest = require("models.quest")
            -- An assassinate usually needs no `enemy`: "Defeat Luxuria, the Unbidden" is already a
            -- person. A GENERIC mark is not -- the same `character_mage` is the target of five different
            -- quests, so five rows all read "Defeat Mage" and two of them can stand on one ground at
            -- once. Sharing a blueprint is the test for it, because that is exactly when the rows
            -- collide.
            local uses = {}
            for id, def in pairs(Quest.defs) do
                local win = ((def.map or {}).objective or {}).win or {}
                if win.type == "assassinate" and win.target then
                    uses[win.target] = uses[win.target] or {}
                    table.insert(uses[win.target], { id = id, enemy = win.enemy })
                end
            end
            for target, list in pairs(uses) do
                if #list > 1 then
                    for _, use in ipairs(list) do
                        assert(type(use.enemy) == "string" and #use.enemy > 0,
                            use.id .. " marks " .. target .. ", which " .. #list .. " quests share: it " ..
                            "would read \"Defeat " .. Combat.charName(target) .. "\", the same line as " ..
                            "the others. Give its win an `enemy` epithet")
                    end
                end
            end
        end,
    },
    {
        name = "every authored quest objective says what is to be done there",
        fn = function()
            local Quest = require("models.quest")
            local Character = require("models.character")
            for id, def in pairs(Quest.defs) do
                local spec = (def.map or {}).objective
                if spec and not spec.meet then
                    local goal = Combat.objectiveGoal(spec.win)
                    assert(type(goal) == "string" and #goal > 0, id .. " phrases no work at all")
                    assert(goal ~= def.name,
                        id .. " names itself instead of its work -- a title is not an objective")
                    -- A phrase that quotes a blueprint id is one whose character was renamed or deleted:
                    -- the checklist would print "Defeat character_miller_ghost" and mean it. Listed by
                    -- key rather than packed into an array, which ipairs would cut short at the first
                    -- absent one (most objectives name no body at all).
                    local win = spec.win or {}
                    for _, key in ipairs({ "target", "who", "protect" }) do
                        local who = win[key]
                        assert(not who or Character.defs[who],
                            id .. "'s " .. key .. " points at a body that does not exist: " .. tostring(who))
                    end
                end
            end
        end,
    },

    -- ----- the escort road (data/encounters/encounter_survivors_extract.lua) -----
    {
        -- The wagon is a clock the party has to keep the road ahead of, and how far "ahead" reaches is
        -- set by how far a demon comes in one turn. A hold shorter than that stride lets the column
        -- roll into ground a demon can take back before it moves again, which is the whole of what made
        -- the crossing a stroll. Pinned against the two bodies this road actually fields, so making a
        -- demon faster fails here rather than quietly making the escort easier.
        name = "the escorted column will not roll while a demon can still close on it in one step",
        fn = function()
            local Character = require("models.character")
            local driver = Character.defs["character_caravan_driver"]
            local rule = (driver.ai or {})[1]
            assert(rule and rule.act == "wait", "the driver holds rather than fights back")
            assert(rule.when and rule.when.subject == "any_foe" and rule.when.test == "within",
                "and it holds on ANY foe standing inside the range, not just the nearest")

            local stride, who = 0, nil
            for _, id in ipairs({ "character_demon_imp_tutorial", "character_demon_grunt_tutorial" }) do
                local m = Character.defs[id].stats.movement or 0
                if m > stride then stride, who = m, id end
            end
            assert(rule.when.value >= stride,
                "the column holds for " .. tostring(rule.when.value) .. " tiles, but " .. tostring(who)
                    .. " walks " .. stride .. ": it would roll into ground a demon can take back")
        end,
    },
    {
        -- The road's tide is FINITE now (2026-12-30, the author: Act 0 "should be stupidly easy for any
        -- one to complete"). It was endless -- two imps every fourteen ticks, uncapped -- and this case
        -- held it so; measured, the wagon made it a third of the time. What still has to hold is that the
        -- list is AUTHORED, because an absent one gets the synthesized endless trickle
        -- (Arena.normalizeObjective), which would quietly put the cut press back.
        --
        -- Where it lands is the other half. The wagon is the fight's charge, and reinforcements that
        -- walk in behind a charge are not pressure on the crossing, they are a knife nobody was given a
        -- side to stand on (the same rule tests/flight_leg_spec.lua pins for the defend stop).
        name = "the extraction road's tide is authored and finite, and never lands behind the wagon",
        fn = function()
            local Encounter = require("models.encounter")
            local Character = require("models.character")
            local def = Encounter.get("encounter_survivors_extract")
            local waves = (def.objective or {}).waves
            assert(waves and #waves > 0,
                "the crossing authors its own tide rather than taking the synthesized one")
            for i, w in ipairs(waves) do
                assert(w.every == nil, "wave " .. i .. " recurs: Act 0's crossing runs dry so a cleared road can be walked")
            end

            for _, seed in ipairs({ 1, 2, 3, 4, 5 }) do
                local a = Arena.build({ day = 1 }, {
                    biome = "forest", seed = seed,
                    party = { "character_avatar", "character_rowan" },
                    allies = def.allies, composition = def.composition, objective = def.objective,
                })
                local partyUnits, enemyUnits = {}, {}
                for _, p in ipairs(a.party) do
                    partyUnits[#partyUnits + 1] = { char = Character.instantiate(p.id), x = p.x, y = p.y }
                end
                for _, s in ipairs(a.allies or {}) do
                    partyUnits[#partyUnits + 1] =
                        { char = Character.instantiate(s.id), x = s.x, y = s.y, control = "ai" }
                end
                for _, e in ipairs(a.enemies) do
                    enemyUnits[#enemyUnits + 1] = { char = Character.instantiate(e.id), x = e.x, y = e.y }
                end
                local c = Combat.new(a, partyUnits, enemyUnits)

                local wagon = Combat.protectedTiles(c, "character_caravan_driver")
                assert(#wagon == 1, "the column is on the board at the opening bell (seed " .. seed .. ")")
                local behind = Combat.nearestEdge(c, wagon[1].x, wagon[1].y)
                for wi, w in ipairs(c.objective.waves) do
                    local where = " (seed " .. seed .. ", wave " .. wi .. ")"
                    local plan = Combat.previewWaveArrival(c, w, { day = 1 })
                    assert(plan and #plan.tiles > 0, "wave " .. wi .. " finds room to land" .. where)
                    assert(plan.edge ~= behind,
                        "a reinforcement walks on from " .. plan.edge .. ", the wall the wagon has its"
                            .. " back to" .. where)
                    for _, t in ipairs(plan.tiles) do
                        local d = math.max(math.abs(t.x - wagon[1].x), math.abs(t.y - wagon[1].y))
                        assert(d >= Combat.WAVE_PROTECT_CLEARANCE,
                            "a reinforcement lands " .. d .. " tiles off the wagon" .. where)
                    end
                end
            end
        end,
    },
}
