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
cp "$ROOT/build/$GAME.PRG" "$ROOT/build/tests/BANCMEM.PRG" "$ROOT/build/tests/RASTEST.PRG" "$OUT/"
# name: options (variants of the main program for the real machine, e.g. a measuring bar)
VARIANTS=(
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
