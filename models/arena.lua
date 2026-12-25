-- Battle arena logic. When the player engages a combat encounter on the overworld
-- they drop into an 8x8 arena: the party occupies tiles on the near side, enemies
-- on the far side. This module is pure logic (no love.graphics; only love.math for a
-- seeded RNG) so it loads under the headless tests, mirroring models/overworld.lua.
--
-- A *layout* is the reusable part of an arena: tile types + spawn positions, with no
-- specific units bound yet. Both procedural generation (`generateLayout`) and curated
-- files (data/arenas/<id>.lua) produce a layout; `populate` binds party/enemy ids onto
-- its spawn points. The debug save (`serialize`/`save`) writes an arena back out as a
-- curated layout file, so a procedurally generated map can be captured and hand-edited
-- toward a curated pool.
--
--   local arena = Arena.build(
--       { prestige = 2, biome = "forest", quest = q },     -- ctx for composition()
--       { biome = "forest", party = { "character_rowan", "character_mage" },  -- spec
--         composition = function(ctx) return { "character_wolf_grunt" } end,
--         objective = { type = "killAll" }, seed = 123 })
--   -- arena = { cols, rows, tileSize, biome, tiles[y][x]={type,moveCost,walkable},
--   --           party={{id,x,y}}, enemies={{id,x,y}}, deployZone={{x,y}}, objective, seed }
--
-- `party` is where the board WOULD seat the company, and on most fights it is only the opening
-- suggestion: the player picks who stands where in the deployment phase, over `deployZone`. See
-- deployZoneFor below and docs/deployment.md.

local Registry = require("models.registry")
local Prop = require("models.prop")
local Terrain = require("models.terrain") -- the one terrain table, shared with models/overworld.lua
local Biome = require("models.biome") -- signature ground a generated board seeds (Biome.hazardFor)

local Arena = {}

Arena.COLS = 8
Arena.ROWS = 8
Arena.TILE_SIZE = 64 -- logical pixels per cell (8*64 = 512, centered in 1280x720)

-- Arena tile palette. NO LONGER DISTINCT from the overworld's types -- both are views onto
-- models/terrain.lua. The merge was made when a fight was cut straight out of the map and the two
-- layers could not be allowed to hold different opinions about the same tile; the board is built for
-- the fight again, and the merge is kept anyway, because "river" meaning one thing everywhere is worth
-- having on its own and two tables drifting apart was never the good version. Kept under this name
-- because a dozen callers, four curated arenas and three specs read `Arena.TILE_PROPS`, and the merge
-- should not also be a rename of everything that consumed the merged thing.
--
-- The property documentation now lives with the table, in models/terrain.lua. In summary:
--   * moveCost  -- terrain-weighted enter cost (Dijkstra reach + timeline; see models/combat.lua)
--   * walkable  -- may a unit occupy the tile at all
--   * sightCost -- how much this tile obstructs a line of sight that passes THROUGH it. Combat
--     sums it over the tiles between shooter and target; a line is blocked once the sum reaches
--     Combat.SIGHT_BLOCK. 0 = transparent, forest (1) is soft cover that only LOWERS sight (two
--     stacked block), the hill (2) and the mountain (solid) carry enough to block a shot on their own.
--   * bonus     -- optional positional modifiers granted to a unit STANDING on the tile, e.g.
--     { range = 1 } for high ground. Combat aggregates these (with any placed field objects) via
--     Combat.fieldBonus; a generic bag so future tiles/objects can grant other buffs the same way.
--   * tags      -- what the GROUND here is made of, for effects that ask a tile a question rather
--     than name a terrain type: "burnable" (fire creeps in -- Hazard.spread), "conductable" (lightning
--     arcs in -- Combat.conductLightning). A hazard on the tile or a status on whoever stands there
--     can carry the same tags, and Combat.tileHasTag answers across all three -- so a Rain cloud, a
--     Wet unit and a river are one thing to a lightning bolt. Add a tag, not a branch.
Arena.TILE_PROPS = Terrain.TYPES

