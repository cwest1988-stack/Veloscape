"""OpenStreetMap features via the free Overpass API (cached).

We pull land use / land cover, water, buildings, field boundaries and roads,
then classify them into a small set of classes the terrain shader understands.
"""
from __future__ import annotations

import hashlib
import json
import math
import os
import time
from dataclasses import dataclass, field

import numpy as np

OVERPASS_ENDPOINTS = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
]
USER_AGENT = "Veloscape/0.1 (personal indoor cycling simulator)"

# Land-cover classes (must match the game shader / landcover.py).
GRASS, FARMLAND, MEADOW, FOREST_BROAD, FOREST_CONIFER, FOREST_MIXED, HEATH, SCRUB, ROCK, WATER, URBAN, SAND, WETLAND, PARK = range(14)
CLASS_NAMES = ["grass", "farmland", "meadow", "forest_broad", "forest_conifer", "forest_mixed", "heath", "scrub",
               "rock", "water", "urban", "sand", "wetland", "park"]
# waterway values that are always lines, even drawn closed; other closed waterways tagged as water (dock, riverbank) are
# water AREAS (fetch_osm)
LINE_WATERWAYS = {"river", "canal", "stream", "drain", "ditch", "brook", "tidal_channel", "canoe_pass", "fish_pass"}


@dataclass
class Area:
    cls: int
    outer: list  # list of (N,2) arrays in local x,z
    inner: list = field(default_factory=list)
    area: float = 0.0
    sea: float | None = None   # the sea (coast.py, from the coastline): its water level; None for everything else
    tags: dict | None = None   # the map's tags (coast.py: docks / harbour basins take the sea's level)


@dataclass
class Line:
    kind: str
    pts: np.ndarray  # (N,2) local x,z
    tags: dict = field(default_factory=dict)


@dataclass
class Building:
    pts: np.ndarray  # (N,2) local x,z, closed ring without repeat
    tags: dict


@dataclass
class OsmData:
    areas: list = field(default_factory=list)
    waterways: list = field(default_factory=list)
    barriers: list = field(default_factory=list)
    highways: list = field(default_factory=list)
    buildings: list = field(default_factory=list)
    signals: list = field(default_factory=list)   # (x, z) of highway=traffic_signals nodes near the route
    railways: list = field(default_factory=list)  # Line(kind = railway value): rail.py's bridges over the road
    available: bool = False


def classify(tags: dict) -> int | None:
    lu = tags.get("landuse")
    nat = tags.get("natural")
    lei = tags.get("leisure")
    if nat == "water" or lu in ("reservoir", "basin") or tags.get("water"):
        return WATER
    if lu == "forest" or nat == "wood":
        lt = tags.get("leaf_type")
        if lt == "broadleaved":
            return FOREST_BROAD
        if lt == "needleleaved":
            return FOREST_CONIFER
        return FOREST_MIXED
    if lu in ("farmland", "orchard", "vineyard", "plant_nursery", "allotments"):
        return FARMLAND
    if lu in ("meadow", "grass", "farmyard") or nat == "grassland":
        return MEADOW
    if lu in ("village_green", "recreation_ground", "cemetery") or lei in ("park", "golf_course", "pitch", "garden"):
        return PARK
    if nat in ("heath", "fell", "moor"):
        return HEATH
    if nat == "scrub":
        return SCRUB
    if nat in ("bare_rock", "scree", "shingle", "cliff") or lu == "quarry":
        return ROCK
    if lu in ("residential", "commercial", "industrial", "retail", "railway", "construction", "garages"):
        return URBAN
    if nat in ("sand", "beach", "dune"):
        return SAND
    if nat == "wetland":
        return WETLAND
    return None


def is_housing(area) -> bool:
    """Housing land: landuse=residential (backlog V-015, plan.HOUSING_SHARE). The rest of URBAN (industrial, commercial,
    retail, railway, construction, garages) is not where houses stand, and residential=rural is scattered houses in
    the country, not a street of them. Nor are caravan, park-home and traveller sites or holiday parks
    (residential=trailer_park / halting_site, any tourism tag): Crimdon's Denemouth Caravan Park built a street."""
    t = getattr(area, "tags", None) or {}
    return (area.cls == URBAN and t.get("landuse") == "residential"
            and t.get("residential") not in ("rural", "trailer_park", "halting_site") and not t.get("tourism"))


