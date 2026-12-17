"""More pavement (footway) textures for the town pavements (owner, 15 Nov 2026: "add a more
accurate pavement texture, add more than one to keep it fresh").

    python tools/make_pavement_textures.py [--out assets/textures] [--px 1024]

Writes pavement_strip_1..4_albedo.png in the same layout as the owner's pavement_strip_albedo.png
(variant 0), so road.gd / pavement.gdshader map them the same way: a top-down strip covering 1.8 m of
pavement along the road (image height) by ~2 m across it; the footway surface at x 0..0.89 (x 0 = the
back of the pavement, 0.89 = beside the kerb) and the kerb stones at x 0.90..0.995 on the road side,
two 0.9 m kerb stones per repeat. Seamless top to bottom.

  1  grey concrete flags, 600 x 600 mm (the classic council pavement), a few darker / cracked
  2  buff and grey block paving, 200 x 100 mm in stretcher bond, a soldier course at the kerb
  3  weathered grey tarmac footway with patch repairs and a concrete edging strip at the back
  4  York stone flags in random lengths (older streets, villages)
"""
import argparse
import os

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter

REPEAT = 1.8          # m along the road per image height
SURF = 0.89           # surface runs x 0 .. SURF of the width
KERB0, KERB1 = 0.90, 0.995
ACROSS = 1.84         # m of footway across x 0 .. SURF (pavement.gdshader maps PAVE_W - KERB_W onto it)


def noise(h, w, sigma, rng, wrap=True):
    n = gaussian_filter(rng.standard_normal((h, w)), sigma, mode="wrap" if wrap else "reflect")
    return n / (n.std() + 1e-9)


def coords(px):
    y, x = np.mgrid[0:px, 0:px].astype(np.float64)
    return x / px, y / px          # fractions of width, height


def kerb(img, px, rng, base=(0.62, 0.62, 0.60)):
    """Granite / concrete kerb stones down the road side: 0.9 m long, a joint, a worn top edge."""
    fx, fy = coords(px)
    m = (fx >= KERB0) & (fx <= KERB1)
    along = fy * REPEAT
    stone = np.floor(along / 0.9).astype(int) % 2
    tone = np.where(stone == 0, 1.0, 0.93)
    grain = 1 + 0.06 * noise(px, px, 0.8, rng) + 0.05 * noise(px, px, 6, rng)
    col = np.array(base)[None, None, :] * (tone * grain)[..., None]
    joint = np.abs(((along + 0.45) % 0.9) - 0.45) < 0.012
    edge = np.clip(1 - (KERB1 - fx) / 0.012, 0, 1) + np.clip(1 - (fx - KERB0) / 0.01, 0, 1)
    col = col * (1 - 0.35 * np.clip(edge, 0, 1))[..., None]
    col[joint] *= 0.45
    gutter = (fx > SURF) & (fx < KERB0)
    img[m] = col[m]
    img[gutter] = img[gutter] * 0.55
    return img


def flags(px, rng, size=(0.6, 0.6), base=(0.60, 0.60, 0.58), var=0.07, crack_p=0.06):
    fx, fy = coords(px)
    u = fx / SURF * ACROSS                       # m across from the back
    v = fy * REPEAT                              # m along
    col_i = np.floor(u / size[0]).astype(int)
    row_i = np.floor(v / size[1]).astype(int) % int(round(REPEAT / size[1]))
    key = col_i * 7 + row_i
    tones = rng.uniform(1 - var, 1 + var, 200)
    dark = rng.random(200) < 0.08
    tones[dark] *= 0.8
    t = tones[key % 200]
    grain = 1 + 0.05 * noise(px, px, 0.7, rng) + 0.03 * noise(px, px, 10, rng)
    img = np.array(base)[None, None, :] * (t * grain)[..., None]
    ju = np.abs(((u + size[0] / 2) % size[0]) - size[0] / 2) < 0.006
    jv = np.abs(((v + size[1] / 2) % size[1]) - size[1] / 2) < 0.006
    img[ju | jv] *= 0.55
    # a few cracks
    for k in np.flatnonzero(rng.random(200) < crack_p):
        ci, ri = k // 7, k % 7
        x0 = (ci + rng.uniform(0.2, 0.8)) * size[0]
        y0 = ri * size[1]
        pts = np.linspace(0, 1, 60)
        cx = x0 + np.cumsum(rng.normal(0, 0.006, 60))
        cy = y0 + pts * size[1]
        for a, b in zip(cx, cy):
            ix = int(a / ACROSS * SURF * px)
            iy = int(b / REPEAT * px) % px
            if 0 <= ix < int(SURF * px):
                img[iy, ix] *= 0.6
    return img


