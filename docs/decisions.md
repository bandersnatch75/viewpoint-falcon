# Decision log

Each structuring decision, dated, with its reasons and the measures that motivated it (and the
abandoned attempts: they avoid walking the same path again). The most important ones are
repeated in `CLAUDE.md` (Architecture decisions).

## YYYY-MM-DD: title
- Context:
- Options measured:
- Decision:
- Consequences / doors left open:

## 2026-11-21: stage 1 waves from the original spawn table, approximated motion
- Context: the stage spawn table is decoded (docs/analysis.md, "Stage spawn tables") but the
  object paths (script path tables, behaviours at `$E51A`) and the exact world -> screen
  transform are not.
- Options: (a) keep random spawns until paths are decoded; (b) use the table for timing,
  type and lane now, with our own straight-line motion.
- Decision: (b). `make_vp.py` turns stage 1 records of types `$03` (red-eye disc) and `$0A`
  (green saucer) into `tick x y kind` entries: tick from pos at the stage-start speed
  (0.5 unit/frame, 59.185 Hz -> 50 Hz ticks), lane point = (160,100) + u * 3/16 * (1, 1/2),
  spawn point moved back along the enemy motion (-2,+1)/tick until off the top/right edge.
  Records with condition flags (bits 0-1, 4-7) are skipped (default single-player game
  **to be confirmed**). The stage loops 250 ticks after the last spawn (no boss yet).
- Consequences: trains, timing and lanes follow the original; paths, speeds, other types,
  scroll speed changes and the boss remain to be done. The saucer palette is merged into
  the 31-colour budget (no visible loss on the floor).

## 2026-11-21: enemy paths simulated offline, played back per original frame
- Context: the path bytecode is decoded and `tools-py/vp_paths.py` reproduces it exactly
  (checked against MAME), but some branches depend on the player (test 4: lateral
  position; opcode $28: turn towards the player).
- Options: (a) port the path interpreter to the 68030 (faithful, reacts to the player,
  ~400 lines); (b) simulate offline with a fixed player position and play back.
- Decision: (b) for now. `make_vp.py` simulates each (type, param) of stage 1 for 1500
  original frames with the player at the ship's start position, and stores the velocity
  per original frame as runs (count, du, dv; count 0 = for ever). `vp.s` keeps u, v as
  the original (1/16 px, camera-relative), runs 1 or 2 original frames per 50 Hz tick
  (59.185/50 accumulator), subtracts the camera motion (8 v units per frame) and projects
  x = (u+v)/16, y = 169 - (v-u)/32 (181 on the Neo Geo screen, minus the 12-line crop).
  The spawn position is the original one (u = 2u, v = 16v, lateral camera 0).
- Consequences: speeds, curves, arcs and timings are the original ones; behaviours that
  follow the player are frozen (e.g. saucer path $13 dives 13 frames earlier than in the
  demo). (a) remains possible later; the stream format would then be replaced by the
  bytecode itself. Our floor scrolls (-1,+1)/3 px per tick while the original camera
  moves along v, (-0.5,+0.25) px per frame: flying enemies follow the original camera.

## 2026-11-21: path interpreter ported to the 68030 (replaces the offline streams)
- Context: with the streams, turrets did not aim at the player and player-dependent paths
  were frozen; turret shots and the lateral camera also need the real player position.
- Decision: option (a) of the entry above. `src/pathvm.i` runs the original object scripts
  at runtime, one original frame at a time (behaviour/animator `$5AC0`, interpreter `$F06C`,
  motion primitives `$F23C`, atan2 and sin/cos from the ROM tables). `VP.DAT` carries a copy
  of the P-ROM `$020000-$03FFFF` (type scripts, bytecode, animations: 128 KB, read through
  `vm_rombias`) and `$11026-$13493` (trigonometry); the waves give the start pc (ROM
  address) and the kind table the animation table, behaviour and first frame. Each kind's
  sprite set holds every frame of its graphic (set index = frame - 1: 1439 tiles, 314 KB).
  The player (v, u) of the tests is the inverse projection of the ship anchor.
- Validation: `VMT.PRG` (`-DVMTEST`) runs every (type, param) of stage 1 from its first
  spawn with three player positions (102 cases x 600 frames) and writes the state per
  frame; `tools-py/vmt_compare.py` finds it identical to `vp_paths.py`. Cost under Hatari:
  ~780 cycles per object and original frame (~3 % of a tick with 10 enemies).
- Still open: formation flags and stage flags read as 0; difficulty fixed at 1.

## 2026-11-21: enemy shots from the original spawner
- `vm_spawn_shot` (vp.s) follows `$EA0A` for kinds 4 (aimed) and $10 (along the heading)
  with the definitions read from the ROM copy; shots use the enemy slot layout (32 slots,
  `eshot_data`) so the animator of `pathvm.i` plays their script; `eshot_frame` follows
  `$ED36` (no camera motion along v, side and screen limits, player boxes from `$18200`:
  `VP_HIT_*`). Graphic $37 is a sprite set (`VP_ESHOT`, +4 colour merges at 6 planes).
- A hit destroys the ship (explosion at the anchor, a life lost, invulnerability) like an
  air enemy collision. Collision and limits run every frame (the original alternates
  slots). Sound, impact animations and kinds 8/$C are not handled.
- Check: counters in a test build (spawns per kind, hits) over a full stage; `VMT.PRG`
  now records the spawn word + 1 so type 0 shots (saucers $0A/1) are compared too.

## 2026-11-21: player in (v, u), lateral camera of the original
- The player moves in v/u per original frame like the original (stick table, floor side
  limits, v range) and the camera follows with `$9AB0` (`tools-py/vp_camera.py`, checked
  against MAME). The floor view adds the lateral camera (x16 = cam16 + lat16, row16 =
  16 Y0 - (cam16 - lat16) / 2); objects and shots get u -= delta once per tick; spawns
  are relative to it. The ring of the pre-shifted floor is built in four directions
  (window [clo, chi] x [rlo, rhi], 3 cells per tick).
- Falcon change: the lower edge of the camera box is raised (PL_BOX_Y0) so the ship stays
  above the HUD band (the original screen has 28 more lines at the bottom).
- Test variant `VPS.PRG` (`-DSTICKTEST -DINVULN`): scripted stick, invulnerable ship.

## 2026-11-21: composites, $FF rings, original object rules
- Each op-0 script is a part (kind_table entry, 64 bytes): composites (tank, cannons,
  boss) are chains of parts (state 3 rule: offsets from the first part), the $FF rings are
  expanded into one wave entry per member (with its heading). Waves give kind, param,
  mirror flag and heading; the path start is computed at spawn time from the part.
- Found on the way and fixed (in `vp_paths.py` and `pathvm.i`, `VMT.PRG` identical on all
  204 cases): only ground objects follow the scroll along v (flying enemies were 30 %
  too fast); hit points come from the gid table (the byte used before is the state
  handler: turrets had 9 hits instead of 3); record conditions (difficulty 1 records were
  dropped, difficulty 0 exact ones kept); u & 3 = 1 records and the bit 2 mirror; skip
  lengths from the ROM tables; pc not stored by $20/$27/$28/$29; $28 without snap;
  opcodes $0E-$18, $23, $25, $2B, $2F, $32-$35 and tests $11, $12, $15, $16; animation
  frames are the low byte of the frame word; removal by the ranges of the state handlers
  (instead of "left the screen").
- Enemy shots of kind $C (tank, boss: angle given by the script). Contact with the ship
  destroys only one-hit enemies. The stage does not loop while the boss lives.
- Not handled yet: the $FF gates (states 5/6) and item capsules (states 7/8, they need
  the weapon system), records relative to the player, the entry invulnerability. The
  extra palettes cost colours: 138 merges at 6 planes (88 before).

