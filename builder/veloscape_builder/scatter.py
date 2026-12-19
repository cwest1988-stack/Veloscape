"""Procedural placement of trees, bushes, rocks, field boundaries and buildings.

Everything is emitted as Godot MultiMesh buffers (12-float 3x4 transform +
RGBA colour per instance), positioned relative to the tile origin.
"""
from __future__ import annotations

import math

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import binary_dilation, distance_transform_edt
from scipy.spatial import Voronoi

from . import junctions as jmod
from . import roadside as rs
from . import houses as hs
from . import plan as pl
from . import regions as regmod
from . import water_clear as wclear
from .plan import Gate
from .gpx import SPACING
from .noise import Noise, hash01, smoothstep
from .osm import (FARMLAND, FOREST_BROAD, FOREST_CONIFER, FOREST_MIXED, GRASS, HEATH, MEADOW, PARK, ROCK, SAND,
                  SCRUB, URBAN, WATER, WETLAND)
from .terrain import HI_RES, PAD, TILE

FOREST = (FOREST_BROAD, FOREST_CONIFER, FOREST_MIXED)
OPEN_FIELDS = (FARMLAND, MEADOW, GRASS)

TREE_DENSITY = np.zeros(256, np.float32)
for c, v in {FOREST_BROAD: 0.62, FOREST_CONIFER: 0.78, FOREST_MIXED: 0.7, SCRUB: 0.07, PARK: 0.035, URBAN: 0.03,
             MEADOW: 0.008, GRASS: 0.012, FARMLAND: 0.0015, HEATH: 0.004, WETLAND: 0.025, ROCK: 0.002}.items():
    TREE_DENSITY[c] = v
CONIFER_SHARE = np.full(256, 0.15, np.float32)
CONIFER_SHARE[FOREST_CONIFER] = 0.93
CONIFER_SHARE[FOREST_MIXED] = 0.45
CONIFER_SHARE[FOREST_BROAD] = 0.05
BUSH_DENSITY = np.zeros(256, np.float32)
for c, v in {SCRUB: 0.35, HEATH: 0.035, MEADOW: 0.012, GRASS: 0.012, URBAN: 0.05, PARK: 0.03, WETLAND: 0.06,
             FOREST_BROAD: 0.05, FOREST_MIXED: 0.04, FOREST_CONIFER: 0.015}.items():
    BUSH_DENSITY[c] = v
CRAG_BAND = 5.5   # m of height from one band of crags to the next
CRAG_DEG = 31.0   # roadside ground steeper than this (deg) gets crags (build.py ROCK_FACE_DEG)
ROCK_DENSITY = np.zeros(256, np.float32)
for c, v in {ROCK: 0.3, HEATH: 0.012, MEADOW: 0.002, GRASS: 0.002, SCRUB: 0.01, FOREST_CONIFER: 0.006}.items():
    ROCK_DENSITY[c] = v

WALL_COLOURS = {
    "stone": [(0.60, 0.56, 0.48), (0.52, 0.49, 0.43), (0.66, 0.62, 0.53)],
    "render": [(0.88, 0.85, 0.76), (0.93, 0.92, 0.88), (0.82, 0.78, 0.66)],
    "brick": [(0.58, 0.31, 0.23), (0.66, 0.42, 0.32), (0.50, 0.28, 0.22)],
}
ROOF_COLOURS = {
    # Shown as authored (props.gdshader takes only the tile pattern from the roof photo).
    "slate": [(0.33, 0.35, 0.39), (0.39, 0.40, 0.43), (0.29, 0.30, 0.34)],
    "tile": [(0.60, 0.31, 0.23), (0.54, 0.33, 0.26), (0.64, 0.36, 0.25)],
    "metal": [(0.33, 0.38, 0.35), (0.42, 0.42, 0.40)],
}


# House wall styles, carried in the instance colour's alpha (props.gdshader): below 0.45 it is the
# number of houses in a row / 32 (a terrace); 1 = a plain house.
STYLE_GARAGE = 0.50   # no windows, an up-and-over door on the front
STYLE_BLANK = 0.60    # no windows or doors: porches and paving slabs
STYLE_FLATS = 0.70    # block of flats: a band at every floor, a wide entrance
STYLE_BARN = 0.80     # farm barn: blockwork below profiled sheet, a tall sliding door, no windows
BARN_COLOURS = [(0.16, 0.25, 0.18), (0.20, 0.17, 0.14), (0.50, 0.52, 0.53), (0.42, 0.19, 0.14), (0.30, 0.33, 0.30)]

# Drives: tarmac (twice as likely), concrete, block paving, gravel.
TREE_OVERHANG = 0.3   # m a tree's crown may reach past the road edge (crown radius 0.36 x height, conifer 0.22)
BUSH_HALF = 0.55      # a bush model's half width per unit of height (scaled by its widest stretch)
PAVING = [(0.21, 0.21, 0.22), (0.21, 0.21, 0.22), (0.50, 0.49, 0.46), (0.47, 0.33, 0.28), (0.56, 0.52, 0.44)]


def _paving(rng):
    c = np.array(PAVING[int(rng.integers(len(PAVING)))]) * rng.uniform(0.92, 1.06)
    return [round(float(v), 3) for v in c]


class _PlotFrame:
    """A house plot's own coordinates: u along the road from the plot's start (0..chord), v away
    from the road's centre line. `k` scales widths planned along the road onto the chord (a plot
    on the inside of a bend is a little shorter)."""

    def __init__(self, sc, p0, t, nrm, chord, k, kerb, front, pave=hs.PAVE):
        self.sc, self.p0, self.t, self.nrm = sc, p0, t, nrm
        self.chord, self.k, self.kerb, self.front = chord, k, kerb, front
        self.kerb_back = kerb + pave             # back of the footway (and of a verge before it)
        self.ang = math.atan2(nrm[0], -nrm[1])   # local +Z (the door side) faces the road
        self.xdir = np.array([math.cos(self.ang), math.sin(self.ang)])
        self.flip = float(self.xdir @ t) < 0     # local +X runs against u

    def at(self, u, v):
        return self.p0 + self.t * u + self.nrm * v

    def box(self, u0, u1, v0, v1, eaves, roof, col, pitch=None):
        c = self.at((u0 + u1) / 2, (v0 + v1) / 2)
        return self.sc._emit_rect(c[0], c[1], u1 - u0, v1 - v0, self.ang, eaves, roof, wall_col=col, pitch=pitch)

    def slab(self, u0, u1, v0, v1, col):
        c = self.at((u0 + u1) / 2, (v0 + v1) / 2)
        self.sc._emit_slab(c[0], c[1], u1 - u0, v1 - v0, self.ang, col)

    def door_u(self, u0, u1, x):
        """u of a point x metres along a building's local X from its local -X end (the shader
        counts a terrace's houses and doors that way)."""
        return u1 - x if self.flip else u0 + x

    def wall(self, u0, u1, gaps):
        """Low front-garden wall along the back of the pavement, open at each (u_from, u_to) gap."""
        v = self.kerb_back + 0.25
        a = u0
        for g0, g1 in sorted(gaps) + [(u1, u1)]:
            b = min(g0, u1)
            if b - a > 0.6:
                self.sc._emit_line("wall_low", np.array([self.at(a, v), self.at(b, v)]), roadside=True, clip=False)
            a = max(a, g1)


def _in_polygon(P, poly, grow=0.0):
    """Points of P inside polygon `poly` (even-odd rule), or within `grow` m of its edge."""
    P = np.atleast_2d(np.asarray(P, np.float64))
    poly = np.asarray(poly, np.float64)
    lo, hi = poly.min(0) - grow, poly.max(0) + grow
    cand = (P[:, 0] >= lo[0]) & (P[:, 0] <= hi[0]) & (P[:, 1] >= lo[1]) & (P[:, 1] <= hi[1])
    out = np.zeros(len(P), bool)
    if not cand.any():
        return out
    Q = P[cand]
    a = poly
    b = np.roll(poly, -1, axis=0)
    x, z = Q[:, 0][:, None], Q[:, 1][:, None]
    cross = ((a[:, 1] > z) != (b[:, 1] > z)) & (
        x < (b[:, 0] - a[:, 0]) * (z - a[:, 1]) / (b[:, 1] - a[:, 1] + 1e-12) + a[:, 0])
    inside = (cross.sum(1) % 2) == 1
    if grow > 0:
        ab = b - a
        t = np.clip(((x - a[:, 0]) * ab[:, 0] + (z - a[:, 1]) * ab[:, 1]) / ((ab ** 2).sum(1) + 1e-12), 0, 1)
        dx = a[:, 0] + ab[:, 0] * t - x
        dz = a[:, 1] + ab[:, 1] * t - z
        inside |= (np.hypot(dx, dz).min(1) < grow)
    out[cand] = inside
    return out


def _densify_line(P, step):
    """A polyline with points at most `step` apart."""
    out = [P[0]]
    for a, b in zip(P[:-1], P[1:]):
        k = max(1, int(np.ceil(float(np.hypot(*(b - a))) / step)))
        out.extend(a + (b - a) * (np.arange(1, k + 1) / k)[:, None])
    return np.array(out)


def _line_meet(p, d, q, e):
    """Where the lines p + d*s and q + e*t meet (None if parallel)."""
    M = np.array([[d[0], -e[0]], [d[1], -e[1]]])
    if abs(np.linalg.det(M)) < 1e-6:
        return None
    a, _ = np.linalg.solve(M, q - p)
    return p + d * a


def _quads_overlap(a, b, tol=0.05) -> bool:
    """Do two convex quads (4 x 2 corners) overlap by more than `tol` metres (separating axes)?"""
    for poly in (a, b):
        for k in range(4):
            e = poly[(k + 1) % 4] - poly[k]
            n = np.array([-e[1], e[0]])
            ln = float(np.linalg.norm(n))
            if ln < 1e-9:
                continue
            n /= ln
            pa, pb = a @ n, b @ n
            if pa.max() <= pb.min() + tol or pb.max() <= pa.min() + tol:
                return False
    return True


class Instances:
    """Accumulates instances per mesh type."""

    def __init__(self):
        self.data: dict[str, list[np.ndarray]] = {}

    def add(self, kind: str, X, Y, Z, O, C):
        """X, Y, Z: (N,3) basis column vectors (already scaled); O: (N,3) origin; C: (N,4) colour."""
        X, Y, Z, O, C = (np.atleast_2d(np.asarray(a, np.float32)) for a in (X, Y, Z, O, C))
        n = O.shape[0]
        if n == 0:
            return
        buf = np.empty((n, 16), np.float32)
        for r in range(3):
            buf[:, r * 4 + 0] = X[:, r]
            buf[:, r * 4 + 1] = Y[:, r]
            buf[:, r * 4 + 2] = Z[:, r]
            buf[:, r * 4 + 3] = O[:, r]
        buf[:, 12:16] = C
        self.data.setdefault(kind, []).append(buf)

    def merged(self) -> dict[str, np.ndarray]:
        return {k: np.concatenate(v) for k, v in self.data.items() if v}


def yaw_scale_basis(yaw, sx, sy, sz, tilt_x=None, tilt_z=None):
    c, s = np.cos(yaw), np.sin(yaw)
    n = len(yaw)
    X = np.column_stack([c * sx, np.zeros(n), -s * sx])
    Y = np.column_stack([np.zeros(n), sy, np.zeros(n)])
    Z = np.column_stack([s * sz, np.zeros(n), c * sz])
    if tilt_x is not None:
        Y = Y + np.column_stack([tilt_x * sy, np.zeros(n), tilt_z * sy])
    return X, Y, Z


