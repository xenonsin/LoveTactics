-- Item POWER GRADE: what a thing is worth, read without looking at where it sits on a shelf.
--
-- THE PROBLEM THIS EXISTS TO FIX. Every shelf gate in the game was written by one pass
-- (tools/unlock_rescale.lua), which ranked each house's stock by `(retired wave enum, PRICE, id)` and
-- spread it evenly by COUNT. Price is a cost, not a grade, and it does not even sort by power -- it
-- sorts by CATEGORY, because the types are priced on different scales for reasons that have nothing to
-- do with strength (a consumable is cheap for being one-shot, a passive dear for being permanent).
-- Measured across the 484 priced items, the last third of every shelf came out 35% passive utilities
-- and 2% consumables. That is the ranking, not a coincidence.
--
-- It stopped being cosmetic when the slot became the grade: Balance.slotTarget reads `unlockLevel` and
-- GRANTS an item its magnitude. So the power ladder is anchored on a field that was assigned by price,
-- and Balance.itemMagnitude cannot notice, because it derives the target it checks from the same field.
--
-- SO THE GRADE MAY NEVER READ `unlockLevel` OR `price`. Not as a hint, not as a tiebreak. Both are
-- downstream of it now (grade -> slot -> price), and a grader that peeked at either would be the same
-- tautology this file was written to break -- the one Balance.slotAnchors' header already describes,
-- where a target read off the audited data raises itself to meet whatever it was supposed to judge.
-- The rule has a second payoff: 166 quest rewards carry NEITHER field, and a grade that leaned on
-- them could not have graded a single one. (Those items all read as slot 0 to Balance today, which is
-- why a reward handed over at the end of a line is held to opening-shelf magnitude.)
--
-- THE UNIT IS DAMAGE, against the reference body, at one fixed standing (Grade.PRESTIGE). Everything
-- converts through Grade.turnValue() -- what one body's turn is worth in damage -- so a stun and a
-- fireball and a +3 charm are quoted on one scale. Authored knobs below are in TURNS and PERCENT,
-- which is what a designer can argue about; the arithmetic that turns those into damage stays here.
--
-- IT IS A MARGIN, NOT A TOTAL. An active item is graded on what it adds to the turn it is spent on,
-- NET of the swing it replaces (Grade.turnValue), because spending your action on it means not
-- swinging. A passive is graded on what it adds to every turn, with nothing subtracted -- it costs no
-- action. That is what makes a charm and a greataxe comparable at all: both answer "how much better is
-- this turn for having brought it", and neither answer needs the other item's slot.
--
-- A GRADE MAY COME OUT NEGATIVE, and that is a reading rather than a fault. Netting off the turn an
-- active costs means an ability that spends the whole turn to do less than a swing scores below zero,
-- which is the correct thing to say about it (ability_pull -- one body hauled one tile, no damage --
-- is the standing example). Nothing is clamped, because clamping would pile every weak item at zero
-- and take the ranking away exactly where it is most useful.
--
-- WHAT IT DOES NOT PRICE, said out loud. A consumable is graded per ACTIVATION, exactly like an
-- ability -- the fact that you only get one is a PRICE matter (Vendor pricing applies the one-shot
-- discount), not a power matter. Grading the one-shot-ness here as well would bill it twice and drain
-- every consumable back to slot 0, which is the mirror of the bug above rather than a fix for it.
--
-- WHERE THE NUMBERS COME FROM. An item's effect is a Lua function, so it is not read by scanning
-- source -- it is DRY-RUN through Combat.abilityOutput, the same inert replay the inventory tooltip
-- uses. That is the game's own answer to "what does this do", it already handles AoE, carried
-- statuses, summons and placed ground, and it is preview-safe by construction. Statuses are then
-- valued off their OWN blueprint fields (duration, magnitude, the disable flags), so a status retuned
-- in data/status moves every item that inflicts it. Traits cannot be derived -- they are hook
-- functions -- so they carry an authored `grade`, in turns, and fall back to a shape-based estimate
-- until one is written.

local Balance = require("models.balance")
local Combat = require("models.combat")
local Item = require("models.item")
local Status = require("models.status")
local Trait = require("models.trait")

local Grade = {}

-- ---------------------------------------------------------------------------
-- Authored: the knobs. In turns and percent -- the only numbers in this file.
-- ---------------------------------------------------------------------------

-- The ONE standing every item in the game is read at. Fixed on purpose: a grade evaluated at each
-- item's own gate would be reading the slot through the back door, and the whole point is a ruler that
-- does not move when the thing it measures does. Mid-campaign, so neither the opening shelf nor the
-- capstone is measured at the far end of a curve it never really fights at.
-- ---------------------------------------------------------------------------
-- AND THE RULER MOVED WITH THE LADDER (2026-09-22), DELIBERATELY.
-- ---------------------------------------------------------------------------
--
-- Everything above is why this is FIXED -- a measure that followed each item's own gate would be
-- reading the slot through the back door -- and that argument is untouched. What changed is what a
-- standing of 6 CONVERTS TO. It went through Growth.levelForPrestige, a campaign mapping at two
-- prestige per level, and came back level 3; Balance asks Descent.expectedLevel now and the same rung
-- is level 19, because that is the body the rift actually fields there.
--
-- SO THE RULER IS STILL FIXED, AND IT IS FINALLY FIXED ON SOMEBODY WHO EXISTS. The alternative was to
-- pin this file to the old conversion and keep grading against a level-3 reference the game stopped
-- fielding when the ladder was re-cut -- a stable ruler measuring in a unit nothing uses.
--
-- IT RE-TIERS THE CATALOGUE, and that is the accepted cost rather than a surprise: a grade decides
-- `unlockLevel` (tools/grade_report.lua), which decides the shelf and the drop bands, so this owes
-- `. grade-report apply`, `. drop-tier apply` and `. balance-rescale apply` iterated to a fixed point.
Grade.PRESTIGE = 6

-- A reference fight, in turns. What a persistent thing gets to do before the fight is over -- a
-- summon's lifetime, a hazard's occupancy, the horizon a per-turn passive is worth anything over.
-- docs/balance.md's TTK bands put a four-strong field at "a handful of exchanges"; this is that.
Grade.FIGHT_TURNS = 8

-- Bodies an area effect actually catches. NOT the footprint's cell count -- a field is four a side
-- (docs/deployment.md), they do not stand in a block, and a grader that multiplied by nine cells would
-- rate every radius-1 spell as the best item in the game. These are what a competent cast lands.
Grade.EXPECTED_BODIES = {
    [1] = 1,     -- single target
    small = 2.1, -- radius 1 / a 3-wide arc / a 2-long line: the common case
    large = 2.8, -- radius 2+ / a long line: worth more, but the field is still only four deep
}

-- The most one APPLICATION of a status may be worth, in turns, however many of the fields above it
-- happens to set. The components are additive and several statuses set four or five of them: Frozen
-- shoves initiative, disables reactions, interrupts a channel AND opens a vulnerability, which summed
-- to better than two turns off one cast. That made a single-target bolt out-rank an area spell, which
-- is the wrong answer to a question the anchor pairs already settle -- so the ceiling is stated here
-- rather than by quietly shaving whichever component was most convenient.
Grade.STATUS_VALUE_CAP = 1.5

-- What one application of a status is worth, in TURNS of the body it lands on, by what the status
-- DOES. Read off the status blueprint's own fields (models/status.lua's contract), so retuning a
-- status in data/status moves every item that inflicts it and nothing has to be restated here.
--
-- Durations scale these, except where noted: a disable is worth its share of every turn it covers.
Grade.STATUS_TURNS = {
    disablesActions = 1.0,  -- the whole turn: it cannot act
    blocksMove = 0.35,      -- it may still act, it just cannot go anywhere
    stopsMovement = 0.35,
    untargetable = 0.5,     -- defensive: half a turn's worth of blows go nowhere
    disablesWeapon = 0.5,   -- half a kit
    silencesMana = 0.5,
    deniesMagic = 0.5,
    disablesTraits = 0.25,
    disablesReactions = 0.15,
    interruptsChannel = 0.2, -- one-shot, not per turn: it drops what was being held
    preventsDeath = 1.5,    -- one-shot, and the largest single thing a status can be
    reflects = 0.6,
    lifesteal = 0.3,
}

-- One-shot entries above: valued once, not multiplied by how long the badge lingers.
Grade.STATUS_ONESHOT = { interruptsChannel = true, preventsDeath = true }

-- The most turns a status is paid for, however long its badge runs. A duration multiplier with no
-- ceiling says a 30-tick Invisible is worth six turns of not being shot at, which priced three rogue
-- items at four times anything else on their shelf. It is not worth six turns because the fight does
-- not stand still for it: the body gets cleansed, or killed, or simply walks out of relevance.
Grade.STATUS_MAX_TURNS = 3

-- A vulnerability window is worth the matching hits that land in it, and nothing at all to a party
-- carrying the wrong damage type. Hits are capped because a window is a window -- the field is four
-- deep and they do not all reach the same body.
Grade.VULNERABLE_MAX_HITS = 1.5
Grade.VULNERABLE_TAG_MATCH = 0.6

-- Putting a fallen body back on the board, in turns. The largest single verb an ability has: it is a
-- body's remaining turns, plus the ones the party does not spend covering the hole where it stood.
Grade.REVIVE_TURNS = 3.5

-- STATUSES WHOSE MECHANIC IS NOT IN A FIELD, in turns, authored one by one.
--
-- Everything above this reads a status blueprint and derives. These 31 cannot be derived by anything,
-- because what they do does not live in data at all -- Taunt is an AI redirect in models/ai.lua, Charm
-- flips a side, Knell is a branch in Status.tick, Wild Shape swaps the whole body. A grader that only
-- read fields scored every one of them at zero, which read the Bastion's entire control kit -- the
-- house whose whole trade is deciding where you stand -- as worth nothing, and buried it at slot 0.
--
-- Authored in TURNS, the same unit as everything else here, and stated as a judgement rather than
-- measured, because there is nothing to measure. A blueprint may override with its own `grade` field.
-- Zero is a real entry and not an omission: Channeling and Given Guard are COSTS their bearer pays,
-- and a grader that scored them as gains would pay an item for its own downside.
Grade.STATUS_GRADE = {
    -- Control: the turn belongs to somebody else now.
    status_charm = 2.2,          -- it fights for you: their turn denied and yours gained
    -- A pig, for the twelve ticks it lasts. The disable is not in any field and cannot be: what the
    -- victim loses is everything data/characters/character_pig.lua does not have, which is items and
    -- fangs. The derivation saw only the two flags the badge does carry (a channel dropped, reactions
    -- off) and read the strongest removal spell on the shelf at half a turn -- second-worst item in the
    -- Arcanum. Valued instead at STATUS_TURNS.disablesActions for every turn it covers, because that is
    -- exactly what it is: 12 ticks is 2.4 turns in which the body can walk and do nothing else.
    -- Balance.MAGNITUDE_WAIVERS already says the same thing from the other end -- the Swineherd's Wand
    -- is excused its damage because "polymorph removes the body from the fight outright".
    status_polymorph = 2.4,
    -- TAUNT WAS 1.3, PRICED AS A STEER, AND IT IS A COMPULSION NOW. The old weight was honest about
    -- what the status did at the time: the victim "must swing at the taunter", which the planner read
    -- as one more consideration. It takes the victim'"'"'s CONTROL now -- the body is driven at the taunter
    -- and its owner gets no say for the duration (data/status/status_taunt.lua) -- and on a player
    -- unit that used to be worth literally nothing at all, since the compulsion lived only in the
    -- enemy planner.
    --
    -- Placed between the two it is now bracketed by, rather than picked. Charm (2.2) is this plus the
    -- side flip: their turn denied AND yours gained. Polymorph (2.4) denies the turn outright. This
    -- denies the CHOICE and leaves the turn -- the body still swings, at a target it did not pick --
    -- so it sits below both and well above a nudge.
    status_taunt = 1.8,
    -- COILED is the circle's tether and it is priced against Sworn's shape rather than against a
    -- disable, because it disables nothing: the victim keeps its whole turn and pays for where it
    -- spends it. A toll a careful company can decline to pay most turns, and cannot decline forever --
    -- under the 1.3 a plain steer used to cost, and well under anything that takes an action away.
    status_coiled = 1.1,
    status_knell = 3.0,          -- a kill on a clock, if the clock is allowed to run out
    status_downed = 2.5,         -- a body off the board, short of a corpse
    status_interred = 1.0,       -- every heal lands as a wound: it cannot be saved
    status_unclosing_wound = 0.9,-- cannot be healed at all
    status_sealed_hour = 0.6,    -- damage and healing held, then settled at once
    status_conjoined = 1.2,      -- wounds shared across the binding
    status_blind = 0.6,          -- range cut to arm's length
    status_limned = 0.4,         -- lit up however well it hid
    status_struck_ledger = 0.5,  -- lit up, and worth coin when it falls
    status_bleed = 0.7,          -- it pays to move, so it stops moving
    status_rimebitten = 0.8,     -- extra cold on every hit that lands

    -- Tempo and reach, on your own side.
    status_hasted = 1.4,         -- costs halved for four turns
    status_empowered = 0.5,      -- one stored blow
    status_graven = 0.7,         -- cheaper inside your own circle
    status_second_utterance = 1.0, -- one channel resolves at once: a wind-up refunded
    status_steady_breath = 0.4,  -- one wind-up, 2 ticks shorter
    status_open_account = 1.2,   -- wounds settled out of the purse instead of the body
    status_intercession = 1.5,   -- their blows heal you

    -- Guard, lent and taken.
    status_defending = 0.5,      -- braced until your next turn
    status_lent_guard = 0.6,     -- wearing somebody else's plate
    status_shared_burden = 0.9,  -- half of every wound borne by the one who swore it
    status_given_guard = 0.0,    -- the COST half of lending it: the giver stands thinner

    -- Strength, taken and worn (data/items/ability/ability_sap.lua). The same two-badge shape as the
    -- guard pair above, with one difference that decides both numbers: NEITHER half is a cost. Sap
    -- takes Damage off a foe and puts it on the thief, so the debuff and the buff are both bought by
    -- the same swing and both are priced at their weight -- unlike Given Guard, which is what the
    -- lender pays and so grades at nothing.
    --
    -- Authored because the derivation cannot see either one: both route their magnitude through
    -- `magnitudeStat` rather than a static `statBonus`, since the amount is decided per cast (capped
    -- at the arm being robbed). The stat-swing branch below reads `statBonus` only, so a derived read
    -- of these two would be a flat zero -- the whole ability graded as an ordinary jab, which is what
    -- it did while it was still a stamina drain.
    status_stolen_strength = 0.7, -- +4 Damage for 2.4 turns, on a body that CHOOSES to swing: more
                                  -- than Empowered's one stored blow above, so it prices above it
    status_sapped = 0.55,         -- the same 4 off a foe, discounted for the turns it may not swing

    -- Wearing another body: a whole second kit for a while. The `transform` verb prices the swap
    -- itself (Grade.VERB_TURNS), so these price only what the shape is worth once worn.
    status_wild_shape_bear = 1.2,
    status_wild_shape_wolf = 1.2,
    status_wild_shape_raven = 1.2,

    -- Bodies the player fights rather than buys. Graded so a bestiary sweep reads the same scale.
    status_enraged = 1.5,
    status_wrath = 1.5,
    status_roaring = 0.8,
    status_sworn = 0.6,
    status_channeling = 0.0,     -- a wind-up in progress: the cost, not the payoff
}

-- A stat point, in damage per turn, for the stats a status or an item bonus can move. An attack stat
-- is worth its face value every swing; defence is worth what it stops; a point of speed or move is
-- worth a slice of a turn. Authored rather than derived because a derivation would have to assume a
-- body, and these are the same for every body by design.
Grade.STAT_VALUE = {
    damage = 1.0,
    magicDamage = 1.0,
    defense = 0.9,
    magicDefense = 0.9,
    health = 0.12,       -- a point of health is a fraction of a blow
    speed = 0.06,        -- ticks; a turn is Status.TICKS_PER_TURN of them
    movement = 0.55,     -- a tile of reach every turn, and the commonest bonus on the shelf
    range = 0.15,
    stamina = 0.05,
    mana = 0.05,
    -- THE TWO ACCURACY STATS (docs/accuracy.md), and the only two entries here that were derived
    -- rather than judged -- because unlike the rest they resolve to arithmetic this file already
    -- knows. Both are read at the reference band, where a shown hit chance sits near 85.
    --
    --   skill  +2 Hit, which 2RN turns into +1.14% of a landed turn ...... 1.14%
    --          +0.5 crit point, and a crit adds 2 extra multiples (x3) ... 1.00%
    --                                                              total   2.14%  ->  0.19
    --
    --   luck   -1 Hit against you, ie -0.57% of what lands ............... 0.57%
    --          -1 crit point off every attacker, x2 multiples ........... 2.00%
    --                                                              total   2.57%  ->  0.23
    --
    -- LUCK IS WORTH MORE THAN SKILL, and that is structural rather than a thumb on the scale: skill
    -- adds HALF a crit point per point where luck denies a WHOLE one. It is also why luck reads as a
    -- defensive stat that quietly does something offensive-feeling -- most of its value is in the crits
    -- that never happen to you, not in the blows that miss.
    --
    -- Rounded up a hair from the derivation on both, because the arithmetic above prices only what the
    -- stats do to DAMAGE, and both also decide whether an on-hit status lands at all -- which this file
    -- has no way to fold in (see "What it cannot see" in docs/shelf.md).
    skill = 0.2,
    luck = 0.25,
}

-- Trait value when the blueprint has not authored one, in turns per fight, by the hook it hangs on.
-- A floor and an honest admission: a trait is a Lua function and nothing here can read what it does.
-- The report marks every trait still riding this estimate so the authored weights can land where they
-- actually change a ranking, rather than all 114 up front.
--
-- SCALED OFF THE ABILITY, not guessed. These were first written as fractions of a turn, and because
-- every utility on the shelf is a trait in a wrapper, that one number decided the rank of a whole item
-- type -- it buried all 67 of them below every weapon in the game, which is not a finding, it is the
-- default leaking. The band comes from what a trait IS instead: a passive mini-ability that fires a few
-- times a fight without being cast. An ability's margin is worth roughly a turn and a half; a trait
-- that fires two or three times for about half an ability's effect is therefore two to three turns
-- across a fight, and that is the range below.
--
-- It is still an estimate and the report still marks every item riding one. What this buys is that the
-- estimate is now the right ORDER OF MAGNITUDE, so a ranking built on it is worth arguing with.
Grade.TRAIT_DEFAULT_TURNS = {
    onDamaged = 3.2,       -- fires when hit, which in a real fight is often
    onCombatStart = 2.4,   -- once, but it shapes the whole fight
    onCast = 2.0,
    onAnyCast = 2.0,
    onStatusApplied = 2.0,
    onAnyDeath = 1.6,
    onDeath = 1.2,
    countersSpell = 2.8,
    revivesOnLethal = 5.5,  -- a body that does not fall is the largest thing a trait does
    default = 2.0,
}

-- A cooldown caps how often a trait can pay out. Ticks -> triggers per reference fight.
Grade.TRAIT_COOLDOWN_FLOOR = 0.35

