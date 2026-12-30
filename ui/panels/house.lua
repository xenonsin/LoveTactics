-- THE HOUSE SHEET: one screen per house, a tab for every room behind its door (2026-12-24).
--
-- The author's canvas (SheetHouse) drew a house as its name and a row of tabs across the top, the room
-- under them and the company along the foot. It replaces the desk scene, which asked the same question
-- -- which room? -- as a menu of lines at the bottom of the screen, and made walking from the shelf to
-- the forge four presses: close, the desk, a line, the room.
--
-- THE TABS ARE THE ROOMS, read off models/counter.lua's Counter.rooms -- the same call the desk's
-- `offer` predicate read, so a tab and the card out on the plaza cannot disagree. A SHOP room spreads
-- over its own modes: the Bastion reads `Shelf · Sell · Forge`, not `Shelf · Forge` with a Buy/Sell
-- switch inside the first. The house therefore owns the bar the shop used to draw (Back, name, tabs,
-- purse) and hands the shop `embedded = true` so it draws only what is under it.
--
-- A ROOM THAT IS NOT A SHOP is still the modal it always was: a centred box with its own title. It is
-- drawn under the house's bar, nudged down when its box would reach under it, and its own close (X,
-- Esc, B) leaves the house the way Back does.
--
-- THIS PANEL BUILDS NO ROOM ITSELF. `makeRoom(room, onClose)` is the host's (states/hub.lua's newPanel),
-- because only the host knows what a room's panel has to be handed -- the same split Counter.open made.

local Scale = require("scale")
local Theme = require("ui.theme")
local Glyphs = require("ui.glyphs")
local Vendor = require("models.vendor")
local Sound = require("models.sound")
local InputMode = require("input_mode")

local House = {}
House.__index = House

House.BAR_H = 72
local BACK = { x = 0, y = 0, w = 72, h = 72 }
local TAB_PAD = 28

-- The short name a room goes by on a tab and on its house's card (states/hub.lua reads this too).
-- Who keeps each house, by building id: the bar's lead word in the free-roam town (models/offer.lua's
-- FIELD_TOWN), named for what the keeper does there now.
House.KEEPER_ROLE = {
    bastion = "Smith", cathedral = "Priest", undercroft = "Merchant", alchemist = "Reader",
    hunters_lodge = "Host", arcanum = "Scholar", colosseum = "Arena Master",
}

House.ROOM_LABEL = {
    shelf = "Shelf", counter = "Market", forge = "Forge", mend = "Mend", lift = "Lift", bless = "Bless", read = "Read a find",
    supper = "Supper", hire = "Hire", bestiary = "Bestiary", study = "Study", duel = "Duel",
}

local function pointIn(r, x, y)
    return r ~= nil and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h
end

-- opts: { visit, title, player, makeRoom(room, onClose) -> panel, beforeRoom(room, go)? }
function House.new(opts)
    local self = setmetatable({}, House)
    self.visit = opts.visit
    self.title = opts.title or "House"
    -- THE KEEPER'S ROLE leads the bar in the free-roam town ("Smith", then "The Bastion" quieter), where a
    -- house is the person who works in it (2026-12-29, the author: "All the former vendors become NPCs").
    self.role = opts.role
    self.player = opts.player
    self.makeRoom = opts.makeRoom
    self.beforeRoom = opts.beforeRoom
    self.titleFont = Theme.display(28)
    self.tabFont = Theme.body(26)
    self.goldFont = Theme.display(26)
    self.smallFont = Theme.body(18)
    self.tabIndex = 1
    self:rebuildTabs()
    return self
end

-- Open the first room. Separate from new() because opening a room may put something over the sheet
-- (the injury window, through beforeRoom), and that needs the sheet already on screen to come back to.
function House:start()
    self:openTab(1)
    return self
end

