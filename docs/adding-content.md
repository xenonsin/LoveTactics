# Adding content

All game content is data-driven: drop a Lua file into the matching `data/` folder and
`models/registry.lua` picks it up by filename (no registration). Blueprints are read-only —
models copy them into runtime state.

Adding a **weapon** has its own contract — each weapon belongs to a family (axes cleave, daggers
bleed) and inherits its mechanics. See [weapons.md](weapons.md).

Adding **any item** has one too, because every item must answer which shelf it goes on: each class
owns a vocabulary, and an item's `class` should be the shelf whose vocabulary it speaks. See
[classes.md](classes.md).

A **meal** is the one piece of content that is not an item and has no shelf: the Cafe's supper, bought
before a quest and worn by the whole company for it. See [meals.md](meals.md).

## The progression loop

Seven class vendors (`data/vendors/`) each own a hub building, a shelf of items, and a line of
quests. The loop: **pick a quest by its sponsor → complete it → earn gold and prestige, and add one
to the count of that sponsor's quests you have finished → spend at the shelf that finished quest just
unlocked.** A vendor's "standing" is nothing more than that count of completed quests
(`Quest.sponsorProgress`); there is no reputation score.

An item's `class` (`fighter`, `priest`, `hunter`, `knight`, `mage`, `rogue`, `alchemist`) decides
*where you buy* it, and its `unlockLevel` is the level **in that class** a body must hold to equip it
(`Character.canEquip`; consumables and rung 0 are exempt — see docs/classes.md).

Each vendor also names a deadly `sin`, and its quest line ends facing that sin's general. Seven
generals dead opens the Gate Below. Read [story.md](story.md) before adding a quest to the end of a
vendor's line, or a boss of any kind.

Health and mana carry across the battles **within** a quest, so a run is a war of attrition.
Returning to the hub calls `Player.restore`, which refills the whole roster — attrition lasts a
quest, not a campaign. That is why `models/save.lua` stores no current resource values.

## Character growth

Characters have no individual XP. Every roster member's **level tracks the player's global
prestige** (`Player.syncLevels`, run on each prestige gain and on load), so swapping party members
carries no grind penalty. What makes two same-level characters differ is *how you played them*:
each character tallies which class's items it casts (`Combat.useItem` → `Character.recordUse`), and
on every level-up it gains the stats of its **most-used class** (`models/growth.lua`). A knight you
keep casting Fireball with grows into a battlemage.

- **Growth tables** live in `data/growth/<class>.lua` — one flat table of per-level stat gains per
  `Item.CLASSES` entry (`health`/`mana`/`stamina` gains raise the pool's `max`). Gains are
  deterministic (no RNG) and `movement` is deliberately never grown.
- A character blueprint may set an innate **`class`** (`data/characters/character_rowan.lua` → `"knight"`),
  used as the growth class before it has cast anything and as the tie-break; a class-less blueprint
  falls back to `Growth.NEUTRAL_CLASS`.
- Growth is baked onto `char.stats` and the running total kept in `char.growth`; the save stores
  `level`/`classUse`/`growth` and re-bakes on load (`Save.VERSION` 3). The post-quest **Company
  Advancement** overlay (`ui/panels/advancement.lua`) shows each member's level-up.

## Per-level curves

An item's tuned magnitudes — an ability's `damage`/`healing`/`restore`, armor's `bonus` and `resist`,
a wait-swap's payoff — are authored as a list over the forge levels 0–10, and `Item.resolveLevel`
reads this level's entry out of it. Eleven entries, one per level.

Don't type the eleven. Almost every curve in the game is a straight line from its base to its top, so
say where the line starts and ends and let `models/curve.lua` type the rest:

```lua
local Curve = require("models.curve")   -- at file scope; curve.lua requires nothing, so this is safe

damage  = Curve.ramp(6, 16),            -- 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16
defense = Curve.ramp(12),               -- no top given: doubles by level 10, so 12..24
slash   = 3,                            -- flat: not everything an item grants is a growth axis
```

### The span rule: ten levels, ten gains

**A curve must climb at least a point per forge level**, so its top sits at least 10 above its base.
`Curve.ramp` asserts it. A curve that climbs less far than it has levels *must* hold somewhere:
`ramp(6, 14)` has eight points to spread over ten levels and prints `8, 8` and `12, 12` on the forge
ladder — and `Vendor.upgradeCost` bills by target level, not by gain, so the player pays 60 gold for
the rung that changed nothing.

So a magnitude is one of two things:

- **a growth axis** — a `Curve.ramp` spanning 10 or more: an ability's `damage`/`healing`, armor's
  `defense`/`magicDefense`, a resource bonus, a wait-swap's payoff (`defense`, `power`, `mana`,
  `stamina`, `amount`, `duration`), a censer's `incense.amount`, an aura's payload.
- **identity** — a plain number, the same at every level: every `resist` (a second mitigation curve
  beside a defense that already scales), and the stats counted in whole steps — `movement`, `speed`,
  `range`, `radius`, `earshot`, `covers`, `hits`, percentages.

`Item.growth` splits exactly those two into its `stats` (charted as ladder columns) and `flat` lists,
and an item with no moving magnitude at all is not forgeable (`Item.isUpgradable`) — a bench never
offers a level that buys nothing. An item that earns its level *inside* its effect off `fx.level`
(the warding wands add ticks that way) says `scalesWithLevel = true`, since there is no row to find.

**A shape the generator can't reproduce keeps its literal list**, with a ruler comment over it:

```lua
--      level:  0  1  2  3  4  5  6  7  8  9  10
hits = { 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 4 },
```

That is the supported fallback, not a leftover, and it is how the handful of whole-step exceptions are
spelled — a ward's blows swallowed, a boot's tiles of movement. Each is the only growth its item has,
so it keeps its steps (and its flat rungs) rather than being flattened away; they are named in
`tests/curve_spec.lua`'s `STEP_CURVES`, which otherwise sweeps every magnitude in the game and fails
on any that holds. There is deliberately **no override argument**: a generator call carrying a map of
exceptions is harder to read than the eleven integers it replaces.

`& "E:\LOVE\lovec.exe" . curve-widen` reports what each row would become under the rule, and
`. curve-widen dead` lists any item that still charges for a level that moves no number.
`. curve-migrate snapshot PATH` dumps every item's every magnitude at every level, so a before/after
diff shows exactly what a retune moved.

## Add a quest

Create `data/quests/<id>.lua`:

```lua
return {
    name = "Bandit Ambush",
    description = "Raiders have blocked the north road.",
    difficulty = "Easy",
    sponsor = "bastion",   -- a data/vendors/<id>.lua; completing this counts toward their standing
    rewardGold = 50,
    rewardPrestige = 1,
    requiredPrestige = 1,  -- appears once the player's prestige reaches this
    -- optional gates:
    requiredSponsorQuests = { vendor = "cathedral", count = 3 }, -- hidden until 3 of that vendor's quests are done
    requiredQuests = { "quest_colosseum_slot_10", ... },        -- ALL must be done; see below.
    -- ONE entry is how a vendor line chains: every sin quest names the slot before it, so the line
    -- runs in authored order and prestige only gates the line's entry. A one-key gate hides the
    -- quest until it is met; a multi-key gate shows it locked (the Gate Below).
    -- repeatable = true, -- DO NOT USE. Honoured by the engine, set by nothing, and the design rule
    --                    -- is that this game has no grind: every quest is authored and runs once.
    -- optional rewards:
    rewardItems = { "mail_of_the_unappeased" },  -- granted into the stash on completion
    gateHint = "beneath the sand",               -- a fragment shown on a quest that requires this one
    map = {
        -- WHERE IT CAN BE RUN, as a list. The quest is on the board while ANY of these grounds is
        -- open (data/biome_windows.lua), and the one the player travels to is the one it is fought
        -- on. Name every ground the fiction genuinely allows -- two is the norm -- because a house
        -- has only ever one live quest, so a quest pinned to a single ground is off the board for
        -- most of the campaign. The older `biome = "forest"` still reads, as a one-element list.
        biomes = { "forest", "tundra" },
    },
}
```

**Give a quest with a curated arena exactly one ground.** Arenas in `data/arenas/` are tagged by
biome, so a quest listing two will fall through to a procedural board in whichever of them has no
curated map — which quietly costs a set-piece fight its set piece.

After adding or re-siting a quest, run `& "E:\LOVE\lovec.exe" . biome-report`. It walks all forty days
under both play policies and names any day on which an open ground held nothing, plus the quests that
were stranded — which is the list of what to widen. `tests/biome_window_spec.lua` fails on a blocked
day.

It shows up automatically once the player meets every gate and has not already finished it
(`Quest.available` in `models/quest.lua`). `Quest.complete` pays it out from the objective-win branch in
`states/game.lua` and saves.

**It does not get a row of its own.** The Quest Board lists the grounds the company can travel to today;
a quest appears in the dossier of every open ground it names, and travelling there puts **all** of that
ground's work on the map at once, each at the end of its own spur (`Quest.trip`, and
[docs/overworld.md](overworld.md) for what that does to the board). So a new quest needs nothing from
the panel — name its grounds and it is there. Two consequences worth authoring around:

- **Its `intro` plays before the company sets out**, chained after the intros of anything else posted on
  the same ground. Its `opening` still plays over the board with the fight standing on it, and its
  `outro` over the frozen final frame — after which the company is back on the map, not at the city,
  unless that was the last thing standing.
- **A `followUp` or `epilogue` ends the day early**, since both hand off to another state and there is
  no map to come back to. Fine for a quest that is alone on its ground (the debut, the finale); a real
  cost for one that is not.

Prestige and the sponsor-quest count are **hard** gates — fail one and the quest is not on the board at
all. `requiredQuests` is a **soft** lock, opted into with `showLocked`: the quest appears in every
ground's dossier as a warning that cannot be started, carrying the `gateHint` of each prerequisite
already finished. Only the finale sets it, and only once every general is down — a locked entry rides
along with *every* ground, so one shown early is an unpressable row under every heading for most of the
campaign. Seeing what you have not yet earned is still the point of a ladder; seeing it forty mornings
running is wallpaper.

## Add a conversation

Story scenes are visual-novel overlays (large portraits + a bottom text box) that can play over any
screen — the hub, the overworld, or **a battle mid-turn** — freezing it until they end. Create
`data/conversations/<id>.lua`:

```lua
return {
  title = "Debut on the Sand",                 -- optional; shown top-left
  cast  = { "character_rowan", "character_priest", "colosseum" }, -- speaker ids, drawn left->right; non-speakers grey out
  script = {
    { "colosseum", "You want blood on the sand? Prove it." },  -- a node is { speaker, line }
    { "character_rowan",    "We only want the quest." },
    { "colosseum", "Everything has a price. Which is it?",
      choices = {
        { "\"Coin.\"",  goto = "coin"  },       -- a choice jumps to a node's `id`
        { "\"Honor.\"", goto = "honor" },
      } },
    { "colosseum", "Honest.",   id = "coin",  goto = "end" },  -- `goto = "end"` finishes early
    { "colosseum", "Reckless.", id = "honor" },                -- the last line finishes too
  },
}
```

- A node is `{ "<speaker id>", "<text>" }`, played top-to-bottom. `goto` jumps to the node with that
  `id`; `goto = "end"` (or falling off the end) finishes; a node with neither just advances.
- `cast` is who stands on screen for the whole scene; each line's speaker becomes active (full colour
  + a name plate), the rest grey out. A speaker id must be a `data/characters` or `data/vendors` id —
  that is where the name and large `portrait` come from (a missing portrait falls back to a lettered
  box). For an off-roster voice, override inline: `{ "narrator", "...", name = "???" }`.
- Player controls are automatic across mouse + keyboard + gamepad (advance: Enter / Space / click;
  choose: up/down; skip: Esc / B).

**Editing the scene you are looking at.** In a development build (`Debug.enabled`) every conversation
carries its own file in the footer of the text box: click it, or press **F2**, and the blueprint opens
at the line being spoken — no hunting through `data/conversations/`'s folders for the id. It also
prints `<path>:<line>` to the console, so a `lovec` run tells you where to look even if nothing opens.
Which editor gets it, in order:

1. `$LOVETACTICS_EDITOR`, a command template — `{file}` and `{line}` are substituted, and a template
   naming neither gets the quoted path appended (`LOVETACTICS_EDITOR=subl {file}:{line}`). This is
   the only one that runs a command, so on Windows it is also the only one that can flash a console.
2. `vscode://file/<path>:<line>`, handed to the OS — VS Code registers that scheme when it installs,
   and it is the one URL form carrying a line number, so the caret lands on the line.
3. Otherwise `file://<path>`, which opens whatever `.lua` is associated with, at the top.

Remember that `extract-strings` **rewrites the file from the data**, so edit the lines, not the `tag`s.

### Gating a scene on progress

Write the scene for the whole story, then let it pare itself down to fit the save it plays in. A cast
entry may carry a `when` condition, and a **block** of the script may too — `Conversation.resolve`
drops what does not apply before the widget ever sees it, so a priest who has not been recruited is
neither on stage nor in the script:

```lua
cast = { "character_rowan", "character_mage", { id = "character_priest", when = { has = "character_priest" } }, "colosseum" },
script = {
  { "colosseum", "Fresh blood for the sand." },
  -- One block, one condition: these lines stand or fall together.
  { when = { has = "character_priest" }, script = {
    { "character_priest", "The Light is watching, even here.", id = "ready" },
    { "character_mage",   "Watching, and unimpressed. Open the gate." },
  } },
}
```

