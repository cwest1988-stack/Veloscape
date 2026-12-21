"""Keep houses, barns, crags, rocks, trees, bushes, lawn and field boundaries out of the water the game draws (backlog
V-013; Chris, 19 Dec 2026: "i saw a house in the canal on my so route").

The game (game_hd2d/scripts/water.gd) draws a river, canal or stream as a flat ribbon width / 2 + GAME_PAD each side of
its line, and a lake or the sea flat inside its outer rings (inner rings are islands, dry). A building also keeps a
strip of bank clear past that edge (CLEARANCE: the towpath beside a canal, the bank top by a river or stream; V-014's
bank walls stand on it). The game keeps the same numbers in game_hd2d/scripts/water_map.gd (tests/test_water_clear.py
checks they match) and leaves out what worlds built before this put in the water.

A house is tested with the ground it takes in the game whichever way that draws it (plot_quad): the kit model with its
front garden to the pavement, or the Voxel Village plot fitted to its card as the game fits one (voxel_houses.gd
plot_fit) for every plot model of its set (assets/models_voxel, measured from the models' own files: voxel_models).

A lake counts only for what stands less than ABOVE over its level (the game's rule: river-bank "lakes" on a hillside lie
under the ground), and water.gd draws it over its islands too, so an island is dry only for what stands at or above
the lake's level. Heights are optional: without one a lake counts everywhere inside its outline and an island is dry.

Measured to the line between a river's points (rivers are densified to 4 m; longer pieces are split here), never to
the nearest point only. Nothing here draws random numbers.
"""
from __future__ import annotations

import glob
import json
import os
import struct

import numpy as np
from scipy.spatial import cKDTree

from . import houses as hs

GAME_PAD = 0.6       # m: water.gd draws a river ribbon this far past half its width on each side
CLEARANCE = {"canal": 3.6, "river": 3.2, "stream": 2.9, "lake": 0.5}   # m of bank kept clear past the drawn edge (V-014: canal coping + towpath / grass edge; river and stream: the room their walls take at a road crossing, kept along their natural banks too, where bushes and fences stand)
ABOVE = 2.0          # m: what stands more than this over a lake's level is not in it (game water_map.gd ABOVE)
PLOT_MIN = 0.75      # the game shrinks a voxel plot wider than its house (+ garage) to 75% at most (voxel_houses.gd)
PIECE = 4.0          # m: river lines are cut into pieces no longer than this
# Without the voxel models (assets/models_voxel missing): plots this deep from their front edge, this much wider each
# side than the house and its garage
VOXEL_DEPTH = {"shop": 14.0, "pub": 14.0, "church": 19.0}
VOXEL_DEPTH_HOUSE = 17.0
PLOT_SIDE = 0.25
# The game's voxel sets (voxel_houses.gd model_lists / SETS): set -> the folders of assets/models_voxel it deals from
VOXEL_SETS = {"terrace": ("terrace",), "semi": ("semi",), "detached": ("detached",), "bungalow": ("bungalow",),
              "cottage": ("cottage",), "cottage_row": ("cottage_row",), "church": ("church",), "pub": ("pub",),
              "shop": ("shop", "store"), "flats": ("school", "apartment")}
VOXEL_ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "assets",
                          "models_voxel")


def glb_box(path):
    """(min, max) corners (x, y, z) of a glTF binary model: its meshes' POSITION bounds through the node transforms
    (Godot's box of the same model, models.gd _read_mesh)."""
    with open(path, "rb") as f:
        b = f.read()
    js = json.loads(b[20:20 + struct.unpack_from("<I", b, 12)[0]])
    lo, hi = np.full(3, np.inf), np.full(3, -np.inf)

    def node_m(n):
        if "matrix" in n:
            return np.array(n["matrix"], np.float64).reshape(4, 4).T
        x, y, z, w = n.get("rotation", (0.0, 0.0, 0.0, 1.0))
        R = np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                      [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                      [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])
        M = np.eye(4)
        M[:3, :3] = R @ np.diag(n.get("scale", (1.0, 1.0, 1.0)))
        M[:3, 3] = n.get("translation", (0.0, 0.0, 0.0))
        return M

    def walk(i, M):
        nonlocal lo, hi
        n = js["nodes"][i]
        M = M @ node_m(n)
        if "mesh" in n:
            for pr in js["meshes"][n["mesh"]]["primitives"]:
                a = js["accessors"][pr["attributes"]["POSITION"]]
                mn, mx = a["min"], a["max"]
                C = np.array([[x, y, z, 1.0] for x in (mn[0], mx[0]) for y in (mn[1], mx[1]) for z in (mn[2], mx[2])])
                W = (M @ C.T).T[:, :3]
                lo, hi = np.minimum(lo, W.min(0)), np.maximum(hi, W.max(0))
        for c in n.get("children", []):
            walk(c, M)

    for r in js["scenes"][js.get("scene", 0)]["nodes"]:
        walk(r, np.eye(4))
    return lo, hi