## 2026-11-21: gates, capsules, items and the player weapons
- $FF gates and capsules come from the stage records like the rings (wave flags
  WF_GATE / WF_CAPSULE, gate table): the fan holds its wall, the capsule its item
  (E_LINK). The wall is drawn post by post (posts pushed off the floor are hidden).
- The player weapons follow the ROM (`src/weapons.i`, decoded in `docs/weapons.md`):
  18 shots in v/u fired on a press, charge glows and the 4 charge shot levels, options,
  shield, the 3 bombs and their stock (HUD: balls of the item graphic). The screen-space
  shots and boxes of the prototype are gone: objects are tested with the boxes of
  `$18200` per frame (`obj_hit` = `$B73E` + `$CDC6`), so contact with a ground object
  now kills too, as in the original.
- Animations of the weapons are `$5AC0` scripts expanded at build time (frame per
  original frame, loop and event index); the object scripts keep the VM stepper.
- Simplified: solid boxes push the player sideways near their edge, else back along v
  (crushed below v $80) instead of the +$6B/+$66 flags of `$979E`; the options are not
  squeezed by walls; bomb H targets the object with the fewest missiles (no sorted list
  nor rebalancing); the score of a kill is still SCORE_INC (not the gid table); no
  sounds yet; items are tested every frame (the original alternates P1/P2).
- Controls: bomb = joypad B, Alt or Left Shift (JOY_BOMB, sampled with the others).
- Test variant `VPI.PRG` (`-DITEMTEST`): capsules break after 40 frames, options and
  shield given at fixed ticks; `VPS.PRG` now taps fire, holds a charge and fires the
  3 bombs at fixed ticks.
