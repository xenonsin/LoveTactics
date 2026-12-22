# Quests as hunts: the boss is the lock, the build is the key

*2026-12-22: PARKED with the Quest Board.* The campaign is the condensed rift ([rift.md](rift.md)); a hunt
is walked only if the board comes back.

*2026-12-19, revised 2026-12-20. **Built 2026-12-21** (`models/hunt.lua`, `tests/hunt_spec.lua`); see
"As built" at the end for what the code does where this left a choice. It replaces the node map in
[quests.md](quests.md) with the parked overworld ([overworld.md](overworld.md)); the board, the
postings and the story spine stay. The author's answers are in Decisions; what is still open is at the
end.*

## The goals

1. **Fights are the product.** As much tactical play per minute as possible.
2. **Preparation is the second pleasure.** Putting a build together to beat one particular foe.
3. **A quest is a hunt.** Every posting names a quarry, and bringing it down is the point.
4. **The quarry is a lock and the build is the key.** The boss poses a problem the company's usual
   build does not solve. The player reads it, re-tools and tries again.
5. **A failed attempt still moves you forward.** You come home knowing more and holding what you
   found, so changing tactics is within reach.
6. **Hunting and gear progression go hand in hand,** as in Monster Hunter. The quarries you bring
   down are where the keys to the next ones come from.

## The node map goes, the overworld comes back

The node map (`models/quest_map.lua`) borrows Slay the Spire's route choice. A route is only worth
reading when each choice costs something the run then carries, and here nothing builds up during a
quest: relics are parked, and levels and gear come from town. The map sits between the two real
decisions (which hunt, and how to fight it) and adds a screen without adding tension.

