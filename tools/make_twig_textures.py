"""Photo twig textures for the realistic trees (tools/blender/tree_kit.py; owner, 16 Nov 2026: "realistic
... trees and hedges first").

    python tools/make_twig_textures.py [--species oak,ash,...] [--px 1024]

Cuts every leaf out of the photographed ambientCG leaf sheets (assets/source/foliage, fetched by
tools/fetch_foliage.py), finds each leaf's stalk end (the narrower end of its long axis) and builds,
per species, a 2 x 2 atlas of twig sprays: a thin stem from the bottom middle of the cell (v = 1) to
its top, with real-size leaves attached at nodes along it, alternate or in tip rosettes as the
species grows them, layered back (darker) to front (lit), some turned edge-on. That is how game
trees are made: many small cut-out "twig cards" of photographed leaves.

Writes assets/textures/trees/<species>_twigs.png (RGBA, colour bled into the cut-out so mipmaps have
no dark fringe) and <species>_bark.png / _bark_normal.png (1024 px copies of the bark photo).
"""
import argparse
import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from scipy import ndimage

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "assets", "source", "foliage")
OUT = os.path.join(ROOT, "assets", "textures", "trees")

# leaf set, real leaf length (m), cell size (m), habit, leaves per twig, bark set
SPECIES = {
    "oak":    {"leaves": "LeafSet016", "leaf_m": 0.10, "cell_m": 0.75, "habit": "rosette", "n": 30, "bark": "Bark001",
               "stem": (78, 66, 52)},
    "ash":    {"leaves": "LeafSet013", "leaf_m": 0.12, "cell_m": 0.8, "habit": "pinnate", "n": 4, "bark": "Bark004",
               "stem": (96, 92, 80)},
    "birch":  {"leaves": "LeafSet014", "leaf_m": 0.065, "cell_m": 0.65, "habit": "pendant", "n": 64, "bark": "Bark007",
               "stem": (70, 46, 38)},
    "beech":  {"leaves": "LeafSet014", "leaf_m": 0.08, "cell_m": 0.75, "habit": "spray", "n": 26, "bark": "Bark004",
               "stem": (90, 76, 62)},
    "conifer": {"leaves": "LeafSet019", "leaf_m": 0.32, "cell_m": 0.8, "habit": "frond", "n": 6, "bark": "Bark012",
                "stem": (80, 60, 44)},
}


# colour multiplier per species (r, g, b): summer leaves on the tree are darker and greener than the scans
TINT = {"oak": (0.55, 0.66, 0.45), "ash": (0.7, 0.78, 0.6), "birch": (0.6, 0.7, 0.5), "beech": (0.6, 0.7, 0.5),
        "conifer": (0.75, 0.8, 0.75)}


