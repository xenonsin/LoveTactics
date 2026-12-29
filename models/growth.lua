-- Class growth: the level-up half of the character progression system. Characters do not carry
-- individual XP -- every roster member's level tracks the player's global `prestige` (see
-- Player.syncLevels). What makes two same-level characters differ is HOW you played them: each
-- character banks technique under the class or discipline of every item it casts
-- (Character.recordTechnique, fired from Combat.useItem), and each level-up apportions its stat gains
-- across everything banked since the last one. A knight you keep casting Fireball with grows into a
-- battlemage, in proportion to how much Fireball. Inspired by Fire Emblem growth rates + FFT job
-- emergence, realized through the "anyone can carry anything" gear philosophy (models/item.lua).
--
-- Growth is DETERMINISTIC (fixed per-level gains per class, no RNG) -- prestige-lockstep gives no way
-- to grind away a bad roll, so permanence favors predictability. Gains are BAKED into char.stats
-- (into `.max` for resource stats) and the running total kept in char.growth, so a save that stores
-- only the accumulated delta re-bakes on load without replaying history.
--
-- Blueprints live in data/growth/<class>.lua -- a flat table of per-level stat gains, one file per
-- Item.CLASSES entry. Pure logic (no love.graphics), so it loads under the headless tests.

local Registry = require("models.registry")
local Character = require("models.character")
local Item = require("models.item") -- a spawned body may be handed gear the blueprint never named

local Growth = {}

Growth.defs = Registry.load("data/growth", "data.growth")

-- THE CLASS A NEW BODY STARTS IN: the Novice (data/classes/novice.lua), FFT's Squire. The avatar
-- declares it on its blueprint (data/characters/character_avatar.lua) and every root is unlocked from
-- it (Class.canUnlock). Must name a real data/growth/<id>.lua file.
--
-- IT USED TO DOUBLE AS THE FALLBACK FOR A CLASS-LESS CREATURE, and that half did NOT move with it. A
-- hundred-odd blueprints in data/characters/ declare no class and were authored, balanced and rescaled
-- against fighter growth (character_bandit.lua says so in as many words); pointing them at a table of
-- +1 everything, speed included, would re-balance the whole bestiary as a side effect of giving the
-- player a starting job. So the fallback is its own constant, below, and it stays fighter.
Growth.NEUTRAL_CLASS = "novice"

-- The growth class used when a body declares nothing and its blueprint names no innate `class` (a
-- class-less creature or summon). Growth.classOf's last resort. See NEUTRAL_CLASS above for why the two
-- are no longer one constant.
Growth.CREATURE_CLASS = "fighter"

-- How fast an ENEMY's output climbs per level. Both of the tables the common enemy stock grows on --
-- fighter (the CREATURE_CLASS default) and champion -- carry `damage = 3`, so this is the rate every
-- scaled attacker's swing gains on you.
--
-- It matters because mitigation is SUBTRACTIVE with a floor of 1 (Combat.mitigatedDamage): incoming
-- damage is `blow - defense`, so a class whose pool and armour together grow slower than the blow does
-- gets relatively frailer every level, and is eventually one-shot. That is not a tuning wobble, it is
-- divergence -- it always arrives, the only question is at which level. Before this rule landed, a mage
-- (health +2, no defense growth at all) was one-shot by a champion-table attacker at level 13.
Growth.ENEMY_DAMAGE_GROWTH = 3

