# Plan: a lexicographic program for settling and diagnosis

Status: done in 0.5.3, with the changes of "To change in the plan" below: `lp.minimize_stages`
beside `lp.minimize` (one vector), the import totals summed in `plan_lp`, `FIX_COSTS` gone
(`plan_lp.STAGES`), the cases and three more fixtures in the snapshot before the change. The
snapshot then changed in three places: the two cases this is for, and the tie on
`fulgora_recyclers`. `docs/solver.md` describes the stages, with the timings in the game
(`test-world/run_headless.sh solver`: the same as 0.5.2, and the same answers as plain Lua).
Written 2026-12-02 after the 0.5.2 review.

## Why

The plan's linear program (`scripts/plan_lp.lua`) ranks what may close a plan by one cost row
(`plan_lp.FIX_COSTS`):

| Kind | Cost per item a second |
| --- | --- |
| import of what a sink asks for | 10 000 000 |
| import of an item a factory makes | 100 000 |
| import of an item nothing makes | 1 000 |
| void of an item a factory could use | 3 |
| void of an item nothing uses | 1 |
| a factory's copy | 0.001 |

The costs are meant as a strict order ("an import of what a sink asks for only when nothing else
works", `docs/solver.md`). One cost row is that order only while no trade between two kinds is
larger than the ratio of their costs. The ratios are 100 to 1000, and fluids flow in the hundreds
or thousands a second, so the order breaks.

**A case (0.5.2).** A sink asks for 1 automation science pack a second. Science makes 1 from 200
water; Water makes 1 water from 100 steam; nothing makes steam.

| What closes it | Cost |
| --- | --- |
| import 1 science/s | 1 × 1e7 = 1e7 |
| import 200 water/s | 200 × 1e5 = 2e7 |
| import 20 000 steam/s, both factories run | 20 000 × 1e3 = 2e7 |

The diagnosis says "import 1 science/s": build nothing, which is what the 1e7 is there to prevent.

There is also a precision cost: one row from 1e-3 to 1e7 against the simplex's absolute
`EPS = 1e-9` (`scripts/lp.lua`). At 1e7, double rounding (~2e-9) is the size of EPS.

## What

A lexicographic (preemptive) program: the kinds are minimized one after another, each among the
answers that keep the ones before at their minimum.

| Stage | Minimized | For the player |
| --- | --- | --- |
| 1 | imports of what a sink asks for | the last resort |
| 2 | imports of items a factory makes | |
| 3 | imports of items nothing makes | |
| 4 | voids: 1 an item nothing uses, 3 one a factory could use (weights inside the stage) | the usual fix |
| 5 | factories' copies, all 1 | a tie goes to running less |

The stage that is minimized first is the one avoided most: the order the player reaches for fixes
is the reverse (voids first, a sink's import last). Stage 4 keeps its two weights: "void at the
end of the chain" is a preference to trade, not a strict rule.

In the case above, stage 1 finds 0 (steam closes the plan), stage 2 finds 0, stage 3 imports
20 000 steam/s.

## How

### `scripts/lp.lua`

No new rows: after each stage, a non-basic column with a positive reduced cost is held at 0 for
the stages after it. At a stage's optimum, every feasible x has
`objective = z* + Σ d_j x_j` over the non-basic columns, all `d_j >= 0`; a column with `d_j > 0`
would raise it, one with `d_j = 0` is the freedom the later stages get. Basic columns move freely.

- `lp.minimize(c, A, b, n, max_iter, max_work)` takes `c` as one cost vector (as now) or a list
  of them (`{ c1, c2, ... }`, most important first). One vector: behaviour unchanged.
- Phase 2 becomes a loop over the stages on the same tableau (each starts where the last
  ended). After a stage, `allowed` keeps the basic columns and those with `z[j] <= EPS`.
- A stage whose costs are all 0 over the allowed columns is skipped.
- Work and pivots are counted across all stages as now; `max_iter` and `max_work` cover the
  whole program.
- Returns also the optimum of each stage (`values[k] = c_k · x`).

Sketch:

```lua
local allowed = real
for _, cost in ipairs(stages) do
  local stop = run(cost, allowed)
  if stop then return nil, pivots, stop, work end
  local z = objective(cost)
  local basic = {}
  for i = 1, m do basic[basis[i]] = true end
  local keep = {}
  for j in pairs(allowed) do
    if basic[j] or z[j] <= EPS then keep[j] = true end
  end
  allowed = keep
end
```

(`run` could return its last `z` to save the extra `objective` call.)

### `scripts/plan_lp.lua`

- `FIX_COSTS` becomes a stage table: each kind its stage and its weight inside the stage.
- `cost(M, v)` returns `stage, weight`; `run()` builds one cost vector per stage (only the
  stages some allowed variable is in) and passes the list.
- `run()`'s `import_cost` becomes the list of the import stages' optima. In `diagnose`, the
  "splits in the way" check compares the two lists stage by stage instead of `free_cost <
  import_cost * (1 - 1e-6)`; the tolerance applies per stage.
- While there: the program without splits should go through `solve_closing` like the one with
  them, and `rates2` should be kept only when its imports compare lower (review finding:
  "Remove split" can name a split that isn't in the way).
- `solve_closing`, the two closing rules, the alternatives and the shared budget stay as they
  are: each `run` is now a staged program.
- `SETTLE` / `DIAGNOSE`: the plan's own voids and imports cost 0 when diagnosing (`own_free`):
  they go in no stage. When settling, they go in the stage of their kind.

### Docs

- `docs/solver.md`: the "Objective" table becomes the stage table; say why stages, not costs
  (the case above); "Open questions: fluids against items" changes (volume no longer crosses
  kinds, only inside the void stage).
- Comments in `plan_lp.lua` and `lp.lua`.

## Tests

- `tests/lp_test.lua`: a two-stage program whose weighted form (with a small ratio) picks the
  other answer; one vector behaves as before; a stage with an optimum of 0 fixes its columns;
  degenerate ties still finish (Bland's rule).
- `tests/balance_test.lua`: the science / water / steam case above: the fix is steam, not science.
- `tests/fixtures/balance_snapshot.txt`: regenerate and review every diff. Each is either a case
  like the one above or a sign that volume should win somewhere (then: say so in the doc, and
  decide).
- Budget: time the Fulgora fixtures before and after (as in the review: rebalance as loaded and
  with its fixes, `lp_work` and ms). Acceptable: the real plans still get their fixes inside
  `AUTO_WORK`. Then in the game: `test-world/run_game.sh dump`, debug interface `time_balance`.
- The whole suite: `cd stoich && lua tests/run.lua`.

## Risks and open questions

- **Tolerance.** A column with a reduced cost in (0, EPS] stays free and may let an earlier
  stage's optimum drift by EPS × its rate. With costs of order 1, negligible.
- **Pivots.** More stages can mean more pivots; warm starts should keep it near today's. To be
  measured; if not, merge stages 2 and 3 (imports) back into one weighted stage.
- **Volume against kind.** Lexicographic means a sink's item is never imported while any other
  import closes the plan, however large (20 000 steam/s above). That matches `docs/solver.md`.
  If a huge import should sometimes lose to a small sink import, that is a weighted rule with
  costs normalized per item, and it should be decided and written down, not left to the ratios.
- **Rule 2 (no factory beyond need)** bans voids by solving again; with stages its triggers are
  the same (what is voided), so no change is expected. Check on the every-quality fixture.

## Done when

- The science / water / steam case suggests importing steam.
- The snapshot diffs are reviewed and each explained.
- The Fulgora fixtures get their fixes within the budget, at a similar time.
- `docs/solver.md` describes the stages.

## Checked (2026-12-02)

The plan was built as written in a copy of the mod (75 lines in `scripts/lp.lua` and
`scripts/plan_lp.lua`, nothing in the repo changed) and run offline, plain Lua 5.2.

**It does what it says.**

| Case | Today | Staged |
| --- | --- | --- |
| science / water / steam (above) | import 1 science/s | import 20 000 steam/s (or water, science) |
| plastic from 5 000 water, no pump | import 5 000 water/s | the same |
| plastic from 20 000 water, no pump | import 1 plastic/s | import 20 000 water/s (or plastic) |

The second pair is the same fault in its plainest form: one factory with a fluid input nothing
makes, and past 10 000 units per item the diagnosis says to import the product.

**Nothing else moves.** The whole suite passes against it (195 tests), the snapshot without a
single difference. On the Fulgora fixtures the fixes and alternatives are the same, with the
budget and from Find a fix, but for one tie: on `fulgora_recyclers` the same total is voided
(5.0999/s) with the same copies (5.8001), as holmium ore normal and uncommon where today it is
normal only. The copies stage (strictly after the voids now, where a copy cost 0.001 of a voided
item) changed no answer.

**It costs the same.**

| Fixture, can't balance | Pivots | Work | Plain Lua |
| --- | --- | --- | --- |
| fulgora | 1965 → 1940 | 2.65 M → 3.01 M | 232 → 226 ms |
| fulgora scrap | 1959 → 1828 | 2.91 M → 3.34 M | 223 → 202 ms |
| recyclers of every quality, Find a fix | 9613 → 9083 | 36.4 M → 36.1 M | 3066 → 2848 ms |
| balanced (rates settled) | 551 → 551 | 1.02 M → 1.05 M | 95 → 92 ms |

Fewer pivots, the same time. The counted work per program is up to 17% higher (two fresh
objective rows a stage), so within `AUTO_WORK` two fixtures ran fewer programs for alternatives
(recyclers 30 → 25, quality 20 → 18) and still listed the same ones. Every fixture gets its fixes
within the budget. Merging stages 2 and 3 isn't needed.

**The tolerance holds.** Fixing columns at a reduced cost above 1e-12, 1e-9, 1e-7 or 1e-5 gave
the same answers on the five fixtures that can't balance.

**To change in the plan**

- **The snapshot can't judge this change.** It has no case where the stages differ, and the one
  tie that moved is on a fixture it doesn't cover. Before the change: add the science / water /
  steam case and the plastic case to `tests/balance_test.lua`, and the recyclers, quality and
  scrap fixtures to the snapshot. "The snapshot diffs are reviewed" is otherwise done with
  nothing to review.
- **`lp.minimize` shouldn't guess between one vector and a list.** Telling them apart by
  `type(c[1])` misreads a sparse vector and a program none of whose variables has a cost (the
  prototype needed a special case for it). `plan_lp` should always pass stages, under a name of
  their own (`lp.minimize(stages, …)` with the old form kept for the tests, or a second function).
- **The import optima belong to `plan_lp`, not to `lp`.** `values[k] = c_k · x` would count the
  plan's own imports when settling; the comparison for "splits in the way" counts suggested
  imports only, as today. Sum them from `x` in `run()`.
- **`FIX_COSTS` is used nowhere else** (not in the GUI, the tests or `test-world`): it can go, not
  stay beside the stage table.
- **The split check through `solve_closing`** (bug 5) passes the suite; the fixture with splits in
  the way costs 6% more work in all (6.26 M → 6.63 M).

**Not checked:** timings in the game (`time_balance`), which needs Factorio.
