#!/usr/bin/env python3
"""A model of the YM2610 (OPNB) of the Neo Geo, from register writes: the reference for the DSP
synthesis (src/ym.a56) and for the levels measured against MAME's output.

Written after the public documentation of the OPN family and the behaviour of the chip as MAME
reproduces it (ymfm, BSD-3-Clause, Aaron Giles): log-sine and power tables, envelope rates by
counter, detune and key code, ADPCM-A of 12 bits, ADPCM-B (delta-T).

Parts:
- FM: 4 channels (1, 2 of port A, 1, 2 of port B; the 0 of each port does not exist on the
  YM2610), 4 operators, 8 algorithms, feedback, LFO (AM, PM), at clock / 144.
- SSG: 3 tones, noise, envelope (AY-3-8910), clock / 4.
- ADPCM-A: 6 channels of 4-bit samples from the V ROM, at clock / 432.
- ADPCM-B: one channel, delta-T, rate delta-N / 65536 of clock / 144.

Usage as a module: Ym2610(vrom_a, vrom_b).write(port, reg, val), .run(n) -> numpy arrays at
clock / 144 (FM, SSG, ADPCM-A, ADPCM-B, each stereo except the SSG), mixed by mix().
"""
import math

import numpy as np

CLOCK = 8000000
FM_RATE = CLOCK / 144          # 55555.6 Hz

# --- tables -------------------------------------------------------------------------------
SIN = [round(-math.log2(math.sin((2 * i + 1) * math.pi / 1024)) * 256) for i in range(256)]
POW = [round(2048 * 2 ** (-(i + 1) / 256)) - 1024 for i in range(256)]

DT = [[0] * 32,
      [0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2,
       2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 8, 8, 8, 8],
      [1, 1, 1, 1, 2, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5,
       5, 6, 6, 7, 8, 8, 9, 10, 11, 12, 13, 14, 16, 16, 16, 16],
      [2, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7,
       8, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 20, 22, 22, 22, 22]]
FKT = [0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 3, 3, 3, 3, 3, 3]   # key code's low bits by fnum >> 7

EG_ROWS = [[0, 1, 0, 1, 0, 1, 0, 1], [0, 1, 0, 1, 1, 1, 0, 1], [0, 1, 1, 1, 0, 1, 1, 1],
           [0, 1, 1, 1, 1, 1, 1, 1], [1, 1, 1, 1, 1, 1, 1, 1], [1, 1, 1, 2, 1, 1, 1, 2],
           [1, 2, 1, 2, 1, 2, 1, 2], [1, 2, 2, 2, 1, 2, 2, 2], [2, 2, 2, 2, 2, 2, 2, 2],
           [2, 2, 2, 4, 2, 2, 2, 4], [2, 4, 2, 4, 2, 4, 2, 4], [2, 4, 4, 4, 2, 4, 4, 4],
           [4, 4, 4, 4, 4, 4, 4, 4], [4, 4, 4, 8, 4, 4, 4, 8], [4, 8, 4, 8, 4, 8, 4, 8],
           [4, 8, 8, 8, 4, 8, 8, 8], [8, 8, 8, 8, 8, 8, 8, 8]]


def eg_row(rate):
    """-> (shift, row of 8 increments) of an effective rate 0-63 (0: frozen)."""
    if rate == 0:
        return 0, [0] * 8
    if rate < 48:
        return 11 - (rate >> 2), EG_ROWS[rate & 3]
    if rate < 60:
        return 0, EG_ROWS[4 + rate - 48]
    return 0, EG_ROWS[16]


EG = [eg_row(r) for r in range(64)]

LFO_PERIOD = [108, 77, 71, 67, 62, 44, 8, 5]     # samples per LFO step (128 steps)
AMS_SHIFT = [8, 3, 1, 0]
# PM: the steps of the LFO's 8 positions by PMS and fnum bit (fmopn's lfo_pm_output)
PM_OUT = [
    [[0] * 8] * 7,
    [[0, 0, 0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0, 0, 0],
     [0, 0, 0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 1, 1, 1, 1], [0, 0, 0, 1, 1, 1, 2, 2],
     [0, 0, 1, 1, 2, 2, 3, 3]],
    [[0, 0, 0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0, 0, 0],
     [0, 0, 0, 0, 1, 1, 1, 1], [0, 0, 0, 1, 1, 1, 2, 2], [0, 0, 1, 1, 2, 2, 3, 3],
     [0, 0, 1, 2, 2, 3, 3, 4]],
]
PM_DEPTH = [0, 1, 2, 3, 4, 6, 12, 24]   # PMS -> scale (in 1/8 of the 7-bit table's units)

