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
| A1 | Startup under TOS 4.04 (real TOS, not EmuTOS) | from the desktop | starts without bombs | - |
| A2 | Return to the desktop | Esc on each screen | desktop intact: resolution, colours, mouse, sound off | - |
| A6 | Colours (palette) | title screen, stage 1, compare with MAME | the red of the ship, the silver logo | KO (2026-11-28, v0.9.1): no red at all (blue, some yellow); RASTEST's bars right. Cause: `fade_to` (gameover.i) wrote the palette registers byte by byte, the red byte lost on a real Videl (Hatari takes it): now a long word per colour. To redo |
| A8 | Quit and start again (2nd run in the same session) | Esc in a game, then VP.PRG again from the desktop, 3 times | each start like the first one, with the sound | KO (2026-11-28, f660832): once a black screen locked, once a reset, once OK. Cause: `Dsp_ExecProg` assumes the TOS loader in the DSP, our program still ran there (beast, tempest, wingcommander: the same). Now `Dsp_ExecBoot` of `loader.a56`, then the program through it (`snd.i`); Hatari + TOS 4.04: 6 starts in a row OK (but also before: not reproduced there). OK on the real Falcon (2026-11-28, 2017743) |
| A9 | Fades (palette at the VBL of its picture) | end of the launch, fade-in of stage 1 | no band of the next picture's colours, no lines | OK (2026-11-28, f660832) |
| A3 | Memory detection | 14 MB, then 4 MB | version chosen as planned | - |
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
