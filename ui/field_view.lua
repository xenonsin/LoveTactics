-- THE FIELD, DRAWN AND STEERED (models/field_walk.lua is the walk; this is its screen half). The author's
-- controls (2026-12-29): WASD, the controller's stick, or a virtual stick dragged with the mouse or a
-- finger; the company trails the leader, the roamers are visible, the fodder roll is not -- a lantern in
-- the corner says only how restless the ground is.
--
-- Positions come in TILE units from the model; this file alone knows the pixel size.
local Scale = require("scale")
local Theme = require("ui.theme")
local InputMode = require("input_mode")
local Field = require("models.field")
local Walk = require("models.field_walk")

local FieldView = {}
FieldView.__index = FieldView

FieldView.TILE = 32
FieldView.STICK_R = 64      -- how far the virtual stick's knob travels
FieldView.DEADZONE = 0.22   -- the gamepad stick's dead zone

-- Each ground's colours by terrain code (models/field.lua's Field.T). tools/field_preview.lua reads these
-- too, so the preview and the game are one palette.
FieldView.PAL = {
    forest = { [1] = "2c3a2a", [2] = "5b5238", [3] = "121c14", [5] = "1d3a5a", [6] = "2e5470", [7] = "7a5a36" },
    cave = { [1] = "3a342c", [2] = "4f4434", [4] = "14120f", [5] = "1d2f45", [6] = "2e4a5a", [7] = "6a5232" },
    swamp = { [1] = "2f3a2a", [2] = "4a4a34", [3] = "4d5a2e", [5] = "10201f", [6] = "1f3b38", [7] = "6a5232" },
    desert = { [1] = "8a7350", [2] = "9c8560", [4] = "4a3a28", [5] = "1d3a5a", [6] = "2e5470", [7] = "6a5232" },
    volcanic = { [1] = "3a302c", [2] = "4a3c34", [4] = "1a1412", [5] = "c2481e", [6] = "7a3a1e", [7] = "5a4a40" },
    tundra = { [1] = "c8d2d8", [2] = "aab4ba", [3] = "2a4034", [4] = "7a8288", [5] = "3a5a7a", [6] = "8aa8c0", [7] = "6a5232", [8] = "9fd0ea" },
    spire = { [1] = "5a5866", [2] = "6a6876", [4] = "1c1b22", [5] = "1d2f45", [6] = "2e4a5a", [7] = "6a5232" },
    underworld = { [1] = "2a2030", [2] = "3a2c40", [4] = "0d0a10", [5] = "05060a", [6] = "1a1a2a", [7] = "4a3a52" },
    standIn = { [1] = "34363a", [2] = "4a4c50", [3] = "17181a", [4] = "17181a", [5] = "1d2f45", [6] = "2e4a5a", [7] = "6a5232" },
}
FieldView.SPOT = { stair = "ece4d4", camp = "e0724f", chest = "d4ba72", shrine = "6f98d5", event = "a77ad6",
    merchant = "3d9b61", companion = "f0d79a",
    -- an authored map's rooms (Act 0), named by the room kind rather than the spot kind
    treasure = "d4ba72", rest = "e0724f", fight = "d0623c", boss = "c8323a" }
-- A pickup's glint: paler and cooler than the chest's gold, so a find on the ground never reads as a chest.
FieldView.PICKUP = "f4eec0"

local rgbCache = {}
local function rgb(hex)
    local c = rgbCache[hex]
    if not c then
        c = { tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255 }
        rgbCache[hex] = c
    end
    return c[1], c[2], c[3]
end
FieldView.rgb = rgb

-- The company's marks, leader first: distinct by colour, never by a letter (no letter marks on tokens).
local MEMBER = { "f2e6c8", "8fc7e8", "e8a98f", "a8e08f" }

local fonts
local function loadFonts()
    if fonts then return end
    fonts = { body = Theme.body(20), small = Theme.body(16), prompt = Theme.display(22) }
end

function FieldView.new()
    return setmetatable({ stick = nil, promptRect = nil }, FieldView)
end

-- ---------------------------------------------------------------------------
-- Input
-- ---------------------------------------------------------------------------