ADA_STEPS = [16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97,
             107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449,
             494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552]
ADA_INC = [-1, -1, -1, -1, 2, 5, 7, 9]
ADB_SCALE = [57, 57, 57, 57, 77, 102, 128, 153]

SSG_VOL = [0] + [round(32767 * 10 ** ((v - 31) * 1.5 / 20)) for v in range(1, 32)]


def att_to_vol(att):
    """Log attenuation (4.8 fixed, units of 1/256 of 6 dB) -> linear 13 bits."""
    if att >= 13 * 256:
        return 0
    return ((POW[att & 0xff] | 0x400) << 2) >> (att >> 8)


def op_out(phase10, att_env):
    """phase10: 10-bit phase (with modulation), att_env: 10-bit attenuation -> signed output."""
    p = phase10 & 0x3ff
    i = p & 0xff
    if p & 0x100:
        i ^= 0xff
    v = att_to_vol(SIN[i] + (att_env << 2))
    return -v if p & 0x200 else v


# --- FM -----------------------------------------------------------------------------------
ATTACK, DECAY, SUSTAIN, RELEASE = range(4)


class Op:
    def __init__(self):
        self.dt = self.mul = self.tl = self.ks = self.ar = self.d1r = self.am = 0
        self.d2r = self.sl = self.rr = self.ssg = 0
        self.phase = 0
        self.att = 0x3ff
        self.state = RELEASE
        self.key = 0
        self.ssg_inv = 0


class Chan:
    def __init__(self):
        self.fnum = self.block = self.latch = 0
        self.fb = self.alg = 0
        self.pan = 3
        self.ams = self.pms = 0
        self.ops = [Op() for _ in range(4)]   # in the order 1, 2, 3, 4
        self.fbh = [0, 0]


