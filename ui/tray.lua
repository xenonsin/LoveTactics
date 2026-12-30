-- THE TRAY: the company along the foot of a screen, one chip per body, and a right-hand slot the screen
-- owns (the author's minimal-UI canvas, 2026-12-24: "One tray, 96 tall, mounted at the bottom of Town,
-- the Sheets, Delve, Pick and Reveal").
--
--   * A chip is a face, a name, a health line, a mana line under it (2026-12-28, the author: "Party strip
--     should also display the mana") and a TAG -- the one line a screen writes on a body:
--     "Injured" in town, "Can't wear" or "Strike 4 -> 10" while a ware is held at a counter. With no tag
--     the line reads the body's health.
--   * Pressing a chip is the screen's to decide (`onChip`): in town it opens the company on that body, at
--     a counter with a ware held it hands the ware over.
--   * The right-hand slot is the screen's: Loadout in the rift, Bench in town, nothing at a counter.
--
-- Battle has no tray: its turn order already lists the party.
--
-- Pure layout and drawing over whatever `members()` answers, so it owns no state and cannot disagree with
-- the company it shows (the same rule ui/expedition_picker.lua keeps). Three inputs: the mouse presses a
-- chip; a screen that wants keys or a pad drives `select`/`press` itself, because what a chip DOES is the
-- screen's and so is where its cursor goes.

local Character = require("models.character")
local Colors = require("ui.colors")
local Scale = require("scale")
local Theme = require("ui.theme")

local Tray = {}
Tray.__index = Tray

Tray.H = 96
local CHIP_W, CHIP_H = 232, 80
local GAP = 12
local PAD = 24
local FACE = 60

local GREEN = { 0.239, 0.608, 0.380 }
local AMBER = { 0.839, 0.651, 0.216 }

-- opts:
--   members()          the bodies, in seat order (at most four are drawn)
--   right, onRight     the right-hand slot's label and press; no label, no slot
--   rightMark          "grid" draws the Loadout mark before the label
--   onChip(i, char)    a chip pressed
--   tag(i, char)       -> text, color: the chip's one line, or nil for the health reading
--   selected()         -> the seat to ring gold, or nil
function Tray.new(opts)
    opts = opts or {}
    local self = setmetatable({}, Tray)
    self.members = opts.members or function() return {} end
    self.right, self.onRight, self.rightMark = opts.right, opts.onRight, opts.rightMark
    self.onChip, self.tag, self.selected = opts.onChip, opts.tag, opts.selected
    self.y = Scale.HEIGHT - Tray.H
    self.nameFont = Theme.body(24)
    self.tagFont = Theme.body(22)
    self.hover = nil
    return self
end

function Tray:chipRect(i)
    return { x = PAD + (i - 1) * (CHIP_W + GAP), y = self.y + (Tray.H - CHIP_H) / 2, w = CHIP_W, h = CHIP_H }
end

function Tray:rightRect()
    if not self.right or self.right == "" then return nil end
    local w = math.max(150, self.nameFont:getWidth(self.right) + 44 + (self.rightMark and 38 or 0))
    return { x = Scale.WIDTH - PAD - w, y = self.y + (Tray.H - CHIP_H) / 2, w = w, h = CHIP_H }
end

local function inside(r, x, y) return r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

function Tray:contains(x, y) return y >= self.y end

-- The seat under a point, and its body; or nil.
function Tray:chipAt(x, y)
    local list = self.members()
    for i = 1, math.min(4, #list) do
        if inside(self:chipRect(i), x, y) then return i, list[i] end
    end
    return nil
end

function Tray:mousemoved(x, y)
    self.hover = nil
    if inside(self:rightRect(), x, y) then self.hover = "right" return end
    local i = self:chipAt(x, y)
    if i then self.hover = i end
end

-- True when the press landed on the tray (a chip, the right slot, or the band itself), so a host knows
-- not to pass it on.
function Tray:mousepressed(x, y, button)
    if button ~= 1 or not self:contains(x, y) then return false end
    if inside(self:rightRect(), x, y) then
        if self.onRight then self.onRight() end
        return true
    end
    local i, char = self:chipAt(x, y)
    if i and self.onChip then self.onChip(i, char) end
    return true
end

function Tray:isHot(x, y)
    return inside(self:rightRect(), x, y) or self:chipAt(x, y) ~= nil
end

local function drawFace(char, x, y)
    Theme.set(Theme.mount)
    love.graphics.rectangle("fill", x, y, FACE, FACE, Theme.R, Theme.R)
    local sprite = char and Character.spriteOf(char)
    if type(sprite) == "userdata" then
        love.graphics.setColor(1, 1, 1)
        local sw, sh = sprite:getDimensions()
        local s = math.min(FACE / sw, FACE / sh) * 0.86
        love.graphics.draw(sprite, x + FACE / 2, y + FACE / 2, 0, s, s, sw / 2, sh / 2)
    else
        -- A head and shoulders, the stand-in for a face not yet drawn.
        love.graphics.setColor(0.275, 0.463, 0.776)
        love.graphics.setLineWidth(3)
        love.graphics.circle("line", x + FACE / 2, y + 22, 8)
        love.graphics.arc("line", "open", x + FACE / 2, y + 56, 18, math.pi, 2 * math.pi)
        love.graphics.setLineWidth(1)
    end
end

-- The Loadout mark: four squares.
function Tray.drawGrid(x, y, s, color)
    love.graphics.setColor(color or Theme.cursor)
    love.graphics.setLineWidth(3)
    local g = s * 0.18
    local c = (s - g) / 2
    for gy = 0, 1 do
        for gx = 0, 1 do
            love.graphics.rectangle("line", x + gx * (c + g), y + gy * (c + g), c, c, 2, 2)
        end
    end
    love.graphics.setLineWidth(1)
end

function Tray:draw()
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", 0, self.y, Scale.WIDTH, Tray.H)
    Theme.set(Theme.frame)
    love.graphics.line(0, self.y + 0.5, Scale.WIDTH, self.y + 0.5)

    local list = self.members()
    local sel = self.selected and self.selected()
    for i = 1, math.min(4, #list) do
        local char, r = list[i], self:chipRect(i)
        Theme.set(Theme.slot)
        love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        if sel == i then Theme.set(Theme.accentAmber)
        elseif self.hover == i then Theme.set(Theme.frame)
        else Theme.set(Theme.hairline) end
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
        drawFace(char, r.x + 8, r.y + (r.h - FACE) / 2)

        local tx, tw = r.x + 8 + FACE + 12, r.w - FACE - 32
        love.graphics.setFont(self.nameFont)
        Theme.set(Theme.ink)
        love.graphics.print(Theme.ellipsize(require("models.class").titleOf(char), self.nameFont, tw), tx, r.y + 6)
        local hp = char.stats and char.stats.health
        local cur, max = 0, 1
        if type(hp) == "table" then cur, max = hp.current or hp.max or 0, math.max(1, hp.max or 1) end
        local share = math.max(0, math.min(1, cur / max))
        Theme.set(Theme.barTrack)
        love.graphics.rectangle("fill", tx, r.y + 34, tw, 8, 2, 2)
        love.graphics.setColor(share < 0.5 and AMBER or GREEN)
        love.graphics.rectangle("fill", tx, r.y + 34, tw * share, 8, 2, 2)
        -- The mana line, in the pool's own purple (ui/colors.lua), for a body that has a pool.
        local mp = char.stats and char.stats.mana
        local mcur, mmax
        if type(mp) == "table" and (mp.max or 0) > 0 then
            mcur, mmax = mp.current or mp.max, mp.max
            Theme.set(Theme.barTrack)
            love.graphics.rectangle("fill", tx, r.y + 45, tw, 6, 2, 2)
            love.graphics.setColor(Colors.MANA)
            love.graphics.rectangle("fill", tx, r.y + 45, tw * math.max(0, math.min(1, mcur / mmax)), 6, 2, 2)
        end
        local text, color = nil, nil
        if self.tag then text, color = self.tag(i, char) end
        love.graphics.setFont(self.tagFont)
        local ty = r.y + 52
        if text and text ~= "" then
            love.graphics.setColor(color or Theme.accentAmber)
            love.graphics.print(Theme.ellipsize(text, self.tagFont, tw), tx, ty)
        else
            -- No tag: the two readings, health then mana in its colour.
            local hpText = ("%d/%d"):format(cur, max)
            Theme.set(Theme.muted)
            love.graphics.print(hpText, tx, ty)
            if mcur then
                local mx = tx + self.tagFont:getWidth(hpText) + 14
                love.graphics.setColor(Colors.MANA)
                love.graphics.print(Theme.ellipsize(("%d/%d"):format(mcur, mmax), self.tagFont, tx + tw - mx), mx, ty)
            end
        end
    end

    local rr = self:rightRect()
    if rr then
        Theme.set(self.hover == "right" and Theme.accentAmber or Theme.frame)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", rr.x, rr.y, rr.w, rr.h, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
        love.graphics.setFont(self.nameFont)
        local lx = rr.x + 22
        if self.rightMark == "grid" then
            Tray.drawGrid(lx, rr.y + rr.h / 2 - 13, 26)
            lx = lx + 38
        end
        Theme.set(Theme.ink)
        love.graphics.print(self.right, lx, rr.y + rr.h / 2 - self.nameFont:getHeight() / 2)
    end
    love.graphics.setColor(1, 1, 1)
end

return Tray
