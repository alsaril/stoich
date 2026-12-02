# Plan: Gleba, with freshness worked out from time

Status: **built in 0.6.0** (2026-12-02), phases 1 to 5; phase 6 is not (nobody asked). "As
built" at the end says where the code differs from this plan. Proposed 2026-12-02, after a
second pass over `docs/plan-gleba-spoilage.md`: it replaces phases 2 to 6 of that plan; its
phases 0 (check the mechanics) and 1 (biochamber fuel, agricultural towers) stand as written.
The two prototypes quoted below ran on the real `scripts/solver.lua`, `scripts/lp.lua` and
`scripts/linalg.lua` (outside the repo).

## In short

The first plan types spoilage in as percentages in four places and lets the linear program decide
what spoils. This one takes **one input: how long an item waits in a block, in seconds**, which a
capture can measure, and works the rest out exactly:

- freshness of every item, by a second linear system on the plan's own graph (same `linalg.rref`);
- the packs a lab needs for its research (the one rate freshness changes);
- which wait costs how much, and where an item can't make it at all.

What spoils is never a variable of the program. A surplus spoils through a void row, as a surplus
goes today.

## What is wrong with the first plan

### 1. `spoils (X)` plan units make a decision out of something that isn't one

Phase 2 adds a unit `spoils (X)` (−1 X, +1 spoil result, rate free) for each item that spoils.
Tried on a Gleba plan of nine factories (farms, mash, jelly, bioflux, nutrients from bioflux and
from spoilage, eggs, science; a sink of 1 science/s):

| Plan | Equations | Free columns |
| --- | --- | --- |
| today's model, nutrients from bioflux | EXACT | 0 |
| with a spoil unit per spoilable item | NEEDS_SPLIT, "split on spoilage" | 7 |
| … and a void for spoilage | NEEDS_SPLIT | 8 |
| … and nutrients from spoilage (split 80/20) | NEEDS_SPLIT | 7 |

So no Gleba plan is ever settled by the equations again: every balance goes through the program
(the first plan knows: the units go in the `boundary` list), and the tiers of quality multiply the
units.

Worse is what the program then answers. With 20% of the nutrients asked from spoilage, something
must spoil, and the program picks it (spoil units "cost like a factory", 0.001):

| The same plan | The program's answer |
| --- | --- |
| blocks as captured | yumako 0.56/s, jellynut 1.19/s, jelly 11.59/s spoil |
| the Mash block captured ten times larger | yumako 2.35/s, jellynut 0.22/s, mash 10.76/s spoil |