# ------------------------------------------------------------------------------- leaf sprites
def leaf_sprites(set_id, max_px=700):
    """Every leaf on a sheet as an RGBA image turned so its stalk points down, with the stalk's
    attachment point (x, y) in that image."""
    col = np.asarray(Image.open(os.path.join(SRC, set_id + "_Color.jpg")).convert("RGB"), np.float32)
    op = np.asarray(Image.open(os.path.join(SRC, set_id + "_Opacity.jpg")).convert("L"), np.float32) / 255.0
    mask = op > 0.5
    lab, n = ndimage.label(mask)
    out = []
    for k, sl in enumerate(ndimage.find_objects(lab)):
        if sl is None:
            continue
        sub = lab[sl] == (k + 1)
        if sub.sum() < 400:
            continue
        ys, xs = np.nonzero(sub)
        pts = np.stack([xs, ys], 1).astype(np.float64)
        c = pts.mean(0)
        u, s, vt = np.linalg.svd(pts - c, full_matrices=False)
        axis = vt[0]
        t = (pts - c) @ axis
        lo, hi = t.min(), t.max()
        span = hi - lo
        perp = (pts - c) @ np.array([-axis[1], axis[0]])

        def width_at(f):
            sel = np.abs(t - (lo + f * span)) < span * 0.04
            return np.ptp(perp[sel]) if sel.sum() > 3 else 0.0
        # the stalk end is the narrower of the two ends
        stalk_low = width_at(0.06) < width_at(0.94)
        if not stalk_low:
            axis = -axis
        # rotate so the axis points from stalk (down) to tip (up)
        ang = math.degrees(math.atan2(axis[1], axis[0]))   # image coords, y down
        rot = -90.0 - ang                                   # make axis = (0, -1): tip up
        y0, y1, x0, x1 = sl[0].start, sl[0].stop, sl[1].start, sl[1].stop
        pad = 4
        y0, x0 = max(0, y0 - pad), max(0, x0 - pad)
        y1, x1 = min(mask.shape[0], y1 + pad), min(mask.shape[1], x1 + pad)
        rgba = np.dstack([col[y0:y1, x0:x1], (op[y0:y1, x0:x1] * (lab[y0:y1, x0:x1] == k + 1)) * 255.0])
        im = Image.fromarray(np.clip(rgba, 0, 255).astype(np.uint8), "RGBA")
        im = im.rotate(-rot, resample=Image.BICUBIC, expand=True)   # PIL rotates counter-clockwise
        bb = im.getbbox()
        im = im.crop(bb)
        if max(im.size) > max_px:
            k2 = max_px / max(im.size)
            im = im.resize((max(1, int(im.width * k2)), max(1, int(im.height * k2))), Image.LANCZOS)
        a = np.asarray(im)[:, :, 3]
        rows = np.nonzero(a.max(1) > 128)[0]
        bot = rows[-1] if len(rows) else im.height - 1
        cols = np.nonzero(a[bot] > 128)[0]
        bx = cols.mean() if len(cols) else im.width / 2
        out.append((im, (float(bx), float(bot))))
    return out


# --------------------------------------------------------------------------------- composing
class Cell:
    def __init__(self, px, cell_m, rng):
        self.px, self.m, self.rng = px, cell_m, rng
        self.items = []    # (depth, kind, data)

    def ppm(self):
        return self.px / self.m

    def stem(self, pts, w0, w1, colour, depth=0.5):
        self.items.append((depth, "stem", (pts, w0, w1, colour)))

    def leaf(self, sprite, at, ang_deg, length_m, squash, bright, depth):
        self.items.append((depth, "leaf", (sprite, at, ang_deg, length_m, squash, bright)))

    def render(self):
        S = 2
        im = Image.new("RGBA", (self.px * S, self.px * S), (0, 0, 0, 0))
        for depth, kind, d in sorted(self.items, key=lambda x: x[0]):
            if kind == "stem":
                pts, w0, w1, colour = d
                dr = ImageDraw.Draw(im)
                n = len(pts)
                for i in range(n - 1):
                    w = (w0 + (w1 - w0) * i / max(n - 2, 1)) * S
                    a = (pts[i][0] * S, pts[i][1] * S)
                    b = (pts[i + 1][0] * S, pts[i + 1][1] * S)
                    shade = 0.75 + 0.5 * depth
                    c = tuple(int(min(255, v * shade)) for v in colour) + (255,)
                    dr.line([a, b], fill=c, width=max(1, int(round(w))))
                    r = w / 2
                    dr.ellipse([b[0] - r, b[1] - r, b[0] + r, b[1] + r], fill=c)
            else:
                sprite, at, ang, length_m, squash, bright = d
                img, (bx, by) = sprite
                L = length_m * self.ppm() * S
                k = L / max(img.height, 1)
                w = max(1, int(img.width * k * squash))
                h = max(1, int(img.height * k))
                sp = img.resize((w, h), Image.LANCZOS)
                arr = np.asarray(sp).astype(np.float32)
                arr[:, :, :3] *= bright
                sp = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")
                bxs, bys = bx * k * squash, by * k
                big = Image.new("RGBA", (w * 3, h * 3), (0, 0, 0, 0))
                big.paste(sp, (w, h))
                piv = (w + bxs, h + bys)
                rot = big.rotate(ang, resample=Image.BICUBIC, center=piv)
                im.alpha_composite(rot, (int(at[0] * S - piv[0]), int(at[1] * S - piv[1])))
        return im.resize((self.px, self.px), Image.LANCZOS)


