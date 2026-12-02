# Roadmap

What is still worth doing, from the original spec and the old next-steps notes (both
retired 2026-11-13; the spec is in git history) and the 0.5.2 review. The state of the mod is
in the README; the detail behind an entry is in `docs/`.

## Bugs (`docs/review-0.5.2.md`)

Found by reading and by repro scripts, none fixed yet. Each has its fix in the review.

- **A typed or imported number can be infinite** (6): 400 digits in a field, or `1e300` in a
  string, and the plan reads EXACT with `inf` and `nan` counts. Bound every number.
- **Strings:** importing can add a second split on an item (1); a split's import share is lost
  (2).
- **Find a fix** runs for anyone and without a budget (3).
- **Deleting a void or import** leaves its shares in the splits (4).
- **The diagnosis:** alternatives are searched under an earlier alternative's bans (7); an
  answer in hand is dropped when the budget ends while the rules are applied (8); "Remove
  split" may name a split that isn't in the way (5, not reproduced).
- Smaller: a renamed plan's pending entry, unnormalised keys in `exchange`, a captive biter
  spawner (an assembling machine with a burner: its eggs come from nothing today).

## Would really help

1. **Gleba and space platforms can't be captured.** The capture tool takes assemblers,
   furnaces, rocket silos, mining drills and offshore pumps (`scanner.PRODUCTION_TYPES`);
   agricultural towers and asteroid collectors are skipped, so those bases need custom
   lines. Spoilage isn't modelled either.
   - Gleba has two plans: `docs/plan-gleba-spoilage.md` (the first) and
     `docs/plan-gleba-freshness.md` (time held in, freshness out; it replaces the first one's
     phases 2-6 and says why). **To decide: which.**
   - Phase 0 of both is done: the game's mechanics are measured (`run_headless.sh mechanics`;
     the results are in the first plan, "Checked in the game").
   - Next, the same in both: burner fuel of crafting machines (biochambers, stone furnaces,
     the captive spawner) and agricultural towers.
2. **Why is it left over.** A surplus fix (and a void's rate) should name its maker and what
   that maker runs for: "Holmium ore: 4/min left over (scrap's copies are set by circuits)"
   (`plan.binding` has it; `docs/solver.md`, "Explaining results").
3. **Reopening a recipe-dialog line.** A line made by Add recipe / New recipe (modules,
   beacons) can only be deleted and added again, or overridden by hand. Store the dialog
   state on the line and reopen the dialog from the line's pencil.
4. **Real multiplayer test.** Two clients on a local server: live updates in the other
   player's window, the "edited meanwhile" dialog, admins-only mode, copies changed from
   both sides. Heavy-mode desync runs pass (`run_game.sh desync`, `churn`), but that is
   single player.
5. **Mod portal.** Missing `stoich/thumbnail.png` (144x144, e.g. a crop of the plan
   window); the rest (changelog format, packaging) is ready. The name `stoich` was free on
   2026-10-28.

## Speed (after 0.5.2)

- **Warm starts in the simplex.** The diagnosis solves nearly the same program many times
  (each closing rule's ban, each "or instead" alternative, the split check), every time from
  scratch. Starting from the previous answer's basis (the same columns, one more banned)
  usually needs a few pivots instead of hundreds. Biggest win left; not measured yet. In
  0.5.2 a can't-balance change on "at fulgora" takes 0.12-0.48 s in the game (budget 10M
  operations, ~47 ns each). One balance of a plan that can't solves 13 to 30 programs
  (`docs/review-0.5.2.md`, "Performance: where the work goes").
- **Spread the work over ticks** if a pause remains after that: a resumable simplex (state
  in a table, a slice per tick; Factorio has no coroutines), the plan showing "working out"
  meanwhile. Deterministic, so fine for multiplayer; answers come a moment later.
- Not possible: a solver in the game's C++ (the API has none; `helpers.evaluate_expression`
  only evaluates one formula), or combinators (32-bit integers, one operation per tick).

## Solver

- **Stages instead of weights** (`docs/plan-lexicographic-lp.md`): the program's costs
  (`FIX_COSTS`: an import is 1000 voids) fail when rates differ by more than the weights:
  20 000 steam/s voided costs more than 1 science/s imported, so the plan asks to import the
  science. Solving in order (imports of what the plan is for, then of what it makes, then of
  the rest, then voids, then copies) has no such limit. Built as a prototype and checked
  (the plan's "Checked"): the case is fixed, no snapshot changes, the same cost. To do: the
  real change with its tests, and the timings in the game.

## Good ideas, lower priority

6. **A solver that picks splits itself** (e.g. least ore): the linear program
   (`scripts/lp.lua`) already settles void and import rates; a choice between two factories
   still stops and asks (`docs/solver.md`, open questions).
   A sparse simplex would speed up heavy quality plans (139 ms to settle the stress fixture;
   the full diagnosis of the every-quality save takes ~2 s, Find a fix only). Row scaling for
   relative tolerances was tried in 0.5.1 and tripled the pivots on one plan.
7. **Machine count view:** every machine on the map by recipe.
8. **Groups** (the old level 3): a block of factories with its own multiplier.
9. **Linking surfaces:** a plan's export to another surface as one click that becomes
   that surface's import (plans don't interact by design).

## Small polish

10. Custom line dialog: an In/Out drop-down per row instead of negative amounts.
11. Settings dialog: "your view" (rate unit) apart from what is shared with everyone.
12. Statistics: a text filter, Expand all, hide consumers with zero flow (the quality
    filter is done). A void's tooltip lists rows it takes nothing of as "0/min": hide them
    or say "nothing"?
13. One number format everywhere (13.7k; no decimals from 1,000 to 9,999).
14. Edit log: item names next to their icons.
15. More languages (only `locale/en`).
