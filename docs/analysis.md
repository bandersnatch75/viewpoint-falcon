# Analysis of the original: Viewpoint

Living document: everything learnt about the original (formats, routines, memory maps,
values). A deduction made from the static code only is marked **to be confirmed** until it is
observed (emulator of the original, saved state, test by the owner).

## Source
- Game: Viewpoint (Neo Geo MVS, Sammy/Aicom, 1992)
- MAME driver: `viewpoin`
- ROMs: `051-c1.c1` (2 MB), `051-c2.c2` (2 MB), `051-s1.s1` (128 KB)
- Tools: MAME 0.271 with Lua scripting (frame dumps), Python (reconstruction)

## Neo Geo hardware overview

The Neo Geo has no tilemap background layer in the usual sense. The entire playfield is
built from sprites. The LSPC (Line Sprite Controller) renders up to 381 sprites per frame,
each a 16-pixel-wide vertical column of up to 32 tiles (16x16 each).

- CPU: 68000 at 12 MHz
- Display: 320x224, visible area columns 8-311 (304 pixels)
- Frame rate: ~59.19 Hz (NTSC)
- Sprites: 381, hardware priority by sprite list order (earlier = on top)
- Fix layer: 40x32 grid of 8x8 tiles, always on top (UI, text, scores)
- Palettes: 256 palettes of 16 colors each; color 0 of each palette is transparent

## VRAM layout

All sprite control data is in a 64 KB VRAM, accessed through ports $3C0000-$3C000E.

### SCB1: tile data ($0000-$6FFF)
- 128 bytes per sprite (32 tile entries x 4 bytes each)
- Byte offset for sprite S, tile T: `S * 128 + T * 4`
- Word 0: tile number (16 bits); word 1: attributes
- Attributes: bits 15-8 = palette index, bit 0 = hflip, bit 1 = vflip

### SCB2: zoom + high tile bits ($8000-$81FF)
- 2 bytes per sprite (512 entries)
- Bits 7-0: Y zoom (0-FF), bits 11-8: X zoom (0-F), bits 7-4: tile number bits 19-16
- Viewpoint: all $0FFF (no zoom, no high tile bits used)

### SCB3: Y position + height ($8200-$83FF)
- 2 bytes per sprite
- Bits 15-7: Y position (9 bits), bit 6: sticky flag, bits 5-0: height - 1
- Y screen position: `496 - y_raw` (directly against MAME output, no -16 offset)
- Sticky: this sprite continues the chain of the previous sprite (same Y, next X)

### SCB4: X position ($8400-$85FF)
- 2 bytes per sprite
- Bits 15-7: X position (9 bits, unsigned)
- Values >= $1E0 (480): treated as negative (X - 512)

### Sprite list ($8600-$86FE)
- Two lists: even frame ($8600-$867E) and odd frame ($8680-$86FE)
- Each entry: sprite number (bits 8-0); 0 = end of list
- Only sprites in the list are rendered; order = priority (first = on top)
- Viewpoint uses 42 active sprites per frame

### Fix layer ($7000-$74FF)
- 40 columns x 32 rows, 2 bytes per tile
- Bits 11-0: tile number (from S1 ROM), bits 15-12: palette index (0-15)
- Decoded from `051-s1.s1` (4bpp planar, 32 bytes per 8x8 tile)

## Sprite chains and double-buffering

Sprites form chains through the sticky bit (SCB3 bit 6). A chain starts with a non-sticky
sprite (the head) that sets the Y position and X position, followed by sticky sprites that
continue at X+16, X+32, etc.

Viewpoint uses double-buffering: two sprite sets with identical positions but different tile
data, both present in the sprite list:
- Set A: sprites 1-21 (front buffer)
- Set B: sprites 235-255 (back buffer)
Both sets overlap at the same screen positions; the last one drawn (earlier in the sprite
list = higher priority) covers the other completely.

## C-ROM tile decode (MAME format)

Tiles are 16x16 pixels, 4 bits per pixel, stored across C1 and C2 ROMs.

ROM_CONTINUE mapping (Viewpoint's split layout):
- Region offset 0x000000-0x1FFFFF -> first ROM half (file offset 0x000000-0x0FFFFF)
- Region offset 0x200000-0x3FFFFF -> empty gap (returns None)
- Region offset 0x400000-0x5FFFFF -> second ROM half (file offset 0x100000-0x1FFFFF)

Formula: `rom_offset = tile_code * 128 % 0x600000`, then apply the mapping above
(divide by 2 because C1 and C2 are interleaved in the region).

Each tile = 64 bytes in C1 + 64 bytes in C2:
- C1 bytes 0-31: right half (columns 8-15), bitplanes 0-1
- C1 bytes 32-63: left half (columns 0-7), bitplanes 0-1
- C2 bytes 0-31: right half, bitplanes 2-3
- C2 bytes 32-63: left half, bitplanes 2-3
- LSB of each byte = leftmost pixel within the half

## Color format

Neo Geo color word (16 bits):
- Bit 15: dark bit (halves RGB; unused in Viewpoint)
- Bit 14: R0, bit 13: G0, bit 12: B0 (LSBs of each channel)
- Bits 11-8: R4-R1, bits 7-4: G4-G1, bits 3-0: B4-B1

Each channel is 5 bits. Conversion to 8-bit uses resistor-weighted DAC:
- Bit weights: (8, 14, 30, 65, 138), sum = 255
- `R8 = sum(weight[b] for b in range(5) if R5 & (1 << b))`
- Verified against MAME output: 92.3% exact pixel match (visible area)
- The pal5bit formula `(v<<3)|(v>>2)` gives only 7.6% match — wrong for MAME

## Palette budget (measured on frame 3500, in-game)

- Sprite palettes used: 7 (indices 16-22)
- Fix layer palettes used: 5 (indices 0, 1, 2, 4, 5)
- Unique RGB colors on screen: 79
- All 43 defined palettes combined: 257 unique colors
- Conclusion: fits in Falcon 8-bit (256 colors) with per-level palette mapping

## Frame reconstruction accuracy

Using complete VRAM dump + write-taps + sprite list filtering + DAC weights:
- Visible area (304x224): 92.3% exact, 94.9% with +/-2 tolerance
- Root cause of remaining ~5%: scroll-edge tile timing artifact (tiles at indices
  0-9 and 27-31 updated by the game between VRAM read and LSPC rendering). This is
  structural and unavoidable with static VRAM dumps.

## Viewpoint-specific observations

- No sprite zoom (0 sprites with non-default SCB2)
- No high tile bits (SCB2 bits 7-4 always $F, combined with 16-bit tile numbers)
- Isometric perspective: the playfield is built entirely from sprite chains
- Relatively few active sprites (42) compared to the hardware limit (381)
- Conservative color usage: 79 colors per frame, 7 sprite palettes
- Fix layer: heavy (1064 non-empty tiles) — UI, score, lives, text
