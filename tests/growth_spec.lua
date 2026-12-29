-- Tests for the character progression system (models/growth.lua): class growth tables, dominant-class
-- resolution, deterministic level-up gains, and the Combat.useItem usage tally that feeds it. The
-- save round trip and the Quest.complete advancement hand-off are covered in progression_spec.lua.

local Growth = require("models.growth")
local Character = require("models.character")
local Item = require("models.item")
local Class = require("models.class") -- roots(): the seven, since the fold (docs/class-fold.md)
local Combat = require("models.combat")

local function arena(cols, rows)
    local tiles = {}
    for y = 1, rows do
        tiles[y] = {}
        for x = 1, cols do
            tiles[y][x] = { type = "ground", moveCost = 1, walkable = true, sightCost = 0 }
        end
    end
    return { cols = cols, rows = rows, tiles = tiles, objective = { type = "killAll" } }
end

local function unit(id, x, y) return { char = Character.instantiate(id), x = x, y = y } end
local function openTurn(c, u) c.turn = { unit = u, moved = false, moveCost = 0 } end

local function weaponOf(char, id)
    for _, it in ipairs(Character.eachItem(char)) do
        if it.id == id then return it end
    end
end

return require("tests.support.unparked")({
    -- --------------------------------------------------------------- growth tables
    {
        name = "every class has a growth table, and it only names real stats",
        fn = function()
            local knownStat = {
                health = true, mana = true, stamina = true, staminaRegen = true,
                damage = true, magicDamage = true, defense = true, magicDefense = true,
                movement = true, speed = true, skill = true, luck = true,
            }
            for class in pairs(Class.roots()) do
                local def = Growth.defs[class]
                assert(def, "class '" .. class .. "' has no data/growth file")
                assert(next(def), class .. " growth table is empty")
                for stat in pairs(def) do
                    assert(knownStat[stat], class .. " grows unknown stat '" .. stat .. "'")
                end
            end
            -- movement is deliberately never grown (grid balance).
            for class, def in pairs(Growth.defs) do
                assert(def.movement == nil, class .. " must not grow movement")
            end
            -- Nor are skill and luck, for the same KIND of reason movement isn't, though the mechanism
            -- differs. Movement is held still because the grid is a fixed size. Accuracy is held still
            -- because it is read as a DIFFERENCE: hit% is Hit minus Avoid, and enemies scale with the
            -- player (Growth.ENEMY_DAMAGE_GROWTH). A skill table and a luck table climbing on both
            -- sides of that subtraction cancel exactly -- the numbers would move every level and the
            -- hit chance would not, which is a stat that costs a save field and buys no decision.
            -- Worse, they would not cancel forever: on a 0-10 band, even a tenth of a point per level
            -- leaves the band inside one career, and the clamp would quietly eat the overflow.
            --
            -- So skill and luck are what a body IS, not what it becomes -- authored per blueprint and
            -- moved only by gear and statuses, which is where an accuracy DECISION belongs. See
            -- docs/accuracy.md and Character.ACCURACY_STATS.
            for class, def in pairs(Growth.defs) do
                assert(def.skill == nil, class .. " must not grow skill")
                assert(def.luck == nil, class .. " must not grow luck")
            end
        end,
    },

    {
        -- The invariant that lets enemies scale 1:1 with the player at any LEVEL_CAP. Mitigation is
        -- subtractive with a floor of 1, so a class gaining less survivability per level than a scaled
        -- enemy gains attack gets relatively frailer forever and is eventually one-shot. See the long
        -- note on Growth.ENEMY_DAMAGE_GROWTH.
        --
        -- A failure here is not "retune this number" -- it means that class has an expiry level.
        name = "every growth table outpaces a scaled enemy's attack, on both damage channels",
        fn = function()
            local floor = Growth.ENEMY_DAMAGE_GROWTH
            for class, def in pairs(Growth.defs) do
                -- THE NOVICE IS EXEMPT BY NAME (data/growth/novice.lua): a starting class you are meant to
                -- leave is allowed an expiry date, and its even +1 table is what the blank slate is.
                if class == Growth.NEUTRAL_CLASS then def = { health = floor } end
                for _, channel in ipairs({ { false, "physical", "defense" }, { true, "magical", "magicDefense" } }) do
                    local magical, name, stat = channel[1], channel[2], channel[3]
                    assert(Growth.meetsSurvivabilityFloor(def, magical),
                        string.format(
                            "%s buys only %d %s survivability per level (health +%d, %s +%d) but a scaled "
                            .. "enemy gains +%d attack -- it is one-shot eventually. Raise health or %s.",
                            class, Growth.survivability(def, magical), name,
                            def.health or 0, stat, def[stat] or 0, floor, stat))
                end
            end
        end,
    },
    {
        -- The offensive mirror of the case above, and it went unwritten for most of this project's
        -- life. Mitigation subtracts, so the argument runs identically in both directions: a class
        -- whose ATTACK grows slower than the enemy's ARMOUR gets relatively weaker every level and its
        -- damage converges on the floor of 1. `knight` was losing ~0.8 a level against knight-stock
        -- armour -- and the knight shelf is the sword, spear and mace the starting company carries --
        -- while `bulwark` and `sentinel` gained nothing offensively at all, forever.
        --
        -- The bar is LETHALITY_FLOOR (get better at all), not ENEMY_ARMOR_GROWTH (keep pace). A wall
        -- is allowed to lose ground on the stat sheet because its WEAPON does not: docs/balance.md
        -- holds an item's magnitude to its archetype's level at the gate that opens it. What is
        -- forbidden is a table that can never improve, whatever the player does with it.
        --
        -- One channel, not both: a class needs one way to hurt things. A mage's `damage` is 0 and that
        -- is correct, not a gap.
        name = "every growth table gets better at hurting things, on at least one channel",
        fn = function()
            for class, def in pairs(Growth.defs) do
                assert(Growth.meetsLethalityFloor(def), string.format(
                    "%s gains %d attack per level (damage +%d, magicDamage +%d) -- it never hits harder,"
                    .. " so against armour climbing ~%d a level its damage converges on the floor."
                    .. " Raise damage or magicDamage to at least %d.",
                    class, Growth.lethality(def), def.damage or 0, def.magicDamage or 0,
                    Growth.ENEMY_ARMOR_GROWTH, Growth.LETHALITY_FLOOR))
            end
        end,
    },

    -- ------------------------------------------------------------ personal growth
    {
        -- Fire Emblem's class-plus-character arithmetic (Growth.personal). Every rule the class tables
        -- are held to applies here for the same reasons, plus a budget of its own -- a personal table
        -- big enough to out-buy a class would make the forty-five-class ladder decoration.
        name = "a personal growth table is real stats, inside its budget, and never movement",
        fn = function()
            local knownStat = {
                health = true, mana = true, stamina = true, staminaRegen = true,
                damage = true, magicDamage = true, defense = true, magicDefense = true,
            }
            local authored = 0
            for id, def in pairs(Character.defs) do
                local personal = def.personalGrowth
                if personal then
                    authored = authored + 1
                    local sum = 0
                    for stat, amount in pairs(personal) do
                        -- Movement, skill and luck are excluded exactly as they are from a class table,
                        -- and for the identical reasons -- a fixed grid, and accuracy read as a
                        -- difference. A stat held still on one side of the arithmetic and grown on the
                        -- other is the same bug wearing a character's name.
                        assert(knownStat[stat], id .. " grows unknown or forbidden stat '" .. stat .. "'")
                        assert(type(amount) == "number" and amount > 0 and amount % 1 == 0,
                            id .. " grows '" .. stat .. "' by something that is not a whole positive number")
                        sum = sum + amount
                    end
                    assert(sum > 0, id .. " has an empty personalGrowth -- omit the field instead")
                    assert(sum <= Growth.PERSONAL_BUDGET, string.format(
                        "%s spends %d personal growth a level, over the budget of %d. It is an identity,"
                        .. " not a second class -- see Growth.PERSONAL_BUDGET.",
                        id, sum, Growth.PERSONAL_BUDGET))
                end
            end

            -- REACHED, not merely allowed. The mechanism is worth nothing if no blueprint uses it, and
            -- an unread data field is this project's commonest silent failure -- see the note in
            -- models/trait.lua about a blueprint's own `traits`.
            -- The avatar carries none (2026-11-02: it grows by its class alone); the companions do.
            assert(authored >= 7, "the companions should each carry a personal table")
        end,
    },
    {
        name = "personal growth lands on top of the class table, in the forecast and in the level",
        fn = function()
            -- Rowan is a knight who carries health and defense of her own, so both halves are visible
            -- in one body: the class buys what a knight buys, and she buys a point more of each.
            local rowan = Character.instantiate("character_rowan")
            local personal = Growth.personal(rowan)
            assert(personal and next(personal), "Rowan carries a personal table")

            local class = Growth.defs[Growth.classOf(rowan)]
            local preview = Growth.previewLevel(rowan)
            for stat, amount in pairs(personal) do
                assert(preview[stat] == (class[stat] or 0) + amount,
                    "the forecast adds her own points to her class's, on " .. stat)
            end

            -- ...and the level that actually lands is the forecast, which is previewLevel's whole
            -- contract: a body that grew by less than the sheet promised is the bug this pins.
            local before = rowan.stats.health.max
            local gained = Growth.resolve(rowan, (rowan.level or 1) + 1)
            assert(gained, "she advanced")
            assert(gained.gains.health == preview.health, "the level applies exactly what was forecast")
            assert(rowan.stats.health.max == before + preview.health, "and it is baked into the pool")

            -- A body with no table of its own is untouched: the mechanism must be opt-in, or every
            -- enemy in the bestiary quietly gains points nobody authored.
            local bandit = Character.instantiate("character_bandit")
            assert(Growth.personal(bandit) == nil, "ordinary stock carries none")
            local plain = Growth.previewLevel(bandit)
            local banditClass = Growth.defs[Growth.classOf(bandit)]
            for stat, amount in pairs(plain) do
                assert(amount == banditClass[stat], "and grows exactly its class, on " .. stat)
            end
        end,
    },

    -- ------------------------------------------------------------ the declared class
    {
        name = "classOf takes the declaration, then the innate class, then the neutral default",
        fn = function()
            local knight = Character.instantiate("character_rowan") -- innate class = knight

            -- Undeclared: the blueprint's own class, which is what this body has been growing as all
            -- along. A fresh recruit is never left standing still waiting to be told what it is.
            assert(Growth.classOf(knight) == "knight", "an undeclared body grows as its innate class")

            -- A declaration wins outright, and nothing else is consulted. This is the whole of the
            -- change: growth used to be a reading of what the body had swung, so the ledger below could
            -- move it. It cannot now, and that is the point -- a body's growth is a decision.
            knight.declaredClass = "mage"
            knight.technique = { fighter = 400 }
            assert(Growth.classOf(knight) == "mage", "the declaration beats both the ledger and the innate class")

            -- A declaration naming no real growth table falls through rather than crashing a level-up:
            -- an id can go stale under a rename, and a body that cannot level is worse than one that
            -- levels as the default.
            knight.declaredClass = "no_such_class"
            assert(Growth.classOf(knight) == "knight", "an unknown class falls back to the innate class")
        end,
    },
    {
        name = "a class-less character falls back to the neutral default",
        fn = function()
            local zombie = Character.instantiate("character_zombie") -- no innate class
            assert(zombie.class == nil, "the zombie declares no class")
            -- CREATURE_CLASS, not NEUTRAL_CLASS: the Novice is the player's starting class now, and the
            -- creature fallback stayed fighter so the bestiary did not re-balance (models/growth.lua).
            assert(Growth.classOf(zombie) == Growth.CREATURE_CLASS,
                "no declaration and no innate class falls back to the creature default")
        end,
    },

    -- --------------------------------------------------------------- resolve
    {
        name = "resolve grows a character along the class it is declared in, whatever it has been swinging",
        fn = function()
            local knight = Character.instantiate("character_rowan")
            local baseMagic = knight.stats.magicDamage
            local baseManaMax = knight.stats.mana.max
            local baseHealthMax = knight.stats.health.max

            -- Declared a mage and swinging knight gear the whole way. The climb is a mage's, and the
            -- ledger is deliberately loaded the other way to prove it: growth reads the badge, and the
            -- hands are a different question entirely (they set the class LEVEL -- see
            -- Class.classLevel -- which scales what the gear does rather than how the body grows).
            knight.declaredClass = "mage"
            knight.technique = { knight = 400 }
            local mage = Growth.defs.mage

            local summary = Growth.resolve(knight, 5)
            assert(summary, "leveling up should return a summary")
            assert(knight.level == 5, "level should track the target")
            assert(summary.fromLevel == 1 and summary.toLevel == 5, "summary spans the climb")
            assert(summary.class == "mage", "it grew as a mage, because that is what it was declared as")
            assert(summary.levels == 4, "the summary counts the levels it credited")

            -- 4 level-ups (1->5) of mage growth, baked onto the base stats -- PLUS the points Rowan
            -- carries wherever she stands (Growth.personal). The case has to read through both now, or
            -- it is asserting the bare mage table against a body that is not only a mage.
            local own = Growth.personal(knight) or {}
            local function per(stat) return (mage[stat] or 0) + (own[stat] or 0) end

            assert(knight.stats.magicDamage == baseMagic + 4 * per("magicDamage"), "magic grew 4x")
            assert(knight.stats.mana.max == baseManaMax + 4 * per("mana"), "mana pool grew 4x")
            assert(knight.stats.health.max == baseHealthMax + 4 * per("health"), "health pool grew 4x")
            assert(summary.gains.magicDamage == 4 * per("magicDamage"), "the summary totals the gains")
        end,
    },
    {
        name = "resolve is idempotent and never runs backward",
        fn = function()
            local knight = Character.instantiate("character_rowan")
            knight.technique = { fighter = 5 }
            Growth.resolve(knight, 4)
            local magic = knight.stats.magicDamage
            local healthMax = knight.stats.health.max

            assert(Growth.resolve(knight, 4) == nil, "resolving to the same level is a no-op")
            assert(Growth.resolve(knight, 2) == nil, "resolving to a lower level is a no-op")
            assert(knight.stats.magicDamage == magic and knight.stats.health.max == healthMax,
                "a no-op resolve must not touch stats")
        end,
    },
    {
        name = "a multi-level jump applies the class table once per level, and checkpoints once",
        fn = function()
            local knight = Character.instantiate("character_rowan")
            knight.declaredClass = "fighter"
            knight.technique = { fighter = 3, mage = 1 }
            local fighter = Growth.defs.fighter
            local baseHealth = knight.stats.health.max

            local summary = Growth.resolve(knight, 3)
            assert(summary.class == "fighter", "the declared class heads the summary")
            assert(summary.levels == 2, "the summary counts the levels it credited")
            local own = Growth.personal(knight) or {}
            assert(knight.stats.health.max == baseHealth + 2 * (fighter.health + (own.health or 0)),
                "two levels are two whole applications of one table, not one batched application")

            -- The checkpoint is caught up ONCE rather than per level, and it is expressed as a snapshot
            -- rather than a wipe: the ledger is also the wallet and the class level, so clearing it
            -- would pay for a level by deleting money and progression.
            assert(knight.technique.fighter == 3, "the ledger itself is untouched")
            assert(knight.techniqueAtLevel.fighter == 3 and knight.techniqueAtLevel.mage == 1,
                "the checkpoint caught up to it, so the next level reads from zero again")
            assert(Character.techniqueSinceLevel(knight, "fighter") == 0,
                "nothing is outstanding right after a level")
        end,
    },
    {
        -- The character sheet forecasts the coming level on every frame it is open, so this is the one
        -- reading in the module that must be BOTH exact and free. Exact because a forecast that missed
        -- would look like a bug in the level-up rather than in the forecast; free because a preview that
        -- banked its remainder would advance a character by being looked at.
        name = "previewLevel is exactly the level that lands, and costs nothing to ask",
        fn = function()
            local char = Character.instantiate("character_rowan")
            char.technique = { fighter = 3, mage = 1 }

            local forecast = Growth.previewLevel(char)
            assert(next(forecast), "a 75/25 split must forecast something")

            -- Asking must not answer differently the second time, and must not move the character.
            local before = { level = char.level, health = char.stats.health.max,
                damage = char.stats.damage, carry = char.growthCarry }
            for _ = 1, 5 do Growth.previewLevel(char) end
            assert(char.level == before.level and char.stats.health.max == before.health
                and char.stats.damage == before.damage and char.growthCarry == before.carry,
                "six forecasts left the character exactly where it was")
            for stat, amount in pairs(Growth.previewLevel(char)) do
                assert(forecast[stat] == amount, "and the forecast itself is stable: " .. stat)
            end

            -- Now let it land. Every point promised arrives, and nothing arrives that was not promised.
            local summary = Growth.resolve(char, char.level + 1)
            for stat, amount in pairs(summary.gains) do
                assert(forecast[stat] == amount, string.format(
                    "%s landed %s, forecast said %s", stat, amount, tostring(forecast[stat])))
            end
            for stat, amount in pairs(forecast) do
                assert(summary.gains[stat] == amount, stat .. " was promised and did not land")
            end

            -- The CARRY is what makes this worth pinning: a stat earning half a point a level arrives
            -- every OTHER level, so the very next forecast is allowed to differ from the one just spent.
            -- What it may never do is disagree with the level that follows it.
            local next2 = Growth.previewLevel(char)
            local landed = Growth.resolve(char, char.level + 1)
            for stat, amount in pairs(landed.gains) do
                assert(next2[stat] == amount, "the second level was forecast too: " .. stat)
            end

            -- Cast nothing, and a level still arrives on prestige -- Growth.shares falls back to the
            -- innate class, so the forecast is of that table rather than of nothing at all.
            local idle = Character.instantiate("character_rowan")
            assert(next(Growth.previewLevel(idle)) ~= nil,
                "an untouched character still forecasts the level prestige will hand it")
        end,
    },
    {
        -- The ladder the class level is read off (Class.classLevel), asserted from the growth
        -- side because this is where the two systems meet: the badge decides how a body GROWS, the
        -- ladder decides what its gear DOES, and they are read off different fields on purpose.
        name = "the class level climbs the technique ladder and never runs backward",
        fn = function()
            local Class = require("models.class")
            local char = Character.instantiate("character_rowan")

            assert(Class.classLevel(char, "knight") == 0, "a body with no technique holds no level")

            -- One short of the first rung is still nought: the rungs are the whole of the ladder, and a
            -- level that arrived early would make the anchor below meaningless.
            char.technique = { knight = Class.classLevelCost(1) - 1 }
            assert(Class.classLevel(char, "knight") == 0, "one short of a rung has not reached it")
            char.technique.knight = Class.classLevelCost(1)
            assert(Class.classLevel(char, "knight") == 1, "the rung is reached exactly at its cost")

            -- The cap holds against any amount, so a body that kept swinging past mastery does not
            -- climb off the end of a ladder Combat.classScaled multiplies against.
            char.technique.knight = 10 ^ 6
            assert(Class.classLevel(char, "knight") == Class.CLASS_LEVEL_CAP,
                "the ladder stops at its cap")

            -- Forging must never cost progression. The Forge bills `techniqueSpent`, which is a
            -- separate table for exactly this reason -- billing the career figure would make paying for
            -- gear un-grow the body that paid.
            char.techniqueSpent = { knight = 10 ^ 6 }
            assert(Class.classLevel(char, "knight") == Class.CLASS_LEVEL_CAP,
                "spending the whole bank leaves the class level where it was")
        end,
    },
    {
        -- THE ANCHOR, and the one number in the ladder that is not arbitrary: mastering one class is
        -- a committed descent AND A BIT. Re-tune either constant without re-reading this and the
        -- ladder silently stops meaning anything.
        --
        -- IT USED TO ASK FOR EXACTLY ONE DESCENT, and the reason it asks for more is that a floor in
        -- this mode can be walked again. The rift is a PLACE: its ground is dealt from the save's own
        -- seed and the depth, its boards are kept whole on the player, its monsters re-arm
        -- (Descent.rearmFloor), and a company re-enters at the deepest floor it has mapped. Price
        -- mastery at one descent's banking and it is not fifteen floors of commitment -- it is
        -- fifteen laps of floor three, and the anchor would be satisfied by a company that never
        -- went deeper. So the bound below is a BAND, and the lower half of it is the load-bearing
        -- one: a cleared rift must not be enough on its own.
        name = "mastering one class costs more than one committed descent, and less than two",
        fn = function()
            local Class = require("models.class")
            local Descent = require("models.descent")

            -- MEASURED AT BOTH ENDS, and against what a fight actually pays rather than against the
            -- anti-grind ceiling. TECHNIQUE_PER_BATTLE is the cap a milked fight cannot exceed; an
            -- honestly played skirmish banks 3.58 into ONE BODY's best house, an elite 5.64, a
            -- lieutenant's stair 4.82 and a general's 7.00 -- measured through models/autobattle,
            -- every kind of fight a floor fields rather than the road pool alone, and at the +1 level
            -- gap the descent actually settles at (the award is scaled past that -- see
            -- Combat.scaledAward). A floor deals its ordinary fight on the walk and SEATS the elite
            -- and the end, so its ten blend to 3.97. Reading the ceiling here would overstate a
            -- committed run sevenfold and call any ladder reachable.
            --
            -- AND IT IS A BODY OF FOUR, which is the correction that moved this number. It read 12,
            -- off a measurement that fought all forty blueprints with `Player.new()`'s roster -- and
            -- that roster is one body (data/player.lua's startingRoster), which takes every action
            -- its side has. Four walk the rift (Player.MAX_FIELD): the party banks MORE per fight
            -- (17.7 against 12.5) over a third of the turns (19.6 against 60.1), and each body gets a
            -- quarter of it. A solo reading prices the ladder at three times what a company pays.
            local PER_FIGHT = 3.97

            -- TWO FLOOR COSTS, because the ladder is deliberately priced between them. A floor's
            -- fights are dealt by WALKING (Descent.PROWL_STEPS), so what a floor costs depends on the
            -- route: a greedy nearest-unvisited tour of every content cell measures 6.9 fights on
            -- floor one rising to 8.6 at the Crown, and a real route -- re-trodden for a locked cache,
            -- walked back to the stair, crossed again for a deeper one -- runs nearer ten.
            --
            -- (2026-10-24) RE-MEASURED when the rift began resetting to floor one every run:
            -- `. floor-fights` reads the same greedy tour at 4.13 a floor where the ten below was a
            -- 7.3-fight tour, so the worked route scales the same way, to 5.7.
            local TOURED, WORKED = 4.13, 5.7
            local mastery = Class.classLevelCost(Class.CLASS_LEVEL_CAP)

            local worked = PER_FIGHT * WORKED * Descent.FLOORS

            -- NOT BOUGHT BY ONE TRIP, however hard it is worked. This is the half that prices the
            -- repeatable floor: if a single cleared rift banked a whole ladder, so would a single
            -- floor walked fifteen times, and the cheapest floor is the one everyone would walk.
            assert(mastery > worked, string.format(
                "a worked descent must leave mastery short, or the ladder is farmable on one floor: "
                .. "%d against the %d a worked run banks", mastery, math.floor(worked)))
            -- ...AND NOT A SECOND RIFT EITHER. The band's far side, because "more than a descent" is
            -- satisfied by any number at all and the failure on this side is a grind wall rather than
            -- a cheap ladder. A trip is not a run here -- you surface to the Ward and go again -- so
            -- the cost of a class is allowed to span trips, and is not allowed to span many.
            assert(mastery <= 2 * worked, string.format(
                "mastery must not cost two whole rifts: %d against the %d a worked run banks",
                mastery, worked))

            -- FRONT-LOADED, BUT NOT THE TRIANGLE (models/class.lua's note, 2026-11-23). The ladder was
            -- flat until the class-level equip gate made a body's level decide what it can wear; it is
            -- cheap at the front now, so a diving body keeps pace with its finds. What this holds is the
            -- shape's two guard rails. The FIRST rung must still cost real play -- the old triangle's cost
            -- a fifth of a rung, 1.9 fights, and opened 42 rows a third of the way through floor one --
            -- and every rung must cost more than the one before, so the top stays a climb.
            local first = Class.classLevelCost(1)
            local last = mastery - Class.classLevelCost(Class.CLASS_LEVEL_CAP - 1)
            assert(last > first, "the top rung costs more than the first")
            for n = 2, Class.CLASS_LEVEL_CAP do
                local rung = Class.classLevelCost(n) - Class.classLevelCost(n - 1)
                local prev = Class.classLevelCost(n - 1) - Class.classLevelCost(math.max(0, n - 2))
                assert(rung >= prev, string.format("rung %d costs %d, less than the %d before it", n, rung, prev))
            end
            local firstFights = first / PER_FIGHT
            assert(firstFights >= 3, string.format(
                "the first rung must not open inside floor one's opening fights: %d buys %.1f fights",
                first, firstFights))
            -- ...AND THE AVERAGE RUNG IS STILL READ IN FLOORS, which is what keeps the stretch honest:
            -- the surcharge for a repeatable floor is a fraction of a floor per rung, not a free hand.
            local floors = (mastery / Class.CLASS_LEVEL_CAP) / (PER_FIGHT * WORKED)
            assert(floors > 1 and floors <= 1.5, string.format(
                "an average rung is a floor and a bit: %.1f buys %.2f floors of committed play",
                mastery / Class.CLASS_LEVEL_CAP, floors))
        end,
    },

    -- ---------------------------------------------------- the ledger (recordTechnique)
    {
        name = "recordTechnique banks under a key, ignoring a nil key and a non-positive amount",
        fn = function()
            local knight = Character.instantiate("character_rowan")
            Character.recordTechnique(knight, "fighter", 2)
            Character.recordTechnique(knight, "fighter", 2)
            Character.recordTechnique(knight, "mage", 2)
            Character.recordTechnique(knight, nil, 2) -- the unarmed fallback has no class
            Character.recordTechnique(knight, "rogue", 0)
            assert(knight.technique.fighter == 4, "fighter banked twice")
            assert(knight.technique.mage == 2, "mage banked once")
            assert(knight.technique.rogue == nil, "a zero award writes no key")
        end,
    },
    {
        name = "earned, spendable and since-level are three readings of the one ledger",
        fn = function()
            local char = Character.instantiate("character_rowan")
            Character.recordTechnique(char, "knight", 40)

            assert(Character.techniqueAvailable(char, "knight") == 40, "all of it is spendable at first")
            assert(Character.techniqueSinceLevel(char, "knight") == 40, "and all of it is unspent growth")

            -- Spending is what the merge had to make safe: it must move the wallet and NOTHING else.
            char.techniqueSpent = { knight = 30 }
            assert(char.technique.knight == 40, "earned is untouched by spending")
            assert(Character.techniqueAvailable(char, "knight") == 10, "the wallet fell")
            assert(Character.techniqueSinceLevel(char, "knight") == 40,
                "and the growth reading did not -- forging must never cost a level")

            -- The checkpoint moves the growth reading and nothing else.
            char.techniqueAtLevel = { knight = 25 }
            assert(Character.techniqueSinceLevel(char, "knight") == 15, "measured above the checkpoint")
            assert(Character.techniqueAvailable(char, "knight") == 10, "the wallet is unaffected by it")
        end,
    },
    {
        name = "a party member's weapon strike banks the class it stands in; an enemy's does not",
        fn = function()
            local c = Combat.new(arena(6, 6), { unit("character_rowan", 2, 2) }, { unit("character_bandit", 3, 2) })
            local knight, bandit = c.units[1], c.units[2]

            -- Deliberately an OFF-CLASS weapon: a knight swinging a Colosseum hammer. The hands and the
            -- badge disagree, and the badge takes the whole award (Class.techniqueFor). With a
            -- knight-class weapon in a knight's hands the two agree and the test would pass by
            -- coincidence.
            local hammer = Item.instantiate("weapon_iron_hammer")
            Character.addItem(knight.char, hammer)
            assert(hammer.class == "fighter", "the hammer is a fighter weapon")
            assert(knight.char.class == "knight", "carried by a knight -- the two must differ")

            openTurn(c, knight)
            local ok = Combat.useItem(c, knight, hammer, bandit.x, bandit.y)
            assert(ok, "the strike should resolve")
            assert(knight.char.technique and knight.char.technique.knight == Class.TECHNIQUE_PER_ACTION,
                "the class the body is STANDING in takes the whole award, off gear that is not its own")
            assert(not knight.char.technique.fighter,
                "and the weapon's house learns nothing: a body cannot climb a class it is not in")

            -- The bandit striking back (AI-controlled) must not accrue anything on its transient char.
            local bWeapon = Combat.defaultWeapon(bandit.char)
            if bWeapon and bWeapon.activeAbility then
                openTurn(c, bandit)
                Combat.useItem(c, bandit, bWeapon, knight.x, knight.y)
            end
            assert(not (bandit.char.technique and next(bandit.char.technique)),
                "an enemy's cast banks nothing")
        end,
    },

    -- --------------------------------------------------- banking in battle (one award, one floater)
    {
        name = "every house banks technique, capped per battle, and one action arms one floater",
        fn = function()
            local Class = require("models.class")
            local c = Combat.new(arena(6, 6), { unit("character_rowan", 2, 2) }, { unit("character_bandit", 3, 2) })
            local knight, bandit = c.units[1], c.units[2]

            -- A hand-rolled probe rather than a shelf item: this test is about the BANKING rule, and
            -- picking a real ninja blade would couple it to whatever the shelf happens to stock. Any
            -- real class id will do -- the probe carries it in `class`, which is the only taxonomy
            -- field an item has since the fold (docs/class-fold.md).
            --
            -- THREE HOUSES, PICKED OFF A SORTED LIST AND ALL DIFFERENT: the one this body stands in,
            -- one it does not, and a third for the per-key cap at the bottom. It took `next(Class.defs)`
            -- and then NAMED the other two ("fighter", "priest"), which held only for as long as the
            -- hash handed its keys back in an order where those three differed -- `pairs` promises none,
            -- and the order moves when an unrelated module interns its strings earlier in the run. When
            -- the first key came back as the house the last assert names, that assert read a ledger
            -- capped two lines above and the case failed for a rule it was not testing.
            local ids = {}
            for id in pairs(Class.defs) do ids[#ids + 1] = id end
            table.sort(ids)
            local classId, offHouse, thirdHouse = ids[1], ids[2], ids[3]
            assert(classId and offHouse and thirdHouse, "there are at least three classes")
            local probe = { class = classId }

            -- Stood in the house the probe belongs to, so nothing is split off and the award is whole:
            -- the committed case, which is the one Class.CLASS_LEVEL_STEP is anchored on.
            knight.char.declaredClass = classId

            local first = Combat.awardTechnique(c, knight, probe)
            assert(first == Class.TECHNIQUE_PER_ACTION, "one action banks one action's worth")
            assert(knight.char.technique[classId] == first, "onto the caster's own ledger")
            assert(c.techniqueEarned[classId] == first, "and onto the fight's ledger")
            assert(c.techniqueCrossing == nil,
                "an ordinary action arms nothing: two technique is a fraction of a rung")
            assert(#c.techniqueByActor[1].houses == 1,
                "a body swinging its own house splits nothing off, so it banks under one house")

            -- An OFF-HOUSE cast -- gear of a class this body is not standing in -- still banks one action's worth, all of it under the class it IS standing in
            -- (Class.techniqueFor). The hands' house learns nothing.
            assert(Class.techniqueFor(classId, offHouse) == classId, "the probe pair is genuinely off-house")
            assert(Combat.awardTechnique(c, knight, { class = offHouse })
                == Class.TECHNIQUE_PER_ACTION, "an off-house cast still banks one action's worth")
            assert(not knight.char.technique[offHouse], "the hands' house takes nothing")
            assert(knight.char.technique[classId] == first + Class.TECHNIQUE_PER_ACTION,
                "the class this body is standing in takes it all, whatever it is holding")
            assert(#c.techniqueByActor[1].houses == 1, "so the body's ledger row still names one house")
            assert(c.techniqueCrossing == nil, "and an ordinary action crosses nothing on its own")

            -- Run one key's battle ledger to the cap: banking stops while play carries on. The cap now
            -- bounds the level-up reading too, since they are one number.
            local guard = 0
            while (c.techniqueEarned[classId] or 0) < Class.TECHNIQUE_PER_BATTLE and guard < 1000 do
                Combat.awardTechnique(c, knight, probe)
                guard = guard + 1
            end
            assert(c.techniqueEarned[classId] == Class.TECHNIQUE_PER_BATTLE, "the ledger stops at the cap")
            assert(Combat.awardTechnique(c, knight, probe) == 0, "and further casts bank nothing")
            assert(c.techniqueCrossing == nil, "a capped-out cast arms nothing rather than a zero")
            assert(knight.char.technique[classId] == Class.TECHNIQUE_PER_BATTLE,
                "the ledger never exceeds what the fight was allowed to pay")

            -- The cap is PER KEY, so a capped class does not stop a different house banking. A THIRD
            -- id, stood in, so this is asking about a house neither of the two above has touched.
            knight.char.declaredClass = thirdHouse
            assert(Combat.awardTechnique(c, knight, { class = thirdHouse }) > 0,
                "another house still banks after the first has capped")

            -- A class-less, discipline-less item (a natural weapon) banks nothing and floats nothing.
            assert(Combat.awardTechnique(c, knight, { name = "claws" }) == 0, "an untagged item is not a house")
            assert(c.techniqueCrossing == nil, "and arms nothing")

            -- ...and an enemy is never on the ladder at all, through the real useItem path.
            local hammer = Item.instantiate("weapon_iron_hammer")
            Character.addItem(bandit.char, hammer)
            openTurn(c, bandit)
            Combat.useItem(c, bandit, hammer, knight.x, knight.y)
            assert(not (bandit.char.technique and next(bandit.char.technique)), "an enemy banks no technique")
        end,
    },
    {
        -- The same ledger, split by whose hand banked it: what the victory panel groups its rows under
        -- (ui/panels/battle_summary.lua). Technique accrues per BODY and the Forge bills one body for
        -- it, so a bare "+6 Rogue" on the summary named a number nobody owned.
        name = "the fight's technique ledger records which body banked each house",
        fn = function()
            local c = Combat.new(arena(8, 8),
                { unit("character_rowan", 2, 2), unit("character_saber", 2, 4) },
                { unit("character_bandit", 5, 2) })
            local rowan, saber = c.units[1], c.units[2]

            -- Declared rather than left to the blueprints, because the award reads the class a body is
            -- STANDING in (Class.techniqueFor) and this case is about the ledger's shape, not about
            -- what two character files happen to say.
            rowan.char.declaredClass, saber.char.declaredClass = "knight", "rogue"

            Combat.awardTechnique(c, rowan, { class = "knight" })
            Combat.awardTechnique(c, saber, { class = "rogue" })
            Combat.awardTechnique(c, rowan, { class = "fighter" })
            Combat.awardTechnique(c, rowan, { class = "knight" })

            local ledger = c.techniqueByActor
            assert(#ledger == 2, "two party bodies banked, so two blocks")
            assert(ledger[1].char == rowan.char and ledger[1].name == rowan.char.name,
                "in the order they first banked, each carrying the name the panel prints")

            local knight
            for _, house in ipairs(ledger[1].houses) do
                if house.key == "knight" then knight = house end
            end
            assert(#ledger[1].houses == 1, "a body's houses are one row each, not one per cast")

            -- All three of Rowan's casts, the fighter one included, land on the class she stands in.
            assert(knight.amount == 3 * Class.TECHNIQUE_PER_ACTION,
                "the declared house totals every cast, its own gear and the off-house piece alike")
            assert(#ledger[2].houses == 1 and ledger[2].houses[1].key == "rogue",
                "the second body carries only what it earned")

            -- The flat ledger the per-battle cap is measured against still totals across the field.
            assert(c.techniqueEarned.knight == knight.amount, "the two readings agree on a house")
        end,
    },
    {
        -- THE ONLY THING THE BOARD IS ALLOWED TO SAY about technique (models/combat.lua's
        -- `techniqueCrossing`, floated by states/battle.lua). An ordinary action banks and stays
        -- silent; a rung crossing is the event. Both directions are pinned here, because the whole
        -- point of the change is what does NOT happen fifteen times a fight.
        name = "banking arms the board only on a rung crossing, and only the declared class climbs",
        fn = function()
            local per = Class.TECHNIQUE_PER_ACTION
            local c = Combat.new(arena(8, 8), { unit("character_rowan", 2, 2) },
                { unit("character_bandit", 5, 2) })
            local rowan = c.units[1]
            -- Stood in a CROSSING and swinging one of its parents' gear -- the case most tempting to
            -- carve out, and deliberately not carved out (Class.techniqueFor).
            rowan.char.declaredClass = "ninja"

            -- One short of the ladder's first rung in the house she STANDS in, so the very next
            -- action steps it.
            rowan.char.technique = { ninja = Class.classLevelCost(1) - per }

            Combat.awardTechnique(c, rowan, { class = "rogue" })
            local crossing = c.techniqueCrossing
            assert(crossing and crossing.unit == rowan, "the crossing arms on the body that earned it")
            assert(#crossing.rungs == 1, "one rung crossed, one line")
            assert(crossing.rungs[1].key == "ninja" and crossing.rungs[1].level == 1,
                "naming the house and the rung reached -- which is what the floater prints")
            assert(Class.classLevel(rowan.char, "ninja") == 1, "and the ladder agrees it was reached")
            assert(not rowan.char.technique.rogue, "a parent's gear teaches the class she stands in")

            -- The same step is stamped on the body's ledger row, so a crossing earned by the KILLING
            -- BLOW -- which the board can no longer float, the summary owning the frame by then -- is
            -- still named, on the summary panel's house row (ui/panels/battle_summary.lua).
            assert(c.techniqueByActor[1].rungs[1].level == 1, "the crossing rides the body's own row")

            -- Banking on past a crossed rung: silent again. This is the ordinary case and the one the
            -- old per-action floater spoke over.
            Combat.awardTechnique(c, rowan, { class = "rogue" })
            assert(c.techniqueCrossing == nil, "banking past a crossing says nothing again")

            -- And the drop case: a rogue swinging a Ninja piece learns rogue, so a found piece of a class
            -- the company has not unlocked cannot climb it.
            assert(Class.techniqueFor("rogue", "ninja") == "rogue", "a root does not learn its crossing")
            assert(Class.techniqueFor("thief", "rogue") == "thief", "a subclass does not climb its root")
            assert(Class.techniqueFor("knight", nil) == nil, "an untagged item teaches nothing")
        end,
    },
    {
        -- The property the earned/spent split exists for, end to end: paying a real Forge bill must not
        -- move the career title or what the next level-up will apply.
        name = "forging spends the wallet without touching the declared class or the class level",
        fn = function()
            local Class = require("models.class")
            local char = Character.instantiate("character_rowan")
            char.declaredClass = "mage"
            Character.recordTechnique(char, "mage", Class.classLevelCost(3))
            Character.recordTechnique(char, "knight", 20)
            local player = { roster = { char } }

            local beforeLevel = Class.classLevel(char, "mage")
            assert(beforeLevel == 3, "the ladder put this body at mage 3")

            local billed = Class.spendTechnique(player, "mage", Class.classLevelCost(3))
            assert(billed == char, "the bill came off the only holder")
            assert(Class.technique(player, "mage") == 0, "the wallet fell by what was billed")

            -- The two things a forge must never charge: what a body IS, and how far it has got.
            assert(Growth.classOf(char) == "mage", "the declared class did not move")
            assert(Class.classLevel(char, "mage") == beforeLevel,
                "spending the whole bank left the class level exactly where it was")
        end,
    },
    {
        name = "a boss is authored at its reference level and scales DOWN toward the shallows",
        fn = function()
            -- The descent deals its seven circles in a fresh order every run, so the same general has
            -- to be a fair fight on floor 1 and on floor 7. The per-level blend cannot express that:
            -- measured, the seven moved 240 -> 288 health across twelve levels while a party member
            -- moved 70 -> 142. On floor 1 that is not a hard fight, it is an impossible one, because
            -- mitigation is subtractive and a level-1 company cannot put damage through the armour.
            local Growth = require("models.growth")
            local Character = require("models.character")

            -- Opted into by blueprint, through `referenceLevel`. NOT off `boss`, which means "immune
            -- to execute and to Charm" and sits on thirty-nine bodies including every companion --
            -- keying the curve to it rescaled half the bestiary and broke balance_spec's threat and
            -- time-to-kill bands on bodies that were never set-pieces.
            local id
            for defId, def in pairs(Character.defs) do
                if def.referenceLevel then id = id or defId end
            end
            assert(id, "at least one body declares the level it was authored at")
            assert(Character.defs[id].referenceLevel == Growth.BOSS_REFERENCE_LEVEL,
                "and it is the level the curve is written against")

            local top = Growth.spawn(id, Growth.BOSS_REFERENCE_LEVEL, Growth.BOSS_REFERENCE_LEVEL)
            local shallow = Growth.spawn(id, 1, 1)

            -- THE AUTHORED NUMBERS ARE THE NUMBERS AT THE REFERENCE LEVEL. This is what keeps the
            -- campaign's own capstone fights -- and the deepest floor of a descent -- untouched.
            local plain = Character.instantiate(id)
            local grown = Character.instantiate(id)
            Growth.resolve(grown, Growth.BOSS_REFERENCE_LEVEL)
            -- ...times Growth.ENEMY_HEALTH_SCALE, which every spawned body carries on top of its blend.
            assert(top.stats.health.max
                == math.floor(grown.stats.health.max * Growth.enemyHealthScale(Character.defs[id]) + 0.5),
                "a boss at its reference level must be exactly what the blend made it (times the enemy health scale)")
            assert(plain, "and the blueprint still instantiates unscaled")

            assert(shallow.stats.health.max < top.stats.health.max,
                "a shallow boss is smaller than the same boss at depth")

            -- TWO SHARES, and this is the half that took a measurement to find. Cutting a 20-damage
            -- blow by the same 60% as the health does not remove 60% of it -- the coat subtracts
            -- first, so what is left is a scratch. Measured at one share, every boss needed SEVENTY
            -- hits to drop a party member on floor 1. Durability scales; the blow barely can.
            assert(Growth.bossHitShare(1) > Growth.bossShare(1),
                "a shallow boss keeps more of its swing than of its health")
            assert(Growth.bossShare(Growth.BOSS_REFERENCE_LEVEL) == 1
                and Growth.bossHitShare(Growth.BOSS_REFERENCE_LEVEL) == 1,
                "and neither share touches the level the numbers were written for")

            -- Nothing that is not a boss is touched by the boss curve -- only the enemy health scale
            -- every spawned body carries.
            local ordinary = Character.instantiate("character_bandit")
            Growth.resolve(ordinary, 1)
            local spawned = Growth.spawn("character_bandit", 1, 1)
            assert(spawned.stats.health.max
                == math.floor(ordinary.stats.health.max * Growth.enemyHealthScale(Character.defs["character_bandit"]) + 0.5),
                "an ordinary body is spawned exactly as the blend leaves it (times the enemy health scale)")
        end,
    },
    {
        -- THE CASE MASTERY_REACH'S OWN HEADER CLAIMED EXISTED AND DID NOT. It said this was asserted
        -- against Descent.dangerLevel at Descent.FLOORS "so re-cutting the stack reddens a spec
        -- instead of quietly re-scaling every enemy in the game"; `grep -rn MASTERY_REACH tests/`
        -- returned nothing, and the number was right by hand and by luck. Every enemy's class-mastery
        -- stamp is spread over this ceiling, so a stack re-cut without it lands the stamp near zero
        -- across the whole rift -- which is the failure stampClassLevel already shipped once.
        name = "the mastery ceiling is the bottom of the stack",
        fn = function()
            local Descent = require("models.descent")
            local bottom = Descent.dangerLevel({ floor = Descent.FLOORS })
            assert(Growth.MASTERY_REACH == bottom, string.format(
                "MASTERY_REACH is %d against a bottom floor of %d -- the class-mastery stamp is "
                .. "spread over the wrong span", Growth.MASTERY_REACH, bottom))
            assert(bottom == Growth.LEVEL_CAP, string.format(
                "the ladder ends at %d and the cap is %d -- one of them is describing a level "
                .. "nothing in the game ever stands on", bottom, Growth.LEVEL_CAP))
        end,
    },
})
