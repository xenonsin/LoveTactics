-- THE GATE: the guild's desk at the mouth of the rift, and the last screen before going down.
--
-- WHAT IS HERE (the author's mock, 2026-12-24: "there needs to be the guild receptionist that greets you
-- and confirms you want to go down. A board with quests can also be displayed and can be used to modify
-- the run"):
--
--   the receptionist  full height on the left, the way every keeper stands (no speech box: the author
--                     struck it out of the mock)
--   the quest board   the houses' postings (models/rift_quest.lua), up to four taken; each one names the
--                     burden and the boon it puts on the run and the shelf it pays toward
--   the company       the tray along the foot (ui/tray.lua), the strip every other screen wears; its
--                     right-hand Bench opens who goes down (the four plates over the roster,
--                     ui/expedition_picker.lua) as a screen of its own over this one
--   Go down           the confirmation. Pressing it IS saying yes; there is no second ask
--
-- AND NOT THE ARMORY. "Ready the company" stood here and opened the whole loadout over the stair. The
-- author: "the gate shouldn't have a copy of the armory either, all the prep should be done before the
-- gate". The kit is changed in the Armory in town, and in the rift from the Loadout button between rooms
-- (states/delve.lua).
--
-- A WIPE DOES NOT LAND HERE. A beaten company wakes in the city (states/delve.lua's onLoss), where the
-- Ward and the shelves are.
--
-- Three inputs (the project standard). Mouse: click a posting to take or drop it, a chip or Bench to pick
-- who goes down, click Go down. Keyboard / pad: arrows walk Back, the postings, Go down and Bench.

local State = require("states")
local Descent = require("models.descent")
local Gate = require("models.gate")
local Player = require("models.player")
local RiftQuest = require("models.rift_quest")
local Scale = require("scale")
local Theme = require("ui.theme")
local InputMode = require("input_mode")
local VendorIcons = require("ui.vendor_icons")
local SeedReadout = require("ui.seed_readout") -- the numbers behind the stair, in a dev build only
local Picker = require("ui.expedition_picker") -- four plates over the company; who goes down (the Bench)
local Tray = require("ui.tray")                -- the company along the foot, as in town and in the rift
local Injury = require("models.injury")
local CoachBubble = require("ui.coach_bubble") -- the first visit's one instruction, pinned to Go down
local TutorialNote = require("ui.panels.tutorial_note")
local Locale = require("models.locale")
local Keeper = require("ui.keeper")            -- the guild's receptionist

local CITY = "conversation_tutorial_city"
local NOTES = "conversation_tutorial_notes"

local gate = {}

local W, H = Scale.WIDTH, Scale.HEIGHT
local PAD = 24
local KEEPER_W = 330
local BOARD_X = PAD + KEEPER_W + PAD
local BOARD_W = W - PAD - BOARD_X
local TILE_GAP = 16
local BACK = { x = PAD, y = 12, w = 72, h = 72 }
local GO_W, GO_H = 300, 88

-- The two colours a posting's rows are read by (the mock's): a burden is the warm red of a cost, a boon
-- the cool blue of a gift, and what it pays is gold.
local BURDEN = { 0.878, 0.447, 0.310 }
local BOON = { 0.435, 0.596, 0.835 }
local TAKEN_FILL = { 0.165, 0.149, 0.094 }

local fonts
local function loadFonts()
    if fonts then return end
    fonts = { title = Theme.display(34), head = Theme.display(26), tile = Theme.display(24),
        body = Theme.body(20), small = Theme.body(18), button = Theme.display(28) }
end

-- Iselle's tally. KEPT WIRED, NOT DRAWN: it is parked (Descent.COUNT_PARKED), and clearing that one flag
-- brings the meter back with its arrival beat intact (ui/count_meter.lua).
local countMeter = require("ui.count_meter").new()

local function inside(r, x, y) return r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end
local function say(text) gate.message, gate.messageTimer = text, 3.5 end

-- The board is the condensed rift's (models/delve.lua). A parked mode -- a hunt posting handed over by the
-- old quest board, or the parked fifteen-floor rift -- sets out without one.
local function boardOn()
    return require("models.delve").ON and not gate.posting
end

-- ---------------------------------------------------------------------------
-- Going down
-- ---------------------------------------------------------------------------

-- SETTING OUT ON A POSTING (the parked quest board, docs/hunts.md). Kept so the debug column's parked
-- modes still start.
local function setOut()
    gate.panel = nil
    local QuestRun = require("models.quest_run")
    local picked = gate.run and gate.run.party
    local run = QuestRun.begin(gate.player, gate.posting,
        (gate.posting.seed or 0) + (gate.player.runsStarted or 0) * 7919 + os.time() % 9973)
    if picked and gate.player.descentRun then gate.player.descentRun.party = picked end
    gate.player.runsStarted = (gate.player.runsStarted or 0) + 1
    Player.active = gate.player
    local Hunt = require("models.hunt")
    if Hunt.ON then
        return State.switch(require("states.game"), Hunt.floor(run, gate.player), nil, gate.player)
    end
    State.switch(require("states.quest_map"), { player = gate.player, run = run })
end

-- GO DOWN. In the condensed rift the taken postings ride onto the run (Delve.begin calls RiftQuest.carry).
-- The coach bubble is spent here, by the deed, and saved with the run.
local function descend()
    gate.panel = nil
    local Delve = require("models.delve")
    local FieldRun = require("models.field_run")
    if FieldRun.ON then
        -- THE FREE-ROAM RIFT (2026-12-29): start on any floor whose boss above has fallen; floor one
        -- until then, with no picker to read.
        if not Descent.gateCoached(gate.player) then Descent.markGateCoached(gate.player) end
        local picked = gate.run and gate.run.party
        local function start(F)
            gate.panel = nil
            gate.player.descentRun = nil
            Player.unpack(gate.player)
            FieldRun.begin(gate.player, F, picked)
            Player.active = gate.player
            Player.save()
            return State.switch(require("states.delve"), { player = gate.player })
        end
        local openTo = FieldRun.openTo(gate.player)
        if openTo <= 1 then return start(1) end
        gate.panel = require("ui.panels.floor_pick").new({
            openTo = openTo,
            circleName = function(F) return FieldRun.circleName(F) end,
            onPick = start,
            onClose = function() gate.panel = nil end,
        })
        return
    end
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
    -- The parked fifteen-floor rift: the stair is where the rollback point is taken (run.entry).
    if not Descent.gateCoached(gate.player) then
        Descent.markGateCoached(gate.player)
        Player.save()
    end
    local run = gate.run or Descent.new(gate.player)
    run.entry = nil
    Player.unpack(gate.player)
    Player.active = gate.player
    State.switch(require("states.game"), Descent.floorQuest(run, gate.player), nil, gate.player)
end

local function goDown()
    if gate.posting then return setOut() end
    if not Gate.canDescend(gate.player, gate.run) then
        say("Nobody is going down. Put somebody on a plate.")
        return
    end
    descend()
end

local function toCity()
    if gate.posting then
        gate.player.descentRun = nil -- the scratch run held only the picks
        return State.switch(require("states.quest_board"), { player = gate.player })
    end
    State.switch(require("states.hub"))
end

-- ---------------------------------------------------------------------------
-- The board
-- ---------------------------------------------------------------------------

local function postings()
    if not boardOn() then return {} end
    return RiftQuest.board(gate.player)
end

local function toggle(p)
    if p.taken then
        RiftQuest.untake(gate.player, p.id)
    else
        local ok, why = RiftQuest.take(gate.player, p.id)
        if not ok then
            say(why == "full" and ("A company carries at most " .. RiftQuest.MAX_TAKEN .. " quests.")
                or "That posting is gone.")
            return
        end
    end
    Player.save()
end

-- ---------------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------------

-- THE BENCH: who goes down, as a screen of its own over the Gate (Back top-left, the plates over the
-- roster under it). The picker owns no state, so closing it needs no commit: the plates ARE the run.
local Bench = {}
Bench.__index = Bench

function Bench.new(onClose)
    local self = setmetatable({}, Bench)
    self.onClose = onClose
    self.picker = Picker.new({ x = PAD + 72 + 20, y = 0, cols = 9, player = gate.player, run = gate.run })
    self.picker.y = math.floor((H - self.picker:height()) / 2)
    return self
end

function Bench:close()
    if self.picker.held then self.picker.held = nil return true end
    if self.onClose then self.onClose() end
    return true
end

function Bench:draw()
    Theme.drawMount(W, H)
    local mx, my = Scale.toGame(love.mouse.getPosition())
    gate.drawBack(InputMode.isMouse() and inside(BACK, mx, my), false)
    love.graphics.setFont(fonts.title)
    Theme.set(Theme.ink)
    love.graphics.print("Bench", BACK.x + BACK.w + 20, 26)
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.muted)
    local going = #Descent.party(gate.run, gate.player)
    love.graphics.print(("Who goes down: %d of %d. Drag a body onto a plate, or tap it."):format(going,
        Descent.PARTY_MAX), self.picker.x, self.picker.y - 40)
    self.picker:draw()
    self.picker:drawHover()
