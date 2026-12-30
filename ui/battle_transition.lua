-- THE CUT FROM THE WALK TO A FIGHT (2026-12-29, the author: "when encountering a fight there should be a
-- transition vfx similar to pokemon but a bit faster"). The classic handheld beat: the screen pulses
-- twice, then black closes over it, and the fight opens on the black. The pulses DARKEN rather than flash
-- white (the author, same day: "don't flash white"). About half a second end to end,
-- where the games it borrows from take well over a second -- a field deals a hidden fight every forty-odd
-- steps, and a long sting forty times a floor is a tax.
--
-- Two shapes, so the cut itself says what was met before the board does:
--   fodder        black bands slide in from alternating sides
--   elite / boss  a clock sweep closes the screen, after the pulses are tinted blood-red
--
-- A widget, not a state: the field keeps drawing under it (the company frozen mid-stride), the host stops
-- feeding it input, and `update` answers true on the frame the screen is fully black, which is when the
-- host switches to the battle.
local Scale = require("scale")

local Transition = {}
Transition.__index = Transition

Transition.FLASH = 0.20     -- the two flashes
Transition.CLOSE = 0.30     -- the black closing in
Transition.HOLD = 0.05      -- a beat on full black before the board
Transition.BANDS = 8

function Transition.new(kind)
    local self = setmetatable({}, Transition)
    self.kind = (kind == "elite" or kind == "boss") and "strong" or "fodder"
    self.t = 0
    self.dur = Transition.FLASH + Transition.CLOSE + Transition.HOLD
    return self
end

-- Advance; true once it has run its length.
function Transition:update(dt)
    self.t = self.t + math.min(dt, 1 / 20)
    return self.t >= self.dur
end

local function ease(x) return 1 - (1 - x) * (1 - x) end

function Transition:draw()
    local g = love.graphics
    local W, H = Scale.WIDTH, Scale.HEIGHT
    local t = self.t
    -- the pulses: two short dips toward black (blood-dark for an elite or the boss), never white
    if t < Transition.FLASH then
        local half = Transition.FLASH / 2
        local p = (t % half) / half
        local a = (p < 0.5) and (p * 2) or (2 - p * 2)
        if self.kind == "strong" then g.setColor(0.35, 0.02, 0.04, a * 0.7) else g.setColor(0, 0, 0, a * 0.6) end
        g.rectangle("fill", 0, 0, W, H)
        g.setColor(1, 1, 1)
        return
    end
    local c = math.min(1, (t - Transition.FLASH) / Transition.CLOSE)
    g.setColor(0, 0, 0, 1)
    if c >= 1 then
        g.rectangle("fill", 0, 0, W, H)
    elseif self.kind == "fodder" then
        local n = Transition.BANDS
        local bh = H / n
        for i = 0, n - 1 do
            -- each band starts a little after the one above it, so the cover ripples down the screen
            local k = ease(math.max(0, math.min(1, c * 1.5 - i * (0.5 / n))))
            local w = W * k
            if i % 2 == 0 then g.rectangle("fill", 0, i * bh, w, bh + 1)
            else g.rectangle("fill", W - w, i * bh, w, bh + 1) end
        end
    else
        -- the clock sweep: a wedge from twelve o'clock, wide enough to reach every corner
        local a = ease(c) * math.pi * 2
        local r = math.sqrt(W * W + H * H)
        if a > 0.001 then g.arc("fill", W / 2, H / 2, r, -math.pi / 2, -math.pi / 2 + a, 48) end
    end
    g.setColor(1, 1, 1)
end

return Transition
