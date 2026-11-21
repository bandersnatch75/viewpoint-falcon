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
WAVE_KINDS = {0x03: 0, 0x0A: 1}     # type -> enemy kind (0 = red-eye disc, 1 = saucer)
SCROLL_START = 160                  # a6+$A12 at stage start (stage index > 0)
SCROLL_SPEED = 0.5                  # units per original frame (a6+$CF0 = $8000)
NG_HZ = 59.185
PATH_FRAMES = 1500                  # simulated original frames per path (~25 s)
PLAYER_VU = (1296, 1264)            # player (v, u) assumed by path tests: ship centre
NG_SCREEN_Y0 = 181                  # object anchor y = 181 - (v-u)/32 (measured in MAME)


def stage_waves(p_rom, stage):
    """(tick, u0, v0, kind, type, param) per spawn, sorted by tick.

    Timing comes from the record pos (scroll counter at constant speed).
    Spawn position as the original sets it ($E0A6, measured in MAME):
    u = 2u, v = 16v in 1/16 pixel, relative to the camera (lateral camera 0).
    """
    import vp_waves
    _, _, recs = vp_waves.stage_records(p_rom, stage)
    out = []
    for r in recs:
        kind = WAVE_KINDS.get(r["type"])
        if kind is None or r["flags"] & 0x00F3:
            continue
        frames = (r["pos"] - SCROLL_START) / SCROLL_SPEED
        tick = max(0, round(frames / NG_HZ * 50))
        out.append((tick, 2 * (r["u"] & ~7), 16 * r["v"], kind, r["type"], r["param"]))
    out.sort(key=lambda w: w[0])
    return out


