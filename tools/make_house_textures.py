"""Finish textures for the house kit (tools/blender/house_kit.py; game shaders/house_kit.gdshader).

    python tools/make_house_textures.py [--out assets/textures/house_kit] [--px 512]

Writes wall_0..9.png and roof_0..4.png: seamless tiles covering 1.8 x 1.8 m (the shader maps them at
real size), drawn in a chunky "late-PS2" style: clean courses, a little colour variation per brick /
tile, a fine grain, no photo noise. Replace any of them with your own 1.8 m tile (same size, same
name) to retexture every house that uses it.

  walls: 0 red brick, 1 dark Victorian brick, 2 buff brick, 3 cream render, 4 white render,
         5 pebbledash, 6 Cotswold stone, 7 grey render,
         8 whitewashed rubble stone, 9 gritstone rubble (the kit cottages, owner 20 Nov 2026)
  roofs: 0 red clay plain tile, 1 brown concrete tile, 2 slate, 3 grey concrete tile,
         4 stone slates (Pennine / Peak District)
The cottage textures (8, 9, roof 4) use their own random seed after the others, so adding them left
the first twelve exactly as they were.
"""
import argparse
import os

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter

TILE = 1.8


def grid(px):
    y, x = np.mgrid[0:px, 0:px].astype(np.float64)
    return x / px * TILE, (px - 1 - y) / px * TILE   # metres, v up


def wrap_noise(px, sigma, rng):
    n = gaussian_filter(rng.standard_normal((px, px)), sigma, mode="wrap")
    return n / (n.std() + 1e-9)


def to_img(rgb):
    return Image.fromarray((np.clip(rgb, 0, 1) * 255 + 0.5).astype(np.uint8), "RGB")


def brick(px, base, var, mortar, rng, dark_frac=0.08):
    x, y = grid(px)
    ch, bw, joint = TILE / 24, TILE / 8, 0.012           # 75 mm courses, 225 mm bricks
    row = np.floor(y / ch).astype(int)
    off = (row % 2) * bw / 2
    xi = np.floor((x + off) / bw).astype(int) % 8
    key = (row % 24) * 8 + xi
    tones = rng.uniform(1 - var, 1 + var, 24 * 8)
    tones[rng.random(24 * 8) < dark_frac] *= 0.72
    hue = rng.uniform(-0.04, 0.04, 24 * 8)
    t = tones[key]
    col = np.stack([base[0] * t * (1 + hue[key]), base[1] * t, base[2] * t * (1 - hue[key])], -1)
    fy = np.mod(y, ch)
    fx = np.mod(x + off, bw)
    is_m = (fy < joint) | (fx < joint)
    grain = 1 + 0.05 * wrap_noise(px, 0.7, rng)
    col = col * grain[..., None]
    col[is_m] = np.array(mortar) * (1 + 0.04 * wrap_noise(px, 1.0, rng)[is_m])[..., None]
    # a soft shadow under each course
    shade = 1 - 0.12 * np.clip(1 - (fy - joint) / 0.012, 0, 1) * ~is_m
    return col * shade[..., None]


def render(px, base, rng, rough=0.05, blotch=0.025):
    n1 = wrap_noise(px, 18, rng)
    n2 = wrap_noise(px, 1.2, rng)
    t = 1 + blotch * n1 + rough * n2
    return np.array(base)[None, None, :] * t[..., None]


def pebbledash(px, base, rng):
    col = render(px, base, rng, rough=0.03, blotch=0.03)
    k = rng.random((px, px))
    stones = (k < 0.18)
    tone = rng.uniform(0.7, 1.25, (px, px))
    col[stones] *= tone[stones][..., None]
    return gaussian_filter(col, (0.5, 0.5, 0), mode="wrap")


def stone(px, base, rng):
    x, y = grid(px)
    heights = []
    while sum(heights) < TILE - 0.12:
        heights.append(rng.choice([0.15, 0.2, 0.25, 0.3]))
    heights[-1] += TILE - sum(heights)
    edges = np.cumsum([0] + heights)
    col = np.zeros((px, px, 3))
    joint = 0.02
    for i in range(len(heights)):
        y0, y1 = edges[i], edges[i + 1]
        band = (y >= y0) & (y < y1)
        lens, acc = [], 0.0
        while acc < TILE - 0.25:
            l = rng.uniform(0.3, 0.75)
            lens.append(l)
            acc += l
        lens[-1] += TILE - acc
        cut = np.cumsum([0] + lens) + rng.uniform(0, 0.4)
        xi = np.searchsorted(cut, np.mod(x - cut[0], TILE) + cut[0]) - 1
        tones = rng.uniform(0.82, 1.15, len(lens) + 2)
        warm = rng.uniform(-0.05, 0.05, len(lens) + 2)
        t = tones[np.clip(xi, 0, len(tones) - 1)]
        w = warm[np.clip(xi, 0, len(warm) - 1)]
        c = np.stack([base[0] * t * (1 + w), base[1] * t, base[2] * t * (1 - w)], -1)
        fx = np.mod(np.mod(x - cut[0], TILE), 1e9)
        near_cut = np.zeros_like(x, bool)
        for cc in cut:
            near_cut |= np.abs(np.mod(x - cc + TILE / 2, TILE) - TILE / 2) < joint / 2
        m = band & ((y - y0 < joint) | near_cut)
        col[band] = c[band]
        col[m] = np.array(base) * 0.62
    grain = 1 + 0.07 * wrap_noise(px, 0.8, rng) + 0.05 * wrap_noise(px, 6, rng)
    return col * grain[..., None]


