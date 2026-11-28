#!/usr/bin/env python3
"""SNDV.DAT: the ADPCM samples of the V ROMs (051-v2.v1 + 051-v4.v2, 4 MB) that the sound driver can
play, packed (2.9 MB: the sound fits in the ST-RAM a real Falcon leaves, docs/sound.md).

The samples the driver can start are those of its two tables in the M1 ROM (tools-py/vp_snd.py):
ADPCM-A entries 1-$75 at $90E5 + 11 x n (start, end: words at +1, +3, in 256-byte units), ADPCM-B
entries 1-$37 at $963D + 26 x n (start, end: words at +1, +3). The effect sequences and the music
only use them (checked: every code $20-$FF played by the model, tools-py/vp_snd.py, starts only
ranges of these tables). The 1 KB pages that hold a sample are kept, in their order.

File: 'SNDV', the bytes of data (long), then 4096 longs: for each 1 KB page of the 4 MB, the offset
in the V ROM minus the offset in the data (-1: a page not kept), then the data. src/ymhost.i
(ym_vrom_load, ym_start) reads it. The C twin: sndv_map in src/conv/conv.c (same file to the byte,
scripts/conv_test.sh).

Usage: make_sndv.py M1 V1 V2 OUT
"""
import struct
import sys

A_TABLE, A_N, A_SIZE = 0x90E5, 0x75, 11
B_TABLE, B_N, B_SIZE = 0x963D, 0x37, 26
PAGE = 1024
PAGES = 4096
NONE = 0xFFFFFFFF


def sndv_map(m1):
    """The deltas of the 4096 pages (NONE: not kept), the bytes of data."""
    w = lambda a: m1[a] | (m1[a + 1] << 8)
    used = bytearray(PAGES)
    for base, n, size in ((A_TABLE, A_N, A_SIZE), (B_TABLE, B_N, B_SIZE)):
        for e in range(1, n + 1):
            ix = base + size * e
            s, t = w(ix + 1), w(ix + 3)
            for p in range(s >> 2, min(t >> 2, PAGES - 1) + 1):    # (s > t: none)
                used[p] = 1
    delta, k = [], 0
    for p in range(PAGES):
        if used[p]:
            delta.append((p - k) * PAGE)
            k += 1
        else:
            delta.append(NONE)
    return delta, k * PAGE


def main():
    m1, v1, v2, out = sys.argv[1:5]
    m1 = open(m1, "rb").read()
    vrom = open(v1, "rb").read() + open(v2, "rb").read()
    delta, size = sndv_map(m1)
    data = b"".join(vrom[p * PAGE:(p + 1) * PAGE] for p in range(PAGES) if delta[p] != NONE)
    assert len(data) == size
    with open(out, "wb") as f:
        f.write(b"SNDV" + struct.pack(">L", size) + struct.pack(">4096L", *delta) + data)
    print(f"SNDV.DAT: {size // 1024} KB of samples (of {len(vrom) // 1024})")


if __name__ == "__main__":
    main()
