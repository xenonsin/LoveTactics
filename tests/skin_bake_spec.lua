-- models/skin_bake.lua redraws a token skin for the debug web bundle, which ships none of the 801
-- composed `_bone` / `_crowned` files. It carries its own copy of tools/char_compose.lua's SKIN
-- colours, so this holds the two in step: a recoloured skin there that the bake did not hear about
-- would draw the debug page's skeletons in last month's bone.

local SkinBake = require("models.skin_bake")

local function readSource(path)
    local f = assert(io.open(love.filesystem.getSource() .. "/" .. path, "r"))
    local text = f:read("*a")
    f:close()
    return text
end

local function hex(s)
    return tonumber(s:sub(2, 3), 16) / 255, tonumber(s:sub(4, 5), 16) / 255, tonumber(s:sub(6, 7), 16) / 255
end

local function same(a, r, g, b)
    return math.abs(a[1] - r) < 1e-6 and math.abs(a[2] - g) < 1e-6 and math.abs(a[3] - b) < 1e-6
end

return {
    { name = "every skin char_compose writes has a bake, in the same tint and plate", fn = function()
        local src = readSource("tools/char_compose.lua")
        local block = assert(src:match("local SKIN = (%b{})"), "char_compose has no SKIN table")
        local seen = 0
        for name, body in block:gmatch("\n    ([%w_]+) = (%b{})") do
            seen = seen + 1
            local coat = SkinBake.SKIN[name]
            assert(coat, "char_compose writes a '" .. name .. "' skin that models/skin_bake.lua cannot redraw")
            local tint = assert(body:match('tint = "(#%x+)"'), name .. " has no tint")
            local plate = assert(body:match('plate = "(#%x+)"'), name .. " has no plate")
            assert(same(coat.tint, hex(tint)), name .. ": tint drifted from char_compose's " .. tint)
            assert(same(coat.plate, hex(plate)), name .. ": plate drifted from char_compose's " .. plate)
        end
        assert(seen >= 2, "expected at least the bone and crowned skins, read " .. seen)
    end },

    { name = "a token that is not there bakes nothing, so the body keeps its own sprite", fn = function()
        assert(SkinBake.variant("assets/chars/no_such_body.png", "bone") == nil)
        assert(SkinBake.variant("assets/chars/knight.png", "no_such_skin") == nil)
    end },
}
