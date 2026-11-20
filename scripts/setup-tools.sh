#!/bin/bash
# Reinstalls the tools of the project: lhasa (brew), vasm + vlink (built into tools/bin), EmuTOS.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
command -v lha >/dev/null || brew install lhasa
mkdir -p "$ROOT/tools/src" "$ROOT/tools/bin" "$ROOT/emu/rom"
cd "$ROOT/tools/src"
[ -x "$ROOT/tools/bin/vasmm68k_mot" ] || {
  curl -fsSL http://sun.hasenbraten.de/vasm/release/vasm.tar.gz | tar xz
  make -C vasm CPU=m68k SYNTAX=mot -j8 >/dev/null && cp vasm/vasmm68k_mot "$ROOT/tools/bin/"; }
[ -x "$ROOT/tools/bin/vlink" ] || {
  curl -fsSL http://sun.hasenbraten.de/vlink/release/vlink.tar.gz | tar xz
  make -C vlink -j8 >/dev/null && cp vlink/vlink "$ROOT/tools/bin/"; }
[ -x "$ROOT/tools/bin/a56" ] || {  # DSP56001 assembler (Quinn Jensen), Debian source and patches
  command -v /opt/homebrew/opt/bison/bin/bison >/dev/null || brew install bison
  mkdir -p a56dl && cd a56dl
  D=https://deb.debian.org/debian/pool/main/a/a56
  curl -fsSL "$D/a56_1.3+dfsg.orig.tar.gz" | tar xz
  curl -fsSL "$D/a56_1.3+dfsg-9.debian.tar.xz" | tar xJ
  cd a56-1.3+dfsg && chmod -R u+w .
  for p in $(cat ../debian/patches/series); do patch -p1 -s < ../debian/patches/$p; done
  F="cc -std=gnu89 -w -Wno-error=int-conversion -Wno-error=incompatible-pointer-types -Wno-error=incompatible-function-pointer-types"
  make YACC="/opt/homebrew/opt/bison/bin/bison -y" CC="$F" HOSTCC="$F" >/dev/null 2>&1
  cp a56 "$ROOT/tools/bin/"; cd "$ROOT/tools/src"; }
[ -f "$ROOT/emu/rom/emutos.img" ] || {
  cd "$ROOT/emu/rom"
  curl -fsSL -o emutos.zip https://downloads.sourceforge.net/project/emutos/emutos/1.4/emutos-512k-1.4.zip
  unzip -o -q emutos.zip && cp emutos-512k-1.4/etos512fr.img emutos.img; }
echo "Tools OK"
[ -x "$ROOT/tools/venv/bin/python" ] || {
  python3 -m venv "$ROOT/tools/venv" && "$ROOT/tools/venv/bin/pip" install -q capstone pillow numpy; }
echo "Python venv OK"
