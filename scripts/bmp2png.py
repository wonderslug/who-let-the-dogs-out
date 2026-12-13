#!/usr/bin/env python3
"""Convert the preview's BMP snapshots to PNG: bmp2png.py <srcdir> <dstdir>."""
import sys
from pathlib import Path
from PIL import Image

src, dst = Path(sys.argv[1]), Path(sys.argv[2])
dst.mkdir(parents=True, exist_ok=True)
for f in sorted(src.glob("*.bmp")):
    out = dst / (f.stem + ".png")
    Image.open(f).convert("RGB").save(out)
    print(out)
