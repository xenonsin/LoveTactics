-- THE GATE: the town at the mouth of the descent, and the other half of the loop.
--
-- A descent used to be one push with no way to stop pushing. It has a way out now -- you walk back to
-- the stair you came down by (states/game.lua's `ascent` stop) -- and this is what is up there when you
-- do: a hole in the ground, and a look at the company before they go back into it.
--
--   the roster    who is going down, and what shape they are in
--   the stair     back down to the floor the company climbed out of
--
-- AND NOTHING ELSE. The inn, the store and the hiring hall were rows on this menu once, which put three
-- towns' worth of business at the mouth of a stair. They are cards in the CITY now (data/buildings/),
-- and the split is the reference's own: Wizardry's castle holds the tavern, the inn, Boltac's and the
-- temple, and the dungeon entrance sits at the edge of town where there is nothing to do but enter.
--
-- A WIPE NO LONGER LANDS HERE. It did, and the screen carried the rout's notice to prove it; a beaten
-- company wakes in the CITY now, like a company that walked out on its own two feet (states/game.lua's
-- onLoss). Waking at the mouth of the hole put the only lit control on the screen pointing straight
-- back down it, and the things a beaten company actually needs -- the Ward, the Touchstone, the shelves
-- -- were all one screen further on.
--
-- EVERY DESCENT STARTS AT FLOOR ONE (2026-10-24). The rift resets every run, so this screen offers one
-- stair: floor one on a fresh expedition, or the floor a resumed one is standing on. A wipe loses the
-- trip's haul outright (models/descent.lua's Descent.wipe) -- there is nothing left down there to fetch.
--
-- Nothing they OWNED is ever taken -- the bodies come back whole, because being above ground is what
-- sets a bone now (models/injury.lua).

local State = require("states")
local Choice = require("ui.panels.choice")
local Descent = require("models.descent")
local Gate = require("models.gate")
local Player = require("models.player")
local Scale = require("scale")
local Menu = require("ui.menu")
local Theme = require("ui.theme")
local SeedReadout = require("ui.seed_readout") -- the numbers behind the stair, in a dev build only
local Picker = require("ui.expedition_picker") -- four plates over the company; who goes down
local CoachBubble = require("ui.coach_bubble") -- the first visit's one instruction, pinned to the row
local TutorialNote = require("ui.panels.tutorial_note") -- ...and the window that explains the tally
local Locale = require("models.locale")        -- ...and the key cap it wears, or nil on the mouse
local Keeper = require("ui.keeper")            -- the guild attendant behind the counter

-- The hint bags this screen draws its words from (data/conversations/tutorial/), by id rather than
-- played as scenes. See models/locale.lua's Locale.node.
local CITY = "conversation_tutorial_city"
local NOTES = "conversation_tutorial_notes"

local gate = {}

local titleFont = Theme.display(34)
local headFont = Theme.display(17)
local bodyFont = Theme.body(14)
local smallFont = Theme.body(13)

-- Iselle's tally, in the right-hand column under the purse. Beside the gold rather than over the stair
-- on purpose: this screen is a LEDGER the player reads before committing, and the tally is the other
-- entry in it. Held at file scope so the arrival beat fires on a real change (ui/count_meter.lua).
-- KEPT WIRED, NOT DRAWN. The tally is parked (Descent.COUNT_PARKED) so nothing draws this any more;
-- it is still built and still ticked so that clearing that one flag brings the meter back with its
-- arrival beat intact, which is what separates a park from a deletion.
local countMeter = require("ui.count_meter").new()

-- ---------------------------------------------------------------------------
-- Going down
-- ---------------------------------------------------------------------------


-- ---------------------------------------------------------------------------
-- Going down, and starting over
-- ---------------------------------------------------------------------------

