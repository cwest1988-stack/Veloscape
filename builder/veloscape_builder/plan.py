"""Procedural roadside plan: what lines each side of the road, decided from the terrain.

The rules are written up for the owner in docs/roadside_rules.md (with the sources behind them).
Nothing here comes from map data except where the villages and towns are (OSM buildings, and housing land
where the map hasn't drawn the houses) and the map's land use beside the road.

1. Settings. Every route sample gets one of five settings (per side, both sides usually agree):
     VILLAGE   villages and towns (from the map) - house frontage, pavements, street lights
     LANE      the "rural" country lane: tall untrimmed hedgerows (walls on steep ground in stone
               country), lots of hedgerow trees, narrow verges, the odd farm close to the road
     FARMLAND  open enclosed farmland on flatter, lower ground: lower flail-trimmed hedges (walls
               on high ground in stone country), wider verges, regular field gates, few trees,
               sheep or cattle in the pasture
     WOOD      long gentle gradients now and then: clumped woodland, edge open / wire / old wall
     MOOR      above the upland line: open unfenced road with loose sheep, cattle grids where the
               fences end, snow poles above 400 m; walled where it's steep
   Settings run for at least MIN_SETTING metres, so nothing flickers.

2. Transitions (every pair that can meet has one):
     -> MOOR        the last MOOR_FRINGE m before (and after) open moor is walled rough pasture
                    (hedges give way to walls), then the last wall ends at a cattle grid with a
                    bypass gate beside it and a "cattle grid" warning sign before it, and a "sheep"
                    sign just after it.
     -> WOOD        hedgerow trees thicken over WOOD_RAMP m before a wood (and thin out after it),
                    and the wood's depth tapers in at both ends, so the canopy closes gradually.
     -> VILLAGE     the VILLAGE_FRINGE m outside a village gets scattered houses set back behind
                    garden walls, hedges or fences, trimmed hedges, a footway on one side for the
                    last FOOTWAY m (street lights follow it), speed / name signs at the edge, and
                    the first houses inside the village are detached or semis before the terraces.
     LANE<->FARM    the hedge trim and the number of hedgerow trees ease over TRIM_BLEND m, and the
                    boundary changes at a field corner.
   The boundary itself always changes at a stretch break (a field corner), never mid-field.

3. Details: field gates (some open), stiles with public-footpath fingerposts, post boxes, grit
   bins at steep junctions, livestock, snow poles, warning signs. See place_gates / props.

4. British worlds (regions, backlog V-011, docs/british_regions.md S3): the building region of each
   sample decides the moor line, whether a wood can grow, and the boundary and the stock behind it by
   height: hedges below the region's hedge line, walls in its stone above its wall line, ditches in the
   Fens, no drystone walls at all where the region has none. Each field stretch and moor run then draws
   from its own seeded stream (not the plan's one stream), so changing one region's values changes the
   boundaries in that region and at most one stretch beyond it. Without regions (not British) every
   rule and every draw is exactly as before.

The plan is route-wide (per 2 m route sample, per side), so every terrain tile agrees on it.
"""
from __future__ import annotations

import numpy as np
from scipy.ndimage import gaussian_filter1d, maximum_filter1d, uniform_filter1d
from scipy.spatial import cKDTree

from .gpx import SPACING
from .noise import smoothstep

# Boundary codes (match roadside.BARRIER_KINDS).
NONE, WALL, FENCE, HEDGE, WIRE = 0, 1, 2, 3, 4
KIND_NAMES = {WALL: "wall", FENCE: "fence", HEDGE: "hedge", WIRE: "wire"}
# Settings (exported to world.json roadside.settings; 1-4 share their numbers with the zones).
LANE, VILLAGE, WOOD, MOOR, FARM = 1, 2, 3, 4, 5
SETTING_NAMES = ["none", "lane", "village", "wood", "moor", "farmland"]
# Pasture behind a field boundary.
ARABLE, SHEEP, CATTLE = 0, 1, 2

TOWN_BUILDINGS = 3.0     # OSM buildings within 50 m per 100 m of road that make it a village
# Houses on one side only (owner, 10 Dec 2026: "can have houses on one side and field on the other if map has that"):
# a side of a built-up stretch with at most ONE_SIDE_MAX of its own buildings per 100 m, and under ONE_SIDE_SHARE of the
# other side's, for at least ONE_SIDE_MIN m, is fields (the other side keeps its houses).
ONE_SIDE_MAX = 0.8
ONE_SIDE_SHARE = 0.2
ONE_SIDE_MIN = 80.0
# Open field frontages, no hedge, wall or fence (owner, 10 Dec 2026: "doesnt always need to be a hedge or fence, can
# have open field"): weights beside the hedge / wall / wire / fence ones in _pick_boundary.
OPEN_FARM = (0.25, 0.75)  # farmland: base + more on flat low ground
OPEN_LANE = 0.10
# Town parks, riversides and seafronts (owner, 10 Dec 2026, on the Roker finish drawn as hedged farmland): a side whose
# map land use 12-50 m out is mostly town / park / beach / the sea, without frontage houses, is not countryside. It
# keeps the lane setting but gets railings, low walls or nothing (the sea side: open), no crops, gates or stock.
URBAN_PROBE = (12.0, 25.0, 40.0, 55.0)  # m beyond the road edge
URBAN_SHARE = 0.5
URBAN_MIN = 150.0        # m: shortest such stretch
URBAN_RES = 5.0          # m: land-use raster for the probes
URBAN_CTX = 800.0        # m: square round the road in which ...
URBAN_CTX_SHARE = 0.25   # ... this much mapped town land makes a riverside / unmapped scrap town parkland, not fields
# Houses on housing estates the map hasn't drawn (backlog V-015; Chris, 19 Dec 2026, after a 9 km loop through
# Sunderland's suburbs: "hardly any houses where rendered, why?"). The map has the estates' streets and their housing
# land (landuse=residential, osm.is_housing) but few house outlines, so TOWN_BUILDINGS found almost nothing built-up
# and the rest became lawns and railings. A side of the road is built-up as well where housing land covers
# HOUSING_SHARE of its URBAN_PROBE points, averaged over 100 m, with the outline rule's 60 m vote and 200 m gap
# joining, for at least HOUSING_MIN m (housing_runs), and only in an estate whose houses the map hasn't drawn
# (housing_gate). Measured on 7 offline Durham / Northumberland routes, every world's street map and the loop:
HOUSING_SHARE = 0.5      # over half the 12-55 m band (a garden and a house); 0.4 or 0.6 move the loop's 5.7 km by 0.25
HOUSING_MIN = 250.0      # m: 95% of residential polygons with at most 3 buildings (399) are shorter than 209 m
HOUSING_CTX = URBAN_CTX  # m: square round the point in which ...
HOUSING_CTX_SHARE = 0.25  # ... this much of the land (not the sea, a river or a lake) is housing land: an estate.
                          # Inland towns 0.28-0.84, Weardale and Rookhope 0.06-0.21 (measured on the whole square)
HOUSING_UNDRAWN = 0.3    # ... and this much of it undrawn: the loop 0.5-1, Bishop Auckland 0.8-1, Morpeth, Hexham <0.15
# Only on a street a house can front: not a trunk road or motorway (junctions.ROAD_RANK 8-9; estates back onto
# them behind a verge, the A167 at Durham and the loop's dual carriageway) and not a path or cycle track (its class's
# half width under HOUSING_HW_MIN, osm.HIGHWAY_HALF_WIDTH 1.0-1.7 m, route.class_half_width, whatever a width tag
# says; the C2C's old railway past Sunderland's estates). There the outline rule alone decides, as before.
HOUSING_RANK_MAX = 7
HOUSING_HW_MIN = 2.0
# A stretch built-up only by housing land is an estate of a town (houses.py: no cottages, no village church) where
# town land (URBAN) is URBAN_CTX_SHARE of the land in the ESTATE_TOWN_CELLS x HOUSING_CELL square round its middle;
# else it is a village whose houses the map hasn't drawn, dressed as any village of its length. Measured: the loop
# 0.64-0.67, Crimdon's estates 0.58, Whitehaven 0.50-0.55, Bishop Auckland 0.33; Wolsingham 0.19, Langwathby (an Eden
# Valley village, C2C s04) 0.09
ESTATE_TOWN_CELLS = 11   # 1.76 km
HOUSING_BARE_R = 40.0    # m: housing land with no outline centre this near is undrawn (2-3 house plots)
HOUSING_CELL = HOUSING_CTX / 5   # m: the square is counted in 5 x 5 cells (on the journey's own plane, route.proj
                                 # ox / oz, so the sections of a journey judge the same estate alike) ...
HOUSING_CELL_RES = 20.0  # m: ... at points this far apart
HOUSING_GAP_EMPTY = 0.5  # housing_runs: a gap this much of whose points have no probe on housing land stays open
                         # (the loop's school frontage 0.65; an estate behind a verge 0)
HOUSING_RES = URBAN_RES  # m: housing land raster for the probes ...
HOUSING_BLOCK = 512.0    # m: ... made in blocks this size, only where probes fall (any length of route)
MIN_SETTING = 400.0      # m: shortest run of lane / farmland / moor (woods MIN_WOOD)
MIN_WOOD = 300.0
MOOR_HYST = 8.0          # m of height either side of the upland line before the road counts as moor
MOOR_FRINGE = 250.0      # m of walled rough pasture before / after open moor
UPLAND_SHEEP = 0.85      # British worlds: sheep share of grazing above arable_max at the moor line (cattle the rest)
WOOD_RAMP = 150.0        # m over which hedgerow trees thicken towards a wood
WOOD_TAPER = 60.0        # m over which a wood's depth closes in at its ends
VILLAGE_FRINGE = 250.0   # m outside a village with scattered houses
SMALL_VILLAGE = 300.0    # m of built-up road: up to this it is a small village (cottages); larger villages and towns have none
FOOTWAY = 80.0           # m of one-sided footway outside a village edge
VERGE_P = 0.4            # share of built-up stretches with a grass verge between kerb and footway
VERGE_W = (1.2, 2.8)     # m: its width
TRIM_BLEND = 60.0        # m over which hedge trim / hedgerow-tree density ease between settings
GATE_CLEAR_ARM = 22.0    # m between a field gate and a junction mouth
GATE_CLEAR_BRIDGE = 25.0
GATE_CLEAR_END = 10.0    # m from the ends of a stretch (field corners)
FOREST_DEPTH = (38.0, 70.0)  # how far back from the road a roadside wood reaches (noisy)
SNOW_POLE_M = 400.0      # snow poles on open moor roads above this height
# Level ground beside the road (set_shelf): house plots stand level with the road, not down a bank.
TOWN_SHELF = 26.0        # m beyond the road edge kept level with the road in villages and towns
STEEP_SHELF = 13.0       # ... where the hillside falls or rises steeply across the road (terraces only)
SHELF_DROP = (3.0, 6.0)  # m of natural height difference 20 m from the road: full shelf .. steep shelf
FOOTWAY_SHELF = 4.0      # m of level ground under a footway outside a village (2 m pavement + room)
FRINGE_OFF = 2.6         # m: default boundary offset in front of a village-edge house (junctions.OFF)
TREE_RATE = {LANE: 0.085, FARM: 0.025, VILLAGE: 0.03, WOOD: 0.08, MOOR: 0.0}