def _polygon_area(p: np.ndarray) -> float:
    x, z = p[:, 0], p[:, 1]
    return 0.5 * abs(np.dot(x, np.roll(z, -1)) - np.dot(z, np.roll(x, -1)))


def _stitch_rings(ways: list[list[tuple]]) -> list[list[tuple]]:
    """Join open way geometries into closed rings by matching endpoints."""
    rings = []
    pending = [list(w) for w in ways if len(w) >= 2]
    while pending:
        cur = pending.pop(0)
        changed = True
        while cur[0] != cur[-1] and changed:
            changed = False
            for i, w in enumerate(pending):
                if w[0] == cur[-1]:
                    cur += w[1:]
                elif w[-1] == cur[-1]:
                    cur += w[::-1][1:]
                elif w[-1] == cur[0]:
                    cur = w[:-1] + cur
                elif w[0] == cur[0]:
                    cur = w[::-1][:-1] + cur
                else:
                    continue
                pending.pop(i)
                changed = True
                break
        if len(cur) >= 4 and cur[0] == cur[-1]:
            rings.append(cur)
    return rings


def _cache_path(query: str) -> str:
    base = os.environ.get("VELOSCAPE_CACHE") or os.path.join(os.path.expanduser("~"), ".veloscape", "cache")
    d = os.path.join(base, "osm")
    os.makedirs(d, exist_ok=True)
    return os.path.join(d, hashlib.sha1(query.encode()).hexdigest() + ".json")


REUSE_COVER = 0.98     # reuse a cached response covering this much of a new request's area
FALLBACK_COVER = 0.60  # if Overpass is down, settle for a cached response covering this much


def _overlap(req, have) -> float:
    """Fraction of bbox `req` (s, w, n, e) covered by bbox `have`."""
    s, w = max(req[0], have[0]), max(req[1], have[1])
    n, e = min(req[2], have[2]), min(req[3], have[3])
    if n <= s or e <= w:
        return 0.0
    return (n - s) * (e - w) / max((req[2] - req[0]) * (req[3] - req[1]), 1e-12)


def _best_cached(kind: str, bbox) -> tuple[float, str | None]:
    """The cached response of this kind ("lc", "dt", "places") covering most of bbox. Cached files
    have a sidecar <hash>.meta.json {kind, bbox}; the cache key is the exact query text, so a route
    that moved a few metres would otherwise miss the cache and download everything again."""
    d = os.path.dirname(_cache_path(""))
    best, best_path = 0.0, None
    for f in os.listdir(d):
        if not f.endswith(".meta.json"):
            continue
        try:
            with open(os.path.join(d, f), "r", encoding="utf-8") as fh:
                meta = json.load(fh)
        except (OSError, ValueError):
            continue
        data_path = os.path.join(d, f[: -len(".meta.json")] + ".json")
        if meta.get("kind") != kind or not os.path.exists(data_path):
            continue
        ov = _overlap(bbox, meta["bbox"])
        if ov > best:
            best, best_path = ov, data_path
    return best, best_path


def _overpass(query: str, log=print, kind: str | None = None, bbox=None, attempts: int = 2,
              read_timeout: float = 120.0, first: int = 0) -> dict:
    """Run an Overpass query, cached. With kind + bbox, a cached response for (nearly) the same
    area is reused, and if every server fails one covering most of it is used instead."""
    if kind and bbox is not None:
        from . import osm_local
        local = osm_local.answer(kind, bbox)
        if local is not None:
            return local
    path = _cache_path(query)
    if os.path.exists(path):
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)
    if kind and bbox is not None:
        cover, near = _best_cached(kind, bbox)
        if near and cover >= REUSE_COVER:
            log(f"  OSM {kind}: reusing cached data covering {cover:.1%} of the area")
            with open(near, "r", encoding="utf-8") as f:
                return json.load(f)
    from .netguard import check
    check(f"map servers ({kind or 'query'})")
    import requests

    last = None
    for attempt in range(attempts):
        if attempt:
            time.sleep(5)
        # start at a different server per caller (fetch_osm runs a few queries at once, one per server)
        for url in OVERPASS_ENDPOINTS[first % len(OVERPASS_ENDPOINTS):] + OVERPASS_ENDPOINTS[:first % len(OVERPASS_ENDPOINTS)]:
            try:
                r = requests.post(url, data={"data": query}, headers={"User-Agent": USER_AGENT},
                                  timeout=(10, read_timeout))
                if r.status_code == 200:
                    data = r.json()
                    with open(path, "w", encoding="utf-8") as f:
                        json.dump(data, f)
                    if kind and bbox is not None:
                        with open(path[: -len(".json")] + ".meta.json", "w", encoding="utf-8") as f:
                            json.dump({"kind": kind, "bbox": [float(v) for v in bbox]}, f)
                    return data
                last = f"HTTP {r.status_code} from {url}"
                log(f"  Overpass: {last}")
            except Exception as e:  # noqa: BLE001
                last = f"{type(e).__name__}: {e}"
                log(f"  Overpass: {url} failed ({last})")
                if "Connect" in last or "Resolve" in last or "ProxyError" in last:
                    continue
    if kind and bbox is not None:
        cover, near = _best_cached(kind, bbox)
        if near and cover >= FALLBACK_COVER:
            log(f"  WARNING: Overpass unavailable ({last}); using cached {kind} data covering {cover:.0%} of the area")
            with open(near, "r", encoding="utf-8") as f:
                return json.load(f)
    raise RuntimeError(f"Overpass unavailable: {last}")


