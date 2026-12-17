"""Height field composition: real DEM (or procedural fallback) + micro detail
+ road corridor cut/fill + water carving."""
from __future__ import annotations

import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates

from .gpx import SPACING
from .noise import Noise, smoothstep

CLEAR = 0.10  # m the ground beside and under the road sits below its surface (= ceiling.CLEAR)

TILE = 512.0  # metres per terrain tile (and per Godot chunk)
HI_RES = 2.0  # metres per pixel in the detailed corridor tiles
HI_N = int(TILE / HI_RES) + 1  # 257 samples incl. shared edge
BASE_RES = 16.0  # metres per pixel in the wide, low-res base map
BASE_PER_TILE = int(TILE / BASE_RES)  # 32
PAD = 24  # padding (px) for seam-free filtering of hi-res tiles


class DemSource:
    def __init__(self, dem, proj, offset: float = 0.0):
        self.dem = dem
        self.proj = proj
        self.offset = offset
        self.kind = "dem"

    def raw(self, x, z):
        lat, lon = self.proj.to_latlon(x, z)
        return self.dem.sample(lat, lon) + self.offset


class ProceduralSource:
    """Terrain invented from the route's own elevation profile when no DEM is available."""

    def __init__(self, route, seed: int, bounds: tuple):
        self.kind = "procedural"
        self.route = route
        self.noise = Noise(seed ^ 0xA5A5, getattr(route.proj, "ox", 0.0), getattr(route.proj, "oz", 0.0))
        step = max(1, int(100 / 2.0))
        cx, cz, cy = route.x[::step], route.z[::step], route.y[::step]
        # Local ruggedness: elevation range within +-1.5 km along the route.
        w = max(1, int(1500 / 100))
        rug = np.array([np.ptp(cy[max(0, i - w):i + w + 1]) for i in range(len(cy))])
        rug = np.clip(rug * 0.6, 10, 400)
        x0, z0, x1, z1 = bounds
        self.res = max(100.0, max(x1 - x0, z1 - z0) / 220)
        nx = int((x1 - x0) / self.res) + 2
        nz = int((z1 - z0) / self.res) + 2
        gx = x0 + np.arange(nx) * self.res
        gz = z0 + np.arange(nz) * self.res
        GX, GZ = np.meshgrid(gx, gz)
        num_e = np.zeros_like(GX)
        num_r = np.zeros_like(GX)
        den = np.zeros_like(GX)
        for k in range(0, len(cx), 256):
            dx = GX[..., None] - cx[None, None, k:k + 256]
            dz = GZ[..., None] - cz[None, None, k:k + 256]
            wgt = 1.0 / (dx * dx + dz * dz + 200.0 ** 2) ** 1.5
            num_e += (wgt * cy[k:k + 256]).sum(-1)
            num_r += (wgt * rug[k:k + 256]).sum(-1)
            den += wgt.sum(-1)
        self.base = num_e / den
        self.rug = num_r / den
        self.x0, self.z0 = x0, z0

    def _grid(self, field, x, z):
        return map_coordinates(field, [(np.asarray(z) - self.z0) / self.res, (np.asarray(x) - self.x0) / self.res],
                               order=1, mode="nearest")

    def raw(self, x, z):
        n = self.noise
        base = self._grid(self.base, x, z)
        rug = self._grid(self.rug, x, z)
        d, _, hw, _ = self.route.nearest(x, z, 420.0)
        d = np.where(np.isfinite(d), d, 1e9)
        amp = smoothstep(hw + 4, 380, d)
        hills = n.fbm(x / 1400, z / 1400, 5)
        ridges = n.ridged(x / 1800, z / 1800, 4) * 2 - 0.6
        mount = hills + (ridges - hills) * smoothstep(80, 250, rug)
        return base + rug * (mount * 0.8 + 0.25) * amp


def micro_detail(noise: Noise, x, z):
    """Sub-DEM-resolution relief (metres)."""
    x, z = noise.at(x, z)   # journey plane (noise.py)
    return noise.fbm(x / 55.0, z / 55.0, 3) * 1.1 + noise.fbm(x / 13.0, z / 13.0, 2) * 0.3


def _norm_blur(values, mask, sigma):
    num = gaussian_filter(np.where(mask, values, 0.0), sigma, mode="nearest")
    den = gaussian_filter(mask.astype(np.float64), sigma, mode="nearest")
    return np.where(den > 1e-6, num / np.maximum(den, 1e-6), values)


RURAL_EDGE = 0.3          # m past the edge where a country road's bank starts (towns: 1 m + the shelf)
RURAL_BW_K = 1.2          # bank width = height to make up x this ...
RURAL_BW = (6.0, 40.0)    # ... within these limits (towns: x1.5 within 12 .. 80 m)


