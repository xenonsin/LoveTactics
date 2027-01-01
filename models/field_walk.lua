-- WALKING A FIELD (models/field.lua): the leader's movement, the company trailing behind, the hidden fodder
-- roll, the roamers (elites and the boss) that patrol and chase, and the spot the leader stands at.
--
-- Pure logic, no love.graphics; the screen (ui/field_view.lua) feeds it an input vector and a dt and reads
-- back what happened. Positions are in TILE units (x = 3.5 is the middle of column 3), so the model never
-- learns the pixel size.
--
-- The author's rules (2026-12-29): the party follows the leader "like Octopath Traveler"; fodder fights
-- are random and hidden; elites and bosses are visible roamers.
local Field = require("models.field")

local Walk = {}

Walk.SPEED = 5.0          -- tiles a second, on ordinary ground
Walk.RADIUS = 0.30        -- the leader's body, for collision
Walk.SPACING = 1.15       -- tiles between one follower and the next on the trail
Walk.FOLLOWERS = 3
Walk.TALK = 1.4           -- how close the leader must be to a spot to act on it
Walk.CONTACT = 0.85       -- how close a roamer must come to start its fight
Walk.PICK = 0.75          -- how close the leader must pass to a pickup to take it
Walk.GRACE = 1.6          -- seconds after a fight with no contact and no roll
-- Roamers: a patrol pace, a chase pace slower than the leader (so a chase can be outrun), how far they
-- see, and how far from home they will follow before turning back.
Walk.ROAMER = {
    elite = { patrol = 2.0, chase = 4.0, sight = 6.5, leash = 2.4 },
    boss = { patrol = 1.2, chase = 3.6, sight = 5.0, leash = 1.5 },
}
-- The fodder roll: a fight every `stepsPerFight` tiles on average, never sooner than this share of it.
Walk.ROLL_FLOOR = 0.45

local floor, sqrt, max, min, abs = math.floor, math.sqrt, math.max, math.min, math.abs

local function tileOf(v) return floor(v) end

local function free(f, x, y, r)
    -- the four corners of the body's box must stand on walkable ground
    return Field.walkable(f, tileOf(x - r), tileOf(y - r)) and Field.walkable(f, tileOf(x + r), tileOf(y - r))
        and Field.walkable(f, tileOf(x - r), tileOf(y + r)) and Field.walkable(f, tileOf(x + r), tileOf(y + r))
end

-- Move a body by (dx, dy) with sliding collision: x then y, each refused alone.
local function move(f, b, dx, dy, r)
    local nx = b.x + dx
    if free(f, nx, b.y, r) then b.x = nx end
    local ny = b.y + dy
    if free(f, b.x, ny, r) then b.y = ny end
end

local function rollNext(w)
    local steps = w.field.stepsPerFight or 45
    return steps * (Walk.ROLL_FLOOR + w.rng:random() * (2 - 2 * Walk.ROLL_FLOOR))
end

-- A new walk over field `f`. opts = { seed, at = {x, y}, cleared = { [spotIndex] = true },
-- beaten = { [roamerIndex] = true }, meter, next }. Everything a save needs comes back out of Walk.snapshot.
function Walk.new(f, opts)
    opts = opts or {}
    local w = { field = f, rng = love.math.newRandomGenerator(opts.seed or f.seed or 1) }
    local at = opts.at or { f.entry[1] + 0.5, f.entry[2] + 0.5 }
    w.x, w.y = at[1], at[2]
    w.vx, w.vy = 0, 0
    w.facing = { 1, 0 }
    w.trail = {}
    for i = 1, Walk.FOLLOWERS * 6 do w.trail[i] = { w.x, w.y } end
    w.cleared = opts.cleared or {}
    w.picked = opts.picked or {}
    w.beaten = opts.beaten or {}
    w.sprung = opts.sprung or {}
    w.meter = opts.meter or 0
    w.next = opts.next or rollNext(w)
    w.grace = Walk.GRACE
    w.explored = opts.explored or {}
    w.roamers = {}
    for i, ro in ipairs(f.roamers) do
        if not w.beaten[i] then
            local p = ro.patrol[1]
            w.roamers[#w.roamers + 1] = { index = i, kind = ro.kind, zone = ro.zone, patrol = ro.patrol, at = 1,
                x = p[1] + 0.5, y = p[2] + 0.5, state = "patrol", home = f.zones[ro.zone] }
        end
    end
    Walk.explore(w)
    return w
