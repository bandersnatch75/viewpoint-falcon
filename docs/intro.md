# Viewpoint title screens and launch level (decoded from the P-ROM)

Two parts decoded from 051-p1.p1 and checked in MAME (snapshots, RAM and VRAM logs):
the title screens, then the launch level ("stage 0"). "unsure" marks what the code
did not prove. The port is `src/intro.i`; its choices are in `docs/decisions.md`.


All addresses are in the corrected (byte-swapped) P-ROM image. Frames are original frames
(59.19 Hz); keep the counts as they are on the Falcon (one tick per 50 Hz VBL). Positions:
MAME screen 320x224 (visible fix rows 2..29 = screen y 0..223). "unsure" = not fully proven.
Checked in MAME with Lua scripts and VRAM/palette/RAM dumps (scratch files, not kept).

## Part 1 - 1. How the screens are reached

- BIOS user request `$10FDAE` (`$0932`): 0 = init, 1 = eye-catcher (not used here: `$0990`),
  2 = demo/attract, 3 = title (MVS: a coin was inserted). For 2 and 3 the game starts its
  cooperative task system (`$0A38`, task descriptor `$10F50` -> entry `$2826`).
- `$2826` (common entry): clears a6+4/5 (players), a6+$2E (blink flag), loads the
  **base palette set 0** (`$202A` with d1 = 0, table `$7A000.l` -> `$7A00C`: one copy of 176
  words `$7A0E8` -> `$400000`, i.e. **palettes 0..10**), then dispatches on `$10FDAE`
  (`$2898`): 2 -> `$28C0` (attract), 3 -> `$2AFE` (start screen).
- Fix clear `$7E98`: AES table `$7EB4`, MVS table `$7EC6`. Each column: rows 0-1 and 30-31 =
  tile `$0020`, rows 2-29 = tile `$0320` (blank); MVS also fills columns 0 and 39 with `$0020`.
  The Falcon port can simply clear the fix layer.
- Sound: `$128A2` (d0 = command, only if a6+$23 is set). Attract sets a6+$23 from the MVS
  demo-sound setting (`$488A`: `$D00046`, soft DIP `$10FD84+9`). Command `$21` before the
  attract intro (`$28D0`), `$22` at the start screen (`$2B08`). Which tunes: unsure.

## Part 1 - 2. Attract cycle (mode 2, `$28C0`), measured in MAME (no coin)

| Step | ROM | Duration | Screen |
|------|-----|----------|--------|
| BIOS NEO-GEO logo | BIOS | ~470 f | not the game (mode 0, before 709/750) |
| Sammy intro | `$28C0`-`$2914`, VBL path `$6C4` -> `$76C`, timer IRQ `$81C` -> `$1D1E`, sequence `$11FE` | 576 f (`$240`, counter a6+$412) | Sammy logo with raster ribbons; **only when `$100092` = 0** (first demo of the 3), skipped otherwise (`$28C6`) |
| **Attract title** | `$2926`-`$2964` | 300 f (`$12C`, `$2946`) + ~5 setup | section 3 |
| Demo play | `$2970`-`$2A80` | recorded input `$16020`: 1604 / 904 / 857 frames | stage from table `$281E` (3 entries `stage, x`: 01 01, 02 00, 03 02), index `$100092`; the title fix texts stay on top (logo, (c)SAMMY, INSERT COIN/GAME OVER blink); ported: src/attract.i, docs/decisions.md 2026-12-17 |
| End | `$2A80`: `$100092` = (`$100092`+1) mod 3; `$4828` sprite palette fade; 60 f (`$2AC2`); blink off (`$2AD4`); `$7E98`; `$72B2` ranking (TOP RANKING, msg 8/9: unsure it is all of `$72B2`) | ~620 f | |
| Back to BIOS | `$2AEE` -> `$28AC`: `SYSTEM_RETURN` (`$C00444`) | | BIOS NEO-GEO logo, then mode 2 again (next demo, no Sammy intro) |

MAME (run r1): mode 2 at 750, intro 756-1332, title 1333-1638, demo 1639-3243, blink off
3327, second title 3953. Sequence seen: intro, title, demo stage 1, ranking, NEO-GEO, title,
demo stage 2, ranking, NEO-GEO, title, demo stage 3, ...
Leaving: `$47EE` returns -1 when a player started (`$101468`/`$101469`, set by PLAYER_START
`$40B8`), the attract code then jumps to the game start `$2AF2` -> `$2B64`. `$47EE` returns +1
(skip) only if ROM byte `$3FFFE` bit 7 is set; it is `$7F`, so no skip in this ROM.

## Part 1 - 2b. The Sammy intro (`$11FE`), decoded (2026-11-28)

