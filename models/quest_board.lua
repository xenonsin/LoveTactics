-- THE QUEST BOARD (2026-12-17): what the houses post, and the ladder it climbs. It replaces the rift as
-- the city's front door (data/buildings/quest_board.lua). Pure model -- no love.graphics.
--
-- A POSTING is { id, name, house, tier, story?, bossTier?, quest?, biome?, rewardGold, rewardItem?,
-- rewardCharacter?, outro? }, and models/quest_run.lua opens a map from one.
--
-- THE LADDER (the author, 2026-12-17: "the main quest story line woven within the house quests, done in
-- order to unlock higher quests from all houses"): ONE STORY POSTING PER TIER, read off
-- data/story_spine.lua. Beating tier N's story posting raises `player.questTier` to N, which opens tier
-- N+1 for every house. Ordinary postings are farmable at any open tier and open nothing.
--
-- ORDINARY POSTINGS (approved B2/B3/B6/B7): about three, re-dealt per COUNTED trip home off the save's
-- seed. Each names a house (which sets the reward shelf), a tier at or under the frontier, and a boss
-- drawn from any tier at or under its own -- an earlier boss is scaled up to the posting's tier -- whose
-- circle's ground the map is fought on.

local Descent = require("models.descent")
local Item = require("models.item")
local Combat = require("models.combat")

local QuestBoard = {}

QuestBoard.SPINE = require("data.story_spine")
QuestBoard.ORDINARY = 3
QuestBoard.TOP = 15

-- What finishing a posting pays in gold, by tier (the old floors' purses sat in this range).
function QuestBoard.goldFor(tier)
    return 40 + 15 * (tier or 1)
end

-- The highest story tier beaten, and the tier the board posts up to.
function QuestBoard.cleared(player)
    return (player and player.questTier) or 0
end

function QuestBoard.frontier(player)
    return math.min(QuestBoard.TOP, QuestBoard.cleared(player) + 1)
end

local function houseName(id)
    local v = require("models.vendor").get(id)
    return (v and v.name) or id
end

-- The classes a house's shelf holds.
local function shelfClasses(house)
    local Vendor = require("models.vendor")
    local def = Vendor.get(house)
    local out = {}
    if not def then return out end
    for cid in pairs(require("models.class").defs or {}) do
        if Vendor.shelves(def, cid) then out[cid] = true end
    end
    if def.class then out[def.class] = true end
    return out
end

-- THE PIECE A POSTING OWES, off the house's own shelf, at a rank the tier reaches. A FIND (unpriced),
-- not shop stock, and deterministic off `salt` so the card and the payout agree.
function QuestBoard.rewardItem(house, tier, salt)
    local classes = shelfClasses(house)
    local pool = {}
    for id, def in pairs(Item.defs) do
        local rank = def.unlockLevel or 0
        if def.class and classes[def.class] and not def.price and not def.bound and def.type ~= "consumable"
            and not def.unstocked and rank <= tier and rank >= math.max(0, tier - 3) then
            pool[#pool + 1] = id
        end
    end
    if #pool == 0 then return nil end
    table.sort(pool)
    local rng = Combat.newRandom(((salt or 1) % 1000003) * 31 + tier)
    return pool[rng(#pool)]
end

-- The story posting for `tier`, built off the spine.
function QuestBoard.story(tier)
    local entry = QuestBoard.SPINE[tier]
    if not entry then return nil end
    local QuestRun = require("models.quest_run")
    local base = QuestRun.testPosting(tier)
    local posting = {
        id = "story_" .. tier,
        story = true,
        tier = tier,
        bossTier = tier,
        house = entry.house,
        name = entry.name or base.name,
        rewardGold = QuestBoard.goldFor(tier),
    }
    local q = entry.quest and require("models.quest").defs[entry.quest]
    if q then
        posting.quest = entry.quest
        posting.name = q.name or posting.name
        posting.description = q.description
        posting.biome = q.map and q.map.biome
        posting.rewardGold = q.rewardGold or posting.rewardGold
        posting.rewardCharacter = q.rewardCharacter
        posting.outro = q.outro
    end
    return posting
end

-- An ordinary posting, dealt off `rng`.
local function ordinary(rng, frontier, n)
    local houses = {}
    for _, sin in ipairs(Descent.SINS) do houses[#houses + 1] = sin.vendor end
    local tier = math.max(1, frontier - rng(3) + 1)
    local bossTier = rng(tier)
    local house = houses[rng(#houses)]
    local QuestRun = require("models.quest_run")
    local boss = QuestRun.testPosting(bossTier)
    local salt = rng(1000000)
    return {
        id = ("posting_%d_%d_%d"):format(n, tier, salt),
        tier = tier,
        bossTier = bossTier,
        house = house,
        name = houseName(house) .. ": " .. boss.name,
        rewardGold = QuestBoard.goldFor(tier),
        rewardItem = QuestBoard.rewardItem(house, tier, salt),
        seed = salt,
    }
end

-- What the board shows: the frontier's story posting first (while the ladder has one), then the
-- ordinary work. Re-dealt per counted trip home, and kept on the player between (approved B3).
function QuestBoard.postings(player)
    local trips = (player and player.tripsCounted) or 0
    local cleared = QuestBoard.cleared(player)
    local held = player and player.questBoard
    if held and held.trips == trips and held.cleared == cleared and held.postings then
        return held.postings
    end
    local out = {}
    local frontier = QuestBoard.frontier(player)
    if cleared < QuestBoard.TOP then
        local story = QuestBoard.story(cleared + 1)
        if story then out[#out + 1] = story end
    end
    local Seed = require("models.seed")
    local base = (player and Seed.base(player)) or 1
    local rng = Combat.newRandom((Seed.mix(base, trips, cleared, 7717) % 2147483) + 1)
    for n = 1, QuestBoard.ORDINARY do out[#out + 1] = ordinary(rng, frontier, n) end
    if player then player.questBoard = { trips = trips, cleared = cleared, postings = out } end
    return out
end

-- A posting has been finished (its boss is down): pay it, and climb the ladder if it was the story.
-- Returns what was paid, for the screen to say.
function QuestBoard.pay(player, posting)
    local Player = require("models.player")
    local paid = {}
    if (posting.rewardGold or 0) > 0 then
        Player.addGold(player, posting.rewardGold)
        paid.gold = posting.rewardGold
    end
    if posting.rewardItem and Item.defs[posting.rewardItem] then
        Player.grantItem(player, posting.rewardItem)
        paid.item = posting.rewardItem
    end
    if posting.rewardCharacter then
        if Player.recruit(player, posting.rewardCharacter) then paid.character = posting.rewardCharacter end
    end
    if posting.story and posting.tier > QuestBoard.cleared(player) then
        player.questTier = posting.tier
        paid.opened = math.min(QuestBoard.TOP, posting.tier + 1)
    end
    -- The board re-deals on the next homecoming; the story card is spent now.
    player.questBoard = nil
    return paid
end

return QuestBoard
