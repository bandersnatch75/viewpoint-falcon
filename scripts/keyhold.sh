#!/bin/bash
# Real key presses in a program built for the test (real time, without a window): each held 0.25 s (the FIFO's
# keypress is too short for programs that read the state of the keys, ikbd.i), captures at given VBLs.
# Usage: [SRC=src/demo.s] scripts/keyhold.sh NAME "VASM OPTIONS" "VBL..." "t:key ..." LAST_VBL
#   writes shots/keys/NAME/fNNNNN.png; t: seconds from the start; key: a character, or 2 digits: a decimal ST code
#   (01 Esc, 28 Return, 56 Alt; 77 right arrow)
source "$(dirname "$0")/hatari-common.sh"
cd "$ROOT" || exit 1
name=$1; opts=$2; shots=$3; seq=$4; last=$5; SRC=${SRC:-src/demo.s}
tools/bin/vasmm68k_mot -m68030 -Ftos -nosym -quiet -I src -I build/data $opts -o "emu/hd/$name.PRG" "$SRC" 2>/dev/null \
  || { echo "build failed"; exit 1; }
OUT=$PWD/shots/keys/$name; rm -rf "$OUT"; mkdir -p "$OUT"; T=$(mktemp -d); F=$T/fifo; : > "$T/i.ini"
for v in $shots; do
  printf 'screenshot %s/f%05d.png\n' "$OUT" "$v" > "$T/s$v.ini"
  echo "b VBL = $v :trace :once :file $T/s$v.ini" >> "$T/i.ini"
done
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy "$HATARI" "${HATARI_OPTS[@]}" --sound off --fast-forward off --cmd-fifo "$F" \
  --parse "$T/i.ini" --run-vbls "$last" --auto "C:\\$name.PRG" > "$T/log" 2>&1 &
PID=$!
for i in $(seq 1 50); do [ -p "$F" ] && break; perl -e 'select(undef,undef,undef,0.1)'; done
perl -e 'use Time::HiRes qw(sleep time); my $t0 = time; open(my $f, ">", shift) or exit; select((select($f), $| = 1)[0]);
  for (@ARGV) { my ($t, $k) = split /:/; my $w = $t0 + $t - time; sleep($w) if $w > 0;
    print $f "hatari-event keydown $k\n"; sleep(.25); print $f "hatari-event keyup $k\n"; }' "$F" $seq
wait $PID; rm -rf "$T"; rm -f "emu/hd/$name.PRG"
echo "$(ls "$OUT" | /usr/bin/grep -c png) captures in $OUT"
