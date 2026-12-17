"""Seamless leaf texture for the continuous hedges (game/scripts/hedge_rows.gd, shaders/hedge_row.gdshader;
owner, 15 Nov 2026: "start again with hedges and hedgerows, it should be a solid seamless bush").

    python tools/make_hedge_texture.py [--out assets/textures/hedge_leaves.png] [--size 512]

One tile = 0.9 m of hedge face. Data texture (the shader colours it by season), RGB:
  R  leaf brightness: three layers of small hawthorn-sized leaves (back dark, middle, front bright),
     each leaf lit along its length; the gaps between leaves are 0 (deep shade inside the hedge)
  G  leaf coverage for cut-out cards: front leaves 1, middle-layer leaves 0.6, gaps 0 (a card keeps
     both layers in its middle and only the front leaves towards its ragged edge)
  B  twig coverage: a tangle of thin brown twigs for the bare winter hedge
Everything wraps at the edges, so it tiles with no seam.

Also writes hedge_sprays.png beside it (owner, 15 Nov 2026, with a photo of an untrimmed hedgerow:
"more bushy! they are still too smooth"): a 2 x 2 atlas of sprigs, each cell ~0.9 m, the twig's base at
the bottom middle (v = 1) and its tip at the top: a curving stem with side shoots and leaves along
them. RGBA: R leaf / twig brightness, G the whole twig (also under leaves: it shows when they fall),
B leaf coverage (a leaf wins over the twig while in leaf), A cut-out.

And hedge_clusters.png (owner: "hedges are rough like tree canopies"): a 2 x 2 atlas of leaf clumps,
each cell ~1 m, the clump a lumpy ragged blob of a few hundred small leaves, lighter towards its top
and edge and darker inside, with gaps. RGBA: R brightness, G twigs inside the clump (winter), B -,
A cut-out (leaves or twigs).
"""
import argparse
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

S = 2   # supersampling

# Photo leaves (owner, 16 Nov 2026: realistic world, "hedges next"): with the ambientCG leaf sheets in
# assets/source/foliage (tools/fetch_foliage.py) every leaf is a stamped photograph instead of a drawn
# shape. Its own light and shade (midrib, veins, curl) becomes the brightness channel the shader colours,
# relative to the leaf's mean, so the season colours keep working. The mix for a hawthorn hedgerow:
# small lobed leaves (the oak sheet at hawthorn size), hazel-like and oval leaves. --drawn = the old look.
PHOTO_MIX = [("LeafSet016", 0.6), ("LeafSet014", 0.25), ("LeafSet023", 0.15)]
PHOTO = []        # [(LA image: L = brightness relative to the leaf's mean x 0.88, A = cut-out), weight]


def load_photo_leaves():
    here = os.path.dirname(os.path.abspath(__file__))
    sys.path.insert(0, here)
    import make_twig_textures as mt   # noqa: E402
    if not os.path.exists(os.path.join(mt.SRC, PHOTO_MIX[0][0] + "_Color.jpg")):
        return False
    for set_id, wgt in PHOTO_MIX:
        sprites = mt.leaf_sprites(set_id, max_px=160)
        for im, _base in sprites:
            a = np.asarray(im).astype(np.float32)
            g = a[:, :, 0] * 0.3 + a[:, :, 1] * 0.59 + a[:, :, 2] * 0.11
            m = a[:, :, 3] > 128
            mean = g[m].mean() if m.any() else 128.0
            rel = np.clip(np.clip(g / max(mean, 1.0), 0.55, 1.3) * 0.88, 0.0, 1.0)   # mean ~0.88, like the drawn leaves
            la = Image.fromarray(np.dstack([rel * 255.0, a[:, :, 3]]).astype(np.uint8), "LA")
            PHOTO.append((la, wgt / len(sprites)))
    return True


def stamp(lum, cover_imgs, rng, cx, cy, length, ang, bright, wrap_w=None):
    """A photo leaf centred on (cx, cy), its tip pointing along ang (image coords, y down), length px:
    brightness into `lum` (x bright), full coverage into every image of `cover_imgs`."""
    ws = [w for _, w in PHOTO]
    la = PHOTO[rng.choice(len(PHOTO), p=np.array(ws) / sum(ws))][0]
    k = length / la.height
    sp = la.resize((max(1, int(la.width * k * rng.uniform(0.85, 1.1))), max(1, int(la.height * k))), Image.BILINEAR)
    sp = sp.rotate(-90.0 - math.degrees(ang), resample=Image.BILINEAR, expand=True)
    l, a = sp.split()
    l = l.point(lambda v: int(min(255, v * bright)))
    offs = wrap_offsets(cx, cy, max(sp.size), wrap_w) if wrap_w else [(0, 0)]
    for dx, dy in offs:
        x0, y0 = int(cx + dx - sp.width / 2), int(cy + dy - sp.height / 2)
        lum.paste(l, (x0, y0), a)
        for c in cover_imgs:
            c.paste(255, (x0, y0, x0 + sp.width, y0 + sp.height), a)


