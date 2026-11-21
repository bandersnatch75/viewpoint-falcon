# Viewpoint player weapons (decoded from the P-ROM)

Two parts, decoded from the disassembly of 051-p1.p1 (ROM addresses everywhere):
the main shot, charge shot, options, shield and collisions, then the bombs.
"unsure" marks what the code did not prove. The port is `src/weapons.i`; what it
simplifies is listed in `docs/decisions.md` ("Player weapons").


Source: P-ROM disassembly (byte-swap corrected, addresses = ROM). Every claim cites the
ROM address. "unsure" = not fully proven. Constants are hex unless written otherwise.
All values are per original frame (59.19 Hz). The port keeps them as they are (CLAUDE.md
decision 1).

Coordinates: `v` = +$16, `u` = +$18 (1/16 px, camera relative). Each routine recomputes
`x16 = u + v` -> +$6 and `y8 = (v - u) >> 1` (asr) -> +$8 (pattern `move d1,d3; add d0,d1;
sub d3,d0; asr #1,d0` everywhere).

Animation stepper `$5AC0` (a0): +$21 = speed, +$20 = countdown (`$20 -= $21`, the next entry
is read when the result is <= 0). `move.w #$101,$20(a0)` = step on the next call at speed 1.
Entries are `dur | attr<<8` (attr -> +$5) then a frame word (returned in d0; Z=1 = no
change, C=1 = `$F000` end, or a `$F2` marker). The frame is 1-based (0 = no sprite).

---------------------------------------------------------------------------------------
## Part 1 - 0. Frame order and the structures involved

`$88E0` (main gameplay update, every frame):
1. P1 then P2 (`a6+$5` bit 0/1): `$8AA4` player state machine (active state `$8CC0`:
   `$95B2` move, `$9920`, `$9934` ship frame, `$9AB0` camera follow, `$9BBA` sparks,
   `$9CB0` **fire button A**, `$9DB4` bomb button B).
2. `$9968` camera.
3. For each active player, `$8A5E`: charge glow 0 (+$6E) and 1 (+$B0) through `$A3D8`;
   satellite 0 (+$F2, `$58(a5)=0`) and 1 (+$13C, `$58(a5)=1`) through `$A80C`, each followed
   by `+$48 <<= 1` (`$8A7C`, `$8A94`); shield `$ACFA`.
4. `$A588` **player shot pool update**.
5. Active bomb (`a6+$13E4` dispatch `$897E`).
Objects (enemies, a6+$1CFE, 48 x $80, loop `$CD36`) run later in the frame; their hit
test against the shots happens there (`$CDC6` -> `$B73E`).

### Player structure, fields used here (P1 a6+$D3C, P2 a6+$1090; a5/a0 = player)

| Offset | Size | Meaning (evidence) |
|---|---|---|
| +$00 | byte | flags: bit 3 = can collect items (set `$8C1A` end of fly-in, cleared on death `$AE10`), bit 4 = vulnerable / collidable (set when the invulnerability +$4C reaches 0 `$95BE`, cleared on death `$AE10`), bit 6 = blink |
| +$36 | byte | alive ($FF set `$8C16`, 0 on death `$ADF0`) |
| +$38/+$3A | word/word | hit box half sizes v / u (from `$18200`, gid 1 = $0050/$0040) |
| +$3C | word | state (4 init, 8 fly-in, $C active, $10/$14 death, $18.. stage end) |
| +$40 | word | player id: 0 = P1, $8000 (`$8922`) / $FFFF (`$86A4`) = P2; byte +$40 is used as "owner" |
| +$42/+$43/+$44 | byte | raw input / edge (`$43 = $42 & $44`) / edge mask (`$44 |= ~$42`, `$8AA4`). Button A = bit 4, B = bit 5 |
| +$4B | byte | charge counter (frames held, 0 = not held) |
| +$4C | byte | invulnerability countdown |
| +$52 | byte | bomb stock count (0..3) |
| +$53..+$55 | 3 bytes | bomb stock queue (bomb types 1/2/3, +$53 is used next) |
| +$56 | byte | item score-bonus level (0..8) |
| +$57 | byte | charge level unit: $14 normal, $0F with +$59 bit 5 (`$A42E`/`$A43C`) |
| +$58 | byte | index of the satellite being updated (0/1, `$8A72`/`$8A8A`) |
| +$59 | byte | bits 0-2: spark requests (front / left / right, set in `$979E`, cleared every frame `$9BFA`); bit 5: **fast charge** (second option item, `$A7FE`); bit 6: bomb used this stage (`$9DD6`); bit 7: died this stage (`$AE84`) |
| +$5A | word | charge level counter (0..4 x +$57) |
| +$5E | long | pointer in the score bonus table `$B234` |
| +$6C | byte | charge hum repeat timer (NOT a fire cooldown) |
| +$6E | $42 | charge glow sub-object 0 (its +$3C word = player +$AA) |
| +$B0 | $42 | charge glow sub-object 1 (+$3C word = player +$EC) |
| +$F2 | $4A | satellite 0 (P1: a6+$E2E) |
| +$13C | $4A | satellite 1 (P1: a6+$E78) |
| +$186/+$1C8/+$20A | 3 x $42 | spark sub-objects (gid $06) |
| +$24C | $42 | shield (P1: a6+$F88; +$288 = its state, +$28A = its hit counter) |
| +$28E/+$2D0/+$312 | 3 x $42 | fly-in shadow (gid $5E) / death debris (gid 4) |

Note: analysis.md says "+$F2 2 x $42" and "+$186 3 shot sub-objects": the satellites are
**$4A** apart (`$9CE6` `$93-$49`, `$A7A2`), and +$186.. are sparks, not shots.

### Player shot pool (a6+$1848, 18 slots x $42; a6+$1846 = free count)

Init `$863E`/`$8792`: `a6+$1846 = $12` (18), every slot +$3C = 0, +$0 = 0. The pool is
18 slots (`$A51C` `moveq #$11,d7` + dbeq; `$A588` count $12), not 19.

| Offset | Meaning |
|---|---|
| +$00 | flags, bit 4 = collidable (set at spawn `$A53A`, cleared on impact `$B8F8`/`$A66A`) |
| +$02 | word gid:frame (`$0501` at spawn) |
| +$04 | palette slot |
| +$16/+$18 | v / u |
| +$20/+$22 | animation |
| +$36 | $FF = flying; 0 = must explode (set to 0 by a hit or by the side walls) |
| +$37/+$38 | hit box mode / box (from `$B6C0`/`$B710`) |
| +$3C | byte: **type** (4 normal, 8/$C/$10/$14 charge levels 1-4) |
| +$3D | byte: state (4 init, 8 flight, $C impact) |
| +$3E | word: **damage** (from `$2002C`) |
| +$40 | word: owner id (copied from the spawner +$40, `$A568`) - score goes to that player |

### ROM tables

`$2002C` (words; `lea $2002c.l` = direct table, not a pointer): index = offset / 2.

| Offset | Value | Use |
|---|---|---|
| +$02 | 1 | normal shot damage (type 4: `(a1, type/2)`, `$A574`) |
| +$04 | 8 | charge level 1 damage (type 8) |
| +$06 | $10 | charge level 2 (type $C) |
| +$08 | $18 | charge level 3 (type $10) |
| +$0A | $20 | charge level 4 (type $14) |
| +$10 | 1 | bomb 1 (gid $58) damage (`$9E44`) |
| +$18 | 4 | bomb 2 (gid $59) damage (`$9F52`) |
| +$20 | 3 | bomb 3 missile damage (gid $43, `$A100`) |
| +$22 | 1 | bomb 3 missile explosion damage (gid 7, `$A242`) |
| +$28 | 3 | **shield hits** (`$ACD8`, `$AE9E`) |

Default HP table `($20010).l = $3F6B0`, word per gid, loaded into +$3E by `$606E`
(`$60AA`): gid $41 (satellite) = 1, gid $40 (shield) = 4 (overwritten by 3), gid 5 = 1.

Hit box table `$18200`: one long per gid (`$B6C0`):
- `>= 0`: simple box for all frames, high word = v half, low word = u half (+$37 = 4,
  or 0 when the long is 0 = no box).
- `< 0` (bit 31 set, 24-bit pointer P): if `(P).w != 0` it is a single complex list,
  +$38 = P+2 (+$37 = 8); if `(P).w == 0` it is a per-frame table: +$38 = long at
  P + 4 x frame (frame 1-based, +$37 = $C), re-read by `$B710` only when called.
- Complex list (at +$38): `count.w`, then count x `(dv.w, du.w, hv.w, hu.w)`; example gid
  $12 at $186DE: `FFFF 0001 00C0 0020 01A0 01A1`.
- The low nibble of a u half is a **flag nibble** (sizes are multiples of $10): bit 0 =
  "armoured" (shots stop, no damage), bit 1 = "solid" (pushes the player / satellites,
  contact does not kill). Bits 2-3: unsure.

