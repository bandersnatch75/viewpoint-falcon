#!/usr/bin/env python3
"""Time per routine on the real machine, from PROF.DAT (a -DPROFILE variant: Timer A samples the
interrupted PC, 16-byte buckets of the text; src/vp.s prof_irq).

Usage: prof_real.py PROF.DAT PROG.PRG [N]
PROG.PRG: the same variant assembled WITH its symbols (the kit's has none: same code, same
addresses); its text symbols give the routines (a bucket goes to the symbol at its start).
"""
import struct
import sys
import bisect

sys.path.insert(0, __import__("os").path.dirname(__file__))
from prof_sum import prg_symbols

GROUPS = [                  # (name, prefixes of the routines)
    ("drawing", ("draw", "dl_", "hud_", "c2p", "floor_vi", "floor_fr", "sm_draw", "sm_dot")),  # (8 characters)
    ("sound", ("snd", "ym_", "z_", "sndq")),
    ("logic", ("logic", "vm_", "obj_", "hit_", "box_", "floor_", "front_", "spawn", "kill", "shots",
               "player", "weapons", "missile", "eshot", "decor", "anim", "item", "layer", "cam_",
               "solid", "bomb", "expl", "run_parts", "section", "stage")),
]


def main():
    dat, prg = sys.argv[1], sys.argv[2]
    top = int(sys.argv[3]) if len(sys.argv) > 3 else 40
    d = open(dat, "rb").read()
    magic, base, nb, bsize, other = struct.unpack_from(">4sIIII", d, 0)
    assert magic == b"PROF", magic
    hist = struct.unpack_from(f">{nb}I", d, 20)
    syms, _ = prg_symbols(prg, 0)
    keys = [a for a, _ in syms]
    per = {}
    for i, n in enumerate(hist):
        if n:
            j = bisect.bisect_right(keys, i * bsize) - 1
            name = syms[j][1] if j >= 0 else "?"
            per[name] = per.get(name, 0) + n
    if other:
        per["[TOS, other memory]"] = other
    total = sum(per.values())
    print(f"{total} samples (text at ${base:x})")
    gsum = {}
    for k, v in per.items():
        g = next((gn for gn, pre in GROUPS if k.startswith(pre)), "other")
        gsum[g] = gsum.get(g, 0) + v
    for g, v in sorted(gsum.items(), key=lambda kv: -kv[1]):
        print(f"{100 * v / total:6.2f}%  {g}")
    print()
    for k, v in sorted(per.items(), key=lambda kv: -kv[1])[:top]:
        print(f"{100 * v / total:6.2f}%  {k}")


if __name__ == "__main__":
    main()
