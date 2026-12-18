#!/usr/bin/env python3
"""Build a JOURNEY: one long one-way route (the Coast to Coast, Whitehaven to Sunderland, ~218 km) as a chain of
overlapping SECTIONS that the game (game_hd2d) loads in the background while you ride, so the whole route is one
ride you can stop anywhere and pick up again (owner, 9 Dec 2026: "i dont want it split, i want to be able to stop
whenever and it remebers how far along route i was. do some clever loading as a i ride to make it work").

    python build_journey.py route.gpx --name "Coast to Coast" --slug c2c [--section-km 20] [--overlap 400]
    python build_journey.py route.gpx --slug c2c --post-only      # redo the hand-over data, no rebuilding
    python build_journey.py route.gpx --slug c2c --plan-only      # just print the cuts and sections

Writes worlds/<slug>/journey.json and one ordinary world per section in worlds/<slug>/sNN/ (the Routes page does
not list them: they sit one folder deeper than worlds/<route>/world.json).

Downloads: NONE unless --allow-downloads (VELOSCAPE_NO_DOWNLOAD, builder/veloscape_builder/netguard.py): elevation
tiles and map regions (and satellite pictures with --satellite) must already be cached, else the build stops and says
what is missing. Each section's minimap is a drawn street map (tools/make_street_map.py) from the same map regions;
`--maps-only` remakes just those for sections already built.

How the sections fit together:
- ONE plane for the whole journey (gpx.Projection at the route's centre); a section is that plane shifted by a
  whole number of 512 m terrain tiles (ox, oz), so its own coordinates stay small (float precision in the game).
- ONE route: made once from the GPX (resampling, smoothing, bends), given heights once from the elevation map
  (smoothed and eased over the whole journey), then cut into sections (gpx.Route.section_of): neighbouring
  sections have exactly the same road samples and heights where they overlap.
- ONE seed, and every noise / position hash drawn in the shared plane (noise.Noise.at, scatter.TileScatter): the
  terrain's fine relief, the land cover and the field pattern agree across a cut.
- Cuts: where the route crosses a tile grid line nearly square, on a straight stretch of open road, away from
  junctions, roundabouts, rivers and houses. Each section is built OVERLAP metres past its cuts (so smoothing,
  junctions and scenery near a cut see the same surroundings in both; further where the route comes back near a
  cut, `overlap_plan`), but the game draws only what it OWNS:
  route items between its two cuts (world.json journey "own", route distance) and the terrain / scenery tiles
  nearest its own stretch of road (journey "tiles", the owner of every tile it has). At a cut the road, the
  terrain and the scenery change hands on the same grid line.
"""
from __future__ import annotations

import argparse
import datetime as _dt
import hashlib
import json
import math
import os
import struct
import sys
import time
import traceback
import zlib

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from scipy.ndimage import gaussian_filter1d  # noqa: E402
from scipy.spatial import cKDTree  # noqa: E402

from veloscape_builder import regions as regmod  # noqa: E402
from veloscape_builder.gpx import SPACING, Projection, Route, parse_gpx  # noqa: E402
from veloscape_builder.terrain import TILE, WorldGrid  # noqa: E402

FORMAT = 1
GRID_SQUARE_DEG = 35.0      # the road crosses the cut's grid line within this of square
STRAIGHT_DEG = 25.0         # most the road turns over STRAIGHT_M either side of a cut
STRAIGHT_M = 150.0
JUNCTION_CLEAR = 250.0      # m from any side road / junction
RIVER_CLEAR = 120.0         # m from a river / stream crossing
HOUSES_CLEAR = 200.0        # m from built-up road (3+ buildings within 120 m)
SEARCH = 0.35               # cut searched within +-SEARCH x section length of its even spacing
FAR_CLEAR = 700.0           # no other part of the route (more than FAR_ALONG away along it) this close to a cut
FAR_ALONG = 1500.0
OWNER_REACH = 250.0         # a tile's owner must have built every owned road within this of the tile (the scatter
                            # reach, 220 m, + 30: road further off puts nothing in the tile - no cut, ceiling or scenery)
OWNER_FIT = 4.0             # (m: "has built it" = its own route passes within this)
EXTEND_MAX = 6000.0         # most a section is built past --overlap where the route comes back near a cut
EXTEND_PAD = 100.0          # (m: built this much past the furthest road a tile needed)


def log(msg):
    print(msg, flush=True)


def read_zf32(path, cols):
    with open(path, "rb") as f:
        raw = f.read()
    n = struct.unpack("<I", raw[:4])[0]
    a = np.frombuffer(zlib.decompress(raw[4:]), dtype=np.float32)
    assert a.nbytes == n, path
    return a.reshape(-1, cols)


def headings(x, z):
    return np.unwrap(np.arctan2(np.gradient(z), np.gradient(x)))


