# Viewpoint -> Atari Falcon030 / TT030

Port ("bring your own ROM") of Viewpoint (Neo Geo, Sammy / Aicom 1992) to the
Atari Falcon030 (then TT030, CT60), tested under Hatari on macOS. Project built with the atari-port-kit (/Users/laurent/Projets/atari-port-kit):
the method is in `/Users/laurent/Projets/atari-port-kit/FRAMEWORK.md`. Code, comments, docs and commit messages in English;
explain the choices to the owner in French.

## Commands
- `make`: assembles `src/*.s` -> `build/VP.PRG` (the launcher, src/vpboot.s: the screen of the machine first,
  src/hardware.i, 3 s, with the version: `release.sh` checks it; then VP4.PRG on a stock Falcon, VP6.PRG
  with a 68040/060, a TT or fast RAM), `build/VP6.PRG` (the 6-plane game, data
  in `build/data/`, `emu/hd/DATA/` = `DATA\` on the Falcon), `build/VP4.PRG` (the 4-plane game, data in
  `build/data4/`, `emu/hd/DATA/P4/`) and `build/tests/*.PRG` (test variants of the 6-plane game, tools);
  the programs are copied to `emu/hd/` (= drive C: of the Falcon). **To see the 6-plane game run
  VP6.PRG** (VP.PRG under the default Hatari, 16 MHz: VP4.PRG). `P4=1 scripts/kit-test.sh FOLDER`:
  the kit with the 4-plane variants. docs/decisions.md (2026-11-29, 2026-11-30).
- `scripts/release.sh VERSION`: the archive in `build/release/` (VP.PRG, VP4.PRG, VP6.PRG, INSTALL.PRG,
  README.TXT, the PC converters), audited against the ROMs. No table of the ROM is assembled into the programs:
  `make_vp.py` puts them in VP.DAT (`tab()`, `vptab.i` in the bss).
- `scripts/release-check.sh RELEASE_FOLDER`: before / after each release, the published VP.PRG under
  Hatari in the 4 key configurations (16 MHz: VP4.PRG, 32 MHz + fast RAM: VP6.PRG; RGB / VGA), keys
  pressed by the debugger, contact sheets in `shots/rcheck/` (look at them all). `LOCAL=1`: before the
  tag, against this tree's build.
- The player's converter: `src/conv` in C, the twin of `make_vp.py` (**any change of `make_vp.py`'s output
  goes into `conv.c` too**, both modes: 6 and 4 planes): `scripts/conv_test.sh` (same files to the byte, on the
  Mac), `scripts/conv-build.sh` (INSTALL.PRG, vpconv for Mac / Windows / Linux), `scripts/conv_fat.sh` (first
  start of VP.PRG on a FAT16 image; `ACCEL=1`: an accelerated Falcon, `ACCEL=60`: a 68060). Each game runs INSTALL.PRG by itself
  when its `VPID.DAT` (DATA\, DATA\P4\) is missing or of another version.
- `scripts/run.sh [PROG.PRG]`: Hatari in a window (interactive use); `JOYPAD=1`: joypad A
  emulated on the keyboard.
- `scripts/shot.sh [PROG.PRG] [VBL] [out.png]`: capture without a window after N VBLs (50/s), in
  `shots/`. **Always use it to check a visual change**, then read the PNG. The EmuTOS boot takes
  >200 VBLs: capture at 400 at least.
- `scripts/series.sh PROG.PRG VBL COUNT [STEP]`: series of captures (animation frame by frame,
  with an AUTOTEST variant).
- `scripts/keytest.sh PROG.PRG CODE`: holds a key down (decimal ST code, 77 = right) and captures
  2 frames. Always make a control run with a key without effect (30 = A).
- `scripts/freeze.sh [folder]`: reference captures (`-DFREEZE=n`); `tools-py/compare_png.py ref
  other`: same rendering to the pixel?
- `tools-py/audit_release.py [--head] [--window 12] [--orig FOLDER] [FILE or FOLDER...]`: before publishing, every window
  of the original's data (`orig/` and `--orig` folders) searched in the git history and the files given (exit code 1 if found).
- `scripts/bench.sh PROG.PRG`: measure written to the TOS console (Hatari `--conout 2`).
  **Profile before optimising.**
- `scripts/sound.sh PROG.PRG [VBL] [out.wav]`: records the sound (Hatari AVI -> WAV).
- `scripts/memtrace.sh PROG.PRG VBL...`: memory `$3e0-$3ff` of a `-DDEBUG_MEM` version.
- `scripts/kit-test.sh`: kit for a real machine in `kit-test/`; **tests on real hardware:
  `docs/hardware-tests.md`, to extend with each feature that depends on the hardware**.
- `scripts/amiga.sh`: the original in FS-UAE (if Amiga); F12 > Save state for the analysis.
- `scripts/setup-tools.sh`: reinstalls the tools (vasm, vlink, a56, EmuTOS, Python venv).
- Variants: {{VARIANTS}} (list kept up to date: name, options, what it is for).

## Tools
- Assembler: vasm (Motorola syntax, `tools/bin/vasmm68k_mot`), direct TOS output (`-Ftos`).
- DSP56001: a56 (`tools/bin/a56`), through `tools-py/dsp.py`. a56: no local labels, `movec`
  for the `m` registers, an address register is usable one instruction after it is loaded
  (pipeline).
- Emulator: `/Applications/Hatari.app` (v2.6.1). Options in `scripts/hatari-common.sh`:
  Falcon 16 MHz, 14 MB, RGB PAL 50 Hz, EmuTOS 1.4 FR. `MONITOR=vga`, `MACHINE=tt`,
  `CPULEVEL=6 CPUCLOCK=32` (68060), `MEMSIZE=4`, `HATARI_EXTRA="--addr24 off --ttram 64"`.
- Python: `tools/venv/bin/python` (capstone, pillow, numpy). Tools in `tools-py/`.
- Original: {{ORIGINAL_TOOLS}} (emulator, archive, where the original game is).
- Analysis of the original: `docs/analysis.md` (to keep up to date).

## Layout
- `src/`: 68030 assembler sources (`falcon.i`, `ikbd.i`, `lzb.i`: base of the kit)
- `scripts/`: build, run, captures, measures
- `tools-py/`, `tools-c/`: analysis, conversion and compression tools
- `docs/`: analysis of the original, decisions, measures, tests on real hardware
- `orig/`, `assets/extracted/`, `assets/etat/`, `emu/amiga/`: data of the original game, saved
  states, ROM - **gitignored, never commit**

## Architecture decisions (to follow)
1. **Game logic at a fixed 50 Hz**, independent of the display: one "tick" per 50 Hz VBL
   (`clock50`). Since 2026-12-17, `tick60` (vp.s `tick_rate`: 60 Hz display with a 68040/060, or asked for):
   one tick per 60 Hz VBL = one original frame; the counts in 50 Hz ticks go on only when `tick_50` is set. All speeds, timers and animations in 50 Hz ticks (the values of the original are
   kept as they are). Never write logic "per displayed frame".
2. **Rendering separate from the logic**, organised by layer: the logic produces a state, the
   rendering draws it. Going from 25 to 50 fps must remain work on the rendering only.
3. **Engine**: {{ENGINE}} (decision taken after a measured prototype: see `docs/prototype.md`).
4. **Roadmap**: first a version faithful to the original (14 MB, few compromises), "Quality"
   reference rendering identical to the pixel; then 4 MB variant, 50 fps, TT, CT60. Do not close
   these doors (data that can be precomputed at loading time, rendering by layer).
{{DECISIONS}}

## VGA monitor, TT030, CT60
Common base (`falcon.i`, see the kit): the game is written for RGB/TV PAL 50 Hz, converted at
startup for VGA (`screen_mode`, `vga_margin`, `clock50` on `$4ba`/4, `vsync` skips one VBL in
6). Desktop in NTSC (real Falcon, original TOS 4.04): `VsetScreen(.., 3, mode)` keeps the PAL bit
of the desktop (60 Hz: logic and music 20 % too fast); `set_pal_mode` (falcon.i: VsetMode after
each VsetScreen that changes the mode) sets the rate asked. Since 2026-12-18 an NTSC desktop on RGB / TV
stays at 60 Hz (`desk_60`: VP6 with `tick60`, VP4 with 50 Hz ticks as in VGA) unless "5" is asked (VP.CFG,
command line: `want_50`). Safety net: `measure_vbl` (at startup)
counts 25 VBLs on Timer C and sets `vbl_60` as in VGA (`vbl_measured`; `-DVBL_60`,
`-DNO_VBL_MEASURE`, `-DTEST_VBL_MEASURE`: result at `$3e0`, `scripts/memtrace.sh`: 100 in RGB,
~84 in VGA). TT: same executable (cookie `_MCH`, `machine_tt`), drawn in 320x200 and copied in
TT low (`tt_show`), palette through `palette_addr` (never `$ff9800` directly). CT60:
`flush_caches`, `cpusha dc` before each screen change, no instruction missing from the 68060
(64-bit `mulu.l`, `movep`...). Never give the Videl the address of a buffer in fast RAM
(`fast_to_st`).

## Limits of Hatari (Falcon) to know
Videl rendered in one block per frame: no raster effect (palette or address changed during the
frame has no effect), `$ff820e` ignored, `VWRAP` taken as the displayed width, no bus stealing
by the video (optimistic measures), 68030 instructions run from the caches counted little or
nothing (a register loop x 28 faster than a real Falcon, BLITBNCH.PRG; profiles underweigh the
computing), speed of a 68060 not representative, joypad not simulated
(port A). The engine renders each frame in software; the rest is checked on real hardware
(`RASTEST.PRG`, `BANCMEM.PRG`, `docs/hardware-tests.md`).

## Falcon conventions
- Visible window: {{WINDOW}} (`WIN_X0`, `WIN_W`, `WIN_H` of `falcon.i`); all drawing is clipped
  to the window.
- VP6 is 320x240 (VP_PLAY_H = 224 lines of game, no crop, the HUD's 16 lines below; `rgb_lines` in falcon.i), VP4
  320x200 (184 + 16, the original's lines from 12): always PLAY_H, SCR_H, VP_Y_CROP, never 184 / 200 / 12.
- 8-bit 320x200 video: interleaved planes (8 words per group of 16 px, 320 bytes per line),
  VsetMode mode `$23` (BPS8|PAL), palette saved/restored. Screens in ST-RAM (Mxalloc mode 0),
  aligned on 256; data in any memory (mode 3).
- Each program does `include "falcon.i"` and defines `main` (a6 = screen, supervisor).
- Keyboard and joystick: `src/ikbd.i` (ACIA interrupt): `joy1`, `keys`, `joy_all`. The TOS path
  (`Kbdvbase`/`joyvec`) received nothing in Hatari + EmuTOS.
- Constants shared by Python and the assembler: generated in `build/data/*.i`, never copied.
- numpy data for the Falcon: always `.astype(">u2")` (a scalar or an `np.concatenate` goes back
  to little-endian).
- Data by table (compressed `.DAT`, `lzb.i`), read during the loading screens like the
  original; the code reaches it through pointers.
- vasm: **do not use `elseif`** (always taken as true); an expression of several symbols defined
  further down may be computed wrongly (check in a `-L` listing); avoid labels that are
  directives (`image`, `text`...); check that a variant differs (`md5` of the .PRG).
- Video address: write `$ff8201`, `$ff8203`, then `$ff820d` (otherwise the low byte is reset
  to 0).
- MFP under TOS: software end of interrupt (`bclr #n,$fffffa0f/11`).
- Code comments in English, plain ASCII (tool compatibility).
