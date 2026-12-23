#!/usr/bin/env python3
"""The attract's demos against the original: the ship per tick (DEMOn.LOG, -DDEMOLOG: src/attract.i)
and per original frame in MAME (tools-py/demo_mame.lua: a text file: lines "F frame demo count inp XX v V u U ... cam C lat L").
Usage: demo_compare.py MAME.TXT DEMO0.LOG [DEMO1.LOG DEMO2.LOG]"""
import re
import struct
import sys

RS = 12 + 40 * 8 + 32 * 6  # a tick: the ship, 40 objects, 32 enemy shots (src/attract.i)

ref = {}
for line in open(sys.argv[1]):
    m = re.match(r"F (\d+) (\d) (\d+) inp \w+ v (-?\d+) u (-?\d+) .*cam (\d+) lat (-?\d+)", line)
    if m and int(m[1]) > 1600:
        ref.setdefault((int(m[2]), int(m[3])), tuple(int(x) for x in m.groups()[3:]))
for path in sys.argv[2:]:
    demo = int(path[-5])
    b = open(path, "rb").read()
    n = bad = 0
    worst, first, hits = (0, 0), None, 0
    for o in range(0, len(b) - RS + 1, RS):
        t, v, u, cam, lat, hits = struct.unpack_from(">HhhHhH", b, o)
        r = ref.get((demo, t))
        if not r:
            continue
        n += 1
        d = max(abs(v - r[0]), abs(u - r[1]), abs(cam - r[2]), abs(lat - r[3]))
        if d:
            bad += 1
            first = first or (t, (v, u, cam, lat), r)
        worst = max(worst, (d, t))
    print(f"demo {demo}: {n} ticks, {bad} different, first {first}, worst {worst} (1/16 pixel), hits {hits}")
