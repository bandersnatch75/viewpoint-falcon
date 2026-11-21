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
- Still open: shot spawns (opcode 6 / `$F5`) reach `vm_spawn_shot`, which does nothing yet;
  formation flags and stage flags read as 0; difficulty fixed at 1.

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