def blocks(px, rng):
    fx, fy = coords(px)
    u = fx / SURF * ACROSS
    v = fy * REPEAT
    bw, bh = 0.2, 0.1                            # 200 mm along the road, 100 mm across
    row = np.floor(u / bh).astype(int)
    off = (row % 2) * bw / 2
    bi = np.floor((v + off) / bw).astype(int) % int(round(REPEAT / bw))
    key = (row % 40) * 9 + bi
    pal = np.array([(0.64, 0.56, 0.44), (0.60, 0.53, 0.43), (0.66, 0.58, 0.46), (0.57, 0.52, 0.45)])
    pick = rng.integers(0, len(pal), 400)
    tone = rng.uniform(0.95, 1.04, 400)
    col = pal[pick[key % 400]] * tone[key % 400][..., None]
    grain = 1 + 0.05 * noise(px, px, 0.6, rng)
    img = col * grain[..., None]
    ju = np.abs(((u + bh / 2) % bh) - bh / 2) < 0.005
    jv = np.abs(((v + off + bw / 2) % bw) - bw / 2) < 0.005
    img[ju | jv] *= 0.6
    # soldier course (blocks across) next to the kerb
    sc = u > ACROSS - 0.2
    sv = np.abs(((v + 0.05) % 0.1) - 0.05) < 0.005
    img[sc] = np.array((0.48, 0.47, 0.46))[None, :] * grain[sc][..., None]
    img[sc & sv] *= 0.6
    return img


def tarmac(px, rng):
    fx, fy = coords(px)
    u = fx / SURF * ACROSS
    v = fy * REPEAT
    base = np.array((0.27, 0.27, 0.29))
    n1 = noise(px, px, 0.6, rng)
    stones = (rng.random((px, px)) < 0.05)
    img = base[None, None, :] * (1 + 0.07 * n1 + 0.04 * noise(px, px, 18, rng))[..., None]
    img[stones] *= rng.uniform(1.3, 1.7)
    # patch repairs: darker, crisper rectangles
    for _ in range(1):
        x0, w = rng.uniform(0.2, 1.2), rng.uniform(0.3, 0.7)
        y0, h = rng.uniform(0, REPEAT), rng.uniform(0.3, 0.8)
        m = (u > x0) & (u < x0 + w) & (((v - y0) % REPEAT) < h)
        img[m] *= 0.78
        edge = m & ~((u > x0 + 0.02) & (u < x0 + w - 0.02) & (((v - y0) % REPEAT) > 0.02) & (((v - y0) % REPEAT) < h - 0.02))
        img[edge] *= 0.75
    # concrete edging at the back
    e = u < 0.12
    img[e] = np.array((0.58, 0.58, 0.56))[None, :] * (1 + 0.05 * n1[e])[..., None]
    img[np.abs(u - 0.12) < 0.008] *= 0.5
    return img


def york(px, rng):
    fx, fy = coords(px)
    u = fx / SURF * ACROSS
    v = fy * REPEAT
    img = np.zeros((px, px, 3))
    # courses across the pavement of random widths, each split into random lengths along it
    widths = []
    while sum(widths) < ACROSS - 0.3:
        widths.append(rng.choice([0.45, 0.6, 0.75]))
    widths[-1] += ACROSS - sum(widths)
    edges = np.cumsum([0] + widths)
    for ci in range(len(widths)):
        band = (u >= edges[ci]) & (u < edges[ci + 1])
        lens, acc = [], 0.0
        while acc < REPEAT - 0.35:
            l_ = rng.uniform(0.45, 0.9)
            lens.append(l_)
            acc += l_
        lens[-1] += REPEAT - acc
        cuts = np.cumsum([0] + lens)
        idx = np.searchsorted(cuts, v, side="right") - 1
        tones = rng.uniform(0.85, 1.12, len(lens) + 1)
        warm = rng.uniform(-0.05, 0.06, len(lens) + 1)
        t = tones[np.clip(idx, 0, len(tones) - 1)]
        w = warm[np.clip(idx, 0, len(warm) - 1)]
        base = np.array((0.60, 0.56, 0.48))
        c = np.stack([base[0] * t * (1 + w), base[1] * t, base[2] * t * (1 - w)], -1)
        img[band] = c[band]
        for cc in cuts[1:-1]:
            img[band & (np.abs(v - cc) < 0.008)] *= 0.5
        img[np.abs(u - edges[ci]) < 0.008] *= 0.5
    grain = 1 + 0.06 * noise(px, px, 0.8, rng) + 0.07 * noise(px, px, 7, rng)
    return img * grain[..., None]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    ap.add_argument("--out", default=os.path.join(root, "assets", "textures"))
    ap.add_argument("--px", type=int, default=1024)
    a = ap.parse_args()
    rng = np.random.default_rng(1974)
    px = a.px
    makers = [flags, blocks, tarmac, york]
    for k, mk in enumerate(makers, start=1):
        img = mk(px, rng)
        img = kerb(img, px, rng)
        out = os.path.join(a.out, f"pavement_strip_{k}_albedo.png")
        Image.fromarray((np.clip(img, 0, 1) * 255 + 0.5).astype(np.uint8), "RGB").save(out)
        print("wrote", out)


if __name__ == "__main__":
    main()