end

function Bench:mousemoved(x, y) self.picker:mousemoved(x, y) end
function Bench:mousepressed(x, y, b)
    if b == 1 and inside(BACK, x, y) then return self:close() end
    return self.picker:mousepressed(x, y, b)
end
function Bench:mousereleased(x, y, b) return self.picker:mousereleased(x, y, b) end
function Bench:keypressed(key)
    if key == "escape" or key == "backspace" then return self:close() end
    return self.picker:keypressed(key)
end
function Bench:gamepadpressed(j, button)
    if button == "b" or button == "back" then return self:close() end
    return self.picker:gamepadpressed(j, button)
end
function Bench:cursorKind(x, y)
    if inside(BACK, x, y) or self.picker:slotAt(x, y) or self.picker:rosterAt(x, y) then return "hand" end
    return "arrow"
end

local function openBench()
    gate.panel = Bench.new(function() gate.panel = nil end)
end

-- The tray sits on the screen's foot, Go down stands on it at the right, and the board takes what is left.
function gate:build()
    gate.tray = Tray.new({
        members = function() return Descent.party(gate.run, gate.player) end,
        tag = function(_, char)
            local n = Injury.count(gate.player, char.id)
            if n > 0 then return n == 1 and "Injured" or ("Injured x" .. n), Theme.accentWeapon end
            return nil
        end,
        onChip = function() openBench() end,
        right = "Bench",
        onRight = openBench,
    })
    gate.go = { kind = "go", x = W - PAD - GO_W, y = gate.tray.y - 16 - GO_H, w = GO_W, h = GO_H }
    gate.keeperRect = { x = PAD, y = 100, w = KEEPER_W, h = gate.tray.y - 16 - 100 }
    gate.gridTop = 176
    local bottom = gate.go.y - 20
    gate.tileH = math.floor((bottom - gate.gridTop - TILE_GAP) / 2)