_voxel = None


def voxel_models():
    """set -> [(x0, x1, z0, z1)]: the box of each plot model the game deals from it (empty without assets/models_voxel)."""
    global _voxel
    if _voxel is None:
        _voxel = {}
        for name, dirs in VOXEL_SETS.items():
            boxes = []
            for d in dirs:
                for f in sorted(glob.glob(os.path.join(VOXEL_ROOT, d, "*.glb"))):
                    try:
                        lo, hi = glb_box(f)
                    except (OSError, ValueError, KeyError, IndexError, struct.error):
                        continue
                    if np.isfinite(lo).all() and hi[0] > lo[0] and hi[2] > lo[2]:
                        boxes.append((float(lo[0]), float(hi[0]), float(lo[2]), float(hi[2])))
            _voxel[name] = boxes
    return _voxel


def voxel_set(card):
    """The voxel set the game draws a kit card's houses from (voxel_houses.gd plot_sources), or None (garages: none)."""
    kind, _, folder = str(card.get("type", "")).partition(":")
    kind = kind[len("house_"):] if kind.startswith("house_") else str(card.get("kind", ""))
    if kind == "cottage":
        return "cottage_row" if "row" in folder else "cottage"
    return kind if kind in VOXEL_SETS else None


def voxel_depth(kind) -> float:
    """m from a plot's front edge (the back of the pavement) to the back of the deepest voxel plot of a kind of house."""
    names = ("cottage", "cottage_row") if kind == "cottage" else (str(kind),)
    deep = [z1 - z0 for n in names for (_, _, z0, z1) in voxel_models().get(n, [])]
    return max(deep) if deep else VOXEL_DEPTH.get(str(kind), VOXEL_DEPTH_HOUSE)


def plot_extent(card):
    """(x0, x1, front, back) of the ground a house of this card takes in the game, in its frame from the middle of its
    front edge (x along the front, front: m towards the road, back: m away from it): the kit model with its garage beside
    it and its front garden to the pavement, and every Voxel Village plot of its set as voxel_houses.gd plot_fit fits
    one to the card (front edge on the card's front, centred, shrunk to fit its house and garage, PLOT_MIN at most)."""
    want = float(card["width"]) + (hs.GARAGE_SPACE if card.get("garage") else 0.0)
    x0, x1 = -want / 2, want / 2
    front = max(hs.model_front(card), 0.0)
    back = float(card["depth"])
    vset = voxel_set(card)
    boxes = voxel_models().get(vset, []) if vset else []
    if boxes:
        gfront = float(card.get("front", 0.0))       # (the game's own default)
        front = max(front, gfront)
        for (bx0, bx1, bz0, bz1) in boxes:
            sc = min(max((want if want > 0 else bx1 - bx0) / (bx1 - bx0), PLOT_MIN), 1.0)
            x0, x1 = min(x0, sc * bx0), max(x1, sc * bx1)
            back = max(back, sc * (bz1 - bz0) - gfront)
    elif vset:
        x0, x1 = x0 - PLOT_SIDE, x1 + PLOT_SIDE
        back = max(back, voxel_depth(card.get("kind") or vset) - front)
    return x0, x1, front, back


