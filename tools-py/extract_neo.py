#!/usr/bin/env python3
"""
Viewpoint Neo Geo -> Atari Falcon asset extractor.
Extracts sprites, palettes and audio from a .neo ROM file.

Output formats:
  - sprites.bin : chunky 4bpp tiles (8 bytes/row, 16 rows/tile = 128 bytes/tile)
  - sprites_tc.bin : pre-rendered 16-bit True Color tiles (Big Endian, Falcon format)
  - palettes.bin : 16-color palettes in Falcon 16-bit format (RRRRRGGGGGGBBBBB)
  - sprite_sheet.png : visual reference of all tiles
  - info.txt : stats about the extracted data
"""

import struct
import sys
import os

# ---------------------------------------------------------------------------
# NEO file parsing
# ---------------------------------------------------------------------------

def parse_neo_header(data):
    magic = data[0:4]
    if magic != b'NEO\x01':
        raise ValueError(f"Not a .neo file (magic: {magic})")

    sizes = struct.unpack_from('<6I', data, 4)
    names = ['P-ROM', 'S-ROM', 'M-ROM', 'V1-ROM', 'V2-ROM', 'C-ROM']

    info = {}
    offset = 0x1000  # header is 4096 bytes
    for name, size in zip(names, sizes):
        info[name] = {'offset': offset, 'size': size}
        offset += size

    # Game name
    info['name'] = data[0x2C:0x4C].decode('ascii', errors='replace').rstrip('\x00')
    info['manufacturer'] = data[0x4C:0x6C].decode('ascii', errors='replace').rstrip('\x00')

    return info

# ---------------------------------------------------------------------------
# C-ROM sprite tile decoder
# ---------------------------------------------------------------------------

def decode_all_tiles(c_data):
    """Decode byte-interleaved Neo Geo C-ROM to pixel arrays.

    .neo format: C1 and C2 ROMs interleaved byte-by-byte.
    C1 (odd ROM) holds bitplanes 0,1.  C2 (even ROM) holds bitplanes 2,3.

    Each tile = 128 interleaved bytes = 64 bytes from each ROM.
    Layout in each ROM (64 bytes/tile):
      bytes 0-31: right column (x 8-15), 16 rows x 2 bytes (bp0, bp1)
      bytes 32-63: left column (x 0-7), 16 rows x 2 bytes (bp0, bp1)
    """
    # De-interleave
    half = len(c_data) // 2
    c1 = bytearray(half)
    c2 = bytearray(half)
    for i in range(half):
        c1[i] = c_data[i * 2]
        c2[i] = c_data[i * 2 + 1]

    num_tiles = half // 64
    tiles = []

    for t in range(num_tiles):
        off = t * 64
        pixels = bytearray(16 * 16)  # row-major, 1 byte per pixel (0-15)

        # Right half (x 8-15)
        for row in range(16):
            bp0 = c1[off + row * 2]
            bp1 = c1[off + row * 2 + 1]
            bp2 = c2[off + row * 2]
            bp3 = c2[off + row * 2 + 1]
            base = row * 16 + 8
            for px in range(8):
                bit = 7 - px
                pixels[base + px] = ((bp0 >> bit) & 1) | \
                                    (((bp1 >> bit) & 1) << 1) | \
                                    (((bp2 >> bit) & 1) << 2) | \
                                    (((bp3 >> bit) & 1) << 3)

        # Left half (x 0-7)
        for row in range(16):
            bp0 = c1[off + 32 + row * 2]
            bp1 = c1[off + 32 + row * 2 + 1]
            bp2 = c2[off + 32 + row * 2]
            bp3 = c2[off + 32 + row * 2 + 1]
            base = row * 16
            for px in range(8):
                bit = 7 - px
                pixels[base + px] = ((bp0 >> bit) & 1) | \
                                    (((bp1 >> bit) & 1) << 1) | \
                                    (((bp2 >> bit) & 1) << 2) | \
                                    (((bp3 >> bit) & 1) << 3)

        tiles.append(pixels)

    return tiles

# ---------------------------------------------------------------------------
# P-ROM palette extraction
# ---------------------------------------------------------------------------

