#!/usr/bin/env python3
"""Textures for the realistic road bike (tools/blender/road_bike.py, 17 Nov 2026).

    python tools/make_bike_textures.py [--out assets/models/bike/rb_road] [--brand VELOSCAPE]

Writes rb_road.png (colour atlas, 1024 px), rb_road_orm.png (same layout: G = roughness, B = metallic,
R = 1) and tools/blender/bike_layout.json (name -> [u0, v0, u1, v1], v down from the top, as glTF).
The model's UVs point into this atlas: flat cells for paint, carbon, rubber, alloy ... (repaint a cell
to recolour that part on every rider's bike) and strips that carry pattern: the down tube's logo, the
tyre (tread, sidewall label), the rim decal, bar tape, the saddle.

The frame PAINT cell must stay one flat colour: the game finds the frame's paint by its commonest
colour and recolours it for the Garage's frame colours (custom_rider.gd _frame_paint).
"""
import argparse
import json
import os

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
N = 1024

# name: (sRGB colour, roughness, metallic)
CELLS = {
    "paint": ((168, 20, 24), 0.22, 0.0),
    "carbon": ((15, 15, 17), 0.28, 0.0),          # gloss carbon: rims, bars, post, cranks
    "matte": ((26, 26, 28), 0.62, 0.0),           # matte black: stem, levers, cages
    "rubber": ((16, 16, 16), 0.88, 0.0),          # hoods, tyre fallback
    "alloy": ((150, 152, 156), 0.36, 0.6),        # cogs, chainring teeth, bolts
    "steel": ((190, 192, 195), 0.28, 0.6),        # spokes, rotors
    "dark_alloy": ((58, 60, 64), 0.42, 0.5),      # derailleurs, calipers, hubs
    "chain": ((104, 104, 108), 0.45, 0.6),
    "white": ((236, 236, 230), 0.30, 0.0),
    "bottle": ((225, 228, 232), 0.38, 0.0),
    "bottle_cap": ((30, 30, 32), 0.5, 0.0),
    "saddle": ((18, 18, 20), 0.55, 0.0),
    "rail": ((78, 80, 84), 0.38, 0.6),
    "pad": ((120, 30, 28), 0.6, 0.0),             # small red accents (caliper logo, bar plugs)
}
CELL = 64
RIM_DECAL = (74, 74, 78)       # the rim wordmarks: dark grey on the black carbon

# strips: name -> (y0, height, roughness, metallic)
STRIPS = {
    "downtube": (160, 128, 0.22, 0.0),
    "tyre": (320, 64, 0.86, 0.0),
    "rim": (416, 64, 0.30, 0.0),
    "tape": (512, 64, 0.80, 0.0),
    "seat": (608, 128, 0.55, 0.0),
    "rim50": (752, 96, 0.30, 0.0),        # the deep "50 mm" rim (road_bike.py --deep): its own wordmark
}