-- The leader's input this frame, in -1..1: the keys, the pad's left stick and d-pad, and the virtual
-- stick, summed (the model clamps the length).
function FieldView:input()
    local ix, iy = 0, 0
    local kb = love.keyboard
    if kb then
        if kb.isDown("a", "left") then ix = ix - 1 end
        if kb.isDown("d", "right") then ix = ix + 1 end
        if kb.isDown("w", "up") then iy = iy - 1 end
        if kb.isDown("s", "down") then iy = iy + 1 end
    end
    if love.joystick then
        for _, j in ipairs(love.joystick.getJoysticks()) do
            if j:isGamepad() then
                local ax, ay = j:getGamepadAxis("leftx"), j:getGamepadAxis("lefty")
                if math.sqrt(ax * ax + ay * ay) > FieldView.DEADZONE then ix, iy = ix + ax, iy + ay end
                if j:isGamepadDown("dpleft") then ix = ix - 1 end
                if j:isGamepadDown("dpright") then ix = ix + 1 end
                if j:isGamepadDown("dpup") then iy = iy - 1 end
                if j:isGamepadDown("dpdown") then iy = iy + 1 end
            end
        end
    end
    local s = self.stick
    if s then
        local dx, dy = s.x - s.ox, s.y - s.oy
        local len = math.sqrt(dx * dx + dy * dy)
        if len > 6 then
            local k = math.min(1, len / FieldView.STICK_R) / len
            ix, iy = ix + dx * k, iy + dy * k
        end
    end
    return ix, iy
end

-- A press on the field: the prompt acts ("act"); anywhere else plants the virtual stick.
function FieldView:mousepressed(x, y)
    local r = self.promptRect
    if r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h then return "act" end
    self.stick = { ox = x, oy = y, x = x, y = y }
    return "stick"
end

function FieldView:mousemoved(x, y)
    if self.stick then self.stick.x, self.stick.y = x, y end
end

function FieldView:mousereleased() self.stick = nil end

-- ---------------------------------------------------------------------------
-- Drawing
-- ---------------------------------------------------------------------------

-- Where the camera's top-left sits, in pixels: the leader at the centre of the clear band between the
-- top bar and the tray (FieldView.BAND), never clamped to the map's edge -- past it is dark ground, and a
-- clamp put the company under the tray on a small authored map.
FieldView.BAND = { top = 90, bottom = Scale.HEIGHT - 96 }
function FieldView.camera(f, w, viewW, viewH)
    local T = FieldView.TILE
    local midY = (FieldView.BAND.top + FieldView.BAND.bottom) / 2
    return w.x * T - viewW / 2, w.y * T - midY
end

local function tileShade(x, y)
    local h = (x * 73856093 + y * 19349663) % 997
    return 0.92 + (h % 17) / 17 * 0.16
end

