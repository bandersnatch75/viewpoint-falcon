#!/usr/bin/env python3
"""Data converter for the Viewpoint prototype (src/vp.s).

Reads Neo Geo C-ROM tiles from MAME ROM files (051-c1.c1, 051-c2.c2),
loads palettes from a MAME capture (assets/extracted/palettes.bin) or
falls back to P-ROM heuristic, converts tiles to Falcon 8-bit interleaved
planes format and packs them into VP.DAT (compressed by lzb).
Shared constants go to build/data/vp.i.

Usage: make_vp.py   (called by the Makefile)
"""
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


def rom_frame_count(p_rom, gid):
    L = lambda a: struct.unpack_from(">I", p_rom, a)[0]
    W = lambda a: struct.unpack_from(">H", p_rom, a)[0]
    return W(L(L(0x40000) + gid * 4) & 0xFFFFFF)


# Stage spawn table -> Falcon wave list (see docs/analysis.md, "Stage spawn tables")
# Enemy kinds: stage 1 types handled (order = kind number).  Composite types
# (boss $06, tank $0C, cannons $0F), the $FF formation scripts and records
# placed with u & 3 = 1 or 3 are not handled yet.
KIND_TYPES = [0x03, 0x0A, 0x11, 0x13, 0x24, 0x0B, 0x04, 0x08, 0x2C, 0x2D, 0x2E,
              0x36, 0x37, 0x4E, 0x4F]
KIND_AIR, KIND_GROUND, KIND_SCENERY = 0, 1, 2   # draw order / collision class
SCROLL_START = 160                  # a6+$A12 at stage start (stage index > 0)
SCROLL_SPEED = 0.5                  # units per original frame (a6+$CF0 = $8000)
NG_HZ = 59.185
PATH_FRAMES = 1500                  # simulated original frames per object (~25 s)
PLAYER_VU = (1296, 1264)            # player (v, u) assumed by path tests: ship centre
NG_SCREEN_Y0 = 181                  # object anchor y = 181 - (v-u)/32 (measured in MAME)
HUD_RESERVED = 2                    # palette entries kept for the HUD band
HUD_FG_RGB = (232, 232, 232)
HUD_BG_RGB = (16, 16, 24)


def stage_waves(p_rom, stage):
    """(tick, u0, v0, kind, type, param) per spawn, sorted by tick.

    Timing comes from the record pos (scroll counter at constant speed).
    Spawn position, in 1/16 pixel relative to the camera (lateral camera 0),
    as measured in MAME: u & 3 = 0: u = 2u, v = 16v; u & 3 = 2 (map objects):
    world v = 2u + 8v + 8, world u = -2u + 8v, minus the camera (16 pos).
    """
    import vp_waves
    _, _, recs = vp_waves.stage_records(p_rom, stage)
    out = []
    for r in recs:
        if r["type"] not in KIND_TYPES or r["flags"] & 0x00F3:
            continue
        mode, u = r["u"] & 3, r["u"] & ~7
        if mode == 0:
            u0, v0 = 2 * u, 16 * r["v"]
        elif mode == 2:
            u0, v0 = -2 * u + 8 * r["v"], 2 * u + 8 * r["v"] + 8 - 16 * r["pos"]
        else:
            continue
        frames = (r["pos"] - SCROLL_START) / SCROLL_SPEED
        tick = max(0, round(frames / NG_HZ * 50))
        out.append((tick, u0, v0, KIND_TYPES.index(r["type"]), r["type"], r["param"]))
    out.sort(key=lambda w: w[0])
    return out


def simulate_object(p_rom, typ, param):
    """Per original frame: (du, dv, shown frame or -1), from vp_paths."""
    import vp_paths
    out, _ = vp_paths.simulate(p_rom, typ, param, PATH_FRAMES, PLAYER_VU, with_frames=True)
    prev = (0, 0)
    res = []
    for v, u, _, _, f in out:
        d = (u - prev[1], v - prev[0])
        res.append((d[0], d[1], f))
        prev = (v, u)
    return res


