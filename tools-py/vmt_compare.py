#!/usr/bin/env python3
"""Compare the 68030 VM self-test (VMT.PRG -> emu/hd/VMT.OUT) with vp_paths.py.

Cases: build/data/vmt_cases.json (written by make_vp.py).  Per original frame
the Falcon writes v, u, vel_v, vel_u, frame field (1-based, 0 none) and the
first shot spawn word + 1 (0 none).  Prints the first difference of each case.

Usage: vmt_compare.py [VMT.OUT]
"""
import json
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vp_paths
import vp_waves

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def s16(w):
    w &= 0xFFFF
    return w - 0x10000 if w & 0x8000 else w


def expected(p, c, limits):
    o = vp_paths.make_object(p, c["type"], c["param"], (c["pv"], c["pu"]), (c["u"], c["v"]),
                             c["angle"], c["script"], limits, c["pos16"])
    rows = []
    for f in range(c["frames"]):
        o.frame = f
        n = len(o.events)
        vp_paths.frame_step(o, True)
        sp = [e for e in o.events[n:] if e[1] in ("spawn", "anim-spawn")]
        rows.append((s16(o.v), s16(o.u), s16(o.vel_v), s16(o.vel_u), o.shown_frame() + 1,
                     s16(sp[0][2][0] + 1) if sp else 0))
    return rows


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "emu", "hd", "VMT.OUT")
    cases = json.load(open(os.path.join(ROOT, "build", "data", "vmt_cases.json")))
    data = open(out, "rb").read()
    p = vp_waves.load_prom()
    import vp_camera
    limits = vp_camera.area_limits(p, cases[0].get("area", 1)) if cases else None
    pos, bad = 0, 0
    names = ("v", "u", "vel_v", "vel_u", "field", "spawn")
    for i, c in enumerate(cases):
        exp = expected(p, c, limits)
        for f, e in enumerate(exp):
            got = struct.unpack_from(">6h", data, pos + f * 12)
            if tuple(got) != e:
                diff = ", ".join(f"{n} {g} != {x}" for n, g, x in zip(names, got, e) if g != x)
                print(f"case {i} kind {c['kind']} type {c['type']:#04x}/{c['param']} player {c['pv']},{c['pu']}: "
                      f"frame {f}: {diff}")
                bad += 1
                break
        pos += c["frames"] * 12
    assert pos + 4 == len(data), f"{len(data)} bytes, {pos + 4} expected"
    t = struct.unpack_from(">I", data, pos)[0]
    n = sum(c["frames"] for c in cases)
    print(f"time: {t / 200:.2f} s for {n} object frames = {t / 200 * 16e6 / n:.0f} cycles "
          f"at 16 MHz per object frame (VM + record)")
    print(f"{len(cases)} cases, {sum(c['frames'] for c in cases)} frames: "
          f"{'all identical' if not bad else f'{bad} cases differ'}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