def _bbox_chunks(s, w, n, e, max_deg=0.12):
    """Split a large bbox into chunks so Overpass doesn't time out."""
    ny = max(1, math.ceil((n - s) / max_deg))
    nx = max(1, math.ceil((e - w) / max_deg))
    for j in range(ny):
        for i in range(nx):
            yield (s + (n - s) * j / ny, w + (e - w) * i / nx, s + (n - s) * (j + 1) / ny, w + (e - w) * (i + 1) / nx)


def fetch_osm(proj, area_bbox: tuple, corridor_cells: list, log=print, progress=None) -> OsmData:
    """area_bbox: (s, w, n, e) for land cover; corridor_cells: list of small bboxes near the route
    for detailed features (buildings, barriers, roads)."""
    elements: dict = {}

    landcover_q = """[out:json][timeout:200];
(
  way["landuse"]({b});
  relation["landuse"]["type"="multipolygon"]({b});
  way["natural"~"^(wood|water|scrub|heath|fell|moor|grassland|bare_rock|scree|shingle|wetland|sand|beach)$"]({b});
  relation["natural"~"^(wood|water|scrub|heath|fell|grassland|bare_rock|scree|wetland|sand)$"]["type"="multipolygon"]({b});
  way["leisure"~"^(park|golf_course|pitch|garden)$"]({b});
  way["waterway"~"^(river|canal|stream)$"]({b});
);
out geom qt;"""
    detail_q = """[out:json][timeout:200];
(
  way["building"]({b});
  way["barrier"~"^(wall|hedge|fence|retaining_wall)$"]({b});
  way["highway"]({b});
  way["railway"~"^(rail|light_rail|narrow_gauge|preserved|disused)$"]({b});
);
out geom qt;"""

    # Traffic signals (Nov 2026: junctions where the route turns are drawn as real crossroads, with
    # lights where the map has them). Nodes only, so it's a small separate query per corridor cell.
    signals_q = """[out:json][timeout:120];
node["highway"="traffic_signals"]({b});
out;"""

    # One signals query for the whole corridor (per cell it was dozens of slow requests).
    sg_box = None
    if corridor_cells:
        sg_box = (min(c[0] for c in corridor_cells), min(c[1] for c in corridor_cells),
                  max(c[2] for c in corridor_cells), max(c[3] for c in corridor_cells))
    chunks = ([("lc", c) for c in _bbox_chunks(*area_bbox)] + [("dt", c) for c in corridor_cells]
              + ([("sg", sg_box)] if sg_box else []))
    signal_nodes = {}

    # The queries run three at a time, each starting on a different server (owner, 16 Nov 2026:
    # "uploading gpx gets stuck": one at a time, a chunk that met a busy server then two that held the
    # connection to the 4-minute timeout took 8.7 minutes with the progress bar standing still).
    # While waiting, a progress line every few seconds says so. Results are merged in chunk order.
    def run(k):
        kind, (s, w, n, e) = chunks[k]
        b = f"{s:.5f},{w:.5f},{n:.5f},{e:.5f}"
        q = {"lc": landcover_q, "dt": detail_q, "sg": signals_q}[kind].replace("{b}", b)
        try:
            if kind == "sg":
                return _overpass(q, log, kind=kind, bbox=(s, w, n, e), attempts=1, read_timeout=90.0, first=k)
            return _overpass(q, log, kind=kind, bbox=(s, w, n, e), first=k)
        except RuntimeError as ex:
            if kind != "sg":
                raise
            log(f"  WARNING: traffic signals unavailable ({ex}); junction lights are guessed")
            return {}

    import concurrent.futures as cf
    results = [None] * len(chunks)
    t0 = time.time()
    with cf.ThreadPoolExecutor(max_workers=min(3, max(1, len(chunks)))) as ex:
        futs = {ex.submit(run, k): k for k in range(len(chunks))}
        pending = set(futs)
        done_n = 0
        while pending:
            fin, pending = cf.wait(pending, timeout=4.0, return_when=cf.FIRST_COMPLETED)
            for f in fin:
                results[futs[f]] = f.result()          # re-raises a failed chunk
                done_n += 1
            if progress:
                msg = f"OpenStreetMap {done_n}/{len(chunks)}"
                if not fin:
                    msg += f" - waiting for the map servers ({int(time.time() - t0)} s)"
                progress(done_n / len(chunks), msg)
    for k, data in enumerate(results):
        kind = chunks[k][0]
        for el in (data or {}).get("elements", []):
            if kind == "sg":
                if el.get("type") == "node":
                    signal_nodes[el["id"]] = (el["lat"], el["lon"])
            else:
                elements[(el["type"], el["id"])] = el

    out = OsmData(available=True)
    if signal_nodes:
        ll = np.array(list(signal_nodes.values()))
        sx, sz = proj.to_local(ll[:, 0], ll[:, 1])
        out.signals = [(float(a), float(b)) for a, b in zip(sx, sz)]

    def to_local(geom):
        if isinstance(geom, np.ndarray):            # local region file (osm_local): an (n, 2) lat / lon array
            x, z = proj.to_local(geom[:, 0], geom[:, 1])
            return np.column_stack([x, z])
        lat = np.array([g["lat"] for g in geom])
        lon = np.array([g["lon"] for g in geom])
        x, z = proj.to_local(lat, lon)
        return np.column_stack([x, z])

    for (typ, _id), el in elements.items():
        tags = el.get("tags", {})
        if typ == "way":
            geom = el.get("geometry") if "_ll" not in el else el["_ll"]
            if geom is None or len(geom) < 2:
                continue
            pts = to_local(geom)
            if "_ll" in el:
                closed = el["_closed"]
            else:
                closed = el["nodes"][0] == el["nodes"][-1] if "nodes" in el else (geom[0] == geom[-1])
            if "building" in tags and closed and len(pts) >= 4:
                out.buildings.append(Building(pts[:-1], tags))
                continue
            if "waterway" in tags and not (closed and len(pts) >= 4 and tags["waterway"] not in LINE_WATERWAYS
                                           and classify(tags) == WATER):
                out.waterways.append(Line(tags["waterway"], pts, tags))
                continue
            # (a closed dock / riverbank drawn as water falls through to the areas: 9 Dec 2026, Whitehaven's harbour
            # basins are natural=water + waterway=dock and were taken for waterway lines, so they vanished)
            if "barrier" in tags:
                out.barriers.append(Line(tags["barrier"], pts, tags))
                continue
            if "highway" in tags:
                out.highways.append(Line(tags["highway"], pts, tags))
                continue
            if "railway" in tags:
                out.railways.append(Line(tags["railway"], pts, tags))
                continue
            c = classify(tags)
            if c is not None and closed and len(pts) >= 4:
                out.areas.append(Area(c, [pts], [], _polygon_area(pts), tags=tags))
        elif typ == "relation":
            c = classify(tags)
            if c is None:
                continue
            outers, inners = [], []
            for m in el.get("members", []):
                if m.get("type") != "way" or (not m.get("geometry") and "_ll" not in m):
                    continue
                coords = [tuple(p) for p in m["_ll"].tolist()] if "_ll" in m else [(g["lat"], g["lon"]) for g in m["geometry"]]
                (inners if m.get("role") == "inner" else outers).append(coords)
            def rings_local(ws):
                res = []
                for r in _stitch_rings(ws):
                    arr = np.array(r)
                    x, z = proj.to_local(arr[:, 0], arr[:, 1])
                    res.append(np.column_stack([x, z]))
                return res
            o = rings_local(outers)
            if o:
                out.areas.append(Area(c, o, rings_local(inners), sum(_polygon_area(p) for p in o), tags=tags))
    log(f"  OSM: {len(out.areas)} areas, {len(out.buildings)} buildings, {len(out.waterways)} waterways, "
        f"{len(out.barriers)} barriers, {len(out.highways)} roads, {len(out.railways)} railways, {len(out.signals)} traffic signals")
    return out


