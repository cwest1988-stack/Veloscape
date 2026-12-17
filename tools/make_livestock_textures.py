#!/usr/bin/env python3
"""Veloscape livestock, stage 2: paint each animal's coat.

    python tools/make_livestock_textures.py [--dir assets/models] [--size 1024]

For every <dir>/cow/*/paint_data.npz and <dir>/sheep/*/paint_data.npz written by
tools/blender/livestock.py, paints <name>.png beside the model by where each texel is on the animal in
3D (so patches carry across UV seams):
  friesian  white with irregular black patches, white legs and belly, black head with a white blaze
  hereford  deep red-brown, white face, brisket, belly, lower legs and tail switch
  angus     black all over
  mule      cream fleece with soft clumps, mottled black-and-white face and legs (a North Country mule)
  suffolk   cream fleece, black face, ears and legs
Every coat gets pink-grey muzzles, dark hooves, a darker underside and creases (a baked ambient
occlusion from the normals and the height), and fine noise so it isn't flat.
"""
import argparse
import glob
import json
import os
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_rider_texture import raster, smooth  # noqa: E402


def vnoise(p, freq, seed):
    """3D value noise in 0..1 at points p (N x 3)."""
    q = p * freq
    i0 = np.floor(q).astype(np.int64)
    f = q - i0
    f = f * f * (3 - 2 * f)

    def h(ix, iy, iz):
        v = (ix * 73856093) ^ (iy * 19349663) ^ (iz * 83492791) ^ (seed * 2654435761)
        v = (v ^ (v >> 13)) * 1274126177
        return ((v ^ (v >> 16)) & 0xFFFF) / 65535.0
    out = 0.0
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                w = (f[:, 0] if dx else 1 - f[:, 0]) * (f[:, 1] if dy else 1 - f[:, 1]) * (f[:, 2] if dz else 1 - f[:, 2])
                out = out + w * h(i0[:, 0] + dx, i0[:, 1] + dy, i0[:, 2] + dz)
    return out


def fbm(p, freq, seed, oct=3):
    v, a, t = 0.0, 1.0, 0.0
    for k in range(oct):
        v = v + a * vnoise(p, freq * (2 ** k), seed + k)
        t += a
        a *= 0.5
    return v / t