PATH_JUMP = 0xFF                    # path run count: one frame moved by du.w dv.w


def path_stream(sim):
    """Run-length (count, du, dv) per original frame; count 0 = forever.

    A move that does not fit in a byte is (PATH_JUMP, 0, 0, du.w, dv.w).
    """
    runs = []
    for du, dv, _ in sim:
        if not (-128 <= du < 128 and -128 <= dv < 128):
            runs.append([PATH_JUMP, du, dv])
        elif runs and runs[-1][0] < PATH_JUMP - 1 and runs[-1][1] == du and runs[-1][2] == dv:
            runs[-1][0] += 1
        else:
            runs.append([1, du, dv])
    if runs[-1][0] == PATH_JUMP:
        runs.append([1, 0, 0])
    runs[-1][0] = 0                     # last velocity is kept for ever
    data = bytearray()
    for c, du, dv in runs:
        if c == PATH_JUMP:
            data += struct.pack(">BBBhh", c, 0, 0, du, dv)
        else:
            data += struct.pack(">Bbb", c, du, dv)
    return data


def anim_stream(frames):
    """Run-length (count, frame) per original frame, ending in a loop.

    frames: set indices ($FF = nothing shown).  The final cycle is found
    (period up to 128) and replayed: entry (0, n) jumps back n entries,
    (0, 0) holds the last frame for ever.
    """
    def runs_of(seq):
        r = []
        for f in seq:
            if r and r[-1][1] == f and r[-1][0] < 255:
                r[-1][0] += 1
            else:
                r.append([1, f])
        return r
    n = len(frames)
    best = None
    for period in range(1, 129):
        start = n - period
        while start - 1 >= 0 and frames[start - 1] == frames[start - 1 + period]:
            start -= 1
        if start + 2 * period <= n and (best is None or start + period < best[0] + best[1]):
            best = (start, period)
    data = bytearray()
    if best is None or best[1] == 1:
        stop = best[0] + 1 if best else n
        runs = runs_of(frames[:stop])
        for c, f in runs:
            data += struct.pack(">BB", c, f)
        data += struct.pack(">BB", 0, 0)
        return data
    start, period = best
    head, loop = runs_of(frames[:start]), runs_of(frames[start:start + period])
    for c, f in head + loop:
        data += struct.pack(">BB", c, f)
    data += struct.pack(">BB", 0, len(loop))
    return data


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


