"""The texture atlas of the seasonal vegetation kit (tools/blender/vegetation_kit.py; owner,
15 Nov 2026: "remake tree, bushes, hedge models and dry stone wall ... change in seasons mode").

    python tools/make_vegetation_textures.py [--out assets/textures/vegetation_atlas.png]

One 1024 x 1024 image shared by every kit model (the game's season shader colours it):
  Q0  x 0-512,    y 0-512     broadleaf leaf cluster, grey (the shader tints it by season), alpha
  Q1  x 512-1024, y 0-512     bare twigs in the same footprint (winter), real colour, alpha
  R2  x 0-512,    y 512-768   conifer needle spray, grey, alpha
  R3  x 512-1024, y 512-768   dry stone, real colour, opaque
  R4  x 0-256,    y 768-1024  oak / ash bark, real colour
  R5  x 256-512,  y 768-1024  birch bark, real colour
  R6  x 512-1024, y 768-1024  small-leaf hedge cluster (hawthorn), grey, alpha
Pixel y counts from the top (as UV v in the game). Swap any region for your own art.
"""
import argparse
import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

S = 2          # supersampling


def leaf_cluster(w, h, rng, leaves=150, size=(26, 46), twigs=True, small=False):
    im = Image.new("RGBA", (w * S, h * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    cx, cy = w * S / 2, h * S / 2
    if twigs:
        for _ in range(9):
            a = rng.uniform(0, 2 * math.pi)
            r = rng.uniform(0.25, 0.45) * w * S
            d.line([(cx, cy * 1.15), (cx + math.cos(a) * r, cy + math.sin(a) * r * 0.9)], fill=(70, 62, 52, 255),
                   width=int(3 * S))
    for _ in range(leaves):
        # leaves fill a rough blob, denser in the middle
        a = rng.uniform(0, 2 * math.pi)
        rr = (rng.random() ** 0.6) * 0.46
        x = cx + math.cos(a) * rr * w * S
        y = cy + math.sin(a) * rr * h * S
        L = rng.uniform(*size) * S * (0.6 if small else 1.0)
        W = L * rng.uniform(0.42, 0.6)
        ang = rng.uniform(0, 2 * math.pi)
        g = int(rng.uniform(150, 245))
        pts = []
        for k in range(14):
            t = 2 * math.pi * k / 14
            px, py = math.cos(t) * L / 2, math.sin(t) * W / 2 * (1.0 - 0.35 * math.cos(t))
            pts.append((x + px * math.cos(ang) - py * math.sin(ang), y + px * math.sin(ang) + py * math.cos(ang)))
        d.polygon(pts, fill=(g, g, g, 255))
        # midrib
        d.line([pts[0], pts[7]], fill=(int(g * 0.75),) * 3 + (255,), width=max(1, int(S)))
    return im.resize((w, h), Image.LANCZOS)


def twigs(w, h, rng):
    im = Image.new("RGBA", (w * S, h * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)

    def branch(x, y, a, L, wd, depth):
        if depth == 0 or L < 6 * S:
            return
        x2, y2 = x + math.cos(a) * L, y + math.sin(a) * L
        c = int(rng.uniform(70, 100))
        d.line([(x, y), (x2, y2)], fill=(c, int(c * 0.9), int(c * 0.78), 255), width=max(1, int(wd)))
        for _ in range(2 if depth > 1 else 3):
            branch(x2, y2, a + rng.uniform(-0.7, 0.7), L * rng.uniform(0.55, 0.75), wd * 0.68, depth - 1)
    # a fan of twigs growing up and out from the bottom middle, like the top of a bare crown
    cx, cy = w * S / 2, h * S * 0.92
    for k in range(7):
        a = -math.pi / 2 + (k - 3) * 0.32 + rng.uniform(-0.12, 0.12)
        branch(cx + rng.uniform(-12, 12) * S, cy, a, h * S * rng.uniform(0.2, 0.28), 3.4 * S, 6)
    return im.resize((w, h), Image.LANCZOS)


def conifer_spray(w, h, rng):
    im = Image.new("RGBA", (w * S, h * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    for _ in range(8):
        y0 = rng.uniform(0.15, 0.75) * h * S
        x0, x1 = 0.05 * w * S, rng.uniform(0.8, 0.95) * w * S
        sag = rng.uniform(0.05, 0.15) * h * S
        for k in range(160):
            t = k / 160
            x = x0 + (x1 - x0) * t
            y = y0 + sag * t * t
            for sgn in (-1, 1):
                L = (1 - t * 0.6) * rng.uniform(16, 28) * S
                a = sgn * rng.uniform(0.6, 1.1) + 0.2
                g = int(rng.uniform(140, 230))
                d.line([(x, y), (x + math.cos(a) * L * 0.5, y + math.sin(a) * L)], fill=(g, g, g, 255), width=int(1.6 * S))
        d.line([(x0, y0), (x1, y0 + sag)], fill=(90, 80, 70, 255), width=int(2 * S))
    return im.resize((w, h), Image.LANCZOS)


def stone(w, h, rng):
    base = np.zeros((h, w, 3))
    ys, xs = np.mgrid[0:h, 0:w]
    # irregular stones: voronoi cells, each a grey-brown tone, dark gaps between them
    n = 40
    cxs, cys = rng.uniform(0, w, n), rng.uniform(0, h, n)
    tones = rng.uniform(0.42, 0.68, n)
    warm = rng.uniform(-0.04, 0.05, n)
    best = np.full((h, w), 1e9)
    second = np.full((h, w), 1e9)
    idx = np.zeros((h, w), int)
    for k in range(n):
        for ox in (-w, 0, w):
            for oy in (-h, 0, h):
                dd = np.hypot(xs - cxs[k] - ox, (ys - cys[k] - oy) * 1.6)
                closer = dd < best
                second = np.where(closer, best, np.minimum(second, dd))
                idx = np.where(closer, k, idx)
                best = np.where(closer, dd, best)
    t = tones[idx]
    wm = warm[idx]
    base[..., 0] = t * (1 + wm)
    base[..., 1] = t * 0.97
    base[..., 2] = t * (0.9 - wm)
    gap = np.clip((second - best) / 5.0, 0, 1)
    base *= (0.35 + 0.65 * gap)[..., None]
    base *= (1 + 0.12 * rng.standard_normal((h, w)))[..., None]
    img = Image.fromarray((np.clip(base, 0, 1) * 255).astype(np.uint8), "RGB").filter(ImageFilter.SMOOTH)
    return img.convert("RGBA")


def bark(w, h, rng, birch=False):
    a = np.zeros((h, w, 3))
    ys, xs = np.mgrid[0:h, 0:w]
    if birch:
        a[:] = (0.86, 0.85, 0.80)
        for _ in range(60):
            y, x = rng.integers(0, h), rng.integers(0, w)
            L, th = rng.integers(10, 50), rng.integers(2, 6)
            a[max(0, y - th // 2):y + th // 2 + 1, x:x + L] = (0.18, 0.17, 0.16)
    else:
        n = np.cumsum(rng.standard_normal(w)) * 0.05
        stripes = 0.5 + 0.5 * np.sin(xs * 0.35 + n[None, :] * 3 + np.sin(ys * 0.05) * 1.5)
        t = 0.28 + 0.12 * stripes
        a[..., 0], a[..., 1], a[..., 2] = t * 1.05, t * 0.92, t * 0.80
    a *= (1 + 0.08 * rng.standard_normal((h, w)))[..., None]
    return Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8), "RGB").convert("RGBA")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    ap.add_argument("--out", default=os.path.join(root, "assets", "textures", "vegetation_atlas.png"))
    a = ap.parse_args()
    rng = np.random.default_rng(2026)
    atlas = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    atlas.paste(leaf_cluster(512, 512, rng, leaves=520, size=(18, 30)), (0, 0))
    atlas.paste(twigs(512, 512, rng), (512, 0))
    atlas.paste(conifer_spray(512, 256, rng), (0, 512))
    atlas.paste(stone(512, 256, rng), (512, 512))
    atlas.paste(bark(256, 256, rng), (0, 768))
    atlas.paste(bark(256, 256, rng, birch=True), (256, 768))
    atlas.paste(leaf_cluster(512, 256, rng, leaves=1100, size=(14, 22), small=True), (512, 768))
    # bleed colour into transparent pixels (no dark fringes when mipmapped)
    arr = np.asarray(atlas).astype(np.float32)
    rgb, al = arr[..., :3], arr[..., 3:] / 255.0
    from scipy.ndimage import grey_dilation
    filled = rgb.copy()
    for _ in range(6):
        grown = np.stack([grey_dilation(filled[..., c] * (al[..., 0] > 0.5), size=5) for c in range(3)], -1)
        filled = np.where(al > 0.5, rgb, np.maximum(filled, grown))
    arr[..., :3] = filled
    Image.fromarray(arr.astype(np.uint8), "RGBA").save(a.out)
    print("wrote", a.out)


if __name__ == "__main__":
    main()
