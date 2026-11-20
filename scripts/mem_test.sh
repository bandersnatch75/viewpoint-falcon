#!/bin/bash
# A program with a given memory: built with OPTS, run without a window (fast forward), GEMDOS traced (the disk reads
# of an image cache), captures at given VBLs: shots/mem/NAME_MEM/fNNNNN.png, log.txt (compare_png.py between two sizes).
# Usage: [SRC=src/demo.s] [HD=folder] scripts/mem_test.sh NAME "VASM OPTIONS" MEM_MB LAST_VBL "VBL..."
source "$(dirname "$0")/hatari-common.sh"
cd "$ROOT" || exit 1
name=$1; opts=$2; mem=$3; last=$4; shots=$5; SRC=${SRC:-src/demo.s}; HDIR=${HD:-emu/hd}; OUT=$PWD/shots/mem/${name}_$mem
rm -rf "$OUT"; mkdir -p "$OUT"
tools/bin/vasmm68k_mot -m68030 -Ftos -nosym -quiet -I src -I build/data $opts -o "$HDIR/$name.PRG" "$SRC" 2>/dev/null \
  || { echo "build failed"; exit 1; }
T=$(mktemp -d); : > "$T/i.ini"
for v in $shots; do
  printf 'screenshot %s/f%05d.png\n' "$OUT" "$v" > "$T/s$v.ini"
  echo "b VBL = $v :trace :once :file $T/s$v.ini" >> "$T/i.ini"
done
MEMSIZE=$mem; HATARI_OPTS=(--memsize "$mem" "${HATARI_OPTS[@]}" --memsize "$mem")
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy "$HATARI" "${HATARI_OPTS[@]}" --sound off --fast-forward on \
  --trace os_base,gemdos --parse "$T/i.ini" --run-vbls "$last" --auto "C:\\$name.PRG" > "$OUT/log.txt" 2>&1
rm -rf "$T"; rm -f "$HDIR/$name.PRG"
echo "$mem MB : $(/usr/bin/grep -a -c 'Fread' "$OUT/log.txt") Fread, $(ls "$OUT" | /usr/bin/grep -c png) captures"