class Gate:
    """An opening in the roadside boundary: a field gate (style "field"), a driveway ("drive", posts
    only) or a stile with a footpath fingerpost ("stile")."""
    __slots__ = ("s", "side", "width", "open", "kind", "swing", "style")

    def __init__(self, s, side, width, open_, kind, swing, style="field"):
        self.s, self.side, self.width, self.open, self.kind, self.swing = s, side, width, open_, kind, swing
        self.style = style


def _runs(mask):
    """(start, end) index pairs (end exclusive) of True runs."""
    m = np.concatenate([[False], np.asarray(mask, bool), [False]])
    d = np.flatnonzero(np.diff(m.astype(np.int8)))
    return list(zip(d[::2], d[1::2]))


def band(lo, hi, x):
    """smoothstep(lo, hi, x) that also takes lo == hi (a region whose hedge line is its wall line, S4: a step at
    that height, 0 below and 1 from it). noise.smoothstep divides by hi - lo."""
    lo = np.asarray(lo, np.float64)
    hi = np.asarray(hi, np.float64)
    x = np.asarray(x, np.float64)
    w = hi - lo
    t = np.where(w > 1e-6, np.clip((x - lo) / np.where(w > 1e-6, w, 1.0), 0.0, 1.0), (x >= lo).astype(np.float64))
    out = t * t * (3 - 2 * t)
    return float(out) if out.ndim == 0 else out


def _pick_u(p, u: float) -> int:
    """Weighted pick from weights p with one uniform u drawn beforehand (the British rules draw first and compare
    after, so a stretch always takes the same number of draws whatever the region's weights)."""
    p = np.asarray(p, np.float64)
    c = np.cumsum(p) / float(p.sum())
    return int(min(np.searchsorted(c, u, side="right"), len(p) - 1))


def housing_runs(share, spacing: float = SPACING, min_len: float = HOUSING_MIN, closed: bool = False) -> np.ndarray:
    """Built-up by housing land along one side of a road (V-015): share = the side's share of probes on housing land
    per point, `spacing` m apart. Averaged over 100 m and above HOUSING_SHARE, then smoothed as _town_mask smooths
    the outline rule (60 m majority vote, gaps under 200 m joined); runs still shorter than min_len are dropped
    (a farmhouse's garden mapped as residential is no village; side streets pass junctions.STREET_MIN, as the
    outline rule has no length for them). closed: a loop whose last point is its first; it is measured round the
    lap line, so an estate across the start / finish is one run.
    A gap where most points have no probe on housing land (HOUSING_GAP_EMPTY of them; the share is 0 where
    housing_gate fails too) is not joined: the map has something else beside the road there (a school's grounds, a
    green, a field), not an estate set back behind a verge (the loop's school frontage at km 4.0)."""
    share = np.asarray(share, np.float64)
    n = len(share)
    if not n or not (share > 0).any():
        return np.zeros(n, bool)
    if closed and n > 2:
        m = _housing_runs_ring(share[:-1], spacing, min_len)
        return np.r_[m, m[:1]]
    m = uniform_filter1d(share, max(1, int(100 / spacing)), mode="nearest") >= HOUSING_SHARE
    m = uniform_filter1d(m.astype(np.float64), max(1, int(60 / spacing)), mode="nearest") > 0.5
    for a, b in _runs(~m):
        if a > 0 and b < len(m) and (b - a) * spacing < 200.0 and not _empty(share[a:b]):
            m[a:b] = True
    for a, b in _runs(m):
        if (b - a) * spacing < min_len:
            m[a:b] = False
    return m


def _empty(share) -> bool:
    """A gap in housing_runs with no housing land in it."""
    return bool(np.mean(share <= 0.0) >= HOUSING_GAP_EMPTY)


def _housing_runs_ring(share, spacing, min_len):
    """housing_runs round a loop (share has no repeated last point): filtered wrapped, and the gaps and runs
    measured across the lap line (the arrays are turned to start where one ends, then turned back)."""
    m = uniform_filter1d(share, max(1, int(100 / spacing)), mode="wrap") >= HOUSING_SHARE
    m = uniform_filter1d(m.astype(np.float64), max(1, int(60 / spacing)), mode="wrap") > 0.5
    for fill, short in ((True, 200.0), (False, min_len)):
        # join gaps under 200 m (with housing land in them), then drop runs under min_len
        if m.all() or not m.any():
            break
        k = int(np.flatnonzero(m == fill)[0])         # start on a `fill` sample: no run of the other kind is cut
        r, sh = np.roll(m, -k), np.roll(share, -k)
        for a, b in _runs(r if not fill else ~r):
            if (b - a) * spacing < short and (not fill or not _empty(sh[a:b])):
                r[a:b] = fill
        m = np.roll(r, k)
    return m


