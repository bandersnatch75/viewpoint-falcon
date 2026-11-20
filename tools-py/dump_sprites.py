#!/usr/bin/env python3
"""Render Neo Geo sprites from MAME data (SCB1 + C-ROMs + palettes) to PNG.

Reads the SCB1 VRAM dump for sprite->tile->palette mapping, decodes tiles
from MAME C1/C2 ROMs, applies palettes from palettes.bin, and outputs
sprite sheets.

Usage: dump_sprites.py <scb1.bin> <output.png> [--floor] [--composite]
  --floor:     show floor sprites (164-223) instead of game sprites (0-163)
  --composite: render sprites side by side as columns (like the actual screen)
"""
import os
import struct
import sys

import numpy as np
from PIL import Image

ROOT = os.path.join(os.path.dirname(__file__), "..")
ROMS = os.path.join(ROOT, "emu", "mame", "roms", "viewpoin")
C1_ROM = os.path.join(ROMS, "051-c1.c1")
C2_ROM = os.path.join(ROMS, "051-c2.c2")
PALETTES_BIN = os.path.join(ROOT, "assets", "extracted", "palettes.bin")


def ng_to_rgb(word):
    if word == 0:
        return (0, 0, 0)
    dark = (word >> 15) & 1
    r5 = (((word >> 8) & 0xF) << 1) | ((word >> 14) & 1)
    g5 = (((word >> 4) & 0xF) << 1) | ((word >> 13) & 1)
    b5 = ((word & 0xF) << 1) | ((word >> 12) & 1)
    r6 = (r5 << 1) | dark
    g6 = (g5 << 1) | dark
    b6 = (b5 << 1) | dark
    return ((r6 << 2) | (r6 >> 4), (g6 << 2) | (g6 >> 4), (b6 << 2) | (b6 >> 4))


def load_palettes(path):
    data = open(path, "rb").read()
    pals = []
    for p in range(256):
        pal = []
        for j in range(16):
            w = struct.unpack_from(">H", data, (p * 16 + j) * 2)[0]
            pal.append(ng_to_rgb(w))
        pals.append(pal)
    return pals


def decode_tile(c1, c2, tile_num):
    tile = np.zeros((16, 16), dtype=np.uint8)
    off = tile_num * 64
    if off + 64 > len(c1) or off + 64 > len(c2):
        return tile
    for row in range(16):
        bp0, bp1 = c1[off + row * 2], c1[off + row * 2 + 1]
        bp2, bp3 = c2[off + row * 2], c2[off + row * 2 + 1]
        for px in range(8):
            bit = 7 - px
            tile[row, 8 + px] = (
                ((bp0 >> bit) & 1) | (((bp1 >> bit) & 1) << 1) |
                (((bp2 >> bit) & 1) << 2) | (((bp3 >> bit) & 1) << 3)
            )
        bp0, bp1 = c1[off + 32 + row * 2], c1[off + 32 + row * 2 + 1]
        bp2, bp3 = c2[off + 32 + row * 2], c2[off + 32 + row * 2 + 1]
        for px in range(8):
            bit = 7 - px
            tile[row, px] = (
                ((bp0 >> bit) & 1) | (((bp1 >> bit) & 1) << 1) |
                (((bp2 >> bit) & 1) << 2) | (((bp3 >> bit) & 1) << 3)
            )
    return tile


def parse_scb1(scb1_data):
    sprites = {}
    for sprite in range(381):
        entries = []
        for t in range(64):
            off = (sprite * 64 + t) * 4
            if off + 4 > len(scb1_data):
                break
            tn = struct.unpack_from(">H", scb1_data, off)[0]
            at = struct.unpack_from(">H", scb1_data, off + 2)[0]
            pal = (at >> 8) & 0xFF
            hflip = (at >> 0) & 1
            vflip = (at >> 1) & 1
            entries.append((tn, pal, hflip, vflip))
        has_data = any(tn != 0 for tn, _, _, _ in entries)
        if has_data:
            sprites[sprite] = entries
    return sprites


def render_column(entries, c1, c2, palettes, height_tiles, bg):
    """Render one sprite as a 16px-wide column, height_tiles tiles tall."""
    img = np.zeros((height_tiles * 16, 16, 4), dtype=np.uint8)
    img[:, :, :3] = bg
    img[:, :, 3] = 255
    for i, (tn, pal_idx, hflip, vflip) in enumerate(entries[:height_tiles]):
        if tn == 0:
            continue
        tile = decode_tile(c1, c2, tn)
        if hflip:
            tile = tile[:, ::-1]
        if vflip:
            tile = tile[::-1, :]
        pal = palettes[pal_idx]
        for row in range(16):
            for px in range(16):
                ci = tile[row, px]
                if ci == 0:
                    continue
                r, g, b = pal[ci]
                img[i * 16 + row, px] = [r, g, b, 255]
    return img


