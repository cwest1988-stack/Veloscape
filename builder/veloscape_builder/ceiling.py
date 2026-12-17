"""Road ceiling: the highest the terrain may be anywhere a road passes over it.

For every grid point near a road (the route, every pass of it, and the side-road surfaces) the
ceiling is the lowest road surface whose footprint covers that point, minus CLEAR. Taking the
lowest one matters where the route doubles back (hairpins, switchbacks): the ground between two
passes must stay under the lower road, not be lifted to the upper one.

How it's used:
  - The builder clamps the 2 m tile terrain to the ceiling spread by one texel (3x3 minimum), so
    every rendered triangle that touches a road has all three corners below it; trees, walls and
    signs are then placed on that final ground.
  - The game's terrain shader does the same at every level of detail: a vertex of a grid with
    vertices every k texels takes the minimum ceiling within +-k texels. Any triangle covering a
    road point then has all its corners below that point's road surface, so the interpolated
    terrain can never rise through the road, however coarse the mesh.
Points with no road nearby get OPEN (no limit).
"""
from __future__ import annotations

import numpy as np
from scipy.spatial import cKDTree

from . import gpx as _gpx

from .junctions import COLS, STRIDE

CLEAR = 0.10      # m the terrain sits below the road surface (small: the road is flush with its verge)
EDGE = 0.5        # m past the carriageway edge that must stay clear too
OPEN = 1.0e6      # 'no limit'


RURAL_EDGE = 0.6  # m past the carriageway edge kept clear in the country (EDGE + a margin for bends; no cell pad)
RURAL_RISE = 1.0  # then the ceiling rises this much per metre (a 45 deg bank at most) ...
RURAL_REACH = 14.0  # ... for this far (beyond: no limit)


