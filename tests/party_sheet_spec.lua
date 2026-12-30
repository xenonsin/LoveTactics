-- The company sheet (ui/panels/party_sheet.lua): the Armory laid out as a full screen, the rail moved
-- into the tray along the foot, the stash in tabs, and a footer that carries the looked-at piece's verb.
--
-- What is pinned: who stands on the tray and in what order (the company first, the bench a page of its
-- own behind Bench), that a chip is still the rail to the panel's own transfer code, that a stash tab is
-- a VIEW and never thins the real stash, and that the footer's verb moves the piece it names.
--
-- Fonts are stubbed, as every geometry spec here stubs them (`t.window = false`, so newFont throws).

local Character = require("models.character")

local function withFonts(fn)
    local gfx = love.graphics
    local real = gfx.newFont
    local face = {
        getHeight = function() return 18 end,
        getWidth = function(_, s) return #tostring(s or "") * 8 end,
        getWrap = function(self, text) return self:getWidth(text), { tostring(text) } end,
    }
    gfx.newFont = function() return face end
    local Theme = require("ui.theme")
    Theme.clearFontCache() -- a face another spec baked would outlive its own stub
    local ok, err = pcall(fn)
    Theme.clearFontCache()
    gfx.newFont = real
    if not ok then error(err, 0) end
end

-- Six bodies: four go down (Descent.party with no run takes the first four), two stay home.
local function build(stash)
    local Party = require("ui.panels.party")
    local roster = {}
    for i = 1, 6 do
        local c = Character.instantiate("character_knight")
        c.id = "knight_" .. i
        c.name = "Knight " .. i
        roster[i] = c
    end
    local player = { roster = roster, stash = stash or {} }
    return Party.new({ player = player, onClose = function() end, sheet = true, persist = false }), player
end

return {
    {
        name = "the tray shows the company, and Bench turns it to the bodies staying home",
        fn = function()
            withFonts(function()
                local panel = build()
                assert(panel.sheet, "sheet = true did not lay the panel out as a sheet")
                local going = panel.sheetGoing
                assert(going and going >= 1 and going <= 4, "the company is not counted: " .. tostring(going))
                -- The rail is the tray: a company member's rect is a chip on the foot of the screen.
                local _, y = panel:railRect(1)
                assert(y and y >= 720 - 96, "the first body's rect is not on the tray")
                assert(panel:railRect(going + 1) == nil, "a benched body is drawn beside the company")
                local r = panel.tray:rightRect()
                assert(r, "a roster with a bench offers no Bench button")
                panel:mousepressed(r.x + 4, r.y + 4, 1)
                assert(panel.railOffset == going, "Bench did not turn the tray to the bench")
                assert(panel:railRect(going + 1) ~= nil, "the first benched body has no chip on the bench page")
                -- A chip pressed on the bench page edits that body, through the panel's own rail code.
                local cx, cy, cw, ch = panel:railRect(going + 1)
                panel:mousepressed(cx + cw / 2, cy + ch / 2, 1)
                assert(panel.charIndex == going + 1, "pressing a bench chip did not pick that body")
            end)
        end,
    },
    {
        name = "a stash tab narrows the view and leaves the stash whole",
        fn = function()
            withFonts(function()
                local stash = {
                    { id = "a", name = "A", type = "weapon" },
                    { id = "b", name = "B", type = "consumable" },
                    { id = "c", name = "C", type = "ability" },
                }
                local panel = build(stash)
                panel:setSheetTab(4) -- Draughts
                assert(#panel:visibleStash() == 1, "Draughts shows more than the draught")
                assert(#stash == 3, "a tab thinned the real stash")
                panel:setSheetTab(1)
                assert(#panel:visibleStash() == 3, "the first tab does not show everything")
                panel:setSheetTab(5) -- Stats: the container steps out of the way
                assert(panel.pool.x < 0, "the stash can still be clicked under the Stats tab")
                panel:setSheetTab(1)
                assert(panel.pool.x > 0, "the stash did not come back off the Stats tab")
            end)
        end,
    },
    {
        name = "the footer's verb sends a worn piece to the stash",
        fn = function()
            withFonts(function()
                local panel, player = build({})
                local char = panel:currentChar()
                local cell, item
                for i = 1, 9 do
                    local it = char.inventory[i]
                    if it and not require("models.item").isBound(it) then cell, item = i, it break end
                end
                assert(cell, "the knight wears nothing to test with")
                panel.sheetSel = { item = item, region = "grid", cell = cell, char = char }
                local b = panel:footerButton()
                assert(b and b.label == "To stash", "a worn piece offers no To stash verb")
                panel:mousepressed(b.x + b.w / 2, b.y + b.h / 2, 1)
                assert(char.inventory[cell] == nil, "the piece is still worn")
                local found = false
                for _, s in ipairs(player.stash) do if s == item then found = true end end
                assert(found, "the piece did not reach the stash")
            end)
        end,
    },
}
