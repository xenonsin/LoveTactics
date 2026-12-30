-- THE COMPANY SHEET: ui/panels/party.lua laid out as a full screen (the author's minimal-UI canvas,
-- artboard 3, "Sheet -- the company", 2026-12-27: "Do the armory next").
--
--   the bar      Back top-left (no X: a sheet has one way out), the screen's name, the panel's tabs
--                (Loadout / Tactics / Classes) beside it with a gold underline, the purse at the right
--   left         the body being kitted: name, class and level, health and mana, and its 3x3 -- big,
--                because the arrangement IS the mechanic (ui/adjacency_links.lua)
--   right        the container in tabs -- all of it, Gear, Abilities, Draughts -- six cells a row,
--                then Stats (the old focus sheet: numbers, bonds, technique); a footer names the piece
--                last looked at, with the one verb it takes (Equip, or To stash)
--   the foot     the company in the tray (ui/tray.lua), the strip every screen but Battle wears. It is
--                the portrait rail, moved: a chip picks the body, a drag onto one gives it the piece.
--                Bench turns the tray to the bodies who are not going down, four at a time.
--
-- EVERY MOVE IS THE PANEL'S. This file only re-lays the rects the panel already reads (the grid, the
-- pool frame, the column editors, the rail) and draws the frame around them; a click that is not on the
-- bar, the tabs, the footer's verb or Bench is handed to Party.mousepressed untouched. That is what lets
-- the overworld, the deployment phase and the draft keep the boxed panel with no second copy of the
-- transfer code.
--
-- Three inputs: the mouse presses everything; keys and a pad keep the panel's own grammar (Q/E or the
-- shoulders switch body, Tab walks the regions), plus [ and ] (or Back on a pad) for the stash tabs.

local Tray = require("ui.tray")
local InventoryGrid = require("ui.inventory_grid")
local AdjacencyLinks = require("ui.adjacency_links")
local TacticsEditor = require("ui.tactics_editor")
local ClassEditor = require("ui.class_editor")
local Descent = require("models.descent")
local Injury = require("models.injury")
local Item = require("models.item")
local InputMode = require("input_mode")
local Scale = require("scale")
local Theme = require("ui.theme")

local Sheet = {}

local W, H = 1280, 720
local BAR_H = 72
local BACK = { x = 0, y = 0, w = 72, h = 72 }
local LEFT_W = 520
local PAD = 28
local TRAY_Y = H - Tray.H
local TABS_Y, TABS_H = BAR_H, 72
local FOOT_H = 120
local FOOT_Y = TRAY_Y - FOOT_H
local SLOT, SLOT_GAP = 116, 12
local CELL, CELL_GAP = 104, 12

