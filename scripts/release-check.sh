#!/bin/bash
# Before / after every release: the published VP.PRG run under Hatari in the 4 key
# configurations (Falcon 16 MHz / 68030 32 MHz + fast RAM, RGB / VGA), to catch the obvious bugs
# (wrong colours, a palette left over, a crash, a black screen, a hang). The program is NOT
# rebuilt with hooks: the release VP.PRG itself runs, and the Hatari debugger presses the keys by
# writing into its `keys` table (ikbd.i, one byte per ST scan code): a coin ("5") during the
# first TOP RANKING, START ("1") on the start screen, then fire (Space, pressed / released) and
# left / right in the game (the ship dies: READY, CONTINUE?, maybe GAME OVER and the title), Esc
# at the end (back to the desktop: its palette must come back). Captures every STEP VBLs (VBLs of
# the monitor: 60 Hz in VGA, so the VGA runs see less of the game), one contact sheet per
# configuration in shots/rcheck/. Look at them all. About 3 min for the 4 (+ 30 s of build).
#
# Usage: scripts/release-check.sh RELEASE_FOLDER
#   RELEASE_FOLDER: the unzipped release (with VIEWPT/ and PC/) or its VIEWPT folder.
# The data: emu/hd/DATA when its VPID.DAT is the release's version, otherwise made in the temp
# drive by the release's own converter (PC/vpconv-mac) from emu/mame/roms/viewpoin.
# The address of `keys` comes from a build of the release's tag (TAG, default: v + the version of
# README.TXT) in a temporary worktree, checked identical to the release VP.PRG (KEYS=hex offset
# from the start of TEXT: skips that build). Nothing is written into emu/hd.
# Env: V0 N STEP (captures), RC_COIN RC_START RC_PLAY RC_ESC (VBLs), LIMIT (s per config),
# ONLY=pattern (e.g. 'f16-*': only those configurations), KEEP=1: keep the temp folder (logs).
cd "$(dirname "$0")/.." || exit 1
ROOT="$PWD"
REL="${1:?usage: scripts/release-check.sh RELEASE_FOLDER}"
REL="$(cd "$REL" && pwd)" || exit 1
VPT="$REL"; [ -d "$REL/VIEWPT" ] && VPT="$REL/VIEWPT"
[ -f "$VPT/VP.PRG" ] || { echo "no VP.PRG in $VPT" >&2; exit 1; }
PCDIR="$VPT/../PC"; [ -d "$REL/PC" ] && PCDIR="$REL/PC"
V0="${V0:-300}"; N="${N:-30}"; STEP="${STEP:-150}"
RC_COIN="${RC_COIN:-1150}"; RC_START="${RC_START:-1350}"; RC_PLAY="${RC_PLAY:-2000}"
RC_ESC="${RC_ESC:-$((V0 + (N - 2) * STEP - 50))}"; LIMIT="${LIMIT:-120}"
PY="$ROOT/tools/venv/bin/python"
OUT="$ROOT/shots/rcheck"; mkdir -p "$OUT"
T="$(mktemp -d)"; WT=""
cleanup() {
  [ -n "$KEEP" ] && { echo "temp files kept in $T"; return; }
  [ -n "$WT" ] && git -C "$ROOT" worktree remove --force "$WT" 2>/dev/null
  rm -rf "$T"
}
trap cleanup EXIT