def plot_quad(card, front_mid, xdir, zdir) -> np.ndarray:
    """The ground a house model takes in the game (plot_extent): 4 corners (x, z). front_mid: the middle of the house's
    front edge, xdir: along its front (the model's +x), zdir: the way it faces (to its front garden)."""
    front_mid, xdir, zdir = (np.asarray(v, np.float64) for v in (front_mid, xdir, zdir))
    x0, x1, front, back = plot_extent(card)
    f, b = front_mid + zdir * front, front_mid - zdir * back
    return np.array([f + xdir * x0, f + xdir * x1, b + xdir * x1, b + xdir * x0])


_fringe = None


def fringe_extent():
    """(half width, reach towards the road, reach away from it) of the biggest ground a village-edge house takes in
    the game, from the middle of its front edge: scatter._fringe_houses builds a cottage, bungalow or detached model
    there (plot_extent; either way round along the road), or without models a plain house up to 13 x 9 m behind that
    line."""
    global _fringe
    if _fringe is None:
        half, fwd, back = 6.5, 0.0, 9.0
        models = hs.load_models()
        for kind in ("cottage", "bungalow", "detached"):
            for card in models.get(kind) or []:
                x0, x1, front, bk = plot_extent(card)
                half = max(half, -x0, x1)
                fwd = max(fwd, front)
                back = max(back, bk)
        _fringe = (half, fwd, back)
    return _fringe


def _pt_seg(p, a, b):
    """Distance from points p to segments a-b (arrays broadcast, last axis x, z)."""
    ab = b - a
    l2 = np.maximum((ab * ab).sum(-1), 1e-12)
    t = np.clip(((p - a) * ab).sum(-1) / l2, 0.0, 1.0)
    q = a + ab * t[..., None]
    return np.hypot(p[..., 0] - q[..., 0], p[..., 1] - q[..., 1])


def _cross(o, a, b):
    return (a[..., 0] - o[..., 0]) * (b[..., 1] - o[..., 1]) - (a[..., 1] - o[..., 1]) * (b[..., 0] - o[..., 0])


def _seg_seg(a1, b1, a2, b2):
    """Distance between segments a1-b1 and a2-b2 (broadcast): 0 where they cross."""
    d = np.minimum(np.minimum(_pt_seg(a1, a2, b2), _pt_seg(b1, a2, b2)),
                   np.minimum(_pt_seg(a2, a1, b1), _pt_seg(b2, a1, b1)))
    o1, o2 = _cross(a1, b1, a2), _cross(a1, b1, b2)
    o3, o4 = _cross(a2, b2, a1), _cross(a2, b2, b1)
    return np.where((o1 * o2 < 0) & (o3 * o4 < 0), 0.0, d)


def _in_ring(P, ring):
    """Points P (n, 2) inside the closed ring (m, 2) (crossing count)."""
    P = np.asarray(P, np.float64)
    ring = np.asarray(ring, np.float64)[:, :2]
    out = np.zeros(len(P), bool)
    if len(ring) < 3 or not len(P):
        return out
    a, b = ring, np.roll(ring, -1, axis=0)
    for k in range(0, len(P), 2048):           # (in chunks: the sea's rings have thousands of points)
        p = P[k:k + 2048, None, :]
        ay, by = a[None, :, 1], b[None, :, 1]
        cross = (ay > p[..., 1]) != (by > p[..., 1])
        x = a[None, :, 0] + (p[..., 1] - ay) * (b[None, :, 0] - a[None, :, 0]) / np.where(by == ay, 1e-12, by - ay)
        out[k:k + 2048] = ((cross & (p[..., 0] < x)).sum(1) % 2) == 1
    return out


def _in_quad(P, quad):
    """Points P (n, 2) inside the convex quad (4, 2), either winding."""
    s = np.stack([_cross(quad[k], quad[(k + 1) % 4], P) for k in range(4)], 1)
    return (s >= 0).all(1) | (s <= 0).all(1)