class RoadCeiling:
    def __init__(self, route, arms=(), boxes=(), rural=None):
        """`rural` (2 x route samples, 0..1; build._rural_weight): where it is 1 on a side, the route's
        footprint on that side is a strip `RURAL_EDGE` past the edge with NO half-cell pad (see grid()),
        so the ground can start to rise or fall about one grid step sooner (owner, 30 Nov 2026: no flat
        shelf beside country roads on a hillside). Towns, villages and anything partly rural keep the
        old round, padded footprint exactly."""
        # Route centreline densified to 1 m, with its half width.
        t = np.arange((route.n - 1) * 2 + 1) / 2.0
        i0 = np.minimum(np.floor(t).astype(int), route.n - 2)
        f = t - i0
        x = route.x[i0] + (route.x[i0 + 1] - route.x[i0]) * f
        z = route.z[i0] + (route.z[i0 + 1] - route.z[i0]) * f
        y = route.y[i0] + (route.y[i0 + 1] - route.y[i0]) * f
        hw = route.half_width[i0] + (route.half_width[i0 + 1] - route.half_width[i0]) * f
        self.n_route = len(x)
        self.rural = None
        if rural is not None:
            r = np.asarray(rural)
            # rural only where both neighbouring samples are fully rural on that side
            self.rural = np.stack([(r[s, i0] >= 0.999) & (r[s, i0 + 1] >= 0.999) for s in (0, 1)])
            a, b = np.maximum(i0 - 2, 0), np.minimum(i0 + 3, route.n - 1)
            tx, tz = route.x[b] - route.x[a], route.z[b] - route.z[a]
            tl = np.hypot(tx, tz) + 1e-9
            self.tan = np.column_stack([tx / tl, tz / tl])
            self.hw_r = hw
            if not self.rural.any():
                self.rural = None
            else:
                self.rtree = cKDTree(np.column_stack([x, z]))
        P = [np.column_stack([x, z])]
        L = [y - CLEAR]
        RAD = [hw + EDGE]
        # Side-road carriageways (bell-mouths and stubs): each vertex covers its grid cell.
        for a in arms or ():
            if a.verts is None or not a.rows:
                continue
            V = a.verts.reshape(a.rows, COLS, STRIDE)[:, 1:-1].reshape(-1, STRIDE)
            P.append(V[:, [0, 2]].astype(np.float64))
            L.append(V[:, 1].astype(np.float64) - CLEAR)
            RAD.append(np.full(len(V), 1.1 + EDGE))
        # Junction boxes (junctions.junction_boxes): the whole circle the game draws, kerbs and
        # corner pavements included, at the road's level.
        for b in boxes or ():
            r = float(b["r"]) + 0.5
            g = np.arange(-r, r + 0.01, 1.0)
            GX, GZ = np.meshgrid(g, g)
            m = np.hypot(GX, GZ) <= r
            bx, bz = GX[m] + float(b["x"]), GZ[m] + float(b["z"])
            _, by, _, _ = route.nearest(bx, bz, 60.0)
            by = np.where(np.isfinite(by), by, float(b["y"]))
            P.append(np.column_stack([bx, bz]))
            L.append(by - CLEAR)
            RAD.append(np.full(len(bx), 0.75 + EDGE))
        self.P = np.concatenate(P)
        self.lim = np.concatenate(L)
        self.rad = np.concatenate(RAD)
        self.rmax = float(self.rad.max())
        self.tree = cKDTree(self.P)

    def grid(self, X, Z, res: float, k: int = 96) -> np.ndarray:
        """Ceiling on a regular grid of spacing `res`. A grid point stands for its whole cell, so
        the footprint test is widened by half the cell diagonal (country road sides: see _rural)."""
        pts = np.column_stack([X.ravel(), Z.ravel()])
        pad = 0.71 * res
        reach = self.rmax + pad
        d1, _ = self.tree.query(pts, distance_upper_bound=reach, workers=_gpx.KD_WORKERS)
        cand = np.flatnonzero(np.isfinite(d1))
        out = np.full(len(pts), OPEN, np.float64)
        if len(cand):
            d, idx = self.tree.query(pts[cand], k=k, distance_upper_bound=reach, workers=_gpx.KD_WORKERS)
            valid = np.isfinite(d)
            idx = np.where(valid, idx, 0)
            ok = valid & (d <= self.rad[idx] + pad)
            if self.rural is not None:
                # route samples on a country side are handled by _rural instead
                isr = valid & (idx < self.n_route)
                ir = np.where(isr, idx, 0)
                c = self.tan[ir, 0] * (pts[cand][:, None, 1] - self.P[ir, 1]) \
                    - self.tan[ir, 1] * (pts[cand][:, None, 0] - self.P[ir, 0])
                ok &= ~(isr & self.rural[(c > 0).astype(int), ir])
            out[cand] = np.where(ok, self.lim[idx], OPEN).min(axis=1)
        if self.rural is not None:
            out = np.minimum(out, self._rural(pts, res))
        return out.reshape(X.shape)

    def _rural(self, pts, res):
        """Country road sides (owner, 30 Nov 2026: no flat shelf beside a country road on a hillside).
        From each route sample on a rural side: its road level - CLEAR out to RURAL_EDGE past the edge
        (no half-cell pad), then rising RURAL_RISE per metre to RURAL_REACH, within +-`along` of it
        along the road. Why that still keeps the road clear at every LOD: a grid cell holding a road
        point q has a corner no further from the road's line than q, so inside the level strip, and
        that corner's ceiling is the lowest road level within `along` of it (at or under q's); the 3x3
        minimum in the builder and the +-k minimum in the terrain shader then hold every corner of any
        triangle over q under it. The ramp (instead of 'no limit' past the strip) makes that 3x3
        minimum a smooth bank whatever the road's angle to the grid; a hard strip edge came out as a
        2 m staircase along steep cut banks."""
        along = 1.5 * res + 0.5
        lat_max = float(self.hw_r.max()) + RURAL_EDGE + RURAL_REACH
        reach = float(np.hypot(lat_max, along))
        d1, _ = self.rtree.query(pts, distance_upper_bound=reach, workers=_gpx.KD_WORKERS)
        cand = np.flatnonzero(np.isfinite(d1))
        out = np.full(len(pts), OPEN, np.float64)
        if not len(cand):
            return out
        d, idx = self.rtree.query(pts[cand], k=48, distance_upper_bound=reach, workers=_gpx.KD_WORKERS)
        valid = np.isfinite(d)
        idx = np.where(valid, idx, 0)
        dx = pts[cand][:, None, 0] - self.P[idx, 0]
        dz = pts[cand][:, None, 1] - self.P[idx, 1]
        tx, tz = self.tan[idx, 0], self.tan[idx, 1]
        c = tx * dz - tz * dx                       # > 0: right of the road (as compose_heights)
        lat = np.abs(c) - self.hw_r[idx] - RURAL_EDGE
        ok = valid & self.rural[(c > 0).astype(int), idx] & (np.abs(tx * dx + tz * dz) <= along) \
            & (lat <= RURAL_REACH)
        val = self.lim[idx] + RURAL_RISE * np.maximum(lat, 0.0)
        out[cand] = np.where(ok, val, OPEN).min(axis=1)
        return out