-- Authored trait weights, in TURNS OF ADVANTAGE PER FIGHT -- the unit every knob in this file is
-- quoted in. A trait is a hook function, so this is the one input models/grade.lua cannot derive:
-- each number here is a judgement, weighed on the bench and stated rather than measured.
-- Grade.traitValue reads this before it falls back to the shape estimate above.
--
-- WHERE THE ESTIMATE WAS WORST, for the record, because it says what the shape estimate cannot see.
-- Alchemist's Reservoir and Overchannel both seeded at the floor -- their blueprints are a name and a
-- flag, with the behaviour living in models/combat.lua -- and both were judged at 4.5: "cast anyway
-- when the pool is dry" is a rule about the whole fight, and nothing in the trait file says so. The
-- inverse happened too: Demon Ascendant and Contagion seeded reactive and were judged at 0.5.
Grade.TRAIT_GRADE = {
    -- THE BUILD ENGINES (docs/engines.md, 2026-11-18). Every piece is weak alone by design, so each is
    -- weighed as the piece it is and not as the engine it completes: a builder or a keeper near a
    -- reflex's 2.0, a grid joker or a payoff that reads the build near 2.5.
    trait_afterimage =                  2.0,  -- barrier per quick action
    trait_bastion =                     1.5,  -- the barrier stops wearing off (needs a barrier)
    trait_brimming =                    2.0,  -- overheal becomes barrier
    trait_charnel_tithe =               1.5,  -- each corpse a Corpse Burst eats is worth 3 more
    trait_guard_barrier =               1.5,  -- a guarded blow banks as barrier
    trait_hemophage =                   2.0,  -- a fallen foe's Bleed jumps
    trait_hollow_idol =                 2.5,  -- +2 an ability per empty cell
    trait_overflowing_cup =             1.5,  -- a full chi bank spent quickens
    trait_rampart_buckle =              2.0,  -- barrier per shield beside it when hit
    trait_reactive_blasts =             2.0,  -- bombs leave reaction ground
    trait_reapers_ledger =              2.5,  -- a kill refunds and strides
    trait_sanguine_font =               2.5,  -- +3 to the next ability per self-wound
    trait_scab =                        2.0,  -- a kill heals the turn's blood
    trait_shared_rampart =              2.0,  -- the barrier covers allies beside
    trait_static_focus =                2.0,  -- +1 magic damage per Storm consumed
    trait_storm_vessel =                1.0,  -- +1 magic defense per Storm held
    trait_tempo_on_the_move =           1.5,  -- walking keeps Tempo
    trait_votive_flame =                1.5,  -- Radiance becomes wind-up
    -- THE AVATAR'S BONDS (models/bond.lua). Never on an item -- Bond.traitsFor hands them to an A-rank pair
    -- for a fight -- so no shelf prices them; weighed for the record against what they mirror. The
    -- follow-up is Follow-Up's pile-on narrowed to one striker and made free, so the same 3.0; Stand Firm
    -- fires only on a fall, a rare and late moment, so it sits at Second Wind's 2.0.
    trait_bond_follow_up =              3.0,  -- Follow-up (bond A)
    trait_bond_stand_firm =             2.0,  -- Stand Firm (bond A)
    -- THE CURSE-COUNTING SHELF (docs/curses.md). All three are worth what the company has agreed to
    -- carry, which the dry run cannot see: the bench reads a body with no hexes on it, where the whole
    -- point of the piece is a body with several. Weighed by judgement against the items they ride --
    -- The Gathered Weight is a +8 attack charm on the build it is for and a dead cell otherwise.
    trait_common_burden =               2.0,  -- Common Burden (armour, but it reads the whole line)
    trait_tether =                      2.0,  -- Tethered (a curse's own rule; a cost, not a gift)
    trait_gathered_weight =             4.0,  -- Gathered Weight
    trait_blood_price =                 0.5,  -- Blood Price
    trait_boss_phases =                 0.5,  -- Demon Ascendant
    trait_contagion =                   0.5,  -- Contagion
    trait_devotion_unbidden =           0.5,  -- Unbidden
    trait_jealous_resin =               0.5,  -- Jealous Resin
    trait_arcane_conduit =              1.0,  -- Arcane Conduit
    trait_second_utterance =            1.0,  -- Second Utterance
    trait_battle_casting =              2.0,  -- Battle Casting
    trait_breakers_harness =            3.0,  -- Breaker's Harness
    trait_cutpurse_tally =              3.0,  -- Cutpurse's Tally
    trait_dampening_oath =              3.0,  -- Dampening Oath
    trait_deaths_dividend =             3.0,  -- Death's Dividend
    trait_gaunt_vigil =                 3.0,  -- Gaunt Vigil
    trait_quarrys_due =                 3.0,  -- Quarry's Due
    trait_skirmishers_momentum =        3.0,  -- Skirmisher's Momentum
    trait_spell_eater =                 3.0,  -- Spell Eater
    trait_substitution =                3.0,  -- Substitution
    trait_unrelieved =                  3.0,  -- The Unrelieved
    trait_vow_marked =                  3.0,  -- Vow-Marked
    trait_wardens_parry =               3.0,  -- Warden's Parry
    trait_wardens_writ =                3.0,  -- Warden's Writ
    trait_alchemists_reservoir =        4.5,  -- Alchemist's Reservoir
    trait_battleborn =                  4.5,  -- Battleborn
    trait_falconers_hawk =              4.5,  -- Falconer's Hawk
    trait_magic_denial =                4.5,  -- Magic Denial
    trait_overchannel =                 4.5,  -- Overchannel
    trait_watching_the_shoulder =       4.5,  -- Watching the Shoulder
    trait_whirl_answer =                4.5,  -- Whirl Answer
    trait_wolf_companion =              4.5,  -- Wolf Companion
    trait_wrath_rising =                6.0,  -- Rising Wrath
    -- Wrath's rule one rank down: one term instead of two (blows taken, no missing-health curve) and a
    -- hard ceiling of 12. Worth appreciably less than the uncapped compounding parent, and more than a
    -- flat bonus because you still choose whether to feed it.
    trait_kindling =                    3.0,  -- Kindling

    -- THE SEVEN LIEUTENANT RELICS (models/descent.lua's DROPS). Each is a BASELINE that works with its
    -- partner still underground, plus a synergy term that only fires while its general's relic is on the
    -- same bearer -- so the honest weight is the baseline plus a share of the pair. A build-around is not
    -- worth its ceiling to a company that has beaten one of the two floors it takes to assemble.
    --
    -- Anchored against Rising Wrath at 6.0 (the uncapped parent) and Kindling at 3.0 (one capped term).
    trait_larder =                      3.0,  -- Larder -- live damage off health held above half
    trait_beggars_due =                 3.0,  -- Beggar's Due -- conditional damage; the condition is common late
    trait_covetous_eye =                3.0,  -- Covetous Eye -- conditional damage, unconditional while a copy stands
    trait_glossed =                     3.0,  -- Glossed -- mana per enemy working; pays a caster and nobody else
    trait_kept_watch =                  3.0,  -- Kept Watch -- capped armour, a point per foe you bind
    trait_anvil_face =                  4.5,  -- Anvil's Face -- capped armour alone, uncapped beside the Mail
    trait_assayers_tally =              4.5,  -- The Tally -- a live purse read plus a per-theft notch

    -- THE TWO BEAR TRAITS. Both judged here rather than adopted, because the shape estimate reads both
    -- of them wrong in the same direction: it sees `onCast` and `onAnyDeath` hooks and prices how OFTEN
    -- they fire, and for these two the whole question is what they are worth WHEN they do.
    --
    -- Fury Swipes is Kindling's shape almost exactly -- one term, capped, and fed by a choice the bearer
    -- keeps making -- so it is anchored there. The ceiling is four stacks at 2 apiece, which comes to
    -- what status_vulnerable_slash grants in a single cast, and it costs four CONSECUTIVE landed blows
    -- on one body to reach. Two things pull against each other and cancel: the wound is on the body
    -- rather than the pair, so the whole party spends it (up), and it decays the moment the bearer stops
    -- working it, and a miss breaks the chain outright (down). The party share is the reason it is not
    -- graded below Kindling; the decay is the reason it is not graded above.
    trait_fury_swipes =                 3.0,  -- Fury Swipes -- capped, compounding, and the party's to spend
    -- Bereaved is the one trait in this table its bearer cannot cause. Demon Ascendant sits at 0.5 as
    -- the closest structural sibling -- a reactive boss rule off a threshold -- and this is graded a
    -- little above it for one reason and one only: when it does fire it is a flat permanent damage bump
    -- for the rest of the fight, where Ascendant is a script that may spend its stage on a log line. It
    -- is not graded higher than that, because a competent party may simply decline to trigger it and
    -- then the trait is worth exactly nothing all fight -- which is the whole design (trait_bereaved).
    trait_bereaved =                    1.0,  -- Bereaved -- one shot, permanent, and the player's to refuse
    -- The other half of that bond, and the cheapest thing in this table: it fires on the bearer's own
    -- DEATH, and what it does is take a body off the board on the side that just lost the fight's
    -- centrepiece. It cannot win anything -- by the time it fires she is already down -- so it is graded
    -- at the floor beside the other reactive boss rules. It is here for the beat, not for the bench.
    trait_orphaned =                    0.5,  -- Orphaned -- her cub leaves when she does
    -- The player's half of that bond (utility_the_yearling_pelt). Graded at Bereaved's weight and not
    -- above it: it is one shot, it is permanent for the battle, and it cannot be farmed -- the trigger
    -- is losing one of your own, which no company plays toward. Blood Fever sits higher for the mirror
    -- reason, being fed by the bodies you are making anyway.
    trait_bereft =                      1.0,  -- Bereft -- one ally, once, and you cannot want it

    -- THE SPIDER LINE (2026-09-23), judged against their nearest neighbours in this table.
    -- Silkfoot is a terrain answer on one ground plus a small haste there: Slipchain-shaped (a status
    -- immunity bought with a slot), so under Slipstep. The Still Hunt is Fury Swipes' shape -- capped,
    -- fed by a choice the bearer keeps making -- and graded a notch under it, because the choice is to
    -- NOT move, which a front line rarely can. Tremor Cord waives only sight against one status: narrow,
    -- Marksman's Lens' half without its damage. Castoff is Last Stand's shape (once, at a threshold) with
    -- a cleanse and a turn of cover in place of a barrier and a permanent bump, so a point under it.
    -- Feels the Web and Moult are boss rules on one creature and sit at the reactive-rule floor.
    trait_silkfoot =                    2.0,  -- Silkfoot -- web does not catch you, and you act sooner on it
    trait_still_hunt =                  2.5,  -- The Still Hunt -- a quarter of Damage per unmoved turn, max 3
    trait_tremor_cord =                 1.5,  -- Tremor Cord -- sight through cover to a Rooted foe
    trait_castoff =                     2.0,  -- Castoff -- once at half: cleanse and a turn unseen
    trait_feels_the_web =               0.5,  -- Feels the Web -- the Larder Mother's reach
    trait_moult =                       0.5,  -- Moult -- the Larder Mother's half-health turn

    -- THE MANTICORE (2026-09-23), the same way. Quillhide is Spongeflesh's shape -- a status handed to
    -- whoever strikes you in melee -- and graded with it: no damage, a setup for somebody else's pierce.
    -- Barbed Fletching lays the same stack on every landed weapon blow, a standing coating capped at
    -- Vulnerable: Pierce, so a point over. Bristle is Thorns turned into an area on a damage bank, with
    -- a stack on top and a lighter blow, and sits a notch under Thorns. Man-eater is a boss rule on one
    -- creature and sits at the reactive-rule floor.
    trait_quillhide =                   1.5,  -- Quillhide -- melee strikers are Quilled
    trait_barbed_fletching =            2.5,  -- Barbed Fletching -- every landed weapon blow Quills
    trait_bristle =                     2.5,  -- Bristle -- every 15 taken, Quill everything close
    trait_man_eater =                   0.5,  -- Man-eater -- the Manticore's appetite

    -- THE CHIMERA (2026-09-23). Hearth Hunger is Constrictor's Due read against Burn -- a flat bite on a
    -- set-up body -- but a point lighter and on the weapon only, so it sits a notch under it. Serpent's
    -- Strike is a melee counter that answers once per coil and throws a thorn and a Poison rather than
    -- a swing, so it sits under Melee Counter's 3.0. The lion's two appetites are one creature's rules
    -- and sit at the reactive-rule floor.
    trait_hearth_hunger =               2.0,  -- Hearth Hunger -- weapon blows bite harder on the Burning
    trait_serpents_strike =             2.0,  -- Serpent's Strike -- a coiled tail bites the first striker
    trait_eats_what_is_cut =            0.5,  -- It Eats What You Cut Off -- the Chimera eats its heads
    trait_unfed =                       0.5,  -- Unfed -- a turn with nothing to do comes round sooner

    -- THE WYVERNS (2026-09-23). Tailwind is conditional Avoid a body has to keep earning by standing
    -- apart -- worth real survival, and nothing at all once anybody closes -- so it sits at a charm's
    -- defensive middle. Plummet is a Running Shot rider on the melee side, a quarter of Damage behind a
    -- three-tile run. Lead the Wind is an aura rule on one creature and sits at the reactive-rule floor.
    trait_tailwind =                    2.0,  -- Tailwind -- Avoid while no foe is beside you
    trait_plummet =                     1.5,  -- Plummet -- a quarter of Damage after a three-tile run
    trait_lead_the_wind =               0.5,  -- Lead the Wind -- the Alpha Wyvern's flight

    -- THE SABERTOOTHS (2026-09-23). The Stalker's Mantle is one forced critical a fight, and only off a
    -- tile no foe can see -- an archer's opening shot tripled, once -- so it sits a notch over Plummet.
    -- The Unbroken Stalk keeps a hidden body hidden past a kill: survival worth real turns, but only for
    -- a build that is hiding and finishing already, so a charm's defensive middle. The Trophy Cord is
    -- flat Damage that has to be collected a kind at a time and empties every trip; at a full +10 it is a
    -- strong charm, and most of a trip it is not full.
    trait_stalkers_mantle =             1.5,  -- Stalker's Mantle -- the first blow from cover is a critical
    trait_the_unbroken_stalk =          2.0,  -- The Unbroken Stalk -- a kill from hiding keeps you hidden
    trait_trophy_cord =                 2.5,  -- Trophy Cord -- +2 Damage per kind killed this trip, to +10
    -- Shrouded (the Shadow Mantle) is untargetability with a range on it and no clock: it never switches
    -- off, but it never hides you from a blade, a blast or the light, and a foe that walks in to three is
    -- not delayed at all. Priced as a strong defensive charm, under the Unbroken Stalk's kept hiding.
    trait_shadow_mantle =               1.5,  -- Shrouded -- cannot be targeted from more than 3 tiles away

    -- THE DWARVES (2026-09-24). Three are the race's own and never shelved, weighed as a body's rule. The
    -- Mithril Shirt is the one drop: no critical ever lands on its wearer, and once a fight a killing blow
    -- leaves it at 1 -- Second Wind's refusal, at a sliver rather than half. Two rules on one coat.
    trait_stout =                       1.0,  -- Stout -- cannot be robbed, and goes for loose gold
    trait_inheritance =                 1.5,  -- Inheritance -- a fallen kinsman's Share passes on
    trait_heir_of_all =                 2.0,  -- Heir of All -- every Share on the board comes to you
    trait_mithril =                     3.0,  -- Mithril -- never a critical, and once a fight a killing blow leaves 1

    -- THE KOBOLDS AND THEIR DRAGONS (2026-09-25). The race's two, the eggs' and the Godling's are a body's
    -- own and never shelved, weighed as one. Of the drops: Scurry is In and Out plus a -3 Defense opening for
    -- the next striker, a half-step up; the Scale is a Closed Ranks for everyone within two, worth a strong
    -- charm, and its Dragonkin is a rider that only a company hiring kobolds collects on.
    trait_pack =                        1.5,  -- Pack -- +2 per kinsman beside the target, to +6
    trait_devotion =                    1.0,  -- Devotion -- the Dragon's Eye near a dragon
    trait_dragonkin =                   0.5,  -- Dragonkin -- the kobolds rally and break on you
    trait_clutch =                      1.0,  -- Clutch -- brooded three times, hatch a Wyrmling
    trait_the_tithe =                   2.0,  -- The Tithe -- a worshipper beside you is eaten, for Glut
    trait_bare_patch =                  0.0,  -- The Bare Patch -- a weakness, not a gift
    trait_scurry =                      1.5,  -- Scurry -- step back after a blow, and Harry the foe
    trait_godlings_scale =              2.0,  -- You Are the Dragon -- allies within 2 gain damage and defense
    -- THE GOBLINS OF WRATH (2026-09-26). The race's two, the Brute's fuse, the Fanatic's flag, the Redcap's cap
    -- and the Wolf-Rider's saddle are a body's own and never shelved. Of the drops: Fire-Fed is a conditional
    -- +3 on ground the wraps lay themselves; Bottled Rage keeps the stacks its ability spends (the ability
    -- carries its own damage); the Dipped Cap is invisibility plus one certain critical per kill; the Pike's
    -- heal on a kill is a sustain rider.
    trait_blood_feud =                  1.0,  -- Blood Feud -- +2 against whoever last hit a goblin
    trait_mob_courage =                 0.0,  -- Mob Courage -- alone, cower: a weakness
    trait_pent_up =                     0.0,  -- Pent Up -- a death burst, the Brute's own
    trait_unsteered =                   0.0,  -- Unsteered -- the spin does not stop at lava: a weakness
    trait_drying_cap =                  0.0,  -- The Drying Cap -- a dry turn costs health; a kill heals
    trait_two_in_one =                  2.0,  -- Two in One -- the first lethal blow kills only half
    trait_fire_fed =                    1.0,  -- Fire-Fed -- +3 damage standing in fire
    trait_bottled_rage =                0.5,  -- Bottled Rage -- a stack per hit taken, to 5
    trait_dipped_cap =                  2.0,  -- The Dipped Cap -- a kill: Invisible, and a certain critical
    trait_redcaps_pike =                1.0,  -- Redcap's Pike -- a kill heals 20%
    -- THE ORCS OF WRATH (2026-09-26). Blood Up, the March, the Chain, the Blood Ring and the Warchief's rule are a
    -- body's own and never shelved. Of the drops: Proven (Orc Scars) is +2/+2 a kill to three; Unbroken and
    -- Warpaint are a streak that resets on a dry turn; the Belt halves all but one foe; the Torc is a heal and a
    -- stack per ally lost; Succession is a once-a-fight hand-on the ability pays for.
    trait_proven =                      1.5,  -- Proven -- a kill: +2 Damage and +2 Defense, to three
    trait_blood_up =                    0.0,  -- Blood Up -- the Berserker's streak and compulsion
    trait_unbroken =                    1.0,  -- Unbroken -- +2 a turn in a row this axe hits, to +10
    trait_warpaint =                    1.0,  -- Warpaint -- +2 a turn in a row any hit lands, to +10
    trait_the_march =                   0.0,  -- The March -- the drum steps the orc line
    trait_the_chain =                   0.0,  -- The Chain -- the ogre's leash, and Unchained
    trait_holding_the_chain =           0.0,  -- Holding the Chain -- the Handler points the ogre
    trait_the_blood_ring =              0.0,  -- The Blood Ring -- the alpha's arena
    trait_the_strongest_leads =         0.0,  -- The Strongest Leads -- the Warchief's presence and heir
    trait_pit_fighters_belt =           2.0,  -- Pit-Fighter's Belt -- half from every foe but the last struck
    trait_heirs_torc =                  1.0,  -- Heir's Torc -- an ally falls: heal 25%, +3 Damage, to three
    trait_succession =                  0.5,  -- Succession -- fallen, your boons pass to the strongest ally

    -- SUPERBIA, THE MORNING STAR (Pride's general). The Host and the Fall is her own and never shelved. Of the drops:
    -- Non Serviam sends one debuff a turn back (the relic); Light-Bearer is a Blind on every foe that looks; Flawless
    -- Form caps a wound at a quarter (the plate); the Mirror is two fragile bodies, once a fight.
    trait_non_serviam =                 1.5,  -- Non Serviam -- a foe's debuff rebounds onto whoever laid it
    trait_light_bearer =                1.5,  -- Light-Bearer -- foes that see you are Blinded for their turn
    trait_flawless_form =               1.5,  -- Flawless Form -- no blow takes more than a share of max health
    trait_the_host_and_the_fall =       0.0,  -- The Host and the Fall -- her two stages
    trait_mirror_of_the_morning =       1.0,  -- Mirror of the Morning -- two Reflections, once, below 2/3

    -- THE ANGELS OF PRIDE (2026-09-30). Incorruptible, the Turning, the Sentence and Hosanna are a body's own and
    -- never shelved; Keeping Watch is the bookkeeping half of Virtue's Aegis, which is graded as the cast. Of the
    -- drops: the Hymn is a standing Blessing on every ally within 2; the Burning One a Burn on whoever stays.
    trait_incorruptible =               0.0,  -- Incorruptible -- the race's wall against a foe's debuff and shove
    trait_the_hymn =                    1.5,  -- The Hymn -- turn's end: allies within 2 are Blessed
    trait_keeping_watch =               0.0,  -- Keeping Watch -- what Virtue's Aegis reads
    trait_the_burning_one =             1.0,  -- The Burning One -- a foe starting its turn beside you Burns
    trait_the_turning =                 0.0,  -- The Turning -- the Ophan's compulsion to strike
    trait_the_sentence =                0.0,  -- The Sentence -- the Throne's chain
    trait_hosanna =                     0.0,  -- Hosanna -- the Throne calls Heralds at each quarter

    -- THE ONI OF WRATH (2026-09-27). The Witch's Taint, the Clan Stands, Unmoved, the Keeper, the Lesson and the
    -- two sisters are a body's own and never shelved. Of the drops: the Horn is +3/+1 and a regen past half, with
    -- a crit taken snapping it; Borrowed Eyes is a reveal on a turn's end (the blind ward is weighed on the item).
    trait_the_horn =                    1.0,  -- The Horn -- below half, Horn Out; a crit taken snaps it
    trait_witchs_taint =                0.0,  -- The Witch's Taint -- the race's hunt of a hexed foe
    trait_the_clan_stands =             0.0,  -- The Clan Stands -- the General holds the clan up once each
    trait_unmoved =                     0.0,  -- Unmoved -- the Greatblade cannot be moved
    trait_keeper_of_horns =             0.0,  -- Keeper of Horns -- a horn beside the Priestess cannot snap
    trait_the_lesson =                  0.0,  -- The Lesson -- oni beside the master crit the more
    trait_the_horned_sister =           0.0,  -- The Horned Sister -- her sister falls: Full Horn Out
    trait_the_hornless_sister =         0.0,  -- The Hornless Sister -- mana drawn from her sister
    trait_borrowed_eyes =               1.0,  -- Borrowed Eyes -- Invisible foes within 4 are Limned

    -- THE ELVES OF PRIDE (2026-09-30), the approach's line. Untouchable, By Starlight, Will Not Admit the
    -- Wound and Renown are a body's own and never shelved. Of the drops: the Livery and the Circlet pay for staying
    -- whole, the Veil turns one blow a round at full health, the Sandals walk every hostile ground, the Laurel is a
    -- capped line-wide damage climb on kills.
    trait_unblemished =                 1.0,  -- Unblemished -- the race: a large lift until the first wound
    -- THE FACELESS OF ENVY (2026-10-03): the race foundation. A face is a whole body's kit, carried on one pool.
    trait_a_thousand_faces =            1.0,  -- A Thousand Faces -- the race: wears the face that answers the nearest foe
    -- SLOTH'S BESTIARY, FOUNDATION (2026-10-04): the troll race. Not playable, so a body's organ and never shelved.
    trait_indifferent =                 0.0,  -- Indifferent -- the troll race: never dodges, regrows unless burned
    -- THE CROWN'S BESTIARY, FOUNDATION (2026-10-09): the Archon race. Not playable, so both are a body's organ.
    trait_spirit_body =                 0.0,  -- Spirit Body -- the Archon race: a wisp walks back to raise the body
    trait_homeward =                    0.0,  -- Homeward -- the wisp's own walk home
    -- THE CROWN'S BESTIARY, SLICE E (2026-10-09): three organs, and four drops. The Cup is a rule a foe must play
    -- around within 2; the Mouth is a Gallows Seed with no cast, only beside a foe's patient; Two Heads is a banked
    -- extra strike paid for in slash wounds taken; Hydra's Blood is Poison on every blow plus a death spread.
    trait_lethe_haze =                  0.0,  -- Lethe Haze -- the Lethe-Drinker's organ
    trait_never_full =                  0.0,  -- Never Full -- the Hungry Ghost's organ
    trait_two_for_one =                 0.0,  -- Two for One -- the Lernaean Hydra's heads
    trait_cup_of_lethe =                2.0,  -- Cup of Lethe -- foes within 2 cannot repeat an ability
    trait_pinhole_mouth =               2.0,  -- Pinhole Mouth -- a foe's heal within 2 heals you
    trait_two_heads =                   2.0,  -- Two Heads -- slash taken banks extra strikes (up to 3)
    trait_hydras_blood =                2.5,  -- Hydra's Blood -- blows Poison; Poison spreads on a death
    -- end THE CROWN'S BESTIARY, SLICE E
    -- THE CROWN'S BESTIARY, SLICE A (2026-10-09): the Archons. The ward, the Duke's Ascension and Command are bodies'
    -- organs. Hold the Gate is the Warden's AND the Sentinel's post; the Mana Edge and Ascension are drops only.
    trait_ward_of_the_court =           0.0,  -- Ward of the Court -- a struck Archon is warded, on a cooldown
    trait_ducal_ascension =             0.0,  -- Ducal Ascension -- the Duke takes wisps and Ascends at three
    trait_ducal_command =               0.0,  -- Command -- the court near the Duke acts before the company
    trait_hold_the_gate =               1.0,  -- Hold the Gate -- standing still halves ranged blows on the line
    trait_mana_edge =                   1.0,  -- Mana Edge -- blows land on the lower defense, +3
    trait_ascension =                   1.0,  -- Ascension -- three downs: +6 Damage, +2 Movement for the fight
    -- end THE CROWN'S BESTIARY, SLICE A
    -- THE CROWN'S BESTIARY, SLICE C (2026-10-09): the hounds, the locusts and the Reaper. Hearth-Born, Each Head a
    -- Third, Honey-Cake, Seek Death and the Line are a body's own and never shelved. Of the drops: the Collar is
    -- fireproof summons that heal 3 in fire; Three Heads is two extra swings once, bought by its ability.
    trait_hearth_born =                 0.0,  -- Hearth-Born -- the hellhound heals and hits harder in fire
    trait_each_head_a_third =           0.0,  -- Each Head a Third -- Cerberus's bar is its three heads
    trait_honey_cake =                  0.0,  -- Honey-Cake -- a Cerberus head quieted by a Sleep or a draught
    trait_seek_death =                  0.0,  -- Seek Death -- the locust's sting holds at 1 and Torments
    trait_the_line =                    0.0,  -- The Line -- the Reaper's threshold, drawn on every bar
    trait_hearth_collar =               1.0,  -- Hellhound Collar -- summons fireproof, heal 3 in fire
    trait_three_heads =                 1.0,  -- Three Heads -- the next melee blow strikes two more beside you
    -- end THE CROWN'S BESTIARY, SLICE C
    -- THE CROWN'S BESTIARY, SLICE D (2026-10-09): the Hollow Crown's four drops. Its own four phases stay at the 3.0
    -- trait_hollow_crown always carried, below, so the stair's worth does not move with the rewrite. Wanting is the
    -- relic, weighed with the general's relics; the Omen is a whole line Hasted on a tell, capped once a foe a round;
    -- the Usurper is a foe's boons on a kill nearby; the Thorns tax a foe's every ability within 2.
    trait_wanting =                     2.0,  -- Wanting -- +3 Damage per different status on you
    trait_omen =                        1.5,  -- Omen -- a foe winds up, every ally is Hasted a turn
    trait_usurper =                     1.0,  -- Usurper -- a foe's boons pass to you when it falls within 3
    trait_crown_of_thorns =             1.5,  -- Crown of Thorns -- a foe within 2 loses a tenth per ability
    -- end THE CROWN'S BESTIARY, SLICE D
    -- THE RIFT'S ADVENTURERS, SLICE D (2026-10-09): the sixteen race items. Each is a clause on its class's own
    -- engine and does nothing off it -- a bow, a stance, a guard, a trap -- so each is weighed beside the class
    -- charm it sharpens. The race gate is not priced in: it decides who may carry the piece, not what it does.
    trait_mountains_root =              2.0,  -- Mountain's Root -- unmovable, unrobbable, and the line beside you
    trait_hoardkeeper =                 1.0,  -- Hoardkeeper -- no skim off you; a heap banks twice
    trait_flawless_shot =               2.0,  -- Flawless Shot -- while Unblemished, bow shots never miss, +1 reach
    trait_perfect_form =                2.0,  -- Perfect Form -- while Unblemished, the streak builds two a blow
    trait_blood_tally =                 1.5,  -- Blood Tally -- each Proven is a tenth of health spent, for Fury
    trait_trophy_banner =               1.5,  -- Trophy Banner -- an ally's kill in your banner's field: Proven
    trait_grudge_purse =                1.0,  -- Grudge Purse -- steals from the Feud never miss
    trait_never_alone =                 1.0,  -- Never Alone -- your own charges keep you from Cowering
    trait_many_hands =                  2.0,  -- Many Hands -- your traps beside the target count for Pack
    trait_dragon_kin =                  2.0,  -- Dragon-Kin -- your summoned beast is a dragon for the Eye
    trait_constrict =                   2.5,  -- Constrict -- a blow on a Poisoned foe Roots it
    trait_shed_skin =                   2.5,  -- Shed Skin -- once, below half: shed every status, heal a fifth
    trait_horned_fist =                 2.0,  -- Horned Fist -- Horn Out fills the chi bank
    trait_red_mark =                    1.5,  -- Red Mark -- a blink that kills sends you Horn Out
    trait_sworn_shield =                1.5,  -- Sworn Shield -- a blow taken for an ally Blesses it
    trait_well_stocked =                2.5,  -- Well Stocked -- each consumable has one more use a fight
    -- end THE RIFT'S ADVENTURERS, SLICE D
    -- SLOTH'S TROLLS (slice B, 2026-10-04). The Toll is the Toll-Troll's organ and never shelved. Of the drops:
    -- Scarring Blows is the Unclosing Parry's wound on your own swing, a turn long (and the Scarlord's organ carries
    -- it too); Bridge Tax is Keen Senses narrowed to abilities within 2; the Grafted Arm is a tenth a turn, priced
    -- by refusing every ally's heal.
    trait_the_toll =                    0.0,  -- The Toll -- the Toll-Troll strikes first whatever acts in its reach
    trait_scarring_blows =              1.5,  -- Scarring Blows -- a struck foe cannot be healed until your next turn
    trait_bridge_tax =                  1.5,  -- Bridge Tax -- a foe's ability within 2 is struck first, for a swing
    trait_grafted_troll_arm =           1.5,  -- Grafted Troll Arm -- a tenth a turn; heals from allies do nothing
    -- end SLOTH'S TROLLS
    -- SLOTH'S COLD, SLICE D (2026-10-04): the Glass Palace and Hag-Ridden are bodies' own. Of the drops: Snow-Sleep
    -- (White Silence) is a Sleep laid on whoever stands still near the bearer over three turns; the Bridle keeps a
    -- Sleep the company laid from being undone by its own blows.
    trait_snow_sleep =                  1.0,  -- Snow-Sleep -- a foe that stands still within 3 gains Drowsy
    trait_glass_palace =                0.0,  -- The Glass Palace -- the Snow Queen raises ice walls through the company
    trait_hag_ridden =                  0.0,  -- Hag-Ridden -- the Mare rides a sleeper
    trait_mares_bridle =                0.5,  -- The Mare's Bridle -- your blows do not wake a sleeping foe
    -- end SLOTH'S COLD, SLICE D
    -- SLOTH'S STAIRS, SLICE G (2026-10-04): the Sandman and Desidia. Their bodies' own rules are never shelved. Of the
    -- drops: the Glass rides the Hourglass (a step of 4 off a foe that closed, and a patch behind); the Sleepers'
    -- shades ride the Nightmare Lantern (a body of the foe's for as long as it sleeps, which you must arrange); the
    -- Long Sleep is up to three actions in a row, paid for in turns of doing nothing; Restless is one refusal and an
    -- Empowered blow.
    trait_sand_in_the_eyes =            0.0,  -- Sand in the Eyes -- the Sandman's sowing
    trait_bad_dreams =                  0.0,  -- Bad Dreams -- the Sandman's woken sleepers
    trait_the_dreamer =                 0.0,  -- The Dreamer -- Desidia's Long Sleep and her phase two
    trait_the_drowse =                  0.0,  -- The Drowse -- Desidia's cold
    trait_run_through_the_glass =       1.5,  -- Run Through the Glass -- the Hourglass
    trait_what_the_sleepers_dream =     1.5,  -- What the Sleepers Dream -- the Nightmare Lantern
    trait_the_long_sleep =              2.0,  -- The Long Sleep -- Desidia's relic
    trait_restless =                    1.0,  -- Restless -- Restless Mail
    -- end SLOTH'S STAIRS, SLICE G
    -- SLOTH'S TOLLKEEPERS, SLICE F (2026-10-04): the line's organ and Mora's are bodies' own and never shelved. Of the
    -- drops, the Bar lends its brace on a Defend, and the Ledger Roots a foe that casts within 3 on its next turn.
    trait_exit_fee =                    0.0,  -- Exit Fee -- a foe walking out of reach is struck
    trait_barred =                      0.0,  -- Barred -- impact breaks a Tollkeeper's brace
    trait_what_it_was_owed =            0.0,  -- What It Was Owed -- a Due climbs out of a fallen Tollkeeper
    trait_passage_paid =                0.0,  -- Passage Paid -- an idle turn at Mora's gate walks a body off the board
    trait_the_barrier =                 1.0,  -- The Barrier -- the Bailiff's brace lent to the line (the Bar's on Defend)
    trait_toll_of_hours =               1.5,  -- Toll of Hours -- an ability used near it Roots its user next turn
    -- end SLOTH'S TOLLKEEPERS, SLICE F
    -- SLICE F, ENVY'S GENERAL (2026-10-03): its organ's opener is the body's own; its relic is a whole kit per kill.
    trait_the_many_faced =              0.0,  -- The Many Faced -- the Many Faced One's forms (a body's organ)
    trait_pretenders_crown =            1.0,  -- Pretender's Crown -- wear what you killed until the next kill
    -- THE FACELESS OF ENVY, SLICE A (2026-10-03): the Assassin's, the Skin-Thief's and the Champion's own rules are
    -- bodies' and never shelved. Of the drops: Faces of the Slain is only a count (Borrowed Face and Hall of Faces
    -- cash it, and are weighed there); the Flaying Knife lends a cast and an action; the Mask wears one of three
    -- champions' reflexes at a time.
    trait_a_face_for_every_kill =       0.0,  -- A Face for Every Kill -- the Assassin's disguise, crit and kills
    trait_the_flaying =                 0.0,  -- The Flaying -- the Skin-Thief's Halt and stolen face
    trait_the_rifts_champions =         0.0,  -- The Rift's Champions -- the Champion's hand
    trait_faces_of_the_slain =          0.5,  -- Faces of the Slain -- a kill banks a face, cashed by what carries it
    trait_flaying_knife =               1.0,  -- Flaying Knife -- a hit lends one of the target's abilities this turn
    trait_mask_of_champions =           1.0,  -- Mask of Champions -- one champion's reflex worn at a time
    -- THE FACELESS OF ENVY, SLICE B (2026-10-03). Exact Copy, Mirrored, Two Faces, the Mask-Maker's Hand and the Still
    -- Pool are a body's own. Of the drops: the Shield is Rattled on a melee attacker (Spiteful Ichor's shape, a
    -- lighter status); the Hauberk is up to +6 defense in a crowd.
    trait_exact_copy =                  0.0,  -- Exact Copy -- the Doppelganger wears the nearest foe
    trait_mirrored =                    0.0,  -- Mirrored -- both mirrors each turn, one blow a round
    trait_two_faces =                   0.0,  -- Two Faces -- the Colossus lends the runner-up face's kit
    trait_the_mask_maker =              0.0,  -- The Mask-Maker's Hand -- hands a company of faces out
    trait_still_pool =                  0.0,  -- The Still Pool -- copies the company, untouchable while one stands
    trait_polished_shield =             0.5,  -- Polished Shield -- a melee attacker is Rattled
    trait_twofold_hauberk =             0.5,  -- Twofold Hauberk -- +3 defense per foe within 2, up to 2
    -- ENVY'S SEAT, SLICE C (2026-10-03): the one-off families. The bodies' own rules are never shelved. Of the drops:
    -- the Stone Heart is a refusal banked off kills; Time Was is the record its rewind reads (the cast is weighed
    -- on the ability); Time Is Past is a ring of Stun on a death; the Shell is Idle off a foe's cast; the Shuttle
    -- lends a repeated foe ability once; Iron Thread is the Skull-Lantern's light (the blind ward is on the item).
    trait_red_stone =                   0.0,  -- Red Stone -- the Homunculus's lives
    trait_three_utterances =            0.0,  -- Three Utterances -- the Brazen Head's order and ledger
    trait_only_repeats =                0.0,  -- Only Repeats -- the Echo's half-power repeat
    trait_the_tapestry =                0.0,  -- The Tapestry -- Arachne's cast-back
    trait_hunts_by_ear =                0.0,  -- Hunts by Ear -- the Penitents strike the last to act
    trait_stone_heart =                 1.0,  -- Stone Heart -- a kill banks a refusal, to 3
    trait_time_was =                    0.0,  -- Time Was -- the record the ability's rewind reads
    trait_time_is_past =                1.0,  -- Time Is Past -- fall, and foes within 3 are Stunned
    trait_echoing_shell =               1.0,  -- Echoing Shell -- a foe's cast within 3 leaves you Idle
    trait_weavers_shuttle =             1.0,  -- Weaver's Shuttle -- a foe's repeated ability, lent once
    trait_iron_thread =                 0.5,  -- Iron Thread -- foes within 2 are Limned
    -- end ENVY'S SEAT, SLICE C
    trait_untouchable =                 0.0,  -- Untouchable -- the Bladedancer, while Unblemished
    trait_by_starlight =                0.0,  -- By Starlight -- the Starcaller vs the Limned
    trait_will_not_admit =              0.0,  -- Will Not Admit the Wound -- the Highborn's Unblemished returns
    trait_renown =                      0.0,  -- Renown -- the Elf-Lord's count, lent to his elves
    trait_livery =                      0.5,  -- Livery of the House -- +3 Defense at full health
    trait_dancers_veil =                1.0,  -- Dancer's Veil -- at full health, one rolled blow a round evaded
    trait_skywalker =                   1.0,  -- Skywalker -- hostile ground does nothing; +2 Magic Damage on it
    trait_highborn_circlet =            1.0,  -- Highborn Circlet -- a round unstruck: heal 15%, +2 Damage
    trait_laurel_of_renown =            1.0,  -- Laurel of Renown -- kills: +1 Damage to the line, up to 5
    -- THE ASURA OF WRATH (2026-09-28). The Gate Pair is a body's own. The Broken Vow is also the relic Furor pays:
    -- chi off every blow taken and a free full-pool Burst, against a drain on idle turns and a turn the game takes.
    trait_the_broken_vow =              1.0,  -- The Broken Vow -- chi when struck, drains idle, bursts at full
    trait_the_nio =                     0.0,  -- The Gate Pair -- a fallen twin's chi passes to the other
    -- THE DJINN OF PRIDE (2026-09-30). Will Not Stoop, the Three Wishes and the Lamp are a body's own. Of the drops:
    -- the Coal is an ember under every fire spell (the Emberwand's rider, on any staff); the Last Lamp is +4 magic
    -- damage and a free flight for three turns, once a fight, below a third.
    trait_will_not_stoop =              0.0,  -- Will Not Stoop -- a djinn beside a foe blinks or is Shamed
    trait_three_wishes =                0.0,  -- Three Wishes -- the Wishmaker's lamp, a wish a third
    trait_the_lamp =                    0.0,  -- The Lamp -- grants the wishes while it stands
    trait_ifrits_coal =                 0.5,  -- Ifrit's Coal -- fire spells set the target's tile alight
    trait_the_last_lamp =               1.0,  -- The Last Lamp -- below a third, Djinn Form for 3 turns
    -- THE VAMPIRES OF WRATH (2026-09-26). The Thirst, the Thrall, the Courier, Mist Step and Blood Bond are a body's
    -- own and never shelved. Of the drops: the Fang is a stacking +3 spent on a hit; the Scent is +2 movement and
    -- +20% against the bled; the Mistcloak voids one blow a fight; the Chalice is a small heal that pays for itself
    -- in health; the Signet wards three statuses and costs a two-turn frenzy when you fall; the Box is a once-a-fight
    -- refusal of the downed window; the Whistle's return is a sustain rider on the summon the ability pays for.
    trait_the_thirst =                  0.0,  -- The Thirst -- a dry turn climbs; Bloodlust at 3
    trait_thrall =                      0.0,  -- Thrall -- the ghoul's, drunk from and bled out
    trait_blood_courier =               0.0,  -- Blood Courier -- the bat's drink goes to a vampire
    trait_mist_step =                   0.0,  -- Mist Step -- the Duelist's, first blow a round
    trait_blood_bond =                  0.0,  -- Blood Bond -- the Sire's leash and tithe
    trait_hungering_fang =              1.0,  -- Hungering Fang -- +3 a dry turn, to three, spent on a hit
    trait_bloodhounds_scent =           1.5,  -- Bloodhound's Scent -- +2 movement and +20% against the bled
    trait_mistcloak =                   1.5,  -- Mistcloak -- the first blow each fight does nothing
    trait_communion_chalice =           1.0,  -- Communion Chalice -- 5% of you to each adjacent ally
    trait_sires_signet =                1.5,  -- Sire's Signet -- allies warded from three statuses
    trait_grave_earth =                 2.0,  -- Box of Grave-Earth -- once a fight, mist instead of downed
    trait_familiars_whistle =           0.5,  -- Familiar's Whistle -- the summon returns next turn
    -- The Thousand-Winged (Wrath's approach, 2026-09-27): the swarm's fusion and the lord's scatter, never shelved.
    trait_the_swarm =                   0.0,  -- The Swarm -- four bats together fuse into the lord
    trait_scatter =                     0.0,  -- Scatter -- the lord comes apart into half its bats
    -- The Blood Countess (Wrath's seat, 2026-09-27). The Basin and the Bath are the fight's own and never shelved;
    -- the Maiden is Spiteful Ichor's shape with Bleed, which bites only a foe that then walks.
    trait_blood_basin =                 0.0,  -- Blood Basin -- fills with every point of Bleed
    trait_the_bath =                    0.0,  -- The Bath -- full basin: heal to full, +2 spd, +20% dmg
    trait_iron_maiden =                 1.0,  -- Iron Maiden -- melee attackers Bleed
    -- THE GORGED (2026-09-27): its organ is a body's own; the Heart is overheal banked, capped and broken by a hit.
    trait_full_to_bursting =            0.0,  -- Full to Bursting -- wounds spill pools; bursts at half
    trait_surfeit_heart =               1.5,  -- Surfeit Heart -- overheal to a 25% shield until hit
    -- THE MINOTAUR (Wrath's seat, 2026-09-27). The Labyrinth is the fight's own and never shelved. The Run is a
    -- free shove riding a blow, paid for with a straight approach of two or more: once a turn, and often not open.
    trait_the_labyrinth =               0.0,  -- The Labyrinth -- the maze, the walls it walks, the shifts, Fury
    trait_the_run =                     1.0,  -- The Run -- 2+ straight tiles then a blow: back 1 per 2, to 3
    -- WRATH'S ELEMENTALS (2026-09-28). The organs' rules are the bodies' own (Storm-Kin, Of the Flows, the
    -- Thunderhead); the ones a company can carry are graded as what they buy on a floor: Wildfire and Kindle are
    -- unsided ground (worth less than they read), Thunderclap a rider on one bolt a turn, Static a walk turned into
    -- a bolt, and the Stone an island once a fight.
    trait_storm_kin =                   0.0,  -- Storm-Kin -- a Blaze and an Arc side by side fuse
    trait_of_the_flows =                0.0,  -- Of the Flows -- mends in lava; water puts it out
    trait_the_thunderhead =             0.0,  -- The Thunderhead -- conducts, ash, the tear, the eruption
    trait_wildfire =                    0.5,  -- Wildfire -- fire within 2 creeps a tile a turn, unsided
    trait_coal_in_the_fist =            0.5,  -- Coal in the Fist -- a landed blow lights the struck tile
    trait_thunderclap =                 1.0,  -- Thunderclap -- first lightning a turn Blinds
    trait_static =                      1.0,  -- Static -- +3 a tile walked on the next lightning cast, to +15
    trait_eruption_stone =              1.0,  -- Eruption Stone -- below a third, lava round you, once

    -- THE GILT WYRM (2026-09-25), what a dwarf becomes at three Dragon-Sickness, and its saga drops. The
    -- Helm is Loosened Laces on the legs rather than the guard; the Heart is Dodge with magic let in at a
    -- slightly longer wait; From Below is a critical you have to stand still and be walked onto for; the
    -- gold skin pays only where there is gold to loot; the Leaf's trait is its COST (the item's resist is
    -- weighed on the item), so it carries nothing, as the Bare Patch does not.
    trait_helm_of_terror =              3.0,  -- Helm of Terror -- foes within 2 move 2 fewer
    trait_birds_warning =               3.0,  -- The Birds' Warning -- evade any attack, 3-turn cooldown
    trait_from_below =                  2.5,  -- From Below -- unmoved, a foe that came to you is critted
    trait_every_hair_covered =          1.5,  -- Every Hair Covered -- +2 Defense per heap looted
    trait_linden_leaf =                 0.0,  -- Linden Leaf -- one physical tag left open: a weakness

    -- THE GOLEMS OF GREED (2026-09-25). The bodies' own rules first, never shelved; then the drops. Shed
    -- Plate is weighed at its plates (+3 Defense that a mace takes back, less than a flat +3); Heart of
    -- Gold is small sustain that needs gold on the floor or a thief's hand; Lodestone is a board-wide
    -- pull worth a strong charm; Spilled Purse pays gold, not power; the ballast's wear is its price.
    trait_shed_plate =                  1.0,  -- Shed Plate -- plates an impact blow knocks off
    trait_strikes_vein =                0.5,  -- Strikes the Vein -- the hole it delves out of is gold or lava
    trait_eats_heaps =                  1.0,  -- Regild -- eats heaps to heal and re-plate
    trait_chipped_gold =                0.0,  -- Chipped Gold -- pays the attacker, a weakness not a gift
    trait_hoard_falls_out =             0.0,  -- The Hoard Falls Out -- its death pays the company
    trait_gold_calls =                  1.0,  -- Gold Calls to Gold -- heaps slide toward it
    trait_heart_of_gold =               1.5,  -- Heart of Gold -- 15% when you take gold or goods, once a turn
    trait_lodestone =                   2.0,  -- Lodestone -- foes within 3 dragged a tile closer each turn
    trait_spilled_purse =               0.5,  -- Spilled Purse -- a kill leaves a coin heap
    trait_ballast_wear =                0.0,  -- Golden Ballast's price -- impact wears its Defense off

    -- THE SATED AND THE FLIGHT (2026-09-23). The creature rules first, weighed as a body's own and never
    -- shelved. Then the drops. Bottomless Gut and the Girth are the same meal from opposite ends -- the Gut
    -- has to be FED a kill beside you, the Girth is full at the bell and spends itself down -- so the Gut
    -- sits a notch under Trophy Cord (its ceiling is lower and its price is standing in the melee) and the
    -- Girth beside Plummet. Gorger's Beak is +6 Damage at full for three draughts drunk, which a Warbrewer
    -- does anyway. Sated and Tithe Feather are small, situational sustain; Hawk Bells is a narrow answer to
    -- one kind of body, worth a lot on the floor that fields it and nothing elsewhere.
    trait_three_meals =                 3.0,  -- Three Meals -- the Sated's weight, spent and eaten back
    trait_swoop =                       1.0,  -- Swoop -- +1 damage per tile flown, to +6
    trait_mantling =                    1.0,  -- Mantling -- the hawk's grip lets go when it is struck
    trait_on_the_wing =                 3.0,  -- On the Wing -- half damage for three blows, then a crash
    trait_answers_every_blow =          2.5,  -- Answers Every Blow -- a free half-damage bite per melee blow
    trait_mated_for_life =              1.0,  -- Mated for Life -- Gorged when its mate falls
    trait_bottomless_gut =              2.0,  -- Bottomless Gut -- a meal per foe that dies beside you, to 3
    -- Gullet is the swallow's RELEASE rule -- a heavy blow, a stun or a death lets the body back out -- so
    -- it is a cost the Gullet and the toad's Swallow carry, not a power. Weighed small and positive only
    -- because it is also what lets the swallow be safe to hold: it never strands a body off the board.
    trait_gullet =                      0.5,  -- Gullet -- a heavy blow, a stun or its death spits the meal
    -- The Coin-Eaters (2026-09-25). Rust Hide pays on every melee blow a body takes, fight-long, against
    -- the weapon that keeps coming -- worth most on the body struck most. The Nest is the Queen's own
    -- plumbing and nothing a company can use, so it weighs nothing.
    trait_rust_hide =                   2.0,  -- Rust Hide -- a weapon that strikes you in melee blunts, to -6
    trait_the_nest =                    0.0,  -- The Nest -- heaps rolled into her join her Hoard
    -- GREED'S DEAD (2026-09-25, "The Dead Hand"), weighed by judgement against the items they ride.
    trait_half_here =                   3.0,  -- Half Here -- weapon blows at half their chance, unless lit
    trait_lich =                        0.0,  -- Lich -- dead kobolds kneel to him (a creature's, never sold)
    trait_nerveless =                   1.5,  -- Nerveless -- Stun and Sleep cost no time
    trait_skull_lantern =               1.5,  -- Skull-Lantern -- foes within 2 are Limned
    trait_deep_delver =                 2.0,  -- Up From Below -- the first blow after surfacing crits
    trait_the_dead_hand =               1.5,  -- The Dead Hand -- dark hits take 5 mana
    trait_ledger_of_the_lured =         2.0,  -- Ledger of the Lured -- summons reserve half
    -- THE PAYMASTER (2026-09-26, "The Paymaster"). Both are his own plumbing -- a disguise's wages and the
    -- rule that ends it -- on bound creature organs no company ever carries, so they weigh nothing.
    trait_pay_out =                     0.0,  -- Pay Out -- a heap beside one of his crew each turn
    trait_the_payroll =                 0.0,  -- The Payroll -- the last of the crew down turns him
    -- THE GILDED KING (2026-09-26). His two are a creature's and never sold; the bread's is its COST, and
    -- weighs nothing, as every weakness on this table does.
    trait_turned_to_gold =              0.0,  -- Turned to Gold -- a heal on him is a coin heap instead
    trait_the_gilded_guard =            0.0,  -- The Gilded Guard -- his side opens Gilded
    trait_gold_in_the_mouth =           0.0,  -- Gold in the Mouth -- the bearer cannot be healed: a weakness
    trait_distended_girth =             1.5,  -- Distended Girth -- full at the bell, shed with a debuff
    trait_gorgers_beak =                2.0,  -- Gorger's Beak -- +2 Damage per consumable used, to +6
    trait_sated =                       0.5,  -- Sated -- at full health, heals pass to a hurt neighbour
    trait_tithe_feather =               1.0,  -- Tithe Feather -- 3 health when your beast lands a blow
    trait_hawk_bells =                  1.0,  -- Hawk Bells -- Invisible foes within 3 can be targeted

    -- ADOPTED FROM THE SEED, not individually weighed. These are the classifier's own numbers, taken
    -- as authored on the designer's instruction rather than argued one by one. They are real weights
    -- and the grader treats them as such -- but Grade.TRAIT_ADOPTED below keeps the provenance, because
    -- the seed's accuracy against the thirty that WERE judged was four exact matches out of thirty,
    -- wrong in both directions. When a shelf ranking later reads wrong, this is the first block to
    -- suspect, and it should stay findable.
    trait_arcane_reservoir =            0.5,  -- Arcane Reservoir
    trait_sanctified_presence =         0.5,  -- Sanctified Presence
    trait_against_the_odds =            1.0,  -- Against The Odds
    trait_breakers_wedge =              1.0,  -- Breaker's Wedge
    trait_cleansing_ward =              1.0,  -- Cleansing Ward
    trait_covetous_reflection =         1.0,  -- Covetous Reflection
    -- Envy's rule one rank down: the same copy, of the WEAKEST body rather than the strongest, once,
    -- and only past half health. Graded BELOW its parent for all three reasons at once.
    trait_lesser_reflection =           0.5,  -- Lesser Reflection
    trait_formation_fighter =           1.0,  -- Formation Fighter
    -- THE PENALTY HALF of The Standing Order (data/relics/relic_standing_order.lua). It is the only
    -- entry in this table that is a pure DOWNSIDE -- a defense cut while its bearer stands alone -- and
    -- it is graded at 0 rather than negative on purpose: this table weighs what a thing is WORTH to
    -- whoever carries it, and every consumer sums it into a positive value. A negative here would let a
    -- kit buy budget by taking penalties, which is a door worth leaving shut.
    --
    -- Zero is also honest about where the cost is actually priced. The relic pairs this with
    -- trait_formation_fighter above and its blueprint is graded as that pair; the drawback is part of
    -- the bargain the player accepted at the offer, not a separate thing the bench should pay for.
    trait_standing_order_alone =        0.0,  -- Standing Order (the penalty half)
    trait_gleaning =                    1.0,  -- Gleaning
    trait_grave_cold =                  1.0,  -- Grave-Cold
    trait_kept_faith =                  1.0,  -- Kept Faith
    trait_martyrs_vow =                 1.0,  -- Martyr's Vow
    trait_meal_bottomless_pot =         1.0,  -- The Bottomless Pot
    trait_meal_heroics =                1.0,  -- Heroics
    trait_oathward =                    1.0,  -- Oathward
    trait_oathward_declared =           1.0,  -- Oathward Declared
    trait_resonant_grip =               1.0,  -- Resonant Grip
    trait_saviors_watch =               1.0,  -- Savior's Watch
    trait_skimmers_cut =                1.0,  -- Skimmer's Cut
    trait_smoke_mantle =                1.0,  -- Smoke Mantle
    trait_smoke_screen =                1.0,  -- Smoke Screen
    trait_still_standing =              1.0,  -- Still Standing
    trait_thrill_of_the_hunt =          1.0,  -- Thrill of the Hunt
    trait_unyielding =                  1.0,  -- Unyielding
    trait_vigil_beads =                 1.0,  -- Vigil Beads
    trait_zealots_mercy =               1.0,  -- Zealot's Mercy
    trait_ancestor_mask =               2.0,  -- Ancestor Mask
    trait_beastlords_bond =             2.0,  -- Beastlord's Bond
    trait_blood_fever =                 2.0,  -- Blood Fever
    trait_brawlers_bandolier =          2.0,  -- Brawler's Bandolier
    trait_cullers_kit =                 2.0,  -- Culler's Kit
    trait_executioners_eye =            2.0,  -- Executioner's Eye
    -- COALSONG, weighed against the Eye directly above it, which it copies verb for verb: both are
    -- onStatusApplied riders that add a second status to a foe the bearer just afflicted. Two things
    -- push it up half a step and one pulls it back, and they do not cancel.
    --   up    no cooldown where the Eye carries eight ticks, and a taunt is often an AREA cast (Shout
    --         takes a whole diamond), so one cast can light four bodies where the Eye marks one.
    --   down  it is HALF OF A PAIR. On a body carrying no taunt it is a blank cell -- dead on purpose
    --         -- where stun and freeze ride on weapons anybody might already be holding.
    trait_coalsong =                    2.5,  -- Coalsong
    -- THE LONG COIL is a magnitude on somebody else's status and nothing more: it makes the Elder's
    -- own tether steepen with distance and does nothing at all on a body that is not applying one.
    -- Priced like the other pure multipliers on this shelf rather than like a rule, because a slope
    -- on a 1.1 toll is still a toll.
    trait_the_long_coil =               1.5,  -- The Long Coil
    -- THE SLOW CIRCLE hands a player the tether. Above Coalsong's 2.5 on two counts -- it needs no
    -- second half to work, where Coalsong is a blank cell without a taunt, and what it applies has no
    -- clock, so one application holds for the fight. Held under the reflexes at 3.0 by the cooldown
    -- and by the melee gate: you have to get in, and you get one string every ten ticks.
    trait_the_slow_circle =             2.8,  -- The Slow Circle
    -- THE OFFERED PLACE hands over the succubus's kiss: every melee blow trades tiles with what it
    -- hit. Priced beside The Slow Circle rather than beside a pure multiplier, because it is a RULE --
    -- it changes where the bearer is standing every time it fires -- but under it, and the reason is
    -- that half its firings are unwanted. A tether is worth something on every target; a trade is worth
    -- something on some of them, and the bearer does not get to choose which ([[a-pair-is-a-synergy-not-a-tier]]
    -- is the shape, with the board rather than a second item as the other half).
    trait_the_offered_place =           2.4,  -- The Offered Place
    -- THE CONGREGATION splits every wound across the foes the bearer has Charmed. Above both of the
    -- above on what it does -- whole-blow mitigation is the strongest verb on this shelf -- and held
    -- level with them by the condition, which is the narrowest in the file: it is DEAD until the
    -- bearer both owns a charm and has landed one, and it lapses the moment the victim does. Coalsong
    -- is the precedent for pricing a payoff that ships without its own half.
    trait_the_congregation =            2.8,  -- The Congregation
    -- THE BLOODED and THE FIRST YES are the succubus line's opening, and both are priced as what they
    -- are worth to a PLAYER, which is the bench this whole table measures on: nothing at all. Neither
    -- is dropped and neither can be (utility_the_blooded's header says why) -- the first hands you a
    -- body you did not bring, which is a summon and belongs to another shelf entirely, and the second
    -- is a free unrolled charm at the bell, which is a different item in a different game. They carry a
    -- weight because every trait must, so that nothing rides the shape estimate, and the weight is the
    -- honest one rather than a placeholder: on the only body that can hold them they are setup for the
    -- two rules that do the work.
    trait_the_blooded =                 1.0,  -- The Blooded
    trait_the_first_yes =               1.0,  -- The First Yes
    -- BORROWED BLOOD is a flat sip off somebody else's swing, gated on the bearer holding a charm --
    -- which is two conditions a player has to assemble and one of them is a whole ability. Priced under
    -- the pure multipliers on this shelf: a heal that only fires while a foe you took is still swinging
    -- is worth less per turn than a bonus that fires on every one of yours.
    trait_borrowed_blood =              1.2,  -- Borrowed Blood
    -- LUXURIA'S THREE (2026-09-25). THE COURT is her whole army and rides only her own vessel, so it is
    -- priced like the Blooded: worth nothing to a player, who can never hold it. HER COURT (the reworked
    -- Reliquary) is a live multiplier on two stats that is dead until a charm lands and scales with how
    -- many are held -- the Congregation's condition with a gentler payoff, so a little under it. SMELLING
    -- SALTS answers one charm a fight and nothing else: a narrow, reliable ward, priced under the curse
    -- ward's everything-of-a-kind.
    trait_the_court =                   1.0,  -- The Court
    trait_her_court =                   2.4,  -- Her Court
    trait_smelling_salts =              1.4,  -- Smelling Salts
    -- Avaritia (2026-09-25): her own two rules, and her four finds' rules.
    trait_the_hoard =                   1.0,  -- The Hoard (a boss's machinery; rides no shelf)
    trait_gilded_belly =                2.4,  -- Gilded Belly
    trait_crusted_in_gold =             2.0,  -- Crusted in Gold (the Gilded Belly relic)
    trait_wingbeat =                    1.2,  -- Wingbeat (the Wingbeat Mantle)
    trait_emberwalk =                   1.0,  -- Emberwalk (the Emberwalk Greaves)
    trait_hoard_ledger =                2.0,  -- Hoard-Ledger
    trait_field_still =                 2.0,  -- Field Still
    trait_ghost_wind =                  2.0,  -- Ghost-Wind
    trait_guardians_blessing =          2.0,  -- Guardian's Blessing
    trait_intercession =                2.0,  -- Intercession
    trait_ledger_diligence =            2.0,  -- Diligence
    trait_meal_the_wake =               2.0,  -- The Wake
    trait_muster_roll =                 2.0,  -- The Muster
    trait_opportunist =                 2.0,  -- Opportunist
    trait_rapture =                     2.0,  -- Rapture
    trait_ravenous =                    2.0,  -- Ravenous
    -- Gluttony's rule one rank down: Ravenous heals on every blow LANDED, this heals on a death nearby.
    -- Deaths are far rarer than swings and it has to be within three tiles of one, so it is worth
    -- appreciably less than its parent -- but it feeds on either side's dead, which is worth something
    -- back. Sits at half.
    trait_engorge =                     1.0,  -- Engorge
    -- Fires once, on the bearer's own death, and lays one tile of ground. Worth something to a body that
    -- dies in a doorway and nothing at all to one that dies in the open -- and the bearer is never
    -- around to use it.
    trait_curse_bearer =                0.5,  -- Curse-Bearer
    -- Sloth's rule one rank down: one pair sworn instead of the whole party, and paid for with a turn
    -- rather than arriving at the opening bell. Worth roughly a third of Acedia's version.
    trait_torpor =                      2.0,  -- Torpor
    -- Lays a tile of the biome's own hazard per action. Real on the board it belongs to and worth
    -- nothing at all off it, so it grades with the other terrain riders.
    -- The offensive twin of Formation Fighter, which grades at 1.0. Damage per adjacent ally rather than
    -- defense, measured live off the same board reading, so it is worth about the same -- a shade more,
    -- since offence compounds with the rest of a rank's output and armour does not.
    trait_close_ranks =                 1.5,  -- Close Ranks
    -- HERD WARMTH sits beside Close Ranks, in the adjacency family its own header places it in --
    -- defense per neighbour (Formation Fighter, 1.0), damage per neighbour (Close Ranks, 1.5), and
    -- health while ANY neighbour stands. One health a tick (Combat.HERD_WARMTH_HEAL), and FLAT rather
    -- than per-ally on purpose, so a body in the middle of four does not mend three times over -- which
    -- is what keeps it under the Unspent Heart's 3.0, a far larger recovery on a harder condition.
    -- Healing is worth more per point than armour and this does not scale, so it lands level with the
    -- damage half rather than above it.
    trait_herd_warmth =                 1.5,  -- Herd Warmth
    -- THE PACK AURA, WEIGHED AS THE PAIR IT IS. trait_pack_lead executes nothing at all -- it is a
    -- marker other bodies look for -- so the shape estimator has no hook to read and would file it at
    -- zero, which is wrong in the other direction: what it is worth is every wolf in reach hitting
    -- harder for as long as its carrier stands. Priced a shade over Close Ranks, which pays ONE body
    -- for its neighbours; this pays the neighbours, and an alpha is rarely standing alone.
    trait_pack_lead =                   1.8,  -- Pack Lead (the marker: utility_pack_presence, the Wood)
    -- ...and the reading half, which is worth nothing on a wolf standing by itself and exactly the
    -- lead's figure when one is in reach. Weighed low deliberately: it is carried by every wolf's
    -- teeth, so pricing it as though a lead were always present would inflate the whole pack.
    trait_runs_with_the_pack =          0.6,  -- Runs With The Pack (the reader, on the teeth)
    -- Pride's rule one rank down: Counter Magic on a cooldown longer than any fight, so it answers one
    -- spell and is then spent. A fraction of the parent, which answers every ten ticks for as long as its
    -- mana holds.
    trait_answered_once =               1.0,  -- Answered Once
    -- A large two-stat swing on a condition the OPPONENT controls entirely: they need only step a second
    -- body in. Worth a lot when it holds and nothing the moment anyone notices, which is where the
    -- conditional stat riders sit.
    trait_single_combat =               2.0,  -- Single Combat
    -- Greed's rule read from the other side: damage scaled by the party's purse, capped, and lowered by
    -- its own swarm robbing you during the fight. Conditional on a number the player controls, so it
    -- grades with the other situational damage riders.
    trait_assayed =                     2.0,  -- Assayed
    -- Lust's rule one rank down: Rapture drains on EVERY hit, this only on a foe that spent nothing.
    -- Roughly half the parent, which sits at 2.0.
    trait_unasked =                     1.0,  -- The Unasked
    -- One Charm per cooldown. Charm is the strongest control in the game and a fourteen-tick gate is
    -- what keeps this a decision rather than a lock, so it grades near the other hard controls.
    trait_round_for_the_house =         2.0,  -- Round for the House
    trait_second_wind =                 2.0,  -- Second Wind
    trait_shared_ledger =               2.0,  -- The Shared Ledger
    trait_stillshade =                  2.0,  -- Stillshade
    trait_stripped_plate =              2.0,  -- Stripped Plate
    trait_totem_carvers_kit =           2.0,  -- Totem-Carver's Kit
    trait_adrenal_surge =               3.0,  -- Adrenal Surge
    trait_binding_parry =               3.0,  -- Binding Parry
    trait_counter_magic =               3.0,  -- Counter Magic
    trait_dodge =                       3.0,  -- Dodge
    -- IN AND OUT, weighed against the family it exists to cancel. Every reflex in this game -- Parry,
    -- Riposte, Dodge, Thorns, Melee Counter, Slipstep -- is priced at 3.0, and all of them are gated on
    -- reach at the moment they are thrown. This steps its bearer out of that reach after every melee
    -- blow, on their own turn and on their answer alike, so what it is worth is the reflex the foe does
    -- not get to use. Pitched just under the family rather than level with it: it only ever cancels the
    -- answer to a blow the bearer actually landed, where a Parry answers everything that comes near.
    --
    -- AUTHORED HERE RATHER THAN ON THE ITEM, deliberately. The dry run reads net stat swing and replayed
    -- damage and this charm moves neither -- filed underived it came out at 3.3, which put it shallower
    -- than the hide on the same body. The claim being corrected is about the MECHANIC, so it belongs on
    -- the trait, where anything else that ever grants it inherits the correction for free.
    trait_in_and_out =                  2.5,  -- In and Out
    -- The Second Hound. Under Slipstep's 3.0, which steps AND stabs on every blow it answers; this only
    -- steps, only when a second foe is actually adjacent, and only once every two turns. Above In and
    -- Out's 2.5 because that one pays for a swing the bearer chose to make and this one fires on a blow
    -- they did not -- being got out of a surround is worth more than leaving one you walked into.
    trait_the_second_hound =            2.75, -- The Second Hound
    trait_follow_up =                   3.0,  -- Follow-Up
    trait_hollow_crown =                3.0,  -- The Hollow Crown
    trait_keen_senses =                 3.0,  -- Keen Senses
    trait_last_stand =                  3.0,  -- Last Stand
    trait_melee_counter =               3.0,  -- Melee Counter
    trait_outriders_harness =           3.0,  -- Outrider's Harness
    trait_parry =                       3.0,  -- Parry
    trait_ranged_counter =              3.0,  -- Ranged Counter
    trait_riposte =                     3.0,  -- Riposte
    trait_salvage_rig =                 3.0,  -- Salvage Rig
    trait_shield_bash =                 3.0,  -- Shield Bash
    trait_shield_shove =                3.0,  -- Shield Shove
    -- ANTLER TOSS, weighed against the shove it is explicitly the cheaper version of. Its own header
    -- draws the comparison: one tile where the shield has two, an ATTACK only where the shield answers
    -- an answer as readily, and no slot of its own -- "a guard drives you off; a stag only makes room".
    -- Two-thirds of the shove is what those three cuts come to, and like the shove it deals nothing
    -- itself: the wall, the fire and the next body in the rank do the talking.
    trait_antler_toss =                 2.0,  -- Antler Toss
    -- DOWNDRAFT is the Toss with Whirl Answer's reach, and it is weighed as exactly that product
    -- rather than guessed. The Toss is the one-tile, attack-only, no-slot shove (2.0 above); widening
    -- a melee reflex from the hand that reached in to EVERYTHING adjacent is what separates the plain
    -- counters (3.0) from Whirl Answer (4.5), which is one and a half times. 2.0 x 1.5 = 3.0.
    --
    -- It deals nothing itself, like both of its parents -- the wall, the fire and the threshold do the
    -- talking -- and on this circle's ground that is worth more than it is anywhere else. The weight
    -- prices the rule, not the Thinwall Keep; if the castle ever makes it feel dearer than a Riposte,
    -- the thing to look at is the board's own shove arithmetic and not this line.
    trait_downdraft =                   3.0,  -- Downdraft
    -- STOOPING BLOW is the shove taken off the reflex and put on the bearer's own turn, and it lands
    -- on Shield Shove's number from the opposite side. The Shove is two tiles, fires only when struck,
    -- and pays the escalating answer price; this is ONE tile, fires on every melee blow the bearer
    -- lands, and costs nothing. Half the distance against several times the frequency -- which is why
    -- it is the same figure rather than a new step between them.
    --
    -- What keeps it from climbing past them is that it fights its own bearer: the foe you just hit is
    -- now out of reach, so the control is bought with the follow-up. On a Skirmisher, who was leaving
    -- anyway, that costs nothing -- but the bench prices the rule, not the one build that dodges it.
    trait_stooping_blow =               3.0,  -- Stooping Blow

    -- THE FOUR ELEMENTAL RULES, judged together because they arrived together and because each one is
    -- an existing line of this table with one term swapped. None of them is on a shelf -- all four ride
    -- `class = "creature"` kit no counter stocks -- but a weight is what keeps the estimate from
    -- answering for them if a rule is ever lifted onto something a player can hold, which is the two
    -- slime rules' reasoning a few blocks down.
    --
    -- BACKDRAUGHT is the fifth line of the list its own header keeps: Antler Toss (2.0), Shield Shove
    -- (3.0), Downdraft (3.0), Whirl Answer (4.5), and this. It is Downdraft's shape exactly -- a melee
    -- counter, physical-gated, stamina-priced, catching EVERYTHING adjacent -- with fire where the
    -- shove was. So it is graded above Downdraft, which deals nothing itself, and below Whirl Answer,
    -- which deals immediately and cannot be declined: Burn is real damage arriving late, and
    -- Status.apply REFRESHES rather than stacks, so a rank that all reached in at once takes one burn
    -- between them. Half a step, and the escalating answer price (Trait.answerCost) is what stops it
    -- being a whole one -- by the third body to touch it, it is a large fire with no air.
    trait_backdraught =                 3.5,  -- Backdraught
    -- CLIMBING FLAME is Antler Toss's figure, reached from the other direction. One tile, like the
    -- Toss; a PULL rather than a shove, which its header argues is the only direction loose enough to
    -- ride an ordinary blow; and it fires on every ranged hit the bearer lands rather than only when
    -- struck. What pays that frequency back down to the Toss's number is the gate: the target has to
    -- already be BURNING, which is a condition the bearer spent an action creating, and gap > 1, which
    -- takes the bearer's own melee off the list. A rider that needs a setup cast is worth what a free
    -- one-tile reflex is worth.
    trait_climbing_flame =              2.0,  -- Climbing Flame
    -- WANTING COSTS lands on Thorns' number from the opposite side, the way Stooping Blow lands on
    -- Shield Shove's. Thorns reflects a PERCENTAGE, so it scales with the blow, and it is melee-only
    -- and silenced by a stun; this is a flat Burn, at ANY range, and `notAReaction` means a rattled
    -- body is still hot. Wider and unstoppable against narrower and scaling -- and Burn's refresh caps
    -- it the same way it caps Backdraught above, so a company that puts the body out in one action
    -- pays once. The two pull even.
    trait_wanting_costs =               3.0,  -- Wanting Costs
    -- NOTHING TO HOLD is the only categorical immunity in this table that is not Adaptive's, and it is
    -- graded nowhere near it. Adaptive sits at the ceiling for buying immunity to a DAMAGE type plus an
    -- element on every blow out; this buys immunity to one narrow category -- forced movement -- and
    -- gives back nothing offensive at all. Against a company that owns no shove it is worth exactly
    -- zero, which is most companies. It is graded at the Toss's 2.0 for being real, categorical and
    -- permanent, and no higher: the bench prices the rule, not the one stratum built on displacement
    -- where it happens to read as enormous (the same line Downdraft's entry draws about the Keep).
    trait_nothing_to_hold =             2.0,  -- Nothing to Hold

    -- CONSTRICTOR'S DUE is a flat pre-mitigation bonus against a held body, and it sits on the
    -- bench beside the other conditional charms rather than beside the rules: Empty Vessel takes 8
    -- against a spent caster, the Duelist 6 in a one-on-one. Seven, and the condition is NARROWER
    -- than either (three named statuses, all of them "cannot leave") while being one a bearer can
    -- create for itself -- which is the pair it forms with The Slow Circle, and the reason it is not
    -- cheaper for being conditional.
    trait_constrictors_due =            2.2,  -- Constrictor's Due
    trait_slipstep =                    3.0,  -- Slipstep
    trait_spiteful_ichor =              3.0,  -- Spiteful Ichor
    trait_splitglass_parry =            3.0,  -- Splitglass Parry
    trait_stayed_hand =                 3.0,  -- The Stayed Hand
    trait_sundering_parry =             3.0,  -- Sundering Parry
    trait_survivors_reflex =            3.0,  -- Survivor's Reflex
    trait_the_long_wait =               3.0,  -- The Long Wait
    trait_thorns =                      3.0,  -- Thorns
    trait_unclosing_parry =             3.0,  -- Unclosing Parry
    trait_unspent_heart =               3.0,  -- Unspent Heart
    trait_vanishing_act =               3.0,  -- Vanishing Act
    trait_duelists_poise =              4.5,  -- Duelist's Poise
    trait_empty_vessel =                4.5,  -- Empty Vessel
    trait_marksmans_lens =              4.5,  -- Marksman's Lens
    trait_meal_finish_the_plate =       4.5,  -- Finish the Plate
    trait_rot_fume =                    4.5,  -- Rot-Fume
    trait_sealed_reliquary =            4.5,  -- Sealed Reliquary
    trait_volatile =                    4.5,  -- Volatile

    -- THE TWO SLIME RULES, and both are judged rather than estimated because the shape estimate
    -- reads them at opposite ends of its scale for reasons that have nothing to do with what they
    -- are worth. Neither is on a shelf -- they ride `class = "creature"` kit that no counter stocks
    -- and no pool mints -- but a weight is what keeps the estimate from quietly answering for them
    -- if either rule is ever lifted onto something a player can hold.
    --
    -- ADAPTIVE is the most valuable defensive trait in this table and is graded at the ceiling. The
    -- estimate seeds it at onDamaged's 3.2 -- "fires when hit, which in a real fight is often" -- and
    -- that is the half it gets right; what it cannot see is that each firing buys a CATEGORICAL
    -- immunity, the thing docs/vulnerability.md says no amount of resistance ever reaches, plus an
    -- element on every blow the bearer throws for as long as it holds. It is Rising Wrath's rank: an
    -- effect that compounds with the fight going badly, and here the enemy chooses to feed it every
    -- time they do the obvious thing.
    trait_adaptive =                    6.0,  -- Adaptive
    -- STUDIED (Gula's learning, and the Studied Hide's) is Adaptive's shape with both teeth filed: a
    -- -4 RESISTANCE rather than an immunity, and no element thrown back. What it keeps is the reach --
    -- it reads the physical kinds too, so it fires on nearly every blow a company throws -- which is why
    -- it sits above the wards it borrows from and well under Adaptive's ceiling.
    trait_studied =                     3.5,  -- Studied
    -- THE PALATE on the Maw: a kill turns the relic into that body's own kit for the rest of the fight. The
    -- payload is borrowed and varies with what was killed, and a hawk hands it back empty; a whole extra
    -- item's worth at best, nothing at worst, and it asks for the killing blow first.
    trait_palate =                      3.0,  -- The Palate
    -- COMES APART is graded at Volatile's weight, which is the same beat -- a death that costs the
    -- killer something -- and deliberately no higher despite putting three bodies on the board where
    -- Volatile puts one blast. Two things hold it level: it pays out only when the bearer is already
    -- dead, so it can never win a fight it is losing, and what it fields is three copies of the
    -- CHEAPEST body its own file names rather than anything scaled to the bearer.
    trait_split =                       4.5,  -- Comes Apart

    -- THE MOSS DROPS (data/traits/trait_come_apart.lua, trait_slough.lua), judged against Second Wind
    -- (2.0). Come Apart catches the same once-a-battle lethal beat but stands the bearer up at 1 rather
    -- than at half; what lifts it half a point is the three pieces, which fight and can walk back up to
    -- 30% of the bar -- IF the company keeps them alive to get there. Slough is smaller: one piece, a
    -- fifth of the bar, and only once the bearer is already under half.
    trait_come_apart =                  2.5,  -- Come Apart
    trait_slough =                      1.5,  -- Slough

    -- THE VELVET LINE (Lust's slimes, data/traits/trait_strip.lua and kin). Strip and its two halves
    -- are creature rules on bound bodies and graded as Comes Apart's neighbours; the drops are judged
    -- against what they take. The Glove strips one armour once a battle (a Sunder that lands on the
    -- first hit, 2.0). Kept Suitors pays only while a charm holds, so it is the charm's rider (1.5);
    -- Loosened Laces is a standing -2 Defense on everything near, a Sunder with no cast (3.0).
    trait_strip =                       4.0,  -- Strip
    trait_wardrobe =                    0.5,  -- Wardrobe
    trait_velvet_split =                4.5,  -- Comes Apart (velvet)
    trait_velvet_glove =                2.0,  -- Velvet Glove
    trait_kept_suitors =                1.5,  -- Kept Suitors
    trait_loosened_laces =              3.0,  -- Loosened Laces
    -- THE SIREN AND THE LORELEI (2026-09-25, Lust's fen). The Only Voice is a creature rule on a bound
    -- rock and graded as Strip's peer. The drops: Beeswax is three immunities bought with a real cost
    -- (no ally buff lands), a ward's worth (2.0); the Comb is two tiles of reach against one condition
    -- (1.5); the Mast-Rope anchors a whole line, Root's protection with none of its cost (2.5); Echo
    -- is a half-power spell for free whenever a caster works beside you (3.0); Deaf Heart is an
    -- anti-heal presence, Loosened Laces' weight (3.0); Held Note is one saved channel (1.5).
    trait_only_voice =                  4.0,  -- The Only Voice
    trait_beeswax =                     2.0,  -- Beeswax
    trait_sirens_comb =                 1.5,  -- Siren's Comb
    trait_mast_rope =                   2.5,  -- Mast-Rope
    trait_echo =                        3.0,  -- Echo
    trait_deaf_heart =                  3.0,  -- Deaf Heart
    trait_held_note =                   1.5,  -- Held Note
    -- GREED'S LINE. Interest is judged at its commonest grant, the Ledger Coin's +1 a turn to +6 --
    -- an Empowered that arrives slowly (2.5); the Scale is Fury Swipes without the type restriction.
    trait_interest =                    2.5,  -- Interest
    trait_usurers_scale =               3.0,  -- Usurer's Scale
    -- THE LAST FOUR SLIME LINES (2026-09-24), judged against their nearest shipped neighbour. Creature
    -- rules on bound bodies first, graded as Comes Apart's peers; then the drops.
    trait_boil_over =                   4.0,  -- Boil Over (a Volatile that fires on a count)
    trait_torpid_touch =                3.0,  -- Torpid Touch (a gentle Stun on every blow)
    trait_numb =                        2.5,  -- Numb (a cost tax, stacking to three)
    trait_drift =                       3.0,  -- Drift (grows while it holds)
    trait_mimicry =                     4.0,  -- Mimicry (becomes the strongest thing that looks at it)
    trait_begrudge =                    3.0,  -- Begrudge (every blessing twice)
    trait_many_faced =                  4.5,  -- Many Faces (Comes Apart, aimed at the company)
    trait_rank =                        4.0,  -- Rank (an order you must fight in)
    trait_rank_top =                    4.5,  -- Apex
    trait_seething_core =               2.5,  -- Seething Core (Interest's climb, paid in blows taken)
    trait_caldera_plate =               2.0,  -- Caldera Plate (a once-a-battle burn ring)
    trait_flashpoint =                  2.0,  -- Flashpoint (an Empowered every third hit taken)
    trait_idle_hands =                  1.5,  -- Idle Hands (one free cast)
    trait_snowbank =                    2.5,  -- Snowbank (up to +6 Defense for holding)
    trait_stillwater =                  2.0,  -- Stillwater
    trait_patient_blade =               2.0,  -- Patient Blade
    trait_copycat =                     2.0,  -- Copycat (a borrowed weapon, one use)
    trait_mirror_mask =                 3.0,  -- Mirror Mask (Substitution with the clone included)
    trait_second_self =                 2.5,  -- Second Self (a two-turn afterlife)
    trait_pecking_order =               2.0,  -- Pecking Order
    trait_station =                     2.0,  -- Station

    -- BONE-KNIT, the skeleton's refusal to fall (data/items/utility/utility_marrowlight.lua), judged
    -- because the shape estimate and the sibling weight disagree by a factor of three and BOTH are
    -- wrong about it. `revivesOnLethal` seeds at 5.5 -- "a body that does not fall is the largest thing
    -- a trait does" -- which was written about a refusal that happens once; Second Wind, the refusal
    -- that happens once, is judged two rungs under that at 2.0. This is neither.
    --
    -- It lands at the CEILING, beside Adaptive, and for the same kind of reason. Each firing restores
    -- the WHOLE bar, which is the largest single thing any effect in this game does; it fires as many
    -- times as the pool covers rather than once; and on the body it actually ships on it is the only
    -- healing that exists at all, because the aspect that grants it is grave-cold. "It cannot die while
    -- it can pay" is a categorical claim about a fight in the way Adaptive's immunity is, and no amount
    -- of ordinary mitigation is the same shape.
    --
    -- What holds it AT the ceiling rather than above it is the one thing this file cannot see: a trait's
    -- `cost`. Forty mana is more than the costliest spell in the catalogue, mana does not regenerate
    -- mid-fight, and so the real bill is a caster's entire turn budget or a non-caster's entire build.
    -- The instrument reads none of that, which is exactly why the number is judged here.
    trait_bone_knit =                   6.0,  -- Bone-Knit
    -- COURT OF BONE (data/traits/trait_court_of_bone.lua) is graded LOW, and the estimate would have
    -- read it high for the one reason this table exists to correct: the shape estimate weighs hooks, and
    -- this is two of them (onCombatStart at 2.4, onAnyDeath at 1.6) on a rule that, taken by itself,
    -- does nothing at all. It deals no damage, applies no status, saves nobody and changes no stat. All
    -- it does is write a number into a pool.
    --
    -- What makes the Skeleton King hard is Bone-Knit, which is already weighed at the ceiling one line
    -- up; this only decides where that rule's fuel comes from. Weighing the pair twice would price the
    -- crown at eleven turns of advantage and file a boss relic above every weapon in the game. It is
    -- also on nothing a player can hold -- the crown is `bound` creature kit -- so the number's only job
    -- is to stop the estimator from answering for it.
    trait_court_of_bone =               0.5,  -- Court of Bone

    -- THE LUST GARDEN (2026-09-23), judged against the rules they are shaped like. The Shriek and
    -- Spore Burst are Volatile with a different payload -- a turn of Stun or a Swoon on everything
    -- beside the fallen body, both sides -- and sit under it because half of what they catch is the
    -- bearer's own line. Spongeflesh is Thorns' counter with a Swoon for a sting; weighed at its
    -- carried quarter (the mantle), since the Verger's hundred-percent copy is on nothing a company
    -- holds. The Pit Grows on a player is a turret per kill, capped by how many foes fall within two
    -- tiles -- a Wolf Companion that has to be earned each time. Heartwood is judged at Second Wind's
    -- weight, because the only copy a company holds is the one-save sapling (utility_heartwood rides
    -- a status, not this trait).
    trait_mandrake_shriek =             3.0,  -- The Shriek
    trait_spore_burst =                 3.0,  -- Spore Burst
    trait_spongeflesh =                 1.5,  -- Spongeflesh (at the mantle's quarter)
    trait_the_pit_grows =               3.5,  -- The Pit Grows
    trait_heartwood =                   2.0,  -- Heartwood

    -- PRIDE'S LIONS, PEACOCK-BASILISK AND TITAN (2026-09-30). The King Eats First and the Lion's Share are a body's
    -- own and never shelved. Of the drops: Hold the Quarry is a Root on a wound that crosses a quarter; the Golden
    -- Mane a small heal and a Rattle on a kill; the Gaze, worn as the Peacock's Train, a Rattle at 2 for whoever
    -- ignores you; the Chains Break is +2/+4 past half.
    trait_the_king_eats_first =         0.0,  -- The King Eats First -- the lioness holds a foe at 1 for her Lion
    trait_the_lions_share =             0.0,  -- The Lion's Share -- the Lion's roar on a kill
    trait_hold_the_quarry =             1.0,  -- Hold the Quarry -- below a quarter: Rooted
    trait_golden_mane =                 1.0,  -- Golden Mane -- a kill heals allies within 2, Rattles foes
    trait_the_admired_gaze =            1.0,  -- The Gaze That Is Admired -- ignored, it Rattles (Stuns, on the bird)
    trait_the_chains_break =            1.0,  -- The Chains Break -- below half, +2 movement and +4 damage
    -- PRIDE'S ONE-OFF ELITES (2026-09-30, "Pride's Bestiary"). The Unicorn's worthiness, the Phoenix's return and
    -- the Tower-Giant's fall are bodies' own and never shelved. Of the drops: the Riddle (on the Sphinx's Riddle)
    -- is an Empowered strike on a round the side happens to meet; Ambition (on the Babel Maul) is only a count --
    -- the maul's own effect is what cashes it, and is weighed there.
    trait_rejects_the_unworthy =        0.0,  -- Rejects the Unworthy -- the Unicorn's ward and cleanse
    trait_the_riddle =                  1.0,  -- The Riddle -- a riddle a turn; met, Empowered
    trait_never_repents =               0.0,  -- Never Repents -- the Phoenix's Ember
    trait_ambition =                    0.5,  -- Ambition -- a stack a turn, consumed by what carries it
    trait_the_proud_fall =              0.0,  -- The Proud Fall -- the Tower-Giant's crash
    -- SUBLIMITAS (2026-10-01). Counter Magic with the mana and the cooldown taken off and a first-cast tax
    -- put on: every spell lands once before it is answered. Graded at the parent's 3.0, since it rides the
    -- Codex Unanswered (a Mage's trophy) as well as her organ.
    trait_already_known =               3.0,  -- Already Known
    -- ENVY'S BESTIARY, slice E (2026-10-03): Leviathan, Medusa and the Kinslayer. Their bodies' own rules are never
    -- shelved; of the drops, Gorgon's Blood (Serpent Locks) is a summon on a blow you have already taken, the Hand-
    -- Mirror a rebound that wants the most blessings on the line, and the Mark a payback on a blow that felled you.
    trait_under_the_sand =              0.0,  -- Under the Sand -- Leviathan's cycle
    trait_stone_gaze =                  0.0,  -- Stone Gaze -- Medusa's
    trait_her_garden =                  0.0,  -- Her Garden -- Medusa's statues wake
    trait_turned_to_stone =             0.0,  -- Turned to Stone -- a statue held
    trait_the_favoured =                0.0,  -- The Favoured One -- the Kinslayer's hunt
    trait_gorgon_blood =                1.0,  -- Gorgon's Blood -- an adder when a blade cuts you
    trait_hand_mirror =                 2.0,  -- Hand-Mirror -- single-target rebound while the most blessed
    trait_the_mark =                    1.0,  -- The Mark -- the killer takes 7x a blow back
    -- ENVY'S APPROACH ONE-OFFS (slice D, 2026-10-03, "Envy's Bestiary"). The Eye, the Mirage, the Patchwork, the
    -- Shade, the Weighing and the Green-Eyed Monster's spite are bodies' own and never shelved. Of the drops: the
    -- Nazar turns aside one affliction a fight (the Cleansing Ward's weight, once); the Shade Cloak is half of a
    -- concealment, and only against a wall; the Scale of Hearts is +4 on a blow into a fuller foe.
    trait_the_eye_falls =               0.0,  -- The Eye Falls on Good Fortune -- the Evil Eye's look
    trait_which_one_is_real =           0.0,  -- Which One Is Real -- the Mirage's illusions
    trait_stitched_to_you =             0.0,  -- Stitched to You -- the Patchwork's stitch
    trait_cast_by_you =                 0.0,  -- Cast by You -- the Shade's shadow
    trait_the_weighing =                0.0,  -- The Weighing -- the Weighers' scale
    trait_mocks_the_meat =              0.0,  -- Which Doth Mock the Meat -- the Green-Eyed Monster's +2 a pair
    trait_nazar =                       1.0,  -- Nazar -- the first debuff or curse each fight is turned aside
    trait_shade_cloak =                 1.0,  -- Shade Cloak -- beside a wall, Unseen
    trait_scale_of_hearts =             1.0,  -- Scale of Hearts -- +4 against a foe with more current health
    -- ENVY'S APPROACH, ROUND 4 (2026-10-06): the Wasting Ones. Each rule is a body's AND a drop's (the Thin Smile
    -- and the Thorned Staff carry them through traitParams), so each weighs what the drop is worth: a heal of 2 on
    -- every wound seen, and one free leap-and-strike a round.
    trait_the_thin_smile =              1.0,  -- The Thin Smile -- heal 2 on every wound a foe takes in sight
    trait_grief_at_fortune =            1.0,  -- Grief at Your Fortune -- a foe healed or blessed is leapt on
    -- THE CROWN'S BESTIARY, SLICE B (2026-10-09): the demonic creatures and the Death Knight. Each rule is a body's
    -- AND a drop's (Last Breath and Oathbound Plate carry them through traitParams, smaller), so each weighs what the
    -- drop is worth: a burst on falling, and a barrier off a fallen ally.
    trait_hellfire_throes =             1.0,  -- Death Throes (fire) -- on death, fire to every body nearby
    trait_bulwark_of_the_fallen =       1.0,  -- Bulwark of the Fallen -- a fallen ally's health as a barrier
    -- end THE CROWN'S BESTIARY, SLICE B

    -- SLOTH'S BESTIARY, SLICE A (2026-10-04): the ground sloths and the yeti. The bank and the drag are bodies' own.
    -- The roar and the whiteout are each a body's AND a drop's (the mantle and the cloak carry them through
    -- traitParams or as they stand), so they are weighed as the drops: a Root on one lonely foe within 3 a turn, and
    -- the Shadow Mantle's concealment at 2. Sleeper's Claws is up to three more bare-handed landings bought with
    -- idle turns; the Hibernal Hide halves one waking blow and adds half to the next.
    trait_banked_turns =                0.0,  -- Banked Turns -- the sloths' bank (a body's organ)
    trait_drag_into_the_white =         0.0,  -- Drag Into the White -- the Dread's haul (a body's organ)
    trait_whiteout_roar =               1.0,  -- Whiteout Roar -- lonely foes nearby are Rooted (the Yeti-Hide Mantle)
    trait_whiteout =                    1.0,  -- Whiteout -- Unseen to foes beyond 2 (the Whiteout Cloak)
    trait_sleepers_claws =              1.0,  -- Sleeper's Claws -- idle turns bank extra bare-handed blows
    trait_hibernal_hide =               1.0,  -- Hibernal Hide -- the waking blow halved, the next blow +50%
    -- end SLOTH'S BESTIARY, SLICE A
    -- SLOTH'S BESTIARY, SLICE C (2026-10-04): the Bog-Bound, the Frost Worm and the Noonday Demon. The organs are
    -- bodies' own and never shelved. Of the drops: the Peat-Black Spear strikes a foe that settles in its reach,
    -- the Cairn Stone is the Sire's Signet's ward at a reach of 3 with an anchor beside it, and the Meridian Charm
    -- weighs an idle foe -3 Damage a stack.
    trait_past_feeling =                0.0,  -- Past Feeling -- the Bog-Bound shrug a blow of 8 or less
    trait_the_mire_holds =              0.0,  -- The Mire Holds -- 2 movement to step away from one
    trait_deeper_peat =                 0.0,  -- Deeper Peat -- the Cairn-Keeper doubles both within 3
    trait_death_throes_frost =          0.0,  -- Death Throes -- the Frost Worm freezes everything within 2
    trait_the_noonday_demon =           0.0,  -- Listless -- the Noonday Demon's afternoon
    trait_peat_black_spear =            1.0,  -- Peat-Black Spear -- a foe ending its turn in reach is struck
    trait_cairn_stone =                 1.5,  -- Cairn Stone -- allies within 3 not moved, Charmed or Taunted
    trait_meridian_charm =              1.0,  -- Meridian Charm -- idle foes within 3 grow Listless
    -- SLOTH'S DREAMERS (slice E, 2026-10-04, "Sloth's Bestiary"). The moth's dust, Baku's meal and the Spruce's roots
    -- are bodies' own and never shelved. Of the drops: the Censer is a reflexive sleep on a three-turn rest; the Ward
    -- refuses one status within 2 and heals on it; the Staff grows a blocker on a turn that struck nothing.
    trait_poppy_dust =                  0.0,  -- Poppy Dust -- the Poppy-Moth's cloud
    trait_dream_eating =                0.0,  -- Dream-Eating -- Baku feeds on sleepers within 3
    trait_will_not_be_hurried =         0.0,  -- Will Not Be Hurried -- the Old Spruce's roots
    trait_poppy_censer =                1.0,  -- Poppy Censer -- struck, foes beside you sleep; rests 3 turns
    trait_bakus_ward =                  1.0,  -- Baku's Ward -- no Sleep on allies within 2, and a heal per refusal
    trait_spruce_staff =                1.0,  -- Spruce Staff -- a root rises on a turn that attacked nothing
    -- end SLOTH'S DREAMERS (slice E)
}

-- Which of the weights above were ADOPTED from the classifier's seed rather than weighed one by
-- one. Changes no grade -- it is provenance, so a later reader can tell a decision from a default.
-- The thirty absent from this set are the judged ones.
Grade.TRAIT_ADOPTED = {
    trait_adrenal_surge = true,
    trait_against_the_odds = true,
    trait_ancestor_mask = true,
    trait_arcane_reservoir = true,
    trait_beastlords_bond = true,
    trait_binding_parry = true,
    trait_blood_fever = true,
    trait_brawlers_bandolier = true,
    trait_breakers_wedge = true,
    trait_cleansing_ward = true,
    trait_counter_magic = true,
    trait_covetous_reflection = true,
    trait_cullers_kit = true,
    trait_dodge = true,
    trait_duelists_poise = true,
    trait_empty_vessel = true,
    trait_executioners_eye = true,
    trait_field_still = true,
    trait_follow_up = true,
    trait_formation_fighter = true,
    trait_ghost_wind = true,
    trait_gleaning = true,
    trait_grave_cold = true,
    trait_guardians_blessing = true,
    trait_hollow_crown = true,
    trait_intercession = true,
    trait_keen_senses = true,
    trait_kept_faith = true,
    trait_last_stand = true,
    trait_ledger_diligence = true,
    trait_marksmans_lens = true,
    trait_martyrs_vow = true,
    trait_meal_bottomless_pot = true,
    trait_meal_finish_the_plate = true,
    trait_meal_heroics = true,
    trait_meal_the_wake = true,
    trait_melee_counter = true,
    trait_muster_roll = true,
    trait_oathward = true,
    trait_oathward_declared = true,
    trait_opportunist = true,
    trait_outriders_harness = true,
    trait_parry = true,
    trait_ranged_counter = true,
    trait_rapture = true,
    trait_ravenous = true,
    trait_resonant_grip = true,
    trait_riposte = true,
    trait_rot_fume = true,
    trait_round_for_the_house = true,
    trait_salvage_rig = true,
    trait_sanctified_presence = true,
    trait_saviors_watch = true,
    trait_sealed_reliquary = true,
    trait_second_wind = true,
    trait_shared_ledger = true,
    trait_shield_bash = true,
    trait_shield_shove = true,
    trait_skimmers_cut = true,
    trait_slipstep = true,
    trait_smoke_mantle = true,
    trait_smoke_screen = true,
    trait_spiteful_ichor = true,
    trait_splitglass_parry = true,
    trait_stayed_hand = true,
    trait_still_standing = true,
    trait_stillshade = true,
    trait_stripped_plate = true,
    trait_sundering_parry = true,
    trait_survivors_reflex = true,
    trait_the_long_wait = true,
    trait_thorns = true,
    trait_thrill_of_the_hunt = true,
    trait_totem_carvers_kit = true,
    trait_unclosing_parry = true,
    trait_unspent_heart = true,
    trait_unyielding = true,
    trait_vanishing_act = true,
    trait_vigil_beads = true,
    trait_volatile = true,
    trait_zealots_mercy = true,
}

-- Two mechanics in the game are conferred by a bare TAG on an item rather than by any field: Combat
-- .isFlying reads "flying" and Combat.ignoresTraps reads "ignore traps", both by scanning the grid.
-- An item can therefore carry a large rule while its blueprint holds nothing but a name and a sprite
-- (utility_zephyr_striders is exactly that), and a grader reading only fields scores it at zero.
-- Valued in turns per fight, like a trait.
Grade.TAG_TURNS = {
    ["flying"] = 2.6,        -- "the ground stops mattering": it declines the map's whole argument
    ["ignore traps"] = 0.5,  -- real, but it only pays on a board that was trapped
}

-- What a placed thing is worth, in turns. A summon is a body that takes turns; ground is turns of
-- denied or improved footing. Both are scaled by how long they last against Grade.FIGHT_TURNS.
Grade.PLACED_TURNS = {
    summon = 1.0,  -- per turn it survives: a body acting is a body acting
    hazard = 0.30, -- per turn it sits there: ground the enemy would rather not cross
    trap = 0.55,   -- one-shot, but it is a whole turn's worth when it springs
    wall = 0.40,   -- per turn: it re-routes a lane
}

-- Board verbs that Combat.abilityOutput records as flags rather than numbers, in turns.
Grade.VERB_TURNS = {
    extraAction = 1.0,  -- per action granted: definitionally a turn
    knockback = 0.18,   -- per tile shoved
    charge = 0.12,      -- per tile closed
    pull = 0.20,
    steal = 0.45,
    reveal = 0.10,
    cleanse = 0.55,     -- a debuff stripped is the debuff's own value, handed back
    dismiss = 0.90,     -- a summon sent away is a body off the board
    transform = 1.30,   -- wearing another shape for a while: a whole second kit
    prop = 0.45,        -- furniture left standing
    grants = 0.35,      -- an item handed over, to be spent later
    wall = 1.60,        -- a lane closed, and it stays closed
    swap = 0.60,        -- two bodies trade places: a rescue, or a body dragged out of position
    teleport = 0.55,    -- a body put where walking could not have put it
    recall = 0.75,      -- hauled back to where it started
}

-- A restored or drained pool, per point, in damage-equivalent. A pool is not health -- refilling
-- stamina buys the swings that stamina pays for, at a discount, because you were going to have some
-- of it anyway.
Grade.POOL_POINT = 0.35

-- Ticks of initiative bought or taken, against a turn's worth of them.
Grade.HASTEN_PER_TICK = 0.2

-- WHAT A SWING COSTS TO THROW, now that its damage no longer distinguishes it. Once the blow is
-- normalized to the family base, two weapons of a family are told apart only by what rides along --
-- and `speed` and `cost` ride along on nearly every ability in the game (449 and 392 of them). A
-- ponderous, expensive axe and a quick, cheap one are not the same item, and before these were read
-- the grader said they were.
--
-- Speed is in TICKS against a reference swing: faster than the sword comes round sooner and is worth
-- the difference, slower pays it. Cost is against a reference outlay, and is a discount rather than a
-- credit -- an ability you can afford three times in a fight does less than the same one at half the
-- price, however hard each cast hits.
Grade.REFERENCE_SPEED = 4   -- an iron sword's swing, the thing every other tempo is read against
Grade.TICK_VALUE = 0.06     -- a tick of initiative, in turns

-- ---------------------------------------------------------------------------
-- REACH, WHICH THIS FILE PRICED AT NOTHING UNTIL 2026-09-22
-- ---------------------------------------------------------------------------
--
-- `ab.range` did not appear anywhere in this file. A bow and a sword that dealt the same damage at the
-- same speed graded IDENTICALLY, which is a statement nobody would sign: reach is the single property
-- that most separates one weapon from another, and the whole ranged half of the catalogue was being
-- graded as though standing three tiles back were free.
--
-- It surfaced on an anchor pair, which is what anchor pairs are for. `weapon_iron_longbow` is pinned to
-- beat `weapon_iron_bow` because "the longbow outranges and outhits the bow" -- and the grader priced
-- the outhitting (+5 on 68) and the outranging at zero, so the bow's tempo bonus for a faster draw won
-- and the pair inverted. The anchor was not wrong; the ruler was missing an axis.
--
-- SQUARE ROOT, BECAUSE THE FIRST TILE IS THE ONE THAT MATTERS. Going from one tile to three changes
-- what the weapon IS -- it stops trading blows. Going from five to seven is a convenience. A flat
-- per-tile value would pay a range-8 staff four times what it pays a bow, which is the wrong shape;
-- sqrt pays the bow most of what it pays the staff and pays the sword nothing at all.
--
-- NOT NETTED AGAINST `minRange`. A bow's dead point-blank band is a real cost and is also unpriced --
-- but every ranged weapon in the catalogue carries the same minRange of 2, so a term for it would
-- subtract one constant from one set of items and separate nothing. It is a gap, recorded rather than
-- guessed at.
Grade.REFERENCE_RANGE = 1   -- a sword's reach: the tile in front of you
Grade.REACH_VALUE = 0.10    -- turns, per root-tile of reach past the sword
Grade.REFERENCE_COST = 10   -- a middling outlay; dearer than this discounts, cheaper credits
Grade.COST_SWING = 0.25     -- how much of the total the full spread of costs is allowed to move

-- The wielder drinks a share of everything the blow opens. A keyword rather than an effect, so the
-- dry run never sees it -- and it is the whole difference between the Crimson Greataxe and the iron
-- axe it is supposed to tower over.
Grade.LIFESTEAL_VALUE = 1.0 -- health returned is worth damage dealt, point for point

-- WHAT A MOVEMENT RULE IS WORTH, PER FIGHT, by which rule it is. Compare Grade.TAG_TURNS' `flying` at
-- 2.6: the ground stops mattering. `phase` is the same argument made against the other side's BODIES
-- rather than against the map, and it is held just under flight because the wearer passes through a
-- body and may not come to rest on one -- it declines the wall without taking the tile.
--
-- Two items in the catalogue carry the field, which is why this is a small table and not a system.
Grade.MOVE_BEHAVIOR_TURNS = { phase = 2.2, teleport = 1.4 }
Grade.MOVE_BEHAVIOR_DEFAULT = 1.4

-- Discounts, as multipliers on the whole. A wind-up is paid in tempo before anything lands; a
-- two-handed weapon costs the grid cell a second item would have used.
Grade.WINDUP_TURN_DISCOUNT = 0.15 -- per turn of hold, off the total
Grade.TWO_HANDED_DISCOUNT = 0.88

-- An ability that keeps your turn is worth the turn it did not spend. The mirror of the margin rule:
-- an ordinary cast has one turn's swing netted off it, and a free one does not.
Grade.FREE_ACTION_TURNS = 1.0

-- ---------------------------------------------------------------------------
-- Derived: the reference
-- ---------------------------------------------------------------------------

local cache = {}

-- The body every blow in this file is measured against, and the budget the reference loadout throws.
-- Balance owns both; this file only asks at ONE prestige so nothing here can drift per item.
local function reference(magical)
    local key = magical and "magic" or "phys"
    if cache[key] then return cache[key] end
    local probe = magical and "magic" or "slash"
    local body = Balance.unitFor(Balance.REFERENCE.charId,
        require("models.growth").levelForPrestige(Grade.PRESTIGE))
    local budget = Balance.attackBudget(Grade.PRESTIGE, { probe = probe })
    cache[key] = { body = body, budget = budget, tags = Balance.probe(probe).tags }
    return cache[key]
end

-- Damage-equivalent of ONE turn: what the reference loadout actually lands on the reference body after
-- mitigation. The exchange rate between every "turns" knob above and the damage scale everything else
-- is quoted in. Never zero -- a floored reference would divide the whole model by nothing.
--
-- Takes the SCHOOL, because the two sides of the stat sheet are not the same size. A magical item is
-- dry-run with a mage's magicDamage behind it (see `caster` below, and Balance.growthClassFor, which
-- makes the same distinction for the same reason); netting a fighter's slash turn off that would bill
-- a spell for a swing it never had, and every spell in the game read as a bargain against it.
function Grade.turnValue(magical)
    local key = magical and "turnMagic" or "turnPhys"
    if cache[key] then return cache[key] end
    local ref = reference(magical)
    cache[key] = math.max(1, Combat.mitigatedDamage(ref.body, ref.budget, ref.tags))
    return cache[key]
end

-- Damage an item's raw output lands after the reference body's armour, so a blow is priced through
-- Combat.mitigatedDamage rather than beside it (docs/balance.md's rule, and the reason a resist-tagged
-- weapon does not read the same as an untagged one of equal power).
local function landed(raw, tags)
    if (raw or 0) <= 0 then return 0 end
    local ref = reference(false)
    return Combat.mitigatedDamage(ref.body, raw, tags or ref.tags)
end

-- A table of stat deltas, in damage-equivalent PER TURN. The one owner of that arithmetic, so a status
-- and an item bonus can never price the same +5 Defense two different ways.
--
-- SUMMED SIGNED, then made positive. Reckless is `damage +12, defense -10, magicDefense -10`: one
-- status that BUYS power with guard, and valuing each entry's magnitude separately scored all three as
-- upside and made a slot-3 stance the strongest item in the game. Netting them is what it actually is;
-- the absolute at the end is because the sign only says who WANTS it -- a pure malus is worth its
-- weight to whoever inflicts it exactly as a pure boon is to whoever wears it.
--
-- CAPPED AT A TURN, and that is the other half. Mitigation in this game is SUBTRACTIVE and floors at 1
-- (Combat.mitigatedDamage), so a point of guard stops a point of damage right up until there is no
-- damage left to stop -- after which it stops nothing. Valuing it linearly said Hollowed's `defense =
-- 40` was worth 36 damage a turn, four times what the reference blow even carries, and floated a quest
-- weapon to 141 -- five times anything on a shelf. Nothing can prevent, or add, more than a turn's
-- worth of damage in a turn.
function Grade.statSwing(bonus)
    local net = 0
    for stat, amount in pairs(bonus or {}) do
        if type(amount) == "number" then
            net = net + amount * (Grade.STAT_VALUE[stat] or 0.4)
        end
    end
    return math.min(math.abs(net), Grade.turnValue())
end

-- ---------------------------------------------------------------------------
-- Statuses
-- ---------------------------------------------------------------------------

local TICKS = 5 -- Status.TICKS_PER_TURN, read below; held here so a nil Status cannot break the math

-- How many turns a status covers. `duration` is authored in ticks throughout data/status.
local function statusTurns(def)
    local ticks = tonumber(def.duration) or 0
    local perTurn = (Status and Status.TICKS_PER_TURN) or TICKS
    -- Capped: see Grade.STATUS_MAX_TURNS. An `inf`/999 duration (a boss's standing rage) would
    -- otherwise multiply straight to infinity and take the whole ranking with it.
    return math.max(0, math.min(Grade.STATUS_MAX_TURNS, ticks / math.max(1, perTurn)))
end

-- What one application of `id` is worth, in damage-equivalent. Positive whichever side it lands on:
-- a debuff on a foe and a buff on an ally both buy you the same thing.
--
-- Every branch reads a field the status blueprint already authors, so this is a translation of
-- models/status.lua's contract into the grade's unit -- not a second opinion about what a status is.
function Grade.statusValue(id)
    local def = Status.defs[id]
    if not def then return 0 end
    local turn = Grade.turnValue()
    local turns = statusTurns(def)

    -- An authored judgement wins outright, and is the whole answer rather than a bonus on top of the
    -- derivation -- these are the statuses the derivation cannot see, so there is nothing to add it to.
    -- The blueprint's own `grade` beats the table here, so a status can carry its number beside its
    -- behaviour if an author prefers that.
    local authored = tonumber(def.grade) or Grade.STATUS_GRADE[id]
    if authored then return authored * turn end

    local value = 0

    -- Disables and their kin: a share of every turn they cover.
    for field, weight in pairs(Grade.STATUS_TURNS) do
        if def[field] then
            local span = Grade.STATUS_ONESHOT[field] and 1 or math.max(1, turns)
            value = value + weight * span * turn
        end
    end

    -- An initiative shove is a one-shot delay, and it is authored in ticks: it buys exactly the
    -- fraction of a turn it pushes the target down the order.
    if def.shovesInitiative then
        local ticks = def.shovesInitiative == "magnitude" and (tonumber(def.magnitude) or 0)
            or (tonumber(def.shovesInitiative) or 0)
        value = value + (ticks / math.max(1, (Status and Status.TICKS_PER_TURN) or TICKS)) * turn
    end

    -- Damage (or healing) on the clock. `magnitude` on a ticking status is quoted PER TURN -- see the
    -- header of data/status/status_burn.lua -- so it multiplies straight by the turns it runs.
    if def.onTick and def.magnitude then
        value = value + math.abs(tonumber(def.magnitude) or 0) * math.max(1, turns)
    end

    -- Stat swings, for their whole duration.
    --
    -- SUMMED SIGNED, then made positive -- not each stat absolute-valued on its own. Reckless is
    -- `damage +12, defense -10, magicDefense -10`: one status that BUYS power with guard, and taking
    -- each entry's magnitude separately scored all three as upside and made a slot-3 stance the single
    -- strongest item in the game. Netting them is what the status actually is. The absolute at the end
    -- is because the sign only says who wants it -- a pure malus is worth its weight to whoever
    -- inflicts it, exactly as a pure boon is worth its weight to whoever wears it.
    if def.statBonus then
        value = value + Grade.statSwing(def.statBonus) * math.max(1, turns)
    end

    -- A vulnerability is a FLAT pre-mitigation bonus to hits carrying one tag, not a multiplier --
    -- `vulnerable = { slash = 8 }` means eight more damage per slashing blow (Combat.mitigatedDamage
    -- folds it in). Reading it as a multiplier priced Vulnerable: Slash at eight turns and made Rend
    -- the best ability in the game.
    --
    -- Only the BEST tag counts: the entries are alternatives, and a party does not carry two damage
    -- types into the same window. Scaled by the hits that actually land inside it, and discounted
    -- because the window is worth nothing at all unless the party's loadout matches the tag -- which
    -- is the whole design of the family (docs/vulnerability.md).
    if type(def.vulnerable) == "table" then
        local best = 0
        for _, amount in pairs(def.vulnerable) do
            best = math.max(best, math.abs(tonumber(amount) or 0))
        end
        local hits = math.min(Grade.VULNERABLE_MAX_HITS, math.max(1, turns))
        value = value + best * hits * Grade.VULNERABLE_TAG_MATCH
    end

    -- Immunity is the WHOLE blow, and it has to be priced in the same unit the resistance above is.
    -- A `vulnerable` bag is worth the damage points it subtracts (8); an immunity subtracts all of
    -- them, so its per-hit worth is the reference blow itself -- Grade.turnValue, which is exactly
    -- "what one blow lands after mitigation". Quoting it instead as a hardcoded 0.45 of a turn priced
    -- a voided hit at half a partial one and stood the ward line on its head: every Immunity: <Type>
    -- graded BELOW the Resistant: <Type> it is meant to sit four quests deeper than.
    --
    -- Scaled by landing hits and discounted the same way a resistance is, for the same reason: an
    -- immunity that names tags is worth nothing at all unless the blow coming in carries one.
    if type(def.immune) == "table" and next(def.immune) then
        local hits = math.min(Grade.VULNERABLE_MAX_HITS, math.max(1, turns))
        value = value + turn * hits * Grade.VULNERABLE_TAG_MATCH
    end

    -- Negation is a different shape and keeps its own read: `negates` is a CHARGE bag -- `magnitude`
    -- blows eaten and then gone (status_physical_barrier) -- so what it is worth is a count, not a
    -- window, and the duration it is quoted against here is the wrong axis. Left as it was rather
    -- than corrected in passing, so the six barriers do not move on a change that is about the wards.
    if def.negates then
        value = value + 0.45 * math.max(1, turns) * turn
    end

    -- Capped, see Grade.STATUS_VALUE_CAP: the components above are additive and a status that sets
    -- four of them summed past two turns off one cast.
    return math.min(value, Grade.STATUS_VALUE_CAP * turn)
end

-- ---------------------------------------------------------------------------
-- Traits
-- ---------------------------------------------------------------------------

-- What a trait is worth per fight, in damage-equivalent, plus whether the number was AUTHORED.
--
-- A trait is a hook function, so nothing here can read what it does -- the honest options were an
-- authored weight or a guess, and this returns both so a caller can tell them apart. `grade` on the
-- blueprint is the authored one, in turns per fight; everything else is shaped off the hook it hangs
-- on and its cooldown, and is explicitly a placeholder.
function Grade.traitValue(id)
    local def = Trait.defs[id]
    if not def then return 0, false end
    local turn = Grade.turnValue()

    -- A judgement wins outright over any shape estimate: the blueprint's own `grade` first, so a trait
    -- can carry its number beside its behaviour, then the authored table above.
    local authored = tonumber(def.grade) or Grade.TRAIT_GRADE[id]
    if authored then return authored * turn, true end

    local turns = nil
    for hook, weight in pairs(Grade.TRAIT_DEFAULT_TURNS) do
        if hook ~= "default" and def[hook] then
            turns = math.max(turns or 0, weight)
        end
    end
    turns = turns or Grade.TRAIT_DEFAULT_TURNS.default

    -- A cooldown caps the payouts: ticks between triggers against the reference fight's length.
    if tonumber(def.cooldown) then
        local perTurn = (Status and Status.TICKS_PER_TURN) or TICKS
        local triggers = (Grade.FIGHT_TURNS * perTurn) / math.max(1, def.cooldown)
        turns = turns * math.max(Grade.TRAIT_COOLDOWN_FLOOR,
            math.min(1, triggers / Grade.FIGHT_TURNS))
    end

    -- A trait that names its own magnitude scales with it, against a nominal 1.
    if tonumber(def.magnitude) then
        turns = turns * math.max(0.5, math.min(2, math.abs(def.magnitude) / 4))
    end

    return turns * turn, false
end

-- ---------------------------------------------------------------------------
-- The grade
-- ---------------------------------------------------------------------------

-- Bodies an area footprint catches, off the small closed set of shapes data/items actually uses.
local function expectedBodies(ab)
    local aoe = ab and ab.aoe
    if not aoe then return Grade.EXPECTED_BODIES[1] end
    local radius = tonumber(aoe.radius) or 0
    local length = tonumber(aoe.length) or 0
    local width = tonumber(aoe.width) or 0
    if radius >= 2 or length >= 3 then return Grade.EXPECTED_BODIES.large end
    if radius >= 1 or length >= 2 or width >= 3 then return Grade.EXPECTED_BODIES.small end
    return Grade.EXPECTED_BODIES[1]
end

-- The wielder the dry run casts as: the reference body grown to Grade.PRESTIGE, so an item's damage
-- carries the same attack stat every other item's does and the difference between two grades is the
-- ITEMS. Deliberately NOT Balance.wielderStatFor, which reads `unlockLevel`.
local function caster(magical)
    local key = magical and "casterMagic" or "casterPhys"
    if cache[key] then return cache[key] end
    -- "fighter" by name, matching Balance.growthClassFor: nil resolves to the Novice now (2026-10-15).
    local char = Balance.refChar(Grade.PRESTIGE, magical and "mage" or "fighter")
    cache[key] = { char = char, x = 0, y = 0, alive = true, side = "party",
        initiative = 0, statuses = {}, bonus = {}, resist = {} }
    return cache[key]
end

local function isMagical(def)
    for _, t in ipairs(def.tags or {}) do
        if t == "magical" then return true end
    end
    return false
end

-- What ACTIVE use of the item puts on the board, in damage-equivalent, before the turn it costs is
-- netted off. Runs the real effect through Combat.abilityOutput -- the inventory tooltip's inert
-- replay -- so AoE, carried statuses, placed ground and summons are all reported by the game itself.
local function activeValue(def, item, rows)
    local ab = item and item.activeAbility
    if not ab or not ab.effect then return 0 end

    local magical = isMagical(def)

    -- THE ITEM'S OWN MAGNITUDE IS OVERWRITTEN BEFORE THE DRY RUN, and this is the line that keeps the
    -- grade honest. Since the slot became the grade, every item on a rung SHARES a magnitude -- so an
    -- item's damage number says which rung it is on and nothing whatever about the item. Reading it
    -- closed the loop: grade set the slot, the slot granted the magnitude, and the magnitude fed the
    -- next grade. It converged only because it was damped, which is not the same as being right.
    --
    -- So the blow is normalized to the FAMILY BASE's own unforged power (Balance.slotAnchors, pinned at
    -- slot 0) before the effect is replayed. Two plain weapons of a family then grade identically,
    -- which is exactly the design's claim: "two items sharing a slot share a magnitude -- the effect is
    -- the whole of what distinguishes them." What survives the normalization is everything that is
    -- really the ITEM: how many bodies the blow reaches, what it inflicts, what it leaves behind, what
    -- it multiplies itself by (Omnislash's per-weapon stacking, the Hornbow's distance scaling), and
    -- what it costs in tempo.
    local fam = Balance.familyOf(def)
    local anchor = fam and Balance.slotAnchors()[fam]
    if anchor and type(ab.damage) == "number" then ab.damage = anchor.base end

    local out = Combat.abilityOutput(caster(magical), item)
    if not out then return 0 end

    -- TWO TURNS, on purpose. Effects are valued in the CANONICAL turn (the physical one) so a stun is
    -- worth the same wherever it is bought and the grades stay one currency. The margin below nets off
    -- the caster's OWN turn, because the opportunity cost of casting is whatever that body would
    -- otherwise have done -- and for a mage that is a spell, not a sword.
    local turn = Grade.turnValue(false)
    local ownTurn = Grade.turnValue(magical)
    local bodies = expectedBodies(ab)
    local total = 0

    -- A DRY RUN CAN MISS THE BLOW. The replay has no board, so an effect that picks its victims off
    -- the map -- Meteor Storm walking random cells through fx.unitAt, which answers only the one
    -- stand-in cell -- finds nobody and reports zero damage, and the item grades as if it were a
    -- flavour text. Fall back to the ability's own authored magnitude, plus the wielder's stat, which
    -- is exactly what the blow would carry if any of those cells had held a body.
    local raw = out.damage
    if (raw or 0) <= 0 and type(ab.damage) == "number" and ab.damage > 0 then
        local stats = caster(magical).char.stats
        raw = ab.damage + ((magical and stats.magicDamage or stats.damage) or 0)
    end

    -- ...and the ordinary blow nets itself off, because THE MARGIN BELOW ALREADY IS THE PLAIN BLOW.
    -- `ownTurn` is what the reference loadout lands in one turn, which is exactly what a normalized
    -- single-target swing now delivers -- so a plain weapon scores its blow, pays a turn for it, and
    -- comes out at nothing. No second subtraction: netting the baseline off here as well would bill
    -- the same swing twice and put every plain item deep in the negative.
    local dmg = landed(raw, def.tags) * bodies
    if dmg > 0 then rows[#rows + 1] = { "damage", dmg }; total = total + dmg end

    local heal = (out.heal or 0) * bodies
    if heal > 0 then rows[#rows + 1] = { "heal", heal }; total = total + heal end

    for _, entry in ipairs(out.statuses or {}) do
        local v = Grade.statusValue(entry.id) * bodies
        if v > 0 then rows[#rows + 1] = { "status:" .. entry.id, v }; total = total + v end
    end

    -- Things left standing on the board when the cast is over.
    if out.summon then
        local turns = math.min(Grade.FIGHT_TURNS,
            (out.summonDuration or (Grade.FIGHT_TURNS * 5)) / 5)
        local v = Grade.PLACED_TURNS.summon * turns * turn
        rows[#rows + 1] = { "summon:" .. tostring(out.summon), v }; total = total + v
    end
    if out.hazard then
        local turns = math.min(Grade.FIGHT_TURNS, (out.hazardDuration or 15) / 5)
        local v = Grade.PLACED_TURNS.hazard * turns * turn
        rows[#rows + 1] = { "hazard:" .. tostring(out.hazard), v }; total = total + v
    end
    if out.trap then
        local v = Grade.PLACED_TURNS.trap * turn
        rows[#rows + 1] = { "trap:" .. tostring(out.trap), v }; total = total + v
    end
    if out.revives then
        local v = Grade.REVIVE_TURNS * turn
        rows[#rows + 1] = { "revives a fallen ally", v }; total = total + v
    end

    -- Pools moved, and tempo bought.
    local pool = ((out.restore or 0) + (out.drain or 0)) * Grade.POOL_POINT
    if pool > 0 then rows[#rows + 1] = { "pool restored", pool }; total = total + pool end
    if (out.hasten or 0) > 0 then
        local v = (out.hasten / 5) * Grade.HASTEN_PER_TICK * turn
        rows[#rows + 1] = { "hastened", v }; total = total + v
    end

    -- Board verbs the dry run flags rather than measures.
    local verbs = {
        { out.extraActions, "extraAction", "extra action" },
        { out.knockback, "knockback", "knockback" },
        { out.charge, "charge", "charge" },
        { out.pull and 1 or nil, "pull", "pull" },
        { out.steal and 1 or nil, "steal", "steal" },
        { out.reveal and 1 or nil, "reveal", "reveal" },
        { out.cleanse and 1 or nil, "cleanse", "cleanse" },
        { out.dismiss and 1 or nil, "dismiss", "dismiss" },
        { out.transform and 1 or nil, "transform", "transform:" .. tostring(out.transform) },
        { out.prop and 1 or nil, "prop", "prop:" .. tostring(out.prop) },
        { out.grants and 1 or nil, "grants", "grants:" .. tostring(out.grants) },
        { out.wall and 1 or nil, "wall", "wall" },
        { out.swap and 1 or nil, "swap", "swap" },
        { out.teleport and 1 or nil, "teleport", "teleport" },
        { out.recall and 1 or nil, "recall", "recall" },
    }
    for _, v in ipairs(verbs) do
        local n, key, label = v[1], v[2], v[3]
        if n and n > 0 then
            local val = Grade.VERB_TURNS[key] * n * turn
            rows[#rows + 1] = { label, val }; total = total + val
        end
    end

    -- The blood it drinks back. A keyword folded into Combat.dealDamage, never an fx call, so the dry
    -- run cannot report it -- read off the ability and priced against what the blow actually landed.
    if tonumber(ab.lifesteal) and ab.lifesteal > 0 then
        local v = landed(raw, def.tags) * bodies * ab.lifesteal * Grade.LIFESTEAL_VALUE
        rows[#rows + 1] = { "lifesteal", v }; total = total + v
    end

    -- Reach: how far this swing sits from an ordinary one on the board. See Grade.REACH_VALUE.
    local range = tonumber(ab.range)
    if range and range > Grade.REFERENCE_RANGE then
        local v = Grade.REACH_VALUE * math.sqrt(range - Grade.REFERENCE_RANGE) * turn
        rows[#rows + 1] = { "reach", v }; total = total + v
    end

    -- Tempo: how far this swing sits from an ordinary one on the clock.
    local speed = tonumber(ab.speed)
    if speed and speed ~= Grade.REFERENCE_SPEED then
        local v = (Grade.REFERENCE_SPEED - speed) * Grade.TICK_VALUE * turn
        rows[#rows + 1] = { "tempo", v }; total = total + v
    end

    -- THE MARGIN. Spending the action means not swinging, so an ordinary cast is worth what it beats
    -- the reference swing by. An ability that keeps the turn (`free`) hands that turn back.
    if ab.free then
        local v = Grade.FREE_ACTION_TURNS * ownTurn
        rows[#rows + 1] = { "free action", v }
        total = total + v
    else
        rows[#rows + 1] = { "less the turn spent", -ownTurn }
        total = total - ownTurn
    end

    -- A hold is paid before anything lands.
    local windup = tonumber(ab.windup)
    if windup and windup > 0 then
        local held = windup / 5
        total = total * math.max(0.4, 1 - Grade.WINDUP_TURN_DISCOUNT * held)
    end

    -- ...and what it costs to throw at all. A discount on the whole rather than a subtraction, because
    -- a price limits how OFTEN the thing happens rather than how much it does when it does.
    local outlay = ab.cost and tonumber(ab.cost.amount)
    if outlay and outlay > 0 and total > 0 then
        local ratio = Grade.REFERENCE_COST / math.max(1, outlay)
        total = total * (1 + Grade.COST_SWING * (math.min(2, ratio) - 1))
    end

    return total
end

-- What the item is worth WITHOUT being used: everything it does for standing in the grid.
--
-- PER TURN, like everything else. This is the half that has to be got right or the whole ranking tilts,
-- and the first cut got it wrong: it multiplied every passive by Grade.FIGHT_TURNS, valuing a charm
-- over a whole fight while an ability was valued over the one turn it is cast on. That is an eightfold
-- thumb on the scale, and it showed -- plain armour graded above capstone weapons, and the audit came
-- back saying the late shelf's passives were the strongest things in the game. Which is the exact
-- opposite of the complaint that started this, and a good sign the units were the bug rather than the
-- shelf.
--
-- So a stat bonus is worth what it is worth ON A TURN, and an authored trait or tag weight -- which is
-- naturally quoted per FIGHT, because that is how a designer thinks about a reaction that fires a few
-- times -- is divided down to the turn. One unit, one scale, one ranking.
--
-- Reads the INSTANTIATED item, not the blueprint. A blueprint's `bonus` and `resist` hold unresolved
-- Curve tables (`defense = Curve.ramp(4, 14)`); Item.instantiate is what collapses those to the number
-- for a level, and grading the raw table is both meaningless and a crash.
local function moveTurns(behavior)
    if type(behavior) ~= "table" then return Grade.MOVE_BEHAVIOR_DEFAULT end
    return Grade.MOVE_BEHAVIOR_TURNS[behavior.mode] or Grade.MOVE_BEHAVIOR_DEFAULT
end

local function passiveValue(def, rows, item)
    local src = item or def
    local turn = Grade.turnValue()
    local total, estimated = 0, false

    if src.bonus then
        local v = Grade.statSwing(src.bonus)
        if v ~= 0 then
            rows[#rows + 1] = { "stat bonus", v }; total = total + v
        end
    end

    -- Authored per fight (see Grade.traitValue), spent per turn.
    for _, id in ipairs(def.traits or {}) do
        local v, authored = Grade.traitValue(id)
        if not authored then estimated = true end
        v = v / Grade.FIGHT_TURNS
        rows[#rows + 1] = { (authored and "trait:" or "trait?:") .. id, v }
        total = total + v
    end

    -- Resists are SUMMED, not picked. Combat.mitigatedDamage adds every resist matching any tag on the
    -- blow (docs/balance.md's ARMOR_SHARE note is entirely about this), so an iron plate's
    -- `physical 4, slash 4` takes EIGHT off a sword, not four. Reading the single worst entry priced
    -- every layered coat at half what it does, sank the whole armour type to the bottom of its shelf,
    -- and then trapped it there: a low slot means a low armour cap, which means the rescale cuts the
    -- coat's defense, which lowers its grade again. armor_iron_plate rode that spiral down to zero
    -- defense at 260 gold.
    --
    -- Measured per PROBE, the way Balance.mitigation measures a body: sum the entries a given blow
    -- would match, and take the best of those totals -- the answer to "how much does this stop from the
    -- thing it is meant to stop".
    if src.resist then
        local best = 0
        for _, name in ipairs(Balance.PROBE_ORDER) do
            local sum = 0
            for _, tag in ipairs(Balance.probe(name).tags) do
                local r = src.resist[tag]
                if type(r) == "number" then sum = sum + math.abs(r) end
            end
            best = math.max(best, sum)
        end
        if best > 0 then
            local v = best * Grade.STAT_VALUE.defense
            rows[#rows + 1] = { "resist", v }; total = total + v
        end
    end

    -- Ground that walks with the bearer, and its cousins: a hazard the wearer never spends an action
    -- on, so it is worth a hazard's per-turn value every turn, for free.
    for field, label in pairs({ incense = "incense", trail = "trail", aura = "aura" }) do
        if def[field] then
            local v = Grade.PLACED_TURNS.hazard * turn
            rows[#rows + 1] = { label, v }; total = total + v
        end
    end

    -- Mechanics conferred by a bare tag (see Grade.TAG_TURNS): the only rules an item can carry with
    -- no field at all to read. Authored per fight, like a trait.
    for _, tag in ipairs(src.tags or {}) do
        local turns = Grade.TAG_TURNS[tag]
        if turns then
            local v = (turns / Grade.FIGHT_TURNS) * turn
            rows[#rows + 1] = { "tag:" .. tag, v }; total = total + v
        end
    end

    -- The remaining passive fields, each quoted per fight and spent per turn, like a trait.
    --
    -- A MOVEMENT RULE IS WEIGHED BY WHICH RULE IT IS (Grade.MOVE_BEHAVIOR_TURNS). One weight for the
    -- field covered two different promises: walking THROUGH enemy bodies and blinking to a tile. The
    -- first declines the opposing formation the way `flying` declines the terrain -- every wall of
    -- bodies in the game is a wall this wearer does not meet -- and it was graded at half of flight.
    local perFight = {
        { def.moveBehavior, moveTurns(def.moveBehavior), "move behavior" },
        { def.terrainEase, 0.6, "terrain ease" },
        { def.statusImmunity, 1.6, "status immunity" },
        { def.manaShield, 1.4, "mana shield" },
    }
    for _, row in ipairs(perFight) do
        if row[1] then
            local v = (row[2] / Grade.FIGHT_TURNS) * turn
            rows[#rows + 1] = { row[3], v }; total = total + v
        end
    end

    -- A wait behavior replaces the turn you spend waiting with one that does something (Overwatch
    -- shooting whatever walks in). That is a turn re-earned, on the turns you use it -- per turn
    -- already, so it is not divided down.
    if def.waitBehavior then
        local v = Grade.VERB_TURNS.extraAction * turn * 0.5
        rows[#rows + 1] = { "wait behavior", v }; total = total + v
    end

    return total, estimated
end

-- THE GRADE. Returns `value, breakdown`, where breakdown is
-- { rows = { { label, value } ... }, estimated = bool, active = n, passive = n }.
--
-- `estimated` says the number leans on at least one un-authored trait weight, so a report can mark it
-- rather than presenting a placeholder as a measurement.
function Grade.of(idOrDef)
    local id, def = idOrDef, idOrDef
    if type(idOrDef) == "string" then def = Item.defs[idOrDef] else id = nil end
    if not def then return nil end

    -- AN AUTHORED JUDGEMENT WINS OUTRIGHT, exactly as it does for a status (Grade.statusValue) and a
    -- trait (Grade.traitValue), and for the same reason those two have the hatch: some effects are not
    -- derivable by a dry run, and a number a designer argued for beats a number an instrument could not
    -- read. `grade` is in TURNS, the unit everything here converts through.
    --
    -- WHAT NEEDS IT, as of 2026-09-17: the items converted off the parked relic shelf that rewrite a
    -- RULE (Item.RULE_NAMES -- health pinned at 1, no walking, mana paid in blood) and the ones that act
    -- between fights. A rule rewrite has no damage figure to replay: its whole worth is in what it lets
    -- the rest of the grid do, which is a build, not a swing. Without this they all scored a confident
    -- 0.0 and a recut would have filed The Rooted Oath at tier 1 beside a broken wand.
    local authored = tonumber(def.grade)
    if authored then
        local total = authored * Grade.turnValue()
        return total, { rows = { { "authored", total } }, estimated = false,
            active = 0, passive = total, blind = false }
    end

    local rows = {}
    local item = id and Item.instantiate(id, 1, 0) or nil
    local active = item and activeValue(def, item, rows) or 0
    local passive, estimated = passiveValue(def, rows, item)
    local total = active + passive

    -- A two-handed weapon costs the grid cell a second item would have filled.
    if (tonumber(def.hands) or 1) >= 2 then
        total = total * Grade.TWO_HANDED_DISCOUNT
        rows[#rows + 1] = { "two-handed", -(total / Grade.TWO_HANDED_DISCOUNT - total) }
    end

    -- BLIND, not weak. If nothing but the turn's own cost landed in the breakdown, the dry run saw
    -- nothing -- and for a handful of items that is the truth about the RUN, not about the item.
    -- Detonator needs a charge already planted, Dual Wield needs weapons beside it in the grid, the
    -- coin abilities need a purse: all of them are board state a boardless replay cannot have. Saying
    -- so is the difference between "this item is worth nothing" and "this instrument cannot see it",
    -- and only the second one is true. A caller ranks these last or sets them aside; it must not read
    -- the number as a judgement.
    local positive = false
    for _, row in ipairs(rows) do
        if row[2] > 0 then positive = true break end
    end

    -- A PASSIVE CAN BE BLIND TOO, and until 2026-09-17 only an active could be. The test above was
    -- `item.activeAbility ~= nil`, which made the whole idea of "this instrument cannot see it" a
    -- property of having an ability -- so a passive whose mechanism is unreadable scored a confident
    -- zero instead of admitting it could not be read. Three mechanisms are unreadable by a dry run and
    -- a blueprint may carry one without an ability: a rule rewrite, an opening boon, and a
    -- between-fight hook. Any of them with nothing positive in the breakdown is blindness, not worth.
    --
    -- An item that would rather say a number than be set aside authors `grade` above and skips all of
    -- this. This branch is the safety net for the ones nobody has judged yet.
    local unreadable = (item ~= nil)
        and (item.activeAbility ~= nil or item.rules ~= nil or item.openingBoon ~= nil
             or item.encounterCleared ~= nil)

    return total, { rows = rows, estimated = estimated, active = active, passive = passive,
        blind = (not positive) and unreadable or false }
end

-- ---------------------------------------------------------------------------
-- Price: the last link in the chain
-- ---------------------------------------------------------------------------
--
-- grade -> slot -> price, one direction only. Price used to be the INPUT to the shelf ordering, which
-- is how the ladder ended up sorted by item category (a consumable is cheap for being one-shot, a
-- passive dear for being permanent), and it is now the output: what a rung costs is a property of the
-- rung, not of the thing standing on it.
--
-- So every item on a slot costs the same, and the only thing that varies it is being SPENT. A
-- consumable is one use and then gone, and pricing it level with a weapon you keep would make it a
-- purchase nobody sensible makes -- which is the one true thing the old price scale was saying.
-- Deliberately NOT scaled by the finer grade: two items on a rung are meant to be a choice between
-- effects, and a price that separated them would put a thumb on that scale.
-- SLOTS THE GRADE MAY NOT DECIDE, each with the contract that fixed it and a spec that already
-- enforces it. A power ranking knows what an item is worth; it does not know that the general store
-- was dissolved and its wares promised to stay un-gated, or that a discipline's gate was chosen to sit
-- between the half of its kit that earns and the half that spends. Those are authored decisions, and a
-- ranking that quietly overruled them would break a test whose name explains exactly why it exists.
--
-- Named one by one with reasons rather than inferred, for the same reason Balance.MAGNITUDE_WAIVERS is:
-- a heuristic that swept these up would also sweep up things nobody decided, and the next author would
-- have no way to tell the two apart. The twelve family base weapons are NOT here -- they are read off
-- Balance.FAMILY_BASE by the tool, so the pin list and the magnitude ladder cannot name different ones.
--
--   at   the exact slot it must unlock from
--   min  the earliest it may unlock from
--   max  the latest
Grade.SLOT_PINS = {
    -- THE CLASS-UNLOCK DESIGN'S PLACEMENTS (2026-10-15). Each sits where a class's unlock deed needs it, so
    -- a re-grade must not move it (docs: the class-unlock review, round 13 to 22).
    ability_charm = { at = 3, why = "Lust's first floor: the Beastmaster deed is charm 10 beasts" },
    consumable_reviving_salts = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a standing item: the Necromancer deed is revive allies 15 times" },
    ability_summon_fire_elemental = { at = 6, why = "a mage's first summon, one rung before the Summoner gate" },
    ability_brace = { at = 0, why = "the knight's root-unlock gift: worn at the level 0 a fresh class stands at (2026-12-22)" },
    ability_quick_brew = { at = 0, why = "the alchemist's root-unlock gift: worn at the level 0 a fresh class stands at (2026-12-22)" },

    -- THE RAMP'S BACK END, PAID BACK (2026-10-22). The pins above added three wares to the front quarter
    -- of the ladder and took Charm out of the back, and the city's shelves read 1.11 against the 1.15
    -- tests/unlock_ladder_spec.lua cuts the ramp for. A full re-cut was tried on 10-15 and moved ~30 line
    -- trophies off their floors, so two finds were lifted by hand instead: the grader's two highest
    -- unpinned stocked finds in the front quarter, both Lodge bows, both described as late pieces.
    weapon_last_word = { at = 13, why = "the heaviest shot in the game when a fight goes wrong: a deep find" },
    weapon_windward = { at = 12, why = "'for afterwards', past the bows that teach distance first" },

    -- ---------------------------------------------------------------------------
    -- RE-PINNED AFTER THE RULER MOVED (2026-09-22)
    -- ---------------------------------------------------------------------------
    --
    -- Grade.PRESTIGE converts to level 19 now rather than level 3 (see its header), so the whole
    -- catalogue re-graded and 120 wares moved slot. Most of that is the point. What it also did was
    -- knock over five pieces of authored intent that had been RIDING the grader rather than stated --
    -- they sat where they needed to sit because the old ruler happened to put them there, and nothing
    -- said so. A pin is how a human overrules the grader, and these five are now said out loud.
    --
    -- THE SIX REMAINING STANDING DRAUGHTS. Three of the nine were already pinned here; the other six
    -- were at rung 0 by grade alone and the re-cut lifted them off the rack. The rule is CLAUDE.md's
    -- and it is not a grading question at all: "a rung is a gate, and a gate on a healing potion prices
    -- a need". All nine stand from the first visit.
    consumable_ball_bearings = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a standing draught: a gate on it would price a need" },
    consumable_clearwater_vial = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a standing draught: a gate on it would price a need" },
    consumable_mana_potion = { at = 0, why = "a standing draught: a gate on it would price a need" },
    consumable_net = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a standing draught: a gate on it would price a need" },
    consumable_panacea = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a standing draught: a gate on it would price a need" },
    consumable_stamina_potion = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a standing draught: a gate on it would price a need" },
    -- ...and the one way out of a fight that is going wrong, which is a need of the same kind (2026-10-24).
    consumable_smoke = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a standing escape: a gate on the way out would price a need" },

    -- THE CHASE IS THE DEEPEST THING ON ITS OWN LIST, which is the whole of the drop-rate design: a
    -- floor picks a rank before it looks at who died, so within one body's list the TIER IS THE RARITY
    -- (docs/drops.md) and there is no per-entry weight to tune. The re-grade collided the boar's horn
    -- with his chase at the same rung and dropped the Sow's pelt to rung 3, under her own claw --
    -- which would have made the rarest thing she carries the commonest thing she pays.
    utility_treeline_horn = { at = 12, why = "under the Last Sounder: the chase is the deepest on the list" },
    utility_the_yearling_pelt = { at = 13, why = "the Sow's chase, and it must outrank her knapped claw" },
    armor_quicksilver_mantle = { at = 9, why = "the King Slime pays SOMETHING in the band of the floors he is met on" },

    -- The five wares that were classless while the Cafe was a general store. Each went home to the
    -- house that wanted it, and each kept its opening-shelf place, because being there from the first
    -- visit was the one thing the general store was really providing (tests/progression_spec.lua).
    utility_torch = { at = 0, why = "a rehomed general good: un-gated since the Cafe closed its shelf" },
    utility_boots_of_speed = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a rehomed general good" },
    utility_stormglass_rod = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a rehomed general good" },
    consumable_witchlight_flare = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a rehomed general good" },
    utility_wellspring_sandals = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a rehomed general good" },
    -- The resale rack is gone, so exactly one shelf sells the commonest thing in the game, and it sells
    -- it from the first visit.
    consumable_healing_potion = { at = 0, why = "the Crucible's steadiest seller, and nowhere else now" },

    -- A ROCK IS OPENING-RACK STOCK OR IT IS NOT A ROCK. Moved from the Crucible to the Colosseum, and
    -- the ranking wants it a rung up from there -- it grades barely above nothing (2.5) and then takes
    -- the shelf's best fitness multiplier, because a plain physical throw is exactly what the arena's
    -- next fight is soft to. That is a true reading of the fight and the wrong reading of the item: what
    -- this thing IS is thirty gold and a fist-sized stone, the first answer a newcomer can afford to a
    -- foe standing out of reach. A gate in front of that sells nothing the player could not do by
    -- walking.
    consumable_throwing_stone = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: a rock: the cheapest ware in the arena, and gated by nothing" },

    -- THE ONE ITEM WHOSE WORTH IS NOT IN A FIGHT. It grades 0.0 and always will: it has no damage, no
    -- status, no target and no ability at all. What it buys is the run's entire haul, which happens on
    -- the overworld where nothing this ranking measures takes place (docs/overworld.md).
    --
    -- Left to the grade it lands at slot 1 and fifty-five gold, and at fifty-five gold a player carries
    -- three of them permanently -- which makes walking out of a bad run free, which is precisely the
    -- exploit the extraction rule was written to close. The pin is the price: mid-line, where a company
    -- has a haul worth protecting and the coin is a real decision.

    -- THE PROLOGUE'S TEACHING SPELL. The first working the player ever casts, and the lesson's closing
    -- beat is built on its exact weight -- data/characters/character_demon_grunt_tutorial.lua's health is "the
    -- SUM of five authored blows" and this is one of them.
    --
    -- Jolt used to be pinned here, and that was the wrong fix. The grade kept sending Jolt up the shelf
    -- and it was RIGHT to: a stun on a bolt is a large thing to carry, and holding it at slot 0 to
    -- protect a script meant one item was answering to two masters. Splitting it was the answer --
    -- ability_minor_shock carries the lesson's numbers, Jolt is graded for what it does -- and this pin
    -- now holds the spell that actually has a script to protect.
    ability_minor_shock = { at = 0, why = "the prologue's teaching spell: the lesson is tuned to its weight" },

    -- PLACED BY HAND, because the grader is honest about not being able to see them. Both are blind to
    -- the dry run -- Collapse drags whatever is within four tiles and Understudy repeats whatever your
    -- side last did, so a replay with no board finds nothing to drag and nothing to repeat, and their
    -- grades describe the instrument rather than the item. Neither carries a discipline, so neither is
    -- held above the discipline floor by anything; slot 3 is the author's call about where two
    -- board-reading abilities belong on a shelf.
    --
    -- The other ten items the dry run cannot see all carry a discipline and were judged to be sitting
    -- correctly already, so they kept their slots and stayed out of the spread.
    --
    -- THAT STOPPED BEING SAFE WHEN THE BAND WAS RE-CUT. A blind row keeps whatever slot it has, and the
    -- shelves went from twelve rungs to six -- so eight of those ten were left standing at slots 6 to 10
    -- on a shelf whose deepest rung is 5. A gate above the top rung is stock nothing opens. They are
    -- placed by hand at their old depth read against the new band (old/11 x 5), which is the same
    -- rescale the rest of the pins took; where they belong ON MERIT is still a question the dry run
    -- cannot answer, and pinning them is how it stays an author's answer rather than a silent one.
    ability_collapse = { at = 1, why = "blind to the dry run: placed by hand" },
    ability_bring_it_down = { at = 4, why = "blind to the dry run: rescaled into the six-rung band" },
    ability_distil = { at = 4, why = "blind to the dry run: rescaled into the six-rung band" },
    consumable_sappers_line = { at = 5, why = "blind to the dry run: rescaled into the six-rung band" },
    ability_shared_burden = { at = 3, why = "blind to the dry run: rescaled into the six-rung band" },
    ability_field_assembly = { at = 3, why = "blind to the dry run: rescaled into the six-rung band" },
    ability_raise_dead = { at = 5, why = "blind to the dry run: rescaled into the six-rung band" },
    ability_dispel_illusions = { at = 2, why = "blind to the dry run: rescaled into the six-rung band" },
    ability_ley_line = { at = 5, why = "blind to the dry run: rescaled into the six-rung band" },
    ability_dual_wield = { at = 3, why = "blind to the dry run: rescaled into the six-rung band" },
    ability_understudy = { at = 1, why = "blind to the dry run: placed by hand" },

    -- PLACED BY HAND against the grade rather than around a blind spot. The dry run reads the Muster
    -- Rift perfectly well -- the teleport scores +5.0 -- and still nets it to -4.0, because everything
    -- it does is spent on the turn it costs, and the unit here is damage. What the ruler cannot price
    -- is WHAT is moved: a whole side, any distance, which is a verb nothing else in the game has. A
    -- party split by terrain or strung out by a chase is a party losing, and this un-loses it in one
    -- action. That is not opening-rack stock at 80 gold, whatever it grades.
    ability_muster_rift = { at = 4, why = "board-scale repositioning: not a verb the opening rack sells" },

    -- PLACED BY HAND for a different reason: the grade can see this one perfectly well now. Polymorph
    -- read at half a turn until status_polymorph carried an authored weight (the pig's emptiness is not
    -- a field), and on merit it ranks a rung below this. The last rung is the author's, and the thing it
    -- is protecting is not power but reach: taking a body out of the fight outright, deterministically,
    -- with no roll to survive, is not a verb the Arcanum hands over in its first half.
    ability_polymorph = { at = 3, why = "removing a body outright is not opened in the line's first half" },

    -- PLACED BY HAND against a grade the tool reads correctly, so it carries that row's burden of proof.
    -- Disarm moved from the Crucible to the Undercroft and grades 5.3 there, which lands it at slot 7 --
    -- and the number is honest: a status that refuses a body its weapon for a few turns really is worth
    -- most of a turn against the average body. What the ruler cannot price is the shelf's ORDER. This is
    -- greed's verb taught small: `steal` one step short, the version that only knocks the thing loose,
    -- and it belongs beside Pickpocket (3) at the front of the line rather than among the executes and
    -- the outright thefts the Undercroft's deep shelf is for. Slot 7 would sell the lesson after the
    -- graduation.
    ability_disarm = { at = 2, why = "greed's verb taught small: it sits beside Pickpocket, not past the executes" },

    -- HEAVY ARMOUR NEEDS A DEEP ENOUGH RUNG TO BE LEGAL ON. Balance.ARMOR_SHARE caps one piece at 40%
    -- of the attack budget AT ITS OWN SLOT, and the iron plate's resist bag (physical 4, slash 4,
    -- pierce 4) already takes 8 off a sword before its defense is counted at all -- more than the whole
    -- cap allows on an early rung. Graded on protection alone it ranks low, lands early, and the rescale
    -- then cuts its defense to fit the cap it cannot fit: it rode that spiral down to 0 defense at 260
    -- gold, which is an item that costs money to be worse than nothing.
    --
    -- The floor is the armour's own protection deciding where it may sit, not a correction to the
    -- grade. Its authored slot is where its bag is legal.
    armor_iron_plate = { min = 3, why = "its resist bag is only legal at the cap from this rung up" },

    -- CADENCE: the Colosseum's rung 2, which the re-cut left opening a single plain row.
    --
    -- The shelf was cut into six rungs and is cut into nine now -- one per rung of the class ladder that
    -- opens it (Class.CLASS_LEVEL_CAP) -- and spreading the same stock over three more bands left
    -- exactly one house with a gate that barely moves: a player climbs a whole rogue... fighter level and
    -- the arena's shop shows them one new row. `tests/balance_spec.lua`'s fair-share case is what caught
    -- it, and this is the fix that file's own note prescribes.
    --
    -- Taken from rung 3, which still opens two plain rows without it, and taken deliberately rather than
    -- handed back to the ranking: every candidate the grade offers drags its own magnitude rescale along
    -- and vacates the rung it came from, so the hole simply walks a gate down per round. Which stock
    -- rises is an authoring decision, so it is authored.
    --
    -- Heave is the right one to move. It is pure displacement -- what it does on open ground is shove a
    -- body, and the damage only lands on a blocked throw -- so it is a verb a newcomer to the sand can
    -- use before they own anything to follow it up with, and the arena is the house whose whole argument
    -- is where the other man is standing.
    ability_heave = { at = 2, why = "cadence: the Colosseum's rung 2 opened one plain row without it" },

    -- The Mammonite gate sits at slot 6 BETWEEN the halves of its kit: the earners are already on sale
    -- when the discipline unlocks, and the spenders are Aurea's own art, still two tiers off. Pinned as
    -- an ordering rather than as literal numbers, exactly as tests/purse_spec.lua asserts it.
    -- `at` rather than `max`, because this one is BLIND (it reads the purse, which a boardless replay
    -- has none of) and a blind row is set aside from the spread entirely -- so a ceiling has nothing to
    -- act on and it sat above its own gate. The other earner is graded and a ceiling holds it fine.
    ability_ledgers_due = { at = 2, why = "a Mammonite earner: buyable by the time the gate clears" },
    ability_price_on_the_head = { max = 2, why = "a Mammonite earner" },
    -- THE GATE MOVED, SO THE HALVES MOVED WITH IT. These four wait past the Mammonite's own gate
    -- and the gate is a rogue level now (data/classes/mammonite.lua), not the Undercroft's
    -- sixth job -- so a `min` of 4 that used to sit two tiers ahead of it now sits two behind.
    -- The claim is unchanged and is an ORDERING: the earners are on sale by the time you can
    -- walk in, and the spenders are Aurea's own art, still ahead of you when you do.
    -- EIGHT, NOT SEVEN, AND THE OFF-BY-ONE WAS ALWAYS HERE. The rogue rung that opens the Mammonite
    -- is 7 and the claim above is that these four wait PAST it -- which is strictly after, while
    -- `min = 7` admits 7 itself. It never showed because the grade put all four well clear of the
    -- floor; when the ruler moved (Grade.PRESTIGE's header) the Gilded Wound landed exactly on 7 and
    -- the constraint waved it through, selling the purse-spender at the same rung as the purse.
    -- A bound that only holds while nothing reaches it is not holding anything.
    ability_blood_money = { min = 8, why = "spends the purse: Aurea's art, and it waits past her gate" },
    ability_gilded_wound = { min = 8, why = "spends the purse" },
    ability_grease_palms = { min = 8, why = "spends the purse" },
    ability_open_account = { min = 8, why = "spends the purse" },

    -- THE WARD LINE IS PLACED, NOT RANKED -- both halves, at 3 and at 9, across all seven houses.
    --
    -- This is the hand-placed row of the table above and it carries that row's burden of proof, so:
    -- the grade reads this family perfectly well and reads it LOW, because both halves score as a turn
    -- spent to prevent less than a swing (-4.9 and -2.0 against the reference body). That reading is
    -- honest about the average turn and wrong about the family, which does not exist for the average
    -- turn. A ward is bought for the one telegraphed blow the fight actually turns on, and a dry run
    -- against a reference body has no telegraph in it -- the whole of what you are paying for is
    -- invisible to the instrument. Left to the ranking the line pooled at slot 0, which prices refusing
    -- a dragon's breath as opening-rack stock.
    --
    -- The two rungs are the family's shape rather than two numbers: a house teaches you to take the
    -- blow (3) long before it teaches you to refuse it (9), and voiding a blow outright is late-line
    -- power in the same way ability_polymorph's reach is. Every house reaches slot 10, so 9 is a real
    -- rung on all seven shelves and not a clamp.
    --
    -- tests/vulnerability_spec.lua asserts the ordering; these pins are what hold it.
    ability_ward_fire = { at = 1, why = "the ward line is placed at 1: taught before it is refused" },
    ability_ward_ice = { at = 1, why = "the ward line is placed at 1" },
    ability_ward_lightning = { at = 1, why = "the ward line is placed at 1" },
    ability_ward_water = { at = 1, why = "the ward line is placed at 1" },
    ability_ward_dark = { at = 1, why = "the ward line is placed at 1" },
    ability_ward_holy = { at = 1, why = "the ward line is placed at 1" },
    ability_ward_acid = { at = 1, why = "the ward line is placed at 1" },
    ability_ward_poison = { at = 1, why = "the ward line is placed at 1" },
    ability_ward_slash = { at = 1, why = "the ward line is placed at 1" },
    ability_ward_impact = { at = 1, why = "the ward line is placed at 1" },
    ability_ward_pierce = { at = 1, why = "the ward line is placed at 1" },

    ability_seal_fire = { at = 4, why = "voiding a blow outright is late-line power, not a graded row" },
    ability_seal_ice = { at = 4, why = "the seal line is placed at 4" },
    ability_seal_lightning = { at = 4, why = "the seal line is placed at 4" },
    ability_seal_water = { at = 4, why = "the seal line is placed at 4" },
    ability_seal_dark = { at = 4, why = "the seal line is placed at 4" },
    ability_seal_holy = { at = 4, why = "the seal line is placed at 4" },
    ability_seal_acid = { at = 4, why = "the seal line is placed at 4" },
    ability_seal_poison = { at = 4, why = "the seal line is placed at 4" },
    ability_seal_slash = { at = 4, why = "the seal line is placed at 4" },
    ability_seal_impact = { at = 4, why = "the seal line is placed at 4" },
    ability_seal_pierce = { at = 4, why = "the seal line is placed at 4" },

    -- THE BACKFILL FOR THE RUNGS THE WARD LINE VACATED, and it is the second half of the pin block
    -- above rather than nine separate decisions.
    --
    -- Moving the eleven wards to slot 3 took eleven rows off slots 0-2, and five houses came out with
    -- an early quest that opened one plain row or none at all -- the Bastion and the Undercroft at
    -- quest 1, the Cathedral at quest 2, the Colosseum and the Hunter's Lodge at quest 1 with nothing
    -- whatever. A gate that opens nothing is a quest whose reward the player cannot see
    -- (tests/balance_spec.lua's fair-share rule), and the Undercroft and the Lodge are the two
    -- thinnest shelves in the game and the two that can least afford it.
    --
    -- WHY THESE ARE PINNED AND NOT REGRADED. Handing the hole back to the ranking was tried when the
    -- wards moved and reverted: every candidate the grade offers drags its own magnitude rescale along
    -- and VACATES the rung it came from, so the hole walks a gate down per round instead of closing.
    -- Which stock rises into 0-2 is an authoring decision, so it is authored -- here, where the next
    -- `grade-report apply` will read it, and not left for the pass to undo.
    --
    -- WHAT WAS PICKED, and the rule is the same at all five houses: take from a rung that still opens
    -- two plain rows without it, and prefer a piece that carries no graded magnitude, so a backfill
    -- costs a slot and a price and nothing else. Eight of the nine cost exactly that. The ninth is
    -- Penetrating Strike, which grades on its damage and is retuned to the rung it now sits on
    -- (Balance.slotTarget: 9 -> 7 unforged), because the Colosseum's slot 3 holds two wards and one
    -- other thing, and the one other thing had to be it.
    --
    -- Each reads as the house's own first lesson, which is what a quest-1 shelf is for: the Bastion
    -- sells refusing to fall, the Colosseum finding the gap in the plate, the Lodge the deeper wind
    -- and the killing eye, the Undercroft crossing the ground nobody else can.
    utility_second_wind = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: the Bastion's quest 1: what the ward line left it short of" },
    consumable_wine = { at = 1, why = "the Cathedral's quest 2: what the ward line left it short of" },
    utility_duelists_reflex = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: the Colosseum's quest 1, which opened nothing at all" },
    ability_penetrating_strike = { at = 0, why = "Quick Jab is the fighter's unlock gift (2026-12-24, the author), and a gift is worn at class level 0; it was 2 behind the 2026-11-13 first-rung rule, and the Colosseum's quest 1 before that" },
    utility_endurance = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: the Lodge's quest 1, which opened nothing at all" },
    utility_executioners_eye = { at = 2, why = "first rung is Act 0 and the gifts (Class.opensFirst); was 0: the Lodge's quest 1" },
    weapon_hornbow_of_the_hunt = { at = 1, why = "the Lodge's quest 2, vacated by the eye above it" },
    utility_feather_boots = { at = 0, why = "in Clem's kit from the day she joins at level 0 (2026-12-24); was 2 behind the first-rung rule, and the Undercroft's quest 1 before that" },
    consumable_smoke_bomb = { at = 1, why = "the Undercroft's quest 2" },
    -- THE GROVE'S FIRST SPELL (2026-09-23). The grader reads a summon and prices it near the top of
    -- the druid shelf, but a sapling is not the prize -- it is the grain Greenstep and Through the
    -- Grain step between (models/grove.lua). Graded alone it landed at 15, ten rungs above the step
    -- that needs it, which strands the whole growing half of the shelf behind its own entry point.
    ability_seedfall = { max = 4, why = "the grove's first spell: Greenstep and Through the Grain need its saplings" },

    -- ACT 0 IS WORN AT CLASS LEVEL 0 (2026-12-22, the author). With the class-level equip gate back,
    -- every body in the prologue stands at level 0 in every class, so what Act 0 hands over -- and what
    -- a companion walks in wearing -- has to sit on rung 0 or it is a piece the player is taught with
    -- and then cannot put back on. One rule, no waiver: these six were low already (1 to 3) and are
    -- the plain version of their idea, so they are PINNED. Clear Out and the Crozier are pinned too:
    -- rung-0 copies of them (Sweep, the Acolyte's Staff) were tried and refused on 2026-12-24 -- a low
    -- piece must DO something different, not be the deep one smaller -- so the real pieces moved down.
    -- tests/act_zero_wearable_spec.lua holds the whole set.
    armor_leather_armor = { at = 0, why = "the base armor, worn by the avatar and Rowan from the first fight" },
    armor_salamander_hide = { at = 0, why = "Act 0's typed-mitigation lesson, handed over before the Champion" },
    utility_wolfsbane_oil = { at = 0, why = "Act 0's adjacency-aura lesson, the shrine's gift" },
    ability_mark_target = { at = 0, why = "Act 0's adjacency-gate lesson, and the hunter's unlock gift" },
    ability_renewal = { at = 0, why = "Act 0's lesson in a status you want, the last chest's" },
    ability_heal = { at = 0, why = "the priest's first spell: Xin's kit and the priest's unlock gift" },
    ability_cheap_shot = { at = 0, why = "the rogue's unlock gift: grit that Blinds, which sets up Exploit Weakness rather than copying it" },
    ability_snare = { at = 0, why = "Act 0's trap lesson, the first rescue fight's spoils (the author's pick over Shout)" },
    ability_clear_out = { at = 0, why = "Act 0's ring lesson, Rowan's gift in the village fight (graded 11; the author pinned it over a weaker copy)" },
    armor_stalkers_mantle = { at = 0, why = "Clem's signature: her opening blow from cover, worn from the day she joins (graded 1)" },
    ability_steady_breath = { at = 0, why = "Saber's signature: her next wind-up lands sooner, worn from the day she joins" },
    weapon_solvent_rod = { at = 0, why = "Ren's signature weapon: a bolt that strips a blessing, worn from the day she joins" },
    weapon_crozier = { at = 0, why = "Xin's signature weapon, worn from the day she joins (graded 13; the author pinned it over a weaker copy)" },
}

Grade.PRICE_BASE = 80   -- what the opening rung costs
Grade.PRICE_STEP = 60   -- and what each rung of a TWELVE-rung shelf added
Grade.PRICE_SPAN = 12   -- the shelf that step was chosen against; see below
Grade.PRICE_TYPE = {
    consumable = 0.4,   -- one-shot: the discount, and the only one
}

-- The shelf price of an item unlocking at `slot`, before any forge level (Vendor.priceFor still
-- applies that on top). Rounded to the nearest five, because a shelf full of prices like 447 reads as
-- noise where 445 reads as a number somebody chose.
--
-- THE STEP IS PER RUNG OF A TWELVE-RUNG SHELF, and the slot is read as a POSITION on whatever ladder it
-- is actually on. The two were the same number while every house had twelve rungs; when the shelves
-- were re-cut to six (models/errand.lua's ladder), reading the raw slot silently halved the top of the
-- economy -- the dearest thing in the game went from 800 gold to 380, which is not a decision anybody
-- made about prices. It quietly broke things keyed to the band as well: the descent's sealed finds are
-- drawn ABOVE what a floor pays (models/spoils.lua), and on floor nine there was no longer anything
-- above it, so the chests stopped sealing.
--
-- The price ladder therefore spans what it always spanned end to end, and the rung count decides how
-- big each step up it is rather than where it stops.
function Grade.priceFor(slot, itemType)
    local Balance = require("models.balance")
    local top = Balance.maxSlot()
    local rungs = (top and top > 0) and top or (Grade.PRICE_SPAN - 1)
    local step = Grade.PRICE_STEP * (Grade.PRICE_SPAN - 1) / rungs
    local base = Grade.PRICE_BASE + step * math.max(0, slot or 0)
    local scaled = base * (Grade.PRICE_TYPE[itemType] or 1)
    return math.max(5, math.floor(scaled / 5 + 0.5) * 5)
end

-- ---------------------------------------------------------------------------
-- Fitness: is it any use against what comes NEXT?
-- ---------------------------------------------------------------------------
--
-- Raw power is not the whole question. A shelf is a ladder a player climbs against a specific
-- opposition, so the thing you unlock at slot 1 has to be worth carrying into the slot 2 quest -- and
-- an item is worth nothing there, whatever it grades, if that quest fields bodies that wall its damage
-- type or shrug off the status it exists to apply.
--
-- WHY THIS IS NOT PART OF Grade.of, and the line is load-bearing. Fitness needs to know which quest
-- comes next, which means it needs a SLOT -- and a power grade that read a slot would be the exact
-- tautology this whole file exists to break. So the slot is a PARAMETER here, never a lookup: the raw
-- grade proposes a placement, and fitness scores that proposal. One pass, in that order, and the
-- report says so. Iterating the two to a fixed point is deliberately not done -- a ranking that feeds
-- its own input is how the last two attempts at this failed to converge (Balance.slotAnchors' header).
--
-- SPARSE BY DESIGN. Most slots have no quest authored yet. A slot with nothing to face returns nil --
-- no verdict rather than an invented one -- and the report leaves those items ranked on power alone.

-- What the house `class` puts on the board at `slot`: every body of the sponsor's quest that sits
-- there (Balance.sponsorDoneFor), grown to that quest's own prestige. Memoized per house and slot.
function Grade.opposition(class, slot)
    local key = "opp:" .. tostring(class) .. ":" .. tostring(slot)
    if cache[key] ~= nil then return cache[key] or nil end

    local Quest = require("models.quest")
    local sponsor = require("models.vendor").forClass(class)
    local bodies = {}
    if sponsor then
        for questId, def in pairs(Quest.defs) do
            if def.sponsor == sponsor and Balance.sponsorDoneFor(questId) == slot then
                for _, row in ipairs(Balance.bodiesFor(questId)) do
                    bodies[#bodies + 1] = { id = row.id, role = row.role,
                        prestige = Balance.prestigeFor(questId) }
                end
            end
        end
    end
    cache[key] = (#bodies > 0) and bodies or false
    return cache[key] or nil
end

-- How well `id` reads against the opposition one slot on, as a MULTIPLIER: 1.0 means it works exactly
-- as the generic reference says, below 1 means that fight answers it. Returns `ratio, notes` -- or nil
-- when there is no quest at slot+1 to measure against, which is most of them today.
--
-- Two questions, because they are the two ways an item is answered: is its damage type walled, and is
-- the status it exists to apply one those bodies simply ignore.
function Grade.fitness(id, class, slot)
    local def = Item.defs[id]
    if not def then return nil end
    local bodies = Grade.opposition(class, (slot or 0) + 1)
    if not bodies then return nil end

    local item = Item.instantiate(id, 1, 0)
    local ab = item and item.activeAbility
    if not ab or not ab.effect then return nil end
    local out = Combat.abilityOutput(caster(isMagical(def)), item)
    if not out then return nil end

    local notes = {}

    -- Does its blow land on these bodies the way it lands on the reference one?
    local damageRatio = 1
    if (out.damage or 0) > 0 then
        local ref = math.max(1, landed(out.damage, def.tags))
        local sum, n = 0, 0
        for _, body in ipairs(bodies) do
            local unit = Balance.unitFor(body.id,
                require("models.growth").levelForPrestige(body.prestige))
            sum = sum + Combat.mitigatedDamage(unit, out.damage, def.tags or {})
            n = n + 1
        end
        if n > 0 then
            damageRatio = (sum / n) / ref
            if damageRatio < 0.7 then
                notes[#notes + 1] = string.format("its damage type lands %d%% here", damageRatio * 100)
            end
        end
    end

    -- Is what it applies something these bodies are simply immune to?
    local statusRatio = 1
    local wanted = #(out.statuses or {})
    if wanted > 0 then
        local reachable, total = 0, 0
        for _, body in ipairs(bodies) do
            local unit = Balance.unitFor(body.id,
                require("models.growth").levelForPrestige(body.prestige))
            for _, entry in ipairs(out.statuses) do
                total = total + 1
                if not Status.isImmune(unit, entry.id) then reachable = reachable + 1 end
            end
        end
        if total > 0 then
            statusRatio = reachable / total
            if statusRatio < 0.7 then
                notes[#notes + 1] = string.format("%d%% of these bodies ignore what it applies",
                    (1 - statusRatio) * 100)
            end
        end
    end

    -- Weighted toward whichever half the item actually IS: a pure debuff is not saved by its damage
    -- landing, and a plain weapon is not condemned by a status it never applies.
    local ratio
    if (out.damage or 0) > 0 and wanted > 0 then
        ratio = damageRatio * 0.6 + statusRatio * 0.4
    elseif wanted > 0 then
        ratio = statusRatio
    else
        ratio = damageRatio
    end

    return math.max(0.1, math.min(1.4, ratio)), notes
end

-- Every item of a class, richest first. `opts.priced` limits it to the shelf; without it the 166
-- quest rewards are ranked alongside, which is the whole reason the grade refuses to read a price.
function Grade.rank(class, opts)
    opts = opts or {}
    local rows = {}
    for id, def in pairs(Item.defs) do
        local matches = (class == nil) or (def.class == class)
        if matches and (not opts.priced or def.price) then
            local value, breakdown = Grade.of(id)
            if value then
                rows[#rows + 1] = { id = id, def = def, value = value, breakdown = breakdown }
            end
        end
    end
    table.sort(rows, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        return a.id < b.id
    end)
    return rows
end

-- Drop every memoized reference. Peer of Balance.reset, and sits at the file foot for the reason that
-- one had to move there: above the locals it clears, the names resolve to globals and nothing is
-- actually dropped.
function Grade.reset()
    cache = {}
end

return Grade
