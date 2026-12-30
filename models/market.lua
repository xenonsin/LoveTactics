-- THE MARKET: what the one shop has out this morning.
--
-- Two racks, and the split is the whole design:
--
--   THE COUNTER    the plain kit, standing. Every opening-rung consumable, and no weapon at all (see
--                  STAPLE_TYPES). Never rolled, never absent. Ten rows.
--   TODAY          three deeper wares dealt against how far this company has got, changing once a day.
--
-- WHY BOTH. A shop that rolled its entire stock would make a trip into town a slot machine, and the one
-- morning you need a healing potion is the morning it is not there -- which prices a NEED, and a need
-- is the one thing this project has settled it will never price. A shop that rolled nothing would have
-- no reason to be opened twice. The counter answers the need; today's three are the reason to look.
--
-- WHY IT IS NOT THE CATALOGUE, which is what it was until this was written. The seven houses became
-- seven classes and their seven shelves became one counter, and the counter inherited every ware all
-- seven had ever stocked: 485 priced items, 235 of them with no discipline to band them, all listed at
-- once and NONE of them locked -- because Quest.shelfRung answers the class level cap for a vendor with
-- no class, and the market is deliberately classless (`sellsAll`). Twenty-six screens of stock, every
-- piece of it buyable on the first morning. This file already existed and already said "a readable
-- slice rather than a catalogue"; what it did not have was a caller. ui/panels/shop.lua asked
-- Vendor.stock directly, exactly as it had when a house had a shelf of its own. Prose is not an
-- implementation.
--
-- WHAT A COUNTER IS FOR, now that the catalogue is not on it. The deep end of the ladder is reached by
-- descending -- taken off the bodies that carried it (models/spoils.lua), bought off the cart on the
-- road, bled for at a stone -- and, since the seven houses came back on a class gate, by climbing the
-- class whose shelf sells it (data/buildings/houses.lua). The town shop is where you replace what you
-- spent and arm a body you just recruited, and the three rolled rows are the reason to come back
-- tomorrow. No LADDER is greyed here: a rotation is not a ladder, and a rung-locked row on a counter
-- this small is the shop advertising at you. The ladders are next door, and they do their own banding.
--
-- ONE EACH OFF TODAY'S RACK, and that is the only thing this counter ever greys. The three rolled rows
-- are the perishable half -- what is out today and gone by morning -- and a row a player can buy four
-- of is not out today, it is simply cheap. So a purchase takes that row off the counter until the roll
-- turns over (Market.recordSold), and the row is GREYED WHERE IT STOOD rather than removed: the rack is
-- three tiles wide and the whole of it is the day's news, so a rack that shortens as you shop reads as
-- stock that was never dealt. THE STANDING RACK IS NEVER TOUCHED BY THIS -- it is the answer to a need,
-- and a need is the one thing this file has settled it will not price.
--
-- DETERMINISTIC FROM THE DAY, never re-rolled on opening. This is the rule models/request.lua
-- established for the board it used to draw and it is the same rule for the same reason: "I will come
-- back for it tomorrow" has to be a sentence that means something. Roll on each open and a player
-- learns to close and reopen the panel until the shop says yes, which is not a decision, it is a
-- lever.
--
-- Pure model: no love.graphics and no state switching, so it loads under the headless runner.

local Class = require("models.class")
local Errand = require("models.errand") -- doorOpen: has this class's companion joined
local Item = require("models.item")
local Vendor = require("models.vendor")

local Market = {}

-- The vendor blueprint this reads (data/vendors/market.lua). Named once so nothing else has to spell
-- it, and so the id and the file cannot drift apart.
Market.ID = "market"

-- The two racks, as the tag a stock row wears. The shop bands on this and nothing else, which is why
-- it is a field on the row rather than two return values: a row knows which rack it came off, and a
-- caller that does not care can ignore it and read one list.
Market.COUNTER = "counter"
Market.TODAY = "today"

