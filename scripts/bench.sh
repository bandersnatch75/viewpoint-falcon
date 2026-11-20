#!/bin/bash
# Runs a benchmark program (assembled with -DBENCH=1) without a window and prints its result,
# written to the TOS console (captured by Hatari --conout 2).
# Usage: scripts/bench.sh PROG.PRG [max VBL]; PATTERN: lines kept (regexp, default "MESURE|images/s")
source "$(dirname "$0")/hatari-common.sh"
PRG="$1"; VBL="${2:-1500}"
make -C "$ROOT" -s || exit 1
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy "$HATARI" "${HATARI_OPTS[@]}" \
  --sound off --fast-forward on --conout 2 --run-vbls "$VBL" --auto "C:\\$PRG" 2>/dev/null \
  | tr -d '\r' | grep -a -E "${PATTERN:-MESURE|images/s}" || { echo "no result (more VBLs?)" >&2; exit 1; }
