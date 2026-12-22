-- RUN A SPEC'S CASES WITH THE CLASS PARK SET (2026-12-22), the mirror of tests/support/unparked.lua.
--
-- Classes, technique, experience levelling and the equip gate came back with the condensed rift
-- (docs/rift.md). tests/quest_level_spec.lua holds the PARKED game -- a level per quest won, the native
-- chart, no equip gate -- and runs it with the four flags set for the duration of each case, so that
-- game stays one flag from coming back.
--
--   return require("tests.support.parked")({ ...cases... })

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
                m[f[2]] = true
            end
            local ok, err = pcall(fn, ...)
            for i, f in ipairs(FLAGS) do require(f[1])[f[2]] = saved[i] end
            if not ok then error(err, 0) end
        end
    end
    return cases
end
