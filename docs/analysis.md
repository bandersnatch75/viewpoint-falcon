# Analysis of the original: Viewpoint

Living document: everything learnt about the original (formats, routines, memory maps,
values). A deduction made from the static code only is marked **to be confirmed** until it is
observed (emulator of the original, saved state, test by the owner).

## Source
- Game: Viewpoint (Neo Geo MVS, Sammy/Aicom, 1992)
- MAME driver: `viewpoin`
- ROMs: `051-c1.c1` (2 MB), `051-c2.c2` (2 MB), `051-s1.s1` (128 KB)
- Tools: MAME 0.271 with Lua scripting (frame dumps), Python (reconstruction)

## Neo Geo hardware overview

The Neo Geo has no tilemap background layer in the usual sense. The entire playfield is
built from sprites. The LSPC (Line Sprite Controller) renders up to 381 sprites per frame,
each a 16-pixel-wide vertical column of up to 32 tiles (16x16 each).

- CPU: 68000 at 12 MHz
- Display: 320x224, visible area columns 8-311 (304 pixels)
- Frame rate: ~59.19 Hz (NTSC)
- Sprites: 381, hardware priority by sprite list order (earlier = on top)
- Fix layer: 40x32 grid of 8x8 tiles, always on top (UI, text, scores)
- Palettes: 256 palettes of 16 colors each; color 0 of each palette is transparent

## VRAM layout

All sprite control data is in a 64 KB VRAM, accessed through ports $3C0000-$3C000E.

### SCB1: tile data ($0000-$6FFF)
- 128 bytes per sprite (32 tile entries x 4 bytes each)
- Byte offset for sprite S, tile T: `S * 128 + T * 4`
- Word 0: tile number (16 bits); word 1: attributes
- Attributes: bits 15-8 = palette index, bit 0 = hflip, bit 1 = vflip

### SCB2: zoom + high tile bits ($8000-$81FF)
- 2 bytes per sprite (512 entries)
- Bits 7-0: Y zoom (0-FF), bits 11-8: X zoom (0-F), bits 7-4: tile number bits 19-16
- Viewpoint: all $0FFF (no zoom, no high tile bits used)

### SCB3: Y position + height ($8200-$83FF)
- 2 bytes per sprite
- Bits 15-7: Y position (9 bits), bit 6: sticky flag, bits 5-0: height - 1
- Y screen position: `496 - y_raw` (directly against MAME output, no -16 offset)
- Sticky: this sprite continues the chain of the previous sprite (same Y, next X)

### SCB4: X position ($8400-$85FF)
- 2 bytes per sprite
- Bits 15-7: X position (9 bits, unsigned)
- Values >= $1E0 (480): treated as negative (X - 512)

### Sprite list ($8600-$86FE)
- Two lists: even frame ($8600-$867E) and odd frame ($8680-$86FE)
- Each entry: sprite number (bits 8-0); 0 = end of list
- Only sprites in the list are rendered; order = priority (first = on top)
- Viewpoint uses 42 active sprites per frame

### Fix layer ($7000-$74FF)
- 40 columns x 32 rows, 2 bytes per tile
- Bits 11-0: tile number (from S1 ROM), bits 15-12: palette index (0-15)
- Decoded from `051-s1.s1` (4bpp planar, 32 bytes per 8x8 tile)

## Sprite chains and double-buffering

Sprites form chains through the sticky bit (SCB3 bit 6). A chain starts with a non-sticky
sprite (the head) that sets the Y position and X position, followed by sticky sprites that
continue at X+16, X+32, etc.

Viewpoint uses double-buffering: two sprite sets with identical positions but different tile
data, both present in the sprite list:
- Set A: sprites 1-21 (front buffer)
- Set B: sprites 235-255 (back buffer)
Both sets overlap at the same screen positions; the last one drawn (earlier in the sprite
list = higher priority) covers the other completely.

## C-ROM tile decode (MAME format)

Tiles are 16x16 pixels, 4 bits per pixel, stored across C1 and C2 ROMs.

