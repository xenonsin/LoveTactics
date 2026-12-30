-- THE ENGINE PICK (2026-12-29, review round wiz_r5): every body in the company is offered three engine
-- pieces and takes one (models/engine_offer.lua). One row a body -- its name, its three pieces as item
-- tiles (ui/pool_grid.lua, the one item language) and the engine each belongs to under it -- and a Take
-- button that grants whatever has been picked. A body left unpicked takes nothing.
--
-- A click on a tile PICKS it for that body (a second click un-picks); hovering only reads it, through the
-- item tooltip. Keyboard and pad: up/down move between the rows and the Take button, left/right along a
-- row, Enter/A picks the tile under the cursor or presses Take. Mouse-only playable; three-input.
--
--   local panel = EnginePick.new({
--       title = "Choose an Engine",
--       bodies = { { char = <character>, ids = { id, id, id } }, ... },
--       onTake = function(picks) ... end,    -- picks: { [charId] = itemId }
--   })
local EngineOffer = require("models.engine_offer")
local InputMode = require("input_mode")
local Item = require("models.item")
local ItemTooltip = require("ui.item_tooltip")
local PoolGrid = require("ui.pool_grid")
local Scale = require("scale")
local Theme = require("ui.theme")

local EnginePick = {}
EnginePick.__index = EnginePick

local PAD = 28
local NAME_W = 170
local CELL, GAP = 64, 60
local GRID_W = 3 * CELL + 2 * GAP
local TAKE_W = 260
local ROW_H = CELL + 40
local BTN_W, BTN_H = 180, 44

local function inRect(r, x, y) return r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