-- The stash tabs. `types` narrows the view (Party:passesFilters reads it); Stats swaps the container
-- for the body's numbers.
local TYPE_TABS = {
    { key = "all" },
    { key = "gear", label = "Gear", types = { weapon = true, armor = true, utility = true } },
    { key = "abilities", label = "Abilities", types = { ability = true } },
    { key = "draughts", label = "Draughts", types = { consumable = true } },
    { key = "stats", label = "Stats" },
    -- THE CLASS TAB (2026-12-29, the author: "click on them to go to their character sheet and change their
    -- class and loadout"). The seven roots, and the disciplines of the body's own root; see M:classCards.
    { key = "class", label = "Class" },
}

-- The bar's tab names. The panel's first tab is "Loadout", which is also one screen's title; on the bar
-- it is the items, beside Tactics and Classes.
local function modeLabel(self, m)
    if m == "loadout" then return "Items" end
    return self.MODE_LABEL[m] or m
end

local function inside(r, x, y) return r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

-- ---------------------------------------------------------------------------
-- Who is on the tray
-- ---------------------------------------------------------------------------

-- The company first, then everyone left in town. The panel edits `self.chars` by index, so the order
-- is fixed here once and rebuilt only when the roster changes (a hire dismissed).
local function order(self)
    local roster = self.sheetRoster
    if not roster then return end
    local going = {}
    local party = Descent.party(self.player and self.player.descentRun, self.player) or {}
    for _, c in ipairs(party) do going[c] = true end
    local list = {}
    for _, c in ipairs(roster) do if going[c] then list[#list + 1] = c end end
    self.sheetGoing = #list
    for _, c in ipairs(roster) do if not going[c] then list[#list + 1] = c end end
    local current = self.chars and self.chars[self.charIndex]
    self.chars = list
    self.charIndex = 1
    for i, c in ipairs(list) do if c == current then self.charIndex = i end end
    self.railCursor = self.charIndex
    self.sheetRosterN = #roster
end

-- The first index of the tray page holding `i`: the company is page one, the bench pages of four after.
local function pageOf(self, i)
    local going = self.sheetGoing or #self.chars
    if going > 0 and i <= going then return 0 end
    local start = (going > 0) and going or 0
    return start + math.floor((i - start - 1) / 4) * 4
end

local function pageList(self)
    local first = self.railOffset + 1
    local last = (self.railOffset == 0 and (self.sheetGoing or 0) > 0) and self.sheetGoing
        or math.min(#self.chars, self.railOffset + 4)
    local list = {}
    for i = first, math.min(last, first + 3) do list[#list + 1] = self.chars[i] end
    return list
end

-- What Bench says: where pressing it goes next.
local function benchLabel(self)
    local going = self.sheetGoing or #self.chars
    local bench = #self.chars - going
    if bench <= 0 or not self.sheetRoster then return nil end
    if self.railOffset == 0 then return "Bench " .. bench end
    if self.railOffset + 4 < #self.chars then return "More" end
    return "Company"
end

local function nextPage(self)
    local going = self.sheetGoing or #self.chars
    if self.railOffset == 0 then self.railOffset = going
    elseif self.railOffset + 4 < #self.chars then self.railOffset = self.railOffset + 4
    else self.railOffset = 0 end
    self.tray.right = benchLabel(self)
end

-- ---------------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------------

function Sheet.apply(self, opts)
    self.sheet = true
    self.boxX, self.boxY, self.boxW, self.boxH = 0, 0, W, H
    self.closeButton.hidden = true
    self.sheetSubtitle = opts.subtitle
    self.fonts = {
        title = Theme.display(34), tab = Theme.body(26), name = Theme.display(32), role = Theme.body(24),
        label = Theme.body(22), foot = Theme.display(30), line = Theme.body(24), button = Theme.body(26),
        small = Theme.body(20),
    }
    if not opts.party and self.player and self.player.roster then
        self.sheetRoster = self.player.roster
        order(self)
    end

    -- The bar's tabs: the panel's modes, after the title.
    local tx = BACK.w + 20 + self.fonts.title:getWidth(self.title or "") + 32
    self.segRects = {}
    for _, m in ipairs(self.modes) do
        local w = self.fonts.tab:getWidth(modeLabel(self, m)) + 40
        self.segRects[m] = { x = tx, y = 0, w = w, h = BAR_H }
        tx = tx + w
    end

    -- The grid, centred in the left column under the name block.
    local gridW = SLOT * 3 + SLOT_GAP * 2
    self.grid = InventoryGrid.new({ x = math.floor((LEFT_W - gridW) / 2), y = 186, slot = SLOT, gap = SLOT_GAP,
        char = self.chars[self.charIndex] })
    self.compact = true

    -- The container, six cells a row under the tabs and over the footer.
    self.poolCell, self.poolGap = CELL, CELL_GAP
    self.poolFrame = { x = LEFT_W + PAD, w = W - PAD - (LEFT_W + PAD), top = TABS_Y + TABS_H + 10,
        bottom = FOOT_Y - 10 }
    self:layoutPool()
    self.sheetPoolX = self.pool.x
    local empty = (self:poolSource() == "pack") and "The bag is empty." or "The stash is empty."
    self.pool.emptyText = function() return empty end
    -- The development-only catalog pill sits in the container's header row, clear of the tabs.
    if self.debugRect then self.debugRect = { x = self.pool.x, y = self.poolHeaderY - 4, w = 200, h = 26 } end
    self.sheetDebugRect = self.debugRect

    -- The old focus sheet, shown on the Stats tab in the container's place.
    self.focusX, self.focusY, self.focusW = LEFT_W + PAD, TABS_Y + TABS_H + 16, 360

    -- The column editors take everything between the bar and the tray.
    local column = {
        x = PAD, y = BAR_H + 16, w = W - PAD * 2, h = TRAY_Y - BAR_H - 28,
        char = self.chars[self.charIndex], player = self.player,
        fonts = { head = self.headFont, body = self.bodyFont, small = self.smallFont, tiny = self.tinyFont },
        ownKey = opts.tacticsOwn, onVisitTrainer = opts.onVisitTrainer,
    }
    self.editors = { tactics = TacticsEditor.new(column) }
    if opts.classes ~= false then self.editors.classes = ClassEditor.new(column) end
    self.tactics = self.editors.tactics

    -- The rail is the tray now: four chips at a time, paged by Bench.
    self.railVisible = 4
    self.railOffset = pageOf(self, self.charIndex)
    self.tray = Tray.new({
        members = function() return pageList(self) end,
        selected = function()
            local s = self.charIndex - self.railOffset
            return (s >= 1 and s <= 4) and s or nil
        end,
        tag = function(_, char)
            local n = self.player and Injury.count(self.player, char.id) or 0
            if n > 0 then return n == 1 and "Injured" or ("Injured x" .. n), Theme.accentWeapon end
            return nil
        end,
    })
    self.tray.right = benchLabel(self)
    self.typeTab = nil
    self.sheetTab = 1

    -- Instance overrides: these shadow the class methods for this panel alone.
    for name, fn in pairs(Sheet.methods) do self[name] = fn end
end

-- ---------------------------------------------------------------------------
-- Overrides
-- ---------------------------------------------------------------------------

local M = {}
Sheet.methods = M

function M:railRect(i)
    local s = i - self.railOffset
    if s < 1 or s > 4 or not pageList(self)[s] then return nil end
    local r = self.tray:chipRect(s)
    return r.x, r.y, r.w, r.h
end

function M:railContains(x, y) return y >= TRAY_Y end

function M:railScrollTo(row)
    self.railOffset = pageOf(self, row + 1)
end

-- The stash tabs' rects, measured off their labels.
function M:sheetTabRects()
    local rects, x = {}, LEFT_W + 8
    for i, t in ipairs(TYPE_TABS) do
        local label = t.label or ((self:poolSource() == "pack") and "Bag" or "Stash")
        local w = self.fonts.tab:getWidth(label) + 40
        rects[i] = { x = x, y = TABS_Y, w = w, h = TABS_H, label = label }
        x = x + w
    end
    return rects
end

function M:setSheetTab(i)
    local t = TYPE_TABS[i]
    if not t then return end
    self.grid:cancelPickup()
    self:cancelPoolPickup()
    self.drag = nil
    self.sheetTab = i
    self.typeTab = t.types and t or nil
    self.sheetStats = (t.key == "stats")
    self.sheetClass = (t.key == "class")
    -- On Stats (and Class) the container steps out of the way, so nothing under them can be clicked.
    self.pool.x = (self.sheetStats or self.sheetClass) and -5000 or self.sheetPoolX
    -- ...and so does the catalog pill, which belongs to the container's header.
    self.debugRect = (not (self.sheetStats or self.sheetClass)) and self.sheetDebugRect or nil
    if (self.sheetStats or self.sheetClass) and self.focus == "pool" then self:setFocus("grid") end
    self:refreshStash()
end

-- The footer's subject: the piece last looked at, kept while the pointer travels to the verb.
function M:footerSubject()
    local item, region, widget = self:shownItem()
    if item then
        if region == "pool" then
            local i = (InputMode.isMouse() and widget.hover) or widget.cursor
            self.sheetSel = { item = item, region = "pool", index = i, side = widget.side }
        else
            local cell = (InputMode.isMouse() and self.grid.hover) or self.grid.cursor
            self.sheetSel = { item = item, region = "grid", cell = cell, char = self:currentChar() }
        end
    end
    local sel = self.sheetSel
    if not sel then return nil end
    -- Still where it was? A piece that moved (equipped, stowed, given) is no longer this footer's.
    if sel.region == "pool" then
        if self.sheetStats or self.pool:itemAt(sel.index) ~= sel.item then self.sheetSel = nil return nil end
    else
        local char = self:currentChar()
        if char ~= sel.char or not char or char.inventory[sel.cell] ~= sel.item then self.sheetSel = nil return nil end
    end
    return sel
end

function M:footerButton()
    if self:columnEditor() then return nil end
    local sel = self:footerSubject()
    if not sel then return nil end
    -- A bound piece never leaves the grid, so it offers no verb at all.
    if sel.region == "grid" and Item.isBound(sel.item) then return nil end
    local label = "Equip"
    if sel.region == "grid" then label = (self:poolSource() == "pack") and "To bag" or "To stash" end
    local w = math.max(150, self.fonts.button:getWidth(label) + 48)
    return { x = W - PAD - w, y = FOOT_Y + (FOOT_H - 88) / 2, w = w, h = 88, label = label, sel = sel }
end

local function drawBack(hot)
    Theme.set(hot and Theme.accentAmber or Theme.ink)
    love.graphics.setLineWidth(3)
    local cx, cy = BACK.x + BACK.w / 2, BACK.y + BACK.h / 2
    love.graphics.line(cx + 6, cy - 13, cx - 7, cy, cx + 6, cy + 13)
    love.graphics.setLineWidth(1)
    Theme.set(Theme.hairline)
    love.graphics.line(BACK.w + 0.5, 0, BACK.w + 0.5, BAR_H)
end

local function bar(x, y, w, share, color)
    Theme.set(Theme.barTrack)
    love.graphics.rectangle("fill", x, y, w, 12, 2, 2)
    love.graphics.setColor(color)
    love.graphics.rectangle("fill", x, y, w * math.max(0, math.min(1, share)), 12, 2, 2)
end

local function pool(stats, key)
    local p = stats and stats[key]
    if type(p) ~= "table" then return 0, 1 end
    return p.current or p.max or 0, math.max(1, p.max or 1)
end

function M:drawSheetLeft()
    local char = self:currentChar()
    if not char then return end
    local f = self.fonts
    local x, y = PAD, BAR_H + 18
    love.graphics.setFont(f.name)
    Theme.set(Theme.ink)
    local name = char.name or "?"
    local role = self.declaredClassLabel and self.declaredClassLabel(char) or nil
    -- "Rowan, the Knight" while class change is live; the class then needs no line of its own.
    local Class = require("models.class")
    if not Class.CHANGE_PARKED then name, role = Class.titleOf(char), nil end
    love.graphics.print(name, x, y)
    local lv = char.level and ("Lv " .. char.level) or nil
    local line = (role and lv) and (role .. " · " .. lv) or role or lv
    if line then
        love.graphics.setFont(f.role)
        Theme.set(Theme.muted)
        love.graphics.print(line, x + f.name:getWidth(name) + 14, y + 8)
    end
    -- Health and mana, the two pools a kit change is weighed against.
    local by = y + 50
    love.graphics.setFont(f.label)
    Theme.set(Theme.muted)
    love.graphics.print("HP", x, by - 6)
    local hc, hm = pool(char.stats, "health")
    bar(x + 40, by, 180, hc / hm, { 0.239, 0.608, 0.380 })
    Theme.set(Theme.muted)
    love.graphics.print("MP", x + 240, by - 6)
    local mc, mm = pool(char.stats, "mana")
    bar(x + 282, by, 180, mc / mm, { 0.486, 0.302, 0.745 })

    -- What is held over the grid from outside it, and the piece looked at: the panel's own hints.
    local incoming
    if self.drag and self.drag.from == "pool" then
        incoming = self:dragItem()
    else
        local pi, pside = self:poolPicked()
        if pi then incoming = self:poolOf(pside):itemAt(pi) end
    end
    self.grid:setHeldItem(incoming)
    self.grid:setAuraHint(self:shownItem())
    self.grid:draw()

    -- The connector legend, one row: the marks are drawn on the cells themselves.
    local ly = self.grid.y + self.grid.gridH + 22
    love.graphics.setFont(f.small)
    local lx = x
    for _, row in ipairs({ { "aura", "Aura" }, { "boost", "Scales" }, { "requirement", "Needs met" } }) do
        local c = AdjacencyLinks.COLOR[row[1]]
        love.graphics.setColor(c[1], c[2], c[3])
        love.graphics.setLineWidth(3)
        love.graphics.line(lx, ly + 11, lx + 24, ly + 11)
        love.graphics.setLineWidth(1)
        Theme.set(Theme.muted)
        love.graphics.print(row[2], lx + 32, ly)
        lx = lx + 32 + f.small:getWidth(row[2]) + 28
    end
end

function M:drawSheetRight()
    local f = self.fonts
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", LEFT_W, TABS_Y, W - LEFT_W, TABS_H)
    Theme.set(Theme.hairline)
    love.graphics.line(LEFT_W, TABS_Y + TABS_H + 0.5, W, TABS_Y + TABS_H + 0.5)
    love.graphics.setFont(f.tab)
    for i, r in ipairs(self:sheetTabRects()) do
        local on = (i == self.sheetTab)
        local hot = InputMode.isMouse() and inside(r, self.mx, self.my)
        Theme.set((on or hot) and Theme.ink or Theme.muted)
        love.graphics.printf(r.label, r.x, r.y + (r.h - f.tab:getHeight()) / 2, r.w, "center")
        if on then
            Theme.set(Theme.accentAmber)
            love.graphics.rectangle("fill", r.x + 8, r.y + r.h - 3, r.w - 16, 3)
        end
    end

    if self.sheetClass then
        self:drawClassTab()
    elseif self.sheetStats then
        self:drawFocus()
    else
        love.graphics.setColor(1, 1, 1)
        self.pool:draw()
        self:drawSortButton()
        self:drawFilterButton()
        self:drawFilters()
        self:drawSortMenu()
    end

    -- The footer: the piece last looked at, and its verb.
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", LEFT_W, FOOT_Y, W - LEFT_W, FOOT_H)
    Theme.set(Theme.frame)
    love.graphics.line(LEFT_W, FOOT_Y + 0.5, W, FOOT_Y + 0.5)
    local b = self:footerButton()
    local sel = self.sheetSel
    if sel and sel.item then
        local tw = (b and b.x or W - PAD) - (LEFT_W + PAD) - 16
        love.graphics.setFont(f.foot)
        Theme.set(Theme.ink)
        love.graphics.print(Theme.ellipsize(sel.item.name or sel.item.id or "", f.foot, tw), LEFT_W + PAD, FOOT_Y + 22)
        love.graphics.setFont(f.line)
        Theme.set(Theme.muted)
        local kind = sel.item.type and (sel.item.type:sub(1, 1):upper() .. sel.item.type:sub(2)) or ""
        local qty = (sel.item.quantity or 1) > 1 and (" · x" .. sel.item.quantity) or ""
        local where = sel.region == "grid" and " · worn" or ""
        love.graphics.print(Theme.ellipsize(kind .. qty .. where, f.line, tw), LEFT_W + PAD, FOOT_Y + 64)
    else
        love.graphics.setFont(f.line)
        Theme.set(Theme.muted)
        love.graphics.print("Point at a piece to read it.", LEFT_W + PAD, FOOT_Y + (FOOT_H - f.line:getHeight()) / 2)
    end
    if b then
        local hot = InputMode.isMouse() and inside(b, self.mx, self.my)
        Theme.set(hot and Theme.accentAmber or Theme.frame)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
        love.graphics.setFont(f.button)
        Theme.set(Theme.ink)
        love.graphics.printf(b.label, b.x, b.y + (b.h - f.button:getHeight()) / 2, b.w, "center")
    end
end

-- ---------------------------------------------------------------------------
-- The Class tab: pick a root, or a discipline whose ranks are met
-- ---------------------------------------------------------------------------
local CLASS_COLS, CLASS_W, CLASS_H, CLASS_GAP = 4, 164, 78, 12
local CLASS_X = LEFT_W + PAD
local ROOTS_Y = TABS_Y + TABS_H + 44

-- The cards: the seven roots in two rows, then up to four disciplines of the body's current root (the
-- ones whose ranks need that root), each with its rect, whether it is current and whether it may be taken.
function M:classCards()
    local Class = require("models.class")
    local char = self:currentChar()
    if not char then return {}, nil end
    local current = require("models.growth").classOf(char)
    local roots = {}
    for id in pairs(Class.roots()) do roots[#roots + 1] = id end
    table.sort(roots, function(a, b) return (Class.displayName(a) or a) < (Class.displayName(b) or b) end)
    local cards = {}
    for i, id in ipairs(roots) do
        local c, r = (i - 1) % CLASS_COLS, math.floor((i - 1) / CLASS_COLS)
        cards[#cards + 1] = { id = id, open = true, current = id == current, rank = Class.classLevel(char, id),
            rect = { x = CLASS_X + c * (CLASS_W + CLASS_GAP), y = ROOTS_Y + r * (CLASS_H + CLASS_GAP), w = CLASS_W, h = CLASS_H } }
    end
    local home = Class.rootsOf(current)[1] or current
    local discs = {}
    for id, def in pairs(Class.defs) do
        if def.requires and def.requires[home] and def.playable ~= false then discs[#discs + 1] = id end
    end
    local function total(id)
        local n = 0
        for _, v in pairs(Class.defs[id].requires) do n = n + v end
        return n
    end
    table.sort(discs, function(a, b) if total(a) ~= total(b) then return total(a) < total(b) end return a < b end)
    local discY = ROOTS_Y + 2 * (CLASS_H + CLASS_GAP) + 34
    for i = 1, math.min(CLASS_COLS, #discs) do
        local id = discs[i]
        local need, open = {}, true
        for root, lvl in pairs(Class.defs[id].requires) do
            if Class.classLevel(char, root) < lvl then open = false end
            need[#need + 1] = (Class.displayName(root) or root) .. " " .. lvl
        end
        table.sort(need)
        cards[#cards + 1] = { id = id, disc = true, open = open or id == current, current = id == current,
            need = table.concat(need, " + "),
            rect = { x = CLASS_X + (i - 1) * (CLASS_W + CLASS_GAP), y = discY, w = CLASS_W, h = CLASS_H } }
    end
    return cards, discY
end

-- Make `id` the current body's class. Town only: underground the sheet reads but does not change it.
function M:pickClass(id)
    local Class = require("models.class")
    local char = self:currentChar()
    if not (char and id) then return end
    if self.player and require("models.player").packOpen(self.player) then
        self.message, self.messageOk = "A class is changed in town.", false
        return
    end
    if require("models.growth").classOf(char) == id then return end
    Class.grandfather(char) -- the class being left stays this body's
    char.unlocked = char.unlocked or {}
    char.unlocked[id] = true
    char.declaredClass = id
    self.message, self.messageOk = Class.titleOf(char), true
end

function M:drawClassTab()
    local f = self.fonts
    local cards, discY = self:classCards()
    love.graphics.setFont(f.line)
    Theme.set(Theme.muted)
    love.graphics.print("Classes", CLASS_X, ROOTS_Y - 32)
    if discY and #cards > 7 then love.graphics.print("Disciplines", CLASS_X, discY - 32) end
    self.classCursor = math.max(1, math.min(#cards, self.classCursor or 1))
    for i, c in ipairs(cards) do
        local r = c.rect
        local hot = InputMode.isMouse() and inside(r, self.mx, self.my)
        local focused = not InputMode.isMouse() and self.classCursor == i
        Theme.set(c.current and Theme.panel2 or Theme.panel)
        love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        Theme.set((c.current or (hot and c.open)) and Theme.accentAmber or Theme.frame)
        love.graphics.setLineWidth(2)
        if c.open then
            love.graphics.rectangle("line", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        else
            -- a shut discipline: a broken edge, read as "not yet"
            for k = 0, r.w - 8, 14 do love.graphics.line(r.x + k, r.y, r.x + k + 7, r.y) end
            for k = 0, r.w - 8, 14 do love.graphics.line(r.x + k, r.y + r.h, r.x + k + 7, r.y + r.h) end
            love.graphics.line(r.x, r.y, r.x, r.y + r.h)
            love.graphics.line(r.x + r.w, r.y, r.x + r.w, r.y + r.h)
        end
        if focused then
            Theme.set(Theme.cursor)
            love.graphics.setLineWidth(3)
            love.graphics.rectangle("line", r.x - 4, r.y - 4, r.w + 8, r.h + 8, Theme.R, Theme.R)
        end
        love.graphics.setLineWidth(1)
        love.graphics.setFont(f.tab)
        Theme.set(c.current and Theme.accentAmber or (c.open and Theme.ink or Theme.muted))
        love.graphics.print(Theme.ellipsize(require("models.class").displayName(c.id) or c.id, f.tab, r.w - 24), r.x + 12, r.y + 8)
        love.graphics.setFont(f.small)
        Theme.set(Theme.muted)
        local sub
        if c.disc then sub = c.current and "Current" or (c.open and "Open" or ("Needs " .. c.need))
        else sub = c.current and ("Current · rank " .. c.rank) or ("Rank " .. c.rank) end
        love.graphics.print(Theme.ellipsize(sub, f.small, r.w - 24), r.x + 12, r.y + r.h - 30)
    end
end

function M:draw()
    if self.sheetRoster and #self.sheetRoster ~= self.sheetRosterN then order(self) end
    Theme.drawMount(W, H)
    local f = self.fonts

    -- The bar.
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", 0, 0, W, BAR_H)
    Theme.set(Theme.frame)
    love.graphics.line(0, BAR_H + 0.5, W, BAR_H + 0.5)
    local held = self.holdOpen and self.holdOpen()
    if not held then drawBack(InputMode.isMouse() and inside(BACK, self.mx, self.my)) end
    love.graphics.setFont(f.title)
    Theme.set(Theme.ink)
    love.graphics.print(self.title or "", BACK.w + 20, (BAR_H - f.title:getHeight()) / 2)
    if #self.modes > 1 then
        love.graphics.setFont(f.tab)
        for _, m in ipairs(self.modes) do
            local r = self.segRects[m]
            local on = (self.mode == m)
            local hot = InputMode.isMouse() and inside(r, self.mx, self.my)
            Theme.set((on or hot) and Theme.ink or Theme.muted)
            love.graphics.printf(modeLabel(self, m), r.x, (BAR_H - f.tab:getHeight()) / 2, r.w, "center")
            if on then
                Theme.set(Theme.accentAmber)
                love.graphics.rectangle("fill", r.x + 8, BAR_H - 3, r.w - 16, 3)
            end
            if self:noteUnread(m) then require("ui.glyphs").unseenDot(r.x + r.w - 10, 18, 5) end
        end
    end
    local gold = self.player and (self.player.gold or 0)
    if gold then
        love.graphics.setFont(f.tab)
        Theme.set(Theme.accentAmber)
        local g = gold .. " gold"
        love.graphics.print(g, W - 24 - f.tab:getWidth(g), (BAR_H - f.tab:getHeight()) / 2)
    end

    local editor = self:columnEditor()
    if editor then
        editor:draw(self.focus == "editor")
    else
        Theme.set(Theme.hairline)
        love.graphics.line(LEFT_W + 0.5, BAR_H, LEFT_W + 0.5, TRAY_Y)
        self:drawSheetLeft()
        self:drawSheetRight()
        self:drawDebugToggle()
    end

    -- The company along the foot, Bench at its right.
    self.tray.right = benchLabel(self)
    self.tray:draw()
    if self.focus == "rail" and not InputMode.isMouse() then
        local rx, ry, rw, rh = self:railRect(self.railCursor)
        if rx then
            Theme.set(Theme.cursor)
            love.graphics.setLineWidth(3)
            love.graphics.rectangle("line", rx - 4, ry - 4, rw + 8, rh + 8, Theme.R, Theme.R)
            love.graphics.setLineWidth(1)
        end
    end

    if self.message then
        love.graphics.setFont(f.small)
        love.graphics.setColor(self.messageOk and 0.6 or 0.9, self.messageOk and 0.85 or 0.6,
            self.messageOk and 0.6 or 0.55)
        love.graphics.printf(self.message, LEFT_W + PAD, FOOT_Y - 30, W - LEFT_W - PAD * 2, "right")
    end
    self:drawDrag()
    if not self.drag and not self.itemDebug then self:drawActiveTooltip() end
    if self.quantityPopup then self.quantityPopup:draw() end
    if self.itemDebug then self.itemDebug:draw() end
    if self.note then self.note:draw() end
    if self.modal then self.modal:draw() end
    love.graphics.setColor(1, 1, 1)
end

local function overlayUp(self)
    return self.modal or self.note or self.itemDebug or self.quantityPopup
end

function M:mousepressed(x, y, button)
    if not overlayUp(self) and button == 1 then
        if inside(BACK, x, y) then self:close() return end
        local br = self.tray:rightRect()
        if br and inside(br, x, y) then nextPage(self) return end
        if not self:columnEditor() then
            for i, r in ipairs(self:sheetTabRects()) do
                if inside(r, x, y) then self:setSheetTab(i) return end
            end
            if self.sheetClass then
                for _, c in ipairs(self:classCards()) do
                    if inside(c.rect, x, y) then
                        if c.open then self:pickClass(c.id) end
                        return
                    end
                end
            end
            local b = self:footerButton()
            if b and inside(b, x, y) then
                local sel = b.sel
                if sel.region == "pool" then self:equipStashItem(sel.index, sel.side)
                else self:stowFromGrid(sel.cell) end
                return
            end
        end
    end
    return getmetatable(self).mousepressed(self, x, y, button)
end

function M:cursorKind(x, y)
    if not overlayUp(self) then
        if inside(BACK, x, y) or inside(self.tray:rightRect(), x, y) then return "hand" end
        if not self:columnEditor() then
            for _, r in ipairs(self:sheetTabRects()) do if inside(r, x, y) then return "hand" end end
            if self.sheetClass then
                for _, c in ipairs(self:classCards()) do if c.open and inside(c.rect, x, y) then return "hand" end end
            end
            if inside(self:footerButton(), x, y) then return "hand" end
        end
    end
    return getmetatable(self).cursorKind(self, x, y)
end

function M:mousemoved(x, y, ...)
    self.tray:mousemoved(x, y)
    return getmetatable(self).mousemoved(self, x, y, ...)
end

-- The Class tab's keys: the arrows walk the cards (four to a row), Enter or Space takes one. True when used.
function M:classKey(key)
    local cards = self:classCards()
    local n = #cards
    if n == 0 then return false end
    local i = math.max(1, math.min(n, self.classCursor or 1))
    if key == "left" then i = math.max(1, i - 1)
    elseif key == "right" then i = math.min(n, i + 1)
    elseif key == "up" then i = (i - CLASS_COLS >= 1) and i - CLASS_COLS or i
    elseif key == "down" then i = math.min(n, i + CLASS_COLS)
    elseif key == "return" or key == "space" or key == "kpenter" then
        local c = cards[i]
        if c and c.open then self:pickClass(c.id) end
        return true
    else return false end
    self.classCursor = i
    return true
end

function M:keypressed(key)
    if not overlayUp(self) and not self:columnEditor() then
        if key == "[" then return self:setSheetTab((self.sheetTab - 2) % #TYPE_TABS + 1) end
        if key == "]" then return self:setSheetTab(self.sheetTab % #TYPE_TABS + 1) end
        if self.sheetClass and self:classKey(key) then return end
    end
    return getmetatable(self).keypressed(self, key)
end

function M:gamepadpressed(joystick, button)
    if not overlayUp(self) and not self:columnEditor() and button == "back" then
        return self:setSheetTab(self.sheetTab % #TYPE_TABS + 1)
    end
    if not overlayUp(self) and not self:columnEditor() and self.sheetClass then
        local KEY = { dpleft = "left", dpright = "right", dpup = "up", dpdown = "down", a = "return" }
        if KEY[button] and self:classKey(KEY[button]) then return end
    end
    return getmetatable(self).gamepadpressed(self, joystick, button)
end

return Sheet