Work area a6 = `$10A000`; the VBL routine (`$1C7E`, during the intro: `$101480` set) sends the
palettes `$FC`-`$FE` (a6+`$42C`, 48 words) and the shrink, y, x of sprites 1-14 (a6+`$48C`,
`$4A8`, `$4C4`), sets the timer to one line (`$180`) and calls `$11FE`; the timer interrupt
(`$81C` -> `$1D1E`) takes the next 8-byte entry of the table a6+0 (x value, VRAM address `$8401`
= x of sprite 1, timer) on each line.
- Sprites 1-10: the logo, 160 x 128 (sprites 2-10 sticky), tile map `$197E` (8 tiles each,
  palettes `$FC`-`$FE`, flips), y 48 (visible line), x `$A800` then `$2800` (80). Sprites 11-14:
  the 4 dots (one tile each, palette `$FD`), shrunk (SCB2 `$022F` growing to `$0FFF`).
- `$11FE`: a6+`$412` counts the frames (end at `$240`); a6+`$406`: frames to wait, state.
  State 0 (`$1242`): set up (`$1874`: SCB2-4 from `$18BA`, `$18D6`, `$18F2`; `$190E`: the tile
  map), then state 1. State 1 (`$1270`, every frame): `$174E` (frames 0-127: the 48 colours from
  black to their targets `$17C4`, 3 levels of `$14DA` each); the table: 64 pairs of lines, x =
  x0 + a6+`$400` px (even line) or - (odd), each plus sine(`$1B7C`)[phase] x a6+`$403` / 256
  (`$1ACE`, the fraction in a6+`$401`), phase + 4 per line and + `$80` on odd lines, + 9 per
  frame; every other frame a6+`$403` - 1 and a6+`$400` + 1 (from `$60`: the halves meet at 256,
  x = `$2800`); the dots (`$159A`: shrink from their frame count `$171C`, spiral `$1B00`, places
  after `$1A7` frames). When a6+`$403` = 0: line interrupts off (`$3C0006` = 8), state 2
  (`$136C`, every 2 frames): the "Sammy" letters' colours (`$137C`: a6+`$46E`, steps `$1410`
  to the targets `$1856`) and the dots' (`$1428`: a6+`$44E`, `$14B6` / `$14C8`).
- Measured on MAME's pictures: the entry i is used from visible line 46 + i (2 lines above the
  logo); the last two rows of the logo keep entry 127. The Falcon version (`src/sammy.i`) runs
  this logic on the same work area; its RAM matched MAME's for all 576 frames, its pictures
  MAME's (frozen frames, `-DSMFREEZE=n`) but for the shrink pattern of the dots, guessed.

## Part 1 - 3. Attract title screen (`$2926`)

Order: `$7E98` (fix clear), `$46DA` (sprites + ship object), one frame, message 3 (logo),
message $11, `st a6+$2E` (blink message on), then 300 frames of {`trap #2` (frame wait),
`$4740` ship animation, `$5492` sprite output, `$47EE` start test}.

Background: black (backdrop = palette 255 colour 15 = 0; no sprite other than the ship).

### Fix layer
| What | Source | Fix pos (visible row, col) | Palette |
|------|--------|---------------------------|---------|
| VIEWPOINT logo | msg 3 (`$10040`: `0A 0C 03` row 12 col 3, `0C 60`, `0E` big, char 9) | rows 9-12, cols 3-37 (x 24-303, y 72-103) | 6 |
| `@SAMMY 1992` (@ = (c) glyph) | msg $11 (`$10048`) | row 21, col 14 (x 112, y 168) | 0 |
| INSERT COIN / GAME OVER | blink entry 3 (`$10390`) | row 15, col 14 (y 120) | 2 |
| CREDIT nn | MVS BIOS, not the game (no write found in the P-ROM) | row 26, cols 27-35 (x 216-287, y 208); tiles `$5A8`-`$5AF` + digits, palette 0 | 0 |

Big glyph (text mode `$0E`, `$12576`): table `$105A8` + 2*char -> relative word -> `cols.b
rows.b` + cols*rows tile words, **row-major**; tile = word + (palette << 12) (`andi #$F000`
of d6). The $0A position is the **bottom-left** cell (start row = row - (rows-1)). Char 9 =
`$10B0E`: 35 x 4, fix tiles `$523`-`$5A1` (game S-ROM; `$320` = blank), written to fix rows
11-14 (VRAM rows, = visible 9-12), checked in the VRAM dump.

Normal text (`$124B6`): message table `$FF6E` (non-Japan, `$10FD83` != 0) / `$FF26` (Japan);
byte >= $10 -> tile `$300 + byte` with palette from d6 (default `$0300` = palette 0); `$0A r c`
(visible row r, column c: VRAM `$7002 + r + 32c`), `$0C pp` (tile high byte: palette<<4 |
tile bank 3), `$0D` next row, `$0E` big font.

### Blinking messages (`$125F2` register, `$126AC` per-frame update, `$12660` remove)
- Started by `$49D8` when a6+$2E is set: entry 2 if AES (`$10FD82` = 0) or if the MVS has a
  credit (`$3E40` -> BIOS `CREDIT_CHECK $C00450`), else entry 3.
- Table `$10322` + 2n -> relative word -> `type.w, mask.w`, then relative words (each relative
  to its own address). Clock: byte a6+$5BB4, reset to 0 when the first message is registered,
  decremented every frame; changed bits a6+$5BB6, newly set a6+$5BB7. mask $2000 -> bit 5:
  **one change every 32 frames**.
  - type 2 (`$126F4`): bit newly set -> 2nd text, cleared -> 1st text.
  - type 4 (`$12726`): next text of the list at each change; `$FFFF, n` = go to index n.