def curve(p0, d0, length, bend, segs, rng):
    """A gently bending stem from p0 heading d0 (radians, image space, -pi/2 = up)."""
    pts = [p0]
    a = d0
    seg = length / segs
    for i in range(segs):
        a += bend / segs + rng.normal(0, 0.06)
        x, y = pts[-1]
        pts.append((x + math.cos(a) * seg, y + math.sin(a) * seg))
    return pts


def point_at(pts, f):
    n = len(pts) - 1
    q = min(n - 1e-6, max(0.0, f * n))
    i = int(q)
    t = q - i
    a, b = pts[i], pts[i + 1]
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t), math.atan2(b[1] - a[1], b[0] - a[0])


def compose(spec, sprites, px, rng, variant):
    c = Cell(px, spec["cell_m"], rng)
    ppm = c.ppm()
    habit = spec["habit"]
    L = spec["leaf_m"]
    stem_col = spec["stem"]
    base = (px * 0.5 + rng.normal(0, px * 0.03), px * 0.995)

    def put(at, ang_img, size_k=1.0, depth=None):
        sp = sprites[rng.integers(len(sprites))]
        dep = rng.random() if depth is None else depth
        bright = 0.55 + 0.55 * dep + rng.normal(0, 0.04)
        squash = 1.0 if rng.random() < 0.6 else rng.uniform(0.35, 0.9)    # some leaves seen edge-on
        # leaf "up" = tip direction; PIL rotate is counter-clockwise in degrees from tip-up
        deg = -math.degrees(ang_img + math.pi / 2)
        c.leaf(sp, at, deg, L * size_k * rng.uniform(0.75, 1.15), squash, bright, dep)

    if habit == "frond":
        # conifer: needle sprays (the photo fronds), fanned from the base
        for i in range(spec["n"]):
            a = -math.pi / 2 + rng.uniform(-0.75, 0.75)
            put((base[0] + rng.normal(0, px * 0.04), base[1] - rng.uniform(0, px * 0.25)), a,
                size_k=rng.uniform(0.9, 1.6))
        return c.render()
    main_len = px * rng.uniform(0.78, 0.92)
    bend = rng.uniform(-0.5, 0.5)
    if habit == "pendant":
        bend = rng.choice([-1, 1]) * rng.uniform(0.35, 0.6)
    pts = curve(base, -math.pi / 2 + rng.normal(0, 0.12), main_len, bend, 14, rng)
    c.stem(pts, 0.011 * ppm, 0.003 * ppm, stem_col, depth=0.45)
    sides = []
    for j in range(rng.integers(2, 4)):
        f = rng.uniform(0.25, 0.7)
        p, a = point_at(pts, f)
        side = 1 if j % 2 == 0 else -1
        sp = curve(p, a + side * rng.uniform(0.5, 0.9), main_len * rng.uniform(0.3, 0.5), side * 0.3, 7, rng)
        c.stem(sp, 0.006 * ppm, 0.002 * ppm, stem_col, depth=0.4)
        sides.append(sp)
    stems = [pts] + sides
    if habit == "rosette":
        # oak: leaves crowded in clusters at the shoot tips and at a few nodes
        for st in stems:
            for f, k in ((1.0, 7), (0.62, 4), (0.32, 3)):
                p, a = point_at(st, min(f, 0.999))
                for i in range(k):
                    fan = a + rng.uniform(-1.5, 1.5)
                    put(p, fan)
    elif habit == "pinnate":
        # ash: compound leaves, a stalk (rachis) with opposite pairs of leaflets and one at the tip
        for st in stems:
            for f in np.linspace(0.15, 1.0, 7):
                p, a = point_at(st, min(f, 0.999))
                put(p, a - 1.0 + rng.normal(0, 0.15))
                put(p, a + 1.0 + rng.normal(0, 0.15))
            p, a = point_at(st, 0.999)
            put(p, a)
    else:
        # birch / beech: alternate leaves all along every shoot, smaller towards the tip
        for st in stems:
            m = max(4, int(spec["n"] / len(stems)))
            for i in range(m):
                f = 0.12 + 0.88 * i / max(m - 1, 1)
                p, a = point_at(st, min(f, 0.999))
                side = 1 if i % 2 == 0 else -1
                ang = a + side * rng.uniform(0.5, 1.1)
                if habit == "pendant":
                    ang = a + side * rng.uniform(0.3, 0.8) + 0.4   # hanging leaves
                put(p, ang, size_k=1.0 - 0.3 * f)
    return c.render()