end

local function tileRect(i)
    local tw = (BOARD_W - TILE_GAP) / 2
    local c, r = (i - 1) % 2, math.floor((i - 1) / 2)
    return { x = BOARD_X + c * (tw + TILE_GAP), y = gate.gridTop + r * (gate.tileH + TILE_GAP),
        w = tw, h = gate.tileH }
end

-- Every target in focus order: Back, the postings, Go down, Bench.
local function targets()
    local list = { { kind = "back", x = BACK.x, y = BACK.y, w = BACK.w, h = BACK.h } }
    for i, p in ipairs(postings()) do
        local r = tileRect(i)
        r.kind, r.posting = "post", p
        list[#list + 1] = r
    end
    list[#list + 1] = gate.go
    local rr = gate.tray and gate.tray:rightRect()
    if rr then list[#list + 1] = { kind = "bench", x = rr.x, y = rr.y, w = rr.w, h = rr.h } end
    return list
end

local function targetAt(x, y)
    for i, t in ipairs(targets()) do
        if inside(t, x, y) then return t, i end
    end
    return nil
end

local function press(t)
    if not t then return end
    if t.kind == "back" then return toCity() end
    if t.kind == "post" then return toggle(t.posting) end
    if t.kind == "go" then return goDown() end
    if t.kind == "bench" then return openBench() end
end

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------

function gate.enter(self, opts)
    opts = opts or {}
    loadFonts()
    gate.player = opts.player or Player.active
    gate.posting = opts.posting
    -- A fresh expedition starts at floor one; a resumed one (the parked rift) goes back to its floor.
    gate.fresh = not (opts.run or gate.player.descentRun)
    gate.run = opts.run or gate.player.descentRun or Descent.new(gate.player)
    gate.player.descentRun = gate.run
    gate.panel = nil
    gate.message, gate.messageTimer = nil, 0
    gate.hover = nil
    gate.cursor = nil
    require("models.sound").music("music.menu")
    require("ui.screen_fx").reset()
    gate:build()

    -- The tally's one window, parked with the tally (Descent.COUNT_PARKED). The mark is not spent on the
    -- way past, so a company that never saw it is still owed it if the tally comes back.
    if not Descent.COUNT_PARKED
        and Descent.everClimbedOut(gate.player) and not Descent.tallyTaught(gate.player) then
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
    if gate.panel and gate.panel.update then gate.panel:update(dt) end
    if gate.messageTimer and gate.messageTimer > 0 then
        gate.messageTimer = gate.messageTimer - dt
        if gate.messageTimer <= 0 then gate.message = nil end
    end
end

-- ---------------------------------------------------------------------------
-- Drawing
-- ---------------------------------------------------------------------------

local function focusRing(r)
    Theme.set(Theme.cursor)
    love.graphics.setLineWidth(3)
    love.graphics.rectangle("line", r.x - 5, r.y - 5, r.w + 10, r.h + 10, Theme.R, Theme.R)
    love.graphics.setLineWidth(1)
end

function gate.drawBack(hot, focused)
    local b = BACK
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
    Theme.set(hot and Theme.accentAmber or Theme.frame)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle("line", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
    -- A left chevron: Back is always top-left and always this mark.
    Theme.set(Theme.ink)
    love.graphics.setLineWidth(4)
    local cx, cy = b.x + b.w / 2, b.y + b.h / 2
    love.graphics.line(cx + 8, cy - 16, cx - 8, cy, cx + 8, cy + 16)
    love.graphics.setLineWidth(1)
    if focused then focusRing(b) end
end

local function drawPosting(t, hot, focused)
    local p, x, y, w, h = t.posting, t.x, t.y, t.w, t.h
    love.graphics.setColor(p.taken and TAKEN_FILL or Theme.panel2)
    love.graphics.rectangle("fill", x, y, w, h, Theme.R, Theme.R)
    Theme.set((p.taken or hot) and Theme.accentAmber or Theme.frame)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle("line", x, y, w, h, Theme.R, Theme.R)
    love.graphics.setLineWidth(1)

    -- The house's mark, then the generated title (the floor first: it is what a player scans for).
    local r, g, b = VendorIcons.color(p.house)
    VendorIcons.draw(p.house, x + 14, y + 12, 34, 34, r or 0.7, g or 0.7, b or 0.7, 1)
    love.graphics.setFont(fonts.tile)
    Theme.set(Theme.ink)
    love.graphics.print(Theme.ellipsize(p.title or "", fonts.tile, w - 58 - 60), x + 58, y + 14)

    -- The check: an empty box, filled gold once taken.
    local cx, cy = x + w - 48, y + 12
    if p.taken then
        Theme.set(Theme.accentAmber)
        love.graphics.rectangle("fill", cx, cy, 34, 34, Theme.R, Theme.R)
        love.graphics.setColor(0.10, 0.09, 0.06)
        love.graphics.setLineWidth(4)
        love.graphics.line(cx + 8, cy + 18, cx + 15, cy + 25, cx + 27, cy + 10)
        love.graphics.setLineWidth(1)
    else
        Theme.set(Theme.frame)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", cx, cy, 34, 34, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
    end

    -- The three rows, each a coloured word and what it means.
    local rows = {
        { "Burden", BURDEN, p.burden and p.burden.text or "" },
        { "Boon", BOON, p.boon and p.boon.text or "" },
        { "Pays", Theme.accentAmber, p.paysText or "" },
    }
    love.graphics.setFont(fonts.body)
    local step = math.max(26, math.floor((h - 60) / 3))
    for i, row in ipairs(rows) do
        local ry = y + 56 + (i - 1) * step
        love.graphics.setColor(row[2])
        love.graphics.print(row[1], x + 16, ry)
        Theme.set(Theme.ink)
        love.graphics.print(Theme.ellipsize(row[3], fonts.body, w - 112 - 14), x + 112, ry)
    end
    if focused then focusRing(t) end
end

local function drawGo(hot, focused)
    local b = gate.go
    local open = gate.posting or Gate.canDescend(gate.player, gate.run)
    Theme.set(open and Theme.accentAmber or Theme.panel2)
    love.graphics.rectangle("fill", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
    if hot and open then
        love.graphics.setColor(1, 1, 1, 0.12)
        love.graphics.rectangle("fill", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
    end
    Theme.set(open and Theme.accentAmber or Theme.frame)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle("line", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
    love.graphics.setLineWidth(1)
    love.graphics.setFont(fonts.button)
    if open then love.graphics.setColor(0.10, 0.09, 0.06) else Theme.set(Theme.muted) end
    local label = gate.posting and "Set out"
        or (require("models.delve").ON and "Go down"
            or ("Down to floor " .. (gate.fresh and 1 or Descent.depth(gate.run))))
    love.graphics.printf(label, b.x, b.y + b.h / 2 - fonts.button:getHeight() / 2, b.w, "center")
    if focused then focusRing(b) end
end

function gate.draw()
    local p = gate.player or {}
    Theme.drawMount(W, H)
    local mx, my = Scale.toGame(love.mouse.getPosition())
    local mouse = InputMode.isMouse() and not gate.panel
    local list = targets()
    local goIndex = #list
    for i, t in ipairs(list) do if t.kind == "go" then goIndex = i end end
    local cursor = gate.cursor or goIndex
    local function state(t, i)
        return mouse and inside(t, mx, my), (not InputMode.isMouse()) and cursor == i
    end

    -- The top bar: Back, the screen's name, the record and the purse.
    gate.drawBack(state(list[1], 1))
    love.graphics.setFont(fonts.title)
    Theme.set(Theme.ink)
    love.graphics.print(gate.posting and (gate.posting.name or "The Quest") or "The Gate", BACK.x + BACK.w + 20, 26)
    love.graphics.setFont(fonts.head)
    Theme.set(Theme.accentAmber)
    local gold = (p.gold or 0) .. " gold"
    love.graphics.print(gold, W - PAD - fonts.head:getWidth(gold), 32)
    if boardOn() then
        local Delve = require("models.delve")
        local rec = ("Stairs beaten: %d of %d"):format(math.min(p.deepestStair or 0, Delve.FLOORS), Delve.FLOORS)
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.muted)
        love.graphics.print(rec, W - PAD - fonts.head:getWidth(gold) - 40 - fonts.body:getWidth(rec), 36)
    end

    -- The receptionist, full height.
    local k = gate.keeperRect
    Keeper.draw("guild", k.x, k.y, k.w, k.h, { line = false })

    -- The quest board.
    local posts = postings()
    if boardOn() then
        love.graphics.setFont(fonts.head)
        Theme.set(Theme.ink)
        love.graphics.print("Quest board", BOARD_X, 100)
        local count = ("%d of %d taken"):format(#RiftQuest.taken(gate.player), RiftQuest.MAX_TAKEN)
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.muted)
        love.graphics.print(count, BOARD_X + BOARD_W - fonts.body:getWidth(count), 106)
        love.graphics.print("A quest counts when you climb out alive at a stair.", BOARD_X, 138)
        if #posts == 0 then
            love.graphics.printf("No house has posted work yet.", BOARD_X, gate.gridTop + 40, BOARD_W, "center")
        end
    end
    for i, t in ipairs(list) do
        if t.kind == "post" then drawPosting(t, state(t, i)) end
    end

    -- The company along the foot, and Go down standing on it.
    gate.tray:draw()
    if list[#list].kind == "bench" then
        local _, f = state(list[#list], #list)
        if f then focusRing(list[#list]) end
    end
    -- No summary beside Go down: the tray shows who is going, and the board's head counts the quests.
    local g = gate.go
    drawGo(state(g, goIndex))

    if gate.message then
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.accentAmber)
        love.graphics.printf(gate.message, BOARD_X, g.y - 18 - fonts.body:getHeight(), BOARD_W, "right")
    end

    -- THE FIRST VISIT'S ONE INSTRUCTION, pinned to Go down and spent by the deed (descend).
    if not gate.panel and not Descent.gateCoached(gate.player) then
        local text, key = Locale.coach(CITY, "gate_stair")
        CoachBubble.draw(text, { x = g.x, y = g.y, w = g.w, h = g.h }, { prefer = "left", key = key })
    end

    love.graphics.setColor(1, 1, 1)
    if gate.panel then gate.panel:draw() end
    SeedReadout.draw(gate.player, gate.run)
end

-- ---------------------------------------------------------------------------
-- Input
-- ---------------------------------------------------------------------------

local function route(name, ...)
    local target = gate.panel
    if target and target[name] then return target[name](target, ...) end
end

function gate.mousemoved(x, y, dx, dy)
    if gate.panel then return route("mousemoved", x, y, dx, dy) end
    gate.tray:mousemoved(x, y)
end

function gate.mousepressed(x, y, b)
    if gate.panel then return route("mousepressed", x, y, b) end
    if b == 1 then
        local t = targetAt(x, y)
        if t then return press(t) end
    end
    if gate.tray:mousepressed(x, y, b) then return true end
end

function gate.mousereleased(x, y, b)
    if gate.panel then return route("mousereleased", x, y, b) end
end

function gate.wheelmoved(dx, dy) return route("wheelmoved", dx, dy) end

function gate:cursorKind(x, y)
    if gate.panel then return gate.panel.cursorKind and gate.panel:cursorKind(x, y) or "arrow" end
    return (targetAt(x, y) or gate.tray:isHot(x, y)) and "hand" or "arrow"
end

local function moveCursor(d)
    local list = targets()
    local n = #list
    if not gate.cursor then
        for i, t in ipairs(list) do if t.kind == "go" then gate.cursor = i end end
    end
    gate.cursor = (((gate.cursor or n) - 1 + d) % n) + 1
end

function gate.textinput(t)
    if gate.panel and gate.panel.textinput then gate.panel:textinput(t) end
end

local function leave()
    return toCity()
end

local function pressCursor()
    local list = targets()
    local i = gate.cursor
    if not i then for j, t in ipairs(list) do if t.kind == "go" then i = j end end end
    press(list[i or #list])
end

function gate.keypressed(key)
    if gate.panel then return route("keypressed", key) end
    if key == "escape" then return leave() end
    if key == "tab" then return openBench() end
    if key == "left" or key == "up" or key == "a" or key == "w" then moveCursor(-1)
    elseif key == "right" or key == "down" or key == "d" or key == "s" then moveCursor(1)
    elseif key == "return" or key == "space" or key == "kpenter" then
        pressCursor()
    end
end

function gate.gamepadpressed(joystick, button)
    if gate.panel then return route("gamepadpressed", joystick, button) end
    if button == "x" then return openBench() end
    if button == "b" then return leave() end
    if button == "dpleft" or button == "dpup" then moveCursor(-1)
    elseif button == "dpright" or button == "dpdown" then moveCursor(1)
    elseif button == "a" then
        pressCursor()
    end
end

return gate
