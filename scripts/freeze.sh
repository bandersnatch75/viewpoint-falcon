#!/bin/bash
# Reference captures of the rendering: the program (AUTOTEST variant, deterministic scenario)
# advances one tick per frame and stops after N frames (-DFREEZE=N), for several N and several
# starts; the PNGs go to FOLDER (default shots/freeze). Two folders -> compare to the pixel
# (same rendering?): tools-py/compare_png.py ref other.
# Usage: scripts/freeze.sh [FOLDER] [filter]
# SRC=folder: sources to assemble (e.g. a copy of the previous version: git worktree);
# FREEZE_OPT: more options; FREEZE_MARGIN=n: captures n VBLs later (longer loading).
# Keep TARGETED captures for a local change; the full series for a change that touches the
# whole rendering.
source "$(dirname "$0")/hatari-common.sh"
OUT="${1:-$ROOT/shots/freeze}"; mkdir -p "$OUT"
SRC="${SRC:-$ROOT/src}"
MAIN_SRC="${MAIN_SRC:-demo.s}"
make -C "$ROOT" -s || exit 1
# name: VBLs before the first frame (EmuTOS boot > 200 VBLs, loading): options
CONFIGS=(
  "start:350:-DAUTOTEST=1"
)
for cfg in "${CONFIGS[@]}"; do
  name=${cfg%%:*}; rest=${cfg#*:}; vbl0=${rest%%:*}; opt=${rest#*:}
  [[ -n "$2" && "$name" != *"$2"* ]] && continue
  for n in 40 97 150 233; do
    # shellcheck disable=SC2086
    "$ROOT/tools/bin/vasmm68k_mot" -m68030 -Ftos -nosym -quiet -I "$SRC" -I "$ROOT/src" \
      -I "$ROOT/build/data" -DFREEZE=$n $opt ${FREEZE_OPT} -o "${HD:-$ROOT/emu/hd}/FREEZE.PRG" "$SRC/$MAIN_SRC" || exit 1
    "$ROOT/scripts/shot.sh" FREEZE.PRG $((vbl0 + n * 3 + ${FREEZE_MARGIN:-0})) "$OUT/${name}_$n.png" >/dev/null 2>&1 || echo "failed $name $n"
  done
done
rm -f "${HD:-$ROOT/emu/hd}/FREEZE.PRG"
ls "$OUT" | wc -l