A hunt wants ground to cross, as in Monster Hunter: the quarry is somewhere out there, and the company
goes out after it. So a hunt is walked on **the parked overworld** (`models/overworld.lua`,
`states/game.lua`), at **the old floor size**, with **the quarry standing at the far end**, where the
stair guardian stood (the far end of the floor's longest walk, `longestWalk`).

The overworld has to be more than transit, which is the failure [overworld.md](overworld.md) records of
its own early floors. What it adds to a hunt is the quarry's **territory**: its brood on the way, finds
to carry home if the hunt fails, and **camps** where the company can re-tool once it has seen what it is
up against (below).

## The loop

1. **Pick a hunt** on the board. The posting names the quarry and its locks.
2. **Prepare** in town: equip, buy, sell, forge, and choose which four bodies go.
3. **Hunt:** cross the quarry's ground on the overworld, through its brood, past camps, to the quarry
   at the far end.
4. **Win:** the posting pays, the quarry drops its pieces, and the company level goes up by one.
5. **Lose** (to the brood or to the quarry): come home knowing more about the quarry and keeping what the attempt found. The fallen
   are injured, as now. Re-tool and go again.

## The lock

A quarry is built around one or two **locks**: a problem that beats a build that ignores it. Each
lock has to be readable, and it has to have **at least two keys from different Houses**, so the
answer is a choice of build rather than one mandatory piece.

Kinds of lock, as examples rather than a fixed list:

| Lock | What it beats | Kinds of key |
|---|---|---|
| A hard shell (high defense) | Plain physical damage | Magic, armor-piercing, defense shred |
| An element it shrugs off | A one-element build | A second element, a vulnerability applier |
| It heals or regenerates | Slow chip damage | Anti-heal, burst, healing-to-damage |
| It calls a brood | Single-target damage | Area damage, crowd control, a wall |
| It applies a crushing status | A company without answers | Cleanses, wards, immunities |
| It reaches far, or flies | Melee that must close | Range, pulls, pins, terrain |
| It enrages on a clock | Cautious, slow play | Damage now, tempo, extra actions |
| It punishes clustering | Packed formations | Spread positioning, movement |

The game already has most of the vocabulary: resists and vulnerabilities, statuses and status
immunity, traits, the bestiary. The work is authoring quarries around a lock on purpose, not new
systems.

## What the player knows

**The locks are named up front; the details fill in.** The posting and the quarry's bestiary entry
say what the problem is ("a hard shell", "calls its brood"), so the first attempt can be prepared
for. The numbers, the phases and the exact weaknesses are hidden until an attempt reveals them, and
the bestiary keeps what was learned for good.

**An attempt records what the fight showed:** a phase reached, a weakness hit, an ability the quarry
used. Playing further into the fight teaches more, so a near miss is worth more than a rout without
paying anything but knowledge. Nothing about a lock is a gotcha.

## The brood on the ground

The fights on the hunting ground are the quarry's brood, or the creatures of its ground. They do two
jobs:

- **They hint at the lock.** The brood shares something with the quarry (its element, its shell, its
  status), so the fights on the way are smaller versions of the problem.
- **They pay.** Each drops its bodies' pieces and gold as any fight does, and what they drop is kept
  even if the quarry wins. That is what a lost hunt brings home to re-tool with.

The map's knowledge comes **from fights, not from the ground**: there are no tracks or signs to read on
the walk. What the company learns about the quarry is what a fight against it (or its brood) showed.

**Falling to the brood is a lost hunt,** with the same costs and payouts as falling to the quarry: the
fallen are injured, the drops are kept, and the bestiary records what the brood showed of the lock.

## The camp

**The only place out in the field to change the build.** It is not a new kind of stop: it is the
overworld's existing **Rest** stop and its panel (`ui/panels/rest_choice.lua`, `Player.camp`),
extended. At a camp the company can:

- **Regroup:** the camp's partial heal (`Player.camp`), as the Rest stop gives it now. Enough to keep
  going, not a full reset. The panel's other rows (the paid full heal, Sharpen, Bind) stay as they are
  unless the build says otherwise.
- **Re-equip,** moving pieces between the four bodies' grids and the bag. A key found on the way, or a
  lock seen in a brood fight, can be answered without walking home.
- **Use potions** and other out-of-combat consumables.

**A hunting ground has one or two camps, and each is used once.** When to camp is a decision: early,
to re-tool after the first brood fight shows the lock, or saved for just before the quarry.

This is Monster Hunter's base camp: preparation, in the field. It is what makes the walk part of the
puzzle rather than the distance to it.

**The overworld's HUD buttons are parked** (Items, Use, the Rift Mule's Send, and Back): the camp is
where equipping and drinking happen now, so the screen does not carry them everywhere.

## The way out

**The exit stands on the place the company walked in on,** as the rift's way back up did
(`placeExit`, `exitAtStart`). It replaces the parked Back button: leaving a hunt is a place on the map
you walk back to, not a button.

**Leaving early is a lost hunt without the last fight.** It keeps what a loss keeps, the finds and
what the fights showed, and it pays nothing a win pays: no posting reward, no quarry drops, no level.
Bodies already fallen on the way stay injured; nobody else is. It has to keep the finds, or wiping on
purpose would beat walking out.

## Quarries that flee

**The quarry is one fight at the end of the map.** Some quarries, as part of who they are, **flee**:
at an authored health threshold they break off to another place on the map, and the company has to
follow and finish it. **A fled quarry keeps the damage it took,** so the second fight starts where the
first left off. Fleeing is a trait authored onto a quarry, not a rule of every hunt.

## Failure is progress

A lost hunt pays two things:

- **Knowledge.** The attempt reveals more of the quarry, recorded in the bestiary.
- **What was found.** The brood fight's drops and gold stay with the company. On a hunt, a wipe no
  longer empties the bag.

And it costs two:

- **The fallen are injured,** as in every fight today. A retry may have to field a different body,
  which also pushes the build to change.
- **The posting's reward, the quarry's drops and the level** are reserved for the win. A win has to
  stay the thing you are working towards.

Selling keeps its 50% cut (`Vendor.sellValue`): re-tooling is meant to cost something, and the brood
fight's gold is what pays for it.

## Where keys come from

