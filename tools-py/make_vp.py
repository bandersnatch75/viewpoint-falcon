#!/usr/bin/env python3
"""Data converter for the Viewpoint prototype (src/vp.s).

Reads Neo Geo C-ROM tiles from MAME ROM files (051-c1.c1, 051-c2.c2),
loads palettes from a MAME capture (assets/extracted/palettes.bin) or
falls back to P-ROM heuristic, converts tiles to Falcon 8-bit interleaved
planes format and packs them into VP.DAT (compressed by lzb).
Shared constants go to build/data/vp.i.

Usage: make_vp.py   (called by the Makefile)
"""
import json
import os
import struct
import subprocess
import sys

import numpy as np

ROOT = os.path.join(os.path.dirname(__file__), "..")
DATA = os.path.join(ROOT, "build", "data")
HD = os.path.join(ROOT, "emu", "hd")
ROMS = os.path.join(ROOT, "emu", "mame", "roms", "viewpoin")
C1_ROM = os.path.join(ROMS, "051-c1.c1")
C2_ROM = os.path.join(ROMS, "051-c2.c2")
P1_ROM = os.path.join(ROMS, "051-p1.p1")
PALETTES_BIN = os.path.join(ROOT, "assets", "extracted", "palettes.bin")
SCB1_BIN = os.path.join(ROOT, "assets", "extracted", "scb1.bin")

TILE_W = 16
TILE_H = 16
TILES_PER_PAGE = 20 * 12  # 20 columns x 12 rows in 320x192
SCR_W = 320
SCR_H = 200
BG_COLOR = (0, 8, 32)


# -- MAME C-ROM tile decoding --------------------------------------------------

def tile_code_to_rom_offset(code, rom_len):
    """Convert a MAME tile code to the C1/C2 file byte offset.

    Viewpoint's C-ROMs are loaded with ROM_CONTINUE: the first 1 MB goes to
    region 0x000000 and the second 1 MB jumps to region 0x400000, leaving a
    2 MB gap at 0x200000.  The MAME address mask wraps tile codes into this
    6 MB region, so tiles 0-16383 map to the first ROM half and tiles
    32768-49151 map to the second half.  Tiles 16384-32767 fall in the gap
    (empty).
    """
    region_offset = (code * 128) % 0x600000
    if region_offset < 0x200000:
        return region_offset // 2
    elif region_offset < 0x400000:
        return None
    else:
        off = 0x100000 + (region_offset - 0x400000) // 2
        return off if off + 64 <= rom_len else None


def decode_tile_mame(c1_data, c2_data, code):
    """Decode one 16x16 tile using the exact MAME Neo Geo format.

    C1 bytes 0-31  = right half (cols 8-15), 32-63 = left half (cols 0-7).
    bp0 = C1[y*2], bp1 = C1[y*2+1], bp2 = C2[y*2], bp3 = C2[y*2+1].
    Pixel order: LSB = leftmost (BIT(byte, x) with x = 0..7).
    """
    off = tile_code_to_rom_offset(code, len(c1_data))
    tile = np.zeros((TILE_H, TILE_W), dtype=np.uint8)
    if off is None:
        return tile
    for y in range(16):
        bp0_r = c1_data[off + y * 2]
        bp1_r = c1_data[off + y * 2 + 1]
        bp2_r = c2_data[off + y * 2]
        bp3_r = c2_data[off + y * 2 + 1]
        bp0_l = c1_data[off + 32 + y * 2]
        bp1_l = c1_data[off + 32 + y * 2 + 1]
        bp2_l = c2_data[off + 32 + y * 2]
        bp3_l = c2_data[off + 32 + y * 2 + 1]
        for x in range(8):
            tile[y, x] = (
                ((bp0_l >> x) & 1) |
                (((bp1_l >> x) & 1) << 1) |
                (((bp2_l >> x) & 1) << 2) |
                (((bp3_l >> x) & 1) << 3)
            )
            tile[y, 8 + x] = (
                ((bp0_r >> x) & 1) |
                (((bp1_r >> x) & 1) << 1) |
                (((bp2_r >> x) & 1) << 2) |
                (((bp3_r >> x) & 1) << 3)
            )
    return tile


def decode_tiles_mame(c1_data, c2_data):
    """Decode all tiles from separate MAME C1/C2 ROM files (4-bit pixels)."""
    n = len(c1_data) // 64
    tiles = np.zeros((n, TILE_H, TILE_W), dtype=np.uint8)
    for t in range(n):
        tiles[t] = decode_tile_mame(c1_data, c2_data, t)
    return tiles


# -- Neo Geo color conversion (neogeodev wiki) --------------------------------

_DAC_WEIGHTS = (8, 14, 30, 65, 138)


def ng_to_rgb(word):
    """Convert Neo Geo 16-bit color word to (r8, g8, b8).

    Bit layout: D R0 G0 B0 R4R3R2R1 G4G3G2G1 B4B3B2B1
    Uses the resistor-weighted DAC values verified against MAME.
    """
    if word == 0:
        return (0, 0, 0)
    r5 = (((word >> 8) & 0xF) << 1) | ((word >> 14) & 1)
    g5 = (((word >> 4) & 0xF) << 1) | ((word >> 13) & 1)
    b5 = ((word & 0xF) << 1) | ((word >> 12) & 1)
    r = sum(_DAC_WEIGHTS[b] for b in range(5) if r5 & (1 << b))
    g = sum(_DAC_WEIGHTS[b] for b in range(5) if g5 & (1 << b))
    b = sum(_DAC_WEIGHTS[b] for b in range(5) if b5 & (1 << b))
    return (r, g, b)


# -- Palette extraction from P-ROM -------------------------------------------

def find_palette_tables(p_data):
    """Find contiguous blocks of valid 16-color palettes in the P-ROM.

    Expects big-endian 68000 format (MAME native, no byte-swap needed).
    Returns all runs of >= 4 consecutive palettes, scored by color variety.
    """
    runs = []
    run_start = -1
    run_count = 0
    run_colors = set()

    def flush_run():
        nonlocal run_start, run_count, run_colors
        if run_count >= 4:
            runs.append((run_start, run_count, len(run_colors)))
        run_start = -1
        run_count = 0
        run_colors = set()

    for off in range(0, len(p_data) - 32, 32):
        w0 = struct.unpack_from(">H", p_data, off)[0]
        if w0 not in (0x0000, 0x8000):
            flush_run()
            continue
        words = [struct.unpack_from(">H", p_data, off + i * 2)[0] for i in range(16)]
        if 0xFFFF in words:
            flush_run()
            continue
        unique = len(set(words))
        if unique < 4:
            flush_run()
            continue
        if run_start < 0:
            run_start = off
        run_count += 1
        for w in words[1:]:
            if w != 0x0000 and w != 0x8000:
                run_colors.add(w)

    flush_run()

    runs.sort(key=lambda x: -x[2])  # most unique colors first
    return runs


