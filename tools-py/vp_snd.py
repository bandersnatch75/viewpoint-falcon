#!/usr/bin/env python3
"""Viewpoint (Neo Geo) sound driver, Python model: a routine-by-routine translation of the Z80
program of 051-m1.m1 (Mr.Pac's driver, version 2.0, SNK standard driver family).

The Z80 RAM layout is kept: self.m is the Z80 64 KB address space, ROM $0000-$9FFF (read only,
from the user's ROM: nothing of it is in this file), RAM $F800-$FFFF. Method names are the Z80
addresses of the routines (s_XXXX); comments give the Z80 addresses of the parts.

Interface (docs/sound.md):
  Driver(m1_bytes, write, shadow_a=None)
     write(port, reg, val): YM2610 register write, port 0 = part A (Z80 ports 4/5), 1 = part B (6/7)
     shadow_a: 256 initial values of part A for the port 5 reads (SSG reg 7), updated on each write
  reset()          the $0000/$00D0 path
  nmi(byte)        the $0066 path (queue the byte; $03 = soft reset)
  main()           the $013B main loop body until the queue is empty (or a command waits for its
                   parameter byte: it continues at the next main() after the byte arrived)
  irq(port4, port6) the $0038/$1F1D timer interrupt, with the values the Z80 reads on ports 4/6
Left out: BIOS slot switch ($01), RAM/ROM self-test ($10), YM write delays (rst $08/$10), the
R-register random reply ($15/$16, port $0C replies), bank switching (never used), the polling loop.
"""


class IrqEnd(Exception):
    """'ld sp,($fe20) / jp $22bb': a track command leaves the interrupt directly."""