end

-- What a save keeps: the field regenerates from its seed, so only the walk's own state is written.
function Walk.snapshot(w)
    local explored = {}
    for k, v in pairs(w.explored) do explored[k] = v end
    return { at = { w.x, w.y }, cleared = w.cleared, picked = w.picked, beaten = w.beaten, meter = w.meter, next = w.next,
        explored = explored, sprung = w.sprung }
end

-- The coarse map of where the company has been (for the corner map): cells of 4x4 tiles.
function Walk.explore(w)
    local cx, cy = floor(w.x / 4), floor(w.y / 4)
    for dy = -2, 2 do
        for dx = -2, 2 do w.explored[(cy + dy) * 1000 + (cx + dx)] = true end
    end
end
function Walk.seen(w, tx, ty) return w.explored[floor(ty / 4) * 1000 + floor(tx / 4)] == true end

-- Where follower `k` (1..FOLLOWERS) stands: k * SPACING back along the line the leader walked, measured
-- from the leader through the trail's points and interpolated between them. (It used to stand ON every
-- third point, and since a point is only dropped every third of a tile, the followers hopped a third of a
-- tile at a time instead of walking.)
function Walk.follower(w, k)
    local want = k * Walk.SPACING
    local px, py = w.x, w.y
    for i = 1, #w.trail do
        local q = w.trail[i]
        local dx, dy = q[1] - px, q[2] - py
        local seg = sqrt(dx * dx + dy * dy)
        if seg >= want then
            local t = want / seg
            return px + dx * t, py + dy * t
        end
        want = want - seg
        px, py = q[1], q[2]
    end
    return px, py
end

-- The spot the leader is close enough to act on, or nil. Returns the spot and its index.
function Walk.nearSpot(w)
    local best, bi, bd
    for i, s in ipairs(w.field.spots) do
        if not w.cleared[i] then
            local dx, dy = s.x + 0.5 - w.x, s.y + 0.5 - w.y
            local d = sqrt(dx * dx + dy * dy)
            if d <= Walk.TALK and (not bd or d < bd) then best, bi, bd = s, i, d end
        end
    end
    return best, bi
end

-- How near the next fodder fight is, for the lantern: "quiet", "restless" or "close".
function Walk.danger(w)
    if not Field.rollsAt(w.field, tileOf(w.x), tileOf(w.y)) then return "quiet" end
    local share = w.meter / w.next
    if share < 0.5 then return "quiet" elseif share < 0.85 then return "restless" end
    return "close"
end

