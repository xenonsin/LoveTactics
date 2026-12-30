-- QUICK DELVE: the pick screen for the no-persistence test run (models/quick_delve.lua).
--
-- Laid out like the Campfire Run's camp (states/rogue.lua): the cast sits in a ring around a fire, and the
-- company is the PARTY STRIP along the foot (ui/tray.lua) -- the same strip every delve screen wears.
-- Press a body at the fire to seat it in the strip, press a chip to send it back to the fire, and press
-- Descend (the strip's right-hand slot) to go down with whoever is seated. The rift's screen
-- (states/delve.lua, untouched) leaves for the city when a run ends; State.reroute catches that and lands
-- here, with the result under the title. Nothing is saved.
--
-- Three inputs: the mouse presses tokens, chips and buttons; arrows / d-pad move a focus ring over the same
-- targets; Enter / A acts on it; Esc / B leaves.
local State = require("states")
local Scale = require("scale")
local InputMode = require("input_mode")
local Theme = require("ui.theme")
local Tray = require("ui.tray")
local Character = require("models.character")
local Player = require("models.player")
local QuickDelve = require("models.quick_delve")

local qd = {}

local W, H = Scale.WIDTH, Scale.HEIGHT
local FIRE_X, FIRE_Y = W / 2, 330
local RING_RX, RING_RY = 430, 165
local TOKEN = 78
local BACK = { x = 24, y = 24, w = 120, h = 44 }

local fonts
local function loadFonts()
    fonts = fonts or {
        title = Theme.display(40),
        body = Theme.body(18),
        small = Theme.body(15),
        card = Theme.display(22),
    }
end

qd.seats = qd.seats or {}   -- ids in seat order; kept across runs so a retry is one press
qd.last = nil               -- the player of the run that just ended, for its result
qd.note = nil
qd.time = 0

local cast       -- id -> a level-1 body, for drawing
local tray
local focus = 1
local mouse = { x = -1, y = -1 }

local function seatOf(id)
    for i, s in ipairs(qd.seats) do if s == id then return i end end
end

local function members()
    local out = {}
    for _, id in ipairs(qd.seats) do out[#out + 1] = cast[id] end
    return out
end

local function leave()
    State.reroute = nil
    State.switch(require("states.menu"))
end

-- The rift's screen exits to the city; while a quick run's player is the active one, come back here.
local function reroute(state)
    if state == require("states.hub") then
        local p = Player.active
        if p and p.ephemeral then return qd end
    end
end

local function descend()
    if #qd.seats == 0 then qd.note = "Seat someone at the fire first." return end
    local ids = {}
    for i, id in ipairs(qd.seats) do ids[i] = id end
    local player = QuickDelve.start(ids, os.time())
    Player.active = player
    State.reroute = reroute
    State.switch(require("states.delve"), { player = player })
end

local function toggle(id)
    local i = seatOf(id)
    if i then
        table.remove(qd.seats, i)
        qd.note = nil
    elseif #qd.seats >= QuickDelve.PICK then
        qd.note = "Four already seated. Send one back to the fire first."
    else
        qd.seats[#qd.seats + 1] = id
        qd.note = nil
    end
end

-- Geometry -------------------------------------------------------------------------------------------

local function tokenRect(i)
    local n = #QuickDelve.CAST
    local a = -math.pi / 2 + (i - 1) / n * math.pi * 2
    local cx, cy = FIRE_X + math.cos(a) * RING_RX, FIRE_Y + math.sin(a) * RING_RY
    return { x = cx - TOKEN / 2, y = cy - TOKEN / 2, w = TOKEN, h = TOKEN }
end

local function inside(r, x, y) return r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

-- Every target the focus ring walks, in order: the fire's seats, the strip's chips, Descend, Back.
local function targets()
    local list = {}
    for i, id in ipairs(QuickDelve.CAST) do
        if not seatOf(id) then list[#list + 1] = { kind = "fire", id = id, rect = tokenRect(i) } end
    end
    for i, id in ipairs(qd.seats) do list[#list + 1] = { kind = "chip", id = id, rect = tray:chipRect(i) } end
    list[#list + 1] = { kind = "descend", rect = tray:rightRect() }
    list[#list + 1] = { kind = "back", rect = BACK }
    return list
end

local function targetAt(x, y)
    for _, t in ipairs(targets()) do
        if inside(t.rect, x, y) then return t end
    end
end

local function activate(t)
    if not t then return end
    if t.kind == "fire" or t.kind == "chip" then toggle(t.id)
    elseif t.kind == "descend" then descend()
    elseif t.kind == "back" then leave() end
end

-- Lifecycle ------------------------------------------------------------------------------------------

function qd.enter(self)
    loadFonts()
    -- Coming back from a run: keep its player for the result line, then let the next switch to the city
    -- be a real one again (Back clears the hook as well).
    local p = Player.active
    if p and p.ephemeral then
        qd.last = p
        Player.active = nil
    end
    State.reroute = nil
    qd.note = nil
    cast = {}
    for _, id in ipairs(QuickDelve.CAST) do cast[id] = QuickDelve.trimKit(Character.instantiate(id)) end
    if #qd.seats == 0 then
        for i = 1, QuickDelve.PICK do qd.seats[i] = QuickDelve.CAST[i] end
    end
    tray = Tray.new({
        members = members,
        right = "Descend",
        onRight = descend,
        onChip = function(_, char) toggle(char.id) end,
    })
    focus = 1
end

function qd.update(dt) qd.time = qd.time + dt end

-- Drawing --------------------------------------------------------------------------------------------

local function drawFire()
    local t = qd.time
    for i = 6, 1, -1 do
        love.graphics.setColor(0.95, 0.55, 0.20, 0.035 * (7 - i) / 2)
        love.graphics.ellipse("fill", FIRE_X, FIRE_Y + 30, 90 + i * 45, 34 + i * 18)
    end
    love.graphics.setColor(0.30, 0.19, 0.12)
    love.graphics.push()
    love.graphics.translate(FIRE_X, FIRE_Y + 34)
    love.graphics.rotate(0.35)
    love.graphics.rectangle("fill", -50, -8, 100, 16, 6, 6)
    love.graphics.rotate(-0.7)
    love.graphics.rectangle("fill", -50, -8, 100, 16, 6, 6)
    love.graphics.pop()
    for _, f in ipairs({ { -16, 0.95, 0.45, 0.15, 34, 70, 1.7 }, { 14, 0.98, 0.55, 0.18, 30, 62, 2.3 },
                         { 0, 1.00, 0.78, 0.30, 24, 50, 3.1 } }) do
        local hgt = f[6] * (1 + math.sin(t * f[7] * 2.1) * 0.12 + math.sin(t * f[7] * 5.3) * 0.06)
        love.graphics.setColor(f[2], f[3], f[4], 0.9)
        love.graphics.polygon("fill", FIRE_X + f[1] - f[5] / 2, FIRE_Y + 30, FIRE_X + f[1] + f[5] / 2, FIRE_Y + 30,
            FIRE_X + f[1] + math.sin(t * f[7]) * 6, FIRE_Y + 30 - hgt)
    end
    for i = 1, 8 do
        local p = (t * 0.6 + i * 0.137) % 1
        love.graphics.setColor(1, 0.7, 0.3, (1 - p) * 0.9)
        love.graphics.circle("fill", FIRE_X + math.sin(i * 12.9 + t * 1.3) * 22 * p, FIRE_Y + 20 - p * 130, 2)
    end
end

local function drawToken(char, r, hot, focused)
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 6, 6)
    local sprite = Character.spriteOf(char)
    if type(sprite) == "userdata" then
        love.graphics.setColor(1, 1, 1)
        local sw, sh = sprite:getDimensions()
        local s = math.min((r.w - 12) / sw, (r.h - 12) / sh)
        love.graphics.draw(sprite, r.x + r.w / 2, r.y + r.h / 2, 0, s, s, sw / 2, sh / 2)
    end
    love.graphics.setLineWidth(focused and 2 or 1)
    Theme.set(focused and Theme.cursor or (hot and Theme.accentAmber or Theme.frame))
    love.graphics.rectangle("line", r.x, r.y, r.w, r.h, 6, 6)
    love.graphics.setLineWidth(1)
    love.graphics.setFont(fonts.small)
    Theme.set(Theme.ink)
    love.graphics.printf(Theme.ellipsize(char.name or char.id, fonts.small, r.w + 40), r.x - 20, r.y + r.h + 4, r.w + 40, "center")
end

local function className(char)
    local c = char.class or "adventurer"
    return (c:gsub("_", " "):gsub("^%l", string.upper))
end

-- Who this is: name, class, the three pools, and what they carry.
local function drawCard(char, r)
    local kit = {}
    for _, item in ipairs(Character.eachItem(char)) do kit[#kit + 1] = item.name or item.id end
    local pools = {}
    for _, p in ipairs({ { "health", "HP" }, { "mana", "MP" }, { "stamina", "SP" } }) do
        local v = char.stats and char.stats[p[1]]
        if type(v) == "table" and (v.max or 0) > 0 then pools[#pools + 1] = p[2] .. " " .. math.floor(v.max) end
    end
    local pad, w = 12, 260
    local lh = fonts.body:getHeight()
    local h = pad + fonts.card:getHeight() + lh * 2 + 8 + (#kit > 0 and (lh + #kit * fonts.small:getHeight()) or 0) + pad
    local x = r.x + r.w + 16
    if x + w > W - 8 then x = r.x - w - 16 end
    local y = math.max(8, math.min(r.y + r.h / 2 - h / 2, H - Tray.H - h - 8))
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", x, y, w, h, 6, 6)
    Theme.set(Theme.frame)
    love.graphics.rectangle("line", x, y, w, h, 6, 6)
    local ty = y + pad
    love.graphics.setFont(fonts.card)
    Theme.set(Theme.accentAmber)
    love.graphics.print(char.name or char.id, x + pad, ty)
    ty = ty + fonts.card:getHeight()
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.muted)
    love.graphics.print(className(char) .. "   Level " .. (char.level or 1), x + pad, ty)
    ty = ty + lh
    Theme.set(Theme.ink)
    love.graphics.print(table.concat(pools, "   "), x + pad, ty)
    ty = ty + lh + 8
    if #kit > 0 then
        Theme.set(Theme.accentAmber)
        love.graphics.print("Carries", x + pad, ty)
        ty = ty + lh
        love.graphics.setFont(fonts.small)
        Theme.set(Theme.ink)
        for _, name in ipairs(kit) do
            love.graphics.print(Theme.ellipsize(name, fonts.small, w - pad * 2), x + pad, ty)
            ty = ty + fonts.small:getHeight()
        end
    end
end

local function current()
    if InputMode.isMouse() then return targetAt(mouse.x, mouse.y) end
    local list = targets()
    return list[math.max(1, math.min(focus, #list))]
end

function qd.draw()
    Theme.drawMount(W, H)
    local t = current()
    local keyed = not InputMode.isMouse()

    love.graphics.setFont(fonts.title)
    Theme.set(Theme.accentAmber)
    love.graphics.printf("Quick Delve", 0, 26, W, "center")
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.muted)
    love.graphics.printf("Seat up to four at the fire. Level 1, starting kits, nothing saved.", 0, 74, W, "center")
    local res = QuickDelve.result(qd.last)
    local line = qd.note
    if not line and res then
        line = res.wiped and ("Last run: wiped on floor " .. res.floor .. ".")
            or ("Last run: climbed out from floor " .. res.floor .. ".")
    end
    if line then
        Theme.set(Theme.ink)
        love.graphics.printf(line, 0, 100, W, "center")
    end

    drawFire()
    for i, id in ipairs(QuickDelve.CAST) do
        local r = tokenRect(i)
        if seatOf(id) then
            Theme.set(Theme.hairline, 0.6)
            love.graphics.ellipse("line", r.x + r.w / 2, r.y + r.h - 4, r.w / 2 - 6, 8)
        else
            local on = t and t.kind == "fire" and t.id == id
            drawToken(cast[id], r, on and not keyed, on and keyed)
        end
    end

    -- Back, top-left (the project's rule).
    local onBack = t and t.kind == "back"
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", BACK.x, BACK.y, BACK.w, BACK.h, 6, 6)
    love.graphics.setLineWidth(onBack and keyed and 2 or 1)
    Theme.set(onBack and (keyed and Theme.cursor or Theme.accentAmber) or Theme.frame)
    love.graphics.rectangle("line", BACK.x, BACK.y, BACK.w, BACK.h, 6, 6)
    love.graphics.setLineWidth(1)
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.ink)
    love.graphics.printf("Back", BACK.x, BACK.y + BACK.h / 2 - fonts.body:getHeight() / 2, BACK.w, "center")

    tray:draw()
    -- The keyboard's focus on the strip: a ring over the chip or Descend.
    if keyed and t and (t.kind == "chip" or t.kind == "descend") and t.rect then
        love.graphics.setLineWidth(2)
        Theme.set(Theme.cursor)
        love.graphics.rectangle("line", t.rect.x - 3, t.rect.y - 3, t.rect.w + 6, t.rect.h + 6, 8, 8)
        love.graphics.setLineWidth(1)
    end

    if t and (t.kind == "fire" or t.kind == "chip") and cast[t.id] then drawCard(cast[t.id], t.rect) end
    love.graphics.setColor(1, 1, 1)
end

-- Input ----------------------------------------------------------------------------------------------

function qd.mousemoved(x, y)
    mouse.x, mouse.y = x, y
    tray:mousemoved(x, y)
end

function qd:cursorKind(x, y) return targetAt(x, y) and "hand" or "arrow" end

function qd.mousepressed(x, y, button)
    if button ~= 1 then return end
    activate(targetAt(x, y))
end

local function move(d)
    local n = #targets()
    focus = ((focus - 1 + d) % n) + 1
end

function qd.keypressed(key)
    if key == "escape" then return leave() end
    if key == "left" or key == "up" then move(-1)
    elseif key == "right" or key == "down" or key == "tab" then move(1)
    elseif key == "return" or key == "kpenter" or key == "space" then activate(current()) end
end

function qd.gamepadpressed(_, button)
    if button == "b" then return leave() end
    if button == "dpleft" or button == "dpup" then move(-1)
    elseif button == "dpright" or button == "dpdown" then move(1)
    elseif button == "a" then activate(current()) end
end

return qd
