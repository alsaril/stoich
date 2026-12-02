#!/bin/bash
# Checks that need the game but no player or window, in the headless build (a free download,
# Space Age's data included; see README.md next to this script).
#
#   ./run_headless.sh mechanics   the game's spoilage mechanics (stoich-mechanics) -> mechanics.txt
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
game() { "$B" --config "$G/config/config.ini" --mod-directory "$G/mods" "$@"; }

case "$MODE" in
  mechanics)
    # Stoich is on too: that it loads in this version of the game is a check of its own
    printf '{"mods":[%s]}\n' "$(for m in base elevated-rails quality recycler space-age stoich stoich-mechanics; do printf '{"name":"%s","enabled":true},' "$m"; done | sed 's/,$//')" > "$G/mods/mod-list.json"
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
  *)
    echo "usage: $0 mechanics"; exit 1
    ;;
esac
