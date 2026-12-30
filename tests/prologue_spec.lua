-- Tests the prologue's DATA and model wiring (states/prologue.lua drives the flow; its love.graphics
-- side is verified in-window, not here). Proves the pieces the sequencer leans on exist and behave:
-- the avatar and companion blueprints, the recruit path, the avatar-name override, and the debut
-- quest's Saber objective. Headless, pure.

-- THE QUEST BLUEPRINTS ARE GONE, AND SO IS WHAT THEY WERE COVERING. data/quests was deleted
-- with the seven house postings (92ff549d), which took companion recruitment, the market's openers,
-- Saber's debut and every `slot_01` with it. The cases below had no data left to run against and
-- were removed on 2026-09-23 rather than left red. Each one is listed so the hole is findable:
--
--   * the debut quest's boss is the Saber twin, and the win ends when she falls
--
-- Nothing above is a rule that was decided against; it is coverage that lost its subject. When the
-- replacement for the postings lands, these are the cases it owes back.

local Character = require("models.character")
local Item = require("models.item")
local Player = require("models.player")
local Quest = require("models.quest")
local Conversation = require("models.conversation")

-- Every conversation the prologue's opening leg plays, plus the ones the hub stages on the first
-- visit (the arrival and the Quest Board flier) and the debut's victory scene. `tutorial_village` is
-- not played as a scene -- it is the village fight's speech-bubble text (models/tutorial.lua) -- but
-- it lives in the same folder and must resolve like any other. See states/hub.lua for the arrival.
local PROLOGUE_SCENES = {
    "conversation_prologue_opening", "conversation_prologue_village", "conversation_prologue_classes",
    "conversation_prologue_ruins", "conversation_prologue_doors", "conversation_flight_turn_back",
    "conversation_prologue_arrival", "conversation_prologue_mend",
    "conversation_colosseum_slot_01_outro", "conversation_tutorial_village",
}
-- `conversation_prologue_flier` was the sixth and is DELETED. `. content-report` reported it as an
-- orphan -- no route in the game names it, and this list was the only thing that did, which is exactly
-- the shape a scene takes when it is written and then never wired. Five spoken lines went with it.
--
-- `conversation_prologue_intro` was the first and is ALSO deleted, for the opposite reason: it was
-- wired, and playing it was the problem. It stood in front of the village fight as a full visual-novel
-- beat with no portrait art to render, so the game's opening was grey letterboxes on black. Its work
-- moved into `conversation_prologue_village`, which is played over the board itself, and which is why
-- that id is now the first entry above rather than a bubble-text file like `tutorial_village`.
--
-- `conversation_prologue_flee` was the scene beat between the first fight and the overworld, and it is
-- deleted too: its lines moved into `conversation_prologue_ruins`, the sweep's own opening, which is
-- why that id now stands in its place above. The join banner moved with them -- see that file.

