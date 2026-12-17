"""Measure how far the rendered terrain sits below the road (negative = below, good).

For every route sample (2 m) it samples across the carriageway out to +-(hw + 0.5 m) and
compares the terrain surface the game would draw against the road centreline height. The terrain
surface is reproduced exactly as terrain.gd/terrain.gdshader build it: a grid of vertices every
`stride` texels (sub 256/128/64/32 -> stride 1/2/4/8), each vertex at its texel height (or
min(height, ceiling) when a ceiling map exists), split into triangles (a,b,c)+(b,d,c).
Also checks terrain under every side-road (junction arm) carriageway vertex.

usage: python tools/check_road_clearance.py worlds/<slug> [--ceiling]
(--ceiling applies the road ceiling maps the way terrain.gdshader does; without it you see the
raw heights, i.e. what the game would draw with the clamp off.)
"""
import json
import os
import struct
import sys
import zlib

import numpy as np

TILE = 512.0
RES = 2.0
N = 257


def zf(path):
    b = open(path, "rb").read()
    n = struct.unpack("<I", b[:4])[0]
    return np.frombuffer(zlib.decompress(b[4:])[:n], "<f4")


def main():
    wdir = sys.argv[1]
    use_ceiling = "--ceiling" in sys.argv
    man = json.load(open(os.path.join(wdir, "world.json")))
    R = zf(os.path.join(wdir, "route.zf32")).reshape(-1, 8)
    tiles = {}
    ceil = {}
    for ij in man["terrain"]["tiles"]:
        i, j = int(ij[0]), int(ij[1])
        tiles[(i, j)] = zf(os.path.join(wdir, "tiles", f"t_{i}_{j}.zf32")).reshape(N, N).astype(np.float64)
        cp = os.path.join(wdir, "tiles", f"t_{i}_{j}_c.zf32")
        if use_ceiling and os.path.exists(cp):
            ceil[(i, j)] = zf(cp).reshape(N, N).astype(np.float64)

    def vertex_heights(key, stride):
        """Heights the shader gives the vertices of a stride-k grid (k texels apart)."""
        h = tiles[key]
        if key in ceil:
            c = ceil[key]
            # Same min-pool the game applies for this stride (footprint +-stride texels).
            if stride > 1:
                from scipy.ndimage import minimum_filter
                c = minimum_filter(c, size=2 * stride + 1, mode="nearest")
            h = np.minimum(h, c)
        return h[::stride, ::stride]

    cache = {}

    def surface(x, z, stride):
        out = np.full(len(x), np.nan)
        ti = np.floor(x / TILE).astype(int)
        tj = np.floor(z / TILE).astype(int)
        for key in set(zip(ti.tolist(), tj.tolist())):
            if key not in tiles:
                continue
            m = (ti == key[0]) & (tj == key[1])
            ck = (key, stride)
            if ck not in cache:
                cache[ck] = vertex_heights(key, stride)
            hv = cache[ck]
            cell = RES * stride
            fx = (x[m] - key[0] * TILE) / cell
            fz = (z[m] - key[1] * TILE) / cell
            nc = hv.shape[0] - 1
            cx = np.clip(np.floor(fx).astype(int), 0, nc - 1)
            cz = np.clip(np.floor(fz).astype(int), 0, nc - 1)
            u = fx - cx
            v = fz - cz
            ha = hv[cz, cx]
            hb = hv[cz, cx + 1]
            hc = hv[cz + 1, cx]
            hd = hv[cz + 1, cx + 1]
            lower = u + v <= 1.0
            h1 = ha + (hb - ha) * u + (hc - ha) * v
            h2 = hd + (hc - hd) * (1.0 - u) + (hb - hd) * (1.0 - v)
            out[m] = np.where(lower, h1, h2)
        return out

    # Route footprint samples.
    x, y, z, hw = R[:, 0], R[:, 1], R[:, 2], R[:, 4]
    n = len(x)
    a = np.maximum(np.arange(n) - 2, 0)
    b = np.minimum(np.arange(n) + 2, n - 1)
    tx, tz = x[b] - x[a], z[b] - z[a]
    tl = np.hypot(tx, tz) + 1e-9
    rx, rz = -tz / tl, tx / tl
    fr = np.linspace(-1.0, 1.0, 17)
    PX = (x[:, None] + rx[:, None] * fr[None, :] * (hw[:, None] + 0.5)).ravel()
    PZ = (z[:, None] + rz[:, None] * fr[None, :] * (hw[:, None] + 0.5)).ravel()
    PY = np.repeat(y, len(fr))
    PS = np.repeat(R[:, 7], len(fr))
    print(f"world: {wdir}  ({n} route samples, ceiling map {'used' if ceil else 'none'})")
    for stride, label in ((1, "sub 256 (2 m, near)"), (2, "sub 128 (4 m)"), (4, "sub 64 (8 m)"), (8, "sub 32 (16 m, far)")):
        t = surface(PX, PZ, stride)
        d = t - PY
        ok = np.isfinite(d)
        worst = np.nanmax(d)
        k = int(np.nanargmax(d))
        over = np.count_nonzero(d[ok] > 0.0)
        close = np.count_nonzero(d[ok] > -0.3)
        print(f"  {label:22s} worst terrain-road {worst:+7.2f} m at s={PS[k] / 1000:6.2f} km | "
              f"points above road: {over:6d} | within 0.3 m: {close:6d} of {ok.sum()}")
    # Side roads.
    j = man.get("junctions")
    if j:
        V = zf(os.path.join(wdir, j["file"])).reshape(-1, int(j["stride"]))
        cols = int(j["cols"])
        car = []
        for arm in j["arms"]:
            o, r = int(arm["offset"]), int(arm["rows"])
            g = V[o:o + r * cols].reshape(r, cols, -1)[:, 1:-1].reshape(-1, V.shape[1])
            car.append(g)
        C = np.concatenate(car)
        for stride, label in ((1, "arms sub 256"), (4, "arms sub 64")):
            t = surface(C[:, 0].astype(np.float64), C[:, 2].astype(np.float64), stride)
            d = t - C[:, 1]
            print(f"  {label:22s} worst terrain-arm  {np.nanmax(d):+7.2f} m | points above surface: "
                  f"{np.count_nonzero(d > 0)} of {np.isfinite(d).sum()}")


if __name__ == "__main__":
    main()
