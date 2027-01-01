-- THE TOWN'S KEEPERS: who stands behind each house card in the free-roam town, and what opens each room.
--
-- The author, 2026-12-31: the vendors are named for their JOB rather than their house ("Blacksmith
-- instead of Bastion"), and each is LOCKED until the company finds something to bring them. So the card
-- reads "Blacksmith", not "The Bastion", and it stays a "???" plate until a piece of salvage or a broken
-- blade comes home. The house ids (`bastion`, `vendor = "bastion"`) are unchanged underneath: saves, desk
-- scenes and every spec that names a house still read them. Only the words the player sees moved.
--
-- ONE ROOM, ONE TRIGGER, and the trigger is the object the room acts on. A card is drawn when any room
-- behind it is open (Offer.any), so a house with two rooms arrives on whichever object comes first.
--
-- A NOTICED FACT IS ONE-WAY. It is a flag on the save (`player.flags["keeper_<fact>"]`, already saved by
-- models/save.lua) set the first time the thing happens, and never cleared -- a curse lifted or a blade
-- mended must not take the room away at the moment the player learned what it was for (the same rule
-- models/curse.lua's Curse.noticed argues). A find is stamped only while a rift run is live
-- (`player.descentRun`), so Act 0's scripted chests open nothing.
--
-- Pure model: no love.graphics, safe under the headless runner.

local Keeper = {}

-- The card's name, by house id. The house sheet leads with it too (ui/panels/house.lua).
Keeper.JOB = {
    bastion = "Blacksmith",
    cathedral = "Priest",
    undercroft = "Merchant",
    alchemist = "Appraiser",
    hunters_lodge = "Innkeeper",
    arcanum = "Scholar",
    colosseum = "Arena Master",
}

-- What opens each room, in models/offer.lua's gate vocabulary, keyed by the offer's `answer`. A room not
-- named here is open from the first morning. Shelves are shut in the free-roam town (Offer.fieldTownOpen).
Keeper.GATE = {
    forge = { any = { { noticed = "salvage" }, { noticed = "broken" } } }, -- forging stock, or a piece worn through
    counter = { trips = 1 },            -- the merchant: after the first delve, when the company has coin
    mend = { injury = true },           -- somebody carried out hurt
    lift = { cursed = true },           -- a hexed piece
    bless = { noticed = "blessed" },    -- a blessed piece found
    read = { unidentified = true },     -- a sealed find nobody can read
    supper = { floorBeaten = 1 },       -- the first floor's boss is down
    hire = { any = { { noticed = "delver" }, { floorBeaten = 1 } } }, -- a Stray Delver saved, or floor one cleared
    bestiary = { noticed = "elite" },   -- the first elite put down
    study = { noticed = "ability" },    -- an ability found in the rift
    duel = { floorBeaten = 1 },         -- the first floor's boss is down
}

local function flag(fact) return "keeper_" .. fact end

-- Stamp `fact`. Returns true the first time.
function Keeper.notice(player, fact)
    if not (player and fact) then return false end
    player.flags = player.flags or {}
    if player.flags[flag(fact)] then return false end
    player.flags[flag(fact)] = true
    return true
end

-- A find is noticed only underground on a real run; see the header.
function Keeper.noticeFind(player, fact)
    if not (player and player.descentRun) then return false end
    return Keeper.notice(player, fact)
end

-- Facts that can also be read off the live kit, for a company that met the thing before the stamp
-- existed (an old save) or by a seam that could not reach the player. Read, then written, so the room
-- stays once it has opened.
local LIVE = {
    broken = function(player) return #require("models.player").brokenKit(player) > 0 end,
    blessed = function(player)
        local Blessing, Character = require("models.blessing"), require("models.character")
        for _, char in ipairs(player.roster or {}) do
            for _, item in ipairs(Character.eachItem(char)) do
                if Blessing.isBlessed(item) then return true end
            end
        end
        for _, list in ipairs({ player.stash or {}, player.pack or {} }) do
            for _, item in ipairs(list) do
                if Blessing.isBlessed(item) then return true end
            end
        end
        return false
    end,
}

function Keeper.noticed(player, fact)
    if not player then return false end
    if player.flags and player.flags[flag(fact)] then return true end
    local live = LIVE[fact]
    if live and live(player) then
        Keeper.notice(player, fact)
        return true
    end
    return false
end

-- The name on a house's card: its keeper's job, or nil for a card with no keeper (the Armory, the Rift).
function Keeper.jobOf(houseId)
    return houseId and Keeper.JOB[houseId] or nil
end

return Keeper
