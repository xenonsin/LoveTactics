# The free-roam rift

*2026-12-29. Replaces the door-picked floors of [rift.md](rift.md) as the way the rift is played. The doors
are parked, not deleted: `FieldRun.ON = false` brings them back whole.*

## What the author asked for

- "The overworld will now be not grid based but a generated map with random fights and placed
  encounters." The map replaces the doors.
- The leader moves with WASD, a controller's stick, or the mouse or a finger: a quick click or tap walks
  the leader to that spot (a ring marks it), and a press held (0.2 s) or dragged brings up a virtual stick.
- "Your party should be visible following you around like Octopath Traveler."
- "Elites and bosses are roamers. The fodder are random and hidden."
- Map generation depends on the floor's biome. "There are 15 floors."
- "Upon defeating the boss, you can freely start on any unlocked floor from the town."
- "Nothing resets. It's no longer roguelike."
- Replaying a floor is a fresh regeneration. The circle order is fixed.
- The town keeps its 3×3 board of house cards. The houses' shelves are parked and every loot is found in
  the rift. One merchant sells draughts, basic consumables and weapons, plus three rolled items for the
  company's level. The former vendors offer services.
- Changing class and individual levels are unparked. Forging, curses and blessings are live.
- "Prologue also becomes a fixed map that you can roam around."

## The pieces

| File | What it is |
|---|---|
| `models/field.lua` | The generator. Fifteen floors, eight grounds, two recipes per ground. |
| `models/field_walk.lua` | The walk: movement, the trailing company, the hidden roll, the roamers. |
| `models/field_run.lua` | The glue that seats a field on Delve's run container. |
| `ui/field_view.lua` | The screen half: the camera, the tiles, the input, the minimap and the lantern. |
| `ui/panels/floor_pick.lua` | The Gate's "where to start" grid of fifteen floors. |
| `states/delve.lua` | Draws and walks the field when the run carries one (`fieldOn`). |
| `tools/field_preview.lua` | `. field-preview [seed=N] [floors=1,2,5,6]` renders floors to a PNG sheet. |

## The screen

The band between the top bar and the tray is split in two (`FieldView.VIEW`, `FieldView.SIDE`). The
field is drawn in the view on the left, and the camera centres the leader there. The side column on the
right is an opaque panel holding the corner map and, under it, the lantern. Until 2026-12-30 the corner
map floated over the field's top-right. Because the camera centres the leader, whatever stood 12-20
tiles right of it and 3-9 up was drawn underneath, which on a generated floor was often the boss. No
generated floor can be laid out around that, so the screen gives the corner map its own column instead.
The run's terms bar stops at the column's edge. `tests/field_view_spec.lua` holds the split.

## A floor

A floor is one of the old rift's fifteen. It reads at its own tier (`Delve.view` with `run.fieldFloor`):
a circle's first floor fields its lieutenant as the boss, its second the general, and the fifteenth the
Crown. The ground is the sin's biome, read through `Descent.sinAt` so the ground and the boss never
disagree. The two floors of a circle take the ground's two recipes.

The generator lays out a graph of zones first: a main line from the stair to the lair, side branches
ending in rewards, and a few loops. Each ground then has its own terrain pass:

| Ground | Pass |
|---|---|
| Forest | Poisson clumps and noise fill; recipe 2 adds a river with fords and bridges. |
| Cave | Cellular automaton near the graph; recipe 2 adds pillars, a stream and twist. |
| Swamp | Water and islands, boardwalks, reeds. |
| Desert | Sparse rocks, ridges, ruin pillars round the zones. |
| Volcanic | Lava on a ridged-noise band, boulders. |
| Tundra | Ice lakes (fast and slippery), pines, drifts. |
| Spire | Rectangular halls joined by L corridors; recipe 2 adds columns. |
| Underworld | Halls ringed by water. |

What a floor holds:

- The stair up, where the company arrives. Climbing out is only at a stair.
- One camp, alone, in the zone before the lair.
- A reward at every dead-end branch: a chest, a "?", a shrine. Some floors have a merchant.
- Elites patrolling main zones, and the boss in the lair.
- The run's stranger (`Delve.dealCompanion`) waits at the first "?" on the floors of its circle.
- About twelve **resource pickups** lying on open ground (`Field.scatter`), taken by walking over them:
  a purse, a stack of the floor's forging stock (Iron Scrap to floor 5, Steel to 10, then Mythril), or a
  healing or mana draught (`FieldRun.pickupRoll`). They are drawn as a small pale glint. They come off a
  generator of their own, after the floor is final, so re-counting them never moves a tile or a spot.
  Added 2026-12-29 because the walk between the dead ends was empty: the rewards keep the branches, the
  pickups fill the line between them.

A roll that fails its checks (every spot reachable, the walk to the lair inside its band) re-rolls on a
new seed, up to twelve times. `tests/field_spec.lua` holds all fifteen floors over several seeds.

## The walk

- **The hidden roll.** A meter counts ground walked outside the safe zones (the stair, the camp, the
  merchant, the lair). It fires a fodder fight every `stepsPerFight` tiles on average, never sooner than
  45% of it. The lantern in the corner reads "Quiet", "Restless" or "Something near", and that is the
  roll's only tell.
- **What a hidden fight pays** (2026-12-29, the author: "fights are paying too much"). The guaranteed
  haul (`Delve.HAUL`, two to four pieces) was priced for a door floor of three rooms; a field deals a
  hidden fight every forty-odd steps, so it is off for them (`node.fodder`) and they take the ordinary
  chance roll. Elites and the boss keep the haul. **But every fight pays at least one piece that is not a
  resource** (2026-12-31, the author: "fights should drop at least one item that isn't resources"): when
  the chance roll deals nothing, or only a draught or stock, `Spoils.rollLoot` draws one more with
  consumables and materials passed over -- the bodies' lists first, then the party's class shelves, never a
  body's standout (which stays a chase). `tests/spoils_spec.lua`.
- **The cut to a fight** (2026-12-29, the author: "a transition vfx similar to pokemon but a bit faster").
  `ui/battle_transition.lua`: two quick pulses toward black (never white: "don't flash white"), then
  black closes over the field, and the battle opens on the black. 0.55 s end to end, because a field
  deals a fight every forty-odd steps. A hidden fight closes in alternating bands; an elite or the boss
  pulses blood-dark and closes in a clock sweep. The walk
  freezes and input waits while it plays.
- **The roll is a roll.** Each hidden fight's id carries a counter, and the hash it seeded from is
  affine, so the first build walked a fixed stride through the pool: one or two fights a floor, all of
  them the same. Seeds built from a counter now go through `Seed.scramble`, which squares. Discarding
  draws does not fix it, because a Lehmer step is affine too. `tests/field_pickup_spec.lua`.