| gid | `$18200` entry | Meaning |
|---|---|---|
| $01 player | $00500040 | v half $50, u half $40 |
| $05 shots | $80018400 | per frame, table $18400 (below) |
| $06 spark | 0 | no box |
| $07 bomb 3 explosion | $00800080 | |
| $37 enemy shot | $00100010 | |
| $40 shield | 0 | no box (works through `$AD42`) |
| $41 satellite | $00300020 | v half $30, u half $20 |
| $43 bomb 3 missile | $00200020 | |
| $58 bomb 1 | $06800680 | |
| $59 bomb 2 | $07000740 | |

`$18400` (gid $05, per frame, 1-based frame -> v half, u half): frame 1 = $40/$40,
frame 27 = $50/$80, frame 34 = $70/$100, all others 0 (frames 48/49 = junk beyond the 46
frames of the graphic). The shot pool calls `$B710` only once (state 4, first animation
frame, `$A5DE`), so the box is fixed for the whole flight:
- normal shot (first frame 1): v $40, u $40
- charge types 8/$C (first frame 27): v $50, u $80
- charge types $10/$14 (first frame 34): v $70, u $100

Shot animations, `$AF3C` (flight) and `$B058` (impact), long indexed by type:

| Type | Flight | Impact |
|---|---|---|
| 4 | `$AF54`: frame 1 (1 f), 2 (1 f), loop | `$B070`: frames 3,4,5,6,7,8 x 3 f, end |
| 8, $C | `$AF60`: frames 27..33 x 2 f, then loop 31,32,33 | `$B08A`: frames 41..46 x 3 f, end |
| $10, $14 | `$AF80`: frames 34..40 x 2 f, then loop 38,39,40 | `$B08A` |

(1-based frames of gid $05; 0-based = minus 1: normal 0/1 + impact 2-7; levels 1-2 frames
26-32 "growing beam"; levels 3-4 frames 33-39 "comet"; charge impact 40-45 "rings".)

---------------------------------------------------------------------------------------
## Part 1 - 1. Main shot (button A)

### 1.1 Fire handler `$9CB0` (a0 = player, called from the active state `$8CC0` only)

```
d0 = +$4B (charge counter)
if d0 == 0:                                   ; button not held last frame
    if !(+$43 bit 4): return                  ; no new press (edge)
    +$5A.w = 0                                ; $9CBE: reset charge level
    if a6+$1846 < 3: return                   ; $9CC2: need 3 free slots (player + 2 satellites)
    +$44 bit 4 = 0                            ; re-arm only after a release
    sound $C2                                 ; $9CD0
    satellite0 +$49 |= $80 ; satellite1 +$49 |= $80   ; $9CDA: satellites fire this frame
    spawn(type 4, v = +$16 + $80, u = +$18, owner = player)   ; $A516
    +$4B = 1
    return
; d0 != 0: button was held
if !(+$42 bit 4):                             ; $9D06 released (raw input)
    +$4B = 0
    if d0 >= byte[$8567] (= $0F):             ; $9D12
        glow0 +$1 |= $C0 ; glow1 +$1 |= $80 ; sound $C5     ; $9D9A release the charge
    return
; still held
d4 = +$59 bit 5 ? $3C : $4B                   ; $9D1C
if +$4B >= d4:                                ; max level reached -> hum
    if +$6C == 0: +$6C = $0E ; sound $C4      ; every 15 frames
    else +$6C -= 1
if +$4B != $FE: +$4B += 1                     ; $9D4E
if +$4B == $0F:                               ; $9D5E start the charge glow
    glow0 +$1 = 0 ; glow1 +$1 = 0
    glow0 +$3C.w = $0004                      ; type 0, state 4   (player +$AA)
    glow1 +$3C.w = $0104                      ; type 1, state 4   (player +$EC)
    (+$74/+$B6 written with screen coords, harmless: recomputed every frame) ; $9D7A
```

- Normal fire = press edge only (no auto-fire). A press arms `+$4B = 1`; the next frame
  with the button up clears it. Fastest tapping: one shot every 2 frames.
- Per press: 1 player shot + 1 per satellite (satellites do not check the free count;
  `$A516` simply fails when the pool is full).
- Max player shots alive = 18 (pool size). The player shot itself needs 3 free slots.
- `+$6C` is not reset when a charge starts (only at stage init `$86F8`): the first hum
  can be delayed by a left-over count (faithful quirk).
- analysis.md corrections: `+$6C` is the hum timer, not a 14-frame fire cooldown; the 75/60
  "thresholds" are the hum (max level) start; the release needs only `+$4B >= 15`.

### 1.2 Spawn `$A516` (d0 = type, d1 = v, d2 = u, a4 = owner)

```
find the first slot in a6+$1848 (18 x $42) with +$3C.w == 0, else return
a6+$1846 -= 1
+$3C.b = type ; +$36 = $FF ; +$0 bit 4 = 1 ; +$3D = 4
+$2 = $0501 (gid 5 frame 1) ; +$4 = 0
+$16 = v ; +$18 = u ; +$6/+$8 recomputed
+$40 = a4.+$40
$606E (palette, hit box from $18200, default HP) then +$3E = word[$2002C + type/2]
```

### 1.3 Per-frame update `$A588` (18 slots, dispatch on +$3D through `$A5A8`)

```
state 4 ($A5B8):
    +$22 = long[$AF3C + type] ; +$20 = $101
    d0 = $5AC0 ; if no new frame: return       ; (always a frame on the first call)
    +$3 = d0 ; $B710 (box of that first frame) ; +$3D = 8 ; fall into state 8
state 8 ($A5E8):
    $A6AA: side walls: row = ((v + a6+$A1A) >> 5) & $FC, (lo, hi) = long a6+$A7E[row]
           world u = u + a6+$A1C ; if world u > hi + $90 or < lo - $90: +$36 = 0
    if +$36 == 0 ($A652):                      ; impact
        +$22 = long[$B058 + type] ; +$20 = $101 ; +$0 bit 4 = 0 ; +$3D = $C ; go to state $C
    v += (type == 4) ? $60 : $50               ; $A5F4: normal 96, charge 80 per frame
    u += a6+$A0C                               ; lateral camera only (no scroll along v)
    recompute x16/y8
    if y8 >= $C00 or x16 >= $1300 (signed): remove   ; $A624
    else frame = $5AC0 ; if new: +$3 = frame
state $C ($A672):                              ; impact: moves with the floor
    v += a6+$A0A ; u += a6+$A0C ; recompute
    $5AC0: end ($F000, C=1) -> remove ; new frame -> +$3
remove ($A630): +$0.w = 0 ; +$3C.w = 0 ; $6024 (free sprite) ; a6+$1846 += 1
```

The shot moves before the objects test it in the same frame; a hit only clears +$36 and
bit 4, the impact animation starts the next frame where the shot is (no snap to the
target).

### 1.4 Charge shot: glow sub-objects `$A3D8` (a0 = player+$6E / +$B0, a5 = player)

Dispatch on +$3D; table `$A3F6` when +$3C bit 0 = 0 (glow 0), `$A402` when 1 (glow 1).

```
glow0 state 4 ($A40E): +$2 = $0500 ; $606E
    if player +$59 bit 5: anim $AFE0, player +$57 = $0F   else anim $AFA0, +$57 = $14
    +$20 = $101 ; +$3D = 8 ; fall into state 8
glow0 state 8 ($A450):
    if player +$5A < 4 x +$57:
        if player +$5A == 0: sound $C3
        player +$5A += 1
    -> common $A49C
glow1 state 4 ($A476): +$2 = $0500 ; $606E ; anim $B020 ; +$3D = 8 ; -> $A49C
glow1 state 8: -> $A49C
common ($A49C):
    position: v = player v + $C0, u = player u (only x16/y8 are written)
    if +$1 bit 7 (released):
        if +$1 bit 6 (glow 0 only):
            d4 = 4 ; d5 = 0
            do { d4 += 4 ; d5 += player +$57 } while d5 < player +$5A   ; unsigned
            spawn(type d4, v = player v + $80, u = player u, owner = player)  ; $A4E6
        +$3C.w = 0 ; $6024
    else: $5AC0 ; new frame -> +$3 ; a "$F2" marker sets +$1 bit 5 (read by nothing found)
```

Charge type from +$5A (L = +$57): 1..L -> 8 (level 1), L+1..2L -> $C, 2L+1..3L -> $10,
3L+1..4L -> $14. The release frame increments +$5A once more before the type is computed
(glow 0 state 8 runs before `$A49C`).

Timeline (k = frames after the press frame, +$4B = k + 1):

| Event | normal (+$57 = $14) | fast (+$59 bit 5, +$57 = $0F) |
|---|---|---|
| glow starts, +$5A = 1, sound $C3 | k = 14 | k = 14 |
| level 2 (+$5A = L+1) | k = 34 | k = 29 |
| level 3 | k = 54 | k = 44 |
| level 4, hum $C4 starts (+$4B = $4B / $3C) | k = 74 | k = 59 |

Releasing before k = 14 fires nothing (the press already fired a normal shot).

