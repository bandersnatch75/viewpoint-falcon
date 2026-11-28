# Sound

The Neo Geo plays its sound with a Z80 driver (M1 ROM) and a YM2610 (FM, SSG, ADPCM-A and B from
the V ROMs). On the Falcon, all from the user's ROMs (nothing of them in the repository):

| Part | Original | Falcon | File |
|---|---|---|---|
| requests | 68000 `$128A2` (queue by priority), `$127C8` (a byte every 2 frames) | the same, ported | `src/sndq.i` |
| driver | Z80, 051-m1.m1 | translated routine by routine to 68030 code | `src/snddrv.i` |
| registers | YM2610 | decoded by the 68030 into ready values for the DSP, ADPCM streamed | `src/ymhost.i` |
| synthesis | YM2610 | DSP56001 at 24 585 Hz | `tools-py/make_ym.py` -> `build/ym.a56` |
| timing | YM2610 timers -> Z80 IRQ | the timers in DSP samples, all in the VBL interrupt | `src/snd.i` |

Data at run time (made by the build): `SNDV.DAT` (the samples of the two V ROMs
the driver can play: 2966 KB of the 4 MB, `tools-py/make_sndv.py`, below), `SNDM1.DAT` (Z80
image, lzb), `SNDQ.DAT` (the 68000's table of the codes and its strings, P ROM $129D4-$12BF7).
Falcon only: the TT has no DSP (silent). `-DNOSOUND`: the game without sound.

## The driver: the Z80 program of the M1 ROM on the 68030

The Neo Geo game runs its sound on a Z80 (4 MHz) with Mr.Pac's driver (version 2.0)
of 051-m1.m1 (SNK standard driver family), which drives the YM2610. On the Falcon the
YM2610 is imitated on the DSP (separate work: `tools-py/ym2610.py`, `src/ymhost.i`); this
document is about the driver: it is **translated routine by routine to 68030 code**
(`src/snddrv.i`), with a Python model of the same translation (`tools-py/vp_snd.py`). Emulating
the Z80 was ruled out (11-16 % of the 68030 on average, peaks longer than a frame: see the
analysis of the sound system). The translated driver costs about 1.6 % of the 68030 on stage 1.

Files:

| File | What |
|---|---|
| `src/snddrv.i` | the driver, 68030 (include file: `snd_drv_*` entry points, `snd_rom`, `snd_ram`) |
| `tools-py/vp_snd.py` | Python model: same routines (`s_XXXX` = `z_XXXX` = Z80 address) |
| `tools-py/make_snd.py` | `emu/hd/SNDM1.DAT` (Z80 $0000-$9FFF of the user's ROM, lzb) + `build/data/sndm1.i` |
| `tools-py/test_snd.py` | check against MAME captures, event files and results of `SNDT.PRG` |
| `src/sndt.s` | `build/tests/SNDT.PRG`: runs an event file, records the YM writes, timing |

Nothing of the ROM is in the repository: `SNDM1.DAT` is made at build time from
`emu/mame/roms/viewpoin/051-m1.m1` (only $0000-$9FFF is used: no bank switching).

### Interface

All entry points may change d0-d7/a0-a5 (the caller saves what it needs); a6 is never used,
a7 only as the stack.

| Entry | Z80 | Arguments |
|---|---|---|
| `snd_drv_reset` | $0000/$00D0 | - |
| `snd_drv_nmi` | $0066 | d0.b = byte from the 68000 (queued; $03 = soft reset) |
| `snd_drv_main` | $013B loop body | - (dispatch the queued bytes until the queue is empty) |
| `snd_drv_irq` | $0038/$1F1D | d0.b = port 4 (timer flags), d1.b = port 6 (ADPCM end flags) |

Provided by the caller, preserving all registers: `ym_wa` / `ym_wb` (d0.b = register, d1.b =
value, YM2610 part A / part B) and `ym_shadow_a` (256 bytes: part A as written by `ym_wa`; the
driver reads `ym_shadow_a+7` where the Z80 reads port 5 = SSG register 7 for the mixer).

Data: `snd_z80` is the Z80 address space (64 KB of BSS): `snd_rom` = `snd_z80` = the ROM image
$0000-$9FFF, `snd_ram` = `snd_z80+$F800` = the Z80 RAM $F800-$FFFF with **the Z80's layout**
(2 KB), so RAM states compare with MAME's. Load the ROM with `lzb_load` (name `SNDM1.DAT`,
destination `snd_rom`; `SNDM1_BUF` of `sndm1.i` <= $F800: the in-place buffer never reaches the
RAM). Variables after it: `snd_ix`, `snd_iy` (the Z80's IX/IY, kept between events like the Z80
keeps them), `snd_wait` (a system command waiting for its parameter byte), `snd_irqsp`,
`snd_altd` (the Z80's D', see the quirks).

Inside the driver: a5 = `snd_z80+$8000`, so that any Z80 address x is the 16-bit displacement
`x-Z(a5)`; a Z80 pointer p becomes `eor.w #Z,dn / lea (a5,dn.w),an`; IX = a4, IY = a3 (68030
addresses, records with the Z80 displacements); Z80 words are little-endian (`move.w` +
`ror.w #8`: the 68030 accepts odd addresses). No flag emulation: the branches use the 68030
flags of the equivalent operation (with the Z80 subtleties kept where they matter: the carry
of `sbc hl,bc` entering the next `sbc` at $1B67, the carry of only the second `add` at
$2171/$19DF, `jp m` = bit 15, `dec (ix+n)` tested for zero or negative at $1930).

### Hooking it into the game

- **Start**: load `SNDM1.DAT` into `snd_rom`, clear `ym_shadow_a` (the BIOS leaves register 7
  at 0 in MAME), `snd_drv_reset`. The BIOS bytes ($01 slot switch, $03 reset) are not needed.
- **Sound bytes**: the 68000 side ($128A2 queue with priorities, sender $127C8: one byte every
  2 frames, strings, $7F on a coin) can stay as it is; where it writes `$320000`, call
  `snd_drv_nmi` with the byte, then `snd_drv_main` (on the Neo Geo the Z80 dispatches within
  microseconds). A system command with a parameter (`$0A nn` fade) waits in `snd_drv_main`
  for the next byte, like the Z80 does in $01D8.
- **Timers**: call `snd_drv_irq` at each overflow of the YM2610 timers, with port 4 = the
  timer flags (bit 0 = timer A, bit 1 = timer B): the driver serves timer B if bit 1 is set,
  else timer A, then writes register $27 = $2F (reset flag B) or $1F (reset flag A), both
  timers running. Other $27 values: $30 at the reset (flags reset, timers stopped), $3F
  ($1664: both loaded and enabled, flags reset), $35 ($1679, music off: timer B stopped). If
  both flags are set, the Z80 takes a second interrupt right after the first: call again with
  the flag that is left (MAME showed port 4 = 1, 2 and 3).
  - Timer A: NA = (reg $24 << 2) | (reg $25 & 3), period = 144 x (1024 - NA) / 8 MHz =
    18 us x (1024 - NA). The driver sets it once (index 3 of $2A8A: $24 = $00, $25 = $51
    -> NA = 1, 18.4 ms = **54.3 Hz**); the track command $37 could change it (not in the
    data). Timer A runs the effect side: SSG jingle, effect sequences, sweeps and ramps.
  - Timer B: period = 144 x 16 x (256 - reg $26) / 8 MHz = 288 us x (256 - NB); set by
    each song header (and $0E nn, track command $33): $A5 (38.2 Hz) .. $B9 (48.9 Hz, stage
    1) .. $D3 (77.2 Hz). Timer B runs the 11 music tracks and the fade.
  - The driver keeps the values it wrote in its RAM: $FAD2 = reg $24, $FAD3 = $25, $FAD4 =
    $26.
- **Port 6**: the ADPCM end flags (bit 7 = ADPCM-B, bits 5-0 = ADPCM-A channels 5-0), read at
  each interrupt (timer A or B). Set a flag when the channel reaches its end address; the
  driver answers with `$1C = bit` then `$1C = 0` (reset the flag, unmask): clear it there. It
  only matters for the effect slots (channels 3-5: frees the slot) and the repeat counts
  (none in the data).
- **No reentrancy**: the entry points share the RAM and the variables: never call
  `snd_drv_irq` while `snd_drv_main` or `snd_drv_nmi` runs (the Z80 handlers run with `di`).
  Call them all from the same place (e.g. the 50 Hz tick), or mask the interrupt that calls
  `snd_drv_irq` around the others.
- **Writes**: `ym_wa`/`ym_wb` receive every register write in the Z80's order (address and data
  of the Z80 = one call); no delay is needed.
