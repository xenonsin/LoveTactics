-- THE CAMPFIRE RUN's screen (models/rogue_run.lua holds the rules). Two phases on one state:
--
--   camp   the roster sits in a ring around a fire. Drag four of them down into the party slots (or
--          click one to seat / unseat it), then press GO. A run left part-way can be resumed from here.
--          The unit card on hover is the TFT read: who this is, what they carry, what their numbers are.
--   rooms  the run itself: a node track for the floor, the company (four fielded, two on the bench --
--          drag or pick two seats to swap them), the gold and relics carried, and the doors to pick
--          between. Each door says what stands behind it and what it pays before the player commits.
--
-- AN OFFER IS A MODAL OVER THE DOORS. What a won room pays -- a pick of finds, a relic, a boon, a
-- stranger, a merchant's shelf, a discipline unlocked -- waits on run.pending, and the doors do not open
-- until it is answered. A find asks a second question (who carries it) and, when that body's grid is
-- full, a third (over which cell).
--
-- A fight is states/battle.lua, untouched: this state hands it opts and takes the result back through
-- onWin / onLoss, then switches back here with `resume` so the run carries on.
--
-- THE RUN IS SAVED after every change (its own file, not the campaign's), and the disciplines it has
-- unlocked in another; leaving mid-run keeps the save, and the camp offers to resume it.
--
-- Mouse, keyboard and gamepad all drive it (the project standard): arrows / d-pad move a focus ring over
-- the same targets the pointer hits, confirm acts on the focused one, back leaves.

local State = require("states")
local Scale = require("scale")
local Theme = require("ui.theme")
local InputMode = require("input_mode")
local Character = require("models.character")
local Sprite = require("models.sprite")
local Item = require("models.item")
local Relic = require("models.relic")
local RogueRun = require("models.rogue_run")
local RelicCard = require("ui.relic_card")

local rogue = {}

local W, H = Scale.WIDTH, Scale.HEIGHT

-- Layout -----------------------------------------------------------------------------------------------

local FIRE_X, FIRE_Y = W / 2, 300
local RING_RX, RING_RY = 480, 160
local TOKEN = 74
local SLOT = 92
local SLOT_GAP = 18
local SLOT_Y = 560
local GO_W, GO_H = 150, 64
local DOOR_W, DOOR_H, DOOR_GAP = 380, 390, 60
local DOOR_Y = 182
local ARCH = 64 -- how far the door's arched head rises above its straight sides
local SEAT = 64 -- a company token in the rooms strip
local STRIP_Y = H - 118
local MODAL = { x = 150, y = 120, w = W - 300, h = 500 }
-- A find's offer reads left to right: the cards and the carrier question on the left, the hovered (or
-- picked) piece's full card in a fixed column on the right, so the detail never lands on a neighbour.
local LEFT_X, LEFT_W = MODAL.x + 40, 660
local DETAIL_X = MODAL.x + MODAL.w - 290

local RUN_FILE = "rogue_run.lua"
local UNLOCK_FILE = "rogue_unlocks.lua"

local fonts
local function loadFonts()
    if fonts then return end
    fonts = {
        title = Theme.display(34),
        head = Theme.display(22),
        card = Theme.display(17),
        body = Theme.body(15),
        small = Theme.body(13),
        cap = Theme.display(28),
    }
end

-- Colours for the door kinds.
local KIND_COLOR = {
    combat = { 0.62, 0.58, 0.50 },
    elite = { 0.86, 0.55, 0.30 },
    boss = { 0.88, 0.32, 0.30 },
    rest = { 0.45, 0.70, 0.45 },
    merchant = { 0.83, 0.73, 0.45 },
    altar = { 0.70, 0.36, 0.55 },
    treasure = { 0.83, 0.73, 0.45 },
    recruit = { 0.44, 0.62, 0.84 },
}
local KIND_LABEL = {
    combat = "Fight", elite = "Elite", boss = "Boss", rest = "Rest",
    merchant = "Shop", altar = "Altar", treasure = "Treasure", recruit = "Recruit",
}
local GOLD = { 0.90, 0.78, 0.40 }
local HP_COLOR = { 0.80, 0.30, 0.28 }
local LOST = { 0.70, 0.32, 0.30 }

-- Persistence -------------------------------------------------------------------------------------------

local function readFile(name)
    if not (love.filesystem and love.filesystem.getInfo(name)) then return nil end
    local source = love.filesystem.read(name)
    local chunk = source and (loadstring or load)(source, name)
    if not chunk then return nil end
    if setfenv then setfenv(chunk, {}) end
    local ok, data = pcall(chunk)
    return ok and type(data) == "table" and data or nil
end

local function writeFile(name, data)
    if not love.filesystem then return end
    local Save = require("models.save")
    love.filesystem.write(name, "return " .. Save.encodeFile(data) .. "\n")
end

local function loadUnlocks() return readFile(UNLOCK_FILE) or {} end
local function saveUnlocks() writeFile(UNLOCK_FILE, rogue.unlocked or {}) end

local function saveRun()
    local run = rogue.run
    if not run then return end
    if run.outcome then
        if love.filesystem and love.filesystem.getInfo(RUN_FILE) then love.filesystem.remove(RUN_FILE) end
        return
    end
    writeFile(RUN_FILE, RogueRun.snapshot(run))
end

local function savedRun()
    local snap = readFile(RUN_FILE)
    return snap and RogueRun.restore(snap)
end

-- State -----------------------------------------------------------------------------------------------

rogue.phase = "camp"
rogue.fire = {}        -- every body at the campfire, in ring order
rogue.slots = {}       -- party slots 1..PARTY_MAX -> body (or nil)
rogue.run = nil
rogue.drag = nil       -- { char, from, index, seat?, x, y, ox, oy, moved, px, py }
rogue.focus = 1        -- keyboard / pad focus over rogue.targets()
rogue.time = 0
rogue.notice = nil     -- a line shown over the doors after a fight ("Room cleared")
rogue.sel = nil        -- rooms: a company seat picked for a swap { where, index }
rogue.pickItem = nil   -- offer: the card (items) or stock row (merchant) waiting for a carrier
rogue.pickBody = nil   -- offer: the carrier whose full grid is being asked for a cell
rogue.resumable = false

local itemCache = {}
local function itemOf(id)
    if not itemCache[id] then itemCache[id] = Item.instantiate(id) end
    return itemCache[id]
end

local function seated(char)
    for i = 1, RogueRun.PARTY_MAX do
        if rogue.slots[i] == char then return i end
    end
    return nil
end

local function seatedCount()
    local n = 0
    for i = 1, RogueRun.PARTY_MAX do if rogue.slots[i] then n = n + 1 end end
    return n
end

local function clearPick()
    rogue.pickItem, rogue.pickBody = nil, nil
end

local function newCamp()
    rogue.phase = "camp"
    rogue.unlocked = loadUnlocks()
    rogue.fire = RogueRun.campfire(rogue.unlocked)
    rogue.slots = {}
    rogue.run = nil
    rogue.drag = nil
    rogue.focus = 1
    rogue.notice = nil
    rogue.sel = nil
    clearPick()
    rogue.resumable = love.filesystem and love.filesystem.getInfo(RUN_FILE) ~= nil
end

function rogue.enter(self, args)
    loadFonts()
    args = args or {}
    if args.resume and rogue.run then
        rogue.phase = "rooms"
        rogue.focus = 1
        clearPick()
        saveRun()
    else
        newCamp()
    end
end

-- Geometry --------------------------------------------------------------------------------------------

