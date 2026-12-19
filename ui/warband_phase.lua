-- THE WARBAND'S BUY PHASE: the battle screen's deployment beat with a shop on the board. It stands
-- in for ui/deploy_phase.lua (states/battle.lua's `deployPhase` opt) and answers the same calls -- draw,
-- the input callbacks, cursorKind, deployedChars, refreshPlacements -- and commits through the same
-- onCommit, so the fight that follows is the ordinary fight. models/warband.lua holds the rules.
--
-- WHAT IS WHERE (1280x720, the desktop layout):
--   the board      the near half is the deploy zone, lit as the ordinary phase lights it; a hero stands
--                  on any free tile of it. The far half answers nothing as ground -- the shop sits on it.
--   the shop       a panel over the far half, in the vendors' tile language (ui/pool_grid.lua): two
--                  heroes, five items, Reroll, and Hide, which folds the panel to its header so the enemy
--                  line can be read. Drag a hero onto the board or the bench to buy it; an item onto a
--                  hero, into the open hero's grid, or into the tray. ANYTHING OWNED DROPPED BACK ON THE
--                  FAR HALF IS SOLD.
--   left column    the run's state (floor, gold, lives), Ready / Auto / Quit, the BENCH and the item
--                  TRAY (loose finds and anything unequipped).
--   right column   the open hero: its rank and level, its stats, its 3x3 grid (drag items in, out and
--                  around), and the crossings its class makes.
--
-- COMBINING IS A DROP. A hero dropped on a copy of itself ranks the copy up; dropped on a hero of
-- another root class it makes their crossing (Warband.combineKind). A shop hero dropped on an owned one
-- buys and combines in one motion. Anything else dropped on a hero swaps the two.
--
-- THREE INPUTS. Mouse: drag, or click a shop card to buy it (a hero to the bench, an item to the open
-- hero or the tray), right-click anything owned to sell it. Keyboard / pad: arrows walk one focus ring
-- over every target on the screen; confirm lifts what is focused and confirm again sets it down where
-- the ring is; X / Delete (pad Y) sells; Escape (pad B) puts it back.

local Scale = require("scale")
local Theme = require("ui.theme")
local InputMode = require("input_mode")
local Character = require("models.character")
local Item = require("models.item")
local Combat = require("models.combat")
local DraftRun = require("models.draft_run")
local Warband = require("models.warband")
local Breach = require("models.breach")
local InventoryGrid = require("ui.inventory_grid")
local ItemTooltip = require("ui.item_tooltip")
local PoolGrid = require("ui.pool_grid")

local Phase = {}
Phase.__index = Phase

local W, H = Scale.WIDTH, Scale.HEIGHT
local DRAG_THRESHOLD = 5

-- Layout ---------------------------------------------------------------------------------------------

local COL_X, COL_W = 16, 288
local READY = { x = COL_X, y = 104, w = COL_W, h = 44 }
local AUTO = { x = COL_X, y = 156, w = 140, h = 34 }
local QUIT = { x = COL_X + 148, y = 156, w = 140, h = 34 }
local BENCH_Y, BENCH_CELL, BENCH_GAP, BENCH_COLS = 222, 64, 8, 4
local TRAY_Y, TRAY_CELL, TRAY_GAP, TRAY_COLS = 392, 52, 6, 5
local NOTE_Y = 512
local RIGHT_X, RIGHT_W = 848, 416
local GRID_SLOT, GRID_GAP = 84, 10
local GRID_X = RIGHT_X + (RIGHT_W - (3 * GRID_SLOT + 2 * GRID_GAP)) / 2
local GRID_Y = 214
local TILE = 72           -- a shop tile: the vendors' cell, at a size that keeps the name band
local SHOP_HEAD = 34      -- the shop's header strip (title, Hide, Reroll), all that shows while hidden
local GOLD = { 0.90, 0.78, 0.40 }
local SELL = { 0.86, 0.42, 0.36 }
local GOOD = { 0.52, 0.80, 0.50 }
local ICE = { 0.55, 0.80, 0.95 }   -- a frozen shop card
local function benchRect(slot)
    local c, r = (slot - 1) % BENCH_COLS, math.floor((slot - 1) / BENCH_COLS)
    return { x = COL_X + 4 + c * (BENCH_CELL + BENCH_GAP), y = BENCH_Y + r * (BENCH_CELL + BENCH_GAP),
        w = BENCH_CELL, h = BENCH_CELL }
end
local function trayRect(i)
    local c, r = (i - 1) % TRAY_COLS, math.floor((i - 1) / TRAY_COLS)
    return { x = COL_X + 4 + c * (TRAY_CELL + TRAY_GAP), y = TRAY_Y + r * (TRAY_CELL + TRAY_GAP),
        w = TRAY_CELL, h = TRAY_CELL }
end

local function inside(r, x, y)
    return r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h
end

local function plate(r, fill, line, lw, alpha)
    Theme.set(fill or Theme.panel2, alpha)
    love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
    love.graphics.setLineWidth(lw or 1)
    Theme.set(line or Theme.frame, alpha)
    love.graphics.rectangle("line", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
    love.graphics.setLineWidth(1)
end

-- Construction ---------------------------------------------------------------------------------------

-- What states/battle.lua's `deployPhase` opt wants: a constructor over the battle's phase opts.
-- `hooks.onQuit` leaves the run.
function Phase.factory(run, hooks)
    return function(opts) return Phase.new(opts, run, hooks) end
end

function Phase.new(opts, run, hooks)
    opts = opts or {}
    local self = setmetatable({}, Phase)
    self.combat, self.map, self.arena = opts.combat, opts.map, opts.arena
    self.roster = opts.roster or {}
    self.onCommit = opts.onCommit
    self.gutter = opts.gutter or { x = 0, y = 0, w = 0, h = 0 }
    self.allowAuto = opts.allowAuto ~= false
    self.autoBattle = self.allowAuto and opts.autoBattle and true or false
    self.autoSpeed = opts.autoSpeed or 1
    self.run = run
    self.hooks = hooks or {}
    self.units = {}       -- hero -> its (unopened) combat unit while it stands on the board
    self.drag = nil       -- the mouse's carry: { payload, px, py, moved }
    self.held = nil       -- the keyboard/pad's carry: a payload
    self.focus = 1        -- index into self:targets() for keyboard/pad
    self.mx, self.my = 0, 0
    self.message = nil
    self.quitArmed = false

    self.fonts = {
        title = Theme.display(16), head = Theme.display(20), card = Theme.display(15),
        body = Theme.body(14), small = Theme.body(12), big = Theme.display(26),
    }
    self.grid = InventoryGrid.new({ x = GRID_X, y = GRID_Y, slot = GRID_SLOT, gap = GRID_GAP })
    -- The right column starts where the BOARD ends, read off the board itself rather than assumed: the
    -- board is centred between the battle's two columns, not flush against the left one.
    local bx, _, bw = self.map:boardRect()
    if bx then
        self.rx = bx + bw + 16
        self.rw = W - self.rx - 16
    else
        self.rx, self.rw = RIGHT_X, RIGHT_W
    end
    self.grid.x = self.rx + (self.rw - self.grid.gridW) / 2
    -- The shop's tiles are the vendors' cells: one pool per row, filled from the shop each frame and
    -- drawn a cell at a place of our choosing (the pool's own scrolling well is not used).
    local purse = function() return run.gold end
    self.heroPool = PoolGrid.new({ cell = TILE, arrows = false, purse = purse })
    self.itemPool = PoolGrid.new({ cell = TILE, arrows = false, purse = purse })
    self.shopHidden = false

    Warband.readyHeroes(run)
    self:buildZone()
    self:standLine()
    local first = run.board[1] and run.board[1].char or Warband.heroes(run)[1]
    self.selected = first
    self.news = run.news
    run.news = nil
    return self
end

-- THE NEAR HALF IS THE ZONE. Rows below the board's middle (the arena's party edge is the bottom), free
-- and standable. Any enemy the generator scattered into it is walked back onto the far half first, so
-- the line that says "yours" and "theirs" is the middle of the board and nothing else.
function Phase:isNear(y)
    return y > (self.arena.rows or 8) / 2
end

function Phase:buildZone()
    local rows, cols = self.arena.rows or 8, self.arena.cols or 8
    local function free(x, y)
        local row = self.arena.tiles and self.arena.tiles[y]
        local t = row and row[x]
        return t and t.walkable and not Combat.unitAt(self.combat, x, y)
            and not Combat.objectBlocksAt(self.combat, x, y)
    end
    for _, u in ipairs(self.combat.units) do
        if u.side ~= "party" and self:isNear(u.y) and (u.w or 1) == 1 and (u.h or 1) == 1 then
            local moved = false
            for y = math.floor(rows / 2), 1, -1 do
                for dx = 0, cols do
                    for _, x in ipairs({ u.x - dx, u.x + dx }) do
                        if not moved and x >= 1 and x <= cols and free(x, y) then
                            u.x, u.y, moved = x, y, true
                        end
                    end
                end
            end
        end
    end
    local zone = self.combat.deployZone or {}
    for i = #zone, 1, -1 do zone[i] = nil end
    for y = 1, rows do
        for x = 1, cols do
            if self:isNear(y) and free(x, y) then zone[#zone + 1] = { x = x, y = y } end
        end
    end
    self.combat.deployZone = zone
    self.map:setOverlays({ deployZone = zone })
end

function Phase:inZone(x, y)
    return Combat.inDeployZone(self.combat, x, y)
end

-- THE SHOP'S PLACE IS THE FAR HALF, read off the board's own cells so a rotated board still puts it over
-- the enemy's ground. Returns the panel rect (also the sell zone) and every rect inside it.
function Phase:shopLayout()
    local map, rows, cols = self.map, self.arena.rows or 8, self.arena.cols or 8
    local s = map.size
    local x0, y0, x1, y1
    for y = 1, rows do
        for x = 1, cols do
            if not self:isNear(y) then
                local px, py = map:cellToPixel(x, y)
                x0, y0 = math.min(x0 or px, px), math.min(y0 or py, py)
                x1, y1 = math.max(x1 or px + s, px + s), math.max(y1 or py + s, py + s)
            end
        end
    end
    x0, y0, x1, y1 = x0 or 368, y0 or 88, x1 or 880, y1 or 344
    local P = { x = x0 + 6, y = y0 + 6, w = x1 - x0 - 12, h = y1 - y0 - 12 }
    local L = { panel = P, zone = { x = x0, y = y0, w = x1 - x0, h = y1 - y0 } }
    L.reroll = { x = P.x + P.w - 108, y = P.y + 4, w = 102, h = SHOP_HEAD - 8 }
    L.hide = { x = L.reroll.x - 108, y = P.y + 4, w = 102, h = SHOP_HEAD - 8 }
    L.breach = { x = L.hide.x - 108, y = P.y + 4, w = 102, h = SHOP_HEAD - 8 } -- DEBUG toggle
    if self.shopHidden then
        L.panel = { x = P.x, y = P.y, w = P.w, h = SHOP_HEAD }
        return L
    end
    -- Two rows under the header, each a label and a line of tiles. A hero's tile carries its name and
    -- what it would combine into UNDER it (four across leave no room beside it; its class and stats
    -- are the right column's, which shows the hovered card); the items' tiles spread across the width.
    local inner = P.w - 20
    local heroY = P.y + SHOP_HEAD + 18
    local itemY = heroY + TILE + 38
    L.heroLabelY, L.itemLabelY = heroY - 16, itemY - 15
    L.heroes, L.items = {}, {}
    local slot = inner / Warband.HERO_SLOTS
    L.heroSlotW = slot - 6
    for i = 1, Warband.HERO_SLOTS do
        local cx = P.x + 10 + (i - 0.5) * slot
        L.heroes[i] = { x = math.floor(cx - TILE / 2), y = heroY, w = TILE, h = TILE }
    end
    local n = Warband.ITEM_SLOTS
    local gap = n > 1 and (inner - n * TILE) / (n - 1) or 0
    for i = 1, n do
        L.items[i] = { x = P.x + 10 + (i - 1) * (TILE + gap), y = itemY, w = TILE, h = TILE }
    end
    return L
end

-- Stand the heroes where they stood last fight; a tile that is gone (a wall, an enemy) sends its hero
-- to the first free tile, and a board with no tile left sends it to the bench.
function Phase:standLine()
    local entries = self.run.board
    self.run.board = {}
    for _, p in ipairs(entries) do
        if not self:placeOnBoard(p.char, p.x, p.y) then
            local landed = false
            for _, t in ipairs(Combat.reinforceTiles(self.combat)) do
                if self:placeOnBoard(p.char, t.x, t.y) then landed = true break end
            end
            if not landed then
                local slot = Warband.firstFreeBench(self.run)
                if slot then self.run.bench[slot] = p.char
                else Warband.sellHero(self.run, p.char) end
            end
        end
    end
end

-- Placement --------------------------------------------------------------------------------------------

function Phase:heroAt(x, y)
    for _, p in ipairs(self.run.board) do
        if p.x == x and p.y == y then return p.char end
    end
    return nil
end

function Phase:placeOnBoard(char, x, y)
    if not self:inZone(x, y) or self:heroAt(x, y) then return false end
    local unit = Combat.deployUnit(self.combat, char, x, y)
    if not unit then return false end
    self.units[char] = unit
    self.run.board[#self.run.board + 1] = { char = char, x = x, y = y }
    return true
end

-- Take a hero off wherever it stands (board or bench). Returns where it was, for a swap to fill.
function Phase:remove(char)
    local p = Warband.boardEntryOf(self.run, char)
    if p then
        local where = { kind = "tile", x = p.x, y = p.y }
        if self.units[char] then Combat.undeployUnit(self.combat, self.units[char]) end
        self.units[char] = nil
        Warband.unseat(self.run, char)
        return where
    end
    local slot = Warband.benchSlotOf(self.run, char)
    if slot then
        self.run.bench[slot] = nil
        return { kind = "bench", slot = slot }
    end
    return nil
end

-- Put a hero at `where` ({ kind = "tile" | "bench" }). Returns true when it landed.
function Phase:seat(char, where)
    if not where then return false end
    if where.kind == "tile" then return self:placeOnBoard(char, where.x, where.y) end
    if where.kind == "bench" and not self.run.bench[where.slot] then
        self.run.bench[where.slot] = char
        return true
    end
    return false
end

-- A hero whose stats moved (a rank, a piece of gear) is stood up again on its own tile, so the unit on
-- the board is the body as it is now.
function Phase:refresh(char)
    local p = char and Warband.boardEntryOf(self.run, char)
    if not p then return end
    if self.units[char] then Combat.undeployUnit(self.combat, self.units[char]) end
    self.units[char] = Combat.deployUnit(self.combat, char, p.x, p.y)
end

-- A combine replaced `old` with `new` on the same board entry: swap the units over.
function Phase:replaceUnit(old, new)
    local p = Warband.boardEntryOf(self.run, new)
    if self.units[old] then Combat.undeployUnit(self.combat, self.units[old]) end
    self.units[old] = nil
    if p then self.units[new] = Combat.deployUnit(self.combat, new, p.x, p.y) end
end

function Phase:refreshPlacements()
    for _, p in ipairs(self.run.board) do self:refresh(p.char) end
    self.held, self.drag = nil, nil
end

function Phase:deployedChars()
    local out = {}
    for _, p in ipairs(self.run.board) do out[#out + 1] = p.char end
    return out
end

-- The bell ----------------------------------------------------------------------------------------------

function Phase:begin()
    if #self.run.board == 0 then
        self.message = "Put at least one hero on the board."
        return false
    end
    -- Every unit stood up fresh from its body as it is now, and the roster the battle benches from set
    -- to exactly the heroes standing -- nobody else is in this fight.
    self:refreshPlacements()
    for i = #self.roster, 1, -1 do self.roster[i] = nil end
    local placed, best = {}, nil
    for _, p in ipairs(self.run.board) do
        self.roster[#self.roster + 1] = p.char
        placed[#placed + 1] = { char = p.char, unit = self.units[p.char], x = p.x, y = p.y }
        if not best or p.y < best then best = p.y end
    end
    local front = {}
    for _, p in ipairs(self.run.board) do
        if p.y == best then front[#front + 1] = p.char end
    end
    if self.onCommit then
        self.onCommit(self:deployedChars(), front, placed, self.autoBattle, self.autoSpeed)
    end
    return true
end

-- Drops ---------------------------------------------------------------------------------------------------

local function nameOf(char) return (char and char.name) or "That hero" end

-- How a hero card describes what dropping `source` on `target` would do, or nil; the second return is
-- true when it is a crossing the two have not grown into yet.
function Phase:combineNote(source, target)
    local kind, exemplar = Warband.combineKind(source.id, target)
    if kind == "merge" then return "Rank " .. ((target.rank or 1) + 1) end
    if kind == "cross" then
        local _, needA, needB = Warband.crossLevels(source.id, target)
        local name = Warband.className(exemplar)
        -- A crossing the two are not grown enough for says the level it waits on, as a refusal.
        if Warband.crossShortfall(source, target) then
            return ("%s at level %d"):format(name, math.max(needA, needB)), true
        end
        return "Makes " .. name, false
    end
    return nil
end

-- The hero standing on a target (a board tile or a bench slot), if any.
function Phase:occupantOf(t)
    if not t then return nil end
    if t.kind == "tile" then return self:heroAt(t.x, t.y) end
    if t.kind == "bench" then return self.run.bench[t.slot] end
    return nil
end

local function isSell(t)
    return t and (t.kind == "sell" or t.kind == "shopHero" or t.kind == "shopItem" or t.kind == "reroll"
        or t.kind == "hide")
end

function Phase:dropHero(pl, t)
    local run, char = self.run, pl.char
    if isSell(t) then
        if pl.from == "shop" then return end
        self:remove(char)
        local value = Warband.sellHero(run, char)
        self.message = ("Sold %s for %dg."):format(nameOf(char), value)
        if self.selected == char then self.selected = Warband.heroes(run)[1] end
        return
    end
    if not (t and (t.kind == "tile" or t.kind == "bench")) then
        if t then self.message = "Heroes go on your half of the board or on the bench." end
        return
    end
    if t.kind == "tile" and not self:inZone(t.x, t.y) then
        self.message = "Heroes stand on your half of the board."
        return
    end
    local occupant = self:occupantOf(t)
    if occupant == char then return end

    -- Onto a hero: combine where the two combine.
    if occupant and Warband.combineKind(char.id, occupant) then
        local short = Warband.crossShortfall(char, occupant)
        if short then self.message = short return end
        if pl.from == "shop" then
            local bought, why = Warband.buyHero(run, pl.index)
            if not bought then self.message = why return end
            char = bought
        else
            self:remove(char)
        end
        local result = Warband.combine(run, char, occupant)
        if result.kind == "cross" then self:replaceUnit(occupant, result.char) else self:refresh(result.char) end
        self.selected = result.char
        self.message = result.kind == "merge"
            and ("%s ranks up to %d."):format(nameOf(result.char), result.toRank)
            or ("They combine into a %s."):format(Warband.className(result.char.id))
        return
    end

    -- Onto an empty seat: buy or move.
    if not occupant then
        local fromBoard = Warband.boardEntryOf(run, char) ~= nil
        if t.kind == "tile" and not fromBoard and #run.board >= Warband.boardCap(run) then
            self.message = ("Only %d heroes take the field on this floor."):format(Warband.boardCap(run))
            return
        end
        if pl.from == "shop" then
            local bought, why = Warband.buyHero(run, pl.index)
            if not bought then self.message = why return end
            char = bought
        else
            local back = self:remove(char)
            if not self:seat(char, t) then self:seat(char, back) self.message = "There is no room there." return end
            self.selected = char
            self.message = nil
            return
        end
        if not self:seat(char, t) then
            local slot = Warband.firstFreeBench(run)
            if slot then run.bench[slot] = char end
        end
        self.selected = char
        self.message = nil
        return
    end

    -- Onto a hero it does not combine with: trade places (an owned hero only).
    if pl.from == "shop" then
        self.message = (nameOf(occupant) .. " and " .. nameOf(char) .. " do not combine.")
        return
    end
    local back = self:remove(char)
    local there = self:remove(occupant)
    local ok = self:seat(char, there)
    local ok2 = self:seat(occupant, back)
    if not (ok and ok2) then
        -- Undo: put both back exactly where they were.
        if ok then self:remove(char) end
        if ok2 then self:remove(occupant) end
        self:seat(char, back)
        self:seat(occupant, there)
        self.message = "There is no room there."
        return
    end
    self.selected = char
    self.message = nil
end

-- May `char` take `item` without anything leaving its grid?
local function canTake(char, item)
    if not Character.canCarry(char, item) then return false end
    for c = 1, Character.MAX_INVENTORY do
        local held = char.inventory[c]
        if not held or (DraftRun.canMergeItems(held, item) and not Item.isStackable(held)) then return true end
    end
    return false
end

-- Lift `pl`'s item off wherever it is (buying it from the shop). Returns the item, or nil + why.
function Phase:takeItem(pl)
    if pl.from == "shop" then return Warband.buyItem(self.run, pl.index) end
    if pl.from == "tray" then Warband.fromTray(self.run, pl.item) return pl.item end
    if pl.from == "inv" then pl.owner.inventory[pl.cell] = nil return pl.item end
    return nil, "Nothing to take."
end

function Phase:dropItem(pl, t)
    local run, item = self.run, pl.item
    if isSell(t) then
        if pl.from == "shop" then return end
        self:takeItem(pl)
        local value = Warband.sellItem(run, item)
        if pl.owner then self:refresh(pl.owner) end
        self.message = ("Sold %s for %dg."):format(item.name or "it", value)
        return
    end
    if not t then return end
    local price = pl.from == "shop" and (run.shop.items[pl.index] or {}).price or 0
    if pl.from == "shop" and run.gold < price then self.message = "Not enough gold." return end

    if t.kind == "tray" then
        if pl.from == "tray" then return end
        if Warband.trayFull(run) then self.message = "The tray is full." return end
        self:takeItem(pl)
        Warband.toTray(run, item)
        if pl.owner then self:refresh(pl.owner) end
        return
    end

    if t.kind == "cell" then
        local hero = t.char
        local there = hero.inventory[t.cell]
        if there == item then return end
        if not Character.canCarry(hero, item) then self.message = (item.name or "That") .. " cannot go on " .. nameOf(hero) .. "." return end
        if there and DraftRun.canMergeItems(there, item) and not Item.isStackable(there) then
            self:takeItem(pl)
            hero.inventory[t.cell] = DraftRun.mergeItems(there, item)
            self.message = (item.name or "It") .. " combines a level up."
        elseif there then
            -- A trade: what is in the cell goes where the dropped piece came from.
            if pl.from == "inv" then
                if not Character.canCarry(pl.owner, there) then self.message = "That trade does not fit." return end
                self:takeItem(pl)
                pl.owner.inventory[pl.cell] = there
                hero.inventory[t.cell] = item
            else
                if pl.from == "shop" and Warband.trayFull(run) then self.message = "The tray is full." return end
                self:takeItem(pl)
                hero.inventory[t.cell] = item
                Warband.toTray(run, there)
            end
        else
            self:takeItem(pl)
            hero.inventory[t.cell] = item
        end
        self:refresh(hero)
        if pl.owner and pl.owner ~= hero then self:refresh(pl.owner) end
        return
    end

    local hero = self:occupantOf(t) or (t.kind == "heroCard" and t.char)
    if hero then
        if pl.from == "inv" and pl.owner == hero then return end
        if not canTake(hero, item) then self.message = nameOf(hero) .. " has no room for that." return end
        self:takeItem(pl)
        Warband.equip(hero, item)
        self:refresh(hero)
        if pl.owner then self:refresh(pl.owner) end
        self.selected = hero
        self.message = nil
    end
end

function Phase:drop(pl, t)
    if not pl then return end
    if pl.kind == "hero" then self:dropHero(pl, t) else self:dropItem(pl, t) end
end

-- A click on a shop card: buy it to the obvious place.
function Phase:quickBuy(t)
    local run = self.run
    if t.kind == "shopHero" then
        local entry = run.shop.heroes[t.index]
        if not entry then return end
        -- A copy of an owned hero ranks it up; otherwise the bench.
        for _, h in ipairs(Warband.heroes(run)) do
            if Warband.combineKind(entry.id, h) == "merge" then
                local where = Warband.boardEntryOf(run, h)
                local slot = Warband.benchSlotOf(run, h)
                return self:dropHero({ kind = "hero", char = entry.char, from = "shop", index = t.index },
                    where and { kind = "tile", x = where.x, y = where.y } or { kind = "bench", slot = slot })
            end
        end
        local slot = Warband.firstFreeBench(run)
        if not slot then self.message = "The bench is full." return end
        return self:dropHero({ kind = "hero", char = entry.char, from = "shop", index = t.index },
            { kind = "bench", slot = slot })
    elseif t.kind == "shopItem" then
        local entry = run.shop.items[t.index]
        if not entry then return end
        local pl = { kind = "item", item = entry.item, from = "shop", index = t.index }
        if self:owns(self.selected) and canTake(self.selected, entry.item) then
            return self:dropItem(pl, { kind = "heroCard", char = self.selected })
        end
        return self:dropItem(pl, { kind = "tray" })
    end
end

-- Targets ---------------------------------------------------------------------------------------------

-- The hero the right column shows: the one under the pointer, else the one selected. While something
-- is being carried it holds still on the selection, so the grid being dropped into does not change
-- under the pointer.
function Phase:shown()
    if not (self.drag and self.drag.moved) and not self.held then
        local t = self.hover
        if t and t.char then return t.char end
        if t and t.kind == "shopHero" then
            local e = self.run.shop.heroes[t.index]
            if e then return e.char end
        end
    end
    return self.selected
end

function Phase:owns(char)
    if not char then return false end
    return Warband.boardEntryOf(self.run, char) ~= nil or Warband.benchSlotOf(self.run, char) ~= nil
end

-- Every target on screen, in reading order: one list for pointer hit-testing and the keyboard ring.
-- A target carrying `payload` can be lifted.
-- The small freeze toggle in a shop card's corner. It is a POINTER target only (`targets(true)`): the
-- keyboard ring and the pad freeze the focused card with the sell key instead, which on a shop card
-- has nothing to sell.
local FREEZE = 20
local function freezeRect(r) return { x = r.x + 3, y = r.y + 3, w = FREEZE, h = FREEZE } end

function Phase:targets(pointer)
    local run, list = self.run, {}
    list[#list + 1] = { kind = "ready", rect = READY }
    if self.allowAuto then list[#list + 1] = { kind = "auto", rect = AUTO } end
    list[#list + 1] = { kind = "quit", rect = QUIT }
    for slot = 1, Warband.BENCH_MAX do
        local char = run.bench[slot]
        list[#list + 1] = { kind = "bench", slot = slot, rect = benchRect(slot), char = char,
            payload = char and { kind = "hero", char = char, from = "bench" } }
    end
    for i = 1, Warband.TRAY_MAX do
        local item = run.tray[i]
        list[#list + 1] = { kind = "tray", index = i, rect = trayRect(i), item = item,
            payload = item and { kind = "item", item = item, from = "tray" } }
    end
    local rows, cols = self.arena.rows or 8, self.arena.cols or 8
    for y = 1, rows do
        for x = 1, cols do
            if self:isNear(y) then
                local px, py = self.map:cellToPixel(x, y)
                local char = self:heroAt(x, y)
                list[#list + 1] = { kind = "tile", x = x, y = y, char = char,
                    rect = { x = px, y = py, w = self.map.size, h = self.map.size },
                    payload = char and { kind = "hero", char = char, from = "board" } }
            end
        end
    end
    local open = self.selected
    if open and self:owns(open) then
        for cell = 1, Character.MAX_INVENTORY do
            local sx, sy, sw, sh = self.grid:slotRect(cell)
            local item = open.inventory[cell]
            list[#list + 1] = { kind = "cell", cell = cell, char = open, item = item,
                rect = { x = sx, y = sy, w = sw, h = sh },
                payload = item and { kind = "item", item = item, from = "inv", owner = open, cell = cell } }
        end
    end
    local L = self:shopLayout()
    list[#list + 1] = { kind = "breach", rect = L.breach }
    list[#list + 1] = { kind = "hide", rect = L.hide }
    list[#list + 1] = { kind = "reroll", rect = L.reroll }
    if not self.shopHidden then
        for i = 1, Warband.HERO_SLOTS do
            local e = run.shop and run.shop.heroes[i]
            if pointer and e then
                list[#list + 1] = { kind = "freeze", shelf = "hero", index = i, rect = freezeRect(L.heroes[i]) }
            end
            list[#list + 1] = { kind = "shopHero", index = i, rect = L.heroes[i], entry = e or nil,
                payload = e and { kind = "hero", char = e.char, from = "shop", index = i } }
        end
        for i = 1, Warband.ITEM_SLOTS do
            local e = run.shop and run.shop.items[i]
            if pointer and e then
                list[#list + 1] = { kind = "freeze", shelf = "item", index = i, rect = freezeRect(L.items[i]) }
            end
            list[#list + 1] = { kind = "shopItem", index = i, rect = L.items[i], item = e and e.item,
                entry = e or nil, payload = e and { kind = "item", item = e.item, from = "shop", index = i } }
        end
    end
    return list
end

function Phase:targetAt(x, y)
    for _, t in ipairs(self:targets(true)) do
        if inside(t.rect, x, y) then return t end
    end
    -- The whole far half takes a sale, the shop folded or not: it is nobody's ground this phase.
    local zone = self:shopLayout().zone
    if inside(zone, x, y) then return { kind = "sell", rect = zone } end
    return nil
end

function Phase:focused()
    if InputMode.isMouse() then return nil end
    local list = self:targets()
    self.focus = math.max(1, math.min(self.focus, #list))
    return list[self.focus]
end

-- Actions ---------------------------------------------------------------------------------------------

function Phase:press(t)
    if not t then return end
    if t.kind == "ready" then self:begin()
    elseif t.kind == "auto" then self.autoBattle = not self.autoBattle
    elseif t.kind == "hide" then self.shopHidden = not self.shopHidden
    elseif t.kind == "breach" then
        -- DEBUG: the lethal-board playtest (models/breach.lua). Read at the bell, so it takes this fight.
        self.message = Breach.toggle()
            and "Breach on: from this fight, ordinary foes fall in 1-2 hits, heroes in about 3."
            or "Breach off: from this fight, every body has its full health."
    elseif t.kind == "freeze" then self:freeze(t.shelf, t.index)
    elseif t.kind == "reroll" then
        local ok, why = Warband.reroll(self.run)
        self.message = (not ok) and why or nil
    elseif t.kind == "quit" then
        if self.quitArmed then
            if self.hooks.onQuit then self.hooks.onQuit() end
        else
            self.quitArmed = true
            self.message = "Press Quit Run again to give up this run."
            return
        end
    end
    self.quitArmed = false
end

-- Freeze or thaw a shop card: it stays through rerolls and the next fight's deal until bought.
function Phase:freeze(shelf, i)
    local frozen, why = Warband.toggleFreeze(self.run, shelf, i)
    self.message = (frozen == nil) and why or nil
end

-- The shop card a target names, as (shelf, index), or nil.
local function shopCard(t)
    if t and t.kind == "shopHero" and t.entry then return "hero", t.index end
    if t and t.kind == "shopItem" and t.entry then return "item", t.index end
    return nil
end

-- Sell whatever `pl` names, from where it is.
function Phase:sell(pl)
    if pl and pl.from ~= "shop" then self:drop(pl, { kind = "sell" }) end
end

-- Input -------------------------------------------------------------------------------------------------

function Phase:mousemoved(x, y)
    self.mx, self.my = x, y
    self.hover = self:targetAt(x, y)
    local d = self.drag
    if d and not d.moved and (math.abs(x - d.px) > DRAG_THRESHOLD or math.abs(y - d.py) > DRAG_THRESHOLD) then
        d.moved = true
    end
end

function Phase:mousepressed(x, y, button)
    self.mx, self.my = x, y
    local t = self:targetAt(x, y)
    if button == 2 then
        -- Right-click sells what you own, and freezes or thaws a shop card.
        local shelf, i = shopCard(t)
        if shelf then return self:freeze(shelf, i) end
        if t and t.payload then self:sell(t.payload) end
        return
    end
    if button ~= 1 then return end
    self.held = nil
    if t and t.payload then
        self.drag = { payload = t.payload, px = x, py = y, moved = false, target = t }
        return
    end
    self:press(t)
end

function Phase:mousereleased(x, y, button)
    if button ~= 1 or not self.drag then return end
    local d = self.drag
    self.drag = nil
    if d.moved then
        self:drop(d.payload, self:targetAt(x, y))
        return
    end
    -- A click: a hero is opened, a shop card is bought to the obvious place.
    local t = d.target
    if t.kind == "shopHero" or t.kind == "shopItem" then
        self:quickBuy(t)
    elseif t.char then
        self.selected = t.char
    end
end

-- The focus ring's step: the nearest target whose centre lies the way the key points, weighing
-- sideways drift double so a step stays in its row or column.
function Phase:navigate(dx, dy)
    local list = self:targets()
    local cur = list[math.max(1, math.min(self.focus, #list))]
    if not cur then return end
    local cx, cy = cur.rect.x + cur.rect.w / 2, cur.rect.y + cur.rect.h / 2
    local best, bestScore
    for i, t in ipairs(list) do
        local tx, ty = t.rect.x + t.rect.w / 2, t.rect.y + t.rect.h / 2
        local along = (tx - cx) * dx + (ty - cy) * dy
        if along > 1 then
            local across = math.abs((tx - cx) * dy) + math.abs((ty - cy) * dx)
            local score = along + across * 2
            if not bestScore or score < bestScore then best, bestScore = i, score end
        end
    end
    if best then self.focus = best end
    local t = list[self.focus]
    self.hover = t
    if t and t.char and not self.held then self.selected = t.char end
end

function Phase:confirm()
    local t = self:focused()
    if not t then return end
    if self.held then
        local pl = self.held
        self.held = nil
        if t.payload and (t.payload.char == pl.char and t.payload.item == pl.item) then return end
        self:drop(pl, t)
        return
    end
    if t.payload then
        self.held = t.payload
        if t.char then self.selected = t.char end
        return
    end
    self:press(t)
end

function Phase:cancel()
    if self.held then self.held = nil return true end
    return false
end

function Phase:sellFocused()
    if self.held then
        local pl = self.held
        self.held = nil
        return self:sell(pl)
    end
    local t = self:focused()
    local shelf, i = shopCard(t)
    if shelf then return self:freeze(shelf, i) end
    if t and t.payload then self:sell(t.payload) end
end

local KEY_DIRS = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 },
    w = { 0, -1 }, s = { 0, 1 }, a = { -1, 0 }, d = { 1, 0 } }

function Phase:keypressed(key)
    local dir = KEY_DIRS[key]
    if dir then return self:navigate(dir[1], dir[2]) end
    if key == "return" or key == "space" or key == "kpenter" then return self:confirm() end
    if key == "escape" or key == "backspace" then return self:cancel() end
    if key == "x" or key == "delete" or key == "f" then return self:sellFocused() end
    if key == "r" then return self:press({ kind = "reroll" }) end
    if key == "h" or key == "tab" then return self:press({ kind = "hide" }) end
    if key == "b" then return self:press({ kind = "breach" }) end
end

local PAD_DIRS = { dpup = { 0, -1 }, dpdown = { 0, 1 }, dpleft = { -1, 0 }, dpright = { 1, 0 } }

function Phase:gamepadpressed(_, button)
    local dir = PAD_DIRS[button]
    if dir then return self:navigate(dir[1], dir[2]) end
    if button == "a" then return self:confirm() end
    if button == "b" then return self:cancel() end
    if button == "y" then return self:sellFocused() end
    if button == "x" then return self:press({ kind = "reroll" }) end
    if button == "start" then return self:begin() end
    if button == "back" then return self:press({ kind = "hide" }) end
end

function Phase:cursorKind(x, y)
    if self.drag and self.drag.moved then return "hand" end
    local t = self:targetAt(x, y)
    if t and (t.payload or t.kind == "ready" or t.kind == "auto" or t.kind == "quit" or t.kind == "reroll" or t.kind == "hide" or t.kind == "freeze" or t.kind == "breach") then
        return "hand"
    end
    return "arrow"
end

-- Drawing -------------------------------------------------------------------------------------------------

local function drawPortrait(char, x, y, size, font)
    local sprite = char and Character.spriteOf(char)
    if type(sprite) == "userdata" then
        love.graphics.setColor(1, 1, 1)
        local sw, sh = sprite:getDimensions()
        local scale = math.min(size / sw, size / sh)
        love.graphics.draw(sprite, x + size / 2, y + size / 2, 0, scale, scale, sw / 2, sh / 2)
    else
        love.graphics.setColor(0.30, 0.32, 0.40)
        love.graphics.rectangle("fill", x, y, size, size, 5, 5)
        love.graphics.setFont(font)
        love.graphics.setColor(0.90, 0.90, 0.95)
        love.graphics.printf(((char and char.name) or "?"):sub(1, 1), x, y + size / 2 - font:getHeight() / 2, size, "center")
    end
end

local function drawIcon(item, x, y, size, font)
    local sprite = item and item.sprite
    if type(sprite) == "userdata" then
        love.graphics.setColor(1, 1, 1)
        local sw, sh = sprite:getDimensions()
        local scale = math.min(size / sw, size / sh)
        love.graphics.draw(sprite, x + size / 2, y + size / 2, 0, scale, scale, sw / 2, sh / 2)
    else
        love.graphics.setColor(0.30, 0.30, 0.36)
        love.graphics.rectangle("fill", x, y, size, size, 4, 4)
        love.graphics.setFont(font)
        Theme.set(Theme.ink)
        love.graphics.printf(((item and item.name) or "?"):sub(1, 1), x, y + size / 2 - font:getHeight() / 2, size, "center")
    end
end

-- Rank pips: one small diamond per rank.
local function drawRank(rank, cx, y)
    rank = rank or 1
    local s, gap = 5, 3
    local x0 = cx - (rank * (s * 2) + (rank - 1) * gap) / 2 + s
    for i = 1, rank do
        local x = x0 + (i - 1) * (s * 2 + gap)
        love.graphics.setColor(0, 0, 0, 0.6)
        love.graphics.polygon("fill", x, y - s - 1, x + s + 1, y, x, y + s + 1, x - s - 1, y)
        love.graphics.setColor(GOLD)
        love.graphics.polygon("fill", x, y - s, x + s, y, x, y + s, x - s, y)
    end
end

-- What is in hand this frame (mouse drag or keyboard hold), and whether it is the mouse.
function Phase:carried()
    if self.drag and self.drag.moved then return self.drag.payload, true end
    if self.held then return self.held, false end
    return nil
end

-- Is `t` a legal place to set down `pl`? Read for the green/red cue only; the drop decides for itself.
function Phase:wouldTake(pl, t)
    if not (pl and t) then return false end
    if isSell(t) then return pl.from ~= "shop" end
    if pl.kind == "hero" then
        if t.kind ~= "tile" and t.kind ~= "bench" then return false end
        local occ = self:occupantOf(t)
        if occ and occ ~= pl.char then
            if Warband.combineKind(pl.char.id, occ) then return Warband.crossShortfall(pl.char, occ) == nil end
            return pl.from ~= "shop"
        end
        if t.kind == "tile" and not self:inZone(t.x, t.y) then return false end
        if t.kind == "tile" and pl.from ~= "board" and #self.run.board >= Warband.boardCap(self.run) then return false end
        return true
    end
    if t.kind == "tray" then return pl.from ~= "tray" and not Warband.trayFull(self.run) end
    if t.kind == "cell" then return Character.canCarry(t.char, pl.item) end
    local hero = self:occupantOf(t)
    return hero ~= nil and canTake(hero, pl.item)
end

function Phase:drawBoard()
    local map, rows, cols = self.map, self.arena.rows or 8, self.arena.cols or 8
    local s = map.size
    -- The far half: greyed, and nothing on it answers.
    for y = 1, rows do
        for x = 1, cols do
            if not self:isNear(y) then
                local px, py = map:cellToPixel(x, y)
                love.graphics.setColor(0.13, 0.13, 0.15, 0.80)
                love.graphics.rectangle("fill", px, py, s, s)
            end
        end
    end
    -- Rank pips over every hero standing.
    for _, p in ipairs(self.run.board) do
        local px, py = map:cellToPixel(p.x, p.y)
        drawRank(p.char.rank, px + s / 2, py + 6)
    end
    -- Where a carried hero or item would land.
    local pl = self:carried()
    local t = pl and (InputMode.isMouse() and self:targetAt(self.mx, self.my) or self:focused())
    if pl and t and t.kind == "tile" then
        love.graphics.setLineWidth(3)
        love.graphics.setColor(self:wouldTake(pl, t) and GOOD or SELL)
        love.graphics.rectangle("line", t.rect.x + 2, t.rect.y + 2, t.rect.w - 4, t.rect.h - 4, 4, 4)
        love.graphics.setLineWidth(1)
    end
    -- The keyboard ring, when it is on the board.
    local f = self:focused()
    if f and f.kind == "tile" then
        love.graphics.setLineWidth(2)
        Theme.set(Theme.cursor)
        love.graphics.rectangle("line", f.rect.x + 1, f.rect.y + 1, f.rect.w - 2, f.rect.h - 2, 4, 4)
        love.graphics.setLineWidth(1)
    end
end

function Phase:drawButton(r, label, opts)
    opts = opts or {}
    local fill = opts.primary and { 0.24, 0.19, 0.10 } or Theme.panel2
    plate(r, fill, opts.focus and Theme.cursor or ((opts.primary or opts.on) and Theme.accentAmber or Theme.frame),
        (opts.focus or opts.primary) and 2 or 1)
    love.graphics.setFont(opts.font or self.fonts.card)
    Theme.set(opts.on and Theme.accentAmber or Theme.ink)
    local f = opts.font or self.fonts.card
    local lines = select(2, label:gsub("\n", "")) + 1
    love.graphics.printf(label, r.x, r.y + r.h / 2 - lines * f:getHeight() / 2, r.w, "center")
end

function Phase:drawColumn(focus)
    local run, f = self.run, self.fonts
    -- The run, to the right of the host's two plates.
    local info = Warband.floorInfo(run.floor)
    love.graphics.setFont(f.card)
    Theme.set(Theme.accentAmber)
    love.graphics.print("Floor " .. run.floor .. " of " .. Warband.FLOORS, 160, 16)
    love.graphics.setFont(f.small)
    Theme.set(Theme.muted)
    love.graphics.print(Warband.isBoss(run) and (info.name .. ": the boss")
        or (info.name .. ": fight " .. run.fight .. " of " .. Warband.FIGHTS_PER_FLOOR), 160, 36)
    love.graphics.setFont(f.head)
    love.graphics.setColor(GOLD)
    love.graphics.print(run.gold .. "g", 160, 56)
    love.graphics.setFont(f.card)
    love.graphics.setColor(SELL)
    love.graphics.printf(("Lives %d/%d"):format(run.lives, Warband.LIVES), 160, 62, 144, "right")

    local fk = focus and focus.kind
    self:drawButton(READY, "Ready", { primary = true, focus = fk == "ready", font = f.head })
    if self.allowAuto then
        self:drawButton(AUTO, self.autoBattle and "Auto: On" or "Auto: Off", { on = self.autoBattle, focus = fk == "auto" })
    end
    self:drawButton(QUIT, self.quitArmed and "Really quit?" or "Quit Run", { focus = fk == "quit" })

    -- The bench.
    love.graphics.setFont(f.small)
    Theme.set(Theme.accentAmber)
    local n = 0
    for slot = 1, Warband.BENCH_MAX do if run.bench[slot] then n = n + 1 end end
    love.graphics.print(("BENCH  %d/%d"):format(n, Warband.BENCH_MAX), COL_X + 4, BENCH_Y - 18)
    love.graphics.printf(("BOARD  %d/%d"):format(#run.board, Warband.boardCap(run)), COL_X, BENCH_Y - 18, COL_W - 4, "right")
    local pl, mouse = self:carried()
    local under = pl and (mouse and self:targetAt(self.mx, self.my) or focus)
    for slot = 1, Warband.BENCH_MAX do
        local r = benchRect(slot)
        local char = run.bench[slot]
        local lifted = pl and pl.char == char and char
        Theme.set(Theme.slot)
        love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 6, 6)
        if char then
            drawPortrait(char, r.x + 4, r.y + 2, r.w - 8, f.body)
            if lifted then love.graphics.setColor(0, 0, 0, 0.55) love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 6, 6) end
            drawRank(char.rank, r.x + r.w / 2, r.y + r.h - 6)
        end
        local hot = under and under.kind == "bench" and under.slot == slot
        love.graphics.setLineWidth((hot or (fk == "bench" and focus.slot == slot) or self.selected == char and char) and 2 or 1)
        if fk == "bench" and focus.slot == slot then Theme.set(Theme.cursor)
        elseif hot then love.graphics.setColor(self:wouldTake(pl, under) and GOOD or SELL)
        elseif char and self.selected == char then Theme.set(Theme.accentAmber)
        else Theme.set(Theme.hairline) end
        love.graphics.rectangle("line", r.x, r.y, r.w, r.h, 6, 6)
        love.graphics.setLineWidth(1)
    end

    -- The tray.
    love.graphics.setFont(f.small)
    Theme.set(Theme.accentAmber)
    love.graphics.print(("ITEMS  %d/%d"):format(#run.tray, Warband.TRAY_MAX), COL_X + 4, TRAY_Y - 18)
    for i = 1, Warband.TRAY_MAX do
        local r = trayRect(i)
        local item = run.tray[i]
        Theme.set(Theme.slot)
        love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 4, 4)
        if item then
            drawIcon(item, r.x + 4, r.y + 4, r.w - 8, f.body)
            if pl and pl.item == item then love.graphics.setColor(0, 0, 0, 0.55) love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 4, 4) end
        end
        local isFocus = fk == "tray" and focus.index == i
        local hot = under and under.kind == "tray" and under.index == i
        love.graphics.setLineWidth((isFocus or hot) and 2 or 1)
        if isFocus then Theme.set(Theme.cursor)
        elseif hot then love.graphics.setColor(self:wouldTake(pl, under) and GOOD or SELL)
        else Theme.set(Theme.hairline) end
        love.graphics.rectangle("line", r.x, r.y, r.w, r.h, 4, 4)
        love.graphics.setLineWidth(1)
    end

    -- What the last fight paid, then the last refusal or the how-to.
    local y = NOTE_Y
    love.graphics.setFont(f.small)
    local news = self.news
    if news then
        love.graphics.setColor(news.won and GOOD or SELL)
        local head = news.won and (news.boss and "Boss beaten." or "Fight won.")
            or (news.boss and "The boss stands. A life lost." or "Fight lost. A life lost.")
        local line = head .. "  +" .. news.gold .. "g"
        if #news.loot > 0 then line = line .. ".  Loot: " .. table.concat(news.loot, ", ") end
        if (news.sold or 0) > 0 then line = line .. ".  Tray full: sold extra for " .. news.sold .. "g" end
        love.graphics.printf(line .. ".", COL_X, y, COL_W)
        local _, lines = f.small:getWrap(line, COL_W)
        y = y + #lines * f.small:getHeight() + 8
    end
    if self.message then
        Theme.set(Theme.accentAmber)
        love.graphics.printf(self.message, COL_X, y, COL_W)
    else
        Theme.set(Theme.muted)
        love.graphics.printf(InputMode.isMouse()
            and "Drag to buy, move and combine. Drop anything you own on the shop to sell it. Right-click sells, or freezes a shop card."
            or "Confirm lifts and sets down. X sells, or freezes a shop card. Same hero on hero: rank up. Two classes: their crossing.",
            COL_X, y, COL_W)
    end
end

-- "Knight  Level 5", or just "Level 5" when the hero's name already IS its class.
function Phase:subtitle(char)
    local class = Warband.className(char.id)
    local level = "Level " .. (char.level or 1)
    if class == char.name then return level end
    return class .. "   " .. level
end

local STAT_ROWS = {
    { "health", "HP", true }, { "mana", "MP", true }, { "damage", "Attack" }, { "magicDamage", "Magic" },
    { "defense", "Defense" }, { "magicDefense", "M.Def" }, { "movement", "Move" }, { "speed", "Speed" },
}

-- The crossings `char`'s root makes, as { with, makes, level } rows: `level` is what each parent must reach.
local function crossings(char)
    local root = Warband.rootOf(Warband.classOf(char.id))
    if not root then return {} end
    local out = {}
    local Class = require("models.class")
    local roots = {}
    for key, def in pairs(Class.defs) do
        if not def.requires and def.playable ~= false and key ~= root and Warband.crossingOf(root, key) then
            roots[#roots + 1] = key
        end
    end
    table.sort(roots)
    for _, other in ipairs(roots) do
        local key = Warband.crossingOf(root, other)
        local req = Class.defs[key].requires or {}
        out[#out + 1] = { with = Class.defs[other].name or other, makes = Class.defs[key].name or key,
            level = math.max(req[root] or 1, req[other] or 1) }
    end
    return out
end

function Phase:drawHeroPanel(focus)
    local f = self.fonts
    local RIGHT_X, RIGHT_W, GRID_X = self.rx, self.rw, self.grid.x
    local char = self:shown()
    if not char then
        love.graphics.setFont(f.body)
        Theme.set(Theme.muted)
        love.graphics.printf("Buy a hero from the shop.", RIGHT_X, 120, RIGHT_W, "center")
        return
    end
    local owned = self:owns(char)
    Theme.set(Theme.slot)
    love.graphics.rectangle("fill", RIGHT_X + 8, 16, 64, 64, 6, 6)
    drawPortrait(char, RIGHT_X + 10, 18, 60, f.big)
    love.graphics.setFont(f.head)
    Theme.set(Theme.accentAmber)
    love.graphics.print(Theme.ellipsize(char.name or char.id, f.head, RIGHT_W - 100), RIGHT_X + 84, 16)
    love.graphics.setFont(f.body)
    Theme.set(Theme.ink)
    love.graphics.print(self:subtitle(char), RIGHT_X + 84, 44)
    drawRank(char.rank, RIGHT_X + 84 + 8 * (char.rank or 1), 70)
    if not owned then
        love.graphics.setColor(GOLD)
        love.graphics.printf("In the shop: " .. Warband.HERO_PRICE .. "g", RIGHT_X, 62, RIGHT_W - 8, "right")
    end

    local y, colW = 92, (RIGHT_W - 24) / 2
    for i, s in ipairs(STAT_ROWS) do
        local v = char.stats and char.stats[s[1]]
        if s[3] and type(v) == "table" then v = v.max end
        local cx = RIGHT_X + 12 + ((i - 1) % 2) * colW
        local cy = y + math.floor((i - 1) / 2) * 20
        Theme.set(Theme.muted)
        love.graphics.print(s[2], cx, cy)
        Theme.set(Theme.ink)
        love.graphics.printf(tostring(math.floor((tonumber(v) or 0) + 0.5)), cx, cy, colW - 16, "right")
    end

    love.graphics.setFont(f.small)
    Theme.set(Theme.accentAmber)
    love.graphics.print("GEAR", GRID_X, GRID_Y - 18)
    self.grid:setChar(char)
    local pl = self:carried()
    self.grid:setHeldItem(pl and pl.kind == "item" and pl.item or nil)
    self.grid.hover = nil
    -- The grid draws its own keyboard ring at `cursor` always; parked off the grid unless the ring is in it.
    self.grid.cursor = (focus and focus.kind == "cell") and focus.cell or 99
    if InputMode.isMouse() and owned then
        self.grid.hover = (self.hover and self.hover.kind == "cell") and self.hover.cell or nil
    end
    self.grid:draw()
    if not owned then
        love.graphics.setColor(0, 0, 0, 0.35)
        love.graphics.rectangle("fill", GRID_X - 4, GRID_Y - 4, self.grid.gridW + 8, self.grid.gridH + 8, 6, 6)
    end

    -- What this hero combines into.
    local rows = crossings(char)
    local ty = GRID_Y + self.grid.gridH + 14
    love.graphics.setFont(f.small)
    Theme.set(Theme.accentAmber)
    love.graphics.print("COMBINES", RIGHT_X + 12, ty)
    ty = ty + 16
    Theme.set(Theme.muted)
    love.graphics.print("With another " .. (char.name or "of these") .. ": rank up", RIGHT_X + 12, ty)
    ty = ty + 15
    local half = (RIGHT_W - 24) / 2
    for i, r in ipairs(rows) do
        local cx = RIGHT_X + 12 + ((i - 1) % 2) * half
        local cy = ty + math.floor((i - 1) / 2) * 15
        if cy < H - 14 then
            -- Grey until THIS hero has reached the level; the partner's level is the drop's to check.
            if (char.level or 1) >= r.level then Theme.set(Theme.ink) else Theme.set(Theme.muted) end
            love.graphics.print(Theme.ellipsize(("+ %s: %s  Lv %d"):format(r.with, r.makes, r.level), f.small, half - 6), cx, cy)
        end
    end
end

-- A shop tile is a vendor's cell. A hero has no item of its own to show, so it is handed to the pool as
-- one: its name and portrait in the item's two fields, which is all a cell reads.
local function heroCell(e)
    return { item = { name = e.char.name or e.id, sprite = Character.spriteOf(e.char) }, entry = e, price = e.price }
end

-- An emptied slot (bought this round): the bare well a sold-out rack leaves.
local function emptyTile(r)
    Theme.set(Theme.slot)
    love.graphics.rectangle("fill", r.x, r.y, TILE, TILE, 6, 6)
    Theme.set(Theme.hairline)
    love.graphics.rectangle("line", r.x, r.y, TILE, TILE, 6, 6)
end

function Phase:drawShop(focus)
    local run, f = self.run, self.fonts
    local pl = self:carried()
    local selling = pl and pl.from ~= "shop"
    local L = self:shopLayout()
    local P = L.panel
    local fk = focus and focus.kind
    local hov = (not pl) and InputMode.isMouse() and self.hover or nil

    plate(P, Theme.panel, Theme.frame, 1, 0.97)
    love.graphics.setFont(f.card)
    Theme.set(Theme.accentAmber)
    love.graphics.print("SHOP", P.x + 10, P.y + SHOP_HEAD / 2 - f.card:getHeight() / 2)
    love.graphics.setColor(GOLD)
    love.graphics.print(run.gold .. "g", P.x + 10 + f.card:getWidth("SHOP") + 14, P.y + SHOP_HEAD / 2 - f.card:getHeight() / 2)
    self:drawButton(L.breach, Breach.enabled and "Breach: On" or "Breach: Off",
        { focus = fk == "breach", font = f.body, on = Breach.enabled })
    self:drawButton(L.hide, self.shopHidden and "Open shop" or "Hide shop",
        { focus = fk == "hide", font = f.body })
    self:drawButton(L.reroll, "Reroll  " .. Warband.REROLL_COST .. "g",
        { focus = fk == "reroll", font = f.body })

    if not self.shopHidden then
        love.graphics.setFont(f.small)
        Theme.set(Theme.accentAmber)
        love.graphics.print("HEROES", P.x + 10, L.heroLabelY)
        love.graphics.print("ITEMS", P.x + 10, L.itemLabelY)

        -- Heroes: the tile, and under it the name and what it would combine into.
        local pool = self.heroPool
        pool.mode, pool.cells, pool.focused = "store", {}, true
        pool.hover = hov and hov.kind == "shopHero" and hov.index or nil
        pool.cursor = fk == "shopHero" and focus.index or 0
        pool.picked = pl and pl.from == "shop" and pl.kind == "hero" and pl.index or nil
        for i = 1, Warband.HERO_SLOTS do
            local r, e = L.heroes[i], run.shop and run.shop.heroes[i]
            if e then
                pool.cells[i] = heroCell(e)
                pool:drawCell(i, r.x, r.y)
                -- The tile writes the name on its own band; under it, what buying it would do.
                local tw = L.heroSlotW
                local tx = r.x + TILE / 2 - tw / 2
                -- Only an outcome buying it can actually reach is promised here: a merge first, else a
                -- crossing the pair has grown into. A crossing still short of its level is not news on
                -- the shelf (it named no partner and read as a warning); the drag note says it against
                -- the hero it is held over.
                love.graphics.setFont(f.small)
                local best, bestRank
                for _, h in ipairs(Warband.heroes(run)) do
                    local note, blocked = self:combineNote(e.char, h)
                    if note and not blocked then
                        local rank = (Warband.combineKind(e.char.id, h) == "merge") and 1 or 2
                        if not bestRank or rank < bestRank then best, bestRank = note, rank end
                        if rank == 1 then break end
                    end
                end
                if best then
                    love.graphics.setColor(GOOD)
                    love.graphics.printf(Theme.ellipsize(best, f.small, tw), tx, r.y + TILE + 1, tw, "center")
                end
            else
                emptyTile(r)
                if fk == "shopHero" and focus.index == i then
                    love.graphics.setLineWidth(2)
                    Theme.set(Theme.cursor)
                    love.graphics.rectangle("line", r.x - 2, r.y - 2, TILE + 4, TILE + 4, 7, 7)
                    love.graphics.setLineWidth(1)
                end
            end
        end

        -- Items: a rack of five cells, exactly as a vendor's shelf draws them.
        pool = self.itemPool
        pool.mode, pool.cells, pool.focused = "store", {}, true
        pool.hover = hov and hov.kind == "shopItem" and hov.index or nil
        pool.cursor = fk == "shopItem" and focus.index or 0
        pool.picked = pl and pl.from == "shop" and pl.kind == "item" and pl.index or nil
        for i = 1, Warband.ITEM_SLOTS do
            local r, e = L.items[i], run.shop and run.shop.items[i]
            if e then
                pool.cells[i] = { item = e.item, entry = e, price = e.price }
                pool:drawCell(i, r.x, r.y)
            else
                emptyTile(r)
                if fk == "shopItem" and focus.index == i then
                    love.graphics.setLineWidth(2)
                    Theme.set(Theme.cursor)
                    love.graphics.rectangle("line", r.x - 2, r.y - 2, TILE + 4, TILE + 4, 7, 7)
                    love.graphics.setLineWidth(1)
                end
            end
        end
    end

    if not self.shopHidden then self:drawFreezes(L, hov) end

    -- Carrying something owned: the whole far half is the counter that buys it back.
    if selling then
        local Z = L.zone
        local value = pl.kind == "hero" and (pl.char.worth or Warband.HERO_PRICE) or Warband.itemSellValue(pl.item)
        love.graphics.setColor(0.10, 0.04, 0.03, 0.82)
        love.graphics.rectangle("fill", Z.x, Z.y, Z.w, Z.h)
        love.graphics.setLineWidth(2)
        love.graphics.setColor(SELL)
        love.graphics.rectangle("line", Z.x + 3, Z.y + 3, Z.w - 6, Z.h - 6, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
        love.graphics.setFont(f.big)
        love.graphics.printf(("Drop here to sell for %dg"):format(value), Z.x, Z.y + Z.h / 2 - 16, Z.w, "center")
    end
end

-- A snowflake: three strokes through one centre.
local function flake(cx, cy, r)
    for k = 0, 2 do
        local a = k * math.pi / 3 + math.pi / 2
        love.graphics.line(cx - math.cos(a) * r, cy - math.sin(a) * r, cx + math.cos(a) * r, cy + math.sin(a) * r)
    end
end

-- Every dealt shop card wears its freeze toggle (a finger has no hover to find it by); a frozen card
-- is washed and ringed in ice, and its toggle lit.
function Phase:drawFreezes(L, hov)
    local function one(r, e, shelf, i)
        if not e then return end
        local fr = freezeRect(r)
        local hot = hov and hov.kind == "freeze" and hov.shelf == shelf and hov.index == i
        if e.frozen then
            love.graphics.setColor(ICE[1], ICE[2], ICE[3], 0.16)
            love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 6, 6)
            love.graphics.setLineWidth(2)
            love.graphics.setColor(ICE)
            love.graphics.rectangle("line", r.x - 1, r.y - 1, r.w + 2, r.h + 2, 7, 7)
        end
        love.graphics.setColor(0.06, 0.07, 0.09, (e.frozen or hot) and 0.92 or 0.70)
        love.graphics.rectangle("fill", fr.x, fr.y, fr.w, fr.h, 4, 4)
        love.graphics.setLineWidth(1.5)
        if e.frozen then love.graphics.setColor(ICE)
        elseif hot then love.graphics.setColor(ICE[1], ICE[2], ICE[3], 0.85)
        else Theme.set(Theme.muted) end
        flake(fr.x + fr.w / 2, fr.y + fr.h / 2, 6)
        love.graphics.setLineWidth(1)
    end
    local shop = self.run.shop or {}
    for i = 1, Warband.HERO_SLOTS do one(L.heroes[i], shop.heroes and shop.heroes[i], "hero", i) end
    for i = 1, Warband.ITEM_SLOTS do one(L.items[i], shop.items and shop.items[i], "item", i) end
end

function Phase:drawCarried()
    local pl, mouse = self:carried()
    if not pl then return end
    local x, y = self.mx, self.my
    if not mouse then
        local t = self:focused()
        if not t then return end
        x, y = t.rect.x + t.rect.w / 2, t.rect.y + t.rect.h / 2
    end
    if pl.kind == "hero" then
        drawPortrait(pl.char, x - 26, y - 26, 52, self.fonts.body)
        local occ = (mouse and self:targetAt(self.mx, self.my)) or (not mouse and self:focused())
        local target = occ and self:occupantOf(occ)
        local note, blocked
        if target and target ~= pl.char then note, blocked = self:combineNote(pl.char, target) end
        if note then
            love.graphics.setFont(self.fonts.card)
            love.graphics.setColor(0, 0, 0, 0.7)
            local w = self.fonts.card:getWidth(note) + 12
            love.graphics.rectangle("fill", x - w / 2, y + 28, w, 22, 4, 4)
            love.graphics.setColor(blocked and SELL or GOOD)
            love.graphics.printf(note, x - w / 2, y + 30, w, "center")
        end
    else
        drawIcon(pl.item, x - 22, y - 22, 44, self.fonts.body)
    end
end

function Phase:drawTooltip()
    if self:carried() then return end
    local t = InputMode.isMouse() and self.hover or self:focused()
    local item = t and (t.item or (t.payload and t.payload.item))
    if not item then return end
    local x, y = InputMode.isMouse() and self.mx or t.rect.x + t.rect.w, InputMode.isMouse() and self.my or t.rect.y
    -- A shop tile's box opens below the tile, over the near half, never over the rest of the rack.
    if t.kind == "shopItem" then y = t.rect.y + t.rect.h end
    ItemTooltip.draw(item, x, y, W - 8)
end

function Phase:draw(bounds)
    bounds = bounds or { x = 0, w = W }
    if InputMode.isMouse() then self.hover = self:targetAt(self.mx, self.my) end
    local focus = self:focused()
    love.graphics.setFont(self.fonts.title)
    Theme.set(Theme.accentAmber)
    love.graphics.printf("Buy and place your heroes, then press Ready", bounds.x, bounds.titleY or 68, bounds.w, "center")

    self:drawBoard()
    -- The left column under the host's two plates, and the right column the fight's panel will take.
    self:drawColumn(focus)
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", self.rx - 16, 0, W - self.rx + 16, H)
    Theme.set(Theme.frame)
    love.graphics.line(self.rx - 16, 0, self.rx - 16, H)
    self:drawHeroPanel(focus)
    self:drawShop(focus)
    self:drawCarried()
    self:drawTooltip()
    love.graphics.setColor(1, 1, 1)
end

return Phase