- Entry 3 `$10390` (type 4): INSERT COIN (`$1046C`, row 15 col 14 pal 2) 32 f, blank
  (`$1045A`, 11 spaces) 32 f, ` GAME OVER ` (`$1047E`) 32 f, blank 32 f, loop (128 f). First
  text shown on the frame after registration: INSERT COIN.
- Entry 2 `$10388` (type 2): `    PUSH    ` / `START BUTTON` (`$10418`: row 15 col 14 pal 2,
  then two rows down = row 17) 32 f, blank (`$10438`) 32 f; first shown: PUSH START.
- Other entries: 1 (`$10346`, lowercase `game  over`/`insert coin` row 12, in-game), 4 (INSERT
  COIN blink), 5 (READY).

### Sprite: the spinning ship (`$46DA`, object a6+$7C)
`$46DA`: `$2082` (palette fades off), `$1F7A` (palette allocator reset: next slot $30, loads the
permanent graphic palettes of list `($7A008).l[0]` = gids 1,5,6,7,8,10,$41,$43,$37,$64 into slots
48..), `$547C`, `$62EC`, frame wait, `$5A7E`, `$6340` (sprite system resets), then the object
from the table `$4754`:

| Field | Value |
|-------|-------|
| +2.w gid:frame | `$2001` -> **gid $20** (frame field 1, replaced by the animation) |
| +4.b palette | `$1FA6($20)` -> slot 64 in MAME (palette `$7C0B2`: 1 palette, `0000 0333 0555 0777 0999 0BBB 0DDD 7FFF 0600 0800 0B22 0E55 0027 3038 006B 00AD`) |
| +5.b attr | 0 |
| +6 x16 | `$0A00` -> screen x = 160 |
| +8 y8 | `$0340` -> screen y = 180 - y8/16 = **128** |
| +$20.w | `$0101` (step on the first `$4740` call, speed 1) |
| +$22.l | animation `$475A` |
| display | `$5C96` (display list sorted on +8), output `$5492` -> `$55DE` |

Position check: gid $20 frame 18 rendered with `make_vp.frame_tiles` at anchor (160, 128)
matches the MAME snapshot of frame 1400 (best of a 3 x 6 px search; the rest of the
differences are the GAME OVER text on top). From `$55DE`: SCB3 Y = (y8 + anchor_y - $C40)/16,
so top line = 180 - (y8 + ay)/16; left = (x16 - ax)/16.

Animation `$475A` (stepper `$5AC0`, called by `$4740`; a new frame goes to +3): 36 entries
`0004 nnnn`, nn = 3..$26, then `$F100 $FF6E` (jump back to `$475A`). Expanded: frame field
3,3,3,3,4,4,4,4,...,38,38,38,38, loop: **graphic frames 2..37 (field - 1), 4 frames each,
144-frame turn, endless**. Frames 2 and 20 are kind 8 (made of other frames), the others
kind 4 (frames 21-37 have attr bit 0 = h flip: mirrored around the anchor, checked on MAME
snapshots for frames 2-37). Frames 0-1 of gid $20 are not used.

In MAME the field is 3 on the first displayed frame (start screen 321, attract 1333).

### Palettes to load (attract title and start screen)
Base set `$7A0E8` (palettes 0..10, from `$202A(0)`); the screens use:
- 0 (white text): `0000 0000 0000 0333 0444 0555 0666 0777 0888 0999 0AAA 0BBB 0CCC 0DDD 0000 0FFF`
- 2 (yellow text): `0000 0000 0000 0330 0440 0550 0660 0770 0880 0990 0AA0 0BB0 0CC0 0DD0 0000 0FF0`
- 6 (logo, `$7A1A8`): `0000 0FFF 0DDE 0CCD 0BBC 0AAB 099A 0889 0778 0667 0556 0000 0000 0000 0000 0000`
- ship: palette of gid $20 (`$7C0B2`, above), any free slot.
(The others: 1 red, 3 blue, 4, 5, 7-10 = HUD/game colours, not shown here.)

## Part 1 - 4. Start screen (mode 3, `$2AFE`), after a coin (MVS)

Order: `$1275C` (sound reset), a6+$23 = $FF, sound `$22`, `$46DA` (same ship object as above),
`$7E98` (fix clear), message 3 (logo), a6+$2E = $FF (blink: entry 2 PUSH START), then every
frame (`$2B28`-`$2B58`): printf `$1D90("TIME %2x", $10FDDA)` at `$140010` (format `$28B6`;
visible row $14 = 20, col $10 = 16, palette 0), `$4740` (ship animation), `$5492` (sprites),
`trap #2`, `$47EE`; loop while no player has started.

Screen content: logo (rows 9-12 pal 6), ship (gid $20 at 160,128, same animation from its
start), `PUSH` (row 15 col 18) / `START BUTTON` (row 17 col 14) yellow, blinking 32/32 f,
`TIME nn` (row 20 cols 16-22 = x 128, y 160, white), `CREDIT nn` (BIOS, row 26 col 27).
No (c)SAMMY on this screen.

