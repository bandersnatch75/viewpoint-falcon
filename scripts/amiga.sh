#!/bin/bash
# Runs the Amiga original (WHDLoad) in FS-UAE, without the Launcher (if the original game is on
# Amiga). Boot disk: emu/amiga/hd (copy of the one made by the Launcher, with WHDLoad and the
# game installed); Kickstart: emu/amiga/kick31.rom. F12 > Save state: states for the dynamic
# analysis (tools-py of modules/amiga-analysis in the kit: etat.py, amiga_screen.py).
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
A="$ROOT/emu/amiga"
CFG="$A/original.fs-uae"
cat > "$CFG" <<CFG
[fs-uae]
amiga_model = ${AMIGA_MODEL:-A1200}
kickstart_file = $A/kick31.rom
hard_drive_0 = $A/hd
CFG
exec /Applications/FS-UAE.app/Contents/MacOS/fs-uae "$CFG"