- **Cost**: average 1.6 % of the 68030 over the stage 1 run, longest event 34 000 cycles
  (Hatari, see below). The interrupts can be served from the VBL with a fractional
  accumulator (0-2 timer ticks per 50 Hz frame) or from MFP timers; keep the order of the
  timer A and B ticks close to real time (they share the effect slots and the ADPCM-B).

### What is translated, what is left out

Translated: every routine the game can reach and the dead ones next to them: reset, NMI queue,
dispatch (system commands $02-$0F, $11-$14, $17-$19 with their parameters, songs, effects,
ADPCM-B effects of type 4, the SSG jingle $7F), the interrupt (ADPCM end flags, timer A: SSG
sweeps, ADPCM-B pitch sweep and volume ramps, ADPCM-B fade, FM software vibrato, SSG jingle
tracks, ADPCM-A/B effect sequences; timer B: the 11 music tracks, the fade), the track parser
with its 47 commands, FM patch load and write, FM/SSG/ADPCM-A/ADPCM-B notes and key offs.

Left out: BIOS slot switch ($01, $0B9F/$0BD5), RAM/ROM self-test ($10, $0E64), the YM write
delays (rst $08/$10), the R-register random reply ($15/$16 and the port $0C replies: $15/$16 do
nothing), bank switching ($0178, $0F5E: the 64 flags of $2B40 are 0), the polling loop, the
track command $41 ('di / halt': `rts` in the 68030 code, an error in the model; not in the
data), track bytes $60-$7F (the Z80 loops on them: the 68030 too; not in the data).

