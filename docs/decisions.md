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