Glow animations (gid $05, 1-based frames):
- `$AFA0` (glow 0, normal): 5 x (22, 23) 2 f each; 5 x (24, 23); marker; 5 x (24, 25);
  loop (26, 25). `$AFE0` (fast): 3 x (22 2f, 23 3f); 3 x (24 3f, 23 2f); marker;
  5 x (24 3f, 25 2f); loop (26 3f, 25 2f).
- `$B020` (glow 1): frames 9..21, 4 f each, loop.

Charge shot summary: gid $05, speed $50 v/frame (u follows the lateral camera), box fixed
at spawn (levels 1-2: v $50 / u $80, levels 3-4: v $70 / u $100), damage 8/$10/$18/$20,
flight frames 27-33 (levels 1-2) or 34-40 (levels 3-4), impact 41-46. It **pierces**:
see 2.2 (a shot whose damage is greater than the target's remaining HP goes through and
keeps its full damage). Satellites never fire charge shots.

Sounds: $C2 normal shot (player only, satellite shots are silent), $C3 charge start, $C4
max-level hum (every 15 frames), $C5 release.

### 1.5 Death / stage end and the charge

- Death (`$AE22`): if glow 0 is active, both glows are freed (+$3C = 0). The counter +$4B
  is cleared only by the next fly-in init (`$8BC0`); `$9CB0` is not called outside state $C.
- Stage end state `$8E1A`: frees both glows and the 3 sparks.

---------------------------------------------------------------------------------------
## Part 1 - 2. Collisions

### 2.1 Basic box test `$BD02` (simple vs simple)

Inputs: d0/d1 = self v/u (a0), d7 = self box (high = v half, low = u half), a1 = other
(uses a1 +$16/+$18 and its box words +$38 = v half, +$3A = u half). Returns C=1 on overlap.

```
d3 = a1.$3A + d7.lo                    ; sum of u halves (flag nibbles add up)
d4 = a1.u - self.u
if d4 >= 0: if !(d4 < d3) return C=0          ; unsigned
else:       d3 ^= $FFF0 ; if !(d3 < d4) return C=0   ; = -(d3 + $10) for d3 multiple of $10
d5 = a1.$38 + d7.hi
d2 = a1.v - self.v
if d2 >= 0: C = (d2 < d5) else C = (-d5 < d2)
```

So u overlap is asymmetric: `-(d3 + $10) < other.u - self.u < d3`; v is symmetric
`|other.v - self.v| < d5`. On return d3 & $F = flag nibble of the two boxes.

`$BD46` (self complex list a2, other simple a1): for each entry (dv, du, hv, hu):
`d3 = hu + a1.$3A`, `d4 = self.u + du - a1.u` (same asymmetric test, note the sign is
reversed vs `$BD02`), `d5 = hv + a1.$38`, `|self.v + dv - a1.v| < d5`; C=1 on the first
entry that overlaps.

`$BD98` (self simple d7, other complex a2 of a1): entries (dv, du, hv, hu):
`|a1.u + du - self.u| < hu + d7.lo` and `|a1.v + dv - self.v| < hv + d7.hi` (both
symmetric). C=1 on the first overlap.

### 2.2 Object vs player side `$B73E` (a0 = object; called `jsr $b73e ; bge nohit`)

```
d6 = 0
d7 = +$38 ; if 0: return (Z=1, N=0 -> "no hit")
if d7 < 0: complex variant $B958 (same structure, $BD46 instead of $BD02)
d0/d1 = object v/u
for P in (P1 a6+$D3C, P2 a6+$1090):              ; $B752, $B7B8
    if P bit 4 and $BD02(P):
        if d3 bit 1 (solid object):               ; push the player, no damage
            d1 = (obj.v > P.v) ? 1 : 2
            u side: if close to the u edge (|edge distance| within $50):
                d1 |= $20 or $10 ; P.$66 = (obj.u + d3 + a6+$A1C + 8) & $FFF0
            P.$6B |= d1                           ; used by $979E / $98D2 (wall, crush)
        else: goto $BAAC (player hit, returns at once: shots are not tested this frame)
push (a1 slot = 0) ; counters
for each satellite S of P1 then P2 (+$F2, +$13C):   ; $B82C
    if S bit 4 and $BD02(S):
        if d3 bit 1 (solid) and d5 = obj.u + d3 lies between the satellite and the
        player (d4 = S.u - obj.u; satellite 0: d4 > 0 and d5 < P.u ; satellite 1:
        d4 < 0 and d5 > P.u, $B848-$B874, exact edge cases unsure):
            S.$46 = d5 + a6+$A1C ; S.$48 = $40               ; squeezes the satellite
        d6.lo |= (d3 & $F) | $8000 ; d6.hi += S.$3E (= 1) ; a1 = S
for each shot X of a6+$1848 (18 x $42):           ; $B8BC
    if X bit 4 and $BD02(X):
        a1 = X ; d2 = X.$3E (damage)
        if d2 <= obj.$3E (unsigned)  or X.$3C == 1 or obj.$1 bit 4 or d3 bit 0:
            X.$36 = 0 ; X bit 4 = 0                ; the shot stops
        ; else: the shot PIERCES (damage > remaining HP), keeps flying, full damage
        d6.lo |= (d3 & $F) | $8000 ; d6.hi += d2
for each bomb B of a6+$13E6 (16 x $46):           ; $B914
    if B bit 4 and $BD02(B): a1 = B ; B.$36 = 0 ; d6.lo |= (d3&$F)|$8000 ; d6.hi += B.$3E
a1 = last hitter (0 if none) ; d1 = d6.lo ; d0 = d6.hi ; tst.w d1
```

Return: **N=1 (blt) = hit**, d0 = total damage of everything that touched it this test,
d1 = $8000 | OR of the flag nibbles, a1 = last hitter (satellite, shot or bomb; its byte
+$40 is the owner for the score). Several shots in the same test all count.

`$BAAC` (player touched a non-solid object):
```
if a6+$1E bit 1: d0 = 1 ; d1 = $8000 ; return N=1      ; boss beaten: 1 damage, player safe
d0 = $AD42 (a1 = player)
if d0 >= 0: return (N=0, "no hit")       ; 0 = not vulnerable, 1 = player killed
d0 = d1 (= 3, shield max) ; d1 |= $8000 ; return N=1   ; shield absorbed the contact
```
With the shield, d1 = $8003: bit 0 of the flag nibble is set, so `$CDC6` ignores the
damage (the object is not hurt by the shield). The player is killed by contact with any
non-solid object that has a box (no damage to the object in that case).

### 2.3 Object hit handler `$CDC6` (called by the object state handlers, a0 = object)

```
if +$29: flash: odd -> restore palette ($6210), even -> palette $FB ($61F2) ; +$29 -= 1
if +$57 & $60: return d0 = (+$57 bit 6) ? -1 : 0       ; already killed
toggle a6+$5AAE bit 0 ; if it was 0: return 0            ; $CDF6 test every other call
$B73E ; if N=0: return 0
if a6+$1E bit 0 (no player alive) and +$1 bit 2 (boss): return 0
if +$3E >= $FFF0: return 0                                ; indestructible
if +$1 bit 4: return 0                                    ; immune (shots also stop)
if d1 bit 0: return 0                                     ; armoured box part
+$36 bit 0 = 1                                            ; "was hit"
if +$75 bit 7: d0 += (2 players ? d0/2 : d0)              ; x2 (x1.5 in 2P), unsure meaning
+$3E -= d0
if +$3E > 0 (no borrow, not zero): +$29 = 3 ; palette $FB ; return 0   ; hit flash
; killed
if +$1 bit 2 and a6+$5AAD == 1: a6+$1E bit 1 = 1          ; last boss part
if +$4E: +$4A = +$4E ; +$4E = 0 ; score $7140(d0 = a1.$40 byte, d1 = gid)
         +$57 |= $20 ; +$1 |= 2 ; +$0 bit 4 = 0 ; return 0     ; follows a death path
score $7140(a1.$40, gid) ; $E860 (death action of the gid) ; return d0 = -1
```
`a6+$5AAE` is seeded each frame from `a6+$5AAF`, which flips with `eori #$81` (`$CD2A`):
the k-th object calling `$CDC6` in a frame is tested on alternate frames. Capsule
handlers (`$DB02`) use the same toggle. A shot that overlaps an object on an "off" frame
is tested on the next frame.

### 2.4 Items touching the player `$BACE` (a0 = item)

```
d7 = +$38 ; if 0: return d0 = 0, C=0
P = (frame counter $10010F bit 0) ? P2 : P1            ; $10010C.l += 1 per frame
simple box: if !(P bit 3): C=0 ; else $BD02(P)          ; bit 3 = can collect
complex   : if !(P bit 4): C=0 ; else $BD46(P)          ; (bit 4, not 3: unsure why)
```
Return: **C=1 = touched**, a1 = that player. Each item sees P1 on even frames and P2 on
odd frames only (in 1P mode it is tested every other frame). Caller `$DD48` then calls
`$AA00(d0 = a1.$40 byte, d1 = code)`: item type ($40 of the item) 1 -> bombs by frame
(+$3 < $F: 1, < $1D: 3, < $3D: 2, else 6 = score bonus); type 2 -> 4 (options); others ->
frame $19: 7 (extra life), else 5 (shield).