Quirks of the Z80 code kept (they change the writes):
- `$0A80` (stop the effects, from $04 and $06) writes its key offs with whatever is in the
  registers D (part B register: $B6 after $04's writes, $1C after the ADPCM-B stop, 0 from $06)
  and D' (part A register: the alternate D left by the last routine that used it: $1C, 0, an
  F-number high byte, an ADPCM-B key value, $26, $B4+channel...). The model keeps D' in
  `self.d_`, the 68030 in `snd_altd` (updated at the same places).
- SSG key off ($133C with d = 0, from the gate end of an SSG track) writes the period of the
  "note" left in register E by the previous routine (the previous SSG track's period, or the
  value left by the vibrato routine for channel 4): E is passed from track to track (`d4`).
- `$0D4A` pushes DE and returns through it ($0004: nops, then a `ret`): harmless.
- IX and IY are global: the timer A tracks run with the IY left by the last routine (only the
  fade command $3F writes through it: guarded against ROM writes).
- The loop/call stacks of the timer A tracks share slots with the music tracks ($2849).

### How it was checked

1. **MAME captures** (MAME 0.289, `test_snd.py --lua cap.lua` writes the script): Lua taps on
   the Z80 I/O (NMI byte = port $00 read, IRQ = port 6 then port 4 reads, YM writes, port 5
   reads) and on the Z80 RAM (write of the queue read index $FE46 = dispatch start or
   parameter fetch, $FE96 write = reset, $FE95 read = dispatch end), RAM dumps at dispatch
   starts. Three runs, each with fresh cfg/nvram folders:
   - `play`: the inputs of the stage 1 log (coin 300, start 420, auto fire, bombs, weave):
     9000 frames = power-on, title, stage 1, three deaths, continue, game over, attract;
   - `songs`: every music code $21-$38 and $5F, 900 frames each (68000 bytes blocked);
   - `fx`: every effect code over a song, bursts (channel stealing), the coin jingle,
     fades, music off/on, stop all, the other system commands and parameters, song $5F.
   The event list starts at the last reset before the first dispatch; queued NMI bytes are
   placed just before the dispatch that takes them; an IRQ taken inside a dispatch before it
   did anything (before its `di`) is put before it.
