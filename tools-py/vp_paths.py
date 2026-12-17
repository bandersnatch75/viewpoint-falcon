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
ATAN = 0x11036                      # $10FC6: ratio table; base angles at ATAN - 16
CAMERA_DV = 8                       # a6+$CF0 = $8000: 0.5 px per frame along v
DIFFICULTY = 1                      # a6+$A during stage 1 (measured in MAME)
LEN_OPS, LEN_CMDS, LEN_TESTS = 0xF126, 0xF11E, 0xF7C4   # skip length tables
FORM_FLAGS = [0xFF] * 256           # formation flags a6+$5AB0 (shared; $FF at a stage start)


def limits_at(limits, pos):
    """(lo, hi) of world u for the floor row at pos (rounded down to 8)."""
    pos &= ~7
    lo, hi = -0x4000, 0x3FFF
    for p, l, h in limits:
        if p <= pos:
            lo, hi = l, h
    return lo, hi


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
        self.limits = []            # floor side limits [(pos, lo, hi)] (a6+$A7E)
        self.pos16 = 0              # camera a6+$A1A (16 x scroll position)
        self.events = []
        self.frame = 0
        self.c68 = 0
        self.stack = []             # gosub return addresses (+$6E, depth +$6C)
        self.beh = None             # set by init_script
        self.anim_tab = 0
        self.anim_ptr = 0
        self.timer = 0
        self.rate = 0
        self.count28 = 0
        self.field = 0              # displayed frame field (1-based, 0 = none)
        self.flags0 = 0             # object flags (+$0): bit 0 = animation ended
        self.dir_frame = None       # directional animation entry (negative frame)
        self.f43 = 0                # object byte +$43 (a6+$5AAA while it runs)
        self.hp = 1                 # +$3E (constant here: no hits)
        self.t78 = 0                # +$78: half-health threshold
        self.form = FORM_FLAGS      # formation flags a6+$5AB0 (shared)

    # -- animation ($5AC0) and behaviours ($E51A / $E54C) --
    def init_script(self, s):
        self.beh = self.b(s + 5)
        self.anim_tab = struct.unpack_from(">I", self.p, s + 8)[0] & 0xFFFFFF
        self.field = self.b(s + 2)
        self.flags1 = self.b(s + 7) & 0x1F     # +$1: bit 0 = moves with the floor
        self.animw = 0                         # +$26 (behaviours 2, 3, 8, 9)
        if self.beh in (6, 7, 0x0A):
            self.set_anim(self.field)
        elif self.beh in (2, 4):            # $E5BC
            self.flags0 |= 0x20
            self.animw = 0xFF00
        elif self.beh in (3, 5, 8, 9):      # $E5F0: animation 0
            self.set_anim(0)
            self.flags0 |= 0x20
        elif self.beh == 1:
            self.anim_ptr = self.anim_tab
            self.timer = self.rate = 1
            self.beh_update()

    def set_anim(self, idx):
        if idx >= 0:
            a = self.anim_tab + 2 * idx
            self.anim_ptr = a + s16(self.w(a))      # adda.w: signed offset
            self.timer = self.rate = 1
            self.dir_frame = None
            self.flags0 &= 0xDE
        else:
            self.dir_frame = idx
            self.flags0 |= 0x20

    def _fetch_loop(self, depth=0):
        a = self.anim_ptr
        for _ in range(64):
            w = self.w(a)
            if w == 0:
                return False, 0, 0
            if w < 0xF000:
                self.timer = w & 0xFF
                f = self.w(a + 2)
                self.anim_ptr = a + 4
                return False, s16(f), 0
            op, nn = w >> 8, w & 0xFF
            if w == 0xF000:
                self.rate = 0
                self.flags0 |= 1
                return True, 0, -0x8000
            if op == 0xF1:
                a = a + 2 + s16(self.w(a + 2))
                self.anim_ptr = a
                continue
            if op == 0xF2:
                d1 = s16(self.w(a + 2))
                a += 4
                self.anim_ptr = a
                self.timer = nn
                if nn == 0 and depth < 4:
                    c, f, _ = self._fetch_loop(depth + 1)
                    return True, f, d1
                return True, 0, d1
            if op == 0xF3:
                self.count28 = self.w(a + 2) & 0xFF
                a += 4
            elif op == 0xF4:
                self.count28 = (self.count28 - 1) & 0xFF
                if self.count28:
                    a = a + 2 + s16(self.w(a + 2))
                else:
                    a += 4
            elif op == 0xF5:
                self.events.append((self.frame, "anim-spawn", [self.w(a + 2 + i * 2) for i in range(4)]))
                a += 10
            elif op in (0xF6, 0xF7):
                a += 4
            else:
                return False, 0, 0
            self.anim_ptr = a
            self.timer = nn
            if nn:
                return False, 0, 0
        raise PathError("animation loop")

    def anim_tick(self):
        """One frame of the animator: decrement, fetch when the timer runs out."""
        if not self.rate:
            return False, 0, 0
        t = self.timer - self.rate
        if t > 0:
            self.timer = t
            return False, 0, 0
        return self._fetch_loop()

    def apply_move(self, d1):
        if d1 < -0x4000:
            if self.beh == 0x0A and ((d1 & 0x7F00) >> 8) == 2:
                self.angle = ((d1 & 0xFF) << 8) | (self.angle & 0xFF)
            return
        self.v += s16((d1 >> 4) & 0xFFF0)
        self.u += s16(s8(d1 & 0xFF) << 4)

    def beh_update(self):
        if self.beh in (None, 0):
            return
        if self.beh == 4:                   # $E64A: frame by heading (64 directions)
            idx = ((self.angle >> 8) & 0xFC) >> 1
            self.field = self.b(self.anim_tab + idx + 1)
            self.dir_frame = None
            return
        if self.beh == 2:                   # $E5CA: 32 directions, when it changes
            idx = ((self.angle >> 8) & 0xF8) >> 2
            if idx != self.animw:
                self.animw = idx
                self.field = self.b(self.anim_tab + idx + 1)
                self.dir_frame = None
            return
        if self.beh in (7, 8, 9):           # the rate from the speed
            sp = self.speed & 0xFF
            sp = (256 - sp) & 0xFF if sp & 0x80 else sp
            self.rate = (sp >> 3) + 1
        c, f, d1 = self.anim_tick()
        if self.beh in (3, 8, 9):           # $E61C / $E66E: base + direction
            if f:
                self.animw = f & 0xFFFF
            if self.beh == 9:
                idx = ((self.angle >> 8) & 0xFC) >> 1
            else:
                idx = ((self.angle >> 8) & 0xF8) >> 2
            self.field = self.b(self.anim_tab + 3 + ((self.animw + idx) & 0xFFFF))
            self.dir_frame = None
            return
        if self.beh == 1:
            if f and not c:
                self.field = f & 0xFF           # move.b d0,$3(a0)
        elif self.beh in (6, 7):
            if c:
                if f:
                    self.field = f & 0xFF
                self.apply_move(d1)
            elif f:
                self.field = f & 0xFF
        elif self.beh == 0x0A:
            if c:
                if f:
                    self.dir_frame = f if f < 0 else None
                    if f > 0:
                        self.field = f & 0xFF
                self.apply_move(d1)
            elif f:
                self.dir_frame = f if f < 0 else None
                if f > 0:
                    self.field = f & 0xFF

    def shown_frame(self):
        """0-based graphic frame displayed now, or -1."""
        if self.dir_frame is not None:
            a = self.anim_tab + 2 * self.dir_frame
            a = a + s16(self.w(a))
            a += ((self.angle >> 8) & 0xF8) >> 2
            return self.b(a + 1) - 1
        return self.field - 1

    # -- ROM access --
    def b(self, a):
        return self.p[a]

    def w(self, a):
        return struct.unpack_from(">H", self.p, a)[0]

    def atan2(self, dv, du):
        """$10FC6: angle byte of the vector (dv, du); angle 0 = +v, $40 = +u."""
        d3 = 0
        d1, d2 = s16(dv), s16(du)
        if d1 < 0:
            d3 |= 2
            d1 = -d1
        if d2 < 0:
            d3 |= 4
            d2 = -d2
        d1 &= 0xFFFF
        d2 &= 0xFFFF
        if d2 >= d1:
            if d2 == d1:
                idx = 0x400
            else:
                d3 |= 8
                d1, d2 = d2, d1
                idx = None
        else:
            idx = None
        if idx is None:
            q = ((d2 << 16) // d1) if d1 else 0x10000
            if q > 0xFFFF:
                idx = 0x400
            else:
                q += 0x40
                idx = 0x400 if q > 0xFFFF else ((q & 0xFF80) >> 6)
        t = s16(self.w(ATAN + idx))
        base = s16(self.w(ATAN - 16 + d3))
        d0 = (base - t) if base < 0 else (base + t)
        return ((d0 & 0xFFF) >> 4) & 0xFF

    def mirror_angle(self, d0):
        """$FA5A: angle byte mirrored by +$75 bits 0-1."""
        m = self.mirror & 3
        if m == 1:
            d0 = -(d0 + 0x40) - 0x80
        elif m == 2:
            d0 = -d0
        elif m == 3:
            d0 = d0 + 0x80
        return d0 & 0xFF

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
                vals[0], vals[2] = s16(-vals[0]), s16(-vals[2])
            if m & 2:
                vals[1], vals[3] = s16(-vals[1]), s16(-vals[3])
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
        elif cmd == 7:                      # $FE0A: towards a point (v, u; $8000: one axis)
            tv, tu = s16(self.w(a)), s16(self.w(a + 2))
            a += 4
            self.tgt_v, self.tgt_u = tv, tu
            if tv == -0x8000:
                ang, self.vel_v, d2 = 0x40, 0, s16(self.w(a))
                a += 2
                if s16(tu - self.u) < 0:
                    d2, ang = s16(-d2), 0xC0
                self.angle = (ang << 8) | (self.angle & 0xFF)
                self.vel_v = d2
            elif tu == -0x8000:
                ang, self.vel_u, d2 = 0, 0, s16(self.w(a))
                a += 2
                if s16(tv - self.v) < 0:
                    d2, ang = s16(-d2), 0x80
                self.angle = (ang << 8) | (self.angle & 0xFF)
                self.vel_v = d2
            else:
                du = s16(tu - s16(self.u + getattr(self, "lat", 0)))
                dv = s16(tv - self.v)
                ang = self.atan2(dv, du) & 0xFF
                self.angle = (ang << 8) | (self.angle & 0xFF)
                sn, cs = self.sincos(ang)
                sp = s16(self.w(a))
                a += 2
                self.vel_v = s16(((cs * sp) & 0xFFFF)) >> 8     # asr.w #8 of the low word
                self.vel_u = s16(((sn * sp) & 0xFFFF)) >> 8
            self.count = 0
            ang = self.angle >> 8
            if (ang ^ (ang << 1)) & 0x40:   # mostly along u: the u test
                self.motion += 4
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
        elif mt in (28, 32):                # $FEB2 / $FEC4: until the target is passed
            if mt == 28:
                d2, sg = s16(self.v - self.tgt_v), self.vel_v
            else:
                d2, sg = s16(self.u + getattr(self, "lat", 0) - self.tgt_u), self.vel_u
            if (sg >= 0 and d2 < 0) or (sg < 0 and d2 > 0):
                self.v = s16(self.v + self.vel_v)
                self.u = s16(self.u + self.vel_u)
            else:
                self.count = 1
        elif mt:
            raise PathError(f"motion step {mt}")

    # -- tests ($F7DC); returns (result, address after the test bytes) --
    def test(self, n, prm, a):
        w = lambda: s16(self.w(a))
        pv, pu = self.player_v, self.player_u
        if n == 0:
            return abs(self.vel_v) >= w(), a + 2
        if n == 1:
            return abs(self.vel_u) >= w(), a + 2
        if n == 2:
            d = s16(self.w(a)) & 0xFF
            d = d - 256 if d & 0x80 else d
            return s16(self.vel_v * self.vel_v + self.vel_u * self.vel_u) >= s16(d * d), a + 2
        if n == 3:
            return pv + w() - self.v <= 0, a + 2
        if n == 4:                          # player.u + w <= obj.u
            return pu + w() <= self.u, a + 2
        if n == 5:
            r = s16((pu - self.u) * self.vel_v) > s16((pv - self.v) * self.vel_u)
            return r, a
        if n == 6:
            return abs(pv - self.v) <= w(), a + 2
        if n == 7:
            return abs(pu - self.u) <= w(), a + 2
        if n == 8:                          # player within distance w
            r = w()
            d = (pv - self.v) ** 2 + (pu - self.u) ** 2
            return d <= r * r, a + 2
        if n in (9, 10):                    # near the floor side limits ($F8F4 / $F938):
            lim = w()                       # row a6+$A7E, or -$600..$700 from v >= $1400
            if s16(self.v) < 0x1400:
                lo, hi = limits_at(self.limits, (s16(self.v) + self.pos16) >> 4)
            else:
                lo, hi = -0x600, 0x700
            u = self.u                      # (+ a6+$A1C: lateral camera 0 here)
            if n == 10 and self.vel_u:
                if self.vel_u > 0:
                    return hi - u <= lim, a + 2
                return u - lo <= -lim, a + 2
            if (n == 10 or u >= 0) and hi - u <= lim:
                return True, a + 2
            return u - lo <= lim, a + 2
        if n == 11:
            return True, a
        if n in (12, 13):
            return False, a
        if n == 0x0E:                       # timer +$69 (prm 0) or +$6A elapsed
            return (self.t69 == 0) if prm == 0 else (self.t6a == 0), a
        if n == 0x0F:                       # difficulty >= prm
            return DIFFICULTY >= prm, a
        if n == 0x10:
            return True, a
        if n == 0x11:                       # object flags +$0 & param, cleared when set
            r = (self.flags0 & prm) != 0
            if r:
                self.flags0 &= (~prm | 0xF0) & 0xFF
            return r, a
        if n == 0x12:                       # +$43 & b == b2
            return (self.f43 & self.b(a)) == self.b(a + 1), a + 2
        if n == 0x13:
            return self.vars[s8(prm) & 7] == self.b(a + 1), a + 2
        if n == 0x14:
            return self.vars[s8(prm) & 7] < self.b(a + 1), a + 2
        if n == 0x15:                       # +$78 >= hp: half-health trigger
            if self.hp and self.t78 >= self.hp:
                self.t78 >>= 1
                return True, a
            return False, a
        if n == 0x16:                       # formation flag a6+$5AB0[b] compare
            v, f = self.b(a + 1), self.form[self.b(a)]
            k = prm & 0xFF
            r = v >= f if k == 0 else v == f if k == 4 else (v & f) != 0
            return r, a + 2
        if n == 0x17:                       # what the player has, a6+$5B30
            return False, a + 2             # (nothing here; src/pathvm.i .t17)
        raise PathError(f"test {n:#x} at ${a - 2:06X}")

    def insn_len(self, a):
        """Skip length of the instruction at a: the ROM tables of $F0D6 (opcodes
        $F126, motion commands $F11E, tests $F7C4; $2F followed by $FF at +9:
        +4).  They do not always match the bytes an opcode reads."""
        op = self.b(a)
        if op & 0x80:
            return self.b(LEN_TESTS + (op & 0x7F))
        if op == 0:
            return self.b(LEN_CMDS + (self.b(a + 1) & 0x7F))
        n = self.b(LEN_OPS + op)
        if op == 0x2F and self.b(a + 9) == 0xFF:
            n += 4
        return n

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
                self.c68 = self.b(a)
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
            elif 0x0E <= op <= 0x16:        # immediate moves (pc not stored)
                m = self.mirror
                b = s8(self.b(a))
                if op == 0x0E:
                    self.v += -b if m & 1 else b
                    self.u += self.vel_u
                    a += 1
                elif op == 0x0F:
                    self.u += -b if m & 2 else b
                    self.v += self.vel_v
                    a += 1
                elif op == 0x10:
                    self.vel_v = s16(self.vel_v + (-b if m & 1 else b))
                    self.v += self.vel_v
                    self.u += self.vel_u
                    a += 1
                elif op == 0x11:
                    self.vel_u = s16(self.vel_u + (-b if m & 2 else b))
                    self.v += self.vel_v
                    self.u += self.vel_u
                    a += 1
                elif op == 0x12:            # accelerate along an angle (both on v)
                    ang = self.mirror_angle(b)
                    sn, cs = self.sincos(ang)
                    w = s16(self.w(a + 1))
                    self.vel_v = s16(self.vel_v + ((cs * w) >> 16))
                    self.vel_u = s16(self.vel_u + ((sn * w) >> 16))
                    self.v += self.vel_v + self.vel_u
                    a += 3
                elif op == 0x13:
                    self.v += b if self.player_v >= self.v else -b
                    a += 1
                elif op == 0x14:
                    self.u += b if self.player_u >= self.u else -b
                    a += 1
                elif op == 0x15:
                    ang = self.atan2(self.player_v - self.v, self.player_u - self.u)
                    sn, cs = self.sincos(ang)
                    sn = s16((sn & 0xFF00) | ((sn + self.b(a)) & 0xFF))   # add.b to sin
                    w = s16(self.w(a + 1))
                    self.v += (cs * w) >> 8
                    self.u += (sn * w) >> 8
                    a += 3
                else:                       # $16: target player (one player game)
                    a += 1
                continue
            elif op == 0x17:                # +$43 |= b
                self.f43 |= self.b(a)
                a += 1
            elif op == 0x18:                # +$43 &= ~b
                self.f43 &= ~self.b(a) & 0xFF
                a += 1
            elif op == 0x23:                # +$68 = b (no yield)
                self.c68 = self.b(a)
                a += 1
            elif op == 0x25:                # animation by heading: angle x n / 256 + base
                n = s8(self.b(a)) & 0xFFFF
                idx = (((self.angle >> 8) << 8) * n) >> 16
                self.set_anim(s16(idx + self.w(a + 1)))
                a += 3
            elif op == 0x19:
                d1 = self.b(a)
                a += 1
                if d1 & 0x80:
                    self.mirror &= 0xF8
                else:
                    self.mirror ^= d1
            elif op == 0x20:                # goto (pc not stored, like tests)
                a = a + 1 + s16(self.w(a + 1))
                continue
            elif op == 0x21:                # gosub (3 levels, +$6C/+$6E)
                off = s16(self.w(a + 1))
                if len(self.stack) >= 3:
                    raise PathError(f"gosub overflow at ${a - 1:06X}")
                self.stack.append(a + 3)
                a = a + 1 + off
            elif op == 0x22:                # return
                if not self.stack:
                    raise PathError(f"return underflow at ${a - 1:06X}")
                a = self.stack.pop()
            elif op == 0x24:                # wait +$68 frames (set by opcode 1)
                c = self.c68
                if c == 0:
                    return self.step()
                c -= 1
                if c == 0:
                    a += 1
                    self.c68 = 0
                    self.pc = a
                    continue
                self.c68 = c
                return self.step()
            elif op == 0x26:
                self.set_anim(s8(self.b(a)))
                a += 1
            elif op == 0x27:                # wait until object flags & m == v (low nibble)
                m, v = self.b(a + 1), self.b(a + 2)
                if (self.flags0 & m & 15) == (v & 15):
                    a += 3
                    continue                # (pc not stored)
                return self.step()
            elif op == 0x28:
                lim = self.b(a)
                a += 1
                want = self.atan2(self.player_v - self.v, self.player_u - self.u)
                cur = self.angle >> 8
                if lim == 0:                # $F62E: a full step, none when closer
                    cur = want
                else:
                    diff = s8(want - cur)
                    if diff > 0:
                        cur = cur + lim if s8(want - cur - lim) >= 0 else cur
                    elif diff < 0:
                        cur = cur - lim if s8(want - cur + lim) < 0 else cur
                self.angle = ((cur & 0xFF) << 8) | (self.angle & 0xFF)
                continue                    # (pc not stored)
            elif op == 0x29:
                self.count = 1
                a += 1
                continue                    # (pc not stored)
            elif op == 0x2A:
                t = self.b(a)
                a += 1
                if t:
                    self.pc = a
                return self.step()
            elif op == 0x2B:                # +$1 bit 0 (moves with the floor) = (b == 0)
                if self.b(a):
                    self.flags1 &= 0xFE
                else:
                    self.flags1 |= 1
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
                v = s8(self.b(a)) & 7
                self.vars[v] = (self.vars[v] + self.w(a + 1)) & 0xFF
                a += 3
            elif op == 0x2F:                # $DFCE: spawn the record (8 bytes) later
                self.events.append((self.frame, "record", a + 1))
                a += 9
                if self.b(a - 1) == 0xFF:
                    a += 2
            elif op == 0x30:
                a += 5
            elif op == 0x31:
                self.pc = a + 1
                return None
            elif op == 0x32:                # formation flag op: set, add, or, and, eor
                k, i, v = self.b(a), self.b(a + 1), self.b(a + 2)
                f = self.form
                f[i] = {0: v, 4: f[i] + v, 8: f[i] | v, 12: f[i] & v, 16: f[i] ^ v}.get(k, f[i]) & 0xFF
                a += 3
            elif op == 0x33:                # +$1 |= b
                self.flags1 |= self.b(a)
                a += 1
            elif op == 0x34:                # +$1 &= b
                self.flags1 &= self.b(a)
                a += 1
            elif op == 0x35:                # $E860: debris / explosion of the graphic
                self.events.append((self.frame, "debris", 0))
                a += 1
            else:
                raise PathError(f"opcode {op:#04x} at ${a - 1:06X}")
            self.pc = a
        raise PathError("no yield in 64 opcodes")


OP_LEN = {1: 2, 2: 2, 3: 4, 5: 2, 6: 10, 7: 2, 0x0E: 2, 0x0F: 2, 0x10: 2, 0x11: 2, 0x12: 4,
          0x13: 2, 0x14: 2, 0x15: 4, 0x16: 2, 0x17: 2, 0x18: 2, 0x19: 2, 0x23: 2, 0x24: 2,
          0x25: 4, 0x26: 2, 0x27: 4, 0x28: 2, 0x29: 2, 0x2A: 2, 0x2B: 2, 0x2C: 2, 0x2D: 4,
          0x2E: 4, 0x30: 6, 0x31: 2, 0x32: 4, 0x33: 2, 0x34: 2, 0x35: 2}


def path_records(p, pc, limit=4000):
    """Records spawned by opcode $2F anywhere in the path from pc (static walk:
    both ways of each test, gosubs, gotos; it stops at a hold and at an
    opcode tick() does not handle): [(param, type, address)]."""
    o = Obj(p, 0, (0, 0))
    todo, seen, out = [pc], set(), []
    while todo and len(seen) < limit:
        a = todo.pop()
        while a not in seen and len(seen) < limit:
            seen.add(a)
            op = o.b(a)
            if op == 0xFF:
                a = a + 2 + s16(o.w(a + 2))
                continue
            if op & 0x80:
                try:
                    _, na = o.test(op & 0x3F, o.b(a + 1), a + 2)
                except Exception:
                    break
                off = s16(o.w(na))
                if off:
                    todo.append(na + off)
                    a = na + 2
                else:               # true: the next one; false: skip it
                    todo.append(na + 2)
                    n = o.insn_len(na + 2)
                    if n is None:
                        break
                    a = na + 2 + n
                continue
            if op == 0:
                if o.b(a + 1) == 0:
                    break           # hold (+$4A stays)
                try:                # motion command: its own length ($F11E differs)
                    a = o.setup(o.b(a + 1), a + 2)
                except Exception:
                    break
                continue
            if op == 0x20:
                a = a + 1 + s16(o.w(a + 1))
                continue
            if op == 0x21:
                todo.append(a + 1 + s16(o.w(a + 1)))
                a += 3
                continue
            if op == 0x22:
                break
            if op == 0x2F:
                out.append((o.b(a + 8), o.b(a + 9), a + 2))   # record at op + 2
                a += 12 if o.b(a + 9) == 0xFF else 10
                continue
            n = OP_LEN.get(op)      # the bytes tick() reads ($F126 differs)
            if not n:
                break
            a += n
    return out


def path_addr(p, typ, param):
    W = lambda a: struct.unpack_from(">H", p, a)[0]
    L = lambda a: struct.unpack_from(">I", p, a)[0]
    s = vp_waves.type_script(p, typ)
    path = L(s + 12) & 0xFFFFFF
    if p[s + 6]:
        a = path + param * 2
        return a + W(a)
    return path


def script_hp(p, s):
    """Hit points of an op-0 script ($606E / $E404), 0 = not destroyed."""
    g = p[s + 1]
    g = g - 256 if g & 0x80 else g
    hp = struct.unpack_from(">h", p, struct.unpack_from(">I", p, 0x20010)[0] + 2 * g)[0]
    if hp < -16:
        hp = (2 * hp) & 0xFFFF
        hp = 0xFFE0 if hp >= 0xFFF0 else hp
        hp = hp if hp < 0x8000 else 0
    return max(0, min(hp, 0x7FFF))


def script_path(p, s, param):
    """Start of the path of the op-0 script s for the record param (0 = none)."""
    path = struct.unpack_from(">I", p, s + 12)[0] & 0xFFFFFF
    if p[s + 6]:
        a = path + param * 2
        return a + struct.unpack_from(">h", p, a)[0]
    return 0                # +$48 = 0 ($E3DC): the path is never run ($F06C)


def make_object(p, typ, param, player_vu=(1296, 1264), start=(0, 0), angle=0, script=None,
                limits=(), pos16=0):
    """Object of type typ (path param), as spawned at camera-relative (u, v).

    script: address of the op-0 script (a part of a composite type) instead
    of the type's own script."""
    s = vp_waves.type_script(p, typ) if script is None else script
    pc = script_path(p, s, param)
    o = Obj(p, pc, player_vu)
    o.has_path = pc != 0
    o.u, o.v = start
    o.limits, o.pos16 = list(limits), pos16
    FORM_FLAGS[:] = [0xFF] * 256
    o.hp = script_hp(p, s)
    o.t78 = o.hp >> 1
    o.init_script(s)
    o.angle = angle & 0xFFFF
    return o


def frame_step(o, drift=True):
    """One original frame: behaviour, path, then the camera motion (objects
    flagged +$1 bit 0 move with the floor; the others only follow the lateral
    camera, not modelled here)."""
    o.pos16 += CAMERA_DV                # $66AC: the camera moves first
    o.beh_update()
    if o.has_path:
        o.tick()
    if drift and o.flags1 & 1:
        o.v -= CAMERA_DV


def simulate(p, typ, param, frames, player_vu=(1328, 1232), with_frames=False,
             start=(0, 0), drift=False, angle=0, script=None, limits=(), pos16=0):
    """[(v, u, vel_v, vel_u[, frame])] per frame after its update."""
    o = make_object(p, typ, param, player_vu, start, angle, script, limits, pos16)
    out = []
    for f in range(frames):
        o.frame = f
        frame_step(o, drift)
        rec = (o.v, o.u, o.vel_v, o.vel_u)
        out.append(rec + (o.shown_frame(),) if with_frames else rec)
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