# 1. The tag's build: same VP.PRG as the release? Offset of `keys`, VP_ID of the data.
if [ -z "$KEYS" ]; then
  VER="$(tr -d '\r' < "$VPT/README.TXT" | sed -n 's/^ *version \([0-9][0-9.]*\).*/\1/p' | head -1)"
  TAG="${TAG:-v$VER}"
  echo "== build of $TAG"
  WT="$T/wt"; git -C "$ROOT" worktree add -q --detach "$WT" "$TAG" || exit 1
  ln -s "$ROOT/tools" "$WT/tools"; mkdir -p "$WT/emu/mame"
  ln -s "$ROOT/emu/rom" "$WT/emu/rom"; ln -s "$ROOT/emu/mame/roms" "$WT/emu/mame/roms"
  make -C "$WT" -s build/VP.PRG > "$T/make.log" 2>&1 || { tail "$T/make.log" >&2; exit 1; }
  cmp -s "$WT/build/VP.PRG" "$VPT/VP.PRG" || { echo "$TAG does not build the release VP.PRG" >&2; exit 1; }
  (cd "$WT" && tools/bin/vasmm68k_mot -m68030 -Ftos -quiet -I src -I build/data -o "$T/sym.prg" src/vp.s) || exit 1
  # DRI symbols: BSS values are relative to the BSS; the debugger wants them from TEXT
  KEYS="$("$PY" -I - "$T/sym.prg" <<'EOF'
import struct, sys
d = open(sys.argv[1], "rb").read()
t, da, b, s = struct.unpack(">IIII", d[2:18])
st = d[28 + t + da:28 + t + da + s]
for i in range(0, len(st), 14):
    if st[i:i + 8].rstrip(b"\0") == b"keys":
        ty, v = struct.unpack(">HI", st[i + 8:i + 14])
        print("%x" % (v + (t + da if ty & 0x100 else t if ty & 0x400 else 0)))
EOF
)"
  VPID="$(sed -n 's/^VP_ID[[:space:]]*equ[[:space:]]*\$\([0-9A-Fa-f]*\).*/\1/p' "$WT/build/data/vp.i")"
  git -C "$ROOT" worktree remove --force "$WT"; WT=""
fi
[ -n "$KEYS" ] || { echo "offset of keys not found" >&2; exit 1; }
echo "   keys = TEXT + \$$KEYS, VP_ID ${VPID:-?}"

