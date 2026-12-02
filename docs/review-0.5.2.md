# Review of 0.5.2: findings

Written 2026-12-02: correctness, architecture, UI and features. The weighted costs of the plan's
linear program are in their own plan, `docs/plan-lexicographic-lp.md`.

## Status (0.5.3)

Fixed in 0.5.3, each with a test:

| Finding | What was done |
| --- | --- |
| 1 a second split from a string | The string's split joins the plan's split on that item: each side keeps its ratios, the shares are 100 together again. |
| 2 an import's share lost | Unit ids (`"<id>:<key>"`) are read and remapped; an import that joins the plan's own adds its share to it. |
| 3 Find a fix | An edit (the button is disabled and the handler checks), with a budget of its own, `plan_lp.FULL_WORK`; out of it, the plan is too large. |
| 4 shares left after a delete | `model.delete_factory` removes the units' shares too. |
| 5 a split named that isn't in the way | The split-free program runs under the same rules; splits are named only when the plan without them imports less. |
| 6 infinite numbers | `fp_util.MAX_NUMBER` (1e12) in `parse_number` and in the strings' `num`. |
| 7 alternatives under earlier bans | `solve_closing` bans on a copy. No test of its own (no case found where it shows); the snapshot is unchanged. |
| 8 an answer dropped out of budget | Left as it is, on purpose, and said in `docs/solver.md`: fixes without the rules could run a factory only to void and wouldn't be the ones Find a fix gives. |
| Smaller | A renamed plan's research notice moves with it; `key_set` stores the normalised key. |
| Events | `on_player_promoted` / `demoted` rebuild that player's windows; `on_technology_effects_reset` and `on_force_reset` set `pending_dirty`. |
| The linear program's costs | Stages (`docs/plan-lexicographic-lp.md`). |

Not done: the performance, architecture, UI and feature sections below (but for the events);
`ROADMAP.md` lists them. The captive biter spawner came with Gleba's burner fuel in 0.6.0 (its
bioflux and eggs checked in the game), as did the rest of Gleba.

The offline suite passed (195 tests, Lua 5.2, ~24 s). Bugs 1, 2 and 4 were reproduced with
scripts against the code (outside the repo); timings are from the test fixtures in plain Lua 5.2.

## Bugs

### 1. Importing a string can add a second split on an item

`exchange.add_to_plan` appends the string's splits to the plan (`scripts/exchange.lua:311`)
without looking for one on the same item; `draft.add_split` would have replaced it.

- Repro: plan with factories A and B making iron plate, a sink, a split A/B 50/50. Export A and
  B, set the string's split to 20/80, import it into the same plan.
- Result: two splits on iron plate; the plan was EXACT before the import and is NEEDS_SPLIT after.
  The UI finds a split by item (`split_index`, `open_split`), so the second can't be opened or
  removed.
- Fix: merge by item (replace the shares, or keep the plan's and drop the string's; decide).
  Test in `tests/exchange_test.lua`.

### 2. A split's import share is lost through a string

A void's or import's unit id is `"<id>:<item key>"`. `pairs_of` exports it as it is, but
`unpack_unchecked` reads ids with `num(pair[1])` (`scripts/exchange.lua:276`), which drops it.

- Repro: factory C and the plan's import both bring copper plate; split C 40 / import 60; export
  the whole plan, import it into an empty plan.
