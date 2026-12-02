# Roadmap

What is still worth doing, from the original spec and the old next-steps notes (both
retired 2026-11-13; the spec is in git history) and the 0.5.2 review. The state of the mod is
in the README; the detail behind an entry is in `docs/`.

## Left from the 0.5.2 review (`docs/review-0.5.2.md`)

Its bugs are fixed in 0.5.3 (the review's "Status" says how). Still open there:

- **Every GUI change rebalances at once**: each slider step and keystroke, on every peer.
  Rebalance once a tick while dirty; a slider applies when released.
- **No CI**: a GitHub Action running `tests/run.lua` on Lua 5.2 for every push.
- Architecture: `model.plan(key)` makes a plan when reading one; kinds by `if`; names from
  before the rename; results kept in storage.
- Its UI and feature lists.

## Would really help

1. **Gleba, what is left** (0.6 built `docs/plan-gleba-freshness.md`, phases 1 to 5: burner
   fuel, towers, spoiling, freshness from time held, capture of the holds, the way between
   planets).
   - **Not seen with a player.** Everything was checked offline and in the headless game
     (`run_headless.sh capture`); the new columns and dialogs have no screenshots yet. Run
     `run_game.sh shots` and `features` on a machine with the full game, and add a Gleba zone.
   - **A block below capacity holds longer** (`docs/solver.md`, open questions): the hold as
     read is used; a block built for far more than the plan needs is fresher in the plan than
     in the game.
   - **Labs as a sink.** A row typed as research is a tick on a sink's row; capturing the labs
     would give the research rate itself (`docs/review-0.5.2.md`, Features).
   - **A typed loss per factory output** (the plan's phase 6: a belt that runs past its users
     to a burner), if players ask.
   - **What is built beyond need spoils**: "Farms are built for 140 fruit/min, the plan uses
     100: up to 40/min spoils" (shown, not used).
   - A recipe ingredient's `spoil_weight` is taken as a factor on its count; every vanilla
     one is 1, so that is unmeasured.
   - Custom lines average all their inputs and can't say "fresh whatever goes in".
   - **Space platforms**: asteroid collectors aren't captured (custom lines).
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
  (`docs/review-0.5.2.md`, "Performance: where the work goes"). The stages of 0.5.3 share one
  tableau already; the programs of one balance don't yet.
- **Spread the work over ticks** if a pause remains after that: a resumable simplex (state
  in a table, a slice per tick; Factorio has no coroutines), the plan showing "working out"
  meanwhile. Deterministic, so fine for multiplayer; answers come a moment later.
- Not possible: a solver in the game's C++ (the API has none; `helpers.evaluate_expression`
  only evaluates one formula), or combinators (32-bit integers, one operation per tick).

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
