-- THE QUEST MAP SCREEN (models/quest_run.lua holds the rules, models/quest_map.lua the lattice). The
-- Slay the Spire map a posting opens: rows of nodes climbing to the boss, the company's path drawn
-- bright, the nodes it may step onto next lit, and the boss at the top naming who stands there.
--
-- A FIGHT IS states/battle.lua, UNTOUCHED: this state hands it opts and takes the result back through
-- onWin / onLoss, then switches back here with `continue` so the quest carries on -- the same handoff the
-- prologue's fights and the Campfire Run use.
--
-- WHAT A NODE DOES:
--   fight / elite / boss   a battle. A win banks its spoils into the bag; the boss ends the quest.
--   rest                   the camp's half heal (Player.camp).
--   treasure               the chest reveal (ui/panels/loot_reveal.lua), holding what the ground's
--                          bodies carry (models/stop.lua) -- the author's "authored loot list" rule.
--   merchant               the merchant panel, stocked off the tier's shelf band.
--   event (?)              one of the ground's event scenes, played over the map.
-- No relic stop: relics are parked (2026-12-17).
--
-- A PANEL (the chest, the merchant) is owned by this state as `qm.panel` and takes every input while
-- it is open, the way states/game.lua hosts its activePanel.
--
-- A LOSS: a company still standing (a rout) falls back to the node it came from with its fallen
-- injured; a company with nobody standing has wiped (QuestRun.wipe) and wakes in the city.
--
-- Three inputs (the project standard). Mouse: click a lit node; hover reads it. Keyboard / pad: left and
-- right walk the lit nodes, confirm steps onto the focused one. Abandon is a button that asks twice.

local State = require("states")
local Scale = require("scale")
local Theme = require("ui.theme")
local Colors = require("ui.colors")
local InputMode = require("input_mode")
local Player = require("models.player")
local Descent = require("models.descent")
local QuestRun = require("models.quest_run")
local Stop = require("models.stop")

local qm = {}

local W, H = Scale.WIDTH, Scale.HEIGHT

-- Layout: the party down the left, the map in the middle, the boss at the top.
local MAP_X, MAP_W = 300, 900
local TOP_Y, BOTTOM_Y = 110, 640
local NODE_W, NODE_H = 104, 36
local BOSS_W, BOSS_H = 240, 50
local ABANDON = { x = 24, y = H - 70, w = 240, h = 46 }

local LABEL = {
    fight = "Fight", elite = "Elite", event = "?", merchant = "Merchant",
    treasure = "Treasure", rest = "Rest", boss = "Boss",
}

qm.player, qm.run = nil, nil
qm.focus = 1
qm.message, qm.messageTimer = nil, 0
qm.confirmAbandon = false
qm.panel = nil

local fonts
local function loadFonts()
    if fonts then return end
    fonts = { title = Theme.display(30), node = Theme.display(17), body = Theme.body(17),
        small = Theme.body(15), button = Theme.display(19) }
end

local function say(text)
    qm.message, qm.messageTimer = text, 4
end

local function inside(r, x, y) return x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

-- Where a node sits on screen, as a rect.
local function rectOf(node)
    local map = qm.run.map
    local rows = map.rowCount + 1
    local t = (node.row - 1) / math.max(1, rows - 1)
    local cy = BOTTOM_Y - t * (BOTTOM_Y - TOP_Y)
    local cx
    if node.kind == "boss" or map.width <= 1 then
        cx = MAP_X + MAP_W / 2
    else
        cx = MAP_X + (node.col - 0.5) / map.width * MAP_W
    end
    local w, h = NODE_W, NODE_H
    if node.kind == "boss" then w, h = BOSS_W, BOSS_H end
    return { x = cx - w / 2, y = cy - h / 2, w = w, h = h, cx = cx, cy = cy }
end

local function choices()
    return QuestRun.choices(qm.run)
end

local function hoveredNode(x, y)
    for _, node in pairs(qm.run.map.nodes) do
        if inside(rectOf(node), x, y) then return node end
    end
    return nil
end

