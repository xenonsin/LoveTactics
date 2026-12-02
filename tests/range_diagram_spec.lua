-- The tooltip's reach picture. A reach past the board is said ("Any in sight"), not drawn: Called
-- Shot's authored 30 once rendered as a 61-tile diamond spilling off the tooltip.
local RangeDiagram = require("ui.range_diagram")
local Item = require("models.item")

return {
    {
        name = "board span is corner to corner of a fight board",
        fn = function()
            local Arena = require("models.arena")
            assert(RangeDiagram.boardSpan() == Arena.COLS + Arena.ROWS - 2)
        end,
    },
    {
        name = "a diamond that cannot fit its box is not drawn",
        fn = function()
            assert(RangeDiagram.layout({ range = 3 }, 220) ~= nil)
            assert(RangeDiagram.layout({ range = 30 }, 220) == nil)
        end,
    },
    {
        name = "every authored reach either fits a 200px diagram or covers the whole board",
        fn = function()
            local span = RangeDiagram.boardSpan()
            for id, def in pairs(Item.defs) do
                local ab = def.activeAbility
                if ab and ab.target ~= "self" and ab.range then
                    assert(ab.range >= span or RangeDiagram.layout(ab, 200) ~= nil,
                        id .. ": range " .. ab.range .. " neither fits a diagram nor covers the board")
                end
            end
        end,
    },
}
