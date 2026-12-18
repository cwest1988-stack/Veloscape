"""British building regions (backlog V-011, docs/british_regions.md S1, S2, S5).

Until V-011 the builder knew one thing about where a route is: whether its average height is above 150 m
("stone") or not ("brick"). Now every point of a British world knows which of about 40 building regions it is
in (data/regions_gb.json), and the region decides the stone of its villages and walls, how the houses are
finished, where hedges give way to walls and walls to open moor, and what grows in the fields.

What is here:
- load() / RegionTable: the region table, checked on load (every S1 field, the S4 ranges and order), and the
  lookup from lat / lon to a region: the smallest polygon containing the point wins (ties by table order); a
  point inside a land ring that misses every polygon gets a national fallback record; anything else (Ireland,
  France, the Alps) is not British (-1) and keeps today's code paths.
- RegionGrid: one per world, a lattice of CELL (256 m) cells anchored at the WorldGrid origin, so every
  section of a journey (whose frames differ by whole terrain tiles) shares one lattice and gives the same answer
  at the same place. Height limits and other continuous rules blend over about 3.3 km at region edges (rule());
  categorical values (stone, lowland boundary family, palettes) switch at the cell edge.
- find_settlements() / find_settlements_arrays(): the villages and towns along the route, with an identity
  taken from the map's buildings (not from the route), so a village keeps its look whichever road you take.
- palette(): each settlement's main and second finish, its stone and the legacy kit finishes, seeded from the
  place (sha1 of region, size and anchor), never from the route seed. region_default(): the look outside the
  settlements, the region's leading finish and stone (no draw).
- RegionGrid.manifest(): world.json "regions" (S5), the game's contract.
- reconcile_sections(): a journey's sections each find their villages on their own stretch of road; a village two
  sections both see takes one look in both (S2 item 7).

Everything is deterministic: no hash(), no set or dict order, no numpy global RNG.
"""
from __future__ import annotations

import base64
import hashlib
import json
import math
import os
import re

import numpy as np
from scipy.spatial import cKDTree

from .gpx import SPACING

STONES = ("lime", "cots", "grit", "sand", "slate", "granite", "redsand", "whin")
FIN_RED, FIN_LIGHT, FIN_YELLOW, FIN_STONE = 0, 1, 2, 3      # = game voxel_houses.gd FIN_*
FINISHES = ("red", "light", "yellow", "stone")              # in FIN_* order (the region "village" / "town" keys)
LOWLAND = {"hedge": 0, "wall": 1, "bank": 2, "ditch": 3}
CELL = 256.0                                                 # m; TILE / 2: one lattice for all journey sections

BLUR = 13                # cells (~3.3 km): box blur of the continuous rules, so limits blend at region edges
GRID_PAD = BLUR // 2 + 1  # cells of real lookups round a grid, so its blurred rules never see a made-up edge
DITCH_NONE = -10.0       # m: "no ditches" while blurring ditch_below (no British land is this low; Holme Fen -2.75 m)
# Continuous rules (S2): blurred and sampled bilinearly. Every other field is nearest-cell.
CONTINUOUS = ("hedge_top", "wall_from", "moor_line", "tree_limit", "arable_max", "walls", "moor_cover", "conifer",
              "woodland", "crags", "stock_sheep", "stock_cattle", "stock_arable", "ditch_below")

# Settlements (S2 items 1-6).
FRINGE = 250.0           # m of route past each end of a built-up run that still belongs to the village
MERGE = 120.0            # m: runs whose footprints come this close are one settlement
LINK = 70.0              # m: buildings this close are one cluster (one place)
NEAR_FOOTPRINT = 60.0    # m: a cluster's buildings this close to the footprint count for it
CELL_REACH = 300.0       # m: a grid cell belongs to the settlement with the nearest footprint point within this
URBAN_CTX_SHARE = 0.25   # mapped town land within 800 m (plan.URBAN_CTX / landcover.TOWN_CTX) that makes a town
TOWN_RUN = 1500.0        # m of built-up road that makes a town whatever the map says
SMALL_RUN = 300.0        # m: without map buildings, up to this a run is "small" (plan.SMALL_VILLAGE)
# A built-up run with less first-pass road than this is a second pass and no village of its own (the way home of an
# out-and-back). A village at the far end keeps its run: its way out is first pass, though the turning loop, the
# 8 m guards either side of it and the way back are all marked duplicate (Rookhope: 24 m of 136 m). 20 m is the
# shortest run the roadside keeps (roadside.runs).
FIRST_PASS_MIN = 20.0
# Settlement core radius (m): 0.35 x half the built-up run, held between these. A hamlet's core still holds its
# side street (Weardale's small village at km 0 put its whole side street in the second finish with a 60 m core).
CORE_MIN = 120.0
CORE_MAX = 400.0
# Size from the number of buildings in the settlement's cluster (OSM building centroids linked within LINK m,
# outbuildings, garages and sheds included). Tuned on Weardale with the County Durham map (54.66-54.81 N,
# 2.25-1.76 W, 5370 buildings, 18 Dec 2026): the towns come out at Stanhope 739 and Crook 1138 buildings; the
# well-mapped villages at 80-230 (St John's Chapel 80, Ireshopeburn 82, Wearhead 96); farms, hamlets and the
# edges of villages at 2-30. The map is patchy in places (Wolsingham 39, Frosterley and Westgate split into
# clusters of 12-17), so a badly mapped place reads smaller than it is; a town also counts as one by its mapped
# town land (URBAN_CTX_SHARE) or a built-up run of TOWN_RUN m.
SMALL_BUILDINGS = 30     # up to this: "small" (a hamlet)
TOWN_BUILDINGS = 600     # from this: "town"
SHARE = {"small": 0.88, "village": 0.88, "town": 0.72}
PALETTE_KEYS = ("main", "second", "share", "stone", "kit_wall", "kit_roof")
# Legacy kit wall finishes by family (game house_kit.gdshader; tools/make_house_pixel_art.py PAL): 0 red brick,
# 1 dark brick, 2 buff brick, 3 cream render, 4 white render, 5 pebbledash, 6 Cotswold stone, 7 grey render,
# 8 painted brick, 9 gritstone. Kit roofs 0 clay, 1 brown concrete, 2 slate, 3 grey concrete, 4 stone slates.
KIT_FAMILY = {FIN_RED: (0, 1), FIN_YELLOW: (2,), FIN_LIGHT: (3, 4, 5, 7, 8), FIN_STONE: (6, 9)}

DATA_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "data")
TABLE_FILE = os.path.join(DATA_DIR, "regions_gb.json")
SAMPLE_FILE = os.path.join(DATA_DIR, "regions_gb.sample.json")

# The table's fields (S1). Weight dicts take only their listed keys (an unknown key is an error: a typo); a key left
# out weighs 0; every weight >= 0 and at least one above 0.
WEIGHTS = {
    "stock": ("sheep", "cattle", "arable"),
    "arable_mix": ("wheat", "rape", "ploughed"),
    "village": FINISHES,
    "town": FINISHES,
    "farm": ("stone", "timber", "dutch", "modern", "brick"),
    "church": ("dark", "honey", "flint", "brick"),
    "pub": ("stone", "render", "brick"),
}
SUBSET_WEIGHTS = {"stones": STONES, "kit_wall": tuple(str(k) for k in range(10)),
                  "kit_roof": tuple(str(k) for k in range(5))}
FRACTIONS = ("walls", "moor_walls", "open", "conifer", "crags", "moor_cover")
HEIGHTS = ("hedge_top", "wall_from", "moor_line", "tree_limit", "arable_max")
REGION_FIELDS = ("id", "name", "polygons", "stones", "walls", "lowland", "ditch_below", "hedge_top", "wall_from",
                 "moor_line", "moor_walls", "open", "tree_limit", "arable_max", "stock", "arable_mix", "conifer",
                 "woodland", "crags", "moor_cover", "village", "town", "kit_wall", "kit_roof", "farm", "church", "pub",
                 "notes")
NATIONAL_BOX = ("lat_min", "lat_max", "lon_min", "lon_max")


class RegionTableError(ValueError):
    """The region table is malformed: the message names the file, the record and the field."""