def compose_heights(X, Z, src, route, res, noise: Noise | None = None, detail_scale=None, water=None, T=None,
                    shelf=None, rural=None, footing=None):
    """Compute final terrain heights on a regular grid (X, Z 2D arrays, spacing `res`).

    Returns (H, road_d) where road_d is horizontal distance to the road centreline (inf if far).

    `shelf` (plan.shelf: 2 x route samples, metres) keeps the ground level with the road that far
    beyond the road edge on each side before the cut / fill bank starts: house plots in built-up
    areas. Without it the bank starts 1 m from the edge, which left the road standing on an
    embankment above the houses (Demo Loop: ground 10 m from the kerb over 0.5 m below the road
    along 44% of its towns).

    `rural` (2 x route samples, 0..1, build._rural_weight): 1 = open country on that side, where the
    bank follows the hillside from RURAL_EDGE past the edge; 0 = the old behaviour exactly.
    """
    if T is None:
        T = src.raw(X, Z)
    if noise is not None:
        md = micro_detail(noise, X, Z)
        T = T + md * (detail_scale if detail_scale is not None else 1.0)

    wet = None
    if water is not None:
        T0 = T
        T = water.carve(X, Z, T)
        wet = (T0 - T) > 0.2          # a carved channel or lake bed: never levelled over

    d, yroad, hw, s_road = route.nearest(X, Z, 260.0)
    near = np.isfinite(d)
    if near.any():
        # Smooth road-level field so terrain between switchbacks forms a continuous slope.
        Ls = _norm_blur(yroad, near, sigma=max(1.0, 16.0 / res))
        dd = np.where(near, d, 1e9)
        Lmix = yroad + (Ls - yroad) * smoothstep(hw, hw + 20, dd)
        Lr = Lmix - CLEAR  # terrain sits just under the road surface: flush verges, no raised road
        bw = np.clip(np.abs(T - Lr) * 1.5, 12, 80)  # cut/fill embankment width
        edge = hw + 1.0
        rw = None
        if shelf is not None or rural is not None:
            i = np.clip(np.round(np.where(near, s_road, 0.0) / SPACING).astype(int), 0, route.n - 1)
            a, b = np.maximum(i - 2, 0), np.minimum(i + 2, route.n - 1)
            tx, tz = route.x[b] - route.x[a], route.z[b] - route.z[a]
            si = (tx * (Z - route.z[i]) - tz * (X - route.x[i]) > 0).astype(int)   # 0 left, 1 right
        if shelf is not None:
            level = shelf[si, i]
            if wet is not None:
                level = np.where(wet, 0.0, level)
            edge = edge + level
        w = smoothstep(edge, edge + bw, dd)
        if rural is not None:
            rw = np.where(near, rural[si, i], 0.0)
            if rw.any():
                # Country roads (owner, 30 Nov 2026: "if the road drops off or up steep after road, then dont
                # try and render a flat section"): the bank starts RURAL_EDGE past the edge and leaves it
                # already sloping (1 - (1 - t)^2, not a smoothstep), over a narrower width.
                bw_r = np.clip(np.abs(T - Lr) * RURAL_BW_K, RURAL_BW[0], RURAL_BW[1])
                e_r = hw + RURAL_EDGE
                if footing is not None:
                    # a roadside wall / hedge / fence on a FALLING side stands on level ground (build._rural_weight);
                    # where T ~ Lr both choices give Lr, so the switch is seamless
                    e_r = e_r + np.where(T < Lr, np.where(near, footing[si, i], 0.0), 0.0)
                tr = np.clip((dd - e_r) / bw_r, 0.0, 1.0)
                w_r = 1.0 - (1.0 - tr) ** 2
                w = np.where(rw > 0.0, w + (w_r - w) * rw, w)
        H = np.where(near, Lr + (T - Lr) * w, T)
        # Under a bridge the river channel stays open: no embankment fill across it.
        br = water.bridge_relief(X, Z) if water is not None else None
        if br is not None:
            H = H - br * np.maximum(H - T, 0.0)
        # The island inside a turning loop is level with its road (on a hillside the natural
        # ground would otherwise stand up through it).
        # The whole of it, ring and a metre beyond included, easing out over 6 m (it was the island
        # only: where the route uses part of a roundabout's ring the rest of the ring is drawn too).
        for cx, cz, cr, cy, chw in route.turn_circles():
            dc = np.hypot(X - cx, Z - cz)
            r1 = cr + chw + 1.0
            H = np.where(dc < r1 + 6.0, (cy - CLEAR) + (H - (cy - CLEAR)) * smoothstep(r1, r1 + 6.0, dc), H)
    else:
        H = T
    return H.astype(np.float32), d.astype(np.float32)


class WorldGrid:
    """Tile layout for a world: tile (i, j) covers x in [i*TILE, (i+1)*TILE), z likewise."""

    def __init__(self, bounds, margin):
        x0, z0, x1, z1 = bounds
        self.i0 = int(np.floor((x0 - margin) / TILE))
        self.i1 = int(np.floor((x1 + margin) / TILE))
        self.j0 = int(np.floor((z0 - margin) / TILE))
        self.j1 = int(np.floor((z1 + margin) / TILE))
        self.ntx = self.i1 - self.i0 + 1
        self.ntz = self.j1 - self.j0 + 1
        self.origin_x = self.i0 * TILE
        self.origin_z = self.j0 * TILE
        self.base_nx = self.ntx * BASE_PER_TILE + 1
        self.base_nz = self.ntz * BASE_PER_TILE + 1

    @property
    def extent(self):
        return (self.origin_x, self.origin_z, self.origin_x + self.ntx * TILE, self.origin_z + self.ntz * TILE)

    def base_coords(self):
        gx = self.origin_x + np.arange(self.base_nx) * BASE_RES
        gz = self.origin_z + np.arange(self.base_nz) * BASE_RES
        return np.meshgrid(gx, gz)

    def tile_coords(self, i, j, pad=PAD):
        gx = i * TILE + (np.arange(HI_N + 2 * pad) - pad) * HI_RES
        gz = j * TILE + (np.arange(HI_N + 2 * pad) - pad) * HI_RES
        return np.meshgrid(gx, gz)

    def corridor_tiles(self, route, corridor):
        """Tiles whose area comes within `corridor` metres of the route."""
        from scipy.spatial import cKDTree

        step = 10
        tree = cKDTree(np.column_stack([route.x[::step], route.z[::step]]))
        out = []
        half_diag = TILE * 0.7072
        for j in range(self.j0, self.j1 + 1):
            for i in range(self.i0, self.i1 + 1):
                cx, cz = (i + 0.5) * TILE, (j + 0.5) * TILE
                d, _ = tree.query([cx, cz])
                if d < corridor + half_diag:
                    out.append((i, j))
        return out
