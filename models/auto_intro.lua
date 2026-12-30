-- AUTO IS MET IN THE FIRST FIGHT THE COMPANY HAS PLAINLY OUTGROWN (2026-12-30, the author's pick).
--
-- Auto hands the company's turns to the AI. Offered before the player has felt the thing it saves them,
-- it is a shortcut past what is being taught; offered after, it is an answer to a question they are
-- already asking ("do I have to move all four of these every turn?"). That question is asked IN A
-- FIGHT, and specifically in a fight that is no longer a decision -- which is the walk-off's own test
-- (Muster.WALK_OVER: the company rated at twice the far side). So the first time a plain fight opens
-- past that margin, the deployment screen's Auto toggle appears with a coach line beside it, and the
-- mark (`player.autoIntroduced`) puts Auto on every board after.
--
-- It used to wait behind the Armory's Tactics window (Descent.tacticsTaught), so the answer lived in a
-- town tab a room away from the question, and a player who never opened that tab never had Auto at all.
-- The Tactics tab is the DEEPER layer now -- editing the rules Auto plays by -- and reading it still
-- unlocks Auto, as does standing on floor two (Descent.autoUnlocked), the backstop for a company that
-- never outgrows a fight.
--
-- ONLY A PLAIN FIGHT. Not a lesson (the student takes their own turns), not Act 0 (it is made trivially
-- easy on purpose, and Auto would let the tutorial play itself), and not a fight with a charge to keep
-- alive: the autobattler is weakest exactly there -- measured on Act 0's escort, every loss was the
-- wagon dying while the party stood almost untouched -- and a player's first sight of Auto should not
-- be it losing the person they came to save.
--
-- Pure (no love.graphics), so it loads under the headless tests.
local Muster = require("models.muster")

local AutoIntro = {}

-- Is this fight's objective one Auto may be introduced on? A kill-all with nobody to protect.
function AutoIntro.plainObjective(objective)
    if not objective then return true end
    if objective.protect then return false end
    return objective.type == nil or objective.type == "killAll"
end

-- The company against the far side, in percent (Muster.margin), read off the bodies actually on the
-- board: the four who would take the field (Muster.fielded) and the enemies this fight minted.
function AutoIntro.margin(player, enemyChars)
    local theirs = Muster.company(enemyChars or {})
    return Muster.margin(Muster.company(Muster.fielded(player)), theirs)
end

-- Should this fight be the one that introduces Auto? `ctx`: { tutorial, classCredit, objective,
-- enemies (chars), deploy (whether a deployment phase will open -- the toggle lives there) }.
function AutoIntro.due(player, ctx)
    if not player or player.autoIntroduced then return false end
    ctx = ctx or {}
    if require("models.descent").autoUnlocked(player) then return false end
    if ctx.tutorial or ctx.classCredit == false or ctx.deploy == false then return false end
    if not AutoIntro.plainObjective(ctx.objective) then return false end
    return Muster.canWalkOver(AutoIntro.margin(player, ctx.enemies))
end

function AutoIntro.mark(player)
    if not player then return false end
    player.autoIntroduced = true
    return true
end

-- The coach line, drawn beside the deployment screen's Auto toggle. Interface copy: flat, and it says
-- which thing to press and what pressing it does.
AutoIntro.LINE = "Your company outmatches this fight. Turn Auto on to let them fight it themselves."

return AutoIntro
