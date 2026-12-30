-- THE FIELD: a floor of the rift as ground you WALK, generated per biome.
--
-- It replaces two things at once: the door screen (models/delve.lua's rooms) and the grid of places
-- (models/overworld.lua). The author, 2026-12-29: a floor is "a generated map with random fights and
-- placed encounters", walked with WASD, a stick or a dragged virtual stick, the party following the
-- leader; fodder fights are hidden rolls, elites and the boss are visible roamers. "It should be
-- dependent on the biome of the floor. There are 15 floors." Every descent regenerates the floor fresh,
-- and the circle order is fixed. (memory: goal-free-roam-rift-persistent)
--
-- Pure logic + data, no love.graphics, so it loads under the headless suite; only love.math's seeded
-- generator is used. The screen that walks it is a separate piece of work.
--
-- ONE PIPELINE, THE TERRAIN STEP SWAPPED PER BIOME:
--
--   1. ZONE GRAPH (shared). A handful of zones from the entry to the lair along a wandering main line,
--      side branches hanging off it, and a few loops. This is where PACING lives: which zone holds the
--      camp, which hold the elites, which dead ends hold the rewards, how long the walk to the boss is.
--      A biome only tunes the numbers (how many branches, how many loops, how wide).
--   2. TERRAIN (per biome). The biome's generator turns the graph into a tile map. The graph's zones and
--      corridors are stamped as a CORE that is always walkable, and the generator decorates everything
--      else; that is how connectivity is owned by construction rather than hoped for
--      ([[carve-owns-connectivity]]).
--   3. PLACEMENT + CHECKS (shared). Spots on zone nodes, patrols inside elite zones, the boss in the
--      lair; then a flood fill proves every spot, patrol point and the lair reachable from the entry and
--      the walk inside its band. A failed roll is re-rolled on the next seed, a bounded number of times.
--
-- A CIRCLE'S TWO FLOORS ARE TWO RECIPES of one biome (the outer ground and the inner), so floor 2 of a
-- circle is never floor 1 again ([[circle-floors-dont-share-fights]]).
--
--   local Field = require("models.field")
--   local f = Field.forFloor(3, seed)      -- the circle of Greed, recipe 1
--   f.tiles[y][x], f.entry, f.lair, f.spots, f.roamers, Field.walkable(f, x, y)

local Field = {}

-- ---------------------------------------------------------------------------------------------------
-- TERRAIN VOCABULARY. A small one on purpose: what the walker needs is "can I stand here" and "how fast",
-- and what the renderer needs is a name to pick art by. A biome reuses these codes and its tileset
-- decides what they look like.
-- ---------------------------------------------------------------------------------------------------
Field.T = {
    GROUND = 1,  -- open ground: grass, cave floor, sand
    PATH = 2,    -- a worn trail, walkable; art only
    TREE = 3,    -- blocked
    ROCK = 4,    -- blocked
    WATER = 5,   -- blocked (deep)
    SHALLOW = 6, -- walkable, slow
    BRIDGE = 7,  -- walkable
    ICE = 8,     -- walkable, fast and slippery (a frozen lake)
}
Field.TERRAIN = {
    [1] = { name = "ground", walkable = true, speed = 1 },
    [2] = { name = "path", walkable = true, speed = 1 },
    [3] = { name = "tree", walkable = false },
    [4] = { name = "rock", walkable = false },
    [5] = { name = "water", walkable = false },
    [6] = { name = "shallow", walkable = true, speed = 0.6 },
    [7] = { name = "bridge", walkable = true, speed = 1 },
    [8] = { name = "ice", walkable = true, speed = 1.3, slide = true },
}

-- What a placed spot can be. A branch's dead end holds a reward ([[overworld-dead-end-encounters]]).
Field.SPOTS = { "stair", "camp", "chest", "shrine", "event", "merchant" }

-- ---------------------------------------------------------------------------------------------------
-- THE RECIPES. One table per biome, two recipes each (the circle's outer floor, then its inner one).
-- Every number a floor's shape rests on is here so a change is a data change.
--
--   size        tiles across and down
--   main        zones on the main line, entry and lair included
--   branches    side zones (dead ends that hold the rewards)
--   loops       extra corridors between main zones, so the floor is not one line
--   zoneR       zone radius range, tiles
--   corridor    corridor half-width, tiles (1 = three wide)
--   wander      how far the main line strays from straight, as a share of the height
--   walk        {min, max} tiles from the entry to the lair, the band a roll must land in
--   elites      roaming elites
--   rewards     how the branch dead ends are dealt, in order (cycled if branches outnumber them)
--   merchant    chance a reward branch is the merchant instead (0..1)
--   stepsPerFight  the hidden fodder roll: about one fight per this many tiles walked outside safe zones
--   pickups     resource pickups scattered over the floor (default Field.PICKUPS)
--   terrain     which generator, plus its own knobs
-- ---------------------------------------------------------------------------------------------------
local REWARDS = { "chest", "event", "shrine", "chest", "event" }

Field.RECIPES = {
    -- GLUTTONY. Thornveil Wood: open woods first, then a dense thicket cut by a river.
    forest = {
        { size = { 96, 64 }, main = 7, branches = 4, loops = 3, zoneR = { 6, 9 }, corridor = 2, wander = 0.30,
          walk = { 90, 220 }, elites = 1, rewards = REWARDS, merchant = 0.5, stepsPerFight = 48,
          terrain = { gen = "forest", clumpR = 3.2, clumpSize = { 1.6, 3.0 }, fill = 0.66 } },
        { size = { 100, 68 }, main = 8, branches = 4, loops = 2, zoneR = { 5, 8 }, corridor = 1, wander = 0.34,
          walk = { 100, 240 }, elites = 2, rewards = REWARDS, merchant = 0.4, stepsPerFight = 42,
          terrain = { gen = "forest", clumpR = 2.6, clumpSize = { 1.8, 3.2 }, fill = 0.56, river = true } },
    },
    -- GREED. Goldvein Deeps: caverns joined by tunnels, then tighter, twistier deeps with pillars and a stream.
    cave = {
        { size = { 88, 60 }, main = 7, branches = 4, loops = 1, zoneR = { 5, 8 }, corridor = 1, wander = 0.32,
          walk = { 90, 220 }, elites = 1, rewards = REWARDS, merchant = 0.5, stepsPerFight = 38,
          terrain = { gen = "cave", reach = 5, openP = 0.47, passes = 5 } },
        { size = { 92, 64 }, main = 8, branches = 5, loops = 0, zoneR = { 4, 7 }, corridor = 1, wander = 0.38,
          walk = { 100, 250 }, elites = 2, rewards = REWARDS, merchant = 0.4, stepsPerFight = 34,
          terrain = { gen = "cave", reach = 5, openP = 0.49, passes = 5, pillars = 0.05, stream = true, twist = 1.6 } },
    },
}

-- THE OTHER SIX CIRCLES. Each has a generator of its own (below); WATER is read by the biome's palette,
-- so in the Flows it is lava and in the Underworld the black river.
local function recipe(t)
    t.rewards = t.rewards or REWARDS
    t.merchant = t.merchant or 0.45
    return t
end

-- LUST. Drowned Fen: islands in black water joined by boardwalks; then deeper water with reed beds.
Field.RECIPES.swamp = {
    recipe({ size = { 96, 64 }, main = 7, branches = 4, loops = 2, zoneR = { 6, 9 }, corridor = 1, wander = 0.30,
      walk = { 90, 230 }, elites = 1, stepsPerFight = 44,
      terrain = { gen = "swamp", land = 0.50, reeds = 0 } }),
    recipe({ size = { 100, 68 }, main = 8, branches = 4, loops = 1, zoneR = { 5, 8 }, corridor = 1, wander = 0.36,
      walk = { 100, 250 }, elites = 2, stepsPerFight = 40,
      terrain = { gen = "swamp", land = 0.60, reeds = 0.30 } }),
}
-- ENVY. Ribstone Waste: open sand with scattered rock and ruined rings at the zones; then long dune ridges.
Field.RECIPES.desert = {
    recipe({ size = { 104, 68 }, main = 7, branches = 4, loops = 3, zoneR = { 6, 9 }, corridor = 2, wander = 0.28,
      walk = { 95, 240 }, elites = 1, stepsPerFight = 52,
      terrain = { gen = "desert", rocks = 0.035, ridges = 0 } }),
    recipe({ size = { 108, 72 }, main = 8, branches = 4, loops = 2, zoneR = { 5, 8 }, corridor = 1, wander = 0.32,
      walk = { 105, 260 }, elites = 2, stepsPerFight = 46,
      terrain = { gen = "desert", rocks = 0.03, ridges = 9 } }),
}
-- WRATH. Cinderfall Flows: plateaus in a lava field crossed by stone ridges; then more lava, narrower ridges.
Field.RECIPES.volcanic = {
    recipe({ size = { 96, 64 }, main = 7, branches = 4, loops = 2, zoneR = { 6, 8 }, corridor = 1, wander = 0.30,
      walk = { 90, 230 }, elites = 1, stepsPerFight = 42,
      terrain = { gen = "volcanic", lava = 0.11, boulders = 0.04 } }),
    recipe({ size = { 100, 68 }, main = 8, branches = 4, loops = 1, zoneR = { 5, 7 }, corridor = 1, wander = 0.36,
      walk = { 100, 250 }, elites = 2, stepsPerFight = 38,
      terrain = { gen = "volcanic", lava = 0.17, boulders = 0.05 } }),
}
-- SLOTH. Meltwater Reach: snowfields, pine stands and frozen lakes that slide you; then wider ice and drifts.
Field.RECIPES.tundra = {
    recipe({ size = { 100, 66 }, main = 7, branches = 4, loops = 2, zoneR = { 6, 9 }, corridor = 2, wander = 0.30,
      walk = { 95, 240 }, elites = 1, stepsPerFight = 48,
      terrain = { gen = "tundra", ice = 0.62, pines = 0.70 } }),
    recipe({ size = { 104, 70 }, main = 8, branches = 4, loops = 2, zoneR = { 5, 8 }, corridor = 1, wander = 0.34,
      walk = { 105, 260 }, elites = 2, stepsPerFight = 44,
      terrain = { gen = "tundra", ice = 0.55, pines = 0.64, drifts = true } }),
}
-- PRIDE. Gallowglass Spire: built, not grown. Square halls and straight galleries; then terraced halls.
Field.RECIPES.spire = {
    recipe({ size = { 96, 64 }, main = 7, branches = 4, loops = 2, zoneR = { 5, 8 }, corridor = 1, wander = 0.26,
      walk = { 90, 240 }, elites = 1, stepsPerFight = 40,
      terrain = { gen = "spire", rooms = true, columns = false } }),
    recipe({ size = { 100, 68 }, main = 8, branches = 5, loops = 1, zoneR = { 5, 8 }, corridor = 1, wander = 0.30,
      walk = { 100, 260 }, elites = 2, stepsPerFight = 36,
      terrain = { gen = "spire", rooms = true, columns = true } }),
}
-- THE CROWN. The Underworld: obsidian halls, each ringed by the black river and bridged where a gallery
-- meets it. One floor, so its two recipes are the same.
local UNDER = recipe({ size = { 100, 68 }, main = 8, branches = 4, loops = 1, zoneR = { 6, 8 }, corridor = 1,
    wander = 0.30, walk = { 100, 260 }, elites = 2, stepsPerFight = 36, merchant = 0.3,
    terrain = { gen = "underworld", rooms = true } })
Field.RECIPES.underworld = { UNDER, UNDER }

-- Any biome without a recipe walks the forest's, read as rock. None of the fifteen floors does today.
local STAND_IN = {
    recipe({ size = { 96, 64 }, main = 7, branches = 4, loops = 2, zoneR = { 6, 9 }, corridor = 2, wander = 0.30,
      walk = { 90, 220 }, elites = 1, stepsPerFight = 44,
      terrain = { gen = "forest", clumpR = 3.4, clumpSize = { 1.4, 2.6 }, fill = 0.70, obstacle = "ROCK" } }),
}
Field.STAND_IN_BIOMES = {}

Field.MAX_ATTEMPTS = 12

-- ---------------------------------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------------------------------
local floor, ceil, sqrt, max, min = math.floor, math.ceil, math.sqrt, math.max, math.min

local function grid(w, h, v)
    local g = {}
    for y = 1, h do
        local row = {}
        for x = 1, w do row[x] = v end
        g[y] = row
    end
    return g
end

local function inBounds(f, x, y) return x >= 1 and y >= 1 and x <= f.w and y <= f.h end

-- Smoothed value noise on a lattice of `cell` tiles, 0..1. Seeded off the floor's own generator.
local function valueNoise(rng, w, h, cell)
    local gw, gh = ceil(w / cell) + 2, ceil(h / cell) + 2
    local lat = {}
    for j = 0, gh do
        lat[j] = {}
        for i = 0, gw do lat[j][i] = rng:random() end
    end
    return function(x, y)
        local fx, fy = x / cell, y / cell
        local i, j = floor(fx), floor(fy)
        local tx, ty = fx - i, fy - j
        tx, ty = tx * tx * (3 - 2 * tx), ty * ty * (3 - 2 * ty)
        -- wrapped, so a caller sampling past the floor (a scaled second octave) reads the lattice again
        i, j = i % gw, j % gh
        local a = lat[j][i] + (lat[j][i + 1] - lat[j][i]) * tx
        local b = lat[j + 1][i] + (lat[j + 1][i + 1] - lat[j + 1][i]) * tx
        return a + (b - a) * ty
    end
end

local function stampDisc(g, w, h, cx, cy, r, v)
    local r2 = r * r + 0.25
    for y = max(1, floor(cy - r)), min(h, ceil(cy + r)) do
        for x = max(1, floor(cx - r)), min(w, ceil(cx + r)) do
            local dx, dy = x - cx, y - cy
            if dx * dx + dy * dy <= r2 then g[y][x] = v end
        end
    end
end

-- A wobbly line from a to b: midpoint displacement, `depth` levels, displacement shrinking by half.
local function wobble(rng, ax, ay, bx, by, amp, depth, out)
    if depth <= 0 then
        out[#out + 1] = { bx, by }
        return
    end
    local mx, my = (ax + bx) / 2, (ay + by) / 2
    local dx, dy = bx - ax, by - ay
    local len = sqrt(dx * dx + dy * dy)
    if len > 0 then
        local off = (rng:random() * 2 - 1) * amp
        mx, my = mx - dy / len * off, my + dx / len * off
    end
    wobble(rng, ax, ay, mx, my, amp / 2, depth - 1, out)
    wobble(rng, mx, my, bx, by, amp / 2, depth - 1, out)
end

-- Walk a polyline in half-tile steps, calling fn(x, y) at each sample.
local function walkLine(points, fn)
    for i = 2, #points do
        local ax, ay = points[i - 1][1], points[i - 1][2]
        local bx, by = points[i][1], points[i][2]
        local dx, dy = bx - ax, by - ay
        local steps = max(1, ceil(sqrt(dx * dx + dy * dy) * 2))
        for s = 0, steps do
            local t = s / steps
            fn(ax + dx * t, ay + dy * t)
        end
    end
end

-- Breadth-first distances (in tiles, 4-way) from (sx, sy) over walkable ground.
function Field.distances(f, sx, sy)
    local dist = grid(f.w, f.h, false)
    if not Field.walkable(f, sx, sy) then return dist end
    dist[sy][sx] = 0
    local qx, qy, head = { sx }, { sy }, 1
    while head <= #qx do
        local x, y = qx[head], qy[head]
        head = head + 1
        local d = dist[y][x] + 1
        for _, o in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local nx, ny = x + o[1], y + o[2]
            if inBounds(f, nx, ny) and dist[ny][nx] == false and Field.walkable(f, nx, ny) then
                dist[ny][nx] = d
                qx[#qx + 1], qy[#qy + 1] = nx, ny
            end
        end
    end
    return dist
end

function Field.walkable(f, x, y)
    if not inBounds(f, x, y) then return false end
    local t = Field.TERRAIN[f.tiles[y][x]]
    return t ~= nil and t.walkable == true
end

-- ---------------------------------------------------------------------------------------------------
-- 1. THE ZONE GRAPH
-- ---------------------------------------------------------------------------------------------------
local function buildGraph(rng, r)
    local W, H = r.size[1], r.size[2]
    local zones, edges = {}, {}
    local function radius() return r.zoneR[1] + rng:random() * (r.zoneR[2] - r.zoneR[1]) end
    local pad = r.zoneR[2] + 3

    -- The main line wanders from the west edge to the east: a sine of random phase plus jitter.
    local phase, waves = rng:random() * math.pi * 2, 1 + rng:random() * 1.2
    local amp = H * r.wander
    for i = 1, r.main do
        local t = (i - 1) / (r.main - 1)
        local x = pad + t * (W - 2 * pad)
        local y = H / 2 + amp * math.sin(phase + t * math.pi * waves) + (rng:random() * 2 - 1) * H * 0.08
        y = max(pad, min(H - pad, y))
        zones[i] = { id = i, x = x, y = y, r = radius(), main = true }
        if i > 1 then edges[#edges + 1] = { i - 1, i } end
    end
    zones[1].kind, zones[r.main].kind = "entry", "lair"

    local function clear(x, y, rad)
        if x < pad or y < pad or x > W - pad or y > H - pad then return false end
        for _, z in ipairs(zones) do
            local dx, dy = z.x - x, z.y - y
            if sqrt(dx * dx + dy * dy) < z.r + rad + 2 then return false end
        end
        return true
    end

    -- Branches hang off the main line (never off the lair: the boss's room is the end, not a hub).
    for _ = 1, r.branches do
        for _ = 1, 150 do
            local host = zones[rng:random(1, r.main - 1)]
            -- mostly up or down off the line, where the room is; never straight back along it
            local a = (rng:random() < 0.5 and -1 or 1) * (math.pi / 2 + (rng:random() * 2 - 1) * 0.9)
            local d = host.r + 7 + rng:random() * 12
            local rad = radius()
            local x, y = host.x + math.cos(a) * d, host.y + math.sin(a) * d
            if clear(x, y, rad) then
                zones[#zones + 1] = { id = #zones + 1, x = x, y = y, r = rad, main = false, kind = "branch", host = host.id }
                edges[#edges + 1] = { host.id, #zones }
                break
            end
        end
    end

    -- Loops: corridors between main zones two or three apart, closest first, so the floor is not one line.
    local cands = {}
    for i = 1, r.main do
        for j = i + 2, min(r.main, i + 3) do
            if not (i == 1 and j == r.main) then
                local dx, dy = zones[i].x - zones[j].x, zones[i].y - zones[j].y
                cands[#cands + 1] = { i, j, sqrt(dx * dx + dy * dy) + rng:random() * 8 }
            end
        end
    end
    table.sort(cands, function(a, b) return a[3] < b[3] end)
    for k = 1, min(r.loops, #cands) do edges[#edges + 1] = { cands[k][1], cands[k][2], loop = true } end

    return zones, edges
end

-- Stamp the graph as the always-walkable CORE, the trail centrelines and the zone map.
local function stampCore(rng, f, r, twist)
    local core, trail, zoneAt = grid(f.w, f.h, false), grid(f.w, f.h, false), grid(f.w, f.h, false)
    local rooms = r.terrain.rooms
    for _, z in ipairs(f.zones) do
        -- an ellipse, a touch wider than tall, so a zone reads as a clearing rather than a coin; a BUILT
        -- biome (the Spire, the Underworld) squares it into a hall
        local rx, ry = z.r * (1.05 + rng:random() * 0.2), z.r * (0.75 + rng:random() * 0.15)
        if rooms then z.x, z.y = floor(z.x + 0.5), floor(z.y + 0.5); rx, ry = floor(rx), floor(ry) end
        z.rx, z.ry = rx, ry
        for y = max(1, floor(z.y - ry)), min(f.h, ceil(z.y + ry)) do
            for x = max(1, floor(z.x - rx)), min(f.w, ceil(z.x + rx)) do
                local dx, dy = (x - z.x) / rx, (y - z.y) / ry
                if rooms or dx * dx + dy * dy <= 1 then core[y][x] = true; zoneAt[y][x] = z.id end
            end
        end
    end
    for _, e in ipairs(f.edges) do
        local a, b = f.zones[e[1]], f.zones[e[2]]
        local dx, dy = b.x - a.x, b.y - a.y
        local len = sqrt(dx * dx + dy * dy)
        local pts = { { a.x, a.y } }
        if rooms then
            -- a straight gallery with one turn: across, then along
            if rng:random() < 0.5 then pts[#pts + 1] = { b.x, a.y } else pts[#pts + 1] = { a.x, b.y } end
            pts[#pts + 1] = { b.x, b.y }
        else
            wobble(rng, a.x, a.y, b.x, b.y, len * 0.22 * (twist or 1), 3, pts)
        end
        e.points = pts
        walkLine(pts, function(x, y)
            stampDisc(core, f.w, f.h, x, y, r.corridor, true)
            local tx, ty = floor(x + 0.5), floor(y + 0.5)
            if inBounds(f, tx, ty) then trail[ty][tx] = true end
        end)
    end
    f.core, f.trail, f.zoneAt = core, trail, zoneAt
end

-- ---------------------------------------------------------------------------------------------------
-- 2. TERRAIN GENERATORS, one per biome
-- ---------------------------------------------------------------------------------------------------
local GEN = {}

-- FOREST: tree clumps dart-thrown over the floor (a Poisson disc), thickened by a noise field, with the
-- core cleared and its centrelines worn into trails. Recipe 2 adds a river crossing the main line, which
-- the core bridges wherever a corridor meets it.
function GEN.forest(rng, f, r)
    local T, tr = Field.T, r.terrain
    local obstacle = T[tr.obstacle or "TREE"]
    local tiles = grid(f.w, f.h, T.GROUND)
    local noise = valueNoise(rng, f.w, f.h, 7)

    local clumps, tries = {}, floor(f.w * f.h / (tr.clumpR * tr.clumpR) * 2.2)
    for _ = 1, tries do
        local x, y = 1 + rng:random() * (f.w - 1), 1 + rng:random() * (f.h - 1)
        local ok = true
        for _, c in ipairs(clumps) do
            local dx, dy = c[1] - x, c[2] - y
            if dx * dx + dy * dy < tr.clumpR * tr.clumpR then ok = false; break end
        end
        if ok then clumps[#clumps + 1] = { x, y } end
    end
    for _, c in ipairs(clumps) do
        local s = tr.clumpSize[1] + rng:random() * (tr.clumpSize[2] - tr.clumpSize[1])
        stampDisc(tiles, f.w, f.h, c[1], c[2], s, obstacle)
    end
    for y = 1, f.h do
        for x = 1, f.w do
            if noise(x, y) > tr.fill then tiles[y][x] = obstacle end
            if x <= 2 or y <= 2 or x >= f.w - 1 or y >= f.h - 1 then tiles[y][x] = obstacle end
        end
    end

    if tr.river then
        -- A river runs north to south across the middle third, so the main line has to cross it.
        local rx = f.w * (0.38 + rng:random() * 0.24)
        local pts = { { rx, 1 } }
        wobble(rng, rx, 1, rx + (rng:random() * 2 - 1) * 10, f.h, f.w * 0.12, 4, pts)
        walkLine(pts, function(x, y)
            stampDisc(tiles, f.w, f.h, x, y, 2.6, T.SHALLOW)
            stampDisc(tiles, f.w, f.h, x, y, 1.6, T.WATER)
        end)
    end

    for y = 1, f.h do
        for x = 1, f.w do
            if f.core[y][x] then
                local was = tiles[y][x]
                -- where the river runs through a zone it is a ford (slow wading); only a corridor bridges it
                if was == T.WATER and f.zoneAt[y][x] then tiles[y][x] = T.SHALLOW
                elseif was == T.WATER then tiles[y][x] = T.BRIDGE
                elseif was ~= T.SHALLOW and was ~= T.BRIDGE then
                    tiles[y][x] = f.trail[y][x] and T.PATH or T.GROUND
                end
            end
        end
    end
    return tiles
end

-- CAVE: random fill only near the graph, smoothed by a cellular automaton (the 4-5 rule), then the core
-- carved through so the caverns always join. Recipe 2 adds lone pillars in the caverns and a stream.
function GEN.cave(rng, f, r)
    local T, tr = Field.T, r.terrain
    local reach = tr.reach
    -- how far each tile is from the core (capped), to keep the caverns hugging the graph
    local near = grid(f.w, f.h, false)
    for y = 1, f.h do
        for x = 1, f.w do
            if f.core[y][x] then
                for yy = max(1, y - reach), min(f.h, y + reach) do
                    for xx = max(1, x - reach), min(f.w, x + reach) do near[yy][xx] = true end
                end
            end
        end
    end
    local open = grid(f.w, f.h, false)
    for y = 2, f.h - 1 do
        for x = 2, f.w - 1 do
            if near[y][x] then open[y][x] = rng:random() < tr.openP end
        end
    end
    for _ = 1, tr.passes do
        local nxt = grid(f.w, f.h, false)
        for y = 2, f.h - 1 do
            for x = 2, f.w - 1 do
                if near[y][x] then
                    local rock = 0
                    for dy = -1, 1 do
                        for dx = -1, 1 do
                            if (dx ~= 0 or dy ~= 0) and not open[y + dy][x + dx] then rock = rock + 1 end
                        end
                    end
                    if rock >= 5 then nxt[y][x] = false
                    elseif rock <= 3 then nxt[y][x] = true
                    else nxt[y][x] = open[y][x] end
                end
            end
        end
        open = nxt
    end
    local tiles = grid(f.w, f.h, T.ROCK)
    for y = 1, f.h do
        for x = 1, f.w do
            if open[y][x] or f.core[y][x] then tiles[y][x] = T.GROUND end
        end
    end
    if tr.pillars then
        -- lone pillars inside caverns, never on a corridor centreline, never touching another pillar
        for y = 3, f.h - 2 do
            for x = 3, f.w - 2 do
                if f.zoneAt[y][x] and not f.trail[y][x] and rng:random() < tr.pillars then
                    local free = true
                    for dy = -1, 1 do
                        for dx = -1, 1 do if tiles[y + dy][x + dx] ~= T.GROUND then free = false end end
                    end
                    if free then tiles[y][x] = T.ROCK end
                end
            end
        end
    end
    if tr.stream then
        -- a shallow stream wandering across the deeps: slow ground, never a wall
        local sy = f.h * (0.3 + rng:random() * 0.4)
        local pts = { { 1, sy } }
        wobble(rng, 1, sy, f.w, sy + (rng:random() * 2 - 1) * 12, f.h * 0.2, 4, pts)
        walkLine(pts, function(x, y)
            local tx, ty = floor(x + 0.5), floor(y + 0.5)
            for dy = -1, 1 do
                local yy = ty + dy
                if inBounds(f, tx, yy) and tiles[yy][tx] == T.GROUND then tiles[yy][tx] = T.SHALLOW end
            end
        end)
    end
    return tiles
end

-- Shared finishing pass: the core is always walkable. Water under a corridor is bridged; under a zone it
-- is a ford (slow wading) unless the biome says the zone is dry land.
local function carveCore(f, tiles, opts)
    local T = Field.T
    opts = opts or {}
    for y = 1, f.h do
        for x = 1, f.w do
            if f.core[y][x] then
                local was = tiles[y][x]
                local zone = f.zoneAt[y][x]
                if was == T.WATER and zone and not opts.dryZones then tiles[y][x] = T.SHALLOW
                elseif was == T.WATER then tiles[y][x] = zone and (opts.zoneGround or T.GROUND) or T.BRIDGE
                elseif not (Field.TERRAIN[was] and Field.TERRAIN[was].walkable) then
                    tiles[y][x] = (opts.trails and f.trail[y][x]) and T.PATH or (zone and opts.zoneGround or T.GROUND)
                end
            end
        end
    end
    return tiles
end

local function border(f, tiles, code)
    for y = 1, f.h do
        for x = 1, f.w do
            if x <= 2 or y <= 2 or x >= f.w - 1 or y >= f.h - 1 then tiles[y][x] = code end
        end
    end
end

-- SWAMP: black water everywhere a noise field is low; land where it is high, shallows on the margin. The
-- zones are dry islands and the corridors boardwalks over the water. Recipe 2 grows reed beds on the land.
function GEN.swamp(rng, f, r)
    local T, tr = Field.T, r.terrain
    local tiles = grid(f.w, f.h, T.WATER)
    local n1, n2 = valueNoise(rng, f.w, f.h, 6), valueNoise(rng, f.w, f.h, 2.5)
    for y = 1, f.h do
        for x = 1, f.w do
            local v = n1(x, y) * 0.75 + n2(x, y) * 0.25
            if v > tr.land then tiles[y][x] = T.GROUND
            elseif v > tr.land - 0.07 then tiles[y][x] = T.SHALLOW end
            if tiles[y][x] == T.GROUND and tr.reeds > 0 and n2(x * 1.7, y * 1.7) > 1 - tr.reeds then tiles[y][x] = T.TREE end
        end
    end
    border(f, tiles, T.WATER)
    -- islands: a zone is land with a shallow lip
    for y = 1, f.h do
        for x = 1, f.w do
            if f.zoneAt[y][x] then tiles[y][x] = T.GROUND end
        end
    end
    return carveCore(f, tiles, { dryZones = true })
end

-- DESERT: open sand, a scatter of rock, and the zones ringed by broken ruins (pillars with gaps). Recipe 2
-- runs long dune ridges across the floor, broken wherever a corridor passes.
function GEN.desert(rng, f, r)
    local T, tr = Field.T, r.terrain
    local tiles = grid(f.w, f.h, T.GROUND)
    for y = 1, f.h do
        for x = 1, f.w do
            if rng:random() < tr.rocks then stampDisc(tiles, f.w, f.h, x, y, rng:random() < 0.3 and 1.4 or 0.5, T.ROCK) end
        end
    end
    for _ = 1, tr.ridges or 0 do
        local x0, y0 = rng:random() * f.w, rng:random() * f.h
        local a = (rng:random() * 0.6 - 0.3) + (rng:random() < 0.5 and 0 or math.pi / 2)
        local len = 18 + rng:random() * 26
        local pts = { { x0, y0 } }
        wobble(rng, x0, y0, x0 + math.cos(a) * len, y0 + math.sin(a) * len, 6, 3, pts)
        walkLine(pts, function(x, y) stampDisc(tiles, f.w, f.h, x, y, 1.1, T.ROCK) end)
    end
    border(f, tiles, T.ROCK)
    tiles = carveCore(f, tiles)
    -- the ruins: pillars every few tiles around each zone's rim, outside the core so they never block it
    for _, z in ipairs(f.zones) do
        local steps = floor(z.r * 2.2)
        for k = 0, steps - 1 do
            if rng:random() < 0.6 then
                local a = k / steps * math.pi * 2
                local x, y = floor(z.x + math.cos(a) * (z.rx + 1.5) + 0.5), floor(z.y + math.sin(a) * (z.ry + 1.5) + 0.5)
                if inBounds(f, x, y) and not f.core[y][x] then tiles[y][x] = T.ROCK end
            end
        end
    end
    return tiles
end

-- VOLCANIC: ridged noise cut into lava channels (WATER, read as lava by the biome), boulders on the
-- plateaus, the corridors crossing the channels as stone ridges (bridges).
function GEN.volcanic(rng, f, r)
    local T, tr = Field.T, r.terrain
    local tiles = grid(f.w, f.h, T.GROUND)
    local n = valueNoise(rng, f.w, f.h, 9)
    local m = valueNoise(rng, f.w, f.h, 4)
    for y = 1, f.h do
        for x = 1, f.w do
            local ridge = math.abs(n(x, y) - 0.5) + (m(x, y) - 0.5) * 0.08
            if ridge < tr.lava then tiles[y][x] = T.WATER
            elseif rng:random() < tr.boulders then tiles[y][x] = T.ROCK end
        end
    end
    border(f, tiles, T.ROCK)
    return carveCore(f, tiles, { dryZones = true })
end

-- TUNDRA: snow, pine stands from a noise field, and frozen lakes (ice: fast and slippery) where another
-- field is high. The ice is never cleared by the core: a corridor across a lake is a slide. Recipe 2
-- piles rock drifts on the snow.
function GEN.tundra(rng, f, r)
    local T, tr = Field.T, r.terrain
    local tiles = grid(f.w, f.h, T.GROUND)
    local pines, lakes = valueNoise(rng, f.w, f.h, 5), valueNoise(rng, f.w, f.h, 11)
    for y = 1, f.h do
        for x = 1, f.w do
            if lakes(x, y) > tr.ice then tiles[y][x] = T.ICE
            elseif pines(x, y) > tr.pines then tiles[y][x] = T.TREE
            elseif tr.drifts and rng:random() < 0.02 then stampDisc(tiles, f.w, f.h, x, y, 1.2, T.ROCK) end
        end
    end
    border(f, tiles, T.TREE)
    return carveCore(f, tiles)
end

-- SPIRE: stone everywhere but the halls and galleries the graph lays down square. Recipe 2 sets columns in
-- the halls on a grid, off the galleries' lines.
function GEN.spire(rng, f, r)
    local T, tr = Field.T, r.terrain
    local tiles = grid(f.w, f.h, T.ROCK)
    tiles = carveCore(f, tiles)
    if tr.columns then
        for _, z in ipairs(f.zones) do
            for y = floor(z.y - z.ry) + 2, floor(z.y + z.ry) - 2, 3 do
                for x = floor(z.x - z.rx) + 2, floor(z.x + z.rx) - 2, 3 do
                    if inBounds(f, x, y) and not f.trail[y][x] and math.abs(x - z.x) + math.abs(y - z.y) > 2 then
                        tiles[y][x] = T.ROCK
                    end
                end
            end
        end
    end
    return tiles
end

-- UNDERWORLD: obsidian halls as the Spire builds them, each ringed by the black river (WATER) one tile
-- out, which the galleries bridge where they leave a hall.
function GEN.underworld(rng, f, r)
    local T = Field.T
    local tiles = grid(f.w, f.h, T.ROCK)
    for _, z in ipairs(f.zones) do
        for y = floor(z.y - z.ry) - 2, floor(z.y + z.ry) + 2 do
            for x = floor(z.x - z.rx) - 2, floor(z.x + z.rx) + 2 do
                if inBounds(f, x, y) and not f.zoneAt[y][x] then tiles[y][x] = T.WATER end
            end
        end
    end
    return carveCore(f, tiles, { dryZones = true })
end

-- ---------------------------------------------------------------------------------------------------
-- 3. PLACEMENT
-- ---------------------------------------------------------------------------------------------------
local function nearestWalkable(f, x, y)
    x, y = floor(x + 0.5), floor(y + 0.5)
    for rad = 0, 12 do
        for dy = -rad, rad do
            for dx = -rad, rad do
                if max(math.abs(dx), math.abs(dy)) == rad and Field.walkable(f, x + dx, y + dy) then
                    return x + dx, y + dy
                end
            end
        end
    end
end

local function place(rng, f, r)
    local zones = f.zones
    local mainCount = r.main
    f.entry = { nearestWalkable(f, zones[1].x, zones[1].y) }
    f.lair = { nearestWalkable(f, zones[mainCount].x, zones[mainCount].y) }
    f.spots, f.roamers, f.safe = {}, {}, {}

    local function spot(kind, z)
        local x, y = nearestWalkable(f, z.x, z.y)
        f.spots[#f.spots + 1] = { kind = kind, x = x, y = y, zone = z.id }
    end
    spot("stair", zones[1])              -- the way back up: climbing out is only at a stair
    local campZone = zones[mainCount - 1]
    campZone.kind = "camp"
    spot("camp", campZone)               -- a camp alone before the boss (the author's Spire pacing)
    f.safe[zones[1].id], f.safe[campZone.id], f.safe[zones[mainCount].id] = true, true, true

    local branches = {}
    for _, z in ipairs(zones) do if z.kind == "branch" then branches[#branches + 1] = z end end
    local merchantDealt = false
    for i, z in ipairs(branches) do
        local kind = r.rewards[(i - 1) % #r.rewards + 1]
        if not merchantDealt and kind ~= "chest" and rng:random() < r.merchant then
            kind, merchantDealt = "merchant", true
        end
        z.reward = kind
        spot(kind, z)
        if kind == "merchant" then f.safe[z.id] = true end
    end

    -- Elites patrol main zones from the third to the one before the camp, never two in one zone.
    local pool = {}
    for i = 3, mainCount - 2 do pool[#pool + 1] = zones[i] end
    for k = #pool, 2, -1 do local j = rng:random(1, k); pool[k], pool[j] = pool[j], pool[k] end
    local function patrol(z, share)
        local pts, a0 = {}, rng:random() * math.pi * 2
        for k = 0, 3 do
            local a = a0 + k * math.pi / 2
            local x, y = nearestWalkable(f, z.x + math.cos(a) * z.r * share, z.y + math.sin(a) * z.r * share * 0.75)
            pts[#pts + 1] = { x, y }
        end
        return pts
    end
    for k = 1, min(r.elites, #pool) do
        local z = pool[k]
        z.kind = "elite"
        f.roamers[#f.roamers + 1] = { kind = "elite", zone = z.id, patrol = patrol(z, 0.55) }
    end
    f.roamers[#f.roamers + 1] = { kind = "boss", zone = zones[mainCount].id, patrol = patrol(zones[mainCount], 0.35) }
end

-- ---------------------------------------------------------------------------------------------------
-- CHECKS
-- ---------------------------------------------------------------------------------------------------
function Field.validate(f)
    local problems = {}
    if not (f.entry and f.entry[1]) then return false, { "no entry" } end
    if not (f.lair and f.lair[1]) then return false, { "no lair" } end
    local dist = Field.distances(f, f.entry[1], f.entry[2])
    local function reach(x, y, what)
        if not (x and y and dist[y] and dist[y][x]) then problems[#problems + 1] = what .. " unreachable" end
    end
    reach(f.lair[1], f.lair[2], "lair")
    for _, s in ipairs(f.spots) do reach(s.x, s.y, s.kind) end
    for _, ro in ipairs(f.roamers) do
        for _, p in ipairs(ro.patrol) do reach(p[1], p[2], ro.kind .. " patrol") end
    end
    local walk = dist[f.lair[2]] and dist[f.lair[2]][f.lair[1]]
    f.walk = walk or nil
    local band = f.recipe.walk
    if walk and (walk < band[1] or walk > band[2]) then
        problems[#problems + 1] = ("walk %d outside %d..%d"):format(walk, band[1], band[2])
    end
    return #problems == 0, problems
end

-- ---------------------------------------------------------------------------------------------------
-- GENERATE
-- ---------------------------------------------------------------------------------------------------

-- Roll one floor. `opts` = { biome, recipe (1|2), seed }. Re-rolls on seed + attempt when a roll fails
-- its checks, up to MAX_ATTEMPTS; the result carries `attempts` and, if every roll failed, `problems`
-- (the last roll's), so a caller or a spec can see it rather than walk a broken floor silently.
function Field.generate(opts)
    local biome = opts.biome or "forest"
    local recipes = Field.RECIPES[biome] or STAND_IN
    local recipeIndex = opts.recipe or 1
    local r = recipes[recipeIndex] or recipes[1]
    local seed = opts.seed or 0
    local gen = GEN[r.terrain.gen] or GEN.forest
    local f, ok, problems
    for attempt = 1, Field.MAX_ATTEMPTS do
        local rng = love.math.newRandomGenerator(seed + (attempt - 1) * 7919)
        f = { biome = biome, recipeIndex = recipeIndex, recipe = r, seed = seed, w = r.size[1], h = r.size[2],
              standIn = Field.STAND_IN_BIOMES[biome] or false, stepsPerFight = r.stepsPerFight }
        f.zones, f.edges = buildGraph(rng, r)
        stampCore(rng, f, r, r.terrain.twist)
        f.tiles = gen(rng, f, r)
        place(rng, f, r)
        ok, problems = Field.validate(f)
        f.attempts = attempt
        if ok then break end
    end
    if not ok then f.problems = problems end
    f.core, f.trail = nil, nil -- generation scaffolding; zoneAt stays (the walker asks which zone it is in)
    Field.scatter(f, r.pickups or Field.PICKUPS)
    return f
end

-- RESOURCE PICKUPS (2026-12-29, the author: "there should be resource pick ups scattered throughout the
-- map"). The rewards keep the dead ends (a reward is what a branch is FOR, docs/free-roam.md); these are
-- the small finds between them -- a purse, forging stock, a draught -- lying on open ground and taken by
-- walking over them, so the line from the stair to the lair is not empty walking. WHAT each one holds is
-- rolled when it is taken (FieldRun.pickup); here is only where they lie.
--
-- Off a generator of its own, after the floor is final, so adding or re-counting them never moves a
-- tile, a zone or a spot of a floor somebody has already walked. Spaced from every spot, the entry, the
-- lair and each other, so a pickup is never read as the reward it stands beside.
Field.PICKUPS = 12
Field.PICKUP_GAP = 7       -- tiles between two pickups
Field.PICKUP_CLEAR = 4     -- tiles from a spot, the entry or the lair
function Field.scatter(f, count)
    f.pickups = {}
    if not count or count <= 0 then return f.pickups end
    local rng = love.math.newRandomGenerator((f.seed or 0) * 3 + 104723)
    local open = {}
    for y = 1, f.h do
        for x = 1, f.w do
            if Field.walkable(f, x, y) then open[#open + 1] = { x, y } end
        end
    end
    local keep = { f.entry, f.lair }
    for _, s in ipairs(f.spots) do keep[#keep + 1] = { s.x, s.y } end
    local function clear(x, y)
        for _, k in ipairs(keep) do
            if k and (k[1] - x) ^ 2 + (k[2] - y) ^ 2 < Field.PICKUP_CLEAR ^ 2 then return false end
        end
        for _, p in ipairs(f.pickups) do
            if (p.x - x) ^ 2 + (p.y - y) ^ 2 < Field.PICKUP_GAP ^ 2 then return false end
        end
        return true
    end
    for _ = 1, count * 40 do
        if #f.pickups >= count or #open == 0 then break end
        local t = open[rng:random(1, #open)]
        if clear(t[1], t[2]) then f.pickups[#f.pickups + 1] = { x = t[1], y = t[2] } end
    end
    return f.pickups
end

-- Is the hidden fodder roll live on this tile? Not in a safe zone (entry, camp, merchant, lair: the lair
-- has its own fight, the boss).
function Field.rollsAt(f, x, y)
    local z = f.zoneAt and f.zoneAt[y] and f.zoneAt[y][x]
    return not (z and f.safe[z])
end

-- ---------------------------------------------------------------------------------------------------
-- THE FIFTEEN FLOORS. Seven circles of two, then the Crown; the circle order is fixed, and read off
-- Descent.SINS rather than copied here so the two can never disagree ([[one-ladder-arithmetic-copies]]).
-- ---------------------------------------------------------------------------------------------------
Field.FLOORS = 15

function Field.biomeOf(floorN)
    local Descent = require("models.descent")
    local per = Descent.FLOORS_PER_CIRCLE or 2
    -- The sin the game fields on this floor (Descent.sinAt, the fixed order), so the ground and the
    -- general standing on it can never disagree.
    local sin = floorN < Field.FLOORS and Descent.sinAt({ floor = floorN, shuffled = false }, floorN) or nil
    if floorN >= Field.FLOORS or not sin then return "underworld", 1 end
    return sin.biome, (floorN - 1) % per + 1
end

-- A floor's seed for one descent. Every descent regenerates (the author: a replay is "a fresh regen"),
-- so the visit count is part of it; the same save, floor and visit always give the same ground.
function Field.seedFor(saveSeed, floorN, visit)
    return ((saveSeed or 0) * 1000003 + (floorN or 1) * 7907 + (visit or 0) * 104729) % 2147483647
end

-- AN AUTHORED FIELD (2026-12-29, the author: "Prologue also becomes a fixed map that you can roam
-- around"). A hand-drawn layout instead of a roll, for Act 0:
--
--   layout = { biome, rows = { "#####...", ... }, spots = { ["1"] = { kind, spec }, ... } }
--
--   #  tree (or rock, on a ground without trees)   .  ground   ,  path   ~  water   =  bridge
--   @  where the company starts                    C  the lair (the guardian stands here)
--   1-9, a-z  a spot, described by `spots` under that character
--
-- No fodder rolls anywhere on it (every tile is safe ground): what is on an authored map is what the
-- author put there. Two optional pieces (2026-12-30, the author: "the scripted fights [are] hidden
-- 'random' encounters that are triggered when entering the room of the non-combat encounters. the boss
-- should be visible"):
--
--   spots[ch].ambush = spec   a written fight hidden in that spot's ROOM -- the open ground ('.') joined
--                             to the spot -- sprung the first time the leader sets foot in it
--                             (models/field_walk.lua). The room is `f.roomOf[y][x]` = the spot's index.
--   roamingBoss = true        the guardian is a visible roamer patrolling its clearing (a lair zone of
--                             Field.AUTHORED_LAIR_R around `C`), as on a generated floor, rather than a
--                             spot to press. It gives chase only inside its clearing.
Field.AUTHORED_LAIR_R = 2.5

-- The open ground ('.' / GROUND) joined to (x, y) by four-way steps, as a list of tiles.
local function groundRoom(f, x, y)
    local out, seen = {}, {}
    local function k(a, b) return b * 100000 + a end
    local stack = { { x, y } }
    seen[k(x, y)] = true
    while #stack > 0 do
        local t = table.remove(stack)
        out[#out + 1] = t
        for _, o in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local nx, ny = t[1] + o[1], t[2] + o[2]
            if not seen[k(nx, ny)] and f.tiles[ny] and f.tiles[ny][nx] == Field.T.GROUND then
                seen[k(nx, ny)] = true
                stack[#stack + 1] = { nx, ny }
            end
        end
    end
    return out
end

function Field.authored(layout)
    local rows = layout.rows
    local h, w = #rows, 0
    for _, row in ipairs(rows) do w = math.max(w, #row) end
    local wall = (layout.biome == "cave" or layout.biome == "spire") and Field.T.ROCK or Field.T.TREE
    local f = { biome = layout.biome or "forest", recipeIndex = 1, seed = 0, w = w, h = h, authored = true,
        standIn = false, stepsPerFight = math.huge, recipe = { walk = { 0, math.huge } },
        tiles = {}, zones = { { id = 1, x = w / 2, y = h / 2, r = math.max(w, h), kind = "main" } },
        edges = {}, zoneAt = {}, spots = {}, roamers = {}, pickups = {}, safe = { [1] = true }, attempts = 1 }
    local CODE = { ["#"] = wall, ["."] = Field.T.GROUND, [","] = Field.T.PATH, ["~"] = Field.T.WATER,
        ["="] = Field.T.BRIDGE }
    for y = 1, h do
        f.tiles[y], f.zoneAt[y] = {}, {}
        local row = rows[y]
        for x = 1, w do
            local ch = row:sub(x, x)
            if ch == "" then ch = "#" end
            f.tiles[y][x] = CODE[ch] or Field.T.GROUND
            f.zoneAt[y][x] = 1
            if ch == "@" then f.entry = { x, y } end
            if ch == "C" then f.lair = { x, y } end
            if ch ~= "@" and layout.spots and layout.spots[ch] then
                local s = layout.spots[ch]
                f.spots[#f.spots + 1] = { kind = s.kind, x = x, y = y, zone = 1, spec = s.spec, key = ch,
                    ambush = s.ambush }
            end
        end
    end
    f.lair = f.lair or f.entry
    -- the hidden rooms: every ground tile joined to an ambushing spot answers that spot's index
    for i, s in ipairs(f.spots) do
        if s.ambush then
            f.roomOf = f.roomOf or {}
            for _, t in ipairs(groundRoom(f, s.x, s.y)) do
                f.roomOf[t[2]] = f.roomOf[t[2]] or {}
                f.roomOf[t[2]][t[1]] = i
            end
        end
    end
    -- the visible guardian: a lair zone round `C`, safe ground like the rest, with the boss patrolling it
    if layout.roamingBoss and f.lair ~= f.entry then
        local cx, cy, R = f.lair[1], f.lair[2], Field.AUTHORED_LAIR_R
        f.zones[2] = { id = 2, x = cx + 0.5, y = cy + 0.5, r = R, kind = "lair" }
        f.safe[2] = true
        for y = math.max(1, math.floor(cy - R)), math.min(h, math.ceil(cy + R)) do
            for x = math.max(1, math.floor(cx - R)), math.min(w, math.ceil(cx + R)) do
                if (x - cx) ^ 2 + (y - cy) ^ 2 <= R * R and Field.walkable(f, x, y) then f.zoneAt[y][x] = 2 end
            end
        end
        local patrol = { { cx, cy } }
        for _, o in ipairs({ { -2, 0 }, { 0, 1 }, { 2, 0 }, { 0, -1 } }) do
            local px, py = cx + o[1], cy + o[2]
            if Field.walkable(f, px, py) then patrol[#patrol + 1] = { px, py } end
        end
        f.roamers[1] = { kind = "boss", zone = 2, patrol = patrol }
    end
    local ok, problems = Field.validate(f)
    if not ok then f.problems = problems end
    return f
end

function Field.forFloor(floorN, seed)
    local biome, recipe = Field.biomeOf(floorN)
    local f = Field.generate({ biome = biome, recipe = recipe, seed = seed })
    f.floor = floorN
    return f
end

return Field
