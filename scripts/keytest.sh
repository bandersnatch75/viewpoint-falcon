#!/bin/bash
# Automatic keyboard test: runs a program without a window, holds a key down (through the
# Hatari command FIFO) and captures two frames to check its effect.
# Usage: scripts/keytest.sh PROG.PRG KEY_CODE [VBL_A] [VBL_B]
#   KEY_CODE: ST key code in decimal (77 = right arrow, 75 = left arrow)
# Writes shots/key_a.png and shots/key_b.png; says whether they differ.
source "$(dirname "$0")/hatari-common.sh"
PRG="$1"; KEY="$2"; VA="${3:-1100}"; VB="${4:-1150}"
make -C "$ROOT" -s || exit 1
T="$(mktemp -d)"; F="$T/fifo"
A="$ROOT/shots/key_a.png"; B="$ROOT/shots/key_b.png"; rm -f "$A" "$B"
printf 'screenshot %s\n' "$A" > "$T/a.ini"
printf 'screenshot %s\n' "$B" > "$T/b.ini"
printf 'b VBL = %s :trace :once :file %s\nb VBL = %s :trace :once :file %s\n' \
  "$VA" "$T/a.ini" "$VB" "$T/b.ini" > "$T/i.ini"
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy "$HATARI" "${HATARI_OPTS[@]}" \
  --sound off --fast-forward on --cmd-fifo "$F" --parse "$T/i.ini" \
  --run-vbls $((VB + 20)) --auto "C:\\$PRG" > "$T/log" 2>&1 &
PID=$!
for i in $(seq 1 50); do [ -p "$F" ] && break; perl -e 'select(undef,undef,undef,0.1)'; done
perl -e 'select(undef,undef,undef,3.5)'   # wait for the program to start
# (write limited to 2 s: if Hatari has already finished -- VBL_B reached in less than 3.5 s with
#  --fast-forward --, nobody reads the FIFO any more and a plain echo would block the script;
#  then take later VBLs)
perl -e 'alarm 2; open(my $f, ">", $ARGV[0]) or exit 1; print $f "hatari-event keydown $ARGV[1]\n"' "$F" "$KEY" \
  || echo "key not sent (Hatari already finished? larger VBL_A / VBL_B)" >&2
wait $PID
if [ ! -f "$A" ] || [ ! -f "$B" ]; then tail -20 "$T/log" >&2; echo "missing captures" >&2; exit 1; fi
cmp -s "$A" "$B" && echo "same frames" || echo "different frames"
rm -rf "$T"
