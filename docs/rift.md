# The Rift, condensed

> **Superseded as the way the rift is played (2026-12-29)** by the free-roam floors in
> [free-roam.md](free-roam.md). The run container, the relics, the haul and the battle opts below are still
> the ones a field run uses; the doors are parked behind `FieldRun.ON`.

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
- A floor is **five rooms, then the guardian** (cut to three on 2026-12-28 for shorter runs, and put back
  on 2026-12-29 because three left one choice a floor and too few hauls to build from: see "Run length" below).
- **Floor one is a whole Slay the Spire act** (2026-12-29, the author: "15 loot opportunities before going to the
  first boss"): fifteen rooms that each stand a fight door, the Camp, then Gula -- 16 rooms before the guardian
  (`Delve.FLOOR_ROOMS`). Fifteen hauls at ranks 0-1 overdraw a four-class pool of about 17 pieces, so each
  piece repeated two to four times. Round `wiz_r4` (approved as written) filled the act in: the ranks climb
  (rooms 1-5 draw 0-1, 6-10 up to 2, 11-15 and Gula up to 3, `Delve.CLIMB`), a second Camp may be dealt from
  room 7 on, once, without spending the last (`Delve.MID_CAMP`, `run.midCampUsed`), and room 9 is a Chest
  beside the fight (`Delve.CHEST_ROOM`). About 26 of 45 pieces now differ.
- **Floor one hands out the engines, as choices** (round `wiz_r5`, approved as written; `models/engine_offer.lua`,
  `ui/panels/engine_pick.lua`). Every engine's pieces sit at rank 5-9, above anything floor one draws, so its
  first elite beaten, its chest-row Chest (never a mimic) and Gula each offer every body three engine pieces
  and it takes one (the author: "Let the engine pieces be choices so the player can choose which direction to
  build"). The first offer always holds the body's signature piece (`EngineOffer.SIGNATURE`, picked per body
  in `wiz_r4`); a later one leans on what was taken -- two pieces of an engine the body holds, one of a new
  engine. An engine piece anybody in the company holds is never offered or hauled again (plain gear may still
  repeat). `tests/engine_offer_spec.lua`.
- **A run ranks loot by build role** (round `wiz_r6`, `models/build_role.lua`): under a haul's rank window a
  root-class piece draws at a RUN rank worked out from its role -- engine build-ups and grid pieces 0-3,
  multipliers and payoffs 2-7, stat pieces 8-15, the rest at their shelf rank -- and at a role weight
  (build-up and grid 1/2, multiplier and payoff 1/4, the rest 1). The shelf rank (`Spoils.depthOf`) is
  untouched, so shops, the forge and the balance passes do not move. Disciplines come after the roots.
  `. build-roles` reports every item's role, shelf rank and run rank. `tests/build_role_spec.lua`.

After each room the company sees **two or three doors**. Each
  door names the kind of room behind it, and a fight's door says who stands there and how many. The
  company only ever sees one step ahead.
- Every set of doors includes a fight, and there is never more than one door of a kind in a set.
- **A floor is paced like a Slay the Spire act** (2026-12-28, the author: "Merchant should never be the
  first you see. Copy slay the spire progression. Start with fights"). `Delve.phaseOf`:
  - **The first room is one door, a fight.** Nothing to buy or rest from before the company has fought.
  - **The middle room** deals a fight beside the other kinds (elite, "?", chest, Merchant, shrine), never
    a Camp. On the floor the Stranger is dealt to, the Stranger stands here alone.
  - **The room before the guardian is the Camp, alone** (the author: "Put a camp solo room before the
    boss"), as Spire's pre-boss row is all rest sites. A carried quest's marked fight still stands beside
    it, since that door never shuts until taken; a `noCamp` burden deals the room as a mixed set instead.
- **Beating the guardian heals the company in full**, health and mana (`Delve.guardianDown`), as Spire
  heals to full between acts. An injury still caps it.
  - A rift quest's Merchant boon never lands in the first room.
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

## Run length

The author asked for shorter fights on 2026-12-28. A full clear was about 48 fights (six a floor). At
five to eight minutes a fight that is a four-to-six hour run, longer than an uncondensed Wizardry. Three
changes landed together:

- **Three rooms a floor**, so a floor is at most four fights with the guardian and about 32 a run.
  `Delve.ROOMS`. **Reversed 2026-12-29**: the author found the floors too short to make a build in, so a
  floor is five rooms again (an opening fight, three choices, the Camp) -- up to five fights with the
  guardian, ~40 a run for a company that takes every one, each paying a haul. The other two changes stand.
- **Enemy turns play at 2x by default.** The battle speed (Settings "Battle speed", 1x-3x, also the
  cycler beside Auto, F, or the right stick) now scales every turn the AI plays, not only Auto's. About
  14 of a fight's ~33 turns are the other side's. A lesson plays at 1x.
- **The chaff and the line carry less health; elites barely less, bosses none.**
  `Growth.ENEMY_HEALTH_SCALE_BY_TIER` splits the old flat 1.5 by rank: chaff 1.0, line 1.15, elite 1.3,
  boss 1.5. `Balance.TTK`'s bands moved by the same factors. Measured with `tools/delve_sim.lua` on floor
  1: ordinary fights went from 31 to 28 turns at the same ~90% win rate, and a general's health did not
  move.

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
- **Technique is back** (`Class.TECHNIQUE_PARKED = false`). **Three class gates are parked again
  (2026-12-26, the author):**
  - **Changing class** (`Class.CHANGE_PARKED = true`): a body keeps its class. The deeds that unlocked a
    class (`data/class_requirements.lua`) are the houses' quest goals now (see Quests).
  - **The equip gate** (`Character.EQUIP_GATE_PARKED = true`): finding a piece and being refused it by a
    class requirement felt bad, so every body wears every item. Race items still keep to their race.
  - **Class gates on a shelf** (`Vendor.CLASS_GATE_PARKED = true`): class levels do not decide what a
    shelf stocks. A house's completed quests are its rung, and the market reads the count of the house
    that shelves each ware (`Market.rungFor`).
- Body levels persist across runs. The rift resets; the company doesn't.

## Quests

The houses post work that changes the next run (the author's review, `rift_quests_r1`/`r2`,
2026-12-23; `models/rift_quest.lua`).

- **One board at the Gate**, beside the receptionist, with four postings. You take up to four, and Go
  down carries them onto the run. A house posts nothing until its door is open in the city.
  - **One posting per house** (the author, 2026-12-25). Houses are drawn without replacement, so a city
    with fewer open houses than four shows fewer postings. A taken posting keeps its slot and its house.
- **A posting is generated** from three parts: a goal, a burden and a boon. Each house leans toward two
  burdens and two boons, used in about half its postings. Titles are plain and lead with the floor.
- **Goals**:
  - Win the marked fight on floor N. It's an extra door marked with the house's sign. It waits beside
    the dealt doors at every step until you take it, it fills one of the floor's rooms, and it never shuts
    the stair. Its win is kill-all, or a shape the dressing can build: hold, assassinate, survive or reach.
  - Beat floor N's guardian.
  - Win two Elite rooms in one run, on floor N or deeper.
  - **Do the house's deed** (2026-12-26, about half of all postings): one of the deeds that used to
    unlock the house's class or a subclass grown straight from it, e.g. "Floor 2+: 8 melee kills" for
    the Colosseum. It asks half the unlock's count (`RiftQuest.DEED_SHARE`), summed over the company's
    won fights on floor N or deeper (`Class.companyTally`). The stair shows how far along it is.

  A goal's floor is dealt from 1 to one past the deepest stair ever beaten.
- **Burdens**:
  - Enemies have +20% health.
  - Enemies deal +15% damage.
  - Ordinary fights field one more body.
  - No Camp doors.
  - Elites come up twice as often.
  - Guardians have +30% health.
- **Boons**:
  - +25% drop chance.
  - +30% gold.
  - Relic picks show four.
  - Shrine trades cost half.
  - Camps heal fully.
  - A Merchant door every floor.
- **Stacking**: carried quests stack, and multipliers add their excess.
- **When a quest counts**: it counts only when you climb out at a stair.
  - A wipe loses every carried quest, met or not.
  - Climbing out with a goal unmet drops that quest.
  - The board re-deals every counted trip home.
- **The reward**: every completed quest counts 1 toward its house.
  - A house's shelf rung **is** its completed count (`Quest.shelfRung`), replacing the class level. Rung
    0 is open from the start.
  - The forge's ceiling for a root house's gear reads the same count.
  - A discipline's band still needs the discipline unlocked.
  - Wearing a piece still needs the class level.
- **Who builds what**: the screens (the Gate board, the errand door, the burden and boon line, the
  battle banner, the shop's lock line) belong to the UI pass. This model hands them finished strings.

## The axis: eight floors on the fifteen-floor numbers

Each delve floor is read through a QuestRun-shaped view (`Delve.view`) at a tier on the old axis:
- floor N sits at **tier 2N**, which is circle N's general's floor
- **except floor 1, which sits at tier 1** (2026-12-27): `tools/delve_sim.lua` measured tier 2 there as
  level-7 bodies against the level-2 company Act 0 hands over. Its guardian is still circle one's general
  (`Delve.bossTierOf` keeps the circle; `Delve.tierOf` sets how hard)
- the Crown sits at tier 15

So the danger curve, the drop band and the **0–15 item ladder** are the parked rift's, spread across
eight floors with no number re-cut (approved: ladder-15, danger-curve). The depth record
(`player.deepest`) is kept on the old axis and read back with `Delve.floorOfTier`.

## Loot

**Every won fight pays a guaranteed haul** (2026-12-28, the author's pick). Under the old roll a fight paid
one piece 55% of the time and a second 18%, and floor one's creatures carry nothing that drops, so a company
could dodge every fight and lose nothing it could count on. Now:

- A fight pays one piece per enemy body, at least 2 and at most 4. An elite pays one more, and still its
  relic. The guardian pays 4-5. `Delve.HAUL`, read by `Spoils.haulCount`.
- The pool is the fighting bodies' own drop lists and kits **plus every piece on the party's own classes'
  shelves**, and nothing else (the author, 2026-12-28), all at the floor's rank. Most creatures carry nothing
  that drops, so the party's shelves keep floor one paying, and a haul is always gear somebody in the company
  is built for. Trophies (`unstocked`) still come only off their own body. `Spoils.partyClasses`.
- **The ward and seal line never comes off a shelf into a haul** (`Spoils.buildsNothing`, the author,
  2026-12-29): Resistant and Immunity against each damage type are a counter-pick bought against a known
  foe, not a piece a build is made of, and eleven of them at rank 1 made a third of floor one's draw.
- **Each floor draws two rungs** of the 0-15 ladder (`Delve.haulRanks`): floor 1 ranks 0-1, floor 2
  ranks 2-3, up to the Crown at 14-15; an elite or guardian reaches one rung deeper. With a four-class party
  that is 21-35 different pieces a floor (floor one had 10 when it drew rung 0 alone).
- The decision is who wears what, at the loadout. A pick of one from three was rejected: four bodies have
  to be kitted out of it.

Act 0's authored floor keeps its written loot.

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

## Act 0

The prologue's floor one is played on the same door screen (`Delve.authored`, `states/prologue.lua`'s
`runDoors`; the author's review `prologue_doors_r2`, 2026-12-22). Its doors are written, not dealt,
and it has one rule a rift floor doesn't: **a door you skip waits**. It comes back in the next room
beside the next new door, so every route gets every item, and the doors decide the order.

| Room | Doors |
|---|---|
| 1 | The bow chest, alone (the bow first: Mark Target needs it) |
| 2 | The survivors fight (Shout) and the shrine (Wolfsbane Oil) |
| 3 | The door you skipped, and the wounded delver (Mark Target) |
| 4 | The door you skipped, and the way out (Salamander Hide) |
| 5 | The door you skipped, and the Renewal chest |
| 6 | Whatever is left, alone |
| 7 | A camp, alone, with a full heal |
| Guardian | The Demon Champion |

- That makes 16 orders, all walked by `tests/prologue_doors_spec.lua`.
- A **Party** button stays up between rooms from the first chest on, so the grid can be changed at any
  time (the author's note). The rift itself changes the build only at a Camp.
- At the first fork Rowan says the other door waits (`conversation_prologue_doors`, a placeholder).
  The rift's first door screen says once that a door you pass is gone (`player.doorRuleSeen`).
- A lost fight retries from a snapshot, there is no climbing out before the Champion, and nothing
  deals relics.
- After the Champion the stair appears with **Descend** shut ("Rowan is down."). The turn-back scene
  plays over it, and **Climb out** hands back to the prologue.
- A quit mid-floor replays the leg from its top.

## Parked

- The **Quest Board**: its building blueprint is deleted (see git `8d130c06` to restore it).
  `models/quest_board.lua`, `states/quest_board.lua` and the story spine stay.
- The **node map's screen**. Its room contents are reused behind the doors.
- The **hunts**: `Hunt.ON` stays true, so the board comes back with them.
- The **overworld walk** and everything that only exists on walked ground: the prowl, traps, side
  gates, vaults and the Hoist stop. The debug column's "Rift (parked)" still reaches it if `Delve.ON` is
  false.

## Code

- `models/delve.lua`: the rules.
- `states/delve.lua`: the doors and the stair.
- `models/boss_lines.lua`: the generals' lines.
- `models/rift_quest.lua`: the Gate's quests.
- `tests/delve_spec.lua`, `tests/prologue_doors_spec.lua`, `tests/rift_quest_spec.lua`.