def paint(npz, size):
    d = np.load(npz)
    meta = json.loads(str(d["meta"]))
    uv, pos, nrm = d["uv"], d["pos"], d["nrm"]
    (P, N), idx = raster(size, uv, [pos, nrm])
    m = idx >= 0
    p, n = P[m], N[m] / (np.linalg.norm(N[m], axis=1, keepdims=True) + 1e-9)
    lift = float(meta.get("lift", 0.0))
    x, y, z = p[:, 0], p[:, 1], p[:, 2] - lift            # back in the build frame (z = metaball height)
    coat, slot = meta["coat"], meta["slot"]
    skull, muzzle, hd = np.array(meta["skull"]), np.array(meta["muzzle"]), np.array(meta["head_dir"])
    pb = np.column_stack([x, y, z])
    # how far along the head (0 at the poll, 1 at the nose) and whether a point is on the head at all
    along_head = ((pb - skull) @ hd) / max(np.linalg.norm(muzzle - skull), 1e-6)
    head = (np.linalg.norm(pb - skull, axis=1) < (0.36 if slot == "cow" else 0.20)) | \
           ((along_head > -0.2) & (along_head < 1.4) & (np.linalg.norm(pb - (skull + np.outer(np.clip(along_head, 0, 1), muzzle - skull)), axis=1) < (0.24 if slot == "cow" else 0.14)))
    nose = along_head > 0.82
    seed = abs(hash(os.path.basename(os.path.dirname(npz)))) % 1000
    grain = fbm(pb, 18.0, seed + 5, 2)

    def rgb(c):
        return np.tile(np.array(c, np.float32), (len(x), 1))
    if slot == "cow":
        hoof = z < 0.13
        leg_low = z < 0.45
        belly = (z < 0.62) & (np.abs(x) < 0.32) & (y > -0.6) & (y < 0.75)
        udder = (np.linalg.norm(pb - np.array([0, 0.40, 0.66]), axis=1) < 0.30) & (z < 0.72)
        if coat == "friesian":
            spots = fbm(pb * np.array([1.0, 0.8, 1.2]), 1.7, seed, 3)
            black = spots > 0.47
            black &= ~leg_low & ~(belly & (spots < 0.6))
            col = np.where(black[:, None], rgb([0.035, 0.032, 0.03]), rgb([0.86, 0.85, 0.82]))
            blaze = head & (np.abs(x) < 0.06 + 0.05 * along_head) & (along_head > 0.15)
            col = np.where((head & ~blaze)[:, None], rgb([0.04, 0.035, 0.032]), col)
            col = np.where(blaze[:, None], rgb([0.88, 0.87, 0.84]), col)
        elif coat == "hereford":
            col = rgb([0.36, 0.13, 0.06])
            white = head | belly | leg_low | (z < 0.95) & (y < -0.62) | (z < 0.55) & (y > 0.9)
            col = np.where(white[:, None], rgb([0.84, 0.82, 0.78]), col)
        else:                                            # angus
            col = rgb([0.045, 0.04, 0.038])
        col = np.where(udder[:, None] & (coat != "angus"), rgb([0.74, 0.55, 0.50]), col)
        col = np.where((nose & head)[:, None], rgb([0.42, 0.30, 0.30]) if coat != "angus" else rgb([0.06, 0.05, 0.05]), col)
        col = np.where(hoof[:, None], rgb([0.07, 0.06, 0.05]), col)
        col *= (0.88 + 0.24 * grain)[:, None]
    else:
        wool_z = float(meta["wool_z"])
        hs = np.array(meta["head_start"])
        on_head = head | (((pb - hs) @ hd) > 0) & (np.linalg.norm(pb - hs, axis=1) < 0.16)
        legs = z < wool_z
        hoof = z < 0.05
        clumps = fbm(pb, 9.0, seed, 3)
        wool = np.array([0.80, 0.76, 0.66], np.float32)
        col = rgb(wool) * (0.78 + 0.32 * clumps)[:, None]
        col *= (1.0 - 0.25 * smooth(0.55, 0.85, fbm(pb, 2.0, seed + 9, 2)))[:, None]   # muddier patches
        if coat == "suffolk":
            dark = rgb([0.05, 0.045, 0.04]) * (0.9 + 0.2 * grain)[:, None]
            col = np.where((on_head | legs)[:, None], dark, col)
        else:                                            # mule: mottled face and legs
            mott = fbm(pb, 14.0, seed + 3, 2) > 0.52
            face = np.where(mott[:, None], rgb([0.07, 0.06, 0.055]), rgb([0.78, 0.76, 0.72]))
            col = np.where((on_head | legs)[:, None], face, col)
        col = np.where((nose & head)[:, None], rgb([0.30, 0.24, 0.24]), col)
        col = np.where(hoof[:, None], rgb([0.08, 0.07, 0.06]), col)
    # baked shading: darker underneath and low down, a touch lighter on top
    ao = 0.62 + 0.38 * smooth(-0.9, 0.6, n[:, 2])
    ao *= 0.85 + 0.15 * smooth(0.0, 0.9 if slot == "cow" else 0.5, z)
    col = np.clip(col * ao[:, None], 0, 1)
    img = np.zeros((size, size, 3), np.float32)
    img[m] = col
    # bleed the colours into the empty space round each UV island (no dark seams in the mipmaps)
    filled = m.copy()
    for _ in range(12):
        if filled.all():
            break
        grow = ndimage.binary_dilation(filled) & ~filled
        if not grow.any():
            break
        acc = np.zeros_like(img)
        cnt = np.zeros((size, size), np.float32)
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                sh = np.roll(np.roll(filled, dy, 0), dx, 1)
                acc += np.roll(np.roll(img, dy, 0), dx, 1) * sh[..., None]
                cnt += sh
        img[grow] = acc[grow] / np.maximum(cnt[grow], 1)[:, None]
        filled |= grow
    out = os.path.join(os.path.dirname(npz), os.path.basename(os.path.dirname(npz)) + ".png")
    Image.fromarray((np.clip(img, 0, 1) ** (1 / 2.2) * 255 + 0.5).astype(np.uint8)).save(out)
    print("painted", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", default=os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "models"))
    ap.add_argument("--size", type=int, default=1024)
    a = ap.parse_args()
    for npz in sorted(glob.glob(os.path.join(a.dir, "cow", "*", "paint_data.npz")) +
                      glob.glob(os.path.join(a.dir, "sheep", "*", "paint_data.npz"))):
        paint(npz, a.size)


if __name__ == "__main__":
    main()
