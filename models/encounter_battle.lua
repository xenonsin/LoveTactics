-- EncounterBattle: the two decisions a fight makes that nothing else may make a second time --
-- WHO you fight, and WHAT the win is worth.
--
-- Both used to live inside states/battle.lua, which was fine while the battle state was the only way
-- to resolve an encounter. It is not any more: a fight the company has outgrown can be walked off
-- without the board ever loading (models/autobattle.lua, states/game.lua), and that path has to
-- produce THE SAME fight and THE SAME payout, or the walk-off is a second implementation of the
-- economy quietly drifting away from the first. So the shared halves moved down here and the battle
-- state calls them.
--
-- What deliberately did NOT move is the battle state's unit assembly. Six launchers reach
-- battle.enter -- a campaign fight, the prologue, the menu's mock, a draft, a PvP duel, the duel
-- debugger -- and its forks over tutorial control overrides, live opponent instances and the
-- deployment phase belong to the state that owns those cases. EncounterBattle.build composes the
-- CAMPAIGN shape only, off the same spec, for callers with no board.
--
-- Pure (no love.graphics, no panel), so it loads under the headless tests.

local Arena = require("models.arena")
local Combat = require("models.combat")
local Growth = require("models.growth")
local Item = require("models.item")
local Spoils = require("models.spoils")
local EncounterModel = require("models.encounter")

local EncounterBattle = {}

-- ---------------------------------------------------------------------------
-- Who you fight
-- ---------------------------------------------------------------------------