def neogeo_color_to_rgb(word):
    """Convert Neo Geo 16-bit color to RGB888.

    Neo Geo color format: DDR0G0B0 R3R2R1G3 G2G1B3B2 B1x
    Wait, the format is actually:
    Bit 15: Dark bit
    Bits 14-11: Red (R3 R2 R1 R0)
    Bits 10-7: Green (G3 G2 G1 G0)
    Bits 6-3: Blue (B3 B2 B1 B0)
    Bit 2-1: unused
    Bit 0: shared LSB (added to all channels)

    Actually the real format is:
    DR0G0B0 R321G321B321x
    Bit 15: Dark bit (makes color darker)
    Bit 14: R0 (LSB of red)
    Bit 13: G0 (LSB of green)
    Bit 12: B0 (LSB of blue)
    Bits 11-8: R4321
    Bits 7-4: G4321
    Bits 3-1: B432
    Bit 0: B1 (MSB area of blue)

    Let me use the correct format from neogeodev wiki.
    """
    # Neo Geo palette word:
    # Fedcba98 76543210
    # DRRGGGBB BRRGGBBB  ... no, this is complex.
    #
    # Correct format (from wiki):
    # Bit 15: Dark bit
    # Bit 14: Red bit 0
    # Bit 13: Green bit 0
    # Bit 12: Blue bit 0
    # Bits 11-8: Red bits 4-1
    # Bits 7-4: Green bits 4-1
    # Bits 3-0: Blue bits 4-1

    dark = (word >> 15) & 1
    r0 = (word >> 14) & 1
    g0 = (word >> 13) & 1
    b0 = (word >> 12) & 1
    r4321 = (word >> 8) & 0xF
    g4321 = (word >> 4) & 0xF
    b4321 = word & 0xF

    r = (r4321 << 1) | r0  # 5-bit red
    g = (g4321 << 1) | g0  # 5-bit green
    b = (b4321 << 1) | b0  # 5-bit blue

    if dark:
        r = r >> 1
        g = g >> 1
        b = b >> 1

    # Scale 5-bit to 8-bit
    r8 = (r << 3) | (r >> 2)
    g8 = (g << 3) | (g >> 2)
    b8 = (b << 3) | (b >> 2)

    return (r8, g8, b8)

def rgb_to_falcon_tc(r, g, b):
    """Convert RGB888 to Falcon 16-bit True Color (big endian).
    Falcon TC format: RRRRRGGGGGGBBBBB (same as standard RGB565)
    """
    r5 = r >> 3
    g6 = g >> 2
    b5 = b >> 3
    return (r5 << 11) | (g6 << 5) | b5

def extract_palettes(p_data):
    """Extract palette data from P-ROM.

    Neo Geo palettes are in VRAM at addresses 0x400000-0x401FFF (palette RAM).
    They're set up by the game code. We'll scan the P-ROM for palette data
    by looking for patterns that look like valid palette entries.

    Neo Geo has 256 palettes of 16 colors each = 8192 bytes total.
    The first color of each palette (index 0) is transparent.
    """
    # P-ROM is byte-swapped in .neo format
    p_swapped = bytearray(len(p_data))
    for i in range(0, len(p_data), 2):
        if i + 1 < len(p_data):
            p_swapped[i] = p_data[i + 1]
            p_swapped[i + 1] = p_data[i]

    # Scan for embedded palette data
    # Look for blocks of 32 bytes (16 words) that look like valid colors
    palettes = []

    # Common approach: look for palette load routines
    # Or simply scan for blocks where most words have reasonable color values
    candidates = []

    for offset in range(0, len(p_swapped) - 32, 2):
        # Check if this could be a 16-color palette (32 bytes)
        valid = True
        has_nonzero = False
        for i in range(16):
            word = struct.unpack_from('>H', p_swapped, offset + i * 2)[0]
            if word != 0:
                has_nonzero = True
            # Neo Geo color: bit 0 of the last nibble is often 0
            # Just check it looks reasonable (not all 0xFFFF)
            if word == 0xFFFF:
                valid = False
                break
        if valid and has_nonzero:
            colors = []
            for i in range(16):
                word = struct.unpack_from('>H', p_swapped, offset + i * 2)[0]
                colors.append(neogeo_color_to_rgb(word))
            # Heuristic: first color is often black/transparent
            if colors[0] == (0, 0, 0) or colors[0][0] + colors[0][1] + colors[0][2] < 50:
                # Check color variety
                unique = len(set(colors))
                if unique >= 4:
                    candidates.append((offset, colors, unique))

    # Sort by variety and take the best ones
    candidates.sort(key=lambda x: -x[2])

    # De-duplicate (remove overlapping palettes)
    seen_offsets = set()
    for offset, colors, _ in candidates:
        if any(abs(offset - s) < 32 for s in seen_offsets):
            continue
        seen_offsets.add(offset)
        palettes.append(colors)
        if len(palettes) >= 64:
            break

    # If we didn't find enough, add a default grayscale palette
    if not palettes:
        palettes.append([(i * 17, i * 17, i * 17) for i in range(16)])

    return palettes

# ---------------------------------------------------------------------------
# Output: Falcon-format sprite data
# ---------------------------------------------------------------------------