- Result: the string has both shares; the plan gets 0 splits (one member left, under 2).
- Fix: read string ids too, remap `"<old id>:<key>"` to `"<new id>:<key>"` in `add_to_plan`
  (after `merge_boundaries`, which moves shares of a merged import to the plan's own). Test.

### 3. Find a fix: anyone, without a budget

`handlers.problem_find_fix` (`scripts/gui/problems.lua:437`) has no edit check, and the full
search has no work budget (only the simplex's 50 × (rows + columns) pivots). With editing limited
to admins, any player can stall every peer for seconds, and the result replaces the plan's,
which everyone sees.

- Fix: `can_edit` in the handler and the button disabled without it. Then either a budget for
  Find a fix too (large, but finite), or run it across ticks (see Performance).

### 4. Deleting a void or import leaves its shares in the splits

`model.delete_factory` removes `split.shares[id]` (`scripts/model.lua:312`), the numeric id
only; an import's shares are `"<id>:<key>"`.

- Repro: split C 40 / import 60, delete the import: the share `60` is still there.
- Harmless now (`check_splits` ignores a missing unit), but stale data. Fix: also remove keys
  with the `"<id>:"` prefix. Test.

### 5. "Remove split" may name a split that isn't in the way (likely, not reproduced)

In `plan_lp.diagnose`, the program without splits is solved with plain `run()`, the one with
splits with `solve_closing()` and its rules (`scripts/plan_lp.lua:371`). The one without can
import less because no rule banned a void, not because of a split; the splits its answer
happens to break are then named. And `rates2` is kept without checking it imports less (`:377`).
Covered in `docs/plan-lexicographic-lp.md`; can be fixed on its own.

## Performance

### Every GUI change rebalances at once

Each slider step of a plan split (`scripts/gui/splits.lua:128` → `window.plan_changed`), each
keystroke in a share field and each − / + rebalances the plan synchronously and rebuilds the
window of every connected player. Measured on the fixtures (operations from `lp_work`; the game
at ~47 ns per operation, `docs/solver.md`):

| Plan | State | Work | Plain Lua 5.2 | Game, estimated |
| --- | --- | --- | --- | --- |
| fulgora | can't balance | 2.65 M | 232 ms | ~125 ms |
| fulgora | balanced (fixes in) | 0.08 M | 11 ms | ~4 ms |
| recyclers of every quality | can't balance | 10.0 M (whole budget) | 871 ms | ~470 ms |
| recyclers of every quality | balanced (fixes in) | 2.3 M | 209 ms | ~110 ms |

A slider drag on a quality plan costs > 100 ms per step even when balanced, on every peer.

Options, simplest first:
- Mark the plan dirty and rebalance once per tick (`on_tick` while dirty), not per event.
- A slider applies its share when released or confirmed; while dragging, only the field moves.
- Spread the diagnosis over ticks: one budget slice per tick, the plan shown "working…" until
  done. Factorio has no coroutines across ticks, so the simplex keeps its state in `storage`
  (its tableau, basis, stage); deterministic as long as slices are counted in work.

### The programs start over each time

`solve_closing` solves up to 2 × variables + 2 programs and the alternatives more, each from
scratch. After a ban, starting from the last basis (the banned column taken out) would save most
pivots.

### `linalg.rref` is dense

It carries an m × m identity for the rows' origins (`scripts/linalg.lua:24`): about m²(n + m).
Quality plans have up to five times the items. A sparse elimination, or tracing origins only for
the inconsistent rows, would scale better.

### Research check after every change

`window.plan_changed` sets `pending_dirty`; within a second `research.check_pending` works every
line's flow out again and, when something changed, solves the plan twice more. Fine now; keep
in mind if plans grow.

## Architecture

- **`model.plan(key)` makes a plan when reading one.** Storage collects empty plans for every
  surface looked at. Split into `get` and `get_or_create`.
- **Kinds by `if`.** `f.kind == "sink"`, `is_list`, `is_boundary` repeat through model, plan and
  GUI. One table of kinds (flow, editor, serialization, plan unit) would make a new kind (a lab
  sink) one entry.
- **Names from before the rename.** `fp_util`, the `fp` tag, `sink_items` for voids and imports,
  lines / units / factories overlapping, `calculator.zip` in `.gitignore`.
- **No CI.** `release.sh` needs a local `lua`. A GitHub Action with Lua 5.2 running
  `tests/run.lua` on every push.
- **Events not handled:** `on_player_promoted` / `on_player_demoted` don't rebuild the windows
  (what is enabled goes stale; the handlers check again, so nothing breaks);
  `on_technology_effects_reset` and `on_force_reset` don't set `pending_dirty`.
- **Results in storage.** `f.result` keeps the `flow` view of each factory, which the GUI could
  work out again; it adds to the save and to what joins in multiplayer transfer.

## UI

- **Undo.** The edit log knows who did what; a snapshot with each entry gives Revert for a
  delete, a clear, Update all, a save.
- **Whole machines.** Besides `+1.1`, the copies to place (2), and how much a factory is
  overbuilt.
- **Sorting.** Click a column head to sort (name, shortage, copies), not only by shortage on open.
- **Groups.** Tags or collapsible groups (smelting, science, oil) for plans of 30+ factories.
- **Find a fix.** Keep its result until the plan changes in a way that matters, mark it stale
  otherwise, show progress while it runs.
- **Empty plan.** A short guide in place of the empty table: capture, add a sink, set copies,
  with the two shortcuts.
- **Size.** Mod windows can't be resized by dragging: a per-player setting for the height or
  rows, or a compact mode.
- **Belts.** The belts each item needs in a visible column, not only behind the warning icon.
- **Why.** A graph of the plan (factories as nodes, items as edges by rate): the binding outputs
  (`plan.binding`) and "what is left over, and why" (to do in `docs/solver.md`) belong there.

## Features

Most value first:

- **Planned against actual.** `force.get_item_production_statistics(surface)` next to the plan's
  rates: shows the copy that is starved or idle.
- **Blueprint from a capture.** The factory keeps its `source` area: "Blueprint this block"
  makes the plan a build list.
- **Labs as a sink.** Capture labs: science per minute from lab speed and the research under way.
- **Power** (and pollution, spores) per factory and plan, from the machines' energy use.
- **What the README lists as not modelled:** burner fuel and biochamber nutrients, spoilage,
  agricultural towers (Gleba); asteroid collectors (platforms).
- **Plans linked across planets:** an import on Fulgora tied to a sink on Nauvis; rockets per
  minute from cargo weight.
- **With the solver already there:** "the most this makes" from capped inputs (an ore patch's
  rate gives the largest sink scale); module choice per factory.
- **Smaller:** duplicate a factory; notes on factories; shortages as signals on a constant
  combinator; train wagons and pipe throughput next to the belt check.

## Suggested order

1. Bugs 1–4 with their tests (small, contained).
2. Rebalance once per tick, sliders on release.
3. CI.
4. The lexicographic program (`docs/plan-lexicographic-lp.md`), with bug 5.
5. Then UI and features by what players ask for.

## Second pass (2026-12-02)

A second read of the whole repo (the offline suite still passes: 195 tests, 23 s). Bugs 1 to 4 are
as described (read in the code); 5 is plausible as described. New below; 6 was reproduced with a
script, the rest read in the code.

### 6. A typed or imported number can be infinite

`fp_util.parse_number` (`scripts/util.lua:186`) returns `inf` for a long enough number (400 digits,
or 300 and `M`), and `exchange`'s `num` takes 1e300, which overflows as soon as it is multiplied.

- Repro: a sink rate of `inf` (or 1e308) in a plan of three factories and an import.
- Result: status EXACT with counts `inf` and `nan`, shown as "infG"; an imported factory with flows
  of 1e300 loses items from its net without a word. `nan` in `plan.solve`'s shortage sort can
  raise "invalid order function" (not seen in the repro), on every peer.
- Fix: one bound for every number that comes in (say |v| ≤ 1e12, and not `nan`), in `parse_number`
  and in `num`. Test both.

### 7. Alternatives are searched under an earlier alternative's bans

`solve_closing` writes its rule bans into the `forbidden` table it is given
(`scripts/plan_lp.lua:233`). `diagnose` passes the same table for each of up to six alternatives of
a fix (`:389`), so the bans rule 2 made for one answer still hold for the next, where the rule may
no longer apply. An alternative found is still one that closes the plan; some are missed, or the
loop ends early on a program that has no answer only because of a stale ban. Fix: bans on a copy,
only the fix's own variables carried over.

### 8. An answer in hand is dropped when the budget ends while the rules are applied

In `solve_closing`, a program that runs out of budget after an earlier one answered returns nothing
(`:242`): the plan is then "Not worked out" or complicated, though a way to close it is known
(without the two rules applied). Not seen on the fixtures: they all get their fixes and run out in
the alternatives. Either keep the last answer and say the rules weren't applied, or leave as is and
say so in `docs/solver.md`.

### Smaller

- `model.rename_plan` moves the plan but not `storage.pending[old]`: the research notice is lost
  until the next check, and a stale entry stays under the old name. Set `pending_dirty`.
- `exchange`'s `key_set` checks a key with `item_key` but stores it as it came
  (`item/x|normal` instead of `item/x`): an external or fluid mark from a hand-edited string never
  matches. Store what `item_key` returns.
- A captive biter spawner burns bioflux and its egg recipe has no ingredients. It is an
  assembling machine in the game's data (checked in 2.1.25: burner, fuel category `food`,
  100 kW), so a capture today makes eggs from nothing.
  Covered by "burner fuel of crafting machines", worth naming there.

### Performance: where the work goes

Each linear program of one balance, traced on the fixtures (work in operations):

| Fixture (can't balance) | Programs | Work each | Budget ends in |
| --- | --- | --- | --- |
| fulgora | 28 | ~0.09 M | — (2.65 M in all) |
| fulgora scrap | 18 | 0.06 to 0.22 M | — (2.9 M) |
| recyclers | 30 | ~0.35 M | the alternatives |
| quality | 20 | 0.2 to 0.66 M | the alternatives |
| recyclers of every quality | 13 | 0.7 to 1.0 M | the alternatives |

Every program costs about the same as the first: none uses the one before it. This is "The
programs start over each time" above with numbers: starting each from the last basis (a banned
column leaves, the rest stays) is worth more than any other change to the simplex, and it is what
the lexicographic program needs anyway (its stages share one tableau).

### On the two plans

- `docs/plan-lexicographic-lp.md`: the stage rule (hold a non-basic column with a positive reduced
  cost at 0) is right for any optimal basis, a degenerate one too. Take the reduced costs from the
  row `run` ended on (it is worked out afresh before a stage is called optimal).
- `docs/plan-gleba-spoilage.md`: phases 0 and 1 stand. For phases 2 to 6 see
  `docs/plan-gleba-freshness.md`: the plan's `spoils (X)` units, tried on the solver, leave every
  Gleba plan underdetermined and let the program pick what spoils by the size of a captured block;
  and freshness can be worked out from time held instead of typed in four places.