-- What the standing rack holds, and it is a TYPE question rather than a price one.
--
-- Consumables, and only consumables. The standing rack answers a NEED, and a need is a draught: a body
-- walks in wearing what it came with, and a blade is not something a company runs out of between trips.
-- It held the thirteen plain opening weapons too until 2026-10-13, and that was a second answer to a
-- question the class shelves already answer -- the houses next door sell a class's opening weapon, and
-- the rift deals the rest. The plain blades are not gone from this counter: with no standing rack to
-- claim them they are ordinary wares, and the rotation can deal one like anything else on its rung.
Market.STAPLE_TYPES = { consumable = true }

-- The rung at or below which a ware of a staple type is standing stock.
--
-- Nought, which is to say: the opening band of every class, the gear the grade put on the bottom rung
-- because it is what a body starts with. Everything above it is the rotation's to offer.
Market.STAPLE_RUNG = 0

-- ...AND THE DRAUGHTS THAT STOOD THERE UNTIL 2026-11-13. The class houses moved them to rung 2 that day
-- (Class.opensFirst: a fresh class's first rung is Act 0's kit and its unlock gifts), and that is a
-- statement about a TRAINER's first morning, not about this counter -- which answers a need, and a need
-- does not wait on a class level. Named rather than re-derived, because the rung that used to derive
-- them now also holds a house's ordinary rung-2 stock.
Market.STANDING = {
    consumable_ball_bearings = true, consumable_clearwater_vial = true, consumable_net = true,
    consumable_panacea = true, consumable_reviving_salts = true, consumable_smoke = true,
    consumable_stamina_potion = true, consumable_throwing_stone = true, consumable_witchlight_flare = true,
}

-- How many rotating wares the counter carries. Three against a stock of several hundred, so what is out
-- today is a fact a player can hold in their head and come back for. It was twelve, which is a list you
-- read rather than three things you decide between.
Market.ROTATION = 3

-- ---------------------------------------------------------------------------
-- What is already off today's rack
-- ---------------------------------------------------------------------------
--
-- STAMPED WITH THE DAY IT BELONGS TO, and that is what makes it self-expiring: `player.marketSold` is
-- one record, `{ day = n, ids = { [id] = true } }`, and a record whose day is not today's answers
-- nothing at all. No sweep to run on the night seam, nothing for models/gate.lua to remember to clear,
-- and no way for yesterday's shopping to grey a row out of tomorrow's roll -- which is the failure a
-- growing set of ids would have, since the roll can deal the same ware again next week.
--
-- One record rather than a set per day for the same reason: a day that is over is not a thing anybody
-- can ask about, so keeping it is a save file that grows for the life of a campaign.

-- The ids already bought off today's rack, or nil when nothing on `day` has been.
function Market.soldToday(player, day)
    local rec = player and player.marketSold
    if not (rec and rec.day == (day or 1)) then return nil end
    return rec.ids
end

function Market.isSold(player, day, id)
    local ids = Market.soldToday(player, day)
    return (ids and ids[id]) == true
end

-- Take `id` off today's rack. Called on the COMMIT of a purchase (ui/panels/shop.lua's commitBuy) and
-- only for a row that came off Market.TODAY -- the standing rack sells the same draught all day.
function Market.recordSold(player, day, id)
    if not (player and id) then return end
    day = day or 1
    local rec = player.marketSold
    if not (rec and rec.day == day) then
        rec = { day = day, ids = {} }
        player.marketSold = rec
    end
    rec.ids[id] = true
end

-- ---------------------------------------------------------------------------
-- The counter: the plain kit, standing
-- ---------------------------------------------------------------------------