class Driver:
    def __init__(self, m1, write, shadow_a=None):
        self.m = bytearray(0x10000)
        self.m[:0xA000] = m1[:0xA000]
        self.write = write
        self.shadow = bytearray(shadow_a) if shadow_a is not None else bytearray(256)
        self.wait = None        # system command waiting for its parameter byte ($01D8)
        # Z80 registers that carry values between routines (kept as on the Z80)
        self.ix = 0
        self.iy = 0
        self.a_ = 0             # A'
        self.d_ = 0             # D' (alternate set): read by $0A80

    @property
    def ram(self):
        return bytes(self.m[0xF800:])

    # --- memory and chip ----------------------------------------------------------------------
    def wb(self, a, v):
        a &= 0xFFFF
        if a >= 0xF800:
            self.m[a] = v & 0xFF

    def rw(self, a):
        return self.m[a] | (self.m[(a + 1) & 0xFFFF] << 8)

    def ww(self, a, v):
        self.wb(a, v)
        self.wb(a + 1, v >> 8)

    def ya(self, reg, val):          # $29A2: d = reg, e = value, part A
        reg &= 0xFF
        val &= 0xFF
        self.shadow[reg] = val
        self.write(0, reg, val)

    def yb(self, reg, val):          # $29AD: part B
        self.write(1, reg & 0xFF, val & 0xFF)

    def yport(self, port, reg, val):  # out (c),a / out (c),x with c = $04 or $06
        if port == 4:
            self.ya(reg, val)
        else:
            self.yb(reg, val)

    # --- entry points -------------------------------------------------------------------------
    def reset(self):
        """$0000 -> $00D0."""
        m = self.m
        self.wait = None
        m[0xF800:0x10000] = bytes(0x800)           # $00D5 clear RAM, $01C1 queue
        m[0xFE2C] = 0xFF
        m[0xFE30] = 0xFF
        m[0xFE31] = 0xFF
        m[0xFE25] = 0x03
        self.s_09dc()
        self.s_0a0e()
        self.s_09f5()
        self.ya(0x27, 0x30)
        self.ya(0x10, 0x01)
        self.ya(0x1C, 0x00)
        m[0xFE95] = 0
        m[0xFC33] = 0
        m[0xFE2F] = 0
        m[0xFE29] = 0
        m[0xFE28] = 0
        self.s_297c(0x03)
        m[0xFE1E] = 0x0A
        self.s_1664()

    def nmi(self, b):
        """$0066."""
        m = self.m
        b &= 0xFF
        if b == 0x03:
            self.s_0d26()
            return
        if b in (0x00, 0x01, 0x10):     # $01 slot switch, $10 self-test: left out
            return
        i = m[0xFE47]
        m[0xFE48 + (i & 0x3F)] = b
        m[0xFE47] = (i + 1) & 0xFF

    def queue_empty(self):
        return self.m[0xFE46] == self.m[0xFE47]

    def s_01d8(self):
        """Take the next queue byte (the caller checked it is there)."""
        m = self.m
        i = m[0xFE46]
        m[0xFE46] = (i + 1) & 0xFF
        a = m[0xFE48 + (i & 0x3F)]
        m[0xFE39] = a
        return a

    def main(self):
        """$013B loop body, until the queue is empty."""
        m = self.m
        while True:
            if self.wait is not None:
                if self.queue_empty():
                    return
                h = self.wait
                self.wait = None
                h(self.s_01d8())
                continue
            if self.queue_empty():
                return
            a = self.s_01d8_main()
            if a:
                m[0xFE39] = a           # $0170
                self.s_0189(a)

    def s_01d8_main(self):
        m = self.m
        i = m[0xFE46]
        m[0xFE46] = (i + 1) & 0xFF
        return m[0xFE48 + (i & 0x3F)]

    def irq(self, p4, p6):
        """$0038 -> $1F1D (IX, IY saved and restored by the interrupt; the other registers that
        matter, D' and A', are not)."""
        ix, iy = self.ix, self.iy
        try:
            self.s_1f1d(p4 & 0xFF, p6 & 0xFF)
        except IrqEnd:
            pass
        self.s_22bb()
        self.ix, self.iy = ix, iy

    # --- dispatch -----------------------------------------------------------------------------
    def s_0189(self, a):
        m = self.m
        t = m[0x9E47 + a]
        m[0xFE3B] = t
        if t == 0:
            return
        if t == 1:
            self.s_0b44()
        elif t == 2:
            m[0xFE23] = 0               # $01BA
            self.s_0f21()
        elif t == 3:
            self.s_01f9()
        elif t == 4:
            self.s_04c7()
        elif t == 5:
            self.s_08b3()
        else:
            m[0xFE3B] = 0
            m[0xFE39] = 0

    def need_param(self, h):
        """'call $01d8' at the start of a system command: wait for the parameter byte."""
        if self.queue_empty():
            self.wait = h
        else:
            h(self.s_01d8())

    def s_0b44(self):
        m = self.m
        c = m[0xFE39]
        if c == 0x02:
            self.s_0bc7()
        elif c == 0x03:
            self.s_0d26()
        elif c == 0x04:
            self.s_0d4a()
        elif c == 0x05:
            self.s_0d87()
        elif c == 0x06:
            self.s_0d9c()
        elif c == 0x07:
            self.s_0dad()
        elif c == 0x08:
            self.s_0db9()
        elif c == 0x09:
            self.s_0dc3()
        elif c == 0x0A:
            self.need_param(self.s_0dcf)
        elif c == 0x0B:
            m[0xFC33] = 1
        elif c == 0x0C:
            m[0xFC33] = 0
        elif c == 0x0D:
            m[0xFC07:0xFC31] = bytes(0x2A)       # $0E32
        elif c == 0x0E:
            self.need_param(self.s_0e58)
        elif c == 0x0F:
            self.s_0e46()
        elif c == 0x11:
            m[0xFE23] = 0                         # $0DEB
            m[0xFABE] &= 0xC7
        elif c == 0x12:
            m[0xFC34] = 1
        elif c == 0x13:
            m[0xFC34] = 0
        elif c == 0x14:
            self.need_param(self.s_0cd9)
        elif c == 0x17:
            m[0xFE3E] ^= 0xFF                     # $0CBE
            m[0xFE3F] = 0
        elif c == 0x18:
            self.need_param(self.s_0c69)
        elif c == 0x19:
            self.need_param(self.s_0ca4)
        # $00 ret, $01 slot switch, $10 self-test, $15/$16 random reply: left out

    # system command parameter checks: 0 -> 'jp $0189' (code 0: nothing), < $10 -> new command
    def param_cmd(self, a):
        self.s_0189(a)

    def s_0c69(self, a):
        """$18 nn: ADPCM-A sample nn if allowed by the bitmap $90C5."""
        if a < 0x10:
            self.param_cmd(a)
            return
        if not self.s_0c8a(0x90C5, a):
            return
        m = self.m
        m[0xFE3A] = 0x18
        self.s_0203(m[0xFE39])

    def s_0ca4(self, a):
        """$19 nn: ADPCM-B sample nn if allowed by the bitmap $961D."""
        if a < 0x10:
            self.param_cmd(a)
            return
        if not self.s_0c8a(0x961D, a):
            return
        self.s_04d1(self.m[0xFE39])

    def s_0cd9(self, a):
        """$14 nn: stop the effect channels playing sample nn."""
        if a < 0x10:
            self.param_cmd(a)
            return
        if not self.s_0c8a(0x90C5, a):
            return
        m = self.m
        iy = 0xFBEC
        c = 0x0B
        for _ in range(3):
            self.iy = iy
            if m[iy]:
                self.s_0d0f(iy, c)
            if m[iy + 7]:
                self.s_0d0f(iy, c)
            iy += 9
            c += 1
        self.iy = iy

    def s_0d0f(self, iy, c):
        m = self.m
        if m[0xFE39] != m[iy + 1]:
            return
        m[iy] = 0
        m[iy + 7] = 0
        self.s_15ad(c)

    def s_0c8a(self, hl, a):
        """Bit a of the bitmap at hl (bit 7 first)."""
        return (0x80 >> (a & 7)) & self.m[hl + (a >> 3)]

    def s_0dcf(self, a):
        """$0A nn: fade out the music, speed nn."""
        if a == 0:
            self.param_cmd(a)
            return
        m = self.m
        self.iy = 0xFABE
        m[0xFAC0] = m[0xFE39]
        m[0xFE23] = 1
        m[0xFE36] = 2
        m[0xFE37] = 2

    def s_0e58(self, a):
        """$0E nn: timer B = nn."""
        if a == 0:
            self.param_cmd(a)
            return
        self.s_296a(self.m[0xFE39])

    def s_0bc7(self):
        """$02: play song $5F."""
        m = self.m
        m[0xFE95] = 0
        m[0xFE23] = 0
        self.s_0f25(0x5F, entry=0x0F39)

    def s_0d26(self):
        """$03: soft reset."""
        self.m[0xFE98] = 1
        self.ya(0xB5, 0)
        self.yb(0xB5, 0)
        self.ya(0xB6, 0)
        self.yb(0xB6, 0)
        self.reset()

    def s_0d4a(self):
        """$04: stop everything."""
        m = self.m
        m[0xFE95] = 0
        m[0xFE2F] = 0
        m[0xFE29] = 0
        m[0xFE28] = 0
        m[0xFCD0] = 0
        self.ya(0xB5, 0)
        self.yb(0xB5, 0)
        self.ya(0xB6, 0)
        self.yb(0xB6, 0)
        self.s_0a80(0xB6)               # d = $B6 from the writes above
        self.s_09dc()
        self.s_0a0e()
        self.s_09f5()
        self.s_1679()
        m[0xFE31] = 0xFF
        m[0xFE30] = 0xFF
        # the 'push de' at $0D5C makes the 'ret' go to $0004 (de = $0004 from $0B44):
        # nops, then $0008 'jp $168e' = ret: back to the main loop

    def s_0d87(self):
        """$05: music off."""
        m = self.m
        m[0xFE95] = 0
        self.s_09dc()
        m[0xFE30] = 0xFF
        self.s_1679()
        m[0xFE29] = 0

    def s_0d9c(self):
        """$06: effects off."""
        m = self.m
        m[0xFE95] = 0
        self.s_0a80(0x00)               # d = 0 from $0B44
        self.s_09f5()
        m[0xFE31] = 0xFF

    def s_0dad(self):
        """$07: enable."""
        m = self.m
        self.s_1664()
        m[0xFE30] = 0
        m[0xFE31] = 0

    def s_0db9(self):
        """$08: music on."""
        self.m[0xFE30] = 0
        self.s_1664()

    def s_0dc3(self):
        """$09: effects on."""
        self.m[0xFE31] = 0
        self.s_1664()

    def s_0e46(self):
        m = self.m
        if m[0xFE40] == 4:
            return
        m[0xFE18] = 0
        self.s_09f5()

    # --- chip helpers -------------------------------------------------------------------------
    def s_09dc(self):
        """Key off FM channels 1, 2, 4, 5."""
        for c in (1, 2, 5, 6):
            self.ya(0x28, c)

    def s_09f5(self):
        """SSG volumes 0."""
        if self.m[0xFE40] == 4:
            return
        self.ya(0x08, 0)
        self.ya(0x09, 0)
        self.ya(0x0A, 0)

    def s_0a0e(self):
        """ADPCM-A/B stop."""
        m = self.m
        self.d_ = 0x1C
        self.yb(0x00, 0x87)
        self.ya(0x1C, 0x07)
        if not m[0xFE42]:
            self.yb(0x00, 0x88)
            self.ya(0x1C, 0x08)
        if not m[0xFE43]:
            self.yb(0x00, 0x90)
            self.ya(0x1C, 0x10)
        if not m[0xFE44]:
            self.yb(0x00, 0xA0)
            self.ya(0x1C, 0x20)
        if m[0xFE40] != 3:
            self.ya(0x10, 0x01)
            self.ya(0x10, 0x00)
            self.ya(0x1C, 0x80)
        self.ya(0x1C, 0x00)
        self.yb(0x01, 0x3F)

    def s_0a80(self, d):
        """Stop the effects (ADPCM-B effect, ADPCM-A effect channels 3-5). The key off writes
        use the registers d (part B) and D' (part A) as they are: d = 0 / D' = $1C only when
        called after $0B44 / $0A0E."""
        m = self.m
        if (m[0xFE2F] or m[0xFC35]) and m[0xFE40] != 3:
            self.ya(0x10, 0x01)
            self.ya(0x10, 0x00)
            self.ya(0x1C, 0x80)
            self.ya(0x1C, 0x00)
            m[0xFC35] = 0
            m[0xFE2F] = 0
            m[0xFCD0] = 0
            d = 0x1C
        for ix, flag, bit in ((0xFBEC, 0xFE42, 0x08), (0xFBF5, 0xFE43, 0x10), (0xFBFE, 0xFE44, 0x20)):
            if m[flag]:
                continue
            if m[ix] or m[ix + 7]:
                m[ix] = 0
                m[ix + 7] = 0
                self.yb(d, 0x80 | bit)
                self.ya(self.d_, bit)

    def s_1664(self):
        self.ya(0x27, 0x3F)

    def s_1679(self):
        self.ya(0x27, 0x35)

    def s_1680(self):
        self.ya(0x27, 0x1F)

    def s_1687(self):
        self.ya(0x27, 0x2F)

    def s_296a(self, a):
        """Timer B."""
        self.ya(0x26, a)
        self.m[0xFAD4] = a

    def s_297c(self, a):
        """Timer A from the table $2A8A."""
        m = self.m
        hl = 0x2A8A + ((a & 0x0F) << 1)
        self.ya(0x25, m[hl])
        m[0xFAD3] = m[hl]
        self.ya(0x24, m[hl + 1])
        m[0xFAD2] = m[hl + 1]

    def s_2958(self, a, b):
        """Quantize of track a."""
        self.wb(0xFCD9 + a, b & 7)

    # --- ADPCM-A effects ----------------------------------------------------------------------
    def s_01f9(self):
        """Type 3: effect (ADPCM-A sample)."""
        m = self.m
        m[0xFE3A] = m[0xFE39]
        self.s_0203(m[0x9F87 + ((m[0xFE39] - 0xC0) & 0xFF)])     # $035A

    def s_0203(self, a):
        """Start sample a on an effect channel (ADPCM-A 3-5)."""
        m = self.m
        e = a
        self.a_ = a
        if m[0xFE3A] != m[0x9FC7] and m[0xFE31]:
            return
        if e >= 0xC0:
            self.s_03df(e)
            return
        self.ix = 0x90E5 + 11 * e                                  # $0365
        c = self.s_037a()
        if c is None:
            return
        ch = c - 8
        self.yb(0x08 + ch, m[self.ix + 10])
        self.s_0232(ch)

    def s_0232(self, ch):
        """Key off, flags, start/end, key on of ADPCM-A channel ch (ix = sample entry)."""
        m = self.m
        ix = self.ix
        bit = m[0x2AD8 + ch]
        self.yb(0x00, 0x80 | bit)
        self.a_ = 0x80 | bit
        self.ya(0x1C, bit)
        self.ya(0x1C, 0x00)
        hl = 0xFC07 + 7 * ch                                       # $034A
        v = m[ix + 5]
        m[hl] = v
        if v:
            m[hl + 1] = m[ix + 6]
            m[hl + 2] = m[ix + 7]
            m[hl + 3] = m[ix + 8]
            m[hl + 4] = m[ix + 9]
            m[hl + 5] = m[ix + 3]
            m[hl + 6] = m[ix + 4]
            self.s_02ab(ch, m[ix + 1] | (m[ix + 2] << 8), m[ix + 8], m[ix + 9])
        else:
            self.s_02ab(ch, m[ix + 1] | (m[ix + 2] << 8), m[ix + 3], m[ix + 4])
        if not m[0xFE28]:
            self.yb(0x01, 0x3F)
        self.yb(0x00, bit)

    def s_02ab(self, ch, hl, c, b):
        self.yb(0x10 + ch, hl & 0xFF)
        self.yb(0x18 + ch, hl >> 8)
        self.yb(0x20 + ch, c)
        self.yb(0x28 + ch, b)

    def slot_search(self):
        """$037A/$045F: effect slot ($FBEC, 3 x 9 bytes) for the sample at ix: (iy, c) or None."""
        m = self.m
        p = m[self.ix]
        iy, c = 0xFBEC, 0x0B
        for _ in range(3):
            if not m[iy] and not m[iy + 7]:
                return iy, c
            iy += 9
            c += 1
        iy, c = 0xFBEC, 0x0B
        for _ in range(3):
            if not (m[iy] and m[iy + 2] < p):
                if not m[iy + 7] or m[iy + 8] >= p:
                    return iy, c
            iy += 9
            c += 1
        return None

    def s_037a(self):
        m = self.m
        r = self.slot_search()
        if r is None:
            return None
        iy, c = r
        m[iy + 7] = 0
        m[iy + 8] = 0
        m[iy] = 0xFF
        m[iy + 2] = m[self.ix]
        m[iy + 1] = self.a_
        return c

    def s_045f(self):
        m = self.m
        r = self.slot_search()
        if r is None:
            return None
        iy, c = r
        m[iy + 7] = 0xFF
        m[iy + 8] = m[self.ix]
        m[iy] = 0
        m[iy + 1] = m[0xFE39]
        m[iy + 2] = 0
        return c

    def s_03df(self, a):
        """Effect sequence (sample number >= $C0): a track on ADPCM-A channel 3-5."""
        m = self.m
        self.ix = ix = self.rw(0x95F7 + 2 * ((a - 0xC0) & 0xFF))
        if m[0xFE31]:
            return
        c = self.s_045f()
        if c is None:
            return
        if c == 0x0C:
            iy, z1, z2 = 0xFDF8, 0xF937, 0xFA67
        elif c == 0x0D:
            iy, z1, z2 = 0xFE08, 0xF917, 0xFA47
        else:
            iy, z1, z2, c = 0xFDE8, 0xF947, 0xFA77, 0x0B
        self.iy = iy
        m[z1] = 0
        m[z2] = 0
        self.s_2958(c, 7)
        m[iy] = 0
        m[iy + 1] = m[ix + 3] | 0xC0
        self.track_ptr(iy, self.rw(ix + 1))

    def track_ptr(self, iy, hl):
        m = self.m
        m[iy + 9] = m[iy + 11] = hl & 0xFF
        m[iy + 10] = m[iy + 12] = hl >> 8

    def s_02cd(self, b):
        """IRQ: end flag of ADPCM-A channel b (repeat or free the effect slot)."""
        m = self.m
        c = m[0x2AD8 + b]
        self.ya(0x1C, c)
        self.ya(0x1C, 0x00)
        hl = 0xFC07 + 7 * b
        v = m[hl]
        if v:
            if v != 0xFF:
                v = (v - 1) & 0xFF
                m[hl] = v
            if v == 0xFF or v != 0:
                self.s_02ab(b, m[hl + 1] | (m[hl + 2] << 8), m[hl + 3], m[hl + 4])
                self.yb(0x00, c)
                return
            de = ((m[hl + 3] | (m[hl + 4] << 8)) + 1) & 0xFFFF
            cc, bb = m[hl + 5], m[hl + 6]
            diff = (de - ((bb << 8) | cc)) & 0xFFFF
            if diff == 0 or diff & 0x8000:
                self.s_02ab(b, de, cc, bb)
                self.yb(0x00, c)
                return
        self.s_0323(b)

    def s_0323(self, a):
        if self.s_0331(a):
            m = self.m
            m[self.ix] = 0
            m[self.ix + 2] = 0

    def s_0331(self, a):
        """ix = effect slot of ADPCM-A channel a (3-5); False (carry) for channels 0-2."""
        a = (a - 3) & 0xFF
        if a >= 0xFD:                  # borrow
            return False
        self.ix = (0xFBEC + 9 * a) & 0xFFFF
        return True

    # --- ADPCM-B ------------------------------------------------------------------------------
    def s_04c7(self):
        """Type 4: ADPCM-B effect (no code of the game has this type)."""
        m = self.m
        m[0xFE3A] = m[0xFE39]
        self.s_04d1(m[0x9F47 + ((m[0xFE39] - 0x80) & 0xFF)])

    def s_04d1(self, a):
        m = self.m
        if a >= 0xC0:
            self.s_0821(a)
            return
        self.ix = ix = 0x963D + 26 * a                             # $0795
        self.iy = 0xFCD0
        e = a
        m[0xFE40] = 0
        if m[0xFE3A] == m[0x9FC7]:
            m[0xFE40] = 3
        elif m[0xFE31]:
            return
        iy = 0xFCD0
        if m[iy] and m[iy + 2] < m[ix]:
            return
        if m[0xFC35] and m[0xFC36] < m[ix]:
            return
        m[0xFC35] = 0
        m[iy + 1] = e
        m[0xFE2F] = 0xFF
        m[0xFC3E] = 0
        m[iy] = 0xFF
        m[iy + 2] = m[ix]
        self.iy = iy = 0xFC80
        e = (m[ix + 14] & 0x30) << 2
        m[iy + 1] = e
        self.ya(0x11, e)
        e = m[ix + 12]
        m[iy + 11] = e
        self.ya(0x1B, e)
        self.s_07c2()
        self.s_1ce2(e)
        self.s_1e75()
        hl = self.rw(ix + 10)
        self.ya(0x10, 0x01)
        self.ya(0x1C, 0x80)
        m[iy + 12] = 0
        self.ya(0x1C, 0x00)
        m[iy] = 0
        self.ya(0x10, 0x00)
        self.s_05ee_regs(hl)
        m[self.iy] = 0x80
        self.ya(0x10, 0x80)

    def s_05ee_regs(self, hl):
        """$0585-$05F7 (and $0631-$0699): delta-N, start, end, repeat, then start (iy = $FC80)."""
        m = self.m
        ix, iy = self.ix, self.iy
        m[iy + 9] = hl & 0xFF
        self.ya(0x19, hl & 0xFF)
        m[iy + 10] = hl >> 8
        self.ya(0x1A, hl >> 8)
        self.ww(0xFA8A, hl)
        l, h, c, b = m[ix + 1], m[ix + 2], m[ix + 3], m[ix + 4]
        m[iy + 2] = l
        self.ya(0x12, l)
        m[iy + 3] = h
        self.ya(0x13, h)
        m[iy + 4] = c
        self.ya(0x14, c)
        m[iy + 5] = b
        self.ya(0x15, b)
        self.ww(0xFC43, (b << 8) | c)
        a = m[ix + 5]
        if a:
            m[0xFC3E] = a
            self.ww(0xFC3F, self.rw(ix + 6))
            bc = self.rw(ix + 8)
            self.ww(0xFC41, bc)
            self.s_076c(l | (h << 8), bc)
        return iy

    def s_05f8(self, hl):
        """ADPCM-B note: restart the sample at ix with delta-N hl (iy = $FC80)."""
        m = self.m
        self.ya(0x11, 0)
        self.ya(0x14, 0)
        self.ya(0x15, 0)
        self.ya(0x10, 0x01)
        self.ya(0x1C, 0x80)
        m[self.iy + 12] = 0
        self.ya(0x1C, 0x00)
        m[self.iy] = 0
        self.ya(0x10, 0x00)
        self.s_05ee_regs(hl)
        iy = self.iy
        if (m[0xFA89] if m[0xFC38] else m[0xFA88]) == 0:
            self.ya(0x1B, m[iy + 11])
        m[iy] = 0x80
        self.ya(0x10, 0x80)

    def s_06c0(self, hl):
        """ADPCM-B tie: new delta-N only."""
        m = self.m
        iy = self.iy
        self.ww(0xFA8A, hl)
        if (m[0xFA89] if m[0xFC38] else m[0xFA88]) == 0:
            self.ya(0x1B, m[iy + 11])
        m[iy + 9] = hl & 0xFF
        self.ya(0x19, hl & 0xFF)
        m[iy + 10] = hl >> 8
        self.ya(0x1A, hl >> 8)

    def s_06f2(self):
        """IRQ: ADPCM-B end flag (repeat, or end of the effect)."""
        m = self.m
        save_iy = self.iy
        a = m[0xFC3E]
        if a:
            if a != 0xFF:
                a = (a - 1) & 0xFF
                m[0xFC3E] = a
            if a == 0:
                hl = (self.rw(0xFC41) + 1) & 0xFFFF
                bc = self.rw(0xFC43)
                if hl != bc:
                    self.s_070d(hl, bc)
                    self.iy = save_iy
                    return
            else:
                self.s_070d(self.rw(0xFC3F), self.rw(0xFC41))
                self.iy = save_iy
                return
        self.ya(0x10, 0)
        m[0xFCD0] = 0
        if not m[0xFC35]:
            if m[0xFE2F]:
                m[0xFA8A:0xFAA4] = m[0xFAA4:0xFABE]          # $074D
            m[0xFE2F] = 0
        self.iy = save_iy

    def s_070d(self, hl, bc):
        self.ya(0x10, 0)
        self.ya(0x1C, 0x80)
        self.ya(0x1C, 0x00)
        self.s_076c(hl, bc)
        self.ya(0x10, 0x80)

    def s_076c(self, hl, bc):
        m = self.m
        self.iy = iy = 0xFC80
        m[iy + 2] = hl & 0xFF
        self.ya(0x12, hl & 0xFF)
        m[iy + 3] = hl >> 8
        self.ya(0x13, hl >> 8)
        m[iy + 4] = bc & 0xFF
        self.ya(0x14, bc & 0xFF)
        m[iy + 5] = bc >> 8
        self.ya(0x15, bc >> 8)

    def s_07c2(self):
        m = self.m
        m[0xFAA4:0xFABE] = m[0xFA8A:0xFAA4]
        self.s_07cf()

    def s_07cf(self):
        """Sweep/ramp parameters of the ADPCM-B sample at ix."""
        m = self.m
        ix = self.ix
        m[0xFA90] = m[ix + 13]
        m[0xFA8F] = m[ix + 14] & 0x0F
        self.ww(0xFA92, self.rw(ix + 15))
        self.ww(0xFA94, self.rw(ix + 17))
        self.ww(0xFA96, self.rw(ix + 19))
        self.ww(0xFA8C, 0)
        m[0xFA9C] = m[ix + 21]
        m[0xFAA1] = m[ix + 22]
        m[0xFA9D] = m[ix + 23]
        m[0xFA9E] = m[ix + 24]
        m[0xFA9F] = m[ix + 25]

    def s_0821(self, a):
        """ADPCM-B effect sequence (a >= $C0): the track $FDD8."""
        m = self.m
        self.ix = ix = self.rw(0x9BB9 + 2 * ((a - 0xC0) & 0xFF))
        if m[0xFE3A] != m[0x9FC7] and m[0xFE31]:
            return
        self.iy = iy = 0xFCD0
        b = m[ix]
        if m[iy] and m[iy + 2] < b:
            return
        if m[0xFC35] and m[0xFC36] < b:
            return
        m[iy] = 0
        m[0xFC36] = b
        m[0xFC35] = 0xFF
        m[0xFE2F] = 0xFF
        m[0xF927] = 0
        m[0xFA57] = 0
        self.iy = iy = 0xFDD8
        self.s_2958(0x0E, 7)
        m[iy] = 0
        m[iy + 1] = m[ix + 4] | 0xC0
        self.track_ptr(iy, self.rw(ix + 1))
        self.iy = 0xFAC6
        m[0xFACD] = m[ix + 3]

    # --- SSG jingle ---------------------------------------------------------------------------
    def s_08b3(self):
        """Type 5: SSG jingle ($7F = coin)."""
        m = self.m
        m[0xFE3A] = m[0xFE39]
        self.s_08ba(m[0xFE39])

    def s_08ba(self, a):
        m = self.m
        m[0xF806] = 0                                   # $09C8
        m[0xF811] = 0
        m[0xF81C] = 0
        self.ix = ix = self.rw(0x416C + 2 * ((a - 0x60) & 0xFF))
        self.iy = 0xFD98
        if m[0xFE3A] == m[0x9FC7]:
            m[0xFE40] = 4
        elif m[0xFE31]:
            return
        b = m[ix]
        if m[0xFE18] and m[0xFE19] < b:
            return
        m[0xFE19] = b
        m[0xFE18] = 0xFF
        self.s_09f5()
        for a_ in (0xF827, 0xF877, 0xF887, 0xF897, 0xF957, 0xF9A7, 0xF9B7, 0xF9C7):
            m[a_] = 0
        for tid, iy, k, p in ((5, 0xFD98, 9, 1), (6, 0xFDA8, 10, 3), (7, 0xFDB8, 11, 5), (0, 0xFDC8, 12, 7)):
            self.iy = iy
            self.s_2958(tid, 7)
            m[iy] = 0
            m[iy + 1] = m[ix + k]
            self.track_ptr(iy, self.rw(ix + p))
        m[0xFE1A] = m[ix + 13]

    # --- song start ---------------------------------------------------------------------------
    SONG_TRACKS = ((1, 0xFCE8, 27, 0xFB63), (2, 0xFCF8, 29, 0xFB64), (3, 0xFD08, 31, 0xFBEA),
                   (4, 0xFD18, 33, 0xFBEB), (8, 0xFD28, 35, 0), (9, 0xFD38, 37, 0), (10, 0xFD48, 39, 0),
                   (11, 0xFD58, 41, 0), (12, 0xFD68, 43, 0), (13, 0xFD78, 45, 0), (14, 0xFD88, 47, 0))

    def s_0f21(self):
        """Type 2: start song $FE39."""
        self.s_0f25(self.m[0xFE39])

    def s_0f25(self, a, entry=0x0F25):
        m = self.m
        if entry == 0x0F25:
            if m[0xFE30]:
                return
            go = not m[0xFE2F] and not m[0xFC35]
        else:
            go = True
        if go:                                          # $0F39
            m[0xFC3E] = 0
            self.ya(0x10, 0x01)
            self.ya(0x10, 0x00)
        m[0xFE29] = 0xFF
        m[0xFE28] = 0xFF
        a = (a - 0x20) & 0xFF
        self.ix = ix = self.rw(0x40EC + 2 * a)          # (bank table $2B40: all 0, no switching)
        self.iy = 0xFCE8
        self.s_09dc()
        for x in (0xF837, 0xF847, 0xF857, 0xF867, 0xF8A7, 0xF8B7, 0xF8C7, 0xF8D7, 0xF8E7, 0xF8F7, 0xF907,
                  0xF967, 0xF977, 0xF987, 0xF997, 0xF9D7, 0xF9E7, 0xF9F7, 0xFA07, 0xFA17, 0xFA27, 0xFA37):
            m[x] = 0
        m[0xFE2B] = m[ix + 23]
        self.s_296a(m[ix + 23])
        p = 1
        for tid, iy, k, f in self.SONG_TRACKS:
            self.iy = iy
            self.s_2958(tid, 7)
            m[iy] = 0
            m[iy + 1] = m[ix + k] | 0xC0
            if f:
                m[f] = 0xC0
            self.track_ptr(iy, self.rw(ix + p))
            p += 2
        if not m[0xFE23]:
            self.iy = 0xFABE
            m[0xFABF] = m[ix + 24]
            m[0xFAC5] = m[ix + 26]
            m[0xFAC4] = m[ix + 25]
            self.yb(0x01, m[ix + 25])
            self.ww(0xFE34, 0)
        self.s_1687()

    # --- timer interrupt ----------------------------------------------------------------------
    def s_1f1d(self, p4, p6):
        m = self.m
        m[0xFE2D] = 0xFF
        m[0xFE2E] = 0xFF
        self.ww(0xFE20, 0xFFEE)          # saved SP (the value when the IRQ hits the main loop)
        m[0xFE33] = p6
        if p6 & 0x80:
            self.s_06f2()
        for b in (5, 4, 3, 2, 1, 0):
            if m[0xFE33] & (1 << b):
                self.s_02cd(b)
        m[0xFE32] = p4
        if p4 & 0x02:
            self.s_2035()
            return
        # timer A ($1F85)
        m[0xFE2D] = 0
        m[0xFC38] = 1
        self.s_11f4()
        self.s_1d1d()
        self.s_1c61()
        self.s_1e8c()
        for a in (1, 2, 3, 4):
            e = self.s_1a80(a)
        if m[0xFE18]:
            # register E flows from one SSG track to the next: a key off ($133C with d = 0)
            # writes the period of the note 'e' left by the previous routine
            for tid, ix in ((5, 0xFD98), (6, 0xFDA8), (7, 0xFDB8), (0, 0xFDC8)):
                m[0xFE38] = tid
                self.ix = ix
                e = self.s_2126(e)
        for flag, tid, ix in ((0xFBF3, 0x0B, 0xFDE8), (0xFBFC, 0x0C, 0xFDF8), (0xFC05, 0x0D, 0xFE08)):
            if m[flag]:
                m[0xFE38] = tid
                self.ix = ix
                self.s_2126()
        if m[0xFC35]:
            self.iy = 0xFAC6
            m[0xFE38] = 0x0E
            self.ix = 0xFDD8
            self.s_2126()

    def s_2035(self):
        """Timer B: the music tracks."""
        m = self.m
        m[0xFE2E] = 0
        m[0xFC38] = 0
        if not m[0xFE29]:
            return
        self.ix = 0xFCE8
        self.iy = 0xFABE
        if m[0xFE23]:
            self.s_18ee()
        for tid, ix in ((1, 0xFCE8), (2, 0xFCF8), (3, 0xFD08), (4, 0xFD18)):
            m[0xFE38] = tid
            self.ix = ix
            self.s_2126()
            if m[0xFE23]:
                self.s_19d7()
        for tid in range(8, 14):
            m[0xFE38] = tid
            self.ix = 0xFD28 + 16 * (tid - 8)
            self.s_2126()
            if m[0xFE23]:
                self.s_19f9()
        m[0xFE38] = 0x0E
        self.ix = 0xFD88
        self.s_2126()
        if m[0xFE23]:
            self.s_1a38()

    def s_22bb(self):
        if self.m[0xFE2E]:
            self.s_1680()
        else:
            self.s_1687()

    # --- timer A: SSG sweeps ------------------------------------------------------------------
    def s_11f4(self):
        m = self.m
        if m[0xFE31]:
            self.s_09f5()
            if m[0xFE40] == 4:
                return
            m[0xFE18] = 0
            return
        save = self.ix
        ix = 0xF806
        c = 0
        for _ in range(3):
            if m[ix]:
                self.s_1229(ix, c)
            c += 2
            ix += 11
        self.ix = save

    def s_1229(self, ix, c):
        m = self.m
        m[ix + 8] = (m[ix + 8] - 1) & 0xFF
        if m[ix + 8]:
            return
        hl = ((m[ix + 1] | (m[ix + 2] << 8)) - (m[ix + 3] | (m[ix + 4] << 8))) & 0xFFFF
        if hl < 0x70:                                       # $128C
            m[0xFE3F] = 1
            hl = 0x70
        self.ya(c, hl & 0xFF)
        self.ya(c + 1, hl >> 8)
        m[ix + 8] = m[ix + 7]
        hl = m[ix + 3] | (m[ix + 4] << 8)
        if m[0xFE3E]:
            if hl < 3:
                m[ix] = 0                                   # $1280
                self.s_09f5()
                m[0xFE18] = 0
            hl = (hl - 3) & 0xFFFF
        else:
            if m[0xFE3F]:
                return
            hl = (hl + 3) & 0xFFFF
        m[ix + 3] = hl & 0xFF
        m[ix + 4] = hl >> 8

    # --- timer A: ADPCM-B pitch sweep ---------------------------------------------------------
    def s_1d1d(self):
        m = self.m
        if m[0xFE2F]:
            if not m[0xFC34]:
                return
        elif not m[0xFC33]:
            return
        if m[0xFA8E]:
            return
        if not self.rw(0xFA96):
            return
        if m[0xFA90] and m[0xFA91]:
            m[0xFA91] -= 1
            return
        hl = (self.rw(0xFA8C) + self.rw(0xFA8A)) & 0xFFFF
        self.ya(0x19, hl & 0xFF)
        self.ya(0x1A, hl >> 8)
        hl = self.rw(0xFA8C)
        bc = self.rw(0xFA96)
        m[0xFA99] = 0
        if m[0xFA95] & 0x80:
            bc = (-bc) & 0xFFFF
            m[0xFA99] = 1
        mode = m[0xFA8F]
        if mode == 0:
            self.s_1db3(hl, bc)
        elif mode == 1:
            if not m[0xFA98]:
                self.s_1db3(hl, bc)
            else:
                self.s_1e13(hl, bc)
        elif mode == 3:
            de = self.rw(0xFA9A)                            # $1E2C
            a = m[de]
            self.ww(0xFA9A, (de & 0xFF00) | ((de + 1) & 0xFF))
            if a & 2:
                return
            if not m[0xFA98]:
                self.s_1db3(hl, bc)
            else:
                self.s_1e13(hl, bc)
        elif mode == 2:
            if m[0xFA98]:
                self.s_1dcb(hl, bc)
            else:
                m[0xFA98] = 1
                self.ww(0xFA8C, self.rw(0xFA94))
        elif mode == 4:
            if not m[0xFA98]:
                self.s_1db3(hl, bc)
            else:
                self.s_1de4()
        elif mode == 5:
            if m[0xFA98]:
                self.s_1dcb(hl, bc)
            else:
                self.s_1db3(hl, bc)
        else:
            if m[0xFA98]:
                return
            self.s_1db3(hl, bc)

    def s_1db3(self, hl, bc):
        m = self.m
        v = (hl + bc) & 0xFFFF
        de = self.rw(0xFA94)
        r = (de - v) if m[0xFA99] else (v - de)
        if not (r & 0x8000):
            m[0xFA98] = 1                                   # $1E6B
            v = de
        self.ww(0xFA8C, v)

    def s_1dcb(self, hl, bc):
        m = self.m
        v = (hl - bc) & 0xFFFF
        de = self.rw(0xFA92)
        r = (de - v) if m[0xFA99] else (v - de)
        if r & 0x8000:
            self.s_1de4()
        else:
            self.ww(0xFA8C, v)

    def s_1de4(self):
        self.m[0xFA8E] = 1
        self.ww(0xFA8C, self.rw(0xFA92))

    def s_1e13(self, hl, bc):
        m = self.m
        v = (hl - bc) & 0xFFFF
        de = self.rw(0xFA92)
        r = (de - v) if m[0xFA99] else (v - de)
        if r & 0x8000:
            m[0xFA98] = 0                                   # $1E62 (no store)
            return
        self.ww(0xFA8C, v)

    # --- timer A: ADPCM-B volume ramp ---------------------------------------------------------
    def s_1c61(self):
        m = self.m
        if not (m[0xFA89] if m[0xFE2F] else m[0xFA88]):
            return
        if m[0xFAA2]:
            return
        mode = m[0xFA9C]
        if not mode:
            return
        m[0xFAA3] = (m[0xFAA3] - 1) & 0xFF
        if m[0xFAA3]:
            return
        c = m[0xFA9E]
        m[0xFAA3] = m[0xFAA1]
        b = m[0xFA9F]
        if mode == 2:
            a = m[0xFAA0] + b
            if a > 0xFF or a >= c:
                self.s_1cd3()
                return
        else:
            a = m[0xFAA0] - b
            if a < 0 or a < c:
                self.s_1cd3()
                return
        m[0xFAA0] = a
        self.ya(0x1B, a)

    def s_1cd3(self):
        self.ya(0x1B, self.m[0xFA9E])
        self.m[0xFAA2] = 1

    def s_1ce2(self, b):
        m = self.m
        if m[0xFC35] or m[0xFE2F]:
            if not m[0xFA89]:
                return
        elif not m[0xFA88]:
            return
        mode = m[0xFA9C]
        if not mode:
            return
        wrote = mode == 2
        if wrote:
            a = m[0xFA9D]
            self.ya(0x1B, a)
        else:
            a = b
        m[0xFAA0] = a
        m[0xFAA2] = 0
        m[0xFAA3] = m[0xFAA1]
        return wrote

    def s_1e75(self):
        m = self.m
        if not m[0xFA90]:
            return
        m[0xFA91] = (m[0xFA90] - 1) & 0xFF
        self.ww(0xFA8C, 0)
        m[0xFA98] = 0
        m[0xFA8E] = 0

    def s_1e8c(self):
        """Timer A: ADPCM-B fade of the music note."""
        m = self.m
        if m[0xFE2F] or not m[0xFE1D]:
            return
        a = m[0xFE1F] - m[0xFE1E]
        if a < 0:
            self.ya(0x1B, 0)
            m[0xFE1F] = 0
            m[0xFC8B] = 0
            return
        m[0xFE1F] = a
        m[0xFC8B] = a
        self.ya(0x1B, a)

    # --- timer A: FM software vibrato ---------------------------------------------------------
    def s_1a80(self, a):
        """FM channel a: software vibrato. Returns register E."""
        m = self.m
        b = a
        if m[0xFC3A + a - 1]:
            return a - 1
        self.a_ = b
        self.iy = iy = (0xFC80 + 16 * b) & 0xFFFF            # $1C55
        de = m[iy + 4] | (m[iy + 5] << 8)
        if not de:
            return de & 0xFF
        f = m[iy + 8]
        if f & 4:
            return de & 0xFF
        if not (f & 0x10) and not (f & 8):
            m[iy + 14] = (m[iy + 14] - 1) & 0xFF
            if m[iy + 14]:
                return de & 0xFF
            m[iy + 14] = m[iy + 3]
        m[iy + 8] = (m[iy + 8] | 0x10) & 0xFE
        m[iy + 10] = (m[iy + 10] - 1) & 0xFF
        if m[iy + 10]:
            return de & 0xFF
        m[iy + 10] = m[iy + 15]
        bc = m[iy] | (m[iy + 1] << 8)
        if de & 0x8000:
            bc = (-bc) & 0xFFFF
            m[iy + 8] |= 1
        hl = m[iy + 6] | (m[iy + 7] << 8)
        mode = m[iy + 2]
        if mode == 0:
            bc = self.s_1b10(hl, bc, de)
        elif mode == 1:
            if m[iy + 8] & 2:
                self.s_1b67(hl, bc, de)
                bc = self.rw(iy + 4) if not (m[iy + 8] & 2) else 0
            else:
                self.s_1b50(hl, bc, de)
                bc = 0 if (m[iy + 8] & 2) else self.rw(iy + 4)
        elif mode == 2:
            bc = self.s_1b67(hl, bc, de) if (m[iy + 8] & 2) else self.s_1b50(hl, bc, de)
        elif mode == 3:
            e = m[iy + 9]
            v = m[e]
            m[iy + 9] = (e + 1) & 0xFF
            if v & 2:
                bc = 0
            elif not (m[iy + 8] & 2):
                bc = self.s_1b50(hl, bc, de)
            else:
                bc = self.s_1b67(hl, bc, de)
        elif mode == 4:
            if m[iy + 8] & 2:
                bc = self.s_1b67(hl, bc, de)
                if not (m[iy + 8] & 2):
                    m[iy + 8] |= 4
            else:
                bc = self.s_1bd0()
                m[iy + 6] = bc & 0xFF
                m[iy + 7] = bc >> 8
        else:
            if not (m[iy + 8] & 2):
                bc = self.s_1b50(hl, bc, de)
            else:
                bc = self.s_1b67(hl, bc, de)
                if not (m[iy + 8] & 2):
                    m[iy + 8] |= 4
        # $1BE3: F-number of the channel + offset
        ch = self.a_
        if ch >= 3:
            base, k = 0xFB65, ch - 2
        else:
            base, k = 0xFADE, ch
        hl = m[base + k + 0x70] | (m[base + k + 0x74] << 8)          # $1C12
        hl = (hl + bc) & 0xFFFF
        self.a_ = k
        if ch < 3:
            self.ya(0xA4 + ch, hl >> 8)
            self.ya(0xA0 + ch, hl & 0xFF)
        else:
            self.yb(0xA4 + ch - 2, hl >> 8)
            self.yb(0xA0 + ch - 2, hl & 0xFF)
        return hl & 0xFF

    def s_1b10(self, hl, bc, de):
        m = self.m
        iy = self.iy
        v = (hl + bc) & 0xFFFF
        r = (de - v) if (m[iy + 8] & 1) else (v - de)
        if not (r & 0x8000):
            v = self.s_1bdb()
        m[iy + 6] = v & 0xFF
        m[iy + 7] = v >> 8
        return v

    def s_1b50(self, hl, bc, de):
        m = self.m
        iy = self.iy
        v = (hl + bc) & 0xFFFF
        r = (de - v) if (m[iy + 8] & 1) else (v - de)
        if not (r & 0x8000):
            v = self.s_1bd0()
        m[iy + 6] = v & 0xFF
        m[iy + 7] = v >> 8
        return v

    def s_1b67(self, hl, bc, de):
        m = self.m
        iy = self.iy
        borrow = 1 if hl < bc else 0
        v = (hl - bc) & 0xFFFF
        r = ((0 - v) if (m[iy + 8] & 1) else v) - borrow
        if r & 0x8000:
            v = self.s_1bdb()
        m[iy + 6] = v & 0xFF
        m[iy + 7] = v >> 8
        return v

    def s_1bd0(self):
        m = self.m
        m[self.iy + 8] |= 2
        return self.rw(self.iy + 4)

    def s_1bdb(self):
        self.m[self.iy + 8] &= 0xFD
        return 0

    def s_1c2f(self):
        """Vibrato restart at a key on."""
        m = self.m
        iy = (0xFC80 + 16 * (m[0xFE38] or 256)) & 0xFFFF
        if m[iy + 3]:
            m[iy + 14] = m[iy + 3]
            m[iy + 8] = 0
            m[iy + 10] = m[iy + 15]
        else:
            m[iy + 8] |= 8

    # --- music fade (timer B, $FE23) ----------------------------------------------------------
    def s_18ee(self):
        m = self.m
        iy = self.iy
        s = m[0xFE34] + m[iy + 2]
        m[0xFE34] = s & 0xFF
        if s < 0x100:
            return
        s = m[0xFE35] + 0xFF
        m[0xFE35] = s & 0xFF
        if s < 0x100:
            return
        # $1908
        if (m[iy] & 0x28) == 0x28:
            self.s_1a71()
            return
        m[iy + 1] = (m[iy + 1] + 1) & 0xFF
        if 0x3C < m[iy + 1]:
            for a in (0xFD29, 0xFD39, 0xFD49, 0xFD59, 0xFD69, 0xFD79):          # $19C1
                m[a] = 0
        if 0x5A < m[iy + 1]:
            m[iy + 1] = 0x7E                                                    # $19A6
            m[iy] |= 0x08
        for ix in (0xFD28, 0xFD38, 0xFD48, 0xFD58, 0xFD68, 0xFD78):
            v = (m[ix + 2] - 1) & 0xFF
            m[ix + 2] = v
            if v == 0 or v & 0x80:
                m[ix + 2] = 0                                                   # $199D
                m[ix + 1] = 0
        a = (m[0xFD8A] - 5) & 0xFF
        if a & 0x80:
            a = 0
        m[0xFD8A] = a
        a = m[iy + 7] - 6
        if a < 0:
            a = 0
            m[iy] |= 0x20
        m[iy + 7] = a & 0xFF

    def s_1a71(self):
        """End of the fade: stop the song ($27E9)."""
        m = self.m
        m[self.iy] &= 0xC7
        m[0xFE23] = 0
        self.s_27e9()

    def s_19d7(self):
        m = self.m
        ix, iy = self.ix, self.iy
        if not (m[ix + 1] & 1):
            return
        a = ((m[iy + 1] + m[ix + 2]) & 0xFF) + m[ix + 3]
        if a > 0xFF or a >= 0x7F:
            m[ix + 1] = 0
            a = 0x78
        self.s_29b8(m[0xFE38], a & 0xFF)

    def s_19f9(self):
        m = self.m
        ix = self.ix
        if not (m[ix + 1] & 1):
            return
        a = m[ix + 2] - m[ix + 3]
        if a < 0:
            a = 1
        save = self.ix
        if self.s_0331((m[0xFE38] - 8) & 0xFF):
            if m[self.ix + 7] or m[self.ix]:
                self.ix = save
                return
        self.ix = save
        b = (m[ix + 1] & 0xC0) | a
        self.s_2a51((m[0xFE38] - 8) & 0xFF, b)

    def s_1a38(self):
        m = self.m
        ix, iy = self.ix, self.iy
        if not (m[ix + 1] & 1):
            return
        a = m[iy + 7]
        p = m[ix + 2]
        if p & 0x80:
            a = (a + p) & 0xFF
            bad = bool(a & 0x80)
        else:
            a = a + p
            bad = a > 0xFF
            a &= 0xFF
        if not bad:
            for _ in range(3):
                a -= m[ix + 3]
                if a < 0:
                    bad = True
                    break
        if bad:
            m[ix + 1] = 0
            a = 0
        if m[0xFE2F]:
            return
        self.s_2a6e(a & 0xFF)

    # --- tracks ($2126) -----------------------------------------------------------------------
    def s_2126(self, e=0):
        """One tick of the track at ix (id in $FE38). e: register E at the call (used by the key
        off of an SSG track); returns E after (meaningful for the SSG tracks)."""
        m = self.m
        ix = self.ix
        if not (m[ix + 1] & 1):
            return e
        if not (m[ix] & 1):
            return self.s_213e()
        elif m[ix] & 2:
            return self.s_2263(e)
        else:
            return self.s_227f(e)

    def s_213e(self):
        """Parse the next event of the track, then play it. Returns register E (SSG tracks)."""
        m = self.m
        ix = self.ix
        m[ix] = (m[ix] & 0x08) | 0xF3
        hl = self.s_22d5(m[ix + 9] | (m[ix + 10] << 8))
        ix = self.ix
        m[ix + 9] = hl & 0xFF
        m[ix + 10] = hl >> 8
        tid = m[0xFE38]
        if tid == 0:
            self.s_13cd(m[ix] & 0xF0, m[ix + 13])
            return
        if tid >= 8:
            if tid == 0x0E:
                self.s_21dc()
                return
            a = m[ix + 2] - m[ix + 3]
            if a < 0:
                a = 0
            self.s_1422(tid, (m[ix + 1] & 0xC0) | a, m[ix] & 0xF0, m[ix + 13])
            return
        d, e = self.s_224b()
        if tid >= 5:
            self.s_2a44(m[ix + 3])
            return self.s_133c(tid, d, e)
        a = ((m[self.iy + 1] + m[ix + 2]) & 0xFF) + m[ix + 3]
        if a > 0xFF or a >= 0x7F:
            a = 0x7F
        self.s_29b8(tid, a)
        if not (m[ix] & 0x08):
            self.s_159b(tid, 0, e)
        self.s_12a6(tid, d, e)

    def s_21dc(self):
        """ADPCM-B track event."""
        m = self.m
        ix = self.ix
        if m[ix + 8] == 1:
            d = m[ix] & 0xF0
            e = m[ix + 6] | m[ix + 13]
        else:
            d, e = self.s_224b()
        a = (m[self.iy + 7] + m[ix + 2]) & 0xFF
        for _ in range(3):
            a -= m[ix + 3]
            if a < 0:
                a = 0
                break
        b = a
        if m[0xFE1D]:
            m[0xFE1F] = b
        if (m[ix] & 0x04) or not (m[ix] & 0x08):
            self.s_1476(0x0E, b, d, e)
            if m[ix] & 0x04:
                return
        else:
            self.s_1476(0x0E, b, 0x05, e)
        self.ya(0x11, m[ix + 1] & 0xC0)

    def s_224b(self):
        """Note -> (key flags d, note e) with transpose and the table $1EDD/$1F05."""
        m = self.m
        ix = self.ix
        e = self.s_1ec1(m[ix + 6], m[ix + 7])
        d = m[ix] & 0xF0
        e = (m[ix + 14] + m[ix + 13] + e) & 0xFF
        return d, e

    def s_1ec1(self, a, b):
        m = self.m
        a = (b + m[0x1EDD + a]) & 0xFF
        de = a | 0xFF00 if a & 0x80 else a
        return m[(0x1F05 + de) & 0xFFFF]

    def s_2263(self, e):
        m = self.m
        ix = self.ix
        m[ix + 4] = (m[ix + 4] - 1) & 0xFF
        if m[ix + 4]:
            return e
        m[ix] &= 0xFD
        if not m[ix + 5]:
            return self.s_2283(e)
        if m[ix] & 0x08:
            return e
        return self.s_159b(m[0xFE38], 0, e)

    def s_227f(self, e):
        m = self.m
        ix = self.ix
        m[ix + 5] = (m[ix + 5] - 1) & 0xFF
        if m[ix + 5]:
            return e
        return self.s_2283(e)

    def s_2283(self, e):
        m = self.m
        ix = self.ix
        m[ix] &= 0xFE
        if not (m[ix] & 0x08):
            tid = m[0xFE38]
            if tid == 0 or 5 <= tid < 8 or tid > 0x0E:
                self.s_159b(tid, 0, e)
        return self.s_213e()

    # --- track parser ($22D5) -----------------------------------------------------------------
    def s_22d5(self, hl):
        m = self.m
        while True:
            self.a_ = m[0xFE38]
            a = m[hl]
            if a == 0:
                hl += 1
                return self.s_2362(hl, m[hl])
            if a < 0x31:
                return self.s_2362(hl, a)
            if a < 0x60:
                self.d_ = 0                     # $23DC: trampoline in the other register set
                hl = self.CMDS[a - 0x31](self, (hl + 1) & 0xFFFF) & 0xFFFF
                continue
            if not (a & 0x80):
                raise RuntimeError('track byte %02X at %04X: the Z80 loops here' % (a, hl))
            # instrument
            self.s_1696(a - 0x80, self.a_)
            self.s_187e(m[0xFE38])
            hl += 1
            if m[hl] & 0x80:
                hl = self.s_2314(hl)
            if m[hl] & 0x80:
                hl = self.s_2344(hl)
            if m[hl] & 0x80:
                hl = self.s_233c(hl)

    def s_2314(self, hl):
        m = self.m
        tid = m[0xFE38]
        if tid < 8:
            m[self.ix + 2] = (m[hl] - 0x88) & 0xFF
        elif tid == 0x0E:
            m[self.ix + 2] = (m[hl] - 0xB8) & 0xFF
        else:
            if m[0xFE23]:
                return hl
            m[self.ix + 2] = (m[hl] - 0x80) & 0xFF
        return hl + 1

    def s_2344(self, hl):
        a = self.m[hl] & 0x0F
        a = (-(a & 0x0E)) & 0xFF if a & 1 else a & 0x0E
        self.m[self.ix + 14] = (a << 4) & 0xF0
        return hl + 1

    def s_233c(self, hl):
        self.m[self.ix + 15] = (self.m[hl] - 0xB8) & 0xFF
        return hl + 1

    def s_2362(self, hl, a):
        """Note event: duration, flags, pitch."""
        m = self.m
        ix = self.ix
        tid = m[0xFE38]
        self.a_ = tid
        b, a = self.s_2916(a)
        m[ix + 4] = b
        m[ix + 5] = a
        hl += 1
        f = m[hl]
        if f & 0x40:
            if tid == 0x0E:
                m[0xFE1D] = 0
            m[ix] = (m[ix] & 0x0F) | 0x04
            return hl + 2
        if f & 0x80:
            m[ix] &= 0xF7
        else:
            m[ix] |= 0x08
        if tid == 0x0E:
            m[0xFE1D] = 0xFF if f & 0x20 else 0
        m[ix + 3] = f & 0x1F
        hl += 1
        if (tid != 0 and tid < 8) or tid == 0x0E:
            m[ix + 6] = m[hl] & 0x0F
            m[ix + 13] = m[hl] & 0xF0
        else:
            m[ix + 13] = m[hl]
        return hl + 1

    def s_2916(self, a):
        """Duration a -> (gate b, rest a) with the quantize of the track (A' = id)."""
        m = self.m
        c = a
        q = (a >> 3) & 0x1F
        b = m[0xFCD9 + self.a_]
        if b == 7:
            return c, 0
        if q:
            b = ((b + 1) * q) & 0xFF
        else:
            b = m[(0x2A98 + b + ((c * 8) & 0xFF)) & 0xFFFF]
        return b, (c - b) & 0xFF

    # --- track commands ($31-$5F, table $23EF) -----------------------------------------------
    def loop_base(self, hl):
        """$2849: stack base of the current track."""
        m = self.m
        tid = m[0xFE38]
        if m[0xFC38]:
            tid = {0x0D: 0x0F, 0x0C: 0x11, 0x0B: 0x12}.get(tid, tid)
        return hl + ((tid * 16) & 0xFF)

    def c_2830(self, hl):          # $31/$32 loop start (count)
        m = self.m
        p = self.loop_base(0xF827)
        c = m[hl]
        hl += 1
        m[p] = (m[p] + 1) & 0xFF
        q = p + ((3 * m[p]) & 0xFF)
        m[q] = c
        m[q + 1] = hl & 0xFF
        m[q + 2] = hl >> 8
        self.d_ = hl >> 8
        return hl

    def c_2888(self, hl):          # $34/$38 loop end
        m = self.m
        p = self.loop_base(0xF827)
        q = p + ((3 * m[p]) & 0xFF)
        m[q] = (m[q] - 1) & 0xFF
        if m[q] == 0:
            m[p] = (m[p] - 1) & 0xFF
            self.d_ = 0
            return hl
        self.d_ = m[q + 2]
        return m[q + 1] | (m[q + 2] << 8)

    def c_28a4(self, hl):          # $35 call
        m = self.m
        p = self.loop_base(0xF957)
        m[p] = (m[p] + 1) & 0xFF
        q = p + ((3 * m[p]) & 0xFF)
        tgt = m[hl] | (m[(hl + 1) & 0xFFFF] << 8)
        ret = (hl + 2) & 0xFFFF
        m[q] = ret & 0xFF
        m[q + 1] = ret >> 8
        self.d_ = ret >> 8
        return tgt

    def c_28bd(self, hl):          # $36 return
        m = self.m
        p = self.loop_base(0xF957)
        a = m[p]
        if not a:
            return hl
        m[p] = (a - 1) & 0xFF
        q = p + ((3 * a) & 0xFF)
        return m[q] | (m[q + 1] << 8)

    def c_2612(self, hl):          # $33 timer B
        self.s_296a(self.m[hl])
        self.d_ = 0x26
        return hl + 1

    def c_261b(self, hl):          # $37 timer A
        m = self.m
        self.ya(0x25, m[hl])
        m[0xFAD3] = m[hl]
        self.ya(0x24, m[hl + 1])
        m[0xFAD2] = m[hl + 1]
        return hl + 2

    def c_282a(self, hl):          # $39 jump
        return self.rw(hl)

    def c_290d(self, hl):          # $3A transpose
        self.m[self.ix + 7] = (self.m[hl] - 0x88) & 0xFF
        return hl + 1

    def c_28d5(self, hl):          # $3B ADPCM-A sample
        ix, iy = self.ix, self.iy
        self.s_0203(self.m[hl])
        self.ix, self.iy = ix, iy
        return hl + 1

    def c_247c(self, hl):          # $3C $3E $48 $49 $4A no-op
        return hl

    def c_28f7(self, hl):          # $3D quantize
        self.s_2958(self.m[0xFE38], self.m[hl])
        return hl + 1

    def c_2901(self, hl):          # $3F fade
        self.m[0xFE23] = 1
        self.wb(self.iy + 2, self.m[hl])
        return hl + 1

    def c_27e8(self, hl):          # $40 end of song
        self.s_27e9()

    def s_27e9(self):
        m = self.m
        m[0xFE29] = 0
        m[0xFE28] = 0
        self.s_09dc()
        if not m[0xFE2F]:
            self.ya(0x10, 0x01)
            self.ya(0x10, 0x00)
            self.yb(0x00, 0x87)
        self.yb(0x01, 0x3F)
        raise IrqEnd

    def c_27e4(self, hl):          # $41 'di / halt'
        raise RuntimeError('track command $41 (halt): not used by the data of the game')

    def c_281c(self, hl):          # $42 jump to the loop point
        m = self.m
        ix = self.ix
        m[ix + 9] = m[ix + 11]
        m[ix + 10] = m[ix + 12]
        return m[ix + 11] | (m[ix + 12] << 8)

    def c_28e6(self, hl):          # $43 ADPCM-B sample
        ix, iy = self.ix, self.iy
        self.s_04d1(self.m[hl])
        self.ix, self.iy = ix, iy
        return hl + 1

    def c_2744(self, hl):          # $44 pan
        m = self.m
        ix = self.ix
        tid = m[0xFE38]
        if tid < 5:
            if tid < 3:
                c = 0xB4 + tid
                p = 0xFAAE + c
            else:
                c = 0xB4 + tid - 2
                p = 0xFB35 + c
            m[p] &= 0x3F
            a = ((m[hl] & 3) << 6) & 0xFF
            m[ix + 1] |= a
            m[p] |= a
            self.d_ = c
            if tid < 3:
                self.ya(c, m[p])
            else:
                self.yb(c, m[p])
            return hl + 1
        if tid < 8:
            return hl + 1
        if tid < 0x0E:
            ch = tid - 8
            self.d_ = 8 + ch
            b = m[0xFC58 + ch] & 0x1F
            e = ((m[hl] << 6) & 0xC0)
            m[ix + 1] = (m[ix + 1] & 0x3F) | e
            m[0xFC58 + ch] = e | b
            return hl + 1
        m[ix + 1] = (m[ix + 1] & 0x3F) | ((m[hl] << 6) & 0xC0)
        return hl + 1

    def c_273e(self, hl):          # $45
        self.m[0xFC3E] = 0
        return hl

    def c_26f7(self, hl):          # $46 ADPCM-B sample mode
        m = self.m
        a = m[hl]
        if a < 0x40:
            m[self.ix + 8] = 1
        elif a < 0x80:
            m[0xFE3C] = m[0x9BD7 + a - 0x40]                # $1618
            m[self.ix + 8] = 2
        elif a < 0xC0:
            self.ww(0xFE3C, 0x9C97 + 8 * (a - 0x80))        # $160B
            m[self.ix + 8] = 0
        return hl + 1

    def c_26eb(self, hl):          # $47 start a song
        self.s_0f25(self.m[hl])
        raise IrqEnd

    def c_268c(self, hl):          # $4B ADPCM-B pitch sweep
        m = self.m
        alt = False
        if not m[0xFC38]:
            m[0xFC31] = 1
            alt = bool(m[0xFC35])
        else:
            m[0xFC32] = 1
        if alt:
            regs = (0xFAAA, 0xFAA9, 0xFAAC, 0xFAAE, 0xFAB0)
        else:
            regs = (0xFA90, 0xFA8F, 0xFA92, 0xFA94, 0xFA96)
        m[regs[0]] = m[hl]
        m[regs[1]] = m[hl + 1]
        for k in range(3):
            m[regs[2 + k]] = m[hl + 2 + 2 * k]
            m[regs[2 + k] + 1] = m[hl + 3 + 2 * k]
        return hl + 8

    def c_267e(self, hl):          # $4C
        self.m[0xFC33] = self.m[hl]
        return hl + 1

    def c_272f(self, hl):          # $4D
        m = self.m
        for k in range(6):
            m[0xFC07 + 7 * k] = 0
        self.d_ = 0
        return hl

    def c_2675(self, hl):          # $4E LFO
        self.ya(0x22, self.m[hl])
        return hl + 1

    def c_2661(self, hl):          # $4F vibrato off/on
        m = self.m
        self.wb(0xFC3A + ((m[0xFE38] - 1) & 0xFF), m[hl])
        self.d_ = 0
        return hl + 1

    def c_2658(self, hl):          # $50 any part A register
        self.ya(self.m[hl], self.m[hl + 1])
        return hl + 2

    def c_2651(self, hl):          # $51 SSG mixer bits
        self.m[0xFE1A] = self.m[hl]
        return hl + 1

    def c_2685(self, hl):          # $52
        self.m[0xFC34] = self.m[hl]
        return hl + 1

    def c_2639(self, hl):          # $53 SSG envelope
        m = self.m
        self.ya(0x0D, m[hl])
        self.ya(0x0B, m[hl + 1])
        self.ya(0x0C, m[hl + 2])
        return hl + 3

    def c_2601(self, hl):          # $54 SSG jingle
        ix, iy = self.ix, self.iy
        self.s_08ba(self.m[hl])
        self.ix, self.iy = ix, iy
        return hl + 1

    def c_25e7(self, hl):          # $55 end of the SSG jingle
        m = self.m
        if m[0xFE40] == 4:
            m[0xFE40] = 0
        m[0xFE18] = 0
        self.s_09f5()
        raise IrqEnd

    def c_25de(self, hl):          # $56 volume
        self.m[self.ix + 2] = (self.m[hl] - 0x80) & 0xFF
        return hl + 1

    def c_2591(self, hl):          # $57 ADPCM-B volume ramp
        m = self.m
        alt = False
        if not m[0xFC38]:
            m[0xFC31] = 1
            alt = bool(m[0xFC35])
        else:
            m[0xFC32] = 1
        regs = (0xFAB6, 0xFABB, 0xFAB7, 0xFAB8, 0xFAB9) if alt else (0xFA9C, 0xFAA1, 0xFA9D, 0xFA9E, 0xFA9F)
        for k in range(5):
            m[regs[k]] = m[hl + k]
        return hl + 5

    def c_257e(self, hl):          # $58
        m = self.m
        m[0xFC32 if m[0xFC35] else 0xFC31] = m[hl]
        return hl + 1

    def c_255d(self, hl):          # $59 ADPCM-B effect off
        m = self.m
        m[0xFC35] = 0
        m[0xFE2F] = 0
        self.ya(0x10, 0x01)
        self.ya(0x1C, 0x80)
        self.ya(0x1C, 0x00)
        self.ya(0x10, 0x00)
        return hl

    def c_2507(self, hl):          # $5A ADPCM-A effect track off
        m = self.m
        tid = m[0xFE38]
        if tid == 0x0C:
            m[0xFBFC] = 0
            bit = 0x10
        elif tid == 0x0D:
            m[0xFC05] = 0
            bit = 0x20
        else:
            m[0xFBF3] = 0
            bit = 0x08
        self.yb(0x00, 0x80 | bit)
        self.ya(0x1C, bit)
        self.ya(0x1C, 0x00)
        return hl

    def c_24fd(self, hl):          # $5B
        self.m[0xFC39] = self.m[hl]
        self.m[0xFA88] = self.m[hl]
        return hl + 1

    def c_24f6(self, hl):          # $5C
        self.m[0xFA89] = self.m[hl]
        return hl + 1

    def c_24ef(self, hl):          # $5D
        self.m[0xFC34] = self.m[hl]
        return hl + 1

    def c_24e8(self, hl):          # $5E
        self.m[0xFE1E] = self.m[hl]
        return hl + 1

    def c_247e(self, hl):          # $5F SSG sweep
        m = self.m
        tid = m[0xFE38]
        if tid == 5:
            ix, src = 0xF806, 0xF800
        elif tid == 6:
            ix, src = 0xF811, 0xF802
        elif tid == 7:
            ix, src = 0xF81C, 0xF804
        else:
            return hl
        if m[ix]:
            return hl + 1
        m[0xFE3E] = 0
        m[0xFE3F] = 0
        m[ix] = 0xFF
        m[ix + 1] = m[src]
        m[ix + 2] = m[src + 1]
        m[ix + 7] = m[ix + 8] = m[hl]
        m[ix + 3] = 0
        m[ix + 4] = 0
        return hl + 1

    CMDS = (c_2830, c_2830, c_2612, c_2888, c_28a4, c_28bd, c_261b, c_2888, c_282a, c_290d, c_28d5,
            c_247c, c_28f7, c_247c, c_2901, c_27e8, c_27e4, c_281c, c_28e6, c_2744, c_273e, c_26f7,
            c_26eb, c_247c, c_247c, c_247c, c_268c, c_267e, c_272f, c_2675, c_2661, c_2658, c_2651,
            c_2685, c_2639, c_2601, c_25e7, c_25de, c_2591, c_257e, c_255d, c_2507, c_24fd, c_24f6,
            c_24ef, c_24e8, c_247e)

    # --- FM -----------------------------------------------------------------------------------
    def s_12a6(self, a, d, e):
        """FM channel a (1-4): key off/on (d = key bits), F-number of note e (+ detune)."""
        m = self.m
        if a >= 3:
            port, shadow, b, h = 6, 0xFB65 + a - 2, a - 2, 4
        else:
            port, shadow, b, h = 4, 0xFADE + a, a, 0
        self.d_ = 0
        k = b | h | d
        self.ya(0x28, k)
        m[0xFAD6] = k
        if not (k & 0xF0):
            return
        hl = 0x2B80 + 2 * (e & 0x1F)
        fn = m[hl] | (m[hl + 1] << 8)
        det = m[self.ix + 15]
        fn = (fn + (det | 0xFF00 if det & 0x80 else det)) & 0xFFFF
        hi = (((e >> 2) & 0x38) | (fn >> 8)) & 0xFF
        lo = fn & 0xFF
        self.yport(port, 0xA4 + b, hi)
        self.yport(port, 0xA0 + b, lo)
        m[shadow + 0x70] = lo
        m[shadow + 0x74] = hi
        self.d_ = hi
        self.s_1c2f()

    def s_29b8(self, a, b):
        """FM volume b on the carrier operators of channel a (algorithm from the $B0 shadow)."""
        m = self.m
        if a >= 3:
            port, base, k = 6, 0xFB65, a - 2
        else:
            port, base, k = 4, 0xFADE, a
        self.a_ = 0x40 + k
        sh = base + k
        b &= 0x7F
        mask = m[0x2A82 + (m[sh + 0x80] & 7)]
        for bit, off in ((1, 0), (2, 8), (4, 4), (8, 12)):
            if mask & bit:
                m[sh + 0x10 + off] = b
                self.yport(port, 0x40 + k + off, b)

    def s_1696(self, a, c):
        """Load FM patch a into the register shadow of channel c."""
        m = self.m
        ix = (0x2C00 + 52 * a) & 0xFFFF
        if c >= 5 or c == 0:
            return
        if c >= 3:
            hl = 0xFB65 + c - 2
        else:
            hl = 0xFADE + c
        base = hl

        def put(v):
            nonlocal hl
            self.wb(hl, v)
            hl += 4

        for dt, mul in ((2, 6), (4, 8), (3, 7), (5, 9)):
            v = m[ix + dt]
            if v >= 4:
                v = ((-v) & 0xFF) | 4
            v = ((v >> 4) | (v << 4)) & 0xFF
            put(v | m[ix + mul])
        mask = m[0x2A82 + m[ix + 1]]
        for bit, off in ((1, 10), (4, 12), (2, 11), (8, 13)):
            if not (mask & bit):
                self.wb(hl, m[ix + off])
            hl += 4
        for ks, ar in ((14, 18), (16, 20), (15, 19), (17, 21)):
            v = m[ix + ks]
            put((((v >> 2) | (v << 6)) & 0xFF) | m[ix + ar])
        for bit, dr in ((1, 22), (4, 24), (2, 23), (8, 25)):
            put((0x80 if m[ix + 51] & bit else 0) | m[ix + dr])
        for sr in (26, 28, 27, 29):
            put(m[ix + sr])
        for sl, rr in ((30, 34), (32, 36), (31, 35), (33, 37)):
            v = m[ix + sl]
            put((((v >> 4) | (v << 4)) & 0xFF) | m[ix + rr])
        for eg in (38, 40, 39, 41):
            put(m[ix + eg])
        v = m[ix]
        self.wb(base + 0x80, (((v << 3) | (v >> 5)) & 0xFF) | m[ix + 1])
        self.wb(base + 0x84, (m[base + 0x84] & 0xC0) | m[ix + 50])
        self.s_181e(ix)

    def s_181e(self, ix):
        """Software vibrato parameters of the patch."""
        m = self.m
        iy = (0xFC80 + 16 * (m[0xFE38] or 256)) & 0xFFFF
        w = self.wb
        w(iy + 2, m[ix + 42])
        w(iy + 3, m[ix + 43])
        w(iy + 0, m[ix + 44])
        w(iy + 1, m[ix + 45])
        w(iy + 8, 0)
        b, e = m[ix + 46], m[ix + 47]
        de = 0
        if b:
            se = e | 0xFF00 if e & 0x80 else e
            de = (b * se) & 0xFFFF
        w(iy + 4, de & 0xFF)
        w(iy + 5, de >> 8)
        w(iy + 15, m[ix + 48])

    def s_187e(self, a):
        """Write the shadow of FM channel a to the chip ($30-$9C, $B0, $B4)."""
        m = self.m
        if a >= 5 or a == 0:
            return
        if a >= 3:
            port, sh, k = 6, 0xFB65 + a - 2, a - 2
        else:
            port, sh, k = 4, 0xFADE + a, a
        for i in range(28):
            self.yport(port, (0x30 + k + 4 * i) & 0xFF, m[sh + 4 * i])
        self.yport(port, 0xB0 + k, m[sh + 0x80])
        self.yport(port, 0xB4 + k, m[sh + 0x84])
        self.d_ = 0

    # --- SSG ----------------------------------------------------------------------------------
    def s_133c(self, a, d, e):
        """SSG tone channel a (5-7): mixer, period of note e."""
        m = self.m
        if m[{5: 0xF806, 6: 0xF811}.get(a, 0xF81C)]:      # $13FF: sweep running
            return e
        ch = (a - 5) & 0xFF
        c = e
        m[0xFE45] = d
        bit = m[0x2AD8 + ch] if d else 0
        self.ya(0x07, self.shadow[7] & ~bit & 0xFF)       # 'in a,($05)' after selecting reg 7
        hl = 0x2BC0 + 2 * (c & 0x1F)
        de = m[hl] | (m[hl + 1] << 8)
        de >>= (c >> 5)
        tid = m[0xFE38]
        if tid and m[0xFE45]:
            self.ww({5: 0xF800, 6: 0xF802}.get(tid, 0xF804), de)
        self.a_ = c >> 5
        self.ya(2 * ch, de & 0xFF)
        self.ya(2 * ch + 1, de >> 8)
        return de & 0xFF

    def s_13cd(self, d, e):
        """SSG noise (track 0): period e, mixer."""
        m = self.m
        s = self.shadow[7]
        if d:
            self.ya(0x06, e)
            self.ya(0x07, ~((~s & 0xC7) | m[0xFE1A]) & 0xFF)
        else:
            self.ya(0x07, ~(~s & 0xC7) & 0xFF)

    def s_2a44(self, b):
        """SSG volume: register A' + 3."""
        self.ya((self.a_ + 3) & 0xFF, b)
        self.a_ = b

    # --- ADPCM-A ------------------------------------------------------------------------------
    def s_1422(self, a, b, d, e):
        """ADPCM-A music channel a-8: level/pan b, key d, sample e."""
        m = self.m
        save = self.ix
        c = a - 8
        if self.s_0331(c):
            sl = self.ix
            if m[0xFC38]:
                if not m[sl + 7]:
                    self.ix = save
                    return
                if not d:
                    self.s_15c4(c)
                    self.ix = save
                    return
                self.s_2a51(c, b)
                if m[save] & 0x08:
                    self.ix = save
                    return
                self.ix = 0x90E5 + 11 * e
                self.s_0232(c)
                self.ix = save
                return
            if m[sl] or m[sl + 7]:
                self.ix = save
                return
        if not d:
            self.s_15c4(c)
            self.ix = save
            return
        if not m[0xFE23]:
            self.s_2a51(c, b)
        if not (m[save] & 0x08):
            self.ix = 0x90E5 + 11 * e
            self.s_0232(c)
        self.ix = save

    def s_15c4(self, c):
        """ADPCM-A channel c key off."""
        bit = self.m[0x2AD8 + c]
        self.yb(0x00, 0x80 | bit)
        self.a_ = 0x80 | bit
        self.ya(0x1C, bit)
        self.ya(0x1C, 0x00)

    def s_2a51(self, a, b):
        self.m[0xFC58 + a] = b
        self.yb(0x08 + a, b)

    # --- key off dispatch ---------------------------------------------------------------------
    def s_159b(self, a, d, e):
        """Key off of track a (d = 0). e: register E (the SSG key off writes the period of 'note'
        e); returns E after for the SSG tracks."""
        if a == 0:
            self.s_13cd(0, 0)            # $13ED (d = 0)
        elif a < 5:
            self.s_12a6(a, d, e)
        elif a < 8:
            return self.s_133c(a, d, e)
        else:
            self.s_15ad(a)
        return e

    def s_15ad(self, a):
        m = self.m
        if a == 0x0E:
            self.s_15e9()
            return
        save = self.ix
        c = (a - 8) & 0xFF
        if self.s_0331(c) and m[self.ix]:
            self.ix = save
            return
        self.s_15c4(c)
        self.ix = save

    def s_15e9(self):
        m = self.m
        if not m[0xFC38] and m[0xFE2F]:
            return
        self.ya(0x11, 0x00)

    # --- ADPCM-B ------------------------------------------------------------------------------
    def s_1476(self, a, b, d, e):
        """ADPCM-B music note: volume b, key d (5 = tie), note e (ix = track)."""
        m = self.m
        save_ix = self.ix
        m[0xFC37] = b
        if m[0xFC38]:
            if not m[0xFC35]:
                return
        elif m[0xFE2F]:
            return
        if not (m[0xFA89] if m[0xFC35] else m[0xFA88]):
            m[0xFC8B] = b
        if not d:
            self.ya(0x11, 0x00)          # $15FD
            return
        self.d_ = d
        mode = m[save_ix + 8]
        if mode == 0:
            hl, a = self.s_1623(self.rw(0xFE3C), e)
        elif mode == 1:
            a = e
            hl = None
        else:
            hl = self.s_1649(e)
            a = m[0xFE3C]
        self.ix = (0x963D + 26 * a) & 0xFFFF                 # $0795
        if hl is None:
            hl = self.rw(self.ix + 10)
        save_iy = self.iy
        self.iy = 0xFC80
        if not (m[0xFC32] if m[0xFC35] else m[0xFC31]):
            self.s_07cf()
        if d == 5:
            self.s_06c0(hl)
        else:
            self.s_1e75()
            if self.s_1ce2(m[0xFC37]):
                self.d_ = 0x1B
            self.s_05f8(hl)
        self.iy = save_iy
        self.ix = save_ix

    def s_1649(self, e):
        a = ((((e & 0xE0) - 0x40) & 0xFF) >> 1) & 0x70
        return self.rw(0x9C17 + 2 * ((e & 0x0F) | a))

    def s_1623(self, hl, e):
        m = self.m
        b = (e & 0xE0) >> 1
        s = m[(hl + ((e >> 5) & 7)) & 0xFFFF]
        hl = self.rw(0x9D47 + 2 * ((e & 0x0F) | b))
        self.a_ = s
        return hl, s

    def s_2a6e(self, b):
        self.m[0xFC8B] = b
        self.ya(0x1B, b)