# ---------------------------------------------------------------------------------------------- map checks
def map_features(whole, log=log):
    """Per route sample: near a junction, a roundabout, a river crossing, or houses. From the local map regions
    (osm_local) only; None if the map isn't available."""
    from veloscape_builder import osm_local
    from veloscape_builder.build import _corridor_cells
    from veloscape_builder.osm import fetch_osm
    cells = _corridor_cells(whole)
    need = (min(c[0] for c in cells), min(c[1] for c in cells), max(c[2] for c in cells), max(c[3] for c in cells))
    try:
        if not osm_local.activate(need, log=log, cells=cells):      # regions from the corridor, not its whole box
            log("  (no local map for the cut checks: cuts chosen by road shape only)")
            return None
        c = cells[0]
        osm = fetch_osm(whole.proj, (c[0], c[1], c[0] + 0.002, c[1] + 0.002), cells, log=log)
    except Exception as e:  # noqa: BLE001
        log(f"  (map unavailable for the cut checks: {e}; cuts chosen by road shape only)")
        return None
    pts = np.column_stack([whole.x, whole.z])
    tree = cKDTree(pts)
    n = whole.n
    junc = np.zeros(n, bool)
    rb = np.zeros(n, bool)
    river = np.zeros(n, bool)
    skip = {"footway", "path", "cycleway", "steps", "bridleway", "pedestrian", "corridor", "proposed",
            "construction", "elevator", "platform"}
    for h in osm.highways:
        p = np.asarray(h.pts, np.float64)
        if len(p) < 2 or h.kind in skip:
            continue
        d, idx = tree.query(p)
        if h.tags.get("junction") in ("roundabout", "circular"):
            rb[idx[d < 60.0]] = True
            continue
        # where the way leaves the route: a vertex on it next to one well away from it
        on, off = d < 15.0, d > 30.0
        for a in np.flatnonzero((on[:-1] & off[1:]) | (off[:-1] & on[1:])):
            k = a if on[a] else a + 1
            junc[idx[k]] = True
    for w in osm.waterways:
        p = np.asarray(w.pts, np.float64)
        if len(p) < 2:
            continue
        # densify so a crossing between two far-apart vertices is seen
        seg = np.hypot(*np.diff(p, axis=0).T)
        dense = [p[:1]]
        for a in range(len(p) - 1):
            m = max(1, int(seg[a] / 10.0))
            t = np.linspace(0.0, 1.0, m + 1)[1:, None]
            dense.append(p[a] + (p[a + 1] - p[a]) * t)
        dp = np.vstack(dense)
        d, idx = tree.query(dp)
        river[idx[d < 12.0]] = True
    houses = np.zeros(n, bool)
    if osm.buildings:
        bc = np.array([b.pts.mean(0) for b in osm.buildings])
        btree = cKDTree(bc)
        cnt = np.array([len(v) for v in btree.query_ball_point(pts[::5], 120.0)])
        houses[::5] = cnt >= 3
        houses = np.repeat(houses[::5], 5)[:n]
    log(f"  Map along the route: {int(junc.sum())} junction points, {int(rb.any())} roundabout zones, "
        f"{int(river.sum())} river samples, {houses.mean() * 100:.0f}% built-up")
    return {"junc": junc, "rb": rb, "river": river, "houses": houses}


def _widen(mask, metres):
    k = int(round(metres / SPACING))
    if k <= 0 or not mask.any():
        return mask.copy()
    c = np.cumsum(np.r_[0, mask.astype(np.int32)])
    n = len(mask)
    i = np.arange(n)
    lo, hi = np.maximum(i - k, 0), np.minimum(i + k + 1, n)
    return (c[hi] - c[lo]) > 0


