# Common Hatari options (atari-port-kit): Falcon030 16 MHz, 14 MB ST-RAM, RGB screen (PAL 50 Hz),
# EmuTOS (MONITOR=vga: VGA screen; CPULEVEL=6 CPUCLOCK=32: 68060 like a CT60; MACHINE=tt: TT),
# and the emu/hd folder seen as drive C:. The arrows arrive as keys of the Atari keyboard (no
# joystick emulation by Hatari: path tested by scripts/keytest.sh).
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"   # (zsh: $0 is the sourced file)
HATARI="${HATARI:-/Applications/Hatari.app/Contents/MacOS/Hatari}"
if [ "${MACHINE:-falcon}" = tt ]; then
  # MACHINE=tt: TT030 32 MHz, 4 MB of ST-RAM + 64 MB of TT-RAM, colour monitor (VGA)
  HATARI_OPTS=(
    --machine tt --cpulevel 3 --cpuclock 32 --memsize "${MEMSIZE:-4}" --addr24 off
    --ttram "${TTRAM:-64}" --monitor "${MONITOR:-vga}"
  )
else
  HATARI_OPTS=(
    --machine falcon --dsp emu --cpulevel "${CPULEVEL:-3}" --cpuclock "${CPUCLOCK:-16}"
    --memsize "${MEMSIZE:-14}" --monitor "${MONITOR:-rgb}"
  )
fi
HATARI_OPTS+=(
  --tos "$ROOT/emu/rom/emutos.img"
  --harddrive "${HD:-$ROOT/emu/hd}" --gemdos-drive C
  --confirm-quit off --statusbar off --crop on --borders off
)
# HATARI_EXTRA: more options (e.g. "--ttram 64 --cpu-exact off")
HATARI_OPTS+=(${HATARI_EXTRA})
