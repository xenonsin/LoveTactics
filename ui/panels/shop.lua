-- Shop pop-up panel: a decluttered vendor screen with no member data on it. The vendor's card sits on
-- the left; the rest of the box is the shelf. It replaces the store half of the old unified Party
-- screen (arranging gear onto characters is the Armory's job, ui/panels/party.lua).
--
-- THE MARKET IS A GRID OF ITEMS, in the same widget the stash is drawn in (ui/pool_grid.lua): an icon
-- on a plate, the name under it, the price in the corner, and the full reading in the hover tooltip
-- (ui/item_tooltip.lua) that opens as the cursor crosses a cell. It used to be a list of "name - 40g"
-- rows with a description column bolted to the right of them, which meant the same item wore two
-- shapes in one city -- a row here, a tile in the Armory -- and taught the player two screens to ask
-- one question. One rack per section, stacked: Today Only first, then the standing counter.
--
-- A HOUSE SHELF IS THE SAME TILES UNDER A LADDER. Its stock bands by discipline and it reads that
-- ladder out of a header and a band blurb, which is not a thing a stack of racks can say -- so the
-- band names keep a column of their own and the SELECTED band's stock stands beside them as tiles,
-- with the same hover tooltip the Market and the stash use. What is bought is drawn one way in this
-- city; what a house teaches is a second question, and it gets the column instead of the item rows.
--
-- THE COUNTER IS TWO COLUMNS, NOT FOUR. It was 1000x580 holding three: a vendor card of three lines
-- keeping 240px open, a band list at 312, and 352px for the goods -- the narrowest column on the screen
-- held the thing the player came for. Now the house takes a bar across the top, the ladder takes a
-- 248px rail down the left, and everything else is rack: twelve tiles across and five deep, against the
-- five-by-three it used to get.
--
-- IT IS STILL A PANEL. Full bleed was drawn and rejected: this is a pop-up over the city like every
-- other one in ui/panels/, and a shop that alone swallowed the screen would read as a different kind of
-- object. The box is the Armory's -- 1160x650, ui/panels/party.lua -- because the Armory is this
-- screen's nearest sibling: the other surface in the game that is mostly a grid of item tiles, and the
-- one a player crosses to from here.
--
-- AND THERE IS NO READING PANE. A docked column of stats was drawn and cut: an item's whole reading
-- already travels with it in ui/item_tooltip.lua -- on the tile, in the stash, in the Armory, at the
-- Market -- and a second copy of that in one city is the drift the tile language was written to end.
-- The width it would have taken is rack. (What the pane DID carry alone was a locked band's pitch,
-- and that has a better home: the rack area itself, which is empty for a band with no stock.)
--
-- A LOCKED PATH IS NAMED AND CANNOT BE OPENED. It holds its rung on the ladder with its name, its
-- gate and the count of what waits behind it -- but pressing it opens nothing, because its stock is
-- unbuyable to the last row and a rack of greyed tiles is a screen of refusals. The gate is worded
-- the way the Armory's class column words it (ui/class_editor.lua): the level this house asks for,
-- and -- for a crossing -- the other house and the level it asks there.
--
-- A vendor SELLS. Upgrading anything happens at the bench (ui/panels/forge.lua) -- gear at the
-- Bastion's forge, abilities and consumable recipes at the Arcanum's study, one ladder billed by one
-- model whichever door you came through (models/forge.lua's Forge.WORK). This screen used to carry an
-- Upgrade tab for abilities and recipes, which meant the same `item.level` had two doors with two
-- bills and two ceilings -- the thing the rooms above are careful NOT to be.
--
-- ONE PRESS PER THING: D-pad moves the cursor (the detail follows with no extra press), A buys/sells
-- what it is on, the shoulder buttons cycle Buy<->Sell, B closes. No drag, no member targeting. The
-- house shelf has two zones rather than one -- the band column and the rack beside it -- and the step
-- between them is the one the shape already implies: right enters the rack, left comes back out.
--
-- Buying puts a confirmation in front of the spend (Shop:buy) -- on the pad and the keyboard the
-- confirm button is also the one that walks the list, and gold is quest-work to earn back. SELLING
-- ASKS ON THE SAME PRESS FOR THE SAME REASON (Shop:sell): a sale pays half and buying the piece back
-- pays full, so the stray Enter costs more on this tab than on the other one. A stack is asked by its
-- count popup, which now names the gold and says Sell on its button rather than Move.
--
-- The detail pane closes with a GLOSSARY block (ui/glossary_panel.lua, gathered by
-- models/glossary.lua) defining every status the highlighted item can inflict and every keyword its
-- ability declares -- docked into the column rather than floating, since this pane is a column of
-- inline text and not a hover. It follows the selection like the rest of the detail, so it costs the
-- pad and the keyboard no extra press either.
--
--   local panel = Shop.new({ vendor = "colosseum", player = p, onClose = fn })

local Menu = require("ui.menu")
local QuantityPopup = require("ui.quantity_popup")
local Choice = require("ui.panels.choice") -- the generic yes/no modal, hosted here as the buy confirmation
local DebugMenu = require("ui.panels.debug_menu") -- the right-click item menu (development builds only)
local Tray = require("ui.tray") -- the company along the foot, where a ware is handed over
local Character = require("models.character") -- canEquip / addItem: may this body take the ware, and where
local PoolGrid = require("ui.pool_grid") -- the stash's grid of item tiles; the market's counter is one
local PoolControls = require("ui.pool_controls") -- the Filter/Sort pair that rides a rack's header line
local ItemTooltip = require("ui.item_tooltip") -- printFlavor (sheared italic story line) + printDiscipline
local GlossaryPanel = require("ui.glossary_panel")
local Glossary = require("models.glossary")
local Vendor = require("models.vendor")
local Player = require("models.player")
local Quest = require("models.quest") -- shelfRung: how far up this house's class the company has climbed
local Item = require("models.item")
local Class = require("models.class") -- unlockedSet: gates a shelf's locked discipline cut
local Market = require("models.market") -- the one counter: what it has out today, and off which rack
local Combat = require("models.combat")
local Sound = require("models.sound") -- shop.buy: the coin cue a committed purchase makes
local Keeper = require("ui.keeper") -- the pane this file used to own; see drawKeeper
local Sprite = require("models.sprite")
local Scale = require("scale")
local InputMode = require("input_mode")
local Theme = require("ui.theme")
local VendorIcons = require("ui.vendor_icons") -- the house's mark: its stand-in portrait, and its sigil

local Shop = {}
Shop.__index = Shop

-- THE COUNTER IS A SCREEN, NOT A MODAL (the author's minimal-UI canvas, 2026-12-24): it fills everything
-- above the tray, Back sits in the top-left corner where the X was, and the keeper stands the full height
-- of the room down the left side (330 wide with its margin; the house mark stands in for the portrait).
local BOX_W, BOX_H = Scale.WIDTH, Scale.HEIGHT - Tray.H
local BACK = { x = 0, y = 0, w = 72, h = 72 }
-- The bar along the shelf's foot: what is held (or the last thing said) and the buttons for it.
local BAR_H = 96
local BOON_BLUE = { 0.435, 0.596, 0.835 }
-- THE KEEPER PANE: who is behind this counter -- the vendor's own shopkeeper, their name, their line
-- (ui/keeper.lua, which holds the whole argument and is now drawn by every room in the city).
--
-- THIS PANE WAS DELETED AND IS BACK, and the reason it was deleted is the reason it can return. It went
-- because it was a tinted plate standing in for a painting that was never commissioned; it came back
-- with a fallback that is worth looking at on its own -- the house's MARK, the shape already on this
-- shop's title and alone on a 32px tile out on the ground.
--
-- 236 x 380 was the new exemplar rather than a copy of one, and the rest of the city's rooms have
-- since taken it: the pane and its numbers live in ui/keeper.lua now, and this file reads them from
-- there. Width first, because the column it stands in is what the rail and the rack are measured off.
local KEEPER_W, KEEPER_H = 298, Keeper.H
-- The house's bar across the top of it: mark and name, the tabs, and the purse. It replaces the vendor
-- card that used to hold a 240px column open for three lines of text.
local TOPBAR_H = 72
-- The band rail. Wide enough for the longest house name over the longest gate ("Knight 8 + Alchemist 6")
-- at the small face, which is what decides this number -- a rail that ellipsized either would be a
-- ladder you cannot read.
local RAIL_W = 248
local RAIL_PAD = 16
-- A band row is two lines (name over gate), so it is taller than the one-line rows the Fence still uses.
local BAND_ROW_H, LIST_ROW_H = 44, 38
local ROW_SPACING, MAX_VISIBLE = 2, 11
-- Matches ui/menu.lua's VALUE_PAD, so a count drawn on a band row lines up with the name Menu prints.
local HEADER_PAD = 18
-- ui/menu.lua's disclosure caret plus the gap after it, so a band's count can measure past its name.
local CARET_PAD = 17

-- The grid shelf's own chrome: the room a rack's name takes above its tiles, and the gap between one
-- rack and the next. A rack that is not the last one is sized to its content (capped at two rows, so a
-- rotation that grew could never crowd the standing counter out); the last one takes what is left, and
-- the standing rack is last precisely because it is the one worth giving the room to.
local SECTION_LABEL_H = 20
local SECTION_GAP = 12
local SECTION_MAX_ROWS = 2
-- What a rack with no header of its own is called. Buy always bands (models/market.lua deals two
-- racks); Sell is the stash with a price on it, and says so.
local GRID_SECTION_LABEL = { buy = "Stock", sell = "Your Stash" }

-- Buy and Sell, and nothing here upgrades: every ladder in the game is climbed at the bench
-- (ui/panels/forge.lua, in whichever of its two rooms), which is also the only screen that spends
-- materials -- see the header of models/vendor.lua for why that second door was closed, and note that
-- a SERVICE is not it. A service
-- does not touch `item.level` and bills no materials; it is a house's own verb, which is a different
-- thing from a second bench.
--
-- Every house does these two. A house that declares a `service` gets a third tab after them, labelled
-- by the service itself -- see models/vendor.lua's Services block for why a city of identical shelves
-- is the thing that needed fixing. Per instance rather than a file constant, because which tabs exist
-- is now a property of the vendor rather than of the panel.
-- (AN ERRANDS TAB STOOD BESIDE THEM AND IS GONE.) It was a third mode because a shelf used to climb a
-- rung at a time and each rung was bought by running a piece of work the house posted -- so "what does
-- this house want" was as much a thing you came here to read as "what does it sell". No house wants
-- anything now: the only asks in the game are the ones a companion makes on a descent floor, face to
-- face (models/errand.lua), and a tab that could never say more than "you agreed to this on floor
-- three" is a tab that reprints the checklist inside a shop.
local BASE_MODES = { "buy", "sell" }
local MODE_LABEL = { buy = "Buy", sell = "Sell" }

-- Detail accent per item type (matches ui/item_tooltip.lua).
local TYPE_COLOR = {
    weapon = { 0.789, 0.361, 0.354 },
    armor = { 0.391, 0.549, 0.812 },
    consumable = { 0.361, 0.671, 0.480 },
    ability = { 0.568, 0.414, 0.786 },
    utility = { 0.865, 0.707, 0.341 },
}
local DEFAULT_COLOR = { 0.85, 0.85, 0.9 }

-- (The sin-keyed placeholder tint that used to back the vendor portrait pane is gone with the pane. A
-- house's colour lives in ui/vendor_icons.lua now, one table rather than two that could disagree.)

local function pointIn(r, x, y)
    return r ~= nil and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h
end

function Shop.new(opts)
    opts = opts or {}
    local self = setmetatable({}, Shop)
    self.onClose = opts.onClose
    self.player = opts.player
    self.vendorId = opts.vendor
    -- INSIDE A HOUSE SHEET (ui/panels/house.lua) the house draws the bar -- Back, name, the tabs this
    -- shop's modes became, the purse -- and this panel draws only what is under it.
    self.embedded = opts.embedded
    self.def = Vendor.get(self.vendorId) or {}
    self.title = self.def.name or opts.title or "Shop"
    self.mode = "buy"

    self.titleFont = Theme.display(28)
    self.headFont = Theme.display(18)
    self.bodyFont = Theme.body(15)
    self.smallFont = Theme.body(13)
    -- One step below `small`, for the glossary block at the foot of the detail column: it is reference
    -- text under the stats rather than a stat, and the smaller face is what lets three definitions fit
    -- in the room between the stat block and the price.
    self.glossFont = Theme.body(12)

    -- Which of the two zones the shelf's cursor is in: the band rail, or the rack beside it.
    self.zone = "bands"
    self.sections = {}
    self.focusIndex = 1
    -- Cursor + scroll per rack, kept ACROSS a rebuild: buying changes no tile's index, so the shelf
    -- must not appear to move under the player's hand (the same rule the list's scroll carry keeps).
    self.gridState = {}

    -- This house's tabs: Buy, Sell, and its service if it has one.
    self.modes = { BASE_MODES[1], BASE_MODES[2] }
    self.service = self.def.service
    if self.service then
        self.modes[#self.modes + 1] = self.service.id
        MODE_LABEL[self.service.id] = self.service.label or "Service"
    end

    self.controls = self:newControls()
    self:layout()
    self:refresh()
    -- THE TRAY: the four who walk down. A held ware is handed to a body by pressing its chip; with nothing
    -- held a chip opens that body's sheet over the counter, and closing it returns here.
    self.tray = Tray.new({
        members = function()
            return require("models.descent").party(self.player and self.player.descentRun, self.player)
        end,
        tag = function(_, char) return self:chipTag(char) end,
        onChip = function(_, char)
            if self.held then return self:handTo(char) end
            self:openSheet(char)
        end,
    })
    return self
end

-- WHAT IS ON THE RACK, AND IN WHAT ORDER (ui/pool_controls.lua). A house's base shelf runs to dozens of
-- pieces and the Market's counter is the whole plain catalogue -- both are a wall of tiles the player
-- crosses with one question in mind ("what armour is here", "what can I afford"), and until now the
-- only way to ask it was to read every tile. The rail answers a different question: it bands by PATH,
-- which is the ladder, not the kit.
--
-- ONE PAIR, REBUILT PER TAB, because the two tabs deal different lists and their default orders are
-- named for what they are: Buy leads with the shelf's own rung order, Sell with the stash's arrival
-- order. Both keep the same words for the orders they share (ui/pool_controls.lua's two lists).
function Shop:newControls()
    return PoolControls.new({
        sorts = (self.mode == "sell") and PoolControls.STASH_SORTS or PoolControls.SHELF_SORTS,
        smallFont = self.smallFont,
        tinyFont = Theme.body(11),
        -- A pick rebuilds the racks and nothing else: the view is the only thing either control
        -- touches, so no transaction path and no ledger can hear about it.
        onChange = function() self:applyView() end,
    })
end

-- WHERE EVERYTHING SITS, re-asked on every tab change because the three shapes this panel takes want
-- different room: the house shelf is a rail and a rack, the Market and the Sell tab are a full-width
-- stack of racks, and the Fence is still a list with a detail column beside it.
--
-- Everything is measured off the box rather than off the screen, so the panel stays a panel.
function Shop:layout()
    local W, H = BOX_W, BOX_H
    self.boxX, self.boxY = 0, 0
    local x0, y0 = self.boxX, self.boxY
    -- The bar at the foot, and the floor everything above it stops at.
    self.barY = y0 + H - BAR_H
    self.msgY = self.barY + 16
    self.hintY = self.barY + 54
    local floor = self.barY - 12
    self.floorY = floor

    -- The bar: mark and name hard left, the tabs after them, the purse hard right. Fixed x for the
    -- tabs rather than measured off the name, so they do not shuffle between one house and the next.
    self.topY = y0 + TOPBAR_H
    self.modeY = y0 + (TOPBAR_H - 30) / 2
    self.modeH = 30
    self.segRects = {}
    local segW = 120
    self.modeY, self.modeH = y0 + 14, 44
    for i, m in ipairs(self.modes) do
        self.segRects[m] = { x = x0 + 430 + (i - 1) * (segW + 6), y = self.modeY, w = segW, h = self.modeH }
    end

    -- The ladder starts at the top of its own column now: what the house IS is said under the keeper's
    -- face instead (Shop:drawKeeper), which is where a sentence about the house belongs.
    self.railListY = self.topY + 12

    if self:usesShelf() then
        -- KEEPER, RAIL, RACK: who keeps this counter, what they teach, and what is on it. Three columns
        -- and the last one takes what is left, which is eight tiles across -- a Knight band's thirty-five
        -- pieces in five rows, still on one screen.
        self.keeperX, self.keeperW = x0 + 16, KEEPER_W
        self.keeperY = self.topY + 16
        self.keeperH = y0 + H - 16 - self.keeperY
        self.listLeft, self.listW = self.keeperX + KEEPER_W + 24, RAIL_W
        self.rackLeft = self.listLeft + RAIL_W + 24
        self.rackW = x0 + W - 24 - self.rackLeft
        self.rackTop = self.topY + 18
        -- The band's own heading line sits above the tiles; the pool starts under it and its rect never
        -- moves, so the tiles do not shift down the column when a wordier band is picked.
        self.bandTop = self.rackTop + 34
        self.bandH = floor - self.bandTop
        -- The two controls ride the heading line's right end rather than taking a line of their own:
        -- 26px of rack is a row of tiles, and what they narrow is the thing that row would have held.
        -- The heading gives way to them instead (Shop:drawBandPane measures against controlsLeft).
        self.controlsLeft = self:layoutControls(self.rackLeft + self.rackW, self.rackTop,
            { x = self.rackLeft, y = self.bandTop, w = self.rackW, h = self.bandH })
    elseif self:usesGrid() then
        -- The stash and the Market: racks the full width of the box, no ladder to leave room for.
        self.gridLeft = x0 + 24
        self.gridW = W - 48
        self.gridTop = self.topY + 18
        self.gridBottom = floor
        -- ...and here they ride the first rack's own label line, opposite its name and count, which is
        -- where the Armory keeps them over the stash (ui/panels/party.lua).
        self.controlsLeft = self:layoutControls(self.gridLeft + self.gridW, self.gridTop - 2,
            { x = self.gridLeft, y = self.gridTop, w = self.gridW, h = self.gridBottom - self.gridTop })
    else
        -- The Fence: two steps in one list (models/vendor.lua), and the only surface here that still
        -- earns a detail column -- what it compares is one item against another, in prose.
        self.listLeft, self.listW = x0 + 90, 400
        self.detailX = self.listLeft + self.listW + 40
        self.detailW = x0 + W - 40 - self.detailX
        self.detailY = self.topY + 24
    end
end

-- Put the Filter/Sort pair on a rack's header line, hanging their dropdowns over `area` (the rack
-- itself: an open panel covers what it is narrowing, and reserves no height while it is shut). Returns
-- the x the pair starts at, so the heading beside them can be measured against it.
-- The placement is REMEMBERED, because the pair is laid out twice for one shape: once here, off the
-- rects Shop:layout has just computed, and again the moment refresh knows what there is to filter by --
-- the chip strip's own height depends on the chips.
local CONTROLS_H = 22
function Shop:layoutControls(edge, y, area)
    if not self.controls then return edge end
    self.controlsAt = { edge = edge, y = y, area = area }
    self.controlsLeft = self.controls:layout(edge, y, CONTROLS_H, area)
    return self.controlsLeft
end

function Shop:relayoutControls()
    local at = self.controlsAt
    if at then self:layoutControls(at.edge, at.y, at.area) end
end

-- Re-cut the racks under the controls' current view. A pick changes what is SHOWN and nothing else, so
-- this is the whole of what a filter or an order costs: the same builders the shelf already runs, over
-- the same rows, with the view applied as they are handed to a pool.
function Shop:applyView()
    if self:usesShelf() then self:buildBandSection()
    elseif self:usesGrid() then self:buildSections() end
end

-- The rows a rack should actually show. Every rack goes through here, so neither shelf can end up
-- drawing the unfiltered list; the row objects come back untouched, which is what keeps a press on a
-- tile turning back into the transaction the row already knew how to run.
function Shop:viewRows(rows)
    if not self.controls then return rows end
    return self.controls:apply(rows)
end

-- WHAT THERE IS TO FILTER BY, read off the stock rather than off the catalogue: a chip for a type this
-- counter does not stock is a control that can only ever empty the rack. Type alone -- the house's rail
-- already bands by class, and the Market deals one rack of plain kit -- so a second axis here would be
-- two controls answering the question the column to the left answers.
--
-- Asked of the WHOLE shelf, not of the band on screen. The chips would otherwise change under the hand
-- every time the rail's cursor moved, which is a strip that cannot be learned.
local function titleCase(s)
    return (tostring(s):gsub("^%l", string.upper))
end

function Shop:filterGroups()
    local seen, types = {}, {}
    local function note(row)
        local t = row.item and row.item.type
        if t and not seen[t] then seen[t] = true; types[#types + 1] = t end
    end
    for _, row in ipairs(self.rows or {}) do
        if row.header then
            for _, sub in ipairs(row.rows or {}) do note(sub) end
        else
            note(row)
        end
    end
    -- One type is not a choice: every chip on the strip would either change nothing or empty the rack.
    if #types < 2 then return nil end
    table.sort(types)
    return { {
        label = "Type", options = types, selected = {},
        valueOf = function(item) return item and item.type end,
        format = titleCase,
    } }
end

-- THE BUY LIST IS THE LADDER, AND NOTHING ELSE. Every row on it is a BAND -- the house's own rack,
-- then each discipline it touches -- and the stock stands beside it as tiles rather than under it as
-- rows (Shop:buildBandSection). That is what killed the fold this file used to carry: a shelf that
-- listed every path's stock inline ran 9 to 13 screens deep with 67 to 104 dead rows in it (the
-- Arcanum was the worst: 110 rows, 104 of them locked), so each band opened and shut and a locked one
-- started shut. Nine band rows do not need folding, and the rack beside them shows one band at a time
-- by construction.
--
-- A LOCKED BAND STANDS ON THE LIST WITH ITS RACK, and that rack is drawn. It used to be named and
-- emptied -- the count of what waited behind it stood on the row, its blurb said what the path was, and
-- the stock itself was withheld on the argument that a wall of greyed tiles teaches nothing a count has
-- not already said. It teaches the one thing the count cannot: WHAT. "35 pieces wait" is a number, and
-- a number is not an argument for spending five levels on a path; the Warden's actual gear, read tile by
-- tile with its stats and its keywords under the cursor, is. Every plate is greyed and every press is
-- refused with what opens it (Shop:refuseReason, Shop:buy) -- exactly as a rung-locked or unfound piece
-- on an OPEN band already behaves, so a shut band is no longer a second kind of row with a second rule.
-- What the gate costs is not lost with the pitch: it rides above the rack (Shop:bandPitch).
local BASE_KEY = "__base" -- the vendor's own shelf, which is not a discipline

-- How many lines of a shut band's blurb stand over its rack (Shop:bandPitch). Three: a fourth line
-- costs a whole row of tiles, and the tiles are the better half of the pitch now that they are drawn.
local BAND_PITCH_LINES = 3

local function sectionKey(classId) return classId or BASE_KEY end

-- The Buy list, banded per discipline and ordered by how many quests each row asks for. The vendor's
-- own base shelf (items with no discipline) leads under a class-named header; the discipline cuts
-- follow, each its own section -- this house's own subclasses first, then the crossings it shares with
-- other houses, and within each of those two blocks in the order the player unlocks them: by the fewest
-- quests the section gates on, then name. Within a band rows climb by quests required, then price, then
-- name, so the ladder reads top-to-bottom inside the rack as well as down the column. Each band is a
-- Menu row drawn as a header (Menu:drawHeader) carrying the rows it bands, so a press on a tile turns
-- straight back into the row the transaction code already knows how to run.
function Shop:buildBuyRows()
    -- THE MARKET IS NOT A SHELF and does not band like one -- see Shop:buildMarketRows.
    if self.def.sellsAll then return self:buildMarketRows() end

    local groups, order = {}, {}
    local stock = Vendor.stock(self.vendorId, self.shelfRung, self.player.recipes,
        Class.unlockedSet(self.player), Class.levelSet(self.player))
    for _, entry in ipairs(stock) do
        -- Instantiate at the item's recipe tier, so its name (+n) and stats reflect what's bought.
        local item = Item.instantiate(entry.id, nil, entry.level)
        local key = entry.discipline or false -- false == the base shelf, not a discipline
        -- THE BAND ORDERS ON THE GATE, like the rack inside it (Vendor.shelfOrder). `rung` is what the
        -- row was measured against and `unlockLevel` is the authored rank; they agree on a priced
        -- ware and part on a found one, and two fifths of the catalogue carries no rank at all -- so
        -- the authored field would pull every discipline holding one rungless ware to the top.
        local rung = entry.rung or entry.unlockLevel or 0
        local g = groups[key]
        if not g then
            g = { rows = {}, minUnlock = rung,
                shut = entry.discipline ~= nil and not Class.isUnlocked(self.player, entry.discipline),
                name = entry.discipline and (Class.displayName(entry.discipline) or entry.discipline)
                    or (Item.classDisplayName(self.def.class) or "General") }
            groups[key], order[#order + 1] = g, key
        end
        g.minUnlock = math.min(g.minUnlock, rung)
        g.discipline = entry.discipline
        g.arity = entry.discipline and Class.arity(entry.discipline) or 0
        g.open = (g.open or 0) + (entry.locked and 0 or 1)
        -- Stock a quest opened and the player has not looked at yet wears the red dot (Player.markNew).
        -- A shelf runs dozens of rows deep and the reward panel names at most four of them, so without
        -- this the player is told that something new is here and then left to find it by reading.
        local isNew = not entry.locked and Player.isNew(self.player, Player.NEW_STOCK, entry.id)
        if isNew then g.isNew = true end -- so a shut section still shows there is something under it
        g.rows[#g.rows + 1] = {
            item = item, entry = entry,
            -- "not found" stood here as a third word, for a ware the company had never hauled out of
            -- the rift. That refusal is gone -- a found ware opens on its class rung like everything
            -- else, and the handful that never reach a counter at all are off the rack entirely
            -- (models/vendor.lua's lockReason) -- so the two that are left share one word, and the
            -- tooltip is where they part.
            label = item.name .. "  -  " .. (entry.locked and "locked" or (entry.price .. "g")),
            locked = entry.locked,
            isNew = isNew,
        }
    end

    table.sort(order, function(a, b)
        if (a == false) ~= (b == false) then return a == false end -- base shelf always leads
        local ga, gb = groups[a], groups[b]
        -- WHAT CAN BE SHOPPED, THEN WHAT CANNOT. The rail's whole top half is then bands with stock
        -- behind them, and the shut ones gather under one rule at the foot instead of being dealt
        -- through the open ones by gate depth. It is the same split the Armory's class column makes
        -- (ui/class_editor.lua's childrenOf), and it costs nothing in stability: a path crossing that
        -- line has just been EARNED, which is a moment the player is already being told about.
        if ga.shut ~= gb.shut then return not ga.shut end
        -- This house's own subclasses before any crossing. Arity IS the distinction (models/class.lua):
        -- one parent is a path OUT OF this class, two is a path shared with another house. The single-parent
        -- cuts are what a player standing in this shop can earn from here, so they read as one block under
        -- the base shelf instead of being scattered through the crossings by gate depth.
        if ga.arity ~= gb.arity then return ga.arity < gb.arity end
        if ga.minUnlock ~= gb.minUnlock then return ga.minUnlock < gb.minUnlock end
        return ga.name < gb.name
    end)

    local ruled = false
    for _, key in ipairs(order) do
        local g = groups[key]
        -- Buyable first, then the ladder -- the shelf's one order, asked of the entries the rack was
        -- dealt from (models/vendor.lua's Vendor.shelfOrder). A band is where that matters most: the
        -- open stock is a handful of tiles and the path behind it is dozens, so dealing them strictly
        -- by rank put what the player came in to buy somewhere in the middle of the grey.
        table.sort(g.rows, function(r1, r2) return Vendor.shelfOrder(r1.entry, r2.entry) end)
        -- A path this company has not opened yet gets its row, its count AND its rack. `stock` and
        -- `rows` are the same list now and the second is kept only because every reader downstream
        -- spells one or the other; nothing empties a band any more. `shut` survives as what the band
        -- READS as -- muted rather than amber, gathered under the rule at the foot of the rail, and
        -- carrying the gate above its tiles -- which is a statement about the path, not about whether
        -- its stock exists. The tiles say the rest: grey plate, refused press, reason in the footer.
        local shut = g.shut or false
        -- One rule across the rail where the shopping stops. It is an inert Menu header -- no action, so
        -- the cursor steps over it -- which is also exactly how Menu draws a hairline for free.
        if shut and not ruled then
            ruled = true
            self.rows[#self.rows + 1] = { header = true, rule = true, label = "", key = "__rule" }
        end
        local pathLine, rowMeta = self:pathMeta(g.discipline)
        self.rows[#self.rows + 1] = {
            header = true, band = true, label = g.name, key = sectionKey(g.discipline),
            discipline = g.discipline, shut = shut,
            meta = rowMeta, pathLine = pathLine, blurb = self:sectionBlurb(g.discipline),
            count = (g.open or 0) .. " / " .. #g.rows,
            open = g.open or 0, total = #g.rows,
            rows = g.rows,
            stock = g.rows,
            -- The band wears the dot for stock it holds that has not been looked at. A tile carries
            -- its own (PoolGrid's isNew), so this is the mark that says which band to walk into.
            isNew = g.isNew,
        }
    end
end

-- THE MARKET'S BUY LIST, which is two racks and not a ladder (models/market.lua).
--
-- A house's shelf bands by DISCIPLINE and is mostly locked, because the point of it was to show what
-- the rest of a class buys you. The market bands by RACK and nothing on it is locked, because there is
-- no ladder here to show: what is standing is the plain kit, what is under Today Only is three rolled
-- rows, and the deep end of the catalogue is reached by descending rather than by browsing. So this is
-- its own builder rather than a flag through the other one -- every line of that function is about a
-- gate this list does not have.
--
-- THE RACK LABELS DO NOT FOLD. A shelf folds because it runs hundreds of rows deep; twenty-five rows
-- fold into nothing worth pressing, and a header that swallows the cursor to collapse eight lines is a
-- control that costs more than it saves.
function Shop:buildMarketRows()
    local stock = Market.stock(self.player, Player.tripsHome(self.player))

    -- Kept in the order Market.stock returned them -- the racks are already in their own order and the
    -- rows already sorted within each -- so this only has to notice where one ends and the next begins.
    local RACK_LABEL = { [Market.COUNTER] = "Always in Stock", [Market.TODAY] = "Today Only" }
    -- The free-roam town's merchant rolls the three for the company's level, fresh each trip home.
    if Market.FIELD_TOWN then
        RACK_LABEL[Market.TODAY] = ("Rolled for level %d · new stock each trip"):format(Market.tier(self.player))
    end
    local rack = nil
    for _, entry in ipairs(stock) do
        if entry.rack ~= rack then
            rack = entry.rack
            self.rows[#self.rows + 1] = { header = true, label = RACK_LABEL[rack] or "Stock", key = rack }
        end
        -- Instantiate at the item's recipe tier, so its name (+n) and stats reflect what's bought.
        local item = Item.instantiate(entry.id, nil, entry.level)
        -- A ROLLED ROW ALREADY BOUGHT TODAY reads as taken rather than as priced: the price is the one
        -- thing left to say about a ware that can still be bought, and quoting it on one that cannot is
        -- a figure no decision reads (models/market.lua's `sold`).
        self.rows[#self.rows + 1] = {
            item = item, entry = entry,
            label = item.name .. "  -  " .. (entry.sold and "sold out" or (entry.price .. "g")),
            locked = entry.locked,
            isNew = Player.isNew(self.player, Player.NEW_STOCK, entry.id),
        }
    end
end

-- ---------------------------------------------------------------------------
-- The grid shelf (the Market)
-- ---------------------------------------------------------------------------

-- Is this whole shelf a STACK OF RACKS, with no list beside it? Two tabs are: the Market's counter,
-- which is a flat rack with no ladder to read out, and every vendor's Sell tab, which is the stash and
-- is already a grid everywhere else in the game.
function Shop:usesGrid()
    if self.mode == "sell" then return true end
    return self.def.sellsAll == true and self.mode == "buy"
end

-- Is this the HOUSE SHELF -- a column of band names, and the selected band's stock as one rack beside
-- it? Same tiles, same tooltip; what it adds is the ladder the bands make (see the file header).
function Shop:usesShelf()
    return self.mode == "buy" and self.def.sellsAll ~= true
end

-- Either shape draws pools, and every pool-shaped path (hover, wheel, tooltip, the press) reads this
-- rather than picking one of the two -- the difference between them is the LIST, not the rack.
function Shop:hasPools() return self:usesGrid() or self:usesShelf() end

-- Cut self.rows into racks and give each one a pool. The rows were built by the same code the list
-- builds from -- headers included -- so the two shelves can never disagree about what is on the
-- counter; all this does is turn "a header and the rows under it" into "a labelled grid".
function Shop:buildSections()
    local groups, current = {}, nil
    local function open(key, label)
        current = { key = key, label = label, rows = {} }
        groups[#groups + 1] = current
        return current
    end
    for _, row in ipairs(self.rows) do
        if row.header then
            open(row.key or row.label, row.label)
        else
            if not current then open(self.mode, GRID_SECTION_LABEL[self.mode] or "Stock") end
            current.rows[#current.rows + 1] = row
        end
    end
    -- An empty shelf still gets its rack: the pool draws its own "Nothing for sale" / "Stash is empty"
    -- inside the well, which is the same answer in the same place as a full one.
    if #groups == 0 then open(self.mode, GRID_SECTION_LABEL[self.mode] or "Stock") end

    -- The view goes on HERE, after the racks are cut and before they are measured: a filter changes how
    -- deep a rack is, and a rack sized against the stock it is no longer showing would leave a well of
    -- empty rows under the tiles that survived.
    for _, g in ipairs(groups) do g.rows = self:viewRows(g.rows) end

    local cols = PoolGrid.colsFor(self.gridW)
    local y = self.gridTop
    for i, g in ipairs(groups) do
        local h
        if i == #groups then
            h = math.max(PoolGrid.heightForRows(1), self.gridBottom - (y + SECTION_LABEL_H))
        else
            local rows = math.min(SECTION_MAX_ROWS, math.ceil(#g.rows / cols))
            h = PoolGrid.heightForRows(rows)
        end
        g.pool = self:newPool(y + SECTION_LABEL_H, h)
        g.labelY = y
        self:fillPool(g)
        y = y + SECTION_LABEL_H + h + SECTION_GAP
    end

    self.sections = groups
    self:setFocus(self.focusIndex)
end

-- THE HOUSE SHELF'S ONE RACK: whatever band the cursor is on, drawn in the detail column. It is a
-- `sections` list of exactly one entry rather than a field of its own, so every pool-shaped path in
-- this panel -- the hover, the wheel, the tooltip, the press, the cursor/scroll carry across a rebuild
-- -- is the same code the Market's stack runs, and neither shelf can drift from the other.
--
-- A SHUT BAND BUILDS ITS RACK LIKE ANY OTHER, under the pitch that argues for its gate: the tiles are
-- the argument (see buildBuyRows), and the pitch is what the tiles cannot say. The pitch is MEASURED
-- HERE and the rack laid out under what it takes, rather than drawn over the top of a rack that was
-- already placed -- the fixed block first, the grower capped by what is left.
--
-- WHAT A SHUT BAND SAYS ABOVE ITS TILES: what the path is, then what opens it. Capped at three lines of
-- blurb because the fourth costs a whole row of stock, and the stock is now the better half of the
-- pitch. Nil for an open band, which has nothing to argue and gives its whole column to the rack.
function Shop:bandPitch(row)
    if not (row and row.band and row.shut) then return nil end
    local pitch = { w = math.min(self.rackW, 620), h = 0 }
    if row.blurb then
        local _, lines = self.bodyFont:getWrap(row.blurb, pitch.w)
        pitch.blurb = row.blurb
        pitch.blurbH = math.min(#lines, BAND_PITCH_LINES) * self.bodyFont:getHeight()
        pitch.h = pitch.h + pitch.blurbH + 10
    end
    if row.discipline then
        pitch.reason = self:lockReason({ discipline = row.discipline })
        local _, lines = self.bodyFont:getWrap(pitch.reason, pitch.w)
        pitch.reasonH = #lines * self.bodyFont:getHeight()
        pitch.h = pitch.h + pitch.reasonH + 12
    end
    return pitch.h > 0 and pitch or nil
end

function Shop:buildBandSection()
    self:rememberGrid()
    local row = self.rows and self.rows[self.menu and self.menu.selected or 1]
    self.bandKey = row and row.key or nil
    self.sections, self.focusIndex = {}, 1
    if not (row and row.rows and #row.rows > 0) then
        self.zone = "bands"
        return
    end
    -- THE WELL IS SIZED TO THE STOCK, not to the room. A pool draws its own backing rectangle, so a rack
    -- given the whole column for a band of five drew an empty box four rows deep under them -- which
    -- reads as a screen that failed to finish rather than as a house with a short shelf. It still takes
    -- no MORE than the room, so a band deeper than the column scrolls exactly as it did.
    -- The band's stock as the controls have it: a fresh list, so the band itself still holds every
    -- piece it stocks and a filter is one press away from being taken back off.
    local g = { key = row.key, label = row.label, rows = self:viewRows(row.rows) }
    -- A filter can empty the rack, and the well is still drawn -- one row deep, saying so inside the
    -- box (Shop:newPool's emptyText). A band with no stock at all is the other case entirely and never
    -- reaches here: it has no rack, and the pane beside it says so instead.
    g.pitch = self:bandPitch(row)
    local top = self.bandTop + (g.pitch and g.pitch.h or 0)
    -- Never less than one row of tiles, however long the gate clause runs: a rack squeezed to nothing
    -- would put the stock back behind the count, which is the thing this rack exists to take it out of.
    local room = math.max(PoolGrid.heightForRows(1), self.bandH - (g.pitch and g.pitch.h or 0))
    local rows = math.max(1, math.ceil(#g.rows / PoolGrid.colsFor(self.rackW)))
    g.pool = self:newPool(top, math.min(room, PoolGrid.heightForRows(rows)),
        self.rackLeft, self.rackW)
    g.labelY = top -- unused by this shelf, kept so a section is a section either way
    self:fillPool(g)
    g.pool.focused = (self.zone == "grid")
    self.sections = { g }
end

-- The rack follows the band the cursor is on, with no press in between -- the same promise the detail
-- pane made when this was a list. Called from update, so it covers every way the selection can move
-- (key, pad, and the mouse simply passing over a row) with one check rather than four.
function Shop:syncBand()
    if not self:usesShelf() then return end
    local row = self.rows and self.rows[self.menu and self.menu.selected or 0]
    if (row and row.key or nil) ~= self.bandKey then self:buildBandSection() end
end

-- One rack's grid. The unseen dot and its clearing ride on the ROW rather than on the item, because
-- what the ledger marks is a piece of STOCK a quest opened (Player.NEW_STOCK) and the tile is showing
-- a display copy of it.
function Shop:newPool(y, h, x, w)
    return PoolGrid.new({
        x = x or self.gridLeft, y = y, w = w or self.gridW, h = h,
        -- The shelf's wares are big tiles (the author's canvas: "6 across, tiles 120 tall"), sized to
        -- what the rack beside the rail can hold; the stash on the Sell tab keeps the standard cell.
        cell = (self.mode == "buy") and 96 or nil,
        isNew = function(_, cell)
            local row = cell and cell.entry and cell.entry.row
            return (row and row.isNew) or false
        end,
        onSeen = function(_, cell)
            local row = cell and cell.entry and cell.entry.row
            if not (row and row.isNew and row.entry) then return end
            row.isNew = false
            -- The band above the rack wears the mark for what is under it, so looking at the last
            -- unseen tile puts the band's dot out too (Shop:refreshBandDots).
            self:refreshBandDots()
            if Player.seeNew(self.player, Player.NEW_STOCK, row.entry.id) then Player.save() end
        end,
        -- Sell only: what the counter will give for a piece already in the stash. A piece nothing
        -- here will take carries no badge -- pressing it says so in the footer -- rather than a "--"
        -- dressed up in the gold the price wears.
        priceOf = (self.mode == "sell") and function(item)
            local value = Vendor.sellValue(item)
            return value > 0 and (value .. "g") or nil
        end or nil,
        -- Buy only: a price the company cannot reach draws in the refusal colour, so "what can I take
        -- home" is answered by scanning the rack. A SELL price is money coming the other way and is
        -- never out of reach, so that tab hands over nothing to compare against.
        purse = (self.mode ~= "sell") and function() return self.player.gold or 0 end or nil,
        -- An empty rack answers for ITSELF: a shelf with nothing on it and a shelf you have narrowed to
        -- nothing are two different facts, and only the first one is the shop's.
        emptyText = function()
            if self.controls and self.controls:isNarrowed() then return "Nothing here matches the filter" end
            return nil
        end,
    })
end

-- Hand a rack's rows to its pool: buy is a store (each tile a ware with a price on it), sell is the
-- stash itself. Either way the cell index maps 1:1 to `g.rows`, so a press turns straight back into
-- the row the transaction code already knows how to run.
function Shop:fillPool(g)
    if self.mode == "sell" then
        local items = {}
        for _, row in ipairs(g.rows) do items[#items + 1] = row.item end
        g.pool:setItems(items)
    else
        local entries = {}
        for _, row in ipairs(g.rows) do
            entries[#entries + 1] = {
                id = row.entry and row.entry.id,
                price = row.entry and row.entry.price or 0,
                locked = row.locked,
                -- A SECOND REFUSAL, and a real one: a rolled row bought today is not a gate to climb,
                -- and a padlock over it would say "come back when you are stronger" about something
                -- the player owns already.
                sold = row.entry and row.entry.lockReason == "sold" or nil,
                -- `depth` came off with the unfound state it belonged to. A shut tile draws its price
                -- and a padlock now, like every other shut tile; where the rift also gives the piece up
                -- is a SENTENCE rather than a badge, and it is on the dwell with the rest of the
                -- reading (Shop:lockReason). Two roads to one piece do not fit in a corner.
                item = row.item, -- already instantiated at the level it sells at
                row = row,
            }
        end
        g.pool:setStore(entries)
    end
    local saved = self.gridState[g.key]
    if saved then
        g.pool.cursor = math.max(1, math.min(math.max(1, g.pool:count()), saved.cursor))
        g.pool.offset = math.max(0, math.min(g.pool:maxOffset(), saved.offset))
    end
end

-- Where every rack's cursor and scroll were, so a rebuild can put them back.
function Shop:rememberGrid()
    for _, g in ipairs(self.sections or {}) do
        if g.pool then self.gridState[g.key] = { cursor = g.pool.cursor, offset = g.pool.offset } end
    end
end

-- Single writer for which rack holds the cursor, keeping the pools' focus rings in sync (only the
-- focused pool draws one, so region-focus reads as one mark rather than two).
function Shop:setFocus(index)
    local n = #self.sections
    if n == 0 then self.focusIndex = 1 return end
    index = math.max(1, math.min(n, index or 1))
    -- Never park the cursor on an empty rack: it has no tile to describe and no press to answer.
    if self.sections[index].pool:count() == 0 then
        for i = 1, n do
            if self.sections[i].pool:count() > 0 then index = i break end
        end
    end
    self.focusIndex = index
    for i, g in ipairs(self.sections) do g.pool.focused = (i == index) end
end

function Shop:focusedSection() return self.sections[self.focusIndex] end

-- Step to the rack above or below, landing on the row nearest the one being left: leaving downward
-- lands on the new rack's top row, leaving upward on its bottom one, keeping the column. A rack with
-- nothing in it is stepped over.
function Shop:moveFocus(delta)
    local from = self:focusedSection()
    local col = from and ((from.pool.cursor - 1) % from.pool.cols) or 0
    local i = self.focusIndex + delta
    while self.sections[i] and self.sections[i].pool:count() == 0 do i = i + delta end
    local to = self.sections[i]
    if not to then return false end

    local pool = to.pool
    local row = (delta > 0) and 0 or (pool:totalRows() - 1)
    pool.cursor = math.max(1, math.min(pool:count(), row * pool.cols + col + 1))
    pool:scrollToCursor()
    pool:see(pool.cursor)
    self:setFocus(i)
    return true
end

-- A vertical step at a rack's EDGE belongs to the shelf rather than to the rack: the pool would clamp
-- it and leave the cursor against a wall with another rack on the far side. Everything else is the
-- pool's own, and it hands back the cell to act on when confirm is pressed.
function Shop:gridNav(button, joystick)
    local g = self:focusedSection()
    if not g then return end
    local pool = g.pool
    local pad = joystick ~= nil
    local row = math.floor((pool.cursor - 1) / pool.cols)
    local up = pad and button == "dpup" or (not pad and (button == "up" or button == "w"))
    local down = pad and button == "dpdown" or (not pad and (button == "down" or button == "s"))
    if up and row == 0 and self:moveFocus(-1) then return end
    if down and row >= pool:totalRows() - 1 and self:moveFocus(1) then return end

    local sel
    if pad then sel = pool:gamepadpressed(joystick, button) else sel = pool:keypressed(button) end
    if sel then self:activateRow(g.rows[sel]) end
end

-- Which rack the pointer is over, and which cell of it, or nil.
function Shop:cellUnder(x, y)
    for _, g in ipairs(self.sections) do
        local i = g.pool:indexAt(x, y)
        if i then return g, i end
    end
    return nil
end

-- What a section header says about the PATH it bands, beside its name: the shape of the discipline and
-- where the player stands in it. Nil for the base shelf, which is not a path and has nothing to stand in.
--
--   "rogue path  -  technique 14"      an unlocked subclass, and how far it has been grown
--   "Rogue 5  +  Mage 5"               a crossing not yet earned, and the two rungs that open it
--
-- This is what turns the Buy list into a progression tracker without a second screen. The shelf was
-- ALREADY banded by discipline and ALREADY ordered by gate depth -- the ladder was there and only the
-- rungs were labelled. Every path a house touches is a section here whether or not it is open, so the
-- list reads as "what this house can eventually teach me", with the locked stock under each heading
-- showing exactly what earning it buys. A tree screen names the node; this names the node and shows
-- the payload, which is the thing the player actually wants.
-- What the section IS, under the shape line: the class's or the discipline's own blurb -- its identity
-- and the mechanic it is built on (Item.classDescription / Class.description).
--
-- The shelf was banded and gated and counted and could still not answer the first question a player
-- asks of a heading they have never seen: what is a Warden, and what would having one do for me? A
-- LOCKED path collapses to its header, so this pane is the only room that question has -- "Knight x
-- Hunter, locked, 5 pieces of stock" names the price of a thing it never describes. The blurb is what
-- makes the ladder worth climbing rather than merely legible.
function Shop:sectionBlurb(classId)
    if classId then return Class.description(classId) end
    return Item.classDescription(self.def.class)
end

function Shop:pathMeta(classId)
    if not (classId and Class.defs[classId]) then return nil end

    local parents = Class.parents(classId)
    local names = {}
    for _, c in ipairs(parents) do names[#names + 1] = Item.classDisplayName(c) or c end
    -- Arity IS the distinction (models/class.lua): one parent is a subclass, two is a crossing.
    local shape = (#names >= 2) and (names[1] .. " x " .. names[2]) or ((names[1] or "?") .. " path")

    -- TWO LENGTHS OF THE SAME LINE. The pane has a column to itself and takes the whole reading; the
    -- band row shares one with a name and a count, and an open path's shape is the half a player who
    -- has already earned it does not need told -- so the row keeps only the standing.
    if Class.isUnlocked(self.player, classId) then
        local standing = "technique " .. Class.technique(self.player, classId)
        return shape .. "  -  " .. standing, standing
    end

    -- A LOCKED BAND SAYS WHAT OPENS IT, IN THE CLASS COLUMN'S WORDS. The Armory prints the same fact
    -- as a level in the house whose shelf is open and a "+ Mage 5" for a crossing's other half
    -- (ui/class_editor.lua's lockParts), and a player crossing the square between the two screens must
    -- not have to translate "Knight x Mage - locked" into "Knight 5 + Mage 5" to know what to do this
    -- afternoon. The house is named here where the Armory leaves it to its caption, because this row
    -- shares a column with the base rack rather than sitting under a heading.
    --
    -- It names the LEVELS and stops there, though a crossing also wants a subclass of each parent
    -- (Class.isUnlocked). Same reason the class column gives: the cheapest subclass in every house
    -- opens at 3 and no crossing asks less than 5, so a body at the levels has met that rule on the
    -- way past, and a second clause would be a line the player can never fail.
    local requires = (Class.defs[classId] or {}).requires or {}
    local parts = {}
    local function rung(class)
        return (Item.classDisplayName(class) or class) .. " " .. tostring(requires[class] or 0)
    end
    if requires[self.def.class] then parts[#parts + 1] = rung(self.def.class) end
    for _, parent in ipairs(parents) do
        if parent ~= self.def.class then parts[#parts + 1] = rung(parent) end
    end
    if #parts == 0 then return shape .. "  -  locked", "locked" end
    local gate = table.concat(parts, "  +  ")
    return gate, gate -- a gate is short already, and it is the whole of what the row has to say
end

-- Rebuild self.rows + the Menu for the current mode. Called on open, on mode switch, and after every
-- transaction so newly unlocked stock / spent gold / changed stash is reflected without reopening.
function Shop:refresh()
    local selected = self.menu and self.menu.selected or 1
    -- The scroll window is carried over as well as the selection. A rebuild that kept only the
    -- selection put the row back under the cursor but at whatever line scrollToSelection could reach
    -- it from -- so buying something forty rows down threw the list back to the top and dragged the
    -- window forward until the row scraped in at the bottom edge. A purchase changes no row's index;
    -- the list must not appear to move at all. `setMode` drops the menu first, so a mode switch still
    -- starts at the top.
    local scroll = self.menu and self.menu.scroll or 0
    self:rememberGrid() -- the grid shelf's equivalent of the two lines above
    -- WHAT THE SHELF READS, and now the only count on this panel: the rung of this house's class the
    -- company has reached (Quest.shelfRung -> Class.rosterLevel). A second figure stood beside it for a
    -- while -- the sponsor's finished-quest standing -- and it is gone with the line that printed it:
    -- one shelf, one gate, one number.
    self.shelfRung = Quest.shelfRung(self.player, self.vendorId)
    self.rows = {}

    if self.mode == "buy" then
        self:buildBuyRows()
    elseif self.mode == "fence" then
        self:buildFenceRows()
    else -- sell
        for i, item in ipairs(self.player.stash or {}) do
          -- Forging stock shares the shelf (models/material.lua) but is no counter's merchandise.
          if item.type ~= "material" then
            local value = Vendor.sellValue(item)
            local qty = (item.quantity or 1) > 1 and ("  x" .. item.quantity) or ""
            self.rows[#self.rows + 1] = {
                item = item, index = i, value = value,
                label = (item.name or "?") .. "  -  " .. (value > 0 and (value .. "g") or "--") .. qty,
                locked = value <= 0,
            }
          end
        end
    end

    -- WHAT THE CONTROLS OFFER FOLLOWS THE STOCK, so a shelf that grew a rung offers the type that came
    -- with it, and a tab with one kind of thing on it offers no strip at all. Done here rather than at
    -- open: the rows are rebuilt after every transaction, and a chip for a type nothing on the counter
    -- has any more is a control that can only empty the rack. Selections that still match survive it
    -- (PoolControls:setFilters); the strip is then re-measured, since its height is its chips'.
    if self.controls and self:hasPools() then
        self.controls:setFilters(self:filterGroups())
        self:relayoutControls()
    end

    -- The grid shelf stops here: it reads the same rows, and a Menu built over them would be a second
    -- cursor on the same list with nothing drawing it.
    if self:usesGrid() then
        self.menu = nil
        self:buildSections()
        return
    end

    local items = {}
    for i, row in ipairs(self.rows) do
        if row.header then
            -- A header with an `action` is one Menu will let the cursor land on (ui/menu.lua). Every
            -- BAND takes it -- a shut one included, because its pane is the only place the path is
            -- described and a row the cursor steps over is a row nobody can read.
            -- The caret points RIGHT at the rack it leads to, which is where the stock actually is;
            -- a band with none has no caret at all, because a disclosure mark is a promise.
            local hasStock = row.rows and #row.rows > 0
            items[#items + 1] = { label = row.label, header = true, isNew = row.isNew,
                -- The gate under the name, in the rail (Menu:drawHeader). Only on the shelf: the
                -- Market's rack labels have nothing to say on a second line.
                sub = row.band and row.meta or nil,
                collapsed = hasStock or nil, noCaret = not hasStock or nil,
                action = row.band and function() self:activateBand(self.rows[i]) end or nil }
        else
            items[#items + 1] = { label = row.label, isNew = row.isNew,
                action = function() self:activateRow(self.rows[i]) end }
        end
    end
    local shelf = self:usesShelf()
    self.menu = Menu.new(items, {
        buttonWidth = self.listW,
        buttonHeight = shelf and BAND_ROW_H or LIST_ROW_H,
        spacing = shelf and ROW_SPACING or 6,
        startY = shelf and self.railListY or self.detailY,
        centerX = self.listLeft + self.listW / 2,
        font = self.bodyFont,
        subFont = self.smallFont, -- a band row's gate, printed under its name
        maxVisible = shelf and MAX_VISIBLE or 11,
    })
    self.menu.selected = math.min(selected, math.max(#items, 1))
    self.menu.scroll = scroll -- scrollToSelection below clamps it and only nudges it if it has to
    -- A band header takes the cursor, so there is nothing here to step past. Kept because it is what
    -- guarantees the invariant -- the selection sits on a row that can be activated -- and the panel
    -- does not decide alone which rows Menu considers selectable.
    self.menu:clampSelectable()
    self.menu:scrollToSelection()
    -- Compute row rects now so the first draw/click works before the first update() tick.
    self.menu:layout()
    -- The rack is rebuilt UNCONDITIONALLY here rather than through syncBand: a purchase leaves the
    -- band where it was and changes what is on it, and a rack that only rebuilt on a changed key would
    -- keep showing the stock the shelf held a transaction ago.
    if self:usesShelf() then self:buildBandSection() end
end

function Shop:hasRows() return self.rows and #self.rows > 0 end

function Shop:setMode(mode)
    self.held = nil
    self.mode = mode
    self.swapFrom = nil -- leaving the fence puts down whatever was being traded
    self.menu = nil
    -- A NEW PAIR PER TAB, and not only because the two tabs name their default order differently
    -- (Shop:newControls): a filter is an answer about the list it was set on, and carrying "Type:
    -- armor" from the shelf onto the stash would hide the potions somebody just came to sell.
    self.controls = self:newControls()
    self:layout() -- the three tabs are three shapes; see Shop:layout
    -- A new tab opens at its top, on its first rack, in the column the cursor starts in: the carried
    -- cursor is a promise about the list you were reading, and this is a different one.
    self.sections, self.gridState, self.focusIndex = {}, {}, 1
    self.zone, self.bandKey = "bands", nil
    self:refresh()
end

function Shop:cycleMode(delta)
    if self.embedded and self.onCycleTab then return self.onCycleTab(delta) end
    local idx = 1
    for i, m in ipairs(self.modes) do if m == self.mode then idx = i end end
    self:setMode(self.modes[(idx - 1 + delta) % #self.modes + 1])
end

-- ---------------------------------------------------------------------------
-- The Fence (the Undercroft's service)
-- ---------------------------------------------------------------------------

-- TWO STEPS IN ONE LIST, rather than a modal over a modal. Step one lists what the fence will take;
-- picking a row swaps the same list for what it will give back, with a Back row at the top. The
-- alternative -- a chooser popup -- was rejected because the number of offers is not small or fixed
-- (ui/panels/choice.lua tops out at a handful of options) and because the detail column is the whole
-- reason this reads: the player needs to compare what they are giving up against what they would get,
-- and both are ordinary item rows with ordinary tooltips when they live in the same list.
function Shop:buildFenceRows()
    local recipes = self.player.recipes
    local unlocked, levels = Class.unlockedSet(self.player), Class.levelSet(self.player)

    if not self.swapFrom then
        for i, item in ipairs(self.player.stash or {}) do
          if item.type ~= "material" then -- forging stock is no fence's trade either (see the Sell tab)
            local offers = Vendor.swapOffers(self.vendorId, item, self.shelfRung, recipes, unlocked, levels)
            local fee = Vendor.swapFee(item)
            -- An item with nothing to trade for is LISTED AND GREYED rather than hidden, for the same
            -- reason the shelf greys a locked row: a stash entry that silently vanishes from a tab reads
            -- as a bug, and "nothing of its worth is on this shelf yet" is a real answer that points at
            -- the quest ladder. The reason lands in the detail column via fenceLockReason.
            self.rows[#self.rows + 1] = {
                item = item, index = i, offers = offers, fee = fee,
                label = (item.name or "?") .. "  -  " .. (#offers > 0 and (fee .. "g") or "--"),
                locked = #offers == 0 or not fee,
            }
          end
        end
        return
    end

    -- Step two: what the fence will hand back for the piece already on the counter.
    self.rows[#self.rows + 1] = { back = true, label = "< Back" }
    for _, entry in ipairs(self.swapFrom.offers or {}) do
        -- `item` is the blueprint, as on a Buy row: it is what the detail column, the sprite and the
        -- glossary all read, so an offer row must carry it or picking one shows a blank pane.
        self.rows[#self.rows + 1] = {
            item = Item.defs[entry.id], entry = entry, swapTo = entry,
            label = (entry.name or "?") .. "  -  " .. (entry.price or 0) .. "g",
        }
    end
end

-- The two refusals that belong to the PIECE rather than to the counter it is standing on, so the Sell
-- tab and the Fence give one answer for them instead of two. Nil when nothing about the item itself is
-- in the way and the counter has to speak for itself.
local function unsellable(item)
    if not item then return "Nothing to trade." end
    if Item.isBound(item) then return "Bound to its bearer. Not yours to trade, whatever it is worth." end
    if not item.price then return "Never had a price. Nobody will take it, here least of all." end
    return nil
end

-- Why the fence will not take this piece. Read by the detail column, so a greyed row explains itself
-- rather than merely refusing.
function Shop:fenceLockReason(row)
    local held = unsellable(row.item)
    if held then return held end
    -- The fence trades against THIS SHELF, and the shelf is open as far as the house's class is climbed
    -- (Quest.shelfRung). So what is missing is a rung, not an errand -- this line asked for work no
    -- house posts any more.
    return "Nothing of its worth on this shelf yet. Complete this house's quests at the Gate and come back."
end

-- Do the trade: the piece on the counter leaves the stash, its replacement arrives, the fee is paid.
--
-- The fee is checked BEFORE anything moves, so a player short of coin is told no rather than walked
-- through a swap that half-happens. Nothing else can fail after that point: the offer list was built
-- from unlocked stock, and Item.instantiate cannot decline.
function Shop:swap(row)
    local from, to = self.swapFrom, row.swapTo
    if not (from and to) then return end
    local fee = from.fee or 0
    if (self.player.gold or 0) < fee then
        self:setMsg("The fee is " .. fee .. "g. You have " .. (self.player.gold or 0) .. "g.", false)
        return
    end

    self.player.gold = (self.player.gold or 0) - fee
    -- Remove the traded piece by IDENTITY, not by the index the row was built with: the stash can be
    -- reordered by anything that ran since (a sale on the other tab, a stack merging), and an index
    -- that has gone stale would quietly fence the wrong item.
    for i, it in ipairs(self.player.stash or {}) do
        if it == from.item then table.remove(self.player.stash, i) break end
    end
    local got = Item.instantiate(to.id, 1, to.level or 0)
    table.insert(self.player.stash, got)
    Player.save()

    self.swapFrom = nil
    self.menu = nil
    self:refresh()
    self:setMsg("Traded " .. (from.item.name or "?") .. " for " .. (got.name or "?")
        .. "  (-" .. fee .. "g)", true)
end

function Shop:setMsg(text, ok) self.message, self.messageOk = text, ok end

function Shop:close()
    self.itemDebug = nil -- a context menu never outlives the panel it was opened over
    if self.onClose then self.onClose() end
end

-- ---------------------------------------------------------------------------
-- Transactions
-- ---------------------------------------------------------------------------

-- A PRESS ON A BAND WALKS INTO ITS RACK, which is the only thing a band can do: the reading was
-- already on screen before the press (the pane follows the cursor), so confirm is left meaning
-- "cross into the stock" rather than being a button that redraws what is drawn.
--
-- A SHUT BAND HAS A RACK TO WALK INTO AS WELL, and the walk is worth taking: the tiles are what the
-- path buys, and reading them one by one is the only way that question gets answered. What it adds is a
-- line in the footer naming the gate, so the player crossing into a rack where every plate is grey is
-- told once WHY rather than having to press a piece to find out. Said on the crossing rather than
-- printed forever, which is the same rule every other refusal on this panel keeps.
function Shop:activateBand(row)
    if not row then return end
    if row.shut and row.discipline then
        self:setMsg(self:lockReason({ discipline = row.discipline }), false)
    end
    if row.rows and #row.rows > 0 then
        self.zone = "grid"
        local g = self.sections[1]
        if g and g.pool then g.pool.focused = true end
    end
end

-- Walk the rack beside the band column. A LEFT STEP OFF ITS FIRST COLUMN comes back out to the bands:
-- the pool would clamp it and leave the cursor against a wall with the list it came from on the far
-- side of it, which is the same complaint Shop:gridNav answers for the Market's stacked racks.
function Shop:bandNav(button, joystick)
    local g = self.sections[1]
    if not (g and g.pool) then self.zone = "bands" return end
    local pool, pad = g.pool, joystick ~= nil
    local left = pad and button == "dpleft" or (not pad and (button == "left" or button == "a"))
    if left and (pool.cursor - 1) % pool.cols == 0 then
        self.zone = "bands"
        pool.focused = false
        return
    end
    local sel
    if pad then sel = pool:gamepadpressed(joystick, button) else sel = pool:keypressed(button) end
    if sel then self:activateRow(g.rows[sel]) end
end

function Shop:activateRow(row)
    if not row then return end
    if self.mode == "buy" then
        self:buy(row)
    elseif self.mode == "fence" then
        if row.back then
            self.swapFrom = nil; self.menu = nil; self:refresh()
        elseif row.swapTo then
            self:swap(row)
        elseif row.locked then
            self:setMsg(self:fenceLockReason(row), false)
        else
            self.swapFrom = row
            self.menu = nil
            self:refresh()
            -- Land on the first OFFER, not on the Back row that leads the list. Back is a way out
            -- rather than a thing, so it has no detail card -- opening step two with the cursor on it
            -- shows an empty pane at the exact moment the player most wants to compare what they are
            -- giving up against what they would get.
            if self.rows[2] then
                self.menu.selected = 2
                self.menu:scrollToSelection()
            end
            self:setMsg("For " .. (row.item.name or "?") .. ", the fence offers:", true)
        end
    else
        self:sell(row)
    end
end

-- Why a greyed shelf row is not yet buyable. A discipline row is held by its own gate, which no amount
-- of climbing the house's own class will open -- so that reason LEADS when the discipline is still
-- locked, and only a plain rung row falls back to "grow <class> to level N".
--
-- The Buy list collapses a fully-locked path to its header (buildBuyRows), so the first branch below is
-- not normally reachable FROM the shelf any more -- Shop:pathMeta says the same thing, compressed, on
-- the header instead. It is kept whole because it is the complete answer to the question and the panel
-- is not the only thing that decides which rows exist: Vendor.stock still returns that stock, and a
-- future caller (or a change to the collapse rule) must not silently fall through to "Locked."
function Shop:lockReason(entry)
    -- ALREADY TAKEN, and it is the one refusal here that is answered by WAITING. It leads because it is
    -- the shallowest: the ware is unlocked, found, affordable and the company owns one, and every
    -- sentence below would be a lie about a row that was buyable ten seconds ago. It names the clock
    -- rather than the ware, since "you bought this" is a thing the player already knows and "tomorrow"
    -- is the only part they can act on.
    if entry.lockReason == "sold" then
        return "Bought today. The counter deals three fresh wares in the morning."
    end
    -- A MONSTER'S OWN DROP, and the only refusal on this shelf that never opens. It leads for the same
    -- reason "sold" does -- every sentence below it would be a lie about a row that is never going to be
    -- buyable -- and it names the ROAD instead of the lock, because the road is the whole answer: there
    -- is a body down there carrying this, and killing it is how you get one.
    --
    -- AND IT IS THE ONE PLACE ON THIS SHELF THAT STILL SAYS A DEPTH OUT LOUD. Everywhere else a floor
    -- is the rift's to hand over rather than a shopkeeper's to read off a list (see the rung sentence
    -- at the foot of this function); here the floor IS the road, and the only one, so withholding it
    -- would leave the row saying nothing but no. And it is ONLY the road: the greyed plate already says
    -- the counter will not deal one, so a clause saying so again spends the line on the half the player
    -- can see and crowds out the half they can act on.
    if entry.lockReason == "monster drop" then
        if entry.unlockLevel then
            return "Dropped by creatures on Floor " .. entry.unlockLevel .. "."
        end
        return "Dropped by creatures."
    end
    -- (A THIRD REFUSAL STOOD HERE, "Found in Floor 6", for a ware no counter would deal until one had
    -- been hauled out of the rift. It is gone with the gate: a found ware opens on its class rung like
    -- everything else -- and the depth went with it, see the rung sentence below.)
    if entry.discipline and not Class.isUnlocked(self.player, entry.discipline) then
        -- A CROSSING names the parent path still missing, and the house that teaches it. "Unlock the
        -- Ninja path first" is true and useless -- it restates the lock. Naming the Arcanum turns it
        -- into somewhere to go, which is the only reason a locked row is worth showing at all.
        local missing = Class.missingParents(self.player, entry.discipline)
        local parts = {}
        for _, class in ipairs(missing) do
            local house = Vendor.get(Vendor.forClass(class))
            local label = (Item.classDisplayName(class) or class):lower() .. " path"
            parts[#parts + 1] = house and (label .. " (" .. house.name .. ")") or label
        end
        if #parts > 0 then
            return "Locked: needs a " .. table.concat(parts, " and a ") .. "."
        end
        -- Parents held (or a subclass, which has none): what stands in the way is its own gate quest.
        local def = Class.defs[entry.discipline]
        local gate = def and (def.requiredQuests or {})[1]
        local quest = gate and Quest.defs[gate]
        local name = Class.displayName(entry.discipline) or entry.discipline
        if quest and quest.name then
            return "Locked: complete \"" .. quest.name .. "\" to open the " .. name .. " path."
        end
        return "Locked: the " .. name .. " path is not open yet."
    end
    -- The deepest cut: the path is open, but this piece asks that you have actually GROWN into it.
    if entry.disciplineLevel and Class.level(self.player, entry.discipline) < entry.disciplineLevel then
        local name = Class.displayName(entry.discipline) or entry.discipline
        return "Locked: grow " .. name .. " to level " .. entry.disciplineLevel .. "."
    end
    -- THE RUNG IS A CLASS LEVEL, and this sentence was the last place still calling it a quest count.
    -- A house asks for no work at all any more -- its shelf climbs as the class it teaches does
    -- (Quest.shelfRung -> Class.rosterLevel) -- so "complete 3 more of this house's quests" named a
    -- deed the player cannot go and do, in a currency the game stopped counting. `unlockLevel` keeps
    -- its authored name on the blueprint (docs/shelf.md, where it is the derived slot); what it MEANS
    -- is the rung, and the rung is a level.
    --
    -- Said in the class's own words, and the class is the entry's rather than the house's: the Market
    -- sells all seven and gates each ware on its own class (models/market.lua's per-item rung), so a
    -- shelf-wide name would be wrong on the one counter that has no class of its own.
    --
    -- IT READS `rung`, NOT `unlockLevel`, and the two only agree on a priced ware. A found one's rung
    -- is its authored `unlockLevel` (models/vendor.lua's lockReason); before the fold it was whatever the last
    -- grade pass left on it, which for two fifths of the catalogue is nothing at all. Reading the rank
    -- here would promise a gate at level 0 over a tile that refuses the press until level 5.
    local need = entry.rung or entry.unlockLevel or 0
    -- A HOUSE'S SHELF IS RAISED BY ITS RIFT QUESTS NOW (2026-12-23, models/rift_quest.lua: "instead of rows
    -- gating by class level, it's quest completion total"), so a house's locked row names the quests that
    -- open it. The Market has no class of its own and still gates each ware on its class level, below.
    if need > (self.shelfRung or 0) and self.def.class and self.vendorId then
        local more = require("models.rift_quest").toNext(self.player, self.vendorId, need)
        return ("Locked: complete %d more quest%s for %s."):format(more, more == 1 and "" or "s",
            self.def.name or "this house")
    end
    if need > (self.shelfRung or 0) then
        local class = entry.class or self.def.class
        local name = class and (Item.classDisplayName(class) or class)
        local said = name and ("Locked: grow " .. name .. " to level " .. need .. ".")
            or ("Locked: grow this house's class to level " .. need .. ".")
        -- AND NO DEPTH, which is the half that came off. This used to end " Found in Floor 6." on
        -- anything the rift gives up, on the grounds that a found ware is reached two ways and naming
        -- only the ladder leaves a player waiting on the wrong road. But this gate OPENS: grow the
        -- class and the counter deals the piece, which is the whole answer the sentence owes. The other
        -- road is a place in the rift, and where a thing falls is the rift's to give up -- a shelf that
        -- reads the drop table aloud spoils the one surprise the descent is made of. (The trophy above
        -- is the exception, and it earns it by having no ladder at all.)
        return said
    end
    return "Locked."
end

-- WHY THE TILE UNDER THE CURSOR CANNOT BE TAKEN, for the tooltip that is already open on it. Nil when
-- the transaction would go through, so an ordinary piece's card closes on its flavour as it always has.
--
-- The rack says THAT a piece is out of reach twice over -- a greyed plate for a gate, a red price for an
-- empty purse (ui/pool_grid.lua) -- and neither says WHICH gate or HOW short. That sentence used to live
-- in the detail pane beside the list; the pane is gone with the switch to tiles, so it goes where the
-- rest of the reading went. It is the same sentence the footer prints on the press (Shop:buy), reached
-- by hovering instead of by being refused.
--
-- Gold is asked SECOND: a locked piece has no price worth discussing, and being told the purse is short
-- of a number that is not yet on offer would send the player after the wrong thing.
function Shop:refuseReason(row)
    if not row then return nil end
    if self.mode == "buy" then
        if row.locked then return row.entry and self:lockReason(row.entry) or "Locked." end
        local price = row.entry and row.entry.price or 0
        local gold = self.player.gold or 0
        if gold < price then
            return "Not enough gold: it asks " .. price .. "g and the purse holds " .. gold .. "g."
        end
    elseif self.mode == "sell" and row.locked then
        return unsellable(row.item) or "Cannot be sold here."
    end
    return nil
end

-- Buying ASKS first. A shelf row is one press away from the cursor on every input device -- and on the
-- pad and the keyboard, confirm is the same button that moves you around the list -- so the old
-- straight-through buy meant a stray Enter spent gold that takes quests to earn back, with a sell-back
-- at a fraction of the price as the only undo. The question names the item and the price and stops
-- there: the purse is already on screen behind it, and the two buttons need no explaining.
--
-- Affordability is settled BEFORE the question is asked. Being walked through a confirmation and only
-- then told no is a worse answer than being told no on the press.
-- What the company already holds of a thing, in one line under its price. It is the other half of "is
-- this worth 30 gold": a second Mana Potion is worth what the first one is, a second copy of a piece
-- only one body can wear is worth much less, and the shelf cannot tell the player which of those they
-- are looking at. The split is named because the two halves spend differently -- what is in the pile is
-- there to be handed out, what is in a grid is already somebody's -- and a total with no split would
-- read as "you have four of these" to a player carrying four on four different bodies.
function Shop:heldLine(itemId)
    local total, stashed, worn = Player.ownedCount(self.player, itemId)
    if total <= 0 then return "You have none." end
    local parts = {}
    if stashed > 0 then parts[#parts + 1] = stashed .. " in the stash" end
    if worn > 0 then parts[#parts + 1] = worn .. " carried" end
    return "You have " .. total .. " already: " .. table.concat(parts, ", ") .. "."
end

function Shop:buy(row)
    local entry = row.entry
    if entry.locked then
        self:setMsg(self:lockReason(entry), false)
        return
    end
    local gold = self.player.gold or 0
    if gold < entry.price then
        self:setMsg("Not enough gold.", false)
        return
    end
    local item = Item.instantiate(entry.id, nil, entry.level)
    -- The reading comes WITH the question. The tile the player pressed carried its tooltip under the
    -- cursor and the confirmation used to cover it with a name and a number, which is the least of what
    -- an item is -- and on the pad and the keyboard there was never a cursor holding it open at all. It
    -- is measured once here rather than per frame; nothing about the item changes while the box is up.
    local layout = ItemTooltip.measure(item)
    self.confirm = Choice.new({
        title = "Confirm Purchase",
        prompt = (item.name or "?") .. "  -  " .. entry.price .. " gold\n" .. self:heldLine(entry.id),
        pane = layout and {
            w = layout.w, h = layout.h,
            draw = function(x, y) ItemTooltip.paint(layout, x, y) end,
        } or nil,
        options = (function()
            -- THE TRAY'S HAND-OVER, for the keys and the pad: one option per body that can take it, then
            -- the stash, then Cancel. The mouse does the same by dragging nothing -- it picks the ware up
            -- and presses a chip (Shop:hold, Shop:handTo).
            local opts = {}
            for _, char in ipairs(self.tray.members()) do
                if not self:refuseFor(char, entry) then
                    opts[#opts + 1] = { label = "Give to " .. (char.name or "them"), accent = BOON_BLUE,
                        cb = function() self.confirm = nil; self:handTo(char, entry) end }
                end
            end
            opts[#opts + 1] = { label = "Buy", desc = "Into the stash", accent = { 0.42, 0.80, 0.62 },
                cb = function() self.confirm = nil; self:commitBuy(entry) end }
            opts[#opts + 1] = { label = "Cancel", accent = { 0.78, 0.52, 0.50 },
                cb = function() self.confirm = nil end }
            return opts
        end)(),
        onClose = function() self.confirm = nil end,
    })
end

function Shop:commitBuy(entry)
    if not Player.spendGold(self.player, entry.price) then
        self:setMsg("Not enough gold.", false)
        return
    end
    local item = Item.instantiate(entry.id, nil, entry.level)
    Player.addToStash(self.player, item)
    -- The gold has actually left the purse, so the counter makes the sound a counter makes. ON THE
    -- COMMIT and not on Shop:buy, which only asks: the confirmation carries a Cancel, and coins under
    -- the question would tell the player they had spent something they had not.
    Sound.play("shop.buy")
    -- ONE EACH OFF TODAY'S RACK. The three rolled rows are the counter's perishable half
    -- (models/market.lua): taking one takes it off the counter until the roll turns over, where it
    -- stands greyed rather than vanishing. The standing rack is untouched -- it sells the same draught
    -- all day, which is the whole of what a standing rack is for.
    if entry.rack == Market.TODAY then
        Market.recordSold(self.player, Player.tripsHome(self.player), entry.id)
    end
    -- Unseen in the stash until looked at, exactly like a granted reward: the message below says it is
    -- in the stash, and the dot is what makes that findable once the stash is sixty rows long. (An
    -- inventory RESHUFFLE never marks -- see Player.markNew -- so only arrivals dot.)
    Player.markNew(self.player, Player.NEW_STASH, entry.id)
    Player.save()
    self:setMsg(item.name .. " bought. It is in your stash.", true)
    self:refresh()
end

-- WHAT THE SALE LEAVES, in one line under the price -- the sell side of Shop:heldLine, and the one
-- fact the Sell tab cannot show: a stash row counts the pile, never the copies already on somebody's
-- grid. "Your last one" is the sentence that stops the mistake this question exists to stop. The split
-- repeats heldLine's for the same reason it exists there: what is in the pile is there to be handed
-- out, what is on a grid is already somebody's.
function Shop:leavesLine(itemId, n)
    local total, stashed, worn = Player.ownedCount(self.player, itemId)
    local left = math.max(0, total - n)
    if left <= 0 then return "Your last one." end
    local parts = {}
    local pile = math.max(0, stashed - n)
    if pile > 0 then parts[#parts + 1] = pile .. " in the stash" end
    if worn > 0 then parts[#parts + 1] = worn .. " carried" end
    if #parts == 0 then return "You would keep " .. left .. "." end
    return "You would keep " .. left .. ": " .. table.concat(parts, ", ") .. "."
end

-- SELLING ASKS TOO, and for a harder reason than buying does. The press is the same stray Enter on the
-- same list, but the undo is worse: a sale pays half (Vendor.sellValue) and buying the piece back --
-- where this house stocks it at all -- costs the full price, so a mis-press on the Sell tab is a real
-- loss rather than a slow one. The question is the same shape as the purchase's, tooltip pane and all,
-- because a sale is the same decision read from the other side: this thing, this number, yes or no.
--
-- A STACK IS ASKED ONCE, NOT TWICE. The count popup already stands between the press and the gold with
-- a Cancel on it, so it IS the confirmation -- it was simply never told what the count was worth, and
-- its button said "Move". It says both now (ui/quantity_popup.lua's `note` and `confirmLabel`), and a
-- second are-you-sure card behind a card the player just answered would only teach them to hammer
-- through both.
function Shop:sell(row)
    local item = row.item
    local value = Vendor.sellValue(item)
    if value <= 0 then
        self:setMsg((item.name or "That") .. " can't be sold here.", false)
        return
    end
    if Item.isStackable(item) and (item.quantity or 1) > 1 then
        self.quantityPopup = QuantityPopup.new({
            max = item.quantity, value = item.quantity,
            title = "Sell how many?", label = item.name,
            confirmLabel = "Sell",
            note = function(n) return "+" .. (value * n) .. " gold" end,
            onConfirm = function(n) self.quantityPopup = nil; self:commitSell(item, value, n) end,
            onCancel = function() self.quantityPopup = nil end,
        })
        return
    end
    -- Measured once here, exactly as the purchase does it: nothing about the piece changes while the
    -- box is up, and the reading the player had under the cursor should not be what the question covers.
    local layout = ItemTooltip.measure(item)
    self.confirm = Choice.new({
        title = "Confirm Sale",
        prompt = (item.name or "?") .. "  -  +" .. value .. " gold\n" .. self:leavesLine(item.id, 1),
        pane = layout and {
            w = layout.w, h = layout.h,
            draw = function(x, y) ItemTooltip.paint(layout, x, y) end,
        } or nil,
        options = {
            { label = "Sell", accent = { 0.42, 0.80, 0.62 },
                cb = function() self.confirm = nil; self:commitSell(item, value, 1) end },
            { label = "Cancel", accent = { 0.78, 0.52, 0.50 },
                cb = function() self.confirm = nil end },
        },
        onClose = function() self.confirm = nil end,
    })
end

function Shop:commitSell(item, value, n)
    n = math.max(1, math.min(n, item.quantity or 1))
    item.quantity = (item.quantity or 1) - n
    if item.quantity <= 0 then
        for i, it in ipairs(self.player.stash or {}) do
            if it == item then Player.takeFromStash(self.player, i) break end
        end
    end
    Player.addGold(self.player, value * n)
    Player.save()
    self:setMsg("Sold " .. n .. "x " .. (item.name or "item") .. " for " .. (value * n) .. "g.", true)
    self:refresh()
end

-- ---------------------------------------------------------------------------
-- Draw
-- ---------------------------------------------------------------------------

function Shop:update(dt)
    if self.sheet then if self.sheet.update then self.sheet:update(dt) end return end
    -- The confirmation owns everything while it is up, the analog stick included -- Menu:update reads
    -- the stick directly, so leaving it ticking would let the list scroll under the question.
    if self.confirm then return end
    if self.quantityPopup then self.quantityPopup:update(dt) return end
    if self:usesGrid() then return end -- a pool has no tick: it moves only when it is pressed
    if self:hasRows() then
        self.menu:update(dt)
        self:seeSelectedRow()
        self:syncBand()
    end
end

-- The selected row is the row being READ -- the detail pane on the right is showing it in full -- so
-- landing on it is what clears its unseen dot, whether the cursor got there by mouse, key or pad.
-- Checked here rather than at each of those input paths for exactly that reason, and it costs nothing
-- while the selection sits on a row with no mark (Player.seeNew is a table lookup, and only a real
-- clearing writes a save).
function Shop:seeSelectedRow()
    local row = self.rows and self.rows[self.menu.selected]
    if not (row and row.isNew and row.entry) then return end
    row.isNew = false
    local menuItem = self.menu.items[self.menu.selected]
    if menuItem then menuItem.isNew = nil end
    if Player.seeNew(self.player, Player.NEW_STOCK, row.entry.id) then Player.save() end
end

-- A BAND'S DOT IS ITS STOCK'S DOT, so it goes out with the last tile that wore one.
--
-- The rail is built once (Shop:buildBuyRows) and a tile clears its own mark the moment it is looked at,
-- which left the band carrying a red dot over a rack with nothing new in it -- a mark that outlives what
-- it is about, on the row whose whole job is to say which band to walk into. A player who finds one
-- stale dot stops believing the rest of them, and the dot is the only thing on this screen that
-- answers "what opened while I was down there".
--
-- RE-DERIVED FROM THE ROWS rather than counted down, because a count is a second ledger and the rows
-- are the first one; the marks clear from a tile, a rebuild and a purchase, and only one of those three
-- would have remembered to decrement.
function Shop:refreshBandDots()
    for i, row in ipairs(self.rows or {}) do
        if row.header and row.rows then
            local any = false
            for _, sub in ipairs(row.rows) do
                if sub.isNew then
                    any = true
                    break
                end
            end
            row.isNew = any or nil
            local item = self.menu and self.menu.items and self.menu.items[i]
            if item then item.isNew = row.isNew end
        end
    end
end

function Shop:draw()
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", 0, 0, Scale.WIDTH, Scale.HEIGHT)

    if not self.embedded then
        self:drawTopBar()
        self:drawModeSelector()
    end
    if self:usesGrid() then
        self:drawSections()
    elseif self:usesShelf() and self:hasRows() then
        self:drawKeeper()
        self:drawRail()
        self.menu:draw()
        self:drawRailMeta()
        self:drawBandPane()
    elseif self:hasRows() then
        self.menu:draw()
        self:drawHeaderMeta()
        self:drawLockedOverlay()
        self:drawDetail()
    else
        love.graphics.setFont(self.bodyFont)
        Theme.set(Theme.muted)
        local empty = "Your stash is empty."
        if self.mode == "buy" then
            empty = "Nothing for sale."
        elseif self.mode == "fence" then
            -- Two different emptinesses, and saying "your stash is empty" for the second would be a
            -- lie: a company can be carrying plenty and simply have nothing this shelf can match.
            empty = self.swapFrom and "Nothing of its worth on this shelf." or "Nothing here to trade."
        end
        love.graphics.printf(empty, self.boxX, self.boxY + 240, BOX_W, "center")
    end

    -- The two view controls, on whichever header line this shape gave them (Shop:layoutControls) --
    -- drawn after the racks, so a button is never under a well's border, and before the tooltip and the
    -- modals, which are the things that are allowed to cover them.
    if self:hasPools() then self.controls:draw() end
    self:drawHeld()

    self:drawFooter()
    if not self.embedded then self:drawBack() end
    self.tray:draw()
    -- Over the box and under the modals: the tooltip IS the detail pane now, and a pane that a
    -- confirmation could print through would be worse than no pane at all.
    -- An open dropdown owns the rack it covers, so the tooltip stands down while it is up: the pointer
    -- is on a chip, and a reading of whatever tile happens to be under the panel is an answer to a
    -- question nobody asked.
    if self:hasPools() and not self.controls:isOpen() then self:drawGridTooltip() end
    if self:hasPools() then self.controls:drawOverlay() end
    if self.quantityPopup then self.quantityPopup:draw() end
    if self.confirm then self.confirm:draw() end
    if self.itemDebug then self.itemDebug:draw() end -- last: it is modal over everything above
    if self.sheet then self.sheet:draw() end -- a body's sheet, opened from the tray, over the counter
    love.graphics.setColor(1, 1, 1)
end

-- THE HOUSE'S BAR. Its mark and name hard left, its tabs beside them, and the two figures that decide
-- what the shelf will let you do hard right: the purse, and the rung this counter is open to.
--
-- THE VENDOR CARD IS GONE AND THIS IS WHAT IT BECAME. That card was a 240px column holding three lines
-- of text -- gold, rung, description -- and 450px of nothing under them, which does not read as a spare
-- column but as a panel that failed to finish drawing. Two of its three lines are numbers the player
-- checks WHILE reading prices, so they belong on the bar above the prices; the third is prose read
-- once, and it moved to the head of the rail (Shop:drawRail) where the house's own ladder starts.
--
-- The mark rides ON the name, which is the place it is best learned: a player is standing still,
-- reading the name, and will next meet this same shape alone on a 32px tile out on the ground
-- (ui/overworld_map.lua).
function Shop:drawTopBar()
    local x0, y0 = self.boxX, self.boxY
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", x0, y0, BOX_W, TOPBAR_H, Theme.R, Theme.R)
    Theme.set(Theme.frame, 0.8)
    love.graphics.line(x0, y0 + TOPBAR_H, x0 + BOX_W, y0 + TOPBAR_H)

    love.graphics.setFont(self.titleFont)
    Theme.set(Theme.ink)
    love.graphics.print(Theme.ellipsize(self.title, self.titleFont, 330), x0 + BACK.w + 16,
        y0 + TOPBAR_H / 2 - self.titleFont:getHeight() / 2)

    -- Hard right, in the order they are asked: what I can spend, then how deep this shelf goes.
    local right = x0 + BOX_W - 24
    local goldFont = Theme.display(26)
    love.graphics.setFont(goldFont)
    Theme.set(Theme.accentAmber)
    local gold = (self.player.gold or 0) .. " gold"
    local gw = goldFont:getWidth(gold)
    love.graphics.print(gold, right - gw, y0 + 6)
    -- THE RUNG THIS COUNTER IS OPEN TO, which is the one number that decides what is on it: a house
    -- sells its class's ladder and stops at the level the company has reached in that class
    -- (Quest.shelfRung -> Class.rosterLevel). The "N more to unlock" detail lives on each locked tile
    -- instead. A vendor with no shelf of its own shows nothing.
    if self.def.sells ~= false and self.def.class then
        love.graphics.setFont(self.smallFont)
        Theme.set(Theme.muted)
        -- The shelf's rung is the house's completed rift quests (Quest.shelfRung).
        local n = self.shelfRung or 0
        local rung = n .. " quest" .. (n == 1 and "" or "s") .. " completed"
        love.graphics.print(rung, right - self.smallFont:getWidth(rung), y0 + 44)
    end
end

-- THE RAIL: the house's own sentence, then its ladder. Menu draws the band rows themselves (name over
-- gate, see Menu:drawHeader); this is the ground they stand on and the head above them.
function Shop:drawRail()
    local x = self.listLeft
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", x, self.topY, RAIL_W, self.floorY - self.topY, Theme.R, Theme.R)
    Theme.set(Theme.hairline)
    love.graphics.line(x + RAIL_W, self.topY + 6, x + RAIL_W, self.floorY - 6)
end

-- WHO IS BEHIND THIS COUNTER: the shopkeeper, their face, the house's name, and under it the one
-- sentence the house says about itself. The pane itself is ui/keeper.lua, which is where the argument
-- for it lives -- why the face is the vendor's own and not the house's companion, and why the house's
-- MARK is an honest placeholder to ship in front of art nobody has drawn yet.
--
-- IT WAS THIS FILE'S OWN, and it moved out the day the rest of the city's rooms asked for it. Every
-- panel behind a desk is a counter with somebody standing at it -- the bench, the ward, the sand, the
-- stone -- and seven copies of a pane is the city's one fixed landmark drifting seven ways.
function Shop:drawKeeper()
    -- The whole height of the room, and no line under it: the house's sentence was the speech the
    -- author struck from every keeper.
    Keeper.draw(self.vendorId, self.keeperX, self.keeperY, self.keeperW, self.keeperH or KEEPER_H, {
        nameFont = Theme.display(20),
        title = self.title,
        line = false,
    })
end

function Shop:drawModeSelector()
    love.graphics.setFont(self.bodyFont)
    for _, m in ipairs(self.modes) do
        local r = self.segRects[m]
        local active = (self.mode == m)
        Theme.set(active and Theme.panel or Theme.panel2)
        love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        love.graphics.setLineWidth(active and 1.5 or 1)
        Theme.set(active and Theme.accentAmber or Theme.frame)
        love.graphics.rectangle("line", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
        Theme.set(active and Theme.accentAmber or Theme.muted)
        love.graphics.printf(MODE_LABEL[m], r.x, r.y + r.h / 2 - 10, r.w, "center")
    end
end

-- The grid shelf: one labelled rack per section, stacked. The label carries the rack's own count, the
-- way the stash's header does (ui/panels/party.lua) -- same phrase, same place, same two screens.
function Shop:drawSections()
    love.graphics.setFont(self.smallFont)
    for _, g in ipairs(self.sections) do
        Theme.set(Theme.muted)
        love.graphics.print(g.label .. " (" .. #g.rows .. ")", g.pool.x, g.labelY)
        g.pool:draw()
    end
    love.graphics.setColor(1, 1, 1)
end

-- The reading, sourced by the device in use so it never lingers out of place: with the mouse it hangs
-- off the pointer and shows only while a tile is hovered; with keyboard/gamepad it sits at the focused
-- rack's cursor cell. Same rule, and the same call, as the Armory's stash (Party:drawActiveTooltip) --
-- which is the whole point of drawing the counter as tiles.
--
-- No `owner`: a shop has no focused body to price a piece against. What can carry it is the Armory's
-- question, one door down.
function Shop:drawGridTooltip()
    if self.confirm or self.quantityPopup or self.itemDebug then return end
    local item, ax, ay, row
    if InputMode.isMouse() then
        for _, g in ipairs(self.sections) do
            if g.pool.hover then
                item, row = g.pool:itemAt(g.pool.hover), g.rows[g.pool.hover]
                ax, ay = self.mx, self.my
                break
            end
        end
    else
        -- On the house shelf the cursor can be in the band column instead, where there is no tile to
        -- describe: a tooltip left hanging over the rack would be a reading of whatever the last band
        -- happened to leave under it.
        local g = (not (self:usesShelf() and self.zone == "bands")) and self:focusedSection() or nil
        if g and g.pool then
            item, row = g.pool:itemAt(g.pool.cursor), g.rows[g.pool.cursor]
            local cx, cy, cw = g.pool:cellRect(g.pool.cursor)
            if cx then ax, ay = cx + cw, cy end
        end
    end
    if item and ax then
        ItemTooltip.draw(item, ax, ay, Scale.WIDTH, nil, nil, self:refuseReason(row))
    end
end

-- What the rail says beyond the name and the gate Menu has already printed: the count hard right on the
-- name's own line, and the caption on the rule where the shopping stops.
--
-- An overlay rather than a longer label because a Menu row carries one string, and packing a name and a
-- count into it with spaces does not hold under a proportional face. The name's baseline comes back off
-- the item (`labelY`, set by Menu:drawHeader) rather than being recomputed here, so the count cannot
-- drift off the line it belongs to when the row's metrics change.
function Shop:drawRailMeta()
    love.graphics.setFont(self.smallFont)
    for i, row in ipairs(self.rows) do
        local slot = self.menu.items[i]
        if row.header and slot and slot.x then
            local ty = slot.labelY or (slot.y + slot.h / 2 - self.smallFont:getHeight() / 2)
            if row.rule then
                -- The one rule across the rail. Menu drew the hairline at its foot; this is the word.
                Theme.set(Theme.muted, 0.65)
                Theme.printTracked("NOT YET OPEN", slot.x + HEADER_PAD,
                    slot.y + slot.h - self.smallFont:getHeight() - 6, slot.w, 1)
            elseif row.count then
                -- Muted, never amber: the NAME is the earned thing and already wears the accent
                -- (Menu:drawHeader), so a second gold on one line would flatten the distinction the
                -- theme keeps between "live" and "structure".
                Theme.set(Theme.muted)
                local cw = self.smallFont:getWidth(row.count)
                love.graphics.print(row.count, slot.x + slot.w - HEADER_PAD - cw, ty + 2)
            end
        end
    end
end

-- Menu has no disabled row, so grey the locked/unsellable/maxed ones by painting over them.
function Shop:drawLockedOverlay()
    for i, row in ipairs(self.rows) do
        local slot = self.menu.items[i]
        if row.locked and slot and slot.x then
            Theme.set(Theme.mount, 0.6)
            love.graphics.rectangle("fill", slot.x, slot.y, slot.w, slot.h, Theme.R, Theme.R)
        end
    end
end

-- The first `maxLines` lines of a wrapped block, with the cut one ellipsized. The band's blurb sits in
-- a fixed reserve above a rack whose rect never moves (Shop.new), so a wordier discipline has to be
-- cut rather than allowed to push the tiles down the column.
local function printClamped(text, font, x, y, w, maxLines)
    local _, lines = font:getWrap(text, w)
    love.graphics.setFont(font)
    local drawn = math.min(#lines, maxLines)
    for i = 1, drawn do
        local line = lines[i]
        if i == maxLines and #lines > maxLines then line = Theme.ellipsize(line .. " ...", font, w) end
        love.graphics.print(line, x, y + (i - 1) * font:getHeight())
    end
    return drawn * font:getHeight()
end

-- THE BAND THE CURSOR IS ON, in full: what the path is, where it stands, and its stock as tiles. The
-- reading leads and the rack follows, because the question a band answers ("what is a Warden, and what
-- would having one do for me") is the one a grid of tiles structurally cannot -- it was the whole
-- argument for this shelf keeping a list when the Market gave one up.
--
-- A SHUT BAND SHOWS ITS RACK TOO, greyed to the last plate, with the pitch for its gate above the tiles
-- rather than instead of them (Shop:bandPitch measures it; the rack is laid out under what it takes).
-- What a path IS still leads -- a player who has never held a Warden's gear needs the sentence before
-- the pieces mean anything -- but the pieces follow it now, because "what do I get" is a question a
-- count of them cannot answer and a rack of them answers by being read.
function Shop:drawBandPitch(pitch, x)
    local y = self.bandTop
    if pitch.blurb then
        Theme.set(Theme.ink)
        printClamped(pitch.blurb, self.bodyFont, x, y, pitch.w, BAND_PITCH_LINES)
        y = y + pitch.blurbH + 10
    end
    if pitch.reason then
        love.graphics.setFont(self.bodyFont)
        love.graphics.setColor(0.9, 0.6, 0.55)
        love.graphics.printf(pitch.reason, x, y, pitch.w, "left")
    end
end

function Shop:drawBandPane()
    local row = self.rows[self.menu.selected]
    if not (row and row.band) then return end
    local x, w = self.rackLeft, self.rackW

    -- The heading line over the rack: what this band is, what it costs to stand in, and how much is on
    -- it. One line, because the tiles under it are the answer and this is only the label on the drawer.
    local ty = self.rackTop
    love.graphics.setFont(self.headFont)
    Theme.set(row.shut and Theme.muted or Theme.accentAmber)
    local name = Theme.ellipsize(row.label or "", self.headFont, w * 0.5)
    love.graphics.print(name, x, ty)
    local after = x + self.headFont:getWidth(name) + 14

    -- The Filter/Sort pair shares this line, hard right (Shop:layoutControls), so what is left of it
    -- is what the gate clause may take. Measured rather than fixed: the pair is two words wide at the
    -- Market and three at a house, and a clamp guessed at either would ellipsize the other.
    local gateRoom = math.max(60, (self.controlsLeft or (x + w)) - after - 12)

    love.graphics.setFont(self.smallFont)
    local sy = ty + self.headFont:getHeight() - self.smallFont:getHeight() - 1
    -- (No count here. The rail row for this same band is printing it 400px to the left, and one figure
    -- said twice on one screen reads as two figures until you check.)
    --
    -- Steel for a path this company stands in, muted for one it has yet to open: the gate is a fact
    -- about somewhere else, and the theme keeps that distinction between "live" and "structure".
    Theme.set(row.shut and Theme.muted or Theme.cursor)
    -- The base shelf is not a path and pathMeta gives it nothing -- and it needs nothing, because the
    -- name beside it already said which house's rack this is. A clause saying so again says less.
    if row.pathLine then
        love.graphics.print(Theme.ellipsize(row.pathLine, self.smallFont,
            math.min(w * 0.42, gateRoom)), after, sy)
    end

    local g = self.sections[1]
    if g and g.pool and g.key == row.key then
        if g.pitch then self:drawBandPitch(g.pitch, x) end
        g.pool:draw()
        love.graphics.setColor(1, 1, 1)
        return
    end

    -- NOTHING ON THIS RACK AT ALL -- a band that stocks not one piece, which is a house with an unwritten
    -- corner of catalogue rather than a gate. The room the tiles would have had says so, and says what
    -- the path is while it has the space.
    -- This block FLOWS, where everything above it is pinned. Nothing here has to hold still for a rack
    -- that is not being drawn, so a one-line blurb does not leave three lines of hole above its gate.
    local py = self.bandTop + 8
    if row.blurb then
        Theme.set(Theme.ink)
        py = py + printClamped(row.blurb, self.bodyFont, x, py, math.min(w, 620), 4) + 18
    end
    love.graphics.setFont(self.bodyFont)
    love.graphics.setColor(0.9, 0.6, 0.55)
    local reason = row.discipline and self:lockReason({ discipline = row.discipline })
        or "Nothing on this rack."
    love.graphics.printf(reason, x, py, math.min(w, 620), "left")
    if (row.total or 0) > 0 then
        love.graphics.setFont(self.smallFont)
        Theme.set(Theme.muted)
        local stock = (row.total == 1) and "1 piece of stock waits"
            or (row.total .. " pieces of stock wait")
        love.graphics.print(stock .. " behind it.", x, py + 30)
    end
end

function Shop:drawDetail()
    local row = self.rows[self.menu.selected]
    if not row then return end
    -- A header is a band, and a band's column is Shop:drawBandPane's -- the only list left that draws
    -- this pane (the Fence) has none, so there is nothing here to describe.
    if row.header then return end
    -- The fence's Back row is a navigation control rather than a thing, so it has no item and nothing
    -- to describe. Guarded here rather than by giving it a dummy item, which would put a blank card in
    -- the detail column and read as a broken row.
    if row.back then return end
    local item = row.item
    if not item then return end
    local x, y, w = self.detailX, self.detailY, self.detailW
    local accent = TYPE_COLOR[item.type] or DEFAULT_COLOR

    -- The item's own art sits top-right of the pane; the header and description wrap in the column to
    -- its left (textW). Stock without art (or under headless) keeps the full width, exactly as before.
    local SPR = 64
    local spr = Sprite.load(item.sprite)
    local hasSprite = type(spr) == "userdata"
    local textW = hasSprite and (w - SPR - 12) or w
    if hasSprite then
        love.graphics.setColor(1, 1, 1)
        local sw, sh = spr:getDimensions()
        local scale = math.min(SPR / sw, SPR / sh)
        love.graphics.draw(spr, x + w - SPR / 2, y + SPR / 2, 0, scale, scale, sw / 2, sh / 2)
    end

    love.graphics.setFont(self.headFont)
    love.graphics.setColor(accent[1], accent[2], accent[3])
    love.graphics.printf(item.name or "?", x, y, textW, "left")
    love.graphics.setFont(self.smallFont)
    Theme.set(Theme.muted)
    love.graphics.printf((item.type or "item"):upper(), x, y + 26, textW, "left")
    -- The discipline this item falls under, opposite its type on the same line. It is the shelf's own
    -- answer to "why is this here and not on the open rack": a priced row in the locked deeper cut
    -- names the discipline that unlocked it, and a multiclass row names the one that put it on THIS
    -- vendor's shelf rather than the other parent's. Most stock carries none and the line stays bare.
    ItemTooltip.printDiscipline(item, x, y + 26, textW, self.smallFont)

    love.graphics.setFont(self.bodyFont)
    Theme.set(Theme.ink)
    local desc = item.description or ""
    love.graphics.printf(desc, x, y + 48, textW, "left")
    -- Where the mechanical block picks up: right under the description (or the sprite, whichever runs
    -- lower), not at a fixed row -- a one-line description no longer leaves a gap before the stats.
    local _, descLines = self.bodyFont:getWrap(desc, textW)
    local descBottom = y + 48 + #descLines * self.bodyFont:getHeight()
    local contentTop = math.max(descBottom, hasSprite and (y + SPR) or descBottom) + 12

    -- The story line reads last, just above the glossary (docs/item-text.md): in buy/sell it sits under
    -- the stat block, drawn there below.
    local function drawFlavor(fy)
        if item.flavor and item.flavor ~= "" then
            return ItemTooltip.printFlavor(item.flavor, x, fy, w, self.bodyFont)
        end
        return 0
    end

    -- Quick stats. The item's primary stat -- the one magnitude that defines it (armor's defense, a
    -- blade's Power), quoted at its current level -- leads the block for ANY item, armor included.
    local sy = contentTop
    love.graphics.setFont(self.smallFont)
    local function statLine(label, value, valueColor)
        Theme.set(Theme.muted)
        love.graphics.print(label, x, sy)
        local vc = valueColor or Theme.ink
        love.graphics.setColor(vc[1], vc[2], vc[3])
        love.graphics.printf(value, x, sy, w, "right")
        sy = sy + 20
    end
    local ab = item.activeAbility
    -- A dry-run against a zero-stat caster surfaces a healing ability's restored amount by the Power.
    local out = ab and Combat.abilityOutput(nil, item)
    local primaryValue, primaryLabel = Item.primaryStat(item)
    if primaryValue then statLine(primaryLabel, tostring(primaryValue), { 0.95, 0.72, 0.48 }) end
    if out and out.heal > 0 then statLine("Heal", "+" .. out.heal, { 0.55, 0.90, 0.58 }) end
    -- A standing rule's own magnitude (Item.traitRows), at the level on the shelf. For a charm that is
    -- nothing but a passive it is the ONLY number on the card -- there is no primary stat and no ability
    -- to quote -- and this is the counter where the buying decision gets made.
    for _, traitRow in ipairs(Item.traitRows(item)) do statLine(traitRow.label, traitRow.value) end
    if ab then
        if ab.target then statLine("Target", Item.targetLabel(ab)) end
        -- No Range row for a self-cast: it has exactly one legal aim cell and the number answers a
        -- question it never asks. Same rule the in-battle tooltip follows, off the same helper, so
        -- the counter and the grid say one thing about an item (see Item.targetLabel).
        if ab.target ~= "self" then statLine("Range", tostring(ab.range or 1)) end
        if ab.speed then statLine("Speed", tostring(ab.speed)) end
        -- One line however many pools it draws on: the shelf is comparing weapons, not budgeting a
        -- turn, so "4 mana + 5 stamina" is the useful shape here (the in-battle tooltip splits them).
        local costs = Item.costs(ab)
        if #costs > 0 then
            local parts = {}
            for _, c in ipairs(costs) do parts[#parts + 1] = c.amount .. " " .. c.stat end
            statLine("Cost", table.concat(parts, " + "))
        end
    end

    -- The story line closes the mechanical block, sat just above the glossary that follows it.
    local flavorH = drawFlavor(sy + 6)
    if flavorH > 0 then sy = sy + 6 + flavorH end

    -- What the shelf otherwise never says: every status this thing can inflict and every keyword its
    -- ability declares, defined in the room between the stat block and the price. This column has no
    -- "Applies" row of its own -- unlike the in-battle tooltip -- so for a shopper the glossary is the
    -- ONLY place a weapon admits it burns. It sizes itself to the gap and spends a "+n more" on
    -- anything that will not fit, rather than running over the transaction line below.
    local glossY = sy + 10
    local glossMaxH = (self.boxY + BOX_H - 96) - 12 - glossY
    local entries = Glossary.forItem(item, nil, out or false)
    if #entries > 0 and glossMaxH > 0 then
        love.graphics.setColor(0.30, 0.33, 0.40, 0.8)
        love.graphics.line(x, glossY - 6, x + w, glossY - 6)
        GlossaryPanel.drawColumn(entries, x, glossY, w, glossMaxH,
            { nameFont = self.smallFont, descFont = self.glossFont, capFont = self.glossFont })
    end

    -- The transaction line for this mode.
    love.graphics.setFont(self.bodyFont)
    local ty = self.boxY + BOX_H - 96
    if self.mode == "buy" then
        if row.entry.locked then
            love.graphics.setColor(0.9, 0.6, 0.55)
            love.graphics.printf(self:lockReason(row.entry), x, ty, w, "left")
        else
            love.graphics.setColor(0.95, 0.85, 0.55)
            love.graphics.printf("Price: " .. row.entry.price .. " gold", x, ty, w, "left")
        end
    elseif self.mode == "fence" then
        -- Step one names the FEE, step two names what the trade actually costs and gives, because
        -- those are the two different questions the player is asking at those two moments.
        if row.swapTo then
            love.graphics.setColor(0.7, 0.85, 0.7)
            love.graphics.printf("Trade " .. (self.swapFrom.item.name or "?") .. " for this  -  "
                .. (self.swapFrom.fee or 0) .. " gold", x, ty, w, "left")
        elseif row.locked then
            love.graphics.setColor(0.9, 0.6, 0.55)
            love.graphics.printf(self:fenceLockReason(row), x, ty, w, "left")
        else
            love.graphics.setColor(0.95, 0.85, 0.55)
            love.graphics.printf("Fee: " .. (row.fee or 0) .. " gold  -  "
                .. #(row.offers or {}) .. " on offer", x, ty, w, "left")
        end
    else
        if row.value > 0 then
            love.graphics.setColor(0.7, 0.85, 0.7)
            love.graphics.printf("Sell value: " .. row.value .. " gold each", x, ty, w, "left")
        else
            love.graphics.setColor(0.9, 0.6, 0.55)
            love.graphics.printf("Cannot be sold here.", x, ty, w, "left")
        end
    end
end

-- THE BAR AT THE SHELF'S FOOT (the author's canvas): what is held and the two ways to finish with it --
-- hand it to someone in the tray, or Buy to stash -- or, with nothing held, the last thing said and how
-- to pick a ware up. Under the shelf column only; the keeper stands beside it.
function Shop:drawFooter()
    local x = self.boxX + KEEPER_W + 32
    local w = self.boxX + BOX_W - x
    local y = self.barY
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", x, y, w, BAR_H)
    Theme.set(Theme.frame)
    love.graphics.line(x, y + 0.5, x + w, y + 0.5)
    self.stashBtn, self.dropBtn = nil, nil
    local titleFont, lineFont = Theme.display(26), Theme.body(20)
    local textW = w - 48
    local title, line, titleColor
    local held = self.held and self.held.entry
    if held then
        -- The two buttons, hard right: Buy to stash, and put it back.
        self.dropBtn = { x = x + w - 16 - 72, y = y + 12, w = 72, h = 72 }
        self.stashBtn = { x = self.dropBtn.x - 12 - 200, y = y + 12, w = 200, h = 72 }
        textW = self.stashBtn.x - x - 36
        local item = Item.defs[held.id] or {}
        title = (item.name or held.id) .. " · " .. (held.price or 0) .. " gold"
        titleColor = Theme.accentAmber
        line = ((self.player.gold or 0) < (held.price or 0)) and "Not enough gold."
            or "Hand it to someone below, or buy it to the stash."
    elseif self.message then
        title = self.message
        titleColor = self.messageOk and Theme.ink or Theme.accentWeapon
        line = (self.mode == "buy") and "Pick up another ware, or click someone below to open their sheet." or nil
    else
        local pad = InputMode.isGamepad()
        if self.mode == "buy" then
            title, titleColor = "Pick up a ware", Theme.muted
            line = pad and "A: pick up    LB/RB: switch list    B: back"
                or (InputMode.isKeyboard() and "Enter: buy    Tab: switch list    Esc: back"
                or "Click a ware, then click someone below. Click someone to open their sheet.")
        else
            title, titleColor = (self.mode == "sell") and "Pick something to sell" or "Pick a piece", Theme.muted
            line = pad and "A: confirm    LB/RB: switch list    B: back" or "Enter: confirm    Tab: switch list    Esc: back"
        end
    end
    love.graphics.setFont(titleFont)
    love.graphics.setColor(titleColor or Theme.ink)
    love.graphics.print(Theme.ellipsize(title or "", titleFont, textW), x + 24, y + 14)
    if line then
        love.graphics.setFont(lineFont)
        Theme.set(Theme.muted)
        love.graphics.print(Theme.ellipsize(line, lineFont, textW), x + 24, y + 54)
    end
    if self.stashBtn then
        local hotS = InputMode.isMouse() and pointIn(self.stashBtn, self.mx or -1, self.my or -1)
        local hotD = InputMode.isMouse() and pointIn(self.dropBtn, self.mx or -1, self.my or -1)
        Theme.set(hotS and Theme.accentAmber or Theme.frame)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", self.stashBtn.x, self.stashBtn.y, self.stashBtn.w, self.stashBtn.h, Theme.R, Theme.R)
        Theme.set(hotD and Theme.accentAmber or Theme.frame)
        love.graphics.rectangle("line", self.dropBtn.x, self.dropBtn.y, self.dropBtn.w, self.dropBtn.h, Theme.R, Theme.R)
        love.graphics.setFont(lineFont)
        Theme.set(Theme.ink)
        love.graphics.printf("Buy to stash", self.stashBtn.x, self.stashBtn.y + 24, self.stashBtn.w, "center")
        love.graphics.setLineWidth(3)
        local cx, cy = self.dropBtn.x + 36, self.dropBtn.y + 36
        love.graphics.line(cx - 11, cy - 11, cx + 11, cy + 11)
        love.graphics.line(cx + 11, cy - 11, cx - 11, cy + 11)
        love.graphics.setLineWidth(1)
    end
end

-- THE HELD WARE stands out of the rack: a gold ring a little proud of its tile, so it reads as picked up.
function Shop:drawHeld()
    if not self.held then return end
    for _, g in ipairs(self.sections or {}) do
        for i, row in ipairs(g.rows or {}) do
            if row == self.held and g.pool and g.pool.cellRect then
                local x, y, w, h = g.pool:cellRect(i)
                if x then
                    Theme.set(Theme.accentAmber)
                    love.graphics.setLineWidth(3)
                    love.graphics.rectangle("line", x - 3, y - 5, w + 6, h + 6, 6, 6)
                    love.graphics.setLineWidth(1)
                end
                return
            end
        end
    end
end

-- BACK, in the top-left corner where every screen with a way back keeps it.
function Shop:drawBack()
    local hot = InputMode.isMouse() and pointIn(BACK, self.mx or -1, self.my or -1)
    Theme.set(hot and Theme.panel or Theme.panel2)
    love.graphics.rectangle("fill", BACK.x, BACK.y, BACK.w, BACK.h)
    Theme.set(Theme.hairline)
    love.graphics.line(BACK.x + BACK.w + 0.5, BACK.y, BACK.x + BACK.w + 0.5, BACK.y + BACK.h)
    Theme.set(Theme.ink)
    love.graphics.setLineWidth(3)
    local cx, cy = BACK.x + BACK.w / 2, BACK.y + BACK.h / 2
    love.graphics.line(cx + 6, cy - 12, cx - 6, cy, cx + 6, cy + 12)
    love.graphics.setLineWidth(1)
end

-- ---------------------------------------------------------------------------
-- Handing a ware to a body (the tray)
-- ---------------------------------------------------------------------------

-- Pick a ware up off the shelf, or put it back if it is the one already held. A locked ware says why
-- and is not picked up.
function Shop:hold(row)
    if not (row and row.entry) then return end
    if row.entry.locked then self:setMsg(self:lockReason(row.entry), false) return end
    if self.held and self.held.entry == row.entry then self.held = nil return end
    self.held = row
    self.message = nil
end

-- Why `char` cannot take the held ware, or nil when it can.
function Shop:refuseFor(char, entry)
    entry = entry or (self.held and self.held.entry)
    if not entry then return nil end
    local item = Item.defs[entry.id]
    if item and not Character.canEquip(char, item) then return "Can't wear" end
    local stacks = item and Item.isStackable(item)
    local merges = false
    if stacks then
        for _, held in ipairs(Character.eachItem(char)) do
            if held.id == entry.id and Item.isStackable(held) and (held.quantity or 1) < Item.maxStack(held) then
                merges = true
            end
        end
    end
    if not merges and not Character.firstEmptySlot(char) then return "Full" end
    if (self.player.gold or 0) < (entry.price or 0) then return "Short of gold" end
    return nil
end

-- What a chip reads while a ware is held: why that body cannot take it, or that it can.
function Shop:chipTag(char)
    if not self.held then return nil end
    local why = self:refuseFor(char)
    if why then return why, Theme.muted end
    local entry = self.held.entry
    local item = Item.defs[entry.id]
    if item and Item.isStackable(item) then
        local n = 0
        for _, held in ipairs(Character.eachItem(char)) do
            if held.id == entry.id then n = n + (held.quantity or 1) end
        end
        return "Carries " .. n .. " → " .. (n + 1), BOON_BLUE
    end
    return "Can wear it", BOON_BLUE
end

-- Buy the held ware (or `entry`) straight into `char`'s next open square. The hand-over IS the
-- confirmation: the ware was picked up on purpose and put down on a body on purpose.
function Shop:handTo(char, entry)
    entry = entry or (self.held and self.held.entry)
    if not (entry and char) then return end
    local why = self:refuseFor(char, entry)
    if why then
        local item = Item.defs[entry.id]
        local _, sentence = Character.canEquip(char, item or {})
        self:setMsg(why == "Can't wear" and (sentence or "They cannot wear it.")
            or (why == "Full" and ((char.name or "They") .. " has no open square.")) or "Not enough gold.", false)
        return
    end
    if not Player.spendGold(self.player, entry.price) then self:setMsg("Not enough gold.", false) return end
    local item = Item.instantiate(entry.id, nil, entry.level)
    if not Character.addItem(char, item) then
        self.player.gold = (self.player.gold or 0) + entry.price
        self:setMsg((char.name or "They") .. " has no open square.", false)
        return
    end
    Sound.play("shop.buy")
    if entry.rack == Market.TODAY then
        Market.recordSold(self.player, Player.tripsHome(self.player), entry.id)
    end
    Player.save()
    self.held = nil
    self:setMsg((item.name or "It") .. " bought for " .. (char.name or "them") .. ". It is in their next open square.", true)
    self:refresh()
end

-- A BODY'S SHEET OVER THE COUNTER: the Armory's panel on that body, and closing it comes back here.
function Shop:openSheet(char)
    local Party = require("ui.panels.party")
    local sheet = Party.new({
        player = self.player,
        title = char and char.name or "The Company",
        onClose = function() self.sheet = nil end,
    })
    if char and sheet.chars and sheet.focusChar then
        for i, c in ipairs(sheet.chars) do
            if c == char or c.id == char.id then sheet:focusChar(i) break end
        end
    end
    self.sheet = sheet
end

-- ---------------------------------------------------------------------------
-- Input
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- The item debug menu (development builds only)
-- ---------------------------------------------------------------------------

-- Open the debug context menu on the shelf row under the pointer. Returns true when one opened.
-- A LOCKED row counts: what it stands on is a blueprint like any other, and "why can I not buy this
-- yet" is one of the questions the menu's grade page exists to answer -- so the lookup goes through
-- Menu:indexAt, which does not care whether the row can be activated.
function Shop:openItemDebug(x, y)
    local row
    if self:hasPools() then
        local g, i = self:cellUnder(x, y)
        row = g and g.rows[i]
    end
    if not row and not self:usesGrid() and self:hasRows() then
        local i = self.menu:indexAt(x, y)
        row = i and self.rows[i]
    end
    if not row or not row.item then return false end
    local menu = DebugMenu.forItem({
        x = x, y = y,
        item = row.item,
        onClose = function() self.itemDebug = nil end,
        -- A reload changes the name and the price the row's LABEL was built from, so the shelf is
        -- rebuilt rather than left reading yesterday's figures.
        refresh = function() self:refresh() end,
    })
    if not menu then return false end
    self.itemDebug = menu
    return true
end

function Shop:mousemoved(x, y)
    self.mx, self.my = x, y -- where the tooltip hangs while the mouse is the device in use
    if self.itemDebug then self.itemDebug:mousemoved(x, y) return end
    if self.confirm then self.confirm:mousemoved(x, y) return end
    if self.quantityPopup then self.quantityPopup:mousemoved(x, y) return end
    if self.sheet then return self.sheet:mousemoved(x, y) end
    self.tray:mousemoved(x, y)
    -- An open dropdown takes the pointer whole: it covers the rack, and a hover that lit a tile under
    -- it would move the rack's cursor to somewhere the player cannot see.
    if self:hasPools() and self.controls:mousemoved(x, y) then return end
    if self:hasPools() and self.controls:isOpen() then return end
    if self:hasPools() then
        for _, g in ipairs(self.sections) do g.pool:mousemoved(x, y) end
    end
    -- The shelf has both, and both take the move: the band under the pointer becomes the selection
    -- (Menu:mousemoved), which is what makes the rack beside it follow the mouse with no press.
    if not self:usesGrid() and self:hasRows() then
        self.menu:mousemoved(x, y)
        self:syncBand()
    end
end

-- Hand over the close X, the Buy/Sell mode tabs, or any item row; arrow elsewhere. When the
-- sell-quantity popup is open it owns the pointer. See ui/cursor.lua.
function Shop:cursorKind(x, y)
    if self.itemDebug then return self.itemDebug:cursorKind(x, y) end
    if self.confirm then return self.confirm:cursorKind(x, y) end
    if self.quantityPopup then return self.quantityPopup:cursorKind(x, y) end
    if self.sheet then return self.sheet.cursorKind and self.sheet:cursorKind(x, y) or "arrow" end
    if (not self.embedded and pointIn(BACK, x, y)) or self.tray:isHot(x, y) then return "hand" end
    if pointIn(self.stashBtn, x, y) or pointIn(self.dropBtn, x, y) then return "hand" end
    for _, m in ipairs(self.embedded and {} or self.modes) do
        if pointIn(self.segRects[m], x, y) then return "hand" end
    end
    if self:hasPools() and self.controls:pointerOver(x, y) then return "hand" end
    if self:hasPools() then
        for _, g in ipairs(self.sections) do
            if g.pool:contains(x, y) then return "hand" end -- cells and the two scroll arrows
        end
    end
    if not self:usesGrid() and self:hasRows() and self.menu:mouseOverItem(x, y) then return "hand" end
    return "arrow"
end

function Shop:wheelmoved(dx, dy)
    if self.sheet then return self.sheet.wheelmoved and self.sheet:wheelmoved(dx, dy) end
    if self.itemDebug then self.itemDebug:wheelmoved(dx, dy) return end
    if self.confirm then return end -- the list must not scroll out from under the question
    if self.quantityPopup then self.quantityPopup:wheelmoved(dy) return end
    -- ...and neither must the rack, under an open dropdown standing on top of it.
    if self:hasPools() and self.controls:isOpen() then return end
    if self:hasPools() then
        -- The rack UNDER THE POINTER scrolls, not the focused one: with two racks stacked, a wheel
        -- that moved the other one would read as the shelf ignoring the mouse. On the house shelf the
        -- pointer is as often over the band column, which falls through to the list below.
        for _, g in ipairs(self.sections) do
            if g.pool:contains(self.mx or -1, self.my or -1) then
                g.pool:wheelmoved(dy)
                g.pool:mousemoved(self.mx, self.my)
                return
            end
        end
        if self:usesGrid() then return end
    end
    if self:hasRows() then self.menu:wheelmoved(dx, dy) end
end

-- The sheet over the counter drags and types (a rename); the counter itself does neither.
function Shop:mousereleased(x, y, button)
    if self.sheet and self.sheet.mousereleased then return self.sheet:mousereleased(x, y, button) end
end
function Shop:textinput(t)
    if self.sheet and self.sheet.textinput then return self.sheet:textinput(t) end
end

function Shop:mousepressed(x, y, button)
    if self.sheet then return self.sheet:mousepressed(x, y, button) end
    if self.itemDebug then self.itemDebug:mousepressed(x, y, button) return end
    if self.confirm then self.confirm:mousepressed(x, y, button) return end
    if self.quantityPopup then self.quantityPopup:mousepressed(x, y, button) return end
    if button == 2 then self:openItemDebug(x, y) return end
    if button ~= 1 then return end
    if not self.embedded and pointIn(BACK, x, y) then self:close() return end
    if self.tray:mousepressed(x, y, button) then return end
    if self.held and pointIn(self.stashBtn, x, y) then
        local entry = self.held.entry
        self.held = nil
        self:commitBuy(entry)
        return
    end
    if self.held and pointIn(self.dropBtn, x, y) then self.held = nil return end
    for _, m in ipairs(self.embedded and {} or self.modes) do
        if pointIn(self.segRects[m], x, y) then self:setMode(m) return end
    end
    -- BEFORE THE RACKS, always: the dropdowns are drawn over the tiles, so a press that fell through
    -- one of them would shut a menu and buy a sword with the same click.
    if self:hasPools() and self.controls:mousepressed(x, y, button) then return end
    if self:hasPools() then
        for i, g in ipairs(self.sections) do
            local hit, cell = g.pool:mousepressed(x, y, button)
            if hit then
                -- A press on a tile is the transaction; a press on a scroll arrow is not, and the
                -- pool answers the second one itself.
                if cell then
                    self.zone = "grid" -- the mouse moved the cursor into the rack by landing in it
                    self:setFocus(i)
                    -- ON THE BUY TAB THE MOUSE PICKS THE WARE UP (the tray hands it over); the keys and
                    -- the pad still ask, through Shop:buy's confirmation, which names the bodies too.
                    if self.mode == "buy" then self:hold(g.rows[cell]) else self:activateRow(g.rows[cell]) end
                end
                return
            end
        end
    end
    if not self:usesGrid() and self:hasRows() then
        -- The band column. A click on a band walks into its rack, which is what the row's action does;
        -- the selection is already there from the hover, so nothing needs syncing after it.
        if self.menu:mouseOverItem(x, y) then self.menu:mousepressed(x, y, button) return end
    end
end

function Shop:keypressed(key)
    if self.sheet then return self.sheet:keypressed(key) end
    if self.itemDebug then self.itemDebug:keypressed(key) return end
    if self.confirm then self.confirm:keypressed(key) return end
    if self.quantityPopup then self.quantityPopup:keypressed(key) return end
    -- An open dropdown owns the keyboard, Esc and Tab included: while a panel is up those two shut it
    -- rather than closing the shop or changing tab under it (PoolControls answers true for both).
    if self:hasPools() and self.controls:keypressed(key) then return end
    if key == "escape" then
        if self.held then self.held = nil return end -- a held ware is put back before the counter is left
        self:close() return
    end
    if key == "tab" then self:cycleMode(1) return end
    -- The two view controls, each on a key the footer names. Not Tab: that is the tab strip's, and a
    -- second meaning for it would be the one key on this panel that does two things.
    if self:hasPools() then
        if key == "f" then self.controls:toggle("filters") return end
        if key == "r" then self.controls:toggle("sort") return end
    end
    -- Wherever there are tiles left/right walk them, so Tab (and the shoulders) are the only way across
    -- the tabs. A plain list has one column and can spare the two keys; a rack cannot.
    if self:usesGrid() then self:gridNav(key) return end
    if self:usesShelf() then
        if self.zone == "grid" then self:bandNav(key) return end
        if key == "right" or key == "d" then self:activateBand(self.rows[self.menu.selected]) return end
        if self:hasRows() then self.menu:keypressed(key); self:syncBand() end
        return
    end
    if key == "left" or key == "a" then self:cycleMode(-1)
    elseif key == "right" or key == "d" then self:cycleMode(1)
    elseif self:hasRows() then self.menu:keypressed(key) end
end

function Shop:gamepadpressed(joystick, button)
    if self.sheet then return self.sheet:gamepadpressed(joystick, button) end
    if self.itemDebug then self.itemDebug:gamepadpressed(joystick, button) return end
    if self.confirm then self.confirm:gamepadpressed(joystick, button) return end
    if self.quantityPopup then self.quantityPopup:gamepadpressed(joystick, button) return end
    if self:hasPools() and self.controls:gamepadpressed(joystick, button) then return end
    -- Y and X open the two view controls -- the free face buttons, with A on the transaction and B on
    -- the way out. Named in the footer beside their keyboard halves (Shop:drawFooter).
    if self:hasPools() and button == "y" then self.controls:toggle("filters") return end
    if self:hasPools() and button == "x" then self.controls:toggle("sort") return end
    if button == "b" and self.held then self.held = nil
    elseif button == "b" then self:close()
    elseif button == "leftshoulder" then self:cycleMode(-1)
    elseif button == "rightshoulder" then self:cycleMode(1)
    elseif self:usesGrid() then self:gridNav(button, joystick or true)
    elseif self:usesShelf() then
        if self.zone == "grid" then self:bandNav(button, joystick or true)
        elseif button == "dpright" then self:activateBand(self.rows[self.menu.selected])
        elseif self:hasRows() then self.menu:gamepadpressed(joystick, button); self:syncBand() end
    elseif self:hasRows() then self.menu:gamepadpressed(joystick, button) end
end

return Shop