The item that spoils follows the size someone captured a block at (a copy's cost), and raw fruit
"spoils" in exactly the amount that leaves no seed to void. The plan would show these as "Jelly:
695/min spoils". In the game nothing chooses what spoils: items spoil where they wait. Where the
player wants spoilage, they build a block that lets one item spoil, at a rate they can see.

### 2. Four typed numbers for one quantity

Freshness at the lab (phase 3), loss per factory output (4), loss per sink row (6) are typed, and
the freshness a capture reads (5) is shown and never used. All four come from one thing: time
waited. Typed apart, they can disagree, and none can be planned before the block is built.

### 3. A loss on the way between planets is the wrong quantity

On a trip of t seconds nothing is lost until everything is: each item arrives t ÷ spoil time less
fresh. `rate ÷ (1 − ℓ)` is right for science packs only because research is linear in freshness;
for bioflux it asks for more bioflux than is used.

### 4. An open question that is answered

"Do belts expose their items' freshness?" Yes (runtime API 2.1.26):
`LuaTransportLine.get_detailed_contents()` gives each item's `stack`, a `LuaItemStack` with
`spoil_percent` and `spoil_tick`. Checked in the game (2.1.25): an item put on a belt at 30%
spoiled reads 50% after a fifth of its spoil time, and its spoil result after that.

## The model: time in, freshness out

Three rules of the game make the average freshness of a flow exact to work out. All three are
measured in the game (2.1.25, `test-world/run_headless.sh mechanics`; the numbers are in
`plan-gleba-spoilage.md`, "Checked in the game"):

1. An item of spoil time T loses 1 ÷ T of its freshness a second, wherever it is: in a chest, a
   machine's slots, an inserter's hand, on a belt.
2. Stacks that merge take the average freshness by count: the sum over the items stays.
3. A product starts at the average freshness of its ingredients that spoil, by count (9 fresh
   and 1 at 20% make 92%; what doesn't spoil is left out), as a fraction, whatever the two spoil
   times. From that the recipe takes:
   - the craft's own time ÷ the product's spoil time: the product ages from the start of the
     craft at its own rate (a 40 s craft of an item that spoils in 120 s comes out 33% spoiled;
     the ingredient's spoil time plays no part);
   - `ItemProduct.percent_spoiled`, added to what the ingredients had lost (not instead of it);
   - with `reset_freshness_on_craft` or `always_fresh` the product is fresh when the craft
     ends, whatever went in and however long it took.

   A product that would come out past 0% comes out as its spoil result.

From 1 and 2, for an item X in any block in a steady state, with N of it held and nothing lost:

```
freshness out = freshness in − h ÷ T        h = N ÷ flow of X (seconds held, Little's law)
```

Whatever the logistics: a belt in order, a chest that averages, a mix. With a loss, the same sum
holds for what is left (`out × freshness out = in × freshness in − N ÷ T`). Rule 3 keeps it
linear through recipes: a line adds a constant per product (its craft time ÷ the product's spoil
time, plus `percent_spoiled`), known from the recipe and the machine's speed.

**N is the stock that moves.** Measured: with every item passing through, stock ÷ flow gives the
game's freshness within 0.1 point (belts of 5 and 20 tiles, a chest of one stack, a chest whose
level swings). Stock that stays put is not part of it. A chest hands out its last stack and
refills it, so a full chest of four stacks has three that never move; three items lie at the end
of a belt past the inserter's reach. For one spoil time after a block starts they read as stock
(stock ÷ flow said 45.6% spoiled, the game 12.2%); then they are spoilage that lies there for
good and the count is right again. So a capture doesn't divide stock by flow when it can do
better: it reads the freshness of the item where it is used (the input stacks of the machines
that take it) and where it is made (their output stacks), and stores the difference × T as the
seconds held. Stock ÷ flow is what a typed hold means, and the fallback for a block that has
nothing in its slots. Spoilage lying in a block's chests and on its belts is shown as what it
is: stock that died there. And a lab uses packs in proportion to their freshness (50% fresh, half the
research), so the average is exactly what the plan needs.

**Inputs**

| Input | Where | From |
| --- | --- | --- |
| **held**, seconds, per spoilable item | a factory | a capture: items of X in the block ÷ its flow of X; typed for a factory without a build; default 0 |
| **on the way**, seconds | a sink row (what leaves for another planet, or for the labs) | typed |
| **arrives at**, % | an import row | typed (the other plan shows it) |
| spoil time by quality, spoil result, what a recipe makes fresh | — | prototypes |

**Worked out**

- The freshness of each spoilable item as its makers send it out: one unknown per item, one
  equation each (the makers' shares × what each makes of its inputs' freshness and its holds),
  solved by `linalg.rref`. Loops (eggs from eggs) are part of the system.
- **Lab rows.** A sink row of an item whose use follows freshness (not
  `lab_ignores_spoil_percent`) is typed as research; its flow is rate ÷ freshness at the lab.
- **What costs freshness.** The system is linear, so each hold has its share of the loss:
  the "why" of `docs/solver.md`.
- **Can't make it.** An item that reaches a recipe at 0% or less spoils before use: a problem row
  naming the block, the item and the seconds over. Never averaged away.

The prototype, on the plan above (nutrients from bioflux only) with plausible holds; the science
takes 300 s to the labs:

```
item                          spoils in   leaves its maker at
yumako                          3600 s     99.4%
yumako mash                      180 s     95.6%
jelly                            240 s     96.2%
bioflux                         7200 s     83.1%
pentapod egg                     900 s     96.7%
agricultural science pack       3600 s     85.4%     at the labs 77.0%: 1.298 packs per research

what costs freshness at the lab (points):
   8.3  the way to the labs 300 s
   3.9  Bioflux holds yumako mash 25 s
   3.3  Science holds pentapod egg 60 s
   2.3  Bioflux holds jelly 25 s
   1.7  Eggs holds pentapod egg 30 s
   …
copies needed for 1 research/s: Mash 1.250 with fresh packs, 1.623 with packs as they arrive
```

Mash held 200 s in the bioflux block (it spoils in 180) reads "reaches the recipe at −16%: spoils
before use". Whether several ingredients average by count or by kind moved the result by 0.1 point
(85.4% against 85.5%). The game averages by count. The prototype had no craft times: they add
little here (the science pack's craft is 2 s of its 3600; nutrients from spoilage come out at
50.3%, not 50%).

**Order of work.** The freshness needs who makes how much of an item (the shares), the lab rows
need the freshness. Where an item has one maker or a split, the shares don't depend on the rates:
freshness first, then the balance. Otherwise: balance with the last freshness, work the freshness
out, and balance again only if a lab row's freshness moved (three rounds at most, counted, the
same on every peer). A plan with nothing that spoils has no system at all.

## Loss

A block that works loses nothing: the first plan's premise, kept. So there is no loss to type by
default, and no free variable.

- **A surplus spoils.** What the plan has left over of an item goes to a void row, as today. A void
  row of an item that spoils says **spoils** and makes its spoil result (spoilage must then go
  somewhere: nutrients, a heating tower's void). A row can be marked **burnt** instead (no result).
  No new kind of unit, nothing free unless the player adds the row; the fixes offer "let it spoil".
  A spoil-to-trigger item (eggs) gets a warning, no result.
  - `plan.units`: the void unit's flow is `{ X = −1, result = +1 }`.
  - `plan_lp`: for the two closing rules it is a void of X; its result counts as made. A factory
    whose whole output goes to a row whose result is used isn't "only to void" (rule 1).
- **Spoiling on purpose** (bacteria into ore) is a `spoil` line in a factory, as in the first
  plan: one for one, same quality, its machine a chest (items held = rate × spoil time).
- **A loss the player knows of** (a block that loses by design: a belt that runs past its users to
  a burner) stays the first plan's phase 4, a share per factory and output. Last, and only if
  asked for: with holds and slack shown, it is rarely the number missing.
- **An upper bound for free** (shown, not used): what is built beyond need
  (`copies − needed`) × a spoilable output is what spoils when a block doesn't stop as its output
  backs up. "Farms are built for 140 fruit/min, the plan uses 100: up to 40/min spoils."

## Phases

### 0 and 1: as in the first plan

Phase 0 is done (2026-12-02, `test-world/run_headless.sh mechanics`). What this plan had added
to its checks, and the answers:

- the ingredient average: by count, over the ingredients that spoil;
- a craft's own time does age the product, at the product's rate (rule 3);
- stock ÷ flow gives the freshness drop the game shows, for the stock that moves ("N is the
  stock that moves" above);
- `force.get_item_production_statistics` don't count spoiling: neither the item as used nor
  its spoil result as made. "Planned against actual" can't take a loss from them; what a block
  lost shows as spoilage lying in it.

API names, read from the 2.1.26 docs: `LuaItemPrototype.get_spoil_ticks(quality)` (0: doesn't
spoil), `spoil_result`, `spoil_to_trigger_result`, `quality_affects_spoil_ticks`,
`lab_ignores_spoil_percent`, `fuel_value`, `fuel_categories`, `burnt_result`, `plant_result`;
`LuaItemStack.spoil_percent`, `spoil_tick`; `ItemProduct.percent_spoiled`, `always_fresh`,
`reset_freshness_on_craft`; `LuaRecipePrototype.trash`; `LuaEntityPrototype.burner_prototype`
(`effectivity`, `fuel_categories`), `get_max_energy_usage(quality)`, `growth_ticks` (plants),
`growth_grid_tile_size`, `agricultural_tower_radius`, `accepted_seeds` (towers), `lab_inputs`,
`science_pack_drain_rate_percent`. `LuaInventory.get_contents()` has no freshness: read the stacks.

### 2. Spoiling: a line in a factory, a void row in the plan

The `spoil` line as in the first plan. Void rows that spoil, as under Loss. Tests: a bacteria block
makes ore and counts its chests; a surplus of mash spoils into spoilage that feeds nutrients; the
plan above stays EXACT; rule 1 keeps bacteria cultivation running.

### 3. Freshness (pure, offline)

- `scripts/freshness.lua`: no game API. Spoil data comes in as plain tables
  (`{ [key] = seconds }`), so the fake game only needs a few numbers.
- Lines keep what their recipe says of each product (`fresh = { [key] = "always" | percent }`),
  read at capture or in Add recipe, like `variants` and `config`.
- `plan.balance_factory` adds `result.fresh`: each spoilable output's freshness as a constant
  plus a weight per spoilable input (the factory's own small system), from its lines and
  `f.holds = { [key] = seconds }`.
- `plan.solve`: the plan's system, `r.fresh = { [key] = freshness }`, lab rows, the problem row.
- Shown: a freshness column in the editor's Inputs and Outputs (with **held**, typed) and in
  Statistics; "what costs freshness" in the item's tooltip.

### 4. Capture reads the holds

- Stock: the spoilable items in the area's machines (input, output), inserter hands, belts
  (`get_item_count` on transport lines) and chests, found by `event.area`: the tool's filter stays
  as it is. `held = stock ÷ the factory's flow of the item`, with the tick it was read.
- Freshness read where items are used (`spoil_percent` of the stacks in input slots): shown next to
  the plan's ("planned 82%, here 61%"). A gap is time before the block that no capture saw; a
  button adds it to the block's hold. This is the first plan's phase 5, used.
- A snapshot: a block that just started reads differently. Recapture reads again.

### 5. Between planets

A sink row's **on the way** and an import row's **arrives at**. The sink row shows the freshness on
arrival, which is the number to type on the other plan. Plans still don't interact.

### 6. A typed loss per factory output

The first plan's phase 4, if players ask for it.

## Data

- Factory: `holds`, `stock = { tick, items }` (as captured). Line: `fresh`; kind `spoil`.
- Sink row: `lab` (typed as research), `transit`; import row: `fresh`; void row: `burnt`.
- Results: `f.result.fresh`, plan `r.fresh`.
- Strings: format 3 (older ones read as now: no holds, everything fresh).

## What it doesn't do

- **Averages only.** A block whose average is fine can lose the oldest of a flow that mixes (a
  belt going round, machines fed unevenly). The slack (freshness × spoil time left at each use) says
  how near that is; it doesn't say how much is lost.
- **A block below capacity holds longer.** The stock stays while the flow drops, so the hold is
  `held × built ÷ needed` where a block backs up. That makes the freshness depend on the rates
  everywhere (the rounds above then always run). Open: start with the hold as captured and a note
  on blocks far below capacity.
- **A snapshot.** Stock and freshness are read at one tick.
- **A block that already loses.** The stock counts only what hasn't spoiled; the hold then
  understates. The freshness read at its inputs shows it.

## Tests

- Offline: a chain's freshness against the hand calculation above; a loop; two makers with a split;
  an item at 0%; a lab row's flow and the copies it changes; quality (spoil time by tier); a plan
  without spoilables is untouched (snapshots unchanged); strings keep holds.
- In the game: phase 0's block; a captured Gleba chain's planned freshness at its labs against the
  packs' own.
- The whole suite: `cd stoich && lua tests/run.lua`.

## Open questions

- Holds per item and factory, or per line? Per factory is one number per item in the editor; a
  capture can give per line later.
- A lab row: a flag on a sink row, or labs captured as a sink (`docs/review-0.5.2.md`, Features)?
  The second gives the research rate from the labs themselves.
- Should a void row of a spoilable item default to **spoils** or **burnt**? Spoils is what
  happens when nothing is built for it.

## As built (0.6.0)

What is left is in `ROADMAP.md`; how it works is in `docs/solver.md`, "Freshness".

- **A line doesn't keep `fresh`.** What a recipe says of its products (fresh whatever goes in,
  a share spoiled on top, the ingredients that count, the craft's time) is read from the
  prototypes at each balance (`scanner.line_fresh`), so plans from before 0.6 and recipes a
  mod changed need nothing. A custom line averages all its inputs.
- **A lab row is the default, not a flag to set.** A sink's row of a science pack that spoils
  (a lab input the labs don't ignore the freshness of) is research unless the row says
  `lab = false`.
- **Two rounds, not "freshness first".** The plan balances, works the freshness out and
  balances again when a lab row's packs moved; with one maker per item the second is the last.
- **Holds from a capture come from the stacks at the machines' inputs**, not from the output
  stacks: an item starts as fresh as rule 3 makes it of its ingredients as read, and is read
  again where it is used. Output stacks have waited already (in the game's check, mash lay
  in the first chamber's output at 67%). Stock ÷ flow is for what only comes in or goes out.
- **"Planned 82%, here 61%"** is the Fresh cell's tooltip, and a **+** next to it that adds
  the seconds that explain the difference to the hold.
- **Void rows default to spoils**; rows from before are Burnt. A row whose item only hatches
  (eggs) has a warning and no result.
- **A problem is named where it happens**: not for what is made of the spoiled item, nor in
  the factories it reaches spoiled.
- **Not built:** the upper bound "what is built beyond need spoils"; spoilage lying in a
  block shown as stock that died; the slack per use.
- **In the game** (`run_headless.sh capture`): a chain of two biochambers, Stoich's freshness
  of the mash where it is used 57.7% against the stacks' 57.0%, of the nutrients as made
  57.0% against 56.0%. The recipes that make a product fresh whatever goes in: captive biter
  spawner, both bacteria cultivations, fish breeding, pentapod egg; nutrients from spoilage
  come half spoiled; every ingredient's `spoil_weight` is 1.