-- The arena spec: composition, escorted allies, win condition and board, resolved from whichever
-- authority owns this fight. An objective reads the quest's `map.objective`; everything else reads the
-- encounter blueprint. Lifted verbatim from states/battle.lua's specFor.
function EncounterBattle.spec(opts, partyIds, seed)
    local spec = { biome = opts.biome, party = partyIds, seed = seed }
    -- WHAT THE MAP HANDS THE BOARD: the biome, above, and nothing else. `grid`, `at`, `from` and
    -- `foeFrom` used to ride here too -- the grid and the contact tile were what Arena.build cut its 8x8
    -- window out of, and the other two decided which edge of that window was yours. The board is built
    -- for the fight again rather than inherited from the country (models/arena.lua's header), so all
    -- four have nothing left to answer and every caller passes the same shape of spec, board or no.
    -- A marching formation, as a list of {col,row} slots parallel to partyIds, so Arena.build's bindUnits
    -- seats each member on their chosen tile. DRAFT MODE only: it keeps a 4x2 grid in its shop UI
    -- (models/draft_run.lua) and hands it over pre-resolved, because its un-merged duplicate ids would
    -- collide in an id-keyed map. The campaign brings none -- it chooses placement per battle in the
    -- deployment phase (docs/deployment.md) -- and neither does a scripted fight, which keeps its
    -- authored spawns.
    if opts.formationSlots then
        spec.formation = opts.formationSlots
        spec.formationCols = opts.formationCols
        spec.formationRows = opts.formationRows
    end
    -- A quest may name the exact board to fight on instead of rolling one (the prologue's tutorial,
    -- whose lesson is authored against specific tiles). Nil everywhere else, so ordinary fights keep
    -- their random pick. See Arena.pickLayout.
    spec.layout = opts.quest and opts.quest.map and opts.quest.map.layout
    -- WHICH DOOR THE COMPANY CAME IN THROUGH, so the deployment phase offers that side of the room
    -- rather than the board's default south edge (models/arena.lua's defaultZoneBlock). A fight in a
    -- chamber is entered from a doorway, and where you came in is where you are standing.
    spec.entry = opts.entry

    -- (`spec.room` stood here and is gone. A fight found in a chamber was briefly fought on a board cut
    -- to that chamber -- nine or twelve tiles a side instead of eight -- and ui/battle_map.lua is laid
    -- out around Arena.COLS/ROWS, so the party's spawn rows went off the side of the screen. The board
    -- stays 8x8. The fight still READS as happening in the room, because the map draws a floor at the
    -- board's own tile size and the camera holds the chamber; what it does not do is change the board's
    -- contract with the battle UI.)
    local enc = opts.encounter or {}
    if enc.kind == "objective" then
        -- `opts.objective` is the spec the LAUNCHER resolved, and it wins outright. A day's ground can
        -- carry several pieces of work, each with its own end (models/quest.lua's Quest.trip), so
        -- "the quest's objective" stopped being a single thing the fight could look up for itself --
        -- states/game.lua knows which tile was stepped on and hands over that one's spec. The old
        -- lookup stays underneath it for every caller that still has exactly one.
        local obj = opts.objective or (opts.quest and opts.quest.map and opts.quest.map.objective) or {}
        spec.layout = obj.layout or spec.layout -- a boss may name its own board; else keep quest.map.layout
        spec.composition = obj.composition
        spec.allies = obj.allies -- AI-run escorts fighting on the party's side
        spec.objective = obj.win -- { type, target, protect } win condition; nil -> killAll
        spec.scatter = obj.scatter -- ground the fight lays on its own board (Arena.build's bodyGround)
    else
        local def = enc.id and EncounterModel.get(enc.id)
        spec.composition = def and def.composition
        spec.allies = def and def.allies
        spec.objective = def and def.objective
        -- ...and the ground the fight lays on its own board, as an objective's may: the Meditation Hall's
        -- shrine stones (data/encounters/encounter_wrath_the_meditation_hall.lua).
        spec.scatter = def and def.scatter
        -- A CAST THE CELL ALREADY KNOWS wins over the blueprint's. Plain id lists only -- everything
        -- that can put one here rides in a save, so a function could never have been stored.
        --
        -- One caller today: the fight standing over a dropped pack (models/descent.lua's
        -- Descent.packGuard), whose company is drawn ONCE, when the party falls, and kept. The
        -- blueprint underneath it carries the name and the fiction and deliberately no composition,
        -- because a blueprint's would be re-rolled on every re-entry and this fight has to be the same
        -- fight the second time you walk up to it.
        if enc.composition then spec.composition = enc.composition end
        -- THE DRESSING THE MAP STAMPED (models/dressing.lua): affixes, a rolled objective kind, a
        -- condition. Handed to the board as data; Arena.build makes each real. Never over an authored
        -- objective -- Dressing.eligible refuses to stamp one, and this refuses to read one.
        --
        -- NEVER IN THE PROLOGUE (the author, 2026-10-25). Act 0 has no run, so the map stamps nothing there
        -- today -- but that is a fact about where the stamp is called from, not a rule, so it is said here
        -- too: a fight that banks no class credit (`classCredit = false`, the prologue's lessons) is never
        -- dressed, whatever its encounter carries.
        local dressing = enc.dressing
        if dressing and not (def and def.objective) and opts.classCredit ~= false then
            spec.rolledObjective = dressing.objective
            spec.affixes = dressing.affixes
            spec.condition = dressing.condition
        end
    end
    -- A rift quest's burdens on the far side (models/rift_quest.lua, Delve.battleOpts), or Act 0's ease
    -- (states/prologue.lua's prologue.ease): carried to the board and stamped on the enemy units by
    -- Combat.new. OUTSIDE the objective fork on purpose: it sat inside the else until 2026-12-30, so a
    -- guardian -- an objective -- never took the guardian-health burden Delve.battleOpts stacks for it.
    spec.enemyMods = enc.enemyMods
    -- A fight against somebody's team rather than a roll of the encounter table: a stored build, or
    -- another player. The far side arrives as live character instances, so THEIR ids are the
    -- composition -- the arena seats exactly those bodies, in that order, and battle.enter binds the
    -- instances it was handed onto those spawns. Overrides whatever the quest or encounter asked
    -- for, because the opponent is no longer this game's to choose.
    if opts.enemyChars then
        local ids = {}
        for i, char in ipairs(opts.enemyChars) do ids[i] = char.id end
        spec.composition = ids
    end
    return spec
end

-- ---------------------------------------------------------------------------
-- Which fights a model alone can finish
-- ---------------------------------------------------------------------------

-- Can this encounter be resolved by the combat model with nobody watching?
--
-- Only a plain kill-them-all fight. Two things disqualify one, and both are the same fact: the WIN
-- CLOCK for anything else is driven by states/battle.lua, not by models/combat.lua. Reinforcement
-- waves are spawned by the battle state's spawnWaves; a `defend`/`reach`/`survive` objective is
-- scored against timers the state advances. A headless loop over the model would walk such a fight
-- forever and never be told it had ended.
--
-- `allies` disqualifies too: an escorted survivor is a body the player is meant to keep alive by
-- choosing where to stand, and handing that decision to the AI is not the same fight.
--
-- Five encounters carry one or both today (the prologue's siege and survivors legs).
function EncounterBattle.eligible(def)
    if not def then return false end
    if def.objective then return false end
    if def.allies then return false end
    return true
end

-- The same question asked of an overworld cell: is this a side-fight the model can finish alone?
-- The quest objective is never one of them, whatever its encounter def happens to say.
function EncounterBattle.cellEligible(cell)
    local enc = cell and cell.encounter
    if not enc then return false end
    -- A guarded pack is a plain kill-them-all with no escort and no win clock, so it qualifies on the
    -- same terms -- which is also what gives its marker a muster rating and its pips (states/game.lua's
    -- cellMuster). `composition` is what says something is standing there at all; an unguarded pile
    -- from before the guard existed is a pickup, and there is nothing to rate or to walk off.
    if enc.kind == "pack" then return enc.composition ~= nil end
    if enc.kind ~= "combat" and enc.kind ~= "elite" then return false end
    -- A ROLLED objective (models/dressing.lua) has a win clock exactly as an authored one does, so it is
    -- rated but never walked off, on the same terms.
    if enc.dressing and enc.dressing.objective then return false end
    return EncounterBattle.eligible(enc.id and EncounterModel.get(enc.id))
end

-- Is this cell a fight the company can be RATED against -- a band on its marker, a Run Away percent on
-- its deploy screen? A wider question than cellEligible, and deliberately split from it (the objective
-- pass, 2026-10-21): a fight with a win clock cannot be walked off, because no model can run its clock
-- to a decision with nobody watching -- but it can still be READ, and the judgement the flee system
-- exists for (docs/deployment.md) must not vanish from a fight just because it has something to do
-- besides kill. Every seated combat or elite qualifies; a guarded pack on the cellEligible terms.
function EncounterBattle.cellRated(cell)
    local enc = cell and cell.encounter
    if not enc then return false end
    if enc.kind == "pack" then return enc.composition ~= nil end
    return enc.kind == "combat" or enc.kind == "elite"
end

-- ---------------------------------------------------------------------------
-- The board, for a caller with no battle state
-- ---------------------------------------------------------------------------

-- Build a campaign encounter's arena and its (unopened) combat, off the same spec the battle state
-- uses. Returns { arena, combat, partyUnits, enemyUnits, seed }.
--
-- `opts`: encounter, quest, biome, prestige, floorLevel, party (the marching company), relicTraits,
-- seed. The combat is built with `deferOpen`, so the caller places the company (Combat.deployUnit)
-- and then calls Combat.openBattle -- the same two-beat open the deployment phase performs.
--
-- Nothing is seated on the party side here: like an ordinary campaign fight, the board is built with
-- the enemy on it and no party, and the arena's bound spawns survive as the placement suggestion.
function EncounterBattle.build(opts)
    local party = opts.party or {}
    local partyIds = {}
    for i, char in ipairs(party) do partyIds[i] = char.id end

    local seed = opts.seed or Arena.randomSeed()
    -- `encounterKind` picks the fight TIER (Arena.enemyCap): an ordinary road stop is a small skirmish,
    -- a guardian or an objective a set-piece. It must be threaded here as well as in states/battle.lua
    -- or the walk-off would resolve a differently sized fight from the one it stands in for.
    local ctx = { depth = opts.depth or 1, rung = opts.rung, biome = opts.biome, quest = opts.quest,
        generalsStanding = opts.generalsStanding,
        encounterKind = opts.encounter and opts.encounter.kind,
        encounterCap = require("models.encounter").capOf(opts.encounter) }
    local arena = Arena.build(ctx, EncounterBattle.spec(opts, partyIds, seed))

    -- The world fights at the level DEPTH sets, and that is the whole clock now: the campaign's
    -- calendar is deleted and a floor's own danger is what a fight is minted at (Descent.dangerLevel).
    -- This is the walk-off's own build, so it has to read the same number states/battle.lua does or
    -- auto-resolving would settle a different fight from the one standing on the tile.
    local enemyLevel = opts.enemyLevel
        or require("models.descent").dangerLevel({ floor = opts.depth or 1 })
    local partyUnits, enemyUnits = {}, {}
    -- The spawn floor, read the way states/battle.lua reads it (`spawnFloor = false`: none).
    local spawnFloor = opts.floorLevel
    if opts.spawnFloor ~= nil then spawnFloor = opts.spawnFloor end
    -- Escorted allies fight on the party's side but are not the player's characters, so they get
    -- fresh instances and run themselves -- scaled like the far side, not left at level 1.
    for _, u in ipairs(arena.allies or {}) do
        partyUnits[#partyUnits + 1] =
            { char = Growth.spawn(u.id, enemyLevel, spawnFloor), x = u.x, y = u.y, control = "ai" }
    end
    -- WHAT THIS FIGHT PUT IN THEIR HANDS, keyed by body id: gear the encounter is holding rather than
    -- gear the blueprint gave them (a mimic's swallowed chest -- models/mimic.lua). Read on the walked-
    -- off path as well as the played one (states/battle.lua), or auto-resolving a mimic would settle a
    -- fight against a body that had put the axe down.
    local carried = (opts.encounter and opts.encounter.carried) or nil
    for _, u in ipairs(arena.enemies) do
        enemyUnits[#enemyUnits + 1] =
            { char = Growth.spawn(u.id, enemyLevel, spawnFloor, carried and carried[u.id]),
              x = u.x, y = u.y }
    end

    local combat = Combat.new(arena, partyUnits, enemyUnits, { deferOpen = true })
    return { arena = arena, combat = combat, partyUnits = partyUnits, enemyUnits = enemyUnits, seed = seed }
end

-- Stand the company on the board with no player to place them. Returns `deployed, front` -- the
-- members placed, in placement order, and those of them standing nearest the enemy: the two lists a
-- caller's `resolveOpening` wants (states/game.lua's frontRow-scoped relics and Rowan's Vigil).
--
-- This is DeployPhase:autoFill's placement (ui/deploy_phase.lua) with the panel taken off: the
-- arena's own bound spawns first -- exactly where the company stood before there was a phase to
-- choose in -- and the zone's first free tile for anyone whose spawn is gone. Walking a fight off
-- should stand the line where pressing Auto-Fill and Begin would have, or the walk-off is quietly
-- fighting a different battle from the one the player could have played.
--
-- `chars` arrives already ordered and already cut to the field (Muster.fielded); anyone past
-- MAX_FIELD or with nowhere to stand is benched, exactly as commitDeploy benches the unplaced.
function EncounterBattle.autoDeploy(combat, arena, chars)
    local spawns = (arena and arena.party) or {}
    local deployed, si = {}, 0

    for _, char in ipairs(chars or {}) do
        local unit
        if #deployed < Combat.MAX_FIELD then
            si = si + 1
            local sp = spawns[si]
            if sp and Combat.inDeployZone(combat, sp.x, sp.y) then
                unit = Combat.deployUnit(combat, char, sp.x, sp.y)
            end
            if not unit then
                -- No bound spawn left (or it is taken): the first free tile of the zone instead.
                for _, t in ipairs(Combat.reinforceTiles(combat)) do
                    unit = Combat.deployUnit(combat, char, t.x, t.y)
                    if unit then break end
                end
            end
        end
        if unit then
            deployed[#deployed + 1] = { char = char, unit = unit }
        else
            Combat.benchUnit(combat, char)
        end
    end

    -- The front line, measured off the deployed bodies rather than off the zone, so it means what it
    -- says on a board whose zone is an odd shape. Same reading as DeployPhase:frontLine.
    local chars_, front = {}, {}
    local towardTop = Combat.enemyHomeEdge(combat) == "top"
    local best
    for _, p in ipairs(deployed) do
        chars_[#chars_ + 1] = p.char
        local y = p.unit.y
        if not best or (towardTop and y < best) or (not towardTop and y > best) then best = y end
    end
    for _, p in ipairs(deployed) do
        if p.unit.y == best then front[#front + 1] = p.char end
    end
    return chars_, front
end

-- ---------------------------------------------------------------------------
-- What the win is worth
-- ---------------------------------------------------------------------------

-- Difficulty tier (1..3, stamped on the encounter by models/overworld.lua) scales the payout: a
-- tougher side-fight is worth more, the risk/reward for spending HP before the boss. Tier 1 (or an
-- unstamped fight) pays exactly as it always did.
EncounterBattle.TIER_GOLD = { [1] = 1.0, [2] = 1.6, [3] = 2.4 }

-- Everything a won fight pays: { gold, loot = {ids}, materials = {[id]=n} }, or nil for a kind that
-- pays nothing. Lifted from states/battle.lua's finishBattle so the walk-off path cannot pay a
-- different number for the same fight.
--
-- `opts`: encounter, enemyUnits, prestige, houseMaterial, combat (for the in-fight takings below),
-- rescue (`{ saved, of }` -- how many of the fight's charges walked out; see the rescue pay below).
function EncounterBattle.spoils(opts)
    local encounter = opts.encounter or {}
    local kind = encounter.kind
    local spoils
    -- The husk pity tally is written HERE rather than at each branch, on the way out -- see the tail of
    -- this function. Held so the branches below can stay about what a fight pays.
    local run = opts.run
    -- What the party broke OPEN on the way through: craft stock prised out of the board's supply crates
    -- (models/prop.lua's creditSalvage), tallied on the combat as the crates went. Read here rather
    -- than at the tail beside the skim and the bounty, because unlike those two it is not coin -- it
    -- lands in the salvage each branch already computes, so it has to be in hand before they run.
    --
    -- A walked-off fight passes its combat too (states/game.lua), so a stop resolved without watching
    -- pays for whatever the AI happened to splinter -- the same rule the played board follows, since a
    -- prop takes no side and the supplies are simply on the floor when the last enemy falls.
    local salvaged = (opts.combat and opts.combat.salvaged) or 0

    if kind == "combat" or kind == "elite" then
        spoils = Spoils.roll({
            enemyUnits = opts.enemyUnits,
            depth = opts.depth,
            -- How deep this stop is, on a descent. Nil in the campaign, where the day carries the
            -- same job -- see Spoils.roll, which takes the larger of the two.
            floorLevel = opts.floorLevel,
            kind = kind,
            rewardGold = encounter.rewardGold,
            loot = encounter.loot,
            rewardScale = EncounterBattle.TIER_GOLD[encounter.tier or 1] or 1.0,
            -- A rift quest's boons (models/rift_quest.lua), stamped on the encounter by Delve.battleOpts.
            dropMult = encounter.dropMult,
            goldMult = encounter.goldMult,
            haul = encounter.haul, -- the delve's guaranteed haul (Delve.HAUL, Spoils.haulCount)
            tier = encounter.tier,
            houseMaterial = opts.houseMaterial,
            salvage = salvaged, -- ...plus whatever crates were broken open on the board

            -- So a body with an authored `drops` list gives what the company does not already hold
            -- before it repeats itself (docs/drops.md). Optional on the roll, and the walk-off path
            -- reaches this same function, so both routes read the same ledger.
            player = opts.player,
            -- How many stops on this floor have paid no husk, which lifts this one's chance
            -- (Spoils.SEALED_PITY). Nil off a descent, where there is no floor to be dry.
            drought = opts.run and require("models.descent").sealedDrought(opts.run) or 0,
        })

        -- WHAT THEY WERE HOLDING, HANDED OVER WHOLE (`encounter.carried` -- models/mimic.lua).
        --
        -- ON TOP OF THE ROLL, never instead of it, and that is the difference between this and
        -- `rewardGold`/`loot`, which short-circuit because they are somebody's exact figure for the
        -- whole payout. This is not a payout at all, it is an inventory: these ids were in a body's
        -- grid ten seconds ago, the player was swung at with them, and a fight that let them evaporate
        -- on the win would be the game taking a reward back in front of the player.
        --
        -- GUARANTEED, because the same list armed the body (Growth.spawn) -- one list read twice. A
        -- chance to drop what the company just watched something fight with would make the two readings
        -- disagree, which is the whole thing this field exists to prevent.
        --
        -- An unknown id is dropped rather than granted, the same guard the loot override keeps.
        for _, id in ipairs(require("models.mimic").owed(encounter)) do
            if Item.defs[id] then
                spoils.loot = spoils.loot or {}
                spoils.loot[#spoils.loot + 1] = id
            end
        end

        -- ...AND THE BODY'S OWN TROPHY, on a flat percent, on top of all of it (`encounter.trophy`,
        -- models/mimic.lua's Mimic.TROPHY).
        --
        -- OUTSIDE THE ROLL, which is the whole reason it is a field and not a `drops` entry: an authored
        -- list feeds Step 2 of the rank draw, so it only ever pays when the floor happens to draw that
        -- piece's rank and only ever in place of the fight's ordinary drop. This is additive and
        -- rate-authored -- "and sometimes it gives you THE thing" -- which is the shape a chase piece
        -- wants and the one neither existing route can say.
        --
        -- REFUSED IF THE COMPANY ALREADY HOLDS ONE, the rule Descent.dropFor keeps for a general's
        -- queue. A duplicate trophy is dead weight (every one of them is best-not-sum), and dealing
        -- dead weight would make the second of these fights pay less than an ordinary body does. The
        -- roll is skipped entirely rather than re-drawn, so the spare chance is not quietly spent
        -- somewhere else either.
        local trophy = encounter.trophy
        if trophy and trophy.id and Item.defs[trophy.id]
            and not Spoils.companyOwns(opts.player, trophy.id)
            -- Through love.math where there is one, exactly as models/spoils.lua's own `rnd` does: the
            -- payout's other rolls are seeded from that generator, and a trophy drawn off the plain
            -- Lua one would be the single figure in a fight's takings that a seeded replay could not
            -- reproduce.
            and ((love and love.math and love.math.random) or math.random)(100) <= (trophy.chance or 0) then
            spoils.loot = spoils.loot or {}
            spoils.loot[#spoils.loot + 1] = trophy.id
        end
    elseif kind == "objective" then
        -- The general's JOB pays through Quest.complete, not through spoils -- but the SALVAGE floor is
        -- owed by every won fight, and the last fight of a run is not the one to make an exception
        -- of. No loot roll here, so the quest stays the single seam for the goods.
        --
        -- ...AND THE END PURSE (models/spoils.lua), for the same reason the salvage is here rather than
        -- in Quest.complete: it is what the fight LEFT, not what the job paid. The general is the
        -- archetypal end, so refusing him one would exempt the richest stop in the run from the seam the
        -- campaign's income is weighted onto. It stood here as a valuable before the objects went.
        --
        -- ONE SHARE ON A LIEUTENANT'S STAIR, TWO ON A GENERAL'S (2026-10-25): every stair paid the
        -- general's double rate until the gold breakdown measured it at two-fifths of all income. The
        -- general's floor (Descent.isGeneralFloor) and the Crown at the bottom keep the double.
        spoils = { gold = Spoils.endPurse(EncounterBattle.stairPurseKind(opts.depth), opts.floorLevel or opts.depth),
        -- ...except a delve's guardian, which pays a haul like any fight (`encounter.haul`, Delve.HAUL).
        loot = encounter.haul and Spoils.haul({ haul = encounter.haul, enemyUnits = opts.enemyUnits,
            floorLevel = opts.floorLevel, player = opts.player, kind = "elite" }) or {},
        materials = Spoils.materials({
            kind = kind, tier = encounter.tier, houseMaterial = opts.houseMaterial,
            -- A general's chamber has crates in it like anywhere else, and the fight you came for is
            -- not the one to make an exception of -- the same argument the salvage floor above makes.
            salvage = salvaged,
        }) }
    end

    -- WHAT WALKED OUT WITH YOU. A `defend` objective is satisfied while ANY of its charges still
    -- stands, so a party that screens one survivor and lets the other go down wins exactly the fight a
    -- party that got both out won -- and was paid exactly the same for it, which quietly says the
    -- second one never mattered. An encounter may price the difference PER HEAD instead (`rescue` on
    -- its blueprint, data/encounters/encounter_survivors_defend.lua): every charge still standing when
    -- the last enemy fell pays its own purse and its own share of what they were carrying, ON TOP of
    -- whatever the fight rolled. Authored gold, so the difficulty-tier scale never touches it -- the
    -- same rule `rewardGold` follows. Nobody saved is not a case here: the objective already failed.
    --
    -- The count is the CALLER'S, and has to be: it is taken before the victory seam's mercy revive
    -- stands the fallen back up (states/battle.lua's win), and counting it off `combat` down here would
    -- pay for a survivor who died. A walked-off fight passes none and never needs to -- an escort is
    -- not walk-off eligible (EncounterBattle.eligible refuses anything carrying `allies`).
    local rescue = opts.rescue
    local pay = encounter.id and EncounterModel.get(encounter.id)
    pay = pay and pay.rescue
    if spoils and pay and rescue and (rescue.saved or 0) > 0 then
        spoils.gold = (spoils.gold or 0) + (pay.gold or 0) * rescue.saved
        spoils.loot = spoils.loot or {}
        for _ = 1, rescue.saved do
            for _, id in ipairs(pay.loot or {}) do
                -- An unknown id is dropped rather than granted, the same guard the loot override keeps:
                -- a typo in a data file must not reach Item.instantiate.
                if Item.defs[id] then spoils.loot[#spoils.loot + 1] = id end
            end
        end
        -- What the victory panel says about the count that decided the purse -- otherwise the payout
        -- moves and nothing on screen says why (ui/panels/battle_summary.lua). The words are authored
        -- beside the payout they explain, because they belong to the stop: these are survivors on this
        -- map and something else on the next.
        if pay.note and (rescue.of or 0) > 0 then
            spoils.note = string.format(pay.note, rescue.saved, rescue.of)
        end
    end

    local combat = opts.combat
    -- (A fight that pays NOTHING pays no crate salvage either -- the two branches above are the only
    -- ones that build a materials table, and a kind with no spoils of its own does not grow one here.
    -- Deliberate, and the opposite call to the skim below: coin is coin whoever handed it over, but
    -- minting a salvage table for a scripted leg would drop forging stock into the prologue, which
    -- teaches no such thing and has no Forge to spend it at.)
    --
    -- Gold picked off the enemy DURING the fight (Combat.skimGold, the Skimmer's Cut) rides out on
    -- the spoils rather than through a purse-path of its own. Folded in after the roll so it is
    -- added to the takings rather than replacing them, and a table is minted when the fight rolled
    -- no spoils of its own -- a skim earned in a quest battle is still earned.
    --
    -- PAID IN SCRIP, because a skim is coin taken off a body in the middle of a fight and that is the
    -- definition of ambient income (models/scrip.lua). It also keeps the Skimmer's Cut honest with the
    -- kit it belongs to: the money abilities SPEND scrip (Combat.spendPurse), so a rogue who steals it
    -- back is refilling the pool she draws on rather than converting a fight into a forge rung.
    local skimmed = combat and combat.skimmed or 0
    if skimmed > 0 then
        spoils = spoils or { gold = 0, scrip = 0, loot = {} }
        spoils.gold = (spoils.gold or 0) + skimmed
    end
    -- Bounties settled during the fight (Combat.bounty -- a Struck Ledger paid out when its mark
    -- fell, a body spent to the Ledger's Due) ride out on exactly the same path. Every caller of
    -- this reaches it only on a WIN, which is the whole economy of a bounty: the promise is banked
    -- on the combat, and a battle that is lost pays nothing, however many marks were collected.
    local bounty = combat and combat.bounty or 0
    if bounty > 0 then
        spoils = spoils or { gold = 0, scrip = 0, loot = {} }
        spoils.gold = (spoils.gold or 0) + bounty
    end

    -- THE HUSK PITY TALLY, written once on the way out so every branch above is covered by it and none
    -- of them has to remember. A stop that paid a husk resets the floor's dry spell; one that did not
    -- lengthens it, and the next stop's chance is lifted by Spoils.SEALED_PITY.
    --
    -- Counted off what the roll ACTUALLY returned rather than off whether it was asked for, which is
    -- the only reading that stays true when the pool is empty: a floor whose depth gate refuses
    -- everything pays nothing however long the drought runs, and the tally climbing forever there is
    -- correct and harmless.
    if run then
        require("models.descent").recordSealed(run, spoils and #(spoils.sealed or {}) > 0)
    end

    -- THE BESTIARY STAMP, on the same seam and for the same reason: the fought path and the walk-off
    -- path both reach this function, and a book that only filled in on fights you actually played would
    -- have holes a player could not explain (models/bestiary.lua).
    --
    -- HERE RATHER THAN AT THE SURFACE, which is where `found` is stamped and is right for `found`: what
    -- opens a shelf line is carrying a thing OUT, but what fills in a bestiary entry is having stood in
    -- front of the body. A run that wipes on floor six has still met everything on floors one to six,
    -- and taking that back would make the book a record of successful runs instead of a record of what
    -- is down there.
    if opts.player and opts.enemyUnits then
        require("models.bestiary").recordMet(opts.player, opts.enemyUnits)
    end

    -- THE CHARTER SEAL, on the same seam: the FIRST win over each elite encounter pays one (what a class
    -- unlock spends -- models/class.lua). Stamped per encounter id on player.elitesBeaten, so a re-armed
    -- elite met again pays its spoils and never a second seal. Walk-off and fought paths both land here.
    local player = opts.player
    if player and kind == "elite" and encounter.id then
        player.elitesBeaten = player.elitesBeaten or {}
        if not player.elitesBeaten[encounter.id] then
            player.elitesBeaten[encounter.id] = true
            local seal = require("models.class").SEAL_ID
            spoils = spoils or { gold = 0, scrip = 0, loot = {} }
            spoils.materials = spoils.materials or {}
            spoils.materials[seal] = (spoils.materials[seal] or 0) + 1
            spoils.seal = true -- the first-win flag, for a summary that wants to say so
        end
    end

    return spoils
end

-- Which end purse an objective fight on floor `depth` pays: "general" (two shares) on a circle's
-- general floor and at the bottom, "objective" (one) everywhere else.
function EncounterBattle.stairPurseKind(depth)
    local Descent = require("models.descent")
    depth = tonumber(depth) or 1
    if Descent.isGeneralFloor(depth) or Descent.isBottom(depth) then return "general" end
    return "objective"
end

return EncounterBattle