### 2.5 Enemy shots / objects hitting the player `$BB46` (a0 = enemy shot)

```
if a6+$1E != 0 or +$38 == 0: return d0 = 0
simple box:
  P1 bit 4 and $BD02(P1): $AD42 ; return d0 = -1        ; the enemy shot always dies
  P1 satellites (bit 4) overlap: return d0 = -1          ; satellites ABSORB enemy shots
  same for P2
  if a6+$13E4 & 3 (bomb 1 or 2 active): bombs (bit 4) overlap -> d0 = -1
  objects a6+$1CFE (48 x $80) with +$3E == $FFFF: $BD02 or $BD98 -> d0 = -1
  return d0 = 0
complex box ($BC46): same order, P1/P2 via $BD46 then $AD42, satellites, bombs if
  a6+$13E4 & 5 (sic, unsure), no object check; on a satellite/bomb overlap it returns C=1
  without setting d0 (bug, unsure how callers react)
```
Satellites are never damaged by enemy shots; the shield is not a box (it works only
inside `$AD42`).

### 2.6 Player hit `$AD42` (a1 = player; returns d0)

```
if P.$3C == 0 or P.$3C >= $10: goto cleanup_tail (d0 = 1)    ; not in an alive state
S = P + $24C (shield)
if S.$3C == 0:
    if $100088 bit 2 (cheat / DIP, unsure) or !(P bit 4): return d0 = 0
    goto death
; shield active
sound $CD
S.$3E -= 1
if S.$3E == 0 (bls): $6242 ; S.$3C = 0 ; $6024 ; return d0 = -1, d1 = 3   ; shield gone
if S.$3E == 2: palette +2 ($6242 d0=2) ; S.$20 = $0102 (anim speed 2)
if S.$3E == 1: palette +1 ($6242 d0=1) ; S.$20 = $0104 (anim speed 4)
return d0 = -1, d1 = word[$2002C + $28] = 3
death ($ADF0):
    P.$36 = 0 ; a6+$1D &= ~(P1 ? 1 : 2) ; if a6+$1D == 0: a6+$1E |= 1
    P.$0 &= $E7 (bits 3, 4) ; P.$56 = 0 ; P.$3C += 4 (-> $10) ; P.$6B &= $FC
    if glow0 active: free glow0 and glow1
    if satellite0 active: sat0.$3C = 8, sat0.$44 = 0 ; sat1.$3C = 8, sat1.$44 = 0
cleanup_tail ($AE66):
    free the 3 sparks (+$186..) ; P.$59 |= $80 ; P.$59 &= $D8 (bits 0-2 and 5) ; d0 = 1
```
Also called by the crush test `$9906` (player pushed back below v $80 by a solid object
while scrolling): with the shield it returns -1 and the position is not clamped, so the
shield is drained on the following frames (unsure in practice).

---------------------------------------------------------------------------------------
## Part 1 - 3. Options (satellites)

### 3.1 Creation `$A6E2` (item code 4; d0 = player id byte)

```
d0 >= 0: S0 = a6+$E2E, P = a6+$D3C, id = 0      else S0 = a6+$1182, P = a6+$1090, id = $FFFF
S0.$40 = S1.$40 = id                           ; S1 = S0 + $4A
if P.$36 == 0: return                          ; player not alive
if S0.$3C != 0:                                ; already have them
    P.$59 |= $20 (fast charge) ; $AB2C (score bonus) ; return
for S in S0, S1:
    S.$49 = 0 ; S.$48 = 0 ; S.$46 = 0 ; S.$3C = 4
    S.$42 = $20 (spread) ; S.$44 = $180 (target spread)
    S.$2 = $4101 (gid $41, frame 1) ; S.$4 = 0 ; position = (a5) v/u (unsure: a5 is the
        item object here; overwritten by the next update)
    $606E (box $00300020, +$3E = 1) ; S.$22 = (S0: $B17C, S1: $B148) ; S.$20 = $101
    S.$0 bit 4 = 1 ; S.$49 bit 6 = 1
sound $DC
```

Satellite fields: +$3C state (4 active, 8 retracting, $C remove), +$3E contact damage 1,
+$40 owner, +$42 spread (u distance), +$44 target spread, +$46 u limit from a solid
object, +$48 solid-contact shift register (bit 6 set on contact, shifted left after
every update: bits 6/7 = contact this or last frame), +$49 flags: bit 0 spark request,
bit 6 spread may move, bit 7 fire request.

### 3.2 Per-frame update `$A80C` (a0 = satellite, a5 = player, +$58(a5) = index)

```
state 4 ($A824): fire ($A9E2) ; spark ($A882) ; place ($A954)
state 8 ($A832): place ; if S.$42 == 0: S.$3C = $C
state $C ($A842): if the other satellite's spread (a6+$EBA P1 / a6+$120E P2) == 0:
    $E80E(satellite 0)       ; spawns an object of type $02 (+$40 = $200) with the
                             ; satellite graphic at its position = the option item,
                             ; which can be picked up again (type 2 -> code 4, $DD60)
    S0.$3C = 0 ; $6024 ; S1.$3C = 0 ; $6024
fire ($A9E2): if S.$49 bit 7 (cleared): spawn(type 4, v = S.v + $80, u = S.u, owner = S)
    ; S.v/u are last frame's position (place runs after); no sound, no free-count check
place ($A954):
    if S.$49 bit 6 and S.$42 != S.$44: S.$42 += (S.$44 > S.$42) ? $10 : -$10
    u = P.u - S.$42 (satellite 0) or P.u + S.$42 (satellite 1)
    v = P.v - $20
    if S.$49 bit 0 (cleared now) and word a6+$A12 bit 0: u += $10    ; shake while scraping
    store v/u, recompute x16/y8 ; S.$49 bit 6 = 1
    if S bit 4 was 0: S bit 4 = 1 ; S.$2 = $4107 (frame 7, "squeezed")   ; no anim step
    else: d0 = $5AC0 ; if new: S.$2.w = d0 (gid:frame word)
```

Animations: `$B17C` (satellite 0): frames $4101, $410C, $410B .. $4102 (1, 12, 11, .., 2),
3 f each, loop (36-frame turn one way); `$B148` (satellite 1): $4101..$410C, 3 f each,
loop (other way).

So the satellites sit beside the ship, 2 px behind (v - $20), at +-spread along u (the
lateral axis), opening from $20 to $180 (24 px) at $10 per frame (22 frames). No
trailing, no orbit: only the sprite spins.

### 3.3 Walls and solid objects (`$979E`, after the player's new position)

For satellite 0 (lo side; the limit is the floor row's lo, or P.$66 when P.$6B bit 7, or
S.$46 when S.$48 & $C0), satellite 1 the same with hi (P.$6B bit 6):
```
no satellites: if u < lo: clamp the player (at most $40 per frame, $98AA) ; P.$59 bit 1
with satellites:
    if u <= lo: clamp the player ; S.$42 = $80
    else if u - lo <= $F0: S.$42 = (u - lo + $80) & $FFF0
    else: nothing
    on clamp or squeeze: S.$49 bit 6 = 0 ; S bit 4 = 0 (-> frame 7 this frame) ; S.$49 bit 0 = 1
```
The satellites do not change the player's allowed range; they are squeezed (spread
$80..$170) against walls and solid objects and open again by $10 per frame.

Sparks (gid $06, anim `$B1B0`: sound $C6, frames 1..6, sound $C6, frames 7..12, 1 f each,
loop; no box): `$9BBA` handles slot 0 (player front, v + $80, request +$59 bit 0 = solid
object ahead) and, without satellites, slots 1/2 (u - $40 / u + $40, wall scraping);
with satellites (`P.$12E != 0`) slots 1/2 are driven by `$A882` at the satellite's
u -+ $40 (request = satellite +$49 bit 0). Requests are cleared every frame.

### 3.4 What the satellites do in combat

- Fire: one normal shot (type 4, damage 1) each, on every player press edge (1.1).
- Block enemy shots: yes (`$BB46`, the enemy shot dies, the satellite is unharmed).
- Damage enemies on contact: yes, +$3E = 1 per collision test (every other frame) through
  `$B73E`; a1 = the satellite (score to its owner). They are invulnerable.
- Squeezed by solid objects (box flag bit 1) through S.$46/S.$48.
- Fly-in (`$8C5E`): spread forced to $80, squeezed frame 7.
- Kept between stages (`$874C`: sprites re-created when P.$12E != 0); stage exit
  (`$9586`) clears their bit 4.
- Lost on death: retract (state 8, target 0: from $180 in 24 frames), then become the
  option item (3.2 state $C).

### 3.5 Player +$59 bit 5 (second option item)

Set by `$A7FE` when an option item is taken while satellites exist (plus score bonus).
Effects: charge level unit $0F instead of $14 and hum threshold $3C instead of $4B
(`$9D20`, `$A420`), i.e. full charge in 60 frames instead of 80, and the faster glow
animation `$AFE0`. Cleared on death (`$AE8A`). End-of-stage bonus `$AEDE` does not use it.

