-- Auto is introduced in the first fight the company has plainly outgrown (models/auto_intro.lua), and
-- Descent.autoUnlocked opens three ways: that introduction, the Tactics window, or floor two.

local AutoIntro = require("models.auto_intro")
local Character = require("models.character")
local Descent = require("models.descent")
local Muster = require("models.muster")
local Player = require("models.player")
local Save = require("models.save")

local function company()
    local p = Player.new()
    require("states.prologue").skip(p)
    -- The skip leaves a city company; give it no depth, no window, no introduction.
    p.deepest, p.tacticsTaught, p.autoIntroduced = 0, nil, nil
    return p
end

local function bodies(id, n)
    local out = {}
    for i = 1, n do out[i] = Character.instantiate(id) end
    return out
end

local WEAK = bodies("character_demon_imp_tutorial", 1)
local STRONG = bodies("character_demon_champion_tutorial", 4)

return {
    { name = "the fixtures straddle the walk-over margin", fn = function()
        local p = company()
        assert(Muster.canWalkOver(AutoIntro.margin(p, WEAK)), "one newt is beneath the company")
        assert(not Muster.canWalkOver(AutoIntro.margin(p, STRONG)), "four Champions are not")
    end },

    { name = "a company with nothing behind it has no Auto yet", fn = function()
        assert(not Descent.autoUnlocked(company()))
    end },

    { name = "the first outgrown plain fight is due, and marking it unlocks Auto for good", fn = function()
        local p = company()
        assert(AutoIntro.due(p, { enemies = WEAK }), "an outgrown kill-all introduces Auto")
        AutoIntro.mark(p)
        assert(Descent.autoUnlocked(p), "the mark puts Auto on every board after")
        assert(not AutoIntro.due(p, { enemies = WEAK }), "and it is introduced once")
        local back = Save.restore(Save.snapshot(p))
        assert(back.autoIntroduced == true and Descent.autoUnlocked(back), "the mark rides the save")
    end },

    { name = "a fight that is still a decision introduces nothing", fn = function()
        assert(not AutoIntro.due(company(), { enemies = STRONG }))
    end },

    { name = "never in a lesson, Act 0, a fight with no deployment, or one with a charge to keep", fn = function()
        local p = company()
        assert(not AutoIntro.due(p, { enemies = WEAK, tutorial = "village" }), "a lesson")
        assert(not AutoIntro.due(p, { enemies = WEAK, classCredit = false }), "Act 0's fights bank no class")
        assert(not AutoIntro.due(p, { enemies = WEAK, deploy = false }), "the toggle lives on the deploy screen")
        assert(not AutoIntro.due(p, { enemies = WEAK, objective = { type = "defend", protect = "x" } }),
            "the autobattler is weakest guarding a charge")
        assert(not AutoIntro.due(p, { enemies = WEAK, objective = { type = "reach" } }), "only a kill-all")
        assert(AutoIntro.due(p, { enemies = WEAK, objective = { type = "killAll" } }), "a plain kill-all is")
    end },

    { name = "floor two and the Tactics window still unlock Auto on their own", fn = function()
        local p = company()
        Descent.reached(p, Descent.TACTICS_DEPTH)
        assert(Descent.autoUnlocked(p), "standing on floor two is the backstop")
        local q = company()
        Descent.markTacticsTaught(q)
        assert(Descent.autoUnlocked(q), "reading the window still hands the switch over")
        assert(not AutoIntro.due(q, { enemies = WEAK }), "and then there is nothing left to introduce")
    end },
}