function EnginePick.new(opts)
    opts = opts or {}
    local self = setmetatable({}, EnginePick)
    self.title = opts.title or "Choose an Engine"
    self.prompt = opts.prompt or "Each body takes one piece. It sets the direction of its build."
    self.onTake = opts.onTake
    self.finished = false
    self.titleFont = Theme.display(28)
    self.promptFont = Theme.body(15)
    self.nameFont = Theme.display(18)
    self.smallFont = Theme.body(13)
    self.bodyFont = Theme.body(15)

    self.rows = {}
    for _, b in ipairs(opts.bodies or {}) do
        local items = {}
        for _, id in ipairs(b.ids or {}) do items[#items + 1] = Item.instantiate(id) end
        self.rows[#self.rows + 1] = { char = b.char, ids = b.ids, items = items }
    end

    self.boxW = PAD * 2 + NAME_W + GRID_W + 24 + TAKE_W
    self.oRows = 104
    self.boxH = self.oRows + #self.rows * ROW_H + 16 + BTN_H + 18 + self.smallFont:getHeight() + PAD
    self.boxX = math.floor(Scale.WIDTH / 2 - self.boxW / 2)
    self.boxY = math.floor(Scale.HEIGHT / 2 - self.boxH / 2)

    for i, row in ipairs(self.rows) do
        local y = self.boxY + self.oRows + (i - 1) * ROW_H
        row.y = y
        row.pool = PoolGrid.new({ x = self.boxX + PAD + NAME_W, y = y, w = GRID_W, h = CELL,
            cell = CELL, gap = GAP, arrows = false })
        row.pool:setItems(row.items)
        row.pool.cursor = 1
    end
    local by = self.boxY + self.oRows + #self.rows * ROW_H + 16
    self.takeBtn = { x = self.boxX + self.boxW / 2 - BTN_W / 2, y = by, w = BTN_W, h = BTN_H }
    -- Keyboard focus: a row index, or #rows + 1 for the Take button. It starts on the first row's first
    -- tile: a default cursor is not a pick (nothing is picked until the player picks it).
    self.focus = 1
    self:syncFocus()
    return self
end

function EnginePick:syncFocus()
    for i, row in ipairs(self.rows) do row.pool.focused = (i == self.focus) and not InputMode.isMouse() end
end

function EnginePick:pickedCount()
    local n = 0
    for _, row in ipairs(self.rows) do if row.pool.picked then n = n + 1 end end
    return n
end

function EnginePick:take()
    if self.finished then return end
    self.finished = true
    local picks = {}
    for _, row in ipairs(self.rows) do
        local i = row.pool.picked
        if i and row.char then picks[row.char.id] = row.ids[i] end
    end
    if self.onTake then self.onTake(picks) end
end

-- ---- drawing -------------------------------------------------------------------------------------

function EnginePick:draw()
    love.graphics.setColor(0, 0, 0, 0.6)
    love.graphics.rectangle("fill", 0, 0, Scale.WIDTH, Scale.HEIGHT)
    local bx, by = self.boxX, self.boxY
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", bx, by, self.boxW, self.boxH, Theme.R, Theme.R)
    Theme.set(Theme.frame)
    love.graphics.rectangle("line", bx, by, self.boxW, self.boxH, Theme.R, Theme.R)

    love.graphics.setFont(self.titleFont)
    Theme.set(Theme.accentAmber)
    love.graphics.printf(self.title, bx, by + 20, self.boxW, "center")
    love.graphics.setFont(self.promptFont)
    Theme.set(Theme.muted)
    love.graphics.printf(self.prompt, bx + PAD, by + 64, self.boxW - PAD * 2, "center")

    for i, row in ipairs(self.rows) do
        local nameY = row.y + CELL / 2 - self.nameFont:getHeight() / 2
        love.graphics.setFont(self.nameFont)
        Theme.set(i == self.focus and not InputMode.isMouse() and Theme.accentAmber or Theme.ink)
        love.graphics.printf((row.char and row.char.name) or "?", bx + PAD, nameY, NAME_W - 12, "left")
        row.pool:draw()
        -- The engine each piece belongs to, under its tile: the direction the pick sets.
        love.graphics.setFont(self.smallFont)
        for c = 1, #row.ids do
            local sx, sy = row.pool:cellRect(c)
            if sx then
                local e = EngineOffer.engine(EngineOffer.engineOf(row.ids[c]) or "")
                Theme.set(row.pool.picked == c and Theme.accentAmber or Theme.muted)
                love.graphics.printf(e and e.name or "", sx - GAP / 2, sy + CELL + 4, CELL + GAP, "center")
            end
        end
        -- What this body takes, said in words beside the row.
        local tx = bx + PAD + NAME_W + GRID_W + 24
        love.graphics.setFont(self.bodyFont)
        local picked = row.pool.picked and row.items[row.pool.picked]
        if picked then
            Theme.set(Theme.ink)
            love.graphics.printf("Takes " .. (picked.name or "?"), tx, nameY, TAKE_W, "left")
        else
            Theme.set(Theme.muted)
            love.graphics.printf("Nothing picked", tx, nameY, TAKE_W, "left")
        end
    end

    local b = self.takeBtn
    local lit = b.hovered or (self.focus == #self.rows + 1 and not InputMode.isMouse())
    Theme.set(Theme.accentAmber, lit and 0.3 or 0.14)
    love.graphics.rectangle("fill", b.x, b.y, b.w, b.h, 6, 6)
    Theme.set(Theme.accentAmber, lit and 1 or 0.7)
    love.graphics.setLineWidth(lit and 2 or 1)
    love.graphics.rectangle("line", b.x, b.y, b.w, b.h, 6, 6)
    love.graphics.setLineWidth(1)
    love.graphics.setFont(self.bodyFont)
    Theme.set(Theme.ink)
    love.graphics.printf(("Take (%d of %d)"):format(self:pickedCount(), #self.rows), b.x,
        b.y + b.h / 2 - self.bodyFont:getHeight() / 2, b.w, "center")

    local hint = InputMode.pick("D-pad to move  -  A to pick  -  Start to take", nil,
        "Arrows to move  -  Enter to pick  -  Take when ready")
    if hint then
        love.graphics.setFont(self.smallFont)
        Theme.set(Theme.muted)
        love.graphics.printf(hint, bx, b.y + b.h + 14, self.boxW, "center")
    end

    -- The reading: the tile under the mouse, or the cursor's tile on the focused row.
    local row, i
    if InputMode.isMouse() then
        for _, r in ipairs(self.rows) do if r.pool.hover then row, i = r, r.pool.hover end end
    else
        row = self.rows[self.focus]
        i = row and row.pool.cursor
    end
    local item = row and i and row.items[i]
    if item then
        local sx, sy = row.pool:cellRect(i)
        if sx then ItemTooltip.draw(item, sx + CELL + 8, sy, Scale.WIDTH, row.char) end
    end
    love.graphics.setColor(1, 1, 1)
end

-- ---- input ---------------------------------------------------------------------------------------

function EnginePick:mousemoved(x, y)
    for _, row in ipairs(self.rows) do
        row.pool.hover = row.pool:indexAt(x, y)
    end
    self.takeBtn.hovered = inRect(self.takeBtn, x, y)
    self:syncFocus()
end

function EnginePick:cursorKind(x, y)
    if inRect(self.takeBtn, x, y) then return "hand" end
    for _, row in ipairs(self.rows) do if row.pool:indexAt(x, y) then return "hand" end end
    return "arrow"
end

local function toggle(row, i)
    if row.pool.picked == i then row.pool.picked = nil else row.pool.picked = i end
end

function EnginePick:mousepressed(x, y, button)
    if button ~= 1 or self.finished then return end
    if inRect(self.takeBtn, x, y) then return self:take() end
    for r, row in ipairs(self.rows) do
        local i = row.pool:indexAt(x, y)
        if i then
            row.pool.cursor = i
            self.focus = r
            toggle(row, i)
            return
        end
    end
end

function EnginePick:moveRow(d)
    self.focus = math.max(1, math.min(#self.rows + 1, self.focus + d))
    self:syncFocus()
end

function EnginePick:moveCell(d)
    local row = self.rows[self.focus]
    if not row then return end
    row.pool.cursor = math.max(1, math.min(#row.items, (row.pool.cursor or 1) + d))
end

function EnginePick:confirm()
    local row = self.rows[self.focus]
    if row then toggle(row, row.pool.cursor or 1) else self:take() end
end

function EnginePick:keypressed(key)
    if self.finished then return end
    if key == "up" or key == "w" then self:moveRow(-1)
    elseif key == "down" or key == "s" or key == "tab" then self:moveRow(1)
    elseif key == "left" or key == "a" then self:moveCell(-1)
    elseif key == "right" or key == "d" then self:moveCell(1)
    elseif key == "return" or key == "kpenter" or key == "space" then self:confirm() end
end

function EnginePick:gamepadpressed(_, button)
    if self.finished then return end
    if button == "dpup" then self:moveRow(-1)
    elseif button == "dpdown" then self:moveRow(1)
    elseif button == "dpleft" then self:moveCell(-1)
    elseif button == "dpright" then self:moveCell(1)
    elseif button == "a" then self:confirm()
    elseif button == "start" then self:take() end
end

return EnginePick