-- What a generated board scatters for a given biome. `Arena.generateLayout` makes exactly three
-- scatter calls (a fill, a rise, a blocker) and this only chooses WHICH tile each one lays down -- the
-- counts still come from the same rng draws in the same order, so every previously generated board
-- reproduces from its seed unchanged. A biome absent here falls back to the original three.
-- EVERY COUNTRY GROWS COVER, and until this pass half of them grew none. The fill is the only one of
-- the three scatters that is ever cover, and it was cover in exactly two biomes: the default's forest
-- and (perversely, at -10 avoid) the swamp's mire. A desert filled with sand and a tundra with ice,
-- both worth nothing, which left 1-3 hills on 64 squares as the whole of the positional decision on
-- those boards -- in a game that took terrain INSTEAD of facing precisely so that where you stand
-- would be the decision (docs/accuracy.md, docs/terrain.md).
--
-- So the desert fills with dunes and the tundra with drifts: the forest's own numbers wearing each
-- country's material, which is the parity the fill was always supposed to carry.
--
-- NO FOURTH SCATTER, and that is the constraint that shaped this. Arena.generateLayout still makes
-- exactly three draws in exactly the order it always did, so every stored seed still produces the board
-- it always produced -- the same shape, the same walls, the same walkable print. What changed is what
-- the tiles are MADE of, which is the one thing this table has ever decided.
Arena.BIOME_TERRAIN = {
    default  = { fill = "forest", rise = "hill", block = "mountain" },
    -- Lust's circle, and the one entry that is a copy of the default rather than a departure from it.
    -- It is written out anyway: `forest` fell through to the fallback for its whole life, which was
    -- the right BOARD by luck and an unanswerable table by design -- there was no way to tell a biome
    -- that meant to take the default from one nobody had got round to (which is exactly what castle
    -- and underworld turned out to be). A fall-through that produces a playable board is the worst
    -- kind of hole, so the table now answers for every biome that exists and `default` is left as what
    -- its name says: the answer for an id nothing declares.
    forest   = { fill = "forest", rise = "hill", block = "mountain" },
    desert   = { fill = "dune",   rise = "hill", block = "mountain" },
    -- THE MELTWATER REACH, AND ITS WALLS ARE THE LEADS. The biome is named for the water that did not set
    -- (data/biomes/tundra.lua) and its boards were walled in rock, so not one tile of meltwater reached a
    -- fight. `deep` is the swamp's substitution below, for the swamp's reason: unwalkable exactly as the
    -- mountain was, so the three draws and the walkable print of every seed are unchanged -- the walls are
    -- open water now, sight-clear and drowning, painted in the tileset's meltwater (`river` role).
    tundra   = { fill = "drift",  rise = "hill", block = "deep" },
    volcanic = { fill = "rough",  rise = "hill", block = "lava" },
    -- THE FEN, AND ITS WALLS ARE WATER. The blocker was `mountain` -- a rock face in a bog, which
    -- nobody ever looked at twice because it produced a playable board. It is `deep` now: the thing a
    -- swamp is walled by is the part of the swamp that is too deep to wade.
    --
    -- IT MOVES NOT ONE TILE OF TOPOLOGY. The generator makes the same three draws in the same order and
    -- lays a blocker in the same places; `deep` is unwalkable exactly as `mountain` was, so the walkable
    -- print of every seeded board is bit-for-bit what it was. What changed is what the walls are MADE
    -- of -- which is the only thing this table has ever decided (see the parity pass above), and
    -- `volcanic` has shipped a non-mountain blocker since long before this.
    swamp    = { fill = "mire",   rise = "forest", block = "deep" },
    -- THE SWAMP KEEPS ITS HOSTILE FLOOR, and it is the deliberate exception to the paragraph above. A
    -- mire that stopped punishing the body standing in it would stop being a swamp; the cover here is
    -- the `rise` instead (a stand of trees out of the water), which is thinner than elsewhere on
    -- purpose -- a bog is supposed to be a bad place to be caught.
    --
    -- PRIDE'S CIRCLE AND GREED'S, both of which fell through to `default` and rolled FOREST boards --
    -- a fortress and a cavern made of woodland, because neither id was ever written down here
    -- (Descent.SINS maps pride -> castle and greed -> underworld). The castle's cover is the fort,
    -- which is the one biome a built work belongs to and the reason the tile has somewhere to live;
    -- its rampart is already set masonry in that tileset, so the two agree about who built the place.
    castle   = { fill = "fort", rise = "hill", block = "mountain" },
    -- PRIDE'S OWN GROUND, once Lust took the castle off her (Descent.SINS). It shares the castle's
    -- built `fill`, because a tower is masonry either way and the fort tile is where a built work
    -- lives -- but the two must not roll the same board or they are one stratum with two names.
    --
    -- SO THE BLOCKER IS THE DROP. A keep's solid is a rampart you go around; up here the thing you
    -- cannot cross is open air between spans, which `deep` already models exactly -- unwalkable,
    -- sight-clear, and lethal to be put into (data/hazards/hazard_deep_water.lua stands on it). You see
    -- the whole board and can be pushed off it, which is the difference between climbing and being
    -- indoors, and it is the one substitution that costs the generator nothing.
    spire    = { fill = "fort", rise = "rough", block = "deep" },
    -- Under the city: a broken stone floor with scree across it. `rough` is thin cover (+10) and is
    -- meant to be -- there is nothing growing down here to hide behind, only the floor's own wreckage.
    -- ...AND ITS BLOCKER IS THE FLOODED VAULT. A cavern under a city is under its water table too, so
    -- the walls of an underworld board are channels of black water rather than rock faces -- the same
    -- one-word substitution the swamp takes below, for the same reason: it costs the generator nothing
    -- and it gives the tile a second circle to live in.
    underworld = { fill = "rough", rise = "hill", block = "deep" },
    -- GREED'S DEEPS (data/biomes/cave.lua): the Underworld's carve with the mountain's own rock for walls,
    -- and scree underfoot for thin cover. THE RISE IS A LAVA PIT (2026-09-24, Keno: "the biome should also
    -- have lava pit tiles") -- one to three of them, the mine struck too deep, impassable and no bar to a
    -- line of sight, the colosseum's precedent for a rise that is not high ground. The rock stays the
    -- blocker so the Deeps and the Cinderfall Flows (whose blocker IS lava) never scatter the same board.
    cave = { fill = "rough", rise = "lava", block = "mountain" },
    -- The bowl. Sand underfoot like the desert, but the rise is a blocker rather than a hill, and so
    -- is the blocker: there is no high ground in an arena and no landform anyone climbs -- everything
    -- standing on this floor was carried in and set down for the card.
    --
    -- AND IT KEEPS ITS BARE FLOOR while every other biome gains cover. An arena is swept between cards
    -- and the crowd paid to see the exchange, not to watch two men hide from each other. It is the one
    -- board in the game where there is nowhere to stand but in the open, and that is the fight it is.
    colosseum = { fill = "sand",  rise = "mountain", block = "mountain" },
}

-- THE TILES THAT STAND A ZONE ON THEMSELVES, and the zone each stands. Ground that HEALS and ground
-- that BOGS are both hazards in this codebase --
-- has been since long before the fort existed (data/hazards/hazard_heal.lua, hazard_renewal.lua),
-- it is already drawn by the field shader, already sought by the enemy planner through
-- Hazard.tileBias, and already grants Regeneration on the zone-bound terms models/hazard.lua sets out.
-- So the fort does not grow a `regen` key on Terrain.TYPES that the turn loop, the tooltip and the AI
-- would each have to be taught separately; it stands a zone on itself, and every one of those reads it
-- for free. One word per mechanic.
--
-- UNOWNED, WHICH IS THE WHOLE OF WHAT MAKES THE FORT A FORT. Hazard.allied answers true for a zone
-- with no `side`, so the fort's zone is allied to BOTH companies -- it belongs to whoever got there
-- first, and taking it off somebody is the same act as holding it. An owned zone would have made the
-- fort a piece of the defender's kit rather than a piece of the board.
--
-- AND THE MIRE FINALLY BITES. It was the one floor in the table defined entirely by subtraction --
-- three to enter, -10 avoid, and nothing else -- which made it ground nobody ever decided about, only
-- routed around. Fire Emblem's poison swamp takes something off you for standing in it; ours mires
-- you, which is the same sentence in this game's vocabulary (Mired doubles what a step and a cast
-- cost, and being zone-bound it lifts the instant you wade clear). Quicksand is a hazard that already
-- existed, already reads as hostile to the planner, and already has a tested path for a body that
-- started its turn standing in it -- so this is the mire admitting what it always was rather than a
-- new rule.
--
-- THE THIRD AND FOURTH ENTRIES ARE WATER, and between them they are the whole of what the naga pass
-- added to the board. The shallows SOAK whoever wades them (Wet lingers, so you come out of the water
-- still wet and dry on the status's own clock), and the deep DROWNS whoever is put into it. Both are
-- the same seam the fort and the mire already use, which is the point: ground that does something to
-- you is a hazard here, and there was never a reason for ground that kills to be the exception.
--
-- hazard_deep_water sits on a tile nothing can STAND on, which is the one thing Hazard.place refuses --
-- so it has an exception for exactly this (`drowns`), argued there. A drowning zone on walkable ground
-- would be a different and much worse feature.
Arena.TERRAIN_ZONES = {
    fort    = { id = "hazard_renewal", duration = 9999 },
    mire    = { id = "hazard_quicksand", duration = 9999 },
    water   = { id = "hazard_shallows", duration = 9999 },
    deep    = { id = "hazard_deep_water", duration = 9999 },
}

-- Every tile on `tiles` that stands a zone on itself, as hazard specs to be appended to a layout's own
-- list. NO RNG AT ALL -- it walks the finished ground and answers -- which is what lets it be called
-- from the procedural path without moving a single draw, and from the curated path so a fort or a
-- bog laid by hand behaves exactly as a rolled one does. A board holding neither answers with an empty
-- list, which is most boards.
--
-- `duration` is quoted huge rather than left to the def: these zones answer to the GROUND, which does
-- not expire, where an ability's patch of quicksand answers to the twenty ticks it was cast for. Same
-- id, two lifespans, and the difference is exactly the difference between a spell and a place.
function Arena.terrainZones(tiles, rows, cols)
    local out = {}
    for y = 1, rows or 0 do
        local line = tiles[y]
        for x = 1, cols or 0 do
            local spec = line and Arena.TERRAIN_ZONES[line[x]]
            if spec then
                out[#out + 1] = { id = spec.id, x = x, y = y, duration = spec.duration }
            end
        end
    end
    return out
end

-- The terrain palette for `biome`, always a complete table (see Arena.BIOME_TERRAIN).
function Arena.terrainFor(biome)
    return Arena.BIOME_TERRAIN[biome or "default"] or Arena.BIOME_TERRAIN.default
end

-- WHAT THE GROUND OUTSIDE DOES TO THE BOARD: nothing but name the biome, and that is the whole of it.
--
-- Two mechanisms have stood here and both are gone. The first GUESSED at the ground: Overworld:groundAt
-- voted over a 5x5 neighbourhood to name a tile a crossing or a rock field or open grass, and
-- GROUND_PROFILES picked scatter ranges so a rolled board would resemble it. The second stopped guessing
-- and cut the fight straight out of the map (Arena.fromGrid) -- the thicket that walled the trail was the
-- thicket you fought around, the river was the river.
--
-- THE BOARD IS BUILT FOR THE FIGHT, not inherited from the country around it. What the map window bought
-- in continuity it paid for in shape: the ground you happen to be standing on when something finds you is
-- not an arena, and a board cut from it is a defile as often as a hall. So a campaign fight rolls or
-- picks a board like every other fight does (Arena.pickLayout), and the only thing the overworld still
-- says about it is the BIOME -- which tile the fill, the rise and the blocker are made of
-- (Arena.BIOME_TERRAIN). Tundra fights on ice, volcanic fights around lava, and both of them fight on
-- ground that was shaped to be fought on.
--
-- One guarantee went with the profiles: `band = "cross"` promised a crossing exactly one free ford, tuned
-- so the board could never be cut in half. Nothing lays a channel across a fight board now -- the water
-- a board holds is its `block` scatter (the tundra's leads, the fen's deep), which sits only on the middle
-- band and never walls a side off, and tests/arena_spec.lua's "never strands a spawn" case holds that.

-- Default objective when an encounter/quest doesn't specify one.
local DEFAULT_OBJECTIVE = { type = "killAll" }

-- Curated arenas: data/arenas/<id>.lua, each a layout tagged with `biome`.
Arena.defs = Registry.load("data/arenas", "data.arenas")

-- ---------------------------------------------------------------------------
-- Composition & objective resolution
-- ---------------------------------------------------------------------------

-- Resolve an encounter's `composition` (a function(ctx) or a plain id list) to a
-- flat list of character ids. A nil composition falls back to a single generic foe.
function Arena.resolveComposition(composition, ctx)
    if type(composition) == "function" then
        return composition(ctx or {}) or {}
    elseif type(composition) == "table" then
        return composition
    end
    return { "character_bandit" }
end

-- ---------------------------------------------------------------------------
-- The enemy ceiling
-- ---------------------------------------------------------------------------

-- The most bodies a fight may OPEN with, by the quest's authored difficulty.
--
-- Every objective in the game sizes its own enemy list with a formula off the player's prestige --
-- `2 + math.floor((ctx.prestige or 1) / 2)` and its neighbours, across 91 quest files -- and nothing
-- bounded the result. Prestige is a lifetime total that never resets and that New Game+ carries
-- forward (Player.newGamePlus), so the input grows without limit: the `/2` quests reach 71 bodies by
-- the campaign's ~138 prestige and 140 in a second run. That is not a difficulty curve, it is an
-- unbounded one that happens to start in the right place.
--
-- The head-count was the wrong axis to have reached for anyway, twice over. Enemies ALREADY scale --
-- Growth.ENEMY_LEVEL_LAG holds ordinary stock at 0.9x the player's level, so the fight keeps its edge
-- without another body being added -- and adding bodies is SUPER-linear difficulty besides, because
-- action economy compounds: four units against seventy eat seventy attacks a round and land four.
--
-- So the ceiling is small and flat. What a quest is allowed to grow is which enemies it fields and how
-- deep they are, not how many stand there.
Arena.ENEMY_CAP = { Easy = 6, Normal = 9, Hard = 12 }
Arena.DEFAULT_ENEMY_CAP = 9 -- an encounter with no quest behind it (a roadside fight) reads as Normal

-- TWO FIGHT TIERS, and the ordinary one is small.
--
-- The caps above were sized when a run held eight or nine fights and every one of them was an event. A
-- descent holds ten or twelve stops per FLOOR, which only works if an ordinary fight is a two-minute
-- skirmish rather than a six-minute set-piece -- ten set-pieces is an evening, not a level. So the
-- ceiling now depends on WHAT KIND of stop this is:
--
--   skirmish   an ordinary road fight     2-4 bodies    the texture between the things that matter
--   set-piece  a guardian, a general,     6-12 bodies   the thing that matters
--              a quest objective
--
-- Keyed on the encounter's `kind`, which every encounter blueprint already declares and which
-- models/spoils.lua already keys its salvage table on (SALVAGE_CRAFT / SALVAGE_HOUSE) -- so this is the
-- existing vocabulary rather than a second one. A kind with no entry here (`objective`, and anything
-- authored later) falls through to the quest's difficulty exactly as before, which is what keeps every
-- campaign objective fighting at the size it was balanced at.
--
-- Difficulty for the skirmish tier comes from Growth.ENEMY_LEVEL_LAG and from what is standing there,
-- never from how many -- which is the argument the block above already makes, now actually applied to
-- the fights the player spends most of their time in.
Arena.SKIRMISH_CAP = 4
Arena.ELITE_CAP = 6
-- `pack` is the fight standing over a company's own dropped kit (models/descent.lua). Elite tier rather
-- than skirmish, because a big pile draws a full rival company and clamping that to four would cut the
-- anchors off the combo the draw is made of -- and rather than set-piece, because the fall-through for
-- an unnamed kind is the quest difficulty, which is the stair guardian's ceiling. Getting your bag back
-- is a hard fight; it is not a boss.
Arena.CAP_BY_KIND = { combat = Arena.SKIRMISH_CAP, elite = Arena.ELITE_CAP, pack = Arena.ELITE_CAP }

-- WHICH TIERS A FLOOR'S OWN CEILING MAY NOT CUT (`quest.enemyCap`, below).
--
-- An elite is the exception a floor is measured against rather than a stop on it -- the thing a
-- short-handed company walks around and comes back for -- so a ceiling written to size the ORDINARY
-- fight has no business trimming it. Everything else the floor seats is fair game; the one other way
-- out is a fight naming `enemyCap = false` on its own spec, which is how a stair guardian keeps the
-- guard the circle gave it (models/descent.lua's floorObjectives).
Arena.UNCAPPED_KINDS = { elite = true }

-- A PER-BOARD CEILING, RETIRED WITH THE BOARD THAT NEEDED ONE. While a fight was taken on a window of
-- the map, a defile and a hall were the same encounter on wildly different amounts of floor, so the cap
-- had to be converted out of whatever walkable ground the box happened to hold (6 tiles an enemy, never
-- below 2). Every board is a purpose-built 8x8 again, so the tier alone describes it and the tiles have
-- nothing left to say.

-- `override` is the fight's OWN ceiling, off its spec, and it beats the quest's: `false` opts a single
-- fight out of a floor-wide cut, a number replaces it. Nil (every caller that does not pass one) reads
-- the quest.
function Arena.enemyCap(ctx, override)
    -- The kind wins where it has an opinion. Read off ctx rather than off a blueprint so the two
    -- callers that must agree -- the real fight (Arena.build) and the rating the overworld marker is
    -- drawn from (Muster.encounter) -- cannot drift: a marker that priced a nine-body fight the player
    -- then meets as four is worse than no marker at all.
    local byKind = ctx and ctx.encounterKind and Arena.CAP_BY_KIND[ctx.encounterKind]
    -- ...unless the ENCOUNTER names its own (`enemyCap` on the blueprint, threaded in as `encounterCap`): a
    -- swarm that is meant to arrive wider than its tier -- the Night Flight's five bats round a Fledgling
    -- (Wrath's vampires, Keno's round-1 note "many bats ok"). The floor's own ceiling below still cuts it.
    if ctx and ctx.encounterCap then byKind = ctx.encounterCap end
    local quest = ctx and ctx.quest
    local cap = byKind or (quest and Arena.ENEMY_CAP[quest.difficulty]) or Arena.DEFAULT_ENEMY_CAP

    -- ...AND A GROUND MAY FIELD A SMALLER FIGHT THAN ITS TIER SAYS.
    --
    -- The tiers above describe what a fight IS -- a skirmish, a set-piece -- which is a fact about the
    -- encounter table and the same on every board. What it cannot say is how many bodies are standing
    -- opposite, and the shallow end of a descent is walked by a company that has not been assembled yet
    -- (models/descent.lua's OPENING_CAP): two, against a skirmish tier written for four. Action economy
    -- is super-linear in both directions -- the argument ENEMY_CAP already makes about the far side is
    -- the same one that makes a four-body fight a different game when you brought two -- so the opening
    -- floor names a ceiling and everything seated on it is cut to fit.
    --
    -- A CEILING, NEVER A RAISE. `math.min`, so a quest naming one can only ever take bodies off a fight;
    -- there is no way to grow a skirmish into a set-piece from here, which is the property that makes it
    -- safe to stamp on a synthesized descriptor.
    local floorCap = override
    if floorCap == nil then floorCap = quest and quest.enemyCap end
    if floorCap and not Arena.UNCAPPED_KINDS[(ctx and ctx.encounterKind) or ""] then
        cap = math.min(cap, floorCap)
    end

    return cap
end

-- Cut `ids` down to `cap`, keeping the NAMED CAST first: one of every distinct id, in authored order,
-- before any repeated filler.
--
-- Preserving the named cast is a WINNABILITY rule, not a nicety. 43 quests win by
-- `type = "assassinate", target = "character_bandit_chief"`, and others name a `protect` ally; drop the
-- target and the objective cannot be completed at all -- a softlock, not a harder fight. Every
-- composition in the game happens to list its named unit first today, so a naive tail-truncation would
-- survive by luck; this makes it survive by construction, which is what the 93rd quest will need.
--
-- When the DISTINCT ids alone exceed the cap, the cap yields. An author who lists fourteen individually
-- named characters has made a deliberate choice about one fight; the ceiling exists to stop a prestige
-- FORMULA running away, and it should not silently overrule a hand-written cast list.
function Arena.clampComposition(ids, cap)
    ids = ids or {}
    if not cap or #ids <= cap then return ids end

    local kept, seenId, usedIndex = {}, {}, {}
    for i, id in ipairs(ids) do
        if not seenId[id] then
            seenId[id] = true
            usedIndex[i] = true
            kept[#kept + 1] = id
        end
    end
    -- The named cast is in; top up to the cap from the filler, in the order it was authored.
    for i, id in ipairs(ids) do
        if #kept >= cap then break end
        if not usedIndex[i] then kept[#kept + 1] = id end
    end
    return kept
end

-- Is (x, y) ground a unit can stand on? Reads the layout's type strings through TILE_PROPS,
-- which is the same table hydrateTiles expands -- so a region can never hand out a tile that
-- an objective is then unable to be satisfied on.
local function walkableAt(layout, x, y)
    if x < 1 or y < 1 or x > layout.cols or y > layout.rows then return false end
    local t = (layout.tiles[y] and layout.tiles[y][x]) or "ground"
    local props = Arena.TILE_PROPS[t] or Arena.TILE_PROPS.ground
    return props.walkable
end

-- Objective REGIONS: a symbolic patch of ground an objective is pointed at, resolved against
-- the board once it exists.
--
-- This indirection is the whole reason `reach` and `hold` can be used by an ordinary quest. Quest
-- boards are GENERATED per run (Arena.generateLayout, off the quest's biome and a seed), so a
-- blueprint cannot name coordinates -- there is no board yet when it is written, and the one it
-- gets will be different next time. It names a SHAPE instead, and the arena finds it.
--
-- A curated arena that does know its own geometry can skip all of this and author
-- `win = { type = "reach", tiles = { { x = 3, y = 1 } } }` outright; an explicit `tiles` list is
-- never overwritten.
Arena.OBJECTIVE_REGIONS = {
    -- The far edge -- the side of the board the party did not land on. What crossing means.
    far = function(layout)
        local sum, n = 0, 0
        for _, s in ipairs(layout.partySpawns or {}) do sum, n = sum + s.y, n + 1 end
        -- Measured off the party's own spawns rather than hardcoding a row, so the region is
        -- still correct if a curated arena seats the party at the top instead of the bottom.
        local avg = (n > 0) and (sum / n) or layout.rows
        local goalY = (avg > layout.rows / 2) and 1 or layout.rows
        local tiles = {}
        for x = 1, layout.cols do
            if walkableAt(layout, x, goalY) then tiles[#tiles + 1] = { x = x, y = goalY } end
        end
        return tiles
    end,
    -- The middle ground: the 2x2 at the board's heart, which is the ground two lines meet over.
    center = function(layout)
        local cx, cy = math.floor(layout.cols / 2), math.floor(layout.rows / 2)
        local tiles = {}
        for y = cy, cy + 1 do
            for x = cx, cx + 1 do
                if walkableAt(layout, x, y) then tiles[#tiles + 1] = { x = x, y = y } end
            end
        end
        return tiles
    end,
    -- Just ahead of the party's own line -- the row two steps toward mid-board from where the party
    -- lands. A protected unit anchored here stands close enough for the party to interpose on turn 1
    -- (unlike `center`, which the enemy reaches first). Measured off the party's spawns like `far`, so
    -- it still points inward if a curated map seats the party at the top instead of the bottom.
    -- The edge the party LANDED on -- the way back out. A rescue walks its charge home across it, and a
    -- runner that has to get past the company to leave (an `escape` clause) is making for it.
    near = function(layout)
        local sum, n = 0, 0
        for _, s in ipairs(layout.partySpawns or {}) do sum, n = sum + s.y, n + 1 end
        local avg = (n > 0) and (sum / n) or layout.rows
        local goalY = (avg > layout.rows / 2) and layout.rows or 1
        local tiles = {}
        for x = 1, layout.cols do
            if walkableAt(layout, x, goalY) then tiles[#tiles + 1] = { x = x, y = goalY } end
        end
        return tiles
    end,
    rally = function(layout)
        local sum, n = 0, 0
        for _, s in ipairs(layout.partySpawns or {}) do sum, n = sum + s.y, n + 1 end
        local avg = (n > 0) and (sum / n) or layout.rows
        local dir = (avg > layout.rows / 2) and -1 or 1 -- step toward the center
        local goalY = math.max(1, math.min(layout.rows, math.floor(avg + dir * 2 + 0.5)))
        local tiles = {}
        for x = 1, layout.cols do
            if walkableAt(layout, x, goalY) then tiles[#tiles + 1] = { x = x, y = goalY } end
        end
        return tiles
    end,
}

-- How many tiles a region would have offered on this board with nothing in the way: the size its
-- fallback owes. Capped at four (the centre's own 2x2) so a buried EDGE region does not come back as
-- a whole row of scattered ground.
local function nominalRegionSize(region, layout)
    local clear = { cols = layout.cols, rows = layout.rows, tiles = {},
        partySpawns = layout.partySpawns, enemySpawns = layout.enemySpawns }
    for y = 1, layout.rows do
        clear.tiles[y] = {}
        for x = 1, layout.cols do clear.tiles[y][x] = "ground" end
    end
    return math.max(1, math.min(4, #region(clear)))
end

-- The fallback when a region's own ground is all blocked: the walkable tiles NEAREST THE MIDLINE
-- BETWEEN THE TWO SIDES, grown into one contiguous patch of the region's nominal size where the ground
-- allows. It used to take the first walkable tile scanning from (1,1), which on a board with mountains
-- at its heart put a one-tile hold in the corner beside the enemy line.
--
-- The midline, not the board's centre: the row halfway between the party's spawn rows and the enemy's
-- (their means), at the board's middle column. On a board where one side lands deep and the other
-- shallow the geometric centre is nearer one of them, and a hold is meant to be ground both sides have
-- to walk to. With no spawns on one side the board's centre row stands in for the midline.
--
-- A tile on or next to EITHER side's spawn rows is used only when nothing else on the board is walkable
-- -- the enemy's because a hold there is theirs at the bell, the party's because a hold the company
-- lands on is no hold at all.
local function centreFallback(layout, want)
    local function meanRow(spawns)
        local sum, n = 0, 0
        for _, s in ipairs(spawns or {}) do sum, n = sum + s.y, n + 1 end
        return n > 0 and (sum / n) or nil
    end
    local cx = (layout.cols + 1) / 2
    local pRow, eRow = meanRow(layout.partySpawns), meanRow(layout.enemySpawns)
    local cy = (pRow and eRow) and ((pRow + eRow) / 2) or ((layout.rows + 1) / 2)
    local sideRow = {}
    for _, list in ipairs({ layout.enemySpawns or {}, layout.partySpawns or {} }) do
        for _, s in ipairs(list) do
            for dy = -1, 1 do sideRow[s.y + dy] = true end
        end
    end
    local function rank(x, y)
        local d = (x - cx) * (x - cx) + (y - cy) * (y - cy)
        return (sideRow[y] and 100000 or 0) + d
    end
    local pool = {}
    for y = 1, layout.rows do
        for x = 1, layout.cols do
            if walkableAt(layout, x, y) then pool[#pool + 1] = { x = x, y = y, r = rank(x, y) } end
        end
    end
    -- Nearest first; ties broken by row then column so the pick is the same every time.
    table.sort(pool, function(a, b)
        if a.r ~= b.r then return a.r < b.r end
        if a.y ~= b.y then return a.y < b.y end
        return a.x < b.x
    end)
    if #pool == 0 then return {} end
    local banned = (pool[1].r < 100000) -- any clean tile exists: never touch either side's rows
    local taken, out = {}, {}
    local function take(t)
        taken[t.y * 1000 + t.x] = true
        out[#out + 1] = { x = t.x, y = t.y }
    end
    take(pool[1])
    while #out < want do
        -- Best untaken tile that touches the patch; failing that, the best untaken tile at all.
        local pick
        for _, t in ipairs(pool) do
            if not taken[t.y * 1000 + t.x] and not (banned and t.r >= 100000) then
                local touches = taken[t.y * 1000 + t.x - 1] or taken[t.y * 1000 + t.x + 1]
                    or taken[(t.y - 1) * 1000 + t.x] or taken[(t.y + 1) * 1000 + t.x]
                if touches then pick = t; break end
                pick = pick or t
            end
        end
        if not pick then break end
        -- `pick` holds the first touching tile if the loop broke on one, else the best loose tile.
        take(pick)
    end
    return out
end

-- Resolve a region name to concrete tiles, widening the search if the board's scatter happened
-- to bury the whole patch under obstacles. An objective with no reachable tile is unwinnable, and
-- a generated board is allowed to be unlucky -- so this never returns empty while ANY walkable
-- tile exists.
function Arena.resolveRegion(name, layout)
    local region = Arena.OBJECTIVE_REGIONS[name] or Arena.OBJECTIVE_REGIONS.center
    local tiles = region(layout)
    if #tiles > 0 then return tiles end
    return centreFallback(layout, nominalRegionSize(region, layout))
end

-- `props` less every one standing on the objective's ground: its `tiles` (a hold, a reach, a defend
-- anchor) and a runner's `escapeTiles`. A prop is furniture to be fought around, and a crate on the
-- hold is a hold nobody can stand on until it is broken. Always a fresh list; the input is not touched.
function Arena.propsOffObjective(props, objective)
    local ground = {}
    for _, field in ipairs({ "tiles", "escapeTiles" }) do
        for _, t in ipairs((objective and objective[field]) or {}) do ground[t.y * 1000 + t.x] = true end
    end
    local out = {}
    for _, p in ipairs(props or {}) do
        if not ground[p.y * 1000 + p.x] then out[#out + 1] = p end
    end
    return out
end

-- How often (in ticks) a synthesized endless reinforcement tops the board back up, and how the trickle
-- relates to the opening line (pressureWave below). Two objectives are handed one, for the same reason:
-- a road you have to WALK across can't be won by clearing the field, and neither can a clock you have
-- to OUTLAST. Fresh enemies keep coming until the escort arrives or the duration runs out.
Arena.PRESSURE_WAVE_PERIOD = 12

-- Build the endless reinforcement a reach or survive objective fights against, drawn from the SAME
-- roster the opening line came from (`enemyIds`) so a demon road refills with demons and a forsworn ruin
-- with forsworn -- no per-encounter authoring, no hardcoded ids. `maxAlive` holds the recurrence at the
-- opening strength (it tops up toward that count rather than piling on), and the trickle is half the
-- opening line, rounded up, walking in from all sides so it threatens the column's flanks, not just
-- its front. Returns nil when there is no roster to draw from (nothing to reinforce with).
local function pressureWave(enemyIds)
    if not enemyIds or #enemyIds == 0 then return nil end
    local trickle = {}
    for i = 1, math.max(1, math.ceil(#enemyIds / 2)) do trickle[i] = enemyIds[i] end
    return { every = Arena.PRESSURE_WAVE_PERIOD, composition = trickle,
             from = "surround", maxAlive = #enemyIds }
end

-- Copy the objective and, for the tile-based win types, stamp the ground onto it. Copied rather
-- than mutated: `spec.objective` comes straight off an immutable quest blueprint, and writing
-- resolved tiles into it would leak one run's board into the next (tests/quest_spec.lua pins that).
-- `enemyIds` is the resolved opening composition, the roster a synthesized pressure wave draws from.
local function normalizeObjective(obj, layout, enemyIds)
    if not obj or not obj.type then return { type = DEFAULT_OBJECTIVE.type } end

    local out = {}
    for k, v in pairs(obj) do out[k] = v end
    if (out.type == "reach" or out.type == "hold") and not out.tiles then
        -- A rescue's crossing runs home: the charge is seated at the far end (`anchor`) and walked back.
        local default = out.type == "hold" and "center" or (out.captive and "near" or "far")
        out.tiles = Arena.resolveRegion(out.region or default, layout)
    end
    -- A runner's way out (`escape = { who, region }`): the edge it is making for, resolved once.
    if out.escape and not out.escapeTiles then
        out.escapeTiles = Arena.resolveRegion(out.escape.region or "near", layout)
    end
    -- A `defend` objective is anchored to a region too (where the protected unit stands), so the HUD
    -- can mark that ground and an enemy's `objectiveTile` has a handle to path toward.
    if out.type == "defend" and not out.tiles then
        out.tiles = Arena.resolveRegion(out.anchor or "center", layout)
    end
    -- A `reach` or a `survive` fight gets endless reinforcements unless it authored its own waves.
    -- Crossing has to stay a race under pressure, never a stroll across a board you already emptied --
    -- and outlasting has to stay a HOLD-OUT. A survive whose opening line can simply be killed is not a
    -- survive at all: it is a killAll wearing a stopwatch, and the wood that nearly swallowed you is a
    -- wood you cleared in nine ticks. The tide is what the duration is a duration OF.
    --
    -- An author who wants a finite one says so with an explicit `waves` list (even an empty one), and
    -- then clearing the last of them ends the fight rather than running the clock out on bare ground
    -- (Combat.outcomeFor's survive branch).
    if (out.type == "reach" or out.type == "survive") and not out.waves then
        local wave = pressureWave(enemyIds)
        if wave then out.waves = { wave } end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- Layouts
-- ---------------------------------------------------------------------------

local function key(x, y) return x .. "," .. y end

-- Place `count` units spread evenly across the given rows (near rows for party, far
-- rows for enemies). Deterministic; fills row by row, nudging around collisions.
-- `lines` are ROWS by default and COLUMNS when `sideways` is set, with the muster spread along the other
-- axis. The second form exists because the party no longer always comes in from the south: on a floor of
-- chambers they enter by whichever door they walked to (Overworld:entryEdge), and a defence that formed
-- up on the north wall whichever wall you came through was the enemy ignoring the fight it was in.
local function placeUnits(lines, count, across, occupied, sideways)
    local spawns = {}
    local placed = 0
    for _, ln in ipairs(lines) do
        if placed >= count then break end
        local n = math.min(count - placed, across)
        for i = 1, n do
            local a = math.floor(i * (across + 1) / (n + 1) + 0.5)
            a = math.max(1, math.min(across, a))
            local x, y
            if sideways then x, y = ln, a else x, y = a, ln end
            -- Walk along the line for the first free tile, and give up after one full lap rather than
            -- spinning. A line with nothing free is a caller error (two musters sent to the same wall),
            -- and this loop has always been able to hang on one -- it just took an entry-aware muster
            -- to send anything here that could. A body that finds no seat is simply not placed, which
            -- every caller already tolerates: `spawns` is bound by what it holds, not by `count`.
            local tries = 0
            while occupied[key(x, y)] and tries < across do
                a = (a % across) + 1
                if sideways then y = a else x = a end
                tries = tries + 1
            end
            if occupied[key(x, y)] then break end
            occupied[key(x, y)] = true
            placed = placed + 1
            spawns[placed] = { x = x, y = y }
        end
    end
    return spawns
end

-- WHICH WALL THE DEFENCE FORMS ON: the one opposite the door the company came through, so the two lines
-- face each other across the chamber however it was entered. Falls back to the board's far (low-y) edge
-- when nothing said where the party came in, which is every fight outside the descent and the behaviour
-- this file has always had.
-- The far side of a chamber from the door you came in by. Nil in, nil out -- which lands both sides on
-- the edges this file has always used.
local function oppositeEdge(entry)
    if entry == "north" then return "south" end
    if entry == "south" then return "north" end
    if entry == "east"  then return "west" end
    if entry == "west"  then return "east" end
    return nil
end

local function enemyLines(entry, cols, rows)
    if entry == "north" then return { rows, rows - 1 }, cols, false end
    if entry == "west"  then return { cols, cols - 1 }, rows, true end
    if entry == "east"  then return { 1, 2 }, rows, true end
    return { 1, 2 }, cols, false -- "south", and every board that names no entry
end

-- WHERE THE ENEMY IS FOUND. A rolled fight used to muster its whole line on the two rows farthest from
-- the party -- two even ranks on the far wall, facing two even ranks on the near one, with six empty
-- rows between them. Every board opened the same way (walk forward three turns, meet in the middle) and
-- nothing on the ground between the lines mattered, because both sides crossed all of it together.
--
-- The company still lands on its own edge -- that is the door it came through, and the deployment phase
-- is a choice made on those tiles -- but the enemy is scattered over the rest of the board instead:
-- knots of one to three bodies at different depths and different columns, so a fight opens with a
-- picket already close and a second group deep on a flank. The three rules that make the scatter a
-- fight rather than a sprinkling:
--
--   * DEPTH. Nothing seats within ENEMY_MIN_DEPTH of the party's edge, which leaves a clear row in
--     front of the deploy zone (DEPLOY_DEPTH is 2) so the opening bell is never already contact.
--   * KNOTS. Bodies come in groups of up to ENEMY_GROUP_MAX seated adjacent to an anchor, not as
--     loners -- a board of single enemies spread evenly is four separate 4-on-1s, which is not a
--     tactics problem. The anchors themselves are spread by best-candidate sampling (draw a handful of
--     free tiles, keep the one farthest from the anchors already placed), so the groups land apart
--     without being laid out on a grid.
--   * REACH. Only tiles the party can actually walk to are offered, so a scatter can never post a
--     body behind the mountain ridge the terrain pass happened to draw.
Arena.ENEMY_MIN_DEPTH = 3
Arena.ENEMY_GROUP_MAX = 3
-- HOW MUCH ROOM A PROTECTED BODY GETS. A `protect` objective stands somebody the party has to screen out
-- in front of the company (the `rally` anchor, two rows ahead of them), and the scatter is free to seat a
-- body anywhere past ENEMY_MIN_DEPTH -- which is one row further on. Left alone that opens an escort
-- fight with a demon already touching the survivor, decided before the party has moved: the ground the
-- objective is pointed at is cleared to this radius, and the scatter forms up beyond it.
--
-- A charge with NO anchor (an escorted driver, who seats among the company -- see bindAllies) gets the
-- same ring, drawn around the party's own spawns instead. It used to get nothing, on the reading that
-- ENEMY_MIN_DEPTH already keeps the company clear -- but a body that has to WALK the length of the
-- board is not the company, and the row it starts on is the one row of the crossing it cannot fight
-- its way out of.
Arena.ENEMY_PROTECT_CLEARANCE = 2
-- How many free tiles an anchor is chosen from. Higher spreads the knots harder and makes the board
-- more samey; this is enough to keep two groups off each other's toes.
local ENEMY_ANCHOR_SAMPLES = 6

-- How far (in tiles) into the board a cell sits, measured from the edge the party came in on. The
-- party's own line stands at depth 0..1 whichever wall it formed on, so one function answers "how far
-- from them is this" for all four entries.
local function depthFrom(entry, cols, rows, x, y)
    if entry == "north" then return y - 1 end
    if entry == "west"  then return x - 1 end
    if entry == "east"  then return cols - x end
    return rows - y -- "south", and every board that names no entry
end

-- Every tile walkable from `from`, as a key set. Flooded over tile types only -- the same walk
-- tests/arena_spec.lua makes when it asserts no spawn is walled off from the party.
local function reachableTiles(probe, from)
    local seen = { [key(from.x, from.y)] = true }
    local q, qi = { from }, 1
    while qi <= #q do
        local c = q[qi]; qi = qi + 1
        for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local nx, ny = c.x + d[1], c.y + d[2]
            local k = key(nx, ny)
            if not seen[k] and walkableAt(probe, nx, ny) then
                seen[k] = true
                q[#q + 1] = { x = nx, y = ny }
            end
        end
    end
    return seen
end

-- Scatter `count` enemies over the board in knots (see the note above). Runs AFTER the terrain, props
-- and hazards are down, so it seats only on plain ground that nothing else claimed -- which is also why
-- it draws from `rng` last and leaves every earlier draw in the order it has always been made.
-- Returns nil when the board offers no ground to scatter on, and the caller falls back to the old
-- far-wall muster rather than fielding nobody.
local function placeEnemyScatter(count, entry, layout, occupied, partySpawns, keepClear, rng)
    if count <= 0 then return {} end
    keepClear = keepClear or {}
    local cols, rows = layout.cols, layout.rows
    -- Reachability is measured from where the party actually stands; a board that seats no party at all
    -- (a preview, a gallery) has nothing to measure from and takes the whole floor.
    local reach = partySpawns and partySpawns[1] and reachableTiles(layout, partySpawns[1])

    local region = {}
    for y = 1, rows do
        for x = 1, cols do
            local k = key(x, y)
            if layout.tiles[y][x] == "ground" and not occupied[k] and not keepClear[k]
                and depthFrom(entry, cols, rows, x, y) >= Arena.ENEMY_MIN_DEPTH
                and (not reach or reach[k]) then
                region[#region + 1] = { x = x, y = y }
            end
        end
    end
    if #region == 0 then return nil end

    local function free(t) return not occupied[key(t.x, t.y)] end

    local groups = math.max(1, math.min(Arena.ENEMY_GROUP_MAX, math.ceil(count / 2)))
    local anchors = {}
    local spawns = {}

    -- One knot at a time: pick its anchor away from the knots already placed, then fill outward from it.
    for _ = 1, groups do
        if #spawns >= count then break end
        local share = math.max(1, math.ceil((count - #spawns) / math.max(1, groups - #anchors)))

        local best, bestScore
        for _ = 1, ENEMY_ANCHOR_SAMPLES do
            local cand = region[rng:random(1, #region)]
            if free(cand) then
                local score = math.huge
                for _, a in ipairs(anchors) do
                    score = math.min(score, math.abs(a.x - cand.x) + math.abs(a.y - cand.y))
                end
                if not bestScore or score > bestScore then best, bestScore = cand, score end
            end
        end
        if not best then break end -- the region filled up under us; the top-up below finishes the job
        anchors[#anchors + 1] = best

        -- Fill the knot by walking outward from its anchor, so a group is a body of men standing
        -- together rather than a name on three tiles that happen to be near each other.
        local placedHere = 0
        local seen, q, qi = { [key(best.x, best.y)] = true }, { best }, 1
        while qi <= #q and placedHere < share and #spawns < count do
            local c = q[qi]; qi = qi + 1
            if free(c) and layout.tiles[c.y][c.x] == "ground" and not keepClear[key(c.x, c.y)]
                and depthFrom(entry, cols, rows, c.x, c.y) >= Arena.ENEMY_MIN_DEPTH
                and (not reach or reach[key(c.x, c.y)]) then
                occupied[key(c.x, c.y)] = true
                spawns[#spawns + 1] = { x = c.x, y = c.y }
                placedHere = placedHere + 1
            end
            for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                local nx, ny = c.x + d[1], c.y + d[2]
                local k = key(nx, ny)
                if nx >= 1 and ny >= 1 and nx <= cols and ny <= rows and not seen[k] then
                    seen[k] = true
                    q[#q + 1] = { x = nx, y = ny }
                end
            end
        end
    end

    -- Anyone the knots could not seat (a cramped board, a region eaten by terrain) takes whatever of the
    -- region is left. A body that finds no tile is simply not placed, which is what placeUnits does too.
    for _, t in ipairs(region) do
        if #spawns >= count then break end
        if free(t) then
            occupied[key(t.x, t.y)] = true
            spawns[#spawns + 1] = { x = t.x, y = t.y }
        end
    end
    return spawns
end

-- The board cell a marching-grid slot maps to. Only the DRAFT has such a grid now (the campaign places
-- per battle, in the deployment phase); see DraftRun.FORMATION. Grid ROW 1 is the FRONT line -- it
-- faces the enemy, and the enemy holds the FAR edge (low y) while the party lands on the near rows --
-- so the front rank must sit one row TOWARD the enemy from the party's home edge, not on it:
-- front (row 1) -> rows-frows+1, back (row frows) -> rows (the home edge). Deeper grid rows step BACK
-- toward that edge. Grid columns spread across the full board width with the SAME even spacing
-- placeUnits uses.
local function formationCell(slot, fcols, frows, cols, rows)
    local x = math.floor(slot.col * (cols + 1) / (fcols + 1) + 0.5)
    x = math.max(1, math.min(cols, x))
    local y = math.max(1, math.min(rows, rows - frows + slot.row))
    return x, y
end

-- Seat a party by a marching grid (draft mode's -- see reseatByFormation). `slots` is a list ordered to
-- MATCH the party (entry i is member i's { col, row } grid cell, or nil for a member left unplaced), so
-- the spawns come back in the same order and Arena.build's bindUnits seats each member on their chosen
-- tile. A placed member takes its mapped board cell, nudged to the nearest free tile on a clash (a stale
-- slot from a differently-sized grid can otherwise collide); the unplaced remainder auto-spreads across
-- the near rows into whatever the placed members left free, so a half-arranged grid still seats everyone.
local function placePartyFormation(slots, fcols, frows, count, cols, rows, occupied, walkable)
    walkable = walkable or function() return true end
    local spawns = {}
    local unplaced = {}
    for i = 1, count do
        local slot = slots[i]
        if slot then
            local x, y = formationCell(slot, fcols, frows, cols, rows)
            -- On a clash OR an unwalkable tile, step along the near row and then to the back near row
            -- until a free walkable tile turns up: two members mapping to one cell never share it, and a
            -- curated board's near-row wall (a colosseum shoulder pillar) never buries a member.
            local guard = 0
            while (occupied[key(x, y)] or not walkable(x, y)) and guard < cols * 2 do
                guard = guard + 1
                x = (x % cols) + 1
                if x == 1 then y = (y == rows) and (rows - 1) or rows end
            end
            occupied[key(x, y)] = true
            spawns[i] = { x = x, y = y }
        else
            unplaced[#unplaced + 1] = i
        end
    end
    -- Everyone without a grid cell falls back to the even auto-spread, over the tiles the formation
    -- left open (placeUnits skips occupied cells).
    local filler = placeUnits({ rows, rows - 1 }, #unplaced, cols, occupied)
    for j, idx in ipairs(unplaced) do
        spawns[idx] = filler[j] or { x = 1, y = rows }
    end
    return spawns
end

-- Seat a party by a pre-resolved marching grid over a CURATED board's authored spawns -- the same grid
-- generateLayout honors on a procedural map, applied to hand-authored tiles (so the board's own near-row
-- walls get nudged around). Reseats in place; returns nothing.
--
-- The campaign no longer brings a marching grid at all: it decides placement per battle in the
-- deployment phase (docs/deployment.md). The one caller left is DRAFT mode, which keeps its own 4x2
-- formation in the shop UI (models/draft_run.lua) and passes it through as pre-resolved slots. Skipped
-- when the fight carries AI allies, whose seating is the authored board's job (bindAllies), not the grid's.
local function reseatByFormation(layout, formation, fcols, frows, partyCount)
    if not formation then return end
    local placed = false
    for i = 1, partyCount do if formation[i] then placed = true break end end
    if not placed then return end
    local function walkable(x, y) return walkableAt(layout, x, y) end
    layout.partySpawns = placePartyFormation(formation, fcols or 4, frows or 2, partyCount,
        layout.cols, layout.rows, {}, walkable)
end

-- The DEPLOY ZONE: the tiles the player may put a body on at the opening bell (states/battle.lua's
-- deployment phase), and the same ground a rotation and a reinforcement use later in the fight
-- (models/combat.lua). See docs/deployment.md.
--
-- It is deliberately WIDER than the field -- placement is only a decision if there are more tiles than
-- bodies -- and where a map does not say otherwise it is a FIXED BLOCK, so every board offers the same
-- shape of choice and the phase reads identically fight to fight:
--
--   1. an authored `deployZone` on a curated layout wins outright (a map that wants to say "you come in
--      through this gate" says so);
--   2. otherwise, the eight tiles at the BOTTOM CENTRE of the board -- DEPLOY_COLS wide, DEPLOY_DEPTH
--      deep, against the party's own home edge. Four bodies over eight tiles is a real placement, and
--      two rows make front-and-back a decision and not just left-and-right. The block is not derived
--      from where the spawns happen to have landed: the generator spreads those across the full width,
--      which lit up the whole bottom of the board and made "the zone" indistinguishable from "the near
--      half";
--   3. tiles another unit is authored onto (an escort, an enemy that spawned deep) are excluded, so the
--      phase can never offer a cell somebody is already standing in.
--
-- Falls back to the party spawns themselves if that yields fewer than `minTiles` cells: a cramped
-- authored board must never produce a phase with nowhere to stand.
--
-- BOTTOM is the party's edge everywhere in this file -- enemies muster on the low rows (placeUnits),
-- the marching grid's front rank faces them (formationCell) -- so a board that wants the party coming in
-- from anywhere else authors its own zone rather than being guessed at.

-- How many rows deep the block is: one to stand the line on and one to stand behind it, which is exactly
-- the front/back choice the old marching grid offered.
Arena.DEPLOY_DEPTH = 2
-- How wide, in columns. Four by two is eight tiles -- the same shape the draft's marching grid keeps
-- (DraftRun.FORMATION_COLS/ROWS), and twice the field cap.
Arena.DEPLOY_COLS = 4
-- The fewest tiles a zone may offer before it is treated as too cramped to choose on. The field cap:
-- four bodies ever need somewhere to be at once. Mirrored here rather than reached for out of
-- models/combat.lua, the same way Combat.MAX_FIELD mirrors Player.MAX_FIELD.
Arena.DEPLOY_MIN = 4

-- The default block, before walkability and occupancy are applied: DEPLOY_COLS x DEPLOY_DEPTH, centred
-- on the board's width and flush with its bottom edge. Clamped to the board, so a board narrower or
-- shallower than the block still gets whatever of it fits.
local function defaultZoneBlock(layout)
    local w = math.min(Arena.DEPLOY_COLS, layout.cols)
    local d = math.min(Arena.DEPLOY_DEPTH, layout.rows)

    -- YOU COME IN THROUGH THE DOOR YOU CAME IN THROUGH. On a floor of chambers the fight is the room,
    -- and the company walked into it from a side -- so that side is where they start. `layout.entry` is
    -- the compass edge the doorway was on (models/encounter_battle.lua threads it off the map); nil
    -- everywhere else, and then the block sits on the bottom edge exactly as it always has.
    --
    -- The comment above still holds for every board that names no entry: BOTTOM is the party's edge
    -- everywhere in this file -- enemies muster on the low rows, the marching grid's front rank faces
    -- them -- and a board that wants the party somewhere else has to SAY so. This is a board saying so.
    local entry = layout.entry
    local block = {}
    if entry == "north" or entry == "south" then
        local x0 = math.floor((layout.cols - w) / 2) + 1
        local y0 = (entry == "north") and 1 or (layout.rows - d + 1)
        for y = y0, y0 + d - 1 do
            for x = x0, x0 + w - 1 do block[#block + 1] = { x = x, y = y } end
        end
        return block
    elseif entry == "east" or entry == "west" then
        -- Turned on its side: the depth becomes columns and the width becomes rows, so a company coming
        -- through a side door still forms two ranks facing into the room rather than along its wall.
        local y0 = math.floor((layout.rows - w) / 2) + 1
        local x0 = (entry == "west") and 1 or (layout.cols - d + 1)
        for y = y0, y0 + w - 1 do
            for x = x0, x0 + d - 1 do block[#block + 1] = { x = x, y = y } end
        end
        return block
    end

    -- Left-biased on an odd remainder (cols 3..6 of eight), matching how placeUnits centres a line.
    local x0 = math.floor((layout.cols - w) / 2) + 1
    for y = layout.rows - d + 1, layout.rows do
        for x = x0, x0 + w - 1 do block[#block + 1] = { x = x, y = y } end
    end
    return block
end

local function deployZoneFor(layout, taken, minTiles)
    local authored = layout.deployZone
    local offered = (authored and #authored > 0) and authored or defaultZoneBlock(layout)
    local zone = {}
    for _, t in ipairs(offered) do
        if walkableAt(layout, t.x, t.y) and not taken[key(t.x, t.y)] then
            zone[#zone + 1] = { x = t.x, y = t.y }
        end
    end
    if #zone >= (minTiles or 1) then return zone end
    -- Too tight to choose on: hand back the authored spawns, which are guaranteed to be standable.
    local fallback = {}
    for _, sp in ipairs(layout.partySpawns or {}) do
        if not taken[key(sp.x, sp.y)] then fallback[#fallback + 1] = { x = sp.x, y = sp.y } end
    end
    return #fallback > 0 and fallback or zone
end

-- A deliberately fresh seed, for a caller that wants a board it has never seen. The one place the
-- clock is allowed to pick, so "this arena came from nowhere" is a greppable decision rather than
-- something that happens by omission.
function Arena.randomSeed()
    return os.time() + math.floor(((love.timer and love.timer.getTime()) or 0) * 1000) % 100000
end

-- Every generated board has to be reproducible from a seed its caller chose: a bug report replays,
-- and two machines building the same fight from the same number get the same ground underfoot. A
-- clock fallback here would hand back a board that looks perfectly correct and cannot be produced
-- again -- the failure that hides longest -- so a missing seed is a programming error, not a roll.
local function requireSeed(seed, who)
    if not seed then
        error(who .. " needs a seed; pass one through the spec, or Arena.randomSeed() if a"
            .. " board nobody has seen is actually what you want", 3)
    end
    return seed
end

-- Procedurally generate a layout: all `ground`, with a few `forest`/`hill`/`mountain`
-- tiles scattered across the middle rows (never on a spawn tile). Deterministic off
-- `params.seed` (required -- see requireSeed). `params.party` / `params.enemies` are unit *counts*.
function Arena.generateLayout(params)
    params = params or {}
    -- THE BOARD IS ALWAYS 8x8, and a room does not get to change that. It was briefly cut to the chamber
    -- a fight was found in, on the reasoning that the map had already drawn those walls -- and the board
    -- is not the only thing sized against Arena.COLS/ROWS. ui/battle_map.lua lays its origin, its margins
    -- and its panels out around eight, so a nine- or twelve-wide board put the party's spawn rows off the
    -- side of the screen. The fight being fought IN the room is a fiction the camera and the tileset
    -- carry (ui/overworld_map.lua draws a floor at the board's own 64 pixels a tile); the board's
    -- dimensions are a contract with the battle UI, and they stay put.
    local cols, rows = Arena.COLS, Arena.ROWS
    local rng = love.math.newRandomGenerator(requireSeed(params.seed, "Arena.generateLayout"))

    local tiles = {}
    for y = 1, rows do
        tiles[y] = {}
        for x = 1, cols do tiles[y][x] = "ground" end
    end

    local occupied = {}
    -- The party seats by a marching grid when one was threaded through -- draft mode's, the only caller
    -- that still brings one (the campaign places per battle instead; see deployZoneFor). Curated boards
    -- apply the same grid later, in Arena.build, since their tiles aren't built here. Everything else
    -- takes the plain even auto-spread, which is also what seeds the deploy zone's rows.
    local partySpawns
    if params.formation then
        partySpawns = placePartyFormation(params.formation, params.formationCols or 4,
            params.formationRows or 2, params.party or 0, cols, rows, occupied)
    else
        -- The company forms on the wall it came in through, which is the mirror of the defence below --
        -- entry "north" means they entered from the north, so they stand on rows 1..2 and the enemy
        -- holds the south. Both read the same edge so the two lines can never end up on the same wall.
        -- `entry or "south"` matters: a board that names no entry has to keep the edges this file has
        -- always used, and the party's default is the SOUTH wall. Passing a bare nil through
        -- oppositeEdge landed the company on rows 1..2 -- the enemy's own wall -- which put both lines
        -- on the same two rows, filled them, and hung placeUnits' collision walk.
        local pLines, pAcross, pSideways = enemyLines(oppositeEdge(params.entry or "south"), cols, rows)
        partySpawns = placeUnits(pLines, params.party or 0, pAcross, occupied, pSideways)
    end
    -- (The enemy is NOT seated here. It used to be -- two ranks on the far wall, placed before a single
    -- tile of terrain was laid -- and it now scatters over the whole board once the ground is finished;
    -- see placeEnemyScatter, called below. Placing it last is also what keeps every seed's terrain: each
    -- rng draw between here and there is made in the order it always was.)

    -- Scatter terrain only on the neutral middle band so it never walls off a side.
    local function scatter(kind, n)
        local tries = 0
        while n > 0 and tries < 100 do
            tries = tries + 1
            local x, y = rng:random(1, cols), rng:random(3, rows - 2)
            if tiles[y][x] == "ground" and not occupied[key(x, y)] then
                tiles[y][x] = kind
                occupied[key(x, y)] = true
                n = n - 1
            end
        end
    end
    -- WHICH tile each scatter lays down is the biome's business; how MANY is fixed. The three rng draws
    -- below are unchanged in COUNT and ORDER from the day this generator was written, so every seed that
    -- ever produced a given board still produces it -- the tiles on it are simply made of whatever that
    -- biome is made of. The ranges are the ones the old `path` profile carried, which is what every
    -- caller that reaches this function has always drawn (see the note on GROUND_PROFILES above).
    local terrain = Arena.terrainFor(params.biome)
    scatter(terrain.fill, rng:random(2, 5))
    scatter(terrain.rise, rng:random(1, 3))
    scatter(terrain.block, rng:random(1, 3))

    -- Props (models/prop.lua): standing furniture -- a powder keg, a supply crate -- drawn from the
    -- biome's own pool, so a castle yard is littered with barrels and a forest trail with crates. Rolled
    -- LAST, after every terrain scatter above, so adding this never shifted the rng draws the terrain
    -- was already built from: a seed that produced a given board still produces that same board, now
    -- with objects on it.
    --
    -- Placed on the same neutral middle band the terrain uses (rows 3..rows-2) and never on a spawn or
    -- a tile that already holds something, so a prop can neither wall off a side nor bury a unit under
    -- an object at the opening bell. A roll that finds no free tile is simply dropped -- a board that
    -- happens to have no room for a barrel is a board with fewer barrels, not a retry loop.
    local props = {}
    for _, id in ipairs(Prop.roll(rng, params.biome, rng:random(Prop.SCATTER_MIN, Prop.SCATTER_MAX))) do
        local tries = 0
        while tries < 40 do
            tries = tries + 1
            local x, y = rng:random(1, cols), rng:random(3, rows - 2)
            if tiles[y][x] == "ground" and not occupied[key(x, y)] then
                occupied[key(x, y)] = true
                props[#props + 1] = { id = id, x = x, y = y }
                break
            end
        end
    end

    -- The biome's signature ground: a patch or two of quicksand in a desert, of fire on a volcanic
    -- floor. Rolled LAST for exactly the reason props are -- every draw above was already made when
    -- this pass did not exist, so a stored seed still reproduces the board it always did, now with the
    -- biome's own hazard on it. A biome declaring no `hazard` seeds nothing, which is every biome that
    -- shipped before this.
    --
    -- Placed on plain `ground` only. The scattered floor is where a board's character already is, and a
    -- hazard needs somewhere a unit can actually be caught: seeding onto lava (unwalkable) would put an
    -- effect where nothing can ever stand to trigger it.
    local hazards = {}
    local sig = Biome.hazardFor(params.biome)
    if sig then
        for _ = 1, rng:random(sig.min, sig.max) do
            local tries = 0
            while tries < 40 do
                tries = tries + 1
                local x, y = rng:random(1, cols), rng:random(3, rows - 2)
                if tiles[y][x] == "ground" and not occupied[key(x, y)] then
                    occupied[key(x, y)] = true
                    hazards[#hazards + 1] = { id = sig.id, x = x, y = y, duration = sig.duration }
                    break
                end
            end
        end
    end

    -- THE ENEMY, over the finished ground: knots scattered across the board rather than a line on the
    -- far wall (placeEnemyScatter). The old muster is still the fallback for a board with no ground left
    -- to scatter on -- a fight has to field its enemies somewhere.
    local probe = { cols = cols, rows = rows, tiles = tiles, partySpawns = partySpawns }
    -- The ground a `protect` objective is pointed at, plus a clearance ring, is off limits: the escorted
    -- body seats there later (bindAllies resolves the SAME region off the SAME party spawns), and the
    -- fight has to open with room to get in front of it. `params.protect` is nil for every fight that
    -- protects nobody, which is nearly all of them; a charge with an anchor stands on that region, and
    -- one without stands among the company, so the ring is drawn around the party's spawns instead.
    local keepClear = {}
    if params.protect then
        local c = Arena.ENEMY_PROTECT_CLEARANCE
        local ground = params.protectAnchor and Arena.resolveRegion(params.protectAnchor, probe)
            or partySpawns
        for _, t in ipairs(ground) do
            for dy = -c, c do
                for dx = -c, c do keepClear[key(t.x + dx, t.y + dy)] = true end
            end
        end
    end
    local entry = params.entry or "south"
    local enemySpawns = placeEnemyScatter(params.enemies or 0, entry,
        probe, occupied, partySpawns, keepClear, rng)
    if not enemySpawns then
        local eLines, eAcross, eSideways = enemyLines(params.entry, cols, rows)
        enemySpawns = placeUnits(eLines, params.enemies or 0, eAcross, occupied, eSideways)
    end

    return {
        cols = cols, rows = rows, tiles = tiles,
        partySpawns = partySpawns, enemySpawns = enemySpawns,
        props = props,
        hazards = hazards,
        -- The edge the company walked in on, so the deployment phase offers the doorway they came
        -- through rather than the board's default south edge. See defaultZoneBlock.
        entry = params.entry,
        biome = params.biome, seed = params.seed,
    }
end

-- Curated arena files store tiles as plain type strings; ensure they carry the full
-- cols/rows/spawn shape a layout needs (tolerating a hand-edited file).
local function hydrateLayout(def)
    return {
        cols = def.cols or (def.tiles and #def.tiles[1]) or Arena.COLS,
        rows = def.rows or (def.tiles and #def.tiles) or Arena.ROWS,
        tiles = def.tiles,
        partySpawns = def.partySpawns or {},
        enemySpawns = def.enemySpawns or {},
        traps = def.traps or {}, -- authored traps: { { id, x, y, side }, ... }
        hazards = def.hazards or {}, -- authored hazards: { { id, x, y, side, duration }, ... } (Combat.new places them)
        props = def.props or {}, -- authored props: { { id, x, y }, ... } (barrels/crates a curated map stands)
        -- Optional: the tiles the deployment phase offers ({ { x, y }, ... }). A map that wants to say
        -- "you come in through this gate" says so here; otherwise the zone is derived from the rows the
        -- authored partySpawns sit on. See deployZoneFor and docs/deployment.md.
        deployZone = def.deployZone,
        biome = def.biome,
        curated = true, -- an authored board: its partySpawns seed the deploy zone (Arena.build)
    }
end

-- Choose a layout for this build. Procedural generation and every curated arena
-- tagged for the biome share one random pool: the pick is uniform over
-- { procedural, curated_1, ... }, so curated maps are mixed in rather than always
-- preferred, and a fresh procedural map stays a live outcome. Deterministic off the
-- seed (curated entries are sorted by id so the pick is stable across runs).
--
-- Two escapes from the pool, for a fight authored against a specific board (the prologue's
-- tutorial): `spec.layout` names one outright, and a layout marked `fixed` is excluded from the
-- random pool -- otherwise dropping a scripted map into data/arenas/ would make ordinary fights of
-- its biome roll it, and its authored coordinates mean nothing outside the scene that wrote them.
function Arena.pickLayout(spec, partyCount, enemyCount)
    local forced = spec.layout and Arena.defs[spec.layout]
    if forced then return hydrateLayout(forced) end

    local rng = love.math.newRandomGenerator(requireSeed(spec.seed, "Arena.pickLayout"))

    local curated = {}
    for id, def in pairs(Arena.defs) do
        if def.biome == spec.biome and not def.fixed then
            curated[#curated + 1] = { id = id, def = def }
        end
    end
    table.sort(curated, function(a, b) return a.id < b.id end)

    -- Index 0 is the procedural slot; 1..#curated select a curated arena.
    local pick = rng:random(0, #curated)
    if pick == 0 then
        return Arena.generateLayout({
            biome = spec.biome, seed = spec.seed,
            party = partyCount, enemies = enemyCount,
            entry = spec.entry, -- the door the company came through, where there was one
            -- The ground an escorted body will stand on, so the enemy scatter leaves it room.
            protect = spec.objective and spec.objective.protect,
            protectAnchor = spec.objective and spec.objective.protect and spec.objective.anchor,
            formation = spec.formation, formationCols = spec.formationCols,
            formationRows = spec.formationRows,
        })
    end
    -- A curated board keeps its authored geometry, ground or no ground: a hand-placed colosseum does not
    -- grow a river because the marker outside happened to sit by one. Ground shapes generated boards only.
    return hydrateLayout(curated[pick].def)
end

-- ---------------------------------------------------------------------------
-- Build
-- ---------------------------------------------------------------------------

-- Expand a layout's type-string tiles into { type, moveCost, walkable } cells.
-- A layout's authored hazard list with its ground's own zones appended (Arena.terrainZones). Returns
-- the authored list untouched when the board holds no such tile, which is most boards -- and never
-- mutates the layout's own table, since a curated def is a SHARED blueprint and appending to it would
-- stack a second zone on every fort each time that arena was picked.
local function withTerrainZones(layout)
    local authored = layout.hazards or {}
    if not layout.tiles then return authored end
    local ground = Arena.terrainZones(layout.tiles, layout.rows, layout.cols)
    if #ground == 0 then return authored end
    local out = {}
    for _, h in ipairs(authored) do out[#out + 1] = h end
    for _, h in ipairs(ground) do out[#out + 1] = h end
    return out
end

-- GROUND A BODY BRINGS WITH IT (`seedsGround = { id, count }` on a character blueprint): a spider
-- strings its web before the bell, a garden body roots its briar. The biome's signature pass is a fact
-- about the PLACE; this is a fact about WHO IS STANDING IN IT, so the same wood reads differently with a
-- spider in it than without -- and that difference is legible from deployment, before anyone moves.
--
-- Laid in the BAND BETWEEN THE TWO SIDES (the rows strictly between the party's seats and the enemy's),
-- because that is ground somebody has to cross; a strand behind the enemy line is scenery. Only on
-- plain ground nothing holds -- no body, no prop, no zone already there -- so it never stacks a second
-- hazard on a tile or lands under a seated unit before the bell.
--
-- Here in Arena.build and not in generateLayout, for two reasons: this is the first place that knows
-- the enemy BLUEPRINT IDS (the generator is handed a count), and it is where the curated and rolled
-- paths meet, so a hand-laid board gets its spiders' web too. Drawn off its own generator salted from
-- the fight's seed, so a stored seed still reproduces the fight tile for tile, and a board nobody seeded
-- (a rating pass) simply lays none rather than rolling an unrepeatable one.
local GROUND_SALT = 7919

local function bodyGround(layout, enemyIds, party, enemies, taken, seed, scatter)
    if not (seed and layout.tiles) then return nil end
    local Character = require("models.character") -- lazily, as footprintOf does
    local wanted = {}
    for _, id in ipairs(enemyIds) do
        local g = Character.defs[id] and Character.defs[id].seedsGround
        if g and g.id and (g.count or 0) > 0 then wanted[#wanted + 1] = g end
    end
    -- ...and whatever ground the FIGHT itself asks for (`spec.scatter`, a list of { id, count }): a
    -- lead-in whose board is ABOUT something lying on it -- Avaritia's treasury, heaped with gold
    -- (models/hoard.lua) -- scatters it the way a body's own ground is scattered.
    for _, g in ipairs(scatter or {}) do
        if g.id and (g.count or 0) > 0 then wanted[#wanted + 1] = g end
    end
    if #wanted == 0 then return nil end

    local function meanY(list)
        local s, n = 0, 0
        for _, u in ipairs(list) do s, n = s + u.y, n + 1 end
        return n > 0 and s / n or nil
    end
    local py, ey = meanY(party), meanY(enemies)
    local lo, hi = 1, layout.rows
    if py and ey then lo, hi = math.min(py, ey), math.max(py, ey) end

    local blocked = {}
    for k in pairs(taken) do blocked[k] = true end
    for _, u in ipairs(party) do blocked[key(u.x, u.y)] = true end
    for _, h in ipairs(layout.hazards or {}) do blocked[key(h.x, h.y)] = true end
    local band, rest = {}, {}
    for y = 1, layout.rows do
        for x = 1, layout.cols do
            if layout.tiles[y] and layout.tiles[y][x] == "ground" and not blocked[key(x, y)] then
                local list = (y > lo and y < hi) and band or rest
                list[#list + 1] = { x = x, y = y }
            end
        end
    end

    local rng = love.math.newRandomGenerator(seed + GROUND_SALT)
    local function draw(list)
        if #list == 0 then return nil end
        return table.remove(list, rng:random(1, #list))
    end
    local out = {}
    for _, g in ipairs(wanted) do
        for _ = 1, g.count do
            local c = draw(band) or draw(rest)
            if not c then return out end
            out[#out + 1] = { id = g.id, x = c.x, y = c.y, duration = g.duration }
        end
    end
    return out
end

-- The layout's hazards (withTerrainZones) with any body-brought ground appended, as a fresh list.
local function withBodyGround(zones, extra)
    if not extra or #extra == 0 then return zones end
    local out = {}
    for _, h in ipairs(zones) do out[#out + 1] = h end
    for _, h in ipairs(extra) do out[#out + 1] = h end
    return out
end

local function hydrateTiles(layout)
    local tiles = {}
    for y = 1, layout.rows do
        tiles[y] = {}
        for x = 1, layout.cols do
            local t = (layout.tiles[y] and layout.tiles[y][x]) or "ground"
            local p = Arena.TILE_PROPS[t] or Arena.TILE_PROPS.ground
            -- `swim` and `drowns` ride onto the cell beside `walkable`, for the same reason every other
            -- property does: the movement graph and the shove primitive ask the CELL what it is, and a
            -- terrain lookup per tile inside a Dijkstra is the one place in this codebase where that
            -- costs something measurable. See models/terrain.lua for what each of them promises.
            tiles[y][x] = { type = t, moveCost = p.moveCost, walkable = p.walkable,
                            sightCost = p.sightCost or 0, bonus = p.bonus, tags = p.tags,
                            swim = p.swim, drowns = p.drowns }
        end
    end
    return tiles
end

-- The w×h block a blueprint's body covers, read from the id alone -- no instance needed. Both places
-- that care (seating a body on the board, and marking the ground it takes up) go through the one
-- normalizer, so they can never disagree about how big an ogre is.
local function footprintOf(id)
    local Character = require("models.character") -- lazily: character.lua never requires us back
    local def = Character.defs and Character.defs[id]
    local fp = Character.normalizeFootprint(def and def.footprint)
    return fp.w, fp.h
end

-- Mark the w×h block anchored at (x, y) as somebody's. The one way a body's ground is written down,
-- so "what is already claimed" is always the whole footprint and never just the corner.
local function claimCells(taken, x, y, w, h)
    for j = 0, (h or 1) - 1 do
        for i = 0, (w or 1) - 1 do taken[key(x + i, y + j)] = true end
    end
end

-- Whether a w×h body could stand anchored at (x, y): every cell of it on the board, walkable, and
-- nobody else's.
local function anchorFree(layout, taken, w, h, x, y)
    if x < 1 or y < 1 or x + w - 1 > layout.cols or y + h - 1 > layout.rows then return false end
    for j = 0, h - 1 do
        for i = 0, w - 1 do
            local cx, cy = x + i, y + j
            if taken[key(cx, cy)] then return false end
            local t = (layout.tiles and layout.tiles[cy] and layout.tiles[cy][cx]) or "ground"
            local p = Arena.TILE_PROPS[t] or Arena.TILE_PROPS.ground
            if not p.walkable then return false end
        end
    end
    return true
end

-- The nearest anchor to (x, y) a w×h body actually fits on, searched outward in rings so a body
-- pushed off its spawn point stays with the line it was seated in. Nil only when the whole board
-- has no room for it, which leaves the caller with its spawn point as it stood.
local function nearestAnchor(layout, taken, w, h, x, y)
    if anchorFree(layout, taken, w, h, x, y) then return x, y end
    for r = 1, math.max(layout.cols, layout.rows) do
        for dy = -r, r do
            for dx = -r, r do
                if math.max(math.abs(dx), math.abs(dy)) == r
                    and anchorFree(layout, taken, w, h, x + dx, y + dy) then
                    return x + dx, y + dy
                end
            end
        end
    end
end

-- Bind unit id lists onto a layout's spawn points (zipping to the shorter length).
-- `offset` skips spawn points already claimed by an earlier bind.
--
-- A spawn point names the unit's ANCHOR (top-left) cell, so a multi-tile body (a blueprint's
-- `footprint = { w, h }` -- see models/combat.lua) placed on an edge spawn would otherwise hang its
-- far cells off the board. `layout` supplies cols/rows so the anchor is pulled back just far enough
-- for the whole body to sit on the grid; a 1×1 unit, which is nearly all of them, never moves.
--
-- A spawn list hands out ONE POINT PER BODY, which is a fair description of the board only while
-- every body is 1x1. An ogre anchored on a band tile covers the three beside it -- points its own
-- escort was seated on -- and the fight opened with bandits standing inside the brute. So the block
-- each body takes is claimed in `taken` (shared across every bind of one board, and seeded with the
-- props already standing), and a body whose spawn is somebody else's is walked out to the nearest
-- ground it fits on.
local function bindUnits(ids, spawns, offset, layout, taken)
    offset = offset or 0
    taken = taken or {}
    local units = {}
    for i, id in ipairs(ids) do
        local sp = spawns[i + offset]
        if not sp then break end
        local x, y = sp.x, sp.y
        if layout and layout.cols and layout.rows then
            local w, h = footprintOf(id)
            x = math.max(1, math.min(x, layout.cols - w + 1))
            y = math.max(1, math.min(y, layout.rows - h + 1))
            local fx, fy = nearestAnchor(layout, taken, w, h, x, y)
            x, y = fx or x, fy or y
            claimCells(taken, x, y, w, h)
        else
            claimCells(taken, x, y, 1, 1)
        end
        units[i] = { id = id, x = x, y = y }
    end
    return units
end

-- THE MARK STANDS BEHIND ITS LINE. An assassination or a break is a fight about REACHING one body past
-- the ones guarding it -- "reach past the teeth", "the Thurifer first if you can reach it" -- and the
-- spawn order seats bodies in the order they were listed, which put the mark (always listed first) in
-- the front rank. Measured in the objective pass (2026-10-21): a dozen such fights ended in one to four
-- unit-turns, the mark taken off the board by the company's opening volley before a guard had moved. So
-- each 1x1 mark trades places with the 1x1 guard standing farthest from the company, when that guard is
-- farther than it is. Swapped rather than re-rolled, so the board and the seed still agree tile for tile.
function Arena.seatMarksBehind(enemies, layout, objective)
    -- `markStays`: a fight whose mark is MEANT to be in reach (the Abbess's congregation shields her by
    -- splitting wounds, not by standing in front of her) keeps the spawn order it was dealt.
    if not (objective and objective.type == "assassinate") or objective.markStays then return end
    local marks = objective.targets or { objective.target }
    local function isMark(id)
        for _, m in ipairs(marks) do
            if id == m or (type(id) == "string" and id:sub(1, #m + 1) == m .. "@") then return true end
        end
        return false
    end
    local sx, sy, n = 0, 0, 0
    for _, s in ipairs(layout.partySpawns or {}) do sx, sy, n = sx + s.x, sy + s.y, n + 1 end
    if n == 0 then return end
    local cx, cy = sx / n, sy / n
    local function dist(u) return math.abs(u.x - cx) + math.abs(u.y - cy) end
    local function single(u) local w, h = footprintOf(u.id) return w == 1 and h == 1 end
    for _, m in ipairs(enemies) do
        if isMark(m.id) and single(m) then
            local best
            for _, g in ipairs(enemies) do
                if g ~= m and not isMark(g.id) and single(g) and dist(g) > dist(m)
                    and (not best or dist(g) > dist(best)) then
                    best = g
                end
            end
            if best then m.x, m.y, best.x, best.y = best.x, best.y, m.x, m.y end
        end
    end
end

-- Seat the party's escort/allies. Normally they claim party spawn points after the party itself.
-- But an objective may ANCHOR the thing it protects to a region of the board -- "defend the
-- survivors in the middle" -- in which case every ally matching `objective.protect` is placed on the
-- resolved region (mid-map) and the rest fall back to party spawns. This is the seam that lets a
-- defended unit (or an inert "object") stand somewhere other than beside the party.
local function bindAllies(allyIds, spec, layout, taken)
    local party = spec.party or {}
    local obj = spec.objective
    local anchor = obj and obj.anchor
    local protectId = obj and obj.protect
    if not (anchor and protectId) then
        return bindUnits(allyIds, layout.partySpawns, #party, layout, taken)
    end

    -- Region tiles that no unit already stands on, so an anchored survivor never shares a cell.
    -- `taken` already holds the party (and the props), claimed a footprint at a time by the bind
    -- above -- there is nothing left for this pass to work out for itself.
    taken = taken or {}
    local anchorTiles = {}
    for _, t in ipairs(Arena.resolveRegion(anchor, layout)) do
        if not taken[key(t.x, t.y)] then anchorTiles[#anchorTiles + 1] = t end
    end
    -- Seat the protected units from the middle of the region outward rather than from its left
    -- edge: a `rally`/`center` region resolves to a whole row (x = 1..cols) in board order, and
    -- taking them in order would jam the survivors into the corner. Order by distance from the
    -- region's own center column (ties resolve left-first for determinism) so a screened unit
    -- stands mid-line, where the party's spawns actually bracket it.
    local cx = 0
    for _, t in ipairs(anchorTiles) do cx = cx + t.x end
    cx = (#anchorTiles > 0) and (cx / #anchorTiles) or 0
    table.sort(anchorTiles, function(a, b)
        local da, db = math.abs(a.x - cx), math.abs(b.x - cx)
        if da ~= db then return da < db end
        return a.x < b.x
    end)

    -- Seating claims the whole block each body stands on, and walks a body out to the nearest ground
    -- it fits when its tile is somebody's -- an escorted survivor is as capable of being a 2x2 as an
    -- ogre is, and two of them seated a tile apart would otherwise stand in each other.
    local units, anchored, rest = {}, 0, 0
    local function seat(id, x, y)
        local w, h = footprintOf(id)
        local fx, fy = nearestAnchor(layout, taken, w, h, x, y)
        x, y = fx or x, fy or y
        claimCells(taken, x, y, w, h)
        units[#units + 1] = { id = id, x = x, y = y }
    end
    for _, id in ipairs(allyIds) do
        if id == protectId and anchorTiles[anchored + 1] then
            anchored = anchored + 1
            local t = anchorTiles[anchored]
            seat(id, t.x, t.y)
        else
            rest = rest + 1
            local sp = layout.partySpawns[#party + rest]
            if sp then seat(id, sp.x, sp.y) end
        end
    end
    return units
end

-- Build a fully populated arena from a context + spec. See the module header for the
-- spec shape. Deterministic when `spec.seed` is set.
--
-- `spec.allies` names non-party characters that fight on the party's side under AI control
-- (an escorted caravan, a herd to defend). They claim party spawn points after the party
-- itself, and are what a `protect` objective is usually pointed at.
function Arena.build(ctx, spec)
    spec = spec or {}
    -- THE FIGHT'S OWN SEED, HANDED TO THE COMPOSITION. A stop fields a BAND of bodies rather than a
    -- number (models/band.lua), and the band is rolled off this -- the same number the board is built
    -- from, so one seed still reproduces a fight body for body and tile for tile.
    --
    -- Stamped HERE, in the one place that holds both halves, rather than onto the ctx each caller
    -- builds: there are four of those today (this file's own callers, states/battle.lua,
    -- models/encounter_battle.lua, the draft) and a fifth that forgot would silently field the band's
    -- centre forever, which looks like nothing being wrong.
    --
    -- A COPY, because the ctx belongs to the caller: every path that rates a fight rather than seating
    -- one (models/muster.lua, Descent.floorPool, the balance report) must keep reading a seedless ctx
    -- and getting the band's centre back. Writing the seed into the caller's table would leak the roll
    -- into whatever it asked next.
    if spec.seed and ctx and ctx.seed == nil then
        local seeded = {}
        for k, v in pairs(ctx) do seeded[k] = v end
        seeded.seed = spec.seed
        ctx = seeded
    end
    local partyIds = spec.party or {}
    local allyIds = Arena.resolveComposition(spec.allies, ctx)
    if not spec.allies then allyIds = {} end -- resolveComposition defaults to a bandit; allies default to none
    -- THE STRAY DELVER IS ROLLED HERE, off the fight's own seed, before anything is seated: every bare
    -- `character_stray_delver` becomes a rolled body and the objective is rewritten to name it, so the
    -- protect clause, the seating and the HUD all point at the body actually standing there
    -- (models/delver.lua). A copy of the spec, which belongs to the caller.
    do
        local rolled, obj = require("models.delver").roll(allyIds, spec.objective, spec.seed or 0)
        if obj ~= spec.objective then
            local copy = {}
            for k, v in pairs(spec) do copy[k] = v end
            copy.objective = obj
            spec = copy
        end
        allyIds = rolled
    end
    -- The ceiling is applied HERE rather than inside resolveComposition, because that resolver also
    -- serves `allies` one line up -- and an escort is a hand-authored cast (usually one body a
    -- `protect` objective is pointed at), never a prestige formula, so it has nothing to be saved from.
    local enemyIds = Arena.clampComposition(
        Arena.resolveComposition(spec.composition, ctx), Arena.enemyCap(ctx, spec.enemyCap))

    -- A ROLLED OBJECTIVE (models/dressing.lua) is made real HERE, against the roster actually dealt: the
    -- map promised a kind ("Defeat the leader"), and only now is there a leader to name. A roster that
    -- cannot carry it stays a kill-all. Never over an authored objective. A copy of the spec, as above.
    if spec.rolledObjective and not spec.objective then
        local obj = require("models.dressing").materialize(spec.rolledObjective, enemyIds)
        if obj then
            local copy = {}
            for k, v in pairs(spec) do copy[k] = v end
            copy.objective = obj
            spec = copy
        end
    end

    -- EVERY FIGHT ROLLS ITS OWN BOARD. A campaign stop, a descent floor, a draft match, a duel, the
    -- menu's mock and the debug harness all arrive here the same way: the biome names what the ground is
    -- made of and Arena.pickLayout hands back a board shaped to be fought on -- a curated one where the
    -- pool has an entry for this ground, a rolled one otherwise. The overworld under a campaign fight
    -- contributes the biome and nothing else; it no longer donates its tiles.
    local layout = Arena.pickLayout(spec, #partyIds + #allyIds, #enemyIds)

    -- A curated layout may not have authored enough party spawns for the party *and* its
    -- escort. Dropping the escortee would instantly fail a `protect` objective, so fall
    -- back to a procedural layout sized for everyone. Only escort builds can trip this.
    if #allyIds > 0 and #layout.partySpawns < #partyIds + #allyIds then
        layout = Arena.generateLayout({
            biome = spec.biome, seed = spec.seed,
            party = #partyIds + #allyIds, enemies = #enemyIds,
            protect = spec.objective and spec.objective.protect,
            protectAnchor = spec.objective and spec.objective.protect and spec.objective.anchor,
            formation = spec.formation, formationCols = spec.formationCols,
            formationRows = spec.formationRows,
        })
    end

    -- Draft mode still brings a marching grid (models/draft_run.lua) and expects a curated board to
    -- honour it; a generated one already seated by it in generateLayout. The campaign passes no
    -- formation at all -- it places per battle in the deployment phase -- so this is a no-op there.
    if layout.curated and #allyIds == 0 then
        reseatByFormation(layout, spec.formation, spec.formationCols, spec.formationRows, #partyIds)
    end

    -- ONE occupancy set across all three binds, seeded with the furniture already standing. A spawn
    -- list has one point per body and no idea how big any of them is, so without this an ogre's 2x2
    -- block simply covered the points its own escort was seated on (see bindUnits).
    local seated = {}
    for _, p in ipairs(layout.props or {}) do claimCells(seated, p.x, p.y, 1, 1) end
    local party = bindUnits(partyIds, layout.partySpawns, 0, layout, seated)
    local allies = bindAllies(allyIds, spec, layout, seated)
    local enemies = bindUnits(enemyIds, layout.enemySpawns, 0, layout, seated)
    Arena.seatMarksBehind(enemies, layout, spec.objective)
    -- THE FIGHT'S DRESSING (models/dressing.lua): its affixes handed to the bodies that can wear them,
    -- never the objective's mark (Affix.assign), and a condition's terrain band laid across the board
    -- before the tiles are hydrated (Condition.layBand copies the rows it writes into).
    if spec.affixes then require("models.affix").assign(enemies, spec.affixes, spec.objective) end
    if spec.condition then
        require("models.condition").layBand(spec.condition, layout, party, enemies, seated)
    end

    -- THE OBJECTIVE'S GROUND IS RESOLVED HERE, over the finished tiles, and NO PROP STANDS ON IT. The
    -- props were laid long before (the generator rolls them; a curated map authors them) and nothing
    -- then knew where a hold or a reach would land, so a breakable crate could sit on a Hold tile. The
    -- region reads the tiles alone, never the props, so resolving it here gives the same ground it
    -- always did; what changes is that every prop on a tile of it -- rolled or authored -- is cleared
    -- off. A fresh list, because a curated layout's props are its blueprint's own table.
    local objective = normalizeObjective(spec.objective, layout, enemyIds)
    local props = Arena.propsOffObjective(layout.props or {}, objective)

    -- The ground the deployment phase offers. Every body the BOARD itself seats is excluded -- an
    -- escorted survivor, an enemy authored deep in the party's half -- so the phase never offers a tile
    -- that is already somebody's. The party's own bound spawns are NOT excluded: those are exactly the
    -- tiles the player is choosing among (and they double as the phase's auto-fill).
    --
    -- A body is excluded by its whole FOOTPRINT, not by its anchor cell: an ogre is a 2x2 block, and
    -- marking only the corner it is anchored on offered the player the other three -- which is exactly
    -- how a knight ended up standing inside one.
    local taken = {}
    local function claim(x, y, w, h)
        for j = 0, (h or 1) - 1 do
            for i = 0, (w or 1) - 1 do taken[key(x + i, y + j)] = true end
        end
    end
    for _, u in ipairs(allies) do claim(u.x, u.y, footprintOf(u.id)) end
    for _, u in ipairs(enemies) do claim(u.x, u.y, footprintOf(u.id)) end
    for _, p in ipairs(props) do claim(p.x, p.y, 1, 1) end

    return {
        cols = layout.cols, rows = layout.rows,
        tileSize = Arena.TILE_SIZE,
        biome = spec.biome or layout.biome,
        tiles = hydrateTiles(layout),
        party = party,
        allies = allies,
        enemies = enemies,
        -- Where the player may stand their company at the opening bell (and rotate/reinforce onto
        -- later). The floor it must clear is the FIELD cap, not the company: `partyIds` is the whole
        -- marching roster (states/game.lua hands over `player.roster` entire), and only four of them
        -- ever stand at once -- a nine-strong company must not be what makes an eight-tile block read
        -- as "too cramped". See docs/deployment.md.
        deployZone = deployZoneFor(layout, taken, math.min(math.max(#partyIds, 1), Arena.DEPLOY_MIN)),
        -- WHERE ON THE MAP THIS BOARD WAS CUT FROM: { x, y, w, h, entry }, or nil for a rolled board
        -- that was cut from nowhere. The camera needs it to put the fight over the ground it belongs to,
        -- and a resumed run needs it to lock the same eight tiles it locked before (docs/overworld.md,
        -- U4 and C5) -- so it has to survive Arena.build rather than stopping at the layout.
        box = layout.box,
        traps = layout.traps or {}, -- authored traps carried into combat (side defaults to enemy)
        -- Authored hazards (fire/rain/sanctuary) carried into combat, Combat.new places them -- PLUS a
        -- zone on every tile that stands one (Arena.terrainZones: a fort renews, a mire bogs).
        -- Folded in HERE rather than in the generator because this is where the procedural and the
        -- curated paths meet -- a fort someone laid by hand in data/arenas/ must mend the body holding
        -- it exactly as a rolled one does, and doing it twice in two places is how the two would come
        -- to disagree.
        -- ...and whatever ground the bodies standing here brought with them (bodyGround).
        hazards = withBodyGround(withTerrainZones(layout),
            bodyGround(layout, enemyIds, party, enemies, taken, spec.seed or layout.seed, spec.scatter)),
        props = props, -- scattered/authored props (barrels, crates) carried into combat (Combat.new places them)
        objective = objective,
        -- The fight's condition (models/condition.lua), carried to Combat.new, which stamps it on the combat.
        condition = spec.condition,
        -- A rift quest's burdens on the enemy (models/rift_quest.lua): { health, damage }, stamped by Combat.new.
        enemyMods = spec.enemyMods,
        -- The seed the caller chose, not whatever the layout happened to record: it is what the
        -- battle's own draw sequence is built from (Combat.new), so it has to be the authoritative
        -- number even when a curated layout was picked and generated nothing.
        seed = spec.seed or layout.seed,
    }
end

-- ---------------------------------------------------------------------------
-- Debug save / serialize
-- ---------------------------------------------------------------------------

-- Serialize an arena back to a curated-layout Lua source string: tile *types* plus
-- party/enemy spawn positions (unit ids are dropped -- they come from the encounter's
-- composition at load time). The result is a valid data/arenas/<id>.lua file.
function Arena.serialize(arena)
    local out = { "return {\n" }
    out[#out + 1] = string.format("    biome = %q,\n", arena.biome or "forest")

    out[#out + 1] = "    tiles = {\n"
    for y = 1, arena.rows do
        local row = {}
        for x = 1, arena.cols do
            row[x] = string.format("%q", arena.tiles[y][x].type)
        end
        out[#out + 1] = "        { " .. table.concat(row, ", ") .. " },\n"
    end
    out[#out + 1] = "    },\n"

    local function spawnBlock(name, units)
        out[#out + 1] = "    " .. name .. " = {\n"
        for _, u in ipairs(units) do
            out[#out + 1] = string.format("        { x = %d, y = %d },\n", u.x, u.y)
        end
        out[#out + 1] = "    },\n"
    end
    spawnBlock("partySpawns", arena.party)
    spawnBlock("enemySpawns", arena.enemies)

    -- Authored traps, if any: { id, x, y, side }. Omitted entirely when the arena has none.
    if arena.traps and #arena.traps > 0 then
        out[#out + 1] = "    traps = {\n"
        for _, t in ipairs(arena.traps) do
            out[#out + 1] = string.format("        { id = %q, x = %d, y = %d, side = %q },\n",
                t.id, t.x, t.y, t.side or "enemy")
        end
        out[#out + 1] = "    },\n"
    end

    -- Props, if any: { id, x, y }. A generated board scatters these off its biome, so writing them out
    -- is what lets a lucky arrangement of barrels be CAPTURED and hand-edited into a curated map --
    -- the same reason the tiles themselves are serialized. Sideless, so there is nothing else to write.
    if arena.props and #arena.props > 0 then
        out[#out + 1] = "    props = {\n"
        for _, p in ipairs(arena.props) do
            out[#out + 1] = string.format("        { id = %q, x = %d, y = %d },\n", p.id, p.x, p.y)
        end
        out[#out + 1] = "    },\n"
    end

    out[#out + 1] = "}\n"
    return table.concat(out)
end

-- Dev-only: write the arena to data/arenas/<name>.lua in the *project source tree* so
-- it can be hand-edited and committed. Uses a raw io.open on the source path, which
-- only works when running unfused from source (i.e. `love .`); a no-op (with a warning)
-- otherwise. love.filesystem.write can't reach the source tree, only the save dir.
function Arena.save(arena, name)
    if not (love and love.filesystem and love.filesystem.getSource) then
        print("Arena.save: love.filesystem unavailable")
        return false
    end
    local path = love.filesystem.getSource() .. "/data/arenas/" .. name .. ".lua"
    local f = io.open(path, "w")
    if not f then
        print("Arena.save: could not open " .. path .. " (dev-only; run unfused from source)")
        return false
    end
    f:write(Arena.serialize(arena))
    f:close()
    print("Arena.save: wrote " .. path)
    return true
end

return Arena