**Pieces come from drops, as now. There is no crafting.** What changes is how drop lists are
authored: **a quarry's drop list is designed to hold keys to the locks that come after it.** Beating
one quarry is how the company equips for the next, which is the Monster Hunter loop without a forge
recipe in between.

The shelves stay as they are: abilities, consumables and a House's opening weapon carry a price;
gear is found.

**A win always drops at least one key piece** from the quarry's list; the rest of the list rolls as
usual. Solving a lock always moves the company towards the next one, so the puzzle never turns into
a grind for the piece that answers it.

**A solved quarry can be hunted again,** for its drop list and gold only. It never raises the company
level a second time. That is how a player farms a second key or a piece the guarantee did not pick.

This makes the order of quarries a design object in its own right. For any lock at a given tier, its
keys should drop from quarries (or broods) the player can bring down before reaching it.

## What changes

**Goes (parked, not deleted):**

- The node map and its screen (`models/quest_map.lua`, `states/quest_map.lua`).
- The rest, treasure, merchant and "?" nodes.
- The wipe emptying the bag, on a hunt.
- The overworld's HUD buttons: Items, Use, Send (the mule) and Back.

**Comes back from parking:**

- The overworld, at the old floor size, with the quarry where the stair guardian stood.
- The exit on the place the company walked in on.

**Stays:**

- The quest board, the postings, the Houses and the story spine.
- The fight itself, the grids, the Armory's equipping, the shelves.
- Injuries on every fallen body.
- Selling at 50%.
- Company level = 1 + quests won, raised only by a win.

**Becomes content:**

- **Quarries authored around locks,** one or two each, with keys in at least two Houses.
- **A brood for each quarry** that shares its lock, filling its ground's fights. Some stand on the
  only way through, as the overworld places fights now (`blockRoutes`); the rest are optional.
- **The camp:** the Rest stop extended with re-equipping and potions, one or two a ground, once each.
- **Fleeing,** as a trait some quarries carry.
- **Drop lists authored as a key chain:** what each quarry drops answers locks further on.
- **Bestiary entries in layers:** the named locks, then the details an attempt reveals.

**Becomes core rather than polish:**

- **The quarry's readout,** on the posting and in the bestiary. If it is thin, the puzzle is a guess.
- **The Armory,** where the key is fitted.

## Risks

- **One build opens every lock.** The locks must pull builds in different directions.
- **A lock with one key** becomes a checklist item, not a puzzle.
- **The wrong key.** The guaranteed key is one piece from the list; if the player needed a different
  one, re-hunting is the remedy. Each lock should be answerable by more than one quarry's drops, so a
  single unlucky pick does not stall the chain.
- **Transit.** At the old floor size the walk is long. Every place on it should be a brood fight, a
  find, a camp or a choice of route, or the hunt is a corridor to the fight that matters.
- **The brood fight as a farm.** If its drops are worth too much, losing to the quarry on purpose
  becomes a way to farm. Its drops should be worth less than the quarry's.
- **Injuries stack on a wall.** A player stuck on one quarry fields more injured bodies each try, and a
  floor's worth of brood fights injures more than one brood fight did. The bench has to be deep enough
  to rotate, or the wall gets steeper with every attempt.

## The smallest slice that tests the feel

1. One tier, three quarries, each built around a different lock, each with a brood that shares it.
2. The three quarries' drop lists hold keys to each other's locks, so the order you take them in
   matters.
3. A hunt is an overworld floor: brood fights, at least one camp, the quarry at the far end. One of
   the three quarries flees.
4. A loss records what the fights showed in the quarry's bestiary entry and keeps what the hunt
   found. A win always drops one key piece.

## Decisions (2026-12-19)

