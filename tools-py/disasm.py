#!/usr/bin/env python3
"""Minimal 68000 disassembler for Amiga binaries (hunk format) or raw ones.

Usage:
  disasm.py file [--raw] [--base ADDR] [--start OFF] [--len N]

Without --raw, the file is read as a hunk executable (HUNK_HEADER $3f3)
and the first code hunk is disassembled with base 0.
"""
import argparse
import struct
import sys

from capstone import Cs, CS_ARCH_M68K, CS_MODE_M68K_000


def load_hunk(data):
    """Returns the contents of the first HUNK_CODE of an Amiga executable."""
    if struct.unpack(">I", data[:4])[0] != 0x3F3:
        raise ValueError("not a hunk executable")
    pos = 4
    while struct.unpack(">I", data[pos:pos + 4])[0]:  # names of resident libraries
        pos += 4 + struct.unpack(">I", data[pos:pos + 4])[0] * 4
    pos += 4
    _, first, last = struct.unpack(">III", data[pos:pos + 12])
    pos += 12 + (last - first + 1) * 4
    while pos < len(data):
        kind = struct.unpack(">I", data[pos:pos + 4])[0] & 0x3FFFFFFF
        if kind in (0x3E9, 0x3EA):  # HUNK_CODE / HUNK_DATA
            n = struct.unpack(">I", data[pos + 4:pos + 8])[0] * 4
            return data[pos + 8:pos + 8 + n]
        raise ValueError(f"unexpected hunk ${kind:x}")
    raise ValueError("no code hunk")


def disasm(code, base, start, length, out=sys.stdout):
    md = Cs(CS_ARCH_M68K, CS_MODE_M68K_000)
    md.skipdata = True
    end = len(code) if length is None else min(len(code), start + length)
    for ins in md.disasm(code[start:end], base + start):
        raw = code[ins.address - base:ins.address - base + ins.size].hex()
        print(f"{ins.address:06x}  {raw:<20} {ins.mnemonic:<8} {ins.op_str}", file=out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("file")
    ap.add_argument("--raw", action="store_true", help="raw file, not a hunk")
    ap.add_argument("--base", type=lambda s: int(s, 0), default=0)
    ap.add_argument("--start", type=lambda s: int(s, 0), default=0)
    ap.add_argument("--len", type=lambda s: int(s, 0), default=None)
    a = ap.parse_args()
    data = open(a.file, "rb").read()
    code = data if a.raw else load_hunk(data)
    disasm(code, a.base, a.start, a.len)


if __name__ == "__main__":
    main()