-- THE STAIR IS WHERE AN EXPEDITION BEGINS, so it is where the rollback point is taken.
--
-- `run.entry` is the company exactly as it walked in, and what a wipe puts on the floor is measured
-- against it (Player.takeAtRisk). Clearing it here makes states/game.lua's enter take a fresh one at the
-- mouth of the floor, which is the only reading of "what this expedition found" a player would accept:
-- the blade bought at the store, the body pulled at the hall and the night at the inn all happened in
-- TOWN, with banked gold, and none of them is a find that a bad fight downstairs can spill.
--
-- Carrying the climb-out snapshot back down instead -- which is what happened before, since the run
-- keeps `entry` and enter only falls back when it is nil -- meant everything bought between two
-- descents was still provisional, and a company that spent its winnings kitting out at the Gate would
-- lose the kit on the next floor. Climbing out banks; going down starts the next bet.
--
-- Floor to floor is untouched: that is a fresh enter with no Gate in between, `run.entry` is still set,
-- and re-snapshotting there would bank a run's finds just for walking downstairs.
-- SETTING OUT ON A POSTING (2026-12-17, the quest board's return). The board hands this screen a
-- posting (states/quest_board.lua), and this screen is kept for what it already does well -- the four
-- plates over the roster and the loadout -- before the company walks onto the quest's map. The picks
-- the picker wrote onto the scratch run ride into the quest's own run container.
local function setOut()
    gate.panel = nil
    local QuestRun = require("models.quest_run")
    local picked = gate.run and gate.run.party
    local run = QuestRun.begin(gate.player, gate.posting,
        (gate.posting.seed or 0) + (gate.player.runsStarted or 0) * 7919 + os.time() % 9973)
    if picked and gate.player.descentRun then gate.player.descentRun.party = picked end
    gate.player.runsStarted = (gate.player.runsStarted or 0) + 1
    Player.active = gate.player
    -- A POSTING IS A HUNT (models/hunt.lua, docs/hunts.md): walked on the overworld at the posting's tier,
    -- with the quarry at the far end. The node map is parked for postings (Hunt.ON).
    local Hunt = require("models.hunt")
    if Hunt.ON then
        return State.switch(require("states.game"), Hunt.floor(run, gate.player), nil, gate.player)
    end
    State.switch(require("states.quest_map"), { player = gate.player, run = run })
end

local function descend()
    gate.panel = nil
    -- THE CONDENSED RIFT (models/delve.lua, docs/rift.md): the stair opens a run of rooms and doors, not
    -- an overworld floor. The picks the picker wrote onto the scratch run ride into the delve's own.
    local Delve = require("models.delve")
    if Delve.ON then
        if not Descent.gateCoached(gate.player) then Descent.markGateCoached(gate.player) end
        local picked = gate.run and gate.run.party
        gate.player.descentRun = nil
        Player.unpack(gate.player) -- the bag goes down empty (Delve.begin empties it too)
        Delve.begin(gate.player, (gate.player.runsStarted or 0) * 7919 + os.time() % 99991, picked)
        Player.active = gate.player
        Player.save()
        return State.switch(require("states.delve"), { player = gate.player })
    end
    -- The first visit's coach bubble is spent HERE, by the deed, not by the screen having been looked
    -- at -- the same rule the city's door coaching keeps (states/hub.lua). Saved with the descent so a
    -- player who quits on floor one does not come back up to be taught the button again.
    if not Descent.gateCoached(gate.player) then
        Descent.markGateCoached(gate.player)
        Player.save()
    end
    local run = gate.run or Descent.new(gate.player)
    run.entry = nil
    -- THE BAG GOES DOWN EMPTY (2026-11-24): nothing from town rides in it. Anything an old save packed
    -- goes back on the shelf before the entry snapshot is taken.
    Player.unpack(gate.player)
    Player.active = gate.player
    State.switch(require("states.game"), Descent.floorQuest(run, gate.player), nil, gate.player)
end

-- ---------------------------------------------------------------------------
-- The screen
-- ---------------------------------------------------------------------------

-- ONE THING HAPPENS HERE AND IT IS GOING DOWN.
--
-- This screen carried the inn, the store and the hiring hall as menu rows, which was three towns' worth
-- of business conducted at the mouth of a stair. They are cards in the CITY now (data/buildings/), and
-- the split is the reference's own: Wizardry's castle holds the tavern, the inn, Boltac's and the
-- temple, and the dungeon entrance sits out at the edge of town where there is nothing to do but enter.
--
-- What is left is the stair, the way back, and a readout of who is about to walk down it -- which stays
-- because the last thing a player wants before committing is to see the shape their company is in.
-- THE PICKER IS A BOARD, NOT A LIST (ui/expedition_picker.lua).
--
-- This asked with toggle rows first, and rows are the wrong shape for it. A party has POSITIONS in it
-- and a company is a thing you look across; a column of ticked labels says neither, and reads as a
-- settings screen for a decision that is really "these four, and that one stays home". Four plates over
-- the roster says it in one glance, and the body moves between them.
--
-- The two actions stay a menu underneath. Tab (or a shoulder) moves focus between the two, which is the
-- same hand-off ui/panels/party.lua keeps between a character's grid and the stash.
function gate:build()
    gate.picker = Picker.new({
        x = Scale.WIDTH / 2 - 260, y = 206,
        player = gate.player, run = gate.run,
        onChange = function() gate:build() end,
    })

    local items = {}
    if gate.posting then
        items[#items + 1] = { label = "Set Out", action = setOut, coach = true }
    elseif Gate.canDescend(gate.player, gate.run) then
        -- ONE STAIR. A fresh expedition starts at floor one (the rift resets every run); a resumed one
        -- goes back down to the floor it is standing on.
        local deep = gate.fresh and 1 or Descent.depth(gate.run)
        items[#items + 1] = {
            label = require("models.delve").ON and "Into the Rift" or ("Down to floor " .. deep),
            action = function() descend() end,
            -- THE ONE ROW THE FIRST VISIT COACHES. Marked here rather than found by index (see gate.draw).
            coach = true,
        }
    end
    -- THERE IS NO "WAIT A DAY" ROW, and its deletion is the design rather than a tidy-up.
    --
    -- It existed to let a company too hurt to descend reach the morning that would mend them, because
    -- the only other way to spend a day was to walk into the stair -- a cure on the far side of the
    -- fight you were too hurt to take.
    --
    -- IT STAYS DELETED EVEN THOUGH RESTING IS BACK (the Ward, 2026-09-16), because the circularity it
    -- patched is GONE rather than solved. A rest is priced in DESCENTS now, served by Gate.night as the
    -- company walks down -- so the way to pass the time is to go, with whoever is standing. You never
    -- need the resting body to descend, which is the exact thing that made a wait button necessary. A
    -- control draws where it can be used, and this one still cannot.
    --
    -- AND NOTHING IS SOLD HERE EITHER. "Widen the mule" was a row on this menu and is gone for the same
    -- reason the inn and the store are: this screen is a hole in the ground and a look at the company,
    -- not a counter. The mule's ladder (models/mule.lua) still exists -- it just does not get bought at
    -- the mouth of the stair.
    -- (THE BOOK STOOD HERE AND IS A ROOM IN THE CITY NOW -- the Arcanum's, behind its desk
    -- (data/buildings/arcanum.lua). This screen is a hole in the ground and a look at the company, and
    -- the fold gave the seven houses room to hold what the plaza and this menu were carrying.
    --
    -- THE ARGUMENT FOR KEEPING IT HERE IS LEFT STANDING, because it is a good one and this is a one-line
    -- reversal: the question the book answers is asked AT THE MOUTH OF THE STAIR -- what am I going down
    -- for (models/bestiary.lua, docs/drops.md) -- and it is a record the company keeps rather than a
    -- counter somebody stands behind, so it wanted no building, no keeper and no unlock. It has all
    -- three now, and it waits for the first descent. If reading it turns out to belong to the moment
    -- before going down rather than to an afternoon in town, put this row back and take the Arcanum's
    -- `bestiary` offer out -- but do not do BOTH: two doors onto one record is one door.)

    -- KIT THE COMPANY, AND THIS IS THE LAST CHANCE RATHER THAN THE ONLY ONE. The same screen is behind
    -- the Armory's door (states/hub.lua), where the shelf lives and where a player does the afternoon's
    -- sorting; what this row adds is the one thing the Armory cannot know -- WHO IS GOING. The rail is
    -- narrowed to the four standing on the plates above, so a kit change here is made against the
    -- company that is about to walk down rather than against the roster.
    --
    -- WHAT IS IN THE GRIDS IS ALL THAT GOES DOWN (2026-11-24). This row packed a bag until then; nothing
    -- is packed in town now, and the bag is where the rift's finds land.
    --
    -- ABOVE THE STAIR ROWS' OWN PLACE IN THE LIST but below them on the screen is deliberate: the stair
    -- is what this screen is FOR (see the header), and a provisioning row that pushed it down the menu
    -- would put an errand in front of the decision.
    items[#items + 1] = {
        label = "Ready the company",
        action = function()
            gate.panel = require("ui.panels.party").new({
                player = gate.player,
                title = "Ready the Company",
                party = Descent.party(gate.run, gate.player),
                -- The two teaching tabs answer to the city, not to this screen: a body at the mouth of
                -- the stair has the same ladder it had in the Armory an hour ago.
                tactics = Descent.tacticsUnlocked(gate.player),
                classes = Descent.classesUnlocked(gate.player),
                onClose = function()
                    gate.panel = nil
                    gate:build()
                end,
            })
        end,
    }

    items[#items + 1] = { label = gate.posting and "Back to the Board" or "Back to the City", action = function()
        if gate.posting then
            -- The scratch run held only the picks; nothing was set out on.
            gate.player.descentRun = nil
            return State.switch(require("states.quest_board"), { player = gate.player })
        end
        State.switch(require("states.hub"))
    end }
    gate.menu = Menu.new(items, {
        -- 28 BECAME 48 to reserve the band the pack line draws in (see gate.draw). Both numbers are
        -- measured off the picker's own height, so the caption and the menu move together and neither
        -- can land on the other when the roster row grows.
        startY = gate.picker.y + gate.picker:height() + 48,
        buttonHeight = 44, spacing = 12,
    })
    gate.focus = gate.focus or "picker"
end

function gate.enter(self, opts)
    opts = opts or {}
    gate.player = opts.player or Player.active
    gate.posting = opts.posting
    -- STANDING HERE IS BEING OUT OF THE HOLE, so the company is topped back up -- to the ceiling a
    -- injury leaves them, not through it (models/injury.lua's healShare).
    --
    -- THE BONES ARE NOT SET HERE ANY MORE. Injury.clear stood beside this line and an expedition's
    -- injuries ended the moment anybody stood on either town screen. They end at the Ward now
    -- (data/buildings/cathedral.lua) -- free if you rest them off, paid if you want them gone today --
    -- and the stair is emphatically not the Ward: a company that walks down to look at the hole and
    -- climbs back out has not been treated by doing so.
    -- THE RUN LIVES ON THE PLAYER, and that is the whole of the descent joining the campaign save.
    --
    -- It used to be a throwaway profile in a file of its own (Descent.FILE), because the descent was a
    -- separate game mode that banked nothing. It is the game now: the prologue's avatar and the Rowan
    -- sworn beside her walk into this city and down this stair, so there is ONE company, ONE save, and
    -- the floor stack rides on the player like everything else it owns.
    -- (Descent.pruneStaleFloors ran here, throwing away boards an older generator had laid in the
    -- company's map book. The map book is retired -- the rift resets every run -- so there is none.)
    local fresh = not (opts.run or gate.player.descentRun)
    -- Kept on the state because gate:build reads it: which stairs the menu may offer depends on whether
    -- this is a new expedition or one already standing on a floor (see the descend rows).
    gate.fresh = fresh
    gate.run = opts.run or gate.player.descentRun or Descent.new(gate.player)
    gate.player.descentRun = gate.run
    -- A FRESH EXPEDITION OPENS A FRESH PURSE (models/scrip.lua). Scrip is the run's own coin: it is
    -- handed out by the floors, spent at their stops, and burned at whatever exit the company takes, so
    -- the number a run starts on is a constant rather than something carried in from town.
    --
    -- ON THE FRESH BRANCH ONLY. A company standing at this screen mid-expedition -- resumed from a save,
    -- or woken here after a wipe with the run intact -- keeps what it has not spent; topping them back
    -- up to the opening would pay a company for having been beaten, and would make the Gate a place to
    -- refill by climbing the stair and turning round.
    --
    -- (counted trips, 2026-10-23) ...AND ONCE PER COUNTED TRIP. A dip that won nothing and climbed
    -- straight out is not a trip (models/gate.lua's Gate.homecoming), so it does not refill the purse.
    --
    -- (2026-11-24) NO PURSE OPENS. Gold is a stack in the stash and none of it goes down the stair
    -- (Player.bindGold): a run spends what it finds. Gate.payPurse stays on the model, uncalled.
    gate.panel = nil
    -- THE ROUT'S NOTICE IS NOT THIS SCREEN'S ANY MORE, because a routed company does not wake here.
    --
    -- It woke here for as long as the Gate was the answer to "where does a beaten company come to" --
    -- and this band carried the one sentence a player needs in the five seconds after losing a company:
    -- that the rout took nothing they owned. Both exits come home to the CITY now (states/game.lua's
    -- onLoss and its climb-out neighbour), so the sentence is said there, in the same shape, under that
    -- screen's own title (states/hub.lua's `notice`).
    --
    gate.notice = nil
    require("models.sound").music("music.menu")
    require("ui.screen_fx").reset()
    gate:build()

    -- THE TALLY EXPLAINS ITSELF, ONCE, THE FIRST TIME IT IS ON SCREEN -- which is the first time the
    -- company has turned back, since that mark is what draws the meter at all (Descent.everClimbedOut,
    -- set the instant the stair is taken). So by the time this opens, the marks are already behind it.
    --
    -- A WINDOW RATHER THAN A BUBBLE, because the tally is a FEATURE and not a control: a number, three
    -- rules that move it and a failure state at the top. A tail on the readout can say "this climbs when
    -- you come up"; it cannot say what filling it costs. See ui/panels/tutorial_note.lua for where that
    -- line is drawn. The descend row keeps its bubble -- "press this" is exactly what a bubble is for.
    --
    -- It replaces a ten-line scene in which Iselle stood at the stair and said the same thing in
    -- character. The mark is spent when the window is CLOSED (a modal has certainly been read), and it
    -- is saved there rather than passed through the switch, which would not survive a quit.
    --
    -- PARKED WITH THE THING IT TEACHES (Descent.COUNT_PARKED). The window opened on the first climb-out
    -- and explained a meter that no longer moves and is no longer drawn -- a tutorial for a feature the
    -- player will never see, and the most confusing possible kind, since it describes a breach that
    -- cannot happen. The mark is deliberately NOT spent on the way past: a company that never saw the
    -- window is still owed it if the tally is ever un-parked.
    if not Descent.COUNT_PARKED
        and Descent.everClimbedOut(gate.player) and not Descent.tallyTaught(gate.player) then
        -- The words live in data/conversations/tutorial/conversation_tutorial_notes.lua, like every
        -- other line the tutorial speaks, so they are stamped and translated with no wiring here. The
        -- window quotes no figure and so takes no tokens: the count's constants belong on the meter
        -- drawn beside it, not welded into a clause a translator cannot move and that goes stale the
        -- day the constant does.
        gate.panel = TutorialNote.new({
            title = Locale.line(NOTES, "tally_title"),
            body = Locale.line(NOTES, "tally_body"),
            onClose = function()
                gate.panel = nil
                Descent.markTallyTaught(gate.player)
                Player.save()
            end,
        })
    end
end

function gate.update(dt)
    countMeter:update(dt)
    if gate.panel then
        if gate.panel.update then gate.panel:update(dt) end
    elseif gate.menu then
        gate.menu:update(dt)
    end
end

function gate.draw()
    Theme.drawMount(Scale.WIDTH, Scale.HEIGHT)

    love.graphics.setFont(titleFont)
    Theme.set(Theme.accentAmber)
    love.graphics.printf(gate.posting and (gate.posting.name or "The Quest") or "The Gate", 0, 48, Scale.WIDTH, "center")

    love.graphics.setFont(smallFont)
    Theme.set(Theme.muted)
    love.graphics.printf("A counter, a lamp, and a hole in the ground.", 0, 94, Scale.WIDTH, "center")

    -- WHO IS BEHIND THE COUNTER: the guild attendant who put the avatar's name on the roll
    -- (data/vendors/guild.lua). The city's keeper pane, at its standard size, in the margin left of the
    -- ledger -- everything else here is centred in 680 px, so the left 300 are the attendant's.
    Keeper.draw("guild", 40, 178, Keeper.W, Keeper.H)

    if gate.notice then
        love.graphics.setFont(bodyFont)
        Theme.set(Theme.accentAmber)
        love.graphics.printf(gate.notice, Scale.WIDTH / 2 - 340, 126, 680, "center")
    end

    -- WHO GOES DOWN, and the count is the whole header. The list itself is the menu (gate:build's
    -- rosterRows) -- it reads and it chooses, because drawing the eight names twice to do those two
    -- jobs separately would be two lists of the same company.
    --
    -- The count is here rather than on a row because it is the thing that explains a press that did
    -- nothing: at four of four, another name simply does not take.
    local p = gate.player or {}
    love.graphics.setFont(headFont)
    Theme.set(Theme.ink)
    local going = #Descent.party(gate.run, gate.player)
    love.graphics.printf("Who goes down   " .. going .. " / " .. Descent.PARTY_MAX,
        Scale.WIDTH / 2 - 340, 178, 330, "left")
    if #(p.roster or {}) == 0 then
        love.graphics.setFont(bodyFont)
        Theme.set(Theme.muted)
        love.graphics.printf("Nobody.", Scale.WIDTH / 2 - 340, 208, 300, "left")
    elseif gate.picker then
        gate.picker:draw()
    end

    love.graphics.setFont(headFont)
    Theme.set(Theme.accentAmber)
    love.graphics.printf((p.gold or 0) .. " gold", Scale.WIDTH / 2 + 40, 178, 300, "right")

    -- ...and the other half of the ledger: how deep this company has ever been. The rift resets every
    -- run, so this is a record to beat rather than a stair to walk in by.
    local deepest = Descent.deepest(p)
    if deepest > 0 then
        love.graphics.setFont(Theme.body(13))
        Theme.set(Theme.muted)
        love.graphics.printf("Deepest: floor " .. deepest .. " of " .. Descent.FLOORS,
            Scale.WIDTH / 2 + 40, 250, 300, "right")
        love.graphics.setColor(1, 1, 1)
    end

    -- WHAT THEY CAN REACH DOWN THERE, said before the stair rather than discovered at the bottom of it.
    --
    -- The stash does not come down (states/game.lua's Use panel, Player.partyRestoratives) -- a trip is
    -- supplied by the four who walk down: what is in their grids, and what is in the bag. A player who
    -- learns that rule by opening an empty Use panel on floor four has been taught it by being punished,
    -- which is the one way this game does not teach. One line, on the screen where the bag is still
    -- changeable -- and the row above it is where they change it.
    --
    -- WHAT GOES DOWN IS THE GRIDS (2026-11-24). The line named the bag while the bag was packed in town;
    -- it is the rift's now, so the line says the other half: what is found down there can be lost.
    --
    -- MEASURED OFF THE PICKER RATHER THAN PLACED. It was authored at a fixed y = 250 and drew straight
    -- through the four expedition plates, which start at 206 and are as tall as the roster under them.
    -- The picker owns that rect and is the only thing that knows how tall it is, so this sits under
    -- whatever it turns out to be -- and the menu below is measured off the same number, so the two
    -- cannot drift apart.
    if gate.picker then
        love.graphics.setFont(Theme.body(13))
        Theme.set(Theme.muted)
        love.graphics.printf("They carry their grids. The stash stays here. A wipe loses the bag.",
            gate.picker.x, gate.picker.y + gate.picker:height() + 6, 520, "left")
        love.graphics.setColor(1, 1, 1)
    end

    if gate.menu then gate.menu:draw() end

    -- THE FIRST VISIT'S ONE INSTRUCTION, pinned to the row that takes them down.
    --
    -- This replaces a whole scene. A sponsor used to be standing at the top of the stair the first time
    -- the company walked in, and the last thing she did was tell them to go down -- twenty lines to
    -- deliver one instruction the player could not otherwise guess. The instruction is now a bubble on
    -- the button, which is where an instruction belongs (ui/coach_bubble.lua is the half of the tutorial
    -- allowed to say "click"), and it is spent by the DEED: it stands until they actually descend, so a
    -- player who walks in, reads the company over and walks back out is coached again next time.
    --
    -- Not drawn under a panel or over the hover card -- a modal owns the screen it opened, and a bubble
    -- pointing at a button behind it is pointing at nothing the player can press.
    if not gate.panel and gate.menu and not Descent.gateCoached(gate.player) then
        for _, item in ipairs(gate.menu.items) do
            if item.coach and item.x then
                -- Authored with a leading {select} (conversation_tutorial_city.lua); coachLine hands
                -- back the sentence without it plus the cap to draw, or the whole thing in words when
                -- the device has no button worth drawing.
                local text, key = Locale.coach(CITY, "gate_stair")
                CoachBubble.draw(text, { x = item.x, y = item.y, w = item.w, h = item.h },
                                 { prefer = "above", key = key })
                break
            end
        end
    end


    -- The hovered body's card, LAST of the screen's own layers. A full one is most of the screen tall
    -- (ui/body_tooltip.lua), so drawn with the company it would be clipped by the two buttons under it;
    -- and it is skipped entirely while a panel is up, since a modal owns the screen it opened over.
    if gate.picker and not gate.panel then gate.picker:drawHover() end

    if gate.panel then gate.panel:draw() end

    -- The numbers behind the stair, in a development build only (ui/seed_readout.lua). Here as well as
    -- on the board because this is the screen a descent is COMMITTED from: the rift below is dealt
    -- before the stair is taken, so a run can be written down -- or recognised as one already seen --
    -- without walking into it first.
    SeedReadout.draw(gate.player, gate.run)
end

-- ---------------------------------------------------------------------------
-- Input: the panel owns it while one is open, else the menu
-- ---------------------------------------------------------------------------

local function route(name, ...)
    local target = gate.panel or gate.menu
    if target and target[name] then return target[name](target, ...) end
end

-- THE PICKER GETS FIRST REFUSAL ON THE MOUSE, and the menu takes whatever it declines. A pointer needs
-- no focus model -- it is already pointing at the thing it means -- so the Tab hand-off below exists
-- only for the two inputs that cannot.
local function pickerFirst(name, ...)
    if gate.panel then return route(name, ...) end
    local p = gate.picker
    if p and p[name] and p[name](p, ...) then return true end
    return route(name, ...)
end

function gate.mousemoved(x, y)
    if not gate.panel and gate.picker then gate.picker:mousemoved(x, y) end
    return route("mousemoved", x, y)
end
function gate.mousepressed(x, y, b) return pickerFirst("mousepressed", x, y, b) end
function gate.mousereleased(x, y, b)
    if gate.panel then return route("mousereleased", x, y, b) end
    if gate.picker then return gate.picker:mousereleased(x, y, b) end
end
function gate.wheelmoved(dx, dy) return route("wheelmoved", dx, dy) end
function gate:cursorKind(x, y)
    local target = gate.panel or gate.menu
    if target and target.cursorKind then return target:cursorKind(x, y) end
    return "arrow"
end

-- TAB AND THE SHOULDERS MOVE BETWEEN THE TWO HALVES of this screen -- the plates and the two actions --
-- which is the hand-off ui/panels/party.lua already keeps between a character's grid and the stash. It
-- exists for the keyboard and the pad alone; a pointer is always already on the half it means.
local function toggleFocus()
    gate.focus = (gate.focus == "menu") and "picker" or "menu"
    return true
end

-- Typed letters, for the Armory's rename of a hire while it is open over the Gate.
function gate.textinput(t)
    if gate.panel and gate.panel.textinput then gate.panel:textinput(t) end
end

function gate.keypressed(key)
    if gate.panel then return route("keypressed", key) end
    if key == "escape" then
        -- A held body is put down before the screen is left, or Escape would mean two things at once.
        if gate.picker and gate.picker.held then gate.picker.held = nil return true end
        return State.switch(require("states.hub"))
    end
    if key == "tab" then return toggleFocus() end
    if gate.focus == "picker" and gate.picker and gate.picker:keypressed(key) then return true end
    return route("keypressed", key)
end

function gate.gamepadpressed(joystick, button)
    if gate.panel then return route("gamepadpressed", joystick, button) end
    if button == "leftshoulder" or button == "rightshoulder" then return toggleFocus() end
    if button == "b" then
        if gate.picker and gate.picker.held then gate.picker.held = nil return true end
        return State.switch(require("states.hub"))
    end
    if gate.focus == "picker" and gate.picker
        and gate.picker:gamepadpressed(joystick, button) then return true end
    return route("gamepadpressed", joystick, button)
end

return gate
