-- THE FREE-ROAM RIFT ON A RUN (models/field_run.lua): a field seated on Delve's run container, fights off
-- the walk's events, the boss opening the next floor from town, a fresh regeneration every walk, and a
-- wipe that keeps everything.
local FieldRun = require("models.field_run")
local Field = require("models.field")
local Delve = require("models.delve")
local Player = require("models.player")
local Character = require("models.character")
local Save = require("models.save")

local function company(seed)
    local p = Player.new()
    p.seed = seed or 99
    p.descentRun = nil
    p.roster = { Character.instantiate("character_avatar"), Character.instantiate("character_knight"),
        Character.instantiate("character_priest"), Character.instantiate("character_archer") }
    return p
end

return {
    { name = "the Gate opens a field, on floor one until a boss falls", fn = function()
        assert(FieldRun.ON == true)
        local p = company()
        assert(FieldRun.openTo(p) == 1)
        local d = FieldRun.begin(p, 5)
        local r = d.delve
        assert(r.fieldFloor == 1, "a shut floor clamps to the deepest open")
        assert(FieldRun.isField(r) and FieldRun.field(r) and FieldRun.walk(r))
        assert(p.fieldVisits["1"] == 1)
    end },

    { name = "a field floor reads at its own tier on the old fifteen-floor axis", fn = function()
        local p = company()
        p.fieldBeaten = 14
        for _, F in ipairs({ 1, 2, 3, 8, 15 }) do
            p.descentRun = nil
            local r = FieldRun.begin(p, F).delve
            local view = Delve.view(r)
            assert(view.tier == F and view.posting.bossTier == F, "floor " .. F .. " reads at tier " .. F)
            assert(r.floor == FieldRun.delveFloor(F))
            assert(FieldRun.field(r).biome == (Field.biomeOf(F)))
        end
        assert(FieldRun.delveFloor(15) == Delve.FLOORS and FieldRun.delveFloor(1) == 1 and FieldRun.delveFloor(14) == 7)
    end },

    { name = "a hidden fight and a roamer each stand up a battle", fn = function()
        local p = company()
        local r = FieldRun.begin(p, 1).delve
        local node = FieldRun.fodderNode(r)
        assert(node.kind == "fight" and node.fodder)
        local opts = Delve.battleOpts(r, node, p, {})
        assert(opts and opts.encounter and node.enc and #(node.enc.composition or {}) > 0,
            "the hidden roll fields a fight")
        local f = FieldRun.field(r)
        local bossIndex
        for i, ro in ipairs(f.roamers) do if ro.kind == "boss" then bossIndex = i end end
        local bn = FieldRun.roamerNode(r, bossIndex)
        assert(bn.kind == "boss" and FieldRun.roamerNode(r, bossIndex) == bn, "a roamer's node is pinned")
        local bo = Delve.battleOpts(r, bn, p, {})
        assert(bo and bo.encounter, "the boss stands up a battle")
        local guard = Delve.guardian(r).composition
        assert(#guard > 0, "the boss fields its guard")
        assert(#guard <= Delve.FIRST_FLOOR_GUARD + 1, "floor one's guard stays capped")
    end },

    { name = "every spot opens its room, and the entry stair climbs out", fn = function()
        local p = company()
        local r = FieldRun.begin(p, 2).delve
        local f = FieldRun.field(r)
        local want = { chest = "treasure", event = "event", shrine = "shrine", merchant = "merchant", camp = "rest" }
        for i, s in ipairs(f.spots) do
            local node = FieldRun.spotNode(r, i)
            if s.kind == "stair" then assert(node == nil)
            else assert(node and (node.kind == want[s.kind] or node.kind == "companion"), s.kind) end
        end
        local a = FieldRun.action(r)
        assert(a and a.kind == "climb", "the company starts on the stair up")
    end },

    { name = "the boss opens the next floor from town, and the lair's stair goes down to fresh ground", fn = function()
        local p = company()
        local r = FieldRun.begin(p, 1).delve
        local seed1 = r.field.seed
        FieldRun.bossDown(p, r)
        assert(p.fieldBeaten == 1 and FieldRun.openTo(p) == 2)
        assert(r.field.bossDown and not r.atStair)
        FieldRun.descend(p, r)
        assert(r.fieldFloor == 2 and r.field.seed ~= seed1 and not r.field.bossDown)
        -- a replay of floor one is a new visit and new ground
        p.descentRun = nil
        local r2 = FieldRun.begin(p, 1).delve
        assert(p.fieldVisits["1"] == 2 and r2.field.seed ~= seed1, "a replay regenerates")
    end },

    { name = "a won roamer stays beaten through a store and a rebuilt walk", fn = function()
        local p = company()
        local r = FieldRun.begin(p, 3).delve
        local node = FieldRun.roamerNode(r, 1)
        FieldRun.won(r, node)
        assert(r.field.walk and r.field.walk.beaten[1])
        local w = FieldRun.walk(r)
        for _, ro in ipairs(w.roamers) do assert(ro.index ~= 1) end
    end },

    { name = "a wipe keeps the bag and ends the run", fn = function()
        local p = company()
        local d = FieldRun.begin(p, 1)
        Player.grantItem(p, "consumable_healing_potion")
        FieldRun.wipe(p, d.delve, {})
        assert(p.descentRun == nil, "the run is over")
        local held = 0
        for _, e in ipairs(p.stash or {}) do if e.id == "consumable_healing_potion" then held = held + (e.qty or e.count or 1) end end
        assert(held >= 1, "the bag came home")
    end },

    { name = "the beaten floor and the visit counts survive a save", fn = function()
        local p = company()
        p.fieldBeaten, p.fieldVisits = 6, { ["3"] = 2 }
        local snap = Save.snapshot(p)
        local q = Save.restore(snap)
        assert(q.fieldBeaten == 6 and q.fieldVisits["3"] == 2)
    end },
}