---------------------------------------------------------------------------------------
## Part 1 - 4. Shield (P + $24C; P1 a6+$F88, P2 a6+$12DC)

### 4.1 Creation `$AC68` (item code 5; d0 = player id byte)

```
if shield.$3C != 0:                               ; already on: refill
    if shield.$3E < 3: $6242(d0 = $3E - 4)        ; undo the palette shift (-2 or -3)
else:
    +$2 = $4001 (gid $40 frame 1) ; +$4 = 0 ; position = (a5) (unsure, see 3.1)
    $606E ; +$0 bit 4 = 1 ; +$22 = $B124
+$3E = word[$2002C + $28] = 3 ; +$3C = 4 ; +$20 = $101 ; sound $DC
```

### 4.2 Per frame `$ACFA` (only when shield.$3C != 0)

```
v = P.v ; u = P.u ; +$8 = (v - u) >> 1 ; +$6 = u + v - $20 (2 px to the left)
$5AC0 -> +$3 ; $6160 ; $6120 (display)
```
Animation `$B124`: frames 1..8, 4 f each, loop (32 frames). It never ends by itself.

### 4.3 Hits

All the absorption is in `$AD42` (2.6): each hit (enemy shot or contact, tested every
other frame for objects) costs 1, sound $CD. At 2 left: palette slot +2 and animation
speed 2 (+$21 = 2); at 1 left: palette +1 more and speed 4; at 0 the shield is freed and
that last hit is still absorbed. Contact with an enemy object drains it and does not hurt
the object (2.2). Enemy shots that hit the player always die. Palette: gid $40 has no
palette of its own (`$7A008` entry $FFFFFFFF); the +2/+3 shift selects neighbouring
palette slots (exact colours unsure, check on MAME).

Kept between stages (`$8766`: re-created when +$28A > 0, palette re-shifted by 4 - hits
when hits <= 2). Stage exit clears its bit 4 (`$95A2`). The player cannot die while it
is up, so it never survives into a death.

---------------------------------------------------------------------------------------
## Part 1 - 5. On player death (`$AD42` death branch, death states $10/$14 `$8CEA`/`$8D22`)

| Thing | What happens |
|---|---|
| Player | +$36 = 0, bits 3/4 cleared (no collisions, no pickups), state $10 (explosion gid 8, anim `$B0A4`, sound $D4, 3 debris at +$28E) |
| Charge | glows freed; +$4B cleared at the next fly-in (`$8BC0`) |
| Options | retract (24 frames) then dropped as an option item (object type $02) at satellite 0 |
| Fast charge +$59 bit 5 | cleared |
| Shield | cannot be active (it absorbs the killing hit) |
| Score bonus level +$56 | 0 |
| Sparks | freed; +$59 bits 0-2 cleared; +$59 bit 7 = "died this stage" (no-miss bonus `$AEDE`) |
| Player shots in flight | untouched |
| Active bomb | not cancelled by `$AD42` (unsure: not traced through the bomb handlers) |
| Bomb stock | kept; at the end of the death sequence, if lives remain (`$8D5C`), `$AA76` appends 4 - stage bombs (a6+$E = stage) from the list `$85CE` = 3, 2, 1 while the stock is < 3 (stage 1: up to 3, stage 2: 2, stage 3: 1, stage >= 4: none) |

---------------------------------------------------------------------------------------
## Part 1 - 6. Related item routines (for completeness)

- `$AA00(d0 = player id byte, d1 = code)`: 1-3 `$AA32` add bomb type d1 to the stock
  (if 3 already: shift, drop the oldest +$53, append; sound $DC); 4 `$A6E2` options;
  5 `$AC68` shield; 6 `$AB2C` score bonus; 7 `$AB80` extra life (+$5C, max 99, sound $DA).
- `$AB2C`: +$56 += 1 (max 8), score += long at +$5E (table `$B234`, BCD): $500, $1000,
  $3310, $5000, $10000, $33100, $50000, $81560 (values as stored; unsure if the odd ones
  are intended); sound $DD; returns d0 = +$56.
- Bomb button `$9DB4`: B edge -> `$9DCA`: ignored while a6+$13E4 != 0; P.$59 bit 6 = 1;
  type = +$53: 1 `$9DFA` (gid $58, one object, damage 1, sound $CC), 2 `$9EC6` (3 x gid
  $59, damage 4, sound $CA), 3 `$A042` (16 homing missiles gid $43, damage 3, speed word
  `$8568` = $3800, explosions gid 7 damage 1, sound $DB x3, sound $CB on impact); `$AB04`
  pops the stock.

## Part 1 - 7. Open points (unsure)

- `$BB46` complex-box path returns C=1 without d0 = -1 on satellite/bomb overlap, and uses
  mask 5 instead of 3 for bombs.
- Meaning of object +$75 bit 7 (damage x2) and +$1 bit 4; flag nibble bits 2-3.
- `$100088` bit 2 (player cannot be hit): cheat or DIP.
- Shield colours after palette shifts.
- a5 = item object when `$A6E2`/`$AC68` run from the item handler (initial position only).


Source: P-ROM disassembly (byte-swap corrected, ROM addresses). a6 = $108000.
a5 = player struct (P1 a6+$D3C, P2 a6+$1090). All coordinates in 1/16 px,
camera-relative: v = +$16, u = +$18, x = u+v (stored +$6), y8 = (v-u)/2 (stored +$8);
screen (320x224) x = (u+v)/16, y = 181 - (v-u)/32. Frames (+$3) are 1-based.
"unsure" marks what was not proven by the code.

## Part 2 - 0. Overview

| Type | Item | Flag a6+$13E4 | Trigger | Update | Objects | Damage ($3E) | What it is |
|------|------|---------------|---------|--------|---------|--------------|------------|
| 1 | W (blue) | bit 0 (=1) | `$9DFA` | `$9E54` | 1 (slot 0) | 1 | One huge explosion fixed at screen centre, 214 frames, box +-104 px |
| 2 | F (red)  | bit 1 (=2) | `$9EC6` | `$9EF4` | chain, 3 slots | 4 | Fire wall across the whole floor width (u), rolling forward along v as a chain of links |
| 3 | H (green)| bit 2 (=4) | `$A042` | `$A0AC` | 16 slots | 3 missile / 1 blast | 16 homing missiles fired in 16 directions, each explodes on contact |

Shared pool: **16 slots of $46 bytes at a6+$13E6** (up to a6+$1845, just below the
19-object pool count at a6+$1846). It is not the enemy pool. Cleared at stage/round init
(`$865C`-`$8676`, `$87B2`-`$87CC`: +$3C = 0, +$0.w = 0, +$32 = 0, a6+$13E4 = 0).

Global state:
- a6+$13E4.b: bomb in progress (1, 2 or 4; 0 = none). **One bomb at a time for both
  players** (it is a global byte).
- a6+$13E5.b: live missile count (type 3 only).
- a6+$5A40.b: type 3 target list enabled ($FF while missiles live).
- a6+$5A46.w / a6+$5A48.w / a6+$5A4A: target list (count, size in bytes, 16 entries of
  6 bytes `ptr.l, lockcount.w`), type 3 only.

Per-frame dispatch of the bomb update (`$896E`, in the main game update `$88E0`, after the
players `$8A5E` and the 19-object pool `$A588`):

```
d0 = a6+$13E4 ; if 0 -> return
jmp table[$897E + d0*4]: 1 -> $9E54, 2 -> $9EF4, 3 -> rts, 4 -> $A0AC
```

The trigger happens during the player update of the same frame, so a new bomb runs its
init state (state 4) on the frame the button is pressed.

## Part 2 - 1. Button B, stock and HUD

### 1.1 Input (`$8AA4`, `$9DB4`)

Player fields: +$42 = buttons this frame (active high; bit 4 = A, bit 5 = B, Neo Geo
REG_P1CNT order), +$44 = "armed" mask, +$43 = new presses.

```
$8AA4 (each frame, player state machine):
    $43 = $42 & $44          ; pressed and armed
    $44 |= ~$42              ; a released button is re-armed
$9DB4 (called from the active state $8CC0 only: no bomb while dying / entering):
    if !(+$43 bit 5) return
    bclr #5,+$44             ; press consumed (must release B before next bomb)
    bsr $9DCA
$9DCA:
    a0 = a6+$13E6
    if a6+$13E4 != 0 return  ; bomb in progress (any player): press is lost, not queued
    bset #6,+$59(a5)         ; "B pressed this stage" flag (end-of-stage bonus test $AF2E;
                             ;  set even when the stock is empty)
    type = +$53(a5)          ; FIRST (oldest) stock slot
    jmp [$9DEA + type*4]: 0 -> rts, 1 -> $9DFA, 2 -> $9EC6, 3 -> $A042
```

No cooldown other than "one bomb at a time" and the press edge. No invulnerability is
given to the player (no write to +$4C, no test of $13E4 in the player hit code).

### 1.2 Stock (player +$52..+$55 = a6+$D8E..$D91 for P1, a6+$10E2..$10E5 for P2)

