#!/bin/bash
# Checks that need the game but no player or window, in the headless build (a free download,
# Space Age's data included; see README.md next to this script).
#
#   ./run_headless.sh mechanics   the game's spoilage mechanics (stoich-mechanics) -> mechanics.txt
#   ./run_headless.sh solver      the test suite's plans balanced in the game: the same answers
#                                 as plain Lua gives, and how long each takes -> solver.txt
#   ./run_headless.sh capture     machines built and run in the game against what Stoich's
#                                 capture reads of them (stoich-capture) -> capture.txt
#   ./run_headless.sh features    the stoich-features scenario with the game's test player
#                                 (--test-scenario): every step of run_game.sh features but
#                                 the screenshots -> features.txt
#   ./run_headless.sh rates sa    the stoich-rates scenario the same way: machines run, their
#   ./run_headless.sh rates vanilla   output against Stoich's rates -> rates-sa.txt, rates-vanilla.txt
#
# Uses an isolated data folder (test-world/.headless). The game: FACTORIO_HEADLESS, from
# test-world/local.env or the environment, else ~/factorio-headless/factorio/bin/x64/factorio.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
G="$HERE/.headless"
# shellcheck source=/dev/null
[ -f "$HERE/local.env" ] && . "$HERE/local.env"
B="${FACTORIO_HEADLESS:-$HOME/factorio-headless/factorio/bin/x64/factorio}"
[ -x "$B" ] || { echo "Headless Factorio not found: set FACTORIO_HEADLESS in $HERE/local.env"; exit 1; }
MODE="${1:-}"

mkdir -p "$G/config" "$G/mods" "$G/saves"
printf '[path]\nread-data=__PATH__executable__/../../data\nwrite-data=%s\n[general]\nlocale=en\n[other]\ncheck-updates=false\n' "$G" > "$G/config/config.ini"
ln -sfn "$HERE/../stoich" "$G/mods/stoich"
ln -sfn "$HERE/stoich-mechanics" "$G/mods/stoich-mechanics"
ln -sfn "$HERE/stoich-solver" "$G/mods/stoich-solver"
ln -sfn "$HERE/stoich-capture" "$G/mods/stoich-capture"
ln -sfn "$HERE/stoich-shots" "$G/mods/stoich-shots"
mkdir -p "$G/scenarios"
ln -sfn "$HERE/stoich-features" "$G/scenarios/stoich-features"
ln -sfn "$HERE/stoich-rates" "$G/scenarios/stoich-rates"
# settings saved by an earlier run would win over a test mod's defaults (the debug interface)
rm -f "$G/mods/mod-settings.dat"
mod_list() { # the mods that are on: Space Age's (not with "$2" = vanilla), Stoich and "$1"; the other test mods are named off
  local on off sa="elevated-rails quality recycler space-age"
  [ "${2:-}" = vanilla ] && sa=
  on=$(for m in base $sa stoich "$1"; do printf '{"name":"%s","enabled":true},' "$m"; done)
  off=$(for m in stoich-mechanics stoich-solver stoich-capture stoich-shots; do [ "$m" = "$1" ] || printf '{"name":"%s","enabled":false},' "$m"; done)
  [ -z "$sa" ] && off="$off$(for m in elevated-rails quality recycler space-age; do printf '{"name":"%s","enabled":false},' "$m"; done)"
  printf '{"mods":[%s]}\n' "$(printf '%s%s' "$on" "$off" | sed 's/,$//')" > "$G/mods/mod-list.json"
}
game() { "$B" --config "$G/config/config.ini" --mod-directory "$G/mods" "$@"; }

