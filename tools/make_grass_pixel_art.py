"""HD-2D verge and field grass (game_hd2d/scripts/hd_grass.gd, shaders/hd_grass.gdshader).

Owner, 29 Nov 2026: "i dont like the green strip between road and fence/wall/trees. fill it with 3d pixel grass and
weeds" and "all road side fields and verges 3d grass". Cut-out pixel-art cells at 32 texels per metre (the walls'
density), in the style of the wall foot plants (make_wall_pixel_art.py foot_atlas) and the voxel grass on the owner's
GIF plinths: chunky blades of a few greens, dark at the root, lighter at the tip, no lone texels of a colour.

Cells (base row at the bottom of each cell):
- lawn_0..3, lawn_daisy_0..1  20 x 5  mown lawn (town verges, front gardens)
- edge_0..3   14 x 7   narrow short turf right at the tarmac edge
- turf_0..3   32 x 8   a 1 m strip of short, close turf (the tarmac edge and the field carpet)
- short_0..3  28 x 12  short grass
- mid_0..3    24 x 18  verge grass
- long_0..3   24 x 28  long verge grass with seed heads (the boundary foot)
- seed_0..1   16 x 34  tall seed-head stems (cocksfoot / false oat)
- dock, nettle, buttercup, campion, cow_parsley, stitchwort, thistle: weeds and flowers

Writes assets/textures_hd2d/country/grass_atlas.png + grass.json {size, ppm, cells, flowers}.
    .venv\\Scripts\\python.exe -I tools\\make_grass_pixel_art.py [--check <png>]
"""
import argparse
import json
import os

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "textures_hd2d", "country")
PPM = 32
SEED = 20261129 + 31
W, H = 512, 160

PAL = {
    "g0": "1c2d14", "g1": "2a4219", "g2": "3d5c24", "g3": "557a2f", "g4": "73983d", "g5": "96b04f",
    "y3": "6f7a2c", "y4": "8f9640",        # yellowish blades
    "seed": "a99559", "seed2": "7d6b40", "seed3": "c4b277",
    "pink0": "9a3a62", "pink1": "d06a92", "white0": "c3c5b8", "white1": "eeeee2", "yel0": "c99a12", "yel1": "f2cf3a",
    "nettle0": "1d2f17", "nettle1": "304c26", "dock0": "2c4a1e", "dock1": "47692c", "dockr": "6a3a26",
    "purp0": "6a3f7a", "purp1": "9a66b0",
    "fern0": "24391a", "fern1": "3b5a24", "fern2": "587a31",
    "lit0": "3e2c1a", "lit1": "5c3d20", "lit2": "7c5428", "lit3": "9a6c34",
    "blue0": "3e4290", "blue1": "6a70c4",
    "lawn0": "2c4719", "lawn1": "3d5f22", "lawn2": "4f742b", "lawn3": "638a34",
    "daisy": "eceee4", "daisyc": "e8c22a",
    "hstem0": "1a2313", "hstem1": "27351b", "hstem2": "364724",
    "hpurp0": "351c33", "hpurp1": "4e2b4b", "hpurp2": "6a3c65", "hpurp3": "83517d",
    "moss0": "172410", "moss1": "233617", "moss2": "31491f", "moss3": "425e29",
    "rock0": "34373a", "rock1": "4e5255", "rock2": "6b7072", "rock3": "868b8b",
    "rust0": "5a2b1d", "rust1": "7c3e29", "rust2": "9d5336", "rust3": "b86c48",
    "rush0": "203014", "rush1": "32461d", "rush2": "475e28", "rush3": "5f7534",
    "wheat0": "8a6d2c", "wheat1": "b49342", "wheat2": "d7b75c", "wheat3": "eed480",
    "rape_g0": "1a3014", "rape_g1": "2c4d1e", "rape_g2": "466e26", "rape_ol": "364a16",
    "rape0": "969412", "rape1": "c8c414", "rape2": "e6e21c", "rape3": "f4f042",
    "sunf_ol": "2c210e", "sunf0": "c98416", "sunf1": "eab624", "sunf2": "f8d648", "sunf3": "fff088",
    "sunk0": "26140a", "sunk1": "402410", "sunk2": "784818",
    "sfg0": "172d12", "sfg1": "25451c", "sfg2": "396326", "sfg3": "548234",
    "veg0": "26441b", "veg1": "3d6628", "veg2": "5a8838", "soil0": "483625", "soil1": "5c4630",
}
P = {k: np.array([int(v[i:i + 2], 16) for i in (0, 2, 4)], np.uint8) for k, v in PAL.items()}

