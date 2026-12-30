-- Save/load. Serializes player progress to a Lua source file in love.filesystem's
-- save directory (named by `t.identity` in conf.lua).
--
-- The schema is deliberately *lean*: it stores blueprint ids, not live instances.
-- Loading re-hydrates through Character.instantiate / Item.instantiate and then
-- overlays the saved state, so blueprints stay the source of truth and a content
-- edit (rebalancing a stat, renaming an item) flows into existing saves instead of
-- corrupting them.
--
-- What is NOT saved: current health/mana/stamina. There is nothing worth saving -- returning to
-- the hub calls `Player.restore`, which refills them. Attrition lasts a quest, not a campaign,
-- so a loaded party is always whole.
--
-- Headless-safe: love.filesystem only, no love.graphics at require time.

local Character = require("models.character")
local Debug = require("models.debug")
local Descent = require("models.descent")
local Growth = require("models.growth")
local Item = require("models.item")
local Material = require("models.material")

local Save = {}

-- THE LEGACY PATH, and nothing writes here any more. A campaign lives in a numbered SLOT
-- (Save.slotFile below); this is the single file the game kept before there were slots, and it
-- survives for exactly two jobs: `fileOf`'s default, so a caller that passes nothing still reads
-- something rather than indexing nil, and Save.migrateLegacy, which moves it into slot 1 once and
-- then deletes it. tests/descent_spec.lua also reads it as the contrast a run's company must never
-- write to.
Save.FILE = "save.lua"

-- A SLOT IS A FILE, and this is its name: save_1.lua, save_2.lua, and so on without a ceiling.
--
-- Held as a variable rather than inlined so a spec can point the whole slot layer at a scratch
-- prefix -- the test suite writes into the same save directory as the real game, so a spec that
-- allocated real slot numbers would leave junk in the player's own load list. Same reason and same
-- shape as Save.FILE being swappable, which tests/progression_spec.lua already relies on.
Save.SLOT_PREFIX = "save_"

-- Bump when the *schema* changes shape (not when game content changes). A save whose
-- version doesn't match is discarded rather than half-read into a broken player.
-- v2: the created avatar -- player.gender + a per-character display name (char.name) override.
-- v3: gender ("F"/"M") became body (1/2), and the name moved to creation, so it is stored on the
--     player too (player.name) rather than only on the avatar instance.
Save.VERSION = 3

-- ---------------------------------------------------------------------------
-- Serialization
-- ---------------------------------------------------------------------------

local function keyOrder(a, b)
    if type(a) == type(b) then return tostring(a) < tostring(b) end
    return type(a) == "number" -- numeric keys first
end

