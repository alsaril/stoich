# Stoich's solver: how it balances a plan, and why

Stoich's solver uses two engines. Exact linear equations handle everything that must
balance to the item. A small linear program handles everything that involves a surplus.
Equations answer "how many copies are needed" when the plan is determined. The linear
program answers "what is left over, and where should it go", which equations cannot express.

## Overview

The solver answers three questions:

1. **Factory balance.** Given a factory's recipe lines, its anchors and its splits, how many
   machines does each line need? Exact equations (`scripts/solver.lua`).
2. **Plan balance.** Given every factory's net flow per copy and the sinks' rates, how many
   copies of each factory does the plan need, and at what rate does each void and import
   run? Exact equations for the copies; the linear program settles the void and import
   rates (section "Surplus").
3. **What closes a plan that can't balance.** Which items, voided or imported, would make
   the plan balance with every factory running forwards? The linear program
   (`scripts/lp.lua`, `plan_lp.diagnose`).

The split between the engines follows one fact: production is a set of equalities
(made = used), but a surplus is an inequality (made ≥ used, the rest voided). Where the
plan is determined, equations are exact, fast and easy to explain. Where a factory with
several outputs must run for its most-needed output, the result is a maximum over its
needs, and only an inequality model can say which output binds.

```mermaid
flowchart TD
  change[A plan changes] --> eq[Exact equations<br/>item and split rows, solved exactly]
  eq -- determined --> exact[One answer: copies]
  eq -- underdetermined --> free[Free columns]
  eq -- inconsistent --> conflict[Conflict]
  free --> settle[A void or import is free:<br/>the program settles the rate,<br/>then the equations again]
  settle -- no forward answer --> conflict
  free --> choice[Only factories free:<br/>a real choice, the player sets a split]
  conflict --> diag[Diagnosis program:<br/>fixes and alternatives;<br/>Find a fix past budget]
```

Settling and diagnosis are the linear program; everything else is exact equations, and a
real choice between factories always goes back to the player.

## The model

Everything the solver sees is a **unit** with a **flow**: a map from item key to rate per
unit (per machine in a factory, per copy in the plan). Positive means made, negative means
used. The solver never looks at recipes, machines or modules. Those become flows before the
solver runs (`scripts/scanner.lua`, `scripts/modules.lua`).