def tiles_to_chunky4(tiles):
    """Convert tiles to packed 4bpp chunky format.
    Each pixel = 4 bits, 2 pixels per byte (high nibble first).
    16 pixels/row = 8 bytes/row, 16 rows = 128 bytes/tile.
    """
    out = bytearray()
    for tile in tiles:
        for row in range(16):
            for col in range(0, 16, 2):
                hi = tile[row * 16 + col] & 0xF
                lo = tile[row * 16 + col + 1] & 0xF
                out.append((hi << 4) | lo)
    return out

def tiles_to_chunky8(tiles):
    """Convert tiles to 8bpp chunky (1 byte per pixel).
    256 bytes per tile (16x16).
    """
    out = bytearray()
    for tile in tiles:
        out.extend(tile)
    return out

def tiles_to_tc16(tiles, palette):
    """Pre-render tiles in Falcon 16-bit True Color.
    Uses the given palette to look up colors.
    512 bytes per tile (16x16 x 2 bytes).
    Big-endian (Falcon native).
    """
    # Build lookup table
    lut = []
    for r, g, b in palette:
        tc = rgb_to_falcon_tc(r, g, b)
        lut.append(struct.pack('>H', tc))
    # Pad to 16 entries
    while len(lut) < 16:
        lut.append(b'\x00\x00')

    out = bytearray()
    for tile in tiles:
        for px in tile:
            out.extend(lut[px & 0xF])
    return out

def palettes_to_falcon(palettes):
    """Convert palettes to Falcon 16-bit True Color format.
    Each palette = 16 words (32 bytes), big-endian.
    """
    out = bytearray()
    for pal in palettes:
        for r, g, b in pal:
            tc = rgb_to_falcon_tc(r, g, b)
            out.extend(struct.pack('>H', tc))
    return out

# ---------------------------------------------------------------------------
# PNG output (optional, requires Pillow)
# ---------------------------------------------------------------------------

