-- BREACH MODE: a DEBUG toggle for playtesting a lethal board, the Into the Breach feel, where an
-- ordinary body falls to one or two blows. Off by default and not saved: it lives for the session, and
-- only a mode that asks for it (the Warband, `opts.breach`) is fitted -- the campaign never is.
--
-- It cuts HEALTH and nothing else, and it cuts it PER FIGHT, by ONE FACTOR PER GROUP. A body's hits to
-- fall is its pool over the hit it would take from the other side: the median of what each living foe's
-- weapon would deal to it, through Combat.computeDamage (armour, resists and all). The bodies are grouped
-- -- the party, ordinary foes, elites, generals -- and each group's pools are scaled by one factor, the
-- one that brings the group's MEDIAN body to the hits Breach.HITS names. One factor rather than a fit per
-- body, so the knight still outlasts the archer by what its armour buys: a fit per body would hand every
-- body the same three hits and erase every tank in the game. It only ever SHRINKS a pool.
--
-- The cut comes off `stats.health.max` itself, because that is what every health bar divides by, and
-- the amount is kept on the body (`char.breachCut`) so Breach.restore can hand it back. An enemy is
-- instantiated fresh for each fight and never needs it; a hero does, and the Warband restores every hero
-- when a fight is booked and again before the next one is readied, so turning the mode off gives the
-- next fight exactly the bodies it would have had.
--
-- Fitted when the bell rings (Breach.apply) and again for every body that walks on afterwards -- a wave,
-- a summon, a bench rotation (Breach.fit, from Combat.addUnit).

local Breach = {}

Breach.enabled = false

-- Blows to fell, by who is taking them. A party body is a mech: it should survive a couple of hits.
-- An enemy reads its bestiary tier (char.tier): 0-2 ordinary traffic, 3 an elite, 4 a general.
Breach.HITS = {
    party = 3,
    ordinary = 1.5,
    elite = 2.5,
    boss = 6,
}

function Breach.toggle()
    Breach.enabled = not Breach.enabled
    return Breach.enabled
end

local function weaponOf(unit)
    local inv = unit.char and unit.char.inventory
    if not inv then return nil end
    local best, bestDmg
    for _, item in pairs(inv) do
        local ab = type(item) == "table" and item.activeAbility
        if ab and (ab.damage or 0) > 0 and item.type == "weapon" then
            if not bestDmg or ab.damage > bestDmg then best, bestDmg = item, ab.damage end
        end
    end
    return best
end

-- The hit this body takes: the median, over the living foes that carry a weapon, of one landed blow.
function Breach.typicalHit(combat, unit)
    local Combat = require("models.combat")
    local hits = {}
    for _, foe in ipairs(combat.units) do
        if foe.alive ~= false and foe.side ~= unit.side and foe.char then
            local weapon = weaponOf(foe)
            if weapon then
                local ok, d = pcall(Combat.computeDamage, nil, foe, unit, weapon,
                    { amount = Combat.abilityMagnitude(weapon.activeAbility) })
                if ok and type(d) == "number" and d > 0 then hits[#hits + 1] = d end
            end
        end
    end
    if #hits == 0 then return nil end
    table.sort(hits)
    return hits[math.ceil(#hits / 2)]
end

-- Hand back what a fight took off this body's pool. Safe to call on anybody, any number of times.
function Breach.restore(char)
    local cut = char and char.breachCut
    if not cut then return end
    char.breachCut = nil
    local pool = char.stats and char.stats.health
    if type(pool) == "table" then pool.max = pool.max + cut end
end

local function groupOf(combat, unit)
    local Combat = require("models.combat")
    if unit.side == (combat.playerSide or "party") then return "party" end
    if Combat.isBoss(combat, unit) then return "boss" end
    if (unit.char.tier or 0) >= 3 then return "elite" end
    return "ordinary"
end
Breach.groupOf = groupOf

function Breach.hitsFor(combat, unit) return Breach.HITS[groupOf(combat, unit)] end

-- This body's pool with no cut of ours in it, and its hits to fall at that pool (nil: nothing can hit it).
local function measure(combat, unit)
    local Combat = require("models.combat")
    local cut = unit.char.breachCut or 0
    local full = Combat.unreservedMax(unit.char, "health") + cut
    local hit = Breach.typicalHit(combat, unit)
    return full, hit and full / hit
end

-- Scale one body's pool by `factor` (at most 1), from its uncut pool.
local function cutTo(combat, unit, factor)
    local Combat = require("models.combat")
    local char = unit.char
    local pool = char.stats and char.stats.health
    if type(pool) ~= "table" or not factor then return end
    local wasFull = (pool.current or 0) >= Combat.unreservedMax(char, "health")
    Breach.restore(char)
    local full = Combat.unreservedMax(char, "health")
    local target = math.max(1, math.floor(full * math.min(1, factor) + 0.5))
    local cut = math.max(0, math.min(full - target, pool.max - 1))
    if cut > 0 then
        pool.max = pool.max - cut
        char.breachCut = cut
    end
    local now = Combat.unreservedMax(char, "health")
    if wasFull or (pool.current or 0) > now then pool.current = now end
end

-- A body arriving after the bell takes its group's factor; a group nobody stood in at the bell is
-- measured on the newcomer alone.
function Breach.fit(combat, unit)
    if not (combat and combat.breach and unit and unit.char) then return end
    local group = groupOf(combat, unit)
    combat.breachFactor = combat.breachFactor or {}
    local factor = combat.breachFactor[group]
    if not factor then
        local _, htk = measure(combat, unit)
        if not htk then return end
        factor = Breach.HITS[group] / htk
        combat.breachFactor[group] = factor
    end
    cutTo(combat, unit, factor)
end

function Breach.apply(combat)
    if not combat then return end
    combat.breach = true
    combat.breachFactor = {}
    local groups = {}
    for _, unit in ipairs(combat.units) do
        if unit.char and unit.alive ~= false then
            local _, htk = measure(combat, unit)
            if htk then
                local g = groupOf(combat, unit)
                groups[g] = groups[g] or {}
                table.insert(groups[g], htk)
            end
        end
    end
    for g, list in pairs(groups) do
        table.sort(list)
        combat.breachFactor[g] = Breach.HITS[g] / list[math.ceil(#list / 2)]
    end
    for _, unit in ipairs(combat.units) do
        local f = combat.breachFactor[groupOf(combat, unit)]
        if f then cutTo(combat, unit, f) end
    end
end

return Breach