-- Is `item` standing stock -- the plain kit, as opposed to something the rotation deals?
--
-- Three tests, and each is doing work. AN EARNED CLASS is the deeper cut and never plain, so it
-- disqualifies whatever else is true. The TYPE is the sentence above. The RUNG is the grade's own word
-- for "this is what a body starts with" (docs/shelf.md) -- and it is the one of the three that keeps
-- this set honest as the catalogue is authored out, since a new weapon written at rung 0 on a root
-- class is, by every definition this project has, plain kit.
--
-- The first test read `item.discipline` before the fold, which is the same sentence in the vocabulary
-- of two fields (docs/class-fold.md). With one field a truthiness check would answer false forever and
-- let a crossing's gear onto the standing rack.
function Market.isStaple(item, id)
    if not (item and item.price) then return false end
    if Market.FIELD_TOWN and id and Market.STARTERS[id] then return true end
    if item.class and not Class.isRoot(item.class) then return false end
    if not Market.STAPLE_TYPES[item.type] then return false end
    return (item.unlockLevel or 0) <= Market.STAPLE_RUNG or (id ~= nil and Market.STANDING[id] == true)
end

-- Will the market actually put this staple out for THIS company?
--
-- A DRAUGHT ALWAYS, A BLADE WHEN ITS COMPANION HAS JOINED. The nine Iron pieces and the four that are
-- not named for the ore -- Staff and Wand, Censer, Apothecary's Lancet -- are one weapon per class at
-- one price, and which of them are on the counter is the clearest reading the city has of who is
-- actually in your company: recruit Rowan and the Bastion's blades appear, recruit Gyeom and the wands
-- do. It is also what keeps the opening morning small, since only one house has answered you yet.
--
-- Consumables are never gated, and the reason is the one the whole counter is built on: seven of the
-- nine are the Crucible's, so gating them would put healing potions behind recruiting Ren, and that
-- prices a need.
function Market.stocksStaple(player, item)
    if not item then return false end
    if item.type ~= "weapon" or Market.FIELD_TOWN then return true end
    local house = Vendor.forClass(Item.classOf(item))
    if not house then return true end
    return Errand.doorOpen(player, house)
end

-- ---------------------------------------------------------------------------
-- The tier: how far along this company is
-- ---------------------------------------------------------------------------
--
-- ONE READING: THE DEEPEST FLOOR THIS COMPANY HAS EVER STOOD ON (Descent.deepest), and what the
-- counter deals is what that floor is worth.
--
-- IT USED TO BE THREE -- depth, the best class level any one body held, and the roster's total spread
-- over the seven roots -- with the highest winning. The argument was that a company which committed
-- hard without going deep should still open stock worth its while, and it is a decent argument about
-- CLASS LEVELS. It is the wrong argument about a shop. A counter is stocked against what the company
-- has SEEN, not against what it has practised: the deep end of this catalogue is a place, the player
-- goes there and comes back knowing what is down there, and the shop is the city answering that. Two
-- of the three readings could carry the counter past a floor nobody had walked, which is the shop
-- telling the player about goods on a floor they have not met.
--
-- IN THE RIFT'S OWN UNIT, and that is the half that was quietly wrong rather than merely arguable.
-- `deepest` is a floor NUMBER and a floor is worth two levels (Descent.LEVEL_PER_FLOOR), so reading
-- the number raw had the counter running at half the ladder the floors themselves deal on: standing on
-- floor five, the rift gives up its tier-8 finds (models/spoils.lua) and the market was still banding
-- at 5. Descent.floorLevel is the conversion, and it is the same one every other depth reading in the
-- game makes.
--
-- Capped at the class ladder's own height so the tier and a rung are the same unit, which is what lets
-- the rotation filter on `unlockLevel` directly. Nought for a company that has never gone down: the
-- counter opens on its standing rack, which is the plain kit and is never banded.
-- THE FREE-ROAM TOWN (2026-12-29, the author: "one merchant vendor in town that sells potions and other
-- basic consumables and weapons and 3 random items for the players current level"). With the houses'
-- shelves parked, the market is the only counter: the starter weapons stand on it beside the draughts
-- for every company, the three rolled wares are banded on the company's LEVEL (its highest body, the
-- reading the author named) rather than its depth, and no quest count shuts a ware.
Market.FIELD_TOWN = true