- +$52.b = count (0..3), +$53/+$54/+$55 = types (1..3, 0 = empty). FIFO: +$53 is used
  first (leftmost icon).
- Game start (`$8834`/`$8846`): long $03020301 -> count 3, types **[2, 3, 1]** (F, H, W).
- Pickup `$AA00`/`$AA32` (d1 = item 1..3, d0 = player id byte, sign = P2):
  ```
  if count >= 3: types[0]=types[1]; types[1]=types[2]; types[2]=d1   ; oldest dropped
  else:          types[count]=d1; count++
  bsr $AAC2 (redraw); sound $DC
  ```
- Use `$AB04`:
  ```
  n = count; count--
  if count == 0: types[0] = 0                       (n was 1)
  elif count < 0: return  (never happens: type 0 is filtered before)
  else: shift left (types[0]=types[1], [1]=[2] for n=3), then types[n-1] = 0
  d0 = +$40(a5) ; bsr $AAC2
  ```
- Refill on respawn `$AA76` (called at `$8D62` when the death sequence ends and lives
  remain): k = 4 - a6+$E (a6+$E = stage number, likely; set by `$2CBE`, 8 = ending);
  only if 1 <= k <= 3: append k bombs from the table `$85CE` = **03 02 01** (H, F, W) while
  count < 3, then redraw. Stage 1: +3 (up to full), stage 2: +2, stage 3: +1, stage >= 4:
  none (stage meaning: unsure but consistent).
- `$AAAE` (called at `$2F5C`, `$3D24`, continue / new credit, unsure): clears the 3 type
  bytes (not the count) then redraws.

### 1.3 HUD on the fix layer (`$AAC2`, d0 = player id byte; sign = P2)

```
a2 = P1: a6+$D8F, P2: a6+$10E3
addr = P1: $719B, P2: $733B
for i in 0..2:
    t = types[i]
    code = (t == 0) ? $0305 : $53A0 + t       ; palette 5, tile $3A1/$3A2/$3A3
    VRAM[addr + i*$20] = code                 ; long write (addr, data) to $3C0000
```
(`addq.w #1,d4` at `$AAF6` is dead code.)

Fix address $7000 + col*32 + row: $719B = column 12, row 27; $733B = column 25, row 27.
With visible rows 2..29: **P1 icons at x = 96, 104, 112, P2 at x = 200, 208, 216, y = 200
(8x8 each)**. Slot 0 (next bomb) on the left.

S1 tiles (index of colour, `.` = 0 transparent):
```
$3A1 (type 1, W)  $3A2 (type 2, F)  $3A3 (type 3, H)  $305 (empty)
..CDC...          ..898...          ..454...          ........ (all transparent)
.DFEDC..          .9BA98..          .57654..
CF3FEDC.          8B3BA98.          4737654.
DEFEEDC1          9ABAA981          56766541
CDEEDDC1          89AA9981          45665541
.CDDDC11          .8999811          .4555411
..CCC11.          ..88811.          ..44411.
...111..          ...111..          ...111..
```
The same ball shape in three colour ramps of fix palette 5 (C-F, 8-B, 4-7; 1 = shadow,
3 = highlight). Colours by item: blue (W), red (F), green (H) (palette 5 values not
dumped: sample them in MAME, unsure). Empty = blank tile: nothing drawn.

## Part 2 - 2. Collision with enemies (shared by all types)

### 2.1 Hit test `$CDC6` / `$B73E` (enemy a0 of the $80 pool against all player weapons)

`$CDC6` is called by the enemy state handlers each frame. Gates: skip if +$57 & $60; then
`bchg #0,a6+$5AAE` alternates (a6+$5AAE is reloaded each frame from a6+$5AAF which toggles
by $81, `$CD2A`): **each enemy is tested on alternate calls, i.e. about every 2nd frame**.

`$B73E` scans player 1, player 2, options, the 19-object shot pool, then the bomb pool
(`$B914`, simple box enemies; `$BA66` for multi-box enemies):

```
for a1 in 16 slots of a6+$13E6 (step $46):
    if !(a1.flags bit 4) continue            ; bit 4 of +$0 = active/collidable
    if box_hit(a1, enemy):                   ; $BD02 (or $BD46 for multi-box enemies)
        attacker = a1                        ; scoring: +$40.b of the bomb = player id
        a1.$36 = 0                           ; "touched" (used by the type 3 missile)
        flags |= (sum_u & $F) | $8000
        damage += a1.$3E
```
The bomb is never removed by the hit (it goes through), except the type 3 missile which
reacts to +$36 = 0 itself. All overlapping weapons are summed.

Damage application (`$CE1C`): skip if enemy +$3E >= $FFF0 (-16..-1 = indestructible), or
enemy +$1 bit 4, or flags bit 0. If enemy +$75 bit 7: damage += damage (or += damage/2
with two players, a6+$5 = 3) (meaning of +$75 bit 7: unsure). HP -= damage; > 0: flash
(+$29 = 3); <= 0: destroyed, score to the attacker's player (`$7140`), explosion/debris.

### 2.2 Box test `$BD02` (a1 = bomb, d0/d1 = enemy v/u, d7 = enemy +$38.l = vhalf.w:uhalf.w)

```
su = bomb.$3A + enemy.uhalf ; du = bomb.u - enemy.u
hit_u = (du >= 0) ? (du <u su) : (du >u (su ^ $FFF0))      ; unsigned compares
sv = bomb.$38 + enemy.vhalf ; dv = bomb.v - enemy.v
hit_v = (dv >= 0) ? (dv <u sv) : (dv >u -sv)
hit = hit_u && hit_v
```
(su ^ $FFF0 = -su-16 when the low nibble is 0: the u test is 16 units wider on the
negative side, as for the enemy shots.) Multi-box enemies (+$38 negative = pointer to
`count.w, then count x (dv, du, vhalf, uhalf)`): same test per box with the box centre at
enemy + (dv, du) (`$BD46`).

Bomb boxes: +$38/+$3A are set once at registration (`$6066`/`$606E` -> `$B6C0`) from the
long table **$18200 + gid*4** (vhalf.w, uhalf.w) and never refreshed for bombs:

| gid | table value | v half | u half |
|-----|-------------|--------|--------|
| $58 (bomb 1) | $06800680 | $680 (104 px) | $680 (104 px) |
| $59 (bomb 2) | $00700740 | $70 (7 px) | $740 (116 px) |
| $43 (missile, and its blast) | $00200020 | $20 (2 px) | $20 (2 px) |

### 2.3 Damage table `$2002C` (words, also used by the normal shot: `$A56E`)

| Offset | Address | Value | Used by |
|--------|---------|-------|---------|
| +$10 | $2003C | 1 | bomb 1 explosion (`$9E44`) |
| +$18 | $20044 | 4 | bomb 2 fire link (`$9F52`) |
| +$20 | $2004C | 3 | type 3 missile (`$A100`) |
| +$22 | $2004E | 1 | type 3 blast (`$A242`) |

(Pattern: `move.w off(a1),-(a7); jsr $6066/$606E; move.w (a7)+,$3E(a0)`: the
registration sets +$3E from the gid table ($20010), then it is overwritten.)

### 2.4 Enemy shot cancelling (`$BB46`, called by the enemy shot update, pool a6+$4CFE)

After testing the players and options, an enemy shot tests the bomb pool:
- simple-box shots (shot +$38 > 0, e.g. gid $37, box $00100010): only if
  **a6+$13E4 & 3** (types 1 and 2), `$BBE0`-`$BC04`;
- multi-box shots (+$38 < 0): only if **a6+$13E4 & 5** (types 1 and 3), `$BCCC`-`$BCF2`.

Each of the 16 slots with flags bit 4 is tested with `$BD02`/`$BD46` (bomb box + shot box).
On a hit: d0 = -1 and the shot is removed at once (`$EDF6`/`$ED24` -> `$EC9E`: unlink
`$6024`, free). No score. So in stage 1 (simple-box shots) bombs 1 and 2 cancel shots,
the type 3 missiles do not. Shots run this test on alternate frames (a6+$5AAE bit 7,
`$ED12`).

## Part 2 - 3. Type 1 (W): screen-centre explosion

### Trigger `$9DFA` (a0 = slot 0, a5 = player)
```
bclr #6,(a0)                 ; display double-buffer bit (see note)
bset #0,a6+$13E4
bsr $AB04                    ; consume stock slot 0, redraw HUD
a0.$3C = 4
a0.$40 = a5.$40              ; owner (score)
a0.$2.w = $5801              ; gid $58, frame 1
a0.$4.w = 0                  ; palette byte, attribute byte
a0.v = $A00 ; a0.u = 0       ; FIXED camera position (not relative to the player)
a0.$8 = (v-u)/2 = $500 ; a0.$6 = u+v = $A00   ; screen (160, 101): centre of the play area
$3E = [$2003C] = 1 (around jsr $6066: register in display list "st $2E6")
```

