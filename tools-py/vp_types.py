#!/usr/bin/env python3
"""Render Viewpoint object graphics from the ROMs (P-ROM tables + MAME C-ROMs).

Graphic table: $040000.l -> one long per graphic id (signed byte); top byte 4 =
compound object.  Palettes: $07A008.l -> one long per graphic id (count.w +
16 Neo Geo colours per palette).  Frame kinds: 0/4 = cols x rows tiles (column-
major), anchor in 1/16 px; 8 = list of (dy, dx, gid:frame, attr) parts.
See docs/analysis.md, "Object graphics".

Usage: vp_types.py STAGE OUT.png   catalogue of the types used by a stage
"""
import os, struct, sys
import numpy as np
from PIL import Image, ImageDraw
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools-py"))
from make_vp import decode_tile_mame, ng_to_rgb
import vp_waves
ROMS = os.path.join(ROOT, "emu", "mame", "roms", "viewpoin")
c1 = open(os.path.join(ROMS, "051-c1.c1"), "rb").read()
c2 = open(os.path.join(ROMS, "051-c2.c2"), "rb").read()
p = vp_waves.load_prom()
L = lambda a: struct.unpack_from(">I", p, a)[0]
W = lambda a: struct.unpack_from(">H", p, a)[0]
s8 = lambda b: b - 256 if b & 0x80 else b
s16 = lambda v: v - 0x10000 if v & 0x8000 else v
GT = L(0x40000)

def entry(gid):
    return L(GT + s8(gid) * 4)

def frame_addr(gid, f):
    e = entry(gid) & 0xFFFFFF
    return e + 2 + 2 * f + W(e + 2 + 2 * f), W(e)

def palette(gid):
    e = L(L(0x7A008) + s8(gid) * 4)
    if e == 0xFFFFFFFF:
        return None
    e &= 0xFFFFFF
    return [ng_to_rgb(W(e + 2 + i * 2)) for i in range(16)]

def blits(gid, f, ox=0, oy=0, pal=None, depth=0, log=None):
    """Yield (x, y, tile, pal) in pixels; anchor = (0,0)."""
    a, n = frame_addr(gid, f)
    kind = W(a)
    if entry(gid) >> 24 == 4:
        cnt = W(L((entry(gid) & 0xFFFFFF) - 4) & 0xFFFFFF)
        if log is not None:
            log.append(f"{'  '*depth}gid {gid:02X} f{f} compound x{cnt} @${a:06X}")
        for k in range(cnt):
            q = a + k * 8
            gf = W(q + 4)
            yield from blits(gf >> 8, gf & 0xFF, ox + k * 40, oy, None, depth + 1, log)
        return
    if pal is None:
        pal = palette(gid) or [(i*16,i*16,i*16) for i in range(16)]
    if log is not None:
        log.append(f"{'  '*depth}gid {gid:02X} f{f} kind {kind:04X} @${a:06X}: " +
                   ' '.join('%04X' % W(a + i * 2) for i in range(10)))
    if kind in (0, 4):
        cols, rows = W(a + 2), W(a + 4)
        ax, ay = s16(W(a + 10)) >> 4, s16(W(a + 12)) >> 4
        for i in range(cols * rows):
            c, r = divmod(i, rows)
            yield ox + c * 16 - ax, oy + r * 16 - ay, W(a + 14 + i * 2), pal
    elif kind == 8 and depth < 4:
        cnt = W(a + 2)
        for k in range(cnt):
            q = a + 4 + k * 8
            dy, dx, gf = s16(W(q)) >> 4, s16(W(q + 2)) >> 4, W(q + 4)
            yield from blits(gf >> 8, gf & 0xFF, ox + dx, oy + dy, None, depth + 1, log)

def render(items):
    items = list(items)
    if not items:
        return None
    x0 = min(i[0] for i in items); y0 = min(i[1] for i in items)
    x1 = max(i[0] for i in items) + 16; y1 = max(i[1] for i in items) + 16
    img = np.zeros((y1 - y0, x1 - x0, 4), np.uint8)
    for x, y, t, pal in items:
        px = decode_tile_mame(c1, c2, t)
        m = px != 0
        sub = img[y - y0:y - y0 + 16, x - x0:x - x0 + 16]
        for ci in range(1, 16):
            sub[px == ci] = (*pal[ci], 255)
    return Image.fromarray(img)


def main():
    stage = int(sys.argv[1]); OUT = sys.argv[2]
    _, _, recs = vp_waves.stage_records(p, stage)
    types = {}
    for r in recs:
        key = ("S", r["script"]) if r["type"] == 0xFF else ("T", r["type"])
        types[key] = types.get(key, 0) + 1

    def script_gids(s):
        op = p[s]
        if op == 0:
            return [p[s + 1]], 20
        if op in (1, 2):
            n = p[s + 1]; out = []; a = s + 2
            for _ in range(n):
                g, ln = script_gids(a)
                if ln is None:
                    break
                out += g; a += ln
            return out, None if op == 1 else a - s
        return [], None

    cells = []
    for key in sorted(types, key=lambda k: (k[0], k[1])):
        s = key[1] if key[0] == "S" else vp_waves.type_script(p, key[1])
        gids, _ = script_gids(s)
        ims = []
        for g in gids:
            try:
                im = render(blits(g, 0))
                if im: ims.append(im)
            except Exception as e:
                print("  err", key, hex(g), e)
        label = (f"T{key[1]:02X}" if key[0] == "T" else f"S{key[1]:05X}") + f" x{types[key]}"
        print(label, "op", p[s], "gids", ' '.join('%02X' % g for g in gids))
        if ims:
            w = sum(i.size[0] for i in ims) + 4 * (len(ims) - 1); h = max(i.size[1] for i in ims)
            comb = Image.new("RGBA", (w, h)); x = 0
            for i in ims:
                comb.paste(i, (x, h - i.size[1]), i); x += i.size[0] + 4
            cells.append((label + " g" + ','.join('%02X' % g for g in gids), comb))

    S = 2; ncol = 5
    cw = min(max(c[1].size[0] for c in cells), 200) * S + 16
    ch = min(max(c[1].size[1] for c in cells), 140) * S + 28
    sheet = Image.new("RGB", (cw * ncol, ch * ((len(cells) + ncol - 1) // ncol)), (40, 40, 60))
    d = ImageDraw.Draw(sheet)
    for i, (lab, im) in enumerate(cells):
        x0, y0 = (i % ncol) * cw, (i // ncol) * ch
        im = im.crop((0, 0, min(im.size[0], 200), min(im.size[1], 140)))
        big = im.resize((im.size[0] * S, im.size[1] * S), Image.NEAREST)
        sheet.paste(big, (x0 + 8, y0 + 22), big)
        d.text((x0 + 4, y0 + 4), lab, fill=(255, 255, 0))
    sheet.save(OUT); print("->", OUT)


if __name__ == "__main__":
    main()
