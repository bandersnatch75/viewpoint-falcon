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
import zlib

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lzb as lzb_mod

ROOT = os.path.join(os.path.dirname(__file__), "..")
DATA = os.environ.get("VP_DATA_DIR", os.path.join(ROOT, "build", "data"))  # (studies: elsewhere)
HD = os.environ.get("VP_HD_DIR", os.path.join(ROOT, "emu", "hd", "DATA"))
ROMS = os.path.join(ROOT, "emu", "mame", "roms", "viewpoin")
C1_ROM = os.path.join(ROMS, "051-c1.c1")
C2_ROM = os.path.join(ROMS, "051-c2.c2")
S1_ROM = os.path.join(ROMS, "051-s1.s1")
FIX_PALS = 0x7A0E8                  # fix layer palettes 0-15 in the P-ROM (32 bytes each)
# HUD (fix layer, measured in MAME: rows 26-27 of the 40 x 32 map, 8 x 8 tiles
# $300 + ASCII): glyph name -> (tile, fix palette)
HUD_GLYPHS = ([(f"D{d}", 0x330 + d, 0) for d in range(10)] +
              [(f"Y{c}", 0x300 + ord(c), 2) for c in "1UP"] +
              [(f"R{c}", 0x300 + ord(c), 1) for c in "HIGSCORE"] +
              [("LIFE", 0x3A0, 4), ("BALL1", 0x3A1, 5), ("BALL2", 0x3A2, 5), ("BALL3", 0x3A3, 5),
               ("SPACE", 0x320, 0)] +
              [(f"CR{i}", 0x5A8 + i, 0) for i in range(5)] +      # "CREDIT" (row 28, MVS)
              [(f"C{d}", 0x5AE + d, 0) for d in range(10)] +      # its digits
              [(f"B{c}", 0x300 + ord(c), 3) for c in "INSERTCOPUHA"])  # cyan: 2P side
# glyphs drawn over the play area (masked): "CONTINUE?" and the countdown in
# the big font ($0E text mode: 2 x 2 tiles per character, table $105A8), the
# yellow "INSERT COIN" / "PUSH START" below
BIG_CHARS = "CONTIUE?0123456789SAGLR"
BIG_RED = "0123456789"                  # the stage number of STAGE n CLEAR (fix palette 1)
OVERLAY_SMALL = ([(f"O{c}", 0x300 + ord(c), 2) for c in "INSERTCOPUHADYLBKM"] +
                 [(f"W{d}", 0x330 + d, 0) for d in range(10)] +  # white digits (the bonus)
                 [("UL", 0x491, 1)])     # the name entry's cursor bar ($792A: $1491)
# the big font of the fix layer ($105A8: width, height, tiles) for the name entry and
# the ranking ($7300, $7784), in fix palettes 0 (white), 1 (red), 2 (yellow)
FONT_CODES = ([0x20] + list(range(0x41, 0x5B)) + list(range(0x30, 0x3A)) + list(range(0x80, 0x8A))
              + [0x7F, 0x2C, 0x2E, 0x26, 0x21, 0x3F] + list(range(0x1A, 0x20)))
FONT_PALS = (0, 1, 2)
GO_GID, GO_FRAME = 0x6D, 4          # game over scene ($448C): background + wreck
GO_LETTERS = 0x61                   # its letters (8 x 24 frames, $45E4, anim $4614)
P1_ROM = os.path.join(ROMS, "051-p1.p1")
PALETTES_BIN = os.path.join(ROOT, "assets", "extracted", "palettes.bin")
SCB1_BIN = os.path.join(ROOT, "assets", "extracted", "scb1.bin")

TILE_W = 16
TILE_H = 16
TILES_PER_PAGE = 20 * 12  # 20 columns x 12 rows in 320x192
SCR_W = 320
SCR_H = 200
BG_COLOR = (0, 0, 0)                # the Neo Geo backdrop (palette $FFF: $0000)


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

# the picture: 6 planes (accelerated machines), the 224 lines of the original, the HUD band below them
# (240 lines); fewer planes, 184 lines from the original's line 12, then the band (200 lines)
Y_CROP, PLAY_H = (0, 224) if "--planes=6" in sys.argv else (12, 184)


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
              0x16, 0x05, 0x2B,             # $FF ring members
              0x33, 0x21,                   # $FF gates: sliding wall, fan
              0x23, 0x01, 0x02, 0x3E]       # $FF capsules and their items
KIND_AIR, KIND_GROUND, KIND_SCENERY = 0, 1, 2   # draw order / collision class
REC_A, REC_3 = 1, 1                 # a6+$A (difficulty) and a6+$3 during stage 1 (MAME)
# removal ranges by object state handler ($CD84): v range, world u checked
STATE_RANGE = {1: (-0x400, 0x1800, True), 2: (-0xF00, 0x2300, False),
               3: (-0x400, 0x1800, True), 9: (-0x300, 0x1700, False),
               5: (-0x400, 0x1800, False), 6: (-0x400, 0x1800, False),   # gate fan, wall
               7: (-0x400, 0x1800, True), 8: (-0x400, 0x1800, False)}    # capsule, item
SCROLL_START = 160                  # a6+$A12 at stage start (stage index > 0)
SCROLL_SPEED = 0.5                  # units per original frame (a6+$CF0 = $8000)
NG_HZ = 59.185
PLAYER_VU = (1296, 1264)            # player (v, u) for the first frame shown: ship centre
ESHOT_GID = 0x37                    # graphic of the enemy shots of types 0-2, 6-9 ($03EF78)
PLAYER_GID = 0x01
DEMO_ROM, DEMO_ROM_END = 0x16000, 0x16410    # the attract's demos: lengths, recorded controls (demo.i)
SM_ROM, SM_ROM_END = 0x1400, 0x1C80    # the Sammy intro's tables (sammy.i)
SM_TILES = 0x24                         # its tiles: 1-$24
ROM_BASE, ROM_END = 0x20000, 0x40000    # object scripts, path bytecode, animations
TRIG_BASE, TRIG_END = 0x11026, 0x13494  # atan2 base angles + table, sin/cos table
VMT_PLAYERS = [(1296, 1264), (700, 1800), (1800, 700)]  # VM self-test player (v, u)
VMT_FRAMES = 600                    # original frames per self-test case
NG_SCREEN_Y0 = 181                  # object anchor y = 181 - (v-u)/32 (measured in MAME)
HUD_RESERVED = int(os.environ.get("VP_HUD_RESERVED", 2))   # palette entries kept for the HUD band
                                    # (0: the HUD with a palette of its own, a raster at its line)
HUD_RASTER = HUD_RESERVED == 0         # the HUD band in a palette of its own (the game switches it
                                        #  at its first line: VP_HUD_RASTER)
HUD_FG_RGB = (232, 232, 232)
HUD_BG_RGB = (16, 16, 24)
WF_MIRROR = 1                       # wave flag: record u bit 2 (mirrored on the player side)
WF_GATE = 2                         # wave flag: $FF kind 4 gate, pad = index in gate_table
WF_CAPSULE = 4                      # wave flag: $FF kind 8 capsule, pad = item kind | param << 8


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
    big = hp < -16                      # $E422: +$75 bit 7, damage x2 ($CE1C)
    if hp < -16:                        # $E404: big enemies: 2 x value (16 bits)
        hp = (2 * hp) & 0xFFFF
        hp = 0xFFE0 if hp >= 0xFFF0 else hp
        hp = hp if hp < 0x8000 else 0
    atab = L(s + 8) & 0xFFFFFF
    path = L(s + 12) & 0xFFFFFF
    extra = L(s + 16)
    return dict(script=s, gid=gid, big=big, field=p_rom[s + 2], state=p_rom[s + 3], beh=p_rom[s + 5],
                pidx=p_rom[s + 6], flags=flags,
                cls=KIND_SCENERY if flags & 2 else KIND_GROUND if flags & 1 else KIND_AIR,
                hp=max(0, min(hp, 0x7FFF)),     # 0: not destroyed by shots (-16..-1)
                atab=0 if atab == 0xFFFFFF else atab,
                path=path if p_rom[s + 6] else 0,     # +$48 = 0: never run ($E3DC, $F06C)
                off=(struct.unpack_from(">h", p_rom, s + 16)[0],
                     struct.unpack_from(">h", p_rom, s + 18)[0]) if extra != 0xFFFFFFFF else (0, 0))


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


def stage_waves(p_rom, stage, first, recs=None, start=None, gates=None):
    """([(tick, u0, v0, kind, param, wflags, angle, type, pos16, pad)] sorted by
    tick, gate table).

    Timing comes from the record pos (scroll counter at constant speed).
    $FF records ($E188): kind 0 ($E19E, ring) gives one spawn per member:
    heading = angle +- $4000, position = centre + (cos, sin)(angle) x radius
    / 256; kind 4 ($E24A, gate): the wall (child type) at the record position
    and the fan (parent type) at + (dv, du), entry of the gate table (fan kind,
    dv, du, wall +$2A lo/hi, +$34 limit); kind 8 ($E2E2, capsule): the capsule
    type holding an item (param.b type.b).
    """
    import vp_waves
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    sw = lambda a: struct.unpack_from(">h", p_rom, a)[0]
    trig = lambda ang: (sw(0x11494 + 0), 0)
    if recs is None:
        _, _, recs = vp_waves.stage_records(p_rom, stage)
    rel = start is not None             # a B list: ticks from its section's start
    start = SCROLL_START if start is None else start
    import vp_paths
    obj = vp_paths.Obj(p_rom, 0, (0, 0))
    out = []
    gates = [] if gates is None else gates
    for r in recs:
        if not record_spawns(r):
            continue
        pos = record_pos(r)
        if pos is None:
            continue
        u0, v0 = pos
        frames = (r["pos"] - start) / SCROLL_SPEED
        pos16 = 16 * (r["pos"] + (SCROLL_START if rel else 0))     # (B: as in section 0)
        tick = max(0, round(frames / NG_HZ * 50))
        wf = WF_MIRROR if r["u"] & 4 else 0
        if r["type"] == 0xFF:
            a = r["script"]
            if W(a) == 4:               # gate: child type, +$2A.l, +$34.w, parent type, dv, du
                wall, lo, hi, lim, fan, dv, du = (W(a + 2), sw(a + 4), sw(a + 6), sw(a + 8),
                                                   W(a + 10), sw(a + 12), sw(a + 14))
                gates.append((first[fan], dv, du, lo, hi, lim))
                out.append((tick, u0, v0, first[wall], r["param"], wf | WF_GATE, 0, wall,
                            pos16, len(gates) - 1))
                continue
            if W(a) == 8:               # capsule: type.w, then the item param.b type.b
                cap, iparam, ityp = W(a + 2), p_rom[a + 4], p_rom[a + 5]
                out.append((tick, u0, v0, first[cap], r["param"], wf | WF_CAPSULE, 0, cap,
                            pos16, first[ityp] | iparam << 8))
                continue
            assert W(a) == 0, f"$FF record kind {W(a)}"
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
                                pos16, 0))
                ang = (ang + step) & 0xFFFF
            continue
        if r["type"] not in first:
            continue
        out.append((tick, u0, v0, first[r["type"]], r["param"], wf, 0, r["type"], pos16, 0))
    out.sort(key=lambda w: w[0])
    return out, gates


def compound_posts(p_rom, gid):
    """[(x, y, gid << 8 | frame)] of frame 0 of a compound graphic (top byte 4):
    part positions in pixels from the anchor, frame 1-based."""
    L = lambda a: struct.unpack_from(">I", p_rom, a)[0]
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    sw = lambda a: struct.unpack_from(">h", p_rom, a)[0]
    raw = L(L(0x40000) + s8b(gid) * 4)
    assert raw >> 24 == 4, f"graphic {gid:#x} is not a compound"
    e = raw & 0xFFFFFF
    count = W(L(e - 4) & 0xFFFFFF)
    f0 = e + 2 + W(e + 2)
    return [(sw(f0 + 8 * i + 2) >> 4, -(sw(f0 + 8 * i) >> 4), W(f0 + 8 * i + 4))
            for i in range(count)]


def expand_anim(p_rom, a, limit=2000):
    """$5AC0 animation script -> (frame field per original frame, loop index or -1,
    event index or -1).  Entries dur|attr<<8, frame; $F000 end, $F1 jump, $F2 marker
    (param >= 0: event, the next entry is consumed without being shown), $F3 count /
    $F4 loop (offsets relative to the operand), $F7 sound (ignored)."""
    W = lambda x: struct.unpack_from(">H", p_rom, x)[0]
    sw = lambda x: struct.unpack_from(">h", p_rom, x)[0]
    out, loops, seen, event, cur = [], [], {}, -1, 0
    while len(out) < limit:
        w = W(a)
        if w >> 12 == 0xF:
            op = w >> 8
            if op == 0xF0:
                return out, -1, event
            if op == 0xF1:
                tgt = a + 2 + sw(a + 2)
                if tgt in seen:
                    return out, seen[tgt], event
                a = tgt
            elif op == 0xF2:
                if W(a + 2) & 0x8000:
                    a += 4
                    continue
                event = len(out)
                out += [cur] * (W(a + 4) & 0xFF)
                a += 8
            elif op == 0xF3:
                loops.append([a + 4, W(a + 2)])
                a += 4
            elif op == 0xF7:            # sound
                a += 4
            elif op == 0xF4:
                loops[-1][1] -= 1
                if loops[-1][1] > 0:
                    a = a + 2 + sw(a + 2)
                else:
                    loops.pop()
                    a += 4
            else:
                raise ValueError(f"animation ${a:06X}: command {w:#06x}")
            continue
        seen.setdefault(a, len(out))
        cur = W(a + 2) & 0xFF
        out += [cur] * (w & 0xFF)
        a += 4
    raise ValueError(f"animation ${a:06X} too long")


def box_lists(p_rom, gid, nfr):
    """Hit boxes of a graphic ($18200, $B6C0) per frame field 1..nfr: lists of
    (dv, du, v half, u half + flag nibble); [] = no box."""
    L = lambda x: struct.unpack_from(">I", p_rom, x)[0]
    W = lambda x: struct.unpack_from(">H", p_rom, x)[0]
    sw = lambda x: struct.unpack_from(">h", p_rom, x)[0]

    def one(v):
        if v == 0:
            return []
        if v & 0x80000000:
            q = v & 0xFFFFFF
            return [(sw(q + 2 + 8 * i), sw(q + 4 + 8 * i), W(q + 6 + 8 * i), W(q + 8 + 8 * i))
                    for i in range(W(q))]
        return [(0, 0, v >> 16, v & 0xFFFF)]
    v = L(0x18200 + 4 * s8b(gid))
    if v & 0x80000000 and W(v & 0xFFFFFF) == 0:     # per-frame table
        return [one(L((v & 0xFFFFFF) + 4 * f)) for f in range(1, nfr + 1)]
    if v & 0x80000000:              # one list for all the frames: a marker word
        return [one(v + 2)] * nfr   # first ($B6EC: addq.l #2), then count, boxes
    return [one(v)] * nfr


def hud_raster(p_rom, s1, n_planes):
    """HUD_RASTER: the HUD glyphs in the band's own palette (index 0 black: the background; the 15
    commonest colours of the glyphs, the others as the closest).  -> (glyph bytes, 16 RGB)."""
    fix_cols = [(16, 0), (16, 4), (24, 0), (24, 4), (0, 0), (0, 4), (8, 0), (8, 4)]
    fixpal = lambda pal: [struct.unpack_from(">H", p_rom, FIX_PALS + 32 * pal + 2 * i)[0] for i in range(16)]
    cnt = {}
    for _, tile, pal in HUD_GLYPHS:
        b, pw = s1[tile * 32:tile * 32 + 32], fixpal(pal)
        for y in range(8):
            for base, sh in fix_cols:
                c = (b[base + y] >> sh) & 15
                if c and ng_to_rgb(pw[c]) != (0, 0, 0):
                    cnt[ng_to_rgb(pw[c])] = cnt.get(ng_to_rgb(pw[c]), 0) + 1
    keep = sorted(cnt, key=lambda c: (-cnt[c], c))[:15]
    pal16 = [(0, 0, 0)] + keep + [(0, 0, 0)] * (15 - len(keep))
    def idx(rgb):
        if rgb == (0, 0, 0):
            return 0
        return min(range(1, len(keep) + 1), key=lambda i: sum((a - b) ** 2 for a, b in zip(pal16[i], rgb)))
    data = bytearray()
    for _, tile, pal in HUD_GLYPHS:
        b, pw = s1[tile * 32:tile * 32 + 32], fixpal(pal)
        for y in range(8):
            ix = [idx(ng_to_rgb(pw[c])) if c else 0 for c in ((b[base + y] >> sh) & 15 for base, sh in fix_cols)]
            data += bytes(sum(((v >> pl) & 1) << (7 - x) for x, v in enumerate(ix)) for pl in range(n_planes))
    return bytes(data), pal16