-- How closely ordinary enemies track the player's level. Below 1 they lag, and the company sits
-- permanently ahead of the common stock -- which is the only way stat scaling can express "we have
-- grown", because it CANNOT express "we are pulling away".
--
-- That limit is structural, not a tuning failure, and it is worth stating so nobody spends an
-- afternoon looking for the knob: with both sides growing linearly and mitigation subtracting, the
-- exchange converges to a constant. Every lag setting merely picks WHICH constant. Measured against
-- the live combat model, hits an enemy needs to fell a knight:
--
--     player level      1:1      x0.9     x0.8
--          10            8        10       13
--          46            7        10       14
--
-- The one policy that genuinely diverges is a hard ceiling -- stop scaling enemies at level N -- and it
-- diverges catastrophically: once the player's defense passes the frozen blow, damage falls to the
-- floor of 1 and a knight needs 302 hits. That is the original no-scaling bug wearing a hat, so a
-- ceiling is deliberately NOT how this is done.
--
-- 0.9 is a felt edge without free fights. Real growth within a run comes from gear, abilities,
-- disciplines and roster -- the things stat curves cannot flatten.
--
-- ---------------------------------------------------------------------------
-- AND THEN IT BECAME A COUNT OF LEVELS, BECAUSE A PROPORTION GROWS WITH THE LADDER.
-- ---------------------------------------------------------------------------
--
-- Everything above is kept: the case for lagging at all, and the measurement that says every setting
-- picks a constant rather than a slope. What changed is the UNIT, and the reason is that a multiplier
-- does not hold still when the ladder under it moves.
--
-- At a bottom floor of 17 a tenth is a level and a half, which is the felt edge the paragraph above
-- describes. The descent's ladder now runs to Growth.LEVEL_CAP (Descent.BOTTOM_DANGER), and at a
-- bottom of 50 the same tenth is FIVE levels -- and the world is itself capped at 50, so ordinary
-- stock would top out at 45 and never reach the company at all. Measured, that is not merely a wider
-- gap: Experience.rewardScale reads a five-level lead and pays 18%, so the deepest ground in the game
-- would pay the least experience in it, and the climb saturates below the cap however cheap levels
-- are made. A proportional lag re-prices itself every time the stack is re-cut, silently, in the
-- direction nobody wants.
--
-- TWO, IN LEVELS. Flat is stable at any cap: the trash is two rungs under the world on floor one and
-- two rungs under it on the Crown, which is the "felt edge" the original number was reaching for,
-- stated in a unit that cannot drift. Read through Growth.laggedLevel so the model and the specs that
-- assert on it cannot hold two copies of the arithmetic.
--
-- ZERO (2026-11-14), ON PLAY. The combat traces of a real run on the wood's two floors read as a victory
-- lap from end to end -- hawks and wolves felled in one blow, the Sated, the Open Roof and the Pit Garth
-- won without the company taking a point -- and the lag was half of why: the ordinary stock was two rungs
-- under a floor the company already stands two rungs over (Experience.REWARD_GRACE's equilibrium). The
-- trash no longer lags. The function stays, so the arithmetic keeps one owner if a lag comes back.
Growth.ENEMY_LEVEL_LAG = 0

-- HOW MUCH MORE OF A BODY THERE IS THAN ITS BLUEPRINT AND ITS LEVELS SAY, applied to the health of every
-- spawned (non-roster) body at Growth.spawn.
--
-- WHY A SCALE AND NOT A RE-AUTHOR. Measured 2026-11-14 against a real save: a blow is almost all STAT.
-- The avatar on a fighter table swings 16 + 3 a level, so at level eight it brings 35 damage to a sword
-- whose own power is 6; the mage table does the same for Gyeom's wand. Ordinary stock grows 4 health a
-- level from bases of 14-50 and buys no defense at all, so hits-to-kill sat at about one and a half from
-- floor one down -- every line body at the bottom edge of Balance.TTK's band, every chaff body inside one
-- blow -- and four bodies acting to the stock's one meant most fights ended before anything swung back.
-- The ratio was flat in level, which is why it is a ratio here: every body is short by about the same
-- share, at every depth, so the one fix that moves them together is one multiplier. Balance.TTK's bands
-- were raised by the same factor, so the balance suite still reads "fair" as the same shape of fight.
--
-- tools/balance_rescale.lua's growthDelta reads the grown-minus-blueprint difference through spawn, so a
-- health solve it proposes includes this factor; read its health edits as grown-space, not literal.
Growth.ENEMY_HEALTH_SCALE = 1.5

-- ...AND SINCE 2026-12-28 IT IS READ BY RANK. The author asked for shorter fights "without making all fights,
-- especially bosses, trivial". The 1.5 above answered a victory lap at a time when the ordinary stock also
-- lagged two levels under the company (Growth.ENEMY_LEVEL_LAG, zeroed the same day), and it made every rung
-- longer alike -- the chaff and the line, which a fight is MADE of and which take most of its turns, as much
-- as the elite and the general a fight is ABOUT. So the scale is per `tier` now: the bodies that fill a fight
-- give back part of the raise, an elite keeps most of it, and a boss keeps all of it (the value above, which
-- is also the fallback for a tier this table does not name). Balance.TTK's bands moved with it, rung by
-- rung, so the balance suite still reads "fair" as the shape of fight this table asks for. The numbers were
-- measured with tools/delve_sim.lua.
Growth.ENEMY_HEALTH_SCALE_BY_TIER = { [0] = 1.0, [1] = 1.0, [2] = 1.15, [3] = 1.3, [4] = Growth.ENEMY_HEALTH_SCALE }

-- The health scale a spawned body of blueprint `def` carries: 1 for a body that opts out (`scaling = false`).
function Growth.enemyHealthScale(def)
    if def and def.scaling == false then return 1 end
    local tier = def and def.tier
    return (tier and Growth.ENEMY_HEALTH_SCALE_BY_TIER[tier]) or Growth.ENEMY_HEALTH_SCALE
end

-- What ordinary stock spawns at, against a world minted at `level`. The one owner of the lag's
-- arithmetic -- tests/enemy_scaling_spec.lua kept a second copy of the old expression, which is how a
-- unit change becomes a green suite that is lying.
function Growth.laggedLevel(level)
    return math.max(1, (level or 1) - Growth.ENEMY_LEVEL_LAG)
end

-- The survivability a growth table buys per level: pool plus armour, on one damage channel.
-- `magical` reads the magic side (health + magicDefense) instead of the physical one.
function Growth.survivability(def, magical)
    if not def then return 0 end
    return (def.health or 0) + (def[magical and "magicDefense" or "defense"] or 0)
end

-- THE RULE, enforced over every table by tests/growth_spec.lua: a class must gain at least as much
-- survivability per level as a scaled enemy gains attack. Meet it and time-to-kill holds flat at every
-- level and at any LEVEL_CAP; miss it and the class has an expiry date.
--
-- Deliberately a floor, not an equality. A knight buying far more than the minimum is a knight, and the
-- exchange stays stable because the surplus only slows the fight -- it never inverts it.
function Growth.meetsSurvivabilityFloor(def, magical)
    return Growth.survivability(def, magical) >= Growth.ENEMY_DAMAGE_GROWTH
end

-- How fast an ENEMY's ARMOUR climbs per level -- the mirror of ENEMY_DAMAGE_GROWTH above, and the
-- number the rule below is measured against.
--
-- 2 because the commonest stock the player fights is knight-table -- 15 character blueprints declare
-- `class = "knight"`, more than any other -- and that table gains `defense 2` a level. ENEMY_LEVEL_LAG
-- pulls the effective rate to about 1.8; this rounds up, so a class sitting at PARITY gains a little
-- on armour each level rather than precisely tying it.
--
-- This is the parity mark, NOT the enforced minimum -- see LETHALITY_FLOOR.
Growth.ENEMY_ARMOR_GROWTH = 2

-- The enforced minimum: every class must get BETTER at hurting things, however slowly.
--
-- One, not parity, and the gap between the two numbers is a design statement rather than a compromise.
-- A class below parity does fall behind enemy armour on the stat sheet -- a bulwark gaining 1 against
-- armour gaining ~1.8 loses ground every level -- and that is allowed, because stat growth is not the
-- only thing carrying a build. GEAR is, and gear now provably scales: an item's magnitude is held to
-- its archetype's level at the gate that opens it (models/balance.lua, docs/balance.md), so a wall's
-- damage comes from the weapon in its hands and keeps pace whether or not its table does.
--
-- What the floor forbids is a class that can NEVER improve at all. `bulwark` and `sentinel` gained
-- exactly nothing offensively, forever, which is not "a wall that buys damage elsewhere" -- it is a
-- build whose damage converges on the floor of 1 no matter what the player does with it.
Growth.LETHALITY_FLOOR = 1

-- What a growth table buys per level in ATTACK, on whichever channel it actually fights with. Unlike
-- survivability, which must clear on both channels because an enemy may come at you either way, a
-- class needs only ONE way to hurt things: a mage's `damage` is 0 and that is correct, not a gap.
function Growth.lethality(def)
    if not def then return 0 end
    return math.max(def.damage or 0, def.magicDamage or 0)
end

-- THE OFFENSIVE MIRROR OF THE RULE ABOVE, and it was missing for most of this project's life.
--
-- Mitigation is subtractive, so the argument runs identically in both directions. The defensive half
-- was reasoned out: a class whose pool and armour grow slower than the enemy's blow gets relatively
-- frailer every level and is eventually one-shot. The offensive half is the same sentence reflected --
-- a class whose ATTACK grows slower than the enemy's ARMOUR gets relatively weaker every level, and
-- its damage converges on the floor of 1. That is not a tuning wobble either; it is the same
-- divergence, and it always arrives.
--
-- It was arriving. `knight` gained 1 attack a level against knight-stock armour gaining ~1.8, so a
-- player who committed to that one house fell behind by ~0.8 a level for the whole campaign -- and the
-- knight shelf is the sword, spear and mace the starting company is handed. It sits at parity now.
-- `bulwark` and `sentinel` gained NOTHING, ever, and sit at the floor.
--
-- Deliberately a floor, not an equality, exactly as its twin is: a class buying far more attack than
-- the minimum is a striker, and the exchange stays stable because the surplus only shortens the fight
-- rather than inverting it. And deliberately a LOW floor -- a wall is allowed to lose ground on the
-- stat sheet, because its weapon does not (see LETHALITY_FLOOR).
--
-- `mammonite` passes at 1 and would fail a parity bar, correctly: its own table says "a mammonite's
-- output is priced in coin, not in Power -- The Gilded Wound folds none of its bearer's damage stat in
-- at all", so points spent here would buy that build nothing. A growth table can pay for lethality
-- somewhere other than this stat, and the floor is set low enough not to argue with one that does.
function Growth.meetsLethalityFloor(def)
    return Growth.lethality(def) >= Growth.LETHALITY_FLOOR
end

-- A character's ceiling, and how fast prestige walks toward it. Levels are DERIVED from the player's
-- global prestige (Player.syncLevels) rather than earned per character, so without a cap a character's
-- level is just the campaign's prestige total. Prestige is a flat payout per quest completed
-- (Quest.PRESTIGE_PER_QUEST), so a 42-quest campaign totals exactly 84 -- and New Game+ carries it
-- forward (Player.newGamePlus resets only the quest ledger), so a second run reaches 168.
--
-- THOSE TOTALS ARE HELD BY THE PAYOUT, NOT BY THIS FILE. The campaign was 92 quests paying 1 apiece
-- until the retired board took 49 of them; the payout went to 2 so the two numbers this cap is tuned
-- against -- where a campaign ends, and whether a second one reaches the ceiling -- did not move.
--
-- At 2 prestige per level the campaign ends at level 42, comfortably UNDER the cap. That is deliberate:
-- a cap reached before the last quest leaves a dead stretch where finishing a quest grants nothing,
-- which is exactly what a cap should avoid. The remaining levels are headroom New Game+ grows into, so
-- the ceiling does its real job -- bounding a prestige total that otherwise never stops -- without ever
-- being felt as a wall on a first playthrough.
--
-- 2, not 3, because the payout flattened. The campaign used to pay 138 prestige over 92 quests (1, 2 or
-- 3 apiece, back-loaded) and 3-per-level landed level 46. Flat payouts pay a round number, so holding 3
-- would have quietly ended the campaign a dozen levels short; 2 reproduces the old endpoint. What
-- changed is not the destination but the REGULARITY -- a level at a fixed number of quests, always,
-- instead of scattered wherever the authored weights happened to cross a threshold.
--
-- At 42 quests paying 2 apiece that cadence is a level EVERY quest, where it was every second quest at
-- 92 paying 1. The regularity is the property being held, not the interval: a campaign half as long
-- whose every stop advances the company is the same promise kept at the new length.
Growth.LEVEL_CAP = 50
Growth.PRESTIGE_PER_LEVEL = 2

-- THE DEEPEST LEVEL THE GAME ACTUALLY FIELDS, which is a different question from LEVEL_CAP and is the
-- one the class-mastery stamp above needs. LEVEL_CAP bounds a prestige total that never stops; this is
-- where the content tops out -- Descent.dangerLevel on the bottom floor, which is the Hollow Crown's.
--
-- DECLARED HERE RATHER THAN READ OFF Descent, and the reason is the require graph: models/descent.lua
-- pulls this file in, so reading back would close a cycle.
--
-- AND THE SPEC THIS COMMENT PROMISED DID NOT EXIST. It said tests/growth_spec.lua asserted this
-- against Descent.dangerLevel at Descent.FLOORS so that re-cutting the stack would redden a case
-- rather than quietly re-scale every enemy in the game; `grep -rn MASTERY_REACH tests/` returned
-- nothing. The number was 17 against a bottom of 17 by hand and by luck. The case is written now
-- (tests/growth_spec.lua, "the mastery ceiling is the bottom of the stack"), which is what makes
-- this safe to move.
--
-- FIFTY, WITH THE LADDER. The descent runs to Growth.LEVEL_CAP now (Descent.BOTTOM_DANGER), so the
-- deepest thing the rift fields stands at the cap. Left at 17 the class-mastery stamp would spread
-- fifteen rungs over a span three times too short and land near zero across the whole rift -- which
-- is the failure stampClassLevel already shipped once, dividing by LEVEL_CAP - 1.
Growth.MASTERY_REACH = 50

-- The level a character sits at for a given global prestige. The single owner of that mapping: the
-- roster, enemy scaling (states/battle.lua), and the advancement bar all read levels through here, so
-- there is one curve to retune rather than three.
function Growth.levelForPrestige(prestige)
    local raw = 1 + math.floor(((prestige or 1) - 1) / Growth.PRESTIGE_PER_LEVEL)
    return math.max(1, math.min(Growth.LEVEL_CAP, raw))
end

-- Prestige still owed before the next level lands, and how far into the current step we are -- what the
-- post-quest advancement bar fills (ui/panels/advancement.lua). Returns `into, span` where `into` is
-- 0..span-1, or nil at the cap, which has no next level to fill toward and must not render as a bar
-- frozen just short of full.
function Growth.prestigeIntoLevel(prestige)
    if Growth.levelForPrestige(prestige) >= Growth.LEVEL_CAP then return nil end
    return ((prestige or 1) - 1) % Growth.PRESTIGE_PER_LEVEL, Growth.PRESTIGE_PER_LEVEL
end

-- ---------------------------------------------------------------------------
-- Enemy scaling
-- ---------------------------------------------------------------------------

-- The level a combatant the player did not bring fights at. Enemies and escorted allies are minted
-- from blueprints and grown through the SAME tables the roster uses -- an enemy knight at level 12 is
-- computed exactly like a player knight at level 12 -- so there is no second balance surface to keep
-- in sync. Without this they stayed at blueprint level 1 forever while the roster climbed, which is
-- what let a demon grunt fall to the 1-damage floor against a knight by prestige 9.
--
-- A FLOOR is authored, and scaling takes over above it. Two independent floors, because they say
-- different things:
--
--   `def.floorLevel` on a blueprint   this CREATURE is never weaker than this, wherever it turns up.
--                                     A champion that reads as a wall early keeps that identity in
--                                     every encounter, without each quest having to remember to say so.
--   `battleFloor` on a fight          this FIGHT is never easier than this, whoever walks into it.
--                                     Keeps a story beat from being walked on a replay or in New Game+.
--
-- Whichever of the two floors and the player's tracked level is highest wins. Clamped to LEVEL_CAP so
-- everything stays inside the range the survivability floor above is verified over.
--
-- `scaling = false` opts out entirely -- no floor, no climb, blueprint-exact. Reserved for units whose
-- precise arithmetic is load-bearing rather than merely tuned (the prologue's grunt, whose claw maths
-- the parry lesson is built on).
function Growth.combatantLevel(def, playerLevel, battleFloor)
    if def and def.scaling == false then return 1 end

    -- Ordinary stock lags; anything that declares a floor of its own is a NAMED thing -- an elite, a
    -- boss, a fight's centrepiece -- and tracks the player exactly. That split is the whole reason the
    -- lag is safe to have: the trash becomes a victory lap and the named fight is still a fight.
    local tracked = playerLevel or 1
    if not (def and def.floorLevel) then
        tracked = Growth.laggedLevel(tracked)
    end

    local level = math.max((def and def.floorLevel) or 1, battleFloor or 1, tracked)
    return math.max(1, math.min(Growth.LEVEL_CAP, level))
end

-- Mint a combatant already grown to the level this fight puts it at. The counterpart to
-- Character.instantiate for everyone who is not on the player's roster.
-- WHAT A BOSS IS AUTHORED AT. A named centrepiece is written as the fight it is at the END of its
-- line -- Gula is 240 health, 20 damage and 15 defense because that is what she is at the bottom of
-- the Hunter's Lodge, at level thirteen.
--
-- The per-level blend below cannot express that shape. It adds what a CLASS gains a level (four health
-- for her house), which is right for the bodies it was built for and hopeless for a boss: measured,
-- the seven generals move 240 -> 288 across twelve levels while a party member moves 70 -> 142. Flat
-- against a company that doubles. That was survivable while each general appeared exactly once, at
-- slot ten, at the level they were written for.
--
-- The descent broke that. The circles are dealt in a fresh order every run, so the SAME general has to
-- be a fair fight on floor 1 and on floor 7 -- and on floor 1 a level-1 company cannot scratch fifteen
-- defense, let alone chew 240 health. Not hard: arithmetically impossible, because mitigation is
-- subtractive.
--
-- So such a body scales MULTIPLICATIVELY toward its reference level instead of additively away from
-- base. The authored numbers stay the numbers at the level they were authored for -- the campaign's own
-- capstone fights are untouched, and so is the deepest floor of a descent -- and everything shallower
-- reads as a younger, smaller version of the same thing.
--
-- OPTED INTO BY BLUEPRINT, through `referenceLevel`, and NOT off `boss`. That was the first attempt and
-- it was wrong: `boss` means "immune to execute and to Charm" here, and thirty-nine bodies carry it
-- including every companion -- so keying the curve to it rescaled half the bestiary and broke
-- balance_spec's threat and time-to-kill bands on bodies that were never set-pieces. A field that says
-- WHAT LEVEL THE NUMBERS WERE WRITTEN FOR is also the more honest thing to write down than a boolean:
-- a body authored for a different depth can simply say so.
-- ---------------------------------------------------------------------------
-- THIRTEEN IS STILL WHAT THE BLUEPRINTS SAY, AND THAT IS NOW A DEBT RATHER THAN A FACT.
-- ---------------------------------------------------------------------------
--
-- Thirteen was where the campaign's capstone fights sat and, while the descent's ladder ran 1..17, it
-- was also roughly the bottom of the rift -- so "authored for 13" and "authored for the deepest floor
-- a general stands on" were the same sentence and nobody had to choose between them. The ladder runs
-- to Growth.LEVEL_CAP now (Descent.BOTTOM_DANGER) and they are thirty levels apart.
--
-- IT IS LEFT AT 13 ON PURPOSE. Fifteen blueprints declare `referenceLevel = 13` and mean it -- Gula's
-- 240 health IS her level thirteen -- and tests/growth_spec.lua holds them to this constant, so moving
-- the number here without re-authoring those blocks would not rebalance anything, it would only make
-- the two disagree.
--
-- WHAT IS OWED, said plainly because it is the largest thing this ladder change did not pay for:
-- shareAt saturates at the reference, so from the Greed circle down every general fields her authored
-- numbers unscaled against a company three times the size she was written against. The generals are a
-- fair fight in SHAPE and a soft one in MAGNITUDE until those fifteen stat blocks are re-authored
-- against the new ladder, and that is a data pass rather than a constant.
Growth.BOSS_REFERENCE_LEVEL = 13 -- what a body means by `referenceLevel = true`-ish authoring; the default

-- What a boss keeps at level 1, as a share of its authored self -- and it is TWO shares, because
-- mitigation here is subtractive and the two sides of a fight do not answer a multiplier the same way.
--
-- Measured with one share of 0.4 on everything: the party dropped every boss in three or four rounds
-- at every depth (right), and every boss needed SEVENTY hits to drop a party member on floor 1
-- (useless). Cutting a 20-damage blow to 8 does not remove 60% of it, it removes almost all of it,
-- because the coat it lands on subtracts first -- eight against a starting company's armour is a
-- scratch. Durability scales; the blow barely can.
--
-- So the shallow boss is a smaller, thinner version of itself that still hits like the thing it is.
-- That is also the right read of what a younger Gula would be: less of her, not gentler.
Growth.BOSS_FLOOR_SHARE = 0.4      -- health, and what it hides behind
Growth.BOSS_FLOOR_SHARE_HIT = 0.75 -- ...and what it swings, which cannot be cut nearly as far

-- Which stats a boss curve touches: the POWER ones, split by which side of the exchange they sit on.
-- Movement, speed and the resource pools are the body's tactical shape rather than its strength, and
-- scaling them would make a shallow boss slow and spell-less -- a different creature, not a younger one.
local BOSS_DURABILITY = { "health", "defense", "magicDefense" }
local BOSS_OFFENCE = { "damage", "magicDamage" }

local function shareAt(level, floorShare, ref)
    ref = ref or Growth.BOSS_REFERENCE_LEVEL
    if (level or 1) >= ref then return 1 end
    local t = ((level or 1) - 1) / math.max(1, ref - 1)
    return floorShare + (1 - floorShare) * t
end

function Growth.bossShare(level, ref) return shareAt(level, Growth.BOSS_FLOOR_SHARE, ref) end
function Growth.bossHitShare(level, ref) return shareAt(level, Growth.BOSS_FLOOR_SHARE_HIT, ref) end

-- THE CLASS LEVEL A SPAWNED BODY FIGHTS AT, on the same 0..CLASS_LEVEL_CAP ladder a player's bodies
-- climb (Class.classLevel), spread across the whole level range.
--
-- WHY AN ENEMY NEEDS ONE AT ALL. A class level scales what an item does for the body holding it
-- (Combat.classScaled). Left at nought, every enemy in the game would swing at the item's authored
-- magnitude forever while a committed player body swung at the top of the span -- so the scalar would
-- be a player-only power gain across the entire bestiary, and every ratio docs/balance.md is measured
-- against would move at once.
--
-- IT IS DERIVED FROM THE LEVEL THIS BODY WAS ALREADY GOING TO FIGHT AT, which is the whole of why this
-- is safe. Growth.combatantLevel already blends the fight's floor, the body's own declared floorLevel
-- and the player's level under ENEMY_LEVEL_LAG; reading the class level off its result introduces no
-- new dependency on the party and inherits the lag, so ordinary stock still trails the company here
-- exactly as it trails it everywhere else.
--
-- STAMPED AS CAREER TECHNIQUE rather than as a class level of its own, so there is ONE ledger and one
-- reader. A second field saying "this body is Knight 5" could disagree with the technique that is
-- supposed to mean the same thing, and Class.classLevel would have to choose between them.
--
-- SPREAD OVER THE LEVELS THE GAME REACHES, not over LEVEL_CAP, and the difference was the whole of what
-- this function had stopped doing. It divided by `LEVEL_CAP - 1` -- 49 -- on the reading that the cap
-- is the top of the level range. It is not, and has not been since the quest board was retired: the
-- cap is a bound on a prestige total that never stops (models/growth.lua's own header says so), while
-- the deepest thing the rift actually fields stands at Growth.MASTERY_REACH.
--
-- Measured before the fix: the Hollow Crown's floor spawns at level 17, which over a span of 49 stamps
-- class level 3, and floors one through eight stamped ZERO. So every body in the bestiary swung at its
-- item's authored magnitude while a committed player body swung at the top of the mastery span -- the
-- exact "player-only power gain across the entire bestiary" this function's own header names as the
-- reason it exists. It was not scaling the enemy; it was rounding the enemy to nothing.
local function stampClassLevel(char, level)
    local Class = require("models.class")
    local key = Growth.classOf(char)
    local span = math.max(1, Growth.MASTERY_REACH - 1)
    local n = math.floor(Class.CLASS_LEVEL_CAP
        * math.max(0, math.min(Growth.MASTERY_REACH, level or 1) - 1) / span + 0.5)
    char.technique = char.technique or {}
    local earned = Class.classLevelCost(n)
    if earned > (char.technique[key] or 0) then char.technique[key] = earned end
end

-- `carried` is an OPTIONAL list of item ids this particular body is holding ON TOP of its blueprint
-- grid -- gear the fight put in its hands rather than gear the blueprint gave it. One caller today: a
-- mimic, whose whole kit is the chest it swallowed (models/mimic.lua).
--
-- ADDED RATHER THAN REPLACING, which is the opposite call to Summon.spawn's `items` and the difference
-- is what each is FOR: a summon's override says "this conjuration is not the blueprint", and this says
-- "this body picked something up". A mimic keeps its bite.
--
-- Placed through Character.addItem, so a stackable merges and each loose piece takes the first free
-- cell -- and so a grid with no room left simply stops taking them rather than overwriting the body's
-- own weapon. What it is HOLDING is a question about the fight; what it OWES is a question about the
-- chest, and the two are allowed to differ at the ninth item.
--
-- An id the catalogue does not know is dropped rather than instantiated, the same guard every other
-- data-fed grant keeps: a typo in a drop list must not reach Item.instantiate.
-- A body minted at a level the caller already KNOWS, rather than one worked out from the company and the
-- floor. One caller: a mid-fight change of shape (models/transform.lua's `opts.level`), where the new body
-- has to stand at the level of the body it replaces -- a floor-twelve dwarf that turns into a Gilt Wyrm is
-- a floor-twelve wyrm, and Character.instantiate alone would hand it the blueprint's level-1 numbers.
-- No `referenceLevel` scaling: a shape is not a boss arriving on its own stair.
function Growth.atLevel(id, level)
    local char = Character.instantiate(id)
    Growth.resolve(char, level or 1)
    stampClassLevel(char, level or 1)
    return char
end

function Growth.spawn(id, playerLevel, battleFloor, carried)
    local def = Character.defs[id]
    local char = Character.instantiate(id)
    local level = Growth.combatantLevel(def, playerLevel, battleFloor)
    Growth.resolve(char, level)
    stampClassLevel(char, level)

    for _, itemId in ipairs(carried or {}) do
        if Item.defs[itemId] then Character.addItem(char, Item.instantiate(itemId)) end
    end

    -- Applied AFTER the blend, so a boss still gains what its levels gave it and the curve is a scale
    -- over the result rather than a replacement for it.
    local ref = def and def.referenceLevel
    if ref and level < ref then
        local function scale(stats, share)
            for _, stat in ipairs(stats) do
                local value = char.stats[stat]
                if type(value) == "table" then
                    -- A resource pool: scale the ceiling and open full, exactly as instantiate left it.
                    value.max = math.max(1, math.floor((value.max or 0) * share))
                    value.current = value.max
                elseif type(value) == "number" then
                    char.stats[stat] = math.max(0, math.floor(value * share))
                end
            end
        end
        scale(BOSS_DURABILITY, Growth.bossShare(level, ref))
        scale(BOSS_OFFENCE, Growth.bossHitShare(level, ref))
    end

    -- Growth.ENEMY_HEALTH_SCALE, after the boss curve so a shallow general is scaled as the smaller
    -- version of herself and THEN given the same extra share as everything else. `scaling = false`
    -- opts out here too: those bodies' arithmetic is load-bearing (the prologue's grunt).
    local hpScale = Growth.enemyHealthScale(def) -- by rank since 2026-12-28 (ENEMY_HEALTH_SCALE_BY_TIER)
    if hpScale ~= 1 then
        local hp = char.stats.health
        if type(hp) == "table" then
            hp.max = math.max(1, math.floor((hp.max or 0) * hpScale + 0.5))
            hp.current = hp.max
        elseif type(hp) == "number" then
            char.stats.health = math.max(1, math.floor(hp * hpScale + 0.5))
        end
    end
    return char
end

local function isResourceStat(name)
    for _, stat in ipairs(Character.RESOURCE_STATS) do
        if stat == name then return true end
    end
    return false
end

-- Every key in `tally` holding a positive amount, SORTED. Sorted because what follows sums floats over
-- them, and float addition is not associative: `pairs()` order holds still within one build and is
-- promised by nothing across two, so an unsorted sum is the same character with different stats on
-- another machine. models/build.lua promises `(id, tally, level)` rebuilds identically anywhere and
-- models/state_hash.lua compares peers mid-duel, so that is a real failure, not a theoretical one.
local function sortedKeys(tally)
    local keys = {}
    for key, amount in pairs(tally or {}) do
        if (amount or 0) > 0 then keys[#keys + 1] = key end
    end
    table.sort(keys)
    return keys
end

-- The class leading a usage tally, with `innate` (the blueprint's own class) as both tie-breaker and
-- fallback. Shared by the readings below so they can never drift apart in how they settle a tie.
-- THE CLASS A BODY IS DECLARED IN, which is the one thing that decides how it grows.
--
-- IT USED TO BE A TALLY OF WHAT THE BODY HAD SWUNG. A level was apportioned across every house cast
-- since the last one (Growth.shares) and baked as a blend, with the fractions carried in
-- char.growthCarry until they added up to a point. That machinery is gone, and the argument that
-- retired it is worth keeping: a body that grows by what it happened to hold has no answer to "what is
-- she", and the answer to that question is exactly what a class system is for. Standing the body in
-- one makes growth a decision rather than a readout of one.
--
-- AND THE CLASS LEVEL FOLLOWED IT. It used to follow the items actually used -- "the badge says how
-- this body grows, the hands say what it has got good at" -- and that let a dropped piece climb a class
-- nobody had unlocked. Technique now banks into the class this function names and nowhere else
-- (Class.techniqueFor). A body declared knight
-- while casting mage gear takes knight growth AND knight levels; to learn mage it has to stand in mage.
--
-- Falls back to the innate class, then to CREATURE_CLASS, so an enemy minted by Growth.spawn with no
-- declaration at all grows exactly as it did before.
-- Each candidate is tried in turn rather than being coalesced into one lookup: a declared class whose
-- id has gone stale under a rename must fall through to the innate class, not past it to the neutral
-- default. Coalescing first and checking once looked identical and quietly demoted every body whose
-- declaration had drifted.
function Growth.classOf(char)
    if char then
        if char.declaredClass and Growth.defs[char.declaredClass] then return char.declaredClass end
        if char.class and Growth.defs[char.class] then return char.class end
    end
    return Growth.CREATURE_CLASS
end

-- Bake `gains` (whole points, per stat) into `char`: add to the running total (char.growth) and to the
-- live stat -- the resource `.max` for health/mana/stamina, the number itself for everything else.
local function bake(char, gains)
    char.growth = char.growth or {}
    for stat, amount in pairs(gains) do
        char.growth[stat] = (char.growth[stat] or 0) + amount

        local live = char.stats and char.stats[stat]
        if type(live) == "table" and isResourceStat(stat) then
            -- Resource pool: raise the ceiling. `current` is refilled to max on hub entry
            -- (Player.restore), so nudging it up here keeps a just-leveled unit from reading as hurt.
            live.max = live.max + amount
            live.current = math.min((live.current or live.max) + amount, live.max)
        elseif type(live) == "number" then
            char.stats[stat] = live + amount
        end
    end
end

-- WHO THIS BODY IS, on top of what it is standing in.
--
-- FIRE EMBLEM'S MODEL, and its arithmetic: a unit's growth there is its CLASS's growth PLUS a personal
-- one the character carries wherever it goes, which is why two knights at the same level are not the
-- same knight. Ours is the same idea without the dice -- growth here is deterministic on purpose (see
-- the header: prestige-lockstep gives no way to reroll, so permanence favours predictability) -- so a
-- personal table is whole points a level rather than a percentage chance of one.
--
-- READ OFF THE BLUEPRINT, NEVER COPIED ONTO THE INSTANCE. It is a fact about the character, not about
-- the run: a body minted fresh, restored from a save, or rebuilt by models/build.lua all answer the
-- same table from the same file, so there is nothing to persist and nothing to migrate. What the save
-- carries is `char.growth`, the accumulated total this bakes into, exactly as before.
--
-- Most blueprints have none, and that is the normal case: a bandit is what its class makes it. The
-- companions and the avatar are the bodies the player lives with for a campaign, and they are the ones
-- worth telling apart from the generic that shares their house.
function Growth.personal(char)
    local def = char and char.id and Character.defs[char.id]
    return def and def.personalGrowth or nil
end

-- What a personal table may add per level, summed over every stat it names.
--
-- Small on purpose: it is an identity, not a second class. A class table buys eleven or twelve points a
-- level, so two is a clear thumb on the scale -- eighty-four over a full campaign -- without ever being
-- the reason a build works. Enforced over every blueprint by tests/growth_spec.lua: a table that wants
-- more is asking to be a class, and classes are the thing there are forty-five of.
Growth.PERSONAL_BUDGET = 2

-- Apply one level's worth of `class` growth to `char`, whole and undiluted, plus whatever the body
-- carries of its own. The single-class path, kept for callers that mean exactly one table. Returns the
-- per-stat gains applied; unknown class is a no-op.
function Growth.applyLevel(char, class, bonus, native)
    local gains
    if native then
        gains = Growth.chartOf(char, true)
        if not next(gains) then return {} end
    else
        local def = Growth.defs[class]
        if not def then return {} end
        gains = {}
        for stat, amount in pairs(def) do gains[stat] = amount end
        for stat, amount in pairs(Growth.personal(char) or {}) do
            gains[stat] = (gains[stat] or 0) + amount
        end
    end
    for stat, amount in pairs(bonus or {}) do gains[stat] = (gains[stat] or 0) + amount end
    bake(char, gains)
    return gains
end

-- ---------------------------------------------------------------------------
-- THE NATIVE CHART (2026-12-18): a body grows by who it IS, not by what it stands in.
-- ---------------------------------------------------------------------------
--
-- Fire Emblem's shape. Changing class is parked (Class.CHANGE_PARKED), so a body's growth is a fact
-- about the character and is read off its blueprint every time:
--
--   `growthChart` on the blueprint   THE chart, whole -- a hand-authored line that replaces the class
--                                    table and the personal table both. The avatar has one: it stands
--                                    in the Novice, whose +1-everything table was a placeholder for the
--                                    first class it no longer picks.
--   otherwise                        the blueprint's own class table plus its personal table -- which is
--                                    exactly what a companion or a hire already grew by, so nothing that
--                                    was not the avatar moves.
--
-- NATIVE ONLY ON THE ROSTER'S OWN PATH (`native`, passed by Player.levelCompany and the sheet's
-- forecast). There, while the park holds, a stale `declaredClass` on an old save is IGNORED (an avatar a
-- save declared into mage grows by her own chart). Everywhere else -- Balance's yardstick, the sims, a
-- netplay build -- a declaration is a deliberate steer and Growth.classOf decides, as it always did.
-- With the park lifted the roster falls back to Growth.classOf too.
function Growth.chartClass(char, native)
    if not (native and require("models.class").CHANGE_PARKED) then return Growth.classOf(char) end
    if char and char.class and Growth.defs[char.class] then return char.class end
    local def = char and char.id and Character.defs[char.id]
    if def and def.class and Growth.defs[def.class] then return def.class end
    return Growth.classOf(char)
end

-- One level's FIXED gains for `char`, per stat -- a fresh table the caller may keep.
function Growth.chartOf(char, native)
    local gains = {}
    local def = char and char.id and Character.defs[char.id]
    if native and def and def.growthChart and require("models.class").CHANGE_PARKED then
        for stat, amount in pairs(def.growthChart) do gains[stat] = amount end
        return gains
    end
    for stat, amount in pairs(Growth.defs[Growth.chartClass(char, native)] or {}) do gains[stat] = amount end
    for stat, amount in pairs(Growth.personal(char) or {}) do
        gains[stat] = (gains[stat] or 0) + amount
    end
    return gains
end

-- THE RANDOMIZED BONUS on top of the fixed chart: this many extra points a level, each landing on one
-- of the stats the chart grows, weighted by how much the chart grows it -- so a knight's luck runs to
-- health and armour and a mage's to mana and magic, which is the Fire Emblem feel of "a good level"
-- without its blank ones. The chart is the floor; the bonus is the swing.
--
-- Two against a chart of eleven or twelve: a visible difference between two playthroughs of the same
-- companion by the late game, never the reason a build works.
--
-- ROLLED OFF THE SAVE'S SEED, the body and the level (Growth.bonusFor), never off a clock: reloading
-- before a level does not re-roll it, and nothing about the run is needed to reproduce it. What a roll
-- bought is baked into char.growth like everything else, so the save carries it without a new field.
-- Only the player's company rolls (Player.levelCompany passes the seed); a spawned enemy, a draft unit
-- and a netplay build grow by the chart alone, so the bestiary's balance and the duel's hash hold.
Growth.BONUS_POINTS = 2

-- The bonus points `char` rolls at `level` under `seed`: `{ stat = points }`, or {} with no seed.
function Growth.bonusFor(char, level, seed)
    if not seed or Growth.BONUS_POINTS <= 0 then return {} end
    local chart = Growth.chartOf(char, true)
    local stats, total = {}, 0
    for _, stat in ipairs(sortedKeys(chart)) do
        stats[#stats + 1] = stat
        total = total + chart[stat]
    end
    if total <= 0 then return {} end
    local Seed = require("models.seed")
    local who = Seed.text(tostring(char.id or char.name or "?"))
    local out = {}
    for i = 1, Growth.BONUS_POINTS do
        local pick = Seed.mix(seed, who, level, i) % total
        for _, stat in ipairs(stats) do
            pick = pick - chart[stat]
            if pick < 0 then
                out[stat] = (out[stat] or 0) + 1
                break
            end
        end
    end
    return out
end

-- What the next level would add, per stat, if it landed right now -- `{ health = 2, damage = 1 }`.
-- The character sheet's forecast (ui/panels/party.lua), answering what the declared class on the line
-- above it actually buys.
--
-- Side-effect-free, so a panel may call it every frame, and it is not an ESTIMATE of the coming level:
-- it reads the same table Growth.resolve will apply, so the forecast cannot drift from the outcome.
--
-- THE CARRY IS GONE WITH THE BLEND. A share-weighted sum of several tables produced fractions, so a
-- remainder had to ride in char.growthCarry until it added up to a point -- which is why a forecast
-- could legitimately differ between two levels that grew identically. One table of whole numbers has no
-- remainder to carry, so the forecast is now the same every level and says so.
function Growth.previewLevel(char)
    if not char then return {} end
    -- The native chart (Growth.chartOf): the class table and the body's own table, or its whole
    -- authored chart. The randomized bonus (Growth.BONUS_POINTS) is not in it -- it is not known until
    -- the level lands -- and the sheet says so beside the forecast.
    return Growth.chartOf(char, true)
end
-- Catch `char` up to `targetLevel`. Idempotent: never runs backward, so calling it again at the same
-- level does nothing. Returns { fromLevel, toLevel, class, levels, gains } when the character actually
-- advanced, or nil when it was already caught up. `class` is the class the growth was taken from,
-- which is now the class the body is DECLARED in rather than a reading of what it swung.
--
-- WHAT THIS USED TO DO, because the shape of the function still carries the marks. A level was
-- apportioned across everything cast since the last one and baked as a share-weighted blend, with the
-- remainder carried in char.growthCarry and a per-key ledger of credited levels written to
-- char.growthBy. All three are retired: the blend because growth is a declaration now (Growth.classOf),
-- and growthBy because the class level it fed is read off cumulative technique instead
-- (Class.classLevel), which is one ledger where there were two that could disagree.
--
-- Levels already credited are still never revisited, so a stat can only ever go UP. That mattered more
-- under the blend -- re-apportioning history against a changed reading could have taken max health off
-- a body that switched direction -- and it holds here for the same reason: a player who changes class
-- keeps everything the old one grew.
--
-- The technique checkpoint stays. It is no longer what growth reads, but it is what the battle summary
-- reports a level against (Character.techniqueSinceLevel), and it is a SNAPSHOT rather than a wipe:
-- the ledger is also the wallet and the class level, so clearing it would pay for a level by deleting
-- money and history.
--
-- A multi-level jump (a roster catching up on load) applies the class's table once PER LEVEL rather than
-- as one batch, so three levels at once land exactly where three separate levels would.
-- `opts.seed`, when given, rolls the randomized bonus (Growth.bonusFor) on every level crossed, and
-- `opts.native` grows by the body's native chart (Growth.chartOf); only the player's company passes
-- them (Player.levelCompany, Player.recruit).
function Growth.resolve(char, targetLevel, opts)
    char.level = char.level or 1
    if char.level >= targetLevel then return nil end

    local fromLevel = char.level
    local native = opts and opts.native
    local class = Growth.chartClass(char, native)
    local seed = opts and opts.seed

    -- Checkpoint: from here on the level-up reading is the delta above these amounts.
    char.techniqueAtLevel = char.techniqueAtLevel or {}
    for key, amount in pairs(char.technique or {}) do
        char.techniqueAtLevel[key] = amount
    end

    local totalGains = {}
    while char.level < targetLevel do
        char.level = char.level + 1
        for stat, amount in pairs(Growth.applyLevel(char, class, Growth.bonusFor(char, char.level, seed), native)) do
            totalGains[stat] = (totalGains[stat] or 0) + amount
        end
    end

    return { char = char, fromLevel = fromLevel, toLevel = char.level, class = class,
             levels = char.level - fromLevel, gains = totalGains }
end

return Growth
