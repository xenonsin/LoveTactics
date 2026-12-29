-- QUICK DELVE: the pick screen for the no-persistence test run (models/quick_delve.lua).
--
-- Toggle up to four of the cast (no avatar), then Descend into the condensed rift
-- (states/delve.lua, untouched). The rift's screen leaves for the city when a run ends; State.reroute
-- catches that and lands here instead, with the result printed above the list. Nothing is saved.
local State = require("states")
local Menu = require("ui.menu")
local Scale = require("scale")
local InputMode = require("input_mode")
local Theme = require("ui.theme")
local Character = require("models.character")
local Player = require("models.player")
local QuickDelve = require("models.quick_delve")

local qd = {}

local titleFont = Theme.display(40)
local bodyFont = Theme.body(16)
local rowFont = Theme.display(20)

local ROW_W, ROW_H, ROW_SPACING = 520, 40, 8
local LIST_TOP = 196
local HINT_Y = Scale.HEIGHT - 40

local widget
qd.picked = qd.picked or {}   -- id -> true; kept across runs so a retry is one press
qd.last = nil                 -- the player of the run that just ended, for its result
qd.note = nil

local function pickedIds()
    local ids = {}
    for _, id in ipairs(QuickDelve.CAST) do
        if qd.picked[id] then ids[#ids + 1] = id end
    end
    return ids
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
    local player = QuickDelve.start(pickedIds(), os.time())
    Player.active = player
    State.reroute = reroute
    State.switch(require("states.delve"), { player = player })
end

local function nameOf(id)
    local def = Character.defs[id]
    return (def and def.name) or id
end

local function build()
    local items = {}
    for _, id in ipairs(QuickDelve.CAST) do
        local def = Character.defs[id] or {}
        items[#items + 1] = {
            label = nameOf(id),
            value = function() return qd.picked[id] and "Going" or "-" end,
            description = def.class and ("Class: " .. tostring(def.class)) or nil,
            action = function()
                if qd.picked[id] then
                    qd.picked[id] = nil
                    qd.note = nil
                elseif #pickedIds() >= QuickDelve.PICK then
                    qd.note = "Four already going. Drop one first."
                else
                    qd.picked[id] = true
                    qd.note = nil
                end
            end,
        }
    end
    items[#items + 1] = { label = "Descend", action = descend }
    items[#items + 1] = { label = "Back", action = leave }
    widget = Menu.new(items, {
        buttonWidth = ROW_W,
        buttonHeight = ROW_H,
        spacing = ROW_SPACING,
        startY = LIST_TOP,
        font = rowFont,
    })
end

function qd.enter(self)
    -- Coming back from a run: keep its player for the result line, then let the next switch to the city
    -- be a real one again (the menu's Back clears the hook as well).
    local p = Player.active
    if p and p.ephemeral then
        qd.last = p
        Player.active = nil
    end
    State.reroute = nil
    qd.note = nil
    if not next(qd.picked) then
        for i = 1, QuickDelve.PICK do qd.picked[QuickDelve.CAST[i]] = true end
    end
    build()
end

function qd.update(dt) widget:update(dt) end

function qd.draw()
    Theme.drawMount(Scale.WIDTH, Scale.HEIGHT)
    love.graphics.setFont(titleFont)
    Theme.set(Theme.accentAmber)
    love.graphics.printf("Quick Delve", 0, 70, Scale.WIDTH, "center")

    love.graphics.setFont(bodyFont)
    Theme.set(Theme.muted)
    love.graphics.printf("Level 1, starting kits, nothing saved. Pick up to four.",
        0, 124, Scale.WIDTH, "center")

    local res = QuickDelve.result(qd.last)
    local line = qd.note
    if not line and res then
        line = res.wiped and ("Last run: wiped on floor " .. res.floor .. ".")
            or ("Last run: climbed out from floor " .. res.floor .. ".")
    end
    if line then
        Theme.set(Theme.ink)
        love.graphics.printf(line, 0, 152, Scale.WIDTH, "center")
    end

    widget:draw()

    love.graphics.setFont(bodyFont)
    Theme.set(Theme.muted)
    local hint = InputMode.isGamepad()
        and "D-pad: move    A: toggle    B: back"
        or "Arrows: move    Enter: toggle    Esc: back"
    love.graphics.printf(hint, 0, HINT_Y, Scale.WIDTH, "center")
    love.graphics.setColor(1, 1, 1)
end

function qd.mousemoved(x, y) widget:mousemoved(x, y) end
function qd:cursorKind(x, y) return widget:mouseOverItem(x, y) and "hand" or "arrow" end
function qd.mousepressed(x, y, button) widget:mousepressed(x, y, button) end
function qd.wheelmoved(dx, dy) widget:wheelmoved(dx, dy) end

function qd.keypressed(key)
    if key == "escape" then return leave() end
    widget:keypressed(key)
end

function qd.gamepadpressed(joystick, button)
    if button == "b" then return leave() end
    widget:gamepadpressed(joystick, button)
end

return qd