def path_stream(p_rom, typ, param):
    """Run-length (count, du, dv) per original frame; count 0 = forever."""
    import vp_paths
    out, _ = vp_paths.simulate(p_rom, typ, param, PATH_FRAMES, PLAYER_VU)
    prev = (0, 0)
    deltas = []
    for v, u, _, _ in out:
        d = (u - prev[1], v - prev[0])
        assert -128 <= d[0] < 128 and -128 <= d[1] < 128, f"path {typ:#x}/{param:#x}: delta {d}"
        deltas.append(d)
        prev = (v, u)
    runs = []
    for d in deltas:
        if runs and tuple(runs[-1][1:]) == d and runs[-1][0] < 255:
            runs[-1][0] += 1
        else:
            runs.append([1, *d])
    runs[-1][0] = 0                     # last velocity is kept for ever
    data = bytearray()
    for c, du, dv in runs:
        data += struct.pack(">Bbb", c, du, dv)
    return data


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
    pal_data = open(PALETTES_BIN, "rb").read()
    scb1 = open(SCB1_BIN, "rb").read()
    scb3 = open(SCB3_BIN, "rb").read()
    scb4 = open(SCB4_BIN, "rb").read()
    sprlist = open(SPRLIST_BIN, "rb").read()

    # --- Parse sprite list (active sprites, in priority order) ---
    active_order = []
    for i in range(127):
        if i * 2 + 2 > len(sprlist):
            break
        v = struct.unpack_from(">H", sprlist, i * 2)[0]
        sn = v & 0x1FF
        if sn == 0:
            break
        active_order.append(sn)
    active_set = set(active_order)
    print(f"Active sprites: {len(active_order)}")

    # --- Parse SCB3/SCB4 for all sprites ---
    spr_info = {}
    for s in range(381):
        v3 = struct.unpack_from(">H", scb3, s * 2)[0]
        v4 = struct.unpack_from(">H", scb4, s * 2)[0]
        spr_info[s] = {
            "sticky": (v3 >> 6) & 1,
            "height": (v3 & 0x3F) + 1,
            "y_raw": (v3 >> 7) & 0x1FF,
            "x_raw": (v4 >> 7) & 0x1FF,
        }

    # --- Build chains (only active sprites) ---
    chains = []
    cur = None
    for s in range(381):
        info = spr_info[s]
        if not info["sticky"]:
            if cur:
                chains.append(cur)
            if s not in active_set:
                cur = None
                continue
            cur = {
                "head": s,
                "y_raw": info["y_raw"],
                "height": info["height"],
                "x_raw": info["x_raw"],
                "sprites": [s],
            }
        elif cur:
            if s not in active_set:
                continue
            cur["sprites"].append(s)
    if cur:
        chains.append(cur)

    active_chains = [c for c in chains if c["y_raw"] != 0 or c["height"] != 1]
    print(f"Active chains: {len(active_chains)}")

    # --- Identify used palettes, build Falcon palette mapping ---
    used_pals = set()
    for chain in active_chains:
        for s in chain["sprites"]:
            for t in range(chain["height"]):
                off = s * 128 + t * 4
                if off + 4 > len(scb1):
                    break
                tn = struct.unpack_from(">H", scb1, off)[0]
                attr = struct.unpack_from(">H", scb1, off + 2)[0]
                if tn != 0:
                    used_pals.add((attr >> 8) & 0xFF)
    # Ship palette (tiles 79-82 from C-ROM, not in active sprite list)
    SHIP_PAL = 48
    used_pals.add(SHIP_PAL)
    # Projectile uses a custom tile with ship palette (no extra palette needed)
    # Enemy: tile 707, palette 66 (disc saucer with red center)
    ENEMY_PAL = 66
    ENEMY_TILE = 707
    used_pals.add(ENEMY_PAL)
    # Green-dome saucer (type $0A): graphic $0C frame 0, palette from the P-ROM
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import vp_waves
    p_rom = vp_waves.load_prom()
    SAUCER_GID = 0x0C
    sc_cols, sc_rows, sc_tiles, sc_anchor, sc_pal = rom_graphic(p_rom, SAUCER_GID, 0)
    # Red-eye disc: our tile 707 is the top (sprite) tile of graphic $0B frame 1
    DISC_GID = 0x0B
    _, _, disc_tiles, disc_anchor, _ = rom_graphic(p_rom, DISC_GID, 1)
    assert disc_tiles[0] == ENEMY_TILE
    # Small explosion: graphic $4E (12 frames), palette from the P-ROM
    EXPL_GID = 0x4E
    expl_frames = [rom_graphic(p_rom, EXPL_GID, f) for f in range(rom_frame_count(p_rom, EXPL_GID))]
    ex_pal = expl_frames[0][4]

    # Assign palette slots (0-based, deduplicated by color data)
    ng_pal_key = {}
    for p in range(256):
        ng_pal_key[p] = tuple(
            struct.unpack_from(">H", pal_data, (p * 16 + j) * 2)[0]
            for j in range(16)
        )
    key_to_slot = {}
    slot_rgb = []
    pal_slot = {}
    for p in sorted(used_pals):
        key = ng_pal_key[p]
        if key not in key_to_slot:
            slot = len(key_to_slot)
            key_to_slot[key] = slot
            slot_rgb.append([ng_to_rgb(w) for w in key])
        pal_slot[p] = key_to_slot[key]
    sc_key = tuple(sc_pal)
    if sc_key not in key_to_slot:
        key_to_slot[sc_key] = len(key_to_slot)
        slot_rgb.append([ng_to_rgb(w) for w in sc_key])
    saucer_slot = key_to_slot[sc_key]
    ex_key = tuple(ex_pal)
    if ex_key not in key_to_slot:
        key_to_slot[ex_key] = len(key_to_slot)
        slot_rgb.append([ng_to_rgb(w) for w in ex_key])
    expl_slot = key_to_slot[ex_key]
    n_slots = len(key_to_slot)
    print(f"Palette slots: {n_slots} (from {len(used_pals)} NG palettes + saucer + explosion)")

    # Build Falcon palette and color remapping
    max_colors = (1 << n_planes) - 1  # non-zero indices available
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

    # --- Build render command lists ---
    # All active chains are background (floor + floor decorations).
    # The ship is NOT in the active sprite list; its tiles (79-82, pal 48)
    # are extracted directly from the C-ROMs.
    bg_cmds = []
    for ci, chain in enumerate(reversed(active_chains)):
        y_ng = 496 - chain["y_raw"]
        h = chain["height"]
        x_head = chain["x_raw"]
        if x_head >= 0x1E0:
            x_head -= 512

        for col_idx, s in enumerate(chain["sprites"]):
            x_pos = x_head + col_idx * 16
            for t in range(h):
                off = s * 128 + t * 4
                if off + 4 > len(scb1):
                    break
                tn = struct.unpack_from(">H", scb1, off)[0]
                attr = struct.unpack_from(">H", scb1, off + 2)[0]
                if tn == 0:
                    continue
                pal_idx = (attr >> 8) & 0xFF
                hf = attr & 1
                vf = (attr >> 1) & 1
                p_slot = pal_slot.get(pal_idx, 0)
                bank_idx = add_tile(tn, p_slot, hf, vf)
                y_scr = y_ng + t * 16 - Y_CROP
                if -15 <= y_scr < SCR_H and -15 <= x_pos < SCR_W:
                    bg_cmds.append((x_pos, y_scr, bank_idx))

    # Player ship: tiles 79-82 from C-ROM, palette 48, 2x2 grid (32x32 px)
    SHIP_TILES = [(79, 0, 0), (80, 0, 16), (81, 16, 0), (82, 16, 16)]
    ship_slot = pal_slot[SHIP_PAL]
    pl_cmds = []
    for tile_code, dx, dy in SHIP_TILES:
        bank_idx = add_tile(tile_code, ship_slot, 0, 0)
        pl_cmds.append((dx, dy, bank_idx))
    print(f"Ship: 4 tiles from C-ROM (codes 79-82, pal {SHIP_PAL})")

    # Projectile: hand-drawn 6x6 diamond (bright white, ci=8 in ship palette)
    # Centered in the 16x16 tile at (5,5)-(10,10)
    proj_pix = np.zeros((16, 16), dtype=np.uint8)
    diamond = [
        (7, 5), (8, 5),
        (6, 6), (7, 6), (8, 6), (9, 6),
        (5, 7), (6, 7), (7, 7), (8, 7), (9, 7), (10, 7),
        (5, 8), (6, 8), (7, 8), (8, 8), (9, 8), (10, 8),
        (6, 9), (7, 9), (8, 9), (9, 9),
        (7, 10), (8, 10),
    ]
    for x, y in diamond:
        proj_pix[y, x] = 8  # ci=8 = white in palette 48
    proj_bank_idx = len(tile_bank_map)
    tile_bank_map[("proj_custom", 0, 0, 0)] = proj_bank_idx
    for row in range(16):
        bits = proj_pix[row]
        mask_word = 0
        for p in range(n_planes):
            word = 0
            for x in range(16):
                ci = color_remap.get((pal_slot[SHIP_PAL], int(bits[x])), 0)
                if (ci >> p) & 1:
                    word |= 1 << (15 - x)
            tile_bank_data += struct.pack(">H", word)
        for x in range(16):
            ci = color_remap.get((pal_slot[SHIP_PAL], int(bits[x])), 0)
            if ci != 0:
                mask_word |= 1 << (15 - x)
        tile_bank_data += struct.pack(">H", mask_word)
    print(f"Projectile: custom 6x6 diamond -> bank {proj_bank_idx}")

    # Enemy tile (single 16x16 tile)
    enemy_slot = pal_slot[ENEMY_PAL]
    enemy_bank_idx = add_tile(ENEMY_TILE, enemy_slot, 0, 0)
    print(f"Enemy: tile {ENEMY_TILE} pal {ENEMY_PAL} -> bank {enemy_bank_idx}")

    saucer_cmds = []
    for i, t in enumerate(sc_tiles):
        c, r = divmod(i, sc_rows)
        saucer_cmds.append((c * 16, r * 16, add_tile(t, saucer_slot, 0, 0)))
    print(f"Saucer: gid {SAUCER_GID:#x} {sc_cols}x{sc_rows} tiles "
          + " ".join(f"{t:#x}" for t in sc_tiles))

    waves = stage_waves(p_rom, 1)
    print(f"Stage 1 waves: {len(waves)} spawns, last at tick {waves[-1][0]}")

    # Paths: one run-length velocity stream per (type, param) used
    path_off = {}
    path_data = bytearray()
    for w in waves:
        key = (w[4], w[5])
        if key not in path_off:
            path_off[key] = len(path_data)
            path_data += path_stream(p_rom, *key)
    print(f"Paths: {len(path_off)} streams, {len(path_data)} bytes")

    # Explosion frames: command lists relative to the anchor
    expl_lists = []
    for cols, rows, tiles, (ax, ay), _ in expl_frames:
        cmds = []
        for i, t in enumerate(tiles):
            c, r = divmod(i, rows)
            cmds.append((c * 16 - ax, r * 16 - ay, add_tile(t, expl_slot, 0, 0)))
        expl_lists.append(cmds)
    print(f"Explosion: gid {EXPL_GID:#x}, {len(expl_lists)} frames, "
          f"{sum(len(c) for c in expl_lists)} tiles")

    n_bank = len(tile_bank_map)
    n_cmds = len(bg_cmds) + len(pl_cmds)
    print(f"Tile bank: {n_bank} tiles, {len(tile_bank_data)} bytes "
          f"({len(tile_bank_data) // 1024} KB)")
    print(f"Render commands: {n_cmds} visible tiles")

    # Player commands are already relative to (0,0) top-left
    pl_cmds_rel = pl_cmds
    # Place ship at center-bottom of screen initially
    pl_ox = (SCR_W - 32) // 2
    pl_oy = SCR_H - 48

    print(f"  Background: {len(bg_cmds)} tiles")
    print(f"  Player: {len(pl_cmds_rel)} tiles, default pos ({pl_ox},{pl_oy})")

    # --- Pack command lists ---
    bg_data = bytearray()
    for x, y, idx in bg_cmds:
        bg_data += struct.pack(">hhH", x, y, idx)
    bg_data += struct.pack(">h", 0x7FFF)

    pl_data = bytearray()
    for x, y, idx in pl_cmds_rel:
        pl_data += struct.pack(">hhH", x, y, idx)
    pl_data += struct.pack(">h", 0x7FFF)

    sc_data = bytearray()
    for x, y, idx in saucer_cmds:
        sc_data += struct.pack(">hhH", x, y, idx)
    sc_data += struct.pack(">h", 0x7FFF)

    wv_data = bytearray()
    for tick, u0, v0, kind, typ, param in waves:
        wv_data += struct.pack(">HhhHH", tick, u0, v0, kind, path_off[(typ, param)])
    wv_data += struct.pack(">H", 0x7FFF)

    # explosion: offset table (words, relative to its start) then the lists
    ex_data = bytearray()
    ex_lists = bytearray()
    for cmds in expl_lists:
        ex_data += struct.pack(">H", 2 * len(expl_lists) + len(ex_lists))
        for x, y, idx in cmds:
            ex_lists += struct.pack(">hhH", x, y, idx)
        ex_lists += struct.pack(">h", 0x7FFF)
    ex_data += ex_lists

    # --- Write output ---
    pal_size = len(videl_pal)
    bank_size = len(tile_bank_data)
    bg_offset = pal_size + bank_size
    pl_offset = bg_offset + len(bg_data)
    sc_offset = pl_offset + len(pl_data)
    wv_offset = sc_offset + len(sc_data)
    ex_offset = wv_offset + len(wv_data)
    pa_offset = ex_offset + len(ex_data)
    tile_bytes = tile_row_bytes * 16

    raw_path = os.path.join(DATA, "vp.bin")
    with open(raw_path, "wb") as f:
        f.write(videl_pal)
        f.write(tile_bank_data)
        f.write(bg_data)
        f.write(pl_data)
        f.write(sc_data)
        f.write(wv_data)
        f.write(ex_data)
        f.write(path_data)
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
        f.write(f"VP_BG_CMDS\tequ\t{bg_offset}\t\t; background command list\n")
        f.write(f"VP_BG_NCMDS\tequ\t{len(bg_cmds)}\t\t; background tile draws\n")
        f.write(f"VP_PL_CMDS\tequ\t{pl_offset}\t\t; player command list (relative)\n")
        f.write(f"VP_PL_NCMDS\tequ\t{len(pl_cmds)}\t\t; player tile draws\n")
        f.write(f"VP_PL_OX\tequ\t{pl_ox}\t\t; player origin X\n")
        f.write(f"VP_PL_OY\tequ\t{pl_oy}\t\t; player origin Y\n")
        f.write(f"VP_CMDS\t\tequ\t{bg_offset}\t\t; (compat) first command list\n")
        f.write(f"VP_NCMDS\tequ\t{n_cmds}\t\t; total tile draws\n")
        f.write(f"VP_PROJ_TILE\tequ\t{proj_bank_idx}\t\t; projectile bank index\n")
        f.write(f"VP_ENEMY_TILE\tequ\t{enemy_bank_idx}\t\t; enemy bank index\n")
        f.write(f"VP_SAUCER_CMDS\tequ\t{sc_offset}\t\t; saucer command list (relative)\n")
        f.write(f"VP_DISC_AX\tequ\t{disc_anchor[0]}\t\t; disc anchor in its sprite\n")
        f.write(f"VP_DISC_AY\tequ\t{disc_anchor[1]}\n")
        f.write(f"VP_SAUCER_AX\tequ\t{sc_anchor[0]}\t\t; saucer anchor in its sprite\n")
        f.write(f"VP_SAUCER_AY\tequ\t{sc_anchor[1]}\n")
        f.write(f"VP_EXPL\t\tequ\t{ex_offset}\t\t; explosion: frame offsets.w then lists\n")
        f.write(f"VP_EXPL_FRAMES\tequ\t{len(expl_lists)}\t\t; explosion frames\n")
        f.write(f"VP_PATHS\tequ\t{pa_offset}\t\t; path streams: count.b du.b dv.b\n")
        f.write(f"VP_WAVES\tequ\t{wv_offset}\t\t; stage 1 waves: tick.w u.w v.w kind.w path.w\n")
        f.write(f"VP_NWAVES\tequ\t{len(waves)}\t\t; spawns in stage 1\n")
        f.write(f"VP_WAVE_LAST\tequ\t{waves[-1][0]}\t\t; tick of the last spawn\n")
        f.write(f"VP_SCREEN_Y0\tequ\t{NG_SCREEN_Y0 - Y_CROP}\t\t; anchor Y = Y0 - (v-u)/32\n")
        f.write(f"VP_BG_PX\tequ\t320\t\t; background X repeat period\n")
        f.write(f"VP_BG_PY\tequ\t144\t\t; background Y repeat period\n")
        f.write(f"VP_NPALS\tequ\t1\n")
        f.write(f"VP_PAGES\tequ\t1\n")
        f.write(f"RENDER_MODE\tequ\t1\n")

    print(f"VP.DAT: {os.path.getsize(dat_path)} bytes (compressed)")
    print("Done.")


if __name__ == "__main__":
    if "--sprites" in sys.argv:
        main_sprites()
    elif "--render" in sys.argv:
        main_render()
    else:
        main()
