#!/bin/bash
# Prepares the test kit for a real machine (docs/hardware-tests.md) in kit-test/ (or
# FOLDER): the program, its test variants, the tools, the .DAT files, the readme and the list
# of tests (CR/LF text), and VERSION.TXT (md5 + git version).
# Usage: scripts/kit-test.sh [FOLDER]
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/kit-test}"
GAME="${GAME:-VP}"; MAIN_SRC="${MAIN_SRC:-vp.s}"   # (was the template's DEMO: the kit of 2026-11-28 lacked VP.PRG)
VASM="$ROOT/tools/bin/vasmm68k_mot -m68030 -Ftos -nosym -quiet -I $ROOT/src -I $ROOT/build/data"
make -C "$ROOT" -s || exit 1
rm -rf "$OUT"; mkdir -p "$OUT"
cp "$ROOT/build/$GAME.PRG" "$ROOT/build/tests/BANCMEM.PRG" "$ROOT/build/tests/RASTEST.PRG" "$ROOT/build/tests/BLITBNCH.PRG" "$ROOT/build/tests/RUNALL.PRG" "$OUT/"
# name: options (variants of the main program for the real machine, e.g. a measuring bar)
VARIANTS=(
  "VPP20:-DSTICKTEST=1 -DINVULN=1 -DPERF=2000"			# scripted game, 10 s measured from tick 2000
  "VPP35:-DSTICKTEST=1 -DINVULN=1 -DPERF=3500"			#  (images/s, logic per tick, draw per image)
  "VPP50:-DSTICKTEST=1 -DINVULN=1 -DPERF=5000"
  "VPP35NS:-DSTICKTEST=1 -DINVULN=1 -DPERF=3500 -DNOSOUND=1"	# the same without the sound
  "VPP35C:-DSTICKTEST=1 -DINVULN=1 -DPERF=3500 -DCACHES_ON=1"	# the same with the 68030's caches on
  "VPR35:-DSTICKTEST=1 -DINVULN=1 -DPERF=3500 -DPROFILE=1"	# VPP35 sampled (Timer A): PROF.DAT
  "VPP35H:-DSTICKTEST=1 -DINVULN=1 -DPERF=3500 -DOPT_HIT=1"	# the colliders' box (hit tests): -1 %

  "VPD21:-DSTICKTEST=1 -DINVULN=1 -DFREEZE=2100 -DDRAWBENCH=1"	# one image drawn 50 times
  "VPD36:-DSTICKTEST=1 -DINVULN=1 -DFREEZE=3600 -DDRAWBENCH=1"
  "SMB:-DSMFREEZE=420 -DSMBENCH=1"				# a busy image of the Sammy intro
)
for v in "${VARIANTS[@]}"; do
  # shellcheck disable=SC2086
  $VASM ${v#*:} -o "$OUT/${v%%:*}.PRG" "$ROOT/src/$MAIN_SRC" || exit 1
done
cp -r "$ROOT"/emu/hd/DATA "$OUT/" 2>/dev/null
sed 's/$/\r/' "$ROOT/docs/hardware-tests.md" > "$OUT/TESTS.TXT"
[ -f "$ROOT/readme.txt" ] && sed 's/$/\r/' "$ROOT/readme.txt" > "$OUT/README.TXT"
( cd "$OUT" && md5 -r *.PRG > VERSION.TXT; git -C "$ROOT" describe --tags --always --dirty >> VERSION.TXT )
ls -la "$OUT"; du -sh "$OUT"
