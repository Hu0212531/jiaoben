#!/usr/bin/env python3
"""Generate the 1024x1024 app icon (dark background, speedometer arc + needle)."""
import math
import os

from PIL import Image, ImageDraw

SIZE = 1024
OUT = os.path.join(
    os.path.dirname(__file__),
    "..",
    "RideDash",
    "Assets.xcassets",
    "AppIcon.appiconset",
    "icon-1024.png",
)

img = Image.new("RGB", (SIZE, SIZE), (16, 18, 24))
d = ImageDraw.Draw(img)
cx, cy, r = SIZE // 2, int(SIZE * 0.56), int(SIZE * 0.36)
width = int(SIZE * 0.055)

# Arc from 135deg to 405deg (270deg sweep), green then red segment.
start, sweep = 135, 270
for i in range(sweep):
    a0 = math.radians(start + i)
    a1 = math.radians(start + i + 1.5)
    color = (46, 204, 113) if i < sweep * 0.78 else (231, 76, 60)
    d.line(
        [
            (cx + r * math.cos(a0), cy + r * math.sin(a0)),
            (cx + r * math.cos(a1), cy + r * math.sin(a1)),
        ],
        fill=color,
        width=width,
    )

# Tick marks.
for i in range(0, sweep + 1, 27):
    a = math.radians(start + i)
    r1, r2 = r - width, r - width - int(SIZE * 0.045)
    d.line(
        [
            (cx + r1 * math.cos(a), cy + r1 * math.sin(a)),
            (cx + r2 * math.cos(a), cy + r2 * math.sin(a)),
        ],
        fill=(220, 225, 235),
        width=int(SIZE * 0.012),
    )

# Needle pointing at ~65% of the sweep.
a = math.radians(start + sweep * 0.65)
d.line(
    [(cx, cy), (cx + (r - width) * math.cos(a), cy + (r - width) * math.sin(a))],
    fill=(245, 245, 245),
    width=int(SIZE * 0.02),
)
hub = int(SIZE * 0.045)
d.ellipse([cx - hub, cy - hub, cx + hub, cy + hub], fill=(245, 245, 245))

os.makedirs(os.path.dirname(OUT), exist_ok=True)
img.save(OUT)
print("wrote", OUT)