def extract_palettes(p_data):
    """Extract Neo Geo palettes from P-ROM (MAME format).

    Returns a list of [(r,g,b) x 16].  The first entry is always a greyscale
    ramp (shows the 3D shading structure of all tiles regardless of their
    real palette assignment, which is only known at runtime).  The rest are
    real game palettes found in the P-ROM.
    """
    grey = [(0, 0, 0)] + [(i * 255 // 15, i * 255 // 15, i * 255 // 15) for i in range(1, 16)]

    runs = find_palette_tables(p_data)
    game_pals = []

    for run_off, run_cnt, _ in runs[:8]:
        for pi in range(run_cnt):
            off = run_off + pi * 32
            words = [struct.unpack_from(">H", p_data, off + i * 2)[0] for i in range(16)]
            nonblack = sum(1 for w in words[1:] if w not in (0x0000, 0x8000))
            if nonblack < 6:
                continue
            colors = [ng_to_rgb(w) for w in words]
            game_pals.append(colors)
            if len(game_pals) >= 15:
                break
        if len(game_pals) >= 15:
            break

    return [grey] + game_pals


def load_mame_palettes(path):
    """Load palettes from a MAME palette capture (256 x 16 x 2 bytes, big-endian NG words).

    Returns list of [(r,g,b) x 16] for each non-empty palette, plus a greyscale ramp at index 0.
    """
    data = open(path, "rb").read()
    grey = [(0, 0, 0)] + [(i * 255 // 15,) * 3 for i in range(1, 16)]
    pals = [grey]
    for p in range(256):
        words = [struct.unpack_from(">H", data, (p * 16 + j) * 2)[0] for j in range(16)]
        if not any(w != 0 for w in words):
            continue
        pals.append([ng_to_rgb(w) for w in words])
    return pals


# -- Falcon formats -----------------------------------------------------------

def videl_palette(rgb256):
    """[(r, g, b)] x 256 -> 1024 bytes: RRRRRRxx GGGGGGxx 00000000 BBBBBBxx."""
    out = bytearray()
    for r, g, b in rgb256:
        out += bytes((r & 0xFC, g & 0xFC, 0, b & 0xFC))
    return bytes(out)


def planes8(idx):
    """Indices array (h, 16) -> 8 interleaved planes, big-endian."""
    h = idx.shape[0]
    g = idx.reshape(h, 1, 16).astype(np.uint16)
    weights = (1 << np.arange(15, -1, -1)).astype(np.uint16)
    words = np.stack([(((g >> p) & 1) * weights).sum(-1) for p in range(8)], -1)
    return words.astype(">u2").tobytes()


# -- SCB1 parsing (sprite -> tile -> palette mapping) -------------------------

def parse_scb1(path):
    """Parse Neo Geo SCB1 VRAM dump into sprite entries.

    SCB1 layout: 128 bytes per sprite (32 tile entries x 4 bytes each).
    Returns dict {sprite_id: [(tile_num, pal_idx, hflip, vflip) x 32]}.
    """
    data = open(path, "rb").read()
    sprites = {}
    for s in range(381):
        entries = []
        for t in range(32):
            off = s * 128 + t * 4
            if off + 4 > len(data):
                break
            tn = struct.unpack_from(">H", data, off)[0]
            at = struct.unpack_from(">H", data, off + 2)[0]
            entries.append((tn, (at >> 8) & 0xFF, at & 1, (at >> 1) & 1))
        if any(tn != 0 for tn, _, _, _ in entries):
            sprites[s] = entries
    return sprites


def screen_to_planes8(screen):
    """(200, 320) uint8 indices -> 64000 bytes in Falcon BPS8 interleaved."""
    groups = screen.reshape(SCR_H, SCR_W // 16, 16).astype(np.uint16)
    weights = (1 << np.arange(15, -1, -1)).astype(np.uint16)
    plane_words = np.zeros((SCR_H, SCR_W // 16, 8), dtype=np.uint16)
    for p in range(8):
        plane_words[:, :, p] = (((groups >> p) & 1) * weights).sum(axis=-1)
    return plane_words.astype(">u2").tobytes()


# -- Sprite composite mode ---------------------------------------------------

def main_sprites():
    """Generate pre-rendered composite sprite pages for the Falcon viewer."""
    os.makedirs(DATA, exist_ok=True)
    os.makedirs(HD, exist_ok=True)

    print("=== Sprite composite mode ===")

    c1_data = open(C1_ROM, "rb").read()
    c2_data = open(C2_ROM, "rb").read()
    print("Decoding tiles from MAME C-ROMs...")
    tiles = decode_tiles_mame(c1_data, c2_data)
    num_tiles = len(tiles)
    print(f"  {num_tiles} tiles")

    pal_data = open(PALETTES_BIN, "rb").read()
    ng_pal_rgb = {}
    ng_pal_key = {}
    for p in range(256):
        words = tuple(struct.unpack_from(">H", pal_data, (p * 16 + j) * 2)[0]
                      for j in range(16))
        ng_pal_key[p] = words
        if any(w != 0 for w in words):
            ng_pal_rgb[p] = [ng_to_rgb(w) for w in words]

    sprites = parse_scb1(SCB1_BIN)
    print(f"SCB1: {len(sprites)} non-empty sprites")

    # all sprites: game (0-163) + floor (164-223), skip palette 255
    all_ids = sorted(si for si in range(224) if si in sprites)

    used_pal_indices = set()
    for si in all_ids:
        for tn, pal, _, _ in sprites[si]:
            if tn != 0 and pal != 255:
                used_pal_indices.add(pal)
    print(f"  {len(used_pal_indices)} NG palettes referenced")

    # deduplicate palettes by their actual color data
    key_to_slot = {}
    slot_rgb = []
    pal_slot = {}
    for p in sorted(used_pal_indices):
        key = ng_pal_key[p]
        if key not in key_to_slot:
            slot = len(key_to_slot)
            key_to_slot[key] = slot
            slot_rgb.append(ng_pal_rgb.get(p))
        pal_slot[p] = key_to_slot[key]

    n_slots = len(key_to_slot)
    print(f"  {n_slots} unique palette slots (after dedup)")
    assert n_slots <= 16, f"Too many unique palettes ({n_slots}), max 16"

    # build unified 256-color Videl palette
    rgb256 = [BG_COLOR] * 256
    for slot, rgb_list in enumerate(slot_rgb):
        if rgb_list is None:
            continue
        for ci, (r, g, b) in enumerate(rgb_list):
            if ci == 0:
                rgb256[slot * 16 + ci] = BG_COLOR
            else:
                rgb256[slot * 16 + ci] = (r, g, b)
    videl_pal = videl_palette(rgb256)

    # group consecutive non-empty sprites; separate game / floor sections
    def group_consecutive(id_list):
        if not id_list:
            return []
        groups = []
        cur = [id_list[0]]
        for si in id_list[1:]:
            if si == cur[-1] + 1:
                cur.append(si)
            else:
                groups.append(cur)
                cur = [si]
        groups.append(cur)
        return groups

    game_ids = [si for si in all_ids if si < 164]
    floor_ids = [si for si in all_ids if si >= 164]
    groups = group_consecutive(game_ids) + group_consecutive(floor_ids)

    # pre-render each group as an indexed image (Falcon palette indices)
    composites = []
    for grp in groups:
        max_row = 0
        for si in grp:
            for i, (tn, _, _, _) in enumerate(sprites[si]):
                if tn != 0:
                    max_row = max(max_row, i)
        h = (max_row + 1) * 16
        w = len(grp) * 16
        img = np.zeros((h, w), dtype=np.uint8)

        for col, si in enumerate(grp):
            for row, (tn, pal_idx, hflip, vflip) in enumerate(sprites[si]):
                if tn == 0 or row * 16 >= h:
                    continue
                tile = decode_tile_mame(c1_data, c2_data, tn).copy()
                if hflip:
                    tile = tile[:, ::-1]
                if vflip:
                    tile = tile[::-1, :]
                slot = pal_slot.get(pal_idx, 0)
                remapped = np.where(tile > 0,
                                    (slot * 16 + tile).astype(np.uint8), 0)
                y0, x0 = row * 16, col * 16
                mask = remapped > 0
                img[y0:y0 + 16, x0:x0 + 16][mask] = remapped[mask]

        row_mask = img.any(axis=1)
        if not row_mask.any():
            continue
        first = int(np.argmax(row_mask))
        last = len(row_mask) - 1 - int(np.argmax(row_mask[::-1]))
        img = img[first:last + 1]
        label = "floor" if grp[0] >= 164 else "game"
        composites.append((grp, img))
        print(f"  {label} sprites {grp[0]}-{grp[-1]}: "
              f"{img.shape[1]}x{img.shape[0]}px")

    # split composites into 320x200 pages (horizontal + vertical)
    pages = []
    for grp, img in composites:
        ch, cw = img.shape
        for x_off in range(0, cw, SCR_W):
            strip_w = min(SCR_W, cw - x_off)
            x_pad = max(0, (SCR_W - strip_w) // 2)
            for y_off in range(0, ch, SCR_H):
                page = np.zeros((SCR_H, SCR_W), dtype=np.uint8)
                slice_h = min(SCR_H, ch - y_off)
                page[:slice_h, x_pad:x_pad + strip_w] = \
                    img[y_off:y_off + slice_h, x_off:x_off + strip_w]
                pages.append(page)

    print(f"  {len(pages)} pages of {SCR_W}x{SCR_H}")

    # convert pages to 8-plane format
    print("Converting pages to 8-plane format...")
    screen_data = bytearray()
    for page in pages:
        screen_data += screen_to_planes8(page)
    print(f"  {len(screen_data)} bytes ({len(pages)} x 64000)")

    pal_size = len(videl_pal)
    raw_path = os.path.join(DATA, "vp.bin")
    with open(raw_path, "wb") as f:
        f.write(videl_pal)
        f.write(screen_data)
    raw_size = os.path.getsize(raw_path)
    print(f"  Raw: {raw_size} bytes (1 palette + {len(pages)} screens)")

    dat_path = os.path.join(HD, "VP.DAT")
    subprocess.run(
        [os.path.join(ROOT, "build", "lzb"), raw_path, dat_path], check=True
    )
    d = open(dat_path, "rb").read()
    magic, u, gap = struct.unpack(">4sLL", d[:12])
    assert magic == b"LZB1" and u == pal_size + len(screen_data)
    buf_size = max(u, gap + len(d) - 12)
    buf_size = (buf_size + 15) & ~15

    npages = len(pages)
    with open(os.path.join(DATA, "vp.i"), "w") as f:
        f.write("; generated by tools-py/make_vp.py --sprites: do not edit\n")
        f.write(f"VP_SIZE\t\tequ\t{buf_size}\t\t; buffer (in-place decompression)\n")
        f.write(f"VP_PAL\t\tequ\t0\t\t; Videl palette (1024 bytes)\n")
        f.write(f"VP_NPALS\tequ\t1\t\t; single combined palette\n")
        f.write(f"VP_SCREENS\tequ\t{pal_size}\t\t; pre-rendered screens (64000 bytes each)\n")
        f.write(f"VP_PAGES\tequ\t{npages}\n")
        f.write(f"SPRITE_MODE\tequ\t1\t\t; full-screen composite mode\n")

    print(f"  VP.DAT: {os.path.getsize(dat_path)} bytes (compressed)")
    print(f"  {npages} pages")
    print("Done.")


# -- Tile grid mode (original) -----------------------------------------------

def main():
    os.makedirs(DATA, exist_ok=True)
    os.makedirs(HD, exist_ok=True)

    print(f"Reading MAME C-ROMs from {ROMS}...")
    c1_data = open(C1_ROM, "rb").read()
    c2_data = open(C2_ROM, "rb").read()
    print(f"  C1: {len(c1_data)} bytes, C2: {len(c2_data)} bytes")

    print("Decoding tiles...")
    tiles = decode_tiles_mame(c1_data, c2_data)
    mask = tiles.reshape(tiles.shape[0], -1).any(axis=1)
    nz_idx = np.nonzero(mask)[0]
    print(f"  {len(tiles)} total, {len(nz_idx)} non-empty")

    MAX_TILES = 4096
    # optional: --floor to show floor tiles (20992+) instead of first 4096
    if "--floor" in sys.argv:
        floor_mask = nz_idx >= 20992
        nz_idx = nz_idx[floor_mask][:MAX_TILES]
        print(f"  Floor tiles: {len(nz_idx)} (starting at tile {nz_idx[0]})")
    elif len(nz_idx) > MAX_TILES:
        nz_idx = nz_idx[:MAX_TILES]
        print(f"  Limited to {MAX_TILES} tiles (prototype)")
    nz_tiles = tiles[nz_idx]
    n = len(nz_idx)

    # load palettes: prefer MAME capture, fall back to P-ROM heuristic
    if os.path.exists(PALETTES_BIN):
        print(f"Loading palettes from {PALETTES_BIN}...")
        ng_palettes = load_mame_palettes(PALETTES_BIN)
        print(f"  {len(ng_palettes)} palettes (MAME capture + greyscale)")
    else:
        print("Extracting palettes from P-ROM (heuristic)...")
        p_data = open(P1_ROM, "rb").read()
        ng_palettes = extract_palettes(p_data)
        print(f"  Using {len(ng_palettes)} palettes")
    for pi, pal in enumerate(ng_palettes[:4]):
        preview = " ".join(f"#{r:02x}{g:02x}{b:02x}" for r, g, b in pal[1:6])
        print(f"    Pal {pi}: {preview} ...")

    # build one full Videl 256-color palette per NG palette found: each maps
    # tile indices 1-15 to the chosen NG palette, with index 0 as background
    npals = len(ng_palettes)
    all_pals = bytearray()
    for pi, pal in enumerate(ng_palettes):
        rgb256 = [(0, 8, 32)] * 256
        for ci, (r, g, b) in enumerate(pal):
            if ci == 0:
                continue
            rgb256[ci] = (r, g, b)
        all_pals += videl_palette(rgb256)

    videl_pal = bytes(all_pals)

    # convert tiles to 8 interleaved planes (256 bytes each)
    print("Converting tiles to 8-plane format...")
    tile_data = bytearray()
    for t in range(n):
        tile_data += planes8(nz_tiles[t])
    print(f"  {n} tiles, {len(tile_data)} bytes")

    pal_size = len(videl_pal)
    # data layout: palettes (npals * 1024 bytes) + tiles (256 bytes each)
    raw_path = os.path.join(DATA, "vp.bin")
    with open(raw_path, "wb") as f:
        f.write(videl_pal)
        f.write(tile_data)
    raw_size = os.path.getsize(raw_path)
    print(f"  Raw: {raw_size} bytes ({npals} palettes + {n} tiles)")

    dat_path = os.path.join(HD, "VP.DAT")
    subprocess.run(
        [os.path.join(ROOT, "build", "lzb"), raw_path, dat_path], check=True
    )
    d = open(dat_path, "rb").read()
    magic, u, gap = struct.unpack(">4sLL", d[:12])
    assert magic == b"LZB1" and u == pal_size + len(tile_data)
    buf_size = max(u, gap + len(d) - 12)
    buf_size = (buf_size + 15) & ~15

    pages = (n + TILES_PER_PAGE - 1) // TILES_PER_PAGE

    with open(os.path.join(DATA, "vp.i"), "w") as f:
        f.write("; generated by tools-py/make_vp.py: do not edit\n")
        f.write(f"VP_SIZE\t\tequ\t{buf_size}\t\t; buffer (in-place decompression)\n")
        f.write(f"VP_PAL\t\tequ\t0\t\t; palettes ({npals} x 1024 bytes)\n")
        f.write(f"VP_NPALS\tequ\t{npals}\t\t; number of palettes\n")
        f.write(f"VP_TILES\tequ\t{pal_size}\t\t; tiles in 8 interleaved planes (256 bytes each)\n")
        f.write(f"VP_NTILES\tequ\t{n}\t\t; non-empty tiles\n")
        f.write(f"VP_PAGES\tequ\t{pages}\t\t; pages of {TILES_PER_PAGE} tiles\n")
        f.write(f"VP_PER_PAGE\tequ\t{TILES_PER_PAGE}\n")
        f.write(f"VP_COLS\t\tequ\t20\t\t; tiles per row\n")
        f.write(f"VP_ROWS\t\tequ\t12\t\t; rows per page\n")

    print(f"  VP.DAT: {os.path.getsize(dat_path)} bytes (compressed)")
    print(f"  {n} tiles, {pages} pages")
    print("Done.")


SCB3_BIN = os.path.join(ROOT, "assets", "extracted", "scb3.bin")
SCB4_BIN = os.path.join(ROOT, "assets", "extracted", "scb4.bin")
SPRLIST_BIN = os.path.join(ROOT, "assets", "extracted", "sprlist_even.bin")

Y_CROP = 12  # crop 12 lines top+bottom: Neo Geo 224 -> Falcon 200


def rom_graphic(p_rom, gid, frame):
    """Frame of a kind-4 graphic and its palette, from the P-ROM tables.

    Returns (cols, rows, tiles column-major, anchor (x, y) in pixels,
    16 Neo Geo colour words).
    """
    L = lambda a: struct.unpack_from(">I", p_rom, a)[0]
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    sw = lambda a: struct.unpack_from(">h", p_rom, a)[0]
    e = L(L(0x40000) + gid * 4) & 0xFFFFFF
    a = e + 2 + 2 * frame + W(e + 2 + 2 * frame)
    assert W(a) in (0, 4), f"gid {gid:#x} frame {frame}: kind {W(a)} not supported"
    cols, rows = W(a + 2), W(a + 4)
    tiles = [W(a + 14 + i * 2) for i in range(cols * rows)]
    anchor = (sw(a + 10) >> 4, sw(a + 12) >> 4)
    pe = L(L(0x7A008) + gid * 4) & 0xFFFFFF
    pal = [W(pe + 2 + i * 2) for i in range(16)]
    return cols, rows, tiles, anchor, pal


def s16w(p_rom, a):
    return struct.unpack_from(">h", p_rom, a)[0]


def rom_frame_count(p_rom, gid):
    L = lambda a: struct.unpack_from(">I", p_rom, a)[0]
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    return W(L(L(0x40000) + s8b(gid) * 4) & 0xFFFFFF)


# Stage spawn table -> Falcon wave list (see docs/analysis.md, "Stage spawn tables")
# Object types handled: simple types (op 0), composite types (op 1/2: parts that
# follow the first one, a6+$1CF2 pool) and the members of the $FF ring
# formations.  Each op-0 script is a "part" (one kind_table entry).
KIND_TYPES = [0x03, 0x0A, 0x11, 0x13, 0x24, 0x0B, 0x04, 0x08, 0x2C, 0x2D, 0x2E,
              0x36, 0x37, 0x4E, 0x4F, 0x52,
              0x0C, 0x0F, 0x06,             # composites: tank, twin cannons, boss
              0x16, 0x05, 0x2B]             # $FF ring members
KIND_AIR, KIND_GROUND, KIND_SCENERY = 0, 1, 2   # draw order / collision class
REC_A, REC_3 = 1, 1                 # a6+$A (difficulty) and a6+$3 during stage 1 (MAME)
# removal ranges by object state handler ($CD84): v range, world u checked
STATE_RANGE = {1: (-0x400, 0x1800, True), 2: (-0xF00, 0x2300, False),
               3: (-0x400, 0x1800, True), 9: (-0x300, 0x1700, False)}
SCROLL_START = 160                  # a6+$A12 at stage start (stage index > 0)
SCROLL_SPEED = 0.5                  # units per original frame (a6+$CF0 = $8000)
NG_HZ = 59.185
PLAYER_VU = (1296, 1264)            # player (v, u) for the first frame shown: ship centre
ESHOT_GID = 0x37                    # graphic of the enemy shots of types 0-2, 6-9 ($03EF78)
PLAYER_GID = 0x01
ROM_BASE, ROM_END = 0x20000, 0x40000    # object scripts, path bytecode, animations
TRIG_BASE, TRIG_END = 0x11026, 0x13494  # atan2 base angles + table, sin/cos table
VMT_PLAYERS = [(1296, 1264), (700, 1800), (1800, 700)]  # VM self-test player (v, u)
VMT_FRAMES = 600                    # original frames per self-test case
NG_SCREEN_Y0 = 181                  # object anchor y = 181 - (v-u)/32 (measured in MAME)
HUD_RESERVED = 2                    # palette entries kept for the HUD band
HUD_FG_RGB = (232, 232, 232)
HUD_BG_RGB = (16, 16, 24)
WF_MIRROR = 1                       # wave flag: record u bit 2 (mirrored on the player side)


def s8b(b):
    return b - 256 if b & 0x80 else b


def type_parts(p_rom, typ):
    """Op-0 scripts (20 bytes each) of an object type: [script] for op 0,
    the n part scripts for op 1 / op 2 ($E456 / $E49E)."""
    import vp_waves
    s = vp_waves.type_script(p_rom, typ)
    if p_rom[s] == 0:
        return [s]
    assert p_rom[s] in (1, 2), f"type {typ:#x}: opcode {p_rom[s]}"
    return [s + 2 + 20 * i for i in range(p_rom[s + 1])]


def part_info(p_rom, s):
    """Fields of an op-0 script ($E3A2) and the derived kind attributes."""
    L = lambda a: struct.unpack_from(">I", p_rom, a)[0]
    gid = p_rom[s + 1]
    flags = p_rom[s + 7] & 0x1F
    hp = struct.unpack_from(">h", p_rom, L(0x20010) + 2 * s8b(gid))[0]   # $606E: +$3E
    if hp < -16:                        # $E404: big enemies: 2 x value (16 bits)
        hp = (2 * hp) & 0xFFFF
        hp = 0xFFE0 if hp >= 0xFFF0 else hp
        hp = hp if hp < 0x8000 else 0
    atab = L(s + 8) & 0xFFFFFF
    path = L(s + 12) & 0xFFFFFF
    extra = L(s + 16)
    return dict(script=s, gid=gid, field=p_rom[s + 2], state=p_rom[s + 3], beh=p_rom[s + 5],
                pidx=p_rom[s + 6], flags=flags,
                cls=KIND_SCENERY if flags & 2 else KIND_GROUND if flags & 1 else KIND_AIR,
                hp=max(0, min(hp, 0x7FFF)),     # 0: not destroyed by shots (-16..-1)
                atab=0 if atab == 0xFFFFFF else atab,
                path=0 if path == 0xFFFFFF and not p_rom[s + 6] else path,
                off=(struct.unpack_from(">h", p_rom, s + 16)[0],
                     struct.unpack_from(">h", p_rom, s + 18)[0]) if extra != 0xFFFFFFFF else (0, 0))


def kind_parts(p_rom):
    """(parts, first part per type): parts chained by 'next' (-1 = last)."""
    parts, first = [], {}
    for typ in KIND_TYPES:
        first[typ] = len(parts)
        scripts = type_parts(p_rom, typ)
        for i, sc in enumerate(scripts):
            d = part_info(p_rom, sc)
            d["type"] = typ
            d["next"] = len(parts) + 1 if i + 1 < len(scripts) else -1
            if i == 0:
                d["off"] = (0, 0)
            parts.append(d)
    return parts, first


def record_pos(r):
    """Camera-relative (u0, v0) of a record ($E10C, lateral camera 0)."""
    mode, u = r["u"] & 3, r["u"] & ~7
    if mode == 0:
        return 2 * u, 16 * r["v"]
    if mode == 1:                       # world v (cogs): v = 16 v - 16 pos
        return 2 * u, 16 * r["v"] - 16 * r["pos"]
    if mode == 2:                       # map objects (measured in MAME)
        return -2 * u + 8 * r["v"], 2 * u + 8 * r["v"] + 8 - 16 * r["pos"]
    return None                         # u & 3 = 3: relative to the player (not handled)


def record_spawns(r):
    """Record condition of $E000 at a6+$A = REC_A, a6+$3 = REC_3."""
    f = r["flags"]
    d1, d2 = f & 3, (f >> 4) & 15
    if f & 0x8000:
        return d1 == REC_A and (d2 == 0 or d2 == REC_3)
    return d1 <= REC_A and (d2 == 0 or d2 <= REC_3)


def stage_waves(p_rom, stage, first):
    """(tick, u0, v0, kind, param, wflags, angle, type, pos16) per spawn, sorted by tick.

    Timing comes from the record pos (scroll counter at constant speed).
    $FF records with a ring script (kind 0, $E19E) give one spawn per member:
    heading = angle +- $4000, position = centre + (cos, sin)(angle) x radius
    / 256; the other formation kinds (4: pushed gates, 8: item capsules) are
    not handled yet.
    """
    import vp_waves
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    sw = lambda a: struct.unpack_from(">h", p_rom, a)[0]
    trig = lambda ang: (sw(0x11494 + 0), 0)
    _, _, recs = vp_waves.stage_records(p_rom, stage)
    import vp_paths
    obj = vp_paths.Obj(p_rom, 0, (0, 0))
    out = []
    for r in recs:
        if not record_spawns(r):
            continue
        pos = record_pos(r)
        if pos is None:
            continue
        u0, v0 = pos
        frames = (r["pos"] - SCROLL_START) / SCROLL_SPEED
        tick = max(0, round(frames / NG_HZ * 50))
        wf = WF_MIRROR if r["u"] & 4 else 0
        if r["type"] == 0xFF:
            a = r["script"]
            if W(a) != 0:
                continue
            count, radius, ang, step = W(a + 2), sw(a + 4), W(a + 6), sw(a + 8)
            a += 10
            for _ in range(count):
                param, typ = p_rom[a], p_rom[a + 1]
                a += 2
                ang8 = ((ang + 0x80) & 0xFFFF) >> 8
                sn, cs = obj.sincos(ang8)
                dv, du = (cs * radius) >> 8, (sn * radius) >> 8
                head = (ang + (0x4000 if step < 0 else 0xC000)) & 0xFFFF
                if typ in first:
                    out.append((tick, u0 + du, v0 + dv, first[typ], param, wf, head, typ,
                                16 * r["pos"]))
                ang = (ang + step) & 0xFFFF
            continue
        if r["type"] not in first:
            continue
        out.append((tick, u0, v0, first[r["type"]], r["param"], wf, 0, r["type"], 16 * r["pos"]))
    out.sort(key=lambda w: w[0])
    return out


def frame_tiles(p_rom, gid, frame, pal_of, depth=0):
    """[(x, y, tile, palette words)] of a graphic frame, relative to its anchor.

    Handles tile frames (kinds 0/4), kind 8 (parts of other frames) and
    compound graphics (top byte 4: parts dy, dx, gid:frame (1-based), attr).
    """
    L = lambda a: struct.unpack_from(">I", p_rom, a)[0]
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    sw = lambda a: struct.unpack_from(">h", p_rom, a)[0]
    s8 = lambda b: b - 256 if b & 0x80 else b
    raw = L(L(0x40000) + s8(gid) * 4)
    e = raw & 0xFFFFFF
    a = e + 2 + 2 * frame + W(e + 2 + 2 * frame)
    out = []
    if raw >> 24 == 4:
        count = W(L(e - 4) & 0xFFFFFF)
        for k in range(count):
            dy, dx, gf = sw(a + k * 8), sw(a + k * 8 + 2), W(a + k * 8 + 4)
            if gf & 0xFF == 0 or abs(dy) > 0x800:
                continue                # hidden part
            for x, y, t, pal in frame_tiles(p_rom, gf >> 8, (gf & 0xFF) - 1, pal_of, depth + 1):
                out.append((x + (dx >> 4), y - (dy >> 4), t, pal))
        return out
    kind = W(a)
    if kind in (0, 4):
        cols, rows = W(a + 2), W(a + 4)
        ax, ay = sw(a + 10) >> 4, sw(a + 12) >> 4
        pal = pal_of(gid)
        for i in range(cols * rows):
            t = W(a + 14 + i * 2)
            if t:
                c, r = divmod(i, rows)
                out.append((c * 16 - ax, r * 16 - ay, t, pal))
        return out
    if kind == 8 and depth < 4:
        for k in range(W(a + 2)):
            q = a + 4 + k * 8
            dy, dx, gf = sw(q) >> 4, sw(q + 2) >> 4, W(q + 4)
            for x, y, t, pal in frame_tiles(p_rom, gf >> 8, gf & 0xFF, pal_of, depth + 1):
                out.append((x + dx, y + dy, t, pal))
        return out
    raise ValueError(f"gid {gid:#x} frame {frame}: kind {kind}")


def rom_palette(p_rom, gid):
    L = lambda a: struct.unpack_from(">I", p_rom, a)[0]
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    s8 = lambda b: b - 256 if b & 0x80 else b
    e = L(L(0x7A008) + s8(gid) * 4)
    if e == 0xFFFFFFFF:
        return None
    return tuple(W((e & 0xFFFFFF) + 2 + i * 2) for i in range(16))


# Stage floors (see docs/analysis.md, "Stage floor maps")
STAGE_AREA = {1: 1}                 # stage -> area index a6+$10
FLOOR_ROWS = 32                     # cells of 16 px: the 512-line sprite space
NG_FLOOR_Y0 = 92                    # image row at the top of the Neo Geo screen: 92 - a6+$A1E


def area_palettes(p_rom, area):
    """Palette RAM loaded for an area ($202A): {palette index: 16 colour words}."""
    L = lambda a: struct.unpack_from(">I", p_rom, a)[0]
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    a = L(0x7A000) + 2 * (area + 1)
    a += W(a)
    pals = {}
    while True:
        n = W(a)
        a += 2
        if n == 0:
            return pals
        assert not n & 0x8000, f"area {area}: palette command {n:#x} not handled"
        src, dst = L(a), L(a + 4)
        a += 8
        for i in range(n):
            col = (dst - 0x400000) // 2 + i
            pals.setdefault(col // 16, [0] * 16)[col % 16] = W(src + 2 * i)


def area_floor(p_rom, area):
    """Floor of an area: (columns, loop start, loop width).

    columns[c][r] = [(tile code, attr) or None per layer] for 16x16 cells,
    from the layer segment lists ($64FC): count (0 = for ever), height,
    width (in 16 px), block = dictionary of 2-tile strips + column-major
    strip offsets.  Same-speed layers (mode 4) are merged; the segment of
    layer 0 repeated for ever is the loop.
    """
    L = lambda a: struct.unpack_from(">I", p_rom, a)[0]
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    desc = L(L(0x80000) + 4 * area)
    cfg = p_rom[desc + 1] & 3
    q = desc + 14
    layers = []
    for _ in range(1 if cfg == 0 else 2):
        mode, seg = W(q), L(q + 2)
        q += 6
        assert mode == 4, f"area {area}: layer mode {mode} not handled"
        layers.append(seg)
    cols = []
    loop = None
    for li, seg in enumerate(layers):
        x = 0
        a = seg
        while True:
            count, h, w, blk = W(a), W(a + 2), W(a + 4), L(a + 6)
            assert count != 0xFFFF and h * 16 == FLOOR_ROWS * 16
            for _ in range(1 if count == 0 else count):
                for c in range(w):
                    while len(cols) <= x + c:
                        cols.append([[None] * len(layers) for _ in range(FLOOR_ROWS)])
                    if blk:
                        n = W(blk)
                        a4 = blk + 2
                        idx = a4 + n * 4
                        for strip in range(FLOOR_ROWS // 2):
                            e = a4 + W(idx + (c * (FLOOR_ROWS // 2) + strip) * 2)
                            for k in range(2):
                                code, attr = W(e + k * 4), W(e + k * 4 + 2)
                                code |= ((attr >> 4) & 0xF) << 16
                                if code:
                                    cols[x + c][strip * 2 + k][li] = (code, attr)
                x += w
            if count == 0:
                if li == 0:
                    loop = (x - w, w)
                break
            a += 10
    return cols[:loop[0] + loop[1]], loop[0], loop[1]


def main_render():
    """Generate data for the runtime sprite renderer prototype.

    Reads MAME VRAM dumps (SCB1-4, sprite list, palette) and C-ROMs.
    Outputs:
      - Videl palette (1024 bytes)
      - Tile bank: pre-converted tiles in Falcon interleaved planes + mask
      - Render command list: (x, y, tile_bank_index) triples, back to front
    """
    os.makedirs(DATA, exist_ok=True)
    os.makedirs(HD, exist_ok=True)

    n_planes = 8
    for arg in sys.argv:
        if arg.startswith("--planes="):
            n_planes = int(arg.split("=")[1])
    assert 1 <= n_planes <= 8

    print(f"=== Render mode ({n_planes} planes) ===")

    c1_data = open(C1_ROM, "rb").read()
    c2_data = open(C2_ROM, "rb").read()
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import vp_waves
    p_rom = vp_waves.load_prom()
    floor_cols, floor_loop, floor_loopw = area_floor(p_rom, STAGE_AREA[1])
    floor_pals = area_palettes(p_rom, STAGE_AREA[1])
    used_pals = sorted({t[1] >> 8 for col in floor_cols for cell in col for t in cell if t})
    print(f"Floor: area {STAGE_AREA[1]}, {len(floor_cols)} columns (loop from {floor_loop}, "
          f"{floor_loopw} wide), palettes {used_pals}")
    # Object graphics from the P-ROM tables: frames relative to their anchor,
    # each set with its own palette (see docs/analysis.md, "Object graphics")
    SPRITE_SETS = [                 # name, graphic id, frames (0-based)
        ("SHIP", 0x01, range(15)),      # tilt: 0-2 / 12-14 full, 6-8 level (engine cycle)
        ("SHOT", 0x05, range(8)),       # 0-1 in flight, 2-7 impact
        ("EXPL", 0x4E, range(12)),      # small explosion
        ("ESHOT", ESHOT_GID, range(rom_frame_count(p_rom, ESHOT_GID))),  # enemy shot
    ]
    pal_cache = {}
    def pal_of(gid):
        if gid not in pal_cache:
            pal_cache[gid] = rom_palette(p_rom, gid)
        return pal_cache[gid]
    # sets: name -> (label, [frame tiles [(x, y, tile, palette)]], anchor of frame 0)
    sets = {}
    for name, gid, frames in SPRITE_SETS:
        sets[name] = (f"graphic {gid:#04x}", [frame_tiles(p_rom, gid, f, pal_of) for f in frames],
                      rom_graphic(p_rom, gid, frames[0])[3])

    # Enemy kinds: every frame of the graphic (set index = frame - 1); the
    # objects run the original scripts at runtime (src/pathvm.i)
    import vp_paths
    parts, first_part = kind_parts(p_rom)
    waves = stage_waves(p_rom, 1, first_part)
    print(f"Stage 1 waves: {len(waves)} spawns, last at tick {waves[-1][0]}; {len(parts)} parts")
    # spawn of every part (children: parent position + offset), for the self-test
    import vp_camera
    limits = vp_camera.area_limits(p_rom, STAGE_AREA[1])
    part_spawns = []                # (kind, param, u, v, angle, pos16)
    for tick, u0, v0, k, param, wf, ang, typ, pos16 in waves:
        while k >= 0:
            pt = parts[k]
            part_spawns.append((k, param, u0 + pt["off"][1], v0 + pt["off"][0], ang, pos16))
            k = pt["next"]
    for k, pt in enumerate(parts):
        sp = next((x for x in part_spawns if x[0] == k), None)
        fr = 0
        if sp:
            out, _ = vp_paths.simulate(p_rom, pt["type"], sp[1], 300, PLAYER_VU, True,
                                       (sp[2], sp[3]), True, sp[4], pt["script"], limits, sp[5])
            nfr = rom_frame_count(p_rom, pt["gid"])
            fr = next((f for *_, f in out if 0 <= f < nfr), 0)
        pt["first"] = fr
        gid = pt["gid"]
        sets[f"K{k}"] = (f"type {pt['type']:#04x} graphic {gid:#04x}",
                         [frame_tiles(p_rom, gid, f, pal_of)
                          for f in range(rom_frame_count(p_rom, gid))], (0, 0))

    # Assign palette slots (0-based, deduplicated by color data)
    key_to_slot = {}
    slot_rgb = []
    pal_slot = {}
    for p in used_pals:
        key = tuple(floor_pals[p])
        if key not in key_to_slot:
            key_to_slot[key] = len(key_to_slot)
            slot_rgb.append([ng_to_rgb(w) for w in key])
        pal_slot[p] = key_to_slot[key]
    for name, (_, frames, _) in sets.items():
        for tiles in frames:
            for _, _, _, key in tiles:
                if key is not None and key not in key_to_slot:
                    key_to_slot[key] = len(key_to_slot)
                    slot_rgb.append([ng_to_rgb(w) for w in key])
    n_slots = len(key_to_slot)
    print(f"Palette slots: {n_slots} (from {len(used_pals)} floor palettes + sprite sets)")

    # Build Falcon palette and color remapping
    # non-zero indices available to the game; the top two belong to the HUD band
    max_colors = (1 << n_planes) - 1 - HUD_RESERVED
    if n_slots * 15 <= max_colors:
        # Enough room for slot*16 layout (8-plane path)
        rgb256 = [BG_COLOR] * 256
        color_remap = {}  # (slot, ng_ci) -> falcon_idx
        for slot, rgb_list in enumerate(slot_rgb):
            for ci, (r, g, b) in enumerate(rgb_list):
                idx = slot * 16 + ci
                if idx < 256:
                    rgb256[idx] = (r, g, b) if ci > 0 else BG_COLOR
                color_remap[(slot, ci)] = idx if ci > 0 else 0
    else:
        # Deduplicated global palette (fewer planes)
        all_rgb = {}  # rgb -> global_idx
        color_remap = {}  # (slot, ng_ci) -> falcon_idx
        next_idx = 1  # 0 = transparent/background
        for slot, rgb_list in enumerate(slot_rgb):
            for ci, rgb in enumerate(rgb_list):
                if ci == 0:
                    color_remap[(slot, ci)] = 0
                    continue
                if rgb not in all_rgb:
                    all_rgb[rgb] = next_idx
                    next_idx += 1
                color_remap[(slot, ci)] = all_rgb[rgb]
        # Merge closest colors if over budget
        while next_idx - 1 > max_colors:
            rgbs = list(all_rgb.keys())
            best_d, best_a, best_b = 1e9, None, None
            for i in range(len(rgbs)):
                for j in range(i + 1, len(rgbs)):
                    d = sum((a - b) ** 2 for a, b in zip(rgbs[i], rgbs[j]))
                    if d < best_d:
                        best_d, best_a, best_b = d, rgbs[i], rgbs[j]
            keep, drop = best_a, best_b
            keep_idx = all_rgb[keep]
            drop_idx = all_rgb[drop]
            for k, v in color_remap.items():
                if v == drop_idx:
                    color_remap[k] = keep_idx
            del all_rgb[drop]
            # Compact: shift indices above drop_idx down
            for rgb in list(all_rgb):
                if all_rgb[rgb] > drop_idx:
                    old = all_rgb[rgb]
                    all_rgb[rgb] = old - 1
                    for k, v in color_remap.items():
                        if v == old:
                            color_remap[k] = old - 1
            next_idx -= 1
            print(f"  Merged colors {keep} and {drop} (dist={best_d:.0f})")
        rgb256 = [BG_COLOR] * 256
        for rgb, idx in all_rgb.items():
            rgb256[idx] = rgb
        print(f"Global palette: {next_idx - 1} unique colors "
              f"(max {max_colors} for {n_planes} planes)")
    # HUD band colours: reserved entries at the top of the palette
    hud_color = max_colors + 2
    hud_bg = max_colors + 1
    rgb256[hud_color] = HUD_FG_RGB
    rgb256[hud_bg] = HUD_BG_RGB
    videl_pal = videl_palette(rgb256)

    # --- Build tile bank ---
    # Key: (tile_code, pal_slot, hflip, vflip) -> bank index
    tile_bank_map = {}
    tile_bank_data = bytearray()
    tile_row_bytes = (n_planes + 1) * 2  # planes + mask, all words

    def add_tile(tile_code, p_slot, hflip, vflip):
        nonlocal tile_bank_data
        key = (tile_code, p_slot, hflip, vflip)
        if key in tile_bank_map:
            return tile_bank_map[key]
        pix = decode_tile_mame(c1_data, c2_data, tile_code)
        if hflip:
            pix = pix[:, ::-1]
        if vflip:
            pix = pix[::-1, :]
        remap_lut = np.array([color_remap.get((p_slot, ci), 0)
                              for ci in range(16)], dtype=np.uint8)
        remapped = remap_lut[pix]
        idx = len(tile_bank_map)
        tile_bank_map[key] = idx
        for row in range(16):
            bits = remapped[row]
            mask_word = 0
            for p in range(n_planes):
                word = 0
                for x in range(16):
                    if (bits[x] >> p) & 1:
                        word |= 1 << (15 - x)
                tile_bank_data += struct.pack(">H", word)
            for x in range(16):
                if bits[x] != 0:
                    mask_word |= 1 << (15 - x)
            tile_bank_data += struct.pack(">H", mask_word)
        return idx

    # --- Floor: merged layers per 16x16 cell, unmasked tiles (planes only) ---
    floor_tile_map = {}             # pixel bytes -> floor tile index
    floor_tile_data = bytearray()
    floor_map = []                  # column-major: tile index per (column, row)
    pix_cache = {}

    def cell_pixels(cell):
        out = np.zeros((16, 16), dtype=np.uint8)
        for t in cell:              # layer 0 first, upper layers over it
            if not t:
                continue
            if t not in pix_cache:
                code, attr = t
                px = decode_tile_mame(c1_data, c2_data, code)
                if attr & 1:
                    px = px[:, ::-1]
                if attr & 2:
                    px = px[::-1, :]
                slot = pal_slot[attr >> 8]
                lut = np.array([color_remap.get((slot, ci), 0) for ci in range(16)], np.uint8)
                pix_cache[t] = (px != 0, lut[px])
            m, v = pix_cache[t]
            out[m] = v[m]
        return out

    for col in floor_cols:
        for cell in col:
            px = cell_pixels(cell)
            key = px.tobytes()
            if key not in floor_tile_map:
                floor_tile_map[key] = len(floor_tile_map)
                for row in range(16):
                    for p in range(n_planes):
                        word = 0
                        for x in range(16):
                            if (px[row, x] >> p) & 1:
                                word |= 1 << (15 - x)
                        floor_tile_data += struct.pack(">H", word)
            floor_map.append(floor_tile_map[key])
    print(f"Floor: {len(floor_tile_map)} tiles ({len(floor_tile_data) // 1024} KB), "
          f"map {len(floor_cols)} x {FLOOR_ROWS}")

    # Sprite sets: per frame, tiles relative to the frame anchor
    set_lists = {}
    for name, (label, frames, _) in sets.items():
        lists = [[(x, y, add_tile(t, key_to_slot.get(pal, 0), 0, 0)) for x, y, t, pal in tiles]
                 for tiles in frames]
        set_lists[name] = lists
        print(f"{name}: {label}, {len(lists)} frames, {sum(len(c) for c in lists)} tiles")

    # Original object scripts, path bytecode and animations ($020000-$03FFFF,
    # relocated at runtime) and the trigonometric tables ($11026-$13493)
    rom_data = bytes(p_rom[ROM_BASE:ROM_END])
    trig_data = bytes(p_rom[TRIG_BASE:TRIG_END])
    for pt in parts:
        assert pt["atab"] == 0 or ROM_BASE <= pt["atab"] < ROM_END
        assert pt["path"] == 0 or ROM_BASE <= pt["path"] < ROM_END

    # Collision box per kind: first shown frame, the top 2/3 for air objects
    kind_boxes = []
    for k, pt in enumerate(parts):
        cls = pt["cls"]
        tiles = sets[f"K{k}"][1][pt["first"]] or [(0, 0, 0, None)]
        x0 = min(x for x, _, _, _ in tiles); x1 = max(x for x, _, _, _ in tiles) + 16
        y0 = min(y for _, y, _, _ in tiles); y1 = max(y for _, y, _, _ in tiles) + 16
        if cls == KIND_AIR:
            y1 = y0 + (y1 - y0) * 2 // 3
        kind_boxes.append((x0 + 2, y0 + 2, x1 - x0 - 4, y1 - y0 - 4))

    n_bank = len(tile_bank_map)
    print(f"Tile bank: {n_bank} tiles, {len(tile_bank_data)} bytes "
          f"({len(tile_bank_data) // 1024} KB)")

    # Place ship at center-bottom of screen initially (top-left of its 32x32 box)
    pl_ox = (SCR_W - 32) // 2
    pl_oy = SCR_H - 48

    print(f"  Player: default pos ({pl_ox},{pl_oy})")

    # --- Pack command lists ---
    floor_map_data = struct.pack(f">{len(floor_map)}H", *floor_map)

    # sprite sets: frame offset table (words, from the set start) then lists
    set_data = {}
    for name, lists in set_lists.items():
        table = bytearray()
        body = bytearray()
        for cmds in lists:
            table += struct.pack(">H", 2 * len(lists) + len(body))
            for x, y, idx in cmds:
                body += struct.pack(">hhH", x, y, idx)
            body += struct.pack(">h", 0x7FFF)
        set_data[name] = table + body

    wv_data = bytearray()
    for tick, u0, v0, kind, param, wf, ang, typ, pos16 in waves:
        wv_data += struct.pack(">HhhHHHHH", tick, u0, v0, kind, param, wf, ang, 0)
    wv_data += struct.pack(">H", 0x7FFF)
    while len(wv_data) % 4:
        wv_data += b"\0"

    # Self-test of the 68030 VM (VMT.PRG): every part and (param, angle) of the
    # stage from its first spawn, with three player positions (see
    # tools-py/vmt_compare.py)
    vmt_cases = []
    seen = set()
    for k, param, u, v, ang, pos16 in part_spawns:
        if (k, param, ang) in seen:
            continue
        seen.add((k, param, ang))
        for pv in VMT_PLAYERS:
            vmt_cases.append(dict(kind=k, type=parts[k]["type"], script=parts[k]["script"],
                                  param=param, angle=ang, u=u, v=v, pv=pv[0], pu=pv[1],
                                  pos16=pos16, frames=VMT_FRAMES))

    # --- Write output ---
    pal_size = len(videl_pal)
    bank_size = len(tile_bank_data)
    ft_offset = pal_size + bank_size
    fm_offset = ft_offset + len(floor_tile_data)
    set_offset = {}
    off = fm_offset + len(floor_map_data)
    for name in set_data:
        set_offset[name] = off
        off += len(set_data[name])
    wv_offset = off
    rom_offset = wv_offset + len(wv_data)
    trig_offset = rom_offset + len(rom_data)
    tile_bytes = tile_row_bytes * 16

    raw_path = os.path.join(DATA, "vp.bin")
    with open(raw_path, "wb") as f:
        f.write(videl_pal)
        f.write(tile_bank_data)
        f.write(floor_tile_data)
        f.write(floor_map_data)
        for name in set_data:
            f.write(set_data[name])
        f.write(wv_data)
        f.write(rom_data)
        f.write(trig_data)
    raw_size = os.path.getsize(raw_path)
    print(f"Raw: {raw_size} bytes")

    dat_path = os.path.join(HD, "VP.DAT")
    subprocess.run(
        [os.path.join(ROOT, "build", "lzb"), raw_path, dat_path], check=True
    )
    d = open(dat_path, "rb").read()
    magic, u, gap = struct.unpack(">4sLL", d[:12])
    assert magic == b"LZB1" and u == raw_size
    buf_size = max(u, gap + len(d) - 12)
    buf_size = (buf_size + 15) & ~15

    with open(os.path.join(DATA, "vp.i"), "w") as f:
        f.write("; generated by tools-py/make_vp.py --render: do not edit\n")
        f.write(f"VP_SIZE\t\tequ\t{buf_size}\t\t; buffer (in-place decompression)\n")
        f.write(f"VP_PAL\t\tequ\t0\t\t; Videl palette (1024 bytes)\n")
        f.write(f"VP_BANK\t\tequ\t{pal_size}\t\t; tile bank\n")
        f.write(f"VP_NBANK\tequ\t{n_bank}\t\t; tiles in bank\n")
        f.write(f"VP_TILE_BYTES\tequ\t{tile_bytes}\t\t; bytes per tile "
                f"({n_planes}p + mask, 16 rows)\n")
        f.write(f"VP_ROW_BYTES\tequ\t{tile_row_bytes}\t\t; bytes per tile row\n")
        f.write(f"VP_NPLANES\tequ\t{n_planes}\n")
        f.write(f"VP_FLOOR_TILES\tequ\t{ft_offset}\t\t; floor tiles: {n_planes} plane words per row\n")
        f.write(f"VP_FLOOR_NTILES\tequ\t{len(floor_tile_map)}\n")
        f.write(f"VP_FLOOR_MAP\tequ\t{fm_offset}\t\t; floor map: tile.w per cell, column-major\n")
        f.write(f"VP_FLOOR_COLS\tequ\t{len(floor_cols)}\t\t; columns of 16 px\n")
        f.write(f"VP_FLOOR_ROWS\tequ\t{FLOOR_ROWS}\t\t; rows of 16 px (the image wraps)\n")
        f.write(f"VP_FLOOR_LOOP\tequ\t{floor_loop}\t\t; first column of the loop\n")
        f.write(f"VP_FLOOR_LOOPW\tequ\t{floor_loopw}\t\t; loop width in columns\n")
        f.write(f"VP_FLOOR_Y0\tequ\t{NG_FLOOR_Y0 + Y_CROP}\t\t; image row on line 0 = Y0 - pos/2\n")
        f.write(f"VP_PL_OX\tequ\t{pl_ox}\t\t; player origin X (top-left of its box)\n")
        f.write(f"VP_PL_OY\tequ\t{pl_oy}\t\t; player origin Y\n")
        for name, (label, frames, (ax, ay)) in sets.items():
            f.write(f"VP_{name}\t\tequ\t{set_offset[name]}\t\t; {label}: "
                    f"frame offsets.w then lists\n")
            f.write(f"VP_{name}_FRAMES\tequ\t{len(frames)}\n")
            if not name.startswith("K"):
                f.write(f"VP_{name}_AX\tequ\t{ax}\t\t; anchor in frame 0\n")
                f.write(f"VP_{name}_AY\tequ\t{ay}\n")
        f.write(f"VP_NKINDS\tequ\t{len(parts)}\n")
        f.write(f"VP_BOSS_KIND\tequ\t{first_part[0x06]}\t\t; first part of the stage 1 boss (type $06)\n")
        f.write(f"VP_ROM\t\tequ\t{rom_offset}\t\t; copy of the P-ROM ${ROM_BASE:06X}-${ROM_END - 1:06X}\n")
        f.write(f"VP_ROM_BASE\tequ\t${ROM_BASE:X}\t\t; its address in the original\n")
        f.write(f"VP_TRIG\t\tequ\t{trig_offset}\t\t; copy of the P-ROM ${TRIG_BASE:06X}-${TRIG_END - 1:06X}\n")
        f.write(f"VP_WAVES\tequ\t{wv_offset}\t\t; stage 1 waves: tick.w u.w v.w kind.w param.w flags.w angle.w pad.w\n")
        f.write(f"VP_NWAVES\tequ\t{len(waves)}\t\t; spawns in stage 1\n")
        f.write(f"VP_WAVE_LAST\tequ\t{waves[-1][0]}\t\t; tick of the last spawn\n")
        # shot-player collision ($BD02): half sizes from the box table $18200
        # (v.w u.w per graphic); the negative side of u uses (hu ^ $FFF0)
        def half_box(gid):
            v = struct.unpack_from(">I", p_rom, 0x18200 + 4 * gid)[0]
            assert not v & 0x80000000, f"graphic {gid:#x}: per-frame boxes"
            return v >> 16, v & 0xFFFF
        (pv_, pu_), (sv_, su_) = half_box(PLAYER_GID), half_box(ESHOT_GID)
        hu = pu_ + su_
        hun = ((hu ^ 0xFFF0) & 0xFFFF) - 0x10000
        f.write(f"VP_HIT_V\t\tequ\t{pv_ + sv_}\t\t; shot hits when -HIT_V < player.v - v < HIT_V\n")
        f.write(f"VP_HIT_U\t\tequ\t{hu}\t\t; and HIT_UN < player.u - u < HIT_U\n")
        f.write(f"VP_HIT_UN\tequ\t{hun}\n")
        f.write(f"VP_HUD_COLOR\tequ\t{hud_color}\t\t; HUD band: text colour (reserved entry)\n")
        f.write(f"VP_HUD_BG\tequ\t{hud_bg}\t\t; HUD band: background colour (reserved entry)\n")
        f.write(f"VP_SCREEN_Y0\tequ\t{NG_SCREEN_Y0 - Y_CROP}\t\t; anchor Y = Y0 - (v-u)/32\n")
        f.write(f"VP_SCROLL_START\tequ\t{SCROLL_START}\t\t; camera pos at stage start (px)\n")
        f.write(f"VP_NPALS\tequ\t1\n")
        f.write(f"VP_PAGES\tequ\t1\n")
        f.write(f"RENDER_MODE\tequ\t1\n")

    with open(os.path.join(DATA, "vpkinds.i"), "w") as f:
        f.write("; generated by tools-py/make_vp.py --render: do not edit\n")
        f.write("; per kind = op-0 script part (64 bytes): set offset.l, box x.w y.w w.w h.w (from\n"
                "; the anchor), class.w (0 air, 1 ground, 2 scenery), hit points.w (0: not destroyed),\n"
                "; animation table.l, behaviour.b, frame field.b, path.l (ROM addresses, 0 none),\n"
                "; path indexed by param.b, flags.b (+$1), next part.w (-1 none), offset v.w u.w,\n"
                "; state.b, world u checked.b, v range.w x 2, frames.w\n")
        f.write("kind_table:\n")
        for k, (pt, box) in enumerate(zip(parts, kind_boxes)):
            vmin, vmax, uchk = STATE_RANGE.get(pt["state"], STATE_RANGE[1])
            f.write(f"\tdc.l\tVP_K{k}\t\t\t; type {pt['type']:#04x} part at ${pt['script']:06X}\n")
            f.write(f"\tdc.w\t{box[0]},{box[1]},{box[2]},{box[3]},{pt['cls']},{pt['hp']}\n")
            f.write(f"\tdc.l\t${pt['atab']:06X}\n\tdc.b\t{pt['beh']},{pt['field']}\n")
            f.write(f"\tdc.l\t${pt['path']:06X}\n\tdc.b\t{pt['pidx']},{pt['flags']}\n")
            f.write(f"\tdc.w\t{pt['next']},{pt['off'][0]},{pt['off'][1]}\n")
            f.write(f"\tdc.b\t{pt['state']},{int(uchk)}\n\tdc.w\t{vmin},{vmax}\n")
            f.write(f"\tdc.w\t{rom_frame_count(p_rom, pt['gid'])}\n\tdcb.b\t22,0\n")

    # first part (kind) of each object type, $FF = not handled (record spawns, $2F)
    with open(os.path.join(DATA, "vpkinds.i"), "a") as f:
        tk = [first_part.get(t, 0xFF) for t in range(256)]
        f.write("type_kind:\n")
        for i in range(0, 256, 32):
            f.write("\tdc.b\t" + ",".join(str(x) for x in tk[i:i + 32]) + "\n")

    # skip length tables of the path interpreter ($F0D6): opcodes, motion commands, tests
    with open(os.path.join(DATA, "vpkinds.i"), "a") as f:
        for name, a, n in (("vm_len_ops", 0xF126, 0x80), ("vm_len_cmds", 0xF11E, 0x80),
                           ("vm_len_tests", 0xF7C4, 0x80)):
            f.write(f"{name}:\n\tdc.b\t" + ",".join(str(b) for b in p_rom[a:a + n]) + "\n")
        f.write("\teven\n")

    # player stick table ($95F2: stick bits up/down/left/right -> offset in $9602:
    # dv.w du.w) and the floor side limits of the stage area (tools-py/vp_camera.py)
    import vp_camera
    with open(os.path.join(DATA, "vpkinds.i"), "a") as f:
        f.write("pl_stick_idx:\n\tdc.b\t" + ",".join(str(b) for b in p_rom[0x95F2:0x9602]) + "\n")
        f.write("pl_stick:\n\tdc.w\t" + ",".join(str(s16w(p_rom, 0x9602 + 2 * i))
                                               for i in range(18)) + "\n")
        f.write("; floor side limits: pos.w lo.w hi.w (world u from pos on), $FFFF\n")
        f.write("floor_limit_list:\n")
        for pos, lo, hi in vp_camera.area_limits(p_rom, STAGE_AREA[1]):
            f.write(f"\tdc.w\t{pos},{lo},{hi}\n")
        f.write("\tdc.w\t$FFFF\n")

    # VM self-test cases (VMT.PRG) and the same list for tools-py/vmt_compare.py
    with open(os.path.join(DATA, "vmt.i"), "w") as f:
        f.write("; generated by tools-py/make_vp.py --render: do not edit\n")
        f.write("; VM self-test: kind.w param.w u.w v.w angle.w player v.w u.w frames.w camera.l\n")
        f.write(f"VMT_NCASES\tequ\t{len(vmt_cases)}\n")
        f.write(f"VMT_RECORDS\tequ\t{sum(c['frames'] for c in vmt_cases)}\n")
        f.write("vmt_cases:\n")
        for c in vmt_cases:
            f.write(f"\tdc.w\t{c['kind']},{c['param']},{c['u']},{c['v']},{c['angle']},"
                    f"{c['pv']},{c['pu']},{c['frames']}\n\tdc.l\t{c['pos16']}\n")
    with open(os.path.join(DATA, "vmt_cases.json"), "w") as f:
        json.dump(vmt_cases, f)

    print(f"VP.DAT: {os.path.getsize(dat_path)} bytes (compressed)")
    print("Done.")


if __name__ == "__main__":
    if "--sprites" in sys.argv:
        main_sprites()
    elif "--render" in sys.argv:
        main_render()
    else:
        main()
