#!/usr/bin/env python3
"""Cycles per routine from a Hatari CPU profile ("profile save", scripts/profile.sh).

Sums the "used cycles" of each instruction under the last symbol seen (self
cycles: callees are counted in their own routine). Areas outside the program
(TOS ROM...) are summed by area.

Usage: prof_sum.py prof.txt [N]   (N routines listed, default 40)
"""
import re
import sys


def main():
    path = sys.argv[1]
    top = int(sys.argv[2]) if len(sys.argv) > 2 else 40
    areas, cps, sym, per = {}, 16e6, None, {}
    text = None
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
