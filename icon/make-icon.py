#!/usr/bin/env python3
"""Build AppIcon.icns from icon/source.png.

The source art is a glossy render on an opaque near-white background with a
soft drop shadow. Two things make a naive cut-out fail:

  * The tile's own interior is nearly as light as the background, so removing
    "everything light" punches holes straight through the glass. The fix is a
    flood fill seeded from the image borders — only background REACHABLE from
    outside is removed, so enclosed light pixels survive.
  * The drop shadow inflates the detected bounding box, which leaves a sliver
    of background between the tile edge and the mask. The fix is to intersect
    with a squircle fitted to the bbox and inset slightly.

Run:  python3 icon/make-icon.py  &&  iconutil -c icns AppIcon.iconset -o AppIcon.icns
"""

from PIL import Image, ImageDraw, ImageFilter, ImageChops
import os, pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "icon" / "source.png"
TOLERANCE = 13          # how close to background counts as background
INSET_RATIO = 0.016     # pulls the mask inside the shadow halo
CORNER_RATIO = 0.235    # squircle corner radius, matched to the artwork
ART, CANVAS = 824, 1024 # macOS leaves the artwork inset within the canvas

src = Image.open(SRC).convert("RGB")
w, h = src.size
px = src.load()

# Background is a faint gradient, so average the four corners.
corners = [px[2, 2], px[w - 3, 2], px[2, h - 3], px[w - 3, h - 3]]
bg = tuple(sum(c[i] for c in corners) // len(corners) for i in range(3))

flood = Image.new("L", (w, h), 0)
fp = flood.load()
for y in range(h):
    for x in range(w):
        p = px[x, y]
        if all(abs(p[i] - bg[i]) <= TOLERANCE for i in range(3)):
            fp[x, y] = 255

ImageDraw.floodfill(flood, (0, 0), 128, thresh=0)
for seed in [(w - 1, 0), (0, h - 1), (w - 1, h - 1)]:
    if fp[seed] == 255:
        ImageDraw.floodfill(flood, seed, 128, thresh=0)

alpha = Image.new("L", (w, h), 0)
ap = alpha.load()
for y in range(h):
    for x in range(w):
        ap[x, y] = 0 if fp[x, y] == 128 else 255
alpha = alpha.filter(ImageFilter.MinFilter(7))      # erode the shadow fringe

left, top, right, bottom = alpha.getbbox()
side = max(right - left, bottom - top)
cx, cy = (left + right) // 2, (top + bottom) // 2
side -= int(side * INSET_RATIO) * 2
L, T = cx - side // 2, cy - side // 2

SS = 4                                               # supersample for a clean edge
geo = Image.new("L", (w * SS, h * SS), 0)
ImageDraw.Draw(geo).rounded_rectangle(
    [L * SS, T * SS, (L + side) * SS - 1, (T + side) * SS - 1],
    radius=int(side * CORNER_RATIO) * SS, fill=255)
geo = geo.resize((w, h), Image.LANCZOS)

alpha = ImageChops.darker(alpha, geo).filter(ImageFilter.GaussianBlur(0.8))
out = src.convert("RGBA")
out.putalpha(alpha)

art = out.crop((L, T, L + side, T + side)).resize((ART, ART), Image.LANCZOS)
base = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
base.paste(art, ((CANVAS - ART) // 2, (CANVAS - ART) // 2), art)
base.save(ROOT / "icon" / "AppIcon-1024.png")

iconset = ROOT / "AppIcon.iconset"
iconset.mkdir(exist_ok=True)
for size, name in [(16, "icon_16x16"), (32, "icon_16x16@2x"), (32, "icon_32x32"),
                   (64, "icon_32x32@2x"), (128, "icon_128x128"), (256, "icon_128x128@2x"),
                   (256, "icon_256x256"), (512, "icon_256x256@2x"), (512, "icon_512x512"),
                   (1024, "icon_512x512@2x")]:
    base.resize((size, size), Image.LANCZOS).save(iconset / f"{name}.png")

print(f"background {bg}  tile {side}px  -> {iconset}")
