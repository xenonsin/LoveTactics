# Quests: the board and the map

*2026-12-17. Replaces the rift as the campaign's content. The rift, the overworld and the fifteen
floors are parked, not deleted -- the debug column's "Rift (parked)" still walks them, and their specs
still run.*

**2026-12-22: the board is parked.** The Rift is back as the campaign, condensed to eight floors of
rooms picked by doors: see [rift.md](rift.md). Everything below describes the parked board.

**2026-12-21: postings are hunts.** The map below is parked for postings and kept for the prologue's
flight leg; a posting is now walked on the overworld with its quarry at the far end. See
[hunts.md](hunts.md).

## The board

The **Quest Board** (`data/buildings/quest_board.lua`, `states/quest_board.lua`,
`models/quest_board.lua`) takes the Rift's slot on the plaza. It shows three ordinary postings plus
**one story posting**, which is always listed first. They are dealt once per counted trip and cached on
`player.questBoard`, so the board holds steady within a trip.

- **A posting is a House's.** Each posting names a house, a **tier** (1-15, the old floor axis), a
  boss, its gold, and a reward piece from that house's shelves.
- **The story is woven through the houses.** `data/story_spine.lua` lists one posting per tier.
  Beating a tier's story posting raises `player.questTier` (which is saved), and that opens the next
  tier on every house's postings. Every companion recruit is a story posting, so it carries the
  quest's `rewardCharacter` and `outro`. The spine is a first cut and is the author's to rearrange.
- **Ordinary postings** sit at or just under the frontier. They pay gold and a piece; they never move
  the story.

## The map

Taking a posting goes through the Gate's party picker (`states/gate.lua` in posting mode). From there
it goes to **a node map** (`models/quest_map.lua`, `states/quest_map.lua`), in the style of Slay the
Spire:

- It has 7 rows, up to 4 nodes wide, and is the union of 4 walked paths, so no links cross.
- Row 1 is always a fight. Row 4 is always treasure. The last row is always a rest. It always ends on
  **the boss**.
- No elite appears below row 3 or on the first path, so there is always a clean route. No rest or
  merchant follows another along a link.
- A node is a **fight**, an **elite**, a **"?"**, a **merchant**, a **rest** or **treasure**.
  - A "?" is decided the moment you step on it (`QuestRun.unknownAs`). It becomes a scene, a fight,
    treasure or a merchant, and stays that for the rest of the run.
  - A node's content is pinned on the node, so a save, a retreat or a reload finds it unchanged.

`models/quest_run.lua` is the run. It rides on the rift's run container (`player.descentRun`, with
`floor` set to the tier and `quest` set to the posting id), so the bag, the gold view and
`Descent.wipe` work unchanged.

## What a fight pays

A fight pays **only the authored loot lists of the bodies in it**, plus the kit they carried
(`Spoils.DROPS_ONLY`). The depth-banded random draw is gone. The pieces paid are held to the tier's
band, and a body's top piece is a prize, rolled at `Spoils.PRIZE_CHANCE`. A chest draws on the same
pool, taken from the bodies the ground fields (`Stop.groundBodies`).

## Endings

- **The boss falls:** the posting pays. The trip counts only now (`Gate.tripCounts` reads
  `run.bossDown`), so a dip that turns back opens no room in the city.
- **A rout:** the company falls back to the node it came from. The fallen are injured, and the fight
  is rolled again.
- **A wipe:** today's wipe rules apply (`Descent.wipe`). The bag is lost and fallen hires die.
- **Abandon:** the bag comes home, nothing is paid, and the trip does not count.

Every body that falls in a fight is injured, whether the fight is won or lost.

## Parked with the rift

- Relics (`Relic.PARKED`), along with the Altar and the Weeping Stone.
- The Hoist and the Mule.
- The overworld and its prowl.

## The prologue

The flight leg is a **linear map** of eight stops (`QuestRun.prologue`, `prologue.runFlightMap`). Its
stops are the overworld walk's, in the same order:

1. The bow chest.
2. The defend fight.
3. The shrine.
4. The survivor.
5. The extract fight.
6. The Renewal chest.
7. The fire.
8. The Champion.

It differs from a posting in four ways:

- There is no deployment and no class credit.
- A loss retries from a snapshot.
- There is no Abandon.
- The Champion pays the exit level and the horn, then hands back to the prologue.