def rubble(px, base, rng, wash=None):
    """Rubble walling laid in rough courses: stones of mixed width (0.18-0.6 m) in courses 0.12-0.3 m
    high, each its own tone, rounded at the edges, set in recessed mortar. wash = an (r, g, b) limewash
    over it: the stones still show as relief and the wash is thinner on their faces and worn in places."""
    from scipy.spatial import cKDTree
    x, y = grid(px)
    pts = []
    yy = 0.0
    while yy < TILE - 0.1:
        h = min(float(rng.uniform(0.12, 0.3)), TILE - yy)
        xx = float(rng.uniform(0, 0.3))
        while xx < TILE:
            w = float(rng.uniform(0.18, 0.6))
            pts.append((xx + w / 2, yy + h / 2 + float(rng.uniform(-0.2, 0.2)) * h))
            xx += w
        yy += h
    sites = np.array(pts)
    sites[:, 0] = np.mod(sites[:, 0], TILE)
    k = len(sites)
    tiled = np.concatenate([sites + np.array([dx, dy]) * TILE for dx in (-1, 0, 1) for dy in (-1, 0, 1)])
    stretch = np.array([1.0 / 2.3, 1.0])          # stones laid flat: wider than tall
    tree = cKDTree(tiled * stretch)
    d, idx = tree.query(np.column_stack([x.ravel(), y.ravel()]) * stretch, k=2)
    gap = (d[:, 1] - d[:, 0]).reshape(px, px)     # 0 on the joint between two stones
    who = (idx[:, 0] % k).reshape(px, px)
    tones = rng.uniform(0.72, 1.18, k)
    warm = rng.uniform(-0.06, 0.06, k)
    t, w = tones[who], warm[who]
    col = np.stack([base[0] * t * (1 + w), base[1] * t, base[2] * t * (1 - w)], -1)
    edge = np.clip((gap - 0.016) / 0.06, 0, 1)                # rounded stone edges
    face = 0.55 + 0.45 * np.sqrt(edge)
    mortar = gap < (0.016 + 0.008 * wrap_noise(px, 3, rng))
    grain = 1 + 0.08 * wrap_noise(px, 0.8, rng) + 0.06 * wrap_noise(px, 5, rng)
    col = col * (face * grain)[..., None]
    col[mortar] = np.array(base) * 0.55 * (1 + 0.06 * wrap_noise(px, 1.0, rng)[mortar])[..., None]
    if wash is not None:
        thin = np.clip(0.5 + 0.5 * wrap_noise(px, 10, rng), 0, 1)       # wash worn thin in patches
        cover = np.clip(0.94 - 0.3 * thin * edge, 0.6, 0.96)           # worn thin on the stones' faces
        cover[mortar] = 0.9                                             # the joints are filled with it
        washc = np.array(wash)[None, None, :] * (0.9 + 0.1 * face)[..., None] * \
            (1 + 0.025 * wrap_noise(px, 1.5, rng))[..., None]
        washc[mortar] *= 0.86
        col = col * (1 - cover[..., None]) + washc * cover[..., None]
    return col


def stone_slates(px, base, rng):
    """Heavy stone slates: rows of different heights (0.17-0.3 m), slabs of random width, each its own
    tone, a deep shadow under each row, lichen spots."""
    x, y = grid(px)
    heights = []
    while sum(heights) < TILE - 0.17:
        heights.append(float(rng.choice([0.17, 0.2, 0.23, 0.26, 0.3])))
    heights[-1] += TILE - sum(heights)
    edges = np.cumsum([0] + heights)
    col = np.zeros((px, px, 3))
    for i in range(len(heights)):
        y0, y1 = edges[i], edges[i + 1]
        band = (y >= y0) & (y < y1)
        lens, acc = [], 0.0
        while acc < TILE - 0.3:
            ln = rng.uniform(0.25, 0.55)
            lens.append(ln)
            acc += ln
        lens[-1] += TILE - acc
        cut = np.cumsum([0] + lens) + rng.uniform(0, 0.3)
        xx = np.mod(x - cut[0], TILE) + cut[0]
        xi = np.clip(np.searchsorted(cut, xx) - 1, 0, len(lens) - 1)
        tones = rng.uniform(0.8, 1.16, len(lens))
        warm = rng.uniform(-0.05, 0.05, len(lens))
        t, w = tones[xi], warm[xi]
        c = np.stack([base[0] * t * (1 + w), base[1] * t, base[2] * t * (1 - w)], -1)
        fy = (y - y0) / (y1 - y0)
        shade = 0.5 + 0.5 * np.clip(fy / 0.3, 0, 1)            # the slab above overlaps: shadow at the foot
        near_cut = np.zeros_like(x, bool)
        for cc in cut:
            near_cut |= np.abs(np.mod(x - cc + TILE / 2, TILE) - TILE / 2) < 0.006
        c = c * shade[..., None]
        c[near_cut] *= 0.5
        col[band] = c[band]
    grain = 1 + 0.08 * wrap_noise(px, 0.7, rng) + 0.06 * wrap_noise(px, 7, rng)
    col = col * grain[..., None]
    lichen = (wrap_noise(px, 2.5, rng) > 2.0)
    col[lichen] = col[lichen] * 0.5 + np.array([0.62, 0.62, 0.42]) * 0.5
    return col


