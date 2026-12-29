-- Simple state manager. A state is a table that may define any of the
-- LÖVE callbacks (load, update, draw, keypressed, mousepressed, ...).
-- Switching calls the new state's `enter` (if present).

local State = {
    current = nil,
}

local Scale = require("scale")

-- `State.reroute`, when set, may answer another state for the one asked for. It lets a mode reuse a
-- screen whose exits name a fixed destination: the quick delve (states/quick_delve.lua) runs the rift's
-- own screen, whose way out is the city, and catches that switch to come back to its pick instead.
function State.switch(state, ...)
    if State.reroute then state = State.reroute(state) or state end
    State.current = state
    -- A screen only gets the handheld space if it has been laid out for one (see
    -- Scale.allowHandheldSpace). Set BEFORE enter, since a state lays itself out against
    -- Scale.WIDTH/HEIGHT on the way in, and re-fit immediately so it enters into the right shape.
    Scale.allowHandheldSpace = state.handheldSpace == true
    if love.graphics and Scale.windowW then
        Scale.resize(love.graphics.getDimensions())
    end
    if state.enter then state.enter(state, ...) end
end

return State