class Ym2610:
    def __init__(self, vrom_a=b"", vrom_b=b""):
        self.vrom_a, self.vrom_b = vrom_a, vrom_b
        self.ch = [Chan() for _ in range(4)]
        self.eg_cnt = 0
        self.eg_sub = 0
        self.lfo_on = 0
        self.lfo_freq = 0
        self.lfo_cnt = 0
        self.lfo_step = 0
        self.mode = 0                 # $27: channel 3 mode (A ch 2)
        self.regs = [bytearray(256), bytearray(256)]
        # SSG
        self.ssg_tone = [0, 0, 0]
        self.ssg_cnt = [0, 0, 0]
        self.ssg_out = [0, 0, 0]
        self.ssg_noise_p = 0
        self.ssg_noise_cnt = 0
        self.ssg_lfsr = 1
        self.ssg_mix = 0xff
        self.ssg_vol = [0, 0, 0]
        self.ssg_env_p = 0
        self.ssg_env_cnt = 0
        self.ssg_env_shape = 0
        self.ssg_env_step = 0
        self.ssg_env_hold = 0
        self.ssg_env_alt = 0
        self.ssg_env_att = 0
        self.ssg_frac = 0
        # ADPCM-A
        self.ada_tl = 0
        self.ada = [dict(on=0, pan=0, lev=0, start=0, end=0, pos=0, nib=0, acc=0, step=0)
                    for _ in range(6)]
        self.ada_sub = 0
        self.ada_out = [0, 0]
        # ADPCM-B
        self.adb = dict(on=0, rep=0, pan=3, start=0, end=0, dn=0, lev=0, pos=0, nib=0,
                        acc=0, prev=0, step=127, frac=0)

    # --- writes ---------------------------------------------------------------------------
    def write(self, port, reg, val):
        self.regs[port][reg] = val
        if port == 0 and reg < 0x10:
            self.ssg_write(reg, val)
        elif port == 0 and reg < 0x20:
            self.adb_write(reg, val)
        elif port == 1 and reg < 0x30:
            self.ada_write(reg, val)
        elif reg < 0x30:
            if port == 0:
                if reg == 0x22:
                    self.lfo_on = val >> 3 & 1
                    self.lfo_freq = val & 7
                    if not self.lfo_on:
                        self.lfo_step = 0
                elif reg == 0x27:
                    self.mode = val
                elif reg == 0x28:
                    c = val & 7
                    if c in (1, 2, 5, 6):
                        ch = self.ch[(c & 3) - 1 + (2 if c & 4 else 0)]
                        for i in range(4):
                            self.key_op(ch, ch.ops[i], val >> (4 + i) & 1)
        else:
            c = reg & 3
            if c == 0 or c == 3:
                return
            ch = self.ch[c - 1 + 2 * port]
            if reg < 0xa0:
                op = ch.ops[[0, 2, 1, 3][(reg >> 2) & 3]]
                f = reg & 0xf0
                if f == 0x30:
                    op.dt, op.mul = val >> 4 & 7, val & 15
                elif f == 0x40:
                    op.tl = val & 0x7f
                elif f == 0x50:
                    op.ks, op.ar = val >> 6, val & 31
                elif f == 0x60:
                    op.am, op.d1r = val >> 7, val & 31
                elif f == 0x70:
                    op.d2r = val & 31
                elif f == 0x80:
                    op.sl, op.rr = val >> 4, val & 15
                elif f == 0x90:
                    op.ssg = val & 15
            elif reg < 0xa4:
                ch.fnum = (ch.latch & 7) << 8 | val
                ch.block = ch.latch >> 3 & 7
            elif reg < 0xa8:
                ch.latch = val & 0x3f
            elif reg < 0xb0:
                pass                  # channel 3's extra frequencies (special mode)
            elif reg < 0xb4:
                ch.fb, ch.alg = val >> 3 & 7, val & 7
            elif reg < 0xb8:
                ch.pan, ch.ams, ch.pms = val >> 6, val >> 4 & 3, val & 7

    def key_op(self, ch, op, on):
        if on and not op.key:
            op.phase = 0
            op.state = ATTACK
            op.ssg_inv = 0
            if self.rate(ch, op, 2 * op.ar) >= 62:
                op.att = 0
        elif not on and op.key:
            op.state = RELEASE
        op.key = on

    # --- FM -------------------------------------------------------------------------------
    @staticmethod
    def keycode(ch):
        return ch.block << 2 | FKT[ch.fnum >> 7]

    def rate(self, ch, op, r):
        if r == 0:
            return 0
        return min(63, r + (self.keycode(ch) >> (3 - op.ks)))

    def phase_step(self, ch, op, pm):
        fnum = (ch.fnum << 1) + pm
        kc = self.keycode(ch)
        step = ((fnum << ch.block) >> 2) & 0x1ffff
        d = DT[op.dt & 3][kc]
        step = (step - d if op.dt & 4 else step + d) & 0x1ffff
        m = op.mul * 2 if op.mul else 1
        return (step * m) >> 1

    def eg_clock(self):
        self.eg_cnt += 1
        cnt = self.eg_cnt
        for ch in self.ch:
            for op in ch.ops:
                if op.state == ATTACK:
                    r = self.rate(ch, op, 2 * op.ar)
                elif op.state == DECAY:
                    r = self.rate(ch, op, 2 * op.d1r)
                elif op.state == SUSTAIN:
                    r = self.rate(ch, op, 2 * op.d2r)
                else:
                    r = self.rate(ch, op, 4 * op.rr + 2)
                sh, row = EG[r]
                if cnt & ((1 << sh) - 1):
                    continue
                inc = row[(cnt >> sh) & 7]
                if op.state == ATTACK:
                    if r >= 62:
                        op.att = 0
                    elif inc:
                        op.att += (~op.att * inc) >> 4
                    if op.att <= 0:
                        op.att = 0
                        op.state = DECAY
                else:
                    op.att = min(0x3ff, op.att + inc)
                if op.state == DECAY:
                    sl = 31 if op.sl == 15 else op.sl
                    if op.att >= sl << 5:
                        op.state = SUSTAIN

    def fm_sample(self):
        """One sample of the 4 FM channels -> (left, right)."""
        self.eg_sub += 1
        if self.eg_sub == 3:
            self.eg_sub = 0
            self.eg_clock()
        if self.lfo_on:
            self.lfo_cnt += 1
            if self.lfo_cnt >= LFO_PERIOD[self.lfo_freq]:
                self.lfo_cnt = 0
                self.lfo_step = (self.lfo_step + 1) & 127
        st = self.lfo_step
        lfo_am = (st if st < 64 else 127 - st) * 2      # 0..126
        left = right = 0
        for ch in self.ch:
            pm = 0
            if ch.pms and self.lfo_on:
                pos = (st >> 2) & 31        # 32 positions of PM
                q = pos & 7 if not pos & 8 else 7 - (pos & 7)
                v = 0
                for b in range(4, 11):
                    if ch.fnum >> b & 1:
                        v += PM_OUT[min(ch.pms, 2)][b - 4][q] if ch.pms <= 2 else 0
                pm = -v if pos & 16 else v
            amv = lfo_am >> AMS_SHIFT[ch.ams] if self.lfo_on else 0
            o = ch.ops
            atts = []
            for op in o:
                a = op.att
                if op.ssg & 8 and op.ssg_inv:
                    a = (0x200 - a) & 0x3ff
                a += op.tl << 3
                if op.am:
                    a += amv
                atts.append(min(a, 0x3ff))
            phs = []
            for op in o:
                phs.append(op.phase >> 10)
                op.phase = (op.phase + self.phase_step(ch, op, pm)) & 0xfffff
            fbm = (ch.fbh[0] + ch.fbh[1]) >> (10 - ch.fb) if ch.fb else 0
            o1 = op_out(phs[0] + fbm, atts[0])
            ch.fbh = [ch.fbh[1], o1]
            alg = ch.alg
            if alg == 0:
                o2 = op_out(phs[1] + (o1 >> 1), atts[1])
                o3 = op_out(phs[2] + (o2 >> 1), atts[2])
                out = op_out(phs[3] + (o3 >> 1), atts[3])
            elif alg == 1:
                o2 = op_out(phs[1], atts[1])
                o3 = op_out(phs[2] + ((o1 + o2) >> 1), atts[2])
                out = op_out(phs[3] + (o3 >> 1), atts[3])
            elif alg == 2:
                o2 = op_out(phs[1], atts[1])
                o3 = op_out(phs[2] + (o2 >> 1), atts[2])
                out = op_out(phs[3] + ((o1 + o3) >> 1), atts[3])
            elif alg == 3:
                o2 = op_out(phs[1] + (o1 >> 1), atts[1])
                o3 = op_out(phs[2], atts[2])
                out = op_out(phs[3] + ((o2 + o3) >> 1), atts[3])
            elif alg == 4:
                o2 = op_out(phs[1] + (o1 >> 1), atts[1])
                o3 = op_out(phs[2], atts[2])
                out = o2 + op_out(phs[3] + (o3 >> 1), atts[3])
            elif alg == 5:
                m = o1 >> 1
                out = (op_out(phs[1] + m, atts[1]) + op_out(phs[2] + m, atts[2])
                       + op_out(phs[3] + m, atts[3]))
            elif alg == 6:
                o2 = op_out(phs[1] + (o1 >> 1), atts[1])
                out = o2 + op_out(phs[2], atts[2]) + op_out(phs[3], atts[3])
            else:
                out = (o1 + op_out(phs[1], atts[1]) + op_out(phs[2], atts[2])
                       + op_out(phs[3], atts[3]))
            out = max(-8192, min(8191, out))
            if ch.pan & 2:
                left += out
            if ch.pan & 1:
                right += out
        return left, right

    # --- SSG ------------------------------------------------------------------------------
    def ssg_write(self, reg, val):
        if reg < 6:
            c = reg >> 1
            r = self.regs[0]
            self.ssg_tone[c] = (r[2 * c + 1] & 15) << 8 | r[2 * c]
        elif reg == 6:
            self.ssg_noise_p = val & 31
        elif reg == 7:
            self.ssg_mix = val
        elif reg < 11:
            self.ssg_vol[reg - 8] = val & 31
        elif reg < 13:
            r = self.regs[0]
            self.ssg_env_p = r[12] << 8 | r[11]
        elif reg == 13:
            self.ssg_env_shape = val & 15
            self.ssg_env_step = 0
            self.ssg_env_hold = 0
            self.ssg_env_cnt = 0
            self.ssg_env_alt = 0
            self.ssg_env_att = 0 if val & 4 else 31

    def ssg_tick(self):
        """One tick of the SSG's counters (clock / 32: 250 kHz with an 8 MHz clock / 4 / 8)."""
        for c in range(3):
            self.ssg_cnt[c] += 1
            if self.ssg_cnt[c] >= max(1, self.ssg_tone[c]):
                self.ssg_cnt[c] = 0
                self.ssg_out[c] ^= 1
        self.ssg_noise_cnt += 1
        if self.ssg_noise_cnt >= 2 * max(1, self.ssg_noise_p):
            self.ssg_noise_cnt = 0
            b = (self.ssg_lfsr ^ (self.ssg_lfsr >> 3)) & 1
            self.ssg_lfsr = (self.ssg_lfsr >> 1) | (b << 16)
        self.ssg_env_cnt += 1
        if self.ssg_env_cnt >= 2 * max(1, self.ssg_env_p):
            self.ssg_env_cnt = 0
            if not self.ssg_env_hold:
                self.ssg_env_step += 1
                if self.ssg_env_step >= 32:
                    s = self.ssg_env_shape
                    if not s & 8 or s & 1:
                        self.ssg_env_hold = 1
                        self.ssg_env_step = 31
                        if not s & 8:
                            self.ssg_env_alt = 0 if s & 4 else 1   # ends at 0
                            self.ssg_env_att = 0
                            return
                        if s & 2:
                            self.ssg_env_alt ^= 1
                    else:
                        self.ssg_env_step = 0
                        if s & 2:
                            self.ssg_env_alt ^= 1
                up = (self.ssg_env_shape >> 2 & 1) ^ self.ssg_env_alt
                self.ssg_env_att = self.ssg_env_step if up else 31 - self.ssg_env_step

    def ssg_sample(self):
        """One sample at clock / 144 (4.5 SSG ticks) -> mono."""
        self.ssg_frac += 9
        while self.ssg_frac >= 2:
            self.ssg_frac -= 2
            self.ssg_tick()
        out = 0
        noise = self.ssg_lfsr & 1
        for c in range(3):
            t = self.ssg_out[c] | (self.ssg_mix >> c & 1)
            n = noise | (self.ssg_mix >> (c + 3) & 1)
            if t & n:
                v = self.ssg_vol[c]
                lev = self.ssg_env_att if v & 16 else (v & 15) * 2 + 1 if v & 15 else 0
                out += SSG_VOL[lev]
        return out

    # --- ADPCM-A --------------------------------------------------------------------------
    def ada_write(self, reg, val):
        if reg == 0:
            for i in range(6):
                if val >> i & 1:
                    c = self.ada[i]
                    if val & 0x80:
                        c["on"] = 0
                    else:
                        c["on"] = 1
                        c["pos"] = c["start"] << 9      # nibble address
                        c["acc"] = 0
                        c["step"] = 0
        elif reg == 1:
            self.ada_tl = val & 0x3f
        elif 8 <= reg < 0x0e:
            c = self.ada[reg - 8]
            c["pan"], c["lev"] = val >> 6, val & 31
        elif 0x10 <= reg < 0x30:
            i = reg & 7
            if i > 5:
                return
            r = self.regs[1]
            c = self.ada[i]
            c["start"] = r[0x18 + i] << 8 | r[0x10 + i]
            c["end"] = r[0x28 + i] << 8 | r[0x20 + i]

    def ada_sample(self):
        """One sample of the 6 channels (clock / 432) -> (left, right)."""
        left = right = 0
        for c in self.ada:
            if not c["on"]:
                continue
            pos = c["pos"]
            byte = pos >> 1
            if byte >= len(self.vrom_a):
                c["on"] = 0
                continue
            d = self.vrom_a[byte]
            n = d >> 4 if not pos & 1 else d & 15
            c["pos"] = pos + 1
            s = ADA_STEPS[c["step"]]
            delta = (2 * (n & 7) + 1) * s >> 3
            if n & 8:
                delta = -delta
            c["acc"] = (c["acc"] + delta) & 0xfff
            c["step"] = max(0, min(48, c["step"] + ADA_INC[n & 7]))
            if (c["pos"] >> 9) > c["end"]:
                c["on"] = 0
            vol = (c["lev"] ^ 31) + (self.ada_tl ^ 63)
            if vol >= 63:
                continue
            acc = c["acc"] - 0x1000 if c["acc"] & 0x800 else c["acc"]
            v = ((acc << 4) * (15 - (vol & 7))) >> (5 + (vol >> 3))
            v &= ~3
            if c["pan"] & 2:
                left += v
            if c["pan"] & 1:
                right += v
        return left, right

    # --- ADPCM-B --------------------------------------------------------------------------
    def adb_write(self, reg, val):
        b = self.adb
        r = self.regs[0]
        if reg == 0x10:
            if val & 0x80:
                b["on"] = 1
                b["pos"] = b["start"] << 9
                b["acc"] = b["prev"] = 0
                b["step"] = 127
                b["frac"] = 0
            if val & 1:
                b["on"] = 0
            b["rep"] = val >> 4 & 1
        elif reg == 0x11:
            b["pan"] = val >> 6
        elif reg in (0x12, 0x13):
            b["start"] = r[0x13] << 8 | r[0x12]
        elif reg in (0x14, 0x15):
            b["end"] = r[0x15] << 8 | r[0x14]
        elif reg in (0x19, 0x1a):
            b["dn"] = r[0x1a] << 8 | r[0x19]
        elif reg == 0x1b:
            b["lev"] = val

    def adb_sample(self):
        b = self.adb
        if not b["on"]:
            return 0, 0
        b["frac"] += b["dn"]
        while b["frac"] >= 0x10000:
            b["frac"] -= 0x10000
            pos = b["pos"]
            byte = pos >> 1
            if byte >= len(self.vrom_b):
                b["on"] = 0
                return 0, 0
            d = self.vrom_b[byte]
            n = d >> 4 if not pos & 1 else d & 15
            b["pos"] = pos + 1
            b["prev"] = b["acc"]
            delta = ((2 * (n & 7) + 1) * b["step"]) >> 3
            b["acc"] = max(-32768, min(32767, b["acc"] - delta if n & 8 else b["acc"] + delta))
            b["step"] = max(127, min(24576, (b["step"] * ADB_SCALE[n & 7]) >> 6))
            if (b["pos"] >> 9) > b["end"]:
                if b["rep"]:
                    b["pos"] = b["start"] << 9
                    b["acc"] = 0
                    b["step"] = 127
                else:
                    b["on"] = 0
        t = b["frac"] / 65536
        v = int((b["prev"] * (1 - t) + b["acc"] * t) * b["lev"]) >> 8
        return (v if b["pan"] & 2 else 0), (v if b["pan"] & 1 else 0)

    # --- run ------------------------------------------------------------------------------
    def run(self, n):
        """n samples at clock / 144 -> dict of numpy arrays: fm (n, 2), ssg (n,), ada (n, 2),
        adb (n, 2)."""
        fm = np.zeros((n, 2), np.int32)
        ssg = np.zeros(n, np.int32)
        ada = np.zeros((n, 2), np.int32)
        adb = np.zeros((n, 2), np.int32)
        for i in range(n):
            fm[i] = self.fm_sample()
            ssg[i] = self.ssg_sample()
            self.ada_sub += 1
            if self.ada_sub == 3:
                self.ada_sub = 0
                self.ada_out = self.ada_sample()
            ada[i] = self.ada_out
            adb[i] = self.adb_sample()
        return dict(fm=fm, ssg=ssg, ada=ada, adb=adb)


def mix(parts, g_fm=1.0, g_ssg=1.0, g_ada=1.0, g_adb=1.0):
    """The parts of run() -> float stereo (n, 2), gains by part."""
    s = parts["ssg"][:, None].astype(float)
    return (g_fm * parts["fm"] + g_ssg * s + g_ada * parts["ada"] + g_adb * parts["adb"])
