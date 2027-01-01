-- Player logic. Defaults live in data/player.lua; `Player.new` builds the
-- mutable runtime state: the roster of owned characters, the stash of unequipped items, and the
-- progression state (gold, prestige, completed quests -- which double as vendor standing).
--
-- THE ROSTER IS THE COMPANY. Everyone the player owns comes to the quest; there is no capped subset
-- to assemble in the hub and no screen that assembles one. WHO OF THEM FIGHTS, and where they stand,
-- is decided per battle in the deployment phase (states/battle.lua) and rotated during it
-- (models/combat.lua). This file therefore knows exactly one number about the board -- MAX_FIELD.
--
-- `Player.active` is the one live player for the session. States must read it via
-- `Player.start()` rather than calling `Player.new()`, which discards all progress.

local Character = require("models.character")
local Growth = require("models.growth")
local Item = require("models.item")
local Save = require("models.save")
local Sprite = require("models.sprite")

local Player = {}

Player.defaults = require("data.player")

-- The current player. Set by Player.start; read by the hub and anything the hub hands
-- the player to. nil until a game is started or loaded.
Player.active = nil

-- Hard cap on the FIELD -- how many of the company may stand on the board at once. Which of them do,
-- and on which tiles, is chosen per battle in the deployment phase (states/battle.lua); nothing about
-- placement is persisted, so this is the only number the hub needs to know about the board.
-- models/combat.lua declares its own mirror of this (Combat.MAX_FIELD) to stay player-free.
Player.MAX_FIELD = 4

-- WHAT THE COMPANY CAN SEE ON THE FLOOR, unlit: the place they are standing in, and the places beside
-- it. ONE STEP, and exactly one thing in the game raises it.
--
-- It was 2, with the largest `visionRadius` in the company's packs taken over it (a torch read 3) and
-- Gyeom's Ledger adding one on top -- so a well-kitted party saw four. That was a radius over a TILE
-- board, where three tiles of trail was a neighbourhood you could read ahead and route around, and the
-- thing the fog was hiding was mostly the shape of the country.
--
-- A cell is a PLACE now (models/overworld.lua). One step is four places; two is a dozen; four would hand
-- over a whole floor from the doorway. And what the fog hides has changed with it -- the silhouette is
-- on the map from arrival, so the only thing left to discover is WHAT IS STANDING IN each place, which
-- is precisely the thing that must be found by going. A radius that reaches past your own neighbours is
-- a radius that answers the floor's only question for free.
Player.VISION = 1

-- AND THEN THE TORCH BOUGHT THE STEP BACK. The base sat flat for a while with nothing able to raise it,
-- on the argument that a cap invites a bonus that silently does nothing -- and the thing that argument
-- actually produced was worse than a silent bonus: `utility_torch` stayed on the Lodge's shelf at 80
-- gold, described as extending the party's vision, doing nothing whatsoever. A shelf that sells an
-- effect has to have one.
--
-- SO IT IS A BASE AND A BONUS AGAIN, with the bonus held to ONE STEP by the only item that carries it.
-- Two is a dozen places rather than four, which is the concession the note above warns about and it is
-- made deliberately: a floor is walked to learn what stands in each place, and a torch now buys reading
-- one ring of that ahead -- routing, not the floor.
--
-- THE LARGEST, NEVER THE SUM. Two torches in two packs are one torch's worth of light, the same rule
-- the old scan kept: a board item belongs to the COMPANY, and stacking one would price a second copy as
-- an upgrade rather than a spare.
Player.VISION_BONUS_CAP = 1

-- How many extra steps the company's packs are worth. Read off every member's grid AND the shared
-- stash, because a board item belongs to the company rather than to a body -- nothing here asks who is
-- carrying it, unlike a combat item, which always does. See "Overworld items" further down.
--
-- Capped rather than trusted, so a future item authored with a fat number cannot quietly hand over a
-- floor without this line being read and changed on purpose.
--
-- THERE IS A SECOND FUNCTION OF THIS NAME, and it is deliberately left where it is:
-- OverworldAbility.visionBonus answers the same question for Gyeom's Ledger, and nothing has called it
-- since sight went flat. Wiring it back is the same one-line sum in states/game.lua's applyVision, and
-- it is a separate decision about a companion rather than about an item on a shelf.
function Player.visionBonus(player)
    local best = 0
    local function consider(item)
        local b = item and item.visionBonus
        if b and b > best then best = b end
    end
    for _, char in ipairs(player and player.roster or {}) do
        for _, item in ipairs(Character.eachItem(char)) do consider(item) end
    end
    for _, item in ipairs(player and player.stash or {}) do consider(item) end
    return math.min(best, Player.VISION_BONUS_CAP)
end

