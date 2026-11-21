#!/usr/bin/env python3
"""Player motion and lateral camera of Viewpoint (one player), per original frame.

Reference for src/vp.s, from the P-ROM routines (see docs/analysis.md, "Lateral
camera"):
- $8AA4: u += +$68 (0 in one-player games), +$64 = u at the frame start
- $95B2: stick -> (dv, du) from the table at $9602 (15 / 21 on diagonals)
- $979E: v += dv, world u = u + du + a6+$A1C clamped to the floor side limits of
  its row (a6+$A7E, filled from the area limit list), at most $40 per frame
- $98D2: v clamped to [$80, $1180]; u = world u - a6+$A1C
- $9AB0: camera follow: inside the screen box (x16 = u+v in [$300, $1100], y8 =
  (v-u)/2 in [-$100, $900]) the camera accumulator a6+$CE8 follows u (with the
  catch-up rules below); outside, the excess pushes the player back along u
  and moves the camera
- $9968: a6+$CE8 += +$68; $66AC: a6+$A1C = $CE8 / 2 (asr), objects get
  u += old $A1C - new $A1C (a6+$A0C) each frame

The edge slide of $964C (near the floor limits) is not modelled.

Usage: vp_camera.py cam.txt   compare with a MAME log (scratch Lua script cam.lua)
"""
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

# stick (up, down, left, right) -> (dv, du), from the tables at $95F2 / $9602
STICK = {"": (0, 0), "U": (15, -15), "D": (-15, 15), "L": (-15, -15), "R": (15, 15),
         "UL": (0, -21), "UR": (21, 0), "DL": (-21, 0), "DR": (0, 21)}
BOX_X = (0x300, 0x1100)             # x16 = u + v
BOX_Y = (-0x100, 0x900)             # y8 = (v - u) / 2
V_RANGE = (0x80, 0x1180)
LIMIT_STEP = 0x40


def s16(x):
    x &= 0xFFFF
    return x - 0x10000 if x & 0x8000 else x


def area_limits(p, area):
    """Floor side limits of an area: [(pos, lo, hi)] (list at area descriptor + 6)."""
    L = lambda a: struct.unpack_from(">I", p, a)[0]
    W = lambda a: struct.unpack_from(">H", p, a)[0]
    a = L(L(L(0x80000) + 4 * area) + 6)
    out = []
    while a and W(a) != 0xFFFF:
        if W(a) < 0xFF00:
            out.append((W(a), s16(W(a + 2)), s16(W(a + 4))))
        a += 6                          # ($FFxx: scroll commands, 3 words too)
    return out


def limits_at(limits, pos):
    """(lo, hi) of world u for the floor row at pos (rounded down to 8)."""
    pos &= ~7
    lo, hi = -0x4000, 0x3FFF
    for p, l, h in limits:
        if p <= pos:
            lo, hi = l, h
    return lo, hi


class Camera:
    def __init__(self, limits, v=1280, u=0, pos16=0):
        self.limits = limits
        self.v, self.u = v, u
        self.ce8 = 0
        self.a1c = 0
        self.pos16 = pos16          # a6+$A1A = 16 x scroll position

    def follow(self, p64):
        """$9AB0 (one player): returns +$68 and updates u."""
        v, u = self.v, self.u
        y8, x16 = s16(v - u) >> 1, s16(u + v)
        if BOX_Y[0] <= y8 <= BOX_Y[1] and BOX_X[0] <= x16 <= BOX_X[1]:
            d3 = u - p64
            if d3 == 0:
                return 0
            d2 = self.ce8 + d3
            if (d3 > 0 and u <= d2) or (d3 < 0 and u >= d2):
                return d2 - self.ce8
            d4 = u - d2
            if (d3 > 0 and d4 >= d3) or (d3 < 0 and d4 <= d3):
                d1 = 0
            else:
                d1 = d3 - d4
                d3 = d4
            d2 += 2 * d3
            self.u = d1 + p64
            return d2 - self.ce8
        ex_y = y8 - BOX_Y[0] if y8 < BOX_Y[0] else y8 - BOX_Y[1] if y8 > BOX_Y[1] else 0
        ex_x = x16 - BOX_X[0] if x16 < BOX_X[0] else x16 - BOX_X[1] if x16 > BOX_X[1] else 0
        d3 = ex_x - 2 * ex_y
        self.u = u - d3
        return d3 + u - p64

    def frame(self, stick):
        """One original frame; returns the object u shift (a6+$A0C)."""
        old = self.a1c                  # $66AC runs first: a6+$A1C from last frame's $CE8
        self.a1c = self.ce8 >> 1
        self.pos16 += 8
        p64 = self.u
        dv, du = STICK[stick]
        v = self.v + dv
        uw = self.u + du + self.a1c
        lo, hi = limits_at(self.limits, (v + self.pos16) >> 4)
        if uw < lo:
            uw = uw + LIMIT_STEP if lo - uw > LIMIT_STEP else lo
        elif uw > hi:
            uw = uw - LIMIT_STEP if uw - hi > LIMIT_STEP else hi
        self.v = max(V_RANGE[0], min(V_RANGE[1], v))
        self.u = uw - self.a1c
        self.ce8 += self.follow(p64)
        return old - self.a1c


def main():
    import vp_waves
    p = vp_waves.load_prom()
    lim = area_limits(p, 1)
    rows = []
    for line in open(sys.argv[1]):
        f = line.split()
        has_dir = not f[1][0].isalpha() or f[1] in ("v",)
        d = "" if f[1] == "v" else f[1]
        kv = dict(zip(f[2 if d else 1::2], map(int, f[3 if d else 2::2])))
        rows.append((int(f[0]), d, kv))
    best = None
    for lag in (0, 1, 2):
        start = next(i for i, r in enumerate(rows) if r[1]) - 1
        r0 = rows[start][2]
        cam = Camera(lim, r0["v"], r0["u"], r0["a1a"])
        cam.ce8, cam.a1c = r0["ce8"], r0["a1c"]
        bad = None
        for i in range(start + 1, len(rows)):
            stick = rows[i - lag][1] if i - lag > start else ""
            stick = {"RU": "UR", "LD": "DL", "LU": "UL", "RD": "DR"}.get(stick, stick)
            cam.frame(stick)
            kv = rows[i][2]
            got = (cam.v, cam.u, cam.ce8, cam.a1c)
            exp = (kv["v"], kv["u"], kv["ce8"], kv["a1c"])
            if got != exp:
                bad = (rows[i][0], got, exp)
                break
        n = (bad[0] if bad else rows[-1][0]) - rows[start][0]
        print(f"lag {lag}: {n} frames identical" + (f", then frame {bad[0]}: got v u ce8 a1c {bad[1]}"
                                                   f" expected {bad[2]}" if bad else ""))


if __name__ == "__main__":
    main()
