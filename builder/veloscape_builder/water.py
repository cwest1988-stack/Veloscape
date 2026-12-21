"""Lakes and rivers from OSM: pick water levels, carve beds/channels, export surfaces."""
from __future__ import annotations

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import distance_transform_edt, gaussian_filter1d
from scipy.spatial import cKDTree

from . import gpx as _gpx

from .gpx import SPACING
from .noise import smoothstep
from .osm import WATER

RIVER_WIDTH = {"river": 10.0, "canal": 7.0, "stream": 2.5}
RIVER_DEPTH = {"river": 1.6, "canal": 1.4, "stream": 0.6}

# Where water meets the road (WaterFeatures._apply_route):
SMALL_WIDTH = 4.0     # narrower than this (most streams): no water near the road, as if piped under
SMALL_CLEAR = 10.0    # ...within this distance of the road edge (no channel carved there either)
BRIDGE_WING = 4.0     # bridge parapets run on this far past each side of the arch, m

# A stream's channel (and a river's narrower than SMALL_WIDTH; V-014, Chris 20 Dec 2026: "Fix buried streams"). The
# carve above measured to the nearest of points 4 m apart, with a bed half the mapped width: a chain of pits, and the
# ribbon the game draws (width / 2 + RIBBON_PAD) lay under its banks on most of every stream. Now measured to the line
# (its points CHANNEL_STEP apart), relative to the ribbon's level R (the exported level - EXPORT_DROP): a bed D = 0.1 x
# width + 0.15 (CHANNEL_D) under R out to r0 = width / 2 - 0.5 (at least 0.5), banks rising CHANNEL_SLOPE to the
# ground, the cut at most CHANNEL_MAX and at most CHANNEL_SLOPE x the metres left to the ribbon's edge + CHANNEL_OUT
# (so no step between neighbouring texels grows by more than 0.5 m on a 2 m grid). Only ever lowers. The game cuts the
# same channel as a world loads (water_banks.gd CARVE_*; tests/test_water_channel.py keeps the two the same).
EXPORT_DROP = 0.3
RIBBON_PAD = 0.6
CHANNEL_STEP = 0.5
CHANNEL_D = (0.1, 0.15, 0.35, 0.6)   # D = clip(a x width + b, lo, hi)
CHANNEL_SLOPE = 0.25
CHANNEL_MAX = 1.0
CHANNEL_OUT = 4.0

# Beaches on open coast (owner, 10 Dec 2026: "Add sandy beach and pier", for the Coast to Coast's finish at Roker).
# OpenStreetMap's coastline is the HIGH-water line: at Roker it runs along the foot of the promenade and the cliffs, 2-10 m
# up, and the sand below it lies inside the sea, where the lake bed is carved away under the water. So along open coast
# the sea's bed rises to a sloping strip of sand: BEACH_TOP above the water at the shore, BEACH_SLOPE down (dry for
# ~28 m), fading back into the bed by BEACH_W out. "Open" = a shore point (`_beach_shore`, on an 8 m grid of the sea)
# from which at least BEACH_OPEN of 24 rays run BEACH_RAY over water, and with no more than BEACH_CROWD of the ground
# round it sea: no beach in docks, the Wear's mouth or a marina (closed in), nor along a pier's sides (sea both ways).
BEACH_RES = 8.0
BEACH_RAY = 480.0
BEACH_OPEN = 0.25
BEACH_CROWD = 0.66
BEACH_TOP = 1.0
BEACH_SLOPE = 0.035
BEACH_W = 50.0


def _densify(p: np.ndarray, step: float) -> np.ndarray:
    out = [p[0]]
    for a, b in zip(p[:-1], p[1:]):
        L = float(np.hypot(*(b - a)))
        k = max(1, int(np.ceil(L / step)))
        t = (np.arange(1, k + 1) / k)[:, None]
        out.extend(a + (b - a) * t)
    return np.array(out)


def _densify_levels(p: np.ndarray, lv: np.ndarray, step: float) -> tuple[np.ndarray, np.ndarray]:
    """A line's points `step` apart at most, with its levels interpolated between them."""
    out, lo = [p[:1]], [lv[:1]]
    for k in range(len(p) - 1):
        L = float(np.hypot(*(p[k + 1] - p[k])))
        n = max(1, int(np.ceil(L / step)))
        t = np.arange(1, n + 1) / n
        out.append(p[k] + (p[k + 1] - p[k]) * t[:, None])
        lo.append(lv[k] + (lv[k + 1] - lv[k]) * t)
    return np.concatenate(out), np.concatenate(lo)


