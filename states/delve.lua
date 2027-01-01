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
-- ACT 0 PLAYS HERE TOO (states/prologue.lua's runDoors, docs/rift.md "Act 0"). `dv.act0` holds its
-- authored floor (Delve.authored) and the prologue's hooks; with it set the screen opens no rift run,
-- deals no relics, retries a lost fight, heals in full at the Camp, keeps a Party button up between
-- rooms (the author: "make sure you can still edit your party members inventory in between
-- encounters"), and shows the stair with Descend shut.
--
-- THE SCREEN'S FRAME (the author's mock, 2026-12-24): a top bar (the system menu top-left, the floor, the
-- track, gold and the RELICS -- no bag count: "remove the bag, move loadout to the bottom and relics to the
-- top"), the run's terms under it (the carried quests' burdens and boons, models/rift_quest.lua), the
-- doors, and along the foot the company with a LOADOUT button. Loadout opens the grids against the bag at
-- any point between rooms ("change loadout any point between rooms"), which is why the camp has no
-- Re-equip of its own any more.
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
local RiftQuest = require("models.rift_quest")
local VendorIcons = require("ui.vendor_icons")
-- THE FREE-ROAM FLOOR (2026-12-29): a run with `field` on it is walked, not picked by doors.
local FieldRun = require("models.field_run")
local FieldView = require("ui.field_view")
local Walk = require("models.field_walk")

local dv = {}

local W, H = Scale.WIDTH, Scale.HEIGHT
local DOOR_W, DOOR_H, DOOR_GAP = 280, 360, 28
local DOOR_Y = 172
local BUTTON_W, BUTTON_H = 340, 56
-- The frame: the top bar, the terms line under it, and the tray along the foot.
local MENU_BUTTON = { x = 24, y = 12, w = 72, h = 72 }
local TERMS_Y = 94
local Tray = require("ui.tray") -- the company along the foot, shared with the city and the counters
local TRAY_Y, TRAY_H = H - Tray.H, Tray.H
local RELICS_W = 160
-- The run's terms read by colour, as on the Gate's board: a burden warm, a boon cool, the errand gold.
local BURDEN = { 0.878, 0.447, 0.310 }
local BOON = { 0.435, 0.596, 0.835 }
local ERRAND_FILL = { 0.122, 0.114, 0.090 }

local ACCENT = {
    fight = { 0.78, 0.40, 0.32 }, elite = { 0.86, 0.30, 0.24 }, boss = { 0.92, 0.55, 0.22 },
    treasure = { 0.86, 0.72, 0.36 }, merchant = { 0.52, 0.74, 0.86 }, shrine = { 0.72, 0.56, 0.88 },
    rest = { 0.46, 0.80, 0.58 }, event = { 0.80, 0.80, 0.80 }, companion = { 0.94, 0.84, 0.60 },
}

dv.player, dv.panel = nil, nil
dv.focus = nil
dv.message, dv.messageTimer = nil, 0

local fonts
local function loadFonts()
    if fonts then return end
    fonts = { title = Theme.display(30), door = Theme.display(30), body = Theme.body(20),
        small = Theme.body(18), button = Theme.display(24) }
end

local function say(text) dv.message, dv.messageTimer = text, 4 end
local function inside(r, x, y) return r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

local function run()
    if dv.act0 then return dv.act0.run end
    return (Delve.current(dv.player))
end

-- Walked rather than door-picked: the rift's run with a field seated on it (models/field_run.lua), and
-- Act 0's authored map until its Champion falls (its stair is the door screen's, Descend shut).
local function fieldOn(r)
    r = r or run()
    return r ~= nil and r.field ~= nil and not (dv.act0 and r.atStair)
end

local function save()
    local r = run()
    if fieldOn(r) then FieldRun.store(r) end
    Player.save()
end

-- The relics button sits at the top bar's right edge, left of nothing; the gold reads beside it.
local function relicsRect() return { x = W - 24 - RELICS_W, y = 22, w = RELICS_W, h = 52 } end

-- Loadout is up whenever the company stands between rooms: always in the rift, and in Act 0 from the
-- first chest on (nothing to change before it).
local function loadoutOpen(r)
    if not r then return false end
    if dv.act0 then return (r.step or 0) >= 1 end
    return true
end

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
    -- The frame's own buttons come first, so the cursor starts on the doors only after a move: the system
    -- menu (the rift's; Act 0 returns through the prologue, not the title) and the relics.
    if not dv.act0 then
        list[#list + 1] = { kind = "menu", rect = MENU_BUTTON }
        list[#list + 1] = { kind = "relics", rect = relicsRect() }
    end
    if dv.tray then dv.tray.right = loadoutOpen(r) and "Loadout" or nil end
    if loadoutOpen(r) and dv.tray and dv.tray:rightRect() then
        list[#list + 1] = { kind = "loadout", label = "Loadout", rect = dv.tray:rightRect() }
    end
    -- On a field the ground is the screen: only the frame's buttons are targets.
    if fieldOn(r) then return list end
    if r.atStair then
        local crown = Delve.isCrown(r.floor)
        local x = W / 2 - BUTTON_W / 2
        if dv.act0 then
            -- Act 0's stair: the way down is there and shut; up is the only way.
            list[#list + 1] = { kind = "descend", shut = true, rect = { x = x, y = 452, w = BUTTON_W, h = BUTTON_H },
                label = "Descend" }
            list[#list + 1] = { kind = "climb", rect = { x = x, y = 516, w = BUTTON_W, h = BUTTON_H },
                label = "Climb out" }
            return list
        end
        if not crown then
            list[#list + 1] = { kind = "descend", rect = { x = x, y = 452, w = BUTTON_W, h = BUTTON_H },
                label = "Descend to floor " .. (r.floor + 1) }
        end
        list[#list + 1] = { kind = "climb", rect = { x = x, y = crown and 452 or 516, w = BUTTON_W, h = BUTTON_H },
            label = crown and "Climb out, the Crown broken" or "Climb out" }
        return list
    end
    local doors = Delve.doors(r)
    local total = #doors * DOOR_W + (#doors - 1) * DOOR_GAP
    local x0 = W / 2 - total / 2
    for i, node in ipairs(doors) do
        list[#list + 1] = { kind = "door", index = i, node = node,
            rect = { x = x0 + (i - 1) * (DOOR_W + DOOR_GAP), y = DOOR_Y, w = DOOR_W, h = DOOR_H } }
    end
    local room, roomKind = openRoom()
    if room then
        local label = ({ treasure = "Back to the chest", merchant = "Back to the merchant",
            rest = "Back to the camp" })[roomKind]
        list[#list + 1] = { kind = "room", node = room, roomKind = roomKind, label = label,
            rect = { x = W / 2 - BUTTON_W / 2, y = DOOR_Y + DOOR_H + 8, w = BUTTON_W, h = 48 } }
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

local function relicState()
    if dv.act0 then return nil end
    return Relic.stateOf(dv.player.descentRun)
end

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

-- THE ENGINE PICK waiting on the run (models/engine_offer.lua: floor one's first elite, its chest row and
-- its guardian), opened as a panel. `after` runs once it is answered.
local function openEnginePick(after)
    local r = run()
    local offer = r and r.engineOffer
    if dv.act0 or not offer then if after then after() end return end
    local EngineOffer = require("models.engine_offer")
    local bodies = {}
    for _, b in ipairs(offer.bodies) do
        local char
        for _, c in ipairs(dv.player.roster or {}) do if c.id == b.id then char = c end end
        if char then bodies[#bodies + 1] = { char = char, ids = b.ids } end
    end
    dv.panel = require("ui.panels.engine_pick").new({
        bodies = bodies,
        onTake = function(picks)
            local n = EngineOffer.answer(r, dv.player, picks)
            say(n > 0 and (n == 1 and "One engine piece taken." or (n .. " engine pieces taken.")) or "No engine piece taken.")
            dv.panel = nil
            save()
            if after then after() end
        end,
    })
end

-- ---------------------------------------------------------------------------
-- Rooms
-- ---------------------------------------------------------------------------

local openChest, openMerchant

-- AN ACT 0 FIGHT: the spoils into the bag, the fallen injured (the Champion's felling of Rowan is what
-- puts the Ward on the map), and back to the doors; the Champion raises the shut stair. A loss is the
-- prologue's to handle (`hooks.battle` swaps the defeat panel for Try Again).
local function act0Fight(node)
    local r, player, hooks = run(), dv.player, dv.act0.hooks or {}
    local guardian = node.kind == "boss"
    local opts = Delve.battleOpts(r, node, player, {
        onWin = function(spoils)
            QuestRun.grant(player, Delve.view(r), spoils)
            require("models.injury").inflict(player, require("states.battle").fallen or {})
            r.room = nil
            if r.field then FieldRun.won(r, node) end
            if guardian then
                r.atStair, r.doors = true, nil
                if hooks.onBossWin then hooks.onBossWin() end
                dv.pendingScene = hooks.stairScene
            else
                Delve.clearRoom(r)
            end
            return back()
        end,
    })
    if not opts then say("Nothing stands here.") return end
    if hooks.battle then hooks.battle(opts, node) end
    State.switch(require("states.battle"), opts)
end

-- A FIGHT in the room. `as` overrides the node's kind for the battle (a sprung mimic fights as an elite).
local function fight(node, as)
    if dv.act0 then return act0Fight(node) end
    local r, player = run(), dv.player
    local battleNode = node
    if as then battleNode = { id = node.id, kind = as, enc = node.enc } end
    local guardian = node.kind == "boss"
    local BossLines = require("models.boss_lines")
    local opts = Delve.battleOpts(r, battleNode, player, {
        onWin = function(spoils)
            local Battle = require("states.battle")
            Delve.won(player, r, spoils, Battle.fallen, Battle.lastTally)
            require("models.injury").inflict(player, Battle.fallen or {})
            if fieldOn(r) then
                -- A FIELD'S FIGHT: the roamer leaves, the spot is spent, the walk resumes where it stood.
                FieldRun.won(r, node)
                if guardian then
                    local crown = FieldRun.bossDown(player, r)
                    dv.pendingMessage = crown and "The Hollow Crown is broken."
                        or "The stair down stands open in the lair."
                elseif node.kind == "companion" then
                    local Quest = require("models.quest")
                    local q = Quest.defs[node.quest or ""]
                    if q then
                        player.completedQuests = player.completedQuests or {}
                        player.completedQuests[q.id or node.quest] = true
                        if q.rewardCharacter then Player.recruit(player, q.rewardCharacter) end
                    end
                elseif battleNode.kind == "elite" then
                    Delve.eliteRelic(player, r, node)
                    require("models.engine_offer").deal(r, player, "elite")
                    dv.pendingOffer = true
                end
                r.room = nil
                save()
                return back()
            end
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
                -- Floor one's first elite is its first engine moment (opened after the relic, on the way back).
                require("models.engine_offer").deal(r, player, "elite")
                dv.pendingOffer = true
            end
            save()
            back()
        end,
        onLoss = function()
            local Battle = require("states.battle")
            -- NO FLEEING (the author, review round 3: "park fleeing"). Any lost fight ends the run, a
            -- forfeit or a company with somebody still standing included; Smoke is already refused here
            -- (no `smoke = true` opt). It shipped backing a standing company out to the doors it came
            -- through -- Battle.routed is the flag that branch read, if fleeing is ever un-parked.
            if guardian then BossLines.note(player, BossLines.idFor(r), "killedYou") end
            -- On a field nothing resets: the fallen are injured and the company comes home with its bag.
            if fieldOn(r) then
                FieldRun.wipe(player, r, Battle.fallen)
                return toCity()
            end
            Delve.wipe(player, r, Battle.fallen)
            toCity()
        end,
    })
    if not opts then say("Nothing stands here.") return end
    if guardian then
        opts.opening = BossLines.opening(player, r, opts.party)
    end
    opts.questNote = dv.questNote(r, node, battleNode.kind)
    State.switch(require("states.battle"), opts)
end

-- WHAT THIS WIN DOES FOR A CARRIED QUEST, said on the victory panel (the author's Reveal mock: "Quest met
-- -- the Bastion, if you climb out"). Read BEFORE the fight, against what a win will record
-- (RiftQuest.noteWin, RiftQuest.noteGuardian), because the panel is up before onWin runs. Nil when the
-- fight moves no quest.
function dv.questNote(r, node, kind)
    local met, progress = {}, nil
    for _, q in ipairs(RiftQuest.active(r)) do
        local g, p = q.posting.goal, q.posting
        if not q.met then
            if g.kind == "fight" and node.riftQuest == p.id then
                met[#met + 1] = p.houseName
            elseif g.kind == "guardian" and node.kind == "boss" and g.floor == r.floor then
                met[#met + 1] = p.houseName
            elseif g.kind == "elites" and kind == "elite" and (r.floor or 1) >= (g.floor or 1) then
                local need = g.count or RiftQuest.ELITE_GOAL
                local have = (q.elites or 0) + 1
                if have >= need then met[#met + 1] = p.houseName
                else progress = ("Quest: %s, %d of %d elites won"):format(p.houseName, have, need) end
            end
        end
    end
    if #met > 0 then
        return "Quest met: " .. table.concat(met, ", ") .. ", if you climb out"
    end
    return progress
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
    -- THE CHEST ROW'S CHEST holds floor one's second engine moment, dealt as it is opened.
    if node.row then require("models.engine_offer").deal(r, player, "chest") end
    if #loot == 0 then
        if r.engineOffer then return openEnginePick() end
        say("The chest is empty.")
        return
    end
    local floorLevel = QuestRun.ctx(view).quest.floorLevel
    dv.panel = require("ui.panels.loot_reveal").new({
        encounter = { name = "Treasure" },
        loot = loot,
        sealed = {},
        onCollect = function()
            local Spoils = require("models.spoils")
            for _, id in ipairs(loot) do Player.grantItem(player, id, Spoils.foundLevel(floorLevel)) end
            node.loot = {}
            -- an emptied chest on a field is spent: its spot clears, or the prompt stays over it
            local w = node.spot and FieldRun.walk(r)
            if w then Walk.clear(w, node.spot) end
            dv.panel = nil
            save()
            openEnginePick()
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
    local share = Delve.stoneShare(r)
    local toll = Relic.stoneToll(player.roster or {}, share)
    dv.panel = RelicReveal.new({
        title = "The Weeping Stone",
        relic = { id = id, info = Relic.info(id), held = Relic.count(state, id) },
        priceLabel = "Offering: " .. math.floor(share * 100 + 0.5)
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

-- THE CAMP: the half heal and the draughts. The fallen stand back up on arrival. It carried a Re-equip
-- row too, and the author struck it ("remove this encounter, there should be a button in the delving menu
-- to change loadout"): the tray's Loadout does that between any two rooms (openParty).
local function openCamp(node)
    local r, player = run(), dv.player
    Delve.standUp(r)
    local share = node.full and 1 or nil -- Act 0's camp is the old rest stop's full refill
    local forecast, anyMissing = Player.campForecast(player, share)
    local function reopen() dv.panel = nil; openCamp(node) end
    dv.panel = require("ui.panels.rest_choice").new({
        title = "Make Camp",
        forecast = (anyMissing and not node.healed) and forecast or nil,
        onHeal = (anyMissing and not node.healed) and function()
            Player.camp(player, share)
            node.healed = true
            say("The company rests and binds its wounds.")
            dv.panel = nil
            save()
        end or nil,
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

-- LOADOUT: the company's grids against the bag, between any two rooms (the tray's button).
local function openParty()
    local player = dv.player
    dv.panel = require("ui.panels.party").new({
        player = player,
        title = "Loadout",
        sheet = true, -- the company sheet, as in the city's Armory (ui/panels/party_sheet.lua)
        party = Descent.party(player.descentRun, player),
        pool = "pack",
        tactics = Descent.tacticsUnlocked(player),
        classes = Descent.classesUnlocked(player),
        onClose = function() dv.panel = nil; save() end,
    })
end

local function openSystemMenu()
    Player.active = dv.player -- Settings comes back through dv.enter with no args
    dv.panel = require("ui.panels.system_menu").new({
        player = dv.player,
        returnTo = dv,
        onClose = function() dv.panel = nil end,
    })
end

-- THE STAIR'S REPORT: what climbing out banked. One row per quest that counted, naming the house and
-- what its shelf opened (Delve.climbOut's report, kept on `player.pendingQuestReport` until shown). With
-- nothing to report the company goes straight home.
local function climbOut(r)
    local report = Delve.climbOut(dv.player, r, Delve.isCrown(r.floor))
    dv.player.pendingQuestReport = nil
    if not (report and #report > 0) then return toCity() end
    local options = {}
    for _, row in ipairs(report) do
        local p = row.posting
        local opened = row.opened and row.opened.items or {}
        local desc = p.title
        if #opened > 0 then
            local names = {}
            for i, e in ipairs(opened) do
                if i > 3 then names[#names + 1] = ("and %d more"):format(#opened - 3) break end
                names[#names + 1] = e.name or e.id
            end
            desc = desc .. ". New on the shelf: " .. table.concat(names, ", ")
        end
        options[#options + 1] = {
            label = ("%s: shelf %d"):format(p.houseName, RiftQuest.completed(dv.player, row.house)),
            desc = desc, cb = toCity,
        }
    end
    options[#options + 1] = { label = "Back to the city", cb = toCity }
    dv.panel = require("ui.panels.choice").new({
        title = #report == 1 and "Quest complete" or (#report .. " quests complete"),
        prompt = "Each one raised its house's shelf by a rung.",
        options = options,
        optionHeight = 96,
        onClose = toCity,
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
    local node = Delve.enter(r, i)
    if not node then return end
    -- The rift's first door screen said once that a passed door is gone; taking a door is having read it.
    if not dv.act0 then dv.player.doorRuleSeen = true end
    dv.focus = nil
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

-- ---------------------------------------------------------------------------
-- The field (models/field_run.lua): walking, and acting on what the leader stands at
-- ---------------------------------------------------------------------------

-- The lair's stair once the boss is down: down to a freshly generated floor, or home.
local function openLairStair(r)
    local F = r.fieldFloor or 1
    local options = {}
    if F < FieldRun.FLOORS then
        options[#options + 1] = { label = ("Descend to floor %d"):format(F + 1),
            desc = "A new floor, generated fresh. The company keeps what it carries.",
            cb = function()
                dv.panel = nil
                FieldRun.descend(dv.player, r)
                save()
                say(("Floor %d."):format(r.fieldFloor))
            end }
    end
    options[#options + 1] = { label = "Climb out", desc = ("Home to the city. Floor %d stays open from the Gate."):format(
        math.min(FieldRun.FLOORS, F + 1)), cb = function() dv.panel = nil; climbOut(r) end }
    dv.panel = require("ui.panels.choice").new({
        title = F >= FieldRun.FLOORS and "The Hollow Crown is broken" or ("Floor %d cleared"):format(F),
        prompt = #(r.levelUps or {}) > 0 and table.concat(r.levelUps, ". ") or "The way down is open.",
        options = options,
        onClose = function() dv.panel = nil end,
    })
end

-- THE CUT TO A FIGHT (ui/battle_transition.lua): a field's fight opens behind a half-second flash-and-close
-- rather than on the frame it was met. The walk freezes and input waits while it plays; the battle opens
-- on its last, fully black frame (dv.update).
local BattleTransition = require("ui.battle_transition")
local function cutToFight(node)
    dv.transition = { fx = BattleTransition.new(node.kind), node = node }
end

-- Act on the spot under the leader (E, Space, Enter, the pad's A, or a press on the prompt).
local function fieldAct()
    local r = run()
    local a = FieldRun.action(r)
    if not a then return end
    if a.kind == "climb" then return climbOut(r) end
    if a.kind == "lairStair" then return openLairStair(r) end
    local node = a.node
    if not node then return end
    local w = FieldRun.walk(r)
    local k = node.kind
    r.room = node
    if k == "companion" or k == "fight" or k == "elite" or k == "boss" then save() return cutToFight(node) end
    if k == "event" then
        Walk.clear(w, node.spot)
        save()
        return playEvent(node)
    end
    -- A merchant stays to be visited again; a chest is spent once emptied; the rest are spent on use.
    if k ~= "merchant" and k ~= "treasure" then Walk.clear(w, node.spot) end
    -- Act 0 counts its rooms (the Party button waits for the first one: loadoutOpen).
    if dv.act0 then Delve.clearRoom(r) end
    save()
    if k == "treasure" then
        openChest(node)
        if not node.loot or #node.loot == 0 then Walk.clear(w, node.spot) end
        return
    end
    if k == "merchant" then return openMerchant(node) end
    if k == "shrine" then return openShrine(node) end
    if k == "rest" then return openCamp(node) end
end
dv.fieldAct = fieldAct

-- One frame of walking: the input, the walk, and the fight it starts.
local function fieldStep(dt)
    local r = run()
    local w = FieldRun.walk(r)
    if not w then return end
    local ix, iy = dv.fieldView:input(w)
    for _, e in ipairs(Walk.update(w, math.min(dt, 1 / 20), ix, iy)) do
        if e.type == "pickup" then
            say(FieldRun.pickup(dv.player, r, e.index))
            save()
        end
        local node
        if e.type == "fodder" then node = FieldRun.fodderNode(r)
        elseif e.type == "roamer" then node = FieldRun.roamerNode(r, e.index)
        elseif e.type == "ambush" then node = FieldRun.ambushNode(r, e.spot) end
        if node then
            dv.fieldView:reset()
            r.room = node
            save()
            return cutToFight(node)
        end
    end
end

local function press(t)
    if not t then return end
    local r = run()
    if t.kind == "door" then return takeDoor(t.index) end
    if t.kind == "loadout" then return openParty() end
    if t.kind == "menu" then return openSystemMenu() end
    if t.kind == "relics" then dv.relicsOpen = not dv.relicsOpen return end
    if t.kind == "descend" and t.shut then
        local why = dv.act0 and dv.act0.hooks and dv.act0.hooks.stairShut
        if why then say(why) end
        return
    end
    if t.kind == "climb" and dv.act0 then
        local hooks = dv.act0.hooks or {}
        dv.act0, dv.panel = nil, nil
        if hooks.onClimb then return hooks.onClimb() end
        return
    end
    if t.kind == "room" then
        if t.roomKind == "treasure" then return openChest(t.node) end
        if t.roomKind == "merchant" then return openMerchant(t.node) end
        if t.roomKind == "rest" then return openCamp(t.node) end
    end
    if t.kind == "descend" then
        Delve.descend(dv.player, r)
        dv.focus = nil
        save()
        say(("Floor %d."):format(r.floor))
        return
    end
    if t.kind == "climb" then return climbOut(r) end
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
        dv.focus = nil
        dv.act0 = args.act0 -- { run, hooks } for Act 0's floor; nil for the rift
    end
    dv.transition = nil
    dv.tray = dv.tray or dv.newTray()
    dv.fieldView = dv.fieldView or FieldView.new()
    dv.fieldView:reset()
    if not run() then return toCity() end
    if fieldOn() then Walk.resume(FieldRun.walk(run())) end
    if dv.pendingScene then
        local id = dv.pendingScene
        dv.pendingScene = nil
        local Conversation = require("models.conversation")
        if Conversation.defs and Conversation.defs[id] then Conversation.play(id, function() end) end
    end
    if dv.pendingMessage then say(dv.pendingMessage) dv.pendingMessage = nil end
    -- What the relics and the gear did on the last win (Delve.won), said once.
    local r = run()
    if r.notes and #r.notes > 0 then
        say(table.concat(r.notes, "  "))
        r.notes = nil
    end
    -- An offer waiting (an elite's relic, the guardian's three) opens on the way back from the fight, and
    -- on a resume.
    -- The engine pick (models/engine_offer.lua) follows the relic, so both rewards are answered in turn.
    local state = relicState()
    if state and state.offer then openRelicOffer(function() openEnginePick() end)
    elseif r.engineOffer then openEnginePick() end
    dv.pendingOffer = nil
end

function dv.update(dt)
    if dv.transition then
        if dv.transition.fx:update(dt) then
            local node = dv.transition.node
            dv.transition = nil
            fight(node)
        end
        return
    end
    if dv.panel and dv.panel.update then dv.panel:update(dt) end
    if fieldOn() and not dv.panel and not require("models.conversation").isActive() then fieldStep(dt) end
    -- ACT 0'S FORK LINE: the first time two doors stand side by side, Rowan says the other one waits.
    local r = dv.act0 and run()
    local hooks = dv.act0 and dv.act0.hooks
    if r and hooks and hooks.forkScene and not r.forkSaid and not dv.panel and not r.atStair and not fieldOn(r) then
        local doors = Delve.doors(r)
        local Conversation = require("models.conversation")
        if #doors >= 2 and not Conversation.isActive() then
            r.forkSaid = true
            if Conversation.defs and Conversation.defs[hooks.forkScene] then
                Conversation.play(hooks.forkScene, function() end)
            end
        end
    end
    if dv.messageTimer > 0 then
        dv.messageTimer = dv.messageTimer - dt
        if dv.messageTimer <= 0 then dv.message = nil end
    end
end

-- THE TRAY (ui/tray.lua): the company along the foot, Loadout in its right-hand slot. A chip opens
-- Loadout too; one who fell reads "Down" until a camp stands them up.
function dv.newTray()
    return Tray.new({
        members = function() return Descent.party(dv.player.descentRun, dv.player) end,
        right = "Loadout", rightMark = "grid",
        onRight = function() end, -- pressed through targets(), so the keys and the pad reach it too
        tag = function(_, char)
            local r = run()
            if r and r.downed and char.id and r.downed[char.id] then return "Down until a camp", Theme.muted end
            return nil
        end,
    })
end

-- The floor track: eight pips for the run, and the floor's rooms and guardian under it.
local function drawTrack(r)
    if dv.act0 then
        local steps = Delve.roomsOf(r) + 1
        local x = W / 2 - (steps * 26) / 2
        for s = 1, steps do
            local done = r.atStair or s <= (r.step or 0)
            Theme.set(done and Theme.accentAmber or Theme.frame)
            love.graphics.circle(done and "fill" or "line", x + (s - 1) * 26 + 9, 48, 7)
        end
        return
    end
    if r.fieldFloor then
        -- the fifteen floors, the one underfoot bright
        local n = FieldRun.FLOORS
        local fx = W / 2 - (n * 22) / 2
        for f = 1, n do
            if f < r.fieldFloor then Theme.set(Theme.accentAmber)
            elseif f == r.fieldFloor then Theme.set(Theme.ink)
            else Theme.set(Theme.frame) end
            love.graphics.rectangle(f <= r.fieldFloor and "fill" or "line", fx + (f - 1) * 22, 34, 15, 15, 3, 3)
        end
        return
    end
    local x = W / 2 - (Delve.FLOORS * 26) / 2
    for f = 1, Delve.FLOORS do
        if f < r.floor then Theme.set(Theme.accentAmber)
        elseif f == r.floor then Theme.set(Theme.ink)
        else Theme.set(Theme.frame) end
        love.graphics.rectangle(f <= r.floor and "fill" or "line", x + (f - 1) * 26, 20, 18, 18, 3, 3)
    end
    local steps = Delve.roomsOf(r) + 1
    x = W / 2 - (steps * 26) / 2
    for s = 1, steps do
        local done = r.atStair or s <= (r.step or 0)
        Theme.set(done and Theme.accentAmber or Theme.frame)
        love.graphics.circle(done and "fill" or "line", x + (s - 1) * 26 + 9, 60, 7)
    end
end

local function drawFrameButton(rect, hot, focused)
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, Theme.R, Theme.R)
    Theme.set(hot and Theme.accentAmber or Theme.frame)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle("line", rect.x, rect.y, rect.w, rect.h, Theme.R, Theme.R)
    love.graphics.setLineWidth(1)
    if focused then
        Theme.set(Theme.cursor)
        love.graphics.setLineWidth(3)
        love.graphics.rectangle("line", rect.x - 5, rect.y - 5, rect.w + 10, rect.h + 10, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
    end
end

-- The top bar: the system menu, the floor and its circle, the track, gold and the relics.
local function drawTopBar(r, hotKind, focusKind)
    if not dv.act0 then
        local m = MENU_BUTTON
        drawFrameButton(m, hotKind == "menu", focusKind == "menu")
        Theme.set(Theme.ink)
        for i = 0, 2 do love.graphics.rectangle("fill", m.x + 20, m.y + 24 + i * 11, m.w - 40, 4, 2, 2) end
    end
    local sin = Delve.sin(r)
    local place = Delve.isCrown(r.floor) and "The Hollow Crown" or ((sin and sin.name) or "The Rift")
    local tx = dv.act0 and 24 or (MENU_BUTTON.x + MENU_BUTTON.w + 20)
    love.graphics.setFont(fonts.title)
    Theme.set(Theme.ink)
    love.graphics.print(dv.act0 and place or ("Floor %d"):format(r.fieldFloor or r.floor), tx, 14)
    if not dv.act0 then
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.muted)
        love.graphics.print(place, tx, 52)
    end
    drawTrack(r)
    local gold = (dv.player.gold or 0) .. " gold"
    local right = dv.act0 and (W - 24) or (relicsRect().x - 24)
    love.graphics.setFont(fonts.button)
    Theme.set(Theme.accentAmber)
    love.graphics.print(gold, right - fonts.button:getWidth(gold), 34)
    if dv.act0 then return end
    local rr = relicsRect()
    drawFrameButton(rr, hotKind == "relics" or dv.relicsOpen, focusKind == "relics")
    local n = 0
    for _, e in ipairs(Relic.held(relicState())) do n = n + (e.count or 1) end
    -- A four-point star: the relics' mark.
    local sx, sy = rr.x + 30, rr.y + rr.h / 2
    Theme.set(Theme.accentAmber)
    love.graphics.polygon("fill", sx, sy - 13, sx + 4, sy - 4, sx + 13, sy, sx + 4, sy + 4,
        sx, sy + 13, sx - 4, sy + 4, sx - 13, sy, sx - 4, sy - 4)
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.ink)
    love.graphics.print("Relics " .. n, rr.x + 52, rr.y + rr.h / 2 - fonts.body:getHeight() / 2)
end

-- The relics, listed under their button while it is open: a name and its stack.
local function drawRelicList()
    if dv.act0 or not dv.relicsOpen then return end
    local held = Relic.held(relicState())
    local rr = relicsRect()
    local w = 360
    local x = rr.x + rr.w - w
    local rowH = 30
    local h = 20 + math.max(1, #held) * rowH
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", x, rr.y + rr.h + 8, w, h, Theme.R, Theme.R)
    Theme.set(Theme.frame)
    love.graphics.rectangle("line", x, rr.y + rr.h + 8, w, h, Theme.R, Theme.R)
    love.graphics.setFont(fonts.body)
    local y = rr.y + rr.h + 18
    if #held == 0 then
        Theme.set(Theme.muted)
        love.graphics.print("No relics yet.", x + 16, y)
        return
    end
    for _, e in ipairs(held) do
        local info = Relic.info(e.id) or {}
        Theme.set(Theme.ink)
        love.graphics.print(Theme.ellipsize(info.name or e.id, fonts.body, w - 80), x + 16, y)
        if (e.count or 1) > 1 then
            Theme.set(Theme.accentAmber)
            love.graphics.printf("x" .. e.count, x, y, w - 16, "right")
        end
        y = y + rowH
    end
end

-- THE RUN'S TERMS under the top bar: every carried burden, then every boon, summed (RiftQuest.lines'
-- order). Nothing draws when no quest was carried.
local function drawTerms(r)
    if dv.act0 then return end
    local quests = RiftQuest.active(r)
    if #quests == 0 then return end
    local burdens, boons = {}, {}
    for _, q in ipairs(quests) do
        local p = q.posting
        burdens[p.burden.id] = (burdens[p.burden.id] or 0) + 1
        boons[p.boon.id] = (boons[p.boon.id] or 0) + 1
    end
    local bl, ol = {}, {}
    for _, id in ipairs(RiftQuest.BURDEN_ORDER) do
        if burdens[id] then bl[#bl + 1] = RiftQuest.burdenText(id, burdens[id]) end
    end
    for _, id in ipairs(RiftQuest.BOON_ORDER) do
        if boons[id] then ol[#ol + 1] = RiftQuest.boonText(id, boons[id]) end
    end
    -- On a field the terms stop at the side column (FieldView.SIDE), which is the corner map's.
    local span = fieldOn(r) and (FieldView.VIEW.w - 48) or (W - 48)
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", 24, TERMS_Y, span, 44, Theme.R, Theme.R)
    love.graphics.setFont(fonts.small)
    local half = span / 2
    local function row(x, word, color, text)
        love.graphics.setColor(color)
        love.graphics.print(word, x, TERMS_Y + 11)
        Theme.set(Theme.ink)
        local ww = fonts.small:getWidth(word) + 12
        love.graphics.print(Theme.ellipsize(text, fonts.small, half - ww - 32), x + ww, TERMS_Y + 11)
    end
    row(40, "Burden", BURDEN, table.concat(bl, " · "))
    row(24 + half + 16, "Boon", BOON, table.concat(ol, " · "))
end

local function drawButton(t, hot, focused)
    local b = t.rect
    if t.shut then hot = false end
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
    Theme.set(focused and Theme.cursor or (hot and Theme.accentAmber or Theme.frame))
    love.graphics.setLineWidth(focused and 3 or 2)
    love.graphics.rectangle("line", b.x, b.y, b.w, b.h, Theme.R, Theme.R)
    love.graphics.setLineWidth(1)
    love.graphics.setFont(fonts.button)
    Theme.set(t.shut and Theme.muted or Theme.ink)
    love.graphics.printf(t.label, b.x, b.y + b.h / 2 - fonts.button:getHeight() / 2, b.w, "center")
end

-- The tray draws the Loadout button; the keys and the pad see their cursor on it here.
local function drawLoadoutButton(t, hot, focused)
    if not focused then return end
    local b = t.rect
    Theme.set(Theme.cursor)
    love.graphics.setLineWidth(3)
    love.graphics.rectangle("line", b.x - 5, b.y - 5, b.w + 10, b.h + 10, Theme.R, Theme.R)
    love.graphics.setLineWidth(1)
end

-- An arch: a rectangle with a round top. `fill` paints its face, `edge` its outline.
local function arch(b, fill, edge, width)
    local rad = b.w / 2
    love.graphics.setColor(fill)
    love.graphics.rectangle("fill", b.x, b.y + rad, b.w, b.h - rad)
    love.graphics.arc("fill", b.x + rad, b.y + rad, rad, math.pi, 2 * math.pi)
    love.graphics.setColor(edge)
    love.graphics.setLineWidth(width)
    love.graphics.line(b.x, b.y + b.h, b.x, b.y + rad)
    love.graphics.arc("line", "open", b.x + rad, b.y + rad, rad, math.pi, 2 * math.pi)
    love.graphics.line(b.x + b.w, b.y + rad, b.x + b.w, b.y + b.h)
    love.graphics.line(b.x, b.y + b.h, b.x + b.w, b.y + b.h)
    love.graphics.setLineWidth(1)
end

-- THE ERRAND DOOR: a carried quest's marked fight (RiftQuest.errandNode). Gold, with the house's mark and
-- name, so it reads as the quest's and not as one more fight; it waits beside the dealt doors until taken.
local function drawErrandDoor(t, hot, focused)
    local r, b, node = run(), t.rect, t.node
    local q = RiftQuest.questOf(r, node.riftQuest)
    local p = q and q.posting
    local gold = Theme.accentAmber
    arch(b, ERRAND_FILL, { gold[1], gold[2], gold[3], hot and 1 or 0.85 }, focused and 5 or (hot and 4 or 3))
    local rad = b.w / 2
    local cr, cg, cb = VendorIcons.color(node.house)
    VendorIcons.draw(node.house, b.x + b.w / 2 - 34, b.y + 42, 68, 68, cr or 0.8, cg or 0.8, cb or 0.8, 1)
    love.graphics.setFont(fonts.small)
    Theme.set(Theme.accentAmber)
    love.graphics.printf("Quest · " .. ((p and p.houseName) or ""), b.x + 10, b.y + rad + 6, b.w - 20, "center")
    love.graphics.setFont(fonts.door)
    local shape = RiftQuest.SHAPE_TEXT[node.objective or "killall"] or "win the fight"
    love.graphics.printf(shape:sub(1, 1):upper() .. shape:sub(2), b.x + 10, b.y + rad + 36, b.w - 20, "center")
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.ink)
    local _, detail = Delve.describe(r, node)
    local text = detail or "The marked fight"
    text = text .. "\n" .. (node.waited and "Still here" or "Waits if you pass it")
    love.graphics.printf(text, b.x + 16, b.y + rad + 84, b.w - 32, "center")
    if focused then
        Theme.set(Theme.cursor)
        love.graphics.setLineWidth(3)
        love.graphics.rectangle("line", b.x - 8, b.y - 8, b.w + 16, b.h + 16, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
    end
end

local function drawDoor(t, hot, focused)
    local r, b = run(), t.rect
    local node = t.node
    if node.riftQuest then return drawErrandDoor(t, hot, focused) end
    local accent = ACCENT[node.kind] or { 0.8, 0.8, 0.8 }
    arch(b, Theme.panel, { accent[1], accent[2], accent[3], hot and 1 or 0.85 }, focused and 5 or (hot and 4 or 2))
    local rad = b.w / 2
    if focused then
        Theme.set(Theme.cursor)
        love.graphics.setLineWidth(3)
        love.graphics.rectangle("line", b.x - 8, b.y - 8, b.w + 16, b.h + 16, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
    end
    local label, detail = Delve.describe(r, node)
    -- Act 0's waiting door says so: it is the one passed last room.
    if node.waited then detail = detail and (detail .. "\nStill here") or "Still here" end
    love.graphics.setFont(fonts.door)
    love.graphics.setColor(accent[1], accent[2], accent[3], 1)
    love.graphics.printf(label, b.x, b.y + rad + 14, b.w, "center")
    if detail then
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.ink)
        love.graphics.printf(detail, b.x + 16, b.y + rad + 64, b.w - 32, "center")
    end
end

-- At the stair: every carried quest and where it stands. A met one counts when the company climbs out
-- here; an unmet one is dropped (models/rift_quest.lua, "a quest belongs to one run").
local function drawStairQuests(r, y)
    local quests = RiftQuest.active(r)
    if #quests == 0 then return y end
    love.graphics.setFont(fonts.body)
    for _, q in ipairs(quests) do
        local p = q.posting
        if q.met then
            Theme.set(Theme.accentAmber)
            love.graphics.printf(("Met: %s, for %s. Counts when you climb out."):format(p.title, p.houseName),
                120, y, W - 240, "center")
        else
            Theme.set(Theme.muted)
            local still = (p.goal.floor or 1) > r.floor or p.goal.kind == "elites" or p.goal.kind == "deed"
            local where = RiftQuest.progressText(q)
            local title = where and (p.title .. " (" .. where .. ")") or p.title
            love.graphics.printf(("%s: %s, for %s. %s"):format(still and "Open" or "Missed", title, p.houseName,
                still and "Climbing out drops it." or "It is dropped when you climb out."), 120, y, W - 240, "center")
        end
        y = y + 28
    end
    return y
end

-- The default cursor: the first door, or the first stair button, never the frame's own buttons.
local function homeFocus(list)
    for i, t in ipairs(list) do
        if t.kind == "door" or t.kind == "descend" or t.kind == "climb" then return i end
    end
    return 1
end
dv.homeFocus = homeFocus

local function drawDelve()
    local r = run()
    Theme.drawMount(W, H)
    if not r then
        -- The run has closed (the stair's report is up over it).
        if dv.panel then dv.panel:draw() end
        return
    end
    local mx, my = Scale.toGame(love.mouse.getPosition())
    local list = targets()
    local focus = dv.focus or homeFocus(list)
    local hotKind, focusKind
    for i, t in ipairs(list) do
        if not dv.panel and InputMode.isMouse() and inside(t.rect, mx, my) then hotKind = hotKind or t.kind end
        if not InputMode.isMouse() and focus == i then focusKind = t.kind end
    end
    if fieldOn(r) then
        -- THE FIELD: the ground fills the screen, the frame draws over it on a dark band.
        local w = FieldRun.walk(r)
        dv.fieldView:draw(FieldRun.field(r), w, {
            action = not dv.panel and not dv.transition and FieldRun.action(r) or nil, bossDown = r.field.bossDown,
            company = #(Descent.party(dv.player.descentRun, dv.player) or {}) })
        love.graphics.setColor(0, 0, 0, 0.55)
        love.graphics.rectangle("fill", 0, 0, W, 90)
        drawTopBar(r, hotKind, focusKind)
        drawTerms(r)
        dv.tray.right = "Loadout"
        dv.tray:draw()
        for i, t in ipairs(list) do
            local hot = not dv.panel and InputMode.isMouse() and inside(t.rect, mx, my)
            if t.kind == "loadout" then drawLoadoutButton(t, hot, not InputMode.isMouse() and focus == i) end
        end
        if dv.message then
            love.graphics.setFont(fonts.body)
            Theme.set(Theme.accentAmber)
            love.graphics.printf(dv.message, 24, TRAY_Y - 30, W - 48, "center")
        end
        drawRelicList()
        love.graphics.setColor(1, 1, 1)
        if dv.panel then dv.panel:draw() end
        return
    end
    drawTopBar(r, hotKind, focusKind)
    drawTerms(r)
    if loadoutOpen(r) then dv.tray.right = "Loadout" else dv.tray.right = nil end
    dv.tray:draw()

    if r.atStair then
        love.graphics.setFont(fonts.title)
        Theme.set(Theme.ink)
        local crown = Delve.isCrown(r.floor)
        love.graphics.printf(crown and "The Hollow Crown is broken" or ("Floor %d cleared"):format(r.floor),
            0, 160, W, "center")
        love.graphics.setFont(fonts.body)
        local y = 210
        if #(r.levelUps or {}) > 0 then
            Theme.set(Theme.accentAmber)
            for _, line in ipairs(r.levelUps) do
                love.graphics.printf(line, 120, y, W - 240, "center")
                y = y + 26
            end
            y = y + 8
        end
        y = drawStairQuests(r, y)
        Theme.set(Theme.muted)
        local line = crown and "There is nothing below. Take the haul home."
            or "Go deeper with what you carry, or climb out and bank it."
        if dv.act0 then line = (dv.act0.hooks and dv.act0.hooks.stairShut) or "" end
        love.graphics.printf(line, 120, math.max(y + 12, 400), W - 240, "center")
    else
        Theme.set(Theme.muted)
        love.graphics.setFont(fonts.body)
        local prompt = Delve.atGuardian(r) and "The guardian's door." or "Choose a door."
        -- The rift's own rule, said once on its first door screen: Act 0's doors wait, these do not.
        if not dv.act0 and not dv.player.doorRuleSeen and not Delve.atGuardian(r) then
            prompt = "Choose a door. A door you pass is gone."
        end
        local py = (not dv.act0 and #RiftQuest.active(r) > 0) and (TERMS_Y + 46) or (TERMS_Y + 14)
        love.graphics.printf(prompt, 0, py, W, "center")
    end
    for i, t in ipairs(list) do
        local hot = not dv.panel and InputMode.isMouse() and inside(t.rect, mx, my)
        local focused = not InputMode.isMouse() and focus == i
        if t.kind == "door" then drawDoor(t, hot, focused)
        elseif t.kind == "loadout" then drawLoadoutButton(t, hot, focused)
        elseif t.kind == "menu" or t.kind == "relics" then -- drawn with the top bar
        else drawButton(t, hot, focused) end
    end
    if dv.message then
        love.graphics.setFont(fonts.body)
        Theme.set(Theme.accentAmber)
        love.graphics.printf(dv.message, 24, TRAY_Y - 30, W - 48, "center")
    end
    drawRelicList()
    love.graphics.setColor(1, 1, 1)
    if dv.panel then dv.panel:draw() end
end

-- Every branch above returns on its own; the cut to a fight draws over whichever one ran.
function dv.draw()
    drawDelve()
    if dv.transition then dv.transition.fx:draw() end
end

function dv.mousemoved(x, y, dx, dy)
    if dv.fieldView then dv.fieldView:mousemoved(x, y) end
    if dv.panel and dv.panel.mousemoved then return dv.panel:mousemoved(x, y, dx, dy) end
    if dv.tray then dv.tray:mousemoved(x, y) end
end

function dv.mousereleased(x, y, button)
    if dv.fieldView then dv.fieldView:mousereleased() end
    if dv.panel and dv.panel.mousereleased then dv.panel:mousereleased(x, y, button) end
end

function dv.wheelmoved(x, y)
    if dv.panel and dv.panel.wheelmoved then dv.panel:wheelmoved(x, y) end
end

function dv.textinput(t)
    if dv.panel and dv.panel.textinput then dv.panel:textinput(t) end
end

function dv.mousepressed(x, y, button)
    if dv.transition then return end
    if dv.panel then return dv.panel:mousepressed(x, y, button) end
    local r = run()
    if button ~= 1 or not r then return end
    local t = targetAt(x, y)
    -- The relic list closes on any press that is not its own button.
    if dv.relicsOpen and not (t and t.kind == "relics") then dv.relicsOpen = false end
    if t then return press(t) end
    -- A chip in the tray opens Loadout, as its button does.
    if loadoutOpen(r) and dv.tray:chipAt(x, y) then return openParty() end
    -- On a field a press is the virtual stick, or the prompt over the leader.
    if fieldOn(r) and dv.fieldView:mousepressed(x, y) == "act" then return fieldAct() end
end

local function focused()
    local list = targets()
    return list[dv.focus or homeFocus(list)]
end

local function moveFocus(d)
    local list = targets()
    local n = #list
    if n == 0 then return end
    dv.focus = (((dv.focus or homeFocus(list)) - 1 + d) % n) + 1
end

function dv.keypressed(key)
    if dv.transition then return end
    if dv.panel then return dv.panel:keypressed(key) end
    if not run() then return end
    if fieldOn() then
        -- WASD and the arrows walk (read each frame in fieldStep); these act and open the frame.
        if key == "e" or key == "space" or key == "return" or key == "kpenter" then fieldAct()
        elseif (key == "tab" or key == "i") and loadoutOpen(run()) then openParty()
        elseif key == "escape" and not dv.act0 then openSystemMenu() end
        return
    end
    if key == "left" or key == "a" or key == "up" or key == "w" then moveFocus(-1)
    elseif key == "right" or key == "d" or key == "down" or key == "s" then moveFocus(1)
    elseif key == "return" or key == "space" or key == "kpenter" then press(focused())
    elseif key == "escape" and not dv.act0 then openSystemMenu() end
end

function dv.gamepadpressed(joystick, button)
    if dv.transition then return end
    if dv.panel then return dv.panel:gamepadpressed(joystick, button) end
    if not run() then return end
    if fieldOn() then
        if button == "a" then fieldAct()
        elseif (button == "y" or button == "back") and loadoutOpen(run()) then openParty()
        elseif button == "start" and not dv.act0 then openSystemMenu() end
        return
    end
    if button == "dpleft" or button == "dpup" then moveFocus(-1)
    elseif button == "dpright" or button == "dpdown" then moveFocus(1)
    elseif button == "a" then press(focused())
    elseif button == "start" and not dv.act0 then openSystemMenu() end
end

function dv.cursorKind(_, x, y)
    if dv.panel then return dv.panel.cursorKind and dv.panel:cursorKind(x, y) or "arrow" end
    if not run() then return "arrow" end
    return targetAt(x, y) and "hand" or "arrow"
end

return dv
