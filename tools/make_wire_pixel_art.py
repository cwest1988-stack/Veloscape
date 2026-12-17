"""HD-2D stock fence pixel art (owner, 29 Nov 2026, two 360 GIFs: "Add wire fence": weathered square wooden posts,
square-mesh wire netting ~1 m tall, a barbed top wire; and the same fence torn open, for occasional use).

Measured from the GIF (front frame f000, ~4.2 px per texel at 32 texels per metre): posts ~6-7 texels square, their tops
~1.27 m over the ground; netting from the ground to ~1.0 m, cells ~5 texels wide and ~4 tall, one-texel dark grey wires
with the horizontals a little wavy; the barbed wire at ~1.15 m with an X barb every ~10 texels.

Writes to assets/textures_hd2d/country:
- wire_post.png     32 x 52: four post faces (cells 8 wide, 7 used, rows 0..43 counted up from the post's foot), the
                    top 7 x 7 at image rows 0..6 (top-left). Weathered grey-brown wood, vertical grain, splits, lichen.
- wire_net.png      64 x 34 RGBA, two layers stacked: rows 0..33 the netting (tiles along x), rows 34..67 the torn
                    netting (a hole in the middle 30 texels, wires bent back and curling, used once, centred on a piece).
                    Alpha 255 = wire. Row 0 of each layer = the top.
- wire_barb.png     32 x 16 RGBA: rows 0..4 the barbed wire (twisted strand, X barbs every 10 texels, tiles along x);
                    rows 8..15 a snapped end curling up and back (8 x 8, at x 0..7).
- wire.json         sizes.
Usage: .venv\\Scripts\\python.exe -I tools\\make_wire_pixel_art.py [--check <png>]
"""
import argparse
import json
import os

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "textures_hd2d", "country")
SEED = 20261129 + 77
# sRGB, from the GIF's post pixels (percentiles) and its wire
WOOD = [(44, 40, 28), (62, 56, 40), (80, 72, 54), (100, 94, 72), (116, 110, 92), (138, 132, 112)]
LICHEN = [(112, 122, 74), (146, 154, 100)]
WIRE = [(74, 76, 76), (100, 102, 100), (138, 140, 136)]   # (the GIF's wires are a mid grey)


def post_atlas(rng):
    img = np.zeros((52, 32, 3), np.uint8)
    img[...] = WOOD[0]
    for f in range(4):
        x0 = f * 8
        for c in range(7):
            base = [3, 4, 4, 3, 3, 2, 1][c]         # lit left, shaded right edge
            r = 0
            while r < 44:
                ln = int(rng.integers(3, 12))
                t = int(np.clip(base + rng.choice([0, 0, 0, 1, -1]), 1, 5))
                for k in range(r, min(44, r + ln)):
                    img[51 - k, x0 + c] = WOOD[t]
                r += ln
        # a split or two (dark vertical runs), knots
        for _ in range(2):
            c = int(rng.integers(1, 6))
            r = int(rng.integers(4, 30))
            for k in range(r, r + int(rng.integers(5, 12))):
                if k < 44:
                    img[51 - k, x0 + c] = WOOD[0]
        kr = int(rng.integers(8, 36))
        img[51 - kr, x0 + 2:x0 + 4] = WOOD[1]
        # lichen patches, more near the top and the foot
        for _ in range(int(rng.integers(5, 10))):
            c = int(rng.integers(0, 7))
            r = int(rng.choice([rng.integers(0, 10), rng.integers(30, 44)]))
            img[51 - r, x0 + c] = LICHEN[int(rng.integers(0, 2))]
            if c + 1 < 7 and rng.random() < 0.5:
                img[51 - r, x0 + c + 1] = LICHEN[0]
        # the foot darker (damp), the top end grain row lighter
        for c in range(7):
            for k in range(0, 3):
                img[51 - k, x0 + c] = WOOD[max(0, int(np.argmin([abs(int(img[51 - k, x0 + c].astype(int).sum()) - sum(w)) for w in WOOD])) - 1)]
            img[51 - 43, x0 + c] = WOOD[4]
    # top: end grain rings
    for x in range(7):
        for y in range(7):
            d = max(abs(x - 3), abs(y - 3))
            img[6 - y, x] = WOOD[4] if d < 1 else (WOOD[3] if d < 2 else WOOD[2])
    return img


def net_tile(rng):
    """64 x 34: verticals every 5 texels (x 2, 7, ...), horizontals every 4 rows from row 1 (top) wavy by a texel."""
    a = np.zeros((34, 64), np.uint8)
    for x in range(2, 64, 5):
        a[1:33, x] = 1
    for y in range(1, 34, 4):
        yy = min(y, 32)
        for x0 in range(-3, 64, 5):          # (segments from one vertical to the next: a wave step meets a vertical)
            off = int(rng.choice([0, 0, 0, 1, -1])) if 1 < yy < 32 else 0
            for x in range(max(0, x0), min(64, x0 + 6)):
                a[min(32, max(1, yy + off)), x] = 1
    return a