def choose_cuts(whole, n_sec, overlap, feats, log=log):
    """Sample indices of the n_sec - 1 cuts."""
    n = whole.n
    if n_sec <= 1:
        return []
    L = whole.length
    x, z = whole.x, whole.z
    h = headings(x, z)
    k = int(STRAIGHT_M / SPACING)
    turn = np.abs(h[np.minimum(np.arange(n) + k, n - 1)] - h[np.maximum(np.arange(n) - k, 0)])
    straight = turn < math.radians(STRAIGHT_DEG)
    bad = np.zeros(n, bool)
    if feats is not None:
        bad |= _widen(feats["junc"], JUNCTION_CLEAR)
        bad |= _widen(feats["rb"], overlap + 150.0)
        bad |= _widen(feats["river"], RIVER_CLEAR)
        bad |= _widen(feats["houses"], HOUSES_CLEAR)
    # grid crossings: between samples i and i + 1 a multiple of TILE in x (line x = c) or z (z = c)
    ix, iz = np.floor(x / TILE), np.floor(z / TILE)
    cx = np.flatnonzero(np.diff(ix) != 0)
    cz = np.flatnonzero(np.diff(iz) != 0)
    dx, dz = np.gradient(x), np.gradient(z)
    dl = np.hypot(dx, dz) + 1e-9
    cands = []      # (index of the sample just past the line, axis 0 = x line / 1 = z line, squareness)
    for i in cx:
        cands.append((int(i) + 1, 0, abs(dx[i]) / dl[i]))
    for i in cz:
        cands.append((int(i) + 1, 1, abs(dz[i]) / dl[i]))
    cands.sort()
    # Where the route comes back near itself (a hairpin, a loop round a town), a cut there would leave road from
    # both sides of it in each section's tiles: keep cuts FAR_CLEAR from any part of the route more than FAR_ALONG
    # away along it.
    tree = cKDTree(np.c_[x, z])
    k_far = int(FAR_ALONG / SPACING)
    near_far = {}
    for i, _axis, _sq in cands:
        js = np.asarray(tree.query_ball_point((x[i], z[i]), FAR_CLEAR), dtype=np.int64)
        near_far[i] = bool(js.size and (np.abs(js - i) > k_far).any())
    cuts = []
    step = L / n_sec
    margin = int((overlap + 200.0) / SPACING)
    for c in range(1, n_sec):
        target = c * step
        lo = max(target - SEARCH * step, (cuts[-1] * SPACING + 0.5 * step) if cuts else 0.0)
        hi = min(target + SEARCH * step, L - 0.5 * step)
        best = None
        for relax in (0, 1, 2):
            for i, axis, sq in cands:
                s = i * SPACING
                if not (lo <= s <= hi) or i < margin or i > n - 1 - margin:
                    continue
                if sq < math.cos(math.radians(GRID_SQUARE_DEG + (25.0 if relax >= 2 else 0.0))):
                    continue
                if relax < 2 and not straight[i]:
                    continue
                if relax < 1 and bad[i]:
                    continue
                if relax < 2 and near_far[i]:
                    continue
                score = abs(s - target) / step + (1.0 - sq) * 0.5 + turn[i]
                if best is None or score < best[0]:
                    best = (score, i, axis, sq)
            if best is not None:
                if relax:
                    log(f"  WARNING cut {c}: no clean place near km {target / 1000:.1f}; relaxed the rules ({relax})")
                break
        if best is None:
            raise RuntimeError(f"no place to cut the route near km {target / 1000:.1f}")
        _, i, axis, sq = best
        cuts.append(i)
        log(f"  Cut {c}: km {i * SPACING / 1000:.2f} (aimed {target / 1000:.2f}), across a {'x' if axis == 0 else 'z'} "
            f"grid line, {math.degrees(math.acos(min(1.0, sq))):.0f} deg off square, turn "
            f"{math.degrees(turn[i]):.0f} deg over +-{STRAIGHT_M:.0f} m")
    return cuts


def _tile_keys(xz, reach=OWNER_REACH):
    """{(I, J): [indices of the points inside tile (I, J)'s box grown by `reach`]} - post()'s test (at most 2 x 2
    tiles a point while 2 x reach < TILE)."""
    out = {}
    i_lo = np.floor((xz[:, 0] - reach) / TILE).astype(np.int64)
    i_hi = np.floor((xz[:, 0] + reach) / TILE).astype(np.int64)
    j_lo = np.floor((xz[:, 1] - reach) / TILE).astype(np.int64)
    j_hi = np.floor((xz[:, 1] + reach) / TILE).astype(np.int64)
    for di in (0, 1):
        for dj in (0, 1):
            ii, jj = i_lo + di, j_lo + dj
            for p in np.flatnonzero((ii <= i_hi) & (jj <= j_hi)):
                out.setdefault((int(ii[p]), int(jj[p])), []).append(int(p))
    return out


def overlap_plan(whole, cuts, overlap, log=log):
    """Samples each section is built before / after its own stretch: `overlap`, and more where the route comes back
    near itself across a cut (9 Dec 2026, the Coast to Coast's km 59.7-64.7: a narrow U-turn with the cut at its tip
    left 94 m of the first section's road inside a tile that only the second had built - ground through the road,
    scenery on it - and passed 13 m from another). post() gives a tile to a section that has built ALL the owned road
    within OWNER_REACH of it; here, before anything is built, every cut is tested the same way for the two sections
    either side: a tile near road that only the first has built AND road that only the second has built would have
    no fit owner, so the second is built further back (or the first further on, whichever is shorter) until there
    is none. Returns (pre, post) lists in samples."""
    n = whole.n
    o = int(round(overlap / SPACING))
    iP = [0] + list(cuts) + [n - 1]
    n_sec = len(iP) - 1
    pre = [0] + [o] * (n_sec - 1)
    post_ = [o] * (n_sec - 1) + [0]
    xz = np.c_[whole.x, whole.z]
    pad = int(round(EXTEND_PAD / SPACING))
    cap = o + int(round(EXTEND_MAX / SPACING))
    for c, i in enumerate(cuts):            # between section c (before the cut) and c + 1 (after it)
        a0, b1 = iP[c], iP[c + 2]
        clash = []
        for _ in range(40):
            ia = np.arange(a0, max(a0, i - pre[c + 1]))           # owned by c, not built by c + 1
            ib = np.arange(min(b1 + 1, i + post_[c] + 1), b1 + 1)  # owned by c + 1, not built by c
            if not len(ia) or not len(ib):
                clash = []
                break
            ta, tb = _tile_keys(xz[ia]), _tile_keys(xz[ib])
            clash = [t for t in ta if t in tb]
            if not clash:
                break
            need_pre = i - min(int(ia[q]) for t in clash for q in ta[t]) + pad
            need_post = max(int(ib[q]) for t in clash for q in tb[t]) - i + pad
            if min(need_pre, cap) - pre[c + 1] <= 0 and min(need_post, cap) - post_[c] <= 0:
                break                       # both at the cap
            if need_pre - pre[c + 1] <= need_post - post_[c] and pre[c + 1] < cap:
                pre[c + 1] = min(need_pre, cap)
            else:
                post_[c] = min(need_post, cap)
        if pre[c + 1] != o or post_[c] != o:
            log(f"  Cut {c + 1}: the route comes back near itself here; section {c + 1} built "
                f"{post_[c] * SPACING / 1000:.2f} km past it, section {c + 2} {pre[c + 1] * SPACING / 1000:.2f} km "
                f"before it (--overlap {overlap / 1000:.2f})")
        if clash:
            log(f"  WARNING cut {c + 1}: tiles {sorted(clash)[:6]} still near road that only one side has built "
                f"(longest build past a cut is --overlap + {EXTEND_MAX / 1000:.1f} km)")
    return pre, post_


