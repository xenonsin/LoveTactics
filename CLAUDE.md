# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

Project Tactics is a 2D tactics game built with [LÖVE2D](https://love2d.org/) (Love2D), a Lua game framework.

## Running the Game

```powershell
love .
```

Requires LÖVE2D to be installed and `love` available on PATH. On Windows, this may require the full path: `& "E:\LOVE\love.exe" .`

## Tests

Headless test suite (no window), run with the console build:

```powershell
& "E:\LOVE\lovec.exe" . test
```

Any `tests/*_spec.lua` file is auto-discovered by `tests/runner.lua`. Each spec returns a
list of `{ name, fn }` cases; `fn` uses `assert(...)` and is run under `pcall`. Exit code is
0 when all pass, 1 otherwise. See `tests/data_spec.lua` and `tests/hub_spec.lua` for the style.
Keep model/data logic free of `love.graphics` at require-time so it loads under headless tests.

A **syntax check alone** is much faster than the suite (which takes minutes) and is the right
first move after any hand edit to a `.lua` file:

```powershell
& "E:\LOVE\lovec.exe" . parse            # every .lua in the tree
& "E:\LOVE\lovec.exe" . parse models/gate.lua
```

It loads each file without running it and prints the first syntax error with its line; exit 1
if any file is bad.

## Wiki

The [GitHub wiki](https://github.com/xenonsin/LoveTactics/wiki) is a **generated reference to the
DATA** — never edit a wiki page by hand, edit the blueprint. It mirrored `docs/` until 2026-09-20 and
does not any more: the design docs argue about why the game is shaped this way and belong beside the
code that a change lands in, while a wiki is read by somebody who wants to know what a thing *does*.
`docs/` is untouched and still the design source; it is simply no longer published.

`& "E:\LOVE\lovec.exe" . wiki-gen` (`tools/wiki_gen.lua`) renders **59 pages**: every item by class
then by type (913 over 46 class pages), every body by kind (**the Bestiary** — 165 over 7), the Rift's
fifteen floors, **every status** (one `Statuses` page), and the indexes over all of it, into the
gitignored `wiki/`. An item's *Statuses* cell links each status its blueprint names, and each status
entry links back to every piece that applies, removes, wards or plays off it. That index is a
**source scan**: most statuses are landed inside an `effect` function, so the tool reads each
blueprint's text (comments stripped) for `"status_..."` literals and guesses the role from the call
around each one (`clearStatus` removes, `hasStatus`/`requiresStatus` plays off, `statusImmunity`
wards, anything else applies). Traits fold into the items that carry them. Every number is read
through the model (`Item.instantiate` / `Item.growth` at each forge level, `Character.instantiate` for
a stat block), so a page cannot disagree with the game; a column no item in a section filled is
dropped from that table. `tools/wiki-sync.sh` builds and publishes it, and its prune step retires any
page that is no longer generated — which is what took the 38 doc pages down. `. wiki-gen` alone, or
`tools/wiki-sync.sh --build-only`, rebuilds `wiki/` without publishing anything.

**THE THREE KINDS OF PAGE CROSS-LINK, AND THAT IS WHAT THE BESTIARY IS FOR.** An item's *Dropped by*
cell links to the body's entry; that entry's *Carries* and *Drops* link back to the shelves those
pieces sit on; the Rift's composition rows link every name on every floor. A body is addressed by a
`##` heading rather than a table row because **a markdown row cannot carry an anchor** — which is the
one place these pages break the wiki's table idiom, and the reason they do. Each link is built from
the same heading text the section is titled with (`anchorOf`), and `tests/wiki_spec.lua` walks every
link on every page back to a heading that exists, with the slug rule written out a second time there
so the generator cannot grade itself.

**WHAT A BODY IS FIELDED BY IS MEASURED TWICE OVER, and both halves are needed.** The placement census
in `tools/drop_report` sweeps `Encounter.pool`, which is every body a floor can *roll*; a guardian, her
escort, a ward and the Crown are seated by `Descent` directly and are in no pool, so that sweep alone
calls a circle's general unfielded. `riftFloors()` walks the fifteen floors once — the same walk the
Rift page prints — and records who stands on each stair. 63 of the 165 blueprints are reachable by one
route or the other; the rest say *the rift never fields it* on their own entry rather than being left
off. That wording is the measurement and not a stronger claim: a scripted scene can still hand-place a
body (the prologue's demons), which neither sweep can see.

**TWO HOOKS KEEP IT HONEST, AND THEY TRIGGER ON DIFFERENT THINGS ON PURPOSE.** A `post-commit` hook
publishes whenever a commit touches **any `.lua`** — not just `data/`, because the pages are not a
copy of the blueprints: every number is computed through `Item.growth`, `Spoils.depthOf`, `Class` and
`Trait`, so a models-only commit can move every rank on all 46 pages. Resolved transitively that
dependency set is 71 files, so a hand-list would go stale the first time the renderer grows a
`require`; instead the **generated diff is the gate** — when the pages come out identical the sync
finds nothing to commit and the hook stays silent. Skip it once with `LOVETACTICS_WIKI_NOSYNC=1 git
commit ...`. Note it builds from the **working tree**, so uncommitted edits publish too.

The second is `tools/wiki-watch.sh`, a Claude Code `PostToolUse` hook wired in `.claude/settings.json`:
editing a blueprint under `data/items/`, `data/characters/`, `data/races/`, `data/encounters/`,
`data/status/` or one of the folders the status page scans (`traits`, `hazards`, `traps`, `curses`,
`injuries`) rebuilds `wiki/` on the spot, and **fails the edit (exit 2) if the blueprint no longer loads** — so a
broken blueprint is reported against the edit that broke it rather than at commit time. That list is
deliberately short of the transitive truth; the post-commit hook above is the backstop for everything
else. `tests/wiki_spec.lua` holds the pages to their promises.

After a fresh clone, two one-time steps (`.git/hooks` is not tracked, so the hook does not come
with the repo):

```bash
git clone https://github.com/xenonsin/LoveTactics.wiki.git ../LoveTactics.wiki
tools/wiki-sync.sh --install-hook
```

## Framework

- **Engine:** LÖVE2D — callbacks defined in `main.lua` (e.g., `love.load`, `love.update`, `love.draw`, `love.keypressed`)
- **Language:** Lua 5.1 (LÖVE2D's embedded interpreter)
- **No build step** — Lua is interpreted at runtime by the LÖVE executable

## Architecture

The codebase is organized into layers loaded via `require()`. See
[docs/architecture.md](docs/architecture.md) for the full walkthrough; the summary:

- **`main.lua`** — entry point. Forwards every LÖVE callback to the current state and
  handles the headless test entry (`. test`).
- **`scale.lua`** — virtual-resolution scaling. The whole game is authored in a fixed
  **1280×720 logical space** and letterbox-scaled to the real (resizable) window; `main.lua`
  wraps `draw` in the transform and converts mouse coords back to logical space. Draw and
  position everything in 1280×720 coordinates — use `Scale.WIDTH`/`Scale.HEIGHT`, not
  `love.graphics.getWidth/Height`. F11 toggles fullscreen.
- **`states/`** — screens as plain tables with optional LÖVE callbacks (`enter`, `update`,
  `draw`, `keypressed`, `mousepressed`, `gamepadpressed`, …). `states/init.lua` is the
  minimal manager: `State.switch(state, ...)` sets the current state and calls its `enter`.
  Flow: `menu → hub → Quest Board → Gate → quest map → battle`.

  **THE RIFT IS WALKED, AND NOTHING RESETS (2026-12-29)** -- see [docs/free-roam.md](docs/free-roam.md). A
  floor is a generated free-roam map (`models/field.lua`, fifteen floors on eight biome generators), walked
  with WASD, a stick or a dragged virtual stick (`models/field_walk.lua`, `ui/field_view.lua`) with the
  company trailing the leader. Fodder fights are a hidden roll; elites and the boss are visible roamers.
  `models/field_run.lua` seats the field on Delve's run (`FieldRun.ON`; the doors below are parked behind
  it). A boss opens the next floor as a start from the Gate (`player.fieldBeaten`), every walk regenerates
  (`player.fieldVisits`), and a wipe keeps everything. The town shuts every house shelf and opens every
  other room from the start (`Offer.FIELD_TOWN`); the market stands the starter weapons and rolls three
  wares at the company's level (`Market.FIELD_TOWN`). Class change is unparked (`Class.titleOf` names "X,
  the Knight"), blessings mirror curses (`models/blessing.lua`), and Act 0 is a hand-drawn map
  (`prologue.FIELD_ROWS`, `Field.authored`).

  **THE RIFT IS BACK, CONDENSED (2026-12-22)** -- see [docs/rift.md](docs/rift.md). The Rift's card is on the
  plaza again and the Quest Board's is parked (its blueprint deleted; the hunts park with it). The Gate's stair
  opens a **delve** (`models/delve.lua`, `states/delve.lua`): **8 floors** (seven circles and the Crown), each
  **three rooms picked by doors** (five until 2026-12-28; 2-3 doors naming the room behind them, one step visible, a fight behind
  one of them every time) and then the circle's general. Rooms: fight, elite (pays a relic; the mini boss
  is one of them), chest (trapped / mimic), merchant, shrine (Altar / Weeping Stone), camp (half heal,
  re-equip, potions; once a floor), "?", and the run's companion as a "Stranger". The run resets every time;
  **climbing out only at a stair**, so a run ends at a stair or a wipe and both count. A floor reads at tier
  2N on the old 15-floor axis (`Delve.tierOf`), so danger, drop band and the 0-15 ladder are unchanged.
  **Relics, Experience and classes are un-parked** (`Relic.PARKED`, `Experience.PARKED`,
  `Class.TECHNIQUE_PARKED` all false; **since 2026-12-26 changing class, the equip gate and a shelf's class
  gates are parked again -- `Class.CHANGE_PARKED`, `Character.EQUIP_GATE_PARKED`, `Vendor.CLASS_GATE_PARKED`
  all true: a body keeps its class, every body wears every item, and only a house's completed quests open
  its shelf; the class-unlock deeds became deed goals on the house quests**), so the
  paragraphs below on the board, the hunts and "a level is a quest won" describe PARKED systems. The
  generals speak Hades-style off `data/boss_lines/` (`models/boss_lines.lua`): the circle's scene first,
  then a line per meeting; the author writes them, and every slot is a `[Placeholder: ...]` until then.
  `tests/delve_spec.lua`. **Act 0's floor one is a door floor too** (`Delve.authored`, `prologue.runDoors`):
  seven written rooms and the Champion, and a door you skip WAITS for the next room, so no route can miss
  an item (the author's rule) and the doors decide the order. A Party button stays up between its rooms.
  `tests/prologue_doors_spec.lua` walks all 16 orders.
  **QUESTS RETURN AS RIFT MODIFIERS (2026-12-23)**: the Gate's board posts four generated quests (a goal, a
  burden and a boon), up to four carried per run, counted only on climbing out (`models/rift_quest.lua`,
  docs/rift.md "Quests"). **A house's shelf rung is its completed-quest count now, not class level**
  (`Quest.shelfRung`, and the forge ceiling with it); wearing still needs the class level.

  **THE QUEST BOARD REPLACES THE RIFT (2026-12-17)** -- see [docs/quests.md](docs/quests.md). Each
  posting is a House's, and its map is a 7-row node map in the style of Slay the Spire
  (`models/quest_map.lua`, `states/quest_map.lua`) that always ends at a boss. One story posting per
  tier (`data/story_spine.lua`) moves `player.questTier`. A fight pays only its bodies' loot lists
  (`Spoils.DROPS_ONLY`). The trip counts only when the boss falls. Relics, the Hoist and the Mule are
  parked. The prologue's flight leg was a linear map until 2026-12-22 (it is on the door screen now). Everything below about the rift, the floors and
  the overworld describes the PARKED mode, which the debug column's "Rift (parked)" still reaches.

  **A POSTING IS A HUNT, WALKED ON THE OVERWORLD (2026-12-21)** -- see [docs/hunts.md](docs/hunts.md)
  and `models/hunt.lua`. Set Out (`states/gate.lua`) builds a rift floor at the posting's tier
  (`Hunt.floor` over `Descent.floorQuest`, the old floor size) whose one end is the **quarry**; the node
  map is parked for postings (`Hunt.ON`; the prologue's flight leg still walks it). The quarry is a
  LOCK: the posting names its locks (`Hunt.locks`, an authored `locks` list or read off the blueprint)
  and every fight against it writes what it showed onto `player.huntLog` (`Hunt.recordFight`, off the
  `castSeen` / `weakSeen` stamps in `models/combat.lua`). A loss, or walking out at the `ascent` stop,
  keeps what was found (`QuestRun.lose`); a win always drops one of the quarry's own pieces
  (`Hunt.guaranteeKey`) and levels the company only the first time (`Hunt.levels`). One or two camps
  (the Rest stop, with Re-equip and Potions rows) replace the parked HUD buttons. A quarry with
  `flees = { below = share }` breaks off once and is followed, its damage carried on the run
  (`run.quarryShare`). `tests/hunt_spec.lua`.

  **CLASSES ARE PARKED AND A LEVEL IS A QUEST WON (2026-12-18).** A body cannot change class and the
  player never sees one (`Class.CHANGE_PARKED`: no Classes tab, no first pick at the arrival, no class
  line on any sheet, card or tooltip). It grows by a **native chart** (`Growth.chartOf`: the blueprint's
  class table + `personalGrowth`, or a whole authored `growthChart` -- the avatar's) plus
  `Growth.BONUS_POINTS` (2) rolled per level off the save's seed (`Growth.bonusFor`; roster only, so
  enemies, drafts and netplay grow by the chart alone). **Every body's level is `Player.companyLevel` =
  1 + `player.questsWon`**, advanced by `QuestRun.complete` → `Player.winQuest`, which levels the whole
  roster (bench and recruits too) and hands the city's Advancement panel the rows. Experience still
  accrues and levels nobody (`Experience.PARKED`). The class-level equip gate is parked
  (`Character.EQUIP_GATE_PARKED`). Technique and class levels still bank and still gate the shelves and
  the forge. `tests/quest_level_spec.lua`. Wherever the text below talks about declaring classes,
  the equip gate, or XP levels, it describes the parked system.

  The old flow was `menu → hub → Gate → game`. **The campaign was the descent** (`states/gate.lua`,
  `models/descent.lua`): one rift of **15 floors** — seven circles of two, plus the Crown under them —
  fought a floor at a time, with the Gate at the edge of the city as its only door.

  **The rift resets every run (2026-10-24).** Every descent starts at floor 1 on freshly generated
  ground: `Seed.run` folds `runsStarted` into the lap seed, and a floor's board is (run seed, depth).
  Within a run a floor the company walked is kept on the run (`Descent.keepFloor` → `run.floors`, saved
  with `descentRun`), so "Up to floor N-1" finds it as it was left; nothing is kept between runs. A floor
  keeps its **identity by depth** -- its circle, biome, stair guardian, named elite and companion posting
  -- and only the layout changes (the elites are re-dealt off the lap seed and the depth,
  `Descent.eliteSeed`; the circle order still shuffles per run once the Crown has fallen). A floor
  crossing is **about 4 fights** -- the stair, one or two elites, and what the prowl deals
  (`Descent.prowlSteps`, 25 steps on floor 1 to 47 at the bottom) -- about 65 a run, measured with
  `. floor-fights` (`tools/floor_fights.lua`; the table is in `Descent.FLOOR_FIGHTS`'s header). Climbing
  out from any floor ends the run and banks the haul; relics are lost (`Relic.endTrip`). (The rift was
  one persistent place with a map book on the player, `player.floors`, from 2026-09-17 to 2026-10-24;
  an old save's field is ignored on load.)

  Between runs you come back up to the **Ward** to rest an injury off
  (in descents, free) or buy it off (40g), and to the **Touchstone** to have what you found named. An
  injury is one of **seven named kinds**, dealt off the save's own seed when a body is carried out -- a
  sealed share of a pool, a broken leg, a torn shoulder, a rattled head -- and they STACK, floored per
  stat so a veteran can be ruined and never made inert. Nothing in a fight lifts one: every badge is
  authored uncleansable, which closed a live hole where a Cure stripped the campaign's own attrition
  meter. See [docs/injuries.md](docs/injuries.md). Injuries outlive the trip and the roster is
  unbounded, so a bad trip costs **a body on the bench**, never a bill — the law in
  [docs/the-count.md](docs/the-count.md). What a company carries down is what the four
  who walk down have in their grids, **and nothing else**; the stash stays in town.

  **NOTHING IS PACKED IN TOWN, THE BAG HAS NO BOTTOM, AND A WIPE EMPTIES IT (2026-11-24).** The bag
  (`player.pack`) is the rift's container: every find lands in it, it holds any number
  (`Descent.carryMax` answers `math.huge`, so no chest refuses), and `Descent.wipe` empties all of it
  (forging stock included -- the hoist and the mule can send it up; only bound pieces stay) on top of
  the trip's finds. The town screens show the stash
  alone -- the Armory/Gate pack band (`pool = "both"`) and the bag upgrades (`Descent.buyBagStep`,
  `player.packUpgrades`, ignored on load) are gone -- and `Player.unpack` empties anything left in the
  bag on entering the city and at the top of the stair. `Player.stow` is the ONE seam that routes a
  grant, so no other seam learns a rule; `Player.packOpen` is the flag, and it reads `descentRun.entry`
  rather than `descentRun`. **Act 0's finds land in the bag too** (`Player.findsToPack` = packOpen or
  `prologueBeat` set) and are unpacked onto the shelf when the city is reached.

  **TWO WAYS TO BANK PART OF THE HAUL MID-RUN** (`models/send_up.lua`, `ui/panels/send_up.lua`): the
  **Hoist**, a stop on every floor (`kind = "hoist"`, `Descent.sendUpStops`, a seat of its own in
  `floorBudget`) that sends `SendUp.HOIST_LIMIT` (3) pieces from the bag to the stash once; and the
  **Rift Mule**, found once on floor `SendUp.MULE_FLOOR` (5, `kind = "mule"`, `Descent.muleStops`,
  `player.riftMule` saved), after which a *Send Mule* button on every floor's map (M, left shoulder)
  sends `SendUp.MULE_LIMIT` (2) and the mule is away for `SendUp.MULE_REST` (5) won fights
  (`run.muleRest`). It never fights. A send writes the piece into `run.entry.stash`, or the wipe's diff
  would still read it as a find. `haulBonus` gear (Still Hungry, +2) widens both sends.

  **AND THE BAG IS ONE NUMBER AND THE HAUL ANOTHER, WHICH MUST NOT BE COLLAPSED.** `Descent.carried`
  counts the BAG (slots) and is what the *"Carrying n"* readout asks. `Descent.found` is the diff
  against the entry snapshot -- quantities -- and is what the stair's toll (`Descent.tollFor`) and Still
  Hungry's bite ask: *a stair that could reach into somebody's hand for their sword would be a robbery
  rather than a price*. `tests/pack_spec.lua` holds both halves.

  **A wipe ends the run and costs three things (2026-10-24, `Descent.wipe`).** *A fall is a fall:* every
  body knocked out is injured, win, rout or wipe, through `game:inflictInjuries` -- the avatar, Rowan,
  Xin and the companions come home injured. *The haul is lost:* the trip's finds (`Player.takeAtRisk`'s
  diff against the company as it walked in) and everything else in the bag are gone outright; nothing
  the company owned in its grids or on the shelf when it walked in is taken. *Hires who fell die:* every hire in the expedition leaves the roster for good
  (`Hire.dismiss` -- the company's gear on the body goes back to the stash), and the city's rout notice
  names them. A wipe still counts as a trip (`Gate.homecoming`). (The carrier that held the haul on the
  fall tile and the stranded hires lasted one day, 2026-10-23, and went with the persistent rift.)

  **PEOPLE ARE BACK IN TRAFFIC, AS ADVENTURING PARTIES** (`models/adventurers.lua`, 2026-10-09). The
  2026-09-22 deletion of human companies stands for what it named -- a company met by a company stalls --
  and these return under the limits written against it: a core of three that grows with depth to six
  (`Adventurers.sizeAt`), at most one sustain body per three, and a budget of their own
  (`tests/party_budget_spec.lua`). A party is written in CLASSES: one race-free body per class
  (`character_adv_<class>`), fielded as `character_adv_<class>@<race>`, which `Character.defs` resolves
  lazily so `pairs` never sees the derived ids. Half the bodies come from a race that leans to the class.
  A party opens on the floor its deepest class unlocks and never leaves; parties take 20% of a floor's
  ordinary draws (`Descent.floorPool`), excused the light-fight filter because **every class open on a
  floor must stand in some party there** -- a body drops from its own class shelf half the time and its
  parents' the other half (`Spoils.lootSharesOf`), so the parties are what keep every shelf droppable.
  Sixteen race items carry a race equip gate (`Character.canCarry`; docs/classes.md says why). The
  wiki prints them on their own Adventurers page, apart from the bestiary.

  **THE HIRING BOARD OPENS ON TRIP 3** (2026-10-24; it waited on the Crown for a week before that): its room
  in `data/buildings/hunters_lodge.lua` is a scheduled feature (`Offer.SCHEDULE`), and the roster is
  capped at six (`Hire.ROSTER_CAP`) until `Player.hasFinishedCampaign` -- the first time the Crown is
  broken. A Stray Delver saved alive in an objective fight may join as a hire too (`game:offerDelver`),
  and the first companion after Gyeom is dealt onto the second circle, floors 3-4, with no roll
  (`Descent.secondCompanionOwed`). **Character creation** (`states/character_creation.lua`) sits between the opening
  narration and the first fight, and asks **the name only** -- no people, no class, no look. The avatar is
  the blueprint's human and starts as a Novice that EARNS its first class (`data/class_requirements.lua`,
  `Class.canUnlock`, a Charter Seal per unlock; the city opens one shelf and one feature per trip home,
  `Offer.SCHEDULE`). The people step was cut (2026-10-16) because a race on the avatar broke the first
  fight's lesson, which is counted against the bare blueprint body. `Character.setRace` and the per-body
  `snap.race` stay on disk with no caller in play.

  **AND THE COMPANY CAN HIRE STRANGERS** (`models/hire.lua`, `ui/panels/hire.lua`, 2026-10-12). Three
  per homecoming on the Hunter's Lodge desk (from trip 3), 40g each, in the seven roots
  plus any class the company has opened, of any of the eight playable peoples (`Adventurers.LEAN` at
  50%). **A hire is a function of its id** -- `character_hire@<class>.<race>.<roll>` re-derives the name,
  the zero-sum stat spread, the one-stat aptitude (`personalGrowth`), the tint and the rung-0 kit -- so
  `Character.defs` resolves it lazily beside the adventurer variants and a save needs only the id; the
  board itself is stamped on `player.hireBoard` because its class pool and a gifted stranger's find
  read live state. Hiring never raises a shelf (`Quest.shelfRung` reads the roster's best holder, so a
  hire's technique is capped at what somebody already holds). Hires never speak and are never
  companions; the Armory's Manage handle renames or dismisses them. They are why 14 of the 16 race
  items can be worn at all -- every authored body is human. `tests/hire_spec.lua` holds it.

  **ABOUT A THIRD OF THE RIFT'S FIGHTS WIN ON SOMETHING BESIDES KILL-ALL** (the objective pass, 2026-10-21):
  assassinate, break (`targets`), reach, hold, survive, heaps, rescue (`captive`), an enemy runner
  (`escape`), and `orKillAll`. The charge every protect/defend/rescue is fought over is the **Stray Delver**,
  rolled per fight off the seed (`models/delver.lua`). An objective win ROUTS the survivors and pays like a
  kill-all; an objective fight is rated (`EncounterBattle.cellRated`) but never walked off. Waves live in
  `models/waves.lua` so `tests/objective_fight_spec.lua` can play every objective fight headless, inside its
  own turn budget, and hold every floor to two shapes. **Stairs stay eliminations** -- every general and mini
  boss is won by killing (the author's rule). The table is in docs/adding-content.md.

  See [docs/overworld.md](docs/overworld.md) for the floor it is walked on and
  [docs/identification.md](docs/identification.md) for what a floor pays.

  **Two systems are parked, and both are one flag or one file from coming back.** *Iselle's tally*
  (`Descent.COUNT_PARKED`) charged a mark for climbing out, which prices the loop this design is built
  on. *The Bounty Board* is parked: its blueprint is deleted (it stood on the houses' square, and that
  square is gone with the fold) while `models/bounty.lua` stays on disk and stays required by six
  models. It posted a ground, a tier, a body and the **piece** it owes, as side work against a dungeon
  that is the real content; if it comes back it comes back as a ROOM on a desk. See
  [docs/bounties.md](docs/bounties.md).
- **`ui/`** — reusable widgets that support **mouse + keyboard + gamepad** (project standard;
  see `ui/menu.lua`, `ui/building_map.lua`). Pop-up panels live in `ui/panels/`.
- **`models/`** — logic + instantiation over the data layer. `models/registry.lua` auto-loads
  a `data/<type>/` folder into a table keyed by filename. `models/sprite.lua` is a tolerant,
  memoized image loader (returns the path string if art is missing or `love.graphics` is absent).
- **`data/`** — declarative blueprints, one Lua file per entity (`characters/`, `items/`,
  `buildings/`, `quests/`, plus `player.lua`). Models copy these into mutable runtime state;
  blueprints stay immutable. Weapons additionally follow a per-family contract (axes cleave,
  daggers bleed) — see [docs/weapons.md](docs/weapons.md), enforced by `tests/weapon_spec.lua`.
  Every item also belongs to a **class**, which is the vendor shelf that stocks it **and an equip gate**:
  a piece above rung 0 needs its wearer at `unlockLevel` IN THAT EXACT CLASS (`Character.canEquip`,
  asked only where a player equips, never by `addItem`, which fights use too; consumables exempt; a
  find still lands in the bag) — see [docs/classes.md](docs/classes.md), enforced by
  `tests/class_spec.lua`. An item's `unlockLevel` is its **grade rank, derived not authored** — what a
  thing is worth sets where it sits — and only three kinds of thing carry a `price` at all: abilities,
  consumables, and a house's opening weapon. **Everything else is found in the rift** -- and a counter
  deals it once the CLASS HAS GROWN THAT FAR. **Class level is the only gate on a shelf**
  (`Quest.shelfRung`, the roster's best holder): the rift is the head start, the class ladder is the
  backstop that guarantees the piece is reachable at all.

  **ONE LADDER, ONE FIELD, ONE RUNG PER FLOOR.** `unlockLevel` runs `0..Class.CLASS_LEVEL_CAP`, the cap
  is **15 — the floor count** (`Descent.FLOORS`), and an AVERAGE rung costs a floor and a quarter of
  committed play (`Class.CLASS_LEVEL_STEP = 28` -- a floor measures 22.5 since the 2026-10-24
  reset cut a floor to about four fights, `. floor-fights`; it was 50 against the persistent rift's ten).
  **The curve is FRONT-LOADED (2026-11-23)**: rung 1 costs half an average rung (`CLASS_LEVEL_FRONT`) and
  each rung after costs 2 more (14, 16 ... 42), total held at 420, so a diving body keeps pace with the
  equip gate's finds to about floor ten. `Class.classLevelCost` is the only place the curve lives. So the class level that buys a piece and the floor
  the rift gives it up at are the same number, which is what `tools/drop_tier.lua` always claimed and could not
  deliver while the cap was 8 against fifteen floors. It WAS two fields -- `unlockQuests` (a grade rank
  named for the retired quest board) and `dropTier` (a depth counting from 1) -- with 231 blueprints
  carrying both and an off-by-one between them; `tools/ladder_fold.lua` folded them and records the
  measurement that made it safe. Re-cutting the cap restretches the drop band, the forge ceiling, the
  market's rotation, the salvage span and the mastery scalar on its own; what it does NOT restretch is
  authored data, so a re-cut owes `. ladder-fold`, then `. balance-rescale apply 0`.

  **HOW MANY A RUNG DEALS IS A CURVE, AND `tools/shelf_curve.lua` OWNS IT.** Two passes write
  `unlockLevel` -- `. grade-report` deals a class's PRICED stock, `. drop-tier` its FINDS -- and the
  player meets the SUM at one counter, which neither could see. The shipped result was the Bastion
  opening `5 2 5 1 3 3 9 4 ...`, nine wares at knight 6 and **fifteen of the city's 112 rungs opening
  nothing at all**. One shape now governs both: a **ramp**, every rung handed one ware before the
  surplus is spread, so the front deals two or three where the deep end deals five or six. **Rung 0 is
  the re-arm floor** -- the graded spread starts at 1, and what sits below it is a house's opener plus
  what an author has pinned as gated by nothing (the nine standing draughts: a rung is a gate, and a
  gate on a healing potion prices a need). **And the finds are cut PER CLASS**, but only where a class
  can fill a ladder: the seven roots carry 20-57 finds, every discipline ten or fewer, and a band
  thinner than the ladder keeps the rift's GLOBAL grade order -- because a body's drop list spans many
  classes and within one list the tier IS the rarity ([docs/drops.md](docs/drops.md)). Re-spreading
  owes `. grade-report apply`, `. drop-tier apply`, `. balance-rescale apply 0`, iterated to a fixed
  point; `tests/unlock_ladder_spec.lua` holds the curve. There is no discovery gate -- a ware is not
  shut until you have carried one out, and `player.found` feeds the BESTIARY now, not a counter
  (removed 2026-09-19; docs/shelf.md narrates why).

  **Three lock reasons, one field** (`Vendor.lockReason`): `"rung"` (grow the class), `"class"` (unlock
  the discipline -- itself a class-level gate one step removed), and `"monster drop"`. The last is
  `unstocked`: a body's own trophy, which is **visible on the rack and never sold**. It used to be
  invisible -- no price meant it never entered `Vendor.stock` at all -- so the rarest pieces in the game
  could not be learned about at any counter. It is stocked and greyed now, and the price stays nil in
  BOTH directions (`Vendor.sellValue` answers 0): visible is not the same as merchandise. See [docs/shelf.md](docs/shelf.md) (`models/grade.lua`, `. grade-report`,
  `. drop-tier recut`). *Which body* hands a found item over is [docs/drops.md](docs/drops.md) —
  `. drop-report` measures reachability by placement, and is the pass to run before authoring a
  drop list. **That measurement is exported (`drop_report.sources()`) and printed on the wiki as the
  "Dropped by" column**, so the pages name the body a player can go and kill; it is ONE measurement
  on purpose, because a page naming a body the report calls unreachable would be a disagreement with
  nothing to show it. Today 85 of the 388 rift items come off a named body and the other 303 fall out
  of the depth-banded draw, which is why a blank cell there is an answer and not a gap.
  An item may also rewrite a **rule of the game** for its bearer (`rules`, `Item.RULE_NAMES`
  — health pinned at 1, no walking at all, mana paid in blood), open a fight wearing a status
  (`openingBoon`), or act *between* fights on an expedition (`encounterCleared`, `models/item_hook.lua`).
  All three arrived when the **relic shelf was parked** and its 25 surviving effects became items — see
  [docs/relics.md](docs/relics.md). **Relics came back on 2026-10-24 as a per-trip layer** (`Relic.PARKED =
  false`): the whole company holds them, a stair beaten for the first time offers a pick of three, an
  elite drops one (one per floor), the Merchant, Altar and Weeping Stone deal them, and both exits clear
  them (`Relic.endTrip`). They are the reason to stay down. The 25 items stay items beside their relic twins.

  **A PIECE MAY ALSO BE CURSED, and a curse speaks the item's own vocabulary** (`models/curse.lua`,
  `data/curses/`, [docs/curses.md](docs/curses.md)). It is the mirror of *broken*: broken means the piece
  stops working and the Forge fixes it for gold; cursed means the piece works **against** you and the
  Cathedral's rite lifts it — free but costing two trips with the piece on the altar, or `Curse.fee` in
  gold to skip them, which is `models/injury.lua`'s law with an item where the body goes. A blueprint here
  declares the fields an ITEM declares (`bonus`, `resist`, `maxBonus`, `rules`, `traits`, `openingBoon`),
  so it folds in beside the piece at `Combat.applyUnitPassives` with no new balance surface; its one
  field of its own is `binds`, which makes `Item.isBound` answer true and thereby reuses every refusal in
  the game. Hexes arrive from a trap (`ctx.curse`), a cast (`fx.curse`), a blueprint born hexed
  (`curse = "..."`), or the Touchstone naming a find that was sealed with one.

  **AND A HEX IS A RESOURCE AS WELL AS A COST**, which is what keeps the Cathedral a decision rather
  than a chore. Three verbs, one per house, asserted over the shelf by `tests/curse_shelf_spec.lua`
  rather than only written down: the **Shaman** MANIPULATES (counts, moves, spreads, wakes, lends) and
  never ends one; the **Exorcist** ENDS and PREVENTS (the two rites, and `curseWard`); the **Cathedral**
  stays open to every company, priest or not, which is `docs/the-count.md`'s law holding. Counting rides
  `ab.counter` + `counterGates = false` -- the pair `weapon_last_word` already wears -- so the grid
  badge, the tooltip row and the effect's multiplier are one call. *Lifting is a high-level priest
  thing* needed no new gate: `Quest.shelfRung(player, "cathedral")` already reads the roster's best
  priest level, so a priced rite at a high `unlockLevel` is invisible until somebody has climbed it.
  **AN ABILITY MAY NOW BE CAST OUTSIDE A FIGHT** (`outOfCombat = true`, `Player.partyAbilities`). The
  overworld Use panel gathers it beside the draughts and `kind` tells them apart -- a *drink* spends a
  stack and is gone, a *cast* spends a pool that `Player.camp` partly refills. A road cast runs a
  second, smaller effect, **`roadEffect(ctx)`**, with a four-verb context (`heal`, `restore`,
  `liftCurse`, `say`): an ability's `effect` is written against Combat's forty-verb `fx` table, all of
  it about a board that does not exist out here, and faking one would be forty stubs that silently do
  nothing. It costs exactly what it costs in a fight -- no surcharge (authored 2026-09-20).
  `data/meals/` is the one content type that is *not* an item: the Cafe's supper,
  one per day out, worn by the whole company — see [docs/meals.md](docs/meals.md).
  There is **one currency**, gold — no valuables to carry out and sell, no scrip; an end simply pays a
  richer purse (`Spoils.endPurse`) — and what keeps an underground purchase from being priced against a
  permanent upgrade is a ceiling rather than a second purse (`Spoils.askingPrice`). See
  [docs/economy.md](docs/economy.md); `tests/economy_spec.lua` is what keeps it that way.
  **GOLD IS A STACK, AND NONE GOES DOWN (2026-11-24).** The coin is an item
  (`data/materials/material_gold.lua`, a `currency` material kept out of every forging-stock count):
  one slot in the stash in town, one in the bag underground. `player.gold` is a VIEW onto the stack in
  the container `Player.packOpen` names (`Player.bindGold`, a metatable set by `Player.new` and
  `Save.restore`; a test's plain `{ gold = n }` table stays a number), so the hundred-odd readers and
  writers spend the right coin unchanged. The bag starts every run empty and the Gate opens no purse:
  a run spends what it finds, a wipe loses the bag's coin, the hoist and the mule can send it up, and
  climbing out merges it onto the shelf. `tests/gold_stack_spec.lua`.
- **`assets/`** — images/audio/maps referenced by path from data files (e.g.
  `assets/hub/city.png`), loaded lazily through `models/sprite.lua`. A missing file resolves to its
  path string rather than crashing, so art can land incrementally — which also means the art debt is
  invisible without a sweep. [docs/art-assets.md](docs/art-assets.md) holds the specs, sourcing and
  artist brief; `& "E:\LOVE\lovec.exe" . art-report` counts what is still outstanding.
- **`art/`** — hand-made and commissioned art, **tracked** (where `assets/` is gitignored build output).
  `. art-build` regenerates every composed icon and token unconditionally, then copies `art/` over
  `assets/` so drawn art wins by landing second; `. art-build stale` fails when `assets/` is behind its
  inputs — run it after any re-tier, since `repRank` drives an icon's frame and pips. `art/bases/` is the
  exception: those SVGs are composer *input*, the drawn replacements for the game-icons.net stand-ins,
  and `. art-source` reports how many of the 410 shipped silhouettes are still third-party.

### Hub city & pop-up panels

`states/hub.lua` is the town screen. Buildings are data-defined clickable hotspots
(`data/buildings/*.lua`, positioned in the 1280×720 logical space) rendered by the
`ui/building_map.lua` widget. Clicking a building opens a **modal pop-up panel** — an
overlay owned by the hub state (not a separate state), so the city stays visible behind it.
The hub tracks `activePanel` and routes input to it while open.

**SEVEN OF THE NINE CARDS ARE COUNTERS, and a counter is a shopkeeper with a DESK**
(`models/counter.lua`). Pressing a house plays what it owes you (`models/vendor_visit.lua` — the
greeting, any new discipline), then its **counter scene**, which ends on one node carrying `choices`:
the rooms behind that door. The `answer` on the committed choice names a room, the host opens that
panel, and **closing it returns to the desk** rather than to the plaza (`Conversation.play`'s
`opts.startAt`), so a player can set a bone, read a find and browse without the door shutting between
them. Only the Rift (a whole screen) and the Armory (one panel) are plain doors.

**A ROOM IS AN `offers` ENTRY** (`models/offer.lua`): `{ answer, panel, vendor?, gate?, quiet? }`. A desk
line shows when its room is open (`when = { offer = "mend" }`), and **a door is drawn when ANY non-quiet
room behind it is** — so the city grows *inside* doors as new lines rather than as new plates. A folded
room keeps its own `vendor`, which is why the Undercroft's desk can open the town counter beside the
fence's own shelf without the two shops merging.

**THE CITY IS PACED ON `trips` — COUNTED trips (`Player.tripsHome` reads `player.tripsCounted`), never on
depth.** A trip counts on the homecoming when it won a fight or wiped (`Gate.homecoming`), so an empty dip
opens nothing, rests nothing and pays no purse; `runsStarted` still seeds the run and nothing else. `expeditionsOut`
is `max(bounties, deepest)`, and depth is bursty: measured, a company that dived to floor four on its
first trip came home to four doors at once and then three empty homecomings, while a floor-one farmer's
city froze forever. Trips climb one at a time, so **one room per homecoming** falls out of the unit.
Trips pace the city; depth paces the shelves. The feature schedule (`Offer.SCHEDULE`): reading 1, market
counter 2, hiring 3, forge 4, supper 5, bestiary 6, duel 7, study 8 — plus the mending, which is Act 0's,
and one shelf per trip beside it. The two backstops sit last on purpose, so inserting a room pushes them rather than colliding.
`quiet = true` lets a room open without announcing its house (every shelf is quiet — a class rung is a
reward the player cannot see), and `announce = {...}` is the one condition under which a quiet room
speaks up anyway. `gate = { any = {...} }` is the event-plus-backstop pattern.

**BUT A HOUSE IS PACED ON ITS CLASS, NOT ON ITS OTHER ROOMS.** A flatly quiet shelf meant the seven
class houses arrived in whatever order the rooms *behind* them were scheduled — fighter last because
**PvP** is last, not because fighter gear is late. **Declaring a class in the Roll — or hiring a body
born to one — opens the house that shelves it, on the spot** (`announce = { declared = true }`, asked
through `Vendor.shelves`, so a crossing opens both its parents' doors). Every trips gate above is
untouched underneath as the backstop: a company that declares nothing sees exactly that schedule. The
mark is **one-way** (`Class.taken`, persisted) — changing class back must never shrink the city.

**ONE BOARD, AND IT IS FULL AT NINE.** `Building.GRID.city` is three columns by three rows with the Rift
taking the taller middle slot: eight ring slots, filled by the Armory and the seven houses. Dropping a
tenth card in on top of another draws two plates over each other, which has shipped once already — so a
new room belongs on a desk, not on the board. (`GRID.houses` and the `district` field are gone with the
second board; `states/houses.lua` is deleted.) See
[docs/adding-content.md](docs/adding-content.md) to add a building, quest, or panel.

**`tools/extract_strings.lua` REGENERATES every conversation it stamps**, so a field it cannot serialize
is a field that silently vanishes the next time anyone adds a line — this ate per-choice `when` on all
seventeen desk options once. Teach `serializeChoice`/`WHEN_KEYS` in the same change that teaches the
resolver a new field; `tests/conversation_spec.lua` holds authored scenes to the tool's own key lists.