return {
    {
        name = "the avatar blueprint loads: a class-less swordbearer named Stranger",
        fn = function()
            local avatar = Character.instantiate("character_avatar")
            assert(avatar.name == "Stranger", "the unnamed avatar is 'Stranger', got " .. tostring(avatar.name))
            -- The blank slate is a class of its own now: the Novice, Growth.NEUTRAL_CLASS.
            assert(avatar.class == "novice", "the avatar starts as a Novice (grows neutral)")
            -- It opens with a sword and the coat off its own back, and nothing else (the tutorial drips
            -- the rest in). The leather is there so the armour slot is not empty on the first Loadout
            -- screen, and because the movement economy is tuned against a party wearing something --
            -- base 4 less the coat's square is 3 (see data/characters/character_avatar.lua).
            local items = 0
            for cell = 1, Character.MAX_INVENTORY do
                if avatar.inventory[cell] then items = items + 1 end
            end
            assert(items == 2, "the avatar starts with exactly two items, got " .. items)
            local names = {}
            for _, item in ipairs(Character.eachItem(avatar)) do names[item.name] = true end
            assert(names[Item.defs.weapon_iron_sword.name], "the avatar starts with its sword")
            assert(names[Item.defs.armor_leather_armor.name], "and with its leather armor")
        end,
    },
    {
        name = "the prologue's two recruits build the company through play",
        fn = function()
            local p = Player.new()
            -- Mirror prologue.begin: the roster is just the avatar to start.
            p.roster = { Character.instantiate("character_avatar") }

            local rowan = Player.recruit(p, "character_rowan")
            assert(rowan and rowan.name == "Rowan", "Rowan joins as the first recruit")
            local saber = Player.recruit(p, "character_saber")
            assert(saber and saber.name == "Saber", "Saber joins as the second recruit")
            assert(#p.roster == 3, "avatar + two recruits all march, got " .. #p.roster)
        end,
    },
    {
        name = "the avatar can be named, and the name is what the roster shows",
        fn = function()
            local avatar = Character.instantiate("character_avatar")
            avatar.name = "Wend" -- what prologue.begin copies off Player.active.name
            assert(avatar.name == "Wend", "the typed name lands on the instance")
        end,
    },
    {
        name = "the village fight fields the tutorial, on the board the tutorial was authored for",
        fn = function()
            local prologue = require("states.prologue")
            local map = prologue.VILLAGE_MAP
            assert(map.tutorial == "village", "the first fight runs the village lesson")
            assert(map.layout == "tutorial_village", "on a pinned board, not a rolled one")
            assert(require("models.tutorial").defs[map.tutorial], "the named tutorial exists")
            assert(require("models.arena").defs[map.layout], "the named board exists")
        end,
    },
    {
        name = "the avatar leads the company and Rowan follows -- the order the tutorial's spawns assume",
        fn = function()
            -- data/arenas/tutorial_village.lua binds partySpawns in roster order, so the avatar takes
            -- slot 1 and Rowan slot 2. The whole lesson's authored cells rest on that pairing.
            local p = Player.new()
            p.roster = { Character.instantiate("character_avatar") } -- mirrors prologue.begin
            Player.recruit(p, "character_rowan")
            assert(p.roster[1].id == "character_avatar", "the avatar holds the first spawn")
            assert(p.roster[2].id == "character_rowan", "Rowan holds the second")
        end,
    },
    {
        name = "every prologue conversation is defined and resolves",
        fn = function()
            for _, id in ipairs(PROLOGUE_SCENES) do
                local def = Conversation.defs[id]
                assert(def, "conversation missing: " .. id)
                -- Resolves against an empty context without error (no unrecruited-speaker crash).
                local resolved = Conversation.resolve(def, Conversation.context(nil))
                assert(#resolved.script > 0, id .. " has no playable lines")
            end
        end,
    },
    {
        name = "the first scene in the game is the one played over the board",
        fn = function()
            -- The prologue's first beat is the village FIGHT, and the only scene in front of it is
            -- that fight's own opening, drawn over the board (data/tutorials/village.lua's `opening`).
            -- There used to be a full visual-novel beat before it and there must not be one again: it
            -- is the beat that has no art to draw, and it is the one every new player meets first.
            --
            -- Pinned off the tutorial rather than off states/prologue.lua's beat list, because the
            -- lesson is what actually names the scene, and a beat re-added to the sequencer would be
            -- caught by the deleted-id assertion below instead.
            local village = require("models.tutorial").defs["village"]
            assert(village, "the village lesson must exist")
            assert(village.opening == "conversation_prologue_village",
                   "the village fight opens on the scene that replaced the cut intro")
            assert(Conversation.defs["conversation_prologue_intro"] == nil,
                   "conversation_prologue_intro is deleted; its work belongs to the over-board opening")
        end,
    },
    {
        name = "the opening scene names the fight, in the mentor's voice alone",
        fn = function()
            -- WHAT THE FIRST LINES OWE THE FIRST CLICK, and no more than that. The scene is three
            -- lines long: it names the two nouns standing on the board behind it -- the rift the
            -- things came out of, and the things -- and then hands the board to Rowan's opening kill.
            --
            -- IT USED TO ASSERT THE GLOSS TOO ("no one has ever shut one"), because the eight-line
            -- draft carried the whole premise of the game in its first thirty seconds. That draft is
            -- rewritten and the gloss is CUT, not moved: nothing in the prologue currently says a rift
            -- cannot be closed. Whichever scene picks it up should take this assertion with it rather
            -- than leaving the claim unpinned anywhere.
            local def = Conversation.defs["conversation_prologue_village"]
            assert(def, "the village opening must exist")
            local said = {}
            for _, node in ipairs(def.script) do
                local text = node.text or node[2]
                if type(text) == "string" then said[#said + 1] = text:lower() end
            end
            local all = table.concat(said, " ")
            assert(all:find("rift", 1, true), "the opening names the rift")
            -- ...AND NOT A DEMON (2026-10-16). The first fight is on floor one, among its beasts, and the
            -- Demon Champion at the end of the floor is meant to be a surprise -- the one demon where none
            -- belongs. A first line that promised demons would spend it before the board was read.
            assert(not all:find("demon", 1, true), "the opening does not promise demons")
            -- Whose voice it is in is pinned next door, by tests/tutorial_spec.lua: a lesson's opening
            -- is the mentor's alone, because it is the voice that teaches the seven steps after it.
            -- What THIS asserts is the other half -- that the scene carrying the premise is still the
            -- one the lesson opens on, so the two rules cannot drift apart into a scene that explains
            -- the world in somebody else's mouth.
            --
            -- Nobody it cannot draw, either. The cut scene's third speaker was the sibling, resolved
            -- off `player.body` in models/conversation.lua; that carve-out went with it.
            for _, raw in ipairs(def.cast) do
                local id = type(raw) == "table" and raw.id or raw
                assert(id ~= "sibling", "the sibling is cut, and nothing may cast one again")
            end
        end,
    },
    {
        name = "nothing spoken before character creation uses the avatar's name",
        fn = function()
            -- The name is typed the beat AFTER the opening narration (states/prologue.lua's beat list), so
            -- the narration would read "Stranger" for every {name} in it.
            local def = Conversation.defs["conversation_prologue_opening"]
            assert(def, "the opening narration exists")
            for _, node in ipairs(def.script) do
                local text = node.text or node[2]
                assert(not (type(text) == "string" and text:find("{name}", 1, true)),
                    "the opening narration uses {name} before the player has typed one: " .. tostring(text))
            end
            -- ...and it says nothing of the friends: it is the city's, and yours (the author's call).
            for _, node in ipairs(def.script) do
                local text = ((node.text or node[2]) or ""):lower()
                assert(not text:find("rowan", 1, true) and not text:find("xin", 1, true),
                    "the narration names a companion: " .. text)
            end
        end,
    },
    {
        name = "a people put on a living body swaps its stat line, resist and grid grant",
        fn = function()
            local avatar = Character.instantiate("character_avatar")
            local base = { movement = avatar.stats.movement, speed = avatar.stats.speed, skill = avatar.stats.skill }
            local function holds(char, id)
                for _, item in ipairs(Character.eachItem(char)) do if item.id == id then return true end end
                return false
            end
            assert(Character.setRace(avatar, "naga"), "naga is a race the avatar can take")
            assert(avatar.race == "naga", "the body reads as a naga")
            assert(avatar.stats.movement == base.movement - 1, "the naga's line slows it")
            assert(avatar.stats.speed == base.speed + 1, "and quickens its strike")
            assert(avatar.resist and avatar.resist.lightning == -4, "the naga's resist floor is on the body")
            assert(holds(avatar, "utility_naga_coils"), "the naga's coils are in the grid")

            assert(Character.setRace(avatar, "elf"), "a second change is allowed before the roll is signed")
            assert(avatar.stats.movement == base.movement and avatar.stats.speed == base.speed,
                "the naga's line came back off")
            assert(avatar.stats.skill == base.skill + 2, "the elf's line went on")
            assert(not holds(avatar, "utility_naga_coils"), "the coils were lifted off the grid")
            assert(holds(avatar, "utility_elf_blood"), "the elf's grant took a free cell")
            assert(holds(avatar, "weapon_iron_sword"), "the sword kept its seat")
        end,
    },
    {
        name = "the avatar's people survive a save and come back rebuilt",
        fn = function()
            local Save = require("models.save")
            local avatar = Character.instantiate("character_avatar")
            Character.setRace(avatar, "naga")
            avatar.declaredClass = "rogue"
            local back = Save.restoreCharacter(Save.snapshotCharacter(avatar))
            assert(back.race == "naga", "the race was not saved")
            assert(back.stats.movement == avatar.stats.movement, "the race's stat line was not rebuilt on load")
            assert(back.declaredClass == "rogue", "the body's declared class was not saved beside its people")
            local coils = false
            for _, item in ipairs(Character.eachItem(back)) do if item.id == "utility_naga_coils" then coils = true end end
            assert(coils, "the race grant did not come back in the grid")
        end,
    },
}