class RoadsidePlan:
    SPACING = SPACING
    def __init__(self, route, seed: int, style: str, upland_m: float, osm_buildings=(), log=print, cover=None, water=None,
                 regions=None):
        """regions (British worlds only; None = everything exactly as before): {"idx": region index per route sample
        (regions.RegionGrid.region_at), "table": regions.RegionTable, "grid": the world's RegionGrid, "moor_line": m per
        sample (the region's blurred moor line, or upland_m everywhere when --upland was given)}. upland_m stays a
        number for old readers: the median of the moor line in a British world."""
        self.route = route
        self.seed = seed
        self.style = style
        self.upland_m = upland_m
        self.log = log
        self.water = water          # (V-013: village-edge houses keep out of the water the game draws)
        n = route.n
        self.rng = np.random.default_rng([seed & 0xFFFFFFFF, 0xB0DA])
        self.regions = regions
        self.region_walls = None    # (British) the region's own `walls` per sample (scatter: no walls where it is 0)
        self._bank = None           # (British) samples whose stretch has the region's "bank" lowland (Cornish hedges)
        if regions is not None:
            self._region_rules()
        self._cover = cover
        self._hblocks = {}                          # housing land raster blocks (housing_at)
        self._hcells = {}                           # housing / undrawn counts per HOUSING_CELL (housing_gate)
        # map building centres, one tree for the outline rule, its sides and the undrawn-estate test
        self._bcentres = np.array([b.pts.mean(0) for b in osm_buildings]) if len(osm_buildings) else np.zeros((0, 2))
        self._btree = cKDTree(self._bcentres) if len(self._bcentres) else None
        self.town = self._town_mask(osm_buildings)
        self.town_side = self._town_sides(osm_buildings)   # (2, n): built-up on that side (houses there)
        # Housing land without outlines (V-015) adds its own built-up sides; where it adds nothing, both are as before.
        self.outline_town, self.outline_side = self.town, self.town_side
        self.housing_side = self._housing_sides()   # (2, n): built-up by housing land on that side
        self.town, self.town_side = self._with_housing(self.town, self.town_side, self.housing_side,
                                                       bool(getattr(route, "closed", False)))
        self._sided()
        self.urban_open, self.sea_side = self._urban_sides(cover, water)   # (2, n): town park / seafront, sea beside
        self._features()
        self.kind = np.zeros((2, n), np.int8)       # boundary per side (si 0 = left / side -1)
        self.forest = np.zeros((2, n), bool)
        self.setting = np.zeros((2, n), np.int8)
        self.pasture = np.zeros((2, n), np.int8)
        self.stretch_id = np.zeros((2, n), np.int32)
        self.gates: list[Gate] = []
        self.grids: list[dict] = []                 # cattle grids {s, gate_side}
        self.props: list[dict] = []                 # street furniture for furniture.json
        self.fringe_plots: list[tuple] = []         # village-fringe houses (s, side, w, depth, setback, frontage)
        self.footways: list[list] = []              # one-sided footways [s0, s1, side]
        self.shelf = np.zeros((2, n))               # m of level ground beyond the road edge (set_shelf)
        self.verge = self._verges(seed)             # m of grass verge between kerb and footway (towns)
        self._gate_s, self._gate_w, self._gate_l = {}, {}, {}
        self._settings()
        self._boundaries()
        self._blends()
        self._report()

    # -- inputs -------------------------------------------------------------------
    def _region_rules(self):
        """Per-sample region values the British rules read (S3): the blurred height limits (they blend over ~3 km at
        a region edge, regions.RegionGrid.rule) and, for the categorical ones (walls, lowland, stock ...), the record
        of the sample's own region. A sample without a region (none in a British world's grid, which gives the sea and
        the borders a national record) takes its nearest neighbour's."""
        reg = self.regions
        route = self.route
        grid, table = reg["grid"], reg["table"]
        idx = np.asarray(reg["idx"], np.int64).ravel()
        if len(idx) != route.n:
            raise ValueError("plan regions: one region index per route sample is needed")
        ok = np.flatnonzero(idx >= 0)
        if not len(ok):
            raise ValueError("plan regions: no route sample has a region (not a British world)")
        if len(ok) < len(idx):
            at = np.arange(len(idx))
            pos = np.searchsorted(ok, at)
            after = ok[np.minimum(pos, len(ok) - 1)]
            before = ok[np.maximum(pos - 1, 0)]
            idx = idx[np.where(np.abs(before - at) <= np.abs(after - at), before, after)]
        self._ridx = idx
        self.table = table
        self.moor_line = np.asarray(reg["moor_line"], np.float64).ravel()
        x, z = np.asarray(route.x, np.float64), np.asarray(route.z, np.float64)
        self._lim = {f: grid.rule(f, x, z).astype(np.float64)
                     for f in ("hedge_top", "wall_from", "ditch_below", "tree_limit", "arable_max", "woodland")}
        safe = np.maximum(idx, 0)
        self.region_walls = np.where(idx >= 0, table.vector("walls")[safe], 0.0)

    def _rec(self, i):
        """The region record at route sample i (British worlds)."""
        return self.table.regions[int(self._ridx[int(np.clip(i, 0, len(self._ridx) - 1))])]

    def _town_mask(self, buildings) -> np.ndarray:
        route = self.route
        if not len(buildings):
            return np.zeros(route.n, bool)
        C, tree = self._bcentres, self._btree
        cnt = np.array([len(L) for L in tree.query_ball_point(np.column_stack([route.x, route.z]), r=50.0)],
                       np.float64)
        dens = uniform_filter1d(cnt, int(100 / SPACING), mode="nearest") / 2.0   # per 100 m (both sides)
        import os
        if os.environ.get("VELOSCAPE_TOWN_DEBUG"):     # route, counts and building centres for a look at the towns
            np.savez(os.environ["VELOSCAPE_TOWN_DEBUG"], x=route.x, z=route.z, cnt=cnt, dens=dens, C=C)
        town = dens > TOWN_BUILDINGS
        k = int(60 / SPACING)   # close small gaps and drop specks (a farm isn't a village)
        town = uniform_filter1d(town.astype(np.float64), k, mode="nearest") > 0.5
        # A village doesn't stop for a few tens of metres: join runs less than 200 m apart.
        for a, b in _runs(~town):
            if a > 0 and b < len(town) and (b - a) * SPACING < 200.0:
                town[a:b] = True
        return town

    def _town_sides(self, buildings) -> np.ndarray:
        """Per side, the built-up samples where that side has houses: plan.town, less the stretches where one side
        has (nearly) no buildings of its own while the other side does (fields there)."""
        route = self.route
        n = route.n
        out = np.stack([self.town.copy(), self.town.copy()])
        if not len(buildings) or not self.town.any():
            return out
        C, tree = self._bcentres, self._btree
        P = np.column_stack([route.x, route.z])
        idx = np.arange(n)
        a, b = np.maximum(idx - 2, 0), np.minimum(idx + 2, n - 1)
        tx, tz = route.x[b] - route.x[a], route.z[b] - route.z[a]
        cnt = np.zeros((2, n))
        for i, L in enumerate(tree.query_ball_point(P, r=50.0)):
            if not self.town[i] or not L:
                continue
            q = C[L]
            right = tx[i] * (q[:, 1] - route.z[i]) - tz[i] * (q[:, 0] - route.x[i]) > 0   # (scatter._route_side)
            cnt[1, i] = right.sum()
            cnt[0, i] = len(L) - right.sum()
        k = int(100 / SPACING)
        dens = np.stack([uniform_filter1d(c, k, mode="nearest") / 2.0 for c in cnt])   # per 100 m of road
        for si in range(2):
            bare = self.town & (dens[si] <= ONE_SIDE_MAX) & (dens[si] < ONE_SIDE_SHARE * dens[1 - si])
            bare = uniform_filter1d(bare.astype(np.float64), int(30 / SPACING), mode="nearest") > 0.5
            for r0, r1 in _runs(bare):
                if (r1 - r0) * SPACING >= ONE_SIDE_MIN:
                    out[si, r0:r1] = False
        return out

    # -- housing land (V-015) ------------------------------------------------------
    @property
    def has_housing(self) -> bool:
        """The map has housing land somewhere (so side streets test it too)."""
        if not hasattr(self, "_has_housing"):
            from .osm import is_housing
            areas = getattr(self._cover, "areas", ())
            self._has_housing = any(is_housing(a) for a in areas)
        return self._has_housing

    def _journey_shift(self):
        """(ox, oz): this world's offset on its journey's plane (0, 0 for a world of its own). The housing raster
        blocks and the estate cells are laid out on that plane, so neighbouring sections of a journey, which differ
        by whole terrain tiles, cut the map into the same squares and agree where they overlap."""
        proj = getattr(self.route, "proj", None)
        return float(getattr(proj, "ox", 0.0) or 0.0), float(getattr(proj, "oz", 0.0) or 0.0)

    def _land_at(self, px, pz) -> np.ndarray:
        """The map's land at these points, as the land-cover raster has it: landcover.LAND_HOUSING (housing land),
        LAND_WATER (the sea, a river or lake) or 0 (any other land, or none mapped). All 0 without map land use. The
        raster is made in HOUSING_BLOCK m blocks at HOUSING_RES m, each once, only where points fall."""
        px = np.asarray(px, np.float64)
        pz = np.asarray(pz, np.float64)
        out = np.zeros(px.shape, np.uint8)
        if not self.has_housing or not px.size:
            return out
        ox, oz = self._journey_shift()
        npx = int(np.ceil(HOUSING_BLOCK / HOUSING_RES)) + 1
        bi = np.floor((px + ox) / HOUSING_BLOCK).astype(np.int64)
        bj = np.floor((pz + oz) / HOUSING_BLOCK).astype(np.int64)
        for i, j in np.unique(np.column_stack([bi.ravel(), bj.ravel()]), axis=0):
            key = (int(i), int(j))
            r = self._hblocks.get(key)
            x0, z0 = key[0] * HOUSING_BLOCK - ox, key[1] * HOUSING_BLOCK - oz
            if r is None:
                r = self._hblocks[key] = self._cover.housing_codes(x0, z0, HOUSING_RES, npx, npx)
            sel = (bi == i) & (bj == j)
            c = np.clip(np.round((px[sel] - x0) / HOUSING_RES).astype(np.int64), 0, npx - 1)
            rr = np.clip(np.round((pz[sel] - z0) / HOUSING_RES).astype(np.int64), 0, npx - 1)
            out[sel] = r[rr, c]
        return out

    def housing_at(self, px, pz) -> np.ndarray:
        """Is the map's land at these points housing land, as the land-cover raster has it? All False without map land
        use."""
        from .landcover import LAND_HOUSING
        return self._land_at(px, pz) == LAND_HOUSING

    def _housing_cell(self, i: int, j: int):
        """(housing points, undrawn housing points, land points, town points) of HOUSING_CELL cell (i, j) on the
        journey's plane, counted at HOUSING_CELL_RES m. A housing point is undrawn with no outline centre within
        HOUSING_BARE_R. The sea, rivers and lakes are not land: a seafront estate is judged on its land, not on half a
        square of sea. Town points: housing land and the rest of the map's town land (estate_in_town)."""
        key = (i, j)
        c = self._hcells.get(key)
        if c is None:
            from .landcover import LAND_HOUSING, LAND_TOWN, LAND_WATER
            ox, oz = self._journey_shift()
            k = (np.arange(int(round(HOUSING_CELL / HOUSING_CELL_RES))) + 0.5) * HOUSING_CELL_RES
            gx, gz = np.meshgrid(i * HOUSING_CELL + k - ox, j * HOUSING_CELL + k - oz)
            land = self._land_at(gx.ravel(), gz.ravel())
            hs = land == LAND_HOUSING
            h = int(hs.sum())
            if not h or self._btree is None:
                bare = h
            else:
                d, _ = self._btree.query(np.column_stack([gx.ravel()[hs], gz.ravel()[hs]]),
                                         distance_upper_bound=HOUSING_BARE_R)
                bare = int(np.isinf(d).sum())
            c = self._hcells[key] = (h, bare, int((land != LAND_WATER).sum()), h + int((land == LAND_TOWN).sum()))
        return c

    def housing_gate(self, x, z) -> np.ndarray:
        """Per point: in an estate whose houses the map hasn't drawn. In the HOUSING_CTX square round the point (its
        cell and two cells each way) housing land covers HOUSING_CTX_SHARE of the land and HOUSING_UNDRAWN of it has
        no outlines. Where the map draws its houses the outline rule already knows the town (V-015 adds nothing
        there), and a strip of housing land in the country (a ribbon, a farm, a river bank) is no estate."""
        x = np.asarray(x, np.float64)
        z = np.asarray(z, np.float64)
        out = np.zeros(len(x), bool)
        if not self.has_housing or not len(x):
            return out
        ox, oz = self._journey_shift()
        ij = np.column_stack([np.floor((x + ox) / HOUSING_CELL), np.floor((z + oz) / HOUSING_CELL)]).astype(np.int64)
        keys, inv = np.unique(ij, axis=0, return_inverse=True)
        g = np.zeros(len(keys), bool)
        for k, (i, j) in enumerate(keys):
            h = bare = tot = 0
            for di in range(-2, 3):
                for dj in range(-2, 3):
                    ch, cb, ct, _ = self._housing_cell(int(i) + di, int(j) + dj)
                    h, bare, tot = h + ch, bare + cb, tot + ct
            g[k] = h > 0 and h >= HOUSING_CTX_SHARE * tot and bare >= HOUSING_UNDRAWN * h
        return g[np.asarray(inv).ravel()]

    def estate_in_town(self, x: float, z: float) -> bool:
        """Is this point of an estate in a town: town land (housing or other URBAN) on URBAN_CTX_SHARE of the land in
        the ESTATE_TOWN_CELLS x HOUSING_CELL square round it (on the journey's plane, as housing_gate)? A village
        whose houses the map hasn't drawn has its own housing land and fields round it."""
        ox, oz = self._journey_shift()
        i0, j0 = int(np.floor((x + ox) / HOUSING_CELL)), int(np.floor((z + oz) / HOUSING_CELL))
        r = ESTATE_TOWN_CELLS // 2
        land = town = 0
        for di in range(-r, r + 1):
            for dj in range(-r, r + 1):
                _, _, cl, ct = self._housing_cell(i0 + di, j0 + dj)
                land, town = land + cl, town + ct
        return town > 0 and town >= URBAN_CTX_SHARE * land

    def housing_share(self, x, z, half_width) -> np.ndarray:
        """(2, n): per side of a line of points (a route, or a side street's points) the share of its URBAN_PROBE
        points, measured beyond the road edge, on housing land, where the point is in an undrawn estate
        (housing_gate; 0 elsewhere). Side 0 is the left (-1), as everywhere."""
        x = np.asarray(x, np.float64)
        z = np.asarray(z, np.float64)
        n = len(x)
        out = np.zeros((2, n))
        if not self.has_housing or n < 2:
            return out
        idx = np.arange(n)
        a, b = np.maximum(idx - 2, 0), np.minimum(idx + 2, n - 1)
        tx, tz = x[b] - x[a], z[b] - z[a]
        L = np.maximum(np.hypot(tx, tz), 1e-6)
        nx, nz = -tz / L, tx / L                       # towards side +1 (scatter._route_side)
        hw = np.broadcast_to(np.asarray(half_width, np.float64), (n,))
        for si, sd in enumerate((-1.0, 1.0)):
            for off in URBAN_PROBE:
                d = hw + off
                out[si] += self.housing_at(x + nx * sd * d, z + nz * sd * d)
        out /= len(URBAN_PROBE)
        some = out.max(0) > 0
        if some.any():
            gate = np.zeros(n, bool)
            gate[some] = self.housing_gate(x[some], z[some])
            out[:, ~gate] = 0.0
        return out

    def _housing_sides(self) -> np.ndarray:
        """(2, n): where each side of the route is built-up by housing land (housing_runs; round a loop's lap line
        on a loop)."""
        route = self.route
        out = np.zeros((2, route.n), bool)
        if not self.has_housing:
            return out
        hw = np.asarray(route.half_width, np.float64) if hasattr(route, "half_width") else np.full(route.n, 3.0)
        share = self.housing_share(route.x, route.z, hw)
        rank = np.rint(np.asarray(getattr(route, "road_rank", np.full(route.n, 4.0)), np.float64))
        hw0 = np.asarray(getattr(route, "class_half_width", hw), np.float64)   # (a width tag narrows hw, not this)
        share[:, (rank > HOUSING_RANK_MAX) | (hw0 < HOUSING_HW_MIN)] = 0.0    # no house fronts these
        self.housing_probe = share                  # (kept for the debug dump and the tests)
        closed = bool(getattr(route, "closed", False))
        for si in range(2):
            out[si] = housing_runs(share[si], SPACING, closed=closed)
        return out

    def _sided(self):
        """Every built-up sample has houses on at least one side (tools/add_regions.py relies on it too). The rules
        keep to it; should a later change break it, the sample takes the sides of the nearest sample that has some
        (or stops being built-up), with a warning, rather than stopping the build."""
        bad = self.town & ~self.town_side[0] & ~self.town_side[1]
        if not bad.any():
            return
        self.log(f"  WARNING: {bad.sum() * SPACING:.0f} m of built-up road had houses on neither side; "
                 f"given its nearest neighbour's")
        self.town, self.town_side = self.town.copy(), self.town_side.copy()
        has = np.flatnonzero(self.town_side[0] | self.town_side[1])
        b = np.flatnonzero(bad)
        if not len(has):
            self.town[b] = False
            return
        j = np.searchsorted(has, b)
        lo, hi = has[np.maximum(j - 1, 0)], has[np.minimum(j, len(has) - 1)]
        self.town_side[:, b] = self.town_side[:, np.where(b - lo <= hi - b, lo, hi)]

    @staticmethod
    def _with_housing(town, town_side, housing, closed=False):
        """The built-up road and its sides with the housing land's sides added: a side is built-up by its outlines
        (as before) or its housing land, and the road wherever either side is. town, town_side: the outline rule's.
        A gap under 200 m is joined as in _town_mask, and each side built-up at either end of it carries on across
        (houses on at least one side: an estate that changes sides of the road gets no bare lawn between). That
        includes a gap between a village the map has drawn and its undrawn estate: one place, not a village, a
        stretch of railings and town signs, then an estate. (_town_mask has joined the outline rule's own gaps.)
        So where both sides stop for under 200 m (a park or a school's grounds both sides, a trunk roundabout between
        estates) the place carries on with houses, as the outline rule's drawn towns do: a town split there would get
        speed signs, village-fringe houses and, for a short piece, a village's church (tried on Crimdon, which split
        into five with a 386 m "village" at its start). A side stopped with the other going on stays open
        (housing_runs, HOUSING_GAP_EMPTY).
        closed: a loop whose last point is its first; a gap across its lap line is joined too where the housing land
        built either end (outline villages either side of it stay as they were). Nothing added: both returned exactly
        as they were."""
        if not housing.any():
            return town, town_side
        sides = town_side | housing
        t = sides[0] | sides[1]
        n = len(t)

        def join(gap, before, after):
            t[gap] = True
            for si in range(2):
                if sides[si, before] or sides[si, after]:
                    sides[si, gap] = True

        for a, b in _runs(~t):
            if a > 0 and b < n and (b - a) * SPACING < 200.0:
                join(slice(a, b), a - 1, b)
        if closed and n > 2 and t.any() and not t[0] and not t[-1]:
            k = np.flatnonzero(t)
            h, g = int(k[0]), int(k[-1]) + 1            # the gap is g..n-1 then 0..h-1 (n-1 is 0 again)
            if (h + n - 1 - g) * SPACING < 200.0 and not (town[g - 1] and town[h]):
                join(np.r_[g:n, 0:h], g - 1, h)
        return t, sides

    def _urban_sides(self, cover, water):
        """Per side: town park / riverside / seafront (map land use town, park, beach or the open sea out to ~55 m,
        no houses on the road) and, of those, the sea side."""
        route = self.route
        n = route.n
        none = np.zeros((2, n), bool)
        if cover is None or not len(getattr(cover, "areas", [])):
            return none, none.copy()
        from .osm import URBAN, PARK, SAND, WATER, GRASS, SCRUB, MEADOW
        from scipy.ndimage import uniform_filter
        from .landcover import UNSET
        idx = np.arange(n)
        a, b = np.maximum(idx - 2, 0), np.minimum(idx + 2, n - 1)
        tx, tz = route.x[b] - route.x[a], route.z[b] - route.z[a]
        L = np.maximum(np.hypot(tx, tz), 1e-6)
        nx, nz = -tz / L, tx / L                       # towards side +1 (scatter._route_side)
        hw = np.asarray(route.half_width, np.float64) if hasattr(route, "half_width") else np.full(n, 3.0)
        far = max(URBAN_PROBE) + 12.0
        x0, z0 = float(route.x.min()) - far - hw.max(), float(route.z.min()) - far - hw.max()
        W = int((float(route.x.max()) + far + hw.max() - x0) / URBAN_RES) + 2
        H = int((float(route.z.max()) + far + hw.max() - z0) / URBAN_RES) + 2
        if W * H > 40e6:
            return none, none.copy()
        cls = cover.rasterise(x0, z0, URBAN_RES, W, H)
        sea = None
        if water is not None and getattr(water, "has_sea", False):
            try:
                _, _, sea = water.lake_mask(x0, z0, URBAN_RES, W, H, want_sea=True)
            except Exception:  # noqa: BLE001
                sea = None
        townish = np.isin(cls, (URBAN, PARK, SAND))
        # In a town (URBAN_CTX_SHARE of the land round the road mapped as town) the river, unmapped scraps and rough
        # grass beside a path count as town too: Sunderland's riverside and harbour came out as hedged farmland.
        ctx = uniform_filter((cls == URBAN).astype(np.float32), int(URBAN_CTX / URBAN_RES) | 1, mode="nearest")
        loose = np.isin(cls, (WATER, UNSET, GRASS, SCRUB, MEADOW))
        rc = np.clip(((route.x - x0) / URBAN_RES).astype(int), 0, W - 1)
        rr = np.clip(((route.z - z0) / URBAN_RES).astype(int), 0, H - 1)
        in_town = ctx[rr, rc] >= URBAN_CTX_SHARE
        out, sea_out = none.copy(), none.copy()
        for si, sd in enumerate((-1.0, 1.0)):
            hits = np.zeros(n)
            seas = np.zeros(n)
            for off in URBAN_PROBE:
                d = hw + off
                c = np.clip(((route.x + nx * sd * d - x0) / URBAN_RES).astype(int), 0, W - 1)
                r = np.clip(((route.z + nz * sd * d - z0) / URBAN_RES).astype(int), 0, H - 1)
                s_hit = sea[r, c] if sea is not None else np.zeros(n, bool)
                hits += townish[r, c] | s_hit | (loose[r, c] & in_town)
                seas += s_hit | (cls[r, c] == WATER)          # waterside: the sea, a harbour or river
            k = int(60 / SPACING)
            share = uniform_filter1d(hits / len(URBAN_PROBE), k, mode="nearest")
            m = self._min_len((share >= URBAN_SHARE) & ~self.town_side[si], URBAN_MIN) & ~self.town_side[si]
            out[si] = m
            sea_out[si] = m & (uniform_filter1d(seas / len(URBAN_PROBE), k, mode="nearest") >= 0.25)
            import os
            if os.environ.get("VELOSCAPE_URBAN_DEBUG"):
                np.savez(os.environ["VELOSCAPE_URBAN_DEBUG"] + f"_{si}.npz", share=share, seas=seas, hits=hits,
                         cls=cls, sea=(sea if sea is not None else np.zeros(1)), x0=x0, z0=z0, x=route.x, z=route.z)
        return out, sea_out

    def _features(self):
        route = self.route
        g = np.asarray(route.grade, np.float64) * 100.0
        gl = gaussian_filter1d(g, 40 / SPACING, mode="nearest")
        self.g_local = np.abs(gl)
        g_long = gaussian_filter1d(g, 160 / SPACING, mode="nearest")
        self.g_long = np.abs(g_long)
        self.steady = 1.0 - smoothstep(1.5, 4.0, np.abs(gl - g_long))
        y = np.asarray(route.y, np.float64)
        lo, hi = np.percentile(y, 5), np.percentile(y, 95)
        self.h = y
        self.hrel = np.clip((y - lo) / max(hi - lo, 30.0), 0.0, 1.0)
        # Distance from each sample to the nearest village edge (+ inside, - outside).
        n = route.n
        idx = np.arange(n)
        self.town_dist = np.full(n, -1e9)
        edges = np.flatnonzero(np.diff(self.town.astype(np.int8)) != 0) + 0.5
        if len(edges):
            d = np.min(np.abs(idx[:, None] - edges[None, :]), axis=1) * SPACING
            self.town_dist = np.where(self.town, d, -d)
        # How long each built-up stretch is (m), on its own samples and on the road around it out
        # to the next one: a small village or a town (houses.py keeps cottages for the villages).
        # Round a loop, a stretch across the lap line counts as one.
        # A stretch that only housing land made built-up (no outlines in it, V-015) in a town (estate_in_town) is an
        # estate, part of the town however short: no cottages here, and no village church (houses.py). One out in the
        # country is a village the map hasn't drawn the houses of, dressed as any village of its length.
        self.town_len = np.zeros(n)
        self.estate = np.zeros(n, bool)
        runs = _runs(self.town)
        if runs:
            lens = [(b - a) * SPACING for a, b in runs]
            est = [bool(self.housing_side.any()) and not self.outline_town[a:b].any() for a, b in runs]
            for k, (a, b) in enumerate(runs):
                if est[k]:
                    est[k] = self.estate_in_town(route.x[(a + b) // 2], route.z[(a + b) // 2])
            if getattr(route, "closed", False) and len(runs) > 1 and runs[0][0] == 0 and runs[-1][1] >= n:
                lens[0] = lens[-1] = lens[0] + lens[-1]
                est[0] = est[-1] = est[0] and est[-1]
            mids = np.array([(a + b) / 2.0 for a, b in runs])
            half = np.array([(b - a) / 2.0 for a, b in runs])
            gap = np.abs(idx[:, None] - mids[None, :]) - half[None, :]      # samples to each stretch's edge
            near = np.argmin(gap, axis=1)
            self.town_len = np.array(lens)[near]
            self.estate = np.array(est, bool)[near]
        self.small_village = (self.town_len <= SMALL_VILLAGE) & ~self.estate

    def _min_len(self, mask, metres):
        """Drop True runs shorter than `metres`, then fill False gaps shorter than it."""
        k = int(metres / SPACING)
        m = np.asarray(mask, bool).copy()
        for a, b in _runs(m):
            if b - a < k:
                m[a:b] = False
        for a, b in _runs(~m):
            if b - a < k and a > 0 and b < len(m):
                m[a:b] = True
        return m

    # -- 1. settings -----------------------------------------------------------------
    def _settings(self):
        route = self.route
        n = route.n
        rng = self.rng
        gb = self.regions is not None
        # Moor: above the upland line, with hysteresis and a minimum length. British worlds: the moor line of the
        # region at each sample (S3; North Pennines 400 m, Cornwall 230 m ...), not one height for the whole route.
        moor = np.zeros(n, bool)
        if gb:
            ml = self.moor_line
            on = bool(self.h[0] > ml[0])
            for i in range(n):
                if on and self.h[i] < ml[i] - MOOR_HYST:
                    on = False
                elif not on and self.h[i] > ml[i] + MOOR_HYST:
                    on = True
                moor[i] = on
        else:
            on = self.h[0] > self.upland_m
            for i in range(n):
                if on and self.h[i] < self.upland_m - MOOR_HYST:
                    on = False
                elif not on and self.h[i] > self.upland_m + MOOR_HYST:
                    on = True
                moor[i] = on
        moor = self._min_len(moor, MIN_SETTING) & ~self.town
        self.moor = moor
        # The rest of the country in blocks of 500-1200 m: lane, farmland or wood.
        near_town = uniform_filter1d(self.town.astype(np.float64), int(800 / SPACING), mode="nearest") > 0.02
        st = np.zeros((2, n), np.int8)
        breaks = [0]
        i = 0
        while i < n - 1:
            i = min(n - 1, i + int(rng.uniform(500.0, 1200.0) / SPACING))
            breaks.append(i)
        if len(breaks) > 2 and n - 1 - breaks[-2] < MIN_SETTING / SPACING:
            breaks.pop(-2)
        if gb:
            self._setting_blocks(st, breaks, near_town)
            breaks = []                         # (done)
        prev = None
        for a, b in zip(breaks[:-1], breaks[1:]):
            g = float(self.g_local[a:b].mean())
            glong = float(self.g_long[a:b].mean())
            steady = float(self.steady[a:b].mean())
            hrel = float(self.hrel[a:b].mean())
            flat = 1.0 - smoothstep(1.5, 4.0, g)
            low = max(1.0 - smoothstep(0.25, 0.7, hrel), 0.8 if self.h[a:b].mean() < 120 else 0.0)
            rolling = smoothstep(1.5, 4.0, g) * (1.0 - smoothstep(8.0, 12.0, g))
            shallow_long = smoothstep(1.4, 2.6, glong) * (1.0 - smoothstep(5.5, 8.0, glong)) * steady
            w = {FARM: 0.15 + 1.6 * flat * low + 0.4 * flat,
                 LANE: 0.25 + 1.0 * rolling + 0.4 * float(near_town[a:b].mean()),
                 WOOD: 0.08 + 2.6 * shallow_long}
            keys = list(w)
            p = np.array([w[k] for k in keys])
            if prev in w and w[prev] >= 0.4 * p.max() and rng.random() < 0.4:
                pick = prev
            else:
                pick = keys[int(rng.choice(len(keys), p=p / p.sum()))]
            st[:, a:b + 1] = pick
            if pick == WOOD and rng.random() < 0.18:     # a wood on one side only
                other = FARM if w[FARM] > w[LANE] else LANE
                st[int(rng.random() < 0.5), a:b + 1] = other
            prev = pick
        for si in range(2):
            wood = self._min_len(st[si] == WOOD, MIN_WOOD)
            st[si][(st[si] == WOOD) & ~wood] = LANE
            st[si][moor] = MOOR
            fields = self.town & ~self.town_side[si]          # the field side of a one-sided village
            st[si][fields & (st[si] == WOOD)] = FARM
            st[si][self.urban_open[si] & (st[si] == FARM)] = LANE   # town park / seafront: no farmland
            st[si][self.town_side[si]] = VILLAGE
        self.setting = st
        self.forest = st == WOOD

    def _setting_blocks(self, st, breaks, near_town):
        """British worlds: the lane / farmland / wood blocks, from the plan's main stream as before but with four
        draws a block whatever the weights (S3), so a region's values never shift the draws of the blocks after it.
        A wood grows only as much as the region's woodland allows, and not at all where the block's road comes
        within 30 m of the tree limit. A block that keeps its neighbour's setting compares with that neighbour's own
        pick, not with what it kept in turn, so a change never runs on along the route."""
        rng = self.rng
        wood_m = self._lim["woodland"]
        tl = self._lim["tree_limit"]
        prev = None
        for a, b in zip(breaks[:-1], breaks[1:]):
            g = float(self.g_local[a:b].mean())
            glong = float(self.g_long[a:b].mean())
            steady = float(self.steady[a:b].mean())
            hrel = float(self.hrel[a:b].mean())
            flat = 1.0 - smoothstep(1.5, 4.0, g)
            low = max(1.0 - smoothstep(0.25, 0.7, hrel), 0.8 if self.h[a:b].mean() < 120 else 0.0)
            rolling = smoothstep(1.5, 4.0, g) * (1.0 - smoothstep(8.0, 12.0, g))
            shallow_long = smoothstep(1.4, 2.6, glong) * (1.0 - smoothstep(5.5, 8.0, glong)) * steady
            wood = (0.08 + 2.6 * shallow_long) * float(wood_m[a:b + 1].mean())
            if (self.h[a:b + 1] >= tl[a:b + 1] - 30.0).any():
                wood = 0.0                      # no wood up at the tree limit
            w = {FARM: 0.15 + 1.6 * flat * low + 0.4 * flat,
                 LANE: 0.25 + 1.0 * rolling + 0.4 * float(near_town[a:b].mean()),
                 WOOD: wood}
            keys = list(w)
            p = np.array([w[k] for k in keys])
            u = rng.random(4)                   # carry, pick, one-sided wood, which side
            own = keys[_pick_u(p, u[1])]
            pick = prev if (prev in w and w[prev] > 0 and w[prev] >= 0.4 * p.max() and u[0] < 0.4) else own
            st[:, a:b + 1] = pick
            if pick == WOOD and u[2] < 0.18:     # a wood on one side only
                other = FARM if w[FARM] > w[LANE] else LANE
                st[int(u[3] < 0.5), a:b + 1] = other
            prev = own

    # -- 2. boundaries -----------------------------------------------------------------
    def _boundaries(self):
        route = self.route
        n = route.n
        rng = self.rng
        stone = {"stone": 1.0, "brick": 0.35}.get(self.style, 0.6)
        gb = self.regions is not None
        # Each continuous stretch of moor is either open (cattle grids at its two ends) or walled
        # (more likely where it's steep) - never alternating, which would mean a grid every few
        # hundred metres.
        self.open_moor = np.zeros(n, bool)
        for a, b in _runs(self.moor):
            steep = smoothstep(5.0, 10.0, float(self.g_local[a:b].mean()))
            if gb:
                # British: walled intake as often as the region's moor_walls says (none where it has no walls);
                # each run from its own stream, seeded by where it starts (S3).
                u = np.random.default_rng([self.seed & 0xFFFFFFFF, 0x300F, int(a)]).random()
                rec = self._rec((a + b) // 2)
                p = float(rec["moor_walls"]) * (0.4 + 0.6 * steep) if float(rec["walls"]) > 0 else 0.0
                walled = u < p
            else:
                walled = rng.random() < (0.05 + 0.35 * steep) * stone
            self.open_moor[a:b] = not walled
        # Moor fringe: walled rough pasture just outside open moor.
        fringe = np.zeros(n, bool)
        kf = int(MOOR_FRINGE / SPACING)
        for a, b in _runs(self.moor):
            fringe[max(0, a - kf):a] = True
            fringe[b:min(n, b + kf)] = True
        fringe &= ~self.moor & ~self.town
        self.moor_fringe = fringe
        # Village fringe.
        self.village_fringe = (self.town_dist < 0) & (self.town_dist > -VILLAGE_FRINGE)
        # Field frontages (stretches of 120-480 m), shared breaks = field corners.
        breaks = [0]
        i = 0
        while i < n - 1:
            i = min(n - 1, i + max(10, int(rng.uniform(120.0, 480.0) / SPACING)))
            breaks.append(i)
        if len(breaks) > 2 and n - 1 - breaks[-2] < 40 / SPACING:
            breaks.pop(-2)
        # Settings change only at a stretch break: add the setting changes as breaks too.
        for si in range(2):
            breaks += list(np.flatnonzero(np.diff(self.setting[si]) != 0) + 1)
        breaks += list(np.flatnonzero(np.diff(fringe.astype(np.int8)) != 0) + 1)
        breaks += list(np.flatnonzero(np.diff(self.open_moor.astype(np.int8)) != 0) + 1)
        breaks = sorted(set(int(b) for b in breaks if 0 <= b < n)) + [n]
        prev = {0: None, 1: None}
        if gb:
            self._bank = np.zeros(n, bool)
        for sid, (a, b) in enumerate(zip(breaks[:-1], breaks[1:])):
            if gb:
                # British: the stretch's own stream, seeded by its first sample (not its number: a new break
                # earlier on would renumber every stretch after it), nine draws whatever the region says.
                srng = np.random.default_rng([self.seed & 0xFFFFFFFF, 0xB0DA, int(a)])
                U = srng.random((2, 4))
                u_match = float(srng.random())
                self._bank[a:b] = self._rec((a + b) // 2)["lowland"] == "bank"
            for si in range(2):
                if gb:
                    # (a stretch that carries its neighbour's boundary compares with the neighbour's own pick)
                    code, past, own = self._pick_boundary_gb(si, a, b, prev[si], U[si])
                    if si == 1 and self.setting[0, a] == self.setting[1, a] and u_match < 0.65:
                        code, past = int(self.kind[0, a]), int(self.pasture[0, a])   # matching sides
                else:
                    code, past = self._pick_boundary(si, a, b, prev[si], stone)
                    if si == 1 and self.setting[0, a] == self.setting[1, a] and rng.random() < 0.65:
                        code, past = int(self.kind[0, a]), int(self.pasture[0, a])   # matching sides
                    own = code
                self.kind[si, a:b] = code
                self.pasture[si, a:b] = past
                self.stretch_id[si, a:b] = sid
                prev[si] = own

    def _pick_boundary(self, si, a, b, prev, stone):
        rng = self.rng
        s = int(self.setting[si, a])
        g = float(self.g_local[a:b].mean())
        h = float(self.h[a:b].mean())
        steep = smoothstep(4.0, 9.0, g)
        high = smoothstep(150.0, 300.0, h)
        flat = 1.0 - smoothstep(1.5, 4.0, g)
        if s == VILLAGE:
            return NONE, ARABLE
        if s == MOOR:
            if self.open_moor[a]:
                return NONE, SHEEP
            return (WALL if rng.random() < 0.85 * stone + 0.1 else WIRE), SHEEP
        if s == WOOD:
            u = rng.random()
            return (WALL if u < 0.25 * stone else (WIRE if u < 0.6 else NONE)), ARABLE
        if self.sea_side[si, a:b].mean() > 0.5:        # promenade / quayside: open to the water, now and then railings
            return (NONE if rng.random() < 0.8 else FENCE), ARABLE
        if self.urban_open[si, a:b].mean() > 0.5:      # town park / riverside: railings, a low wall or nothing
            u = rng.random()
            return (NONE if u < 0.45 else FENCE if u < 0.8 else HEDGE if u < 0.93 else WALL), ARABLE
        if self.moor_fringe[a]:   # rough pasture by the moor: walls (wire outside stone country)
            return (WALL if rng.random() < 0.3 + 0.65 * stone else WIRE), SHEEP
        if s == FARM:
            w = {HEDGE: 0.9 + 1.2 * flat * (1 - high), WALL: (0.08 + 2.0 * steep + 1.0 * high) * stone,
                 WIRE: 0.22, FENCE: 0.03 + 0.4 * float(self.village_fringe[a:b].mean()),
                 NONE: OPEN_FARM[0] + OPEN_FARM[1] * flat * (1 - high)}
        else:   # LANE
            w = {HEDGE: 1.3 + 0.3 * (1 - high), WALL: (0.08 + 2.4 * steep + 0.7 * high) * stone,
                 WIRE: 0.08, FENCE: 0.03 + 0.3 * float(self.village_fringe[a:b].mean()), NONE: OPEN_LANE}
        keys = list(w)
        p = np.array([w[k] for k in keys])
        if prev in w and w[prev] >= 0.4 * p.max() and rng.random() < 0.45:
            code = prev
        else:
            code = keys[int(rng.choice(len(keys), p=p / p.sum()))]
        u = rng.random()   # what's in the field behind
        past = (SHEEP if u < 0.45 else CATTLE if u < 0.7 else ARABLE) if s == FARM else \
               (SHEEP if u < 0.3 else CATTLE if u < 0.45 else ARABLE)
        if code == WALL and high > 0.5 and past == ARABLE:
            past = SHEEP   # high walled fields are grazing, not crops
        if code == NONE:
            past = ARABLE  # an open field by the road is crops / mown grass: no loose stock on the verge
        return code, past

    def _pick_boundary_gb(self, si, a, b, prev, u):
        """British worlds (S3): the boundary of one side of a stretch from its region and height. The region record
        is the one at the stretch's middle; the hedge and wall lines are the blurred rules there; alt is the
        stretch's mean height and t = smoothstep(hedge line, wall line, alt): 0 hedge country .. 1 wall country.
        u: four draws made beforehand (direct pick, carry, weighted pick, stock), so the draws never depend on the
        region's values. Returns (code, pasture, own pick): the own pick is what a neighbour carries from."""
        s = int(self.setting[si, a])
        g = float(self.g_local[a:b].mean())
        h = float(self.h[a:b].mean())
        steep = smoothstep(4.0, 9.0, g)
        high = smoothstep(150.0, 300.0, h)
        flat = 1.0 - smoothstep(1.5, 4.0, g)
        mid = min((a + b) // 2, self.route.n - 1)
        rec = self._rec(mid)
        walls = float(rec["walls"])
        open_ = float(rec["open"])
        wall_low = rec["lowland"] == "wall"
        hedge_top, wall_from = self._lim["hedge_top"][mid], self._lim["wall_from"][mid]
        t = band(hedge_top, wall_from, h)
        # Bank country (Cornish hedges, cloddiau, Devon banks): the bank is the lowland boundary, so drystone
        # walls only come in from the hedge line up, steep ground or not.
        wall_t = t if rec["lowland"] == "bank" else 1.0
        u0, u_carry, u_pick, u_stock = (float(v) for v in u)
        if s == VILLAGE:
            return NONE, ARABLE, NONE
        if s == MOOR:
            if self.open_moor[a]:
                return NONE, SHEEP, NONE
            # walled intake: drystone in walled country, post and wire where the region has no walls
            code = (WALL if u0 < 0.85 * walls + 0.1 else WIRE) if walls > 0 else WIRE
            return code, SHEEP, code
        if s == WOOD:
            code = WALL if u0 < 0.25 * walls * wall_t else (WIRE if u0 < 0.6 else NONE)
            return code, ARABLE, code
        if self.sea_side[si, a:b].mean() > 0.5:        # promenade / quayside: as everywhere
            code = NONE if u0 < 0.8 else FENCE
            return code, ARABLE, code
        if self.urban_open[si, a:b].mean() > 0.5:      # town park / riverside: no drystone where the region has none
            park_wall = walls > 0 and wall_t >= 0.5
            code = NONE if u0 < 0.45 else FENCE if u0 < 0.8 else HEDGE if u0 < 0.93 else (WALL if park_wall else FENCE)
            return code, ARABLE, code
        if self.moor_fringe[a]:   # rough pasture by the moor: walls in walled country, else wire and the odd fence
            code = (WALL if u0 < 0.3 + 0.65 * walls else WIRE) if walls > 0 else (WIRE if u0 < 0.7 else FENCE)
            return code, SHEEP, code
        st = np.array([float(rec["stock"].get(k, 0.0)) for k in ("sheep", "cattle", "arable")])
        st = st / st.sum()
        if h < self._lim["ditch_below"][mid]:
            # Fen and levels: drained fields behind open ditches or wire, never a hedge or wall; grazing marsh cattle
            # or no stock.
            code = NONE if u0 < 0.6 else WIRE
            cattle = st[1] / max(st[1] + st[2], 1e-9)
            past = CATTLE if (code != NONE and u_stock < cattle) else ARABLE
            return code, past, code
        fringe = float(self.village_fringe[a:b].mean())
        if s == FARM:
            hedge = 0.9 + 1.2 * flat * (1 - high)
            wire = 0.22
            fence = 0.03 + 0.4 * fringe
            open_share = open_ + OPEN_FARM[1] * flat * (1 - high)   # OPEN_FARM with the region's base share ("open")
        else:   # LANE
            hedge = 1.3 + 0.3 * (1 - high)
            wire = 0.08
            fence = 0.03 + 0.3 * fringe
            open_share = OPEN_LANE * open_ / OPEN_FARM[0]   # (the default open 0.25 gives OPEN_LANE)
        if walls <= 0:
            # No drystone walls in the region at all (chalk, clay vales, East Anglia, the Weald ...): hedges, wire
            # creeping in with height, fences and open fields as before.
            w = {HEDGE: hedge, WALL: 0.0, WIRE: wire + 0.3 * t, FENCE: fence, NONE: open_share}
        else:
            w = {HEDGE: hedge * (1 - t) * (0.15 if wall_low else 1.0),
                 WALL: walls * (0.05 + 1.5 * steep + 2.2 * t + (1.5 if wall_low else 0.0)) * wall_t,
                 WIRE: 0.12 + 0.25 * t, FENCE: fence,
                 NONE: open_share * (1 - t) + 0.08 * open_}    # open fields stay possible in walled country
        keys = list(w)
        p = np.array([w[k] for k in keys])
        own = keys[_pick_u(p, u_pick)]
        code = prev if (prev in w and w[prev] > 0 and w[prev] >= 0.4 * p.max() and u_carry < 0.45) else own
        # What's in the field behind: the region's stock below its arable limit. Above it grazing only: the region's
        # own sheep and cattle (arable left out), giving way to hill sheep (UPLAND_SHEEP) from the wall line up to the
        # moor line.
        if h < self._lim["arable_max"][mid]:
            past = SHEEP if u_stock < st[0] else CATTLE if u_stock < st[0] + st[1] else ARABLE
        else:
            graze = st[0] + st[1]
            sheep = st[0] / graze if graze > 0 else UPLAND_SHEEP
            hill = band(wall_from, self.moor_line[mid], h)
            sheep = (1.0 - hill) * sheep + hill * UPLAND_SHEEP
            past = SHEEP if u_stock < sheep else CATTLE
        if code == WALL and h > wall_from and past == ARABLE:
            past = SHEEP   # walled fields above the wall line are grazing, not crops
        if code == NONE:
            past = ARABLE  # an open field by the road: no loose stock on the verge (as before)
        return code, past, own

    # -- transitions: per-sample blends --------------------------------------------------
    def _blends(self):
        """trim (0 overgrown lane hedge .. 1 flail-trimmed field hedge) and tree_rate (hedgerow trees
        per 2 m of hedge), eased over TRIM_BLEND; tree_rate also climbs towards woods; wood_edge =
        distance into a wood from its nearest end (for the depth taper)."""
        n = self.route.n
        self.trim = np.zeros((2, n))
        self.tree_rate = np.zeros((2, n))
        self.wood_edge = np.zeros((2, n))
        sig = TRIM_BLEND / 2 / SPACING
        idx = np.arange(n)
        for si in range(2):
            s = self.setting[si]
            trim = np.where((s == FARM) | (s == VILLAGE) | self.village_fringe | self.urban_open[si], 1.0, 0.0)
            if self._bank is not None:
                # A Cornish hedge (the region's "bank" lowland, coded HEDGE): a stone-faced bank grown over, never
                # flail-trimmed like a field hedge.
                trim = np.where(self._bank & (self.kind[si] == HEDGE), 0.0, trim)
            self.trim[si] = gaussian_filter1d(trim, sig, mode="nearest")
            rate = np.vectorize(lambda c: TREE_RATE.get(int(c), 0.05))(s).astype(np.float64)
            rate = np.where(self.moor_fringe, 0.012, rate)
            rate = gaussian_filter1d(rate, sig, mode="nearest")
            # Hedgerow trees thicken towards a wood.
            ramp = np.zeros(n)
            for a, b in _runs(self.forest[si]):
                for i0, d in ((a, -1), (b - 1, 1)):
                    dist = np.abs(idx - i0) * SPACING
                    side = (idx < i0) if d < 0 else (idx > i0)
                    ramp = np.maximum(ramp, np.where(side, 1.0 - np.clip(dist / WOOD_RAMP, 0, 1), 0.0))
                inside = np.zeros(n, bool)
                inside[a:b] = True
                self.wood_edge[si] = np.where(inside, np.minimum(idx - a, b - 1 - idx) * SPACING, self.wood_edge[si])
            self.tree_rate[si] = np.maximum(rate, 0.25 * ramp)
            self.wood_ramp = ramp if si == 0 else np.maximum(self.wood_ramp, ramp)

    def _report(self):
        tot = {}
        for si in range(2):
            for code in range(1, 6):
                tot[code] = tot.get(code, 0) + int((self.setting[si] == code).sum())
        T = max(1, sum(tot.values()))
        lens = {}
        for si in range(2):
            for code in (WALL, FENCE, HEDGE, WIRE):
                lens[code] = lens.get(code, 0) + int(((self.kind[si] == code) & ~self.town).sum())
        L = max(1, (~self.town).sum() * 2)
        self.log("  Roadside settings: " + ", ".join(f"{SETTING_NAMES[k]} {100 * v / T:.0f}%" for k, v in tot.items() if v)
                 + "; boundaries: " + ", ".join(f"{KIND_NAMES[k]} {100 * v / L:.0f}%" for k, v in lens.items() if v)
                 + f", open moor {100 * self.open_moor.mean():.0f}%")
        rural = (self.setting == LANE) | (self.setting == FARM)
        one = self.town & (self.town_side[0] != self.town_side[1])
        self.log(f"  Open field frontage {100 * ((self.kind == NONE) & rural).sum() / max(1, rural.sum()):.0f}% of lane / "
                 f"farmland; houses on one side only for {one.sum() * SPACING:.0f} m of "
                 f"{self.town.sum() * SPACING:.0f} m built-up road; town park / seafront "
                 f"{self.urban_open.sum() * SPACING:.0f} m of roadside ({self.sea_side.sum() * SPACING:.0f} m beside the sea)")
        if self.housing_side.any():
            hs = (self.town_side & ~self.outline_side).sum(1) * SPACING     # (only what the outlines didn't have)
            self.log(f"  Estates the map hasn't drawn (housing land): built-up {hs[0]:.0f} m more left, {hs[1]:.0f} m "
                     f"more right; {(self.town & ~self.outline_town).sum() * SPACING:.0f} m more built-up road than the "
                     f"outlines give")

    # -- 3. gates, grids and furniture -------------------------------------------------------
    def place_gates(self, arms=(), bridges=()):
        """Openings in the boundaries (field gates, stiles, driveways), cattle grids where fences end
        at open moor, village-fringe houses and the street furniture list."""
        route = self.route
        n = route.n
        rng = np.random.default_rng([self.seed & 0xFFFFFFFF, 0x6A7E])
        arm_s = {-1: [], 1: []}
        for a in arms:
            arm_s[a.side].append((a.s, a.radius + 6.0))
        all_arm_s = [a.s for a in arms]
        dup = np.asarray(route.duplicate) > 0.5
        on_bridge = lambda s, pad: any(br["s0"] - pad < s < br["s1"] + pad for br in bridges)  # noqa: E731
        self.gates = []

        def clear(s, side, pad=0.0):
            i = int(np.clip(round(s / SPACING), 0, n - 1))
            return (not dup[max(0, i - 3):i + 4].any() and not on_bridge(s, GATE_CLEAR_BRIDGE)
                    and all(abs(s - sa) > GATE_CLEAR_ARM + r + pad for sa, r in arm_s[side]))

        # Field gates, every 90-300 m of hedge or wall (150-400 m of fence); stiles now and then.
        stile_next = rng.uniform(300.0, 900.0)
        for si, side in enumerate((-1, 1)):
            k, ids = self.kind[si], self.stretch_id[si]
            edges = np.flatnonzero(np.diff(ids) != 0) + 1
            for a, b in zip(np.concatenate([[0], edges]), np.concatenate([edges, [n]])):
                code = int(k[a])
                if code == NONE or self.forest[si, a] or self.town_side[si, a:b].any() or self.urban_open[si, a:b].any():
                    continue
                s0, s1 = a * SPACING + GATE_CLEAR_END, (b - 1) * SPACING - GATE_CLEAR_END
                spacing = (90.0, 300.0) if code in (HEDGE, WALL) else (150.0, 400.0)
                if self.setting[si, a] == MOOR or self.moor_fringe[a]:
                    spacing = (spacing[0] * 1.8, spacing[1] * 1.8)   # bigger fields up by the moor
                s = s0 + rng.uniform(15.0, spacing[1] * 0.6)
                while s < s1:
                    i = int(round(s / SPACING))
                    if clear(s, side) and self.g_local[i] < 14.0:
                        if s > stile_next and self.setting[si, i] in (LANE, FARM):
                            # A public footpath leaves the road over a stile (signposted, Countryside Act 1968 s27).
                            self.gates.append(Gate(s, side, 1.3, False, code, 0.0, "stile"))
                            stile_next = s + rng.uniform(700.0, 1600.0)
                        else:
                            self.gates.append(Gate(s, side, float(rng.uniform(3.6, 4.4)), bool(rng.random() < 0.22),
                                                   code, float(rng.uniform(55.0, 100.0)) * (1 if rng.random() < 0.5 else -1)))
                    s += rng.uniform(*spacing)
        self._fringe_houses(rng, clear)
        self._grids(rng, all_arm_s, on_bridge)
        self._furniture(rng, arms, on_bridge)
        self.gates.sort(key=lambda g: g.s)
        self._gate_s = {side: np.array([g.s for g in self.gates if g.side == side]) for side in (-1, 1)}
        self._gate_w = {side: np.array([g.width for g in self.gates if g.side == side]) for side in (-1, 1)}
        self._gate_l = {side: [g for g in self.gates if g.side == side] for side in (-1, 1)}
        ng = sum(g.style == "field" for g in self.gates)
        self.log(f"  Field gates {ng} ({sum(g.open for g in self.gates if g.style == 'field')} open), "
                 f"stiles {sum(g.style == 'stile' for g in self.gates)}, cattle grids {len(self.grids)}, "
                 f"village-edge houses {len(self.fringe_plots)}, furniture "
                 + ", ".join(f"{t} {sum(p['type'] == t for p in self.props)}" for t in sorted({p['type'] for p in self.props})))

    def set_shelf(self, raw_height, offs=None, quiet=False):
        """How far beyond the road edge the ground is kept level with the road, per side and sample
        (terrain.compose_heights). In villages and towns that's TOWN_SHELF, so the houses, their
        gardens and drives stand at road level instead of down (or up) an embankment; on a steep
        hillside only STEEP_SHELF, enough for a terrace on the pavement. Village-edge houses get
        their own plot levelled. `raw_height(x, z)` is the natural ground; `offs` the boundary
        offsets (junctions.OFF)."""
        route = self.route
        n = route.n
        offs = offs or {}
        a, b = np.maximum(np.arange(n) - 2, 0), np.minimum(np.arange(n) + 2, n - 1)
        tx, tz = route.x[b] - route.x[a], route.z[b] - route.z[a]
        ln = np.hypot(tx, tz) + 1e-9
        nx, nz = -tz / ln, tx / ln
        shelf = np.zeros((2, n))
        for si, side in ((0, -1), (1, 1)):
            off = np.asarray(route.half_width, np.float64) + 20.0
            diff = np.asarray(raw_height(route.x + nx * side * off, route.z + nz * side * off), np.float64) - route.y
            drop = np.abs(gaussian_filter1d(diff, 20.0 / SPACING, mode="nearest"))
            reach = TOWN_SHELF + (STEEP_SHELF - TOWN_SHELF) * smoothstep(SHELF_DROP[0], SHELF_DROP[1], drop)
            shelf[si] = np.where(self.town, reach, 0.0)
        for (s0, side, w, depth, setback, front) in self.fringe_plots:
            i0 = max(0, int((s0 - w / 2 - 3.0) / SPACING))
            i1 = min(n, int((s0 + w / 2 + 3.0) / SPACING) + 1)
            si = 0 if side < 0 else 1
            # (+4 m: a cottage model with its garden is deeper than the plot's nominal house)
            shelf[si, i0:i1] = np.maximum(shelf[si, i0:i1], offs.get(front, FRINGE_OFF) + 0.6 + setback + depth + 6.0)
        # One-sided footways outside a village: level under the pavement and a little beyond, or
        # the bank on the uphill side comes up through its outer edge in 2 m steps.
        for s0, s1, side in self.footways:
            i0, i1 = max(0, int(s0 / SPACING)), min(n, int(s1 / SPACING) + 1)
            si = 0 if side < 0 else 1
            shelf[si, i0:i1] = np.maximum(shelf[si, i0:i1], FOOTWAY_SHELF)
        self.shelf_plots = shelf.copy()   # what the plots may count on (before easing)
        # Ease in and out along the road: reach a little past each end, then round the corners.
        k = max(3, int(24.0 / SPACING) | 1)
        for si in (0, 1):
            shelf[si] = gaussian_filter1d(maximum_filter1d(shelf[si], k, mode="nearest"), 8.0 / SPACING, mode="nearest")
        self.shelf = shelf
        if self.town.any() and not quiet:
            steep = float((self.shelf_plots[:, self.town] < TOWN_SHELF - 4.0).mean())
            self.log(f"  Level house plots: {TOWN_SHELF:.0f} m each side in built-up areas"
                     f" ({steep * 100:.0f}% on steep ground: {STEEP_SHELF:.0f} m)")

    def _fringe_houses(self, rng, clear):
        """Village approach: scattered houses set back from the road, each behind its own garden
        wall / hedge / fence with a driveway gap, thinning out with distance from the village."""
        n = self.route.n
        for a, b in _runs(self.town):
            for edge, d in ((a, -1), (b, 1)):
                if (d < 0 and edge == 0) or (d > 0 and edge >= n):
                    continue
                dist = rng.uniform(25.0, 60.0)
                while dist < VILLAGE_FRINGE:
                    s = (edge + d * dist / SPACING) * SPACING
                    i = int(np.clip(round(s / SPACING), 0, n - 1))
                    side = 1 if rng.random() < 0.5 else -1
                    w = float(rng.uniform(9.0, 13.0))
                    if (0 < i < n - 1 and not self.town[i] and not self.moor[i] and not self.forest[0 if side < 0 else 1, i]
                            and clear(s, side, w / 2)):
                        front = ["wall_low", "hedge", "fence"][int(rng.choice(3, p=[0.5, 0.3, 0.2]))]
                        depth, setback = float(rng.uniform(7.0, 9.0)), float(rng.uniform(5.0, 14.0))
                        gate_s = s + w * 0.25 * (1 if rng.random() < 0.5 else -1)
                        post_box = rng.random() < 0.3
                        # (V-013) not in or by the water the game draws: house, drive gate and post box all left out
                        # (after the same draws, so the next plots are as they were)
                        if self._fringe_dry(s, side, setback, front):
                            self.fringe_plots.append((s, side, w, depth, setback, front))
                            self.gates.append(Gate(gate_s, side, 3.0, True, HEDGE, 0.0, "drive"))
                            if post_box:
                                self._prop("post_box_lamp", s + w * 0.5 + 1.0, side, 1.6)
                    dist += rng.uniform(40.0, 110.0) * (1.0 + dist / VILLAGE_FRINGE)   # sparser further out
            # One-sided footway for the last FOOTWAY m outside each edge (left, the nearside).
            if a > 0:
                self.footways.append([round(max(0.0, a * SPACING - FOOTWAY), 1), round(a * SPACING, 1), -1])
            if b < n:
                self.footways.append([round(b * SPACING, 1), round(min(self.route.length, b * SPACING + FOOTWAY), 1), -1])

    def _fringe_dry(self, s, side, setback, front) -> bool:
        """A village-edge plot clear of the water the game draws (water_clear.py), tested with the biggest ground any
        of the houses scatter.py may build there takes in the game (cottage, bungalow or detached model, with its
        garage and Voxel Village plot), so the house is never refused where its drive gate stands."""
        from . import junctions as jmod
        from . import water_clear as wclear
        wc = wclear.WaterClear.of(self.water)
        if wc is None:
            return True
        half, fwd, back = wclear.fringe_extent()
        route = self.route
        i = int(np.clip(round(s / SPACING), 0, route.n - 1))
        p = jmod._route_point(route, s)
        t = jmod._route_tangent(route, s)
        nrm = np.array([-t[1], t[0]]) * side
        off = float(route.half_width[i]) + jmod.OFF.get(front, FRINGE_OFF) + 0.6 + setback
        f, b = p + nrm * (off - fwd), p + nrm * (off + back)
        return wc.quad_clear(np.array([f - t * half, f + t * half, b + t * half, b - t * half]))

    def _grids(self, rng, arm_s, on_bridge):
        """A cattle grid wherever the road passes from fenced land onto open moor (and back), with a
        bypass gate beside it, a warning sign 45-100 m before it and a sheep sign just after."""
        route = self.route
        n = route.n
        L = route.length
        head = np.unwrap(np.arctan2(np.gradient(route.z), np.gradient(route.x)))
        k15 = int(15 / SPACING)

        def straight(s):   # a grid needs a straight bit of road: < 15 degrees of turn over 30 m
            i = int(np.clip(round(s / SPACING), 0, n - 1))
            return abs(head[min(n - 1, i + k15)] - head[max(0, i - k15)]) < np.radians(15)
        for a, b in _runs(self.open_moor):
            for i, entering in ((a, True), (b, False)):
                if i <= 0 or i >= n:
                    continue
                s = i * SPACING
                # Clear of junctions, bridges and bends; inwards onto the moor rather than out.
                inward = 1.0 if entering else -1.0
                for nudge in [0.0] + [inward * k for k in (10.0, 20.0, 30.0, 45.0, 60.0, 80.0)] + [-10.0 * inward, -20.0 * inward]:
                    if (straight(s + nudge) and not on_bridge(s + nudge, 15.0)
                            and all(abs(s + nudge - sa) > 30.0 for sa in arm_s)):
                        s += nudge
                        break
                else:
                    continue
                if not (5.0 < s < L - 5.0):
                    continue
                gate_side = 1 if rng.random() < 0.5 else -1
                self.grids.append({"s": round(s, 1), "gate_side": gate_side})
                # Boundaries stop at the grid: open moor starts exactly here.
                j = int(round(s / SPACING))
                if entering:      # moor starts at a; the last wall runs right up to the grid
                    if j < a:
                        self.kind[:, j:a] = NONE
                    else:
                        self.kind[:, a:j] = self.kind[:, a - 1:a]
                else:             # moor ends at b; the first wall starts at the grid
                    if j > b:
                        self.kind[:, b:j] = NONE
                    else:
                        self.kind[:, j:b] = self.kind[:, b:b + 1]
                self.signs_warn(s - rng.uniform(45.0, 100.0), "cattle_grid")
                if entering:
                    self.signs_warn(s + 30.0, "sheep")

    def signs_warn(self, s, what):
        if 0 < s < self.route.length:
            self.props.append({"type": "warn", "what": what, "s": round(float(s), 1), "side": -1, "off": 1.4})

    def _prop(self, kind, s, side, off, **extra):
        if 0 < s < self.route.length:
            self.props.append({"type": kind, "s": round(float(s), 1), "side": side, "off": round(off, 2), **extra})

    def _furniture(self, rng, arms, on_bridge):
        route = self.route
        n = route.n
        # Footpath fingerposts at every stile.
        for g in self.gates:
            if g.style == "stile":
                self._prop("footpath", g.s + 1.6, g.side, 1.3)
        # Post boxes: a pillar box near the middle of each village.
        for a, b in _runs(self.town):
            if (b - a) * SPACING > 120:
                self._prop("post_box", (a + b) / 2 * SPACING + rng.uniform(-30, 30), 1 if rng.random() < 0.5 else -1, 1.75)
        # Grit bins: at junctions on gradients steeper than 1 in 15, and every ~400 m up steep lanes.
        for arm in arms:
            i = int(np.clip(round(arm.s / SPACING), 0, n - 1))
            if self.g_local[i] > 6.7 or (self.town[i] and self.g_local[i] > 4.0):
                self._prop("grit_bin", arm.s + (arm.excl_a[1] + 4.0), arm.side, 1.4)
        nxt = 0.0
        for i in range(0, n, 5):
            s = i * SPACING
            if self.g_local[i] > 10.0 and not self.open_moor[i] and s > nxt and not on_bridge(s, 10):
                self._prop("grit_bin", s, 1 if rng.random() < 0.5 else -1, 1.3)
                nxt = s + rng.uniform(350.0, 600.0)
        # Snow poles on open moor roads above SNOW_POLE_M: both sides, staggered, every ~40 m.
        s = 0.0
        while s < route.length:
            i = int(np.clip(round(s / SPACING), 0, n - 1))
            if self.open_moor[i] and self.h[i] > SNOW_POLE_M and not on_bridge(s, 5):
                self._prop("snow_pole", s, -1, 0.9)
                self._prop("snow_pole", s + 20.0, 1, 0.9)
            s += 40.0

    def gate_at(self, s: float, side: int):
        """The opening (gate, stile, driveway) whose width contains route distance s, or None."""
        gs = self._gate_s.get(side)
        if gs is None or not len(gs):
            return None
        k = int(np.searchsorted(gs, s))
        for j in (k - 1, k):
            if 0 <= j < len(gs) and abs(s - gs[j]) < self._gate_w[side][j] / 2:
                return self._gate_l[side][j]
        return None

    # -- lookups ------------------------------------------------------------------------
    def _i(self, i):
        return int(np.clip(i, 0, self.route.n - 1))

    def kind_name(self, i, side):
        return KIND_NAMES.get(int(self.kind[0 if side < 0 else 1, self._i(i)]))

    def fringe_plot_at(self, s, side):
        for p in self.fringe_plots:
            if p[1] == side and abs(s - p[0]) < p[2] / 2 + 0.5:
                return p
        return None

    def _verges(self, seed):
        """Grass verges between the kerb and the footway (owner, 15 Nov 2026: "add in additional
        verges between road and house at random"): built-up stretches of 60-220 m per side, VERGE_P
        of them with a verge VERGE_W wide, eased in and out over ~4 m. Houses, garden walls, paths
        and poles stand behind the footway (houses.pave), the game draws the strip (road.gd)."""
        rng = np.random.default_rng([seed & 0xFFFFFFFF, 0x7E46])
        n = self.route.n
        v = np.zeros((2, n))
        town = np.asarray(self.town, bool)
        for si in range(2):
            i = 0
            while i < n:
                if not town[i]:
                    i += 1
                    continue
                L = max(1, int(rng.uniform(60.0, 220.0) / SPACING))
                if rng.random() < VERGE_P:
                    v[si, i:i + L] = round(float(rng.uniform(*VERGE_W)), 1)
                i += L
            v[si] = uniform_filter1d(v[si], 3, mode="nearest") * town
        return np.round(v, 2)

    def verge_runs(self, si):
        """[[s, width], ...] where the verge width changes (world.json roadside verge_left/right)."""
        z = self.verge[si]
        edges = np.flatnonzero(np.abs(np.diff(z)) > 1e-6) + 1
        return [[round(float(st * SPACING), 1), round(float(z[st]), 2)] for st in np.concatenate([[0], edges])]

    def settings_runs(self, si):
        z = self.setting[si]
        edges = np.flatnonzero(np.diff(z)) + 1
        return [[round(float(st * SPACING), 1), int(z[st])] for st in np.concatenate([[0], edges])]

    def forest_mask(self, X, Z, road_d, road_s, noise) -> np.ndarray:
        """Pixels that belong to a planned roadside wood (X, Z grids; road_d / road_s from
        route.nearest). The wood reaches FOREST_DEPTH back from the road with a ragged edge,
        closing in over WOOD_TAPER at its ends so the canopy doesn't start like a wall."""
        route = self.route
        fin = np.isfinite(road_d) & (road_d < FOREST_DEPTH[1] + 10)
        out = np.zeros(X.shape, bool)
        if not fin.any():
            return out
        i = np.clip(np.round(np.where(fin, road_s, 0) / SPACING).astype(int), 0, route.n - 1)
        a, b = np.maximum(i - 2, 0), np.minimum(i + 2, route.n - 1)
        tx, tz = route.x[b] - route.x[a], route.z[b] - route.z[a]
        side = np.where(tx * (Z - route.z[i]) - tz * (X - route.x[i]) > 0, 1, 0)   # 1 = right (+1)
        f = self.forest[side, i]
        gX, gZ = noise.at(X, Z)   # journey plane (noise.py)
        depth = FOREST_DEPTH[0] + (FOREST_DEPTH[1] - FOREST_DEPTH[0]) * (0.5 + 0.5 * noise.fbm(gX / 45.0 + 3, gZ / 45.0 - 7, 2))
        taper = 0.15 + 0.85 * smoothstep(0.0, WOOD_TAPER, self.wood_edge[side, i])
        out = fin & f & (road_d < depth * taper + 6.0) & ~self.town[i]
        return out
