#!/bin/bash
# The converters of the player's ROM set (src/conv): build/conv/INSTALL.PRG (Falcon; gcc 4.6.4 m68k-atari-mint:
# CROSS=folder of its bin, default the one of beast-ste-1m), vpconv-mac, vpconv.exe, vpconv-linux (mingw, zig).
# Usage: scripts/conv-build.sh [tos|pc]      AUTORUN=1: INSTALL.PRG without keys (tests)
cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." || exit 1
make -s || exit 1
CROSS="${CROSS:-$HOME/Projets/beast-ste-1m/tools/cross-mint/bin}"
B=build/conv; mkdir -p "$B"
SRC="src/conv/conv.c src/conv/zip.c src/conv/install.c"
if [ "$1" != pc ]; then
  F="-m68030 -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -Wall -I build/data -I build/data4 ${AUTORUN:+-DAUTORUN}"
  "$CROSS/m68k-atari-mint-as" -m68030 -o "$B/crt0.o" src/conv/crt0.s || exit 1
  O="$B/crt0.o"
  for f in $SRC src/conv/plat_tos.c; do
    o="$B/$(basename "$f" .c).o"; O="$O $o"
    "$CROSS/m68k-atari-mint-gcc-4.6.4" $F -c -o "$o" "$f" || exit 1
  done
  "$CROSS/m68k-atari-mint-gcc-4.6.4" -m68030 -nostdlib -nostartfiles -s -o "$B/INSTALL.PRG" $O -lgcc || exit 1
  ls -la "$B/INSTALL.PRG"
fi
if [ "$1" != tos ]; then
  P="$SRC src/conv/plat_pc.c"
  cc -O2 -Wall -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -I build/data -I build/data4 -o "$B/vpconv-mac" $P || exit 1
  x86_64-w64-mingw32-gcc -O2 -Wall -static -s -I build/data -I build/data4 -o "$B/vpconv.exe" $P || exit 1
  zig cc -target x86_64-linux-musl -O2 -s -I build/data -I build/data4 -o "$B/vpconv-linux" $P || exit 1
  ls -la "$B"/vpconv*
fi