ROM_CONTINUE mapping (Viewpoint's split layout):
- Region offset 0x000000-0x1FFFFF -> first ROM half (file offset 0x000000-0x0FFFFF)
- Region offset 0x200000-0x3FFFFF -> empty gap (returns None)
- Region offset 0x400000-0x5FFFFF -> second ROM half (file offset 0x100000-0x1FFFFF)

Formula: `rom_offset = tile_code * 128 % 0x600000`, then apply the mapping above
(divide by 2 because C1 and C2 are interleaved in the region).

Each tile = 64 bytes in C1 + 64 bytes in C2:
- C1 bytes 0-31: right half (columns 8-15), bitplanes 0-1
- C1 bytes 32-63: left half (columns 0-7), bitplanes 0-1
- C2 bytes 0-31: right half, bitplanes 2-3
- C2 bytes 32-63: left half, bitplanes 2-3
- LSB of each byte = leftmost pixel within the half

## Color format

Neo Geo color word (16 bits):
- Bit 15: dark bit (halves RGB; unused in Viewpoint)
- Bit 14: R0, bit 13: G0, bit 12: B0 (LSBs of each channel)
- Bits 11-8: R4-R1, bits 7-4: G4-G1, bits 3-0: B4-B1

Each channel is 5 bits. Conversion to 8-bit uses resistor-weighted DAC:
- Bit weights: (8, 14, 30, 65, 138), sum = 255
- `R8 = sum(weight[b] for b in range(5) if R5 & (1 << b))`
- Verified against MAME output: 92.3% exact pixel match (visible area)
- The pal5bit formula `(v<<3)|(v>>2)` gives only 7.6% match — wrong for MAME

## Palette budget (measured on frame 3500, in-game)

- Sprite palettes used: 7 (indices 16-22)
- Fix layer palettes used: 5 (indices 0, 1, 2, 4, 5)
- Unique RGB colors on screen: 79
- All 43 defined palettes combined: 257 unique colors
- Conclusion: fits in Falcon 8-bit (256 colors) with per-level palette mapping

## Frame reconstruction accuracy

Using complete VRAM dump + write-taps + sprite list filtering + DAC weights:
- Visible area (304x224): 92.3% exact, 94.9% with +/-2 tolerance
- Root cause of remaining ~5%: scroll-edge tile timing artifact (tiles at indices
  0-9 and 27-31 updated by the game between VRAM read and LSPC rendering). This is
  structural and unavoidable with static VRAM dumps.

## Viewpoint-specific observations

- No sprite zoom (0 sprites with non-default SCB2)
- No high tile bits (SCB2 bits 7-4 always $F, combined with 16-bit tile numbers)
- Isometric perspective: the playfield is built entirely from sprite chains
- Relatively few active sprites (42) compared to the hardware limit (381)
- Conservative color usage: 79 colors per frame, 7 sprite palettes
- Fix layer: heavy (1064 non-empty tiles) — UI, score, lives, text

## P-ROM analysis (051-p1.p1)

The P-ROM is 1 MB, byte-swapped within each word (standard Neo Geo P-ROM format for
MAME). All addresses below are in the swapped (corrected) image.

### Key routines

| Address | Description |
|---------|-------------|
| $0932   | User subroutine (called by BIOS every VBL), dispatches on $10FDAE |
| $6B6    | Timer IRQ handler |
| $66E0   | Scroll speed calculation (fixed-point path following) |
| $7046   | Score display init (from table at $10C4A) |
| $70F0   | BCD digit rendering to fix layer (ROL.L #4 for digit rotation) |
| $7140   | Score add by enemy type (table lookup) |
| $7164   | Score add by direct BCD value (d1 = BCD long) |
| $71C8   | Extra life threshold setup (DIP-switch selectable) |
| $721C   | Extra life check (after each score add) |
| $88E0   | Main game update (called each VBL during gameplay) |
| $8AA4   | Player state machine (20 states, dispatched via field +$3C) |
| $8CC0   | Player active state (calls movement, weapon, collision routines) |
| $95B2   | Player movement (joystick → isometric speed table) |
| $974C   | Ship tilt velocity accumulator (visual only) |
| $979E   | Apply movement to position |
| $98D2   | Clamp position to screen bounds |
| $9AB0   | Player-to-screen coordinate transform |
| $9BBA   | Option/satellite weapon management (3 slots) |
| $9CB0   | Fire button / charge shot handler |
| $9DB4   | Bomb handler (button B) |
| $A516   | Projectile spawn (allocates from 19-object pool) |
| $A588   | Enemy/object update loop (19 objects × $42 bytes) |
| $AB80   | Award extra life (increments lives, plays sound $DA) |
| $12C00  | Game start / DIP switch configuration |
| $12DE0  | Per-round init (clear scores, set state pointers) |
| $12FB4  | BIOS TRAP #5 wrapper (wait-for-VBL) |

### Memory map (work RAM)

Base register a6 points to the BIOS system work area.

| Address / offset | Size | Description |
|------------------|------|-------------|
| a6+$5(a6)        | byte | Active players (bit 0 = P1, bit 1 = P2) |
| a6+$A0A          | word | Scroll speed X (per frame) |
| a6+$A0C          | word | Scroll speed Y (per frame) |
| a6+$A12          | long | Scroll position X (32-bit fixed-point) |
| a6+$A16          | long | Scroll position Y (32-bit fixed-point) |
| a6+$A1A          | word | Scroll offset X (high word of $A12) |
| a6+$A1C          | word | Scroll offset Y (high word of $A16) |
| a6+$A7E          | long×N | Floor tile boundary table (for collision) |
| a6+$CE6          | word | Camera tracking offset |
| a6+$CE8          | word | Camera delta accumulator |
| a6+$D3C          | 754B | Player 1 structure |
| a6+$D78          | word | P1 specific field (invuln visual state) |
| a6+$D98          | word | P1 lives (= P1 struct + $5C) |
| a6+$1090         | 754B | Player 2 structure |
| a6+$10EC         | word | P2 lives (= P2 struct + $5C) |
| a6+$13E4         | byte | Special game state (boss, cutscene) |
| a6+$1806         | word | Enemy pool base |
| a6+$1846         | word | Available enemy/bullet slot count |
| a6+$1848         | 19×$42 | Enemy/object array |
| $10FD84          | struct | Game mode / DIP switch settings |
| $10FD91          | byte | System state flags |
| $10FD96          | byte | P1 raw joystick input |
| $10FD97          | byte | P1 edge-triggered input |
| $10FD9C          | byte | P2 raw joystick input |
| $10FD9D          | byte | P2 edge-triggered input |
| $10FDAE          | word | Game state machine index |
| $10FDC2          | byte | Saved state |
| $10FDC4          | byte | Current game phase (2=attract, 3=gameplay, 4=continue) |
| $10FDC6          | byte | Exit/return code ($80=quit, $84=continue, $85=accepted) |
| $100098          | long | High score (BCD) |
| $10009C          | long | P1 score (BCD) |
| $1000A0          | long | P1 bonus table pointer |
| $1000A4          | long | P1 next bonus threshold (BCD) |
| $1000A8          | long | P2 score (BCD) |
| $1000AC          | long | P2 bonus table pointer |
| $1000B0          | long | P2 next bonus threshold (BCD) |
| $1000CC          | 5×$C | Score display entries (BCD + fix-layer tile data) |
| $100108          | byte | Score display dirty flags |

### Player structure (a6+$D3C for P1, a6+$1090 for P2)

| Offset | Size | Description |
|--------|------|-------------|
| +$00   | byte | Flags (bit 4=visible, bit 6=flash toggle) |
| +$02   | word | Tile code |
| +$03   | byte | Tile palette/attribute |
| +$04   | word | Tile sub-attribute |
| +$06   | word | Screen Y (combined coordinate for LSPC) |
| +$08   | word | Screen X (derived from world coords) |
| +$16   | word | World X position (internal units) |
| +$18   | word | World Y position (internal units) |
| +$20   | word | Animation pointer state |
| +$22   | long | Animation data pointer |
| +$32   | word | Life/round counter |
| +$36   | byte | On-floor flag (for enemy ground collision) |
| +$3A   | word | X hitbox offset |
| +$3C   | word | State machine index (×4 for dispatch) |
| +$40   | word | Player ID ($0000=P1, $8000/$FFFF=P2) |
| +$42   | byte | Raw joystick input this frame |
| +$43   | byte | Edge-triggered input (newly pressed) |
| +$44   | byte | Input mask for edge detection |
| +$46   | word | Tilt velocity (visual roll, not movement) |
| +$48   | byte | Animation frame counter (0-11, cycles every 12 frames) |
| +$4B   | byte | Fire charge counter |
| +$4C   | byte | Invulnerability countdown (frames) |
| +$56   | byte | Weapon power level |
| +$59   | byte | Option/satellite flags |
| +$5A   | word | Shot counter |
| +$5C   | word | Lives remaining |
| +$62   | word | Previous world X |
| +$64   | word | Previous world Y |
| +$66   | word | Gravity/snap Y target |
| +$68   | word | Y scroll delta for camera |
| +$6B   | byte | Floor boundary flags (bits 2,3=edge, 6,7=snap) |
| +$6C   | byte | Fire rate cooldown timer |
| +$F2   | 2×$42 | Two option/satellite sub-objects |
| +$186  | 3×$42 | Three shot sub-objects |
| +$28E  | $42  | Shadow/reflection sub-object |

### Player movement — isometric speed table **to be confirmed**

Speed table at P-ROM $9602. Joystick bits: 0=up, 1=down, 2=left, 3=right.
Values are in internal coordinate units per frame at ~59.19 Hz.

| Joystick    | dx   | dy   | Notes |
|-------------|------|------|-------|
| None        |  0   |  0   | — |
| Up          | +15  | −15  | Towards far end (isometric NW) |
| Down        | −15  | +15  | Towards near end (isometric SE) |
| Left        |  0   | −15  | Isometric W |
| Right       | +15  | +15  | Isometric E |
| Up+Right    | +21  |  0   | Pure X axis (isometric NE), normalized diagonal |
| Up+Left     | −15  | −15  | Isometric N |
| Down+Right  |  0   | +21  | Pure Y axis (isometric S), normalized diagonal |
| Down+Left   | +15  | −21  | Isometric SW |

Speed normalization: cardinal = 15 per axis (√(15²+15²) ≈ 21.2), diagonal = 21.
Both total roughly the same magnitude (~21 units/frame).

Position clamped to X ∈ [$80, $1180] (128–4480 internal units).

Ship tilt is visual only: velocity field +$46 accumulates at 4× input per frame,
max ±$400 (1024), decelerates at $20 (32) per frame when no input. Used to select
the displayed ship angle, not for position.

### Scoring system **to be confirmed**

BCD format, 4 bytes per score (8 digits, max 9,999,999). 108 ABCD instructions
in the P-ROM. Scores tracked per player + high score.

Score values per enemy type (table at P-ROM $3F7B0, type mapping at $3F8F0):

| Enemy type | Score | Enemy type | Score |
|-----------|-------|-----------|-------|
| 0 (basic) | 10 | 20 | 2,000 |
| 2         | 10 | 21 | 1,000 |
| 11        | 50 | 22 | 500 |
| 12        | 100 | 23 | 2,500 |
| 13        | 200 | 24 | 1,000 |
| 14        | 600 | 27 | 200 |
| 15        | 10,000 | 28 | 250 |
| 16        | 2,500 | 29 | 10 |
| 17        | 150 | 34 | 2,000 |
| 19        | 150 | 35 | 5,000 |
| — | — | 36 | 100 |
| 37        | 1,500 | 46 | 1,000 |
| 38        | 20,000 | 47 | 250 |
| 41        | 3,000 | 49 | 1,500 |
| 50        | 7,000 | 52 | 15,000 |
| 51        | 7,000 | 53 | 1,000 |
| 58        | 100,000 | 60 | 800 |
| 61        | 400 | 62 | 150 |
| 63        | 15,000 | — | — |

Range: 10 (basic ground enemies) to 100,000 (boss/rare).

### Extra life thresholds **to be confirmed**

Table at P-ROM $7280. DIP-switch selectable (field $10FD84+6/+7):

| Setting   | First bonus | Then every |
|-----------|-------------|------------|
| Off       | — | — |
| Option 0  | 50,000 | 30,000 |
| Option 1  | 100,000 | 50,000 |

Extra life routine at $AB80: increments lives (field +$5C), capped at 99 max,
plays sound $DA.

### Lives **to be confirmed**

Initial lives from DIP switch at $12C00+: 2, 3, or 4 (default 3, stored at $10FDC4
during init, then copied to player struct +$5C).

Maximum: 99 (checked at $AB8E: `cmpi.w #$63, $5C(a1)`).

### Invulnerability durations **to be confirmed**

Countdown timer at player struct +$4C, decremented every frame. When non-zero,
the ship flashes (bit 6 of byte +$00 toggled). Values found in the P-ROM:

| Context | Frames | Seconds (59 Hz) | P-ROM address |
|---------|--------|-----------------|---------------|
| After fly-in entry | 64 ($40) | ~1.08 | $8C1E |
| After death/respawn (main) | 100 ($64) | ~1.69 | $9184 |
| After death/respawn (alt) | 80 ($50) | ~1.35 | $8E70 |
| Short invuln states | 48 ($30) | ~0.81 | $8F1A, $9456 |
| Minimal invuln | 30 ($1E) | ~0.51 | $950A |

For the port at 50 Hz: scale by 50/59 (e.g. 100 frames → ~85 frames at 50 Hz).

### Player weapons

Decoded in `docs/weapons.md` (main shot `$9CB0`/`$A516`/`$A588`, charge glows
`$A3D8`, options `$A6E2`/`$A80C`, shield `$AC68`/`$ACFA`, player hit `$AD42`, hit
tests `$B73E`/`$CDC6`/`$BD02`, items `$BACE`, enemy shots `$BB46`, bombs `$9DB4`).
In short:
- Button A: a press fires one shot (v +$60 per frame, damage 1) if 3 of the 18 shot
  slots are free, the options fire with it; no auto-fire. Held 15 frames: the charge
  glows start, the level rises by 1 per frame to 4 x $14 ($0F with fast charge);
  released: charge shot of level 1-4 (damage 8/$10/$18/$20, v +$50, pierces what it
  kills). `+$6C` is the hum timer, not a fire cooldown.
- Hit test of the objects (`$CDC6`, every other frame; fans and capsules every
  frame): boxes of `$18200` (simple, complex list, or per frame; u half low nibble =
  flags: bit 0 armoured, bit 1 solid); contact with a non-solid box kills the player
  (the shield takes it), a solid one pushes it; the options (1), shots and bombs
  touching it add their damage; HP -= damage (x2 for the big enemies, +$75 bit 7).
- Options: 2, at ship v - $20, u -+ spread ($20 -> $180), they fire with the ship,
  absorb enemy shots, hit for 1; lost on death (they drop as an option item). A
  second option item gives fast charge. Shield: 3 hits, also against contact.
- Bombs (button B, stock of 3, starts F H W; one at a time): W = one explosion at the
  screen centre (214 frames, damage 1, box +-$680), F = fire wall across the floor
  rolling forward (damage 4), H = 16 homing missiles (damage 3, blast 1).

### Title screens and launch level

Decoded in `docs/intro.md`. In short:
- Attract title (`$2926`): the logo is big font char 9 on the fix layer (35 x 4 tiles
  $523-$5A1, palette 6, rows 9-12), the ship graphic $20 turns under it (anim `$475A`,
  144 frames), INSERT COIN / blank / GAME OVER / blank blinks (32 frames each), (c) SAMMY
  1992. With a credit, the start screen (`$2AFE`): PUSH / START BUTTON blinking, TIME 30
  (BIOS timer: 82 frames, then 60 per count); at 0 the BIOS starts the game itself.
- After START: the how-to-play screen (`$6DD0`), then the launch (stage 0, `$31C2`): area
  0 = sky with clouds (layer 0, half speed, repeated) under the grey base (layer 1, once,
  ragged right edge); player states $24/$28-$34: ship (graphic $01 frame 36) in its sled
  (frames 24-34), engines from timer $44, then the scroll speed rises by $2000 (16.16) per
  frame up to 16 px; at pos $246 the sled engines stop, beyond $291 the sled falls behind
  and the ship drifts back to v $700, detaches (trail graphic $5E), boosts off by +4 per
  frame, fade; then READY and stage 1 (fly-in).

### End of a game (MVS, checked in MAME)

- Death: player states $10/$14 (`$8CEA`: explosion, 3 debris), then state 0; the game
  is frozen meanwhile (MAME). With lives left (`$2DF6`): fade out ($4828: palette fade
  `$20B6`, then 19 frames), black (the HUD stays), "READY" (yellow, ~row 11), the stage
  restarts ($2CB6, `$8868`: a life less) at the restart point: `$6360` counts the area
  checkpoints passed (area descriptor + $A: list pos.w, $FFFF; stage 1: 1408, 2592),
  `$638E` gives the scroll position, the record reader starts at the section after it
  (`$DEAA`; stage 1 sections start at pos 240, 1420, 2608); then the ship flies in
  (player states 4/8, `$8B46`: from v -64 by +24 per frame up to $500, blinking, its
  shadow graphic $5E 16/17 at v - $90; then invulnerable 64 frames, `$8C1E`). MAME:
  death at 2662, frozen to 2760, fade to 2800, READY 2840, fly-in 2862-2919.
- During the game the MVS BIOS blinks "INSERT COIN" / "PUSH START" on the free 2P side
  of the HUD (30 frames on, 30 off).
- No life left (`$2F52`): bomb stock cleared (`$AAAE`), continue (`$3344`, `$8148`):
  "CONTINUE?" in the big font (message 13 of `$FF6E`, text mode $0E: 2 x 2 fix tiles
  per character from the table `$105A8`) at fix row 12 column 9, the count 9..0 at
  column 29 (60 frames each; a button skips to the next count), "INSERT COIN" / "PUSH
  START" below; the BIOS shows the same in the HUD on the 2P side (cyan). START with a
  credit: credits - 1, lives and bombs back (`$881E`), the game goes on. AES: the
  number of continues is the byte a6+$26 (100 = unlimited), no credits.
- Game over scene (`$448C`): graphic $6D frame 5 (kind 8 of 4 frames: sunset, mountains,
  desert, wreck) at x16 0, y8 $780, its 4 palettes; 8 letters (graphic $61, table
  `$45E4`: frame base, y8 $440, x16 $480..$1000) with the animation `$4614` (24-frame
  turn, 4 turns; its $F2 event starts the next letter, 13 frames later); a button ends
  it; then 89 frames, the attract mode.
- Fix layer texts (`$124B6`): message table `$FF26` (Japan) / `$FF6E`, bytes = tile $300
  + char; $0A row col, $0C palette, $0D next line, $0E big font.

### End of a stage (MVS loop `$3526`, `$3608`; checked in MAME)

- Stage and area: a6+$10 = a6+$E (stage n uses area n, `$2D84`); 6 stages (word `$2824`),
  then the ending (`$3EE2`, see "The ending").
- Counted objects: at the stage start `$CB56` sets a6+$5AAD from the table `$CB2A` (1 for
  stages 1-5, 5 for stage 6; when not 1, minus the section a6+$12 and a6+$21 set). An
  object with +$1 bit 2 is counted: its last hit with a count of 1 sets a6+$1E bit 1 (the
  player can no longer be hit: `$BAAC`, `$BB46`); its destruction (`$CF62` first part,
  `$CFBA` part) decrements the count (a6+$21: `$DF10` also moves to the next section),
  and at 0 sets a6+$20 (cleared).
- With a6+$20 set: once the continue timers a6+$29/$2A are 0, music request $0A, 90
  frames of game, then a6+$1F = 1: the ship flies away (state $18 `$8F0C`: speed 0,
  $4C = $30 frames for P1; state $1C `$8F4E`: the countdown, then the trail graphic $5E
  animation `$B1EC` at v - $90 and sound $D9, then v += speed, speed += 2 (`$856C`) up to
  $80, until v >= $2000: hidden, a6+$1F = 0).
- Then `$2082`, `$4828`, request $30, the bonus screen `$7F64`: 18 frames, 48 frames,
  message 11 (big font, palette 0: "STAGE   CLEAR", fix row 11 column 7), the stage
  number in palette 1 at `$726B` (column 19), message 12 ("CLEAR BONUS", yellow, row 15
  column 14), the bonus (`$8008`: BCD, `$8110` per stage: 0, 5000, 8000, 10000, 15000,
  20000, 25000, plus `$812C` per condition of `$AEDE`: no death in the stage (+$59 bit 7)
  1000, options (+$12E) 500, shield (+$288) 500, 3 bombs (+$52) 500, all three 1000) at
  `$7212` (`$70F0`: 8 digits, the first 6 blank while 0); 60 frames or a button; the count
  (`$804E`: the highest place first, each step 5 frames, request $CE, into the score; a
  button: the rest at once, `$80D8`). Then request $0A, fade, 60 frames, the next stage
  (READY, the fly-in). MAME, from the ship gone: black +12, texts +88, the count from
  +154 (6500: 11 steps), READY 120 frames after the count, the stage 28 frames later.

### Stage 2 findings (checked in MAME)

- Floor tile auto-animation: area descriptor byte 0 (`$63DC`) = LSPC auto-animation speed
  (0: off, `$3C0006` bit 3); area 2 uses 8 (a step every 9 frames). Tiles with attr bit 2
  take the counter's 2 low bits in their code (bit 3: 3 bits): stage 2's water, 1590
  floor tiles, 4 frames each (not a colour permutation: ~80 pixels of 256 move).
- Formation flags a6+$5AB0: set to $FF at every stage start (`$CB8E`), cleared by object
  scripts (`$F726`, opcode $32); scripts test them (`$FA10`, test $16).
- Path opcode $31 (`$F6E8`): sets +$57 bit 6 and yields; the next hit test (`$CDC6`,
  `$CECE`) returns -1 and the object is removed (`$CF62`, no explosion). Removal by range
  also goes through `$CF62`, which counts a counted object. (Stage 2: the param-4 cubes of
  type $18 vanish this way at once.)
- Behaviours (`$E546`, inits `$E510`): 2 frame by heading (32 directions, when it
  changes), 3 animation base + 32 directions, 7-9 rate = |speed| / 8 + 1 then as 6 / 3 /
  64 directions; inits: 2, 4 +$26 = $FFxx; 3, 5, 8, 9 animation 0; 6, 7, $0A the
  animation of the frame field.
- State 4 (`$D4FC`, type $17, op 1 chain): the head runs its script; each segment moves
  along its heading at the speed of the one before, turns to it (atan2) and is put at its
  distance +$2A; its animation starts after +$2C frames; the death: segments explode one
  after the other (+$29).
- Animation command $F6 (`$5BB8`): +$20 = duration, +$4 = the low byte of the next word,
  the object's hardware palette (0: allocated by graphic, `$1FA6`). In stages 1-6 the
  enemies only use $F6 00 (their own palette again); the items (types $01, $3E) also use
  2 and $FB (their flashing): not ported.
- Alternate hit tests: `$CDF6` flips a6+$5AAE for every object it tests and tests on one value;
  `$CD2A` sets $5AAE from $5AAF each frame and flips $5AAF (^$81): an object is tested every other
  frame whatever the count of objects. Hit points (`$E404`): > 0 as they are; $FFF0-$FFFF (-16..-1)
  never destroyed ($FFFF also stops enemy shots, `$BC0E`); 0 or below -16: x2 (>= $FFF0: $FFE0),
  "big" (+$75 bit 7, damage x2, x1.5 when a6+$5 = 3). Chains (`$D574` head, `$D6C4` segments): each
  part is tested; destroyed: $E860 (explosion), +$29 = $FA, +$3C = $C.
- Hit flash (`$CEBA`): an object that survives a hit gets +$29 = 3 and palette $FB (colours
  2-15 white, `$61F2` on its graphic's nodes); each frame `$CDC6` counts +$29 down, odd: its
  own palette again (`$6210`), even: $FB. White, own, white, own; under fire (a hit every
  other frame) it alternates at 30 Hz.
- Floor layers and sprites (`$63DC`, table `$62DC` by the descriptor's config byte & 3): the
  first sprite of layer 0 / layer 1 (a6+$1CE, $1D0): 1 / $16 for configs 0-1, 1 / $EB for
  2-3; the objects from $2B (a6+$1D4). Config 2 (areas 1-4) puts layer 1 over every object:
  the rails of stage 1, the statues and arches of stage 2, the trees of stage 3, the rocks
  of stage 4. Area 6 (config 1, a half speed back layer): both under the objects.
- Enemy shot boxes (`$BB46`, `$BD02`): the shot's +$38, set by `$B6C0` when its graphic is
  set and by `$B710` at each new frame field when the graphic has a table per frame: the
  graphic's `$18200` entry (0: no box, the shot hits nothing; v/u halves; or a list). Beams
  (graphics $46, $66, $72) grow to 400-670 u long; the charge frames have none.
- Compound graphics (top byte 4; see "Display lists"): the part with the largest dy is
  drawn first (MAME's sprite numbers on the crab of stage 2, type $41,
  graphic 49: parts 10, 9, 8, 7, 1, 0, 5, 4, 3, 2). In list order the crab's body went
  under its leg segments (black face); reversed, the shadow of the stage 1 boss went over
  it.
- A very large dy of a part (|dy| > $800) is not a hidden part: it only sorts it behind
  everything (or over, when negative) in the display list, its graphic's anchor gives it back.
  Half of the turning panels of stage 1 ($30, types $04, $08: dy 4864), the ends of the
  platform of stage 3 ($53), a wing of the butterfly ($27, stages 3 and 5) were missing.
- Compound parts carry their own flips (the attr word, the part node's +5: bit 0 mirror,
  bit 1 vertical): the worm of stage 3 (type $12, graphic $1E, parts $FA) has its frames
  25-48 as frames 1-24 mirrored this way; unflipped, the dark back of each segment showed
  (black blocks).
- Flips (frame word 4 or object +5, exclusive or): a flipped frame is mirrored around its
  anchor (`$56C0`, `$56DC`): left edge = anchor - width + 2 px (normal: anchor_x to the
  left), the same for the top; so a tile at x goes to -14 - x. In a kind 8 frame the offset
  of a flipped part is negated too (`$574E`). Checked to the pixel in MAME: the title ship
  ($20), the bomb W ($58: shown one frame in two).
- Kind 8 frames (`$5724`) draw their parts in the palettes of the object's graphic (+4 is
  kept, only the flips change), whatever the part's graphic.
- Decor objects (`$6B6E`, `$6C26`, area descriptor +2): pos.w (image x), height.w,
  gid:frame.w ($8000 end, $8001 jump: pos.w then a relative pointer, stage 5). The next one
  is created (one per frame, 31 at most, pool a6+$BA0 of 10-byte nodes) when a6+$A20 +
  $150 >= pos: x = (pos - A20) * 16, y = (height - A1E) * 16, then moved with the floor
  (a6+$A10, $A0E); freed below x = -160 px. They are the $1E0 display list, drawn after
  the $1D8 one (`$5492`): over all the objects. Stage 3: graphic $55 (forest, mushrooms,
  nets); their y often wraps (the Neo Geo lines loop at 512).
- Enemy shots (`$EA0A`, pool a6+$4CFE of 32 x $40, state +$3C: 4 moving `$ED36`, 8
  attached `$EEB8`): the definition ($2000C table, per type) holds the kind (4 aimed, 8
  attached, $C fixed, $10 along the heading) and, before its animation, a graphic word
  (high byte; 0: the common shot graphic $37). Kind 8 (`$EB80`: flame throwers, stages
  1-4) keeps the parent (+$2A), its serial (+$29 = parent +$74, a6+$5AAC) and the raw
  offset and distance words (+$32, +$34); it follows the parent's screen anchor + (+$32 +
  +$34, (+$32 - +$34) / 2) + definition (+8, +$A) while the serial matches, animates, and
  at the end of the animation or a move ($F2, d1 = 1 also detaches) drifts along v by
  its speed (definition +2 + difficulty) until v <= -$200. Shot types with a graphic of
  their own seen per stage: 1: 5 ($46), 2: 3 ($46), 3: 10 ($46), 4: 11 ($5D), 15 and 16
  ($66), 17 (kind $C, $E7).
- Hit boxes ($18200, `$B6C0`): a long per graphic: 0 none; positive: one box (v half
  << 16 | u half); negative: a pointer, either to a per-frame table (first word 0: longs
  per frame, each a box or a pointer to count.w + boxes) or to one list for every frame:
  a marker word ($FFFF), then count.w and the boxes (`$B6EC` skips the marker). The
  generator read the marker as the count: the armour of the stage 1/5 boss (graphic $12)
  got huge boxes that stopped every shot, the boss could not be hurt.
- The hit test toggle (`$CDF6`, a6+$5AAE bit 0) flips for every object that reaches the
  test, with boxes or not: one test in two per object, the phase depending on the objects
  before it (the port flipped it only for objects with boxes: the boss body was never
  tested).
- Stages with several counted objects (stage 5: 5 bosses, `$CB2A`): two wave lists
  (a6+$21, `$DEAA`): A in absolute positions, B per section in positions from the
  section's start (a6+$5B3A); each counted object destroyed starts the next B list
  (`$CF62` -> `$DF10`); the restart point is the number destroyed (`$638E`: checkpoint
  n - 1). Area 5: palette commands $8002/$8003 start palette animations (`$20B6`, table
  $7A004: not ported); its decor list loops ($8001 at pos 5120 back to 4096: a6+$A20 -=
  1024, the floor loop).
- Display lists: a6+$1D8 (and a6+$1DC, chosen by a6+$2E6 at insertion, `$605A`) are
  linked lists (+$E next, +$12 previous) kept sorted by +8 (screen height), descending:
  insertion `$5CC4` (before the equal ones), re-sort each frame `$5F46` (stable). Objects
  higher on the screen are drawn first, the lower ones over them (the bone serpent $1A of
  stage 3: each segment covers the open back of the one before).
- $1D8 (`$606E`) holds everything: the ship, its options, shield, shots and glows, the
  missiles (bomb H), all the enemies (ground or air), their shots, the explosions. Then
  the decor ($1E0), then $1DC (`$6066`: bombs W `$9E48` and F `$9F56`, bonus score
  `$DDD6`), drawn over all (`$5492`).
- A compound graphic (top byte 4, `$60DE`) puts each part in the list as a node of its
  own ($1A bytes, pool a6+$2EA; +8 = the object's + the part's dy, `$6120`), the object
  itself is not in it. So other objects come between the parts: the posts of the gate
  walls of stage 1 (one behind the fan, the next over it), the item inside the capsule
  ($24), the ship inside its shield ($40).
- At the same +8 a child part is drawn after its parent (the turret of the tank, type
  $0F, MAME), the parts of a compound from the last to the first.
- Path holds: `00 00` keeps +$4A on itself (`$F26C`); the code after it runs only when the
  path pointer is set from outside. Stage 2: type $62 (path 0, $031A9A) holds at $031AB2,
  yet MAME spawns its record $63 ($031AC4) 178 frames later: the mechanism is not found
  (the port does not spawn $63).
- The player is pushed by solid boxes only when vulnerable (`$B752`): captures made with
  the player invulnerable differ from the port's INVULN variant there.

### Enemy/object system

19 objects maximum, each $42 (66) bytes, stored at a6+$1848.
Update loop at $A588 iterates all slots each frame.

Object state machine at field +$3D (dispatched through table at $A5A8):
- State 0: inactive
- State 4: spawn/init (set up tile, animation)
- State 8: active movement
- State 12: death/explosion

#### Enemy movement
- **Floor enemies** (on-floor flag +$36 set): follow scroll speed from a6+$A0A/A0C
- **Flying enemies** (+$36 clear): independent speed of $60 (96) or $50 (80) internal
  units per frame added to X, plus scroll speed added to Y
- Removal boundaries: derived X > $C00 (3072) or combined Y > $1300 (4864)

#### Scroll system
- Path-driven, not constant speed
- 32-bit fixed-point position at a6+$A12 (X) and a6+$A16 (Y)
- Per-frame deltas extracted at bits 16+ → stored at a6+$A0A and a6+$A0C
- Scroll follows the isometric floor path defined by level data

### Stage spawn tables

Dumped by `tools-py/vp_waves.py STAGE [--csv]`.

`$020000` is a header of long pointers to data tables (read as `movea.l $2000x.l`):
- `$020000` -> `$02007A`: type script table, one long per object type (indexed by
  the record's type byte, `$E372`); each script is bytecode, first byte = opcode
  (jump table at `$E392`: 0 -> `$E3A2`, 1 -> `$E456`, 2 -> `$E49E`)
- `$020004` -> `$023318`: stage table, one long per stage index (a6+$E). Index 0 is
  an empty block, 1-6 are presumed to be stages 1-6 (sizes 1270, 1678, 845, 1381,
  691, 1501 words), 7-14 are small extra blocks **to be confirmed**
- `$020008`..`$020028`: 9 more tables, not yet identified

Stage block: `count.w`, then `count-1` section offsets (`.w`, relative to their own
address), then records up to `pos = $FFFF`. Sections are restart points: after a
death the reader restarts at section a6+$12 (`$DEAA`, `$DF10`).

Record (`$E000`), 10 bytes, 14 when the type is `$FF`:

| Field | Size | Meaning |
|-------|------|---------|
| pos | .w | spawn when integer part of scroll counter a6+$A12 >= pos (`$DF5E`) |
| flags | .w | bits 0-1: condition vs a6+$A, bits 4-7: condition vs a6+$3 (0 = always); bit 15: exact match instead of <= **meaning to be confirmed** (difficulty / players) |
| u | .w | isometric world coordinate (signed); `u & 3 == 3`: relative to player |
| v | .w | isometric world coordinate (signed) |
| param | .b | stored in object +$41 (variant: pattern, direction...) |
| type | .b | stored in object +$40, indexes the type script table |
| script | .l | only when type = `$FF`: custom script pointer, stored in object +$44 |

Projection at spawn (`$E0DE`): screen x = u + v, screen y = (v - u) / 2 (object
+$6 and +$8), world u/v kept in +$18/+$16. Objects are $80-byte slots at
a6+$1CFE (allocated by `$CBE2` from a free list a6+$1CEE), a different pool from
the 19 x $42 objects at a6+$1848 **to be confirmed**.

Scroll counter a6+$A12: 16.16 fixed point, initialised to `$14(a6) << 16` (160 for
stage index > 0, `$6460`), incremented each frame by the speed a6+$CF0 (`$6752`).
Speed: `$8000` = 0.5 unit/frame at stage start (`$63C4`); changed by a scroll path
command (`$6B14`: word << 4); cleared (scroll stops) at `$918A` (boss). Debug: speed
x16 when bit 4 of $100088 is set and a button is held (`$6756`). At 0.5/frame the
4288 units of stage 1 last ~8600 frames (~2 min 25 s) **to be checked in MAME**.

### Stage floor maps

The floor is drawn with sprite columns (16 px wide, 32 tiles = the whole 512-line
sprite space) forming a flat image in screen space (the isometric view is in the art),
scrolled in x and y. Decoded by `make_vp.py` (`area_floor`, `area_palettes`).

- Area table: `$080000.l` -> one long per area index a6+$10 (0: launch sequence, 1: stage
  1, ...). Descriptor (`$63DC`): LSPC mode byte, config byte (bits 0-1: 0 = one layer,
  1-2 = two), `$b7e` decor object list (pos.w, x.w, gid.w: graphics created when the
  camera gets within $150 px, `$6B6E`), `$a74` table, `$b88` checkpoint positions, then per
  layer: mode.w (4 = normal speed, 8 = half, $C = double) and a segment list pointer.
- Segment (10 bytes, `$64FC`): count.w (0 = repeated for ever, $FFFF = jump by the next
  word), height.w and width.w in 16 px, block.l (0 = empty). Block: n.w, a dictionary of
  n x 4 bytes of 2-tile strips (code.w, attr.w twice: 16x32 px), then width x height/2
  strip offsets (column-major, byte offsets into the dictionary). Column uploads go
  through RAM buffers at $107642 (`$6C96`).
- Stage 1 (area 1): two layers at the same speed; layer 0 = block $087F8E (256 columns) then
  block $08B700 (64 columns) repeated, layer 1 = block $08C192 (256 columns), 4096 + 1024 x
  512 px, palettes 16-23.
- Palettes (`$202A`): `$07A000.l` -> per area index + 1, a list of copies count.w, source.l,
  palette RAM destination.l (area 1: $80 colours from $07A368 to palette 16), ending with 0.
- Position (checked on two MAME snapshots): screen x 0 shows image x = a6+$A20 (= camera
  pos + lateral), the Neo Geo screen top shows image row (92 - a6+$A1E) mod 512 (a6+$A1E =
  pos / 2 without lateral camera).

### Object type scripts

Type script (`$E372`), first byte = opcode:
- 0 (`$E3A2`), 20 bytes: `00 gid sub state ?? beh path? flags anim.l path.l extra.l`
  - gid -> object +$2 (graphic id, see below), sub -> +$3 (frame field)
  - state << 2 -> +$42: state handler (table `$CD84`, see "Object state handlers");
    it is not the hit points
  - hit points: +$3E from the table at ($20010) by gid (`$606E`): > 0 hit points,
    -16..-1 not destroyed by shots, below -16: 2 x value on 16 bits (`$E404`: tank
    $8060 -> 192, boss body 656); +$78 = half of it (test $15)
  - beh << 2 -> +$1B: behaviour, index in the jump table at `$E51A` (`$E510`)
  - path? (<< 2 -> +$48): when non-zero, the path table is indexed by the record
    param (+$41): `path = path + path[param]` (relative words)
  - flags & $1F -> +$1
  - anim.l -> +$1C (animation table), path.l -> +$4A, extra.l -> +$2A (sub-object
    offset dy.w dx.w used by opcode 2)
- 1 (`$E456`): `01 n` + n scripts, children chained by +$44, same world u/v
- 2 (`$E49E`): `02 n` + n scripts, children placed at parent screen pos + extra
  (children come from a second pool, a6+$1CF2, updated by their first part)

### Object state handlers (+$42, table `$CD84`, objects a6+$1CFE, 48 x $80)

All of them start with the camera motion: objects with +$1 bit 0 ("ground") move
with the floor (screen += a6+$A0E/$A10, u/v recomputed from the screen), the
others only get u += a6+$A0C (lateral camera): **flying objects do not follow the
scroll along v** (disc of the demo: v -24 per frame, its velocity). Then `$CDC6`
(hits), the path (`$F06C`), the behaviour (`$E546`), and the removal ranges:
- 1 (`$D002`): v in [-$400, $1800), world u in [-$1000, $1000)
- 2 (`$D276`): v in [-$F00, $2300) (cogs, towers, walkers, ring members)
- 3 (`$D3B4`, composites: tank $0C, cannons $0F, boss $06): as 1, then each part
  of the +$44 chain is placed at first part + (+$2A, +$2C) as (v, u), runs its
  path and behaviour, and keeps its new offset; a part with +$1 bit 3 can be
  destroyed on its own
- 5 / 6 (`$D932` / `$DA98`, types $21 / $33 of the $FF gates): see "Gates" below
- 7 / 8 (`$DB62` / `$DC90`, types $23 / $01 $02 $3E of the $FF capsules): see
  "Capsules and items" below
- 9 (`$D146`, turrets, ramps, hatches): v in [-$300, $1700)

### Gates (states 5 and 6, checked in the MAME attract demo)

A fan (type $21, graphic $19, ground, not destroyed) holds a sliding wall (type
$33, graphic $4A: compound of 15 posts of graphic -22 = $EA, frames 1, 2 x 13, 3).
- Fan (`$D932`): floor motion, path, then each hit of `$B73E` adds to the spin +$2E
  the hit value (/4 when > 1) x +$1C word 1 ($200), negated when the shot u >= fan u.
  Spin != 0: wall motion d1 = spin x word 2 ($320) / 65536; when the fan u -$40 (+$40
  when d1 < 0) is inside the wall extent (wall u + table words 0, 1 = +-1792), the
  wall gets +$30 = d1, halved (and the spin halved) when it goes towards the side of
  the limit +$34 (sign of +$34); a wall world u beyond the limit is clamped there and
  stops the spin. Then angle +$54 += spin, frame = byte (+$1C + 6 + ((angle x 4) x
  word 0) >> 16), and friction: spin -= (spin + 15) >> 4, 0 when it would change sign.
- Wall (`$DA98`): floor motion, u += +$30 (cleared); hit by shots on alternate
  frames; post i (world u = u + a6+$A1C - 1792 + 256 i) shown only when its world
  u is in [+$2A, +$2C) (lo -3072, hi 2048 or 3072): pushed off the floor, the posts
  disappear. Removal of both: v in [-$400, $1800).
- Stage 1: pos 1420 and 1676 (fan at -$120, -$640 from the wall, limit +384: the
  wall can only go towards -u) and 1584 (fan at +$5C0, limit -384). In the demo, the
  player shoots the fan and the wall slides to world u -2266 in ~150 frames.

### Capsules and items (states 7 and 8)

- Capsule (type $23, graphic $24, flying, 1 hit point, `$DB62`): motion, path,
  behaviour; removal v in [-$400, $1800) and world u in [-$1000, $1000), with its
  item. Shot (`$B73E`): score, debris (`$E860`), the item gets animation [param + 1]
  (`$E4F2`) and sub-state +$3C = $C. Otherwise the item is placed on it and runs its
  behaviour.
- Item (`$DC90`, sub-state +$3C: 4 init, 8 held, $C free, $10 pickup animation):
  free: v += a6+$A0A (-8, only seen by the removal test: the floor motion then
  recomputes v/u from the screen position), floor motion, path, behaviour, then `$BACE` (contact with the player) -> code d1 for
  `$AA00`: type $02 -> 4; type $01 by frame field: < $F (W, blue) 1, < $1D (H,
  green) 3, < $3D (F, red) 2, else (star) 6; type $3E: field $19 -> 7, else 5. Code
  6 returns the bonus count: the item shows the bonus score (graphic $56 frames
  $4B + 2 (n - 1) and the next, 2 frames each, 32 times; scripts at `$DDFC`) 16 px
  higher; the others remove it.
- `$AA00` codes: 1-3 bomb types (stock a6+$D8E count, max 3, a6+$D8F.. types: when
  full the oldest is dropped), 4 options (`$A6E2`; when already there: bonus), 5
  shield (`$AC68`, hit count word at $20054), 6 score bonus (`$AB2C`: +$56 count, max
  8, BCD scores at `$B234`: 500, 1000, 3310, 5000, 10000, 33100, 50000, 81560),
  7 extra life (`$AB80`, max 99). Sound $DC (pickup), $DD (bonus).
- Stage 1 capsules: pos 368 and 2611 (item $02: options), 1768, 2608 and 4032 (item $01:
  letters).

### $FF formation records (`$E188`)

The record script (+$44) starts with a kind word:
- 0 (`$E19E`): ring: `count.w radius.w angle.w step.w` then `param.b type.b` per
  member; member i at centre + (cos, sin)((angle + $80) >> 8) x radius / 256, heading
  angle + $C000 ($4000 when step < 0), then angle += step. Stage 1: 16 x types
  $16/$05 (radius $680) and 4 x $2B (radius $100) at pos $864.
- 4 (`$E24A`): child type (word) at the record position, +$2A.l (lo, hi), +$34.w,
  then the record object becomes the parent type (word) at v/u + 2 words and holds
  the child in +$44 (gates: wall $33, fan $21).
- 8 (`$E2E2`): the record object becomes the capsule type (word) and holds an item
  param.b type.b in +$44 (animation [param], sub-state 8).

Behaviour 4 (`$E5BC` / `$E64A`): frame (and graphic when non-zero) from the table at
+$1C by heading: entry ((+$54 >> 8) & $FC) >> 1, 64 directions.

Records: condition `$E000`: d1 = flags & 3, d2 = flags bits 4-7; bit 15 clear: d1
<= a6+$A and (d2 = 0 or d2 <= a6+$3); set: d1 = a6+$A and (d2 = 0 or d2 = a6+$3)
(a6+$A = a6+$3 = 1 in stage 1, MAME). Position (`$E10C`): u & 3 = 0: u = 2(u & ~7)
- a6+$A1C, v = 16 v; 1: v = 16 v - (a6+$A1A + a6+$A0A) & $FFF0; 2: map coordinates;
u bit 2: mirrored (u negated, +$75 |= 6) when the player is on the u < 0 side.
Opcode $2F spawns a record relative to the object (u & 3 = 3, `$E0B6`): u += (object
u + a6+$A1C) & $FFF0 / 2, v += object v >> 4, then mode 0.

### Object coordinates (measured in MAME)

Objects of the $80 pool keep v (+$16) and u (+$18) in 1/16 pixel, relative to the
camera; the camera moves +8 v units per frame (scroll 0.5 px/frame). Screen anchor of
the sprite (Neo Geo 320x224): x = (u+v)/16, y = 181 - (v-u)/32 (y8 = (v-u)/2 is
"up"). Measured on two saucers of the attract demo (frame 2790) to +-2 px. A spawn
record (u, v) gives u = 2(u & ~7) - lateral camera (a6+$A1C), v = 16 v (turret at pos
1856: record u=768 v=320 -> u=2341 with $A1C=-805, v=5120). Record v ~320-384
places flying enemies just past the top/right edges.

Map objects (record u & 3 = 2: scenery, ramps, some turrets; u ~ 7000-14000, v ~
1600-3600) are placed in world coordinates: world v = 2(u & ~7) + 8v + 8, world u =
-2(u & ~7) + 8v; camera-relative v = world v - a6+$A1A (16 x camera), u = world u -
a6+$A1C (checked on 7 spawns of the demo to +-10). They appear ~520 px to the right and
scroll in with the floor. u & 3 = 1 (two cogs of stage 1, v = 3608) is not decoded.

MAME tooling: `mame viewpoin -rompath emu/mame/roms -video none -sound none
-nothrottle -autoboot_script X.lua`; the attract demo plays stage 1 from section 1
(camera 1464) at frames ~1700-4500. Work RAM a6 = $108000.

### Path bytecode (+$4A, interpreter `$F06C`)

Run once per frame: executes opcodes until one yields, then the motion primitive
selected by +$49 moves the object (`$F23C`). Simulated exactly by
`tools-py/vp_paths.py` (velocities identical to MAME for saucer path $0A/$13 except
where it depends on the player).

- byte >= $80: test `op & $3F` (table `$F7DC`), bit 6 = negate, then a parameter
  byte, test-specific bytes, an offset word: true -> jump (offset 0: continue),
  false -> continue (offset 0: skip the next instruction). `$FF` = goto.
  Tests (extra bytes): 0/1 |vel v| / |vel u| >= w (2), 2 vel^2 >= b^2 (2), 3 player.v
  + w - obj.v <= 0 (2), 4 player.u + w <= obj.u (2), 5 sign of a cross product with the
  player (0), 6/7 |player.v/u - obj| <= w (2), $0E timer +$69 (param 0) or +$6A elapsed
  (0), $0F difficulty >= param (0), $10 a6+$5 != 3 (0), $11 object event flags & param,
  cleared when read (0), $12 a6+$5AAA & b == b2 (2), $13/$14 object variable +$76[param]
  == / < b (2), $16 formation flag a6+$5AB0[idx] compare (2), $17 what the player has, a6+$5B30 (2): made
  each frame by `$CCFC` from `$888C` (bit 0 options, 1 shield, 2-4 a bomb of type 1-3 in stock; the next byte:
  the number of bombs): (flags & b) == b2, or != 0 when b2 = 0. The capsules use it: those whose item the
  player has fly away.
- `00 cmd params`: wait for the current motion to end (+$52 counts down), then start
  primitive `cmd` (`$FA82` table); `00 00` = stop reading, keep the motion for ever.
  1: linear `dur dv du`; 2: acceleration `dur av au` (velocity clamped to +-$40);
  3: `dur v0v v0u av au` ($8000 = keep); 4: polar `dur angle speed rampstep
  ramptarget` (velocity = speed x (cos, sin) of angle / 256, angle byte 0 = +v,
  $80 = towards the player; angle word $8000 = keep, $8001-$81FF = relative, else
  absolute and mirrored by +$75); 5/6: arc `radius length angle speed rampstep
  ramptarget` (angle += speed x ($28BE6/radius) / 256 per frame until length/16
  angle units are done; 6 moves along the heading, 5 around a centre).
- Others: $01 set +$68 (yields), $24 wait +$68 frames, $02 set +$69, $03 set +$6A, $05 sound, $06 spawn
  (4 words, `$EA0A`: shots...), $19 mirror (+$75 ^= b), $26 animation, $27 wait for
  object flags, $28 turn towards the player (max step b), $29 end motion, $2A yield,
  $2B flag +$1 bit 0, $2C wait end of motion, $2D/$2E object variables, $30 event
  script (+$4E), $31 stop, $32 formation flag op.
- Trigonometry (`$11438`): (sin, cos) x 256 of the angle byte, quarter-wave table
  at `$11494` (4096 = 1.0).
- Program counter: most opcodes store the address of the next one in +$4A, but tests,
  `$FF` and `$20` jumps, `$0E`-`$16`, `$27` (when it continues), `$28` and `$29` do not:
  when the next opcode yields (`00` waiting, `$24`, `$27`, `$2A 00`, `$2C`), they run
  again next frame (polling loops such as "wait until the player is near").
- Skipping (a false test with offset 0) uses the ROM length tables of `$F0D6`
  (opcodes `$F126`, motion commands `$F11E`, tests `$F7C4`, indexed by the byte &
  $7F; `$2F` followed by `$FF` at +9: +4): they do not always match what an opcode
  reads (motion commands are 2 shorter, test $0A 2 shorter, opcode $03 2 shorter).
- More opcodes: $0E/$0F v or u += b, the other += velocity; $10/$11 velocity +=
  b then move; $12 accelerate along an angle (both added to v, as the original);
  $13/$14 v or u +- b towards the player; $15 move towards the player by w / 256
  (b added to the sine byte); $16 target player; $17/$18 +$43 |= b / &= ~b;
  $23 +$68 = b; $25 animation by heading (angle x n / 256 + base); $2B +$1 bit 0 =
  (b = 0); $2F spawn a record; $32 formation flags a6+$5AB0[i] set/add/or/and/eor;
  $33/$34 +$1 |= / &= b; $35 debris (`$E860`). $28 turns by exactly the step, or not
  at all when closer (no snap). Tests $11 flags +$0 & param (cleared), $12 +$43 & b =
  b2, $15 half health, $16 formation flag compare; 9/10 use the floor side limits.
- Atan2 (`$10FC6`): angle byte of (dv, du), 0 = +v, $40 = +u: octant from the signs
  and the larger component (8 base angles at `$11026`), ratio min/max x 65536 + $40,
  rounded to an index of the table at `$11036` (used by opcode $28).
- Tests 8 (player within distance w), 9/10 (near the side limits; default bounds u
  -$600..$700, 10 in the direction of the motion), $0B true, $0C/$0D false. Opcodes $20
  goto, $21 gosub (3 levels, +$6C/+$6E), $22 return; $27 is 4 bytes (`27 xx mask value`).

Behaviours (+$1B, init table `$E51A`, frame update `$E54C`): 0 nothing; 1 animation
from +$1C itself; 6 animation (+$1C[sub]) whose `$F2` moves are added to v/u; $0A
animation where a negative frame selects a 32-direction table by heading (+$54 >> 3;
the table entries are signed word offsets, `adda.w`: turret type $24 uses entry -1, a
table just below +$1C),
and commands $8xxx set/clear flags or set the heading. `vp_paths.py` runs the behaviour,
then the path, each frame.

Animation scripts (+$22, stepper `$5AC0`): `dur | flag<<8` + frame word, or commands
`$F000` end, `$F1` jump, `$F2nn` move (v += hi x 16, u += lo x 16, wait nn), `$F3/$F4`
counted loop, `$F5` call `$EA0A`, `$F6` palette, `$F7` sound (frames 1-based). Discs and saucers only
spin (12 and 6 frames, one per frame; the disc script starts with one invisible frame); their motion is the path.

### Enemy shots (`$EA0A`, pool a6+$4CFE, update `$ECA6`)

`$EA0A(d0 = type << 8 | count, d1 = offset v.b u.b (x 16), d2 = distance, d3 =
spread: start angle.b, step.b)`, from opcode 6 and animation `$F5`. Definition =
(`$2000C`).l + type x 2 + relative word: sound.w, then (D) kind.b, flags.b, speed.b x 4
(by difficulty a6+$A), acceleration.b, acceleration frames.b, D+8/D+$A, animation
(relative word at D+$C: graphic.w then a `$5AC0` script), impact animation (D+$E).
- Kind 4 (`$EA50`, types 0-2): origin = object + offset + (D+8, D+$A); angle = start +
  atan2 towards the player (`$F774` picks the player).
- Kind $10 (`$EBF2`, type 7, turrets): origin = object + offset + (cos, sin)(heading &
  $F8) x (D+$A) / 16; angle = start + heading & $F8.
- Kinds 8 (`$EB80`, attached sub-object) and $C (`$EBAA`, fixed angle) are not used in
  stage 1.
- Each of the `count` shots (at least 1; angle += step): velocity = (cos, sin)(angle) x
  (speed << 8) / 65536, position = origin + (cos, sin) x distance / 16, +$33 =
  acceleration frames (speed += acceleration << 8 per frame while > 0).
- Per frame (`$ED36`): v += vel v, u += vel u + lateral camera motion: **no camera motion
  along v**, shots keep their screen course. Removed beyond the floor side limits
  (a6+$A7E per row) or the screen ((v-u)/2 + $300 >= $E00, u+v + $80 >= $1500). Player
  hit (`$BB46`/`$BD02`): half boxes from the table `$18200` (v.w u.w per graphic: player
  80/64, shot graphic $37 16/16): -96 < player.v - v < 96, (64+16) ^ $FFF0 = -96 <
  player.u - u < 80. Collision and limits are tested on alternate slots (`$5AAE` toggles
  per slot); the port tests both every frame.
- Stage 1 shooters: turrets $24 (type 7 every 180 frames), saucers $0A param 1 (type 0
  at frames 21 and 313). Speed at difficulty 1: 38 (2.4 px per frame).

### Lateral camera (checked against MAME frame by frame)

Order per frame: `$66AC` (camera: a6+$A16 = a6+$CE8 << 11, so a6+$A1C = $CE8 / 2;
a6+$A1A = 16 x scroll position; a6+$A0A/$A0C = per-frame deltas), then the player
(`$8AA4`: +$64 = u; `$95B2`: stick -> (dv, du) from `$95F2`/`$9602`: 15, or 21
on diagonals; `$979E`: world u = u + du + $A1C clamped to the floor side limits of
the row, at most $40 per frame; `$98D2`: v in [$80, $1180]), `$9AB0` (camera follow:
inside the box x16 = u+v in [$300, $1100], y8 = (v-u)/2 in [-$100, $900] the camera
accumulator follows u; when the player is ahead of it, the player stops and $CE8
moves 3 x du until it catches up; outside the box, the excess along u (x - 2 y)
pushes the player back and moves the camera), `$9968` ($CE8 += +$68).
Floor side limits: area descriptor + 6 = list `pos.w lo.w hi.w` ($FFxx: scroll speed
commands), copied ahead into the ring a6+$A7E (rows of 8 pos). Stage 1: -1792..1664
with a narrower part at pos 2416-2688. Floor image: x = pos + $A1C / 16, row on line 0
= Y0 - (pos - $A1C / 16) / 2. Reference: `tools-py/vp_camera.py` (573 frames
identical to a MAME log of the player moving, pushing and catching up).

### Player ship and shots (measured in MAME)

The frame field of objects (+$3, and the low byte of "tile code" words such as
`$0501`) is **1-based**: 0 = no sprite, n = frame n-1 of the graphic (`$6160`). The
"tile code $501" of the normal shot is graphic `$05`, frame 0, not a C-ROM tile.

- Ship: graphic `$01` (all frames 2x2 tiles, anchor (20,21)). Displayed frame from the
  roll +$46 (-1024..1024): band k = (roll+128) >> 8 in -4..4; k = 4: frames 0-2,
  3: 3, 2: 4, 1: 5, 0: frames 6-8, -1: 9, -2: 10, -3: 11, -4: frames 12-14. Bands
  0 and +-4 cycle the engine flames: frame = base + 2 - (+$48 >> 2), +$48 counting
  0..11 (4 frames per image). Frames 24-35 (large ship) and 36-39 are not used in
  flight.
- Roll: += 4 x the lateral speed u of the stick (15, 21 on diagonals; right/down
  positive, left/up negative), clamped to +-1024; without lateral input it returns to
  0 by 32 per frame.
- Normal shot: graphic `$05`, frames 0/1 alternating every frame in flight (dot,
  short streak), spawned at the ship anchor + (8, -4) px and moving +96 v units per
  frame (x +6, y -3 px). On impact: frames 2-7 (star, then rings), about 3 frames
  each. Frames 26-32 (growing beam), 33-39 (comet) and 40-45 (rings) belong to the
  other weapons / charge shot (`$0522`-`$052E` seen in the demo).

### Explosions

Small air enemies explode with graphic `$4E` (12 frames: fireball, ring, sparks),
about 2 frames each at 59 Hz (matched on MAME snapshots of a saucer kill). The
explosion is not an object of the $80 pool (the dead slot is just freed): the kill
(`$CDC6` -> `$E860`, also path opcode $35) starts the debris of the graphic.

- Debris table `$20008.l` (`$3E73A`), one relative word per gid (signed index, 0 none)
  to `kind.w`: 1 (`$E8BA`) one explosion: `sound.w, rel.w (-> its animation), dv.w,
  du.w`; 2 (`$E890`) a sequence: such entries, each followed by `delay.w` (0: the next
  one at once, $FFFF: the end).
- Explosion objects: a pool of 32 x $2A at a6+$54FE (free list a6+$1CF6, `$E938`),
  updated by `$E976`. State 4 (`$E99E`): v/u += a6+$A0A/$A0C (they move with the floor,
  even those of flying enemies), the `$5AC0` animation (timer +$20 = 1 at the spawn, so
  the first frame at the next update; `$F000` frees it); graphic = high byte of its
  first frame word, palette `$1FA6`. State 8 (`$E9E0`): the sequence, at a fixed v/u
  (not moved), +$1B frames to the next entry.
- Graphics used: `$4E` (saucers), `$37` (discs, the debris of small ground objects),
  `$21` (big explosions, frames 1-46), `$4D` (frames 7-13). Sequences: gid $01 (ship),
  $0E (cog ring), $1C (tower), $3C (hangar), ... share one of 5 explosions; $0F and $31
  about 45 explosions over 60 frames (bosses); $22/$25 ten in a row.
- Death path (path opcode $30, `$F6DC`: a long to +$4E): at the kill (`$CE74`) the
  object takes it as its path instead of being removed: score, +$57 |= $20 (no more
  hits, `$CDEA`), +$1 |= 2; the path makes the debris (op $35) and usually removes the
  object (op $31: counted then, `$CF62`). Examples: the dome turret ($24: debris, record
  of type $3F = its crater, removal); the hangar ($2C/$2D: debris, animation 1 = the
  ruin, held); the saucer ($0A: a formation flag counted, the last one spawns an item,
  type $01); the crab ($41) leaves $42; the boss parts (types $06, $0E, $5B...).

### Object graphics

`$040000.l` -> graphic table (`$0400BC`), one long per graphic id (signed byte:
negative ids index the longs before `$0400BC`). `$07A008.l` -> palette table, same
index: `count.w` + count x 16 Neo Geo colours, loaded into a free palette slot
(`$1FA6`). `$FFFFFFFF` = no palette of its own.

Graphic entry: `nframes.w` + nframes offsets (relative to each offset word) ->
frames. Top byte 4 of the long = compound object (`$60DE`): the long before the
entry points to `count.w` + count x (u.w, v.w, gid.w) sub-objects, and each frame is
count x 4 words `(?, ?, gid:frame, attr)`.

Frame kinds (first word):
- 0 / 4: `kind cols rows ntiles attr anchor_x anchor_y` + cols x rows tile codes,
  column-major (Neo Geo strips), anchor in 1/16 pixel (signed); attr bit 0 = flipped
  horizontally (columns in reverse order, tiles flipped), bit 1 = vertically. The
  directional graphics share their tiles this way: turret $1F frames 6-20 are frames
  4-1, 32-... flipped (the left half of the turn), also $0E, $1A, $1B, $35, $7D.
- 8: `8 count` + count x `(dx, dy up, gid:frame, attr)` (1/16 pixel): assembled from
  other frames, the frame 1-based (gid 0: the same graphic), attr bits 0/1 = flips
  (bomb W $58: four flipped quarters; cog ring $0E: the ring 32 px above its shadow)
- 0 / 4 attr high byte: palette of the graphic (its palette list holds several: game
  over background $6D)

`tools-py/vp_types.py STAGE OUT.png` renders frame 0 of every type used in a stage.

### Stage 1 content

Stage 1 (index 1): 249 records, 3 sections, pos 240..4288. Enemies often come in
trains: same u/v, pos +8 apart (e.g. 6 x type `$03` at pos 240..280, u=256 v=352).

| Type | Count | gid | What it is |
|------|-------|-----|------------|
| `$03` | 101 | `$0B` | red-eye disc (flying, 1x2 tiles from 705: sprite + shadow) |
| `$0A` | 51 | `$0C` | green-dome saucer (flying, 2x2 + shadow) |
| `$11` | 19 | `$0E` | rolling cog ring (kind 8 frame, big shadow) |
| `$04` | 18 | `$30` | beige ramp / pad, compound of 2 parts (gid -20) |
| `$24` | 14 | `$1F` | dome turret (ground) |
| `$13` | 12 | `$1C` | blue segmented tower (compound) |
| `$08` | 4 | `$30` | same graphic as `$04`, other behaviour |
| `$0F` | 3 | `$7D` x2 | twin grey cannons (opcode 2) |
| `$0B` | 2 | `$13` | teal walker |
| `$0C` | 2 | `$22`,-8,-8 | green tracked tank (opcode 2) |
| `$2C`/`$2D` | 1/2 | `$3C` | beige block structure (compound) |
| `$2E` | 2 | `$2A` | floor hatch / fan |
| `$36`/`$37` | 2/1 | `$50` | blue pipe piece |
| `$4E`/`$4F` | 1/2 | `$25` | big striped block (6x7 tiles), far u/v (~7400-8700) |
| `$52` | 1 | `$02` | small pink flyer (first record, pos 240) **to be confirmed** |
| `$06` | 1 | `$0F`,`$12`,`$51`x2 | **stage 1 boss**: last record (pos 4288), opcode 2 |
| `$FF` | 10 | - | custom scripts at `$02365E`-`$0236FC` (not type scripts) **to be confirmed** |

### Key constants for the Falcon port

All values per frame at the original ~59.19 Hz. For the Falcon at 50 Hz, multiply
by 59/50 ≈ 1.18 to maintain the same speed per second.

| Constant | Original (59 Hz) | Falcon (50 Hz) | Description |
|----------|-------------------|-----------------|-------------|
| Player speed (cardinal) | 15/axis | ~18/axis | Isometric movement |
| Player speed (diagonal) | 21 | ~25 | Along single axis |
| Player entry speed | 24 ($18) | ~28 | Fly-in animation |
| Fire cooldown | 14 frames | ~12 frames | Between rapid shots |
| Charge threshold | 75 frames | ~64 frames | For charge shot |
| Invuln after death | 100 frames | ~85 frames | Main respawn invulnerability |
| Invuln after entry | 64 frames | ~54 frames | After fly-in |
| Initial lives | 3 (DIP: 2–4) | 3 | — |
| Max lives | 99 | 99 | — |
| Score max | 9,999,999 | 9,999,999 | 7-digit BCD |
| Animation cycle | 12 frames | 12 frames | Ship tilt animation |
| Tilt acceleration | 4×/frame | 4×/frame | Visual ship roll |
| Tilt max velocity | ±1024 | ±1024 | Visual ship roll |
| Tilt deceleration | 32/frame | 32/frame | When no input |
| Enemy pool size | 19 objects | 19 objects | Shared bullets+enemies |
| Enemy flying speed | 80–96 | ~94–113 | Internal units/frame |
| Extra life (default) | 50k / 30k | 50k / 30k | First / then every |

### The ending (`$3EE2`; checked in MAME)

- After the bonus of stage 6: a6+$E = a6+$10 = 8, its music ($20056[8] = $33), and stage
  8 runs as a stage (`$4220`: palettes of the area 8 list, then lists $10 (palettes
  16-47 black) and $11 (250-254); area 8 has one layer of mode $10: fixed, `$6802` is an
  rts in the layer speed table `$67DC` (4 normal, 8 half, $C double)). Its waves: type
  $73 (the credits, params 0-32 from pos 1000 every 48-144, the white sparks 34-36) and
  $6B (the debris, pos 720-888).
- The player's slot (`$867C` with a6+$E = 8: state $38) plays the scene: $38 (`$9398`)
  graphic $D3 frame 1 at x16 $1800, y8 $600, animation `$B478`; $3C slides left (4 a
  frame above $E00, then 2) to $D80, waits for pos $2D0; $40 plays the animation (the
  explosion, 264 frames); then the ship (graphic $01, animation `$B416`) at v -$480, u
  $280; $44 from pos $1030: v += 4 up to $400, then $30 frames, then its trail (graphic
  $5E at v - $90, animation `$B1EC`); $48 v += speed (+4 a frame up to $80) until $2000;
  $4C 30 frames, then a6+$1F = 1 ends the scene (~8700 frames after its start).
- A button pressed ends it at once (`$43E2`, P1 or P2 new presses & $F0).
- Then the name entry (see "The ranking"), then the attract mode.

### The ranking (`$7300`, `$7784`, `$7A56`, `$7C96`; checked in MAME)

- 5 entries at $1000CC (12 bytes: score BCD.l, name 4 bytes, area.w); at power on the
  table `$10C56` (score BCD.l, area.w, name): 50000 MON, 40000 TUE, 30000 WED, 20000 THU,
  10000 FRI, all area 1. The area shown: its digit, "ALL" above the stage count.
- The name entry (a6+$CFA, a bit per player): after the ending (`$36DA`), and when the
  continue count of a player runs out (`$3CD2`, over the frozen game, the count going on
  under it). A score above an entry ($76C6) takes its row, the rows below go down. ENTER
  YOUR INITIALS (message 15: big font, $0F = half a space), RANK SCORE AREA NAME (message
  9, small, fix palette 2), the rows from fix row 12 every 3 rows (rank `$10284` big,
  score in the narrow digits $80-$89 ending at column 19, area at column 21, name at
  column 28), the player's row in fix palette 2.
- Characters `$7A08`: A-Z , . $1A-$1D & ! ? space, $1E (rub out), $1F (end).
  Up/left the previous one, down/right the next one (wrapping), A or B chooses (sound
  $D0): after 3 characters only $1E/$1F. The current one in fix palette 1, shown 24
  frames, hidden 12, over the bar (fix tile $491, palette 1) below. Every 61 frames two
  counts go down: 10 (set again by any action) and 60; the entry ends when one runs out,
  then 90 frames.
- TOP RANKING (attract, `$7C96`): message 8 (big, palette 1), message 9, a row every 31
  frames (a button: all), then the new entries blinking (7 frames) for $27 x 14 frames.
