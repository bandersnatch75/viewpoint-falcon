#!/bin/bash
# VP.PRG without data, INSTALL.PRG (AUTORUN) run by the game it starts, on a real FAT16 image, through the file system
# of the Atari side (EmuTOS, IDE): Hatari's GEMDOS drive hides path errors.  The data files it makes are compared with
# the build's: a stock Falcon (VP4.PRG: DATA\P4 and the sounds), ACCEL=1 a 32 MHz one with fast RAM (VP6.PRG: DATA),
# ACCEL=60 a 68060 with fast RAM (the same; an instruction missing from the 68060 stops the converter there).
# FILES=1: the ROMs as files in VIEWPOIN instead of the zip.  Usage: scripts/conv_fat.sh    (VBLS=n: length of the run)
source "$(dirname "${BASH_SOURCE[0]:-$0}")/hatari-common.sh"
cd "$ROOT" || exit 1
AUTORUN=1 scripts/conv-build.sh tos >/dev/null || exit 1
D="$(mktemp -d)"
hdiutil create -quiet -size "${SIZE:-80m}" -type UDTO -layout MBRSPUD -fs "MS-DOS FAT16" -volname VPFAT "$D/d.cdr" || exit 1
M=$(hdiutil attach -nobrowse "$D/d.cdr" | tail -1 | cut -f3)
mkdir "$M/AUTO"; cp build/VP.PRG "$M/AUTO/"; cp build/VP4.PRG build/VP6.PRG build/conv/INSTALL.PRG "$M/"
if [ -n "$FILES" ]; then mkdir "$M/VIEWPOIN"; cp emu/mame/roms/viewpoin/* "$M/VIEWPOIN/"
else (cd emu/mame/roms/viewpoin && zip -q "$D/VIEWPOIN.ZIP" ./*); cp "$D/VIEWPOIN.ZIP" "$M/"; fi
hdiutil detach -quiet "$M"
echo "screenshot $ROOT/shots/conv_fat${ACCEL}.png" > "$D/s.ini"	# (at the end: the game)
echo "b VBL = $(( ${VBLS:-36000} - 50 )) :trace :once :file $D/s.ini" > "$D/i.ini"
CPU=(--cpulevel 3 --cpuclock 16)
[ -n "$ACCEL" ] && CPU=(--cpulevel 3 --cpuclock 32 --ttram 64 --addr24 off)
[ "$ACCEL" = 60 ] && CPU=(--cpulevel 6 --cpuclock 32 --ttram 64 --addr24 off)
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy "$HATARI" --machine falcon --dsp emu "${CPU[@]}" --memsize "${MEM:-14}" \
  --monitor rgb --tos "$ROOT/emu/rom/emutos.img" --ide-master "$D/d.cdr" --gemdos-drive skip --confirm-quit off \
  --statusbar off --sound off --fast-forward on --conout 2 --parse "$D/i.ini" --run-vbls "${VBLS:-36000}" </dev/null > "$D/log" 2>&1
tr '\r' '\n' < "$D/log" | LC_ALL=C sed 's/\x1b[A-Za-z]//g' | grep -a "[A-Za-z]" | grep -av "INFO\|WARN\|ERROR\|natfeat\|NF_\|unit \|hda:" | tail -16
M=$(hdiutil attach -nobrowse "$D/d.cdr" | tail -1 | cut -f3)
mkdir -p "$D/dat/P4"; cp "$M"/DATA/*.DAT "$D/dat/"; cp "$M"/DATA/P4/*.DAT "$D/dat/P4/" 2>/dev/null; hdiutil detach -quiet "$M"
tools/venv/bin/python - "$D/dat" "${ACCEL:+6}" <<'P'
import os, sys
sys.path.insert(0, "tools-py")
import lzb
bad = 0
snd = ["SNDV.DAT", "SNDM1.DAT", "SNDQ.DAT"]
files = sorted(f for f in os.listdir("emu/hd/DATA") if f.endswith(".DAT")) if sys.argv[2] else \
    snd + ["P4/" + f for f in sorted(os.listdir("emu/hd/DATA/P4"))]
for f in files:
    p = os.path.join(sys.argv[1], f)
    a = open(p, "rb").read() if os.path.exists(p) else b""
    b = open("emu/hd/DATA/" + f, "rb").read()
    a = a[12:] if a[:4] == b"LZB0" else a
    b = lzb.unpack_in_place(b) if b[:4] == b"LZB1" else b
    bad += a != b
    if a != b:
        print(f, "DIFFERENT or missing")
other = "P4" if sys.argv[2] else "."
extra = [f for f in os.listdir(os.path.join(sys.argv[1], other)) if f.endswith(".DAT") and f not in snd]
print(f"data files ({len(files)}): all identical" if not bad else f"{bad} different",
      f"; the other game's: {len(extra)} (none expected)")
bad += len(extra) > 0
sys.exit(bad > 0)
P
R=$?; rm -rf "$D"; exit $R