**Gate the exchange, not the line.** The mage above is *answering* the priest, so gating only the
priest's line would leave the mage retorting to a remark nobody made. That is what blocks are for —
they group the lines that only make sense together. `tests/conversation_spec.lua` enforces the half of
this it can prove: a conditional cast member may only speak inside a block that requires them.

This is not just for scenes that happen to have a companion in them — **every** scene is written for
the full roster and pared down. A recruited companion who stands silent through a scene about their own
sin is the party reading as luggage; see *"Every scene makes room for the party you actually have"* in
[docs/story.md](story.md) for who should speak, what for, and the few scenes that are exempt.

Conditions are **data, not functions** (unlike an encounter's `condition(ctx)`) for two reasons: the
extractor rewrites these files and would erase a closure, and data can be inspected — which is how the
spec proves the rule above. The grammar:

| `when`                            | holds when                                    |
| --------------------------------- | --------------------------------------------- |
| `{ has = "character_priest" }`              | the character is on the roster (recruited)     |
| `{ notHas = "character_priest" }`           | …and its negation                              |
| `{ done = "quest_undercroft_slot_01" }`        | the quest is completed                         |
| `{ notDone = "quest_undercroft_slot_01" }`     | …and its negation                              |
| `{ prestige = 3 }`                | player prestige is **at least** 3              |
| `{ all = { c1, c2 } }`            | every sub-condition holds                      |
| `{ any = { c1, c2 } }`            | at least one holds                             |

Several keys in one table AND together (`{ has = "character_priest", prestige = 2 }`). Blocks nest, and an inner
condition can only narrow its parent, never escape it. An unknown key raises rather than quietly
passing, so a typo'd `{ hass = ... }` fails loudly instead of reading as "always show".

A `goto` aimed at a line that got dropped is **re-pointed to the next surviving line** (or `"end"` if
there is none), so gating a block can never strand a branch — jumping into the priest block above
simply rejoins the scene where it would have anyway.

Two rules the spec holds you to: every authored line must be reachable in a fully-unlocked save (a
condition nothing can satisfy is dead content — usually a typo'd id), and gated speakers must be
guarded as described above.

**Play it** from anywhere with `require("models.conversation").play("<id>", onDone)` (the current
screen freezes and resumes in place when it ends), or hang it off a quest by adding `intro = "<id>"`
(plays over the hub before the quest starts) or `outro = "<id>"` (plays on victory) to the quest
blueprint — both are threaded through `Quest.available` for you.

**Then run the extractor** — required before committing:

```powershell
& "E:\LOVE\lovec.exe" . extract-strings
```

It stamps a stable localization id (`tag`) into every line and syncs the string grid
`data/lang/strings.lua` (new lines get an `en` cell; translation columns start blank). Do **not**
hand-edit the `tag`s or the `en` column. Note that stamping **rewrites the conversation file from the
data**, so a comment written inside one does not survive the next extraction — put the explanation in
a commit message or here instead. `tests/conversation_spec.lua` fails if a line has no tag or
the `en` cell is stale, so it doubles as the "did you forget to extract" guard. See
[localization.md](localization.md) for the translation model. (During development, the main menu has a
debug **Extract Strings** button that runs the same step.)

## Add a vendor

Create `data/vendors/<id>.lua`:

```lua
return {
    name = "The Colosseum",
    class = "fighter",     -- must be a key of Item.CLASSES
    description = "...",
    sin = "wrath",         -- the deadly sin its line ends facing
}
```

A vendor declares no thresholds of its own: standing is the count of its quests you have finished, and
each item names how many of that count unlock it (`unlockLevel`, below).

Then point a building at it with `panel = "shop", vendor = "<id>"`.

**And give it a mark and a colour.** Every house owns a small vector sigil *and* a hue in
`ui/vendor_icons.lua`, both keyed by the same id — a steel-blue shield for the Bastion, a verdigris
keyhole for the Undercroft, a barred gate on sand for the Colosseum. They are drawn wherever the house
has to be named in a space too small for its name: on the shop's portrait plate, on the day's
checklist, and — the reason they exist — **on the house's posted work out on the ground**. A day buys a
whole ground and every quest posted there stands on the map at once
([progression.md](progression.md)), so three houses' writs can be on one board: the hue narrows it to a
house from across the map and the mark settles which, and finishing it opens that house's shelf.

Two marker colours are reserved and no house may take them — the **gold** of the board's own end (the
boss) and the **red** of a fight. `tests/vendor_icon_spec.lua` fails the build for a house missing a
mark or a colour, for one that lands on either reserved colour, and for two houses drawn close enough
to read as one. Without those a new house silently falls back to a generic gold scroll and its work
becomes indistinguishable from everyone else's.

There is an eighth vendor with no class and no shelf — the **Cafe**, which declares `sells = false`
and sells meals rather than goods ([meals.md](meals.md)). It keeps a blueprint here only because it
keeps a shopkeeper: a portrait, a name, and a first-visit greeting.

**Stock is derived, not authored.** A vendor sells every item whose `class` matches its own and
which has a `price`. To put an item on a shelf, give it both:

```lua
tags  = { "sword", "slash", "physical" },  -- combat: damage scaling + armor mitigation
class = "fighter",                         -- shop: which vendor stocks it
price = 60,
unlockLevel = 0,  -- how many of the vendor's quests unlock it (default 0 = opening shelf); higher waves show as locked
```

**`price` and `unlockLevel` are DERIVED — write what you like, then let the tool set them.** Where an
item sits is decided by what it is worth, and what it costs is decided by where it sits:
`grade -> slot -> price`. Author the item's *effect* and run `. grade-report` to see where it lands;
`. grade-report apply` writes both fields. Two numbers you type here are a starting guess, not a
decision — see [shelf.md](shelf.md) for the whole system, and for the handful of slots that are pinned
against the grade because a contract elsewhere depends on them.

Three consequences worth knowing before you author:

- **The effect is what ranks it.** The grade is blind to the item's own damage, because the slot
  grants that anyway ([balance.md](balance.md), rule 8). A late item with no rider grades like an
  early one with no rider, and sinks accordingly.
- **A discipline item never sits below slot 3**, however weak it grades — it would be a locked row in
  front of the stock a newcomer can actually buy.
- **If the item reads the board** — consumes a corpse, sets off a planted charge, repeats an ally's
  motion — the dry run cannot see it and the grader will set it aside rather than rank it. Place it by
  hand with a pin.

`class` is deliberately its own field rather than an entry in `tags`: `tags` drives combat
scaling and `resist` lookups, so a shop taxonomy living there would be one typo away from armor
mitigating "rogue" damage. An item with no `class` is universal and no vendor stocks it; an item
with a `price` but no `class` is unbuyable dead data, and `tests/progression_spec.lua` fails it.

## Add a building to the hub city

Create `data/buildings/<id>.lua`:

```lua
return {
    name = "Guild Hall",
    order = 5,             -- sort + keyboard/gamepad nav order
    x = 980, y = 340, w = 270, h = 140,  -- clickable hotspot in the 1280x720 logical space
    description = "...", -- what the room is FOR, in one short sentence -- see below
    panel = nil,           -- module name under ui/panels/, or nil for the placeholder
    state = nil,           -- module name under states/, for a door that opens a whole screen
    vendor = nil,          -- vendor id, for a door that keeps a shopkeeper
    counter = nil,         -- a desk scene: this door is a COUNTER, with rooms behind it (see below)
    offers = nil,          -- those rooms, each with its own gate
    unlockDepth = nil,     -- opens once the company has stood on floor N
    unlockPrestige = 1,    -- the campaign's own ladder, parked at 1 -- see below
}
```

**Most new content is a ROOM, not a card.** The plaza is full at nine -- the Rift in the middle, the
Armory, and the seven houses -- and the lattice has no tenth slot (`Building.GRID.city`; dropping one in
on top of another draws two plates over each other, which has shipped). So the normal way to add
something the player walks into is to hang it off a house's desk:

```lua
-- in data/buildings/<house>.lua
counter = "conversation_<vendor>_counter",
offers = {
    -- the house's own shop: never gated, quiet, and announcing only to a company training for it
    { answer = "shelf", panel = "shop", quiet = true, announce = { declared = true } },
    { answer = "mend",  panel = "ward", gate = { injury = true } },
    -- a room may keep its OWN vendor, so a folded counter is not merged into the house's shelf:
    { answer = "supper", panel = "cafe", vendor = "cafe", gate = { expeditions = 2 } },
},
```

...and author the matching option on that house's counter scene, gated on the room:

```lua
{ "<vendor>", "State your business.", id = "desk", choices = {
    { "Heal an injury", answer = "mend", when = { offer = "mend" } },
    { "Leave", answer = "leave" },
} },
```

**A DESK OPTION IS A LABEL, NOT A LINE.** The keeper's own lines carry the house's voice; the choices
under them are the menu, and a player reading `Whatever came up the stair today.` has to decode which
room it opens before they can pick it. So a room line names the room in plain words, imperative and
unpunctuated -- `Go to market`, `Visit rogue class trainer`, `Lift a curse` -- and the exit is always
`Leave`. This is [docs/ui-style.md](ui-style.md)'s flat interface register reaching the one menu that
used to be written in character.

The desk node's id must be `desk` and it must never carry a `when` of its own -- closing a room returns
to it (`Conversation.play`'s `opts.startAt`), and a desk resolved out of its own scene opens onto the
greeting forever. Every desk needs an ungated `leave` option. `tests/conversation_spec.lua` pins both.

A room's `gate` uses the same vocabulary as a door's unlocks, minus the `unlock` prefix:
`trips`, `expeditions`, `injury`, `unidentified`, `cursed`, `quest`, `declared`. Every key in a gate must
hold. **A door is drawn when ANY room behind it announces** (`models/offer.lua`), so the city grows one
room at a time and a house's plate arrives on the morning its first room does.

**A ROOM ALSO SAYS WHETHER IT HAS ANYTHING IN IT TODAY, and that is a different question from its
gate.** The gate decides whether the mending line is on the desk at all -- once somebody has been
carried up broken it is there for good -- and `Offer.news` decides whether it wants the player *this*
trip. A room with something waiting wears the red unseen dot on its desk line, and the house's plate
out on the plaza wears the OR over all of them (`Offer.anyNews`), so the city says which door and the
desk says which room. Both readers call the same function; a plate derived separately from the lines
behind it is how a dot ends up burning over a desk with nothing marked on it, which this project has
shipped twice.

A new room is marked by adding its panel to `NEWS` in `models/offer.lua`. Two rules decide what belongs
there:

* **A mark must be able to go out.** It is raised on the same question the screen behind it clears --
  an injury nobody has seen to, a hex nobody has lifted, a find nobody has read, stock nobody has looked
  at. "Something in the kit is damaged" is true after nearly every trip, which is why the Forge keeps
  no mark: a dot that never goes out teaches the player that no dot means anything.
* **A shut room is never marked.** A dot on a line the desk will not print is a dot with nothing behind
  it the player can clear.

**A house's own shelf is never gated.** It is what the house IS, and a shopfront the player walks
through to be offered no shop is the bug the class gate shipped: `classLevel = 1` decided the card and
the room together while the shelf was the only thing behind its door, and the fold left it deciding
only the room. What a class level buys now is the shelf's DEPTH -- `Quest.shelfRung`, where level 0 is
rung 0 and the bottom band -- and what keeps browsing off the plaza is `quiet = true`.

> **Teach `tools/extract_strings.lua` any new conversation field in the same change.** It regenerates
> every scene it stamps, so a field it cannot serialize disappears the next time anyone adds a line --
> silently, with the file still parsing. Per-choice `when` was erased off all seventeen desk options
> exactly this way.

Almost every building opens a **pop-up panel** over the city. A `state` instead of a `panel` is
for the rare door that is a whole mode rather than an overlay — the Draft Yard
(`data/buildings/draft_yard.lua`) opens `states/draft.lua`. The hub hands such a state
`{ returnTo = hub }`, and the state is expected to honour it so leaving comes back to the city
rather than to the title screen. Set one or the other, never both.

**Gate a new door on a deed, not on `unlockPrestige`.** Prestige is the finished-quest count plus one
(`Player.standing`) and the Quest Board is retired, so it is parked at 1 for the life of a save — a
building gated above that is a card that never opens. It is also a number the player is never shown
anywhere in the city, which is why a locked card that quoted it (`? (prestige 3)`) told them nothing
they could act on. The field stays for the campaign's sake and is honoured if the board comes back.

The gates the play actually feeds are the other four, ANDed, and each names a different deed
(`models/building.lua` holds the authoritative list):

| field | opens when | who uses it |
| --- | --- | --- |
| `trips = N` | the company has come home from N counted trips -- won a fight or wiped (`Player.tripsHome`) | **the city's clock** -- the counter at 1, the supper at 2, the forge at 3, the book at 4, the study at 5 |
| `injury` | somebody has been carried up broken, ever (one-way) | the Cathedral's mending |
| `unidentified` | the company is carrying something it cannot read | the Crucible's reading |
| `quest = "<id>"` | that quest is finished | the Colosseum's duel, on its own first posting |
| `expeditions = N` | the company has reached floor N (`Player.expeditionsOut`) | nothing ships on it -- see the warning below |
| `any = { g1, g2 }` | **any** sub-gate holds (every other key ANDs) | the event-plus-backstop pattern |

These are **room** gates (`offers[].gate`), not card gates. They were fields on the blueprint when each
room was a card of its own -- `unlockClassLevel`, `unlockExpeditions`, `unlockInjury` -- and moved inward
with the rooms. A card's own `unlockPrestige`/`unlockQuest` still apply on top, for the two doors that
are not counters.

> **Pace the city on `trips`, never on `expeditions`.** `expeditionsOut` is `max(bounties, deepest)` --
> how *deep* you have been -- and depth is the one axis a player can jump four notches of in a single
> trip, or never advance at all. Measured on the old gates: a company that pushed to floor four on its
> first descent came home to **four new doors at once** and then three empty homecomings, while a
> company that farmed floor one had its city **frozen after the first**. `trips` climbs by one and only
> by coming home, so *one room per homecoming* falls out of the unit rather than out of a queue or a cap.
> **Trips pace the city; depth paces the shelves** (rungs, stock tiers, drop tiers) -- neither does the
> other's job.

**`quiet = true`** on an offer means the room can be open without putting its card on the plaza -- a
room you find behind a door something else opened. Every shelf is quiet, and that is the rule the field
exists for: a class rung is a reward the player cannot *see*, so hanging a door on it put shopfronts in
the city that nobody chose to earn. What the plaza reacts to is a deed the player can feel.

**`announce = { ... }`** is the one condition under which a quiet room speaks up. It is a gate in the
same vocabulary, asked only of a room that is already open, and it decides the **card alone** -- never
whether the room is there. A quiet shelf has to answer those two questions differently: it is open
always (a shopfront that offers no shop is not a shopfront) and it announces only on `declared`.

> **A house is paced on its CLASS, not on its other rooms.** Every shelf being flatly quiet meant the
> seven class houses arrived in whatever order the rooms *behind* them happened to be scheduled -- the
> Colosseum on the duel at trip 7, the Alchemist on the reading at 6, the Arcanum on the bestiary at 4.
> Fighter was not last because fighter gear is late content; it was last because PvP is. Meanwhile no
> root class has a `requires` at all, so a player could declare Fighter on the first morning and walk
> five trips with nowhere to buy a fighter ability. **Declaring a class in the Roll -- or hiring a body
> born to one -- opens the house that shelves it, at once** (`declared`, asked through the vendor by
> `Vendor.shelves`, so a crossing opens both its parents' doors). The trips gate on each house's other
> room is untouched underneath and is still the backstop, so a player who declares nothing sees exactly
> the schedule above, and the duel is still the seventh trip either way. The mark is **one-way**
> (`Class.taken`, persisted): changing class back must never take a card off the square.

**The event-plus-backstop pattern.** The best gates are events -- the card arrives holding exactly the
problem it solves -- but an event that may never fire can strand a player outside a room for a whole
playthrough. So pair them:

```lua
gate = { any = { { unidentified = true }, { trips = 5 } } }   -- when you need it, or by trip 5
```

**One new room per homecoming is the budget**, and it counts more than doors: the Tactics tab
(`Descent.tacticsUnlocked`, first trip) and the Auto button both spend from it too. Check the schedule
end to end before adding a room on a count that is already taken; `tests/hub_spec.lua` fails a
collision.

Pick the one that names the deed the door is *for*. A bench that spends salvaged materials opens once
there is salvage to spend; a counter that reads what you cannot opens once you are carrying something
unreadable.
The point of staging them is that the plaza opens on three cards rather than eight, and the player
learns each building at the moment it becomes useful — so a gate that is merely *a* deed, rather than
*this door's* deed, is a card arriving for no reason the player can feel.

**An opened card coaches the player into it.** A card that quietly stops being locked is a feature
delivered by not being mentioned — the one moment a door is interesting is the moment it appears, and by
the next visit it is furniture. So the hub pins a coach bubble to it, exactly as the first visit does
for the Gate, and while that bubble is up **that card is the only one that opens**. Walking in is
what spends it; reading the bubble is not. The ledger behind it is `player.seenDoors`
(`models/building.lua`), seeded on the first look at the city so nothing that was already standing is
ever coached.

Note there is deliberately **no pop-up**. One was built and cut: the city already has a grammar for
"press this, and here is why", and a modal in front of it covers the plate it is naming, has to be
dismissed before the thing it points at can be reached, and makes a new counter a bigger event than the
stair the whole game is about.

The bubble reads the blueprint's **`description`** after the card's name, which is why it is required on
every city card and is not flavour: it is the whole of what the player is told about a building before
they walk into it. Write **one short sentence** saying what the room *does for them* — "Every upgrade to
every piece of gear is bought at this bench." — not what it looks like, and keep it under ~90 characters
so it fits the bubble beside the name. `tests/hub_doors_spec.lua` fails a city card without one, one
shorter than a sentence, and one too long to fit.

The seven market shopfronts are deliberately outside this: they are on their own board
(`states/markets.lua`) and each already introduces itself in its keeper's own voice the first time it is
opened (`models/vendor_visit.lua`).

**A shut card says nothing.** It draws `???` and no sentence at all. That is a decision rather than an
omission: every shut door in the market has the same answer (go down, walk the floors, the work is
lying on one of them), so a per-card requirement line was seven copies of one instruction — and naming
the house in it gave away the shop the card exists to withhold. `tests/hub_spec.lua` fails a shut door
that carries a requirement string for something to draw.

Positions are in the 1280×720 logical
coordinate space (see `scale.lua`), which is letterbox-scaled to the real window; place them
over the corresponding spot on `assets/hub/city.png`. The city is laid out on a **4/4/3 grid of
270×140 cards with 40px gutters** — columns at `x = 40, 350, 660, 970`, rows at `y = 150, 340,
530` (the last row centered at `x = 195, 505, 815`, with two narrow extras squeezed into its end
gutters: the Draft Yard and the Dueling Grounds). Stay on that grid so hotspots never overlap.

> `Building.list`, `Quest.available`, `Item.instantiate` and `Character.instantiate` copy blueprint
> fields **one at a time**. A new field must be added to that copy or it silently reads as `nil` at
> runtime — and silently is the word: nothing errors, the feature just never happens.

## Add a pop-up panel for a building

1. Create `ui/panels/<name>.lua` exposing the panel interface:

   ```lua
   local Panel = {}
   Panel.__index = Panel

   function Panel.new(opts)          -- opts: { title, prestige, onClose }
       local self = setmetatable({}, Panel)
       self.onClose = opts.onClose
       -- build widgets here (fonts/graphics are safe: panels load only when opened)
       return self
   end

   function Panel:update(dt) end
   function Panel:draw() end          -- draw a dimmed overlay + your framed box
   function Panel:mousemoved(x, y) end
   function Panel:mousepressed(x, y, button) end
   function Panel:keypressed(key) if key == "escape" then self.onClose() end end
   function Panel:gamepadpressed(joystick, button) if button == "b" then self.onClose() end end

   return Panel
   ```

   Reuse `ui/menu.lua` for any list of choices (pass `opts.centerX` to seat it in a column) —
   it gives you mouse + keyboard + gamepad for free. `ui/panels/quest_board.lua` is a full
   example; `ui/panels/placeholder.lua` is a minimal one.

2. Point the building's `panel` field at the module name (the filename without `.lua`):

   ```lua
   panel = "guild_hall",
   ```

`states/hub.lua` requires `ui/panels/<panel>` when the building is clicked, constructs it with
`{ title, prestige, onClose }`, and manages it as the modal `activePanel`.

## Add an enemy

Enemies reuse the party-character schema, so drop a stat block into `data/characters/<id>.lua`
(a `startingItems` grid is optional for foes):

```lua
return {
    name = "Bandit",
    sprite = "assets/chars/bandit.png",
    stats = {
        health = 60, mana = 0, stamina = 50, -- resource stats (become {max,current})
        damage = 12, magicDamage = 0,
        defense = 6, magicDefense = 3,
        movement = 3, -- spaces per turn on the battle grid
    },
    -- Innate reaction: place a bound signature relic in the loadout (see below).
    startingItems = {
        false, false,                  false,
        false, "sig_unappeased_heart", "crimson_greataxe",
        false, false,                  false,
    },
}
```

**Traits** are how a character (a boss especially) gets an identity rather than just bigger numbers.
A trait is a `data/traits/<id>.lua` file exposing any of `onCombatStart`, `onDamaged` (fires after
mitigation, and only if the unit survived), `onCast`, `onStatusApplied`, `onDeath`, and the two
**broadcast** hooks — `onAnyDeath` and `onAnyCast`, which fire on everyone the event did *not* happen
to. Those two are how a standing thing reacts to somebody else's turn: the Gaunt Vigil bites whoever
worked a spell near it, and the Gleaning Rod banks a charge off it.

> On `onAnyCast`, read the cast through **`ctx.castItem` / `ctx.castAbility`**, and the trait's own
> relic through `ctx.trait.item`. The event fields are copied onto the context after it is built, so
> naming them `item` would shadow `ctx.item` — harmless on `onCast`, where the two are the same table,
> and badly wrong here, where one is your relic and the other is the enemy's fireball.

A trait reaches a unit through an
**item**: any item that declares `traits = { "<id>" }` grants them to whoever carries it in their 3×3
grid. A character's *innate* reaction is delivered by a **bound signature relic** — an item with
`bound = true` (never moved, stowed, sold, or stolen, only forged; see `models/item.lua` `Item.isBound`)
placed in the loadout grid, conventionally the center cell. That same mechanism is how a slain
general's relic hands its rule to the player. A signature relic carries a real item `type`
(armor/utility/...) and lives in that type's folder; `bound`, not the type, is what locks it. See
[story.md](story.md) and the `sig_*` relics under `data/items/armor/` and `data/items/utility/`.

> The runtime `char.traits` list still exists as a low-level hook (tests and summon-copies use it),
> but character *blueprints* no longer carry a `traits` field — author the innate as a bound signature
> item instead.

### Name the character's signature

Two optional fields say, in two items, what this character *is*:

```lua
signatureWeapon  = "weapon_iron_dagger",
signatureAbility = "ability_vanishing_strike",
```

Both must name items the blueprint already carries in `startingItems` — a signature is a **subset** of
the authored kit, never a second loadout. Either may be omitted; a plain class template (the Fighter,
the Archer) often owns a weapon and no signature verb, and that is what makes it the simple pick.
`signatureAbility` is the *verb* slot, not a type check: any carried item that states what the unit
**does** belongs there. The Knight names its buckler, because a shield swaps Wait into Defend and
spear-and-shield is the class thesis in two items.

They are **authored, not derived**, because nothing about the kit reliably identifies them. The Ninja's
priciest discipline item is Scatterlight (480g), but the item its build is actually about is Vanishing
Strike (300g) — price, grid position and item type all get that wrong. Only the author knows.

Draft mode is the first consumer: it strips a bought body down to exactly these two
(`models/draft_chassis.lua`), so a drafted unit is one or two items to read instead of nine, and
everything else it fights with is gear the player chose off the shop shelf. Any id listed in
`data/draft/pool.lua` **must** declare at least `signatureWeapon` — `tests/draft_chassis_spec.lua`
fails the build otherwise.

A trait that **retaliates** — answers a blow with one of its own — declares what provokes it as data
rather than re-checking the same five conditions in its hook:

```lua
counter = {},                    -- see Trait.mayCounter in models/trait.lua for every field
onDamaged = function(ctx)
    if not ctx.mayCounter() then return end   -- the gates: reach, side, suppression, ...
    if not ctx.pay() then return end          -- last, so a reflex that declines is never billed
    ctx.basicAttack(ctx.attacker)
end,
```

An empty `counter = {}` is the normal case and means *"I answer anything a weapon in my grid can reach
back at"* — reach is the whole gate (see **Pricing a triggered reflex** in `docs/weapons.md`). Add
`reach = "melee"` only for a reflex that is adjacent by its nature, like spikes on armor. Do **not**
set a cooldown: `ctx.pay()` prices the answer as a swing and doubles it for each answer already thrown
this round, which is what paces it.

Declaring it is what puts the reflex on the player's **hover preview**: `Trait.counterPreview` reads
the same rule to warn them, before they commit the turn, that this swing will be answered and by what
(`ui/action_preview.lua`). A retaliation that hand-rolls its gates instead still fires — it just fires
as a surprise, which is a bug in a tactics game.

## Tactical AI: archetypes and item-borne rules

How a unit behaves when nobody is driving it lives in `models/ai.lua`, layered so that each layer
answers one question and none of them has to answer all three:

| Layer | Question | Authored as |
| --- | --- | --- |
| **Posture** | Do I engage at all, and where do I want to be? | `archetype` on a character blueprint |
| **Rules** | What *kind* of thing am I trying to do? | an `ai` block on an item, a blueprint, or the player's Tactics tab |
| **Scoring** | Which tile / item / target executes that? | nothing — it is not authored |

**Do not try to author the third one.** The scorer already weighs damage, kills, friendly fire,
counter-risk, hazards and exposure over every reachable tile; a rule that tries to describe *where to
stand* is fighting it. Say what you want done and let it find the execution.

### Give a character a posture

```lua
archetype = "skirmish",   -- one of AI.POSTURES; omit for `aggressive`
```

| Posture | Behavior |
| --- | --- |
| `aggressive` | Closes and hits the best thing it can reach. The default, and what every enemy did before postures existed. |
| `defensive` | **Defends something, and takes up a post to do it.** Walks to that post — the boss it shares a side with on an `assassinate`, the charge on a `defend`/escort, the ground on a `hold`/`reach`/`control` — and then holds it: it fights whatever comes to the post, and will not be baited off it. When the objective names nothing (a `killAll`) it asks its own side instead and posts to whoever it cannot afford to lose — the healer, the boss, the charge (see below). Only when nobody qualifies is there no post, and then it holds until a foe is in its reach or it takes a hit, which is what lets a map of pure hitters keep its quiet corners. |
| `holdGround` | Never leaves its start tile. A sentry, a throne-room boss. |
| `guard` | Pursues within `leash` tiles of where it started, then walks home. A patrol the player can bait. |
| `skirmish` | Prices being reachable dearly — the archer/mage posture. Will not close to take a shot it could take from range. |
| `support` | Reads allies before enemies. |
| `objective` | Goes for whoever the objective names (`protect` charge, `assassinate` mark), then for the ground it is decided on (a crossing, a post, a heap, a captive to reach); falls back to `aggressive` when it names neither. |

### Who a defender guards

Every `defensive` unit takes a post, read in order of how *explicit* the assignment is
(`AI.post`) — a vaguer source must never overrule a more explicit one:

1. a **named body** — the unit's own `guards`, or the one the objective names on its side;
2. the objective's **ground** — the node, the hold tiles. What the map is scored on is not a guess,
   and a defender that rings its healer while the other side banks the node has lost the battle it
   was winning;
3. the **charge ranking** — whoever the side cannot afford to lose. This is the fallback for every
   map that names neither, which is most of them.

A unit stations within `AI.POST_RADIUS` of its charge wherever that body walks, engages the instant
anything contests that ring, and will not be baited off it — so it never has to be positioned by hand.

A blueprint only needs to say anything when it wants to **outrank the map**:

```lua
archetype = "defensive",
guards = "priority",           -- go to the ranking FIRST, ahead of the objective's ground
guards = "character_avatar",   -- ...or name one body outright, if the assignment never changes
```

That is precisely the difference between a bodyguard and a guard: told to hold a node, an ordinary
defender holds the node, and a sworn shield stands in front of its charge and lets the node be
somebody else's job.

The ranking (`AI.CHARGE_WEIGHTS`) scores each ally on what it **cannot do for itself**:

| Term | What it means |
| --- | --- |
| `PROTECT` | The body an objective's `protect` clause names — the **one** term above `AVATAR`. Its death is an outright loss just like the player's, and unlike the player nobody is driving it. |
| `AVATAR` | The player's own body. Larger than every other term *added together* — losing it ends the run. |
| `BOSS` | `boss = true`: the fight is authored around it. |
| `OBJECTIVE` | The body the map names *without staking the battle on it* — an assassination's mark, a `reach` objective's `who`. Heard, but it does not shout down the avatar. |
| `SUPPORT` | Carries a **repeatable** support ability, or `archetype = "support"`. A healing potion is a pocket, not a kit, and does not count — every frontliner has one. |
| `NONCOMBATANT` | Carries nothing hostile: an escortee, a driver, a witness. |
| `FRAGILE` | A slope on max health, used only to separate two bodies that already qualify. |

A body that qualifies for nothing scores zero, so a side of nothing but hitters produces **no** charge
and the guard keeps plain hold-until-provoked. That refusal is deliberate: guarding someone who can
swing back is just two units standing where one was. Every term is a stable fact about the body —
never current hp or distance — because a guard that re-picks its charge mid-fight paces between two
posts and defends neither.

`PROTECT` sitting above `AVATAR` is not the map overruling a sworn oath, it is the oath read
properly: both deaths end the fight, and of the two bodies the player is the one with a hand on the
reins. A guard rings the thing that cannot move itself out of the way. So on an escort — the caravan
on the road to Highwatch — the bodyguard walks with the column, not with you.

Rowan is the one that ships: sworn to the player in the prologue, and `"priority"` is how that oath
survives the fights the avatar is not standing in.

### Put behavior on an item

This is the one to reach for. A rule authored on an ability travels **with** it: drop the item into
any NPC's grid and it gets the tactics too, with no edit to that character's blueprint.

```lua
activeAbility = {
    target = "ally", range = 3,
    healing = { 24, 26, 29 },
    ai = { priority = "urgent", act = "support", targetPref = "lowest_hp",
           when = { subject = "any_ally", test = "hp_pct_below", value = 0.5 } },
    effect = function(fx) fx.heal(fx.target, fx.amount) end,
}
```

A rule that names no `item` on an item's own block means *this item* — and it will only ever fire
**this** item, never whatever else is to hand. If the item is unaffordable or out of stock the rule is
skipped entirely and the next one gets the turn.

| Field | Meaning |
| --- | --- |
| `priority` | A **name**, not a number — see the scale below. Orders this rule against the *other sources*. **Authoring only**: the player's Tactics tab has no such field, and player rules ignore it. |
| `when` | `{ subject, test, value }` — see the vocabulary below. Omit for an unconditional rule. |
| `act` | `attack` / `support` / `cast` / `retreat` / `wait` (`AI.ACTIONS`). |
| `item` | Which item to use. Omit for "anything in the kit". On an item's own block this is implicit and means *this item*; elsewhere it is an **id string** (`"ability_heal"`). |
| `targetPref` | `nearest` / `lowest_hp` / `most_wounded` / `lethal` / `self` / `objective`. A **bias, not a filter** — a lethal blow elsewhere still wins. |

An `item` is named by **id, not by grid slot** — deliberately, even though `defaultActionSlot` (the
other per-character player setting) is a slot. The two mean different things: pinning a default action
means "whatever I keep in this cell", while a tactics rule means "cast Heal". Since the Loadout tab
exists to rearrange the grid for adjacency auras, a slot-based rule would silently repoint itself
every time the player optimised their layout.

If the named item isn't in the character's grid (stowed, sold, spent), the rule goes **dormant** — it
is skipped and the next rule takes the turn. It does *not* fall back to the whole kit, because
"cast Heal" quietly becoming "cast anything" is the worst thing losing an item could do. The Tactics
tab marks such a row *not carried*.
| `whenFn` | `function(ctx) -> bool` escape hatch. NPC-only: it cannot be saved or drawn, so the player-facing Tactics tab never shows a rule that uses it. |

**Subjects** resolve to a list of units: `self`, `any_foe`, `any_ally`, `nearest_foe`, `nearest_ally`,
`foe_lowest_hp`, `ally_lowest_hp`, `objective_unit`.

**Tests** answer for that list: `always` / `exists`, `hp_pct_below`, `hp_pct_above`, `has_status`,
`lacks_status`, `within`, `in_reach`, `count_at_least`.

Both are closed sets (`AI.SUBJECTS`, `AI.TESTS`). A typo **raises** rather than quietly evaluating to
true — a misspelled rule that always fires looks exactly like working behavior until a battle goes
strange. `tests/ai_spec.lua` sweeps every shipped item and character to catch it before then.

### Priority

Authored as a name (`AI.PRIORITY`), because `priority = 20` tells a later reader nothing about what
the rule is *for*, and two authors picking numbers independently have no way to agree:

| Name | When to use it |
| --- | --- |
| `emergency` | I am about to die. Drink the potion, break off — do not trade blows. |
| `urgent` | Someone *else* is about to die, or a chance appears that will not come round again. |
| `high` | Worth doing before the ordinary business of the turn: the expensive spell, the opening gambit. |
| `normal` | The ordinary business of the turn. **Posture defaults live here**, so a rule at `normal` competes with "attack whatever is in reach" and wins only on the source ranking. |
| `low` | Do this if nothing better presented itself. |
| `fallback` | The floor. Reposition, regroup, idle. |

A raw number is still accepted for the rare rule that must slot *between* two levels; the gaps in the
scale mean doing so never forces a renumbering.

**This is an authoring concept, not a player-facing one.** It exists because the item, blueprint and
posture lists are written by three authors who cannot see each other's rules, so there is no shared
position for them to be ordered by. Write a blueprint's rules in priority order too — the sort doesn't
need it, but a list whose declaration order contradicts its bands reads as a bug to the next person.

### Rule order

Two regimes, one comparator — **your list, then everything the game brought.**

1. **player** — `char.aiRules`, from the Loadout screen's Tactics tab. Ordered by **position**: no
   band, because the list is on screen and can be dragged. Sits below every authored band, so the
   visible list leads outright.
2. **item** — `ability.ai` ┐
3. **character** — `ai` on the blueprint │ ordered by `priority`, then this rank, then declaration
4. **posture** — the archetype's defaults ┘ order

The Tactics tab therefore shows no priority field, and dragging a row there is a real edit rather than
a cosmetic one. When a player first edits an inherited blueprint list, `ui/tactics_editor.lua` seeds
the overlay by **sorting the rules into the order they were actually running in and dropping the
band** — so taking a list over doesn't reorder it underfoot.

One consequence worth knowing: taking a list over also **promotes** it. An owned list sits below every
authored band, where the blueprint's rules sat at their own — so a healing potion's `emergency`
self-drink, which used to lead everything, will follow the player's rules once they own the list. That
is the price of the visible list being authoritative, and it is the behaviour the tab's "first match
wins" header promises.

The list is scanned strictly top to bottom and the **first rule that matches and can be executed wins
outright**. Scoring never overrules the list; it only chooses among the candidates that rule admitted.
That is what makes a list debuggable — "rule 3 fired because 1 and 2 didn't" — and it is why
`plan.reason` names the winning rule. Read it (`AI.explain`) before tuning anything.

A rule with `enabled = false` is skipped by the merge but kept in the list — that is how the player
switches a row off to see what the list does without it. Only an explicit `false` counts, so no
authored data file has to say `enabled = true`.

### The player's side: the Tactics tab

The second tab on the Loadout panel (`ui/tactics_editor.lua`) writes `char.aiRules`, `char.archetype`
and `char.autoBattle`. It shows **only** the player's own rules — item- and posture-supplied rules are
content rather than settings, and a list mixing the two would make the delete key a lie.

`autoBattle` is what makes any of it run for a party member: with it on, the unit acts on its own turn
instead of waiting for input, and **any** input during the think-pause hands control straight back
(`reclaimAutoTurn` in `states/battle.lua`). Off, the rules sit dormant — which is also the state an
AI-controlled ally ignores, since it was never waiting for input to begin with.

All three settings persist through `models/save.lua`, written only when set so an untouched character
still diffs clean. `archetype` stores an explicit `false` when the player *clears* a blueprint's
archetype, because "never set" and "deliberately cleared" must not both be `nil`.

**Reset to defaults** (the footer strip, beside those two switches) undoes all three at once. It
*drops* `char.aiRules` rather than refilling it from the blueprint — so the rows go back to being
inherited, the save stops carrying them, and a character whose blueprint later gains a rule picks it
up. It takes two presses (the first arms it, any other input disarms it), and it is inert in the debug
character editor, which edits the blueprint itself and so has no defaults behind it.

> Adding a field to a **character** blueprint means adding it to `Character.instantiate` too — it
> copies field by field, so an unnamed field reads back `nil` at runtime and fails silently. Item
> blueprints are deep-copied wholesale, so an `ai` block on an ability needs no such edit.

## Scale a combat encounter's roster

A `combat` / `elite` encounter fields its enemies in the battle arena via `composition`, a
`function(ctx)` that returns a list of `data/characters` ids. `ctx = { depth, rung, biome, quest, seed }`
— **depth is the clock** (the floor the fight is standing on; the campaign calendar and its `prestige`
are both gone), and `seed` is the fight's own, stamped on by `Arena.build`.

**How many bodies is `models/band.lua`, not arithmetic in the blueprint.** A named lead is written out;
everything repeated is filled:

```lua
local Band = require("models.band")
-- ...
composition = function(ctx)
    local list = { "character_wolf_alpha" }                                    -- the named cast, listed first
    return Band.fill(list, ctx, "character_wolf_grunt", { base = 3, per = 5 }) -- 3, +1 every 5 floors, ±1
end,
```

`Band.fill(list, ctx, id, spec)` appends the rolled count and hands `list` back, so a mixed stop is one
line per body. `spec` is `{ base, per, vary, max, min }` — `per` omitted means the count does not grow
with depth (often the right answer: what makes a deep-floor body worse is that it is minted at the
floor's own level, not that there are more of it), `max` is the stop's own ceiling, and `vary = 0`
declines the roll.

Two rules govern it, and both are enforced by `tests/encounter_spec.lua`:

- **One cast, one stop.** No two encounters may field the same set of bodies. Two blueprints that field
  the same cast at two counts are one fight the player meets twice — and the count is invisible from
  the tile anyway, because `Arena.clampComposition` cuts both to the same tier ceiling
  (`SKIRMISH_CAP` 4, `ELITE_CAP` 6). The answer is a different BODY or a deletion, never a different
  number — when this rule was first enforced, four of the five collisions were answered by deleting the
  redundant blueprint outright.
- **Rated at the middle, played across the band.** Everything that *rates* a fight rather than seating
  one — `Muster.encounter` (the marker colour, the walk-off gate), `Descent.floorPool`, the balance
  report — resolves the composition with no seed, and gets the band's centre. Only `Arena.build` holds
  a seed, so only the real fight rolls. Never put `math.random` in a blueprint: it would make the
  marker price a fight the board then does not seat.

A stop that must not roll is **pinned by name** in `tests/encounter_spec.lua`, with the reason written
in its own blueprint — four are today (the Shoal and the lone stag are boxed in by measurements, the
prologue's two objective lessons are timed tick by tick, and the Mimic is a cast of one because two
mimics is two chests).

Authoring order matters for a mixed stop: `clampComposition` keeps one of every distinct id first and
then tops up **from the filler in authored order**, so list the bodies a ceiling should take last, last.

A quest's **objective** battle is authored on `map.objective` — its own `composition` plus a win
condition `win = { type = "killAll" | "survive" | "assassinate", turns = N, target = "<id>" }`
(`win` omitted ⇒ `killAll`). Still exactly one per quest: the *run* now carries several of them, one per
quest posted on the ground (`Quest.trip` collects them into `map.objectives` and stamps each with the
quest it belongs to), but that is assembled for you and no blueprint ever authors the list.

```lua
objective = {
    name = "The Warlord",
    composition = function(ctx) return { "character_warlord", "character_champion", "character_champion" } end,
    win = { type = "assassinate", target = "character_warlord" },
},
```

Encounters without a `composition` fall back to a single generic foe.

A `survive` fight is **a hold-out, not a stopwatch over a board you can empty.** It is dealt an endless
reinforcement automatically — half its own opening line, from all sides, every
`Arena.PRESSURE_WAVE_PERIOD` ticks, capped by `maxAlive` at the opening strength, exactly as a `reach`
fight is — so killing what is in front of you is never the end of it. The duration is what you outlast;
the tide is what you outlast *through*.

It can still end early, two ways. Clearing the board with no reinforcement still owed is a win (nobody
should press Wait at an empty field to satisfy a clock that has stopped measuring anything), and a
cleared board with a wave still pending pulls that muster **forward** to one turn out rather than
letting it sit on its tick. Both matter only for a *finite* tide, which you get by authoring `waves`
yourself (`{ at = <tick>, composition = ..., from = <edge> }`, as
`data/encounters/encounter_survivors_defend.lua` does) — or `waves = {}` for none at all.

## Escort missions: allies and `protect`

`win.protect = "<character id>"` is a **composable loss condition, not a win type**: whatever the
win type is, the battle is lost the instant that character dies. Pair it with `allies`, a list of
non-party characters who spawn on the party's side under AI control and fight for themselves:

```lua
objective = {
    name = "Ambush at the Pass",
    composition = function(ctx) return { "character_bandit_chief", "character_bandit", "character_bandit" } end,
    allies = { "character_caravan_master" },                        -- AI-run, on the party's side
    win = { type = "killAll", protect = "character_caravan_master" }, -- ...and he must live
},
```

That expresses "clear the ambush, and the caravan must survive" — or, with `survive`, "hold eight
turns and keep the charge alive" — with no exit-tile or pathing machinery. The AI targets by
`unit.side`, so an ally never turns on the party. `Arena.build` seats allies on party spawn points
*after* the party, falling back to a procedural layout if a curated arena hasn't authored enough of
them.

Give an escortee an `archetype` (see **Tactical AI** above) — a non-combatant charge wants
`defensive` or `holdGround`, or it will trot off toward the nearest raider and get itself killed. A
`defensive` charge is posted to *itself* (it is the body `obj.protect` names, on its own side), so it
simply stays put; any other `defensive` ally on the map is posted to the charge and rings it instead
of wandering. On the other side, an enemy with `archetype = "objective"` hunts the charge specifically
rather than the nearest body, which is what makes an escort map play like one.

**Every other enemy spares the charge while it is screened** (`AI.spared`). A protectee is the softest
body on any board by construction, so the scorer would otherwise price a blow on it above one that
scrapes a knight's armour, and the whole field would walk past the wall the player just built to
converge on the one body the player cannot move. So the charge is not a mark an enemy may walk past
somebody to reach: leave a foe standing nearer and it takes that foe instead. It is a statement about
geometry, not a shield — with nothing nearer, the charge is the nearest foe and is struck. Screening it
is the player's job, and a gap left open still costs.

Two things opt out. A rule that names the objective outright — `targetPref = "objective"`, or a `when`
on the `objective_unit` subject, which is the whole of the `objective` posture — means it, and hunts
the charge regardless. And a **versus match** (a draft or a duel; `combat.versus`, set from
`opts.draft` / `opts.session` in `states/battle.lua`) spares nobody: there is a person on the other
side playing to win, and going for the body that ends the match is simply the right move.

For the same reason, a `defend` objective's *ground* — which resolves to the protectee's own tiles, so
it walks with the charge — is no post for the far side. A `defensive` enemy on an escort map falls
through to guarding its own side's charge, exactly as it would on a `killAll`. A `hold` region or a
`control` node is ground either side can occupy, and stays a post for both.

An escort to an exit is `type = "reach"` with `who` (the caravan driver in
`data/encounters/encounter_survivors_extract.lua`): the region resolves to real tiles on the built board.

## Rift encounters with an objective

Since the objective pass (2026-10-21) about a third of the rift's ordinary and elite fights win on
something other than kill-all. A blueprint in `data/encounters/` carries `objective = { ... }` directly
(the quest form above wraps it in `win`). Every shape below is enforced by `tests/objective_fight_spec.lua`,
whose last case plays every objective fight in the tree with a real company and holds it to finishing
inside its own turn budget.

| Shape | Authored as | Ends when |
|---|---|---|
| Assassinate | `type = "assassinate", target = id` | the mark is down (matched through a transform and through an adventurer's `@race`) |
| Break | `type = "assassinate", targets = { ids }, verb = "Break"` | every named body is down -- eggs, the Lamp, the Basin |
| Reach | `type = "reach", region = "far"` (`who`, `place`) | anyone (or `who`) stands on the region |
| Hold | `type = "hold", duration = ticks`, `region` or `ground = hazard id` | the company has held it, uncontested, that long |
| Survive | `type = "survive", duration = ticks` | the clock runs out (an endless tide is dealt by default) |
| Heaps | `type = "heaps", count = n` | n gold heaps are carried out -- or the field is cleared |
| Rescue | `type = "reach", captive = id, who = id, protect = id, anchor = "far"` | the captive, cut free by a body beside it, reaches the near edge |
| Escape | `escape = { who = id, region = "far" }` on any type | (a layer) the runner reaches its edge: the fight ends, it keeps its drop |
| Or clear them | `orKillAll = true` on a reach or hold | also when the field is empty and nothing is owed |

Every one of them also takes `enemy` (the collective the banner names), `waves` (a wave may name the
body sending it with `unless = id`, and stops when that body does), `protect` and `chargeOpens =
{ health = fraction, statuses = { ids } }` for a charge that opens hurt.

**The charge is the Stray Delver.** Write `allies = { "character_stray_delver" }` and point `protect`,
`who` or `captive` at the same id; `Arena.build` rolls a stranger off the fight's seed (class and people,
the hire roller -- `models/delver.lua`) and rewrites the objective to name the body actually seated.

**What a win does.** When an objective ends a fight with bodies standing they ROUT (`Combat.rout`): they
leave the board with no corpse and no death hook, and the spoils still pay as if all fell -- only an
escaped runner's drop is withheld. An objective fight keeps its muster band and its Run Away odds
(`EncounterBattle.cellRated`) but is never walked off (`cellEligible`), because no model can run its clock
to a decision unwatched. Waves live in `models/waves.lua` for the same reason: the harness walks them.

## Dressing an ordinary fight: affixes, rolled objectives, conditions

Since 2026-10-24 an ordinary combat or elite on a descent floor may be **dressed** (`models/dressing.lua`):
up to two of three things, rolled off the run's seed, the floor and the cell and stamped on the cell's
encounter as `enc.dressing = { affixes, objective, condition }`, so the map card, the deploy screen and the
board read one stamp. Never on a stair, a fight whose blueprint authors an `objective` or `allies`, an
adventuring party, a scripted stop (lead-in, ward, posting, errand, `opening`) or a mimic.

| System | Data | Chance | Made real in |
|---|---|---|---|
| Affix | `data/affixes/` (`bonus`, `traits`, `statuses`, or a trait hook on the affix itself) | 25% on floor 1 to 75% by floor 10 (`Affix.chanceAt`); 1 body, 2 from floor 6 | `Affix.assign` in Arena.build, `Affix.stamp` in Combat.new |
| Objective | a kind from `Dressing.KINDS` (assassinate the leader, break the objects, hold, reach, survive) | 30% (`Dressing.OBJECTIVE_CHANCE`), compatible kinds only | `Dressing.materialize` in Arena.build, against the roster dealt |
| Condition | `data/conditions/` (`rules`, `soak`, `ignite`, `rubble`, `band`) | 25% (`Condition.CHANCE`) | `Condition.layBand` in Arena.build; `Condition.open`/`tick` in Combat |

A rolled objective is rated but never walked off, like an authored one. `tests/dressing_spec.lua` holds the
rolls, the cap, the exclusions, every affix and condition, and plays a sample of rolled objectives inside
the objective pass's turn budget.

## Add a curated battle arena

Battle arenas are procedurally generated, and any **curated** layouts you add join the same
random pool: each battle `models/arena.lua` picks uniformly between a fresh procedural map and
the curated arenas tagged for the quest's biome. Drop one into `data/arenas/<id>.lua` — tile
*types* plus spawn positions (no bound units; the encounter's scaled roster fills the enemy
spawns):

```lua
return {
    biome = "forest",              -- used to match this arena to a quest's biome
    tiles = {                      -- 8 rows x 8 cols of Arena.TILE_PROPS types
        { "ground", "ground", "ground", "ground", "ground", "ground", "ground", "ground" },
        -- "forest"/"rough"/"water" = move penalty, "mountain" = blocked (a flier still crosses it).
        -- Terrain also shapes LINE OF SIGHT (each carries a `sightCost`): "mountain"/"hill" block a shot,
        -- "forest" is soft cover that only lowers it (two stacked tiles block). See below.
        -- Terrain also carries TILE TAGS: "water" conducts lightning, "forest" catches fire.
    },
    partySpawns = { { x = 2, y = 8 }, { x = 4, y = 8 }, { x = 6, y = 8 } },
    enemySpawns = { { x = 2, y = 1 }, { x = 4, y = 1 }, { x = 6, y = 1 } },
    deployZone = {                 -- OPTIONAL: the tiles the deployment phase offers (see below)
        { x = 1, y = 8 }, { x = 2, y = 8 }, { x = 3, y = 8 },
    },
    traps = {                      -- optional authored traps (hidden from the player until detected)
        { id = "spike_trap", x = 3, y = 4, side = "enemy" },
    },
    props = {                      -- optional authored props (barrels, crates -- see "Add a prop")
        { id = "prop_explosive_barrel", x = 5, y = 4 },
    },
}
```

A curated arena that authors no `props` simply has none: the biome scatter runs in
`Arena.generateLayout`, so it fills a **generated** board only. Author them here when the placement is
the point (a keg beside the chokepoint the fight is about).

`deployZone` is likewise optional, and usually omitted. Every ordinary battle opens on a **deployment
phase** where the player stands four of their company on lit ground, and without this field the zone is
derived from the board: the rows your `partySpawns` sit on, widened one row toward the enemy. Author it
only when the map wants to say something the spawns cannot — *you come in through this gate*, *this
ledge is the only footing on your side*. `partySpawns` still matter either way: they are what the
phase's **Auto** button places the company on. See [deployment.md](deployment.md).

The fastest way to author one: in a battle press **F5** (dev-only debug save) to serialize the
current arena to `data/arenas/<biome>_<timestamp>.lua`, then rename and hand-edit it (F5 also
writes back any authored `traps` and `props`). See `data/arenas/forest_01.lua`.

### Line of sight & terrain cover

Every arena tile carries a `sightCost` (set per type in `Arena.TILE_PROPS`, alongside `moveCost`
and `walkable`). When a **sight-requiring** ability fires, `models/combat.lua` sums the `sightCost`
of the tiles the straight line crosses (endpoints excluded); the line is blocked once the sum
reaches `Combat.SIGHT_BLOCK` (2). So `mountain`/`hill` block a shot on their own, while
`forest` (1) is **soft cover** that only lowers the line — a lone copse is see-through, but two
stacked tiles screen the lane. Cover shapes both the board and how the enemy AI positions.

Make an ability respect cover by adding `requiresSight = true` to its `activeAbility` — do this for
ranged attacks (see `data/items/weapon/bow.lua`, `data/items/ability/ability_fireball.lua`,
`ability_jolt.lua`). It gates targeting (`Combat.useItem` / `abilityTargets`), the red threat
highlight, and enemy planning; the armed-range overlay then stops at cover so the player sees the
clear line. Adjacent (range-1) melee has no tile between attacker and target, so it never needs it.

### Positional buffs (high ground & field objects)

A tile can also grant a **positional bonus** to whatever unit stands on it, via an optional `bonus`
bag in its `Arena.TILE_PROPS` entry — `hill` uses `bonus = { range = 1 }` so high ground
extends a unit's reach by a tile. `Combat.fieldBonus(combat, x, y)` aggregates these, and
`Combat.abilityRange` folds the `range` bonus into every reach measurement (targeting, the threat/
range highlights, enemy planning), so a unit atop high ground both threatens and can strike one
tile farther, and the overlay shows it.

The `range` bonus is the one key that is **not** granted unconditionally: `Combat.fieldRangeBonus`
hands it only to an ability that declares `requiresSight`. A vantage buys a longer sightline, so it
lengthens what travels along one — an arrow, a bolt, a thrown flask — and leaves a sword, a mace and
a spear at their own reach. (Without that gate a range-1 blade on a hill struck two tiles away,
through whoever stood between.) Every reader of the bonus goes through that one helper, so the gate,
the highlights and the AI can never disagree about how far a weapon reaches.

The mechanism is deliberately generic so **placed objects** (a future vantage totem, a shrine) can
grant the same buffs: `fieldBonus` also folds in `combat.fieldObjects`, a list of
`{ x, y, bonus = { range = 1 } }`. Drop objects into that list and any `bonus` key they carry
stacks with the terrain — no other wiring needed. See `tests/field_bonus_spec.lua`.

### Tile tags (what the ground is made of)

Terrain type answers *where* a unit can walk; **tile tags** answer *what the ground is*, for effects
that ask a question rather than name a type. A tile carries the union of three sources, and
`Combat.tileHasTag(combat, x, y, tag)` asks all three at once:

| Source | Declared as | Example |
| --- | --- | --- |
| Terrain | `tags` in its `Arena.TILE_PROPS` entry | `water` is `{ "conductable" }`, `forest` is `{ "burnable" }` |
| A hazard on the tile | `tags` in `data/hazards/<id>.lua` | a Rain cloud is `{ "water", "conductable" }` |
| Whoever stands there | `tileTags` in `data/status/<id>.lua` | `wet` is `{ "conductable" }` |

So a soaked knight, a rain cloud and a river are **the same thing** to a lightning bolt — no branch
anywhere has to know which one answered. Two mechanics ride on this today, and they are the same
mechanism pointed at different tags:

- **`burnable`** — fire creeps into it. A hazard declaring `spread = { intoTag = "burnable" }` seeds
  a copy of itself on adjacent tagged tiles each tick (`Hazard.spread`).
- **`conductable`** — lightning arcs into it. A cast tagged `lightning` strikes every adjacent
  conductable tile after its effect resolves, for `Combat.CONDUCT_FACTOR` (half) of its magnitude,
  carrying the cast's own tags — so Wet's `vulnerable = { lightning = N }` amplifies the arc exactly
  as it does the direct hit. Side-agnostic, like fire: soaking the ground beside your own line is a
  real risk. See `Combat.conductLightning` and `tests/conduction_spec.lua`.

**A new interaction is a new tag on the data, not a new branch in the model.** To make oil slicks
catch, tag the hazard `burnable`; to make a Frozen unit conduct, give the status
`tileTags = { "conductable" }`. Nothing in `models/` changes either time.

**A hazard's tags also decide how it is drawn.** Zones have no art: the board paints each one as a
full-tile procedural field, and the pattern comes from the first tag `ui/field_fx.lua` recognises —
`fire` → flame, `ice` → rime, `water` → rain, `holy` → halo, and so on. So list the **descriptive**
tag first and the mechanical one after it (`{ "water", "conductable" }`, never the reverse), and a
new hazard arrives on the board looking like itself with nothing authored. Add an optional
`fx = { pattern, color, density, intensity }` only where a zone wants a look its tags don't imply —
Darkness is smoke in a colour no other smoke uses. See
[architecture.md](architecture.md#zones-and-auras).

## Add a status effect

Status effects are timed effects on a combat unit, measured in **ticks** (the initiative
`models/combat.lua` subtracts each turn — the amount folded into `combat.clock`). Drop a
blueprint into `data/status/<id>.lua` with any of the hooks `models/status.lua` calls:

```lua
return {
    name = "Poison",
    abbr = "Ps",                   -- short badge label (2-3 chars; longer is squeezed to fit)
    color = { 0.5, 0.85, 0.4 },    -- badge tint (board + turn strip)
    duration = 6,                  -- ticks before it expires
    magnitude = 4,                 -- effect strength (meaning is up to the hooks). A recurring
                                   -- effect quotes it PER TURN; see onTick below.
    lingers = true,                -- keep it when leaving the zone that granted it: see "Auras" below
    -- Hooks receive ctx = { combat, unit, status, magnitude, moveBudget } + bound helpers
    -- (damage / applyStatus / unitsNear / accrue). Any subset is optional:
    onApply     = function(ctx) end,   -- when first applied / re-applied (stun bumps initiative)
    onExpire    = function(ctx) end,   -- at 0 remaining ticks
    onTick      = function(ctx)        -- the hook for a RECURRING effect (burn, poison, regen).
        local n = ctx.accrue(ctx.magnitude)  -- per-turn magnitude -> whole units for this tick
        if n > 0 then ctx.damage(ctx.unit, n, { "poison" }) end
    end,
    onTurnStart = function(ctx) end,   -- only for what is genuinely scoped to a TURN (Defending and
                                       -- Invisible self-expiring at their owner's next one)
    onTurnEnd   = function(ctx) end,
    onEnterTile = function(ctx) end,   -- the unit crossed onto a tile on foot (bleed)
    onDamaged   = function(ctx) end,   -- the bearer took a hit and lived (sleep breaks on it)
    onDeath     = function(ctx) end,   -- the bearer fell; ctx.killer when one is known (a bounty)
    -- blocksMove = true,               -- the unit cannot move this turn (root)
    -- turnEndMoveCost = function(ctx) return ctx.moveBudget end, -- pay full move cost anyway
    -- resistible = "magical",          -- opts into resistance: see below
    -- illusion = true,                 -- a lie about a body: Dispel Illusions tears it down
}
```

**A hook that deals damage cannot loop.** `onDamaged` fires from inside the damage core, so a hook
that hits its own bearer (Rimebitten's cold) re-enters that core and would fire the hook again, for
the bite it just landed, forever. `Status.onDamaged` latches `unit._statusReacting` for the duration
of the dispatch — the same guard `models/trait.lua` uses — so a status answering its own answer is
simply not dispatched. Nothing in a data file has to know about this, but it is why an on-damaged
status is allowed to deal damage at all.

### The gates a status can close

Each of these is a single flag scanned across the bearer's active statuses, read at exactly one
chokepoint. They are listed together because choosing between them is most of the design of a new
debuff — they look similar and refuse very different things:

| Flag | What it refuses | Read by |
|---|---|---|
| `silencesMana` | an ability priced in mana | `Combat.itemBlockReason` |
| `deniesMagic` | anything `magical`, however it is paid for | `Combat.itemBlockReason` |
| `disablesWeapon` | a forged weapon (bare fists are exempt) | `Combat.itemBlockReason` |
| `disablesActions` | any action at all; walking and reflexes still work | `Combat.itemBlockReason` |
| `disablesReactions` | counters, thorns, dodges — but not `onStatusApplied` | `models/trait.lua` |
| `disablesTraits` | **every** trait hook, `onStatusApplied` included | `models/trait.lua` |
| `blocksHealing` | every heal, from every source | `Combat.applyHeal` |
| `invertsHealing` | nothing — it turns every heal into an injury of the same size | `Combat.applyHeal` |
| `preventsDeath` | the drop: a lethal blow floors the bearer at 1 | `Combat.dealFlatDamage` |
| `revealsBearer` | concealment: an invisible bearer is targetable anyway | `Status.untargetable` |
| `defers` | *everything*, onto a ledger that settles on expiry | both damage and heal |

`disablesTraits` is the only thing in the game that reaches `onStatusApplied`, which is deliberate:
that hook is deliberately left open under `disablesReactions` so a cleansing ward can shrug off the
very stun that landed, and a break has to be able to stop that too.

`blocksHealing` and `invertsHealing` are separate flags rather than one with a mode, and the order
between them is fixed: the block is read first and refuses outright, so a body carrying both is simply
not healed — stacking them can never be worth more than either alone. Inversion has a second source
that is not a status at all: the trait flag of the same name, worn by every undead thing in the game
(`data/traits/trait_grave_cold.lua`). `Combat.healingInverted` asks both questions at once, and both the
live funnel and the tooltip's dry run go through it, so a heal aimed at a body past healing previews in
red for the amount it is about to take.

### Wards: three different kinds of "no"

| Field | Spent by | Answers | Example |
|---|---|---|---|
| `negates = "physical" \| "magical"` | a hit of that school | one blow | `status_physical_barrier` |
| `negates = "any"` | a hit of either school | one blow | `status_splitglass` |
| `negates = "cast"` | a hostile **single-target** ability being aimed | the whole working | `status_sealed_ward` |
| `defers = true` | nothing — it banks and settles later | everything, briefly | `status_sealed_hour` |

All of the `negates` forms count charges in `magnitude` and are spent through `Status.consumeBarrier`,
so an upgrade buys **coverage** rather than a bigger number — a thing that negates outright cannot
negate harder. A cast ward is refused before the effect runs at all (see the gate at the top of
`resolveCast`), so a spell that would only have rooted you is stopped exactly as hard as a nuke; an
area effect goes straight past it, which is the standing counterplay. `Combat.dealFlatDamage` also
banks what a barrier swallowed onto `barrier.absorbed`, which is what lets `status_kept_wound` throw
it back on expiry without intercepting the damage path itself.

Apply one from an ability or trap effect via `fx.applyStatus(target, "status_poison", { duration = 8 })`
(re-applying refreshes the duration; one instance per id). See `data/status/status_stun.lua` and
`data/status/status_root.lua`.

**A status that shuts down reactions must ride the blow, not follow it.** `fx.damage` runs the whole
damage core, counters and all, before it returns — so a stun applied on the *next* line lands after
the target has already answered, and a hammer gets parried by the fighter it just rattled. Hand the
status to the hit instead, and it lands between the injury and the on-hit hooks:

```lua
effect = function(fx)
    fx.damage(fx.target, { inflicts = "status_stun" })                       -- an id, or...
    -- fx.damage(fx.target, { inflicts = { id = "status_stun", magnitude = fx.amount } })
end
```

This matters only for the statuses that set `disablesReactions` (Stun, Frozen, Sleep, Polymorph);
anything else is free to follow the damage in the ordinary way. A carried status lands **after**
mitigation is settled, so Frozen's own crush/fire `vulnerable` can never feed the bolt that applied
it, and only on a survivor — no stunning a corpse. The pre-hit reflexes (Dodge, Riposte, Keen Senses)
are deliberately untouched by it: they *negate* the blow, and a blow that never landed never stunned
anyone. Both damage previews and the counter preview read `inflicts` too, so the tooltip keeps naming
the stun and stops promising a counter that won't come. See `data/items/weapon/weapon_iron_hammer.lua`
and `tests/counter_preview_spec.lua`.

**A recurring effect belongs on `onTick`, not `onTurnStart`.** Durations are measured in ticks, and a
single rebase routinely elapses more ticks than a short status has left — a turn costs about
`Status.TICKS_PER_TURN`, while Burn lasts 3 — so a turn-driven effect can expire before its bearer's
next turn ever arrives and never fire at all. It would also charge a slow unit no more than a fast one
for the same stretch of time. Quote `magnitude` per turn and hand it to `ctx.accrue`, which converts it
to this tick's share and banks the fraction until a whole point has built up.

`onEnterTile` fires only for movement **across the ground** — a walk, or being shoved / pulled /
trampled — never for a blink, a swap, or a summon's arrival (see `Combat.enterTile`'s `reason`). It
is what makes a *positional* effect possible: `data/status/status_bleed.lua` charges its magnitude per tile
crossed and nothing at all for standing still.

`ctx.damage(unit, amount, tags, opts)` passes `opts` straight to the damage core, so a tick can be
`{ raw = true }` (armor-piercing). Reach for it when the effect is not a blow being blocked: defense
stats run 6–10, so a mitigated tick floors at 1 and its magnitude stops meaning anything.

### Resistance (`resistible`)

A status that takes a unit out of the fight — Sleep, Polymorph — must be resistible, or it is simply
the best spell in the game. Declare `resistible = "magical"` (or `"physical"`) and `Status.apply`
scales the duration before the status ever lands:

```
R        = magicDefense (or defense) + statusResist        -- the target's ward
duration = duration * 12/(12 + R) * 0.5^(times applied this battle)
```

Below one tick it does not land at all (`Status.apply` returns nil and logs "shrugs off"). Nothing
here rolls — the same cast on the same target always buys the same ticks — which is deliberate: a
hard-control effect that lands "usually" is one whose counterplay is praying. Two consequences worth
knowing when you author one:

- **The ward curve is a softcap**, so magicDefense alone never reaches immunity and never stops being
  worth another point. Armor grants its ward as an ordinary flat `bonus = { statusResist = N }` (see
  `data/items/armor/armor_skeptics_harness.lua`) — no plumbing of its own.
- **Diminishing returns are what bound it.** Every repeat on the same victim is halved again, so a
  bounded number of casts reaches "does not land", by arithmetic rather than by an `immune` flag.
  Refusals count too, so an attacker cannot reset a target's immunity by casting into it.

`onApply` runs only *after* this gate, so a shrugged-off cast never fires it — which is what lets
`data/status/status_polymorph.lua` safely put its whole effect (wearing the shape) in `onApply`.

See `models/status.lua` for the full contract and `tests/resist_spec.lua` for the pinned numbers.

## Transform a unit into another character

`models/transform.lua` exchanges a unit's **body** (`unit.char`) for another character blueprint's,
keeping the same unit: same tile, same turn, same initiative slot, same health bar. It is not a summon
(which adds a second unit) — a pigged knight *is* the knight.

```lua
effect = function(fx)
    fx.transform(fx.target, "pig")   -- a self-cast also binds the ability's `reserve`
end
```

The rules that matter when authoring a shape:

- **Pools carry across; everything else comes from the shape.** Health/mana/stamina (and the
  reservations constraining them) travel from the original — so a transform changes what a unit can
  *do*, never how much killing it takes. A shape that brought its own health would make polymorph an
  execute. Put placeholders in the blueprint's resource stats; they are never read.
- **A self-transform reserves like a summon.** Declare `reserve = { stat = "mana", percent = ... }`
  and the shape holds it until it ends. Don't also charge a `cost` — a reservation is already both a
  price and a lock (compare `ability_summon_wolf.lua`, which charges none either).
- **A status owns the shape's timer**, and its `onExpire` calls `ctx.revert()`. Since `Status.remove`
  and `Status.cleanse` both fire `onExpire`, every ending (countdown, Cure, dispel) reverts — there is
  no path that strands a knight as a pig.
- **`unarmed = false`** on a character blueprint gives a body with no natural weapon at all: that,
  plus no `startingItems`, is what makes a pig actionless but still able to move.
- **Tag shape statuses `illusion = true`** so Dispel Illusions can tear them down.

See `data/characters/character_pig.lua`, `data/status/status_polymorph.lua`, and `tests/transform_spec.lua`.

## Add a trap

Traps are tile objects owned by a side, hidden from opponents until a unit carrying a
`"detect traps"`-tagged item is within its `detectRadius`. A unit that paths **over** an opposing
trap triggers it; a revealed trap can be attacked down. Drop a blueprint into
`data/traps/<id>.lua`:

```lua
return {
    name = "Spike Trap",
    sprite = "assets/traps/spike_trap.png",
    health = 6,                           -- HP a revealed trap soaks before breaking
    tags = { "trap", "pierce", "physical" },
    damage = 18,                          -- base; the placing ability scales it up via trap.amount
    -- ctx = { combat, trap, victim } + bound helpers (damage / applyStatus / unitsNear). Read
    -- `ctx.trap.amount` (the item-level-scaled magnitude) and fall back to the blueprint:
    onTrigger = function(ctx) ctx.damage(ctx.victim, ctx.trap.amount or ctx.trap.def.damage, ctx.trap.tags) end,
    -- onDestroy = function(ctx) end,     -- when damaged to 0 HP
    -- consumedOnTrigger = false,          -- default true: spent after one trigger; false = persistent
}
```

Get traps onto the field two ways: **authored** on an arena's `traps` list (above), or
**summoned** in-battle by an ability that targets a tile — give the ability `target = "tile"`
(any in-range cell) and call `fx.placeTrap(fx.tx, fx.ty, "spike_trap", { amount = 18 + fx.level })`
in its effect. Anything an item **summons or places** (a summon, trap, hazard, or wall) scales off
`fx.level`, the item's upgrade level (0-based): pass an `amount` (effect magnitude), `duration`
(lifespan), or `health` and the runtime object carries it — `Trap.preview` / `Hazard.preview` quote
the scaled numbers in the tooltip. A unit reveals enemy traps by carrying a detector item
(`tags = { "detect traps" }`, `detectRadius = 2`).
See `data/traps/spike_trap.lua`, `data/traps/snare_trap.lua`, `data/items/ability/ability_spike_trap.lua`, and
`data/items/utility/utility_trap_sense.lua`.

`ctx.curse(ctx.victim, id)` is the fourth helper, and it writes to something that outlives the fight:
it sinks a **curse** into one piece of the victim's kit (`data/traps/hex_stone.lua`). See
[curses.md](curses.md).

## Add a curse

A curse is a hex on one piece of gear — the mirror of *broken*, lifted at the Cathedral rather than the
Forge. Drop a blueprint into `data/curses/<id>.lua`:

```lua
return {
    name = "Dead Weight",
    description = "-1 movement, and the piece cannot be moved, stowed, sold or taken from you.",
    binds = true,                        -- Item.isBound answers true: every refusal in the game holds
    depth = 1,                           -- shallowest floorLevel it may be ROLLED at (named casts ignore it)
    fee = 120,                           -- optional; Curse.LIFT_COST otherwise
    bonus = { movement = -1 },           -- ...and `resist`, `maxBonus`, `unarmedBonus`, `rules`,
                                         -- `traits`, `openingBoon`: the ITEM's own fields, folded
                                         -- beside the piece's own at Combat.applyUnitPassives
}
```

That is the whole of it — the registry picks it up, the fold applies it, the tooltip prints it, the
Cathedral's rite lifts it, and the save persists it. Four vectors put one on a piece: a trap's
`ctx.curse`, an ability's `fx.curse(target, id)`, `curse = "<id>"` on an **item** blueprint (born hexed),
and the Touchstone naming a find that was sealed carrying one. `tests/curse_spec.lua` holds every
blueprint to the schema. Read [curses.md](curses.md) before authoring one — in particular the section on
why the rite is free, which is the law the room is standing on.

## Add an injury

An injury is what a body carries after it has been carried off a floor — dealt by a seeded roll when
somebody goes down, and ended only at the Ward. Drop a blueprint into `data/injuries/<id>.lua`:

```lua
return {
    name = "Shattered Leg",
    description = "Shattered Leg: moves fewer spaces each turn.",
    severity = 2,                        -- where it sits in the shallowest-first order; a camp's
                                         -- field dressing and the Ward's press both set the lowest
    weight = 15,                         -- its share of the roll (the seven ship summing to 100)
    reserve = { health = 0.06 },         -- pools it seals; `mana` and `stamina` work the same way.
                                         -- IT MUST INCLUDE HEALTH, or the kind is free on some bodies
    effects = { { id = "status_shattered_leg" } },   -- what it fights under, stamped at the bell
}
```

The status it names is an ordinary blueprint (see **Add a status effect**) with two rules of its own:
`debuff = false`, because no Cure may lift an injury, and a duration far past any fight's length. Both
are asserted over the whole folder by `tests/injury_spec.lua`, so a cleansable badge fails there rather
than quietly undoing the campaign's attrition meter in play.

Everything else comes free — the registry picks the blueprint up, `Injury.stamp` writes the reserve onto
the body, `resolveOpening` stamps the badges, the body card names it, the Ward prices it and the save
persists it. Read [injuries.md](injuries.md) first, in particular the two floors: a stat cut can never
take a body below a quarter of its own base, and that is what makes stacking safe.

## Cast an ability outside a fight

Add `outOfCombat = true` to an `activeAbility`, plus a `roadEffect(ctx)` beside its `effect`:

```lua
activeAbility = {
    cost = { stat = "mana", amount = 12 },
    effect = function(fx) ... end,        -- in a fight: the full fx table
    outOfCombat = true,
    roadEffect = function(ctx)            -- on the map: heal / restore / liftCurse / say
        return ctx.heal(ctx.target, 12)
    end,
}
```

`Player.partyAbilities` sweeps the company's grids for it and the overworld Use panel lists it beside
the draughts, sharing one cursor; `kind` tells a **drink** (spends a stack, gone) from a **cast**
(spends a pool that `Player.camp` partly refills). The cast is paid through `Player.payCastCost` at the
same price it costs in a fight. Two things are deliberate:

- **The road context is four verbs, not forty.** An ability's `effect` is written against a board —
  targets, tiles, an initiative order — none of which exist out here. Faking the rest would mean stubs
  that parse, ship and do nothing, which is this codebase's worst failure shape. Widen `roadCtx` when
  something genuinely needs more; never by adding a stub.
- **The road version is usually a different spell**, and should say so. The Lesser Rite lifts a hex
  *and bursts* in a fight; on a road it lifts, because there is nobody standing there to burn.

## Add a prop (battlefield furniture)

Props are the board's own **objects**: a powder keg, a supply crate, a cairn of bones. They belong to
**no side**, are always visible, block their tile, and — unlike a trap, which waits to be stepped on —
they answer to being **hit**. The map generator scatters them off the arena's biome, and they are the
one object layer light enough to be picked up and thrown (Heave). Drop a blueprint into
`data/props/<id>.lua`:

```lua
return {
    name = "Explosive Barrel",
    description = "A keg of oil and powder. Anything that hits it sets it off.",
    sprite = "assets/props/explosive_barrel.png",
    color = { 0.62, 0.31, 0.16 }, -- fallback block colour while the art is missing
    health = 1,        -- HP; 1 means ANY blow that lands is a killing blow
    blocksMove = true, -- default true: it stands in the way
    sightCost = 0,     -- 0 = shoot over it; 1 = soft cover; 2 = a full block
    magnitude = 16,    -- its own effect power (a placing ability overrides via prop.amount)
    radius = 1,
    tags = { "prop", "explosive", "flammable" },
    -- WHICH BIOMES field this prop, and how heavily. No `biomes` table = everywhere at weight 1;
    -- with one, it appears only where it is listed. This table is the whole of "a biome's props".
    biomes = { castle = 3, underworld = 3, forest = 1 },
    -- ctx = { combat, prop, source, amount, power } + bound helpers (damage / damageProp /
    -- applyStatus / unitsNear / propsNear). `ctx.power` is the scaled magnitude.
    onDestroy = function(ctx)
        for _, u in ipairs(ctx.unitsNear(ctx.prop.x, ctx.prop.y, 1)) do
            if u.alive then ctx.damage(u, ctx.power, { "fire", "impact" }) end
        end
        -- Chaining is just hurting the neighbours: a prop is marked dead before its onDestroy runs,
        -- so two kegs setting each other off terminates on its own.
        for _, p in ipairs(ctx.propsNear(ctx.prop.x, ctx.prop.y, 1)) do
            if p ~= ctx.prop then ctx.damageProp(p, ctx.power) end
        end
    end,
    -- onDamaged = function(ctx) end,     -- every blow that lands; ctx.amount is what it took
}
```

**Adding a prop to a biome is a line in the prop's `biomes` table** — never a branch in the
generator. `Arena.generateLayout` rolls `Prop.SCATTER_MIN..MAX` picks from that weighted pool, places
them on the neutral middle band (never on a spawn or a tile something already holds), and carries them
as `layout.props`; `Combat.new` stands them up. A curated arena authors its own with a `props` list
(`{ { id = "prop_explosive_barrel", x = 4, y = 5 }, ... }`), and `Arena.serialize` writes a generated
board's props back out so a lucky arrangement can be captured and hand-edited.

Get one onto the field mid-battle with a tile-target ability calling
`fx.placeProp(fx.tx, fx.ty, "prop_explosive_barrel", { amount = 16 + 2 * fx.level })` — see
`data/items/ability/ability_powder_keg.lua`. **Prefer placing an existing prop over inventing a new
one**: everything the player already knows about barrels stays true of the one an alchemist rolls out,
and none of it has to be re-taught.

Three behaviours come free once a prop has HP and an `onDestroy`, with nothing written to enable them:
striking it (`Combat.strikeProp`, the same click that breaks a wall), **shoving a body into it**
(`Combat.knockback`'s collision damages what it hit), and **heaving it** (`Combat.hurlObject` damages
both ends of a stopped throw). A one-HP keg therefore bursts on any of the three.
See `data/props/prop_explosive_barrel.lua` and `data/props/prop_crate.lua`.

## Stackable consumables

Only **consumable** items stack: a bundle of the same consumable shares a single inventory slot
with a running `quantity` (its "limited number of uses"), while every other type stays
one-per-slot. Adding a duplicate consumable (`Character.addItem`) merges it into the existing
stack up to a per-slot cap — `Item.DEFAULT_MAX_STACK` (9), overridable per blueprint with a
`maxStack` field — and only the overflow claims a new slot. A consuming use
(`activeAbility.consumesItem`) decrements the stack, floored at 0. `startingItems` is a **positional
3×3 grid** (row-major; cell `i` holds entry `i`; `false`/`nil` is an empty cell), so a stack is
authored as a `{ id, count }` cell rather than by repeating the id (or built at runtime via
`Item.instantiate(id, quantity)`):

```lua
startingItems = {
    { "healing_potion", 3 }, false, false, -- a x3 potion stack in cell 1
    false,                   false, false,
    false,                   false, false,
}
```

A spent stack **keeps its (now empty) slot** rather than vanishing: `Combat.isDepleted(item)`
reports quantity 0 and gates activation (`Combat.useItem` refuses, the slot greys out with an
`x0` badge, and it can't be armed) until it's restocked — `Character.addItem` merges a fresh
stack back into the empty slot to re-enable it. The item grid draws an `xN` badge on a stack and
the hover tooltip shows its remaining `Quantity`. See `models/item.lua`
(`Item.isStackable` / `Item.maxStack`), `models/combat.lua` (`Combat.isDepleted`), and
`tests/stacking_spec.lua`.

## Add a summon ability

A summon ability puts any `data/characters/` blueprint on the field as a real unit: it joins the
turn order, obeys whoever called it, and carries its own items. Use `target = "tile"` (the clicked
cell arrives as `fx.tx` / `fx.ty`) and call `fx.summon` in the effect:

```lua
activeAbility = {
    name = "Summon Wolf",
    target = "tile", range = 1, speed = 6,
    reserve = { stat = "mana", percent = 0.25 }, -- see below
    effect = function(fx)
        fx.summon("wolf_grunt", fx.tx, fx.ty, {
            scaling = { health = 2, damage = 0.5 }, -- stat = base + amount * factor
            amount = 10 + fx.level,       -- scales off the item's upgrade level (base 10, +1 per level)
            -- duration = 24,              -- ticks before it fades; omit = stands until slain
            -- stats   = { health = 60 },  -- flat overrides of the blueprint's stats
            -- items   = { "fangs" },      -- replaces its startingItems entirely
            -- control = "none",           -- default: inherit the summoner's controller
            -- fragile = true,             -- any hit at all is lethal
        })
    end,
}
```

`fx.copy(x, y, opts)` summons a duplicate of the **caster** instead — its current stats, injuries and
all, plus a fresh copy of its grid. Mark an item `noCopy = true` to keep it out of the duplicate
(otherwise a doppelganger carries the doppelganger ability and summons itself). See
`data/items/ability/ability_summon_wolf.lua` and `ability_doppelganger.lua`.

**One summon per item.** Whatever `fx.summon` / `fx.copy` puts on the field is stamped onto the item
that called it (`Combat.activeSummon`), and the ability **cannot be cast again while that creature
lives** — it is grayed out with an "Active" badge, the tooltip names what's holding it, and the AI
won't pick it either. Nothing has to be declared for this; it applies to every summon ability. The
claim clears the moment the creature falls (or is dismissed with its summoner), and never carries
into the next battle. `Combat.itemBlockReason` returns `kind = "active"` while it stands.

**Duration** is optional. `duration = 24` gives the creature 24 *ticks* — the same currency a status
or a hazard is measured in, counted down by `Combat.rebase` — after which it fades on its own,
releasing its reservation and freeing the ability. Omit it and the summon is indefinite: it stands
until something kills it, or until its summoner falls. That is the whole difference between Summon
Wolf (a permanent body, limited only by the mana it locks away) and Summon Fire Elemental (a burst
of pressure on a timer). The card counts a timed summon down in its badge; the tooltip quotes
`Duration` as a number, or "Until slain" for an indefinite one.

Both endings run through `Combat.dismiss`, which takes a summon off the field *without* it having
died: it logs a fade rather than a defeat, dismisses anything that summon was itself sustaining, and
releases its reservations.

**Reservation.** `reserve = { stat, percent }` commits a share of the pool's *maximum* for as long
as the summoned creature lives. A reservation is both a price and a lock: the amount is **spent out
of `current` on the cast** — so the cast is refused unless the caster actually holds it — and the
pool's *ceiling* drops by the same amount, so what was spent cannot be regenerated back while the
creature stands. It never lowers `max`, so reserving life genuinely leaves you with less life to
lose while `%-of-max` modifiers stay honest. An ability that both `cost`s and `reserve`s the same
pool must afford the two together (the cost is paid first). When the summon dies — or its summoner
does — the reservation is released, restoring the ceiling but **not** refunding what was spent. The
bond runs the other way too: **a dead summoner's creatures vanish with it**, which is what lets
`killAll` still resolve.

A reservation is deliberately *not* scaled by a cost-reducing status: Haste halves `ab.cost`
(`Combat.abilityCost`) but never `ab.reserve` (`Combat.abilityReserve`).

## Knockback and pull

Both are generic (`Combat.knockback` / `Combat.pull`), reachable from any effect. Forced movement
costs the target no turn and no movement, but triggers every trap and hazard it is dragged across.

```lua
effect = function(fx)
    fx.damage(fx.target)
    fx.knockback(fx.target, 2, { amount = fx.amount }) -- 2 tiles, straight back from the caster
end
```

A knockback stopped by the board edge, impassable terrain, or another unit deals `amount` as impact
damage to **everyone involved** — the shoved unit and whatever it slammed into. Direction resolves
to the dominant axis (ties break toward x), matching the 4-directional grid.

A knockback stopped by a **wall or a prop** hurts that object in its own currency, which is how
shoving a foe into a powder keg sets the keg off with nothing written to say so.

A body wearing a status with `blocksForcedMove` (**Root** — `Status.blocksForcedMove`) is not moved by
any of this: no shove, throw, drag or charge budges it. It is *not* a collision, so nothing takes
impact damage and no shove rider fires — the blow that carried the knockback still lands in full, and
only the displacement is refused. `Combat.knockbackTile`, the resting-tile preview, agrees, so a
counter is never promised from a tile the target will not be standing on.

`fx.pull(fx.target)` is the inverse: it drags a unit toward the caster until adjacent, re-aiming
each step, and needs a clear line of sight. See `data/items/weapon/mace.lua`,
`data/items/ability/ability_push.lua`, and `ability_pull.lua`.

### Throwing objects

`Combat.hurlObject` is the object-layer twin of knockback: it throws a **prop or a visible trap** the
same way, down the same lane, with the same "a stopped throw hurts both ends" rule. Reach it from an
effect with the pair `fx.objectAt` / `fx.hurl`, and prefer a body when there is one:

```lua
effect = function(fx)
    local body = fx.unitAt(fx.tx, fx.ty)
    if body then return fx.knockback(body, 3, { amount = fx.amount }) end
    local obj, kind = fx.objectAt(fx.tx, fx.ty) -- a prop, or a trap THIS side has detected
    if obj then fx.hurl(obj, kind, 3, { amount = fx.amount }) end
end
```

`fx.objectAt` is scoped to the actor's side, so a throw can never turn up a trap that side has not
found. Note that **banners need no special case**: a planted banner is a real (if immobile) unit, so
the `fx.unitAt` branch already grabs it — and the 3x3 ground it holds open travels with it
(`Hazard.carry`, called from `Combat.enterTile` for any displaced owner). See
`data/items/ability/ability_heave.lua`.

**Aim the landing (a two-stage throw).** The example above flings its load *straight away from the
thrower*. Set `activeAbility.throw = true` (`Item.isThrow`) and the ability instead aims **twice**: the
battle UI first grabs the adjacent target, then lets the player pick a landing along one of the 4
cardinal lines out to `throwRange` (default 3) — the lane is straight, and `signDominant` makes shoves
4-directional. The chosen tile arrives as `fx.dest`, which you pass
straight through — `fx.knockback(body, throwRange, { amount = fx.amount, dest = fx.dest })` (and the
`fx.hurl` twin). `Combat.knockback` / `Combat.hurlObject` read `opts.dest` to aim the lane toward it and
cap the travel at that tile, so the same "a stopped throw slams both ends" rule still lands a keg in a
wall or a body into a foe. With **no** `dest` (an AI cast, a legacy caller) it falls back to the plain
away-from-thrower throw — which is what the Demon Champion's Bomblet lob still does. Heave is the one
that ships today.

## The stash, and stealing into it

`player.stash` is an unbounded list of every item nobody is carrying (`Player.addToStash` /
`Player.takeFromStash`); seed it from `data/player.lua`'s `startingStash`. The Party screen
(`ui/panels/party.lua`) shows it as a grid (`ui/pool_grid.lua`) beside each member's 3×3 grid and
moves items either way — or, at a vendor, swaps that pool for the shop's Store.

`fx.steal(fx.target)` lifts one item off a unit. Two blueprint flags shape what a thief finds:

- `noSteal = true` — never taken (a beast's fangs, an elemental's flame fists).
- `stealPriority = N` — the highest is always taken first, ties broken at random (default 0). This
  is how `data/items/utility/utility_decoy.lua` makes itself the obvious thing to grab.

If the thief's own grid is full, a party thief pockets the item into the stash (`combat.stash`,
pointed at `player.stash` by `states/battle.lua`); an enemy thief simply destroys it. See
`data/items/ability/ability_pickpocket.lua` and `tests/steal_spec.lua`.

## Abilities that lie to the combat log

Set `silent = true` on an ability to suppress its default `"X uses Y."` line, then write your own
with `fx.log(kind, text)`. The Decoy uses this to report a plain move, so nothing in the log gives
the trick away. A status can do the same with `hideLog = true` — Invisible would otherwise announce
itself the moment the Decoy grants it. See `data/items/utility/utility_decoy.lua` and
`data/status/status_invisible.lua`.

Note that **any new `fx` helper must be added to all three `fx` tables** in `models/combat.lua`
(`Combat.useItem`, plus the dry runs in `Combat.previewAbility` and `Combat.abilityOutput`). The
dry runs are `pcall`-guarded, so a missing helper doesn't error — it silently blanks the tooltips.

## Tests

Add a `tests/<area>_spec.lua` returning `{ name, fn }` cases; it is auto-discovered. Test the
data/model layer (discovery, filtering, immutability) — not `love.graphics`. Run with
`& "E:\LOVE\lovec.exe" . test`. See `tests/hub_spec.lua`.

### Fixtures

Don't hand-roll a board. `tests/support/fixture.lua` builds the two things a combat case needs:

```lua
local Fixture = require("tests.support.fixture")

local hero = Fixture.unit("character_rowan", 2, 2,
    { isolate = "bare", items = { "weapon_iron_sword" }, stats = { damage = 0 } })
local foe  = Fixture.unit("character_bandit", 2, 3, { stats = { defense = 0, health = 100 } })
local c    = Fixture.combat(Fixture.new(8, 8), hero, foe)
local ok, res = Fixture.strike(c, hero, foe, "weapon_iron_sword")
```

`Fixture.new(cols, rows, opts)` takes `objective`, `seed`, `traps`, and a `tiles` list of
`{ x, y, ... }` patches for walls, cover, and field bonuses.

**Pick an isolation level deliberately** — it decides what your numbers mean:

| `isolate` | What it leaves | Use when |
| --- | --- | --- |
| `"none"` (default) | the character exactly as authored | the test is *about* a blueprint |
| `"mechanics"` | traits and bound signature relics stripped | the test is about the engine |
| `"bare"` | the whole 3×3 grid emptied | the item under test is the variable |

### Assert the rule, read the magnitude

A test that bakes in a balance number turns red every time somebody retunes the data, which trains
everyone to ignore it. Read each term off the blueprint instead — then the expectation moves with
the rebalance, and only a change to the *arithmetic* fails:

```lua
-- No: breaks when the sword's power curve moves.
assert(res.damageDealt == 14)

-- Yes: states the formula, survives any retune.
local expected = Combat.abilityMagnitude(sword.activeAbility)
    + hero.char.stats.damage - foe.char.stats.defense
assert(res.damageDealt == expected)
```

Where a case depends on a premise (armour that outweighs a strike, a pool that can hold a whole
flask), assert the premise too — otherwise a rebalance can leave the test passing while it quietly
stops testing anything.

Design invariants are the deliberate exception: `tests/tutorial_spec.lua` *should* fail when a
rebalance breaks the prologue's choreography. That is the test working.

### Item coverage

Two layers, and they do different jobs.

**`tests/item_contract_spec.lua`** sweeps *every* item and asserts the universal contract — you get
this for free the moment your item exists:

- it builds at level 0 and at `Item.MAX_LEVEL`, and every per-level row has all 11 entries
  (a short row doesn't error — `Item.resolveLevel` clamps, so the curve silently stops climbing)
- previewing it never changes the board (aim preview *and* inventory hover)
- firing it never raises, never drives a unit outside `[0, max]` health, and either works or is
  refused with a reason string
- a declared `cost` is enforced — it cannot be cast one short of it
- passive `bonus`/`resist`/`traits`/`maxBonus` fold onto a holder without error

**`tests/item_coverage_spec.lua`** ratchets *bespoke* coverage: a new item must be named by some
spec, or the build goes red. The backlog is grandfathered in `tests/support/untested_items.lua` and
only ever shrinks — write a case naming the id, then delete its line.

Naming an id is a low bar on purpose (it can't tell a real case from an id in a spawn list). It
exists to put you in the spec file, where writing the real assertion is the obvious next move. The
sweep proves your item doesn't crash; only a case of its own proves it does what it's *for*.

## Adding a ground (a biome)

**A ground is a look, not a shape.** There was a `models/layouts/` folder here — eight carve algorithms,
one per biome, each turning a rectangle into that ground's own country — and adding a ground meant
writing a ninth. It is gone: a floor is a grid of places with one shape
(see [docs/overworld.md](overworld.md)). What a biome names now is the tileset the floor is painted in
and the arenas a fight on it rolls.

1. `data/biomes/<id>.lua` — a `tileset` and whatever the arena pool reads.
2. `data/tilesets/<id>.lua` for the art.

### Reskinning a tile for one ground

A tileset entry may go further than a colour. Per type it may also carry:

| field | what it changes |
|---|---|
| `color` / `index` | the flat fallback tone, and the sheet cell |
| `skin` | which **mark** is drawn on it — a key in `TerrainArt.SKINS` ([ui/terrain_art.lua](../ui/terrain_art.lua)) |
| `name` / `desc` | what the **tile tooltip** calls it |

It may change none of a tile's **rules** — not its cost, its walkability or its sight. Those belong to
`Terrain.TYPES` and are merged in over the top, so a solid a flier clears on one ground clears on every
ground. `tests/terrain_art_spec.lua` enforces both halves: a `skin` naming a mark that does not exist
fails, a mark no tileset asks for fails, and a tileset entry that tries to re-price a tile fails.

The shipped case is `mountain`, the board's impassable sight-blocking solid. In open country it is a
rock face and draws a peak. Inside a fortress or an arena the same tile is a piece of *building*, so
`data/tilesets/castle.lua` calls it a **Rampart** and `data/tilesets/colosseum.lua` a **Pillar**, and
both draw set masonry. Neither is called a "wall": [models/wall.lua](../models/wall.lua) walls are a
different thing wearing that word — conjured, destructible, and the one blocker flight does *not* open.
3. Measure, do not eyeball: `& "E:\LOVE\lovec.exe" . board-report 20 biome=<id>` for the numbers and
   `. board-render <id> [seed]` for the shape.

`tests/biome_spec.lua` asserts that a new biome draws the **same** silhouette as every other on a given
seed and different art. A biome that laid its own geometry would fail there, which is deliberate: that is
the layouts trying to come back.

**If a floor ever needs a shape of its own again**, the lever is `Overworld.BLOCK_SHARE` and the pass
that reads it (`Overworld:hollow`), not a per-biome carve. Two rules that outlived the layouts and would
apply to any successor:

- a room carved over a dead end **deletes** the dead end, and a dead end is what a boon sits on;
- a shape that has to be repaired for connectivity afterwards is usually made wrong — connect it by
  construction instead. `hollow` refuses a block that strands a place, which is that rule paid for
  outright rather than argued.

Add the ground's walkability fingerprint to `tests/terrain_spec.lua` so a later refactor is provably a
no-op.
