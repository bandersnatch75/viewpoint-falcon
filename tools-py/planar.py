#!/usr/bin/env python3
"""Conversion of Amiga pictures (separate bitplanes, 12-bit palette $0RGB) to PNG."""
import struct

import numpy as np
from PIL import Image


def amiga_rgb(word):
    """$0RGB (4 bits per component) -> (r, g, b) 8 bits."""
    return ((word >> 8) & 15) * 17, ((word >> 4) & 15) * 17, (word & 15) * 17


def planar_to_indices(data, width, height, planes, plane_stride=None, row_stride=None):
    """Separate bitplanes (plane 0 first) -> array of colour indices (height, width)."""
    row_bytes = width // 8
    row_stride = row_stride or row_bytes
    plane_stride = plane_stride or row_stride * height
    idx = np.zeros((height, width), dtype=np.uint8)
    for p in range(planes):
        buf = np.frombuffer(data, dtype=np.uint8, count=row_stride * height,
                            offset=p * plane_stride).reshape(height, row_stride)[:, :row_bytes]
        idx |= (np.unpackbits(buf, axis=1) << p).astype(np.uint8)
    return idx


def to_png(idx, palette_words, path, scale=1):
    pal = [c for w in palette_words for c in amiga_rgb(w)]
    pal += [0] * (768 - len(pal))
    img = Image.fromarray(idx, mode="P")
    img.putpalette(pal)
    if scale > 1:
        img = img.resize((img.width * scale, img.height * scale), Image.NEAREST)
    img.save(path)


def read_words(data, offset, count):
    return list(struct.unpack(f">{count}H", data[offset:offset + count * 2]))
