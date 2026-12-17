#!/usr/bin/env python3
"""Generate the demo GPX: a loop routed over real terrain by a tiny least-cost
"road router" (prefers gentle gradients, like real roads), so the sample ride
climbs a pass and follows valleys. Not a real road - use your own GPX files for that.

    python tools/make_sample_gpx.py
"""
import heapq
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "builder"))
from veloscape_builder.dem import fetch_dem  # noqa: E402

# A loop through a hilly valley in the English Peak District (waypoints lat, lon).
WAYPOINTS = [
    (53.3445, -1.7790),
    (53.3480, -1.7420),
    (53.3610, -1.7600),
    (53.3655, -1.8130),
    (53.3525, -1.8065),
    (53.3445, -1.7790),
]
RES = 25.0  # router grid (m)


def main():
    lats = [w[0] for w in WAYPOINTS]
    lons = [w[1] for w in WAYPOINTS]
    pad = 0.02
    dem = fetch_dem(min(lats) - pad, max(lats) + pad, min(lons) - pad * 1.6, max(lons) + pad * 1.6, zoom=13)
    lat0, lon0 = (min(lats) + max(lats)) / 2, (min(lons) + max(lons)) / 2
    kx = 6371008.8 * math.pi / 180 * math.cos(math.radians(lat0))
    kz = 6371008.8 * math.pi / 180
    x0 = (min(lons) - pad * 1.6 - lon0) * kx
    z0 = -(max(lats) + pad - lat0) * kz
    x1 = (max(lons) + pad * 1.6 - lon0) * kx
    z1 = -(min(lats) - pad - lat0) * kz
    nx, nz = int((x1 - x0) / RES), int((z1 - z0) / RES)
    gx = x0 + np.arange(nx) * RES
    gz = z0 + np.arange(nz) * RES
    GX, GZ = np.meshgrid(gx, gz)
    H = dem.sample(lat0 - GZ / kz, lon0 + GX / kx)

    def to_cell(lat, lon):
        return int(round((-(lat - lat0) * kz - z0) / RES)), int(round(((lon - lon0) * kx - x0) / RES))

    nbrs = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1), (-2, -1), (-2, 1), (-1, -2), (-1, 2),
            (1, -2), (1, 2), (2, -1), (2, 1)]

    def route(a, b):
        dist = np.full(H.shape, np.inf)
        prev = np.full(H.shape + (2,), -1, dtype=np.int32)
        dist[a] = 0
        pq = [(0.0, a)]
        while pq:
            d, (r, c) = heapq.heappop(pq)
            if (r, c) == b:
                break
            if d > dist[r, c]:
                continue
            for dr, dc in nbrs:
                rr, cc = r + dr, c + dc
                if not (0 <= rr < H.shape[0] and 0 <= cc < H.shape[1]):
                    continue
                L = RES * math.hypot(dr, dc)
                g = abs(H[rr, cc] - H[r, c]) / L
                cost = L * (1 + 90 * g * g + (400 * (g - 0.11) if g > 0.11 else 0))
                nd = d + cost
                if nd < dist[rr, cc]:
                    dist[rr, cc] = nd
                    prev[rr, cc] = (r, c)
                    heapq.heappush(pq, (nd, (rr, cc)))
        path = [b]
        while path[-1] != a:
            r, c = prev[path[-1]]
            if r < 0:
                raise RuntimeError("no path")
            path.append((int(r), int(c)))
        return path[::-1]

    cells = []
    for wa, wb in zip(WAYPOINTS[:-1], WAYPOINTS[1:]):
        seg = route(to_cell(*wa), to_cell(*wb))
        cells.extend(seg if not cells else seg[1:])
    pts = np.array([(gx[c], gz[r]) for r, c in cells])
    # Chaikin smoothing so the line reads like a road, not a staircase.
    for _ in range(4):
        q = 0.75 * pts[:-1] + 0.25 * pts[1:]
        r = 0.25 * pts[:-1] + 0.75 * pts[1:]
        pts = np.vstack([pts[:1], np.column_stack([q, r]).reshape(-1, 2), pts[-1:]])
    lat = lat0 - pts[:, 1] / kz
    lon = lon0 + pts[:, 0] / kx
    ele = dem.sample(lat, lon)
    out = os.path.join(HERE, "..", "worlds_src", "sample_peak_loop.gpx")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w") as f:
        f.write('<?xml version="1.0" encoding="UTF-8"?>\n<gpx version="1.1" creator="Veloscape sample generator" '
                'xmlns="http://www.topografix.com/GPX/1/1">\n<trk><name>Sample Peak Loop</name><trkseg>\n')
        for la, lo, e in zip(lat, lon, ele):
            f.write(f'<trkpt lat="{la:.6f}" lon="{lo:.6f}"><ele>{e:.1f}</ele></trkpt>\n')
        f.write("</trkseg></trk>\n</gpx>\n")
    length = np.hypot(*np.diff(pts, axis=0).T).sum()
    print(f"Wrote {out}: {len(lat)} points, {length / 1000:.1f} km, {ele.min():.0f}-{ele.max():.0f} m")


if __name__ == "__main__":
    main()