- **Roamers.** An elite or the boss patrols its zone. It gives chase when it sees the company, unless the
  company stands on safe ground (the boss's own lair is not safe from the boss). A chaser is slower than
  the leader, so a chase can be outrun, and it turns back past its leash.
- **After a fight** there is a grace of 1.6 seconds with no contact and no roll, and every chaser goes
  home.
- **Ice** keeps the company's momentum, so the input only nudges it.

## A run

- The Gate opens `FieldRun.begin` on floor one, or offers the picker once a boss has fallen
  (`player.fieldBeaten`). Every walk of a floor is a new visit (`player.fieldVisits`), and the visit is
  part of the floor's seed, so a replay is fresh ground.
- The map is never saved. `descentRun.delve` is saved wholesale, so the field regenerates from its seed
  and is cached in `models/field_run.lua`. The run keeps only the walk's small state (`run.field.walk`).
- Beating the boss records the floor as beaten and puts a stair in the lair: descend to a freshly
  generated floor, or climb out.
- **A wipe keeps everything** (`FieldRun.wipe`). The fallen are injured, the relics end, the bag comes
  home and the trip counts. No haul is lost and no hire dies.

## The town

- `Offer.FIELD_TOWN` shuts every house's shelf and drops the trip schedule. Each house is named for its
  keeper's job, and each room opens the first time the company finds what it works on (2026-12-31,
  `models/keeper.lua`). A card stays a locked plate until one of its rooms is open. The house ids
  underneath are unchanged.

  | Card (house) | Room | Opens on |
  |---|---|---|
  | Blacksmith (Bastion) | Forge | forging stock found underground, or a piece worn through |
  | Priest (Cathedral) | Mend · Lift · Bless | an injury · a cursed piece · a blessed find |
  | Merchant (Undercroft) | Market | the first counted trip home |
  | Appraiser (Crucible) | Read a find | a sealed find |
  | Innkeeper (Hunter's Lodge) | Supper · Hire | floor 1's boss · a Stray Delver saved, or floor 1's boss |
  | Scholar (Arcanum) | Bestiary · Study | an elite put down · an ability found underground |
  | Arena Master (Colosseum) | Duel | floor 1's boss |

  A find counts only on a live run (`player.descentRun`), so Act 0's chests open nothing. Each fact is a
  one-way flag in `player.flags` (`keeper_<fact>`). No line announces a card when it opens: the plaza
  coaches nothing. `tests/keeper_spec.lua` holds it.
- `Market.FIELD_TOWN` stands the thirteen starter weapons on the market's standing rack beside the
  draughts, for every company. It bands the three rolled wares on the company's highest level instead of
  its depth, and no quest count shuts a ware.
- `Class.CHANGE_PARKED` is false. Names read "X, the Knight" (`Class.titleOf`). The Armory's sheet has a
  Class tab: the seven roots, any of which may be taken in town, and the disciplines of the body's own root,
  open once their ranks are met.
- The board's cards name their services, and the Rift's reads "Descend · floor N is open". The market's
  rolled rack is headed "Rolled for level N · new stock each trip".

## Blessings

`models/blessing.lua` and `data/blessings/` mirror curses. A blessing declares item fields (`bonus`,
`resist`, `maxBonus`) and is folded beside the piece at `Combat.applyUnitPassives`. A piece wears one
blessing, which a rite that lifts a hex does not take. About one find in twelve comes out blessed, rolled
off the save's seed (`Player.grantItem`). The Cathedral's Bless room sells one for 90 gold.

## Act 0

The prologue's flight leg is a hand-drawn map (`prologue.FIELD_ROWS`, `Field.authored`). The door
script's five non-combat rooms stand on it, and the bow chest is the nearest room to the start. The two
scripted fights are not on the map. Each is hidden in a room (`ambush` on a spot) and springs the first
time the company steps onto that room's open ground (`f.roomOf`, `Walk.update`'s `ambush` event). The
survivors' fight is in the wounded delver's room, and the way out's fight is in the Renewal chest's
room. Both rooms are on the one road to the Champion, so neither fight can be walked past. The room's own
encounter waits until after the fight. Every clearing on the map holds a room. The wood runs on a
diagonal, from the start in the bottom right to the Champion in the top left. The Champion is a visible roamer
(`roamingBoss`), patrolling its clearing and giving chase only inside it. There are no fodder rolls. Once
the Champion falls, the stair is the door screen's, with Descend shut. `tests/prologue_field_spec.lua`
holds it.

## Open

- The merchant's level is read as the roster's highest level. The author has not confirmed this reading.
- In the tray's chips, a long "X, the Knight" title is cut off with an ellipsis.
- Each house sheet is titled with its keeper's job ("Blacksmith"; `Keeper.JOB`), and its tabs are the
  services. The rooms under the tabs are still the existing panels, each inside its own
  box, rather than the canvas's single right-hand column.
