#!/usr/bin/env python3
"""Dump the per-stage spawn tables of Viewpoint from the P-ROM (MAME 051-p1.p1).

Format (see docs/analysis.md, "Stage spawn tables"):
  $020000.l -> type script table, $020004.l -> stage table (one pointer per stage).
  Stage block: count.w, (count-1) relative section offsets .w, then records:
    pos.w  flags.w  u.w  v.w  param.b type.b  [script.l if type == $FF]
  terminated by pos == $FFFF.  pos is compared with the integer part of the
  16.16 scroll counter a6+$A12.  Screen projection: x = u+v, y = (v-u)/2.

STAGE is the index in the stage table (a6+$E): 0 is empty, 1-6 are presumed
to be stages 1-6, 7-14 are small extra blocks.

Usage: vp_waves.py [STAGE] [--csv]
"""
import os
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROM = os.path.join(ROOT, "emu", "mame", "roms", "viewpoin", "051-p1.p1")


def load_prom():
    raw = open(PROM, "rb").read()
    p = bytearray(len(raw))
    p[0::2] = raw[1::2]
    p[1::2] = raw[0::2]
    return bytes(p)


def s16(v):
    return v - 0x10000 if v & 0x8000 else v


def stage_records(p, stage):
    w = lambda a: struct.unpack_from(">H", p, a)[0]
    l = lambda a: struct.unpack_from(">I", p, a)[0]
    stage_tab = l(0x20004)
    base = l(stage_tab + stage * 4)
    count = w(base)
    sections = []
    for i in range(count - 1):
        a = base + 2 + i * 2
        sections.append(a + w(a))
    recs = []
    a = sections[0]
    while w(a) != 0xFFFF:
        pos, flags, u, v = w(a), w(a + 2), s16(w(a + 4)), s16(w(a + 6))
        param, typ = p[a + 8], p[a + 9]
        script = None
        size = 10
        if typ == 0xFF:
            script = l(a + 10)
            size = 14
        sec = max(i for i, s in enumerate(sections) if s <= a)
        recs.append(dict(addr=a, section=sec, pos=pos, flags=flags, u=u, v=v,
                         param=param, type=typ, script=script))
        a += size
    return base, sections, recs


def type_script(p, typ):
    l = lambda a: struct.unpack_from(">I", p, a)[0]
    return l(l(0x20000) + typ * 4)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    csv = "--csv" in sys.argv
    stage = int(args[0]) if args else 1
    p = load_prom()
    base, sections, recs = stage_records(p, stage)
    if csv:
        print("addr,section,pos,flags,u,v,x,y,param,type,script")
    else:
        print(f"stage {stage}: block ${base:06X}, sections "
              + " ".join(f"${s:06X}" for s in sections) + f", {len(recs)} records")
    for r in recs:
        x, y = r["u"] + r["v"], (r["v"] - r["u"]) // 2
        scr = r["script"] if r["script"] is not None else type_script(p, r["type"])
        if csv:
            print(f"{r['addr']:#x},{r['section']},{r['pos']},{r['flags']:#06x},"
                  f"{r['u']},{r['v']},{x},{y},{r['param']:#04x},{r['type']:#04x},{scr:#x}")
        else:
            print(f"${r['addr']:06X} s{r['section']} pos={r['pos']:5d} fl={r['flags']:04X} "
                  f"u={r['u']:6d} v={r['v']:6d} (x={x:6d} y={y:6d}) "
                  f"type={r['param']:02X}:{r['type']:02X} script=${scr:06X}")


if __name__ == "__main__":
    main()
