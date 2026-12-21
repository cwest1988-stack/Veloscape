"""Orchestrates GPX -> world package for the Godot game."""
from __future__ import annotations

import datetime as _dt
import math
import os
import pickle
import re
import time

import numpy as np
from scipy.ndimage import gaussian_filter, gaussian_filter1d, maximum_filter1d, minimum_filter
from scipy.spatial import cKDTree

from . import ceiling as clmod
from . import junctions as jmod
from . import landcover as lcmod
from . import furniture as fmod
from . import roadside as rsmod
from . import houses as hs
from . import rail as railmod
from . import regions as regmod
from .plan import SETTING_NAMES as plan_names, RoadsidePlan
from .dem import fetch_dem
from .gpx import SPACING, Route, parse_gpx
from .landcover import UNSET, LandcoverRasteriser
from .osm import ROCK as ROCK_CLS, WATER as WATER_CLS
from .noise import Noise
from .osm import OsmData, apply_highway_attributes, fetch_osm
from .scatter import TileScatter
from .terrain import (BASE_RES, HI_N, HI_RES, PAD, TILE, DemSource, ProceduralSource, WorldGrid, compose_heights)
from .water import WaterFeatures
from .writer import ensure_dir, write_instances, write_json, write_png, write_zf32

FORMAT_VERSION = 1


class Progress:
    """Maps stage-local progress onto an overall 0..1 bar and prints machine-readable lines."""

    STAGES = [("route", 0.02), ("dem", 0.12), ("osm", 0.14), ("base", 0.07), ("tiles", 0.60), ("write", 0.05)]

    def __init__(self, cb=None):
        self.cb = cb
        self.offsets = {}
        acc = 0.0
        for name, w in self.STAGES:
            self.offsets[name] = (acc, w)
            acc += w

    def stage(self, name):
        def f(frac, msg=""):
            o, w = self.offsets[name]
            self.report(o + w * max(0.0, min(1.0, frac)), msg)
        return f

    def report(self, value, msg):
        if self.cb:
            self.cb(value, msg)
        else:
            print(f"PROGRESS {value:.3f} {msg}", flush=True)


DRIFT_SIGMA = 30           # route samples (2 m): GPX heights are pulled to the map's ground over ~60 m (see build())

def slugify(name: str) -> str:
    s = re.sub(r"[^A-Za-z0-9]+", "-", name).strip("-").lower()
    return s[:60] or "route"


def _region_style(lat, lon, mean_ele, seed):
    if 49.5 < lat < 59.5 and -8.5 < lon < 2.0:  # Britain
        return "stone" if mean_ele > 150 else "brick"
    if 45 < lat < 48.5 and 5 < lon < 17:  # Alps
        return "render"
    if 50 < lat < 56 and 2 < lon < 15:  # NW/central Europe lowlands
        return "brick"
    return ["render", "stone", "brick"][seed % 3]


def _corridor_cells(route, pad_m=900.0, cell_lat=0.03, cell_lon=0.045):
    step = int(250 / SPACING)
    lat, lon = route.proj.to_latlon(route.x[::step], route.z[::step])
    cells = set()
    dlat = pad_m / 111_000
    for la, lo in zip(lat, lon):
        dlon = dlat / max(0.2, math.cos(math.radians(la)))
        for a in range(int(math.floor((la - dlat) / cell_lat)), int(math.floor((la + dlat) / cell_lat)) + 1):
            for b in range(int(math.floor((lo - dlon) / cell_lon)), int(math.floor((lo + dlon) / cell_lon)) + 1):
                cells.add((a, b))
    return [(a * cell_lat, b * cell_lon, (a + 1) * cell_lat, (b + 1) * cell_lon) for a, b in sorted(cells)]


def _corridor_types(types: dict, ox: float, oz: float, tree, reach: float, clear=(), clear_all=()) -> dict:
    """Drop scatter instances whose origin is more than `reach` metres from the route (the world is
    only generated as a corridor along the road), and any tree, bush, rock, wall, hedge, fence or
    animal on a turning loop: `clear` is its circles as (x, z, radius). Houses are kept (they are
    already kept off every road as whole buildings)."""
    out = {}
    for k, buf in types.items():
        px, pz = buf[:, 3] + ox, buf[:, 11] + oz
        d, _ = tree.query(np.column_stack([px, pz]), distance_upper_bound=reach)
        keep = np.isfinite(d)
        if not k.startswith(("house", "chimney")):
            for cx, cz, cr in clear:
                keep &= np.hypot(px - cx, pz - cz) > cr
        for cx, cz, cr in clear_all:          # a railway embankment (rail.py): nothing at all, houses too
            if abs(cx - ox - 256.0) < 256.0 + cr + 30.0 and abs(cz - oz - 256.0) < 256.0 + cr + 30.0:
                keep &= np.hypot(px - cx, pz - cz) > cr
        if keep.any():
            out[k] = buf[keep]
    return out


# ---- Tiles, in three passes (owner, 19 Nov 2026: "can the game load new routes while riding to speed
# up getting riding?" ... "i mean brand new GPX builds"). 1 "pads": each tile's groundwork (land cover,
# zones, heights before house pads) is worked out ONCE and saved to a temporary file, and its houses
# placed to find their level pads. 2 "ground": the final heights / weights / ceiling files of every tile
# (groundwork + pads). 3 "scatter": trees, walls, hedges and houses, start of the route first, while the
# main process writes the route-wide files. The old two-pass build worked the groundwork out twice; the
# output is byte-identical. (Riding while the scatter pass runs was looked at: on New file 1 the world
# would be ready only ~1 s before it is finished, so the game does not do it.)

def _groundwork(ctx, i, j):
    """Everything about tile (i, j) before the house pads: land cover, roadside zones, heights, the
    distance to any road and the road ceiling."""
    grid = ctx['grid']
    src = ctx['src']
    route = ctx['route']
    arm_index = ctx['arm_index']
    road_ceiling = ctx['road_ceiling']
    plan = ctx['plan']
    X, Z = grid.tile_coords(i, j)
    nz, nx = X.shape
    cls = ctx['raster'].rasterise(X[0, 0], Z[0, 0], HI_RES, nx, nz)
    osm_mapped = cls != UNSET
    Traw = src.raw(X, Z)
    road_d0, _, road_hw0, road_s0 = route.nearest(X, Z, 200.0)
    st_tree = ctx.get('street_tree')
    rgrid = ctx.get('region_grid')        # British worlds (backlog V-011); None: everything as before
    # (--upland in a British world: that one moor line for the land cover too, as for the zones below)
    moor_m = ctx['upland_m'] if rgrid is not None and ctx.get('moor_grid') is None else None
    cls = lcmod.fill_unset(cls, X, Z, Traw, lcmod.slope_degrees(Traw, HI_RES), ctx['lc_noise'], ctx['treeline'],
                           ctx['osm'].available, road_d=road_d0, town=lcmod.town_at(ctx.get('town_ctx'), X, Z),
                           regions=rgrid, moor_m=moor_m)
    # Roadside zones (town / forest / upland / rural) decide what lines the road.
    bmask = rsmod.building_mask(ctx['osm_buildings'], ctx['b_centroids'], X[0, 0], Z[0, 0], HI_RES, nx, nz)
    # (British worlds: the moor starts at the region's moor line, pixel by pixel, unless --upland set one height)
    upland = ctx['moor_grid'].rule("moor_line", X, Z) if ctx.get('moor_grid') is not None else ctx['upland_m']
    zone = rsmod.zone_raster(cls, Traw, road_d0, road_hw0, bmask, X, Z, ctx['zone_noise'], HI_RES, upland,
                             plan=plan, road_s=road_s0)
    if st_tree is not None:
        # beside a built-up side street (junctions STREET_*): town, like the route's villages (only where the
        # route's own zones don't reach, so its roadside is unchanged)
        dst, _ = st_tree.query(np.column_stack([X.ravel(), Z.ravel()]), distance_upper_bound=rsmod.ZONE_REACH + 4.0)
        near_st = np.isfinite(dst).reshape(X.shape)
        zone = np.where((zone == rsmod.NONE) & near_st, rsmod.TOWN, zone).astype(zone.dtype)
    cls = rsmod.restyle_ground(cls, zone, road_d0, road_hw0, X, Z, ctx['zone_noise'], Traw, planned=True,
                               regions=rgrid, cover_noise=ctx['lc_noise'])
    idx, zl, zr = rsmod.sample_zones(route, zone, X[0, 0], Z[0, 0], HI_RES,
                                     (i * TILE, j * TILE, (i + 1) * TILE, (j + 1) * TILE))
    ds = gaussian_filter(lcmod.detail_scale_for(cls), 3)
    H, d = compose_heights(X, Z, src, route, HI_RES, noise=ctx['noise'], detail_scale=ds, water=ctx['water'], T=Traw,
                           shelf=plan.shelf, rural=ctx.get('rural'),
                           footing=ctx.get('footing'))
    # Flatten under side roads; d_eff = distance to the nearest road (route or side road).
    H, d_eff = arm_index.apply(X, Z, H, d, ctx['hw_med']) if arm_index is not None else (H, d)
    st = {"cls": cls, "osm_mapped": osm_mapped, "road_d0": road_d0, "road_hw0": road_hw0, "zone": zone,
          "idx": idx, "zl": zl, "zr": zr, "H": H, "d_eff": d_eff}
    if road_ceiling is not None:
        st["C"] = road_ceiling.grid(X, Z, HI_RES)
    return st