-- Encode a value as a Lua literal. Keys are emitted in `[k] = v` form throughout so
-- sparse arrays (a 3x3 inventory with gaps) survive the round trip intact, and sorted
-- so a save file diffs cleanly. Only data types are supported -- functions, userdata,
-- and love objects must never reach here, which is why the snapshot below stores ids.
--
-- `compact` drops the indentation and the newlines, which is most of the file: a mid-expedition
-- save reads 31 KB pretty-printed and 10.7 KB compact, because a board is 121 cells nested five
-- deep and every one of them pays for its own pad. Nothing about WHAT is stored changes -- same keys,
-- same order, same values -- and the compact form loads back through decode like any other Lua.
--
-- IT IS OFF BY DEFAULT, AND THAT IS THE IMPORTANT PART. This encoder is not only the save writer's:
-- models/state_hash.lua projects a board through it and digests the result, and models/netplay.lua
-- compares that digest against the other peer's after every turn. Two clients whose builds disagreed
-- about whitespace would hash the same board differently and call a duel desynced on turn one. So
-- the format stays byte-stable for every caller, and the one place allowed to ask for anything else
-- is a file nobody but the player will ever open -- see Save.encodeFile.
local function encode(value, indent, compact)
    local t = type(value)
    if t == "number" or t == "boolean" then
        return tostring(value)
    elseif t == "string" then
        return string.format("%q", value)
    elseif t ~= "table" then
        error("save: cannot serialize a " .. t)
    end

    local keys = {}
    for k in pairs(value) do keys[#keys + 1] = k end
    table.sort(keys, keyOrder)
    if #keys == 0 then return "{}" end

    local parts = {}
    if compact then
        for _, k in ipairs(keys) do
            parts[#parts + 1] = "[" .. encode(k, 0, true) .. "]=" .. encode(value[k], 0, true)
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end

    local pad = string.rep(" ", indent + 4)
    for _, k in ipairs(keys) do
        parts[#parts + 1] = pad .. "[" .. encode(k, 0) .. "] = " .. encode(value[k], indent + 4)
    end
    return "{\n" .. table.concat(parts, ",\n") .. ",\n" .. string.rep(" ", indent) .. "}"
end

-- Load a serialized table back. The save file is a self-contained Lua module (it carries
-- its own `return`), so it loads as-is. The chunk runs in an empty environment: a save is
-- executable Lua, and gets no access to globals even if hand-edited.
local function decode(source)
    local loader = loadstring or load
    local chunk = loader(source, "save")
    if not chunk then return nil end
    if setfenv then setfenv(chunk, {}) end
    local ok, result = pcall(chunk)
    if not ok or type(result) ~= "table" then return nil end
    return result
end

-- ---------------------------------------------------------------------------
-- Snapshot: live player -> plain data
-- ---------------------------------------------------------------------------

local function snapshotItem(item)
    -- Upgrade level rides along so a forged "+n" item survives a save; omitted when 0 to keep base
    -- gear diffing clean. Rehydrated through Item.instantiate, which re-bakes the level from the
    -- blueprint, so a rebalanced upgrade curve flows into old saves like every other content edit.
    local snap = { id = item.id, quantity = item.quantity or 1 }
    if item.level and item.level > 0 then snap.level = item.level end
    -- The seal, and the ONE field identification adds to this schema (models/identify.lua). It carries
    -- the floor the piece was found on rather than a boolean, so the fee, the sell price and the
    -- reveal's ceiling all read one number -- and the LEVEL beside it is already the rolled answer,
    -- sitting in the field it will still be sitting in after somebody pays to look at it. A husk
    -- therefore needs no second hiding place: the save stores the truth and the game withholds it.
    if item.unidentified and item.unidentified > 0 then snap.unidentified = item.unidentified end
    -- WHAT IT HAS LEFT IN IT (models/item.lua's Item.wear). Written only when the piece has taken wear,
    -- so a fresh blade diffs clean and the field never appears on the four fifths of the catalogue that
    -- does not wear at all. A ZERO has to survive: a broken piece is the one state this system exists
    -- to produce, and `durability or nil` would quietly mend every one of them on save.
    if item.durability ~= nil and item.durability < (Item.durabilityMax(item) or 0) then
        snap.durability = item.durability
    end
    -- THE HEX ON IT (models/curse.lua), as an id and nothing else. The effects are never written: they
    -- are looked up through Curse.of on every read, so a rebalanced curse flows into old saves exactly
    -- the way a rebalanced item does, and a curse blueprint deleted from data/ reads as "not cursed"
    -- rather than as a save that will not load.
    --
    -- IT IS WRITTEN ON A HUSK TOO, which is the case that makes this a schema entry rather than a line.
    -- A find may be sealed already hexed (models/identify.lua rolls it at seal time so the answer cannot
    -- change under a save), and until somebody pays to read it the player is not told. So the file
    -- stores the truth and the game withholds it -- the same arrangement `level` has had since the seal
    -- was built, one line above.
    if type(item.curse) == "string" then snap.curse = item.curse end
    -- ...and its BLESSING (models/blessing.lua), the same way: an id, looked up on every read.
    if type(item.blessing) == "string" then snap.blessing = item.blessing end
    -- THE KINDS A TROPHY CORD HAS TAKEN THIS TRIP (data/traits/trait_trophy_cord.lua), as a sorted list
    -- of body ids. A trip spans many saves, so a cord that forgot its count on a reload would be a cord
    -- the player could empty by quitting. Absent on every other piece.
    if type(item.trophies) == "table" and next(item.trophies) then
        local ids = {}
        for id in pairs(item.trophies) do ids[#ids + 1] = id end
        table.sort(ids)
        snap.trophies = ids
    end
    return snap
end

-- A character's grid is sparse (cells 1..9, any may be nil), so it is snapshotted as a
-- keyed map of cell -> item rather than a list, preserving exact placement. Adjacency
-- auras depend on where an item sits, so placement is gameplay state, not cosmetics.
local function snapshotCharacter(char)
    -- A piece a velvet slime is holding mid-fight goes home before the grid is written, so a save can
    -- never record a company without it (Character.restoreStripped).
    Character.restoreStripped(char)
    local inventory = {}
    for cell = 1, Character.MAX_INVENTORY do
        local item = char.inventory[cell]
        -- A piece on loan (Combat.strip) belongs to somebody else and is never written here.
        if item and not item.onLoan then inventory[cell] = snapshotItem(item) end
    end

    local snap = { id = char.id, inventory = inventory }

    -- A custom display name overrides the blueprint's -- the created avatar wears the name the
    -- player typed at the arena, while every other character shows its blueprint name. Stored only
    -- when it differs, so an ordinary recruit diffs clean.
    local bp = Character.defs[char.id]
    if char.name and char.name ~= (bp and bp.name) then snap.name = char.name end
    -- ...and a people that differs from the blueprint's, set by Character.setRace (no game path calls it
    -- since creation stopped asking a people, 2026-10-16; kept so the seam and its save survive). Handed back through instantiate on load, so the race's stat line,
    -- resist and grid grant are rebuilt rather than restored. Additive: no field changed shape.
    if char.race and char.race ~= (bp and bp.race) then snap.race = char.race end

    -- The player's pinned default action (a grid cell index, set in the Loadout screen). Optional --
    -- omitted when unset, so a character that never chose one diffs clean and loads back to the auto
    -- pick. See Combat.defaultAction.
    if char.defaultActionSlot then snap.defaultActionSlot = char.defaultActionSlot end

    -- Player-authored tactics (ui/tactics_editor.lua): the gambit list, the posture backing it, and
    -- whether the unit runs itself. All three are optional and are written ONLY when set, so a
    -- character who never opened the Tactics tab diffs clean -- the same rule defaultActionSlot above
    -- follows, and the reason an empty list is dropped rather than stored as `{}`.
    --
    -- Purely additive, so Save.VERSION deliberately does NOT move: a version bump discards the whole
    -- save, and no existing field changed shape. An older save simply loads with no tactics, which is
    -- exactly what it had.
    -- The player's rule overlay. Its very EXISTENCE is the ownership flag (models/ai.lua): a nil list
    -- means "never edited, still on the blueprint's rules", so an untouched character diffs clean, while
    -- an owned-but-emptied list (the player deleted every rule) must survive as `{}` rather than reading
    -- back as un-owned and resurrecting the blueprint's rules. So: written whenever it is non-nil.
    if char.aiRules then snap.aiRules = char.aiRules end
    -- The archetype is normally the blueprint's, and re-derived by instantiate; only a player
    -- OVERRIDE is worth storing, or every save would carry a copy of content it already has.
    local bpArchetype = bp and bp.archetype
    if char.archetype ~= bpArchetype then snap.archetype = char.archetype or false end
    if char.autoBattle then snap.autoBattle = true end

    -- Progression (models/growth.lua). Level defaults back to 1 on load, so omit it while unleveled to
    -- keep an early-game save diffing clean; the same for an empty tally / no accumulated growth.
    if char.level and char.level > 1 then snap.level = char.level end

    -- Experience toward the next level (models/experience.lua). Written for EVERY character, not only a
    -- descent's, because combat banks it in every mode and a snapshot that dropped it would quietly
    -- reset a resumed descent's progress to the last whole level. Omitted at zero for the same reason
    -- `level` is: an unfought body should not put a field in the file. Purely additive, so an older save
    -- restores at zero, which is what a body that has never swung reads as anyway.
    if char.xp and char.xp > 0 then snap.xp = char.xp end

    local growth = {}
    for stat, amount in pairs(char.growth or {}) do
        if amount and amount ~= 0 then growth[stat] = amount end
    end
    if next(growth) then snap.growth = growth end

    -- How many bonds' worth of growth the table above already contains (models/voucher.lua's
    -- Summon.applyGrowth). Persisted BECAUSE the growth is: the packet is folded into `growth` and
    -- re-baked on load like every other point, so without this mark the next Summon.applyBond would
    -- fold it in a second time and a bonded body would grow a little every time the game was loaded.
    if (char.bonded or 0) > 0 then snap.bonded = char.bonded end

    -- The fraction of a point a blended level-up could not spend, carried into the next one
    -- (Growth.applyLevelBlend). Dropping it would lose up to a point per stat per save/load, which
    -- over a campaign is a character quietly growing worse for having been saved.
    local carry = {}
    for stat, amount in pairs(char.growthCarry or {}) do
        if amount and amount ~= 0 then carry[stat] = amount end
    end
    if next(carry) then snap.growthCarry = carry end

    -- The declared class (Growth.classOf). One string, omitted while the body has never been stood in
    -- one, which is how a fresh recruit keeps growing as its blueprint's innate class.
    --
    -- It replaced `growthBy`, the per-key ledger of levels credited in shares. Nothing migrates: the
    -- class level that ledger gated is read off `technique` now (Class.classLevel), which is
    -- persisted just below and has always been, so an old save comes back with its class levels intact
    -- and simply undeclared.
    if char.declaredClass then snap.declaredClass = char.declaredClass end

    -- THE LEDGER and its two companions (Character.recordTechnique). Earned is monotonic; spent and the
    -- level checkpoint both only ever rise toward it. Each omitted while empty, like their neighbours
    -- above, so an early save stays small and readable.
    local technique = {}
    for id, amount in pairs(char.technique or {}) do
        if amount and amount > 0 then technique[id] = amount end
    end
    if next(technique) then snap.technique = technique end

    local spent = {}
    for id, amount in pairs(char.techniqueSpent or {}) do
        if amount and amount > 0 then spent[id] = amount end
    end
    if next(spent) then snap.techniqueSpent = spent end

    local atLevel = {}
    for id, amount in pairs(char.techniqueAtLevel or {}) do
        if amount and amount > 0 then atLevel[id] = amount end
    end
    if next(atLevel) then snap.techniqueAtLevel = atLevel end

    -- THE UNLOCK LEDGER (Class.isUnlocked): every class this body has made its own, the one it stands in
    -- included (Class.grandfather), plus the deed counters an unlock asks for (char.deeds) and the root
    -- gifts already collected (char.giftsTaken). All three additive and omitted while empty, so
    -- Save.VERSION does not move -- an older save loads with each body grandfathered into its class.
    local Class = require("models.class")
    Class.grandfather(char)
    local unlocked, deeds, gifts = {}, {}, {}
    for id, on in pairs(char.unlocked or {}) do
        if on then unlocked[id] = true end
    end
    for key, n in pairs(char.deeds or {}) do
        if n and n > 0 then deeds[key] = n end
    end
    for id, on in pairs(char.giftsTaken or {}) do
        if on then gifts[id] = true end
    end
    if next(unlocked) then snap.unlocked = unlocked end
    if next(deeds) then snap.deeds = deeds end
    if next(gifts) then snap.giftsTaken = gifts end

    return snap
end

-- Fold a PRE-MERGE character snapshot into the one ledger. Before, a character carried `classUse` (one
-- tick per action, the growth vote) and `technique` (two per action, disciplines only, spendable); now
-- it carries earned + spent + a level checkpoint (models/character.lua).
--
-- Done here as a read-time fold rather than by moving Save.VERSION, because a version mismatch
-- DISCARDS THE WHOLE SAVE (Save.load) -- a heavy price for a change that can be read forward exactly.
--
-- Earned is reconstructed at the merged rate: `classUse` counted every action, so it multiplies up to
-- what the same play would bank today. Spent is deliberately reset to nothing rather than derived from
-- the gap between the two old numbers -- that gap also contains the old per-battle cap's clipping, so
-- deriving it would bill the player for forges they never made. Everyone's banks come back full once.
local function migrateLedger(snap)
    if not snap.classUse or snap.techniqueSpent then return end

    local Class = require("models.class")
    local technique = snap.technique or {}
    for key, count in pairs(snap.classUse) do
        local reconstructed = (count or 0) * Class.TECHNIQUE_PER_ACTION
        if reconstructed > (technique[key] or 0) then technique[key] = reconstructed end
    end
    snap.technique = next(technique) and technique or nil

    -- What was already spent toward the CURRENT level is not recoverable either, and starting the
    -- checkpoint at zero would hand every loaded character one free level's worth of reading. Seed it
    -- from the earned figure minus what the old since-level tally says is still outstanding.
    local atLevel = {}
    for key, amount in pairs(snap.technique or {}) do
        local outstanding = ((snap.classUseSinceLevel or {})[key] or 0) * Class.TECHNIQUE_PER_ACTION
        local checkpoint = amount - outstanding
        if checkpoint > 0 then atLevel[key] = checkpoint end
    end
    snap.techniqueAtLevel = next(atLevel) and atLevel or nil

    snap.classUse, snap.classUseSinceLevel = nil, nil
end

-- ---------------------------------------------------------------------------
-- Run persistence (the active overworld traversal; see states/game.lua)
-- ---------------------------------------------------------------------------
--
-- So quitting mid-quest and choosing Continue drops the player back onto the map where they left off.
-- Unlike the rest of the save this is a SNAPSHOT, not blueprint ids: an in-progress maze cannot be
-- re-rolled to match (the encounter pool draws in unspecified `pairs` order, so the same seed would
-- reshuffle the stops), so the board is stored whole. It is DELIBERATELY isolated from progression -- if
-- the run is unreadable on load (a removed quest, a malformed board) it is dropped and the player simply
-- resumes at the hub, roster and gold intact. states/game.lua parks the live grid + map widget on
-- `player.activeRun` while a resumable quest is under way; only board quests do (the prologue's scripted
-- legs have no hub to resume into).
--
-- UNLIKE the rest of the save this DOES persist current HP/mana/stamina (see the file header for why the
-- player save doesn't): mid-run attrition is the point, and without it Continue would be a free heal --
-- reload before a hard fight and the party is whole again. The values ride on the RUN, not the character
-- snapshot, so a real return to the hub still restores everyone (Player.restore); only a resume keeps the
-- injuries. Applied back in states/game.lua's resume path, which -- being a resume, not a hub visit -- is the
-- one entry that does not refill them.

-- Live `run` (grid + map widget references on player.activeRun) -> plain data. Nil if there is no run.
-- `player` is passed so the party's current resource pools can be captured alongside the board.
function Save.snapshotRun(run, player)
    if not (run and run.grid and run.map) then return nil end
    local keysHeld = {}
    for keyId in pairs(run.map.keysHeld or {}) do keysHeld[keyId] = true end
    -- The run's own material haul, still unbanked (Quest.complete pays it out at the objective). Without
    -- this a resumed run would walk back over already-picked caches with nothing to show for them.
    local cacheHaul = {}
    for matId, count in pairs(run.map.cacheHaul or {}) do cacheHaul[matId] = count end
    -- Current resource pools per character id (the same key formation uses -- roster ids are unique).
    -- Only pools that exist are stored; a member at full simply reloads to the same value.
    local resources = {}
    for _, char in ipairs(player and player.roster or {}) do
        local pools
        for _, stat in ipairs(Character.RESOURCE_STATS) do
            local res = char.stats and char.stats[stat]
            if type(res) == "table" and res.current then
                pools = pools or {}
                pools[stat] = res.current
            end
        end
        if pools and char.id then resources[char.id] = pools end
    end
    -- THE DAY'S WORK, so a resume comes back with the same boxes ticked. The ids are stored rather than
    -- re-derived from the board on load: clearing a piece of work takes it OFF the board, so asking the
    -- board again mid-expedition would hand back a shorter list than the player is standing on
    -- (models/quest.lua's Quest.tripFromIds).
    local trip, tripDone
    if run.trip then
        trip = { groundId = run.trip.groundId, questIds = {} }
        for _, id in ipairs(run.trip.questIds or {}) do
            trip.questIds[#trip.questIds + 1] = id
        end
        tripDone = {}
        for id, done in pairs(run.tripDone or {}) do
            if done then tripDone[id] = true end
        end
    end

    -- (THE STAKE STOOD HERE.) An augment was a bet laid on a posting before taking it, and it rode in
    -- the snapshot because a resume rebuilt that posting from its id alone -- so without it, quitting
    -- and reloading was a way to un-take the bet after seeing the board. There is no board, no posting
    -- and nothing to stake, so the field is gone with them. A save written while they existed simply
    -- carries a `staked` nothing reads.

    return {
        questId = run.questId,
        -- ACT 0'S FLOOR-ONE LEG. Its quest is a table in states/prologue.lua, never in Quest.defs, so
        -- the restore below takes this branch before the lookup and leaves the quest for the prologue
        -- to hand back in (prologue.continue).
        prologue = run.prologue or nil,
        -- ACT 0's SCRIPTED FIGHTS (states/game.lua's tutorialProwl): how many have been dealt and the
        -- steps walked since the last, so a reload neither re-deals a won fight nor loses the count.
        prowl = run.prowl and { done = (run.prowl.total or #run.prowl.queue) - #run.prowl.queue,
                                steps = run.prowl.steps or 0 } or nil,
        day = run.day,
        trip = trip,
        tripDone = tripDone,
        -- A DESCENT run: the floor stack and its seed, from which the whole board re-derives. Present
        -- only for a descent; a legacy board quest stores nothing here and restores through questId
        -- exactly as it always did. Plain data by contract -- see models/descent.lua's header on why a
        -- floor descriptor is never allowed onto the run.
        descent = run.descent and Descent.snapshot(run.descent) or nil,
        px = run.map.px,
        py = run.map.py,
        keysHeld = keysHeld,
        cacheHaul = cacheHaul,           -- forging materials picked this run, banked at the objective
        abilityState = run.abilityState, -- companion overworld scratch (banked vigils/steps/...); plain data
        relicState = run.relicState,     -- run relics carried this quest ({ held, scratch }); plain data
        resources = resources,
        -- The company as it walked in: a full Save.snapshot taken once at run start and carried by
        -- reference (never re-taken), so leaving without the objective can put everything back. This is
        -- what makes the run's finds PROVISIONAL -- a chest lands in the stash and equips immediately,
        -- but it is not yours until the objective banks it. See states/game.lua's rollbackRun.
        entry = run.entry,
        grid = run.grid:snapshot(),
    }
end

-- Plain data -> a resume descriptor states/game.lua can enter with, or nil (drop the run, resume at hub).
function Save.restoreRun(snap)
    if type(snap) ~= "table" or not snap.questId or type(snap.grid) ~= "table" then return nil end

    -- A descent floor is not in Quest.defs and never will be -- its descriptor is synthesized. So the
    -- descent branch is taken BEFORE the lookup, or every resumed descent would be discarded here as
    -- "quest content removed since the run was saved". A legacy board quest falls through to the
    -- original path untouched, which is what lets a player mid-quest at upgrade time finish it.
    local descent, quest
    if snap.prologue then
        -- Act 0's leg (see snapshotRun). No quest here: states/prologue.lua owns that table and passes
        -- it to game.enter itself, so this descriptor carries only the board and the company on it.
        quest = nil
    elseif snap.trip and snap.trip.groundId then
        -- A GROUND the company was walking, rather than a single piece of work. Rebuilt from the ids
        -- the run carried, exactly like the descent branch below rebuilds a floor: the synthesized id
        -- (`trip:tundra`) is not in Quest.defs and never will be, so the lookup further down would
        -- discard a perfectly good expedition as "content removed since the run was saved".
        quest = require("models.quest").tripFromIds(snap.trip.groundId, snap.trip.questIds)
        if not quest then return nil end -- every quest on it is gone: nothing left to resume onto
    -- (A POSTING WAS RESTORED HERE.) The Bounty Board is deleted, so a saved run cannot be out on one
    -- -- and a save written while it existed no longer resolves its quest id, which drops that run and
    -- keeps the player exactly as the branch below drops a descent whose content has left the data.
    elseif snap.descent then
        descent = Descent.restore(snap.descent)
        -- The rollback point is stored once, at the run level, and handed back to the descent here --
        -- see Descent.snapshot on why it is not serialized twice. Without this the descent would resume
        -- with no way back and the next floor's game.enter would mint a fresh snapshot, silently banking
        -- everything the run had found so far.
        if descent then descent.entry = snap.entry end
        -- NO PLAYER TO HAND IT, and the floor descriptor that comes back is thinner for it: a floor's
        -- ends are read off the player (which errands are open, which houses are still shut), so this
        -- one carries the stair alone. This runs inside Save.load, which is building the table a player
        -- is made FROM -- there is nothing here to pass. It is enough to answer the only question asked
        -- here, which is whether the run can be resumed at all; states/game.lua's enter re-synthesizes
        -- the descriptor against the live player before the board is read against it. See the comment
        -- there for what a stair-only objectives list did to an errand seated on the floor.
        quest = descent and Descent.floorQuest(descent)
        if not quest then return nil end -- unreadable descent: drop the run, keep the player
    else
        quest = require("models.quest").get(snap.questId)
        if not quest then return nil end -- quest content removed since the run was saved
    end

    local ok, grid = pcall(require("models.overworld").fromSnapshot, snap.grid)
    if not ok or not grid then return nil end
    return {
        questId = snap.questId,
        prologue = snap.prologue or nil,
        prowl = type(snap.prowl) == "table" and snap.prowl or nil,
        quest = quest,
        descent = descent,
        -- The day the run was ENTERED on, carried with it rather than re-read from the clock on
        -- resume. A resumed expedition is the same expedition: it already spent its day, and a board
        -- that re-read the calendar would scale to a different depth halfway through itself.
        day = snap.day or 1,
        -- The ground and which of its work is already taken, so the checklist comes back ticked.
        trip = snap.trip,
        tripDone = snap.tripDone or {},
        px = snap.px, py = snap.py,
        keysHeld = snap.keysHeld or {},
        cacheHaul = snap.cacheHaul or {},
        abilityState = snap.abilityState or {},
        relicState = snap.relicState or { held = {}, scratch = {} }, -- run relics; see snapshotRun
        resources = snap.resources or {}, -- charId -> { health/mana/stamina = current }; see snapshotRun
        -- The rollback point, carried through a quit-and-Continue. A resumed run WITHOUT one (an older
        -- save, written before the run kept its entry) simply cannot roll back: the rest of the run is
        -- still perfectly playable, so this degrades to the previous behaviour rather than dropping a
        -- board the player is standing on.
        entry = snap.entry,
        grid = grid,
    }
end

function Save.snapshot(player)
    -- The roster IS the company (every owned character marches), so there is one list to store and no
    -- second one whose members have to be re-aliased back onto it at load. An older save still carries
    -- a `party` index list; it is simply ignored on restore.
    local roster = {}
    for i, char in ipairs(player.roster) do
        roster[i] = snapshotCharacter(char)
    end

    local stash = {}
    for i, item in ipairs(player.stash or {}) do stash[i] = snapshotItem(item) end

    -- WHAT THE COMPANY IS CARRYING (models/player.lua's Player.addToPack). Through the same helper as
    -- the stash, so a husk found on floor nine comes back sealed -- which matters more here than it
    -- does on the shelf, because the pack is where an unread piece lives for the whole trip.
    local pack = {}
    for i, item in ipairs(player.pack or {}) do pack[i] = snapshotItem(item) end

    -- WHAT THE TOUCHSTONE IS HOLDING (models/identify.lua). Unnamed pieces the player sold, kept for
    -- buying back, and they have to persist for the same reason the stash does: a buy-back the player
    -- can only reach before the next save is not an offer, it is a trap. Snapshotted through the same
    -- helper, so a shelved husk comes back sealed exactly as a stashed one does.
    local touchstoneShelf = {}
    for i, item in ipairs(player.touchstoneShelf or {}) do touchstoneShelf[i] = snapshotItem(item) end

    -- WHAT THE CATHEDRAL IS HOLDING (models/curse.lua's Curse.commit). A piece left to the free rite is
    -- out of the company for Curse.RITE_DESCENTS trips, which means it is in no grid and in no stash --
    -- so unlike every other list here this one is not a convenience, it is the only record that the item
    -- exists at all. Each entry carries the item and the trips still to serve; `left` is clamped on the
    -- way out so a corrupted or hand-edited zero cannot park a piece on the altar forever.
    --
    -- Written only when something is on it, so a game that has never seen a curse diffs clean. Purely
    -- additive, so Save.VERSION does NOT move: an older save restores with nothing in the rite, which is
    -- what it had.
    local rites
    for _, entry in ipairs(player.rites or {}) do
        if entry and entry.item then
            rites = rites or {}
            rites[#rites + 1] = { item = snapshotItem(entry.item), left = math.max(1, entry.left or 1) }
        end
    end

    local standing = {}
    for vendorId, n in pairs(player.standing or {}) do
        if (tonumber(n) or 0) > 0 then standing[vendorId] = n end
    end
    -- WHAT EACH BODY IS CARRYING, as a list of blueprint ids (models/injury.lua). It was a COUNT until
    -- 2026-09-22 and the loader below still reads one -- see the note there.
    -- THE AVATAR'S BONDS (models/bond.lua): { [charId] = { points, rank, rankRun } }. Its own key, because
    -- `bonds` is the retired hiring purse's and its loader below keeps reading numbers.
    local avatarBonds = {}
    for charId, e in pairs(player.avatarBonds or {}) do
        if type(e) == "table" and (tonumber(e.points) or 0) > 0 then
            avatarBonds[charId] = { points = e.points, rank = e.rank, rankRun = e.rankRun }
        end
    end
    local injuries = {}
    for charId, list in pairs(player.injuries or {}) do
        if type(list) == "table" and #list > 0 then
            local copy = {}
            for i, id in ipairs(list) do copy[i] = id end
            injuries[charId] = copy
        end
    end
    -- (`atInn` -- who was in a bed at the Inn -- is gone with the building. An injury is a condition of the
    -- expedition now and the surface sets it for free, so no body is ever lodged anywhere. An old save
    -- carrying the table simply drops it on the way through; nothing reads it.)
    local completedQuests = {}
    for questId, done in pairs(player.completedQuests or {}) do
        if done then completedQuests[questId] = true end
    end

    -- THE POSTINGS IN HAND (models/bounty.lua). Counted out rather than copied, so a zero or a
    -- negative left by a bad write is dropped here instead of persisting as a row the board draws.
    local bounties = {}
    for id, n in pairs(player.bounties or {}) do
        if type(n) == "number" and n > 0 then bounties[id] = n end
    end

    -- Materials are not written here any more: they are stacks in the stash and the pack (models/
    -- material.lua) and ride those lists through snapshotItem like everything else on them.

    -- Consumable recipe tiers. Omit level 0 (the default) so an un-refined game diffs clean.
    local recipes = {}
    for id, level in pairs(player.recipes or {}) do
        if level and level > 0 then recipes[id] = level end
    end

    -- Which vendors have played their first-visit intro (states/hub.lua). A set of ids; only the true
    -- ones are stored. Purely additive, like aiRules -- Save.VERSION does not move, so an older save
    -- loads with none visited (its shops simply greet the player once, which is harmless).
    local visitedVendors = {}
    for vendorId, seen in pairs(player.visitedVendors or {}) do
        if seen then visitedVendors[vendorId] = true end
    end

    -- THE DISCOVERY LEDGER (models/player.lua's Player.recordFound): every item this company has
    -- carried out of the rift, which is what a shelf deals a second copy of. Additive like the two
    -- sets above, so Save.VERSION does not move -- an older save loads having discovered nothing,
    -- which is true of it: it was written in a world where the shelf sold these outright.
    local found = {}
    for itemId, seen in pairs(player.found or {}) do
        if seen then found[itemId] = true end
    end

    -- WHICH BODIES HAVE BEEN FOUGHT (models/bestiary.lua). The other half of the chase board: `found`
    -- above says which items have been carried out, this says which bodies are known to carry them, and
    -- the bestiary redacts a row that is on a met body's list and not in `found`. Additive like every
    -- set around it, so Save.VERSION does NOT move -- an older save loads having met nothing, and fills
    -- the book in again on its next fight, which costs it nothing it can notice.
    local met = {}
    for charId, seen in pairs(player.met or {}) do
        if seen then met[charId] = true end
    end

    local announcedDisciplines = {}
    for classId, seen in pairs(player.announcedDisciplines or {}) do
        if seen then announcedDisciplines[classId] = true end
    end

    -- EVERY CLASS THIS COMPANY HAS EVER STOOD IN (models/class.lua's Class.taken). It is what puts a
    -- class's HOUSE on the plaza, and it has to be sticky for exactly the reason Injury.everInjured is:
    -- changing class is free and reversible, so a live reading would take the Colosseum off the square
    -- the moment the last fighter was moved to knight, and the city would be the only thing in this game
    -- that shrinks. Additive, so Save.VERSION does NOT move -- an older save loads with nothing marked
    -- and re-raises every mark on its first look at the roster.
    local classesTaken = {}
    for classId, taken in pairs(player.classesTaken or {}) do
        if taken then classesTaken[classId] = true end
    end

    -- EVERY ELITE THIS COMPANY HAS BEATEN, by encounter id (models/encounter_battle.lua): the first win
    -- over each pays a Charter Seal, and this is what makes it the first. Additive; nil elided.
    local elitesBeaten
    for encId, beaten in pairs(player.elitesBeaten or {}) do
        if beaten then elitesBeaten = elitesBeaten or {}; elitesBeaten[encId] = true end
    end

    -- Story flags (models/story_effect.lua's `effect = { flag = ... }`, read back by a scene's
    -- `when = { flag = ... }`). Same shape and same additive rule as the two above: Save.VERSION does
    -- NOT move, and an older save loads with nothing flagged -- which reads as a player who has not
    -- answered any of it yet. Written only when non-empty so a clean game diffs clean.
    local flags
    for flagId, set in pairs(player.flags or {}) do
        if set then flags = flags or {}; flags[flagId] = true end
    end

    -- The red-dot ledgers: item ids that arrived in the stash, and item ids a quest put on a shelf,
    -- neither yet looked at (Player.markNew). Same shape and same additive rule as the flags above --
    -- Save.VERSION does not move, and an older save loads with nothing marked, which reads as a player
    -- who has already seen everything they own. Written only when non-empty so a clean game diffs clean.
    local newItems, newStock
    for itemId, unseen in pairs(player.newItems or {}) do
        if unseen then newItems = newItems or {}; newItems[itemId] = true end
    end
    for itemId, unseen in pairs(player.newStock or {}) do
        if unseen then newStock = newStock or {}; newStock[itemId] = true end
    end

    -- How many times this campaign has been finished and carried forward (Player.newGamePlus). Purely
    -- additive, so Save.VERSION deliberately does NOT move -- same rule aiRules and visitedVendors
    -- follow above: a bump discards the whole save, and no existing field changed shape here. An older
    -- save loads with no count, which reads as a first run, which is what it is.
    -- Omitted while zero so a save that has never finished the game diffs clean.
    local ngPlus = (player.ngPlus or 0) > 0 and player.ngPlus or nil

    -- How many times the campaign has been FINISHED, which is a different question from how many times
    -- it has been carried forward -- see Player.finishCampaign. This is what the post-game is gated on,
    -- so it has to be persisted separately from ngPlus rather than inferred from it. Same additive
    -- rule: no VERSION bump, and an older save loads as never-finished, which is what it is.
    local campaignsFinished = (player.campaignsFinished or 0) > 0 and player.campaignsFinished or nil

    -- WHICH DAY THE COMPANY IS STANDING ON (models/calendar.lua). The campaign's clock, and the thing
    -- the whole difficulty curve now reads -- so unlike most of the additive fields here it is not
    -- optional in spirit, only in encoding: omitted while it is 1 so a fresh save diffs clean, and any
    -- save without it loads on the first morning, which is what a save written before the calendar
    -- existed effectively was.
    local day = (player.day or 1) > 1 and player.day or nil

    -- Who took the field last battle, by charId -- the deployment phase's opening pick, a convenience
    -- and never a rule (models/player.lua's Player.noteDeployed). Placement itself is decided per battle
    -- and is deliberately not saved. Purely additive, so Save.VERSION does not move: an older save loads
    -- with none remembered and its next deployment phase simply opens with nobody pre-selected.
    -- Kept by charId (never by roster index) so it survives a roster reshuffle; omitted while empty.
    local lastDeployed
    for _, id in ipairs(player.lastDeployed or {}) do
        if id then
            lastDeployed = lastDeployed or {}
            lastDeployed[#lastDeployed + 1] = id
        end
    end

    -- The active overworld run, if one is under way (states/game.lua parks it on player.activeRun).
    -- Isolated behind a pcall so a problem reading the live grid can never take the whole save down with
    -- it -- a lost run is recoverable (resume at the hub), lost progression is not.
    local run
    if player.activeRun then
        local ok, r = pcall(Save.snapshotRun, player.activeRun, player)
        run = ok and r or nil
    end

    -- WHAT THIS PLAYTHROUGH IS MADE OF (models/seed.lua). Written unconditionally, unlike almost every
    -- other additive field here: a seed is never zero and never uninteresting, and a save that diffs
    -- clean by hiding the one number that describes it would be hiding the wrong thing. A save from
    -- before seeds existed has none and mints one on first use (Seed.base), so no VERSION bump.
    --
    -- The LAP's seed is deliberately not written beside it: it is derived from this number and `ngPlus`
    -- (Seed.lap), and a second stored copy of a derived value is a copy that can disagree.
    local seed = player.seed
    local runsStarted = (player.runsStarted or 0) > 0 and player.runsStarted or nil

    return {
        version = Save.VERSION,
        -- WHEN THIS WAS WRITTEN, and the only field here that is about the save rather than about the
        -- company inside it. The slot list sorts on it and Continue picks the largest, so with an
        -- unbounded number of saves it is what tells two companies of the same name apart.
        --
        -- Additive, so Save.VERSION does NOT move -- the same argument `found`, `met` and
        -- `visitedVendors` make above. A save written before this has none, and Save.slots falls back
        -- to the file's own modtime and then to its slot number, so it still sorts somewhere sane.
        --
        -- `os.time` rather than a love call because there isn't one, and it is a plain integer of
        -- seconds, which the encoder already writes and which needs no locale to compare.
        savedAt = os.time(),
        gold = player.gold,
        -- THE RUN'S OWN COIN (models/scrip.lua). Persisted for one reason: a descent is resumable, and a
        -- company that quit on floor six and came back would otherwise find its purse emptied by the
        -- load rather than by an exit. Nil on a save written before the split and on any player standing
        -- in town, both of which Scrip.get reads as zero -- which is the honest answer for a company
        -- with no expedition open.
        prestige = player.prestige,
        run = run,
        seed = seed,
        runsStarted = runsStarted,
        -- COUNTED TRIPS (models/gate.lua's Gate.homecoming), and the trip the purse was last topped up on.
        -- Written whenever `runsStarted` is, even at 0: an absent field reads as an old save and is seeded
        -- from runsStarted, which would hand a company of empty dips the trips it never earned.
        tripsCounted = (runsStarted or (player.tripsCounted or 0) > 0) and (player.tripsCounted or 0) or nil,
        purseTrip = player.purseTrip,
        riftMule = player.riftMule or nil, -- the Rift Mule, found on floor 5 (models/send_up.lua)
        -- The highest story tier beaten on the quest board (models/quest_board.lua, 2026-12-17).
        questTier = (player.questTier or 0) > 0 and player.questTier or nil,
        -- Quests won (Player.companyLevel: the company's level is one more than this).
        questsWon = (player.questsWon or 0) > 0 and player.questsWon or nil,
        -- What each hunted quarry has shown (models/hunt.lua): plain data, written as it stands.
        huntLog = next(player.huntLog or {}) and player.huntLog or nil,
        -- How each general has been met (models/boss_lines.lua): plain data, written as it stands.
        bossLines = next(player.bossLines or {}) and player.bossLines or nil,
        doorRuleSeen = player.doorRuleSeen or nil, -- the rift's "a door you pass is gone", said once
        -- The free-roam rift (models/field_run.lua): the deepest floor whose boss has fallen, and how many
        -- times each floor has been walked (a replay regenerates it, so the count is part of its seed).
        fieldBeaten = (player.fieldBeaten or 0) > 0 and player.fieldBeaten or nil,
        fieldVisits = (player.fieldVisits and next(player.fieldVisits)) and player.fieldVisits or nil,
        findRolls = player.findRolls, -- the count a find's blessing roll is seeded on (Player.grantItem)
        -- Rift quests (models/rift_quest.lua): the Gate's board, each house's completed count, and the
        -- deepest guardian ever beaten (a posting's floor reaches one past it).
        questBoard = require("models.rift_quest").snapshotBoard(player.questBoard),
        questsDone = next(player.questsDone or {}) and player.questsDone or nil,
        deepestStair = (player.deepestStair or 0) > 0 and player.deepestStair or nil,
        ngPlus = ngPlus,
        campaignsFinished = campaignsFinished,
        day = day,
        body = player.body, -- the created avatar's body (1/2); nil before character creation
        name = player.name, -- the name typed at creation (also on the avatar instance)
        -- Who this player is to other players (Player.authorId). Persisted rather than re-minted,
        -- or every load would look like a new person and a player could be matched against the
        -- build their own previous session published. Nil on a save that never needed one.
        authorId = player.authorId,
        completedQuests = completedQuests,
        bounties = bounties, -- postings in hand, as { bountyId = count }
        -- ERRANDS TAKEN ON AND NOT YET FINISHED, as { questId = floor } (models/errand.lua). A house
        -- asks for a small piece of work before it opens the next rung of its shelf, and the floor is
        -- stored beside the id because the shop has to be able to say WHERE to go -- an errand whose
        -- location the player has to remember is a chore rather than a piece of work.
        --
        -- Purely additive, so Save.VERSION does not move: an older save restores having taken none on.
        errands = player.errands,
        -- ...AND THE ONES THIS COMPANY LOST A FIGHT OVER, as a set of ids (models/errand.lua's
        -- Errand.fail). An errand pays a bonus the first time it is cleared and failing it once spends
        -- that bonus for good, so the mark has to outlive the descent it was earned in -- a company that
        -- surfaces and comes back must not find the purse waiting for it again.
        --
        -- Purely additive, so Save.VERSION does not move: an older save restores having failed none, which
        -- is a company still owed every bonus it has not yet collected.
        errandsFailed = player.errandsFailed,
        -- THE HIRING PURSE (models/voucher.lua). Four fields, and all four are on the PROFILE rather than
        -- on a run for the same reason: a run ends, the town does not, and a voucher earned on floor six
        -- is the reward for having gone to floor six.
        --
        --   vouchers    HOW MANY tokens are held, as a plain count. It was a list of `{ floor = n }`
        --               while tokens carried a grade; they do not (models/voucher.lua), so there is
        --               nothing to tell one from another and nothing to keep a list of.
        --   bonds       { [charId] = duplicates taken }, which is the level that body's bound relic
        --               stands at (Summon.relicLevel). Keyed by ID rather than by roster instance, the
        --               same call `injuries` makes and for the same reason: the id survives the roster
        --               being rebuilt out of this file.
        --   pulls       how many vouchers have been spent, ever. Half of the pull seed -- see
        --               Voucher.peek for why a pull is seeded differently to everything else in the game.
        --   pullSalt    the other half, minted once per profile so two playthroughs do not deal the
        --               same sequence.
        --
        -- `pity` rides beside them (Summon.PITY) and `staked` survives as a BOOLEAN -- it used to be the
        -- list of bodies the sponsor had put in the hall, and it is now just "has her voucher been
        -- planted". `riggedPull` is the name that voucher calls, and it is spent by the pull that reads
        -- it.
        --
        -- Purely additive, so Save.VERSION does not move: an older save restores with an empty purse and
        -- no bonds, which is a company that has never pulled -- and its retired `declined` list is
        -- simply not read, which drops it on the next write.
        vouchers = player.vouchers,
        bonds = player.bonds,
        pulls = player.pulls,
        pullSalt = player.pullSalt,
        pity = player.pity,
        staked = player.staked == true or nil,
        riggedPull = player.riggedPull,
        -- STANDING WITH EACH HOUSE, as { [vendorId] = circles cleared }, and the deepest floor ever
        -- reached. What the descent USED to bank in place of what a completed quest banks: the shelf
        -- reads the first through Quest.sponsorProgress, and the second levelled the company. Both are
        -- inert now -- a descent is a separate mode and banks nothing (models/descent.lua's
        -- Descent.account) -- and both are still written because a save carries the whole shape and an
        -- older one still holds real numbers here. Purely additive, so Save.VERSION does not
        -- move -- an older save restores with no standing and a deepest of zero, which reads as a
        -- company that has never gone down, which is exactly what it is.
        standing = standing,
        deepest = player.deepest or 0,
        -- What each body is still carrying from a fight it went down in, as { [charId] = count }
        -- (models/injury.lua). Persisted rather than derived because a save can be written mid-dive:
        -- the ledger no longer outlives the expedition -- the surface clears it -- but it very much
        -- outlives the app being closed on floor nine, and a resume that handed the company back whole
        -- would make quitting the cheapest bandage in the game.
        injuries = injuries,
        avatarBonds = avatarBonds,
        -- ...and whether anybody ever has been (models/injury.lua's Injury.everInjured), which the ledger
        -- above stops being able to answer the moment the company walks up the stair. What reads it is
        -- the one-time coach that teaches the mark. Purely additive, so Save.VERSION does not move: an
        -- older save restores unmarked, and the first injury taken after loading writes it.
        injured = player.injured or nil,
        -- ...and the SECOND one-way mark, which arms the second coach line: has anybody ever taken an
        -- injury that carries a BADGE rather than a band (models/injury.lua's Injury.everBadged). Its
        -- own field for the reason `injured` has one -- two one-time lessons need two ledgers, or the
        -- second is spent on the first injury, which is scripted and has no badge.
        injuredBadge = player.injuredBadge or nil,
        -- ...and the same one-way mark for the OTHER thing the Cathedral fixes: whether anything this
        -- company owns has ever been hexed (models/curse.lua's Curse.everCursed). It gates the rite's
        -- line on the desk, and it has to be sticky for the reason Injury.everInjured is -- a door that
        -- vanished the moment the last curse was lifted would take the room away at exactly the instant
        -- the player finished learning what it was for. Additive: Save.VERSION does not move, and an
        -- older save restores having never been cursed, which is true of it.
        cursed = player.cursed or nil,
        -- WHAT THE PRIESTS ARE HOLDING (Curse.rites): pieces committed to the free rite, each with the
        -- trips it still has to serve. Persisted rather than derived, and it has to be -- these items
        -- are in NO grid and in NO stash while the rite runs, so this list is the only place they exist.
        -- Losing it would delete the player's gear, which is the one thing a curse system must never do.
        rites = rites,
        -- ...and whether this company has ever come back up the stair early. The same shape and the
        -- same reason as `injured` above: a one-way mark rather than a ledger reading, because
        -- Iselle's tally falls back to nought the moment they descend again and the readout it gates
        -- must not come off the plaza the morning after it was earned (models/descent.lua).
        climbedOut = player.climbedOut or nil,
        tallyTaught = player.tallyTaught or nil, -- ...and whether she has explained it. See Descent.tallyTaught.
        -- ...and whether the stair has ever been taken, which is what spends the Rift's own first-visit
        -- coaching (states/gate.lua's bubble on the descend row). Same one-way shape: without it here, a
        -- player who quits on floor one is taught the button again on the way back up.
        gateCoached = player.gateCoached or nil,
        -- ...and whether the window explaining Tactics and Auto has been read. It is TWO gates now, not
        -- one: this mark is what puts the Auto button on the board (Descent.autoUnlocked), and the tab
        -- that opens the window rides on `returnedToCity` below plus `deepest`, which is already here.
        tacticsTaught = player.tacticsTaught or nil,
        -- ...and whether the first outgrown fight has introduced Auto (models/auto_intro.lua). One-way, like
        -- the marks around it; one of the three ways Descent.autoUnlocked opens.
        autoIntroduced = player.autoIntroduced or nil,
        -- ...and whether this company has ever walked into the city with a trip behind it, which is the
        -- half of the Tactics gate no other field can answer (Descent.returnedToCity). Same one-way
        -- shape as the marks around it, and purely additive: an older save restores unmarked and its
        -- next hub visit stamps it -- which, for a company with any depth at all, is the very next
        -- screen.
        returnedToCity = player.returnedToCity or nil,
        -- ...and whether the window explaining the Roll has been read (Descent.classesTaught). No
        -- unlock rides beside this one: the Classes tab is on the strip from the first morning.
        classesTaught = player.classesTaught or nil,
        -- ...and whether the window explaining what a relic IS has been read (Descent.relicsTaught).
        -- It rides on the PLAYER for the reason the marks above it do, and the reason bites harder
        -- here: the thing it teaches about lives on the run, and the run does not survive the stair --
        -- so a mark kept beside the relics would be spent again every expedition.
        relicsTaught = player.relicsTaught or nil,
        -- WHICH FIGHTS THE LAST RUN MET, per floor (Descent.closeRunFights), so the next run's pool can
        -- leave them out (Descent.skipLastRun). Nil until a run has ended having met one. Additive.
        lastRunFights = player.lastRunFights or nil,
        -- ...and whether they have ever walked into the city at all, which is what puts the Roll tab on
        -- the strip in the first place (Descent.classesUnlocked). Saved rather than derived because a
        -- save is loaded straight back onto the leg it was written on, where the panel opens with no
        -- town in sight.
        --
        -- WRITTEN AS A BOOLEAN rather than elided when false, unlike every mark above it. A save CAN be
        -- written before the city -- closing the Loadout panel on the flight leg writes one -- so
        -- "absent" and "false" are different companies here, and only an explicit false says which.
        -- Still purely additive, so Save.VERSION does not move; see the reader for the older save.
        cityReached = player.cityReached == true,
        -- ...AND THE OTHER HALF OF THE SAME GATE. The Roll opens at the Champion as well as at the
        -- city (Descent.classesUnlocked), and a save written on the walk between the two -- which is
        -- exactly where this leg now leaves the player standing -- has to carry it or the tab the
        -- coach just pointed at is gone on resume. Elided when false: unlike `cityReached` there is no
        -- older save to tell apart from a fresh one, so absent and false mean the same thing.
        classesOpen = player.classesOpen or nil,
        -- ROWAN'S RECOMMENDATION, owed and then spent (Class.pickOwed): the avatar's free first class,
        -- and which one it was -- the shelf the city schedule opens first (models/offer.lua).
        classPick = player.classPick or nil,
        firstClass = player.firstClass,
        -- WHERE ACT 0 STANDS, as the index of the prologue beat being played (states/prologue.lua). The
        -- prologue is a sequence held in memory, and a save written partway through it -- every fight
        -- on the floor-one leg writes one -- used to load straight into the city, past the beats still
        -- owed and off the board the company was standing on. Present only while the prologue is under
        -- way; prologue.next clears it on the way into the hub. Purely additive.
        prologueBeat = player.prologueBeat,
        -- ...AND THE TALLY ITSELF, which used to ride on the run (models/descent.lua's snapshot) and now
        -- rides here beside the mark that gates its readout. The note above is the reason it had to move:
        -- it said the tally "falls back to nought the moment they descend again", which was survivable
        -- while a run outlived every climb-out and is not survivable at all once a descent resets. The
        -- state of the rift is the company's, not one expedition's -- see Descent.count.
        --
        -- Purely additive, so Save.VERSION does not move: an older save has no `count` here and its
        -- reader carries the run's forward instead (Save.restore).
        count = (player.count or 0) > 0 and player.count or nil,
        -- WHAT THE COMPANY LEFT DOWN THERE, in rifts that have since closed. Nothing strands a pile any
        -- more -- the whole pile system is deleted with the wipe penalty that made it -- but this is
        -- still copied through so that a save written before the deletion is not quietly rewritten
        -- without its list on the next autosave. New players simply never have one.
        lostPacks = (function()
            local out = {}
            for i, d in ipairs(player.lostPacks or {}) do
                out[i] = { id = d.id, floor = d.floor, count = d.count, items = d.items,
                           guard = d.guard, guardIds = d.guardIds }
            end
            return #out > 0 and out or nil
        end)(),
        -- The supper bought at the Cafe and not yet eaten through (models/meal.lua) -- a bare meal id,
        -- nil when nobody has ordered. Purely additive, so Save.VERSION deliberately does NOT move: an
        -- older save loads with no meal held, which reads as a company that has not been to the counter
        -- yet, which is exactly what it is.
        meal = player.meal,
        -- THE HIRING BOARD (models/hire.lua): this homecoming's three strangers, stamped once and kept so
        -- a reload never re-deals them. Each offer is its id (which re-derives the whole stranger), the
        -- gift a gifted one carries, and whether it has been taken. Purely additive: an older save loads
        -- with no board, and the next visit to the Lodge deals one.
        hireBoard = player.hireBoard and {
            trip = player.hireBoard.trip,
            offers = (function()
                local out = {}
                for i, o in ipairs(player.hireBoard.offers or {}) do
                    out[i] = { id = o.id, gift = o.gift, hired = o.hired and true or nil }
                end
                return out
            end)(),
        } or nil,
        recipes = recipes,
        visitedVendors = visitedVendors,
        found = found,
        met = met,
        announcedDisciplines = announcedDisciplines,
        classesTaken = classesTaken,
        elitesBeaten = elitesBeaten,
        opened = player.opened, -- the city ledger (models/offer.lua): a room opened by an event stays open
        flags = flags,
        -- AVARITIA'S HOARD (models/hoard.lua): heaps carried out of her treasury, trips in, the Shrine
        -- broken. Elided while untouched, so a save that never reached her floor carries nothing.
        greedHoard = player.greedHoard and {
            taken = player.greedHoard.taken or 0,
            alarm = player.greedHoard.alarm or 0,
            shrine = player.greedHoard.shrine and true or nil,
        } or nil,
        -- THE MAW (models/maw.lua): how many times it has been fed, which is what its price climbs on. Elided
        -- while untouched.
        gluttonyMaw = player.gluttonyMaw and { fed = player.gluttonyMaw.fed or 0 } or nil,
        -- ENVY'S FACELESS, SLICE A: THE SAVE REMEMBERS (models/stolen_faces.lua). Keyed by a Faceless Assassin's
        -- blueprint id, the roster ids of the companions it has downed -- in its hand the next time it is met.
        -- Elided while empty.
        facesTaken = (function()
            local src = player.facesTaken
            if type(src) ~= "table" or not next(src) then return nil end
            local out = {}
            for keeper, ids in pairs(src) do
                local list = {}
                for _, id in ipairs(ids) do if type(id) == "string" then list[#list + 1] = id end end
                if #list > 0 then out[keeper] = list end
            end
            return next(out) and out or nil
        end)(),
        newItems = newItems,
        -- THE COUNTER WATERMARK: which classes' racks the market has already announced
        -- (Market.markOpened). Without it a load re-announces every blade the company has ever
        -- earned, which is a dot that means nothing on the morning it matters most. Purely
        -- additive -- absent on an older save, which reads as "nothing announced yet" and is
        -- absorbed by the next call. (`shelfRung` stood here and watermarked class LEVELS, which
        -- stopped meaning anything when a rung stopped putting a named ware on the counter.)
        marketRacks = player.marketRacks and next(player.marketRacks) and player.marketRacks or nil,
        -- WHAT IS ALREADY OFF TODAY'S RACK (Market.recordSold). One each of the three rolled rows per
        -- day, so which of them this company has taken has to outlive a save -- otherwise a player who
        -- quits and comes back finds the day's news all back on the counter, which is the reopen-until-
        -- it-says-yes lever the deterministic roll exists to close. Written with its day, so a record
        -- that is not today's is inert rather than wrong. Purely additive: absent on an older save,
        -- which reads as a company that has bought nothing today.
        marketSold = (function()
            local rec = player.marketSold
            if not (rec and rec.day) then return nil end
            local ids = nil
            for id, taken in pairs(rec.ids or {}) do
                if taken then ids = ids or {}; ids[id] = true end
            end
            return ids and { day = rec.day, ids = ids } or nil
        end)(),
        newStock = newStock,
        lastDeployed = lastDeployed,
        roster = roster,
        stash = stash,
        -- THE PACK, nil when it is empty -- the `floors` rule at the foot of this table, and for its
        -- reason: a company that has never packed a bag should not carry the field at all. Purely
        -- additive, so Save.VERSION does not move.
        pack = next(pack) and pack or nil,
        touchstoneShelf = touchstoneShelf,
        -- THE DESCENT THIS COMPANY IS IN THE MIDDLE OF (models/descent.lua). The floor stack, the
        -- shuffled circles, every board it has mapped and whatever it dropped down there. Nil until the
        -- sponsor sends them down, and written through Descent.snapshot rather than raw because a run
        -- holds live grids that Save.encode would refuse.
        --
        -- Purely additive, so Save.VERSION does not move: an older save restores having never gone down,
        -- which is what it is.
        descentRun = player.descentRun
            and require("models.descent").snapshot(player.descentRun) or nil,
        -- (No `floors` and no `stranded`: the map book and the hires stranded with a carrier went with
        -- the persistent rift on 2026-10-24. A run keeps its own boards inside `descentRun` above, and
        -- an older save's two fields are ignored on load -- see Save.restore.)
    }
end

-- ---------------------------------------------------------------------------
-- Restore: plain data -> live player
-- ---------------------------------------------------------------------------

-- An id that vanished from data/ (a removed item, a renamed character) must not crash a
-- load. Unknown ids are dropped and the rest of the save survives.
local function known(defs, id)
    return id ~= nil and defs[id] ~= nil
end

-- One item snapshot -> one live instance. Every restore path goes through here so that a SEALED piece
-- cannot come back read: rehydrating a husk through Item.instantiate would hand the player the true
-- name, the true stats and the " +n" for free, which is the whole feature undone by a load.
--
-- `models.identify` is required lazily rather than at the top of the file, and that is a cycle rather
-- than a style choice: identify -> player -> save. Same reason models/building.lua reaches for Errand
-- and Injury inside its own functions.
--
-- A blueprint that stopped being sealable since the save was written (its type changed, it became bound,
-- its price was removed) restores READ rather than vanishing. Identify.sealed answers nil there, and
-- losing the piece would be worse than revealing it -- the player still owns a thing they went and found.
local function restoreItem(itemSnap)
    -- A MATERIAL STACK (models/material.lua): an id and a count, nothing else to restore.
    if Material.defs[itemSnap.id] then
        return Material.instantiate(itemSnap.id, itemSnap.quantity)
    end
    if (itemSnap.unidentified or 0) > 0 then
        local Identify = require("models.identify")
        -- The hex rides in as a fourth argument rather than being re-rolled, for the same reason the
        -- LEVEL does: a husk's contents are decided when it is sealed, and a seal whose answer changed
        -- every time the game was loaded would be a save the player could re-roll by quitting.
        local husk = Identify.sealed(itemSnap.id, itemSnap.unidentified, itemSnap.level, itemSnap.curse)
        if husk then return husk end
    end
    local item = Item.instantiate(itemSnap.id, itemSnap.quantity, itemSnap.level)
    -- ...and the wear it came back with. Absent on a fresh piece and on every save written before
    -- durability existed, both of which read as "unworn" -- which is what they are.
    if item and itemSnap.durability ~= nil and item.durability ~= nil then
        item.durability = math.max(0, math.min(itemSnap.durability, Item.durabilityMax(item) or 0))
    end
    -- ...AND THE HEX (models/curse.lua). Restored through the model rather than by assignment, so an id
    -- whose blueprint has since been deleted is refused here instead of riding a live grid as a curse
    -- nothing can read or lift -- and so is one on a piece whose TYPE stopped being cursable under it.
    --
    -- THE SAVE IS AUTHORITATIVE, WHICH IS WHY THE LIFT COMES FIRST AND UNCONDITIONALLY. A blueprint may
    -- be born hexed, so Item.instantiate has just stamped one on; without this line a born-cursed piece
    -- the player PAID to have cleansed would walk back out of the Cathedral cursed again on the next
    -- load, and there would be no field in the file that could say otherwise. Clearing first and
    -- re-applying only what was written makes "no `curse` in the snapshot" mean what it says.
    if item then
        require("models.curse").lift(item)
        if type(itemSnap.curse) == "string" then
            require("models.curse").afflict(item, itemSnap.curse)
        end
    end
    if item and type(itemSnap.blessing) == "string" and require("models.blessing").defs[itemSnap.blessing] then
        item.blessing = itemSnap.blessing
    end
    -- ...and a Trophy Cord's count of kinds taken this trip (see snapshotItem).
    if item and type(itemSnap.trophies) == "table" then
        item.trophies = {}
        for _, id in ipairs(itemSnap.trophies) do
            if type(id) == "string" then item.trophies[id] = true end
        end
    end
    return item
end

local function restoreCharacter(snap)
    -- Fold a pre-merge save's two tallies into the one ledger before anything reads them.
    migrateLedger(snap)

    -- Pass the saved progression through instantiate, which re-bakes the accumulated growth onto the
    -- base stats (max for resource pools) so the character loads at its full leveled power.
    local char = Character.instantiate(snap.id, {
        level = snap.level,
        growth = snap.growth,
        growthCarry = snap.growthCarry,
        -- `snap.job` is the field's old name, read for saves written before it was one word with the
        -- rest of the game (the screen that sets it calls it a class, so the file does too).
        declaredClass = snap.declaredClass or snap.job,
        technique = snap.technique,
        techniqueSpent = snap.techniqueSpent,
        techniqueAtLevel = snap.techniqueAtLevel,
        race = snap.race,
    })

    -- Experience toward the next level, restored onto the body rather than passed through instantiate:
    -- it is a plain counter that nothing about building a character depends on (models/experience.lua
    -- derives the level from it, and the level is already snapshotted), so there is no reason to widen
    -- Character.instantiate's contract for it.
    if snap.xp and snap.xp > 0 then char.xp = snap.xp end

    -- The bond mark, restored beside the growth it accounts for. Absent on a save from before the hall
    -- dealt this way, which reads as a body carrying no bond growth -- exactly right for one that has
    -- never been pulled twice.
    if snap.bonded and snap.bonded > 0 then char.bonded = snap.bonded end

    -- instantiate() seeds the grid from the blueprint's startingItems; the save owns the
    -- grid, so clear it and lay the saved items back into their exact cells.
    char.inventory = {}
    for cell, itemSnap in pairs(snap.inventory or {}) do
        if known(Item.defs, itemSnap.id) then
            char.inventory[tonumber(cell)] = restoreItem(itemSnap)
        end
    end
    -- Re-seat any bound signature relics in their authored cells. A current save already has them (at
    -- their upgraded level, preserved); a save predating a relic gets it restored. See Character.ensureBoundItems.
    Character.ensureBoundItems(char)
    -- nil on a save that never pinned one = the auto pick. Fall back to the legacy defaultWeaponSlot
    -- key so a save from before the default-weapon -> default-action rename keeps its pin.
    char.defaultActionSlot = snap.defaultActionSlot or snap.defaultWeaponSlot
    -- A saved custom display name (the created avatar's) overrides the blueprint name instantiate set.
    if snap.name then char.name = snap.name end

    -- Player-authored tactics. `archetype` is stored as `false` when the player cleared a blueprint's
    -- archetype back to the default, which has to be distinguishable from "not saved" -- so the
    -- absent case leaves whatever instantiate derived, and the explicit false clears it.
    if snap.aiRules then char.aiRules = snap.aiRules end
    if snap.archetype ~= nil then char.archetype = snap.archetype or nil end
    if snap.autoBattle then char.autoBattle = true end

    -- The unlock ledger, deeds and root gifts (see snapshotCharacter). An unknown class id is dropped
    -- like any other stale reference; the body is then grandfathered into the class it stands in.
    local Class = require("models.class")
    for id, on in pairs(snap.unlocked or {}) do
        if on and Class.defs[id] then
            char.unlocked = char.unlocked or {}
            char.unlocked[id] = true
        end
    end
    for key, n in pairs(snap.deeds or {}) do
        if type(n) == "number" and n > 0 then
            char.deeds = char.deeds or {}
            char.deeds[key] = n
        end
    end
    for id, on in pairs(snap.giftsTaken or {}) do
        if on then
            char.giftsTaken = char.giftsTaken or {}
            char.giftsTaken[id] = true
        end
    end
    Class.grandfather(char)
    return char
end

-- Shared with models/build.lua, which freezes a party and its authored tactics for someone else to
-- fight (see that module's header). A build is the same question this file already answers -- what
-- of a character is worth writing down, and how does it come back -- so it reuses these rather than
-- keeping a second opinion about it. Two definitions of "a character on disk" would drift, and the
-- one that drifted would be the one nobody tested.
Save.snapshotCharacter = snapshotCharacter
Save.restoreCharacter = restoreCharacter
-- ...and the same for a single ITEM. What a company that wiped leaves behind is everything it was
-- carrying, dropped on the tile it fell on (models/descent.lua's `drops`), and a cell cannot hold live
-- instances -- Save.encode raises on the userdata an instance can carry. Rehydrated through
-- Item.instantiate, which re-bakes the forge level from the blueprint like every other restore.
Save.snapshotItem = snapshotItem
-- ...and the way BACK, which is not Item.instantiate and must not be mistaken for it. A husk carries
-- `unidentified` and rebuilds through Identify.sealed; an id and a level alone cannot reconstruct one,
-- and instantiate's second argument is the QUANTITY rather than the level, so hand-rolling this in a
-- caller gets a plain item at quantity-n instead of a sealed piece. The deleted pile system did exactly
-- that (`Item.instantiate(snap.id, snap.level)`), which is why it is exported now rather than copied:
-- models/descent.lua's Descent.takePack is the second caller and there will be more.
Save.restoreItem = restoreItem
Save.encode = encode
Save.decode = decode
Save.known = known

-- The body of a file written into the SAVE DIRECTORY, and the one place that decides whether such a
-- file is pretty-printed. A dev build keeps the indentation: a save is a plain Lua table, and reading
-- one -- or hand-editing it to stand up a bug on day nine with 4000 gold -- is how a good deal of the
-- content work gets done. A release build has nobody to read it and two thirds of its bytes are pad.
--
-- Both save-directory writers go through here (Save.write, and models/draft_run.lua), so the flavours
-- cannot drift apart. A caller that is NOT writing a save -- the state hash, a netplay envelope, a
-- shared build string -- calls Save.encode instead and always gets the stable form.
function Save.encodeFile(data)
    return encode(data, 0, not Debug.enabled)
end

-- WILL THIS SNAPSHOT LOAD? One predicate, shared by the loader below and by the slot list that
-- offers a save to be loaded (Save.slots), because the two disagreeing is the worst failure this
-- system has: a save the list shows and the loader refuses gets clicked, comes back nil, and the
-- caller starts a FRESH player stamped with that slot -- which then overwrites the save on its first
-- write. A row that cannot be loaded must not be a row.
function Save.loadable(snap)
    return type(snap) == "table" and snap.version == Save.VERSION
end

-- Rebuild mutable player state from a snapshot. Returns nil if the snapshot is unusable
-- (wrong version, malformed), letting the caller fall back to a fresh game.
function Save.restore(snap)
    if not Save.loadable(snap) then return nil end

    local roster = {}
    for _, charSnap in ipairs(snap.roster or {}) do
        if known(Character.defs, charSnap.id) then
            roster[#roster + 1] = restoreCharacter(charSnap)
        end
    end
    if #roster == 0 then return nil end -- nothing left to play with

    -- `snap.party` (an older save's marching subset) is deliberately not read: the roster is the
    -- company now, so a save made when it was a subset loads with everyone marching -- which is what
    -- the game would have done with them anyway.

    local stash = {}
    for _, itemSnap in ipairs(snap.stash or {}) do
        if known(Item.defs, itemSnap.id) or known(Material.defs, itemSnap.id) then
            stash[#stash + 1] = restoreItem(itemSnap)
        end
    end

    -- The pack, on the same path and behind the same id guard: a piece whose blueprint left the game
    -- drops out of the bag rather than crashing the load, exactly as one on the shelf does. An older
    -- save carries no `pack` at all and restores with an empty one -- a company that walked in with
    -- only its grids, which is true of every save written before the bag existed.
    local pack = {}
    for _, itemSnap in ipairs(snap.pack or {}) do
        if known(Item.defs, itemSnap.id) or known(Material.defs, itemSnap.id) then
            pack[#pack + 1] = restoreItem(itemSnap)
        end
    end

    -- The Touchstone's shelf: pieces sold unnamed and still buyable back (models/identify.lua). Same
    -- restore path as the stash, so a shelved husk comes back sealed rather than in the clear, and the
    -- same id guard, so a piece whose blueprint left the game drops instead of crashing the load.
    local touchstoneShelf = {}
    for _, itemSnap in ipairs(snap.touchstoneShelf or {}) do
        if known(Item.defs, itemSnap.id) then
            touchstoneShelf[#touchstoneShelf + 1] = restoreItem(itemSnap)
        end
    end

    -- The Cathedral's altar: pieces committed to the free rite, each still owing trips (models/curse.lua).
    -- Same restore path and same id guard as the two lists above -- a piece whose blueprint left the game
    -- drops rather than crashing the load, which is the right answer even here: there is nothing to hand
    -- back, and a save that will not open is worse than an item that no longer exists.
    --
    -- `left` IS CLAMPED TO AT LEAST ONE. A zero would be a rite that has already come due and never
    -- ticked, which is a piece sitting on the altar that no descent can ever return -- so a hand-edited
    -- or corrupted entry costs the player one more trip rather than the item.
    local rites = {}
    for _, entry in ipairs(snap.rites or {}) do
        if entry and entry.item and known(Item.defs, entry.item.id) then
            local item = restoreItem(entry.item)
            if item then
                rites[#rites + 1] = { item = item, left = math.max(1, tonumber(entry.left) or 1) }
            end
        end
    end

    local standing = {}
    for vendorId, n in pairs(snap.standing or {}) do
        -- A house that no longer exists in data is dropped rather than restored, the same rule every
        -- other id-keyed table here follows: a stale vendor would otherwise hold standing nothing can
        -- ever spend and no shop can ever show.
        if require("models.vendor").get(vendorId) then standing[vendorId] = tonumber(n) or 0 end
    end
    -- A character blueprint that vanished from data drops its injuries with it, the same rule the
    -- standing above follows: nothing should carry an injury that no body can be mended of.
    --
    -- AND AN OLD SAVE'S COUNT BECOMES THAT MANY BLOOD LOSS. Before 2026-09-22 a body's row was a number
    -- and every injury was the same injury: 15% of the health pool, no badge. data/injuries/blood_loss
    -- IS that injury, kept whole as one kind of seven, so three becomes three Blood Loss and the company
    -- comes out of the load screen reserved exactly as deep as it went in.
    --
    -- NOT RE-ROLLED, deliberately. Dealing the seven across an existing ledger would be honest about the
    -- new system and dishonest about the save: a body that was 45% short would come back with a broken
    -- leg it never got, and the player would watch their company change while a progress bar filled.
    -- A conversion says what the old number MEANT; it does not re-play the trips that wrote it.
    --
    -- An unknown id is dropped the same way an unknown body is -- a blueprint deleted from
    -- data/injuries/ must not leave a row nothing can name, price or mend.
    -- The avatar's bonds, filtered against blueprints like everything else keyed by a body. A rank that
    -- is not one of Bond.RANKS is dropped back to the points, which re-earn it.
    local avatarBonds = {}
    do
        local Bond = require("models.bond")
        for charId, e in pairs(snap.avatarBonds or {}) do
            local points = type(e) == "table" and math.floor(tonumber(e.points) or 0) or 0
            if points > 0 and require("models.character").defs[charId] then
                avatarBonds[charId] = { points = points,
                    rank = Bond.rankIndex(e.rank) > 0 and e.rank or nil,
                    rankRun = tonumber(e.rankRun) }
            end
        end
    end
    local injuries = {}
    local Injury = require("models.injury")
    -- `snap.wounds` is the pre-rename key and is read here rather than migrated away: the field was
    -- renamed with the mechanic on 2026-09-22, and a save written the day before must not quietly lose
    -- every bone the company was carrying. Same fallback, same line, for `injured` below.
    for charId, row in pairs(snap.injuries or snap.wounds or {}) do
        if require("models.character").defs[charId] then
            if type(row) == "table" then
                local list = {}
                for _, id in ipairs(row) do
                    if Injury.defs[id] then list[#list + 1] = id end
                end
                if #list > 0 then injuries[charId] = list end
            else
                local n = tonumber(row) or 0
                if n > 0 then
                    local list = {}
                    for _ = 1, n do list[#list + 1] = "injury_blood_loss" end
                    injuries[charId] = list
                end
            end
        end
    end
    -- (An older save's `atInn` -- who was lying in a bed at the Inn -- is read past and dropped. The
    -- building is gone and no body is ever lodged, so restoring the table would only carry a fact
    -- nothing can act on.)
    -- The hiring purse (models/voucher.lua). Vouchers carry one number and are rebuilt rather than
    -- copied through, so a hand-edited save cannot put a table in the list; bonds are filtered against
    -- the blueprints exactly as injuries are one block up.
    -- THE PURSE IS A COUNT, and a save written while it was a LIST of graded tokens folds into one:
    -- however many tickets it was holding is however many it still holds. Reading the old shape here
    -- rather than bumping Save.VERSION keeps every other field on that save loadable, which is the same
    -- call the `staked` list-to-boolean fold below makes.
    local vouchers = 0
    if type(snap.vouchers) == "table" then
        for _ in ipairs(snap.vouchers) do vouchers = vouchers + 1 end
    else
        vouchers = math.max(0, math.floor(tonumber(snap.vouchers) or 0))
    end
    local bonds = {}
    for charId, n in pairs(snap.bonds or {}) do
        if require("models.character").defs[charId] and (tonumber(n) or 0) > 0 then
            bonds[charId] = math.floor(tonumber(n))
        end
    end
    local completedQuests = {}
    for questId in pairs(snap.completedQuests or {}) do completedQuests[questId] = true end

    -- Postings in hand. An id that has left the data since the save is DROPPED rather than kept,
    -- like every other id restored here: a board row for a bounty nobody wrote cannot be taken.
    local bounties = {}
    for id, n in pairs(snap.bounties or {}) do
        if type(n) == "number" and n > 0 and known(require("models.bounty").defs, id) then
            bounties[id] = n
        end
    end

    -- A SAVE FROM BEFORE MATERIALS TOOK SLOTS carries them as a bare `{ [id] = count }`. Folded onto the
    -- shelf as stacks, topping up any already there, in id order so a load always lays them out the same
    -- way. An id no longer in data/ (a removed tier) is dropped, like every other id.
    local legacyIds = {}
    for id, count in pairs(snap.materials or {}) do
        if known(Material.defs, id) and type(count) == "number" and count > 0 then
            legacyIds[#legacyIds + 1] = id
        end
    end
    table.sort(legacyIds)
    for _, id in ipairs(legacyIds) do
        local left = math.floor(snap.materials[id])
        for _, existing in ipairs(stash) do
            if existing.id == id and existing.type == "material" then
                local moved = math.min(left, Material.MAX_STACK - (existing.quantity or 1))
                if moved > 0 then
                    existing.quantity = (existing.quantity or 1) + moved
                    left = left - moved
                end
            end
        end
        while left > 0 do
            local stack = Material.instantiate(id, left)
            stash[#stash + 1] = stack
            left = left - stack.quantity
        end
    end

    -- Recipe tiers for items that still exist in data/ (a removed consumable drops its tier).
    local recipes = {}
    for id, level in pairs(snap.recipes or {}) do
        if known(Item.defs, id) and level and level > 0 then recipes[id] = level end
    end

    -- Visited-vendor flags (states/hub.lua's first-visit intros). A plain id set; nil on a save from
    -- before this existed, which loads as empty -- its shops greet the player once, no harm done.
    local visitedVendors = {}
    for vendorId, seen in pairs(snap.visitedVendors or {}) do
        if seen then visitedVendors[vendorId] = true end
    end

    -- The discovery ledger. Filtered through `known` like every other id set: an item deleted from
    -- data/ drops out of the ledger rather than leaving a shelf trying to price a blueprint that is
    -- not there. Nil on an older save, which loads as a company that has discovered nothing.
    local found = {}
    for itemId, seen in pairs(snap.found or {}) do
        if known(Item.defs, itemId) and seen then found[itemId] = true end
    end

    -- THE BESTIARY (models/bestiary.lua): which bodies this company has fought. Filtered through
    -- `known` like every id set here, so a character deleted from data/ drops out rather than leaving
    -- an entry the book cannot draw. Nil on an older save, which loads as a company that has met
    -- nothing -- and fills in again on its next fight.
    local met = {}
    for charId, seen in pairs(snap.met or {}) do
        if known(require("models.character").defs, charId) and seen then met[charId] = true end
    end

    -- Class-unlocked announcement flags (states/hub.lua). Same shape and same forgiving default:
    -- nil on an older save loads empty, so an already-unlocked discipline simply announces once more.
    local announcedDisciplines = {}
    for classId, seen in pairs(snap.announcedDisciplines or {}) do
        if seen then announcedDisciplines[classId] = true end
    end

    local classesTaken = {}
    for classId, taken in pairs(snap.classesTaken or {}) do
        if taken then classesTaken[classId] = true end
    end

    -- Elites beaten (the seal ledger). Kept unfiltered, like the flags: a deleted encounter id is inert.
    local elitesBeaten = {}
    for encId, beaten in pairs(snap.elitesBeaten or {}) do
        if beaten and type(encId) == "string" then elitesBeaten[encId] = true end
    end

    -- Story flags. Deliberately NOT filtered against any registry, unlike the id sets around it: a flag
    -- is a record that something was answered, not a pointer at a blueprint, and there is nothing to
    -- check it against. An orphaned flag whose scene was deleted is inert -- no `when` asks for it.
    local flags = {}
    for flagId, set in pairs(snap.flags or {}) do
        if set and type(flagId) == "string" then flags[flagId] = true end
    end

    -- The red-dot ledgers (Player.markNew). An id no longer in data/ is dropped like every other, so a
    -- removed item cannot leave a dot on nothing.
    local newItems, newStock = {}, {}
    for itemId, unseen in pairs(snap.newItems or {}) do
        if unseen and known(Item.defs, itemId) then newItems[itemId] = true end
    end
    for itemId, unseen in pairs(snap.newStock or {}) do
        if unseen and known(Item.defs, itemId) then newStock[itemId] = true end
    end

    -- Who was fielded last battle, by charId. An id no longer on the roster is harmless -- the
    -- deployment phase only ever asks about a live company member -- so it is kept as-is rather than
    -- filtered, the same forgiving default the flags above take.
    local lastDeployed = {}
    for _, id in ipairs(snap.lastDeployed or {}) do
        if type(id) == "string" then lastDeployed[#lastDeployed + 1] = id end
    end

    -- The active overworld run, rehydrated into a resume descriptor (or nil when there is none, or it is
    -- unreadable). states/menu.lua's Continue enters states.game with it; anything else drops the player at
    -- the hub. Kept separate from `activeRun` (the LIVE grid+map builder states/game.lua parks while playing)
    -- so the two never collide -- this one is consumed once, on resume.
    local resumeRun = snap.run and Save.restoreRun(snap.run) or nil

    -- GOLD IS A STACK IN THE STASH (2026-11-24): `gold` here is folded onto it, or dropped when the
    -- stash already carries the stack (Player.bindGold), and the player is bound to the view on return.
    local restored = {
        gold = snap.gold or 0,
        -- Zero for a save from before the split and for anybody standing in town (models/scrip.lua), and
        -- the two are the same state as far as this is concerned: no expedition open, no run coin.
        prestige = snap.prestige or 1,
        resumeRun = resumeRun,
        -- THE SEED (models/seed.lua). Nil on a save written before seeds existed, which is the one case
        -- that matters here: Seed.base mints one the first time anything asks, so an old save joins the
        -- scheme instead of being told it has no world. Kept as a number rather than defaulted to zero,
        -- because zero is a seed and "no seed yet" is not.
        seed = tonumber(snap.seed),
        runsStarted = tonumber(snap.runsStarted) or 0, -- descents begun this lap; absent means none yet
        -- COUNTED TRIPS (Player.tripsHome). A save from before the split has none and seeds it from
        -- `runsStarted`, which is what the city read until then -- less the run still open, which counts
        -- (or not) on its own homecoming. A save written after it carries the field whenever it is above 0.
        tripsCounted = tonumber(snap.tripsCounted) or math.max(0, (tonumber(snap.runsStarted) or 0)
            - ((type(snap.descentRun) == "table") and 1 or 0)),
        purseTrip = tonumber(snap.purseTrip),
        riftMule = snap.riftMule == true or nil, -- absent: not found yet
        questTier = tonumber(snap.questTier), -- absent: no story tier beaten yet
        questsWon = tonumber(snap.questsWon), -- absent: no quest won yet (company level 1)
        huntLog = type(snap.huntLog) == "table" and snap.huntLog or nil, -- absent: nothing hunted yet
        bossLines = type(snap.bossLines) == "table" and snap.bossLines or nil, -- absent: no general met yet
        doorRuleSeen = snap.doorRuleSeen == true or nil,
        fieldBeaten = tonumber(snap.fieldBeaten) or 0,
        fieldVisits = type(snap.fieldVisits) == "table" and snap.fieldVisits or {},
        findRolls = tonumber(snap.findRolls) or nil,
        questBoard = require("models.rift_quest").restoreBoard(snap.questBoard), -- absent: dealt on first look
        questsDone = require("models.rift_quest").restoreDone(snap.questsDone), -- absent: every house at 0
        deepestStair = tonumber(snap.deepestStair), -- absent: no guardian beaten yet
        -- (`packUpgrades`, the bag steps bought before 2026-11-24, is ignored: the bag has no ceiling.)
        hireBoard = snap.hireBoard and {
            trip = tonumber(snap.hireBoard.trip) or 0,
            offers = snap.hireBoard.offers or {},
        } or nil, -- models/hire.lua; absent until the Lodge's board has been dealt
        ngPlus = snap.ngPlus or 0, -- absent on a save from before New Game+, and on any first run
        campaignsFinished = snap.campaignsFinished or 0, -- absent until the campaign has been beaten once
        day = snap.day or 1, -- the calendar; absent on a fresh save and on any save older than it
        body = snap.body, -- nil for a save made before character creation set it
        name = snap.name,
        authorId = snap.authorId, -- nil on an older save; Player.authorId mints one on demand
        errands = snap.errands or {},
        errandsFailed = snap.errandsFailed or {}, -- ...and whose first-clear bonus is already spent
        -- THE HIRING PURSE. Absent on a save from before the hall dealt this way, and an empty purse
        -- reads as a company that has never pulled -- which is what it is.
        --
        -- `bonds` is filtered against the blueprints the same way `injuries` is, one block up: a character
        -- that vanished from data drops its bonds with it rather than leaving a ledger naming somebody
        -- the game can no longer build.
        --
        -- `staked` was a LIST on an older save (the bodies the sponsor had put in the hall) and is a
        -- boolean now. A truthy table restores as true, which is the honest reading of it: that save's
        -- sponsor had already made good on her clause, so hers is not owed again.
        vouchers = vouchers,
        bonds = bonds,
        pulls = tonumber(snap.pulls) or 0,
        pullSalt = tonumber(snap.pullSalt),
        pity = tonumber(snap.pity) or 0,
        staked = snap.staked ~= nil and snap.staked ~= false,
        riggedPull = known(require("models.character").defs, snap.riggedPull) and snap.riggedPull or nil,
        completedQuests = completedQuests,
        bounties = bounties,          -- ...and a save from before the board holds no postings, which reads as none
        standing = standing,          -- absent on a save from before the descent; an empty table reads the same
        deepest = snap.deepest or 0,  -- ...and a company that has never been down has no record to beat
        injuries = injuries,              -- ...nor any bones to set
        avatarBonds = avatarBonds,
        injured = (snap.injured == true) or (snap.wounded == true), -- ...and no history of any, which is what an older save reads as
        -- An older save has never seen a badge, because there were none to see: every injury it wrote
        -- was the band. False is the honest reading, and it means the second lesson is still owed.
        injuredBadge = snap.injuredBadge == true,
        cursed = snap.cursed == true,   -- ...nor of anything hexed, same one-way mark (models/curse.lua)
        rites = rites,                  -- ...and nothing left on the Cathedral's altar, which is true of it
        climbedOut = snap.climbedOut == true, -- ...and has never turned back, which is what one reads as too
        tallyTaught = snap.tallyTaught == true, -- ...so nobody has had to explain the tally to them yet
        -- ...and an older save has not been coached at the stair by this flag. Harmless where it is
        -- wrong: the worst case is one bubble over a button that company has pressed before.
        gateCoached = snap.gateCoached == true,
        tacticsTaught = snap.tacticsTaught == true, -- ...nor read the Tactics window, same worst case
        autoIntroduced = snap.autoIntroduced == true,
        -- ...nor come home from a trip, as far as this field knows. False is the safe read: the next hub
        -- entry re-stamps it off `expeditionsOut`, so an old save loses the tab for as long as it takes
        -- to walk into the city.
        returnedToCity = snap.returnedToCity == true,
        classesTaught = snap.classesTaught == true, -- ...nor the Roll's, which costs one window at worst
        relicsTaught = snap.relicsTaught == true,   -- ...nor been told what a relic is, same worst case
        lastRunFights = require("models.descent").restoreMet(snap.lastRunFights), -- see snapshot
        -- An older save has no field here, and it reads as TRUE rather than as the false every other
        -- mark above defaults to: the flag only ever hides a control, and a company that has been
        -- playing long enough to have a save from before it landed has certainly seen the town. A
        -- genuine pre-city save written since carries an explicit false, which is what this respects.
        cityReached = snap.cityReached ~= false,
        classesOpen = snap.classesOpen == true,
        classPick = snap.classPick == true or nil,
        firstClass = type(snap.firstClass) == "string" and snap.firstClass or nil,
        prologueBeat = type(snap.prologueBeat) == "number" and snap.prologueBeat or nil,
        -- The tally (Descent.count). READ OFF THE RUN AS A FALLBACK, because that is where every save
        -- written before the move put it -- and it is read from the RAW snapshot rather than from the
        -- restored run, which no longer carries the field at all. A company mid-descent when this landed
        -- keeps the number it earned instead of walking into the city at nought.
        count = snap.count or (type(snap.descentRun) == "table" and snap.descentRun.count) or 0,
        -- (THE MAP BOOK (`floors`) and the hires stranded with a carrier (`stranded`) were read here
        -- while the rift was a persistent place. Both retired on 2026-10-24 -- the rift resets every run
        -- -- so an older save's fields are simply not read: it loads with neither, and a stranded hire is
        -- back in the company's pool. A run's own boards ride inside `descentRun` (Descent.restore).)
        -- The piles waiting at depth. Absent on a save from before the rift started closing behind the
        -- company, which reads as one that has never lost anything -- the same thing a lucky company
        -- reads as. See Save.snapshot.
        lostPacks = (function()
            local out = {}
            for i, d in ipairs(type(snap.lostPacks) == "table" and snap.lostPacks or {}) do
                if type(d) == "table" and d.id then
                    out[#out + 1] = { id = d.id, floor = d.floor, count = d.count, items = d.items,
                                      guard = d.guard, guardIds = d.guardIds }
                end
                _ = i
            end
            return out
        end)(),
        -- A meal id that vanished from data/ is dropped rather than crashing the load, exactly like a
        -- removed item or character -- and reads as a company that has not eaten.
        meal = known(require("models.meal").defs, snap.meal) and snap.meal or nil,
        recipes = recipes,
        visitedVendors = visitedVendors,
        found = found,
        met = met,
        announcedDisciplines = announcedDisciplines,
        classesTaken = classesTaken,
        elitesBeaten = elitesBeaten,
        opened = snap.opened,
        flags = flags,             -- absent on a save from before this existed; empty reads as unanswered
        -- Avaritia's hoard (models/hoard.lua); nil reads as untouched (Hoard.state makes the default).
        greedHoard = type(snap.greedHoard) == "table" and {
            taken = tonumber(snap.greedHoard.taken) or 0,
            alarm = tonumber(snap.greedHoard.alarm) or 0,
            shrine = snap.greedHoard.shrine == true,
        } or nil,
        -- The Maw's feedings (models/maw.lua); nil reads as never fed (Maw.state makes the default).
        gluttonyMaw = type(snap.gluttonyMaw) == "table" and { fed = tonumber(snap.gluttonyMaw.fed) or 0 } or nil,
        -- ENVY'S FACELESS, SLICE A: the faces a Faceless Assassin took (models/stolen_faces.lua); nil reads as none.
        -- A companion who has since left the roster is skipped when the hand is built, not here.
        facesTaken = type(snap.facesTaken) == "table" and (function()
            local out = {}
            for keeper, ids in pairs(snap.facesTaken) do
                if type(keeper) == "string" and type(ids) == "table" then
                    local list = {}
                    for _, id in ipairs(ids) do if type(id) == "string" then list[#list + 1] = id end end
                    if #list > 0 then out[keeper] = list end
                end
            end
            return next(out) and out or nil
        end)() or nil,
        newItems = newItems,
        -- The counter watermark, restored as written. A class that has since been renamed away
        -- simply never matches a live one and is inert, which is the same forgiving default the
        -- dots above take.
        marketRacks = snap.marketRacks or {},
        -- Today's sold rows, restored as written. An id that has since left data/ is dropped the way
        -- every other remembered id is, and a record from another day is left alone rather than
        -- discarded here: Market.soldToday is what decides it has expired, and it is the only reader.
        marketSold = (function()
            local rec = snap.marketSold
            if type(rec) ~= "table" or type(rec.day) ~= "number" then return nil end
            local ids = {}
            for id, taken in pairs(rec.ids or {}) do
                if taken and known(Item.defs, id) then ids[id] = true end
            end
            return { day = rec.day, ids = ids }
        end)(),
        newStock = newStock,
        lastDeployed = lastDeployed,
        roster = roster,
        stash = stash,
        pack = pack,
        touchstoneShelf = touchstoneShelf,
        -- The descent in progress, rebuilt from plain data (see the note in Save.snapshot). Nil for a
        -- company that has never gone down, and for every save written before there was a stair.
        descentRun = snap.descentRun and require("models.descent").restore(snap.descentRun) or nil,
    }
    return require("models.player").bindGold(restored)
end

-- ---------------------------------------------------------------------------
-- Disk
-- ---------------------------------------------------------------------------

-- EVERY DISK CALL TAKES AN OPTIONAL FILE, defaulting to the campaign's own. There is a second player-
-- shaped thing in the game now -- a descent's throwaway company, drafted at the mouth of a run and
-- deleted when the run ends (models/descent.lua) -- and it is the same shape all the way down, so it
-- wants this serializer rather than a parallel one. What it must never do is land in `save.lua`.
--
-- Passing the path rather than swapping a module-level "current slot" is deliberate: a slot would be
-- global mutable state that a crash mid-descent could leave pointing at the wrong file, and the failure
-- mode of that is a descent overwriting a campaign. An argument cannot be left set.
local function fileOf(file) return file or Save.FILE end

function Save.exists(file)
    return love.filesystem.getInfo(fileOf(file)) ~= nil
end

-- Returns true on success, or false plus a message.
function Save.write(player, file)
    local source = "-- Project Tactics save. Generated file; edit at your own risk.\nreturn "
        .. Save.encodeFile(Save.snapshot(player)) .. "\n"
    return love.filesystem.write(fileOf(file), source)
end

-- The raw decoded snapshot, WITHOUT restoring it into a player. For the handful of questions a caller
-- wants answered about a save it is not about to load -- the main menu asking whether the campaign has
-- ever been finished, so it knows whether to draw the post-game door. Save.read would answer the same
-- question by instantiating the whole roster from blueprints, which is a lot of work to read one
-- integer, and it would do it every time the menu is rebuilt.
--
-- Returns plain saved data, so a caller must treat every field as optional: an older save simply has
-- not got the newer ones. nil if there is no save or it will not decode.
function Save.peek(file)
    if not Save.exists(file) then return nil end
    local source = love.filesystem.read(fileOf(file))
    if not source then return nil end
    return decode(source)
end

-- The restored player, or nil if there is no save (or it is unreadable).
function Save.read(file)
    if not Save.exists(file) then return nil end
    local source = love.filesystem.read(fileOf(file))
    if not source then return nil end
    local snap = decode(source)
    if not snap then return nil end
    return Save.restore(snap)
end

function Save.clear(file)
    if Save.exists(file) then love.filesystem.remove(fileOf(file)) end
end

-- ---------------------------------------------------------------------------
-- Slots
-- ---------------------------------------------------------------------------
--
-- A SLOT IS A FILE PATH AND NOTHING ELSE. There is no "current slot" here and there must not be --
-- see the argument above fileOf, which this layer is built to honour rather than to work around: the
-- path a player writes to rides on that player (`player.saveFile`, exactly as a descent's throwaway
-- company already carries one), so Player.save routes two dozen call sites correctly without any of
-- them knowing a slot exists, and a crash can never leave a module-level pointer aimed at the wrong
-- campaign.
--
-- So everything below is about the FOLDER -- what is in it, what is free, and what one file says about
-- itself without being loaded. Nothing below remembers anything between calls.

function Save.slotFile(n)
    return Save.SLOT_PREFIX .. tostring(n) .. ".lua"
end

-- The slot number in a filename, or nil if it is not one of ours. The anchored pattern is what keeps
-- `settings.lua`, `descent_run.lua` and a spec's `save_spec_scratch.lua` out of the load list: a slot
-- is the prefix, digits, and nothing else.
function Save.slotOf(file)
    if type(file) ~= "string" then return nil end
    local n = file:match("^" .. Save.SLOT_PREFIX:gsub("[%-%.%+%[%]%(%)%$%^%%%?%*]", "%%%1") .. "(%d+)%.lua$")
    return n and tonumber(n) or nil
end

-- Every save on disk, newest first, each as a SUMMARY rather than a loaded player:
--
--   { slot = 3, file = "save_3.lua", at = 1758240000, snap = <the peeked snapshot> }
--
-- `snap` is Save.peek's raw decoded table, so every field on it is optional (an older save simply
-- has not got the newer ones) -- the caller drawing a card must treat it that way.
--
-- SORTED ON THREE FALLBACKS, in order: the save's own `savedAt`, the file's modtime, and the slot
-- number. The first is what a save written by this build carries; the second covers one written
-- before the field existed; the third covers a filesystem that reports no modtime at all, which is
-- the web build's plausible failure and the one case where "sane order" is all that is owed.
--
-- A file this build cannot LOAD is DROPPED rather than listed as a broken row -- one that will not
-- decode, and one that decodes to a version this build rejects, which Save.loadable is the single
-- answer to. The reason it must be dropped rather than dimmed is in that function's header: a row the
-- loader would refuse gets clicked, and the fresh player that comes back overwrites the save.
--
-- The file stays on disk, so nothing is destroyed by being un-listed, and Save.freeSlot still counts
-- its number as taken so nothing is written over it either.
function Save.slots()
    local out = {}
    for _, file in ipairs(love.filesystem.getDirectoryItems("")) do
        local slot = Save.slotOf(file)
        if slot then
            local snap = Save.peek(file)
            if Save.loadable(snap) then
                local info = love.filesystem.getInfo(file)
                out[#out + 1] = {
                    slot = slot,
                    file = file,
                    at = tonumber(snap.savedAt) or (info and info.modtime) or slot,
                    snap = snap,
                }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.at ~= b.at then return a.at > b.at end
        return a.slot < b.slot -- a stable tie-break, so the list never reshuffles between frames
    end)
    return out
end

-- The lowest unused slot number. FILLS HOLES on purpose: delete the middle of three and the next new
-- game takes the gap rather than climbing forever. The number is a filename and is never shown to the
-- player -- a card is titled by the company inside it -- so reuse costs nothing and keeps the folder
-- from growing a save_47.lua beside two files.
--
-- Counts what is ON DISK rather than what Save.slots lists, so a file that will not decode still holds
-- its number instead of being handed out and overwritten.
function Save.freeSlot()
    local taken = {}
    for _, file in ipairs(love.filesystem.getDirectoryItems("")) do
        local slot = Save.slotOf(file)
        if slot then taken[slot] = true end
    end
    local n = 1
    while taken[n] do n = n + 1 end
    return n
end

-- Has this install got any save at all? The gate on Continue and Load Game. Cheaper than Save.slots
-- because it stops at the first hit and decodes nothing -- and deliberately asks about FILES, so a
-- save that will not decode still counts as "you have a game here" rather than silently offering a
-- player the new-game menu of someone who has never played.
function Save.anySlot()
    for _, file in ipairs(love.filesystem.getDirectoryItems("")) do
        if Save.slotOf(file) then return true end
    end
    return false
end

-- HOW LONG AGO, in words. "just now", "6 minutes ago", "3 hours ago", "2 days ago", and a plain date
-- past a week, which is the point at which "eleven days ago" stops being something anyone counts.
--
-- Rounds DOWN throughout: a save made 119 minutes back reads "1 hour ago" rather than "2 hours ago",
-- because the number is there to tell two saves apart and the one that overstates is the one that can
-- put them in the wrong order in the player's head.
--
-- os.date is wrapped because the web build's Lua is a stripped 5.1 and formatting is the part of the
-- os library most likely not to be there. Losing the absolute date costs a week-old save its second
-- line; losing the whole readout to an error would cost the screen.
local function ago(at, now)
    at, now = tonumber(at), tonumber(now) or os.time()
    if not at or not now or now < at then return nil end
    local secs = now - at
    if secs < 60 then return "just now" end
    local function plural(n, unit)
        return string.format("%d %s%s ago", n, unit, n == 1 and "" or "s")
    end
    if secs < 3600 then return plural(math.floor(secs / 60), "minute") end
    if secs < 86400 then return plural(math.floor(secs / 3600), "hour") end
    if secs < 7 * 86400 then return plural(math.floor(secs / 86400), "day") end
    local ok, stamp = pcall(os.date, "%d %b %Y", at)
    return (ok and stamp) or plural(math.floor(secs / 86400), "day")
end

Save.ago = ago

-- What one slot says about itself on a load list: a TITLE and a SUB-LINE, returned as two strings.
--
-- Lives here rather than in the screen that draws it for two reasons: every field it reads is a save
-- field, and states/ cannot be required under the headless suite, so a formatter parked in the screen
-- is a formatter with no spec. The strings themselves carry no colour and no layout -- the caller owns
-- the rect.
--
-- THE TITLE IS THE COMPANY, because that is what the player named and what they will look for. The
-- sub-line is what tells two of them apart, in the order those questions get asked: how deep, how
-- long, how rich, how recently. The time stays on every row even when the rest is identical -- with an
-- unbounded number of saves two companies can honestly share a name, a floor and a day, and then the
-- clock is the only thing left that distinguishes them.
--
-- Every field is optional (Save.peek returns raw saved data), so each one is defaulted rather than
-- assumed: an older save simply has not got the newer ones.
function Save.describe(entry, now)
    local snap = (entry and entry.snap) or {}
    local title = snap.name
    if not title or title == "" then title = "Unnamed company" end

    local parts = {}
    parts[#parts + 1] = "Floor " .. tostring(snap.deepest or 0)
    parts[#parts + 1] = "Day " .. tostring(snap.day or 1)
    parts[#parts + 1] = tostring(snap.gold or 0) .. " gold"
    local when = ago(entry and entry.at, now)
    if when then parts[#parts + 1] = when end

    -- A lap count rides on the TITLE, not in the list of numbers below it. It is not a measurement of
    -- this campaign's progress the way the other three are -- it says which campaign this is, which is
    -- the job the name is doing.
    if (snap.ngPlus or 0) > 0 then title = title .. "  NG+" .. tostring(snap.ngPlus) end

    -- A MIDDOT rather than the " - " two-part joins elsewhere use (ui/panels/forge.lua): this is a
    -- list of four peer figures, and a hyphen between four of them reads as a range. Escaped as bytes
    -- so the source stays ASCII; both Alegreya Sans and LOVE's own fallback face carry the glyph.
    return title, table.concat(parts, " \194\183 ")
end

-- ONE LINE naming a save: "Kell \194\183 Floor 7". What the main menu's Continue row wears under its
-- label, so a press whose target the player cannot otherwise predict says which campaign it opens.
--
-- Separate from Save.describe rather than a flag on it because the two answer different questions and
-- are sized for different rooms. describe fills a 640px card on a screen whose whole job is telling
-- saves apart, and spends four figures doing it; this fits a 260px menu button, so it carries only
-- the two that identify a campaign -- who, and how far. A name is capped at 14 characters at creation
-- (ui/name_entry.lua), which is what makes that fit rather than wrap.
function Save.brief(entry)
    local snap = (entry and entry.snap) or {}
    local name = snap.name
    if not name or name == "" then name = "Unnamed company" end
    return name .. " \194\183 Floor " .. tostring(snap.deepest or 0)
end

-- Move a pre-slot save.lua into slot 1, once. Called from love.load before anything asks for the list.
--
-- A BYTE COPY, not a decode and re-encode. A save this build cannot parse -- a future version, a
-- half-written file, one from a branch -- must still arrive in the slot the player can see, because
-- the alternative is that upgrading the game silently eats the campaign of anyone whose save happens
-- not to load today. Moving bytes cannot fail on content.
--
-- No-ops when there is nothing to move, and no-ops when ANY slot already exists: that second guard is
-- what makes it idempotent, and it also means a player who has started using slots can keep a stray
-- save.lua around without it being dragged back in.
function Save.migrateLegacy()
    if not love.filesystem.getInfo(Save.FILE) then return false end
    if Save.anySlot() then return false end
    local source = love.filesystem.read(Save.FILE)
    if not source then return false end
    local ok = love.filesystem.write(Save.slotFile(1), source)
    if not ok then return false end
    love.filesystem.remove(Save.FILE)
    return true
end

return Save