-- The plain weapon of every root and the four not named for the ore: one per class at one price.
Market.STARTERS = {
    weapon_iron_axe = true, weapon_iron_bow = true, weapon_iron_dagger = true, weapon_iron_greatsword = true,
    weapon_iron_hammer = true, weapon_iron_longbow = true, weapon_iron_mace = true, weapon_iron_spear = true,
    weapon_iron_sword = true, weapon_staff = true, weapon_wand = true, weapon_censer = true,
    weapon_apothecarys_lancet = true,
}

-- The highest level on the roster (each body climbs on its own experience).
function Market.companyLevel(player)
    local best = 1
    for _, char in ipairs((player and player.roster) or {}) do
        best = math.max(best, char.level or 1)
    end
    return best
end

function Market.tier(player)
    if Market.FIELD_TOWN then return math.min(Class.CLASS_LEVEL_CAP, Market.companyLevel(player)) end
    local Descent = require("models.descent")
    local deepest = Descent.deepest(player)
    if deepest <= 0 then return 0 end
    return math.min(Class.CLASS_LEVEL_CAP, Descent.floorLevel({ floor = deepest }))
end

-- ---------------------------------------------------------------------------
-- What is on the counter
-- ---------------------------------------------------------------------------

-- The rung the player has reached on `item`'s own ladder: the QUESTS COMPLETED for the house that
-- shelves its class (2026-12-26, the author: class levels do not decide what a shelf stocks, quests
-- do). The same count that house's own counter opens on (Quest.shelfRung), so the market and the house
-- agree. A crossing shelved by two parents reads the better of them.
--
-- A classless ware, or one no house shelves -- creature kit that slipped onto a price -- answers the
-- cap, so it is never locked behind a ladder nobody can climb.
function Market.rungFor(player, item)
    if Market.FIELD_TOWN then return Class.CLASS_LEVEL_CAP end
    local key = item and item.class
    if not key then return Class.CLASS_LEVEL_CAP end
    local RiftQuest = require("models.rift_quest")
    local best
    for id, def in pairs(Vendor.defs) do
        if def.class and not def.sellsAll and Vendor.shelves(def, key) then
            best = math.max(best or 0, RiftQuest.completed(player, id))
        end
    end
    return best or Class.CLASS_LEVEL_CAP
end