2. **Z80 reference** (scratch tool, not in the repository): a Z80 interpreter running the
   M1 code on the same events reproduces the three captures exactly (writes and RAM), also with
   all registers randomized at each event (no hidden state between events except D', found
   that way). It then served as the oracle for the model on synthetic streams.
3. **Model vs MAME** (`test_snd.py CAPTURE`): writes identical over the whole capture, RAM
   equal to MAME's at every dump (outside the saved SP and the stack):

   | Capture | Events | YM writes | RAM dumps |
   |---|---|---|---|
   | play | 17 293 (15 100 IRQ, 1 087 NMI, 1 076 main) | 48 866 | 29 equal |
   | fx | 12 382 | 43 575 | 22 equal |
   | songs | 42 365 | 105 137 | 25 equal |

4. **Random streams**: model vs Z80 reference on random commands, parameters and IRQs
   (10 000 events with the real ROM), and on **synthetic ROM images** made to reach the code
   the game's data never uses (songs using all the track commands, loops, calls, every sample
   mode, repeats, sweeps, ramps, vibrato patches, effect sequences, type 4 codes, bitmaps of
   $14/$18/$19): ~80 000 events, identical writes and RAM after every event. With all of them,
   4 850 of the 5 064 Z80 instructions run; the others are the parts left out and a few
   impossible branches.
5. **68030 vs model** (`SNDT.PRG` under Hatari, `test_snd.py --falcon`): identical writes and
   equal RAM sums after every event on the three captures, the random streams and the synthetic
   ROMs (~80 000 events).

Commands (the captures and event files stay out of the repository):

    tools/venv/bin/python tools-py/test_snd.py cap_play.txt cap_fx.txt cap_songs.txt
    tools/venv/bin/python tools-py/test_snd.py --events emu/hd/SNDT.EVT cap_play.txt
    make build/tests/SNDT.PRG       # then in Hatari: C:\SNDT.PRG -> emu/hd/SNDT.OUT
    tools/venv/bin/python tools-py/test_snd.py --falcon emu/hd/SNDT.OUT cap_play.txt

`SNDT.PRG` without a window: `--fast-forward on --conout 2 --run-vbls 1500 --auto
"C:\SNDT.PRG"` with the options of `scripts/hatari-common.sh` (it prints "SNDT done").

### Measures (Hatari, Falcon030 16 MHz)

Event file of the `play` capture (147.3 s of the Neo Geo from the driver reset), `--nrep 10`:
10 passes in 4 623 ticks of 200 Hz = 37.0 M cycles per pass = **1.6 % of the 68030**, 5 000
cycles per 50 Hz frame on average (the YM stubs of `SNDT.PRG` included: shadow update only).

Each event timed alone (`--pertime`: started at a 200 Hz tick, a spin loop counted up to the
next one; ~300 cycles of the timer interrupt included in each value):

| Events | Count | Average | p99 | Max (cycles) |
|---|---|---|---|---|
| IRQ | 15 100 | 2 600 | 13 300 | 34 300 (timer B tick at a pattern start: all tracks, patch loads) |
| main (dispatch) | 1 076 | 1 950 | 4 800 | 5 800 (song start) |
| NMI | 1 087 | 630 | | |

Grouped by 50 Hz frame: average 5 700, p99 22 000, worst 42 600 cycles (13 % of a frame).
All the songs (`songs` capture, 385 s): 1.5 % on average, longest event 36 100 cycles (timer B
tick), worst 50 Hz frame 44 600 cycles (14 %); song start dispatches at most 6 700 cycles.
Hatari's 68030 timing is optimistic (the spin loop `addq/cmp/beq` counts 2 cycles per turn,
40 053 per 5 ms tick): expect more on a real Falcon.

## The YM2610 on the DSP

Three models, each checked against the next one:
- `tools-py/ym2610.py`: the chip (FM 4 channels x 4 operators at clock / 144, SSG, ADPCM-A 12-bit
  at clock / 432, ADPCM-B delta-T), written after the public documentation of the OPN family and
  MAME's behaviour (ymfm, BSD-3-Clause). **Against MAME** (the 82 s capture of stage 1, every
  write with its emulated time; MAME's WAV of the same run): sample by sample correlation 0.98,
  envelopes 0.9998, every band within 0.2 dB below 8 kHz (above: the resampling of the
  comparison). The parts' levels in MAME's output, fitted by least squares: FM 0.4845,
  ADPCM-A 0.965, ADPCM-B 0.447, SSG 0.0614 (of a 16-bit full scale).