Countdown: `$10FDDA` is the MVS BIOS compulsion timer (BCD), set to $30 by the BIOS when the
coin is accepted and decremented by the BIOS; the game only prints it. MAME (coin at 300):
mode 3 at 304, screen drawn at 321, 30 until 383, then **every 60 frames** (29 at 384, ...,
01 at 2064), 00 at 2124. TIME 00 is never shown.

At 0: **the game starts by itself**. The BIOS calls PLAYER_START (`$40B8`, header vector
`$128`) for player 1; it sets `$101468` (and `$10FDB6`), one credit is taken (MAME: credits
1 -> 0 at frame 2124, a6+4 = 1), `$47EE` returns -1, `$2B5A` clears the blink flag and
`$2B64` starts a 1-player game: `$6DD0` how-to-play screen (msg $13 "VIEW POINT", $14 LEVER
:MOVE, $15 SHOT A, $16 SHOT B, $17; seen in MAME from 2142), then stage 1. Pressing START
before 0 does the same at once (with 1P or 2P per `$10FDB4`).

AES (unsure, not run): no BIOS countdown or credits; message entry 2 always.

## Part 1 - 5. Summary for the Falcon port

1. Attract: [Sammy intro 576 f, every 3rd cycle] -> title 300 f -> demo (stage 1/2/3 in
   turn) with the title texts kept on top -> fade, 60 f, ranking -> (BIOS logo) -> loop.
2. Title = fix logo (35 x 4 fix tiles `$523`-`$5A1`, palette 6) at (24, 72) + ship gid $20
   anchor (160, 128), frames 2..37 x 4 ticks looped + texts (section 3) on black.
3. Start screen = same logo and ship, PUSH/START BUTTON blink 32/32 (yellow), TIME nn
   (30 -> 01, 60 ticks per step, first step longer), CREDIT nn; at 0 start 1P automatically.


Source: P-ROM 051-p1.p1 (byte-swapped image, addresses as in `docs/analysis.md`) and MAME
(`viewpoin`, coin at frame 300, START at 420, 1 player). The MAME frame numbers are those of
the Lua frame notifier; a MAME snapshot shows the state of the **previous** frame (checked: the
floor of snapshot 1590 matches the scroll of frame 1589, 1610 matches 1609).
Reference logs and renders: scratch files, not kept.

Notation: v/u = player world coordinates (+$16/+$18, 1/16 px), x16 = u + v (+$06), y8 = (v - u)/2
(+$08). Screen anchor of a sprite (Neo Geo 320 x 224): **x = x16 / 16, y = 181 - y8 / 16**
(checked on snapshot 1430: ship anchor (137, 105), sled (128, 116-117)). "Field" = the 1-based
frame field (+$03): frame = field - 1. pos = integer part of the scroll a6+$A12 (16.16),
speed = a6+$CF0 (16.16 px per frame).

## Part 2 - 1. Flow (who starts what)

| Step | ROM | MAME frame | What |
|---|---|---|---|
| game start | `$2C00` | 420+ | a6+$E = start stage = byte $100090 (0 normally), a6+$12 = section = byte $100091 (0); lives etc. |
| per-player record | `$2CB6`-`$2D1A` | | a6+$E/$12 from the record (a5 = a6+$3A), first start: `bset #7,(a5)` then `$12D5C` (probably the how-to-play screen, **unsure**), `$8868` one life less |
| stage 0 test | `$2D2C` | | `tst.w $E(a6)`: 0 -> `$8792` (clear the object pools), **`bsr $31C2` (launch)**, then a6+$E = 1, a6+$12 = 0 |
| launch | `$31C2` | ~1362-1819 | see below |
| stage 1 | `$2D48` | 1819+ | `$8792`, `$867C` (players: state 4), `$25` bit 7 set -> music not restarted (`$4848` skipped), `$7E40`, `$3262` READY, 24 frames, a6+$10 = a6+$E = 1, `$4220` (area init), stage loop `$2DA4` |

Launch routine `$31C2`:
1. `$440C` (HUD score words, fix text 24), wait 32 frames (`$4882` d0 = $1F: d0 + 1 VBLs). Screen
   black except the HUD (MAME: 1362-1397).
2. a6+$1F = 0; `st $10146B` during the init; if $10FD91 != 0: `$33DC` (a6+4 = players from
   $101468/$101469).
3. **Area a6+$10 = 0 (1 player) or 7 (a6+4 = 3, two players)**, a6+5 = a6+4.
4. `$4220` area init (palettes lists $10, $11 and area+1 `$202A`, sprites cleared `$547C`/`$5A7E`,
   scroll/floor `$63AC`, objects `$CB4A`, players `$867C`), `$429A` (one game frame).
5. a6+$24 = 0, `$4848` music: table ($20056).l = `$2005A`, byte [a6+$E = 0] = **$23**
   (stage 1 entry is also $23: the same music goes on). MAME: sound latch $23 at 1398.
   `bset #7,$25(a6)`.