### Update `$9E54` (state in +$3C, table `$9E60`: 0 rts, 4 `$9E6C`, 8 `$9E8C`)
```
state 4 ($9E6C):
    a0.$22 = $B254 ; a0.$20.w = $0101 (timer 1, step 1)
    state = 8 ; bset #4,(a0) (collidable) ; sound $CC
    fall through
state 8 ($9E8C):
    a0.$36 = 0
    $5AC0 (animation): C set -> end ; Z clear -> a0.$3 = d0 (frame)
    $6160 ; $6120 (compound/kind-8 parts of the display object) ; eori #$40,(a0)
    rts
  end ($9EB2):
    $601C (unlink display) ; a6+$13E4 = 0 ; state = 0 ; bclr #4,(a0)
```
No motion: the explosion stays fixed on screen (it does not scroll).

Animation `$B254` (durations in frames, frame numbers of gid $58, 79 frames, kind 8 =
assembled frames):
```
frames 1..9      x 2 frames    (18)
frames $2D..$36  x 4           (40)
loop 2 times: frames $37..$44 x 4  (2 x 56 = 112)
frames $45..$4F  x 4           (44)
$F000 end                       -> total 214 frames (frame 1 shown on the trigger frame)
```
Damage: 1 per test, about every 2nd frame, to everything whose box overlaps the +-$680
box around (v $A00, u 0) for 214 frames (max ~107 damage to an enemy that stays inside).
Cancels enemy shots (both kinds) inside the box.

## Part 2 - 4. Type 2 (F): rolling fire wall

### Trigger `$9EC6`
```
bset #1,a6+$13E4
bsr $AB04
for i in 0..2: slot[i] bclr #6 ; slot[i].$40 = a5.$40
slot0.v = a5.v               ; player v
slot0.$3C = 4                ; slots 1, 2 keep state 0 (free)
```

### Update `$9EF4` (loops 8 slots with d6 = 7, although only 0..2 are used; table
`$9F0A`: 0 rts, 4 `$9F16`, 8 `$9F7C`)
```
state 4 ($9F16) - new link:
    state = 8
    a0.$2.w = $5901 ; a0.$4.w = 0         ; gid $59 frame 1
    a0.v = a0.v + $100
    a0.u = -a6+$A1C                       ; world u = 0: centre line of the floor
    y8/x recomputed ; register $6066 ; $3E = [$20044] = 4
    a0.$22 = $B30E ; a0.$20.w = $0101 ; bset #4,(a0) ; sound $CA
    fall through
state 8 ($9F7C):
    a0.$36 = 0
    a0.v += -8 ($FFF8)                    ; constant, not a6+$A0A
    a0.u += a6+$A0C                       ; lateral camera: stays on the floor along u
    y8/x recomputed
    $5AC0:
      C clear: if Z clear a0.$3 = d0 ; $6160 ; $6120 ; eori #$40,(a0) ; rts
      C set and d1 >= 0 (the $F200 event of the script):
          bsr $A014 (spawn next link)
          if d7 == 2 (new link went to slot 0): rts      ; no display update this frame
          else: drop the return address and re-run THIS slot's state 8 once more
                (one more v -= 8, one more animation tick, then normal display)
      C set and d1 < 0 ($F000 end, d1 = $8000):
          $601C ; a0.$3C = 0
          if a0.v >=u $1200:                 ; unsigned: chain front far enough
              for slots 0..2: if $3C != 0: $601C ; $3C = 0
              a6+$13E4 = 0                   ; bomb over
          rts
$A014 (spawn): first slot k in 0..2 with $3C == 0:
    slot[k].$3C = 4 ; slot[k].v = a0.v + $C0 + a6+$A0A ; d7 = 2-k (none free: d7 = -1)
```
a6+$A0A = per-frame floor delta along v (= -8 at normal scroll speed): links are fixed on
the floor while the scroll runs at 8 units/frame.

Animation `$B30E` (gid $59): frames 1..7 x 2, `$F200 0000` (event, then frame 8 is read
with C set and never stored: **frame 8 is not displayed**), frames 9..16 x 2, `$F000`.
Life of a link: 31-32 frames; the next link is spawned on its 15th frame.

Graphic $59 is a compound object (entry $0406B82A, 16 frames) of 3 parts of gid $DE
(-$22, 32 frames); each frame = 3 x (dy8, dx, gid:frame, attr):
```
part 0: dy8 +$380, dx -$700, gid $DE frame f        -> (v 0, u -$700)
part 1: dy8 +$080, dx -$100, gid $DE frame f        -> (v 0, u -$100)
part 2: dy8 -$280, dx +$500, gid $DE frame f+$10    -> (v 0, u +$500)
(f = 1..16 for frames 1..16 of $59; attr 0)
```
i.e. three flames in a row along u, 96 px apart (child screen pos = parent $8/$6 + offset,
`$6160`/`$6120`). Box v +-$70, u +-$740: the whole floor width (floor limits stage 1
about u -1792..1664 world).

Chain behaviour (simulated from the code with a6+$A0A = -8, scratch script not kept):
the first link appears at v = player v + $F8, each new link $140 further along
v (20 px "up-right" on screen), one every 14-15 frames, at most 3 alive. The bomb ends when
a link ending its animation has v >= $1200:

| player v | links | total frames |
|----------|-------|--------------|
| $080 | 18 | 247 |
| $400 | 15 | 204 |
| $800 | 12 | 161 |
| $C00 | 8 | 104 |
| $1180 | 4 | 46 |

(If no slot is free the spawn is skipped; with the 31/14 timing a slot is always free.)
Damage 4 per test (about every 2nd frame). Cancels simple-box enemy shots.

## Part 2 - 5. Type 3 (H): 16 homing missiles

### Trigger `$A042`
```
bset #2,a6+$13E4 ; bsr $AB04
a6+$5A40 = $FF ; a6+$13E5 = $10
heading = 0
for id = 1..16 (slot id-1):
    a0.$34 = id ; bclr #6,(a0) ; a0.$3C = 4 ; a0.$40 = a5.$40
    a0.$1 |= $20                         ; (meaning unsure)
    a0.v = a5.v ; a0.u = a5.u            ; from the ship
    a0.$32 = heading ; heading += $10    ; 16 directions, 0 = +v, $40 = +u
sound $DB three times (d0 kept by $128A2)
```

### Update `$A0AC` (16 slots; state 0 skipped; table `$A0C6`: 4 `$A0D6`, 8 `$A13E`, $C `$A24A`)
```
state 4 ($A0D6):
    a0.$2.w = $4301 ; a0.$4.w = 0 ; y8/x
    register $606E ("sf $2E6" list) ; $3E = [$2004C] = 3
    (s, c) = $11438(a0.$32)               ; d0 = sin*256 (u), d1 = cos*256 (v)
    a0.$30 = (s * $3800) >> 16            ; vel u  ($3800 = word at $8568)
    a0.$2E = (c * $3800) >> 16            ; vel v  -> speed 56 units = 3.5 px/frame
    a0.$35 = 4 ; state = 8 ; bset #4,(a0) ; a0.$36 = $FF
    fall through
state 8 ($A13E):
    if a0.$36 == 0 -> HIT ($A1FC)         ; cleared by $B73E on contact with an enemy
    if a0.$35 != 0: a0.$35--
    else:
        a0.$35 = 4                         ; steering every 5th frame (all missiles in sync)
        if a6+$5A46 != 0:                  ; target list not empty
            a1 = a0.$42
            if a1 == 0 or a1.$74 == 0:     ; no target / target slot freed
                $A288 ; if none: skip steering
                a1 = a0.$42
            $A2C2 ; $A33C ; $A308
    $A396                                  ; frame by heading
    v += a0.$2E ; u += a0.$30 + a6+$A0C    ; flying: no camera motion along v
    y8/x
    if (y8 + $300) >=u $1200 or (x + $100) >=u $2000: FREE ($A1C8)
    rts
HIT ($A1FC):
    if a0.$42: a0.$42.$7B -= 1 ; a0.$42 = 0
    a0.$2 = 7 ; a0.$4 = $1FA6(7) (palette)  ; gid 7, frame set by the script
    a0.$22 = $B3D4 ; a0.$20.w = $0101 ; state = $C ; sound $CB
    $3E = [$2004E] = 1                       ; box NOT refreshed: still +-$20 (gid $43)
    fall through
state $C ($A24A) - blast:
    v += a6+$A0A ; u += a6+$A0C              ; fixed on the floor
    y8/x ; $5AC0: C -> FREE ; Z clear -> a0.$3 = d0
    eori #$40,(a0)
FREE ($A1C8):
    if a0.$42: a0.$42.$7B -= 1 ; a0.$42 = 0
    a0.$0.w = 0 ; a0.$3C = 0 ; bclr #4,(a0)
    a6+$13E5 -= 1 ; if 0: a6+$5A40 = 0 ; a6+$13E4 = 0      ; bomb over
    $6024 (unlink display)
```
Note: the blast stays collidable (bit 4) with damage 1 for its 78 frames.

Blast animation `$B3D4` (gid 7, 11 frames): frames 1..7 x 4, 8 x 5, loop 2 times
(9, 10, 11 x 5), then 10, 9, 8 x 5, `$F000` -> 28 + 5 + 30 + 15 = 78 frames.

