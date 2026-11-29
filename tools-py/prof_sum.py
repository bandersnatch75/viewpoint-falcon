#!/usr/bin/env python3
"""Cycles per routine from a Hatari CPU profile ("profile save", scripts/profile.sh).

Sums the "used cycles" of each instruction under the last symbol seen (self
cycles: callees are counted in their own routine). Areas outside the program
(TOS ROM...) are summed by area.

Usage: prof_sum.py prof.txt [N] [PROG.PRG TEXT]   (N routines listed, default 40)
When the profile has no symbols (Hatari no longer names the program's area: the GEMDOS
program is not tracked), PROG.PRG's DRI symbol table and its text address in memory (hex, from
"info basepage") give the routines.
"""
import bisect
import re
import struct
import sys


def prg_symbols(prg, text):
    """[(address, name)] of the text symbols of a TOS program loaded at text; its text size."""
    d = open(prg, "rb").read()
    tl, dl, _, sl = struct.unpack_from(">IIII", d, 2)
    st = d[28 + tl + dl:28 + tl + dl + sl]
    syms = sorted((text + struct.unpack_from(">I", st, i + 10)[0],
                   st[i:i + 8].rstrip(b"\0").decode("latin1"))
                  for i in range(0, len(st) - 13, 14) if struct.unpack_from(">H", st, i + 8)[0] & 0x0200)
    return syms, tl


def main():
    path = sys.argv[1]
    top = int(sys.argv[2]) if len(sys.argv) > 2 else 40
    areas, cps, sym, per = {}, 16e6, None, {}
    text = None
    psyms = None
    if len(sys.argv) > 4:
        psyms, tl = prg_symbols(sys.argv[3], int(sys.argv[4], 16))
        pkeys = [a for a, _ in psyms]
        areas_prog = (int(sys.argv[4], 16), int(sys.argv[4], 16) + tl)
    for line in open(path, errors="replace"):
        if line.startswith("Cycles/second:"):
            cps = float(line.split()[1])
        m = re.match(r"^(\w+):\t+0x([0-9a-f]+)-0x([0-9a-f]+)", line)
        if m:
            areas[m.group(1)] = (int(m.group(2), 16), int(m.group(3), 16))
            continue
        m = re.match(r"^([A-Za-z_.][\w.]*):\s*$", line)
        if m:
            sym = m.group(1)
            continue
        m = re.match(r"^\$?([0-9a-f]{6,8}) .*% \(([^)]*)\)$", line)
        if not m:
            continue
        addr = int(m.group(1), 16)
        cyc = int(m.group(2).split(",")[1])
        if psyms and areas_prog[0] <= addr < areas_prog[1]:
            i = bisect.bisect_right(pkeys, addr) - 1
            key = psyms[i][1] if i >= 0 else "?"
            per[key] = per.get(key, 0) + cyc
            continue
        lo, hi = areas.get("PROGRAM_TEXT", (0, 0))
        if lo <= addr < hi:
            key = sym or "?"
        else:
            key = next((f"[{n}]" for n, (a, b) in areas.items()
                        if n != "PROGRAM_TEXT" and a <= addr < b), "[other]")
        per[key] = per.get(key, 0) + cyc
    total = sum(per.values())
    print(f"total {total} cycles = {total / cps:.3f} s")
    for k, c in sorted(per.items(), key=lambda kv: -kv[1])[:top]:
        print(f"{c / total * 100:6.2f}% {c / cps * 1000:9.1f} ms  {k}")


if __name__ == "__main__":
    main()