# ---------------------------------------------------------------------------------------------- heights
def journey_heights(whole, ranges, margin, dem_zoom, log=log):
    """Raw elevation-map height under every route sample, read section by section from the same elevation map
    each section's build will use, then smoothed and eased over the whole journey at once."""
    from veloscape_builder.dem import fetch_dem
    from veloscape_builder.terrain import DemSource
    raw = np.full(whole.n, np.nan)
    for k, (i0, i1, ox, oz) in enumerate(ranges):
        proj = Projection(whole.proj.lat0, whole.proj.lon0, ox, oz)
        x, z = whole.x[i0:i1 + 1] - ox, whole.z[i0:i1 + 1] - oz
        grid = WorldGrid((x.min(), z.min(), x.max(), z.max()), margin)
        ex = grid.extent
        la, lo = proj.to_latlon(np.array([ex[0], ex[2]]), np.array([ex[1], ex[3]]))
        dem = fetch_dem(float(la.min()), float(la.max()), float(lo.min()), float(lo.max()), zoom=dem_zoom)
        r = DemSource(dem, proj).raw(x, z)
        fill = np.isnan(raw[i0:i1 + 1])
        raw[i0:i1 + 1][fill] = r[fill]
        log(f"  Heights for section {k + 1}: {len(x)} samples, {float(np.nanmin(r)):.0f}-{float(np.nanmax(r)):.0f} m")
    if np.isnan(raw).any():
        raise RuntimeError("route samples without a height")
    whole.set_elevation(gaussian_filter1d(raw, 25, mode="nearest"))


# ---------------------------------------------------------------------------------------------- hand-over data
def _locate(sec_xz, p, guess):
    """Index of the section sample at point p (local), searched near guess first."""
    d = np.hypot(sec_xz[:, 0] - p[0], sec_xz[:, 1] - p[1])
    lo, hi = max(0, guess - 400), min(len(d), guess + 400)
    i = lo + int(np.argmin(d[lo:hi]))
    if d[i] > 0.5:
        i = int(np.argmin(d))
    return i, float(d[i])