-- Draw the field with the leader at the centre. `opts` = { action (FieldRun.action's answer), bossDown }.
function FieldView:draw(f, w, opts)
    loadFonts()
    opts = opts or {}
    local g = love.graphics
    local W, H = Scale.WIDTH, Scale.HEIGHT
    local T = FieldView.TILE
    local camX, camY = FieldView.camera(f, w, W, H)
    local pal = f.standIn and FieldView.PAL.standIn or FieldView.PAL[f.biome] or FieldView.PAL.standIn
    local x0, x1 = math.max(1, math.floor(camX / T)), math.min(f.w, math.floor((camX + W) / T) + 1)
    local y0, y1 = math.max(1, math.floor(camY / T)), math.min(f.h, math.floor((camY + H) / T) + 1)
    g.setColor(0.04, 0.04, 0.05)
    g.rectangle("fill", 0, 0, W, H)
    local t = love.timer and love.timer.getTime() or 0
    for y = y0, y1 do
        local row = f.tiles[y]
        for x = x0, x1 do
            local code = row[x]
            local r, gg, b = rgb(pal[code] or pal[1] or "ff00ff")
            local px, py = x * T - camX, y * T - camY
            local s = tileShade(x, y)
            if code == Field.T.WATER or code == Field.T.SHALLOW then
                s = s + math.sin(t * 1.6 + x * 0.7 + y * 0.4) * 0.05
            end
            g.setColor(r * s, gg * s, b * s)
            g.rectangle("fill", px, py, T, T)
            if code == Field.T.TREE then
                g.setColor(r * 1.6, gg * 1.6, b * 1.4)
                g.circle("fill", px + T / 2, py + T / 2, T * 0.42)
            elseif code == Field.T.ROCK then
                g.setColor(r * 1.8 + 0.05, gg * 1.8 + 0.05, b * 1.8 + 0.05)
                g.rectangle("fill", px + 4, py + 4, T - 8, T - 8, 5, 5)
            elseif code == Field.T.BRIDGE then
                g.setColor(0, 0, 0, 0.25)
                for k = 1, 3 do g.line(px, py + k * T / 4, px + T, py + k * T / 4) end
            end
        end
    end
    local function at(x, y) return x * T - camX, y * T - camY end

    -- the boss's lair stair, once it is down
    if opts.bossDown then
        local lx, ly = at(f.lair[1] + 0.5, f.lair[2] + 0.5)
        g.setColor(rgb("ece4d4"))
        g.setLineWidth(3)
        g.rectangle("line", lx - T * 0.7, ly - T * 0.7, T * 1.4, T * 1.4)
        for k = 1, 3 do g.line(lx - T * 0.5, ly - T * 0.7 + k * T * 0.35, lx + T * 0.5, ly - T * 0.7 + k * T * 0.35) end
    end
    -- the spots: a plate in the spot's colour, dimmed once spent
    for i, s in ipairs(f.spots) do
        local cx, cy = at(s.x + 0.5, s.y + 0.5)
        if cx > -T * 2 and cx < W + T * 2 and cy > -T * 2 and cy < H + T * 2 then
            local spent = w.cleared[i]
            local r, gg, b = rgb(FieldView.SPOT[s.kind] or "ffffff")
            g.setColor(0, 0, 0, 0.55)
            g.circle("fill", cx, cy + 4, T * 0.62)
            g.setColor(r, gg, b, spent and 0.3 or 1)
            if s.kind == "stair" then
                g.setLineWidth(3)
                g.rectangle("line", cx - T * 0.55, cy - T * 0.55, T * 1.1, T * 1.1)
                for k = 1, 2 do g.line(cx - T * 0.4, cy - T * 0.55 + k * T * 0.37, cx + T * 0.4, cy - T * 0.55 + k * T * 0.37) end
            elseif s.kind == "camp" or s.kind == "rest" then
                g.polygon("fill", cx, cy - T * 0.55, cx + T * 0.45, cy + T * 0.4, cx - T * 0.45, cy + T * 0.4)
            elseif s.kind == "chest" or s.kind == "treasure" then
                g.rectangle("fill", cx - T * 0.5, cy - T * 0.35, T, T * 0.7, 3, 3)
            elseif s.kind == "fight" or s.kind == "boss" then
                local rad = s.kind == "boss" and T * 0.6 or T * 0.45
                g.circle("fill", cx, cy, rad)
                g.setColor(1, 0.9, 0.7, spent and 0.3 or 0.8)
                g.setLineWidth(2)
                g.circle("line", cx, cy, rad + 3)
            elseif s.kind == "merchant" then
                g.circle("fill", cx, cy, T * 0.5)
            else
                g.polygon("fill", cx, cy - T * 0.55, cx + T * 0.5, cy, cx, cy + T * 0.55, cx - T * 0.5, cy)
            end
        end
    end
    -- the pickups (Field.scatter): a small four-point glint, breathing, gone once taken. Smaller than any
    -- spot and drawn under the roamers, so it reads as something lying on the ground, not a place to stop.
    local now = love.timer and love.timer.getTime() or 0
    for i, p in ipairs(f.pickups or {}) do
        if not (w.picked and w.picked[i]) then
            local cx, cy = at(p.x + 0.5, p.y + 0.5)
            if cx > -T and cx < W + T and cy > -T and cy < H + T then
                local pulse = 0.75 + 0.25 * math.sin(now * 3 + i * 1.7)
                local a, b = T * 0.42 * pulse, T * 0.12
                g.setColor(0, 0, 0, 0.35)
                g.circle("fill", cx, cy + 3, T * 0.22)
                g.setColor(rgb(FieldView.PICKUP))
                g.polygon("fill", cx, cy - a, cx + b, cy - b, cx + a, cy, cx + b, cy + b, cx, cy + a,
                    cx - b, cy + b, cx - a, cy, cx - b, cy - b)
            end
        end
    end
    -- the roamers: an elite a ring, the boss a larger crowned ring; a chaser's ring pulses
    for _, ro in ipairs(w.roamers) do
        local cx, cy = at(ro.x, ro.y)
        if cx > -T * 3 and cx < W + T * 3 and cy > -T * 3 and cy < H + T * 3 then
            local rad = (ro.kind == "boss") and T * 0.75 or T * 0.5
            g.setColor(0, 0, 0, 0.5)
            g.circle("fill", cx, cy + 5, rad)
            g.setColor(rgb(ro.kind == "boss" and "c8323a" or "d0623c"))
            g.circle("fill", cx, cy, rad)
            local pulse = ro.state == "chase" and (0.6 + 0.4 * math.sin(t * 12)) or 0.5
            g.setColor(1, 0.9, 0.7, pulse)
            g.setLineWidth(3)
            g.circle("line", cx, cy, rad + 4)
            if ro.kind == "boss" then
                g.polygon("fill", cx - rad * 0.6, cy - rad - 2, cx - rad * 0.3, cy - rad - 12, cx, cy - rad - 4,
                    cx + rad * 0.3, cy - rad - 12, cx + rad * 0.6, cy - rad - 2)
            end
        end
    end
    -- the company, the last follower first so the leader draws on top: one dot per body walking, so a
    -- company of two draws the leader and one follower (opts.company; a caller that names none gets all)
    local followers = Walk.FOLLOWERS
    if opts.company then followers = math.max(0, math.min(Walk.FOLLOWERS, opts.company - 1)) end
    for k = followers, 0, -1 do
        local fx, fy
        if k == 0 then fx, fy = w.x, w.y else fx, fy = Walk.follower(w, k) end
        local cx, cy = at(fx, fy)
        local rad = k == 0 and T * 0.36 or T * 0.3
        g.setColor(0, 0, 0, 0.5)
        g.circle("fill", cx, cy + 4, rad)
        g.setColor(rgb(MEMBER[k + 1] or "ffffff"))
        g.circle("fill", cx, cy, rad)
        if k == 0 then
            g.setColor(0.1, 0.08, 0.06)
            g.circle("fill", cx + w.facing[1] * rad * 0.55, cy + w.facing[2] * rad * 0.55, 3.5)
        end
    end

    self:drawPrompt(opts.action, at(w.x, w.y))
    self:drawStick()
    self:drawMinimap(f, w, opts)
    self:drawLantern(w)
    g.setColor(1, 1, 1)
    g.setLineWidth(1)
end

-- The prompt over the leader when a spot is in reach: what pressing E, Space, Enter or A does. It is a
-- button too, for the mouse and a finger.
function FieldView:drawPrompt(action, lx, ly)
    self.promptRect = nil
    if not action then return end
    local g = love.graphics
    local key = (InputMode.isGamepad() and "A") or (InputMode.isKeyboard() and "E") or nil
    local text = key and (key .. "   " .. action.label) or action.label
    g.setFont(fonts.prompt)
    local tw = fonts.prompt:getWidth(text) + 32
    local r = { x = math.floor(lx - tw / 2), y = math.floor(ly - 78), w = tw, h = 40 }
    self.promptRect = r
    g.setColor(0.06, 0.05, 0.04, 0.88)
    g.rectangle("fill", r.x, r.y, r.w, r.h, 6, 6)
    Theme.set(Theme.accentAmber)
    g.setLineWidth(2)
    g.rectangle("line", r.x, r.y, r.w, r.h, 6, 6)
    Theme.set(Theme.ink)
    g.printf(text, r.x, r.y + 8, r.w, "center")
end

function FieldView:drawStick()
    local s = self.stick
    if not s then return end
    local g = love.graphics
    g.setColor(1, 1, 1, 0.12)
    g.circle("fill", s.ox, s.oy, FieldView.STICK_R)
    g.setColor(1, 1, 1, 0.35)
    g.setLineWidth(2)
    g.circle("line", s.ox, s.oy, FieldView.STICK_R)
    local dx, dy = s.x - s.ox, s.y - s.oy
    local len = math.sqrt(dx * dx + dy * dy)
    if len > FieldView.STICK_R then dx, dy = dx / len * FieldView.STICK_R, dy / len * FieldView.STICK_R end
    g.setColor(1, 1, 1, 0.5)
    g.circle("fill", s.ox + dx, s.oy + dy, 22)
end

-- The corner map: only ground the company has walked near, the spots it has seen, and the leader.
FieldView.MINIMAP = { x = Scale.WIDTH - 24 - 220, y = 92, w = 220, h = 150 }
function FieldView:drawMinimap(f, w, opts)
    local g = love.graphics
    local m = FieldView.MINIMAP
    local k = math.min(m.w / f.w, m.h / f.h)
    local ox, oy = m.x + (m.w - f.w * k) / 2, m.y + (m.h - f.h * k) / 2
    g.setColor(0.05, 0.05, 0.06, 0.78)
    g.rectangle("fill", m.x - 6, m.y - 6, m.w + 12, m.h + 12, 6, 6)
    local pal = f.standIn and FieldView.PAL.standIn or FieldView.PAL[f.biome] or FieldView.PAL.standIn
    for cy = 0, math.floor(f.h / 4) do
        for cx = 0, math.floor(f.w / 4) do
            if Walk.seen(w, cx * 4, cy * 4) then
                for y = math.max(1, cy * 4), math.min(f.h, cy * 4 + 3) do
                    for x = math.max(1, cx * 4), math.min(f.w, cx * 4 + 3) do
                        if Field.walkable(f, x, y) then
                            local r, gg, b = rgb(pal[f.tiles[y][x]] or pal[1])
                            g.setColor(r * 1.4 + 0.08, gg * 1.4 + 0.08, b * 1.4 + 0.08)
                            g.rectangle("fill", ox + (x - 1) * k, oy + (y - 1) * k, math.max(1, k), math.max(1, k))
                        end
                    end
                end
            end
        end
    end
    for i, s in ipairs(f.spots) do
        if Walk.seen(w, s.x, s.y) and not w.cleared[i] then
            g.setColor(rgb(FieldView.SPOT[s.kind] or "ffffff"))
            g.rectangle("fill", ox + (s.x - 1.5) * k, oy + (s.y - 1.5) * k, 3 * k, 3 * k)
        end
    end
    if opts.bossDown or Walk.seen(w, f.lair[1], f.lair[2]) then
        g.setColor(rgb(opts.bossDown and "ece4d4" or "c8323a"))
        g.circle("line", ox + (f.lair[1] - 0.5) * k, oy + (f.lair[2] - 0.5) * k, 4)
    end
    g.setColor(1, 1, 1)
    g.circle("fill", ox + (w.x - 1) * k, oy + (w.y - 1) * k, 3)
end

-- THE LANTERN: how restless the ground is, the hidden roll's only tell. A word and a glow, bottom left
-- above the tray.
local LANTERN = {
    quiet = { "Quiet", "8fd0a0" },
    restless = { "Restless", "e0c070" },
    close = { "Something near", "e07050" },
}
function FieldView:drawLantern(w)
    local g = love.graphics
    local state = Walk.danger(w)
    local l = LANTERN[state]
    local x, y = 40, Scale.HEIGHT - 170
    local r, gg, b = rgb(l[2])
    local t = love.timer and love.timer.getTime() or 0
    local glow = state == "close" and (0.35 + 0.15 * math.sin(t * 6)) or 0.25
    g.setColor(r, gg, b, glow)
    g.circle("fill", x, y, 18)
    g.setColor(r, gg, b)
    g.circle("fill", x, y, 7)
    g.setFont(fonts.small)
    g.print(l[1], x + 26, y - 9)
end

return FieldView
