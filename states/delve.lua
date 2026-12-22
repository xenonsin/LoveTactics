-- THE CONDENSED RIFT'S SCREEN (models/delve.lua holds the rules). Two faces:
--
--   THE DOORS   two or three doors, each naming the room behind it, and a fight's who-and-how-many. Taking
--               one opens the room: a fight goes to states/battle.lua, untouched, and comes back here; a
--               chest, a merchant, a shrine or a camp opens its panel over this screen.
--   THE STAIR   after the guardian: the floor's level-ups, then Descend or Climb out. The only way home.
--
-- A PANEL (a chest, a merchant, a relic offer, the camp) is owned here as `dv.panel` and takes every
-- input while open, the way states/quest_map.lua hosts its own.
--
-- Three inputs (the project standard). Mouse: click a door or a button. Keyboard / pad: left and right
-- walk the targets, confirm takes the focused one.

local State = require("states")
local Scale = require("scale")
local Theme = require("ui.theme")
local Colors = require("ui.colors")
local InputMode = require("input_mode")
local Player = require("models.player")
local Descent = require("models.descent")
local Delve = require("models.delve")
local QuestRun = require("models.quest_run")
local Relic = require("models.relic")
local Stop = require("models.stop")

local dv = {}

local W, H = Scale.WIDTH, Scale.HEIGHT
local DOOR_W, DOOR_H, DOOR_GAP = 250, 300, 36
local DOOR_Y = 200
local BUTTON_W, BUTTON_H = 320, 52

local ACCENT = {
    fight = { 0.78, 0.40, 0.32 }, elite = { 0.86, 0.30, 0.24 }, boss = { 0.92, 0.55, 0.22 },
    treasure = { 0.86, 0.72, 0.36 }, merchant = { 0.52, 0.74, 0.86 }, shrine = { 0.72, 0.56, 0.88 },
    rest = { 0.46, 0.80, 0.58 }, event = { 0.80, 0.80, 0.80 }, companion = { 0.94, 0.84, 0.60 },
}

dv.player, dv.panel = nil, nil
dv.focus = 1
dv.message, dv.messageTimer = nil, 0

local fonts
local function loadFonts()
    if fonts then return end
    fonts = { title = Theme.display(30), door = Theme.display(30), body = Theme.body(17),
        small = Theme.body(15), button = Theme.display(20) }
end

local function say(text) dv.message, dv.messageTimer = text, 4 end
local function inside(r, x, y) return r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

local function run() return (Delve.current(dv.player)) end

local function save() Player.save() end

local function toCity()
    save()
    Player.active = dv.player
    dv.panel = nil
    State.switch(require("states.hub"))
end

local function back() State.switch(dv, { continue = true }) end

-- ---------------------------------------------------------------------------
-- What the screen can be pressed on
-- ---------------------------------------------------------------------------

-- The room the company still stands in, when something in it is still open.
local function openRoom()
    local r = run()
    local node = r and r.room
    if not node then return nil end
    local kind = node.kind == "event" and node.as or node.kind
    if kind == "treasure" and node.loot and #node.loot > 0 and node.chest ~= "mimic" then return node, kind end
    if kind == "merchant" and node.stock then
        for _, s in ipairs(node.stock) do if not s.bought then return node, kind end end
    end
    if kind == "rest" and not node.done then return node, kind end
    return nil
end

