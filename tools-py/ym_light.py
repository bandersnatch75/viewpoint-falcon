#!/usr/bin/env python3
"""The YM2610 as the Falcon plays it, in integers, to the bit:
- Host: the 68030's side (src/snd.i): register writes (at the current event's block) -> words for
  the DSP: ready values (phase increments, envelope rates, gains), the ADPCM data streamed, the
  ADPCM end flags (port 6);
- Dsp: the DSP's side (make_ym.py -> build/ym.a56): the words -> samples at 24 585 Hz.
The reference for the sound itself is ym2610.py (the chip, checked against MAME).

The DSP synthesises by blocks of 16 samples. A frame (one VBL) = N blocks: the 68030 sends a header,
the number of words, the ADPCM data, then the messages in time order. The DSP starts a frame only
once all its words are in. Words (24 bits):
  $F0nnnn len   frame of nnnn blocks to the DAC ($F1nnnn: the samples go back to the 68030, 2 words
                per sample, for the tests)
  $01ssss       TIME: the next messages before block s of the frame
  $02aaaa v     STORE v at X:aaaa          $03aaaa v   STORE v at Y:aaaa
  $04ccnn w..   DATA: nn words (1-255) into the ring of ADPCM channel cc (0-5 A, 6 B)
Key on / off and the ADPCM starts are STOREs (state, phase, accumulator...).
"""
import math

import ym2610 as Y

FS = 25175000 / 1024            # 24584.96 Hz: the codec's 25.175 MHz / 256 / 4
BLOCK = 16
EG_CPB = BLOCK * (Y.CLOCK / 432) / FS      # envelope clocks per block (12.05)
C_ATT = 1 << 12                 # one step of attenuation (att << 12)
ATT_MAX = 1023 << 12
INCA = round((Y.CLOCK / 432) / FS * (1 << 23))     # ADPCM-A: nibbles per sample, 23-bit fraction
STEPB_M = 37023                 # ADPCM-B: step (1/2^21 nibble per sample) = delta-N x M >> 9
K_SSG = round((1 << 24) * (Y.CLOCK / 64) / FS)     # SSG tone: inc = K_SSG / TP
FM_K = 2128                     # FM: inc = sm x 4 + (sm x FM_K) >> 12 (x 4.5195: 2^21 / 2^20 x 55556 / FS)
RING_A = 512                    # words per ADPCM-A ring
RING_B = 1024
MARGIN = 6                      # bytes sent beyond the exact need
PAD = 0x08                      # beyond a sample's end: nibbles 0, 8 (+-, the accumulator stays)

# gains measured against MAME (ym2610.py's parts, 16-bit output)
G_FM, G_ADA, G_ADB, G_SSG = 0.4845, 0.965, 0.447, 0.0614

# --- the DSP's memory -----------------------------------------------------------------------
T0 = 0x00                       # X: T1-T4 at $01-$04 (outputs of the operators)
V_MP, V_END, V_NB, V_BLK, V_RD, V_WP, V_W16, V_MODE, V_LEN2, MASK = range(0x05, 0x0f)
V_WPA = 0x10                    # X: write positions of the 7 ADPCM rings
XA = 0x20                       # X: ADPCM channel a (0-5, 6 = B): on, ph, acc, row, rp, -, gl, gr
YA = 0x20                       # Y: ADPCM-A channel a: rest of the word, position in it (0-5)
YB = 0x2c                       # Y: ADPCM-B: step, prev, inc, rest of the word, position
XS = 0x17                       # X: SSG: inc 0-2, gain 0-2, tone 0-2 (short addresses)
YS = 0x31                       # Y: SSG phases
GLR = 0x38                      # Y: FM mix: gl, gr of the 4 channels
LBUF, RBUF, TB = 0x60, 0x60, 0x70   # X: L, Y: R (16 each), X: one channel's 16 samples
XC = 0x80                       # X: FM channel c at XC + 16c: P2, P1, ph1, g1, ... ph4, g4, alg
YC = 0x00                       # Y: FM channel c at YC + 8c: F, inc1-4
FOUT = 0xc0                     # X: the 4 channels' 16 samples
EGB = 0x80                      # Y: operator o at EGB + 8o: att, st, am, d1, d2, rr, slq, tl
SINT, GAINT, ADTAB = 0x1000, 0x1400, 0x1800    # Y: sine, gains; X/Y: ADPCM-A deltas / next rows
ADFLAG = 0x1c00                 # X: new word flags (6)
ADBC = 0x1c10                   # X: ADPCM-B +-(2k+1)/16, Y: scale / 128 (16)
DACRING, INR = 0x1000, 0x2000   # X: the DAC's ring (2048), the input ring (4096)
RING_BASE = [0x3000 + RING_A * a for a in range(6)] + [0x3c00]