| Question | Answer |
|---|---|
| What does a loss pay? | Knowledge, and what was found. No part breaks, no share of the posting's gold. |
| What is known before the first attempt? | The locks are named; the details are revealed over attempts. |
| How is re-tooling made cheap? | It is not. Selling keeps its 50% cut. |
| Which pieces are buyable? | As now. Hunting and gear progression go hand in hand, as in Monster Hunter. |
| Crafting? | No. Pieces come from drops; drop lists are authored as a key chain. |
| Injuries on a lost hunt? | Yes, as now: every fallen body is injured. |
| Lead-ins? | ~~One brood fight before the quarry.~~ Superseded 2026-12-20: the overworld's fights. |
| When does the level go up? | On a win only. |
| Is a key drop guaranteed? | Yes: a win always drops at least one key piece; the rest rolls. |
| Falling to the brood? | A lost hunt, the same as falling to the quarry. |
| What does an attempt reveal? | What the fight showed: phases reached, weaknesses hit, abilities seen. |
| Re-hunting a solved quarry? | Allowed, for drops and gold only; it never levels the company again. |
| Does the quarry flee and get chased? | One fight at the end of the map; some quarries can flee. (2026-12-20) |
| Do signs on the ground reveal the quarry? | No. Knowledge comes from fights. (2026-12-20) |
| Can the company re-equip in the field? | Yes, at a new camp encounter: regroup, re-equip, use potions. The overworld's HUD buttons are parked. (2026-12-20) |
| How big is a hunt map? | The old floor size. (2026-12-20) |
| What does "regroup" cover? | The partial heal, and the camp IS the existing Rest stop and `Player.camp`, extended. (2026-12-20) |
| How many camps? | One or two a ground, each used once. (2026-12-20) |
| How does a quarry flee? | At an authored health threshold, to another place on the map, keeping its damage. (2026-12-20) |
| Do brood fights block the way? | Some do, as the overworld places them now; the rest are optional. (2026-12-20) |
| How does the company leave early? | An exit on the place it walked in on. Leaving keeps what a loss keeps and pays nothing a win pays. (2026-12-20) |

## As built (2026-12-21)

- **The ground** is `Descent.floorQuest` at the posting's tier, adjusted by `Hunt.floor`: one end (the
  quarry, sized by `QuestRun.boss`), no circle gate (`game:stairGate` answers nil), no hole down, no
  hoist or mule, and the enemy at the company's level (`spawnFloor = false`). The node map stays for the
  prologue's flight leg; `Hunt.ON = false` puts postings back on it.
- **Locks** are an authored `locks` list on the quarry's blueprint, or else read off it: a high resist,
  lopsided armor, a big footprint, a phase trait, a status immunity, a wave stair, the flee trait. None
  of the 15 quarries has an authored list yet; the read-off phrases are placeholders for the author's.
- **Knowledge** is `player.huntLog[quarry]`: attempts, wins, abilities seen (`unit.castSeen`, stamped in
  `Combat.useItem`), weaknesses hit (`unit.weakSeen`: a tag the body's resist is negative against, or
  one a status makes it vulnerable to, stamped in `Combat.dealDamage`), the lowest health it was brought
  to, whether it changed shape, whether it fled. The quest board's dossier prints the locks and the log.
- **The key** is one of the quarry's own `drops`, picked off the run's seed when none fell.
- **Levelling** is skipped for a quarry with a win already in the log (`QuestRun.complete`'s `noLevel`).
- **Camps** are the Rest stop's panel with Re-equip and Potions rows that spend nothing; the rest rows
  spend the camp. The pool deals no extra rest (`Hunt.poolFor`), so the guarantee's one or two is the count.
- **Fleeing**: `flees = { below = 0.5 }` on the Sated (the tier-1 quarry) is the one authored user. The
  fight ends as a win with the escort routed; the quarry moves to the place farthest from where it was
  met, revealed, carrying its health share; it flees once per hunt.
- **A lost hunt**, or one walked out of, leaves a line under the city's title (`player.pendingNotice`)
  rather than the advancement card: nothing levelled and nothing was paid. Injuries are dealt as on any fight.
- **The quarry's marker** reads "The quarry. Bring it down and the hunt is won." (`Encounter.GLOSS.quarry`),
  and a fled quarry runs to the place farthest from both where it was met and the way in.

