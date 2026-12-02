# In-game tests

The offline tests (`cd stoich && lua tests/run.lua`) cover the solver, storage and the whole
GUI against a strict mock of the game. This folder runs Stoich in the real game: it builds
test worlds, drives the GUI the way a player would, checks computed rates against real
machines, looks for multiplayer desyncs and takes screenshots of every screen.

Everything runs in an isolated Factorio data folder (`test-world/.game`) with its own
config, mods and saves. Your own profile, saves and mod settings are never touched; your
mods are only linked (never copied or changed). Each run closes the game it started.

## Requirements

- Factorio 2.1, bash and python3 (macOS or Linux).
- For the Krastorio 2 modes (`world`, `shots`, `desync`, `churn`, `rates k2`): these mods
  in your Factorio mods folder: Krastorio2, Krastorio2Assets, Krastorio2MenuSimulations
  (2.1.x), flib and ChangeInserterDropLane. Download them through the game once.
- For `features`: the Space Age expansion.
- Krastorio 2 and Space Age don't go together: each mode turns on its own mod set and
  every other mod in the folder off.

## Setup

`run_game.sh` finds the usual installs by itself (Steam or standalone, macOS or Linux). If
it says it can't find the game or your mods, copy `local.env.example` to `local.env` (not
committed) and set the paths:

```sh
cp local.env.example local.env
$EDITOR local.env   # FACTORIO_BIN, FACTORIO_MODS, FACTORIO_SAVES
```

The same variables can also be set in the environment.

## Modes

```sh
./run_game.sh world      # build the K2 test world once (stoich-test-k2.zip)
./run_game.sh shots      # GUI session on that world: screenshots/*.png
```

| Mode | What it does | Output |
|------|--------------|--------|
| `world` | Builds the test world from the `stoich-test` scenario (K2): labelled zones of factories on a lab surface, everything researched, saved once. Run it first, and again after changing the scenario. | `stoich-test-k2.zip` |
| `shots` | Loads that world with the `stoich-shots` driver: captures every zone, makes sinks, splits, the plan's import and void, a recipe factory, and opens every window and dialog. | `screenshots/*.png`, plan data in `.game/script-output/shots/` |
| `desync` | The `shots` session in heavy mode (the game saves, reloads and compares its state every tick). | `DESYNC CHECK: PASS` or `FAIL` |
| `churn` | Heavy mode while the `stoich-churn` driver keeps changing the world (recipes, modules, beacons, machines, research) and Stoich reads it (capture, rescan, save, delete). `churn --no-heavy` runs it at full speed. | `churn.txt` |
| `rates k2` / `rates vanilla` / `rates sa` | Builds one machine per cell (`stoich-rates` scenario), captures each, runs them five game minutes and compares measured output with Stoich's rates (pass: within 1%). `sa` (Space Age) adds quality cells and runs 30 minutes: each item's total over its qualities within 1%, each quality within 4 standard deviations of its expected count. | `rates-k2.txt`, `rates-vanilla.txt`, `rates-sa.txt` |
| `features` | Space Age (`stoich-features` scenario): plans per surface (a capture from Vulcanus's map), the recipe dialog with modules and beacons against real machines (must match exactly), voids, imports, splits, and quality (a rare assembler and a recycler with quality modules, Void all, the research notice). Last, what spoils (`gleba.lua`, screenshots `g01` to `g25`): a lone biochamber whose mash is left over (Let it spoil, Burnt, an egg row), then a tower with its trees and two biochambers with a belt between them, captured (what they hold, how fresh, the **+**), the recipe dialog (grown, spoils, fuel), a research sink that is on the way, an import that arrives at 70%, statistics, and a hold too long. `features --heavy` runs it in heavy mode: a desync check. | `features.txt`, `screenshots/features/` |
| `dump "<save>"` | Loads a copy of one of your saves with your own enabled mods and writes every Stoich plan to JSON, then screenshots the plan window. For looking into a plan that misbehaves. Last, on a Fulgora plan, it times the plan balance with the game's profiler as its void's rows are taken away one at a time (`stoich-time` lines in `.game/factorio-current.log`; the copy of the save only). | `dump-<save>.json`, `screenshots/dump/` |
| `play` | Loads the newest save of the test folder to play by hand (stays open). | |

`dump` output is your save's data: delete it when done. A failing step is logged in the
driver's log (`FAILED`, `NOT SAVED`); the game log is `.game/factorio-current.log`.

## Without a window: the headless build

`run_headless.sh` runs checks that need the game but no window, in Factorio's headless server
(Linux only; a free download from factorio.com/download, no account needed; its `data` folder
has Space Age, Quality and Elevated rails). It works on a machine without a display, where
`run_game.sh` can't run. Unpack it to `~/factorio-headless`, or set `FACTORIO_HEADLESS` in
`local.env`. Its data folder is `test-world/.headless`.

```sh
./run_headless.sh solver          # half a minute
./run_headless.sh features        # ten seconds
./run_headless.sh capture         # 40 game minutes in half a minute
./run_headless.sh rates sa        # 30 game minutes in a minute and a half
./run_headless.sh rates vanilla   # 5 game minutes in a few seconds
./run_headless.sh mechanics       # 3 game hours in about 3 minutes
```

| Mode | What it does | Output |
|------|--------------|--------|
| `mechanics` | The game's spoilage mechanics, for the Gleba plans (`docs/plan-gleba-*.md`): the `stoich-mechanics` mod adds test items and recipes with chosen spoil times, builds small experiments on a lab surface and measures them: how stacks merge, a product's freshness from its ingredients and from the craft's time, the product flags, belts, production statistics, a lab's use of packs by freshness, a biochamber's fuel, freshness against stock ÷ flow, and the prototype data (spoil times by quality, plants, towers, burners). Stoich is loaded too: that it loads in this version is a check of its own. | `mechanics.txt` |

| `solver` | The test suite's plans (`stoich/tests/fixtures`) balanced in the game: `solver_plans.lua` packs each as a plan string's table (and writes what plain Lua answers), the `stoich-solver` mod imports them through the debug interface (`import_plan`) and balances each as after a change and as Find a fix does (`balance`). Passes when every answer is the same in the game as in plain Lua; lists each balance's time by the game's profiler. Needs `lua`. Run it after a change to the solver. | `solver.txt` |

| `capture` | What Stoich's capture reads against what machines did: the `stoich-capture` mod builds a machine per cell on a lab surface (stone furnaces on coal and wood, biochambers with modules and beacons, a burner drill, a captive biter spawner, an agricultural tower with all its plants), feeds and empties them by script for 30 game minutes and compares fuel burnt and items made with the captured line's rates (pass: within 1%; fuel is counted in joules). Then a chain of two biochambers with a belt between them: the capture's holds and freshness (the debug interface's `capture_area`) against the stacks' own `spoil_percent` (pass: within 2.5 points). Last, what this game's recipes say of freshness. | `capture.txt` |