def frac(x):
    return max(-(1 << 23), min((1 << 23) - 1, round(x * (1 << 23))))


def s24(v):
    v &= 0xffffff
    return v - (1 << 24) if v & 0x800000 else v


def sat(v):
    return max(-(1 << 23), min((1 << 23) - 1, v))


# --- tables -----------------------------------------------------------------------------------
SINT_T = [Y.op_out(i, 0) * 1024 for i in range(1024)]
GAINT_T = [min((1 << 23) - 1, round(2 ** (-i / 64) * (1 << 23))) if i < 832 else 0
           for i in range(1024)]


def _avg_inc(r):
    sh, row = Y.EG[r]
    return sum(row) / 8 / (1 << sh)


def _att_mul(r):
    if r >= 62:
        return 0
    if r == 0:
        return (1 << 23) - 1
    sh, row = Y.EG[r]
    lg = sum(math.log(1 - i / 16) for i in row) / 8 / (1 << sh)
    return min((1 << 23) - 1, round(math.exp(lg * EG_CPB) * (1 << 23)))


DECK = [min(ATT_MAX, round(_avg_inc(r) * EG_CPB * C_ATT)) for r in range(64)]
ATTK = [_att_mul(r) for r in range(64)]
ADA_D, ADA_N = [], []
for _r in range(49):
    for _n in range(16):
        _d = (2 * (_n & 7) + 1) * Y.ADA_STEPS[_r] >> 3
        ADA_D.append(s24((-_d if _n & 8 else _d) << 12))
        ADA_N.append(max(0, min(48, _r + Y.ADA_INC[_n & 7])))
ADA_G = [frac((15 - (v & 7)) * G_ADA / (1 << (5 + (v >> 3)))) if v < 63 else 0 for v in range(96)]
ADB_C = [frac((2 * k + 1) / 16) for k in range(8)]
ADB_S = [frac(s / 256) for s in Y.ADB_SCALE]       # x step, then x 4: scale / 64
SSG_G = [frac(Y.SSG_VOL[v] * G_SSG / 32768) for v in range(32)]
G_FM_MIX = frac(G_FM * 8192 / 32768 * 4)        # the FM channels are stored / 4
ADB_G = [frac(lv / 256 * G_ADB) for lv in range(256)]

ALGS = {  # algorithm -> modulators of the operators 1-4
    0: ([], [1], [2], [3]), 1: ([], [], [1, 2], [3]), 2: ([], [], [2], [1, 3]),
    3: ([], [1], [], [2, 3]), 4: ([], [1], [], [3]), 5: ([], [1], [1], [1]),
    6: ([], [1], [], []), 7: ([], [], [], [])}
CARRIERS = {0: [4], 1: [4], 2: [4], 3: [4], 4: [2, 4], 5: [2, 3, 4], 6: [2, 3, 4], 7: [1, 2, 3, 4]}


def fm_inc(fnum, block, dt, mul):
    kc = block << 2 | Y.FKT[fnum >> 7]
    step = ((fnum << 1 << block) >> 2) & 0x1ffff
    d = Y.DT[dt & 3][kc]
    step = (step - d if dt & 4 else step + d) & 0x1ffff
    sm = (step * (mul * 2 if mul else 1)) >> 1
    return ((sm << 2) + ((sm * FM_K) >> 12)) & 0xffffff


