# Viewpoint for the Atari Falcon030

An unofficial, non-commercial port of **Viewpoint** (Neo Geo, Sammy / Aicom, 1992) to the Atari
Falcon030: the six stages, the ending, the ranking, the music and the sounds. The objects run the
original's scripts on a 68030 interpreter; the isometric renderer, the game logic and the sound
(68030 + DSP56001) are written for the Falcon.

**Bring your own ROM**: the programs and this repository contain no data of the original game. You
need your own MAME ROM set `viewpoin` (`viewpoin.zip`); a converter makes the data files of the game
from it, once, on the Falcon itself (about 4 minutes) or on a PC, a Mac or Linux (a few seconds).

## Install

Get the archive of the release, then, on the Falcon (14 MB): copy the folder `VIEWPT`, your
`viewpoin.zip` into it, and run `VP.PRG`: the first time it converts the ROMs, then the game
starts. On a PC or a Mac: put `viewpoin.zip` into
the folder `PC`, run the converter there, copy the folder `DATA` it makes next to `VP.PRG`. Controls
and details: [readme.txt](readme.txt).

## Building from source

macOS. `scripts/setup-tools.sh` installs the tools (vasm, a56, EmuTOS, a Python venv). Put the files
of the ROM set into `emu/mame/roms/viewpoin/`, then `make`: the programs land in `build/` and in
`emu/hd/` (drive C: of the Hatari emulator, `scripts/run.sh VP.PRG`). The converters (`src/conv`, in C)
need gcc for m68k-atari-mint, mingw and zig: `scripts/conv-build.sh`. `scripts/release.sh VERSION` makes
the archive in `build/release/` and checks that nothing of the ROMs is in it. The analysis of the
original and the decisions are in `docs/`.

## Credits

Viewpoint by Sammy and Aicom (1992). All graphics, music, sounds, texts and game design belong to
their authors and rights holders; this project is not affiliated with them.

Return to the desktop (its screen mode given back exactly on exit): the order and the waits of
the Videl save / restore of Miro Kropacek's (mikrosk) [ScummVM Atari backend](https://github.com/mikrosk/scummvm)
(`backends/graphics/atari/atari-graphics-asm.S`, 2023), itself after FreeMiNT; our own code.