-- Clear line of sight over walkable ground, sampled every half tile.
local function sees(f, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local n = max(1, floor(sqrt(dx * dx + dy * dy) * 2))
    for i = 1, n - 1 do
        local t = i / n
        if not Field.walkable(f, tileOf(ax + dx * t), tileOf(ay + dy * t)) then return false end
    end
    return true
end

-- Breadth-first steps from the leader's tile, out to `reach`, refreshed a few times a second while
-- anything chases: a roamer steps downhill on it, so it goes round a tree rather than into it.
local function chaseField(w, reach)
    local f = w.field
    local sx, sy = tileOf(w.x), tileOf(w.y)
    local dist = {}
    local function k(x, y) return y * 100000 + x end
    dist[k(sx, sy)] = 0
    local qx, qy, head = { sx }, { sy }, 1
    while head <= #qx do
        local x, y = qx[head], qy[head]
        head = head + 1
        local d = dist[k(x, y)] + 1
        if d <= reach then
            for _, o in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                local nx, ny = x + o[1], y + o[2]
                if dist[k(nx, ny)] == nil and Field.walkable(f, nx, ny) then
                    dist[k(nx, ny)] = d
                    qx[#qx + 1], qy[#qy + 1] = nx, ny
                end
            end
        end
    end
    w.chase = { dist = dist, key = k }
end

local function stepRoamer(w, ro, dt)
    local spec = Walk.ROAMER[ro.kind] or Walk.ROAMER.elite
    local f = w.field
    local home = ro.home
    local dx, dy = w.x - ro.x, w.y - ro.y
    local dLeader = sqrt(dx * dx + dy * dy)
    local hx, hy = ro.x - home.x, ro.y - home.y
    local fromHome = sqrt(hx * hx + hy * hy)
    local leash = home.r * spec.leash

    -- A roamer gives chase when it sees the company, unless the company stands somewhere safe (the stair,
    -- a camp, the merchant); the boss's own lair is not safe from the boss.
    local safe = not Field.rollsAt(f, tileOf(w.x), tileOf(w.y))
    local inLair = f.zoneAt[tileOf(w.y)] and f.zoneAt[tileOf(w.y)][tileOf(w.x)] == ro.zone
    if ro.state == "patrol" and w.grace <= 0 and dLeader <= spec.sight and sees(f, ro.x, ro.y, w.x, w.y)
        and (not safe or (ro.kind == "boss" and inLair)) then
        ro.state = "chase"
    elseif ro.state == "chase" and (fromHome > leash or dLeader > spec.sight * 1.8) then
        ro.state = "return"
    elseif ro.state == "return" and fromHome < home.r * 0.6 then
        ro.state = "patrol"
    end

    local tx, ty, speed
    if ro.state == "chase" then
        speed = spec.chase
        local c = w.chase
        local bx, by = tileOf(ro.x), tileOf(ro.y)
        local here = c and c.dist[c.key(bx, by)]
        if here and here > 1 then
            local best
            for _, o in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                local d = c.dist[c.key(bx + o[1], by + o[2])]
                if d and (not best or d < best[1]) then best = { d, bx + o[1] + 0.5, by + o[2] + 0.5 } end
            end
            if best then tx, ty = best[2], best[3] end
        end
        tx, ty = tx or w.x, ty or w.y
    elseif ro.state == "return" then
        speed, tx, ty = spec.patrol * 1.5, home.x, home.y
    else
        speed = spec.patrol
        local p = ro.patrol[ro.at]
        tx, ty = p[1] + 0.5, p[2] + 0.5
        local ex, ey = tx - ro.x, ty - ro.y
        if ex * ex + ey * ey < 0.09 then ro.at = ro.at % #ro.patrol + 1 end
    end
    local mx, my = tx - ro.x, ty - ro.y
    local len = sqrt(mx * mx + my * my)
    if len > 0.001 then
        local s = min(len, speed * dt)
        move(f, ro, mx / len * s, my / len * s, 0.3)
    end
    return dLeader
end

-- Advance the walk by dt with input (ix, iy) in -1..1 (any length; clamped to 1). Returns a list of
-- events: { type = "fodder" } when the hidden roll comes up, { type = "roamer", index, kind } when a
-- roamer touches the company, { type = "ambush", spot } when the leader enters a room hiding a fight.
function Walk.update(w, dt, ix, iy)
    local events = {}
    local f = w.field
    ix, iy = ix or 0, iy or 0
    local len = sqrt(ix * ix + iy * iy)
    if len > 1 then ix, iy, len = ix / len, iy / len, 1 end
    local ground = Field.TERRAIN[f.tiles[tileOf(w.y)] and f.tiles[tileOf(w.y)][tileOf(w.x)] or 1] or Field.TERRAIN[1]
    local speed = Walk.SPEED * (ground.speed or 1)
    -- On ice the company keeps its momentum: the input only nudges it.
    local grip = ground.slide and 2.5 or 30
    local k = min(1, grip * dt)
    w.vx = w.vx + (ix * speed - w.vx) * k
    w.vy = w.vy + (iy * speed - w.vy) * k
    if len > 0.1 then w.facing = { ix / len, iy / len } end
    local ox, oy = w.x, w.y
    move(f, w, w.vx * dt, w.vy * dt, Walk.RADIUS)
    local moved = sqrt((w.x - ox) ^ 2 + (w.y - oy) ^ 2)
    if moved < 1e-4 then w.vx, w.vy = w.vx * 0.5, w.vy * 0.5 end

    -- the trail: a point every third of a tile
    local head = w.trail[1]
    if (w.x - head[1]) ^ 2 + (w.y - head[2]) ^ 2 >= (Walk.SPACING / 3) ^ 2 then
        table.insert(w.trail, 1, { w.x, w.y })
        w.trail[#w.trail] = nil
        Walk.explore(w)
    end

    w.grace = max(0, w.grace - dt)
    -- the hidden roll counts ground walked outside the safe zones
    if moved > 0 and w.grace <= 0 and Field.rollsAt(f, tileOf(w.x), tileOf(w.y)) then
        w.meter = w.meter + moved
        if w.meter >= w.next then
            w.meter = 0
            w.next = rollNext(w)
            w.grace = Walk.GRACE
            events[#events + 1] = { type = "fodder" }
        end
    end

    -- an authored map's hidden fights (Field.authored's `ambush`): sprung the first time the leader steps
    -- into the room that hides one
    local room = f.roomOf and f.roomOf[tileOf(w.y)] and f.roomOf[tileOf(w.y)][tileOf(w.x)]
    if room and not w.sprung[room] and w.grace <= 0 then
        w.sprung[room] = true
        w.grace = Walk.GRACE
        events[#events + 1] = { type = "ambush", spot = room }
    end

    -- the pickups (Field.scatter): taken by walking over them, once a visit
    for i, p in ipairs(f.pickups or {}) do
        if not w.picked[i] then
            local dx, dy = p.x + 0.5 - w.x, p.y + 0.5 - w.y
            if dx * dx + dy * dy <= Walk.PICK * Walk.PICK then
                w.picked[i] = true
                events[#events + 1] = { type = "pickup", index = i }
            end
        end
    end

    -- the roamers
    local anyChase = false
    for _, ro in ipairs(w.roamers) do if ro.state == "chase" then anyChase = true end end
    w.chaseTimer = (w.chaseTimer or 0) - dt
    if anyChase and w.chaseTimer <= 0 then chaseField(w, 24); w.chaseTimer = 0.3 end
    for _, ro in ipairs(w.roamers) do
        local d = stepRoamer(w, ro, dt)
        if d <= Walk.CONTACT and w.grace <= 0 then
            w.grace = Walk.GRACE
            events[#events + 1] = { type = "roamer", index = ro.index, kind = ro.kind }
            break
        end
    end
    return events
end

-- A roamer's fight was won: it leaves the floor for this visit.
function Walk.beat(w, index)
    w.beaten[index] = true
    for i = #w.roamers, 1, -1 do
        if w.roamers[i].index == index then table.remove(w.roamers, i) end
    end
end

-- Back from a fight that did not end the run: a moment of grace, and every chaser goes home.
function Walk.resume(w)
    w.grace = Walk.GRACE
    w.vx, w.vy = 0, 0
    for _, ro in ipairs(w.roamers) do if ro.state == "chase" then ro.state = "return" end end
end

function Walk.clear(w, spotIndex) w.cleared[spotIndex] = true end

-- ---------------------------------------------------------------------------
-- PATHS (2026-12-30, the author: "add pathfinding so it walks around walls"). A click on the field walks
-- the leader to that spot (ui/field_view.lua); this is the route. A* over tiles, eight ways, a diagonal
-- only where both tiles beside it are open (a body cannot squeeze between two corners), each step priced
-- by the ground's speed so the route goes round shallows when it cheaply can. The tile route is then
-- pulled taut: a corner is skipped wherever the body could walk straight past it. A goal on blocked or
-- unreachable ground walks to the nearest tile the search did reach.
-- ---------------------------------------------------------------------------
Walk.PATH_LIMIT = 20000   -- tiles the search may open before it settles for the nearest it reached

-- Can a body of radius r walk the straight segment from (ax, ay) to (bx, by)? Sampled every quarter tile.
local function clearLine(f, ax, ay, bx, by, r)
    local dx, dy = bx - ax, by - ay
    local n = math.max(1, math.ceil(sqrt(dx * dx + dy * dy) * 4))
    for i = 1, n do
        local t = i / n
        if not free(f, ax + dx * t, ay + dy * t, r) then return false end
    end
    return true
end
Walk.clearLine = clearLine

local function stepCost(f, x, y)
    local t = Field.TERRAIN[f.tiles[y][x]]
    return 1 / ((t and t.speed) or 1)
end

-- The route from (fx, fy) to (tx, ty), in tile units, as a list of points to walk through in order, the
-- last being the goal itself (or the centre of the nearest reachable tile). Nil when the leader is not on
-- walkable ground at all.
function Walk.path(f, fx, fy, tx, ty, r)
    r = r or Walk.RADIUS
    local sx, sy, gx, gy = tileOf(fx), tileOf(fy), tileOf(tx), tileOf(ty)
    if not Field.walkable(f, sx, sy) then return nil end
    local W = f.w + 2
    local function key(x, y) return y * W + x end
    local goalOpen = Field.walkable(f, gx, gy)
    -- straight there if nothing is in the way
    if goalOpen and clearLine(f, fx, fy, tx, ty, r) then return { { tx, ty } } end

    local function h(x, y)
        local dx, dy = abs(x - gx), abs(y - gy)
        return max(dx, dy) + 0.4142 * min(dx, dy)
    end
    -- a binary heap of keys ordered by fscore
    local heap, fs, gs, from = {}, {}, {}, {}
    local function push(k)
        heap[#heap + 1] = k
        local i = #heap
        while i > 1 do
            local p = floor(i / 2)
            if fs[heap[p]] <= fs[heap[i]] then break end
            heap[p], heap[i] = heap[i], heap[p]
            i = p
        end
    end
    local function pop()
        local top, n = heap[1], #heap
        heap[1] = heap[n]
        heap[n] = nil
        n = n - 1
        local i = 1
        while true do
            local l, rr, s = i * 2, i * 2 + 1, i
            if l <= n and fs[heap[l]] < fs[heap[s]] then s = l end
            if rr <= n and fs[heap[rr]] < fs[heap[s]] then s = rr end
            if s == i then break end
            heap[s], heap[i] = heap[i], heap[s]
            i = s
        end
        return top
    end
    local start = key(sx, sy)
    gs[start] = 0
    fs[start] = h(sx, sy)
    push(start)
    local closed, opened = {}, 0
    local best, bestH = start, h(sx, sy)
    local found
    while #heap > 0 do
        local k = pop()
        if not closed[k] then
            closed[k] = true
            local x, y = k % W, floor(k / W)
            local hk = h(x, y)
            if hk < bestH then best, bestH = k, hk end
            if x == gx and y == gy then found = k break end
            opened = opened + 1
            if opened > Walk.PATH_LIMIT then break end
            for dy = -1, 1 do
                for dx = -1, 1 do
                    if (dx ~= 0 or dy ~= 0) and Field.walkable(f, x + dx, y + dy)
                        and (dx == 0 or dy == 0 or (Field.walkable(f, x + dx, y) and Field.walkable(f, x, y + dy))) then
                        local nk = key(x + dx, y + dy)
                        if not closed[nk] then
                            local c = stepCost(f, x + dx, y + dy) * ((dx ~= 0 and dy ~= 0) and 1.4142 or 1)
                            local ng = gs[k] + c
                            if not gs[nk] or ng < gs[nk] then
                                gs[nk], from[nk] = ng, k
                                fs[nk] = ng + h(x + dx, y + dy)
                                push(nk)
                            end
                        end
                    end
                end
            end
        end
    end
    local last = found or best
    -- the tile route, start excluded, as tile centres
    local tiles = {}
    local k = last
    while k and k ~= start do
        table.insert(tiles, 1, { k % W + 0.5, floor(k / W) + 0.5 })
        k = from[k]
    end
    if found and goalOpen then
        if #tiles > 0 then tiles[#tiles] = { tx, ty } else tiles[1] = { tx, ty } end
    end
    if #tiles == 0 then return {} end
    -- pull it taut: from where we stand, jump to the farthest point still in a clear straight line
    local out, cx, cy, i = {}, fx, fy, 1
    while i <= #tiles do
        local j = i
        while j < #tiles and clearLine(f, cx, cy, tiles[j + 1][1], tiles[j + 1][2], r) do j = j + 1 end
        out[#out + 1] = tiles[j]
        cx, cy = tiles[j][1], tiles[j][2]
        i = j + 1
    end
    return out
end

return Walk
