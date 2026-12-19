-- RUN A SPEC'S CASES WITH THE CLASS PARK LIFTED (2026-12-18).
--
-- Changing class, technique, experience levelling and the class-level equip gate are parked behind four
-- flags (Class.CHANGE_PARKED, Class.TECHNIQUE_PARKED, Experience.PARKED, Character.EQUIP_GATE_PARKED -- tests/quest_level_spec.lua
-- holds the parked game). The specs written for those systems keep running against them with the flags
-- lifted for the duration of each case, so the systems stay one flag from coming back and do not rot.
--
--   return require("tests.support.unparked")({ ...cases... })

local FLAGS = {
    { "models.class", "CHANGE_PARKED" },
    { "models.class", "TECHNIQUE_PARKED" },
    { "models.experience", "PARKED" },
    { "models.character", "EQUIP_GATE_PARKED" },
}

return function(cases)
    for _, case in ipairs(cases) do
        local fn = case.fn
        case.fn = function(...)
            local saved = {}
            for i, f in ipairs(FLAGS) do
                local m = require(f[1])
                saved[i] = m[f[2]]
                m[f[2]] = false
            end
            local ok, err = pcall(fn, ...)
            for i, f in ipairs(FLAGS) do require(f[1])[f[2]] = saved[i] end
            if not ok then error(err, 0) end
        end
    end
    return cases
end