def channel_cut(H: np.ndarray, d: np.ndarray, R: np.ndarray, width: np.ndarray) -> np.ndarray:
    """The heights H with a stream's channel cut (CHANNEL_* above): d the distance to its line, R its ribbon's level
    there, width its mapped width. Pointwise, so tiles cut alone agree at their shared edges."""
    hw = width * 0.5 + RIBBON_PAD
    a, b, lo, hi = CHANNEL_D
    D = np.clip(a * width + b, lo, hi)
    r0 = np.maximum(0.5, width * 0.5 - 0.5)
    tg = R - D + CHANNEL_SLOPE * np.maximum(0.0, d - r0)
    cut = np.minimum(H - tg, np.minimum(CHANNEL_MAX, CHANNEL_SLOPE * (hw + CHANNEL_OUT - d)))
    return H - np.maximum(cut, 0.0)


class Channels:
    """The narrow waters' lines (points CHANNEL_STEP apart, with their ribbon levels and widths) and their carve."""

    def __init__(self, rivers):
        rows = []
        for rv in rivers:
            p, lv = _densify_levels(np.asarray(rv["pts"], float), np.asarray(rv["level"], float), CHANNEL_STEP)
            rows.append(np.column_stack([p, lv - EXPORT_DROP, np.full(len(p), float(rv["width"]))]))
        self.data = np.concatenate(rows) if rows else None
        self.tree = cKDTree(self.data[:, :2]) if rows else None
        self.reach = (float(self.data[:, 3].max()) * 0.5 + RIBBON_PAD + CHANNEL_OUT + CHANNEL_STEP) if rows else 0.0

    def carve(self, X, Z, H):
        if self.tree is None:
            return H
        pts = np.column_stack([np.ravel(X), np.ravel(Z)])
        d, idx = self.tree.query(pts, distance_upper_bound=self.reach, workers=_gpx.KD_WORKERS)
        ok = np.isfinite(d)
        if not ok.any():
            return H
        rd = self.data[idx[ok]]
        Hf = np.array(H, float).ravel()
        Hf[ok] = channel_cut(Hf[ok], d[ok], rd[:, 2], rd[:, 3])
        return Hf.reshape(np.shape(H))


def _seg_hit(p1, p2, q1, q2):
    """Intersection of segments p1-p2 and q1-q2 as (t along p, u along q), or None."""
    d1, d2 = p2 - p1, q2 - q1
    den = d1[0] * d2[1] - d1[1] * d2[0]
    if abs(den) < 1e-9:
        return None
    w = q1 - p1
    t = (w[0] * d2[1] - w[1] * d2[0]) / den
    u = (w[0] * d1[1] - w[1] * d1[0]) / den
    if 0.0 <= t <= 1.0 and 0.0 <= u <= 1.0:
        return t, u
    return None