def save_sprite_sheet(tiles, palettes, filename, cols=64):
    try:
        from PIL import Image
    except ImportError:
        print("  Pillow not available, skipping PNG export")
        return

    non_empty = []
    for i, tile in enumerate(tiles):
        if any(b != 0 for b in tile):
            non_empty.append(i)

    if not non_empty:
        print("  No non-empty tiles found")
        return

    pal = palettes[0] if palettes else [(i*17, i*17, i*17) for i in range(16)]

    rows = (len(non_empty) + cols - 1) // cols
    img = Image.new('RGB', (cols * 16, rows * 16), (0, 0, 0))
    pix = img.load()

    for idx, tile_id in enumerate(non_empty):
        tile = tiles[tile_id]
        cx = (idx % cols) * 16
        cy = (idx // cols) * 16
        for y in range(16):
            for x in range(16):
                c = tile[y * 16 + x]
                pix[cx + x, cy + y] = pal[c & 0xF]

    img.save(filename)
    print(f"  Sprite sheet: {filename} ({img.size[0]}x{img.size[1]}, {len(non_empty)} tiles)")

# ---------------------------------------------------------------------------
# V-ROM audio extraction
# ---------------------------------------------------------------------------

def extract_adpcm(v_data, filename):
    """Save raw ADPCM data. The Falcon DSP can decode ADPCM."""
    with open(filename, 'wb') as f:
        f.write(v_data)
    print(f"  ADPCM audio: {filename} ({len(v_data)} bytes)")

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main():
    if len(sys.argv) < 2:
        neo_file = '/Users/laurent/Downloads/Viewpoint.neo'
    else:
        neo_file = sys.argv[1]

    if len(sys.argv) < 3:
        out_dir = '/Users/laurent/Projets/viewpoint-falcon/assets'
    else:
        out_dir = sys.argv[2]

    os.makedirs(out_dir, exist_ok=True)

    print(f"Reading {neo_file}...")
    with open(neo_file, 'rb') as f:
        data = f.read()

    info = parse_neo_header(data)
    print(f"Game: {info['name']} by {info['manufacturer']}")
    print()

    for name in ['P-ROM', 'S-ROM', 'M-ROM', 'V1-ROM', 'V2-ROM', 'C-ROM']:
        sec = info[name]
        print(f"  {name}: {sec['size']:>10} bytes ({sec['size']//1024:>6} KB) @ 0x{sec['offset']:08X}")
    print()

    # --- Extract P-ROM ---
    p_sec = info['P-ROM']
    p_data = data[p_sec['offset']:p_sec['offset'] + p_sec['size']]

    # --- Extract palettes from P-ROM ---
    print("Extracting palettes...")
    palettes = extract_palettes(p_data)
    pal_bin = palettes_to_falcon(palettes)
    with open(os.path.join(out_dir, 'palettes.bin'), 'wb') as f:
        f.write(pal_bin)
    print(f"  Found {len(palettes)} palettes -> palettes.bin ({len(pal_bin)} bytes)")

    # --- Extract C-ROM sprites ---
    c_sec = info['C-ROM']
    c_data = data[c_sec['offset']:c_sec['offset'] + c_sec['size']]

    print("Decoding sprite tiles...")
    tiles = decode_all_tiles(c_data)

    non_empty_count = sum(1 for t in tiles if any(b != 0 for b in t))
    print(f"  Total tiles: {len(tiles)}, non-empty: {non_empty_count}")

    # Chunky 8bpp (simplest for Falcon)
    print("Converting to Falcon formats...")
    chunky8 = tiles_to_chunky8(tiles)
    with open(os.path.join(out_dir, 'sprites_c8.bin'), 'wb') as f:
        f.write(chunky8)
    print(f"  Chunky 8bpp: sprites_c8.bin ({len(chunky8)} bytes)")

    # Chunky 4bpp (compact)
    chunky4 = tiles_to_chunky4(tiles)
    with open(os.path.join(out_dir, 'sprites_c4.bin'), 'wb') as f:
        f.write(chunky4)
    print(f"  Chunky 4bpp: sprites_c4.bin ({len(chunky4)} bytes)")

    # True Color 16-bit with first palette
    tc16 = tiles_to_tc16(tiles, palettes[0])
    with open(os.path.join(out_dir, 'sprites_tc.bin'), 'wb') as f:
        f.write(tc16)
    print(f"  True Color 16bit: sprites_tc.bin ({len(tc16)} bytes)")

    # PNG sprite sheet
    print("Generating sprite sheet PNG...")
    save_sprite_sheet(tiles, palettes, os.path.join(out_dir, 'sprite_sheet.png'))

    # --- Extract S-ROM (fix layer) ---
    s_sec = info['S-ROM']
    s_data = data[s_sec['offset']:s_sec['offset'] + s_sec['size']]
    with open(os.path.join(out_dir, 'srom.bin'), 'wb') as f:
        f.write(s_data)
    print(f"  S-ROM (fix tiles): srom.bin ({len(s_data)} bytes)")

    # --- Extract V-ROM (audio) ---
    v1_sec = info['V1-ROM']
    if v1_sec['size'] > 0:
        v1_data = data[v1_sec['offset']:v1_sec['offset'] + v1_sec['size']]
        extract_adpcm(v1_data, os.path.join(out_dir, 'audio_v1.bin'))

    # --- Write info file ---
    with open(os.path.join(out_dir, 'info.txt'), 'w') as f:
        f.write(f"Viewpoint Neo Geo Asset Extraction\n")
        f.write(f"===================================\n\n")
        f.write(f"Source: {neo_file}\n")
        f.write(f"Game: {info['name']} by {info['manufacturer']}\n\n")
        f.write(f"Sprites:\n")
        f.write(f"  Total tiles: {len(tiles)} (16x16, 4bpp)\n")
        f.write(f"  Non-empty: {non_empty_count}\n")
        f.write(f"  sprites_c8.bin: {len(chunky8)} bytes (chunky 8bpp, 256 bytes/tile)\n")
        f.write(f"  sprites_c4.bin: {len(chunky4)} bytes (chunky 4bpp, 128 bytes/tile)\n")
        f.write(f"  sprites_tc.bin: {len(tc16)} bytes (True Color 16bit, 512 bytes/tile)\n\n")
        f.write(f"Palettes: {len(palettes)} x 16 colors\n")
        f.write(f"  palettes.bin: {len(pal_bin)} bytes (Falcon RGB565 BE)\n\n")
        f.write(f"Audio: V1-ROM = {v1_sec['size']} bytes ADPCM\n\n")
        f.write(f"Tile format (sprites_c8.bin):\n")
        f.write(f"  Each tile = 256 bytes (16 rows x 16 pixels x 1 byte)\n")
        f.write(f"  Pixel value = palette index (0-15, 0 = transparent)\n")
        f.write(f"  Row-major order, left to right, top to bottom\n\n")
        f.write(f"Tile format (sprites_tc.bin):\n")
        f.write(f"  Each tile = 512 bytes (16 rows x 16 pixels x 2 bytes)\n")
        f.write(f"  Pixel value = RGB565 big-endian (Falcon native)\n")
        f.write(f"  Color 0 pixels = 0x0000 (use as transparency key)\n")

    print(f"\nDone! Assets written to {out_dir}/")

if __name__ == '__main__':
    main()
