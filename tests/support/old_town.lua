-- RUN A SPEC'S CASES IN THE SCHEDULED TOWN (2026-12-29), the town before the free-roam rift.
--
-- The free-roam town (docs/free-roam.md) shuts every house's shelf, opens every other room from the first
-- morning, and turns the market's standing rack and tier (Offer.FIELD_TOWN, Market.FIELD_TOWN). The specs
-- written for the trip schedule, the shelves and the market's racks keep running against that town with
-- both flags off for the length of each case, so it stays one flag from coming back and does not rot.
--
--   return require("tests.support.old_town")({ ...cases... })

local FLAGS = {
    { "models.offer", "FIELD_TOWN" },
    { "models.market", "FIELD_TOWN" },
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
