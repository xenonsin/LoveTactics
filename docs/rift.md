# The Rift, condensed

*2026-12-22. Replaces the Quest Board ([quests.md](quests.md)) and the hunts ([hunts.md](hunts.md)) as the
campaign. Both are parked, not deleted. Designed over two review rounds (the review page's `rift_r1`
and `rift_r2`); every line below was approved by the author or is their note.*

## The goal

The author asked for "a condensed Wizardry experience. No maze, quick dopamine hits, highlight fights as
the primary experience." Waves on a single arena were tried on paper and denied. What the author asked for
instead was "the Tiny Rogues thing, so other encounters can be present and not just fights."

## A run

- The **Rift's card** is back on the plaza (`data/buildings/the_gate.lua`). The Gate's stair opens a
  run (`Delve.begin`), and the four picked at the Gate go straight into the first room. There is no
  walking.
- There are **eight floors**: one for each of the seven circles, then the Crown.
- **Every run starts at floor 1.**
- A floor is **five rooms, then the guardian.** After each room the company sees **two or three doors**. Each
  door names the kind of room behind it, and a fight's door says who stands there and how many. The
  company only ever sees one step ahead.
- Every set of doors includes a fight. There is never more than one door of a kind in a set, so about
  three of a floor's five rooms end up as fights.
- The guardian is the **circle's general**. The circle's **mini boss is one more elite**: it can stand
  behind an Elite door on its own floor, 20% of the time and at most once per floor
  (`Delve.MINIBOSS_CHANCE`).
- **Wounds, statuses and the bag carry from room to room.** A body that falls stays down until a
  Camp or the stair (`Delve.downed`).
- **There is no fleeing.** Any lost fight ends the run, a forfeit or a company with somebody still
  standing included, and Smoke can't be thrown in the rift.
- **The company can only climb out at a stair**, after the guardian is dead. A run therefore ends at a
  stair or in a wipe, and both count as a trip. An empty dip is impossible.
- A wipe follows the rift's rule (`Descent.wipe`). The bag is lost, the fallen are injured, and fallen
  hires die.

## The rooms

| Door | What it is |
|---|---|
| Fight | The circle's rank and file, on a board rolled for the room. |
| Elite | A harder fight around a named elite, sometimes the mini boss. **It pays a relic.** |
| Chest | Opened on the spot. 15% are **mimics**, and the chest becomes an elite fight that pays the chest. Trapped chests are parked (`Delve.TRAPPED_CHANCE = 0`). |
| Merchant | Gear and two relics, for the gold found this run. |
| Shrine | The **Altar** sells a relic you don't see first, for gold. The **Weeping Stone** sells a rare relic for 10% of every maximum health, given back when the run ends. |
| Camp | A half heal, **Re-equip** from the bag, and **Potions**. The fallen stand back up. At most one per floor. |
| ? | One of the ground's scenes, or a fight, a chest or a merchant. |
| Stranger | The run's companion, whose quest's fight is fought in the room. Winning recruits them. It is the **only** door on its step: the second room of the floor it's dealt to. |
| Guardian | The circle's general, or the Crown's court. |

## The stair

The stair comes after the guardian. It shows the floor's level-ups, then offers **Descend** or **Climb
out**. The guardian's first fall in a run offers a pick of three relics. There's no Mule and no Hoist,
so nothing is banked mid-run.

## Relics

Relics are back (`Relic.PARKED = false`):
- Each Elite room pays one.
- The guardian's first fall offers three.
- The Merchant and the Shrine deal them.
- They end with the run (`Relic.endTrip`).

## Growth

- **Experience is back** (`Experience.PARKED = false`). It uses the flat cost and the award scaled by
  level gap, and levels can land mid-fight. "1 + quests won" is retired.
- **Classes are fully back**: the Classes tab, changing class, technique and the class-level equip gate
  (`Class.CHANGE_PARKED`, `Class.TECHNIQUE_PARKED` and `Character.EQUIP_GATE_PARKED`, all false).
- Body levels persist across runs. The rift resets; the company doesn't.

## The axis: eight floors on the fifteen-floor numbers

Each delve floor is read through a QuestRun-shaped view (`Delve.view`) at a tier on the old axis:
- floor N sits at **tier 2N**, which is circle N's general's floor
- the Crown sits at tier 15

So the danger curve, the drop band and the **0–15 item ladder** are the parked rift's, spread across
eight floors with no number re-cut (approved: ladder-15, danger-curve). The depth record
(`player.deepest`) is kept on the old axis and read back with `Delve.floorOfTier`.

## Loot

Every fight pays on the spot, from its bodies' own drop lists only (`Spoils.DROPS_ONLY`). The
depth-banded draw stays off.

## Story and companions

- **Companions are dealt onto floors.** Gyeom appears on floor 1, the second companion on floor 2, and
  the rest on a seeded floor at the parked rift's chance. Each one stands alone behind the "Stranger"
  door in the floor's second room, so Gyeom is met after the first room, not in it.
- **Each general talks the way the bosses in Hades do** (`models/boss_lines.lua`,
  `data/boss_lines/`):
  - The first meeting plays the circle's authored scene.
  - Every meeting after that says a line from the general's bank.
  - Which slot a line comes from depends on what has happened: a line about a companion the company
    brought (once per companion), after the general killed the company, after the company beat the
    general, or a plain repeat meeting.
  - **The author writes the lines.** Every slot ships as a visible `[Placeholder: ...]` until then.

## Parked

- The **Quest Board**: its building blueprint is deleted (see git `8d130c06` to restore it).
  `models/quest_board.lua`, `states/quest_board.lua` and the story spine stay.
- The **node map's screen**. Its room contents are reused behind the doors. The prologue's linear
  flight leg still walks it.
- The **hunts**: `Hunt.ON` stays true, so the board comes back with them.
- The **overworld walk** and everything that only exists on walked ground: the prowl, traps, side
  gates, vaults and the Hoist stop. The debug column's "Rift (parked)" still reaches it if `Delve.ON` is
  false.

## Code

- `models/delve.lua`: the rules.
- `states/delve.lua`: the doors and the stair.
- `models/boss_lines.lua`: the generals' lines.
- `tests/delve_spec.lua`.