def wrap_offsets(x, y, r, w):
    """Copies of a shape at x, y (radius r) needed so it wraps round a w x w tile."""
    xs = [0] + ([w] if x - r < 0 else []) + ([-w] if x + r > w else [])
    ys = [0] + ([w] if y - r < 0 else []) + ([-w] if y + r > w else [])
    return [(dx, dy) for dx in xs for dy in ys]


def leaf_poly(x, y, length, width, ang):
    """A pointed leaf (hawthorn-ish lobes are too small to see: an ellipse with a point)."""
    pts = []
    for k in range(14):
        t = k / 13.0 * 2 * math.pi
        px = math.cos(t) * length / 2
        py = math.sin(t) * width / 2 * (1.0 - 0.35 * max(math.cos(t), 0) ** 3)
        pts.append((x + px * math.cos(ang) - py * math.sin(ang), y + px * math.sin(ang) + py * math.cos(ang)))
    return pts


def leaf_layer(w, rng, count, size, bright, shade_spread):
    """One layer of leaves: returns (brightness, coverage) float arrays, w x w."""
    lum = Image.new("L", (w, w), 0)
    cov = Image.new("L", (w, w), 0)
    dl, dc = ImageDraw.Draw(lum), ImageDraw.Draw(cov)
    for _ in range(count):
        x, y = rng.uniform(0, w), rng.uniform(0, w)
        length = rng.uniform(*size) * S
        width = length * rng.uniform(0.42, 0.62)
        ang = rng.uniform(0, 2 * math.pi)
        b = bright * rng.uniform(1.0 - shade_spread, 1.0 + shade_spread * 0.5)
        if PHOTO:
            stamp(lum, [cov], rng, x, y, length, ang, b, wrap_w=w)
            continue
        for dx, dy in wrap_offsets(x, y, length, w):
            poly = leaf_poly(x + dx, y + dy, length, width, ang)
            # lit side and shaded side of the midrib: two halves
            dl.polygon(poly, fill=int(np.clip(b * 255, 0, 255)))
            half = [poly[i] for i in range(7, 14)] + [poly[0]]
            dl.polygon(half, fill=int(np.clip(b * 0.82 * 255, 0, 255)))
            dc.polygon(poly, fill=255)
    return np.asarray(lum, np.float32) / 255.0, np.asarray(cov, np.float32) / 255.0


def twig_layer(w, rng, count):
    im = Image.new("L", (w, w), 0)
    d = ImageDraw.Draw(im)

    def branch(x, y, ang, length, width, depth):
        steps = max(2, int(length / (6 * S)))
        for _ in range(steps):
            nx = x + math.cos(ang) * length / steps
            ny = y + math.sin(ang) * length / steps
            for dx, dy in wrap_offsets(x, y, length, w):
                d.line([(x + dx, y + dy), (nx + dx, ny + dy)], fill=255, width=max(1, int(width)))
            x, y = nx, ny
            ang += rng.uniform(-0.35, 0.35)
            if depth < 3 and rng.random() < 0.22:
                branch(x, y, ang + rng.choice((-1, 1)) * rng.uniform(0.4, 1.0), length * 0.55, width * 0.7, depth + 1)
            x %= w
            y %= w

    for _ in range(count):
        branch(rng.uniform(0, w), rng.uniform(0, w), rng.uniform(0, 2 * math.pi), rng.uniform(60, 160) * S,
               rng.uniform(2.0, 3.6) * S, 0)
    return np.asarray(im, np.float32) / 255.0