def build_gameover(p_rom, c1, c2, s1, n_planes, max_colors, hud_bg, hud_color, hud_rgb, hud_planes=None):
    """Game over scene ($448C): its own palette (the sunset needs other colours
    than the stage), the background + wreck (graphic $6D frame 5 at x16 0, y8
    $780) as a raw image of the play area, the letters (graphic $61) as a sprite
    set with its own tile bank, the HUD glyphs in that palette.
    hud_planes: the HUD glyphs' (the game's planes; the 4-plane mode draws the scene in 6).
    Returns (blob, offsets, letter set frame count)."""
    def pal_of(gid, idx=0):
        return rom_palette(p_rom, gid, idx)
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    hud_planes = hud_planes or n_planes
    play_h, y0 = PLAY_H, 181 - 120 - Y_CROP        # anchor line of the background on the Falcon
    bg = np.zeros((play_h, 320, 3), np.uint8)
    bgm = np.zeros((play_h, 320), bool)
    for x, y, t, pal in frame_tiles(p_rom, GO_GID, GO_FRAME, pal_of):
        code, hf, vf = (t, 0, 0) if isinstance(t, int) else t
        px = decode_tile_mame(c1, c2, code)
        px = px[:, ::-1] if hf else px
        px = px[::-1, :] if vf else px
        rgb = [ng_to_rgb(w) for w in pal]
        for ty in range(16):
            for tx in range(16):
                sx, sy = x + tx, y0 + y + ty
                if px[ty, tx] and 0 <= sx < 320 and 0 <= sy < play_h:
                    bg[sy, sx] = rgb[px[ty, tx]]
                    bgm[sy, sx] = True
    letters = [frame_tiles(p_rom, GO_LETTERS, f, pal_of)
               for f in range(rom_frame_count(p_rom, GO_LETTERS))]
    fix_cols = [(16, 0), (16, 4), (24, 0), (24, 4), (0, 0), (0, 4), (8, 0), (8, 4)]
    # colours of the scene
    colors = {tuple(c) for c in bg[bgm]}
    for fl in letters:
        for x, y, t, pal in fl:
            code = t if isinstance(t, int) else t[0]
            px = decode_tile_mame(c1, c2, code)
            colors |= {ng_to_rgb(pal[c]) for c in set(px.flatten()) if c}
    fixpal = lambda pal: [W(FIX_PALS + 32 * pal + 2 * i) for i in range(16)]
    for name, tile, pal in HUD_GLYPHS:
        b = s1[tile * 32:tile * 32 + 32]
        pw = fixpal(pal)
        colors |= {ng_to_rgb(pw[(b[base + y] >> sh) & 15]) for y in range(8)
                   for base, sh in fix_cols if (b[base + y] >> sh) & 15}
    colors = sorted(colors)
    groups = {c: [c] for c in colors}  # merge the closest colours down to max_colors
    reps = list(colors)
    while len(reps) > max_colors:
        arr = np.array(reps, float)
        d = ((arr[:, None, :] - arr[None, :, :]) ** 2).sum(-1)
        np.fill_diagonal(d, 1e18)
        i, j = np.unravel_index(np.argmin(d), d.shape)
        a, b = reps[i], reps[j]
        groups[a] += groups.pop(b)
        reps.pop(j)
    index = {}
    for k, rep in enumerate(reps):
        for c in groups[rep]:
            index[c] = k + 1
    rgb256 = [(0, 0, 0)] * 256
    for k, rep in enumerate(reps):      # the representative of a group: its mean
        g = np.array(groups[rep], float).mean(0)
        rgb256[k + 1] = tuple(int(v) for v in g)
    rgb256[hud_color], rgb256[hud_bg] = hud_rgb
    def near(c):
        return index[c] if c in index else min(range(1, len(reps) + 1),
                                                key=lambda k: sum((p - q) ** 2 for p, q in zip(rgb256[k], c)))
    # background: n_planes plane words per 16 px group, play area lines
    bgdata = bytearray()
    for yy in range(play_h):
        idx = [near(tuple(bg[yy, xx])) if bgm[yy, xx] else 0 for xx in range(320)]
        for g in range(20):
            for pl in range(n_planes):
                w = 0
                for xx in range(16):
                    if (idx[g * 16 + xx] >> pl) & 1:
                        w |= 1 << (15 - xx)
                bgdata += struct.pack(">H", w)
    # letters: tile bank in the scene palette, sets in the usual format
    bank, bank_map = bytearray(), {}
    def add(code, pal, hf, vf):
        key = (code, tuple(pal), hf, vf)
        if key not in bank_map:
            px = decode_tile_mame(c1, c2, code)
            px = px[:, ::-1] if hf else px
            px = px[::-1, :] if vf else px
            lut = [0] + [near(ng_to_rgb(pal[c])) for c in range(1, 16)]
            for row in range(16):
                for pl in range(n_planes):
                    w = 0
                    for xx in range(16):
                        if (lut[px[row, xx]] >> pl) & 1:
                            w |= 1 << (15 - xx)
                    bank.extend(struct.pack(">H", w))
                bank.extend(struct.pack(">H", sum(1 << (15 - xx) for xx in range(16) if px[row, xx])))
            bank_map[key] = len(bank_map)
        return bank_map[key]
    table, body = bytearray(), bytearray()
    for fl in letters:
        table += struct.pack(">H", 2 * len(letters) + len(body))
        for x, y, t, pal in fl:
            code, hf, vf = (t, 0, 0) if isinstance(t, int) else t
            body += struct.pack(">hhH", x, y, add(code, pal, hf, vf))
        body += struct.pack(">h", 0x7FFF)
    letset = table + body
    # HUD glyphs in the scene palette (same layout as hud_glyphs)
    hud = bytearray()
    for name, tile, pal in HUD_GLYPHS:
        b = s1[tile * 32:tile * 32 + 32]
        pw = fixpal(pal)
        for y in range(8):
            idx = [near(ng_to_rgb(pw[c])) if c else hud_bg
                   for c in ((b[base + y] >> sh) & 15 for base, sh in fix_cols)]
            hud += bytes(sum(((v >> pl) & 1) << (7 - x) for x, v in enumerate(idx))
                         for pl in range(hud_planes))
    if HUD_RASTER:                      # (the band's own palette)
        hud = bytearray(hud_raster(p_rom, s1, hud_planes)[0])
    blob, offs = bytearray(), {}
    for name, part in (("PAL", videl_palette(rgb256)), ("BG", bgdata), ("BANK", bank),
                       ("LETTERS", letset), ("HUD", hud)):
        while len(blob) % 4:
            blob.append(0)
        offs[name] = len(blob)
        blob += part
    print(f"Game over scene: {len(colors)} colours -> {len(reps)}, {len(bank_map)} letter tiles, "
          f"{len(blob)} bytes")
    return bytes(blob), offs, len(letters)


TITLE_GID = 0x20                    # title: spinning ship ($46DA, table $4754, anim $475A)
TITLE_TEXTS = [                     # name, fix palette, text (message / blink entries, spec_title)
    ("INSERT", 2, "INSERT COIN"), ("GAMEOVER", 2, " GAME OVER "), ("SAMMY", 0, "@SAMMY 1992"),
    ("PUSH", 2, "PUSH"), ("START", 2, "START BUTTON"), ("TIME", 0, "TIME")]


def title_tiles(p_rom):
    """The title's fix tiles: the glyphs of its texts {(tile, palette): index}, the logo
    (big font char 9 of $105A8), its columns and rows, the glyph indices of the texts."""
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    a = 0x105A8 + 2 * 9
    a += W(a)
    lcols, lrows = p_rom[a], p_rom[a + 1]
    logo = [W(a + 2 + 2 * i) for i in range(lcols * lrows)]
    glyphs = {}                         # (tile, palette) -> index
    def glyph(tile, pal):
        return glyphs.setdefault((tile, pal), len(glyphs))
    for d in range(10):                 # (digits first: contiguous)
        glyph(0x330 + d, 0)
    msgs = {}
    for name, pal, text in TITLE_TEXTS:
        msgs[name] = [glyph(0x300 + ord(c), pal) if c != " " else -2 for c in text]
    for i in range(5):
        glyph(0x5A8 + i, 0)
    for d in range(10):
        glyph(0x5AE + d, 0)
    return glyphs, logo, lcols, lrows, msgs, glyph


def build_title(p_rom, c1, c2, s1, n_planes, max_colors, hud_bg, hud_color, hud_rgb):
    """Title screens (attract $2926, start screen $2AFE): own palette (black
    background), the logo (big font char 9 of $105A8: 35 x 4 fix tiles, palette
    6, visible rows 9-12, columns 3-37) in a raw image of the play area, the ship
    (graphic $20) as a sprite set with its own bank, glyphs (8 x 8, background 0)
    for the texts, CREDIT and the digits.  Returns (blob, offsets, glyph index)."""
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    fix_cols = [(16, 0), (16, 4), (24, 0), (24, 4), (0, 0), (0, 4), (8, 0), (8, 4)]
    fixpal = lambda pal: [W(FIX_PALS + 32 * pal + 2 * i) for i in range(16)]
    def fix_px(tile):
        b = s1[tile * 32:tile * 32 + 32]
        return [[(b[base + y] >> sh) & 15 for base, sh in fix_cols] for y in range(8)]
    glyphs, logo, lcols, lrows, msgs, glyph = title_tiles(p_rom)
    def pal_of(gid, idx=0):
        return rom_palette(p_rom, gid, idx)
    nfr = rom_frame_count(p_rom, TITLE_GID)
    ship = [frame_tiles(p_rom, TITLE_GID, f, pal_of) for f in range(nfr)]
    colors = set()
    for t in logo:
        pw = fixpal(6)
        colors |= {ng_to_rgb(pw[c]) for row in fix_px(t) for c in row if c}
    for (t, pal) in glyphs:
        pw = fixpal(pal)
        colors |= {ng_to_rgb(pw[c]) for row in fix_px(t) for c in row if c}
    for fl in ship:
        for x, y, t, pal in fl:
            code = t if isinstance(t, int) else t[0]
            colors |= {ng_to_rgb(pal[c]) for c in set(decode_tile_mame(c1, c2, code).flatten()) if c}
    colors = sorted(colors)
    if len(colors) <= max_colors:
        index = {c: k + 1 for k, c in enumerate(colors)}
        rgb256 = [(0, 0, 0)] * 256
        for c, k in index.items():
            rgb256[k] = c
    else:                               # (fewer planes: the closest colours merged, as build_gameover)
        groups = {c: [c] for c in colors}
        reps = list(colors)
        while len(reps) > max_colors:
            arr = np.array(reps, float)
            d = ((arr[:, None, :] - arr[None, :, :]) ** 2).sum(-1)
            np.fill_diagonal(d, 1e18)
            i, j = np.unravel_index(np.argmin(d), d.shape)
            groups[reps[i]] += groups.pop(reps[j])
            reps.pop(j)
        index, rgb256 = {}, [(0, 0, 0)] * 256
        for k, rep in enumerate(reps):
            for c in groups[rep]:
                index[c] = k + 1
            rgb256[k + 1] = tuple(int(v) for v in np.array(groups[rep], float).mean(0))
    rgb256[hud_color], rgb256[hud_bg] = hud_rgb
    def plane_words(idx16):
        return b"".join(struct.pack(">H", sum(1 << (15 - x) for x in range(16) if (idx16[x] >> pl) & 1))
                        for pl in range(n_planes))
    # logo on black: play area image, planes 0-5
    img = np.zeros((PLAY_H, 320), np.uint8)
    pw = fixpal(6)
    for i, t in enumerate(logo):
        r, c = divmod(i, lcols)
        x0, y0 = (3 + c) * 8, (9 + r) * 8 - Y_CROP
        for y, row in enumerate(fix_px(t)):
            for x, v in enumerate(row):
                if v and 0 <= y0 + y < PLAY_H:
                    img[y0 + y, x0 + x] = index[ng_to_rgb(pw[v])]
    bg = b"".join(plane_words(img[y, g * 16:g * 16 + 16]) for y in range(PLAY_H) for g in range(20))
    # ship
    bank, bkeys = bytearray(), {}
    def add(px, lut):
        key = (px.tobytes(), tuple(lut))
        if key not in bkeys:
            bkeys[key] = len(bkeys)
            for row in px:
                bank.extend(plane_words([lut[c] for c in row]))
                bank.extend(struct.pack(">H", sum(1 << (15 - x) for x in range(16) if row[x])))
        return bkeys[key]
    table, body = bytearray(), bytearray()
    for fl in ship:
        table += struct.pack(">H", 2 * len(ship) + len(body))
        for x, y, t, pal in fl:
            code, hf, vf = (t, 0, 0) if isinstance(t, int) else t
            px = decode_tile_mame(c1, c2, code)
            px = px[:, ::-1] if hf else px
            px = px[::-1, :] if vf else px
            body += struct.pack(">hhH", x, y, add(px, [0] + [index[ng_to_rgb(pal[c])] for c in range(1, 16)]))
        body += struct.pack(">h", 0x7FFF)
    shipset = table + body
    # glyphs: 8 rows x n_planes bytes, background 0 (black)
    gdata = bytearray()
    for (t, pal), i in sorted(glyphs.items(), key=lambda kv: kv[1]):
        pw = fixpal(pal)
        for row in fix_px(t):
            idx = [index[ng_to_rgb(pw[c])] if c else 0 for c in row]
            gdata += bytes(sum(((v >> pl) & 1) << (7 - x) for x, v in enumerate(idx))
                           for pl in range(n_planes))
    blob, offs = bytearray(), {}
    for name, part in (("PAL", videl_palette(rgb256)), ("BG", bg), ("BANK", bank), ("SHIP", shipset),
                       ("GLYPHS", gdata)):
        while len(blob) % 4:
            blob.append(0)
        offs[name] = len(blob)
        blob += part
    gi = dict(msgs=msgs, d0=glyphs[(0x330, 0)], cr0=glyphs[(0x5A8, 0)], c0=glyphs[(0x5AE, 0)])
    print(f"Title: {len(colors)} colours, {len(bkeys)} ship tiles, {len(glyphs)} glyphs, {len(blob)} bytes")
    return bytes(blob), offs, gi


FLIP_OFS = -14                      # a flipped tile: x -> -14 - x, y -> -14 - y around the
                                    # anchor ($56C0, $56DC: edge = anchor - size + 2 px)


def flip_tile(t, h, v):
    """Tile code t (int, or (code, hflip, vflip)) flipped."""
    code, th, tv = (t, 0, 0) if isinstance(t, int) else t
    th, tv = th ^ bool(h), tv ^ bool(v)
    return (code, th, tv) if th or tv else code


class PartList(list):
    """Tiles of a compound frame, part after part; parts = [(dy / 16 px, tiles)]."""
    parts = ()


