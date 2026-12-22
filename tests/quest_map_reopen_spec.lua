-- A chest or a merchant closed without being emptied stays open on the node under the company: shutting
-- the panel is not walking away, and there is no walking back on a quest map (states/quest_map.lua's
-- standing()). The bug this holds: escape on the treasure reveal lost the chest for good.

local QuestMap = require("models.quest_map")
local QuestRun = require("models.quest_run")
local Player = require("models.player")

-- love.graphics.newFont throws with no window; the screen and the reveal bake fonts. Nothing draws.
local function stubFonts(fn)
    local gfx = love.graphics
    local real = gfx.newFont
    gfx.newFont = function()
        return {
            getHeight = function() return 18 end,
            getWidth = function(_, s) return #tostring(s or "") * 8 end,
            getWrap = function(_, text, _) return text, { text } end,
        }
    end
    local ok, err = pcall(fn)
    gfx.newFont = real
    if not ok then error(err, 0) end
end

local function open(kinds)
    local qm = require("states.quest_map")
    local player = Player.new()
    local run = QuestRun.new(QuestRun.testPosting(1), 7, { map = QuestMap.linear(kinds) })
    player.questRun = run
    qm.enter(qm, { player = player, run = run })
    return qm, run, player
end

return {
    {
        name = "a chest closed unopened reopens from the node underfoot, and is gone once collected",
        fn = function() stubFonts(function()
            local qm, run = open({ "treasure", "boss" })
            qm.keypressed("return")
            local node = run.map.nodes[run.at]
            assert(node and node.kind == "treasure", "stepped onto the chest")
            assert(qm.panel and qm.panel.onCancel, "the reveal opened")
            assert(#node.loot > 0, "this chest holds something")
            qm.panel.onCancel()
            assert(qm.panel == nil, "closed")
            -- The boss is the one next step; the chest underfoot is the second target.
            qm.keypressed("right")
            qm.keypressed("return")
            assert(qm.panel and qm.panel.onCollect, "the chest reopened")
            assert(run.at == node.id, "reopening is not a step")
            qm.panel.onCollect()
            assert(#node.loot == 0, "collected")
            qm.focus = 2
            qm.keypressed("return")
            -- Focus 2 no longer exists (only the boss is left to press), so nothing reopens.
            assert(qm.panel == nil, "an emptied chest does not reopen")
            qm.run, qm.panel = nil, nil
        end) end,
    },
}