def _state_path(ctx, i, j):
    return os.path.join(ctx['state_dir'], f"g_{i}_{j}.npz")


def _save_state(ctx, i, j, st):
    np.savez(_state_path(ctx, i, j), **st)


def _load_state(ctx, i, j):
    with np.load(_state_path(ctx, i, j)) as f:
        st = {k: f[k] for k in f.files}
    st.setdefault("C", None)
    return st


def _finish_ground(ctx, i, j, st, pads, rock=True):
    """The final ground of a tile from its groundwork: house pads levelled, bare rock on steep roadside,
    clamped under the road ceiling. Returns X, Z, H, cls."""
    X, Z = ctx['grid'].tile_coords(i, j)
    H = st["H"]
    cls = st["cls"]
    # Level pads under the houses the first pass placed (owner, 17 Nov 2026: houses sunk into slopes).
    if pads:
        H = _apply_pads(H, X, Z, pads)
    # Steep ground just off the road in farmland and on the moor is bare rock (owner, 17 Nov 2026:
    # "add cliff or rocky faces to any steep sections of land just off road"); rock_faces() puts
    # outcrops on it.
    if rock:
        zone = st["zone"]
        gz_, gx_ = np.gradient(H, HI_RES)
        steep = (np.degrees(np.arctan(np.hypot(gx_, gz_))) > ROCK_GROUND_DEG) & ((zone == rsmod.RURAL) | (zone == rsmod.UPLAND))
        edge = st["road_d0"] - st["road_hw0"]
        steep &= (edge > 3.0) & (edge < 30.0) & (cls != WATER_CLS)
        cls = np.where(steep, ROCK_CLS, cls).astype(cls.dtype)
    # Never let terrain rise into a road: clamp to the road ceiling spread by one texel, so every
    # 2 m triangle touching a road is fully below it (scatter is placed on this final ground).
    C = st["C"]
    if C is not None:
        H = np.minimum(H, minimum_filter(C, size=3, mode="nearest")).astype(np.float32)
    return X, Z, H, cls


def _scatter_for(ctx, i, j, st, H, cls):
    sc = TileScatter(i, j, ctx['seed'], cls, H, st["d_eff"], None, ctx['route'], ctx['osm'], ctx['water'],
                     ctx['treeline'], ctx['style'], st["osm_mapped"], zone=st["zone"], upland_m=ctx['upland_m'],
                     arms=ctx['arm_index'], plan=ctx['plan'], regions=ctx.get('region_grid'),
                     moor_grid=ctx.get('moor_grid'))
    sc.sampler = sc._height  # padded tile covers +-48 m: enough for anything straddling the edge
    sc.streets = ctx.get('streets') or []
    return sc


def _tile_pads(ctx, i, j, _pads=None):
    """Pass 1: groundwork (saved), roadside zones and the houses' level pads."""
    TileScatter.plot_stats = {}
    TileScatter.crossovers = {}
    TileScatter.landmarks = []
    st = _groundwork(ctx, i, j)
    _save_state(ctx, i, j, st)
    _, _, H, cls = _finish_ground(ctx, i, j, st, None, rock=False)
    sc = _scatter_for(ctx, i, j, st, H, cls)
    sc.buildings()
    return {"ij": (i, j), "pads": [(q.tolist(), lvl) for q, lvl in getattr(sc, "pads", [])],
            "idx": st["idx"], "zl": st["zl"], "zr": st["zr"]}


def _tile_ground(ctx, i, j, pads):
    """Pass 2: the tile's height, weight and ceiling files."""
    st = _load_state(ctx, i, j)
    _, _, H, cls = _finish_ground(ctx, i, j, st, pads)
    wa, wb = lcmod.weights(cls, st["d_eff"], ctx['hw_med'], 1.2, sand_bed=ctx['water'].has_sea)
    crop = (slice(PAD, PAD + HI_N), slice(PAD, PAD + HI_N))
    name_ij = f"t_{i}_{j}"
    tiles_dir = ctx['tiles_dir']
    write_zf32(os.path.join(tiles_dir, name_ij + ".zf32"), H[crop])
    if st["C"] is not None:
        write_zf32(os.path.join(tiles_dir, name_ij + "_c.zf32"), st["C"][crop])
    write_png(os.path.join(tiles_dir, name_ij + "_a.png"), wa[crop])
    write_png(os.path.join(tiles_dir, name_ij + "_b.png"), wb[crop])
    return {"ij": (i, j), "hmin": float(H.min()), "hmax": float(H.max())}


def _tile_scatter(ctx, i, j, pads):
    """Pass 3: trees, bushes, rocks, walls, hedges and houses (tiles/t_i_j.inst)."""
    TileScatter.plot_stats = {}
    TileScatter.crossovers = {}
    TileScatter.landmarks = []
    st = _load_state(ctx, i, j)
    _, _, H, cls = _finish_ground(ctx, i, j, st, pads)
    sc = _scatter_for(ctx, i, j, st, H, cls)
    sc.buildings()                # procedural: house plots along the built-up roadside, farmsteads
    sc.roadside()                 # dry-stone walls (rural) and moorland shrubs (upland)
    sc.trees()
    sc.bushes()
    sc.rocks()
    sc.rock_faces()
    sc.boundaries()
    types = _corridor_types(sc.inst.merged(), i * TILE, j * TILE, ctx['route_tree'], ctx['scatter_reach'],
                            clear=ctx['turn_clear'], clear_all=ctx.get('rail_clear', ()))
    counts = {}
    if types:
        counts = write_instances(os.path.join(ctx['tiles_dir'], f"t_{i}_{j}.inst"), types)
    return {"ij": (i, j), "counts": counts, "complex": sc.complex_buildings, "stats": dict(TileScatter.plot_stats),
            "crossovers": {k: list(v) for k, v in TileScatter.crossovers.items()},
            "landmarks": list(TileScatter.landmarks)}


_JOBS = {"pads": _tile_pads, "ground": _tile_ground, "scatter": _tile_scatter}


_CTX = None