def tiles(px, base, rng, gauge, width, profile=0.0, gap=0.008, var=0.08, stagger=True):
    """Roof tiles in rows of `gauge` up the slope, `width` across; profile > 0 rounds each tile."""
    x, y = grid(px)
    rows = int(round(TILE / gauge))
    g = TILE / rows
    cols = int(round(TILE / width))
    w = TILE / cols
    row = np.floor(y / g).astype(int)
    off = (row % 2) * w / 2 if stagger else 0.0
    xi = np.floor((x + off) / w).astype(int) % cols
    key = (row % rows) * cols + xi
    tones = rng.uniform(1 - var, 1 + var, rows * cols)
    t = tones[key]
    col = np.array(base)[None, None, :] * t[..., None]
    fy = np.mod(y, g) / g                 # 0 at a row's bottom edge (the shadowed lip) .. 1 at top
    fx = np.mod(x + off, w) / w
    shade = 0.62 + 0.38 * np.clip(fy / 0.25, 0, 1)            # the lower edge of the row above casts a shadow
    if profile > 0:
        shade *= 1 - profile * (1 - np.sin(np.pi * fx)) ** 2
    col *= shade[..., None]
    side_gap = (fx < gap / w) | (fx > 1 - gap / w)
    col[side_gap] *= 0.55
    grain = 1 + 0.05 * wrap_noise(px, 0.7, rng) + 0.04 * wrap_noise(px, 8, rng)
    return col * grain[..., None]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    ap.add_argument("--out", default=os.path.join(root, "assets", "textures", "house_kit"))
    ap.add_argument("--px", type=int, default=512)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    px = a.px
    rng = np.random.default_rng(1930)
    walls = [
        brick(px, (0.55, 0.25, 0.17), 0.12, (0.66, 0.63, 0.58), rng),
        brick(px, (0.40, 0.19, 0.14), 0.14, (0.55, 0.52, 0.48), rng, dark_frac=0.15),
        brick(px, (0.74, 0.60, 0.40), 0.09, (0.72, 0.70, 0.64), rng),
        render(px, (0.86, 0.80, 0.66), rng),
        render(px, (0.90, 0.90, 0.87), rng, rough=0.03),
        pebbledash(px, (0.72, 0.68, 0.60), rng),
        stone(px, (0.78, 0.66, 0.45), rng),
        render(px, (0.62, 0.62, 0.60), rng),
    ]
    roofs = [
        tiles(px, (0.55, 0.24, 0.15), rng, gauge=0.10, width=0.165, var=0.12),
        tiles(px, (0.36, 0.22, 0.16), rng, gauge=0.30, width=0.30, profile=0.35, var=0.06),
        tiles(px, (0.26, 0.28, 0.31), rng, gauge=0.20, width=0.30, var=0.10, gap=0.006),
        tiles(px, (0.33, 0.33, 0.34), rng, gauge=0.30, width=0.38, profile=0.15, var=0.05),
    ]
    # The kit cottages' finishes (owner, 20 Nov 2026), on their own seed so the ones above stay as they were.
    rng2 = np.random.default_rng(2026)
    walls += [
        rubble(px, (0.55, 0.52, 0.47), rng2, wash=(0.90, 0.89, 0.84)),     # 8 whitewashed rubble
        rubble(px, (0.50, 0.45, 0.37), rng2),                              # 9 gritstone rubble
    ]
    roofs += [stone_slates(px, (0.42, 0.40, 0.36), rng2)]                  # 4 stone slates
    for i, im in enumerate(walls):
        to_img(im).save(os.path.join(a.out, "wall_%d.png" % i))
    for i, im in enumerate(roofs):
        to_img(im).save(os.path.join(a.out, "roof_%d.png" % i))
    print("house kit textures: %d walls, %d roofs, %d px per 1.8 m -> %s" % (len(walls), len(roofs), px, a.out))


if __name__ == "__main__":
    main()