# ---- the table -----------------------------------------------------------------------------------------------

_CACHE: dict = {}


def load(path: str | None = None) -> "RegionTable":
    """The region table (cached per file): data/regions_gb.json when it exists, else the sample table
    data/regions_gb.sample.json (six regions, for tests and until the full table is written). A table that
    fails its checks raises RegionTableError; it is never silently swapped for the sample."""
    if path is None:
        path = TABLE_FILE if os.path.exists(TABLE_FILE) else SAMPLE_FILE
    key = os.path.normcase(os.path.abspath(path))
    t = _CACHE.get(key)
    if t is None:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        t = RegionTable(data, source=os.path.basename(path))
        _CACHE[key] = t
    return t


def _num(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(float(v))


def _ring_area(ring: np.ndarray) -> float:
    """Area of a lat / lon ring in square degrees of latitude (longitude scaled by the cosine of the ring's mean
    latitude): only compared between rings, for the smallest-polygon-wins rule."""
    lat, lon = ring[:, 0], ring[:, 1] * math.cos(math.radians(float(ring[:, 0].mean())))
    return 0.5 * abs(float(np.dot(lon, np.roll(lat, -1)) - np.dot(lat, np.roll(lon, -1))))


class _Ring:
    """One polygon ring prepared for the point-in-polygon sweep: its non-horizontal edges."""
    __slots__ = ("la", "lo", "slope", "ymin", "ymax", "xmin", "xmax", "lat_min", "lat_max", "lon_min", "lon_max")

    def __init__(self, ring: np.ndarray):
        a, b = ring, np.roll(ring, -1, axis=0)
        keep = a[:, 0] != b[:, 0]                  # a horizontal edge never crosses a line of latitude (half-open rule)
        a, b = a[keep], b[keep]
        self.la, self.lo = a[:, 0].copy(), a[:, 1].copy()
        self.slope = (b[:, 1] - a[:, 1]) / (b[:, 0] - a[:, 0])
        self.ymin, self.ymax = np.minimum(a[:, 0], b[:, 0]), np.maximum(a[:, 0], b[:, 0])
        self.xmin, self.xmax = np.minimum(a[:, 1], b[:, 1]), np.maximum(a[:, 1], b[:, 1])
        self.lat_min, self.lat_max = float(ring[:, 0].min()), float(ring[:, 0].max())
        self.lon_min, self.lon_max = float(ring[:, 1].min()), float(ring[:, 1].max())


class _Points:
    """Query points sorted for the sweep: bucketed by longitude, sorted by latitude within each bucket. An edge
    then only meets the points of its own latitude band (a searchsorted slice) in the buckets it spans; buckets
    wholly left of an edge just count it (a difference array), buckets wholly right of it ignore it. So the cost
    goes with the points near the polygon outlines, not points x edges, and there is no loop over points."""

    def __init__(self, lat, lon):
        lat = np.asarray(lat, np.float64).ravel()
        lon = np.asarray(lon, np.float64).ravel()
        self.n = len(lat)
        idx = np.flatnonzero(np.isfinite(lat) & np.isfinite(lon))
        la, lo = lat[idx], lon[idx]
        nb = int(np.clip(int(math.sqrt(len(idx)) / 16), 1, 256))
        if len(idx):
            x0, x1 = float(lo.min()), float(lo.max())
            w = (x1 - x0) / nb
            b = np.clip(((lo - x0) / w).astype(np.int16), 0, nb - 1) if w > 0 else np.zeros(len(idx), np.int16)
        else:
            b = np.zeros(0, np.int16)
        # by latitude, then (stable, a radix sort on small integers) by bucket: latitude stays sorted in each bucket
        order = np.argsort(la)
        order = order[np.argsort(b[order], kind="stable")]
        self.idx, self.lat, self.lon = idx[order], la[order], lo[order]
        bs = b[order]
        ks = np.arange(nb)
        self.starts = np.searchsorted(bs, ks, "left")
        self.ends = np.searchsorted(bs, ks, "right")
        self.bmin = np.full(nb, np.inf)
        self.bmax = np.full(nb, -np.inf)
        full = self.ends > self.starts
        if full.any():
            self.bmin[full] = np.minimum.reduceat(self.lon, self.starts[full])
            self.bmax[full] = np.maximum.reduceat(self.lon, self.starts[full])

    def inside(self, r: _Ring) -> np.ndarray:
        """Indices (into the original arrays) of the points inside ring r (even-odd rule; a point is inside when a
        line from it towards the east crosses the ring an odd number of times, edges half-open in latitude)."""
        out = []
        for k in range(len(self.starts)):
            s0, s1 = int(self.starts[k]), int(self.ends[k])
            if s0 == s1 or self.bmax[k] < r.lon_min or self.bmin[k] > r.lon_max:
                continue        # wholly east of the ring (no crossings) or wholly west (an even number)
            lat_k = self.lat[s0:s1]
            b0 = int(np.searchsorted(lat_k, r.lat_min, "left"))
            b1 = int(np.searchsorted(lat_k, r.lat_max, "left"))
            if b0 >= b1:
                continue
            lat_b = lat_k[b0:b1]
            lon_b = self.lon[s0 + b0:s0 + b1]
            m = b1 - b0
            par = np.zeros(m, np.int64)
            east = r.xmin > self.bmax[k]                       # edge wholly east of every point here: always crossed
            some = ~east & (r.xmax > self.bmin[k])             # edges wholly west (xmax <= bmin) are never crossed
            if east.any():
                ss = np.searchsorted(lat_b, r.ymin[east], "left")
                ee = np.searchsorted(lat_b, r.ymax[east], "left")
                d = np.bincount(ss, minlength=m + 1) - np.bincount(ee, minlength=m + 1)
                par += np.cumsum(d)[:m]
            if some.any():
                ei = np.flatnonzero(some)
                ss = np.searchsorted(lat_b, r.ymin[ei], "left")
                ee = np.searchsorted(lat_b, r.ymax[ei], "left")
                cnt = ee - ss
                tot = int(cnt.sum())
                if tot:
                    eid = np.repeat(ei, cnt)
                    pid = np.repeat(ss - (np.cumsum(cnt) - cnt), cnt) + np.arange(tot)
                    xi = r.lo[eid] + (lat_b[pid] - r.la[eid]) * r.slope[eid]
                    par += np.bincount(pid[lon_b[pid] < xi], minlength=m)
            hit = (par & 1).astype(bool)
            if hit.any():
                out.append(self.idx[s0 + b0:s0 + b1][hit])
        return np.concatenate(out) if out else np.zeros(0, np.int64)


class RegionTable:
    """The region table (S1): REGION records then NATIONAL records; a record's position is its region index."""

    def __init__(self, data: dict, source: str = "regions_gb.json"):
        self.source = source
        self._check_top(data)
        self.version = int(data["version"])
        self.stones = dict(data["stones"])
        recs = list(data["regions"])
        nats = list(data["national"])
        for r in recs:
            self._check_record(r, national=False)
        for r in nats:
            self._check_record(r, national=True)
        self.regions: list[dict] = recs + nats
        self.n_polygon = len(recs)              # region indices from here on are national fallbacks
        seen = {}
        for k, r in enumerate(self.regions):
            if r["id"] in seen:
                raise RegionTableError(f"{source}: region id '{r['id']}' is used twice (records {seen[r['id']]} and {k})")
            seen[r["id"]] = k
        self._index = seen
        # Land rings ("is this British") and region rings, largest first (a smaller ring inside overwrites).
        self.land = []
        for k, ld in enumerate(data["land"]):
            if not isinstance(ld, dict) or "id" not in ld or "ring" not in ld:
                raise RegionTableError(f"{source}: land entry {k} needs 'id' and 'ring'")
            self.land.append(_Ring(self._ring(ld["ring"], f"land '{ld['id']}'")))
        rings = []
        for ri, r in enumerate(recs):
            for pk, poly in enumerate(r["polygons"]):
                arr = self._ring(poly, f"region '{r['id']}': polygons[{pk}]")
                rings.append((_ring_area(arr), ri, pk, _Ring(arr)))
        rings.sort(key=lambda t: (t[0], t[1], t[2]))
        self._rings = [(ri, ring) for _a, ri, _p, ring in reversed(rings)]
        self._nat_box = np.array([[float(r[k]) for k in NATIONAL_BOX] for r in nats], np.float64).reshape(-1, 4)
        self._vectors: dict = {}

    # -- checks --------------------------------------------------------------------------------------------------
    def _fail(self, rid, field, msg):
        raise RegionTableError(f"{self.source}: region '{rid}': field '{field}' {msg}")

    def _check_top(self, d):
        src = self.source
        if not isinstance(d, dict):
            raise RegionTableError(f"{src}: the table must be a JSON object")
        for k in ("version", "stones", "land", "regions", "national"):
            if k not in d:
                raise RegionTableError(f"{src}: missing top-level field '{k}'")
        if not _num(d["version"]) or int(d["version"]) != 1:
            raise RegionTableError(f"{src}: 'version' must be 1")
        st = d["stones"]
        if not isinstance(st, dict) or sorted(st) != sorted(STONES):
            raise RegionTableError(f"{src}: 'stones' must describe exactly the stone families {', '.join(STONES)}")
        for k in ("land", "regions", "national"):
            if not isinstance(d[k], list):
                raise RegionTableError(f"{src}: '{k}' must be a list")
        if not d["land"]:
            raise RegionTableError(f"{src}: 'land' needs at least one ring")

    def _ring(self, ring, what) -> np.ndarray:
        try:
            arr = np.asarray(ring, np.float64)
        except (TypeError, ValueError):
            raise RegionTableError(f"{self.source}: {what}: not a list of [lat, lon] points") from None
        if arr.ndim != 2 or arr.shape[1] != 2 or len(arr) < 3:
            raise RegionTableError(f"{self.source}: {what}: needs at least 3 [lat, lon] points")
        if not np.isfinite(arr).all() or (np.abs(arr[:, 0]) > 90).any() or (np.abs(arr[:, 1]) > 180).any():
            raise RegionTableError(f"{self.source}: {what}: lat / lon out of range")
        if (arr[0] == arr[-1]).all() and len(arr) > 3:
            arr = arr[:-1]                       # a closed ring's repeated first point
        if _ring_area(arr) <= 0.0:
            raise RegionTableError(f"{self.source}: {what}: has no area")
        return arr

    def _check_record(self, r, national):
        if not isinstance(r, dict):
            raise RegionTableError(f"{self.source}: every region must be an object")
        rid = r.get("id", "?")
        need = [f for f in REGION_FIELDS if not (national and f == "polygons")]
        if national:
            need = need + list(NATIONAL_BOX)
        for f in need:
            if f not in r:
                self._fail(rid, f, "is missing")
        if not isinstance(rid, str) or not re.fullmatch(r"[a-z][a-z0-9_]*", rid):
            self._fail(rid, "id", "must be snake_case")
        if national and not rid.startswith("national_"):
            self._fail(rid, "id", "of a national fallback must start 'national_'")
        if not national and rid.startswith("national_"):
            self._fail(rid, "id", "'national_*' is kept for the national fallbacks")
        if not isinstance(r["name"], str) or not r["name"]:
            self._fail(rid, "name", "must be a non-empty string")
        if not isinstance(r["notes"], str):
            self._fail(rid, "notes", "must be a string")
        if not national:
            if not isinstance(r["polygons"], list) or not r["polygons"]:
                self._fail(rid, "polygons", "needs at least one ring")
        else:
            for f in NATIONAL_BOX:
                if not _num(r[f]):
                    self._fail(rid, f, "must be a number")
            if not (r["lat_min"] < r["lat_max"] and r["lon_min"] < r["lon_max"]):
                self._fail(rid, "lat_min", "box is empty (lat_min < lat_max and lon_min < lon_max)")
        for f in FRACTIONS:
            if not _num(r[f]) or not 0.0 <= float(r[f]) <= 1.0:
                self._fail(rid, f, "must be a number from 0 to 1")
        if not _num(r["woodland"]) or not 0.5 <= float(r["woodland"]) <= 1.5:
            self._fail(rid, "woodland", "must be a number from 0.5 to 1.5")
        if r["lowland"] not in LOWLAND:
            self._fail(rid, "lowland", f"must be one of {', '.join(LOWLAND)}")
        for f in HEIGHTS:
            if not _num(r[f]):
                self._fail(rid, f, "must be a number (m)")
        db = r["ditch_below"]
        if db is not None and not _num(db):
            self._fail(rid, "ditch_below", "must be a number (m) or null")
        # S4: ditch_below < hedge_top <= wall_from <= moor_line <= tree_limit + 50
        if db is not None and not float(db) < float(r["hedge_top"]):
            self._fail(rid, "ditch_below", f"({db}) must be below hedge_top ({r['hedge_top']})")
        if not float(r["hedge_top"]) <= float(r["wall_from"]):
            self._fail(rid, "wall_from", f"({r['wall_from']}) must not be below hedge_top ({r['hedge_top']})")
        if not float(r["wall_from"]) <= float(r["moor_line"]):
            self._fail(rid, "moor_line", f"({r['moor_line']}) must not be below wall_from ({r['wall_from']})")
        if not float(r["moor_line"]) <= float(r["tree_limit"]) + 50.0:
            self._fail(rid, "tree_limit", f"({r['tree_limit']}) must be at least moor_line - 50 ({r['moor_line']})")
        if float(r["walls"]) == 0.0 and float(r["moor_walls"]) != 0.0:
            self._fail(rid, "moor_walls", "must be 0 where walls is 0")
        for f, keys in list(WEIGHTS.items()) + list(SUBSET_WEIGHTS.items()):
            self._check_weights(rid, f, r[f], keys)

    def _check_weights(self, rid, f, w, keys):
        if not isinstance(w, dict):
            self._fail(rid, f, "must be an object of weights")
        bad = sorted(k for k in w if k not in keys)
        if bad:
            self._fail(rid, f, f"has unknown key(s) {', '.join(map(str, bad))} (allowed: {', '.join(keys)})")
        for k, v in w.items():
            if not _num(v) or float(v) < 0.0:
                self._fail(rid, f, f"weight '{k}' must be a number >= 0")
        if sum(float(v) for v in w.values()) <= 0.0:
            self._fail(rid, f, "needs at least one weight above 0")

    # -- lookups -------------------------------------------------------------------------------------------------
    def index(self, region_id: str) -> int:
        try:
            return self._index[region_id]
        except KeyError:
            raise KeyError(f"unknown region '{region_id}' (known: {', '.join(r['id'] for r in self.regions)})") from None

    def is_national(self, idx: int) -> bool:
        return int(idx) >= self.n_polygon

    def _land(self, P: _Points) -> np.ndarray:
        m = np.zeros(P.n, bool)
        for r in self.land:
            m[P.inside(r)] = True
        return m

    def in_britain(self, lat, lon) -> np.ndarray:
        """True where the point is inside a land ring (Great Britain, Northern Ireland, the Isle of Man ...)."""
        return self._land(_Points(lat, lon)).reshape(np.shape(lat))

    def national_at(self, lat, lon) -> np.ndarray:
        """The national fallback for each point: the first (table order) whose box contains it, else the nearest
        box (degrees, longitude scaled by cos(lat)); -1 when the table has no national records."""
        lat = np.asarray(lat, np.float64)
        lon = np.asarray(lon, np.float64)
        out = np.full(np.shape(lat), -1, np.int16)
        nb = len(self._nat_box)
        if not nb or not out.size:
            return out
        la, lo = lat.ravel(), lon.ravel()
        res = out.ravel()
        b = self._nat_box
        for k in range(nb - 1, -1, -1):                          # the first box in table order is written last
            res[(la >= b[k, 0]) & (la < b[k, 1]) & (lo >= b[k, 2]) & (lo < b[k, 3])] = self.n_polygon + k
        rest = np.flatnonzero(res < 0)
        if len(rest):
            la, lo = la[rest, None], lo[rest, None]
            dlat = np.maximum(np.maximum(b[None, :, 0] - la, la - b[None, :, 1]), 0.0)
            dlon = np.maximum(np.maximum(b[None, :, 2] - lo, lo - b[None, :, 3]), 0.0) * np.cos(np.radians(la))
            res[rest] = self.n_polygon + np.argmin(np.hypot(dlat, dlon), axis=1)   # first on ties = table order
        return res.reshape(np.shape(lat))

    def lookup(self, lat, lon, anywhere: bool = False) -> np.ndarray:
        """Region index per point (int16): the smallest polygon containing it (ties by table order); else, inside a
        land ring, the national fallback; else -1 (not British). anywhere=True gives every point outside the
        polygons a national fallback, land ring or not (RegionGrid: the sea cells of a British world)."""
        P = _Points(lat, lon)
        res = np.full(P.n, -1, np.int16)
        for ri, ring in self._rings:                   # largest first: the smallest containing ring is written last
            res[P.inside(ring)] = ri
        miss = res < 0
        if miss.any() and len(self._nat_box):
            if not anywhere:
                miss &= self._land(P)
            if miss.any():
                la = np.asarray(lat, np.float64).ravel()[miss]
                lo = np.asarray(lon, np.float64).ravel()[miss]
                ok = np.isfinite(la) & np.isfinite(lo)
                sub = np.full(len(la), -1, np.int16)
                sub[ok] = self.national_at(la[ok], lo[ok])
                res[miss] = sub
        return res.reshape(np.shape(lat))

    def vector(self, field: str) -> np.ndarray:
        """One float64 per region (index order) for a field: numbers as they are, ditch_below None -> -inf, lowland
        as its LOWLAND code, weight dicts flattened and normalised to shares ("stock_arable", "village_stone",
        "arable_mix_wheat", "kit_wall_6", "stones_sand" ...)."""
        v = self._vectors.get(field)
        if v is not None:
            return v
        recs = self.regions
        if field == "lowland":
            v = np.array([LOWLAND[r["lowland"]] for r in recs], np.float64)
        elif field == "ditch_below":
            v = np.array([-np.inf if r["ditch_below"] is None else float(r["ditch_below"]) for r in recs], np.float64)
        elif field in HEIGHTS or field in FRACTIONS or field == "woodland":
            v = np.array([float(r[field]) for r in recs], np.float64)
        else:
            v = None
            for name, keys in list(WEIGHTS.items()) + list(SUBSET_WEIGHTS.items()):
                pre = name + "_"
                if field.startswith(pre) and field[len(pre):] in keys:
                    key = field[len(pre):]
                    v = np.array([float(r[name].get(key, 0.0)) / sum(float(x) for x in r[name].values())
                                  for r in recs], np.float64)
                    break
            if v is None:
                raise KeyError(f"unknown region field '{field}'")
        v.setflags(write=False)
        self._vectors[field] = v
        return v

    def weights(self, idx: int, name: str, keys=None) -> np.ndarray:
        """A record's weight dict as an array in `keys` order (default: the field's own key order)."""
        keys = keys or WEIGHTS.get(name) or SUBSET_WEIGHTS[name]
        w = self.regions[int(idx)][name]
        return np.array([float(w.get(k, 0.0)) for k in keys], np.float64)


# ---- the grid ------------------------------------------------------------------------------------------------

def _box13(a: np.ndarray) -> np.ndarray:
    """BLUR x BLUR box mean, edges held (mode nearest), as sums of shifted slices in a fixed order: every cell's
    value depends only on its own neighbourhood, not on where it sits in the array (two journey sections give
    the same number at the same place)."""
    h = BLUR // 2
    for axis in (1, 0):
        p = np.pad(a, [(0, 0), (h, h)] if axis == 1 else [(h, h), (0, 0)], mode="edge")
        n = a.shape[axis]
        acc = np.zeros(a.shape, np.float64)
        for k in range(BLUR):
            acc += p[:, k:k + n] if axis == 1 else p[k:k + n, :]
        a = acc / BLUR
    return a


class RegionGrid:
    """Regions of one world on a lattice of CELL m cells: cell (i, j) covers x0 + i*CELL .. x0 + (i+1)*CELL (route
    coordinates), likewise z, and takes the region at its centre. x0 / z0 = the WorldGrid origin (a whole number
    of terrain tiles, so a journey's sections share one lattice); nx / nz = the number of CELLS (not base map
    pixels): RegionGrid.for_world(table, proj, world_grid) works them out. Picklable; read-only once
    set_settlements has been called."""

    def __init__(self, table: RegionTable, proj, x0: float, z0: float, nx: int, nz: int, override_id: str | None = None):
        self.table = table
        self.proj = proj
        self.x0, self.z0 = float(x0), float(z0)
        self.nx, self.nz = int(nx), int(nz)
        if self.nx < 1 or self.nz < 1:
            raise ValueError("a region grid needs at least one cell each way")
        self.override = override_id or ""
        P = GRID_PAD
        gx = self.x0 + (np.arange(-P, self.nx + P) + 0.5) * CELL
        gz = self.z0 + (np.arange(-P, self.nz + P) + 0.5) * CELL
        if override_id:
            reg = np.full((len(gz), len(gx)), table.index(override_id), np.int16)
        else:
            X, Z = np.meshgrid(gx, gz)
            lat, lon = proj.to_latlon(X, Z)
            reg = table.lookup(lat, lon)
            if (reg >= 0).any():
                # A British world: cells outside every land ring and polygon (out at sea, over a border) take the
                # national fallback too, so no cell of it is without rules.
                miss = reg < 0
                if miss.any():
                    reg[miss] = table.national_at(lat[miss], lon[miss])
        self._reg_pad = reg.astype(np.int16)
        self.region = np.ascontiguousarray(self._reg_pad[P:P + self.nz, P:P + self.nx])
        # Continuous rules: per-cell values blurred over BLUR cells (on the padded lattice, cropped by one cell
        # less than the pad so bilinear sampling just outside the last cell centre is still real data).
        self._rules = {}
        valid = self._reg_pad >= 0
        safe = np.where(valid, self._reg_pad, 0)
        for f in CONTINUOUS:
            v = table.vector(f)
            if f == "ditch_below":
                v = np.where(np.isfinite(v), v, DITCH_NONE)
            a = np.where(valid, v[safe], np.nan)
            self._rules[f] = _box13(a).astype(np.float32)
        # the look of houses outside every settlement, per region on the grid (palette_at)
        self.defaults = {int(r): region_default(table, int(r)) for r in np.unique(self._reg_pad) if r >= 0}
        self.settlement = np.full((self.nz, self.nx), -1, np.int32)
        self.settlements: list[dict] = []

    @classmethod
    def for_world(cls, table: RegionTable, proj, world_grid, override_id: str | None = None) -> "RegionGrid":
        """The grid covering a WorldGrid (terrain.py): its origin, two cells per terrain tile each way."""
        from .terrain import TILE
        k = int(round(TILE / CELL))
        return cls(table, proj, world_grid.origin_x, world_grid.origin_z, world_grid.ntx * k, world_grid.ntz * k,
                   override_id)

    # -- lookups -------------------------------------------------------------------------------------------------
    def _cell(self, x, z):
        i = np.clip(np.floor((np.asarray(x, np.float64) - self.x0) / CELL), 0, self.nx - 1).astype(np.int64)
        j = np.clip(np.floor((np.asarray(z, np.float64) - self.z0) / CELL), 0, self.nz - 1).astype(np.int64)
        return j, i

    def region_at(self, x, z) -> np.ndarray:
        """Region index (int16, -1 none) of the nearest cell (points outside the grid: its edge cells)."""
        j, i = self._cell(x, z)
        return self.region[j, i]

    def settlement_at(self, x, z) -> np.ndarray:
        """Settlement id (int32, -1 none) of the nearest cell."""
        j, i = self._cell(x, z)
        return self.settlement[j, i]

    def rule(self, field: str, x, z) -> np.ndarray:
        """A region rule at points (float32, the shape of x). Continuous fields (CONTINUOUS) are the per-cell values
        box-blurred over BLUR cells and sampled bilinearly, so the hedge, wall and moor lines blend over ~3.3 km at a
        region edge; ditch_below is -inf where no ditches reach. Anything else (lowland, moor_walls, the weight
        shares of vector()) is the nearest cell's value."""
        x = np.asarray(x, np.float64)
        z = np.asarray(z, np.float64)
        a = self._rules.get(field)
        if a is None:
            v = self.table.vector(field)
            r = self.region_at(x, z)
            return np.where(r >= 0, v[np.maximum(r, 0)], np.nan).astype(np.float32)
        P = GRID_PAD
        nz, nx = a.shape
        fx = np.clip((x - self.x0) / CELL - 0.5 + P, 0.0, nx - 1.0)
        fz = np.clip((z - self.z0) / CELL - 0.5 + P, 0.0, nz - 1.0)
        i0 = np.minimum(np.floor(fx).astype(np.int64), nx - 2)
        j0 = np.minimum(np.floor(fz).astype(np.int64), nz - 2)
        tx, tz = fx - i0, fz - j0
        f64 = np.float64
        v = ((a[j0, i0].astype(f64) * (1 - tx) + a[j0, i0 + 1].astype(f64) * tx) * (1 - tz)
             + (a[j0 + 1, i0].astype(f64) * (1 - tx) + a[j0 + 1, i0 + 1].astype(f64) * tx) * tz)
        if field == "ditch_below":
            v = np.where(v <= DITCH_NONE + 1e-3, -np.inf, v)
        return v.astype(np.float32)

    def record_at(self, x: float, z: float) -> dict | None:
        """The region record of the cell at one point (None: no region)."""
        r = int(self.region_at(np.array([x]), np.array([z]))[0])
        return self.table.regions[r] if r >= 0 else None

    def palette_at(self, x: float, z: float) -> dict:
        """The house palette at one point, as the game's WorldRegions.house_palette: the settlement's when the cell
        belongs to one, else the default of the cell's region, else {} (no region). Keys: main, second, share,
        stone, kit_wall, kit_roof, settlement (id or -1), region (table index)."""
        sid = int(self.settlement_at(np.array([x]), np.array([z]))[0])
        if sid >= 0 and "main" in self.settlements[sid]:
            s = self.settlements[sid]
            out = {k: s[k] for k in PALETTE_KEYS}
            out.update(settlement=sid, region=int(s.get("region", -1)))
            return out
        r = int(self.region_at(np.array([x]), np.array([z]))[0])
        if r < 0:
            return {}
        out = dict(self.defaults.get(r) or region_default(self.table, r))
        out.update(settlement=-1, region=r)
        return out

    # -- settlements -----------------------------------------------------------------------------------------------
    def set_settlements(self, settlements: list) -> None:
        """Keep the world's settlements (find_settlements, palettes filled in) and give every cell to the settlement
        with the nearest footprint point within CELL_REACH (S2 item 6). Ids are list positions."""
        self.settlements = list(settlements)
        self.settlement = np.full((self.nz, self.nx), -1, np.int32)
        pts, own = [], []
        for k, s in enumerate(self.settlements):
            s["id"] = k
            fp = np.asarray(s.get("footprint", np.zeros((0, 2))), np.float64).reshape(-1, 2)
            if len(fp):
                pts.append(fp)
                own.append(np.full(len(fp), k, np.int32))
        if not pts:
            return
        tree = cKDTree(np.vstack(pts))
        owner = np.concatenate(own)
        gx = self.x0 + (np.arange(self.nx) + 0.5) * CELL
        gz = self.z0 + (np.arange(self.nz) + 0.5) * CELL
        X, Z = np.meshgrid(gx, gz)
        d, k = tree.query(np.column_stack([X.ravel(), Z.ravel()]), distance_upper_bound=CELL_REACH)
        ok = np.isfinite(d)
        flat = self.settlement.ravel()
        flat[ok] = owner[k[ok]]
        self.settlement = flat.reshape(self.nz, self.nx)

    # -- world.json ----------------------------------------------------------------------------------------------
    def manifest(self, route_s=None, route_region_idx=None, source: str = "builder") -> dict:
        """world.json "regions" (S5). route_region_idx: the table region index of every route sample (region_at(route.x,
        route.z)) and route_s their route distances (default: sample * SPACING): they make "runs" ([] without them).
        "list" holds only the regions that appear (grid, runs, settlements) in table order, and every region number
        in the block is an index into it. Runs: [[s0, s1, i]] covering 0 .. the route's length, each run's s1 the
        next run's s0. Settlements: s0 / s1 = the route distances of the first and last built-up samples of the
        settlement's first stretch (s0 > s1: it crosses a loop's lap line)."""
        t = self.table
        ridx = None if route_region_idx is None else np.asarray(route_region_idx, np.int64).ravel()
        present = set(int(v) for v in np.unique(self.region) if v >= 0)
        if ridx is not None:
            present |= set(int(v) for v in np.unique(ridx) if v >= 0)
        for s in self.settlements:
            if int(s.get("region", -1)) >= 0:
                present.add(int(s["region"]))
        order = sorted(present)
        if len(order) > 254:
            raise ValueError("more than 254 regions in one world")
        remap = {r: k for k, r in enumerate(order)}
        lst = []
        for r in order:
            rec = t.regions[r]
            d = self.defaults.get(r) or region_default(t, r)
            lst.append({"id": rec["id"], "name": rec["name"], "stone": d["stone"],
                        "moor_line": float(rec["moor_line"]), "tree_limit": float(rec["tree_limit"]),
                        "arable_max": float(rec["arable_max"]),
                        "stock_arable": round(float(t.vector("stock_arable")[r]), 4),
                        "arable_mix": _shares(rec["arable_mix"], WEIGHTS["arable_mix"]),
                        "farm": _shares(rec["farm"], WEIGHTS["farm"]),
                        "church": _shares(rec["church"], WEIGHTS["church"]),
                        "default": {"main": d["main"], "second": d["second"], "share": d["share"], "stone": d["stone"]}})
        runs = []
        if ridx is not None and len(ridx):
            s = (np.arange(len(ridx)) * SPACING if route_s is None else np.asarray(route_s, np.float64).ravel())
            for v, a, b in value_runs(ridx, s):
                runs.append([a, b, remap.get(int(v), -1)])
        setl = []
        for k, s in enumerate(self.settlements):
            rg = int(s.get("region", -1))
            setl.append({"id": k, "s0": round(float(s["s0"]), 1), "s1": round(float(s["s1"]), 1),
                         "x": round(float(s["x"]), 1), "z": round(float(s["z"]), 1),
                         "core_r": round(float(s["core_r"]), 1), "size": s["size"], "region": remap.get(rg, -1),
                         "main": int(s["main"]), "second": int(s["second"]), "share": float(s["share"]),
                         "stone": s["stone"], "kit_wall": int(s["kit_wall"]), "kit_roof": int(s["kit_roof"]),
                         "length": round(float(s.get("length", 0.0)), 1)})
        lut = np.full(len(t.regions) + 1, 255, np.uint8)       # table index -> list index; the last slot is -1
        lut[np.array(order, np.int64)] = np.arange(len(order))
        g = lut[np.where(self.region >= 0, self.region, len(t.regions)).astype(np.int64)]
        st = np.where(self.settlement >= 0, self.settlement, 65535).astype("<u2")
        return {"version": 1, "source": source, "override": self.override, "list": lst, "runs": runs,
                "settlements": setl,
                "grid": {"x0": self.x0, "z0": self.z0, "cell": CELL, "nx": self.nx, "nz": self.nz,
                         "region": base64.b64encode(np.ascontiguousarray(g).tobytes()).decode("ascii"),
                         "settlement": base64.b64encode(np.ascontiguousarray(st).tobytes()).decode("ascii")}}


def _shares(w: dict, keys) -> dict:
    tot = sum(float(w.get(k, 0.0)) for k in keys)
    return {k: round(float(w.get(k, 0.0)) / tot, 4) for k in keys}


def value_runs(values, s) -> list:
    """Run-length encode per-sample values along the route: [(value, s0, s1), ...] with s0 the route distance of
    a run's first sample and s1 the next run's s0 (the last run ends at the last sample), rounded to 0.1 m. Also
    for world.json roadside "pasture_left" / "pasture_right" ([[s0, s1, code]] = [[a, b, v] for v, a, b in ...])."""
    v = np.asarray(values).ravel()
    s = np.asarray(s, np.float64).ravel()
    n = len(v)
    if n == 0:
        return []
    starts = np.concatenate([[0], np.flatnonzero(v[1:] != v[:-1]) + 1])
    ends = np.concatenate([starts[1:], [n - 1]])
    return [(v[a].item(), round(float(s[a]), 1), round(float(s[b]), 1)) for a, b in zip(starts, ends)]


def dominant(ridx) -> int:
    """The commonest region index (>= 0) in an array (ties: the lower index); -1 when there is none."""
    r = np.asarray(ridx, np.int64).ravel()
    r = r[r >= 0]
    if not len(r):
        return -1
    return int(np.argmax(np.bincount(r)))


def legacy_style(table: RegionTable, idx: int) -> str:
    """The old world-wide "style" (stone / brick / render) from a region's village weights (S3: build.py style)."""
    w = table.weights(idx, "village", FINISHES)
    score = {"stone": w[FIN_STONE], "brick": w[FIN_RED] + w[FIN_YELLOW], "render": w[FIN_LIGHT]}
    return max(("stone", "brick", "render"), key=lambda k: score[k])   # ties: the earlier in this order


# ---- settlements ---------------------------------------------------------------------------------------------

def _runs(mask) -> list:
    """(start, end) index pairs (end exclusive) of True runs."""
    m = np.concatenate([[False], np.asarray(mask, bool), [False]]).astype(np.int8)
    d = np.diff(m)
    return list(zip(np.flatnonzero(d == 1).tolist(), np.flatnonzero(d == -1).tolist()))


def _anchor_key(lat: float, lon: float) -> tuple:
    """(sha1, text) of a building's place, lat / lon to 4 decimals (~10 m), exactly as S2 item 3 writes it (so
    within 5 m west of Greenwich a longitude reads "-0.0000": anyone recomputing an anchor gets the same text)."""
    txt = f"{float(lat):.4f}|{float(lon):.4f}"
    return hashlib.sha1(txt.encode("ascii")).hexdigest(), txt


def _components(n: int, pairs: np.ndarray) -> np.ndarray:
    """Connected-component label per node (0 .. n-1) from an (m, 2) array of linked pairs."""
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import connected_components
    if n == 0:
        return np.zeros(0, np.int64)
    pairs = np.asarray(pairs, np.int64).reshape(-1, 2)
    g = coo_matrix((np.ones(len(pairs), np.int8), (pairs[:, 0], pairs[:, 1])), shape=(n, n))
    return connected_components(g, directed=False)[1].astype(np.int64)


def find_settlements_arrays(x, z, y, town_mask, duplicate, closed, street_points=(), buildings_xy=None,
                            buildings_latlon=None, urban_ctx_share=None, proj=None, grid=None,
                            spacing: float = SPACING, urban_at=None) -> list:
    """The settlements along a route from plain arrays (S2 items 1-6), so tools/add_regions.py can call it without a
    RoadsidePlan.

    x, z, y: route samples (route coordinates, every `spacing` m); town_mask: plan.town; duplicate: route.duplicate
    (a second pass of the road); closed: route.closed (a loop: runs either side of the lap line are one);
    street_points: [(junction sample index, (N, 2) points of the street's built-up part)]; buildings_xy /
    buildings_latlon: (M, 2) OSM building centroids (route coordinates / lat, lon), empty for procedural worlds;
    urban_ctx_share: per-sample share of mapped town land within 800 m (plan.URBAN_CTX) or None; proj: the route's
    gpx.Projection; grid: the world's RegionGrid (gives each settlement its region; -1 without it); urban_at: (x, z)
    -> that share at any point (find_settlements makes it from build.py's town raster) or None: with it, a settlement
    with a building cluster is a town by the share at its buildings, not along its run.

    Returns a list of dicts in route order (id = position): s0, s1 (route distances of the first stretch: first and
    last built-up sample), pieces ([[s0, s1], ...] every stretch), x, z (centre), lat, lon, alt (route height at the
    centre), core_r, size ("small" / "village" / "town"), buildings (the cluster's count, 0 without map buildings),
    length (m of built-up road, the longest stretch), anchor (text the palette is seeded from), region and
    footprint ((K, 2) points; RegionGrid.set_settlements uses it, the manifest leaves it out)."""
    x = np.asarray(x, np.float64)
    z = np.asarray(z, np.float64)
    y = np.asarray(y, np.float64)
    n = len(x)
    town = np.asarray(town_mask, bool)
    dup = (np.asarray(duplicate, np.float64) > 0.5) if duplicate is not None else np.zeros(n, bool)
    runs = _runs(town)
    if not runs:
        return []
    # 1. Built-up runs: one across a loop's lap line (houses.plan_landmarks gives them one id too), runs with under
    # FIRST_PASS_MIN m of first-pass road dropped (the way home of an out-and-back is not a village of its own, but a
    # village round the far turning point is, however much of its run is the way back).
    groups = [[r] for r in runs]
    if closed and len(runs) > 1 and runs[0][0] == 0 and runs[-1][1] >= n:
        groups = [[runs[-1], runs[0]]] + [[r] for r in runs[1:-1]]
    groups = [[(a, b) for a, b in g if int(np.count_nonzero(~dup[a:b])) * spacing >= FIRST_PASS_MIN] for g in groups]
    groups = [g for g in groups if g]
    groups.sort(key=lambda g: min(a for a, _ in g))            # ordered by first sample
    if not groups:
        return []
    # 2. Footprints: the run's own (first-pass) samples, FRINGE m of road past each end, the side streets off it.
    P = np.column_stack([x, z])
    kf = int(round(FRINGE / spacing))
    feet, own_idx = [], []
    for g in groups:
        idx = [np.arange(a, b)[~dup[a:b]] for a, b in g]
        own = np.concatenate(idx) if idx else np.zeros(0, np.int64)
        start, end = g[0][0], g[-1][1]
        before = np.arange(start - kf, start)
        after = np.arange(end, end + kf)
        if closed:
            before, after = before % n, after % n
        else:
            before, after = before[before >= 0], after[after < n]
        pts = [P[own], P[before], P[after]]
        for j, sp in street_points or ():
            if any(a <= int(j) < b for a, b in g):
                pts.append(np.asarray(sp, np.float64).reshape(-1, 2))
        feet.append(np.vstack(pts))
        own_idx.append(own)
    # 3. Runs whose footprints come within MERGE m are one settlement (connected components of the "near" links).
    G = len(groups)
    trees = [cKDTree(f) for f in feet]
    lo = np.array([f.min(0) for f in feet])
    hi = np.array([f.max(0) for f in feet])
    links = []
    for a in range(G):
        for b in range(a + 1, G):
            if (lo[b] - hi[a] > MERGE).any() or (lo[a] - hi[b] > MERGE).any():
                continue
            d, _ = trees[a].query(feet[b], distance_upper_bound=MERGE)
            if np.isfinite(d).any():
                links.append((a, b))
    lab = _components(G, np.array(links, np.int64).reshape(-1, 2))
    comps = []
    for c in sorted(set(lab.tolist()), key=lambda c: int(np.flatnonzero(lab == c)[0])):
        comps.append([int(k) for k in np.flatnonzero(lab == c)])
    # Identity: all the map's buildings given (the world's map, which build.py fetches along the route's corridor),
    # linked within LINK m into clusters before anything is left out, so a cluster, its count and its anchor do not
    # depend on how much of the place this route passes: a journey section that sees only the end of a town, or a
    # road that clips it, counts the whole town as long as its map holds it.
    route_tree = cKDTree(P)
    B = np.zeros((0, 2)) if buildings_xy is None else np.asarray(buildings_xy, np.float64).reshape(-1, 2)
    BL = np.zeros((0, 2)) if buildings_latlon is None else np.asarray(buildings_latlon, np.float64).reshape(-1, 2)
    blab = _components(len(B), cKDTree(B).query_pairs(LINK, output_type="ndarray")) if len(B) else np.zeros(0, np.int64)
    bsize = np.bincount(blab) if len(blab) else np.zeros(0, np.int64)
    keys_cache: dict = {}

    def cluster_anchor(c):
        if c not in keys_cache:
            keys_cache[c] = min(_anchor_key(BL[k, 0], BL[k, 1]) for k in np.flatnonzero(blab == c))
        return keys_cache[c]
    ush = None if urban_ctx_share is None else np.asarray(urban_ctx_share, np.float64).ravel()
    out = []
    for comp in comps:
        gs = [groups[k] for k in comp]
        fp = np.vstack([feet[k] for k in comp])
        own = np.concatenate([own_idx[k] for k in comp])
        length = max(sum(b - a for a, b in g) for g in gs) * spacing
        # 5. Centre: the footprint point nearest the footprint centroid.
        cen = fp.mean(0)
        ci = int(np.argmin(((fp - cen) ** 2).sum(1)))
        cx, cz = float(fp[ci, 0]), float(fp[ci, 1])
        _, k_route = route_tree.query([cx, cz])
        alt = float(y[int(k_route)])
        lat, lon = (float(v) for v in proj.to_latlon(cx, cz))
        # 3. The settlement's cluster: the one with most buildings within NEAR_FOOTPRINT m of its footprint.
        cluster, count = -1, 0
        if len(B):
            box = ((B[:, 0] >= fp[:, 0].min() - NEAR_FOOTPRINT) & (B[:, 0] <= fp[:, 0].max() + NEAR_FOOTPRINT)
                   & (B[:, 1] >= fp[:, 1].min() - NEAR_FOOTPRINT) & (B[:, 1] <= fp[:, 1].max() + NEAR_FOOTPRINT))
            cand = np.flatnonzero(box)
            if len(cand):
                d, _ = cKDTree(fp).query(B[cand], distance_upper_bound=NEAR_FOOTPRINT)
                hit = cand[np.isfinite(d)]
                if len(hit):
                    cnt = np.bincount(blab[hit], minlength=len(bsize))
                    best = np.flatnonzero(cnt == cnt.max())
                    cluster = min((int(c) for c in best), key=lambda c: cluster_anchor(c)[0])   # ties: by place
                    count = int(bsize[cluster])
        if cluster >= 0:
            anchor = cluster_anchor(cluster)[1]
        else:   # no map buildings (procedural worlds): the centre, to 0.002 degrees
            anchor = f"{int(round(lat / 0.002)) * 0.002 + 0.0:.3f}|{int(round(lon / 0.002)) * 0.002 + 0.0:.3f}"
        # 4. Size.
        # Mapped town land: at the cluster's own buildings when the map's town raster is given (urban_at), so a road
        # that only clips a town reads it as the town it is; else along the run, as without buildings.
        if urban_at is not None and cluster >= 0:
            mem = np.flatnonzero(blab == cluster)
            urban = float(np.mean(urban_at(B[mem, 0], B[mem, 1]))) >= URBAN_CTX_SHARE
        else:
            urban = ush is not None and len(own) and float(np.mean(ush[own])) >= URBAN_CTX_SHARE
        if urban or length >= TOWN_RUN:
            size = "town"
        elif cluster >= 0:
            size = "town" if count >= TOWN_BUILDINGS else "small" if count <= SMALL_BUILDINGS else "village"
        else:
            size = "small" if length <= SMALL_RUN else "village"
        pieces = [[a * spacing, (b - 1) * spacing] for g in gs for a, b in g]
        region = int(grid.region_at(np.array([cx]), np.array([cz]))[0]) if grid is not None else -1
        out.append({"id": len(out), "s0": pieces[0][0], "s1": gs[0][-1][1] * spacing - spacing,
                    "pieces": pieces, "x": cx, "z": cz, "lat": lat, "lon": lon, "alt": alt,
                    "core_r": float(np.clip(0.35 * length / 2.0, CORE_MIN, CORE_MAX)), "size": size, "buildings": count,
                    "length": float(length), "anchor": anchor, "region": region, "footprint": fp})
    return out


def _urban_share(urban_ctx, route):
    """Per-sample share of mapped town land from what build.py has: None, a per-sample array, or its town_ctx tuple
    (share raster, origin x, origin z, resolution; landcover.town_context over the base map)."""
    if urban_ctx is None:
        return None
    if isinstance(urban_ctx, tuple) and len(urban_ctx) == 4:
        share, ox, oz, res = urban_ctx
        share = np.asarray(share)
        c = np.clip(np.round((np.asarray(route.x) - ox) / res).astype(int), 0, share.shape[1] - 1)
        r = np.clip(np.round((np.asarray(route.z) - oz) / res).astype(int), 0, share.shape[0] - 1)
        return share[r, c].astype(np.float64)
    a = np.asarray(urban_ctx, np.float64).ravel()
    if len(a) != route.n:
        raise ValueError("urban_ctx must be None, build.py's town_ctx tuple or one share per route sample")
    return a


def _urban_sampler(urban_ctx):
    """(x, z) -> share of mapped town land from build.py's town_ctx tuple (nearest raster pixel, held to the raster),
    or None for anything else (a per-sample array cannot be read at a building)."""
    if not (isinstance(urban_ctx, tuple) and len(urban_ctx) == 4):
        return None
    share, ox, oz, res = urban_ctx
    share = np.asarray(share)

    def at(x, z):
        c = np.clip(np.round((np.asarray(x, np.float64) - ox) / res).astype(int), 0, share.shape[1] - 1)
        r = np.clip(np.round((np.asarray(z, np.float64) - oz) / res).astype(int), 0, share.shape[0] - 1)
        return share[r, c].astype(np.float64)
    return at


def find_settlements(route, plan, grid, streets=(), osm_buildings=(), urban_ctx=None) -> list:
    """The settlements of a route (S2): find_settlements_arrays fed from the builder's objects. streets: houses.streets_for
    ([(StreetRoute, StreetPlan, seed)]; the built-up part of each, as build.py's street tree); osm_buildings: osm.Building
    list; urban_ctx: build.py's town_ctx tuple, a per-sample share array or None."""
    n = route.n
    dup = getattr(route, "duplicate", None)
    street_points = []
    for sr, sp, _sd in streets or ():
        k = int(sr.town_len / SPACING) + 1
        street_points.append((int(sp.i_junction), np.column_stack([sr.x, sr.z])[:k]))
    if len(osm_buildings):
        bxy = np.array([b.pts.mean(0) for b in osm_buildings], np.float64)
        la, lo = route.proj.to_latlon(bxy[:, 0], bxy[:, 1])
        bll = np.column_stack([la, lo])
    else:
        bxy = bll = np.zeros((0, 2))
    return find_settlements_arrays(route.x, route.z, route.y, plan.town, dup if dup is not None else np.zeros(n),
                                   bool(route.closed), street_points, bxy, bll, _urban_share(urban_ctx, route),
                                   route.proj, grid=grid, urban_at=_urban_sampler(urban_ctx))


# ---- palettes ------------------------------------------------------------------------------------------------

def _seed(text: str) -> int:
    return int.from_bytes(hashlib.sha1(text.encode("utf-8")).digest()[:8], "little")


def _pick(w: np.ndarray, u: float) -> int:
    """Weighted pick with one uniform draw u in [0, 1); -1 when nothing has weight."""
    w = np.asarray(w, np.float64)
    tot = float(w.sum())
    if tot <= 0.0:
        return -1
    c = np.cumsum(w) / tot
    return int(min(np.searchsorted(c, u, side="right"), len(w) - 1))


def _top(w: np.ndarray, _u: float = 0.0) -> int:
    """The heaviest entry, the first of equals (so ties go in FINISHES, STONES or kit order); -1 when nothing has
    weight. Takes (and ignores) a draw so it can stand in for _pick."""
    w = np.asarray(w, np.float64)
    if not len(w) or float(w.max()) <= 0.0:
        return -1
    return int(np.argmax(w))


def _palette(table: RegionTable, idx: int, size: str, anchor: str, alt=None, wall_from=None,
             leading: bool = False) -> dict:
    """S2 palette: five draws in a fixed order (main, second, stone, kit wall, kit roof), whatever the weights.
    leading (a region's default look): no draws, the heaviest weight each time (_top), the same rules otherwise."""
    rec = table.regions[int(idx)]
    if leading:
        u, pick = np.zeros(5), _top
    else:
        u, pick = np.random.default_rng(_seed(f"{rec['id']}|{size}|{anchor}")).random(5), _pick
    w = table.weights(idx, "town" if size == "town" else "village", FINISHES)
    if alt is not None and wall_from is not None and float(alt) > float(wall_from):
        w[FIN_STONE] *= 1.5                      # above the wall line the village is stone-built more often
    w = w / w.sum()
    top = np.sort(w)[::-1]
    p = w if top[0] - top[1] <= 0.15 else w ** 2
    main = pick(p, u[0])
    rest = w.copy()
    rest[main] = 0.0
    second = pick(rest, u[1])
    if second < 0:
        second = main
    stone = STONES[pick(table.weights(idx, "stones", STONES), u[2])]
    # Legacy kit wall: the region's kit wall weights within the main finish's family (Cotswold stone for cots, gritstone
    # for the other stones), else that family's first finish.
    kw = table.weights(idx, "kit_wall")
    fam = KIT_FAMILY[main]
    if main == FIN_STONE:
        pref = 6 if stone == "cots" else 9
        if kw[pref] > 0:
            kit_wall = pref
        else:
            k = pick(kw[list(fam)], u[3])
            kit_wall = fam[k] if k >= 0 else pref
    else:
        k = pick(kw[list(fam)], u[3])
        kit_wall = fam[k] if k >= 0 else fam[0]
    kit_roof = max(0, pick(table.weights(idx, "kit_roof"), u[4]))
    return {"main": int(main), "second": int(second), "share": SHARE.get(size, SHARE["village"]), "stone": stone,
            "kit_wall": int(kit_wall), "kit_roof": int(kit_roof)}


def palette(table: RegionTable, grid, s: dict) -> dict:
    """Fill a settlement's look in place (and return it): s["main"], ["second"] (FIN_* codes), ["share"] (of the
    houses outside the core that take the main finish), ["stone"], ["kit_wall"], ["kit_roof"]. Seeded by
    sha1(f"{region_id}|{size}|{anchor}"), never by the route seed: the same place gets the same look on every
    route. The stone finish counts 1.5 x above the region's wall line (grid.rule("wall_from") at the centre)."""
    idx = int(s.get("region", -1))
    if idx < 0:
        raise ValueError(f"settlement {s.get('id')} has no region (palette needs a British world's RegionGrid)")
    wf = None
    if s.get("alt") is not None:
        if grid is not None and "x" in s and "z" in s:
            wf = float(grid.rule("wall_from", np.array([s["x"]]), np.array([s["z"]]))[0])
        else:
            wf = float(table.regions[idx]["wall_from"])
    s.update(_palette(table, idx, s["size"], s["anchor"], alt=s.get("alt"), wall_from=wf))
    return s


def region_default(table: RegionTable, idx: int) -> dict:
    """The look of houses outside every settlement in a region, and the stone of every wall there: the region's
    leading look, not a draw. main = the heaviest "village" finish (ties in FINISHES order), second = the heaviest of
    the rest (main when nothing else has weight), stone = the heaviest stone (ties in STONES order), kit wall and roof
    the heaviest by the same rule within the main family; share as a village."""
    return _palette(table, idx, "village", "default", leading=True)


# ---- journeys: one look per settlement across a cut ----------------------------------------------------------

# What a settlement record takes from its neighbour section's record of the same place (size and core with the look:
# the game reads them together; length so a place cut twice keeps the longest run's record all the way along).
RECONCILE_KEYS = ("size", "core_r", "main", "second", "share", "stone", "kit_wall", "kit_roof", "length")


def _section_cells(block: dict, offset, ref) -> tuple:
    """(global cell column, global cell row, settlement id) of every cell of a world.json regions block that belongs
    to a settlement. offset: the section's plane offset (journey "offset"); ref: (x, z) of the first section's grid
    origin in the plane. Sections' grids sit on one lattice (their frames differ by whole terrain tiles)."""
    g = block["grid"]
    nx, nz, cell = int(g["nx"]), int(g["nz"]), float(g["cell"])
    st = np.frombuffer(base64.b64decode(g["settlement"]), "<u2").reshape(nz, nx)
    fi = (float(g["x0"]) + float(offset[0]) - ref[0]) / cell
    fj = (float(g["z0"]) + float(offset[1]) - ref[1]) / cell
    di, dj = int(round(fi)), int(round(fj))
    if abs(fi - di) > 1e-3 or abs(fj - dj) > 1e-3:
        raise ValueError("journey sections' region grids are not on one lattice")
    j, i = np.nonzero(st != 65535)
    return i + di, j + dj, st[j, i].astype(np.int64)


def reconcile_sections(blocks: list, offsets: list, log=print) -> int:
    """Give a settlement both neighbouring journey sections see one look. Each section finds its
    settlements on its own stretch of road, so a town cut at a section end (or a cut a few hundred m past its edge)
    can come out a town on one side and a village on the other, with another palette; the cells either side of the
    cut would then disagree. For each cut, the settlements of the two sections that share grid cells are paired
    (each the other's best partner by shared cells; ties to the lower id), and both take the record of the one that
    saw the longer built-up run ("length"; a tie goes to the earlier section): RECONCILE_KEYS are copied into the
    other. Cells, ids, centres and route distances stay each section's own.

    blocks: each section's world.json "regions" (None: a section without one, skipped), in journey order, changed
    in place; offsets: each section's plane offset (ox, oz). Returns the number of records changed."""
    live = [k for k, b in enumerate(blocks) if isinstance(b, dict) and b.get("grid") and b.get("settlements")]
    if len(live) < 2:
        return 0
    g0 = blocks[live[0]]["grid"]
    ref = (float(g0["x0"]) + float(offsets[live[0]][0]), float(g0["z0"]) + float(offsets[live[0]][1]))
    cells = {k: _section_cells(blocks[k], offsets[k], ref) for k in live}
    changed = 0
    for ka, kb in zip(live[:-1], live[1:]):
        if kb != ka + 1:
            continue
        ia, ja, sa = cells[ka]
        ib, jb, sb = cells[kb]
        # cells both sections give to a settlement: (id in a, id in b) and how many cells each pair shares
        width = int(max(ia.max(initial=0), ib.max(initial=0)) - min(ia.min(initial=0), ib.min(initial=0)) + 3)
        base = int(min(ia.min(initial=0), ib.min(initial=0))) - 1
        key_a = (ja.astype(np.int64) * width) + (ia - base)
        key_b = (jb.astype(np.int64) * width) + (ib - base)
        _, pa, pb = np.intersect1d(key_a, key_b, assume_unique=True, return_indices=True)
        if not len(pa):
            continue
        pairs, counts = np.unique(np.column_stack([sa[pa], sb[pb]]), axis=0, return_counts=True)
        best_a, best_b = {}, {}
        for (a, b), c in zip(pairs.tolist(), counts.tolist()):     # pairs sorted by (a, b): ties go to lower ids
            if c > best_a.get(a, (0, -1))[0]:
                best_a[a] = (c, b)
            if c > best_b.get(b, (0, -1))[0]:
                best_b[b] = (c, a)
        ra, rb = blocks[ka]["settlements"], blocks[kb]["settlements"]
        for a in sorted(best_a):
            c, b = best_a[a]
            if best_b.get(b, (0, -1))[1] != a or not (0 <= a < len(ra) and 0 <= b < len(rb)):
                continue
            A, Bn = ra[a], rb[b]
            win, lose, wk = (A, Bn, ka) if float(A.get("length", 0.0)) >= float(Bn.get("length", 0.0)) else (Bn, A, kb)
            if all(lose.get(k) == win.get(k) for k in RECONCILE_KEYS if k in win):
                continue
            log(f"  Cut {ka + 1}: settlement {a} of section {ka + 1} and {b} of section {kb + 1} ({c} shared cells) "
                f"take section {wk + 1}'s look: {win['size']}, {FINISHES[int(win['main'])]} / "
                f"{FINISHES[int(win['second'])]}, {win['stone']} stone (was {lose['size']}, "
                f"{FINISHES[int(lose['main'])]} / {FINISHES[int(lose['second'])]}, {lose['stone']})")
            for k in RECONCILE_KEYS:
                if k in win:
                    lose[k] = win[k]
            changed += 1
    return changed