def _init_worker(ctx_path):
    global _CTX
    from . import gpx as _gpx
    _gpx.KD_WORKERS = 1          # every core is already a worker process
    low_priority()
    with open(ctx_path, "rb") as f:
        _CTX = pickle.load(f)


def _worker_tile(kind, ij, pads=None):
    t = time.time()
    r = _JOBS[kind](_CTX, ij[0], ij[1], pads)
    if os.environ.get("VELOSCAPE_TILE_TIMES"):
        print(f"TILETIME {ij[0]} {ij[1]} {kind} {time.time() - t:.2f} {os.getpid()} {time.time():.2f}", flush=True)
    return r


def low_priority():
    """Builder processes run below normal priority on Windows: the game's import window (and anything
    else on the PC) stays responsive while a route builds, and the builder still gets every idle cycle."""
    if os.name == "nt":
        try:
            import ctypes
            k = ctypes.windll.kernel32
            k.SetPriorityClass(k.GetCurrentProcess(), 0x00004000)   # BELOW_NORMAL_PRIORITY_CLASS
        except Exception:  # noqa: BLE001
            pass


ROCK_FACE_DEG = 31.0     # crags from here (scatter.CRAG_DEG)
ROCK_GROUND_DEG = 45.0   # bare rock ground only this steep: grass runs up between the crags (owner's photo)
PAD_GROW = 0.8        # m: the level pad reaches this far beyond a house's footprint
PAD_BANK_MIN = 2.0    # m: the bank from the pad back to the natural ground, at least this wide


def _pads_near(pads, i, j, reach=60.0):
    """The pads (route order kept) that can touch tile (i, j)'s padded grid."""
    x0, z0, x1, z1 = i * TILE - reach, j * TILE - reach, (i + 1) * TILE + reach, (j + 1) * TILE + reach
    out = []
    for q, lvl in pads:
        a = np.asarray(q)
        if a[:, 0].max() >= x0 and a[:, 0].min() <= x1 and a[:, 1].max() >= z0 and a[:, 1].min() <= z1:
            out.append((q, lvl))
    return out


def _apply_pads(H, X, Z, pads):
    """Level the ground under each house to its pad level, easing back to the natural ground over a
    bank about 1.4 x as wide as the height it has to make up (2-8 m), as a house built on a slope."""
    H = H.copy()
    x0, z0 = float(X[0, 0]), float(Z[0, 0])
    nz, nx = H.shape
    for q, lvl in pads:
        P = np.asarray(q, np.float64)
        c = P.mean(0)
        reach = PAD_GROW + 8.0
        c0 = max(0, int((P[:, 0].min() - reach - x0) / HI_RES))
        c1 = min(nx, int((P[:, 0].max() + reach - x0) / HI_RES) + 2)
        r0 = max(0, int((P[:, 1].min() - reach - z0) / HI_RES))
        r1 = min(nz, int((P[:, 1].max() + reach - z0) / HI_RES) + 2)
        if c0 >= c1 or r0 >= r1:
            continue
        gx = X[r0:r1, c0:c1]
        gzz = Z[r0:r1, c0:c1]
        d = np.full(gx.shape, -1e9)
        for k in range(len(P)):
            a, b = P[k], P[(k + 1) % len(P)]
            e = b - a
            nrm = np.array([e[1], -e[0]]) / max(np.hypot(*e), 1e-9)
            if np.dot(nrm, (a + b) / 2 - c) < 0:
                nrm = -nrm
            d = np.maximum(d, (gx - a[0]) * nrm[0] + (gzz - a[1]) * nrm[1])
        h = H[r0:r1, c0:c1]
        bank = np.clip(np.abs(h - lvl) * 1.4, PAD_BANK_MIN, 8.0)
        t = np.clip((d - PAD_GROW) / bank, 0.0, 1.0)
        w = 1.0 - t * t * (3.0 - 2.0 * t)
        H[r0:r1, c0:c1] = (h + (lvl - h) * w).astype(H.dtype)
    return H


def _run_tiles(ctx, tiles, report, log, order=None, on_ground=None, on_tile=None):
    """Build every tile in three passes (see _groundwork) on all but one CPU core (owner, 16 Nov 2026: "1
    minute max is the aim"; one at a time this was ~90 s of a Demo Loop build). Each worker loads the
    shared inputs once from a temporary pickle. VELOSCAPE_SERIAL=1, or anything going wrong with the pool,
    builds in line. `order`: the scatter pass's tile order (start of the route first); `on_ground(p1,
    ground)` is called once the ground of every tile is written, `on_tile(ij)` as each tile's scatter is.
    `report(pass, done, n, elapsed)`. Returns (pass 1, ground, scatter results), each in `tiles` order."""
    t0 = time.time()
    n = len(tiles)
    order = order or list(tiles)
    workers = min(max(1, (os.cpu_count() or 2) - 1), n)

    def pads_of(p1):
        pads = []
        for r in p1:
            pads.extend(r["pads"])
        log(f"  House pads: {len(pads)} level pads from the first pass ({time.time() - t0:.1f} s)")
        return pads

    def by_tile(rs):
        return sorted(rs, key=lambda r: tiles.index(r["ij"]))
    if workers > 1 and not os.environ.get("VELOSCAPE_SERIAL"):
        import concurrent.futures as cf
        import tempfile
        path = None
        try:
            fd, path = tempfile.mkstemp(suffix=".pkl", prefix="veloscape_tiles_")
            with os.fdopen(fd, "wb") as f:
                pickle.dump(ctx, f, protocol=pickle.HIGHEST_PROTOCOL)
            with cf.ProcessPoolExecutor(max_workers=workers, initializer=_init_worker, initargs=(path,)) as ex:
                p1 = []
                for r in ex.map(_worker_tile, ["pads"] * n, tiles):
                    p1.append(r)
                    report("pads", len(p1), n, time.time() - t0)
                pads = pads_of(p1)
                near = {ij: _pads_near(pads, ij[0], ij[1]) for ij in tiles}
                ground = []
                for r in ex.map(_worker_tile, ["ground"] * n, tiles, [near[ij] for ij in tiles]):
                    ground.append(r)
                    report("ground", len(ground), n, time.time() - t0)
                futs = [ex.submit(_worker_tile, "scatter", ij, near[ij]) for ij in order]
                if on_ground:
                    on_ground(p1, ground)
                out = []
                for f in cf.as_completed(futs):
                    out.append(f.result())
                    if on_tile:
                        on_tile(out[-1]["ij"])
                    report("scatter", len(out), n, time.time() - t0)
            log(f"  Tiles: {n} on {workers} processes in {time.time() - t0:.1f} s")
            return p1, ground, by_tile(out)
        except Exception as e:  # noqa: BLE001
            log(f"  Parallel tile build failed ({type(e).__name__}: {e}); building one at a time")
        finally:
            if path and os.path.exists(path):
                os.remove(path)
    p1 = []
    for ij in tiles:
        p1.append(_tile_pads(ctx, ij[0], ij[1]))
        report("pads", len(p1), n, time.time() - t0)
    pads = pads_of(p1)
    near = {ij: _pads_near(pads, ij[0], ij[1]) for ij in tiles}
    ground = []
    for ij in tiles:
        ground.append(_tile_ground(ctx, ij[0], ij[1], near[ij]))
        report("ground", len(ground), n, time.time() - t0)
    if on_ground:
        on_ground(p1, ground)
    out = []
    for ij in order:
        out.append(_tile_scatter(ctx, ij[0], ij[1], near[ij]))
        if on_tile:
            on_tile(ij)
        report("scatter", len(out), n, time.time() - t0)
    log(f"  Tiles: {n} in line in {time.time() - t0:.1f} s")
    return p1, ground, by_tile(out)