def kind_info(p_rom, typ):
    """Graphic id, collision class and hit points of an object type."""
    import vp_waves
    s = vp_waves.type_script(p_rom, typ)
    assert p_rom[s] == 0, f"type {typ:#x}: composite script"
    flags = p_rom[s + 7]
    cls = KIND_SCENERY if flags & 2 else KIND_GROUND if flags & 1 else KIND_AIR
    return p_rom[s + 1], cls, max(1, p_rom[s + 3])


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

    # Enemy kinds: simulate every (type, param) of the stage, keep the frames shown
    waves = stage_waves(p_rom, 1)
    print(f"Stage 1 waves: {len(waves)} spawns, last at tick {waves[-1][0]}")
    sims = {}
    for w in waves:
        if (w[4], w[5]) not in sims:
            sims[(w[4], w[5])] = simulate_object(p_rom, w[4], w[5])
    kinds = []                      # (type, gid, class, hp, frames used)
    for k, typ in enumerate(KIND_TYPES):
        gid, cls, hp = kind_info(p_rom, typ)
        used = sorted({f for (t, _), sim in sims.items() if t == typ for _, _, f in sim if f >= 0})
        kinds.append((typ, gid, cls, hp, used))
        sets[f"K{k}"] = (f"type {typ:#04x} graphic {gid:#04x}",
                         [frame_tiles(p_rom, gid, f, pal_of) for f in used], (0, 0))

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

    # Streams per (type, param): velocity runs and animation runs (set indices)
    path_off, anim_off = {}, {}
    path_data, anim_data = bytearray(), bytearray()
    for (typ, param), sim in sims.items():
        used = kinds[KIND_TYPES.index(typ)][4]
        path_off[(typ, param)] = len(path_data)
        path_data += path_stream(sim)
        anim_off[(typ, param)] = len(anim_data)
        anim_data += anim_stream([used.index(f) if f >= 0 else 0xFF for _, _, f in sim])
    print(f"Paths: {len(path_off)} streams, {len(path_data)} bytes; "
          f"animations {len(anim_data)} bytes")

    # Collision box per kind: first shown frame, the top 2/3 for air objects
    kind_boxes = []
    for k, (typ, gid, cls, hp, used) in enumerate(kinds):
        tiles = sets[f"K{k}"][1][0]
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
    for tick, u0, v0, kind, typ, param in waves:
        wv_data += struct.pack(">HhhHHH", tick, u0, v0, kind, path_off[(typ, param)],
                               anim_off[(typ, param)])
    wv_data += struct.pack(">H", 0x7FFF)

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
    pa_offset = wv_offset + len(wv_data)
    an_offset = pa_offset + len(path_data)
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
        f.write(path_data)
        f.write(anim_data)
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
        f.write(f"VP_NKINDS\tequ\t{len(kinds)}\n")
        f.write(f"VP_ANIMS\tequ\t{an_offset}\t\t; animation streams: count.b frame.b\n")
        f.write(f"VP_PATHS\tequ\t{pa_offset}\t\t; path streams: count.b du.b dv.b\n")
        f.write(f"VP_WAVES\tequ\t{wv_offset}\t\t; stage 1 waves: tick.w u.w v.w kind.w path.w anim.w\n")
        f.write(f"VP_NWAVES\tequ\t{len(waves)}\t\t; spawns in stage 1\n")
        f.write(f"VP_WAVE_LAST\tequ\t{waves[-1][0]}\t\t; tick of the last spawn\n")
        f.write(f"VP_HUD_COLOR\tequ\t{hud_color}\t\t; HUD band: text colour (reserved entry)\n")
        f.write(f"VP_HUD_BG\tequ\t{hud_bg}\t\t; HUD band: background colour (reserved entry)\n")
        f.write(f"VP_SCREEN_Y0\tequ\t{NG_SCREEN_Y0 - Y_CROP}\t\t; anchor Y = Y0 - (v-u)/32\n")
        f.write(f"VP_SCROLL_START\tequ\t{SCROLL_START}\t\t; camera pos at stage start (px)\n")
        f.write(f"VP_NPALS\tequ\t1\n")
        f.write(f"VP_PAGES\tequ\t1\n")
        f.write(f"RENDER_MODE\tequ\t1\n")

    with open(os.path.join(DATA, "vpkinds.i"), "w") as f:
        f.write("; generated by tools-py/make_vp.py --render: do not edit\n")
        f.write("; per kind: set offset.l, box x.w y.w w.w h.w (from the anchor),"
                " class.w (0 air, 1 ground, 2 scenery), hit points.w\n")
        f.write("kind_table:\n")
        for k, ((typ, gid, cls, hp, used), box) in enumerate(zip(kinds, kind_boxes)):
            f.write(f"\tdc.l\tVP_K{k}\t\t\t; type {typ:#04x}\n")
            f.write(f"\tdc.w\t{box[0]},{box[1]},{box[2]},{box[3]},{cls},{hp}\n")

    print(f"VP.DAT: {os.path.getsize(dat_path)} bytes (compressed)")
    print("Done.")


if __name__ == "__main__":
    if "--sprites" in sys.argv:
        main_sprites()
    elif "--render" in sys.argv:
        main_render()
    else:
        main()