class WaterFeatures:
    has_sea = False          # (set in __init__ when the map has the sea; defaults for worlds without map data)
    sea_level = None
    beach_tree = None

    def __init__(self, osm, raw_height, extent, log=print, route=None):
        self.lakes = []
        self.rivers = []
        self.river_data = None
        self.river_tree = None
        self.channels = Channels([])
        self._wide_data = None   # river_data's rivers SMALL_WIDTH and wider, and canals: the old carve's
        self._wide_tree = None
        self.bridges = []        # stone bridges where rivers / big streams pass under the road
        self._br_tree = None     # river points under bridges: the road embankment isn't filled there
        self._br_hw = None
        if not (osm and osm.available):
            return
        ex0, ez0, ex1, ez1 = extent
        for a in osm.areas:
            if a.cls != WATER or a.area < 400:
                continue
            outer = a.outer
            bx0 = min(r[:, 0].min() for r in outer)
            bx1 = max(r[:, 0].max() for r in outer)
            bz0 = min(r[:, 1].min() for r in outer)
            bz1 = max(r[:, 1].max() for r in outer)
            if bx1 < ex0 or bx0 > ex1 or bz1 < ez0 or bz0 > ez1:
                continue
            sea = getattr(a, "sea", None)
            if sea is not None:
                level = float(sea)          # the sea (coast.py): its level was chosen along the whole shore
            else:
                ring = np.concatenate([_densify(r, 12.0) for r in outer])
                hs = raw_height(ring[:, 0], ring[:, 1])
                level = float(np.percentile(hs, 12))
            self.lakes.append({"level": level, "outer": outer, "inner": a.inner, "bbox": (bx0, bz0, bx1, bz1),
                               "sea": sea is not None,
                               # the open sea itself (coast.add_sea's areas carry no map tags), not a dock / harbour basin
                               # or tidal river given its level (coast._tidal): only the sea gets beaches
                               "coast": sea is not None and getattr(a, "tags", None) is None})
        # the sea: landcover.weights puts beaches with the water bed (sand near the sea's level), build.py records the
        # level for the game, and `_beach_shore` finds the open coast that gets a beach
        seas = [lk["level"] for lk in self.lakes if lk["sea"]]
        self.has_sea = bool(seas)
        self.sea_level = min(seas) if seas else None
        self.beach_tree = None
        if seas:
            try:
                self._beach_shore(extent, log)
            except Exception as e:  # noqa: BLE001
                log(f"  Beaches: not worked out ({type(e).__name__}: {e})")
        all_pts = []
        for w in osm.waterways:
            if w.kind not in RIVER_WIDTH or len(w.pts) < 2:
                continue
            p = _densify(w.pts, 4.0)
            inside = (p[:, 0] > ex0) & (p[:, 0] < ex1) & (p[:, 1] > ez0) & (p[:, 1] < ez1)
            if not inside.any():
                continue
            h = raw_height(p[:, 0], p[:, 1])
            level = np.minimum.accumulate(gaussian_filter1d(h, 3, mode="nearest"))  # OSM ways point downstream
            width = RIVER_WIDTH[w.kind]
            try:
                if "width" in w.tags:
                    width = float(str(w.tags["width"]).split()[0])
            except ValueError:
                pass
            width = float(np.clip(width, 1.5, 60))
            self.rivers.append({"kind": w.kind, "pts": p, "level": level, "width": width,
                                "depth": RIVER_DEPTH[w.kind]})
        if route is not None and self.rivers:
            self._apply_route(route, log)
        # river_data / river_tree hold every river and stream: bridges, rail spans, track paths and house plots
        # look water up there. Only the old carve (carve() below) leaves the narrow ones to Channels.
        narrow, wide = [], []
        for rv in self.rivers:
            p = rv["pts"]
            all_pts.append(np.column_stack([p, rv["level"], np.full(len(p), rv["width"]), np.full(len(p), rv["depth"])]))
            if rv["width"] < SMALL_WIDTH and rv["kind"] != "canal":
                narrow.append(rv)         # (their channel: Channels, measured to the line)
            else:
                wide.append(all_pts[-1])
        self.channels = Channels(narrow)
        if all_pts:
            self.river_data = np.concatenate(all_pts)
            self.river_tree = cKDTree(self.river_data[:, :2])
        else:
            self.river_data = None
            self.river_tree = None
        self._wide_data = np.concatenate(wide) if wide else None
        self._wide_tree = cKDTree(self._wide_data[:, :2]) if wide else None
        log(f"  Water: {len(self.lakes)} lakes, {len(self.rivers)} rivers/streams")

    # ------------------------------------------------------------------
    def _beach_shore(self, extent, log):
        """Points along the sea's edge where the coast is open enough for a beach (see BEACH_* above): a KD-tree in
        self.beach_tree, or None."""
        from scipy.ndimage import uniform_filter
        ex0, ez0, ex1, ez1 = extent
        res = BEACH_RES
        nx, nz = int((ex1 - ex0) / res) + 1, int((ez1 - ez0) / res) + 1
        img = Image.new("L", (nx, nz), 0)
        d = ImageDraw.Draw(img)

        def px(r):
            return [((p[0] - ex0) / res + 0.5, (p[1] - ez0) / res + 0.5) for p in r]

        rings = []
        for lk in self.lakes:
            if lk["sea"]:
                for r in lk["outer"]:
                    d.polygon(px(r), fill=255)
                    if lk["coast"]:
                        rings.append(np.asarray(r, np.float64))
                for r in lk["inner"]:
                    d.polygon(px(r), fill=0)
        if not rings:
            return
        sea = np.asarray(img) > 0
        pts = np.concatenate([_densify(np.vstack([r, r[:1]]), res) for r in rings])
        ci = np.floor((pts[:, 0] - ex0) / res).astype(int)
        cj = np.floor((pts[:, 1] - ez0) / res).astype(int)
        ok = (ci >= 2) & (ci < nx - 2) & (cj >= 2) & (cj < nz - 2)
        pts, ci, cj = pts[ok], ci[ok], cj[ok]
        land_d = distance_transform_edt(sea) * res          # from each sea cell to the nearest land
        shore = land_d[cj, ci] <= 2.0 * res                 # (the rings also run round the land-cover box's edge)
        pts, ci, cj = pts[shore], ci[shore], cj[shore]
        if not len(pts):
            return
        ang = np.linspace(0.0, 2.0 * np.pi, 24, endpoint=False)
        steps = np.arange(2.0 * res, BEACH_RAY + 0.1, 2.0 * res)
        rx = pts[:, 0, None, None] + np.cos(ang)[None, :, None] * steps[None, None, :]
        rz = pts[:, 1, None, None] + np.sin(ang)[None, :, None] * steps[None, None, :]
        ri = np.floor((rx - ex0) / res).astype(int)
        rj = np.floor((rz - ez0) / res).astype(int)
        inside = (ri >= 0) & (ri < nx) & (rj >= 0) & (rj < nz)
        wet = np.ones(rx.shape, bool)                        # past the box's edge: taken as open water
        wet[inside] = sea[rj[inside], ri[inside]]
        wet[:, :, 0] = True                                  # the first step may still be on the shore's own land
        open_frac = wet.all(axis=2).mean(axis=1)
        crowd = uniform_filter(sea.astype(np.float32), size=11, mode="nearest")[cj, ci]
        good = (open_frac >= BEACH_OPEN) & (crowd <= BEACH_CROWD)
        if good.any():
            self.beach_tree = cKDTree(pts[good])
        import os
        if os.environ.get("VELOSCAPE_BEACH_DEBUG"):
            dbg = Image.fromarray(np.where(sea, 90, 200).astype(np.uint8)).convert("RGB")
            dd = ImageDraw.Draw(dbg)
            for (x, z), g in zip(pts, good):
                u, v = (x - ex0) / res, (z - ez0) / res
                dd.point((u, v), fill=(255, 220, 0) if g else (255, 0, 0))
            dbg.save(os.environ["VELOSCAPE_BEACH_DEBUG"])
        log(f"  Beaches: {int(good.sum())} of {len(pts)} shore points open coast (~{good.sum() * res / 1000:.1f} km "
            f"of sand below the high-water line)")

    def _apply_route(self, route, log):
        """Where water meets the road. Small streams stop short of it (no water and no channel within
        SMALL_CLEAR of the road edge), as if piped under. Anything wider runs under a stone bridge:
        the water is lowered to give headroom, and the bridge is recorded for the game to draw."""
        P = np.column_stack([route.x, route.z])
        tree = cKDTree(P)
        kept, cut = [], 0
        br_pts, br_hw = [], []
        for rv in self.rivers:
            p = rv["pts"]
            d, _, hw, _ = route.nearest(p[:, 0], p[:, 1], 80.0)
            if not np.isfinite(d).any():
                kept.append(rv)
                continue
            if rv["width"] < SMALL_WIDTH:
                keep = ~(d < hw + SMALL_CLEAR)
                if keep.all():
                    kept.append(rv)
                    continue
                cut += 1
                # Split into the runs that stay, dropping stubs under ~12 m (they read as puddles).
                edges = np.flatnonzero(np.diff(np.r_[0, keep.astype(np.int8), 0]))
                for a, b in zip(edges[::2], edges[1::2]):
                    if b - a >= 4:
                        kept.append({**rv, "pts": p[a:b], "level": rv["level"][a:b]})
                continue
            kept.append(rv)
            for br in self._crossings(rv, route, tree, P):
                self.bridges.append(br)
                # River points near the crossing: the road's embankment fill skips the channel here.
                cd = np.r_[0, np.cumsum(np.hypot(*np.diff(p, axis=0).T))]
                near = np.abs(cd - br.pop("_cd")) < br["s1"] - br["s0"] + 60.0
                if near.sum() >= 2:
                    q = _densify(p[near], 1.0)   # smooth channel walls (points 4 m apart scallop)
                    br_pts.append(q)
                    br_hw.append(np.full(len(q), rv["width"] / 2))
        self.rivers = kept
        if br_pts:
            self._br_tree = cKDTree(np.concatenate(br_pts))
            self._br_hw = np.concatenate(br_hw)
        self.bridges.sort(key=lambda b: b["s"])
        log(f"  Water at the road: {cut} small streams piped under, {len(self.bridges)} bridges")

    def _crossings(self, rv, route, tree, P):
        """Bridges where this river's line crosses the route (first pass only), lowering the water so
        there's headroom under the arch."""
        p = rv["pts"]
        seg = np.hypot(*np.diff(p, axis=0).T)
        cd = np.r_[0, np.cumsum(seg)]
        found = []
        for k in range(len(p) - 1):
            mid = (p[k] + p[k + 1]) / 2
            for i in tree.query_ball_point(mid, r=seg[k] / 2 + SPACING + 0.5):
                for j in (i - 1, i):
                    if j < 0 or j + 1 >= len(P) or route.duplicate[j] > 0.5:
                        continue
                    hit = _seg_hit(P[j], P[j + 1], p[k], p[k + 1])
                    if hit is None:
                        continue
                    t, u = hit
                    s = (j + t) * SPACING
                    if any(abs(s - f["s"]) < 3.0 for f in found):
                        continue
                    dr = (P[j + 1] - P[j]) / max(np.hypot(*(P[j + 1] - P[j])), 1e-6)
                    dw = (p[k + 1] - p[k]) / max(seg[k], 1e-6)
                    sin_a = max(abs(dr[0] * dw[1] - dr[1] * dw[0]), 0.35)
                    road_y = float(route.y[j] + t * (route.y[j + 1] - route.y[j]))
                    width, depth = rv["width"], rv["depth"]
                    # Headroom: the water surface (level - 0.3) sits this far under the road.
                    cap = road_y - (2.2 + 0.08 * width) + 0.3
                    c_d = cd[k] + u * seg[k]
                    lv = rv["level"]
                    lv = np.where(cd < c_d, np.minimum(lv, cap + 0.06 * (c_d - cd)), np.minimum(lv, cap))
                    rv["level"] = np.minimum.accumulate(lv)
                    level_c = float(np.interp(c_d, cd, rv["level"]))
                    a = (width / 2 + 0.6) / sin_a           # half the arch opening, along the road
                    half = a + BRIDGE_WING
                    found.append({
                        "s": round(s, 2), "s0": round(max(s - half, 0.0), 2),
                        "s1": round(min(s + half, (route.n - 1) * SPACING), 2), "a": round(a, 2),
                        "water_y": round(level_c - 0.3, 2), "bed_y": round(level_c - depth, 2),
                        "road_y": round(road_y, 2), "width": width, "kind": rv["kind"], "_cd": c_d,
                    })
        return found

    def bridge_relief(self, X, Z):
        """0..1: how far a point is inside a river channel under a bridge, where the road embankment
        must not be filled in (1 in the channel, fading out over its banks)."""
        if self._br_tree is None:
            return None
        d, idx = self._br_tree.query(np.column_stack([X.ravel(), Z.ravel()]), distance_upper_bound=40.0, workers=_gpx.KD_WORKERS)
        out = np.zeros(d.shape)
        ok = np.isfinite(d)
        hw = self._br_hw[idx[ok]]
        out[ok] = 1.0 - smoothstep(hw + 0.5, hw + 3.0, d[ok])
        return out.reshape(X.shape)

    def on_bridge(self, s):
        """True for route distances on a bridge (parapets there instead of roadside boundaries)."""
        s = np.asarray(s, dtype=np.float64)
        out = np.zeros(s.shape, bool)
        for b in self.bridges:
            out |= (s >= b["s0"] - 1.0) & (s <= b["s1"] + 1.0)
        return out

    # ------------------------------------------------------------------
    def lake_mask(self, x0, z0, res, nx, nz, want_sea=False):
        """Mask (bool) and level map for lakes on a grid (want_sea: and a mask of the sea's part)."""
        if not self.lakes:
            return (None, None, None) if want_sea else (None, None)
        x1, z1 = x0 + nx * res, z0 + nz * res
        level_img = None
        mask_img = Image.new("L", (nx, nz), 0)
        levels = np.zeros((nz, nx), dtype=np.float32)
        seam = np.zeros((nz, nx), bool)
        md = ImageDraw.Draw(mask_img)
        any_hit = False

        def px(p):
            return [((pt[0] - x0) / res + 0.5, (pt[1] - z0) / res + 0.5) for pt in p]

        for k, lk in enumerate(self.lakes):
            bx0, bz0, bx1, bz1 = lk["bbox"]
            if bx1 < x0 or bx0 > x1 or bz1 < z0 or bz0 > z1:
                continue
            any_hit = True
            m = Image.new("L", (nx, nz), 0)
            d = ImageDraw.Draw(m)
            for r in lk["outer"]:
                d.polygon(px(r), fill=255)
            for r in lk["inner"]:
                d.polygon(px(r), fill=0)
            arr = np.asarray(m) > 0
            levels[arr] = lk["level"]
            seam[arr] = lk.get("coast", False)
            mask_img.paste(255, mask=m)
        del level_img, md
        if not any_hit:
            return (None, None, None) if want_sea else (None, None)
        if want_sea:
            return np.asarray(mask_img) > 0, levels, seam
        return np.asarray(mask_img) > 0, levels

    def carve(self, X, Z, T):
        res = float(X[0, 1] - X[0, 0])
        x0, z0 = float(X[0, 0]), float(Z[0, 0])
        nz, nx = X.shape
        H = T.copy()
        mask, levels, seam = self.lake_mask(x0, z0, res, nx, nz, want_sea=True)
        if mask is not None and mask.any():
            din = distance_transform_edt(mask) * res
            bed = levels - np.clip(din * 0.12, 0.4, 4.0)
            H = np.where(mask, np.minimum(H, bed), H)
            if self.beach_tree is not None:
                # open coast: the bed rises to a beach below the high-water line (BEACH_* above)
                near = mask & seam & (din < BEACH_W)     # (seam: the open sea only, lake_mask want_sea)
                if near.any():
                    dn = din[near]
                    dd, _ = self.beach_tree.query(np.column_stack([X[near], Z[near]]), distance_upper_bound=BEACH_W + 30.0)
                    # only where the NEAREST shore is open coast (good points lie 8 m apart along it, so then dd is
                    # within ~4 m of dn); a basin beside the open coast keeps its water
                    wgt = (1.0 - smoothstep(dn + 5.0, dn + 12.0, dd)) * (1.0 - smoothstep(0.6 * BEACH_W, BEACH_W, dn))
                    hb = levels[near] + BEACH_TOP - dn * BEACH_SLOPE
                    cur = H[near]
                    H[near] = cur + (np.maximum(cur, hb) - cur) * wgt
            # Raise a thin bank just outside the shore so water doesn't spill visually.
            dout, (ri, ci) = distance_transform_edt(~mask, return_indices=True)
            dout = dout * res
            near_lvl = levels[ri, ci]
            band = (~mask) & (dout < 6)
            H = np.where(band, np.maximum(H, near_lvl + 0.25 * (1 - dout / 6)), H)
        if self._wide_tree is not None:
            pts = np.column_stack([X.ravel(), Z.ravel()])
            d, idx = self._wide_tree.query(pts, distance_upper_bound=40.0, workers=_gpx.KD_WORKERS)
            ok = np.isfinite(d)
            if ok.any():
                rd = self._wide_data[idx[ok]]
                dd = d[ok]
                half = rd[:, 3] / 2
                level, depth = rd[:, 2], rd[:, 4]
                target = level - depth * (1 - smoothstep(half * 0.5, half, dd))
                bank = smoothstep(half, half + 3.0 + half * 0.3, dd)
                Hf = H.ravel()
                cur = Hf[ok]
                new = np.minimum(cur, target + (cur - target) * bank)
                Hf[ok] = new
                H = Hf.reshape(H.shape)
        H = self.channels.carve(X, Z, H)
        return H

    def export(self, route_tree=None, reach=None):
        """Lakes and rivers for the game. With route_tree + reach, only water within reach of the
        route is kept (lakes touching the corridor whole; rivers cut to their runs inside it)."""
        def ring(r):
            return np.round(r, 1).tolist()

        def near(p):
            if route_tree is None:
                return np.ones(len(p), bool)
            d, _ = route_tree.query(p[:, :2], distance_upper_bound=reach)
            return np.isfinite(d)

        lakes = [l for l in self.lakes if any(near(np.asarray(r)).any() for r in l["outer"])]
        rivers = []
        for r in self.rivers:
            pts = np.column_stack([r["pts"], r["level"] - EXPORT_DROP])
            keep = near(pts)
            edges = np.flatnonzero(np.diff(np.r_[0, keep.astype(np.int8), 0]))
            for a, b in zip(edges[::2], edges[1::2]):
                if b - a >= 2:
                    rivers.append({"kind": r["kind"], "width": r["width"], "pts": np.round(pts[a:b], 2).tolist()})
        return {
            "lakes": [{"level": round(l["level"], 2), "outer": [ring(r) for r in l["outer"]],
                       "inner": [ring(r) for r in l["inner"]], **({"sea": True} if l.get("sea") else {})}
                      for l in lakes],
            "rivers": rivers,
        }
