-- THE QUEST BOARD's screen (models/quest_board.lua holds the rules). The city's front door since
-- 2026-12-17: the postings down the left, the one in hand read out on the right -- the house, the tier,
-- the ground, the boss at the end and what finishing it pays -- and Take This Quest, which goes to the
-- Gate to pick the company (states/gate.lua's posting mode) and from there onto the quest's map.
--
-- THE STORY CARD LEADS. One story posting per tier, and beating it is what opens the next tier for every
-- house; it is marked as such, and the ordinary work under it says plainly that it opens nothing.
--
-- Three inputs. Mouse: click a card to read it, click a button. Keyboard / pad: up and down walk the
-- cards, confirm takes the one in hand, back returns to the city.

local State = require("states")
local Scale = require("scale")
local Theme = require("ui.theme")
local InputMode = require("input_mode")
local Player = require("models.player")
local QuestBoard = require("models.quest_board")
local QuestRun = require("models.quest_run")

local board = {}

local W, H = Scale.WIDTH, Scale.HEIGHT
local LIST_X, LIST_Y, CARD_W, CARD_H, GAP = 60, 130, 470, 92, 12
local DOSSIER = { x = 570, y = 130, w = 650, h = 440 }
local TAKE = { x = 570, y = 600, w = 300, h = 54 }
local BACK = { x = 900, y = 600, w = 320, h = 54 }

board.player = nil
board.list = {}
board.sel = 1

local fonts
local function loadFonts()
    if fonts then return end
    fonts = { title = Theme.display(36), card = Theme.display(20), body = Theme.body(17),
        small = Theme.body(15), button = Theme.display(20), head = Theme.display(26) }
end

local function inside(r, x, y) return x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

local function cardRect(i)
    return { x = LIST_X, y = LIST_Y + (i - 1) * (CARD_H + GAP), w = CARD_W, h = CARD_H }
end

local function houseName(id)
    local v = id and require("models.vendor").get(id)
    return (v and v.name) or "No house"
end

local function itemName(id)
    local def = id and require("models.item").defs[id]
    return def and def.name or nil
end

local function charName(id)
    local def = id and require("models.character").defs[id]
    return def and def.name or id
end

local function take()
    local post = board.list[board.sel]
    if not post then return end
    Player.active = board.player
    State.switch(require("states.gate"), { player = board.player, posting = post })
end

local function back()
    State.switch(require("states.hub"))
end

function board.enter(self, args)
    loadFonts()
    args = args or {}
    board.player = args.player or Player.active
    board.list = QuestBoard.postings(board.player)
    board.sel = math.max(1, math.min(board.sel or 1, #board.list))
end

local function drawButton(r, label, hot, focused)
    Theme.set(Theme.panel2)
    love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
    love.graphics.setLineWidth((hot or focused) and 2 or 1)
    Theme.set(focused and Theme.cursor or (hot and Theme.accentAmber or Theme.frame))
    love.graphics.rectangle("line", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
    love.graphics.setLineWidth(1)
    love.graphics.setFont(fonts.button)
    Theme.set(Theme.ink)
    love.graphics.printf(label, r.x, r.y + r.h / 2 - fonts.button:getHeight() / 2, r.w, "center")
end

function board.draw()
    Theme.drawMount(W, H)
    love.graphics.setFont(fonts.title)
    Theme.set(Theme.accentAmber)
    love.graphics.print("Quest Board", LIST_X, 40)
    love.graphics.setFont(fonts.body)
    Theme.set(Theme.muted)
    local cleared = QuestBoard.cleared(board.player)
    love.graphics.print(("Story: tier %d of %d beaten.  Work is posted up to tier %d."):format(
        cleared, QuestBoard.TOP, QuestBoard.frontier(board.player)), LIST_X, 88)

    local mx, my = Scale.toGame(love.mouse.getPosition())
    for i, post in ipairs(board.list) do
        local r = cardRect(i)
        local selected = (i == board.sel)
        local hot = InputMode.isMouse() and inside(r, mx, my)
        Theme.set(post.story and { 0.30, 0.20, 0.10 } or Theme.panel)
        love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        love.graphics.setLineWidth(selected and 3 or 1)
        Theme.set(selected and Theme.cursor or (hot and Theme.accentAmber or Theme.frame))
        love.graphics.rectangle("line", r.x, r.y, r.w, r.h, Theme.R, Theme.R)
        love.graphics.setLineWidth(1)
        love.graphics.setFont(fonts.card)
        Theme.set(Theme.ink)
        love.graphics.print(Theme.ellipsize(post.name or "Posting", fonts.card, r.w - 120), r.x + 14, r.y + 12)
        love.graphics.setFont(fonts.small)
        Theme.set(post.story and Theme.accentAmber or Theme.muted)
        love.graphics.printf(("Tier %d"):format(post.tier), r.x, r.y + 14, r.w - 14, "right")
        Theme.set(Theme.muted)
        love.graphics.print(houseName(post.house) .. (post.story and "  -  Story" or ""), r.x + 14, r.y + 46)
    end

    -- The dossier.
    local post = board.list[board.sel]
    local d = DOSSIER
    Theme.set(Theme.panel)
    love.graphics.rectangle("fill", d.x, d.y, d.w, d.h, Theme.R, Theme.R)
    Theme.set(Theme.frame)
    love.graphics.rectangle("line", d.x, d.y, d.w, d.h, Theme.R, Theme.R)
    if post then
        local run = QuestRun.new(post, post.seed or 1)
        local x, y, w = d.x + 24, d.y + 20, d.w - 48
        love.graphics.setFont(fonts.head)
        Theme.set(Theme.ink)
        love.graphics.printf(post.name or "Posting", x, y, w, "left")
        y = y + 44
        love.graphics.setFont(fonts.body)
        local rows = {
            { "Posted by", houseName(post.house) },
            { "Tier", tostring(post.tier) },
            { "Ground", (QuestRun.biome(run) or "?"):gsub("^%l", string.upper) },
            { "The quarry", QuestRun.boss(run).name or "?" },
            { "Pays", (post.rewardGold or 0) .. " gold" },
        }
        if post.rewardItem then rows[#rows + 1] = { "And", itemName(post.rewardItem) or post.rewardItem } end
        if post.rewardCharacter then rows[#rows + 1] = { "Joins you", charName(post.rewardCharacter) } end
        local top = y
        for _, row in ipairs(rows) do
            Theme.set(Theme.muted)
            love.graphics.print(row[1], x, y)
            Theme.set(Theme.ink)
            love.graphics.print(Theme.ellipsize(row[2], fonts.body, 170), x + 140, y)
            y = y + 30
        end
        -- THE QUARRY'S LOCKS, AND WHAT EARLIER HUNTS SAW (models/hunt.lua): the right-hand column. The
        -- locks are named up front; the details are what attempts reveal, and the log keeps them.
        local Hunt = require("models.hunt")
        local quarry, boss = Hunt.quarryOf(run)
        local cx, cw, cy = x + 330, w - 330, top
        local function block(head, lines)
            love.graphics.setFont(fonts.small)
            Theme.set(Theme.muted)
            love.graphics.print(head, cx, cy)
            cy = cy + 22
            Theme.set(Theme.ink)
            for _, line in ipairs(lines) do
                local _, wrapped = fonts.small:getWrap(line, cw)
                love.graphics.printf(line, cx, cy, cw, "left")
                cy = cy + #wrapped * fonts.small:getHeight() + 4
            end
            cy = cy + 10
        end
        block("Its locks", Hunt.locks(quarry, boss))
        local known = Hunt.knowledgeLines(board.player, quarry)
        block("Seen on the hunt", #known > 0 and known or { "Not hunted yet." })
        love.graphics.setFont(fonts.body)
        y = y + 12
        Theme.set(post.story and Theme.accentAmber or Theme.muted)
        local note = post.story
            and ("The story. Beating it opens tier " .. math.min(QuestBoard.TOP, post.tier + 1) .. " for every house.")
            or "Ordinary work: it pays, and opens nothing."
        -- The left column only: the right one holds the quarry's locks (above).
        local _, noteLines = fonts.body:getWrap(note, 310)
        love.graphics.printf(note, x, y, 310, "left")
        if post.description then
            y = y + #noteLines * fonts.body:getHeight() + 10
            Theme.set(Theme.ink)
            love.graphics.printf(post.description, x, y, 310, "left")
        end
    end

    local takeHot = InputMode.isMouse() and inside(TAKE, mx, my)
    local backHot = InputMode.isMouse() and inside(BACK, mx, my)
    drawButton(TAKE, "Take This Quest", takeHot, false)
    drawButton(BACK, "Back to the City", backHot, false)
    love.graphics.setColor(1, 1, 1)
end

function board.mousepressed(x, y, button)
    if button ~= 1 then return end
    if inside(TAKE, x, y) then return take() end
    if inside(BACK, x, y) then return back() end
    for i = 1, #board.list do
        if inside(cardRect(i), x, y) then board.sel = i return end
    end
end

local function move(d)
    local n = #board.list
    if n == 0 then return end
    board.sel = ((board.sel - 1 + d) % n) + 1
end

function board.keypressed(key)
    if key == "up" or key == "w" then move(-1)
    elseif key == "down" or key == "s" then move(1)
    elseif key == "return" or key == "space" or key == "kpenter" then take()
    elseif key == "escape" then back() end
end

function board.gamepadpressed(_, button)
    if button == "dpup" then move(-1)
    elseif button == "dpdown" then move(1)
    elseif button == "a" then take()
    elseif button == "b" then back() end
end

-- Called as state:cursorKind(x, y) by main.lua.
function board.cursorKind(_, x, y)
    if inside(TAKE, x, y) or inside(BACK, x, y) then return "hand" end
    for i = 1, #board.list do
        if inside(cardRect(i), x, y) then return "hand" end
    end
    return "arrow"
end

return board