class WaterClear:
    """The water the game draws, for keeping things out of it. rivers: [{"kind", "width", "pts": (n, 2+)}],
    lakes: [{"level", "outer": [rings], "inner": [rings]}] (water.WaterFeatures' own lists)."""

    def __init__(self, rivers=(), lakes=()):
        A, B, hw, clr = [], [], [], []
        for rv in rivers:
            p = np.asarray(rv["pts"], np.float64)
            if p.ndim != 2 or len(p) < 2:
                continue
            p = p[:, :2]
            # pieces no longer than PIECE, so the nearest midpoints find the nearest piece
            seg = np.hypot(*(p[1:] - p[:-1]).T)
            k = np.maximum(np.ceil(seg / PIECE).astype(int), 1)
            f = np.concatenate([np.arange(n) / n for n in k])
            i = np.repeat(np.arange(len(seg)), k)
            a = p[i] + (p[i + 1] - p[i]) * f[:, None]
            b = np.vstack([a[1:], p[-1:]])
            A.append(a)
            B.append(b)
            hw.append(np.full(len(a), float(rv["width"]) / 2))
            clr.append(np.full(len(a), CLEARANCE.get(rv.get("kind"), CLEARANCE["river"])))
        self.a = np.vstack(A) if A else np.zeros((0, 2))
        self.b = np.vstack(B) if B else np.zeros((0, 2))
        self.hw = np.concatenate(hw) if hw else np.zeros(0)       # the river's own half width (to its real bank)
        self.clr = np.concatenate(clr) if clr else np.zeros(0)
        self.tree = cKDTree((self.a + self.b) / 2) if len(self.a) else None
        self.reach = float((self.hw + self.clr).max()) + GAME_PAD if len(self.hw) else 0.0
        self.lakes = []
        for lk in lakes:
            outer = [np.asarray(r, np.float64)[:, :2] for r in lk.get("outer", []) if len(r) >= 3]
            if not outer:
                continue
            inner = [np.asarray(r, np.float64)[:, :2] for r in lk.get("inner", []) if len(r) >= 3]
            rings = outer + inner
            allp = np.vstack(outer)
            self.lakes.append({"outer": outer, "inner": inner, "box": (*allp.min(0), *allp.max(0)),
                               "level": float(lk.get("level", np.nan)),
                               "ea": np.vstack(rings), "eb": np.vstack([np.roll(r, -1, axis=0) for r in rings])})

    @classmethod
    def of(cls, water):
        """The one for a water.WaterFeatures (made once, kept on it); None without water."""
        if water is None or not (getattr(water, "rivers", None) or getattr(water, "lakes", None)):
            return None
        wc = getattr(water, "_water_clear", None)
        if wc is None:
            wc = cls(water.rivers, water.lakes)
            water._water_clear = wc
        return wc

    def empty(self) -> bool:
        return self.tree is None and not self.lakes

    # -- points ---------------------------------------------------------------------------------------------------
    def river_gap(self, x, z, upper=60.0):
        """Per point: how far past the nearest river's real bank (distance to its line - width / 2; negative inside),
        inf where no river is within `upper` m."""
        P = np.column_stack([np.asarray(x, np.float64), np.asarray(z, np.float64)])
        gap = np.full(len(P), np.inf)
        if self.tree is None or not len(P):
            return gap
        k = min(16, len(self.a))
        _, idx = self.tree.query(P, k=k, distance_upper_bound=upper + PIECE)
        idx = idx.reshape(len(P), k)
        for j in range(k):
            ok = idx[:, j] < len(self.a)
            if not ok.any():
                continue
            i = idx[ok, j]
            gap[ok] = np.minimum(gap[ok], _pt_seg(P[ok], self.a[i], self.b[i]) - self.hw[i])
        return gap

    def in_lake(self, x, z, grow=0.0, y=None):
        """Per point: in a lake or the sea (outer ring, not an island), or within `grow` m of its shore. y (optional, per
        point): what stands there; a lake counts below its level + ABOVE, an island is water below the lake's level."""
        P = np.column_stack([np.asarray(x, np.float64), np.asarray(z, np.float64)])
        Y = None if y is None else np.broadcast_to(np.asarray(y, np.float64), (len(P),))
        hit = np.zeros(len(P), bool)
        for lk in self.lakes:
            x0, z0, x1, z1 = lk["box"]
            m = (P[:, 0] >= x0 - grow) & (P[:, 0] <= x1 + grow) & (P[:, 1] >= z0 - grow) & (P[:, 1] <= z1 + grow) & ~hit
            lv = lk["level"]
            if Y is not None and np.isfinite(lv):
                m &= Y < lv + ABOVE
            if not m.any():
                continue
            Q = P[m]
            wet = np.zeros(len(Q), bool)
            for r in lk["outer"]:
                wet |= _in_ring(Q, r)
            dry = np.ones(len(Q), bool) if Y is None or not np.isfinite(lv) else Y[m] >= lv   # (islands drawn over)
            for r in lk["inner"]:
                wet &= ~(_in_ring(Q, r) & dry)
            if grow > 0:
                for k in range(0, len(Q), 512):
                    d = _pt_seg(Q[k:k + 512, None, :], lk["ea"][None], lk["eb"][None]).min(1)
                    wet[k:k + 512] |= d <= grow
            hit[np.flatnonzero(m)] = wet
        return hit

    def points_clear(self, x, z, extra=0.0, y=None):
        """Per point: outside the drawn water by more than `extra` m (a number or one a point): crags, rocks, trees,
        bushes, boundary pieces. y (optional, per point): its base, for the lakes' height rule (in_lake); rivers count
        at any height."""
        x = np.asarray(x, np.float64)
        extra = np.broadcast_to(np.asarray(extra, np.float64), x.shape)
        ok = self.river_gap(x, z) > GAME_PAD + extra
        if self.lakes and ok.any():
            i = np.flatnonzero(ok)
            g = float(extra.max()) if len(extra) else 0.0
            yi = None if y is None else np.broadcast_to(np.asarray(y, np.float64), x.shape)[i]
            ok[i] = ~self.in_lake(x[i], np.asarray(z, np.float64)[i], g, yi)
        return ok

    # -- footprints -----------------------------------------------------------------------------------------------
    def quad_clear(self, quad, extra=0.0, clearance=True, y=None) -> bool:
        """A footprint (4 corners, convex) clear of the drawn water: of each river by its kind's CLEARANCE (when
        `clearance`) + `extra` past its drawn edge, of each lake by CLEARANCE["lake"] + `extra` past its shore. y
        (optional): its base; a lake counts below its level + ABOVE, and its islands are water below its level."""
        q = np.asarray(quad, np.float64)[:, :2]
        if self.tree is not None:
            c = q.mean(0)
            rad = float(np.hypot(*(q - c).T).max())
            idx = self.tree.query_ball_point(c, rad + self.reach + extra + PIECE)
            if idx:
                i = np.asarray(idx)
                need = self.hw[i] + GAME_PAD + extra + (self.clr[i] if clearance else 0.0)
                a, b = self.a[i], self.b[i]
                d = np.min([_seg_seg(q[k][None], q[(k + 1) % 4][None], a, b) for k in range(4)], axis=0)
                if (d <= need).any() or _in_quad(a, q).any():
                    return False
        if self.lakes:
            g = (CLEARANCE["lake"] if clearance else 0.0) + extra
            qx0, qz0 = q.min(0) - g
            qx1, qz1 = q.max(0) + g
            for lk in self.lakes:
                x0, z0, x1, z1 = lk["box"]
                if qx1 < x0 or qx0 > x1 or qz1 < z0 or qz0 > z1:
                    continue
                lv = lk["level"]
                if y is not None and np.isfinite(lv) and y >= lv + ABOVE:
                    continue
                wet = np.zeros(4, bool)
                for r in lk["outer"]:
                    wet |= _in_ring(q, r)
                if y is None or not np.isfinite(lv) or y >= lv:          # (below its level, an island is under it)
                    for r in lk["inner"]:
                        wet &= ~_in_ring(q, r)
                if wet.any():
                    return False
                ea, eb = lk["ea"], lk["eb"]
                near = ~((np.maximum(ea[:, 0], eb[:, 0]) < qx0) | (np.minimum(ea[:, 0], eb[:, 0]) > qx1)
                         | (np.maximum(ea[:, 1], eb[:, 1]) < qz0) | (np.minimum(ea[:, 1], eb[:, 1]) > qz1))
                if near.any():
                    a, b = ea[near], eb[near]
                    d = np.min([_seg_seg(q[k][None], q[(k + 1) % 4][None], a, b) for k in range(4)], axis=0)
                    if (d <= g).any() or _in_quad(a, q).any():
                        return False
        return True
