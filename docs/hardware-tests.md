# Tests on real hardware

The port is developed and checked under Hatari (Falcon 16 MHz, EmuTOS 1.4). This list gathers
what Hatari cannot guarantee, to be checked on real machines. It grows as the work goes on:
**each feature that depends on the hardware adds its tests here** (video, sound, cache,
timings, controls, accelerator, TOS 4.04).

Result: `OK`, `KO` (with a description, a photo or a video of the screen), `-` (not done).
Note for each session: machine, memory, TOS, monitor, accelerator card, disk.

(Model of the atari-port-kit: the generic tests of the base are already here; add those of the
game.)

## Test kit

Prepared by `scripts/kit-test.sh` in `kit-test/` (to copy into one folder of the disk):

| File | Contents |
|---|---|
| `VP.PRG` | the game as distributed |
| `BANCMEM.PRG` | tool: memory and display measures (section M); results in `MESURES.TXT` |
| `RASTEST.PRG` | tool: Videl raster effects (section R) |
| `*.DAT` | the data (in the same folder) |
| `README.TXT`, `TESTS.TXT`, `VERSION.TXT` | readme, this list, md5 and version |

## A. Startup and system

| No. | Test | How | Expected | Result |
|---|---|---|---|---|
| A0 | Started on a machine that is not a target (needs a Falcon or TT; `src/machcheck.i`, 2026-12-06) | run the program(s) of the zip on an ST or STE (or in an emulator) | its message, "Machine found", a key: the desktop again, no bombs | Hatari (`scripts/machine-test.sh`; TOS 1.04, 1.62, 2.06, 3.06, EmuTOS): OK; real ST / STE: - |
| A1 | Startup under TOS 4.04 (real TOS, not EmuTOS) | from the desktop | starts without bombs | - |
| A2 | Return to the desktop | Esc on each screen | desktop intact: resolution, colours, mouse, sound off | - |
| A6 | Colours (palette) | title screen, stage 1, compare with MAME | the red of the ship, the silver logo | KO (2026-11-28, v0.9.1): no red at all (blue, some yellow); RASTEST's bars right. Cause: `fade_to` (gameover.i) wrote the palette registers byte by byte, the red byte lost on a real Videl (Hatari takes it): now a long word per colour. To redo |
| A8 | Quit and start again (2nd run in the same session) | Esc in a game, then VP.PRG again from the desktop, 3 times | each start like the first one, with the sound | KO (2026-11-28, f660832): once a black screen locked, once a reset, once OK. Cause: `Dsp_ExecProg` assumes the TOS loader in the DSP, our program still ran there (beast, tempest, wingcommander: the same). Now `Dsp_ExecBoot` of `loader.a56`, then the program through it (`snd.i`); Hatari + TOS 4.04: 6 starts in a row OK (but also before: not reproduced there). OK on the real Falcon (2026-11-28, 2017743) |
| A9 | Fades (palette at the VBL of its picture) | end of the launch, fade-in of stage 1 | no band of the next picture's colours, no lines | OK (2026-11-28, f660832) |
| A3 | Memory detection | 14 MB, then 4 MB | version chosen as planned | - |
| A10 | The game made for the machine (since 2026-11-30: `VP.PRG` starts `VP4.PRG` or `VP6.PRG`, src/vpboot.s) | a folder with VP.PRG, VP4.PRG, VP6.PRG, INSTALL.PRG, viewpoin.zip and no DATA: VP.PRG on the stock Falcon (CT60 off), then with the CT60 | stock: INSTALL.PRG says "VP4.PRG (16 colours...)", makes DATA\P4 (and the sounds), the game in 16 colours; with the CT60: INSTALL.PRG again, "VP6.PRG (64 colours...)", DATA, the game in 64 colours with the big explosions. Then each start goes straight to its game | - |
| A11 | The screen of the machine (since 2026-12-05, `src/hardware.i`, shown by VP.PRG) | VP.PRG on the stock Falcon (real TOS 4.04), then with the CT60; RGB and VGA | the machine, the processor (68030, 16 MHz; the CT60: 68060), the TOS (4.04), the monitor, the memories, DSP: YES, GAME: VP4.PRG, 16 COLOURS (stock) / VP6.PRG, 64 COLOURS (CT60), VERSION 0.9.2; 3 s or a key, then the game | - |
| A4 | Reading the .DAT files on a real disk | IDE / CF / SCSI; time the loadings | no error; durations noted (Hatari: almost instant) | - |
| A5 | Started from a subfolder | kit in `C:\VP\` | the .DAT files are found | - |
| A6 | With accessories / AUTO (NVDI...) | usual setup | no conflict (IKBD and VBL hooked) | - |
| A7 | A key held when the program takes the keyboard (the TOS's click and repeat off from the start: `falcon.i`, conterm `$484`) | hold a key during the start of the program; then quit, and press a key on the desktop | no click, no noise in the program; the desktop's click and repeat back after the exit (a key held at the takeover: clicks until the next key) | Hatari + EmuTOS: OK; real TOS: - |

## B. Video, RGB / TV (PAL 50 Hz)

| No. | Test | How | Expected | Result |
|---|---|---|---|---|
| B1 | 320x200 screen, 256 colours | game | stable picture, black borders outside the window, no tearing | - |
| B2 | Colours | compare with the Hatari captures | same shades | - |
| B3 | Television | if possible | whole picture visible (overscan) | - |
| B4 | 50 Hz rate, desktop in NTSC | original TOS 4.04 (CT60 off), desktop in NTSC (60 Hz); run the game, read the rate in the monitor menu; time a sequence (music) | 50 Hz in the menu; same duration as in PAL and under Hatari (`set_pal_mode`: VsetMode after VsetScreen; otherwise `measure_vbl` sets `vbl_60`). On beast-falcon, without the fix: 60 Hz, game and music 20 % too fast | - |
| B5 | 60 Hz in RGB (since 2026-12-17) | CT60, TOS 4.04: key 6 on VP.PRG's screen, the game, Esc; start again; then key 5. Also VGA with the CT60 | the choice shown and kept (VP.CFG); a steady 60 Hz picture, the scrolling without jerks, the music at its usual speed; the desktop back in its own mode | - |
| B6 | 240 lines (VP6, since 2026-12-17) | RGB monitor and TV at 50 and 60 Hz, VGA, TT; then Esc | the score's two rows whole at the bottom, the top of the picture too (a TV may hide some lines), no jump of the picture; the desktop back in its own mode | - |

## C. Video, VGA (60 Hz)

| No. | Test | How | Expected | Result |
|---|---|---|---|---|
| C1 | 320x240 screen (doubled lines) | game | centred picture, clean black bands (black above and below the picture, not the desktop colour: `clear_margins`) | - |
| C2 | Speed of the game and the music | time a sequence in VGA and in RGB | same durations (`clock50`) | - |
| C3 | Smoothness | scrolling | slight judder expected (50 ticks on 60 frames) | - |

## D. Performance

| No. | Test | How | Expected | Result |
|---|---|---|---|---|
| D1 | Reference frame rate | variant with a measuring bar (if planned) at the busiest places | as under Hatari, or note the gap (Videl bus stealing) | - |

## E. Sound

| No. | Test | How | Expected | Result |
|---|---|---|---|---|
| E1 | Music and sound effects | each level | like the original; no crackles | KO (2026-11-28, v0.9.1, Falcon 14 MB): sound only with the CT60 active. Likely cause: the V ROM (4 MB, `snd_init`, allocated last) no longer fits in the ST-RAM left by TOS 4.04 and its drivers (Hatari, EmuTOS: largest free block 4678 KB at that moment); since then the game says why on exit (`snd_msg`: largest free block). Under Hatari + TOS 4.04 (no AUTO): 5002 KB free there, so the real machine's drivers took more than 900 KB. Since 2026-11-28: SNDV.DAT keeps the samples only (2982 KB needed instead of 4096, docs/sound.md). To redo with CT60 off: sound? If not, note the message on exit (KB needed, largest free block) |
| E2 | Sound after returning to the desktop | Esc | silence; matrix given back to the system (the DSP keeps our program: a program using `Dsp_ExecProg` afterwards may hang, as with the other games) | - |
| E6 | Music at power on | wait at the start | the Sammy intro with its song ($21), the title silent, as MAME (demo sound on) | - |
| E7 | The Sammy intro | at the start, and after 3 TOP RANKING | the logo's halves wave and meet, the dots spiral, smooth; a coin: the start screen | 2017743: jerks, frames missed (drawing 9-12.6 ms under Hatari, more on the real machine; and a double step of the waves one tick in 5). Since: 8 ms under Hatari, one original frame per tick. To redo |
| E3 | DSP load of the YM2610 | `YMT.PRG` on the stage 1 capture (`test_ym.py LOG 82` makes `YMT.IN`): the 200 Hz ticks in `YMT.OUT` | Hatari: 82 s rendered in 31 s; on the real DSP < 82 s, else lower the rate or the FM cost | - |
| E4 | Real-time sound | `VPN.PRG`, stage 1 | no crackle (underrun: raise `SND_LEAD` in `snd.i`), effects in time with the picture | - |
| E5 | Sound cost on the 68030 | `scripts/profile.sh`-like run with and without `-DNOSOUND` | Hatari (mid stage 1): 11.9 % in all; driver 1.7 %, YM side 6.5 %, sending 2.4 % | - |

## F. Controls

| No. | Test | How | Expected | Result |
|---|---|---|---|---|
| F1 | Joystick (port 1, IKBD) | directions, diagonals, fire | immediate response | - |
| F2 | Jaguar/STE joypad (port A) | buttons, directions | **not simulated under Hatari** | - |
| F3 | Keyboard | game keys, Esc | as in Hatari | - |
| F4 | **No joystick direction left held** (since 2026-11-29: `ikbd_resync`, `ikbd_check`, ikbd.i) | `VP.PRG` from the desktop, the joystick moved and keys pressed through the start and the loadings; on the title a coin (5), START; a game until a high score: the name entry by the keyboard's arrows only, without touching the joystick | the ship does not drift by itself; the entry's letter changes at each up / down press, from the first one (a direction lost in an ACIA overrun used to stay held until the next joystick event: Dangerous Racing's testers, TOS 4.04; the joysticks' state is now asked of the IKBD after install, on the title, on the name entry and after an overrun). Hatari shows neither the fault nor the fix | - |

## G. Accelerator card (CT60 / CT63, 68060)

Points of the base (falcon.i, ikbd.i), already handled:
- `flush_caches`: `cpusha bc` + branch cache (CABC) on 68060, CACR on 68030; to be called after
  any code modification (patches of an original sound player...).
- `show_screen`: `cpusha dc` before each screen change (ST-RAM in copyback mode).
- `read_pad`: waits with bus reads (no `nop`, too short on a 68060).
- Instructions missing from the 68060 to avoid: 64-bit `mulu.l`/`divu.l`, `movep`, `cas2`,
  `chk2`...
- Hatari: correct execution as a 68060, speed NOT representative.

| No. | Test | How | Expected | Result |
|---|---|---|---|---|
| G1 | Startup, CT60 on | game | as A1 | - |
| G2 | Sound with the CT60 | E1 | music right | - |
| G3 | Picture with the CT60 | game | no garbage (caches) | - |
| G4 | Game speed | time it as in C2 | same duration (logic at 50 Hz) | - |
| G5 | Joypad with the CT60 | F2 | as without the card | - |

## M. Memory and display measures (`BANCMEM.PRG`)

Run, wait ~10 s, read, press a key; keep `MESURES.TXT`. Hatari reference (bare Falcon):
ST-RAM ~7300 KB/s, 288x200 window ST->ST 14.4 ms, chunky->planes ~110 ms.

| No. | Test | How | Expected | Result |
|---|---|---|---|---|
| M1 | Bare Falcon, RGB | `BANCMEM.PRG` | results + `MESURES.TXT` | - |
| M2 | Falcon + CT60 | the same | copies to ST-RAM, 8 / 16 bits | - |

## P. Performance on a stock Falcon (measuring programs of the kit)

`RUNALL.PRG` runs them all, one after the other, without a key (about 25 minutes on a stock
Falcon): RESULTS.TXT in the kit's folder (each program's name, then its lines), PROF.DAT from
VPR35. A key at the end. Each program alone still shows its lines and waits for a key.

Each program runs by itself (no key), quits, shows its result on the desktop and waits for a key:
note the lines. `VPP*`: the scripted game (stick, fire, invulnerable ship) from the start of stage 1,
10 s measured from the stage tick in its name (20, 35, 50 = 2000, 3500, 5000 ticks: 40 s, 70 s, 100
s after the start, then 10 s): images/s, logic ms per tick (20 ms), drawing ms per image, objects
alive per image. `VPD*`: one frozen image of the same game drawn 50 times (drawing only, no logic):
ms per image. `SMB`: a busy image of the Sammy intro, the same. Under Hatari the video does not slow
the CPU: the gap with the real machine is the cost of the ST-RAM shared with the Videl.
Real machine (stock Falcon, RGB, 2026-11-28, kit 18:30): the time of a window is (logic + draw) x 5 ms
(all of it is measured): when it is over 10 s, the game ran slower than real time (at most 4 ticks per
image, `MAX_TICKS`: 125 images = the cap).

| No. | Program | Hatari (16 MHz, 2026-11-28) | Real Falcon |
|---|---|---|---|
| P1 | `VPP20.PRG` | 35.9 images/s, logic 4.8 ms/tick, draw 21.0 ms/image, 8.8 objects | 16.1 images/s, logic 8.8, draw 40.3, 8.8 objects; the 500 ticks in 10.9 s: 14.7 images/s, game at 91 % |
| P2 | `VPP35.PRG` | 17.9 images/s, logic 9.3 ms/tick, draw 29.7 ms/image, 21.9 objects | 12.5 (the 4 ticks per image cap), logic 15.3, draw 64.9, 22.1 objects; in 15.8 s: 7.9 images/s, game at 63 % |
| P3 | `VPP50.PRG` | 22.8 images/s, logic 5.7 ms/tick, draw 31.5 ms/image, 15.1 objects | 12.5 (cap), logic 9.9, draw 71.6, 15.3 objects; in 14.0 s: 8.9 images/s, game at 72 % |
| P4 | `VPP35NS.PRG` (no sound) | 22.4 images/s, logic 8.3 ms/tick, draw 26.0 ms/image, 22.0 objects | 12.5 (cap), logic 12.6, draw 52.5, 22.0 objects; in 12.9 s: 9.7 images/s, game at 78 % |
| P5 | `VPD21.PRG` | draw 22.3 ms per image | 42.5 ms (x 1.9) |
| P6 | `VPD36.PRG` | draw 26.9 ms per image | 54.6 ms (x 2.0) |
| P7 | `SMB.PRG` | draw 8.3 ms per image | 14.2 ms (x 1.7) |
| P8 | `VPP35C.PRG` (68030 caches forced on: instructions, data, write allocation) | as P2 (EmuTOS already has them on: CACR $3111) | 15.3 ms/tick logic, 64.1 ms/image draw, CACR $3111: the same as P2 (15.4, 63.4, CACR $3111: TOS 4.04 leaves all the caches on) |
| P9 | `VPP35.PRG`, line "sound" (since 22:40: the sound per VBL: all; the driver with its YM register writes; the sending to the DSP; the rest is the frame's building, ym_frame) | sound 2.3 ms/VBL: driver+YM regs 1.2, sending 0.5 | sound 3.2 ms/VBL: driver+YM regs 1.6, sending 1.0 (so the frame's building 0.6); logic 15.4 ms/tick, draw 64.6 ms/image (2026-11-28, kit 22:33) |
| P10 | `VPR35.PRG`: VPP35 with a sampling of the running code (Timer A, about 2000 per second) in the measure window | writes PROF.DAT next to it (16 KB; Hatari: 20237 samples): bring the file back; `tools-py/prof_real.py PROF.DAT VPR35S.PRG` (the same variant assembled with its symbols, same sources) gives the time per routine | 33671 samples: drawing 41.6 %, logic 37.6 %, sound 17.8 % (2026-11-29, measures.md) |
| P11 | `VPP35H.PRG` (colliders' box: objects far from every collider skip the hit tests) | logic 8.8 ms/tick (VPP35 9.3), 19.0 images/s | logic 14.7 ms/tick (VPP35 the same day 15.3), draw 64.2 (63.0): the window in 15.4 s (15.5): -1 % (2026-11-29, RUNALL) |
| P12 | `VPP35F.PRG` (floor ring without the 20 repeated columns; the copy across its end) | logic 8.8 ms/tick, 18.9 images/s | logic 14.9, draw 66.7: 15.8 s: +2 % (the copy across the ring's end costs more than the cells save) (variant removed) |
| P13 | `VPP35A.PRG` (P11 + P12 + P14) | logic 8.5, draw 32.5 ms/image, 17.6 images/s | logic 13.9, draw 68.6: 15.6 s: +0.2 % (variant removed) |
| P14 | `VPD36U.PRG` (sprites: the shifted rows' 3 plane pairs unrolled) | 30.2 ms per image (VPD36: 26.9; Hatari's i-cache: unrolled loops slower there) | 55.7 ms (VPD36 the same day 54.1): slower here too (variant removed) |

## D. The debris of the objects (6 planes, 2026-11-30)

The explosions of the original (their own graphics, sequences of several explosions, moving with the
floor), the craters and ruins left by the death paths. Not in the 4-plane mode (the stock
Falcon's): to test on an accelerated Falcon (CT60) first; D2 says what they cost on a stock one.

| No. | Test | Expected | Result |
|---|---|---|---|
| D1 | `VP.PRG`, stage 1: destroy turrets, a hangar, cog rings | a crater where each turret was, the hangar's ruin left on the floor, big explosions in steps on the hangars and cog rings; the explosions slide with the floor | - |
| D2 | `RUNALL.PRG` (P1-P3 against the table of P) | a little slower where many objects are destroyed (VPP35: the cog rings and towers); note images/s and draw ms | - |
| D3 | stage 1's boss destroyed | its parts explode in steps, then STAGE 1 CLEAR and stage 2 | - |
| D4 | `VPK.PRG` (scripted game, invulnerable ship, every object destroyed once left of x 260): watch stage 1 to its boss, then stage 2 | as D1 and D3 without playing: craters, ruins, explosions in steps, the boss's death, STAGE 1 CLEAR; in the 4-plane folder the same deaths with the single explosion and no crater | - |

## Q. The 4-plane mode (kit folder `VIEWPT4`, `make p4`, `P4=1 scripts/kit-test.sh`)

The same game in 4 planes: 15 colours per stage (3 fixed for the ship and the shots, CIELAB + OKLab:
docs/decisions.md), the HUD band in palette entries of its own (64-79, plane 6 set under it; until 2026-12-05 a Timer B
raster at its first line). The Sammy
intro and the game over scene as in the 6-plane version (6 planes, their colours; planes 4 and 5
cleared after them). Its own data (`DATA\` of the folder): run it from `VIEWPT4`. Hatari shows the band in its colours too.

| No. | Test | Expected | Result |
|---|---|---|---|
| Q1 | `VP.PRG` of VIEWPT4: title, a game, the launch, stage 1 | the game as in 6 planes but fewer colours (stage 1: blue stripes, green stripes, the ship blue and white); the HUD's texts in their colours (1UP yellow, HIGH SCORE red, digits white, INSERT COIN cyan), no streak at the left of line 184, no flicker of the HUD's colours | KO (2026-12-05, video): the game right, but the HUD's labels dark grey, the digits white (as under Hatari). Not the raster: the band's background (VP_HUD_BG = 16) set plane 4 under the glyphs' 4 planes, their pixels 16 + n, outside hud_pal (only the white, 17, in colour). Now background 0 (`hud_bg_group`). OK (2026-12-05, 0.9.2, video): the colours right, but noise on the band's first and last lines (palette written while shown). Now no raster: the band in entries 64-79 of its own (docs/decisions.md 2026-12-05); Hatari shows it right too. To redo |
| Q2 | `RUNALL.PRG` of VIEWPT4 (RESULTS.TXT, PROF.DAT) | Hatari: VPP35 26.8 images/s, logic 8.5 ms/tick, draw 21.3 ms/image (6 planes: 18.5, 9.2, 29.0); VPP35NS 32.5 images/s; VPD36 19.7 ms (26.7); SMB as in 6 planes (the same drawing) | - |
| Q3 | VGA | the HUD band's colours from its first line (counts doubled, the window lower) | - |
| Q4 | `VP.PRG`: the Sammy intro at the start | as E7 in 6 planes (its 45 colours, the logo smooth); then the title clean (no stray colours where the logo was); the band (CREDIT 00) in the title's colours | - |
| Q5 | `VPGO.PRG` (the game over scene at once), then a real game over in `VP.PRG` | the sunset, the wreck and the letters as in 6 planes; the HUD in its own colours under it; the title after it clean | - |

## B. The BLiTTER for the floor copy (`BLITBNCH.PRG`)

Runs by itself (about 10 s), then shows its lines on the desktop (a key). The game's floor copy
(184 lines x 20 groups of 6 plane words, ring buffer -> screen) by the 68030 and by the BLiTTER
(20 column blits), and whether the 68030 can work while the BLiTTER copies (shared bus).
"BLiTTER copy: correct" = the same screen bytes. Hatari does not run the 68030 during a blit: no
overlap there (8 = 3 + 7); on the real machine, 6 below 5 is what the game would win per image
by handing its floor copy to the BLiTTER, and 8 against 3 and 7 the most it could win.
Real Falcon (2026-11-28, kit 22:49): no overlap at all (6 = 5, 8 = 3 + 7): the 68030 waits while
the BLiTTER has the bus, even for work in its caches; the BLiTTER copies a little slower than the
68030. Not worth it for the floor.

| No. | Line | Hatari (2026-11-28) | Real Falcon |
|---|---|---|---|
| B1 | 1 68030 copy | 11.1 ms | 14.9 ms |
| B2 | 2 BLiTTER HOG | 11.1 ms | 15.5 ms |
| B3 | 3 BLiTTER shared | 11.8 ms | 16.5 ms |
| B4 | 4 work alone (memory) | 5.6 ms | 30.4 ms |
| B5 | 5 68030 copy + work | 16.8 ms | 45.3 ms |
| B6 | 6 BLiTTER \|\| work | 17.3 ms | 46.2 ms |
| B7 | 7 work in registers | 5.0 ms | 141.6 ms |
| B8 | 8 BLiTTER \|\| reg work | 16.7 ms | 158.0 ms |

## R. Videl raster effects (`RASTEST.PRG`)

Keys 1 to 6: test; C: compensation of the fine scrolling; Esc: exit. Photo or video.

| No. | Test | Expected if it works | Result |
|---|---|---|---|
| R1 | Palette per band (1) | 8 colour bands on the left | - |
| R2 | Palette per line (2) | continuous gradient on the left | - |
| R3 | 16 colours per line (3) | shifted grey bands | - |
| R4 | Address per band (4) | bands at different speeds | - |
| R5 | Address + fine scrolling (5, C) | to the pixel, straight lines with or without C? | - |
| R6 | Fine scrolling of the whole screen (6, C) | the same | - |

## T. TT030

| No. | Test | How | Expected | Result |
|---|---|---|---|---|
| T1 | Startup, TOS 3.06 | game | starts | - |
| T2 | Picture | game | centred window, doubled lines | - |
| T3 | Colours | compare with the Falcon | 12-bit TT palette | - |
| T4 | Return to the desktop | Esc | original resolution | - |
| T5 | Sound (8-bit DMA, 68030 mixing) | if planned | right tempo, no crackles | - |

## INSTALL.PRG (the converter of the ROM set)

- VIEWPOIN.ZIP next to it, on the machine's own disk: the time shown at the end (Hatari: 3 min 40 s),
  then VP.PRG. With the files of the set in VIEWPOIN too (Hatari: 2 min 22 s).
- The game's loading times with these stored files (26 MB), against the compressed ones made on a PC.
- With fast RAM (CT60): buffers anywhere (Mxalloc mode 3), disk accesses to them.
