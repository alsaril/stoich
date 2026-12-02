# Plan: Gleba and spoilage

Status: phases 0 and 1 are built (0.6.0); phases 2 to 6 were replaced by
`docs/plan-gleba-freshness.md`, which is built too. Kept for the mechanics measured in the game
("Checked in the game") and for why the first design was dropped. Written 2026-12-02 from a
design discussion after the 0.5.2 review.

## Why

Gleba plans can't be made today. The README lists what is missing: spoilage, burner fuel of
crafting machines (biochambers burn nutrients), agricultural towers. Without them a Gleba plan
is wrong before anything spoils.

## The model

Spoilage is not random: each item has an age and spoils exactly at its spoil time. What a block
loses depends on how long items wait in its logistics, which the plan can't see. So:

- **A block that works** loses (close to) nothing in transit. What the plan has left over of an
  item that spoils, spoils: it doesn't vanish, it becomes its spoil result, which must go
  somewhere.
- **Spoiling on purpose** (bacteria into ore) is a conversion with a rate, like a recipe.
- **Freshness** is a number per item, read from a built block, not estimated. It changes a rate
  in one place: a lab uses agricultural science faster when it is less fresh.
- **Loss in transit** is a number the player owns: typed or slid per factory, with what it costs
  shown. Buffers and rocket trips are where it matters.

The plan never estimates how long items wait.

## Mechanics this relies on

