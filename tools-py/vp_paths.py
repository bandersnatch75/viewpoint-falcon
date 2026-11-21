#!/usr/bin/env python3
"""Simulate Viewpoint object paths (P-ROM path bytecode, see docs/analysis.md).

The interpreter at $F06C runs once per frame: it executes path opcodes until
one yields, then the current motion primitive ($F23C, selected by +$49) moves
the object.  Coordinates are the object's v (+$16) and u (+$18) in 1/16 px,
relative to the camera; the camera itself moves +8 v units per frame.

Player-dependent tests and turns use a fixed player position; formation
flags ($5AB0) start at 0.

Usage: vp_paths.py TYPE PARAM [FRAMES]   prints v, u and velocities per frame
"""
import math
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vp_waves

TRIG = 0x11494
CAMERA_DV = 8                       # a6+$CF0 = $8000: 0.5 px per frame along v


def s8(b):
    b &= 0xFF
    return b - 256 if b & 0x80 else b


def s16(w):
    w &= 0xFFFF
    return w - 0x10000 if w & 0x8000 else w


class PathError(Exception):
    pass


class Obj:
    def __init__(self, p, pc, player_vu):
        self.p = p
        self.pc = pc
        self.v = 0
        self.u = 0
        self.vel_v = 0          # +$2E
        self.vel_u = 0          # +$30
        self.acc_v = 0          # +$32 (also sin for cmd 5)
        self.acc_u = 0          # +$34
        self.angle = 0          # +$54 (word, angle in the high byte)
        self.speed = 0          # +$56 (signed byte)
        self.ramp = 0           # +$58 / +$5E (step)
        self.ramp_to = 0        # +$59 / +$5F (target)
        self.radius = 0         # +$58 (word, cmd 5/6)
        self.arc_left = 0       # +$5C
        self.arc_k = 0          # +$5A
        self.motion = 0         # +$49
        self.count = 1          # +$52
        self.running = False    # +$1 bit 6
        self.ramp_ends = False  # +$1 bit 7
        self.mirror = 0         # +$75
        self.t69 = 0
        self.t6a = 0
        self.vars = [0] * 8     # +$76
        self.player_v, self.player_u = player_vu
        self.events = []
        self.frame = 0

    # -- ROM access --
    def b(self, a):
        return self.p[a]

    def w(self, a):
        return struct.unpack_from(">H", self.p, a)[0]

    def sincos(self, ang):
        """$11438: (sin, cos) x 256 of the angle byte."""
        ang &= 0xFF
        d0 = ang << 6
        T = lambda off: s16(self.w(TRIG + off))
        if not ang & 0x80:
            if not ang & 0x40:
                off = d0 & 0xFFC
                s, c = T(off), T(off + 2)
            else:
                off = (-d0) & 0x1FFC
                s, c = T(off), -T(off + 2)
        else:
            if not ang & 0x40:
                off = d0 & 0xFFC
                s, c = -T(off), -T(off + 2)
            else:
                off = (-d0) & 0x1FFC
                s, c = -T(off), T(off + 2)
        return s >> 4, c >> 4

    # -- motion setup ($FA82 table) --
    def read_angle_speed(self, a):
        """$FC7C: angle word then speed word; returns the new address."""
        w = self.w(a); a += 2
        if w == 0x8000:
            pass                            # keep heading (velocity-derived when bit 5 set)
        elif 0x8000 < w < 0x8200:
            self.angle = (self.angle + ((w & 0xFF) << 8)) & 0xFFFF
        else:
            d0 = w
            m = self.mirror & 3
            if m == 1:
                d0 = -(d0 + 0x40) - 0x80
            elif m == 2:
                d0 = -d0
            elif m == 3:
                d0 = (d0 & 0xFF00) | ((d0 + 0x80) & 0xFF)
            self.angle = (d0 << 8) & 0xFFFF
        w = self.w(a); a += 2
        if w != 0x8000:
            self.speed = s8(w)
        return a

    def setup(self, cmd, a):
        self.motion = cmd * 4
        m = self.mirror
        if cmd == 0:
            self.count = 0
        elif cmd in (1, 2):
            self.count = self.w(a)
            dv, du = s16(self.w(a + 2)), s16(self.w(a + 4))
            a += 6
            if m & 1:
                dv = -dv
            if m & 2:
                du = -du
            if cmd == 1:
                self.vel_v, self.vel_u = dv, du
            else:
                self.acc_v, self.acc_u = dv, du
        elif cmd == 3:
            self.count = self.w(a)
            vals = [s16(self.w(a + 2 + i * 2)) for i in range(4)]
            a += 10
            if m & 1:
                vals[0], vals[2] = -vals[0], -vals[2]
            if m & 2:
                vals[1], vals[3] = -vals[1], -vals[3]
            for i, attr in enumerate(("vel_v", "vel_u", "acc_v", "acc_u")):
                if vals[i] != -0x8000:
                    setattr(self, attr, vals[i])
        elif cmd == 4:
            self.count = self.w(a)
            a = self.read_angle_speed(a + 2)
            step, to = s16(self.w(a)), s16(self.w(a + 2))
            a += 4
            self.ramp, self.ramp_to = s8(step), s8(to)
            if s8(step) < 0:
                self.ramp_ends = True
        elif cmd in (5, 6):
            r = s16(self.w(a))
            if m & 4:
                r = -r
            self.radius = r
            self.arc_left = self.w(a + 2)
            a = self.read_angle_speed(a + 4)
            step, to = s16(self.w(a)), s16(self.w(a + 2))
            a += 4
            self.ramp, self.ramp_to = s8(step), s8(to)
            if s8(step) < 0:
                self.ramp_ends = True
            q = int(0x28BE6 / r)                    # divs.w: truncates towards 0
            self.arc_k = s16(q)
            self.acc_v, self.acc_u = self.sincos(self.angle >> 8)
            self.count = 0
        else:
            raise PathError(f"motion cmd {cmd} at ${a - 2:06X}")
        return a

    # -- motion steps ($F23C) --
    def speed_ramp(self):
        """$FEF6 on speed; returns True when the ramp ends the motion."""
        if not self.ramp:
            return False
        step, to, sp = self.ramp, self.ramp_to, self.speed
        if to >= 0:
            if sp < to:
                sp += step
                done = sp >= to
            else:
                sp -= step
                done = sp <= to
        else:
            if sp >= to:
                sp -= step
                done = sp <= to
            else:
                sp += step
                done = sp >= to
        if done:
            sp, step = to, 0
        self.speed, self.ramp = s8(sp), step
        if step == 0 and self.ramp_ends:
            self.ramp_ends = False
            self.count = 1
            return True
        return False

    def step(self):
        mt = self.motion
        if mt == 4:
            self.v += self.vel_v
            self.u += self.vel_u
        elif mt in (8, 12):
            def clamp(x):
                return max(-0x40, min(0x40, x))
            self.vel_v = clamp(self.acc_v + self.vel_v)
            self.vel_u = clamp(self.acc_u + self.vel_u)
            self.v += self.vel_v
            self.u += self.vel_u
        elif mt == 16:
            s, c = self.sincos(self.angle >> 8)
            du = s16((s * self.speed) >> 8)
            dv = s16((c * self.speed) >> 8)
            self.vel_v, self.vel_u = dv, du
            self.v += dv
            self.u += du
            if self.ramp:
                self.speed_ramp()
            else:
                self.motion = 4
        elif mt in (20, 24):
            d0 = s16((self.speed * self.arc_k * 256) >> 16)
            d7 = abs(d0) >> 4
            self.angle = (self.angle + d0) & 0xFFFF
            s, c = self.sincos(self.angle >> 8)
            if mt == 24:
                dv = (c * self.speed + 0x80) >> 8
                du = (s * self.speed + 0x80) >> 8
            else:
                ps, pc = self.acc_v, self.acc_u
                self.acc_v, self.acc_u = s, c
                dv = ((s - ps) * self.radius) >> 4
                du = ((pc - c) * self.radius) >> 4
            dv, du = s16(dv), s16(du)
            self.vel_v, self.vel_u = dv, du
            self.v += dv
            self.u += du
            if self.speed_ramp():
                return
            if self.arc_left:
                if self.arc_left > d7:
                    self.arc_left -= d7
                else:
                    self.arc_left = (self.arc_left - d7) & 0xFFFF
                    self.count = 1
        elif mt:
            raise PathError(f"motion step {mt}")

    # -- tests ($F7DC) --
    def test(self, n, prm, a):
        if n == 4:                          # player.u + w <= obj.u
            r = self.player_u + s16(self.w(a)) <= self.u
            return r, a + 2
        if n == 0x16:                       # formation flag compare
            return False, a + 2
        raise PathError(f"test {n:#x} at ${a - 2:06X}")

    def insn_len(self, a):
        op = self.b(a)
        if op == 0xFF:
            return 4
        if op & 0x80:
            return 6 if (op & 0x3F) in (4, 0x16) else None
        if op == 0:
            return {0: 2, 1: 8, 2: 8, 3: 12, 4: 12, 5: 14, 6: 14}.get(self.b(a + 1))
        return {1: 2, 2: 2, 3: 4, 5: 2, 6: 10, 7: 2, 0x19: 2, 0x26: 2, 0x27: 3,
                0x28: 2, 0x29: 2, 0x2A: 2, 0x2B: 2, 0x2C: 2, 0x2D: 4, 0x2E: 4,
                0x2F: 2, 0x30: 6, 0x31: 2, 0x32: 4}.get(op)

    # -- one frame ($F06C) --
    def tick(self):
        if self.t69:
            self.t69 -= 1
        if self.t6a:
            self.t6a -= 1
        a = self.pc
        for _ in range(64):
            op = self.b(a)
            if op & 0x80:
                if op == 0xFF:
                    a = a + 2 + s16(self.w(a + 2))
                    continue
                r, na = self.test(op & 0x3F, self.b(a + 1), a + 2)
                if op & 0x40:
                    r = not r
                off = s16(self.w(na))
                if r:
                    a = na + off if off else na + 2
                else:
                    a = na + 2
                    if not off:
                        n = self.insn_len(a)
                        if n is None:
                            raise PathError(f"skip over ${a:06X}")
                        a += n
                continue
            a += 1
            if op == 0:
                cmd = self.b(a)
                a += 1
                if cmd == 0:
                    self.pc = a - 2
                    return self.step()
                if self.running:
                    if self.count == 0:
                        return self.step()
                    self.count -= 1
                    if self.count:
                        return self.step()
                    self.running = False
                a = self.setup(cmd, a)
                self.pc = a
                self.running = True
                return self.step()
            if op == 1:
                self.pc = a + 1
                return self.step()
            if op == 2:
                self.t69 = self.b(a)
                a += 1
            elif op == 3:
                self.t6a = self.w(a + 1)
                a += 3
            elif op == 5:
                self.events.append((self.frame, "sound", self.b(a)))
                a += 1
            elif op == 6:
                self.events.append((self.frame, "spawn", [self.w(a + 1 + i * 2) for i in range(4)]))
                a += 9
            elif op == 7:
                self.pc = a + 1
                return self.step()
            elif op == 0x19:
                d1 = self.b(a)
                a += 1
                if d1 & 0x80:
                    self.mirror &= 0xF8
                else:
                    self.mirror ^= d1
            elif op == 0x26:
                a += 1
            elif op == 0x27:
                return self.step()          # wait on object flags: never true here
            elif op == 0x28:
                lim = self.b(a)
                a += 1
                dv, du = self.player_v - self.v, self.player_u - self.u
                want = round(math.atan2(du, dv) * 128 / math.pi) & 0xFF
                cur = self.angle >> 8
                if lim == 0:
                    cur = want
                else:
                    diff = s8(want - cur)
                    if diff > 0:
                        cur = cur + min(diff, lim)
                    elif diff < 0:
                        cur = cur - min(-diff, lim)
                self.angle = ((cur & 0xFF) << 8) | (self.angle & 0xFF)
            elif op == 0x29:
                self.count = 1
                a += 1
            elif op == 0x2A:
                t = self.b(a)
                a += 1
                if t:
                    self.pc = a
                return self.step()
            elif op == 0x2B:
                a += 1
            elif op == 0x2C:
                if self.running:
                    if self.count == 0:
                        return self.step()
                    self.count -= 1
                    if self.count:
                        return self.step()
                    self.running = False
                a += 1
                self.pc = a
            elif op == 0x2D:
                self.vars[s8(self.b(a)) & 7] = self.b(a + 2)
                a += 3
            elif op == 0x2E:
                self.vars[s8(self.b(a)) & 7] += self.w(a + 1) & 0xFF
                a += 3
            elif op == 0x2F:
                a += 1
            elif op == 0x30:
                a += 5
            elif op == 0x31:
                self.pc = a + 1
                return None
            elif op == 0x32:
                a += 3
            else:
                raise PathError(f"opcode {op:#04x} at ${a - 1:06X}")
            self.pc = a
        raise PathError("no yield in 64 opcodes")


def path_addr(p, typ, param):
    W = lambda a: struct.unpack_from(">H", p, a)[0]
    L = lambda a: struct.unpack_from(">I", p, a)[0]
    s = vp_waves.type_script(p, typ)
    path = L(s + 12) & 0xFFFFFF
    if p[s + 6]:
        a = path + param * 2
        return a + W(a)
    return path


def simulate(p, typ, param, frames, player_vu=(1328, 1232)):
    """[(v, u, vel_v, vel_u)] per frame after the frame's update, spawn at (0, 0)."""
    o = Obj(p, path_addr(p, typ, param), player_vu)
    out = []
    for f in range(frames):
        o.frame = f
        o.tick()
        out.append((o.v, o.u, o.vel_v, o.vel_u))
    return out, o.events


def main():
    p = vp_waves.load_prom()
    typ, param = int(sys.argv[1], 16), int(sys.argv[2], 16)
    n = int(sys.argv[3]) if len(sys.argv) > 3 else 120
    out, ev = simulate(p, typ, param, n)
    for f, (v, u, vv, vu) in enumerate(out):
        print(f"{f:4d} v {v:6d} u {u:6d} vel {vv:4d} {vu:4d}")
    for e in ev:
        print("event", e)


if __name__ == "__main__":
    main()