case "$MODE" in
  mechanics)
    # Stoich is on too: that it loads in this version of the game is a check of its own
    mod_list stoich-mechanics
    rm -rf "$G/script-output/stoich-mechanics" "$G/saves/mechanics.zip"
    game --create "$G/saves/mechanics.zip" > "$G/create.out" 2>&1 || { tail -20 "$G/create.out"; echo "could not create the map"; exit 1; }
    # the checks run for 648 060 ticks (3 game hours); a benchmark runs them as fast as it can
    game --benchmark "$G/saves/mechanics.zip" --benchmark-ticks 648200 --benchmark-runs 1 > "$G/run.out" 2>&1
    grep -E "Error|error" "$G/run.out" | head -20
    if [ -f "$G/script-output/stoich-mechanics/done.txt" ]; then
      cp "$G/script-output/stoich-mechanics/report.txt" "$HERE/mechanics.txt"
      echo "wrote $HERE/mechanics.txt ($(cat "$G/script-output/stoich-mechanics/done.txt"))"
    else
      tail -20 "$G/run.out"; echo "no report"; exit 1
    fi
    ;;
  solver)
    command -v lua >/dev/null || { echo "lua not found (the plans are packed offline first)"; exit 1; }
    OUT="$G/script-output/stoich-solver"
    rm -rf "$OUT" "$G/saves/solver.zip"
    mkdir -p "$G/expected"
    lua "$HERE/solver_plans.lua" "$HERE/../stoich" "$HERE/stoich-solver" "$G/expected/solver.txt" || { echo "could not pack the plans"; exit 1; }
    mod_list stoich-solver
    game --create "$G/saves/solver.zip" > "$G/create.out" 2>&1 || { tail -20 "$G/create.out"; echo "could not create the map"; exit 1; }
    game --benchmark "$G/saves/solver.zip" --benchmark-ticks 5 --benchmark-runs 1 > "$G/run.out" 2>&1
    grep -E "Error|error" "$G/run.out" | head -20
    [ -f "$OUT/done.txt" ] || { tail -20 "$G/run.out"; echo "no report"; exit 1; }
    {
      echo "Stoich $(sed -n 's/.*"version": *"\(.*\)".*/\1/p' "$HERE/../stoich/info.json") in $("$B" --version | head -1)"
      echo
      if diff "$G/expected/solver.txt" "$OUT/report.txt" > "$G/solver.diff"; then
        echo "ANSWERS: the same in the game as in plain Lua ($(grep -c '^-- ' "$OUT/report.txt") balances of $(grep -c '^== ' "$OUT/report.txt") plans)"
      else
        echo "ANSWERS: DIFFERENT in the game (< plain Lua, > the game)"; head -40 "$G/solver.diff"
      fi
      echo
      echo "Time of each balance in the game (its profiler), and the simplex's work:"
      paste -d' ' "$OUT/times.txt" <(sed 's/.* work / work /' "$OUT/work.txt")
    } > "$HERE/solver.txt"
    cat "$HERE/solver.txt"
    grep -q "^ANSWERS: the same" "$HERE/solver.txt" || exit 1
    ;;
  capture)
    mod_list stoich-capture
    OUT="$G/script-output/stoich-capture"
    rm -rf "$OUT" "$G/saves/capture.zip"
    game --create "$G/saves/capture.zip" > "$G/create.out" 2>&1 || { tail -20 "$G/create.out"; echo "could not create the map"; exit 1; }
    # the checks end at tick 144 061; a benchmark runs them as fast as it can
    game --benchmark "$G/saves/capture.zip" --benchmark-ticks 144200 --benchmark-runs 1 > "$G/run.out" 2>&1
    grep -E "Error|error" "$G/run.out" | head -20
    [ -f "$OUT/done.txt" ] || { tail -20 "$G/run.out"; echo "no report"; exit 1; }
    { echo "Stoich $(sed -n 's/.*"version": *"\(.*\)".*/\1/p' "$HERE/../stoich/info.json") in $("$B" --version | head -1)"; echo; cat "$OUT/report.txt"; } > "$HERE/capture.txt"
    cat "$HERE/capture.txt"
    grep -q "^done" "$OUT/done.txt" || exit 1
    ;;
  features)
    # stoich-shots is on for the debug interface (its own steps are for another world)
    mod_list stoich-shots
    OUT="$G/script-output/features"
    rm -rf "$OUT"
    # --test-scenario gives the scenario a player; it ends when the driver's last step calls
    # script.finish_test, or after the ticks given
    game --test-scenario stoich-features --test-ticks 20000 > "$G/run.out" 2>&1
    grep -E "Error|error" "$G/run.out" | head -20
    [ -f "$OUT/done.txt" ] || { tail -20 "$G/run.out"; echo "no report"; exit 1; }
    { echo "Stoich $(sed -n 's/.*"version": *"\(.*\)".*/\1/p' "$HERE/../stoich/info.json") in $("$B" --version | head -1), without a window"; echo; cat "$OUT/report.txt"; } > "$HERE/features.txt"
    grep -E "^FAIL" "$HERE/features.txt"
    echo "$(grep -c '^ok ' "$HERE/features.txt") checks passed, $(tail -1 "$HERE/features.txt")"
    grep -q "^pass" "$OUT/done.txt" || exit 1
    ;;
  rates)
    PROFILE="${2:-sa}"
    [ "$PROFILE" = sa ] || [ "$PROFILE" = vanilla ] || { echo "usage: $0 rates sa | vanilla (Krastorio 2 needs the full game: run_game.sh rates k2)"; exit 1; }
    mod_list stoich-shots "$PROFILE"
    OUT="$G/script-output/stoich-rates"
    rm -rf "$OUT"
    # five game minutes of machines running (thirty with quality), then the report
    game --test-scenario stoich-rates --test-ticks 130000 > "$G/run.out" 2>&1
    grep -E "Error|error" "$G/run.out" | head -20
    [ -f "$OUT/done.txt" ] || { tail -20 "$G/run.out"; echo "no report"; exit 1; }
    cp "$OUT/report.txt" "$HERE/rates-$PROFILE.txt" && echo "$(tail -1 "$HERE/rates-$PROFILE.txt")"
    grep -q "^pass" "$OUT/done.txt" || exit 1
    ;;
  *)
    echo "usage: $0 mechanics | solver | capture | features | rates sa|vanilla"; exit 1
    ;;
esac