RURAL_BRIDGE_CLEAR = 20.0   # m either side of a bridge kept as before (abutments, parapets)
RURAL_BRIDGE_EASE = 10.0    # m over which the country bank eases in past that
RURAL_FOOT = {1: ("wall", 0.8), 2: ("fence", 0.07), 3: ("hedge", 1.9), 4: ("wire", 0.07)}   # plan.kind code: (OFF key, depth m)
RURAL_FOOT_PAD = 0.5        # m of level ground past a boundary's far face


def _rural_weight(route, plan, bridges, log=None):
    """2 x route samples, 0..1: how far each side of the road is open country, where the ground follows
    the hillside right from the edge (terrain.compose_heights, ceiling.RoadCeiling). 0 wherever
    plan.shelf keeps level ground (villages, towns, village-edge houses, footways; 1 - shelf / 2, so it
    eases out where the shelf does) and near bridges; junction boxes, roundabouts and side roads level
    their own ground afterwards. Owner, 30 Nov 2026: "in urban and suburban i dont mind ... flat for
    houses, but when in countryside, if the road drops off or up steep after road, then dont try and
    render a flat section"."""
    shelf = getattr(plan, "shelf", None)
    rw = np.ones((2, route.n)) if shelf is None else np.clip(1.0 - np.asarray(shelf) / 2.0, 0.0, 1.0)
    s = np.arange(route.n) * SPACING
    fb = np.ones(route.n)
    for b in bridges or ():
        gap = np.maximum(float(b["s0"]) - s, s - float(b["s1"])) - RURAL_BRIDGE_CLEAR
        fb = np.minimum(fb, np.clip(gap / RURAL_BRIDGE_EASE, 0.0, 1.0))
    rw = rw * fb[None, :]
    # Footing: where the plan puts a roadside wall / hedge / fence on a side, the ground stays level with the road
    # to just past its far face (OFF + half its depth + RURAL_FOOT_PAD) before a FALLING bank starts, as on the real
    # Horseshoe Pass (owner, 30 Nov 2026: "Fix walls first": on the falling side they stood down the slope, out
    # of view). Rising sides ignore it (terrain.compose_heights). Eased along the road over ~8 m.
    foot = np.zeros((2, route.n))
    kinds = getattr(plan, "kind", None)
    if kinds is not None:
        for code, (name, depth) in RURAL_FOOT.items():
            foot = np.where(np.asarray(kinds) == code, jmod.OFF[name] + 0.5 * depth + RURAL_FOOT_PAD, foot)
        foot = np.stack([gaussian_filter1d(maximum_filter1d(f, 5, mode="nearest"), 2.0, mode="nearest") for f in foot])
        foot *= (rw > 0.0)
    if log is not None:
        full = int((rw >= 0.999).sum())
        part = int(((rw > 0.0) & (rw < 0.999)).sum())
        log(f"  Country roadsides (bank from the edge): {full} of {2 * route.n} side samples, {part} easing,"
            f" {2 * route.n - full - part} kept level (towns / footways / bridges);"
            f" {int((foot > 0.5).sum())} with a level footing for a wall / hedge / fence if the ground falls")
    return rw, foot


def _climb_record(route, climb: dict, ctrack) -> dict:
    """Where the climb is on the route (after the generated lead-in): its first point and its summit
    (climb["summit"] [lat, lon] when given, else the GPX's last point), measured along the route."""
    def nearest_s(lat, lon, after):
        x, z = route.proj.to_local(np.array([lat]), np.array([lon]))
        d = np.hypot(route.x - float(x[0]), route.z - float(z[0]))
        s_all = np.arange(route.n) * SPACING
        d = np.where(s_all >= after, d, 1e12)
        return float(s_all[int(np.argmin(d))])
    start_s = nearest_s(float(ctrack.lat[0]), float(ctrack.lon[0]), float(climb.get("lead_in_m", 0.0)) * 0.5)
    summit = climb.get("summit") or [float(ctrack.lat[-1]), float(ctrack.lon[-1])]
    end_s = nearest_s(float(summit[0]), float(summit[1]), start_s + 50.0)
    i0, i1 = int(round(start_s / SPACING)), int(round(end_s / SPACING))
    gain = float(route.y[i1] - route.y[i0])
    seg = route.y[i0:i1 + 1]
    dy = np.diff(seg)
    g = route.grade[i0:i1 + 1] if hasattr(route, "grade") else np.zeros(1)
    rec = {k: climb[k] for k in ("id", "n", "name", "region", "area", "side") if k in climb}
    rec.update({"start_s": round(start_s, 1), "end_s": round(end_s, 1), "lead_in_m": round(start_s, 1),
                "length_m": round(end_s - start_s, 1), "gain_m": round(gain, 1),
                "climbed_m": round(float(dy[dy > 0].sum()), 1),
                "avg_pct": round(100.0 * gain / max(end_s - start_s, 1.0), 1),
                "max_pct": round(100.0 * float(np.max(g)) if len(g) else 0.0, 1)})
    return rec


def _roundabout_manifest(route) -> list:
    rings = {}
    for p in getattr(route, "rb_passes", None) or ():
        g = rings.setdefault(p["ring"], {"x": round(float(p["x"]), 2), "z": round(float(p["z"]), 2),
                                         "r": round(float(p["r"]), 2), "passes": []})
        g["passes"].append([round(float(p[k]), 1) for k in ("s0", "s1", "a", "b")])
    return sorted(rings.values(), key=lambda g: g["passes"][0][0])