# 2. The temp drive: the release folder + the data of its version
mkdir -p "$T/hd"; cp "$VPT"/* "$T/hd/"
if [ -n "$VPID" ] && [ "$(xxd -p "$ROOT/emu/hd/DATA/VPID.DAT" 2>/dev/null)" = "$(echo "$VPID" | tr A-F a-f)" ]; then
  echo "== data: emu/hd/DATA"; cp -R "$ROOT/emu/hd/DATA" "$T/hd/"
else
  echo "== data: made by the release's PC/vpconv-mac (emu/hd/DATA is of another version)"
  "$PCDIR/vpconv-mac" "$ROOT/emu/mame/roms/viewpoin" "$T/hd/DATA" > "$T/conv.log" 2>&1 \
    || { tail "$T/conv.log" >&2; exit 1; }
fi
rm -f "$T/hd/DATA/HISCORE.DAT"

# 3. The debugger script: key presses (write the byte of a key at a VBL) and captures
printf '%08x T keys\n' "0x$KEYS" > "$T/k.sym"
for k in 01 02 06 39 4b 4d; do printf '%08x T key%s\n' $((0x$KEYS + 0x$k)) $k >> "$T/k.sym"; done
: > "$T/ev"
ev() { echo "$1 w key$2 $3" >> "$T/ev"; }             # VBL key value
ev $RC_COIN 06 1; ev $((RC_COIN + 6)) 06 0
ev $RC_START 02 1; ev $((RC_START + 6)) 02 0
for ((v = RC_PLAY; v < RC_ESC - 10; v += 8)); do ev $v 39 $(( (v - RC_PLAY) / 8 % 2 == 0 )); done
for ((v = RC_PLAY; v < RC_ESC - 10; v += 100)); do
  if (( (v - RC_PLAY) / 100 % 2 == 0 )); then ev $v 4b 1; ev $((v + 40)) 4b 0
  else ev $v 4d 1; ev $((v + 40)) 4d 0; fi
done
ev $((RC_ESC - 10)) 39 0; ev $RC_ESC 01 1          # (nothing written after Esc: the program has left)

mkconfig() {   # FOLDER: the --parse file of one run (one command file per VBL)
  local D="$1" v c rest first=1
  for ((c = 0; c < N; c++)); do
    v=$((V0 + c * STEP)); printf 'screenshot %s/v%04d.png\n' "$D" $v > "$D/c$v"
  done
  while read -r v rest; do
    # the symbols once, when the program runs (TEXT known)
    [ $first = 1 ] && { echo "symbols $T/k.sym TEXT" > "$D/e$v"; first=0; }
    echo "$rest" >> "$D/e$v"
  done < "$T/ev"
  # chained: each file sets the next breakpoint (hundreds of breakpoints at once slow Hatari
  # down a lot: each one is tested at every instruction)
  local prev="$D/i.ini"; : > "$prev"
  for v in $(ls "$D" | sed -n 's/^[ce]\([0-9]*\)$/\1/p' | sort -n -u); do
    echo "b VBL = $v :trace :once :file $D/b$v.ini" >> "$prev"
    cat "$D/e$v" "$D/c$v" 2>/dev/null > "$D/b$v.ini"; prev="$D/b$v.ini"
  done
}

CONFIGS=("f16-rgb||" "f16-vga|MONITOR=vga|" "f32fast-rgb|CPUCLOCK=32|--ttram 64 --addr24 off"
         "f32fast-vga|MONITOR=vga CPUCLOCK=32|--ttram 64 --addr24 off")
LAST=$((V0 + (N - 1) * STEP + 5))
for c in "${CONFIGS[@]}"; do
  IFS='|' read -r name vars extra <<< "$c"
  [ -n "$ONLY" ] && [[ "$name" != $ONLY ]] && continue
  D="$T/$name"; mkdir -p "$D"; mkconfig "$D"
  t0=$SECONDS
  env $vars HATARI_EXTRA="$extra" HD="$T/hd" bash -c '
    source "$0/scripts/hatari-common.sh"
    SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy exec "$HATARI" "${HATARI_OPTS[@]}" \
      --sound off --fast-forward on --parse "$1/i.ini" --run-vbls "$2" --auto "C:\\VP.PRG"
  ' "$ROOT" "$D" $LAST > "$D/log" 2>&1 &
  pid=$!
  while kill -0 $pid 2>/dev/null; do
    if (( SECONDS - t0 >= LIMIT )); then kill $pid; echo "   $name: stopped after $LIMIT s"; break; fi
    sleep 1
  done
  wait $pid 2>/dev/null
  n=$(ls "$D"/v*.png 2>/dev/null | wc -l | tr -d ' ')
  bad=$(grep -c -E "Bad address|Invalid|Unrecognized|ERROR in the|non-alphanumeric" "$D/log")
  echo "== $name: $((SECONDS - t0)) s, $n captures out of $N$([ "$bad" -gt 0 ] && echo ", $bad debugger errors")"
  [ "$n" -gt 0 ] || { tail -20 "$D/log" >&2; continue; }
  "$PY" -I - "$D" "$OUT/$name.png" "$name" <<'EOF'
import sys, glob, os
from PIL import Image, ImageDraw
src, out, name = sys.argv[1:4]
files = sorted(glob.glob(os.path.join(src, "v*.png")))
W, H, C = 320, 200, 6
rows = (len(files) + C - 1) // C
sheet = Image.new("RGB", (C * W, rows * (H + 12) + 14), (40, 40, 40))
d = ImageDraw.Draw(sheet); d.text((4, 1), name, fill=(255, 255, 0))
for i, f in enumerate(files):
    im = Image.open(f).convert("RGB").resize((W, H))
    x, y = (i % C) * W, 14 + (i // C) * (H + 12)
    sheet.paste(im, (x, y)); d.text((x + 4, y + H), os.path.basename(f)[1:5] + " VBL", fill=(200, 200, 200))
sheet.save(out)
EOF
done
echo "contact sheets in $OUT"
