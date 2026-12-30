-- WHERE TO START (2026-12-29, the author: "Upon defeating the boss, you can freely start on any unlocked
-- floor from the town"). Fifteen cards in five columns, one per floor of the rift, each naming its circle
-- and ground; a floor is open when the boss of the floor above it has fallen (FieldRun.openTo). Mouse,
-- keys and pad, as every panel.
local Scale = require("scale")
local Theme = require("ui.theme")
local InputMode = require("input_mode")
local Field = require("models.field")
local FieldView = require("ui.field_view")

local Panel = {}
Panel.__index = Panel

local COLS, ROWS = 5, 3
local CARD_W, CARD_H, GAP = 196, 132, 16
local W, H = Scale.WIDTH, Scale.HEIGHT

local GROUND = { forest = "Forest", cave = "Caves", swamp = "Swamp", desert = "Desert", volcanic = "Ashlands",
    tundra = "Tundra", spire = "Spire", underworld = "The Crown" }

local fonts
local function loadFonts()
    if fonts then return end
    fonts = { title = Theme.display(32), card = Theme.display(26), small = Theme.body(17), body = Theme.body(20) }
end

-- opts = { floors (how many), openTo (deepest open), circleName(F) -> string, onPick(F), onClose }
function Panel.new(opts)
    loadFonts()
    local self = setmetatable({}, Panel)
    self.floors = opts.floors or Field.FLOORS
    self.openTo = opts.openTo or 1
    self.circleName = opts.circleName or function() return "" end
    self.onPick, self.onClose = opts.onPick, opts.onClose
    self.focus = self.openTo
    local gw = COLS * CARD_W + (COLS - 1) * GAP
    local gh = ROWS * CARD_H + (ROWS - 1) * GAP
    self.box = { x = (W - gw) / 2 - 32, y = (H - gh) / 2 - 70, w = gw + 64, h = gh + 130 }
    self.back = { x = self.box.x + 16, y = self.box.y + 16, w = 96, h = 40 }
    self.cards = {}
    for F = 1, self.floors do
        local c, r = (F - 1) % COLS, math.floor((F - 1) / COLS)
        self.cards[F] = { x = (W - gw) / 2 + c * (CARD_W + GAP), y = self.box.y + 96 + r * (CARD_H + GAP),
            w = CARD_W, h = CARD_H }
    end
    return self
end

local function inside(r, x, y) return x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

function Panel:cardAt(x, y)
    for F, r in ipairs(self.cards) do if inside(r, x, y) then return F end end
end

function Panel:pick(F)
    if F and F <= self.openTo and self.onPick then self.onPick(F) end
end

function Panel:draw()
    local g = love.graphics
    g.setColor(0, 0, 0, 0.6)
    g.rectangle("fill", 0, 0, W, H)
    local b = self.box
    Theme.set(Theme.panel)
    g.rectangle("fill", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
    Theme.set(Theme.frame)
    g.setLineWidth(2)
    g.rectangle("line", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
    local mx, my = Scale.toGame(love.mouse.getPosition())
    -- Back, top-left
    local bk = self.back
    Theme.set(inside(bk, mx, my) and Theme.accentAmber or Theme.frame)
    g.rectangle("line", bk.x, bk.y, bk.w, bk.h, Theme.R, Theme.R)
    g.setFont(fonts.body)
    Theme.set(Theme.ink)
    g.printf("Back", bk.x, bk.y + 9, bk.w, "center")
    g.setFont(fonts.title)
    g.printf("Where to start", b.x, b.y + 20, b.w, "center")
    g.setFont(fonts.small)
    Theme.set(Theme.muted)
    g.printf("A floor opens when the boss above it falls. Every walk is fresh ground.", b.x, b.y + 62, b.w, "center")
    for F, r in ipairs(self.cards) do
        local open = F <= self.openTo
        local biome = Field.biomeOf(F)
        local pal = FieldView.PAL[biome] or FieldView.PAL.standIn
        local cr, cg, cb = FieldView.rgb(pal[1])
        local k = open and 1 or 0.35
        g.setColor(cr * k, cg * k, cb * k)
        g.rectangle("fill", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        local hot = InputMode.isMouse() and inside(r, mx, my)
        local focused = not InputMode.isMouse() and self.focus == F
        Theme.set((hot and open) and Theme.accentAmber or Theme.frame)
        g.setLineWidth(2)
        g.rectangle("line", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        if focused then
            Theme.set(Theme.cursor)
            g.setLineWidth(3)
            g.rectangle("line", r.x - 5, r.y - 5, r.w + 10, r.h + 10, Theme.R, Theme.R)
        end
        g.setFont(fonts.card)
        Theme.set(open and Theme.ink or Theme.muted)
        g.print(("Floor %d"):format(F), r.x + 14, r.y + 12)
        g.setFont(fonts.small)
        g.print(self.circleName(F) or "", r.x + 14, r.y + 52)
        Theme.set(Theme.muted)
        g.print(GROUND[biome] or biome, r.x + 14, r.y + 76)
        if not open then g.print("Shut", r.x + 14, r.y + r.h - 30)
        elseif F == self.openTo then
            Theme.set(Theme.accentAmber)
            g.print("Deepest open", r.x + 14, r.y + r.h - 30)
        end
    end
    g.setLineWidth(1)
    g.setColor(1, 1, 1)
end

function Panel:mousepressed(x, y, button)
    if button ~= 1 then return end
    if inside(self.back, x, y) then return self.onClose and self.onClose() end
    local F = self:cardAt(x, y)
    if F then return self:pick(F) end
    if not inside(self.box, x, y) and self.onClose then self.onClose() end
end

function Panel:move(dx, dy)
    local F = self.focus + dx + dy * COLS
    if F >= 1 and F <= self.floors then self.focus = F end
end

function Panel:keypressed(key)
    if key == "left" or key == "a" then self:move(-1, 0)
    elseif key == "right" or key == "d" then self:move(1, 0)
    elseif key == "up" or key == "w" then self:move(0, -1)
    elseif key == "down" or key == "s" then self:move(0, 1)
    elseif key == "return" or key == "space" or key == "kpenter" then self:pick(self.focus)
    elseif key == "escape" or key == "backspace" then if self.onClose then self.onClose() end end
end

function Panel:gamepadpressed(_, button)
    if button == "dpleft" then self:move(-1, 0)
    elseif button == "dpright" then self:move(1, 0)
    elseif button == "dpup" then self:move(0, -1)
    elseif button == "dpdown" then self:move(0, 1)
    elseif button == "a" then self:pick(self.focus)
    elseif button == "b" then if self.onClose then self.onClose() end end
end

function Panel:cursorKind(x, y)
    local F = self:cardAt(x, y)
    if (F and F <= self.openTo) or inside(self.back, x, y) then return "hand" end
    return "arrow"
end

return Panel
