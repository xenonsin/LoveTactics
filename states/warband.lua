-- THE WARBAND's host (models/warband.lua holds the rules, ui/warband_phase.lua the buy phase). It owns
-- no screen of its own while a run is going: every round is states/battle.lua, opened on the next fight
-- with the buy phase standing in for the deployment phase, and every result comes back here to be
-- booked before the next round opens. The one screen it draws is the run's end.
--
-- The run is not saved: leaving it (Quit Run, or the menu) gives it up.

local State = require("states")
local Scale = require("scale")
local Theme = require("ui.theme")
local InputMode = require("input_mode")
local Warband = require("models.warband")

local warband = {}

local W, H = Scale.WIDTH, Scale.HEIGHT
local BUTTONS = {
    { key = "again", label = "New Run", rect = { x = W / 2 - 230, y = 470, w = 220, h = 54 } },
    { key = "menu", label = "Main Menu", rect = { x = W / 2 + 10, y = 470, w = 220, h = 54 } },
}

warband.run = nil
warband.focus = 1

local fonts
local function loadFonts()
    if fonts then return end
    fonts = { title = Theme.display(40), body = Theme.body(18), button = Theme.display(20) }
end

local function toMenu()
    warband.run = nil
    State.switch(require("states.menu"))
end

local launch

local function booked()
    State.switch(warband, { continue = true })
end

function launch()
    local run = warband.run
    local Phase = require("ui.warband_phase")
    local opts = Warband.battleOpts(run, {
        onWin = function()
            Warband.win(run, run.pendingPay)
            run.pendingPay = nil
            booked()
        end,
        onLoss = function()
            Warband.lose(run)
            booked()
        end,
        phase = Phase.factory(run, { onQuit = toMenu }),
    })
    State.switch(require("states.battle"), opts)
end

function warband.enter(self, args)
    loadFonts()
    args = args or {}
    if not (args.continue and warband.run) then warband.run = Warband.new(os.time()) end
    warband.focus = 1
    if not warband.run.outcome then return launch() end
end

-- The end of a run ------------------------------------------------------------------------------------

local function inside(r, x, y) return x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

local function act(key)
    if key == "again" then
        warband.run = nil
        State.switch(warband)
    elseif key == "menu" then
        toMenu()
    end
end

function warband.draw()
    local run = warband.run
    if not run then return end
    Theme.drawMount(W, H)
    love.graphics.setFont(fonts.title)
    Theme.set(Theme.accentAmber)
    love.graphics.printf(run.outcome == "won" and "The Crown is broken" or "The warband falls", 0, 200, W, "center")
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.ink)
    local info = Warband.floorInfo(run.floor)
    love.graphics.printf(("Reached floor %d (%s).   %d fights won, %d lost.   %d gold left."):format(
        run.floor, info.name, run.wins, run.losses, run.gold), 0, 290, W, "center")
    local mx, my = Scale.toGame(love.mouse.getPosition())
    for i, b in ipairs(BUTTONS) do
        local r = b.rect
        local hot = InputMode.isMouse() and inside(r, mx, my)
        local focus = not InputMode.isMouse() and warband.focus == i
        Theme.set(Theme.panel2)
        love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        love.graphics.setLineWidth((hot or focus) and 2 or 1)
        Theme.set(focus and Theme.cursor or (hot and Theme.accentAmber or Theme.frame))
        love.graphics.rectangle("line", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
        love.graphics.setFont(fonts.button)
        Theme.set(Theme.ink)
        love.graphics.printf(b.label, r.x, r.y + r.h / 2 - fonts.button:getHeight() / 2, r.w, "center")
    end
    love.graphics.setColor(1, 1, 1)
end

function warband.mousepressed(x, y, button)
    if button ~= 1 then return end
    for _, b in ipairs(BUTTONS) do
        if inside(b.rect, x, y) then return act(b.key) end
    end
end

function warband.keypressed(key)
    if key == "left" or key == "a" then warband.focus = 1
    elseif key == "right" or key == "d" then warband.focus = 2
    elseif key == "return" or key == "space" or key == "kpenter" then act(BUTTONS[warband.focus].key)
    elseif key == "escape" then toMenu() end
end

function warband.gamepadpressed(_, button)
    if button == "dpleft" then warband.focus = 1
    elseif button == "dpright" then warband.focus = 2
    elseif button == "a" then act(BUTTONS[warband.focus].key)
    elseif button == "b" then toMenu() end
end

function warband.cursorKind(x, y)
    for _, b in ipairs(BUTTONS) do
        if inside(b.rect, x, y) then return "hand" end
    end
    return "arrow"
end

return warband