### Missile frame `$A396`
```
a0.$33 = (a0.$33 + 1) mod 12
idx = ((a0.$32 & $F8) >> 1) | (a0.$33 & 3)     ; 32 headings x 4
b = [$B354 + idx]
a0.$5 = b >> 7         (bit 0 = horizontal flip)
a0.$3 = b & $3F        (frame of gid $43, 1-based)
```
Table `$B354` (row = heading >> 3, 4 entries cycled every frame; h = flipped):

| row | headings | bytes | frames |
|-----|----------|-------|--------|
|  0 | $00-$07 | 85 96 A7 A7 | h5 h22 h39 h39 |
|  1 | $08-$0F | 86 97 A8 A8 | h6 h23 h40 h40 |
|  2 | $10-$17 | 87 98 A9 A9 | h7 h24 h41 h41 |
|  3 | $18-$1F | 88 99 AA AA | h8 h25 h42 h42 |
|  4 | $20-$27 | 89 9A AB AB | h9 h26 h43 h43 |
|  5 | $28-$2F | 8A 9B AC AC | h10 h27 h44 h44 |
|  6 | $30-$37 | 8B 9C AD AD | h11 h28 h45 h45 |
|  7 | $38-$3F | 8C 9D AE AE | h12 h29 h46 h46 |
|  8 | $40-$47 | 8D 9E AF AF | h13 h30 h47 h47 |
|  9 | $48-$4F | 8E 9F B0 B0 | h14 h31 h48 h48 |
| 10 | $50-$57 | 8F A0 B1 B1 | h15 h32 h49 h49 |
| 11 | $58-$5F | 90 A1 B2 B2 | h16 h33 h50 h50 |
| 12 | $60-$67 | 11 22 33 33 | 17 34 51 51 |
| 13 | $68-$6F | 10 21 32 32 | 16 33 50 50 |
| 14 | $70-$77 | 0F 20 31 31 | 15 32 49 49 |
| 15 | $78-$7F | 0E 1F 30 30 | 14 31 48 48 |
| 16 | $80-$87 | 0D 1E 2F 2F | 13 30 47 47 |
| 17 | $88-$8F | 0C 1D 2E 2E | 12 29 46 46 |
| 18 | $90-$97 | 0B 1C 2D 2D | 11 28 45 45 |
| 19 | $98-$9F | 0A 1B 2C 2C | 10 27 44 44 |
| 20 | $A0-$A7 | 09 1A 2B 2B | 9 26 43 43 |
| 21 | $A8-$AF | 08 19 2A 2A | 8 25 42 42 |
| 22 | $B0-$B7 | 07 18 29 29 | 7 24 41 41 |
| 23 | $B8-$BF | 06 17 28 28 | 6 23 40 40 |
| 24 | $C0-$C7 | 05 16 27 27 | 5 22 39 39 |
| 25 | $C8-$CF | 04 15 26 26 | 4 21 38 38 |
| 26 | $D0-$D7 | 03 14 25 25 | 3 20 37 37 |
| 27 | $D8-$DF | 02 13 24 24 | 2 19 36 36 |
| 28 | $E0-$E7 | 01 12 23 23 | 1 18 35 35 |
| 29 | $E8-$EF | 82 93 A4 A4 | h2 h19 h36 h36 |
| 30 | $F0-$F7 | 83 94 A5 A5 | h3 h20 h37 h37 |
| 31 | $F8-$FF | 84 95 A6 A6 | h4 h21 h38 h38 |

gid $43 has 51 frames: 3 sets of 17 directions (half circle, the other half flipped); the
4-step cycle set0, set1, set2, set2 is the exhaust flicker.

### Targeting

Enemy fields used: +$74.b (allocation serial, 0 = slot free; `$CC16`, cleared by
`$CC9C`), +$7A.b (id of the first missile that locked it, 0 = none), +$7B.b (number of
missiles currently on it).

**List build** (during the enemy update `$CCDC`: list cleared, then `$CED8` for each active
enemy before its state handler, `$CD54`):
```
$CED8: if a6+$5A40 == 0 or enemy.$1 bit 1 (dying) return
       key = enemy.$7B
       insert (enemy, key) into the list sorted by ascending key, after the equal keys;
       if the list already has 16 entries: insert only if some entry has a key > key
       (the last entry is dropped), otherwise append and count++ (max 16).
```
(Order of the enemy update vs the bomb update in a frame: unsure, the list may be the
one of the previous frame.) Indestructible objects are not excluded.

**$A288 pick** (no target or target freed):
```
for each entry e in order (a6+$5A46 entries, from a6+$5A4A):
    if e.ptr.$74 != 0:
        a0.$42 = e.ptr ; e.ptr.$7B += 1 ; e.key.lo = e.ptr.$7B
        if e.ptr.$7A == 0: e.ptr.$7A = a0.$34
        return found
a0.$42 = 0 ; return none
```
**$A2C2 rebalance** (a1 = target):
```
n = a1.$7B - 1 ; if n <= 0 return
if a1.$7A == a0.$34 return          ; the first locker never switches (ROM loops on the
                                    ;  same entry until the count runs out: same effect)
first entry e with e.ptr.$7B <u n:  ; another enemy with at least 2 fewer missiles
    a0.$42 = e.ptr ; a1.$7B -= 1 ; e.ptr.$7B += 1
    if e.ptr.$7A == 0: e.ptr.$7A = a0.$34
```
(Entry keys are not updated here.)

**$A33C steer** (a1 = target):
```
ang = atan2($10FC6, d1 = a1.v - a0.v, d2 = a1.u - a0.u)   ; byte, 0 = +v, $40 = +u
d = ((ang - a0.$32) & $FF) << 8 as signed word              ; diff x 256
if d >= 0: t = (d < $E00) ? d : $E00 - (d asr 6)
else:      t = (d > -$E00) ? d : -$E00 - (d asr 6)
a0.$32 += t asr 8               ; |diff| < 14: exact snap; else 12..13 (+) / -12..-14 (-)
(s, c) = $11438(a0.$32) ; a0.$30 = (s*$3800)>>16 ; a0.$2E = (c*$3800)>>16
```
**$A308**: one bubble pass over the list by key (carries the first entry forward past
entries with a smaller key), so that the next missile steering in the same frame picks the
next least targeted enemy. With all 16 missiles steering on the same frame, the targets
are spread round-robin over the listed enemies.

Reference implementations of `$10FC6` (atan2) and `$11438` (sin, cos x 256) already exist
in `tools-py/vp_paths.py` (`atan2`, `sincos`).

## Part 2 - 6. Bomb object fields ($46-byte slots, a6+$13E6)

| Offset | Use |
|--------|-----|
| +$0.b | flags: bit 4 = active / collidable / visible, bit 6 = double-buffer toggle (eori #$40 each frame), bit 0 set by `$F000` |
| +$1.b | type 3: \|= $20 (unsure) |
| +$2.b / +$3.b | gid / frame (1-based) |
| +$4.b / +$5.b | palette slot / attribute (bit 0 = h flip) |
| +$6 / +$8 | x = u+v / y8 = (v-u)/2 |
| +$A.l | display children (compound gid $59) |
| +$16 / +$18 | v / u |
| +$20.b / +$21.b / +$22.l | animation timer / step / script pointer (`$5AC0`) |
| +$28.b | animation loop counter ($F3/$F4) |
| +$2E / +$30 | type 3 velocity v / u |
| +$32.b | type 3 heading |
| +$33.b | type 3 frame cycle 0..11 |
| +$34.b | type 3 missile id 1..16 |
| +$35.b | type 3 steering countdown (4..0) |
| +$36.b | touched flag (cleared by `$B73E` on enemy contact; types 1/2 clear it each frame) |
| +$37.b / +$38.l | box kind / box (vhalf.w, uhalf.w) from $18200 |
| +$3C.w | state (0, 4, 8, $C) |
| +$3E.w | damage per test |
| +$40.w | owner player id (copy of player +$40) |
| +$42.l | type 3 target (enemy pointer) |

## Part 2 - 7. Sounds

| Id | When | Address |
|----|------|---------|
| $CC | type 1 explosion starts | `$9E82` |
| $CA | each type 2 link appears | `$9F72` |
| $DB x 3 | type 3 launch | `$A094`-`$A0A4` |
| $CB | each type 3 missile explodes | `$A232` |
| $DC | bomb item picked up | `$AA68` |

## Part 2 - 8. Notes for the port

- Speeds/timers are per original frame (59.19 Hz); per the project decisions keep them as
  50 Hz ticks.
- The display bit 6 / `eori #$40` / `$6160` / `$6120` are Neo Geo display mechanics
  (double buffer, compound parts): the port only needs gid, frame, flip, position, and
  for gid $59 the 3 parts of section 4.
- Faithful quirks: B press lost while a bomb runs (even another player's); bit 6 of +$59
  set by any accepted B press; frame 8 of the type 2 script never shown; one extra v -= 8
  on the spawning link when the new link is not in slot 0; type 3 blast keeps the 2 px box;
  bomb 1 does not follow the scroll; missiles do not cancel simple-box enemy shots.