# Typical carriageway half-widths (m) and surfaces by highway type.
HIGHWAY_HALF_WIDTH = {
    "motorway": 7.0, "trunk": 5.5, "primary": 4.0, "secondary": 3.6, "tertiary": 3.2,
    "unclassified": 2.8, "residential": 3.0, "service": 2.2, "living_street": 2.6,
    "track": 1.7, "cycleway": 1.6, "path": 1.0, "bridleway": 1.3, "footway": 1.0,
}
# Ways that are not a carriageway: a pavement or cycle track mapped beside the road must not set the
# road's width (Demo Loop km 1.43 / 3.40 took a footway's 1 m for a few metres). Used only where no road
# matches, e.g. a route that really follows a cycle path.
NON_CARRIAGEWAY = {"footway", "cycleway", "path", "bridleway", "steps", "pedestrian", "corridor", "platform"}
MATCH_PAD = 3.5      # a way matches only within its half width + this (was any way within 18 m)
SHORT_RUN = 70.0     # a matched stretch shorter than this, between two others, takes a neighbour's width
GRAVEL_SURFACES = {"gravel", "fine_gravel", "compacted", "dirt", "ground", "unpaved", "earth", "grass", "pebblestone", "mud", "sand"}
COBBLE_SURFACES = {"sett", "cobblestone", "unhewn_cobblestone"}


