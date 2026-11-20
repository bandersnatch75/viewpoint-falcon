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
