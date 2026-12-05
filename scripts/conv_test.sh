#!/bin/bash
# The converter in C (src/conv/conv.c), built for the Mac, against the files of make_vp.py: the same
# contents to the byte?  Both modes: 6 planes (build/data), 4 planes (build/data4, the converter's P4).
# Usage: scripts/conv_test.sh
cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." || exit 1
make -s || exit 1
make -s p4 || exit 1
T="$(mktemp -d)"; mkdir -p "$T/out/P4"
cc -O1 -g -fsanitize=address,undefined -Wall -Wextra -I build/data -I build/data4 -o "$T/convt" src/conv/conv.c src/conv/test_main.c || exit 1
"$T/convt" emu/mame/roms/viewpoin "$T/out" || exit 1
tools/venv/bin/python - "$T/out" <<'P'
import os, sys
bad = 0
for src, sub in (("build/data", ""), ("build/data4", "P4")):
    for f in sorted(os.listdir(src)):
        if not (f.startswith("stg") or f == "vp.bin") or not f.endswith(".bin"):
            continue
        a = open(os.path.join(src, f), "rb").read()
        p = os.path.join(sys.argv[1], sub, f.upper().replace(".BIN", ".DAT"))
        b = open(p, "rb").read() if os.path.exists(p) else b""
        k = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), None)
        n = sum(x != y for x, y in zip(a, b))
        ok = a == b
        bad += not ok
        print(f"{os.path.join(sub, f)}: {'identical' if ok else f'DIFFERENT: {len(a)} / {len(b)} bytes, first at {k}, {n} bytes'}")
print("SNDQ.DAT:", "identical" if open("emu/hd/DATA/SNDQ.DAT", "rb").read()
      == open(os.path.join(sys.argv[1], "SNDQ.DAT"), "rb").read() else "DIFFERENT")
a = open("emu/hd/DATA/VPID.DAT", "rb").read()
bad += a != open(os.path.join(sys.argv[1], "VPID.DAT"), "rb").read()
print("VPID.DAT:", a.hex())
a = open("emu/hd/DATA/P4/VPID.DAT", "rb").read()
bad += a != open(os.path.join(sys.argv[1], "P4", "VPID.DAT"), "rb").read()
print("P4/VPID.DAT:", a.hex())
sys.exit(bad > 0)
P
R=$?; rm -rf "$T"; exit $R