def apply_highway_attributes(route, osm: OsmData, default_half_width: float, log=print):
    """Match each route sample to the nearest OSM road with similar direction to infer width and surface."""
    from scipy.spatial import cKDTree

    from .junctions import ROAD_RANK

    hw = np.full(route.n, default_half_width, dtype=np.float32)
    surf = np.zeros(route.n, dtype=np.float32)
    rank = np.full(route.n, 4.0, dtype=np.float32)  # road class of the route (junctions.ROAD_RANK)
    # the class's own half width (HIGHWAY_HALF_WIDTH), before a width tag narrows it or the smoothing below: plan.py
    # tells a path from a street by it (V-015; a residential street tagged width=3.5 is no path)
    hw0 = np.full(route.n, default_half_width, dtype=np.float32)
    if not osm.highways:
        route.half_width, route.surface, route.road_rank, route.class_half_width = hw, surf, rank, hw0
        return
    seg_pts, seg_dir, seg_hw, seg_surf, seg_rank, seg_car, seg_hw0 = [], [], [], [], [], [], []
    for h in osm.highways:
        p = h.pts
        if len(p) < 2:
            continue
        rk = float(ROAD_RANK.get(h.kind, 4))
        half0 = HIGHWAY_HALF_WIDTH.get(h.kind, default_half_width)
        half = half0
        try:
            if "width" in h.tags:
                # a width tag may narrow a road (single-track lanes) but not widen it far past its class
                # (tags often measure verge to verge: width=10 on a residential street)
                half = max(1.0, min(8.0, half0 * 1.15, float(str(h.tags["width"]).split()[0]) / 2))
        except ValueError:
            pass
        car = 0.0 if h.kind in NON_CARRIAGEWAY else 1.0
        s = h.tags.get("surface", "")
        sc = 1.0 if s in GRAVEL_SURFACES or (h.kind == "track" and not s) else 2.0 if s in COBBLE_SURFACES else 0.0
        # Densify each way to ~3 m points.
        for a, b in zip(p[:-1], p[1:]):
            L = float(np.hypot(*(b - a)))
            k = max(1, int(L / 3))
            t = np.arange(k) / k
            pts = a + (b - a) * t[:, None]
            d = (b - a) / max(L, 1e-6)
            seg_pts.append(pts)
            seg_dir.append(np.repeat(d[None], k, 0))
            seg_hw.append(np.full(k, half))
            seg_surf.append(np.full(k, sc))
            seg_rank.append(np.full(k, rk))
            seg_car.append(np.full(k, car))
            seg_hw0.append(np.full(k, half0))
    P = np.concatenate(seg_pts)
    D = np.concatenate(seg_dir)
    HW = np.concatenate(seg_hw)
    SF = np.concatenate(seg_surf)
    RK = np.concatenate(seg_rank)
    CAR = np.concatenate(seg_car)
    HW0 = np.concatenate(seg_hw0)
    tree = cKDTree(P)
    tx = np.gradient(route.x)
    tz = np.gradient(route.z)
    tl = np.hypot(tx, tz) + 1e-9
    tx, tz = tx / tl, tz / tl
    dist, idx = tree.query(np.column_stack([route.x, route.z]), k=16, distance_upper_bound=18)
    matched = 0
    key = np.zeros(route.n, dtype=np.int64)     # 0 = not matched; else 1 + the matched point (for the runs)
    for i in range(route.n):
        best = None
        path = None
        for d, j in zip(dist[i], idx[i]):
            if not np.isfinite(d):
                break
            # only a way close enough to be the road ridden (a GPX that leaves the map's roads, like the
            # Sample Peak Loop, used to take any way within 18 m: tracks and A-roads beside it for 30-100 m)
            if d > HW[j] + MATCH_PAD or abs(D[j, 0] * tx[i] + D[j, 1] * tz[i]) <= 0.8:
                continue
            if CAR[j] > 0.5:
                best = j
                break
            if path is None:
                path = j
        if best is None:
            best = path
        if best is not None:
            hw[i] = HW[best]
            surf[i] = SF[best]
            rank[i] = RK[best]
            hw0[i] = HW0[best]
            key[i] = 1 + best
            matched += 1
    merged = _merge_short_runs(hw, surf, rank, key, route.length / max(route.n - 1, 1))
    # Keep surface & road class as majority over ~40 m, and smooth width within each
    # contiguous road-class run so turning off a main road onto a side street steps cleanly.
    from scipy.ndimage import gaussian_filter1d, median_filter

    route.surface = median_filter(surf, size=21, mode="nearest").astype(np.float32)
    route.road_rank = median_filter(rank, size=21, mode="nearest").astype(np.float32)
    route.class_half_width = median_filter(hw0, size=21, mode="nearest").astype(np.float32)
    hw_s = np.empty_like(hw)
    rk_int = np.rint(route.road_rank).astype(int)
    start = 0
    while start < route.n:
        end = start + 1
        while end < route.n and rk_int[end] == rk_int[start]:
            end += 1
        seg = hw[start:end]
        hw_s[start:end] = gaussian_filter1d(seg, min(15, max(1, (end - start) // 4)), mode="nearest") if end - start > 6 else seg
        start = end
    route.half_width = np.clip(hw_s, 1.0, 8.0).astype(np.float32)
    log(f"  Matched {100 * matched / route.n:.0f}% of the route to OSM roads for width/surface"
        f" ({merged} short stretches given their neighbour's width)")


def _merge_short_runs(hw, surf, rank, key, spacing):
    """Stretches of one width / surface / class shorter than SHORT_RUN between two others take the
    attributes of the neighbour nearest in width (in place). A stray match (a track crossing at a
    shallow angle, the few metres where a junction's other road is nearer) made the road jump narrow
    and back. Returns how many were merged."""
    n = len(hw)

    def sg(i):
        return (round(float(hw[i]), 2), float(surf[i]), float(rank[i]), bool(key[i] > 0))

    runs = []
    a = 0
    for i in range(1, n + 1):
        if i == n or sg(i) != sg(a):
            runs.append([a, i])
            a = i
    merged = 0
    while len(runs) > 1:
        lens = [(b - a) * spacing for a, b in runs]
        k = int(np.argmin(lens))
        if lens[k] >= SHORT_RUN:
            break
        a, b = runs[k]
        cands = []
        if k > 0:
            cands.append(k - 1)
        if k < len(runs) - 1:
            cands.append(k + 1)
        nb = min(cands, key=lambda c: (abs(float(hw[runs[c][0]]) - float(hw[a])), runs[c][1] - runs[c][0] < b - a))
        src = runs[nb][1] - 1 if nb < k else runs[nb][0]
        hw[a:b], surf[a:b], rank[a:b], key[a:b] = hw[src], surf[src], rank[src], key[src]
        merged += 1
        lo, hi = min(nb, k), max(nb, k)
        runs[lo] = [runs[lo][0], runs[hi][1]]
        del runs[hi]
        # the merged run may now equal the run beyond it: join those too
        for j in (lo - 1, lo):
            if 0 <= j < len(runs) - 1 and sg(runs[j][0]) == sg(runs[j + 1][0]):
                runs[j] = [runs[j][0], runs[j + 1][1]]
                del runs[j + 1]
                break
    return merged
