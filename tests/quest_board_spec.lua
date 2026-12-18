-- The quest board's promises (models/quest_board.lua, data/story_spine.lua): one story posting per
-- tier, the ladder it climbs, the ordinary work beside it, and that every posting can actually be
-- played -- its boss has bodies and its ground rolls fights at its tier.

local QuestBoard = require("models.quest_board")
local QuestRun = require("models.quest_run")
local Quest = require("models.quest")
local Player = require("models.player")
local Item = require("models.item")

local function fresh(tier)
    local p = Player.new()
    p.questTier = tier
    return p
end

return {
    {
        name = "the spine posts one story quest per tier, and every companion recruit is on it",
        fn = function()
            local recruits = {}
            for tier = 1, QuestBoard.TOP do
                local e = QuestBoard.SPINE[tier]
                assert(e and e.house, "tier " .. tier .. " has no story posting")
                assert(require("models.vendor").get(e.house), "tier " .. tier .. ": no house " .. tostring(e.house))
                if e.quest then
                    local q = Quest.defs[e.quest]
                    assert(q, "tier " .. tier .. ": no quest " .. e.quest)
                    if q.rewardCharacter then
                        assert(not recruits[q.rewardCharacter], q.rewardCharacter .. " is recruited twice")
                        recruits[q.rewardCharacter] = tier
                    end
                end
            end
            -- The author: "all companion recruitments are main story quests".
            for id, q in pairs(Quest.defs) do
                if q.rewardCharacter then
                    assert(recruits[q.rewardCharacter], id .. " recruits " .. q.rewardCharacter .. " off the spine")
                end
            end
        end,
    },
    {
        name = "the board leads with the frontier's story posting, and posts nothing past it",
        fn = function()
            for _, cleared in ipairs({ 0, 3, 9, 14 }) do
                local p = fresh(cleared)
                local list = QuestBoard.postings(p)
                assert(list[1].story and list[1].tier == cleared + 1,
                    "cleared " .. cleared .. ": the first card is not the next story posting")
                for i = 2, #list do
                    local post = list[i]
                    assert(not post.story, "only one story card")
                    assert(post.tier >= 1 and post.tier <= cleared + 1,
                        "cleared " .. cleared .. ": an ordinary posting at tier " .. post.tier)
                    assert(post.bossTier >= 1 and post.bossTier <= post.tier, "a boss from a deeper tier")
                    assert(post.rewardGold > 0, "an ordinary posting pays no gold")
                    if post.rewardItem then assert(Item.defs[post.rewardItem], "a reward that is no item") end
                end
            end
            local done = fresh(15)
            for _, post in ipairs(QuestBoard.postings(done)) do
                assert(not post.story, "a finished ladder posts no story card")
            end
        end,
    },
    {
        name = "the board holds still within a trip and re-deals on a counted one",
        fn = function()
            local p = fresh(2)
            local a = QuestBoard.postings(p)
            assert(QuestBoard.postings(p) == a, "the board re-dealt with nothing changed")
            p.tripsCounted = (p.tripsCounted or 0) + 1
            assert(QuestBoard.postings(p) ~= a, "a counted trip home re-deals the board")
        end,
    },
    {
        name = "every posting is playable: its boss has bodies and its ground rolls fights at its tier",
        fn = function()
            for cleared = 0, 14 do
                for _, post in ipairs(QuestBoard.postings(fresh(cleared))) do
                    local run = QuestRun.new(post, (post.seed or 1) + cleared)
                    local boss = QuestRun.boss(run)
                    assert(boss.name and #boss.composition > 0, post.id .. ": the boss has no bodies")
                    local fights = QuestRun.candidates(run, "fight")
                    assert(#fights > 0, post.id .. " (tier " .. post.tier .. ", boss tier " .. post.bossTier
                        .. ", " .. tostring(QuestRun.biome(run)) .. "): its ground rolls no fight")
                end
            end
        end,
    },
    {
        name = "finishing a story posting climbs the ladder and pays its recruit; an ordinary one climbs nothing",
        fn = function()
            local p = fresh(0)
            local story = QuestBoard.story(1)
            local paid = QuestBoard.pay(p, story)
            assert(p.questTier == 1 and paid.opened == 2, "the story posting did not open tier 2")
            if story.rewardCharacter then
                local found = false
                for _, c in ipairs(p.roster) do if c.id == story.rewardCharacter then found = true end end
                assert(found, "the story recruit did not join")
            end
            local ord = QuestBoard.postings(p)[2]
            QuestBoard.pay(p, ord)
            assert(p.questTier == 1, "an ordinary posting climbed the ladder")
        end,
    },
}