# flowering months as season numbers (global `season`: 0 = 1 March, 1 = 1 June, 2 = 1 Sept, 3 = 1 Dec)
FLOWERS = {"buttercup": [0.55, 2.0], "campion": [0.45, 2.35], "cow_parsley": [0.35, 1.65],
           "stitchwort": [0.3, 1.4], "thistle": [1.2, 2.3], "bluebell": [0.2, 0.85],
           "lawn_daisy_0": [0.15, 2.45], "lawn_daisy_1": [0.15, 2.45],
           "heather_0": [0.0, 4.0], "heather_1": [0.0, 4.0], "heather_2": [0.0, 4.0],
           "heather_rust_0": [0.0, 4.0], "scrag_0": [0.0, 4.0], "scrag_1": [0.0, 4.0],
           "wheat_0": [0.0, 4.0], "wheat_1": [0.0, 4.0],
           "rape_0": [0.0, 4.0], "rape_1": [0.0, 4.0], "rape_2": [0.0, 4.0],
           "sunflower_0": [0.0, 4.0], "sunflower_1": [0.0, 4.0], "sunflower_2": [0.0, 4.0],
           "crop_row_0": [0.0, 4.0], "plough_0": [0.0, 4.0]}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=OUT)
    ap.add_argument("--check", default="")
    a = ap.parse_args()
    rng = np.random.default_rng(SEED)
    img = np.zeros((H, W, 4), np.uint8)
    cells = {}

    def put(x, y, c, box):
        x0, y0, x1, y1 = box
        if x0 <= x < x1 and y0 <= y < y1:
            img[y, x, :3] = P[c]
            img[y, x, 3] = 255

    def blade(ox, oy, h, lean, cols, box, wide=2):
        """One blade from (ox, oy) up h texels; 2 texels wide for its first `wide` texels; colour by height."""
        for k in range(h):
            t = k / max(h - 1, 1)
            x = int(round(ox + lean * t ** 1.6))
            ci = min(int(t * len(cols) * 0.999 + 0.15), len(cols) - 1)
            put(x, oy - k, cols[ci], box)
            if k < wide:
                put(x + (1 if lean >= 0 else -1), oy - k, cols[max(ci - 1, 0)], box)

    SETS = [["g1", "g2", "g3", "g4"], ["g0", "g1", "g2", "g3"], ["g1", "g2", "g3", "g4", "g5"],
            ["g1", "g2", "y3", "y4"], ["g1", "g2", "g3", "g4"]]

    def grass(name, x0, y0, w, h, n, hmin, hmax, spread, seeds=0, base=2, wide=2):
        box = (x0, y0, x0 + w, y0 + h)
        yb = y0 + h - 1
        # a dark, close base so the clump reads as a mat, not separate sticks
        for x in range(x0 + 1, x0 + w - 1):
            for k in range(int(rng.integers(1, base + 1))):
                put(x, yb - k, "g1" if k == 0 else "g2", box)
        for i in range(n):
            fx = int(rng.integers(x0 + 1, x0 + w - 1))
            lean = float(rng.normal(0, spread)) + (fx - (x0 + w / 2)) * 0.18
            blade(fx, yb, int(rng.integers(hmin, hmax + 1)), lean, SETS[int(rng.integers(0, len(SETS)))], box, wide)
        for i in range(seeds):                    # seed heads: a tan spike on a long stem
            sx = int(rng.integers(x0 + 3, x0 + w - 3))
            top = y0 + int(rng.integers(0, 3))
            lean = int(rng.integers(-1, 2))
            for k in range(top + 4, yb):
                put(sx + (lean if k < top + 9 else 0), k, "g3", box)
            for dy in range(5):
                put(sx, top + dy, "seed3" if dy == 0 else ("seed" if dy < 4 else "seed2"), box)
                if dy in (1, 2, 3):
                    put(sx + 1, top + dy, "seed2", box)
        cells[name] = [x0, y0, w, h]

    def flowers(name, x0, y0, w, h, petal, n_fl, umbel=False, star=False):
        box = (x0, y0, x0 + w, y0 + h)
        grass(name, x0, y0, w, h, 16, int(h * 0.3), int(h * 0.7), 2.4)
        p0, p1 = petal
        for i in range(n_fl):
            fx = int(rng.integers(x0 + 3, x0 + w - 3))
            fy = y0 + int(rng.integers(1, max(2, h // 3)))
            lean = int(rng.integers(-1, 2))
            for k in range(fy + 2, y0 + h - 1):
                put(fx + (lean if k < fy + 5 else 0), k, "g2", box)
            if umbel:
                wd = int(rng.integers(5, 7))
                for dx in range(1, wd - 1):
                    put(fx - wd // 2 + dx, fy, p1, box)
                for dx in range(wd):
                    put(fx - wd // 2 + dx, fy + 1, p1 if 0 < dx < wd - 1 else p0, box)
                put(fx - 1, fy + 2, p0, box); put(fx, fy + 2, p0, box)
            else:
                put(fx, fy, p1, box); put(fx + 1, fy, p1, box)
                put(fx, fy + 1, p1, box); put(fx + 1, fy + 1, p0, box)
                if star:
                    put(fx - 1, fy, p0, box)
                elif rng.random() < 0.5:
                    put(fx, fy - 1, p1, box)
        cells[name] = [x0, y0, w, h]

    x = 0
    for k in range(4):     # turf: dense, short, a blade in nearly every column
        grass(f"turf_{k}", x, 0, 32, 8, 34, 3, 8, 1.2, base=3)
        x += 32
    for k in range(4):
        grass(f"short_{k}", x, 0, 28, 12, 26, 5, 12, 1.6, base=2)
        x += 28
    for k in range(4):
        grass(f"mid_{k}", x, 0, 24, 18, 22, 7, 18, 2.2, seeds=k % 2)
        x += 24
    for k in range(4):
        grass(f"long_{k}", x, 0, 24, 28, 24, 10, 27, 3.0, seeds=2 + k % 2)
        x += 24
    # row 2
    x, y = 0, 36
    for k in range(2):     # tall seed stems over a little grass
        box = (x, y, x + 16, y + 34)
        grass(f"seed_{k}", x, y, 16, 34, 8, 6, 14, 2.0)
        for i in range(3):
            sx = x + 3 + i * 4 + int(rng.integers(0, 2))
            top = y + int(rng.integers(0, 6))
            for kk in range(top + 5, y + 33):
                put(sx, kk, "g3" if kk > top + 12 else "y3", box)
            for dy in range(6):
                put(sx - (1 if dy % 2 else 0), top + dy, "seed3" if dy < 2 else "seed", box)
                if dy in (1, 3):
                    put(sx + 1, top + dy, "seed2", box)
        cells[f"seed_{k}"] = [x, y, 16, 34]
        x += 16
    flowers("buttercup", x, y + 16, 18, 18, ("yel0", "yel1"), 7); x += 18
    flowers("campion", x, y + 8, 18, 26, ("pink0", "pink1"), 6); x += 18
    flowers("stitchwort", x, y + 14, 20, 20, ("white0", "white1"), 9, star=True); x += 20
    flowers("cow_parsley", x, y + 0, 26, 38, ("white0", "white1"), 5, umbel=True); cells["cow_parsley"][3] = 38; x += 26
    # nettle: dark serrated leaves in pairs up a stem
    x0, y0, w, h = x, y + 6, 18, 28
    box = (x0, y0, x0 + w, y0 + h)
    for k in range(h - 2):
        put(x0 + 9, y0 + h - 1 - k, "nettle1", box)
    for lv in range(6):
        yy = y0 + h - 4 - lv * 4
        for dx in range(1, 7 - lv // 2):
            for side in (-1, 1):
                put(x0 + 9 + side * dx, yy - (dx // 2), "nettle0" if dx > 2 else "nettle1", box)
                put(x0 + 9 + side * dx, yy - (dx // 2) + 1, "nettle0", box)
    cells["nettle"] = [x0, y0, w, h]
    x += 18
    # dock: broad leaves fanning out low, a rusty seed spike
    x0, y0, w, h = x, y + 10, 26, 24
    box = (x0, y0, x0 + w, y0 + h)
    cx = x0 + w // 2
    for ang in np.linspace(0.3, np.pi - 0.3, 7):
        L = int(rng.integers(8, 12))
        for k in range(L):
            xx = int(round(cx + np.cos(ang) * k * 1.1))
            yy = int(round(y0 + h - 1 - np.sin(ang) * k * 0.75))
            put(xx, yy, "dock0" if k < L - 3 else "dock1", box)
            put(xx, yy - 1, "dock1", box)
            put(xx, yy - 2, "dock1" if k < L - 2 else "g4", box)
            if 2 < k < L - 1:
                put(xx + (1 if np.cos(ang) > 0 else -1), yy, "g1", box)
    for kk in range(y0, y0 + h - 6):
        put(cx, kk, "dockr" if kk < y0 + 9 else "g2", box)
        if kk < y0 + 9 and kk % 2 == 0:
            put(cx - 1, kk, "dockr", box); put(cx + 1, kk + 1, "seed2", box)
    cells["dock"] = [x0, y0, w, h]
    x += 26
    # thistle: grey-green spiky leaves, purple heads
    x0, y0, w, h = x, y + 4, 20, 30
    box = (x0, y0, x0 + w, y0 + h)
    cx = x0 + 10
    for kk in range(y0 + 4, y0 + h):
        put(cx, kk, "g2", box)
    for lv in range(5):
        yy = y0 + h - 3 - lv * 5
        for dx in range(1, 7 - lv):
            for side in (-1, 1):
                put(cx + side * dx, yy - (dx % 2), "g3" if dx < 3 else "g4", box)
    for hx in (cx - 3, cx + 3, cx):
        hy = y0 + (0 if hx == cx else 3)
        put(hx, hy, "purp1", box); put(hx + 1, hy, "purp1", box)
        put(hx, hy + 1, "purp0", box); put(hx + 1, hy + 1, "purp0", box)
        put(hx, hy + 2, "g3", box); put(hx + 1, hy + 2, "g2", box)
    cells["thistle"] = [x0, y0, w, h]
    x += 20
    for k in range(4):     # edge turf: narrow, short clumps for the tarmac edge (a wide card would hang over the road)
        grass(f"edge_{k}", x + 2, y + 27, 14, 7, 16, 3, 7, 1.0, base=2)
        x += 16
    # wood floor: bracken / fern fronds (arching, leaflets in pairs), leaf litter mats, a bluebell clump
    for k in range(3):
        x0, y0, w, h = x, y + 12, 26, 22
        box = (x0, y0, x0 + w, y0 + h)
        cx = x0 + w // 2
        for f in range(int(rng.integers(4, 7))):
            ang = float(rng.uniform(0.75, np.pi - 0.75))
            L = int(rng.integers(11, 16))
            for s in range(L):
                tt = s / L
                fx = cx + np.cos(ang) * s * (0.8 + 0.5 * tt)
                fy = y0 + h - 2 - np.sin(ang) * s * 1.1 + (tt ** 2) * 6      # arching over
                xx, yy = int(round(fx)), int(round(fy))
                put(xx, yy, "fern1", box)
                ll = int(round((1 - tt) * 3.5)) if s > 1 else 0
                for q in range(1, ll + 1):                              # leaflets either side
                    put(xx, yy - q, "fern2" if q < ll else "fern1", box)
                    put(xx, yy + q, "fern0", box)
        cells[f"fern_{k}"] = [x0, y0, w, h]
        x += 26
    for k in range(2):
        x0, y0, w, h = x, y + 28, 32, 6
        box = (x0, y0, x0 + w, y0 + h)
        for xx in range(x0, x0 + w):
            top = y0 + h - 1 - int(rng.integers(1, 4 if 3 < xx - x0 < w - 4 else 2))
            for yy in range(top, y0 + h):
                put(xx, yy, ["lit0", "lit1", "lit2", "lit3"][int(rng.integers(0, 4)) if yy > top else 3 - int(rng.integers(0, 2))], box)
        cells[f"litter_{k}"] = [x0, y0, w, h]
        x += 32
    x0, y0, w, h = x, y + 18, 16, 16
    box = (x0, y0, x0 + w, y0 + h)
    grass("bluebell", x0, y0, w, h, 10, 4, 10, 1.4)
    for i in range(4):
        sx = x0 + 3 + i * 3
        top = y0 + int(rng.integers(1, 5))
        for kk in range(top, y0 + h - 1):
            put(sx, kk, "g2", box)
        for dy in range(3):
            put(sx + 1, top + dy, "blue1" if dy < 2 else "blue0", box)
    cells["bluebell"] = [x0, y0, w, h]
    x += 16

    # mown lawn (town verges and front gardens): short, even blades, a few daisies (in the free band y 30..34)
    def lawn(name, x0, daisies):
        y0, w, h = 30, 20, 5
        box = (x0, y0, x0 + w, y0 + h)
        for xx in range(x0, x0 + w):
            top = y0 + int(rng.integers(0, 3))
            for yy in range(top, y0 + h):
                c = "lawn0" if yy == y0 + h - 1 else ("lawn3" if yy == top and rng.random() < 0.45 else ("lawn2" if yy < y0 + 3 else "lawn1"))
                put(xx, yy, c, box)
        for i in range(daisies):
            dx = x0 + 2 + int(rng.integers(0, w - 4))
            dy = y0 + int(rng.integers(0, 2))
            put(dx, dy, "daisy", box); put(dx + 1, dy, "daisyc", box); put(dx + 2, dy, "daisy", box)
            put(dx + 1, dy - 1 if dy > y0 else dy + 1, "daisy", box)
        cells[name] = [x0, y0, w, h]
    for k in range(4):
        lawn(f"lawn_{k}", k * 20, 0)
    lawn("lawn_daisy_0", 80, 2)
    lawn("lawn_daisy_1", 100, 3)

    # Moorland heather & moss (row 3: y = 80..104): low, feathery ankle-to-knee-high pixel tufts
    mx = 0
    for k in range(3):
        w, h = 28, 15
        x0, y0 = mx, 86
        box = (x0, y0, x0 + w, y0 + h)
        # Bushy dark-olive woody base + feathery stems
        for xx in range(x0 + 1, x0 + w - 1):
            edge = 1.0 - abs((xx - (x0 + w * 0.5)) / (w * 0.5))
            base_h = max(2, int(round(4 + 4 * edge + rng.integers(-1, 2))))
            for yy in range(y0 + h - base_h, y0 + h):
                c = "hstem0" if yy >= y0 + h - 2 else ("hstem2" if rng.random() < 0.35 else "hstem1")
                put(xx, yy, c, box)
        # Dense heather flower spikes fanning out across the top
        for s in range(11):
            sx = x0 + 3 + int(round(s * (w - 6) / 10.0)) + int(rng.integers(-1, 2))
            edge = 1.0 - abs((sx - (x0 + w * 0.5)) / (w * 0.52))
            sh = max(4, int(round(5 + 7 * edge + rng.integers(-1, 2))))
            lean = ((sx - (x0 + w * 0.5)) / (w * 0.5)) * 2.2
            for step in range(sh):
                tt = step / max(sh - 1, 1)
                fx = int(round(sx + lean * tt))
                fy = y0 + h - 3 - step
                if tt < 0.35:
                    put(fx, fy, "hstem1" if rng.random() < 0.6 else "hpurp0", box)
                else:
                    col = ["hpurp0", "hpurp1", "hpurp2", "hpurp3"][min(3, int(tt * 3.4) + int(rng.integers(0, 2) == 1))]
                    put(fx, fy, col, box)
                    if rng.random() < 0.65:
                        put(fx + (1 if rng.random() < 0.5 else -1), fy, "hpurp1" if tt < 0.7 else "hpurp2", box)
        cells[f"heather_{k}"] = [x0, y0, w, h]
        mx += w + 2

    for k in range(2):
        w, h = 28, 9
        x0, y0 = mx, 92
        box = (x0, y0, x0 + w, y0 + h)
        # Low velvety moorland moss hummocks
        for xx in range(x0 + 1, x0 + w - 1):
            edge = 1.0 - abs((xx - (x0 + w * 0.5)) / (w * 0.5))
            mh = max(2, int(round(2 + 6 * (edge ** 0.7) + rng.integers(-1, 2))))
            top = y0 + h - mh
            for yy in range(top, y0 + h):
                if yy >= y0 + h - 2:
                    c = "moss0"
                elif yy == top:
                    c = "moss3" if rng.random() < 0.65 else "moss2"
                else:
                    c = "moss2" if rng.random() < 0.55 else "moss1"
                put(xx, yy, c, box)
        cells[f"moss_{k}"] = [x0, y0, w, h]
        mx += w + 2

    # Mossy moorland granite scrags / low outcrops peeking through the heather & moss
    for k in range(2):
        w, h = 26, 12
        x0, y0 = mx, 89
        box = (x0, y0, x0 + w, y0 + h)
        peak_x = x0 + (11 if k == 0 else 15)
        for xx in range(x0 + 1, x0 + w - 1):
            dist_p = abs(xx - peak_x) / (w * 0.55)
            rh = max(2, int(round((h - 2) * max(0.0, 1.0 - dist_p * dist_p) + rng.integers(-1, 2))))
            top = y0 + h - rh
            for yy in range(top, y0 + h):
                if yy >= y0 + h - 2 and rng.random() < 0.7:
                    c = "moss0" if rng.random() < 0.6 else "moss1"
                elif yy == top and rng.random() < 0.35:
                    c = "rock3" if xx < peak_x + 2 else "rock2"
                elif xx > peak_x + 3:
                    c = "rock0" if rng.random() < 0.55 else "rock1"
                else:
                    c = "rock2" if yy < top + 3 else "rock1"
                put(xx, yy, c, box)
        # Small dark moss pockets clinging to the rock base
        for _ in range(8):
            rx = x0 + int(rng.integers(2, w - 2))
            ry = y0 + h - int(rng.integers(1, 4))
            put(rx, ry, "moss1" if rng.random() < 0.6 else "moss2", box)
        cells[f"scrag_{k}"] = [x0, y0, w, h]
        mx += w + 2

    # Burnt-copper / rust moorland heather & bracken tuft
    w, h = 28, 15
    x0, y0 = mx, 86
    box = (x0, y0, x0 + w, y0 + h)
    for xx in range(x0 + 1, x0 + w - 1):
        edge = 1.0 - abs((xx - (x0 + w * 0.5)) / (w * 0.5))
        base_h = max(2, int(round(3 + 4 * edge + rng.integers(-1, 2))))
        for yy in range(y0 + h - base_h, y0 + h):
            put(xx, yy, "hstem0" if yy >= y0 + h - 2 else "hstem1", box)
    for s in range(11):
        sx = x0 + 3 + int(round(s * (w - 6) / 10.0)) + int(rng.integers(-1, 2))
        edge = 1.0 - abs((sx - (x0 + w * 0.5)) / (w * 0.52))
        sh = max(4, int(round(5 + 7 * edge + rng.integers(-1, 2))))
        lean = ((sx - (x0 + w * 0.5)) / (w * 0.5)) * 2.2
        for step in range(sh):
            tt = step / max(sh - 1, 1)
            fx = int(round(sx + lean * tt))
            fy = y0 + h - 3 - step
            col = ["rust0", "rust1", "rust2", "rust3"][min(3, int(tt * 3.4))]
            put(fx, fy, col, box)
            if rng.random() < 0.65:
                put(fx + (1 if rng.random() < 0.5 else -1), fy, "rust1" if tt < 0.65 else "rust2", box)
    cells["heather_rust_0"] = [x0, y0, w, h]
    mx += w + 2

    # Spiky dark-olive moorland rush / sedge tuft
    w, h = 24, 18
    x0, y0 = mx, 83
    box = (x0, y0, x0 + w, y0 + h)
    for s in range(12):
        sx = x0 + 3 + int(round(s * (w - 6) / 11.0))
        lean = ((sx - (x0 + w * 0.5)) / (w * 0.5)) * 4.5
        sh = int(rng.integers(10, 17))
        for step in range(sh):
            tt = step / max(sh - 1, 1)
            fx = int(round(sx + lean * (tt ** 1.2)))
            fy = y0 + h - 1 - step
            col = "rush0" if tt < 0.25 else ("rush1" if tt < 0.55 else ("rush2" if tt < 0.85 else "rush3"))
            put(fx, fy, col, box)
    cells["rush_0"] = [x0, y0, w, h]
    mx += w + 2

    # Row 4 (y = 104..144): Farmland crops — golden wheat, oilseed rape, sunflowers, sprouting veg rows
    fx_c = 0
    # 1. Golden Wheat (28 x 28 px ≈ 88 cm tall)
    for k in range(2):
        w, h = 28, 28
        x0, y0 = fx_c, 114
        box = (x0, y0, x0 + w, y0 + h)
        for s in range(13):
            sx = x0 + 2 + int(round(s * (w - 5) / 12.0)) + int(rng.integers(-1, 2))
            lean = rng.uniform(-2.2, 2.2)
            sh = int(rng.integers(20, 27))
            for step in range(sh):
                tt = step / max(sh - 1, 1)
                px_ = int(round(sx + lean * (tt ** 1.3)))
                py_ = y0 + h - 1 - step
                if tt < 0.62:
                    put(px_, py_, "wheat0" if tt < 0.25 else "wheat1", box)
                else:
                    # Heavy golden wheat ear
                    put(px_, py_, "wheat3" if tt > 0.82 else "wheat2", box)
                    put(px_ + 1, py_, "wheat2" if tt < 0.85 else "wheat3", box)
        cells[f"wheat_{k}"] = [x0, y0, w, h]
        fx_c += w + 2

    # 2. Oilseed Rape / Rapeseed (3 variants, 28 x 36 px ≈ 1.12 m tall):
    # Branching dark-green stalks + frothy clusters of vivid chartreuse-yellow rapeseed racemes
    # with dark-olive shadow crevices matching the reference art.
    for k in range(3):
        w, h = 28, 36
        x0, y0 = fx_c, 122
        box = (x0, y0, x0 + w, y0 + h)
        # Bushy dark-green lower stem & leaf base
        for xx in range(x0 + 2, x0 + w - 2):
            edge = 1.0 - abs((xx - (x0 + w * 0.5)) / (w * 0.5))
            bh = int(round(9 + 6 * edge + rng.integers(-2, 3)))
            for yy in range(y0 + h - bh, y0 + h):
                if yy >= y0 + h - 3:
                    c = "rape_g0"
                elif yy == y0 + h - bh:
                    c = "rape_g2" if rng.random() < 0.6 else "rape_ol"
                else:
                    c = "rape_g1" if rng.random() < 0.65 else "rape_g0"
                put(xx, yy, c, box)
        # 7 airy branching raceme stalks rising into textured yellow-green blossom clusters
        n_st = 7
        for s in range(n_st):
            sx = x0 + 3 + int(round(s * (w - 7) / (n_st - 1))) + int(rng.integers(-1, 2))
            edge = 1.0 - abs((sx - (x0 + w * 0.5)) / (w * 0.52))
            sh = int(round(24 + 9 * (edge ** 0.55) + rng.integers(-3, 4)))
            sh = min(h - 2, max(19, sh))
            lean = ((sx - (x0 + w * 0.5)) / (w * 0.5)) * 2.4 + rng.uniform(-0.8, 0.8)
            for step in range(sh):
                tt = step / max(sh - 1, 1)
                px_ = int(round(sx + lean * (tt ** 1.25)))
                py_ = y0 + h - 1 - step
                if tt < 0.52:
                    put(px_, py_, "rape_g0" if tt < 0.2 else "rape_g1", box)
                    if rng.random() < 0.5:
                        put(px_ + (1 if rng.random() < 0.5 else -1), py_, "rape_g2" if tt > 0.3 else "rape_g1", box)
                else:
                    # Textured spiky rapeseed raceme florets with dark-green crevice shading
                    bf = (tt - 0.52) / 0.48
                    rad = 2 if bf < 0.65 else 1
                    for dy in range(-1, 2):
                        for dx in range(-rad, rad + 1):
                            if abs(dx) == rad and abs(dy) == 1 and rng.random() < 0.7:
                                continue
                            if dy > 0 and rng.random() < 0.55:
                                c = "rape_ol" if bf < 0.5 else "rape0"
                            elif bf > 0.72 and dy <= 0:
                                c = "rape3" if rng.random() < 0.55 else "rape2"
                            elif bf > 0.35:
                                c = "rape2" if rng.random() < 0.6 else "rape1"
                            else:
                                c = "rape1" if rng.random() < 0.5 else "rape0"
                            put(px_ + dx, py_ + dy, c, box)
        cells[f"rape_{k}"] = [x0, y0, w, h]
        fx_c += w + 2

    # 3. Sunflowers (3 variants, 32 x 56 px ≈ 1.75 m tall):
    # Crisp HD-2D starburst golden petals with dark outline, rich dark-chocolate seed disc,
    # sturdy dark-green stalk, and broad lush heart-shaped leaves matching the reference art.
    sf_specs = [
        (15, 10, 8.8, 4.3,  1.0, [14, 22, 30, 38, 46]),   # tall classic facing slightly left
        (17,  9, 9.2, 4.5, -1.2, [13, 20, 29, 37, 45]),   # tall lush head facing slightly right
        (16, 14, 8.2, 4.0,  0.6, [12, 19, 27, 35, 42]),   # slightly shorter layered plant
    ]
    for k, (hx_o, hy_o, r_pet, r_disc, lean_s, leaf_ys) in enumerate(sf_specs):
        w, h = 32, 56
        x0, y0 = fx_c, 102
        box = (x0, y0, x0 + w, y0 + h)
        hx = x0 + hx_o
        hy = y0 + hy_o
        # 1) Broad lush dark-green leaves & thick outlined stalk
        for yy in range(hy + 5, y0 + h):
            tt = (yy - (hy + 5)) / max(y0 + h - (hy + 5), 1)
            sx = hx + int(round(lean_s * (tt - 0.35)))
            put(sx - 2, yy, "sfg0", box)
            put(sx - 1, yy, "sfg1" if yy > y0 + h - 14 else "sfg2", box)
            put(sx,     yy, "sfg2" if yy > y0 + h - 10 else "sfg3", box)
            put(sx + 1, yy, "sfg1", box)
            put(sx + 2, yy, "sfg0", box)
            dy_s = yy - hy
            if dy_s in leaf_ys:
                side_l = -1 if (leaf_ys.index(dy_s) + k) % 2 == 0 else 1
                # Heart-shaped drooping sunflower leaf (up to 10 px wide, 5 px thick)
                for dx in range(1, 11):
                    lx = sx + side_l * dx
                    droop = int(round(0.32 * dx + 0.04 * dx * dx))
                    ly = yy + droop
                    half_t = 2 if dx <= 6 else (1 if dx <= 8 else 0)
                    for oy in range(-half_t - 1, half_t + 2):
                        if oy == -half_t - 1 or oy == half_t + 1 or dx == 10:
                            put(lx, ly + oy, "sfg0", box)
                        elif oy < 0:
                            put(lx, ly + oy, "sfg3" if dx < 6 else "sfg2", box)
                        elif oy == 0:
                            put(lx, ly + oy, "sfg2", box)
                        else:
                            put(lx, ly + oy, "sfg1", box)
        # Bushy dark-green leaf collar right behind the lower rim of the flower head
        for dy in range(3, 11):
            span = max(3, 10 - dy)
            for dx in range(-span, span + 1):
                if abs(dx) == span or dy == 10:
                    put(hx + dx, hy + dy, "sfg0", box)
                else:
                    put(hx + dx, hy + dy, "sfg1" if (dx + dy) % 2 == 0 else "sfg2", box)
        # 2) Starburst 14-petal golden sunflower head with crisp dark outline
        n_pet = 14
        rot = 0.22 * k
        for dy in range(-11, 12):
            for dx in range(-11, 12):
                r = float(np.hypot(dx, dy))
                ang = float(np.arctan2(dy, dx)) + rot
                # Pointed petal envelope: sharp starburst tips
                spike = abs(np.cos(n_pet * 0.5 * ang)) ** 0.65
                outer_r = r_disc + (r_pet - r_disc) * (0.48 + 0.52 * spike)
                if r <= r_disc:
                    # Textured dark-chocolate seed centre with warm amber inner ring
                    if r > r_disc - 1.1:
                        c = "sunk2" if ((dx + dy) & 1) == 0 else "sunk1"
                    elif r > r_disc - 2.4:
                        c = "sunk1" if ((dx * 3 + dy) & 1) == 0 else "sunk0"
                    else:
                        c = "sunk0" if ((dx + dy * 2) % 3) != 0 else "sunk1"
                    put(hx + dx, hy + dy, c, box)
                elif r <= outer_r:
                    # Golden petals: darker orange-gold near disc, sunlit yellow at upper tips
                    frac = (r - r_disc) / max(outer_r - r_disc, 0.5)
                    if frac < 0.25:
                        c = "sunf0"
                    elif dy < -2 and frac > 0.55:
                        c = "sunf3"
                    elif dy < 2 and frac > 0.35:
                        c = "sunf2"
                    else:
                        c = "sunf1" if frac > 0.35 else "sunf0"
                    put(hx + dx, hy + dy, c, box)
                elif r <= outer_r + 1.15:
                    # Crisp 1-pixel dark HD-2D outline around the starburst petals
                    put(hx + dx, hy + dy, "sunf_ol", box)
        cells[f"sunflower_{k}"] = [x0, y0, w, h]
        fx_c += w + 2

    # 4. Sprouting Green Veg / Brassica Crop Row (26 x 12 px ≈ 38 cm tall over dark ploughed earth)
    w, h = 26, 12
    x0, y0 = fx_c, 130
    box = (x0, y0, x0 + w, y0 + h)
    for xx in range(x0 + 1, x0 + w - 1):
        put(xx, y0 + h - 1, "soil0" if xx % 2 == 0 else "soil1", box)
        put(xx, y0 + h - 2, "soil1" if rng.random() < 0.6 else "soil0", box)
    for cx_v in (x0 + 6, x0 + 13, x0 + 20):
        for dx in range(-3, 4):
            lh = 5 - abs(dx) + int(rng.integers(0, 2))
            for dy in range(lh):
                put(cx_v + dx, y0 + h - 3 - dy, "veg2" if dy >= lh - 2 else ("veg1" if dy > 0 else "veg0"), box)
    cells["crop_row_0"] = [x0, y0, w, h]
    fx_c += w + 2

    # 5. Dark Ploughed Earth Furrow Ridge (28 x 9 px: rich tilled brown soil with sparse tiny sprouts)
    w, h = 28, 9
    x0, y0 = fx_c, 133
    box = (x0, y0, x0 + w, y0 + h)
    for xx in range(x0, x0 + w):
        ridge = int(round(3 + 3 * (0.5 + 0.5 * np.sin((xx - x0) * 0.7)) + rng.integers(-1, 2)))
        top = max(y0 + 1, y0 + h - ridge)
        for yy in range(top, y0 + h):
            c = "soil0" if (yy >= y0 + h - 2 or rng.random() < 0.55) else "soil1"
            put(xx, yy, c, box)
        if (xx - x0) in (5, 14, 22):
            put(xx, top - 1, "veg1", box)
            put(xx + 1, top - 1, "veg2", box)
    cells["plough_0"] = [x0, y0, w, h]
    fx_c += w + 2

    os.makedirs(a.out, exist_ok=True)
    Image.fromarray(img, "RGBA").save(os.path.join(a.out, "grass_atlas.png"))
    json.dump({"size": [W, H], "ppm": PPM, "cells": cells, "flowers": FLOWERS},
              open(os.path.join(a.out, "grass.json"), "w"), indent=1)
    print(f"grass_atlas.png {W} x {H}, {len(cells)} cells, row 2 ends at x {x}")
    if a.check:
        k = 6
        big = np.kron(img, np.ones((k, k, 1), np.uint8))
        bg = np.zeros_like(big); bg[..., :3] = (190, 190, 180); bg[..., 3] = 255
        al = big[..., 3:4] / 255.0
        out = (big[..., :3] * al + bg[..., :3] * (1 - al)).astype(np.uint8)
        Image.fromarray(out, "RGB").save(a.check)


if __name__ == "__main__":
    main()