6. Loop: `trap #2` (VBL), `$429A`, until a6+$1F != 0 (set by player state $34, frame 1761).
7. Wait 56 frames (`$4882` $37: 1762-1817, nothing updated, screen black + HUD), `$2082` (palette
   effects cleared), `$62EC` (floor column buffers cleared, LSPC mode), `$547C`, VBL, `$5A7E`
   (sprite SCB cleared), 1 VBL, return (frame ~1819).

Game frame `$429A`: pause test (a6+$28), a6+3 = 1 or 2 players, **`$6752` (scroll += speed, floor
layers, side limits, decor), `$88E0` (players: `$8AA4` state machine, `$9968` lateral camera,
`$8A5E` options/shield), `$CCDC` (objects), `$5EB4` (display list), `$5492`**. So in a frame the
scroll moves first, with the speed of the previous frame, then the player states change it.

Content of stage 0 / area 0:
- Stage table ($20004).l = $23318, entry 0 -> block **$23398 = `0002 0002 FFFF`**: count 2, one
  section at $2339C whose first record is pos $FFFF: **no spawn record**.
- Area descriptor decor list ($b7e) = 0: **no decor object**. No enemy, no shot, no collision.
- The player cannot move, fire or bomb: states $24-$34 never call `$95B2` (movement), `$9CB0`
  (fire), `$9DB4` (bomb) or `$9AB0` (camera follow); only the input edge update of `$8AA4` and
  `$8A5E` (options/shield, none at start) run. Lateral camera a6+$CE8 stays 0 (MAME: $A1C = 0).

## Part 2 - 2. Player initialisation (state $24 -> $28)

`$86B0` (from `$867C`, per active player): state +$3C = 4, then **if a6+$E = 0: state = $24**
(`$86C2`); clears +$6C, the option/shot/shield sub-objects, +$6B, +$00, +$4C.

State $24 = `$90B0` (runs once, in the first game frame, MAME 1397), then **falls through** into
the state $28 code (`$918A` is the last instruction of `$90B0`, `$918E` the state $28 handler):

| Object | Data | Field / frame | v | u | anim (+$22) | +$20 (counter, step) |
|---|---|---|---|---|---|---|
| ship = player +$00 | `$8576`: `0125 0000 0900 FF90` | gid $01 field $25 = **frame 36** | $900 = 2304 | -$70 = -112 | `$B416` (not stepped yet) | $0102 (1, 2) |
| sled = player +$F2 | `$857E`: `0119 0000 0800 0000` | gid $01 field $19 = **frame 24** | $800 = 2048 | 0 | `$B426` | $0101 (1, 1) |

- Two players (a6+5 = 3): u -= $200 for P1, u += $200 for P2 (ship and sled, `$90C6`, `$9136`);
  P2 ship +$04 byte = $3F (other palette, `$9106`, **unsure**).
- +6/+8 from v/u, `$606E` links each into the display list (both visible; palette slot
  attribute $30xx seen in MAME = slot 48, allocated by `$606E`/`$1FA6`). Ship frames 36-39 use
  palette 0 of gid 1, sled frames 24-35 palette 1 (frame attr $0100), palettes at `$7AF90`.
- +$2E (ship) = 0, state = $28 (`$9180`), **timer +$4C = $64 = 100**, **speed a6+$CF0 = 0**
  (`$918A`; `$63C4` had set $8000 and one frame of it was already added: pos = $0.8000).
  Note: `docs/analysis.md` calls `$918A` "boss": it is this launch init.

Screen positions: ship anchor (137, 105), sled anchor (128, 117); the sled is drawn over the ship
(the ship sits in the sled cradle; snapshot 1490; order of the display list, mechanism **unsure**).

## Part 2 - 3. Player state machine of the launch (`$8AA4`, table `$8AF6`)

### State $28 (`$918E`): waiting, sled engines ignite
Per frame: if +$4C > $44: +$4C -= 1, nothing else. If +$4C = $44: sound **$D4** (`$128A2`). If
+$4C != 0: +$4C -= 1 and step the sled animation (`$5AC0` on +$F2, frame field <- d0 when changed).
When +$4C = 0: state $2C, sound **$C1**, **+$4C = $10 (P1) or $20 (P2)** (`$91D2`).
MAME: 1397 t=99, 1429 sound $D4 (latch 1430) and first sled step, 1497 state $2C, $C1 (latch 1498).

### State $2C (`$91EA`): the floor accelerates, the sled falls behind, the ship drifts back
Per frame, in this order:
1. Step the sled animation. If it returned carry (the step that read a `$F000` end), skip 2-3.
2. If pos < $246: go to 4. If **pos = $246 exactly**: sled +$22 = `$B466` (the current entry
   finishes its time first). If pos >= $246: step the **ship** animation (`$B416`).
   (Port: use "first frame with pos >= $246"; with the original speed curve pos = $246.8000 at
   MAME 1594, so the exact test hits.)
3. -
4. If pos <= $291: go to 7.
5. Sled: if v >= 0: v -= $D0 (208); if it became negative: `$6024` (unlinked, not moved any more,
   v stays -32); else +6/+8 from v/u.
