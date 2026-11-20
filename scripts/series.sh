#!/bin/bash
# Captures a series of screens in a single run (without a window): to check an animation
# frame by frame (e.g. with an AUTOTEST variant, whose scenario is deterministic).
# Usage: scripts/series.sh PROG.PRG START_VBL COUNT [STEP] [FOLDER]
#   captures at VBLs start, start+step, ... in FOLDER/vNNNN.png (default: shots/series)
source "$(dirname "$0")/hatari-common.sh"
PRG="$1"; V0="$2"; N="$3"; P="${4:-1}"; OUT="${5:-$ROOT/shots/series}"
make -C "$ROOT" -s || exit 1
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"; rm -f "$OUT"/v*.png
T="$(mktemp -d)"; : > "$T/i.ini"
for i in $(seq 0 $((N - 1))); do
  v=$((V0 + i * P))
  printf 'screenshot %s/v%04d.png\n' "$OUT" "$v" > "$T/s$v.ini"
  echo "b VBL = $v :trace :once :file $T/s$v.ini" >> "$T/i.ini"
done
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy "$HATARI" "${HATARI_OPTS[@]}" \
  --sound off --fast-forward on --parse "$T/i.ini" \
  --run-vbls $((V0 + N * P + 5)) --auto "C:\\$PRG" > "$T/log" 2>&1
n=$(ls "$OUT"/v*.png 2>/dev/null | wc -l | tr -d ' ')
[ "$n" -eq "$N" ] || { tail -20 "$T/log" >&2; echo "$n captures out of $N" >&2; rm -rf "$T"; exit 1; }
rm -rf "$T"; echo "$N captures in $OUT"