-- Every target on screen, in focus order: the doors (or the stair's buttons), then the open room.
local function targets()
    local r = run()
    local list = {}
    if not r then return list end
    if r.atStair then
        local crown = Delve.isCrown(r.floor)
        local x = W / 2 - BUTTON_W / 2
        if not crown then
            list[#list + 1] = { kind = "descend", rect = { x = x, y = 470, w = BUTTON_W, h = BUTTON_H },
                label = "Descend to floor " .. (r.floor + 1) }
        end
        list[#list + 1] = { kind = "climb", rect = { x = x, y = crown and 470 or 536, w = BUTTON_W, h = BUTTON_H },
            label = crown and "Climb out, the Crown broken" or "Climb out" }
        return list
    end
    local doors = Delve.doors(r)
    local total = #doors * DOOR_W + (#doors - 1) * DOOR_GAP
    local x0 = W / 2 - total / 2 + 60
    for i, node in ipairs(doors) do
        list[#list + 1] = { kind = "door", index = i, node = node,
            rect = { x = x0 + (i - 1) * (DOOR_W + DOOR_GAP), y = DOOR_Y, w = DOOR_W, h = DOOR_H } }
    end
    local room, roomKind = openRoom()
    if room then
        local label = ({ treasure = "Back to the chest", merchant = "Back to the merchant",
            rest = "Back to the camp" })[roomKind]
        list[#list + 1] = { kind = "room", node = room, roomKind = roomKind, label = label,
            rect = { x = W / 2 - BUTTON_W / 2 + 60, y = DOOR_Y + DOOR_H + 40, w = BUTTON_W, h = 46 } }
    end
    return list
end

local function targetAt(x, y)
    for i, t in ipairs(targets()) do
        if inside(t.rect, x, y) then return t, i end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Relics
-- ---------------------------------------------------------------------------

local function relicState() return Relic.stateOf(dv.player.descentRun) end

-- The waiting offer (an elite's one, or the guardian's three), opened as a panel. `after` runs once it is
-- answered.
local function openRelicOffer(after)
    local state = relicState()
    local offer = state and state.offer
    if not (offer and offer.ids and #offer.ids > 0) then if after then after() end return end
    local function answer(id)
        local _, n = Relic.answerOffer(state, id)
        if id then
            local name = (Relic.info(id) or {}).name or id
            say((n and n > 1) and ("Relic deepened: " .. name .. "  x" .. n) or ("Relic taken: " .. name))
        end
        dv.panel = nil
        save()
        if after then after() end
    end
    local function row(id) return { id = id, info = Relic.info(id), held = Relic.count(state, id) } end
    if offer.source == "elite" then
        dv.panel = require("ui.panels.relic_reveal").new({
            title = "Relic Found",
            relic = row(offer.ids[1]),
            onTake = function() answer(offer.ids[1]) end,
            onLeave = function() answer(nil) end,
        })
        return
    end
    local rows = {}
    for _, id in ipairs(offer.ids) do rows[#rows + 1] = row(id) end
    local price = Relic.rerollPrice(offer)
    dv.panel = require("ui.panels.relic_offer").new({
        title = "Choose a Relic",
        prompt = "Take one, or skip. Relics last until you leave the rift.",
        leaveLabel = "Skip",
        offer = rows,
        onTake = function(entry) answer(entry.id) end,
        onLeave = function() answer(nil) end,
        reroll = price and {
            price = price,
            enabled = (dv.player.gold or 0) >= price,
            onReroll = function()
                if Relic.rerollOffer(state, dv.player, dv.player.descentRun.seed) then
                    save()
                    openRelicOffer(after)
                end
            end,
        } or nil,
    })
end

-- ---------------------------------------------------------------------------
-- Rooms
-- ---------------------------------------------------------------------------

local openChest, openMerchant

-- A FIGHT in the room. `as` overrides the node's kind for the battle (a sprung mimic fights as an elite).
local function fight(node, as)
    local r, player = run(), dv.player
    local battleNode = node
    if as then battleNode = { id = node.id, kind = as, enc = node.enc } end
    local guardian = node.kind == "boss"
    local BossLines = require("models.boss_lines")
    local opts = Delve.battleOpts(r, battleNode, player, {
        onWin = function(spoils)
            local Battle = require("states.battle")
            Delve.won(player, r, spoils, Battle.fallen)
            require("models.injury").inflict(player, Battle.fallen or {})
            if guardian then
                local crown = Delve.guardianDown(player, r)
                save()
                if crown then dv.pendingMessage = "The Hollow Crown is broken." end
                return back()
            end
            if node.kind == "companion" then
                local Quest = require("models.quest")
                local q = Quest.defs[node.quest or ""]
                if q then
                    player.completedQuests = player.completedQuests or {}
                    player.completedQuests[q.id or node.quest] = true
                    if q.rewardCharacter then Player.recruit(player, q.rewardCharacter) end
                end
                Delve.clearRoom(r)
                r.room = nil
                save()
                local Conversation = require("models.conversation")
                if q and q.outro and Conversation.defs[q.outro] then
                    return Conversation.play(q.outro, back)
                end
                return back()
            end
            Delve.clearRoom(r)
            r.room = nil
            if battleNode.kind == "elite" then
                Delve.eliteRelic(player, r, node)
                dv.pendingOffer = true
            end
            save()
            back()
        end,
        onLoss = function()
            local Battle = require("states.battle")
            if Battle.routed then
                -- Still standing: the company backs out to the doors it came through, the fallen down and
                -- injured, and what stood in the room is rolled again.
                require("models.injury").inflict(player, Battle.fallen or {})
                Delve.markDowned(r, Battle.fallen)
                node.enc = nil
                r.doors = r.lastDoors
                r.room = nil
                dv.pendingMessage = "The company falls back."
                save()
                return back()
            end
            if guardian then BossLines.note(player, BossLines.idFor(r), "killedYou") end
            Delve.wipe(player, r, Battle.fallen)
            toCity()
        end,
    })
    if not opts then say("Nothing stands here.") return end
    if guardian then
        opts.opening = BossLines.opening(player, r, opts.party)
    end
    State.switch(require("states.battle"), opts)
end

openChest = function(node)
    local r, player = run(), dv.player
    local view = Delve.view(r)
    local loot = QuestRun.treasureFor(view, node, player)
    local kind = Delve.chestKind(r, node)
    if kind == "mimic" and not node.sprung then
        node.sprung = true
        local Mimic = require("models.mimic")
        node.enc = Mimic.spring({ tier = Delve.tierOf(r.floor) }, loot)
        node.enc.composition = { Mimic.BODY }
        node.loot = {}
        say("The chest has teeth.")
        return fight(node, "elite")
    end
    if kind == "trapped" and not node.sprung then
        node.sprung = true
        for _, char in ipairs(Delve.party(r, player)) do
            local hp = char.stats and char.stats.health
            if type(hp) == "table" then
                local bite = math.max(1, math.floor((hp.max or 0) * Delve.TRAP_SHARE))
                hp.current = math.max(1, (hp.current or hp.max or 1) - bite)
            end
        end
        say("A needle in the lock. Everyone bleeds a little.")
        save()
    end
    if #loot == 0 then say("The chest is empty.") return end
    local floorLevel = QuestRun.ctx(view).quest.floorLevel
    dv.panel = require("ui.panels.loot_reveal").new({
        encounter = { name = "Treasure" },
        loot = loot,
        sealed = {},
        onCollect = function()
            local Spoils = require("models.spoils")
            for _, id in ipairs(loot) do Player.grantItem(player, id, Spoils.foundLevel(floorLevel)) end
            node.loot = {}
            dv.panel = nil
            save()
        end,
        onCancel = function() dv.panel = nil end,
    })
end

openMerchant = function(node)
    local r, player = run(), dv.player
    local Item = require("models.item")
    local Spoils = require("models.spoils")
    local view = Delve.view(r)
    QuestRun.merchantFor(view, node)
    if not node.relicStocked then
        node.relicStocked = true
        local enc = { stock = node.stock }
        local sin = Delve.sin(r)
        Relic.stockMerchant(enc, { depth = Delve.tierOf(r.floor), sin = sin and sin.id },
            Relic.tripOf(player), Spoils.askingPrice)
        node.stock = enc.stock
    end
    local state = relicState()
    local rows = {}
    for _, s in ipairs(node.stock or {}) do
        if s.relic then
            local info = Relic.info(s.id)
            if info then
                info.id = s.id
                rows[#rows + 1] = { id = s.id, relic = info, price = s.price, bought = s.bought,
                    held = Relic.count(state, s.id), src = s }
            end
        elseif Item.defs[s.id] then
            rows[#rows + 1] = { id = s.id, price = s.price, bought = s.bought, src = s }
        end
    end
    if #rows == 0 then say("The merchant has nothing left.") return end
    dv.panel = require("ui.panels.merchant").new({
        title = "Merchant",
        stock = rows,
        gold = function() return player.gold or 0 end,
        unit = "gold",
        suffix = "g",
        heldLine = function(entry) return Stop.heldLine(player, entry) end,
        onBuy = function(entry)
            if not Player.spendGold(player, entry.price) then return false end
            if entry.relic then
                local _, n = Relic.grant(state, entry.id)
                local name = entry.relic.name or entry.id
                say((n and n > 1) and ("Relic deepened: " .. name .. "  x" .. n) or ("Relic bought: " .. name))
            else
                Player.grantItem(player, entry.id)
                say("Bought: " .. ((entry.item and entry.item.name) or entry.id))
            end
            if entry.src then entry.src.bought = true end
            save()
            return true
        end,
        onClose = function() dv.panel = nil; save() end,
    })
end

-- THE SHRINE: the Altar (pay gold, take a relic you did not see) or the Weeping Stone (a rare relic for a
-- cut to every maximum health, given back when the run ends).
local function openShrine(node)
    local r, player = run(), dv.player
    local state = relicState()
    local sin = Delve.sin(r)
    local ctx = { depth = Delve.tierOf(r.floor), sin = sin and sin.id }
    local RelicReveal = require("ui.panels.relic_reveal")
    if Delve.shrineKind(r, node) == "altar" then
        node.relic = node.relic or Relic.roll(Relic.pool(ctx))
        local id = node.relic
        if not id then say("The altar is cold.") return end
        local price = Delve.altarPrice(r)
        dv.panel = RelicReveal.new({
            title = "Sin's Altar",
            relic = { id = id, info = Relic.info(id), held = Relic.count(state, id) },
            priceLabel = "Offering: " .. price .. " gold",
            canPay = (player.gold or 0) >= price,
            onTake = function()
                if not Player.spendGold(player, price) then return end
                local _, n = Relic.grant(state, id)
                say("The altar takes " .. price .. "g and gives: " .. (Relic.info(id).name or id)
                    .. ((n and n > 1) and ("  x" .. n) or ""))
                node.done = true
                dv.panel = nil
                save()
            end,
            onLeave = function() dv.panel = nil end,
        })
        return
    end
    node.relic = node.relic or Relic.slate({ depth = ctx.depth, tier = "rare", sin = ctx.sin }, 1)[1]
    local id = node.relic
    if not id then say("The stone is dry.") return end
    local toll = Relic.stoneToll(player.roster or {})
    dv.panel = RelicReveal.new({
        title = "The Weeping Stone",
        relic = { id = id, info = Relic.info(id), held = Relic.count(state, id) },
        priceLabel = "Offering: " .. math.floor(Relic.STONE_SHARE * 100)
            .. "% of every maximum health, until you leave the rift",
        canPay = #toll > 0,
        onTake = function()
            Relic.payStone(state, toll)
            local _, n = Relic.grant(state, id)
            say("The stone takes its due: " .. (Relic.info(id).name or id) .. ((n and n > 1) and ("  x" .. n) or ""))
            node.done = true
            dv.panel = nil
            save()
        end,
        onLeave = function() dv.panel = nil end,
    })
end

-- THE CAMP: the half heal, and the one place mid-floor to change the build (Re-equip, Potions). The
-- fallen stand back up on arrival.
local function openCamp(node)
    local r, player = run(), dv.player
    Delve.standUp(r)
    local forecast, anyMissing = Player.campForecast(player)
    local function reopen() dv.panel = nil; openCamp(node) end
    dv.panel = require("ui.panels.rest_choice").new({
        title = "Make Camp",
        forecast = (anyMissing and not node.healed) and forecast or nil,
        onHeal = (anyMissing and not node.healed) and function()
            Player.camp(player)
            node.healed = true
            say("The company rests and binds its wounds.")
            dv.panel = nil
            save()
        end or nil,
        onEquip = function()
            dv.panel = require("ui.panels.party").new({
                player = player,
                party = Descent.party(player.descentRun, player),
                pool = "pack",
                tactics = Descent.tacticsUnlocked(player),
                classes = Descent.classesUnlocked(player),
                onClose = reopen,
            })
        end,
        onPotions = function()
            dv.panel = require("ui.panels.consumables").new({
                player = player,
                party = Descent.party(player.descentRun, player),
                stash = false,
                onClose = reopen,
            })
        end,
        onClose = function() dv.panel = nil; save() end,
    })
end

local function playEvent(node)
    local r = run()
    local view = Delve.view(r)
    local as = QuestRun.unknownAs(view, node)
    if as == "fight" then return fight(node) end
    Delve.clearRoom(r)
    save()
    if as == "scene" then
        local event = QuestRun.eventFor(view, node)
        if event and event.conversation then require("models.conversation").play(event.conversation, function() end) end
    elseif as == "treasure" then
        openChest(node)
    elseif as == "merchant" then
        openMerchant(node)
    end
end

local function takeDoor(i)
    local r = run()
    r.lastDoors = r.doors
    local node = Delve.enter(r, i)
    if not node then return end
    dv.focus = 1
    local k = node.kind
    if k == "fight" or k == "elite" or k == "boss" or k == "companion" then return fight(node) end
    if k == "event" then return playEvent(node) end
    -- Every other room is spent the moment it is entered; what it holds stays open until the next door.
    Delve.clearRoom(r)
    save()
    if k == "treasure" then return openChest(node) end
    if k == "merchant" then return openMerchant(node) end
    if k == "shrine" then return openShrine(node) end
    if k == "rest" then return openCamp(node) end
end

local function press(t)
    if not t then return end
    local r = run()
    if t.kind == "door" then return takeDoor(t.index) end
    if t.kind == "room" then
        if t.roomKind == "treasure" then return openChest(t.node) end
        if t.roomKind == "merchant" then return openMerchant(t.node) end
        if t.roomKind == "rest" then return openCamp(t.node) end
    end
    if t.kind == "descend" then
        Delve.descend(dv.player, r)
        dv.focus = 1
        save()
        say(("Floor %d."):format(r.floor))
        return
    end
    if t.kind == "climb" then
        Delve.climbOut(dv.player, r, Delve.isCrown(r.floor))
        return toCity()
    end
end

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------

function dv.enter(self, args)
    loadFonts()
    args = args or {}
    if not args.continue then
        dv.player = args.player or Player.active
        dv.panel = nil
        dv.focus = 1
    end
    if not run() then return toCity() end
    if dv.pendingMessage then say(dv.pendingMessage) dv.pendingMessage = nil end
    -- What the relics and the gear did on the last win (Delve.won), said once.
    local r = run()
    if r.notes and #r.notes > 0 then
        say(table.concat(r.notes, "  "))
        r.notes = nil
    end
    -- An offer waiting (an elite's relic, the guardian's three) opens on the way back from the fight, and
    -- on a resume.
    local state = relicState()
    if state and state.offer then openRelicOffer() end
    dv.pendingOffer = nil
end

function dv.update(dt)
    if dv.panel and dv.panel.update then dv.panel:update(dt) end
    if dv.messageTimer > 0 then
        dv.messageTimer = dv.messageTimer - dt
        if dv.messageTimer <= 0 then dv.message = nil end
    end
end

local function drawParty(r)
    local party = Descent.party(dv.player.descentRun, dv.player)
    love.graphics.setFont(fonts.small)
    local y = 130
    for _, char in ipairs(party) do
        local down = r.downed and char.id and r.downed[char.id]
        Theme.set(Theme.panel2)
        love.graphics.rectangle("fill", 24, y, 240, 58, Theme.R, Theme.R)
        Theme.set(Theme.frame)
        love.graphics.rectangle("line", 24, y, 240, 58, Theme.R, Theme.R)
        Theme.set(down and Theme.muted or Theme.ink)
        love.graphics.print((char.name or char.id) .. (down and "  (down)" or ""), 36, y + 6)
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
    -- The relics the company carries, under the party.
    local held = Relic.held(relicState())
    if #held > 0 then
        Theme.set(Theme.muted)
        love.graphics.print("Relics", 24, y + 8)
        Theme.set(Theme.ink)
        local ry = y + 30
        for _, e in ipairs(held) do
            local name = (Relic.info(e.id) or {}).name or e.id
            love.graphics.print(name .. ((e.count or 1) > 1 and ("  x" .. e.count) or ""), 24, ry)
            ry = ry + 20
            if ry > H - 40 then break end
        end
    end
end

-- The floor track: eight pips for the run, and six for this floor (five rooms and the guardian).
local function drawTrack(r)
    local x, y = W - 24 - 8 * 22, 30
    for f = 1, Delve.FLOORS do
        if f < r.floor then Theme.set(Theme.accentAmber)
        elseif f == r.floor then Theme.set(Theme.ink)
        else Theme.set(Theme.frame) end
        love.graphics.rectangle(f <= r.floor and "fill" or "line", x + (f - 1) * 22, y, 16, 16, 3, 3)
    end
    local steps = Delve.ROOMS + 1
    x = W - 24 - steps * 22
    for s = 1, steps do
        local done = r.atStair or s <= (r.step or 0)
        Theme.set(done and Theme.accentAmber or Theme.frame)
        love.graphics.circle(done and "fill" or "line", x + (s - 1) * 22 + 8, y + 36, 6)
    end
end

local function drawButton(t, hot, focused)
    local b = t.rect
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
    Theme.set(focused and Theme.cursor or (hot and Theme.accentAmber or Theme.frame))
    love.graphics.setLineWidth(focused and 3 or 2)
    love.graphics.rectangle("line", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
    love.graphics.setLineWidth(1)
    love.graphics.setFont(fonts.button)
    Theme.set(Theme.ink)
    love.graphics.printf(t.label, b.x, b.y + b.h / 2 - fonts.button:getHeight() / 2, b.w, "center")
end

local function drawDoor(t, hot, focused)
    local r, b = run(), t.rect
    local node = t.node
    local accent = ACCENT[node.kind] or { 0.8, 0.8, 0.8 }
    -- An arch: a rectangle with a round top.
    local rad = b.w / 2
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", b.x, b.y + rad, b.w, b.h - rad)
    love.graphics.arc("fill", b.x + rad, b.y + rad, rad, math.pi, 2 * math.pi)
    love.graphics.setColor(accent[1], accent[2], accent[3], hot and 1 or 0.85)
    love.graphics.setLineWidth(focused and 5 or (hot and 4 or 2))
    love.graphics.line(b.x, b.y + b.h, b.x, b.y + rad)
    love.graphics.arc("line", "open", b.x + rad, b.y + rad, rad, math.pi, 2 * math.pi)
    love.graphics.line(b.x + b.w, b.y + rad, b.x + b.w, b.y + b.h)
    love.graphics.line(b.x, b.y + b.h, b.x + b.w, b.y + b.h)
    if focused then
        Theme.set(Theme.cursor)
        love.graphics.setLineWidth(3)
        love.graphics.rectangle("line", b.x - 8, b.y - 8, b.w + 16, b.h + 16, Theme.R, Theme.R)
    end
    love.graphics.setLineWidth(1)
    local label, detail = Delve.describe(r, node)
    love.graphics.setFont(fonts.door)
    love.graphics.setColor(accent[1], accent[2], accent[3], 1)
    love.graphics.printf(label, b.x, b.y + rad + 20, b.w, "center")
    if detail then
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.ink)
        love.graphics.printf(detail, b.x + 14, b.y + rad + 70, b.w - 28, "center")
    end
end

function dv.draw()
    local r = run()
    if not r then return end
    Theme.drawMount(W, H)
    local sin = Delve.sin(r)
    love.graphics.setFont(fonts.title)
    Theme.set(Theme.ink)
    local place = Delve.isCrown(r.floor) and "The Hollow Crown" or ((sin and sin.name) or "The Rift")
    love.graphics.print(("Floor %d · %s"):format(r.floor, place), 24, 22)
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.muted)
    love.graphics.print(("Gold %d    Bag %d"):format(dv.player.gold or 0, Descent.carried(dv.player)), 24, 64)
    drawTrack(r)
    drawParty(r)

    local mx, my = Scale.toGame(love.mouse.getPosition())
    local list = targets()
    if r.atStair then
        love.graphics.setFont(fonts.title)
        Theme.set(Theme.ink)
        local crown = Delve.isCrown(r.floor)
        love.graphics.printf(crown and "The Hollow Crown is broken" or ("Floor %d cleared"):format(r.floor),
            300, 170, W - 340, "center")
        love.graphics.setFont(fonts.body)
        local y = 230
        if #(r.levelUps or {}) > 0 then
            Theme.set(Theme.accentAmber)
            for _, line in ipairs(r.levelUps) do
                love.graphics.printf(line, 300, y, W - 340, "center")
                y = y + 24
            end
        end
        Theme.set(Theme.muted)
        love.graphics.printf(crown and "There is nothing below. Take the haul home."
            or "Go deeper with what you carry, or climb out and bank it.", 300, math.max(y + 16, 400), W - 340, "center")
    else
        Theme.set(Theme.muted)
        love.graphics.setFont(fonts.body)
        local prompt = Delve.atGuardian(r) and "The guardian's door." or "Choose a door."
        love.graphics.printf(prompt, 300, DOOR_Y - 50, W - 340, "center")
    end
    for i, t in ipairs(list) do
        local hot = InputMode.isMouse() and inside(t.rect, mx, my)
        local focused = not InputMode.isMouse() and dv.focus == i
        if t.kind == "door" then drawDoor(t, hot, focused) else drawButton(t, hot, focused) end
    end
    if dv.message then
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.accentAmber)
        love.graphics.printf(dv.message, 300, H - 50, W - 340, "center")
    end
    love.graphics.setColor(1, 1, 1)
    if dv.panel then dv.panel:draw() end
end

function dv.mousemoved(x, y, dx, dy)
    if dv.panel and dv.panel.mousemoved then dv.panel:mousemoved(x, y, dx, dy) end
end

function dv.mousereleased(x, y, button)
    if dv.panel and dv.panel.mousereleased then dv.panel:mousereleased(x, y, button) end
end

function dv.wheelmoved(x, y)
    if dv.panel and dv.panel.wheelmoved then dv.panel:wheelmoved(x, y) end
end

function dv.textinput(t)
    if dv.panel and dv.panel.textinput then dv.panel:textinput(t) end
end

function dv.mousepressed(x, y, button)
    if dv.panel then return dv.panel:mousepressed(x, y, button) end
    if button ~= 1 or not run() then return end
    press(targetAt(x, y))
end

local function moveFocus(d)
    local n = #targets()
    if n == 0 then return end
    dv.focus = ((dv.focus - 1 + d) % n) + 1
end

function dv.keypressed(key)
    if dv.panel then return dv.panel:keypressed(key) end
    if not run() then return end
    if key == "left" or key == "a" or key == "up" or key == "w" then moveFocus(-1)
    elseif key == "right" or key == "d" or key == "down" or key == "s" then moveFocus(1)
    elseif key == "return" or key == "space" or key == "kpenter" then press(targets()[dv.focus]) end
end

function dv.gamepadpressed(joystick, button)
    if dv.panel then return dv.panel:gamepadpressed(joystick, button) end
    if not run() then return end
    if button == "dpleft" or button == "dpup" then moveFocus(-1)
    elseif button == "dpright" or button == "dpdown" then moveFocus(1)
    elseif button == "a" then press(targets()[dv.focus]) end
end

function dv.cursorKind(_, x, y)
    if dv.panel then return dv.panel.cursorKind and dv.panel:cursorKind(x, y) or "arrow" end
    if not run() then return "arrow" end
    return targetAt(x, y) and "hand" or "arrow"
end

return dv