| Thing | In the factory balance | In the plan balance | Notes |
| --- | --- | --- | --- |
| Recipe line | a unit, one machine's flow | — | its count is solved |
| Factory | — | a unit, the factory's net flow per copy | its copies are solved; the copies built are compared after |
| Anchor | a line's count fixed | the sinks: their count fixed at their scale | the right-hand side of the equations |
| External item | not balanced inside (crosses the factory's edge) | — | marked by the player |
| Split | shares between the lines that make an item | shares between the factories that make an item | one equation per share; "match usage" recomputes the shares from copies built |
| Sink | — | a unit at fixed count, flow = minus its rates | what the plan is for |
| Void / import row | — | a unit of flow −1 / +1 of one item | its rate is free; the linear program settles it |
| Void row of an item that spoils | — | −1 of the item, +1 of its spoil result | what is left over spoils; a row marked Burnt is a plain void |
| Sink row typed as research | — | rate ÷ the packs' freshness at the labs | a science pack that spoils (section "Freshness") |

**Item keys.** `item/iron-plate`, `fluid/water`, `custom/<label>`. A quality tier above
normal is its own item: `item/iron-plate|rare`. Fluids never carry a tier. To the solver a
tier is just another item, so quality needs no special case in the maths. Grouping by base
item happens only in what is shown (problem rows, statistics) and in void or import rows
with a quality condition (`>=rare`), which expand to the tiers the plan has.

**Closed plan.** Every item in the plan balances: made = used, except what the plan's voids
and imports take. There are no plan-wide externals. Something the plan makes but doesn't
use must go to a sink or a void.

## Exact equations: factory and plan balance

Both balances are the same linear system, solved exactly by Gaussian elimination to reduced
row echelon form (`scripts/linalg.lua`). The unknowns are the free units' counts; anchored
units move to the right-hand side.

- **One equation per balanced item:** the sum over units of count × flow = 0. External items
  have none.
- **One equation per split share:** for a split over lines P with shares s, each line but the
  last makes sᵣ of what P make together.
- **The result is read from the echelon form:**
    - an inconsistent row (0 = non-zero) is a **conflict**, named by the items whose equations
      it combines; an item nothing makes or nothing uses is named first;
    - a free column is a **choice** the player hasn't made: offered as a split on the item with
      the fewest producers (lower quality tier first), or as an anchor when no item can decide it;
    - a negative count, once nothing else is wrong, is a factory or line **running backwards**.

| Status | Means | Shown as |
| --- | --- | --- |
| EXACT | one solution, every count ≥ 0 | counts, copies needed, what is still to build |
| NEEDS_SPLIT | free columns left | a split or anchor prompt |
| CONFLICT | no solution | problem rows (and the fixes, below) |
| NEGATIVE | a count below 0 | the lines or factories named |

**Why exact equations.** A factory or plan the player has designed is usually determined.
Equations then give the one answer, explain themselves (a conflict names its items, a free
column its candidates), and run in well under a millisecond on a 40-factory plan. That is
also why choices are prompts: the player decides a split, the solver never picks one silently.

## Surplus: where equations stall

A void or import adds a free unknown to the plan's equations, so they no longer have one
answer. Something has to decide how much each void carries. Equations can't: what is left
over depends on which output of a multi-output factory binds, and that is a maximum, not an
equality.

**Example (a real save).** Scrap recycling makes 13 items in fixed ratios. The plan needs
0.21 electronic circuits a second for supercapacitors, which come only from recycling scrap's
advanced circuits. That takes 0.88 copies of scrap. The holmium solution needs scrap's
holmium ore too, but only 0.5 copies' worth. Scrap runs at the larger, 0.88, and 0.067
holmium ore a second is left over. No choice of copies makes every output come out even.

Holding one free rate at 0 at a time, keeping a hold when nothing goes below 0 (what 0.4
did), isn't enough: it stalls where only a combination of holds keeps everything ≥ 0, and
leaves recyclers free and a split prompt nobody asked for. So the plan balance settles the
rates with the linear program (`plan_lp.settle_boundaries`):

1. Solve the equations. EXACT: done.
2. If a free column involves a void or import, solve the linear program: every non-anchored
   unit ≥ 0, the plan's item and split equations, the sinks fixed. Minimize the items a second
   voided and imported, in the same order of costs and with the same factory rules as the
   diagnosis (below).
3. Fix each void and import at the program's rate, then solve the equations again. Free
   columns left now involve only factories, such as two factories making one item with no
   split set. Those stay prompts: a real choice is the player's.

When the program finds nothing that keeps every factory forwards, the plan can't balance,
and the diagnosis says what would close it: often making more and voiding the surplus,
rather than importing what is short. (0.5 at first fell back to the old holds here. They
asked for splits of recyclers' rare byproducts, because no void took the rare iron plate,
and "match usage" then ran every recycler at the same copies.) A void or import whose rate
the equations fix below 0 is still named as such: "void short" or "import surplus".

This is "lay the plan out from its sinks, then balance as usual" in exact form. The program
reaches the same answer a walk back from the sinks would on a DAG: each factory runs for
its most-needed output, and what is left over goes to the void. It also handles small cycles
(ice to water) without special cases.

## Diagnosis: what closes a plan that can't balance

When the equations conflict, the solver asks one linear program for the cheapest way to close
the plan: the least voided per second, with imports only where nothing else works. The
program's voids and imports are the suggested fixes.

**Variables, all ≥ 0:**

- every factory's copies (≥ 0 is what forbids running backwards);
- every void and import the plan already has;
- a candidate void for each item something makes, and a candidate import for each item
  something uses.

**Constraints:** every item balances; the plan's splits hold; the sinks run at their scale.

**Objective:** five stages, minimized one after another, each among the answers that keep
the ones before it at their minimum (`plan_lp.STAGES`, `lp.minimize_stages`). Rates are in
items (or fluid units) a second.

| Stage | Minimized | Why |
| --- | --- | --- |
| 1 | imports of what a sink asks for | the plan exists to make it: the last resort |
| 2 | imports of items a factory makes | otherwise "import the science's ingredients and build nothing" closes any plan |
| 3 | imports of items nothing makes | needed, and the least of them |
| 4 | voids: 1 for an item nothing uses, 3 for one a factory could use | the end of a chain is where a surplus belongs; voiding before a factory that could use it leaves the plan unsettled |
| 5 | the factories' copies | a tie goes to running less |

The stage minimized first is the one avoided most, so the fixes a player reaches for come in
the reverse order: voids, then imports of what nothing makes, and a sink's own item only
when nothing else closes the plan. The two weights inside stage 4 are a preference to trade
off, not an order. Rates are per item a second, not per item's largest flow: normalizing
makes voiding cable before a recycler (32 a second per copy) look almost free.

**Why stages and not one row of costs.** Until 0.5.2 the kinds were weights in one sum (a
void 1 or 3, the imports 1 000, 100 000 and 10 000 000, a copy 0.001). Weights are a strict
order only while no rate is larger than the ratio of two of them, and fluids flow in the
thousands. A sink asking for 1 science pack a second, the science made from 200 water, the
water from 100 steam, and nothing making steam: 20 000 steam a second weighed 2e7, the pack
itself 1e7, so the plan said to import the pack and build nothing. A single factory with a
fluid input nothing makes did the same past 10 000 units an item. With stages no rate
crosses kinds. The simplex adds no rows for them: at a stage's optimum every non-basic
column whose reduced cost is above 0 would raise that stage, so it is held at 0 from there
on, and the next stage starts from the same tableau. On the real plans the answers are the
same (one tie between two qualities of holmium ore falls the other way) at the same cost.

**Two rules the costs can't express**, applied by solving again:

1. **No factory only to void.** A factory whose whole output is voided (bricks from stone
   nobody needs) is taken out. The surplus is voided where it comes out (the stone).
2. **No factory beyond need.** If every *wanted* output of a factory (one a factory uses or
   a sink asks for) is partly voided, it is turning a surplus into something else to void:
   batteries into accumulators, gears into iron plate. Its wanted outputs may not be voided,
   so it runs only for what is used, and the surplus goes to the void as it came (the
   batteries, the gears). Voids the plan already has count too. Byproducts nothing uses
   don't count and stay voidable: a recycler of normal gears also makes some uncommon and
   rare plates, which go only to a void. Counting them made every recycler "beyond need",
   forbade voiding those plates, and stopped the recyclers. The plan then imported
   accumulators instead.

The rules are preferences. A ban that leaves the program no answer at all is undone and not
made again, and the last answer stands. A rule's bans belong to the program they were made
for: the search for one alternative doesn't inherit the bans of the one before. Out of budget
while the rules are applied, there is no answer, though one without the rules is in hand: its
fixes could run a factory only to void and wouldn't be the ones Find a fix gives, so the plan
waits for Find a fix rather than show them. When the plan's own rates are settled, rule 2 can ban
the plan's own void of an item. With a split of the player's in place, that void may be the
only way to close the plan. Without the undo, the plan then said "can't balance" with
nothing to suggest.

**Splits in the way.** A player's split is a ratio the program keeps. One can make the plan
unable to close without imports: recyclers of every quality held at the same copies tie scrap
to a recycler of rare processing units that nothing feeds. When the answer imports, the
program runs again without any split, under the same two rules. If that imports less (the
import stages compared one at a time), the splits its answer breaks (a line's part of the item
off its share) may be in the way. The plan is then solved without those splits only: when that
imports less too, each is named with a Remove split action, and the fixes shown are the ones
without them. However many splits, it is two more solves. (Trying each split on its own was
exact but took one per split. Until 0.5.2 the split-free program ran without the rules, so a
rule's ban could pass for a split in the way, and the splits were named whether or not the
plan without them imported less.)

**Counts while the plan can't balance.** The equations have no answer then, and their
partial one has factories below 0. The plan shows the copies of the diagnosis's answer
instead: what each factory needs once the fixes are in, all forwards (the tooltip says so).
When the diagnosis hasn't run (a complicated plan, before Find a fix), copies are "?".

**Fixes, as shown.** Rates are grouped by base item and direction: "Iron gear wheel
(Uncommon, Rare): 0.34/min left over" is one fix, with a Void button that adds one row with
a quality condition. Imports are listed first.

**Alternatives ("or instead").** For each fix, the program runs again with that fix
forbidden. If the new answer drops only that fix and adds exactly one other item going the
same way, that item is an alternative. Rule 2 applies here too; rule 1 doesn't, because an
alternative only says "this would close it too" (or instead, bricks).

**Budget.** One balance has one budget for all its programs: settling the voids' rates, the
fixes, the split check and the alternatives (`plan_lp.AUTO_WORK`, about half a second in the
game). Work is the simplex's arithmetic operations, counted, not time, so every peer stops at
the same point; a program stops inside when the budget is spent. Alternatives stop when the budget is gone. A plan
that runs out before its fixes are known is marked complicated and offers Find a fix, which
has twenty times the budget (`plan_lp.FULL_WORK`, about ten seconds at worst; the largest plan
known needs a fifth of it) and so lists every alternative. It is an edit: its result is the
plan's, and every peer runs it, so only a player who may edit can start it. A plan that runs
out of that too is too large, like one the simplex gives up on. One that runs out while settling its voids'
rates is "Not worked out": copies "?", no split prompts (the free rates are a question of
budget, not a choice), and Find a fix. The real Fulgora plans get their fixes within it.
The simplex itself also stops after 50 × (rows + columns) pivots; a plan it gives up on
says it is too large (Find a fix wouldn't do better).

**Volume, not count.** The program minimizes how much is voided, not how many items are.
It may list one more fix than a person would, but every answer is exact and settles the plan.
The fewest items is an integer program (NP-hard in general); a bounded search for it gave
unhelpful answers on real saves.

## Freshness: a second exact system

Items that spoil (Space Age's Gleba) add one input and one linear system. Nothing about
spoiling is a variable of the linear program.

**Three rules of the game** (measured, `test-world/run_headless.sh mechanics`) make the
average freshness of a flow exact:

1. An item of spoil time T loses 1 ÷ T of its freshness a second, wherever it is.
2. Stacks that merge take the average by count.
3. A product starts at the average of its ingredients that spoil, by count, and ages from the
   start of its craft at its own rate. A recipe can add a share on top (nutrients from
   spoilage: half spoiled) or make its product fresh whatever went in (eggs, bacteria
   cultivation).

So an item held h seconds in a block comes out h ÷ T less fresh, whatever holds it (Little's
law: h = items held ÷ flow), and a recipe keeps that linear.

**The input** is seconds held, per factory and item (`factory.holds`). A capture reads it; it
is typed for a factory that isn't built. A sink's row has seconds on the way, an import's row
the freshness it arrives at.

**The system** (`scripts/freshness.lua`, pure). Everything is counted in freshness lost. A
*pool* is an item at one place; what comes into it mixes by rate, then waits there:

```
lost(pool) = Σ over its sources of share × (Σ weights × lost(the pools it is made of) + the source's own loss)
             + seconds held ÷ T
```

- **In a factory** (`plan.block_freshness`, with the factory balance): a pool per item that
  spoils; the sources are its lines (weights: the recipe's ingredients by count; own loss: the
  craft's time ÷ T and the recipe's share) and what comes in from outside. The answer for
  each item is a constant plus a weight per input of the factory: `result.fresh`.
- **In the plan** (`plan.solve`): a pool per item; the sources are the factories that make
  it, by the copies the balance gave them, imports (as fresh as their rows say) and voids
  that spoil into it. The answer is the freshness of each item as its makers send it out:
  `r.fresh`.

Both are `(I − A) x = c`, solved by the same elimination as the balances; the inverse says
what each loss costs every item downstream, which is the "why" shown in tooltips ("3.9
points: Bioflux: yumako mash waits 25 s"). A loop (eggs from eggs) is part of the system. A
loop nothing fresh enters has no answer: fresh if nothing is lost on the way round, spoiled
otherwise.

**What freshness changes** is one rate. Labs use a pack by its freshness (half as fresh,
twice the packs), so a sink's row of a science pack that spoils is typed as research and
its flow is rate ÷ freshness at the labs. The freshness needs who makes how much (the
shares); the lab rows need the freshness. So: balance, work the freshness out, and balance
again while a lab row's packs moved, three rounds at most (`plan.FRESH_ROUNDS`, counted, the
same on every peer). With one maker per item or a split, the shares don't follow from the
rates and the second balance is the last. A plan with nothing that spoils has no system.

**Held longer than it keeps.** A pool at or past 0% is never averaged away: a problem row
names the factory (or the sink it is on the way to), the item and the seconds over. Only
where it happens: not what is made of such an item, nor a factory it reaches spoiled.

**What is left over spoils.** A void's row of an item that spoils makes its spoil result,
one for one, so spoilage must go somewhere (nutrients, a void of its own). For the two
closing rules it is a void of the item, but one whose result the plan uses isn't a void at
all: a factory that runs only for it keeps running (bacteria left to spoil into ore). A
spoil unit per item settled by the program was tried and dropped: the program then picked
what spoils by the size a block was captured at (`docs/plan-gleba-freshness.md`).

**Holds from a capture.** The scanner reads the stacks in the machines' slots
(`spoil_percent`). An item the factory makes and uses is held for what it lost between its
recipe (the ingredients as read, by rule 3) and its use; what only comes in or goes out is
held for stock ÷ flow at the built counts. Stock ÷ flow understates in a block that runs
below what it is built for (in the game: 21.8 s by stock, 75.2 s by the stacks, for mash
between two biochambers the inserters couldn't keep up with).

**Limits.** Averages only: a flow that mixes can lose its oldest items while its average is
fine. A hold is a snapshot of a running block.

## Explaining results

The player's question is usually "why": why does scrap run 0.88 copies, why is holmium ore
left over? The answer is in the program's result.

- **The binding output.** Among a multi-output factory's outputs, the ones none of whose
  surplus goes to a void set its copies (`plan.binding`). Shown in the factory's tooltip in
  the plan: "Runs for: advanced circuits, uncommon holmium ore (what it makes besides is left
  over)." When several bind together, all are named.
- **What is left over, and why** (to do). Each surplus fix should name its maker and the
  binding item: "Holmium ore: 4.04/min left over (scrap runs for electronic circuits)."
- **Real choices stay prompts.** An item with two producers and no split is a choice the
  player owns. The equations name it as a free column, and the plan asks for a split even
  after the program has settled the voids and imports.

The program finds the numbers, but players act on reasons. A binding item tells them what to
build to stop a surplus, such as another source of circuits.

**Why one engine for surplus, not a walk from the sinks.** Walking back from the sinks (run
each factory for its most-needed output, carry what's left over, repeat over small cycles)
reaches the same numbers on a DAG with splits set, and reads naturally. As a second engine it
would need its own rules for two producers and for cycles, and would have to agree with the
equations everywhere. Instead its view (binding outputs, what is left over) is how the
program's results are explained.

## Determinism and performance

Every peer in a multiplayer game runs the solver on every plan change and must reach
bit-identical results, so it does nothing that could differ between them.

- **No time, no randomness.** Budgets count work (the simplex's operations), never time:
  Factorio's Lua has no clock, and a time limit would stop each peer at a different point.
- **Fixed order.** Units are sorted by id and items by key (base key, then quality level).
  The simplex enters the first improving column and leaves the row with the smallest ratio,
  ties to the lowest basis index (Bland's rule). The same plan always takes the same pivots,
  and Bland's rule cannot cycle.
- **Tolerances relative to the item.** A void's or import's rate is below 0 against its
  item's largest flow in the plan, so a legendary byproduct at 1e-7/s that a void would have
  to make is named. (Scaling the program's rows to the same end made one quality plan take
  three times its budget, so the program's own tolerances stay absolute.)
- **Pure Lua 5.2 arithmetic.** No `//` or bitwise operators, no library maths beyond
  `math.abs` and `math.min`/`max`.

**The simplex** keeps its objective row up to date with each pivot instead of working every
column's reduced cost out again each step, and a pivot touches only the pivot row's non-zero
columns (a plan's rows are mostly zeros). That made it about four times faster. Before it
calls a program optimal it checks a freshly worked-out objective row (rounding drift), and a
column with no row to pivot on is set aside, not taken for the optimum. Dantzig's rule (the
most improving column) was tried: on the real plans it did no less work overall and stalled
on one, so Bland's stays.

Measured in the game (Factorio's profiler, `test-world/run_game.sh dump`, debug interface
`time_balance`) on a real save, "at fulgora" (27 factories, recyclers of every quality),
taking its void's 16 rows away one at a time:

| State | Before (0.5.1) | Now |
| --- | --- | --- |
| Balanced (rates settled) | 49 ms | 51 ms |
| 1 to 3 void rows missing | 120 to 160 ms | 120 to 165 ms |
| 4 to 16 missing | 370 ms to 1.2 s, once 3.1 s (a program past its budget) | 380 to 480 ms |

Every state gets its fixes without Find a fix; the alternatives take what is left of the
budget. The game's Lua takes about 47 ns per counted operation, three times plain Lua 5.5.

The stages of 0.5.3 cost what the weights did. The test suite's plans, balanced in the game
without a player (`test-world/run_headless.sh solver`, the headless build on a two-core
server about half as fast as the machine above), with the answers the same as plain Lua's:

| Plan | State | 0.5.2 | 0.5.3 |
| --- | --- | --- | --- |
| fulgora | can't balance | 320 ms (2.65 M) | 310 ms (3.02 M) |
| fulgora, balanced | rates settled | 121 ms (1.02 M) | 126 ms (1.05 M) |
| fulgora scrap | can't balance | 296 ms (2.91 M) | 285 ms (3.35 M) |
| recyclers | can't balance, the whole budget | 1.03 s | 0.85 s |
| recyclers of every quality | can't balance, the whole budget | 1.09 s | 1.04 s |
| recyclers of every quality | Find a fix | 4.04 s (36.4 M) | 3.69 s (36.1 M) |

A stage counts two fresh objective rows more, so the counted work of a program is up to 17%
higher while the time is not: within the budget a plan gets a little less done (two plans
searched fewer alternatives and listed the same ones).

## Open questions

- **Fluids against items.** Inside the void stage a fluid unit weighs the same as an item, and
  fluids flow in the hundreds a second, so voiding water looks expensive next to voiding ice.
  That is right for ice and water; should fluid voids have their own scale? (Between kinds
  the question is gone: an import is never traded for voids.)
- **Two producers, no split.** When the program settles voids, should it also pick a split it
  needs, saying which it picked? Or should the plan always stop and ask, as now?
- **A block below capacity holds longer.** Its stock stays while its flow drops, so a hold
  should be `held × built ÷ needed` where a block backs up. That makes freshness follow from
  the rates everywhere (the rounds would always run). Now: the hold as read.
- **Quality chance above 100%.** The roll model was measured in the game; plans with such
  chances are rare and their fixes untested.
- **Imports of a sink's item.** They come last but are still possible, such as when nothing
  makes the science. Should the fix list say "build a factory for it" instead of offering an
  import?
- **A huge import against a small one.** Stages mean a sink's item is never imported while any
  other import closes the plan, however large (20 000 steam a second above). If a huge import
  should sometimes lose, that is a rule to decide and write down, not a ratio of weights.
