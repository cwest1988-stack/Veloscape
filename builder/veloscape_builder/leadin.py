"""Generated warm-up lead-in for climb routes (owner, 20 Nov 2026: "a lead in distance which auto
generates a windy road to get legs warm before tackling the climb").

make_leadin(track, length_m, seed) returns a new Track: a made-up winding road of `length_m` metres that
runs into the start of the climb `track`, followed by the climb itself. It is grown BACKWARDS from the
climb's start, leaving in the opposite direction to the climb's opening metres, then:

  - its bends come from smoothed noise (mostly 150-400 m radius, now and then a tighter 50-80 m bend or an
    S-bend; never under R_MIN), seeded per climb so every build gives the same road;
  - every few metres it looks ahead along nine headings and steers away from what costs: water, built-up
    land and buildings (OSM, from the local region file), ground steeper than ~3% along the road (the DEM),
    the climb's own road, its own earlier path, and the edge of the area;
  - its heights are the DEM along it, smoothed, then eased so no stretch is steeper than MAX_GRADE and it
    meets the climb's first height exactly: easy riding, so the climb is clearly where the work starts.

The world builder then treats the whole thing as one route (route kind "climb": one way, ends at the
summit); the lead-in is dressed like any country lane by the roadside plan.
"""
from __future__ import annotations

import math

import numpy as np
from scipy.ndimage import distance_transform_edt, gaussian_filter1d, map_coordinates
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import dijkstra

from .dem import fetch_dem
from .gpx import Projection, Track

RES = 40.0          # m per cell of the planning grid
STEP = 4.0          # m per point of the road
R_MIN = 50.0        # m: tightest bend
MAX_GRADE = 0.03    # steepest stretch of the lead-in
JOIN = 250.0        # m of straight road into the climb's foot
WIND = 1.3          # road length / straight-line distance the plan aims for (before the meanders)


def _resample(x, z, step):
    d = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(x), np.diff(z)))])
    s = np.arange(0.0, d[-1] + 1e-6, step)
    return np.interp(s, d, x), np.interp(s, d, z), s


def _curvature_limited(x, z):
    """Re-trace a line with a heading that turns at most 1 / R_MIN per metre, aiming at a point 30 m
    ahead on it (pure pursuit): bends no tighter than R_MIN, staying close to the line."""
    x, z, _s = _resample(x, z, STEP)
    if len(x) < 10:
        return x, z
    ox, oz = [x[0]], [z[0]]
    a = math.atan2(z[3] - z[0], x[3] - x[0])
    cx_, cz_ = x[0], z[0]
    j = 0
    look = int(30.0 / STEP)
    max_turn = STEP / R_MIN
    for _ in range(int(len(x) * 1.6)):
        # nearest point ahead on the line, then aim LOOK further on
        while j < len(x) - 1 and math.hypot(x[j + 1] - cx_, z[j + 1] - cz_) <= math.hypot(x[j] - cx_, z[j] - cz_):
            j += 1
        k = min(j + look, len(x) - 1)
        want = math.atan2(z[k] - cz_, x[k] - cx_)
        da = (want - a + math.pi) % (2 * math.pi) - math.pi
        a += max(-max_turn, min(max_turn, da))
        cx_ += math.cos(a) * STEP
        cz_ += math.sin(a) * STEP
        ox.append(cx_)
        oz.append(cz_)
        if j >= len(x) - 3:
            break                     # at the end of the line: the last points are added below
    ox.append(x[-1])
    oz.append(z[-1])
    return np.array(ox), np.array(oz)


def _opening_heading(x, z, reach=120.0):
    d = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(x), np.diff(z)))])
    k = int(np.searchsorted(d, min(reach, d[-1])))
    k = max(1, min(k, len(x) - 1))
    return math.atan2(z[k] - z[0], x[k] - x[0])


