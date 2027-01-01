-- Visual-novel conversation overlay (Fire Emblem / FFT style): a persistent cast of large,
-- bottom-anchored portraits spread across the screen, a scene title top-left, and a text box
-- along the bottom. Each script node makes one cast member the active speaker -- drawn in full
-- colour with a name plate -- while the rest are greyed out. Supports a typewriter reveal and
-- branching player choices (three-input: mouse + keyboard + gamepad).
--
-- Driven globally, not as a state's activePanel: models/conversation.lua holds the live
-- instance and main.lua routes input/update/draw to it, freezing the state behind it. So this
-- widget only needs the widget callbacks -- it never touches State.
--
--   local dlg = Dialogue.new(conversationDef, function() ...scene over... end)
--   dlg:update(dt); dlg:draw()
--   dlg:mousemoved(x, y); dlg:mousepressed(x, y, button); dlg:mousereleased(x, y, button)
--   dlg:keypressed(key, scancode, isrepeat); dlg:gamepadpressed(joystick, button)
--
-- Lazy fonts (newed in :new, never at require-time) keep it load-safe under tests/ui_load_spec.

local Scale = require("scale")
local Theme = require("ui.theme")
local Sound = require("models.sound")
local InputMode = require("input_mode")
local Sprite = require("models.sprite")
local Conversation = require("models.conversation")
local Locale = require("models.locale")
local Item = require("models.item")
local ButtonPrompt = require("ui.button_prompt")
local SpeechBox = require("ui.speech_box")
local ItemTooltip = require("ui.item_tooltip")
local Glyphs = require("ui.glyphs")       -- unseenDot: the red mark on an option with something behind it
local Debug = require("models.debug")
local utf8 = require("utf8") -- the typewriter reveals whole CHARACTERS, not bytes (CJK is multibyte)

local Dialogue = {}
Dialogue.__index = Dialogue

-- Fonts must cover whatever the current language needs -- the default LOVE font has no CJK glyphs,
-- so Japanese would render as tofu. Drop a Unicode TTF at assets/fonts/ui.ttf (e.g. Noto Sans JP,
-- which also covers Latin) and it is used for every dialogue font; without it we fall back to the
-- built-in font (fine for English). Lazy: only called from :new (never at require-time).
local function uiFont(size)
    -- Route through Theme so the dialogue face is baked dpi-aware (crisp when the window is
    -- maximised, see Theme.display) rather than at a fixed atlas size that softens on upscale.
    return Theme.display(size)
end

-- Text box geometry (a wide bar along the bottom), and how tall a portrait stands.
local BOX_MARGIN = 60
local BOX_H = 150
local BOX_BOTTOM_GAP = 24
-- Target portrait height; scaled down to fit its slot width if needed. A round 480 rather than the old
-- 470 so the one delivered picture divides cleanly at both of the sizes it is drawn at -- 480 here,
-- 7.5 board tiles, off a 1536px source (docs/commission-board-sprites.md).
local PORTRAIT_H = 480

-- How a cast entrance moves (see Dialogue:relayout / :updateStage). STAGE_EASE is an exponential
-- approach rate, so the slide is quick at the start and settles rather than stopping dead; the fade
-- is a shade slower than the slide so an arrival is still resolving as it reaches its mark.
--
-- The newcomer RISES into its slot rather than walking in from the screen edge. Walking in was built
-- first and is wrong: an arrival whose slot is anywhere but the end of the line has to cross the
-- members already standing there, and since they are sliding the other way at that exact moment, the
-- two pass straight through each other. A rise cannot collide with anything, and because the text box
-- is drawn over the portraits it doubles as the thing the newcomer rises from -- they come up from
-- behind it rather than appearing out of empty air.
local STAGE_EASE = 9
local STAGE_FADE = 4.5
local STAGE_RISE = 110 -- pixels below the mark an arriving portrait starts, hidden behind the box
local REVEAL_CPS = 45  -- typewriter speed, characters per second
local TYPE_MIN_GAP = 0.055 -- min seconds between typewriter key-taps, so a fast reveal doesn't machine-gun the cue
-- Over a live scene there is no room for a full VN cast, so the speaker is shown as a single small
-- bust at the box's right end, with the name plate on the left and the line reading out toward the face.
-- That panel is ui/speech_box.lua -- shared with the in-battle mentor (ui/tutorial_prompt.lua), which
-- speaks from the identical rectangle seconds after a lesson's opening scene leaves it.
local SIDE_PAD = SpeechBox.PAD

-- Greyed (inactive) portrait tint and its letter-box fallback fill; active is full colour.
local INACTIVE_TINT = { 0.34, 0.35, 0.42 }
local ACTIVE_TINT = { 1, 1, 1 }
local FALLBACK_ACTIVE = { 0.42, 0.45, 0.56 }
local FALLBACK_INACTIVE = { 0.20, 0.21, 0.27 }

-- A cast entry is either an id string ("character_rowan") or a table ({ id = "character_rowan", name = ..., slot = ..
-- }); a script node is authored positionally as { "<speaker>", "<text>", id = .., goto = .., choices
-- = { { "<text>", goto = .. }, .. } }. These normalize either shape to a table with `by`/`text`.
local function castEntry(raw)
    return type(raw) == "table" and raw or { id = raw }
end

-- Tints for a choice's outcome line: a gain reads green, a price reads red.
local GAIN_COLOR = { 0.60, 0.86, 0.52 }
local COST_COLOR = { 0.95, 0.55, 0.50 }

