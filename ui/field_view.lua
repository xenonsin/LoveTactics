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
-- stick, summed (the model clamps the length), plus the pull toward a tapped goal when `w` (the walk) is
-- given.
function FieldView:input(w)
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
    -- a press held long enough becomes the stick, whether or not the pointer has moved
    local p = self.press
    if p and FieldView.now() - p.t >= FieldView.HOLD then self:promote() end
    local s = self.stick
    if s then
        local dx, dy = s.x - s.ox, s.y - s.oy
        local len = math.sqrt(dx * dx + dy * dy)
        if len > 6 then
            local k = math.min(1, len / FieldView.STICK_R) / len
            ix, iy = ix + dx * k, iy + dy * k
        end
    end
    if w then
        self.camX, self.camY = FieldView.camera(nil, w)
        ix, iy = self:steer(w, ix, iy)
    end
    return ix, iy
end

-- CLICK TO WALK, HOLD FOR THE STICK (2026-12-30, the author: "when you click and let go it should move you
-- towards that location. holding will bring up the virtual joystick"). A press is undecided until it is
-- either let go quickly and close to where it landed -- a TAP, which sets a goal on the ground the leader
-- walks to -- or held past FieldView.HOLD or dragged past FieldView.TAP_SLOP, which plants the virtual
-- stick at the press point exactly as before. A finger is the same pointer.
FieldView.HOLD = 0.2        -- seconds a press is held before the stick comes up
FieldView.TAP_SLOP = 10     -- pixels a press may drift and still be a tap
FieldView.ARRIVE = 0.2      -- tiles from the goal that count as arrived
FieldView.WAYPOINT = 0.35   -- tiles from a corner of the route that count as passing it
FieldView.STALL = 0.35      -- seconds without progress before a goal is given up (a wall)

function FieldView.now() return love.timer and love.timer.getTime() or 0 end

function FieldView:promote()
    local p = self.press
    if not p then return end
    self.press = nil
    self.goal = nil
    self.stick = { ox = p.ox, oy = p.oy, x = p.x, y = p.y }
end

-- The goal's pull, added to the other inputs. Any other input takes the leader back and drops the goal;
-- so does arriving, or a stall against a wall.
function FieldView:steer(w, ix, iy)
    local gl = self.goal
    if not gl then return ix, iy end
    if ix * ix + iy * iy > 0.01 then self.goal = nil return ix, iy end
    -- the route round the walls, found once per goal (models/field_walk.lua's Walk.path)
    if not gl.path then
        gl.path = (w.field and Walk.path(w.field, w.x, w.y, gl.x, gl.y)) or { { gl.x, gl.y } }
        gl.step = 1
    end
    local pt = gl.path[gl.step]
    if not pt then self.goal = nil return ix, iy end
    local dx, dy = pt[1] - w.x, pt[2] - w.y
    local d = math.sqrt(dx * dx + dy * dy)
    local final = gl.step == #gl.path
    if d <= (final and FieldView.ARRIVE or FieldView.WAYPOINT) then
        if final then self.goal = nil return ix, iy end
        gl.step, gl.best = gl.step + 1, nil
        return self:steer(w, ix, iy)
    end
    local now = FieldView.now()
    if not gl.best or d < gl.best - 0.02 then gl.best, gl.since = d, now
    elseif now - gl.since >= FieldView.STALL then self.goal = nil return ix, iy end
    -- full speed until the last stretch of the route, then ease in so the leader does not overshoot
    local k = (final and math.min(1, d * 2) or 1) / d
    return dx * k, dy * k
end

-- Drop every pointer state: the press, the stick and the goal (a fight starts, the screen is entered).
function FieldView:reset()
    self.press, self.stick, self.goal = nil, nil, nil
end

-- A press on the field: the prompt acts ("act"); anywhere else starts a press that becomes a tap or the stick.
function FieldView:mousepressed(x, y)
    local r = self.promptRect
    if r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h then return "act" end
    -- the side column is not ground: a press there does nothing
    local sd = FieldView.SIDE
    if x >= sd.x and y >= sd.y and y <= sd.y + sd.h then return nil end
    self.stick, self.goal = nil, nil
    self.press = { ox = x, oy = y, x = x, y = y, t = FieldView.now() }
    return "press"
end

function FieldView:mousemoved(x, y)
    local p = self.press
    if p then
        p.x, p.y = x, y
        local dx, dy = x - p.ox, y - p.oy
        if dx * dx + dy * dy > FieldView.TAP_SLOP * FieldView.TAP_SLOP then self:promote() end
    end
    if self.stick then self.stick.x, self.stick.y = x, y end
end

-- Letting go: a press that never became the stick is a tap, and a tap inside the view sets the goal. The
-- route to it is found on the next frame, when the walk is in hand.
function FieldView:mousereleased()
    local p = self.press
    self.press, self.stick = nil, nil
    if not (p and self.camX) then return end
    local v = FieldView.VIEW
    if p.ox < v.x or p.ox > v.x + v.w or p.oy < v.y or p.oy > v.y + v.h then return end
    local T = FieldView.TILE
    self.goal = { x = (p.ox + self.camX) / T, y = (p.oy + self.camY) / T }
end

-- ---------------------------------------------------------------------------
-- Drawing
-- ---------------------------------------------------------------------------

-- Where the camera's top-left sits, in pixels: the leader at the centre of the field's VIEW, never clamped
-- to the map's edge -- past it is dark ground, and a clamp put the company under the tray on a small
-- authored map.
--
-- THE CORNER MAP HAS A COLUMN OF ITS OWN (2026-12-30, the author: "make the minimap not cover the field").
-- It used to float over the field's top-right, and because the camera centres the leader, whatever stood
-- 12-20 tiles right of it and 3-9 up was drawn underneath -- on a generated floor that was the boss as
-- often as not, and no map can be authored around a roll. The band between the top bar and the tray is
-- split: the VIEW on the left, where the field is drawn and the leader centred, and the SIDE column on the
-- right, an opaque panel holding the corner map and the lantern. Nothing the field draws can sit under
-- either, on any floor. tests/field_view_spec.lua holds the split.
FieldView.BAND = { top = 90, bottom = Scale.HEIGHT - 96 }
FieldView.SIDE_W = 268
FieldView.VIEW = { x = 0, y = FieldView.BAND.top, w = Scale.WIDTH - FieldView.SIDE_W,
    h = FieldView.BAND.bottom - FieldView.BAND.top }
FieldView.SIDE = { x = FieldView.VIEW.w, y = FieldView.BAND.top, w = FieldView.SIDE_W,
    h = FieldView.BAND.bottom - FieldView.BAND.top }
function FieldView.camera(f, w)
    local T, v = FieldView.TILE, FieldView.VIEW
    return w.x * T - (v.x + v.w / 2), w.y * T - (v.y + v.h / 2)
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
    local camX, camY = FieldView.camera(f, w)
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

    -- the tapped goal: a ring on the ground until the leader reaches it -- where the route ends, which is
    -- the nearest reachable ground when the click landed on a wall or water
    if self.goal then
        local gp = self.goal.path
        local last = gp and gp[#gp]
        local gx, gy = at(last and last[1] or self.goal.x, last and last[2] or self.goal.y)
        local pulse = 0.5 + 0.2 * math.sin(t * 5)
        g.setColor(1, 1, 1, pulse)
        g.setLineWidth(2)
        g.circle("line", gx, gy, T * 0.35)
        g.circle("fill", gx, gy, 3)
    end
    self:drawPrompt(opts.action, at(w.x, w.y))
    self:drawSide()
    self:drawMinimap(f, w, opts)
    self:drawLantern(w)
    self:drawStick()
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

-- The side column: an opaque panel over whatever ground lies right of the view, with a rule on its edge.
function FieldView:drawSide()
    local g, sd = love.graphics, FieldView.SIDE
    Theme.set(Theme.panel)
    g.rectangle("fill", sd.x, sd.y, sd.w, sd.h)
    Theme.set(Theme.frame)
    g.setLineWidth(1)
    g.line(sd.x + 0.5, sd.y, sd.x + 0.5, sd.y + sd.h)
end

-- The corner map: only ground the company has walked near, the spots it has seen, and the leader. It sits
-- at the top of the side column, never over the field.
FieldView.MINIMAP = { x = FieldView.SIDE.x + 24, y = FieldView.SIDE.y + 24, w = FieldView.SIDE_W - 48, h = 150 }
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

-- THE LANTERN: how restless the ground is, the hidden roll's only tell. A word and a glow, in the side
-- column under the corner map.
FieldView.LANTERN = { x = FieldView.SIDE.x + 42, y = FieldView.MINIMAP.y + FieldView.MINIMAP.h + 44 }
local LANTERN = {
    quiet = { "Quiet", "8fd0a0" },
    restless = { "Restless", "e0c070" },
    close = { "Something near", "e07050" },
}
function FieldView:drawLantern(w)
    local g = love.graphics
    local state = Walk.danger(w)
    local l = LANTERN[state]
    local x, y = FieldView.LANTERN.x, FieldView.LANTERN.y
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