def render_compact(entries, c1, c2, palettes, bg):
    """Render only the non-empty tiles of a sprite, stacked compactly."""
    non_empty = [(i, tn, p, h, v) for i, (tn, p, h, v) in enumerate(entries) if tn != 0]
    if not non_empty:
        return None
    img = np.zeros((len(non_empty) * 16, 16, 4), dtype=np.uint8)
    img[:, :, :3] = bg
    img[:, :, 3] = 255
    for row_idx, (_, tn, pal_idx, hflip, vflip) in enumerate(non_empty):
        tile = decode_tile(c1, c2, tn)
        if hflip:
            tile = tile[:, ::-1]
        if vflip:
            tile = tile[::-1, :]
        pal = palettes[pal_idx]
        for row in range(16):
            for px in range(16):
                ci = tile[row, px]
                if ci == 0:
                    continue
                r, g, b = pal[ci]
                img[row_idx * 16 + row, px] = [r, g, b, 255]
    return img


def make_composite(sprite_ids, sprites, c1, c2, palettes, bg):
    """Render multiple sprites side by side as columns (like the Neo Geo screen)."""
    max_h = 0
    for si in sprite_ids:
        if si in sprites:
            max_h = max(max_h, len(sprites[si]))
    if max_h == 0:
        return None
    img = np.zeros((max_h * 16, len(sprite_ids) * 16, 4), dtype=np.uint8)
    img[:, :, :3] = bg
    img[:, :, 3] = 255
    for col, si in enumerate(sprite_ids):
        if si not in sprites:
            continue
        col_img = render_column(sprites[si], c1, c2, palettes, max_h, bg)
        img[:, col * 16:(col + 1) * 16] = col_img
    return img


def main():
    if len(sys.argv) < 3:
        print(f"Usage: {sys.argv[0]} <scb1.bin> <output.png> [--floor] [--composite]")
        sys.exit(1)

    scb1_path = sys.argv[1]
    out_path = sys.argv[2]
    floor_mode = "--floor" in sys.argv
    composite = "--composite" in sys.argv

    c1 = open(C1_ROM, "rb").read()
    c2 = open(C2_ROM, "rb").read()
    palettes = load_palettes(PALETTES_BIN)
    scb1_data = open(scb1_path, "rb").read()

    sprites = parse_scb1(scb1_data)
    print(f"SCB1: {len(sprites)} non-empty sprites")

    if floor_mode:
        sprite_range = range(164, 224)
        label = "floor"
    else:
        sprite_range = range(0, 164)
        label = "game"

    selected = sorted(si for si in sprite_range if si in sprites)
    print(f"Selected {len(selected)} {label} sprites: {selected[:10]}...")

    if not selected:
        print("No sprites to render")
        sys.exit(0)

    bg = (0, 8, 32)

    if composite:
        # group consecutive sprites into composites
        groups = []
        cur = [selected[0]]
        for si in selected[1:]:
            if si == cur[-1] + 1:
                cur.append(si)
            else:
                groups.append(cur)
                cur = [si]
        groups.append(cur)

        images = []
        for grp in groups:
            img = make_composite(grp, sprites, c1, c2, palettes, bg)
            if img is not None:
                # trim top and bottom empty rows
                bg_row = np.array([bg[0], bg[1], bg[2], 255], dtype=np.uint8)
                mask = np.array([not np.all(img[y] == bg_row) for y in range(img.shape[0])])
                if mask.any():
                    first, last = np.argmax(mask), img.shape[0] - 1 - np.argmax(mask[::-1])
                    img = img[first:last + 1]
                    images.append((grp, img))
                    print(f"  Group sprites {grp[0]}-{grp[-1]}: {img.shape[1]}x{img.shape[0]}")

        if not images:
            print("No content")
            sys.exit(0)

        gap = 8
        total_w = sum(img.shape[1] for _, img in images) + gap * (len(images) - 1)
        max_h = max(img.shape[0] for _, img in images)
        sheet = np.zeros((max_h, total_w, 4), dtype=np.uint8)
        sheet[:, :, :3] = bg
        sheet[:, :, 3] = 255
        x = 0
        for _, img in images:
            h, w = img.shape[:2]
            sheet[:h, x:x + w] = img
            x += w + gap
    else:
        # compact: each sprite stacked individually
        rendered = []
        for si in selected:
            img = render_compact(sprites[si], c1, c2, palettes, bg)
            if img is not None:
                rendered.append((si, img))

        if not rendered:
            print("No content")
            sys.exit(0)

        max_h = max(img.shape[0] for _, img in rendered)
        gap = 2
        cols = min(len(rendered), 40)
        rows = (len(rendered) + cols - 1) // cols
        sheet_w = cols * (16 + gap) - gap
        sheet_h = rows * (max_h + gap) - gap
        sheet = np.zeros((sheet_h, sheet_w, 4), dtype=np.uint8)
        sheet[:, :, :3] = bg
        sheet[:, :, 3] = 255
        for idx, (si, img) in enumerate(rendered):
            col = idx % cols
            row = idx // cols
            x = col * (16 + gap)
            y = row * (max_h + gap)
            h = img.shape[0]
            sheet[y:y + h, x:x + 16] = img

    out_img = Image.fromarray(sheet)
    out_img.save(out_path)
    print(f"Saved {sheet.shape[1]}x{sheet.shape[0]} to {out_path}")

    for si in selected[:10]:
        entries = sprites[si]
        pals = set(p for tn, p, _, _ in entries if tn != 0)
        nt = sum(1 for tn, _, _, _ in entries if tn != 0)
        print(f"  Sprite {si:3d}: {nt} tiles, palettes {pals}")


if __name__ == "__main__":
    main()
