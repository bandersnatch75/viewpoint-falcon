#!/bin/bash
# Profiles the game in the middle of stage 1 with the Hatari CPU profiler (Falcon 16 MHz):
# a PERF variant (scripted stick, invulnerable) with its symbols, profiling between two VBLs,
# then cycles per routine (tools-py/prof_sum.py) and the in-game measure of a 500-tick window
# (images, logic and draw time in 200 Hz units, objects alive summed per image).
# Usage: scripts/profile.sh [stage tick of the window, default 3500] [routines listed]
# PERF_OPTS: more assembler options (e.g. -DNOSOUND=1: the game without its sound)
source "$(dirname "$0")/hatari-common.sh"
T0="${1:-3500}"; TOP="${2:-40}"
make -C "$ROOT" -s || exit 1
TMP="$(mktemp -d)"
"$ROOT/tools/bin/vasmm68k_mot" -m68030 -Ftos -quiet -I "$ROOT/src" -I "$ROOT/build/data" \
  -DSTICKTEST=1 -DINVULN=1 -DPERF="$T0" ${PERF_OPTS} -o "$ROOT/emu/hd/VPP.PRG" "$ROOT/src/vp.s" || exit 1
# stage tick -> VBL (~480 VBLs of boot, then one VBL per tick: the Videl at 50 Hz since set_pal_mode;
# it ran at 60 Hz before, 6 VBLs per 5 ticks)
V0=$((480 + T0 + 100)); V1=$((V0 + 300))
printf 'symbols prg\ninfo basepage\nprofile on\n' > "$TMP/on.ini"
printf "profile save $TMP/prof.txt\n" > "$TMP/off.ini"
printf "b VBL = $V0 :trace :once :file $TMP/on.ini\nb VBL = $V1 :trace :once :file $TMP/off.ini\n" > "$TMP/init.ini"
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy "$HATARI" "${HATARI_OPTS[@]}" --sound off \
  --fast-forward on --conout 2 --parse "$TMP/init.ini" --run-vbls $((V0 + 900)) \
  --auto "C:\\VPP.PRG" 2>&1 | tr -d '\r' > "$TMP/log"
grep -a PERF "$TMP/log"
TEXT=$(grep -a -m1 'Text segment' "$TMP/log" | sed 's/.*0x//')	# (the program's symbols by its address)
"$ROOT/tools/venv/bin/python" "$ROOT/tools-py/prof_sum.py" "$TMP/prof.txt" "$TOP" "$ROOT/emu/hd/VPP.PRG" "$TEXT"
[ -n "$KEEP" ] && cp "$TMP/prof.txt" "$KEEP"; rm -rf "$TMP"
