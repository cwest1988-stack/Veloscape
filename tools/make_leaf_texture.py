"""Fallen autumn leaves for the road (owner, 15 Nov 2026: "in autumn i want leaves on the road when in
wooded areas so add a leaves on the ground texture to the road").

Writes assets/textures/road_leaves_albedo.png: 1024 x 1024 RGBA, seamless, LEAF_M metres of ground per repeat
(road.gdshader `leaf_m`). RGB = the leaf colour (oak, beech, birch, sycamore-ish shapes in orange,
red, yellow, russet and brown, each shaded along its midrib, with veins). ALPHA IS NOT COVERAGE: it is
0 between leaves and, inside each leaf, a random rank in 0.25..1 that is the same over the whole leaf.
The shader keeps a leaf only where rank > 1 - density, so a thin scatter drops whole leaves instead of
cutting them in half; the hard edges come from that test.

    python tools/make_leaf_texture.py [--out assets/textures/road_leaves_albedo.png] [--seed 7]
"""
import argparse
import math
import random
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

SIZE = 1024
LEAF_M = 2.4          # metres per repeat (keep in step with road.gdshader leaf_m)
PX_PER_M = SIZE / LEAF_M

# (r, g, b) autumn colours, sRGB; weights
PALETTE = [
    ((196, 92, 28), 3),    # orange
    ((168, 52, 26), 2),    # red-brown
    ((214, 158, 46), 2),   # yellow (birch)
    ((128, 72, 34), 3),    # russet / oak brown
    ((92, 58, 32), 2),     # dead brown
    ((150, 110, 50), 1),   # khaki
    ((120, 120, 50), 1),   # olive (still turning)
]


def pick_colour(rng):
    tot = sum(w for _, w in PALETTE)
    x = rng.uniform(0, tot)
    for c, w in PALETTE:
        x -= w
        if x <= 0:
            return c
    return PALETTE[0][0]


def leaf_outline(kind, length, rng):
    """Leaf outline in leaf space: x along the leaf (0 stem .. 1 tip, scaled by length), y across."""
    pts = []
    n = 40
    for side in (1, -1):
        rng_pts = range(n + 1) if side == 1 else range(n, -1, -1)
        for i in rng_pts:
            t = i / n
            if kind == "oak":            # lobed
                w = 0.32 * math.sin(math.pi * t) ** 0.8 * (0.75 + 0.25 * math.cos(t * math.pi * 9))
            elif kind == "beech":        # oval, slightly pointed
                w = 0.30 * math.sin(math.pi * t) ** 0.9 * (1.0 - 0.25 * t)
            elif kind == "birch":        # small, broad triangle-ish with a point
                w = 0.42 * math.sin(math.pi * t ** 0.8) * (1.0 - t) ** 0.4
            else:                        # sycamore / maple: wide with three points
                w = 0.55 * math.sin(math.pi * t) ** 0.7 * (0.7 + 0.3 * abs(math.cos(t * math.pi * 2.5)))
            pts.append((t * length, side * w * length))
    return pts


def draw_leaf(img, cx, cy, ang, length, colour, rank, kind, rng):
    # Leaves are drawn on a local canvas then pasted with wrap-around.
    pad = int(length * 1.2) + 4
    w = h = pad * 2
    leaf = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(leaf)
    ca, sa = math.cos(ang), math.sin(ang)

    def tr(p):
        x, y = p
        x -= length * 0.5
        return (pad + x * ca - y * sa, pad + x * sa + y * ca)

    outline = [tr(p) for p in leaf_outline(kind, length, rng)]
    r, g, b = colour
    k = rng.uniform(0.8, 1.15)
    base = (int(min(255, r * k)), int(min(255, g * k)), int(min(255, b * k)))
    a = int(255 * rank)
    d.polygon(outline, fill=base + (a,))
    # one half a little darker (the leaf is curled), midrib and veins
    half = [tr(p) for p in leaf_outline(kind, length, rng)[: len(outline) // 2]] + [tr((length, 0)), tr((0, 0))]
    dk = tuple(int(c * 0.82) for c in base)
    d.polygon(half, fill=dk + (a,))
    rib = tuple(int(min(255, c * 1.18)) for c in base)
    d.line([tr((-length * 0.12, 0)), tr((length * 0.97, 0))], fill=rib + (a,), width=max(1, int(length * 0.04)))
    for i in range(1, 6):
        t = i / 6.5
        for side in (1, -1):
            d.line([tr((t * length, 0)), tr(((t + 0.12) * length, side * 0.22 * length))],
                   fill=rib + (a,), width=1)
    # paste with wrap-around (seamless), replacing (not blending) where the new leaf is: the rank in
    # alpha must stay one value per leaf
    mask = leaf.split()[3].point(lambda v: 255 if v > 0 else 0)
    for ox in (-SIZE, 0, SIZE):
        for oy in (-SIZE, 0, SIZE):
            x0, y0 = int(cx - pad + ox), int(cy - pad + oy)
            if x0 > SIZE or y0 > SIZE or x0 + w < 0 or y0 + h < 0:
                continue
            img.paste(leaf, (x0, y0), mask)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=str(Path(__file__).resolve().parent.parent / "assets" / "textures" / "road_leaves_albedo.png"))
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--count", type=int, default=1000)
    args = ap.parse_args()
    rng = random.Random(args.seed)
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    kinds = ["oak"] * 3 + ["beech"] * 3 + ["birch"] * 2 + ["sycamore"] * 2
    for i in range(args.count):
        kind = rng.choice(kinds)
        length_m = {"oak": 0.10, "beech": 0.08, "birch": 0.05, "sycamore": 0.12}[kind] * rng.uniform(0.75, 1.3)
        draw_leaf(img, rng.uniform(0, SIZE), rng.uniform(0, SIZE), rng.uniform(0, 2 * math.pi),
                  length_m * PX_PER_M, pick_colour(rng), rng.uniform(0.25, 1.0), kind, rng)
        if i % 100 == 0:
            print("leaves", i)
    # colour bleeds into the transparent gaps so mipmaps don't fringe the leaves with black
    rgb = img.convert("RGB")
    alpha = img.split()[3]
    bled = rgb.filter(ImageFilter.GaussianBlur(6))
    hole = alpha.point(lambda v: 255 if v == 0 else 0)
    rgb.paste(bled, (0, 0), hole)
    out = Image.merge("RGBA", (*rgb.split(), alpha))
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    out.save(args.out)
    cover = sum(1 for v in alpha.getdata() if v > 0) / (SIZE * SIZE)
    print("wrote", args.out, "coverage %.0f%%" % (cover * 100))


if __name__ == "__main__":
    main()