# --- the 68030's side ---------------------------------------------------------------------------
class Host:
    def __init__(self, vrom):
        self.vrom = vrom
        self.regs = [bytearray(256), bytearray(256)]
        self.data = []            # (channel, words) of the frame's DATA part
        self.msgs = []            # (block, seq, words)
        self.seq = 0
        self.stamp = 0            # block of the current event in the frame
        self.frame_base = 0       # absolute block of the frame's start
        self.sent = {}
        self.keys = [0] * 16
        self.fm = [dict(fnum=0, block=0, latch=0) for _ in range(4)]
        self.ch = [dict(on=0, src=0, lenb=0, nib=0, frac=0, t=0, sent=0) for _ in range(7)]
        self.wp = [0] * 7         # ring write positions (words from the base)
        self.stepb = 0
        self.flags6 = 0

    # --- messages
    def store(self, space, addr, val, force=False, blk=None):
        val &= 0xffffff
        if not force and self.sent.get((space, addr)) == val:
            return
        self.sent[(space, addr)] = val
        b = self.stamp if blk is None else blk - self.frame_base
        self.msgs.append((b, self.seq, [(0x020000 if space == "x" else 0x030000) | addr, val]))
        self.seq += 1

    def now(self):
        return self.frame_base + self.stamp

    # --- registers
    def write(self, port, reg, val):
        self.regs[port][reg] = val
        if port == 0 and reg < 0x10:
            self.ssg(reg)
        elif port == 0 and reg < 0x20:
            self.adpcm_b(reg, val)
        elif port == 1 and reg < 0x30:
            self.adpcm_a(reg, val)
        elif reg < 0x30:
            if port == 0 and reg == 0x28:
                c = val & 7
                if c in (1, 2, 5, 6):
                    ch = (c & 3) - 1 + (2 if c & 4 else 0)
                    for i in range(4):
                        k = val >> (4 + i) & 1
                        o = ch * 4 + i
                        if k != self.keys[o]:
                            self.keys[o] = k
                            self.store("y", EGB + 8 * o + 1, 0 if k else 3, force=True)
                            if k:
                                self.store("x", XC + 16 * ch + 2 + 2 * i, 0, force=True)
        else:
            c = reg & 3
            if c in (0, 3):
                return
            ch = c - 1 + 2 * port
            if reg < 0xa0:
                self.fm_op(ch, [0, 2, 1, 3][(reg >> 2) & 3])
            elif reg < 0xa4:
                f = self.fm[ch]
                f["fnum"] = (f["latch"] & 7) << 8 | val
                f["block"] = f["latch"] >> 3 & 7
                for op in range(4):
                    self.fm_op(ch, op)
            elif reg < 0xa8:
                self.fm[ch]["latch"] = val & 0x3f
            elif 0xb0 <= reg < 0xb4:
                self.store("x", XC + 16 * ch + 10, val & 7)
                fb = val >> 3 & 7
                self.store("y", YC + 8 * ch, (1 << (3 + fb)) if fb else 0)
            elif 0xb4 <= reg < 0xb8:
                self.store("y", GLR + 2 * ch, G_FM_MIX if val & 0x80 else 0)
                self.store("y", GLR + 2 * ch + 1, G_FM_MIX if val & 0x40 else 0)

    def opreg(self, ch, op, base):
        port, c = (0, ch + 1) if ch < 2 else (1, ch - 1)
        return self.regs[port][base + [0, 8, 4, 12][op] + c]

    def fm_op(self, ch, op):
        f = self.fm[ch]
        kc = f["block"] << 2 | Y.FKT[f["fnum"] >> 7]
        r30, r40, r50, r60, r70, r80 = (self.opreg(ch, op, b) for b in range(0x30, 0x90, 0x10))
        self.store("y", YC + 8 * ch + 1 + op, fm_inc(f["fnum"], f["block"], r30 >> 4, r30 & 15))
        ks = r50 >> 6

        def rate(r):
            return min(63, r + (kc >> (3 - ks))) if r else 0
        b = EGB + 8 * (ch * 4 + op)
        self.store("y", b + 2, ATTK[rate(2 * (r50 & 31))])
        self.store("y", b + 3, DECK[rate(2 * (r60 & 31))])
        self.store("y", b + 4, DECK[rate(2 * (r70 & 31))])
        self.store("y", b + 5, DECK[rate(4 * (r80 & 15) + 2)])
        sl = r80 >> 4
        self.store("y", b + 6, (31 if sl == 15 else sl) << 5 << 12)
        self.store("y", b + 7, (r40 & 0x7f) << 3)

    def ssg(self, reg):
        r = self.regs[0]
        if reg < 6:
            c = reg >> 1
            tp = (r[2 * c + 1] & 15) << 8 | r[2 * c]
            self.store("x", XS + c, K_SSG // max(1, tp))
        elif reg == 7 or 8 <= reg < 11:
            for c in range(3):
                v = r[8 + c]
                lev = 31 if v & 16 else ((v & 15) * 2 + 1 if v & 15 else 0)
                tone_on = not r[7] >> c & 1
                noise_on = not r[7] >> (c + 3) & 1
                # tone and noise off: a constant level; the noise alone (not used): silent
                self.store("x", XS + 3 + c, SSG_G[lev] if tone_on or not noise_on else 0)
                self.store("x", XS + 6 + c, 1 if tone_on else 0)

    def adpcm_a(self, reg, val):
        r = self.regs[1]
        if reg == 0:
            for a in range(6):
                if val >> a & 1:
                    if val & 0x80:
                        self.stop(a)
                    else:
                        start = (r[0x18 + a] << 8 | r[0x10 + a]) << 8
                        end = ((r[0x28 + a] << 8 | r[0x20 + a]) << 8) + 0x100
                        self.start(a, start, end)
        elif reg == 1 or 8 <= reg < 0x0e:
            for a in (range(6) if reg == 1 else [reg - 8]):
                lv = r[8 + a]
                g = ADA_G[(lv & 31 ^ 31) + (r[1] & 63 ^ 63)]
                self.store("x", XA + 8 * a + 6, g if lv & 0x80 else 0)
                self.store("x", XA + 8 * a + 7, g if lv & 0x40 else 0)

    def adpcm_b(self, reg, val):
        r = self.regs[0]
        if reg == 0x10:
            if val & 0x80:
                start = (r[0x13] << 8 | r[0x12]) << 8
                end = ((r[0x15] << 8 | r[0x14]) << 8) + 0x100
                self.start(6, start, end)
            if val & 1:
                self.stop(6)
        elif reg in (0x19, 0x1a):
            self.account(6, self.now())
            self.check_end(6, self.now())
            self.stepb = ((r[0x1a] << 8 | r[0x19]) * STEPB_M) >> 9
            self.store("y", YB + 2, self.stepb)
        elif reg in (0x11, 0x1b):
            g = ADB_G[r[0x1b]]
            self.store("x", XA + 8 * 6 + 6, g if r[0x11] & 0x80 else 0)
            self.store("x", XA + 8 * 6 + 7, g if r[0x11] & 0x40 else 0)

    # --- ADPCM streaming
    def rate(self, a):
        return (INCA, 23) if a < 6 else (self.stepb, 21)

    def account(self, a, t):
        """Nibbles decoded by channel a up to block t (exactly: the DSP's phase)."""
        c = self.ch[a]
        if c["on"] and t > c["t"]:
            inc, sh = self.rate(a)
            c["frac"] += (t - c["t"]) * BLOCK * inc
            c["nib"] += c["frac"] >> sh
            c["frac"] &= (1 << sh) - 1
        if t > c["t"]:
            c["t"] = t

    def find_end(self, a, upto):
        """The block where channel a has decoded its last nibble (from its count at block t,
        simulated block by block up to block upto), or None: the 68030 does the same."""
        c = self.ch[a]
        inc, sh = self.rate(a)
        left = 2 * c["lenb"] - c["nib"]
        if left <= 0:
            return c["t"]
        f = c["frac"]
        for t in range(c["t"] + 1, upto + 1):
            f += BLOCK * inc
            if f >> sh >= left:
                return t
        return None

    def check_end(self, a, upto):
        """Channel a stopped at its end if that is at block upto or before."""
        c = self.ch[a]
        if not c["on"]:
            return
        e = self.find_end(a, upto)
        if e is not None:
            self.topup(a, e)
            self.store("x", XA + 8 * a, 0, force=True, blk=max(e, self.frame_base))
            c["on"] = 0
            self.flags6 |= (1 << a) if a < 6 else 0x80

    def topup(self, a, t):
        """DATA for channel a: whole words up to what it decodes at block t, plus the margin
        (the bytes after the sample's end: PAD)."""
        c = self.ch[a]
        if not c["on"]:
            return
        self.account(a, t)
        need = ((c["nib"] + 1) // 2 + MARGIN + 2) // 3 * 3
        while c["sent"] < need:
            f = []
            for i in range(c["src"] + c["sent"], c["src"] + c["sent"] + 3):
                f.append(self.vrom[i] if i < c["src"] + c["lenb"] else PAD)
            c["sent"] += 3
            self.push(a, f[0] << 16 | f[1] << 8 | f[2])

    def push(self, a, w):
        d = self.data
        if not d or d[-1][0] != a or len(d[-1][1]) == 255:
            d.append((a, []))
        d[-1][1].append(w)
        self.wp[a] = (self.wp[a] + 1) % (RING_A if a < 6 else RING_B)

    def start(self, a, start, end):
        c = self.ch[a]
        t = self.now()
        self.check_end(a, t)
        if c["on"]:
            self.topup(a, t)
        c.update(on=1, src=start, lenb=max(0, end - start), sent=0, nib=0, frac=0, t=t)
        self.flags6 &= ~((1 << a) if a < 6 else 0x80)
        xb = XA + 8 * a
        self.store("x", xb + 4, RING_BASE[a] + self.wp[a], force=True)
        self.store("x", xb + 1, 0, force=True)
        self.store("x", xb + 2, 0, force=True)
        if a < 6:
            self.store("x", xb + 3, ADTAB, force=True)
            self.store("y", YA + 2 * a + 1, 0, force=True)
        else:
            self.store("y", YB + 0, 127 << 8, force=True)
            self.store("y", YB + 1, 0, force=True)
            self.store("y", YB + 4, 0, force=True)
        self.store("x", xb, 1, force=True)

    def stop(self, a):
        c = self.ch[a]
        t = self.now()
        self.check_end(a, t)
        if c["on"]:
            self.topup(a, t)
            self.store("x", XA + 8 * a, 0, force=True)
            c["on"] = 0

    def port6(self):
        for a in range(7):
            self.check_end(a, self.now())
        return self.flags6

    def frame(self, nblocks, render=False):
        """The frame's words (its events done); the next frame starts nblocks later."""
        end = self.frame_base + nblocks
        for a in range(7):
            self.check_end(a, end - 1)
            self.topup(a, end)
        words = []
        for a, w in self.data:
            words += [0x040000 | a << 8 | len(w)] + w
        last = -1
        for b, _, w in sorted(self.msgs):
            if b != last:
                words.append(0x010000 | b)
                last = b
            words += w
        out = [(0xf10000 if render else 0xf00000) | nblocks, len(words)] + words
        self.data, self.msgs = [], []
        self.frame_base = end
        self.stamp = 0
        return out


# --- the DSP's side -----------------------------------------------------------------------------
class Dsp:
    def __init__(self):
        self.x = [0] * 0x4000
        self.y = [0] * 0x4000
        for i, v in enumerate(SINT_T):
            self.y[SINT + i] = v & 0xffffff
        for i, v in enumerate(GAINT_T):
            self.y[GAINT + i] = v
        for i in range(len(ADA_D)):
            self.x[ADTAB + i] = ADA_D[i] & 0xffffff
            self.y[ADTAB + i] = ADTAB + 16 * ADA_N[i]
        for k in range(6):
            self.x[ADFLAG + k] = 1 if k == 0 else 0
        self.x[MASK] = 0x3ff
        for n in range(16):
            self.x[ADBC + n] = ADB_C[n & 7]
            self.y[ADBC + n] = ADB_S[n & 7]
        for o in range(16):
            self.y[EGB + 8 * o] = ATT_MAX
            self.y[EGB + 8 * o + 1] = 3
        for a in range(7):
            self.x[V_WPA + a] = RING_BASE[a]
        self.hook = None          # (tests) called on each STORE to X: hook(addr, value)

    def run(self, words):
        """Words of whole frames -> list of (left, right) 16-bit samples."""
        out = []
        i = 0
        x, y = self.x, self.y
        while i < len(words):
            assert words[i] >> 18 == 0xf0 >> 2, hex(words[i])
            nb, n = words[i] & 0xffff, words[i + 1]
            if words[i] & 0x20000:            # $F2: the dump (tests)
                i += 2
                continue
            body = words[i + 2:i + 2 + n]
            i += 2 + n
            j = 0
            for blk in range(nb + 1):
                while j < len(body):
                    w = body[j]
                    t = w >> 16
                    if t == 1:
                        if (w & 0xffff) > blk:
                            break
                        j += 1
                    elif t == 2:
                        x[w & 0xffff] = body[j + 1] & 0xffffff
                        if self.hook:
                            self.hook(w & 0xffff, body[j + 1])
                        j += 2
                    elif t == 3:
                        y[w & 0xffff] = body[j + 1] & 0xffffff
                        j += 2
                    elif t == 4:
                        a, k = w >> 8 & 0xff, w & 0xff
                        size = RING_A if a < 6 else RING_B
                        base = RING_BASE[a]
                        p = x[V_WPA + a]
                        for v in body[j + 1:j + 1 + k]:
                            x[p] = v
                            p = base + (p - base + 1) % size
                        x[V_WPA + a] = p
                        j += 1 + k
                    else:
                        j += 1
                if blk < nb:
                    out += self.block()
        return out

    # --- one block
    def block(self):
        L = [0] * 16
        R = [0] * 16
        self.eg()
        fout = [self.fm(c) for c in range(4)]
        for a in range(6):
            if self.x[XA + 8 * a]:
                self.mix(self.ada(a), a, L, R)
        if self.x[XA + 48]:
            self.mix(self.adb(), 6, L, R)
        self.ssg(L, R)
        y = self.y
        for i in range(16):
            al, ar = L[i] << 24, R[i] << 24
            for c in range(4):
                v = s24(fout[c][i])
                al += 2 * v * y[GLR + 2 * c]
                ar += 2 * v * y[GLR + 2 * c + 1]
            L[i], R[i] = sat(al >> 24), sat(ar >> 24)
        return [(l >> 8, r >> 8) for l, r in zip(L, R)]

    def eg(self):
        x, y = self.x, self.y
        for o in range(16):
            b = EGB + 8 * o
            att, st = s24(y[b]), y[b + 1]
            if st == 0:
                full = 2 * (att + C_ATT) * s24(y[b + 2]) - (C_ATT << 24)
                if full > 0:
                    att = full >> 24
                else:
                    att, st = 0, 1
            else:
                att = min(ATT_MAX, att + s24(y[b + 2 + st]))
                if st == 1 and att >= s24(y[b + 6]):
                    st = 2
            y[b], y[b + 1] = att & 0xffffff, st
            idx = min(1023, (att >> 12) + s24(y[b + 7]))
            x[XC + 16 * (o >> 2) + 3 + 2 * (o & 3)] = y[GAINT + idx]

    def fm(self, c):
        x, y = self.x, self.y
        xb, yb = XC + 16 * c, YC + 8 * c
        if not any(x[xb + 3 + 2 * k] for k in range(4)):
            return [0] * 16
        alg = x[xb + 10] & 7
        mods, carr = ALGS[alg], CARRIERS[alg]
        F = s24(y[yb])
        res = []
        for i in range(16):
            outs = [0] * 5
            full = 0
            for k in range(1, 5):
                ph = (x[xb + 2 * k] + y[yb + k]) & 0xffffff
                x[xb + 2 * k] = ph
                b = 2 * s24(ph) * 4096
                if k == 1:
                    b += 2 * s24(x[xb]) * F + 2 * s24(x[xb + 1]) * F
                for m in mods[k - 1]:
                    b += 2 * outs[m] * 4096
                idx = (b >> 24) & 1023
                full = 2 * s24(SINT_T[idx]) * x[xb + 1 + 2 * k]
                outs[k] = full >> 24
                if k == 1:
                    x[xb], x[xb + 1] = x[xb + 1], outs[1] & 0xffffff
            a = full + (sum(outs[k] for k in carr[:-1]) << 24)
            res.append(sat(a >> 26) & 0xffffff)
        return res

    def ada(self, a):
        x, y = self.x, self.y
        xb, yb = XA + 8 * a, YA + 2 * a
        ph, acc, row, rp = x[xb + 1], x[xb + 2], x[xb + 3], x[xb + 4]
        word, k = y[yb], y[yb + 1]
        base = RING_BASE[a]
        tb = []
        for i in range(16):
            ph += INCA
            if ph >= 1 << 23:
                ph -= 1 << 23
                flag = x[ADFLAG + k]
                k = (k + 1) % 6
                if flag:
                    word = x[rp]
                    rp = base + (rp - base + 1) % RING_A
                n = (word >> 20) & 15
                word = (word << 4) & 0xffffff
                acc = (acc + x[row + n]) & 0xffffff
                row = y[row + n]
            tb.append(acc)
        x[xb + 1], x[xb + 2], x[xb + 3], x[xb + 4] = ph, acc, row, rp
        y[yb], y[yb + 1] = word, k
        return tb

    def adb(self):
        x, y = self.x, self.y
        xb = XA + 48
        pos, rp, k = x[xb + 1], x[xb + 4], y[YB + 4]
        base = RING_BASE[6]
        tb = []
        for i in range(16):
            pos += y[YB + 2]
            while pos >= 1 << 21:
                pos -= 1 << 21
                flag = x[ADFLAG + k]
                k = (k + 1) % 6
                if flag:
                    y[YB + 3] = x[rp]
                    rp = base + (rp - base + 1) % RING_B
                n = (y[YB + 3] >> 20) & 15
                y[YB + 3] = (y[YB + 3] << 4) & 0xffffff
                step = s24(y[YB])
                acc = s24(x[xb + 2])
                y[YB + 1] = acc & 0xffffff
                d = ((4 * step * s24(x[ADBC + n])) >> 24) & 0xffff00     # the chip's integers
                x[xb + 2] = (sat(acc - d if n & 8 else acc + d) & 0xffff00)
                s = 8 * step * s24(y[ADBC + n])
                if s < (127 * 256) << 24:
                    step = 127 * 256
                elif s > (24576 * 256) << 24:
                    step = 24576 * 256
                else:
                    step = (s >> 24) & 0xffff00
                y[YB] = step
            f = pos << 2
            prev, acc = s24(y[YB + 1]), s24(x[xb + 2])
            v = ((prev << 24) - 2 * f * prev + 2 * f * acc) >> 24
            tb.append(v & 0xffffff)
        x[xb + 1], x[xb + 4], y[YB + 4] = pos, rp, k
        return tb

    def mix(self, tb, a, L, R):
        gl, gr = self.x[XA + 8 * a + 6], self.x[XA + 8 * a + 7]
        for i in range(16):
            v = s24(tb[i])
            L[i] = sat(L[i] + ((2 * v * gl) >> 24))
            R[i] = sat(R[i] + ((2 * v * gr) >> 24))

    def ssg(self, L, R):
        x, y = self.x, self.y
        if not (x[XS + 3] | x[XS + 4] | x[XS + 5]):
            return
        for i in range(16):
            s = 0
            for c in range(3):
                y[YS + c] = (y[YS + c] + x[XS + c]) & 0xffffff
                if not x[XS + 6 + c] & 1 or s24(y[YS + c]) >= 0:
                    s += x[XS + 3 + c]
            L[i] = sat(L[i] + s)
            R[i] = sat(R[i] + s)


def host_consts():
    """Equates for the 68030 (src/snd.i)."""
    c = {f"YM_{n}": f"${v:x}" for n, v in dict(
        T0=T0, V_WPA=V_WPA, XA=XA, YA=YA, YB=YB, XS=XS, GLR=GLR, XC=XC, YC=YC, EGB=EGB,
        ADTAB=ADTAB).items()}
    c.update(YM_INCA=INCA, YM_STEPB_M=STEPB_M, YM_K_SSG=K_SSG, YM_FM_K=FM_K, YM_RING_A=RING_A,
             YM_RING_B=RING_B, YM_MARGIN=MARGIN, YM_PAD=PAD, YM_G_FM=G_FM_MIX,
             YM_ATT_MAX=ATT_MAX)
    for a in range(7):
        c[f"YM_RING{a}"] = f"${RING_BASE[a]:x}"
    return c


def host_tables():
    """YMTAB.BIN: longs ATTK[64], DECK[64], ADA_G[96], SSG_G[32], ADB_G[256], DT[4][32] (bytes),
    FKT[16] (bytes)."""
    out = bytearray()
    for v in ATTK + DECK + ADA_G + SSG_G + ADB_G:
        out += (v & 0xffffffff).to_bytes(4, "big")
    for row in Y.DT:
        out += bytes(row)
    out += bytes(Y.FKT)
    return bytes(out)
