#!/usr/bin/env python3
"""Side-by-side: mockup (downscaled to 480) | preview | amplified diff.  compare.py <name> <out.png>"""
import sys
from PIL import Image, ImageChops
name, out = sys.argv[1], sys.argv[2]
m = Image.open(f"docs/mockups/{name}.png").convert("RGB").resize((480, 480), Image.LANCZOS)
p = Image.open(f"docs/screens/{name}.png").convert("RGB")
d = ImageChops.difference(m, p).point(lambda v: min(255, v * 4))
c = Image.new("RGB", (1440, 480)); c.paste(m, (0, 0)); c.paste(p, (480, 0)); c.paste(d, (960, 0)); c.save(out)