class TileScatter:
    plot_stats: dict = {}     # house plots over the whole build: built per type, and why not

    crossovers = {}          # side (-1 / 1) -> [(s0, s1), ...]: every drive built, route-wide (build.py resets it)
    landmarks = []           # churches / pubs tried in this tile: dicts for world.json "landmarks" (build.py resets it)

    @classmethod
    def _count(cls, key, n=1):
        cls.plot_stats[key] = cls.plot_stats.get(key, 0) + n

    def __init__(self, i, j, seed, cls_pad, H_pad, road_d_pad, sampler, route, osm, water, treeline, region_style,
                 osm_mapped_pad, zone=None, upland_m=rs.UPLAND_M, arms=None, plan=None, regions=None, moor_grid=None):
        """regions (British worlds, backlog V-011): the world's regions.RegionGrid; walls, trees, crags, moor shrubs
        and house finishes then follow the region's rules. moor_grid: the grid whose moor line the moor shrubs
        follow (None: upland_m, as given by --upland). Without regions everything is as before."""
        self.i, self.j = i, j
        self.ox, self.oz = i * TILE, j * TILE
        self.seed = seed
        # Journeys (build_journey.py): seeded by the tile's place in the journey's shared plane and noise drawn
        # there too, so a tile is the same whichever section builds it (0 offset for ordinary worlds).
        pox, poz = float(getattr(route.proj, "ox", 0.0)), float(getattr(route.proj, "oz", 0.0))
        gi, gj = int(round(pox / TILE)), int(round(poz / TILE))
        self.gi_gj = (gi, gj)
        self.rng = np.random.default_rng([seed & 0xFFFFFFFF, (i + gi + 100000) & 0xFFFFFFFF, (j + gj + 100000) & 0xFFFFFFFF])
        self.noise = Noise(seed ^ 0x51ED, pox, poz)
        self.cls = cls_pad
        self.H = H_pad
        self.road_d = np.nan_to_num(road_d_pad, nan=1e9, posinf=1e9)
        self.sampler = sampler
        self.route = route
        self.osm = osm
        self.water = water
        self.treeline = treeline
        self.style = region_style
        self.osm_mapped = osm_mapped_pad
        gz, gx = np.gradient(H_pad, HI_RES)
        self.slope = np.degrees(np.arctan(np.hypot(gx, gz)))
        self.inst = Instances()
        self.complex_buildings: list = []
        self.block = np.zeros_like(cls_pad, dtype=bool)  # occupied by buildings (+2 m: keeps scatter off them)
        self.plots = np.zeros_like(cls_pad, dtype=bool)  # house plots taken, exactly (no margin)
        # Roadside zones (see roadside.py); without them everything behaves as before.
        self.zones_on = zone is not None
        self.zone = zone if zone is not None else np.zeros(cls_pad.shape, np.uint8)
        self.upland_m = upland_m
        # Side-road junctions near this tile (junctions.ArmIndex); road_d already counts side roads.
        self.arm_index = arms
        # Route-wide roadside plan (plan.py): boundary kinds, woods and field gates from the terrain.
        self.plan = plan
        self.regions = regions
        self.moor_grid = moor_grid
        self.arms_near = arms.near(self.ox, self.oz, self.ox + TILE, self.oz + TILE, 48.0) if arms is not None else []

    # -- raster helpers -------------------------------------------------
    def _px(self, x, z):
        c = np.clip(np.round((x - self.ox) / HI_RES).astype(int) + PAD, 0, self.cls.shape[1] - 1)
        r = np.clip(np.round((z - self.oz) / HI_RES).astype(int) + PAD, 0, self.cls.shape[0] - 1)
        return r, c

    def _height(self, x, z):
        fx = (x - self.ox) / HI_RES + PAD
        fz = (z - self.oz) / HI_RES + PAD
        x0 = np.clip(np.floor(fx).astype(int), 0, self.H.shape[1] - 2)
        z0 = np.clip(np.floor(fz).astype(int), 0, self.H.shape[0] - 2)
        tx = np.clip(fx - x0, 0, 1)
        tz = np.clip(fz - z0, 0, 1)
        H = self.H
        a = H[z0, x0] * (1 - tx) + H[z0, x0 + 1] * tx
        b = H[z0 + 1, x0] * (1 - tx) + H[z0 + 1, x0 + 1] * tx
        return a * (1 - tz) + b * tz

    def _candidates(self, cell):
        n = int(TILE / cell)
        gx, gz = np.meshgrid(np.arange(n), np.arange(n))
        x = self.ox + (gx.ravel() + self.rng.random(n * n)) * cell
        z = self.oz + (gz.ravel() + self.rng.random(n * n)) * cell
        return x, z

    def _river_clear(self, x, z, extra):
        """Points more than `extra` m past a river's bank, and always outside the ribbon the game draws (V-013:
        width / 2 + water_clear.GAME_PAD). Measured to the line between the river's points (it was the nearest point)."""
        wc = self.water_clear
        if wc is None or wc.tree is None:
            return np.ones(len(x), bool)
        return wc.river_gap(x, z, 40.0) > max(extra, wclear.GAME_PAD)

    @property
    def water_clear(self):
        """The water the game draws (water_clear.WaterClear; None without water): V-013, nothing built in it."""
        return wclear.WaterClear.of(self.water)

    def _wet(self, quad, clearance=True) -> bool:
        """A footprint in or by the water the game draws (within its bank clearance: water_clear.CLEARANCE). Its base,
        for a lake's height rule: the lowest ground under its corners."""
        wc = self.water_clear
        if wc is None:
            return False
        q = np.asarray(quad, np.float64)
        return not wc.quad_clear(q, clearance=clearance, y=float(np.min(self.sampler(q[:, 0], q[:, 1]))))

    def _dry(self, x, z, y=None):
        """Per point: not in the water the game draws (V-013; y: its base, for a lake's height rule). Trees, bushes,
        lawn, moor shrubs and boundary pieces there are left out as they are added, after every random draw, so nothing
        else in the tile moves."""
        wc = self.water_clear
        if wc is None:
            return np.ones(len(np.atleast_1d(x)), bool)
        return wc.points_clear(x, z, 0.0, y)

    # -- buildings ---------------------------------------------------------
    def buildings(self):
        """Every building is made up (owner, Nov 2026): the map only says where the built-up areas
        are. House plots along the roadside wherever the zone is TOWN (houses.py), then farmsteads
        out in the fields; with no map data at all, a few made-up village rows as before."""
        if self.zones_on:
            self._frontage()
        self._procedural_buildings()

    def _house_colour(self, rng, kind):
        """Wall colour for a house type: whitewashed cottages, brick or rendered flats, some render
        and brick among the stone in stone country; otherwise the region's usual mix."""
        r = rng.random()
        if kind == "cottage" and r < 0.45:
            pal = [(0.92, 0.91, 0.87), (0.88, 0.87, 0.80)]
        elif kind == "flats":
            pal = WALL_COLOURS["brick"] if r < 0.5 else (WALL_COLOURS["render"] if r < 0.9 else [(0.62, 0.62, 0.60)])
        elif kind in ("semi", "detached", "bungalow") and self.style == "stone" and r < 0.45:
            pal = WALL_COLOURS["render"] if r < 0.25 else WALL_COLOURS["brick"]
        else:
            return self._wall_colour()
        c = np.array(pal[int(rng.integers(len(pal)))]) * rng.uniform(0.93, 1.05)
        return [round(float(v), 3) for v in np.clip(c, 0, 1)] + [1.0]

    def _emit_rect(self, cx, cz, length, depth, ang, height, roof, wall_col=None, pitch=None, roof_col=None):
        """length along local X (angle `ang` from +X towards +Z); the local +Z face gets the door.
        roof: gable | hip | flat | barn; pitch in degrees (default: by roof kind).
        Returns (base, wall height, roof height, ridge runs along local X), or None when the
        building would stand on a road (then nothing is placed)."""
        c, s = math.cos(ang), math.sin(ang)
        hx, hz = length / 2, depth / 2
        corners = np.array([[cx + c * a - s * b, cz + s * a + c * b] for a, b in
                            ((-hx, -hz), (hx, -hz), (hx, hz), (-hx, hz))])
        if self._footprint_on_road(corners):
            return None
        if self._wet(corners):
            # (V-013) not in or by the water; the same draws as a building made, so the rest of the tile is as it was
            if wall_col is None:
                self._wall_colour()
            if roof != "flat":
                if pitch is None:
                    self.rng.uniform(14, 20) if roof == "barn" else self.rng.uniform(33, 44)
                if roof_col is None:
                    self._roof_colour("metal" if roof == "barn" else None)
            self._count("skip: water (building)")
            return None
        self._mark_block(corners, grow=1)
        hs_ = self.sampler(corners[:, 0], corners[:, 1])
        if not hasattr(self, "pads"):
            self.pads = []
        self.pads.append((np.asarray(corners, np.float64), float(np.median(hs_))))   # level the ground under it
        base = float(hs_.min()) - 0.4
        wall_h = float(hs_.max()) - base + height
        ox, oz = cx - self.ox, cz - self.oz
        X = [[c * length, 0, s * length]]
        Y = [[0, wall_h, 0]]
        Z = [[-s * depth, 0, c * depth]]
        wall_kind = "house_wall_flat" if roof == "flat" else "house_wall"
        self.inst.add(wall_kind, X, Y, Z, [[ox, base, oz]], [wall_col or self._wall_colour()])
        roof_h = 0.0
        along_x = depth <= length
        if roof != "flat":
            if pitch is None:
                pitch = self.rng.uniform(14, 20) if roof == "barn" else self.rng.uniform(33, 44)
            pitch = math.radians(pitch)
            # Ridge runs along the longer side.
            if depth > length:
                length, depth = depth, length
                c, s = -s, c
            roof_h = math.tan(pitch) * depth / 2
            ov = 0.35
            X = [[c * (length + ov * 2), 0, s * (length + ov * 2)]]
            Y = [[0, roof_h, 0]]
            Z = [[-s * (depth + ov * 2), 0, c * (depth + ov * 2)]]
            rc = roof_col or self._roof_colour("metal" if roof == "barn" else None)
            if roof == "barn":
                rc = list(rc[:3]) + [0.5]     # game props shader kind 5: alpha < 0.9 = corrugated sheet
            self.inst.add("house_roof_hip" if roof == "hip" else "house_roof", X, Y, Z, [[ox, base + wall_h, oz]], [rc])
        return base, wall_h, roof_h, along_x

    def _emit_slab(self, cx, cz, length, depth, ang, col):
        """A paved slab on the ground (drive, forecourt): a low box, its top just above the ground."""
        if length < 0.6 or depth < 0.6:
            return
        c, s = math.cos(ang), math.sin(ang)
        hx, hz = length / 2, depth / 2
        corners = np.array([[cx + c * a - s * b, cz + s * a + c * b] for a, b in
                            ((-hx, -hz), (hx, -hz), (hx, hz), (-hx, hz))])
        if self._footprint_on_road(corners, margin=0.2) or self._wet(corners, clearance=False):
            return
        self._mark_block(corners, grow=0)
        if not hasattr(self, "slabs"):
            self.slabs = []          # (cx, cz, length, depth, angle): lawn grass keeps off them (_lawn_grass)
        self.slabs.append((cx, cz, length, depth, ang))
        hs_ = self.sampler(corners[:, 0], corners[:, 1])
        base = float(hs_.min()) - 0.3
        top = float(hs_.max()) + 0.06
        self.inst.add("house_wall", [[c * length, 0, s * length]], [[0, top - base, 0]], [[-s * depth, 0, c * depth]],
                      [[cx - self.ox, base, cz - self.oz]], [list(col[:3]) + [STYLE_BLANK]])

    def _procedural_buildings(self):
        rng = self.rng
        n = self.noise
        placed = []

        def free(cx, cz, rad):
            for (px, pz, pr) in placed:
                if (px - cx) ** 2 + (pz - cz) ** 2 < (pr + rad) ** 2:
                    return False
            r, c = self._px(np.array([cx]), np.array([cz]))
            if self.road_d[r[0], c[0]] < rad + 4:
                return False
            k = int(rad / HI_RES) + 1  # keep clear of the roadside house plots
            if self.block[max(r[0] - k, 0):r[0] + k + 1, max(c[0] - k, 0):c[0] + k + 1].any():
                return False
            if self.cls[r[0], c[0]] in (WATER, ROCK) or self.slope[r[0], c[0]] > 16:
                return False
            return True

        route = self.route
        idxs = []
        if not (self.osm and self.osm.available):
            # No map data, so nothing says where the villages are: made-up rows of houses.
            route_samples_in_box(route, self.ox, self.oz, self.ox + TILE, self.oz + TILE, 11, idxs.append)
        for i in idxs:
            x, z = route.x[i], route.z[i]
            t = np.array([route.x[min(i + 3, route.n - 1)] - route.x[max(i - 3, 0)],
                          route.z[min(i + 3, route.n - 1)] - route.z[max(i - 3, 0)]])
            t /= np.linalg.norm(t) + 1e-9
            nrm = np.array([-t[1], t[0]])
            hw = float(route.half_width[i])
            for side in (-1, 1):
                for row in (0, 1):
                    off = hw + 8 + rng.uniform(0, 8) + row * 20
                    cx, cz = x + nrm[0] * off * side, z + nrm[1] * off * side
                    r, c = self._px(np.array([cx]), np.array([cz]))
                    cls = self.cls[r[0], c[0]]
                    village = cls == URBAN or n.fbm(np.array([cx / 1600 + 300]), np.array([cz / 1600]), 3)[0] > 0.42
                    if not village or rng.random() > (0.75 if row == 0 else 0.45):
                        continue
                    length = rng.uniform(7.5, 14)
                    depth = rng.uniform(6, 8.5)
                    if not free(cx, cz, max(length, depth) * 0.6):
                        continue
                    placed.append((cx, cz, max(length, depth) * 0.6))
                    ang = math.atan2(t[1], t[0])
                    self._emit_rect(cx, cz, length, depth, ang, rng.uniform(4.8, 6.2), "gable")
        # Farmsteads dotted through open farmland: a house and a barn.
        for k_farm in range(3):
            if rng.random() > 0.45:
                continue
            cx, cz = self.ox + rng.uniform(40, TILE - 40), self.oz + rng.uniform(40, TILE - 40)
            r, c = self._px(np.array([cx]), np.array([cz]))
            if self.cls[r[0], c[0]] not in (FARMLAND, MEADOW, GRASS) or not (60 < self.road_d[r[0], c[0]] < 400):
                continue
            if self.zone[r[0], c[0]] == rs.TOWN:
                continue
            ang = rng.uniform(0, math.pi)
            if not free(cx, cz, 30):
                continue
            placed.append((cx, cz, 30))
            ca, sa = math.cos(ang), math.sin(ang)
            # The farmhouse is a kit house (owner, 17 Nov 2026: "realism upgrades to all buildings";
            # it was a plain brick box with painted-on windows), in stone or old brick; the barn a
            # proper farm shed (game props shader style 3) with a second, lower one beside it.
            cards = [c for c in (hs.load_models().get("detached") or []) if c.get("kit")]
            done = False
            self._model_why = ""
            if cards and self.regions is not None:
                # British worlds: the farmhouse in the house palette where it stands, from a stream of its own
                # (never the tile's, so the region's palette moves nothing else in the tile)
                gi, gj = self.gi_gj
                frng = np.random.default_rng([self.seed & 0xFFFFFFFF, (self.i + gi + 100000) & 0xFFFFFFFF,
                                              (self.j + gj + 100000) & 0xFFFFFFFF, 0xFA, k_farm])
                card = cards[int(frng.integers(len(cards)))]
                away = np.array([-sa, ca])
                fm = np.array([cx, cz]) - away * float(card["depth"]) / 2
                done = self._emit_model(card, fm, np.array([ca, sa]), away, rng=frng,
                                        finish=self._kit_finish(card, frng, cx, cz))
            elif cards:
                card = cards[int(rng.integers(len(cards)))]
                away = np.array([-sa, ca])
                fm = np.array([cx, cz]) - away * float(card["depth"]) / 2
                wall = 6 if (self.style == "stone" or rng.random() < 0.35) else int(rng.choice([0, 1, 4]))
                done = self._emit_model(card, fm, np.array([ca, sa]), away, rng=rng,
                                        finish=(wall, int(rng.choice([0, 2])), int(rng.integers(8)), 3))
            if not done and self._model_why != "water":
                # (V-013: a farmhouse refused for the water gets no box in its place, so the tile's draws are as
                # before, when it was built there)
                self._emit_rect(cx, cz, rng.uniform(10, 13), rng.uniform(6.5, 8), ang, rng.uniform(5, 6), "gable")
            bc = BARN_COLOURS[int(rng.integers(len(BARN_COLOURS)))]
            g = float(rng.uniform(0.9, 1.08))
            bcol = [round(bc[0] * g, 3), round(bc[1] * g, 3), round(bc[2] * g, 3), STYLE_BARN]
            bx, bz = cx + ca * 24 - sa * 8, cz + sa * 24 + ca * 8
            bl, bd = rng.uniform(16, 26), rng.uniform(9, 13)
            self._emit_rect(bx, bz, bl, bd, ang, rng.uniform(4.6, 6.2), "barn", wall_col=bcol)
            if rng.random() < 0.6:
                # a lean-to / second shed behind the first
                sx, sz = bx - sa * (bd / 2 + 5.5), bz + ca * (bd / 2 + 5.5)
                self._emit_rect(sx, sz, bl * rng.uniform(0.6, 0.9), 8.0, ang, rng.uniform(3.4, 4.2), "barn", wall_col=bcol)

    # -- roadside: house plots in built-up areas (houses.py) ------------------------------
    def _frontage(self):
        """The house plots (houses.frontage_plots) that start in this tile. They come from a
        route-wide layout, so neighbouring tiles never overlap."""
        route = self.route
        x0, z0, x1, z1 = self.ox, self.oz, self.ox + TILE, self.oz + TILE
        for side in (-1, 1):
            # Churches and pubs (houses.plan_landmarks) first: their sites were chosen to fit, the houses round them
            # give way if a bend fans them together.
            plots = hs.frontage_plots(route, self.plan, self.seed, side)
            for plot in [p for p in plots if p.kind in hs.LANDMARKS] + [p for p in plots if p.kind not in hs.LANDMARKS]:
                i0 = int(round(plot.s / SPACING))
                if i0 >= route.n - 3:
                    continue
                px, pz = route.x[i0], route.z[i0]
                if x0 <= px < x1 and z0 <= pz < z1:
                    self._house_plot(plot)
                elif x0 - 60 <= px < x1 + 60 and z0 - 60 <= pz < z1 + 60:
                    self._mark_plot_area(plot)
        self._corner_houses()
        # ... then the built-up side streets (houses.streets_for), after the route's plots and corner houses so
        # those win: the same house code with the street standing in for the route.
        streets = getattr(self, "streets", None) or ()
        if streets:
            keep = (self.route, self.plan)
            try:
                for sr, sp, sd in streets:
                    if (sr.x.max() < x0 - 60 or sr.x.min() > x1 + 60 or sr.z.max() < z0 - 60 or sr.z.min() > z1 + 60):
                        continue
                    self.route, self.plan = sr, sp
                    for side in (-1, 1):
                        plots = hs.frontage_plots(sr, sp, sd, side)
                        for plot in ([p for p in plots if p.kind in hs.LANDMARKS]
                                     + [p for p in plots if p.kind not in hs.LANDMARKS]):
                            i0 = int(round(plot.s / SPACING))
                            if i0 >= sr.n - 3:
                                continue
                            px, pz = sr.x[i0], sr.z[i0]
                            if x0 <= px < x1 and z0 <= pz < z1:
                                self._house_plot(plot)
                            elif x0 - 60 <= px < x1 + 60 and z0 - 60 <= pz < z1 + 60:
                                self._mark_plot_area(plot)
            finally:
                self.route, self.plan = keep

    CORNER_VERGE = 2.2    # m beyond a side road's edge to the corner garden wall (a verge / footway)
    CORNER_CLEAR = 1.5    # m from that wall line to the side of a corner house
    CORNER_WALL_R = 1.5   # m: radius of the corner garden wall's turn

    def _corner_houses(self):
        """Street corners (owner, 14 Nov 2026): the house plots keep off side roads, which left the
        corners of every built-up junction empty. Each corner of a road junction that starts in this
        tile, in a built-up area, gets a detached model house facing the main road (square to it, its
        front behind the pavement as usual), its side 1.5 m clear of the side road's verge, and a low
        garden wall that follows the back of the pavement, turns the corner on the kerb's curve and
        runs along the side road to the back of the house. Skipped where a house already stands,
        on water or steep ground, on a second pass of the road or a turning loop."""
        cards = hs.load_models().get("detached")
        if not cards or not self.zones_on:
            return
        route = self.route
        for arm in self.arms_near:
            if arm.kind != "road" or not (self.ox <= arm.J[0] < self.ox + TILE and self.oz <= arm.J[1] < self.oz + TILE):
                continue
            i = int(np.clip(round(arm.s / SPACING), 0, route.n - 1))
            if route.duplicate[max(i - 15, 0):i + 16].any():
                continue
            for c in (-1, 1):
                rng = np.random.default_rng([self.seed & 0xFFFFFFFF, i, 50 + c])
                card = cards[int(rng.integers(len(cards)))]
                why = self._corner_house(arm, c, card, rng)
                if why is not True:
                    self._count("corner: " + str(why))

    def _corner_house(self, arm, c, card, rng):
        side = arm.side
        mw, md = float(card["width"]), float(card["depth"])
        front = max(hs.model_front(card), 0.0)
        pv = hs.pave(self.plan, arm.s, side)
        # A garden wall turns a tight corner (1.5 m), not the kerb's sweep.
        res = arm.corner(c, pv + 0.25, self.CORNER_VERGE, self.CORNER_WALL_R)
        if res is None:
            return "geometry"
        T1, T2, arc = res
        # The corner's apex: where the pavement's back line meets the side road's wall line.
        p_main = arm.J + arm.n * (arm.hw_main + pv + 0.25)
        q_arm = arm.J + arm.pv * c * (arm.hw + self.CORNER_VERGE)
        apex = _line_meet(p_main, arm.t, q_arm, arm.v)
        if apex is None:
            return "geometry"
        a_apex = float(np.dot(apex - arm.J, arm.t)) * c
        a_t1 = float(np.dot(T1 - arm.J, arm.t)) * c
        a_near = max(a_apex + self.CORNER_CLEAR, a_t1 + 0.3)   # the house's side nearest the side road
        # Slid away from the side road until clear of it: a side road leaving at an angle, or
        # bending after its mouth, comes closer to the back corner than to the front.
        spot = None
        for extra in np.arange(0.0, 10.01, 0.5):
            sc = arm.s + c * (a_near + mw / 2 + extra)
            if sc < 5.0 or sc > self.route.length - 5.0:
                return "route end"
            fm, xdir, nrm, quad = self._model_spot(sc, side, mw, md, front)
            edge = np.vstack([quad[k] + (quad[(k + 1) % 4] - quad[k]) * f for k in range(4) for f in np.linspace(0, 1, 6)])
            da = np.min(np.hypot(edge[:, None, 0] - arm.pts[None, :, 0], edge[:, None, 1] - arm.pts[None, :, 1]), axis=1)
            if (da >= arm.hw + self.CORNER_VERGE + 0.5).all() and not self._footprint_on_road(quad) and not self._quad_taken(quad):
                spot = (fm, xdir, nrm, quad, edge)
                break
        if spot is None:
            return "side road"
        fm, xdir, nrm, quad, edge = spot
        r, cc = self._px(edge[:, 0], edge[:, 1])
        if not (self.zone[r, cc] == rs.TOWN).any():
            return "not built-up"
        if self.plots[r, cc].any() or self.block[r, cc].any():
            return "taken"
        if (self.cls[r, cc] == WATER).any() or self.slope[r, cc].max() > 24:
            return "water or steep"
        gh = self._height(edge[:, 0], edge[:, 1])
        if float(gh.max() - gh.min()) > 3.0:
            return "steep"
        if not self._emit_model(card, fm, xdir, nrm, rng=rng):
            return self._model_why or "road"
        self._mark_block(np.array([quad[0] - nrm * (front + 0.3), quad[1] - nrm * (front + 0.3), quad[2], quad[3]]),
                         grow=0, mask=self.plots)
        self._count("corner house (model %s)" % card.get("name", card["type"].split(":")[-1]))
        # Garden wall: along the pavement from the house's far end to the start of the curve, round
        # the corner, then along the side road (following it) to the back of the house.
        far = fm + xdir * (mw / 2) * float(np.sign(np.dot(xdir, arm.t * c))) - nrm * (front - 0.25)   # the end away from the side road
        a_far = float(np.dot(far - arm.J, arm.t)) * c
        if a_far - a_t1 < 0.6:
            return True
        straight = np.array([arm.J + arm.n * (arm.hw_main + pv + 0.25) + arm.t * c * a for a in np.linspace(a_far, a_t1, 4)])
        back = float(np.dot(fm - arm.J, arm.n)) + md + 0.5        # the house's back, measured out from the road
        w2 = float(np.dot(T2 - arm.J, arm.v))
        ws = np.arange(w2 + 2.0, min(w2 + 40.0, arm.length - 3.0), 2.0)
        along = []
        if len(ws):
            dirs = arm.dir_at(ws)
            ro = np.column_stack([-dirs[:, 1], dirs[:, 0]]) * arm.sigma
            for pnt in arm.point_at(ws) + ro * c * (arm.hw + self.CORNER_VERGE):
                if float(np.dot(pnt - arm.J, arm.n)) > back:
                    break
                along.append(pnt)
        line = np.vstack([straight, arc] + ([np.array(along)] if along else []))
        self._emit_line_clear("wall_low", line, 0.6)
        self._count("corner wall")
        return True

    def _emit_line_clear(self, kind, line, margin, verge_side=False):
        """A boundary along a polyline, cut wherever it would cross a road (the route or any side
        road, exact test every 0.5 m). Real side streets bend straight out of their mouths, and a
        corner wall laid out from the mouth's straight frame could land in the street."""
        P = _densify_line(np.asarray(line, np.float64), 0.5)
        ok = self._road_clear(P, margin)
        kw = dict(roadside=True, verge_side=True) if verge_side else dict(roadside=True, clip=False)
        run = []
        for p, good in zip(P, ok):
            if good:
                run.append(p)
            else:
                if len(run) > 2:
                    self._emit_line(kind, np.array(run), **kw)
                run = []
        if len(run) > 2:
            self._emit_line(kind, np.array(run), **kw)

    def _mark_plot_area(self, plot):
        """A plot that starts in a neighbouring tile but reaches into this one's padded rasters:
        its ground (pavement to the back of the house) goes into the block mask, so this tile's trees
        and bushes keep out of the house built there."""
        route = self.route
        i0 = int(round(plot.s / SPACING))
        i1 = min(int(round((plot.s + plot.width) / SPACING)), route.n - 1)
        if i1 - i0 < 1:
            return
        p0 = np.array([route.x[i0], route.z[i0]])
        p1 = np.array([route.x[i1], route.z[i1]])
        ln = float(np.linalg.norm(p1 - p0))
        if ln < 1.0:
            return
        t = (p1 - p0) / ln
        nrm = np.array([-t[1], t[0]]) * plot.side
        hw = float(route.half_width[i0:i1 + 1].max())
        v0, v1 = hw + hs.pave(self.plan, plot.s + plot.width / 2, plot.side), hw + plot.reach + 1.0
        rect = np.array([p0 + nrm * v0, p1 + nrm * v0, p1 + nrm * v1, p0 + nrm * v1])
        self._mark_block(rect, grow=1)
        # ...and this tile's model houses keep out of it (_quad_taken): the neighbour builds there.
        if not hasattr(self, "model_quads"):
            self.model_quads = []
        self.model_quads.append(rect)

    def _house_plot(self, plot):
        """Fit one plot to the road and build it. Everything is laid out in the plot's own frame:
        u along the road from the plot's start, v away from the road's centre line."""
        route = self.route
        side = plot.side
        i0 = int(round(plot.s / SPACING))
        rng = np.random.default_rng([self.seed & 0xFFFFFFFF, i0, 3 + side])
        hw_med = float(np.median(route.half_width))
        row = plot.kind in hs.SHALLOW and not plot.model
        frame = None
        n = plot.units
        why = "short"
        # A procedural row on a bend is tried shorter, house by house; a terrace of two models is
        # tried as one. Models are rigid, so their plots must be nearly straight.
        tries = range(plot.units, 0, -1) if row else (range(plot.model, 0, -1) if plot.model else (plot.units,))
        for n in tries:
            width = plot.width * n / (plot.model if plot.model else plot.units) if (row or plot.model) else plot.width
            i1 = min(int(round((plot.s + width) / SPACING)), route.n - 1)
            if i1 - i0 < 2:
                return
            seg = slice(i0, i1 + 1)
            if route.duplicate[seg].any():
                self._count("skip: second pass / turning loop")
                return
            p0 = np.array([route.x[i0], route.z[i0]])
            p1 = np.array([route.x[i1], route.z[i1]])
            chord = float(np.linalg.norm(p1 - p0))
            # Model plots follow bends house by house (_build_model), so they only need what a
            # procedural row needs: not a hairpin.
            if chord < 0.75 * width:
                why = "bend"
                continue
            t = (p1 - p0) / chord
            nrm = np.array([-t[1], t[0]]) * side  # from the road towards the plot
            road = np.column_stack([route.x[seg], route.z[seg]]) - p0
            bulge = max(0.0, float((road @ nrm).max()))  # road curving towards the plot
            if bulge > (3.5 if plot.model else 2.5):
                why = "bend"
                continue
            hw = float(route.half_width[seg].max())
            kerb = hw + bulge
            # Only where this stretch of roadside really is built-up.
            f = np.linspace(0.1, 0.9, max(3, int(chord / 6) + 2))
            probe = p0 + np.outer(f * chord, t) + nrm * (kerb + rs.PROBE)
            r, c = self._px(probe[:, 0], probe[:, 1])
            if not (self.zone[r, c] == rs.TOWN).all():
                why = "not built-up"
                continue
            pv = hs.pave(self.plan, plot.s + plot.width / 2, plot.side)
            v0 = kerb + pv
            v1 = v0 + plot.setback + plot.depth + 0.8
            U, V = np.meshgrid(np.linspace(-0.8, chord + 0.8, max(3, int(chord / 2) + 2)),
                               np.linspace(v0 + 0.3, v1, max(4, int((v1 - v0) / 2) + 2)))
            fx = p0[0] + t[0] * U.ravel() + nrm[0] * V.ravel()
            fz = p0[1] + t[1] * U.ravel() + nrm[1] * V.ravel()
            r, c = self._px(fx, fz)
            # Another road in the way: this road again (a second pass close by), or a side road. The
            # 2 m distance raster reads up to 1.4 m short at a pixel, so this road is measured
            # exactly and the raster only says whether something else is nearer.
            dr = route.nearest(fx, fz, 80.0)[0]
            if (dr < hw + 1.0).any() or ((self.road_d[r, c] < hw_med + 2.0) & (self.road_d[r, c] < dr - 1.6)).any():
                why = "side road"
                continue
            if (self.cls[r, c] == WATER).any():
                why = "water"
                continue
            # (V-013) nor in or by the water the game draws, rivers and canals too: the plot's whole ground, to the
            # back of a Voxel Village plot when the game draws its houses as those
            vb = max(v1, v0 + wclear.voxel_depth(plot.kind)) if plot.model else v1
            if self._wet(np.array([p0 + t * -0.8 + nrm * v0, p0 + t * (chord + 0.8) + nrm * v0,
                                   p0 + t * (chord + 0.8) + nrm * vb, p0 + t * -0.8 + nrm * vb])):
                why = "water"
                continue
            # Taken by another plot (the layout never overlaps them, but plots fan together on the
            # inside of a bend). Tested 1 m inside this plot's ends, against exact footprints: the
            # scatter mask has a 2 m margin and flagged every neighbour across a side passage.
            inner = (U.ravel() > 1.0) & (U.ravel() < chord - 1.0)
            if self.plots[r[inner], c[inner]].any():
                why = "occupied"
                continue
            gh = self._height(fx, fz)
            if self.slope[r, c].max() > 24 or float(gh.max() - gh.min()) > 3.5:
                why = "steep"
                continue
            frame = _PlotFrame(self, p0, t, nrm, chord, chord / width, kerb, v0 + plot.setback, pave=pv)
            if not plot.model:
                self._mark_block(np.array([frame.at(0.0, v0), frame.at(chord, v0), frame.at(chord, v1), frame.at(0.0, v1)]),
                                 grow=0, mask=self.plots)
            break
        if frame is None:
            self._count("skip: " + why)
            if plot.kind in hs.LANDMARKS:
                self._landmark(plot, False, why)
            return
        if plot.model:
            if not self._build_model(plot, n, frame, rng):
                water = self._model_why == "water"
                self._count("skip: water" if water else "skip: side road")
                if plot.kind in hs.LANDMARKS:
                    self._landmark(plot, False, "in or by the water" if water else "another house / a road in the way")
                return
            card = hs.model_card(plot.kind, plot.variant)
            self._count("%s (model %s)" % (plot.kind, card.get("name", card["type"].split(":")[-1])))
            if plot.kind in hs.LANDMARKS:
                self._landmark(plot, True, "", card)     # no back row: a churchyard / beer garden reaches back
                return
            self._back_row(plot, n * int(card.get("units", 1)), frame, rng, i0)
            return
        self._count(plot.kind)
        if row:
            self._build_row(plot, n, frame, rng)
        else:
            getattr(self, "_build_" + plot.kind)(plot, frame, rng)
        self._back_row(plot, n, frame, rng, i0)

    def _landmark(self, plot, built, why, card=None):
        """Note a church / pub plot for the build log and world.json "landmarks" (the game leaves its own
        village churches out when the world has this list)."""
        street = bool(getattr(self.route, "is_street", False))
        rec = {"kind": plot.kind, "built": bool(built), "side": int(plot.side), "street": street,
               "s": round(float(self.route.s_junction if street else plot.s), 1)}
        if street:
            rec["up_street"] = round(float(plot.s), 1)
        if built and getattr(self, "model_quads", None):
            q = self.model_quads[-1]
            c = q.mean(0)
            rec.update({"x": round(float(c[0]), 2), "z": round(float(c[1]), 2),
                        "model": (card or {}).get("name", ""), "type": (card or {}).get("type", "")})
        if not built:
            rec["why"] = why
        TileScatter.landmarks.append(rec)

    def _kit_finish(self, card, rng, x=None, z=None):
        """(wall, roof, door, secondary) finish numbers for a kit house (game house_kit.gdshader).
        British worlds (self.regions; x, z = where the house stands): the house palette there (the settlement's,
        else the region's, regions.RegionGrid.palette_at): its kit wall if the model offers it, else the model's
        first wall in the palette's main finish family, else in its second, else the model's own pick; likewise
        its kit roof. The draws are the same four whatever the palette says."""
        f = card.get("finishes") or {}
        walls, roofs, secs = f.get("walls") or [0], f.get("roofs") or [0], f.get("second") or [3]
        wall = int(rng.choice(walls))
        if self.regions is not None and x is not None:
            roof, door, sec = int(rng.choice(roofs)), int(rng.integers(8)), int(rng.choice(secs))
            pal = self.regions.palette_at(float(x), float(z))
            if pal:
                offer = [int(w) for w in walls]
                fam = [w for fin in (pal["main"], pal["second"]) for w in offer
                       if w in regmod.KIT_FAMILY.get(int(fin), ())]       # (the model's own order)
                wall = int(pal["kit_wall"]) if int(pal["kit_wall"]) in offer else (fam[0] if fam else wall)
                roof = int(pal["kit_roof"]) if int(pal["kit_roof"]) in [int(r) for r in roofs] else roof
            return wall, roof, door, sec
        if self.style == "stone" and rng.random() < 0.3:
            wall = 6                                     # stone country: some stone houses
        return wall, int(rng.choice(roofs)), int(rng.integers(8)), int(rng.choice(secs))

    def _kit_colour(self, finish, rng):
        wall, roof, door, sec = finish
        return [float(rng.uniform(0.9, 1.04)), (wall + 0.5) / 16.0, (roof + 0.5) / 16.0, (door * 16 + sec + 0.5) / 256.0]

    def _emit_model(self, card, front_mid, xdir, away, turn=False, rng=None, finish=None) -> bool:
        """One installed house model (instance type card["type"], house_<kind>:<folder>; game
        models.gd registers the same names). The
        model is real size with its front edge on local z = 0, so the transform only turns it,
        stands it on the ground and leans its base line along the slope of the ground (a shear:
        walls stay upright, the eaves follow the street, as terraces on a hill do).
        front_mid: the middle of its front edge; xdir: local +X; away: unit vector from the road
        (the building reaches that way). turn: face away from the road. False if it would stand on
        a road (nothing placed). rng: a slight tint per house (weathered brick, cleaner render),
        so a street of the same model isn't a row of copies (scan.gdshader instance_tint). self._model_why: why the
        last one was refused ("road" / "water"; "" when built)."""
        self._model_why = ""
        width, depth = float(card["width"]), float(card["depth"])
        zdir = -away                                  # local +Z looks back at the road
        if turn:
            front_mid = front_mid + away * depth
            xdir, zdir = -xdir, away
        back = -zdir
        corners = np.array([front_mid - xdir * width / 2, front_mid + xdir * width / 2,
                            front_mid + xdir * width / 2 + back * depth, front_mid - xdir * width / 2 + back * depth])
        if self._footprint_on_road(corners) or self._quad_taken(corners):   # on a road, or on another house
            self._model_why = "road"
            return False
        # (V-013) not in or by the water: the ground the game gives it (its plot, front garden and all)
        wet = self._wet(wclear.plot_quad(card, front_mid, xdir, zdir))
        if wet:
            self._model_why = "water"
            self._count("skip: water (house)")
        else:
            self._mark_block(corners, grow=1)
        # Ground at each end: the lower of its front and back corners, so no edge hangs in the air
        # (on the level plots by the road they are all the same).
        hc = self.sampler(corners[:, 0], corners[:, 1])
        ha, hb = float(min(hc[0], hc[3])), float(min(hc[1], hc[2]))
        slope = float(np.clip((hb - ha) / max(width, 1.0), -0.08, 0.08))
        y = (ha + hb) / 2 + 0.04                      # just clear of the ground: its lawn or paving shows
        # A level pad under it (owner, 17 Nov 2026: houses sunk into hillsides): the build's first
        # pass collects these and the second levels the ground to them (build._apply_pads), at the
        # ground of the edge facing the street, so the house stands at street level, cut into the hill.
        street = corners[2:4] if turn else corners[0:2]
        lvl = float(np.mean(self.sampler(street[:, 0], street[:, 1])))
        if not wet:
            if not hasattr(self, "pads"):
                self.pads = []
            self.pads.append((np.asarray(corners, np.float64), lvl))
            if not hasattr(self, "model_quads"):
                self.model_quads = []
            self.model_quads.append(np.asarray(corners, np.float64))
        tint = [1.0, 1.0, 1.0, 1.0]
        if card.get("kit"):
            r = rng if rng is not None else self.rng
            tint = self._kit_colour(finish if finish is not None else self._kit_finish(card, r, *front_mid), r)
        elif rng is not None:
            b = float(rng.uniform(0.88, 1.04))
            warm = float(rng.uniform(-0.035, 0.035))
            tint = [min(1.0, b * (1.0 + warm)), min(1.0, b), min(1.0, b * (1.0 - warm)), 1.0]
        if wet:
            return False             # (after the same draws as a house made: the rest of the stream is as it was)
        self.inst.add(card["type"], [[xdir[0], slope, xdir[1]]], [[0.0, 1.0, 0.0]], [[zdir[0], 0.0, zdir[1]]],
                      [[front_mid[0] - self.ox, y, front_mid[1] - self.oz]], [tint])
        return True

    def _build_model(self, plot, n, F, rng) -> bool:
        """A plot built from an installed model: n of it side by side along the road. Each house is
        placed on its own (owner, 14 Nov 2026: "fit better on corners"): square to the road where
        its own middle is, as close to the pavement as its front corners allow, the next one moved
        along until it no longer overlaps (terraces step round a bend: touching at the front on the
        outside, at the back on the inside). Houses that would run past the plot's end are left
        out. A model with "front" < 0 brings its own strip of pavement, which tucks under ours."""
        self._model_why = ""
        card = hs.model_card(plot.kind, plot.variant)
        if card.get("kit"):
            return self._build_kit(plot, n, F, rng, card)
        mw, md = float(card["width"]), float(card["depth"])
        front = hs.model_front(card)
        side = plot.side
        s_end = plot.s + plot.width + 1.0
        placed = []
        s_c = plot.s + mw / 2 + max(0.0, (plot.width - n * mw) / 2)
        for k in range(n):
            spot = None
            lo = s_c if not placed else placed[-1][0] + 0.55 * mw
            q = lo
            while q + mw / 2 <= s_end:
                cand = self._model_spot(q, side, mw, md, front)
                if not self._quad_taken(cand[3]):
                    spot = (q,) + cand
                    break
                q += 0.25
            if spot is None:
                break
            q, fm, xdir, nrm, quad = spot
            if not self._emit_model(card, fm, xdir, nrm, rng=rng):
                break
            self._mark_block(np.array([quad[0] - nrm * (front + 0.3), quad[1] - nrm * (front + 0.3), quad[2], quad[3]]),
                             grow=0, mask=self.plots)
            placed.append((q, fm, xdir, nrm, quad))
            if card.get("front_wall"):
                # Its lawn has no boundary of its own: a low wall along the pavement, open at the drives.
                self._front_wall(q, side, mw, card["front_wall"])
        return len(placed) > 0

    # Front-garden boundary styles per house family (house-kit models): weights for a low brick wall,
    # a low hedge, a wooden fence, or an open-plan lawn.
    FRONTAGE = {"victorian": (0.65, 0.2, 0.0, 0.15), "1930s": (0.45, 0.45, 0.0, 0.1), "villa": (0.6, 0.4, 0.0, 0.0),
                "postwar": (0.25, 0.2, 0.1, 0.45), "1960s": (0.25, 0.2, 0.1, 0.45), "1970s": (0.2, 0.2, 0.1, 0.5),
                "1990s": (0.2, 0.2, 0.1, 0.5),
                # the kit cottages (owner, 20 Nov 2026): hedges, fences or open, never the brick garden
                # wall (it read wrong in front of stone and whitewash; a low stone wall would suit them)
                "cottage_row": (0.0, 0.45, 0.1, 0.45), "cottage_double": (0.0, 0.6, 0.1, 0.3),
                "cottage_dormer": (0.0, 0.6, 0.15, 0.25)}
    PATH_COL = (0.62, 0.60, 0.56)
    DRIVE_COLS = ((0.27, 0.27, 0.28), (0.52, 0.44, 0.38), (0.6, 0.58, 0.54))   # tarmac, block paving, concrete

    def _build_kit(self, plot, n, F, rng, card):
        """A plot built from house-kit models (tools/blender/house_kit.py; owner, 15 Nov 2026): n
        houses side by side, each square to the road where it stands (terraces step round bends),
        a terrace's first and last house its end houses, one finish for the row (the odd house
        painted), a garage with a drive beside a detached house or bungalow, and the front gardens:
        a boundary (low wall with piers, low hedge, fence, or none) laid along the pavement's own
        curve, open at every path and drive, with a path to each front door."""
        mw, md = float(card["width"]), float(card["depth"])
        front = hs.model_front(card)
        side = plot.side
        ip = int(np.clip(round(plot.s / SPACING), 0, self.route.n - 1))     # (British: the palette at the plot)
        fin = self._kit_finish(card, rng, self.route.x[ip], self.route.z[ip])
        family = card.get("family", "")
        gcards = hs.garage_cards() if plot.garage > 0 else []
        gcard = gcards[int(rng.integers(len(gcards)))] if gcards else None
        gw = float(gcard["width"]) if gcard else 0.0
        houses_w = n * mw
        start = plot.s + max(0.0, (plot.width - houses_w - (plot.garage if gcard else 0.0)) / 2)
        g_left = bool(rng.random() < 0.5)
        h_start = start + (plot.garage if (gcard and g_left) else 0.0)
        s_end = h_start + houses_w + 1.0
        placed = []
        q = h_start + mw / 2
        for k in range(n):
            spot = None
            while q + mw / 2 <= s_end:
                cand = self._model_spot(q, side, mw, md, front)
                if not self._quad_taken(cand[3]):
                    spot = (q,) + cand
                    break
                q += 0.25
            if spot is None:
                break
            q, fm, xdir, nrm, quad = spot
            t = jmod._route_tangent(self.route, q)
            sign = 1.0 if float(xdir @ t) > 0 else -1.0      # model +X along increasing route distance?
            ucard = card
            if plot.kind in ("terrace", "cottage") and n >= 2 and k in (0, n - 1):
                first_is_left = sign > 0
                role = "end_left" if (k == 0) == first_is_left else "end_right"
                ucard = hs.role_card(plot.kind, family, role) or card
            ufin = (fin[0], fin[1], int(rng.integers(8)), fin[3])
            if plot.kind == "terrace" and rng.random() < 0.12:
                ufin = (int(rng.choice([3, 4])), fin[1], ufin[2], fin[3])     # the odd house rendered
            if not self._emit_model(ucard, fm, xdir, nrm, rng=rng, finish=ufin):
                break
            self._mark_block(np.array([quad[0] - nrm * (front + 0.3), quad[1] - nrm * (front + 0.3), quad[2], quad[3]]),
                             grow=0, mask=self.plots)
            placed.append((q, sign, ucard))
            q += mw
        if not placed:
            return False
        lo = min(p[0] for p in placed) - mw / 2
        hi = max(p[0] for p in placed) + mw / 2
        gaps, paths, drives = [], [], []
        for (qc, sign, ucard) in placed:
            for dx in ucard.get("doors", []):
                sd = qc + sign * float(dx)
                gaps.append((sd - 0.6, sd + 0.6))
                paths.append(sd)
            for (a, b) in ucard.get("drives", []):
                s0, s1 = sorted((qc + sign * float(a), qc + sign * float(b)))
                gaps.append((s0, s1))
                drives.append((s0 + 0.15, s1 - 0.15, front + md * 0.5))
        if gcard is not None:
            qg = (h_start - plot.garage + 0.3 + gw / 2) if g_left else (hi + 0.3 + gw / 2)
            spot = self._model_spot(qg, side, gw, float(gcard["depth"]), front + 1.2)
            if not self._quad_taken(spot[3]) and self._emit_model(gcard, spot[0], spot[1], spot[2], rng=rng, finish=fin):
                self._mark_block(spot[3], grow=0, mask=self.plots)
                gaps.append((qg - gw / 2, qg + gw / 2))
                drives.append((qg - gw / 2 + 0.1, qg + gw / 2 - 0.1, front + 1.2))
                lo, hi = min(lo, qg - gw / 2 - 0.3), max(hi, qg + gw / 2 + 0.3)
        w = self.FRONTAGE.get(family, (0.3, 0.3, 0.1, 0.3))
        style = ("wall", "hedge", "fence", "open")[int(rng.choice(4, p=np.array(w) / sum(w)))]
        self._garden_boundary(lo, hi, side, gaps, style)
        for sd in paths:
            self._garden_slab(sd, side, 0.05, front - 0.05, 1.0, self.PATH_COL)
        dcol = self.DRIVE_COLS[int(rng.integers(len(self.DRIVE_COLS)))]
        for (s0, s1, depth) in drives:
            self._garden_slab((s0 + s1) / 2, side, 0.05, depth, s1 - s0, dcol)
            # where a drive meets the road: the game drops the kerb there (world.json roadside
            # crossovers_left / right; game road.gd _pavements)
            if not getattr(self.route, "is_street", False):       # a side street's drives have no route kerb
                TileScatter.crossovers.setdefault(int(side), []).append((round(float(s0), 2), round(float(s1), 2)))
        self._count("frontage: " + style)
        return True

    def _garden_slab(self, s, side, v0, v1, width, col):
        """A paved strip from v0 to v1 metres behind the back of the pavement at route distance s
        (a path or a drive), square to the road there."""
        if v1 - v0 < 0.5 or width < 0.6:
            return
        p, t, nrm, hw = self._road_frame(s, side)
        c = p + nrm * (hw + hs.pave(self.plan, s, side) + (v0 + v1) / 2)
        self._emit_slab(c[0], c[1], width, v1 - v0, math.atan2(t[1], t[0]), col)

    def _garden_boundary(self, s0, s1, side, gaps, style):
        """Front-garden boundary along the back of the pavement from route distance s0 to s1,
        following its curve, open at the gaps (s ranges). Brick piers either side of each opening
        in a wall."""
        if style == "open" or s1 - s0 < 1.0:
            return
        kind = {"wall": "wall_low", "hedge": "hedge_low", "fence": "fence"}[style]
        off = {"wall": 0.25, "hedge": 0.5, "fence": 0.15}[style]
        cuts = []
        for a, b in sorted(gaps):
            if cuts and a <= cuts[-1][1] + 0.4:
                cuts[-1][1] = max(cuts[-1][1], b)
            else:
                cuts.append([a, b])
        a = s0
        for g0, g1 in cuts + [[s1, s1]]:
            b = min(g0, s1)
            if b - a > 0.6:
                qs = np.linspace(a, b, max(2, int((b - a) / 2.0) + 2))
                pts = []
                for qq in qs:
                    pp, _, nrm, hw = self._road_frame(qq, side)
                    pts.append(pp + nrm * (hw + hs.pave(self.plan, qq, side) + off))
                self._emit_line(kind, np.array(pts), roadside=True, clip=False)
                if style == "wall":
                    for qe in (a, b):
                        if s0 + 0.3 < qe < s1 - 0.3:
                            pp, _, nrm, hw = self._road_frame(qe, side)
                            self._gatepost(pp + nrm * (hw + hs.pave(self.plan, qe, side) + off), brick=True)
            a = max(a, g1)

    def _quad_taken(self, quad):
        """Does a house footprint overlap a model house already placed in this tile (exact, 5 cm
        tolerance)? Houses of one plot step round a bend, and neighbouring plots can fan together."""
        ctr = quad.mean(0)
        for q in getattr(self, "model_quads", []):
            if float(np.hypot(*(q.mean(0) - ctr))) < 30.0 and _quads_overlap(quad, q):
                return True
        return False
    def _road_frame(self, s, side):
        """Route point, tangent and normal (towards `side`) at route distance s, and half width."""
        route = self.route
        p = jmod._route_point(route, s)
        t = jmod._route_tangent(route, s)
        i = int(np.clip(round(s / SPACING), 0, route.n - 1))
        return p, t, np.array([-t[1], t[0]]) * side, float(route.half_width[i])

    def _model_spot(self, s, side, mw, md, front):
        """Where a model house w x d goes with its middle at route distance s: the middle of its
        front edge, its +X and away directions, and its footprint. Its front stands `front` behind
        the back of the pavement at its nearest point (the inside corner on a bend)."""
        p, t, nrm, hw = self._road_frame(s, side)
        ang = math.atan2(nrm[0], -nrm[1])
        xdir = np.array([math.cos(ang), math.sin(ang)])
        pv = hs.pave(self.plan, s, side)
        v = hw + pv + front
        f = np.linspace(-0.5, 0.5, 5)
        for _ in range(3):
            pts = p + nrm * v + np.outer(f * mw, xdir)
            d, _, hwp, _ = self.route.nearest(pts[:, 0], pts[:, 1], 60.0)
            short = (hwp + pv + front) - np.where(np.isfinite(d), d, 1e9)
            if short.max() <= 0.02:
                break
            v += float(short.max())
        fm = p + nrm * v
        quad = np.array([fm - xdir * mw / 2, fm + xdir * mw / 2, fm + xdir * mw / 2 + nrm * md, fm - xdir * mw / 2 + nrm * md])
        return fm, xdir, nrm, quad

    def _front_wall(self, s, side, mw, gaps):
        """A low garden wall along the back of the pavement (following its curve) across one model
        house's frontage, open at its `gaps` (metres from the house's middle along the road)."""
        cuts = sorted((float(a), float(b)) for a, b in gaps)
        a = -mw / 2
        for g0, g1 in cuts + [(mw / 2, mw / 2)]:
            b = min(g0, mw / 2)
            if b - a > 0.6:
                qs = np.linspace(s + a, s + b, max(2, int((b - a) / 2.0) + 2))
                pts = []
                for q in qs:
                    pp, _, nrm, hw = self._road_frame(q, side)
                    pts.append(pp + nrm * (hw + hs.pave(self.plan, q, side) + 0.25))
                self._emit_line("wall_low", np.array(pts), roadside=True, clip=False)
            a = max(a, g1)

    def _back_row(self, plot, n, F, rng, i0):
        """A second row behind the gardens, in the middle of a town: the backs of the houses on the
        next street, parallel with the road like everything else. Without it a town is one house
        deep with open fields behind. Only behind shallow plots (it must stay inside this tile's
        padded rasters), on ground that isn't steep, and never on water or another plot."""
        core = float(smoothstep(60.0, 220.0, self.plan.town_dist[i0])) if self.plan is not None else 0.5
        terrace = plot.kind == "terrace"
        if rng.random() > (0.15 + 0.6 * core if terrace else 0.45 * core):
            return
        back = F.front + plot.depth
        v0 = max(back + float(rng.uniform(10.0, 15.0)), F.kerb + 24.0)   # gardens between; beyond the level shelf
        depth = float(rng.uniform(7.0, 8.5))
        if v0 + depth > F.kerb + 40.0:
            return
        if terrace:
            u0, u1 = 0.0, F.chord
        else:
            w = min(float(rng.uniform(8.0, 11.0)), F.chord)
            u0 = float(rng.uniform(0.0, F.chord - w)) if F.chord > w else 0.0
            u1 = u0 + w
        rect = np.array([F.at(u0, v0), F.at(u1, v0), F.at(u1, v0 + depth), F.at(u0, v0 + depth)])
        lim = (PAD - 1) * HI_RES
        if (rect[:, 0].min() < self.ox - lim or rect[:, 0].max() > self.ox + TILE + lim
                or rect[:, 1].min() < self.oz - lim or rect[:, 1].max() > self.oz + TILE + lim):
            return
        U, V = np.meshgrid(np.linspace(u0, u1, max(3, int((u1 - u0) / 2) + 2)), np.linspace(v0, v0 + depth, 5))
        P = F.at(0.0, 0.0) + np.outer(U.ravel(), F.t) + np.outer(V.ravel(), F.nrm)
        r, c = self._px(P[:, 0], P[:, 1])
        gh = self._height(P[:, 0], P[:, 1])
        if ((self.cls[r, c] == WATER).any() or self.plots[r, c].any() or self.block[r, c].any()
                or self.slope[r, c].max() > 16 or float(gh.max() - gh.min()) > 3.0
                or (self.road_d[r, c] < float(np.median(self.route.half_width)) + 18.0).any()):   # clear of every front row (on a bend the road comes round behind)
            return
        card = hs.model_card("terrace", plot.variant) if terrace else None
        if card is not None and float(card["width"]) <= F.chord + 0.5 and v0 + float(card["depth"]) <= F.kerb + 42.0:
            # The same terrace model, facing the road like the row in front: as many as fit.
            mw = float(card["width"])
            k = max(1, int((F.chord + 0.5) // mw))
            got = 0
            for j in range(k):
                got += self._emit_model(card, F.at(F.chord / 2 + (j - (k - 1) / 2) * mw, v0), F.xdir, F.nrm, rng=rng)
            if got:
                self._mark_block(rect, grow=0, mask=self.plots)
                self._count("back row")
            return
        cards = hs.load_models().get("detached") if not terrace else None
        if cards:
            # Behind semis and detached houses: a detached model facing its own street, so from
            # this road we see its back and its back garden.
            card = cards[int(rng.integers(len(cards)))]
            if float(card["width"]) <= F.chord + 1.0 and v0 + float(card["depth"]) <= F.kerb + 42.0:
                u = (u0 + u1) / 2 if F.chord > float(card["width"]) else F.chord / 2
                if self._emit_model(card, F.at(u, v0), F.xdir, F.nrm, turn=True, rng=rng):
                    self._mark_block(rect, grow=0, mask=self.plots)
                    self._count("back row")
                return
        col = self._house_colour(rng, plot.kind if terrace else "detached")
        if terrace and n > 1:
            col[3] = n / 32.0
        ctr = F.at((u0 + u1) / 2, v0 + depth / 2)
        # Turned round: its front doors are on the far side, on its own street.
        placed = self._emit_rect(ctr[0], ctr[1], u1 - u0, depth, F.ang + math.pi, float(rng.uniform(5.2, 5.9)),
                                 "gable" if terrace or rng.random() < 0.7 else "hip", wall_col=col)
        if placed is None:
            return
        self._mark_block(rect, grow=0, mask=self.plots)
        self._count("back row")
        base, wall_h, roof_h, along_x = placed
        if along_x and roof_h > 0 and (terrace or rng.random() < 0.6):
            self._chimneys(ctr, F.xdir, u1 - u0, n if terrace else 1, base + wall_h, roof_h, col)

    def _build_row(self, plot, n, F, rng):
        """Terrace or row of cottages: one long building, a front door per house."""
        cottage = plot.kind == "cottage"
        col = self._house_colour(rng, plot.kind)
        col[3] = n / 32.0 if n > 1 else 1.0  # props.gdshader reads the unit count from alpha
        placed = F.box(0.0, F.chord, F.front, F.front + plot.depth, plot.eaves, "gable", col,
                       rng.uniform(42, 50) if cottage else rng.uniform(33, 42))
        if placed is None:
            return   # would have stood on a road
        base, wall_h, roof_h, along_x = placed
        uw = F.chord / n
        if plot.setback > 0.8:
            # Gaps at the front doors, matching props.gdshader: 30% into each unit, mirrored on odd units.
            doors = [k * uw + (0.3 if k % 2 == 0 else 0.7) * uw for k in range(n)] if n > 1 else [uw / 2]
            F.wall(0.0, F.chord, [(u - 0.65, u + 0.65) for u in (F.door_u(0.0, F.chord, d) for d in doors)])
        if along_x and roof_h > 0:
            self._chimneys(F.at(F.chord / 2, F.front + plot.depth / 2), F.xdir, F.chord, n, base + wall_h, roof_h, col)

    def _build_semi(self, plot, F, rng):
        """Semi-detached pair with a drive down each side."""
        d = hs.DRIVE_W * F.k
        col = self._house_colour(rng, plot.kind)
        col[3] = 2 / 32.0
        hip = rng.random() < 0.5
        placed = F.box(d, F.chord - d, F.front, F.front + plot.depth, plot.eaves, "hip" if hip else "gable", col,
                       rng.uniform(32, 40))
        if placed is None:
            return
        base, wall_h, roof_h, along_x = placed
        length = F.chord - 2 * d
        paving = _paving(rng)
        F.slab(0.2, d - 0.15, F.kerb_back, F.front + plot.depth * 0.55, paving)
        F.slab(F.chord - d + 0.15, F.chord - 0.2, F.kerb_back, F.front + plot.depth * 0.55, paving)
        doors = [F.door_u(d, F.chord - d, x) for x in (0.15 * length, 0.85 * length)]
        F.wall(0.0, F.chord, [(0.0, d), (F.chord - d, F.chord)] + [(u - 0.65, u + 0.65) for u in doors])
        if along_x and roof_h > 0:
            ctr = F.at(F.chord / 2, F.front + plot.depth / 2)
            self._chimneys(ctr, F.xdir, length, 2, base + wall_h, roof_h, col, xs=[0.0] if hip else None)

    def _build_detached(self, plot, F, rng):
        """Detached house behind a front garden, with a garage (or just a drive) at one side."""
        m = 1.3 * F.k
        bw = plot.body * F.k
        gw = (plot.garage if plot.garage else hs.DRIVE_W) * F.k
        first = rng.random() < 0.5           # garage / drive before the house, or after it
        g0, b0 = (m, m + gw) if first else (m + bw, m)
        col = self._house_colour(rng, plot.kind)
        hip = rng.random() < 0.35
        placed = F.box(b0, b0 + bw, F.front, F.front + plot.depth, plot.eaves, "hip" if hip else "gable", col,
                       rng.uniform(33, 42))
        if placed is None:
            return
        base, wall_h, roof_h, along_x = placed
        paving = _paving(rng)
        if plot.garage:
            rec = float(rng.uniform(0.0, 1.5))   # the garage front sits back from the house front
            gcol = list(col[:3]) + [STYLE_GARAGE]
            F.box(g0, g0 + gw, F.front + rec, F.front + rec + 5.5, 2.35, "flat" if rng.random() < 0.6 else "gable",
                  gcol, 28.0)
            F.slab(g0 + 0.1, g0 + gw - 0.1, F.kerb_back, F.front + rec, paving)
        else:
            F.slab(g0 + 0.15, g0 + gw - 0.15, F.kerb_back, F.front + plot.depth * 0.6, paving)
        uc = b0 + bw / 2
        if plot.setback > 3.0 and rng.random() < 0.35:   # porch over the front door
            F.box(uc - 0.95, uc + 0.95, F.front - 1.1, F.front, 2.3, "flat", list(col[:3]) + [STYLE_BLANK])
        if rng.random() < 0.8:
            F.wall(0.0, F.chord, [(g0, g0 + gw), (uc - 0.65, uc + 0.65)])
        if along_x and roof_h > 0 and not hip and rng.random() < 0.8:
            ctr = F.at(uc, F.front + plot.depth / 2)
            self._chimneys(ctr, F.xdir, bw, 1, base + wall_h, roof_h, col)

    def _build_bungalow(self, plot, F, rng):
        """Single-storey house, wide and low, with a drive at one side."""
        m = 1.2 * F.k
        bw = plot.body * F.k
        dw = hs.DRIVE_W * F.k
        first = rng.random() < 0.5
        d0, b0 = (m, m + dw) if first else (m + bw, m)
        col = self._house_colour(rng, plot.kind)
        hip = rng.random() < 0.6
        placed = F.box(b0, b0 + bw, F.front, F.front + plot.depth, plot.eaves, "hip" if hip else "gable", col,
                       rng.uniform(27, 33))
        if placed is None:
            return
        base, wall_h, roof_h, along_x = placed
        F.slab(d0 + 0.15, d0 + dw - 0.15, F.kerb_back, F.front + plot.depth * 0.7, _paving(rng))
        uc = b0 + bw / 2
        if rng.random() < 0.65:
            F.wall(0.0, F.chord, [(d0, d0 + dw), (uc - 0.65, uc + 0.65)])
        if along_x and roof_h > 0 and not hip and rng.random() < 0.5:
            self._chimneys(F.at(uc, F.front + plot.depth / 2), F.xdir, bw, 1, base + wall_h, roof_h, col)

    def _build_flats(self, plot, F, rng):
        """A block of flats: three or four storeys, parking on a forecourt in front."""
        m = 2.0 * F.k
        bw = plot.body * F.k
        col = self._house_colour(rng, plot.kind)
        col[3] = STYLE_FLATS
        r = rng.random()
        roof = "flat" if r < 0.65 else ("hip" if r < 0.85 else "gable")
        placed = F.box(m, m + bw, F.front, F.front + plot.depth, plot.eaves, roof, col, rng.uniform(20, 25))
        if placed is None:
            return
        F.slab(m, m + bw, F.kerb_back + 0.4, F.front - 1.0, (0.21, 0.21, 0.22))
        uc = m + bw / 2
        if rng.random() < 0.6:
            F.wall(0.0, F.chord, [(uc - 2.8, uc + 2.8)])

    def _chimneys(self, ctr, xdir, length, n, eaves, roof_h, col, xs=None):
        """Stacks on the ridge: one per party wall on terraces, one at the end of a house; or at
        the given offsets `xs` along the ridge from its middle."""
        if xs is None:
            xs = [-length / 2 + k * length / n for k in range(n + 1)] if n > 1 else [length / 2]
            xs = np.clip(np.array(xs), -length / 2 + 0.5, length / 2 - 0.5)
        xs = np.asarray(xs, np.float64)
        m = len(xs)
        P = ctr + np.outer(xs, xdir)
        y0 = eaves + roof_h * 0.4
        h = eaves + roof_h + 0.9 - y0
        e = np.zeros(m)
        X = np.column_stack([np.full(m, xdir[0] * 0.6), e, np.full(m, xdir[1] * 0.6)])
        Y = np.column_stack([e, np.full(m, h), e])
        Z = np.column_stack([np.full(m, -xdir[1] * 0.9), e, np.full(m, xdir[0] * 0.9)])
        O = np.column_stack([P[:, 0] - self.ox, np.full(m, y0), P[:, 1] - self.oz])
        g = np.array(col[:3]) * 0.82
        C = np.tile([g[0], g[1], g[2], 1.0], (m, 1))
        self.inst.add("chimney", X, Y, Z, O, C)

    def _mark_block(self, pts, grow=2, mask=None):
        # Rasterise into a small window around the footprint only (called once per building).
        cc = (pts[:, 0] - self.ox) / HI_RES + PAD
        rr = (pts[:, 1] - self.oz) / HI_RES + PAD
        c0 = max(int(np.floor(cc.min())) - grow - 1, 0)
        r0 = max(int(np.floor(rr.min())) - grow - 1, 0)
        c1 = min(int(np.ceil(cc.max())) + grow + 2, self.block.shape[1])
        r1 = min(int(np.ceil(rr.max())) + grow + 2, self.block.shape[0])
        if c0 >= c1 or r0 >= r1:
            return
        img = Image.new("L", (c1 - c0, r1 - r0), 0)
        ImageDraw.Draw(img).polygon([(a - c0 + 0.5, b - r0 + 0.5) for a, b in zip(cc, rr)], fill=1)
        m = np.asarray(img) > 0
        if grow:
            m = binary_dilation(m, iterations=grow)
        (self.block if mask is None else mask)[r0:r1, c0:c1] |= m

    def _wall_colour(self):
        style = self.style
        r = self.rng.random()
        if style == "stone":
            pal = WALL_COLOURS["stone"] if r < 0.8 else WALL_COLOURS["render"]
        elif style == "brick":
            pal = WALL_COLOURS["brick"] if r < 0.7 else WALL_COLOURS["render"]
        else:
            pal = WALL_COLOURS["render"] if r < 0.6 else WALL_COLOURS["stone"]
        c = np.array(pal[self.rng.integers(len(pal))]) * self.rng.uniform(0.93, 1.05)
        return [round(float(v), 3) for v in np.clip(c, 0, 1)] + [1.0]

    def _roof_colour(self, kind=None):
        if kind is None:
            kind = "slate" if self.style == "stone" or self.rng.random() < 0.5 else "tile"
        pal = ROOF_COLOURS[kind]
        c = np.array(pal[self.rng.integers(len(pal))]) * self.rng.uniform(0.92, 1.06)
        return [round(float(v), 3) for v in np.clip(c, 0, 1)] + [1.0]

    def _footprint_on_road(self, ring, margin=0.5):
        """True when a building outline reaches within `margin` of the route or a side road anywhere
        along its walls (walked at 1 m steps), not just at its corners."""
        ring = np.asarray(ring, np.float64)
        closed = np.vstack([ring, ring[:1]])
        pts = [closed[0]]
        for a, b in zip(closed[:-1], closed[1:]):
            k = max(1, int(np.ceil(float(np.hypot(*(b - a))))))
            pts.extend(a + (b - a) * (np.arange(1, k + 1) / k)[:, None])
        return not bool(self._road_clear(np.array(pts), margin).all())

    # -- roadside: boundaries (RURAL/FOREST), junction corners, moorland shrubs (UPLAND) --
    def roadside(self):
        if not self.zones_on:
            return
        self._fringe_houses()
        self._roadside_boundaries()
        self._arm_corners()
        self._moor_shrubs()
        self._livestock()
        self._roadside_flocks()

    def _plan_info(self, P):
        """Plan values at points P beside the road: hedge trim, hedgerow-tree rate, wood ramp."""
        route = self.route
        d, _, _, sp = route.nearest(P[:, 0], P[:, 1], 30.0)
        fin = np.isfinite(d)
        i = np.clip(np.round(np.where(fin, sp, 0) / SPACING).astype(int), 0, route.n - 1)
        a, b = np.maximum(i - 2, 0), np.minimum(i + 2, route.n - 1)
        tx, tz = route.x[b] - route.x[a], route.z[b] - route.z[a]
        si = np.where(tx * (P[:, 1] - route.z[i]) - tz * (P[:, 0] - route.x[i]) > 0, 1, 0)
        return {"trim_a": self.plan.trim[si, i], "rate": np.where(fin, self.plan.tree_rate[si, i], 0.03),
                "ramp": np.where(fin, self.plan.wood_ramp[i], 0.0), "si": si, "i": i}

    def _route_side(self, x, z, reach=80.0):
        """(distance, route sample, side index 0/1) for points."""
        route = self.route
        d, _, hw, sp = route.nearest(x, z, reach)
        fin = np.isfinite(d)
        i = np.clip(np.round(np.where(fin, sp, 0) / SPACING).astype(int), 0, route.n - 1)
        a, b = np.maximum(i - 2, 0), np.minimum(i + 2, route.n - 1)
        tx, tz = route.x[b] - route.x[a], route.z[b] - route.z[a]
        si = np.where(tx * (z - route.z[i]) - tz * (x - route.x[i]) > 0, 1, 0)
        return np.where(fin, d, 1e9), np.where(fin, hw, 3.0), i, si

    def _fringe_houses(self):
        """Village-edge houses (plan.fringe_plots): detached, set back behind their own frontage."""
        if self.plan is None:
            return
        route = self.route
        for (s0, side, w, depth, setback, front) in self.plan.fringe_plots:
            i = int(np.clip(round(s0 / SPACING), 0, route.n - 1))
            p = jmod._route_point(route, s0)
            if not (self.ox <= p[0] < self.ox + TILE and self.oz <= p[1] < self.oz + TILE):
                continue
            t = jmod._route_tangent(route, s0)
            nrm = np.array([-t[1], t[0]]) * side
            off = float(route.half_width[i]) + jmod.OFF.get(front, 2.6) + 0.6 + setback
            ctr = p + nrm * (off + depth / 2)
            r, c = self._px(np.array([ctr[0]]), np.array([ctr[1]]))
            if self.cls[r[0], c[0]] == WATER or self.slope[r[0], c[0]] > 18 or self.block[r[0], c[0]]:
                continue
            ang = math.atan2(nrm[0], -nrm[1])
            # A cottage, a bungalow or a two-storey house, like the plots inside the village.
            rng = np.random.default_rng([self.seed & 0xFFFFFFFF, i, 11 + side])
            u = rng.random()
            ccards = [c for c in (hs.load_models().get("cottage") or []) if c.get("role") in (None, "single")] \
                or hs.load_models().get("cottage") or []
            card = ccards[int(rng.integers(len(ccards)))] if ccards else None
            # Cottages only beside a small village: a town's edge gets houses and bungalows.
            if not hs._village(self.plan, i):
                u = 0.3 + u * 0.7
            if u < 0.3 and card is not None:
                xdir = np.array([math.cos(ang), math.sin(ang)])
                self._emit_model(card, p + nrm * off, xdir, nrm, rng=rng)
            elif u < 0.3:
                self._emit_rect(ctr[0], ctr[1], w, min(depth, 6.5), ang, rng.uniform(3.3, 3.9), "gable",
                                wall_col=self._house_colour(rng, "cottage"), pitch=rng.uniform(42, 50))
            elif u < 0.55:
                bcards = hs.load_models().get("bungalow")
                if bcards:   # a bungalow model, its front garden to the road
                    bcard = bcards[int(rng.integers(len(bcards)))]
                    xdir = np.array([math.cos(ang), math.sin(ang)])
                    self._emit_model(bcard, p + nrm * off, xdir, nrm, rng=rng)
                else:
                    self._emit_rect(ctr[0], ctr[1], w, depth, ang, rng.uniform(2.7, 3.0), "hip" if rng.random() < 0.6 else "gable",
                                    wall_col=self._house_colour(rng, "bungalow"), pitch=rng.uniform(27, 33))
            else:
                dcards = hs.load_models().get("detached")
                if dcards:   # a detached model, its front garden to the road
                    dcard = dcards[int(rng.integers(len(dcards)))]
                    xdir = np.array([math.cos(ang), math.sin(ang)])
                    self._emit_model(dcard, p + nrm * off, xdir, nrm, rng=rng)
                else:
                    self._emit_rect(ctr[0], ctr[1], w, depth, ang, rng.uniform(5.0, 6.0), "hip" if rng.random() < 0.3 else "gable",
                                    wall_col=self._house_colour(rng, "detached"))

    def _livestock(self):
        """Sheep loose on open moor (verges included) and behind the walls of walled moor; sheep or
        cattle in the pasture behind farmland and lane boundaries. Animals graze in loose groups."""
        if self.plan is None:
            return
        x, z = self._candidates(5.0)
        d, hw, i, si = self._route_side(x, z, 90.0)
        r, c = self._px(x, z)
        setting = self.plan.setting[si, i]
        past = self.plan.pasture[si, i]
        open_moor = self.plan.open_moor[i]
        gx, gz = self.noise.at(x, z)   # journey plane (noise.py)
        group = smoothstep(0.25, 0.6, self.noise.fbm(gx / 35.0 + 77.0, gz / 35.0 - 31.0, 2))
        moor = (setting == pl.MOOR)
        # Closer to the road (owner, 19 Nov 2026: "cows and sheep closer the road side"): in a field they
        # come right up to the boundary - its line (road edge + OFF) plus its own half depth and room
        # for the animal - and graze along it; it used to be 7 m back from the edge, behind a 2.5 m
        # hedge, out of sight. Livestock like a fence line: more of them in its first 15 m.
        side = np.where(si == 1, 1, -1)
        # boundary offset + half its depth per candidate, looked up by the plan's kind code (was a
        # Python call per candidate: ~14 s of a build)
        codes = self.plan.kind[np.where(side < 0, 0, 1), np.clip(np.asarray(i, np.int64), 0, self.plan.route.n - 1)]             if len(i) else np.zeros(0, np.int64)
        boff = np.zeros(len(codes))
        for code in np.unique(codes):
            nm = pl.KIND_NAMES.get(int(code)) or ""
            boff[codes == code] = jmod.OFF.get(nm, 1.0) + {"hedge": 1.2, "wall": 0.5, "fence": 0.4, "wire": 0.4}.get(nm, 0.0)
        near = np.where(moor & open_moor, hw + 1.3, hw + boff + 0.9)   # on open moor they wander onto the verge
        fields = np.isin(setting, (pl.LANE, pl.FARM)) & (past != pl.ARABLE)
        dens = np.where(moor, 0.16, np.where(fields, np.where(past == pl.SHEEP, 0.18, 0.11), 0.0)) * group
        dens = dens * (1.0 + 3.0 * np.exp(-np.maximum(d - near, 0.0) / 10.0))
        keep = (self.rng.random(len(x)) < dens) & (d > near) & (d < hw + 45.0)
        keep &= (self.zone[r, c] != rs.TOWN) & (self.zone[r, c] != rs.FOREST) & ~self.block[r, c]
        keep &= (self.cls[r, c] != WATER) & (self.slope[r, c] < 28) & self._river_clear(x, z, 1.0)
        keep &= self._road_clear(np.column_stack([x, z]), 1.0)
        if not keep.any():
            return
        # jitter along the road only for the ones by the boundary (outwards would push them into it)
        nk = int(keep.sum())
        ii = i[keep]
        a2, b2 = np.maximum(ii - 2, 0), np.minimum(ii + 2, self.route.n - 1)
        tx, tz = self.route.x[b2] - self.route.x[a2], self.route.z[b2] - self.route.z[a2]
        tl = np.hypot(tx, tz) + 1e-9
        tx, tz = tx / tl, tz / tl
        by_fence = (d[keep] - near[keep]) < 6.0
        jt = self.rng.uniform(-1.5, 1.5, nk)
        jn = np.where(by_fence, self.rng.uniform(0.0, 0.8, nk), self.rng.uniform(-1.5, 1.5, nk))
        nx_, nz_ = -tz * np.where(side[keep] > 0, 1, -1), tx * np.where(side[keep] > 0, 1, -1)   # away from the road
        x = x[keep] + tx * jt + nx_ * jn
        z = z[keep] + tz * jt + nz_ * jn
        cattle = (past[keep] == pl.CATTLE) & ~moor[keep]
        h = self._height(x, z)
        yaw = self.rng.uniform(0, 2 * np.pi, len(x))
        # along the boundary they stand roughly parallel to it (grazing along the fence line)
        along = np.arctan2(tx, tz) + np.where(self.rng.random(nk) < 0.5, 0.0, np.pi) + self.rng.uniform(-0.45, 0.45, nk)
        yaw = np.where(by_fence, along, yaw)
        for kind, m, size in (("sheep", ~cattle, 1.0), ("cow", cattle, 1.0)):
            k = int(m.sum())
            if not k:
                continue
            sc = size * self.rng.uniform(0.85, 1.12, k)
            X, Y, Z = yaw_scale_basis(yaw[m], sc, sc, sc)
            if kind == "sheep":   # off-white fleeces, some greyer, a few dark
                g = self.rng.uniform(0.78, 0.95, k)
                g = np.where(self.rng.random(k) < 0.06, 0.25, g)
                col = np.column_stack([g, g * 0.97, g * 0.9, np.ones(k)])
            else:                 # black-and-white, brown and red cattle (alpha picks the pattern)
                u = self.rng.random(k)
                col = np.where((u < 0.5)[:, None], [[0.12, 0.11, 0.10, 1.0]],
                               np.where((u < 0.8)[:, None], [[0.36, 0.22, 0.13, 0.5]], [[0.55, 0.30, 0.16, 0.5]]))
            self.inst.add(kind, X, Y, Z, np.column_stack([x[m] - self.ox, h[m] - 0.02, z[m] - self.oz]), col)

    def _roadside_flocks(self):
        """Flocks of sheep by the road (owner, 19 Nov 2026: "make sheep flock close to road then run away as
        you get closest" - the game's live_sheep.gd makes them bolt). Every 250-650 m of route, on a side
        that is sheep pasture or open moor and where the boundary does not hide them (open moor, wall,
        fence or wire - not a 2.5 m hedge), a flock of 8-18 sheep in a loose bunch: on open moor on the
        verge 1.8-6 m from the edge, in a field 1-6 m behind the boundary. Laid out route-wide from a
        hash, so each tile emits only the sheep that fall in it."""
        if self.plan is None:
            return
        route = self.route
        L = route.length
        rng = np.random.default_rng([self.seed & 0xFFFFFFFF, 0x5EE9])
        pts, sc_all, yaw_all, col_all = [], [], [], []
        s = rng.uniform(80.0, 300.0)
        while s < L - 30.0:
            gap = rng.uniform(250.0, 650.0)
            side = 1 if rng.random() < 0.5 else -1
            n = int(rng.integers(8, 19))
            spread = rng.uniform(3.0, 6.5)
            depth = rng.uniform(0.0, 1.0)
            offs = rng.normal(0.0, 1.0, (n, 2))
            jit = rng.uniform(0.85, 1.12, n)
            yaw_base = rng.uniform(0, 2 * np.pi)
            yaws = yaw_base + rng.normal(0, 0.8, n)
            gre = rng.random(n)
            i = int(np.clip(round(s / SPACING), 0, route.n - 1))
            s_here = s
            s += gap
            si = 0 if side < 0 else 1
            if route.duplicate[max(0, i - 15):i + 16].any():
                continue
            setting = int(self.plan.setting[si, i])
            moor_open = setting == pl.MOOR and bool(self.plan.open_moor[i])
            kind = self.plan.kind_name(i, side)
            if not moor_open:
                if setting not in (pl.LANE, pl.FARM, pl.MOOR) or int(self.plan.pasture[si, i]) != pl.SHEEP and setting != pl.MOOR:
                    continue
                if kind in (None, "hedge"):
                    continue
            p0 = jmod._route_point(route, s_here)
            if not (self.ox - 40 <= p0[0] < self.ox + TILE + 40 and self.oz - 40 <= p0[1] < self.oz + TILE + 40):
                continue
            t = jmod._route_tangent(route, s_here)
            nrm = np.array([-t[1], t[0]]) * side
            hw = float(route.half_width[i])
            if moor_open:
                out = hw + 1.8 + depth * 4.0
            else:
                out = hw + jmod.OFF[kind] + {"wall": 0.5}.get(kind, 0.4) + 1.0 + depth * 5.0
            c = p0 + nrm * (out + spread * 0.6)
            P = c + offs[:, :1] * t * spread * 1.4 + offs[:, 1:] * nrm * spread * 0.6
            # not across the road or the boundary: keep each sheep at least `out` from the road edge side
            along_n = (P - p0) @ nrm
            P = P + np.outer(np.maximum(out - along_n, 0.0), nrm)
            pts.append(P); sc_all.append(jit); yaw_all.append(yaws); col_all.append(gre)
        if not pts:
            return
        P = np.vstack(pts); jit = np.concatenate(sc_all); yaws = np.concatenate(yaw_all); gre = np.concatenate(col_all)
        x, z = P[:, 0], P[:, 1]
        inside = (x >= self.ox) & (x < self.ox + TILE) & (z >= self.oz) & (z < self.oz + TILE)
        x, z, jit, yaws, gre = x[inside], z[inside], jit[inside], yaws[inside], gre[inside]
        if not len(x):
            return
        r, cc = self._px(x, z)
        keep = ~self.block[r, cc] & (self.cls[r, cc] != WATER) & (self.slope[r, cc] < 28)
        keep &= (self.zone[r, cc] != rs.TOWN) & self._river_clear(x, z, 1.0) & self._road_clear(np.column_stack([x, z]), 1.2)
        x, z, jit, yaws, gre = x[keep], z[keep], jit[keep], yaws[keep], gre[keep]
        k = len(x)
        if not k:
            return
        h = self._height(x, z)
        X, Y, Z = yaw_scale_basis(yaws, jit, jit, jit)
        g = np.where(gre < 0.06, 0.25, 0.78 + 0.17 * gre)
        col = np.column_stack([g, g * 0.97, g * 0.9, np.ones(k)])
        self.inst.add("sheep", X, Y, Z, np.column_stack([x - self.ox, h - 0.02, z - self.oz]), col)

    def _plan_kind(self, zone, i, side):
        """Roadside boundary from the plan (plan.py): towns have frontage instead, and hedges don't
        grow on the open moor (a planned hedge there becomes a wall)."""
        if zone == rs.TOWN or zone == rs.NONE or self.plan is None:
            return None
        kind = self.plan.kind_name(i, side)
        if kind == "hedge" and zone == rs.UPLAND:
            kind = "wall" if self._region_walls(i) > 0 else "wire"   # (no drystone where the region has none)
        return kind

    def _region_walls(self, i) -> float:
        """The `walls` of the region at sample i of the current route (British worlds; 1 otherwise): the plan's own
        per-sample record values on the route, the grid's region on a side street."""
        if self.regions is None:
            return 1.0
        rw = getattr(self.plan, "region_walls", None)
        if rw is not None and len(rw) == self.route.n:
            return float(rw[int(np.clip(i, 0, len(rw) - 1))])
        i = int(np.clip(i, 0, self.route.n - 1))
        r = int(self.regions.region_at(self.route.x[i:i + 1], self.route.z[i:i + 1])[0])
        return float(self.regions.table.vector("walls")[r]) if r >= 0 else 1.0

    def _boundary_point(self, s, side, kind):
        """Point on the roadside boundary line at route distance s, and the unit vector into the field."""
        route = self.route
        i = int(np.clip(round(s / SPACING), 0, route.n - 1))
        t = jmod._route_tangent(route, s)
        nrm = np.array([-t[1], t[0]])
        return jmod._route_point(route, s) + nrm * side * (float(route.half_width[i]) + jmod.OFF[kind]), nrm * side

    def _default_boundary(self, idx, side):
        """Unmapped rural roadside, chosen in ~170 m stretches: hedgerows with trees are the norm,
        dry-stone walls take over with height in stone country (and on high ground elsewhere),
        and about one stretch in four is a fence with scrub along it: mostly post-and-wire stock fencing,
        sometimes wooden post-and-rail."""
        idx = np.asarray(idx)
        h = self.route.y[idx]
        seg = np.floor((idx * SPACING + 97.0 * side + 1000.0) / 170.0).astype(np.int64)
        u = hash01(seg, np.full(len(idx), side + 11), seed=self.seed)
        if self.style == "stone":
            p_wall = 0.25 + 0.6 * smoothstep(150.0, 280.0, h)
        elif self.style == "brick":
            p_wall = 0.03 + 0.4 * smoothstep(220.0, 380.0, h)
        else:
            p_wall = 0.15 + 0.4 * smoothstep(200.0, 400.0, h)
        return np.where(u < p_wall, "wall", np.where(u < p_wall + 0.08, "fence",
                                                     np.where(u < p_wall + 0.26, "wire", "hedge")))

    def _route_frames(self, idx):
        route = self.route
        a = np.maximum(idx - 2, 0)
        b = np.minimum(idx + 2, route.n - 1)
        t = np.column_stack([route.x[b] - route.x[a], route.z[b] - route.z[a]])
        t /= np.linalg.norm(t, axis=1, keepdims=True) + 1e-9
        nrm = np.column_stack([-t[:, 1], t[:, 0]])
        return np.column_stack([route.x[idx], route.z[idx]]), t, nrm

    def _osm_kinds(self, idx, C, t, nrm, hw):
        """Kind code (rs.BARRIER_CODE) of an OSM barrier running alongside each route sample, per side
        (row 0 left, row 1 right); 0 where nothing is mapped."""
        out = np.zeros((2, len(idx)), np.int8)
        bi = rs.barrier_index(self.osm)
        if bi is None or not len(idx):
            return out
        tree, P, D, K = bi
        for si, side in enumerate((-1, 1)):
            q = C + nrm * (side * (hw + 4.5))[:, None]
            for k, L in enumerate(tree.query_ball_point(q, r=6.0)):
                if not L:
                    continue
                L = np.asarray(L)
                rel = P[L] - C[k]
                lat = rel @ (nrm[k] * side)
                m = ((lat > hw[k] + 0.6) & (lat < hw[k] + 10.0) & (np.abs(rel @ t[k]) < 6.0)
                     & (np.abs(D[L] @ t[k]) > 0.85))
                if m.any():
                    out[si, k] = np.bincount(K[L][m]).argmax()
            row = out[si]  # bridge short gaps inside a mapped run
            known = np.flatnonzero(row)
            for a, b in zip(known[:-1], known[1:]):
                if 1 < b - a <= 6 and row[a] == row[b] and idx[b] - idx[a] <= 6:
                    row[a + 1:b] = row[a]
        return out

    def _kind_at(self, s, side):
        """Roadside boundary kind at route distance s on one side (None = no boundary)."""
        route = self.route
        i = np.array([int(np.clip(round(s / SPACING), 0, route.n - 1))])
        C, t, nrm = self._route_frames(i)
        hw = route.half_width[i].astype(np.float64)
        p = C[0] + nrm[0] * side * (hw[0] + 2.6)
        r, c = self._px(p[:1], p[1:])
        return self._plan_kind(self.zone[r[0], c[0]], int(i[0]), side)

    def _corner_point(self, arm, near_pt, kind):
        """Where the main-road boundary meets a junction: the start of the corner arc (side roads)
        or the side of the gateway (tracks / driveways), whichever corner is nearer."""
        if arm.kind == "road":
            cands = [wc[0] for wc in (arm.wall_corner(c, kind) for c in (-1, 1)) if wc is not None]
        else:
            cands = [g for g in (arm.gate_point(c, kind) for c in (-1, 1)) if g is not None]
        if not cands:
            return near_pt
        return min(cands, key=lambda q: float(np.hypot(*(q - near_pt))))

    def _road_clear(self, P, margin):
        """Exact check that points are more than `margin` beyond the edge of the route and of any
        side road (the 2 m distance raster is too coarse for boundaries 2-3 m from the edge)."""
        P = np.atleast_2d(P)
        d, _, hw, _ = self.route.nearest(P[:, 0], P[:, 1], 30.0)
        ok = ~np.isfinite(d) | (d - np.where(np.isfinite(d), hw, 0.0) > margin)
        if self.arm_index is not None:
            da, ka = self.arm_index.tree.query(P, distance_upper_bound=30.0)
            fin = np.isfinite(da)
            ok &= ~fin | (da - self.arm_index.HW[np.where(fin, ka, 0)] > margin)
            # Inside a side road's tarmac outline (its flared mouth is 6-12 m wide with only five
            # vertex columns across, so the nearest-vertex test above misses points between them).
            if ok.any() and len(self.arm_index.boxes):
                ok &= ~self.arm_index.in_box(P, margin)     # a junction box: road, kerbs and corners
            if ok.any():
                x0, z0 = P[:, 0].min(), P[:, 1].min()
                x1, z1 = P[:, 0].max(), P[:, 1].max()
                for a in self.arm_index.near(x0, z0, x1, z1, 130.0):
                    ok &= ~_in_polygon(P, a.outline, grow=margin)
        return ok

    def _flush_boundary(self, run, kind):
        if kind and len(run) > 1:
            self._emit_line(kind, np.array(run), roadside=True, verge_side=True)

    def _roadside_boundaries(self):
        """Walls, fences and hedges parallel to the road at a steady offset, of the kind the roadside
        plan chose from the terrain. They only break for a reason: junctions, field gates, bridges,
        water, buildings."""
        route = self.route
        idx = []
        # A few metres past the tile edge so boundaries run on across tile seams; _emit_line keeps
        # each piece in exactly one tile.
        route_samples_in_box(route, self.ox - 8, self.oz - 8, self.ox + TILE + 8, self.oz + TILE + 8, 1, idx.append)
        if not idx:
            return
        idx = np.array(idx)
        C, t, nrm = self._route_frames(idx)
        hw = route.half_width[idx].astype(np.float64)
        for si, side in enumerate((-1, 1)):
            # Kind, position and basic checks for every sample first (vectorised), then the runs.
            pz = C + nrm * (side * (hw + 2.6))[:, None]
            r, c = self._px(pz[:, 0], pz[:, 1])
            kinds = [self._plan_kind(z, int(i), side) for z, i in zip(self.zone[r, c], idx)]
            if self.plan is not None and self.plan.fringe_plots:
                # A house on the village edge: its own garden wall / hedge / fence along the frontage.
                for k, (z, i) in enumerate(zip(self.zone[r, c], idx)):
                    plot = self.plan.fringe_plot_at(i * SPACING, side) if z != rs.TOWN else None
                    if plot is not None:
                        kinds[k] = plot[5]
            off = np.array([jmod.OFF[kd] if kd else 2.6 for kd in kinds])
            pts = C + nrm * (side * (hw + off))[:, None]
            good = (self.cls[r, c] != WATER) & ~self.block[r, c] & self._road_clear(pts, 1.2)
            if self.water is not None and self.water.bridges:
                good &= ~self.water.on_bridge(idx * SPACING)   # bridge parapets take over here
            run, run_kind = [], None
            prev_gap = None    # junction whose mouth the previous sample was in
            post_next = None   # gatepost (far side of a field gate) that starts the next run
            last_gate = None
            last_i = None
            for k, i in enumerate(idx):
                if (last_i is not None and i - last_i > 1) or route.duplicate[i] > 0.5:
                    self._flush_boundary(run, run_kind)  # route left the tile, or a repeated pass
                    run, run_kind, prev_gap, post_next = [], None, None, None
                    last_i = i
                    continue
                last_i = i
                kind = kinds[k]
                p = pts[k]
                gap = next((a for a in self.arms_near if a.in_gap(p)), None)
                if gap is not None:
                    if run:
                        run.append(self._corner_point(gap, run[-1], run_kind))
                    self._flush_boundary(run, run_kind)
                    run, run_kind, prev_gap = [], None, gap
                    continue
                ok = kind is not None and bool(good[k])
                if not ok:
                    self._flush_boundary(run, run_kind)
                    run, run_kind, prev_gap, post_next = [], None, None, None
                    continue
                # Field gate (plan.py): the boundary stops at a post, the gate spans the opening.
                gate = self.plan.gate_at(i * SPACING, side) if self.plan is not None else None
                if gate is not None:
                    if gate is not last_gate:
                        a, _ = self._boundary_point(gate.s - gate.width / 2, side, kind)
                        b, away = self._boundary_point(gate.s + gate.width / 2, side, kind)
                        if run:
                            run.append(a)
                        self._flush_boundary(run, run_kind)
                        self._field_gate(gate, a, b, away, kind)
                        post_next = b
                        last_gate = gate
                    run, run_kind = [], None
                    continue
                if run and kind != run_kind:
                    run.append(p)  # the next kind carries on from here
                    self._flush_boundary(run, run_kind)
                    run = []
                if not run:
                    if prev_gap is not None:
                        run.append(self._corner_point(prev_gap, p, kind))
                    if post_next is not None:
                        run.append(post_next)
                    post_next = None
                run.append(p)
                run_kind = kind
                prev_gap = None
            self._flush_boundary(run, run_kind)

    def _arm_corners(self):
        """At each junction the boundary turns the corner into the side road and follows it; at
        tracks and driveways it ends in stone gateposts."""
        for arm in self.arms_near:
            for c in (-1, 1):
                s_probe = arm.s + (arm.excl_a[0] - 2.0 if c < 0 else arm.excl_a[1] + 2.0)
                kind = self._kind_at(s_probe, arm.side)
                if kind is None:
                    continue
                if arm.kind == "road":
                    wc = arm.wall_corner(c, kind)
                    if wc is not None:
                        self._emit_line_clear(kind, wc[1], 0.4, verge_side=True)
                else:
                    g = arm.gate_point(c, kind)
                    if g is not None:
                        self._gatepost(g, wood=kind != "wall")
            if arm.kind != "road":
                # A field / forestry gate across the track where it meets the roadside boundary.
                kind = (self._kind_at(arm.s + arm.excl_a[1] + 2.0, arm.side)
                        or self._kind_at(arm.s + arm.excl_a[0] - 2.0, arm.side))
                if kind is not None:
                    ga, gb = arm.gate_point(-1, kind), arm.gate_point(1, kind)
                    if ga is not None and gb is not None:
                        u = float(hash01(np.array([int(arm.s)]), np.array([arm.side + 7]), seed=self.seed)[0])
                        g = Gate(arm.s, arm.side, float(np.hypot(*(gb - ga))), u < 0.6, kind,
                                 70.0 + 30.0 * u)
                        self._field_gate(g, ga, gb, arm.n, kind, posts=False)

    def _gatepost(self, p, wood=False, brick=False):
        """Square gatepost (stone in walls, timber elsewhere, brick beside a front-garden wall: game
        garden_pier, the garden wall's brick); only the tile that contains it emits it."""
        if not (self.ox <= p[0] < self.ox + TILE and self.oz <= p[1] < self.oz + TILE):
            return
        if not self._road_clear(np.asarray(p, np.float64), 0.4)[0]:
            return  # would stand on a neighbouring side road
        h = float(self._height(np.array([p[0]]), np.array([p[1]]))[0])
        g = 0.95 + 0.1 * hash01(np.array([int(p[0] * 10)]), np.array([int(p[1] * 10)]), seed=self.seed)[0]
        if brick:
            self.inst.add("garden_pier", [[0.42, 0, 0]], [[0, 1.15, 0]], [[0, 0, 0.42]],
                          [[p[0] - self.ox, h - 0.1, p[1] - self.oz]], [[0.47 * g, 0.45 * g, 0.40 * g, 1.0]])
        elif wood:
            self.inst.add("gatepost_wood", [[0.2, 0, 0]], [[0, 1.45, 0]], [[0, 0, 0.2]],
                          [[p[0] - self.ox, h - 0.15, p[1] - self.oz]], [[0.45 * g, 0.36 * g, 0.27 * g, 1.0]])
        else:
            self.inst.add("gatepost", [[0.45, 0, 0]], [[0, 1.35, 0]], [[0, 0, 0.45]],
                          [[p[0] - self.ox, h - 0.1, p[1] - self.oz]], [[0.62 * g, 0.59 * g, 0.53 * g, 1.0]])

    def _field_gate(self, gate, a, b, away, kind, posts=True):
        """Posts either side of a field opening (a, b on the boundary line) and a five-bar gate hung
        on one of them: shut across the opening, or standing open, swung into the field (`away` =
        unit vector from the road into the field)."""
        a, b = np.asarray(a, np.float64), np.asarray(b, np.float64)
        stone = kind in ("wall", "wall_low")
        style = getattr(gate, "style", "field")
        if posts and not (style == "stile" and stone):
            self._gatepost(a, wood=not stone)
            self._gatepost(b, wood=not stone)
        mid = (a + b) / 2
        if not (self.ox <= mid[0] < self.ox + TILE and self.oz <= mid[1] < self.oz + TILE):
            return
        if style == "drive":
            return   # a driveway: posts, no gate
        if style == "stile":
            # Wooden step stile across the gap (unit frame like the gate: x along, y up).
            d = b - a
            L = float(np.linalg.norm(d))
            if L < 0.5:
                return
            perp = np.array([-d[1], d[0]]) / L
            h = float(self._height(np.array([a[0]]), np.array([a[1]]))[0])
            self.inst.add("stile", [[d[0], 0, d[1]]], [[0, 1.05, 0]], [[perp[0], 0, perp[1]]],
                          [[a[0] - self.ox, h - 0.05, a[1] - self.oz]], [[0.48, 0.39, 0.29, 1.0]])
            return
        hinge, latch = (a, b) if gate.swing > 0 else (b, a)
        along = latch - hinge
        L = float(np.linalg.norm(along))
        if L < 2.0:
            return
        along /= L
        length = min(L - 0.3, 4.6)
        hinge = hinge + along * 0.15
        if gate.open:
            ang = np.radians(abs(gate.swing))
            d = along * np.cos(ang) + np.asarray(away, np.float64) * np.sin(ang)
        else:
            d = along
        if not self._road_clear(np.array([hinge + d * length, hinge + d * length * 0.5]), 0.3).all():
            d = along   # no room to stand open: shut
        h = float(self._height(np.array([hinge[0]]), np.array([hinge[1]]))[0])
        perp = np.array([-d[1], d[0]])
        grey = hash01(np.array([int(gate.s)]), np.array([gate.side + 3]), seed=self.seed)[0] < 0.3
        col = (0.56, 0.57, 0.56) if grey else (0.50, 0.40, 0.29)
        self.inst.add("field_gate", [[d[0] * length, 0, d[1] * length]], [[0, 1.12, 0]], [[perp[0], 0, perp[1]]],
                      [[hinge[0] - self.ox, h - 0.02, hinge[1] - self.oz]], [[col[0], col[1], col[2], 1.0]])

    def _moor_shrubs(self):
        """Sparse heather, lavender and gorse in patches beside the road above the upland line."""
        x, z = self._candidates(1.7)
        r, c = self._px(x, z)
        hwm = float(np.median(self.route.half_width))
        d = self.road_d[r, c]
        m = ((self.zone[r, c] == rs.UPLAND) & (d > hwm + 1.4) & ~self.block[r, c] & (self.cls[r, c] != WATER)
             & (self.slope[r, c] < 38))
        x, z, d = x[m], z[m], d[m]
        if not len(x):
            return
        h = self._height(x, z)
        # British worlds: the region's moor line at each point (unless --upland set one height)
        ml = self.moor_grid.rule("moor_line", x, z).astype(np.float64) if self.moor_grid is not None else self.upland_m
        gx, gz = self.noise.at(x, z)   # journey plane (noise.py)
        patch = smoothstep(-0.25, 0.45, self.noise.fbm(gx / 16 + 40, gz / 16 - 40, 2))
        near = 1.0 - 0.7 * smoothstep(hwm + 10, hwm + rs.ZONE_REACH, d)
        climb = 0.45 + 0.55 * smoothstep(ml, ml + 60, h)
        keep = self.rng.random(len(x)) < (0.05 + 0.4 * patch) * near * climb
        keep &= self._river_clear(x, z, 0.5)
        x, z, h = x[keep], z[keep], h[keep]
        if self.moor_grid is not None:
            ml = ml[keep]
        n = len(x)
        if not n:
            return
        rng = self.rng
        pick = rng.random(n)
        gorse = pick < 0.16 * (1 - smoothstep(ml + 40, ml + 180, h))
        lavender = (~gorse) & (pick > 0.84)
        heather = ~(gorse | lavender)
        if self.regions is not None:
            # British moors: no lavender (its share is heather on the moor, gorse below the moor line), and
            # heather only as much as the region's moor_cover (grass moor in the wet west)
            low = lavender & (h < ml)
            gorse |= low
            heather |= lavender & ~low
            lavender = np.zeros(n, bool)
            heather &= rng.random(n) < self.regions.rule("moor_cover", x, z)
        yaw = rng.uniform(0, 2 * np.pi, n)
        dry = self._dry(x, z, h)             # (V-013: left out as they are added)
        for kind, mk, hgt, wid in (("heather", heather, (0.28, 0.6), (1.6, 2.6)),
                                   ("lavender", lavender, (0.42, 0.75), (1.1, 1.6)),
                                   ("gorse", gorse, (0.7, 1.5), (1.0, 1.5))):
            k = int(mk.sum())
            if not k:
                continue
            sy = rng.uniform(*hgt, k)
            sxz = sy * rng.uniform(*wid, k)
            X, Y, Z = yaw_scale_basis(yaw[mk], sxz * rng.uniform(0.85, 1.15, k), sy, sxz)
            tint = np.column_stack([rng.uniform(0.85, 1.1, k), rng.uniform(0.85, 1.08, k), rng.uniform(0.85, 1.1, k),
                                    np.ones(k)])
            if kind == "heather":  # some old, woody heather that has gone brown
                old = rng.random(k) < 0.22
                tint[old, :3] *= np.array([0.95, 0.78, 0.62])
            O = np.column_stack([x[mk] - self.ox, h[mk] - 0.06 * sy, z[mk] - self.oz])
            d = dry[mk]
            self.inst.add(kind, X[d], Y[d], Z[d], O[d], tint[d])

    # -- vegetation ----------------------------------------------------------
    def trees(self):
        x, z = self._candidates(4.5)
        r, c = self._px(x, z)
        cls = self.cls[r, c]
        dens = TREE_DENSITY[cls].copy()
        forest = np.isin(cls, FOREST)
        gx, gz = self.noise.at(x, z)   # journey plane (noise.py)
        clear = smoothstep(-0.5, -0.12, self.noise.fbm(gx / 150, gz / 150, 3))
        dens = np.where(forest, dens * clear, dens)
        zn = self.zone[r, c]
        # Roadside woods (plan.py) grow in clumps with glades between, not as an even scatter.
        dens = np.where(zn == rs.FOREST, 0.06 + 0.9 * self._clump(x, z), dens)
        dens = np.where(zn == rs.UPLAND, 0.0, dens)   # open moorland
        dens = np.where(zn == rs.TOWN, dens * 0.3, dens)
        h = self._height(x, z)
        alt = smoothstep(self.treeline + 100, self.treeline - 300, h)
        dens *= alt
        gx, gz = self.noise.at(x, z)   # journey plane (noise.py)
        edge = 3.5 + 3.0 * (self.noise.perlin(gx / 30, gz / 30) * 0.5 + 0.5)
        edge = np.where(zn == rs.FOREST, 3.0 + 1.6 * self.rng.random(len(x)), edge)  # trees crowd the verge
        hw = self._route_hw(x, z)
        keep = (self.rng.random(len(x)) < dens) & (self.road_d[r, c] > hw + edge) & (self.slope[r, c] < 40)
        room = self._room()
        keep &= ~self.block[r, c] & (cls != WATER) & (room[r, c] >= 2.5)
        keep &= self._river_clear(x, z, 2.0)
        x, z, cls, h, rm = x[keep], z[keep], cls[keep], h[keep], room[r[keep], c[keep]]
        self._emit_trees(x, z, h, cls, room=rm)
        self._gap_trees(room)
        self._lawn_grass()
        # Inside the clumps the trees stand closer than the 4.5 m candidate grid allows.
        if self.zones_on and (self.zone == rs.FOREST).any():
            x2, z2 = self._candidates(2.6)
            r2, c2 = self._px(x2, z2)
            cl = self._clump(x2, z2)
            m = ((self.zone[r2, c2] == rs.FOREST) & (cl > 0.55) & (self.rng.random(len(x2)) < 0.55 * cl)
                 & (self.road_d[r2, c2] > self._route_hw(x2, z2) + 3.2) & ~self.block[r2, c2]
                 & (self.cls[r2, c2] != WATER) & (self.slope[r2, c2] < 40))
            m &= self._river_clear(x2, z2, 2.0) & (room[r2, c2] >= 2.5)
            if m.any():
                self._emit_trees(x2[m], z2[m], self._height(x2[m], z2[m]), self.cls[r2[m], c2[m]], room=room[r2[m], c2[m]])

    def _lawn_grass(self):
        """Grass tufts between and behind the houses on built-up streets (owner, 14 Nov 2026): every
        metre or so, from just behind the pavement to 45 m back, never on a building, a model
        house's own garden or drive (the block mask), a road or water. Instance type `lawn_grass`
        (game: ground_cover.gd's grass mesh, shown within ~90 m)."""
        if not self.zones_on:
            return
        x, z = self._candidates(1.1)
        r, c = self._px(x, z)
        hw = self._route_hw(x, z)
        d = self.road_d[r, c]
        m = ((self.zone[r, c] == rs.TOWN) | (self.cls[r, c] == PARK)) & (d > hw + hs.PAVE + 0.4) & (d < hw + 45.0)
        m &= ~self.block[r, c] & (self.cls[r, c] != WATER) & (self.slope[r, c] < 35)
        m &= self.rng.random(len(x)) < 0.75
        m &= self._river_clear(x, z, 1.0)
        if not m.any():
            return
        x, z = x[m], z[m]
        sc = self.rng.uniform(0.28, 0.5, len(x))     # mown garden grass: short tufts
        # No grass on paths and drives (owner, 16 Nov 2026: "no grass showing"): the game draws each
        # instance as a patch reaching 2.1 x sc metres from its middle, so a patch near a paved slab
        # is made small enough to stop at its edge, or left out.
        room = np.full(len(x), 1e6)
        for (cx, cz, length, depth, ang) in getattr(self, "slabs", []):
            ca, sa = math.cos(ang), math.sin(ang)
            dx, dz = x - cx, z - cz
            a = np.abs(dx * ca + dz * sa) - length / 2
            b = np.abs(-dx * sa + dz * ca) - depth / 2
            room = np.minimum(room, np.hypot(np.maximum(a, 0.0), np.maximum(b, 0.0)))
        sc = np.minimum(sc, (room - 0.05) / 2.1)
        keep = sc >= 0.17
        x, z, sc = x[keep], z[keep], sc[keep]
        n = len(x)
        if n == 0:
            return
        h = self._height(x, z)
        yaw = self.rng.uniform(0, 2 * np.pi, n)
        X, Y, Z = yaw_scale_basis(yaw, sc * 1.6, sc, sc * 1.6, np.zeros(n), np.zeros(n))
        O = np.column_stack([x - self.ox, h - 0.02, z - self.oz])
        col = np.column_stack([self.rng.uniform(0.72, 0.95, n), self.rng.uniform(1.0, 1.2, n),
                               self.rng.uniform(0.62, 0.85, n), np.ones(n)])
        dry = self._dry(x, z, O[:, 1])      # (V-013: none in the water the game draws)
        self.inst.add("lawn_grass", X[dry], Y[dry], Z[dry], O[dry], col[dry])
        self._count("lawn grass", int(dry.sum()))

    def _room(self):
        """Metres from every raster cell to the nearest building (the block mask: footprints, a
        model house's whole plot with its garden, drives; most with a 2 m margin). A tree is kept
        small enough that its crown stays inside that room, so none grows through a wall."""
        if getattr(self, "_room_m", None) is None:
            if self.block.any():
                self._room_m = distance_transform_edt(~self.block) * HI_RES
            else:
                self._room_m = np.full(self.block.shape, 1e6)
        return self._room_m

    def _gap_trees(self, room):
        """Built-up streets: the gaps between houses and the gardens behind them get trees (owner,
        14 Nov 2026: "any gaps between houses fill with trees"). Candidates every 4 m in the band
        from 2.5 m behind the pavement to 26 m back, wherever there is room for a crown."""
        if not self.zones_on:
            return
        x, z = self._candidates(4.0)
        r, c = self._px(x, z)
        hw = self._route_hw(x, z)
        d = self.road_d[r, c]
        m = ((self.zone[r, c] == rs.TOWN) & (d > hw + hs.PAVE + 2.5) & (d < hw + hs.PAVE + 26.0)
             & (room[r, c] >= 3.0) & ~self.block[r, c] & (self.cls[r, c] != WATER) & (self.slope[r, c] < 30)
             & (self.rng.random(len(x)) < 0.42))
        m &= self._river_clear(x, z, 2.0)
        if not m.any():
            return
        self._count("gap trees", int(m.sum()))
        self._emit_trees(x[m], z[m], self._height(x[m], z[m]), self.cls[r[m], c[m]], room=room[r[m], c[m]],
                         garden=True)

    def _clump(self, x, z):
        """0..1 clumping field for roadside woods: dense stands ~10-25 m across, glades between."""
        gx, gz = self.noise.at(x, z)   # journey plane (noise.py)
        v = self.noise.fbm(gx / 16.0 + 211.0, gz / 16.0 - 87.0, 2) + 0.45 * self.noise.perlin(gx / 6.0 + 9.0, gz / 6.0 + 4.0)
        return smoothstep(-0.2, 0.3, v)

    def _route_hw(self, x, z):
        return np.full(len(x), float(np.median(self.route.half_width)))

    def _road_gap(self, x, z):
        """Exact distance (m) from points to the nearest road edge - the route or a side road -
        (inf where none within 40 m). The 2 m road-distance raster is too coarse for crowns."""
        x, z = np.asarray(x, np.float64), np.asarray(z, np.float64)
        d, _, hw, _ = self.route.nearest(x, z, 40.0)
        gap = np.where(np.isfinite(d), d - np.where(np.isfinite(hw), hw, 0.0), np.inf)
        if self.arm_index is not None and len(x):
            da, ka = self.arm_index.tree.query(np.column_stack([x, z]), distance_upper_bound=40.0)
            fin = np.isfinite(da)
            ga = np.where(fin, da - self.arm_index.HW[np.where(fin, ka, 0)], np.inf)
            gap = np.minimum(gap, ga)
        return gap

    def _fit_bushes(self, x, z, s, wide):
        """Bushes no wider than their gap to the road edge: scale s (height) shrunk so the bush's
        half width (BUSH_HALF x s x its widest horizontal stretch) stays off the tarmac; those that
        would end up tiny are dropped. Returns (keep mask, new s)."""
        gap = self._road_gap(x, z)
        s_fit = np.where(np.isfinite(gap), (gap - 0.15) / (BUSH_HALF * wide), np.inf)
        s2 = np.minimum(s, s_fit)
        return s2 >= 0.6, s2

    def _emit_trees(self, x, z, h, cls, room=None, garden=False):
        """room: metres to the nearest building per tree (None = no buildings near): the tree is
        made no taller than lets its crown (radius ~0.36 x height broadleaf, 0.22 conifer) fit, and
        dropped below 4 m. garden: trees in town gardens (more broadleaves, more fruit-tree size)."""
        n = len(x)
        if n == 0:
            return
        rng = self.rng
        con_share = CONIFER_SHARE[cls] + 0.5 * smoothstep(self.treeline - 700, self.treeline - 100, h)
        gb = self.regions is not None
        if gb:
            # British worlds (backlog V-011): the region's tree limit (none above it but in the map's own woods)
            # and, in woods the map does not have, its conifer share from 200 to 550 m
            r_, c_ = self._px(x, z)
            mapped = self.osm_mapped[r_, c_] & np.isin(self.cls[r_, c_], FOREST)
            tl = self.regions.rule("tree_limit", x, z).astype(np.float64)
            con_share = np.where(mapped, con_share, CONIFER_SHARE[cls]
                                 + self.regions.rule("conifer", x, z) * smoothstep(200.0, 550.0, h))
        gx, gz = self.noise.at(x, z)   # journey plane (noise.py)
        con_share += np.where(cls == FOREST_MIXED, 0.35 * self.noise.fbm(gx / 90, gz / 90, 2), 0)
        conifer = rng.random(n) < con_share
        if gb:
            near_line = smoothstep(tl, tl - 150.0, h) * 0.5 + 0.5
        else:
            near_line = smoothstep(self.treeline, self.treeline - 400, h) * 0.5 + 0.5
        solitary = ~np.isin(cls, FOREST)
        height = np.where(conifer, rng.uniform(11, 25, n), rng.uniform(8, 18, n)) * near_line
        height = np.where(solitary & ~conifer, height * 1.12, height)
        if garden:
            conifer = rng.random(n) < 0.25
            height = np.where(conifer, rng.uniform(7, 15, n), rng.uniform(5, 12, n))
        # Crowns stay off the road (owner, 15 Nov 2026: "trees and shrubs entering road area in
        # forested/wooded sections"): a tree near the road is no taller than lets its crown reach
        # at most TREE_OVERHANG past the road edge. Woodland trees 18-20 m tall stood 1-2 m off the
        # tarmac with their crowns 5-6 m over it.
        gap = self._road_gap(x, z)
        road_room = np.maximum(gap + TREE_OVERHANG, 0.0)
        room = road_room if room is None else np.minimum(np.asarray(room, np.float64), road_room)
        if room is not None:
            height = np.minimum(height, np.asarray(room) / np.where(conifer, 0.22, 0.36))
            ok = height >= 4.0
            if not ok.all():
                x, z, h, cls, conifer, height = x[ok], z[ok], h[ok], cls[ok], conifer[ok], height[ok]
                if gb:
                    mapped, tl = mapped[ok], tl[ok]
                n = len(x)
                if n == 0:
                    return
        yaw = rng.uniform(0, 2 * np.pi, n)
        tx, tz = rng.normal(0, 0.03, n), rng.normal(0, 0.03, n)
        tint = np.column_stack([rng.uniform(0.82, 1.08, n), rng.uniform(0.86, 1.08, n), rng.uniform(0.8, 1.05, n),
                                np.ones(n)])
        # Season / health variety: a few yellower broadleaves.
        yellow = (~conifer) & (rng.random(n) < 0.08)
        tint[yellow, 0] *= 1.18
        tint[yellow, 2] *= 0.8
        variant = rng.integers(0, 3, n)
        grow = (mapped | (h < tl)) if gb else np.ones(n, bool)    # (dropped after the draws: their count is kept)
        grow &= self._dry(x, z, h - 0.3)     # (V-013: none in the water the game draws, the same way)
        for kind_cond, kind in (
            (conifer & (variant != 2), "tree_conifer_0"),
            (conifer & (variant == 2), "tree_conifer_1"),
            ((~conifer) & (variant == 0), "tree_broad_0"),
            ((~conifer) & (variant == 1), "tree_broad_1"),
            ((~conifer) & (variant == 2), "tree_broad_2"),
        ):
            m = kind_cond & grow
            if not m.any():
                continue
            s = height[m]
            X, Y, Z = yaw_scale_basis(yaw[m], s, s, s, tx[m], tz[m])
            O = np.column_stack([x[m] - self.ox, h[m] - 0.3, z[m] - self.oz])
            self.inst.add(kind, X, Y, Z, O, tint[m])

    def bushes(self):
        x, z = self._candidates(3.5)
        r, c = self._px(x, z)
        cls = self.cls[r, c]
        forest_mask = np.isin(self.cls, FOREST)
        dist_out = distance_transform_edt(~forest_mask) * HI_RES
        dist_in = distance_transform_edt(forest_mask) * HI_RES
        dens = BUSH_DENSITY[cls].copy()
        dens += np.where((dist_out[r, c] > 0) & (dist_out[r, c] < 7), 0.14, 0)
        dens += np.where((dist_in[r, c] > 0) & (dist_in[r, c] < 9), 0.22, 0)
        zn = self.zone[r, c]
        dens = np.where(zn == rs.UPLAND, 0.0, dens)  # moorland gets heather/gorse instead
        # Holly, hazel and bramble in the glades of roadside woods.
        dens = np.where(zn == rs.FOREST, dens + 0.32 * (1.0 - self._clump(x, z)), dens)
        dens = np.where(zn == rs.TOWN, np.minimum(dens, 0.05), dens)
        hw = self._route_hw(x, z)
        # Keep behind the pavement in towns and behind the dry-stone wall in the country.
        min_d = hw + np.select([zn == rs.TOWN, zn == rs.RURAL], [3.0, 3.5], 2.5)
        keep = (self.rng.random(len(x)) < dens) & (self.road_d[r, c] > min_d) & ~self.block[r, c]
        keep &= (cls != WATER) & self._river_clear(x, z, 0.5)
        x, z = x[keep], z[keep]
        n = len(x)
        if not n:
            return
        s = self.rng.uniform(0.9, 2.8, n)
        sx, sz = self.rng.uniform(0.9, 1.4, n), self.rng.uniform(0.9, 1.4, n)
        ok, s = self._fit_bushes(x, z, s, np.maximum(sx, sz))      # none spreading onto the road
        x, z, s, sx, sz = x[ok], z[ok], s[ok], sx[ok], sz[ok]
        n = len(x)
        if not n:
            return
        h = self._height(x, z)
        yaw = self.rng.uniform(0, 2 * np.pi, n)
        X, Y, Z = yaw_scale_basis(yaw, s * sx, s, s * sz)
        tint = np.column_stack([self.rng.uniform(0.8, 1.1, n), self.rng.uniform(0.85, 1.1, n),
                                self.rng.uniform(0.75, 1.0, n), np.ones(n)])
        O = np.column_stack([x - self.ox, h - 0.15 * s, z - self.oz])
        dry = self._dry(x, z, O[:, 1])       # (V-013: none in the water the game draws, after every draw)
        self.inst.add("bush", X[dry], Y[dry], Z[dry], O[dry], tint[dry])

    def rock_faces(self):
        """Rock outcrops on steep ground just off the road in farmland and on the moor (owner, 17 Nov
        2026: "at farmland or moor land add cliff or rocky faces to any steep sections of land just off
        road"): where the ground within 3-30 m of the edge is steeper than ~31 deg (the tile job also
        turns it to ROCK land cover, so it shows bare rock), slabs of rock lie along the slope's contour,
        half sunk into it, a face of rock towards the road. Steeper ground, more and bigger slabs."""
        x, z = self._candidates(2.2)
        r, c = self._px(x, z)
        sl = self.slope[r, c]
        zn = self.zone[r, c]
        hw = self._route_hw(x, z)
        edge = self.road_d[r, c] - hw
        # Crags run in bands along the contour with grass ramps between (owner's photo, 17 Nov 2026):
        # a band every CRAG_BAND m of height, wobbling up and down along the hill, and broken now and
        # then (keep 80% of 24 m cells).
        hh = self.sampler(x, z)
        wob = 1.6 * np.sin(x * 0.043 + z * 0.029) + 0.9 * np.sin(x * 0.011 - z * 0.051 + 1.3)
        band = np.mod((hh + wob) / CRAG_BAND, 1.0) < 0.4
        cell = (np.floor(x / 24.0) * 73856093.0 + np.floor(z / 24.0) * 19349663.0 + self.seed) % 1000.0
        p = np.where(band & (cell < 800.0), 0.75 + 0.2 * np.clip((sl - 31.0) / 10.0, 0.0, 1.0), 0.0)
        if self.regions is not None:
            p = p * self.regions.rule("crags", x, z)    # British worlds: as craggy as the region (backlog V-011)
        keep = ((zn == rs.RURAL) | (zn == rs.UPLAND)) & (edge > 3.0) & (edge < 30.0) & ~self.block[r, c]             & (self.cls[r, c] != WATER) & (sl > CRAG_DEG) & (self.rng.random(len(x)) < p)
        x, z, sl = x[keep], z[keep], sl[keep]
        if len(x):
            keep = self._road_clear(np.column_stack([x, z]), 2.0)
            x, z, sl = x[keep], z[keep], sl[keep]
        n = len(x)
        if not n:
            return
        h = self._height(x, z)
        e = 1.5
        gx = (self._height(x + e, z) - self._height(x - e, z)) / (2 * e)
        gz = (self._height(x, z + e) - self._height(x, z - e)) / (2 * e)
        g = np.hypot(gx, gz) + 1e-6
        # Face downhill, turned up to +-12 deg off the fall line.
        yaw = self.rng.uniform(-0.21, 0.21, n)
        dx, dz = -gx / g, -gz / g
        cy, sy = np.cos(yaw), np.sin(yaw)
        dx, dz = dx * cy - dz * sy, dx * sy + dz * cy
        down = np.column_stack([dx, np.zeros(n), dz])                     # +z of the block: the face
        along = np.column_stack([dz, np.zeros(n), -dx])                    # +x: along the contour
        steep = np.clip((sl - 31.0) / 20.0, 0.0, 1.0)
        # (owner, 17 Nov 2026: "make them a bit smaller": was 4-8 x 3-5 m, top 0.1-0.4 m proud)
        L = self.rng.uniform(2.6, 5.2, n) * (1.0 + 0.3 * steep)        # along the crag
        T = self.rng.uniform(2.0, 3.3, n)                                # into the slope
        grade = np.minimum(g, 2.5)
        # The block's top sits just proud of the ground at its back, its foot below the ground at its
        # face: the face shows the drop across it plus a little.
        # (the back of the top goes into the slope, so only a strip of it shows above the face)
        top = h + grade * T * 0.2 + self.rng.uniform(0.05, 0.25, n)
        foot = h - grade * T * 0.5 - 0.35
        Hh = top - foot
        lean = self.rng.uniform(0.0, 0.12, n)                            # lean back into the slope
        up = np.column_stack([np.zeros(n), np.ones(n), np.zeros(n)]) - down * lean[:, None]
        up /= np.linalg.norm(up, axis=1, keepdims=True)
        X = along * L[:, None]
        Y = up * Hh[:, None]
        Z = down * T[:, None]
        tone = self.rng.uniform(0.85, 1.08, n)
        tint = np.column_stack([tone, tone * self.rng.uniform(0.97, 1.02, n), tone * self.rng.uniform(0.93, 1.0, n), np.ones(n)])
        O = np.column_stack([x - self.ox, foot, z - self.oz])
        # (V-013) none in the water the game draws (a canal's cutting): left out after every draw, so nothing else moves
        ok = self.water_clear.points_clear(x, z, np.maximum(L, T) / 2, foot) if self.water_clear is not None else np.ones(n, bool)
        self.inst.add("crag", X[ok], Y[ok], Z[ok], O[ok], tint[ok])
        self._count("rock faces", int(ok.sum()))
        if not ok.all():
            self._count("skip: water (crag)", int((~ok).sum()))

    def rocks(self):
        x, z = self._candidates(5.0)
        r, c = self._px(x, z)
        cls = self.cls[r, c]
        slope = self.slope[r, c]
        dens = ROCK_DENSITY[cls] + np.where(slope > 30, 0.08, 0) + np.where(slope > 42, 0.15, 0)
        dens = np.where(self.zone[r, c] == rs.TOWN, 0.0, dens)
        hw = self._route_hw(x, z)
        # Where rock_faces() builds crags, only a few loose boulders below them (round boulders among
        # the crags read as dark holes in the bank).
        zn = self.zone[r, c]
        e_ = self.road_d[r, c] - hw
        crag = ((zn == rs.RURAL) | (zn == rs.UPLAND)) & (slope > CRAG_DEG) & (e_ > 3.0) & (e_ < 30.0)
        dens = np.where(crag, dens * 0.15, dens)
        keep = (self.rng.random(len(x)) < dens) & (self.road_d[r, c] > hw + 1.8) & ~self.block[r, c] & (cls != WATER)
        x, z, cls = x[keep], z[keep], cls[keep]
        n = len(x)
        if not n:
            return
        h = self._height(x, z)
        big = cls == ROCK
        s = np.where(big, self.rng.uniform(0.6, 3.5, n), self.rng.uniform(0.3, 1.4, n))
        # Random full rotation.
        q = self.rng.normal(size=(n, 4))
        q /= np.linalg.norm(q, axis=1, keepdims=True)
        w, a, b, cc = q.T
        R = np.stack([
            np.column_stack([1 - 2 * (b * b + cc * cc), 2 * (a * b + cc * w), 2 * (a * cc - b * w)]),
            np.column_stack([2 * (a * b - cc * w), 1 - 2 * (a * a + cc * cc), 2 * (b * cc + a * w)]),
            np.column_stack([2 * (a * cc + b * w), 2 * (b * cc - a * w), 1 - 2 * (a * a + b * b)]),
        ], 1)  # rows are basis columns
        sx = s * self.rng.uniform(0.8, 1.5, n)
        sy = s * self.rng.uniform(0.5, 0.9, n)
        sz = s * self.rng.uniform(0.8, 1.4, n)
        X = R[:, 0] * sx[:, None]
        Y = R[:, 1] * sy[:, None]
        Z = R[:, 2] * sz[:, None]
        g = self.rng.uniform(0.85, 1.1, n)
        tint = np.column_stack([g, g * self.rng.uniform(0.97, 1.02, n), g * self.rng.uniform(0.93, 1.0, n), np.ones(n)])
        O = np.column_stack([x - self.ox, h - 0.35 * sy, z - self.oz])
        # (V-013) none in the water the game draws: left out after every draw, so nothing else moves
        ok = self.water_clear.points_clear(x, z, np.maximum(sx, sz) / 2, O[:, 1]) if self.water_clear is not None else np.ones(n, bool)
        self.inst.add("rock", X[ok], Y[ok], Z[ok], O[ok], tint[ok])

    # -- field boundaries -----------------------------------------------------
    def boundaries(self):
        lines: list[tuple[str, np.ndarray]] = []
        x0, z0, x1, z1 = self.ox - 5, self.oz - 5, self.ox + TILE + 5, self.oz + TILE + 5
        osm_barriers = []
        if self.osm and self.osm.available and self.plan is None:   # with a plan: all procedural
            for b in self.osm.barriers:
                p = b.pts
                if p[:, 0].max() < x0 or p[:, 0].min() > x1 or p[:, 1].max() < z0 or p[:, 1].min() > z1:
                    continue
                kind = {"wall": "wall", "retaining_wall": "wall", "hedge": "hedge", "fence": "fence"}.get(b.kind)
                if kind == "fence" and str(b.tags.get("fence_type", "")).lower() in rs.WIRE_FENCES:
                    kind = "wire"
                if kind:
                    osm_barriers.append((kind, p))
        if osm_barriers:
            lines = osm_barriers
        else:
            lines = self._procedural_boundaries()
        for kind, pts in lines:
            if kind is not None:     # (British fens: some fields have no boundary)
                self._emit_line(kind, pts)

    def _field_rules(self, x, z):
        """British worlds: the region rules a back-field boundary reads, at points (arrays): one tuple per point of
        (hedge_top, wall_from, ditch_below, walls blurred, the region's own walls, lowland is wall, lowland is bank)."""
        g = self.regions
        x = np.asarray(x, np.float64).ravel()
        z = np.asarray(z, np.float64).ravel()
        r = np.maximum(g.region_at(x, z).astype(np.int64), 0)
        cols = (g.rule("hedge_top", x, z), g.rule("wall_from", x, z), g.rule("ditch_below", x, z), g.rule("walls", x, z),
                g.table.vector("walls")[r], g.table.vector("lowland")[r] == regmod.LOWLAND["wall"],
                g.table.vector("lowland")[r] == regmod.LOWLAND["bank"])
        return [tuple(float(c[k]) for c in cols) for k in range(len(x))]

    def _boundary_kind(self, h, slope=0.0, rules=None):
        """Field boundary from the lie of the land: walls on steep and high ground (more so in stone
        country), otherwise mostly hedges, with some post-and-wire and the odd rail fence.
        rules (British worlds, _field_rules at the boundary): the region's instead (S3): no boundary or wire on
        the levels below its ditch line, never a wall where it has none, walls by its hedge and wall lines
        elsewhere. None: no boundary. One draw either way."""
        if rules is not None:
            hedge_top, wall_from, ditch_below, walls, walls_rec, wall_low, bank = rules
            u = self.rng.random()
            if h < ditch_below:
                return "wire" if u < 0.5 else None
            t = pl.band(hedge_top, wall_from, h)
            if walls_rec <= 0:
                w = np.array([0.7 * ((1 - t) + 0.2), 0.24, 0.06])
                return ("hedge", "wire", "fence")[pl._pick_u(w, u)]
            p_wall = min(0.95, walls * (0.06 + 0.75 * smoothstep(7.0, 18.0, slope) + 0.9 * t + (0.5 if wall_low else 0.0)))
            if bank:
                p_wall *= t   # bank country: no drystone walls below the hedge line, steep or not
            if u < p_wall:
                return "wall"
            u = (u - p_wall) / (1 - p_wall)
            return "hedge" if u < 0.7 else ("wire" if u < 0.94 else "fence")
        if self.plan is None and (self.style == "stone" or h > 230):
            return "wall"
        stone = {"stone": 1.0, "brick": 0.3}.get(self.style, 0.6)
        p_wall = min(0.95, (0.06 + 0.75 * smoothstep(7.0, 18.0, slope) + 0.55 * smoothstep(160.0, 320.0, h)) * stone)
        u = self.rng.random()
        if u < p_wall:
            return "wall"
        u = (u - p_wall) / (1 - p_wall)
        return "hedge" if u < 0.7 else ("wire" if u < 0.94 else "fence")

    def _procedural_boundaries(self):
        out = []
        rng = self.rng
        # 1) Roadside walls/hedges through open country (with roadside zones: see _roadside_walls).
        route = self.route
        idx = []
        if not self.zones_on:
            route_samples_in_box(route, self.ox, self.oz, self.ox + TILE, self.oz + TILE, 2, idx.append)
        for side in ((-1, 1) if idx else ()):
            run = []
            last_i = None
            for i in idx:
                a, b = max(i - 2, 0), min(i + 2, route.n - 1)
                t = np.array([route.x[b] - route.x[a], route.z[b] - route.z[a]])
                t /= np.linalg.norm(t) + 1e-9
                off = route.half_width[i] + 2.6
                p = np.array([route.x[i] - t[1] * off * side, route.z[i] + t[0] * off * side])
                r, c = self._px(p[:1], p[1:])
                ok = self.cls[r[0], c[0]] in OPEN_FIELDS + (HEATH,) and route.duplicate[i] == 0
                ok = ok and self.road_d[r[0], c[0]] > route.half_width[i] + 1.5
                if ok and last_i is not None and i - last_i > 2:
                    ok = False  # discontinuity
                gate = rng.random() < 0.012
                if ok and not gate:
                    run.append(p)
                if (not ok or gate) and len(run) > 2:
                    out.append((self._boundary_kind(self._height(run[0][:1], run[0][1:])[0], rules=self._rules1(run[0])),
                                np.array(run)))
                if not ok or gate:
                    run = []
                last_i = i
            if len(run) > 2:
                out.append((self._boundary_kind(self._height(run[0][:1], run[0][1:])[0], rules=self._rules1(run[0])),
                            np.array(run)))
        # 2) Field boundaries: small OSM field polygons, or Voronoi patchwork.
        small_fields = []
        if self.osm and self.osm.available and self.plan is None:
            for a in self.osm.areas:
                if a.cls not in (FARMLAND, MEADOW) or a.area > 150_000 or a.area < 1500:
                    continue
                ring = a.outer[0]
                c = ring.mean(0)
                if self.ox <= c[0] < self.ox + TILE and self.oz <= c[1] < self.oz + TILE:
                    small_fields.append(ring)
        if small_fields:
            for ring in small_fields:
                out.append((self._boundary_kind(self._height(ring[:1, 0], ring[:1, 1])[0], rules=self._rules1(ring[0])),
                            ring))
        else:
            sp = 95.0
            n = int(TILE / sp) + 3
            gx, gz = np.meshgrid(np.arange(-1, n - 1), np.arange(-1, n - 1))
            # Seed from world coordinates so neighbouring tiles agree on shared cells.
            # (journeys: in the shared plane, so tiles from different sections agree too)
            gox, goz = self.noise.ox, self.noise.oz
            cx = np.floor((self.ox + gox) / sp) + gx.ravel()
            cz = np.floor((self.oz + goz) / sp) + gz.ravel()
            from .noise import hash01
            px = (cx + 0.15 + 0.7 * hash01(cx, cz, 1, seed=self.seed)) * sp - gox
            pz = (cz + 0.15 + 0.7 * hash01(cx, cz, 2, seed=self.seed)) * sp - goz
            try:
                vor = Voronoi(np.column_stack([px, pz]))
            except Exception:  # noqa: BLE001
                return out
            ridges = []
            for (a, b) in vor.ridge_vertices:
                if a < 0 or b < 0:
                    continue
                pa, pb = vor.vertices[a], vor.vertices[b]
                mid = (pa + pb) / 2
                if not (self.ox <= mid[0] < self.ox + TILE and self.oz <= mid[1] < self.oz + TILE):
                    continue
                t = np.linspace(0, 1, 6)[:, None]
                seg = pa + (pb - pa) * t
                r, c = self._px(seg[:, 0], seg[:, 1])
                cl = self.cls[r, c]
                if not np.isin(cl, (FARMLAND, MEADOW)).all() or (self.road_d[r, c] < 9).any():
                    continue
                if self.block[r, c].any() or (self.slope[r, c] > 25).any():
                    continue
                ridges.append((pa, pb, mid, float(self.slope[r, c].mean())))
            # (the region rules for every ridge at once; the draws stay one per ridge in the same order)
            rules = (self._field_rules([m[0] for _, _, m, _ in ridges], [m[1] for _, _, m, _ in ridges])
                     if self.regions is not None and ridges else [None] * len(ridges))
            for (pa, pb, mid, sl), ru in zip(ridges, rules):
                kind = self._boundary_kind(self._height(mid[:1], mid[1:])[0], sl, rules=ru)
                if kind is not None:
                    out.append((kind, np.array([pa, pb])))
        return out

    def _rules1(self, p):
        """_field_rules at one point (None without regions)."""
        return self._field_rules(p[:1], p[1:2])[0] if self.regions is not None else None

    def _emit_line(self, kind, pts, roadside=False, clip=True, verge_side=False):
        """Wall / hedge / fence along a polyline. roadside=True: placed by the zone rules (roadside
        boundaries, junction corners, garden walls), so the near-road clipping is skipped.
        verge_side: a boundary facing a road verge, which gets hedgerow trees, scrub along fences
        and the odd tree behind walls, as on real lanes."""
        if self.zones_on and not roadside:
            for run in self._clip_to_roadside(np.asarray(pts, np.float64)):
                self._emit_pieces(kind, run, clip)
            return
        self._emit_pieces(kind, pts, clip, exact=roadside, verge_side=verge_side)

    def _clip_to_roadside(self, pts):
        """Zone rules for ordinary boundaries (OSM barriers, field walls) near the road: none on
        moorland; ones running alongside the road are dropped because the parallel roadside boundary
        replaces them; the rest stop behind the roadside boundary and clear of side roads."""
        P = jmod._densify(pts, 1.0)
        if len(P) < 2:
            return []
        route = self.route
        hwm = float(np.median(route.half_width))
        d, _, hwr, s = route.nearest(P[:, 0], P[:, 1], 60.0)
        far = ~np.isfinite(d)
        d = np.where(far, 1e9, d)
        hwr = np.where(far, hwm, hwr)
        i = np.clip(np.round(np.where(far, 0.0, s) / SPACING).astype(int), 0, route.n - 1)
        a, b = np.maximum(i - 2, 0), np.minimum(i + 2, route.n - 1)
        tx, tz = route.x[b] - route.x[a], route.z[b] - route.z[a]
        g = np.gradient(P, axis=0)
        cos = np.abs(g[:, 0] * tx + g[:, 1] * tz) / ((np.linalg.norm(g, axis=1) + 1e-9) * (np.hypot(tx, tz) + 1e-9))
        r, c = self._px(P[:, 0], P[:, 1])
        zn = self.zone[r, c]
        keep = zn != rs.UPLAND
        keep &= ~(np.isin(zn, (rs.RURAL, rs.FOREST)) & (d < hwr + 10.0) & (cos > 0.8))
        keep &= ~((zn != rs.TOWN) & (zn != rs.NONE) & (d < hwr + 3.2))
        keep &= self.road_d[r, c] > hwm + 1.2  # off the route and side roads
        runs = []
        for seg in np.split(np.arange(len(P)), np.flatnonzero(np.diff(keep.astype(np.int8))) + 1):
            if len(seg) < 2 or not keep[seg[0]]:
                continue
            sub = seg[::3]
            if sub[-1] != seg[-1]:
                sub = np.append(sub, seg[-1])
            runs.append(P[sub])
        return runs

    def _emit_pieces(self, kind, pts, clip=True, exact=False, verge_side=False):
        # Split into <= 3.5 m pieces, keep those whose midpoint lies in this tile (clip).
        # exact: check road clearance precisely (roadside lines sit only 2-3 m from the edge).
        segs = []
        for a, b in zip(pts[:-1], pts[1:]):
            L = float(np.hypot(*(b - a)))
            if L < 0.3:
                continue
            k = max(1, int(np.ceil(L / 3.5)))
            t = np.arange(k + 1) / k
            p = a + (b - a) * t[:, None]
            segs.extend(zip(p[:-1], p[1:]))
        if not segs:
            return
        A = np.array([s[0] for s in segs])
        B = np.array([s[1] for s in segs])
        M = (A + B) / 2
        if clip:
            inside = ((M[:, 0] >= self.ox) & (M[:, 0] < self.ox + TILE) & (M[:, 1] >= self.oz)
                      & (M[:, 1] < self.oz + TILE))
        else:
            inside = np.ones(len(M), bool)
        r, c = self._px(M[:, 0], M[:, 1])
        hwm = float(np.median(self.route.half_width))
        pinfo = self._plan_info(M) if (verge_side and self.plan is not None) else None
        if exact:
            inside &= self._road_clear(M, 1.0)  # never across the road
        else:
            inside &= self.road_d[r, c] > hwm + 1.2
        inside &= self.cls[r, c] != WATER
        A, B = A[inside], B[inside]
        n = len(A)
        if not n:
            return
        if pinfo is not None:
            pinfo = {k: (v[inside] if isinstance(v, np.ndarray) else v) for k, v in pinfo.items()}
            pinfo["trim"] = float(np.mean(pinfo["trim_a"])) if len(pinfo["trim_a"]) else 0.0
        ha = self.sampler(A[:, 0], A[:, 1])
        hb = self.sampler(B[:, 0], B[:, 1])
        d = B - A
        L = np.hypot(d[:, 0], d[:, 1])
        jit = 0.12
        if kind == "wall_low":  # front-garden wall: brick, with a coping (game: garden_wall mesh)
            # Neutral colour: the brick texture carries the colour, this only varies it a little.
            height, thick, sink, col, jit = 0.95, 0.3, 0.1, (0.47, 0.45, 0.40), 0.015
            kind = "garden_wall"
        elif kind == "wall":
            height, thick, sink, col = 1.15, 0.8, 0.15, (0.47, 0.45, 0.40)
        elif kind == "hedge":
            # Untrimmed country hedgerow: tall, deep and uneven (lanes); flail-trimmed in farmland.
            height, thick, sink, col, jit = 2.5, 1.9, 0.25, (1.0, 1.0, 1.0), 0.22
            if pinfo is not None:
                trim = pinfo["trim"]
                height = 2.5 + (1.6 - 2.5) * trim
                thick = 1.9 + (1.3 - 1.9) * trim
                jit = 0.22 + (0.07 - 0.22) * trim
        elif kind == "hedge_low":   # front-garden hedge (privet / beech), trimmed, ~1 m
            height, thick, sink, col, jit = 1.05, 0.7, 0.1, (1.0, 1.0, 1.0), 0.06
        elif kind == "wire":   # post-and-wire stock fence (game: wire_fence)
            height, thick, sink, col, jit = 1.15, 0.07, 0.05, (0.45, 0.36, 0.27), 0.04
            kind = "wire_fence"
        else:
            height, thick, sink, col = 1.1, 0.07, 0.0, (0.45, 0.36, 0.27)
        if kind in ("hedge", "hedge_low"):
            # Smooth along the hedge (owner, 15 Nov 2026: "hedges ... way too blocky and don't look
            # seamless"): every piece had its own random height and depth, so a hedge was a row of
            # steps. Now both follow slow noise of position, so neighbouring pieces nearly match.
            mx, mz = (A[:, 0] + B[:, 0]) / 2, (A[:, 1] + B[:, 1]) / 2
            gmx, gmz = self.noise.at(mx, mz)   # journey plane (noise.py)
            jitter = 1.0 + jit * np.clip(self.noise.fbm(gmx / 22.0 + 5.1, gmz / 22.0 - 3.7, 2) * 1.6, -1.0, 1.0)
            tjit = 1.0 + jit * 0.6 * np.clip(self.noise.fbm(gmx / 30.0 - 8.3, gmz / 30.0 + 1.9, 2) * 1.6, -1.0, 1.0)
        else:
            jitter = self.rng.uniform(1 - jit, 1 + jit, n)
            tjit = np.ones(n)
        X = np.column_stack([d[:, 0], hb - ha, d[:, 1]])
        Y = np.column_stack([np.zeros(n), height * jitter, np.zeros(n)])
        Z = np.column_stack([-d[:, 1] / L * thick * tjit, np.zeros(n), d[:, 0] / L * thick * tjit])
        O = np.column_stack([(A[:, 0] + B[:, 0]) / 2 - self.ox, (ha + hb) / 2 - sink, (A[:, 1] + B[:, 1]) / 2 - self.oz])
        g = self.rng.uniform(0.97, 1.03, n) if kind == "garden_wall" else self.rng.uniform(0.88, 1.08, n)
        C = np.column_stack([col[0] * g, col[1] * g, col[2] * g, np.ones(n)])
        Mx, Mz = (A[:, 0] + B[:, 0]) / 2, (A[:, 1] + B[:, 1]) / 2
        # (V-013) no piece in the water the game draws (a wall or hedge across a stream): left out as they are
        # added, after every draw, so the hedgerow trees below and the rest of the tile come out as before
        dry = self._dry(Mx, Mz, O[:, 1])
        if kind == "fence":
            self.inst.add("fence_rail", X[dry], Y[dry], Z[dry], O[dry], C[dry])
            P = np.column_stack([A[:, 0] - self.ox, ha - 0.1, A[:, 1] - self.oz])
            e = np.zeros(n)
            pd = self._dry(A[:, 0], A[:, 1], P[:, 1])
            self.inst.add("fence_post", np.column_stack([np.full(n, 0.14), e, e])[pd],
                          np.column_stack([e, np.full(n, 1.3), e])[pd], np.column_stack([e, e, np.full(n, 0.14)])[pd], P[pd], C[pd])
        else:
            self.inst.add(kind, X[dry], Y[dry], Z[dry], O[dry], C[dry])
        if pinfo is not None and pinfo["ramp"].max() > 0.01:
            # Approaching a wood: scattered trees in the field behind the boundary, thickening.
            side_n = np.column_stack([-d[:, 1], d[:, 0]]) / L[:, None]
            r1, c1 = self._px(Mx + side_n[:, 0] * 3, Mz + side_n[:, 1] * 3)
            r2, c2 = self._px(Mx - side_n[:, 0] * 3, Mz - side_n[:, 1] * 3)
            away = np.where((self.road_d[r1, c1] >= self.road_d[r2, c2])[:, None], side_n, -side_n)
            pick = self.rng.random(n) < 0.18 * pinfo["ramp"]
            if pick.any():
                tp = np.column_stack([Mx[pick], Mz[pick]]) + away[pick] * self.rng.uniform(2.5, 14.0, int(pick.sum()))[:, None]
                self._emit_trees(tp[:, 0], tp[:, 1], self.sampler(tp[:, 0], tp[:, 1]),
                                 np.full(len(tp), GRASS, dtype=np.uint8))
        if kind == "hedge":
            # Hedgerow trees: oak, ash and field maple growing out of the hedge (rate from the plan:
            # many along lanes, few in trimmed farmland, more and more towards a wood).
            rate = pinfo["rate"] if pinfo is not None else (0.085 if verge_side else 0.035)
            pick = self.rng.random(n) < rate
            if pick.any():
                self._emit_trees(Mx[pick], Mz[pick], self.sampler(Mx[pick], Mz[pick]),
                                 np.full(int(pick.sum()), GRASS, dtype=np.uint8))
        elif verge_side and kind in ("fence", "wire_fence", "wall"):
            # Field side of the boundary: scrub and brambles along fences, the odd tree behind walls.
            side_n = np.column_stack([-d[:, 1], d[:, 0]]) / L[:, None]
            r1, c1 = self._px(Mx + side_n[:, 0] * 3, Mz + side_n[:, 1] * 3)
            r2, c2 = self._px(Mx - side_n[:, 0] * 3, Mz - side_n[:, 1] * 3)
            away = np.where((self.road_d[r1, c1] >= self.road_d[r2, c2])[:, None], side_n, -side_n)
            if kind in ("fence", "wire_fence"):
                pick = self.rng.random(n) < 0.35
                if pick.any():
                    off = self.rng.uniform(0.4, 1.0, int(pick.sum()))[:, None]
                    bp = np.column_stack([Mx[pick], Mz[pick]]) + away[pick] * off
                    s = self.rng.uniform(0.8, 1.9, len(bp))
                    okb, s = self._fit_bushes(bp[:, 0], bp[:, 1], s, 1.3)
                    bp, s = bp[okb], s[okb]
                    k = len(bp)
                if pick.any() and k:
                    Xb, Yb, Zb = yaw_scale_basis(self.rng.uniform(0, 2 * np.pi, k), s * 1.3, s, s * 1.2)
                    hb_ = self.sampler(bp[:, 0], bp[:, 1])
                    tint = np.column_stack([self.rng.uniform(0.8, 1.05, k), self.rng.uniform(0.85, 1.1, k),
                                            self.rng.uniform(0.7, 0.95, k), np.ones(k)])
                    Ob = np.column_stack([bp[:, 0] - self.ox, hb_ - 0.15 * s, bp[:, 1] - self.oz])
                    db = self._dry(bp[:, 0], bp[:, 1], Ob[:, 1])      # (V-013: none in the water, after every draw)
                    self.inst.add("bush", Xb[db], Yb[db], Zb[db], Ob[db], tint[db])
            tree_p = 0.03 if kind in ("fence", "wire_fence") else 0.022
            pick = self.rng.random(n) < tree_p
            if pick.any():
                tp = np.column_stack([Mx[pick], Mz[pick]]) + away[pick] * self.rng.uniform(1.5, 3.0, int(pick.sum()))[:, None]
                self._emit_trees(tp[:, 0], tp[:, 1], self.sampler(tp[:, 0], tp[:, 1]),
                                 np.full(len(tp), GRASS, dtype=np.uint8))


def route_samples_in_box(route, x0, z0, x1, z1, step, cb):
    m = (route.x >= x0) & (route.x < x1) & (route.z >= z0) & (route.z < z1)
    idx = np.nonzero(m)[0]
    for i in idx[idx % step == 0]:
        cb(int(i))
