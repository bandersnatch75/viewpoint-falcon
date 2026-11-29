# Measures

## 2026-11-21: middle of stage 1, Falcon030 16 MHz (Hatari)

Method: `scripts/profile.sh [tick]` builds a PERF variant (`-DPERF=tick`: scripted
stick, invulnerable ship, firing) that measures a window of 500 ticks (10 s) from that
stage tick (images shown, time in logic and in draw with the 200 Hz counter, objects
alive), and profiles 300 VBLs of it with the Hatari CPU profiler (`tools-py/prof_sum.py`:
self cycles per routine). Hatari does not slow the CPU for the video fetches: a real
Falcon is slower, above all in the routines bound by ST-RAM (floor copy, sprites).

In-game windows (500 ticks each):

| From tick | Images/s | Logic per tick | Draw per image | Objects alive |
|-----------|----------|----------------|----------------|---------------|
| 2000 | 23.7 | 4.4 ms | 24.6 ms | 8.6 |
| 3500 | 16.0-16.5 | 7.6 ms | 30.8 ms | 19.7 |
| 5000 | 18.1 | 5.3 ms | 31.8 ms | 15.4 |

Profile around tick 3600 (81 images in 5 s, 61.7 ms per image):

| Part | Share | Per image | Per tick |
|------|-------|-----------|----------|
| floor copy (`draw_floor`) | 24.8 % | 15.3 ms | |
| sprites (`draw_tiles`, `draw_set`, `draw_po`, `draw`) | 26.8 % | 16.6 ms | |
| waiting for the VBL (`stop` in the TOS Vsync) | 10.9 % | 6.7 ms | |
| TOS interrupts (VBL, 200 Hz timer) | 1.0 % | 0.6 ms | |
| object scripts (`vm_*`) | 11.5 % | | 2.3 ms |
| hit tests (`obj_hit`, `hit_pool`, `box_test`...) | 8.8 % | | 1.8 ms |
| floor cells built while scrolling (`floor_cell`) | 7.4 % | | 1.5 ms |
| loops of `logic` (lateral shift, positions, waves...) | 3.8 % | | 0.8 ms |
| state handlers, weapons, player, controls | 3.5 % | | 0.7 ms |

- The logic takes about 7.3 ms of each 20 ms tick: 36 % of the CPU, whatever the
  image rate. When the images get slower, each one carries more ticks of logic.
- Sprites: about 190 tiles per image; the shifted case (two screen groups) runs 75 % of
  the rows. Tile rows in the bank: 23.5 % empty, 38.2 % opaque, 38.3 % partial.
- The TOS is needed for the VBL interrupt (Vsync, `clock50` on its 200 Hz counter),
  `Setscreen` and the file loading; its own work is about 1 % of the CPU.
- In Hatari the Videl runs at 60 Hz here (profile header, 6 VBLs per 5 ticks) although
  the game asks for PAL 50 Hz: the logic stays at 50 ticks/s, but the wait for the VBL
  is shorter than on a 50 Hz screen.

Opportunities, by gain for the effort:
1. Triple buffering: draw the next image while the last one waits for its VBL
   (10.9 % here, about 10 ms per image at 50 Hz).
2. Floor copy of planes 0-5 only: planes 6-7 are always 0 (6-plane sprites, HUD colours
   62-63), so 4 of the 16 bytes of each group are copied for nothing (-25 % of
   `draw_floor`, about 3.8 ms per image); with 6-plane ring buffers, `floor_cell` writes
   25 % less too and the buffers shrink from 3.4 to 2.5 MB.
3. Sprites: unroll the 6-plane loop and drop the per-row push/pop of the counter (stack
   in ST-RAM); trim the empty rows of each tile at build time; write opaque aligned rows
   without reading the screen; tile and line offsets precomputed (no `mulu` per tile).
4. Hit tests: skip the empty pools (no bomb: 16 slots; free shots), test v first, no
   `movem` per box: most of the 1.8 ms per tick.
5. Object scripts: fewer registers saved per call (`vm_frame`, `obj_state`, `obj_hit`
   save 12 registers each), cheaper dispatch.
6. `floor_cell`: fewer bus accesses per pre-shifted cell (with point 2), cells spread
   over the ticks.
7. `logic`: lists of the active slots instead of scanning every slot each tick.

## 2026-11-21: after the optimisations

Rendering identical to the pixel (6 frozen captures of the scripted game, ticks
300-5000), `VMT.PRG` identical on its 237 cases. The frozen captures missed a bug of
the 6-plane floor (buffer of the fine shift taken at `FLOOR_SHIFT/$4000`, no longer a
whole number with 624-byte lines: the floor jumped between shifts in play); caught in
Hatari, fixed, then checked on a series of consecutive VBLs (`scripts/series.sh`).

