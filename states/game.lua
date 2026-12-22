-- Overworld state: reached by starting a quest from the Quest Board. It generates
-- a procedural overworld map (models/overworld.lua) from the quest's `map` params,
-- renders it with a scrolling camera (ui/overworld_map.lua), and lets the player
-- traverse it. Stepping onto an encounter tile opens a modal encounter panel;
-- clearing the objective completes the quest and returns to the hub.
--
-- All per-run state (grid, map widget, open panel) is (re)built in `enter`, so
-- re-entering a quest always starts a fresh map.

local State = require("states")
local Scale = require("scale")
local InputMode = require("input_mode")
local Overworld = require("models.overworld")
local OverworldMap = require("ui.overworld_map")
local Player = require("models.player")
local Save = require("models.save")
local Market = require("models.market") -- markOpened: what a class level crossing a rung put on the counter
local Request = require("models.request") -- a day foraging for a house, with no story attached
local Quest = require("models.quest")
local Vendor = require("models.vendor")   -- the sponsoring house behind a quest, for its cache stock
local Material = require("models.material")
local Identify = require("models.identify") -- the unread finds a floor hands up
local Item = require("models.item")     -- the Merchant's shelf prices come off the blueprints
local Character = require("models.character") -- MAX_INVENTORY, for the pack a wipe leaves on the floor
local Errand = require("models.errand")   -- the small work a house asks for before it opens a rung
local Spoils = require("models.spoils") -- ...and its stock off the same band a fight's loot rolls in
local EncounterPanel = require("ui.panels.encounter")
local LootReveal = require("ui.panels.loot_reveal")
local RelicOffer = require("ui.panels.relic_offer")   -- the Reliquary's pick-one-of-three
local RelicReveal = require("ui.panels.relic_reveal") -- the Sin's Altar's single relic + toll
local Merchant = require("ui.panels.merchant") -- the road's shop: ordinary goods, priced under the ceiling
local Anvil = require("ui.panels.anvil")   -- the wayside pick-one-piece, and the free rung it takes
local Forge = require("models.forge")      -- ...and what the road may and may not give away for nothing
local Choice = require("ui.panels.choice")
local Crossroads = require("models.crossroads")
local RestChoice = require("ui.panels.rest_choice")
local RestReveal = require("ui.panels.rest")
local EncounterModel = require("models.encounter")
local Muster = require("models.muster")                     -- how the company stands against a fight
local Flee = require("models.flee")                         -- ...and whether it can get out before the bell
local EncounterBattle = require("models.encounter_battle")  -- the board + the payout, shared with states/battle.lua
local Autobattle = require("models.autobattle")             -- and the fight itself, run with nobody watching
local Combat = require("models.combat")
local Debug = require("models.debug") -- gates the walk-off's calibration warning to a dev build
local BattleSummary = require("ui.panels.battle_summary")
local Party = require("ui.panels.party")
local Consumables = require("ui.panels.consumables")
local PartyStatus = require("ui.party_status")
local EncounterTooltip = require("ui.encounter_tooltip") -- the hover card for a stop on the board
local RelicStrip = require("ui.relic_strip")
local OverworldAbility = require("models.overworld_ability")
local Descent = require("models.descent") -- a run as a stack of floors, their circles, the landing between
local Seed = require("models.seed") -- what this playthrough is made of; the ground is dealt off it
local SeedReadout = require("ui.seed_readout") -- ...and what says so on screen, in a dev build only
local Experience = require("models.experience") -- the one ladder: what turns banked xp into levels
local Relic = require("models.relic")
local ItemHook = require("models.item_hook") -- the between-fight half of the parked relic shelf, as gear
local Meal = require("models.meal") -- the Cafe's supper: one platter, worn by the company all run
local Injury = require("models.injury") -- what a body that went down carries out of the run
local Trap = require("models.trap")   -- ...and the bad ground a floor is laid with (Overworld:placeTraps)
local Mimic = require("models.mimic") -- ...and the lids on that floor which are not lids
local CoachBubble = require("ui.coach_bubble")
local TutorialNote = require("ui.panels.tutorial_note") -- the window the first relic opens with
local Locale = require("models.locale")
local Theme = require("ui.theme")
local ScreenFx = require("ui.screen_fx")
local VendorIcons = require("ui.vendor_icons") -- the house marks: the checklist is the map's legend

local game = {}

local titleFont = Theme.display(22)
local hudFont = Theme.body(16)

-- Coach lines, keyed by conversation and node id and resolved through Locale so {select}/localization
-- behave exactly as in a spoken line. Two files feed the map: the prologue's flight leg, and the one
-- line the campaign teaches out here (the first injury).
--
-- The lookup itself moved to models/locale.lua (Locale.node), which is where every surface that fields
-- a hint bag now goes -- the city's bubbles, the Gate's, the tutorial windows and the guided battle's
-- lesson. This file had the third copy of the same six-line walk.
local function hintNode(convId, id)
    return Locale.node(convId, id)
end

-- The tutorial WINDOWS' bag, which is a different file from the bubbles above: a window explains a
-- feature in paragraphs rather than pointing at a control, and all of them are authored in one place
-- so a translator has one place to work (data/conversations/tutorial/conversation_tutorial_notes.lua).
-- This file fields one of them -- the relic lesson, see game:teachRelics.
local NOTES_CONV = "conversation_tutorial_notes"

-- THE FIRST THING THE GAME EVER ASKS FOR IS A CONTROL, so it has to be asked of the right device.
-- The move lesson named WASD, the arrow keys and a click in one breath -- three of which a handset
-- does not have and two of which a pad does not -- which made the prologue's opening bubble the one
-- place in the game still pointing at hardware nobody was holding.
--
-- Three authored lines, one per answer InputMode.pick gives (data/conversations/tutorial/
-- conversation_tutorial_flight.lua), rather than a {select}-style token: a movement instruction is a
-- whole sentence per device, not a verb swap, and the pointer branch genuinely wants BOTH of its
-- routes named where the finger's wants its own two (tap to walk, swipe to step -- ui/overworld_map).
--
-- Resolved per draw, like every other device-sensitive string here, so a player who puts the pad down
-- mid-lesson is not left reading about a stick.
local function moveHintId()
    return InputMode.pick("move_hint_pad", "move_hint_touch", "move_hint")
end

-- The Loadout button is opened by I (keyboard) / Y (gamepad) / a click (mouse) -- NOT the confirm key
-- {select} names -- so the loadout hint's key cap is chosen per device here rather than in the line.
local function loadoutKey()
    if InputMode.isGamepad() then return "Y" end
    if InputMode.isKeyboard() then return "I" end
    return nil -- mouse: no cap; the gold ring on the button is the instruction
end

-- Where a coach bubble is allowed to live: clear of the top HUD (title + buttons) and the bottom hint.
--
-- Read per draw rather than frozen at require time. It was a file-scope constant, which stamps in
-- whatever Scale.WIDTH happened to be when this module was first pulled in -- and the battle changes
-- the logical space under a handheld, so requiring the overworld from inside one froze the box at the
-- battle's dimensions and left every bubble here measured against a space that is not the live one.
local function coachBounds()
    return { x = 20, y = 70, w = Scale.WIDTH - 40, h = Scale.HEIGHT - 70 - 44 }
end

-- Where the always-on party strip is drawn (ui/party_status.lua). A constant rather than two literals
-- because something now has to POINT at a row of it: the first-injury coach bubble anchors through
-- PartyStatus.rowRect, which can only find the row if it is handed the origin the strip was drawn at.
local STRIP_X, STRIP_Y = 16, 60

-- WHAT THE WEEPING STONE CHARGES: a tenth of every roster member's maximum health, for the rest of THIS
-- TRIP (2026-10-24: the relic it sells is gone at the way out, so the price is given back there too --
-- models/relic.lua's Relic.payStone and Relic.endTrip). A share rather than a flat number so it costs
-- the same on floor one and floor eight and can never scale into the absurd against a company that has
-- grown.
--
-- A tenth because the trip has to be able to pay it more than once and still be a trip. A company that
-- buys three rare relics off this stone has given up nearly a third of its ceiling -- steep, felt on
-- every remaining floor, and survivable if that is the build it wanted. Half again and it would be a
-- stop nobody could use twice; a twentieth and it would be free.
game.STONE_SHARE = Relic.STONE_SHARE

-- THE HUD'S BUTTON ROW: Back, then Items, then Use, LAID OUT OVER THE ONES ACTUALLY THERE.
--
-- Each of the three used to hold a hardcoded lane -- 16, 138, 260 -- and keep it whether or not the
-- button to its left drew at all. That was invisible while Back was present on everything except the
-- flight tutorial. A descent has no Back button ever (see backVisible), so the row would open behind a
-- permanent empty 110px lane on every floor of the mode: a slot reserved for a control that is not
-- coming back. The row closes up instead, which is the same rule the overworld already follows for
-- controls that only draw where they are legal.
--
-- The geometry is unchanged when all three are up: 16, then 16+110+12 = 138, then 260.
local BUTTON_ROW = { x = 16, y = 16, w = 110, h = 36, gap = 12 }

local function rowRect(slot)
    return { x = BUTTON_ROW.x + (slot - 1) * (BUTTON_ROW.w + BUTTON_ROW.gap),
             y = BUTTON_ROW.y, w = BUTTON_ROW.w, h = BUTTON_ROW.h }
end

local function rectContains(r, x, y)
    return x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h
end

-- The Back button (return to the hub) is hidden on any scripted leg -- the prologue's flight tutorial
-- (before the player has even reached the city) and the debut's aftermath walk (a cutscene the reward
-- rides on, so it must not be abandonable). Both are scripted sequences, not board quests one can quit.
-- On a normal quest game.tutorial and game.scripted are both nil, so the button always shows. (A future
-- pass renames it "Return to City" and gates it behind an "abandon this quest?" warning.)
--
-- ...AND A DESCENT HAS NO BACK BUTTON AT ALL, because it already had a better one and this was the
-- worse of the two.
--
-- A floor's way out is the ASCENT STAIR, standing on the tile the company walked in on
-- (Descent.floorQuest's `exitAtStart`). Taking it goes up to the Gate and KEEPS the floor stack, so a
-- company that bites off too much can climb out and come back down to floor nine. This button was a
-- second exit to the same place that threw the stack away: it ran toHub, which nilled
-- player.descentRun, so giving up on floor nine cost nine floors and the hint on the HUD said only
-- "Esc: end run".
--
-- Which made the mode's incentives exactly backwards. A WIPE -- the punishing ending -- keeps your
-- depth and costs only what the company was carrying (see onLoss). Quitting kept nothing. So the
-- button that reads as the safe move was the expensive one, and it was bound to the key every other
-- screen in the game uses for "close this".
--
-- Nothing is lost by removing it. The stair is always reachable, the board autosaves on every step
-- (saveRun), so quitting the APP mid-floor resumes where it stood, and a company that cannot win still
-- has the wipe -- which ends in the city with the levels and the kit intact and the haul lost. There is no way to strand a run in here, only ways to pay for one.
local function backVisible()
    return not game.tutorial and not game.scripted and not game.descent
end

-- The "Potions" button rides alongside the Items button on a normal quest (both flags start true). On the
-- flight tutorial it is held back TWICE over: it needs loot to spend (game.itemsVisible, set by the
-- teaching chest) and the first fight behind the party (game.useUnlocked, set on the survivors'
-- defence win). Until then that leg's HUD is deliberately spare -- the Items button IS the equip
-- lesson -- and a potion has nothing to heal yet.
local function useVisible()
    return game.itemsVisible and game.useUnlocked
end

-- THE EQUIP LESSON IS A DOOR, NOT A SIGN. The one coach step out here that asks for a BUTTON rather
-- than a step holds the road shut until that button is pressed: the chest is open, the loot is in the
-- stash, and the only move left on this leg is opening the panel it went into.
--
-- Left as a suggestion it is simply walked past -- WASD is already under the player's fingers from the
-- move lesson two beats earlier -- and the next thing on that trail is the champion. The bubble is
-- still up when the fight opens, pinned to a button the battle screen has covered over, pointing at
-- the wrong plate in the wrong sidebar; and the player arrives at the leg's one real fight carrying a
-- reward nobody ever showed them how to wear. Same shape as the guided fight's gate
-- (models/tutorial.lua): while a lesson is owed, narrow what is legal to the thing being asked for.
--
-- Only the map is held. Every other control on this leg is already hidden (backVisible, useVisible),
-- so Items is the single live thing on the screen, which is what makes the hold readable rather than
-- a game that stopped responding.
local function mapHeld()
    -- THE DOOR STEP HOLDS IT. `loadout` is the one coach step out here that asks for a BUTTON rather
    -- than for a tile, and a lesson whose control the player can simply walk away from is a lesson that
    -- does not land. (The Champion's class prompt was the other, and went with the Roll's move to the
    -- city, 2026-10-23.)
    return game.coach == "loadout"
end

-- Where each button actually sits this frame. One reading of the row, used by the draw, the hit test
-- and the cursor alike -- three copies of "which lane is Use in" is how a button ends up clickable
-- somewhere it is not drawn.
local function backRect() return rowRect(1) end
local function itemsRect() return rowRect(backVisible() and 2 or 1) end
local function useRect()
    local slot = 1
    if backVisible() then slot = slot + 1 end
    if game.itemsVisible then slot = slot + 1 end
    return rowRect(slot)
end

-- THE RIFT MULE'S BUTTON (2026-11-24, models/send_up.lua): last in the row, on every descent floor once
-- the company has found the mule on floor five. On the `game` table rather than as a file local, because
-- this chunk sits near Lua 5.1's two-hundred-local ceiling.
-- IS THIS BOARD A HUNT (models/hunt.lua)? A field on the quest descriptor, read through one function.
function game.isHunt()
    return game.quest ~= nil and game.quest.hunt == true
end

function game.muleVisible()
    if not (game.descent and game.player) or game.tutorial or game.scripted then return false end
    if game.isHunt() then return false end
    return require("models.send_up").muleUnlocked(game.player)
end

function game.muleRect()
    local slot = 1
    if backVisible() then slot = slot + 1 end
    if game.itemsVisible then slot = slot + 1 end
    if useVisible() then slot = slot + 1 end
    return rowRect(slot)
end

-- (A MULE IS BACK, 2026-11-24 -- the Rift Mule, found once on floor five, models/send_up.lua -- with a
-- send-up verb and a rest timer but no cap: the bag has no bottom now and the wipe empties it. What
-- follows is the history of the first one.)
--
-- THE MULE IS DELETED (models/mule.lua, gone). Its cap, its send-home verb and its trip timer went
-- together, and so did the button that stood here, its keybind and its HUD readout. What it existed to
-- create was a bet with a ceiling -- "a bet with no ceiling is not a bet", in its own words -- against a
-- wipe that took the haul. The wipe takes nothing now (see the wipe branch below), so the ceiling was
-- guarding a stake that no longer exists, and a company carries out whatever it can pick up.
--
-- WHAT DID NOT GO WITH IT is the question "how much has this expedition found", because the stair's
-- toll still takes a share of it. That was Mule.load; it is the diff against the run's entry snapshot,
-- and always was -- the mule never kept a list of its own. Asked directly now, of the same function the
-- toll spends (game:payToll's Player.takeAtRisk), so the number quoted in the prompt and the number
-- actually handed over cannot drift apart.
-- THE CEILING IS BACK TOO (Descent.CARRY_MAX), and for the reason the paragraph above gives in reverse:
-- the wipe takes the haul again (Descent.wipe, lost outright), so the stake the mule's ceiling existed to bound
-- exists once more. Both halves live in models/descent.lua now rather than here -- the count so a spec
-- can reach it, and the cap beside it so the two cannot drift.
-- THIS WAS ONE FUNCTION AND IS NOW A NAME FOR ONE OF TWO. It fed the toll, the gate readout, the HUD
-- and the wipe alike, back when "what the trip found" and "how full the bag is" were the same number.
-- The pack split them (Descent.carried / Descent.found) and the split is load-bearing: a stair that
-- priced its share against the company's own rations would be the robbery payToll forbids by name. So
-- this keeps the HAUL, and the one reader that wanted the BAG asks Descent.carried where the
-- difference is visible at the call site rather than hidden behind a name that means neither.
local function haulCount(run)
    return Descent.found(game.player, run)
end

-- HOW MUCH MORE THE COMPANY COULD PICK UP, or unbounded off a descent -- the prologue, an authored
-- quest and the tutorial have no run, no entry snapshot and no bag, and math.huge keeps every one of
-- them behaving exactly as it did.
local function carryRoom()
    if not game.descent then return math.huge end
    return Descent.carryRoom(game.player)
end

-- THE CELL THE COMPANY IS STANDING ON, which is where anything the bag cannot take is put down
-- (models/ground.lua). Nil off the map.
function game:groundHere()
    local map = game.map
    return map and map.grid and map.grid:get(map.px, map.py) or nil
end

-- Does this piece go in the bag right now (a free slot, or a stack the bag can absorb whole)?
function game:bagTakes(item)
    return require("models.ground").fits(game.player, item, carryRoom)
end

-- PUT DOWN WHAT DOES NOT FIT, on this cell, and say so. `items` are live instances; returns how many
-- were put down. A reward that silently fails to arrive reads as a bug, and a reward thrown away reads
-- as the game eating it -- so the surplus lies where it fell and the map marks it until it is collected.
function game:leaveOnGround(items, cell)
    if not (items and #items > 0) then return 0 end
    cell = cell or game:groundHere()
    local Ground = require("models.ground")
    local n = 0
    for _, item in ipairs(items) do
        if cell and Ground.drop(cell, item) then n = n + 1 end
    end
    if n > 0 then
        game:pushToast(n .. (n == 1 and " find" or " finds") ..
            " left on the ground here -- the pack is full. Come back for " .. (n == 1 and "it" or "them") .. ".")
    end
    return n
end

-- WALKING ONTO A PILE picks up whatever fits now (ui/overworld_map.lua's arrive -> onPickup "ground").
function game:pickUpGround(cell)
    local Ground = require("models.ground")
    if not (game.player and Ground.has(cell)) then return end
    local taken, left = Ground.pickUp(game.player, cell, carryRoom)
    for _, item in ipairs(taken) do
        if item.type ~= "material" and not item.unidentified then
            Player.markNew(game.player, Player.NEW_STASH, item.id)
        end
        if Player.onItemGranted then Player.onItemGranted(item) end
    end
    if #taken > 0 then
        game:pushToast("Picked up " .. #taken .. (#taken == 1 and " find" or " finds") .. " from the ground" ..
            (left > 0 and (" -- " .. left .. " still lying here, the pack is full") or ""))
    elseif left > 0 then
        game:pushToast(left .. (left == 1 and " find is" or " finds are") ..
            " lying here -- the pack is full")
    end
    if #taken > 0 then
        if game.refreshHaul then game:refreshHaul() end
        Player.save()
    end
end

local function backContains(x, y)
    return rectContains(backRect(), x, y)
end

-- Open the consumables screen over the overworld (same modal slot as the encounter panel).
-- `after`, when given, runs once the panel closes: a hunt's camp reopens itself (game:openEncounter).
local function openConsumables(after)
    -- WHAT THE COMPANY CARRIED DOWN, AND NOTHING ELSE.
    --
    -- Underground this panel reached the whole roster's grids and the town's entire stash, which meant
    -- a trip's supply was however much the player owned -- so nothing decided before the stair
    -- constrained how long they could stay, and provisioning was not a decision anybody could make
    -- badly. It is the pack now: the four who walked down, and what is in their grids.
    --
    -- The grid IS the loadout, rather than a second inventory beside it. A draught costs a cell that
    -- could have held a blade, which is a trade the player already understands and already has a screen
    -- for (ui/panels/party.lua), so this asks for no new UI and no new ledger in the save.
    --
    -- IN A DESCENT ONLY. Every other leg -- the prologue's flight, an authored quest, the tutorial --
    -- has no expedition and no stair, and passing nil leaves all of them exactly as they were.
    game.activePanel = Consumables.new({
        player = game.player,
        party = game.descent and Descent.party(game.descent, game.player) or nil,
        stash = game.descent and false or nil,
        onClose = function()
            game.activePanel = nil
            if after then after() end
        end,
    })
end

-- The always-on party HP/mana strip rides on EVERY leg, the flight tutorial included. The strip IS
-- the readout now -- it once had a Party button opening the same figures at modal size, which stopped
-- earning its place on the HUD the day the deployment phase took the marching grid out of that panel.
--
-- IT USED TO BE HELD OFF THE FLIGHT, on the grounds that the leg's HUD is deliberately spare and its
-- coach bubble lived where the strip would sit. Neither half holds. The bubbles anchor on the token
-- and on the Items button now, not on the corner; and the flight is the one leg where the figures are
-- being TAUGHT -- three fights with attrition carrying between them (Player.restore), a chest full of
-- potions, and a champion at the end of the trail. A player asked to spend a draught before the boss
-- with no bars on the screen is being asked to guess. What is spare on this leg is the button ROW
-- (backVisible, useVisible), which is a set of things to press; a readout is not clutter.
--
-- So there is no `partyVisible` any more: a test that is always true is not a test, and the flight is
-- the only thing it ever answered for.

-- A transient on-screen line an ability pushes when it fires (Xin heals X, Kaya forages, ...). Fades
-- over TOAST_LIFE; the newest sits on top. Capped so a flurry of wins can't stack off the screen.
local TOAST_LIFE = 3.2
function game:pushToast(text)
    game.toasts = game.toasts or {}
    table.insert(game.toasts, 1, { text = text, t = TOAST_LIFE })
    while #game.toasts > 5 do table.remove(game.toasts) end
end

-- Say what a walked-over marker just handed over (ui/overworld_map.lua's onPickup). A cache and a key
-- are the only two marks that pay out WITHOUT opening a panel -- they are simply taken as the token
-- crosses them -- so this toast is the whole of their feedback, and the only place the copper wedge on
-- the trail ever names itself. Materials are listed by name and count, sorted so the same haul always
-- reads the same way; underground they go straight into the bag (game:stowCacheHaul), and on a quest
-- road from town they ride the run in `cacheHaul` and are banked at the exit (game:bankHaul).
local function announcePickup(kind, payload)
    if kind == "key" then
        game:pushToast("Key taken -- it opens a barred gate")
        return
    end
    local parts = {}
    for id, n in pairs((payload and payload.materials) or {}) do
        local def = Material.get(id)
        parts[#parts + 1] = ((def and def.name) or id) .. " x" .. n
    end
    if #parts > 0 then
        table.sort(parts)
        game:pushToast("Supply cache: " .. table.concat(parts, ", "))
    end

    -- WHAT WAS BEHIND THE DOOR, and it is the reason the door was worth finding.
    --
    -- A secret's cache pays a SEALED piece on top of its materials -- drawn above the price band the
    -- floor is otherwise capped at (models/spoils.lua's SECRET_ABOVE), and unreadable until the
    -- Touchstone. Every other stop on the board pays inside that band, so this is the one place the rift
    -- hands up gear the road could not have given you, which is the sentence models/identify.lua has
    -- always said identification exists to make true.
    --
    -- Nil `floorLevel` pays nothing and that is how the campaign opts out, exactly as every other sealed
    -- draw does: a mystery blade on a road whose counter is three stops away is a reward with nowhere to
    -- collect it.
    -- ...AND IT IS NAMED ON A SCREEN RATHER THAN IN THE CORNER OF THE MAP. The materials above keep
    -- their toast -- a cache is the floor, and a line is the right size for it -- but the husk is the
    -- best thing the rift hands over anywhere, and a payout read after the player has stopped looking
    -- for one is a payout that arrived in silence. So it gets the chest's own reveal, which already
    -- knows how to draw a husk (ui/panels/loot_reveal.lua's `sealed`). The walk stops on its own: the
    -- map is only stepped while no panel is open (game.update).
    --
    -- GRANTED FIRST, REVEALED AFTER, which is the opposite order to the chest -- and it has to be. A
    -- chest's cell stays uncleared until its own Take, so a dismissal there costs nothing; this marker
    -- is already picked up by the time the pickup is announced, so a reveal that granted on Take could
    -- lose the find to an Esc. The panel here is a REPORT of something the company already has, which
    -- is why both its exits do the same thing.
    if payload and payload.secret then
        local found = Spoils.rollSealed({
            kind = "secret", floorLevel = game.quest and game.quest.floorLevel or nil,
        })
        if #found > 0 then
            for _, find in ipairs(found) do
                Identify.grant(game.player, find.id, find.floor)
            end
            local close = function() game.activePanel = nil end
            game.activePanel = LootReveal.new({
                encounter = { name = "The Vault" },
                description = "What the door was hiding. Nobody down here can read it.",
                sealed = found,
                onCollect = close,
                onCancel = close,
            })
        end
    end
end

-- Fire a companion overworld-ability event (models/overworld_ability.lua) for the active party, carrying
-- the per-run scratch (game.abilityState, reset each quest in enter), a toast notifier, and any event
-- extras (cell, spoils).
local function fireAbility(event, extra)
    local ctx = {
        player = game.player,
        party = game.player and game.player.roster,
        grid = game.grid,
        state = game.abilityState,
        notify = function(text) game:pushToast(text) end,
    }
    if extra then for k, v in pairs(extra) do ctx[k] = v end end
    OverworldAbility.dispatch(event, ctx)
end

-- Fire a RELIC event (models/relic.lua) for the run's held relics, on the same four traversal events the
-- abilities ride -- so a found relic and a companion perk react to the same step/win/fight without either
-- knowing about the other. Carries the run's relic-state (game.relicState) and returns the dispatch ctx,
-- whose `boons` a battleStart caller drains onto the party as opening statuses.
local function fireRelics(event, extra)
    local ctx = {
        player = game.player,
        party = game.player and game.player.roster,
        grid = game.grid,
        state = game.relicState,
        depth = game.depth,
        notify = function(text) game:pushToast(text) end,
    }
    if extra then for k, v in pairs(extra) do ctx[k] = v end end
    return Relic.dispatch(event, ctx)
end

-- Fire an ITEM event (models/item_hook.lua) for every piece of gear the company is wearing that
-- declares one. The third of the three dispatchers above, and the youngest: it exists because the
-- between-fight half of the relic shelf became gear when the shelf was parked (2026-09-17), and a
-- larder worn by a body has to be asked of the body rather than of the run.
--
-- No `state` of its own, which is the difference that matters: an ability and a relic each carry a
-- run-scoped scratch table, and an item's effect is a property of the item, so there is nothing to
-- keep between stops and nothing to reset at the mouth of the stair.
local function fireItems(event, extra)
    local ctx = {
        player = game.player,
        party = game.player and game.player.roster,
        grid = game.grid,
        depth = game.depth,
        notify = function(text) game:pushToast(text) end,
    }
    if extra then for k, v in pairs(extra) do ctx[k] = v end end
    return ItemHook.dispatch(event, ctx)
end

-- Open the Party screen over the overworld (same modal slot as the encounter panel).
local function openLoadout(after) -- `after`: see openConsumables
    -- During the flight tutorial, opening the loadout is the step that unlocks the equip lesson: the
    -- coach moves from pointing at the button to pointing at the stash.
    if game.coach == "loadout" then game.coach = "equip" end
    game.activePanel = Party.new({
        player = game.player,
        -- The Tactics tab is hidden until the first trip ends -- home to the city, or down onto floor
        -- two, whichever comes first (Descent.tacticsUnlocked) -- because the rule list is a shortcut
        -- past the thing being taught until the player has felt the thing. The flight leg is doubly
        -- excluded: it is before the city, and before any floor.
        tactics = game.tutorial ~= "flight" and Descent.tacticsUnlocked(game.player),
        -- The roll is the city's lesson too: a body on the flight leg has one job and no ladder to
        -- read, so the tab arrives with the town that explains it (Descent.classesUnlocked, stamped on
        -- the first hub visit). Read off the company rather than off this leg's tutorial flag, because
        -- the flag is not the whole of Act 0 -- the sweep's own fights are launched from here as
        -- ordinary encounters and carry none.
        classes = Descent.classesUnlocked(game.player),
        -- WHO IS ACTUALLY DOWN HERE, and WHAT THEY CAN ACTUALLY REACH. The same two narrowings the Use
        -- panel takes twenty lines up, gated on `game.descent` for the same reason: every other leg --
        -- the prologue's flight, an authored quest, the tutorial -- has no expedition and no stair, and
        -- passing nil leaves all of them exactly as they were.
        --
        -- THIS IS THE HOLE THE PACK WAS BUILT TO CLOSE. The law is that the stash stays in town, and it
        -- held on the Use panel and nowhere else: this screen showed the whole town shelf as a live drag
        -- source on floor nine, so a company could reach into the city from the bottom of the rift. The
        -- column shows the bag now, and the rail shows the four who are carrying it.
        party = game.descent and Descent.party(game.descent, game.player) or nil,
        -- ...and the bag on Act 0's road too, where every find lands (Player.findsToPack): a column
        -- showing the empty town shelf there would hide every chest the flight lesson just opened.
        pool = game.player and Player.findsToPack(game.player) and "pack" or nil,
        -- Clear the equip coach the instant the player equips something, not on panel close.
        onEquip = function()
            if game.coach == "equip" then game.coach = nil end
        end,
        onClose = function()
            game.activePanel = nil
            if game.coach == "equip" then game.coach = nil end -- lesson done (closed without equipping)
            if after then after() end
        end,
    })
end

-- A resumable run is an ordinary board quest -- NOT the prologue's flight tutorial, a scripted aftermath
-- leg, or any caller that reroutes completion with its own onComplete. Only those autosave an overworld the
-- player can quit and drop back into (states/menu.lua's Continue); a scripted leg has no hub to resume to.
-- Read after enter has set the three flags below.
local function runResumable()
    return not game.tutorial and not game.scripted and not game.onComplete
end

-- Drop the resumable-run autosave. A finished, abandoned, or lost quest must not leave a run on disk that
-- Continue would drop the player back into. Callers persist (Player.save) straight after so disk agrees.
-- No-op on scripted/tutorial legs, which never set activeRun in the first place.
local function clearRun()
    if game.player then game.player.activeRun = nil end
end

-- Forward-declared, and defined where the rest of the run plumbing is (search for its header). It is
-- named up here because the landing -- which sits above that block -- now leaves the player standing on
-- a board it has changed, and a change to the board that is not persisted is one a resume loses.
local saveRun

-- LOSING A FIGHT, which is now the only thing on the board that costs anything.
--
-- The rule inverted. It used to be that the objective was the only exit that banked: a wipe AND a
-- walk-out both restored the company from its entry snapshot, and they differed only in how the player
-- arrived. That was right while the board was a one-way trip. It is wrong now that a day is the unit --
-- with a voluntary exit keeping everything (toHub), a total wipe penalty makes the last fight before
-- you turn back an all-or-nothing coin flip, and the sensible play is to leave after the first cache.
--
-- ...AND IT NOW TAKES NOTHING AT ALL. It used to take injuries plus most of the run's gold and forging
-- stock (Player.loseHaul, deleted). Losing is a failure and this design does not price failures --
-- docs/the-count.md says so and then broke its own rule on this one line for a long time. What a lost
-- expedition costs is marks on the count, charged where a count exists to charge (the descent branch's
-- Descent.COUNT_WIPE); on this route there is no rift and no tally, so there is nothing to bill.
--
-- SO ALL THAT IS LEFT IS DROPPING THE RUN, and the function stays rather than folding into its callers
-- because "the expedition is over" is still one event with one name, and a seam with nothing in it
-- today is where the next thing that has to happen on a wipe will go.
local function wipeRun()
    clearRun()
    return true
end

-- WHERE A DESCENT GOES WHEN IT ENDS, which is now the same place a quest went: the city.
--
-- THE DESCENT IS THE GAME. It used to be a separate mode with its own front screen and its own save
-- file, and it ended by throwing a company away. Then the prologue became its on-ramp -- the avatar you
-- made, the Rowan sworn beside her, the guard at the capital's gate and the sponsor who cut in front of
-- the Adventurers' Guild -- and with it the mode joined the campaign's save. There is one company now,
-- so nothing is ever thrown away and every ending walks back up into the city it came from.
--
-- `outcome` is how it ended -- passed rather than inferred, because only the caller knows whether the
-- stair was taken as a victory or a defeat. It was "won", "wiped" or "left"; "left" is gone with the
-- Back button that produced it (see backVisible), and a wipe does not come through here at all any
-- more -- it wakes the company in the city with the run closed (onLoss). So the
-- one caller left is the
-- Hollow Crown, and this is the function that closes a FINISHED descent.
--
-- `keep` no longer means anything about a file, because there is no separate file. It survives as the
-- distinction between an ending that finished the RUN (the Hollow Crown) and one that finished an
-- expedition, and the gate reads it to know whether to offer the stair again.
local function endDescent(outcome, result, keep)
    result = result or {}
    result.outcome = outcome
    if not keep and game.player then
        -- The run is over. The company is not -- it walks back into the city with everything it kept,
        -- and the next descent starts a fresh stack of floors.
        --
        -- THE BAG COMES OFF HERE, which is the catch-all for every ordinary way a trip ends. The wipe
        -- and the climb-out unpack inline instead, because on those two the ORDER matters against a
        -- pile and a re-baseline; this is the one that catches everything else, and unpacking twice is
        -- a no-op on an empty bag rather than a thing to guard against.
        Player.unpack(game.player)
        -- Relics last one trip (models/relic.lua). The screen's run first: after a quit-and-Continue
        -- it is the copy carrying the relics, and `descentRun` is a sibling restored from the profile.
        Descent.closeRunFights(game.player, game.descent or game.player.descentRun) -- next run skips them
        Relic.endTrip(game.descent or game.player.descentRun, game.player)
        game.player.descentRun = nil
    end
    Player.save()
    State.switch(require("states.hub"))
end

-- WHAT THIS RUN IS CARRYING, and would lose by getting wiped.
--
-- Read by DIFFING the live company against the entry snapshot rather than by tallying at each grant.
-- That is the whole reason it can be trusted: a chest, a fight's spoils, an event's gift, a relic's
-- payout and anything added later all land in the same places, and none of them has to remember to
-- report. There is no ledger to fall out of step with the stash.
--
-- Positive differences only. Drinking a potion the company marched in with is not a negative find, and
-- gold spent at the Merchant is not at stake -- a rollback would hand it back. What is shown is what a
-- wipe would actually take.
function game:refreshHaul()
    local run = game.player and game.player.activeRun
    local entry = run and run.entry
    if not entry then game.haul = nil return end

    -- Through Player.atRisk rather than a tally of its own, so the number quoted at the stair and the
    -- finds the toll actually lifts are one answer asked twice. They used to be two counts computed the
    -- same way in two files, which is exactly how a readout goes quietly false.
    --
    -- THE LOADOUT NO LONGER MARKS THEM. A gold arrow sat on every found piece in the Armory reading
    -- "dropped if you fall", which stopped being true the day a wipe stopped taking anything, and a
    -- badge that names a loss the game cannot inflict teaches the player to hoard against nothing. The
    -- toll is the set's only live reader now, and it quotes a COUNT at the gate rather than pointing at
    -- particular items -- which finds she hands over was never a question the player was asked.
    -- THE ITEMS, off the same atRisk keys the toll spends rather than tallied at the grant, for the
    -- reason this whole function is a diff. There was a second figure here -- what the VALUABLES among
    -- them were worth -- and it went with the valuables themselves (models/spoils.lua's END_PURSE): an
    -- end pays coin now, so the takings are in `gold` below with everything else the run earned.
    local items = 0
    for _, n in pairs(Player.atRisk(game.player, entry)) do
        items = items + n
    end

    -- Stock is counted off the stash and the pack on both sides (Material.tally reads a snapshot the same
    -- way it reads the live company), since a material is a stack in those lists now.
    local materials = 0
    local was = Material.tally(entry)
    for id, n in pairs(Material.tally(game.player)) do
        local gained = (n or 0) - (was[id] or 0)
        if gained > 0 then materials = materials + gained end
    end
    -- The run's unbanked cache haul rides on the map, not the player, until the objective pays it out --
    -- so it has to be added by hand or the readout would under-report the very thing the caches exist
    -- for (models/spoils.lua, states/game.lua's objective branch).
    for _, n in pairs(game.map and game.map.cacheHaul or {}) do materials = materials + (n or 0) end

    -- Gold gained, which is now the whole of what the run earned in coin: the wage every fight pays, the
    -- purse an end adds on top of it, and an errand's authored payout.
    local gold = math.max(0, (game.player.gold or 0) - (entry.gold or 0))

    game.haul = (items > 0 or gold > 0 or materials > 0)
        and { items = items, gold = gold, materials = materials } or nil
end

-- WHAT THE CIRCLE'S GATE READS RIGHT NOW (models/descent.lua's Descent.gateState). This is the only
-- place the board is counted for it, so the plate, the refusal and the toll all quote one answer.
--
-- Nil outside a descent, and on a floor whose stair nobody is standing on: the bottom has no sin and
-- the Crown bars nothing.
function game:stairGate()
    local run = game.descent
    if not run then return nil end
    -- A hunt's quarry is barred by nothing: no circle's gate stands in front of it.
    if game.isHunt() then return nil end
    local depth = Descent.depth(run)
    local sin = Descent.isGeneralFloor(depth) and Descent.sinAt(run, depth) or nil
    if not sin then return nil end

    -- THE FLOOR, COUNTED ONCE. Fights only -- a cache, a camp and a reliquary are not things left alive
    -- -- and the ward is counted apart, since beating it is its own condition rather than one more body.
    local cleared, total, wardDown = 0, 0, true
    local grid = game.grid
    for y = 1, (grid and grid.rows or 0) do
        for x = 1, grid.cols do
            local cell = grid.cells[y][x]
            local enc = cell.encounter
            if enc then
                if enc.wardFor then
                    wardDown = cell.cleared == true
                elseif enc.kind == "combat" or enc.kind == "elite" then
                    total = total + 1
                    if cell.cleared then cleared = cleared + 1 end
                end
            end
        end
    end

    -- CIRCLES SEALED, EVER, not this run's -- Pride is asking what this company has done, and a tally
    -- that reset with the expedition would make her gate unreachable in a mode that resets.
    local sealed = 0
    for _ in pairs((game.player and game.player.standing) or {}) do sealed = sealed + 1 end

    local st = Descent.gateState(sin, {
        fightsCleared = cleared,
        fightsTotal = total,
        wardDown = wardDown,
        carrying = haulCount(run),
        sealed = sealed,
        paid = (run.tollPaid or {})[tostring(depth)] == true,
    })
    st.sin = sin
    st.depth = depth
    return st
end

-- PAY THE STAIR. `n` finds come off the mule -- the run's own finds, never the kit the company marched
-- down with, which is exactly the set Player.takeAtRisk already knows how to lift (it is what a wipe
-- drops). Taking the cheapest reading of "what you are carrying" is deliberate: the toll is a share of
-- the HAUL, and a stair that could reach into somebody's hand for their sword would be a robbery rather
-- than a price.
--
-- Marked per FLOOR, so a company that pays, climbs out and comes back down does not pay twice for the
-- same stair -- and a different circle's toll on a later floor is its own bill.
function game:payToll(n)
    local run = game.descent
    if not (run and game.player and n and n > 0) then return end
    local dropped = Player.takeAtRisk(game.player, run.entry) or {}
    -- takeAtRisk lifts the WHOLE haul, so the remainder goes straight back -- this is a share, not a
    -- confiscation. Sorted out here rather than by asking it for a subset, because "which particular
    -- finds" is not a question the player was asked and must not become one.
    for i = n + 1, #dropped do Player.stow(game.player, dropped[i]) end
    run.tollPaid = run.tollPaid or {}
    run.tollPaid[tostring(Descent.depth(run))] = true
    game:pushToast("She takes " .. math.min(n, #dropped) ..
        (n == 1 and " find" or " finds") .. " and stands aside")
    game:refreshHaul()
    saveRun()
end

-- The haul as a plain phrase ("4 items, 210 gold, 6 stock"), or nil when the run has found nothing.
-- One writer for it, so every surface that names what the expedition is carrying names it the same way.
-- It fed the defeat panel too, until a loss stopped taking anything; what is left reads it at the way
-- out, where the question is what climbs the stair rather than what a wipe would take.
function game:haulPhrase()
    if not game.haul then return nil end
    local parts = {}
    if game.haul.items > 0 then
        parts[#parts + 1] = game.haul.items .. (game.haul.items == 1 and " item" or " items")
    end
    if game.haul.gold > 0 then parts[#parts + 1] = game.haul.gold .. " gold" end
    if game.haul.materials > 0 then parts[#parts + 1] = game.haul.materials .. " stock" end
    return table.concat(parts, ", ")
end

-- WHAT A STOP LEAVES BEHIND, as a phrase ("2 Iron Scrap, Salt Iron"), or nil for a stop that salvages
-- nothing (everything that is not a fight).
--
-- Reads the same Spoils.materials the win will actually grant, with the same arguments, rather than
-- reproducing its table here -- so the telegraph cannot drift from the payout. A floor that promised
-- stock the fight then did not leave would be worse than promising nothing.
--
-- Ordered by name so two reads of the same marker never rearrange themselves under the cursor; `pairs`
-- over the result is unspecified.
function game:payoutPhrase(enc)
    -- `pack` is a fight and salvages like one (see onWin), so the marker telegraphs the same stock. A
    -- pile with no cast on it is not a fight and promises nothing. The third reading of the one question
    -- (Encounter.opensBattle) -- what pays salvage is what runs the arena, and a hover that promised
    -- stock off a wider test than the branch that hands it over would be the same lie the border is.
    if not EncounterModel.opensBattle(enc) then return nil end
    local got = Spoils.materials({
        kind = enc.kind, tier = enc.tier, houseMaterial = game.houseMaterial,
    })
    local parts = {}
    for id, n in pairs(got) do
        local def = Material.get(id)
        if def then parts[#parts + 1] = { name = def.name or id, n = n } end
    end
    if #parts == 0 then return nil end
    table.sort(parts, function(a, b) return a.name < b.name end)
    local out = {}
    for i, p in ipairs(parts) do
        out[i] = (p.n > 1 and (p.n .. " ") or "") .. p.name
    end
    return table.concat(out, ", ")
end

-- WHAT THE LAST FIGHT COST THE BODIES IN IT. states/battle.lua records who ended a fight down --
-- carried out on a win, simply down on a loss -- on `battle.fallen`, and this turns that into injuries
-- that outlive the run (models/injury.lua).
--
-- Read off the battle state rather than handed through the callback because there is nowhere to hand
-- it: onWin takes the spoils and onLoss takes nothing, and threading a second argument through both
-- would mean touching every launcher in the file for one of them. The field is cleared on every
-- battle.enter, so a stale list cannot be read twice.
--
-- The toast is the point of doing this here rather than silently in a model: an injury nobody is told
-- about is a bug report about the hub's healing.
--
-- `chars` is who fell, for the one caller that has no battle state to read it off: a fight WALKED OFF
-- (Muster.canWalkOver) is resolved against a combat object nobody ever entered a state for, so
-- states/battle.lua's field would hold whatever the last real fight left in it. Everything else omits
-- it and takes that field, which is the ordinary case.
function game:inflictInjuries(chars, kind)
    -- Asked BEFORE the ledger moves, because Injury.inflict is what writes the one-way mark. See the
    -- coach below: this is the only moment the answer is still "never".
    local firstEver = not Injury.everInjured(game.player)
    -- ...and the second mark, which becomes true on a different day: the first injury that stamps a
    -- BADGE rather than a band (models/injury.lua's Injury.everBadged). Two lessons, two ledgers --
    -- one flag read twice would spend the second lesson on the first injury, which is Blood Loss by
    -- script and has no badge to teach.
    local firstBadge = not Injury.everBadged(game.player)
    local fallen = chars or require("states.battle").fallen
    local hurt = Injury.inflict(game.player, fallen, kind)
    -- Named off the instances the battle handed back rather than looked up by id: these ARE the
    -- roster's own tables, and a companion's name can be the one the player typed at creation.
    local byId = {}
    for _, char in ipairs(fallen or {}) do byId[char.id] = char end
    for _, id in ipairs(hurt) do
        local char = byId[id]
        game:pushToast(((char and char.name) or "Someone") .. " is injured")
    end

    -- ...AND WHATEVER THE GROUND DID TO THEM, which is a second source and a different one: a trap
    -- records an intent on the combat object (models/trap.lua's ctx.injure) because combat has no
    -- player to charge. Drained here, where it does -- the same "the battle records, the launcher
    -- charges" split `battle.fallen` keeps, and the reason neither has to know about the other.
    --
    -- Named kinds only, deliberately: a trap that breaks a leg says so, and one that wanted a roll can
    -- pass nothing and take one.
    --
    -- ONE INJURY PER FIGHT PER BODY, and it has to be enforced HERE rather than trusted to
    -- Injury.inflict -- that call dedupes within a single list, and this is a second call. A body that
    -- was dropped down the shaft and then carried out of the fight it landed in has had one bad fight,
    -- which is the rule the fall above already keeps; without this it would be charged twice for the
    -- same few seconds. The fall wins, because it is the thing the player watched happen.
    local combat = (chars == nil) and require("states.battle").combat or nil
    local dealt = combat and combat.dealtInjuries
    if dealt then
        combat.dealtInjuries = nil
        local already, byRosterId = {}, {}
        for _, id in ipairs(hurt) do already[id] = true end
        for _, char in ipairs((game.player and game.player.roster) or {}) do byRosterId[char.id] = char end
        for _, row in ipairs(dealt) do
            local char = byRosterId[row.charId]
            if char and not already[row.charId] then
                already[row.charId] = true
                if #Injury.inflict(game.player, { char }, row.kind) > 0 then
                    hurt[#hurt + 1] = row.charId
                    byId[row.charId] = char
                    game:pushToast((char.name or "Someone") .. " is injured")
                end
            end
        end
    end

    if firstEver and hurt[1] then
        game.coach = "injury"
        game.coachChar = hurt[1] -- whose row the bubble points at; the toasts name the rest
    elseif firstBadge and Injury.everBadged(game.player) then
        -- THE SECOND LESSON, once ever: the first time a fall deals something that is not a band. It
        -- points at the same row for the same reason -- that is where the body is -- but it is naming
        -- the thing the strip CANNOT show, which is why it is a second bubble and not a longer first
        -- one. Never both in one beat: the branch is exclusive, so a company whose very first injury
        -- somehow carried a badge learns the band first and meets this one on the next bad fight.
        for _, id in ipairs(hurt) do
            if Injury.count(game.player, id) > 0 then
                game.coach = "injury_badge"
                game.coachChar = id
                break
            end

    -- THE FIRST ONE IS TAUGHT, and only the first. A toast says who; it does not say what an injury IS,
    -- and the mark it leaves -- the dark cap on that body's bar in the party strip -- is a thing the
    -- player has never seen before and will now be routing around for the rest of the expedition. So
    -- the very first time anybody in the company is carried out, the strip's own row gets a coach
    -- bubble naming it (drawCoach's "injury" branch).
    --
    -- ARMED HERE, WHICH IS ALSO WHY A WIPE NEVER SEES IT. Every wipe path calls this and then leaves
    -- the map inside the same function -- the haul is cut, the run is dropped, and the next screen is
    -- the city (or the Gate). A bubble pinned to an overworld that is already gone draws nothing, and
    -- there is nothing left for it to point at either: the surface sets every bone the moment the
    -- company is standing on it -- it does not any more (the Ward does), so a wiped company has a mark on a
    -- bar to be taught. The split falls out of where each path ends rather than out of a flag -- a
    -- company still standing on the board learns the mark, a company standing in a town has nothing to
    -- learn yet and will be taught by the first body carried out of a fight it survives.
        end
    end
    return hurt
end

-- HOW FAR THE COMPANY CAN SEE, re-resolved. The map widget's radius is settled once at enter; this puts
-- the Dark on top of it, takes it off again when the stretch runs out, and re-reads the packs whenever
-- the kit can have changed.
--
-- A separate call rather than a field on the widget because the radius has TWO owners that move under
-- it: the dark, and what the company is carrying. `darkFor` counts DOWN IN STEPS (game:onArrive), not
-- seconds: a hazard measured in wall-clock would punish a player who stopped to read a tooltip, and what
-- the dark is actually taking is ground covered blind.
function game:applyVision()
    if not (game.map and game.player) then return end
    -- THE DARK TAKES THE BASE TO NOTHING, and the torch is what stands on top of it. At zero the company
    -- reads only the place it is standing in and steps into whatever is beside it blind -- which is what
    -- "covering ground blind" has always meant here. A light in the packs puts one step back
    -- (models/player.lua's Player.visionBonus), so the hazard costs a lit company its lookahead and an
    -- unlit one its footing: the same bite, priced against what they thought to bring.
    local base = ((game.darkFor or 0) > 0) and 0 or Player.VISION
    local r = base + Player.visionBonus(game.player)
    local was = game.map.visionRadius
    game.map.visionRadius = r
    -- A LIGHT LIGHTS ITS RING THE MOMENT IT IS PICKED UP, rather than at the next step. A torch pulled
    -- out of a chest and put in a pack widens the fog from where the company is STANDING -- waiting for
    -- a step would make the purchase read as broken for exactly as long as the player stood still
    -- looking at it. Only on a widening: the dark narrows sight and must not re-reveal anything.
    --
    -- IT FIRES NO STEP HOOK, deliberately, and the cells it turns up are not counted for anything. The
    -- per-step relics (the Poacher's Map's explore-for-coin, a Vice's road-toll) are paid by WALKING,
    -- and a pickup is not a step -- routing this through onArrive would let a road-toll be sprung by
    -- closing a panel. The cost is that the ring a new torch lights is a ring the Map does not bill for,
    -- once, which is the right side to err on: it can under-pay, never mint.
    if game.grid and r > (was or 0) then
        game.grid:reveal(game.map.px, game.map.py, r)
    end

    -- THE CHARM SWEEPS FOR BAD GROUND, from wherever the company is standing.
    --
    -- Here rather than on a step for the same reason the torch's ring is: a Trap Sense Charm pulled out
    -- of a chest should light up the floor around the company at once, not at their next move -- a
    -- purchase that reads as broken while you stand looking at it is the thing this seam exists to
    -- prevent.
    --
    -- FOUND IS FOUND, AND IT STAYS FOUND. The mark rides in the cell and therefore in the kept board
    -- (Descent.keepFloor, on the run), so a trap the company mapped is still marked when it walks back
    -- over the floor within the run, even if the charm has since been sold. That is the same promise a found secret door carries, and it is
    -- most of what makes the charm worth its grid cell: it is buying MAP, not a permanent sense.
    --
    -- A FOUND TRAP IS NEVER SPRUNG BY WALKING ON IT (ui/overworld_map.lua's arrive), so the reveal is
    -- the whole mechanic -- there is no separate disarm verb and nothing to press.
    local reach = Trap.detectRadiusFor(game.player)
    if game.grid and reach > 0 then
        for y = 1, game.grid.rows do
            for x = 1, game.grid.cols do
                local c = game.grid.cells[y][x]
                if c.trap and not c.trap.found and not c.trap.sprung
                    and math.abs(x - game.map.px) + math.abs(y - game.map.py) <= reach then
                    c.trap.found = true
                end
            end
        end
    end
end

-- THE FLOOR GAVE WAY. Spend the trap on the company and say what it cost.
--
-- SAID AS A LINE RATHER THAN A PANEL, and that is the whole register of the thing. A trap is not a
-- decision -- by the time this runs the company is standing on it and there is nothing to press -- so a
-- modal would stop the game to report weather. The party strip is already on screen showing the bars
-- this just moved, which is the readout; the toast names WHY they moved.
--
-- THE NAME IS THE BLUEPRINT'S, so "Spike Trap" here and "Spike Trap" in a battle are the same object
-- to a player who has met one planted (data/traps/, models/trap.lua).
function game:springTrap(cell)
    local def = cell and cell.trap and Trap.defs[cell.trap.id]
    if not def then return end
    local hurt = Trap.springOn(game.player, def)
    local n = 0
    for _ in pairs(hurt) do n = n + 1 end
    if n > 0 then
        game:pushToast((def.name or "A trap") .. " -- " .. n ..
            (n == 1 and " body hurt" or " bodies hurt"))
    else
        -- It fired and everybody shrugged it off. Said anyway: a trap that reports nothing reads as a
        -- trap that did not go off, and the player would go on walking blind believing the ground safe.
        game:pushToast((def.name or "A trap") .. " -- the company takes it and walks on")
    end
    require("models.sound").play("battle.hit")
    saveRun()
end

-- Piles are gone (models/descent.lua, "What the company dropped where it fell -- DELETED"), so there is
-- nothing to mark: a wipe drops nothing, and the company walks out of a lost fight holding everything it
-- was holding when it walked in. Kept as a no-op seam rather than deleted at every call site, because
-- "the things lying on this floor may have changed" is still a real event this screen owns -- a chest
-- taken, a cache opened -- and the next thing that has to draw one goes here.
function game:markBodies()
end

-- THE LANDING. The circle's guard is face-down on the stair, and the stair is open.
--
-- IT USED TO BE AN EXTRACTION PROMPT, and deleting that question is the point rather than a
-- simplification. It asked "is what you are carrying worth more than what is below?", which is the right
-- question for a mode that banks -- and this one does not (models/descent.lua). Climbing out ended the
-- run and handed the player nothing they could spend, spend against, or beat next time; descending
-- risked a haul that evaporated on the way out anyway. BOTH ANSWERS PAID ZERO, so the choice was
-- between finishing the session and not finishing it, dressed as a decision about loot. Seven floors of
-- tension rested on a stake that was not there.
--
-- So the mode has one win now -- the Hollow Crown -- and the landing stops being an exit. What it is
-- instead is the beat the references all put here: you have just killed something with a name, and it
-- was carrying something. A slate of three off the beaten circle's own shelf, one taken, the other two
-- gone with it. Which circles the shuffle dealt you is now what a run's build is made of, and the seven
-- orders stop being seven orders of the same run.
--
-- AND IT NO LONGER TAKES THE STEP DOWN. Both of its buttons used to, so beating the guardian ended the
-- floor whether or not the company was finished with it -- see Descent.openStair for what that cost.
-- What this beat does now is credit the circle, hand over what she was carrying, and open the stair as
-- a tile behind her. Going down is a walk the player takes afterwards, and the panel is the reward for
-- the fight rather than the door out of the floor.
--
-- Deliberately NOT closeable: the slate is dealt once and dropped the moment this closes (`run.landing`),
-- so a dismissal that was not an answer would throw the boon away without ever having said so.
--
-- `cell` is the objective tile just cleared -- the ground the stair opens on. Nil on a resume, where
-- the board already came back with its stair on it and only the undealt boon is outstanding.
function game:openLanding(cell)
    local run = game.descent
    if not run then return end
    Descent.clearFloor(run, game.player)

    -- CIRCLES BEATEN, banked on the player so the tally outlives the run that earned it.
    --
    -- IT NO LONGER OPENS ANYTHING. This used to be the wiring that put a house in the city -- a beaten
    -- circle unlocked its shop -- which was a patch applied when the Quest Board was retired and seven
    -- doors could no longer open at all. It put every class's shelf behind fourteen floors of descent in
    -- a different order each run, so the only way to equip a class was to go deeper than that class's
    -- gear would have carried you. A house opens on the first errand it posts on a floor now
    -- (models/errand.lua) and this number is read by exactly one thing: the "Circles beaten:" line on the
    -- terminal card (models/descent.lua's Descent.account).
    --
    -- Credited ONCE per circle, on the general's floor, by the same test the run's own tally uses --
    -- getting past her honour guard is not getting past her.
    if Descent.isGeneralFloor(Descent.depth(run)) and game.player then
        local sin = Descent.sinAt(run, Descent.depth(run))
        if sin then
            game.player.standing = game.player.standing or {}
            game.player.standing[sin.vendor] = (game.player.standing[sin.vendor] or 0) + 1
        end
    end

    -- A CLEARED CIRCLE PAID CROSSING TOKENS HERE -- two of them, on the general's floor -- and that was
    -- the whole of how a descent grew its roster. The Crossing is retired: a companion is met at their
    -- house's opener and joins at that house's counter, so clearing a circle no longer pays toward the
    -- company at all. What it still pays is the guardian's own piece, below.
    --
    -- WORTH SAYING OUT LOUD RATHER THAN LEAVING AS A GAP: this is a reward hole, not a tidy-up. A circle
    -- used to hand over something that outlived the run, and now it does not.

    -- WHAT WAS ON THE BODY, and it is the body's OWN piece rather than a hand of cards.
    --
    -- THIS DEALT A RELIC SLATE: three for a general, two for her lieutenant, drawn off a weighted shelf
    -- leaning toward the circle just beaten. Both ranks paid the same currency and differed only in the
    -- WIDTH of the offer, which made a general a slightly wider lieutenant.
    --
    -- What each of them pays now is a unique authored object that was hers -- Ira's mail, the Codex, the
    -- Bottomless Purse -- and it survives the run, where a relic never did (models/descent.lua's DROPS,
    -- which carries the whole argument and the gaps still to be authored). Three consequences worth
    -- naming:
    --
    --   there is no CHOICE here any more, so there is no slate to pin to the run for a resume to
    --   re-deal, and `run.landing` goes with it;
    --
    --   the piece goes to the STASH, not to the run's relic state. The point of it is that it outlives
    --   the company that took it;
    --
    --   an exhausted list -- a second playthrough, or a rank whose mirror is not authored yet -- pays
    --   that house's forge stock instead, so the stair is never silent.
    local wasGeneral = Descent.isGeneralFloor(Descent.depth(run))
    local beaten = Descent.sinAt(run, Descent.depth(run))
    local dropId = Descent.dropFor(game.player, beaten, wasGeneral)

    -- THE WAY DOWN, OPENED. Done here rather than after the announcement so the board is already changed
    -- before anything is drawn over it: a player who quits with the notice still on screen comes back to
    -- a floor whose stair is standing open. What the naming below then says about the circle underneath
    -- belongs to the stair, and is said there -- at the moment the player commits to the step rather than
    -- at the moment they cannot.
    game:openStairDown(cell)
    run.landing = nil -- no slate to re-deal; a resume finds the stair open and nothing outstanding

    -- WHO IS BEING NAMED. The general by name on her own stair; her lieutenant by name on the floors above
    -- it (Descent.guardianName), which is what tells the two ranks apart now that both of them pay.
    local felled = Descent.guardianName(beaten, wasGeneral)
    -- WHO WENT DOWN, and only that. What she was CARRYING used to be said on this same line -- the piece,
    -- or the house stock that stands in for it, or the gold that stands in for that -- and a reward
    -- announced in the corner of the map is a reward the player reads after they have stopped looking for
    -- one. All three are named on the victory screen now, as cards beside the salvage, before this toast
    -- is ever drawn (states/game.lua's previewObjectiveReward -> ui/panels/battle_summary.lua). What is
    -- left here is the news, which is what a toast is for: a general is dead and the floor knows it.
    if felled then game:pushToast(felled .. " is beaten") end
    if game.player then
        if dropId then
            local item = Item.instantiate(dropId)
            -- A full bag puts her piece down on the stair's cell rather than over the ceiling.
            if game.descent and not game:bagTakes(item) then
                game:leaveOnGround({ item }, cell)
            else
                Player.stow(game.player, item)
                Player.markNew(game.player, Player.NEW_STASH, dropId)
            end
        else
            -- NOTHING OF HERS LEFT, so the house pays in its own stock -- the material its bench bills in
            -- (models/material.lua). It is the one payout that cannot run out and the one that still says
            -- whose circle this was, which is more than gold could do.
            local houseMat = beaten and Material.houseFor((Vendor.get(beaten.vendor) or {}).class)
            if houseMat then
                local over = Player.addMaterial(game.player, houseMat, Descent.SPENT_SET_STOCK)
                local spill = {}
                while over > 0 do
                    local stack = Material.instantiate(houseMat, over)
                    if not stack then break end
                    spill[#spill + 1] = stack
                    over = over - (stack.quantity or over)
                end
                game:leaveOnGround(spill, cell)
            else
                Player.addGold(game.player, Descent.SPENT_SET_GOLD)
            end
        end
    end
    -- ...and the stair the board now carries, which is the state worth losing least.
    --
    -- STILL NO PANEL HERE, and now for a better reason than the one that used to sit in this space. The
    -- old note asked whether a general's defeat deserved more than a line in the corner and declined to
    -- answer, because the only answer on offer was a chooser with one object in it. The answer turned out
    -- to be that it deserved the screen the game ALREADY draws for a won fight: the piece, the house stock
    -- that stands in for it, and the tokens below are all named on the victory panel now, one beat before
    -- this function runs. Opening a second panel here would report the same payout twice.
    --
    -- The tokens are still GRANTED here rather than on that screen -- the panel only ever displays, which
    -- is the rule that keeps a preview from becoming a second payout (see game:previewObjectiveReward).
    --
    -- ...AND A RELIC SLATE, ON A STAIR BEATEN FOR THE FIRST TIME THIS RUN (models/relic.lua, marked on
    -- the run's relic state). Dealt onto the trip's state before it is shown, so a quit with the cards up
    -- comes back to the same three.
    if Relic.offerStair(game.relicState, game.player, Descent.depth(run),
            { depth = game.depth, sin = beaten and beaten.id }) then
        game:openRelicOffer()
    end
    saveRun()
end

-- THE RELIC WAITING TO BE ANSWERED (models/relic.lua's `state.offer`): the first-time stair's pick of
-- three, or the one an elite dropped. Opened by the source that dealt it and again on a resume, which is
-- why it reads the offer off the trip's state rather than being handed one. Taking or skipping both
-- spend it. No-op when nothing is waiting.
function game:openRelicOffer()
    local state = game.relicState
    local offer = state and state.offer
    if not (offer and offer.ids and #offer.ids > 0) then return end
    local function answer(id)
        local _, n = Relic.answerOffer(state, id)
        if id then
            local name = (Relic.info(id) or {}).name or id
            game:pushToast((n and n > 1) and ("Relic deepened: " .. name .. "  x" .. n)
                or ("Relic taken: " .. name))
        end
        game.activePanel = nil
        saveRun()
    end
    local function row(id) return { id = id, info = Relic.info(id), held = Relic.count(state, id) } end
    if offer.source == "elite" then
        local id = offer.ids[1]
        game.activePanel = RelicReveal.new({
            title = "Relic Found",
            relic = row(id),
            onTake = function() answer(id) end,
            onLeave = function() answer(nil) end,
        })
    else
        local rows = {}
        for _, id in ipairs(offer.ids) do rows[#rows + 1] = row(id) end
        -- A PAID REROLL (Relic.rerollOffer): three other cards for gold, dealt off the run's seed.
        local price = Relic.rerollPrice(offer)
        game.activePanel = RelicOffer.new({
            title = "Choose a Relic",
            prompt = "Take one, or skip. Relics last until you leave the rift.",
            leaveLabel = "Skip",
            offer = rows,
            onTake = function(entry) answer(entry.id) end,
            onLeave = function() answer(nil) end,
            reroll = price and {
                price = price,
                enabled = (game.player and game.player.gold or 0) >= price,
                onReroll = function()
                    if Relic.rerollOffer(state, game.player, game.descent and game.descent.seed) then
                        saveRun()
                        game:openRelicOffer()
                    end
                end,
            } or nil,
        })
    end
    game:teachRelics()
end

-- OPENING THE STAIR: the tile the guardian was holding stops being the floor's objective and becomes
-- the way down (models/descent.lua's Descent.openStair, which is where the argument for this lives).
--
-- Two things happen here that the model half cannot do, because both are about the SCREEN:
--
--   the token steps back off it. The company is standing on the ground it just fought for, and a stop
--     is only ever entered by ARRIVING at it (ui/overworld_map.lua) -- so a stair left underfoot would
--     be one the player had to walk away from before it could be used, which is exactly the shape of a
--     thing that reads as broken. Stepping back one tile, the way a tutorial retry does
--     (OverworldMap:retreatFromEncounter), puts it in front of them instead.
--   it is said out loud. Without a line the whole change is one marker swapping shape on the tile the
--     party is standing on, which is the least visible square on the board to put news in.

function game:openStairDown(cell)
    if not Descent.openStair(cell) then return end
    -- (prowl) The stair is beaten: the rest of this floor prowls at half rate (Descent.prowlScale).
    if game.descent then game.descent.stairBeaten = true end
    if game.map and game.map.retreatFromEncounter then game.map:retreatFromEncounter() end
    game:pushToast("The way down is open")
end

-- ---------------------------------------------------------------------------
-- A trip: the ground, and the several pieces of work standing on it
-- ---------------------------------------------------------------------------
--
-- A run used to BE a quest -- one objective, one payout, one trip home. It is a place now: the player
-- travels to a ground and everything the houses have posted there is on the board at once, each on its
-- own dead end (models/quest.lua's Quest.trip). The day is spent on entering, whatever you come home
-- with, and clearing one piece of work leaves you standing on the map with the others still out there.
--
-- Everything below reads through these three, so the single-quest legs -- the prologue's flight, the
-- debut's walk, every descent floor -- come through unchanged as a trip of one.

-- The board entry behind an objective cell, or nil. A cell carries only the quest ID (the spec can hold
-- a composition function and the board is serialized whole into the save), so this is the lookup back.
local function questAt(cell)
    local id = cell and cell.encounter and cell.encounter.questId
    if not id then return game.quest end
    for _, q in ipairs((game.quest and game.quest.quests) or {}) do
        if q.id == id then return q end
    end
    return game.quest
end

-- ...and its objective spec: what is fought there, what scene it opens with, how deep it is.
local function objectiveAt(cell)
    local mp = (game.quest and game.quest.map) or {}
    local enc = cell and cell.encounter
    local id = enc and enc.questId
    if id then
        for _, spec in ipairs(mp.objectives or {}) do
            if spec.questId == id then return spec end
        end
    end
    -- THE WARD IS THE OTHER END WITH NO QUEST ID ON IT (models/descent.lua's floorObjectives), and the
    -- fallback below is what it used to hit: a warded circle's lieutenant resolved to the STAIR's spec,
    -- so her tile opened the general's fight, the stair gate barred it as though it were the stair, and
    -- winning it ran the landing -- crediting the circle, paying the general's piece, and opening a
    -- second way down beside the real one. Matched on the mark the cell carries, exactly as an errand is
    -- matched on its quest id.
    if enc and enc.wardFor then
        for _, spec in ipairs(mp.objectives or {}) do
            if spec.wardFor == enc.wardFor then return spec end
        end
    end
    -- A LEAD-IN (models/hoard.lua) is the third end with no quest id, matched on its own mark.
    if enc and enc.leadIn then
        for _, spec in ipairs(mp.objectives or {}) do
            if spec.leadIn == enc.leadIn then return spec end
        end
    end
    return (mp.objectives and mp.objectives[1]) or mp.objective
end

-- What is left to do on this ground: one row per piece of work, in board order, each with whether it
-- has been taken. THE run's title now (game:drawChecklist) and the thing that decides when the day is
-- over. Cleared rows keep their place -- what you did not take is read against what you did.
--
-- EACH ROW SAYS WHAT THE WORK IS, not what it is called. A quest's title -- "The Haunted Mill", "The
-- Sunken Sanctum" -- names a place without saying a thing about what the company is meant to do when it
-- gets there, and a checklist of titles is a list of nouns the player cannot act on. `work` is the
-- objective's own sentence, written by the same hand the battle HUD's objective line is
-- (Combat.objectiveGoal), so the promise made on the map is word for word the one the fight opens with.
-- The title stays on the row as `name` -- the map marker and the battle's own header still use it.
function game:worklist()
    local out = {}
    for _, q in ipairs((game.quest and game.quest.quests) or {}) do
        -- A COMPANION'S ASK NOBODY HAS AGREED TO YET is not on the list. Both ends of a
        -- recruit are seated when the floor is built (models/descent.lua), so the ask is
        -- standing out there before the body who wants it has been met -- and a checklist row
        -- for work the player was never asked for is the run promising something on their
        -- behalf. Required inline rather than closed over: this file sits against Lua 5.1's
        -- 60-upvalue ceiling per function.
        if not require("models.errand").unaskedPosting(game.player, q.id) then
        local spec = (q.map or {}).objective or {}
        -- A `meet` objective has no win condition to phrase: nothing is fought there, the company just
        -- has to arrive and the scene plays (see the meet branch in game:openEncounter).
        local work = spec.meet and "Reach the meeting" or Combat.objectiveGoal(spec.win)
        out[#out + 1] = {
            id = q.id, name = q.name, work = work,
            -- WHO POSTED IT, carried through so the row can wear that house's mark
            -- (ui/vendor_icons.lua) -- the same mark standing on the tile out on the board. The row is
            -- where the mark is glossed: here it sits beside the sentence saying what the work is.
            sponsor = q.sponsor,
            done = (game.tripDone or {})[q.id] == true,
        }
        end
    end
    -- ...and the title comes BACK on any row a second row reads identically to. A fight names who it is
    -- against and no two of those agree, but the ground objectives do not name anything of their own:
    -- two quests posted here that both want a post held are two rows reading "Hold the marked ground",
    -- which is true of each and tells the player nothing about either -- least of all which of the two
    -- the tick belongs to. The name is the only thing that separates them, so it is spent here.
    local seen = {}
    for _, row in ipairs(out) do seen[row.work] = (seen[row.work] or 0) + 1 end
    for _, row in ipairs(out) do
        if seen[row.work] > 1 then row.work = row.work .. "  ·  " .. row.name end
    end
    return out
end

-- Is there anything left on this ground? False the moment one box is unticked, so a trip of one
-- behaves exactly as a quest always did: clear the objective and the day is over.
function game:tripCleared()
    local rows = game:worklist()
    if #rows == 0 then return true end
    for _, row in ipairs(rows) do
        if not row.done then return false end
    end
    return true
end

-- PAYING FOR ONE PIECE OF WORK, without ending the day.
--
-- Quest.complete is the single payout seam and stays that -- gold, the relic, the companion, the
-- sponsor's standing, the shelf it opens -- but it is called once per objective now rather than once
-- per run. Two things were moved OFF it and onto the exit (game:bankHaul), because they belong to the
-- DAY rather than to a piece of work: the cache haul, which would otherwise be banked by whichever
-- objective happened to be cleared first and then again by the next one, and the supper, which is worn
-- by the company from the moment they set out.
--
-- Returns the reward summary (nil if this quest had already been paid -- the double-payout guard lives
-- in Quest.complete and is what makes a re-cleared tile worth nothing).
function game:payObjective(cell, materials)
    local quest = questAt(cell)
    if not quest then return nil end
    local reward = quest.request
        and Request.payout(game.player, quest, materials)
        or Quest.complete(game.player, quest, materials, { keepMeal = true })
    if quest.id then game.tripDone[quest.id] = true end
    return reward, quest
end

-- WHAT THE OBJECTIVE IS ABOUT TO PAY, named on the victory screen instead of in the corner of the map.
--
-- The arithmetic is Descent.objectiveReward's: it is a property of the run and the player, and it lives in
-- the model so that a spec can read it -- this file pulls ui/theme.lua and so cannot be required under the
-- headless runner, which makes any payout written here a payout no test can check.
--
-- What is decided HERE is the two cases with nothing to preview, both of them questions about the run
-- descriptor this state owns rather than about the payout itself:
--
--   NO DESCENT    a campaign board quest pays through Quest.complete and gets the Company Advancement
--                 overlay instead -- a different screen with a different job. (That overlay has had no
--                 reachable caller since the Quest Board was retired, which is most of why the descent's
--                 objectives ended up reporting themselves in toasts.)
--   ENDS THE RUN  the bottom of the descent finishes on the mode's own terminal card, which already names
--                 everything the account holds. Naming it on a victory panel first would spend the one
--                 screen this mode has been building toward for fifteen floors.
function game:previewObjectiveReward(objSpec)
    if not game.descent then return nil end
    if game.quest and game.quest.endsDescent then return nil end
    return Descent.objectiveReward(game.player, game.descent, objSpec)
end

-- THE DAY ENDS HERE, and this is the only place it does.
--
-- Everything the run found has been in the stash all along -- live, equippable, spendable -- but
-- provisional: the entry snapshot on the run could put it all back. Dropping the run drops that
-- snapshot and the finds become permanent. What is banked here rather than earlier is what the DAY
-- earned rather than what a quest did: the ore out of the caches (foraging is this now -- there is no
-- separate errand for it), and the supper, which is eaten whether or not the ground was cleared.
--
-- Reached three ways -- the last box ticked, the player walking out, or the ground beaten -- and a wipe
-- deliberately does NOT come through here: an unbanked haul is simply lost, which is what wipeRun's
-- penalty already says about gold and stock.
-- A CACHE'S STOCK GOES IN THE BAG THE MOMENT IT IS TAKEN, wherever finds go in the bag (Player.findsToPack:
-- underground, and through Act 0). Holding it on the map until an exit banked it meant it skipped the pack
-- entirely: a quest exit filed it on the town shelf, and the descent's climb-out never banked it at all.
-- In the bag it is a find like any chest's -- held to Descent.carryMax, counted by Descent.carried, and
-- emptied onto the shelf by Player.unpack on the way home. Where finds do NOT go in the bag (a quest road
-- from town) the haul keeps riding the map and bankHaul below pays it in at the exit, as it always did.
function game:stowCacheHaul()
    local haul = game.map and game.map.cacheHaul
    if not (haul and game.player and Player.findsToPack(game.player)) then return end
    local left = 0
    local spill = {}
    for id, n in pairs(haul) do
        if (n or 0) > 0 then
            local over = Player.addMaterial(game.player, id, n)
            -- What the bag could not take is put down on this cell rather than lost (models/ground.lua).
            while over > 0 do
                local stack = Material.instantiate(id, over)
                if not stack then break end
                spill[#spill + 1] = stack
                over = over - (stack.quantity or over)
            end
        end
    end
    game.map.cacheHaul = {}
    game:leaveOnGround(spill)
end

function game:bankHaul()
    local haul = game.map and game.map.cacheHaul
    if haul and game.player then
        local left = 0
        for id, n in pairs(haul) do
            if (n or 0) > 0 then left = left + Player.addMaterial(game.player, id, n) end
        end
        game.map.cacheHaul = {}
        -- The bag holds stock to its ceiling like any find (Player.addMaterial); say what did not fit.
        if left > 0 and game.pushToast then
            game:pushToast(left .. " crafting material" .. (left == 1 and "" or "s")
                .. " left behind -- there is no room to carry it")
        end
    end
    -- The supper is spent by the day, not by the first fight that ends well.
    if game.player then Meal.clear(game.player) end
end

-- Persist the run if one is active (a resumable board quest). No-op otherwise, so it is safe to sprinkle at
-- every point the board changes -- entering the map, approaching an encounter, and resolving one. The
-- resolution saves matter: a treasure collected or an event resolved marks its cell cleared, and without
-- persisting that a resume would replay the stop and grant its spoils twice (a combat win already saves).
function saveRun()
    if game.player and game.player.activeRun then
        Player.save()
        -- Every seam that changes what the run is carrying already passes through here -- a collected
        -- chest, a cleared fight, a bought relic, a paid toll -- so the readout is re-read here rather
        -- than at each of them. One call site instead of a dozen that could each forget.
        game:refreshHaul()
    end
end

-- SEND A FEW FINDS UP TO THE CITY (models/send_up.lua): the hoist on this floor (`source = "hoist"`, the
-- stop's `cell`) or the Rift Mule's button (`source = "mule"`). One panel for both; the hoist is spent
-- when something goes up it, the mule goes away for its rest. Picking nothing and leaving spends neither.
function game:openSendUp(source, cell)
    local SendUpModel = require("models.send_up")
    local isMule = (source == "mule")
    if isMule then
        local ok, why = SendUpModel.muleReady(game.player)
        if not ok then
            if why == "away" then
                local n = SendUpModel.muleAway(game.player)
                game:pushToast("The mule is up top. Back in " .. n .. (n == 1 and " fight." or " fights."))
            elseif why == "empty" then
                game:pushToast("The bag is empty. Nothing to send up.")
            end
            return
        end
    end
    local items = SendUpModel.candidates(game.player)
    if #items == 0 then
        -- The hoist keeps its use: a company with an empty bag has spent nothing by looking.
        game:pushToast("The bag is empty. Nothing to send up.")
        return
    end
    local limit = SendUpModel.limit(game.player, source)
    local prompt = isMule
        and ("The mule takes " .. limit .. " up to the stash, then is gone for "
            .. SendUpModel.MULE_REST .. " fights. A wipe loses the rest of the bag.")
        or ("A basket on a rope, up to the stash. It takes " .. limit
            .. " and goes once. A wipe loses the rest of the bag.")
    game.activePanel = require("ui.panels.send_up").new({
        title = isMule and "The Rift Mule" or ((cell and cell.encounter and cell.encounter.name) or "The Hoist"),
        prompt = prompt,
        items = items,
        limit = limit,
        onSend = function(chosen)
            local sent
            if isMule then
                sent = SendUpModel.dispatchMule(game.player, chosen)
            else
                sent = SendUpModel.send(game.player, chosen, limit)
                if cell and #sent > 0 then cell.cleared = true end
            end
            game.activePanel = nil
            if #sent > 0 then
                game:pushToast("Sent up to the stash: " .. #sent .. (#sent == 1 and " piece." or " pieces."))
            end
            saveRun()
        end,
        onClose = function() game.activePanel = nil end,
    })
end

-- prestige defaults to 1 when a quest is launched without it (e.g. dev/test).
--
-- `resume` (optional) is a descriptor from a saved run (models/save.lua Save.restoreRun): its pre-built
-- grid, token position and per-run scratch are used INSTEAD of rolling a fresh map, so Continue lands the
-- player exactly where they quit. Passed only by states/menu.lua; a board or scripted launch omits it.
--
-- `onComplete` (optional) reroutes the objective-win: when set, clearing the objective calls it
-- INSTEAD of the normal pay-out-and-return-to-hub flow. The prologue uses this to run its flight leg
-- as a real overworld traversal and then hand control back to its own sequencer (states/prologue.lua)
-- rather than ending at the hub. A normal board quest passes no onComplete and behaves as before.
-- The `_legacyPrestige` slot is dead and kept only so the positional signature does not shift under
-- half a dozen callers in one commit. The day is read off the PLAYER now (Calendar.day) rather than
-- handed in, which is the correct source: it is the campaign's clock, not a per-launch argument, and a
-- caller passing a stale one was exactly how a resumed run could scale to the wrong depth.
function game.enter(self, quest, _legacyPrestige, player, onComplete, resume)
    require("models.sound").music("music.overworld")
    ScreenFx.reset() -- the map opens on full colour, whatever the last screen left ringing

    -- A RESUMED DESCENT FLOOR IS RE-SYNTHESIZED HERE, because the descriptor that came back from the
    -- save was built without a player and a floor's ends are a fact about one.
    --
    -- Save.restoreRun runs inside Save.load, before there is a player object to hand it, so its
    -- `Descent.floorQuest(descent)` gets nil for the second argument -- and Descent.floorObjectives
    -- answers a nil player with the stair and nothing else. Every errand seated on the floor was
    -- therefore missing from `quest.map.objectives` on a resume, while the CELLS carrying them came
    -- back off the serialized board intact. objectiveAt matches a cell to its spec by questId and
    -- falls back to objectives[1] when nothing matches, so an errand tile resolved to THE STAIR: no
    -- posting was recognised, the scene that asks whether to take the work never played, and the
    -- fight the tile opened was the guardian's rather than the house's. Quit and Continue was all it
    -- took, which is why the model specs were green.
    --
    -- Rebuilt rather than patched, because the floor descriptor is pure -- the same run and the same
    -- player yield the same floor -- and the board itself is NOT rebuilt: it comes off the snapshot
    -- below, fog and cleared stops and all. What this restores is only the reading of it.
    if resume and resume.descent and player then
        -- ...AND A HUNT IS REBUILT AS A HUNT (models/hunt.lua): its posting and seed ride on the run.
        if resume.descent.hunt then
            player.questRun = player.questRun or require("models.quest_run").new(
                resume.descent.hunt.posting, resume.descent.hunt.seed)
            quest = require("models.hunt").floor(player.questRun, player, resume.descent) or quest
        else
            quest = Descent.floorQuest(resume.descent, player) or quest
        end
    end

    game.quest = quest
    -- A RESUME KEEPS THE DAY IT WAS ENTERED ON. Reading the clock afresh would be right today and
    -- wrong the moment anything else can move it, and the failure would be a board that quietly
    -- re-scales halfway through itself -- the enemy level, the encounter pool and the loot band all
    -- hang off this one number.
    -- HOW DEEP THIS BOARD IS, and it is the only clock there is. A campaign day used to stand here and
    -- the rift borrowed one; both are deleted. A leg with no descent under it (Act 0) is depth one.
    game.depth = (resume and resume.depth) or 1
    game.player = player -- kept so combat encounters can deploy the active party
    game.onComplete = onComplete
    -- Cleared with the rest of the leg's state: an `opensExit` end sets it and nothing else does, so a
    -- board quest entered after one must not inherit the prologue's hook.
    game.onExitOpened = nil
    game.xpCap = nil -- Act 0's hold under its exit level (states/prologue.lua's prologue.xpCap), likewise
    -- A DESCENT floor rather than a board quest. The descriptor is synthesized (models/descent.lua) and
    -- carries the run itself, which is what makes one expedition out of a stack of floors: the same table
    -- travels from floor to floor, so the rollback point taken at the top survives all of them.
    game.descent = quest and quest.descent or nil

    -- A DESCENT'S CLOCK IS ITS DEPTH, and this line is load-bearing in a way that was invisible.
    --
    -- `day` is the campaign's difficulty dial: the enemy level, the loot band and -- the one that bites
    -- here -- WHICH ENCOUNTER BLUEPRINTS ARE ELIGIBLE AT ALL (each carries a `minDay`). A descent
    -- profile has no calendar, so Calendar.day fell through to 1 and every floor of a fifteen-floor
    -- dungeon drew from the day-one pool. Measured: the floor seated two or three fights where its own
    -- combat share allows twelve, because almost nothing was eligible to seat and the rest of the stops
    -- were re-seated as texture. The board looked like a pacing decision and was a gate.
    --
    -- So depth IS the day, scaled onto the campaign's forty so the two ladders speak the same units:
    -- floor one reads shallow, the Hollow Crown reads like the last week of the calendar.
    --
    -- ELIGIBILITY ONLY, and this line used to claim otherwise. It said the enemy LEVEL still came off
    -- `floorLevel` and was untouched by this -- but states/battle.lua read its level off
    -- Calendar.dangerLevel(day) too, and Growth.combatantLevel takes the higher of the two, so from
    -- floor 3 down this mapping WAS the level ladder and floorLevel was never read again. The descent
    -- carries its own dial now (Descent.dangerLevel, passed as `enemyLevel` at every fight below) and
    -- the day is back to the one job it was brought in for: which blueprints may appear at all.
    if game.descent then
        -- Derived from the floor's own danger rather than from its depth (Descent.poolDay), so the
        -- borrowed day can never out-rank the ladder it is standing beside. See that function.
        game.depth = (resume and resume.depth) or Descent.depth(game.descent)
        -- THE COMPANY'S HIGH-WATER MARK, written here because this is the line where a floor descriptor
        -- stops being a plan and becomes a board somebody is standing on. Every way down arrives here --
        -- the Gate's stair, the landing's "go down", a floor that gives way -- so a fourth one cannot
        -- forget to report. It is what the city grows on: the Cafe opens at floor two and the Forge at
        -- floor four (models/descent.lua's Descent.reached, models/building.lua's `unlockDepth`).
        Descent.reached(game.player, Descent.depth(game.descent))
    end
    local mp = quest and quest.map or {}
    -- Which house's stock this run pays out in: the quest's SPONSOR, not the party's needs. That is the
    -- whole point -- running the Bastion's line yields Bastion stock, which the Arcanum's gear will want
    -- at the Forge, so the seven lines feed one economy. Resolved once here because BOTH payers need it:
    -- the map's caches (below) and every fight's salvage (models/spoils.lua, via the battle state).
    -- A TRIP HAS NO ONE SPONSOR. Several houses can have work on the same ground, so the run's own
    -- salvage house is the first of them and the CACHES are dealt across all of them
    -- (map.houseMaterials, below). An objective fight still salvages in its own quest's house -- see
    -- the battle launch -- so the piece of work you took pays in the stock of whoever posted it.
    game.houseMaterial = Material.houseFor((Vendor.get(quest and quest.sponsor) or {}).class)
        or (mp.houseMaterials and mp.houseMaterials[1])

    -- WHAT IS STILL STANDING ON THIS GROUND. Keyed by quest id, carried through a quit-and-Continue
    -- (models/save.lua) so a resumed day comes back with the same boxes already ticked. A single-quest
    -- leg has one entry and nothing about it changes.
    game.tripDone = (resume and resume.tripDone) or {}

    -- Dynamic encounter selection: build the eligible weighted pool for this
    -- player's prestige + the quest's biome, plus any guaranteed "always" picks.
    -- `generalsStanding` rides on the ctx every composition function reads, so the finale can size
    -- itself by who is left alive without the state learning which quest is the finale
    -- (models/calendar.lua). Nil-safe everywhere else: no other blueprint asks for it.
    local ctx = { depth = game.depth, rung = Descent.floorWithinCircle(game.depth),
        biome = mp.biome, quest = quest,
        generalsStanding = Descent.generalsStanding(player) }
    -- A guaranteed encounter is either a bare id string or a table carrying a per-placement payload:
    -- `loot` for a treasure (the exact kit a chest hands over) or `conversation` for an `event` (which
    -- "Choose..." scene this stop plays). The payload rides onto the placed cell in
    -- Overworld:placeEncounters so the same blueprint id can seed different stops along a route.
    local encSpec = mp.encounters or {}
    local always = {}
    for _, entry in ipairs(encSpec.always or {}) do
        local id = type(entry) == "table" and entry.id or entry
        local def = EncounterModel.get(id)
        if def then
            always[#always + 1] = { id = id, kind = def.kind, name = def.name,
                loot = type(entry) == "table" and entry.loot or nil,
                conversation = type(entry) == "table" and entry.conversation or nil }
        end
    end

    -- THE POOL THE WALK ROLLS ITS FIGHTS FROM (Descent.PROWL_STEPS, rolled in game:onArrive). The same
    -- weighted table the generator fills a board from, kept on the state because on a descent floor it
    -- outlives generation: the fighting is dealt a step at a time for as long as the company is down
    -- here, not once when the floor is laid.
    --
    -- SET ABOVE THE BRANCH, ON PURPOSE. Only one of the four routes below actually generates a board --
    -- the other three resume a run, re-enter a floor the run has kept, or lay an authored map -- and
    -- a floor re-entered from the run's boards is exactly the floor that MOST needs this: its seated fights are
    -- re-armed (Descent.rearmFloor) but its ordinary combat was never seated at all, so a pool hung off
    -- the generate branch would leave every walked-back floor silently quiet. That is the shape of bug
    -- Descent.FLOOR_FEATURE_KEYS exists to prevent, one layer up.
    -- ...less the fights the last run met on this floor, where the pool has others (Descent.skipLastRun).
    game.floorPool = game.descent
        and Descent.skipLastRun(Descent.floorPool(ctx), game.player, game.depth) or nil
    -- A HUNT'S CAMPS ARE COUNTED (models/hunt.lua): one or two, seated by the guarantee alone, so the
    -- pool deals none on top -- and none of the rift's send-up stops.
    if game.floorPool and game.isHunt() then game.floorPool = require("models.hunt").poolFor(game.floorPool) end

    -- ACT 0's FLOOR ONE DEALS ITS FIGHTS THE SAME WAY, OUT OF A SCRIPT (states/prologue.lua's FLIGHT_QUEST
    -- `prowl`). The tutorial floor has no run and no pool -- its fights are lessons, in an order -- but a
    -- fight on floor one finds you as you walk, so these do too: a queue, each arriving `after` steps of
    -- walking, or at the chokepoint it is owed `by` (game:onArrive). Nil on every other leg.
    game.tutorialProwl = nil
    if encSpec.prowl then
        local queue = {}
        for _, e in ipairs(encSpec.prowl) do
            local def = EncounterModel.get(e.id)
            if def then
                -- `waitFor` names a route stop (its index in `always`) this fight will not arrive ahead
                -- of: the step count still runs, but nothing is seated until that stop is cleared.
                -- Matched by id, FIRST LOOT and CONVERSATION, never by table identity: a board restored
                -- from a save carries copies, and an identity test there held the fight -- and every
                -- fight queued behind it -- forever. The conversation is what tells the two event stops
                -- apart (the shrine and the delver are both `encounter_event` with no loot).
                local wait = e.waitFor and always[e.waitFor]
                queue[#queue + 1] = { id = e.id, kind = def.kind, name = def.name, loot = e.loot,
                                      after = e.after or 0, by = e.by, opening = e.opening,
                                      waitId = wait and wait.id, waitLoot = wait and wait.loot and wait.loot[1],
                                      waitConv = wait and wait.conversation }
            end
        end
        game.tutorialProwl = { queue = queue, steps = 0, total = #queue }
        -- A RELOAD PICKS UP WHERE THE WALK WAS (Save.snapshotRun's `prowl`). Rebuilding the queue from
        -- the top on every resume re-dealt fights already won and reset the step count; the save now
        -- carries how many have been dealt and how far the company has walked since the last.
        local saved = resume and resume.prowl
        if saved then
            for _ = 1, math.min(tonumber(saved.done) or 0, #queue) do table.remove(queue, 1) end
            game.tutorialProwl.steps = tonumber(saved.steps) or 0
        end
    end

    -- A resumed run brings its own board (the exact map, with fog and cleared stops) rather than rolling
    -- or laying out a fresh one -- see Save.restoreRun. Its token position and keys are seated onto the map
    -- widget below; the encounter pool / always list above is built but unused (harmless).
    if resume then
        game.grid = resume.grid
        -- AN AUTHORED BOARD'S CHOKEPOINTS ARE RE-READ FROM ITS LAYOUT. A save written before `choke`
        -- rode the snapshot (models/overworld.lua's CELL_FIELDS) came back with none, and Act 0's fights
        -- are owed by them -- so a reload let the company walk floor one without meeting one. The letters
        -- are the layout file's, which never changes under a save, so stamping them again is exact.
        if mp.layout then
            local ok, layout = pcall(require, "data.overworld." .. mp.layout)
            for y, row in ipairs(ok and layout and layout.map or {}) do
                for x = 1, #row do
                    local ch = row:sub(x, x)
                    local c = game.grid.cells[y] and game.grid.cells[y][x]
                    if c and ch:match("%l") then c.choke = ch end
                end
            end
        end
    elseif game.descent and Descent.floorBoard(game.descent, Descent.depth(game.descent)) then
        -- A FLOOR THIS RUN HAS ALREADY WALKED -- up the stair and back down, inside one run. The run keeps
        -- its boards (Descent.keepFloor) and re-enters the one it made, fog and cleared stops and all; the
        -- next run walks fresh ground (the rift resets every run, models/seed.lua's Seed.run).
        game.grid = Overworld.fromSnapshot(Descent.floorBoard(game.descent, Descent.depth(game.descent)))
        -- ...and its inhabitants are back (Descent.rearmFloor), its elites dealt again by depth
        -- (Descent.reseatElites).
        Descent.rearmFloor(game.grid)
        Descent.reseatElites(game.grid, game.floorPool, game.descent, game.player)
    elseif mp.layout then
        game.grid = Overworld.fromLayout({
            layout = mp.layout,
            biome = mp.biome,
            objective = mp.objective,
            alwaysEncounters = always,
        })
    else
        local params = {
            biome = mp.biome,
            cols = mp.cols,
            rows = mp.rows,
            keyCount = mp.keyCount,
            cacheCount = mp.cacheCount, -- nil -> derived from the encounter count (Overworld.generate)
            houseMaterial = game.houseMaterial, -- the sponsor's stock; resolved once at the top of enter
            -- ...and every house working this ground, for the caches to be dealt across (placeCaches).
            -- A one-house run leaves this nil and pays out exactly as it always did.
            houseMaterials = mp.houseMaterials,
            objective = mp.objective,
            -- ONE END PER PIECE OF WORK. A ground offering three quests puts three objectives on the
            -- board, each on its own dead end; a single-quest leg passes `objective` above and comes
            -- through the generator as a list of one (models/overworld.lua).
            objectives = mp.objectives,
            -- Denser default boards (~8-11 stops) so a rolled run has room for the roguelike texture --
            -- caches, rests and fights between them (guaranteed variety + a combat-share cap live in
            -- Overworld:placeEncounters). A quest still overrides via its own mp.encounters.min/max.
            encounterCount = { min = encSpec.min or 8, max = encSpec.max or encSpec.min or 11 },
            -- A descent floor reweights the same pool -- more fights, fewer set-pieces, almost no
            -- texture -- because a floor is not a roadside. See Descent.floorPool for the argument;
            -- this is the dispatch.
            encounters = game.floorPool or EncounterModel.pool(ctx),
            -- ...and raises the share cap to match. Absent (every campaign leg) the generator keeps
            -- its own 0.6.
            combatShare = mp.combatShare,
            -- HOW MANY STOPS MAY BE RAISED A RANK. The generator has always taken this and nothing has
            -- ever passed it -- it sat on its own default. An augment is what moves it now
            -- (models/augment.lua's Bad Company), which is the seam that danger rides rather than a
            -- second elite system standing beside it.
            eliteShare = mp.eliteShare,
            -- A descent floor gives an ABSOLUTE fight cap instead, because its budget has to cover the
            -- ends this same table passes as `objectives` -- the stair, the errands, the openers -- and a
            -- share of the stop count cannot see them (models/descent.lua's Descent.FLOOR_FIGHTS).
            combatBudget = mp.combatBudget,
            -- Which texture kinds the board is guaranteed to hold whatever the draw does. Absent (every
            -- campaign leg) the generator keeps its own default of a reliquary and a rest; a descent
            -- floor names that pair plus a recruit stop while the company has room (Descent.floorQuest).
            guaranteeKinds = mp.guaranteeKinds,
            -- ...and HOW MANY of each, which is a separate question from which. Absent (every campaign
            -- leg) the generator keeps its own per-kind density; a descent floor pins its camps to a flat
            -- one, because a floor is one segment of a fifteen-floor run and cannot read the run's length
            -- off its own stop count (Descent.FLOOR_RESTS).
            guarantee = mp.guarantee,
            -- THE WAY BACK UP, on the place the party walks in on. A descent floor only: a campaign quest
            -- is left for free by pressing Back, so a cell offering an exit would be offering nothing.
            exitAtStart = mp.exitAtStart,
            -- Places that read as absent until somebody stands beside them and looks
            -- (models/overworld.lua's placeSecrets). A descent floor only: a campaign ground is walked
            -- once and left, so ground the player never finds is content that was never made.
            secrets = mp.secrets,
            alwaysEncounters = always,
            -- A climb rather than a region: guaranteed encounters laid out in authored order by distance
            -- from the start, and the objective on the farthest dead-end there is. See
            -- Overworld:placeEncounters and :placeObjectiveAndGates.
            ascent = mp.ascent,
            -- THE GROUND IS DEALT OFF THE SAVE'S SEED, not off the clock (models/seed.lua).
            --
            -- This was a clock read, and it was the line that made the seed everything else in the mode
            -- reproduces from a half-truth: the circles, the deal of houses and the guard over a dropped
            -- pack all came back the same, and then the company walked out onto ground that had never
            -- existed before and would never exist again. A seed that does not decide the map is not a
            -- seed anybody can use.
            --
            -- A FLOOR IS (run, depth) and nothing else, which is the same rule every other derived thing
            -- down here obeys (Descent.floorQuest, Descent.sinOrder): a floor must lay out identically
            -- however many times it is asked for, or a resume that missed its kept board would rebuild a
            -- different one. A campaign ground is (lap, day, which piece of work) -- the day is the
            -- clock the campaign actually runs on, and the quest id keeps two grounds bought on one day
            -- from being the same ground twice.
            seed = game.descent
                and Seed.mix(game.descent.seed, Descent.depth(game.descent))
                or Seed.mix(Seed.lap(player), game.depth or 1, Seed.text(quest and quest.id or "")),
        }
        -- ...AND EVERYTHING THE FLOOR ASKS FOR THAT IS NOT A STOP (Descent.FLOOR_FEATURE_KEYS).
        --
        -- The params above are copied off `mp` field by field, which is fine for the dozen that have
        -- been here since the beginning and was catastrophic for the five added in one week: the traps,
        -- the wired chests, the side locks, the holes and the set-pieces were in the model, in the
        -- generator and under spec, and in NO FLOOR ANYBODY COULD WALK, because this list never learned
        -- them. One call, one list, and the same one tools/board_report and tools/board_render use.
        Descent.applyFloorFeatures(params, mp)
        game.grid = Overworld.generate(params)
        -- A FLOOR'S ELITES ARE ITS IDENTITY, dealt by depth rather than by this run's ground
        -- (Descent.reseatElites): the same standing threats every run, on new places.
        if game.descent then Descent.reseatElites(game.grid, game.floorPool, game.descent, game.player) end
    end
    game.activePanel = nil
    game.complete = false
    -- NO FIGHT IS IN PROGRESS ON A FLOOR NOBODY HAS WALKED YET, and this has to be said at the DOOR
    -- rather than trusted to the way out.
    --
    -- `game` is a module table, so every field on it outlives a State.switch. A hosted battle is held in
    -- `game.battle` and game.update forwards to it while it is set -- so a route that leaves this screen
    -- mid-fight without clearing it comes back INTO that fight, on whatever floor is entered next.
    --
    -- There were seven ways out of a fight and six of them cleared it. The seventh was the WIPE: the
    -- party is routed, the haul is lost, the run closes and the state switches to the town
    -- -- with `game.battle` still pointing at the battle just lost. Walking back down the stair then put
    -- the company straight back into the arena they had just been beaten in. That is the shape a
    -- failure route always fails in: the losing path is the one nobody walks while building the winning
    -- one ([[failure-route-skips-bookkeeping]]).
    --
    -- The wipe clears it too, alongside its six siblings, because a state left inconsistent between the
    -- switch and the next enter is still wrong. This is the guarantee: whatever any exit forgets, a
    -- floor opens with no fight on it.
    game.endFight()
    -- (prowl, 2026-10-23) A FLOOR WHOSE STAIR IS BEATEN PROWLS AT HALF RATE (Descent.prowlScale). Read
    -- off the board itself -- an open stair down is a beaten guard -- every time a floor is entered.
    if game.descent then game.descent.stairBeaten = Descent.stairBeaten(game.grid) or nil end
    -- Per-run scratch for companion overworld abilities (banked vigils/doses/steps/forage) and the run's
    -- relic inventory (models/relic.lua). Reset each run, like the fog -- relics are CARRIED, not kept.
    --
    -- "Each run" is the load-bearing word once a run is a stack of floors. Descending is not a fresh
    -- expedition, so both ride on the descent between floors: without that, stepping down a stair would
    -- silently strip every relic the party had picked up, and each floor would be a new holiday. Three
    -- sources in priority order -- a quit-and-Continue (resume), the floor above (descent), or fresh.
    game.abilityState = (resume and resume.abilityState)
        or (game.descent and game.descent.abilityState) or {}
    game.relicState = (resume and resume.relicState)
        or (game.descent and game.descent.relicState) or Relic.newState()
    if game.descent then
        game.descent.abilityState = game.abilityState
        game.descent.relicState = game.relicState
    end
    game.toasts = {} -- transient ability feedback lines (see game:pushToast)
    -- Where the company stands against each fight on this board. The far side of every marker is
    -- priced lazily and once (game:cellMuster); the company's own worth is re-rated here and whenever
    -- a panel closes over it (game.update).
    game.encounterMuster = nil
    game:refreshMuster()
    game.map = OverworldMap.new(game.grid, {
        onEncounter = function(cell) game:openEncounter(cell) end,
        onTrap = function(cell) game:springTrap(cell) end,
        -- A house's posted work asks at the doorway of the room it is in, and accepting opens the way
        -- rather than starting the job. Returns true when it took the step (the token stays on the
        -- threshold until the scene answers). See game:askErrandAtDoor.
        onDoorPosting = function(objCell) return game:askErrandAtDoor(objCell) end,
        -- The autosave seam, fired one beat BEFORE the step onto an un-engaged stop: the snapshot is
        -- taken with the token still on the tile it is leaving, so Continue lands the player in the
        -- overworld a step short of the fight -- time to open the Loadout, spend a dose, re-form the
        -- party -- instead of resuming inside the battle they were about to walk into.
        onApproach = function() saveRun() end,
        -- Every landed tile drives the per-step abilities (Kaya's forage, Saber's steps, ...) and the
        -- per-step relics (Poacher's Map, a Vice's road-toll). `revealed` is how many cells that step
        -- lifted the fog off for the first time -- 0 when it only re-trod mapped ground -- so a hook that
        -- pays for EXPLORING can tell a discovery from a lap.
        onArrive = function(cell, revealed)
            -- ACT 0's STAIR DOWN IS NOT TAKEN, and Rowan says so every time the company tries
            -- (2026-10-23): the tile the Champion held is a stair to a floor two nobody is going to
            -- tonight, and the way out is the door (states/prologue.lua's opensExit).
            if game.tutorial == "flight" and cell.encounter and cell.encounter.kind == "stair" then
                game:bark("stair_down")
            end
            fireAbility("step", { cell = cell, revealed = revealed })
            fireRelics("step", { cell = cell, revealed = revealed })
            -- THE FIRST-INJURY LESSON IS SPENT BY WALKING ON, and a step is the only honest thing to
            -- spend it on. Every other coach step out here is cleared by the player doing the thing it
            -- asked for; this one asks for nothing -- an injury cannot be answered on the board -- so
            -- what it is waiting for is to have been READ. Taking a step is the player saying so, and
            -- it is the same beat the bubble was put up to inform: the next stop is chosen by a
            -- company that is now short of that much.
            if game.coach == "injury" or game.coach == "injury_badge" then
                game.coach, game.coachChar = nil, nil
            end
            -- A DOOR IS FOUND BY BEING BESIDE IT. Wizardry makes you stand at a wall and press Search,
            -- and the turns are the cost; there is no turn economy on this board to spend, so the cost
            -- is having WALKED there -- down a dead end that looked like it ended. A company that never
            -- goes down the spur never finds it, which makes exploring the reward rather than a roll,
            -- and stops searching becoming a chore performed against every wall.
            local door = game.grid:findSecrets(cell.x, cell.y, 1)
            if door then
                game.grid:reveal(cell.x, cell.y, game.map.visionRadius)
                game:pushToast("The wall gives. There is a way through here.")
                saveRun()
            end
            -- SOMETHING FINDS YOU (Descent.PROWL_STEPS). The ordinary fighting on a floor is not seated
            -- on tiles at all any more -- it is rolled here, a step at a time, which is Wizardry's own
            -- arrangement and the reason a level down there is never finished with you.
            --
            -- HERE FOR THE REASON THE DARK IS: this is the one callback that fires on a landed tile and
            -- on nothing else, so it is the only honest place to measure ground covered.
            --
            -- SEATED ONTO THE TILE THE COMPANY IS STANDING ON rather than launched straight into a
            -- battle, and that is what makes the whole change cheap. OverworldMap:arrive fires this hook
            -- BEFORE it checks the cell for an encounter, so a fight written onto the cell here is
            -- picked up by the very next line of the widget and opened through the same seam a seated
            -- fight has always come through -- the approach autosave, the entry edge, the arena roll,
            -- the spoils, the injuries. Nothing downstream learns a new way to start a battle.
            --
            -- NOT ONTO AN OCCUPIED PLACE. A cell holds one thing (docs/overworld.md), and writing a
            -- fight over a merchant would delete the merchant. The meter stays full instead and fires on
            -- the next clear tile, which costs a step or two of accuracy and never costs a stop.
            if game.descent and game.floorPool then
                game.descent.steps = (game.descent.steps or 0) + 1
                if Descent.stepProwl(game.descent) then
                    local free = not (cell.encounter or cell.cache or cell.key or cell.gate)
                        and not (cell.trap and not cell.trap.sprung)
                    local rolled = free and Descent.wander(game.descent, game.floorPool) or nil
                    if rolled then
                        Descent.calmProwl(game.descent)
                        -- Its dressing (models/dressing.lua): affixes, a rolled objective, a condition --
                        -- off the run's seed, the depth and this cell, so a reload deals the same one.
                        require("models.dressing").stamp(rolled, { seed = game.descent.seed,
                            floor = Descent.depth(game.descent), x = cell.x, y = cell.y,
                            biome = Descent.biomeAt(game.descent, Descent.depth(game.descent)) })
                        cell.encounter = rolled
                        cell.cleared = nil
                        game:pushToast("Something has found you.")
                        saveRun()
                    end
                end
            end
            -- ...AND ACT 0's FLOOR ONE, off its script (game.tutorialProwl, set in game.enter). The next
            -- fight in the queue arrives once enough ground is covered, or on a chokepoint that is still
            -- owed one -- so it can never be walked past into the part of the floor that needs its gift.
            -- Seated the same way, onto the tile, and tagged `wandering` so the win retires it off the
            -- map rather than leaving crossed swords on a corridor.
            local tp = game.tutorialProwl
            if tp and tp.queue[1] then
                tp.steps = tp.steps + 1
                local head = tp.queue[1]
                local owed = false
                if cell.choke then
                    for _, e in ipairs(tp.queue) do
                        if e.by == cell.choke then owed = true break end
                    end
                end
                local free = not (cell.encounter or cell.cache or cell.key or cell.gate)
                -- HELD BEHIND A STOP (`waitFor`): the bow chest comes before the first fight, and the
                -- wounded delver before the second, however the company wanders (2026-10-23, -30). A chokepoint still owed overrides it, as it always
                -- has -- the chest is optional, and the gift is owed before the next part either way.
                local held = false
                if head.waitId then
                    held = true
                    for y = 1, game.grid.rows do
                        for x = 1, game.grid.cols do
                            local c = game.grid.cells[y][x]
                            local e = c.encounter
                            if e and e.id == head.waitId and (e.loot and e.loot[1]) == head.waitLoot
                                and e.conversation == head.waitConv and c.cleared then
                                held = false
                            end
                        end
                    end
                end
                if free and (owed or (not held and tp.steps >= head.after)) then
                    table.remove(tp.queue, 1)
                    tp.steps = 0
                    cell.encounter = { kind = head.kind, id = head.id, name = head.name,
                                       loot = head.loot, wandering = true, opening = head.opening }
                    cell.cleared = nil
                    game:pushToast("Something has found you.")
                end
            end
            -- The Dark burns down in STEPS, here, because this is the one callback that fires on a
            -- landed tile and on nothing else. It is what the hazard is measured in: ground covered
            -- blind, rather than seconds a player might have spent reading a tooltip.
            if (game.darkFor or 0) > 0 then
                game.darkFor = game.darkFor - 1
                if game.darkFor <= 0 then
                    game.darkFor = nil
                    game:pushToast("The lamp catches again.")
                end
                game:applyVision()
            end
        end,
        -- A cache/key taken by walking over it: name it on screen (see announcePickup).
        onPickup = function(kind, payload, cell)
            -- A pile the bag could not take earlier (models/ground.lua): its own toast, not a cache's.
            if kind == "ground" then game:pickUpGround(cell) return end
            if kind == "cache" then game:stowCacheHaul() end
            announcePickup(kind, payload)
        end,
        -- What colours a fight's marker and counts its pips: where the company stands against THIS fight
        -- (models/muster.lua). The map owns no roster and does no comparing -- it asks.
        musterBand = function(cell) return game:musterBand(cell) end,
        -- Fog: one step on every floor rolled or authored (models/player.lua's Player.VISION), plus a
        -- step for a torch in the company's packs. game:applyVision is what moves it afterwards -- the
        -- dark, and a light picked up or put down mid-floor.
        visionRadius = Player.visionRadius(game.player),
    })

    -- On a resume, seat the token where the player quit (the map widget otherwise spawns it at the start
    -- cell). The grid already carries its fog and cleared stops from the snapshot; re-reveal around the
    -- landing tile so the current vision disc is lit, then snap the camera straight there (no pan-in).
    -- COMING UP A STAIR PUTS YOU ON THE STAIR YOU CAME DOWN BY, not at the floor's entrance.
    --
    -- `run.arriveAt` is set by Descent.retreat and consumed here, once. Without it the map widget seats
    -- the token on the grid's start cell -- which on the floor above is its own way UP, at the far end
    -- of ground the company already crossed. That would be a teleport wearing a staircase, and it would
    -- hand back for free the walk that going up is meant to cost.
    --
    -- Read before the resume branch and cleared immediately, so it cannot survive into a later entry and
    -- silently reposition a company that arrived by some other route.
    if game.descent and game.descent.arriveAt then
        local at = game.descent.arriveAt
        game.descent.arriveAt = nil
        if game.grid:isWalkable(at.x, at.y, {}) then
            game.map.px, game.map.py = at.x, at.y
            game.grid:reveal(at.x, at.y, game.map.visionRadius)
        end
    end

    if resume then
        game.map.px, game.map.py = resume.px or game.map.px, resume.py or game.map.py
        game.map.keysHeld = resume.keysHeld or {}
        game.map.cacheHaul = resume.cacheHaul or {}
        game:stowCacheHaul() -- a save from before caches went in the bag: pack what it was holding
        -- Restore the party's attrition (HP/mana/stamina) captured with the run, clamped to each pool's
        -- max. A resume is NOT a hub visit, so nothing else refills these -- reloading must not heal the
        -- party (that would make Continue a free heal). Keyed by char id, like the run snapshot stored them.
        for _, char in ipairs(game.player and game.player.roster or {}) do
            local pools = resume.resources and resume.resources[char.id]
            if pools then
                for stat, current in pairs(pools) do
                    local res = char.stats and char.stats[stat]
                    if type(res) == "table" then
                        res.current = math.max(0, math.min(res.max or current, current))
                    end
                end
            end
        end
        game.grid:reveal(game.map.px, game.map.py, game.map.visionRadius)
    end

    -- Overworld tutorial state (only the prologue's flight leg sets `tutorial = "flight"`). The coach
    -- runs move -> loadout -> equip; the Loadout button stays HIDDEN until the first chest is opened,
    -- so the panel is introduced only once there is loot to put in it. Both are inert on a normal
    -- board quest -- the button shows from the start and no bubble is ever drawn.
    game.tutorial = mp.tutorial
    -- A scripted leg (the debut's aftermath walk) hides the Back button the same way the flight
    -- tutorial does, without turning the coach on -- it is a cutscene the reward rides on, not a
    -- board quest to abandon. See backVisible and arena_debut's followUp.
    game.scripted = mp.scripted
    -- A RESUMED flight leg opens both. The chest and the fight that reveal them are stops on the board,
    -- and a company that quit after taking them would come back to buttons nothing could reveal again.
    game.itemsVisible = (mp.tutorial ~= "flight") or resume ~= nil
    -- The Potions button's own gate, held shut for the flight leg until the first fight is won (see
    -- useVisible and the combat onWin below). True from the start everywhere else.
    game.useUnlocked = (mp.tutorial ~= "flight") or resume ~= nil
    -- A HUNT PARKS THE BUTTON ROW (docs/hunts.md): equipping and drinking happen at a CAMP now (the Rest
    -- stop's Re-equip and Potions rows, below), and the way out is a place (the `ascent` stop).
    if game.isHunt() then game.itemsVisible = false end
    game.coach = nil
    game.bark_ = nil -- a bark never outlives the leg it was said on
    game.coachChar = nil

    -- Autosave the run so quitting mid-quest resumes onto the map (states/menu.lua's Continue). Only a
    -- board quest is resumable (runResumable) -- a scripted/tutorial leg has no hub to return to. The live
    -- grid + map widget are parked on the player so ANY later Player.save (a won fight's spoils, the next
    -- encounter) re-snapshots the current board; cleared on the way out (clearRun / hub.enter backstop).
    -- THE DAY IS SPENT HERE, and "here" is load-bearing: at the top of a FRESH expedition, before the
    -- board is walked and before anything on it is found (models/calendar.lua).
    --
    -- Entering is what costs, not clearing. Take the objective, turn back with your pockets full, or get
    -- wiped -- the day is gone all three ways, which is the whole of "push on or go home with what I
    -- have". Charging on the way out instead would make a run that went badly free, and a player who
    -- turned back at the first bad fight would have spent nothing.
    --
    -- THREE THINGS THIS MUST NOT DO, each of which is a way of getting a day back for nothing:
    --   a RESUME must not re-charge. Quitting to the menu mid-quest and pressing Continue is the same
    --     expedition, and the day was spent when it began.
    --   a DESCENT must charge ONCE, at the mouth. It used to be exempt entirely -- a separate mode with
    --     no calendar behind it -- and the danger the exemption dodged is real: the second floor is a
    --     fresh game.enter, so a naive charge bills a day per floor. `descent.entry` is nil at exactly
    --     one moment, the top of an expedition (states/gate.lua's descend clears it), which is the same
    --     test the rollback point below is taken on. One walk in, one day.
    --   the PROLOGUE must not charge. It runs before the campaign the calendar measures; `runResumable`
    --     is already false for a scripted leg, which is why the spend sits inside that branch.
    -- (counted trips, 2026-10-23) THE NIGHT NO LONGER PASSES HERE. Gate.night ran at the top of every
    -- fresh expedition, so an empty dip ticked the Ward. It runs at the bottom of a COUNTED trip now --
    -- one that won a fight or wiped (models/gate.lua's Gate.homecoming, called by each exit).

    if runResumable() and quest and quest.id then
        -- Take the rollback point with NO run parked on the player. Save.snapshot folds the active run
        -- into what it writes, so snapshotting while a stale one is still attached would nest a run
        -- inside the entry snapshot inside the next run -- growing the save on every quest. The hub
        -- clears it on the way through and so does every exit; this is the belt to that pair of braces.
        game.player.activeRun = nil
        -- THE ROLLBACK POINT IS PER EXPEDITION, NOT PER BOARD. On a descent the second floor is a fresh
        -- game.enter with no `resume`, so taking a new snapshot here would bank everything floor one
        -- found -- turning a provisional haul permanent just by walking downstairs, and quietly making
        -- the extraction rule meaningless. The descent carries the snapshot from the top of the run, so
        -- the third source below is what makes a stack of floors one expedition.
        local entry = (resume and resume.entry)
            or (game.descent and game.descent.entry)
            or Save.snapshot(game.player)
        if game.descent then game.descent.entry = entry end
        -- The day's work as plain ids, and which of it is already taken. Rebuilt into the trip on the
        -- way back in (models/save.lua -> Quest.tripFromIds); nil for every single-quest leg, which
        -- resumes through `questId` exactly as it always did.
        local trip
        if quest.trip then
            trip = { groundId = quest.groundId, questIds = {} }
            for _, q in ipairs(quest.quests or {}) do
                trip.questIds[#trip.questIds + 1] = q.id
            end
        end
        game.player.activeRun = {
            questId = quest.id,
            depth = game.depth,
            trip = trip,
            tripDone = game.tripDone,
            -- Serialized by Save.snapshotRun and taken by Save.restoreRun BEFORE it tries Quest.get,
            -- since a floor id is never in Quest.defs.
            descent = game.descent,
            grid = game.grid,
            map = game.map,
            abilityState = game.abilityState,
            relicState = game.relicState,
            -- THE ROLLBACK POINT: the company exactly as it walked in. Everything a run finds -- chest
            -- loot, a fight's spoils, salvage, an event's gift -- still lands in the stash the instant it
            -- is picked up and equips at the Loadout like any other gear. What this makes it is
            -- PROVISIONAL: the objective banks it (clearRun drops this snapshot and the gains stand),
            -- and losing a fight takes most of the coin and ore back (wipeRun). The gear the player walked in with is
            -- never at stake -- a lost run costs what it found, never what it brought.
            --
            -- Taken ONCE, above, and carried by reference: a re-snapshot mid-run would quietly bank
            -- whatever had been picked up by then. On a resume the snapshot travels with the run, so
            -- quitting and continuing keeps the same rollback point rather than minting a new one.
            entry = entry,
        }
        Player.save() -- the first autosave: entering the overworld (and, on a resume, re-establishing it)
    elseif game.tutorial == "flight" and game.player then
        -- ACT 0'S LEG PARKS ITS BOARD TOO, though it is not resumable in the sense above: it has no hub
        -- to fall back on and hands control back to the prologue rather than to the city. Every fight on
        -- it still writes a save, and before this a quit there loaded into a city the company had not
        -- reached yet. So the board rides the save the same way, marked `prologue` so the restore leaves
        -- the quest to states/prologue.lua (prologue.continue), which re-enters this leg with it. No day
        -- is spent and no rollback point is taken -- the prologue has no calendar and no walk-out, and
        -- prologue.next drops this run on the way into the city (the hub's backstop clears it again).
        game.player.activeRun = {
            questId = "prologue_floor_one",
            prologue = true,
            prowl = game.tutorialProwl, -- live; Save.snapshotRun writes how far it has got
            grid = game.grid,
            map = game.map,
            abilityState = game.abilityState,
            relicState = game.relicState,
        }
        Player.save()
    else
        clearRun()
    end

    -- A resume drops back onto the BOARD -- no opening scene (that plays once, on first entry), and never
    -- into an encounter: the autosave is taken on approach (the map widget's onApproach), one tile shy of
    -- the stop, precisely so Continue hands the player an overworld to act in first. Nothing is auto-opened
    -- here; walking onto the (still-uncleared) tile engages it, exactly as it did the first time.
    --
    -- THE ONE EXCEPTION IS THE LANDING, and it is not a stop -- it is the only screen in the game a
    -- resume can land BEHIND. The boon a circle's guard was carrying is dealt once and lives nowhere but
    -- that panel, so a player who quit while it was open would come back to a floor with a relic
    -- undealt and nothing on the board that could ever deal it. `run.landing` is set for exactly that
    -- window (game:openLanding) and cleared the moment the card is answered, so this re-opens the same
    -- panel with the same three. The STAIR needs no such handling any more: it is a tile on the board
    -- now (Descent.openStair), so it comes back in the snapshot with the rest of the ground.
    -- (The landing's own slate is gone -- openLanding deals no `run.landing` now -- and THE RELIC OFFER
    -- took its place as the one panel a resume can land behind: a first-time stair's three or an elite's
    -- one, dealt onto the trip's state before it was shown. Re-opened here on the same cards.)
    if resume then
        game:openRelicOffer()
        return
    end

    -- Last, once the map exists: a quest may open with a scene played OVER it. A conversation is a
    -- global overlay on a frozen state (main.lua), so the road, the markers and the fog sit there
    -- behind the box and nothing moves until the player dismisses it.
    --
    -- Fielded from `enter`, which is exactly once per leg -- returning from a battle deliberately
    -- skips this function (see the file header), so a won encounter never replays the scene.
    local opening = quest and quest.opening
    if opening then
        -- On the tutorial leg the move coaching begins the instant the opening scene is dismissed --
        -- not before, or it would draw behind the overlay the scene freezes the map under.
        require("models.conversation").play(opening, function()
            if game.tutorial == "flight" then game.coach = "move" end
        end)
    elseif mp.tutorial == "flight" then
        game.coach = "move"
    end
end

-- ---------------------------------------------------------------------------
-- Muster: where the company stands against each fight on the board
-- ---------------------------------------------------------------------------

-- Re-rate the company. Cheap, but not per-frame cheap (it walks four bodies' grids), and it only
-- changes when the roster's gear does -- so it is recomputed at the two moments that can move it: the
-- run opening, and a panel closing (the Loadout is the one that re-kits anybody mid-run).
function game:refreshMuster()
    game.partyMuster = Muster.company(Muster.fielded(game.player))
    -- A won fight banks its spoils on the way back to the map and re-rates the company here; the run's
    -- ledger moved with it, so it is re-read on the same beat.
    game:refreshHaul()
end

-- (SEATED HERE, BELOW game.enter, ON PURPOSE. It calls game.endFight, and tests/hosted_battle_spec
-- reads this file as SOURCE -- it scans from the first `game.activePanel = nil` to the next
-- `game.endFight()` and expects the enter reset between them. Defined above that block, this
-- function's own call silently truncated the span the guard reads, which is a spec broken by
-- proximity rather than by anything being wrong. Both call sites are further down the file.)
-- (the bench, 2026-10-23) A SAVED STRAY DELVER ASKS TO JOIN. A rescue, escort or defend won with her
-- still standing (states/battle.lua's win counts who walked out, `spoils.delvers`) puts one plain card
-- over the map: join, or not now. She joins as a hire (models/hire.lua's Hire.joinDelver) -- the same
-- rolled body, rung-0 kit, no fee, no lines. A full roster (Hire.ROSTER_CAP) gets a toast, not a card.
function game:offerDelver(spoils)
    -- "a dwarf knight": the people and class a hire id carries, named the way their blueprints name them.
    local function delverWhat(hireId)
        local class, race = require("models.hire").split(hireId)
        local cdef = class and require("models.class").defs[class]
        local rdef = race and require("models.race").get(race)
        local cname = (cdef and cdef.name or class or "stranger"):lower()
        local rname = (rdef and rdef.name or race or ""):lower()
        local words = (rname ~= "" and (rname .. " ") or "") .. cname
        return (words:match("^[aeiou]") and "an " or "a ") .. words
    end
    local id = spoils and spoils.delvers and spoils.delvers[1]
    if not (id and game.player and game.descent) then return end
    local Hire = require("models.hire")
    local hireId = Hire.delverId(id)
    local def = hireId and require("models.character").defs[hireId]
    if not def then return end
    if Hire.rosterFull(game.player) then
        game:pushToast(def.name .. " cannot join. The company is full.")
        return
    end
    local function close() game.activePanel = nil end
    game.activePanel = Choice.new({
        title = def.name,
        -- WHAT SHE IS, or Join is a blind pick: the people and the class are in the hire id itself.
        prompt = def.name .. ", " .. delverWhat(hireId) .. ", made it out of the fight and asks to join "
            .. "the company.",
        options = {
            {
                label = "Join",
                desc = "Joins the company. No fee.",
                cb = function()
                    close()
                    local char, why = Hire.joinDelver(game.player, id)
                    if char then
                        -- She never speaks: the join is said here (Hire's signOn drops the banner).
                        game:pushToast(char.name .. " joins the company.")
                        saveRun()
                    else
                        game:pushToast(def.name .. " cannot join: " .. tostring(why) .. ".")
                    end
                end,
            },
            { label = "Not now", desc = "They make their own way out.", cb = close },
        },
        onClose = close,
    })
end

-- THE OBJECTIVE THAT OPENS A WAY OUT INSTEAD OF ENDING THE LEG, which is the prologue's Champion and
-- nothing else today (states/prologue.lua's FLIGHT_QUEST declares `opensExit`).
--
-- The shape is the descent's, deliberately: a guardian standing on a stair opens it and the step down
-- stays the player's (models/descent.lua's Descent.openStair argues why at length -- winning must not
-- take the rest of the board out of the player's hands). This is the same rule for a leg that has a
-- city at the end of it rather than another floor.
--
-- Left UNCLEARED for the same reason the stair is: ui/overworld_map fires onEncounter on arrival at any
-- uncleared stop, so the road answers every time it is walked onto rather than once.
local function openExitRoad(cell, spec)
    if not (cell and spec and spec.opensExit) then return false end
    local exit = spec.opensExit
    -- THE WAY OUT MAY BE SOMEWHERE ELSE (`at = "start"`, Act 0's floor one): the guardian's tile becomes
    -- the stair it was standing on (`stair`, a name only -- nothing here takes it), and the road is laid on
    -- the door the company came in by, so leaving is the walk back up the floor it crossed.
    local road = cell
    if exit.at == "start" and game.grid and game.grid.start then
        road = game.grid.cells[game.grid.start.y][game.grid.start.x]
        cell.encounter = { kind = "stair", name = exit.stair or "The Stair Down" }
        cell.cleared = true
    end
    road.cleared = nil
    road.encounter = { kind = exit.kind or "road", name = exit.name or "The Way Out" }
    -- BACK ONTO THE BOARD, BY HAND, and it is not optional: the battle state is still current and
    -- frozen on its last frame when this runs, and returning to the map skips game.enter. The descent's
    -- stair-guardian arm three hundred lines down says the same thing in the same words and does the
    -- same three calls -- this arm was written without them and the result was a won fight that never
    -- handed the screen back. The map never stopped being the state; it simply had no input and no
    -- music until told.
    require("models.sound").music("music.overworld")
    game.endFight()
    game:refreshMuster() -- the fight was paid for in health and potions; re-rate
    if game.map and game.map.retreatFromEncounter then game.map:retreatFromEncounter() end
    -- WHAT THE CALLER OWES ITSELF, BEFORE THE ROLL OPENS, and the order is the whole reason this
    -- callback exists rather than the caller doing its bookkeeping when the leg ends. Act 0 pays its
    -- exit level here (states/prologue.lua's payExit): a class screen opened in front of a company
    -- that has not levelled yet is the empty screen Descent.classesUnlocked spent a paragraph
    -- refusing to show, and it would be this beat that put it there.
    if game.onExitOpened then game.onExitOpened() end
    -- THE ROLL DOES NOT OPEN HERE ANY MORE (2026-10-23). It did, with a coach pointing at the tab: Act 0
    -- was the trip for the class requirements. Act 0 now banks nothing toward a class (`classCredit`),
    -- and the avatar's first class is Rowan's recommendation, picked in the city (states/hub.lua), so the
    -- tab waits for the town (Descent.classesUnlocked) and this beat only hands the board back.
    --
    -- The Loadout button is still opened here, so a company that walked past every chest reaches the
    -- road with it: by the Champion there is nothing left to introduce gently.
    game.itemsVisible = true
    game:pushToast(exit.at == "start" and "The way up is open. Walk back out the way you came."
        or "The way to the city is open")
    -- ...and the scene that turns the company round, over the board it is about to walk back across.
    if exit.scene then require("models.conversation").play(exit.scene, function() end) end
    return true
end

-- What this fight is worth, memoised per cell. Fixed for the whole run -- an encounter's composition
-- is a deterministic function of prestige, and prestige does not move until the quest pays out -- so
-- this is computed once per marker and never again.
--
-- Deliberately kept in a side table rather than written onto `cell.encounter`: models/overworld.lua's
-- CELL_FIELDS persists that table whole into the run save, and a cached score would ride along and
-- come back stale into a run resumed at a different prestige.
--
-- KEYED BY THE CELL BUT HELD AGAINST ITS ENCOUNTER: a rolled fight is written onto a tile that may have
-- held another one (or nothing) when it was last rated, with a dressing of its own, and a memo that
-- answered the old fight would price the new one off a stranger's roster. Rated through
-- Muster.encounterCell -- the pack's cast, a mimic's kit and the stamped dressing all come off the cell.
function game:cellMuster(cell)
    game.encounterMuster = game.encounterMuster or {}
    local memo = game.encounterMuster[cell]
    if not (memo and memo.enc == cell.encounter) then
        memo = { enc = cell.encounter, worth = Muster.encounterCell(cell, {
            depth = game.depth,
            enemyLevel = game.quest and game.quest.dangerLevel,
            spawnFloor = game.quest and game.quest.spawnFloor, -- a hunt: the enemy follows the company
            quest = game.quest,
            floorLevel = game.quest and game.quest.floorLevel,
        }) or false }
        game.encounterMuster[cell] = memo
    end
    return memo.worth or nil
end

-- How this fight stands to the company, as a margin in percent -- nil for a cell there is no
-- comparison to make about.
function game:musterMargin(cell)
    -- RATED, not walk-off-able: an objective fight keeps its band and its Run Away odds
    -- (EncounterBattle.cellRated). The walk-off asks cellEligible itself, below.
    if not EncounterBattle.cellRated(cell) then return nil end
    if not game.partyMuster then game:refreshMuster() end
    return Muster.margin(game.partyMuster, game:cellMuster(cell))
end

-- ...and that margin as a band name, which is all the map wants (ui/overworld_map.lua's marker).
function game:musterBand(cell)
    return Muster.band(game:musterMargin(cell))
end

-- ASKING WHETHER TO DO A HOUSE'S WORK, at the tile the work is standing on.
--
-- Two scenes, because there are two ways to meet one (models/errand.lua's Errand.posting): the errand
-- a house asked for, and the posting from a house that has no door yet. Both name the house and read
-- its own description out, through `{house}` and `{posting}` -- set on the player for the length of the
-- scene and cleared after, the same way one "the shelf just grew" scene per shop speaks any discipline
-- (models/locale.lua's Locale.substitute).
--
-- YES GOES INTO THE FIGHT and no steps the company back off the tile. Declining costs nothing and takes
-- nothing: the cell is never marked cleared, so the work is still standing there and walking back onto
-- it asks again. That is the whole point of asking -- a floor is not obliged to be spent the way it was
-- planned in a shop, and a company that arrived lighter than it left can take the stair instead.
--
-- NO ANSWER IS A NO. Escape and B end a scene from anywhere, choices on screen or not, and they mean
-- cancel on every other surface in the game; the answer comes back nil and the company steps back.
-- THE SAME QUESTION, ASKED AT THE DOORWAY. Called by the map when the company steps onto a door leading
-- into a chamber that holds posted work (ui/overworld_map.lua's :arrive).
--
-- The difference from askErrand below is what YES does. There, the company is already standing on the
-- marker, so accepting starts the work; here they are on the threshold, so accepting only opens the way
-- -- they walk in, and whatever is in the room happens when they meet it. That is the whole point of
-- moving the question: a room is the work, so being asked inside it is being told.
--
-- Refusing costs nothing at all: the company never moved. A doorway cannot be stood on (a step through
-- one carries straight to the tile beyond -- ui/overworld_map.lua's :step), so the question is asked
-- BEFORE the step commits and a no simply declines it. The job stays exactly where it was, to be walked
-- back to whenever. A refusal has to cost nothing or it is not one.
--
-- `errandAnswered` rides on the objective's own cell (and in CELL_FIELDS, so a resume remembers it),
-- which is what stops openEncounter asking the same question a second time when the fight is reached.
function game:askErrandAtDoor(objCell)
    local objSpec = objCell and objCell.encounter
    local questId = objSpec and objSpec.questId
    local posting = game.descent and questId and Errand.posting(game.player, questId)
    if not posting then return false end

    local player = game.player
    local vendor = Vendor.get(posting.vendorId) or {}
    if player then
        player.postingHouse = vendor.name or posting.vendorId
        player.postingWork = posting.def.description or posting.def.name
    end
    require("models.conversation").play(Errand.postingScene(posting), function(answer)
        if player then player.postingHouse, player.postingWork = nil, nil end
        if answer == "accept" then
            -- The way is open: the next step through this door carries the company in, and the marker
            -- inside will not ask again (openEncounter reads the same flag).
            objCell.errandAnswered = true
            -- ...AND THE COMPANY IS NOW CARRYING IT, which is the second half of saying yes and was
            -- missing. `errandAnswered` is a fact about this DOOR -- it stops the same question being
            -- asked twice -- and nothing about it reaches the run's own list of work. So a player who
            -- agreed to a posting saw no row for it on the checklist, walked away, and had nothing
            -- anywhere to say what they had agreed to or where. Recording it is what puts the row up
            -- (game:worklist, through Errand.unaskedPosting) and what makes the shop's own list of
            -- outstanding asks true.
            Errand.accept(player, questId, game.quest and game.quest.floor or 1)
            saveRun()
        end
        -- ...and a refusal does nothing, deliberately. Nothing moved, so there is nothing to step back
        -- from -- see the note above the function.
    end)
    return true
end

function game:askErrand(cell, posting)
    local player = game.player
    local vendor = Vendor.get(posting.vendorId) or {}
    if player then
        player.postingHouse = vendor.name or posting.vendorId
        player.postingWork = posting.def.description or posting.def.name
    end
    require("models.conversation").play(Errand.postingScene(posting), function(answer)
        if player then
            player.postingHouse, player.postingWork = nil, nil
        end
        if answer == "accept" then
            -- Taken on before the fight opens, so the run carries it whichever way it was
            -- agreed to -- at the door or standing on the marker (see askErrandAtDoor).
            require("models.errand").accept(game.player, cell.encounter and cell.encounter.questId,
                game.quest and game.quest.floor or 1)
            game:openEncounter(cell, { errandAnswered = true })
        elseif game.map and game.map.retreatFromEncounter then
            -- Back onto the tile they came from, the way a cleared stair steps the token off itself
            -- (game:openStairDown). A stop is only ever entered by ARRIVING at it, so a refusal that
            -- left the party standing on the marker would be work they could not walk back into.
            game.map:retreatFromEncounter()
        end
    end)
end

-- THE FIRST RELIC EXPLAINS ITSELF, ONCE, IN FRONT OF THE STOP THAT IS OFFERING IT.
--
-- A relic card says what a relic DOES in exactly the register an item tooltip uses -- "+1 magic defense
-- for the whole company" -- and it is bought with the same gold, off the same kind of shelf, as a coat
-- that is kept forever. Nothing on that screen says this one is handed back at the stair. The lesson is
-- therefore about a SCOPE, which is the one thing the shelf cannot show, and it has to land BEFORE the
-- stop is answered rather than after the gold is spent.
--
-- A WINDOW, not a bubble: "these last until you climb out, and gear does not" is a rule with a
-- consequence, and a tail on a shelf row cannot carry one (ui/panels/tutorial_note.lua draws that line).
--
-- OPENED IN FRONT OF WHATEVER IS ALREADY UP rather than instead of it -- the same move the Armory's tab
-- lessons make (ui/panels/party.lua). The Reliquary's slate, the cart's shelf, the Stone's price: the
-- panel the player walked onto is built and standing behind the window, so dismissing the lesson leaves
-- them on the stop they stepped on rather than back on an empty floor. Call it AFTER setting the panel;
-- with nothing open (a relic that simply arrived -- the whetstone at camp, a dilemma's answer) it opens
-- alone and closes onto the map.
--
-- The mark is spent when the window is CLOSED, and saved there: a modal has certainly been read, and a
-- player who quits on the stop must not be taught the same thing again on the way back in.
function game:teachRelics()
    if Descent.relicsTaught(game.player) then return end
    local behind = game.activePanel
    game.activePanel = TutorialNote.new({
        title = Locale.line(NOTES_CONV, "relics_title"),
        body = Locale.line(NOTES_CONV, "relics_body"),
        onClose = function()
            game.activePanel = behind
            Descent.markRelicsTaught(game.player)
            Player.save()
        end,
    })
end

-- THE HAND ON THE STOP (models/mimic.lua). Every face a mimic wears springs through here, on that
-- stop's own act: rewrite the tile as the fight it always was and re-enter through the one seam every
-- other fight on this board comes through (game:openEncounter), rather than launching a battle from
-- inside a panel -- the combat branch owns the deployment, the flee offer, the walk-off, the injuries
-- and every save between them, and a second launcher would be a second copy of all of it drifting.
--
-- `loot` is the chest's own contents when the face IS a chest; any other face has swallowed a chest's
-- worth, rolled at this floor's tier (Mimic.chestsWorth) -- SLICE G, one payout rule for every face.
-- Either way it rides across as `carried`, which arms the body AND is what the win hands over.
function game:springMimic(cell, opts, loot)
    local enc = cell.encounter
    loot = loot or Mimic.chestsWorth(enc, { floorLevel = game.quest and game.quest.floorLevel,
        depth = game.depth, player = game.player })
    game.activePanel = nil
    cell.encounter = Mimic.spring(enc, loot)
    -- The tile is a different fight from the one that was memoised against it. Dropped rather than
    -- recomputed: game:cellMuster rebuilds on the next read (and the sealed roll taken for a chest is
    -- dropped with it -- an elite's husk chance is the same 0.50 a treasure's is, so the fight re-asks the
    -- identical question).
    if game.encounterMuster then game.encounterMuster[cell] = nil end
    require("models.sound").play("battle.hit")
    game:pushToast(enc.kind == "treasure" and "The chest stands up" or "It was a Mimic")
    game:openEncounter(cell, opts)
    return true
end

-- Engaging an encounter. Combat kinds (combat / elite / objective) drop into the
-- battle arena; every non-combat kind below has a panel of its own, and the plain modal at the
-- bottom is the fallback for a kind that has grown no branch yet.
--
-- `opts.errandAnswered` is set by the second call askErrand makes below, once a house's work has been
-- said yes to. Nothing else passes it, and a re-entered tile asks again.
function game:openEncounter(cell, opts)
    local kind = cell.encounter.kind
    local mp = game.quest and game.quest.map or {}

    -- No autosave here: the pre-encounter save already happened one beat ago, on APPROACH (the map's
    -- onApproach -> saveRun), with the token still on the previous tile. Saving again now would overwrite
    -- that with a snapshot standing on the stop itself -- which is what used to drop a resumed run straight
    -- into the battle. Each resolution below saves AGAIN, so a cleared stop persists past this point.

    -- A non-combat "meeting" objective: reaching the tile plays a scene and ends the leg instead of
    -- dropping into a fight. This is how the debut's aftermath walk finishes -- Saber catches the party
    -- at the gate out and asks in (arena_debut's followUp -> arena_saber_joins). She is already on the
    -- roster (the debut's rewardCharacter), and the join banner the arena outro held for this scene
    -- folds onto it when it plays (Conversation.drainJoins). Completion routes exactly like a cleared
    -- combat objective: a scripted caller's onComplete goes home, a board quest pays out and returns.
    local objSpec = kind == "objective" and objectiveAt(cell) or nil

    -- A HOUSE'S WORK SAYS WHOSE IT IS BEFORE IT IS FOUGHT, and asks whether to fight it at all.
    --
    -- A floor's ends are all the same marker on the same kind of dead end, and two of them belong to a
    -- house: the job it asked for over its counter, and the posting that opens a house with no door
    -- yet. Neither ever said so out loud. Walking into the second of those meant fighting a siege for a
    -- quartermaster the company had never met and finding out what it had been for from a shelf that
    -- moved the next time they were in town (models/errand.lua's Errand.posting).
    --
    -- ONLY UNDERGROUND. The seam is the descent's -- an errand is seated on a floor and nowhere else --
    -- and a scripted leg's objective is not a thing anybody may decline: the prologue's flight has no
    -- answer for a refusal, and would sit on the map with nothing left to do.
    -- THE CIRCLE'S GATE. Her stair is barred until this circle's own condition is met
    -- (models/descent.lua's Descent.gateState), and walking onto it while it holds says what is holding
    -- it rather than refusing silently. The cell is left uncleared, so the marker stays and the company
    -- can come back once the condition is answered.
    --
    -- Asked only of the STAIR: a floor carries several ends and the gate belongs to exactly one of them.
    -- `wardFor` and `questId` are what tell the others apart (and `leadIn`, a general's side-end).
    --
    -- A LEAD-IN THAT HAS CLOSED says so and stays put (models/hoard.lua): the Burglary once the treasury is
    -- empty or its passage sealed, the Shrine once it is broken. Asked here, when it is stepped on, because
    -- a kept board keeps its cells and cannot be told to drop one.
    if game.descent and objSpec and objSpec.leadIn then
        local Hoard = require("models.hoard")
        if not Hoard.leadInOpen(objSpec.leadIn, game.player) then
            game:pushToast(objSpec.leadIn == "shrine" and "The Shrine is already broken."
                or "Her treasury has nothing left to take from here.")
            return
        end
    end
    if game.descent and objSpec and not objSpec.questId and not objSpec.wardFor and not objSpec.leadIn then
        local st = game:stairGate()
        if st and not st.met then
            -- A TOLL IS THE ONE GATE THE PLAYER CAN ANSWER ON THE SPOT, so it is asked rather than
            -- reported: the stair takes a share of the mule, and handing it over is a decision made in
            -- front of the price. Every other gate is a fact about the floor and can only be told.
            local carrying = haulCount(game.descent)
            local due = Descent.tollFor(st.sin, carrying)
            if st.kind == "toll" and due > 0 then
                game.activePanel = Choice.new({
                    title = "The Stair Takes Its Share",
                    prompt = "She counts what you are carrying and names her price: " .. due ..
                        (due == 1 and " find" or " finds") .. " of the " .. carrying .. " on the mule.",
                    options = {
                        { label = "Pay", desc = "Hand it over and go down.",
                          accent = { 0.86, 0.66, 0.30 },
                          cb = function()
                              game.activePanel = nil
                              game:payToll(due)
                          end },
                        { label = "Refuse", desc = "Keep the lot. The stair stays shut.",
                          accent = { 0.88, 0.45, 0.33 },
                          cb = function() game.activePanel = nil end },
                    },
                    onClose = function() game.activePanel = nil end,
                })
                return
            end
            local said = st.label or "The way down is barred"
            if st.kind == "toll" then
                said = said .. " -- and you carry nothing she wants"
            elseif st.need and st.need > 0 and st.kind ~= "ward" then
                said = said .. "  (" .. (st.have or 0) .. " of " .. st.need .. ")"
            end
            game:pushToast(said)
            return
        end
    end

    local posting = game.descent and objSpec and Errand.posting(game.player, objSpec.questId)
    -- ...unless the doorway already asked (game:askErrandAtDoor). On a board of rooms the question is
    -- put on the threshold, and a company that answered yes there has answered; asking again on the
    -- marker two tiles later would be the same house introducing itself twice.
    if posting and not (opts and opts.errandAnswered) and not cell.errandAnswered then
        game:askErrand(cell, posting)
        return
    end

    if objSpec and objSpec.meet then
        cell.cleared = true
        game.complete = true
        local function finish()
            if openExitRoad(cell, objSpec) then return end
            if game.onComplete then
                game.onComplete()
                return
            end
            -- A DESCENT floor's stair. The leg is over but the RUN is not, and neither is the floor:
            -- the landing credits the circle, deals what the guardian was carrying, and opens the way
            -- down as a tile to walk back to. Placed above the board-quest payout rather than inside it
            -- so a descent never touches Quest.complete, which has no floor to complete.
            if game.descent then
                game:openLanding(cell)
                return
            end
            -- A `meet` objective pays exactly as a fought one does.
            game.reward = game:payObjective(cell, nil)
            -- ...and leaves the day open if the ground still has work on it. A meeting is a piece of
            -- work like any other now; only the last one ends the expedition.
            if not game:tripCleared() then
                saveRun()
                return
            end
            game:bankHaul()
            clearRun() -- the day is over; the save below then writes no run to resume
            if game.player and game.reward then game.player.pendingSummary = game.reward end
            State.switch(require("states.hub"))
        end
        if mp.objective.conversation then
            require("models.conversation").play(mp.objective.conversation, finish)
        else
            finish()
        end
        return
    end

    -- A DROPPED PACK WITH SOMETHING STANDING ON IT is a fight like any other, and goes through the
    -- arena on the ordinary path: the same deployment phase, the same relics, the same salvage, the
    -- same injuries. What is different is only what winning pays, which onWin handles below.
    --
    -- Guarded ONLY when the drop carries a cast (see markBodies). A pile left before the guard existed
    -- falls through to the unconditional pickup at the bottom of this function, which is what it was
    -- dropped under.
    local guardedPack = kind == "pack" and cell.encounter.composition ~= nil

    -- ASKED THROUGH THE MODEL rather than restated here, and the reason is the marker. The overworld
    -- draws a shared combat border on every stop that opens the arena (ui/overworld_map.lua's
    -- COMBAT_BORDER), which is a PROMISE about this branch -- so the two have to be one question or the
    -- board eventually advertises a fight that does not happen. The `meet` walk-out returns above this
    -- and Encounter.opensBattle excludes it too, which is the same answer reached twice on purpose.
    if EncounterModel.opensBattle(cell.encounter) then
        -- Everything that has to know WHO IS STANDING WHERE, resolved once the deployment phase commits
        -- and handed back to the battle. It cannot be computed here any more: the player chooses which of
        -- the company take the field, and on which tiles, over the real board (docs/deployment.md), so
        -- the front line does not exist until they have. Battle calls this with:
        --   deployed -- the company members actually placed, in placement order
        --   front    -- those of them standing on the forward line of the deploy zone
        -- and gets back the two things battle setup stamps onto the units at spawn.
        --
        -- What each half does is unchanged:
        --   * companion overworld abilities spend their banked readiness onto the party's carried
        --     resources (the chars ride in by reference): Rowan's Vigil readies the front line, Saber's
        --     Held Swing pours her banked steps into her opening;
        --   * relics do the same through a battleStart dispatch, queueing each combat relic's boon (a
        --     barrier, Haste, an empower) via grantBoon for battle setup to drain onto the units, and the
        --     trait-relics (Martyr's Bell) resolve to the members who wear them this fight, by identity.
        local function resolveOpening(deployed, front)
            local frontRow = function() return front or deployed end
            fireAbility("battleStart", { cell = cell, party = deployed, frontRow = frontRow })
            local relicCtx = fireRelics("battleStart", { cell = cell, party = deployed, frontRow = frontRow })
            -- WHAT AN INJURED BODY FIGHTS UNDER, stamped at spawn beside the relics' own boons because
            -- it is the same kind of thing: a status the unit ARRIVES wearing rather than one anything
            -- on the board applied. Two sources, one seam -- so combat never learns what an injury is
            -- (models/injury.lua's Injury.combatEffects).
            --
            -- Over the whole company for the same reason the relic traits are: a benched member has to
            -- arrive already carrying it when they rotate on.
            local boons = Relic.openingBoons(relicCtx)
            for _, char in ipairs((game.player and game.player.roster) or {}) do
                -- The CHAR goes in as well as the id: the clamp that stops a stacked injury taking a
                -- stat to zero is measured against this body's own base (models/injury.lua's
                -- Injury.STAT_FLOOR), and a caller that omits it gets the authored magnitudes unfloored.
                for _, effect in ipairs(Injury.combatEffects(game.player, char.id, char)) do
                    boons[#boons + 1] = { char = char, id = effect.id, opts = effect.opts }
                end
            end
            -- ...AND WHAT A STOP ON THIS FLOOR LEFT FOR THE NEXT FIGHT (Descent.queueOpening): a meal the
            -- company ate, or the smell of blood that has the beasts opening Starving. Whole-side rows,
            -- carrying `side` instead of `char`, and taken here so the queue is spent by exactly one fight.
            if game.descent then
                for _, row in ipairs(Descent.takeOpening(game.descent)) do boons[#boons + 1] = row end
            end

            return {
                openingBoons = boons,
                -- Over the whole COMPANY, not just the deployed four: a party-scope relic is worn by
                -- everyone who marched, and a benched member has to arrive already wearing it when they
                -- rotate on. Only frontRow scope narrows, to the line actually put forward.
                relicTraits = Relic.combatTraitsByChar(game.relicState, game.player,
                    game.player and game.player.roster, front or deployed),
                -- THE FLAT STATS the run's relics grant, aggregated once with every stack already
                -- multiplied out (models/relic.lua's base + (n-1) * step). One bag for the whole
                -- company -- a relic is worn by everyone who marched -- so unlike relicTraits it needs
                -- no per-char map, and battle setup folds it beside the meal.
                relicBonus = {
                    bonus = Relic.statBonus(game.relicState),
                    maxBonus = Relic.maxBonus(game.relicState),
                    resist = Relic.resistBonus(game.relicState),
                    -- Per-relic rows for the damage-breakdown tooltip, resolved here rather than on
                    -- hover: that tooltip reads flatStat every frame the mouse is over a body.
                    parts = Relic.bonusParts(game.relicState),
                    -- THE RARE TIER'S INVERSIONS, with every magnitude already laddered. Resolved once
                    -- here so no hot path -- a stat read, a damage preview, a move overlay -- ever walks
                    -- the shelf. Nil for a run carrying no rare.
                    rules = Relic.resolvedRules(game.relicState),
                },
            }
        end

        -- A side-fight's takings, granted. THE single seam for them, and it is reached two ways now:
        -- from the battle summary's Continue when the fight was played, and from the walk-off below
        -- when it was not. Both panels only DISPLAY the spoils; this is where they land, which is what
        -- keeps them from ever being counted twice or paid differently depending on how the fight was
        -- resolved. (The objective pays through Quest.complete instead -- see onWin.)
        local function grantSideSpoils(spoils)
            if spoils then
                if (spoils.gold or 0) > 0 then Player.addGold(game.player, spoils.gold) end
                -- WHAT FITS ON THE MULE, and the rest is left where it fell (models/mule.lua).
                --
                -- SPLIT RATHER THAN REFUSED, which is the opposite call to the treasure chest above and
                -- the difference is what the thing IS: a chest is one object with a lid, and a fight's
                -- takings are a pile off several bodies. Refusing the pile outright would mean a company
                -- one slot short walked away from a won fight with nothing, which reads as the game
                -- eating a reward rather than as a bag being full.
                --
                -- THE CEILING IS BACK (Descent.CARRY_MAX). It was deleted with the mule on the grounds
                -- that "the wipe takes nothing now, so the ceiling was guarding a stake that no longer
                -- exists" -- and the wipe takes the haul again (Descent.wipe), so the stake is back
                -- and the bag has a bottom again.
                --
                -- ASKED FRESH PER PIECE rather than counted down from one reading. Descent.carryRoom
                -- derives from Player.atRisk, which is a live diff against the entry snapshot, so a
                -- grant that stacks into a pile the company already had moves the number by one exactly
                -- as a new object does. A local counter would have to model stacking itself, and would
                -- be the second thing in this file that believes it knows what "carrying" means.
                --
                -- UNCAPPED OFF A DESCENT -- see carryRoom at the top of this file.
                -- (2026-11-14) WHAT DOES NOT FIT IS PUT DOWN, not thrown away: the surplus lies on the
                -- cell the fight was fought from and the map marks it (models/ground.lua).
                local spill = {}
                -- ...AND A FIND ARRIVES AT THE LEVEL ITS FLOOR IMPLIES (Spoils.foundLevel). Applied at
                -- the GRANT rather than folded into `spoils.loot`, which stays a plain list of ids --
                -- the same reason `sealed` is a field of its own: every reader of `loot` (the summary
                -- panel, the reveal, the tutorial's grants) would otherwise have to learn a new shape.
                -- Nil off a descent, so the campaign hands over base pieces exactly as it did.
                local foundAt = game.quest and game.quest.floorLevel or nil
                for _, id in ipairs(spoils.loot or {}) do
                    local level = Spoils.foundLevel(foundAt)
                    local piece = Item.instantiate(id, nil, level)
                    if piece and not game:bagTakes(piece) then
                        spill[#spill + 1] = piece
                    else
                        Player.grantItem(game.player, id, level)
                    end
                end
                -- ...and the unread find, on the rare stop that paid one (models/identify.lua). Granted
                -- through Identify.grant rather than Player.grantItem: the piece goes into the stash as a
                -- HUSK, and the id it is really built on is the one thing the player has not bought yet.
                for _, find in ipairs(spoils.sealed or {}) do
                    if carryRoom() <= 0 then
                        local husk = Identify.sealed(find.id, find.floor)
                        if husk then spill[#spill + 1] = husk end
                    else
                        Identify.grant(game.player, find.id, find.floor)
                    end
                end
                -- The salvage floor: every won fight leaves forging stock behind, so a stop that
                -- rolled no loot is still worth having stopped at (models/spoils.lua). Banked straight
                -- to the player rather than onto the run's cache haul, because a cleared fight does not
                -- un-clear -- there is nothing here for the objective's double-payout guard to protect.
                --
                -- A material takes a slot in the bag now (models/material.lua), so a full one leaves the
                -- surplus behind and says so, in the words the finds' toast above uses.
                for id, n in pairs(spoils.materials or {}) do
                    local over = Player.addMaterial(game.player, id, n)
                    while over > 0 do
                        local stack = Material.instantiate(id, over)
                        if not stack then break end
                        spill[#spill + 1] = stack
                        over = over - (stack.quantity or over)
                    end
                end
                -- SAID OUT LOUD, always, by leaveOnGround's own toast: a reward that silently fails to
                -- arrive reads as a bug however correct the bookkeeping is.
                game:leaveOnGround(spill)
                Player.save()
            end

            -- A THIN CHANCE OF A CROSSING TOKEN, on any won fight (models/voucher.lua's FIGHT_CHANCE).
            --
            -- HERE rather than at the three call sites, because this is the one seam every won fight
            -- passes through -- a road fight, a fight walked over without watching, and the floor's own
            -- guardian all pay through this call, which is exactly the property the salvage above
            -- relies on. Putting the roll anywhere else would give one of those three a different
            -- chance to the other two, and nothing would report it.
            --
            -- A won fight used to roll a thin chance of a crossing token here. The Crossing is retired
            -- and a companion is met at their house's opener instead, so a fight pays its spoils and
            -- nothing else.

            -- Companion abilities react to the win (Xin heals, Ren distils a dose, Rowan banks a
            -- vigil, Clem takes her cut, Gyeom studies), then the relics do too (Pilgrim's Coin pays,
            -- Alms Bowl heals, a Vice bites). Save so their effects persist.
            fireAbility("encounterCleared", { cell = cell, spoils = spoils })
            fireRelics("encounterCleared", { cell = cell, spoils = spoils })
            -- ...and the company's own GEAR, which is where the three between-fight relics went when
            -- the shelf was parked (models/item_hook.lua). Fired beside the other two rather than
            -- folded into either: an ability is keyed to who is in the party and a relic to what the
            -- run picked up, and this is keyed to what a body is WEARING, so it walks the roster's
            -- grids fresh every time. Runs after them for the ordering the Tithe wants -- a rule that
            -- gags recovery is on the unit by then.
            fireItems("encounterCleared", { cell = cell, spoils = spoils })
            -- ...and a fight nearer the Rift Mule's return, if it is up top (models/send_up.lua).
            if game.descent and require("models.send_up").tickMule(game.player) then
                game:pushToast("The mule is back.")
            end

            -- AN ELITE DROPS A RELIC (2026-10-24, models/relic.lua): one, at most once per floor per
            -- trip, rolled off this floor's pool. Here because a fought elite and a walked-off one both
            -- pay through this call, and neither path opens a panel after it.
            if game.descent and cell.encounter and cell.encounter.kind == "elite"
                and Relic.eliteDrop(game.relicState, game.depth,
                    { depth = game.depth, sin = game.quest and game.quest.sin }) then
                game:openRelicOffer()
            end

            -- LEVEL-UPS, in every mode. This used to be gated on `game.descent`, because a campaign
            -- roster levelled off prestige and the experience combat banked was a counter nobody read.
            -- Prestige no longer sets anybody's level (models/player.lua), so the gate is gone and this
            -- is now the single place in the game where experience becomes a level.
            --
            -- This seam rather than the battle's own end because it is ALREADY the single point every
            -- won fight passes through, side-fight, stair guardian and objective alike (see the header
            -- above), so there is no second place that could forget. Growth.resolve is idempotent, so a
            -- body that earned nothing this fight costs a comparison.
            --
            -- The bench's share was already awarded where the fight ended (states/battle.lua's
            -- finishBattle, the only place that knows who stood on the board); this turns everybody's
            -- banked experience into levels.
            if game.player then
                -- ...on the one curve there is. It used to branch on `game.descent` for a steeper
                -- descent-only ladder, which meant every seam standing outside a run -- Act 0's whole
                -- tutorial included -- quietly cashed out on the cheap one (models/experience.lua).
                --
                -- WHO IS LEFT TO RESOLVE HERE IS THE BENCH. A body that stood on the board took its
                -- level the moment it crossed, on the Fire Emblem card (states/battle.lua's
                -- releaseLevelUps -> Experience.resolveOnBoard), so resolveParty returns no row for it
                -- and it is not toasted a second time. What remains is the benched share paid at
                -- finishBattle -- bodies the player never watched swing, which get the plain line --
                -- plus the rare board body whose fight was decided before the board settled.
                for _, up in ipairs(Experience.resolveParty(game.player.roster)) do
                    game:pushToast((up.char.name or up.char.id) .. " reaches level " .. up.toLevel)
                end

                -- ...AND WHAT THAT OPENED ON THE COUNTER. A shelf rung is a class level now
                -- (Quest.shelfRung), and a class level rises out of ordinary swinging rather
                -- than out of any event a seam could wrap -- so the market is asked here, at
                -- the same single point every won fight passes through, whether the fighting
                -- crossed a rung. Marks the rows; the dot on the door falls out of that
                -- (Vendor.hasMarkedStock) and goes out when the shelf is read.
                local opened = Market.markOpened(game.player)
                if opened then
                    game:pushToast(#opened.items .. (#opened.items == 1 and " new ware" or " new wares")
                        .. " at the market")
                end
            end

            if game.player then Player.save() end
        end

        -- A ROLLED FIGHT IS NOT A PLACE, so once it is over the tile goes back to being bare ground.
        --
        -- Every SEATED stop resolves by staying put and going dim (`cell.cleared`), because its marker is
        -- a record of somewhere the company has been: a spent cache, a beaten elite, a stair standing
        -- open. A wandering fight was never on the board at all -- Descent.wander deals it onto whatever
        -- tile the company happened to be standing on (onArrive, above) -- so a cleared plate left behind
        -- is crossed swords drawn over an empty stretch of corridor. Walk a floor and the map fills up
        -- with the history of the METER instead of with the floor.
        --
        -- AND THE RESIDUE DOES NOT STAY SPENT, which is the half that makes this a bug rather than a
        -- blemish. Descent.rearmFloor wakes every cleared combat on a kept board, so each of those plates
        -- comes back LIVE on the next trip down: ordinary seated fights, breeding one per wanderer per
        -- visit, on a floor whose whole design seats none. models/descent.lua holds the other end of the
        -- repair, for the boards already written this way.
        --
        -- The flee path has always done exactly this, for exactly this reason (see onFlee below). The two
        -- winning paths -- fought and walked off -- simply never learned it.
        local function retireRolledFight()
            if cell.encounter and cell.encounter.wandering then
                cell.encounter, cell.cleared = nil, nil
            end
        end

        -- The battle launch itself, deferred behind the walk-off offer for a fight the company has
        -- outgrown (below).
        local function startBattle()
        -- THE PROWL MEASURES TIME SINCE THE LAST FIGHT, not time since the last ROLLED fight, so walking
        -- into a seated one resets it too (Descent.calmProwl). Without this a company that had just
        -- fought the floor's elite could be found by a wanderer four tiles later, which reads as the
        -- floor piling on rather than as the floor being dangerous.
        --
        -- ...but not one the meter itself just dealt: that one was calmed as it was dealt (game:onArrive)
        -- and calming it twice would advance the leg twice, which re-deals the next interval and the next
        -- monster off a salt nothing walked to.
        if game.descent and not (cell.encounter and cell.encounter.wandering) then
            Descent.calmProwl(game.descent)
        end
        -- Tutorial leg only (the prologue's flight): snapshot the party BEFORE the fight so the defeat
        -- panel's "Try Again" can restart THIS same encounter with a whole party -- consumed potions and
        -- any downed member undone. In-memory only, no disk save. The cell is not yet marked `cleared`
        -- (onWin does that), so a retry preserves overworld progress and loot already collected. A normal
        -- quest takes no snapshot: losing it still costs the run (Return to City, below).
        local retrySnapshot = game.tutorial and game.player and Save.snapshot(game.player) or nil
        -- THE FIGHT DOES NOT LEAVE THE MAP. states/battle.lua is entered as a SUB-STATE of this one
        -- rather than switched to: this state stays `State.current`, keeps its grid, its camera and the
        -- chamber the company is standing in, and forwards update/draw/input to the battle while one is
        -- running (see game.update and the callbacks at the foot of this file).
        --
        -- It costs almost nothing because battle.lua never switched anything itself -- it has always
        -- handed control back through `onWin` / `onLoss`, and the callbacks below have always resumed by
        -- assigning State.current rather than switching, precisely so the map would survive the fight.
        -- The state machine was the only thing insisting a fight was somewhere else.
        local Battle = require("states.battle")

        -- WHERE THE BOARD GOES: centred, as it always was before the rooms.
        --
        -- It was PINNED for a stretch, onto the chamber the fight was found in, and the reason was a
        -- coincidence rather than a principle: a vaults chamber and a battle board were both eight tiles
        -- at 64 logical pixels, so handing over the room's top-left made them one rectangle instead of
        -- two that happened to be the same size.
        --
        -- A place is one cell. Pinning an 8x8 board to a 101-pixel cell hangs half the arena off the
        -- side of the screen, which is what it did the first time this was run -- and centring the board
        -- ON the cell would only move the clipping to the floors where the fight is near an edge. The
        -- continuity it bought is real, and what carries it now is not the picture: the company deploys
        -- on the side they walked in from (ui/overworld_map.lua's :entryEdge), on a board rolled for the
        -- ground they are standing on. The floor itself is no longer drawn behind the fight at all --
        -- see game.draw for why a fight is the same screen however it was entered.
        --
        -- The fight's own space, claimed before enter() lays a single column out in this one.
        game.useHandheldSpace(true)
        game.battle = Battle
        Battle.enter(Battle, {
            encounter = cell.encounter,
            biome = mp.biome,
            -- THE SIDE THE COMPANY CAME IN ON, so they deploy where they walked in from.
            --
            -- This was read off the geometry -- which wall of the chamber the doorway was in
            -- (Overworld:entryEdge) -- because on a board of rooms the door was a fact about the room.
            -- A place has no doorway: the only thing that decides which side you arrived on is the step
            -- that brought you, so the map widget records it and the arena reads it (Arena's
            -- defaultZoneBlock). Simpler, and exactly as true.
            entry = game.map and game.map:entryEdge() or nil,
            quest = game.quest,
            -- The objective's own scene, played over the board with the general standing on it
            -- (states/battle.lua's openingConversation). This is the ONLY seam an antagonist can
            -- speak from: `intro` plays over the hub before the party is even picked, and by the
            -- time `outro` runs the target of an `assassinate` is dead.
            -- ...or the scene the prologue's prowl put on the cell (states/prologue.lua's FLIGHT_QUEST).
            opening = (objSpec and objSpec.opening) or cell.encounter.opening or nil,
            -- WHICH end this is, resolved from the tile rather than looked up from the run: the
            -- composition, the escorts, the win condition and the board all come off this one spec
            -- (models/encounter_battle.lua), and a ground carrying three quests has three of them.
            objective = objSpec,
            -- WHAT WINNING THIS END PAYS, for the victory screen to name (game:previewObjectiveReward).
            --
            -- A FUNCTION rather than a value, because the answer is not knowable yet. It turns on what the
            -- player owns, and a fight is exactly the beat that can move that -- a thief lifting the
            -- guardian's own piece mid-battle would make a value read at launch name a thing already in
            -- the stash. Called once, when the summary is built.
            --
            -- AND ONLY FOR AN END. Every stop on a floor came through here with this callback attached,
            -- and `objSpec` is nil for all of them but the objective -- which Descent.objectiveReward
            -- reads as "the stair guardian" by contract (tests/objective_reward_spec.lua asks it that
            -- way). So a road fight three tiles from the stair was asking what the FLOOR pays and being
            -- told the guardian's own piece: the victory screen named the Beggar's Bowl after every win
            -- on a lust floor, plus the circle's tokens under it, while the grant -- which hangs off the
            -- objective alone (game:openLanding) -- never handed one over. A reward named and never paid,
            -- once per fight. Gated on the CELL rather than on `objSpec` being non-nil, because "is this
            -- the end" is a fact about the stop, and objectiveAt's fallback is allowed to come back empty.
            objectiveReward = kind == "objective"
                and function() return game:previewObjectiveReward(objSpec) end or nil,
            depth = game.depth,
            -- Who is still standing when the last door opens; read only by the finale's composition
            -- (data/quests/quest_the_gate_below.lua) and nil-safe everywhere else.
            generalsStanding = Descent.generalsStanding(game.player),
            -- What the defeat panel's button is called, and it has to name what the button DOES. It said
            -- "End the Run", which was accurate when a wipe ended everything and is now the one thing a
            -- wipe does not do: onLoss below wakes the company in the CITY with their levels and kit.
            --
            -- ...AND IT NAMES THE CITY BECAUSE THAT IS WHERE THEY WAKE. It read "Wake at the Gate" for
            -- as long as a rout put the company at the mouth of the stair; both exits come home to the
            -- town now (onLoss), and a button that named the wrong room would be the same mistake one
            -- paragraph up, made about a place instead of about a price.
            lossLabel = game.descent and "Wake in the City" or nil,
            -- ...and what that same exit is called when the company is still standing. A rout is not a
            -- wipe -- it falls back onto the floor it came from with every find it made -- so a button
            -- reading "Wake at the Gate" would be naming a price this exit does not charge. Which of the
            -- two is shown is decided by the board at the moment the fight is decided, since only it knows
            -- whether anybody was left (states/battle.lua's lose stamps `battle.routed`).
            routedLabel = game.descent and "Fall Back" or nil,
            -- WHETHER A SMOKE MAY END THIS FIGHT (data/items/consumable/consumable_smoke.lua): true, or
            -- the reason it may not. Underground only, and never on a stair -- the guardian, her ward and
            -- the Crown are the work a floor is walked for. Its exit is the rout below (onLoss).
            smoke = game.descent and ((kind == "objective" and objSpec and not objSpec.questId
                and not objSpec.leadIn) and "Not on a stair." or true) or nil,
            -- THE WAY OUT, offered on the deploy screen (models/flee.lua, ui/deploy_phase.lua).
            --
            -- A DESCENT ONLY, and the narrowness is the point. Down here the ordinary fighting is rolled
            -- as the company walks (Descent.PROWL_STEPS) and arrives with no marker to read, so the
            -- judgement the muster band used to support has nowhere else left to be made. A campaign
            -- ground still deals its fights onto tiles you can see, price and route around, so nothing
            -- there has lost anything that needs giving back -- and handing every quest leg a free exit
            -- would re-price the campaign as a side effect of a dungeon problem.
            --
            -- THE ODDS ARE THE MARKER'S OWN NUMBER (game:musterMargin), which is what keeps this from
            -- becoming a second opinion about how strong the company is.
            fleeChance = game.descent and Flee.allowed(cell.encounter)
                and Flee.chance(game:musterMargin(cell)) or nil,
            onFlee = (game.descent and Flee.allowed(cell.encounter)) and function()
                local run = game.descent
                local chance = Flee.chance(game:musterMargin(cell))
                if not Flee.roll(run and run.seed, run and run.leg, chance) then
                    -- CAUGHT. The enemy line opens the fight Hasted (Combat.dressSide), and the badges
                    -- land on their tokens now, on the deploy screen, so the company can see what it is
                    -- walking into before it rings the bell. Nothing else changes -- same board, same
                    -- spoils, same win condition -- because what was gambled was the shape of the fight,
                    -- not the fight.
                    Combat.dressSide(game.battle and game.battle.combat, "enemy", Flee.CAUGHT_STATUS,
                        { duration = Flee.CAUGHT_TICKS })
                    return "They cut you off. They start this fight Hasted."
                end
                -- AWAY. A rolled fight is not a PLACE -- it was dealt onto the tile the company was
                -- standing on and it was never part of the floor -- so getting out takes it off the
                -- board entirely. A seated elite IS a place: it stays exactly where it is, uncleared,
                -- still standing in the corridor to be walked around or come back for.
                retireRolledFight()
                -- The meter back to nothing, so a company that just broke away is not found again four
                -- tiles later. A fight fled is a fight met.
                Descent.calmProwl(run)
                ScreenFx.reset()
                game.activePanel = nil
                -- Back onto the tile they came from. The same step-off the tutorial retry uses, and for
                -- the same reason: it puts the company one tile shy with nothing re-fired.
                game.map:retreatFromEncounter()
                require("models.sound").music("music.overworld")
                game.endFight()
                game:pushToast("You break away.")
                saveRun()
                return nil
            end or nil,
            -- The sponsor's stock, for the salvage every won fight leaves behind (models/spoils.lua).
            -- Same value the map's caches were laid out with, so a run's fights and its dead ends pay
            -- into the same house.
            -- ...and an OBJECTIVE fight salvages in the house that posted it rather than in the run's:
            -- a ground can carry three houses' work, and the piece of work you took should pay in the
            -- stock of whoever asked for it.
            houseMaterial = (objSpec and objSpec.houseMaterial) or game.houseMaterial,
            -- This fight's authored difficulty FLOOR: the level its enemies may never drop below,
            -- however green the company walking in is. Scaling takes over above it (models/growth.lua,
            -- Growth.combatantLevel), so a floor stops a beat being walked on a replay or in New Game+
            -- without freezing it at a level the party has long outgrown. Read off the objective first,
            -- then the quest, so a line can set one floor for all its fights and a single beat can raise it.
            floorLevel = (objSpec and objSpec.floorLevel)
                or (game.quest and game.quest.floorLevel) or nil,
            -- ...and the level the world down here fights at, when the mode keeps a clock of its own. A
            -- descent hardens on DEPTH rather than on the calendar (Descent.dangerLevel); absent it,
            -- states/battle.lua falls back to the day, which is the campaign's answer and unchanged.
            enemyLevel = game.quest and game.quest.dangerLevel,
            spawnFloor = game.quest and game.quest.spawnFloor, -- a hunt: the enemy follows the company
            -- WHO WALKED DOWN THE STAIR, which underground is four and not the roster (Descent.party).
            -- The expedition is picked at the Gate and fixed for the run, so the deployment phase has
            -- nothing left to choose: it places the four it is given, and only their ARRANGEMENT is
            -- still a question. There is no bench down here, which is the premise models/injury.lua is
            -- priced against -- and, since the Quest Board went (models/quest.lua), there is no bench
            -- anywhere: the phase itself no longer has one to put anybody on (docs/deployment.md).
            --
            -- The roster fallback below is for a caller with no run behind it -- a probe, a debug hand.
            -- No live path reaches it: a quest carries its run (game.descent = quest.descent), and every
            -- quest is a floor of one.
            party = (game.descent and Descent.party(game.descent, game.player))
                or (game.player and game.player.roster) or {},
            player = game.player, -- so the phase can remember who was fielded (Player.noteDeployed)
            -- Act 0 holds the company under its exit level, and the fight that opens the way out pays
            -- it on the win (states/prologue.lua's prologue.xpCap). Nil on every leg after the prologue.
            xpCeiling = game.xpCap and game.xpCap.ceiling or nil,
            xpOnWin = game.xpCap and objSpec and objSpec.opensExit and game.xpCap.exit or nil,
            -- ...and banks nothing toward a class there (Combat.awardTechnique): Act 0 teaches none.
            classCredit = not game.xpCap,
            -- The supper bought at the Cafe before this quest (models/meal.lua): one platter, worn by
            -- the whole company at every fight of the run, and cleared when the run resolves. Read live
            -- off the player rather than snapshotted at launch, so a resumed run picks it up too.
            meal = Meal.held(game.player),
            -- Resolved AFTER placement, since the front line is a thing the player chooses on the board.
            -- Returns { relicTraits, openingBoons } for battle setup to stamp at spawn; see above.
            resolveOpening = resolveOpening,
            -- WHERE A LIFT LANDS when the thief's own grid is full: appended by reference, so a theft
            -- survives whatever the battle does next (Combat.steal).
            --
            -- THE PACK UNDERGROUND, and it is the one find in the game that does not arrive through
            -- Player.stow -- Combat.steal appends to this table directly rather than calling anything,
            -- so the branch has to happen where the table is handed over. A pickpocket nine floors down
            -- was stealing onto the town's shelf, which is a find landing somewhere the company cannot
            -- reach and a wipe cannot take.
            stash = game.player and Player.carryList(game.player),
            -- Victory resumes THIS overworld (no regenerate); the objective completes
            -- the quest instead. See the file header on why enter is skipped here.
            onWin = function(spoils)
                cell.cleared = true
                game.activePanel = nil
                -- (counted trips, 2026-10-23) A won fight makes this trip count (Gate.homecoming).
                if game.descent then require("models.gate").markWon(game.descent) end
                -- WINNING IS NOT THE SAME AS COMING OUT WHOLE. A member who went down is carried out
                -- alive (states/battle.lua's win) and keeps the injury anyway -- the free revive stands,
                -- and the injury is the price rather than the loss of the body. Here at the top of the
                -- callback rather than in either branch below, so the objective and an ordinary road
                -- fight charge the same thing and neither can be given a fork that forgets to.
                --
                -- The tutorial's ROAD STOPS are exempt: the flight leg is authored to be lost bodies and
                -- all, and a lesson that scars the company for every stop it fumbles is not a lesson.
                --
                -- ITS OBJECTIVE IS NOT EXEMPT, and that carve-out is where the injury mechanic is taught.
                -- The Champion fells Rowan by script at its last stage (utility_demon_sigil.lua), and the
                -- scene on the far side of this fight is the company carrying her to the Cathedral. A
                -- injury the ledger never recorded would make that scene prose describing something the
                -- game did not do -- so the one tutorial fight whose casualty is authored is the one
                -- tutorial fight that charges for it.
                --
                -- It costs the player nothing, which is what makes it safe to teach with: the prologue
                -- ends by opening the hub, and the Ward on that plaza is where the bone gets set. So
                -- the injury is live for exactly the stretch the scene is about -- from the Champion's
                -- last stage to the city gate -- and reaching the city IS the healing, with no special
                -- case anywhere to say so.
                -- AND THE TUTORIAL'S ONE INJURY IS NAMED, never rolled. A fall deals one of seven
                -- kinds (models/injury.lua) and five of them reserve almost nothing -- but the coach
                -- bubble waiting on the far side of this fight points at the DARK BAND on Rowan's bar
                -- in the party strip. A rolled Shattered Leg draws no band, and the one teaching moment
                -- the whole mechanic gets would be an arrow pointing at nothing. So the scripted
                -- casualty takes Blood Loss, which is the band and is what the lesson is about; the
                -- roll starts on floor one, where there is a second bubble to meet it.
                if not game.tutorial then
                    game:inflictInjuries()
                elseif kind == "objective" then
                    game:inflictInjuries(nil, "injury_blood_loss")
                end

                -- The flight leg's Use lesson: the party walks off the survivors' defence injured,
                -- with a pocket of draughts from the teaching chest and nowhere to spend them, so the
                -- button appears the moment that need does. Revealed on the leg's FIRST combat win --
                -- which the authored trail makes the defence (states/prologue.lua's FLIGHT_QUEST,
                -- stop 3) -- rather than keyed to an encounter id typed a second time over here.
                if game.tutorial == "flight" then game.useUnlocked = true end

                -- THE BREACH, BEATEN. What came up the stair was the Hollow Crown and whichever
                -- generals were still standing behind it (models/descent.lua's breachComposition), so
                -- putting it down IS beating the game -- met three floors up in a corridor instead of
                -- on its own ground, because the company let the floors below fill.
                --
                -- IT ENDS EXACTLY WHERE THE BOTTOM ENDS: finishCampaign banks the win (and opens the
                -- shuffle for the next descent), the run is cleared, and the credits roll with New
                -- Game+ offered. Two roads, one ending, and neither of them is a date on a calendar.
                --
                -- The tile is handed back its stair first. Nothing walks off this board -- the credits
                -- are the next screen -- but a floor is snapshotted by several paths and a cell left
                -- carrying a spent breach would come back as a fight with no way out behind it.
                if cell.encounter and cell.encounter.breach then
                    cell.encounter = cell.wasAscent or cell.encounter
                    cell.wasAscent = nil
                    cell.cleared = false
                    -- (counted trips) The Crown down is a trip home like any other (Gate.homecoming).
                    require("models.gate").homecoming(game.player, game.descent, false)
                    Player.finishCampaign(game.player)
                    clearRun()
                    -- The bag onto the shelf before the run goes: New Game+ carries the stash
                    -- (Player.newGamePlus) and a pack left full would be a shelf's worth of gear
                    -- sealed in a container the next campaign never opens.
                    if game.player then Player.unpack(game.player) end
                    if game.player then Descent.closeRunFights(game.player, game.descent or game.player.descentRun); Relic.endTrip(game.descent or game.player.descentRun, game.player); game.player.descentRun = nil end
                    Player.save()
                    State.switch(require("states.credits"), { newGamePlus = true })
                    return
                end

                if kind == "objective" then
                    game.complete = true
                    -- ...unless this end was standing ON the way out, in which case clearing it opens
                    -- that and the leg carries on (openExitRoad). Above the reroute below because the
                    -- whole point is that the sequencer is NOT called yet: the road is.
                    if openExitRoad(cell, objectiveAt(cell)) then return end
                    -- Prologue (or any scripted caller) reroute: hand the cleared objective back to
                    -- its sequencer instead of paying out and going home. No reward, no save -- the
                    -- prologue is not a board quest.
                    if game.onComplete then
                        game.onComplete()
                        return
                    end
                    -- Gold skimmed off the enemy during the fight (the Skimmer's Cut) arrives on the
                    -- spoils table, which this branch otherwise ignores -- a quest pays through
                    -- Quest.complete, not through spoils. Granted here so a skim earned in a quest
                    -- battle is still earned, and deliberately BELOW the prologue's early return
                    -- above: that leg pays nothing at all, and the takings go with it.
                    -- A DESCENT FLOOR'S STAIR GUARDIAN. The same fork the `meet` branch above takes,
                    -- and it is here as well because from stage 3 the stair is FOUGHT rather than
                    -- walked onto -- the objective that ends a floor is a set-piece now, so this is the
                    -- branch a cleared floor actually comes out of.
                    --
                    -- Above the payout rather than inside it: a floor has no Quest.defs entry to
                    -- complete, and clearRun here would bank the very haul the landing is about to put
                    -- back at stake. The guardian pays through grantSideSpoils -- the SAME call an
                    -- ordinary road win takes -- so its gold, loot and salvage arrive by one route and
                    -- the skim below never doubles it.
                    if game.descent then
                        grantSideSpoils(spoils)

                        -- BACK ONTO THE BOARD, and it has to be done by hand here for the same reason
                        -- the won-road-fight branch below does it: the battle state is still current,
                        -- frozen on its last frame, and returning to the map skips game.enter. Every
                        -- exit from this branch except the two that leave the mode entirely now lands
                        -- the player on the floor -- an errand paid, or a stair opened with a boon
                        -- sitting over it -- so the restore is here, above the fork, rather than
                        -- repeated down each arm and forgotten on one.
                        require("models.sound").music("music.overworld")
                        game.endFight() -- the fight is over; the map has input again (it never stopped being the state)
                        game:refreshMuster() -- the fight was paid for in health and potions; re-rate

                        -- THE QUARRY, ON A HUNT (models/hunt.lua): brought down, or fled.
                        if game.isHunt() then return game:huntObjectiveEnded(cell, spoils) end

                        -- THE WARD BROKEN. A warded circle bars its stair with a BODY (models/descent.lua's
                        -- GATES), standing at its own dead end -- and all that beating her does is unbar
                        -- it. She is not the floor's end, so she must not come through the landing: that
                        -- credited the circle, dealt the general's own piece and turned the lieutenant's
                        -- tile into a second stair down, which let a company walk past Luxuria entirely
                        -- and climb back up onto a stair they had never come down by.
                        --
                        -- The cell keeps its encounter and stays cleared, because that pair IS the gate's
                        -- reading (game:stairGate's `wardDown`). What she was carrying was already paid by
                        -- grantSideSpoils above, and a ward owes nothing else (Descent.objectiveReward).
                        if objSpec and objSpec.wardFor then
                            game:pushToast((objSpec.name or "The ward") ..
                                " is beaten -- the way down is unbarred")
                            saveRun()
                            return
                        end

                        -- A LEAD-IN WON (models/hoard.lua): write what it changed about the general's
                        -- fight onto the save, and say it. Like a ward it is not the floor's end, so it
                        -- never reaches the landing, and its gold was paid by grantSideSpoils above.
                        -- The Burglary can be walked again on a later trip until the treasury is empty
                        -- or the passage sealed, so its cell is left armed while it is still open; the
                        -- Shrine stays cleared for good (an objective cell is never re-armed).
                        if objSpec and objSpec.leadIn then
                            local Hoard = require("models.hoard")
                            local fought = game.battle and game.battle.combat
                            local line = Hoard.recordLeadIn(objSpec.leadIn, game.player, fought)
                            if line then game:pushToast(line) end
                            if cell and Hoard.leadInOpen(objSpec.leadIn, game.player) then cell.cleared = nil end
                            saveRun()
                            return
                        end

                        -- AN ERRAND FINISHED. A floor carries the stair AND whatever a house asked for
                        -- down here, each on its own end (models/descent.lua's floorObjectives), so the
                        -- objective just cleared is only the stair if it says so. An errand's spec is
                        -- stamped with the quest it belongs to; clearing it writes the shelf's own
                        -- ledger, which is what opens the next rung of that house's stock
                        -- (models/errand.lua, then Quest.sponsorProgress -> Vendor.stock).
                        --
                        -- Returns rather than falling through to the landing: a floor is not finished
                        -- because a piece of side work on it is, and the stair is still standing.
                        local errandId = objSpec and objSpec.questId
                        if errandId and Errand.complete(game.player, errandId) then
                            local def = require("models.quest").defs[errandId]
                            -- Paid here rather than through Quest.complete, which is the campaign's
                            -- payout seam and knows about days, standing and a board this mode does not
                            -- have. What an errand owes is its purse and its goods.
                            if def then
                                -- THE PURSE IS PAID ONCE, TO A COMPANY THAT DID NOT HAVE TO COME BACK.
                                -- Losing this fight spends the first-clear bonus for good
                                -- (models/errand.lua's Errand.fail); everything else an errand owes --
                                -- the goods, the rung, the discipline behind it, the outro -- lands on
                                -- whichever attempt finishes the work. Same condition the victory
                                -- screen's card is drawn from (Descent.objectiveReward), asked through
                                -- the same function so the two cannot drift.
                                if (def.rewardGold or 0) > 0
                                    and not Errand.failedOnce(game.player, errandId) then
                                    Player.addGold(game.player, def.rewardGold)
                                end
                                for _, itemId in ipairs(def.rewardItems or {}) do
                                    Player.grantItem(game.player, itemId)
                                end
                                -- WHO IT WAS FOR, and no longer WHAT IT PAID. The purse and the goods
                                -- above were announced by this toast and by nothing else, so a house's
                                -- work paid out in the corner of the map while the victory screen next to
                                -- it showed one ingot of salvage. Both are cards on that screen now
                                -- (game:previewObjectiveReward); this keeps the half a toast is good at,
                                -- which is naming the house whose ledger just moved.
                                game:pushToast("Done for " ..
                                    ((Vendor.get(def.sponsor) or {}).name or "the house"))
                                -- AND THE COMPANION, which is the whole reason the ask was walked to and
                                -- was missing entirely. `rewardCharacter` is the field that recruits
                                -- (models/errand.lua's Errand.companionOf reads it to decide who a house
                                -- even posts), and the only code that ever granted it was
                                -- Quest.complete -- the CAMPAIGN's payout seam, which this mode
                                -- deliberately does not call. So a company could meet a body at a dead
                                -- end, agree to her ask, walk the floor, win the fight, take the purse
                                -- and the goods, and climb out without her: the mode's one non-gear
                                -- reward paid nothing, silently, on every one of the six.
                                --
                                -- Before the outro rather than after, because the outro IS her first
                                -- words as a member: Player.recruit queues the join banner and
                                -- Conversation.play drains whatever is queued onto the scene it plays
                                -- (models/conversation.lua), so recruiting here lands "[X has joined your
                                -- Party]" on the end of the scene she speaks. Recruiting after would
                                -- leave the banner queued for whatever spoke next, which on this path is
                                -- the next floor's opening.
                                if def.rewardCharacter then
                                    Player.recruit(game.player, def.rewardCharacter)
                                end
                                if def.outro then require("models.conversation").play(def.outro) end
                            end
                            Player.save()
                            saveRun()
                            return
                        end

                        -- THE BOTTOM, AND THE ONLY WIN THE MODE HAS. Clearing the last floor's
                        -- objective is not another landing -- there is nothing below it to be asked
                        -- about, and since the landing stopped offering an exit this is the one place a
                        -- descent can end on the player's terms. Every other ending is a wipe or a
                        -- walking away.
                        if game.quest and game.quest.endsDescent then
                            -- THE DEMON LORD IS DOWN, AND THE SAVE REMEMBERS IT.
                            --
                            -- WHAT IT OPENS is the shuffle: every descent after this one deals its own
                            -- order of the seven circles instead of walking the authored one
                            -- (models/descent.lua's Descent.sinOrder). Written BEFORE clearRun, so the
                            -- next run opened off this player is already the shuffled kind.
                            -- THE CROWN'S BESTIARY, SLICE D (2026-10-09): ...and the Crown pays its own piece, the
                            -- relic first (Descent.crownDropFor). Into the bag, which the unpack below empties onto
                            -- the shelf, so New Game+ carries it.
                            local crownDrop = game.player and Descent.crownDropFor(game.player)
                            if crownDrop then
                                Player.stow(game.player, Item.instantiate(crownDrop))
                                Player.markNew(game.player, Player.NEW_STASH, crownDrop)
                            end
                            -- end THE CROWN'S BESTIARY, SLICE D
                            -- (counted trips) The Crown down is a trip home (Gate.homecoming).
                            require("models.gate").homecoming(game.player, game.descent, false)
                            Player.finishCampaign(game.player)
                            clearRun()
                            if game.player then Player.unpack(game.player) end
                            if game.player then Descent.closeRunFights(game.player, game.descent or game.player.descentRun); Relic.endTrip(game.descent or game.player.descentRun, game.player); game.player.descentRun = nil end
                            Player.save()

                            -- AND THIS IS THE END OF THE GAME, not the end of a mode.
                            --
                            -- It used to fall through to the descent's own terminal and land at the hub,
                            -- on the reasoning that the credits belonged to the board's finale
                            -- (`endsCampaign`, data/quests/quest_the_gate_below.lua) and this stair had
                            -- nothing to do with it. The board is retired and that quest is deleted, so
                            -- that reasoning outlived both of its terms: the note saying the descent "is
                            -- a separate mode now" sat forty lines from states/gate.lua saying there is
                            -- ONE company and ONE save and the descent IS the game.
                            --
                            -- So the Crown rolls the credits, and the roll carries the game-icons.net
                            -- attribution that CC BY 3.0 requires -- which was reachable only through a
                            -- quest nobody could post, and is now reachable by finishing the game.
                            --
                            -- New Game+ is offered because the run is, by definition, over.
                            -- Player.finishCampaign above banks the win itself: watching the roll and
                            -- going back to the menu still beat the game, and `ngPlus` counts only the
                            -- separate act of choosing to play it again.
                            State.switch(require("states.credits"), { newGamePlus = true })
                            return
                        end
                        game:openLanding(cell)
                        return
                    end
                    -- ...AND WHAT THE GENERAL WAS STANDING ON. An end's purse is the campaign's actual
                    -- income (models/spoils.lua's END_PURSE), so the richest stop in a run pays into the
                    -- purse that matters. It arrived as objects to be carried out and sold for as long
                    -- as there was something to carry them in; it is coin now, and lands here.
                    if game.player and spoils and (spoils.gold or 0) > 0 then
                        Player.addGold(game.player, spoils.gold)
                    end
                    -- The objective fight's OWN salvage (models/spoils.lua) is paid through the quest
                    -- rather than granted here, so it inherits Quest.complete's double-payout guard and
                    -- is named in the reward table with the rest of the materials instead of arriving
                    -- as a silent number. The battle summary only DISPLAYED it a moment ago; this is
                    -- the grant. The run's CACHE haul is no longer folded in: that belongs to the day
                    -- rather than to this piece of work, and it banks at the exit (game:bankHaul) --
                    -- otherwise the first of three objectives would bank it and the second would bank
                    -- whatever had been picked up since, under a different quest's name.
                    local salvage = {}
                    for id, n in pairs(spoils and spoils.materials or {}) do salvage[id] = n end

                    -- THE PAYOUT SEAM, once per piece of work: gold, the relic, the companion, and the
                    -- sponsor's standing, which is what opens their shelf.
                    local doneQuest
                    game.reward, doneQuest = game:payObjective(cell, salvage)
                    -- The sting that marks a piece of work actually ending.
                    require("models.sound").play("quest.complete")

                    -- IS THE DAY OVER? Only if the ground has nothing left on it. A trip carries every
                    -- quest that could be run here (models/quest.lua's Quest.trip), so clearing one
                    -- leaves the others standing and the run goes back to the map -- after the outro,
                    -- which still plays over the frozen final frame where it always did.
                    --
                    -- The campaign's ending is the exception and takes itself home regardless: there is
                    -- no map to walk back onto once the credits have rolled.
                    local staying = not game:tripCleared()
                        and not (doneQuest and doneQuest.endsCampaign)
                    if not staying then
                        -- THIS IS THE EXTRACTION. Everything the run found has been in the stash all
                        -- along -- live, equippable, spendable -- but provisional: the entry snapshot
                        -- on the run could put it all back. Dropping the run here drops that snapshot
                        -- and the finds become permanent, the day's ore and supper with them.
                        game:bankHaul()
                        clearRun()
                    else
                        saveRun() -- the box is ticked; a resume must come back with it ticked
                    end
                    -- An outro scene plays over the (frozen) final battle frame, then the reward panel
                    -- opens over the board, and only then does the run go anywhere. No outro -> the
                    -- panel comes straight up.
                    --
                    -- A quest may also hand off to a short follow-up overworld leg BEFORE the hub -- the
                    -- debut walks the party off the sand, where Saber catches them and asks in
                    -- (arena_debut's inline `followUp`). It runs as a scripted traversal (launched with
                    -- its own onComplete back to the hub), so it never lands on the board and pays out
                    -- nothing itself. When there is a followUp the outro DEFERS its join banner: the
                    -- recruit belongs to the meeting the leg ends on, not to the arena scene before it.
                    --
                    -- A quest may also name an `epilogue`: a SECOND scene played straight after the
                    -- outro, before anything else. The seam exists because one beat can need two
                    -- scenes with a hard cut between them and no leg in between -- the padded card
                    -- (data/quests/colosseum/quest_colosseum_slot_02.lua) ends with the party dead on
                    -- the sand, and the next thing they see is a ceiling they do not know. That is a
                    -- change of place and cast, not a change of subject, so it cannot be more lines
                    -- on the end of the outro. Like a followUp it DEFERS the join banner: whoever was
                    -- recruited belongs to the scene the author put them in, which is the second one.
                    -- ALL THREE ARE READ OFF THE QUEST THAT WAS JUST CLEARED, not off the run: a day on
                    -- one ground can carry three quests and only one of them has been finished here.
                    local followUp = doneQuest and doneQuest.followUp
                    local epilogue = doneQuest and doneQuest.epilogue
                    -- WHERE THE REPORT GOES ONCE THE SCENES HAVE PLAYED. Split out from goNext so the
                    -- reward panel can sit between the two.
                    local function route()
                        -- The campaign's last quest does not go home. `endsCampaign` is carried on the
                        -- quest (data/quests/quest_the_gate_below.lua) rather than a quest id compared here,
                        -- so this state never learns which file is the ending and a second one costs
                        -- no engine edit. New Game+ is offered because the run is, by definition, over.
                        if doneQuest and doneQuest.endsCampaign then
                            -- Banked HERE, not on the credits screen, because finishing the campaign
                            -- and choosing to play it again are different acts and only the first one
                            -- is what the post-game is owed to. `ngPlus` records the second and is
                            -- incremented from the credits' New Game+ button; a player who watches the
                            -- roll and goes back to the menu has still beaten the game, and the Descent
                            -- has to open for them. See Player.finishCampaign.
                            Player.finishCampaign(game.player)
                            State.switch(require("states.credits"), { newGamePlus = true })
                        elseif followUp then
                            -- A follow-up leg is its own traversal and ends at the city, so taking one
                            -- ENDS THE DAY even if the ground still had work on it. Only the debut uses
                            -- it, and the debut is alone on its ground; a quest that ever shares a
                            -- ground with others and wants a follow-up would be giving up the rest of
                            -- the day to have it, which is at least a decision the author can see.
                            State.switch(require("states.game"), followUp, nil, game.player,
                                function() State.switch(require("states.hub")) end)
                        elseif staying then
                            -- BACK TO THE GROUND. The day is not over -- the other ends are still out
                            -- there -- so this returns to the map exactly as a won road fight does:
                            -- re-rate the company against what is left, restore the overworld bed the
                            -- battle swapped out, and resume without re-running enter (which would roll
                            -- a fresh board and lose the run).
                            game:refreshMuster()
                            require("models.sound").music("music.overworld")
                            game.endFight() -- the fight is over; the map has input again (it never stopped being the state)
                        else
                            State.switch(require("states.hub"))
                        end
                    end

                    -- THE REPORT IS GIVEN WHERE THE WORK WAS DONE. It used to be handed to the hub
                    -- (`pendingSummary`), which opened the Company Advancement overlay on the way in --
                    -- right while a day was one piece of work and the walk home was the next thing that
                    -- happened. A day can clear three now, and three reports queued behind a walk home
                    -- would arrive as a stack of panels about fights the player finished an hour ago.
                    -- So it opens here, over the frozen board, as part of the victory: the fight, its
                    -- outro, then what it paid.
                    --
                    -- The `meet` objective keeps the old route deliberately -- it has no victory screen
                    -- to be part of, being a scene walked into rather than a fight won.
                    local function goNext()
                        if not (game.player and game.reward) then route() return end
                        -- The map has to be back on screen for the panel to sit over: the battle state
                        -- is still current at this point, frozen on its last frame.
                        require("models.sound").music("music.overworld")
                        game.endFight() -- the fight is over; the map has input again (it never stopped being the state)
                        game.activePanel = require("ui.panels.advancement").new({
                            reward = game.reward,
                            onClose = function()
                                game.activePanel = nil
                                route()
                            end,
                        })
                    end

                    -- The scene chain: outro, then epilogue, then goNext. Either may be absent. The
                    -- outro belongs to the QUEST that was cleared, not to the day.
                    local function playEpilogue()
                        if epilogue then
                            require("models.conversation").play(epilogue, goNext)
                        else
                            goNext()
                        end
                    end
                    if doneQuest and doneQuest.outro then
                        require("models.conversation").play(doneQuest.outro, playEpilogue, nil,
                            (followUp or epilogue) and { deferJoins = true } or nil)
                    else
                        playEpilogue()
                    end
                else
                    -- A combat/elite win: grant the spoils the battle summary just revealed, then
                    -- resume THIS overworld. See grantSideSpoils -- the walk-off path pays through the
                    -- very same call, so a fight is worth the same whether it was played or skipped.
                    grantSideSpoils(spoils)
                    -- ...and if it was the meter that dealt this one, the tile is ground again. BELOW the
                    -- grant, which hands the cell to every encounterCleared hook there is: taking the
                    -- fight off it first would hand them a bare tile to reason about.
                    retireRolledFight()
                    -- The fight cost the company health, mana and potions, so what it is worth against
                    -- the NEXT marker has moved. Re-rate before the map comes back.
                    game:refreshMuster()
                    -- Resuming the map does NOT re-run game.enter, so the overworld bed the battle
                    -- swapped out for its victory sting has to be restored here by hand (idempotent).
                    require("models.sound").music("music.overworld")
                    game.endFight() -- the fight is over; the map has input again (it never stopped being the state)
                    -- (the bench) A Stray Delver saved alive asks to join (game:offerDelver).
                    game:offerDelver(spoils)
                end
            end,
            -- "Try Again": restore the party from the pre-fight snapshot, then hand the player back to
            -- the OVERWORLD one tile shy of the fight -- not straight into a rematch -- so they can open
            -- the Loadout and re-equip before re-engaging. Restore the party in place (so game.player
            -- and Player.active -- the same table -- both carry the fresh roster/party/inventory) and
            -- refill resources; the cell was never marked `cleared`, so stepping back onto it re-triggers
            -- this same fight. State.current (not State.switch) resumes the existing overworld map without
            -- re-running enter -- the same seam onWin uses to return from a won combat.
            onRetry = retrySnapshot and function()
                local fresh = Save.restore(retrySnapshot)
                if fresh then
                    for k, v in pairs(fresh) do game.player[k] = v end
                end
                Player.restore(game.player) -- a retry is a fresh attempt: the party opens whole
                -- Drop the defeat grey (and any low-HP vignette the loss froze on screen) before the map
                -- comes back. Resuming through State.current skips game.enter, so nothing else clears it
                -- and the overworld would sit desaturated until the next state switch (ui/screen_fx.lua).
                ScreenFx.reset()
                game.activePanel = nil
                game.map:retreatFromEncounter()
                -- Same seam as the won-combat resume above: restore the overworld bed the defeat
                -- swapped out, since stepping back onto the map here skips game.enter.
                require("models.sound").music("music.overworld")
                game.endFight() -- the fight is over; the map has input again (it never stopped being the state)
            end or nil,
            -- "Return to City": give the fight up and fail the quest. Offered only once there is a hub to
            -- return to -- the prologue's flight leg (game.tutorial) has none yet, so there the panel
            -- shows Try Again alone.
            onLoss = (not game.tutorial) and function()
                -- THE STAIR IS GIVEN BACK BEFORE ANYTHING ELSE HAPPENS, and it has to be here rather
                -- than only on the winning side. The breach turns the way-up tile into a fight for the
                -- length of that fight (see the ascent branch); a rout puts the company back on this
                -- board, and a tile left as a spent breach would be a floor with no way out.
                --
                -- The tally is untouched by this. It is still full, so walking back onto the tile asks
                -- the same question again, which is correct: what changed is not the rift, it is that
                -- the company lost. The way down is the way out of it.
                if cell.encounter and cell.encounter.breach then
                    cell.encounter = cell.wasAscent or cell.encounter
                    cell.wasAscent = nil
                    cell.cleared = false
                end

                -- A COMPANY THAT IS STILL STANDING WALKS BACK ONTO THE FLOOR. It did not die; it lost.
                --
                -- FOUR THINGS END A FIGHT THE PARTY IS STILL ON ITS FEET FOR -- an escort whose charge was
                -- killed, a defend whose charge was, a control run out on the clock, and Fall Back -- and
                -- every one of them used to be answered with the WIPE below: pack dropped on the floor,
                -- the run's coin and ore gone, the company woken in town. That is charging a rout what
                -- a destruction costs, and Descent.climbOut's note says exactly why it must not happen --
                -- a wipe already takes the haul, the purse and an injury on every head, and charging the
                -- failure twice is the thing this design is built not to do.
                --
                -- WHAT A ROUT COSTS INSTEAD IS THE STATE THEY ARE IN, and that is the whole of it. There
                -- is no rollback here and no Player.restore: whoever walked off that board at four health
                -- is standing on the map at four health, the potions they drank are drunk, and
                -- Combat.spentParty has already written an injury for everybody the fight emptied
                -- (states/battle.lua's lose). The second attempt is made by the company the first one left
                -- behind, which is a real price and the only one that needs no bookkeeping to collect.
                --
                -- THE END IS NOT SPENT. `cell.cleared` is deliberately untouched, so the marker is still
                -- standing and walking back onto it starts the same fight. Moving the posting was tried on
                -- paper and thrown out: a reseat has to stay inside the circle the work was met in (the
                -- rung it opens is balanced for that circle), which means seating onto floors already in
                -- the map book, which means a second placement rule -- all of it to relocate a fight the
                -- player can simply walk back to. What a house's work loses is its FIRST-CLEAR BONUS
                -- instead (models/errand.lua's Errand.fail): the purse is paid once, to a company that did
                -- not have to come back. The goods, the shelf rung, the discipline and the outro all still
                -- land on whichever attempt finishes it.
                --
                -- CAMPAIGN GROUND IS UNCHANGED and falls through to wipeRun below. There are no errands up
                -- there, a quest is a day rather than a floor, and a lost day is the shape that mode has
                -- always had.
                if game.descent and require("states.battle").routed then
                    local errandId = objSpec and objSpec.questId
                    -- Errand.fail answers true on the FIRST failure only, which is exactly when there is
                    -- news: a bonus spent is spent once. Said here, beside the injury toasts, because it
                    -- has to be told at the moment it is lost -- a purse that quietly fails to arrive an
                    -- hour later reads as a bug rather than as a price. The work itself is untouched and
                    -- the line says so, so the player is not sent looking for a marker that has moved.
                    if errandId and Errand.fail(game.player, errandId) then
                        local def = Quest.defs[errandId]
                        game:pushToast(((def and def.name) or "The work") ..
                            " still stands - the first-clear bonus is spent")
                    end
                    -- Before the return, and the ordering is the same one the wipe branch keeps: the
                    -- ledger moves while the battle's list of who fell is still the last one written.
                    game:inflictInjuries()
                    -- A HUNT LEARNS FROM A ROUT TOO: what the quarry showed is written down.
                    if game.isHunt() and kind == "objective" then game:huntRecord("loss") end
                    -- ...and whoever was DOWN stands up at a quarter of what the injury left them
                    -- (Combat.standRouted), rather than walking into the next fight at nothing.
                    Combat.standRouted(require("states.battle").fallen)
                    -- The tutorial's Try Again path with the rewind deleted -- drop the defeat grey and
                    -- the low-HP vignette the loss froze on screen, step the token back onto the tile it
                    -- came from, and resume THIS overworld through State.current so game.enter does not
                    -- re-run and roll the board out from under the party.
                    ScreenFx.reset()
                    game.activePanel = nil
                    if game.map and game.map.retreatFromEncounter then
                        game.map:retreatFromEncounter()
                    end
                    -- A SMOKE leaves by this same door (states/battle.lua's battle.smokeOut), with no
                    -- defeat panel in between -- so without a line here the map simply came back, and
                    -- the battle log was the only record that anything had happened. Said once the map
                    -- is shown again, where it is read.
                    -- The same two-part test the battle reads before it calls smokeOut (resolveAdvance).
                    if (require("states.battle").combat or {}).slippedAway
                            and require("states.battle").combat.smoke == true then
                        game:pushToast("The company slipped away.")
                    end
                    require("models.sound").music("music.overworld")
                    game:refreshMuster() -- the fight was paid for in health and potions; re-rate
                    -- BOTH saves, because a rout moves both halves: the board (a token stepped back off
                    -- the marker) and the profile (injuries, and a bonus that is now spent). This is the
                    -- exit that would have been missing them -- of the ways out of a fight, the losing one
                    -- is where the bookkeeping goes unwritten.
                    saveRun()
                    Player.save()
                    game.endFight() -- the fight is over; the map has input again (it never stopped being the state)
                    return
                end

                -- A DESCENT WIPE ENDS THE RUN (2026-10-24). What it costs, in the order this branch
                -- charges it:
                --
                --   1. A FALL IS A FALL. Every body the fight knocked down is injured, through the same
                --      seam a rout uses (game:inflictInjuries reads states/battle.lua's `fallen`, which a
                --      wipe fills with the whole company).
                --   2. THE HAUL IS LOST. The trip's finds (Player.takeAtRisk -- nothing the company
                --      walked in with) are gone: the rift resets every run, so there is no floor for them
                --      to wait on (Descent.wipe).
                --   3. THE HIRES WHO FELL ARE DEAD. Every hired stranger in the expedition leaves the
                --      roster for good; the company's gear on them goes back to the stash (Descent.wipe).
                --      The named cast comes home injured.
                --
                --   4. THE GOLD FOUND THIS RUN IS LOST with the haul -- the purse above what it walked
                --      in with (Descent.wipe).
                --
                -- What it does NOT take: the kit they marched down with, the gold they walked in with,
                -- and the levels.
                if game.descent then
                    -- A LOST HUNT KEEPS WHAT IT FOUND (models/hunt.lua, QuestRun.lose): none of the rift's
                    -- wipe below -- no bag emptied, no hire lost, no trip counted.
                    if game.isHunt() then return game:huntLost(kind) end
                    local floor = Descent.depth(game.descent)
                    -- The tally's two marks. Inert while it is parked (Descent.COUNT_PARKED); left
                    -- standing because a park you cannot lift from one flag is a deletion.
                    Descent.countBy(game.player, Descent.COUNT_WIPE)

                    -- What came out is discovered, as on the stair (Player.recordFound), so the stair is
                    -- not the only way to grow a shelf.
                    Player.recordFound(game.player)

                    -- (1) A FALL IS A FALL. Before endFight, while the battle's list of who fell is still
                    -- the last one written -- the same ordering the rout keeps above.
                    game:inflictInjuries()

                    -- The fight is over -- lost, but over. Every way out of a battle says so, or walking
                    -- back down the stair would drop the company into the arena they were routed in.
                    game.endFight()

                    -- (2, 3) The haul, and the hires. Read off the run before it is let go.
                    local wiped = Descent.wipe(game.player, game.descent)
                    game.player.pendingDead, game.player.pendingGoldLost = wiped.dead, wiped.gold

                    -- The bag is gone with the haul (Descent.wipe), forging stock included; what is left
                    -- is bound pieces, which a wipe never takes, and that comes home.
                    Player.unpack(game.player)

                    -- (counted trips, 2026-10-23) A WIPE ALWAYS COUNTS AS A TRIP (Gate.homecoming).
                    require("models.gate").homecoming(game.player, game.descent, true)

                    -- THE RUN CLOSES ON A WIPE, as on the climb-out; the next descent starts at floor one.
                    Descent.closeRunFights(game.player, game.descent) -- the next run skips what this one met
                    Relic.endTrip(game.descent, game.player) -- relics stay below (models/relic.lua)
                    game.player.descentRun = nil
                    game.descent = nil

                    -- WHERE A ROUTED COMPANY WAKES: THE CITY, the same place the stair puts them. The
                    -- city says the rout once (`pendingRout` and `pendingDead`, read by states/hub.lua's
                    -- enter). In-memory, not saved: written and read with only a state switch between.
                    game.player.pendingRout = floor

                    Player.save()
                    Player.active = game.player
                    State.switch(require("states.hub"))
                    return
                end
                -- NO INJURIES ON A WIPE. An injury lasts the expedition and the surface ends it for free
                -- (models/injury.lua), and this route wakes the company in the city -- so inflicting
                -- them here only ever wrote a state that the very next screen cleared.
                --
                -- AND THE RUN IS SIMPLY DROPPED (wipeRun). Losing costs nothing material anywhere in
                -- the game now; where a count exists it costs marks, and this route has none.
                wipeRun()
                if game.player then Player.save() end
                State.switch(require("states.hub"))
            end or nil,
        })
        end -- startBattle

        -- WALKING THE FIGHT OFF. The company has outgrown this one (Muster.WALK_OVER), so it is
        -- resolved against the combat model with nobody watching and the player is handed the same
        -- victory panel the board would have shown them.
        --
        -- The fight is REAL. It is built from the same spec (EncounterBattle.build), the company is
        -- stood where Auto-Fill would have stood them, the opening abilities and relics still fire,
        -- and every turn is planned by the same AI that drives an enemy. What it spends, it spends off
        -- the roster by reference -- health, mana, potions, a purse, a theft -- because those are the
        -- ordinary code paths and there is no second set. That spending is the whole cost of the
        -- convenience, and it is why this is worth doing at all rather than just handing over gold.
        --
        -- The WIN, however, is not in doubt: the gate is set high enough that the outcome is a
        -- formality, so a simulation that somehow went badly is still finished as a victory rather
        -- than costing a run the player was never shown. Combat.reviveFallenParty carries anyone who
        -- fell out at a sliver of health -- exactly what a won battle does -- so a bad roll reads as a
        -- mauling, which is an honest price, instead of as a defeat.
        local function autoResolve()
            local built = EncounterBattle.build({
                encounter = cell.encounter,
                biome = mp.biome,
                quest = game.quest,
                depth = game.depth,
                -- Who is still standing when the last door opens; read only by the finale's
                -- composition and nil-safe everywhere else. Threaded onto the walk-off path as well as
                -- the played one, or the two would build different fights from the same tile.
                generalsStanding = Descent.generalsStanding(game.player),
                floorLevel = game.quest and game.quest.floorLevel or nil,
                -- Threaded here as well as onto the played path, for the reason `generalsStanding`
                -- above is: the walk-off must settle the fight that was standing on the tile.
                enemyLevel = game.quest and game.quest.dangerLevel,
                spawnFloor = game.quest and game.quest.spawnFloor, -- a hunt: the enemy follows the company
                party = game.player and game.player.roster or {},
            })
            local combat = built.combat
            -- The carried list by reference, so a theft mid-fight survives it, exactly as in battle.
            combat.stash = game.player and Player.carryList(game.player)

            -- Stand the line where pressing Auto-Fill and Begin would have stood it, then let the
            -- companion abilities and relics spend their openings on it (the same resolveOpening the
            -- battle state calls at commit) before the bell.
            -- Same order commitDeploy uses, and the order matters: place the line, resolve the opening
            -- against it, stamp the relic traits BEFORE the bell (Combat.openBattle's Trait.setup
            -- attaches them and only then fires the openers), ring the bell, then lay the boons on.
            local deployed, front = EncounterBattle.autoDeploy(combat, built.arena,
                Muster.fielded(game.player))
            local opening = resolveOpening(deployed, front)
            if game.player then Player.noteDeployed(game.player, deployed) end

            local traits = opening.relicTraits
            for _, unit in ipairs(combat.units) do
                if unit.side == "party" then unit.relicTraits = traits and traits[unit.char] or nil end
            end
            -- A benched member has to arrive already wearing their party-scope relic when they rotate
            -- in, exactly as commitDeploy seats them.
            for _, entry in ipairs(combat.bench or {}) do
                entry.relicTraits = traits and traits[entry.char] or nil
            end

            Combat.openBattle(combat)

            -- Opening boons a relic or companion ability queued (a barrier, Haste, an empower),
            -- matched to their unit by char identity -- the same instance resolveOpening queued them
            -- for. Applied after the bell, once traits are on and the units are built.
            local Status = require("models.status")
            for _, boon in ipairs(opening.openingBoons or {}) do
                if boon.side then
                    -- A whole side's boon, from a floor stop (Descent.queueOpening); see battle.lua.
                    Combat.dressSide(combat, boon.side, boon.id, boon.opts)
                else
                    for _, unit in ipairs(combat.units) do
                        if unit.side == "party" and unit.char == boon.char and unit.alive then
                            Status.apply(combat, unit, boon.id, boon.opts)
                            break
                        end
                    end
                end
            end

            local result = Autobattle.run(combat)
            -- Carried out and unhooked, the same two calls a won battle makes (states/battle.lua's
            -- win + releaseParty). Done on ANY result: see the note above on why the win is a
            -- formality.
            --
            -- A result that was not a win is the one signal that WALK_OVER is set too low, and it is
            -- addressed to whoever tunes it rather than to the player -- who is about to be handed a
            -- victory either way and would only be alarmed by it. So it goes to the console in a
            -- development build and nowhere at all in a release one.
            if result ~= "win" and Debug.enabled then
                print(("[autoresolve] %s resolved as %s -- the walk-off gate may be too low")
                    :format(tostring(cell.encounter.id), tostring(result)))
            end
            Combat.reviveFallenParty(combat)
            for _, unit in ipairs(combat.units) do
                if unit.side == "party" then Combat.releaseClaims(unit.char) end
            end

            local spoils = EncounterBattle.spoils({
                encounter = cell.encounter,
                enemyUnits = built.enemyUnits,
                depth = game.depth,
                -- The same depth the played fight is paid by, or a walked-off stop would be worth a
                -- different amount from the one the player could have stood in.
                floorLevel = game.quest and game.quest.floorLevel or nil,
                houseMaterial = game.houseMaterial,
                combat = combat,
                -- ...and the same ledger the fought path passes, so a walked-off stop draws from the
                -- same half of a body's list (docs/drops.md).
                player = game.player,
                -- ...and the same floor drought, or walking a stop off would neither be lifted by a dry
                -- floor nor count toward one.
                run = game.player and game.player.descentRun or nil,
            })

            cell.cleared = true
            -- (counted trips) A walked-off fight is a won fight (Gate.homecoming).
            if game.descent then require("models.gate").markWon(game.descent) end
            require("models.sound").play("battle.win")
            -- The same victory panel the board shows, opened over the OVERWORLD instead -- it is a
            -- panel and not a state, and this file already hosts panels. Continue pays out through the
            -- one grant seam, so a walked-off fight and a fought one bank identically. No log to
            -- review: there was no battle to watch.
            game.activePanel = BattleSummary.new({
                result = "win",
                spoils = spoils,
                technique = combat.techniqueByActor,
                encounter = cell.encounter,
                actions = { { label = "Continue", onSelect = function()
                    game.activePanel = nil
                    grantSideSpoils(spoils)
                    -- ...and a wanderer walked off leaves no more of a mark than one fought does.
                    retireRolledFight()
                    -- A walked-off fight injuries exactly as a played one does, and is TOLD exactly as
                    -- one is -- the toast naming who, and the coach bubble the first time it happens
                    -- at all. Through the same seam with the fallen handed in, rather than a bare
                    -- Injury.inflict: this combat object is the only record of who went down, since no
                    -- battle state was ever entered here and states/battle.lua's field would hold
                    -- whatever the last watched fight left in it.
                    game:inflictInjuries(Combat.fallenParty(combat))
                    game:refreshMuster() -- the fight was paid for in health and potions; re-rate
                    saveRun()
                end } },
            })
        end

        -- Stepping onto a fight enters it immediately -- no confirm -- UNLESS the company has plainly
        -- outgrown it, which is the one case where the fight is not a decision any more and playing it
        -- out is just clicking. Then, and only then, the choice is offered. You still skip an ordinary
        -- fight by routing AROUND it: combats never sit on the objective spine
        -- (models/overworld.lua), and the marker already lets you judge one before you commit the
        -- step -- a marker gone calm IS this offer, seen from across the board. The boss takes
        -- Ren's dose pour first, and is never walked off.
        if kind == "objective" then
            fireAbility("objectiveReached", { cell = cell })
            fireRelics("objectiveReached", { cell = cell })
        end
        -- Met, however it is settled -- fought, walked off or fled -- so the next run deals another.
        if game.descent then Descent.noteMet(game.descent, cell.encounter) end
        if EncounterBattle.cellEligible(cell) and Muster.canWalkOver(game:musterMargin(cell)) then
            game.activePanel = Choice.new({
                title = cell.encounter.name or "A Fight Beneath You",
                prompt = "Your company outmatches what is waiting here.",
                options = {
                    { label = "Auto-resolve", desc = "Settle it without drawing the board. It still costs you.",
                      accent = { 0.42, 0.80, 0.62 },
                      cb = function() game.activePanel = nil; autoResolve() end },
                    { label = "Fight", desc = "Take the field anyway.",
                      accent = { 0.88, 0.45, 0.33 },
                      cb = function() game.activePanel = nil; startBattle() end },
                },
                -- No backing out: the token is standing on the fight. Closing the panel would leave a
                -- live encounter underfoot with no way back into it.
                onClose = nil,
            })
            return
        end
        startBattle()
        return
    end

    -- A narrative "Choose..." stop: no modal of its own. The branching dialogue overlay (ui/dialogue
    -- .lua) IS the encounter, and a choice's `effect` grants loot / sets a story flag on commit
    -- (models/story_effect.lua, wired in Conversation.play). Cleared before it plays so stepping back
    -- onto the tile can't replay it.
    if kind == "event" then
        cell.cleared = true
        if cell.encounter.conversation then
            -- Persist once the scene (and any effect its choice commits) resolves, so a resume neither
            -- replays the conversation nor re-grants its spoils. saveRun is a no-op off a resumable run.
            require("models.conversation").play(cell.encounter.conversation, saveRun)
        else
            saveRun() -- an eventless stop still cleared a cell worth persisting
        end
        return
    end

    -- A treasure cache is its own modal: the chest reveal (ui/panels/loot_reveal.lua) opens showing a
    -- CLOSED chest, and its Open button plays the opening + one-at-a-time loot reveal in place -- so the
    -- "open" screen already has the chest. Loot is granted only once the player OPENS and collects it
    -- (onCollect); dismissing the closed chest (onCancel) leaves the cell uncleared to try again.
    if kind == "treasure" then
        local enc = cell.encounter
        local def = enc.id and EncounterModel.get(enc.id)

        -- WHAT IS IN IT, AND IT IS A HAUL RATHER THAN AN ITEM (Spoils.cache, Spoils.CACHE_PIECES).
        --
        -- Three authorities in order, and each answers a different board. A PLACEMENT'S own list wins
        -- outright -- the prologue's chests hand over an exact teaching kit and nothing may re-roll it.
        -- Failing that, a descent floor deals two or three pieces AT ITS OWN RANK, because a cache four
        -- tiles off the road has to be worth the detour the marker has been advertising. Failing THAT
        -- -- a campaign road, a scripted leg, anything with no depth to draw against -- the blueprint's
        -- authored floor stands, exactly as it always has.
        --
        -- PINNED ONTO THE CELL the first time anybody looks, which is the rule the sealed roll below
        -- only wishes it kept: a chest that re-rolled its contents could be walked off and back onto
        -- until the player liked what was under the lid -- and if the lid is ALIVE (models/mimic.lua)
        -- those contents are also the body's kit, so an unpinned roll would be re-rolling the FIGHT.
        -- Pinned, a chest is what everything else on a descent floor already is: a fact about the
        -- place, and it rides out with the board (Descent.keepFloor).
        --
        -- NOT SAVED HERE, deliberately. Every resolution below writes the run (collected, emptied, or
        -- handed to a fight), so the pin is on disk by the time anything has come of it; what is NOT
        -- covered is looking in a chest, cancelling, and quitting, and buying that case would mean an
        -- autosave with the token standing ON the stop -- which this function's own header refuses, and
        -- for a better reason than this one is worth.
        local loot = enc.loot or (def and def.loot) or {}
        if not enc.loot and game.quest and game.quest.floorLevel then
            enc.loot = Spoils.cache({
                floorLevel = game.quest.floorLevel,
                depth = game.depth,
                -- ...so a piece the company already holds steps aside for one it does not, the same
                -- courtesy a body's authored list gets (docs/drops.md).
                player = game.player,
            })
            -- A rank the catalogue is thin at can hand back nothing. The blueprint's floor is what
            -- stops that being an empty chest standing on the board.
            if #enc.loot > 0 then loot = enc.loot else enc.loot = nil end
        end
        -- What this cache is hiding, rolled ONCE here rather than inside the panel, because the panel is
        -- opened, dismissed and opened again on an uncollected chest -- rolling it there would let a
        -- player reopen the lid until they liked what was under it. Empty off a descent floor (the roll
        -- needs a floorLevel) and empty most of the time even on one; see Spoils.rollSealed.
        local sealed = Spoils.rollSealed({ kind = "treasure", floorLevel = game.quest and game.quest.floorLevel or nil })
        -- An empty cache is one with nothing legible AND nothing unread in it.
        if #loot == 0 and #sealed == 0 then cell.cleared = true; saveRun(); return end

        -- A FULL BAG NO LONGER REFUSES THE CHEST (2026-11-14). It used to keep the lid shut, because
        -- splitting a chest meant watching the pieces that did not fit evaporate. They do not evaporate
        -- any more: what the bag cannot take is put down on this cell (models/ground.lua, onCollect
        -- below) and the map marks it, so the chest opens like any other and the company comes back
        -- for the rest.

        -- A WIRED LID, AND WHETHER THE COMPANY CAN SEE IT (Overworld:placeTraps' second half).
        --
        -- The charm's real job. Bad road can be walked around once it is seen; a chest is a DECISION --
        -- open it anyway, or leave it standing and come back better kitted -- and a company carrying no
        -- charm is never offered that decision, because they do not know there is one.
        --
        -- SAID IN THE PANEL'S OWN DESCRIPTION rather than as a second modal in front of it. The panel
        -- already opens on a CLOSED chest with an Open button; the warning belongs on that screen,
        -- beside the button it is about, and cancelling already leaves the cell uncleared -- so
        -- "leave it for now" needs no new control at all.
        local wired = enc.trapped and Trap.defs[enc.trapped]
        local seen = wired and Trap.detectRadiusFor(game.player) > 0

        -- A LID THAT IS NOT A LID (Overworld:placeTraps' third half, models/mimic.lua).
        --
        -- IT READS OFF THE SAME CHARM, deliberately, and the rule is one rule: a company that can read
        -- a lid can read THIS lid. The charm's argument is written three paragraphs up and does not
        -- change for having grown teeth -- bad road is walked around, a lid is a DECISION, and a
        -- company carrying nothing to read it with is never offered the decision at all. What the
        -- charm buys here is the same thing it buys over a wire: the choice, never the disarm.
        --
        -- AND IT SPRINGS ON *OPEN*, not on arrival. See models/mimic.lua -- pressing the button is the
        -- decision this stop already asks, Cancel is already the way out of it, and the cell is already
        -- left uncleared for a company that would rather come back better kitted.
        local lurking = Mimic.lurks(enc)
        game.activePanel = LootReveal.new({
            encounter = enc,
            loot = loot,
            sealed = sealed,
            description = (lurking and seen)
                    and "The lid is breathing. Open it anyway, or leave it and come back for it."
                or seen
                and ("The lid is wired -- " .. (wired.name or "a trap") ..
                     ". Open it anyway, or leave it and come back for it.")
                or nil,
            -- THE HAND ON THE LID (game:springMimic, the seam every face springs through). The chest's
            -- contents ride across as `carried`, which arms the body AND is what the win hands over.
            onOpen = Mimic.springsOn(enc, "open") and function()
                return game:springMimic(cell, opts, loot)
            end or nil,
            onCollect = function()
                cell.cleared = true
                -- SPRUNG BEFORE THE HAUL LANDS, so the toast order reads the way the moment happens:
                -- the lid bites, then the chest is emptied. Fires whether or not the company saw it
                -- coming -- seeing it buys the choice, never the disarm.
                if wired then
                    local hurt = Trap.springOn(game.player, wired)
                    local n = 0
                    for _ in pairs(hurt) do n = n + 1 end
                    game:pushToast((wired.name or "A trap") .. " on the lid -- " .. n ..
                        (n == 1 and " body hurt" or " bodies hurt"))
                    require("models.sound").play("battle.hit")
                end
                local spill = {}
                for _, id in ipairs(loot) do
                    local piece = Item.instantiate(id)
                    if piece and not game:bagTakes(piece) then
                        spill[#spill + 1] = piece
                    else
                        Player.grantItem(game.player, id)
                    end
                end
                for _, find in ipairs(sealed) do
                    if carryRoom() <= 0 then
                        local husk = Identify.sealed(find.id, find.floor)
                        if husk then spill[#spill + 1] = husk end
                    else
                        Identify.grant(game.player, find.id, find.floor)
                    end
                end
                game:leaveOnGround(spill, cell)
                if game.tutorial == "flight" and not game.itemsVisible then
                    game.itemsVisible = true
                    game.coach = "loadout" -- the loot has somewhere to go now; introduce the panel
                end
                game.activePanel = nil
                -- Persist the collected loot AND the cleared chest together, so a resume can't re-open it.
                saveRun()
            end,
            onCancel = function() game.activePanel = nil end,
        })
        return
    end

    -- A Reliquary: deals a SLATE of three relics (models/relic.lua's Relic.slate) and takes exactly ONE.
    -- The two refused are the price of the one kept, which is the whole reason the stop exists: a single
    -- free relic was never a decision. The slate is rolled ONCE and pinned to the cell (like the
    -- Merchant's shelf), so LEAVE -- which leaves the cell uncleared to reconsider -- can't be walked off
    -- and back onto for a fresh roll.
    --
    -- A PLAIN RARITY ROLL, and held relics are IN it. That inversion is what makes stacking happen at all:
    -- draw something you already carry and taking it deepens what you have (Relic.magnitude), which is how
    -- a run commits to a build rather than collecting one of everything. The old code excluded held
    -- relics and then filtered the pinned slate against them a second time -- two guards against the
    -- outcome the system now wants.
    --
    -- AND THE BARE-SHELF BRANCH IS GONE WITH THEM. It paid a gold consolation when the run held
    -- everything eligible, which was reachable only because a relic could be held exactly once; a
    -- thirty-six-deep shelf that stacks has no empty state to answer.
    -- UNREACHABLE SINCE 2026-09-17, AND STILL SO after relics came back (2026-10-24): a stair beaten
    -- for the first time deals the pick of three now (game:openRelicOffer), so the Reliquary blueprint
    -- keeps `parked = true` (models/encounter.lua's `eligible`) and no cell is dealt this kind.
    if kind == "relic_cache" then
        local enc = cell.encounter
        local def = enc.id and EncounterModel.get(enc.id)
        if not enc.offer then
            enc.offer = Relic.slate({
                depth = game.depth,
                sin = game.quest and game.quest.sin, -- this circle's shelf leans toward its own
                tier = enc.tier or (def and def.tier) or nil,
            }, 3)
        end
        local offer = {}
        for _, id in ipairs(enc.offer) do
            -- The count is what the card previews against: a relic already held reads as the transition
            -- its next copy buys (+2 -> +3), never as a bare repeat of the authored base.
            offer[#offer + 1] = { id = id, info = Relic.info(id), held = Relic.count(game.relicState, id) }
        end
        game.activePanel = RelicOffer.new({
            title = enc.name or "Reliquary",
            offer = offer,
            onTake = function(entry)
                cell.cleared = true
                local _, n = Relic.grant(game.relicState, entry.id)
                local name = Relic.info(entry.id).name or entry.id
                -- A duplicate says so, because "Relic taken: Whetstone Tithe" over a card the player
                -- knows they already hold reads as the stop having done nothing.
                game:pushToast((n and n > 1)
                    and ("Relic deepened: " .. name .. "  x" .. n)
                    or ("Relic taken: " .. name))
                game.activePanel = nil
                saveRun()
            end,
            -- Persist on the way out too: the pin is what makes leaving safe instead of a free reroll.
            onLeave = function() game.activePanel = nil; saveRun() end,
        })
        game:teachRelics() -- ...and what a relic is, if nobody has said yet. See game:teachRelics.
        return
    end

    -- THE ALTAR: pay a fixed toll and take a relic you do not get to see first. The gamble verb.
    --
    -- IT USED TO SELL VICES, which is a premise the shelf no longer has -- there is one pool now and a
    -- downside is a property a relic may carry rather than a category it belongs to. What is left when
    -- the moral framing goes is the thing that was always actually good about the stop: a price, and no
    -- preview. It is cheaper than the Merchant's named stock, and that gap IS the wager.
    --
    -- Held relics stay in the pool exactly as at a Reliquary, so a gamble can deepen what you carry.
    -- Live again since 2026-10-24 (models/relic.lua): un-parked, and dealt afresh every trip.
    if kind == "shrine" then
        local title = cell.encounter.name or "The Altar"
        -- The unseen relic is rolled ONCE and pinned to the cell, so backing out and stepping on again
        -- cannot reroll the gamble. That is the whole of what makes it a wager. ...Once per TRIP: the
        -- board is kept between trips, and last trip's card was for relics nobody holds any more.
        local enc = cell.encounter
        Relic.freshForTrip(enc, Relic.tripOf(game.player))
        enc.gamble = enc.gamble or Relic.roll(Relic.pool({
            depth = game.depth,
            sin = game.quest and game.quest.sin,
        }))
        local id = enc.gamble
        local price = 20 + game.depth * 8
        local held = Relic.held(game.relicState)

        -- THE GAMBLE: pay, and take a relic you did not get to see. Cheaper than the Merchant's named
        -- stock, and that gap IS the wager.
        local function openGamble()
            if not id then game.activePanel = nil; return end
            game.activePanel = RelicReveal.new({
                title = title,
                relic = { id = id, info = Relic.info(id), held = Relic.count(game.relicState, id) },
                priceLabel = "Offering: " .. price .. " gold",
                canPay = game.player and (game.player.gold or 0) >= price,
                onTake = function()
                    if not (game.player and Player.spendGold(game.player, price)) then return end
                    cell.cleared = true
                    local _, n = Relic.grant(game.relicState, id)
                    local name = Relic.info(id).name or id
                    game:pushToast("The altar takes " .. price .. "g and gives: " .. name
                        .. ((n and n > 1) and ("  x" .. n) or ""))
                    game.activePanel = nil
                    saveRun()
                end,
                onLeave = function() game.activePanel = nil end,
            })
        end

        -- THE TRADE: give up two relics, take one of your choosing from the rung above. The run's only
        -- REMOVAL, which is what turns a relic with a downside from a permanent regret into a debt you
        -- can pay off -- and the only way to steer the pile rather than take what falls.
        --
        -- Built as three ordinary pick-one panels in sequence rather than a bespoke multi-select: give
        -- one, give another, take one. Each step is the same question the player already knows how to
        -- answer from a Reliquary, and backing out of any of them costs nothing, because NOTHING IS SPENT
        -- UNTIL THE LAST PICK -- the two given relics are only removed once a replacement is chosen. A
        -- trade abandoned halfway must not eat the relics it was halfway through taking.
        local function relicRows(exclude)
            local rows = {}
            for _, e in ipairs(Relic.held(game.relicState)) do
                if e.id ~= exclude then
                    local info = Relic.info(e.def)
                    info.id = e.id
                    rows[#rows + 1] = { id = e.id, info = info, held = e.count }
                end
            end
            return rows
        end

        local openTrade
        local function openTakeStep(giveA, giveB)
            -- One rung up from what this floor would otherwise deal. A rare traded for is the same rare a
            -- Reliquary could have dealt; what the two relics bought is the CHOICE of which.
            local up = { common = "uncommon", uncommon = "rare", rare = "rare" }
            local best = "common"
            for _, gid in ipairs({ giveA, giveB }) do
                local t = (Relic.get(gid) or {}).tier or "common"
                if t == "rare" or (t == "uncommon" and best ~= "rare") then best = t end
            end
            local slate = Relic.slate({ depth = game.depth, tier = up[best],
                sin = game.quest and game.quest.sin }, 3)
            local offer = {}
            for _, sid in ipairs(slate) do
                offer[#offer + 1] = { id = sid, info = Relic.info(sid), held = Relic.count(game.relicState, sid) }
            end
            if #offer == 0 then game.activePanel = nil; return end
            game.activePanel = RelicOffer.new({
                title = "Take one",
                offer = offer,
                onTake = function(entry)
                    cell.cleared = true
                    Relic.forget(game.relicState, giveA)
                    Relic.forget(game.relicState, giveB)
                    local _, n = Relic.grant(game.relicState, entry.id)
                    local name = Relic.info(entry.id).name or entry.id
                    game:pushToast("Traded two for " .. name .. ((n and n > 1) and ("  x" .. n) or ""))
                    game.activePanel = nil
                    saveRun()
                end,
                onLeave = function() openTrade() end, -- back out: nothing has been given up yet
            })
        end

        openTrade = function()
            local rows = relicRows(nil)
            if #rows < 2 then game.activePanel = nil; return end
            game.activePanel = RelicOffer.new({
                title = "Give up a relic",
                offer = rows,
                onTake = function(a)
                    local rest = relicRows(a.id)
                    game.activePanel = RelicOffer.new({
                        title = "And another",
                        offer = rest,
                        onTake = function(b) openTakeStep(a.id, b.id) end,
                        onLeave = function() openTrade() end,
                    })
                end,
                onLeave = function() game.activePanel = nil end,
            })
        end

        -- The stop asks which verb first, because the two spend different things and a panel that showed
        -- one of them would be hiding the other. A trade needs two relics to give; below that the row is
        -- simply not offered rather than opening onto a refusal.
        local options = {}
        if id then
            options[#options + 1] = { label = "Gamble  (" .. price .. "g)",
                desc = "Pay, and take a relic you do not get to see first.", cb = openGamble }
        end
        if #held >= 2 then
            options[#options + 1] = { label = "Trade  (two relics)",
                desc = "Give up two of what you carry, and choose one from the rung above.", cb = openTrade }
        end
        if #options == 0 then cell.cleared = true; saveRun(); return end
        game.activePanel = Choice.new({
            title = title,
            prompt = "The stone takes something, and gives something back.",
            options = options,
            onClose = function() game.activePanel = nil end,
        })
        -- Asked at the DOOR rather than at the reveal behind it: both verbs here spend something for a
        -- relic, so the scope has to be known before either is chosen.
        game:teachRelics()
        return
    end

    -- THE WEEPING STONE: a relic a rung above what this floor would deal, sold for a cut to the
    -- company's MAXIMUM health that lasts the rest of THIS TRIP (2026-10-24: the relic is gone at the
    -- way out, so the health comes back there too -- Relic.payStone, Relic.endTrip).
    --
    -- Maximum rather than current, and that is the whole design of the stop. A camp hands back half of
    -- everything missing (Player.CAMP_SHARE), so a current-health price is one the floor's own rest
    -- undoes -- you would pay nothing and know it within two stops. A ceiling that does not come back is
    -- a decision every remaining floor has to be fought around, and it reads in the same register a
    -- injury does.
    --
    -- Priced as a SHARE rather than a flat number so it costs the same fraction on floor one and floor
    -- eight, and can never scale into the absurd against a company that has grown. Floored so that it
    -- always takes something, and so that it can never reduce a body below a single point.
    -- Live again since 2026-10-24: un-parked, guaranteed from floor two (Descent.relicStops), dealt
    -- afresh every trip, and its price written on the trip's ledger so the way out gives it back.
    -- THE HOIST (2026-11-24, models/send_up.lua): a few finds up to the city, once a floor. Leaving
    -- without sending keeps it; the cell clears on the send (game:openSendUp).
    if kind == "hoist" then
        game:openSendUp("hoist", cell)
        return
    end

    -- THE RIFT MULE, found on floor five: walking onto it is the whole stop. The button is on every
    -- floor's map from here on (game.muleVisible), saved on the player.
    if kind == "mule" then
        cell.cleared = true
        if require("models.send_up").unlockMule(game.player) then
            game:pushToast("The mule follows you now. Send Mule (M) carries finds up to the stash.")
        end
        saveRun()
        return
    end

    if kind == "weeping_stone" then
        local enc = cell.encounter
        Relic.freshForTrip(enc, Relic.tripOf(game.player))
        enc.offer = enc.offer or Relic.slate({ depth = game.depth, tier = "rare",
            sin = game.quest and game.quest.sin }, 1)
        local id = enc.offer[1]
        if not id then cell.cleared = true; saveRun(); return end
        local toll = Relic.stoneToll((game.player and game.player.roster) or {})
        game.activePanel = RelicReveal.new({
            title = cell.encounter.name or "The Weeping Stone",
            relic = { id = id, info = Relic.info(id), held = Relic.count(game.relicState, id) },
            priceLabel = "Offering: " .. math.floor(game.STONE_SHARE * 100) .. "% of every maximum health, until you leave the rift",
            canPay = #toll > 0,
            onTake = function()
                cell.cleared = true
                Relic.payStone(game.relicState, toll)
                local _, n = Relic.grant(game.relicState, id)
                local name = Relic.info(id).name or id
                game:pushToast("The stone takes its due: " .. name .. ((n and n > 1) and ("  x" .. n) or ""))
                game.activePanel = nil
                saveRun()
            end,
            onLeave = function() game.activePanel = nil end,
        })
        -- The stop that prices a relic in maximum health is the worst one to meet uninformed.
        game:teachRelics()
        return
    end

    -- THE TWO WAYSIDE BENCHES: one free rung, on one piece the company is CARRYING. Between them the
    -- road's only source of depth -- everything else out here (the Merchant, the Reliquary, the Altar,
    -- a chest) hands over something new, and nothing made what you already had better. See
    -- data/encounters/encounter_cold_forge.lua for why the road is allowed to give this, and
    -- models/forge.lua's Forge.grant for the one rule it keeps: the BILL is waived, the CEILING is not.
    --
    -- ONE BRANCH FOR BOTH STOPS, and the kind picks the half of the kit (Forge.WAYSIDE): the Cold
    -- Forge's coals take gear, the Cold Lectern's chained book takes abilities, which is the city's own
    -- split held out here. Written as a lookup rather than as two branches because everything below the
    -- first line is identical, and two copies of it is how one of them keeps the other's item list.
    --
    -- LEAVING KEEPS THE CELL, like the Merchant's and unlike the Reliquary's. There is nothing rolled
    -- here to re-roll -- the offer is the player's own kit, which is the same kit whichever way they walk
    -- in -- so coming back to it costs the run nothing and refusing it once should not spend it. The
    -- cell clears on the STRIKE, which is the only thing that happens here.
    --
    -- An empty stop is a real state and it clears itself rather than opening onto a shrug: a company
    -- carrying nothing this bench's trade can improve should walk over the tile, not be shown a panel
    -- with an empty list in it.
    local waysideRoom = Forge.WAYSIDE[kind]
    if waysideRoom then
        local rows = Forge.equipped(game.player, waysideRoom)
        if #rows == 0 then
            game:pushToast(waysideRoom == Forge.STUDY
                and "The page is open, and nobody here has a reading for it."
                or "The coals are cold, and there is nothing here worth working.")
            cell.cleared = true
            saveRun()
            return
        end
        game.activePanel = Anvil.new({
            room = waysideRoom,
            title = cell.encounter.name,
            player = game.player,
            -- SLICE G: on Envy's waste the bench may be a mimic, and it springs on the strike.
            onAct = Mimic.springsOn(cell.encounter, "strike") and function()
                return game:springMimic(cell, opts)
            end or nil,
            onStrike = function(row)
                cell.cleared = true
                -- The new name already carries its "+n" (Item.instantiate bakes it on), so the toast
                -- names the thing the player now owns rather than restating the rung beside it. The
                -- verb is the stop's own -- a spell is not forged.
                game:pushToast((waysideRoom == Forge.STUDY and "Studied on the road: "
                    or "Forged on the road: ") .. row.newItem.name)
                game.activePanel = nil
                saveRun()
            end,
            onLeave = function() game.activePanel = nil end,
        })
        return
    end

    -- The Merchant: a wandering market. Rolls a small shelf of ordinary goods ONCE (stored on the cell
    -- so a re-step shows the same stock, never a fresh reroll) and sells them for gold, at the item's own
    -- shelf price -- see Spoils.shelf for why the road charges what the houses charge. Leaving keeps the
    -- cell so you can come back and spend later; a bought row stays marked sold.
    if kind == "merchant" then
        local enc = cell.encounter
        if not enc.stock then
            enc.stock = {}
            -- STOCKED AGAINST THE DEEPEST FLOOR THIS COMPANY HAS EVER STOOD ON, which is the rule the
            -- city's counter follows too (Market.tier). A cart is a shop, and a shop deals what its
            -- customers have seen.
            --
            -- IT USED TO PASS `prestige`, AND Spoils.shelf READS `day`. So the field was nil at every
            -- call, the band fell back to its floor, and the wandering market has been stocked at the
            -- day-one band -- nothing dearer than 100 gold -- for the whole of the descent however far
            -- down it was met. Both numbers are derived from the floor now rather than named twice:
            -- the band off the day that floor borrows, the depth off the level it fights at.
            -- (2026-12-17) The shelf is built by models/stop.lua now, shared with the quest map.
            enc.stock = require("models.stop").merchantStock({ floor = math.max(1, Descent.deepest(game.player)) })
        end
        -- THE RELIC SHELF, BACK (2026-10-24, models/relic.lua): two relics beside the gear, priced by
        -- rung and depth (Relic.price) under the rift's asking-price ceiling. The road is the shop, and
        -- a relic that only ever arrived as something that happened TO the player was never something
        -- they chose to spend on. Re-dealt per trip, since last trip's relics are held by nobody.
        Relic.stockMerchant(enc, { depth = game.depth, sin = game.quest and game.quest.sin },
            Relic.tripOf(game.player), Spoils.askingPrice)
        if #enc.stock == 0 then cell.cleared = true; saveRun(); return end
        local stock = {}
        local sellsRelic = false -- ...and whether any of it is a relic, which is what opens the lesson
        for _, s in ipairs(enc.stock) do
            -- A shelf pinned to the cell can outlive the blueprint it names (a removed item, an older
            -- save), so a row whose id no longer resolves is simply not offered rather than crashing the
            -- panel that would have instantiated it.
            if s.relic then
                -- A relic row carries its info and how many the company already holds, so the shelf can
                -- say "held x2" and its reading can resolve the magnitude at that stack.
                local info = Relic.info(s.id)
                if info then
                    info.id = s.id
                    stock[#stock + 1] = { id = s.id, relic = info, price = s.price, bought = s.bought,
                                          held = Relic.count(game.relicState, s.id), src = s }
                    sellsRelic = true
                end
            elseif Item.defs[s.id] then
                stock[#stock + 1] = { id = s.id, price = s.price, bought = s.bought, src = s }
            end
        end
        game.activePanel = Merchant.new({
            title = enc.name or "Merchant",
            stock = stock,
            -- PAID IN THE CAMPAIGN.S OWN COIN, because there is only one purse now (models/spoils.lua).
            -- What keeps a relic on floor three from being priced against a forge rung is no longer a
            -- second currency but a CEILING: nothing on this cart may ask more than a fraction of the
            -- cheapest rung (models/merchant.lua), so the comparison never gets close enough to bite.
            gold = function() return (game.player and game.player.gold) or 0 end,
            unit = "gold",
            suffix = "g",
            -- What the stash already holds of a ware, for the buy confirmation to print under the price.
            -- The panel has a purse and no player, so the count comes from here -- the same sentence the
            -- city's shelf prints (ui/panels/shop.lua's Shop:heldLine), because it is the same fact and a
            -- road that phrased it differently would read as a different question.
            heldLine = function(entry) return require("models.stop").heldLine(game.player, entry) end,
            onBuy = function(entry)
                -- SLICE G: on Envy's waste the cart may be a mimic, and it springs on Buy -- before the
                -- coin moves, and it pays a chest's worth rather than the stock on its counter.
                if Mimic.springsOn(cell.encounter, "buy") then game:springMimic(cell, opts); return false end
                if not (game.player and Player.spendGold(game.player, entry.price)) then return false end
                if entry.relic then
                    -- Straight onto the run, not into the stash: a relic is carried for this trip and
                    -- is not a thing the hub ever holds.
                    local _, n = Relic.grant(game.relicState, entry.id)
                    local name = entry.relic.name or entry.id
                    game:pushToast((n and n > 1)
                        and ("Relic deepened: " .. name .. "  x" .. n)
                        or ("Relic bought: " .. name))
                else
                    Player.grantItem(game.player, entry.id) -- straight into the stash, like any find
                    game:pushToast("Bought: " .. (entry.item and entry.item.name or entry.id))
                end
                if entry.src then entry.src.bought = true end -- persist the sale on the cell's shelf
                saveRun()
                return true
            end,
            onClose = function() game.activePanel = nil; saveRun() end,
        })
        -- A CART IS WHERE MOST COMPANIES MEET THEIR FIRST RELIC, and it is the one stop that asks for
        -- gold by name -- so the scope is said over the shelf, before a row is bought, and only when
        -- there is a relic on it to explain.
        if sellsRelic then game:teachRelics() end
        return
    end

    -- A Crossroads: a branching gamble (models/crossroads.lua) with real stakes -- a relic, coin, an injury.
    -- Choosing commits and clears the stop; backing out (X/Esc) leaves it to reconsider. The mechanics come
    -- in through a ctx of helpers, so the dilemma data never touches a model directly.
    -- THE MAW (Gluttony's stop, models/maw.lua): feed it N pieces from the pack and it hands back one sealed
    -- find a rank above the best of them, with N climbing every feeding for the whole save. NEVER CLEARED --
    -- an appetite does not close, only its price climbs -- so backing out and feeding it are the same to the
    -- cell: it stands open either way.
    if kind == "maw" then
        local Maw = require("models.maw")
        local close = function() game.activePanel = nil end
        game.activePanel = require("ui.panels.maw").new({
            title = cell.encounter.name or "The Maw",
            price = Maw.price(game.player),
            candidates = Maw.candidates(game.player),
            onFeed = function(indices)
                local floor = game.quest and game.quest.floorLevel
                local find, why = Maw.feed(game.player, indices, floor)
                game.activePanel = nil
                if not find then
                    game:pushToast("It will not take that: " .. tostring(why))
                    return
                end
                game.activePanel = LootReveal.new({
                    encounter = { name = cell.encounter.name or "The Maw" },
                    description = "It gave this back. Next time it wants " .. Maw.price(game.player) .. ".",
                    sealed = { find },
                    onCollect = close,
                    onCancel = close,
                })
                saveRun()
            end,
            onClose = close,
        })
        return
    end

    -- ...AND A CIRCLE'S OWN STOPS (Crossroads.STOPS: Gluttony's Carcass and Watering Hole, Lust's Still Water,
    -- Mooring Post and Ferry) come down the same
    -- branch with their one fixed question instead of a roll, and the four helpers only they call.
    if kind == "crossroads" or Crossroads.STOPS[kind] then
        local rnd = function() return (love.math and love.math.random()) or math.random() end
        -- What the answer handed up unread, set by ctx.grantSealed below and read by the option's
        -- callback after it. See grantSealed for why the find cannot open its own reveal.
        local sealedFound
        -- ...and whether the answer handed over a RELIC, for the same reason and read at the same place:
        -- a dilemma that pays one is the first relic some companies ever hold, and nothing was offered
        -- to teach the scope over (game:teachRelics).
        local relicGained = false
        local ctx = {
            rnd = rnd,
            notify = function(m) game:pushToast(m) end,
            -- THE WAGERS ARE IN SCRIP, and the two helpers keep their names. A dilemma is authored
            -- against "the purse" -- `ctx.gold()` and `ctx.addGold(30)` -- and which purse that is has
            -- never been the data's business (see models/crossroads.lua's header: it never reaches a
            -- model directly). Renaming them would have edited fourteen authored dilemmas to record a
            -- fact not one of them acts on. A crossroads is a stop on a floor, so it plays for the coin
            -- a floor pays (models/scrip.lua).
            --
            -- addGold is handed NEGATIVE amounts by the dilemmas that charge a toll, so the sign is
            -- settled here, at the seam that knows both shapes, rather than by loosening the model.
            gold = function() return (game.player and game.player.gold) or 0 end,
            addGold = function(n)
                if not game.player then return end
                n = math.floor(tonumber(n) or 0)
                if n >= 0 then Player.addGold(game.player, n)
                else Player.spendGold(game.player, math.min(-n, game.player.gold or 0)) end
            end,
            reveal = function() game:restStudy() end,
            drainParty = function(n)
                for _, c in ipairs((game.player and game.player.roster) or {}) do
                    local hp = c.stats and c.stats.health
                    if type(hp) == "table" then hp.current = math.max(1, (hp.current or hp.max) - n) end
                end
            end,
            -- SET A BONE, and it is the one helper here that can pay nothing through no fault of the
            -- dilemma: a company with no injuries has none to set. It answers with the count it actually
            -- moved rather than with true, so a resolve can say "there was nothing here you needed" in
            -- its own voice instead of leaving the player looking at a stop that reported silence.
            --
            -- Only two things underground can do this and this is the second (the first is a Rest spent
            -- on Bind). Both are the same shape on purpose -- taken INSTEAD of something -- because a
            -- injury that can be shed for free as often as you like is not a meter (models/injury.lua).
            mendWound = function(n)
                local mended = Injury.mend(game.player, n or 1)
                if #mended > 0 then
                    game:pushToast((#mended == 1) and "A bone is set" or (#mended .. " bones are set"))
                end
                return #mended
            end,
            -- ...AND THE OTHER DIRECTION, which is new and is the only thing in the game that can
            -- injure a body without a fight. A dilemma that drops you down a shaft, seals you in a flue
            -- or hands you a draught that was not medicine now has a stake that is neither health nor
            -- coin: it costs a BODY something, for the rest of the campaign, and the Ward is the only
            -- place that ends it.
            --
            -- `kind` names a blueprint; omitted, the ordinary roll deals it (models/injury.lua's
            -- Injury.roll) -- so a dilemma can say exactly what it did to you or leave the rift to
            -- decide. ONE BODY, chosen the way a dilemma's costs are always chosen: the whole company
            -- is what walked into it, and picking a head would need a modal this stop does not have.
            -- The first member is the one standing in front.
            --
            -- Returns the name it hurt, or nil when there was nobody to hurt, so a resolve can say so
            -- in its own voice rather than reporting silence.
            injure = function(kind)
                local char = (game.player and game.player.roster or {})[1]
                if not char then return nil end
                local hurt = Injury.inflict(game.player, { char }, kind)
                if #hurt == 0 then return nil end
                game:pushToast((char.name or "Someone") .. " is injured")
                return char.name or char.id
            end,
            -- `grantRelic` IS PARKED (2026-09-17, models/relic.lua). It rolled a relic off the same pool
            -- a Reliquary dealt from and was the Crossroads' find-a-thing stake; its eight dilemmas now
            -- call `grantSealed` instead, so the stop still pays out an object and no option became a
            -- pure trap. Removed from the ctx rather than stubbed to nil, so a dilemma that reaches for
            -- it fails loudly in a spec instead of silently paying nothing.
            -- AN UNREAD PIECE, which is the one stake that exists because you are in the rift rather
            -- than on a road. It costs no new balance surface -- what a seal hides is the forge level,
            -- and every magnitude already resolves per level off an authored curve -- and it puts a
            -- second beat on the find, back at the Touchstone. Returns false on a campaign board (no
            -- floorLevel) so a dilemma can say so rather than silently paying nothing.
            --
            -- WHAT IT PAID IS SHOWN, not toasted, for the reason the vault's own find is (announcePickup):
            -- a reward belongs on a screen. It cannot open that screen from here, though -- this runs
            -- inside o.resolve, and the line after that call clears the panel it would have set -- so the
            -- find is HELD and the option's callback opens the reveal once the dilemma is off the screen.
            grantSealed = function()
                local floor = game.quest and game.quest.floorLevel
                if not floor then return false end
                local got = Spoils.rollSealed({ kind = "offer", floorLevel = floor })
                if #got == 0 then return false end
                -- Granted here and reported afterwards, never the other way round: the dilemma has been
                -- answered and the stop is cleared, so dismissing the reveal must not be able to cost the
                -- player a piece they have already earned.
                for _, find in ipairs(got) do Identify.grant(game.player, find.id, find.floor) end
                sealedFound = got
                return true
            end,
            -- The stops' own four (see Crossroads.STOPS). A flat share of each maximum, a full refill, the
            -- elites read off the board, and a status the next fight on this floor opens with.
            refill = function(share, stats) if game.player then Player.refill(game.player, share, stats) end end,
            restore = function() if game.player then Player.restore(game.player) end end,
            revealElites = function() return game:revealElites() end,
            queueOpening = function(side, statusId, stacks)
                if game.descent then Descent.queueOpening(game.descent, side, statusId, stacks) end
            end,
            ferry = function() return game:ferry() end,
        }
        -- THE CIRCLE PICKS THE QUESTION. `quest.sin` is on the floor descriptor already (models/
        -- descent.lua) and is read three lines up to filter the relic shelf; a floor draws the shared
        -- dilemmas plus its own sin's, so roughly half of what a player meets down here is Gluttony's or
        -- Pride's rather than nobody's.
        local dilemma = Crossroads.STOPS[kind] or Crossroads.roll(rnd, game.quest and game.quest.sin)
        local options = {}
        for _, o in ipairs(dilemma.options) do
            options[#options + 1] = {
                label = o.label, desc = o.desc,
                cb = function()
                    -- SLICE G: on Envy's waste the signpost may be a mimic; taking a road springs it,
                    -- and the road's own stake is never paid.
                    if Mimic.springsOn(cell.encounter, "choose") then return game:springMimic(cell, opts) end
                    cell.cleared = true
                    sealedFound = nil -- an answer reports its OWN find, never the last one's
                    relicGained = false -- ...and its own relic, on the same terms
                    o.resolve(ctx)
                    game.activePanel = nil
                    -- ...and what came up unread takes the dilemma's place on screen, in the same panel
                    -- a chest and a vault use. Opened here rather than inside the resolve, which the
                    -- line above would have wiped.
                    if sealedFound then
                        local close = function() game.activePanel = nil end
                        game.activePanel = LootReveal.new({
                            encounter = { name = cell.encounter.name or "Crossroads" },
                            description = "It came up with the rest. Nobody down here can read it.",
                            sealed = sealedFound,
                            onCollect = close,
                            onCancel = close,
                        })
                    end
                    -- Last, so the lesson opens in FRONT of whatever the answer put on screen: the
                    -- window is read, and the unread find is still standing behind it.
                    if relicGained then game:teachRelics() end
                    saveRun()
                end,
            }
        end
        game.activePanel = Choice.new({
            title = cell.encounter.name or "Crossroads",
            prompt = dilemma.prompt,
            options = options,
            onClose = function() game.activePanel = nil end, -- back out, reconsider
        })
        return
    end

    -- A Rest is a DECISION, not just a breather: Heal the party, Sharpen a lasting run edge
    -- (models/relic.lua, parked), or Bind the company's injuries. One only; leaving (X/Esc) forgoes it and
    -- leaves the cell to reconsider.
    --
    -- BIND IS OFFERED ONLY TO A COMPANY THAT HAS SOMETHING TO BIND, which is why the callback is handed
    -- over conditionally rather than gated inside the panel: the row simply is not there for a whole
    -- company, and a control draws where it can be used. It is also the only bone-setting the floors
    -- have -- the Inn that used to do it for coin is gone (models/injury.lua) -- so it has to be spent
    -- INSTEAD of the heal, which is the property a counter never had.
    if kind == "rest" then
        -- ...AND THE FIRE DRAWS THE FLOOR (Descent.lightFire). Every verb here fills the prowl meter, so
        -- the next clear tile the company walks onto throws a fight. The verb always lands and the fight
        -- always comes, and both are on the panel before anything is pressed -- which is what the dice
        -- this replaced could not say. Backing out (X/Esc) lights nothing.
        --
        -- IN A DESCENT ONLY. An authored quest's rest stop has no meter, and keeps the guarantee it was
        -- authored with.
        local function camp(verb)
            return function()
                cell.cleared = true
                Descent.lightFire(game.descent)
                verb()
                saveRun()
            end
        end
        -- THE HEAL IS QUOTED, NOT DESCRIBED. Each body's `16 -> 28` comes off the same loop the camp
        -- runs (Player.campForecast), and a company with nothing missing is not offered a heal at all:
        -- a row that lights the fire and moves no bar is a fight bought for nothing.
        local forecast, anyMissing = Player.campForecast(game.player)
        -- RESTING WELL (Player.restWell): the full heal, for gold, on a descent only.
        local wellPrice = game.descent and anyMissing and Player.restWellPrice(Descent.depth(game.descent)) or nil
        game.activePanel = RestChoice.new({
            title = cell.encounter.name or "Make Camp",
            fire = game.descent ~= nil,
            forecast = anyMissing and forecast or nil,
            restWell = wellPrice and {
                price = wellPrice,
                enabled = (game.player.gold or 0) >= wellPrice,
                forecast = (Player.campForecast(game.player, Player.REST_WELL_SHARE)),
                cb = camp(function() game:restHeal(wellPrice) end),
            } or nil,
            onBind = (#Injury.injured(game.player) > 0) and camp(function()
                game:restBind()
            end) or nil,
            onHeal = anyMissing and camp(function()
                game:restHeal()
            end) or nil,
            -- A HUNT'S CAMP (docs/hunts.md) is the one place in the field to change the build: Re-equip
            -- opens the loadout over the bag, Potions the draughts, and closing either comes back to the
            -- camp. Neither spends it: only a rest does (`camp` above clears the cell), once.
            onEquip = game.isHunt() and function()
                game.activePanel = nil
                openLoadout(function() game:openEncounter(cell) end)
            end or nil,
            onPotions = game.isHunt() and function()
                game.activePanel = nil
                openConsumables(function() game:openEncounter(cell) end)
            end or nil,
            -- NO `onSharpen` (2026-09-17). The verb's entire payload was a stacking grant of
            -- `relic_honed_edge`, and models/relic.lua is parked -- so the row is not passed and
            -- ui/panels/rest_choice.lua leaves it out rather than drawing a camp option that pays
            -- nothing. Honed Edge itself survives the park as a piece of gear; what a camp cannot do
            -- any more is mint one out of an hour and a whetstone.
            -- NO `onStudy` either (2026-10-01): on a kept floor the fog and the secret doors it lifted are
            -- already lifted by the second trip, so the row paid nothing on every camp but the first.
            onClose = function() game.activePanel = nil end,
        })
        return
    end

    -- THE WAY BACK UP. The tile the party walked in on, and the only ending a descent has that costs
    -- nothing (models/overworld.lua's placeExit).
    --
    -- THIS IS THE RETREAT, AND IT IS NOT THE EXTRACTION THAT WAS DELETED. That one was a button on the
    -- landing: it ended a run, banked nothing, and read as the sensible answer, so the landing's whole
    -- question was fake. This is a PLACE. You have to be standing on it, which means you have to have
    -- walked back to it -- so how deep a company pushes is bounded by how far it is willing to be from
    -- the way out, and the return trip is real ground it needs something left for. That bound is the
    -- whole of Wizardry's pacing and it cannot be got from a menu.
    --
    -- AND IT BANKS, which the extraction never did. The company, its levels, its gear and its purse go
    -- into the descent's own file and the next expedition picks them up where they stood -- same seed,
    -- so the same seven circles in the same order, and the floor it climbed out of is the floor it goes
    -- back down to. That is the persistence the mode used to refuse outright, and it is what makes the
    -- distance to this tile worth measuring.
    --
    -- Four ways off a floor, and they are properly different:
    --   this tile     climb out. Keep the company and everything on it. Come back to this floor.
    --   this tile     ...or up ONE floor, to the stair you came down by (Descent.retreat). The
    --                 expedition continues; the tally pays for the ground given back.
    --   the stair     go deeper, having beaten the circle's general.
    --   losing        wake in the city, keep the floor and the levels, leave the packs on the tile.
    --
    -- There was a fourth -- Esc, which gave up where you stood and discarded the floor stack -- and it
    -- is gone (see backVisible). This tile is what it should always have been: the way out is a PLACE
    -- you walk to, priced in the distance back to it, exactly as the way down is.
    if kind == "ascent" then
        local run = game.descent
        if not run then cell.cleared = true; return end
        -- A HUNT'S WAY OUT (docs/hunts.md): leaving keeps what a loss keeps and pays nothing a win pays.
        if game.isHunt() then return game:openHuntExit() end
        local carried = game:haulPhrase()
        local depth = Descent.depth(run)

        -- THE STAIR IS NOT AN EXIT AT THE CEILING, which is the thing the tally has been counting toward
        -- since it was written (models/descent.lua's Descent.isBreached, docs/the-count.md).
        --
        -- It is the same card in the same place, and that is deliberate: the player walks back to the
        -- tile they have always walked back to, presses it the way they always have, and what has
        -- changed is the answer. A separate screen for the breach would announce it before the tile
        -- did; a marker on the map would let it be avoided, and the whole point is that the way out is
        -- what filled up.
        --
        -- IT IS OPENED AS A FIGHT ON THIS BOARD rather than as a mode of its own. The tile is turned
        -- into an elite encounter carrying its own cast (the same seam a dropped pack's guard uses --
        -- `enc.composition` beats a blueprint's, models/encounter_battle.lua) and re-dispatched through
        -- the ordinary fight path, so the deployment, the spoils, the injuries and -- the one that
        -- matters -- the WIPE all behave exactly as they do everywhere else. Losing the breach is a
        -- wipe: the company wakes in the city with its levels and kit intact, which is what
        -- makes this a state to fight out of rather than a game over.
        --
        -- THE ONLY THING SPECIAL-CASED IS THE WIN, and it is handled where every other win is
        -- (`cell.encounter.breach` in the battle's onWin). Beating what came up the stair is beating
        -- the Crown, wherever it was met.
        if Descent.isBreached(game.player) then
            local standing = Descent.generalsStanding(game.player)
            game.activePanel = Choice.new({
                title = "The Stair",
                prompt = "The way up is full of them. " ..
                    (standing > 0
                        and ("The Hollow Crown has come up to meet the company, and " .. standing ..
                             (standing == 1 and " general still stands beside it."
                                            or " generals still stand beside it."))
                        or "The Hollow Crown has come up to meet the company, and it comes alone.") ..
                    "\nThere is no climbing out of this one. Every floor below still prunes: the count " ..
                    "goes down by going down.",
                options = {
                    {
                        label = "Cut your way out",
                        desc = "Fight what is on the stair. Everything the company is carrying is at " ..
                            "stake, exactly as it would be against anything else down here.",
                        accent = { 0.86, 0.36, 0.30 },
                        cb = function()
                            game.activePanel = nil
                            -- The tile stops being a way up for exactly as long as the fight lasts.
                            -- Restored in onWin before the floor is put away, so a board snapshotted
                            -- with a spent breach on it does not come back as a fight nobody can win.
                            cell.wasAscent = cell.encounter
                            cell.encounter = {
                                kind = "elite",
                                name = "The Breach",
                                breach = true,
                                composition = Descent.breachComposition(
                                    game.player, Descent.floorLevel(run)),
                            }
                            game:openEncounter(cell)
                        end,
                    },
                    {
                        label = "Stay down",
                        desc = "The floor is not finished with, and neither is the one below it.",
                        accent = { 0.83, 0.73, 0.45 },
                        cb = function() game.activePanel = nil end,
                    },
                },
                onClose = function() game.activePanel = nil end,
            })
            return
        end

        -- UP ONE FLOOR, and only where there is one to go up to.
        --
        -- Within the run, the floors above are kept (Descent.keepFloor, on the run), so the company can
        -- walk back up to one and find it as it was left.
        --
        -- BUILT AS A LIST rather than written inline as `depth > 1 and {...} or nil`, which is a trap
        -- Lua sets in exactly this shape: a nil first element leaves a hole at index 1 and `ipairs` --
        -- which is what walks an option list -- stops on it, so the card would have come up EMPTY on
        -- floor one. It did, before this was pulled out.
        local upOptions = {}
        if depth > 1 then
            upOptions[1] = {
                label = "Up to floor " .. (depth - 1),
                desc = "Back up the stair you came down by. The floor above is as you left it.",
                accent = { 0.72, 0.78, 0.86 },
                cb = function()
                    game.activePanel = nil
                    -- This floor is kept on the run before the company steps off it, or the walk back
                    -- down rolls a new one over the map the player made.
                    Descent.keepFloor(run, depth, game.grid:snapshot())
                    Descent.retreat(run, game.player)
                    Player.save()
                    State.switch(require("states.game"),
                        Descent.floorQuest(run, game.player), nil, game.player)
                end,
            }
        end

        upOptions[#upOptions + 1] = {
            label = "Climb out",
            -- NAMES WHERE THE COMPANY COMES OUT, and what it costs: the run ends, the haul is banked,
            -- and the next descent starts at floor one on new ground (the rift resets every run).
            desc = "The expedition ends here. The company walks up into the city, keeping everything " ..
                "it is carrying. The next descent starts at floor 1.",
            accent = { 0.72, 0.78, 0.86 },
            cb = function()
                game.activePanel = nil
                -- WHAT THE WAY UP COSTS, and the only thing in the mode that costs it. Marked
                -- BEFORE the rollback point is taken, so a wipe on the next floor cannot
                -- un-teach the readout the player has already been shown.
                Descent.markClimbedOut(game.player)
                Descent.climbOut(game.player)
                -- WHAT CAME OUT IS NOW DISCOVERED, and a discovered thing is one a house will deal a
                -- second copy of (models/player.lua's Player.recordFound). Stamped here rather than
                -- where a find is picked up, because the sentence the shelf now runs on is that
                -- carrying it OUT is what opens its line.
                Player.recordFound(game.player)
                -- BANKING IS RE-BASELINING, not dropping the run. Everything found has been live
                -- on the company since it was picked up; what made it provisional is the entry
                -- snapshot a wipe rolls back to (wipeRun). Re-taking that snapshot here is the
                -- whole of the bank: the floors below can no longer reach anything the company
                -- climbed out with.
                --
                -- ...AND THE RIFT CLOSES BEHIND THEM (2026-10-24, back after five weeks of a
                -- persistent rift). The run's boards go with the run, and the next descent is a fresh
                -- stack from floor one -- same circles, guardians and elites by depth, new ground.
                --
                -- WHAT SURVIVES is everything the company IS: gold, gear, the stash, levels,
                -- completed errands and the shelf rungs they opened, the circles it has sealed,
                -- husks in the satchel, the tally. Only the expedition is thrown away -- which is
                -- why the bank below has to happen before it is.
                -- THE BAG IS EMPTIED ONTO THE SHELF FIRST, and the order is load-bearing: the
                -- re-baseline below photographs the company, so unpacking after it would bank a
                -- rollback point holding a full pack and an empty stash. Everything the trip found
                -- lands in town here, which is also the moment it becomes reachable -- the Touchstone
                -- reads the husks, the Armory rearranges the rest.
                Player.unpack(game.player)
                local entry = Save.snapshot(game.player)
                if game.player.activeRun then game.player.activeRun.entry = entry end
                run.entry = entry
                -- (counted trips, 2026-10-23) HOME: the trip counts if it won a fight (Gate.homecoming).
                require("models.gate").homecoming(game.player, run, false)
                Descent.closeRunFights(game.player, run) -- the next run skips what this one met
                Relic.endTrip(run, game.player) -- relics stay below (models/relic.lua)
                game.player.descentRun = nil
                game.descent = nil
                Player.save() -- the company, banked, with no expedition open
                -- ALL THE WAY UP -- INTO THE CITY, not to a terminal card and not to the mouth of
                -- the stair. Climbing out is not the end of anything, it is the other half of the
                -- loop, and the half the player is climbing out FOR is the town: the Ward that sets
                -- a bone, the Touchstone that names what came up, the shelves the haul just opened.
                -- The Gate is a hole in the ground and a look at the company before they go back in
                -- (states/gate.lua) -- it is what you walk THROUGH on the way down, and landing on
                -- it after a trip put the company one screen short of everything they surfaced to
                -- do, with the only lit control on the screen pointing straight back down.
                --
                -- The card that reports how a run ENDED is still there for the three endings that
                -- are endings. The wipe comes home through this same door (onLoss above) -- both ways
                -- out of a floor land in the town, which is the symmetry that stops either of them
                -- being the cheaper way home.
                --
                -- Coming home through the front door is also what pays the homecoming's bookkeeping
                -- (states/hub.lua's enter): the pools refill, a returning company is stamped, and
                -- the doors the city grew while they were below get coached.
                --
                -- The town takes no player argument -- it reads Player.active -- so the company is
                -- seated the same way the stair seats it on the way down (states/gate.lua's
                -- descend). The two are the same table today; saying so is what keeps them so.
                Player.active = game.player
                State.switch(require("states.hub"))
            end,
        }
        upOptions[#upOptions + 1] = {
            label = "Stay down",
            desc = "The floor is not finished with.",
            accent = { 0.83, 0.73, 0.45 },
            cb = function() game.activePanel = nil end,
        }

        game.activePanel = Choice.new({
            title = "The Way Up",
            -- Two lines of description (Climb out says where the next descent starts): the room
            -- ui/panels/choice.lua asks a caller to claim rather than writing a shorter row.
            optionHeight = 88,
            -- WHAT THE WAY UP COSTS, said where the decision is made, as a TRANSITION rather than an
            -- addition (models/descent.lua's count): this is an always-on forecast of a move the player
            -- has not made yet, and "18 of 25" alone would not say which way it moved. Same grammar and
            -- the same arrow the party sheet's forecasts use (ui/panels/party.lua).
            --
            -- ON THE PROMPT RATHER THAN THE OPTION, and that is a layout fact rather than a preference:
            -- ui/panels/choice.lua grows its box to fit a wrapped prompt and holds every option card at
            -- a fixed 70px, so a third line of description spills out of the card and over the one
            -- below it. Measured, not guessed -- it did exactly that.
            --
            -- Silent until Iselle has named the thing (Descent.everClimbedOut), because a number quoted
            -- before anybody has explained what it counts is a price on a service the player cannot read.
            -- (THE COUNT'S FORECAST STOOD HERE -- "The count goes 3 -> 4 of 15" -- and went with the
            -- tally itself (Descent.COUNT_PARKED). Climbing out is free now and a forecast of nothing
            -- is worse than no forecast: it is a warning the player learns to stop reading.)
            prompt = (carried
                and ("The company is on floor " .. depth .. " carrying " .. carried ..
                     ". Climb out and all of it comes with them.")
                or ("The company is on floor " .. depth .. " and has found nothing yet.")) ..
                -- WHAT DOES NOT COME UP. Relics last one trip (models/relic.lua), and this is the
                -- card the player reads before leaving them. On the prompt, for the reason above.
                (Relic.total(game.relicState) == 1 and "\nYour relic stays below."
                    or Relic.total(game.relicState) > 1
                        and ("\nYour " .. Relic.total(game.relicState) .. " relics stay below.") or ""),
            options = upOptions,
            -- Backing out is staying down, which is a real answer -- unlike the landing, this tile is
            -- one the party can simply walk off again. The cell is left uncleared to come back to.
            onClose = function() game.activePanel = nil end,
        })
        return
    end

    -- THE WAY DOWN, and it is the way up's opposite number in every respect that matters: a tile, on
    -- ground the company had to fight for, that answers every time it is stood on and never clears.
    --
    -- It exists because beating a floor's guardian used to BE the step down (models/descent.lua's
    -- Descent.openStair). Now the fight only opens it, and everything still standing on the floor --
    -- the reliquary, the caches, the recruit, a house's errand -- is between the player and this tile
    -- for exactly as long as they want it to be. What the stair asks is the only question left: enough.
    --
    -- The board is kept on the run on the way through (Descent.keepFloor), so the way up from the floor
    -- below comes back to it as it was left; the next run walks new ground.
    -- ACT 0's WAY OUT. Straight through -- no panel and no scene: the leg is a tutorial and the city
    -- on the other side is the thing it has been pointing at since the first bubble. The decision the
    -- descent's stair asks ("is this floor finished with") has no counterpart here; there is nothing
    -- left on this board to leave behind.
    if kind == "road" then
        if game.onComplete then game.onComplete() else State.switch(require("states.hub")) end
        return
    end

    if kind == "stair" then
        local run = game.descent
        if not run then cell.cleared = true; return end
        local depth = Descent.depth(run)
        local below = Descent.nameOf(run, depth + 1)
        -- Phrased so what is below NAMES itself rather than being slotted after an article, which is
        -- why Descent.nameOf returns "floor 12" rather than the bare number. It used to name the circle
        -- and no longer does: depth is the figure the player is chasing and the only one the Gate, the
        -- landing and this panel all speak. The bottom is the one exception and takes its article,
        -- because it is a thing rather than a place -- and naming the Hollow Crown is the whole of the
        -- warning a player gets before the last floor of the run. It is said HERE, on the step itself,
        -- rather than on the boon card a floor earlier where there was nothing to do about it.
        local last = Descent.isBottom(depth + 1)
        game.activePanel = Choice.new({
            title = "The Stair Down",
            prompt = last
                and ("This is the last stair. Below you is " .. below ..
                     ", and beating it ends the descent.")
                or ("Below you is " .. below .. "."),
            options = {
                {
                    label = "Go down",
                    -- The floor number moved into the prompt above (Descent.nameOf), so this says the
                    -- thing the prompt does not: what walking down costs you on the floor you are on.
                    desc = "Whatever is still standing on this floor stays on it.",
                    accent = { 0.83, 0.73, 0.45 },
                    cb = function()
                        game.activePanel = nil
                        -- Put this floor away before stepping off it, so a company that walks back up
                        -- within the run finds the map it made rather than a fresh roll.
                        Descent.keepFloor(run, depth, game.grid:snapshot())
                        Descent.advance(run, game.player)
                        State.switch(require("states.game"), Descent.floorQuest(run, game.player),
                            nil, game.player)
                    end,
                },
                {
                    label = "Not yet",
                    desc = "The floor is not finished with.",
                    accent = { 0.72, 0.78, 0.86 },
                    cb = function() game.activePanel = nil end,
                },
            },
            onClose = function() game.activePanel = nil end,
        })
        return
    end

    -- ---- THE THREE HAZARDS (data/encounters/encounter_dark.lua and siblings) ------------------------
    --
    -- What makes a descent floor a place that lies to you rather than a route with fights on it. All
    -- three resolve WITHOUT a panel and without a choice: a hazard you are asked to confirm is a door,
    -- and the thing being borrowed here is the square that does it to you before you have finished
    -- stepping. The toast is the whole of the telling.
    --
    -- Each marks its cell cleared, so a floor a company keeps (Descent.keepFloor) does not spring the
    -- same hole twice -- which is the difference between a hazard and a wall.

    -- SLICE G: ON ENVY'S WASTE A HAZARD MAY BE A MIMIC, and its act is the step -- the only one a hazard
    -- has (models/mimic.lua's FACES says why). It springs where the hazard would have, instead of it.
    if Mimic.springsOn(cell.encounter, "step") then game:springMimic(cell, opts); return end

    -- THE DARK: vision to arm's length for a stretch of walking. Everything the board says at a distance
    -- -- a fight's tier pips, a reward past its guard, the way up -- has to be walked into instead.
    if kind == "dark" then
        cell.cleared = true
        game.darkFor = (game.darkFor or 0) + Descent.darkSteps(game.grid)
        game:pushToast("The lamp gutters. You can see a pace ahead.")
        game:applyVision()
        saveRun()
        return
    end

    -- THE TURNING FLOOR: your place on your own map, taken. The ground around the company goes back
    -- under the fog; everything learned about the REST of the floor is untouched, which is right --
    -- what a spinner costs is bearings, not the map.
    if kind == "spinner" then
        cell.cleared = true
        local r = Descent.SPINNER_RADIUS
        local up = game.grid:startCell()
        for y = cell.y - r, cell.y + r do
            for x = cell.x - r, cell.x + r do
                local c = game.grid:get(x, y)
                -- The place underfoot stays read. A company that cannot see the place it is standing in
                -- is not disoriented, it is stuck.
                local here = (x == cell.x and y == cell.y)
                -- ...AND THE WAY UP IS NEVER UNLEARNED. The exit is not bearings, it is the run's bank:
                -- walking out is free and the risk is meant to be losing a fight, so a hazard that can
                -- strand a full haul without one is off-contract. The radius used to be six, which on
                -- this floor is the whole of it -- the stair went with everything else and a company
                -- that had walked the place had no way home it could see. See Descent.SPINNER_RADIUS.
                local exit = Descent.SPINNER_SPARES_EXIT and up and c == up
                if c and not here and not exit then c.seen = false end
            end
        end
        game:pushToast("The floor turns under you. Nothing here looks the way you left it.")
        game:applyVision()
        saveRun()
        return
    end

    -- THE TRANSLATION: somewhere else on this floor, onto ground already walked. The cost is the walk
    -- back, which on a warren this size is the largest bill the board can hand out for free.
    if kind == "translation" then
        cell.cleared = true
        -- HOW FAR IS A THIRD OF THIS FLOOR'S CROSSING, and it RELAXES rather than giving up.
        --
        -- It was a fixed eight, which on a forty-step board was a long walk and on an eighteen-step one
        -- is further than most of the floor is from most of the floor. The pass found nothing that
        -- qualified and fell through to a toast saying nothing had happened -- so the hazard became a
        -- thing the player learns to ignore, which is worse than not having it. Relaxing a step at a
        -- time is what every seating pass in the generator does when a floor cannot meet its own rule.
        local seen = {}
        local want = Descent.translationMin(game.grid)
        while #seen == 0 and want >= 1 do
            for y = 1, game.grid.rows do
                for x = 1, game.grid.cols do
                    local c = game.grid.cells[y][x]
                    -- Known ground, walkable, and not where they already are. Deliberately not fog: a
                    -- party dropped blind beside an unread fight is an ambush the board chose, and this
                    -- mode spends its cruelty on permanent death instead.
                    if c.seen and game.grid:typeWalkable(c.tile) and not c.encounter
                        and (math.abs(x - cell.x) + math.abs(y - cell.y)) >= want then
                        seen[#seen + 1] = c
                    end
                end
            end
            want = want - 1
        end
        if #seen > 0 then
            local to = seen[math.random(#seen)]
            game.map.px, game.map.py = to.x, to.y
            game.map.slidePrevX, game.map.slidePrevY = to.x, to.y
            game.map:updateCamera()
            game.map:snapCamera()
            game:pushToast("You step, and the step lands somewhere else.")
        else
            -- Nowhere far enough that the company has seen. Nothing happens, and it says so rather than
            -- reporting a translation that did not occur.
            game:pushToast("The air pulls, and lets go.")
        end
        game:applyVision()
        saveRun()
        return
    end

    -- A HOLE IN THE FLOOR (Overworld:placeDrops). Asked rather than sprung: the tile is drawn, so a
    -- player standing on it has walked there on purpose and the only honest thing to do is offer the
    -- trade. Backing out leaves the cell uncleared and the company where they are.
    --
    -- WHAT IT COSTS IS THE FLOOR, and the prompt says so in those words. Descent.fall does not credit
    -- `cleared`, so the stair up there stays unopened and its guard stays standing -- what the company
    -- gives up is the rest of this floor's finds, fights and the xp in them.
    --
    -- THE BOARD GOES IN THE BOOK FIRST, exactly as every other way off a floor does, or a company that
    -- fell would lose the map of the floor they fell out of.
    if kind == "drop" and game.descent then
        local below = Descent.depth(game.descent) + 1
        game.activePanel = Choice.new({
            title = cell.encounter.name or "A Hole in the Floor",
            prompt = "It goes down to floor " .. below .. ". Nothing up here comes with you -- the "
                .. "stair is still shut, its guard is still standing, and whatever is left on this "
                .. "floor stays on it.",
            options = {
                { label = "Go down", desc = "Faster, and poorer.",
                  accent = { 0.86, 0.66, 0.30 },
                  cb = function()
                      game.activePanel = nil
                      Descent.keepFloor(game.descent, Descent.depth(game.descent), game.grid:snapshot())
                      Descent.fall(game.descent, game.player)
                      Player.save()
                      State.switch(require("states.game"),
                          Descent.floorQuest(game.descent, game.player), nil, game.player)
                  end },
                { label = "Step around it", desc = "Finish the floor and take the stair.",
                  accent = { 0.62, 0.72, 0.86 },
                  cb = function() game.activePanel = nil end },
            },
            onClose = function() game.activePanel = nil end,
        })
        return
    end

    -- (THE COMPANY'S OWN PACK was picked back up here, off a floor kept between trips. The rift resets
    -- every run now and a wipe loses the haul outright (Descent.wipe), so no pile is ever seated.)
    game.activePanel = EncounterPanel.new({
        encounter = cell.encounter,
        onResolve = function()
            cell.cleared = true
            game.activePanel = nil
            game:resolveNonCombat(cell)
            saveRun() -- persist the cleared stop so a resume doesn't re-offer it
        end,
        onClose = function() game.activePanel = nil end,
    })
end

-- HEAL (a rest's first choice): give back a share of every roster member's missing resources
-- (Player.camp), then replay it on a reveal panel so the player SEES what it did -- each party member's
-- HP bar sweeps from the injury they walked in with to where the camp left them (ui/panels/rest.lua).
-- Factored out of the rest resolution so RestChoice's Heal option and any back-compat non-combat path
-- both reach the same code.
--
-- A CAMP IS NOT THE HUB. This called Player.restore -- the hub's full refill -- until the board's
-- attrition was measured: one guaranteed rest per two and a half fights, each erasing everything the
-- fights before it cost, which left a won fight costing nothing durable and made every optional fight
-- on the board a free yes. Player.CAMP_SHARE carries the reasoning; the hub still heals whole, because
-- going home is supposed to be the thing that makes you whole.
function game:restHeal(wellPrice)
    if not game.player then return end
    -- THE UNPAID TITHE (a rare relic): the company recovers nothing between fights, and a camp is the
    -- loudest thing that would otherwise quietly disagree with that.
    --
    -- Told rather than silently zeroed. The relic hooks are gagged inside ctx.restore and simply pay
    -- nothing, which is right for a passive that fires on its own -- but this is a button the player
    -- deliberately pressed, and a rest that plays its whole reveal animation over four bars that do not
    -- move is the game claiming to have done something it did not. Say why, and leave the stop
    -- unspent so the other two choices are still there to take.
    local rules = Relic.resolvedRules(game.relicState)
    if rules and rules.noRecovery then
        game:pushToast("The tithe is unpaid -- the company recovers nothing")
        game.activePanel = nil
        return
    end
    -- Snapshot each shown member's injury BEFORE the heal: the reveal animates from it, and once
    -- Player.camp runs the live stat has already moved, so this is the only place the "before" exists.
    -- The whole roster marches, so the whole roster is healed and shown.
    local shown = game.player.roster or {}
    local entries = {}
    for _, char in ipairs(shown) do
        local hp = char.stats and char.stats.health
        if type(hp) == "table" then
            entries[#entries + 1] = { char = char, from = hp.current or hp.max, max = hp.max or 0 }
        end
    end
    -- RESTING WELL pays and heals in full (Player.restWell); a plain rest heals half, free.
    if wellPrice then
        if not Player.restWell(game.player, Descent.depth(game.descent)) then
            game:pushToast("Not enough gold to rest well")
            game.activePanel = nil
            return
        end
    else
        Player.camp(game.player)
    end
    -- ...and the "after", read back off the same live stat the camp just moved. Taken here rather than
    -- computed from CAMP_SHARE so the bar cannot disagree with the roster: an injury cap, a rounding rule
    -- or a later change to what a camp restores all land on this line for free.
    for _, e in ipairs(entries) do
        local hp = e.char.stats and e.char.stats.health
        e.to = (type(hp) == "table" and hp.current) or e.max
    end
    if #entries > 0 then
        game.activePanel = RestReveal.new({
            entries = entries,
            onDone = function() game.activePanel = nil end,
        })
    else
        game.activePanel = nil
    end
end

-- BIND (a rest's fourth choice, and only offered when there is something to bind): set one injury off
-- every body carrying one (models/injury.lua's Injury.mend).
--
-- IT IS THE ONLY BONE-SETTING BELOW GROUND, and it has to be a choice rather than a service. The Inn
-- did this at a counter for coin, and the price landed only ever on the player who had needed it -- so
-- the building went and the injury became a condition of the expedition instead, ended free by the walk
-- home. What that leaves is a company that is worse for the rest of a dive it may not want to abandon,
-- and this is the answer to that: spend the camp on the bandage and you do not get the whetstone, the
-- map or the refill.
--
-- IT GIVES BACK THE CEILING, NOT THE HEALTH, and the distinction is the whole reason it sits beside
-- Heal rather than replacing it. An injury RESERVES a slice of the pool (Combat.unreservedMax reads the
-- share Injury.stamp writes); binding hands the slice back, and what is standing in it is whatever the
-- body already had. So the dark band on the party strip retreats and the bar does not rise -- you have
-- room again, and filling it is a different stop. Anything else would make this strictly better than
-- Heal and collapse a four-way weigh into a one-way one.
--
-- WHICH IS ALSO WHY THERE IS NO REVEAL PANEL. restHeal's animates each bar from where the fights left
-- it to where the camp put it, and this moves no bar at all; playing that reveal over four still bars
-- would be the game claiming to have done something it did not (the same reason the unpaid tithe below
-- refuses to play it). A toast naming who was bound is the honest report.
function game:restBind()
    if not game.player then return end
    local mended = Injury.mend(game.player, 1)
    -- Named off the roster rather than by id, for the same reason the injury toasts are: a companion's
    -- name can be the one the player typed at creation, and an id is not a person.
    local byId = {}
    for _, char in ipairs(game.player.roster or {}) do byId[char.id] = char end
    local names = {}
    for _, id in ipairs(mended) do
        local char = byId[id]
        names[#names + 1] = (char and char.name) or "Someone"
    end
    if #names > 0 then
        game:pushToast("You bind " .. table.concat(names, ", "))
    else
        -- Reachable only if the ledger emptied between the panel opening and this firing, which nothing
        -- on this screen can do. Said rather than passed over in silence, because a stop the player
        -- spent that reports nothing is indistinguishable from a bug.
        game:pushToast("There is nothing left to bind")
    end
    game.activePanel = nil
end

-- STUDY: lift the fog off the objective and every Reliquary on the board, so the run's back half can be
-- planned around the boss and a looting route toward the caches. Reuses the grid's own reveal, the same
-- one Gyeom's Ledger and the Cartographer's Eye relic use. It WAS a rest's third choice and is not any
-- more (ui/panels/rest_choice.lua says why); the Crossroads dilemmas still reach it as `ctx.reveal`.
function game:restStudy()
    local grid = game.grid
    if not grid then return end
    -- STUDYING THE GROUND FINDS ITS DOORS. This is what a Study is for and it had nothing to find until
    -- there were secrets to find -- a whole board's worth at once, which is what makes the Rest's third
    -- option worth taking over a heal on a floor the company has half-walked. Done first, so the reveal
    -- passes below light the ground the doors just opened.
    if grid.findSecrets then
        local opened = 0
        for y = 1, grid.rows do
            for x = 1, grid.cols do
                if grid.cells[y][x].secret then
                    grid.cells[y][x].secret = nil
                    opened = opened + 1
                end
            end
        end
        if opened > 0 then
            game:pushToast(opened == 1 and "A door you had walked past."
                or (opened .. " doors you had walked past."))
        end
    end
    if grid.objective then grid:reveal(grid.objective.x, grid.objective.y, 1) end
    for y = 1, grid.rows do
        for x = 1, grid.cols do
            local e = grid.cells[y][x].encounter
            if e and e.kind == "relic_cache" then grid:reveal(x, y, 1) end
        end
    end
end

-- WATCH THE ORDER (the Watering Hole's third choice, data/encounters/encounter_the_watering_hole.lua): lift
-- the fog off every elite still standing on this floor. For this trip only -- Descent.reseatElites deals
-- them onto fresh tiles on the next -- which is what reading who drinks first is worth. Returns how many.
function game:revealElites()
    local grid = game.grid
    if not grid then return 0 end
    local n = 0
    for y = 1, grid.rows do
        for x = 1, grid.cols do
            local cell = grid.cells[y][x]
            local e = cell.encounter
            if e and e.kind == "elite" and not cell.cleared then
                grid:reveal(x, y, 1)
                n = n + 1
            end
        end
    end
    return n
end

-- RIDE THE FERRY (Lust's stop, data/encounters/encounter_the_ferry.lua): carry the company to ground it has
-- not walked, somewhere far off on this floor, and it does not choose where. The Translation's move pointed
-- the other way -- that one lands only on SEEN ground so a company is never dropped blind; this one lands
-- only on UNSEEN ground, because not knowing where the boat puts you in is the whole of what it costs. Never
-- onto a stop: the boat lands you beside what is there, not in it. Relaxes the distance a step at a time,
-- as the Translation does. Returns whether it moved them.
function game:ferry()
    local grid, map = game.grid, game.map
    if not (grid and map) then return false end
    local fromX, fromY = map.px, map.py
    local cands = {}
    local want = Descent.translationMin(grid)
    while #cands == 0 and want >= 1 do
        for y = 1, grid.rows do
            for x = 1, grid.cols do
                local c = grid.cells[y][x]
                -- ...and never into a room the floor is still hiding (a secret, a vault, a gated cell):
                -- the boat lands on open ground.
                if not c.seen and grid:typeWalkable(c.tile) and not c.encounter
                    and not c.secret and not c.vault and not c.gate
                    and not (grid.isHidden and grid:isHidden(c))
                    and (math.abs(x - fromX) + math.abs(y - fromY)) >= want then
                    cands[#cands + 1] = c
                end
            end
        end
        want = want - 1
    end
    if #cands == 0 then return false end
    local to = cands[math.random(#cands)]
    map.px, map.py = to.x, to.y
    map.slidePrevX, map.slidePrevY = to.x, to.y
    map:updateCamera()
    map:snapCamera()
    game:applyVision()
    game:pushToast("The boat puts you in somewhere you have not been.")
    return true
end

-- Apply the outcome of the generic non-combat modal once the player confirms it. Every stop the board
-- can deal has a panel of its own now (see openEncounter) -- the waystation was the last one routed
-- here and it is gone -- so this is reached only by a kind that has grown no branch yet, and it hands
-- over nothing mechanical.
function game:resolveNonCombat(cell)
    local enc = cell.encounter
    if enc.kind == "rest" then game:restHeal() end -- back-compat: any path still routing rest here heals

end

-- A QUEST'S DOOR, and a descent can no longer come through it.
--
-- There was a branch here that read `if game.descent then endDescent("left", ...)` -- walking away from
-- a descent ended the run where it stood, discarding the floor stack. It was written while that was the
-- mode's only voluntary exit; the ascent stair is that now, and it PAUSES a run rather than ending one.
-- Deleted rather than left unreachable behind the vanished Back button, because a dead branch whose one
-- act is to throw away fifteen floors is a trap for whoever wires the next exit into here.
--
-- The two endings a descent still has are the Hollow Crown (endDescent "won", which does close the run)
-- and a wipe (onLoss, which keeps it and wakes the company in the city).
local function toHub()
    -- WALKING OUT IS FREE, and this is the line that says so. It used to void the run exactly as a
    -- wipe does -- the two differed only in how the player got there -- which made the objective the
    -- only exit that banked anything. It is the other way round now: the company comes home with
    -- everything it found, and the only thing the day cost is the day.
    --
    -- That is what puts the decision back where it belongs. "Do I take one more spur" is a bet against
    -- the FIGHT rather than against the walk home, and the answer changes with how much you are
    -- already carrying.
    if game.player and game.player.activeRun then
        -- THE DAY IS BANKED ON THE WAY OUT. The ore in the caches used to be paid in by whichever
        -- objective was cleared, which meant walking out with a full pack and nothing to show for it --
        -- the exact opposite of the line above. It banks here instead, alongside the supper being
        -- eaten, so a day spent entirely on foraging comes home with what it carried.
        game:bankHaul()
        clearRun()
        Player.save()
    end
    State.switch(require("states.hub"))
end

-- Back / Esc / pad-Back. Walking out of a QUEST is free now -- the company goes home with everything
-- it picked up and the only thing spent is the day -- so there is nothing to warn about and nothing to
-- ask. It just leaves.
--
-- A DESCENT NEVER REACHES THIS. It used to, and the prompt that stood here ("Give Up the Descent?")
-- was the mode's only voluntary end -- from back when there was no climbing out of one. There is now:
-- the ascent stair, which keeps the floor stack instead of throwing it away, so the give-up ended a run
-- the stair would have paused. The button is gone with it (see backVisible), and this is a quest's
-- door only.
local function leaveQuest()
    toHub()
end

-- ---------------------------------------------------------------------------
-- The battle, hosted rather than switched to
-- ---------------------------------------------------------------------------
--
-- A fight runs INSIDE this state (see the launch in openEncounter). While `game.battle` is set it owns
-- update, draw and every input; the map is still here underneath, still holding the chamber the company
-- walked into, and the moment the fight resolves its callback clears this field and the map has the
-- screen back without a state change, an `enter`, or a frame of black.
--
-- One forwarding rule, applied the same way in every callback below rather than a dispatch table: a
-- table would have to be kept in step with LOVE's callback list by hand, and the list is the one thing
-- main.lua already enumerates.
local function battling() return game.battle ~= nil end

-- THE FIGHT ASKS FOR THE SCREEN'S SPACE, because on a handheld the fight IS the screen.
--
-- Which logical space a screen is laid out in is decided ONCE, at State.switch, off the state's own
-- `handheldSpace` flag (states/init.lua -> Scale.allowHandheldSpace). A hosted fight never switches,
-- so the flag answering for it was this state's -- and this state does not have one. On a phone that
-- put every overworld fight in the 1280x720 desktop space, letterboxed to a third of the glass, while
-- the same fight reached by a real switch (the prologue's village stop) came out right. The opt-in
-- has to follow whatever OWNS the screen rather than whichever table happens to be State.current,
-- which is the cursorKind miss below wearing different clothes.
--
-- THE OVERWORLD ITSELF STILL DOES NOT CLAIM IT. Its grid runs off the bottom of a 450-tall space and
-- takes the button row with it; that screen wants a layout pass of its own before it is given one
-- (states/battle.lua's header carries the rule: every screen is looked at in the short space first).
-- So the space is BORROWED for the length of the fight and handed straight back. What makes that
-- possible is that this screen stops drawing entirely while a fight is up (game.draw) -- which it does
-- for its own reason, so that a fight is one screen however it was entered.
--
-- It only ASKS. scale.lua grants the short space on a small device and nowhere else (Scale.handheld),
-- so a desktop window sees nothing change.
function game.useHandheldSpace(on)
    if Scale.allowHandheldSpace == on then return end
    Scale.allowHandheldSpace = on
    -- Guarded exactly as State.switch's own re-fit is: there is no window to measure under the
    -- headless suite.
    if love.graphics and Scale.windowW then
        Scale.resize(love.graphics.getDimensions())
    end
end

-- The fight is over: the map has input again (it never stopped being the state), and its space comes
-- back with it. A function rather than a bare `game.battle = nil` at each of the seven exits, because
-- the space has to return on the SAME beat the fight ends -- a win can be handed over from inside
-- battle.update (the overruled fade-out), and one frame of the map drawn in the fight's space is one
-- frame of clipped grid.
function game.endFight()
    game.battle = nil
    game.useHandheldSpace(false)
    -- ...and the board re-aimed in it, on this same beat: three exits step the token back off the
    -- marker (OverworldMap:retreatFromEncounter) BEFORE calling this, which centred the board in the
    -- fight's space. The map catches that itself on its next update; this closes the frame before it.
    if game.map and game.map.updateCamera then game.map:updateCamera() end
end

function game.update(dt)
    if battling() then return game.battle.update(dt) end
    -- Ability toasts fade regardless of whether a panel is open (they were pushed as the player
    -- returned from a fight, and should keep counting down while they read the result).
    if game.bark_ then
        game.bark_.t = game.bark_.t - dt
        if game.bark_.t <= 0 then game.bark_ = nil end
    end
    if game.toasts then
        for i = #game.toasts, 1, -1 do
            local toast = game.toasts[i]
            toast.t = toast.t - dt
            if toast.t <= 0 then table.remove(game.toasts, i) end
        end
    end
    if game.activePanel then
        if game.activePanel.update then game.activePanel:update(dt) end
    else
        -- A panel just closed. The Loadout is the one that can re-kit the company mid-run, and gear is
        -- what the muster ruler is made of -- so re-rate here and the markers answer to the
        -- weapon that was just handed over before the player has taken a step.
        --
        -- The fog is re-read on the same beat and for the same reason: a torch reaches the company
        -- through a panel every time (a chest's loot reveal, a merchant, the Loadout's own grid), so
        -- this is the one seam every light passes through on its way into a pack.
        if game.panelWasOpen then game:refreshMuster(); game:applyVision() end
        game.map.locked = mapHeld()
        game.map:update(dt)
    end
    game.panelWasOpen = game.activePanel ~= nil
end

function game.draw()
    -- WHILE A FIGHT IS UP, THIS SCREEN STANDS DOWN. Not dimmed and not scrimmed: not drawn.
    --
    -- The floor used to stay visible behind the board -- the room the company walked into, its doors,
    -- the plan of the level -- with the fight washing over it rather than covering it (the old
    -- battle.hosted). What that bought was continuity; what it cost was a fight that looked like a
    -- different screen depending on how it was reached, which is the opposite of what a screen the
    -- player learns once should do. Every other way into a fight -- the prologue's stops, the draft,
    -- the duel, the menu's mock board -- draws it on its own ground, and now so does this one.
    --
    -- It is also what lets the fight BORROW this screen's space (game.useHandheldSpace). The overworld
    -- has not been laid out for a 450-tall space and would draw its grid off the bottom edge of one;
    -- not drawing it at all is the difference between lending the space and needing that pass first.
    --
    -- The coaching goes with it. Every step out here is pinned to a piece of THIS screen -- the party
    -- token, the party strip, the Items button -- and a bubble pointing at furniture that is not drawn
    -- is an arrow into nothing. The fight brings coaching of its own (battle.drawCoach).
    if not battling() then
        love.graphics.setColor(0.05, 0.05, 0.07)
        love.graphics.rectangle("fill", 0, 0, Scale.WIDTH, Scale.HEIGHT)
        game.map:draw()
    end

    -- The fight owns the screen from here: its HUD answers for everything this state's would have.
    if battling() then
        game.battle.draw()
        return
    end

    -- A FULL-STAGED CONVERSATION OWNS THIS SCREEN'S CORNER, so the HUD stands down while one plays.
    -- The overlay is modal (main.lua routes every event to it and freezes the state behind it), it
    -- dims the whole screen and stands bottom-anchored portraits over it, and it prints the scene
    -- title top-left -- which is where the button row sits and directly on top of the party strip
    -- under it. A row of buttons nobody can press, showing through the dim with a title lying across
    -- them, is two screens claiming the same pixels.
    --
    -- The compact `overScene` staging is the opposite bargain and keeps the HUD: it barely dims, it
    -- drops the busts, and it already suppresses its own title for exactly this reason (ui/dialogue
    -- .lua) -- a fight mid-turn is the thing being talked about and has to stay readable. Either the
    -- scene owns that corner or the host does, and the staging is what says which.
    local sceneCovers = false
    do
        local scene = require("models.conversation").active
        sceneCovers = scene ~= nil and not scene.overScene
    end

    if not sceneCovers then game.drawHud() end

    if game.activePanel then
        game.activePanel:draw()
    end

    -- The coach bubble sits on TOP of everything, including an open panel: the equip step points at
    -- the stash inside the Loadout screen. It stands down under a full-staged scene for the same
    -- reason the HUD does -- several of its steps anchor to the very rects the title is standing on,
    -- and all of them point at a control the scene has frozen.
    if sceneCovers then return end
    game.drawCoach()
    game.drawBark()
end

-- ---------------------------------------------------------------------------
-- Barks: a companion's one line, over the token, gone on its own
-- ---------------------------------------------------------------------------
--
-- NOT A SCENE AND NOT A TOAST. A scene stops the walk for a click, which is the wrong weight for a
-- remark repeated every time a tile is stepped on; a toast is the interface talking, in the corner, with
-- nobody's name on it. A bark is somebody in the company saying a line where the company is standing.
-- The words live in a bag (data/conversations/tutorial/conversation_tutorial_barks.lua), by id.
local BARKS = "conversation_tutorial_barks"
local BARK_SECONDS = 3.5

function game:bark(id)
    local node = hintNode(BARKS, id)
    if not node then return end
    local who = require("models.conversation").speaker(node[1])
    game.bark_ = { text = (who and who.name and (who.name .. ": ") or "") .. Locale.text(BARKS, node),
                   t = BARK_SECONDS }
end

function game.drawBark()
    local b = game.bark_
    if not (b and game.map and not game.activePanel) then return end
    CoachBubble.draw(b.text, game.map:tokenRect(), { prefer = "above", bounds = coachBounds() })
end

-- The gold coach bubble, pinned to whatever the current step is about. Three of the four steps are the
-- prologue's flight leg and draw nowhere else; the fourth ("injury") is the campaign's, and fires once
-- ever, on the first body carried out of a fight (game:inflictInjuries).
function game.drawCoach()
    local step = game.coach
    if not step then return end
    -- The first injury, named on the row of the body that took it. Held off while a panel is open for
    -- the same reason the move hint is: the strip it is pointing at is behind that panel, so a bubble
    -- drawn over the top would be an arrow into a menu. Nothing spends it -- it waits (game:onArrive).
    if (step == "injury" or step == "injury_badge") and not game.activePanel then
        local anchor = PartyStatus.rowRect(game.player, game.coachChar, STRIP_X, STRIP_Y)
        -- ONE BRANCH, TWO LINES. Both are pinned to the same row of the same strip and spent by the
        -- same step (the walk-on above), so splitting them into two near-identical blocks would be two
        -- places to keep one behaviour. What differs is the sentence.
        local node = hintNode("conversation_tutorial_injury",
            step == "injury_badge" and "badge_hint" or "injury_hint")
        if anchor and node then
            CoachBubble.draw(Locale.text("conversation_tutorial_injury", node), anchor,
                { prefer = "right", bounds = coachBounds() })
        end
        return
    end

    if step == "move" and not game.activePanel then
        local node = hintNode("conversation_tutorial_flight", moveHintId())
        CoachBubble.draw(Locale.text("conversation_tutorial_flight", node), game.map:tokenRect(),
            { prefer = "above", bounds = coachBounds() })
    elseif step == "loadout" and not game.activePanel and game.itemsVisible then
        local node = hintNode("conversation_tutorial_flight", "loadout_hint")
        -- The Items button lives in the top HUD strip, above coachBounds(); give this one bubble a
        -- bounds that reaches up to the button so it can sit directly BELOW it, tail pointing up.
        -- The LIVE rect, not the authored lane: the flight tutorial hides Back, so Items sits in the
        -- first slot there and a bubble anchored on the old constant would point at empty air.
        local anchor = itemsRect()
        local belowBounds = { x = 20, y = anchor.y,
            w = Scale.WIDTH - 40, h = Scale.HEIGHT - anchor.y - 44 }
        -- ...and BELOW is now directly on top of the party strip, which draws on this leg too. The
        -- strip is handed over as something to avoid rather than a re-picked side: the bubble takes
        -- the flank beside the button when the corner is occupied, and `prefer` still decides it on
        -- an empty corner (a company of one leaves room under the button).
        local strip = { x = STRIP_X - 6, y = STRIP_Y - 6, w = 218,
            h = PartyStatus.stripHeight(#(game.player and game.player.roster or {})) }
        -- THE ONE STEP THAT IS ALSO A DOOR IS THE ONE STEP THAT DIMS. The road is held shut here
        -- (mapHeld) until the button is pressed, and a map that has stopped answering while still
        -- drawn at full brightness reads as a game that hung. Pushing everything but the button back
        -- says the same thing in light that the hold says in input: there is one live control on this
        -- screen, and the bubble is pointing at it. Every other coach step out here leaves the board
        -- playable, so none of them earns a scrim.
        CoachBubble.dim(anchor)
        CoachBubble.draw(Locale.text("conversation_tutorial_flight", node), anchor,
            { prefer = "below", key = loadoutKey(), bounds = belowBounds, avoid = { strip } })
    elseif step == "equip" and game.activePanel and game.activePanel.coachAnchor then
        local anchor = game.activePanel:coachAnchor()
        if anchor then
            local node = hintNode("conversation_tutorial_flight", "equip_hint")
            local text, key = Locale.coachLine("conversation_tutorial_flight", node)
            CoachBubble.draw(text, anchor, { prefer = "above", key = key, bounds = coachBounds() })
        end
    end
end

-- The line at the top of the board. A ground and a day for a campaign trip; a scripted or descent leg
-- keeps naming itself, because those are one authored place and the day means nothing to them.
function game:runTitle()
    local name = (game.quest and game.quest.name) or "Quest"
    if not (game.quest and game.quest.trip) then return name end
    return name .. "  ·  floor " .. tostring(game.depth or 1)
end

-- THE CHECKLIST: what the houses have posted on this ground, and what is still standing.
--
-- Top-left, starting below the Back / Items / Use row, which owns the first 52 pixels. A cleared line
-- keeps its exact place and greys out rather than dropping off: a list that re-flows as you tick it
-- makes you re-find your place every time, and what you did NOT take is the information -- it is read
-- against what you did.
--
-- Drawn for a trip carrying ANY work at all, one row included. It used to want two, because a row was
-- the quest's title and a ground with one quest already had that title over the map -- the same words
-- twice. A row states the WORK now, which the title never did, so a single piece of work is exactly the
-- case that needs the line: the header says where the company is, and this says what it came to do.
--
-- It sits UNDER the party strip rather than above it, which is the top-left corner's other tenant. The
-- strip is read every time a fight is weighed up and this is read once a spur; the one consulted more
-- keeps the corner.
function game:checklistTop()
    -- ...and under the relic tray, which sits between the two (drawHud). Zero while nothing is held.
    local tray = RelicStrip.height(#Relic.held(game.relicState))
    return STRIP_Y + PartyStatus.stripHeight(#(game.player and game.player.roster or {})) + 8
        + (tray > 0 and tray + 6 or 0)
end

-- A ROW IS A SENTENCE NOW, so it is allowed to wrap. It used to be a title, which always fitted on one
-- line at any width worth giving it; "Defeat the crew that took the crate, keep Reagent alive" only just
-- does, and the half a single line would have cut is the `protect` clause -- the loss condition, the one
-- part of the row a player must not miss. Two lines is the cap: past that the column is a paragraph
-- sitting on the board, and nothing in the data reaches even the second line by much.
local CHECKLIST_W = 330    -- the text column, right of the tick box
local CHECKLIST_LINE = 20
local CHECKLIST_MAX_LINES = 2
-- The row's two marks, left of the sentence and in the order they are read: DID I DO IT (the tick box,
-- x + 1, ten pixels) and WHOSE IS IT (the house's mark, ui/vendor_icons.lua). The house sits second
-- because the box is the thing scanned down the column; the mark is looked at once, when the row is
-- being weighed against the other rows.
local CHECKLIST_MARK_X = 16
local CHECKLIST_MARK = 14
local CHECKLIST_TEXT_X = CHECKLIST_MARK_X + CHECKLIST_MARK + 6
local CHECKLIST_DONE = { 0.45, 0.48, 0.44 } -- a row already ticked: greyed, and it keeps its place

local function checklistLines(text)
    local _, lines = hudFont:getWrap(text, CHECKLIST_W)
    if #lines == 0 then return { text } end
    if #lines > CHECKLIST_MAX_LINES then
        local kept = {}
        for i = 1, CHECKLIST_MAX_LINES - 1 do kept[i] = lines[i] end
        -- Everything that did not fit, folded back onto the last line and trimmed there, so the row ends
        -- in an ellipsis rather than stopping mid-clause with no sign that it was cut.
        local tail = lines[CHECKLIST_MAX_LINES]
        for i = CHECKLIST_MAX_LINES + 1, #lines do tail = tail .. " " .. lines[i] end
        kept[CHECKLIST_MAX_LINES] = Theme.ellipsize(tail, hudFont, CHECKLIST_W)
        lines = kept
    end
    return lines
end

-- ...which makes the block's height a question about the text rather than about the row count.
function game:checklistHeight()
    local rows = game:worklist()
    if #rows == 0 then return 0 end
    local h = 6
    for _, row in ipairs(rows) do
        h = h + #checklistLines(row.work or row.name) * CHECKLIST_LINE
    end
    return h
end

function game:drawChecklist()
    local rows = game:worklist()
    if #rows == 0 then return end

    love.graphics.setFont(hudFont)
    local x, y = 16, game:checklistTop()
    for _, row in ipairs(rows) do
        -- The row's colour, held rather than merely set: the house mark below paints in it and then
        -- shades its own detail off it, so the sentence has to be able to get it back.
        local c = row.done and CHECKLIST_DONE or Theme.ink
        love.graphics.setColor(c)
        -- The box is what makes this a list of work rather than a caption, so it is drawn as a box
        -- rather than typed as a character -- a glyph would depend on the font having it. It sits on the
        -- row's FIRST line; a wrapped continuation is indented under the text, not under the box.
        love.graphics.rectangle("line", x + 1, y + 4, 10, 10)
        if row.done then
            love.graphics.line(x + 3, y + 9, x + 6, y + 12)
            love.graphics.line(x + 6, y + 12, x + 10, y + 6)
        end
        -- ...and between the box and the sentence, the HOUSE that posted this row, as the same mark
        -- standing on its tile out on the board (ui/vendor_icons.lua). This is the legend: the mark is
        -- unreadable on a 32px tile until it has been met once beside the words, and this row is the
        -- only place on the whole map screen where the work is spelled out. Unsponsored work simply
        -- leaves the slot empty rather than shuffling the column: two indents in one list would read as
        -- two kinds of row.
        --
        -- IN THE HOUSE'S OWN COLOUR, which is the half of the marker that reads from across the board --
        -- the shape settles which house, the hue is what carried you to the tile in the first place. A
        -- legend that taught only the shape would leave the player learning the louder signal by trial.
        -- A TICKED ROW gives the colour up and greys with the rest of the row: the house is a thing to
        -- go and do, and work already done should not go on being the brightest thing on the screen.
        local hr, hg, hb = VendorIcons.color(row.sponsor)
        if row.done or not hr then hr, hg, hb = c[1], c[2], c[3] end
        VendorIcons.draw(row.sponsor, x + CHECKLIST_MARK_X, y + 3, CHECKLIST_MARK, CHECKLIST_MARK,
            hr, hg, hb)
        love.graphics.setColor(c)
        -- The work, not the title (game:worklist).
        for _, line in ipairs(checklistLines(row.work or row.name)) do
            love.graphics.print(line, x + CHECKLIST_TEXT_X, y)
            y = y + CHECKLIST_LINE
        end
    end
    love.graphics.setColor(1, 1, 1)
end

-- One button of the row, at the lane it actually occupies this frame (see BUTTON_ROW).
local function drawRowButton(rect, label)
    love.graphics.setColor(0.20, 0.23, 0.32)
    love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, 6, 6)
    love.graphics.setColor(0.5, 0.55, 0.7)
    love.graphics.rectangle("line", rect.x, rect.y, rect.w, rect.h, 6, 6)
    love.graphics.setColor(0.95, 0.95, 0.95)
    love.graphics.setFont(hudFont)
    love.graphics.printf(label, rect.x, rect.y + rect.h / 2 - 8, rect.w, "center")
end

function game.drawHud()
    -- Back button. Hidden during the flight tutorial, and absent from a descent entirely (backVisible).
    if backVisible() then drawRowButton(backRect(), "Back") end

    -- Items button. Hidden on the flight tutorial until the first chest is opened (game.itemsVisible),
    -- so the Loadout panel is introduced only once there is loot to arrange.
    -- "PARTY", NOT "ITEMS". The button opens ui/panels/party.lua, whose tabs are the loadout, the
    -- rule list and the class ladder -- the grid is one of four things behind it, and the only one
    -- the old label named. It mattered once the Champion started pointing a lesson at this control
    -- for a reason that has nothing to do with items.
    if game.itemsVisible then drawRowButton(itemsRect(), "Party") end

    -- Potions button (drink a draught), beside Items. Same visibility gate save for the flight tutorial.
    if useVisible() then drawRowButton(useRect(), "Potions") end

    -- The Rift Mule: "Send Mule" while it is here, the fights left while it is up top.
    if game.muleVisible() then
        local away = require("models.send_up").muleAway(game.player)
        drawRowButton(game.muleRect(), away > 0 and ("Mule: " .. away) or "Send Mule")
    end

    -- Always-on party HP/mana strip: the run's attrition, legible while routing (models/player.lua).
    -- Pass the mouse (logical space) so the per-companion ability badge shows its tooltip on hover.
    local mx, my
    if InputMode.isMouse() then mx, my = Scale.toGame(love.mouse.getPosition()) end
    PartyStatus.drawStrip(game.player, STRIP_X, STRIP_Y, mx, my, game.abilityState)
    -- THE RELIC TRAY, directly under the vitals rather than in the opposite corner. Both readouts
    -- answer the same question -- how is this trip doing -- and a pile parked across the screen from
    -- the company carrying it is a pile the player checks once and then forgets while routing. Back
    -- with the relics (2026-10-24); it draws nothing, and takes no room, while the company holds none.
    RelicStrip.draw(game.relicState, STRIP_X,
        STRIP_Y + PartyStatus.stripHeight(#((game.player and game.player.roster) or {})) + 6, mx, my)

    -- "CARRIED THIS RUN" STOOD HERE, and it is deleted. It named the stake in a bet -- what an
    -- expedition had accrued and would hand back by dying -- and the bet is gone: a wipe takes
    -- nothing material now (the wipe branch above), so every find, every ingot and every coin was
    -- already the player's the moment it landed. What was left was a second, quieter count of the
    -- stash sitting beside the purse and claiming to be provisional.
    --
    -- WHAT STILL ASKS THE QUESTION asks it where it is still a question: the stair's own card, which
    -- quotes the haul because the toll takes a share of it, and the way-out prompt, which names what
    -- climbs out with the company (game:haulPhrase). Both are read at a decision. This was read at
    -- all times and fed none.
    local x = Scale.WIDTH - 16
    local y = 60
    love.graphics.setFont(hudFont)

    -- THE RUN'S PURSE (models/scrip.lua), between the haul and the mule -- which is where it belongs
    -- in the reading as well as on the screen: the haul is what goes home, the mule is what will
    -- carry it, and this is the one number that does neither.
    --
    -- IT DRAWS ON AN EMPTY PURSE, which is the rule a spending LIMIT follows rather than the one a
    -- ledger does: a limit is most worth stating at the moment it is binding, and a player standing
    -- in front of a Merchant with nothing needs to be told that before they open it, not after.
    --
    -- A BANKED RESOURCE SHOWS ITS COUNT: this is the only place the purse is legible outside the two
    -- panels that spend it, and money the player cannot see between stops is money they cannot plan
    -- around.
    --
    -- IT SAYS GOLD NOW. It said Scrip while a descent had a purse of its own; there is one purse
    -- (models/spoils.lua) and what is spent at the Merchant is the same coin the Forge bills.
    if game.descent then
        local purse = (game.player and game.player.gold) or 0
        love.graphics.setColor(Theme.muted)
        love.graphics.printf("Gold", x - 240, y, 240, "right")
        love.graphics.setColor(purse > 0 and Theme.accentAmber or Theme.muted)
        love.graphics.printf(purse .. "", x - 240, y + 18, 240, "right")
        love.graphics.setColor(1, 1, 1)
        y = y + 44
    end

    -- WHAT THE COMPANY IS CARRYING: a count of the bag, and what a wipe would cost.
    --
    -- THE BAG HAS NO BOTTOM (2026-11-24), so this states a stake rather than a limit: everything in it
    -- is lost on a wipe (Descent.wipe) unless the hoist or the mule sends it up first (models/send_up.lua).
    -- It counts the BAG and not the haul (Descent.carried, not Descent.found) because the bag is what
    -- the wipe empties. It was "Carrying n / max" while the bag had a ceiling.
    if game.descent then
        love.graphics.setColor(Theme.muted)
        love.graphics.printf("Carrying", x - 240, y, 240, "right")
        love.graphics.printf(tostring(Descent.carried(game.player)), x - 240, y + 18, 240, "right")
        love.graphics.setColor(1, 1, 1)
        y = y + 44
    end

    -- Companion-ability toasts, stacked just under the party strip so ability feedback groups with the
    -- party it comes from. Newest on top; each fades over its life.
    if game.toasts and #game.toasts > 0 then
        love.graphics.setFont(hudFont)
        -- Under the checklist when there is one, so a toast never lands on top of the day's work list.
        local baseY = game:checklistTop() + game:checklistHeight()
        for i, toast in ipairs(game.toasts) do
            local a = math.min(1, toast.t / 0.6) -- fade out over the last 0.6s
            -- A PLATE UNDER EACH LINE, so a long one does not print bare over the board. Panel stock
            -- with the quiet frame, fading with the text; one pixel short of the 20px pitch so two
            -- stacked toasts read as two plates rather than one block.
            Theme.set(Theme.panel, 0.92 * a)
            love.graphics.rectangle("fill", 12, baseY + (i - 1) * 20, hudFont:getWidth(toast.text) + 12, 19, 3, 3)
            Theme.set(Theme.frame, 0.8 * a)
            love.graphics.rectangle("line", 12, baseY + (i - 1) * 20, hudFont:getWidth(toast.text) + 12, 19, 3, 3)
            love.graphics.setColor(0.85, 0.9, 0.7, a)
            love.graphics.print(toast.text, 18, baseY + (i - 1) * 20)
        end
        love.graphics.setColor(1, 1, 1)
    end

    -- WHERE THE COMPANY IS AND WHAT DAY IT IS. The run used to be named after a quest, which was right
    -- while it was one; a day on the tundra can carry three of them and picking one of the three to
    -- print would be arbitrary. The ground is what is true of the whole run, and the checklist below
    -- says which pieces of work are standing on it.
    love.graphics.setFont(titleFont)
    love.graphics.setColor(0.95, 0.85, 0.55)
    love.graphics.printf(game:runTitle(), 0, 20, Scale.WIDTH, "center")

    game:drawChecklist()

    -- Keys held (only shown when the map has locks).
    local total = #game.grid.keyIds
    if total > 0 then
        local held = 0
        for _ in pairs(game.map.keysHeld) do held = held + 1 end
        love.graphics.setFont(hudFont)
        love.graphics.setColor(0.95, 0.85, 0.35)
        love.graphics.printf("Keys: " .. held .. " / " .. total, 0, 52, Scale.WIDTH, "center")
    end

    -- THE STOP YOU ARE WEIGHING UP, as a card in the bottom-left (ui/encounter_tooltip.lua).
    --
    -- The marker is the at-a-glance read across the whole board; this is the exact one, for the moment
    -- you are actually deciding. It is the FIGHT'S hover card on this screen -- same widget, same
    -- corner, same width as states/battle.lua's tile readout -- so "what is under the pointer" has one
    -- shape in this game rather than three.
    --
    -- A CENTRED LINE STOOD HERE and this replaced it, which is a widening rather than a move. That line
    -- named a fight and a house's errand -- two of the twenty-two kinds of mark this board draws -- and
    -- went silent over the other twenty: the cold forge, the weeping stone, the three hazards that share
    -- one colour on purpose, both ways off the floor. A board whose whole vocabulary is a hue and a
    -- fourteen-pixel mark, with nothing anywhere putting either beside a word, can only be learned by
    -- walking onto things. Everything the line said is a row in the card, off the same two functions.
    --
    -- Fed by :hoveredStop, which answers with the pointer for a mouse and with the adjacent tile for a
    -- pad -- the same two answers the line was fed by, for the same reason (there is no cursor out here
    -- to hover with). The three figures are computed HERE and handed in: the widget must not reach for
    -- the run state to recompute a salvage list, or the card and the win could disagree.
    local stop = game.map:hoveredStop()
    if stop then
        local enc = stop.encounter
        local bonus
        local def = enc.questId and Quest.defs[enc.questId]
        if def and (def.rewardGold or 0) > 0 and not Errand.failedOnce(game.player, enc.questId) then
            bonus = def.rewardGold
        end
        EncounterTooltip.draw(stop, {
            band = game:musterBand(stop),
            payout = game:payoutPhrase(enc),
            bonus = bonus,
        }, mx, my)
    end

    love.graphics.setFont(hudFont)
    love.graphics.setColor(0.55, 0.6, 0.7)
    -- Show the glyphs for the device last used: pad buttons only in gamepad mode, keyboard/mouse
    -- otherwise. The items key only appears once the Loadout button itself does.
    local items = game.itemsVisible and (InputMode.isGamepad() and "Y: party      " or "I: party      ") or ""
    local use = useVisible() and (InputMode.isGamepad() and "X: potions      " or "U: potions      ") or ""
    -- ...and the mule, once found (game.muleVisible). Appended to `use` so the two lines below carry it.
    if game.muleVisible() then use = use .. (InputMode.isGamepad() and "LB: mule      " or "M: mule      ") end
    -- The "back to hub" hint is dropped alongside the button itself -- during the flight tutorial, and
    -- on every floor of a descent, which has no Back button any more (see backVisible). It read
    -- "Esc: end run" down there, which was true and was the problem: one keystroke, on the key every
    -- other screen uses to close a panel, discarding the whole floor stack.
    local back = backVisible() and (InputMode.isGamepad() and "Back: hub" or "Esc: hub") or ""
    -- A FINGER IS TOLD ONLY WHAT IT CANNOT SEE. The item, potion and hub hints above name keys for
    -- buttons that are already drawn on this screen, so on a handset they are dropped and what is
    -- left is the one thing the overworld does NOT put a button on: how the company moves.
    local hint = InputMode.pick(
        "Move: D-pad / Stick      " .. items .. use .. back,
        -- ...and it names BOTH of the finger's routes, because the coach bubble two beats earlier
        -- does (moveHintId). "An adjacent tile" was also short of what a tap does: it paths to any
        -- revealed tile, exactly as a click does, and the one-step gesture is the swipe.
        "Tap a tile to walk there, or swipe to step",
        "Move: WASD / Arrows / click adjacent tile      " .. items .. use .. back)
    love.graphics.printf(hint, 0, Scale.HEIGHT - 30, Scale.WIDTH, "center")
    love.graphics.setColor(1, 1, 1)

    -- THE NUMBERS THIS BOARD WAS DEALT FROM, in a development build only (ui/seed_readout.lua). The
    -- board is the thing a bug actually stands on, so this is where the readout earns its corner: a
    -- floor with no way down, a stop seated in a wall, a fight that should not be there -- all of them
    -- are unreportable without the rift and the depth, and unreproducible from a screenshot.
    SeedReadout.draw(game.player, game.descent)
end

-- THE OVERWORLD'S HALF OF THE INPUT READOUT (main.lua's drawProbe, models/debug.lua's Debug.probe).
--
-- Every thing in this state that takes a pointer event before the map can see one, in the order
-- game.mousepressed tests them -- so the first `Y` on the line is the one holding the finger. `lock`
-- is the map's own refusal (mapHeld, the equip lesson's hold) and `at` is where the company stands,
-- which is how a screenshot says whether a swipe moved anything.
function game.probeLine()
    local m = game.map
    return string.format("fight=%s panel=%s lock=%s coach=%s at=%s",
        battling() and "Y" or "-",
        game.activePanel and "Y" or "-",
        (m and m.locked) and "Y" or "-",
        game.coach or "-",
        m and (m.px .. "," .. m.py) or "?")
end

function game.mousemoved(x, y, dx, dy)
    if battling() then return game.battle.mousemoved(x, y, dx, dy) end
    if game.activePanel then
        game.activePanel:mousemoved(x, y)
    else
        game.map:mousemoved(x, y)
    end
end

-- Hand over the Back / Items buttons, or defer to an open panel; arrow over the overworld map (a
-- click there travels -- map navigation, not a button). See ui/cursor.lua.
--
-- A hosted fight answers for itself, exactly as every other handler above hands it the input: the
-- floor is still the state, but the board on top of it is what the pointer is over, and states/battle
-- owns the reading of it (sword over a foe in reach, boots over a tile it can walk to, hand over the
-- combat panel). Without this the whole fight -- every quest fight and every prologue stop, since a
-- fight is fought on the floor it was found on -- shows one arrow whatever it is aimed at.
function game:cursorKind(x, y)
    if battling() then return game.battle.cursorKind() end
    if game.activePanel then
        return game.activePanel.cursorKind and game.activePanel:cursorKind(x, y) or "arrow"
    end
    if (backVisible() and backContains(x, y)) or (game.itemsVisible and rectContains(itemsRect(), x, y))
        or (useVisible() and rectContains(useRect(), x, y))
        or (game.muleVisible() and rectContains(game.muleRect(), x, y)) then
        return "hand"
    end
    return "arrow"
end

function game.mousepressed(x, y, button)
    if battling() then return game.battle.mousepressed(x, y, button) end
    if game.activePanel then
        game.activePanel:mousepressed(x, y, button)
    elseif button == 1 and backVisible() and backContains(x, y) then
        leaveQuest()
    elseif button == 1 and game.itemsVisible and rectContains(itemsRect(), x, y) then
        openLoadout()
    elseif button == 1 and useVisible() and rectContains(useRect(), x, y) then
        openConsumables()
    elseif button == 1 and game.muleVisible() and rectContains(game.muleRect(), x, y) then
        game:openSendUp("mule")
    else
        game.map:mousepressed(x, y, button)
    end
end

-- Only panels that scroll or drag define these; the overworld map handles neither.
function game.mousereleased(x, y, button)
    if battling() then return game.battle.mousereleased(x, y, button) end
    local panel = game.activePanel
    if panel and panel.mousereleased then panel:mousereleased(x, y, button) end
    -- The map hears the release too, and only when nothing is open over it: a swipe across the floor
    -- is decided on the way up (OverworldMap:mousereleased), because a press cannot know yet whether
    -- it is a tap. A release into an open panel belongs to that panel and to nothing behind it.
    if not panel and game.map then game.map:mousereleased(x, y, button) end
end

function game.wheelmoved(dx, dy)
    if battling() then return game.battle.wheelmoved(dx, dy) end
    local panel = game.activePanel
    if panel and panel.wheelmoved then panel:wheelmoved(dx, dy) end
end

-- Typed letters, for the Armory's rename of a hire while the Loadout is open underground.
function game.textinput(t)
    if battling() then
        if game.battle.textinput then return game.battle.textinput(t) end
        return
    end
    local panel = game.activePanel
    if panel and panel.textinput then panel:textinput(t) end
end

function game.keypressed(key)
    if battling() then return game.battle.keypressed(key) end
    if game.activePanel then
        game.activePanel:keypressed(key)
    elseif key == "escape" and backVisible() then
        leaveQuest()
    elseif key == "i" and game.itemsVisible then
        openLoadout()
    elseif key == "u" and useVisible() then
        openConsumables()
    elseif key == "m" and game.muleVisible() then
        game:openSendUp("mule")
    else
        game.map:keypressed(key)
    end
end

function game.gamepadpressed(joystick, button)
    if battling() then return game.battle.gamepadpressed(joystick, button) end
    if game.activePanel then
        game.activePanel:gamepadpressed(joystick, button)
    elseif button == "back" and backVisible() then
        leaveQuest()
    elseif button == "y" and game.itemsVisible then
        openLoadout()
    elseif button == "x" and useVisible() then
        openConsumables()
    elseif button == "leftshoulder" and game.muleVisible() then
        game:openSendUp("mule")
    else
        game.map:gamepadpressed(joystick, button)
    end
end

-- ---------------------------------------------------------------------------
-- THE HUNT (models/hunt.lua, docs/hunts.md)
-- ---------------------------------------------------------------------------
--
-- A posting walked on this board: a rift floor whose one end is the QUARRY. Four seams differ from the
-- rift's, and each is one of these methods: the quarry's fight ending (brought down, or fled), a lost
-- fight, the way out, and the record of what a fight against the quarry showed. Written as fields on
-- `game` rather than file locals, for the 200-local ceiling the rest of this file keeps warning about.

-- The objective's `hunt` table: `{ quarry = id, run = descentRun }`.
function game:huntSpec()
    local mp = game.quest and game.quest.map
    return mp and mp.objective and mp.objective.hunt or nil
end

-- What the last fight against the quarry showed, written into the save's hunt log.
function game:huntRecord(outcome)
    local spec = game:huntSpec()
    if not (spec and spec.quarry and game.player) then return end
    require("models.hunt").recordFight(game.player, spec.quarry, require("states.battle").combat, outcome)
end

-- THE QUARRY BREAKS OFF: it stands on another place on the floor -- the one farthest from BOTH where it
-- was met and the way in (a quarry that ran to the door would be a quarry caught on the way out) --
-- with the fight's damage on it (`run.quarryShare`, read by Hunt.prepareCombat). The marker is
-- revealed, so the company can see where to follow.
function game:huntMoveQuarry(cell)
    local grid = game.grid
    if not (grid and cell) then return end
    local dist = grid:bfsDistances(cell)
    local fromDoor = grid:bfsDistances(grid:startCell())
    local best, bestD
    for y = 1, grid.rows do
        for x = 1, grid.cols do
            local c = grid.cells[y][x]
            local k = grid:cellKey(x, y)
            local d = dist[k] and fromDoor[k] and math.min(dist[k], fromDoor[k]) or nil
            if c ~= cell and not c.encounter and not c.gate and grid:typeWalkable(c.tile)
                and d and (not bestD or d > bestD) then
                best, bestD = c, d
            end
        end
    end
    if not best then return end
    best.encounter, best.cleared = cell.encounter, nil
    cell.encounter, cell.cleared = nil, nil
    if grid.objective then grid.objective.x, grid.objective.y = best.x, best.y end
    if grid.objectives and grid.objectives[1] then
        grid.objectives[1].x, grid.objectives[1].y = best.x, best.y
    end
    grid:reveal(best.x, best.y, 1)
end

-- Out of the hunt and into the city, with the posting's outro first when it has one.
function game.huntHome(outro)
    Player.active = game.player
    local toCity = function() State.switch(require("states.hub")) end
    local Conversation = require("models.conversation")
    if outro and Conversation.defs and Conversation.defs[outro] then return Conversation.play(outro, toCity) end
    return toCity()
end

-- THE QUARRY'S FIGHT IS OVER AND THE COMPANY WON IT: either the quarry is down, or it fled.
function game:huntObjectiveEnded(cell, spoils)
    local Hunt = require("models.hunt")
    local combat = require("states.battle").combat
    local spec = game:huntSpec() or {}
    local run = game.descent
    if combat and combat.fled then
        game:huntRecord("fled")
        game.complete = false
        if run then
            run.quarryFled = true
            run.quarryShare = combat.hunt and combat.hunt.fledShare or nil
        end
        game:huntMoveQuarry(cell)
        game:pushToast(((combat.fled.char and combat.fled.char.name) or "The quarry") ..
            " breaks off and flees. Follow it.")
        saveRun()
        Player.save()
        return
    end
    -- THE QUARRY IS DOWN. Whether it levels is asked before the win is written: only the first does.
    local levels = Hunt.levels(game.player, spec.quarry)
    game:huntRecord("win")
    -- A WIN DROPS AT LEAST ONE KEY (Hunt.guaranteeKey): one of the quarry's own pieces, if none fell.
    local entry = Hunt.log(game.player, spec.quarry)
    local key = Hunt.guaranteeKey(spec.quarry, spoils and spoils.loot, run and run.seed, entry and entry.attempts)
    if key then
        Player.grantItem(game.player, key, Spoils.foundLevel(game.quest.floorLevel))
        Player.markNew(game.player, Player.NEW_STASH, key)
    end
    local questRun = game.player.questRun or { posting = {} }
    clearRun()
    if run then Descent.closeRunFights(game.player, run) end
    local paid = require("models.quest_run").complete(game.player, questRun, { noLevel = not levels }) or {}
    game.descent = nil
    local def = paid.character and require("models.character").defs[paid.character]
    local received = {}
    if key and Item.defs[key] then received[#received + 1] = Item.instantiate(key) end
    if paid.item and Item.defs[paid.item] then received[#received + 1] = Item.instantiate(paid.item) end
    game.player.pendingSummary = {
        title = (questRun.posting and questRun.posting.name) or "The Hunt",
        gold = paid.gold,
        received = #received > 0 and received or nil,
        recruited = def and { name = def.name } or nil,
        advancement = paid.advancement or {},
    }
    Player.save()
    return game.huntHome(questRun.posting and questRun.posting.outro)
end

-- A LOST HUNT (the wipe, on a hunt): the fallen are injured, the quarry's fight (if it was that one) is
-- written down, and WHAT WAS FOUND STAYS FOUND (QuestRun.lose). No trip, no pay, no level.
function game:huntLost(kind)
    Player.recordFound(game.player)
    game:inflictInjuries()
    if kind == "objective" then game:huntRecord("loss") end
    game.endFight()
    if game.descent then Descent.closeRunFights(game.player, game.descent) end
    clearRun()
    local posting = game.player.questRun and game.player.questRun.posting
    require("models.quest_run").lose(game.player, game.player.questRun)
    game.descent = nil
    game.player.pendingRout = nil
    -- A LINE UNDER THE CITY'S TITLE, not the advancement card: nothing levelled and nothing was paid, so
    -- there is nothing to dismiss (states/hub.lua's notice band).
    game.player.pendingNotice = "The hunt failed" ..
        ((posting and posting.name) and (" (" .. posting.name .. ")") or "") ..
        ". The company kept everything it found."
    Player.save()
    return game.huntHome(nil)
end

-- THE WAY OUT, on a hunt: leave (keeping what was found, paying nothing) or stay.
function game:openHuntExit()
    game.activePanel = Choice.new({
        title = "The Way Out",
        prompt = "Leave the hunt? The company keeps everything it found. The posting pays nothing.",
        options = {
            {
                label = "Leave the hunt",
                desc = "Walk back into the city. The quarry stays where it is.",
                accent = { 0.72, 0.78, 0.86 },
                cb = function()
                    game.activePanel = nil
                    if game.descent then Descent.closeRunFights(game.player, game.descent) end
                    clearRun()
                    require("models.quest_run").lose(game.player, game.player.questRun)
                    game.descent = nil
                    game.player.pendingNotice = "The company left the hunt and kept everything it found."
                    Player.save()
                    return game.huntHome(nil)
                end,
            },
            {
                label = "Keep hunting",
                desc = "The quarry is still out there.",
                accent = { 0.83, 0.73, 0.45 },
                cb = function() game.activePanel = nil end,
            },
        },
        onClose = function() game.activePanel = nil end,
    })
end

return game
