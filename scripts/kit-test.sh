#!/bin/bash
# Prepares the test kit for a real machine (docs/hardware-tests.md) in kit-test/ (or
# FOLDER): the game (VP.PRG, VP4.PRG, VP6.PRG), test variants, the tools, the .DAT files (DATA,
# DATA\P4), the readme and the list of tests (CR/LF text), and VERSION.TXT (md5 + git version).
# Usage: scripts/kit-test.sh [FOLDER]
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/kit-test}"
MAIN_SRC="${MAIN_SRC:-vp.s}"
# P4=1: the variants of the 4-plane game (VP4.PRG, the stock Falcon's), else of the 6-plane one
if [ -n "$P4" ]; then DATAI="-I $ROOT/build/data4 -I $ROOT/build/data"
else DATAI="-I $ROOT/build/data"; fi
HDD="$ROOT/emu/hd"
VASM="$ROOT/tools/bin/vasmm68k_mot -m68030 -Ftos -nosym -quiet -I $ROOT/src $DATAI"
make -C "$ROOT" -s || exit 1
rm -rf "$OUT"; mkdir -p "$OUT"
cp "$ROOT/build/tests/BANCMEM.PRG" "$ROOT/build/tests/RASTEST.PRG" "$ROOT/build/tests/BLITBNCH.PRG" "$ROOT/build/tests/RUNALL.PRG" "$OUT/"
cp "$ROOT/build/VP.PRG" "$ROOT/build/VP4.PRG" "$ROOT/build/VP6.PRG" "$OUT/"
"$ROOT/scripts/conv-build.sh" tos > /dev/null && cp "$ROOT/build/conv/INSTALL.PRG" "$OUT/"	# (A10: a first start)
# name: options (variants of the main program for the real machine, e.g. a measuring bar)
VARIANTS=(
  "VPVID:-DVIDDIAG=1"						# the video state after the mode change -> VIDDIAG.TXT at the exit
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
  "VPK:-DSTICKTEST=1 -DINVULN=1 -DKILLTEST=260"			# scripted game, every object left of x 260 destroyed (debris, death paths)
)
[ -n "$P4" ] && VARIANTS+=("VPGO:-DSCENETEST=1")		# (4 planes: the game over scene in 6 at once)
for v in "${VARIANTS[@]}"; do
  # shellcheck disable=SC2086
  $VASM ${v#*:} -o "$OUT/${v%%:*}.PRG" "$ROOT/src/$MAIN_SRC" || exit 1
done
cp -r "$HDD"/DATA "$OUT/" 2>/dev/null
sed 's/$/\r/' "$ROOT/docs/hardware-tests.md" > "$OUT/TESTS.TXT"
[ -f "$ROOT/readme.txt" ] && sed 's/$/\r/' "$ROOT/readme.txt" > "$OUT/README.TXT"
( cd "$OUT" && md5 -r *.PRG > VERSION.TXT; git -C "$ROOT" describe --tags --always --dirty >> VERSION.TXT )
ls -la "$OUT"; du -sh "$OUT"