- Colours: 222 merges at 6 planes (138 before; 158 at 7 planes, 30 at 8): the bomb
  explosions and items bring their own palettes. Kept at 6 planes for the 16 MHz
  Falcon (owner's choice after seeing it); the 8-plane data (`make_vp.py --planes=8`)
  is for the accelerated Falcons (CT60 roadmap).

## 2026-11-21: end of game
- After the last life: the game runs on 122 frames (explosion + 70, as in MAME), then
  freezes under "CONTINUE? 9..0" and "INSERT COIN" / "PUSH START" (big font and text of
  the ROM, drawn masked over the frozen picture; the HUD shows the 2P side message).
  START (key 1, Return, joypad Option) with a credit continues: 3 lives, bombs F H W,
  score kept. Then the game over scene, then a new game (no title / attract mode yet).
- The scene has its own Falcon palette (87 colours of the sunset, wreck, letters and
  HUD merged to 61), switched in and out; its background is a raw image of the play
  area (planes 0-5), its letters a sprite set with their own tile bank, the HUD glyphs
  a second table in that palette.
- Found on the way: kind 8 parts are (dx, dy up) with 1-based frames, frames of kinds
  0/4 choose one of the palettes of their graphic (attr high byte): fixed in
  `make_vp.py` (the cog ring was drawn beside its shadow, bomb W one quarter off).
- Test option `-DCONTTEST`: one credit, START at the count 5.

## 2026-11-21: restart at the checkpoint, fades
- A death freezes the game (the explosion plays); with lives left: fade out, black
  with READY, the stage at its restart point (restart table: scroll position, its tick,
  first wave of the section: objects, shots, camera and floor reset; the stock and the
  shield kept), fade in, the ship flies in, invulnerable. A game start, a continue and
  the new game after the scene go the same way; the game over scene fades in and out.
- Fades scale the whole Videl palette: the HUD fades with the picture (the original
  fades the sprites and the floor, not the fix layer; the HUD glyphs use game colours).
  The black screen is drawn black with the palette back, so the HUD shows there.
- The 2P side of the HUD blinks during the game, as the MVS BIOS does.
- Test option `-DDIETEST=tick`: a death at that stage tick (with `-DINVULN`).

## 2026-11-21: title screens and launch level
- The game boots on the attract title, a coin (key 5) gives the start screen, START (key
  1, Return, joypad Option, or fire) or the end of TIME starts the game: the launch
  (stage 0), then stage 1. After the game over scene: back to the title. No attract demo,
  ranking, Sammy intro or how-to-play screen. Test variants (`STICKTEST`, `AUTOTEST`,
  `BENCH`, `FREEZE`) skip it all (`SKIP_TITLE`); `-DINTROTEST` inserts a coin and starts.
- The title and the launch each have their own Falcon palette, background data and
  sprite banks, like the game over scene: title logo pre-rendered with its black
  background, ship graphic $20 as a set; launch area 0: the cloud layer runs on the
  floor engine (now set per area: map, tiles, columns, loop, half speed, cells built per
  tick), the base is drawn over it each frame as masked cells (up to 273: slower, for
  these few seconds), ship / sled / trail as sets of its own bank.
- Launch timeline as the original per original frame (timers, positions, speed curve);
  "pos = $246" taken as the first frame with pos >= $246. The end fade scales the whole
  palette (the original fades the sky palette only). No sounds.

## 2026-11-21: HUD of the original, flipped frames
- HUD band laid out as the fix layer of the original (rows 26-27, measured in MAME):
  "1UP" (yellow), spare lives (icon $3A0, 5 at most), "HIGH SCORE" (red) / score,
  bomb stock (balls $3A1-$3A3), high score (50000 at start). Glyphs = 8 x 8 tiles of
  the S1 ROM ($300 + ASCII) in the fix palettes of the P-ROM ($7A0E8), each colour
  mapped to the closest game colour (no palette entry of their own), drawn in the 3
  screens after a change only. "CREDIT nn" (row 28 in the MVS, written by the MVS BIOS
  with the game's tiles $5A8-$5B7: not in the P-ROM; the AES BIOS shows nothing) at
  the same columns on the second row, to keep the play area: key "5" adds a coin
  (CREDITS_INIT, at most 99); credits are not used by the game yet (no title, start
  or continue).
- Frames of kinds 0/4 carry a flip attribute (word 4): the turret ($1F), the ring
  members, the cog ring, the twin cannons... were half drawn facing the wrong side (the
  turret shot left while showing its barrel on the right). Honoured by `make_vp.py`.

## 2026-11-21: 6 planes, opaque HUD band at the bottom
- Context: with the stage 1 object graphics, 22 palettes (145 distinct colours) must share
  the global palette. At 5 planes (31 colours) 114 merges darkened the floor badly.
- Measures (`scripts/bench.sh`, background only, ticks of 5 ms per 100 frames): 5 planes 953,
  6 planes 1038 (+9 %), 8 planes 1295 (+36 %). Merges: 114 / 82 / 0. Visual comparison in
  `shots/planes_compare.png`: 6 planes is close to 8 (only shadows a little greenish).
- Decision: 6 planes (63 colours). The HUD is an opaque band at the bottom (lines 184-199,
  `PLAY_H`), as agreed with the owner: no sprite is drawn there, only the play area is
  cleared and clipped, and the band has its own colours (two reserved palette entries,
  `VP_HUD_COLOR` / `VP_HUD_BG`). With the band, 6 planes cost 965: about the 5-plane cost.
- Doors left open: a Timer B palette change at line 184 would give the band a full palette
  of its own and free the reserved entries; Hatari does not show mid-frame palette changes,
  so it needs `RASTEST.PRG` test R1 on the real Falcon first. 7 or 8 planes remain a
  `--planes` change (reference rendering).

## 2026-11-21: generic enemy kinds from the original object scripts
- Each stage 1 object type is a kind (`KIND_TYPES` in `make_vp.py`): `vp_paths.py` simulates
  its path and its animation script per (type, param); `make_vp.py` stores path runs, animation
  runs (with the final cycle as a loop) and the sprite set of the frames shown; a generated
  `vpkinds.i` gives the set, collision box, class (air / ground / scenery) and hit points.
- Not handled yet: composite types (boss $06, tank $0C, cannons $0F), the $FF formation
  scripts, records placed with u & 3 = 1 or 3, enemy shots (path/animation spawn events).
  (Paths and animations now run at runtime: see the 68030 interpreter entry.)

## 2026-11-21: stage floor from the ROM, pre-shifted ring buffers
- Context: the floor was a 320x144 pattern captured from MAME VRAM, redrawn every frame as
  masked tiles in 6 wrapped copies after a full clear (965 ticks / 100 frames at the bench).
  The owner wants the real map, built from the ROMs only (BYOR: no MAME capture as input).
- Decision: `make_vp.py` decodes the stage floor (area descriptor, layer segments, blocks,
  area palettes: docs/analysis.md, "Stage floor maps"), merges the layers into a 16x16 cell
  map (stage 1: 320 x 32 cells, 1018 unmasked tiles) and no longer reads `assets/extracted`
  in render mode. `vp.s` keeps 16 ring buffers (one per horizontal fine shift, 256 lines x
  52 groups: 3.4 MB), builds the cells entering the view (2 per tick at most, about 1 on
  average; the whole window at stage start), and copies 320 x 184 pixels per frame with
  movem (no clear). Bench: 329 ticks / 100 frames. Objects are rounded relative to the
  floor camera.
- Doors left open: lateral camera (the image x would add the lateral position), other areas
  (half/double speed layers need their own buffers), a 4 MB variant (fewer shifts, or
  shifting at copy time), hardware scrolling once `RASTEST.PRG` R5/R6 pass on the Falcon.

## 2026-11-21: sound: the Z80 driver translated, the YM2610 on the DSP in real time
- Context: the owner chose the real-time DSP approach (not pre-rendered music). Measured in
  MAME: the Z80 busy 11 % on average, peaks of 93 % of a frame; emulating it on the 68030
  would cost 11-16 % with peaks longer than a frame.
- Decision: the driver translated routine by routine to 68030 code (1.6 % on stage 1, the same
  writes as MAME); the YM2610's registers decoded by the 68030 into ready values; the DSP
  only synthesises (24 585 Hz, ~40 % in Hatari); ADPCM streamed from the V ROMs in RAM
  (4 MB, loaded at start); the timers in DSP samples (exact tempo, latency 61 ms); the
  68000's request queue ported. Every step checked to the bit against its model, the model
  against MAME. Details: docs/sound.md.
- Cost (Hatari, mid stage 1): 11.9 % of the 68030 after quick paths on the 68030's side
  (15.1 % first): repeated register writes skipped, ADPCM end checks by a precomputed block.
  The host port's 3 bytes per ADPCM word (2.4 %) are the floor of this design.
- Doors left open: a 4 MB machine needs only the referenced samples (~1.7 MB) with an address
  map; the TT (no DSP) would need the 68030 mixing of the kit's son_tt.i (FM synthesis
  there is not realistic: samples only); 32 780 Hz if the real DSP has room (E3).

## 2026-11-21: one data file per stage, the end of a stage
- Context: the generator and the game knew stage 1 only (one palette, one floor, the kind
  table assembled into the program). Each stage has its own floor palettes and enemies;
  in 6 planes the palette (61 colours) has to be made per stage.
- Decision: `make_vp.py` builds `STGn.DAT` per stage (palette, the common sprite sets
  recoloured, HUD and overlay glyphs, tile bank, floor, kinds, waves and tables) and
  `VP.DAT` for what does not depend on the stage (title, launch, game over, the copies of
  the P-ROM scripts and tables). The buffer holds a stage file, then `VP.DAT` after the
  largest one. A stage file starts with a header of offsets; its fixed parts (palette,
  common sets) are at the same offsets in every stage, so their constants stay; the stage
  tables are copied into the program at the load (`stage_load`: relocation list, copy
  list), so the code reading them is unchanged. Stage 1 checked identical to the pixel.
- The end of a stage is ported as the original (counted objects, 90 frames, the
  fly-away, the bonus screen, the next stage loaded from disk while the screen is black;
  `src/stageclr.i`). Stages beyond the last one built loop to stage 1 (the ending
  `$3EE2` is not ported yet).

## 2026-11-21: stage 2: floor tile animation by budget, palette by weighted k-means
- Floor animation: rebuilding the animated cells in the 16 pre-shifted buffers at each
  phase costs ~20 ms an image (the buffer shown changes with the fine scroll almost every
  image, ~150 cells, the tile reads from ST-RAM dominate). Kept: each buffer remembers the
  phase of each cell (8 KB), at most FLOOR_ABUDGET (32) cells in view are rebuilt per
  image in the buffer shown (stage 2 water: 291 images against 402 without the animation,
  154 with all of them); a cell may show the previous phase a few images. An accelerated
  machine can raise the budget.
- Palette: 6 planes leave 61 colours; the closest-pair merging of unique colours lost the
  dominant colours (stage 2: 433 merges, water and shells off). Replaced by a k-means
  weighted by the pixels of each colour (floor map; sprite sets per frame, half the
  floor's weight in all). Stage 1 changes too (closer to MAME); its pixel references are
  to be made again.

## 2026-11-22: stage 3: decor objects, spawned types measured

- Decor objects (area descriptor +2, `$6B6E`): a pool of 32 like the original, created one
  per original frame at image x of column 0 + $150 and freed 160 px to the left; drawn last
  (`draw_decor`, after the explosions: the $1E0 list follows the $1D8 one). Their Y wraps at
  512 lines as on the Neo Geo (`DECOR_WRAP`). In stage 3 they are copies of floor parts
  (forest, nets) that must pass over the objects: identical to the floor when nothing is
  under them.
- Graphics: the part flips of compound graphics and the palette of kind 8 parts (the
  object's) were missing; the worm of stage 3 showed the dark back of its segments.
- Types spawned by the scripts (opcode $2F): a per-stage list measured in MAME
  (`SPAWNED_TYPES`), not the static walk of the paths: the walk misses code after a hold
  reached by a path pointer set from outside (stage 2: $63) and follows branches never
  taken (stage 2: $42 then $25). The walk is printed at build time as a hint for the next
  stages. (Measured again with the player firing, see below: stage 3's boss then dies and
  spawns $47 and $45.)

## 2026-11-22: stage 4: attached shots, captures without fire

- The MAME capture scripts looked for a "P1 Button 1" field that does not exist (the
  Neo Geo buttons are "P1 A".."P1 D"): every MAME reference was taken without fire.
  `STILLTEST` now matches them (still ship, no fire; `STILLFIRE` fires on 4 ticks / off
  4); the earlier stage differences put on the push of the player (fish, boss) came
  from the shots.
- Enemy shots carry the set of their type (`E_LINK`, per-stage table `SH_SHOTS`, sets
  `S<gid>` for the types listed in `SHOT_TYPES`, measured in MAME); kind 8 (attached:
  flame throwers) is ported (`att_frame`); objects get a spawn serial (`E_SERIAL`).

## 2026-11-22: stage 5: sections, the boss can be hurt

- Stages with several counted objects get the original's two lists: the A list in the
  main wave table, one B table per section (`SH_SECW`, ticks from the section's start,
  `section_next` on each counted object destroyed or removed); the restart point is the
  section. Area 5's palette animations are not ported (the lava keeps its first colours).
- Hit boxes: the list marker of `$18200` (graphics $12, $39) and the hit test toggle for
  every object: before, the stage 1 boss could not be hurt (its armour stopped every shot,
  its body was never tested). With the still ship firing it now loses hit points, more
  slowly than in MAME (the early phase, where the boss is closer, differs).
- `STILLFIRE` presses fire on 4 original frames / off 4, as the MAME scripts.

## 2026-11-22: stage 6: a half speed back layer, the front layer masked

- Area 6 has two full layers: the back one at half speed (mode 8: x = pos / 2, row =
  92 - a6+$A1E / 2, checked in MAME's VRAM) and the front one at the normal speed. The
  back layer is the floor (ring buffers, `floor_half`); the front layer is built the
  same way in its own 16 pre-shifted ring buffers with a mask word per group
  (`front_cell`, `layer_init`/`layer_update` shared with the floor, 3 cells a tick) and
  copied over the floor each frame group by group: empty groups skipped, opaque ones
  copied, the others masked (`draw_front`). The objects, decor and front layer follow the
  normal speed view (`cam_view`).
- Cost: 28 ms per drawn image at the start of stage 6 (stage 1: ~21 ms); drawing the
  front cells as shifted masked tiles each frame (the first version, as the launch base)
  took 50 ms. Memory: 3 MB more for the front buffers (allocated in every case for now).
- Colour 0 is the Neo Geo backdrop, black (it was navy; only stage 6 shows it).

## 2026-11-22: the ending, memory

- The ending is stage 8 (`STG8.DAT`, `ending.i`): the stage engine runs its waves and its
  fixed floor (`floor_static`) while `ending_frame` plays the player slot's states with
  three player objects (planet, ship, trail); a new press of fire or its end goes to the
  title screens.
- Memory (14 MB): the 3 MB front layer buffers made the sound's 4 MB V ROM allocation
  fail, the sound tables stayed unset and a sound request could crash (the stage 6
  commit). The front buffers lose the 20 repeated groups (`draw_front` wraps: 1.8 MB, 31
  ms per image at the start of stage 6) and `snd_req` does nothing without the sound.
- `area1_set` no longer clears `floor_half`: stage 6 reached from stage 5 kept a full
  speed back layer.

## 2026-11-23: the ranking and the name entry

- `ranking.i`: the ranking (power on: `$10C56`), the name entry after the ending and
  after the last ship lost (when the score enters the ranking), TOP RANKING in the title
  cycle (after the demo since 2026-12-17; before, 600 frames of the title). Texts in the big font of the fix layer
  (`font_map`, overlay glyphs in fix palettes 0, 1, 2) at the positions measured in MAME.
- Differences: the continue count does not run under the name entry (the entry, then
  the continue); the ranking is
  not kept when the machine is switched off.
- Test variants: `NAMETEST` (the entry at once), `NAMESCRIPT` (scripted controls),
  `SCORETEST=n` (a score at the start), `ENDTEST` (the ending at once).

## 2026-11-23: one display list, the parts of the compounds in it
- Seen in stage 1: the gate walls were drawn over their fans (one object, sorted by its
  centre); in MAME the fan comes between two posts. The passes by class (ship, shots,
  ground, air, enemy shots, explosions) are replaced by the original's lists: all the
  objects of $1D8 by height, then the decor, then $1DC (bombs W and F, bonus scores).
- dl_add / dl_put / dl_flush (vp.s): entries (command list, anchor, key = line of the
  anchor in 1/16 px) in 112 buckets of 4 px, sorted chains; equal keys in the order added.
- Compound frames in the STG files: SET_PARTS ($7FFE), count, (dy, list) per part; one
  entry each (draw_set, outside the list, draws them in order).
- Explosions only have a position in pixels: key = line x 16 + 8.
- Cost: 0 to 5 % of a picture (1 ms at most in the scenes measured).

## 2026-11-23: mirrored frames, a smooth launch

- `frame_tiles`: the frames flipped by their own attribute kept the anchor of the normal
  frame (the title ship jumped by 16 px at each half turn), the flipped parts were 2 px
  off: all mirrored around the anchor now (FLIP_OFS). 30 graphics have such frames.
- Launch: it ran at 6-10 images/s at full speed and 25 % too long: the floor engine built
  14 cells x 16 shifts per tick. The clouds repeat every 32 x 16 cells, the size of the
  ring buffers: built once (`launch_fill`, 6 cells per image during the wait, hidden by the
  base; half of them copied from the others), nothing while scrolling.
- The base (96 tiles, 96 opaque + 39 masked pairs of neighbours): the pairs in their 16
  shifts (435 KB in front_buf, 0.4 s at the start of the launch), copied as aligned
  opaque cells (`draw_base`); the clouds are not drawn while it hides them all.
- Positions shown between the last two original frames (`launch_lerp`): 16 px per frame at
  59 Hz shown at 50 Hz made a double step one image in five.
- Result (Hatari, 16 MHz): 50 images/s from the start of the motion (118 -> 288 images in
  the sequence), its duration the original's. Test variant: `LAUNCHTEST`.

## 2026-11-23: a "bring your own ROM" release

- The tables of the original assembled into the program until now (animations, missile
  frames, script lengths, scores, stick table...) are in VP.DAT, copied into the bss at
  the start (`vptab.i`); VP_ID (CRC32 of the generated constants) is their first long: the
  program refuses the data made for another version. Audit of VP.PRG: nothing at 32
  bytes; at 12-16, four code idioms and "TOP RANKING".
- Data in `DATA\` (the kit's rule). Buffers: room for the decompression in place
  (LZB_MARGIN) instead of the size of our compressor's output, so that the layout does not
  depend on the compressor.
- `scripts/release.sh`: the archive. The audit needs the program ROM byte-swapped too (the
  earlier audits only had the files as they are in the set).

## 2026-11-23: the converter in C, on the Falcon and on PCs

- `src/conv/conv.c`: the C twin of `make_vp.py`, one source for INSTALL.PRG (gcc 4.6.4
  m68k-atari-mint, no C library: `plat_tos.c`) and vpconv (Mac, Windows, Linux: `plat_pc.c`);
  checked on the Mac with the address and undefined behaviour sanitizers, the nine files
  identical to the byte (`scripts/conv_test.sh`). A recipe run by a 68030 engine (Beast's
  method) was not needed: the C code decides by itself what comes from the ROMs.
- Integers only, so the reference changed: the palettes' centres are still found by
  `make_vp.py` (k-means), their entry and an 8-bit weight per colour are the recipe
  (`recipe.h`, ours, in the converter), the colours are read in the ROM and their weighted
  means computed in integers (one Videl step of difference at most). The collision boxes of
  kind_table, no longer used, are 0 (they needed the simulation of the paths). The ending has no
  checkpoint list (null pointer).
- The zip (deflate) read on the Falcon (`zip.c`): the ROMs by size and CRC32 of its directory,
  then the CRC32 of what was unpacked; or the files of the set.
- On the Falcon the files are stored, not compressed ("LZB0", `lzb.i`): 26 MB instead of 10,
  the loading reads more and unpacks nothing. VP.DAT last: no game before the end.
- Time (Hatari, 16 MHz): 3 min 40 s from the zip (3 min 58 s on an IDE FAT16 image), 2 min 22 s from
  the files; memory 11 MB at most. PC: 1 s, the build's files to the byte.

## 2026-11-23: one program to run

- `VP.PRG` checks `DATA\VPID.DAT` (VP_ID, written last by every converter) before any video
  change (`pre_video`, the hook of `falcon.i`): missing or of another version, it runs
  INSTALL.PRG (Pexec, in user mode; command line G or V), checks again and goes on with the
  game; else back to the desktop (the installer says why), or a message when INSTALL.PRG is not
  there.
- Checked under Hatari: first start up to the game (with the sound: the memory is all given
  back), next starts at once, quit, no zip, no INSTALL.PRG, data of another version, and on a
  FAT16 image (`scripts/conv_fat.sh`).

## 2026-11-24: the parts sorted far away, the palettes of stages 1, 3 and 5

- The parts with a very large dy were skipped (seen on the turning panels: a black half). Kept,
  in `make_vp.py` and `conv.c`.
- Their colours changed the palette choice of stages 1, 3 and 5 (the k-means has one random start):
  there, the best of 100 starts (`KMEANS_TRIES`: the perceived errors of the floor and of each set of
  graphics, the worst sets counted again). Not in the other stages, where it lost some colours
  (the fish of stage 2, the bird of stage 6): their palettes are the same as before.
- `DATA_VERSION` (in VP_ID): to change with the contents of the data files, so that VP.PRG makes
  the player's again.

## 2026-11-28: the DSP loaded by Dsp_ExecBoot; the attract's sound; palette at the VBL

- Real Falcon: quitting and starting again locked or reset the machine. `Dsp_ExecProg` assumes
  the TOS loader in the DSP, but our program still runs there after the exit. `snd_init` now
  resets the DSP with `Dsp_ExecBoot` of `src/loader.a56` (copied to P:$7F00, takes the blocks of
  Dsp_ExecProg's binary, P, X and Y, then type 3: P:0), as beast, tempest and wingcommander do.
  Hatari did not show the lock (6 starts in a row under TOS 4.04, before and after); test variant
  `-DQUITTEST=n` (quits after n ticks) for such loops.
- The attract plays with its sound (MVS demo sound on, MAME's default): the song $21 with the
  Sammy intro (below), the title silent.
- `fade_to` prepares the palette, the VBL routine `pal_vbl` writes it at the first VBL after the
  picture's screen change (real Falcon: written mid-frame before, a band of the next picture's
  colours at the end of the launch, lines on the floor during the fade-in of stage 1).

## 2026-11-28: the Sammy intro

- `src/sammy.i`: the original's logic (`$11FE`, docs/intro.md) on its own work area, checked frame
  by frame against MAME's RAM; its tables ($1400-$1C7F) and tiles 1-$24 in VP.DAT (`sm_rom`,
  `sm_tiles`, make_vp.py and conv.c).
- Drawing: the logo pre-shifted at the start (`sm_build`: 16 shifts x 128 rows x 11 groups of 6
  planes, 290 KB with Mxalloc after the sound's memory; none: no intro), one x per row from the
  line table (the original's line interrupt), rows 30-175 rewritten each frame; the dots plotted
  pre-built for each shrink (MAME's pattern of kept pixels, both ways) and drawn as masked words.
  Drawing: 8 ms under Hatari at 16 MHz (`-DSMFREEZE=n -DSMBENCH=1`: 50 drawings timed); the palette
  made again only when its colours change.
- One original frame per 50 Hz tick (not the 59.18 Hz ratio of the game): with it, a double step
  of the waves one tick in five looked like missed frames (real Falcon, 2026-11-28). The intro
  lasts 11.5 s instead of 9.7 s.
- Palette: the title's, the intro's 45 colours on the entries the CREDIT glyphs do not use.
- When: the attract starts with it one cycle in three (`sm_cycle` = the original's $100092, + 1
  after each TOP RANKING), so at power on and after a game over on that cycle; not with a credit.
  A coin during it: the start screen. Its song ($21) with it; the title silent (`title_show`).
- Test variant `-DSMFREEZE=n`: the intro stops at its frame n.

## 2026-11-28: the launch's boost

- The boost trail was drawn at v = its animation frame - $90 (`anim_step` changes d1, the ship's
  v), far down-left of the ship: now ship v - $90 as the original ($92EE), checked against MAME.

## 2026-11-29: the joysticks' state asked of the IKBD (kit fix, from Dangerous Racing)

- The IKBD's joystick events only tell changes; when `ikbd_irq` sees an ACIA overrun it drops the
  packet in progress, so a lost "back to centre" left a direction in `joy1` until the next joystick
  event (Dangerous Racing's testers, real Falcon, TOS 4.04: the title's menu moved by itself, the
  arrows did nothing until a joystick fire). Here a held direction would make the ship drift, and on
  the name entry it masks the presses (`ne_keys`: a new press only after a release), up / down dead.
- `src/ikbd.i` is the kit's new one (it was the old template to the byte): `$fd` parsed (the answer
  to `$16`: joy0, joy1), `ikbd_lost` set by the overrun branch, `ikbd_resync` (Ikbdws `$16`, keeps
  d0-d2/a0-a2) and `ikbd_check` (called by `controls_read`: every control of the game goes through
  it, `vp_controls` included; nothing else reads `joy1` / `joy_all`).
- `ikbd_resync` after `install_ikbd` (vp.s), in `title_begin` (intro.i: at the start, after a game
  over, after TOP RANKING) and in `name_begin` (ranking.i). Not in the game's loop (`ikbd_check`
  only).
- Checked under Hatari: VP.PRG at 400, 900, 1400 (title), 1900 (TOP RANKING) VBLs the same to the
  pixel as a build with the old `ikbd.i` (RGB; title also VGA, TT, fast RAM); keyhold: a coin then
  Return (start screen, launch), the name entry (`-DNAMETEST -DSCORETEST=60000`) A -> B -> C by
  the down arrow. Throwaway build, `joy1` set to right just before `name_begin`'s request: with it the
  letter follows the presses as in the normal build; without it, it stays on A (Hatari answers `$16`).
  Keys lost in an overrun are not asked again (the IKBD cannot tell them).
- Not checked: the real machine (F4).

## 2026-11-29: a 4-plane mode (study)

- To see the worst case of fewer planes on a stock Falcon. `make p4`: the data with 4 planes
  (`VP_HUD_RESERVED=0`: 15 colours per stage, `VP_DATA_DIR`/`VP_HD_DIR`: build/data4, emu/hd4/DATA),
  the program build/VP4.PRG (`-I build/data4 -I build/data`). The C converter does not make them.
- The engine follows VP_NPLANES (4 or 6): floor and front layer groups (VP_NPLANES*2 bytes),
  `GROUP_CLR` / `GROUP_CPY`, the floor copy (4 groups a movem in 4 planes), the launch's base, the
  HUD and overlay glyphs, the title and game over backgrounds. The 6-plane program is the same to
  the byte (checked after each step).
- The HUD band: its own palette (`hud_pal`, the 15 commonest colours of the HUD's glyphs) written
  by Timer B at its first line (`src/hudras.i`), the play area's 16 entries given back after its last
  line and at each VBL (from `pal_q`); not on the title, start and ranking screens (their band has
  the title's glyphs), not on the TT. Hatari counts both events but draws with one palette.
- The Sammy intro as in the 6-plane version (its own 6-plane drawing, the same speed; its 45
  colours in the title palette's entries up to 62; no HUD raster during it, planes 4 and 5 cleared at
  its end). The title and the launch merge their colours down to 15 (as the stages). The game over
  scene keeps its 6-plane picture (a still picture: no time to
  save; `VP_GO_NPLANES`, `draw_tiles6`, the DRAW_TILES macro assembled for 6 planes too); planes 4
  and 5 of the three screens cleared at its end (`go_clear45`). `-DSCENETEST`: the scene at once.
- Hatari (tick 3500): draw 21.3 ms per image instead of 29.0, 26.8 images/s instead of 18.5.
- The 15 colours of a stage (`make_vp.py`, frozen captures against the 6-plane version):
  - 3 fixed entries for the ship and the shots (PAL_FIXED, the same in every stage), 2 for the
    other sprites, the floor the rest, the saturated colours weighed more (PAL_CHROMA): the ship's
    blue had gone violet, red cores orange. The launch area: its own weighted k-means (lab_reduce),
    the HUD's colours out of it (HUD raster).
  - The k-means in CIELAB + 4 x OKLab's a, b (`pal_space`, PAL_OKLAB = 2, PAL_OK_MIX): in CIELAB
    blue and violet have nearly one hue (306 and 312 degrees), their centres went violet (stage 1's
    stripes and robots, stage 3's worms). OKLab alone (264 and 294 degrees) kept the blues but made
    the browns pink and lost stage 1's greens; a weight of 2 lost the greens, 6 flattened stage 3's
    grass, 8 brought the violet back. Left: stage 3's blue pit stays violet. The fixed entries are
    still chosen in CIELAB (in OKLab their red went dark).
- Palettes per section of a stage, tried (`VP_PAL_SECTIONS=4`, `VP_SEC_FORCE=n`; off by default,
  `sec_check` in vp.s only with VP_SECTIONS): the floor is built cell by cell as it comes into view,
  so an entry may change only where no cell seen before and after uses it; a copy of the tile bank
  per section did not fit (1.4 to 2.3 MB each), so the sets seen anywhere keep to the fixed and
  constant entries, a kind seen in one part only gets that part's entries too; the entries change
  one by one 240 px apart. Measured: no gain over one palette (stage 3: 1 %, stage 1: worse), seams
  where the cells' mappings change. Kept as a study.

## 2026-11-30: death paths and the debris of the objects
- Death paths (path opcode $30, docs/analysis.md "Explosions"), in both modes: `E_DEATH`; at the
  kill, `destroy_part` gives the part its death path instead of removing it (`VF_DYING`: no more
  hits nor contact, `obj_hit`), counted at its removal (op $31; a part with op $31: `remove_part`).
  Brought: the craters of the turrets, the ruins of the hangars, the items dropped by the last
  saucer of a formation, the crab's leftovers ($42, then $25), the bosses' parts dying in steps.
  New types in the stages (`DEATH_TYPES`: $42, $25 in stages 2 and 5; `DEATH_DECOR`: the crater
  $3F in stages 1 and 4, 6 planes and more only), in `conv.c`'s lists too.
- The debris (`VP_DEBRIS`: 6 planes and more; the 4-plane mode keeps the one 12-frame explosion
  fixed on the screen, for its speed): the original's table `$20008` and animations read in the
  ROM copy at run time, the 32 explosion objects of `$E976` (`debris_pool`, `debris_frame` once
  per original frame, `debris_place`, `debris_draw`): their own graphics ($37, $21, $4D added to
  the common sets: `EXPL37`, `EXPL21`, `EXPL4D`), the sequences of several explosions (cog rings,
  hangars, bosses), moving with the floor; a sound per explosion. In the frozen game (ship lost)
  they keep animating. The largest stage file grows to 3.90 MB (`CONV_BLOB`).
- Test variant `VPK.PRG` (`-DSTICKTEST -DINVULN -DKILLTEST=260`): VPS where every object with hit
  points is destroyed left of column 260 (death paths and debris of each kind; stage 1: turrets
  near VBL 1880 and 3700, hangars 3700, cog rings 5000, the boss 7650 then STAGE 1 CLEAR).


## 2026-11-30: the game made for the machine (VP.PRG, VP4.PRG, VP6.PRG)

- The owner's choice: the stock Falcon plays the 4-plane game, the accelerated machines the 6-plane one
  (with the debris). The engine is assembled for its plane count (VP_NPLANES), so there are two games:
  `VP6.PRG` (6 planes, DATA\) and `VP4.PRG` (4 planes, its files in DATA\P4\: VP.DAT, STGn.DAT,
  VPID.DAT; the sound files of DATA\ shared). `VP.PRG` (src/vpboot.s, 400 bytes) starts one of them and
  passes its command line on: VP6.PRG with a 68040 / 68060 (cookie `_CPU`), on a TT (`_MCH`: its
  4-plane HUD would have no raster there), or with 1 MB of fast RAM or more (Mxalloc mode 1: CT2,
  Centurbo 2...); else VP4.PRG. A Falcon sped up without fast RAM: VP4.PRG. The player can run either
  game himself. (A launcher rather than the 6-plane program starting the other: it stays resident
  while the game runs, and the ST-RAM is what the stock Falcon lacks.)
- The converter in C makes the 4-plane files too (`conv_all(planes)`: the plane count of the tiles,
  floor, images and glyphs, 15 colours, the HUD glyphs and `hud_pal` from the band's own palette
  (`hud_raster`), the title merged down to 15, the launch area from a recipe, no debris sets nor crater
  types), the same to the byte as make_vp.py (`scripts/conv_test.sh`: both modes). The two palettes of
  the 4-plane mode that were computed in floats now have integer recipes too (`recipe4.h`): the launch
  area's (`lab_reduce`: weights 1-255 per centre, as the stages') and the ship's and shots' fixed
  centres (`fix_recipe`); the files did not change by a byte (the Videl's 6 bits).
- INSTALL.PRG makes one game's files: the game that runs it says which (command line `G`/`V`, then
  `4` for VP4.PRG); run by the player, those of the game VP.PRG starts on this machine (the same rule).
  A card moved to another kind of machine: the other game finds no files and runs INSTALL.PRG again.
  Disk room asked: 20 MB (4 planes, sounds included), 27 MB (6 planes). The PC converters make both
  (DATA, DATA/P4; 14 MB compressed).
- Build: `make` makes the three programs and both data sets (emu/hd/DATA, emu/hd/DATA/P4; emu/hd4 is
  gone). The test variants (build/tests) are 6-plane programs; the kit's VIEWPT4 folder has the 4-plane
  ones (`P4=1 scripts/kit-test.sh`). Both kit folders hold the three programs and both data sets.
- Checked (Hatari): the launcher's choice at 16 MHz (VP4), 32 MHz + fast RAM (VP6), 68060 (VP6), TT (VP6);
  `scripts/conv_fat.sh` (a FAT16 image, VP.PRG in AUTO, no data): on a stock Falcon VP4.PRG runs
  INSTALL.PRG, which makes DATA\P4 and the sounds only (3 min 44 s), the same as the build's, then the
  game; `ACCEL=1` the same with VP6.PRG and DATA.

## 2026-12-05: the 4-plane HUD's colours; the hardware screen

- The screen of the machine, as in our other Falcon games (`src/hardware.i`, from Lost In Fractal
  Time's): VP.PRG shows it before it starts the game, in TOS text (any desktop resolution): machine,
  processor, TOS, monitor, ST-RAM, fast RAM, DSP (the sound), the game it chose (VP4.PRG, 16 colours /
  VP6.PRG, 64 colours) and the version (0.9.2: `release.sh` checks it against its argument); 3 s or
  a key. A machine that does not fit (not a Falcon030 or TT030, a monochrome monitor, less than 14 MB
  of ST-RAM + fast RAM): what it needs, a key, back to the desktop. VP4.PRG or VP6.PRG run by
  themselves: no screen. `release-check.sh` adds 170 VBLs to its key presses for it.
- The 4-plane HUD (real Falcon, 2026-12-05): the labels dark grey, the digits white, as under Hatari,
  which hid it (one palette per frame: the band was expected in the play area's colours there). The
  raster was right; the band's background was VP_HUD_BG (16, the reserved entry of the 6-plane
  palettes): plane 4 set under glyphs drawn in 4 planes, their pixels 16 + n, outside the 16 entries of
  hud_pal (17, the HUD's white, by chance white). Now the background is entry 0 of hud_pal (black).
  Check under Hatari: hud_pal written to the whole frame (a test build) shows the band in its colours.
- Then (real Falcon, 0.9.2): the colours right, but noise on the band's first and last lines: the
  Videl's palette written while it shows. Our handler's fault, not a limit of the Falcon: after the
  end of the line it read 16 longs from memory and wrote them one by one, too long for the line's
  blanking (Tempest 2000's rasters, clean in RGB on the real Falcon: at most 8 entries a line, read
  into registers before the wait, written by movem; VGA, 32 us a line, a far shorter blanking: its
  rasters still show dashes there); and the play area's palette went back at once after the band's
  last line, on a line still shown (it belonged in the VBL). Not needed here anyway, so no raster
  any more: the screen is in 8 bits, 256 entries, the 4-plane game uses 0-15 (the game over scene
  and the Sammy intro up to 63), so the band has entries of its own, 64-79 (HR_BASE): its background
  sets plane 6, the glyphs' 4 planes over it; `fade_to` adds hud_pal (faded) at 64, `set_palette`
  too; the title and Sammy bands clear plane 6. `src/hudras.i` (Timer B) removed. No palette is
  written during the frame, and Hatari shows the band in its colours too.

## 2026-12-17: INSTALL.PRG on a 68060; the floor at the left edge (a CT60 tester, 0.9.3)

- INSTALL.PRG stopped in the middle on a 68060 (exception 61, unimplemented integer instruction; reproduced
  under Hatari, CPULEVEL=6): gcc with `-m68030` divides by a constant with the 64-bit `mulu.l`, which the
  68060 does not have (about 225 in conv.c). No VPID.DAT, so no 6-plane game there; a conversion made by a 68030 or
  a PC was right. Now `-m68020-60`, and `conv-build.sh` refuses an object with a 64-bit `mul` / `div`.
  `ACCEL=60 scripts/conv_fat.sh`: the first start on a 68060, the files the build's to the byte. The data files do
  not change (VP_ID the same).
- The floor: `layer_update` kept a column ahead on the right and a row at the top, none on the left: the
  camera swinging back to the left (the ship against a side) showed a column of cells not built yet, 28 to
  67 images out of 1600 of a scripted stick. One column ahead on the left too, and 5 cells a tick at most (4 in
  4 planes) instead of 3: none left in 6 planes (five stick scripts, stage 1). Same frozen images as before elsewhere.
- Not found: the crash at 90 MHz (fine at 80). Every word sent to the DSP waits for its transmit flag.

## 2026-12-17: 60 Hz (asked by the CT60 tester)

- 59.185 original frames a second on 50 Hz ticks: one tick in five moves by two frames, a jerk. `tick60` (`tick_rate`,
  vp.s): one tick per 60 Hz VBL and one original frame per tick, so 1.4 % faster than the original (keeping 59.185
  would repeat an image every 1.2 s). Most of the logic already counted original frames; the rest
  (the waves' `stage_tick`, `invuln`, the explosions' timers) goes on when `tick_50` is set (50 in 59.185). No change of
  the data files.
- When: a display measured at 60 Hz and a 68040 / 68060 (VGA), or `want_60` (RGB / TV: the mode without its PAL
  bit). Not by itself on a 68030 (20 % more ticks to compute), never on a TT. Another rate: the 200 Hz counter as before.
- The choice: VP.PRG's screen of the machine, keys 5 / 6 by scan code (a French keyboard has no "6" without Shift),
  VP6.PRG in RGB / TV only; kept in VP.CFG, given to VP6.PRG as the command line "6".
- Measured (Hatari, 68030 32 MHz + fast RAM, TOS 4.04, stage 1, 1500 original frames from stage tick 200): 50 Hz:
  233 double steps out of 1267 images, 25.32 s; 60 Hz RGB and VGA: none out of 1500, 24.98 s; the same waves,
  stage tick and camera at the end. Back on the desktop: its 50 Hz mode. EmuTOS 1.4 ignores the missing PAL bit (stays
  at 50 Hz: measured, the game at 50 Hz ticks).
- To check on a real machine: hardware-tests.md B5.

## 2026-12-17: 240 lines in the 6-plane game (asked by the CT60 tester)

- VP6: the 224 lines of the original (no crop: VP_Y_CROP 0, VP_PLAY_H 224) and the HUD band below them, 240 lines.
  VP4 (stock Falcon) keeps 184 + 16: 22 % more pixels are not for it; its data files are unchanged (VP_ID 26CA437F).
  6 planes: VP_ID 0E3FC988 (the title and game over pictures have 224 lines): VP6 runs INSTALL.PRG again.
- The player's camera box is the original's again (-$100; it was raised for the HUD band at 184 lines).
- RGB: the 200-line mode with VDB / VDE opened by 20 lines on each side (`rgb_lines`), the values of the TOS's
  overscan modes; at 60 Hz two lines higher (the TOS's end in the vertical blank). VGA and TT: their 480 lines
  full, no margin left.
- Floor ring: 15 rows can show out of the ring's 16, so the row built ahead is above or below, the nearer
  (`layer_update`; 32 rows would have cost 4 MB). Images with holes, 1600 each, extreme stick scripts, stages 1
  and 6, 50 and 60 Hz: 5 cells a tick left 1 to 7 in three runs, 6 cells none (9 runs, stage 1).
- Cost (Hatari, 68030 32 MHz + fast RAM, stage 1): draw 5.2 -> 6.6 ms an image, still 50 images/s.
- To check on a real machine: hardware-tests.md B6.

## 2026-12-17: the demos of the attract (asked by the CT60 tester)

- After 300 frames of the title, the original plays a demo ($2970): stages 1, 2, 3 in turn ($100092 = `sm_cycle`),
  from restart points 1, 0, 2, for 1604 / 904 / 857 frames, with the controls recorded in its ROM ($16000-$1640F:
  the lengths, then words (controls, frames) taken by player 1 and player 2 in turn from one stream, `$B676`), the
  title's logo and texts over the game; then a fade, 60 frames of black, TOP RANKING. Ours the same (`attract.i`):
  the game itself runs (`demo_on`) with the recorded controls, one byte per original frame (`demo_in`: those of
  the tick; the roll and the player's motion read them frame by frame). No score, no extra life, no READY, no
  stage music; the effects heard (the MVS "demo sound", as the title). A coin: black, then the start screen.
- Data: the ROM's demo area and the stage table `$281E` in VP.DAT (`demo_rom`, `demo_stages`); the title's glyphs
  and logo added to the overlay glyphs of each stage (in its palette; the logo made into masked groups of 16
  pixels at the start of a demo, `logo_build`). Both converters; DATA_VERSION 4 (VP_ID AE3829E5, 4 planes 2F9E7646):
  each game runs INSTALL.PRG again.
- Checked against MAME per tick (`-DDEMOLOG`: DEMOn.LOG, `tools-py/demo_compare.py`): the ship's v, u, the camera
  and the lateral camera are the original's to the 1/16 pixel for all of the demos of stages 1 and 3, at 50 Hz
  and 60 Hz ticks. Stage 2: the same up to its frame 818, where the original's ship is destroyed (ours: 822, the
  hit test every other frame of a 50 Hz tick); then, as there, the scroll goes on without it to the end. VP4: its
  camera box (raised for the 184 lines) moves the ship by up to 24 px in places, no hit.
- Found by the comparison, in the game too: the path test $17 (a6+$5B30) is what the player has (options, shield,
  bomb types); it was always false. The capsules use it: those whose item the player already has fly away (stage 1
  at 1768 with three bombs: it stayed on the floor, the demo's ship crashed into it).
- Black between the title and a demo (15 frames, then the stage loaded: 0.3 s for stage 1, 1.2 s for 2 and 3 at
  16 MHz under Hatari, plus the disk), the demo fades in over its frames 8-16; no picture shown in the colours of
  the other one. The original goes from the title to the demo at once.
- VP4: the logo in the stage's 16 colours (the nearest ones): some grey tones turn to the stage's.

## 2026-12-18: an NTSC desktop stays at 60 Hz (tester)
- Before: the game always put the PAL bit back (`set_pal_mode`), so a player with an NTSC desktop (a 60 Hz
  monitor or TV) was switched to 50 Hz.
- Now, on a Falcon with RGB / TV: VP.PRG's default (no VP.CFG) is the desktop's rate (VsetMode(-1) without
  the PAL bit: 60 Hz) and the choice goes to the game as "5" or "6". The game, run alone or with neither, keeps
  the desktop's 60 Hz (falcon.i `desk_60`): VP6 with `tick60` (one original frame a picture), VP4 with 50 Hz
  ticks on the 60 Hz VBLs (`vbl_60`, as in VGA: one VBL in six skipped). "5" (`want_50`) forces 50 Hz.
- Checked under Hatari, TOS 4.04, an NVRAM without the PAL bit: 16 MHz VP4 and 32 MHz + fast RAM VP6 at 60 Hz
  (the screen of the machine: VIDEO 60 HZ); VP.CFG "5": 50 Hz; a PAL desktop: 50 Hz as before. VP4 at 60 Hz:
  INSERT COIN blinks every 0.54 s, as at 50 Hz (the logic's speed kept).

## 2026-12-19: the data cache pushed after clearing the screen (real CT60)
- Real CT60 (68060, TOS 4.04), 0.9.5, VP6 in RGB: a band of garbage at the bottom of the screen from the
  mode change to the intro's first picture. The screen is cleared by `alloc_margin`, but with ST-RAM in
  copyback the last 8 KB of zeros (the 68060's data cache, ~25 lines of 320) stayed in the cache: the Videl
  showed the old memory there until the game drew over it. Hatari does not emulate the cache.
- `alloc_margin` and `clear_margins` call `flush_caches` after their clear.
- 0.9.6 on the real CT60: the band still there. Under Hatari not reproduced, with EmuTOS or TOS 4.04, even
  with the free ST-RAM filled with a pattern first (`-DDIRTY_ST`). Its look (the same picture from the
  mode change to the first image, the desktop's palette then the game's: old memory, the HUD of an earlier
  run) points to lines 200-239 not read from the cleared screen: the CT60's TOS 4.04 (2019) may keep its
  own screen address in `VsetScreen(.., 3, mode)`, clearing only 200 lines. `screen_settle` (falcon.i,
  after the mode change): the screen cleared again, the cache pushed, `Setscreen(-1, screen, -1, -1)` and
  the Videl's base written at the start of a VBL. Kit variant VPVID.PRG (`-DVIDDIAG`): VIDDIAG.TXT at
  the exit, the video state before and after `screen_settle` (Hatari: screen = Physbase = Videl base,
  VDB/VDE $57/$237, VWRAP $A0, offset 0, mode $23, lines 200-239 zero).
- Confirmed on the real CT60 (KIT 2026-12-19 16:21): the band is gone with `screen_settle`.
- VIDDIAG.TXT of the real CT60 (VPVID.PRG, RGB): before `screen_settle` screen $0AB200, Physbase and the
  Videl's base $DE8500 (the TOS's own screen, top of ST-RAM), VDB/VDE $57/$237, VWRAP $A0, offset 0, mode
  $23, our lines 200-239 zero; after: all three $0AB200. So the CT60's TOS 4.04 (2019) ignores the
  addresses of `VsetScreen(log, phys, 3, mode)` and shows its own screen, cleared on 200 lines only:
  the cause, not the cache. Always give the address again after a mode change (`screen_settle`).

## 2026-12-21: hit flash, the floor's second layer over the sprites, the enemy shots' boxes (tester)
- Hit flash: an enemy hit but not destroyed is drawn white (`E_FLASH` = 3 original frames, `$CEBA`;
  `dl_enemy` -> `DL_WHITE` -> `draw_white`: its tiles' masks in the planes of the brightest entry of
  the game palette, `wh_bank`). The pictures do not follow the original frames one to one, so the
  white alternates per picture while the flash lasts (or a hit came since the last picture,
  `E_FBITS`): at 50 / 60 pictures a second the original's white, own, white, own.
- Stages 1-4 (config 2): the floor's layer 1 is over the objects (sprites from $EB). Both
  converters write its masked cells as the FRONT map (as area 6) and FRONT_OVER; the floor keeps
  both layers. The front layer is drawn again after pass 4 (`draw_front_over`), only in the groups
  of the 16-line bands where tiles were drawn (`front_dirty`, set by DRAW_TILES): +0.1 ms a picture
  at the stage starts (the whole layer, as `draw_front`: +2.6 ms in 4 planes, +4 ms in 6 planes at
  16 MHz). `-DNOFRONTOVER`: without that layer (bench).
- Enemy shots: each type's graphic boxes per frame field (SHOTBOX: nfr.w, 0.w, the lists, both
  converters), kept in the shot (`E_BOXT`); `eshot_block` tests the boxes of the frame shown (none:
  no hit). Before, a fixed 16 x 16 box at the shot's origin: the beams went through the ship, the
  charging ones hit. DATA_VERSION 5: every game runs INSTALL.PRG again.
- The attract's demos against MAME (`-DDEMOLOG`): stage 1 the same; stage 2 ship lost at 819 (the
  original 818); stage 3: the port's ship is hit by an enemy shot ($37) at its frame 450, the
  original's not, then they part. The same with 0.9.7 and with 9606c38 (which noted stage 3 the
  same): not caused by these changes, to look into (an object or shot that differs before).

## 2026-12-23: objects that could not be hit, the host port on a 68060 (tester)
- The alternate hit tests (`$CDF6`, `hit_toggle`: an object is tested every other frame) start each
  original frame from `$5AAF`, which flips every frame (`$CD2A`). The port never reset it: with an even
  count of objects through obj_hit, each one kept the same parity tick after tick, and an object on the
  wrong one was never hit (the boss 1 eye "locked", invincible). Now `hit_tnext`, flipped once per
  original frame (not with two frames in a tick: each object runs both in a row, one tested). The
  attract's stage 3 demo is now the same as MAME's to the end (it parted at frame 450).
- The stage 2 sea serpent (type $17, a chain: head state 4 and 7 segments, 224 hit points each):
  run_chain marks its first frame with E_SUB = 1 on the head, and obj_hit skipped any object with
  E_SUB set (meant for items): the head was never tested. obj_hit now skips only E_SUB >= ITEM_HELD
  (items: 8, $C, $10). Scripted stage 2 run: head tested 403 times, hit 19 (before: 0).
- 4 planes "less precise": no hit difference found in the logic beyond the camera box (PL_BOX_Y0,
  raised for 184 lines: the ship's course differs a little); both fixes above apply to it too.
- Host port (`HI_SETTLE`, snd.i): on a CT60 at 80-90 MHz the game could freeze, never with the DSP
  overclocked to 50 MHz (tester). The DSP's host interface takes a write or a read in DSP cycles: a
  68060 could test TXDE / RXDF again before, write a word over the one not taken or read one twice,
  and the frame protocol lost its step. With a 68040 / 68060 (`snd_hi_wait`), after each access: nop
  (the write done on the bus), two reads of the ISR, then the flags. Not reproducible under Hatari
  (sound checked the same there in 68060 and 68030); to confirm on the real CT60.
- The demo comparison (`-DDEMOLOG`) also logs the enemy shots. Stage 2 demo (still parts at 819):
  an enemy (type $3E) arrives 3 frames later than in MAME, so its shot does: a spawn timing, not hits.
- Test switches: `-DHITCOUNT` (per kind 0-15: hit tests at $380.w, hits at $3A0.w), `-DSTICKSIDE=4|8`
  (with STICKTEST: the ship goes to that side and stays).