def bleed(im, passes=12):
    """Spread colour into transparent pixels (so mipmaps don't pull in black at leaf edges)."""
    a = np.asarray(im).astype(np.float32)
    rgb, al = a[:, :, :3], a[:, :, 3]
    known = al > 8
    rgb = rgb * known[..., None]
    w = known.astype(np.float32)
    for _ in range(passes):
        k = np.array([[1, 1, 1], [1, 0, 1], [1, 1, 1]], np.float32)
        srgb = np.stack([ndimage.convolve(rgb[:, :, i], k, mode="nearest") for i in range(3)], -1)
        sw = ndimage.convolve(w, k, mode="nearest")
        fill = (~known) & (sw > 0)
        rgb[fill] = srgb[fill] / sw[fill][..., None]
        known = known | fill
        w = known.astype(np.float32)
    out = np.dstack([rgb, al])
    return Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), "RGBA")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--species", default=",".join(SPECIES))
    ap.add_argument("--px", type=int, default=1024, help="atlas size (2 x 2 twigs)")
    a = ap.parse_args()
    os.makedirs(OUT, exist_ok=True)
    cache = {}
    for name in a.species.split(","):
        spec = SPECIES[name]
        if spec["leaves"] not in cache:
            cache[spec["leaves"]] = leaf_sprites(spec["leaves"])
        sprites = cache[spec["leaves"]]
        rng = np.random.default_rng(sum(ord(ch) * 31 ** i for i, ch in enumerate(name)) % (2 ** 31))   # stable per species
        cell = a.px // 2
        atlas = Image.new("RGBA", (a.px, a.px), (0, 0, 0, 0))
        for v in range(4):
            atlas.alpha_composite(compose(spec, sprites, cell, rng, v), ((v % 2) * cell, (v // 2) * cell))
        # The photographed leaves are pale (shot backlit on a light box): bring them to the deeper,
        # less yellow green of leaves on a tree in daylight (per species, TINT).
        arr = np.asarray(atlas).astype(np.float32)
        arr[:, :, :3] *= np.array(TINT.get(name, (0.7, 0.75, 0.6)), np.float32)
        atlas = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")
        bleed(atlas).save(os.path.join(OUT, f"{name}_twigs.png"))
        for kind, suf in (("Color", "bark"), ("NormalGL", "bark_normal")):
            src = os.path.join(SRC, f"{spec['bark']}_{kind}.jpg")
            Image.open(src).convert("RGB").resize((1024, 1024), Image.LANCZOS).save(os.path.join(OUT, f"{name}_{suf}.png"))
        print(f"{name}: {len(sprites)} leaves from {spec['leaves']}, bark {spec['bark']}")


if __name__ == "__main__":
    main()