| From tick | Images/s before | after | Logic per tick (before / after) |
|-----------|-----------------|-------|----------------------------------|
| 2000 | 23.7 | 42.3 | 4.4 / 4.1 ms |
| 3500 | 16.5 | 23.8 | 7.6 / 7.9 ms |
| 5000 | 18.1 | 27.7 | 5.3 / 5.3 ms |

Draw of one frozen image (`-DFREEZE=n -DDRAWBENCH=1`: 50 draws of the same
image, deterministic):

| Tick | Before | After |
|------|--------|-------|
| 2100 | 27.5 ms | 20.7 ms |
| 3600 | 30.7 ms | 23.8 ms |
| 5000 | 25.7 ms | 22.4 ms |

What each opportunity gave:
1. Triple buffering: no wait for the VBL any more (about +22 % images at tick 3500).
2. Floor copy of planes 0-5 (6-plane ring buffers, 12 bytes per group): 14.9 -> 11.2 ms
   per image; the screens are cleared once at start (planes 6-7 never drawn).
3. Sprites: fully transparent rows skipped, two planes per long, opaque aligned rows
   written without reading the screen, no push/pop per row. The cost is the ST-RAM
   accesses (a long costs two words): fewer instructions do not help by themselves.
   Unrolled row loops were slower: on the 68030 (256-byte direct-mapped i-cache) they
   shared cache lines with the code run for each tile, 10 % of their instructions
   missed; small loops stay in the cache.
4. Hit tests: empty pools skipped, one-box objects without `movem`.
5. `vm_frame_raw` in the object loop (the caller saves 3 registers instead of 12),
   quick exits of `obj_state` and `obj_hit` before saving registers: about -4 % logic.
6. `floor_cell` with two planes per long: slower (+8 % logic), not kept.
7. Loops bounded by the last slot in use: no measurable gain, not kept.

The logic (about 36 % of the CPU at tick 3500) is now the largest part after the
sprites; the floor copy is bound by the ST-RAM bandwidth (only a hardware scroll would
remove it, not testable in Hatari).

## BANCMEM on a real Falcon (2026-11-28, stock Falcon030 16 MHz, CT60 inactive, RGB; kit v0.9.1)

| measure | 8-bit screen (256 colours) | 16-bit screen (true colour) |
|---|---|---|
| compute (registers) | 4.5 MIPS | - |
| write ST-RAM | 5752 KB/s | 5350 KB/s |
| read ST-RAM | 4532 KB/s | 4252 KB/s |
| copy window 57.6 KB ST->ST | 18.6 ms | 20.2 ms |
| copy 16-bit screen ST->ST | 43.0 ms | 46.1 ms |
| chunky->planes window to ST | 165.0 ms | 176.6 ms |
(no fast RAM: the fast RAM lines empty.)

## 2026-11-28: stage 1 with the sound, the display list (Hatari, 16 MHz)

`scripts/profile.sh 3500` (fixed: the Videl at 50 Hz, one VBL per tick; the program's symbols by its
text address): 17.9-18.2 images/s, logic 9.2 ms per tick, draw 29.6 ms per image, 22 objects.
Profile: sprites (`draw_tiles`) 25 %, floor copy 21 %, floor cells 7 %, object scripts (`vm_*`)
12 %, hit tests 10 %, sound on the 68030 (Z80 driver, YM registers, sending) 9 %, `logic` 5 %.
Without the sound (`-DNOSOUND`): 22.4 images/s. The real machine's measures: hardware-tests.md P.

## 2026-11-28: the real Falcon (stock 16 MHz, RGB) against Hatari

Measuring programs of the kit (hardware-tests.md P). Drawing x 1.7 to 2.3 (ST-RAM shared with
the Videl), logic x 1.5 to 1.8. Middle of stage 1 (tick 3500): logic 15.3 ms per tick (12.6 without
the sound), draw 65 ms per image (52.5): 500 ticks take 15.8 s, the game runs at 63 % of its speed
with 7.9 images/s (4 ticks per image, the cap). Without the sound: 12.9 s (78 %), 9.7 images/s.
The logic and the sound alone take 77 % of each 20 ms tick there: drawing faster is not enough,
the logic (object scripts, hit tests, floor cells) and the sound's 68030 part come first.

## 2026-11-28: the logic (Hatari, tick 3500, without the sound)

