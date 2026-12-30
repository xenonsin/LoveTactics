-- THE BLESSING: the Cathedral's room that puts a blessing on a piece for gold (models/blessing.lua), the
-- mirror of the Rite next door (ui/panels/rite.lua), which takes a hex off. Same box, same keeper pane,
-- same rows: one per piece the company could have blessed, priced on the right, gone when the purse is
-- short (a control appears only where it is legal).
local CloseButton = require("ui.close_button")
local Blessing = require("models.blessing")
local Keeper = require("ui.keeper")
local Menu = require("ui.menu")
local Scale = require("scale")
local InputMode = require("input_mode")
local Theme = require("ui.theme")
local Sound = require("models.sound")

local Bless = {}
Bless.__index = Bless

local BOX_W, BOX_H = 960, 420
local ROW_W, ROW_H = 600, 40
local PAD = 24
local ROWS_TOP = 120
local FOOTER_H = 52

function Bless.new(opts)
    opts = opts or {}
    local self = setmetatable({}, Bless)
    self.player = opts.player
    self.onClose = opts.onClose
    self.vendorId = opts.vendor
    self.titleFont = Theme.display(30)
    self.bodyFont = Theme.body(17)
    self.rowFont = Theme.body(18)
    self.boxX = Scale.WIDTH / 2 - BOX_W / 2
    self.boxY = Scale.HEIGHT / 2 - BOX_H / 2
    self.keeperX = self.boxX + PAD
    self.keeperY = self.boxY + 64
    self.keeperH = BOX_H - 64 - PAD
    self.colX = self.keeperX + Keeper.W + PAD
    self.colW = self.boxX + BOX_W - PAD - self.colX
    self.closeButton = CloseButton.new(self.boxX + BOX_W, self.boxY)
    self:rebuild()
    return self
end

local function pieceLabel(entry)
    local name = entry.item.name or "that piece"
    if entry.char then return (entry.char.name or entry.char.id) .. "'s " .. (name:gsub("^The ", "")) end
    return name
end

function Bless:rebuild()
    local p = self.player
    local items = {}
    if (p and p.gold or 0) >= Blessing.PRICE then
        for _, entry in ipairs(Blessing.kit(p)) do
            local item = entry.item
            items[#items + 1] = {
                label = "Bless " .. pieceLabel(entry),
                value = string.format("%dg", Blessing.PRICE),
                action = function()
                    local id = Blessing.buy(p, item)
                    if id then
                        Sound.play("ui.confirm")
                        self.last = string.format("%s: %s", item.name or "The piece", Blessing.name(item))
                    end
                    self:rebuild()
                end,
            }
        end
    end
    self.items = items
    self.menu = #items > 0 and Menu.new(items, {
        buttonWidth = ROW_W, buttonHeight = ROW_H, spacing = 8,
        startY = self.boxY + ROWS_TOP,
        centerX = self.colX + self.colW / 2,
        font = self.rowFont,
        maxVisible = math.max(2, math.floor((BOX_H - ROWS_TOP - FOOTER_H - 24 + 8) / (ROW_H + 8))),
    }) or nil
end

function Bless:close() if self.onClose then self.onClose() end end
function Bless:update(dt) if self.menu then self.menu:update(dt) end end

function Bless:draw()
    love.graphics.setColor(0, 0, 0, 0.6)
    love.graphics.rectangle("fill", 0, 0, Scale.WIDTH, Scale.HEIGHT)
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", self.boxX, self.boxY, BOX_W, BOX_H, Theme.R, Theme.R)
    Theme.set(Theme.frame)
    love.graphics.rectangle("line", self.boxX, self.boxY, BOX_W, BOX_H, Theme.R, Theme.R)
    love.graphics.setFont(self.titleFont)
    Theme.set(Theme.accentAmber)
    love.graphics.printf("The Blessing", self.colX, self.boxY + 26, self.colW, "center")
    love.graphics.setFont(self.bodyFont)
    Theme.set(Theme.muted)
    love.graphics.printf(string.format("%dg", (self.player and self.player.gold) or 0),
        self.boxX, self.boxY + 66, BOX_W - 24, "right")
    Keeper.draw(self.vendorId, self.keeperX, self.keeperY, Keeper.W, self.keeperH, {
        nameFont = self.bodyFont, title = "The Blessing", line = false })
    if self.menu then
        self.menu:draw()
    else
        Theme.set(Theme.ink)
        local why = ((self.player and self.player.gold or 0) < Blessing.PRICE)
            and string.format("A blessing costs %dg.", Blessing.PRICE)
            or "Nothing you carry can take a blessing."
        love.graphics.printf(why, self.colX, self.boxY + 150, self.colW, "center")
    end
    if self.last then
        Theme.set(Theme.accentAmber)
        love.graphics.printf(self.last, self.colX, self.boxY + BOX_H - 60, self.colW, "center")
    end
    Theme.set(Theme.muted)
    love.graphics.setFont(self.bodyFont)
    love.graphics.printf((self.closeButton.hidden and InputMode.pick("B to leave", "Tap Back to leave", "Back, or Esc to leave")
        or InputMode.pick("B to close", "Tap X to close", "Click X, or Esc to close")),
        self.colX, self.boxY + BOX_H - 34, self.colW, "center")
    self.closeButton:draw()
    love.graphics.setColor(1, 1, 1)
end

local function isInsideBox(self, x, y)
    return x >= self.boxX and x <= self.boxX + BOX_W and y >= self.boxY and y <= self.boxY + BOX_H
end

function Bless:mousemoved(x, y)
    self.closeButton:mousemoved(x, y)
    if self.menu then self.menu:mousemoved(x, y) end
end

function Bless:cursorKind(x, y)
    if self.closeButton:contains(x, y) then return "hand" end
    if self.menu and self.menu.cursorKind then return self.menu:cursorKind(x, y) end
    return "arrow"
end

function Bless:mousepressed(x, y, button)
    if button ~= 1 then return end
    if self.closeButton:mousepressed(x, y, button)
        or (not self.closeButton.hidden and not isInsideBox(self, x, y)) then
        self:close()
        return
    end
    if self.menu then self.menu:mousepressed(x, y, button) end
end

function Bless:keypressed(key)
    if key == "escape" then self:close(); return end
    if self.menu then self.menu:keypressed(key) end
end

function Bless:gamepadpressed(joystick, button)
    if button == "b" then self:close(); return end
    if self.menu then self.menu:gamepadpressed(joystick, button) end
end

return Bless
