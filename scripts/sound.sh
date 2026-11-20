#!/bin/bash
# Runs a program without a window, with sound, records an AVI video (picture + sound) for
# N VBLs, then extracts the sound as WAV to listen to it or compare it.
# Usage: scripts/sound.sh PROG.PRG [VBL] [out.wav]   (default: shots/<PROG>.wav)
source "$(dirname "$0")/hatari-common.sh"
PRG="$1"; VBL="${2:-600}"; OUT="${3:-$ROOT/shots/${PRG%.*}.wav}"
make -C "$ROOT" -s || exit 1
mkdir -p "$(dirname "$OUT")"
OUT="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
TMP="$(mktemp -d)"
SDL_VIDEODRIVER=dummy "$HATARI" "${HATARI_OPTS[@]}" \
  --sound 49170 --sound-sync on --fast-forward off --avirecord on --avi-file "$TMP/sound.avi" \
  --run-vbls "$VBL" --auto "C:\\$PRG" > "$TMP/log.txt" 2>&1
"$ROOT/tools/venv/bin/python" "$ROOT/tools-py/avi_sound.py" "$TMP/sound.avi" "$OUT" || {
  tail -20 "$TMP/log.txt" >&2; rm -rf "$TMP"; exit 1; }
rm -rf "$TMP"
