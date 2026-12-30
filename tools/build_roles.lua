-- BUILD ROLES: every item a run can hand over, sorted by its role in a build (2026-12-29, review round
-- wiz_r5's approved "loot-roles" row: "a measured pass sorts every item into its role in a build ... I show
-- you the counts before anything moves"). A REPORT, not a re-rank: nothing is written.
--
--   & "E:\LOVE\lovec.exe" . build-roles [csv=PATH]
--
-- The roles, in the order they are tested:
--   engine:<role>   a piece in models/engine_offer.lua's catalogue (build-up, multiplier, payoff, grid, twist)
--   consumable      a draught, bomb or brew
--   ability         an active verb (`type = "ability"`)
--   weapon          a weapon whose blow does something past damage (a trait, aura, charge or rule)
--   plain weapon    a weapon that only hits
--   works alone     armour or a utility with an effect of its own (a trait, aura, charge, rule, reflex)
--   stat piece      armour or a utility that only moves numbers (bonus, resist, maxBonus)
-- and, for everything outside the catalogue, which engines its text TOUCHES (it says Bleed, Tempo, Storm,
-- Radiance, barrier, Oiled ...): a candidate for the catalogue, read off the words, to be checked by hand.
--
-- The population is what a haul can draw: items on a class shelf (an `unlockLevel`), not bound, not a
-- creature's own kit. A rank is Spoils.depthOf, the shelf; the csv adds the run rank and haul weight
-- (models/build_role.lua, round wiz_r6) beside it.
local Item = require("models.item")
local Spoils = require("models.spoils")
local BuildRole = require("models.build_role")

local M = {}

local BANDS = { { 0, 1 }, { 2, 3 }, { 4, 5 }, { 6, 7 }, { 8, 9 }, { 10, 15 } }

-- Words that mark an engine's vocabulary, matched against an item's lowercase description.
local TOUCH = {
    { "bloodletting", { "bleed" } },
    { "tempo", { "tempo", "speed 2 or less" } },
    { "blood", { "health lost", "paid in health", "lose health", "blood" } },
    { "reaper", { "kill", "falls", "fallen foe" } },
    { "storm", { "storm" } },
    { "overflow", { "radiance", "past full", "overheal" } },
    { "rampart", { "barrier" } },
    { "reactions", { "oiled", "chilled", "wet", "shatter" } },
    { "grid", { "next to it", "empty cell", "beside it" } },
}

function M.roleOf(id, def) return BuildRole.of(id, def) end

function M.touches(def)
    local text = (def.description or ""):lower()
    local out = {}
    for _, t in ipairs(TOUCH) do
        for _, w in ipairs(t[2]) do
            if text:find(w, 1, true) then out[#out + 1] = t[1] break end
        end
    end
    return out
end

function M.population()
    local ids = {}
    for id, def in pairs(Item.defs) do
        if def.unlockLevel ~= nil and not def.bound and def.class ~= "creature" then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
end

local function bandOf(rank)
    for i, b in ipairs(BANDS) do if rank >= b[1] and rank <= b[2] then return i end end
    return #BANDS
end

function M.run(args)
    local csv
    for _, a in ipairs(args or {}) do
        local v = tostring(a):match("^csv=(.+)$")
        if v then csv = v end
    end
    local ids = M.population()
    local byRole, roleBand, touch, touchBand = {}, {}, {}, {}
    local rows = {}
    for _, id in ipairs(ids) do
        local def = Item.defs[id]
        local role = M.roleOf(id, def)
        local rank = Spoils.depthOf(def)
        local runRank = BuildRole.runRank(id, def)
        local band = bandOf(rank)
        byRole[role] = (byRole[role] or 0) + 1
        roleBand[role] = roleBand[role] or {}
        roleBand[role][band] = (roleBand[role][band] or 0) + 1
        local t = {}
        if not role:match("^engine") then
            t = M.touches(def)
            for _, e in ipairs(t) do
                touch[e] = (touch[e] or 0) + 1
                touchBand[e] = touchBand[e] or {}
                touchBand[e][band] = (touchBand[e][band] or 0) + 1
            end
        end
        rows[#rows + 1] = { id = id, name = def.name or id, class = def.class or "", type = def.type or "",
            rank = rank, runRank = runRank, weight = BuildRole.weight(id, def), role = role, touches = table.concat(t, " "), unstocked = def.unstocked and "yes" or "",
            text = (def.description or ""):gsub("[\r\n]+", " "):gsub('"', "'") }
    end

    local function bandHeader()
        local h = {}
        for _, b in ipairs(BANDS) do h[#h + 1] = ("%5s"):format(b[1] .. "-" .. b[2]) end
        return table.concat(h, " ")
    end
    local function bandRow(t)
        local c = {}
        for i = 1, #BANDS do c[#c + 1] = ("%5d"):format((t and t[i]) or 0) end
        return table.concat(c, " ")
    end

    print(("BUILD ROLES -- %d items a haul can draw (a class shelf, not bound, not a creature's kit)"):format(#ids))
    print("")
    print(("%-18s %5s   %s"):format("role", "items", bandHeader()))
    local roles = {}
    for r in pairs(byRole) do roles[#roles + 1] = r end
    table.sort(roles)
    for _, r in ipairs(roles) do
        print(("%-18s %5d   %s"):format(r, byRole[r], bandRow(roleBand[r])))
    end
    print("")
    print("OUTSIDE THE CATALOGUE, WHAT THE TEXT TOUCHES (read off the words; a candidate, not a verdict)")
    print(("%-18s %5s   %s"):format("engine", "items", bandHeader()))
    for _, t in ipairs(TOUCH) do
        print(("%-18s %5d   %s"):format(t[1], touch[t[1]] or 0, bandRow(touchBand[t[1]])))
    end
    if csv then
        local f = io.open(csv, "w")
        if f then
            f:write("id,name,class,type,rank,runrank,weight,role,touches,unstocked,text\n")
            for _, r in ipairs(rows) do
                f:write(("%s,%q,%s,%s,%d,%d,%g,%s,%s,%s,\"%s\"\n"):format(r.id, r.name, r.class, r.type, r.rank, r.runRank, r.weight, r.role,
                    r.touches, r.unstocked, r.text))
            end
            f:close()
            print("")
            print("csv -> " .. csv)
        end
    end
end

return M