From the official wiki (Spoilage mechanics). Checked in the game since (phase 0, "Checked in
the game" below): they hold, with what the wiki leaves out answered there.

- Stacks that merge average their freshness, weighted by count (10 at 50% + 1 at 100% = 54.5%).
- A product from one spoilable ingredient takes its freshness; from several, "the average" (by
  count or by item?). Catalytic recipes (bacteria cultivation) make fresh products; nutrients from
  spoilage come out 50% fresh; recycling a non-spoilable into a spoilable gives 100%.
- Items spoil in chests, machine inputs and outputs, inserter hands (belts: presumably, not stated).
  An item consumed to start a craft can't spoil.
- Spoil time grows 30% per quality level; the spoil result keeps the quality.
- A partly spoiled agricultural science pack is used up faster for the same research: 50% fresh
  gives half the research.
- Freshness doesn't change fuel value.
- Spoil to trigger: a pentapod egg spawns a wriggler, a biter egg a biter (no item result).
- Buffer: n items with spoil time t spoil n/t a second on average (Little's law).

Spoil times (wiki, normal quality): bacteria 60 s, yumako mash 180 s, jelly 240 s, nutrients
300 s, pentapod egg 900 s, yumako, jellynut and agricultural science 3600 s, bioflux 7200 s.
Read them from prototypes, never hard-code.

## Phases

### 0. Check the mechanics and the API

In `test-world` (as the rates were checked):
- merging and crafting: how a product's freshness follows its ingredients' (weights);
- the API names (2.1 `runtime-api.json`; extend `tests/tools/gen_api.py` to list them):
  an item's spoil ticks (per quality), spoil result, spoil-to-trigger result; a recipe's
  "result is always fresh"; a product's percent spoiled; an item stack's spoil percent; whether
  belts (transport lines) and chests expose their items' freshness; the agricultural tower's plants;
- what the Spoilage Scanner mod (github.com/rekales/spoilage-scanner) reads, as an example.

### 1. Biochambers' fuel and agricultural towers

Needed before spoilage means anything.

- **Burner fuel** of crafting machines: fuel a second = energy use × (1 + consumption effect) ÷
  (fuel value × burner effectivity). Captured from the burner (what it burns); in Add recipe a fuel
  picker. Several fuels for one machine kind are a split. Burnt results (if any) are an output.
  This also closes "burner fuel of crafting machines" for every planet (stone furnaces).
- **Agricultural towers:** harvest = plants in range × products per harvest ÷ growth time; seeds
  used, one per planting. Captured (plants the tower has) and in Add recipe (plants typed).
  Verify against a tower in the game.

### 2. Spoiling as a line and a plan unit

- **In a factory:** a line of kind `spoil`: X → its spoil result, one for one, same quality, at a
  rate the factory balance solves (like a recipe line). Its "machine" is a chest: items held =
  rate × spoil time (at the item's quality); chests = held ÷ (stack size × chest slots), as Factory
  Planner shows. A bacteria block: cultivation lines, then the spoil line; the factory makes ore.
- **In the plan:** for each item that spoils, an automatic unit `spoils (X)`: −1 X, +1 spoil result,
  rate ≥ 0, settled by the program. The plan's surplus of fruit then shows as "Yumako: 3/min
  spoils" and its spoilage needs a void, a sink or a use (nutrients, burning).
  - `plan.solve`: the spoil units go in the `boundary` list, so the program settles their rates;
    otherwise "iron ore made by drills and by spoiled bacteria" becomes a split prompt.
  - `plan_lp.solve_closing`: spoil units are neither factories nor voids for the two rules. Rule 1
    would stop bacteria cultivation (its whole output goes to a spoil unit).
  - Their stage (with `docs/plan-lexicographic-lp.md`): a spoil unit whose result is used costs
    like a factory; one whose result is voided like the void of its item.
  - Spoil to trigger: a void of the item with a warning ("hatches into enemies").
- **Shown:** a "Spoils" row in the plan like Void (items and rates), read-only.

### 3. Freshness at the lab

A sink row of an item whose lab consumption follows freshness (agricultural science; read from
the prototype which ones) gets a **freshness** (default 100%, a field or slider). The sink's flow
is its rate ÷ freshness: the rate typed is the research wanted, the packs are what the plan makes.

### 4. Loss in transit

Per factory and output item, a **loss** ℓ (slider 0–50%, default 0, typed too): the factory's
net of X per copy becomes X × (1 − ℓ), and its spoil result gains X × ℓ. Applied where the plan
takes the factory's net (`plan.units`), so the factory's own balance is unchanged. The plan
shows what it costs: copies needed with and without the loss ("+12% copies of the fruit block").
Exported in strings.

### 5. Freshness at capture

A capture reads the freshness of the items in its machines' input and output slots (and chests,
belts if the API allows): per item, the **average** and the **worst**, with the tick it was read.

- Shown, never used in a rate: the editor's inputs and outputs read "mash arrives 35% spoiled
  (worst 52%)"; a warning above ~80% worst. A product's expected freshness follows its ingredients
  (phase 0's rule), so a factory shows freshness in and out: where along a chain it is used up.
- Spoilage found in the captured inputs or on its belts is evidence of loss in transit: the
  warning suggests setting a loss (phase 4).
- A snapshot: a block that just started reads differently. Recapture reads again.

### 6. Between planets

What leaves one plan as a sink arrives in another as an import. A sink row can carry a loss (what
spoils on the way: the sink asks for rate ÷ (1 − ℓ)), and the plan that gets it a freshness at its
labs (phase 3). Plans still don't interact: both numbers are typed on each side.

## Tests

- Offline (`tests/`): spoil lines in a factory (bacteria block makes ore; chests count); plan spoil
  units settle a surplus and feed ore demand; the closing rules leave bacteria cultivation running;
  a spoil-to-trigger item voids with a warning; science freshness divides a sink; a loss changes
  the copies needed as `1 / (1 − ℓ)` along a chain; strings keep losses and freshness; the fake game
  gets spoil data for its items.
- In the game (`test-world`): phase 0's checks; a bacteria block's ore against the plan; a tower's
  harvest; a biochamber's nutrients a second; capture reads freshness from machines (and belts).
- The whole suite: `cd stoich && lua tests/run.lua`.

## Open questions

- Should spoil units exist for every item that spoils, or only once something in the plan spoils
  (to keep plans without Gleba as they are)? Probably: only items the plan has.
- Loss on inputs too (what arrives spoiled at a factory), or only on outputs? Outputs are enough
  for the rates; inputs may read more naturally.
- A product's freshness from several ingredients: weighted by count, or by item? (phase 0)
- Machines' trash slots: spoiled items in a machine must be taken out; out of scope, a hint at most.
- Quality: spoil time +30% per level changes chests and buffers, not rates.

## Prior art (2026-12-02)

No in-game planner models freshness or loss in transit; capturing freshness from built blocks is new.

- Helmod: spoiling as a recipe (2.0.6), spoilage support (2.1.8), spoil time in tooltips.
  https://mods.factorio.com/mod/helmod/changelog
- Factory Planner: purposeful spoiling recipes, chests needed for them (2.1.6), by chest quality
  (2.1.14). https://mods.factorio.com/mod/factoryplanner/changelog
- YAFC-CE: spoil recipes automatable, spoil times in tooltips; transport and buffers not modelled
  ("That is logistics, which Yafc doesn't model"); "expected freshness at the lab" floated.
  https://github.com/Yafc-CE/yafc-ce/issues/313
- factorio-calculator (web): one shared delay feeds a remaining-freshness summary and agricultural
  science throughput; no formula documented.
  https://github.com/anthfgreco/factorio-calculator/blob/master/docs/advanced-planning.md
- Spoilage Scanner (mod): reads average, least and most fresh slot of an entity's items.
  https://mods.factorio.com/mod/spoilage-scanner
- Mechanics: https://wiki.factorio.com/Spoilage_mechanics

## Checked in the game (2026-12-02)

Phase 0, in Factorio 2.1.25 (the headless build, Space Age on): `test-world/run_headless.sh
mechanics`. The `stoich-mechanics` mod adds items and recipes with chosen spoil times, builds
the experiments on a lab surface and writes what the game did (`test-world/mechanics.txt`).
Percentages below are **spoiled** (0% is fresh), as `LuaItemStack.spoil_percent` reads.

**Mechanics**

| Question | The game |
| --- | --- |
| Stacks that merge | Average by count: 10 at 50% + 1 fresh = 45.45%. |
| A product of several spoilable ingredients | Average **by count**: 9 fresh + 1 at 80% → 8%; 9 at 80% + 1 fresh → 72%. Bioflux from 15 fresh mash + 12 jelly at 50% → 22.3%. |
| Ingredients that don't spoil | Left out of the average: 5 plates + 1 at 60% → 60%. |
| Different spoil times | The fraction carries: 50% of a 10 h item makes a 1000 s product at 50%. |
| A craft's own time | **Ages the product, at the product's rate, from the craft's start.** A 40 s craft into a product that spoils in 120 s comes out 33.3% spoiled from a fresh ingredient and 83.3% from one at 50%. The ingredient's spoil time plays no part (the same craft into a 10 h product: 0.1%). |
| `percent_spoiled` | **Added** to what the ingredients had lost: 0.5 with an ingredient at 20% → 70%, at 40% → 90%, at 80% → the recipe makes spoilage. The craft's time is added too (nutrients from spoilage: 50.3%). |
| `reset_freshness_on_craft`, `always_fresh` | Fresh when the craft ends, whatever went in and however long it took. |
| Belts | Items spoil on belts; `get_detailed_contents()` reads each item's `spoil_percent` and `spoil_tick`. |
| Production statistics | **Don't count spoiling.** 100 items left to spoil in a chest: the item's "used" and spoilage's "made" both stay 0. |
| A lab's use of packs | Exactly 1 ÷ freshness: 1.000 packs a research unit fresh, 2.000 at 50%, 5.000 at 80% spoiled. |
| A biochamber's fuel | 0.2500 nutrients/s measured over 240 s = `get_max_energy_usage()` × 60 ÷ (fuel value × effectivity). `get_max_energy_usage()` is per tick. |
| Spoil time by quality | Nutrients: 18000, 23399, 28800, 34199, 45000 ticks (normal to legendary: × 1.3, 1.6, 1.9, 2.5, less a tick of rounding). Read `get_spoil_ticks(quality)`, don't multiply. |

**Freshness against time held.** An item made fresh, held and used at once; what the user
makes is read as it comes out. Predicted: stock ÷ flow ÷ spoil time (1200 s here).

| Held in | Flow | Stock that moves | Predicted | The game |
| --- | --- | --- | --- | --- |
| a belt of 20 tiles, backed up | 0.375/s | 82.3 | 18.29% | 18.35% |
| a belt of 5 tiles, backed up | 0.375/s | 22.3 | 4.96% | 5.02% |
| a chest of one stack | 0.375/s | 55.4 | 12.31% | 12.40% |
| a chest of four stacks | 0.375/s | 55.4 | 12.31% | 12.40% |
| the same, the user off 1 min in 2 | 0.208/s | 54.7 | 21.89% | 21.99% |
| a chest that swings (the maker on 1 min in 6) | 0.258/s | 23.9 | 7.70% | 7.78% |

Within 0.1 point everywhere, over 9360 s. But only for the stock that moves:

- A chest hands out its **last** stack and refills it. In the chest of four stacks three never
  moved: they aged in place (89%, 86%, 82% spoiled after 1100 s against 12% for the stack in
  use), spoiled, and lay there as 150 spoilage for good. Until they spoiled, stock ÷ flow said
  45.6% and the game 12.2%.
- Three items lie at the end of a belt past the inserter's reach, the same way.
- The stacks in the user's input slots read what arrives (18.25% against 18.35% in its product).

**Prototypes** (2.1.25)

- Spoil times as in the wiki list above; also biter egg and captive biter spawner 1800 s (both
  spoil to a trigger, no item), raw fish 7550 s. Fuel values: nutrients and yumako 2 MJ, mash and
  jelly 1, bioflux and biter egg 6, pentapod egg 5, jellynut 10.
- Recipes with several spoilable ingredients: bioflux (15 mash, 12 jelly), agricultural science
  (1 bioflux, 1 egg). `reset_freshness_on_craft`: both bacteria cultivations, pentapod egg, fish
  breeding, captive biter spawner. `percent_spoiled` 0.5: nutrients from spoilage. No recipe
  written in the data uses `always_fresh` (the generated recycling recipes weren't looked at). A pentapod egg from a killed enemy drops 50% spoiled.
- Burners among crafting machines: biochamber 500 kW on `nutrients` fuel; **captive biter
  spawner**, an assembling machine, 100 kW on `food`; stone and steel furnace 90 kW on
  `chemical`. All effectivity 1.
- Plants: yumako tree and jellystem grow 300 s and give 50 fruit; tree plant 600 s, 4 wood. The
  item's `plant_result` names the plant. Agricultural tower: `agricultural_tower_radius` 3,
  `growth_grid_tile_size` 3; its `accepted_seeds` reads nil.
- Labs: `science_pack_drain_rate_percent` 100 for the lab, 50 for the biolab (speed 2).

**What it changes here**

- "A product ... takes its freshness" needs the craft's time: slow recipes of short-lived
  products lose freshness in the machine, more with slower machines.
- Freshness at capture (phase 5): the average over a chest's stacks mixes stock that will never
  be used with the stack in use. Read the input slots of the machines that use the item.
- Loss can't be read from production statistics. What a block lost is the spoilage lying in it.
- Phase 1's fuel formula holds as written (energy per tick × 60).
