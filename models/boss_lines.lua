-- WHAT A GENERAL SAYS WHEN THE COMPANY WALKS INTO THE ROOM, Hades style: a different line every time, picked off
-- what has happened between you (the author's note on the review, 2026-12-22: "each boss talks similar to
-- Hades. different line whenever you fight them").
--
-- THE AUTHOR WRITES THE LINES; this file only picks one. Every bank is data/boss_lines/<id>.lua, and every
-- slot in it ships as a marked placeholder until it is written (BossLines.isPlaceholder). The first meeting
-- is not in the bank at all: it plays the circle's authored scene (Descent.SINS[..].scene), which already
-- exists for every general and for the Crown.
--
-- SLOTS, in the order they are asked:
--   brought[<char id>]  a line about a companion standing in the company -- said once per companion
--   afterLoss           the company died in this room last time
--   afterWin            the company has won here before (the run reset, and the general stands again)
--   meet                anything else: a repeat meeting
-- Within a slot the lines are said in order and wrap, so a bank of five is five different meetings.
--
-- What has happened is kept on `player.bossLines[id]` = { met, beaten, killedYou, last, said = {slot = n},
-- brought = {charId = true} }, saved (models/save.lua). Pure model, no love.graphics.

local Registry = require("models.registry")

local BossLines = {}

BossLines.defs = Registry.load("data/boss_lines", "data.boss_lines")

-- The bank a delve floor's guardian speaks from: the circle's id, or "crown" at the bottom.
function BossLines.idFor(run)
    local Delve = require("models.delve")
    if Delve.isCrown(run.floor) then return "crown" end
    local sin = Delve.sin(run)
    return sin and sin.id or "crown"
end

function BossLines.isPlaceholder(text)
    return type(text) == "string" and text:sub(1, 13) == "[Placeholder:"
end

local function history(player, id)
    player.bossLines = player.bossLines or {}
    local h = player.bossLines[id]
    if not h then
        h = { met = 0, beaten = 0, killedYou = 0 }
        player.bossLines[id] = h
    end
    return h
end

-- Record what happened: "met" (the room was entered), "beaten", or "killedYou".
function BossLines.note(player, id, what)
    if not (player and id) then return end
    local h = history(player, id)
    h[what] = (h[what] or 0) + 1
    if what ~= "met" then h.last = what end
end

-- The authored first-meeting scene for `id`, or nil.
function BossLines.firstScene(id)
    local Descent = require("models.descent")
    if id == "crown" then return "conversation_descent_crown" end
    for _, sin in ipairs(Descent.SINS) do
        if sin.id == id then return sin.scene end
    end
    return nil
end

-- PICK THE LINE for this meeting. Returns text, slot (nil text on a first meeting: play the scene).
-- Advances the slot's counter, so call it once per meeting.
function BossLines.pick(player, id, party)
    local bank = BossLines.defs["boss_lines_" .. id]
    local h = history(player, id)
    if (h.met or 0) == 0 or not bank then return nil, "first" end
    h.said = h.said or {}
    h.brought = h.brought or {}
    local function say(slot, list)
        if type(list) ~= "table" or #list == 0 then return nil end
        local n = (h.said[slot] or 0)
        h.said[slot] = n + 1
        return list[(n % #list) + 1]
    end
    for _, char in ipairs(party or {}) do
        local lines = bank.brought and char.id and bank.brought[char.id]
        if lines and not h.brought[char.id] then
            h.brought[char.id] = true
            local text = say("brought_" .. char.id, lines)
            if text then return text, "brought" end
        end
    end
    local slot = (h.last == "killedYou" and "afterLoss") or ((h.beaten or 0) > 0 and "afterWin") or "meet"
    local text = say(slot, bank[slot]) or say("meet", bank.meet)
    return text, slot
end

-- THE CONVERSATION a guardian fight opens on: the authored scene the first time, otherwise a one-line
-- scene registered on the fly from the bank. Notes the meeting. Returns a conversation id, or nil.
BossLines.LIVE_ID = "conversation_boss_line_live"

function BossLines.opening(player, run, party)
    local Conversation = require("models.conversation")
    local id = BossLines.idFor(run)
    local text = BossLines.pick(player, id, party)
    BossLines.note(player, id, "met")
    if not text then
        local scene = BossLines.firstScene(id)
        return (scene and Conversation.defs[scene]) and scene or nil
    end
    local bank = BossLines.defs["boss_lines_" .. id] or {}
    local speaker = bank.speaker or "character_demon_lord"
    Conversation.defs[BossLines.LIVE_ID] = {
        title = bank.title,
        cast = { speaker },
        script = { { speaker, text } },
    }
    return BossLines.LIVE_ID
end

return BossLines