-- A stable, seedless shuffle key for `id` on `day`. Deliberately arithmetic rather than math.random:
-- the rotation has to be the same for one player on one day however many times the panel is opened,
-- and reproducible in a spec, and neither survives touching the global generator.
-- Multiplicative rather than the usual xor-and-mask: this runs on Lua 5.1 (LOVE's interpreter), which
-- has no bitwise operators at all, and the modulus keeps it inside a double's exact integer range.
local function dayHash(id, day)
    local h = 5381
    local s = tostring(id) .. ":" .. tostring(day)
    for i = 1, #s do
        h = (h * 33 + s:byte(i)) % 2147483647
    end
    return h
end

-- Everything the market could ever sell, as Vendor.stock rows, each gated on ITS OWN class's ladder.
--
-- The whole catalogue, locked rows included. This is the POOL the two racks are drawn from and not
-- something any screen lists: what a player sees is Market.stock.
function Market.catalogue(player)
    return Vendor.stock(Market.ID,
        function(item) return Market.rungFor(player, item) end,
        player and player.recipes,
        Class.unlockedSet(player),
        Class.levelSet(player))
end

-- What is on the counter on `day`: today's three, then the standing rack. Each row carries `rack`.
--
-- Both racks are BUYABLE, always -- until one of today's three is bought. The rotation draws from wares
-- that are unlocked and at or under the company's tier, so a rolled row is always something the player
-- can act on, and the standing rack is plain kit that is never locked by definition. The one lock this
-- counter deals is `sold`: a rolled row this company has already taken today, greyed where it stands
-- (see the header). It carries `locked` too, so every reader that already refuses a shut row -- the
-- press, the tile, the tooltip's refusal -- refuses this one without being taught a new word.
function Market.stock(player, day)
    day = day or 1
    local tier = Market.tier(player)
    local sold = Market.soldToday(player, day)

    local counter, pool = {}, {}
    for _, row in ipairs(Market.catalogue(player)) do
        local item = Item.defs[row.id]
        if Market.isStaple(item, row.id) then
            if Market.stocksStaple(player, item) then
                row.rack = Market.COUNTER
                counter[#counter + 1] = row
            end
        -- BANDED ON THE GATE, not on the authored rank. `rung` is the rung Vendor.stock actually
        -- measured the row against, which since the fold is the authored `unlockLevel` on every
        -- one -- and the two part on most of the catalogue now that a found ware has a rung at all.
        -- Reading the authored field banded every rungless ware at 0, which is two fifths of the
        -- catalogue crowding the shallow end of a rack three tiles wide.
        elseif not row.locked and (row.rung or row.unlockLevel or 0) <= tier then
            pool[#pool + 1] = row
        end
    end

    table.sort(pool, function(a, b)
        local ha, hb = dayHash(a.id, day), dayHash(b.id, day)
        if ha ~= hb then return ha < hb end
        return a.id < b.id
    end)

    -- SOLD IS STAMPED AFTER THE DEAL, never filtered before it: the three rows a day deals are a fact
    -- about the day, and dropping a bought one here would promote a fourth ware onto a rack the player
    -- has already read. The row keeps its place and goes grey.
    local today = {}
    for i = 1, math.min(Market.ROTATION, #pool) do
        local row = pool[i]
        row.rack = Market.TODAY
        today[#today + 1] = row
    end

    -- Buyable first and cheapest first WITHIN a rack (Vendor.shelfOrder, the one order every counter in
    -- the city deals in), and the racks stay in their order. Sorting the whole list would interleave the
    -- three rolled rows through the twenty-two standing ones, which is exactly the reading the split
    -- exists to prevent.
    --
    -- TODAY LEADS. The standing rack is standing -- it will be there tomorrow and the day after, and a
    -- player who wants a bandage already knows where it lives. The three rolled rows are the only thing
    -- on this counter that is gone by morning, so they take the top of the list, where the eye lands
    -- and where nothing has to be scrolled past to reach them.
    table.sort(counter, Vendor.shelfOrder)
    table.sort(today, Vendor.shelfOrder)

    -- AND THE STAMP LANDS AFTER THE SORT, which is the whole of why it is down here rather than up in
    -- the loop that dealt the rack. `sold` sets `locked`, and a buyable-first order would answer that
    -- by sliding the ware to the foot of the rack the moment it was bought -- a three-tile rack
    -- rearranging itself under the hand that just pressed it. The day's news keeps the shape the player
    -- read it in; only its colour changes.
    for _, row in ipairs(today) do
        if sold and sold[row.id] then
            row.sold, row.locked, row.lockReason = true, true, "sold"
        end
    end

    local out = {}
    for _, row in ipairs(today) do out[#out + 1] = row end
    for _, row in ipairs(counter) do out[#out + 1] = row end
    return out
end

-- ---------------------------------------------------------------------------
-- The dot: what opened while you were down there
-- ---------------------------------------------------------------------------
--
-- A RACK CAN OPEN WITH NOBODY WATCHING, and that is the hole this closes. A companion is recruited on a
-- floor, in the middle of a run (models/errand.lua), and their class's blades go onto the counter back
-- in the city -- where the player is not standing, and will not be for another hour of play.
--
-- SO IT IS A WATERMARK RATHER THAN A DIFF. `player.marketRacks` records which classes' racks the player
-- has already been told about; a class whose companion has joined since is news. No BEFORE picture to
-- take and nothing to forget to wrap, and it is correct however many companions joined between two
-- calls.
--
-- IT USED TO WATERMARK CLASS LEVELS, and that stopped being true the moment the counter did. A class
-- level rising widens the ROTATION POOL -- it promises nothing in particular, and the three rows dealt
-- tomorrow are as likely as not to come from somewhere else entirely. Marking those ids dotted rows
-- that were not out, which is a dot that cannot be cleared by reading (Player.seeNew only fires on a
-- row the cursor can land on) and therefore a door that stays lit for good. A mark is only ever put on
-- something the player can walk in and see.
--
-- Marks through Player.markNew, which is what draws the dot on the row AND, through
-- Vendor.hasMarkedStock, the dot on the market's door out in the city. Cleared by reading, not by
-- acting: Player.seeNew, in the shop.
function Market.markOpened(player)
    if not player then return nil end
    local Player = require("models.player")

    player.marketRacks = player.marketRacks or {}
    local risen = {}
    for class in pairs(Class.roots()) do
        local house = Vendor.forClass(class)
        if house and Errand.doorOpen(player, house) and not player.marketRacks[class] then
            player.marketRacks[class] = true
            risen[class] = true
        end
    end
    if not next(risen) then return nil end

    -- Walked over the blueprints rather than over Market.stock, because what is being asked is "which
    -- staples does this class own", and that does not depend on which day it is.
    local opened = {}
    for id, def in pairs(Item.defs) do
        if risen[Item.classOf(def)] and Market.isStaple(def, id) then
            Player.markNew(player, Player.NEW_STOCK, id)
            opened[#opened + 1] = id
        end
    end

    if #opened == 0 then return nil end
    table.sort(opened)
    return { items = opened, classes = risen }
end

-- Is anything ON THE COUNTER unread -- the dot the city draws on the market's door (states/hub.lua)?
--
-- ASKED OF THE STANDING RACK, never of the catalogue, and that is the whole of this function. Every
-- other shop answers this through Vendor.hasMarkedStock, which asks whether the vendor SELLS a marked
-- ware -- and the market's answer to that question is yes, always, for everything: `sellsAll` is a flag
-- rather than a taxonomy (models/vendor.lua's Vendor.sells), so every id in the ledger lit this door.
-- The ledger is fed by every discovery the company carries out of the rift (Player.markFound), so the
-- market came home dotted from every trip, naming two dozen wares it is not showing -- and a dot whose
-- marks live on rows that are not out is a dot with nothing behind the door to clear it. The player
-- opens the shop, reads the whole of it, and it is still burning.
--
-- A MARK IS ONLY EVER PUT ON SOMETHING THE PLAYER CAN WALK IN AND SEE. That is the rule Market.markOpened
-- argues at length from the writing end; this is the same rule asked from the reading end, and the two
-- sets are deliberately the same set -- what markOpened marks is exactly what this will answer for.
--
-- NOT THE ROTATION, and not because it is expensive to roll (it is, per frame, on a card the city draws
-- every tick). Today's three are WEATHER rather than news: they turn over at the night seam whatever the
-- player does, so a dot that answered for them would come and go by the day, on nothing the player did,
-- and say "something opened here" about a row that closes again tomorrow. The standing rack is the half
-- of this counter that can genuinely grow -- a companion joins underground and their class's blades are
-- out when the company gets home -- which is the only thing a door has ever needed to say.
--
-- Takes the bare marked set the way Vendor.hasMarkedStock does, but needs the player anyway: whether a
-- blade is out at all is a question about who has joined (Market.stocksStaple).
function Market.hasUnread(player)
    local marked = player and player.newStock
    if not marked then return false end
    for id in pairs(marked) do
        local def = Item.defs[id]
        if def and Market.isStaple(def, id) and Market.stocksStaple(player, def) then return true end
    end
    return false
end

return Market
