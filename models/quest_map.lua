-- A QUEST'S MAP: the Slay the Spire lattice a posting opens (2026-12-17, the quest board's return).
-- Rows of nodes climb to one boss; the company picks one node per row, moving only up along a link.
-- Pure model -- no love.graphics -- so tests/quest_map_spec.lua can hold its promises headless:
--
--   * EVERY NODE REACHES THE BOSS and every node is reachable from row 1. The lattice is built as the
--     union of a few walked PATHS, Spire's own construction, so both fall out of how it is drawn.
--   * NO TWO LINKS CROSS. A step from (r, c) to (r+1, c+1) is refused when (r, c+1) -> (r+1, c) already
--     stands, and the other way round, so the picture never asks the eye to untangle an X.
--   * THE ROW BEFORE THE BOSS IS REST, ROW 4 IS TREASURE (Spire's chest row), ROW 1 IS FIGHTS, and an
--     elite never stands below row 3. AT LEAST ONE PATH CARRIES NO ELITE: the first walked path is kept
--     clean of them, so the hard road is always a choice.
--
-- A node is { id, row, col, kind, links = { ids above } }. Columns are integers 1..width; the screen
-- spreads them. The boss is its own row (rows + 1) with one node every top-row node links to.
--
-- THE LINEAR MAP (QuestMap.linear) is the prologue's: a fixed list of kinds, one node a row, each linked
-- to the next. Same shape, so the screen and the run need no second path for it.

local Combat = require("models.combat")

local QuestMap = {}

QuestMap.ROWS = 7     -- rows of choice, under the boss row (the author's "short", 2026-12-17)
QuestMap.WIDTH = 4    -- columns
QuestMap.PATHS = 4    -- walked paths whose union is the lattice
QuestMap.ELITE_FROM = 3
QuestMap.TREASURE_ROW = 4

-- What the rows between the fixed ones are dealt from, by weight. Fights carry the map; the rest is
-- texture (approved M2).
QuestMap.WEIGHTS = { fight = 50, event = 22, elite = 14, merchant = 8, rest = 6 }

-- Every kind a node can be, in the order the screen's legend reads them.
QuestMap.KINDS = { "fight", "elite", "event", "merchant", "treasure", "rest", "boss" }

local function nodeId(row, col) return row .. ":" .. col end

local function weighted(rng, weights, banned)
    local total, list = 0, {}
    for _, k in ipairs({ "fight", "event", "elite", "merchant", "rest" }) do
        local w = weights[k] or 0
        if banned and banned[k] then w = 0 end
        if w > 0 then
            list[#list + 1] = { k = k, w = w }
            total = total + w
        end
    end
    local roll = rng(total)
    for _, e in ipairs(list) do
        roll = roll - e.w
        if roll <= 0 then return e.k end
    end
    return "fight"
end

-- Would a link (r, c) -> (r+1, c2) cross one already standing?
local function crosses(links, r, c, c2)
    if c2 == c then return false end
    -- The mirror edge: (r, c2) -> (r+1, c).
    local mirror = links[nodeId(r, c2)]
    return mirror ~= nil and mirror[nodeId(r + 1, c)] == true
end

-- Build a lattice off `seed`. opts: rows, width, paths, weights (all optional).
function QuestMap.generate(seed, opts)
    opts = opts or {}
    local rows = opts.rows or QuestMap.ROWS
    local width = opts.width or QuestMap.WIDTH
    local paths = opts.paths or QuestMap.PATHS
    local rng = Combat.newRandom(((seed or 1) % 2147483) * 31 + 17)

    local present = {}      -- id -> true
    local links = {}        -- id -> { [id above] = true }
    local clean = {}        -- ids on the first path: never an elite
    local starts = {}

    for p = 1, paths do
        -- Spread the first two starts apart so row 1 always offers a real choice.
        local c
        if p == 1 then
            c = rng(width)
        elseif p == 2 then
            repeat c = rng(width) until c ~= starts[1] or width == 1
        else
            c = rng(width)
        end
        starts[p] = c
        for r = 1, rows do
            local id = nodeId(r, c)
            present[id] = true
            if p == 1 then clean[id] = true end
            if r < rows then
                -- Up-left, straight, up-right, clamped, and never across a standing link.
                local options = {}
                for d = -1, 1 do
                    local c2 = c + d
                    if c2 >= 1 and c2 <= width and not crosses(links, r, c, c2) then
                        options[#options + 1] = c2
                    end
                end
                local c2 = options[rng(#options)] -- straight up never crosses, so never empty
                links[id] = links[id] or {}
                links[id][nodeId(r + 1, c2)] = true
                c = c2
            end
        end
    end

    local map = { rows = {}, nodes = {}, width = width, rowCount = rows, seed = seed }
    local bossRow = rows + 1
    local boss = { id = "boss", row = bossRow, col = (width + 1) / 2, kind = "boss", links = {} }

    for r = 1, rows do
        local row = {}
        for c = 1, width do
            local id = nodeId(r, c)
            if present[id] then
                local up = {}
                if r == rows then
                    up[1] = boss.id
                else
                    for c2 = 1, width do
                        local to = nodeId(r + 1, c2)
                        if links[id] and links[id][to] then up[#up + 1] = to end
                    end
                end
                local node = { id = id, row = r, col = c, links = up, clean = clean[id] or nil }
                row[#row + 1] = node
                map.nodes[id] = node
            end
        end
        map.rows[r] = row
    end
    map.rows[bossRow] = { boss }
    map.nodes[boss.id] = boss
    map.boss = boss

    QuestMap.assignKinds(map, rng, opts.weights)
    return map
end

-- Deal every node its kind. Fixed rows first, then the weighted rest, with two local rules Spire keeps:
-- no rest or merchant twice in a row along a link, and no elite on the clean path or below ELITE_FROM.
function QuestMap.assignKinds(map, rng, weights)
    weights = weights or QuestMap.WEIGHTS
    local rows = map.rowCount
    local below = {} -- id -> list of nodes linking up into it
    for _, node in pairs(map.nodes) do
        for _, up in ipairs(node.links) do
            below[up] = below[up] or {}
            table.insert(below[up], node)
        end
    end
    for r = 1, rows do
        for _, node in ipairs(map.rows[r]) do
            if r == 1 then
                node.kind = "fight"
            elseif r == rows then
                node.kind = "rest"
            elseif r == QuestMap.TREASURE_ROW and rows >= QuestMap.TREASURE_ROW + 2 then
                node.kind = "treasure"
            else
                local banned = {}
                if r < QuestMap.ELITE_FROM or node.clean then banned.elite = true end
                -- A rest straight under the rest row would be two in a row on every path through it.
                if r == rows - 1 then banned.rest = true end
                for _, from in ipairs(below[node.id] or {}) do
                    if from.kind == "rest" or from.kind == "merchant" then banned[from.kind] = true end
                end
                node.kind = weighted(rng, weights, banned)
            end
        end
    end
end

-- A straight line: one node per row, in the order `kinds` names, the last being the boss.
function QuestMap.linear(kinds)
    local map = { rows = {}, nodes = {}, width = 1, linear = true }
    local n = #kinds
    for r = 1, n do
        local isBoss = (r == n)
        local node = {
            id = isBoss and "boss" or nodeId(r, 1), row = r, col = 1, kind = kinds[r], links = {},
        }
        map.rows[r] = { node }
        map.nodes[node.id] = node
        if isBoss then map.boss = node end
    end
    for r = 1, n - 1 do
        map.rows[r][1].links[1] = map.rows[r + 1][1].id
    end
    map.rowCount = n - 1
    return map
end

-- The nodes the company may step onto: row 1 before it has moved, the links above where it stands after.
function QuestMap.choices(map, at)
    local out = {}
    if not at then
        for _, node in ipairs(map.rows[1] or {}) do out[#out + 1] = node end
        return out
    end
    local here = map.nodes[at]
    for _, id in ipairs((here and here.links) or {}) do
        out[#out + 1] = map.nodes[id]
    end
    return out
end

-- A save carries the map as plain data; this is that data, and fromData puts the cross-links back.
function QuestMap.toData(map)
    local nodes = {}
    for id, node in pairs(map.nodes) do
        local links = {}
        for i, l in ipairs(node.links) do links[i] = l end
        nodes[#nodes + 1] = { id = id, row = node.row, col = node.col, kind = node.kind, links = links,
            clean = node.clean, enc = node.enc, loot = node.loot, stock = node.stock, event = node.event, as = node.as }
    end
    table.sort(nodes, function(a, b) return a.id < b.id end)
    return { nodes = nodes, width = map.width, rowCount = map.rowCount, seed = map.seed, linear = map.linear }
end

function QuestMap.fromData(data)
    if type(data) ~= "table" or type(data.nodes) ~= "table" then return nil end
    local map = { rows = {}, nodes = {}, width = data.width, rowCount = data.rowCount, seed = data.seed,
        linear = data.linear }
    for _, n in ipairs(data.nodes) do
        local node = { id = n.id, row = n.row, col = n.col, kind = n.kind, links = n.links or {},
            clean = n.clean, enc = n.enc, loot = n.loot, stock = n.stock, event = n.event, as = n.as }
        map.nodes[node.id] = node
        map.rows[node.row] = map.rows[node.row] or {}
        table.insert(map.rows[node.row], node)
        if node.kind == "boss" then map.boss = node end
    end
    for _, row in pairs(map.rows) do
        table.sort(row, function(a, b) return a.col < b.col end)
    end
    return map
end

return QuestMap