def make_leadin(track: Track, length_m: float, seed: int, log=print, offline: bool = False) -> tuple[Track, float]:
    """The lead-in + climb as one Track, and the lead-in's length in metres (where the climb starts)."""
    lat0, lon0 = float(track.lat[0]), float(track.lon[0])
    proj = Projection(lat0, lon0)
    cx, cz = proj.to_local(track.lat, track.lon)
    cx, cz = np.asarray(cx, float), np.asarray(cz, float)
    half = min(length_m * 0.6, 11000.0) + 2000.0
    la, lo = proj.to_latlon(np.array([-half, half]), np.array([-half, half]))
    dem = None
    try:
        dem = fetch_dem(float(la.min()), float(la.max()), float(lo.min()), float(lo.max()), zoom=12)
    except Exception as e:  # noqa: BLE001
        log(f"  Lead-in: no elevation data ({e}); a flat lead-in")
    n = int(2 * half / RES) + 1
    xs = -half + np.arange(n) * RES
    X, Z = np.meshgrid(xs, xs)
    if dem is not None:
        glat, glon = proj.to_latlon(X, Z)
        H = dem.sample(glat, glon).astype(np.float64)
    else:
        H = np.zeros((n, n))
    bad = np.zeros((n, n), bool)
    if not offline:
        try:
            bad = _osm_blocked(proj, half, n, log)
        except Exception as e:  # noqa: BLE001
            log(f"  Lead-in: map data unavailable ({e}); planning by the terrain only")

    def height(x, z):
        return map_coordinates(H, [(np.asarray(z) + half) / RES, (np.asarray(x) + half) / RES], order=1, mode="nearest")

    # 1. Where it joins: a straight JOIN m run into the climb's foot along its opening heading.
    h = _opening_heading(cx, cz)
    jx, jz = -math.cos(h) * JOIN, -math.sin(h) * JOIN
    # 2. Least effort from there to anywhere (8-neighbour grid; gentle ground cheap, steep ground, water,
    #    buildings, built-up land and the climb's own road dear): it follows valleys, never doubles back.
    keep_off = np.zeros((n, n), bool)
    d_c = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(cx), np.diff(cz)))])
    for x, z, dd in zip(cx[::3], cz[::3], d_c[::3]):
        if dd > 60.0:
            r, c = int(round((z + half) / RES)), int(round((x + half) / RES))
            if 0 <= r < n and 0 <= c < n:
                keep_off[max(0, r - 2):r + 3, max(0, c - 2):c + 3] = True
    near_bad = distance_transform_edt(~bad) * RES if bad.any() else np.full((n, n), 1e9)
    cell_pen = np.where(bad, 40.0, 0.0) + np.where(near_bad < 100.0, 3.0, 0.0) + np.where(keep_off, 60.0, 0.0)
    rows, cols, wts = [], [], []
    idx = np.arange(n * n).reshape(n, n)
    for dr, dc in ((0, 1), (1, 0), (1, 1), (1, -1)):
        r0, r1 = 0, n - dr
        c0, c1 = max(0, -dc), n - max(0, dc)
        A = idx[r0:r1, c0:c1]
        B = idx[r0 + dr:r1 + dr, c0 + dc:c1 + dc]
        L = RES * math.hypot(dr, dc)
        slope = np.abs(H[r0:r1, c0:c1] - H[r0 + dr:r1 + dr, c0 + dc:c1 + dc]) / L
        pen = (cell_pen[r0:r1, c0:c1] + cell_pen[r0 + dr:r1 + dr, c0 + dc:c1 + dc]) * 0.5
        w = L * (1.0 + 3.0 * (slope / 0.04) ** 2 + pen)
        rows += [A.ravel(), B.ravel()]
        cols += [B.ravel(), A.ravel()]
        wts += [w.ravel(), w.ravel()]
    g = coo_matrix((np.concatenate(wts), (np.concatenate(rows), np.concatenate(cols))), shape=(n * n, n * n)).tocsr()
    jr, jc = int(round((jz + half) / RES)), int(round((jx + half) / RES))
    cost, pred = dijkstra(g, indices=jr * n + jc, return_predecessors=True)
    # 3. The far end: a cell at about the right straight-line distance with the gentlest way in (a few of
    #    the best, one picked by the climb's seed so lead-ins differ but each climb's is always the same).
    rng = np.random.default_rng(seed & 0xFFFFFFFF)
    eu = np.hypot(X - jx, Z - jz).ravel()
    want = (length_m - JOIN) / WIND
    ring = np.flatnonzero((eu > want * 0.85) & (eu < want * 1.1) & np.isfinite(cost))
    if not len(ring):
        ring = np.flatnonzero(np.isfinite(cost) & (eu > want * 0.4))
    ratio = cost[ring] / np.maximum(eu[ring], 1.0)
    best = ring[np.argsort(ratio)[:12]]
    tgt = int(best[int(rng.integers(len(best)))])
    chain = [tgt]
    while chain[-1] != jr * n + jc and pred[chain[-1]] >= 0:
        chain.append(int(pred[chain[-1]]))
    px = xs[np.array(chain) % n]
    pz = xs[np.array(chain) // n]
    # cut the plan where it first comes within ~250 m of the join and head straight there: the last cells
    # of a grid path can wander round the join point, which became a hook before the run-in
    near = np.flatnonzero(np.hypot(px - jx, pz - jz) < 250.0)
    if len(near) and near[0] > 2:
        px = np.append(px[:near[0] + 1], jx)
        pz = np.append(pz[:near[0] + 1], jz)
    # 4. Smooth the grid steps away, then wind it: a sideways offset of smoothed noise grown until the
    #    road is the length asked for (meanders on the valley floor, kept small next to the climb).
    px, pz, s = _resample(px, pz, 8.0)
    px = gaussian_filter1d(px, 6, mode="nearest")
    pz = gaussian_filter1d(pz, 6, mode="nearest")
    px, pz, s = _resample(px, pz, 8.0)
    tx, tz = np.gradient(px), np.gradient(pz)
    tl = np.hypot(tx, tz) + 1e-9
    nx, nz = -tz / tl, tx / tl
    noise = gaussian_filter1d(rng.standard_normal(len(px) + 80), 22)[40:40 + len(px)]
    noise /= np.abs(noise).max() + 1e-9
    fade = np.clip(s / 300.0, 0.0, 1.0) * np.clip((s[-1] - s) / 300.0, 0.0, 1.0)
    run = np.arange(STEP, JOIN + 0.1, STEP)
    ex = jx + math.cos(h) * run
    ez = jz + math.sin(h) * run
    straight = float(s[-1]) + JOIN
    target_len = length_m
    amp, lo_a, hi_a = 60.0, 0.0, 400.0
    for _ in range(18):
        wx, wz = px + nx * noise * fade * amp, pz + nz * noise * fade * amp
        rx, rz = _curvature_limited(np.concatenate([wx, ex]), np.concatenate([wz, ez]))
        ln = float(np.sum(np.hypot(np.diff(rx), np.diff(rz))))
        if abs(ln - target_len) < 0.02 * target_len or straight >= target_len:
            break
        if ln < target_len:
            lo_a = amp
        else:
            hi_a = amp
        amp = (lo_a + hi_a) / 2 if hi_a < 400.0 else amp * 1.6
    # trim the excess at the far end; the road ends exactly at the climb's foot
    rx, rz, rs = _resample(rx, rz, STEP)
    if rs[-1] > target_len:
        k = int(np.searchsorted(rs, rs[-1] - target_len))
        rx, rz = rx[k:], rz[k:]
    lx, lz = rx.copy(), rz.copy()
    lx[-1], lz[-1] = 0.0, 0.0
    # heights: the DEM along it, smoothed, eased to MAX_GRADE, meeting the climb's first height
    ly = np.asarray(height(lx, lz), float)
    ly = gaussian_filter1d(ly, 150.0 / STEP, mode="nearest")
    ce = np.asarray(track.ele, float)
    if np.isnan(ce).all():
        if dem is not None:
            ce = dem.sample(np.asarray(track.lat), np.asarray(track.lon)).astype(float)
        else:
            ce = np.zeros(len(track.lat))
    elif np.isnan(ce).any():
        idx = np.arange(len(ce))
        ok = ~np.isnan(ce)
        ce = np.interp(idx, idx[ok], ce[ok])
    y = ly.copy()
    y[-1] = ce[0]
    dy = MAX_GRADE * STEP
    for i in range(len(y) - 2, -1, -1):
        y[i] = min(max(ly[i], y[i + 1] - dy), y[i + 1] + dy)
    y = gaussian_filter1d(y, 6.0, mode="nearest")
    y[-1] = ce[0]
    llat, llon = proj.to_latlon(lx[:-1], lz[:-1])   # the last point is the climb's first
    lead_len = float(np.sum(np.hypot(np.diff(lx), np.diff(lz))))
    out = Track(track.name, np.concatenate([llat, np.asarray(track.lat)]),
                np.concatenate([llon, np.asarray(track.lon)]), np.concatenate([y[:-1], ce]), True)
    turn = np.degrees(np.abs(np.diff(np.unwrap(np.arctan2(np.diff(lz), np.diff(lx))))))
    log(f"  Lead-in: {lead_len / 1000:.1f} km generated (seed {seed & 0xFFFF}), height {y.min():.0f}-{y.max():.0f} m, "
        f"tightest bend {STEP / max(np.radians(turn.max()), 1e-6):.0f} m radius")
    return out, lead_len


def _osm_blocked(proj, half, n, log) -> np.ndarray:
    """Water, built-up land and buildings near the lead-in area as a grid (RES m cells)."""
    from . import osm_local
    from .landcover import LandcoverRasteriser
    from .osm import URBAN, WATER, fetch_osm
    la, lo = proj.to_latlon(np.array([-half, half]), np.array([-half, half]))
    bbox = (float(la.min()), float(lo.min()), float(la.max()), float(lo.max()))
    osm_local.activate(bbox, log=log)
    cells = []
    step_lat, step_lon = 0.03, 0.045
    a = bbox[0]
    while a < bbox[2]:
        b = bbox[1]
        while b < bbox[3]:
            cells.append((a, b, min(a + step_lat, bbox[2]), min(b + step_lon, bbox[3])))
            b += step_lon
        a += step_lat
    osm = fetch_osm(proj, bbox, cells, log=lambda *_: None)
    if not osm.available:
        return np.zeros((n, n), bool)
    cls = LandcoverRasteriser(osm).rasterise(-half, -half, RES, n, n)
    bad = (cls == WATER) | (cls == URBAN)
    for b in osm.buildings:
        c = b.pts.mean(0)
        r, cc = int(round((c[1] + half) / RES)), int(round((c[0] + half) / RES))
        if 0 <= r < n and 0 <= cc < n:
            bad[max(0, r - 1):r + 2, max(0, cc - 1):cc + 2] = True
    for w in osm.waterways:
        pts = getattr(w, "pts", None)
        if pts is None:
            continue
        for p in pts[::2]:
            r, cc = int(round((p[1] + half) / RES)), int(round((p[0] + half) / RES))
            if 0 <= r < n and 0 <= cc < n:
                bad[r, cc] = True
    return bad
