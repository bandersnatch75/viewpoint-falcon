#!/usr/bin/env python3
"""Convert a .neo file to a MAME viewpoin ROM set (viewpoin/ folder).

The .neo format stores P-ROM byte-swapped and C-ROM byte-interleaved.
MAME expects the original split ROMs.

Usage: neo_to_mame.py INPUT.neo OUTPUT_DIR
"""
import os
import struct
import sys


def main():
    neo_path = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/Downloads/Viewpoint.neo")
    out_dir = sys.argv[2] if len(sys.argv) > 2 else os.path.join(
        os.path.dirname(__file__), "..", "emu", "mame", "roms", "viewpoin"
    )
    os.makedirs(out_dir, exist_ok=True)

    data = open(neo_path, "rb").read()
    if data[:4] != b"NEO\x01":
        print("Not a .neo file")
        sys.exit(1)

    sizes = struct.unpack_from("<6I", data, 4)
    names = ["P", "S", "M", "V1", "V2", "C"]
    off = 0x1000
    roms = {}
    for n, sz in zip(names, sizes):
        roms[n] = data[off:off + sz]
        off += sz
        print(f"  {n}-ROM: {sz} bytes")

    # P-ROM: stored in native 68000 byte order in .neo — no swap needed
    open(os.path.join(out_dir, "051-p1.p1"), "wb").write(roms["P"])
    print(f"  -> 051-p1.p1 ({len(roms['P'])} bytes)")

    # S-ROM: as-is
    open(os.path.join(out_dir, "051-s1.s1"), "wb").write(roms["S"])
    print(f"  -> 051-s1.s1 ({len(roms['S'])} bytes)")

    # M-ROM: as-is
    open(os.path.join(out_dir, "051-m1.m1"), "wb").write(roms["M"])
    print(f"  -> 051-m1.m1 ({len(roms['M'])} bytes)")

    # V-ROM: split into 2MB chunks
    v1 = roms["V1"]
    open(os.path.join(out_dir, "051-v2.v1"), "wb").write(v1[:0x200000])
    print(f"  -> 051-v2.v1 ({min(len(v1), 0x200000)} bytes)")
    if len(v1) > 0x200000:
        open(os.path.join(out_dir, "051-v4.v2"), "wb").write(v1[0x200000:0x400000])
        print(f"  -> 051-v4.v2 ({min(len(v1) - 0x200000, 0x200000)} bytes)")

    # C-ROM: de-interleave (byte 0=C1, byte 1=C2, byte 2=C1, ...)
    c = roms["C"]
    c_len = min(len(c), 0x400000)  # 4MB max (2x 2MB)
    c1 = bytearray(c_len // 2)
    c2 = bytearray(c_len // 2)
    for i in range(c_len // 2):
        c1[i] = c[i * 2]
        c2[i] = c[i * 2 + 1]
    open(os.path.join(out_dir, "051-c1.c1"), "wb").write(c1)
    open(os.path.join(out_dir, "051-c2.c2"), "wb").write(c2)
    print(f"  -> 051-c1.c1 + 051-c2.c2 ({len(c1)} bytes each)")

    print(f"\nROM set written to {out_dir}/")
    print("Run: mame viewpoin -rompath emu/mame/roms")


if __name__ == "__main__":
    main()