-- WHAT THE COMPANY CAN STILL OPEN WHERE IT STANDS: a chest closed without being emptied, or a
-- merchant walked away from. Shutting the panel must not lose what the node held, so the node under
-- the company stays pressable (mouse, keys and pad) until there is nothing left in it.
local function standing()
    local run = qm.run
    local node = run and run.at and run.map.nodes[run.at]
    if not node then return nil end
    local kind = node.kind == "event" and node.as or node.kind
    if kind == "treasure" and node.loot and #node.loot > 0 then return node, kind end
    if kind == "merchant" and node.stock then
        for _, s in ipairs(node.stock) do
            if not s.bought then return node, kind end
        end
    end
    return nil
end

-- The nodes keys and the pad cycle through: the next steps, then the one still open underfoot.
local function targets()
    local list = {}
    for i, c in ipairs(choices()) do list[i] = c end
    local here = standing()
    if here then list[#list + 1] = here end
    return list
end

local function isChoice(node)
    for _, c in ipairs(choices()) do
        if c == node then return true end
    end
    return false
end

local function isTarget(node)
    return node ~= nil and (isChoice(node) or node == standing())
end

-- The node a readout is about: the hovered one under a mouse, the focused one otherwise.
local function readNode()
    if InputMode.isMouse() then
        local mx, my = Scale.toGame(love.mouse.getPosition())
        return hoveredNode(mx, my)
    end
    return targets()[qm.focus]
end

-- ---------------------------------------------------------------------------
-- Endings
-- ---------------------------------------------------------------------------

local function toCity()
    Player.save()
    Player.active = qm.player
    qm.run = nil
    State.switch(require("states.hub"))
end

local function abandon()
    QuestRun.abandon(qm.player, qm.run)
    toCity()
end

-- ---------------------------------------------------------------------------
-- Stepping onto a node
-- ---------------------------------------------------------------------------

local function back()
    State.switch(qm, { continue = true })
end

local function fight(node, from)
    local run, player = qm.run, qm.player
    local hooks = qm.hooks or {}
    local opts = QuestRun.battleOpts(run, node, player, {
        onWin = function(spoils)
            QuestRun.grant(player, run, spoils)
            -- A fall is a fall: a body knocked out in a WON fight is injured too (CLAUDE.md's wipe rules).
            require("models.injury").inflict(player, require("states.battle").fallen or {})
            if node.kind == "boss" and hooks.onBossWin then return hooks.onBossWin() end
            if node.kind == "boss" then
                -- The posting pays (models/quest_board.lua) and, if it is an authored quest, its outro
                -- plays before the city -- the scene that carries a companion's join.
                local paid = QuestRun.complete(player, run) or {}
                -- The city opens on what the quest paid and who it levelled (ui/panels/advancement.lua,
                -- read off player.pendingSummary by states/hub.lua's enter).
                local Item = require("models.item")
                local Character = require("models.character")
                local def = paid.character and Character.defs[paid.character]
                player.pendingSummary = {
                    title = (run.posting and run.posting.name) or "Quest Complete",
                    gold = paid.gold,
                    received = paid.item and Item.defs[paid.item] and { Item.instantiate(paid.item) } or nil,
                    recruited = def and { name = def.name } or nil,
                    advancement = paid.advancement or {},
                }
                local outro = run.posting and run.posting.outro
                if outro and require("models.conversation").defs and require("models.conversation").defs[outro] then
                    return require("models.conversation").play(outro, toCity)
                end
                return toCity()
            end
            back()
        end,
        onLoss = function()
            local Battle = require("states.battle")
            if Battle.routed then
                -- Still standing: fall back to where the company came from, the fallen injured.
                require("models.injury").inflict(player, Battle.fallen or {})
                run.at = from
                run.taken[#run.taken] = nil
                node.enc = nil -- what stood there is rolled again
                qm.pendingMessage = "The company falls back."
                return back()
            end
            QuestRun.wipe(player, run, Battle.fallen)
            player.pendingRout = run.tier
            toCity()
        end,
    })
    if not opts then
        say("Nothing stands here.")
        return
    end
    -- The prologue's leg dresses every fight its own way (no deployment, no class credit, a retry in
    -- place of a wipe). No caller sets it since the leg moved to the door screen (prologue.runDoors).
    if hooks.battle then hooks.battle(opts, node) end
    State.switch(require("states.battle"), opts)
end

local function openChest(node)
    local run, player = qm.run, qm.player
    local loot = QuestRun.treasureFor(run, node, player)
    if #loot == 0 then
        say("The chest is empty.")
        return
    end
    local floorLevel = QuestRun.ctx(run).quest.floorLevel
    qm.panel = require("ui.panels.loot_reveal").new({
        encounter = { name = "Treasure" },
        loot = loot,
        sealed = {},
        onCollect = function()
            local Spoils = require("models.spoils")
            for _, id in ipairs(loot) do Player.grantItem(player, id, Spoils.foundLevel(floorLevel)) end
            node.loot = {}
            qm.panel = nil
        end,
        -- Closing is not leaving: the chest stays on the node underfoot, which reopens it (standing()).
        onCancel = function()
            qm.panel = nil
        end,
    })
end

local function openMerchant(node)
    local player = qm.player
    local rows = {}
    for _, s in ipairs(QuestRun.merchantFor(qm.run, node)) do
        if require("models.item").defs[s.id] then
            rows[#rows + 1] = { id = s.id, price = s.price, bought = s.bought, src = s }
        end
    end
    if #rows == 0 then
        say("The merchant has nothing left.")
        return
    end
    qm.panel = require("ui.panels.merchant").new({
        title = "Merchant",
        stock = rows,
        gold = function() return player.gold or 0 end,
        unit = "gold",
        suffix = "g",
        heldLine = function(entry) return Stop.heldLine(player, entry) end,
        onBuy = function(entry)
            if not Player.spendGold(player, entry.price) then return false end
            Player.grantItem(player, entry.id)
            if entry.src then entry.src.bought = true end
            say("Bought: " .. ((entry.item and entry.item.name) or entry.id))
            return true
        end,
        onClose = function() qm.panel = nil end,
    })
end

-- A "?" is settled the moment it is stepped on (QuestRun.unknownAs), then plays as what it turned out
-- to be. `from` is where the company stood, for a fight's fall-back.
local function playUnknown(node, from)
    local as = QuestRun.unknownAs(qm.run, node)
    if as == "scene" then
        local event = QuestRun.eventFor(qm.run, node)
        require("models.conversation").play(event.conversation, function() end)
    elseif as == "fight" then
        qm.pendingMessage = nil
        return fight(node, from)
    elseif as == "treasure" then
        openChest(node)
    elseif as == "merchant" then
        openMerchant(node)
    end
end

local function take(node)
    if not node then return end
    local here, hereKind = standing()
    if node == here then
        if hereKind == "treasure" then return openChest(node) end
        return openMerchant(node)
    end
    if not isChoice(node) then return end
    qm.confirmAbandon = false
    local from = qm.run.at
    QuestRun.step(qm.run, node.id)
    qm.focus = 1
    if node.kind == "fight" or node.kind == "elite" or node.kind == "boss" then
        return fight(node, from)
    elseif node.kind == "rest" then
        Player.camp(qm.player)
        say("The company rests and binds its wounds.")
    elseif node.kind == "treasure" then
        openChest(node)
    elseif node.kind == "merchant" then
        openMerchant(node)
    elseif node.kind == "event" then
        playUnknown(node, from)
    end
end

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------

-- args: { player, run } to open, or { continue = true } to come back from a fight.
function qm.enter(self, args)
    loadFonts()
    args = args or {}
    if not args.continue then
        qm.player = args.player or Player.active
        qm.run = args.run or (qm.player and qm.player.questRun)
        qm.hooks = args.hooks -- the prologue's; nil on a posting
        qm.focus = 1
        qm.panel = nil
    end
    qm.confirmAbandon = false
    if qm.pendingMessage then
        say(qm.pendingMessage)
        qm.pendingMessage = nil
    end
    if not qm.run then return toCity() end
end

function qm.update(dt)
    if qm.panel and qm.panel.update then qm.panel:update(dt) end
    if qm.messageTimer > 0 then
        qm.messageTimer = qm.messageTimer - dt
        if qm.messageTimer <= 0 then qm.message = nil end
    end
end

local function drawParty()
    local party = Descent.party(qm.player.descentRun, qm.player)
    love.graphics.setFont(fonts.small)
    local y = 110
    for _, char in ipairs(party) do
        Theme.set(Theme.panel2)
        love.graphics.rectangle("fill", 24, y, 240, 58, Theme.R, Theme.R)
        Theme.set(Theme.frame)
        love.graphics.rectangle("line", 24, y, 240, 58, Theme.R, Theme.R)
        Theme.set(Theme.ink)
        love.graphics.print(char.name or char.id, 36, y + 6)
        local hp = char.stats and char.stats.health
        local cur, max = 0, 1
        if type(hp) == "table" then cur, max = hp.current or hp.max or 0, math.max(1, hp.max or 1) end
        Theme.set(Theme.slot)
        love.graphics.rectangle("fill", 36, y + 32, 216, 12, 2, 2)
        love.graphics.setColor(Colors.PARTY)
        love.graphics.rectangle("fill", 36, y + 32, 216 * math.max(0, math.min(1, cur / max)), 12, 2, 2)
        Theme.set(Theme.muted)
        love.graphics.printf(("%d / %d"):format(cur, max), 36, y + 30, 210, "right")
        y = y + 66
    end
end

local function drawLinks()
    local run = qm.run
    local onPath = {}
    local prev
    for _, id in ipairs(run.taken) do
        if prev then onPath[prev .. ">" .. id] = true end
        prev = id
    end
    for _, node in pairs(run.map.nodes) do
        local a = rectOf(node)
        for _, up in ipairs(node.links) do
            local b = rectOf(run.map.nodes[up])
            local walked = onPath[node.id .. ">" .. up]
            local next_ = (node.id == run.at)
            if walked then
                Theme.set(Theme.accentAmber)
                love.graphics.setLineWidth(4)
            elseif next_ then
                Theme.set(Theme.ink, 0.7)
                love.graphics.setLineWidth(2)
            else
                Theme.set(Theme.hairline)
                love.graphics.setLineWidth(2)
            end
            love.graphics.line(a.cx, a.y, b.cx, b.y + b.h)
        end
    end
    love.graphics.setLineWidth(1)
end

local function drawNodes()
    local run = qm.run
    local lit = {}
    for i, c in ipairs(targets()) do lit[c] = i end
    local done = {}
    for _, id in ipairs(run.taken) do done[id] = true end
    local mx, my = Scale.toGame(love.mouse.getPosition())
    for _, node in pairs(run.map.nodes) do
        local r = rectOf(node)
        local hot = InputMode.isMouse() and lit[node] and inside(r, mx, my)
        local focused = not InputMode.isMouse() and lit[node] == qm.focus
        local fill = Theme.panel
        if node.kind == "elite" then fill = { 0.36, 0.14, 0.13 }
        elseif node.kind == "boss" then fill = { 0.42, 0.20, 0.10 }
        elseif node.kind == "rest" then fill = { 0.14, 0.27, 0.18 } end
        local alpha = (lit[node] or done[node.id] or node.id == run.at) and 1 or 0.55
        Theme.set(fill, alpha)
        love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        if focused then
            Theme.set(Theme.cursor)
            love.graphics.setLineWidth(3)
        elseif node.id == run.at then
            Theme.set(Theme.accentAmber, hot and 1 or 0.85)
            love.graphics.setLineWidth(hot and 4 or 3)
        elseif hot or lit[node] then
            Theme.set(Theme.accentAmber, hot and 1 or 0.8)
            love.graphics.setLineWidth(2)
        else
            Theme.set(Theme.frame, alpha)
            love.graphics.setLineWidth(1)
        end
        love.graphics.rectangle("line", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
        love.graphics.setFont(fonts.node)
        Theme.set(Theme.ink, alpha)
        local label = LABEL[node.kind] or node.kind
        if node.kind == "boss" then label = QuestRun.boss(run).name end
        love.graphics.printf(Theme.ellipsize(label, fonts.node, r.w - 10), r.x, r.cy - fonts.node:getHeight() / 2,
            r.w, "center")
    end
end

function qm.draw()
    if not qm.run then return end
    local run, posting = qm.run, qm.run.posting
    Theme.drawMount(W, H)

    love.graphics.setFont(fonts.title)
    Theme.set(Theme.ink)
    love.graphics.print(posting.name or "Quest", 24, 22)
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.muted)
    love.graphics.print(("Tier %d"):format(run.tier), 24, 62)

    drawParty()
    drawLinks()
    drawNodes()

    -- The readout: what the focused / hovered node holds.
    local node = readNode()
    love.graphics.setFont(fonts.body)
    if node then
        local what = QuestRun.describe(run, node)
        local line = (LABEL[node.kind] or node.kind) .. (what and (": " .. what) or "")
        Theme.set(Theme.ink)
        love.graphics.printf(line, MAP_X, H - 48, MAP_W, "center")
    elseif #choices() > 0 then
        Theme.set(Theme.muted)
        love.graphics.printf("Pick the next node.", MAP_X, H - 48, MAP_W, "center")
    end
    if qm.message then
        Theme.set(Theme.accentAmber)
        love.graphics.printf(qm.message, MAP_X, 70, MAP_W, "center")
    end

    -- Abandon -- drawn only where it is legal (the prologue's leg has no way home but forward).
    local mx, my = Scale.toGame(love.mouse.getPosition())
    local hot = InputMode.isMouse() and inside(ABANDON, mx, my)
    if qm.hooks and qm.hooks.noAbandon then
        love.graphics.setColor(1, 1, 1)
        if qm.panel then qm.panel:draw() end
        return
    end
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", ABANDON.x, ABANDON.y, ABANDON.w, ABANDON.h, Theme.R, Theme.R)
    Theme.set(hot and Theme.accentAmber or Theme.frame)
    love.graphics.rectangle("line", ABANDON.x, ABANDON.y, ABANDON.w, ABANDON.h, Theme.R, Theme.R)
    love.graphics.setFont(fonts.button)
    Theme.set(Theme.ink)
    local label = qm.confirmAbandon and "Abandon? Press again" or "Abandon Quest"
    love.graphics.printf(label, ABANDON.x, ABANDON.y + ABANDON.h / 2 - fonts.button:getHeight() / 2,
        ABANDON.w, "center")
    love.graphics.setColor(1, 1, 1)
    if qm.panel then qm.panel:draw() end
end

local function pressAbandon()
    if qm.hooks and qm.hooks.noAbandon then return end
    if qm.confirmAbandon then return abandon() end
    qm.confirmAbandon = true
    say("The bag comes home, but nothing is paid and the trip does not count.")
end

function qm.mousemoved(x, y, dx, dy)
    if qm.panel and qm.panel.mousemoved then qm.panel:mousemoved(x, y, dx, dy) end
end

function qm.mousereleased(x, y, button)
    if qm.panel and qm.panel.mousereleased then qm.panel:mousereleased(x, y, button) end
end

function qm.wheelmoved(x, y)
    if qm.panel and qm.panel.wheelmoved then qm.panel:wheelmoved(x, y) end
end

function qm.mousepressed(x, y, button)
    if qm.panel then return qm.panel:mousepressed(x, y, button) end
    if button ~= 1 or not qm.run then return end
    if inside(ABANDON, x, y) then return pressAbandon() end
    qm.confirmAbandon = false
    local node = hoveredNode(x, y)
    if isTarget(node) then take(node) end
end

local function moveFocus(d)
    local n = #targets()
    if n == 0 then return end
    qm.focus = ((qm.focus - 1 + d) % n) + 1
end

function qm.keypressed(key)
    if qm.panel then return qm.panel:keypressed(key) end
    if not qm.run then return end
    if key == "left" or key == "a" or key == "up" or key == "w" then moveFocus(-1)
    elseif key == "right" or key == "d" or key == "down" or key == "s" then moveFocus(1)
    elseif key == "return" or key == "space" or key == "kpenter" then take(targets()[qm.focus])
    elseif key == "escape" then pressAbandon() end
end

function qm.gamepadpressed(joystick, button)
    if qm.panel then return qm.panel:gamepadpressed(joystick, button) end
    if not qm.run then return end
    if button == "dpleft" or button == "dpup" then moveFocus(-1)
    elseif button == "dpright" or button == "dpdown" then moveFocus(1)
    elseif button == "a" then take(targets()[qm.focus])
    elseif button == "b" then pressAbandon() end
end

-- Called as state:cursorKind(x, y) by main.lua, so the first argument is the state.
function qm.cursorKind(_, x, y)
    if qm.panel then return qm.panel.cursorKind and qm.panel:cursorKind(x, y) or "arrow" end
    if not qm.run then return "arrow" end
    if inside(ABANDON, x, y) and not (qm.hooks and qm.hooks.noAbandon) then return "hand" end
    local node = hoveredNode(x, y)
    if isTarget(node) then return "hand" end
    return "arrow"
end

return qm