-- One tab per room, a shop room spread over its modes. A house with two shops (the Undercroft: the
-- town's counter and the fence's own shelf) gets one Sell tab, on the first: selling is to the house,
-- and two tabs that took the same stash for the same price would be one control drawn twice.
function House:rebuildTabs()
    local tabs, sold = {}, false
    for _, room in ipairs(self.visit.rooms()) do
        local label = House.ROOM_LABEL[room.answer] or room.answer
        if room.panel == "shop" then
            tabs[#tabs + 1] = { label = label, room = room, mode = "buy", news = room.news }
            if not sold then
                sold = true
                tabs[#tabs + 1] = { label = "Sell", room = room, mode = "sell" }
            end
            local def = Vendor.get(room.vendor) or {}
            if def.service then
                tabs[#tabs + 1] = { label = def.service.label or "Service", room = room, mode = def.service.id }
            end
        else
            tabs[#tabs + 1] = { label = label, room = room, news = room.news }
        end
    end
    self.tabs = tabs
    self:layoutTabs()
    -- Keep the player on the room they were in when the list moved under them.
    if self.current then
        for i, t in ipairs(tabs) do
            if t.room.answer == self.current.room.answer and t.mode == self.current.mode then
                self.tabIndex = i
                return
            end
        end
        self.tabIndex = math.min(self.tabIndex, math.max(1, #tabs))
    end
end

function House:layoutTabs()
    love.graphics.setFont(self.tabFont)
    local nameW = math.min(self.titleFont:getWidth(self.role or self.title), 300)
    if self.role then nameW = nameW + 12 + math.min(self.tabFont:getWidth(self.title), 220) end
    local x = BACK.w + 16 + nameW + 24
    for _, t in ipairs(self.tabs) do
        local w = self.tabFont:getWidth(t.label) + TAB_PAD * 2
        t.rect = { x = x, y = 0, w = w, h = House.BAR_H }
        x = x + w
    end
end

-- Build (or reuse) the room under tab `i`. Switching between two tabs of one shop keeps the panel and
-- changes its mode; any other switch builds the room fresh, so what it shows is today's.
function House:openTab(i)
    local tab = self.tabs[i]
    if not tab then self.room, self.current = nil, nil return end
    self.tabIndex = i
    local same = self.current and self.room and self.current.room.answer == tab.room.answer
    self.current = tab
    if not same then
        self.room = nil
        local function go()
            self.room = self.makeRoom(tab.room, function() self:requestLeave() end, tab.room.panel == "shop")
            if self.room and self.room.setMode and tab.mode then self.room:setMode(tab.mode) end
            if self.room then
                self.room.onCycleTab = function(delta) self:cycleTab(delta) end
                -- Back is the way out of the house; the room's own X would be a second one.
                if self.room.closeButton then self.room.closeButton.hidden = true end
            end
        end
        if self.beforeRoom then self.beforeRoom(tab.room, go) else go() end
    elseif tab.mode and self.room.setMode then
        self.room:setMode(tab.mode)
    end
end

-- Move to tab `i`, telling the visit the room behind the old one was left (an `introAfter` scene may
-- be waiting on exactly that).
function House:switchTo(i)
    if i == self.tabIndex or not self.tabs[i] then return end
    local from = self.current
    local leavingRoom = from and from.room.answer ~= self.tabs[i].room.answer
    Sound.play("ui.move")
    if not leavingRoom then return self:openTab(i) end
    local target = self.tabs[i]
    self.visit.leftRoom(from.room.answer, function(played)
        if played then self:rebuildTabs() end
        for j, t in ipairs(self.tabs) do
            if t.room.answer == target.room.answer and t.mode == target.mode then return self:openTab(j) end
        end
        self:openTab(math.min(self.tabIndex, #self.tabs))
    end)
end

function House:cycleTab(delta)
    local n = #self.tabs
    if n < 2 then return end
    self:switchTo((self.tabIndex - 1 + delta) % n + 1)
end

-- Back, Esc, B, or the room's own close. The first morning holds the company at the mending, so the way
-- out is refused until the bone is set -- and a room whose scene waits on it plays that scene first and
-- leaves the player on the sheet, now with the rooms the scene opened.
function House:requestLeave()
    local answer = self.current and self.current.room.answer
    self.visit.leftRoom(answer, function(played)
        if played or self.visit.held() then
            if not played then Sound.play("ui.cancel") end
            self.current = nil
            self:rebuildTabs()
            self:openTab(math.min(self.tabIndex, math.max(1, #self.tabs)))
            return
        end
        Sound.play("ui.cancel")
        self.visit.leave()
    end)
end

-- How far a modal room is nudged down so its box clears the bar.
function House:roomOffset()
    local r = self.room
    if not r or self.current.room.panel == "shop" then return 0 end
    local top = r.boxY or (House.BAR_H + 8)
    return math.max(0, House.BAR_H + 8 - top)
end

function House:update(dt)
    if self.room and self.room.update then self.room:update(dt) end
end

function House:draw()
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", 0, 0, Scale.WIDTH, Scale.HEIGHT)
    local dy = self:roomOffset()
    if self.room then
        love.graphics.push()
        love.graphics.translate(0, dy)
        self.room:draw()
        love.graphics.pop()
    end
    -- The sheet a shop opens over itself (a body's company sheet) covers the bar too, so the bar is not
    -- drawn while one is up.
    if self.room and self.room.sheet then return end
    self:drawBar()
end

function House:drawBar()
    local W, H = Scale.WIDTH, House.BAR_H
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", 0, 0, W, H)
    Theme.set(Theme.frame, 0.8)
    love.graphics.line(0, H, W, H)

    -- Back, top-left, as on every screen.
    local hot = InputMode.isMouse() and pointIn(BACK, self.mx or -1, self.my or -1)
    Theme.set(hot and Theme.panel or Theme.panel2)
    love.graphics.rectangle("fill", BACK.x, BACK.y, BACK.w, BACK.h)
    Theme.set(Theme.hairline)
    love.graphics.line(BACK.x + BACK.w + 0.5, 0, BACK.x + BACK.w + 0.5, H)
    Theme.set(self.visit.held() and Theme.muted or Theme.ink)
    love.graphics.setLineWidth(3)
    local cx, cy = BACK.w / 2, H / 2
    love.graphics.line(cx + 6, cy - 12, cx - 6, cy, cx + 6, cy + 12)
    love.graphics.setLineWidth(1)

    love.graphics.setFont(self.titleFont)
    Theme.set(Theme.ink)
    local lead = self.role or self.title
    love.graphics.print(Theme.ellipsize(lead, self.titleFont, 300), BACK.w + 16,
        H / 2 - self.titleFont:getHeight() / 2)
    if self.role then
        local rx = BACK.w + 16 + math.min(self.titleFont:getWidth(lead), 300) + 12
        love.graphics.setFont(self.tabFont)
        Theme.set(Theme.muted)
        love.graphics.print(Theme.ellipsize(self.title, self.tabFont, 220), rx, H / 2 - self.tabFont:getHeight() / 2)
    end

    love.graphics.setFont(self.tabFont)
    for i, t in ipairs(self.tabs) do
        local r = t.rect
        local active = i == self.tabIndex
        local over = InputMode.isMouse() and pointIn(r, self.mx or -1, self.my or -1)
        Theme.set((active or over) and Theme.ink or Theme.muted)
        love.graphics.print(t.label, r.x + TAB_PAD, H / 2 - self.tabFont:getHeight() / 2)
        if active then
            Theme.set(Theme.accentAmber)
            love.graphics.rectangle("fill", r.x, H - 3, r.w, 3)
        end
        if t.news then Glyphs.unseenDot(r.x + r.w - 16, 20, 6) end
    end

    -- The purse hard right, and under it how deep this house's shelf goes when a shelf is showing.
    local right = W - 24
    love.graphics.setFont(self.goldFont)
    Theme.set(Theme.accentAmber)
    local gold = (self.player and self.player.gold or 0) .. " gold"
    local rung = self.room and self.current and self.current.room.panel == "shop" and self.room.shelfRung
    local def = self.current and Vendor.get(self.current.room.vendor) or {}
    local showRung = rung and def.class and def.sells ~= false
    love.graphics.print(gold, right - self.goldFont:getWidth(gold),
        showRung and 6 or (H / 2 - self.goldFont:getHeight() / 2))
    if showRung then
        love.graphics.setFont(self.smallFont)
        Theme.set(Theme.muted)
        local line = rung .. " quest" .. (rung == 1 and "" or "s") .. " completed"
        love.graphics.print(line, right - self.smallFont:getWidth(line), 44)
    end
    love.graphics.setColor(1, 1, 1)
end

-- ---------------------------------------------------------------------------
-- Input: the bar first, then the room (pointer y moved by the room's nudge)
-- ---------------------------------------------------------------------------

local function sheetUp(self) return self.room and self.room.sheet end

function House:mousemoved(x, y, dx, dy)
    self.mx, self.my = x, y
    if self.room and self.room.mousemoved then self.room:mousemoved(x, y - self:roomOffset(), dx, dy) end
end

function House:cursorKind(x, y)
    if not sheetUp(self) and y <= House.BAR_H then
        if pointIn(BACK, x, y) then return "hand" end
        for _, t in ipairs(self.tabs) do if pointIn(t.rect, x, y) then return "hand" end end
        return "arrow"
    end
    if self.room and self.room.cursorKind then return self.room:cursorKind(x, y - self:roomOffset()) end
    return "arrow"
end

function House:mousepressed(x, y, button)
    if not sheetUp(self) and y <= House.BAR_H then
        if button ~= 1 then return end
        if pointIn(BACK, x, y) then return self:requestLeave() end
        for i, t in ipairs(self.tabs) do
            if pointIn(t.rect, x, y) then return self:switchTo(i) end
        end
        return
    end
    if self.room and self.room.mousepressed then self.room:mousepressed(x, y - self:roomOffset(), button) end
end

function House:mousereleased(x, y, button)
    if self.room and self.room.mousereleased then self.room:mousereleased(x, y - self:roomOffset(), button) end
end

function House:wheelmoved(dx, dy)
    if self.room and self.room.wheelmoved then self.room:wheelmoved(dx, dy) end
end

function House:textinput(t)
    if self.room and self.room.textinput then self.room:textinput(t) end
end

-- Tab and the shoulders walk the tabs. A room that has tabs of its own (the shop's modes, the forge's
-- benches) takes them and hands the step back through `onCycleTab`, so an open dropdown inside it can
-- still swallow Tab first; a room with none never sees them.
function House:keypressed(key)
    if self.room and not self.room.cycleMode and key == "tab" and not sheetUp(self) then
        return self:cycleTab(1)
    end
    if self.room and self.room.keypressed then return self.room:keypressed(key) end
    if key == "escape" then self:requestLeave() end
end

function House:gamepadpressed(joystick, button)
    if self.room and not self.room.cycleMode and not sheetUp(self) then
        if button == "leftshoulder" then return self:cycleTab(-1) end
        if button == "rightshoulder" then return self:cycleTab(1) end
    end
    if self.room and self.room.gamepadpressed then return self.room:gamepadpressed(joystick, button) end
    if button == "b" then self:requestLeave() end
end

return House