def font(size):
    for name in ("arialbi.ttf", "arialbd.ttf", "Arial_Bold_Italic.ttf", "DejaVuSans-BoldOblique.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def text_img(text, size, colour, bg=None):
    f = font(size)
    box = f.getbbox(text)
    im = Image.new("RGBA", (box[2] - box[0] + 8, box[3] - box[1] + 8), bg or (0, 0, 0, 0))
    ImageDraw.Draw(im).text((4 - box[0], 4 - box[1]), text, font=f, fill=colour)
    return im


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", default=os.path.join(ROOT, "assets", "models", "bike", "rb_road"))
    ap.add_argument("--brand", default="VELOSCAPE")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    col = Image.new("RGB", (N, N), (20, 20, 22))
    orm = Image.new("RGB", (N, N), (255, 77, 0))
    dc = ImageDraw.Draw(col)
    do = ImageDraw.Draw(orm)
    layout = {}

    def rect(name, x0, y0, x1, y1, inset=3):
        layout[name] = [(x0 + inset) / N, (y0 + inset) / N, (x1 - inset) / N, (y1 - inset) / N]

    for i, (name, (c, r, m)) in enumerate(CELLS.items()):
        x0 = (i % 16) * CELL
        y0 = (i // 16) * CELL
        dc.rectangle([x0, y0, x0 + CELL - 1, y0 + CELL - 1], fill=c)
        do.rectangle([x0, y0, x0 + CELL - 1, y0 + CELL - 1], fill=(255, int(r * 255), int(m * 255)))
        rect(name, x0, y0, x0 + CELL, y0 + CELL, inset=12)
    paint = CELLS["paint"][0]
    for name, (y0, h, r, m) in STRIPS.items():
        do.rectangle([0, y0, N - 1, y0 + h - 1], fill=(255, int(r * 255), int(m * 255)))
        layout[name] = [0.0, y0 / N, 1.0, (y0 + h) / N]

    # Down tube: u = head tube -> bottom bracket, v = round the tube from the top, down the RIGHT side
    # (v 0.25), underneath (0.5) and up the left side (0.75). The logo reads left to right from either
    # side: mirrored on the right side's band, flipped top to bottom on the left side's.
    y0, h = STRIPS["downtube"][:2]
    dc.rectangle([0, y0, N - 1, y0 + h - 1], fill=paint)
    logo = text_img(a.brand, 46, CELLS["white"][0])
    lw = min(logo.width, 640)
    logo = logo.resize((lw, int(logo.height * lw / logo.width)))
    right = logo.transpose(Image.FLIP_LEFT_RIGHT)
    left = logo.transpose(Image.FLIP_TOP_BOTTOM)
    cx = int(N * 0.47)
    col.paste(right, (cx - right.width // 2, y0 + int(h * 0.25) - right.height // 2), right)
    col.paste(left, (cx - left.width // 2, y0 + int(h * 0.75) - left.height // 2), left)

    # Tyre: u once round the wheel, v across the section from one bead (0) over the tread (0.5) to the
    # other bead (1). Fine file tread in the middle, smooth shoulders, a pale sidewall label twice round.
    y0, h = STRIPS["tyre"][:2]
    dc.rectangle([0, y0, N - 1, y0 + h - 1], fill=(34, 34, 35))
    for x in range(0, N, 4):
        dc.line([x, y0 + h * 0.36, x + 3, y0 + h * 0.64], fill=(26, 26, 27), width=1)
    dc.rectangle([0, y0 + int(h * 0.30), N - 1, y0 + int(h * 0.32)], fill=(42, 42, 43))
    dc.rectangle([0, y0 + int(h * 0.68), N - 1, y0 + int(h * 0.70)], fill=(42, 42, 43))
    lab = text_img("700x28C  GRAND TOUR  28-622", 11, (96, 96, 94))
    for k in range(2):
        for band, flip in ((0.13, False), (0.87, True)):
            im = lab.transpose(Image.ROTATE_180) if flip else lab
            col.paste(im, (int(N * (0.2 + 0.5 * k)) - im.width // 2, y0 + int(h * band) - im.height // 2), im)

    # Rim: u once round, v from the brake-track edge (0) to the inner nose (1) on each side (the model
    # maps both sides to the same strip). Gloss carbon with a white wordmark three times round.
    y0, h = STRIPS["rim"][:2]
    dc.rectangle([0, y0, N - 1, y0 + h - 1], fill=CELLS["carbon"][0])
    dc.rectangle([0, y0, N - 1, y0 + 5], fill=(62, 62, 66))    # the bare rim edge beside the tyre
    # (dark grey, not white: owner, 20 Nov 2026: "make wheel decals dark grey")
    word = text_img(a.brand[:4] + " 45", 26, RIM_DECAL)
    for k in range(3):
        col.paste(word, (int(N * (1 / 6 + k / 3)) - word.width // 2, y0 + h // 2 - word.height // 2 + 2), word)

    # The deep rim: the same, the strip taller (the rim is half as deep again), wordmark "<brand> 50".
    y0, h = STRIPS["rim50"][:2]
    dc.rectangle([0, y0, N - 1, y0 + h - 1], fill=CELLS["carbon"][0])
    dc.rectangle([0, y0, N - 1, y0 + 6], fill=(62, 62, 66))
    word = text_img(a.brand[:4] + " 50", 44, RIM_DECAL)
    for k in range(3):
        col.paste(word, (int(N * (1 / 6 + k / 3)) - word.width // 2, y0 + h // 2 - word.height // 2 + 3), word)

    # Bar tape: diagonal wraps.
    y0, h = STRIPS["tape"][:2]
    dc.rectangle([0, y0, N - 1, y0 + h - 1], fill=(22, 22, 23))
    for x in range(-h, N + h, 22):
        dc.line([x, y0 + h - 1, x + h // 2, y0], fill=(12, 12, 13), width=2)
        dc.line([x + 3, y0 + h - 1, x + 3 + h // 2, y0], fill=(34, 34, 36), width=1)

    # Saddle top: u nose -> tail, v left -> right. A centre channel and a small white mark at the tail.
    y0, h = STRIPS["seat"][:2]
    dc.rectangle([0, y0, N - 1, y0 + h - 1], fill=CELLS["saddle"][0])
    dc.rounded_rectangle([int(N * 0.22), y0 + h // 2 - 7, int(N * 0.80), y0 + h // 2 + 7], 7, fill=(8, 8, 9))
    mark = text_img(a.brand[:4], 16, (200, 200, 196))
    col.paste(mark, (int(N * 0.90) - mark.width // 2, y0 + h // 2 - mark.height // 2), mark)

    col.save(os.path.join(a.out, "rb_road.png"))
    orm.save(os.path.join(a.out, "rb_road_orm.png"))
    with open(os.path.join(ROOT, "tools", "blender", "bike_layout.json"), "w", encoding="utf-8") as f:
        json.dump(layout, f, indent=1)
    print("wrote", os.path.join(a.out, "rb_road.png"), "+ _orm.png and tools/blender/bike_layout.json")


if __name__ == "__main__":
    main()