6. Ship: if v > $700: v -= 8, +6/+8 updated. Else (v <= $700): if +$4C != 0: +$4C -= 1. Else:
   **detach**: sub-object +$F2 becomes the trail: field word `$5E01` (gid $5E frame 0), +$04 = 0,
   v = ship v - $90, u = ship u, +6/+8, `$606E`, +$22 = `$B1EC`, +$20 = $0102, state $30, sound
   **$D9**, then `bra $92EE` (state $30 code runs in the same frame; there a0 = the sub-object, so
   its `lea $F2(a0)` steps/moves player+$1E4 instead of the trail on that first frame: harmless
   original bug, the trail is placed correctly from the next frame).
7. **Scroll speed: if speed high word < $10: speed += $2000** (`$92D8`).

MAME: speed $2000 at 1498, +$2000 per frame, **$100000 (16 px/frame) from 1625** and constant
afterwards. pos >= $246 at 1594, pos > $291 first at 1601 (sled v 1840, ship 2296), sled removed
at 1610 (v 176 -> -32), ship v reaches $700 = 1792 at 1664, timer 16 counts 1665-1680, state $30 at
1681 (sound $D9, latch 1682).

### State $30 (`$92EE`): boost
Per frame: ship +$2E += 4; d0 = v + +$2E. If d0 >= $1700 (5888): `$6024` ship and trail, the
trail's +$3C cleared, state $34, **+$4C = $24 (36)**, `bra $936C` (state $34 runs this frame).
Else v = d0, +6/+8; step the trail animation; trail v = ship v - $90, u = ship u, +6/+8.
The ship frame is no longer animated (stays on the last field of `$B416`, $26 in MAME = frame 37).
MAME: 1681 v 1796 (+$2E 4) ... 1724 v 5752 (+$2E 176), 1725 v + 180 = 5932 -> state $34. The ship
leaves through the top right (x16 5640 -> x 352, y 181 - 2932/16 = -2).

### State $34 (`$936C`): fade, end
Per frame: if +$4C != 0: +$4C -= 1; if it became 0: **state 4, a6+$1F = 1** (`$938A`); else if
+$4C = $12: **palette effect 4** (`$20B6`, d1 = 4).
MAME: 1725 t=35, fade call 1742, state 4 and a6+$1F = 1 at **1761**. Two players: each player runs
its own sequence (P2 16 frames later); the first state $34 to end sets a6+$1F and the launch loop
stops (P2 not checked in MAME, **unsure**).

### Summary timeline (MAME frames, P1)

| Frame | State, +$4C | Ship v (field) | Sled / trail | pos ($A12) | speed | Event |
|---|---|---|---|---|---|---|
| 1362 | - | - | - | - | - | `$31C2` entered (black + HUD, **approx.**) |
| 1397 | $24 -> $28, 99 | 2304 ($25) | sled 2048 ($19) | $0.8000 | 0 | area 0 shown (palettes at 1398), music $23 |
| 1429 | $28, 67 | 2304 | sled anim starts | | 0 | sound $D4 |
| 1497 | $2C, 16 | 2304 | | $0.8000 | 0 | sound $C1 |
| 1498 | $2C | | | $0.8000 | $2000 | acceleration starts |
| ~1583 | | | | $1C9 | | sky first visible (pos 450) |
| 1594 | $2C | 2304 ($26) | sled -> `$B466` | $246.8000 | $C2000 | ship engine anim starts |
| 1601 | $2C | 2296 | sled 1840 | $29E | $D0000 | sled and ship start moving |
| 1610 | $2C | 2224 | sled removed | $317 | | |
| ~1613 | | | | $342 | | last base pixel on screen (pos 827) |
| 1625 | $2C | 2104 | | $3F8 | $100000 | max speed |
| 1664 | $2C, 16 | 1792 | | $668 | | ship stops drifting |
| 1681 | $30, 0 | 1796 | trail 1648 ($5E01) | $778 | | sound $D9 |
| 1725 | $34, 35 | removed | removed | $A38 | | |
| 1742 | $34, 18 | | | $B48 | | fade starts |
| 1753 | | | | | | palette 18 black |
| 1761 | 4 | | | $C68 | | a6+$1F = 1, scroll frozen |
| 1819 | 4 | | | | | a6+$E = 1, READY |
| 1843 | | | | | | a6+$10 = 1, `$4220` |
| 1846 | 8 | -64 | | $A0.80A0 | $8000 | stage 1 fly-in (`$8B46`) |

Exact closed form (to replay at 50 Hz ticks with the same values): with n = frames since the
$28 -> $2C frame (1497 = n 0): speed(n) = min(n, 128) x $2000 after the frame's update; pos(n) =
0.5 + sum of speed(k) for k < n (pos is incremented before the update). pos(97) = $246.8,
pos(104) = $29E, pos(128) = $3F8.8.

## Part 2 - 4. Animations (`$5AC0`)