def build_world(gpx_path: str, out_root: str, *, offline=False, dem_zoom=13, corridor=400.0, margin=1500.0,
                road_half_width=3.0, name: str | None = None, upland_m: float | None = None, log=print,
                progress_cb=None, scatter_reach: float = 220.0, climb: dict | None = None,
                journey: dict | None = None, region: str | None = None) -> str:
    """climb: one of the UK top-100 climbs (climbs/uk_top100.json entry + "lead_in_m"): a generated
    winding lead-in is put before the GPX (leadin.py), the route is one way (kind "climb", ends at the
    summit) and world.json gets a "climb" record (where it starts and ends, its name and region).

    journey: one section of a long one-way route (build_journey.py): {"route": the section's Route (cut
    from the whole journey's, in the journey's shared plane shifted by a whole number of tiles, heights
    already set), "slug": folder name under out_root, "meta": world.json "journey" record}. Its heights
    are kept (the elevation map only shapes the terrain, never shifted), so every section has exactly the
    same road where they overlap.

    British worlds (backlog V-011, docs/british_regions.md): a route whose middle is in Britain takes its moor line,
    walls, hedges, ditches, stock, woods and house finishes from the region table (regions.py). upland_m: one moor
    line for the whole world instead of the regions' (None: the regions', or 300 m outside Britain). region: build
    as this region of the table everywhere (default: the VELOSCAPE_REGION environment variable); "none" builds a
    British route the old way (to compare with worlds built before the regions)."""
    t_start = time.time()
    prog = Progress(progress_cb)
    p = prog.stage("route")
    p(0, "Reading GPX")
    track = parse_gpx(gpx_path) if journey is None else None
    climb_track = None
    if journey is not None:
        route = journey["route"]
    elif climb is not None:
        import hashlib
        from .leadin import make_leadin
        climb_track = track
        lseed = int.from_bytes(hashlib.sha1(str(climb.get("id", track.name)).encode()).digest()[:4], "little")
        p(0.3, "Generating the lead-in")
        track, _lead_len = make_leadin(track, float(climb.get("lead_in_m", 15000.0)), lseed, log=log, offline=offline)
        route = Route.from_track(track, kind="climb")
    else:
        route = Route.from_track(track)
    if name:
        route.name = name
    if track is not None:
        log(f"Route '{route.name}': {route.length / 1000:.1f} km, {len(track.lat)} GPX points"
            f"{'' if track.has_elevation else ' (no elevation in file)'}")
    else:
        log(f"Journey section '{route.name}': {route.length / 1000:.1f} km, plane offset "
            f"({route.proj.ox:.0f}, {route.proj.oz:.0f}) m")
    proj = route.proj
    bounds = (route.x.min(), route.z.min(), route.x.max(), route.z.max())
    grid = WorldGrid(bounds, margin)
    ex = grid.extent
    # ---- British regions (regions.py) ----------------------------------------
    t_reg = time.perf_counter()
    if region is None:
        region = os.environ.get("VELOSCAPE_REGION", "").strip() or None
    upland_given = upland_m is not None
    upland_m = float(upland_m) if upland_given else rsmod.UPLAND_M
    region_table = region_grid = None
    if region != "none":
        region_table = regmod.load()
        clat, clon = proj.to_latlon(np.array([(bounds[0] + bounds[2]) / 2.0]), np.array([(bounds[1] + bounds[3]) / 2.0]))
        if region or bool(region_table.in_britain(clat, clon)[0]):
            region_grid = regmod.RegionGrid.for_world(region_table, proj, grid, region)
        else:
            region_table = None
    t_reg = time.perf_counter() - t_reg
    lat_a, lon_a = proj.to_latlon(np.array([ex[0], ex[2]]), np.array([ex[1], ex[3]]))
    lat_min, lat_max = float(lat_a.min()), float(lat_a.max())
    lon_min, lon_max = float(lon_a.min()), float(lon_a.max())
    p(1, "Route processed")

    # ---- Elevation ----------------------------------------------------------
    src = None
    pdem = prog.stage("dem")
    if not offline:
        try:
            pdem(0, "Downloading elevation (AWS Terrain Tiles)")
            dem = fetch_dem(lat_min, lat_max, lon_min, lon_max, zoom=dem_zoom, progress=pdem)
            src = DemSource(dem, proj)
            log("Elevation: AWS Terrain Tiles (SRTM / national DEMs)")
        except Exception as e:  # noqa: BLE001
            log(f"WARNING: elevation download failed ({e}); using procedural terrain")
    if journey is not None and src is None:
        raise RuntimeError("a journey section needs the elevation map (no procedural terrain: the sections "
                           "would not meet)")
    if src is not None:
        dem_route = gaussian_filter1d(src.raw(route.x, route.z), 25, mode="nearest")
        if journey is not None:
            src.offset = 0.0
            d = route.y - dem_route
            log(f"  Journey: road heights from the journey's profile (vs this section's map: mean {float(d.mean()):+.2f} m, "
                f"max {float(np.abs(d).max()):.2f} m)")
        elif route.kind == "climb" and climb_track is not None:
            # A climb keeps its own heights: the generated lead-in's are eased to a gentle gradient on
            # purpose (they differ from the raw terrain, which the builder banks up / cuts to the road),
            # and the climb's come from the same DEM. The terrain is lined up on the climb part only.
            cx0, cz0 = route.proj.to_local(np.array([climb_track.lat[0]]), np.array([climb_track.lon[0]]))
            dd = np.hypot(route.x - float(cx0[0]), route.z - float(cz0[0]))
            dd[: route.n // 4] = 1e12
            i0 = int(np.argmin(dd))
            src.offset = float(np.median(route.y[i0:] - dem_route[i0:]))
            log(f"  Climb: road heights kept (lead-in eased), terrain shifted {src.offset:+.1f} m")
        elif route.has_real_elevation:
            diff = route.y - dem_route
            offset = float(np.median(diff))
            rms = float(np.sqrt(np.mean((diff - offset) ** 2)))
            if rms < 15:
                src.offset = offset
                # GPS heights drift a few metres along a ride: with one shift for the whole route the road sat 2-5 m
                # under the map's ground in places and the terrain was cut down to it, a trough on flat land (owner,
                # 10 Dec 2026: "the road looked to be a trough even tho I know it's flat in real life"; Demo Loop km
                # 9.15-9.54, New file 1 km 11.95-12.29). Keep the GPX's short ups and downs, but pull it back to the
                # map's ground over DRIFT_SIGMA samples.
                corr = gaussian_filter1d(dem_route + offset - route.y, DRIFT_SIGMA, mode="nearest")
                route.set_elevation(route.y + corr)
                left = route.y - dem_route - offset
                log(f"  Using GPX elevation (terrain shifted {offset:+.1f} m, residual RMS {rms:.1f} m; drift taken out: "
                    f"up to {float(np.abs(corr).max()):.1f} m, now RMS {float(np.sqrt(np.mean(left ** 2))):.1f} m)")
            else:
                route.set_elevation(dem_route)
                log(f"  GPX elevation disagrees with terrain (RMS {rms:.0f} m) - using DEM elevation for the road")
        else:
            route.set_elevation(dem_route)
            log("  Road elevation taken from DEM")
    else:
        src = ProceduralSource(route, route.seed, ex)
    pdem(1, "Elevation ready")

    # ---- OpenStreetMap ----------------------------------------------------------
    osm = OsmData()
    posm = prog.stage("osm")
    lc_pad = min(3000.0, margin + 500.0)   # land cover only as far out as the world goes
    lc_local = (bounds[0] - lc_pad, bounds[1] - lc_pad, bounds[2] + lc_pad, bounds[3] + lc_pad)
    if not offline:
        try:
            la, lo = proj.to_latlon(np.array([lc_local[0], lc_local[2]]), np.array([lc_local[1], lc_local[3]]))
            lc_bbox = (float(la.min()), float(lo.min()), float(la.max()), float(lo.max()))
            # The county's map file, downloaded and indexed once, answers the map queries locally
            # (osm_local.py); only when no region file covers the route are the servers asked.
            from . import osm_local
            posm(0, "Loading the map")
            cells = _corridor_cells(route)
            need = (min([lc_bbox[0]] + [c[0] for c in cells]), min([lc_bbox[1]] + [c[1] for c in cells]),
                    max([lc_bbox[2]] + [c[2] for c in cells]), max([lc_bbox[3]] + [c[3] for c in cells]))
            if osm_local.activate(need, log=log, progress=lambda f, m: posm(0.0, m)):
                log("  OSM: from the local map region file")
            else:
                posm(0, "Downloading OpenStreetMap features")
            osm = fetch_osm(proj, lc_bbox, _corridor_cells(route), log=log, progress=posm)
        except Exception as e:  # noqa: BLE001
            log(f"WARNING: OpenStreetMap download failed ({e}); using procedural land cover")
            osm = OsmData()
    # Turns at mapped junctions become proper junction corners (before anything is measured along it).
    rbs = jmod.roundabouts(route, osm, log=log) if osm.available else []
    corners = jmod.square_junction_corners(route, osm, log=log) if osm.available else []
    apply_highway_attributes(route, osm, road_half_width, log=log)
    route.dress_turnarounds()
    route.find_duplicates()
    # The sea (coast.py, 9 Dec 2026, for the Coast to Coast's two ends): the coastline crossing the land-cover box
    # becomes WATER areas at a level of their own, before the land cover and the water features are made from them.
    if osm.available:
        try:
            from .coast import add_sea
            add_sea(osm, proj, lc_local, ex, src.raw, route, log=log)
        except Exception as e:  # noqa: BLE001
            log(f"WARNING: the sea could not be worked out ({type(e).__name__}: {e}); built without it")
    posm(1, "Map data ready")

    seed = route.seed
    pox, poz = proj.ox, proj.oz          # journeys: noise drawn in the shared plane (noise.py); 0 otherwise
    noise = Noise(seed, pox, poz)
    lc_noise = Noise(seed ^ 0x77, pox, poz)
    treeline = lcmod.treeline_for_latitude(proj.lat0)
    style = _region_style(proj.lat0, proj.lon0, float(route.y.mean()), seed)
    plan_regions = None
    if region_grid is not None:
        t0 = time.perf_counter()
        ridx = region_grid.region_at(route.x, route.z)
        moor_line = (np.full(route.n, upland_m) if upland_given
                     else region_grid.rule("moor_line", route.x, route.z).astype(np.float64))
        dom = regmod.dominant(ridx)
        if dom >= 0:
            style = regmod.legacy_style(region_table, dom)      # the old world-wide finish, for old readers
        plan_regions = {"idx": ridx, "table": region_table, "grid": region_grid, "moor_line": moor_line}
        t_reg += time.perf_counter() - t0
        names = [region_table.regions[int(r)]["id"] for r in np.unique(ridx) if r >= 0]
        log(f"Regions: {', '.join(names) or 'none'}" + (f" (all '{region}', from --region / VELOSCAPE_REGION)"
                                                       if region_grid.override else "")
            + (f"; moor line {upland_m:.0f} m everywhere (--upland)" if upland_given else
               f"; moor line {float(moor_line.min()):.0f}-{float(moor_line.max()):.0f} m along the route"))
    water = WaterFeatures(osm, src.raw, ex, log=log, route=route)
    raster = LandcoverRasteriser(osm)
    # Roadside plan (plan.py): boundaries, woods and field gates chosen from the terrain, not the map
    # (only WHERE the towns are comes from OSM buildings, or housing land where the map hasn't drawn the
    # houses: the houses themselves are made up, see houses.py). Side roads are the map's
    # (junctions.all_arms); farm tracks are made up.
    osm_buildings = osm.buildings if osm.available else []
    plan = RoadsidePlan(route, seed, style, upland_m, osm_buildings, log=log, cover=raster, water=water,
                        regions=plan_regions)
    if plan_regions is not None:
        plan.upland_m = upland_m = float(np.median(plan_regions["moor_line"]))   # one number for old readers
    # Level ground for the towns first (the side roads follow it); again below with the village-edge plots.
    plan.set_shelf(src.raw, jmod.OFF, quiet=True)
    arms = jmod.all_arms(route, plan, src.raw, osm, water=water, bridges=water.bridges, seed=seed, log=log)
    signals = jmod.signal_sites(route, osm) if osm.available else []
    rail_br = railmod.rail_bridges(route, osm, log=log, water=water) if osm.available else []
    # Big road / railway bridges over water near the route (river_bridges.py, 10 Dec 2026: Sunderland's Wear bridges)
    river_br = []
    if osm.available:
        try:
            from . import river_bridges as rbmod
            river_br, covered = rbmod.find(osm, water, route, cKDTree(np.column_stack([route.x, route.z])), src.raw, log=log)
            n0 = len(rail_br)
            rail_br = rbmod.drop_covered(rail_br, covered)
            if len(rail_br) < n0:
                log(f"  {n0 - len(rail_br)} railway bridge(s) over the route drawn as part of a river bridge instead")
        except Exception as e:  # noqa: BLE001
            log(f"WARNING: river bridges could not be worked out ({type(e).__name__}: {e}); built without them")
    log(f"  Traffic signals on the route: {len(signals)} sites")
    # Square junction boxes where the route turns at a mapped junction or meets signals (they also
    # tighten the kerbs of the side roads they take in).
    boxes = jmod.junction_boxes(route, arms, corners, signals, log=log, osm=osm, raw_height=src.raw, plan=plan)
    jmod.bridge_arms(arms, water, route, log=log)     # side roads over water: level decks, water kept
    plan.place_gates(arms, water.bridges)
    # Ground kept level with the road for the house plots (villages, towns, village-edge houses).
    plan.set_shelf(src.raw, jmod.OFF)
    # Open country (no shelf, away from bridges): the ground follows the hillside from the road edge.
    rural, footing = _rural_weight(route, plan, water.bridges, log)
    # Turning loops and roundabouts as discs (ring + 1 m): level ground, the road ceiling and nothing
    # standing on them over the WHOLE ring, also the part of a roundabout the route does not use.
    discs = [{"x": cx, "z": cz, "r": cr + chw + 1.0, "y": cy} for cx, cz, cr, cy, chw in route.turn_circles()]
    arm_index = jmod.ArmIndex(arms, boxes + discs) if arms else None
    # Highest the terrain may be under any road (see ceiling.py): keeps roads clear at every LOD.
    # (Testing: VELOSCAPE_NO_ROAD_CEILING=1 builds the old way, for before/after comparisons.)
    road_ceiling = None if os.environ.get("VELOSCAPE_NO_ROAD_CEILING") else clmod.RoadCeiling(route, arms, boxes + discs, rural=rural)

    if journey is not None:
        slug = journey["slug"]
    else:
        slug = slugify(route.name) if climb is None else "climb-" + slugify(str(climb.get("id", route.name)))
    out = ensure_dir(os.path.join(out_root, slug))
    tiles_dir = ensure_dir(os.path.join(out, "tiles"))
    for f in os.listdir(tiles_dir):
        os.remove(os.path.join(tiles_dir, f))

    # ---- Base map (wide, low resolution) ----------------------------------------------
    pb = prog.stage("base")
    pb(0, "Building wide terrain")
    BX, BZ = grid.base_coords()
    Traw = src.raw(BX, BZ)
    cls = raster.rasterise(grid.origin_x, grid.origin_z, BASE_RES, grid.base_nx, grid.base_nz)
    town_ctx = (lcmod.town_context(cls, BASE_RES), grid.origin_x, grid.origin_z, BASE_RES)   # towns' unmapped gaps
    cover = osm.available & (BX > lc_local[0]) & (BX < lc_local[2]) & (BZ > lc_local[1]) & (BZ < lc_local[3])
    base_H, base_d = compose_heights(BX, BZ, src, route, BASE_RES, water=water, T=Traw, shelf=plan.shelf,
                                    rural=rural, footing=footing)
    cls = lcmod.fill_unset(cls, BX, BZ, base_H, lcmod.slope_degrees(base_H, BASE_RES), lc_noise, treeline, cover,
                           road_d=base_d, town=lcmod.town_at(town_ctx, BX, BZ), regions=region_grid,
                           moor_m=upland_m if upland_given else None)
    hw_med = float(np.median(route.half_width))
    bwa, bwb = lcmod.weights(cls, base_d, hw_med, 0.7, sand_bed=water.has_sea)
    if road_ceiling is not None:
        base_C = road_ceiling.grid(BX, BZ, BASE_RES, k=160)
        base_H = np.minimum(base_H, minimum_filter(base_C, size=3, mode="nearest")).astype(np.float32)
        write_zf32(os.path.join(out, "base_c.zf32"), base_C)
    write_zf32(os.path.join(out, "base_h.zf32"), base_H)
    write_png(os.path.join(out, "base_wa.png"), bwa)
    write_png(os.path.join(out, "base_wb.png"), bwb)
    pb(1, "Wide terrain ready")

    # ---- Detailed corridor tiles -------------------------------------------------------
    tiles = grid.corridor_tiles(route, corridor)
    route_tree = cKDTree(np.column_stack([route.x, route.z]))   # for the scatter corridor
    # Built-up side streets carry on into the town (junctions.STREET_LEN): their houses need detailed ground
    # and must not be cut off by the scatter reach.
    # Churches and pubs (houses.plan_landmarks): their sites first, then the route's house plots round them, then
    # the side streets (a village with no room on the road may have its church or pub up one of them).
    if plan is not None:
        hs.plan_landmarks(route, plan, seed, arms=arms, boxes=boxes, bridges=water.bridges, water=water, log=log)
        for sd in (-1, 1):
            hs.frontage_plots(route, plan, seed, sd)
    streets = hs.streets_for(arms, plan, seed) if arms else []
    if plan is not None and streets and getattr(plan, "_landmarks", None) is not None:
        up = hs.landmark_summary(plan._landmarks, street=True)
        if not up.startswith("0 churches, 0 pubs"):
            log("  Landmarks planned up side streets: " + up)
    if plan is not None:
        hs.finish_landmarks(plan)
    # Settlements and their house palettes (regions.py, S2): from the built-up runs, the side streets and the
    # map's buildings; every grid cell near one takes its palette.
    if region_grid is not None:
        t0 = time.perf_counter()
        setl = regmod.find_settlements(route, plan, region_grid, streets, osm_buildings, town_ctx)
        for s_ in setl:
            regmod.palette(region_table, region_grid, s_)
        region_grid.set_settlements(setl)
        t_reg += time.perf_counter() - t0
        log(f"  Settlements: {len(setl)}" + (" (" + "; ".join(
            f"{s_['size']} at km {s_['s0'] / 1000.0:.1f} in {region_table.regions[int(s_['region'])]['id']}: "
            f"{regmod.FINISHES[int(s_['main'])]} houses, some {regmod.FINISHES[int(s_['second'])]}, {s_['stone']} stone"
            for s_ in setl) + ")" if setl else "") + f"; the regions took {t_reg:.2f} s")
    street_tree = None
    scatter_tree = route_tree
    if streets:
        SP = np.vstack([np.column_stack([sr.x, sr.z])[: int(sr.town_len / SPACING) + 1] for sr, _, _ in streets])
        street_tree = cKDTree(SP)
        scatter_tree = cKDTree(np.vstack([np.column_stack([route.x, route.z]), SP]))
        have = set(map(tuple, tiles))
        for px, pz in SP[::5]:
            for dx in (-80.0, 0.0, 80.0):
                for dz in (-80.0, 0.0, 80.0):
                    ij = (int(math.floor((px + dx) / TILE)), int(math.floor((pz + dz) / TILE)))
                    if grid.i0 <= ij[0] <= grid.i1 and grid.j0 <= ij[1] <= grid.j1 and ij not in have:
                        have.add(ij)
                        tiles.append(ij)
        log(f"  Side streets: {len(streets)} built-up, {sum(sr.town_len for sr, _, _ in streets) / 1000.0:.1f} km, "
            f"{sum(len(hs.frontage_plots(sr, sp, sd, -1)) + len(hs.frontage_plots(sr, sp, sd, 1)) for sr, sp, sd in streets)} "
            f"plots planned")
    log(f"Terrain: {grid.ntx}x{grid.ntz} tiles of {TILE:.0f} m, {len(tiles)} detailed corridor tiles")
    pt = prog.stage("tiles")
    counts_total: dict[str, int] = {}
    TileScatter.plot_stats = {}
    TileScatter.crossovers = {}
    TileScatter.landmarks = []
    complex_buildings = {}
    hmin, hmax = float(base_H.min()), float(base_H.max())
    b_centroids = np.array([b.pts.mean(0) for b in osm_buildings]) if osm_buildings else np.zeros((0, 2))
    zone_noise = Noise(seed ^ 0x2017, pox, poz)
    zone_left = np.zeros(route.n, np.uint8)
    zone_right = np.zeros(route.n, np.uint8)
    import shutil
    import tempfile
    state_dir = tempfile.mkdtemp(prefix="veloscape_ground_")
    ctx = {"grid": grid, "raster": raster, "src": src, "route": route, "lc_noise": lc_noise, "treeline": treeline,
           "town_ctx": town_ctx,
           "osm": osm, "osm_buildings": osm_buildings, "b_centroids": b_centroids, "zone_noise": zone_noise,
           "upland_m": upland_m, "plan": plan, "noise": noise, "water": water, "arm_index": arm_index,
           "hw_med": hw_med, "road_ceiling": road_ceiling, "tiles_dir": tiles_dir, "seed": seed, "style": style,
           "route_tree": scatter_tree, "scatter_reach": scatter_reach, "state_dir": state_dir,
           "street_tree": street_tree, "streets": streets,
           "turn_clear": [(cx, cz, cr + chw + 2.5) for cx, cz, cr, _cy, chw in route.turn_circles()],
           "rail_clear": railmod.clear_circles(rail_br), "rural": rural, "footing": footing,
           # British worlds (None otherwise): the regions, and the grid whose moor line the roadside zones follow
           # (None when --upland set one height)
           "region_grid": region_grid, "region_table": region_table,
           "moor_grid": region_grid if not upland_given else None}
    # The house plots are worked out once here, not again in every worker.
    if plan is not None:
        for sd in (-1, 1):
            hs.frontage_plots(route, plan, seed, sd)
    s_arr = np.arange(route.n) * SPACING
    stats = route.stats()
    climb_record = _climb_record(route, climb, climb_track) if climb is not None else None

    # Piers and lighthouses (piers.py, 10 Dec 2026: Roker Pier at the Coast to Coast's finish); worlds with the sea only
    piers, lighthouses = [], []
    if water.has_sea:
        try:
            from . import piers as piermod
            piers, lighthouses = piermod.find(osm, water, route_tree, src.raw, log=log)
        except Exception as e:  # noqa: BLE001
            log(f"WARNING: piers could not be worked out ({type(e).__name__}: {e}); built without them")

    def manifest_of(counts, crossovers):
        m = {
            "format": FORMAT_VERSION,
            "name": route.name,
            "slug": slug,
            "created": _dt.datetime.now().isoformat(timespec="seconds"),
            "gpx": os.path.basename(gpx_path),
            "seed": seed,
            # lat / lon of this world's (0, 0); "projection" = the plane it is drawn on (gpx.Projection: a journey's
            # sections share one plane, each shifted by ox / oz).
            "origin": dict(zip(("lat", "lon"), map(float, proj.to_latlon(0.0, 0.0)))),
            "projection": proj.manifest(),
            "style": style,
            "sources": {"elevation": "AWS Terrain Tiles" if src.kind == "dem" else "procedural",
                        "osm": bool(osm.available)},
            "route": {
                "file": "route.zf32", "count": int(route.n), "stride": 8, "spacing": SPACING,
                "has_real_elevation": bool(route.has_real_elevation), **stats,
                "climbs": [{"start": c.start, "end": c.end, "gain": c.gain, "avg_grade": c.avg_grade,
                            "max_grade": c.max_grade, "category": c.category} for c in route.climbs],
            },
            "terrain": {
                "tile_size": TILE, "hi_res": HI_RES, "hi_n": HI_N, "base_res": BASE_RES,
                "origin_x": grid.origin_x, "origin_z": grid.origin_z, "base_nx": grid.base_nx, "base_nz": grid.base_nz,
                "i0": grid.i0, "i1": grid.i1, "j0": grid.j0, "j1": grid.j1,
                "tiles": [[i, j] for i, j in tiles], "treeline": treeline, "snowline": treeline + 900,
                "height_min": hmin, "height_max": hmax,
                "corridor": corridor, "margin": margin, "scatter_reach": scatter_reach,
                # the sea's level (worlds with the sea): terrain.gdshader paints the water bed as sand near it
                **({"sea_level": round(float(water.sea_level), 2)} if water.has_sea else {}),
            },
            "scatter": counts,
            "roadside": {
                "upland_m": upland_m,
                "zones": rsmod.ZONE_NAMES,
                "probe": rsmod.PROBE,
                "left": rsmod.runs(zone_left, SPACING),
                "right": rsmod.runs(zone_right, SPACING),
                # Plan settings (plan.py SETTING_NAMES) per side, and one-sided footways at village edges.
                "settings_names": plan_names,
                "settings_left": plan.settings_runs(0),
                "settings_right": plan.settings_runs(1),
                # Grass verge between kerb and footway in towns ([[s, width m], ...] per side).
                "verge_left": plan.verge_runs(0),
                "verge_right": plan.verge_runs(1),
                "footways": plan.footways,
                # Where the houses' drives meet the road ([[s0, s1], ...] per side): dropped kerbs.
                "crossovers_left": sorted(set(crossovers.get(-1, []))),
                "crossovers_right": sorted(set(crossovers.get(1, []))),
                # What grazes the fields behind each side's boundary ([[s0, s1, code]]: 0 no stock / crops,
                # 1 sheep, 2 cattle; plan.py pasture).
                "pasture_left": [[a, b_, int(v)] for v, a, b_ in regmod.value_runs(plan.pasture[0], s_arr)],
                "pasture_right": [[a, b_, int(v)] for v, a, b_ in regmod.value_runs(plan.pasture[1], s_arr)],
            },
            "junctions": j_meta,
            # Traffic signals from the map ([{s, nodes}]; present = the game uses these, not its guesses)
            # and the turns at mapped junctions that were redrawn as junction corners ([{s, x, z, turn}]).
            **({"traffic_signals": signals} if osm.available else {}),
            "junction_corners": [{k: v for k, v in c.items() if k not in ("din", "dout")} for c in corners],
            "junction_boxes": boxes,
            "road_ranks": rsmod.runs(np.rint(getattr(route, "road_rank", np.full(route.n, 4.0))).astype(int), SPACING),
            # Roundabouts the route goes round ([{x, z, r, passes: [[s0, s1, a, b], ...]}]): s0..s1 = on
            # the ring, a..b = the whole stretch redrawn into and out of it (where the lanes part).
            "roundabouts": _roundabout_manifest(route),
            "bridges": water.bridges,
            "rail_bridges": rail_br,
            **({"river_bridges": river_br} if river_br else {}),
            **({"piers": piers, "lighthouses": lighthouses} if water.has_sea else {}),
            # Churches and pubs the builder put on plots among the houses ([{s, side, x, z, street, model}]; s =
            # route distance, of the junction for one up a side street). Present = the game places no churches of
            # its own (game_hd2d furniture.gd), even when the list is empty.
            "landmarks": {k: sorted([{kk: vv for kk, vv in r.items() if kk not in ("kind", "built")}
                                     for r in TileScatter.landmarks if r["kind"] == k and r["built"]],
                                    key=lambda r: r["s"]) for k in hs.LANDMARKS},
        }
        if climb is not None:
            m["climb"] = climb_record
        if journey is not None:
            m["journey"] = dict(journey.get("meta") or {})
        if region_grid is not None:
            m["regions"] = region_grid.manifest(s_arr, plan_regions["idx"])
        return m

    j_meta = None

    def on_ground(p1, ground):
        """Every tile's ground is written: the route-wide files, while the workers add the scenery."""
        nonlocal hmin, hmax, j_meta
        for r in p1:
            zone_left[r["idx"]] = r["zl"]
            zone_right[r["idx"]] = r["zr"]
        for r in ground:
            hmin, hmax = min(hmin, r["hmin"]), max(hmax, r["hmax"])
        route_arr = np.column_stack([route.x, route.y, route.z, route.grade, route.half_width, route.surface,
                                     route.repeat, s_arr]).astype(np.float32)   # repeat = a second pass (no new ribbon)
        write_zf32(os.path.join(out, "route.zf32"), route_arr)
        write_json(os.path.join(out, "water.json"), water.export(route_tree, corridor + 200.0))
        write_json(os.path.join(out, "buildings.json"), {})
        j_data, j_meta = jmod.export(arms, route)
        write_zf32(os.path.join(out, "junctions.zf32"), j_data)
        # Telegraph poles, town-edge signs and fingerposts (furniture.json + signs/*.png).
        places = []
        if not offline:
            try:
                places = fmod.fetch_places(proj, route, log=log)
            except Exception as e:  # noqa: BLE001
                log(f"WARNING: place names unavailable ({e}); no village signs or fingerposts")
        fmod.build_furniture(route, zone_left, zone_right, arms, arm_index, places, osm, out, seed, log=log,
                             bridges=water.bridges, plan=plan)
        railmod.draw_signs(rail_br, out)

    def report(kind, k, n, el):
        w0, w1 = {"pads": (0.0, 0.45), "ground": (0.45, 0.55), "scatter": (0.55, 1.0)}[kind]
        msg = {"pads": "Shaping the ground", "ground": "Writing the ground", "scatter": "Adding scenery"}[kind]
        if k % 2 == 0 or k == n:
            pt(w0 + (w1 - w0) * k / n, f"{msg} {k}/{n}")

    # Scenery from the start of the route outwards (it no longer matters much: kept so the tiles round
    # the start are written first): a tile's place is the first route sample inside it, else near it.
    def first_visit(ij):
        x0, z0 = ij[0] * TILE, ij[1] * TILE
        dx = np.maximum(np.maximum(x0 - route.x, route.x - (x0 + TILE)), 0.0)
        dz = np.maximum(np.maximum(z0 - route.z, route.z - (z0 + TILE)), 0.0)
        d = np.hypot(dx, dz)
        inside = np.flatnonzero(d <= 0.0)
        if len(inside):
            return int(inside[0])
        near = np.flatnonzero(d <= corridor)
        return int(near[0]) + route.n if len(near) else 2 * route.n
    order = sorted(tiles, key=first_visit)
    try:
        p1, ground, results = _run_tiles(ctx, tiles, report, log, order=order, on_ground=on_ground)
    finally:
        shutil.rmtree(state_dir, ignore_errors=True)
    for r in results:
        i, j = r["ij"]
        for kname, cnt in r["counts"].items():
            counts_total[kname] = counts_total.get(kname, 0) + cnt
        if r["complex"]:
            complex_buildings[f"{i},{j}"] = r["complex"]
        for kk, v in r["stats"].items():
            TileScatter.plot_stats[kk] = TileScatter.plot_stats.get(kk, 0) + v
        for sd, v in r["crossovers"].items():
            TileScatter.crossovers.setdefault(sd, []).extend(v)
        TileScatter.landmarks.extend(r.get("landmarks", ()))

    # ---- Manifest ----------------------------------------------------------------------
    pw = prog.stage("write")
    pw(0, "Writing world")
    write_json(os.path.join(out, "buildings.json"), complex_buildings)
    write_json(os.path.join(out, "world.json"), manifest_of(counts_total, TileScatter.crossovers))
    pw(1, "Done")
    log(f"World written to {out} in {time.time() - t_start:.0f}s")
    if TileScatter.plot_stats:
        log("  House plots: " + ", ".join(f"{k} {v}" for k, v in sorted(TileScatter.plot_stats.items())))
    for k in hs.LANDMARKS:
        got = sorted((r for r in TileScatter.landmarks if r["kind"] == k), key=lambda r: r["s"])
        built = [r for r in got if r["built"]]
        where = ", ".join("%.2f %s%s" % (r["s"] / 1000.0, "L" if r["side"] < 0 else "R",
                                         " (side street, %.0f m up)" % r.get("up_street", 0.0) if r["street"] else "")
                          for r in built)
        lost = "; not built: " + ", ".join("km %.2f %s (%s)" % (r["s"] / 1000.0, "L" if r["side"] < 0 else "R", r.get("why", ""))
                                           for r in got if not r["built"]) if len(built) < len(got) else ""
        log(f"  {k.capitalize()} plots: {len(built)}" + (f" (km {where})" if built else "") + lost)
    log("  Instances: " + ", ".join(f"{k} {v}" for k, v in sorted(counts_total.items())))
    return out
