# Draws the app's Linux icons from the Mac's: AppIcon.icon's gradient and
# layers (Tools/icon/draw.swift draws those), shaped as GNOME's app icons
# are, with an edge below for depth; and a symbolic one, for small sizes.
# Needs Pillow.
#
#   python3 Tools/icon/linux.py pad       # or keys: what the symbolic one shows

import glob
import json
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
ICON = glob.glob("Apps/*/Resources/AppIcon.icon")[0]
APP = "com.accidentalfish." + ICON.split("/")[1]
OUT = "Resources/Linux/icons/hicolor"
spec = json.load(open(ICON + "/icon.json"))

S = 1024
# GNOME's grid is 128 units: a body 112 wide, 8 in from each side, with 4 of edge below it.
u = S // 128
box = (8 * u, 6 * u, 120 * u, 114 * u)
radius = 20 * u


def colour(s):
    return [float(v) for v in s.split(":")[1].split(",")[:3]]


top, bottom = map(colour, spec["fill"]["linear-gradient"])
w, h = box[2] - box[0], box[3] - box[1]
body = Image.new("RGB", (1, h))
for y in range(h):
    body.putpixel((0, y), tuple(round(255 * (a + (b - a) * y / (h - 1))) for a, b in zip(top, bottom)))
body = body.resize((w, h)).convert("RGBA")
# The layers, from the back: each a square, as wide as the body.
for group in reversed(spec["groups"]):
    for layer in reversed(group["layers"]):
        art = Image.open(f"{ICON}/Assets/{layer['image-name']}").convert("RGBA").resize((w, w), Image.LANCZOS)
        art = art.crop((0, (w - h) // 2, w, (w - h) // 2 + h))
        shade = Image.new("RGBA", art.size)
        shade.putalpha(art.getchannel("A").filter(ImageFilter.GaussianBlur(1.6 * u)).point(lambda a: int(a * 0.5 * group.get("shadow", {}).get("opacity", 0))))
        moved = Image.new("RGBA", art.size)
        moved.paste(shade, (0, 2 * u))
        body.alpha_composite(moved)
        body.alpha_composite(art)

mask = Image.new("L", (S * 2, S * 2))
ImageDraw.Draw(mask).rounded_rectangle([v * 2 for v in box], radius * 2, fill=255)
mask = mask.resize((S, S), Image.LANCZOS)
edge = Image.new("L", (S, S))
edge.paste(mask, (0, 4 * u))
icon = Image.new("RGBA", (S, S))
icon.paste(tuple(round(150 * v) for v in bottom), (0, 0, S, S), edge)
face = Image.new("RGBA", (S, S))
face.paste(body, box[:2])
icon.paste(face, (0, 0), mask)
for size in (512, 256, 128, 64, 48):
    folder = f"{OUT}/{size}x{size}/apps"
    os.makedirs(folder, exist_ok=True)
    icon.resize((size, size), Image.LANCZOS).save(f"{folder}/{APP}.png", optimize=True)

SYMBOLS = {
    # A pad: a cross to the left, and two buttons to the right.
    "pad": '<path fill-rule="evenodd" fill="#222222" d="M4.5 3h7A4.5 4.5 0 0 1 16 7.5v1a4.5 4.5 0 0 1-4.5 4.5h-7A4.5 4.5 0 0 1 0 8.5v-1A4.5 4.5 0 0 1 4.5 3zM4 5.5V7H2.5v2H4v1.5h2V9h1.5V7H6V5.5zM10 8a1.250 1.250 0 1 0 .001 2.500A1.250 1.250 0 0 0 10 8zm2.500-2.500a1.250 1.250 0 1 0 .001 2.500 1.250 1.250 0 0 0-.001-2.500z"/>',
    # Three rows of keys.
    "keys": '<path fill-rule="evenodd" fill="#222222" d="M2 3h12a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H2a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2zm0 2v1.500h2V5zm3 0v1.500h2V5zm3 0v1.500h2V5zm3 0v1.500h3V5zM2 7.500V9h3V7.500zm4 0V9h2V7.500zm3 0V9h2V7.500zm3 0V9h2V7.500zM4 10v1.500h8V10z"/>',
}
os.makedirs(f"{OUT}/symbolic/apps", exist_ok=True)
with open(f"{OUT}/symbolic/apps/{APP}-symbolic.svg", "w") as f:
    f.write(f'<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">{SYMBOLS[sys.argv[1]]}</svg>\n')