def post(out_root, slug, name, whole, cuts, secs, log=log, place_from="", place_to=""):
    """Owned stretches, journey distances and tile owners -> each section's world.json "journey" + journey.json."""
    n_sec = len(secs)
    iP = [0] + list(cuts) + [whole.n - 1]
    data = []
    for k, sd in enumerate(secs):
        d = os.path.join(out_root, sd["dir"])
        man = json.load(open(os.path.join(d, "world.json"), encoding="utf-8"))
        r = read_zf32(os.path.join(d, "route.zf32"), 8)
        data.append({"man": man, "r": r, "xz": r[:, [0, 2]].astype(np.float64)})
    # British regions (V-011): a village or town both sections of a cut see takes one look in both
    blocks = [d["man"].get("regions") for d in data]
    if sum(isinstance(b, dict) for b in blocks) > 1:
        n_rec = regmod.reconcile_sections(blocks, [(sd["ox"], sd["oz"]) for sd in secs], log=log)
        log(f"  Regions: {n_rec} settlement record(s) given the look of the same place in the next section")
    # owned stretch of each section, in its own route distance
    worst = 0.0
    for k, sd in enumerate(secs):
        ox, oz = sd["ox"], sd["oz"]
        xz = data[k]["xz"]
        s = data[k]["r"][:, 7].astype(np.float64)
        if k == 0:
            a = 0.0
        else:
            p = (whole.x[iP[k]] - ox, whole.z[iP[k]] - oz)
            ia, da = _locate(xz, p, iP[k] - sd["i0"])
            a = float(s[ia])
            worst = max(worst, da)
        if k == n_sec - 1:
            b = float(s[-1])
        else:
            p = (whole.x[iP[k + 1]] - ox, whole.z[iP[k + 1]] - oz)
            ib, db = _locate(xz, p, iP[k + 1] - sd["i0"])
            b = float(s[ib])
            worst = max(worst, db)
        sd["a"], sd["b"] = a, b
    # the road where two sections meet: same point, same height?
    for k in range(n_sec - 1):
        A, B = data[k]["r"], data[k + 1]["r"]
        sa, sb = secs[k], secs[k + 1]
        ia = int(round(sa["b"] / SPACING))
        ib = int(round(sb["a"] / SPACING))
        dmax = 0.0
        hmax = 0.0
        for m in range(-60, 61):
            if 0 <= ia + m < len(A) and 0 <= ib + m < len(B):
                ga = A[ia + m, [0, 2]].astype(np.float64) + (sa["ox"], sa["oz"])
                gb = B[ib + m, [0, 2]].astype(np.float64) + (sb["ox"], sb["oz"])
                dmax = max(dmax, float(np.hypot(*(ga - gb))))
                hmax = max(hmax, abs(float(A[ia + m, 1]) - float(B[ib + m, 1])))
        flag = "" if dmax < 0.05 and hmax < 0.05 else "   <-- WARNING: the sections do not meet cleanly"
        log(f"  Cut {k + 1}: road +-120 m apart by at most {dmax * 100:.1f} cm across, {hmax * 100:.1f} cm in height{flag}")
    # journey distance
    d0 = 0.0
    for sd in secs:
        sd["d0"] = d0
        sd["d1"] = d0 + (sd["b"] - sd["a"])
        d0 = sd["d1"]
    total = d0
    # tile owners: every tile any section has goes to the section whose OWN stretch of road is nearest its
    # middle (sections that have it in detail first)
    owned_trees = []
    for k, sd in enumerate(secs):
        r = data[k]["r"]
        s = r[:, 7]
        m = (s >= sd["a"] - 1.0) & (s <= sd["b"] + 1.0)
        g = r[m][:, [0, 2]].astype(np.float64) + (sd["ox"], sd["oz"])
        owned_trees.append(cKDTree(g))
    have = {}      # global (I, J) -> {k: hires}
    for k, sd in enumerate(secs):
        ter = data[k]["man"]["terrain"]
        oi, oj = int(round(sd["ox"] / TILE)), int(round(sd["oz"] / TILE))
        hi = {(int(t[0]), int(t[1])) for t in ter["tiles"]}
        for j in range(int(ter["j0"]), int(ter["j1"]) + 1):
            for i in range(int(ter["i0"]), int(ter["i1"]) + 1):
                have.setdefault((i + oi, j + oj), {})[k] = (i, j) in hi
    # ... and that section must have BUILT every owned road near the tile (its terrain carries the road's cut and
    # ceiling, its scenery keeps off it): own road of any section within OWNER_REACH of the tile has to lie on the
    # owner's full route (own stretch + overlap). A route that doubles back can make the nearest section the wrong one.
    full_trees = [cKDTree(data[k]["xz"] + (secs[k]["ox"], secs[k]["oz"])) for k in range(n_sec)]
    own_all = np.concatenate([t.data for t in owned_trees])
    own_tree = cKDTree(own_all)
    owner = {}
    moved, unfit = 0, []
    for (I, J), ks in have.items():
        cand = [k for k, h in ks.items() if h] or list(ks)
        c = np.array([[(I + 0.5) * TILE, (J + 0.5) * TILE]])
        cand.sort(key=lambda k: (float(owned_trees[k].query(c)[0][0]), k))
        near = own_tree.query_ball_point(c[0], TILE * 0.7072 + OWNER_REACH)
        pts = own_all[near]
        if len(pts):
            lo = np.array([I * TILE - OWNER_REACH, J * TILE - OWNER_REACH])
            hi = lo + TILE + 2 * OWNER_REACH
            pts = pts[np.all((pts >= lo) & (pts <= hi), axis=1)]
        best, worst_gap = cand[0], 0.0
        if len(pts):
            for kk, k in enumerate(cand):
                gap = float(full_trees[k].query(pts)[0].max())
                if kk == 0:
                    worst_gap = gap
                if gap <= OWNER_FIT:
                    best = k
                    moved += kk > 0
                    break
            else:
                unfit.append(((I, J), cand[0], worst_gap))
        owner[(I, J)] = best
    if moved:
        log(f"  {moved} tile(s) given to a section further away that has built all the road near them")
    for (ij, k, gap) in unfit[:8]:
        log(f"  WARNING tile {ij}: no section has built all the road near it (owner section {k + 1} misses road by "
            f"{gap:.0f} m): the terrain there may poke through a road")
    # write
    for k, sd in enumerate(secs):
        ter = data[k]["man"]["terrain"]
        oi, oj = int(round(sd["ox"] / TILE)), int(round(sd["oz"] / TILE))
        rows = {}
        own_n = 0
        for j in range(int(ter["j0"]), int(ter["j1"]) + 1):
            runs = []
            for i in range(int(ter["i0"]), int(ter["i1"]) + 1):
                o = owner[(i + oi, j + oj)]
                own_n += o == k
                if runs and runs[-1][2] == o and runs[-1][1] == i - 1:
                    runs[-1][1] = i
                else:
                    runs.append([i, i, o])
            rows[str(j)] = runs
        man = data[k]["man"]
        jm = man.get("journey", {})
        jm.update({
            "id": slug, "name": name, "index": k, "count": n_sec,
            "own": [round(sd["a"], 2), round(sd["b"], 2)],
            "d0": round(sd["d0"], 2), "total": round(total, 2),
            "offset": [sd["ox"], sd["oz"]],
            "prev": secs[k - 1]["dir"] if k > 0 else None,
            "next": secs[k + 1]["dir"] if k < n_sec - 1 else None,
            # owner (section index) of every tile this world has: row j -> [[i0, i1, owner], ...]
            "tiles": rows,
        })
        man["journey"] = jm
        with open(os.path.join(out_root, sd["dir"], "world.json"), "w", encoding="utf-8") as f:
            json.dump(man, f, separators=(",", ":"))
        sd["tiles_owned"] = own_n
        log(f"  Section {k + 1} ({sd['dir']}): owns km {sd['d0'] / 1000:.2f}-{sd['d1'] / 1000:.2f} of the journey "
            f"(its route {sd['a']:.0f}-{sd['b']:.0f} m), {own_n} tiles")
    # journey.json: sections, the whole profile and line (journey distance, every 50 m)
    prof, line = [], []
    for k, sd in enumerate(secs):
        r = data[k]["r"]
        s = r[:, 7]
        m = np.flatnonzero((s >= sd["a"]) & (s < sd["b"] - 1e-3) if k < n_sec - 1 else (s >= sd["a"]))
        for i in m[::25]:
            dd = sd["d0"] + float(s[i]) - sd["a"]
            prof.append([round(dd, 1), round(float(r[i, 1]), 1)])
            line.append([round(float(r[i, 0]) + sd["ox"], 1), round(float(r[i, 2]) + sd["oz"], 1)])
    lat0, lon0 = whole.proj.lat0, whole.proj.lon0
    la, lo = whole.proj.to_latlon(np.array([whole.x[0], whole.x[-1]]), np.array([whole.z[0], whole.z[-1]]))
    jj = {
        "format": FORMAT, "id": slug, "name": name, "kind": "journey", "from": place_from, "to": place_to,
        "created": _dt.datetime.now().isoformat(timespec="seconds"),
        "total": round(total, 2), "projection": {"lat0": lat0, "lon0": lon0},
        "start": {"lat": float(la[0]), "lon": float(lo[0])}, "finish": {"lat": float(la[1]), "lon": float(lo[1])},
        "ascent": round(float(np.maximum(np.diff([p[1] for p in prof]), 0.0).sum()), 0) if len(prof) > 1 else 0.0,
        "sections": [{"dir": sd["dir"], "own": [round(sd["a"], 2), round(sd["b"], 2)], "d0": round(sd["d0"], 2),
                      "d1": round(sd["d1"], 2), "offset": [sd["ox"], sd["oz"]], "tiles": sd["tiles_owned"]}
                     for sd in secs],
        "profile": prof, "line": line,
    }
    with open(os.path.join(out_root, "journey.json"), "w", encoding="utf-8") as f:
        json.dump(jj, f, separators=(",", ":"))
    log(f"Journey '{name}': {total / 1000:.2f} km in {n_sec} sections; cut points matched within {worst * 100:.1f} cm")
    return jj