The real Falcon has its caches on (CACR $3111 left by TOS 4.04; forcing them changes nothing).
Logic per tick, Hatari: about 7.6 ms spread over twenty routines: floor cells 1.35 ms, `logic`
1.05, `obj_hit` 0.75, `vm_tick` 0.67, `vm_step` 0.64, hit boxes and pools 0.85, `vm_sincos`,
`vm_beh`, `vm_frame`, `vm_test` 0.2-0.26 each, `obj_state` 0.16. No hot loop: calls, saved
registers, tests of each slot.
- `hit_pool`: a one-box object's box placed once, `box_test` inline: 8.3 -> 7.9 ms per tick
  (same images to the pixel: the scripted game frozen at ticks 600-5500).
- Not done, with why: the floor cells without the 20 repeated groups (draw_floor would copy
  group by group across the ring's end: more than it saves under Hatari); the display pass
  (E_X, E_Y, E_FRAME) once per image instead of per tick (the explosions take the position of
  the tick before: not exact); the motion's sine and cosine (the polar mode already turns
  linear, the arcs need them each frame).

## 2026-11-28: the sound on the real Falcon

`VPP35` (tick 3500): sound 3.2 ms per VBL (16 % of the time): the driver with its YM register
writes 1.6 ms, the frame's building (ym_frame: ADPCM accounting, items) 0.6 ms, the sending to
the DSP 1.0 ms (Hatari: 2.3, 1.2, 0.6, 0.5). The sending is at the host port's minimum: about 290
words per VBL, 3 byte writes each (the port is 8 bits) and one test of the transmit flag (the DSP
reads each word in a fast interrupt; without the test a word could be lost behind a `rep`). The
rest is spread over the translated Z80 driver and the YM layer (checked to the bit against the
Python model): a few calls each per VBL, no loop to speed up.

## 2026-11-28: the BLiTTER, and Hatari's 68030 timing (BLITBNCH.PRG on the real Falcon)

Floor copy (184 x 20 groups): 68030 14.9 ms, BLiTTER 15.5 (HOG) and 16.5 (shared). The 68030 does
not run while the BLiTTER has the bus, even from its caches: copy + work 45.3 ms, the BLiTTER
copying during the work 46.2; work in registers 141.6 ms, with the BLiTTER 158.0. The BLiTTER
brings nothing for the floor.
Hatari gave 11.1 (copy), 5.6 (memory work) and 5.0 ms (work in registers): its 68030 counts
little or nothing for instructions run from the cache (x 28 on the register loop, x 5 on the
memory work, x 1.3 on the copy). Its profiles weigh the memory-bound code (copies, sprites) and
underweigh the computing (multiplies, shifts, branches): the real machine's measures decide.

## 2026-11-29: profile of the real Falcon (VPR35.PRG, PROF.DAT, tools-py/prof_real.py)

Middle of stage 1 (tick 3500), 33671 samples of Timer A (about 2 kHz) over the 500 ticks:
drawing 41.6 %, logic 37.6 %, sound 17.8 % (Hatari: 46, 40, 11): the same shape, the sound
heavier (the DSP's host port). Routines: sprites (`draw_tiles`) 25.7 % (of which its shifted row
loop about 22 %), floor copy 12.5 %, floor cells 8.3 %, sending to the DSP 5.5 %, `logic` 5.4 %,
hit tests about 9.9 % (`obj_hit` 3.2, `hit_boxes_test` 2.1, `hit_pool` 2.1, `obj_hit_chain` 1.3,
`box_test` 0.6, `obj_boxes` 0.6), object scripts about 9 % (`vm_tick` 2.9, `vm_step` 2.6, `vm_beh`
1.2, `vm_sincos` 1.1, `vm_frame` 0.9), the YM layer about 6 %, the joypad's reading 0.6 %.

## 2026-11-29: what the music costs (Hatari, tick 3500)

`-DNO_MUSIC` (the music codes $21-$2F dropped, the effects kept): sound 1.1 ms per VBL instead of
2.2 (driver and YM registers 0.5 instead of 1.2, sending 0.2 instead of 0.4); 20.6 images/s
against 18.5 with the music and 23.1 without any sound. The music is half of the sound's cost;
the effects alone keep the other half (the frame's building, their FM and ADPCM-A).

## 2026-11-29: the candidates measured on the real Falcon (RUNALL.PRG)

Tick 3500, the window's time (logic + draw): VPP35 15.5 s (game at 64 %), VPP35H 15.4 s (the
colliders' box, `-DOPT_HIT`: logic -4 %, -1 % in all: kept as a variant), the floor ring without
its repeated columns 15.8 s (+2 %: the copy across the ring's end costs more than the cells save),
the sprites' shifted rows unrolled +3 % (VPD36 54.1, unrolled 55.7 ms): both removed. None of
them helps much: the stock Falcon is at its limit in the busy parts. The game keeps slowing down
there (`MAX_TICKS` = 4: at most 4 ticks per image, then slower), as an arcade board does: skipping
more images would keep the speed but make the enemy shots jump too far between images.