- `tools-py/ym_light.py`: the Falcon's integer version, `Host` (the 68030) and `Dsp` (the DSP):
  24 585 Hz (25.175 MHz / 1024), blocks of 16 samples, envelopes once per block (average
  increments of the chip's counters; attack as a product), sine x gain tables (1024 each),
  ADPCM-A sampled at its 18 518 Hz phase (nearest sample), ADPCM-B with the chip's integer
  truncations (a rounding there diverges within a second: the step adapts on itself) and a
  linear interpolation. Against the chip: same levels, the ADPCM nibbles decoded identical
  (287 segments of stage 1 checked against the ROM), correlation limited by the resampling.
- The DSP program, generated by `make_ym.py` (the FM algorithms written out, ~10 instructions
  per operator and sample; per-channel code with absolute addresses for the rest). **Against
  `Dsp`, to the bit**: 2 015 968 samples (82 s), `test_ym.py LOG 82`.

Protocol (24-bit words, `ym_light.py`): a frame per VBL = header (blocks, render bit), length,
the ADPCM data (into one ring per channel: 6 x 512 + 1024 words), then the messages in time
order (TIME s, STORE X/Y address value). Key on/off and the ADPCM starts are STOREs: the 68030
keeps the state. The DSP starts a frame once all its words are in (deterministic), reports
the samples played through the host port. DSP traps met: modulo addressing wraps once only (an
explicit AND for the sine index, nibbles from the rest of the word x 16), `mpy` leaves a0 in
the comparisons (`move a1,a`), the XY moves' destinations, fractions >= 1 saturate (ADPCM-B
scales / 256).