Stepper: +$20 = counter byte, +$21 = step byte. Each call: counter -= step; if the result is > 0
(unsigned) nothing changes; else read the next entry: `attr<<8 | dur`, `frame word`; counter = dur,
+$05 = attr byte, the frame word is returned (caller writes it to +$03). So an entry lasts
dur / step calls. `$F000`: end (sets +$00 bit 0, carry, pointer stays; counter then wraps and
re-reads $F000 every 256 calls), `$F100 off`: jump (off relative to the operand), `$F300 n` /
`$F400 off`: counted loop. The first call after setting +$20 = $01xx reads at once.

| Anim | Object, step | Raw | Fields (frames = field - 1), duration in frames |
|---|---|---|---|
| `$B416` | ship, step 2 | `0004 0026, 0004 0027, 0004 0028, F100 FFF2` | **37, 38, 39** (frames 37-39: engine glow growing), 2 frames each, loop |
| `$B426` | sled, step 1 | `F300 0002, 0006 0019, 0006 0019, 0002 001A .. 0002 0021, F400 FFD6, 0002 001A, 0002 0022, 0002 0023, F100 FFF2` | 2 x [frame 24 x 12, frames 25..32 x 2 each] (56 frames: glow, then jets growing), then loop forever [25, 33, 34] x 2 each (big round glows, period 6) |
| `$B466` | sled, step 1 | `0002 0023, 0002 0022, 0002 001A, 0001 0019, F000` | frames 34, 33, 25 x 2 each, 24 x 1, end (engines off) |
| `$B1EC` | trail, step 2 | `0002 0001` .. `0002 0011`, `F100 FFF6` | frames 0..16 one frame each, then loop [15, 16] (fields $10/$11) |

MAME (field per frame): sled 1429-1440 $19, 1441-1456 $1A..$21, 1457-1468 $19, 1469-1484
$1A..$21, 1485+ $1A $22 $23; 1594-95 $1A, 1596-97 $23, 1598-99 $22, 1600-01 $1A, 1602 $19, end
(+$00 = $81 at 1603). Ship 1594-95 $26, 96-97 $27, 98-99 $28, then the same cycle (one step lost
on the frame where the sled read `$F000`).

## Part 2 - 5. Sprites

Graphic table ($40000).l, palettes ($7A008).l (`docs/analysis.md`, "Object graphics"); all kind 4
frames (cols x rows tiles of 16 px, anchor in px = anchor / 16):

| gid / frames | Size | Anchor (px) | What |
|---|---|---|---|
| $01 / 24, 25, 26, 33, 34 | 4 x 3 | (39, 39) | launch sled (two grey thruster pods on a cradle): 24 engines off, 25-26 glow, 33-34 big round glows |
| $01 / 27-32 | 5 x 3 | (55, 39) | sled with cyan jets of growing length |
| $01 / 35 | 2 x 2 | (23, 15) | not used here |
| $01 / 36-39 | 2 x 2 | (19, 23) | ship seen from behind-left (red/white, blue canopy): 36 no flame, 37-39 blue engine glow growing |
| $5E / 0-16 (17 frames) | 2x2 .. 7x5 | 0-1 (21,30), 2 (18,31), 3 (25,29), 4 (25,41), 5 (37,39), 6-7 (45,49), 8-11 (61,49), 12-14 (45,49), 15 (45,33), 16 (45,25) | boost trail: white puff, blue shock rings growing, two white streaks (same graphic as the fly-in "shadow") |

gid $01 palettes (`$7AF90`, 2 lists of 16): 0 = ship, 1 = sled. gid $5E: 1 palette (`$7BEDC`).

## Part 2 - 6. Area 0 floor (descriptor `$8012E`, area table ($80000).l = `$80004`)

Descriptor (`$63DC`): `00` LSPC mode (0 -> $1077F8 |= 8: auto-animation off), `01` config (bits
0-1 = 1: two layers, a6+$A26 = 4 -> sprite bases ($62DC+4) **layer 0 = sprites 1-21, layer 1 =
sprites $16-$2A** (21 columns x 32 tiles each), layer 1 drawn over layer 0), $b7e = **0** (no decor),
$a74 = `$803F0` (side limits, shared with area 1: 0: -1792..1664, 2416..2700 narrower; no $FFxx
speed command, so the speed only comes from the player states), $b88 = `$80176` (checkpoints
`$0860, $7FFF, $FFFF`: only used after a death, irrelevant here).

| Layer | Mode | Segment list | Content |
|---|---|---|---|
| 0 (back) | **8 = half speed** (`$67F2`, also in `$652C`) | `$80668`: count 0 (for ever), 32 x 64, block `$AD6AC` (128 strips, 127 tiles) | sky: blue with diagonal white clouds, 1024 x 512 px, repeated horizontally, **palette 18** |
| 1 (front) | 4 = normal | `$80654`: count 1, 32 x 64, block `$ACC2A` (160 strips, 96 tiles); then `$8065E`: count 0, block 0 (empty for ever) | grey base with the launch rail, 1024 x 512 px, once; **palettes 16, 17**; columns 0-575 opaque, then a ragged right edge (opaque fraction per 64 px band from x 576: 0.95, 0.77, 0.59, 0.49, 0.35, 0.29, 0.23) through which the sky shows |