| `features` | The `stoich-features` scenario of `run_game.sh features`, every step of it: the game's `--test-scenario` loads a scenario "headless with a player", so the driver opens the windows, presses the buttons and reads the drafts as it does in a window. Only the screenshots are missing. It ends when the driver's last step calls `script.finish_test`. Run it after a change to the GUI. | `features.txt` |
| `rates sa` / `rates vanilla` | The `stoich-rates` scenario of `run_game.sh rates`, the same way (Krastorio 2 isn't in the headless download: `rates k2` needs the full game). | `rates-sa.txt`, `rates-vanilla.txt` |

`mechanics`, `solver` and `capture` are mods with `on_tick` steps and no player: the map is
made with `--create` and run with `--benchmark`, as fast as the machine goes; they use the
parts of the `stoich-debug` interface that need no player (`import_plan`, `balance`,
`factories`, `time_balance`, `scan`, `capture_area`). `features` and `rates` are scenarios with
a player (`--test-scenario`, as fast as the machine goes too): what a window adds is the
picture, so look at the screenshots of `run_game.sh` after a change to how things look.

## How it works

- The game runs with `--config`, `--mod-directory` and `--load-game` pointing into
  `.game`; `.game/steam_appid.txt` keeps Steam from restarting it without them.
- Stoich itself is linked from `../stoich`, so a run always uses the working copy.
- The driver mods (`stoich-shots`, `stoich-churn`, `stoich-dump`) turn on Stoich's hidden
  startup setting `stoich-debug-interface`, which adds the `stoich-debug` remote
  interface: open a window, capture an area, operate a GUI element by its action tag
  (`act`), read the open draft or dialog. Scripts can't raise GUI events, so this is how a
  driver clicks. Normal installs don't have the interface.
- A driver is a list of steps run a few ticks apart (`step(function() ... end)`); add a
  step and a `shot("name")` to cover a new screen.
- The script waits for the driver's `done.txt`, then closes the game (SIGTERM, then
  SIGKILL). If a run hangs on a dialog, it times out the same way.