def sprig(cell, rng, leaves_per_m=95, droop=0.0):
    """One sprig in a cell x cell image: returns (lum, twig mask, alpha) arrays."""
    lum = Image.new("L", (cell, cell), 0)
    twig = Image.new("L", (cell, cell), 0)
    alpha = Image.new("L", (cell, cell), 0)
    leafm = Image.new("L", (cell, cell), 0)
    dl, dt, da = ImageDraw.Draw(lum), ImageDraw.Draw(twig), ImageDraw.Draw(alpha)
    dleaf = ImageDraw.Draw(leafm)
    leaf_spots = []

    def stem(x, y, ang, length, width, depth):
        steps = max(3, int(length / (10 * S)))
        for i in range(steps):
            nx = x + math.cos(ang) * length / steps
            ny = y + math.sin(ang) * length / steps
            if not (0.1 * cell < nx < 0.9 * cell and ny > 0.08 * cell):
                return          # stay inside the cell (leaves reach a little further)
            seg = [(x, y), (nx, ny)]
            dl.line(seg, fill=70, width=max(1, int(width)))
            dt.line(seg, fill=255, width=max(1, int(width)))
            da.line(seg, fill=255, width=max(1, int(width)))
            # leaves along the stem, more towards its tip
            t = (i + 1) / steps
            for _ in range(rng.poisson(length / steps / cell * 0.9 * leaves_per_m / 10.0 * (0.4 + t))):
                leaf_spots.append((nx, ny, ang, depth))
            if depth < 2 and rng.random() < 0.28 - depth * 0.08 and t < 0.85:
                side = rng.choice((-1, 1))
                stem(nx, ny, ang + side * rng.uniform(0.45, 1.05), length * rng.uniform(0.35, 0.6) * (1 - t * 0.5),
                     width * 0.65, depth + 1)
            x, y = nx, ny
            ang += rng.uniform(-0.18, 0.18) + droop
            ang += (cell / 2 - x) / cell * 0.25 * (1 if math.sin(ang) < 0 else -1)   # lean back towards the middle

    stem(cell / 2 + rng.uniform(-0.05, 0.05) * cell, cell - 2, -math.pi / 2 + rng.uniform(-0.25, 0.25),
         cell * rng.uniform(0.82, 0.95), 8.0 * S, 0)
    for x, y, ang, depth in leaf_spots:
        side = rng.choice((-1, 1))
        a = ang + side * rng.uniform(0.6, 1.4)
        length = rng.uniform(26, 44) * S * (cell / (512 * S)) * 1.15
        width = length * rng.uniform(0.5, 0.7)
        cx = x + math.cos(a) * length * 0.55
        cy = y + math.sin(a) * length * 0.55
        b = rng.uniform(0.55, 1.0)
        if PHOTO:
            stamp(lum, [leafm, alpha], rng, cx, cy, length * 1.15, a, b)
            continue
        poly = leaf_poly(cx, cy, length, width, a)
        dl.polygon(poly, fill=int(b * 255))
        dl.polygon([poly[i] for i in range(7, 14)] + [poly[0]], fill=int(b * 0.8 * 255))
        dleaf.polygon(poly, fill=255)
        da.polygon(poly, fill=255)
    f = lambda im: np.asarray(im, np.float32) / 255.0
    return f(lum), f(twig), f(leafm), f(alpha)


def cluster(cell, rng):
    lum = Image.new("L", (cell, cell), 0)
    twig = Image.new("L", (cell, cell), 0)
    alpha = Image.new("L", (cell, cell), 0)
    dl, dt, da = ImageDraw.Draw(lum), ImageDraw.Draw(twig), ImageDraw.Draw(alpha)
    c = cell / 2
    # the clump's outline: a lumpy radius round the middle
    lobes = [(rng.uniform(0.0, 2 * math.pi), rng.uniform(0.06, 0.16), k) for k in (2, 3, 5, 7)]
    def rad(a):
        return 0.40 + sum(amp * math.sin(k * a + ph) for ph, amp, k in lobes) * 0.6
    # twigs from the bottom middle into the clump
    for _ in range(9):
        a = -math.pi / 2 + rng.uniform(-0.75, 0.75)
        x, y = c + rng.uniform(-0.05, 0.05) * cell, cell * 0.92
        length = rng.uniform(0.3, 0.55) * cell
        for i in range(10):
            nx, ny = x + math.cos(a) * length / 10, y + math.sin(a) * length / 10
            for d in (dt, da):
                d.line([(x, y), (nx, ny)], fill=255, width=max(2, int((6 - i * 0.4) * S)))
            dl.line([(x, y), (nx, ny)], fill=80, width=max(2, int((6 - i * 0.4) * S)))
            x, y = nx, ny
            a += rng.uniform(-0.25, 0.25)
    n = 0
    tries = 0
    while n < 520 and tries < 6000:
        tries += 1
        a = rng.uniform(0, 2 * math.pi)
        r = math.sqrt(rng.random()) * rad(a)
        x, y = c + math.cos(a) * r * cell, c + math.sin(a) * r * cell * 0.92
        edge = r / rad(a)
        # thinner towards the edge: ragged outline with gaps
        if rng.random() < edge ** 3 * 0.75:
            continue
        n += 1
        length = rng.uniform(22, 36) * S * (cell / (512 * S))
        width = length * rng.uniform(0.5, 0.68)
        ang = rng.uniform(0, 2 * math.pi)
        # light from above and outside: brighter at the top and the rim, darker deep in the clump
        up = 1.0 - (y / cell)
        b = (0.38 + 0.38 * up + 0.30 * edge) * rng.uniform(0.75, 1.15)
        if PHOTO:
            stamp(lum, [alpha], rng, x, y, length * 1.1, ang, min(b, 1.0))
            continue
        poly = leaf_poly(x, y, length, width, ang)
        dl.polygon(poly, fill=int(np.clip(b, 0, 1) * 255))
        dl.polygon([poly[i] for i in range(7, 14)] + [poly[0]], fill=int(np.clip(b * 0.8, 0, 1) * 255))
        da.polygon(poly, fill=255)
    f = lambda im: np.asarray(im, np.float32) / 255.0
    return f(lum), f(twig), f(alpha)