JMAP_PX = 2048              # the journey's whole-route minimap picture: longest side at most this many pixels


def journey_map(out_root, log=log):
    """The whole journey's minimap picture (the HUD's whole-route view): every section's street-map overview
    (streetmap.png) pasted into one square picture in the journey's plane, plain land colour where none reaches.
    Written as journey_map.png + journey.json "map" {file, x0, z0, x1, z1 (plane x / z), mpp, attribution}."""
    from PIL import Image
    jp = os.path.join(out_root, "journey.json")
    if not os.path.exists(jp):
        return None
    with open(jp, encoding="utf-8") as f:
        jj = json.load(f)
    pics = []
    for sd in jj.get("sections", []):
        d = os.path.join(out_root, sd["dir"])
        mp = os.path.join(d, "streetmap.json")
        if not os.path.exists(mp):
            continue
        with open(mp, encoding="utf-8") as f:
            m = json.load(f)
        ox, oz = (float(v) for v in sd["offset"])
        path = os.path.join(d, m.get("file", "streetmap.png"))
        with Image.open(path) as im:
            w_px = im.width
        pics.append((path, m["x0"] + ox, m["z0"] + oz, m["x1"] + ox, m["z1"] + oz, (m["x1"] - m["x0"]) / w_px))
    if not pics:
        log("Journey map: no section has a street map")
        return None
    X0, Z0 = min(p[1] for p in pics), min(p[2] for p in pics)
    X1, Z1 = max(p[3] for p in pics), max(p[4] for p in pics)
    side = max(X1 - X0, Z1 - Z0)       # square, like the minimap: a long east-west journey fills it top to bottom too
    cx, cz = (X0 + X1) / 2, (Z0 + Z1) / 2
    X0, Z0 = cx - side / 2, cz - side / 2
    mpp = max(side / JMAP_PX, min(p[5] for p in pics))      # never finer than the sections' own
    W = H = int(math.ceil(side / mpp))
    canvas = Image.new("RGBA", (W, H), (238, 239, 228, 255))  # where no section's map reaches: plain land (make_street_map BASE)
    for path, x0, z0, x1, z1, _m in pics:
        with Image.open(path) as im:
            pic = im.convert("RGBA").resize((max(1, round((x1 - x0) / mpp)), max(1, round((z1 - z0) / mpp))), Image.LANCZOS)
        canvas.paste(pic, (round((x0 - X0) / mpp), round((z0 - Z0) / mpp)))
    canvas.save(os.path.join(out_root, "journey_map.png"), optimize=True)
    jj["map"] = {"file": "journey_map.png", "x0": round(X0, 1), "z0": round(Z0, 1), "x1": round(X0 + W * mpp, 1),
                 "z1": round(Z0 + H * mpp, 1), "mpp": round(mpp, 3), "attribution": "© OpenStreetMap contributors"}
    with open(jp, "w", encoding="utf-8") as f:
        json.dump(jj, f, separators=(",", ":"))
    log(f"Journey map: {W} x {H} px at {mpp:.1f} m/px from {len(pics)} sections' street maps")
    return jj["map"]