def frame_tiles(p_rom, gid, frame, pal_of, depth=0, pal_gid=None):
    """[(x, y, tile, palette words)] of a graphic frame, relative to its anchor.

    Handles tile frames (kinds 0/4), kind 8 (parts of other frames: drawn in
    the palettes of the graphic of the object, pal_gid, $5724 keeps +4) and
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
        # each part is an entry of the display list, sorted by height (dy down; at the
        # same one the last part first: inserted before the equal ones, $5CC4)
        out, parts = PartList(), []
        for k in sorted(range(count), key=lambda k: (-sw(a + k * 8), -k)):
            dy, dx, gf = sw(a + k * 8), sw(a + k * 8 + 2), W(a + k * 8 + 4)
            attr = W(a + k * 8 + 6)     # flips of the part (its node +5, $55DE)
            if gf & 0xFF == 0:          # (a very large dy only sorts the part behind, or in
                continue                #  front of everything: its anchor gives it back)
            n0 = len(out)
            for x, y, t, pal in frame_tiles(p_rom, gf >> 8, (gf & 0xFF) - 1, pal_of, depth + 1):
                if attr & 1:
                    x = FLIP_OFS - x
                if attr & 2:
                    y = FLIP_OFS - y
                out.append((x + (dx >> 4), y - (dy >> 4), flip_tile(t, attr & 1, attr & 2), pal))
            parts.append((dy, len(out) - n0))
        out.parts = parts
        return out
    kind = W(a)
    if kind in (0, 4):                  # word 4: attribute: palette of the graphic << 8,
        cols, rows, attr = W(a + 2), W(a + 4), W(a + 8)     # bit 0 h flip, bit 1 v flip
        ax, ay = sw(a + 10) >> 4, sw(a + 12) >> 4
        pal = pal_of(gid if pal_gid is None else pal_gid, attr >> 8)
        for i in range(cols * rows):
            t = W(a + 14 + i * 2)
            if t:
                c, r = divmod(i, rows)
                x, y = c * 16 - ax, r * 16 - ay
                if attr & 1:            # mirrored around the anchor
                    x = FLIP_OFS - x
                if attr & 2:
                    y = FLIP_OFS - y
                out.append((x, y, flip_tile(t, attr & 1, attr & 2), pal))
        return out
    if kind == 8 and depth < 4:         # parts: dx, dy (up), gid:frame (1-based; gid 0:
        for k in range(W(a + 2)):       # the same graphic), flips
            q = a + 4 + k * 8
            dx, dy, gf, attr = sw(q) >> 4, -(sw(q + 2) >> 4), W(q + 4), W(q + 6)
            if gf & 0xFF == 0:
                continue
            if attr & 1:                # (the offset too, $574E)
                dx = -dx
            if attr & 2:
                dy = -dy
            for x, y, t, pal in frame_tiles(p_rom, gf >> 8 or gid, (gf & 0xFF) - 1, pal_of, depth + 1,
                                            gid if pal_gid is None else pal_gid):
                if attr & 1:
                    x = FLIP_OFS - x
                if attr & 2:
                    y = FLIP_OFS - y
                out.append((x + dx, y + dy, flip_tile(t, attr & 1, attr & 2), pal))
        return out
    raise ValueError(f"gid {gid:#x} frame {frame}: kind {kind}")


def rom_palette(p_rom, gid, idx=0):
    """Palette idx of a graphic ($07A008: count.w + count x 16 colours)."""
    L = lambda a: struct.unpack_from(">I", p_rom, a)[0]
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    s8 = lambda b: b - 256 if b & 0x80 else b
    e = L(L(0x7A008) + s8(gid) * 4)
    if e == 0xFFFFFFFF:
        return None
    e &= 0xFFFFFF
    idx = min(idx, W(e) - 1)
    return tuple(W(e + 2 + 32 * idx + i * 2) for i in range(16))


# Stage floors (see docs/analysis.md, "Stage floor maps")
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
        if 0x8000 <= n < 0xC000:        # $20B6: start palette animation n & $7FFF
            continue                    #  (table $7A004: not ported, the first colours stay)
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
        assert mode == 4 or (mode == 8 and not layers and cfg) or (mode == 16 and not cfg), \
            f"area {area}: layer mode {mode} not handled"    # (8: a half speed back layer,
        layers.append(seg)                                   #  16: a fixed one, $6802)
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


def area_layers(p_rom, area):
    """Layers of an area, back to front: [(mode, columns, loop start, loop width)],
    columns[c][r] = (tile code, attr) or None (mode 4 normal speed, 8 half)."""
    L = lambda a: struct.unpack_from(">I", p_rom, a)[0]
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    desc = L(L(0x80000) + 4 * area)
    cfg = p_rom[desc + 1] & 3
    q = desc + 14
    out = []
    for _ in range(1 if cfg == 0 else 2):
        mode, a = W(q), L(q + 2)
        q += 6
        cols, x = [], 0
        while True:
            count, h, w, blk = W(a), W(a + 2), W(a + 4), L(a + 6)
            assert count != 0xFFFF and h == FLOOR_ROWS
            for _ in range(1 if count == 0 else count):
                for c in range(w):
                    col = [None] * FLOOR_ROWS
                    if blk:
                        n = W(blk)
                        idx = blk + 2 + n * 4
                        for strip in range(FLOOR_ROWS // 2):
                            e = blk + 2 + W(idx + (c * (FLOOR_ROWS // 2) + strip) * 2)
                            for k in range(2):
                                code, attr = W(e + k * 4), W(e + k * 4 + 2)
                                code |= ((attr >> 4) & 0xF) << 16
                                if code:
                                    col[strip * 2 + k] = (code, attr)
                    cols.append(col)
                x += w
            if count == 0:
                out.append((mode, cols, x - w, w))
                break
            a += 10
    return out


def oklab(rgb):
    """sRGB (n x 3, 0-255) -> OKLab x 100 (Bjorn Ottosson 2020). Unlike CIELAB, its hues stay apart
    in the blues: blue and violet 264 and 294 degrees (CIELAB: 306 and 312)."""
    c = np.asarray(rgb, float) / 255.0
    c = np.where(c > 0.04045, ((c + 0.055) / 1.055) ** 2.4, c / 12.92)
    lms = np.cbrt(c @ np.array([[0.4122214708, 0.5363325363, 0.0514459929],
                                [0.2119034982, 0.6806995451, 0.1073969566],
                                [0.0883024619, 0.2817188376, 0.6299787005]]).T)
    return 100 * lms @ np.array([[0.2104542553, 0.7936177850, -0.0040720468],
                                 [1.9779984951, -2.4285922050, 0.4505937099],
                                 [0.0259040371, 0.7827717662, -0.8086757660]]).T


def lab_reduce(colors, wf, ws, k, k_spr, tries=50):
    """Weighted k-means in Lab of the colours (wf: their pixels in the layers, ws: in the sprites),
    the sprites' own k_spr centres, the saturated colours weighed more (PAL_CHROMA, as the stages'
    palettes in 4 planes).  Returns (reps, groups, rep_rgb): per centre its heaviest colour (the
    key), the colours it takes, its colour (their weighted mean)."""
    rgb = np.array(colors, float)
    c = rgb / 255.0
    c = np.where(c > 0.04045, ((c + 0.055) / 1.055) ** 2.4, c / 12.92)
    xyz = c @ np.array([[0.4124, 0.2126, 0.0193], [0.3576, 0.7152, 0.1192], [0.1805, 0.0722, 0.9505]])
    xyz /= np.array([0.9505, 1.0, 1.089])
    f = np.where(xyz > 0.008856, np.cbrt(xyz), 7.787 * xyz + 16 / 116)
    X = np.stack([116 * f[:, 1] - 16, 500 * (f[:, 0] - f[:, 1]), 200 * (f[:, 1] - f[:, 2])], 1)
    if PAL_OKLAB:
        X = pal_space(rgb)
    sal = (1 + (np.hypot(X[:, 1], X[:, 2]) / pal_cref()) ** 2) ** PAL_CHROMA
    wf, ws = np.array(wf, float), np.array(ws, float)
    if ws.sum():
        ws = ws * SPRITE_WEIGHT * max(wf.sum(), 1) / ws.sum()
    wf, ws = wf * sal, ws * sal
    wt = np.maximum(wf + ws, 1e-9)
    rng = np.random.default_rng(1)

    def km(sel, w, n):
        Xs, w_ = X[sel], np.maximum(w[sel], 1e-3 * w[sel].max())
        n = min(n, len(sel))
        cent = [Xs[np.argmax(w_)]]
        for _ in range(n - 1):
            d = np.min(((Xs[:, None] - np.array(cent)[None]) ** 2).sum(2), 1) * w_
            cent.append(Xs[rng.choice(len(Xs), p=d / d.sum())] if d.sum() else Xs[0])
        cent = np.array(cent)
        for _ in range(40):
            lb = np.argmin(((Xs[:, None] - cent[None]) ** 2).sum(2), 1)
            for q in range(len(cent)):
                if (lb == q).any():
                    cent[q] = (Xs[lb == q] * w_[lb == q, None]).sum(0) / w_[lb == q].sum()
        return cent
    fsel, ssel = np.nonzero(wf > 0)[0], np.nonzero(ws > 0)[0]
    best = None
    for _ in range(tries):
        cents = [km(fsel, wf, k - min(k_spr, len(ssel)))] if len(fsel) else []
        if len(ssel):
            cents.append(km(ssel, ws, k - sum(len(x) for x in cents)))
        cent = np.concatenate(cents)
        lb = np.argmin(((X[:, None] - cent[None]) ** 2).sum(2), 1)
        mean = np.array([np.average(X[lb == q], axis=0, weights=wt[lb == q]) if (lb == q).any()
                         else cent[q] for q in range(len(cent))])
        e = (wt * np.sqrt(((X - mean[lb]) ** 2).sum(1))).sum()
        if best is None or e < best[0]:
            best = e, lb
    lb = best[1]
    # each centre: the mean colour, in integers (weights 1-255 in each centre, as the stages'):
    # recipe (per colour: its entry, its weight), for the converter in C (src/conv/conv.c)
    reps, groups, rep_rgb, recipe = [], {}, {}, {}
    for e, q in enumerate(sorted(set(lb))):
        m = np.nonzero(lb == q)[0]
        key = colors[m[np.argmax(wt[m])]]
        reps.append(key)
        groups[key] = [colors[i] for i in m]
        top = wt[m].max()
        w8 = {i: max(1, int(round(255 * wt[i] / top))) for i in m}
        tot = sum(w8.values())
        rep_rgb[key] = tuple((2 * sum(w8[i] * colors[i][c] for i in m) + tot) // (2 * tot) for c in range(3))
        for i in m:
            recipe[colors[i]] = (e + 1, w8[i])
    return reps, groups, rep_rgb, recipe


def build_area0(p_rom, c1, c2, s1, n_planes, max_colors, hud_bg, hud_color, hud_rgb, sprites):
    """Launch area (area 0, before stage 1): its own palette (grey base, blue sky);
    back layer (clouds, half speed) as a floor (map + opaque tiles, as area 1),
    front layer (the base, normal speed) as masked cells drawn over it; the
    sprites [(name, gid, frames)] in that palette with their own tile bank; the
    HUD glyphs in that palette.  Returns (blob, offsets, info)."""
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    pals = area_palettes(p_rom, 0)
    layers = area_layers(p_rom, 0)
    (m0, back, bloop, bloopw), (m1, front, _, _) = layers
    assert m0 == 8 and m1 == 4
    front = [c for c in front if any(c)]          # the base (then empty for ever)
    fix_cols = [(16, 0), (16, 4), (24, 0), (24, 4), (0, 0), (0, 4), (8, 0), (8, 4)]
    def pal_of(gid, idx=0):
        return rom_palette(p_rom, gid, idx)
    def cell_px(cell):
        code, attr = cell
        px = decode_tile_mame(c1, c2, code)
        px = px[:, ::-1] if attr & 1 else px
        px = px[::-1, :] if attr & 2 else px
        return px, [ng_to_rgb(w) for w in pals[attr >> 8]]
    colors = set()
    for cols in (back, front):
        for col in cols:
            for cell in col:
                if cell:
                    px, rgb = cell_px(cell)
                    colors |= {rgb[c] for c in set(px.flatten()) if c}
    spr_frames = []
    for name, gid, frames in sprites:
        fl = [frame_tiles(p_rom, gid, f, pal_of) for f in frames]
        spr_frames.append((name, fl))
        for tiles in fl:
            for x, y, t, pal in tiles:
                code = t if isinstance(t, int) else t[0]
                px = decode_tile_mame(c1, c2, code)
                colors |= {ng_to_rgb(pal[c]) for c in set(px.flatten()) if c}
    fixpal = lambda pal: [W(FIX_PALS + 32 * pal + 2 * i) for i in range(16)]
    for name, tile, pal in ([] if HUD_RASTER else HUD_GLYPHS):   # (HUD_RASTER: the band's own)
        b = s1[tile * 32:tile * 32 + 32]
        pw = fixpal(pal)
        colors |= {ng_to_rgb(pw[(b[base + y] >> sh) & 15]) for y in range(8)
                   for base, sh in fix_cols if (b[base + y] >> sh) & 15}
    colors = sorted(colors)
    groups, reps, rep_rgb, a0_recipe = {c: [c] for c in colors}, list(colors), {}, {}
    if max_colors <= 15 and len(colors) > max_colors:
        # few colours: weighted k-means in Lab as the stages' (their pixels: the layers' cells
        # as they are on the map, the sprites' frames on average, half the layers' in all)
        wl, wsp = dict.fromkeys(colors, 0.0), dict.fromkeys(colors, 0.0)
        for cols in (back, front):
            for col in cols:
                for cell in col:
                    if cell:
                        px, rgb = cell_px(cell)
                        for c, n in enumerate(np.bincount(px.ravel(), minlength=16)):
                            if c and n:
                                wl[rgb[c]] += n
        for name, fl in spr_frames:
            for tiles in fl:
                for x, y, t, pal in tiles:
                    code = t if isinstance(t, int) else t[0]
                    px = decode_tile_mame(c1, c2, code)
                    for c, n in enumerate(np.bincount(px.ravel(), minlength=16)):
                        if c and n:
                            wsp[ng_to_rgb(pal[c])] += n / len(fl)
        reps, groups, rep_rgb, a0_recipe = lab_reduce(colors, [wl[c] for c in colors],
                                                      [wsp[c] for c in colors], max_colors, PAL_A0_SPRITES)
    while len(reps) > max_colors:
        arr = np.array(reps, float)
        d = ((arr[:, None, :] - arr[None, :, :]) ** 2).sum(-1)
        np.fill_diagonal(d, 1e18)
        i, j = np.unravel_index(np.argmin(d), d.shape)
        groups[reps[i]] += groups.pop(reps[j])
        reps.pop(j)
    index = {c: k + 1 for k, rep in enumerate(reps) for c in groups[rep]}
    rgb256 = [(0, 0, 0)] * 256
    for k, rep in enumerate(reps):
        rgb256[k + 1] = rep_rgb.get(rep) or tuple(int(v) for v in np.array(groups[rep], float).mean(0))
    rgb256[hud_color], rgb256[hud_bg] = hud_rgb
    def plane_words(idx16):
        return b"".join(struct.pack(">H", sum(1 << (15 - x) for x in range(16) if (idx16[x] >> pl) & 1))
                        for pl in range(n_planes))
    # back layer: floor map (column-major tile index words) and opaque tiles
    ftiles, fmap, fdata = {}, [], bytearray()
    for col in back:
        for cell in col:
            if cell:
                px, rgb = cell_px(cell)
                idx = np.array([[index[rgb[c]] if c else 0 for c in row] for row in px], np.uint8)
            else:
                idx = np.zeros((16, 16), np.uint8)
            key = idx.tobytes()
            if key not in ftiles:
                ftiles[key] = len(ftiles)
                for row in idx:
                    fdata += plane_words(row)
            fmap.append(ftiles[key])
    # front layer: map of masked cells (bank index + 1, 0 empty), column-major
    bank, bmap, bkeys = bytearray(), [], {}
    def add_masked(px, lut):
        key = (px.tobytes(), tuple(lut))
        if key not in bkeys:
            bkeys[key] = len(bkeys)
            for row in px:
                bank.extend(plane_words([lut[c] for c in row]))
                bank.extend(struct.pack(">H", sum(1 << (15 - x) for x in range(16) if row[x])))
        return bkeys[key]
    for col in front:
        for cell in col:
            if cell:
                px, rgb = cell_px(cell)
                bmap.append(add_masked(px, [0] + [index[rgb[c]] if rgb[c] in index else 0
                                                  for c in range(1, 16)]) + 1)
            else:
                bmap.append(0)
    # sprites: sets in the usual format over the same bank
    sets = {}
    for name, fl in spr_frames:
        table, body = bytearray(), bytearray()
        for tiles in fl:
            table += struct.pack(">H", 2 * len(fl) + len(body))
            for x, y, t, pal in tiles:
                code, hf, vf = (t, 0, 0) if isinstance(t, int) else t
                px = decode_tile_mame(c1, c2, code)
                px = px[:, ::-1] if hf else px
                px = px[::-1, :] if vf else px
                lut = [0] + [index.get(ng_to_rgb(pal[c]), 0) for c in range(1, 16)]
                body += struct.pack(">hhH", x, y, add_masked(px, lut))
            body += struct.pack(">h", 0x7FFF)
        sets[name] = table + body
    hud = bytearray()
    for name, tile, pal in ([] if HUD_RASTER else HUD_GLYPHS):
        b = s1[tile * 32:tile * 32 + 32]
        pw = fixpal(pal)
        for y in range(8):
            idx = [index[ng_to_rgb(pw[c])] if c else hud_bg
                   for c in ((b[base + y] >> sh) & 15 for base, sh in fix_cols)]
            hud += bytes(sum(((v >> pl) & 1) << (7 - x) for x, v in enumerate(idx))
                         for pl in range(n_planes))
    if HUD_RASTER:                      # (the band's own palette)
        hud = bytearray(hud_raster(p_rom, s1, n_planes)[0])
    # the clouds repeat every 32 columns and 16 rows, the size of the floor rings
    # (launch_fill: a ring built once); in it (c, r) is (c + 16, r + 8)
    assert all(back[c][r] == back[c % 32][r % 16] == back[(c + 16) % 64][(r + 8) % 32]
               for c in range(len(back)) for r in range(32)) and len(back) == 64
    # the base as pairs of cells (c, c + 1), shifted at the launch (base_build): map
    # word 0: transparent, else index + 1 of an opaque pair, $8000 + index of a masked one
    tile_kind = [0]                     # per tile: 0 transparent, 1 opaque, 2 masked
    for k in range(len(bkeys)):
        ms = {struct.unpack_from(">H", bank, k * 16 * 2 * (n_planes + 1) + r * 2 * (n_planes + 1)
                                 + 2 * n_planes)[0] for r in range(16)}
        tile_kind.append(0 if ms == {0} else 1 if ms == {0xFFFF} else 2)
    pairs, pmap = ({}, {}), []          # opaque, masked: (tile, tile) -> index
    cell = lambda c, r: bmap[c * 32 + r % 32] if c < len(front) and tile_kind[bmap[c * 32 + r % 32]] else 0
    assert len(front[0]) == 32
    for c in range(len(front)):
        for r in range(32):
            a, b = cell(c, r), cell(c + 1, r)
            if not a and not b:
                pmap.append(0)
            elif tile_kind[a] == tile_kind[b] == 1:
                pmap.append(pairs[0].setdefault((a, b), len(pairs[0])) + 1)
            else:
                pmap.append(0x8000 | pairs[1].setdefault((a, b), len(pairs[1])))
    pair_data = b"".join(struct.pack(">HH", *p) for k in (0, 1) for p in pairs[k])
    def base_seen(pos):                 # the pairs on the screen at a scroll position
        y = NG_FLOOR_Y0 + Y_CROP - (pos + 1) // 2
        return [pmap[c * 32 + r % 32] if c < len(front) else 0 for c in range(pos // 16, pos // 16 + 20)
                for r in range(y // 16, (y + PLAY_H - 1) // 16 + 1)]
    opaque = next(p for p in range(4096) if not all(0 < w < 0x8000 for w in base_seen(p))) - 1
    base_end = next(p for p in range(4096) if not any(base_seen(p))) + 1
    blob, offs = bytearray(), {}
    parts = [("PAL", videl_palette(rgb256)), ("FMAP", struct.pack(f">{len(fmap)}H", *fmap)),
             ("FTILES", fdata), ("BMAP", struct.pack(f">{len(pmap)}H", *pmap)), ("PAIRS", pair_data),
             ("BANK", bank), ("HUD", hud)] + [(f"S_{n}", d) for n, d in sets.items()]
    for name, part in parts:
        while len(blob) % 4:
            blob.append(0)
        offs[name] = len(blob)
        blob += part
    info = dict(recipe=[a0_recipe[c] for c in colors] if a0_recipe else [],
                cols=len(back), loop=bloop, loopw=bloopw, bcols=len(front), npairs=len(pairs[0]),
                nmasked=len(pairs[1]), opaque=opaque, base_end=base_end,
                frames={n: len(fl) for n, fl in spr_frames})
    print(f"Launch area: {len(colors)} colours -> {len(reps)}, back {len(back)} columns "
          f"({len(ftiles)} tiles), base {len(front)} columns, {len(pairs[0])} + {len(pairs[1])} pairs "
          f"(opaque to {opaque}, end {base_end}), bank {len(bkeys)} tiles, {len(blob)} bytes")
    return bytes(blob), offs, info


# Types spawned by the scripts (opcode $2F), per stage: measured in MAME with the
# player firing (stages 4, 5: their last bosses were not reached or killed, their
# later spawns are unknown)
SPAWNED_TYPES = {2: (0x62, 0x63, 0x3C, 0x6D), 3: (0x1A, 0x3F, 0x47, 0x45), 4: (0x4A, 0x10),
                 5: (0x05, 0x3C, 0x6D, 0x1A, 0x47, 0x45),
                 6: (0x3F, 0x10, 0x71, 0x5C, 0x45, 0x6F, 0x70, 0x2A, 0x65, 0x06, 0x05, 0x69, 0x1D)}     # ($63: see docs/analysis.md, path holds)
# the types spawned by the death paths (opcode $30: the path run at the kill, $CE74),
# not in the lists above (a walk of those paths): the crab ($41) leaves $42, which
# leaves $25; with 6 planes and more (DEATH_DECOR), the crater of the turret ($24 ->
# $3F), a decor left out of the 4-plane mode (its palette, its drawing time)
DEATH_TYPES = {2: (0x42, 0x25), 5: (0x42,)}
DEATH_DECOR = {1: (0x3F,), 4: (0x3F,)}
DEATH_DECOR_ON = False              # (main_render: 6 planes and more)


# Enemy shot types of each stage (definition table $2000C, opcode 6 and animation
# $F5): those with a graphic of their own, measured in MAME (shot pool a6+$4CFE,
# +$1C written by the kind 8 spawn $EB80; kinds 4, $C, $10 seen on screen)
SHOT_TYPES = {1: (5,), 2: (3, 4), 3: (10,), 4: (11, 15, 16, 17), 5: (4, 5),
              6: (11, 17, 18, 21, 26)}


def shot_graphic(p_rom, t):
    """Graphic of the shot type t (high byte of the word before its animation)."""
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    a = struct.unpack_from(">I", p_rom, 0x2000C)[0] + 2 * t
    d = a + W(a) + 2
    return W(d + 12 + W(d + 12)) >> 8


def stage_types(p_rom, stage):
    """Object types of a stage, in kind order: stage 1 keeps its hand-made list
    (KIND_TYPES); the others: the record types, the types of their $FF records
    (ring members, gate wall and fan, capsule and item), the items, then the
    types their parts spawn by records ($2F), found by running their paths."""
    if stage == 1:
        return list(KIND_TYPES) + list(DEATH_DECOR[1] if DEATH_DECOR_ON else ())
    import vp_waves
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    _, _, recs = vp_waves.stage_records(p_rom, stage)
    types = []

    def add(t):
        if t not in types and t != 0xFF:
            types.append(t)
    for r in recs:
        if r["type"] != 0xFF:
            add(r["type"])
            continue
        a = r["script"]
        k = W(a)
        if k == 4:
            add(W(a + 2))
            add(W(a + 10))
        elif k == 8:
            add(W(a + 2))
            add(p_rom[a + 5])
        elif k == 0:
            for i in range(W(a + 2)):
                add(p_rom[a + 10 + 2 * i + 1])
    for t in (0x01, 0x02, 0x3E):
        add(t)
    # the types the scripts spawn (opcode $2F records): measured in MAME (write of
    # +$40 by the record spawn $E0F6, whole stage); the static walk of the paths
    # (vp_paths.path_records) misses the code after a hold reached by a path
    # pointer set from outside, and finds branches never taken (stage 2: the crab
    # leads to $42 then $25, the boss of stage 3): it is only printed as a hint
    for t in SPAWNED_TYPES.get(stage, ()):
        add(t)
    for t in DEATH_TYPES.get(stage, ()) + (DEATH_DECOR.get(stage, ()) if DEATH_DECOR_ON else ()):
        add(t)
    import vp_paths
    todo = [(r["type"], r["param"]) for r in recs if r["type"] != 0xFF]
    done, hint = set(), []
    while todo:
        tp = todo.pop(0)
        if tp in done:
            continue
        done.add(tp)
        for sc in type_parts(p_rom, tp[0]):
            pc = vp_paths.script_path(p_rom, sc, tp[1])
            for prm, typ, _ in (vp_paths.path_records(p_rom, pc) if pc else ()):
                if typ != 0xFF:
                    if typ not in types and typ not in hint:
                        hint.append(typ)
                    todo.append((typ, prm))
    if hint:
        print(f"Stage {stage}: spawned types found by the path walk, not in SPAWNED_TYPES: "
              + " ".join(f"{t:#04x}" for t in hint))
    return types


def kind_parts(p_rom, types=None):
    """(parts, first part per type): parts chained by 'next' (-1 = last)."""
    parts, first = [], {}
    for typ in (KIND_TYPES if types is None else types):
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


# Stage data files (STGn.DAT, loaded at the start of the data buffer; VP.DAT, the
# common data, after the largest of them): a header of longs (offsets from the
# file's start), then the parts at fixed offsets (palette, the common sprite sets,
# the HUD glyphs: the same sizes in every stage), then the rest.
STG_HDR = ["MAGIC", "FLOOR_TILES", "FLOOR_MAP", "FLOOR_COLS", "FLOOR_LOOP", "FLOOR_LOOPW",
           "WAVES", "NWAVES", "WAVE_LAST", "NKINDS", "ITEM_BOMB", "ITEM_OPT", "BOSS_KIND",
           "NBANK", "STAGE", "AREA", "NRESTARTS", "NWALL_POSTS", "COPY", "RELOC", "NRELOC",
           "COUNTED", "FLOOR_ANIM", "FLOOR_ASTEP", "FLOOR_AMASK", "FLOOR_APM", "DECOR",
           "NDECOR", "SHOTS", "SECW", "NSECW", "FLOOR_HALF", "FRONT", "FLOOR_STATIC",
           "END_PLANET", "END_SHIP", "NSEC", "SECTAB", "FRONT_OVER", "SHOTBOX"]
STG_HDR_SIZE = 4 * 48
DATA_VERSION = 5                # to change with the contents of the data files: the players' are made again
LZB_MARGIN = 4096               # decompression in place: bytes after the data (any compressor)
SET_PARTS = 0x7FFE              # first word of a compound frame (instead of a command list)
# tables copied into the program at a stage's load (src/vp.s stage_load), in this order
STG_COPY = ["kind_table", "type_kind", "restart_table", "gate_table", "wall_posts",
            "floor_limit_list", "hud_glyphs", "overlay_glyphs"]
END_STAGE = 8                       # the ending ($3EE2): stage and area 8
KMEANS_TRIES = {1: 100, 3: 100, 5: 100}     # palette: starts tried per stage (the others: one, seen to be
                                            # better there)
SPRITE_WEIGHT = 0.5                 # sprite colours against the floor ones (palette k-means)
# 15 colours or fewer (the 4-plane mode). Weighed by their pixels only, the rare bright colours lost
# their centres (stage 1: the ship's blue went purple, red cores orange; study 2026-11-29): the
# ship's and the shots' colours (PAL_FIXED_SETS) get PAL_FIXED centres of their own, the same in
# every stage (their colours weighed x (1 + (C/40)^2), C: chroma in Lab), the other sprites
# PAL_FEW_SPRITES, the floor the rest, their saturated colours weighed x (1 + (C/40)^2)^PAL_CHROMA
# (stage 1's green stripes). The launch area (lab_reduce): PAL_A0_SPRITES for its sprites.
PAL_FIXED_SETS = ("SHIP", "SHOT", "ESHOT")
PAL_FIXED = int(os.environ.get("VP_PAL_FIXED", 3))         # (VP_PAL_*: study)
PAL_FEW_SPRITES = int(os.environ.get("VP_PAL_FEW", 2))
PAL_A0_SPRITES = 5
PAL_CHROMA = float(os.environ.get("VP_PAL_CHROMA", 0.5))
# Colour space of the 15-colour palettes: OKLab (x 100). In CIELAB the blues and violets have nearly
# one hue: their k-means centres went violet (stage 1's blue stripes and robots, stage 3's blue pit and
# worms; study 2026-11-29). OKLab's chroma is about a quarter of CIELAB's: the chroma weights' scale
# PAL_OK_CREF instead of 40.
PAL_OKLAB = int(os.environ.get("VP_PAL_OKLAB", 2))     # 0: CIELAB, 1: OKLab, 2: CIELAB + PAL_OK_MIX x OKLab's a, b
PAL_OK_CREF = float(os.environ.get("VP_PAL_OK_CREF", 10))
PAL_OK_MIX = float(os.environ.get("VP_PAL_OK_MIX", 4))


def pal_cref():
    return PAL_OK_CREF if PAL_OKLAB == 1 else 40


def pal_space(rgb):
    """The 15-colour palettes' colour space (PAL_OKLAB); columns 1, 2: the chroma's (pal_cref)."""
    if PAL_OKLAB == 1:
        return oklab(rgb)
    if PAL_OKLAB == 2:
        return np.hstack([srgb_lab(rgb), PAL_OK_MIX * oklab(rgb)[:, 1:]])
    return srgb_lab(rgb)
# Palettes per section of a stage (4 planes, study 2026-11-29). The floor is built cell by cell in
# the ring buffers as it comes into view, so the palette changes at a scroll position (src/vp.s
# sec_check) and the floor seen both before and after it (its zone: the view there, with the
# lateral camera's reach either side) keeps to the entries the two palettes share. Entries:
# PAL_FIXED (ship, shots), PAL_CONST for the whole stage (the sprites and the tile bank use only
# these: one bank), the others per section (the floor), PAL_TIES of them kept across each switch.
PAL_SECTIONS = int(os.environ.get("VP_PAL_SECTIONS", 1))    # at most, per stage (1: one palette; study: 4)
PAL_CONST = int(os.environ.get("VP_PAL_CONST", 5))
PAL_TIES = int(os.environ.get("VP_PAL_TIES", 2))
PAL_SEC_TRIES = 12                  # starts of the joint k-means
SEC_LAT = 64                        # px: the lateral camera's reach (|a6+$A1C| / 16 < 56)
SEC_MIN = 24                        # columns: the shortest body of a section (between its zones)
SEC_STEP = 8                        # columns: the switch points tried
SEC_GAIN = 0.03                     # one section more: a score at least this much smaller
SEC_LIFE = 640                      # px of scrolling: how long an object stays (its sets' section)
SEC_STAGGER = 240                   # px of scrolling between two entries' changes (a column, seen
                                    # over ~480 px, loses 2 entries at most)
SEC_VIEW = 352                      # px: column c is seen while the screen's x is in (16c - SEC_VIEW,
                                    # 16c + 16) (+ the cell built from the next column)
STAGES = ([int(x) for x in os.environ["VP_STAGES"].split(",")] if os.environ.get("VP_STAGES")  # (study)
          else [1, 2, 3, 4, 5, 6, 8])          # stages built (the others: not handled yet)


def srgb_lab(rgb):
    """sRGB (n x 3, 0-255) -> CIELAB."""
    c = np.asarray(rgb, float) / 255.0
    c = np.where(c > 0.04045, ((c + 0.055) / 1.055) ** 2.4, c / 12.92)
    xyz = c @ np.array([[0.4124, 0.2126, 0.0193], [0.3576, 0.7152, 0.1192], [0.1805, 0.0722, 0.9505]])
    xyz /= np.array([0.9505, 1.0, 1.089])
    f = np.where(xyz > 0.008856, np.cbrt(xyz), 7.787 * xyz + 16 / 116)
    return np.stack([116 * f[:, 1] - 16, 500 * (f[:, 0] - f[:, 1]), 200 * (f[:, 1] - f[:, 2])], 1)


def sec_zone(s, span=0):
    """The floor columns [lo, hi] seen while palette entries change, from floor x s - span / 2 to
    s + span / 2 (px at screen column 0, without the lateral camera, SEC_VIEW, SEC_LAT)."""
    return int(s - span / 2 - 16 - SEC_LAT) // 16, int(s + span / 2 + SEC_VIEW + SEC_LAT) // 16


def wkm_err(X, w, k, iters=12):
    """Total error (Lab distance x weight) of the colours of weight w > 0 with k centres (weighted
    k-means from the heaviest colour, then the farthest)."""
    sel = np.nonzero(w > 0)[0]
    if len(sel) <= k:
        return 0.0
    Xs, ws = X[sel], w[sel]
    cent = [Xs[np.argmax(ws)]]
    d = ((Xs - cent[0]) ** 2).sum(1)
    for _ in range(k - 1):
        cent.append(Xs[np.argmax(d * ws)])
        d = np.minimum(d, ((Xs - cent[-1]) ** 2).sum(1))
    cent = np.array(cent)
    for _ in range(iters):
        lb = ((Xs[:, None] - cent[None]) ** 2).sum(2).argmin(1)
        for q in range(k):
            m = lb == q
            if m.any():
                cent[q] = (Xs[m] * ws[m, None]).sum(0) / ws[m].sum()
    return float((np.sqrt(((Xs[:, None] - cent[None]) ** 2).sum(2).min(1)) * ws).sum())


def plan_sections(X, colw, loop_col, nsec, k_body, k_zone, span=0):
    """Switch points (floor x, px) cutting the floor (colw: weight per column and colour) into nsec
    sections with the least error (each body with k_body centres, each zone with k_zone; the loop
    in the last body); None if the floor is too short."""
    ncols = len(colw)
    cum = np.vstack([np.zeros(colw.shape[1]), np.cumsum(colw, 0)])
    cands = []
    for c in range(0, ncols, SEC_STEP):
        lo, hi = sec_zone(16 * c, span)
        if lo >= SEC_MIN and hi < loop_col:
            cands.append((16 * c, lo, hi))
    zc = [wkm_err(X, cum[hi + 1] - cum[lo], k_zone) for _, lo, hi in cands]
    bc = {}

    def body(a, b):                     # columns [a, b)
        if (a, b) not in bc:
            bc[a, b] = wkm_err(X, cum[b] - cum[a], k_body) if b - a >= SEC_MIN else None
        return bc[a, b]
    inf = float("inf")
    f = [[inf] * len(cands) for _ in range(nsec)]      # f[n][j]: up to switch j (n switches)
    back = [[None] * len(cands) for _ in range(nsec)]
    for j, (_, lo, _) in enumerate(cands):
        b = body(0, lo)
        if b is not None:
            f[1][j] = b + zc[j]
    for n in range(2, nsec):
        for j, (_, lo, _) in enumerate(cands):
            for i in range(j):
                b = body(cands[i][2] + 1, lo) if f[n - 1][i] < inf else None
                if b is not None and f[n - 1][i] + b + zc[j] < f[n][j]:
                    f[n][j], back[n][j] = f[n - 1][i] + b + zc[j], i
    best = None
    for j, (_, _, hi) in enumerate(cands):
        b = body(hi + 1, ncols) if f[nsec - 1][j] < inf else None
        if b is not None and (best is None or f[nsec - 1][j] + b < best[0]):
            best = f[nsec - 1][j] + b, j
    if best is None:
        return None
    js, n, j = [], nsec - 1, best[1]
    while j is not None:
        js.append(j)
        j, n = back[n][j], n - 1
    return [cands[j][0] for j in reversed(js)]


def stage_palettes(X, pts, fixed, fix_rgb, spr, colw, plan, K, C, T, tries, rng, init=None):
    """Palettes along a stage (K entries): the fixed ones (Lab fixed, RGB fix_rgb), C for the whole
    stage, the others per section (sections between the switch centres plan, floor x px), T of them
    kept across each switch, the others changed one by one SEC_STAGGER px apart (in an order
    searched). A floor column (colw: weight per column and colour) or a sprite set (spr: weight,
    share of the score, the floor x windows where it is seen or None: anywhere) uses the fixed and
    constant entries and those that keep one colour while it can be seen. Joint weighted k-means
    (Lab), the first start from init (the stage's one palette, Lab, no fixed entries: the constant
    ones those the sets seen anywhere use most). -> (score, [(floor x, K RGB)] from the start then
    at each change, entry (0-based) per colour: per sprite group, per column)."""
    F, n, ns, ncol = len(fixed), len(plan) + 1, len(spr), len(colw)
    V = K - F - C

    def sw(vid, order, z, j):           # floor x where slot j changes at switch z
        o = order[z]
        return plan[z] + (o.index(j) - (len(o) - 1) / 2) * SEC_STAGGER if j in o else plan[z]

    def var_at(vid, order, j, x):
        return vid[sum(1 for z in range(n - 1) if sw(vid, order, z, j) <= x)][F + C + j]

    def allowed(vid, order, wins):
        out = [(e, e) for e in range(F + C)]
        if wins is None:
            return out
        for j in range(V):
            vs = {var_at(vid, order, j, x) for a, b in wins for x in (a, b)}
            if len(vs) == 1:
                out.append((F + C + j, vs.pop()))
        return out

    def groups(vid, order):
        cols = {}
        for c in range(ncol):
            key = tuple(allowed(vid, order, [(16 * c - SEC_VIEW - SEC_LAT, 16 * c + 16 + SEC_LAT)]))
            cols.setdefault(key, []).append(c)
        g = [(w, allowed(vid, order, wins)) for w, _, wins in spr]
        g += [(colw[cs].sum(0), list(key)) for key, cs in cols.items()]
        col_g = [0] * ncol
        for q, cs in enumerate(cols.values()):
            for c in cs:
                col_g[c] = ns + q
        return [(w, np.array([v for _, v in al]), np.array([e for e, _ in al])) for w, al in g], col_g

    def assign(cent, g):
        return [((X[:, None] - cent[vs][None]) ** 2).sum(2).argmin(1) for _, vs, _ in g]

    def lloyd(cent, g, iters=30):
        for _ in range(iters):
            acc, wacc = np.zeros_like(cent), np.zeros(len(cent))
            for (w, vs, _), a in zip(g, assign(cent, g)):
                np.add.at(acc, vs[a], X * w[:, None])
                np.add.at(wacc, vs[a], w)
            m = wacc > 0
            m[:F] = False
            cent[m] = acc[m] / wacc[m, None]
        return cent

    def score(cent, g, show=False):
        e = [np.sqrt(((X - cent[vs][a]) ** 2).sum(1)) for (_, vs, _), a in zip(g, assign(cent, g))]
        wfl = sum(w.sum() for w, _, _ in g[ns:])
        ef = sum((w * ei).sum() for (w, _, _), ei in zip(g[ns:], e[ns:])) / max(wfl, 1e-9)
        es = np.array([(p * e[q]).sum() / p.sum() for q, (_, p, _) in enumerate(spr) if p.sum()])
        worst = np.sort(es)[-max(1, len(es) // 8):].mean()
        if show:
            print(f"  floor {ef:.2f} sets {es.mean():.2f} worst {worst:.2f}; column groups {len(g) - ns}")
        return 2 * ef + es.mean() + worst

    def kmpp(w, k, base):
        sel = np.nonzero(w > 0)[0]
        cs = []
        for _ in range(k):
            ref = np.array(list(base) + cs)
            p = ((X[sel][:, None] - ref[None]) ** 2).sum(2).min(1) * w[sel]
            cs.append(X[sel[rng.choice(len(sel), p=p / p.sum())]] if p.sum() > 0 else X[sel[0]])
        return cs
    edges = [0] + [int(x) // 16 for x in plan] + [ncol]
    bodies = [colw[edges[k]:edges[k + 1]].sum(0) for k in range(n)]
    wglob = sum(w for w, _, wins in spr if wins is None) + colw.sum(0)
    best = None
    for t in range(tries):
        if t == 0 and init is not None:
            ini = np.array(init)
            allc = np.concatenate([np.array(fixed).reshape(-1, 3), ini])
            near = ((X[:, None] - allc[None]) ** 2).sum(2).argmin(1)
            wg = sum(w for w, _, wins in spr if wins is None)
            use = np.array([wg[near == F + i].sum() for i in range(len(ini))])
            o = list(np.argsort(-use))
            cent = list(fixed) + [ini[i] for i in o[:C]]
            vid = []
            for q in range(n):
                vid.append(list(range(F + C)) + list(range(len(cent), len(cent) + V)))
                cent += [ini[i] for i in o[C:C + V]]
        else:
            cent = list(fixed) + kmpp(wglob, C, list(fixed))
            vid = []
            for w in bodies:
                vid.append(list(range(F + C)) + list(range(len(cent), len(cent) + V)))
                cent += kmpp(w, V, cent[:F + C])
        cent = np.array(cent)
        order = [list(range(V)) for _ in range(n - 1)]
        cent = lloyd(cent, groups(vid, order)[0])
        for z in range(n - 1):          # section z + 1's entries in the order of z's closest
            a, b = vid[z][F + C:], vid[z + 1][F + C:]
            D = ((cent[a][:, None] - cent[b][None]) ** 2).sum(2)
            match, ua, ub = [], set(), set()
            for d, i, j in sorted((D[i, j], i, j) for i in range(V) for j in range(V)):
                if i not in ua and j not in ub:
                    ua.add(i)
                    ub.add(j)
                    match.append((d, i, j))
            for d, i, j in match:
                vid[z + 1][F + C + i] = b[j]
            for d, i, j in match[:T]:   # (the closest: one colour for both, no change)
                cent[a[i]] = (cent[a[i]] + cent[b[j]]) / 2
                vid[z + 1][F + C + i] = a[i]
            order[z] = [i for _, i, _ in match[T:]]
        cent = lloyd(cent, groups(vid, order)[0])
        sc = score(cent, groups(vid, order)[0])
        for z in range(n - 1):          # the order of the changes: swaps while better
            o = order[z]
            for i in range(len(o)):
                for i2 in range(i + 1, len(o)):
                    o[i], o[i2] = o[i2], o[i]
                    s2 = score(cent, groups(vid, order)[0])
                    if s2 < sc - 1e-9:
                        sc = s2
                    else:
                        o[i], o[i2] = o[i2], o[i]
        cent = lloyd(cent, groups(vid, order)[0])
        sc = score(cent, groups(vid, order)[0])
        if best is None or sc < best[0]:
            best = sc, cent.copy(), [list(v) for v in vid], [list(o) for o in order]
    sc, cent, vid, order = best
    g, col_g = groups(vid, order)
    if os.environ.get("VP_SECDBG"):
        score(cent, g, True)
    acc, wacc = np.zeros((len(cent), 3)), np.zeros(len(cent))
    for (w, vs, _), a in zip(g, assign(cent, g)):
        np.add.at(acc, vs[a], pts * w[:, None])
        np.add.at(wacc, vs[a], w)
    rgbv = [fix_rgb[v] if v < F else tuple(int(round(c)) for c in acc[v] / wacc[v]) if wacc[v] > 0
            else (0, 0, 0) for v in range(len(cent))]
    labv = srgb_lab(rgbv)               # (each colour to the closest final entry)
    maps = [es[((X[:, None] - labv[vs][None]) ** 2).sum(2).argmin(1)] for _, vs, es in g]
    xs = sorted({sw(vid, order, z, j) for z in range(n - 1) for j in order[z]})
    events = [(x, [rgbv[vid[0][e]] for e in range(F + C)]
               + [rgbv[var_at(vid, order, j, x)] for j in range(V)]) for x in [-(1 << 26)] + xs]
    return sc, events, maps[:ns], [maps[q] for q in col_g]


def main_render():
    """The game's data: VP.DAT (common: title, launch, game over, the original's
    scripts and tables) and STGn.DAT per stage (palette, tile bank, floor, kinds,
    waves and tables), constants in build/data/vp.i, the stage-independent
    tables in vpkinds.i, the VM self-test (stage 1) in vmt.i."""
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
    s1_data = open(S1_ROM, "rb").read()
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import vp_waves
    import vp_paths
    import vp_camera
    p_rom = vp_waves.load_prom()
    # non-zero indices available to the game; the top two belong to the HUD band
    max_colors = (1 << n_planes) - 1 - HUD_RESERVED
    hud_color = max_colors + 2
    hud_bg = max_colors + 1
    tile_row_bytes = (n_planes + 1) * 2  # planes + mask, all words
    tile_bytes = tile_row_bytes * 16
    # Object graphics from the P-ROM tables: frames relative to their anchor,
    # each set with its own palette (see docs/analysis.md, "Object graphics")
    SPRITE_SETS = [                 # name, graphic id, frames (0-based)
        ("SHIP", 0x01, range(15)),      # tilt: 0-2 / 12-14 full, 6-8 level (engine cycle)
        ("SHOT", 0x05, range(46)),      # 0-1 in flight, 2-7 impact, charge glow and shots
        ("EXPL", 0x4E, range(12)),      # small explosion
        ("ESHOT", ESHOT_GID, range(rom_frame_count(p_rom, ESHOT_GID))),  # enemy shot
        ("BOMB1", 0x58, range(rom_frame_count(p_rom, 0x58))),   # bomb W: explosion
        ("BOMB2", 0x59, range(16)),     # bomb F: fire link (3 flames)
        ("MISSILE", 0x43, range(51)),   # bomb H: missile (+ 51 flipped frames)
        ("BLAST", 0x07, range(11)),     # bomb H: blast
        ("OPTION", 0x41, range(12)),    # option satellite
        ("FLYIN", 0x5E, range(rom_frame_count(p_rom, 0x5E))),   # fly-in shadow ($8BCA)
        ("SHIELD", 0x40, range(8)),     # shield
    ]
    global DEATH_DECOR_ON
    DEATH_DECOR_ON = DEBRIS = n_planes >= 6     # the debris of the objects ($E860, src/vp.s)
    if DEBRIS:                      # the graphics of their animations (table $20008)
        SPRITE_SETS += [("EXPL37", 0x37, range(rom_frame_count(p_rom, 0x37))),
                        ("EXPL21", 0x21, range(rom_frame_count(p_rom, 0x21))),
                        ("EXPL4D", 0x4D, range(rom_frame_count(p_rom, 0x4D)))]
    FLIPPED = {"MISSILE"}           # sets followed by their frames flipped horizontally
    pal_cache = {}

    def pal_of(gid, idx=0):
        if (gid, idx) not in pal_cache:
            pal_cache[gid, idx] = rom_palette(p_rom, gid, idx)
        return pal_cache[gid, idx]
    common_sets = {}
    for name, gid, frames in SPRITE_SETS:
        fl = [frame_tiles(p_rom, gid, f, pal_of) for f in frames]
        if name in FLIPPED:             # tile code (code, hflip): x mirrored around the anchor
            fl += [[(FLIP_OFS - x, y, flip_tile(t, 1, 0), pal) for x, y, t, pal in tiles] for tiles in fl]
        compound = struct.unpack_from(">I", p_rom, struct.unpack_from(">I", p_rom, 0x40000)[0]
                                      + s8b(gid) * 4)[0] >> 24 == 4
        common_sets[name] = (f"graphic {gid:#04x}", fl,
                             (0, 0) if compound else rom_graphic(p_rom, gid, frames[0])[3])
    fix_cols = [(16, 0), (16, 4), (24, 0), (24, 4), (0, 0), (0, 4), (8, 0), (8, 4)]

    def build_stage(stage):
        """One stage's file: (raw bytes, header {name: value}, fixed offsets
        {name: offset}, info for the program's constants and the self-test)."""
        area = stage
        print(f"--- Stage {stage} (area {area}) ---")
        floor_cols, floor_loop, floor_loopw = area_floor(p_rom, area)
        # a half speed back layer (mode 8, area 6): the floor is that layer, the front
        # layer (normal speed) masked cells drawn over it (FRONT map), as area 0
        floor_half = area_layers(p_rom, area)[0][0] == 8
        floor_pals = area_palettes(p_rom, area)
        if stage == END_STAGE:          # the ending ($4220): + palettes $11 (250-254)
            floor_pals.update(area_palettes(p_rom, 0x10))
        floor_static = area_layers(p_rom, area)[0][0] == 16
        # two layers at the normal speed, the second over the sprites (config 2, $63DC: its
        # sprites from $EB, after the objects': the statues of stage 2): the floor is both,
        # the second one drawn again over the objects (FRONT map, FRONT_OVER)
        front_over = (not floor_half and not floor_static
                      and p_rom[struct.unpack_from(">I", p_rom, struct.unpack_from(">I", p_rom, 0x80000)[0]
                                                   + 4 * area)[0] + 1] & 3 == 2)
        used_pals = sorted({t[1] >> 8 for col in floor_cols for cell in col for t in cell if t})
        print(f"Floor: {len(floor_cols)} columns (loop from {floor_loop}, "
              f"{floor_loopw} wide), palettes {used_pals}")
        sets = dict(common_sets)
        if stage == END_STAGE:          # the ending's planet and ship ($9398, $9404)
            for name, g in (("E_PLANET", 0xD3), ("E_SHIP", 0x01)):
                sets[name] = (f"ending graphic {g:#04x}",
                              [frame_tiles(p_rom, g, f, pal_of) for f in range(rom_frame_count(p_rom, g))],
                              (0, 0))
        # Enemy kinds: every frame of the graphic (set index = frame - 1); the
        # objects run the original scripts at runtime (src/pathvm.i)
        types = stage_types(p_rom, stage)
        parts, first_part = kind_parts(p_rom, types)
        dual = vp_waves.dual_lists(p_rom, stage)
        sec_waves = []
        if dual is None:
            waves, gates = stage_waves(p_rom, stage, first_part)
        else:                           # A list (the same in every section), B lists
            assert all([(r["pos"], r["type"], r["param"], r["u"], r["v"]) for r in a]
                       == [(r["pos"], r["type"], r["param"], r["u"], r["v"]) for r in dual[0][0]]
                       for a, _ in dual), "A lists differ"
            waves, gates = stage_waves(p_rom, stage, first_part, dual[0][0])
            for _, b in dual:
                sec_waves.append(stage_waves(p_rom, stage, first_part, b, 0, gates)[0])
            print(f"Sections: {len(dual)}, B lists of " + ", ".join(str(len(w)) for w in sec_waves)
                  + " spawns")
        # types spawned by the parts' records ($2F): added (once) after a run of
        # their paths, then the kinds rebuilt
        limits = vp_camera.area_limits(p_rom, area)
        print(f"Waves: {len(waves)} spawns, last at tick {waves[-1][0]}; {len(parts)} parts "
              f"of {len(types)} types")
        # spawn of every part (children: parent position + offset), for the self-test
        part_spawns = []                # (kind, param, u, v, angle, pos16)
        for tick, u0, v0, k, param, wf, ang, typ, pos16, pad in waves + [w for sw in sec_waves
                                                                       for w in sw]:
            if wf & WF_GATE:                # the fan of a gate
                fk, dv, du = gates[pad][:3]
                part_spawns.append((fk, param, u0 + du, v0 + dv, 0, pos16))
            if wf & WF_CAPSULE:             # the item held by a capsule
                part_spawns.append((pad & 0xFF, pad >> 8, u0, v0, 0, pos16))
            while k >= 0:
                pt = parts[k]
                part_spawns.append((k, param, u0 + pt["off"][1], v0 + pt["off"][0], ang, pos16))
                k = pt["next"]
        for k, pt in enumerate(parts):
            gid = pt["gid"]
            if pt["state"] == 6:            # sliding wall ($DA98): posts shown one by one
                pt["posts"] = compound_posts(p_rom, gid)
                gid = pt["posts"][0][2] >> 8
            pt["set_gid"] = gid
            sets[f"K{k}"] = (f"type {pt['type']:#04x} graphic {gid:#04x}",
                             [frame_tiles(p_rom, gid, f, pal_of)
                              for f in range(rom_frame_count(p_rom, gid))], (0, 0))

        # decor objects of the area ($6B6E, list at descriptor + 2): pos.w (image x),
        # height.w, gid:frame.w; $8000 the end ($8001: a jump, stage 5, not handled)
        # $8001: a jump: pos.w, $8001, new pos.w, relative pointer.w (a6+$A20 -= pos -
        # new pos, the list goes on at the pointer: stage 5 loops), kept as an entry
        # (pos, -0x7FFF, new pos << 16 | target entry index)
        decor = []
        Lw = lambda a: struct.unpack_from(">I", p_rom, a)[0]
        Ww = lambda a: struct.unpack_from(">H", p_rom, a)[0]
        dl = Lw(Lw(Lw(0x80000) + 4 * area) + 2) & 0xFFFFFF
        if dl:
            addr_idx, jumps = {}, []
            while Ww(dl + 2) != 0x8000 and dl not in addr_idx:
                addr_idx[dl] = len(decor)
                if Ww(dl + 2) == 0x8001:
                    tgt = dl + 6 + struct.unpack_from(">h", p_rom, dl + 6)[0]
                    jumps.append((len(decor), tgt))
                    decor.append((Ww(dl), -0x7FFF, Ww(dl + 4) << 16))
                    if tgt in addr_idx:
                        break
                    dl = tgt
                    continue
                decor.append((Ww(dl), struct.unpack_from(">h", p_rom, dl + 2)[0], Ww(dl + 4)))
                dl += 6
            for i, tgt in jumps:
                pos, h, w = decor[i]
                decor[i] = (pos, h, w | addr_idx[tgt])
        for g in sorted({d[2] >> 8 for d in decor if d[1] != -0x7FFF}):
            sets[f"D{g}"] = (f"decor graphic {g:#04x}",
                             [frame_tiles(p_rom, g, f, pal_of) for f in range(rom_frame_count(p_rom, g))],
                             (0, 0))
        if decor:
            print(f"Decor: {len(decor)} objects")

        # enemy shots with a graphic of their own (shot definition +$C: graphic.w
        # then the animation; 0 or ESHOT_GID: the common ESHOT set)
        shot_gid = {}
        for t in SHOT_TYPES.get(stage, ()):
            g = shot_graphic(p_rom, t)
            if g and g != ESHOT_GID:
                shot_gid[t] = g
        for g in sorted(set(shot_gid.values())):
            sets[f"S{g}"] = (f"shot graphic {g:#04x}",
                             [frame_tiles(p_rom, g, f, pal_of) for f in range(rom_frame_count(p_rom, g))],
                             (0, 0))

        # Assign palette slots (0-based, deduplicated by color data)
        key_to_slot = {}
        slot_rgb = []
        pal_slot = {}
        recipe = []                     # per distinct colour: its centre, its weight
        fix_recipe = []                 # 4 planes: (distinct colour, entry, weight) of the fixed centres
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
        sec = None                      # palettes per section (4 planes): PAL_SECTIONS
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
            # Over budget: weighted k-means of the colours (weight: their pixels in
            # the floor map, and in the sprite sets per frame, the sprites as half
            # the floor in all), then each colour to its closest centre
            n_merged = 0
            if next_idx - 1 > max_colors:
                tcache = {}

                def counts(code):
                    if code not in tcache:
                        tcache[code] = np.bincount(decode_tile_mame(c1_data, c2_data, code).ravel(),
                                                   minlength=16)
                    return tcache[code]
                wf, ws = np.zeros((n_slots, 16)), np.zeros((n_slots, 16))
                wsets = []                        # the pixels per set
                colw = np.zeros((len(floor_cols), n_slots, 16))     # (per column: the floor tiles')
                for c_, col in enumerate(floor_cols):
                    for cell in col:
                        for q, t in enumerate(cell):
                            if t:
                                wf[pal_slot[t[1] >> 8]] += counts(t[0])
                                if not floor_half or q == 0:
                                    colw[c_, pal_slot[t[1] >> 8]] += counts(t[0])
                for name, (_, frames, _) in sets.items():
                    w1 = np.zeros((n_slots, 16))
                    for tiles in frames:
                        for _, _, t, key in tiles:
                            if key is not None:
                                code = t if isinstance(t, int) else t[0]
                                w1[key_to_slot[key]] += counts(code) / max(1, len(frames))
                    ws += w1
                    w1[:, 0] = 0
                    wsets.append(w1)
                wf[:, 0] = ws[:, 0] = 0
                if ws.sum():
                    ws *= SPRITE_WEIGHT * max(wf.sum(), 1) / ws.sum()
                rgbs = list(all_rgb.keys())
                pts = np.array(rgbs, float)
                idx_of = {v: rgbs.index(r) for r, v in all_rgb.items()}
                wfc, wsc = np.zeros(len(rgbs)), np.zeros(len(rgbs))
                for (slot, ci), idx in color_remap.items():
                    if ci:
                        wfc[idx_of[idx]] += wf[slot, ci]
                        wsc[idx_of[idx]] += ws[slot, ci]
                wset = np.zeros((len(wsets), len(rgbs)))
                for (slot, ci), idx in color_remap.items():
                    if ci:
                        for q, w1 in enumerate(wsets):
                            wset[q, idx_of[idx]] += w1[slot, ci]

                def to_lab(rgb):                  # sRGB -> CIELAB (perceived differences)
                    c = rgb / 255.0
                    c = np.where(c > 0.04045, ((c + 0.055) / 1.055) ** 2.4, c / 12.92)
                    xyz = c @ np.array([[0.4124, 0.2126, 0.0193], [0.3576, 0.7152, 0.1192],
                                        [0.1805, 0.0722, 0.9505]])
                    xyz /= np.array([0.9505, 1.0, 1.089])
                    f = np.where(xyz > 0.008856, np.cbrt(xyz), 7.787 * xyz + 16 / 116)
                    return np.stack([116 * f[:, 1] - 16, 500 * (f[:, 0] - f[:, 1]),
                                     200 * (f[:, 1] - f[:, 2])], 1)
                X = pal_space(pts) if max_colors <= 15 and PAL_OKLAB else to_lab(pts)
                cref = pal_cref() if max_colors <= 15 else 40     # (chroma: weights)
                rng = np.random.default_rng(1)

                def kmeans(sel, w, k):
                    """Weighted k-means++ of the colours sel (indices) -> centres (Lab)."""
                    Xs, ws_ = X[sel], np.maximum(w[sel], 1e-3 * w[sel].max())
                    k = min(k, len(sel))
                    cent = [Xs[np.argmax(ws_)]]
                    for _ in range(k - 1):
                        d = np.min(((Xs[:, None] - np.array(cent)[None]) ** 2).sum(2), 1) * ws_
                        cent.append(Xs[rng.choice(len(Xs), p=d / d.sum())] if d.sum() else Xs[0])
                    cent = np.array(cent)
                    for _ in range(40):
                        lb = np.argmin(((Xs[:, None] - cent[None]) ** 2).sum(2), 1)
                        for q in range(len(cent)):
                            m = lb == q
                            if m.any():
                                cent[q] = (Xs[m] * ws_[m, None]).sum(0) / ws_[m].sum()
                    return cent
                # the floor's colours and the sprites' each get their own centres (the
                # floor would take nearly all of them: rare sprite colours went beige)
                k_spr = PAL_FEW_SPRITES if max_colors <= 15 else max_colors * 2 // 7
                fixed, fix_rgb, wfx = np.zeros((0, 3)), [], np.zeros(len(rgbs))
                fix_out, fix_w8 = [], []        # (the fixed centres' colours and recipes, integers)
                if max_colors <= 15:           # the ship's and the shots' own centres (sorted
                    names = list(sets)         #  colours: the same choice in every stage)
                    wx = sum(wset[names.index(n)] for n in PAL_FIXED_SETS)
                    xsel = np.array(sorted(np.nonzero(wx > 0)[0], key=lambda i: rgbs[i]))
                    X_pal, X = X, to_lab(pts)  # (chosen in CIELAB, as before OKLab: its red stays
                    wfx = wx * (1 + (np.hypot(X[:, 1], X[:, 2]) / 40) ** 2)   #  a red-orange)
                    rng = np.random.default_rng(1)
                    fixed = kmeans(xsel, wfx, PAL_FIXED)
                    lbx = np.argmin(((X[xsel][:, None] - fixed[None]) ** 2).sum(2), 1)
                    fixed = np.array([np.average(X[xsel][lbx == q], axis=0, weights=wfx[xsel][lbx == q])
                                      for q in range(len(fixed))])
                    fix_rgb = [tuple(int(round(v)) for v in np.average(pts[xsel][lbx == q], axis=0,
                                                                       weights=wfx[xsel][lbx == q]))
                               for q in range(len(fixed))]
                    # (the same in integers, for the palette: weights 1-255 per centre, fix_recipe:
                    # the converter in C makes it so; fix_rgb steers the k-means, as before)
                    for q in range(len(fixed)):
                        m = xsel[lbx == q]
                        top = wfx[m].max()
                        w8 = [max(1, int(round(255 * wfx[i] / top))) for i in m]
                        tot = sum(w8)
                        fix_out.append(tuple((2 * sum(w * rgbs[i][c] for w, i in zip(w8, m)) + tot) // (2 * tot)
                                             for c in range(3)))
                        fix_w8.append(list(zip(m.tolist(), w8)))
                    if X_pal is not X and PAL_OKLAB:
                        X = X_pal
                        fixed = pal_space(fix_rgb)
                        wfx = wx * (1 + (np.hypot(X[:, 1], X[:, 2]) / cref) ** 2)
                    X = X_pal
                    wsc = np.maximum(wsc - wx, 0)    # (the other sprites)
                    wfx = np.where(wx > 0, wfx, 0)
                    sal = (1 + (np.hypot(X[:, 1], X[:, 2]) / cref) ** 2) ** PAL_CHROMA
                    wfc, wsc = wfc * sal, wsc * sal
                nfix = len(fixed)
                fsel = np.nonzero(wfc > 0)[0]
                ssel = np.nonzero(wsc > 0)[0]
                wts = np.maximum(wfc + wsc + wfx, 1e-6)
                # several starts: the one with the smallest errors (perceived), the floor's
                # and the mean of the sets', the worst sets counted again (no set of graphics
                # loses its colours for the others)
                P = [wfc / max(wfc.sum(), 1e-9)] + [w / w.sum() for w in wset if w.sum()]
                best = None
                for _ in range(KMEANS_TRIES.get(stage, 1)):
                    cents = [fixed] if nfix else []
                    if len(fsel):
                        cents.append(kmeans(fsel, wfc, max_colors - nfix - min(k_spr, len(ssel))))
                    if len(ssel):
                        cents.append(kmeans(ssel, wsc, max_colors - sum(len(c) for c in cents)))
                    cent = np.concatenate(cents)
                    lb = np.argmin(((X[:, None] - cent[None]) ** 2).sum(2), 1)
                    mean = np.array([np.average(X[lb == q], axis=0, weights=wts[lb == q])
                                     if q >= nfix and (lb == q).any() else cent[q] for q in range(len(cent))])
                    if nfix:                   # (each colour to its closest final centre)
                        lb = np.argmin(((X[:, None] - mean[None]) ** 2).sum(2), 1)
                    e = np.sqrt(((X - mean[lb]) ** 2).sum(1))
                    es = np.array([(p * e).sum() for p in P[1:]])
                    score = 2 * (P[0] * e).sum() + es.mean() + np.sort(es)[-max(1, len(es) // 8):].mean()
                    if best is None or score < best[0]:
                        best = score, lb
                        if os.environ.get("VP_SECDBG"):
                            print(f"  single: floor {(P[0] * e).sum():.2f} sets {es.mean():.2f} worst "
                                  f"{np.sort(es)[-max(1, len(es) // 8):].mean():.2f}")
                lab = best[1]
                print(f"Palette choice: score {best[0]:.2f}")
                one_pal = [np.average(X[lab == q], axis=0, weights=wts[lab == q])
                           for q in sorted(set(lab)) if q >= nfix]   # (Lab: palettes per section)
                used = sorted(set(lab))
                newc = {k: i + 1 for i, k in enumerate(used)}
                # each centre: the mean colour, in integers (weights 1-255 in each centre);
                # the centres and weights are the palette's recipe, for the converter in C
                # (src/conv/conv.c), which reads the colours in the ROM
                crgb, w8 = {}, np.zeros(len(rgbs), int)
                for k in used:
                    m = np.nonzero(lab == k)[0]
                    top = wts[m].max()
                    for i in m:
                        w8[i] = max(1, int(round(255 * wts[i] / top)))
                    tot = int(w8[m].sum())
                    crgb[newc[k]] = tuple((2 * sum(int(w8[i]) * rgbs[i][c] for i in m) + tot) // (2 * tot)
                                          for c in range(3))
                for k in used:                 # the fixed centres: the ship's and shots' colour
                    if k < nfix:               #  (their own recipe: fix_recipe)
                        crgb[newc[k]] = fix_out[k]
                        fix_recipe += [(i, newc[k], w) for i, w in fix_w8[k]]
                recipe = [(newc[lab[i]], int(w8[i])) for i in range(len(rgbs))]
                if os.environ.get("VP_PALSTAT"):  # (study: colours, weights, their centres)
                    import json
                    names = list(sets)
                    json.dump({"rgb": rgbs, "wf": wfc.tolist(), "ws": wsc.tolist(),
                               "wfix": sum(wset[names.index(n)] for n in ("SHIP", "SHOT", "ESHOT")).tolist(),
                               "lab": [newc[lab[i]] for i in range(len(rgbs))],
                               "pal": {k: v for k, v in crgb.items()}},
                              open(f"{os.environ['VP_PALSTAT']}_{stage}.json", "w"))
                if max_colors <= 15 and PAL_SECTIONS > 1 and not floor_static and stage != END_STAGE:
                    M = np.zeros((n_slots * 16, len(rgbs)))
                    for (slot, ci), idx in color_remap.items():
                        if ci:
                            M[slot * 16 + ci, idx_of[idx]] = 1
                    colrgb = colw.reshape(len(floor_cols), -1) @ M * sal
                    # the sprite sets: their weights (the fixed ones' as wfx), the camera positions
                    # where each is seen (kinds: from their spawns for SEC_LIFE; decor objects: around
                    # their image x; else: anywhere)
                    names = list(sets)
                    sscale = SPRITE_WEIGHT * max(wf.sum(), 1) / max(sum(w.sum() for w in wset), 1e-9)
                    sat = 1 + (np.hypot(X[:, 1], X[:, 2]) / cref) ** 2
                    seen = {}
                    if dual is None:
                        for k, _, _, _, _, pos16 in part_spawns:
                            seen.setdefault(f"K{k}", []).append((pos16 // 16, pos16 // 16 + SEC_LIFE))
                        if not any(h == -0x7FFF for _, h, _ in decor):
                            for pos, h, gf in decor:
                                seen.setdefault(f"D{gf >> 8}", []).append((pos - 512, pos + 192))
                    hscale = 2 if floor_half else 1     # (camera x per floor x)
                    front = np.maximum(wfc - colrgb.sum(0), 0)      # (a front layer: the bank's)

                    def spr_groups(plan):     # (weight, share of the score, floor x windows or None)
                        out = []
                        for q, n_ in enumerate(names):
                            wins = None
                            if n_ in seen and n_ not in common_sets:
                                wins = [(a / hscale, b / hscale) for a, b in seen[n_]]
                            w = wset[q] * sscale * (sat if n_ in PAL_FIXED_SETS else sat ** PAL_CHROMA)
                            out.append((w, wset[q], wins))
                        out.append((front, np.zeros(len(rgbs)), None))
                        return out
                    print(f"Sections: 1, score {best[0]:.2f}")
                    if os.environ.get("VP_SECDBG"):     # (the floor alone: one palette, or one per 40 columns)
                        tot = colrgb.sum(0)
                        print("  ideal floor, 10/12 centres:", round(wkm_err(X, tot, 10) / tot.sum(), 2),
                              round(wkm_err(X, tot, 12) / tot.sum(), 2), "per 40 columns, 12:",
                              [round(wkm_err(X, colrgb[a:a + 40].sum(0), 12) / colrgb[a:a + 40].sum(), 2)
                               for a in range(0, len(colrgb), 40)])
                    span = (max_colors - nfix - PAL_CONST - PAL_TIES - 1) * SEC_STAGGER
                    for n in range(2, PAL_SECTIONS + 1):
                        plan = plan_sections(X, colrgb, floor_loop, n, max_colors - nfix, max_colors - nfix - 2,
                                             span)
                        if plan is None:
                            break
                        spr = spr_groups(plan)
                        r = stage_palettes(X, pts, fixed, fix_rgb, spr, colrgb, plan, max_colors, PAL_CONST,
                                           PAL_TIES, PAL_SEC_TRIES, np.random.default_rng(1), one_pal)
                        print(f"Sections: {n}, centres at floor x {plan}, score {r[0]:.2f}, {len(r[1])} "
                              f"palettes, sets of a part {sum(1 for _, _, w in spr if w is not None)} of {len(names)}")
                        force = int(os.environ.get("VP_SEC_FORCE", 0))      # (study: n sections)
                        if (r[0] < (sec[0] if sec else best[0]) * (1 - SEC_GAIN) and not force) or n == force:
                            sec = (r[0], plan) + r[1:]
                if sec:                         # the sprite sets' entries (color_remap: the common
                    _, sec_plan, sec_ev, spr_maps, col_maps = sec   # sets'), the floor columns'
                    sec_nc = nfix + PAL_CONST
                    sec_rgb = [p for _, p in sec_ev]
                    rmap = lambda m: {k: (int(m[idx_of[v]]) + 1 if k[1] else 0) for k, v in color_remap.items()}
                    sec_remap = rmap(spr_maps[names.index("SHIP")])
                    reg_remap, reg_ids = [], {}

                    def reg_of(m):              # (one region per distinct mapping)
                        key = m.tobytes()
                        if key not in reg_ids:
                            reg_ids[key] = len(reg_remap)
                            reg_remap.append(rmap(m))
                        return reg_ids[key]
                    col_region = [reg_of(m) for m in col_maps]
                    set_reg = {n_: reg_of(spr_maps[q]) for q, n_ in enumerate(names)
                               if n_ not in common_sets and spr[q][2] is not None}
                    print(f"Sections: palettes at floor x {[x for x, _ in sec_ev[1:]]}, {len(reg_remap)} "
                          f"mappings, {len(set_reg)} sets of a part")
                old_to_new = {all_rgb[r]: newc[lab[i]] for i, r in enumerate(rgbs)}
                for k, v in color_remap.items():
                    if v:
                        color_remap[k] = old_to_new[v]
                n_merged = len(rgbs) - len(used)
                all_rgb = {rgb: idx for idx, rgb in crgb.items()}
                next_idx = len(used) + 1
                if sec:
                    color_remap.clear()
                    color_remap.update(sec_remap)
                    all_rgb = {rgb: i + 1 for i, rgb in enumerate(sec_rgb[0])}
                    next_idx = max_colors + 1
            rgb256 = [BG_COLOR] * 256
            for rgb, idx in all_rgb.items():
                rgb256[idx] = rgb
            if sec:
                rgb256[1:max_colors + 1] = sec_rgb[0]
            print(f"Palette: {next_idx - 1} colours (max {max_colors} for {n_planes} planes, "
                  f"{n_merged} merged)")
        if os.environ.get("VP_PALDUMP"):    # (study: the stage's palette, e.g. with fewer planes)
            import json
            json.dump(rgb256[1:max_colors + 1], open(f"{os.environ['VP_PALDUMP']}_{stage}.json", "w"))
        # HUD band colours: reserved entries at the top of the palette
        rgb256[hud_color] = HUD_FG_RGB
        rgb256[hud_bg] = HUD_BG_RGB
        videl_pal = videl_palette(rgb256)
        sec_pals = [videl_palette(rgb256[:1] + list(p) + rgb256[max_colors + 1:]) for p in sec_rgb] if sec else []

        # HUD glyphs: fix tiles (S1 ROM, 8 x 8, 4 bits) in the fix palettes of the
        # P-ROM, each colour as the closest game colour (no palette entry of their
        # own); transparent pixels in the HUD background.  Per glyph, 8 rows of
        # n_planes bytes (planes of the 8 pixels).
        near_cache = {}

        def nearest(rgb):
            if rgb not in near_cache:
                cands = (list(range(1, (sec_nc if sec else max_colors) + 1))     # (sections: the
                         + ([] if HUD_RASTER else [hud_color]))                    #  constant ones)
                near_cache[rgb] = min(cands, key=lambda i: sum((a - b) ** 2
                                                                for a, b in zip(rgb256[i], rgb)))
            return near_cache[rgb]
        hud_glyph_data = bytearray()
        for name, tile, pal in HUD_GLYPHS:
            b = s1_data[tile * 32:tile * 32 + 32]
            pw = [struct.unpack_from(">H", p_rom, FIX_PALS + 32 * pal + 2 * i)[0] for i in range(16)]
            for y in range(8):
                idx = [nearest(ng_to_rgb(pw[c])) if c else hud_bg
                       for c in ((b[base + y] >> sh) & 15 for base, sh in fix_cols)]
                hud_glyph_data += bytes(sum(((v >> pl) & 1) << (7 - x) for x, v in enumerate(idx))
                                        for pl in range(n_planes))
        if HUD_RASTER:                  # (the band's own palette)
            hud_glyph_data = bytearray(hud_raster(p_rom, s1_data, n_planes)[0])

        # overlay glyphs: 8 rows of (mask byte, n_planes bytes), transparent pixels kept
        def overlay_glyph(tile, pal):
            b = s1_data[tile * 32:tile * 32 + 32]
            pw = [struct.unpack_from(">H", p_rom, FIX_PALS + 32 * pal + 2 * i)[0] for i in range(16)]
            rows = bytearray()
            for y in range(8):
                cs = [(b[base + y] >> sh) & 15 for base, sh in fix_cols]
                idx = [nearest(ng_to_rgb(pw[c])) if c else 0 for c in cs]
                mask = sum((1 << (7 - x)) for x, c in enumerate(cs) if c)
                rows += bytes([mask] + [sum(((v >> pl) & 1) << (7 - x) for x, v in enumerate(idx))
                                        for pl in range(n_planes)])
            return rows
        W_ = lambda a: struct.unpack_from(">H", p_rom, a)[0]
        overlay_data = bytearray()
        for ch in BIG_CHARS:
            a = 0x105A8 + 2 * ord(ch)
            a += W_(a)
            assert p_rom[a] == 2 and p_rom[a + 1] == 2, ch
            for k in range(4):              # top left, top right, bottom left, bottom right
                overlay_data += overlay_glyph(W_(a + 2 + 2 * k), 0)
        for name, tile, pal in OVERLAY_SMALL:
            overlay_data += overlay_glyph(tile, pal)
        # (the small glyphs below 128: byte strings with -1 at the end; the red
        # digits after them, from a multiple of 4: big_glyph)
        og_n = 4 * len(BIG_CHARS) + len(OVERLAY_SMALL)
        assert og_n < 128
        overlay_data += bytes(8 * (n_planes + 1) * (-og_n % 4))
        for ch in BIG_RED:
            a = 0x105A8 + 2 * ord(ch)
            a += W_(a)
            for k in range(4):
                overlay_data += overlay_glyph(W_(a + 2 + 2 * k), 1)
        for pal in FONT_PALS:               # the big font (font_map: vpkinds.i)
            for c in FONT_CODES:
                a = 0x105A8 + 2 * c
                a += W_(a)
                for k in range(p_rom[a] * p_rom[a + 1]):
                    overlay_data += overlay_glyph(W_(a + 2 + 2 * k), pal)
        # the title over the demos (demo.i): its glyphs (TG_ order), then the logo
        ti_tiles, ti_logo = title_tiles(p_rom)[:2]
        for tile, pal in ti_tiles:
            overlay_data += overlay_glyph(tile, pal)
        for tile in ti_logo:
            overlay_data += overlay_glyph(tile, 6)

        # --- Build tile bank ---
        # Key: (tile_code, pal_slot, hflip, vflip) -> bank index
        tile_bank_map = {}
        tile_bank_data = bytearray()

        def add_tile(tile_code, p_slot, hflip, vflip, reg=None):
            nonlocal tile_bank_data
            key = (tile_code, p_slot, hflip, vflip) + ((reg,) if reg is not None else ())
            if key in tile_bank_map:
                return tile_bank_map[key]
            pix = decode_tile_mame(c1_data, c2_data, tile_code)
            if hflip:
                pix = pix[:, ::-1]
            if vflip:
                pix = pix[::-1, :]
            remap = color_remap if reg is None else reg_remap[reg]   # (reg: a set of one section)
            remap_lut = np.array([remap.get((p_slot, ci), 0)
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

        def cell_pixels(cell, reg=None):
            """(reg: the floor region's colours, palettes per section)"""
            out = np.zeros((16, 16), dtype=np.uint8)
            remap = color_remap if reg is None else reg_remap[reg]
            for t in cell:              # layer 0 first, upper layers over it
                if not t:
                    continue
                if (t, reg) not in pix_cache:
                    code, attr = t
                    px = decode_tile_mame(c1_data, c2_data, code)
                    if attr & 1:
                        px = px[:, ::-1]
                    if attr & 2:
                        px = px[::-1, :]
                    slot = pal_slot[attr >> 8]
                    lut = np.array([remap.get((slot, ci), 0) for ci in range(16)], np.uint8)
                    pix_cache[t, reg] = (px != 0, lut[px])
                m, v = pix_cache[t, reg]
                out[m] = v[m]
            return out

        def floor_tile(cell, reg=None):
            nonlocal floor_tile_data
            px = cell_pixels(cell, reg)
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
            return floor_tile_map[key]

        # auto-animated tiles (LSPC: attr bit 2: the 2 low bits of the code from the
        # counter, bit 3: the 3 low bits; the area's speed, descriptor byte 0, $63DC):
        # such a cell has a tile per phase, the map holds $8000 | its entry in the
        # animation table (8 tile words per entry)
        anim_speed = p_rom[struct.unpack_from(">I", p_rom, struct.unpack_from(">I", p_rom, 0x80000)[0]
                                            + 4 * area)[0]]
        anim_tab, anim_ids = [], {}

        def phase_cell(cell, ph):
            out = []
            for t in cell:
                if t and t[1] & 0xC:
                    m = 7 if t[1] & 8 else 3
                    t = ((t[0] & ~m) | (ph & m), t[1])
                out.append(t)
            return tuple(out)
        for c_, col in enumerate(floor_cols):
            reg = col_region[c_] if sec else None
            for cell in col:
                if floor_half:
                    cell = cell[:1]
                if anim_speed and any(t and t[1] & 0xC for t in cell):
                    ids = tuple(floor_tile(phase_cell(cell, ph), reg) for ph in range(8))
                    if ids not in anim_ids:
                        anim_ids[ids] = len(anim_tab)
                        anim_tab.append(ids)
                    floor_map.append(0x8000 | anim_ids[ids])
                else:
                    floor_map.append(floor_tile(tuple(cell), reg))
        # per map column: the rows whose ring cell (built from this column and the
        # next one) has an animated tile (bit r)
        ncol = len(floor_cols)
        amask = []
        for c in range(ncol):
            c1 = c + 1 if c + 1 < ncol else floor_loop + ((c + 1 - floor_loop) & (floor_loopw - 1))
            m = 0
            for r in range(FLOOR_ROWS):
                if floor_map[c * FLOOR_ROWS + r] & 0x8000 or floor_map[c1 * FLOOR_ROWS + r] & 0x8000:
                    m |= 1 << r
            amask.append(m)
        if anim_tab:
            print(f"Floor animation: speed {anim_speed}, {len(anim_tab)} animated cells kinds")
        print(f"Floor: {len(floor_tile_map)} tiles ({len(floor_tile_data) // 1024} KB), "
              f"map {len(floor_cols)} x {FLOOR_ROWS}")

        # Sprite sets: per frame, tiles relative to the frame anchor (the common
        # sets first: the same bank indices in every stage)
        set_lists = {}
        for name, (label, frames, _) in sets.items():
            lists = [[(x, y, add_tile(t if isinstance(t, int) else t[0], key_to_slot.get(pal, 0),
                                      0 if isinstance(t, int) else t[1],
                                      0 if isinstance(t, int) else t[2],
                                      set_reg.get(name) if sec else None)) for x, y, t, pal in tiles]
                     for tiles in frames]
            set_lists[name] = [(c, getattr(t, "parts", None)) for c, t in zip(lists, frames)]
        front_map = []                  # column-major, bank tile + 1 (0: none)
        if floor_half or front_over:
            for col in floor_cols:
                for cell in col:
                    t = cell[1] if len(cell) > 1 else None
                    front_map.append(add_tile(t[0], pal_slot[t[1] >> 8], t[1] & 1, (t[1] >> 1) & 1) + 1
                                     if t else 0)
            print(f"Front layer: {sum(1 for x in front_map if x)} cells")
        n_bank = len(tile_bank_map)
        print(f"Tile bank: {n_bank} tiles ({len(tile_bank_data) // 1024} KB)")

        for pt in parts:
            assert pt["atab"] == 0 or ROM_BASE <= pt["atab"] < ROM_END
            assert pt["path"] == 0 or ROM_BASE <= pt["path"] < ROM_END

        # sprite sets: frame offset table (words, from the set start) then lists
        set_data = {}
        for name, lists in set_lists.items():
            table = bytearray()
            body = bytearray()
            for cmds, cparts in lists:
                table += struct.pack(">H", 2 * len(lists) + len(body))
                chunks = [cmds]
                if cparts is not None:  # compound: SET_PARTS, count, per part dy (1/16 px,
                    chunks, n = [], 0   # up), offset (from the word itself) of its list
                    for _, k in cparts:
                        chunks.append(cmds[n:n + k])
                        n += k
                    body += struct.pack(">HH", SET_PARTS, len(chunks))
                    o = 4 * len(chunks)
                    for i, ((dy, _), ch) in enumerate(zip(cparts, chunks)):
                        body += struct.pack(">hH", dy, o - (4 * i + 2))
                        o += 6 * len(ch) + 2
                for ch in chunks:
                    for x, y, idx in ch:
                        body += struct.pack(">hhH", x, y, idx)
                    body += struct.pack(">h", 0x7FFF)
            assert len(table) + len(body) < 0x8000, f"set {name}: {len(table) + len(body)} bytes"
            set_data[name] = table + body

        def wave_bytes(ws):
            return (b"".join(struct.pack(">HhhHHHHH", tick, u0, v0, kind, param, wf, ang, pad)
                             for tick, u0, v0, kind, param, wf, ang, typ, pos16, pad in ws)
                    + struct.pack(">H", 0x7FFF))
        wv_data = wave_bytes(waves)

        # --- the file: fixed parts, then the rest ---
        blob = bytearray(STG_HDR_SIZE)
        fixed = {}
        hdr = dict(MAGIC=0x53544700 | stage, STAGE=stage, AREA=area, NBANK=n_bank,
                   NKINDS=len(parts), ITEM_BOMB=first_part.get(0x01, 0xFFFF),
                   ITEM_OPT=first_part.get(0x02, 0xFFFF),
                   BOSS_KIND=first_part.get({1: 0x06}.get(stage, -1), 0xFFFF),
                   FLOOR_COLS=len(floor_cols), FLOOR_LOOP=floor_loop, FLOOR_LOOPW=floor_loopw,
                   NWAVES=len(waves), WAVE_LAST=waves[-1][0],
                   COUNTED=p_rom[0xCB2A + stage])      # objects to destroy ($CB56)
        reloc = []                      # offsets of the longs made absolute at the load

        def put(data, align=2):
            while len(blob) % align:
                blob.append(0)
            o = len(blob)
            blob.extend(data)
            return o
        fixed["PAL"] = put(videl_pal)
        for name in common_sets:
            fixed[name] = put(set_data[name])
        fixed["HUDG"] = put(hud_glyph_data)
        fixed["OVLG"] = put(overlay_data)
        fixed["BANK"] = put(tile_bank_data, 4)
        hdr["FLOOR_TILES"] = put(floor_tile_data, 4)
        hdr["FLOOR_MAP"] = put(struct.pack(f">{len(floor_map)}H", *floor_map))
        hdr["FLOOR_ANIM"] = put(b"".join(struct.pack(">8H", *ids) for ids in anim_tab) or bytes(16))
        hdr["FLOOR_AMASK"] = put(struct.pack(f">{len(amask)}I", *amask), 4)
        hdr["FLOOR_ASTEP"] = anim_speed + 1 if anim_tab else 0     # frames per phase
        hdr["FLOOR_APM"] = 7 if any(t and t[1] & 8 for col in floor_cols for cell in col
                                    for t in cell) else 3      # phases: 8 or 4
        kset = {}
        for k in range(len(parts)):
            kset[k] = put(set_data[f"K{k}"])
        hdr["WAVES"] = put(wv_data, 4)
        # B lists of a stage with sections: offsets from the buffer per section
        sw_offs = [put(wave_bytes(sw), 4) for sw in sec_waves]
        hdr["SECW"] = put(struct.pack(f">{len(sw_offs)}I", *sw_offs), 4) if sw_offs else 0
        hdr["NSECW"] = len(sw_offs)
        hdr["FLOOR_HALF"] = int(floor_half)
        hdr["FLOOR_STATIC"] = int(floor_static)
        hdr["FRONT_OVER"] = int(front_over)
        eset = {name: put(set_data[name]) for name in set_data if name.startswith("E_")}
        hdr["END_PLANET"] = eset.get("E_PLANET", 0)
        hdr["END_SHIP"] = eset.get("E_SHIP", 0)
        hdr["FRONT"] = put(struct.pack(f">{len(front_map)}H", *front_map)) if front_map else 0
        dset = {name: put(set_data[name]) for name in set_data if name.startswith("D")}
        hdr["DECOR"] = put(b"".join(struct.pack(">HhIH", pos, h, dset[f"D{gf >> 8}"], (gf & 0xFF) - 1)
                                    if h != -0x7FFF else struct.pack(">HhIH", pos, h, gf, 0)
                                    for pos, h, gf in decor) + struct.pack(">H", 0x7FFF), 4)
        hdr["NDECOR"] = len(decor)
        # palettes per section: (floor x16 of the switch, palette offset) per section
        hdr["NSEC"], hdr["SECTAB"] = 0, 0
        if sec:
            offs = [put(p, 4) for p in sec_pals]
            hdr["SECTAB"] = put(b"".join(struct.pack(">iI", int(16 * x), o)
                                         for (x, _), o in zip(sec_ev, offs)), 4)
            hdr["NSEC"] = len(sec_pals)
        # shot sets per shot type (offsets from the buffer, 0: ESHOT)
        sset = {name: put(set_data[name]) for name in set_data if name.startswith("S")
                and name[1:].isdigit()}
        hdr["SHOTS"] = put(struct.pack(">64I", *[sset[f"S{shot_gid[t]}"] if t in shot_gid else 0
                                                 for t in range(64)]), 4)
        # hit boxes per kind ($18200): per frame field 1..n a box list count.w then
        # (dv, du, v half, u half + flag nibble) per box (pointers: relocated)
        box_ids, box_off = {}, {}
        kbox_off = []
        for k, pt in enumerate(parts):
            lists = box_lists(p_rom, pt["set_gid"] if pt["state"] != 6 else pt["gid"],
                              rom_frame_count(p_rom, pt["set_gid"]))
            ids = []
            for bl in lists:
                key = tuple(bl)
                if key not in box_ids:
                    box_ids[key] = len(box_ids)
                    box_off[box_ids[key]] = put(struct.pack(f">H{4 * len(bl)}h", len(bl),
                                                            *[v if v < 0x8000 else v - 0x10000
                                                              for b in bl for v in b]))
                ids.append(box_ids[key])
            kbox_off.append(ids)
        kbox_pos = []
        for ids in kbox_off:
            o = put(bytes(4 * len(ids)), 4)
            for i, bid in enumerate(ids):
                struct.pack_into(">I", blob, o + 4 * i, box_off[bid])
                reloc.append(o + 4 * i)
            kbox_pos.append(o)
        # hit boxes per enemy shot type ($BB46: the shot's +$38, its graphic's, ESHOT_GID
        # for a type without one): the lists of each graphic's frame fields 1..n (as the
        # kinds'), then per graphic nfr.w, 0.w and the lists' pointers, then SHOTBOX: per
        # type 0-63 the pointer of its graphic's table (pointers: relocated)
        sgids = [shot_gid.get(t, ESHOT_GID) for t in range(64)]
        sg_order = list(dict.fromkeys(sgids))
        sg_ids = {}
        for g in sg_order:
            ids = []
            for bl in box_lists(p_rom, g, rom_frame_count(p_rom, g)):
                key = tuple(bl)
                if key not in box_ids:
                    box_ids[key] = len(box_ids)
                    box_off[box_ids[key]] = put(struct.pack(f">H{4 * len(bl)}h", len(bl),
                                                            *[v if v < 0x8000 else v - 0x10000
                                                              for b in bl for v in b]))
                ids.append(box_ids[key])
            sg_ids[g] = ids
        sg_tab = {}
        for g in sg_order:
            ids = sg_ids[g]
            o = put(struct.pack(">HH", len(ids), 0) + bytes(4 * len(ids)), 4)
            for i, bid in enumerate(ids):
                struct.pack_into(">I", blob, o + 4 + 4 * i, box_off[bid])
                reloc.append(o + 4 + 4 * i)
            sg_tab[g] = o
        o = put(bytes(4 * 64), 4)
        for t, g in enumerate(sgids):
            struct.pack_into(">I", blob, o + 4 * t, sg_tab[g])
            reloc.append(o + 4 * t)
        hdr["SHOTBOX"] = o
        # the tables copied into the program
        tabs = {}
        kt = bytearray()
        for k, pt in enumerate(parts):
            vmin, vmax, uchk = STATE_RANGE.get(pt["state"], STATE_RANGE[1])
            e = struct.pack(">I6hIBBIBBhhhBBhhhIBB", kset[k], 0, 0, 0, 0,     # (4 words: free)
                            pt["cls"], pt["hp"], pt["atab"], pt["beh"], pt["field"],
                            pt["path"], pt["pidx"], pt["flags"], pt["next"], pt["off"][0],
                            pt["off"][1], pt["state"], int(uchk), vmin, vmax,
                            rom_frame_count(p_rom, pt["set_gid"]), kbox_pos[k],
                            int(pt["big"]), pt["gid"])
            kt += e + bytes(64 - len(e))
        tabs["kind_table"] = kt
        tabs["type_kind"] = bytes(first_part.get(t, 0xFF) for t in range(256))
        # restart points ($6360, $638E): area checkpoints (descriptor + $A: list
        # pos.w, $FFFF); the reader restarts at the section after it: scroll
        # position, its tick, first wave of the section
        Lw = lambda a: struct.unpack_from(">I", p_rom, a)[0]
        Ww = lambda a: struct.unpack_from(">H", p_rom, a)[0]
        cps, a = [], Lw(Lw(Lw(0x80000) + 4 * area) + 10) & 0xFFFFFF
        while a and Ww(a) != 0xFFFF:    # (none in the ending)
            if Ww(a) < 0x7FFF:
                cps.append(Ww(a))
            a += 2
        rs = bytearray()
        if dual is None:
            _, secs, recs = vp_waves.stage_records(p_rom, stage)
            starts = [min(r["pos"] for r in recs if r["section"] == k) for k in range(len(secs))
                      if any(r["section"] == k for r in recs)]
            points = [SCROLL_START] + cps
        else:                           # restart k = counted objects destroyed ($638E:
            points = [SCROLL_START] + [cps[min(k, len(cps) - 1)] for k in range(len(dual) - 1)]
        for k, pos in enumerate(points):    #  checkpoint k - 1; the A list from its start)
            if dual is None:
                fw = next((i for i, w in enumerate(waves)
                           if w[8] >= 16 * starts[min(k, len(starts) - 1)]), len(waves))
            else:
                fw = 0
            tick = max(0, round((pos - SCROLL_START) / SCROLL_SPEED / NG_HZ * 50))
            rs += struct.pack(">HHH", pos, tick, fw)
        tabs["restart_table"] = rs
        hdr["NRESTARTS"] = len(points)
        # $FF gates ($E24A): fan kind, fan offset dv du, wall +$2A lo hi (world u
        # where its posts are shown), +$34 (limit of the wall world u, its sign
        # gives the side); wall posts (frame 0 of the compound): x.w y.w (px) frame.w
        tabs["gate_table"] = b"".join(struct.pack(">6h2h", *g, 0, 0) for g in gates)
        walls = [pt for pt in parts if pt["state"] == 6]
        assert len(walls) <= 1
        posts = walls[0]["posts"] if walls else []
        tabs["wall_posts"] = b"".join(struct.pack(">hhh", x, y, (gf & 0xFF) - 1)
                                      for x, y, gf in posts)
        hdr["NWALL_POSTS"] = len(posts)
        # floor side limits: pos.w lo.w hi.w (world u from pos on), $FFFF
        tabs["floor_limit_list"] = (b"".join(struct.pack(">Hhh", pos, lo, hi)
                                             for pos, lo, hi in limits) + b"\xff\xff")
        tabs["hud_glyphs"] = bytes(hud_glyph_data)
        tabs["overlay_glyphs"] = bytes(overlay_data)
        copy = []
        for name in STG_COPY:
            copy.append((put(tabs[name], 4), len(tabs[name])))
        # kind_table: the set offsets stay relative (the code adds the buffer), the
        # box lists are relocated
        kt_off = copy[0][0]
        for k in range(len(parts)):
            reloc.append(kt_off + 64 * k + 42)
        hdr["COPY"] = put(b"".join(struct.pack(">II", o, n) for o, n in copy), 4)
        hdr["RELOC"] = put(b"".join(struct.pack(">I", r) for r in reloc), 4)
        hdr["NRELOC"] = len(reloc)
        while len(blob) % 4:
            blob.append(0)
        for i, name in enumerate(STG_HDR):
            struct.pack_into(">I", blob, 4 * i, hdr[name] & 0xFFFFFFFF)
        # Self-test of the 68030 VM (VMT.PRG, stage 1): every part and (param,
        # angle) of the stage from its first spawn, with three player positions
        # (see tools-py/vmt_compare.py)
        vmt_cases = []
        seen = set()
        for k, param, u, v, ang, pos16 in part_spawns:
            if (k, param, ang) in seen:
                continue
            seen.add((k, param, ang))
            for pv in VMT_PLAYERS:
                vmt_cases.append(dict(kind=k, type=parts[k]["type"], script=parts[k]["script"],
                                      param=param, angle=ang, u=u, v=v, pv=pv[0], pu=pv[1],
                                      pos16=pos16, frames=VMT_FRAMES, area=area))
        info = dict(recipe=recipe, fix_recipe=fix_recipe, sets=sets, tabs={n: len(t) for n, t in tabs.items()}, vmt=vmt_cases,
                    parts=parts, first=first_part, set_lists=set_lists)
        print(f"Stage {stage}: {len(blob)} bytes")
        return bytes(blob), hdr, fixed, info

    built = {s: build_stage(s) for s in STAGES}
    fixed = built[STAGES[0]][2]
    for s in STAGES:
        assert built[s][2] == fixed, f"stage {s}: fixed parts differ"
        for name in common_sets:
            assert built[s][3]["set_lists"][name] == built[STAGES[0]][3]["set_lists"][name]

    ti_blob, ti_offs, ti_glyphs = build_title(p_rom, c1_data, c2_data, s1_data, n_planes,
                                              max_colors, hud_bg, hud_color,
                                              (HUD_FG_RGB, HUD_BG_RGB))
    a0_blob, a0_offs, a0_info = build_area0(p_rom, c1_data, c2_data, s1_data, n_planes,
                                            max_colors, hud_bg, hud_color,
                                            (HUD_FG_RGB, HUD_BG_RGB),
                                            [("LSHIP", 0x01, range(40)), ("LTRAIL", 0x5E, range(17))])
    # the game over scene: 6 planes in the 4-plane mode too (a still picture: no time to save),
    # its colours as in the 6-plane version (the top two kept for the HUD band's)
    go_planes = max(n_planes, 6)
    go_max = (1 << go_planes) - 3 if go_planes != n_planes else max_colors
    go_blob, go_offs, go_nframes = build_gameover(p_rom, c1_data, c2_data, s1_data, go_planes, go_max,
                                                  go_max + 1 if go_planes != n_planes else hud_bg,
                                                  go_max + 2 if go_planes != n_planes else hud_color,
                                                  (HUD_FG_RGB, HUD_BG_RGB), n_planes)
    # Original object scripts, path bytecode and animations ($020000-$03FFFF,
    # relocated at runtime) and the trigonometric tables ($11026-$13493)
    rom_data = bytes(p_rom[ROM_BASE:ROM_END])
    trig_data = bytes(p_rom[TRIG_BASE:TRIG_END])

    def lzb(raw, name):
        """Compress raw into DATA/name (LZB_MARGIN: room for the decompression in place,
        whatever the compressor)."""
        raw_path = os.path.join(DATA, name.lower().replace(".dat", ".bin"))
        dat_path = os.path.join(HD, name)
        n = lzb_mod.pack_file(raw, raw_path, dat_path, LZB_MARGIN)
        print(f"{name}: {len(raw)} bytes, {n} compressed", flush=True)

    stg_max = (max(len(built[s][0]) for s in STAGES) + LZB_MARGIN + 15) & ~15
    # common file: at the end of the stage area
    common = bytearray()

    def cput(data):
        while len(common) % 4:
            common.append(0)
        o = len(common)
        common.extend(data)
        return stg_max + o
    rom_offset = cput(rom_data)
    trig_offset = cput(trig_data)
    go_offset = cput(go_blob)
    ti_offset = cput(ti_blob)
    a0_offset = cput(a0_blob)

    # Tables of the original the program uses: in VP.DAT, copied into the program's BSS
    # (vptab.i) at the start; nothing of the ROM is in the program.  equs: the equates
    equs, tables = [], []               # tables: (label, bytes, comment)

    def tab(label, data, comment=""):
        tables.append((label, bytes(data) + bytes(len(data) & 1), comment))

    def anim_tab(label, a):             # $5AC0 script: length.w, loop.w, event.w, frame fields
        fr, lp, ev = expand_anim(p_rom, a)
        tab(f"anim_{label}", struct.pack(">Hhh", len(fr), lp, ev) + bytes(fr), f"${a:06X}")
    # game over letters ($45E4: gid:frame, y8, x16 per letter) and their animation
    gl = b""
    for i in range(8):
        gf, y8, x16 = (struct.unpack_from(">H", p_rom, 0x45E4 + 6 * i + 2 * k)[0] for k in range(3))
        gl += struct.pack(">Hhh", gf & 0xFF, x16 >> 4, NG_SCREEN_Y0 - (y8 >> 4) - Y_CROP)
    tab("go_letters", gl, "base frame (1-based), x, y (px, Falcon)")
    anim_tab("go", 0x4614)

    # launch animations: ship $B416 (step 2), sled $B426 / $B466, trail $B1EC (step 2)
    for name, a in (("lship", 0xB416), ("lsled", 0xB426), ("lsled_end", 0xB466),
                    ("ltrail", 0xB1EC)):
        anim_tab(name, a)

    # title texts: glyph indices (-2 space, -1 end), digits and CREDIT glyphs; the
    # ship animation ($475A)
    for name, gl in ti_glyphs["msgs"].items():
        tab(f"ti_{name.lower()}", struct.pack(f">{len(gl) + 1}b", *gl, -1))
    equs.append(f"TG_D0\tequ\t{ti_glyphs['d0']}\nTG_CR0\tequ\t{ti_glyphs['cr0']}\n"
                f"TG_C0\tequ\t{ti_glyphs['c0']}\n")
    anim_tab("title", 0x475A)

    # HUD and overlay glyph indices (the glyphs: in the stage files)
    equs.append(f"HG_BYTES\tequ\t{8 * n_planes}\t\t; HUD glyph: 8 rows of plane bytes\n")
    for i, (name, tile, pal) in enumerate(HUD_GLYPHS):
        equs.append(f"HG_{name}\tequ\t{i}\n")
    equs.append(f"OG_BYTES\tequ\t{8 * (n_planes + 1)}\t\t; overlay glyph: 8 x (mask, planes)\n")
    names = [f"BIG{BIG_CHARS.index(ch)}_{k}" for ch in BIG_CHARS for k in range(4)]
    names += [name for name, _, _ in OVERLAY_SMALL]
    names += [f"PAD{i}" for i in range(-len(names) % 4)]
    names += [f"BIGR{d}_{k}" for d in BIG_RED for k in range(4)]
    for i, name in enumerate(names):
        equs.append(f"OG_{name}\tequ\t{i}\n")
    # font_map: per code, width (1-2) << 12 | first glyph in fix palette 0 (0: none);
    # the glyphs of palette p at + p * FONT_STRIDE (top row, then bottom row)
    W_ = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    fmap, g = [0] * 256, len(names)
    for c in FONT_CODES:
        a = 0x105A8 + 2 * c
        a += W_(a)
        assert p_rom[a + 1] == 2 and p_rom[a] in (1, 2), hex(c)
        fmap[c] = p_rom[a] << 12 | g
        g += p_rom[a] * 2
    font_end = g
    equs.append(f"FONT_STRIDE\tequ\t{g - len(names)}\t\t; glyphs of the big font per palette\n")
    tab("font_map", struct.pack(">256H", *fmap))
    # the ranking at power on ($10C56: score BCD.l, area.w, name 4 bytes)
    rk = b""
    for i in range(5):
        e = 0x10C56 + 10 * i
        rk += struct.pack(">LH", int(format(struct.unpack_from(">I", p_rom, e)[0], "x")), W_(e + 4))
        rk += p_rom[e + 6:e + 10]
    tab("rank_default", rk, "score.l, area.w, name (4 bytes), x 5")
    tab("name_chars", bytes(W_(0x7A08 + 2 * i) for i in range(38)), "the name entry's characters ($7A08)")

    # animations ($5AC0 scripts) expanded
    for name, a in (("shot", 0xAF54), ("shot_imp", 0xB070), ("charge12", 0xAF60),
                    ("charge34", 0xAF80), ("charge_imp", 0xB08A), ("glow0", 0xAFA0),
                    ("glow0f", 0xAFE0), ("glow1", 0xB020), ("sat0", 0xB17C), ("sat1", 0xB148),
                    ("shield", 0xB124), ("bomb1", 0xB254), ("bomb2", 0xB30E), ("blast", 0xB3D4),
                    ("end_planet", 0xB478), ("end_ship", 0xB416), ("end_trail", 0xB1EC)):
        anim_tab(name, a)
    tab("missile_frames", p_rom[0xB354:0xB354 + 128],
        "bomb H missile frame by heading ($B354): bit 7 = flipped, frame 1-based")

    # skip length tables of the path interpreter ($F0D6): opcodes, motion commands, tests
    for name, a, n in (("vm_len_ops", 0xF126, 0x80), ("vm_len_cmds", 0xF11E, 0x80),
                       ("vm_len_tests", 0xF7C4, 0x80)):
        tab(name, p_rom[a:a + n])

    # stage clear ($7F64): bonus per stage ($8110) and extras by condition ($812C, $AEDE),
    # BCD there; the texts ($124B6 11, 12: big STAGE   CLEAR, small CLEAR BONUS; the
    # stage number $726B in palette 1, the bonus $7212): Falcon x, y of fix cells
    def bcd(v):
        return int(f"{v:x}")

    def fix_xy(col, row):               # (row: fix map row, 2 = the top line)
        return col * 8, (row - 2) * 8 - Y_CROP

    def text_pos(i):
        a = 0xFF26 + 2 * i
        a += struct.unpack_from(">H", p_rom, a)[0]
        while p_rom[a] != 0x0A:
            a += 1
        return fix_xy(p_rom[a + 2], p_rom[a + 1] + 2)
    tab("stage_bonus", struct.pack(">7L", *(bcd(struct.unpack_from(">I", p_rom, 0x8110 + 4 * i)[0])
                                            for i in range(7))))
    tab("bonus_extra", struct.pack(">5L", *(bcd(struct.unpack_from(">I", p_rom, 0x812C + 4 * i)[0])
                                            for i in range(5))))
    for name, i in (("CLEAR", 11), ("CBONUS", 12)):
        x, y = text_pos(i)
        equs.append(f"TX_{name}_X\tequ\t{x}\nTX_{name}_Y\tequ\t{y}\n")
    for name, a in (("SNUM", 0x726B), ("BONUS", 0x7212)):
        x, y = fix_xy((a - 0x7000) // 32, (a - 0x7000) % 32)
        equs.append(f"TX_{name}_X\tequ\t{x}\nTX_{name}_Y\tequ\t{y}\n")

    # player stick table ($95F2: stick bits up/down/left/right -> offset in $9602: dv.w du.w)
    tab("pl_stick_idx", p_rom[0x95F2:0x9602])
    tab("pl_stick", p_rom[0x9602:0x9602 + 36])
    if HUD_RASTER:                      # (the HUD band's palette, switched at its first line)
        tab("hud_pal", videl_palette(hud_raster(p_rom, s1_data, n_planes)[1]))
    # the Sammy intro ($28C0, sequence $11FE, line interrupt $1D1E; docs/intro.md): its tables
    # ($1400-$1C7F: colours, ramps, sprite set up, tile map $197E, sine $1B7C) and its tiles
    # 1-$24 (C1 then C2 bytes of each), decoded and pre-shifted by the program (sammy.i)
    tab("sm_rom", p_rom[SM_ROM:SM_ROM_END], f"${SM_ROM:04X}-${SM_ROM_END - 1:04X}")
    sm_tiles = b""
    for code in range(1, SM_TILES + 1):
        o = tile_code_to_rom_offset(code, len(c1_data))
        sm_tiles += c1_data[o:o + 64] + c2_data[o:o + 64]
    tab("sm_tiles", sm_tiles, f"tiles 1-${SM_TILES:X}")
    # the attract's demos ($2970): their lengths and recorded controls, their stages
    tab("demo_rom", p_rom[DEMO_ROM:DEMO_ROM_END], f"${DEMO_ROM:05X}-${DEMO_ROM_END - 1:05X}")
    tab("demo_stages", p_rom[0x281E:0x2824], "$281E: stage, restart point, x 3")
    ti_tiles, _, ti_cols, ti_rows = title_tiles(p_rom)[:4]
    g = len(names) + len(FONT_PALS) * (font_end - len(names))
    equs.append(f"OG_TITLE\tequ\t{g}\t\t; overlay: the title's glyphs (+ TG_), then its logo\n"
                f"OG_LOGO\tequ\t{g + len(ti_tiles)}\n"
                f"LOGO_COLS\tequ\t{ti_cols}\nLOGO_ROWS\tequ\t{ti_rows}\n")

    tab_blob = bytearray(4) + b"".join(d for _, d, _ in tables)     # (first: VP_ID)
    tab_offset = cput(tab_blob)
    buf_size = stg_max + ((len(common) + LZB_MARGIN + 15) & ~15)

    with open(os.path.join(DATA, "vpkinds.i"), "w") as f:
        f.write("; generated by tools-py/make_vp.py --render: do not edit\n")
        f.write("; (the stage tables: kind_table, type_kind, restart_table, gate_table, wall_posts,\n"
                ";  floor_limit_list, hud_glyphs, overlay_glyphs come from STGn.DAT: src/vp.s)\n")
        f.writelines(equs)
    with open(os.path.join(DATA, "vptab.i"), "w") as f:
        f.write("; generated by tools-py/make_vp.py --render: do not edit\n"
                "; tables of the original, copied from VP.DAT at the start (bss)\n")
        f.write("vp_tables:\nvp_id:\tds.l\t1\n")
        for name, data, comment in tables:
            f.write(f"{name}:\tds.b\t{len(data)}" + (f"\t\t; {comment}" if comment else "") + "\n")

    s1 = built[1]
    sets1 = s1[3]["sets"]
    tab_max = {n: max(built[s][3]["tabs"][n] for s in STAGES) for n in STG_COPY}
    with open(os.path.join(DATA, "vp.i"), "w") as f:
        f.write("; generated by tools-py/make_vp.py --render: do not edit\n")
        f.write(f"VP_SIZE\t\tequ\t{buf_size}\t\t; buffer: a stage (STGn.DAT), then VP.DAT\n")
        f.write(f"VP_STG_MAX\tequ\t{stg_max}\t\t; stage area (in-place decompression)\n")
        f.write(f"VP_TABLES\tequ\t{tab_offset}\t\t; tables of vptab.i: to copy into the bss\n")
        f.write(f"VP_TABLES_SIZE\tequ\t{len(tab_blob)}\n")
        f.write(f"VP_STAGES\tequ\t{max(s for s in STAGES if s != END_STAGE)}\t\t; stages: 1..VP_STAGES\n")
        f.write(f"VP_END_STAGE\tequ\t{END_STAGE}\t\t; the ending's file (STG8.DAT)\n")
        f.write(f"VP_DATA_VERSION\tequ\t{DATA_VERSION}\t\t; contents of the data files (part of VP_ID)\n")
        f.write("; stage file header (longs, offsets from the buffer)\n")
        for i, name in enumerate(STG_HDR):
            if name not in ("NSEC", "SECTAB") or (max_colors <= 15 and PAL_SECTIONS > 1):
                f.write(f"SH_{name}\tequ\t{4 * i}\n")
        f.write(f"VP_PAL\t\tequ\t{fixed['PAL']}\t\t; Videl palette (1024 bytes)\n")
        f.write(f"VP_BANK\t\tequ\t{fixed['BANK']}\t\t; tile bank\n")
        f.write(f"VP_TILE_BYTES\tequ\t{tile_bytes}\t\t; bytes per tile "
                f"({n_planes}p + mask, 16 rows)\n")
        f.write(f"VP_ROW_BYTES\tequ\t{tile_row_bytes}\t\t; bytes per tile row\n")
        f.write(f"VP_NPLANES\tequ\t{n_planes}\n")
        if max_colors <= 15 and PAL_SECTIONS > 1:
            f.write("VP_SECTIONS\tequ\t1\t\t; palettes per section (SH_NSEC, SH_SECTAB)\n")
        if DEBRIS:
            f.write("VP_DEBRIS\tequ\t1\t\t; the debris of the objects (table $20008)\n")
        f.write(f"VP_FLOOR_ROWS\tequ\t{FLOOR_ROWS}\t\t; rows of 16 px (the image wraps)\n")
        f.write(f"VP_FLOOR_Y0\tequ\t{NG_FLOOR_Y0 + Y_CROP}\t\t; image row on line 0 = Y0 - pos/2\n")
        pl_ox = (SCR_W - 32) // 2
        pl_oy = SCR_H - 48
        f.write(f"VP_PL_OX\tequ\t{pl_ox}\t\t; player origin X (top-left of its box)\n")
        f.write(f"VP_PL_OY\tequ\t{pl_oy}\t\t; player origin Y\n")
        for name in common_sets:
            label, frames, (ax, ay) = common_sets[name]
            f.write(f"VP_{name}\t\tequ\t{fixed[name]}\t\t; {label}: frame offsets.w then lists\n")
            f.write(f"VP_{name}_FRAMES\tequ\t{len(frames)}\n")
            f.write(f"VP_{name}_AX\tequ\t{ax}\t\t; anchor in frame 0\n")
            f.write(f"VP_{name}_AY\tequ\t{ay}\n")
        f.write(f"VP_KINDS_MAX\tequ\t{max(built[s][1]['NKINDS'] for s in STAGES)}\n")
        D = lambda off: struct.unpack_from(">H", p_rom, 0x2002C + off)[0]
        for nm, off in (("SHOT", 2), ("CHARGE1", 4), ("CHARGE2", 6), ("CHARGE3", 8), ("CHARGE4", 10),
                        ("BOMB1", 0x10), ("BOMB2", 0x18), ("MISSILE", 0x20), ("BLAST", 0x22)):
            f.write(f"VP_DMG_{nm}\tequ\t{D(off)}\t\t; damage ($2002C + ${off:X})\n")
        for nm, gid in (("PLAYER", 1), ("OPTION", 0x41), ("BOMB1", 0x58), ("BOMB2", 0x59),
                        ("MISSILE", 0x43), ("ESHOT", ESHOT_GID)):
            bv = struct.unpack_from(">I", p_rom, 0x18200 + 4 * gid)[0]
            f.write(f"VP_BOX_{nm}_V\tequ\t{bv >> 16}\t\t; hit box graphic ${gid:02X} ($18200)\n"
                    f"VP_BOX_{nm}_U\tequ\t{bv & 0xFFFF}\n")
        sb = struct.unpack_from(">I", p_rom, 0x18200 + 4 * 5)[0] & 0xFFFFFF   # shots: per frame
        for nm, fr in (("SHOT", 1), ("CHARGE12", 27), ("CHARGE34", 34)):
            bv = struct.unpack_from(">I", p_rom, sb + 4 * fr)[0]
            f.write(f"VP_BOX_{nm}_V\tequ\t{bv >> 16}\t\t; shot box (frame {fr})\n"
                    f"VP_BOX_{nm}_U\tequ\t{bv & 0xFFFF}\n")
        f.write(f"VP_SHIELD_HITS\tequ\t{struct.unpack_from('>H', p_rom, 0x2002C + 0x28)[0]}\t\t; shield hit count ($2002C + $28)\n")
        f.write(f"VP_ROM\t\tequ\t{rom_offset}\t\t; copy of the P-ROM ${ROM_BASE:06X}-${ROM_END - 1:06X}\n")
        f.write(f"VP_ROM_BASE\tequ\t${ROM_BASE:X}\t\t; its address in the original\n")
        f.write(f"VP_TRIG\t\tequ\t{trig_offset}\t\t; copy of the P-ROM ${TRIG_BASE:06X}-${TRIG_END - 1:06X}\n")
        for nm, o in go_offs.items():
            f.write(f"VP_GO_{nm}\tequ\t{go_offset + o}\t\t; game over scene\n")
        f.write(f"VP_GO_NFRAMES\tequ\t{go_nframes}\n")
        if go_planes != n_planes:
            f.write(f"VP_GO_NPLANES\tequ\t{go_planes}\t\t; game over scene (background, letters)\n")
        for nm, o in ti_offs.items():
            f.write(f"VP_TI_{nm}\tequ\t{ti_offset + o}\t\t; title screens\n")
        for nm, o in a0_offs.items():
            f.write(f"VP_A0_{nm}\tequ\t{a0_offset + o}\t\t; launch area\n")
        f.write(f"VP_A0_COLS\tequ\t{a0_info['cols']}\nVP_A0_LOOP\tequ\t{a0_info['loop']}\n"
                f"VP_A0_LOOPW\tequ\t{a0_info['loopw']}\nVP_A0_BCOLS\tequ\t{a0_info['bcols']}\n"
                f"VP_A0_NPAIRS\tequ\t{a0_info['npairs']}\t\t; base: opaque pairs, masked pairs\n"
                f"VP_A0_NMASKED\tequ\t{a0_info['nmasked']}\n"
                f"VP_A0_OPAQUE\tequ\t{a0_info['opaque']}\t\t; positions: the base hides all up to, gone from\n"
                f"VP_A0_BEND\tequ\t{a0_info['base_end']}\n")
        f.write(f"VP_HUD_COLOR\tequ\t{hud_color}\t\t; HUD band: text colour (reserved entry)\n")
        if HUD_RASTER:
            f.write("VP_HUD_RASTER\tequ\t1\t\t; the HUD band in a palette of its own (hud_pal)\n")
        f.write(f"VP_HUD_BG\tequ\t{hud_bg}\t\t; HUD band: background colour (reserved entry)\n")
        f.write(f"SET_PARTS\tequ\t{SET_PARTS}\t\t; first word of a compound frame: count.w, then\n"
                "\t\t\t\t; dy.w (1/16 px, up), list.w (from itself) per part\n")
        f.write(f"VP_SCREEN_Y0\tequ\t{NG_SCREEN_Y0 - Y_CROP}\t\t; anchor Y = Y0 - (v-u)/32\n")
        f.write(f"VP_SCROLL_START\tequ\t{SCROLL_START}\t\t; camera pos at stage start (px)\n")
        f.write("; stage tables copied into the program (stage_load): sizes in bytes\n")
        for n in STG_COPY:
            f.write(f"VP_{n.upper()}_SIZE\tequ\t{tab_max[n]}\n")
        f.write(f"VP_NPALS\tequ\t1\n")
        f.write(f"VP_PAGES\tequ\t1\n")
        f.write(f"RENDER_MODE\tequ\t1\n")

    # identity of the data layout: what the program was assembled with must be what the
    # files were made with (VP_ID, first long of the tables)
    vp_id = zlib.crc32("".join(
        line.split(";")[0] for n in ("vp.i", "vpkinds.i", "vptab.i")
        for line in open(os.path.join(DATA, n))).encode())
    with open(os.path.join(DATA, "vp.i"), "a") as f:
        f.write(f"VP_ID\t\tequ\t${vp_id:08X}\t; layout of the data files\n")
        f.write(f"VP_PLAY_H\tequ\t{PLAY_H}\t\t; lines of the game, the HUD band below\n"
                f"VP_Y_CROP\tequ\t{Y_CROP}\t\t; the original's line shown on line 0\n")
    o = tab_offset - stg_max
    common[o:o + 4] = struct.pack(">L", vp_id)
    print(f"Data layout {vp_id:08X}")
    for s in STAGES:
        lzb(built[s][0], f"STG{s}.DAT")
    lzb(bytes(common), "VP.DAT")
    with open(os.path.join(HD, "VPID.DAT"), "wb") as f:     # (read first by the program)
        f.write(struct.pack(">L", vp_id))

    # for the converter in C: the palettes' recipes, the layout
    # (6 planes: recipe.h; 4 planes: recipe4.h, its names ending in 4; both in the converter)
    sfx = "" if n_planes == 6 else f"_p{n_planes}"
    with open(os.path.join(DATA, f"recipe{sfx.replace('_p', '')}.h"), "w") as f:
        f.write("/* generated by tools-py/make_vp.py: do not edit.  Our choices of colours: per stage, per\n"
                " * distinct colour (in the order the converter meets them), its palette entry, its weight;\n"
                " * 4 planes: the fixed centres (distinct colour.w, entry, weight), the launch area (per colour\n"
                " * sorted: entry, weight) */\n")
        f.write(f"#define VP_LAYOUT{sfx.upper()} 0x{vp_id:08X}ul\n")
        def carray(name, vals, n, per=24):
            f.write(f"#define {name.upper()}_N {n}\nstatic const unsigned char {name}[] = {{\n")
            for i in range(0, len(vals), per):
                f.write("\t" + " ".join(f"{v}," for v in vals[i:i + per]) + "\n")
            f.write("\t0\n};\n")
        for s in STAGES:
            r = built[s][3]["recipe"]
            carray(f"recipe{s}{sfx}", [v for cw in r for v in cw], len(r))
            if sfx:
                fr = built[s][3]["fix_recipe"]
                carray(f"fixrec{s}{sfx}", [v for i, e, w in fr for v in (i >> 8, i & 255, e, w)], len(fr))
        if sfx:
            carray(f"a0rec{sfx}", [v for cw in a0_info["recipe"] for v in cw], len(a0_info["recipe"]))

    # VM self-test cases (VMT.PRG, stage 1) and the same list for tools-py/vmt_compare.py
    vmt_stage = next((int(a.split("=")[1]) for a in sys.argv if a.startswith("--vmt-stage=")), 1)
    vmt_cases = built[vmt_stage][3]["vmt"]
    with open(os.path.join(DATA, "vmt.i"), "w") as f:
        f.write("; generated by tools-py/make_vp.py --render: do not edit\n")
        f.write(f"; VM self-test (stage {vmt_stage}): kind.w param.w u.w v.w angle.w player v.w u.w frames.w camera.l\n")
        f.write(f"VMT_STAGE\tequ\t{vmt_stage}\n")
        f.write(f"VMT_NCASES\tequ\t{len(vmt_cases)}\n")
        f.write(f"VMT_RECORDS\tequ\t{sum(c['frames'] for c in vmt_cases)}\n")
        f.write("vmt_cases:\n")
        for c in vmt_cases:
            f.write(f"\tdc.w\t{c['kind']},{c['param']},{c['u']},{c['v']},{c['angle']},"
                    f"{c['pv']},{c['pu']},{c['frames']}\n\tdc.l\t{c['pos16']}\n")
    with open(os.path.join(DATA, "vmt_cases.json"), "w") as f:
        json.dump(vmt_cases, f)
    print("Done.")


if __name__ == "__main__":
    if "--sprites" in sys.argv:
        main_sprites()
    elif "--render" in sys.argv:
        main_render()
    else:
        main()