def clusters(size, rng):
    cell = size // 2 * S
    out = np.zeros((size * S, size * S, 4), np.float32)
    for k in range(4):
        l, t, a = cluster(cell, rng)
        y0, x0 = (k // 2) * cell, (k % 2) * cell
        out[y0:y0 + cell, x0:x0 + cell] = np.stack([l, t, np.zeros_like(l), a], axis=-1)
    return Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8), "RGBA").resize((size, size), Image.LANCZOS)


def sprays(size, rng):
    cell = size // 2 * S
    out = np.zeros((size * S, size * S, 4), np.float32)
    for k in range(4):
        l, t, lf, a = sprig(cell, rng, leaves_per_m=rng.uniform(200, 280), droop=rng.uniform(-0.01, 0.02))
        y0, x0 = (k // 2) * cell, (k % 2) * cell
        out[y0:y0 + cell, x0:x0 + cell] = np.stack([l, t, lf, a], axis=-1)
    im = Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8), "RGBA").resize((size, size), Image.LANCZOS)
    return im


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "..", "assets", "textures", "hedge_leaves.png"))
    ap.add_argument("--size", type=int, default=512)
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--drawn", action="store_true", help="drawn leaf shapes instead of photo leaves")
    a = ap.parse_args()
    if not a.drawn:
        print("photo leaves:", "yes" if load_photo_leaves() else "no (leaf sheets missing: drawn shapes)")
    rng = np.random.default_rng(a.seed)
    w = a.size * S
    k = (a.size / 512.0) ** 2
    # leaves 22-38 px at 512 px per 0.9 m = 3.9-6.7 cm
    back_l, back_c = leaf_layer(w, rng, int(2600 * k), (18, 32), 0.30, 0.35)
    mid_l, mid_c = leaf_layer(w, rng, int(1700 * k), (20, 34), 0.58, 0.30)
    front_l, front_c = leaf_layer(w, rng, int(900 * k), (22, 38), 1.0, 0.25)
    lum = back_l
    lum = lum * (1 - mid_c) + mid_l * mid_c
    lum = lum * (1 - front_c) + front_l * front_c
    # a little ambient occlusion where front leaves overlap the layers below: darken round them
    blur = np.asarray(Image.fromarray((front_c * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(4 * S)),
                      np.float32) / 255.0
    lum *= 1.0 - 0.25 * np.clip(blur - front_c, 0, 1)
    twigs = twig_layer(w, rng, int(70 * k))
    cover = np.maximum(front_c, mid_c * 0.6)   # card cut-out: front leaves 1, middle 0.6, gaps 0
    img = np.stack([lum, cover, twigs], axis=-1)
    out = Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8), "RGB").resize((a.size, a.size), Image.LANCZOS)
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    out.save(a.out)
    print("wrote", os.path.abspath(a.out), "leaf cover %.2f, twigs %.2f" % (float((lum > 0.05).mean()), float(twigs.mean())))
    sp = os.path.join(os.path.dirname(os.path.abspath(a.out)), "hedge_sprays.png")
    sprays(a.size * 2, rng).save(sp)
    print("wrote", sp)
    cp = os.path.join(os.path.dirname(os.path.abspath(a.out)), "hedge_clusters.png")
    clusters(a.size * 2, rng).save(cp)
    print("wrote", cp)


if __name__ == "__main__":
    main()