-- Describe what committing a choice's `effect` hands over, so the option can SAY what it grants
-- before it's picked (loot on the road is otherwise a blind gamble). Items are instantiated once,
-- here, so the label has the real item name and a hover can show its full tooltip; gold / heal /
-- restore / a max-HP cost read as short tinted lines. Returns nil for a choice that grants nothing.
local function rewardOf(effect)
    if not effect then return nil end
    local reward = { lines = {}, items = {} }
    if effect.grant then
        local ids = type(effect.grant) == "table" and effect.grant or { effect.grant }
        for _, id in ipairs(ids) do
            local ok, item = pcall(Item.instantiate, id)
            if ok and item then
                reward.items[#reward.items + 1] = item
                reward.lines[#reward.lines + 1] = { text = item.name or id, color = GAIN_COLOR }
            end
        end
    end
    if effect.gold then
        reward.lines[#reward.lines + 1] = { text = "+" .. effect.gold .. " gold", color = GAIN_COLOR }
    end
    if effect.heal then
        reward.lines[#reward.lines + 1] = { text = "+" .. effect.heal .. " HP", color = GAIN_COLOR }
    end
    if effect.restore then
        reward.lines[#reward.lines + 1] = { text = "Rest: fully restored", color = GAIN_COLOR }
    end
    if effect.maxHpCost then
        reward.lines[#reward.lines + 1] = { text = "-" .. effect.maxHpCost .. " max HP", color = COST_COLOR }
    end
    if #reward.lines == 0 then return nil end
    return reward
end

-- `startAt` is the id of the node to OPEN ON, rather than the top of the script. It exists for the
-- counters (models/counter.lua): a shopkeeper's scene ends at a desk of choices, each one naming a room,
-- and closing that room comes back HERE -- to the desk, not to the greeting. Without it every trip back
-- from a shelf replays the shopkeeper's flavour, which is the fastest way to make a player stop reading
-- a character.
--
-- An unresolvable label falls back to the top, which is the safe failure: a scene played from the start
-- is merely repetitive, where a scene that refused to start at all would be a door that does nothing.
-- That fallback also catches a node dropped by its own `when` -- so a desk node must never carry one,
-- since the desk is the one node in a counter scene that always exists.
function Dialogue.new(def, onComplete, convId, startAt)
    local self = setmetatable({}, Dialogue)
    self.convId = convId
    self.onComplete = onComplete
    -- Fired once with a choice's `effect` when that choice is committed (models/conversation.lua
    -- wires it to StoryEffect.apply against the active player). Nil for scenes with no effects.
    self.onEffect = def.onEffect
    self.done = false
    -- Title is authored inline (English) and localized under the stable id "title.<conv>".
    self.title = def.title and Locale.get(Locale.key.title(convId), def.title) or nil
    -- Played over a LIVE scene rather than against a backdrop -- a battle mid-turn, frozen behind it
    -- (see the village lesson's `opening`). The scene behind is the subject of the conversation, so
    -- this trades the full-screen VN staging for a text box that keeps it visible. See :draw.
    self.overScene = def.overScene == true

    self.titleFont = uiFont(22)
    self.nameFont = uiFont(20)
    self.choiceFont = uiFont(19)
    self.rewardFont = uiFont(14) -- the smaller "what you'll get" line under a choice
    self.fallbackFont = uiFont(64)

    -- Box rect: a wide bar along the bottom of the SCREEN by default, or wherever the caller put it.
    --
    -- An override exists because a full-width bar is only right when the whole screen is the scene's.
    -- Over a battle it reaches across the left button column and the combat panel both, covering two
    -- pieces of interface that have nothing to do with the conversation -- so states/battle.lua hands
    -- in the free gutter UNDER THE BOARD instead, the same rect its mentor panel already lives in
    -- (ui/tutorial_prompt.lua). The box then sits centred under the board, framed by the columns.
    local box = def.box
    self.boxX = box and box.x or BOX_MARGIN
    self.boxW = box and box.w or (Scale.WIDTH - BOX_MARGIN * 2)
    self.boxH = box and box.h or BOX_H
    self.boxY = box and box.y or (Scale.HEIGHT - BOX_H - BOX_BOTTOM_GAP)
    -- A conversation is a GLOBAL overlay, so it outlives the state under it and the logical space can
    -- change beneath a scene already playing (a window resized, a phone turned, a state that opts in
    -- to the short space switched to). The rect above was measured once; remember which space it was
    -- measured in, so fitToSpace can put it back inside a different one.
    self.spaceEpoch = Scale.spaceEpoch

    -- The spoken line's face, chosen AFTER the box is known because over a live scene the box is
    -- whatever the caller could spare. A full-screen bar is 150 tall and takes the authored 22; the
    -- gutter under an 8x8 board is about a hundred, and at 22 that is one wrapped row per page -- the
    -- village opening read out a clause at a time, a click per clause. SpeechBox.font steps down the
    -- ladder until three rows fit the room there actually is (measured, never scaled).
    if self.overScene then
        local _, _, _, th = SpeechBox.textArea(self.boxX, self.boxY, self.boxW, self.boxH)
        self.textFont = SpeechBox.font(th)
    else
        self.textFont = uiFont(22)
    end

    -- Normalize the positional script into { by, text, id, goto, name, portrait, choices } nodes so
    -- the rest of the widget reads named fields regardless of how the scene was authored.
    self.script = {}
    for i, raw in ipairs(def.script or {}) do
        local node = {
            by = raw.by or raw[1],
            text = raw.text or raw[2] or "",
            tag = raw.tag,         -- stable localization id, stamped by tools/extract_strings.lua
            id = raw.id,
            goto = raw.goto,
            name = raw.name,       -- ad-hoc speaker name (a narrator not in the cast)
            portrait = raw.portrait,
        }
        if raw.choices then
            node.choices = {}
            for j, c in ipairs(raw.choices) do
                -- `effect` is a declarative side-effect applied when this choice is committed
                -- (grant an item, restore, set a story flag -- see models/story_effect.lua). It is
                -- carried through untouched; the applier lives outside this widget.
                -- `answer` is what this option MEANS to whoever opened the scene, reported back
                -- through the completion callback (models/conversation.lua). An `effect` changes the
                -- player; an answer changes what the caller does next -- a floor's errand asks whether
                -- to fight it at all, and "accept" is not a thing to grant, it is a branch to take.
                -- Carried through untouched, like `effect`; this widget never reads its value.
                -- `news` is the red dot: something is waiting behind this option RIGHT NOW -- a body
                -- to mend, a hex to lift, a find nobody has read, stock nobody has looked at. Stamped
                -- by models/conversation.lua from a set the caller put on the context, never authored,
                -- and asked again on every pass through a counter's desk -- so it goes out on the visit
                -- the player deals with the thing (models/offer.lua's Offer.news). Carried through
                -- untouched, like `answer`; the widget only draws it.
                node.choices[j] = { text = c.text or c[1] or "", tag = c.tag, goto = c.goto,
                                    answer = c.answer, news = c.news,
                                    effect = c.effect, reward = rewardOf(c.effect) }
            end
        end
        self.script[i] = node
    end

    -- Resolve the persistent cast once: name + loaded portrait image, positioned at evenly
    -- spaced slots across the width (or an explicit `slot`). `image` is a love.Image when the
    -- art exists, else the path string (Sprite.load is tolerant) -> the letter-box fallback.
    self.cast = {}
    self.castById = {}
    local entries = def.cast or {}
    for i, raw in ipairs(entries) do
        local entry = castEntry(raw)
        local who = Conversation.speaker(entry.id, entry)
        local member = {
            id = entry.id,
            name = who.name,
            image = Sprite.load(who.portrait),
            slot = entry.slot,
            -- `enters` holds a member OFF STAGE until their first line, so somebody who arrives
            -- partway through a scene arrives instead of having been standing there all along. The
            -- fire in the prologue is the case it was built for: the knight who comes running to it is
            -- worth nothing if she has been standing in the room since the first domestic line.
            present = not entry.enters,
            fade = entry.enters and 0 or 1,
        }
        self.cast[i] = member
        self.castById[entry.id] = member
    end
    self:relayout(true)

    -- The blueprint file this scene was authored in, for the development-only "edit this scene"
    -- control in the footer (see :sourceRect / :openSource). nil in a release build, and nil for a
    -- scene played without an id -- there is nothing to open.
    self.sourcePath = Debug.enabled and convId and Conversation.source(convId) or nil

    -- Conversation.nextIndex from node 0 IS the "index of this label" lookup -- the one graph-walk rule,
    -- asked here rather than re-implemented, so a desk label and a `goto` label can never resolve
    -- differently.
    self.index = (startAt and Conversation.nextIndex(self.script, 0, startAt)) or 1
    self:startNode()
    return self
end

-- An entry's (a node's or a choice's) display text. The author writes only inline English; the
-- extraction tool stamps a stable `tag`, and translations live under "line.<conv>.<tag>". At runtime
-- the current language's translation (keyed by that id) is used, falling back to the inline English,
-- with `{name}` substituted after. The rule itself lives in Locale.text -- the tutorial's speech
-- bubble renders authored lines too, and both must resolve them identically.
function Dialogue:textOf(entry)
    return Locale.text(self.convId, entry)
end

-- The rectangle the spoken line is laid out in, as x, y, w, h -- the single source of truth for both
-- pagination (:paginate) and drawing (:draw), so a page is measured against exactly the box it renders
-- into. Over a live scene the width stops short of the side bust standing at the right end; the height
-- stops short of the footer control hints along the bottom (drawn at boxH - 26).
function Dialogue:textArea()
    -- Over a live scene the rect is the shared panel's, to the pixel -- see ui/speech_box.lua. It is
    -- wider than this one and starts higher: the name plate is pinned to a fixed spot on the top edge
    -- rather than floating to wherever the speaker is standing, so the first row sits flush under it.
    -- The footer hints are reserved out of the bottom there too (SpeechBox.footerH), by the panel
    -- rather than by this file, so the mentor's standing line clears them identically.
    if self.overScene then
        return SpeechBox.textArea(self.boxX, self.boxY, self.boxW, self.boxH)
    end
    local x = self.boxX + 28
    local w = self.boxW - 56
    local y = self.boxY + 22
    local h = self.boxH - (y - self.boxY) - 34 -- leave 8px above the footer hints at boxH - 26
    return x, y, w, h
end

-- Split a node's line into pages that each fit the text box, so a long line reads out a page at a time
-- (advanced with the same gesture as moving between nodes) instead of overflowing the bottom of the box
-- and running under the footer hints. Wraps the whole line to the box width, then groups the wrapped
-- rows into pages of as many rows as the box is tall. A line that already fits is a single page.
function Dialogue:paginate(text)
    local _, _, w, h = self:textArea()
    local lineH = self.textFont:getHeight()
    local maxLines = math.max(1, math.floor(h / lineH))
    local _, rows = self.textFont:getWrap(text, w)
    if #rows <= maxLines then return { text } end
    local pages = {}
    for i = 1, #rows, maxLines do
        local group = {}
        for j = i, math.min(i + maxLines - 1, #rows) do group[#group + 1] = rows[j] end
        pages[#pages + 1] = table.concat(group, "\n")
    end
    return pages
end

-- Begin (or restart) the current node: paginate its line, show the first page, and reset any choice
-- selection. The typewriter and the visible slice work on the CURRENT page (self.pageText), not the
-- whole line, so a multi-page node reveals and advances one page at a time (see :confirm).
-- Spread the cast that is CURRENTLY on stage evenly across the width. Called once at construction
-- (snapped) and again whenever somebody walks on, which is what makes the others move over for them.
--
-- The denominator is the members present, not the whole authored cast, so a scene nobody enters
-- late in lays out exactly as it always did -- everyone is present on frame one and the two counts
-- are the same number. Holding an empty gap for an absent member was the alternative and it reads
-- worse: a hole in a four-person line is a missing portrait, not an anticipated one.
function Dialogue:relayout(snap)
    local present = {}
    for _, m in ipairs(self.cast) do
        if m.present then present[#present + 1] = m end
    end
    local n = #present
    for i, m in ipairs(present) do
        m.targetX = Scale.WIDTH * (m.slot or i) / (n + 1)
        -- Anyone whose slot is being computed for the first time lands ON it; only members already
        -- standing somewhere slide, which is what keeps an arrival from travelling sideways.
        if snap or not m.centerX then m.centerX = m.targetX end
    end
end

-- Ease every present member toward its slot and fade in anyone who just arrived. Runs on the real
-- frame BEFORE update's typewriter early-out, so the stage keeps moving while a finished line waits
-- for the player to advance it.
function Dialogue:updateStage(dt)
    local k = 1 - math.exp(-STAGE_EASE * dt)
    for _, m in ipairs(self.cast) do
        if m.present then
            if m.targetX and m.centerX ~= m.targetX then
                m.centerX = m.centerX + (m.targetX - m.centerX) * k
                if math.abs(m.targetX - m.centerX) < 0.5 then m.centerX = m.targetX end
            end
            if (m.fade or 1) < 1 then m.fade = math.min(1, (m.fade or 1) + dt * STAGE_FADE) end
            if (m.rise or 0) > 0 then
                m.rise = m.rise * (1 - k)
                if m.rise < 0.5 then m.rise = 0 end
            end
        end
    end
end

function Dialogue:startNode()
    local node = self.script[self.index]
    -- Whoever is speaking is on stage by definition: a member authored `enters` walks on here, the
    -- first time they have a line. Keyed off SPEAKING rather than off a node index because an index
    -- would rot the moment anyone reordered or inserted a line, and this file is rewritten wholesale
    -- by tools/extract_strings.lua every time a new line is stamped.
    local arriving = node and node.by and self.castById[node.by]
    if arriving and not arriving.present then
        arriving.present = true
        self:relayout()
        arriving.rise = STAGE_RISE -- comes up from behind the text box onto the mark relayout just gave them
    end
    self.pages = self:paginate(self:textOf(node))
    self.page = 1
    self:startPage()
    self.choiceSel = 1
    -- Precompute choice option rects for mouse hit-testing (built in draw when first shown).
    self.choiceRects = nil
end

-- (Re)start the typewriter on the current page.
function Dialogue:startPage()
    self.reveal = 0
    self.revealDone = false
    self.typeClock = 0 -- throttle accumulator for the typewriter key-tap (see :tickTypewriter)
    self.pageText = self.pages[self.page] or ""
    self.textLen = utf8.len(self.pageText) or #self.pageText -- length in characters, for the reveal
end

function Dialogue:currentNode()
    return self.script[self.index]
end

-- Whether the current node is waiting on a player choice (only once the whole line -- its last page --
-- has fully revealed, so the choices don't appear while an earlier page is still on screen).
function Dialogue:choicesActive()
    local node = self:currentNode()
    return self.revealDone and self.page >= #self.pages and node and node.choices ~= nil
end

-- Move to the next node (following `gotoLabel`), or finish the scene when there is none.
function Dialogue:advance(gotoLabel)
    local nextIdx = Conversation.nextIndex(self.script, self.index, gotoLabel)
    if nextIdx then
        self.index = nextIdx
        self:startNode()
    else
        self:finish()
    end
end

-- The scene is over -- played out, or escaped from. `self.answer` is the answer given to the last
-- question that carried one, and NIL when the player never answered: escape and B end a scene from
-- anywhere, including from in front of the choices. A caller that asked a question has to read that
-- as the cancelling answer, because cancel is what those two buttons mean everywhere else.
function Dialogue:finish()
    if self.done then return end
    self.done = true
    if self.onComplete then self.onComplete(self.answer) end
end

-- ---------------------------------------------------------------------------
-- Jump to source (development builds only)
-- ---------------------------------------------------------------------------
-- Every scene carries its own file, one click away, at the left end of the footer the control hints
-- already share. A line that reads wrong reads wrong WHILE IT IS ON SCREEN, and the id in the corner
-- of the screen is not the thing that needs fixing -- the file is, and until now finding it meant
-- guessing which of data/conversations' folders the id was filed under. So this names the file, opens
-- it, and (when the editor takes a line) lands on the line being spoken.
--
-- Mouse + F2 rather than the project's usual three inputs: a pad cannot type, so a control whose
-- entire purpose is to hand the scene to a text editor has nothing to offer one. It is gated on
-- Debug.enabled at construction, so a release build never draws it and never binds the key.

-- The footer control's segment list -- glyph + the file's own name, which is what you would have
-- searched for anyway. Nil when there is no file to open.
function Dialogue:sourceSegments()
    -- A short box has no footer for it to share: the key still opens the file.
    if not self.sourcePath or self:shortBox() then return nil end
    local name = self.sourcePath:match("([^/]+)$") or self.sourcePath
    -- A NARROW BOX (a lesson's opening, speaking from the battle's left column) has no room for the
    -- file name beside Advance and Skip: the name gives way to a bare "edit", so the pills never
    -- print over each other. The key still opens the same file.
    local room = (self.overScene and (self:sideBustLeft() - SIDE_PAD - self.boxX) or (self.boxW - 24)) - 28
    local full = { { glyph = "F2", label = name, color = Theme.cursor } }
    if ButtonPrompt.width(full) + 24 + ButtonPrompt.width(self:hintSegments()) > room then
        return { { glyph = "F2", label = "edit", color = Theme.cursor } }
    end
    return full
end

-- Its clickable rect, measured off the same row the hints are drawn on. Padded a little vertically
-- so the pill is not a 16px-tall mouse target.
function Dialogue:sourceRect()
    local segs = self:sourceSegments()
    if not segs then return nil end
    local w = ButtonPrompt.width(segs)
    local y = self:hintY()
    return { x = self.boxX + 28, y = y - 6, w = w, h = ButtonPrompt.height() + 10 }
end

-- ADVANCE and SKIP: the footer row, and both of them are things you press.
--
-- They used to be hints and nothing else -- a row naming Enter and Esc -- and that failed two
-- devices at once. A touchscreen has neither key, so a phone could not leave a scene at all (it was
-- given a plate of its own here, and was the only device that had one); and a mouse is meant to
-- play the whole game without reaching for the keyboard, which a scene skippable only by Esc is
-- not. So the row IS the control now, on every device: each segment is a button, and its glyph goes
-- on naming the key that does the same thing wherever there is one.
function Dialogue:hintSegments()
    local choosing = self:choicesActive()
    return {
        { glyph = InputMode.pick("A", "Tap", choosing and "Enter" or "Click"),
          label = choosing and "Choose" or "Advance", action = "confirm" },
        { glyph = InputMode.pick("B", "Tap", "Esc"), label = "Skip", action = "skip" },
    }
end

-- The band the row is laid out in: right-aligned inside the box, pulled in ahead of the side bust
-- over a live scene, and starting where the development-only source control stops -- so a long file
-- name pushes the buttons along instead of printing underneath them.
function Dialogue:hintRow()
    if self:shortBox() then
        local w = SpeechBox.controlsW()
        return self.boxX + self.boxW - SpeechBox.PAD - w, self:hintY(), w
    end
    local x = self.boxX
    local w = self.overScene and (self:sideBustLeft() - SIDE_PAD - self.boxX) or (self.boxW - 24)
    local src = self:sourceRect()
    if src then
        local right = src.x + src.w + 24
        w = w - (right - x)
        x = right
    end
    return x, self:hintY(), w
end

-- One rect per footer button, carrying the action it commits.
--
-- Grown by exactly the gap the footer band already reserves either side of the pills (speech_box's
-- FOOTER_GAP / FOOTER_BOTTOM) and not a pixel more. A taller target would be kinder to a thumb and
-- reach up into the last row of the LINE, where Skip -- which ends the scene -- would be sitting
-- under the text you were reading.
local HINT_PAD = 4

function Dialogue:hintRects()
    local x, y, w = self:hintRow()
    local segs = self:hintSegments()
    local rects = ButtonPrompt.rects(segs, x, y, w, { align = "right", pad = HINT_PAD })
    for i, r in ipairs(rects) do r.action = segs[i].action end
    return rects
end

-- The row the footer controls are drawn on. Inside the box, on both surfaces.
--
-- Over a live scene it used to STRADDLE the bottom edge -- the box there is the gutter under the
-- board and every row it gives up is a row of the line, so the hints stepped off the paper rather
-- than eat one. Reported as exactly what it looks like: buttons hanging out of the box. The row is
-- inside now, and the band it needs is reserved out of the text area (SpeechBox.footerH), which is
-- what keeps a page of the line from being measured into the pixels the hints print on.
function Dialogue:hintY()
    if self.overScene then return SpeechBox.footerY(self.boxY, self.boxH) end
    return self.boxY + self.boxH - 26
end

-- Open the scene's file at the current line. The path is printed as well as opened: if no editor
-- answers (nothing associated with .lua, no `code`, no $LOVETACTICS_EDITOR), the console still says
-- exactly where to go, which is the whole ask minus the convenience.
function Dialogue:openSource()
    if not self.sourcePath then return end
    local line = Conversation.sourceLine(self.convId, self:currentNode()) or 1
    print(("dialogue: %s:%d"):format(self.sourcePath, line))
    Debug.openFile(self.sourcePath, line)
end

-- The one "advance / confirm" gesture, shared by Enter/Space, gamepad A/Start, and a box click:
--   * mid-reveal      -> snap the typewriter to the full page (let the reader catch up)
--   * more pages left -> turn to the next page of a long line
--   * awaiting choice -> commit the highlighted choice (jump to its `goto`)
--   * otherwise       -> advance past this node (following the node's own `goto`)
function Dialogue:confirm()
    if not self.revealDone then
        self.reveal = self.textLen
        self.revealDone = true
        return
    end
    if self.page < #self.pages then
        self.page = self.page + 1
        self:startPage()
        return
    end
    local node = self:currentNode()
    if node and node.choices then
        local choice = node.choices[self.choiceSel]
        -- Apply the choice's outcome (loot, story flag, a tradeoff) before following its branch,
        -- so a scene that shows the reward on the next node has already granted it.
        if choice and choice.effect and self.onEffect then self.onEffect(choice.effect) end
        -- The LAST answer given wins, and a scene that asks nothing gives none. Recorded rather than
        -- reported here because the caller acts when the scene is over, not mid-line: an errand
        -- accepted three lines from the end still has three lines to play before the fight.
        if choice and choice.answer then self.answer = choice.answer end
        self:advance(choice and choice.goto)
        return
    end
    self:advance(node and node.goto)
end

function Dialogue:moveChoice(delta)
    local node = self:currentNode()
    if not (self:choicesActive() and node.choices) then return end
    local count = #node.choices
    self.choiceSel = (self.choiceSel - 1 + delta) % count + 1
end

-- Whether any character in the half-open range (fromChar, toChar] of the current page is non-space,
-- so a tick that only uncovered whitespace stays silent -- a run of spaces reads as a pause, not a
-- stutter. Byte offsets are taken on CHARACTER boundaries (utf8) so a multibyte glyph is never split.
function Dialogue:inkBetween(fromChar, toChar)
    local s = utf8.offset(self.pageText, fromChar + 1)
    if not s then return false end
    local e = (utf8.offset(self.pageText, toChar + 1) or (#self.pageText + 1)) - 1
    return self.pageText:sub(s, e):find("%S") ~= nil
end

-- The soft key-tap under the typewriter reveal. Fired for characters newly uncovered since the last
-- tap, but throttled to TYPE_MIN_GAP so a fast reveal (or a low frame rate uncovering several chars in
-- one frame) taps at a human cadence rather than a machine-gun. Silent over whitespace and until
-- assets/audio/ui/type.ogg lands (models/sound.lua); a little pitch jitter keeps it from sounding
-- perfectly mechanical.
function Dialogue:tickTypewriter(fromChar, toChar, dt)
    self.typeClock = (self.typeClock or 0) + dt
    if toChar <= fromChar or self.typeClock < TYPE_MIN_GAP then return end
    if not self:inkBetween(fromChar, toChar) then return end
    self.typeClock = 0
    Sound.play("ui.type", { pitch = 0.94 + love.math.random() * 0.12 })
end

function Dialogue:update(dt)
    self:updateStage(dt)
    if self.revealDone then return end
    local before = math.floor(self.reveal)
    self.reveal = self.reveal + dt * REVEAL_CPS
    if self.reveal >= self.textLen then
        self.reveal = self.textLen
        self.revealDone = true
    end
    self:tickTypewriter(before, math.floor(self.reveal), dt)
end

-- ---------------------------------------------------------------------------
-- Input
-- ---------------------------------------------------------------------------

-- A HELD KEY IS ONE PRESS, NOT A BURST OF THEM.
--
-- LOVE repeats `keypressed` at the OS rate for as long as a key is down, and main.lua forwards those
-- repeats here with everything else. Nothing told them apart from real presses, so the key that OPENS a
-- scene ran straight on into it: Enter walks into the card the coach bubble is pointing at -- wearing an
-- "Enter" cap that promises exactly that -- the house opens its one-time greeting, and the repeats of
-- that same physical press confirm their way through it. Measured on the Undercroft: twelve repeats
-- spend the greeting, four more spend the counter scene, and the next one answers the desk. Half a
-- second of holding costs a scene that never plays again -- models/vendor_visit.lua records the visit
-- BEFORE the greeting plays, by design, so there is nothing left to replay.
--
-- Dropped for every key rather than only the confirming ones. A choice list is four options tall and a
-- line is one keypress long; there is nothing in a scene a held key should be walking.
--
-- The pad needs no such guard: a gamepad button fires once and LOVE repeats nothing.
function Dialogue:keypressed(key, _, isrepeat)
    if isrepeat then return end
    if key == "escape" then
        self:finish()
    elseif key == "up" or key == "w" then
        self:moveChoice(-1)
    elseif key == "down" or key == "s" then
        self:moveChoice(1)
    elseif key == "return" or key == "kpenter" or key == "space" then
        self:confirm()
    elseif key == "f2" then
        self:openSource() -- development builds only; no-op when there is no file (see :openSource)
    end
end

function Dialogue:gamepadpressed(joystick, button)
    if button == "b" then
        self:finish()
    elseif button == "dpup" then
        self:moveChoice(-1)
    elseif button == "dpdown" then
        self:moveChoice(1)
    elseif button == "a" or button == "start" then
        self:confirm()
    end
end

function Dialogue:mousemoved(x, y)
    self.mouseX, self.mouseY = x, y
    -- Hover a choice option to highlight it, so mouse and keyboard stay in sync.
    if self:choicesActive() and self.choiceRects then
        for i, r in ipairs(self.choiceRects) do
            if x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h then
                self.choiceSel = i
                break
            end
        end
    end
end

local function pointIn(r, x, y)
    return r and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h
end

-- Everything a pointer can act on, in one place -- so a mouse (which acts on the press) and a finger
-- (which acts on the release) are answering the same question and cannot drift apart.
function Dialogue:pressAt(x, y)
    -- The debug "edit this scene" control is tested FIRST: it sits inside the box, and every other
    -- click in the box advances the line, so anything but first-refusal would skip a line each time
    -- the file was opened.
    if pointIn(self:sourceRect(), x, y) then
        self:openSource()
        return
    end
    -- ...and the footer's own buttons, for the same reason: they sit inside the box, where every
    -- other press advances the line.
    for _, r in ipairs(self:hintRects()) do
        if pointIn(r, x, y) then
            if r.action == "skip" then self:finish() else self:confirm() end
            return
        end
    end
    -- A click on a choice option commits it; a click anywhere else advances the line.
    if self:choicesActive() and self.choiceRects then
        for i, r in ipairs(self.choiceRects) do
            if pointIn(r, x, y) then
                self.choiceSel = i
                self:confirm()
                return
            end
        end
        -- Mid-choice, a stray click shouldn't advance past the prompt -- only snap the reveal.
        if not self.revealDone then self:confirm() end
        return
    end
    self:confirm()
end

-- A FINGER DECIDES NOTHING ON THE PRESS, and that is what made a phone ask twice for every choice.
--
-- There is no mouse under a touchscreen: SDL invents one, and the position it presses at is the one
-- it was already holding -- the motion carrying the finger's own position arrives with the tap, not
-- before it. So the first tap pressed wherever the LAST one had been (empty box, and nothing
-- happened) while its motion moved the highlight onto the option under the thumb; the second tap
-- then pressed at the first tap's position, which by now was that option, and committed it. Two taps
-- to choose, and worse than slow: change your mind between them and the press commits the option you
-- have just moved OFF, since that is the position it is still carrying.
--
-- The release does not have this problem -- by then the motion has landed -- which is why every other
-- touch surface in the game already acts there (ui/overworld_map.lua's tap-or-swipe, the board's
-- drag). This one was the exception, so it is the one that had to be tapped twice. A mouse is
-- untouched: its press is exactly where it says it is, and waiting for the button to come back up
-- would only add lag to every line of every scene.
function Dialogue:mousepressed(x, y, button)
    if button ~= 1 then return end
    if InputMode.touch then
        self.pendingTap = true
        return
    end
    self:pressAt(x, y)
end

function Dialogue:mousereleased(x, y, button)
    if button ~= 1 or not self.pendingTap then return end
    self.pendingTap = nil
    self:pressAt(x, y)
end

-- Hand over a choice option or a footer button; arrow elsewhere. See ui/cursor.lua.
function Dialogue:cursorKind(x, y)
    if pointIn(self:sourceRect(), x, y) then return "hand" end
    for _, r in ipairs(self:hintRects()) do
        if pointIn(r, x, y) then return "hand" end
    end
    if self:choicesActive() and self.choiceRects then
        for _, r in ipairs(self.choiceRects) do
            if pointIn(r, x, y) then return "hand" end
        end
    end
    return "arrow"
end

-- ---------------------------------------------------------------------------
-- Draw
-- ---------------------------------------------------------------------------

-- One cast member's portrait, standing on the box's top edge. `active` draws it in full colour;
-- otherwise it is greyed (a dark tint multiply on the image, a dim fill on the fallback box).
function Dialogue:drawPortrait(member, active)
    -- Nobody who has not walked on yet (see `enters`) is drawn at all; `fade` carries the arrival.
    if not member.present then return end
    local a = member.fade or 1
    local image = member.image
    -- Feet rest just inside the top of the text box; `rise` sinks an arriving portrait below that
    -- and eases back to 0, and since the box is drawn after the cast it hides the part still under it.
    local baseY = self.boxY + 20 + (member.rise or 0)
    if type(image) == "userdata" then
        local sw, sh = image:getDimensions()
        local scale = math.min(PORTRAIT_H / sh, (self.boxW / (#self.cast + 1)) / sw * 1.4)
        local tint = active and ACTIVE_TINT or INACTIVE_TINT
        love.graphics.setColor(tint[1], tint[2], tint[3], a)
        -- Origin at bottom-centre so the portrait hangs from baseY at its slot's centre.
        love.graphics.draw(image, member.centerX, baseY, 0, scale, scale, sw / 2, sh)
    else
        local w, h = 150, 300
        local fill = active and FALLBACK_ACTIVE or FALLBACK_INACTIVE
        love.graphics.setColor(fill[1], fill[2], fill[3], a)
        love.graphics.rectangle("fill", member.centerX - w / 2, baseY - h, w, h, 8, 8)
        love.graphics.setFont(self.fallbackFont)
        love.graphics.setColor(active and 0.92 or 0.5, active and 0.92 or 0.5, active and 0.96 or 0.55, a)
        -- First CHARACTER of the name (not first byte) -- a multibyte glyph must not be cut apart.
        local name = member.name or "?"
        local initial = name:sub(1, (utf8.offset(name, 2) or (#name + 1)) - 1)
        love.graphics.printf(initial, member.centerX - w / 2, baseY - h / 2 - 40, w, "center")
    end
end

-- Left edge of the over-scene bust's column. Everything else in the box (the line, the name plate,
-- the footer hints, the choice list) stops short of it, so one place decides where that column is.
function Dialogue:sideBustLeft()
    return SpeechBox.bustLeft(self.boxX, self.boxW, self.boxH)
end

-- A short over-scene box (the strip under the battle board) is one row: the controls take the box's
-- right-hand column rather than a footer band under the line. See ui/speech_box.lua's SHORT.
function Dialogue:shortBox()
    return self.overScene and SpeechBox.isShort(self.boxH)
end

-- Put the box back inside the live space if the space moved under it.
--
-- The box may have been handed in by a caller (states/battle.lua's mentor strip) and measured against
-- a space that is no longer current, in which case it can be wider than the screen or hanging off the
-- bottom of it. Clamping rather than recomputing, because a caller that placed the box deliberately
-- should keep its placement wherever it still fits -- this only pulls it back inside.
function Dialogue:fitToSpace()
    if self.spaceEpoch == Scale.spaceEpoch then return end
    self.spaceEpoch = Scale.spaceEpoch
    self.boxW = math.min(self.boxW, Scale.WIDTH - BOX_MARGIN * 2)
    self.boxH = math.min(self.boxH, Scale.HEIGHT - BOX_BOTTOM_GAP * 2)
    self.boxX = math.max(BOX_MARGIN, math.min(self.boxX, Scale.WIDTH - self.boxW - BOX_MARGIN))
    self.boxY = math.max(BOX_BOTTOM_GAP, math.min(self.boxY, Scale.HEIGHT - self.boxH - BOX_BOTTOM_GAP))
    -- The face was chosen for the old box (see the constructor): re-ask, or a shorter box wraps its
    -- three rows into four and prints the last one past its own bottom edge.
    if self.overScene then
        local _, _, _, th = SpeechBox.textArea(self.boxX, self.boxY, self.boxW, self.boxH)
        self.textFont = SpeechBox.font(th)
    end
end

function Dialogue:draw()
    self:fitToSpace()
    -- Dim the frozen screen behind so the text reads. An OVER-SCENE conversation dims far less: what
    -- is behind it is not a backdrop to be pushed away, it is the thing being talked about.
    love.graphics.setColor(0, 0, 0, self.overScene and 0.18 or 0.4)
    love.graphics.rectangle("fill", 0, 0, Scale.WIDTH, Scale.HEIGHT)

    local node = self:currentNode()
    local activeId = node and node.by

    -- Cast: inactive members first, the active speaker last so it sits on top.
    --
    -- Skipped over a live scene, which shows the speaker as a small bust inside the box instead. A
    -- bottom-anchored VN bust is nearly half the screen tall and stands in the middle of it, which is
    -- exactly where a battlefield keeps its battle -- the first cut of the village opening put
    -- Rowan's portrait squarely over the party and the two imps the scene is pointing at. So the
    -- speaker moves into the box's right end, beside her own line, the way the in-battle mentor
    -- panel frames her -- which is the same panel, ui/speech_box.lua.
    --
    -- Only the BATTLE opening uses this mode. A scene over the overworld keeps the ordinary staging
    -- (prologue_ruins) -- a fogged map is not a board being read tile by tile, and the story scenes
    -- either side of it are staged that way, so it would be the odd one out.
    local activeMember = activeId and self.castById[activeId]
    if not self.overScene then
        -- A blank-named member is a NARRATOR (conversation_prologue_opening): it has no body to stand on
        -- the box, so it draws no bust rather than a grey placeholder.
        local function onStage(m) return m and m.name and m.name:match("%S") end
        for _, member in ipairs(self.cast) do
            if member.id ~= activeId and onStage(member) then self:drawPortrait(member, false) end
        end
        if onStage(activeMember) then self:drawPortrait(activeMember, true) end
    end

    -- Scene title, top-left -- suppressed over a live scene, where that corner belongs to whatever
    -- is already running (the battle keeps its own controls there).
    local Theme = require("ui.theme")
    if self.title and not self.overScene then
        love.graphics.setFont(self.titleFont)
        Theme.set(Theme.accentAmber)
        love.graphics.print(self.title, 40, 28)
    end

    local speakerName = (activeMember and activeMember.name)
        or (node and node.name)
        or (activeId and Conversation.speaker(activeId, node).name)

    -- The text box. Over a live scene the whole panel -- fill, frame, the bust standing at the right
    -- end, the name plate at the left -- is ui/speech_box.lua, which the in-battle mentor draws through
    -- as well: the lesson's opening scene hands off to her standing instruction in the same
    -- rectangle, and the two must be one object rather than two that look alike.
    if self.overScene then
        SpeechBox.draw(self.boxX, self.boxY, self.boxW, self.boxH, {
            name = speakerName,
            bust = activeMember ~= nil,
            portrait = activeMember and activeMember.image,
        })
    else
        Theme.set(Theme.panel, 0.94)
        love.graphics.rectangle("fill", self.boxX, self.boxY, self.boxW, self.boxH, Theme.R, Theme.R)
        Theme.set(Theme.frame)
        love.graphics.rectangle("line", self.boxX, self.boxY, self.boxW, self.boxH, Theme.R, Theme.R)

        -- Speaker name plate, sitting on the top edge of the box near the active speaker's slot --
        -- which is out on the screen here, where the cast is standing. A blank name is a NARRATOR
        -- (conversation_prologue_opening): no plate at all, rather than an empty box.
        if speakerName and speakerName:match("%S") then
            love.graphics.setFont(self.nameFont)
            local plateW = self.nameFont:getWidth(speakerName) + 36
            local plateX = (activeMember and activeMember.centerX or self.boxX + 120) - plateW / 2
            plateX = math.max(self.boxX, math.min(plateX, self.boxX + self.boxW - plateW))
            local plateY = self.boxY - 20
            Theme.set(Theme.slot)
            love.graphics.rectangle("fill", plateX, plateY, plateW, 32, Theme.R, Theme.R)
            Theme.set(Theme.frame)
            love.graphics.rectangle("line", plateX, plateY, plateW, 32, Theme.R, Theme.R)
            Theme.set(Theme.accentAmber)
            love.graphics.printf(speakerName, plateX, plateY + 5, plateW, "center")
        end
    end

    -- The (revealed slice of the) current PAGE -- sliced on a CHARACTER boundary so a multibyte glyph
    -- is never cut mid-sequence (which would be invalid UTF-8). A long line is paginated in :startNode
    -- to fit the box, so what is drawn here always sits inside it. Laid out in the same rect :paginate
    -- measured against (:textArea), so a page never wraps to more rows than it was split for.
    local chars = math.floor(self.reveal)
    local byteEnd = (chars >= self.textLen) and #self.pageText or ((utf8.offset(self.pageText, chars + 1) or 1) - 1)
    local shown = self.pageText:sub(1, byteEnd)
    love.graphics.setFont(self.textFont)
    local textX, textY, textW = self:textArea()
    if node and node.system then
        -- A system banner -- a party join, "[<name> has joined your Party]". It has no speaker (so no
        -- portrait and no name plate were drawn), and reads as an announcement rather than a spoken
        -- line: centred in the box and in the party accent, the same gold the recruit toast used.
        Theme.set(Theme.accentAmber)
        love.graphics.printf(shown, textX, self.boxY + self.boxH / 2 - self.textFont:getHeight() / 2, textW, "center")
    else
        Theme.set(Theme.ink)
        love.graphics.printf(shown, textX, textY, textW, "left")
    end

    -- Branching choices, listed on the right side of the box once the line is out. A choice whose
    -- text wraps to several lines gets a taller box, and the stack is measured from those heights --
    -- a fixed 34px slot clipped long options and let the next one overlap them (a two-line choice
    -- would collide with the choice above it).
    self.choiceRects = nil
    if self:choicesActive() then
        self.choiceRects = {}
        local choices = node.choices
        local cw = 360
        local textW = cw - 24
        local lineH = self.choiceFont:getHeight()
        local rewardH = self.rewardFont:getHeight()
        local vpad = 7      -- padding above and below the text inside a choice box
        local rewardGap = 3 -- between the choice text and its outcome line(s)
        local gap = 8       -- vertical gap between stacked choices
        local right = self.overScene and (self:sideBustLeft() - SIDE_PAD) or (self.boxX + self.boxW - 24)
        local cx = right - cw
        -- Measure each choice's wrapped height first (the option text PLUS any outcome lines), then
        -- stack the whole block upward from the box's top edge so the tallest option still clears it.
        local texts, heights, total = {}, {}, 0
        for i, choice in ipairs(choices) do
            local text = self:textOf(choice)
            local _, lines = self.choiceFont:getWrap(text, textW)
            local h = math.max(1, #lines) * lineH
            if choice.reward then h = h + rewardGap + #choice.reward.lines * rewardH end
            h = h + vpad * 2
            texts[i] = text
            heights[i] = h
            total = total + h + (i > 1 and gap or 0)
        end
        local cy = self.boxY - 12 - total
        for i, choice in ipairs(choices) do
            local ch = heights[i]
            local selected = i == self.choiceSel
            love.graphics.setColor(selected and 0.24 or 0.12, selected and 0.28 or 0.14, selected and 0.4 or 0.2, 0.95)
            love.graphics.rectangle("fill", cx, cy, cw, ch, 6, 6)
            love.graphics.setColor(selected and 0.7 or 0.4, selected and 0.78 or 0.45, selected and 0.95 or 0.6)
            love.graphics.rectangle("line", cx, cy, cw, ch, 6, 6)
            love.graphics.setFont(self.choiceFont)
            love.graphics.setColor(selected and 1 or 0.8, selected and 1 or 0.8, selected and 1 or 0.85)
            local _, tlines = self.choiceFont:getWrap(texts[i], textW)
            love.graphics.printf(texts[i], cx + 12, cy + vpad, textW, "left")
            -- The outcome line(s): what committing this choice hands over (an item name, gold, HP...),
            -- tinted green for a gain and red for a price. An item's full stats are one hover away.
            if choice.reward then
                love.graphics.setFont(self.rewardFont)
                local ry = cy + vpad + math.max(1, #tlines) * lineH + rewardGap
                for _, ln in ipairs(choice.reward.lines) do
                    local c = ln.color
                    love.graphics.setColor(c[1], c[2], c[3], selected and 1 or 0.85)
                    love.graphics.printf(ln.text, cx + 12, ry, textW, "left")
                    ry = ry + rewardH
                end
            end
            -- THE UNSEEN DOT, top-right of the option's own plate, drawn last so it sits over the
            -- plate and its border -- the same mark in the same corner ui/menu.lua's rows and the
            -- city's own door plates wear (ui/glyphs.lua). A desk of four rooms is otherwise four
            -- identical lines, and the player has to open all of them to find out which one wants
            -- them today.
            if choice.news then Glyphs.unseenDot(cx + cw - 10, cy + 10, 4) end
            self.choiceRects[i] = { x = cx, y = cy, w = cw, h = ch, reward = choice.reward }
            cy = cy + ch + gap
        end

        -- Full item tooltip for the highlighted choice's reward (the first item, if it grants one).
        -- Anchored just LEFT of the choice column so it doesn't cover the options, and driven by the
        -- selection -- which keyboard and gamepad move -- so it works three-input.
        --
        -- With a pointer live it takes a real HOVER rather than just the selection: the first option
        -- is highlighted the moment the choices appear, and a selection-driven panel would open over
        -- the scene before the player had pointed at anything. A finger is exempt -- it has no hover,
        -- and a tap commits the choice outright -- so touch keeps following the selection.
        local sel = self.choiceRects[self.choiceSel]
        local pointing = not (InputMode.isMouse() and not InputMode.touch)
            or pointIn(sel, self.mouseX or -1, self.mouseY or -1)
        if pointing and sel and sel.reward and sel.reward.items[1] then
            ItemTooltip.draw(sel.reward.items[1], sel.x, sel.y, sel.x)
        end
    end

    -- The footer's controls, bottom-right of the box: Advance (or Choose) and Skip, both of them
    -- pressable on every device -- see hintSegments.
    local segs = self:hintSegments()
    local hintX, hintY, hintW = self:hintRow()

    -- The development-only "edit this scene" control takes the other end of the same footer, and the
    -- button row is measured from where it stops (hintRow) -- so a long file name pushes the buttons
    -- along instead of printing underneath them. It wears a plate of its own; hovering lights the
    -- glyph the way a focused control does.
    local source = self:sourceSegments()
    if source then
        local r = self:sourceRect()
        local hovered = pointIn(r, self.mouseX or -1, self.mouseY or -1)
        Theme.set(Theme.slot, hovered and 0.95 or 0.6)
        love.graphics.rectangle("fill", r.x - 6, r.y, r.w + 12, r.h, Theme.R, Theme.R)
        Theme.set(hovered and Theme.frame or Theme.hairline)
        love.graphics.rectangle("line", r.x - 6, r.y, r.w + 12, r.h, Theme.R, Theme.R)
        source[1].color = hovered and Theme.accentAmber or Theme.cursor
        ButtonPrompt.draw(source, r.x, hintY, r.w, { align = "left" })
    end

    -- A pointer over one of the two lights its pill. Not on a finger: it has no hover, and its last
    -- press would leave a button lit for the rest of the scene (see input_mode.lua).
    if InputMode.isMouse() and not InputMode.touch then
        local rects = ButtonPrompt.rects(segs, hintX, hintY, hintW, { align = "right", pad = HINT_PAD })
        for i, seg in ipairs(segs) do
            seg.hovered = pointIn(rects[i], self.mouseX or -1, self.mouseY or -1)
        end
    end
    ButtonPrompt.draw(segs, hintX, hintY, hintW, { align = "right" })

    love.graphics.setColor(1, 1, 1)
end

return Dialogue
