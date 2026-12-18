"""Roadside zones: what the rider sees in the strip beside the road.

Every point within ZONE_REACH of the road gets one zone, decided from land cover, buildings and
altitude (in priority order):
  TOWN    built-up land: house frontage close to the road, pavement, garden walls
  FOREST  woodland: trees right up to the verge
  UPLAND  open land above `upland_m` (default 300 m): sparse heather, lavender and gorse, no walls
  RURAL   everything else: dry-stone walls along both sides of the road
Beyond ZONE_REACH the normal landscape scatter takes over.
"""
from __future__ import annotations

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import uniform_filter
from scipy.spatial import cKDTree

from .noise import Noise


def smoothstep_np(a, b, x):
    t = np.clip((np.asarray(x, np.float64) - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)
from .osm import FARMLAND, FOREST_BROAD, FOREST_CONIFER, FOREST_MIXED, GRASS, MEADOW, HEATH, PARK, URBAN, WATER

NONE, RURAL, TOWN, FOREST, UPLAND = 0, 1, 2, 3, 4
ZONE_NAMES = ["none", "rural", "town", "forest", "upland"]

ZONE_REACH = 30.0     # metres beyond the road edge that follow the zone rules
UPLAND_M = 300.0      # default altitude (m above sea level) where open land turns to moorland
PROBE = 5.0           # metres beyond the road edge where a route sample's zone is read

_FOREST = (FOREST_BROAD, FOREST_CONIFER, FOREST_MIXED)


BARRIER_CODE = {"wall": 1, "retaining_wall": 1, "fence": 2, "hedge": 3}
BARRIER_KINDS = {1: "wall", 2: "fence", 3: "hedge", 4: "wire"}
# OSM fence_type values that are post-and-wire (stock netting, barbed wire...) rather than rails.
WIRE_FENCES = {"wire", "barbed_wire", "chain_link", "electric", "pole", "metal", "split_rail_wire", "mesh"}


def barrier_index(osm):
    """OSM walls/fences/hedges as points every 2 m with unit direction and kind code (BARRIER_CODE):
    (cKDTree, points, directions, kinds), or None without data. Cached on the osm object."""
    cached = getattr(osm, "_barrier_index", "unset")
    if not isinstance(cached, str):
        return cached
    pts, dirs, kinds = [], [], []
    for b in (osm.barriers if osm is not None and osm.available else []):
        code = BARRIER_CODE.get(b.kind)
        if code == 2 and str(b.tags.get("fence_type", "")).lower() in WIRE_FENCES:
            code = 4
        if not code:
            continue
        p = b.pts
        for a, c in zip(p[:-1], p[1:]):
            L = float(np.hypot(*(c - a)))
            if L < 0.5:
                continue
            m = max(1, int(L / 2.0))
            tt = (np.arange(m) + 0.5) / m
            pts.append(a + (c - a) * tt[:, None])
            dirs.append(np.repeat(((c - a) / L)[None], m, 0))
            kinds.append(np.full(m, code, np.int8))
    result = None
    if pts:
        P = np.concatenate(pts)
        result = (cKDTree(P), P, np.concatenate(dirs), np.concatenate(kinds))
    if osm is not None:
        osm._barrier_index = result
    return result


def building_mask(buildings, centroids, x0, z0, res, nx, nz) -> np.ndarray:
    """Rasterised OSM building footprints (pixel (r, c) centred at x0 + c*res, z0 + r*res)."""
    if not len(buildings):
        return np.zeros((nz, nx), bool)
    x1, z1 = x0 + nx * res, z0 + nz * res
    near = np.nonzero((centroids[:, 0] > x0 - 100) & (centroids[:, 0] < x1 + 100) &
                      (centroids[:, 1] > z0 - 100) & (centroids[:, 1] < z1 + 100))[0]
    img = Image.new("L", (nx, nz), 0)
    draw = ImageDraw.Draw(img)
    for k in near:
        pts = buildings[k].pts
        if len(pts) >= 3:
            draw.polygon([((p[0] - x0) / res + 0.5, (p[1] - z0) / res + 0.5) for p in pts], fill=1)
    return np.asarray(img) > 0


def zone_raster(cls, ground, road_d, road_hw, bmask, X, Z, noise: Noise, res: float, upland_m,
                plan=None, road_s=None) -> np.ndarray:
    """Zone per pixel; NONE beyond ZONE_REACH from the road edge. With a roadside plan (plan.py)
    the woods by the road are the plan's (reaching up to plan.FOREST_DEPTH back), not the map's.
    upland_m: one height, or one per pixel (British worlds: the region's moor line, backlog V-011)."""
    px = lambda m: max(3, int(round(m / res)) | 1)  # noqa: E731  odd window size in pixels
    urban = uniform_filter((cls == URBAN).astype(np.float32), px(26), mode="nearest")
    built = uniform_filter(bmask.astype(np.float32), px(60), mode="nearest")
    forest = uniform_filter(np.isin(cls, _FOREST).astype(np.float32), px(22), mode="nearest")
    # A wobbly contour so the moorland edge isn't a ruler-straight line.
    gX, gZ = noise.at(X, Z)   # journey plane (noise.py)
    alt = ground + 12.0 * noise.fbm(gX / 260.0 + 17, gZ / 260.0 - 9, 2)
    zone = np.full(cls.shape, RURAL, np.uint8)
    zone[alt > upland_m] = UPLAND
    d = np.nan_to_num(road_d, nan=1e9, posinf=1e9)
    if plan is not None:
        wood = plan.forest_mask(X, Z, road_d, road_s, noise)
        zone[wood] = FOREST
    else:
        wood = np.zeros(cls.shape, bool)
        zone[forest > 0.5] = FOREST
    if plan is not None:
        # Villages are the plan's (route-wide, from the map's buildings), so every tile, the house
        # frontage, pavements and boundaries agree on where a village starts and ends.
        i = np.clip(np.round(np.nan_to_num(road_s, nan=0.0, posinf=0.0) / plan.SPACING).astype(int), 0, len(plan.town) - 1)
        ts = getattr(plan, "town_side", None)
        if ts is None:
            town = plan.town[i]
        else:   # houses on one side only: the field side is not TOWN (plan._town_sides)
            rt = plan.route
            n = rt.n
            a, b = np.maximum(i - 2, 0), np.minimum(i + 2, n - 1)
            tx, tz = rt.x[b] - rt.x[a], rt.z[b] - rt.z[a]
            si = np.where(tx * (Z - rt.z[i]) - tz * (X - rt.x[i]) > 0, 1, 0)
            town = ts[si, i]
        zone[town & (d < road_hw + ZONE_REACH)] = TOWN
    else:
        zone[(urban > 0.4) | (built > 0.12)] = TOWN
    zone[(d > road_hw + ZONE_REACH) & ~(wood & (zone == FOREST))] = NONE
    return zone


def restyle_ground(cls, zone, road_d, road_hw, X=None, Z=None, noise: Noise | None = None, ground=None,
                   planned=False, regions=None, cover_noise: Noise | None = None) -> np.ndarray:
    """Make the ground match the zone close to the road: paved frontage in towns, heath on moorland,
    and (with a roadside plan) woodland floor in the planned woods and fields where the map has
    woods the plan didn't choose.
    regions (British worlds, backlog V-011): the world's regions.RegionGrid. Conifer stands then follow the region's
    conifer share from 200 to 550 m; the map's woods the plan did not choose become crops only where the region
    grows them; the moor is heather where landcover.moor_cover_noise (of cover_noise, the land-cover noise) is below
    the region's moor_cover, else moor grass. None: exactly as before."""
    d = np.nan_to_num(road_d, nan=1e9, posinf=1e9)
    out = cls.copy()
    gb = regions is not None and planned and noise is not None
    if planned and noise is not None:
        keep = (cls == WATER) | (cls == URBAN)
        wood = (zone == FOREST) & ~keep
        # Stands of one kind: broadleaf low down, conifer plantations higher up, mixed between.
        gX, gZ = noise.at(X, Z)   # journey plane (noise.py)
        if gb:
            bias = np.zeros(cls.shape)
            if wood.any():
                bias[wood] = regions.rule("conifer", X[wood], Z[wood]) * smoothstep_np(200.0, 550.0, ground[wood])
            stand = noise.fbm(gX / 140.0 - 11, gZ / 140.0 + 5, 2) + bias - 0.3
        else:
            stand = noise.fbm(gX / 140.0 - 11, gZ / 140.0 + 5, 2) + smoothstep_np(150.0, 380.0, ground) * 0.9 - 0.3
        out[wood] = np.where(stand[wood] > 0.35, FOREST_CONIFER, np.where(stand[wood] > 0.05, FOREST_MIXED, FOREST_BROAD))
        fields = np.isin(zone, (RURAL, UPLAND)) & np.isin(cls, _FOREST)
        crop = noise.fbm(gX[fields] / 90.0, gZ[fields] / 90.0, 2) > 0.1
        if gb and fields.any():
            # crops only below the region's arable limit where it grows them (no ploughed fields in the dales)
            crop &= ((ground[fields] < regions.rule("arable_max", X[fields], Z[fields]))
                     & (regions.rule("stock_arable", X[fields], Z[fields]) > 0.15))
        out[fields] = np.where(crop, FARMLAND, MEADOW)
    town = (zone == TOWN) & (d < road_hw + 4.0) & (cls != WATER)
    if planned:
        # Built-up ground behind the pavement is gardens (owner, 14 Nov 2026: "add grass between
        # houses"): the map's residential land becomes mown grass. No map buildings are drawn, so
        # left as URBAN it showed as bare grey lots between the houses.
        out[(cls == URBAN) & (d >= road_hw + 4.0) & (d < road_hw + 70.0)] = PARK
    out[town] = URBAN
    if gb:
        # British: the open land of the moor (what it is after the lines above) is heather or moor grass by the
        # region's moor_cover (heather in the dry east, grass in the wet west), in the same patches as the land
        # cover beyond the roadside (landcover.procedural_classes_gb).
        moor = (zone == UPLAND) & np.isin(out, (FARMLAND, MEADOW, GRASS))     # (the map's own heath stays)
        if moor.any():
            from .landcover import moor_cover_noise
            u = moor_cover_noise(cover_noise if cover_noise is not None else noise, X[moor], Z[moor])
            out[moor] = np.where(u < regions.rule("moor_cover", X[moor], Z[moor]), HEATH, GRASS)
        return out
    moor = (zone == UPLAND) & np.isin(cls, (FARMLAND, MEADOW, GRASS))
    out[moor] = HEATH
    return out


def sample_zones(route, zone, x0, z0, res, box) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Zone on the left (-1) and right (+1) of the route samples inside `box` (x0, z0, x1, z1)."""
    bx0, bz0, bx1, bz1 = box
    idx = np.nonzero((route.x >= bx0) & (route.x < bx1) & (route.z >= bz0) & (route.z < bz1))[0]
    if not len(idx):
        return idx, np.zeros(0, np.uint8), np.zeros(0, np.uint8)
    a = np.maximum(idx - 2, 0)
    b = np.minimum(idx + 2, route.n - 1)
    tx, tz = route.x[b] - route.x[a], route.z[b] - route.z[a]
    ln = np.hypot(tx, tz) + 1e-9
    nx, nz = -tz / ln, tx / ln
    off = route.half_width[idx] + PROBE
    out = []
    for side in (-1, 1):
        px = route.x[idx] + nx * off * side
        pz = route.z[idx] + nz * off * side
        c = np.clip(np.round((px - x0) / res).astype(int), 0, zone.shape[1] - 1)
        r = np.clip(np.round((pz - z0) / res).astype(int), 0, zone.shape[0] - 1)
        out.append(zone[r, c])
    return idx, out[0], out[1]


def runs(z: np.ndarray, spacing: float, min_len: float = 20.0) -> list:
    """Run-length encode per-sample zones as [[s_start, zone], ...], absorbing runs shorter than
    min_len into their neighbours."""
    z = z.astype(int).copy()
    n = len(z)
    if n == 0:
        return []
    # Fill unknown samples from neighbours.
    known = np.nonzero(z > 0)[0]
    if len(known):
        z = z[known[np.clip(np.searchsorted(known, np.arange(n)), 0, len(known) - 1)]]
    min_n = max(1, int(min_len / spacing))
    for _ in range(3):
        edges = np.flatnonzero(np.diff(z)) + 1
        starts = np.concatenate([[0], edges])
        ends = np.concatenate([edges, [n]])
        changed = False
        for st, en in zip(starts, ends):
            if en - st < min_n and (st > 0 or en < n):
                z[st:en] = z[st - 1] if st > 0 else z[en]
                changed = True
        if not changed:
            break
    edges = np.flatnonzero(np.diff(z)) + 1
    starts = np.concatenate([[0], edges])
    return [[round(float(st * spacing), 1), int(z[st])] for st in starts]