def torn(a, rng):
    """The torn layer: a hole in the middle, the cut wires bent back into curls on its rim."""
    t = a.copy()
    H, W = t.shape
    cx = W / 2
    for y in range(H):
        for x in range(W):
            # an irregular hole, widest a third of the way down, open at the top
            yf = y / H
            half = 15 * (1.0 - abs(yf - 0.35) * 1.1) + 2 * np.sin(y * 1.7)
            if abs(x + 0.5 - cx) < half and 2 < y < H - 4:
                t[y, x] = 0
    # bent-back ends: from each wire cut on the rim, a short curl back towards its own side and down / up
    cuts = []
    for y in range(H):
        row = t[y]
        for x in range(1, W - 1):
            if a[y, x] and not row[x] and (row[x - 1] or row[x + 1]):
                cuts.append((x, y, -1 if row[x - 1] else 1))
    for (x, y, s) in cuts:
        if rng.random() < 0.6:
            n = int(rng.integers(2, 5))
            dy = int(rng.choice([-1, 1]))
            px, py = x, y
            for k in range(n):
                px += -s if k < 2 else 0
                py += dy if k >= 1 else 0
                if 0 <= px < W and 0 <= py < H:
                    t[py, px] = 2
    return t


def colour_net(a, rng):
    img = np.zeros(a.shape + (4,), np.uint8)
    for y in range(a.shape[0]):
        for x in range(a.shape[1]):
            if a[y, x]:
                c = WIRE[0] if a[y, x] == 2 else (WIRE[2] if rng.random() < 0.12 else WIRE[1] if rng.random() < 0.5 else WIRE[0])
                img[y, x] = c + (255,)
    return img


def barb(rng):
    img = np.zeros((16, 32, 4), np.uint8)
    for x in range(32):
        img[2, x] = (WIRE[1] if x % 2 else WIRE[0]) + (255,)
    for bx in range(4, 32, 10):
        for d in range(-2, 3):
            for (xx, yy) in ((bx + d, 2 + d), (bx + d, 2 - d)):
                if 0 <= xx < 32 and 0 <= yy < 5:
                    img[yy, xx] = (WIRE[2] if d == -2 else WIRE[0]) + (255,)
    # the snapped end: the strand rising and curling back over itself (8 x 8 at rows 8..15)
    curl = [(0, 6), (1, 6), (2, 6), (3, 5), (4, 4), (5, 3), (5, 2), (4, 1), (3, 1), (2, 2), (2, 3), (3, 3)]
    for (x, y) in curl:
        img[8 + y, x] = WIRE[0] + (255,)
    img[8 + 6, 1] = WIRE[2] + (255,)
    return img


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=OUT)
    ap.add_argument("--check", default="")
    a = ap.parse_args()
    rng = np.random.default_rng(SEED)
    post = post_atlas(rng)
    net = net_tile(rng)
    tr = torn(net, rng)
    netimg = np.concatenate([colour_net(net, rng), colour_net(tr, rng)], 0)
    bimg = barb(rng)
    Image.fromarray(post, "RGB").save(os.path.join(a.out, "wire_post.png"))
    Image.fromarray(netimg, "RGBA").save(os.path.join(a.out, "wire_net.png"))
    Image.fromarray(bimg, "RGBA").save(os.path.join(a.out, "wire_barb.png"))
    json.dump({"ppm": 32, "post": [32, 52], "post_w": 7, "post_h": 44, "net": [64, 34], "barb": [32, 16],
               "net_coverage": round(float((net > 0).mean()), 3)}, open(os.path.join(a.out, "wire.json"), "w"), indent=1)
    print("wire art written; netting coverage %.2f" % float((net > 0).mean()))
    if a.check:
        k = 8
        def up(im):
            return np.repeat(np.repeat(im, k, 0), k, 1)
        bg = np.full(netimg.shape[:2] + (3,), 200, np.uint8)
        n3 = np.where(netimg[..., 3:4] > 0, netimg[..., :3], bg)
        b3 = np.where(bimg[..., 3:4] > 0, bimg[..., :3], np.full(bimg.shape[:2] + (3,), 200, np.uint8))
        parts = [up(post), up(n3), up(b3)]
        Hm = max(p.shape[0] for p in parts)
        sheet = np.concatenate([np.pad(p, ((0, Hm - p.shape[0]), (0, 16), (0, 0)), constant_values=40) for p in parts], 1)
        Image.fromarray(sheet, "RGB").save(a.check)


if __name__ == "__main__":
    main()