-- The ring position of fire seat `i` of `n`: spaced evenly by DISTANCE along an ellipse, starting at
-- the top. Even angles bunch a wide ellipse's seats up at its two ends, where the curve turns sharpest.
local RING_SAMPLES = 720
local ringTable -- cumulative arc length at each sample
local function ringPos(i, n)
    if not ringTable then
        ringTable = { 0 }
        local px, py = 0, -RING_RY
        for k = 1, RING_SAMPLES do
            local a = -math.pi / 2 + k / RING_SAMPLES * math.pi * 2
            local x, y = math.cos(a) * RING_RX, math.sin(a) * RING_RY
            ringTable[k + 1] = ringTable[k] + math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
            px, py = x, y
        end
    end
    local want = (i - 1) / n * ringTable[#ringTable]
    local k = 1
    while k < RING_SAMPLES and ringTable[k + 1] < want do k = k + 1 end
    local a = -math.pi / 2 + (k - 1) / RING_SAMPLES * math.pi * 2
    return FIRE_X + math.cos(a) * RING_RX, FIRE_Y + math.sin(a) * RING_RY
end

local function tokenRect(i)
    local cx, cy = ringPos(i, #rogue.fire)
    return { x = cx - TOKEN / 2, y = cy - TOKEN / 2, w = TOKEN, h = TOKEN }
end

local function slotRect(i)
    local total = RogueRun.PARTY_MAX * SLOT + (RogueRun.PARTY_MAX - 1) * SLOT_GAP
    local x0 = W / 2 - total / 2 - GO_W / 2 - SLOT_GAP
    return { x = x0 + (i - 1) * (SLOT + SLOT_GAP), y = SLOT_Y, w = SLOT, h = SLOT }
end

local function goRect()
    local last = slotRect(RogueRun.PARTY_MAX)
    return { x = last.x + SLOT + SLOT_GAP * 2, y = SLOT_Y + (SLOT - GO_H) / 2, w = GO_W, h = GO_H }
end

local function resumeRect() return { x = W - 24 - 190, y = 24, w = 190, h = 40 } end
local function backRect() return { x = 24, y = 24, w = 120, h = 40 } end

local function doorRect(i, n)
    local total = n * DOOR_W + (n - 1) * DOOR_GAP
    return { x = W / 2 - total / 2 + (i - 1) * (DOOR_W + DOOR_GAP), y = DOOR_Y, w = DOOR_W, h = DOOR_H }
end

-- A company seat in the rooms strip: four fielded, a gap, then the bench.
local function seatRect(where, i)
    local x = 36 + (i - 1) * (SEAT + 26)
    if where == "bench" then x = 36 + RogueRun.PARTY_MAX * (SEAT + 26) + 30 + (i - 1) * (SEAT + 26) end
    return { x = x, y = STRIP_Y, w = SEAT, h = SEAT }
end

-- The offer modal's pieces.
local function cardRect(i, n, w, h, left)
    w, h = w or 250, h or 190
    local gap = 26
    local total = n * w + (n - 1) * gap
    local x0 = left and LEFT_X or (W / 2 - total / 2)
    return { x = x0 + (i - 1) * (w + gap), y = MODAL.y + 70, w = w, h = h }
end

local function giveRect(i, n)
    local size, gap = 64, 34
    return { x = LEFT_X + 10 + (i - 1) * (size + gap), y = MODAL.y + 312, w = size, h = size }
end

local function cellRect(i)
    local size, gap = 58, 8
    return { x = LEFT_X + (i - 1) * (size + gap), y = MODAL.y + 318, w = size, h = size }
end

local function modalButton(i, n)
    local w, gap = 170, 20
    local total = n * w + (n - 1) * gap
    return { x = MODAL.x + MODAL.w - 30 - total + (i - 1) * (w + gap), y = MODAL.y + MODAL.h - 62, w = w, h = 42 }
end

local function merchantRow(i)
    return { x = MODAL.x + 40, y = MODAL.y + 64 + (i - 1) * 46, w = 560, h = 40 }
end

local function inside(r, x, y)
    return r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h
end

-- Targets ----------------------------------------------------------------------------------------------

-- The offer's targets: its cards (or shelf rows), the carrier row a find asks for, the grid a full
-- carrier asks for, and its buttons.
local function offerTargets(run, offer, list)
    local o = offer
    if o.type == "merchant" then
        for i, row in ipairs(o.stock) do
            list[#list + 1] = { kind = "buy", index = i, row = row, rect = merchantRow(i) }
        end
    elseif o.type == "unlock" then
        -- a notice: the button alone
    else
        local n = #(o.ids or {})
        local finds = o.type == "items"
        local w = finds and 190 or ((o.type == "recruit") and 230 or 250)
        for i, id in ipairs(o.ids or {}) do
            list[#list + 1] = { kind = "card", index = i, id = id, rect = cardRect(i, n, w, nil, finds) }
        end
    end
    -- Who carries the find, once one is picked; then which cell, when that body is full.
    local carrying = rogue.pickItem and (o.type == "items" or o.type == "merchant")
    if carrying and rogue.pickBody then
        for c = 1, Character.MAX_INVENTORY do
            list[#list + 1] = { kind = "cell", index = c, char = rogue.pickBody, rect = cellRect(c) }
        end
    elseif carrying then
        local company = RogueRun.company(run)
        for i, char in ipairs(company) do
            list[#list + 1] = { kind = "give", index = i, char = char, rect = giveRect(i, #company) }
        end
    end
    local buttons = {}
    if o.type == "merchant" then buttons[#buttons + 1] = { "leave", "Leave" }
    elseif o.type == "unlock" then buttons[#buttons + 1] = { "ok", "Onward" }
    elseif o.type ~= "boon" then buttons[#buttons + 1] = { "skip", "Skip" } end
    if carrying then table.insert(buttons, 1, { "back", "Back" }) end
    for i, b in ipairs(buttons) do
        list[#list + 1] = { kind = b[1], label = b[2], rect = modalButton(i, #buttons), modal = true }
    end
end

-- The focusable targets of the current phase, in reading order. One list for pointer hit-testing and
-- the keyboard ring alike, so the two can never disagree about what is on screen.
function rogue.targets()
    local list = {}
    local run = rogue.run
    if run and run.outcome then
        list[1] = { kind = "again", rect = { x = W / 2 - 110, y = 470, w = 220, h = 54 } }
        return list
    end
    if rogue.phase == "camp" then
        for i, char in ipairs(rogue.fire) do
            if not seated(char) then
                list[#list + 1] = { kind = "fire", index = i, char = char, rect = tokenRect(i), row = 1 }
            end
        end
        for i = 1, RogueRun.PARTY_MAX do
            list[#list + 1] = { kind = "slot", index = i, char = rogue.slots[i], rect = slotRect(i), row = 2 }
        end
        list[#list + 1] = { kind = "go", rect = goRect(), row = 2 }
        if rogue.resumable then list[#list + 1] = { kind = "resume", rect = resumeRect(), row = 0 } end
    else
        local offer = RogueRun.offer(run)
        if offer then
            offerTargets(run, offer, list)
            return list
        end
        local choices = run.choices or {}
        for i, c in ipairs(choices) do
            list[#list + 1] = { kind = "door", index = i, choice = c, rect = doorRect(i, #choices) }
        end
        for _, where in ipairs({ "party", "bench" }) do
            local cap = where == "party" and RogueRun.PARTY_MAX or RogueRun.BENCH_MAX
            for i = 1, cap do
                list[#list + 1] = { kind = "seat", where = where, index = i, char = run[where][i],
                    rect = seatRect(where, i) }
            end
        end
    end
    list[#list + 1] = { kind = "back", rect = backRect(), row = 0 }
    return list
end

local function targetAt(x, y)
    for _, t in ipairs(rogue.targets()) do
        if inside(t.rect, x, y) then return t end
    end
    return nil
end

-- Actions ---------------------------------------------------------------------------------------------

local function seat(char, slot)
    local from = seated(char)
    if slot then
        local other = rogue.slots[slot]
        if from then rogue.slots[from] = other else rogue.slots[slot] = nil end
        rogue.slots[slot] = char
        return
    end
    if from then return end
    for i = 1, RogueRun.PARTY_MAX do
        if not rogue.slots[i] then rogue.slots[i] = char return end
    end
end

local function unseat(char)
    local i = seated(char)
    if i then rogue.slots[i] = nil end
end

local function canGo() return seatedCount() == RogueRun.PARTY_MAX end

local function attach(run)
    run.unlocked = rogue.unlocked
    return run
end

local function go()
    if not canGo() then
        rogue.notice = "Seat four at the fire's edge to set out."
        return
    end
    local party = {}
    for i = 1, RogueRun.PARTY_MAX do party[i] = rogue.slots[i] end
    rogue.run = attach(RogueRun.new(party, os.time()))
    rogue.phase = "rooms"
    rogue.focus = 1
    rogue.notice = nil
    saveRun()
end

local function resume()
    local run = savedRun()
    if not run then
        rogue.resumable = false
        rogue.notice = "That run could not be read."
        return
    end
    rogue.run = attach(run)
    rogue.phase = "rooms"
    rogue.focus = 1
    rogue.notice = "The run resumes."
end

local function leave()
    if rogue.phase == "rooms" and RogueRun.offer(rogue.run or {}) and (rogue.pickItem or rogue.pickBody) then
        -- Back out of the carrier question before anything else.
        if rogue.pickBody then rogue.pickBody = nil else rogue.pickItem = nil end
        return
    end
    if rogue.phase == "rooms" and not (rogue.run and rogue.run.outcome) then
        -- The run stays saved; the fire offers to resume it.
        newCamp()
        return
    end
    State.switch(require("states.menu"))
end

local function startFight(choice)
    local run = rogue.run
    local opts = RogueRun.battleOpts(run, choice, {
        onWin = function(spoils)
            local before = run.party[1] and run.party[1].level or 1
            local fallen = require("states.battle").fallen
            local lostBefore = #run.lost
            RogueRun.win(run, choice, spoils, fallen, rogue.unlocked)
            saveUnlocks()
            local after = run.party[1] and run.party[1].level or before
            local parts = { choice.boss and (choice.name .. " has fallen.") or "Room cleared." }
            local gold = math.floor((spoils and spoils.gold) or 0)
            if gold > 0 then parts[#parts + 1] = "+" .. gold .. " gold." end
            for i = lostBefore + 1, #run.lost do
                parts[#parts + 1] = (run.lost[i].name or run.lost[i].id) .. " is lost."
            end
            if after > before then parts[#parts + 1] = "The company grows to level " .. after .. "." end
            rogue.notice = table.concat(parts, "  ")
            State.switch(rogue, { resume = true })
        end,
        onLoss = function()
            RogueRun.lose(run)
            State.switch(rogue, { resume = true })
        end,
    })
    State.switch(require("states.battle"), opts)
end

-- A find was handed to `char` (over `cell`, when its grid is full): answer the offer or close the sale.
local function deliver(char, cell)
    local run = rogue.run
    local offer = RogueRun.offer(run)
    local ok
    if offer.type == "merchant" then
        ok = RogueRun.buy(run, rogue.pickItem, char, cell)
    else
        ok = RogueRun.answer(run, offer.ids[rogue.pickItem], char, cell)
    end
    if ok then
        clearPick()
        rogue.focus = 1
    else
        rogue.notice = (char.name or "That body") .. " cannot carry that."
    end
end

local function activateOffer(t)
    local run = rogue.run
    local offer = RogueRun.offer(run)
    if t.kind == "card" then
        if offer.type == "items" then
            rogue.pickItem, rogue.pickBody = t.index, nil
        else
            RogueRun.answer(run, t.id)
            rogue.focus = 1
        end
    elseif t.kind == "buy" then
        if t.row.sold then return end
        if run.gold < t.row.price then rogue.notice = "Not enough gold." return end
        if t.row.relic then RogueRun.buy(run, t.index)
        else rogue.pickItem, rogue.pickBody = t.index, nil end
    elseif t.kind == "give" then
        local char = t.char
        if RogueRun.freeCells(char) > 0 then deliver(char) else rogue.pickBody = char end
    elseif t.kind == "cell" then
        deliver(t.char, t.index)
    elseif t.kind == "back" then
        leave()
    elseif t.kind == "skip" or t.kind == "leave" or t.kind == "ok" then
        clearPick()
        RogueRun.leaveStop(run)
        rogue.focus = 1
    end
    saveUnlocks()
    saveRun()
end

local function activate(t)
    if not t then return end
    if rogue.phase == "rooms" and rogue.run and RogueRun.offer(rogue.run) and not rogue.run.outcome then
        return activateOffer(t)
    end
    if t.kind == "back" then leave()
    elseif t.kind == "go" then go()
    elseif t.kind == "resume" then resume()
    elseif t.kind == "fire" then seat(t.char)
    elseif t.kind == "slot" then if t.char then unseat(t.char) end
    elseif t.kind == "seat" then
        if rogue.sel then
            if not (rogue.sel.where == t.where and rogue.sel.index == t.index) then
                RogueRun.swap(rogue.run, rogue.sel, { where = t.where, index = t.index })
                saveRun()
            end
            rogue.sel = nil
        elseif t.char then
            rogue.sel = { where = t.where, index = t.index }
        end
    elseif t.kind == "door" and t.choice.stop then
        RogueRun.enterStop(rogue.run, t.choice)
        rogue.notice = t.choice.rest and "The company rests." or nil
        rogue.focus = 1
        saveRun()
    elseif t.kind == "door" then startFight(t.choice)
    elseif t.kind == "again" then newCamp()
    end
end

-- Update ----------------------------------------------------------------------------------------------

function rogue.update(dt)
    rogue.time = rogue.time + dt
end

-- Drawing ---------------------------------------------------------------------------------------------

local function plate(r, fill, line, lw)
    Theme.set(fill or Theme.panel)
    love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
    love.graphics.setLineWidth(lw or 1)
    Theme.set(line or Theme.frame)
    love.graphics.rectangle("line", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
    love.graphics.setLineWidth(1)
end

local function drawSprite(id, name, x, y, size)
    local def = Character.defs[id]
    local img = def and Sprite.load(def.sprite)
    if type(img) == "userdata" then
        love.graphics.setColor(1, 1, 1)
        local iw, ih = img:getDimensions()
        local s = math.min(size / iw, size / ih)
        love.graphics.draw(img, x + size / 2, y + size / 2, 0, s, s, iw / 2, ih / 2)
    else
        Theme.set(Theme.slot)
        love.graphics.rectangle("fill", x, y, size, size, 4, 4)
        love.graphics.setFont(fonts.cap)
        Theme.set(Theme.accentAmber)
        love.graphics.printf((name or "?"):sub(1, 1):upper(), x, y + size / 2 - fonts.cap:getHeight() / 2, size, "center")
    end
end

local function drawItemIcon(item, x, y, size)
    local sprite = item and item.sprite
    if type(sprite) == "userdata" then
        love.graphics.setColor(1, 1, 1)
        local iw, ih = sprite:getDimensions()
        local s = math.min(size / iw, size / ih)
        love.graphics.draw(sprite, x + size / 2, y + size / 2, 0, s, s, iw / 2, ih / 2)
    else
        Theme.set(Theme.slot)
        love.graphics.rectangle("fill", x, y, size, size, 4, 4)
        love.graphics.setFont(fonts.head)
        Theme.set(Theme.muted)
        love.graphics.printf(((item and item.name) or "?"):sub(1, 1), x, y + size / 2 - 12, size, "center")
    end
end

local function className(char)
    local c = char.class or "adventurer"
    return (c:gsub("_", " "):gsub("^%l", string.upper))
end

-- A body as a token: sprite, name under it, level badge in the corner.
local function drawToken(char, r, opts)
    opts = opts or {}
    Theme.set(Theme.panel2, opts.alpha)
    love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 6, 6)
    drawSprite(char.id, char.name, r.x + 6, r.y + 4, r.w - 12)
    love.graphics.setFont(fonts.small)
    Theme.set(Theme.ink)
    love.graphics.printf(Theme.ellipsize(char.name or char.id, fonts.small, r.w + 24), r.x - 12, r.y + r.h + 3, r.w + 24, "center")
    if opts.level then
        local b = { x = r.x + r.w - 30, y = r.y - 9, w = 42, h = 20 }
        plate(b, Theme.slot, Theme.accentAmber)
        love.graphics.setFont(fonts.small)
        Theme.set(Theme.accentAmber)
        love.graphics.printf("Lv" .. (char.level or 1), b.x, b.y + 2, b.w, "center")
    end
    love.graphics.setLineWidth(opts.focused and 2 or 1)
    Theme.set(opts.focused and Theme.cursor or ((opts.hot or opts.picked) and Theme.accentAmber or Theme.frame))
    love.graphics.rectangle("line", r.x, r.y, r.w, r.h, 6, 6)
    if opts.picked then
        love.graphics.setLineWidth(3)
        love.graphics.rectangle("line", r.x - 4, r.y - 4, r.w + 8, r.h + 8, 8, 8)
    end
    love.graphics.setLineWidth(1)
end

local function drawHpBar(char, x, y, w)
    local hp = char.stats and char.stats.health
    if type(hp) ~= "table" or (hp.max or 0) <= 0 then return end
    local bar = { x = x, y = y, w = w, h = 14 }
    Theme.set(Theme.barTrack)
    love.graphics.rectangle("fill", bar.x, bar.y, bar.w, bar.h, 2, 2)
    love.graphics.setColor(HP_COLOR)
    love.graphics.rectangle("fill", bar.x, bar.y, bar.w * math.max(0, hp.current) / hp.max, bar.h, 2, 2)
    Theme.set(Theme.frame)
    love.graphics.rectangle("line", bar.x, bar.y, bar.w, bar.h, 2, 2)
    love.graphics.setFont(fonts.small)
    Theme.set(Theme.ink)
    love.graphics.printf(math.floor(hp.current) .. " / " .. math.floor(hp.max), bar.x, bar.y - 1, bar.w, "center")
end

local STAT_ROWS = {
    { "health", "HP", true }, { "mana", "MP", true }, { "stamina", "SP", true },
    { "damage", "Attack" }, { "magicDamage", "Magic" }, { "defense", "Defense" },
    { "magicDefense", "M.Def" }, { "movement", "Move" }, { "speed", "Speed" },
}

-- The unit card: name, class and level, the stat block, and what the body carries.
local function drawUnitCard(char, ax, ay)
    local rows = {}
    for _, s in ipairs(STAT_ROWS) do
        local v = char.stats and char.stats[s[1]]
        if s[3] and type(v) == "table" then v = v.max end
        if type(v) == "number" and v ~= 0 then rows[#rows + 1] = { s[2], tostring(math.floor(v + 0.5)) } end
    end
    local kit = {}
    for _, item in ipairs(Character.eachItem(char)) do
        kit[#kit + 1] = item.name or item.id
    end
    local pad, w = 12, 250
    local lh = fonts.body:getHeight()
    local h = pad + fonts.card:getHeight() + lh + 8 + math.ceil(#rows / 2) * lh
        + (#kit > 0 and (10 + lh + #kit * fonts.small:getHeight()) or 0) + pad
    local x = ax + 16
    if x + w > W - 8 then x = ax - w - 16 end
    local y = math.max(8, math.min(ay - h / 2, H - h - 8))
    plate({ x = x, y = y, w = w, h = h }, Theme.panel, Theme.frame)

    local ty = y + pad
    love.graphics.setFont(fonts.card)
    Theme.set(Theme.accentAmber)
    love.graphics.print(char.name or char.id, x + pad, ty)
    ty = ty + fonts.card:getHeight()
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.muted)
    love.graphics.print(className(char) .. "   Level " .. (char.level or 1), x + pad, ty)
    ty = ty + lh + 8
    local colW = (w - pad * 2) / 2
    for i, r in ipairs(rows) do
        local cx = x + pad + ((i - 1) % 2) * colW
        local cy = ty + math.floor((i - 1) / 2) * lh
        Theme.set(Theme.muted)
        love.graphics.print(r[1], cx, cy)
        Theme.set(Theme.ink)
        love.graphics.printf(r[2], cx, cy, colW - 12, "right")
    end
    ty = ty + math.ceil(#rows / 2) * lh
    if #kit > 0 then
        ty = ty + 10
        Theme.set(Theme.accentAmber)
        love.graphics.print("Carries", x + pad, ty)
        ty = ty + lh
        love.graphics.setFont(fonts.small)
        Theme.set(Theme.ink)
        for _, name in ipairs(kit) do
            love.graphics.print(Theme.ellipsize(name, fonts.small, w - pad * 2), x + pad, ty)
            ty = ty + fonts.small:getHeight()
        end
    end
end

local function drawFire()
    local t = rogue.time
    for i = 6, 1, -1 do
        love.graphics.setColor(0.95, 0.55, 0.20, 0.035 * (7 - i) / 2)
        love.graphics.ellipse("fill", FIRE_X, FIRE_Y + 30, 90 + i * 45, 34 + i * 18)
    end
    love.graphics.setColor(0.30, 0.19, 0.12)
    love.graphics.push()
    love.graphics.translate(FIRE_X, FIRE_Y + 34)
    love.graphics.rotate(0.35)
    love.graphics.rectangle("fill", -50, -8, 100, 16, 6, 6)
    love.graphics.rotate(-0.7)
    love.graphics.rectangle("fill", -50, -8, 100, 16, 6, 6)
    love.graphics.pop()
    local tongues = {
        { -16, 0.95, 0.45, 0.15, 34, 70, 1.7 },
        { 14, 0.98, 0.55, 0.18, 30, 62, 2.3 },
        { 0, 1.00, 0.78, 0.30, 24, 50, 3.1 },
    }
    for _, f in ipairs(tongues) do
        local flick = math.sin(t * f[7] * 2.1) * 0.12 + math.sin(t * f[7] * 5.3) * 0.06
        local hgt = f[6] * (1 + flick)
        love.graphics.setColor(f[2], f[3], f[4], 0.9)
        love.graphics.polygon("fill",
            FIRE_X + f[1] - f[5] / 2, FIRE_Y + 30,
            FIRE_X + f[1] + f[5] / 2, FIRE_Y + 30,
            FIRE_X + f[1] + math.sin(t * f[7]) * 6, FIRE_Y + 30 - hgt)
    end
    for i = 1, 8 do
        local p = (t * 0.6 + i * 0.137) % 1
        local sx = FIRE_X + math.sin(i * 12.9 + t * 1.3) * 22 * p
        love.graphics.setColor(1, 0.7, 0.3, (1 - p) * 0.9)
        love.graphics.circle("fill", sx, FIRE_Y + 20 - p * 130, 2)
    end
end

local function focusedTarget()
    if InputMode.isMouse() then return nil end
    local list = rogue.targets()
    return list[math.max(1, math.min(rogue.focus, #list))]
end

local function hoveredTarget()
    if not InputMode.isMouse() then return focusedTarget() end
    local mx, my = Scale.toGame(love.mouse.getPosition())
    return targetAt(mx, my), mx, my
end

local function same(a, b)
    return a and b and a.kind == b.kind and a.index == b.index and a.where == b.where
end

local function drawButton(r, label, opts)
    opts = opts or {}
    local fill = opts.primary and (opts.enabled and { 0.30, 0.44, 0.28 } or Theme.slot) or Theme.panel2
    plate(r, fill, opts.focused and Theme.cursor or (opts.hot and Theme.accentAmber or Theme.frame), opts.focused and 2 or 1)
    love.graphics.setFont(opts.font or fonts.body)
    Theme.set(opts.enabled == false and Theme.muted or Theme.ink)
    local f = opts.font or fonts.body
    love.graphics.printf(label, r.x, r.y + r.h / 2 - f:getHeight() / 2, r.w, "center")
end

local function drawCamp()
    love.graphics.setFont(fonts.title)
    Theme.set(Theme.accentAmber)
    love.graphics.printf("The Campfire", 0, 26, W, "center")
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.muted)
    love.graphics.printf("Drag four to the fire's edge, then set out.", 0, 70, W, "center")

    drawFire()

    local hover = hoveredTarget()
    local focus = focusedTarget()
    local dragging = rogue.drag and rogue.drag.moved and rogue.drag.char

    for i, char in ipairs(rogue.fire) do
        local r = tokenRect(i)
        if seated(char) or char == dragging then
            Theme.set(Theme.hairline, 0.6)
            love.graphics.ellipse("line", r.x + r.w / 2, r.y + r.h - 4, r.w / 2 - 6, 8)
        else
            drawToken(char, r, {
                hot = hover and hover.kind == "fire" and hover.char == char,
                focused = focus and focus.kind == "fire" and focus.char == char,
            })
        end
    end

    local band = { x = slotRect(1).x - 24, y = SLOT_Y - 40, w = goRect().x + GO_W + 24 - (slotRect(1).x - 24), h = SLOT + 76 }
    plate(band, Theme.panel, Theme.frame)
    love.graphics.setFont(fonts.small)
    Theme.set(Theme.accentAmber)
    love.graphics.print("PARTY  " .. seatedCount() .. " / " .. RogueRun.PARTY_MAX, band.x + 14, band.y + 10)
    for i = 1, RogueRun.PARTY_MAX do
        local r = slotRect(i)
        local char = rogue.slots[i]
        local isHover = hover and hover.kind == "slot" and hover.index == i
        local isFocus = focus and focus.kind == "slot" and focus.index == i
        if char and char ~= dragging then
            drawToken(char, r, { hot = isHover, focused = isFocus })
        else
            Theme.set(Theme.slot)
            love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 6, 6)
            love.graphics.setLineWidth(isFocus and 2 or 1)
            Theme.set(isFocus and Theme.cursor or ((rogue.drag and isHover) and Theme.accentAmber or Theme.hairline))
            love.graphics.rectangle("line", r.x, r.y, r.w, r.h, 6, 6)
            love.graphics.setLineWidth(1)
            love.graphics.setFont(fonts.small)
            Theme.set(Theme.muted)
            love.graphics.printf(tostring(i), r.x, r.y + r.h / 2 - 8, r.w, "center")
        end
    end
    drawButton(goRect(), "GO", {
        primary = true, enabled = canGo(), font = fonts.head,
        hot = hover and hover.kind == "go", focused = focus and focus.kind == "go",
    })
    if rogue.resumable then
        drawButton(resumeRect(), "Resume run", { primary = true, enabled = true,
            hot = hover and hover.kind == "resume", focused = focus and focus.kind == "resume" })
    end

    if dragging then
        local d = rogue.drag
        drawToken(dragging, { x = d.x - d.ox, y = d.y - d.oy, w = TOKEN, h = TOKEN }, { hot = true })
    elseif hover and hover.char then
        local r = hover.rect
        drawUnitCard(hover.char, r.x + r.w, r.y + r.h / 2)
    end
end

-- The floor's name, where it sits in the route, and the node track: rooms then the boss.
local function drawTrack(run)
    local floor = RogueRun.floorOf(run)
    love.graphics.setFont(fonts.title)
    Theme.set(Theme.accentAmber)
    love.graphics.printf(floor.name, 0, 18, W, "center")
    love.graphics.setFont(fonts.small)
    Theme.set(Theme.muted)
    local route = {}
    for i, f in ipairs(run.floors) do
        route[#route + 1] = (i == run.floor) and ("[" .. f.name .. "]") or f.name
    end
    love.graphics.printf(("Floor %d of %d     %s"):format(run.floor, #run.floors, table.concat(route, "  >  ")),
        0, 60, W, "center")

    local n = RogueRun.ROOMS_PER_FLOOR + 1
    local gap = 64
    local x0 = W / 2 - (n - 1) * gap / 2
    local y = 104
    Theme.set(Theme.hairline)
    love.graphics.setLineWidth(2)
    love.graphics.line(x0, y, x0 + (n - 1) * gap, y)
    love.graphics.setLineWidth(1)
    for i = 1, n do
        local x = x0 + (i - 1) * gap
        local isBoss = i == n
        local done = (i - 1) < run.room or (run.outcome == "won")
        local current = (i - 1) == run.room and not run.outcome
        local r = isBoss and 13 or 8
        if done then
            Theme.set(Theme.accentAmber)
            love.graphics.circle("fill", x, y, r)
        else
            Theme.set(isBoss and KIND_COLOR.boss or Theme.slot)
            love.graphics.circle(isBoss and "line" or "fill", x, y, r)
            Theme.set(Theme.frame)
            love.graphics.circle("line", x, y, r)
        end
        if current then
            love.graphics.setLineWidth(2)
            Theme.set(Theme.ink)
            love.graphics.circle("line", x, y, r + 5)
            love.graphics.setLineWidth(1)
        end
    end
end

-- Gold under the back button, and the relic tray in the top-right corner.
local CHIP = 34
local function relicChipRect(i)
    return { x = W - 24 - i * (CHIP + 6), y = 26, w = CHIP, h = CHIP }
end

local function drawPurse(run, hover)
    love.graphics.setFont(fonts.card)
    love.graphics.setColor(GOLD)
    love.graphics.print(run.gold .. " gold", 160, 32)
    local held = Relic.held(run.relics)
    for i, e in ipairs(held) do
        local r = relicChipRect(i)
        local info = Relic.info(e.id)
        if info then RelicCard.chip(r.x, r.y, CHIP, info, e.count, { hot = rogue.hoverRelic == i }) end
    end
    if #held == 0 then
        love.graphics.setFont(fonts.small)
        Theme.set(Theme.muted)
        love.graphics.printf("No relics", W - 224, 36, 200, "right")
    end
end

local function drawRelicHover(run, mx, my)
    rogue.hoverRelic = nil
    if not mx then return end
    for i, e in ipairs(Relic.held(run.relics)) do
        if inside(relicChipRect(i), mx, my) then
            rogue.hoverRelic = i
            local info = Relic.info(e.id)
            if info then
                info.blurb = Relic.blurbAt(e.id, e.count)
                local w = RelicCard.tooltipSize(info, e.count)
                RelicCard.tooltip(math.max(8, mx - w), my + 24, info, e.count)
            end
        end
    end
end

-- The company between rooms: four fielded, the bench, and the count of the lost.
local function drawCompany(run, hover, focus)
    love.graphics.setFont(fonts.small)
    Theme.set(Theme.accentAmber)
    love.graphics.print("FIELDED", seatRect("party", 1).x, STRIP_Y - 30)
    love.graphics.print("BENCH", seatRect("bench", 1).x, STRIP_Y - 30)
    local dragging = rogue.drag and rogue.drag.moved and rogue.drag.char
    for _, where in ipairs({ "party", "bench" }) do
        local cap = where == "party" and RogueRun.PARTY_MAX or RogueRun.BENCH_MAX
        for i = 1, cap do
            local r = seatRect(where, i)
            local char = run[where][i]
            local t = { kind = "seat", where = where, index = i }
            local isHover, isFocus = same(hover, t), same(focus, t)
            local picked = rogue.sel and rogue.sel.where == where and rogue.sel.index == i
            if char and char ~= dragging then
                drawToken(char, r, { level = true, hot = isHover, focused = isFocus, picked = picked })
                drawHpBar(char, r.x - 8, r.y + r.h + 20, r.w + 16)
            else
                Theme.set(Theme.slot)
                love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 6, 6)
                love.graphics.setLineWidth(isFocus and 2 or 1)
                Theme.set(isFocus and Theme.cursor or (isHover and Theme.accentAmber or Theme.hairline))
                love.graphics.rectangle("line", r.x, r.y, r.w, r.h, 6, 6)
                love.graphics.setLineWidth(1)
            end
        end
    end
    if #run.lost > 0 then
        local names = {}
        for _, c in ipairs(run.lost) do
            local def = Character.defs[c.id]
            names[#names + 1] = c.name or (def and def.name) or c.id
        end
        local x = seatRect("bench", RogueRun.BENCH_MAX).x + SEAT + 30
        love.graphics.setFont(fonts.small)
        love.graphics.setColor(LOST)
        love.graphics.print("LOST", x, STRIP_Y - 30)
        Theme.set(Theme.muted)
        love.graphics.printf(table.concat(names, "\n"), x, STRIP_Y, 160, "left")
    end
end

-- How many of each body a door holds, in the order they first appear.
local function tally(composition)
    local order, count = {}, {}
    for _, id in ipairs(composition or {}) do
        if not count[id] then order[#order + 1] = id count[id] = 0 end
        count[id] = count[id] + 1
    end
    return order, count
end

local function drawLines(lines, r, y, color)
    love.graphics.setFont(fonts.small)
    love.graphics.setColor(color or GOLD)
    for _, line in ipairs(lines) do
        love.graphics.printf(line, r.x + 20, y, r.w - 40, "center")
        y = y + fonts.small:getHeight() + 2
    end
    return y
end

-- The rest door's face: each body's health as it stands and as a rest would leave it.
local function drawRestFace(r)
    local rows = RogueRun.restForecast(rogue.run)
    local y = r.y + 112
    for _, row in ipairs(rows) do
        drawSprite(row.char.id, row.char.name, r.x + 40, y, 34)
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.ink)
        love.graphics.print(row.char.name or row.char.id, r.x + 84, y + 6)
        local text = row.to > row.from and (math.floor(row.from) .. " → " .. math.floor(row.to))
            or (math.floor(row.from) .. "  full")
        Theme.set(row.to > row.from and KIND_COLOR.rest or Theme.muted)
        love.graphics.printf(text, r.x, y + 6, r.w - 40, "right")
        y = y + 40
    end
    drawLines({ "Half of what is missing back.", "No fight." }, r, r.y + r.h - 50, KIND_COLOR.rest)
end

local STOP_TEXT = {
    merchant = function(run) return { "Relics and finds for gold.", "You carry " .. run.gold .. " gold." } end,
    altar = function() return { "Pick 1 of 2 relics.", ("Every body gives %d%% of its health."):format(RogueRun.ALTAR_TOLL * 100) } end,
    treasure = function(run) return { "Pick 1 of 3 finds, a rank deeper.", "+" .. RogueRun.TREASURE_GOLD * run.floor .. " gold." } end,
    recruit = function(run)
        local room = RogueRun.PARTY_MAX + RogueRun.BENCH_MAX - RogueRun.companySize(run)
        return { "Pick 1 of 2 bodies to join.", "Room for " .. room .. " more." }
    end,
}

local function drawDoor(t, hot, focused)
    local c, r = t.choice, t.rect
    local color = KIND_COLOR[c.kind] or KIND_COLOR.combat
    local outline = { r.x, r.y + r.h, r.x, r.y + ARCH }
    for k = 1, 23 do
        local a = math.pi + k / 24 * math.pi
        outline[#outline + 1] = r.x + r.w / 2 + math.cos(a) * r.w / 2
        outline[#outline + 1] = r.y + ARCH + math.sin(a) * ARCH
    end
    outline[#outline + 1], outline[#outline + 2] = r.x + r.w, r.y + ARCH
    outline[#outline + 1], outline[#outline + 2] = r.x + r.w, r.y + r.h
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", r.x, r.y + ARCH, r.w, r.h - ARCH)
    love.graphics.ellipse("fill", r.x + r.w / 2, r.y + ARCH, r.w / 2, ARCH)
    love.graphics.setLineWidth(focused and 3 or 2)
    Theme.set(focused and Theme.cursor or (hot and Theme.accentAmber or color))
    love.graphics.line(outline)
    love.graphics.line(r.x, r.y + r.h, r.x + r.w, r.y + r.h)
    love.graphics.setLineWidth(1)

    love.graphics.setFont(fonts.small)
    love.graphics.setColor(color)
    love.graphics.printf(string.upper(KIND_LABEL[c.kind] or c.kind), r.x, r.y + 30, r.w, "center")
    love.graphics.setFont(fonts.head)
    Theme.set(Theme.ink)
    love.graphics.printf(c.name, r.x + 20, r.y + 50, r.w - 40, "center")

    if c.rest then return drawRestFace(r) end
    if c.stop then
        local lines = STOP_TEXT[c.stop] and STOP_TEXT[c.stop](rogue.run) or {}
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.ink)
        local y = r.y + 150
        for _, line in ipairs(lines) do
            love.graphics.printf(line, r.x + 24, y, r.w - 48, "center")
            y = y + 26
        end
        return
    end

    -- What stands behind it.
    local order, count = tally(c.composition)
    local size, gap = 56, 12
    local perRow = 4
    local y0 = r.y + 112
    for i, id in ipairs(order) do
        if i > perRow * 2 then break end
        local row = math.floor((i - 1) / perRow)
        local inRow = math.min(perRow, #order - row * perRow)
        local col = (i - 1) % perRow
        local x = r.x + r.w / 2 - (inRow * size + (inRow - 1) * gap) / 2 + col * (size + gap)
        local y = y0 + row * (size + 26)
        local def = Character.defs[id]
        Theme.set(Theme.slot)
        love.graphics.rectangle("fill", x, y, size, size, 4, 4)
        drawSprite(id, def and def.name, x + 4, y + 4, size - 8)
        if count[id] > 1 then
            local b = { x = x + size - 24, y = y + size - 18, w = 28, h = 20 }
            plate(b, Theme.slot, Theme.frame)
            love.graphics.setFont(fonts.small)
            Theme.set(Theme.ink)
            love.graphics.printf("x" .. count[id], b.x, b.y + 2, b.w, "center")
        end
        love.graphics.setFont(fonts.small)
        Theme.set(Theme.muted)
        love.graphics.printf(Theme.ellipsize(def and def.name or id, fonts.small, size + gap), x - gap / 2, y + size + 3, size + gap, "center")
    end
    local pay = RogueRun.payout(c)
    local footY = r.y + r.h - 26 - #pay * (fonts.small:getHeight() + 2)
    love.graphics.setFont(fonts.small)
    Theme.set(Theme.muted)
    love.graphics.printf(#c.composition .. (#c.composition == 1 and " foe" or " foes")
        .. "   Level " .. RogueRun.enemyLevel(c.depth), r.x, footY - 22, r.w, "center")
    drawLines(pay, r, footY)
end

-- Offer modal ------------------------------------------------------------------------------------------

local OFFER_TITLE = {
    items = { fight = "The room pays a find", elite = "The elite pays a find", treasure = "The chest holds" },
    relics = { elite = "The elite leaves a relic", boss = "The boss pays a relic", altar = "The altar offers" },
}

local function offerTitle(run, o)
    if o.type == "items" then return (OFFER_TITLE.items[o.source] or "A find") end
    if o.type == "relics" then return (OFFER_TITLE.relics[o.source] or "A relic") end
    if o.type == "boon" then return "The company grows: pick a boon" end
    if o.type == "recruit" then return "A stranger at the fire" end
    if o.type == "merchant" then return "The Merchant" end
    if o.type == "unlock" then return "A new discipline joins the fire" end
    return ""
end

local function drawCard(r, hot, focused, accent)
    plate(r, Theme.panel2, focused and Theme.cursor or (hot and Theme.accentAmber or (accent or Theme.frame)),
        (hot or focused) and 2 or 1)
end

local function itemKind(item)
    local def = Item.defs[item.id] or item
    local parts = {}
    if def.type then parts[#parts + 1] = (def.type:gsub("^%l", string.upper)) end
    if def.class then parts[#parts + 1] = Item.classDisplayName and Item.classDisplayName(def.class) or def.class end
    return table.concat(parts, "  ")
end

local function drawOffer(run, o, hover, focus)
    love.graphics.setColor(0, 0, 0, 0.55)
    love.graphics.rectangle("fill", 0, 0, W, H)
    plate(MODAL, Theme.panel, Theme.accentAmber, 2)
    love.graphics.setFont(fonts.head)
    Theme.set(Theme.accentAmber)
    love.graphics.printf(offerTitle(run, o), MODAL.x, MODAL.y + 22, MODAL.w, "center")

    for _, t in ipairs(rogue.targets()) do
        local hot, foc = same(hover, t), same(focus, t)
        local r = t.rect
        if t.kind == "card" and o.type == "items" then
            local item = itemOf(t.id)
            drawCard(r, hot, foc or rogue.pickItem == t.index)
            drawItemIcon(item, r.x + r.w / 2 - 36, r.y + 18, 72)
            love.graphics.setFont(fonts.card)
            Theme.set(Theme.ink)
            love.graphics.printf(item.name or t.id, r.x + 12, r.y + 102, r.w - 24, "center")
            love.graphics.setFont(fonts.small)
            Theme.set(Theme.muted)
            love.graphics.printf(itemKind(item), r.x + 12, r.y + r.h - 28, r.w - 24, "center")
        elseif t.kind == "card" and o.type == "relics" then
            local info = Relic.info(t.id) or { name = t.id }
            local accent = RelicCard.accentOf(info)
            drawCard(r, hot, foc, accent)
            RelicCard.gem(r.x + r.w / 2, r.y + 16, 40, 46, accent)
            love.graphics.setFont(fonts.card)
            Theme.set(Theme.ink)
            love.graphics.printf(info.name, r.x + 12, r.y + 70, r.w - 24, "center")
            love.graphics.setFont(fonts.small)
            love.graphics.setColor(accent)
            local n = Relic.count(run.relics, t.id)
            love.graphics.printf((info.tier or "common"):upper() .. (n > 0 and ("   held x" .. n) or ""),
                r.x + 12, r.y + 94, r.w - 24, "center")
            Theme.set(Theme.muted)
            love.graphics.printf(Relic.blurbAt(t.id, n + 1), r.x + 14, r.y + 114, r.w - 28, "center")
        elseif t.kind == "card" and o.type == "boon" then
            drawCard(r, hot, foc)
            love.graphics.setFont(fonts.head)
            Theme.set(Theme.accentAmber)
            love.graphics.printf(RogueRun.boonName(t.id), r.x + 12, r.y + 44, r.w - 24, "center")
            love.graphics.setFont(fonts.body)
            Theme.set(Theme.ink)
            love.graphics.printf(RogueRun.boonText(run, t.id), r.x + 12, r.y + 90, r.w - 24, "center")
            love.graphics.setFont(fonts.small)
            Theme.set(Theme.muted)
            love.graphics.printf("to everyone, every fight", r.x + 12, r.y + 118, r.w - 24, "center")
        elseif t.kind == "card" and o.type == "recruit" then
            local def = Character.defs[t.id]
            drawCard(r, hot, foc)
            drawSprite(t.id, def and def.name, r.x + r.w / 2 - 40, r.y + 16, 80)
            love.graphics.setFont(fonts.card)
            Theme.set(Theme.ink)
            love.graphics.printf(def and def.name or t.id, r.x + 12, r.y + 108, r.w - 24, "center")
            love.graphics.setFont(fonts.small)
            Theme.set(Theme.muted)
            local lv = RogueRun.partyLevel(RogueRun.depthOf(run), run.edge)
            love.graphics.printf(className(def or {}) .. "   joins at level " .. lv, r.x + 12, r.y + 134, r.w - 24, "center")
        elseif t.kind == "buy" then
            local row = t.row
            local can = not row.sold and run.gold >= row.price
            plate(r, Theme.panel2, foc and Theme.cursor or ((hot or rogue.pickItem == t.index) and Theme.accentAmber or Theme.frame))
            local name, sub
            if row.relic then
                local info = Relic.info(row.relic) or { name = row.relic }
                RelicCard.chip(r.x + 6, r.y + 4, 32, info, 0, {})
                name, sub = info.name, "Relic, " .. (info.tier or "common")
            else
                local item = itemOf(row.item)
                drawItemIcon(item, r.x + 6, r.y + 4, 32)
                name, sub = item.name or row.item, itemKind(item)
            end
            love.graphics.setFont(fonts.body)
            Theme.set(row.sold and Theme.muted or Theme.ink)
            love.graphics.print(name .. (row.sold and "   (sold)" or ""), r.x + 50, r.y + 4)
            love.graphics.setFont(fonts.small)
            Theme.set(Theme.muted)
            love.graphics.print(sub, r.x + 50, r.y + 22)
            love.graphics.setFont(fonts.card)
            love.graphics.setColor(can and GOLD or Theme.muted)
            love.graphics.printf(row.price .. "g", r.x, r.y + 10, r.w - 14, "right")
        elseif t.kind == "give" then
            local free = RogueRun.freeCells(t.char)
            drawToken(t.char, r, { hot = hot, focused = foc })
            love.graphics.setFont(fonts.small)
            Theme.set(free > 0 and Theme.muted or Theme.accentWeapon)
            love.graphics.printf(free > 0 and (free .. " free") or "full", r.x - 20, r.y + r.h + 20, r.w + 40, "center")
        elseif t.kind == "cell" then
            local item = t.char.inventory[t.index]
            plate(r, Theme.slot, foc and Theme.cursor or (hot and Theme.accentWeapon or Theme.frame), (hot or foc) and 2 or 1)
            if item then drawItemIcon(item, r.x + 5, r.y + 5, r.w - 10) end
        elseif t.modal then
            drawButton(r, t.label, { hot = hot, focused = foc })
        end
    end

    -- The question under the cards.
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.ink)
    local ask
    if rogue.pickBody then
        ask = "Over which piece? " .. (rogue.pickBody.name or "") .. "'s grid is full; the piece it replaces is dropped."
    elseif rogue.pickItem then
        ask = "Who carries it?"
    elseif o.type == "items" then
        ask = "Pick one, or skip."
    elseif o.type == "relics" and o.toll then
        ask = ("Taking one costs every body %d%% of its health."):format(o.toll * 100)
    elseif o.type == "merchant" then
        ask = "You carry " .. run.gold .. " gold."
    elseif o.type == "unlock" then
        ask = nil
    end
    if ask then
        if o.type == "merchant" and not rogue.pickItem then
            love.graphics.printf(ask, LEFT_X, MODAL.y + MODAL.h - 52, LEFT_W, "left")
        elseif o.type == "merchant" then
            love.graphics.printf(ask, LEFT_X, MODAL.y + 290, LEFT_W, "left")
        elseif o.type == "items" then
            love.graphics.printf(ask, LEFT_X, MODAL.y + 274, LEFT_W, "left")
        else
            love.graphics.printf(ask, MODAL.x + 30, MODAL.y + 274, MODAL.w - 60, "center")
        end
    end
    if o.type == "unlock" then
        drawSprite(o.exemplar, o.name, W / 2 - 50, MODAL.y + 90, 100)
        love.graphics.setFont(fonts.head)
        Theme.set(Theme.ink)
        love.graphics.printf(o.name, MODAL.x, MODAL.y + 210, MODAL.w, "center")
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.muted)
        love.graphics.printf("Unlocked by the company that beat this floor. The " .. o.name
            .. " sits at the fire from your next run on.", MODAL.x + 80, MODAL.y + 250, MODAL.w - 160, "center")
    end

    -- THE DETAIL COLUMN: the full card of what is under the pointer, or failing that of the piece
    -- already picked, always in the same place on the right.
    local detailItem, detailRelic
    if hover and hover.kind == "card" and o.type == "items" then detailItem = itemOf(hover.id)
    elseif hover and hover.kind == "buy" and hover.row.item then detailItem = itemOf(hover.row.item)
    elseif hover and hover.kind == "buy" and hover.row.relic then detailRelic = hover.row.relic
    elseif hover and hover.kind == "cell" then detailItem = hover.char.inventory[hover.index]
    elseif rogue.pickItem and o.type == "items" then detailItem = itemOf(o.ids[rogue.pickItem])
    elseif rogue.pickItem and o.type == "merchant" then
        local row = o.stock[rogue.pickItem]
        detailItem = row and row.item and itemOf(row.item)
    end
    if detailItem then
        local ItemTooltip = require("ui.item_tooltip")
        local layout = ItemTooltip.measure(detailItem)
        if layout then
            local y = math.max(8, math.min(MODAL.y + 70, MODAL.y + MODAL.h - 72 - layout.h))
            ItemTooltip.paint(layout, DETAIL_X, y)
        end
    elseif detailRelic then
        local info = Relic.info(detailRelic)
        if info then
            info.blurb = Relic.blurbAt(detailRelic, Relic.count(run.relics, detailRelic) + 1)
            RelicCard.tooltip(DETAIL_X, MODAL.y + 70, info, 0)
        end
    end
    if hover and hover.kind == "give" then drawUnitCard(hover.char, hover.rect.x + hover.rect.w, hover.rect.y) end
end

local function drawRooms()
    local run = rogue.run
    local hover, mx, my = hoveredTarget()
    local focus = focusedTarget()
    local offer = RogueRun.offer(run)
    drawTrack(run)
    drawPurse(run)
    drawCompany(run, not offer and hover, not offer and focus)

    if not offer then
        for _, t in ipairs(rogue.targets()) do
            if t.kind == "door" then
                drawDoor(t, same(hover, t), same(focus, t))
            end
        end
    end

    local line = rogue.notice
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.ink)
    local choices = run.choices or {}
    local prompt = (#choices == 1 and choices[1].boss) and "The boss waits behind the last door."
        or "Choose a door."
    love.graphics.printf(line and (line .. "   " .. prompt) or prompt, 0, 136, W, "center")

    if offer then
        drawOffer(run, offer, hover, focus)
    else
        local dragging = rogue.drag and rogue.drag.moved and rogue.drag.char
        if dragging then
            local d = rogue.drag
            drawToken(dragging, { x = d.x - d.ox, y = d.y - d.oy, w = SEAT, h = SEAT }, { hot = true })
        elseif hover and hover.kind == "seat" and hover.char then
            local r = hover.rect
            drawUnitCard(hover.char, r.x + r.w, r.y)
        end
        drawRelicHover(run, InputMode.isMouse() and mx, my)
    end
end

local function drawResult()
    local run = rogue.run
    local r = { x = W / 2 - 260, y = 220, w = 520, h = 330 }
    love.graphics.setColor(0, 0, 0, 0.6)
    love.graphics.rectangle("fill", 0, 0, W, H)
    plate(r, Theme.panel, run.outcome == "won" and Theme.accentAmber or KIND_COLOR.boss, 2)
    love.graphics.setFont(fonts.title)
    Theme.set(run.outcome == "won" and Theme.accentAmber or KIND_COLOR.boss)
    love.graphics.printf(run.outcome == "won" and "The Crown is broken" or "The company falls",
        r.x, r.y + 36, r.w, "center")
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.ink)
    local floor = RogueRun.floorOf(run)
    local lines = {
        ("Fights won: %d    Relics: %d    Lost: %d"):format(run.cleared, Relic.total(run.relics), #run.lost),
        run.outcome == "won" and ("All %d floors cleared."):format(#run.floors)
            or ("Fell on %s, room %d."):format(floor.name, run.room + 1),
    }
    love.graphics.printf(table.concat(lines, "\n"), r.x, r.y + 120, r.w, "center")
    local t = rogue.targets()[1]
    local focus = focusedTarget()
    local mx, my = Scale.toGame(love.mouse.getPosition())
    drawButton(t.rect, "Back to the Fire", { primary = true, enabled = true,
        focused = focus ~= nil and focus.kind == "again",
        hot = InputMode.isMouse() and inside(t.rect, mx, my) })
end

function rogue.draw()
    loadFonts()
    Theme.set(Theme.mount)
    love.graphics.rectangle("fill", 0, 0, W, H)

    if rogue.phase == "camp" then drawCamp() else drawRooms() end

    -- The way out, always in the same corner (covered by an offer, which has its own buttons).
    local hover = hoveredTarget()
    local focus = focusedTarget()
    local offerOpen = rogue.phase == "rooms" and rogue.run and RogueRun.offer(rogue.run)
    if not offerOpen then
        drawButton(backRect(), rogue.phase == "camp" and "Menu" or "Leave run", {
            hot = hover and hover.kind == "back", focused = focus and focus.kind == "back" })
    end

    if rogue.phase == "camp" and rogue.notice then
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.accentWeapon)
        love.graphics.printf(rogue.notice, 0, SLOT_Y - 70, W, "center")
    end

    if rogue.run and rogue.run.outcome then drawResult() end

    love.graphics.setFont(fonts.small)
    Theme.set(Theme.muted)
    local hint = InputMode.pick("D-pad move   A pick   B back", "Tap to pick",
        "Arrows move   Enter pick   Esc back")
    love.graphics.printf(hint, 0, H - 24, W - 24, "right")
end

-- Input -----------------------------------------------------------------------------------------------

local DRAG_SLOP = 5

function rogue.mousepressed(x, y, button)
    if button ~= 1 then return end
    local t = targetAt(x, y)
    if not t then return end
    local deciding = rogue.run and rogue.run.outcome
    if rogue.phase == "camp" and not deciding and (t.kind == "fire" or (t.kind == "slot" and t.char)) then
        rogue.drag = { char = t.char, from = t.kind, index = t.index, x = x, y = y, px = x, py = y,
            ox = x - t.rect.x, oy = y - t.rect.y, moved = false }
        return
    end
    if rogue.phase == "rooms" and not deciding and t.kind == "seat" and t.char then
        rogue.drag = { char = t.char, from = "seat", seat = { where = t.where, index = t.index },
            x = x, y = y, px = x, py = y, ox = x - t.rect.x, oy = y - t.rect.y, moved = false }
        return
    end
    rogue.pressed = t
end

function rogue.mousemoved(x, y)
    local d = rogue.drag
    if d then
        d.x, d.y = x, y
        if math.abs(x - d.px) + math.abs(y - d.py) > DRAG_SLOP then d.moved = true end
    end
end

function rogue.mousereleased(x, y, button)
    if button ~= 1 then return end
    local d = rogue.drag
    if d then
        rogue.drag = nil
        if d.from == "seat" then
            if not d.moved then
                activate({ kind = "seat", where = d.seat.where, index = d.seat.index, char = d.char })
                return
            end
            local t = targetAt(x, y)
            if t and t.kind == "seat" then
                RogueRun.swap(rogue.run, d.seat, { where = t.where, index = t.index })
                rogue.sel = nil
                saveRun()
            end
            return
        end
        rogue.notice = nil
        if not d.moved then
            if d.from == "fire" then seat(d.char) else unseat(d.char) end
            return
        end
        local t = targetAt(x, y)
        if t and t.kind == "slot" then
            seat(d.char, t.index)
        elseif not (t and t.kind == "go") then
            unseat(d.char)
        end
        return
    end
    local t = targetAt(x, y)
    if t and same(t, rogue.pressed) then activate(t) end
    rogue.pressed = nil
end

-- Keyboard / pad focus: left/right walk the list; up/down hop between the ring and the party row.
local function moveFocus(dx, dy)
    local list = rogue.targets()
    if #list == 0 then return end
    local i = math.max(1, math.min(rogue.focus, #list))
    if dy ~= 0 and rogue.phase == "camp" and not (rogue.run and rogue.run.outcome) then
        local row = (list[i].row or 1) + dy
        local cur = list[i].rect
        local best, bestD
        for j, t in ipairs(list) do
            if t.row == row then
                local dd = math.abs((t.rect.x + t.rect.w / 2) - (cur.x + cur.w / 2))
                if not bestD or dd < bestD then best, bestD = j, dd end
            end
        end
        if best then rogue.focus = best end
        return
    end
    rogue.focus = ((i - 1 + dx + dy) % #list) + 1
end

local function confirm()
    local list = rogue.targets()
    activate(list[math.max(1, math.min(rogue.focus, #list))])
    rogue.focus = math.max(1, math.min(rogue.focus, #rogue.targets()))
end

function rogue.keypressed(key)
    if key == "left" or key == "a" then moveFocus(-1, 0)
    elseif key == "right" or key == "d" then moveFocus(1, 0)
    elseif key == "up" or key == "w" then moveFocus(0, -1)
    elseif key == "down" or key == "s" then moveFocus(0, 1)
    elseif key == "return" or key == "space" or key == "kpenter" then confirm()
    elseif key == "escape" or key == "backspace" then leave()
    elseif key == "g" and rogue.phase == "camp" then go()
    end
end

function rogue.gamepadpressed(_, button)
    if button == "dpleft" then moveFocus(-1, 0)
    elseif button == "dpright" then moveFocus(1, 0)
    elseif button == "dpup" then moveFocus(0, -1)
    elseif button == "dpdown" then moveFocus(0, 1)
    elseif button == "a" then confirm()
    elseif button == "b" then leave()
    elseif button == "start" and rogue.phase == "camp" then go()
    end
end

return rogue