-- The whole rule in one place: what the company reads on an ordinary floor. The DARK is the one caller
-- that does not go through this -- it replaces the base with nothing and adds the bonus itself, which
-- is what makes a torch the answer to it (states/game.lua's applyVision).
function Player.visionRadius(player)
    return Player.VISION + Player.visionBonus(player)
end

-- ---------------------------------------------------------------------------
-- Who fought last time (a convenience, never a rule)
-- ---------------------------------------------------------------------------
--
-- `player.lastDeployed` is a list of character IDS the deployment phase pre-selects when it opens, so a
-- player who fields the same four fight after fight is not re-placing them from scratch every time. Ids
-- only -- no tiles. Placement itself is a per-battle decision and is deliberately not persisted anywhere:
-- the board decides where the good ground is, and the board is different every fight.

-- Remember the roster members who took the field, by id. Called by the deployment phase on commit.
function Player.noteDeployed(player, chars)
    if not player then return end
    local ids = {}
    for _, char in ipairs(chars or {}) do
        if char and char.id then ids[#ids + 1] = char.id end
    end
    player.lastDeployed = ids
    -- ...AND THEIR KIT TAKES A FIGHT'S WEAR (models/item.lua's Item.wear).
    --
    -- HERE BECAUSE THIS IS THE ONE SEAM THAT NAMES WHO ACTUALLY FOUGHT. A pass over the whole roster
    -- would bill the benched, and the win and loss paths are two places that would have to agree
    -- forever. Deployment is the commitment to a fight, and it fires exactly once per battle.
    --
    -- A RETRY DOES NOT CHARGE TWICE. states/game.lua's onRetry restores the player from a snapshot
    -- taken before the fight, so the bars roll back with everything else and re-deploying spends the
    -- same fight once. That matters: charging a company for losing is the one thing docs/the-count.md
    -- forbids, and wear billed per attempt would be exactly that.
    Player.wearKit(player, chars)
end

-- Spend one fight of wear on everything `chars` are carrying that wears, and hand back the pieces that
-- broke doing it, as a list of { char, item }.
--
-- IT BREAKS NOTHING OUT OF THE GRID. A broken piece sits where it is at zero -- useless, visible, and
-- still the player's to mend or scrap in town. Gear deleted out from under somebody at the end of a
-- fight, with no screen and no line, is the failure mode this whole system has to avoid.
function Player.wearKit(player, chars)
    local Item = require("models.item")
    local broke = {}
    for _, char in ipairs(chars or {}) do
        for _, item in ipairs(Character.eachItem(char)) do
            if Item.wear(item, 1) then broke[#broke + 1] = { char = char, item = item } end
        end
    end
    return broke
end

-- Every piece in the company that is worn out, as { char, item } -- what the forge's repair list is
-- built from, and what a warning before a descent counts.
function Player.brokenKit(player)
    local Item = require("models.item")
    local out = {}
    for _, char in ipairs((player and player.roster) or {}) do
        for _, item in ipairs(Character.eachItem(char)) do
            if Item.isBroken(item) then out[#out + 1] = { char = char, item = item } end
        end
    end
    return out
end

-- Was `char` on the field last fight? Drives the deployment phase's opening selection; false for a
-- member who has never been fielded, who simply sorts behind the ones who have.
function Player.wasDeployed(player, char)
    if not (player and char) then return false end
    for _, id in ipairs(player.lastDeployed or {}) do
        if id == char.id then return true end
    end
    return false
end

-- The stash: every item the player owns that isn't sitting in some character's 3x3 grid. It has no
-- capacity at all -- a plain list -- so loot always has somewhere to go. A pickpocket whose own grid
-- is full pockets the stolen item straight in here (Combat.steal appends to combat.stash, which the
-- battle state points at this very table), and the Loadout panel moves items between it and a
-- character's grid.

-- THE PACK: what the company is carrying RIGHT NOW, and underground it is the only bag they have.
--
-- The stash above is the town's shelf and it stays in town -- the law CLAUDE.md states and the Gate
-- prints on its own screen. What that law had no container for was the OTHER half of it: a company
-- that can only bring what fits in four 3x3 grids is a company choosing between a build and a potion,
-- because the grid is the build (ui/adjacency_links.lua) and every draught in it costs an adjacency.
-- So the bag is a thing of its own, and it is where every find of the trip lands.
--
-- (2026-11-24) NOTHING IS PACKED IN TOWN, THE BAG HAS NO BOTTOM, AND A WIPE EMPTIES IT. A company walks
-- down with its grids; the bag fills with finds and holds any number (Descent.carryMax); dying loses
-- everything in it (Descent.wipe). The hoist and the Rift Mule send a few pieces up to the stash before
-- that can happen (models/send_up.lua). It was packed at the Gate and capped from 2026-10 until then.
--
-- ...AND IT IS NOT THE PILE A WIPE LEAVES BEHIND, which is also called a pack and always has been
-- (Descent.dropPack, deleted). Nothing seats a pile any more (a wipe loses the haul, Descent.wipe).

-- IS THE PACK OPEN? True exactly when the company is standing on a floor of a trip that has begun.
--
-- `descentRun.entry` IS THE TEST, and it is not a new fact to keep: the rollback point is nil at one
-- moment only -- the mouth of the stair, where states/gate.lua clears it -- and set for every floor
-- after. So a company standing at the Gate with a half-packed bag is in TOWN, and a purchase made
-- there goes on the shelf like every other purchase.
--
-- NOT `player.descentRun`, which is seated the moment you walk onto the Gate screen and would call the
-- plaza underground; and not `player.activeRun`, which the prologue and every campaign quest set.
function Player.packOpen(player)
    local run = player and player.descentRun
    return (run and run.entry) ~= nil
end

-- DO FINDS GO IN THE BAG? Everywhere the pack is open, AND through Act 0 -- a different question from
-- packOpen, which also means "not in town" to the class screen and the Lodge's Dismiss, and Act 0 opens
-- a class screen of its own at the Champion. The prologue's road is the company's first floor in all
-- but name, and a chest opened on it filing its piece on a shelf in a city nobody has reached yet was
-- the one find in the game that did not land where the company could see it. `prologueBeat` is set
-- for exactly the run of Act 0's beats (states/prologue.lua), and the bag rides into the city packed.
function Player.findsToPack(player)
    return Player.packOpen(player) or (player ~= nil and player.prologueBeat ~= nil)
end

-- The stack-merge body, over whichever list it is handed. Lifted out of Player.addToStash when the
-- pack arrived so that ONE merge rule serves both containers: a +1 potion is a different item from a
-- +0 one in the bag for exactly the reason it is on the shelf.
function Player.addToList(list, item)
    if Item.isStackable(item) then
        for _, existing in ipairs(list) do
            -- Same blueprint AND same upgrade level: a +1 potion is a different item than a +0 one, so
            -- a refined stack never absorbs (or is absorbed by) an unrefined one.
            if existing.id == item.id and (existing.level or 0) == (item.level or 0)
                and Item.isStackable(existing) then
                local room = Item.maxStack(existing) - existing.quantity
                if room > 0 then
                    local moved = math.min(room, item.quantity)
                    existing.quantity = existing.quantity + moved
                    item.quantity = item.quantity - moved
                    if item.quantity <= 0 then return true end -- fully absorbed
                end
            end
        end
    end
    list[#list + 1] = item
    return true
end

-- Put `item` on the town's shelf. NAMED FOR WHAT IT SAYS rather than for what it checks, which is why
-- it did not simply grow a branch when the pack arrived: a caller that means "the shelf at home" --
-- the Cathedral finishing a rite, the Touchstone handing a read piece back, the city counter -- means
-- it, and an addToStash that could quietly put the thing in a bag on floor nine would be a lie in a
-- name that seven call sites rely on.
function Player.addToStash(player, item)
    player.stash = player.stash or {}
    return Player.addToList(player.stash, item)
end

-- ...and the same into the bag the company is carrying.
function Player.addToPack(player, item)
    player.pack = player.pack or {}
    return Player.addToList(player.pack, item)
end

-- PUT THIS WHERE THE COMPANY CAN REACH IT: the pack underground, the shelf in town.
--
-- ONE SEAM, and every grant goes through it for the reason Player.atRisk and Descent.carried both
-- give in their own headers -- no seam on the way in has to learn a rule. A chest, a fight's spoils, a
-- general's own piece, a lift off a pocket, a cart's purchase on the road and a pile picked back up
-- all call this, and not one of them has to know which container is open or ask where it is standing.
function Player.stow(player, item)
    if Player.findsToPack(player) then return Player.addToPack(player, item) end
    return Player.addToStash(player, item)
end

-- THE SAME ANSWER AS A TABLE, for the one caller that cannot ask a function: combat holds the
-- destination BY REFERENCE and appends to it directly (Combat.steal, wired in states/game.lua), so a
-- lift by a thief with a full grid has somewhere to go that survives the fight. It is the list Player.stow
-- would have chosen, handed over instead of called -- so the pickpocket and the chest land in the same
-- container without combat having to know there are two.
function Player.carryList(player)
    if not player then return nil end
    if Player.findsToPack(player) then
        player.pack = player.pack or {}
        return player.pack
    end
    player.stash = player.stash or {}
    return player.stash
end

-- A TRIP'S TROPHIES ARE THE TRIP'S. The Trophy Cord (data/traits/trait_trophy_cord.lua) keeps the
-- kinds its bearer has killed on the piece itself, and the count is "on this trip" -- so every exit
-- through the Gate clears it, wherever the cord is lying (a grid, the shelf, the bag). Hung on
-- Player.unpack because that is the one call both exits already make.
function Player.clearTrophies(player)
    if not player then return end
    local function clear(item) if item then item.trophies = nil end end
    for _, char in ipairs(player.roster or {}) do
        for _, item in ipairs(Character.eachItem(char)) do clear(item) end
    end
    for _, item in ipairs(player.stash or {}) do clear(item) end
    for _, item in ipairs(player.pack or {}) do clear(item) end
end

-- EMPTY THE BAG ONTO THE SHELF, and hand back how many pieces made the trip.
--
-- CALLED ON BOTH EXITS, and the symmetry is the same one states/game.lua argues for the floor stack: if
-- climbing out unpacked the bag and dying did not, a company that fell would find its rations sealed in
-- a container it could not open in town -- a price on having lost, which docs/the-count.md forbids by
-- name. On the wipe path the bag has already been emptied (Descent.wipe), so all that is left in here
-- is bound pieces, which a wipe never takes, and they go home.
--
-- ALSO CALLED ON THE WAY INTO TOWN AND DOWN THE STAIR (states/hub.lua, states/gate.lua), for Act 0's
-- finds, which ride into the city in the bag, and for a save packed before the bag stopped being packed
-- in town (2026-11-24): the town screens no longer show the bag, so anything in it there is emptied
-- onto the shelf where they can see it.
--
-- THROUGH addToStash RATHER THAN stow, deliberately: this runs as the trip closes and the answer must
-- be the shelf whichever side of the flag the caller has got to. A drain that could put the bag back in
-- the bag would be a loop with no way out of it.
function Player.unpack(player)
    Player.clearTrophies(player)
    local pack = player and player.pack
    if not pack then return 0 end
    local n = 0
    for i = 1, #pack do
        Player.addToStash(player, pack[i])
        pack[i] = nil
        n = n + 1
    end
    return n
end

-- Instantiate `itemId` and put it in the stash. The one path by which the player is GIVEN an item
-- rather than buying it: a quest's `rewardItems` (models/quest.lua), a chest, an event choice. This
-- keeps it the single place a "received an item" notification can hook (Player.onItemGranted),
-- without a purchase or an inventory reshuffle -- which go through addToStash -- ever firing it.
--
-- WHERE IT LANDS IS Player.stow's QUESTION, NOT THIS ONE. A quest reward handed over in town goes on
-- the shelf and a chest opened on floor nine goes in the bag, and neither this function nor any of its
-- callers has to know which -- which is the whole of "no seam on the way in has to learn a rule".
-- Returns the instance, so a caller can name it in a reward summary.
--
-- `Player.onItemGranted` is an optional observer (item -> ()) the UI layer sets once at startup
-- (main.lua wires it to ui/notification.lua). Nil in headless tests, so grantItem stays pure there.
Player.onItemGranted = nil
-- `level` is OPTIONAL and defaults to the blueprint's base, which is every caller that existed before
-- found gear started arriving forged (Spoils.foundLevel). A quest reward, a purchase and a chest all
-- still hand over a +0 piece; what passes one is a drop that knows which floor it fell on.
function Player.grantItem(player, itemId, level)
    local item = Item.instantiate(itemId, nil, level)
    -- A FIND comes out of the rift blessed now and then (models/blessing.lua). A find is what a fight or a
    -- chest pays, and both name the level it was found at (Spoils.foundLevel); a purchase names none.
    -- Rolled off the save's seed and a count of finds, never the global generator, so a replay agrees.
    if level ~= nil and player and player.descentRun then
        player.findRolls = (player.findRolls or 0) + 1
        local rng = require("models.combat").newRandom(((player.seed or 1) % 1000003) * 7919 + player.findRolls * 104729)
        require("models.blessing").maybeBless(item, rng)
    end
    -- What the town's keepers open on (models/keeper.lua): a blessed find for the Priest's Bless, an
    -- ability found in the rift for the Scholar's Study. Stamped only on a live run.
    if item then
        local Keeper = require("models.keeper")
        if require("models.blessing").isBlessed(item) then Keeper.noticeFind(player, "blessed") end
        if item.type == "ability" then Keeper.noticeFind(player, "ability") end
    end
    Player.stow(player, item)
    -- Unseen until looked at: the Armory dots it so a reward found mid-quest is still findable in a
    -- sixty-row stash an hour later. See Player.markNew.
    Player.markNew(player, Player.NEW_STASH, itemId)
    if Player.onItemGranted then Player.onItemGranted(item) end
    return item
end

-- ---------------------------------------------------------------------------
-- Unseen marks: the red dot on something new
-- ---------------------------------------------------------------------------

-- Two ledgers of item ids the player has not LOOKED AT yet, each drawn as a red dot in the corner of
-- the item's icon and cleared the moment the cursor rests on it (hover, or the keyboard/gamepad
-- cursor landing -- all three inputs clear it, per the project standard):
--
--   NEW_STASH   an item that ARRIVED in the stash -- quest reward, battle loot, a chest, a purchase.
--               Not a reshuffle: moving gear off a character and back is not news.
--   NEW_STOCK   an item a completed quest put on its sponsor's SHELF (models/quest.lua). The
--               campaign loop ends at a shop, and a shelf 40 rows deep does not announce which
--               three rows are the ones the last quest bought.
--
-- Keyed by item ID rather than per instance, because that is what survives a save (an instance is
-- rebuilt from { id, quantity, level } and carries nothing else -- models/save.lua) and what the
-- shop's catalog rows are keyed by anyway. The cost is that a second Iron Sword shares the first
-- one's mark, which is invisible in practice: stacks merge, and the mark clears on a look.
Player.NEW_STASH = "newItems"
Player.NEW_STOCK = "newStock"

function Player.markNew(player, kind, itemId)
    if not (player and kind and itemId) then return end
    player[kind] = player[kind] or {}
    player[kind][itemId] = true
end

function Player.isNew(player, kind, itemId)
    if not (player and kind and itemId) then return false end
    local marks = player[kind]
    return (marks and marks[itemId]) == true
end

-- The player has now looked at it. Returns true when a mark was actually cleared, so a caller can
-- persist only on a real change rather than on every frame the pointer sits still.
function Player.seeNew(player, kind, itemId)
    if not Player.isNew(player, kind, itemId) then return false end
    player[kind][itemId] = nil
    return true
end

-- Does the stash hold anything the player has not looked at yet? What the red dot on the Armory's
-- door reads (states/hub.lua), the same way Vendor.hasMarkedStock answers it for a shop's shelf: the
-- advancement panel names a quest's spoils once, on the way home, and the dot is what still says so
-- three screens later.
--
-- A mark is checked AGAINST THE STASH rather than trusted on its own. Marks are keyed by item id and
-- cleared by a look, so one for an id that is no longer in the stash (sold, or carried off to a
-- character's grid by some route that never rested a cursor on it) would otherwise light the door
-- forever, pointing at nothing.
function Player.hasNewStash(player)
    local marks = player and player.newItems
    if not marks or not next(marks) then return false end
    for _, item in ipairs(player.stash or {}) do
        if marks[item.id] then return true end
    end
    return false
end

-- Pull the item at `index` out of the stash and hand it back (nil if there is nothing there).
-- AN UNREAD PIECE CANNOT BE TAKEN OUT, and this is where that rule is enforced rather than in the
-- screens that would otherwise each have to remember it (models/identify.lua).
--
-- Unreadable means unusable: a piece nobody has identified cannot be equipped, given away or sold at a
-- shop, so it is dead weight until the company climbs out and pays to have it read. That delay IS the
-- feature -- it puts a satchel of unread blades on the scales every time the player decides whether to
-- take one more floor -- and a delay that any one of four equip paths forgets to honour is not a delay.
--
-- This function is that single funnel: the cell drop, the auto-equip, the partial-stack move, the drag
-- onto a portrait and the shop's sell-back all come through here to get the item off the shelf. So a
-- husk cannot be equipped, given away, OR sold, and the last of those is deliberate rather than
-- incidental -- selling one unnamed would be the shortest path through the Touchstone and it would go
-- around it. The only way an unread piece stops being one is Identify.read, which re-stamps it in place
-- and never moves it, so this guard never sees the moment it stops applying.
--
-- The screens still say so out loud (ui/panels/party.lua): a refusal with no sentence attached reads as
-- a dropped input rather than a rule.
-- THE FUNNEL ITSELF, over whichever list it is handed. Split out when the pack arrived, and the
-- paragraph above is the whole reason it was split rather than copied: a second body carrying a second
-- copy of the husk guard is a guard that can fall out of step with itself, which is the one thing that
-- argument says a delay cannot survive. One body, two containers, one refusal.
function Player.takeFromList(list, index)
    if not list or not list[index] then return nil end
    if require("models.identify").isUnidentified(list[index]) then return nil end
    return table.remove(list, index)
end

function Player.takeFromStash(player, index)
    return Player.takeFromList(player and player.stash, index)
end

function Player.takeFromPack(player, index)
    return Player.takeFromList(player and player.pack, index)
end

-- How many of `itemId` the company already holds, counted the way the player would count it: every
-- copy loose in the stash plus every copy worn in a body's grid, with a stack worth its `quantity`.
-- Returns the total and, beside it, the two halves it is made of, because they are not the same fact
-- to a player -- three potions in the pile are three potions to spend, three potions spread over three
-- grids are already committed -- and the caller decides which of that is worth saying (ui/panels/shop.lua
-- names the split under a price).
--
-- Unidentified husks count. A husk IS a copy of whatever it turns out to be, and one already in the
-- stash is exactly the reason not to buy another (models/identify.lua re-stamps in place, so the id is
-- true the whole time it is unread).
function Player.ownedCount(player, itemId)
    if not (player and itemId) then return 0, 0, 0 end
    local stashed, worn = 0, 0
    -- BOTH LOOSE LISTS COUNT AS ONE FIGURE. The question every caller is asking is "do I already own
    -- one of these" -- the shop before it sells you a second, the road cart before it does -- and which
    -- of the two containers a spare is lying in is not part of that answer. The bag is the one that
    -- matters underground, where the cart is: a company told it has three on the shelf, nine floors
    -- from the shelf, has been told about somebody else's property.
    for _, item in ipairs(player.stash or {}) do
        if item and item.id == itemId then stashed = stashed + (item.quantity or 1) end
    end
    for _, item in ipairs(player.pack or {}) do
        if item and item.id == itemId then stashed = stashed + (item.quantity or 1) end
    end
    for _, char in ipairs(player.roster or {}) do
        for cell = 1, Character.MAX_INVENTORY do
            local item = (char.inventory or {})[cell]
            if item and item.id == itemId then worn = worn + (item.quantity or 1) end
        end
    end
    return stashed + worn, stashed, worn
end

-- Gain a companion. The one path by which the player ADDS a character to the roster after the
-- starting roster -- a prologue recruit (the knight sworn in the village, the gladiator bested on the
-- sand), and how a class line's main companion joins. Instantiates a fresh copy from the blueprint,
-- refuses a duplicate of one already owned, and hands the newcomer the company's MEDIAN experience so
-- a late recruit is not a level-1 liability -- see Experience.medianOf for why the median and not
-- either extreme. Joining the roster IS joining the company -- there is no cap to be turned away by and
-- no second list to be added to. Returns the instance, or nil if the id was already on the roster.
-- Persistence is the caller's call (unlike Quest.complete), so a recruit granted mid-prologue is
-- saved at the next real save point.
--
-- The median is taken BEFORE the newcomer is on the roster, or they would be counted in the company
-- they are being measured against -- which on a one-member company reads their own zero and hands a
-- recruit joining a veteran avatar nothing at all.
--
-- IT USED TO TAKE A CURVE. A third argument named which XP step the inherited median resolved against,
-- because the descent levelled on a steeper ladder than the campaign and a recruit read on the wrong one
-- arrived above the veterans it was measured against. There is one ladder now (Experience.STEP), so the
-- median and the level it buys are the same fact on every path in.
function Player.recruit(player, charId)
    local Experience = require("models.experience")
    player.roster = player.roster or {}
    for _, char in ipairs(player.roster) do
        if char.id == charId then return nil end
    end
    local joining = Experience.medianOf(player.roster)
    local char = Character.instantiate(charId)
    char.xp = joining
    player.roster[#player.roster + 1] = char
    Experience.resolve(char)
    -- One level for the whole company now (Player.companyLevel): a newcomer joins at it, bonuses rolled.
    if Experience.PARKED then
        require("models.growth").resolve(char, Player.companyLevel(player),
            { seed = require("models.seed").base(player), native = true })
    end
    -- Announce the newcomer in the next conversation to play: "[<name> has joined your Party]" folded
    -- onto the end of that scene (models/conversation.lua). Required lazily so this stays the low-level
    -- model it is -- the queue is display-only data, and a scene always follows a recruit.
    require("models.conversation").noteJoin(char)
    return char
end

-- Lose a companion. The counterpart to Player.recruit, and for most of this game's life it did not
-- exist -- the roster was strictly append-only, on the reasoning that a party member is earned and
-- never taken away. What changed that was models/temptation.lua, where a companion argued into enough
-- bargains stopped following the player; that model is cut and this has NO CALLER now. It is kept
-- rather than deleted because "a companion leaves, and here is exactly what she takes with her" is a
-- decided question with a spec behind it (tests/extraction_spec.lua leans on the same bound-item rule),
-- and re-deciding it later would be strictly harder than leaving the answer standing.
--
-- WHAT SHE LEAVES AND WHAT SHE TAKES. Ordinary equipment out of her grid goes back to the stash --
-- that gear was bought with the company's gold and she is not a thief. Her BOUND items do not: a bound
-- item is a signature relic, welded to its holder by every other path in the game (Item.isBound --
-- never moved, stowed, sold, or stolen), and the one unique object her whole line was written around
-- walking out on her body is the point rather than an oversight. It is the thing you lost by being who
-- you were.
--
-- Also scrubs the two ledgers that name a body by id and would otherwise keep naming a body that is
-- gone: `lastDeployed` (the deployment phase's opening pick) and `injuries`. `completedQuests` is
-- deliberately untouched -- her recruit quest still happened.
--
-- `opts.withKit` LEAVES THE GEAR ON THE BODY, and it exists for the one caller that is not a departure:
-- a descent's dead (states/game.lua's buryLost). A companion who walks out is somewhere, and handing
-- back the company's gear on the way is what an honest one does. A body whose downed window ran out is
-- lying on a floor of the descent with its pack still on, and a run that got its Mailpiercer back off
-- the corpse it could not reach in time would be a run where the countdown cost a seat and nothing
-- else. What makes the window worth sprinting into is that the kit is down there with them.
--
-- Returns true if she was there to lose. Persistence is the caller's call, like Player.recruit.
function Player.release(player, charId, opts)
    if not (player and charId) then return false end

    local index
    for i, char in ipairs(player.roster or {}) do
        if char.id == charId then index = i break end
    end
    if not index then return false end

    local char = table.remove(player.roster, index)

    -- Indexed 1..MAX_INVENTORY, never `pairs`: the grid is a SPARSE array (any cell may be nil) and
    -- models/character.lua says so at the top of the file -- pairs would skip past a hole and stop.
    if not (opts and opts.withKit) then
        for cell = 1, Character.MAX_INVENTORY do
            local item = char.inventory and char.inventory[cell]
            if item and not Item.isBound(item) then
                Player.addToStash(player, item)
                char.inventory[cell] = nil
            end
        end
    end

    local kept = {}
    for _, id in ipairs(player.lastDeployed or {}) do
        if id ~= charId then kept[#kept + 1] = id end
    end
    player.lastDeployed = kept

    if player.injuries then player.injuries[charId] = nil end
    -- ...and the bond with the avatar goes with the body (dismissed, or fallen on a wipe -- Descent.wipe
    -- releases through here too).
    require("models.bond").forget(player, charId)

    return true
end

-- The created avatar wears one of two bodies (`player.body`, 1 or 2 -- which sprite set, chosen at
-- character creation; body 1 is the default when creation was skipped). That choice lives on the player,
-- NOT the avatar blueprint, so it has to be re-stamped onto the avatar instance every time one is built:
-- freshly in the prologue (states/prologue.lua) and again after a save/load, where restoreCharacter
-- rebuilds every roster member from its blueprint and would otherwise leave the avatar on body 1's art.
--
-- The sprite must be a LOADED IMAGE, not a path string: the board draws a unit only when char.sprite is
-- userdata (ui/battle_map.lua drawUnits), so a bare path reads as "no art" and falls back to the letter
-- token. So it is loaded here exactly as Character.instantiate does, and the raw paths are kept on the
-- *Path fields to match the instance shape (the debug editor and Save both read those).
function Player.applyAvatarBody(player)
    if not player then return end
    local body = (player.body == 2) and 2 or 1
    for _, char in ipairs(player.roster or {}) do
        if char.id == "character_avatar" then
            char.spritePath = "assets/chars/avatar_" .. body .. ".png"
            char.portraitPath = "assets/portraits/avatar_" .. body .. ".png"
            char.sprite = Sprite.load(char.spritePath)
            char.portrait = Sprite.load(char.portraitPath)
        end
    end
end

-- Build fresh mutable player state for a new game.
function Player.new()
    local roster = {}
    for _, charId in ipairs(Player.defaults.startingRoster) do
        roster[#roster + 1] = Character.instantiate(charId)
    end

    local player = {
        gold = Player.defaults.gold,
        -- The run's coin (models/scrip.lua), zero in town. Declared here rather than left nil so the
        -- field exists on every player the moment one is made -- Save.snapshot writes the whole shape,
        -- and a purse that springs into existence on the first descent is a purse that reads as absent
        -- to anything asking before then.
        scrip = 0,
        prestige = Player.defaults.prestige,
        -- The created avatar's body (1 or 2 -- which sprite set, not a gender) and typed name, both
        -- chosen at character creation (states/character_creation.lua); nil until then. The name is
        -- also copied onto the avatar instance (char.name), which is what the roster and dialogue
        -- read -- see Save.snapshotCharacter.
        body = nil,
        name = nil,
        -- Who this player IS to other players, as opposed to what they call themselves. Builds are
        -- attributed with it so a player is never matched against their own team (models/builds.lua),
        -- and `name` cannot do that job: it is typed at creation, changeable, and two people will
        -- pick the same one. Generated once and then persisted -- see Player.authorId.
        authorId = nil,
        -- WHAT THIS PLAYTHROUGH IS MADE OF (models/seed.lua). Everything the game rolls hangs off it --
        -- the ground each floor is carved into, the deal of houses across the circles, the guard over a
        -- dropped pack -- so two saves on this number walk the same rift. Minted here because a game is
        -- random exactly once, when it begins; every later roll derives.
        seed = require("models.seed").roll(),
        -- How many descents this lap has begun, which is what keeps two runs in one playthrough from
        -- being one run played twice (Seed.run). Reset by New Game+ along with the lap, never lowered
        -- otherwise -- a run that ended is still a run that was dealt.
        runsStarted = 0,
        -- HOW MANY TRIPS HAVE COUNTED (models/gate.lua's Gate.homecoming): a homecoming that won a fight
        -- or ended in a wipe. What the city schedule, the Ward's rest and the opening purse read --
        -- `runsStarted` above moves on every descent BEGUN, empty dips included, and keeps seeding runs.
        tripsCounted = 0,
        -- The trip the opening purse was last topped up on (states/gate.lua). Nil until the first descent.
        purseTrip = nil,
        -- The roster IS the company: everyone owned marches, and the deployment phase picks
        -- MAX_FIELD of them per battle. Unbounded, and there is no second list beside it.
        roster = roster,
        lastDeployed = {}, -- char ids fielded last battle; the deployment phase's opening pick (Player.noteDeployed)
        stash = {}, -- unequipped items; unbounded (see Player.addToStash)
        -- WHAT THE COMPANY IS CARRYING underground: the trip's finds (see Player.packOpen). Unbounded,
        -- lost on a wipe (Descent.wipe), and emptied onto the shelf every time a company climbs out.
        pack = {},
        completedQuests = {}, -- quest id -> true; keeps finished quests off the board AND is a vendor's standing (Quest.sponsorProgress)
        -- (THE POSTINGS IN HAND STOOD HERE.) Spent on taking one and put back on finishing it;
        -- deleted with the Bounty Board. A save written while it existed carries a `bounties`
        -- table nothing reads.
        -- Standing with each house, as { [vendorId] = circles cleared }: what a descent banks at
        -- extraction, added to the completed-quest count by Quest.sponsorProgress. The shelf, the
        -- forge's ceiling and the ability bench all open on the sum.
        standing = {},
        -- THE DEEPEST FLOOR THIS COMPANY HAS EVER STOOD ON. Written when the party arrives on a board
        -- (models/descent.lua's Descent.reached) and never lowered, so it outlives the run that set it --
        -- which `descentRun.cleared` does not, since a finished descent takes the run with it.
        --
        -- WHAT READS IT is the city growing: the Cafe opens at floor two and the Forge at floor four
        -- (models/building.lua's `unlockDepth`). It was INERT for a while -- the descent's old depth
        -- record, from back when a run banked into the campaign save and levelled the company off the
        -- record so it could not be farmed -- and it survived that era unread because Save.snapshot
        -- writes the whole shape. The descent is the campaign again, so it means what it always meant.
        deepest = 0,
        -- THE DESCENT THIS COMPANY IS IN THE MIDDLE OF: the floor stack, the shuffled circles, the maps
        -- it has made and whatever it dropped down there (models/descent.lua's Descent.new). Nil until
        -- the sponsor at the gate sends them down for the first time.
        --
        -- On the PLAYER because there is one company and one save now. It used to be a throwaway profile
        -- in a file of its own, back when the descent was a separate mode that banked nothing; the
        -- prologue's avatar and her sworn knight walk into the city and down the stair, so the run is
        -- something this player owns like its gold and its roster.
        descentRun = nil,
        -- (THE MAP BOOK, `floors`, stood here from 2026-09-17 to 2026-10-24, while the rift was one
        -- persistent place. The rift resets every run now and a run keeps its own boards (`run.floors`,
        -- models/descent.lua's Descent.keepFloor); an old save's field is dropped on load.)
        -- ISELLE'S TALLY: how far the rift has gone unpruned (models/descent.lua's Descent.count). It
        -- climbs when the company comes back up early and falls when it goes deeper or seals a circle,
        -- and at Descent.COUNT_MAX the stair stops being an exit.
        --
        -- On the PLAYER rather than on the run above it, and the reason is the same one that put the run
        -- here: there is one company and one save. A run ends -- and under an extraction descent it ends
        -- every time anybody walks out -- while the state of the rift does not. A tally that reset with
        -- the expedition would be a number the city could never finish reading.
        count = 0,
        -- WHAT THIS COMPANY LEFT ON A FLOOR IT CANNOT WALK BACK TO. A rift closes when the company
        -- leaves it -- by the stair or by dying -- so a pile dropped on floor nine has no floor nine to
        -- wait on; it waits HERE instead, tagged with the depth, and is re-seated on the next run that
        -- gets that deep (models/descent.lua's Descent.strandPacks). Empty for a company that has never
        -- lost anything, which is what a lucky one reads as too.
        lostPacks = {},
        -- What each body is still carrying from a fight it went down in, as
        -- { [charId] = { "injury_blood_loss", ... } } (models/injury.lua). A LIST of named kinds, not a
        -- count -- it was a count until 2026-09-22, and models/save.lua reads the old shape as that many
        -- Blood Loss. Caps the healing anything underground can do, and only the Ward empties it.
        injuries = {},
        -- ...and whether anybody ever has been, which the ledger above cannot answer once the bones are
        -- set. What reads it is the one-time coach that teaches the mark on the bar (states/game.lua's
        -- inflictInjuries). One-way, so the lesson is taught exactly once ever.
        injured = false,
        -- ...and the same for the SECOND lesson: the first injury that carries a badge rather than a
        -- band. Two one-time lessons, two ledgers -- see models/injury.lua's Injury.everBadged.
        injuredBadge = false,
        -- THE OTHER THING THE CATHEDRAL FIXES (models/curse.lua). `cursed` is the same one-way mark as
        -- `injured` above, for the same reason: it gates the rite's line on the Cathedral's desk, and a
        -- gate that read a live count would take the room off the desk the moment the last hex was
        -- lifted -- which is the moment the player has just learned what the room is.
        cursed = false,
        -- ...and what the priests are holding while they work on it: { item, left } per piece committed
        -- to the free rite, `left` being trips still to serve (Curse.commit / Curse.tickRites). These
        -- items are in no grid and in no stash while the rite runs, so this list is the only place they
        -- exist -- which is why it is saved rather than derived.
        rites = {},
        meal = nil,           -- the one supper bought at the Cafe and not yet eaten through (models/meal.lua)
        recipes = {},         -- item id -> tier level; a consumable bought at its vendor comes at this level
        newItems = {},        -- item id -> true; arrived in the stash and not yet looked at (Player.markNew)
        newStock = {},        -- item id -> true; put on a vendor's shelf by a quest and not yet looked at
        -- Which classes' racks the counter has already announced (Market.markOpened). A watermark
        -- rather than a diff: a companion joins on a floor, far from the city where their class's
        -- blades appear, so there is no moment standing in the shop to wrap.
        marketRacks = {},
        visitedVendors = {},  -- vendor id -> true; a shop plays its intro scene the first time only (states/hub.lua)
        announcedDisciplines = {}, -- discipline id -> true; a vendor announces a newly unlocked discipline once (states/hub.lua)
        -- Story flags, as a plain set of id -> true. Written by a conversation choice's
        -- `effect = { flag = ... }` (models/story_effect.lua) and read back by a scene's
        -- `when = { flag = ... }` (models/conversation.lua). This is the general-purpose "something
        -- happened once" ledger; the three above are older, narrower versions of the same idea that
        -- predate it and are left alone rather than folded in.
        flags = {},
        ngPlus = 0,           -- completed campaigns carried forward; see Player.newGamePlus
    }

    -- Forging stock is a stack on the shelf (models/material.lua), so the opening ore takes its slots
    -- there like anything else the company owns.
    for matId, count in pairs(Player.defaults.startingMaterials or {}) do
        Player.addMaterial(player, matId, count)
    end

    -- The opening roster counts as "fielded last battle", so the deployment phase's first open
    -- stands them up rather than facing a new player with an empty board.
    for _, charId in ipairs(Player.defaults.startingRoster) do
        player.lastDeployed[#player.lastDeployed + 1] = charId
    end

    for _, itemId in ipairs(Player.defaults.startingStash or {}) do
        Player.addToStash(player, Item.instantiate(itemId))
    end

    -- The opening purse becomes the stash's gold stack (Player.bindGold).
    return Player.bindGold(player)
end

-- ---------------------------------------------------------------------------
-- Progression: gold, prestige
-- ---------------------------------------------------------------------------

-- GOLD IS A STACK, AND `player.gold` IS A VIEW ONTO IT (2026-11-24).
--
-- The coin is an item (data/materials/material_gold.lua): one stack in the stash in town, taking a slot,
-- and one in the BAG underground. None goes down the stair -- the bag starts every run empty -- so what
-- a company spends down there is what it found down there, a wipe loses it with the bag, and climbing
-- out lands it on the shelf (Player.unpack merges the two stacks).
--
-- A VIEW RATHER THAN A REWRITE. A hundred-odd sites read and write `player.gold` -- the shops, the
-- Forge, the road merchant, a Mammonite paying for a blow -- and every one of them means "the coin this
-- company can reach right now". A metatable answers that question for all of them: reading `gold` sums
-- the stack in the container Player.packOpen names, writing it sets that stack (removing it at zero).
-- Only players built by Player.new or Save.restore are bound; a test's plain `{ gold = 0 }` stays a
-- plain number, which is what it was written against.
local function goldList(player)
    if Player.packOpen(player) then
        local pack = rawget(player, "pack")
        if not pack then pack = {}; rawset(player, "pack", pack) end
        return pack
    end
    local stash = rawget(player, "stash")
    if not stash then stash = {}; rawset(player, "stash", stash) end
    return stash
end

local function goldOf(list)
    local Material = require("models.material")
    local n = 0
    for _, it in ipairs(list) do
        if Material.isCurrency(it) then n = n + (it.quantity or 0) end
    end
    return n
end

local function setGold(player, value)
    local Material = require("models.material")
    local list = goldList(player)
    value = math.max(0, math.floor(tonumber(value) or 0))
    local kept = false
    for i = #list, 1, -1 do
        local it = list[i]
        if Material.isCurrency(it) then
            if kept or value == 0 then
                table.remove(list, i)
            else
                it.quantity, it.maxStack, kept = value, math.huge, true
            end
        end
    end
    if not kept and value > 0 then list[#list + 1] = Material.instantiate(Material.GOLD, value) end
end

local GOLD_VIEW = {
    __index = function(player, key)
        if key == "gold" then return goldOf(goldList(player)) end
    end,
    __newindex = function(player, key, value)
        if key == "gold" then setGold(player, value) else rawset(player, key, value) end
    end,
}

-- Bind `player`'s gold to its stack, folding a raw `gold` number in. A save written before gold was an
-- item carries only the number, which goes onto the shelf; a newer save carries the stack AND the number
-- (Save.snapshot still writes it), and the number is dropped so the coin is not counted twice. Returns
-- the player.
function Player.bindGold(player)
    if not player or getmetatable(player) == GOLD_VIEW then return player end
    local raw = rawget(player, "gold")
    rawset(player, "gold", nil)
    local Material = require("models.material")
    local hasStack = false
    for _, list in ipairs({ rawget(player, "stash") or {}, rawget(player, "pack") or {} }) do
        for _, it in ipairs(list) do
            if Material.isCurrency(it) then hasStack = true; it.maxStack = math.huge end
        end
    end
    setmetatable(player, GOLD_VIEW)
    if not hasStack and (tonumber(raw) or 0) > 0 then
        local stash = rawget(player, "stash") or {}
        rawset(player, "stash", stash)
        stash[#stash + 1] = Material.instantiate(Material.GOLD, raw)
    end
    return player
end

function Player.addGold(player, amount)
    player.gold = player.gold + amount
end

-- Deduct `amount` if the player can afford it. Returns true on success, false (and
-- charges nothing) if they cannot -- callers branch on this rather than pre-checking.
function Player.spendGold(player, amount)
    if amount > player.gold then return false end
    player.gold = player.gold - amount
    return true
end

-- LEVELS ARE EARNED PER BODY NOW, and this is what is left of the function that used to hand them out.
--
-- `Player.addPrestige` and `Player.syncLevels` are gone. Prestige was one number doing two jobs -- it
-- set every roster member's level AND measured campaign standing -- and both halves have moved:
--
--     level     -> models/experience.lua. A body earns it by acting and by felling, resolved at the
--                  end of every fight (states/game.lua), so two members of the same company can and do
--                  differ. That is the point; it is why the bench share and the recruit rule exist.
--     standing  -> Player.questsCompleted. What buildings, quest gates and conversations read.
--     danger    -> models/calendar.lua's day. What the world scales on.
--
-- What survives is the CATCH-UP: `Growth.resolve` still has to run over the roster on load, because a
-- body whose xp was banked by a version that did not resolve it -- or a member migrated in from an
-- older save -- would otherwise sit at level 1 holding a thousand experience. Idempotent, so it costs a
-- comparison per member on a company already up to date.
--
-- Returns the members that actually advanced, in the same shape the advancement overlay has always
-- read: { char, fromLevel, toLevel, class, classes, gains }.
function Player.resolveLevels(player)
    local Experience = require("models.experience")
    if Experience.PARKED then return Player.levelCompany(player) end
    local summaries = {}
    for _, char in ipairs((player and player.roster) or {}) do
        local summary = Experience.resolve(char)
        if summary then summaries[#summaries + 1] = summary end
    end
    return summaries
end

-- ---------------------------------------------------------------------------
-- THE COMPANY'S LEVEL IS THE QUESTS IT HAS WON (2026-12-18, the author).
-- ---------------------------------------------------------------------------
--
-- "The character levels will be equal to the quests completed. After each victory everyone levels up."
-- One counter, `player.questsWon`, advanced by QuestRun.complete when a posting's boss falls -- an
-- abandon, a wipe or a rout counts nothing -- and every body on the roster stands at one more than it,
-- bench and newcomers included. Level 1 is the company that has won nothing yet (Act 0 is not a
-- quest). Experience still accrues on the side and nothing reads it (Experience.PARKED).
--
-- A body is never levelled DOWN (Growth.resolve runs forward only), so a save made under the old climb
-- keeps the levels it had and simply waits for the count to pass it.
function Player.companyLevel(player)
    local Growth = require("models.growth")
    return math.max(1, math.min(Growth.LEVEL_CAP, 1 + ((player and player.questsWon) or 0)))
end

-- Bring every roster body up to the company's level, rolling each level's randomized bonus off the
-- save's seed (Growth.bonusFor). Returns the summaries of the bodies that advanced, in roster order --
-- the shape ui/panels/advancement.lua draws. Idempotent.
function Player.levelCompany(player)
    local Growth = require("models.growth")
    local summaries = {}
    if not player then return summaries end
    local target = Player.companyLevel(player)
    local seed = require("models.seed").base(player)
    for _, char in ipairs(player.roster or {}) do
        local summary = Growth.resolve(char, target, { seed = seed, native = true })
        if summary then summaries[#summaries + 1] = summary end
    end
    return summaries
end

-- A quest won: the count climbs and the company levels with it. Returns the level-up summaries.
function Player.winQuest(player)
    if not player then return {} end
    player.questsWon = (player.questsWon or 0) + 1
    return Player.levelCompany(player)
end

function Player.hasCompleted(player, questId)
    return (player.completedQuests or {})[questId] == true
end

-- How many quests this save has finished. CAMPAIGN STANDING, and the replacement for the half of
-- `player.prestige` that was never about power: building unlocks, quest gates and the conversation
-- predicate all ask this now (models/calendar.lua explains the split).
--
-- Numerically it is what prestige already was minus one -- prestige started at 1 and rose by 1 a quest
-- -- so every authored gate shifted by one when it moved across, and the values in data now mean
-- exactly what they say: `unlockLevel = 2` is two finished quests.
--
-- Counted rather than cached. The ledger is a set keyed by id (it has to be, since order is the
-- player's and a quest may be repeatable), and a parallel counter is one more thing New Game+ could
-- forget to reset.
-- HOW MANY TIMES THIS COMPANY HAS BEEN OUT AND FINISHED WHAT IT WENT FOR, by either door.
--
-- The one number the city grows on (models/building.lua's `unlockExpeditions`), and the one the hub
-- asks to decide whether an arrival is a coming home (Descent.markReturnedToCity). It reads BOTH doors
-- and takes the larger, which is what makes it survive the rift being parked without stranding a save
-- that was made while the rift was the game:
--
--   deepest floor       the rift's high-water mark (models/descent.lua's Descent.deepest)
--
-- IT READ TWO DOORS AND TOOK THE LARGER -- the Bounty Board's finished count beside the rift's depth --
-- because a company could once leave the city either way, and a gate that read only one of them would
-- have stranded a save made through the other. The board is deleted; there is one door.
--
-- IT USED TO BE DEPTH ALONE, under the name `unlockDepth`, and the rename is the point rather than
-- tidiness: the noun drifted the moment the stair stopped being the only way out of the city. A gate
-- called "depth" that a company could satisfy without ever going down is a gate whose name is a lie,
-- and the numbers on it (the Cafe at two, the Forge at four) were never about floors -- they were about
-- how many times the company had been out.
-- HOW MANY DESCENTS THIS COMPANY HAS BEGUN, which is the clock the city grows on (models/offer.lua).
--
-- Read off `runsStarted`, which models/seed.lua has been advancing per descent all along -- one call,
-- inside Descent.new, and only on a descent that is actually begun rather than resumed. In the CITY
-- that number is exactly "trips taken": you are only ever standing here between runs.
--
-- IT IS NOT `expeditionsOut`, and the two must not be confused. That one is `max(bounties, deepest)` --
-- how far DOWN this company has got -- which jumps several notches in one deep trip and never moves at
-- all for a company that farms floor one. This one only ever climbs by one, and only by coming home.
--
-- (2026-10-23) IT READS `tripsCounted` NOW, NOT `runsStarted`. A descent begun is not a trip taken:
-- walking onto the Gate screen and climbing straight back out advanced the city a room, ticked the Ward
-- and refilled the purse. A trip counts when it won a fight or ended in a wipe (Gate.homecoming).
function Player.tripsHome(player)
    return (player and player.tripsCounted) or 0
end

function Player.expeditionsOut(player)
    return require("models.descent").deepest(player)
end

function Player.questsCompleted(player)
    local n = 0
    for _ in pairs((player and player.completedQuests) or {}) do n = n + 1 end
    return n
end

-- CAMPAIGN STANDING ON THE SCALE THE DATA IS AUTHORED IN, which is one more than the quest count.
--
-- Prestige started at 1 and rose by 1 a quest, so `requiredPrestige = 4` on a quest blueprint has
-- always meant "three quests finished" -- and 91 quests, 12 buildings and a conversation predicate are
-- authored against that scale. Reading it back as `questsCompleted + 1` moves every one of those gates
-- onto the new source WITHOUT touching a single authored number, which is worth more than the tidier
-- name: a 91-file rename that subtracts one is 91 chances to be off by one, and the failure would be a
-- quest line that opens a beat early forever.
--
-- The field's NAME is now the only thing left of prestige in the data, and renaming it is a cosmetic
-- pass for later, not part of this change.
-- ...AND THE COUNT IT READS IS TOTAL CLASS LEVELS NOW, not finished quests.
--
-- The houses stopped posting work, so `questsCompleted` climbs only on the seven companion recruits and
-- would freeze the whole city at standing 8 forever. What replaced it has to be the same KIND of
-- number -- monotone, starting at one, rising as the campaign is played -- because 80 call sites and 60
-- data files read this through `requiredPrestige` / `unlockPrestige`, and the point of not renaming
-- them is that not one authored figure has to move.
--
-- Total class levels across the roster, summed rather than maxed, and the difference from every other
-- reading of the ladder in this codebase is deliberate. A shelf or a forge ceiling asks "how deep is
-- this company in ONE house", which is a question about a specialist, so those take the best holder.
-- Standing asks "how far along is this campaign", which is a question about the whole company -- and a
-- player who spread across four houses has come exactly as far as one who drove a single body deep.
--
-- The consequence, recorded because it is a real change rather than a translation: standing now climbs
-- on COMMITTING where it used to climb on FINISHING. A broad company reads as further along than a deep
-- one, which is arguably right and is certainly different.
function Player.standing(player)
    local Class = require("models.class")
    local total = 0
    -- Technique parked (Class.TECHNIQUE_PARKED): every body holds its level in every class, so the sum
    -- runs over the bodies -- each counts one class's worth, as a body standing in one house did.
    if Class.TECHNIQUE_PARKED then
        for _, char in ipairs((player and player.roster) or {}) do
            total = total + Class.classLevel(char, "novice")
        end
        return total + 1
    end
    for _, char in ipairs((player and player.roster) or {}) do
        for key in pairs(char.technique or {}) do
            total = total + Class.classLevel(char, key)
        end
    end
    return total + 1
end

-- ---------------------------------------------------------------------------
-- Vendor first-visit (the greeting scene each shop plays once; states/hub.lua)
-- ---------------------------------------------------------------------------

-- Whether the player has already opened this vendor's shop. The first time they do, the hub plays the
-- vendor's intro conversation before the shelf appears; this flag is what keeps it to once, across a
-- save/load (models/save.lua). Unknown vendors read as false (never visited).
function Player.hasVisitedVendor(player, vendorId)
    return (player.visitedVendors or {})[vendorId] == true
end

-- Record that the player has now opened this vendor's shop, so its intro never plays again.
function Player.markVendorVisited(player, vendorId)
    player.visitedVendors = player.visitedVendors or {}
    player.visitedVendors[vendorId] = true
end

-- Whether the player has already been told, at a vendor, that this discipline unlocked. A newly
-- unlocked discipline plays a one-time "the shelf just grew" scene the next time you walk into a
-- parent vendor (states/hub.lua); this flag keeps it to once, across a save/load. A discipline with
-- two parents announces at whichever vendor is opened first -- the flag is per discipline, not per
-- shelf, so the second parent does not repeat it. Unknown disciplines read as un-announced.
function Player.hasAnnouncedDiscipline(player, classId)
    return (player.announcedDisciplines or {})[classId] == true
end

-- Record that the discipline-unlocked scene has now played, so it never plays again.
function Player.markDisciplineAnnounced(player, classId)
    player.announcedDisciplines = player.announcedDisciplines or {}
    player.announcedDisciplines[classId] = true
end

-- This player's identity to OTHER players, minted on first use and kept from then on.
--
-- Lazy rather than assigned at Player.new so a save made before this existed grows one the first
-- time it is needed, instead of every old save losing its attribution.
--
-- The "local:" prefix is doing real work. When Steam is wired in the id should become the account
-- id, which is authoritative in a way a number this machine invented can never be -- so the two are
-- distinguishable on sight, and a build published under a local id is recognisable as one that
-- predates a real account rather than being silently trusted as one.
function Player.authorId(player)
    if not player.authorId then
        local rand = (love and love.math and love.math.random) or math.random
        player.authorId = string.format("local:%x%x", os.time(), rand(1, 2 ^ 30))
    end
    return player.authorId
end

-- ---------------------------------------------------------------------------
-- Materials (forging stock; see models/material.lua and models/forge.lua)
-- ---------------------------------------------------------------------------

-- MATERIALS ARE STACKS IN THE STASH AND THE PACK (models/material.lua), so every figure below is read
-- off those two lists and nothing keeps a second count beside them.

-- How many of material `id` the player holds (0, not nil, for one never seen), the shelf and the bag
-- together: the Forge in town bills either, since a company may have packed its ore at the Armory.
function Player.materialCount(player, id)
    local n = 0
    for _, list in ipairs({ player.stash or {}, player.pack or {} }) do
        for _, item in ipairs(list) do
            if item.id == id and item.type == "material" then n = n + (item.quantity or 1) end
        end
    end
    return n
end

-- Put `amount` of material `id` where Player.stow would put a find: the pack underground, the shelf in
-- town. Existing stacks top up first; a new stack takes a slot.
--
-- HELD TO Descent.carryMax, which has been unbounded since 2026-11-24, so this always lands everything
-- and returns 0. The leftover it returns is kept for a caller with a voice, should the bag ever take a
-- ceiling again -- a reward that silently fails to arrive reads as a bug.
function Player.addMaterial(player, id, amount)
    local Material = require("models.material") -- lazily, beside the descent require below
    local left = math.max(0, math.floor(amount or 0))
    if left <= 0 or not Material.get(id) then return 0 end
    -- Forging stock found underground opens the Blacksmith (models/keeper.lua). Coin is not stock.
    if id ~= Material.GOLD then require("models.keeper").noticeFind(player, "salvage") end
    local toPack = Player.findsToPack(player)
    local list
    if toPack then
        player.pack = player.pack or {}
        list = player.pack
    else
        player.stash = player.stash or {}
        list = player.stash
    end
    for _, existing in ipairs(list) do
        if existing.id == id and existing.type == "material" then
            local room = Material.MAX_STACK - (existing.quantity or 1)
            if room > 0 then
                local moved = math.min(room, left)
                existing.quantity = (existing.quantity or 1) + moved
                left = left - moved
                if left <= 0 then return 0 end
            end
        end
    end
    local cap = toPack and require("models.descent").carryMax(player) or math.huge
    while left > 0 and #list < cap do
        local stack = Material.instantiate(id, left)
        list[#list + 1] = stack
        left = left - stack.quantity
    end
    return left
end

-- Make the company's stock EXACTLY `counts` ({ [id] = n }, nil for none): every material stack comes
-- off the stash and the pack, and what is named goes back on the shelf. For a harness or a report that
-- has to seat a company at a known stock -- a pauper, or one rich enough that ore is not the question --
-- now that there is no single field to assign. Ids in id order, so the shelf lays out the same each time.
function Player.setMaterials(player, counts)
    for _, list in ipairs({ player.stash or {}, player.pack or {} }) do
        for i = #list, 1, -1 do
            if list[i].type == "material" and not require("models.material").isCurrency(list[i]) then
                table.remove(list, i) -- forging stock only; the gold stack is not stock
            end
        end
    end
    player.materials = nil
    player.stash = player.stash or {}
    local Material = require("models.material")
    local ids = {}
    for id in pairs(counts or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        -- Forging stock only: a count naming the gold id is ignored, so a "plenty of everything" table
        -- built off Material.defs does not quietly fatten the purse (Material.isCurrency).
        local left = Material.isCurrency(id) and 0 or math.floor(counts[id] or 0)
        while left > 0 and Material.get(id) do
            local stack = Material.instantiate(id, left)
            player.stash[#player.stash + 1] = stack
            left = left - stack.quantity
        end
    end
end

-- Can the player pay a `{ [id] = count }` material cost in full?
function Player.canAffordMaterials(player, cost)
    for id, count in pairs(cost or {}) do
        if Player.materialCount(player, id) < count then return false end
    end
    return true
end

-- Deduct a `{ [id] = count }` material cost if it can be paid in full. Returns true on success,
-- false (charging nothing) otherwise -- callers branch on this rather than pre-checking.
function Player.spendMaterials(player, cost)
    if not Player.canAffordMaterials(player, cost) then return false end
    -- The shelf before the bag, and a stack that runs dry gives its slot back. Walked backwards so a
    -- removal cannot skip the entry after it.
    for id, count in pairs(cost or {}) do
        local owed = count
        for _, list in ipairs({ player.stash or {}, player.pack or {} }) do
            for i = #list, 1, -1 do
                local item = list[i]
                if owed <= 0 then break end
                if item.id == id and item.type == "material" then
                    local take = math.min(owed, item.quantity or 1)
                    item.quantity = (item.quantity or 1) - take
                    owed = owed - take
                    if item.quantity <= 0 then table.remove(list, i) end
                end
            end
        end
    end
    return true
end

-- ---------------------------------------------------------------------------
-- Recipes (consumable tiers; see the Upgrade mode in ui/panels/shop.lua)
-- ---------------------------------------------------------------------------

-- The tier a consumable id has been upgraded to (0, not nil, for one never refined). Every future
-- purchase of that item comes at this level, so the recipe is per-type progression, not per-instance.
function Player.recipeLevel(player, id)
    return (player.recipes or {})[id] or 0
end

function Player.setRecipeLevel(player, id, level)
    player.recipes = player.recipes or {}
    player.recipes[id] = level
end

-- ---------------------------------------------------------------------------
-- Rest
-- ---------------------------------------------------------------------------

-- Refill every roster member's resource stats to full. Health and mana carry across the
-- battles *within* a quest -- attrition over a run is the point -- but reaching a town rests the whole
-- company. Called from states/hub.lua and states/gate.lua on entry. An injury is NOT cleared beside it
-- any more (the Ward does that now), so the refill fills against the injured ceiling rather than
-- through it -- which is the honest reading: a body that is still hurt still reads as hurt. So a
-- quest won or lost always leaves the party whole and this is why models/save.lua need not persist
-- current resources.
function Player.restore(player)
    local Injury = require("models.injury")
    -- The reserve, re-stamped onto the bodies before anything reads a ceiling. A save/load rebuilds
    -- every roster member from its blueprint, so `char.injuryShare` has to be written back from the
    -- player's ledger somewhere -- and this function already runs at every point a company is made
    -- whole, which is exactly the set of moments the stamp can be stale at. See Injury.stamp.
    Injury.stamp(player)
    for _, char in ipairs(player.roster or {}) do
        -- AN INJURY IS A CAP ON THIS REFILL, and this is the only seam it has (models/injury.lua). Health
        -- alone -- mana and stamina come back whole, because an injury is damage rather than
        -- exhaustion, and taking the caster's pool would silently disarm them instead of hurting them.
        --
        -- THE TWO TOWN CALLERS SEE NO CAP AT ALL, and that is not this function being bypassed: both
        -- Injury.healShare caps this, and the town no longer clears the ledger on the way in, so
        -- here the ledger is empty and every share is 1. The cap is for the callers that are still
        -- underground or mid-fight -- a battle retry, a body rebuilt from a resumed save -- which is
        -- exactly the set of moments an injury is supposed to still be true.
        local share = Injury.healShare(player, char.id)
        for _, stat in ipairs(Character.RESOURCE_STATS) do
            local resource = char.stats[stat]
            if type(resource) == "table" then
                -- A CEILING, not a floor -- it both fills up to the injured line and clamps down to
                -- it. Filling only was tried and is subtly wrong: an injured body that happened to end
                -- a run whole would sit at full health with a scar drawn across a bar it had already
                -- filled past, which says the injury is real and then shows it is not. The injury is a
                -- fact about the body, and the hub is where it gets looked at.
                if stat == "health" and share < 1 then
                    resource.current = math.max(1, math.floor((resource.max or 0) * share))
                else
                    resource.current = resource.max
                end
            end
        end
    end
end

-- What a CAMP on the road gives back, as a share of what is missing. Deliberately not 1: a full refill
-- every six stops is what made a board's attrition free, and free attrition is what made every offer on
-- the board a yes.
--
-- THE HISTORY MATTERS HERE, because this constant has been at both ends and both were wrong. The rest
-- guarantee first shipped no-opping entirely (it read a random-draw weight as a density floor, see
-- Overworld's guaranteedEntry), so a run's attrition was one-way and no board ever offered a refund.
-- Fixing that was right; it landed on a FULL refund at a guaranteed density, which is the other end --
-- one camp per two and a half fights, each one erasing everything the fights before it cost. The only
-- durable price of an overworld fight was then a body actually going down (models/injury.lua), so any
-- fight the company could win was free, and "should I take this detour" had one answer.
--
-- A SHARE OF MISSING rather than a flat amount, for two reasons. It scales with the company without
-- reading a level: a fresh party and a maxed one both get half their losses back, so the camp never
-- needs retuning against the growth curve. And it COMPOUNDS -- halving the gap twice leaves a quarter --
-- so a long board grinds the company down even though every camp is generous, which is exactly the
-- shape a run wants: the sixth fight costs more than the first.
Player.CAMP_SHARE = 0.5

-- Give back `Player.CAMP_SHARE` of every roster member's missing resources. The road's refund, as
-- against Player.restore's hub refill.
--
-- Injuries cap this the same way they cap the hub, and for the same reason -- an injured body's ceiling is
-- the injured line, not its max -- so a camp can never top someone past what the hub itself would give
-- them. Health alone answers to the injury; mana and stamina refill against their true max, because a
-- injury is damage rather than exhaustion (see Player.restore).
--
-- Rounds UP, so a camp always moves a bar it is shown moving. The rest reveal animates from a snapshot
-- taken before this runs (states/game.lua's restHeal), and a member one point down who healed zero would
-- watch a bar sit still while the game told them they had rested.
--
-- Returns nothing: the caller reads the live stats, and the panel took its "before" already.
--
-- ONE LOOP FOR THE CAMP AND ITS FORECAST (Player.campForecast), so the number the camp panel quotes
-- before the verb is pressed is the number the verb then pays, by construction. `visit` is handed each
-- resource with where it stands and where a camp would leave it.
local function eachCamped(player, share, visit)
    local Injury = require("models.injury")
    share = share or Player.CAMP_SHARE
    for _, char in ipairs(player.roster or {}) do
        local injury = Injury.healShare(player, char.id)
        for _, stat in ipairs(Character.RESOURCE_STATS) do
            local resource = char.stats[stat]
            if type(resource) == "table" then
                local ceiling = resource.max or 0
                if stat == "health" and injury < 1 then
                    ceiling = math.max(1, math.floor(ceiling * injury))
                end
                local cur = resource.current or ceiling
                local to = cur
                if cur < ceiling then
                    to = math.min(ceiling, cur + math.ceil((ceiling - cur) * share))
                end
                visit(char, stat, resource, cur, to)
            end
        end
    end
end

function Player.camp(player, share)
    eachCamped(player, share, function(_, _, resource, cur, to)
        if to > cur then resource.current = to end
    end)
end

-- RESTING WELL (2026-10-25): the camp's third verb, a full heal for gold -- Player.camp at a share of
-- one, so an injury still caps it exactly as it caps the half.
--
-- PRICED AGAINST WHAT A RUN BANKS (Spoils.GOLD_SCALE: a run that climbs out from floors 1-3 banks about
-- 500). 50 + 25 a floor is 75 / 100 / 125 on floors 1-3 -- 15-25% of that run, so a full heal is a
-- real bite out of the haul rather than a reflex -- and climbs with the purse below. TENTATIVE.
Player.REST_WELL_BASE = 50       -- TENTATIVE
Player.REST_WELL_PER_FLOOR = 25  -- TENTATIVE
Player.REST_WELL_SHARE = 1

-- What resting well costs on floor `depth`.
function Player.restWellPrice(depth)
    return Player.REST_WELL_BASE + Player.REST_WELL_PER_FLOOR * math.max(1, math.floor(tonumber(depth) or 1))
end

-- Pay for and take a full camp. Returns true, or nil and "gold" when the purse is short (nothing paid,
-- nothing healed).
function Player.restWell(player, depth)
    local price = Player.restWellPrice(depth)
    if not player or (player.gold or 0) < price then return nil, "gold" end
    Player.spendGold(player, price)
    Player.camp(player, Player.REST_WELL_SHARE)
    return true
end

-- WHAT A CAMP WOULD GIVE, without giving it: one row per roster member, `{ char, from, to, max }` in
-- health, plus `any` -- true when the camp would move ANY resource at all, mana and stamina included. The
-- camp panel quotes the rows (`16 -> 28`) and uses `any` to decide whether a heal is on offer at all.
function Player.campForecast(player, share)
    local rows, byChar, any = {}, {}, false
    eachCamped(player, share, function(char, stat, resource, cur, to)
        if to > cur then any = true end
        if stat == "health" and not byChar[char] then
            byChar[char] = true
            rows[#rows + 1] = { char = char, from = cur, to = to, max = resource.max or 0 }
        end
    end)
    return rows, any
end

-- Give back `share` of each MAXIMUM, flat, where Player.camp gives back a share of what is missing:
-- "heal a quarter of your health" and "half of every pool back" (Gluttony's stops, data/encounters/
-- encounter_the_carcass.lua and encounter_the_watering_hole.lua). `stats` narrows it to a list of
-- resource stats; omitted, every one. Capped by an injury the same way a camp is, and rounded up for the
-- same reason.
function Player.refill(player, share, stats)
    local Injury = require("models.injury")
    for _, char in ipairs(player.roster or {}) do
        local injury = Injury.healShare(player, char.id)
        for _, stat in ipairs(stats or Character.RESOURCE_STATS) do
            local resource = char.stats[stat]
            if type(resource) == "table" then
                local ceiling = resource.max or 0
                if stat == "health" and injury < 1 then
                    ceiling = math.max(1, math.floor(ceiling * injury))
                end
                local cur = resource.current or ceiling
                if cur < ceiling then
                    resource.current = math.min(ceiling, cur + math.ceil((resource.max or 0) * share))
                end
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Consumables (out-of-combat use; the overworld "Use Items" panel)
-- ---------------------------------------------------------------------------
--
-- Between battles a run's injuries carry (see Player.restore's note on attrition), and the only free
-- heal before the hub is a Rest tile. A restorative draught is the paid alternative: drink one on the
-- overworld to spend a flask from the satchel and top a member's pool back up. It pours the SAME
-- magnitude the item pours in combat (Combat.restorativeStat / Combat.restoreResource -- the one
-- classifier and the one refill helper both reflexes and casts use), but with no turn, no aim, and no
-- combat object -- there is no tempo to trade out here, so the only cost is the flask itself.
--
-- Only draughts that restore a resource are offered: a bomb, a net, a smoke pot do nothing a road can
-- feel, and Combat.restorativeStat returns nil for them, so they never reach this path. Combat is
-- required lazily (it is a heavy model, and nothing here runs at load), which also sidesteps any
-- load-order question about the two modules.

-- What resource drinking `item` would restore out of combat ("health" | "mana" | "stamina"), or nil
-- for a consumable that isn't a restorative. The single "what is in this flask" question, answered by
-- the same reader combat uses so a new draught is picked up by both for free.
function Player.restorativeStat(item)
    return require("models.combat").restorativeStat(item)
end

-- Whether drinking `item` would actually do `char` any good right now: it must be an in-stock
-- restorative whose matching pool is not already full. The guard the panel gates a use behind --
-- pouring a Healing Potion into a member already at full HP is pure waste out here, with none of the
-- tempo trade that can make an early quaff a real choice mid-fight.
function Player.canUseConsumableOn(char, item)
    local Combat = require("models.combat")
    if not (item and item.type == "consumable") then return false end -- a Heal SPELL is not a draught
    local stat = Combat.restorativeStat(item)
    if not (char and stat) or Combat.isDepleted(item) then return false end
    local res = char.stats and char.stats[stat]
    if type(res) == "table" then
        return res.current < Combat.unreservedMax(char, stat)
    end
    return true -- a plain-number stat has no ceiling to already be at
end

-- Drink one from `item`'s stack and pour its magnitude into `char`. Returns (amount, stat): `amount`
-- is what actually landed (0 if the pool was full). The stack's `quantity` is decremented here;
-- clearing an emptied stack from wherever it lived is Player.consumeRestorative's job (only the source
-- list knows where the flask sat).
function Player.useConsumableOn(char, item)
    local Combat = require("models.combat")
    local stat = Combat.restorativeStat(item)
    if not (char and stat) then return 0, nil end
    local ab = item.activeAbility
    local amount = ab.healing or ab.restore or 0 -- already leveled to a scalar at instantiate
    local restored = Combat.restoreResource(char, stat, amount)
    item.quantity = math.max(0, (item.quantity or 1) - 1)
    return restored, stat
end

-- Every restorative draught the company can reach out of combat, gathered from each member's grid,
-- the PACK they are carrying and the shared stash into one list for the overworld panel. Each entry is
-- { item = <instance>, where = "grid" | "pack" | "stash", char = <member or nil> } -- `char` names the
-- grid the flask sits in (nil for the two loose lists) and `where` says which list an emptied stack has
-- to be cleared from.
--
-- THE PACK IS SWEPT BEFORE THE SHELF AND IS NEVER NARROWED AWAY, which is the whole point of packing
-- one: a draught chosen at the Gate has to be drinkable on floor nine, or provisioning is a screen that
-- takes things away from you. `opts.stash = false` leaves the town's shelf in town and says nothing
-- about the bag. Order is
-- roster order then stash, each in grid/list order: stable, so the list doesn't reshuffle under the
-- cursor between opens. A depleted stack (quantity 0) is skipped, as combat's out-of-stock gate does.
--
-- `opts` NARROWS WHAT THE COMPANY CAN REACH, and is what makes an expedition a provisioned thing:
--
--   opts.party   the bodies whose grids count, instead of the whole roster
--   opts.stash   false to leave the town's shelf in town
--
-- Both default to the old behaviour, so a caller with no opinion -- the hub, every spec -- sees exactly
-- what it always saw. See the body for why each one is a leak underground.
function Player.partyRestoratives(player, opts)
    local Combat = require("models.combat")
    local out = {}
    local function consider(item, where, char)
        -- Only actual draughts, never a Heal/Cure SPELL that happens to declare `healing`: a spell isn't
        -- spent by drinking, and decrementing its (non-stack) quantity would corrupt it. Mirrors the
        -- `type == "consumable"` guard on Combat.carriedRestorative.
        if item and item.type == "consumable" and Combat.restorativeStat(item)
            and not Combat.isDepleted(item) then
            out[#out + 1] = { item = item, where = where, char = char }
        end
    end
    -- WHO IS REACHABLE, and underground it is the four who walked down rather than the whole roster.
    -- `opts.party` is the expedition (models/descent.lua's Descent.party); absent, it is everybody,
    -- which is the honest answer in town where the company is standing together.
    local bodies = (opts and opts.party) or (player and player.roster) or {}
    for _, char in ipairs(bodies) do
        for _, item in ipairs(Character.eachItem(char)) do consider(item, "grid", char) end
    end
    -- THE BAG, always. It is the company's own and it came down with them, so there is no `opts` that
    -- takes it away -- unlike the shelf below, which is a place rather than a thing they are holding.
    for _, item in ipairs((player and player.pack) or {}) do consider(item, "pack") end
    -- THE STASH IS IN TOWN AND STAYS THERE when `opts.stash` is false. That is the whole of what makes a
    -- trip provisioned rather than merely survived: a company underground can reach what it chose to
    -- carry, and the shelf it left behind is a walk up the stair away.
    --
    -- Default true, so the hub, the specs and every caller that has no opinion behave exactly as before
    -- -- the restriction is something the descent asks for, not something imposed on everybody.
    if not (opts and opts.stash == false) then
        for _, item in ipairs(player and player.stash or {}) do consider(item, "stash") end
    end
    return out
end

-- Use one gathered restorative `entry` (from Player.partyRestoratives) on `char`. Applies the draught,
-- decrements the stack, and clears an emptied one from its source: a spent stack in either LOOSE list
-- is removed from that list, while a spent GRID stack keeps its cell (combat leaves a depleted
-- consumable in place so a restock merges back into it -- the loadout is where a player would clear
-- it). Returns (amount, stat).
--
-- THE PACK IS ONE OF THE TWO LOOSE LISTS and testing only for "stash" was a real leak while it was:
-- the last draught out of the bag left a zero-quantity stack sitting in a slot forever, holding room
-- against a ceiling (Descent.carried counts slots) that a chest would later refuse to open for.
function Player.consumeRestorative(player, entry, char)
    local amount, stat = Player.useConsumableOn(char, entry.item)
    if entry.item.quantity <= 0 then
        local list = (entry.where == "stash" and player.stash)
                  or (entry.where == "pack" and player.pack)
        if list then
            for i, it in ipairs(list) do
                if it == entry.item then table.remove(list, i) break end
            end
        end
    end
    return amount, stat
end

-- ---------------------------------------------------------------------------
-- CASTING OUTSIDE A FIGHT
-- ---------------------------------------------------------------------------
--
-- THE GAP THIS CLOSES, in the words of the block directly above it: the Use panel gathers "every
-- restorative DRAUGHT the company can reach", and Player.canUseConsumableOn refuses anything else with
-- the comment "a Heal SPELL is not a draught". That was right about flasks and it meant there was no
-- path in the game for a CAST outside a battle -- so a priest carrying a Heal could do nothing with it
-- on a road, and the Exorcist's rite had nowhere to be used at all.
--
-- ONE FLAG OPENS THE WHOLE CLASS. An ability declares `outOfCombat = true` on its activeAbility and this
-- sweep finds it, exactly as its twin finds draughts. Heal, Cure, Revive and The Lesser Rite all light
-- up together the day somebody stamps them, and a new one is opted in by an author rather than by a
-- list here that could go stale.
--
-- WHY A SEPARATE SWEEP RATHER THAN WIDENING THE OTHER ONE. Because the two are spent differently and the
-- panel has to say so: a draught decrements a stack and is gone, and a cast spends a POOL that partly
-- refills between fights (Player.camp). Merging them would have produced one list whose rows meant two
-- different things about what you are giving up, which is the readout failure this file avoids
-- everywhere else.
--
-- WHAT IT COSTS IS WHAT IT COSTS IN A FIGHT -- no surcharge, authored decision. The brake is that mana
-- is itself a carried resource on an expedition: healing with it now is not having it for the next
-- fight, and camp only hands part of it back. Worth watching in play; it is the one number here that a
-- session of real descents could argue with.

-- Every ability the company can cast outside a battle, gathered from each member's grid into one list
-- for the overworld panel. Entries are { item, char } -- the caster is the body whose grid it sits in,
-- because an ability is a technique somebody knows rather than a thing that can be passed round.
--
-- NO STASH, and that is the difference from the draught sweep. A flask in the satchel can be handed to
-- anyone; a spell in the satchel is a book nobody has read. `opts.party` narrows to the four who walked
-- down, exactly as its twin does, so a trip stays provisioned.
function Player.partyAbilities(player, opts)
    local out = {}
    local bodies = (opts and opts.party) or (player and player.roster) or {}
    for _, char in ipairs(bodies) do
        for _, item in ipairs(Character.eachItem(char)) do
            local ab = item and item.activeAbility
            if ab and ab.outOfCombat then out[#out + 1] = { item = item, char = char } end
        end
    end
    return out
end

-- Can `caster` cast `item` right now, out here? Returns true, or false plus a reason the panel prints.
--
-- ONLY THE COSTS, because everything else Combat.itemBlockReason checks is about a board -- a target in
-- range, a turn not yet spent, a status that silences. None of those exist on a road, and asking about
-- them would refuse every cast for reasons that cannot be true.
function Player.canCastOutOfCombat(caster, item)
    local ab = item and item.activeAbility
    if not (ab and ab.outOfCombat) then return false, "not a road spell" end
    if not caster then return false, "nobody to cast it" end
    local Item = require("models.item")
    for _, cost in ipairs(Item.costs(ab)) do
        local pool = caster.stats and caster.stats[cost.stat]
        local have = (type(pool) == "table") and (pool.current or 0) or (pool or 0)
        if have < (cost.amount or 0) then
            return false, "not enough " .. tostring(cost.stat)
        end
    end
    return true
end

-- Pay for `item`'s cast out of `caster`'s pools. Returns true once every price is met and taken.
--
-- CHECKED IN FULL BEFORE ANYTHING IS SPENT, which matters for a two-pool cast: a crescent blade priced
-- in mana AND stamina must not take the mana and then find the stamina short, leaving the caster poorer
-- and the spell uncast. Combat's own spend path draws the same line.
function Player.payCastCost(caster, item)
    local ok, why = Player.canCastOutOfCombat(caster, item)
    if not ok then return false, why end
    local Item = require("models.item")
    for _, cost in ipairs(Item.costs(item.activeAbility)) do
        local pool = caster.stats and caster.stats[cost.stat]
        if type(pool) == "table" then
            pool.current = math.max(0, (pool.current or 0) - (cost.amount or 0))
        end
    end
    return true
end

-- THE ROAD'S OWN EFFECT CONTEXT, and it is deliberately tiny.
--
-- An ability's `effect` is written against Combat's fx table -- forty verbs about a board, a turn order
-- and a target standing on a tile, none of which exist out here. Faking one would mean forty stubs that
-- silently do nothing, which is the single worst failure shape this codebase has (a field that parses,
-- ships and does nothing). So an ability that works on the road declares a SECOND, smaller effect,
-- `roadEffect`, and says out loud what the road version of it is.
--
-- That is honest rather than lazy, and it is usually a different spell: The Lesser Rite in a fight lifts
-- a hex AND bursts, and on a road it lifts the hex -- there is nobody standing there to burn.
--
-- Four verbs, which is what the approved stock actually needs. Widen it when something wants more, and
-- never by adding a stub.
local function roadCtx(player, caster, target)
    local Combat = require("models.combat")
    return {
        player = player,
        caster = caster,
        target = target or caster,
        -- Pour into a pool, capped at the ceiling an injury may have lowered (Combat.unreservedMax, the
        -- one cap). Returns what actually landed, so a caller can say "+6 health" and mean it.
        restore = function(char, stat, amount)
            return Combat.restoreResource(char or target or caster, stat, amount or 0)
        end,
        heal = function(char, amount)
            return Combat.restoreResource(char or target or caster, "health", amount or 0)
        end,
        -- Take the worst hex off a body (models/curse.lua). The Lesser Rite's whole road behaviour.
        liftCurse = function(char)
            local Curse = require("models.curse")
            local worst = Curse.deepestOn(char or target or caster)
            if not worst then return nil end
            return Curse.lift(worst)
        end,
        say = function() end, -- the panel narrates from the return value; a hook needs no channel
    }
end

-- Cast `entry` (from Player.partyAbilities) on `targetChar`, out here. Pays first, then runs the road
-- effect. Returns true plus whatever the effect reported, or false plus a reason.
--
-- THE COST IS TAKEN BEFORE THE EFFECT RUNS and is not refunded if the effect finds nothing to do --
-- the same rule combat keeps, and the reason a cast at a body with nothing wrong with it is a mistake
-- the player is allowed to make. The panel's job is to make that mistake hard, not impossible.
function Player.castOutOfCombat(player, entry, targetChar)
    local item = entry and entry.item
    local caster = entry and entry.char
    local ab = item and item.activeAbility
    if not (ab and ab.roadEffect) then return false, "nothing happens out here" end
    local ok, why = Player.payCastCost(caster, item)
    if not ok then return false, why end
    return true, ab.roadEffect(roadCtx(player, caster, targetChar))
end

-- ---------------------------------------------------------------------------
-- Overworld items
-- ---------------------------------------------------------------------------
--
-- A small and deliberately open category: items whose whole effect is on the BOARD rather than in a
-- fight. One shape so far: PASSIVE -- a carried thing that changes the board while it is carried and
-- is spent by nothing. `visionBonus` (utility_torch) is the one; see Player.visionBonus above.
--
-- Read off the roster's grids AND the stash, because a board item belongs to the company rather than to
-- a body -- nothing here asks who is carrying it, unlike a combat item, which always does.
--
-- A SPENT shape lived here briefly and is worth recording rather than merely deleting: `extract`, on a
-- Smoke Bolt, bought a walk-out that kept the haul -- back when every exit but the objective voided it.
-- Walking out is free now (states/game.lua's toHub), so the charge had nothing left to buy and went
-- with the rule that justified it. A future spent item wants its own field and its own reason.

-- ---------------------------------------------------------------------------
-- What a lost fight costs
-- ---------------------------------------------------------------------------

-- NOTHING. That is the whole of it, and it is worth a heading of its own because a share used to live
-- here: Player.WIPE_LOSS, three quarters of a run's forging stock, plus a dropped pack and an injury on
-- every head. All three are deleted.
--
-- WHY. docs/the-count.md prices a NEED at nothing and a DECISION at a mark, and then charged the
-- FAILURE more than anything else in the game -- the bill always landing on the company that had just
-- lost. The page had already caught itself once on exactly this (the Inn's mending toll). A lost
-- expedition now costs marks on the count and nothing else (models/descent.lua's COUNT_WIPE), which is
-- a clock rather than a confiscation.
--
-- WHAT STILL READS THE ENTRY SNAPSHOT is Player.atRisk below, and it is NOT a leftover of this. The
-- stair toll spends it (states/game.lua's game:payToll): a gate that asks for a share of the HAUL has
-- to know which of the things a company is holding the run actually found, and that is the same diff.

-- WHAT THIS EXPEDITION HAS FOUND, as a map from the LIVE item instance to how many of it are at stake.
-- `before` is the entry snapshot -- the company exactly as it walked in.
--
-- ONE WRITER, AND ITS READERS MUST NOT DISAGREE. The stair's toll takes a share of THE HAUL and may
-- never reach into the kit somebody marched down with, and the count quoted at the gate is the size of
-- that same set (states/game.lua's game:payToll, game:haulPhrase) -- so the price and the pile it comes
-- out of are one function asked twice.
--
-- THE LOADOUT USED TO BADGE THEM TOO, and does not any more (ui/inventory_grid.lua, ui/pool_grid.lua,
-- ui/glyphs.lua's atRisk arrow, all deleted). The badge said "dropped if you fall", which was true
-- while a wipe left a pile and false from the day it stopped -- and re-pointing it at the toll would
-- have marked particular copies for a gate that asks for a NUMBER and picks the copies itself.
--
-- MEASURED AGAINST THE SNAPSHOT rather than tracked as a running tally, for the reason Player.loseHaul
-- gives below: no grant seam on the way in has to learn a new rule. A chest, a fight's spoils, an
-- event's gift and anything added later all land in the same places and none of them has to report.
--
-- GRIDS ARE CREDITED FIRST, then the stash, then the PACK, and that ordering is the whole of "leave
-- the grid". The entry allowance for an id is spent on what bodies are WEARING before it is spent on
-- anything loose, so a second iron sword found on floor three is the one at risk and the one a knight
-- marched in with is not.
--
-- THE PACK IS CREDITED LAST BECAUSE THAT IS WHERE A FIND SITS (Player.stow). The bag is the only
-- container a grant lands in underground, so whatever the allowance fails to cover ends up marked on
-- the pack's own copy -- which is the copy a wipe should take. The stash is spent before it and costs
-- nothing to spend: underground nothing lands on the shelf, so its contents are identical to entry and
-- its allowance is always fully covered. They are the same item, so which instance carries the mark is arbitrary -- what is not arbitrary
-- is that the count comes out of the loose pile rather than out of somebody's hand.
--
-- KEYED BY ID AND LEVEL, because a forged piece and its base are not the same thing to a player, and
-- reading them as one would let a +3 blade found on a floor pass as the plain one already carried.
--
-- QUANTITIES, NOT INSTANCES, which is why this returns a count per item rather than a list. A stack of
-- five draughts where the company marched in with two is three at risk and two safe, and dropping the
-- whole stack would bill the company for what it brought. The caller splits; see splitAtRisk.
--
-- BOUND ITEMS ARE NEVER AT RISK, on either side of the comparison. A signature relic is welded to its
-- bearer by every other path in the game -- never moved, stowed, sold or stolen -- and a wipe is not
-- the place to invent a way to part them. Skipped in the entry tally too, or the allowance for an id
-- would be spent on a copy that could never have been lost.
function Player.atRisk(player, before)
    local out = {}
    if not (player and before) then return out end
    local Item = require("models.item")
    local function key(it) return (it.id or "?") .. "#" .. tostring(it.level or 0) end
    -- FORGING STOCK IS NEVER COUNTED HERE either: the stair's toll does not price it, so a sack of ore
    -- cannot multiply what a find costs. (A wipe DOES take it since 2026-11-24 -- Descent.wipe empties
    -- the whole bag, ore included -- but that is the bag's rule, not this diff's.)
    local Material = require("models.material")
    local function exempt(it) return Item.isBound(it) or Material.isMaterial(it) end

    -- What was held at entry, by key -- and separately WHERE, by body and cell. Both are needed: the
    -- count decides how much is safe and the placement decides WHICH copy gets to be it.
    local was, placed = {}, {}
    for _, char in ipairs(before.roster or {}) do
        local cells = {}
        -- `pairs`, not a numeric walk: a live grid is keyed 1..9 with holes and the snapshot stores a
        -- sparse map. Both read the same this way.
        for cell, it in pairs(char.inventory or {}) do
            if it and it.id and not exempt(it) then
                was[key(it)] = (was[key(it)] or 0) + (it.quantity or 1)
                cells[cell] = key(it)
            end
        end
        if char.id then placed[char.id] = cells end
    end
    for _, it in ipairs(before.stash or {}) do
        if it and it.id and not exempt(it) then
            was[key(it)] = (was[key(it)] or 0) + (it.quantity or 1)
        end
    end
    -- ...AND WHAT WAS IN THE BAG WHEN THEY WALKED DOWN, which is the whole of "the provisions survive a
    -- wipe". A draught packed at the Gate draws an allowance here exactly as a blade on the shelf does,
    -- so pass two can never mark it -- and the law it holds ("nothing the company owned when it walked
    -- in is ever taken") is the same law, now held over a container that did not exist when it was
    -- written.
    for _, it in ipairs(before.pack or {}) do
        if it and it.id and not exempt(it) then
            was[key(it)] = (was[key(it)] or 0) + (it.quantity or 1)
        end
    end

    -- Spend `have` of the key's allowance and report what it did not cover.
    local function claim(k, have)
        local kept = math.min(was[k] or 0, have)
        was[k] = (was[k] or 0) - kept
        return have - kept
    end

    -- PASS ONE, POSITIONAL: a cell that held this exact thing at entry and still does keeps it, and
    -- keeps it BEFORE any other copy can spend the allowance.
    --
    -- Without this the arithmetic is still right and the MARK is wrong, which is worse than either. A
    -- knight who marched down with a blade in cell 1 and picked a second one up into cell 5 has three
    -- identical tables between his grid and the stash, and a plain walk credits them in whatever order
    -- it meets them -- so the badge could land on cell 1, which the player has had since town. What
    -- they need to be told is which cell they FILLED down here, and this is the only reading that
    -- answers that. Whole cells only: a stack that grew in place is settled in pass two, where the
    -- surplus is what gets marked.
    local safe = {}
    for _, char in ipairs(player.roster or {}) do
        local cells = char.id and placed[char.id]
        if cells then
            for cell, it in pairs(char.inventory or {}) do
                if it and it.id and not exempt(it) and cells[cell] == key(it)
                    and (was[key(it)] or 0) >= (it.quantity or 1) then
                    claim(key(it), it.quantity or 1)
                    safe[it] = true
                end
            end
        end
    end

    -- PASS TWO: everything else draws on what is left, grids before the stash. Spending the remaining
    -- allowance on what a body is WEARING before what is loose is the rest of "leave the grid" -- the
    -- surplus lands in the pile, which is where a find sits until somebody equips it.
    local function consider(it)
        if not (it and it.id) or exempt(it) or safe[it] then return end
        local gained = claim(key(it), it.quantity or 1)
        if gained > 0 then out[it] = gained end
    end
    for _, char in ipairs(player.roster or {}) do
        for cell = 1, Character.MAX_INVENTORY do consider((char.inventory or {})[cell]) end
    end
    for _, it in ipairs(player.stash or {}) do consider(it) end
    for _, it in ipairs(player.pack or {}) do consider(it) end
    return out
end

-- Take everything Player.atRisk named OFF the company and hand it back as a list. The stair's toll is
-- the only caller: it keeps its share and puts the rest straight back (states/game.lua's game:payToll).
--
-- A PARTIAL STACK IS SPLIT rather than surrendered whole: the live stack is decremented to what the
-- company brought and a copy carrying the surplus goes on the pile. A shallow copy is enough and is
-- deliberately not a fresh instantiate -- a husk waiting to be identified (models/identify.lua) carries
-- fields an id alone cannot rebuild, and the pile snapshots whatever it is handed anyway.
--
-- Grids are emptied by CELL, so a body's loadout keeps its shape: taking a found piece out of the
-- middle of a grid must leave a hole rather than shuffle everything up a slot and quietly rewire every
-- adjacency the player arranged (models/character.lua).
function Player.takeAtRisk(player, before)
    local risk = Player.atRisk(player, before)
    local out = {}
    -- The surplus, split off `it` and returned -- or nil when the whole thing goes and the caller has to
    -- unhook it from wherever it is sitting.
    local function surplus(it)
        local gained = risk[it]
        if not gained or gained >= (it.quantity or 1) then return nil end
        local copy = {}
        for k, v in pairs(it) do copy[k] = v end
        copy.quantity = gained
        it.quantity = (it.quantity or 1) - gained
        return copy
    end
    for _, char in ipairs((player and player.roster) or {}) do
        local inv = char.inventory or {}
        for cell = 1, Character.MAX_INVENTORY do
            local it = inv[cell]
            if it and risk[it] then
                local part = surplus(it)
                if part then
                    out[#out + 1] = part
                else
                    inv[cell] = nil -- a hole, never a shuffle: the grid's shape is the player's arrangement
                    out[#out + 1] = it
                end
            end
        end
    end
    -- Backwards, so removing an entry cannot move one this loop has not reached yet. The stash and the
    -- pack are emptied on identical terms -- one list, one rule -- because which of the two a marked
    -- copy is sitting in is a fact about where the company was standing when it picked the thing up,
    -- and not a fact about whether it is theirs.
    local function drain(list)
        for i = #list, 1, -1 do
            local it = list[i]
            if it and risk[it] then
                local part = surplus(it)
                if part then
                    out[#out + 1] = part
                else
                    table.remove(list, i)
                    out[#out + 1] = it
                end
            end
        end
    end
    drain((player and player.stash) or {})
    drain((player and player.pack) or {})
    return out
end

-- ---------------------------------------------------------------------------
-- The discovery ledger: what this company has seen come out of the rift
-- ---------------------------------------------------------------------------

-- WHAT IT IS FOR. This is the ledger of what the company has carried out of the rift, and it has ONE
-- reader now: models/bestiary.lua, which redacts a body's drop list down to the rows the player has
-- actually seen paid. A struck bar with a depth on it is how the book says there is more here.
--
-- IT USED TO BE A SHELF GATE, and that is what it was written for -- a counter would deal a weapon, a
-- utility or a piece of armor only once one had been hauled out, so the first of anything was earned
-- and every one after it was bought. That gate came off (docs/shelf.md): a found ware is dealt on its
-- class rung like everything else. The ledger outlived it because the book's question was never the
-- shelf's question -- "have I seen this paid" rather than "may I buy one".
--
-- ONE FLAT SET, `{ [itemId] = true }`, never a count and never a level. What is being remembered is
-- "this exists and I have held one", which is a fact about the CAMPAIGN and not about the stack in the
-- stash right now -- selling the last one does not un-discover it, and a +3 sword is the same discovery
-- as a +0 one because it is the same line on the same shelf.
--
-- STAMPED WHEN AN EXPEDITION ENDS, from both exits. The stair banks and a wipe now also comes home
-- with everything (docs/the-count.md), so both surface, and both discover. Not stamped at pickup: the
-- sentence the design is built on is that carrying a thing OUT is what opens its line, and while there
-- is no route that loses a haul today, a stamp at the surface stays correct if one ever returns.
-- ONE id into the ledger, and whether it was new. Split out of the sweep below because the sweep is
-- not the only way a thing gets discovered any more: breaking a piece underground (models/salvage.lua)
-- has to stamp it BEFORE it goes, or the surface sweep finds nothing in the stash and the counter line
-- that first copy opened is lost for good. Same mark, same dot, one place it is written.
function Player.markFound(player, itemId)
    if not (player and itemId) then return false end
    player.found = player.found or {}
    if player.found[itemId] then return false end
    player.found[itemId] = true
    -- (THE HOUSE IT BELONGS TO USED TO WEAR A DOT, on the argument that a discovery was new stock in
    -- the exact sense the mark was built for: a line that was not for sale before and is now. That
    -- stopped being true when the discovery gate came off (models/vendor.lua's lockReason) -- a found
    -- ware is dealt on its class rung whether or not one has ever been hauled up, so finding one opens
    -- no line and changes nothing about any counter. The dot would have said "something new here"
    -- about a row that was either buyable all along or still shut on a rung the find does not move,
    -- which is the failure states/hub.lua and models/market.lua were each cut for: A MARK IS ONLY EVER
    -- PUT ON SOMETHING THE PLAYER CAN WALK IN AND SEE, and it must be something they have not seen.
    -- What still marks NEW_STOCK is a rack that genuinely opened -- a companion joining
    -- (Market.markOpened) and a shelf diff (models/quest.lua).)
    return true
end

function Player.recordFound(player)
    if not player then return 0 end
    player.found = player.found or {}
    local added = 0
    local function mark(item)
        if item and item.id and Player.markFound(player, item.id) then added = added + 1 end
    end
    for _, char in ipairs(player.roster or {}) do
        for cell = 1, Character.MAX_INVENTORY do mark((char.inventory or {})[cell]) end
    end
    for _, it in ipairs(player.stash or {}) do mark(it) end
    return added
end

-- Has this company ever carried one of these out? Tolerant of a player with no ledger at all, which is
-- every save written before this existed.
function Player.hasFound(player, itemId)
    return (player and player.found and player.found[itemId]) == true
end

-- ---------------------------------------------------------------------------
-- Session lifecycle
-- ---------------------------------------------------------------------------

-- Establish `Player.active` and return it. With `fresh`, starts a new game and wipes any
-- save; otherwise resumes the save on disk, falling back to a new game when there is none
-- (or it is unreadable). Idempotent-ish: call it once per game start, not per state entry.
-- Begin a New Game+ on the finished run. Offered by states/credits.lua once the campaign's last quest
-- (`endsCampaign`) has been cleared.
--
-- What carries and what resets is the whole design, so it is spelled out rather than implied:
--
--   CARRIES -- the roster and their grids, the stash, gold, materials, recipe tiers, and above all
--   PRESTIGE. Prestige is character level (Player.syncLevels), so the company walks into the new run
--   at the power it finished at. It is also what every encounter's `composition` scales against, so the
--   board scales up to meet them; the carry-over is a head start, not a holiday.
--
--   RESETS -- the completed-quest ledger. Clearing it puts all seventy line slots back on the board,
--   re-locks the Gate Below (whose `requiredQuests` are unmet again), AND -- because a vendor's standing
--   IS its count of finished quests -- drops every shelf back to its opening stock, so the quest-gated
--   wares and the seven relics have to be earned a second time. One reset, and the ladder is a ladder again.
--
--   PERSISTS DELIBERATELY -- visited-vendor and discipline-announcement flags. Those exist to make a
--   one-time scene play once; replaying eight shop introductions is not a reward.
--
--   RESETS, for the same reason the quest ledger does -- the story flags. A one-time scene that a flag
--   made play once has to be able to play again on a board that is back to its opening state.
--
-- Recruits are left in the roster rather than un-recruited. Their quests return to the board, and
-- Player.recruit refuses a duplicate by design, so a re-run of a recruit quest pays its gold and its
-- scene and mints nobody -- which is the correct reading of meeting someone you already travel with.
-- Record that the campaign has been finished. Called from states/game.lua the moment the quest flagged
-- `endsCampaign` clears its objective, BEFORE the credits roll.
--
-- WHY NOT `ngPlus`, WHICH LOOKS LIKE THE SAME NUMBER. It is not: `ngPlus` counts campaigns finished AND
-- CARRIED FORWARD, and it is only incremented if the player accepts the offer on the credits screen. A
-- player who finishes the game and goes back to the menu -- the ordinary way to finish a game -- never
-- touches it. Anything gated on "have you beaten this" has to read a flag set by BEATING it, not by
-- choosing to play again.
--
-- Survives New Game+ on purpose, unlike the quest ledger and the flags, both of which reset there so
-- the campaign is a campaign again. What the player has done cannot un-happen: a
-- post-game door that closed when you started a second run would be the game taking a reward back.
function Player.finishCampaign(player)
    player = player or Player.active
    if not player then return nil end
    player.campaignsFinished = (player.campaignsFinished or 0) + 1
    Player.save()
    return player.campaignsFinished
end

-- Has this save ever reached the end? The gate on the post-game (states/menu.lua's Descent door).
--
-- Answers from the live player when there is one, and from the SAVE ON DISK when there is not -- which
-- is the case that actually matters, since the main menu asks this before anything has been started.
-- Save.peek reads the snapshot without instantiating a roster, so asking is cheap enough to do every
-- time the menu is rebuilt.
function Player.hasFinishedCampaign(player)
    player = player or Player.active
    if player then return (player.campaignsFinished or 0) > 0 end
    -- No live player: ask the DISK, and with slots that means asking every save rather than the one
    -- there used to be. "Has this install ever finished" is the honest reading of the question -- the
    -- post-game is a thing the person at the keyboard has done, not a property of whichever campaign
    -- happens to be loaded, which is the same argument Player.finishCampaign makes for the flag
    -- surviving New Game+.
    for _, entry in ipairs(Save.slots()) do
        if ((entry.snap and entry.snap.campaignsFinished) or 0) > 0 then return true end
    end
    return false
end

function Player.newGamePlus(player)
    player = player or Player.active
    if not player then return nil end

    -- A NEW LAP IS A NEW RIFT, and this line is the whole of how. The seed a lap runs under is the
    -- save's own seed folded with this count (models/seed.lua's Seed.lap), so incrementing it deals a
    -- different order of circles, a different set of grounds and a different deal of houses -- while
    -- ONE number still describes the entire save, second lap and all. Nothing is re-rolled and nothing
    -- extra is stored; a lap's seed is derived on every load and so cannot drift from what it was.
    player.ngPlus = (player.ngPlus or 0) + 1
    -- ...and the descents counted within the lap start over with it, or the first run of the second lap
    -- would be dealt as though it were the fourth.
    player.runsStarted = 0
    -- ...and the counted trips with them, which is what the city reads (Player.tripsHome).
    player.tripsCounted = 0
    player.purseTrip = nil
    player.completedQuests = {}
    player.flags = {}
    -- The post-quest advancement overlay is owed to the run that just ended, not to the new one.
    player.pendingSummary = nil
    -- Every shelf just dropped back to its opening stock, so nothing on one is new any more. The
    -- stash's own marks carry, along with the stash.
    player.newStock = {}

    -- THE CLOCK STARTS OVER. It used to be load-bearing: there were forty days, the last campaign had
    -- spent all of them, and without this line New Game+ opened on a hub that was already past its own
    -- deadline. The deadline is retired (models/calendar.lua) so nothing breaks if the number carries --
    -- but a second campaign that opens on day 214 is reporting the first one's bookkeeping, and the day
    -- is still what an encounter's `minDay` reads. A new campaign begins in the morning.
    --
    -- `campaignsFinished` is deliberately NOT reset (see Player.finishCampaign): the post-game door it
    -- opens is a thing the player did, and doing it again cannot un-do it.
    player.day = 1
    -- ...AND SO DOES THE TALLY, for the reason the line above resets the day: a lap begins on a rift
    -- nobody has left unpruned yet. The Crown was just broken, which is the one event in the game that
    -- could honestly put the count back to nought -- and carrying the last campaign's shuttling into a
    -- fresh one would open it on a breach warning earned by a company that has since won.
    --
    -- `climbedOut` and `tallyTaught` are deliberately NOT reset: both are one-way marks about things
    -- this player has done and been shown, and re-teaching the tally is not a reward (the same argument
    -- Save.snapshot makes for the visited-vendor flags).
    player.count = 0
    -- A supper is bought for one expedition. The last run's is not owed to the first day of the next.
    require("models.meal").clear(player)

    Player.save()
    return player
end

-- Begin a session on one SLOT. `file` is that slot's path (Save.slotFile), and stamping it onto the
-- player is the whole of how every later write finds its way home -- see Player.save below, and the
-- argument at the foot of models/save.lua for why the slot rides on the player rather than sitting in
-- a module.
--
-- `fresh` still means "discard and start over", but it now discards THAT SLOT rather than the one save
-- there used to be: a New Game in a free slot leaves every other campaign untouched, which is the
-- entire point of having slots.
--
-- EVERY LIVE CALLER PASSES A FILE -- the load list (states/saves.lua) and Player.newSlot below are
-- the only two. A missing `file` still falls back to the legacy single save rather than erroring,
-- because the fallback's job is to keep a caller that forgot readable rather than crashed; a player
-- started that way is invisible to the slot list, so nothing in the game may rely on it.
function Player.start(fresh, file)
    if fresh then
        Save.clear(file)
        Player.active = Player.new()
    else
        Player.active = Save.read(file) or Player.new()
    end
    -- The slot this session writes to, re-stamped on both routes: a loaded player gets it because
    -- Save.snapshot does not store the path (a save that remembered its own filename would be wrong
    -- the moment it was copied), and a fresh one gets it because nothing else will.
    Player.active.saveFile = file
    -- Catch every roster member's level up to what it has banked. A no-op for a fresh game and for any
    -- save written since experience became the ladder, but a save whose stored levels lag its
    -- experience -- a schema migration, or a body carried across the change from prestige-levelling --
    -- is squared away here before anything reads the roster.
    Player.resolveLevels(Player.active)
    -- Re-stamp the avatar's chosen body art. restoreCharacter rebuilds the avatar from its blueprint
    -- (body 1's default), so a loaded body-2 avatar would otherwise show body 1; a fresh game has no
    -- avatar in the roster yet (the prologue builds it and applies the body itself), so this no-ops there.
    Player.applyAvatarBody(Player.active)
    return Player.active
end

-- Start a NEW campaign in the first free slot. What the menu's New Game does, and the one place that
-- decides where a new game goes -- so no caller has to pair Save.freeSlot with Save.slotFile itself and
-- get the pairing subtly wrong.
--
-- Nothing is written here. The slot's file does not exist until the first Player.save, exactly as the
-- single save behaved before: a player who opens character creation and backs out leaves no save and
-- no held-open slot number, and the next new game takes the same one.
function Player.newSlot()
    return Player.start(true, Save.slotFile(Save.freeSlot()))
end

-- Persist the active player. Called at the points progress is earned or spent -- quest
-- completion and vendor purchases -- so a crash costs at most one battle.
--
-- WHERE IT WRITES IS THE PLAYER'S OWN BUSINESS. A campaign player has no `saveFile` and goes to
-- Save.FILE, exactly as this always did. A descent's throwaway company carries one (models/descent.lua)
-- and goes to its own file instead -- so all two dozen call sites of this function, spread across the
-- game state, the shops, the forge and the cafe, route themselves correctly without one of them being
-- edited or having to know which mode it is running under.
--
-- The alternative was a `persist` flag at each call site, which ui/panels/party.lua already carries for
-- its synthetic player. That works for one panel and does not generalize: a descent does not want to
-- SKIP saving, it wants to save somewhere else, and a boolean cannot say where.
function Player.save()
    local player = Player.active
    -- A test bench's player (models/quick_delve.lua) is never written anywhere.
    if player and player.ephemeral then return end
    if player then Save.write(player, player.saveFile) end
end

-- (`Player.hasSave` STOOD HERE and is gone with the single save. It answered "does save.lua exist",
-- which was the gate on the menu's Continue row; with slots the menu needs the newest save itself
-- rather than a yes, so it reads Save.slots()[1] and the boolean had no caller left. Save.anySlot is
-- the cheap existence question if one is ever wanted again.)

return Player