def street_map(out, k):
    """The section's minimap: a drawn street map (roads, rivers, woods, towns) from the local map index, made by
    tools/make_street_map.py - no downloads (owner, 9 Dec 2026, of the minimap: "use normal map, doesnt have to be
    satellite"). The game decodes the next section's on its worker thread (journey.gd), so the cut doesn't stall."""
    tools = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))
    if tools not in sys.path:
        sys.path.insert(0, tools)
    from veloscape_builder import osm_local
    keep = osm_local._region_index         # make_street_map pins the regions index to the copy on disk: put it back
    try:
        import make_street_map
        make_street_map.make(out, log=log)
    except Exception as e:  # noqa: BLE001
        traceback.print_exc()
        print(f"WARNING: street map failed for section {k + 1} ({e}); its minimap will show only the route", flush=True)
    finally:
        osm_local._region_index = keep


# ---------------------------------------------------------------------------------------------- main
def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("gpx")
    ap.add_argument("--name", help="display name (default: name in GPX)")
    ap.add_argument("--from", dest="place_from", default="", help="where it starts, for the Challenges list (e.g. Whitehaven)")
    ap.add_argument("--to", dest="place_to", default="", help="where it ends (e.g. Sunderland)")
    ap.add_argument("--slug", required=True, help="folder under worlds/ (e.g. c2c)")
    ap.add_argument("--out", default=os.path.join(here, "..", "worlds"))
    ap.add_argument("--section-km", type=float, default=20.0)
    ap.add_argument("--overlap", type=float, default=400.0, help="metres each section is built past its cuts")
    ap.add_argument("--dem-zoom", type=int, default=13)
    ap.add_argument("--corridor", type=float, default=400)
    ap.add_argument("--margin", type=float, default=1500)
    ap.add_argument("--scatter-reach", type=float, default=220)
    ap.add_argument("--road-width", type=float, default=6.0)
    ap.add_argument("--upland", type=float, default=None,
                    help="one moor line (m) for every section (default: the regions' in Britain, 300 m elsewhere)")
    ap.add_argument("--region", default=None,
                    help="build every section as this British region (default: VELOSCAPE_REGION); 'none': no regions")
    ap.add_argument("--no-street-map", action="store_true", help="no drawn minimap for the sections")
    ap.add_argument("--satellite", action="store_true", help="also a satellite minimap picture (needs its tiles cached)")
    ap.add_argument("--no-satellite", action="store_true", help="(the default now; kept for old command lines)")
    ap.add_argument("--maps-only", action="store_true", help="sections already built: (re)make their street maps only")
    ap.add_argument("--only", help="build only these sections (comma-separated numbers from 1)")
    ap.add_argument("--post-only", action="store_true", help="sections already built: redo the hand-over data")
    ap.add_argument("--plan-only", action="store_true", help="print the cuts and sections, build nothing")
    ap.add_argument("--allow-downloads", action="store_true", help="let the builder download what isn't cached")
    a = ap.parse_args()
    if not a.allow_downloads:
        os.environ["VELOSCAPE_NO_DOWNLOAD"] = "1"
    from veloscape_builder.build import build_world, low_priority
    low_priority()
    t0 = time.time()
    out_root = os.path.join(os.path.abspath(a.out), a.slug)
    os.makedirs(out_root, exist_ok=True)
    if a.maps_only:                       # the sections already built, as they are on disk
        dirs = sorted(d for d in os.listdir(out_root)
                      if len(d) == 3 and d[0] == "s" and d[1:].isdigit() and os.path.exists(os.path.join(out_root, d, "world.json")))
        only = {int(v) - 1 for v in a.only.split(",")} if a.only else None
        for k, d in enumerate(dirs):
            if only is None or k in only:
                log(f"=== Street map, section {k + 1} of {len(dirs)} ({d}) ===")
                street_map(os.path.join(out_root, d), k)
        journey_map(out_root)
        log(f"Done in {time.time() - t0:.0f} s")
        return

    tr = parse_gpx(a.gpx)
    name = a.name or tr.name or a.slug
    lat0 = float((tr.lat.min() + tr.lat.max()) / 2)
    lon0 = float((tr.lon.min() + tr.lon.max()) / 2)
    seed = int.from_bytes(hashlib.sha1(f"journey|{a.slug}|{lat0:.5f}|{lon0:.5f}".encode()).digest()[:4], "little")
    whole = Route.from_track(tr, kind="journey", proj=Projection(lat0, lon0), seed=seed)
    whole.name = name
    log(f"Journey '{name}': {whole.length / 1000:.2f} km from {len(tr.lat)} GPX points, plane at "
        f"{lat0:.5f}, {lon0:.5f}, seed {seed}")
    n_sec = max(1, int(round(whole.length / (a.section_km * 1000.0))))
    feats = map_features(whole) if n_sec > 1 else None
    cuts = choose_cuts(whole, n_sec, a.overlap, feats)
    iP = [0] + cuts + [whole.n - 1]
    pre, post_ = overlap_plan(whole, cuts, a.overlap)
    secs, ranges = [], []
    for k in range(n_sec):
        i0, i1 = max(0, iP[k] - pre[k]), min(whole.n - 1, iP[k + 1] + post_[k])
        cx = 0.5 * (whole.x[i0:i1 + 1].min() + whole.x[i0:i1 + 1].max())
        cz = 0.5 * (whole.z[i0:i1 + 1].min() + whole.z[i0:i1 + 1].max())
        ox, oz = float(round(cx / TILE) * TILE), float(round(cz / TILE) * TILE)
        secs.append({"dir": f"s{k:02d}", "i0": i0, "i1": i1, "ox": ox, "oz": oz})
        ranges.append((i0, i1, ox, oz))
        log(f"  Section {k + 1}: samples {i0}-{i1} ({(i1 - i0) * SPACING / 1000:.2f} km built, owns "
            f"{(iP[k + 1] - iP[k]) * SPACING / 1000:.2f} km), plane offset ({ox:.0f}, {oz:.0f})")
    if a.plan_only:
        log(f"Plan only: nothing built ({time.time() - t0:.0f} s)")
        return
    if not a.post_only:
        journey_heights(whole, ranges, a.margin, a.dem_zoom)
        only = {int(v) - 1 for v in a.only.split(",")} if a.only else None
        for k, sd in enumerate(secs):
            if only is not None and k not in only:
                continue
            log(f"=== Section {k + 1} of {n_sec} ===")
            route = Route.section_of(whole, sd["i0"], sd["i1"], sd["ox"], sd["oz"], f"{name} {k + 1}/{n_sec}")
            meta = {"id": a.slug, "name": name, "index": k, "count": n_sec}
            try:
                out = build_world(a.gpx, out_root, dem_zoom=a.dem_zoom, corridor=a.corridor, margin=a.margin,
                                  road_half_width=a.road_width / 2, name=route.name, scatter_reach=a.scatter_reach,
                                  journey={"route": route, "slug": sd["dir"], "meta": meta},
                                  upland_m=a.upland, region=a.region)
            except Exception as e:  # noqa: BLE001
                traceback.print_exc()
                print(f"ERROR section {k + 1}: {e}", flush=True)
                sys.exit(1)
            if not a.no_street_map:
                street_map(out, k)
            if a.satellite and not a.no_satellite:
                from veloscape_builder.satellite import build_satellite
                try:
                    build_satellite(out)
                except Exception as e:  # noqa: BLE001
                    print(f"WARNING: satellite map failed for section {k + 1} ({e}); its minimap will be plain", flush=True)
    post(out_root, a.slug, name, whole, cuts, secs, place_from=a.place_from, place_to=a.place_to)
    if not a.no_street_map:
        journey_map(out_root)
    log(f"Done in {time.time() - t0:.0f} s")


if __name__ == "__main__":
    main()
