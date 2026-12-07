#!/bin/bash
# Target machine check (src/machcheck.i): runs a program on a given machine in Hatari, without a
# window, in real time, driven through Hatari's command FIFO.
# Usage: scripts/machine-test.sh PROG.PRG [st|ste|megaste|tt|falcon] [TOS image]
#   default machine st, TOS = EmuTOS 512 KB UK (~/Emu/hatari/emutos-512k-1.4/etos512uk.img; or
#   EMUTOS512=path), which runs on all of them; a real TOS: its image as third argument (TOS 1.04:
#   no cookie jar).
# Waits (40 s at most) for the program's refusal ("Press a key" in the TOS text, Hatari --conout 2),
# captures shots/mach_<machine>_a.png, presses Space, waits for the desktop (8 s; again if the
# message comes back: TOS 1.62 runs Hatari's autostart program a second time) and captures
# shots/mach_<machine>_b.png. Prints the TOS text and says whether Hatari reported a crash (Panic,
# double bus error, address / bus error out of the TOS's startup probes).
# On a target machine there is no refusal: capture a after 40 s (the game), no key.
# NO_MAKE=1: no make first (several machines at once: make once, then NO_MAKE=1 for each).
# KEEP_LOG=file: Hatari's log. MEMSIZE=n: ST-RAM of the ST / STE / TT (default 4; a program larger than
# the free memory: "Program too large", the TOS refuses it before our code).
TOS="${3:-${EMUTOS512:-$HOME/Emu/hatari/emutos-512k-1.4/etos512uk.img}}"  # (before hatari-common.sh: some set HOME)
source "$(dirname "$0")/hatari-common.sh"
PRG="${1:?PROG.PRG}"; MACH="${2:-st}"
[ -f "$TOS" ] || { echo "no TOS image: $TOS" >&2; exit 1; }
[ -n "$NO_MAKE" ] || make -C "$ROOT" -s || exit 1
case "$MACH" in
  st|ste|megaste) OPTS=(--machine "$MACH" --cpulevel 0 --memsize "${MEMSIZE:-4}" --monitor rgb) ;;
  tt) OPTS=(--machine tt --cpulevel 3 --cpuclock 32 --memsize "${MEMSIZE:-4}" --addr24 off --ttram 64 --monitor vga) ;;
  falcon) OPTS=(--machine falcon --dsp emu --cpulevel 3 --cpuclock 16 --memsize 14 --monitor rgb) ;;
  *) echo "machine: st, ste, megaste, tt or falcon" >&2; exit 1 ;;
esac
mkdir -p "$ROOT/shots"
A="$ROOT/shots/mach_${MACH}_a.png"; B="$ROOT/shots/mach_${MACH}_b.png"; rm -f "$A" "$B"
T="$(mktemp -d)"; F="$T/fifo"
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy "$HATARI" "${OPTS[@]}" --tos "$TOS" \
  --harddrive "${HD:-$ROOT/emu/hd}" --gemdos-drive C \
  --confirm-quit off --statusbar off --crop on --borders off --sound off --conout 2 \
  --cmd-fifo "$F" "${HD:-$ROOT/emu/hd}/$PRG" > "$T/log" 2>&1 &
PID=$!
nap() { perl -e "select(undef,undef,undef,$1)"; }
send() {  # (2 s at most: Hatari may have stopped, CPU halted)
  perl -e 'alarm 2; open(my $f, ">", $ARGV[0]) or exit 1; print $f "$ARGV[1]\n"' "$F" "$1"
}
REFUSED=0; STOPPED=0
for i in $(seq 1 80); do
  grep -a -q 'Press a key' "$T/log" && { REFUSED=1; break; }
  kill -0 $PID 2>/dev/null || { STOPPED=1; break; }
  nap 0.5
done
nap 1
send "hatari-debug screenshot $A"
RUNS=1
if [ $REFUSED = 1 ]; then
  for k in 1 2 3; do  # (TOS 1.62: Hatari's autostart runs the program again from the desktop)
    nap 0.5; send "hatari-event keypress 57"; nap 8
    N=$(grep -a -c 'Press a key' "$T/log")
    [ "$N" -gt "$RUNS" ] || break
    RUNS=$N
  done
  send "hatari-debug screenshot $B"
fi
nap 1
kill $PID 2>/dev/null; wait $PID 2>/dev/null   # (this Hatari only, by its PID)
echo "--- TOS text:"
grep -a -v -E '^(INFO|WARN|ERROR: Microphone|Reading|Changed|> |CPU condition|	|->|Debugger|Removed|Screen dump)' "$T/log" \
  | tr -d '\033' | sed '/^\s*$/d' | head -20
echo "---"
# (EmuTOS probes the hardware at boot: bus errors with a PC in the ROM, $e0xxxx / $fcxxxx)
if grep -a -E 'Panic|Crash at|double bus|(Address|Bus) Error.*PC=\$[0-9a-d]' "$T/log" | grep -a -v -E 'PC=\$(e0|fc)' | head -5 | grep -q .; then
  grep -a -E 'Panic|Crash at|double bus|(Address|Bus) Error' "$T/log" | grep -a -v -E 'PC=\$(e0|fc)' | head -5
  echo "CRASH ($MACH)"
elif [ $REFUSED = 1 ]; then
  [ $RUNS -gt 1 ] && echo "(run $RUNS times: Hatari's autostart from the desktop)"
  echo "refused, no crash ($MACH)"
elif [ $STOPPED = 1 ]; then echo "HATARI STOPPED ($MACH): see its messages above"
else echo "not refused, no crash ($MACH)"
fi
ls "$A" "$B" 2>/dev/null
[ -n "$KEEP_LOG" ] && cp "$T/log" "$KEEP_LOG"; rm -rf "$T"
