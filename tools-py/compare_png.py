#!/usr/bin/env python3
"""Compares to the pixel (in RGB) the PNGs of the same name in two folders (scripts/freeze.sh).
Usage: compare_png.py reference other"""
import glob
import os
import sys

import numpy as np
from PIL import Image

total = 0
for f in sorted(glob.glob(os.path.join(sys.argv[1], "*.png"))):
    a = np.array(Image.open(f).convert("RGB"))
    b = np.array(Image.open(os.path.join(sys.argv[2], os.path.basename(f))).convert("RGB"))
    d = int((a != b).any(-1).sum())
    total += d
    if d:
        print(os.path.basename(f), d)
print("different pixels in total:", total)