Palettes: list area + 1 = 1 (`$7A0B4`): 48 colours from `$7AAE8` to palette RAM $400200 =
palettes 16-18. Also loaded by `$4220`: list $10 (`$7A0CC`: `$FF00` fill command, 512 colours from
$400200, **unsure**: clears palettes 16-47) and list $11 (80 colours from `$7ABA8` to palettes 250-254).

Area 7 (two players, descriptor `$80148`): same descriptor except layer 1 = `$80672` -> block
`$AE0AE` (167 strips, 93 tiles: the same base with **two parallel rails**), palette list 8
(`$7AB48`, palettes 16-18).

Position (verified pixel by pixel on snapshots 1430, 1590, 1610 with renders of the layers, > 94 %
of the pixels; the rest is sprites and HUD): with lat = 0 (a6+$CE8/32),
- layer 1: screen x 0 shows image x = pos, screen line 0 shows image row (92 - pos / 2) mod 512
  (a6+$A20 = pos, a6+$A1E = pos >> 1, `$66AC`);
- layer 0: image x = (pos >> 1) mod 1024, row (92 - (pos >> 1 >> 1)) mod 512.
Area 0 starts at **pos 0** (`$6460`: a6+$14 = 0 because a6+$E = 0 and no checkpoint; stage 1
starts at $A0). pos 0: the rail runs from the lower left to the upper right through the ship;
the floor scrolls towards the lower left (x and row both follow pos). The sky first shows at
pos ~450 (upper right corner), the last base pixel leaves at pos ~827 (MAME ~1583 / ~1613); after
that only the clouds scroll (at 8 px/frame horizontally, 4 px/frame vertically at full speed).

## Part 2 - 7. Fade out and the transition to stage 1

- Palette effect 4 (`$20B6` d1 = 4: table ($7A004).l = `$7C808`, entry 4 = `$7C956`, bytecode
  kind 4 run by `$2150`/`$21F8`, slot at $101482 = $0504): measured on palette RAM, 4 frames
  after the call (1742) palette 18 goes down one step per frame for 8 frames (1746-1753): each
  4-bit channel x (8 - k) / 8, truncated, the low/dark bits cleared ($7FFF -> $0DDD, $0BBB, $0999,
  $0777, $0555, $0333, $0111, $0000; $179D -> $067B, $0569, $0458, $0346, $0234, $0123, $0011,
  $0000). Palettes 16/17 (base, off screen), 48 (sprites, none left) and the HUD are unchanged
  (effect range beyond palette 18 **not decoded**).
- 1753-1846: black screen with the HUD (and the BIOS INSERT COIN blink). The scroll is frozen
  from 1761 (no `$429A` in the waits).
- 1819: a6+$E = 1, a6+$12 = 0 (`$2D3C`); `$8792`; `$867C` (state 4, +$68 = 0); `$3262`: READY
  (message $12, `$124B6`; $1E/$1F when a6+6 = 3), a6+$32 = -$20 (`$3296` redraws it after 32 stage
  frames and erases it 159 frames later, **not measured**); 24 frames.
- 1843: a6+$10 = 1, `$4220`: stage 1 palettes loaded at 1847 at full brightness (no fade in),
  scroll pos = $A0 (+$A0/65536: `$6482` adds d0 = $A0 to the fraction), speed $8000, a6+$1F and
  a6+$20 cleared (`$2D92`), stage loop. 1846: player state 8, fly-in from v -64 (+24 per frame,
  documented in `docs/analysis.md`, "End of a game").
- a6+$20 is the stage-cleared flag (set by the boss handlers `$CF86`/`$CFCE`), not used by the
  launch; a6+$1F is the "launch done" flag here (also set by `$8816` and `$95AA` in other cases).

## Part 2 - 8. Sounds (`$128A2`, latch $320000 one frame later)

| Code | ROM | MAME latch | When | Meaning |
|---|---|---|---|---|
| $23 | `$4848` (table `$2005A`[0]) | 1398 | area 0 shown | stage music (also stage 1's; not restarted) |
| $D4 | `$919E` | 1430 | +$4C = $44 | sled engines ignite (**unsure**) |
| $C1 | `$91C8` | 1498 | state $2C | launch / acceleration (**unsure**) |
| $D9 | `$92B0` | 1682 | state $30 | ship boost (**unsure**) |

The $03/$07 latch writes at 1362/1370 come from `$127B6` (sound driver commands, **unsure**).

## Part 2 - 9. Port notes

- Keep the launch as the player states $24-$34 driving the scroll speed; there is nothing else
  (no record, no decor, no collision, no input). At 50 Hz ticks with the original values the
  sequence is the same, 18 % longer in seconds.
- Replace the `pos = $246` equality by `pos >= $246` (first frame), it is only equal by luck of
  the speed curve.
- Draw order: layer 0 (sky, half speed), layer 1 (base), ship, sled over the ship, trail
  (trail placement order versus ship **unsure**: it is behind/below the ship on screen).
- Two players: area 7, u -/+ $200, P2 timer $20 (**not checked in MAME**).