Load (Hatari, render mode: the 82 s rendered in 31 s of the emulated Falcon): about 40 % of
the DSP on average, stage 1 included. **Not measured on a real DSP** (on Wing Commander the
real DSP took twice Hatari's time): `docs/hardware-tests.md` E3.

## The 68030's side (`src/ymhost.i`)

`ym_wa` / `ym_wb` (the driver's writes) -> STOREs at the current block (`ym_stamp`): phase
increments (F-number, block, detune, multiple, x 4.5195 by integers), envelope rates with the
key scaling (tables of `YMTAB.BIN`), sustain and total levels, gains (pan, levels), keys. The
ADPCM samples: the 68030 counts the nibbles the DSP decodes (the same phase arithmetic, by
block), sends whole words up to that point plus a margin, directly from the V ROM (items:
address + count, no copy), and finds the end of each sample the same way (the STOP, the end
flags of port 6). The timers' flags and load bits of $27 are followed for `snd.i`.
**Against `Host`, to the bit**: 4100 frames, 999 109 words (`test_ym.py LOG 82 --host`, also
with the frame lengths of a real-time run: `--nbs SNDLOG.OUT`). Cost: 82 s of writes handled in
4.4 s of the emulated Falcon with the test's own copy (about 5 %).

Quick paths (the code runs from ST-RAM: on the 68030, the cost is the instructions executed, a
cache miss for most of them; the outputs stay the same to the bit):
- a register written again with its value is skipped before any register is saved, when it
  only makes deduplicated values (FM operators, pan, SSG, levels...); registers only stored
  (sample addresses, $1C, the timers' values) are stored at once; `ym_seen` holds each
  register's class (`ym_seen_t`: those with an action at each write, e.g. key on of ADPCM,
  $27, the F-numbers with their latch); $27 has its own short path;
- `ym_chk`: per ADPCM channel, a block before which it cannot end (at most `16 x inc >> shift
  + 1` nibbles a block), so the end checks (port 6, each frame) are a comparison; $7FFFFFFF
  when off (no streaming either);
- the nibbles counted by 31 blocks at a time, the sample's whole words and remainder computed at
  its start, the items written through a pointer.
Profile in mid stage 1 (`scripts/profile.sh 3500`, 5 s): the sound 597 ms (11.9 % of the
68030; 757 ms before these paths): this side 324 ms, sending 119 ms (the host port, 3 bytes a
word: the floor), the driver 85 ms, the rest of `snd.i` 70 ms. Images in the window: 185 with
sound, 231 without (`PERF_OPTS=-DNOSOUND=1`).

## Real time (`src/snd.i`)

At each VBL (interrupt): the frame's length from the DSP's report (target: 1500 samples ahead
of the DAC, 61 ms: the DAC's ring of 1024 stays full before the next VBL; 800 gave crackles,
underruns), the game's command bytes at its start, the timers A and B at their exact sample
(periods from $24-$26, started and stopped by $27), the driver's interrupt while a flag is up
(port 4, port 6 from `ym_port6`), then the frame built and sent. The tempo follows the DSP's
clock, not the VBL (60 Hz in Hatari here: 25-26 blocks per frame instead of 31, by itself).
Checked with `SNDP.PRG` (`-DSND_REPLAY`: the capture's writes at their time instead of the
driver), recorded by `scripts/sound.sh`: the levels follow MAME's over the whole capture, no
dropout (the one sharp step found is in the model too: a drum attack).

## The game's requests (`src/sndq.i`)

`snd_req` (d0 = code) = `$128A2`: ignored before the start screen ($23(a6)), cool-downs of $E9
and $EC, the current music, a word per code (priority << 8 | byte, or a $FE-ended string such
as `04 07 31`), queue of 8 replacing a lower priority when full. `snd_tick` = `$127C8`, once
per original frame (`ng_frames` per tick): a byte every other frame to `snd_cmd`, the coin
jingle $7F first, the boot string ($FF, $03, $07).

## Tests

| Test | What | Command |
|---|---|---|
| chip vs MAME | `ym2610.py` on a capture against MAME's WAV | scratchpad scripts (render, compare) |
| DSP vs model | `YMT.PRG`, render mode, to the bit; `--dump N`: internal memories | `test_ym.py LOG SECONDS` |
| 68030 vs model | `YMH.PRG`, the words to the bit | `test_ym.py LOG SECONDS --host` |
| real time | `SNDP.PRG` replays a capture; `SNDLOG.OUT`: lead, blocks | `test_ym.py LOG 40 --replay`, `scripts/sound.sh SNDP.PRG 2500` |
| driver | `SNDT.PRG` against MAME's events | `test_snd.py` (see above) |
| game | `VPN.PRG` (coin, start, launch automatic) | `scripts/sound.sh VPN.PRG 1400` |

The captures of MAME (Lua taps on the Z80's I/O) are only in the scratchpad: never in the
repository (they hold data of the original). `emu/hd/*.IN` too (gitignored).

## SNDV.DAT: the samples only (2026-11-28)

A real Falcon (14 MB, TOS 4.04 with its drivers, CT60 off) had no room for the 4 MB of the V ROMs,
allocated last (`snd_init`): sound only with the CT60's FastRAM. Hatari + TOS 4.04 without AUTO:
largest free block 5002 KB at that moment (EmuTOS: 4678 KB). `SNDV.DAT` now keeps only the 1 KB
pages that hold a sample of the driver's two tables (M1: ADPCM-A 1-$75 at $90E5, ADPCM-B 1-$37 at
$963D): 2966 KB, 2982 KB with its table (the margin under TOS 4.04: 2 MB instead of 0.9). Checked:
every code $20-$FF played by the model (`vp_snd.py`) starts only ranges of these tables (2754 KB;
the 16 entries never started are kept anyway: `$18 nn` / `$19 nn` can start any of them).
Format: `'SNDV'`, the bytes of data, 4096 longs (per 1 KB page of the 4 MB: V ROM offset - data
offset, -1 if not kept), the data. `ym_vrom_load` (`src/ymhost.i`) loads it in one block (any RAM);
`ym_start` translates a sample's start and end with the delta of its start's page (the pages of a
sample are kept together, so its end has the same delta). Made by `tools-py/make_sndv.py` and its
C twin `sndv_map` (`src/conv/conv.c`, written by `install.c`): the same file to the byte. Checked:
`test_ym.py LOG 36 --host` identical (1800 frames, a log made with the model: songs $24 $33 $2F $36,
effects $C2 $CE $CF $D0, ADPCM-A and B). If there is still no room, the game says on exit how much
it needs and the largest free block (`snd_msg`).

