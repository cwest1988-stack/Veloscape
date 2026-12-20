"""Side roads meeting the route, built to look like UK junctions.

Every OSM road, farm track or driveway that leaves the route becomes an *arm*:
  - its centreline from the junction outward, with road heights that blend from the route's level
    into the terrain,
  - a bell-mouth: kerb fillets where its edges meet the route's edge (radius 6 m on minor roads,
    9 m where a B-road or bigger is involved, about 2 m for tracks and driveways),
  - where the roadside walls stop, curve round the corner and follow the side road (or, for tracks
    and driveways, a gateway with stone posts),
  - markings: a double dashed give-way line and a give-way triangle on the side road, the main
    road's edge line broken across the mouth, and long-dash hazard centre lines either side.
The game draws the arm surfaces from junctions.zf32 (see `export`).
"""
from __future__ import annotations

import math
import os
from dataclasses import dataclass, field

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import gaussian_filter1d
from scipy.spatial import cKDTree

from . import gpx as _gpx

from .gpx import SPACING
from .noise import smoothstep
from .osm import COBBLE_SURFACES, GRAVEL_SURFACES, HIGHWAY_HALF_WIDTH

ROAD_RANK = {"motorway": 9, "motorway_link": 8, "trunk": 8, "trunk_link": 7, "primary": 7, "primary_link": 6,
             "secondary": 6, "secondary_link": 5, "tertiary": 5, "tertiary_link": 4, "unclassified": 4, "road": 4,
             "residential": 3, "living_street": 2, "service": 1, "track": 0}
ACCESS = ("service", "track")
ARM_LEN = {"road": 110.0, "access": 18.0}
SIDE_KERB_R = 2.0                 # m: kerb radius where a side road meets the main road (near square)
SIDE_HW = (2.6, 3.2)              # m: half width of every map side road (a normal two-lane road)
SQUARE_WITHIN = 25.0              # degrees: a side road further off square than this has its mouth squared
WALL_ALONG_ARM = 40.0             # metres of wall/fence that follow the side road
OFF = {"wall": 2.6, "fence": 2.1, "hedge": 3.2, "wire": 2.0, "wall_low": 2.3}  # boundary centre beyond the road edge (~2 m verge)
ARM_GRADE = 0.10                  # steepest a side road climbs or drops away from the junction. It was 16%: the
                                  # terrain is kept under the lowest road point within ~3 m (ceiling.py), so a
                                  # ramp that steep stood 0.5-0.8 m proud of the ground, more than its verge hides
SKIRT_DROP = 0.9                  # m the verge column outside each edge folds down. The ground beside a sloping
                                  # arm sits 0.5-0.7 m below it (ceiling reach x gradient); at 0.45 m the edge hung
                                  # in the air along 17-19% of the side roads
COLS = 7                          # verge skirt, 5 across the carriageway, verge skirt
STRIDE = 8                        # x, y, z, u, w, dm, um, skirt


def _densify(p, step):
    out = [p[0]]
    for a, b in zip(p[:-1], p[1:]):
        L = float(np.hypot(*(b - a)))
        if L < 1e-6:
            continue
        k = max(1, int(math.ceil(L / step)))
        out.extend(a + (b - a) * (np.arange(1, k + 1) / k)[:, None])
    return np.array(out)


ARM_BEND_R = 12.0      # m: the tightest bend from a squared mouth into the map's line
MOUTH_SLANT = 15.0     # degrees: a squared mouth leans this far towards the way the road really goes


def _bend_to_line(P0, e0, pts, k_from, ok=None):
    """A smooth way from P0 (heading e0, a unit vector) onto the polyline pts at or after index k_from:
    a Hermite curve to the first point of pts reachable with one bend no tighter than ARM_BEND_R (an S
    only over 25 m or more), points every ~1 m, then the rest of pts. ok(curve) may refuse a curve (one
    that comes back to the road). None when nothing fits. (A squared mouth used to run straight into the
    map's line: a sharp kink or a hook where the road really left at a shallow angle, New file 1 km 2.33 /
    2.65.)"""
    n = len(pts)
    if os.environ.get("VELOSCAPE_NO_ARM_BEND"):      # testing: the old straight stub
        return None
    for m in range(max(int(k_from), 1), n - 1):
        tm = pts[min(m + 3, n - 1)] - pts[max(m - 3, 0)]
        tm = tm / (np.linalg.norm(tm) + 1e-9)
        c = pts[m] - P0
        L = float(np.linalg.norm(c))
        if L < 4.0 or float(np.dot(c, e0)) < 0.3 * L:
            continue
        cu = c / L
        th = math.acos(float(np.clip(np.dot(e0, tm), -1.0, 1.0)))
        if th > math.radians(100.0):
            continue
        cr0 = float(e0[0] * cu[1] - e0[1] * cu[0])
        cr1 = float(cu[0] * tm[1] - cu[1] * tm[0])
        if cr0 * cr1 < 0.0 and th > math.radians(8.0) and L < 25.0:
            continue
        if th > 1e-3 and L / (2.0 * math.sin(th / 2.0)) < ARM_BEND_R:
            continue
        k = L * 0.55
        u = np.linspace(0.0, 1.0, max(2, int(math.ceil(L))) + 1)[:, None]
        curve = ((2 * u ** 3 - 3 * u ** 2 + 1) * P0 + (u ** 3 - 2 * u ** 2 + u) * k * e0
                 + (-2 * u ** 3 + 3 * u ** 2) * pts[m] + (u ** 3 - u ** 2) * k * tm)
        if ok is not None and not ok(curve):
            continue
        return np.vstack([curve, pts[m + 1:]])
    return None


def _resample(P, m):
    seg = np.hypot(*np.diff(P, axis=0).T)
    cum = np.concatenate([[0.0], np.cumsum(seg)])
    f = np.linspace(0.0, cum[-1], m)
    return np.column_stack([np.interp(f, cum, P[:, 0]), np.interp(f, cum, P[:, 1])])


def _intersect(p, d, q, e):
    M = np.array([[d[0], -e[0]], [d[1], -e[1]]])
    if abs(np.linalg.det(M)) < 1e-6:
        return None
    a, _ = np.linalg.solve(M, q - p)
    return p + d * a


def _fillet(C, d1, d2, r, step=0.6):
    """Arc of radius r tangent to the rays C + d1*t and C + d2*t: (T1, T2, points T1..T2)."""
    phi = math.acos(float(np.clip(np.dot(d1, d2), -0.995, 0.995)))
    dt = r / math.tan(phi / 2)
    T1, T2 = C + d1 * dt, C + d2 * dt
    bis = (d1 + d2) / (np.linalg.norm(d1 + d2) + 1e-9)
    O = C + bis * (r / math.sin(phi / 2))
    a1 = math.atan2(T1[1] - O[1], T1[0] - O[0])
    a2 = math.atan2(T2[1] - O[1], T2[0] - O[0])
    da = (a2 - a1 + math.pi) % (2 * math.pi) - math.pi
    m = max(2, int(abs(da) * r / step) + 1)
    ang = a1 + da * np.linspace(0, 1, m)
    return T1, T2, O + r * np.column_stack([np.cos(ang), np.sin(ang)])


def _route_point(route, s):
    f = float(np.clip(s / SPACING, 0, route.n - 1.001))
    i = int(f)
    t = f - i
    return np.array([route.x[i] + (route.x[i + 1] - route.x[i]) * t, route.z[i] + (route.z[i + 1] - route.z[i]) * t])


def _route_tangent(route, s):
    i = int(np.clip(round(s / SPACING), 0, route.n - 1))
    a, b = max(i - 3, 0), min(i + 3, route.n - 1)
    t = np.array([route.x[b] - route.x[a], route.z[b] - route.z[a]])
    return t / (np.linalg.norm(t) + 1e-9)


@dataclass
class Arm:
    kind: str            # "road" or "access" (farm track / driveway)
    osm_kind: str
    side: int            # -1 left, +1 right of the route
    s: float             # route distance at the junction
    J: np.ndarray        # junction point on the route centreline
    t: np.ndarray        # route tangent at J
    n: np.ndarray        # unit normal from the route towards the arm
    hw_main: float
    hw: float
    surface: int
    pts: np.ndarray      # arm centreline from J outward, ~1 m spacing
    y: np.ndarray        # road height at pts
    radius: float
    give_way: bool
    st: np.ndarray = None
    v: np.ndarray = None
    pv: np.ndarray = None
    sigma: float = 1.0
    length: float = 0.0
    gw_s: float = 0.0
    verts: np.ndarray = None
    rows: int = 0
    outline: np.ndarray = None
    excl_a: tuple = (0.0, 0.0)   # main-road boundary gap, as offsets along t from J
    mouth_s: tuple = (0.0, 0.0)  # route s range where the main road's edge line is broken
    town_len: float = 0.0        # m from the junction that the side street is built-up (houses along it)
    _cache: dict = field(default_factory=dict)

    # -- frames -----------------------------------------------------------
    def point_at(self, w):
        return np.column_stack([np.interp(w, self.st, self.pts[:, 0]), np.interp(w, self.st, self.pts[:, 1])])

    def dir_at(self, w):
        e = 2.0
        d = self.point_at(np.asarray(w) + e) - self.point_at(np.maximum(np.asarray(w) - e, 0.0))
        return d / (np.linalg.norm(d, axis=1, keepdims=True) + 1e-9)

    def corner(self, c, off1, off2, r):
        """Fillet between the main road line (offset off1 beyond its edge) and the arm's edge line on
        the corner c (-1 upstream, +1 downstream), offset off2 beyond the arm's edge."""
        q = self.J + self.pv * c * (self.hw + off2)
        ring = getattr(self, "ring", None)
        if ring is not None:
            # An exit from a roundabout: the "main road's edge" is the ring's outer edge, a circle. Its
            # tangent is taken where this corner is (about the side road's half width round from the
            # junction), not at the junction: with the straight line through the junction the corners
            # of the mouth stood up to a metre outside the ring, a notch of grass either side.
            cc, rr = ring
            r_out = rr + self.hw_main + off1
            e = self.J - cc
            th0 = math.atan2(e[1], e[0])
            sgn = 1.0 if (e[0] * self.t[1] - e[1] * self.t[0]) > 0 else -1.0     # t goes round by increasing angle?
            th = th0 + c * sgn * (self.hw + off2 + 0.5 * r) / r_out
            p = cc + r_out * np.array([math.cos(th), math.sin(th)])
            td = np.array([-math.sin(th), math.cos(th)]) * sgn
            C = _intersect(p, td, q, self.v)
            if C is None:
                return None
            return _fillet(C, td * c, self.v, r)
        p = self.J + self.n * (self.hw_main + off1)
        C = _intersect(p, self.t, q, self.v)
        if C is None:
            return None
        return _fillet(C, self.t * c, self.v, r)

    def wall_corner(self, c, kind):
        """Boundary line turning the corner: arc from the main-road boundary into the side road,
        then following the side road for WALL_ALONG_ARM metres."""
        key = ("wall", c, kind)
        if key not in self._cache:
            off = OFF[kind]
            res = self.corner(c, off, off, max(self.radius - off, 1.2))
            if res is None:
                self._cache[key] = None
            else:
                T1, T2, arc = res
                w2 = float(np.dot(T2 - self.J, self.v))
                ws = np.arange(w2 + 2.0, min(WALL_ALONG_ARM, self.length - 3.0), 2.0)
                if len(ws):
                    d = self.dir_at(ws)
                    ro = np.column_stack([-d[:, 1], d[:, 0]]) * self.sigma
                    along = self.point_at(ws) + ro * c * (self.hw + off)
                    line = np.vstack([arc, along])
                else:
                    line = arc
                self._cache[key] = (T1, line)
        return self._cache[key]

    def gate_point(self, c, kind):
        """Where the main-road boundary meets the side of a gateway (track / driveway)."""
        p = self.J + self.n * (self.hw_main + OFF[kind])
        q = self.J + self.pv * c * (self.hw + 0.5)
        return _intersect(p, self.t, q, self.v)

    def in_gap(self, p):
        """Is the main-road boundary point p inside this junction's mouth?"""
        rel = p - self.J
        a = float(np.dot(rel, self.t))
        b = float(np.dot(rel, self.n))
        return self.excl_a[0] < a < self.excl_a[1] and self.hw_main - 1.0 < b < self.hw_main + 6.0

    # -- geometry -----------------------------------------------------------
    def build(self, route, lenient=False) -> bool:
        """lenient: a side road in a junction box may leave the route at any angle (its mouth is
        hidden under the box)."""
        self.st = np.concatenate([[0.0], np.cumsum(np.hypot(*np.diff(self.pts, axis=0).T))])
        self.length = float(self.st[-1])
        J, t, n = self.J, self.t, self.n
        w_ref = 12.0
        kerb = None
        w0 = 0.0
        for _ in range(3):  # straight mouth frame through the arm point where the mouth ends
            v = self.point_at([min(w_ref, self.length)])[0] - J
            v /= np.linalg.norm(v) + 1e-9
            if np.dot(v, n) < (0.05 if lenient else 0.3):
                return False
            pv = np.array([-v[1], v[0]])
            if np.dot(pv, t) < 0:
                pv = -pv
            self.v, self.pv = v, pv
            kerb = {c: self.corner(c, 0.0, 0.0, self.radius) for c in (-1, 1)}
            if any(k is None for k in kerb.values()):
                return False
            w0 = max(max(float(np.dot(kerb[c][1] - J, v)) for c in (-1, 1)) + 1.0,
                     (self.hw_main + 1.5) / float(np.dot(v, n)))
            if w0 > self.length - 4.0:
                return False
            w_ref = w0
        ro0 = np.array([-self.v[1], self.v[0]])
        self.sigma = 1.0 if np.dot(ro0, self.pv) > 0 else -1.0
        hw = self.hw
        # Mouth: left (c=-1) and right (c=+1) edges from the main road's edge to station w0.
        B = {}
        for c in (-1, 1):
            K1, K2, arc = kerb[c]
            w_k2 = float(np.dot(K2 - J, self.v))
            ws = np.arange(w_k2 + 1.0, w0, 1.0)
            straight = J + np.outer(np.append(ws, w0), self.v) + self.pv * c * hw
            B[c] = np.vstack([arc, straight])
        lens = [float(np.hypot(*np.diff(B[c], axis=0).T).sum()) for c in (-1, 1)]
        m = max(4, int(math.ceil(max(lens) / 0.8)))
        left = _resample(B[-1], m)
        right = _resample(B[1], m)
        mouth_rows = m
        # Arm beyond the mouth: rows every 2 m along the (possibly curving) centreline.
        ws = np.append(np.arange(w0 + 2.0, self.length - 0.5, 2.0), self.length)
        A = self.point_at(ws)
        d = self.dir_at(ws)
        ro = np.column_stack([-d[:, 1], d[:, 0]]) * self.sigma
        left = np.vstack([left, A - ro * hw])
        right = np.vstack([right, A + ro * hw])
        rows = len(left)
        # Keep the bell-mouth off the main carriageway on bends (straight-line mouth vs curved road).
        for P in (left, right):
            dd, _, _, _ = route.nearest(P[:mouth_rows, 0], P[:mouth_rows, 1], 30.0)
            dd = np.where(np.isfinite(dd), dd, 99.0)
            push = np.maximum(0.0, self.hw_main + 0.03 - dd)
            P[:mouth_rows] += np.outer(push, n)
        # Vertex grid.
        f = np.linspace(0.0, 1.0, COLS - 2)
        lr = right - left
        across = lr / (np.linalg.norm(lr, axis=1, keepdims=True) + 1e-9)
        grid = [left - across * 1.0]
        grid += [left + lr * fk for fk in f]
        grid += [right + across * 1.0]
        G = np.stack(grid, 1)  # rows x COLS x 2
        skirt = np.zeros((rows, COLS))
        skirt[:, 0] = skirt[:, -1] = 1.0
        flat = G.reshape(-1, 2)
        # Arm-frame coordinates: u lateral (+ = right looking out along the arm), w = station.
        u = np.zeros((rows, COLS))
        w = np.zeros((rows, COLS))
        rel = G[:mouth_rows] - J
        u[:mouth_rows] = (rel @ self.pv) * self.sigma
        w[:mouth_rows] = rel @ self.v
        lat = np.concatenate([[-(hw + 1.0)], (f - 0.5) * 2 * hw, [hw + 1.0]])
        u[mouth_rows:] = lat[None, :] * self.sigma
        w[mouth_rows:] = ws[:, None]
        # Main-road frame: dm = distance out from its edge, um = distance along it.
        relf = flat - J
        dm = relf @ n - self.hw_main
        um = relf @ t + self.s
        # Heights: main road level at its edge, blending into the arm's own profile.
        _, ymain, _, _ = route.nearest(flat[:, 0], flat[:, 1], 80.0)
        y_arm = np.interp(np.clip(w.ravel(), 0, self.length), self.st, self.y)
        ymain = np.where(np.isfinite(ymain), ymain, y_arm)
        y = ymain + (y_arm - ymain) * smoothstep(0.0, 6.0, dm) - SKIRT_DROP * skirt.ravel()
        # The same surface along the centre line, for the terrain under the arm (ArmIndex). The
        # arm's own profile self.y starts dropping at the main road's edge, but the bell-mouth is
        # held at the main road's level and eases over 6 m: terrain set from self.y left the first
        # 5-18 m of every side road floating up to 1.1 m above the ground.
        dmc = (self.pts - J) @ n - self.hw_main
        _, ymc, _, _ = route.nearest(self.pts[:, 0], self.pts[:, 1], 80.0)
        ymc = np.where(np.isfinite(ymc), ymc, self.y)
        self.y_surf = ymc + (self.y - ymc) * smoothstep(0.0, 6.0, dmc)
        self.verts = np.column_stack([flat[:, 0], y, flat[:, 1], u.ravel(), w.ravel(), dm, um,
                                      skirt.ravel()]).astype(np.float32)
        self.rows = rows
        self.outline = np.vstack([G[:, 1], G[::-1, -2]])
        self.gw_s = (self.hw_main + 0.5) / float(np.dot(self.v, n))
        # Main-road boundary gap and edge-line break.
        if self.kind == "road":
            ends = [self.corner(c, OFF["wall"], OFF["wall"], max(self.radius - OFF["wall"], 1.2)) for c in (-1, 1)]
            if any(e is None for e in ends):
                return False
            ea = [float(np.dot(e[0] - J, t)) for e in ends]
        else:
            g = [self.gate_point(c, "wall") for c in (-1, 1)]
            if any(p is None for p in g):
                return False
            ea = [float(np.dot(p - J, t)) for p in g]
        self.excl_a = (min(ea) - 0.3, max(ea) + 0.3)
        ka = [float(np.dot(kerb[c][0] - J, t)) for c in (-1, 1)]
        self.mouth_s = (self.s + min(ka) - 0.5, self.s + max(ka) + 0.5)
        self.mouth_rows = mouth_rows
        return True


# -- detection ------------------------------------------------------------------
# -- side streets carry on into the town (owner, 2 Dec 2026: "carry on all houses for .5 miles from the road,
# so all turn offs and side streets look populated") ------------------------------------------------------
STREET_LEN = 805.0       # m: a side street whose mouth is built-up is followed this far (half a mile)
STREET_TAIL = 40.0       # m of street drawn past the end of its houses
STREET_MIN = 60.0        # m: built-up for less than this it is an ordinary side road
_STREETS = {}            # set by find_arms: {"ends", "btree", "town", "osm", "housing"} for _make_arm0


def _way_ends(osm) -> dict:
    """Rounded end point -> [(way index, 0 = its first point / 1 = its last)] for every drawable road."""
    ends = {}
    for k, h in enumerate(osm.highways):
        if h.kind not in ROAD_RANK or h.kind in ACCESS or h.tags.get("area") == "yes" \
                or h.tags.get("junction") in ("roundabout", "circular") or len(h.pts) < 2:
            continue
        for e, q in ((0, h.pts[0]), (1, h.pts[-1])):
            ends.setdefault((round(float(q[0]), 1), round(float(q[1]), 1)), []).append((k, e))
    return ends


def _chain(h, last, direction_v, need):
    """Points that carry the street on past `last` (the end of way h, heading direction_v): the
    straightest connected way each time (within 45 degrees), until `need` m or none."""
    ctx = _STREETS
    if not ctx:
        return np.zeros((0, 2))
    osm, ends = ctx["osm"], ctx["ends"]
    used = {k for k, w in enumerate(osm.highways) if w is h}
    out = []
    got = 0.0
    p = np.asarray(last, np.float64)
    v = np.asarray(direction_v, np.float64)
    v = v / (np.linalg.norm(v) + 1e-9)
    while got < need:
        best = None
        for k, e in ends.get((round(float(p[0]), 1), round(float(p[1]), 1)), ()):
            if k in used:
                continue
            q = np.asarray(osm.highways[k].pts, np.float64)
            q = q if e == 0 else q[::-1]
            Q = _densify(q, 1.0)
            if len(Q) < 3:
                continue
            u = Q[min(8, len(Q) - 1)] - Q[0]
            u /= np.linalg.norm(u) + 1e-9
            c = float(np.dot(u, v))
            if c > math.cos(math.radians(45)) and (best is None or c > best[0]):
                best = (c, k, Q)
        if best is None:
            break
        _, k, Q = best
        used.add(k)
        out.append(Q[1:])
        got += float(np.hypot(*np.diff(Q, axis=0).T).sum())
        p = Q[-1]
        v = Q[-1] - Q[max(len(Q) - 6, 0)]
        v = v / (np.linalg.norm(v) + 1e-9)
    return np.vstack(out) if out else np.zeros((0, 2))


def _built_up(pts, hw: float = SIDE_HW[0], kind: str = "residential") -> np.ndarray:
    """Per point along a street (points 1 m apart, half width hw, highway kind): built-up, by the same tests as the
    route's villages and towns (plan._town_mask: map buildings within 50 m, per 100 m of road, both sides; or, V-015,
    plan.housing_runs: housing land along either side, so estate streets the map has no outlines for get houses;
    not on a trunk road or motorway, plan.HOUSING_RANK_MAX). A street's housing run need only be STREET_MIN long, as
    its outline test has no length: it is only looked at from a built-up road and inside an undrawn estate
    (plan.housing_gate), and a cul-de-sac is short."""
    from .plan import HOUSING_RANK_MAX, TOWN_BUILDINGS, housing_runs
    from scipy.ndimage import uniform_filter1d
    tree = _STREETS.get("btree") if _STREETS else None
    out = np.zeros(len(pts), bool)
    if not len(pts):
        return out
    if tree is not None:
        cnt = np.array([len(L) for L in tree.query_ball_point(pts, r=50.0)], np.float64)
        dens = uniform_filter1d(cnt, 100, mode="nearest") / 2.0
        out = uniform_filter1d((dens > TOWN_BUILDINGS).astype(np.float64), 60, mode="nearest") > 0.5
    plan = _STREETS.get("housing") if _STREETS else None
    if plan is not None and len(pts) > 1 and ROAD_RANK.get(kind, 4) <= HOUSING_RANK_MAX:
        share = plan.housing_share(pts[:, 0], pts[:, 1], hw)
        out = out | housing_runs(share[0], 1.0, STREET_MIN) | housing_runs(share[1], 1.0, STREET_MIN)
    return out


def _off_level(tags) -> bool:
    """A way on a bridge or in a tunnel (or mapped on another layer): not at the route's level."""
    if tags.get("bridge") not in (None, "no") or tags.get("tunnel") not in (None, "no"):
        return True
    try:
        return int(float(str(tags.get("layer", "0")).split(";")[0])) != 0
    except ValueError:
        return False


def find_arms(route, osm, raw_height, log=print, roads_only=False, plan=None) -> list:
    """Side roads from the map: every OSM road that leaves the route becomes an arm. roads_only: no
    service roads or tracks (driveways, car parks, farm tracks: procedural_arms makes the tracks).
    plan: the side road stays level as far as the house plots beside the route (plan.shelf)."""
    if not (osm and osm.available and osm.highways):
        return []
    rank_route = getattr(route, "road_rank", None)
    shelf = getattr(plan, "shelf", None) if plan is not None else None
    rings = _passed_rings(route)
    _STREETS.clear()
    town = getattr(plan, "town", None) if plan is not None else None
    housing = plan if getattr(plan, "has_housing", False) else None     # V-015: streets into unmapped estates
    if town is not None and (getattr(osm, "buildings", None) or housing is not None):
        _STREETS.update({"osm": osm, "ends": _way_ends(osm), "town": town,
                         "btree": cKDTree(np.array([b.pts.mean(0) for b in osm.buildings])) if osm.buildings else None,
                         "housing": housing})
    found = []
    for h in osm.highways:
        if h.kind not in ROAD_RANK or h.tags.get("area") == "yes":
            continue
        if rings and h.tags.get("junction") in ("roundabout", "circular"):
            Q0 = np.asarray(h.pts, np.float64)
            if any(float(np.hypot(Q0[:, 0] - cc[0], Q0[:, 1] - cc[1]).max()) < rr + 8.0 for cc, rr in rings):
                continue        # the ring of a roundabout the route goes round: the game draws it whole
        if roads_only and h.kind in ACCESS:
            continue
        if h.kind == "service" and h.tags.get("service") in ("parking_aisle", "drive-through"):
            continue
        if _off_level(h.tags):
            continue    # passes over or under the route, not across it (10 Dec 2026: the Coast to Coast's riverside
                        # path under the Northern Spire's and Wearmouth Bridge's roads got flat crossings)
        P = _densify(h.pts, 1.0)
        if len(P) < 6:
            continue
        d, _, hwr, s = route.nearest(P[:, 0], P[:, 1], 40.0)
        fin = np.isfinite(d)
        if not fin.any():
            continue
        # GPS tracks wander a few metres off the OSM centreline, hence the tolerance.
        near = fin & (d < np.where(fin, hwr, 3.0) + 3.0)
        if not near.any():
            continue
        idx = np.flatnonzero(near)
        cut = np.flatnonzero(np.diff(idx) > 1)
        starts = np.concatenate([[idx[0]], idx[cut + 1]])
        ends = np.concatenate([idx[cut], [idx[-1]]])
        for a, b in zip(starts, ends):
            along_route = (b - a) > 12  # the way runs along the route here (it is the route's road)
            kc = a + int(np.argmin(np.where(fin[a:b + 1], d[a:b + 1], 1e9)))
            for direction, k0 in ((-1, a), (1, b)):
                kj = kc if not along_route else k0
                level = 0.0
                if shelf is not None and np.isfinite(s[kj]):
                    i_s = int(np.clip(round(float(s[kj]) / SPACING), 0, route.n - 1))
                    level = float(max(shelf[0, i_s], shelf[1, i_s]))
                arm = _make_arm(route, h, P, d, s, kj, k0, direction, raw_height, rank_route, level=level)
                if arm is not None:
                    found.append(arm)
    arms = _roundabout_arms(_dedup(found), rings, log)
    good = [a for a in arms if a.build(route)]
    nroad = sum(a.kind == "road" for a in good)
    streets = [a for a in good if a.town_len >= STREET_MIN]
    log(f"  Junctions (map): {nroad} side roads, {len(good) - nroad} tracks/driveways; {len(streets)} built-up side "
        f"streets followed into the town ({sum(a.town_len for a in streets) / 1000.0:.1f} km of them)")
    return good


# -- real junction corners and signals (owner, 15 Nov 2026: "real side streets ... it turns sharp
# left, this is really a cross roads with lights, but just shows as a smoothed left turn") ----------
CORNER_R = 11.0          # m: the route's centre line round a junction corner (a ~7.5 m kerb + half the road)
CORNER_MIN_TURN = 45.0   # degrees over +-20 m before a turn is looked at
CORNER_MIN_JOIN = 20.0   # degrees: a shallower turn is squared too where the route leaves its road and joins
                         # one that carries on through, at least as important (owner, 2 Dec 2026: "if im on a
                         # road and it joins a main road, make it look like im turning on to it, not some weird
                         # rounded corner merge")
CORNER_SPAN = 36         # samples (72 m) either side of the apex that may be redrawn
SIGNAL_REACH = 15.0      # m beyond the road edge a traffic-signal node may be to count for the route
SIGNAL_CLUSTER = 45.0    # m along the route: signal nodes closer than this are one junction / crossing


def _map_roads(osm):
    """Densified OSM roads (no tracks, driveways, paths): (points, way index) + KD-tree."""
    P, W = [], []
    for k, h in enumerate(osm.highways):
        if h.kind not in ROAD_RANK or h.kind in ACCESS or h.tags.get("area") == "yes":
            continue
        q = _densify(np.asarray(h.pts, np.float64), 2.0)
        P.append(q)
        W.append(np.full(len(q), k))
    if not P:
        return None
    P = np.concatenate(P)
    return P, np.concatenate(W), cKDTree(P)


def _road_dirs(roads, C, r_join=10.0, r0=14.0, r1=28.0):
    """Bearings (radians, atan2(z, x)) in which mapped roads leave point C: every road with a point
    within r_join of C contributes its points r0..r1 away, clustered within 25 degrees."""
    P, W, tree = roads
    near = tree.query_ball_point(C, r1)
    if not near:
        return []
    near = np.asarray(near)
    dist = np.hypot(*(P[near] - C).T)
    ways = set(W[near[dist < r_join]].tolist())
    angs = []
    for k in near[(dist >= r0) & np.isin(W[near], list(ways))]:
        angs.append(math.atan2(P[k, 1] - C[1], P[k, 0] - C[0]))
    if not angs:
        return []
    angs = sorted(angs)
    groups = [[angs[0]]]
    for a in angs[1:]:
        if a - groups[-1][-1] < math.radians(25):
            groups[-1].append(a)
        else:
            groups.append([a])
    if len(groups) > 1 and (angs[0] + 2 * math.pi) - angs[-1] < math.radians(25):
        groups[0] = groups.pop() + groups[0]
    return [math.atan2(np.mean(np.sin(g)), np.mean(np.cos(g))) for g in groups]


def _road_info(osm, roads, C, r_join=14.0, r0=14.0, r1=28.0):
    """Like _road_dirs, but each direction a mapped road leaves C in comes with what road it is:
    [(bearing, rank, way indices, names)] - names = the ways' name / ref tags."""
    P, W, tree = roads
    near = tree.query_ball_point(C, r1)
    if not near:
        return []
    near = np.asarray(near)
    dist = np.hypot(*(P[near] - C).T)
    ways = set(W[near[dist < r_join]].tolist())
    pts = [(math.atan2(P[k, 1] - C[1], P[k, 0] - C[0]), int(W[k]))
           for k in near[(dist >= r0) & np.isin(W[near], list(ways))]]
    if not pts:
        return []
    pts.sort()
    groups = [[pts[0]]]
    for a in pts[1:]:
        if a[0] - groups[-1][-1][0] < math.radians(25):
            groups[-1].append(a)
        else:
            groups.append([a])
    if len(groups) > 1 and (pts[0][0] + 2 * math.pi) - pts[-1][0] < math.radians(25):
        groups[0] = groups.pop() + groups[0]
    out = []
    for g in groups:
        ws = {w for _, w in g}
        names = set()
        for w in ws:
            t = osm.highways[w].tags
            for key in ("name", "ref"):
                if t.get(key):
                    names.add(str(t[key]))
        rank = max(float(ROAD_RANK.get(osm.highways[w].kind, 4)) for w in ws)
        ang = math.atan2(np.mean([math.sin(a) for a, _ in g]), np.mean([math.cos(a) for a, _ in g]))
        out.append((ang, rank, ws, names))
    return out


def _route_roads(x, z, osm, roads):
    """The mapped road each route sample is on: a frozenset of its ways' name / ref tags (or its kind
    when it has neither), empty where no road runs alongside within 12 m. Runs shorter than 20 m are
    absorbed into their neighbours (a road crossing, a GPS wobble)."""
    P, W, tree = roads
    D = np.zeros_like(P)
    same = W[1:] == W[:-1]
    d = np.diff(P, axis=0)
    D[:-1][same] = d[same]
    D[1:][same] += d[same]
    D /= np.maximum(np.hypot(D[:, 0], D[:, 1]), 1e-9)[:, None]
    tx, tz = np.gradient(x), np.gradient(z)
    tl = np.hypot(tx, tz) + 1e-9
    tx, tz = tx / tl, tz / tl
    dist, idx = tree.query(np.column_stack([x, z]), k=6, distance_upper_bound=12.0)
    ident = {}
    out = []
    for i in range(len(x)):
        key = frozenset()
        for dd, j in zip(dist[i], idx[i]):
            if not np.isfinite(dd):
                break
            if abs(D[j, 0] * tx[i] + D[j, 1] * tz[i]) > 0.8:
                w = int(W[j])
                if w not in ident:
                    t = osm.highways[w].tags
                    nm = {str(t[k]) for k in ("name", "ref") if t.get(k)}
                    ident[w] = frozenset(nm or {"kind:" + osm.highways[w].kind})
                key = ident[w]
                break
        out.append(key)
    # absorb short runs
    runs = []
    for i, k in enumerate(out):
        if runs and runs[-1][2] == k:
            runs[-1][1] = i
        else:
            runs.append([i, i, k])
    for r in range(len(runs)):
        a, b, k = runs[r]
        if (b - a + 1) * SPACING < 20.0 and 0 < r < len(runs) - 1:
            runs[r][2] = runs[r - 1][2]
    res = [frozenset()] * len(x)
    for a, b, k in runs:
        for i in range(a, b + 1):
            res[i] = k
    return res


def _info_at(info, v, tol=30.0):
    a = math.atan2(v[1], v[0])
    best = None
    for it in info:
        d = abs((it[0] - a + math.pi) % (2 * math.pi) - math.pi)
        if d < math.radians(tol) and (best is None or d < best[0]):
            best = (d, it)
    return None if best is None else best[1]


def _joins_through_road(info, d_in, d_out) -> bool:
    """At a shallow turn: does the route leave its road (which does not carry on straight) and join a
    road that carries on through the junction (both ways from it), at least as important as its own?"""
    g_in = _info_at(info, -d_in)
    g_out = _info_at(info, d_out)
    g_opp = _info_at(info, -d_out)
    if g_in is None or g_out is None or g_opp is None or _info_at(info, d_in, 20.0) is not None:
        return False
    if g_in[2] & g_out[2]:
        return False                      # the same way carries on round the bend: not a junction turn
    if g_out[1] < g_in[1] or g_opp[1] < g_in[1]:
        return False
    return bool(g_out[2] & g_opp[2]) or bool(g_out[3] & g_opp[3]) or g_out[1] == g_opp[1]


def _has_dir(dirs, v, tol=30.0):
    a = math.atan2(v[1], v[0])
    return any(abs((d - a + math.pi) % (2 * math.pi) - math.pi) < math.radians(tol) for d in dirs)


RB_MIN_R, RB_MAX_R = 9.0, 45.0   # m: ring radius (carriageway centre line) of a roundabout we draw
RB_REACH = 22.0                  # m outside the ring where the route is redrawn into it
RB_LEAD = math.radians(22.0)     # the entry / exit merge this far round the ring


def roundabouts(route, osm, log=print) -> list:
    """Roundabouts (owner, 15 Nov 2026: "add round abouts"): every mapped roundabout (OSM ways tagged
    junction=roundabout / circular) the route passes through. The route's GPS line through it is
    replaced by the approach, the ring at its mapped radius - driven clockwise, as in Britain - and
    the exit, and the ring is recorded in route.turnarounds, so it is dressed and drawn like the
    turning loops: tarmac ring, kerbed island, levelled ground, no scenery on it, give-way line,
    signs and arrows (game segment_signs.gd).

    Out-and-back routes too (19 Nov 2026; before, only loops: on the owner's New file 1 three mapped
    roundabouts were plain bends with the ring's ways and lanes drawn round them as side roads). Each
    pass is redrawn on its own, always clockwise from where it comes in to where it leaves, so the way
    out takes one half of the ring and the way back the other: the two legs are then different
    lengths, and route.turn_s / route.back move with the splices. gpx.Route matches the legs by
    position from then on (route.rb_passes: _mirror_back, find_duplicates).

    The ring is level (the same level for every pass over it); the road eases to it either side.
    Returns [{s0, s1, x, z, r}] (one per pass) and sets route.rb_passes = [{s0, s1 (the ring part),
    a, b (the whole redrawn stretch), x, z, r, y, ring}]."""
    if route.kind not in ("loop", "out_and_back", "journey") or not (osm and osm.available and osm.highways):
        return []
    ways = [np.asarray(h.pts, np.float64) for h in osm.highways
            if h.tags.get("junction") in ("roundabout", "circular") and len(h.pts) >= 2]
    if not ways:
        return []
    # Group the ways into rings (a roundabout is often mapped as several ways).
    ends = [np.vstack([w[0], w[-1]]) for w in ways]
    parent = list(range(len(ways)))

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a
    for a in range(len(ways)):
        for b in range(a + 1, len(ways)):
            if np.min(np.hypot(*(ends[a][:, None, :] - ends[b][None, :, :]).transpose(2, 0, 1))) < 2.0:
                parent[find(a)] = find(b)
    by = {}
    for a in range(len(ways)):
        by.setdefault(find(a), []).append(a)
    rings = []
    for idx in by.values():
        # (each way on its own: joined end to end before filling in, ways that are not in order round
        # the ring got chords across its middle, which threw the centre and the roundness test out -
        # two of the three roundabouts on New file 1 were turned down for it)
        P = np.vstack([_densify(ways[k], 1.0) for k in idx])
        C = P.mean(0)
        # the centre of the circle through the points, not their mean (a ring mapped with more points
        # on one side pulls the mean that way)
        A = np.column_stack([2 * P[:, 0], 2 * P[:, 1], np.ones(len(P))])
        sol, *_ = np.linalg.lstsq(A, (P ** 2).sum(1), rcond=None)
        if np.isfinite(sol).all() and float(np.hypot(sol[0] - C[0], sol[1] - C[1])) < 15.0:
            C = sol[:2]
        r = float(np.median(np.hypot(*(P - C).T)))
        if RB_MIN_R * 0.6 <= r <= RB_MAX_R and np.hypot(*(P - C).T).std() < r * 0.25:
            rings.append((C, max(r, RB_MIN_R)))
    x, z, y = route.x.copy(), route.z.copy(), np.asarray(route.y, np.float64).copy()
    turns = [list(t) for t in route.turnarounds]
    turn_s = float(route.turn_s)
    back = [float(route.back[0]), float(route.back[1])]
    done = []
    # Each pass of the route through a ring, from the end of the route backwards (indices stay valid).
    hits = []
    for ri, (C, r) in enumerate(rings):
        d = np.hypot(x - C[0], z - C[1])
        inside = d < r + RB_REACH
        if not inside.any() or d.min() > r + 6.0:
            continue
        idx = np.flatnonzero(inside)
        runs = np.split(idx, np.flatnonzero(np.diff(idx) > 3) + 1)
        for run in runs:
            if d[run].min() > r + 6.0 or run[0] < 5 or run[-1] > len(x) - 6:
                continue
            hits.append((int(run[0]), int(run[-1]), C, r, ri))
    level = {}
    for ia, ib, C, r, ri in sorted(hits, key=lambda h: -h[0]):
        if any(not (ib < a / SPACING - 10 or ia > b / SPACING + 10) for a, b in turns):
            continue
        Pa, Pb = np.array([x[ia], z[ia]]), np.array([x[ib], z[ib]])
        th_in = math.atan2(Pa[1] - C[1], Pa[0] - C[0])
        th_out = math.atan2(Pb[1] - C[1], Pb[0] - C[0])
        span = (th_out - th_in) % (2 * math.pi)          # clockwise on the map = angle increasing
        if span < 0.35:
            span += 2 * math.pi                            # all the way round (a U-turn)
        lead = min(RB_LEAD, span * 0.25)
        a0, a1 = th_in + lead, th_in + span - lead
        m = max(4, int(abs(a1 - a0) * r / 1.0))
        ang = np.linspace(a0, a1, m)
        arc = C + r * np.column_stack([np.cos(ang), np.sin(ang)])
        poly = np.vstack([Pa, arc, Pb])
        dens = _densify(poly, 0.5)
        sm = np.column_stack([gaussian_filter1d(dens[:, 0], 6.0, mode="nearest"),
                              gaussian_filter1d(dens[:, 1], 6.0, mode="nearest")])
        sm[0], sm[-1] = Pa, Pb
        L = float(np.hypot(*np.diff(sm, axis=0).T).sum())
        mseg = max(4, int(round(L / SPACING)))
        new = _resample(sm, mseg + 1)
        # the ring part of the new stretch: samples within r + 1.5 of the centre
        dn = np.hypot(new[:, 0] - C[0], new[:, 1] - C[1])
        on = np.flatnonzero(dn < r + 1.5)
        if len(on) < 3:
            continue
        j0, j1 = int(on[0]), int(on[-1])
        # A level ring, the same level for every pass over it; the road eases to it either side.
        if ri not in level:
            level[ri] = 0.5 * (float(y[ia]) + float(y[ib]))
        cy = level[ri]
        ynew = np.full(mseg + 1, cy)
        if j0 > 0:
            ynew[:j0 + 1] = y[ia] + (cy - y[ia]) * smoothstep(0.0, 1.0, np.arange(j0 + 1) / j0)
        if j1 < mseg:
            ynew[j1:] = cy + (y[ib] - cy) * smoothstep(0.0, 1.0, np.arange(mseg - j1 + 1) / (mseg - j1))
        x = np.concatenate([x[:ia], new[:, 0], x[ib + 1:]])
        z = np.concatenate([z[:ia], new[:, 1], z[ib + 1:]])
        y = np.concatenate([y[:ia], ynew, y[ib + 1:]])
        delta = (mseg + 1) - (ib - ia + 1)
        cut = ib * SPACING
        for t in turns:
            if t[0] > cut:
                t[0] += delta * SPACING
                t[1] += delta * SPACING
        for dd in done:
            for key in ("i0", "i1", "ia", "ib"):
                dd[key] += delta
        if turn_s > cut:
            turn_s += delta * SPACING
        back = [v + delta * SPACING if v > cut else v for v in back]
        done.append({"i0": ia + j0, "i1": ia + j1, "ia": ia, "ib": ia + mseg, "x": float(C[0]), "z": float(C[1]),
                     "r": r, "y": cy, "ring": ri})
    if not done:
        return []
    for dd in done:
        turns.append([dd["i0"] * SPACING, dd["i1"] * SPACING])
    route.x, route.z, route.y = x, z, y
    route.turn_s = turn_s
    route.back = (back[0], back[1])
    route.rb_passes = [{"s0": d["i0"] * SPACING, "s1": d["i1"] * SPACING, "a": d["ia"] * SPACING,
                        "b": d["ib"] * SPACING, "x": d["x"], "z": d["z"], "r": d["r"], "y": d["y"],
                        "ring": d["ring"]} for d in sorted(done, key=lambda d: d["i0"])]
    route.half_width = np.full(len(x), 3.0, dtype=np.float32)
    route.surface = np.zeros(len(x), dtype=np.float32)
    route._kd = None
    route.turnarounds = sorted((float(a), float(b)) for a, b in turns)
    route.recompute()
    out = [{"s0": round(p["s0"], 1), "s1": round(p["s1"], 1), "x": p["x"], "z": p["z"], "r": round(p["r"], 1)}
           for p in route.rb_passes]
    n_rings = len({p["ring"] for p in route.rb_passes})
    log(f"  Roundabouts: {n_rings} on the route in {len(out)} passes (of {len(rings)} mapped nearby), "
        f"radius {', '.join(str(o['r']) for o in out)} m")
    return out


def _passed_rings(route) -> list:
    """(centre, radius) of each mapped roundabout the route goes round (route.rb_passes), once each."""
    seen = {}
    for p in getattr(route, "rb_passes", None) or ():
        seen.setdefault(p["ring"], (np.array([p["x"], p["z"]]), float(p["r"])))
    return list(seen.values())


def _roundabout_arms(arms, rings, log=print) -> list:
    """Side roads at the roundabouts the route goes round. What the map has there is mostly not side
    roads at all: the lanes that split off before a roundabout and join its ring, and the other
    carriageway of a dual road running into it. Drawn as side roads they were hairpin stubs curling
    back to the ring, each with its own give-way lines, hedges and walls round it (owner, 18 Nov 2026:
    "still lots off issues with roundabouts").
      - a road that leaves the route outside the ring and then reaches the ring: not drawn;
      - a road that leaves the ring itself and leads away from it: an exit. One per direction (an
        exit's two lanes are two ways on the map), the one that leaves most squarely;
      - anything else near by stays an ordinary side road."""
    if not rings:
        return arms
    keep, exits, dropped = [], {}, 0
    ri_of = {}
    for a in arms:
        verdict = None
        for ri, (c, r) in enumerate(rings):
            dj = float(np.hypot(*(a.J - c)))
            if dj > r + 160.0:
                continue
            dp = np.hypot(a.pts[:, 0] - c[0], a.pts[:, 1] - c[1])
            if dj <= r + 4.0:
                if a.kind != "road" or dp[-1] < r + 18.0:
                    verdict = "drop"
                else:
                    far = a.pts[int(np.argmax(dp >= r + 18.0))]
                    radial = float(np.dot(_v12(a), (a.J - c) / (dj + 1e-9)))
                    verdict = (ri, math.atan2(far[1] - c[1], far[0] - c[0]), radial)
                break
            if len(dp) > 8 and (np.abs(dp[6:] - r) < 5.0).any():
                verdict = "drop"
                break
        if verdict is None:
            keep.append(a)
        elif verdict == "drop":
            dropped += 1
        else:
            ri_of[id(a)] = verdict[0]
            exits.setdefault(verdict[0], []).append((verdict[1], verdict[2], a))
    n_exits = 0
    for lst in exits.values():
        lst.sort(key=lambda e: -e[1])
        taken = []
        for bearing, _radial, a in lst:
            if any(abs((bearing - b + math.pi) % (2 * math.pi) - math.pi) < math.radians(35.0) for b in taken):
                dropped += 1
                continue
            taken.append(bearing)
            _radial_exit(a, *rings[ri_of[id(a)]])
            a.ring = rings[ri_of[id(a)]]          # its mouth is fitted to the ring's curve (Arm.corner)
            keep.append(a)
            n_exits += 1
    if dropped or n_exits:
        log(f"  Roundabouts: {n_exits} exits kept as side roads, {dropped} lanes / second carriageways not drawn")
    return keep


def _radial_exit(a, c, r):
    """A roundabout exit leaves the ring squarely: straight out from the ring's centre for the first
    metres, then over to the mapped road once that is clear of the ring. (On the map an exit peels off
    the ring at a slant - it is a one-way lane - and a mouth built along that slant was a long hooked
    corner on one side.) Rewrites the arm's centre line and its heights."""
    e = a.J - c
    e = e / (np.linalg.norm(e) + 1e-9)
    stub = a.hw_main + a.hw + 9.0
    dp = np.hypot(a.pts[:, 0] - c[0], a.pts[:, 1] - c[1])
    k = np.flatnonzero(dp > r + a.hw_main + a.hw + 14.0)
    tail = a.pts[int(k[0]):] if len(k) else a.pts[-1:]
    lim = r + a.hw + 2.0
    bent = _bend_to_line(a.J + e * stub, e, a.pts, int(k[0]),
                         lambda cv: bool(np.all(np.hypot(cv[:, 0] - c[0], cv[:, 1] - c[1]) > lim))) if len(k) else None
    if bent is not None:
        sm = _densify(np.vstack([a.J, bent]), 1.0)              # straight out, then one smooth bend
    else:
        new = _densify(np.vstack([a.J, a.J + e * stub, tail]), 1.0)
        sm = np.column_stack([gaussian_filter1d(new[:, 0], 3.0, mode="nearest"),
                              gaussian_filter1d(new[:, 1], 3.0, mode="nearest")])
        fixed = max(6, int(stub * 0.6))
        sm[:fixed] = new[:fixed]                                # the mouth stays straight and square
    st = np.concatenate([[0.0], np.cumsum(np.hypot(*np.diff(sm, axis=0).T))])
    keep = st <= ARM_LEN["road"]
    pts, st = sm[keep], st[keep]
    if st[-1] < 20.0:
        return
    src = getattr(a, "src", None)
    y = np.interp(st, np.concatenate([[0.0], np.cumsum(np.hypot(*np.diff(a.pts, axis=0).T))]), a.y)
    if src is not None:
        raw_height, level = src[7], float(src[9])
        T = gaussian_filter1d(raw_height(pts[:, 0], pts[:, 1]), 8, mode="nearest")
        y = a.y[0] + (T - a.y[0]) * smoothstep(a.hw_main + level, a.hw_main + level + 20.0, st)
        for q in range(1, len(y)):
            ds = st[q] - st[q - 1]
            y[q] = np.clip(y[q], y[q - 1] - ARM_GRADE * ds, y[q - 1] + ARM_GRADE * ds)
    a.pts, a.y = pts, np.asarray(y, np.float64)


def _arm_bearing(a, C, rad):
    """Unit vector from C to where a side road's centre line is `rad` metres from C (its end, if it
    stops short). A junction box draws each of its roads straight from its centre, so this - not the
    first metres of the side road's mouth, which start at the route and may bend - is the direction
    that meets the side road where the box's circle hands over to it."""
    dq = np.hypot(a.pts[:, 0] - C[0], a.pts[:, 1] - C[1])
    k = np.flatnonzero(dq >= rad)
    v = (a.pts[int(k[0])] if len(k) else a.pts[-1]) - C
    n = float(np.linalg.norm(v))
    return v / n if n > 1e-6 else a.v / (np.linalg.norm(a.v) + 1e-9)


def square_junction_corners(route, osm, log=print) -> list:
    """Where the route turns at a mapped junction (a road straight on or off to the other side as
    well), redraw the corner as a junction corner: straight up to the junction, round a CORNER_R
    radius and straight out, instead of the ~20 m sweep the GPS smoothing leaves. Loops only (an
    out-and-back's return leg mirrors its way out). Changes the route's samples in place; returns
    [{s, x, z, turn}] of the corners."""
    # Out-and-back routes too (2 Dec 2026; New file 1 had none squared): corners are found on the way out and
    # the same redrawn stretch, reversed, replaces the way back's (it runs along the same road).
    if route.kind not in ("loop", "out_and_back", "journey") or not (osm and osm.available and osm.highways):
        return []
    oab = route.kind == "out_and_back"
    turn_s = float(getattr(route, "turn_s", 0.0))
    back = [float(route.back[0]), float(route.back[1])] if oab else [0.0, 0.0]
    roads = _map_roads(osm)
    if roads is None:
        return []
    x, z, y = route.x.copy(), route.z.copy(), np.asarray(route.y, np.float64).copy()
    n = len(x)
    head = np.unwrap(np.arctan2(np.gradient(z), np.gradient(x)))
    idx = np.arange(n)
    k = 10
    turn = head[np.minimum(idx + k, n - 1)] - head[np.maximum(idx - k, 0)]
    cand = []
    i = 0
    while i < n:
        if abs(turn[i]) > math.radians(CORNER_MIN_JOIN):
            j = i
            while j < n and abs(turn[j]) > math.radians(CORNER_MIN_JOIN):
                j += 1
            cand.append(i + int(np.argmax(np.abs(turn[i:j]))))
            i = j
        else:
            i += 1
    # ... and wherever the route leaves one mapped road for another (owner, 2 Dec 2026: a lane joining a
    # main road at a shallow angle, which the GPS smoothing turned into a long gentle merge).
    rr = _route_roads(x, z, osm, roads)
    for i in range(1, n):
        if rr[i] and rr[i - 1] and rr[i] != rr[i - 1] and not (rr[i] & rr[i - 1]):
            if all(abs(i - c) > 15 for c in cand):
                cand.append(i)
    if os.environ.get("VELOSCAPE_CORNER_LOG"):
        log("    corner candidates (s): " + ", ".join(str(int(c * SPACING)) for c in sorted(cand)))
    protect = [(float(pp["a"]), float(pp["b"])) for pp in (getattr(route, "rb_passes", None) or ())]
    protect += [(float(a) - 10.0, float(b) + 10.0) for a, b in route.turnarounds]
    done = []
    limit = n
    def fit(Q):
        c = Q.mean(0)
        _, _, vt = np.linalg.svd(Q - c)
        d = vt[0] / np.linalg.norm(vt[0])
        if np.dot(Q[-1] - Q[0], d) < 0:
            d = -d
        res = np.abs((Q - c) @ np.array([-d[1], d[0]])).max()
        return c, d, res

    for m in sorted(cand, reverse=True):
        s_m = m * SPACING
        if any(a - 6 < s_m < b + 6 for a, b in route.turnarounds):
            continue
        if oab and s_m > turn_s - 60.0:
            continue                       # the way back gets the way out's corners (below)
        # The roads either side of the junction, as straight lines: tried close in first (further out
        # the approach roads often curve, and their lines meet well away from the junction).
        hit = None
        why = []
        for lo, hi in ((4, 12), (6, 18), (8, 24), (12, CORNER_SPAN)):
            ia, ib = m - hi, m + hi
            if ia < 50 or ib > n - 50 or ib >= limit:
                why.append("edge")
                break
            # never over a roundabout's or turning loop's redrawn stretch (was: nothing within 80 m of one,
            # which left a lane joining a main road just before a roundabout as a long merge)
            if any(ia * SPACING < b + 4.0 and ib * SPACING > a - 4.0 for a, b in protect):
                why.append("over a roundabout")
                break
            ca, d_in, ra = fit(np.column_stack([x[ia:m - lo], z[ia:m - lo]]))
            cb, d_out, rb = fit(np.column_stack([x[m + lo + 1:ib + 1], z[m + lo + 1:ib + 1]]))
            if max(ra, rb) > 2.5:
                why.append(f"curvy {max(ra, rb):.1f}")
                continue
            ang = math.degrees(math.acos(float(np.clip(np.dot(d_in, d_out), -1, 1))))
            if not CORNER_MIN_JOIN <= ang <= 140.0:
                why.append(f"angle {ang:.0f}")
                continue
            C = _intersect(ca, d_in, cb, d_out)
            if C is None or float(np.hypot(C[0] - x[m], C[1] - z[m])) > 25.0:
                why.append("lines meet far")
                continue
            dirs = _road_dirs(roads, C, r_join=14.0)
            if len(dirs) < 3 or not (_has_dir(dirs, -d_in) and _has_dir(dirs, d_out)):
                why.append(f"{len(dirs)} roads")
                continue
            if ang < CORNER_MIN_TURN and not _joins_through_road(_road_info(osm, roads, C), d_in, d_out):
                why.append(f"angle {ang:.0f}, not joining a through road")
                continue
            T1, T2, arc = _fillet(C, -d_in, d_out, CORNER_R, step=0.5)
            # the arc must start and end inside the stretch being redrawn
            if float(np.linalg.norm(T1 - C)) > hi * SPACING - 8.0:
                why.append("arc too long")
                continue
            hit = (ia, ib, C, d_in, d_out, dirs, arc)
            break
        if hit is None:
            if os.environ.get("VELOSCAPE_CORNER_LOG"):
                log(f"    corner at s {s_m:.0f} skipped: {'; '.join(why)}")
            continue
        ia, ib, C, d_in, d_out, dirs, arc = hit
        poly = np.vstack([[x[ia], z[ia]], arc, [x[ib], z[ib]]])
        dens = _densify(poly, 0.25)
        seg = np.hypot(*np.diff(dens, axis=0).T)
        L = float(seg.sum())
        mseg = max(4, int(round(L / SPACING)))
        new = _resample(dens, mseg + 1)
        ynew = np.interp(np.linspace(0.0, 1.0, mseg + 1), np.linspace(0.0, 1.0, ib - ia + 1), y[ia:ib + 1])
        if oab:
            # the way back over the same stretch: from where it passes the redrawn end to where it passes
            # the start, replaced by the same points reversed (done first: its indices are the higher ones)
            sidx = np.arange(len(x)) * SPACING
            bk = np.flatnonzero((sidx > back[0]) & (sidx < back[1]))
            if len(bk) < 10:
                continue
            bt = cKDTree(np.column_stack([x[bk], z[bk]]))
            da, ja = bt.query([x[ib], z[ib]])
            db, jb = bt.query([x[ia], z[ia]])
            ja, jb = int(bk[ja]), int(bk[jb])
            guard = [(float(pp["a"]), float(pp["b"])) for pp in (getattr(route, "rb_passes", None) or ())]
            guard += [(float(a) - 10.0, float(b) + 10.0) for a, b in route.turnarounds]
            bad = ("way back off the road" if da > 2.0 or db > 2.0 or jb <= ja else
                   "way back a different length" if abs((jb - ja) - (ib - ia)) > 12 else
                   "way back over a roundabout" if any(ja * SPACING < b + 4.0 and jb * SPACING > a - 4.0 for a, b in guard)
                   else "")
            if bad:
                if os.environ.get("VELOSCAPE_CORNER_LOG"):
                    log(f"    corner at s {s_m:.0f} skipped: {bad}")
                continue                   # the way back is not over the same road here: leave this corner
            dlt_b = (mseg + 1) - (jb - ja + 1)
            x = np.concatenate([x[:ja], new[::-1, 0], x[jb + 1:]])
            z = np.concatenate([z[:ja], new[::-1, 1], z[jb + 1:]])
            y = np.concatenate([y[:ja], ynew[::-1], y[jb + 1:]])
            cut_b = jb * SPACING
            route.turnarounds = [((a + dlt_b * SPACING, b + dlt_b * SPACING) if a > cut_b else (a, b))
                                 for a, b in route.turnarounds]
            for pp in getattr(route, "rb_passes", None) or ():
                if pp["a"] > cut_b:
                    for key in ("s0", "s1", "a", "b"):
                        pp[key] += dlt_b * SPACING
            back = [v + dlt_b * SPACING if v > cut_b else v for v in back]
        x = np.concatenate([x[:ia], new[:, 0], x[ib + 1:]])
        z = np.concatenate([z[:ia], new[:, 1], z[ib + 1:]])
        y = np.concatenate([y[:ia], ynew, y[ib + 1:]])
        delta = (mseg + 1) - (ib - ia + 1)
        for c in done:                     # corners further along (done first) move with the splice
            c["i"] += delta
        route.turnarounds = [((a + delta * SPACING, b + delta * SPACING) if a > ib * SPACING else (a, b))
                             for a, b in route.turnarounds]      # roundabouts / turning loops further on too
        for pp in getattr(route, "rb_passes", None) or ():
            if pp["a"] > ib * SPACING:
                for key in ("s0", "s1", "a", "b"):
                    pp[key] += delta * SPACING
        if oab:
            if turn_s > ib * SPACING:
                turn_s += delta * SPACING
            back = [v + delta * SPACING if v > ib * SPACING else v for v in back]
        limit = ia
        signed = math.degrees(math.atan2(d_in[0] * d_out[1] - d_in[1] * d_out[0], float(np.dot(d_in, d_out))))
        done.append({"i": ia + mseg // 2, "x": float(C[0]), "z": float(C[1]), "turn": round(signed, 1),
                     "arms": len(dirs), "din": [float(d_in[0]), float(d_in[1])],
                     "dout": [float(d_out[0]), float(d_out[1])]})
    if not done:
        return []
    route.x, route.z = x, z
    route.y = y
    if oab:
        route.turn_s = turn_s
        route.back = (back[0], back[1])
        route.by_position = True          # the legs may now differ in length: gpx.Route matches them by position
    route.half_width = np.full(len(x), 3.0, dtype=np.float32)
    route.surface = np.zeros(len(x), dtype=np.float32)
    route._kd = None
    route.recompute()
    out = [{"s": round(c["i"] * SPACING, 1), "x": c["x"], "z": c["z"], "turn": c["turn"], "roads": c["arms"],
            "din": c["din"], "dout": c["dout"]} for c in done]
    log(f"  Junction corners: {len(out)} turns at mapped junctions redrawn at {CORNER_R:.0f} m radius "
        f"(s {', '.join(str(int(c['s'])) for c in sorted(out, key=lambda c: c['s']))})")
    return sorted(out, key=lambda c: c["s"])


BOX_KERB_R = 2.0         # m: kerb radius at the corners of a junction box (square, as the owner's diagram)
BOX_ARM_REACH = 18.0     # m: side roads whose mouth is this close to a junction's centre belong to it
PATH_HW = 2.2            # m: a route half width under this is a path (cycle track / footway), not a road
PATH_RANK = 1.0          # its rank in a box where it crosses a road
BOX_MAX_R = 16.0         # m: a junction needing a bigger circle stays ordinary side roads (shallow
                         # angles, staggered pairs), except a redrawn turn (up to BOX_MAX_R_TURN)
BOX_MAX_R_TURN = 20.0


def _perp(u):
    return np.array([-u[1], u[0]])


def _arm_from_map(route, osm, roads_map, C, u, raw_height, rank_route):
    """A side road for a junction box from the mapped road leaving C in direction u (the general
    finder misses roads leaving a corner at a shallow angle to it)."""
    P, W, tree = roads_map
    near = tree.query_ball_point(C, 28.0)
    if not near:
        return None
    best = None
    for k in sorted(set(W[np.asarray(near)].tolist())):
        h = osm.highways[k]
        Q = _densify(np.asarray(h.pts, np.float64), 1.0)
        dq = np.hypot(Q[:, 0] - C[0], Q[:, 1] - C[1])
        i0 = int(np.argmin(dq))
        if dq[i0] > 14.0:
            continue
        for direction in (-1, 1):
            j = i0 + direction * 18
            if not 0 <= j < len(Q):
                continue
            v = Q[j] - Q[i0]
            v /= np.linalg.norm(v) + 1e-9
            if float(np.dot(v, u)) > math.cos(math.radians(25)):
                best = (h, Q, i0, direction)
                break
        if best is not None:
            break
    if best is None:
        return None
    h, Q, i0, direction = best
    d, _, _, s = route.nearest(Q[:, 0], Q[:, 1], 40.0)
    _, _, _, sc = route.nearest(np.array([C[0]]), np.array([C[1]]), 40.0)
    if not np.isfinite(sc[0]):
        return None
    s = np.where(np.isfinite(s), s, sc[0])
    s[i0] = sc[0]
    arm = _make_arm(route, h, Q, d, s, i0, i0, direction, raw_height, rank_route)
    if arm is None or not arm.build(route, lenient=True):
        return None
    return arm


def junction_boxes(route, arms, corners, signals, log=print, osm=None, raw_height=None, plan=None) -> list:
    """Square junctions (owner, 15 Nov 2026, with a diagram: "even if turning, this should be the
    layout of cross roads junction"): at every turn redrawn at a mapped junction and every signal
    site with side roads, the roads that meet are laid out as straight carriageways from one centre
    with tight kerbed corners (BOX_KERB_R). The game draws the box (junction_box.gd) in place of the
    route ribbon, the side roads' mouths and the pavements inside its circle `r`, with stop or
    give-way lines and signals on every approach. Side roads in a box are rebuilt with tight kerbs.
    Returns [{x, z, y, s, r, signals, roads: [{dx, dz, hw, rank, route (-1 in, +1 out, 0 side road),
    arm (index or -1), t (distance from the centre where its kerbs are straight again)}]}]."""
    rank_route = getattr(route, "road_rank", None)
    roads_map = _map_roads(osm) if (osm is not None and getattr(osm, "available", False) and osm.highways) else None
    added = 0
    cands = []
    for c in corners or ():
        cands.append({"C": np.array([c["x"], c["z"]]), "s": float(c["s"]), "din": np.array(c["din"]),
                      "dout": np.array(c["dout"]), "sig": False, "turn": True})
    for sg in signals or ():
        ss = float(sg["s"])
        near = [a for a in arms if a.kind == "road" and abs(a.s - ss) < 35.0]
        if not near:
            continue
        sj = float(np.mean([a.s for a in near]))
        hit = None
        for c in cands:
            if abs(c["s"] - ss) < 40.0:
                hit = c
        if hit is not None:
            hit["sig"] = True
            continue
        t = _route_tangent(route, sj)
        cands.append({"C": _route_point(route, sj), "s": sj, "din": t, "dout": t, "sig": True})
    # Busy junctions in built-up areas (a B-road or bigger meeting a main road): square boxes too,
    # given signals below when they seem necessary (owner, 15 Nov 2026: "add traffic lights to
    # junctions if it seems necessary").
    town = np.asarray(getattr(plan, "town", np.zeros(route.n, bool)), bool) if plan is not None else None
    for a in arms:
        if a.kind != "road" or town is None:
            continue
        i = int(np.clip(round(a.s / SPACING), 0, route.n - 1))
        rr = float(rank_route[i]) if rank_route is not None else 4.0
        if ROAD_RANK.get(a.osm_kind, 0) < 5 or rr < 5 or not town[i]:
            continue
        if any(abs(c["s"] - a.s) < 40.0 for c in cands):
            continue
        t = _route_tangent(route, a.s)
        cands.append({"C": _route_point(route, a.s), "s": float(a.s), "din": t, "dout": t, "sig": False})
    # A path the route follows crossing a mapped road (owner, 10 Dec 2026, Coast to Coast s10 km 3.98, where the cycle
    # path crosses Monument Park at a shallow angle: "road gets taken by hedges, create a crossing over the road for the
    # track"): the road's two halves were separate side roads whose mouths lay under the path's verge and boundaries.
    # Boxed, the road runs through as one carriageway, the box keeps hedges / walls off it, and the path gives way.
    for a in arms:
        if a.kind != "road":
            continue
        i = int(np.clip(round(a.s / SPACING), 0, route.n - 1))
        if float(route.half_width[i]) >= PATH_HW:
            continue
        if not any(b is not a and b.kind == "road" and b.side != a.side and abs(b.s - a.s) < 25.0 for b in arms):
            continue
        if any(abs(c["s"] - a.s) < 40.0 for c in cands):
            continue
        t = _route_tangent(route, a.s)
        cands.append({"C": _route_point(route, a.s), "s": float(a.s), "din": t, "dout": t, "sig": False, "path": True})
    boxes = []
    # Redrawn turns first, then the map's signal sites, then busy junctions (they give way on overlap).
    for c in sorted(cands, key=lambda c: (0 if c["din"] is not c["dout"] else 1 if c["sig"] else 2, c["s"])):
        C, s_c = c["C"], c["s"]
        i = int(np.clip(round(s_c / SPACING), 0, route.n - 1))
        is_turn = c.get("turn", False) or c.get("path", False)
        why = lambda m: log(f"  junction box at s {s_c:.0f}: {m}") if is_turn else None
        # A real second pass over the road (route.repeat), or on a roundabout's / turning loop's redrawn
        # stretch. (Was route.duplicate, which also marks the roads into a roundabout - there only to keep
        # hedges off them - so a junction 50 m before a roundabout got no box.)
        rep = getattr(route, "repeat", route.duplicate)
        guard = [(float(pp["a"]), float(pp["b"])) for pp in (getattr(route, "rb_passes", None) or ())]
        if rep[max(i - 20, 0):i + 21].any() or any(a - 30 < s_c < b + 30 for a, b in route.turnarounds) or \
                any(s_c - 25.0 < b and s_c + 25.0 > a for a, b in guard):
            why("repeated pass or roundabout")
            continue
        hw_r = float(route.half_width[i])
        # each of the route's two roads its own class, read 40 m out along it (the class is smoothed over
        # ~40 m, so at the centre of a junction where the route turns from a B-road onto an A-road both
        # read as A-roads and the B-road lost its give-way)
        nr = len(rank_route) if rank_route is not None else 0
        rr_in = float(rank_route[max(i - 20, 0)]) if nr else 4.0
        rr_out = float(rank_route[min(i + 20, nr - 1)]) if nr else 4.0
        if c.get("path"):
            rr_in = rr_out = PATH_RANK      # the path gives way to the road it crosses
        roads = [{"u": -c["din"] / np.linalg.norm(c["din"]), "hw": hw_r, "rank": rr_in, "route": -1, "arm": -1},
                 {"u": c["dout"] / np.linalg.norm(c["dout"]), "hw": hw_r, "rank": rr_out, "route": 1, "arm": -1}]
        members = []
        for k, a in enumerate(arms):
            if a.kind != "road" or float(np.linalg.norm(a.J - C)) > BOX_ARM_REACH:
                continue
            u = _arm_bearing(a, C, 12.0)
            if any(float(np.dot(u, r["u"])) > math.cos(math.radians(25)) for r in roads):
                continue    # the route's own road again, or a second way of a dual carriageway
            roads.append({"u": u, "hw": float(a.hw), "rank": float(ROAD_RANK.get(a.osm_kind, 3)), "route": 0, "arm": k})
            members.append(a)
        # Mapped roads at this junction that no side road covers yet: add them.
        if roads_map is not None and raw_height is not None:
            for ang in _road_dirs(roads_map, C, r_join=14.0):
                u = np.array([math.cos(ang), math.sin(ang)])
                if any(float(np.dot(u, r["u"])) > math.cos(math.radians(25)) for r in roads):
                    continue
                deg = math.degrees(ang)
                a = _arm_from_map(route, osm, roads_map, C, u, raw_height, rank_route)
                if a is None:
                    why(f"mapped road towards {deg:.0f} deg: no side road could be built for it")
                    continue
                au = _arm_bearing(a, C, 12.0)
                if any(float(np.dot(au, r["u"])) > math.cos(math.radians(25)) for r in roads):
                    why(f"mapped road towards {deg:.0f} deg: the box has it already")
                    continue    # the road it found is one the box has already (a road that bends: the
                                # map's bearing 14-28 m out is not the bearing of its mouth)
                a20 = _arm_bearing(a, C, 20.0)
                if any(float(np.linalg.norm(o.J - a.J)) < 20.0
                       and float(np.dot(_arm_bearing(o, C, 20.0), a20)) > math.cos(math.radians(20.0)) for o in arms):
                    why(f"mapped road towards {deg:.0f} deg: a side road already")
                    continue    # ... or one that is a side road already. Both used to be added again:
                                # the same road twice, one on top of the other (Demo Loop: 5 of them)
                arms.append(a)
                roads.append({"u": au, "hw": float(a.hw), "rank": float(ROAD_RANK.get(a.osm_kind, 3)), "route": 0,
                              "arm": len(arms) - 1})
                members.append(a)
                added += 1
        # A redrawn turn is boxed even with no side road found (a square corner: the two roads only);
        # without, it showed as the route's 11 m curve (Demo Loop km 12.09, 13.65).
        if len(roads) < (2 if c["din"] is not c["dout"] else 3):
            continue
        # Lights where they seem necessary though the map has none: in a built-up area, two roads of
        # B-road rank or more, or a crossroads where the second-busiest road is at least a C-road.
        guessed = False
        if not c["sig"] and town is not None and town[i]:
            # the busiest road counts once: its carrying-on on the far side of the junction is the same road
            # (2 Dec 2026: an A-road with a residential street off it got lights, read as "two A-roads")
            top = max(roads, key=lambda r: r["rank"])
            others = [r for r in roads if r is not top]
            cont = min(others, key=lambda r: float(np.dot(r["u"], top["u"])), default=None)
            if cont is not None and float(np.dot(cont["u"], top["u"])) < -0.7:
                others = [r for r in others if r is not cont]
            rk = [top["rank"]] + sorted((r["rank"] for r in others), reverse=True) + [0.0]
            if (len(roads) >= 4 and rk[0] >= 6 and rk[1] >= 5) or (rk[0] >= 7 and rk[1] >= 6):
                c["sig"] = True
                guessed = True
        # Tight kerbs on the side roads' own mouths, so they meet the box neatly.
        for a in members:
            a.radius = BOX_KERB_R
            a._cache.clear()
            a.build(route, lenient=True)
        turn_box = c["din"] is not c["dout"]
        r_box = 0.0
        for _refine in range(3):
            roads.sort(key=lambda r: math.atan2(r["u"][1], r["u"][0]))
            for r in roads:
                r["t"] = r["hw"] + 1.0
            for k in range(len(roads)):
                ra, rb = roads[k], roads[(k + 1) % len(roads)]
                # The gap from this road round to the next (by increasing angle). About 180 degrees: a
                # straight kerb; more: the outside of a turn. Neither has an inner corner to fit.
                gap = (math.atan2(rb["u"][1], rb["u"][0]) - math.atan2(ra["u"][1], ra["u"][0])) % (2 * math.pi)
                if len(roads) < 2 or abs(gap - math.pi) < math.radians(14.0) or gap > math.pi:
                    continue
                na = _perp(ra["u"])               # this road's edge on the gap's side (its direction + 90 deg)
                nb = -_perp(rb["u"])              # the next road's (- 90 deg)
                A = _intersect(C + na * ra["hw"], ra["u"], C + nb * rb["hw"], rb["u"])
                if A is None:
                    continue
                T1, T2, _ = _fillet(A, ra["u"], rb["u"], BOX_KERB_R)
                ra["t"] = max(ra["t"], float(np.dot(T1 - C, ra["u"])) + 0.6)
                rb["t"] = max(rb["t"], float(np.dot(T2 - C, rb["u"])) + 0.6)
            r_box = max(r["t"] for r in roads) + 2.0
            # ... and big enough to cover the route's own turn and the side roads' flared mouths.
            r_box = max(r_box, float(np.linalg.norm(C - _route_point(route, s_c))) + 2.0)
            for a in members:
                m = getattr(a, "mouth_rows", 0)
                if a.verts is not None and m:
                    V = a.verts.reshape(a.rows, COLS, STRIDE)[:m, 1:-1]
                    r_box = max(r_box, float(np.hypot(V[..., 0] - C[0], V[..., 2] - C[1]).max()) + 0.5)
            if turn_box:
                phi = math.acos(float(np.clip(np.dot(-c["din"], c["dout"]), -1, 1)))
                r_box = max(r_box, CORNER_R / math.tan(max(phi, 0.3) / 2) + 2.0)
            # Each side road again, by where it is at the circle just worked out (it may bend).
            moved = False
            for r in roads:
                if r["arm"] >= 0:
                    u2 = _arm_bearing(arms[r["arm"]], C, min(r_box, BOX_MAX_R_TURN if turn_box else BOX_MAX_R))
                    if float(np.dot(u2, r["u"])) < math.cos(math.radians(2.0)):
                        r["u"] = u2
                        moved = True
            if not moved:
                break
        if r_box > (BOX_MAX_R_TURN if turn_box else BOX_MAX_R):
            if not turn_box:
                continue          # stays ordinary side roads
            r_box = BOX_MAX_R_TURN
        if any(math.hypot(C[0] - b["x"], C[1] - b["z"]) < r_box + b["r"] + 4.0 for b in boxes):
            why("overlaps another")
            continue              # would overlap the junction just before it
        _, yc, _, _ = route.nearest(np.array([C[0]]), np.array([C[1]]), 40.0)
        y = float(yc[0]) if np.isfinite(yc[0]) else float(route.y[i])
        boxes.append({"x": round(float(C[0]), 2), "z": round(float(C[1]), 2), "y": round(y, 3),
                      "s": round(s_c, 1), "r": round(r_box, 2), "signals": bool(c["sig"]), "guessed": guessed,
                      "kerb": BOX_KERB_R,
                      "roads": [{"dx": round(float(r["u"][0]), 4), "dz": round(float(r["u"][1]), 4),
                                 "hw": round(r["hw"], 2), "rank": r["rank"], "route": r["route"],
                                 "arm": r["arm"], "t": round(r["t"], 2)} for r in roads]})
    boxes.sort(key=lambda b: b["s"])
    log(f"  Junction boxes: {len(boxes)} ({sum(b['signals'] for b in boxes)} with signals, "
        f"{sum(b['guessed'] for b in boxes)} of them not on the map), "
        f"{sum(len(b['roads']) for b in boxes)} approaches, {added} side roads added from the map")
    return boxes


BRIDGE_CLEAR = 2.2       # m from the water surface up to a side-road bridge's deck
BRIDGE_APPROACH = 8.0    # m of road either side of the water that rises / stays with the deck


def _ring_contains(ring, P):
    ring = np.asarray(ring, np.float64)
    a, b = ring, np.roll(ring, -1, axis=0)
    x, z = P[:, 0][:, None], P[:, 1][:, None]
    c = ((a[:, 1] > z) != (b[:, 1] > z)) & (x < (b[:, 0] - a[:, 0]) * (z - a[:, 1]) / (b[:, 1] - a[:, 1] + 1e-12) + a[:, 0])
    return (c.sum(1) % 2) == 1


def _water_along(water, P):
    """(wet mask, water surface height) at points P: inside a lake / water area, or within a river's
    half width + 1 m."""
    wet = np.zeros(len(P), bool)
    lvl = np.full(len(P), -1e9)
    for lk in getattr(water, "lakes", []):
        bx0, bz0, bx1, bz1 = lk["bbox"]
        m = (P[:, 0] > bx0) & (P[:, 0] < bx1) & (P[:, 1] > bz0) & (P[:, 1] < bz1)
        if not m.any():
            continue
        inside = np.zeros(len(P), bool)
        for r in lk["outer"]:
            inside |= _ring_contains(r, P)
        for r in lk["inner"]:
            inside &= ~_ring_contains(r, P)
        wet |= inside
        lvl = np.where(inside, np.maximum(lvl, lk["level"]), lvl)
    if getattr(water, "river_tree", None) is not None:
        d, i = water.river_tree.query(P, distance_upper_bound=60.0)
        ok = np.isfinite(d)
        rd = water.river_data[np.where(ok, i, 0)]
        hit = ok & (d < rd[:, 3] / 2 + 1.0)
        wet |= hit
        lvl = np.where(hit, np.maximum(lvl, rd[:, 2] - 0.3), lvl)
    return wet, lvl


def _spans(mask, ws, gap=6.0, min_len=3.0):
    out = []
    idx = np.flatnonzero(mask)
    if not len(idx):
        return out
    start = prev = idx[0]
    for k in idx[1:]:
        if ws[k] - ws[prev] > gap:
            out.append((start, prev))
            start = k
        prev = k
    out.append((start, prev))
    return [(a, b) for a, b in out if ws[b] - ws[a] >= min_len]


def bridge_arms(arms, water, route, log=print) -> int:
    """Side roads over water (owner, 15 Nov 2026: "the road to the right now crosses water so should be
    a bridge"). For every water span along a side road: the arm is made long enough to reach the far
    bank, its deck runs straight between the banks at least BRIDGE_CLEAR above the water (ramps
    either side kept to ARM_GRADE), and the span is recorded in `arm.bridges` [(w0, w1, water_y)] for
    ArmIndex (no ground levelled under it, so the water stays) and for the game, which draws the
    parapets, deck edges and piers (furniture.gd)."""
    if water is None:
        return 0
    n = 0
    for k, a in enumerate(arms):
        if a.kind != "road" or a.pts is None or len(a.pts) < 4:
            continue
        wet, lvl = _water_along(water, a.pts)
        if not wet.any():
            continue
        sp = _spans(wet, a.st)
        if not sp:
            continue
        # Water right up to the arm's end: remake it longer, to the far bank and beyond.
        if a.st[sp[-1][1]] > a.length - 15.0 and getattr(a, "src", None) is not None:
            for extra in (80.0, 160.0, 240.0):
                b2 = _make_arm(route, *a.src[:9], level=a.src[9], max_len=a.length + extra, remake=True)
                if b2 is None:
                    break
                b2.radius = a.radius
                if not b2.build(route, lenient=True):
                    break
                arms[k] = a = b2
                wet, lvl = _water_along(water, a.pts)
                sp = _spans(wet, a.st)
                if not sp or a.st[sp[-1][1]] < a.length - 15.0:
                    break
        if not sp:
            continue
        y = a.y.copy()
        st = a.st
        bridges = []
        for i0, i1 in sp:
            w0, w1 = float(st[i0]), float(st[i1])
            wl = float(lvl[i0:i1 + 1].max())
            ia = int(np.searchsorted(st, w0 - BRIDGE_APPROACH))
            ib = min(int(np.searchsorted(st, w1 + BRIDGE_APPROACH)), len(st) - 1)
            ya, yb = float(y[ia]), float(y[ib])
            seg = slice(ia, ib + 1)
            f = (st[seg] - st[ia]) / max(st[ib] - st[ia], 1e-6)
            deck = np.maximum(ya + (yb - ya) * f, wl + BRIDGE_CLEAR)
            y[seg] = deck
            # ramps up to the deck, no steeper than ARM_GRADE
            for j in range(ia - 1, -1, -1):
                y[j] = max(y[j], y[j + 1] - ARM_GRADE * (st[j + 1] - st[j]))
            for j in range(ib + 1, len(y)):
                y[j] = max(y[j], y[j - 1] - ARM_GRADE * (st[j] - st[j - 1]))
            bridges.append((round(w0, 1), round(w1, 1), round(wl, 2)))
        a.y = y
        a.bridges = bridges
        a._cache.clear()
        a.build(route, lenient=True)
        n += len(bridges)
    if n:
        log(f"  Side-road bridges: {n} over water")
    return n


def signal_sites(route, osm) -> list:
    """Traffic signals from the map along the route: [{s, nodes}], nodes within SIGNAL_REACH m of the
    road edge grouped when closer than SIGNAL_CLUSTER m along it (a junction's signals are usually
    mapped on each approach). The game puts signal junctions or pelican crossings there."""
    if not (osm and getattr(osm, "signals", None)):
        return []
    P = np.asarray(osm.signals, np.float64)
    d, _, hwr, s = route.nearest(P[:, 0], P[:, 1], 40.0)
    ok = np.isfinite(d) & (d < np.where(np.isfinite(hwr), hwr, 3.0) + SIGNAL_REACH)
    # (route.nearest answers with the first pass over a road, so nothing here is on a repeated pass)
    ss = [float(sv) for sv in s[ok]]
    ss.sort()
    out = []
    for sv in ss:
        if out and sv - out[-1]["_last"] < SIGNAL_CLUSTER:
            g = out[-1]
            g["_sum"] += sv
            g["nodes"] += 1
            g["_last"] = sv
        else:
            out.append({"_sum": sv, "nodes": 1, "_last": sv})
    return [{"s": round(g["_sum"] / g["nodes"], 1), "nodes": g["nodes"]} for g in out]


class _Way:
    """Stand-in for an OSM highway: a made-up side road or track (procedural_arms)."""

    def __init__(self, kind, pts, tags=None):
        self.kind, self.pts, self.tags = kind, pts, tags or {}


def procedural_arms(route, plan, raw_height, water=None, bridges=(), seed=0, log=print, side_roads=True,
                    existing=()) -> list:
    """Made-up junctions: side roads every few hundred metres in towns and every 0.5-2 km in the
    country (now and then a crossroads or a staggered pair; only with side_roads, i.e. when the map
    has no roads), plus farm tracks into the fields and forestry tracks into the woods. They avoid
    tight bends, steep pitches, bridges, repeated passes, rivers, ground too steep for a road to climb
    and the `existing` arms (the map's side roads), and keep apart."""
    rng = np.random.default_rng([seed & 0xFFFFFFFF, 0x51DE])
    n = route.n
    L = route.length
    rank_route = getattr(route, "road_rank", None)
    head = np.unwrap(np.arctan2(np.gradient(route.z), np.gradient(route.x)))
    grade = np.abs(gaussian_filter1d(np.asarray(route.grade, np.float64) * 100, 10, mode="nearest"))
    dup = np.asarray(route.duplicate) > 0.5
    taken: list[tuple[float, int, str]] = [(a.s, a.side, "road") for a in existing]   # (s, side, kind)

    def site_ok(s, side, kind, clear):
        i = int(np.clip(round(s / SPACING), 0, n - 1))
        if s < 40 or s > L - 40 or dup[max(0, i - 15):i + 16].any():
            return False
        k = int(25 / SPACING)
        if abs(head[min(n - 1, i + k)] - head[max(0, i - k)]) > math.radians(28):   # on a bend
            return False
        if grade[i] > (9.0 if kind == "road" else 12.0):
            return False
        if any(b["s0"] - 40 < s < b["s1"] + 40 for b in bridges):
            return False
        for s2, side2, k2 in taken:
            if side2 != side and kind == k2 == "road" and abs(s - s2) < 2.0:
                continue   # crossroads
            gap = clear if (k2 == "road" or kind == "road") else 30.0
            if abs(s - s2) < (gap if side2 == side else min(gap, 14.0 if kind == k2 == "road" else gap * 0.6)):
                return False
        return True

    def way_for(s, side, kind):
        """Centreline from the route outwards: leaves at 55-125 degrees, then wanders gently."""
        i = int(np.clip(round(s / SPACING), 0, n - 1))
        J = _route_point(route, s)
        t = _route_tangent(route, s)
        nrm = np.array([-t[1], t[0]]) * side
        a0 = math.atan2(nrm[1], nrm[0]) + side * math.radians(rng.uniform(-35, 35))
        length = 120.0 if kind == "road" else 40.0
        m = int(length)
        turn = np.cumsum(rng.normal(0, 1, m))
        turn = gaussian_filter1d(turn, 12, mode="nearest")
        turn = (turn - turn[0]) * math.radians(rng.uniform(4, 14)) / (np.abs(turn).max() + 1e-9) * 2
        turn[:15] *= np.linspace(0, 1, 15)   # straight out of the mouth
        ang = a0 + turn
        P = J + np.cumsum(np.column_stack([np.cos(ang), np.sin(ang)]), 0)
        P = np.vstack([J, P])
        if water is not None and water.river_tree is not None:
            dd, kk = water.river_tree.query(P, distance_upper_bound=40.0)
            hit = np.isfinite(dd)
            if hit.any() and (dd[hit] < water.river_data[kk[hit], 3] / 2 + 4.0).any():
                return None
        T = raw_height(P[:, 0], P[:, 1])
        yj = float(route.y[i])
        reach = min(len(P) - 1, 60 if kind == "road" else 25)
        if abs(float(T[reach]) - yj) > 0.15 * reach + 1.5:   # a road couldn't climb that
            return None
        tags = {"surface": "gravel"} if kind != "road" else {}
        osm_kind = {"road": "residential" if plan.town[i] else "unclassified", "track": "track"}[kind]
        return _Way(osm_kind, P, tags)

    found = []

    def try_add(s, side, kind, clear):
        if not site_ok(s, side, kind, clear):
            return False
        w = way_for(s, side, kind)
        if w is None:
            return False
        P = w.pts
        d, _, _, sp = route.nearest(P[:, 0], P[:, 1], 40.0)
        d = np.where(np.isfinite(d), d, 1e9)
        sp = np.where(np.isfinite(d), sp, s)
        sp[0] = s
        # Where the ground beside the road is kept level with it (plan.shelf: house plots), the
        # side road stays level that far too, instead of dropping away between the plots.
        i_s = int(np.clip(round(s / SPACING), 0, route.n - 1))
        level = float(plan.shelf[0 if side < 0 else 1, i_s]) if plan is not None and hasattr(plan, "shelf") else 0.0
        arm = _make_arm(route, w, P, d, sp, 0, 0, 1, raw_height, rank_route, level=level)
        if arm is None or arm.side != side:
            return False
        found.append(arm)
        taken.append((s, side, kind))
        return True

    # Side roads.
    s = rng.uniform(150.0, 600.0) if side_roads else L
    while s < L - 60:
        i = int(np.clip(round(s / SPACING), 0, n - 1))
        town = bool(plan.town[i])
        side = 1 if rng.random() < 0.5 else -1
        placed = False
        for nudge in (0.0, 25.0, -25.0, 55.0, -55.0, 90.0):
            if try_add(s + nudge, side, "road", 35.0 if town else 60.0):
                placed = True
                s += nudge
                break
        if placed and rng.random() < (0.3 if town else 0.18):
            # Crossroads, or a staggered junction a few lengths along.
            off = 0.0 if rng.random() < 0.5 else rng.uniform(18.0, 35.0) * (1 if rng.random() < 0.5 else -1)
            try_add(s + off, -side, "road", 35.0 if town else 60.0)
        # British worlds use the plan's moor (the region's moor line, V-011); other worlds keep the plain
        # height test, which plan.moor's hysteresis and minimum length would change.
        if getattr(plan, "regions", None) is not None:
            moor = bool(plan.moor[i])
        else:
            moor = bool(route.y[i] > plan.upland_m)
        s += rng.uniform(110.0, 320.0) if town else rng.uniform(450.0, 1800.0) * (1.8 if moor else 1.0)
    # Farm tracks into the fields and forestry tracks into the woods.
    for si, side in enumerate((-1, 1)):
        s = rng.uniform(100.0, 700.0)
        while s < L - 60:
            i = int(np.clip(round(s / SPACING), 0, n - 1))
            if not plan.town[i] and (plan.kind[si, i] != 0 or plan.forest[si, i]):
                for nudge in (0.0, 20.0, -20.0, 45.0):
                    if try_add(s + nudge, side, "track", 40.0):
                        break
            s += rng.uniform(700.0, 1700.0) if plan.forest[si, i] else rng.uniform(500.0, 1400.0)
    arms = _dedup(found)
    good = [a for a in arms if a.build(route)]
    nroad = sum(a.kind == "road" for a in good)
    log(f"  Junctions (procedural): {nroad} side roads, {len(good) - nroad} farm/forestry tracks")
    return good


def all_arms(route, plan, raw_height, osm, water=None, bridges=(), seed=0, log=print) -> list:
    """The side roads: the map's real ones when there is map data (owner, 15 Nov 2026: "real side
    streets"), made-up ones otherwise; farm and forestry tracks are always made up."""
    real = find_arms(route, osm, raw_height, log=log, roads_only=True, plan=plan) if osm and osm.available else []
    made = procedural_arms(route, plan, raw_height, water=water, bridges=bridges, seed=seed, log=log,
                           side_roads=not real, existing=real)
    return real + made


def _make_arm(route, h, P, d, s, kc, k0, direction, raw_height, rank_route, level=0.0, max_len=None, remake=False):
    arm = _make_arm0(route, h, P, d, s, kc, k0, direction, raw_height, rank_route, level, max_len, remake)
    if arm is not None:
        arm.src = (h, P, d, s, kc, k0, direction, raw_height, rank_route, level)   # to remake it longer
    return arm


def _make_arm0(route, h, P, d, s, kc, k0, direction, raw_height, rank_route, level=0.0, max_len=None, remake=False):
    ks = np.arange(k0 + direction, -1 if direction < 0 else len(P), direction)
    if len(ks) < 12:
        return None
    out = P[ks]
    dout = np.where(np.isfinite(d[ks]), d[ks], 1e9)
    sj = float(s[kc])
    i = int(np.clip(round(sj / SPACING), 0, route.n - 1))
    hw_main = float(route.half_width[i])
    access = h.kind in ACCESS
    in_town = (not access and bool(_STREETS) and _STREETS["town"] is not None and bool(_STREETS["town"][i]))
    street = in_town and max_len is None
    # A remake (bridge_arms: longer, over the water) follows the street's ways too; without that it had only
    # the first mapped way and ended on its own bridge (Demo Loop km 1.45: 30 m, the far bank never reached).
    if street or (remake and in_town):
        # a built-up mouth: the street carries on along the map's connected ways (it is often several)
        more = _chain(h, out[-1], out[-1] - out[max(len(out) - 6, 0)], STREET_LEN)
        if len(more):
            dm, _, _, _ = route.nearest(more[:, 0], more[:, 1], 40.0)
            out = np.vstack([out, more])
            dout = np.concatenate([dout, np.where(np.isfinite(dm), dm, 1e9)])
        max_len = STREET_LEN if street else max_len
    # Side roads stay compact (2.6-3.2 m), while main-road continuations (B-roads / A-roads,
    # rank >= 6) keep their wider main-road width (3.4-4.2 m) so turning off a main road reads clearly.
    arm_rk = ROAD_RANK.get(h.kind, 4)
    hw_hi = 4.2 if arm_rk >= 6 else SIDE_HW[1]
    hw = 1.7 if access else float(np.clip(HIGHWAY_HALF_WIDTH.get(h.kind, 2.8), SIDE_HW[0], hw_hi))
    # It must really leave the road: well clear of it within the first 30 m.
    if not (dout[:30] > hw_main + hw + 5).any():
        return None
    # ... and stop if it comes back alongside the route later.
    left_road = np.flatnonzero(dout > hw_main + hw + 3)
    stop = len(out)
    if len(left_road):
        back = np.flatnonzero((dout < hw_main + hw + 1) & (np.arange(len(out)) > left_road[0]))
        if len(back):
            stop = max(0, back[0] - 3)
    if os.environ.get("VELOSCAPE_ARM_DEBUG") and abs(sj - float(os.environ["VELOSCAPE_ARM_DEBUG"])) < 15:
        print("ARMDBG s %.1f %s street %s max_len %s hw_main %.2f hw %.2f out %d stop %d left %s back %s dout[:60:5] %s"
              % (sj, h.kind, street, max_len, hw_main, hw, len(out), stop, left_road[:1],
                 np.flatnonzero((dout < hw_main + hw + 1))[:5], np.round(dout[:60:5], 1)))
    J = _route_point(route, sj)
    pts = _densify(np.vstack([J, out[:stop]]), 1.0)
    st = np.concatenate([[0.0], np.cumsum(np.hypot(*np.diff(pts, axis=0).T))])
    max_len = max_len or ARM_LEN["access" if access else "road"]
    keep = st <= max_len
    pts, st = pts[keep], st[keep]
    if st[-1] < (12.0 if access else 20.0):
        return None
    t = _route_tangent(route, sj)
    k12 = min(int(np.searchsorted(st, 12.0)), len(pts) - 1)
    v = pts[k12] - J
    v /= np.linalg.norm(v) + 1e-9
    if abs(float(np.dot(v, t))) > 0.9:  # merging at a shallow angle: not a junction we draw
        return None
    nrm = np.array([-t[1], t[0]])
    side = 1 if np.dot(v, nrm) > 0 else -1
    # A road leaving at a slant comes out square to the main road for its first metres, then joins
    # the map's line once that is well clear of the road (a slanted mouth was a long, wide opening).
    if not access:
        n_side = nrm * side
        k25 = min(int(np.searchsorted(st, 25.0)), len(pts) - 1)
        vf = pts[k25] - J
        vf /= np.linalg.norm(vf) + 1e-9
        if float(np.dot(vf, n_side)) < math.cos(math.radians(SQUARE_WITHIN)):
            dd, _, _, _ = route.nearest(pts[:, 0], pts[:, 1], 80.0)
            clear = np.flatnonzero((~np.isfinite(dd)) | (dd > hw_main + hw + 8.0))
            clear = clear[clear > 0]
            if len(clear):
                # out square (leaning MOUTH_SLANT towards where the road goes), then one smooth bend
                # into the map's line (_bend_to_line), clear of the main road
                along = t if float(np.dot(vf, t)) > 0 else -t
                sl = math.radians(MOUTH_SLANT)
                e0 = n_side * math.cos(sl) + along * math.sin(sl)
                P0 = J + e0 * ((hw_main + hw + 3.0) / math.cos(sl))
                lim = hw_main + hw + 1.0

                def _clear_of_road(cv):
                    # clear of the main road all the way, and well clear where it meets the map's line (a
                    # bend back towards a road running alongside - a slip road, a dual carriageway's other
                    # side - made a wedge)
                    d2, _, _, _ = route.nearest(cv[:, 0], cv[:, 1], 40.0)
                    far = ~np.isfinite(d2)
                    return bool(np.all(far[1:] | (d2[1:] > lim)) and (far[-1] or d2[-1] > lim + 5.0))

                tail = _bend_to_line(P0, e0, pts, int(clear[0]), _clear_of_road)
                if tail is not None:
                    pts = _densify(np.vstack([J, tail]), 1.0)
                else:
                    stub = J + n_side * (hw_main + hw + 3.0)
                    new = _densify(np.vstack([J, stub, pts[clear[0]:]]), 1.0)
                    sm = np.column_stack([gaussian_filter1d(new[:, 0], 2.0, mode="nearest"),
                                          gaussian_filter1d(new[:, 1], 2.0, mode="nearest")])
                    sm[:6] = new[:6]                                    # the mouth stays straight and square
                    pts = sm
                st = np.concatenate([[0.0], np.cumsum(np.hypot(*np.diff(pts, axis=0).T))])
                keep = st <= max_len
                pts, st = pts[keep], st[keep]
                if st[-1] < 20.0:
                    return None
    # Road heights: route level at the junction, then the (smoothed) terrain, grade-limited.
    T = gaussian_filter1d(raw_height(pts[:, 0], pts[:, 1]), 8, mode="nearest")
    yj = float(np.interp(sj / SPACING, np.arange(route.n), route.y))
    y = yj + (T - yj) * smoothstep(hw_main + level, hw_main + level + 20.0, st)
    for k in range(1, len(y)):
        ds = st[k] - st[k - 1]
        y[k] = np.clip(y[k], y[k - 1] - ARM_GRADE * ds, y[k - 1] + ARM_GRADE * ds)
    town_len = 0.0
    if street:
        # as far as it is built-up (from near the mouth), plus a little; never where the grade-limited road
        # has left the ground by more than 3 m (it would stand on an embankment or in a cutting)
        bu = _built_up(pts, hw, h.kind)
        k0b = int(np.searchsorted(st, 40.0))
        if bu[: max(k0b, 1)].any():
            first = int(np.flatnonzero(bu)[0])
            gap = np.flatnonzero(~bu[first:])
            last = first + (int(gap[0]) - 1 if len(gap) else len(bu) - 1 - first)
            town_len = float(st[last])
        off = np.flatnonzero((np.abs(y - T) > 3.0) & (st > 30.0))
        if len(off):
            town_len = min(town_len, float(st[off[0]]) - 10.0)
        keep_len = max(ARM_LEN["road"], town_len + STREET_TAIL) if town_len >= STREET_MIN else ARM_LEN["road"]
        if len(off):
            keep_len = min(keep_len, max(float(st[off[0]]), 20.0))
        keep = st <= keep_len
        pts, st, y = pts[keep], st[keep], y[keep]
        town_len = max(0.0, min(town_len, float(st[-1])))
        if st[-1] < 20.0:
            return None
    surf = h.tags.get("surface", "")
    surface = 1 if surf in GRAVEL_SURFACES or (h.kind == "track" and not surf) else 2 if surf in COBBLE_SURFACES else 0
    rank = ROAD_RANK[h.kind]
    rr = float(rank_route[i]) if rank_route is not None else 4.0
    # Tight kerbs: side roads run straight to the road they join (owner, 15 Nov 2026: "stop the
    # rounding of junctions, keep them straight to the joining road"; it was 6 m, 9 m on B-roads).
    radius = 2.2 if access else SIDE_KERB_R
    return Arm(kind="access" if access else "road", osm_kind=h.kind, side=side, s=sj, J=J, t=t, n=nrm * side,
               hw_main=hw_main, hw=hw, surface=surface, pts=pts, y=y.astype(np.float64), radius=radius,
               give_way=(not access) and rank <= rr + 0.5, town_len=town_len)


def _dedup(arms):
    arms.sort(key=lambda a: (a.kind != "road", -ROAD_RANK.get(a.osm_kind, 0), -a.hw))
    kept = []
    for a in arms:
        clash = False
        for k in kept:
            dj = float(np.linalg.norm(k.J - a.J))
            # same side road found twice, or the two ways of a dual carriageway (one road is enough)
            same_way = dj < 20.0 and np.dot(_v12(k), _v12(a)) > 0.7
            same_side = dj < 6.0 + k.radius + a.radius and np.dot(k.n, a.n) > 0.3  # overlapping mouths
            if same_way or same_side:
                clash = True
                break
        if not clash:
            kept.append(a)
    return kept


def _v12(a):
    k = min(12, len(a.pts) - 1)
    v = a.pts[k] - a.J
    return v / (np.linalg.norm(v) + 1e-9)


# -- terrain, clearance and export ---------------------------------------------------
class ArmIndex:
    """Nearest-arm lookups for terrain flattening and keeping scenery off side roads."""

    def __init__(self, arms, boxes=()):
        self.arms = arms
        # Junction boxes: (x, z, r, y) circles the game draws as one junction (road + kerbed corners).
        self.boxes = np.array([[b["x"], b["z"], b["r"], b["y"]] for b in boxes], np.float64).reshape(-1, 4)
        P, Y, HW = [], [], []
        for a in arms:
            out = a.st > a.hw_main / max(float(np.dot(a.v, a.n)), 0.3) - 0.5
            # Over a bridge the ground isn't levelled up to the road: the water stays under it.
            for w0, w1, _ in getattr(a, "bridges", ()):
                out &= ~((a.st > w0 - 2.0) & (a.st < w1 + 2.0))
            P.append(a.pts[out])
            Y.append(getattr(a, "y_surf", a.y)[out])
            HW.append(np.full(int(out.sum()), a.hw))
            V = a.verts.reshape(a.rows, COLS, STRIDE)[:, 1:-1].reshape(-1, STRIDE)
            for w0, w1, _ in getattr(a, "bridges", ()):
                V = V[~((V[:, 4] > w0 - 2.0) & (V[:, 4] < w1 + 2.0))]
            P.append(V[:, [0, 2]])
            Y.append(V[:, 1])
            HW.append(np.full(len(V), 0.6))
        self.P = np.concatenate(P)
        self.Y = np.concatenate(Y)
        self.HW = np.concatenate(HW)
        self.tree = cKDTree(self.P)
        self.J = np.array([a.J for a in arms])
        self.box = np.array([[a.pts[:, 0].min(), a.pts[:, 1].min(), a.pts[:, 0].max(), a.pts[:, 1].max()]
                             for a in arms]).reshape(-1, 4)

    def apply(self, X, Z, H, road_d, hw_med):
        """Flatten terrain under side roads; return (H, road distance that also counts side roads)."""
        d, k = self.tree.query(np.column_stack([X.ravel(), Z.ravel()]), distance_upper_bound=45.0, workers=_gpx.KD_WORKERS)
        d = d.reshape(X.shape)
        ok = np.isfinite(d)
        if not ok.any():
            return H, road_d
        kk = np.where(ok.ravel(), k, 0).reshape(X.shape)
        ya, ha = self.Y[kk], self.HW[kk]
        Lr = ya - 0.10   # flush with the side road (ceiling.CLEAR)
        bw = np.clip(np.abs(H - Lr) * 1.5, 5.0, 30.0)
        w = smoothstep(ha + 0.8, ha + 0.8 + bw, d)
        H = np.where(ok, Lr + (H - Lr) * w, H).astype(np.float32)
        d_eff = np.where(ok, np.minimum(np.nan_to_num(road_d, nan=1e9, posinf=1e9), d - ha + hw_med), road_d)
        # Bell-mouths count as road surface.
        x0, z0 = float(X[0, 0]), float(Z[0, 0])
        res = float(X[0, 1] - X[0, 0])
        x1, z1 = float(X[0, -1]), float(Z[-1, 0])
        img = None
        for a in self.near(x0, z0, x1, z1, 120.0):
            if img is None:
                img = Image.new("L", (X.shape[1], X.shape[0]), 0)
                draw = ImageDraw.Draw(img)
            draw.polygon([((p[0] - x0) / res + 0.5, (p[1] - z0) / res + 0.5) for p in a.outline], fill=1)
        if img is not None:
            m = np.asarray(img) > 0
            d_eff = np.where(m, np.minimum(d_eff, hw_med * 0.5), d_eff)
        # Junction boxes: level with the road over the whole circle, easing out over 6 m, and road
        # surface for scatter (no trees, walls or grass inside).
        for bx, bz, br, by in self.boxes:
            if bx + br + 8 < x0 or bx - br - 8 > x1 or bz + br + 8 < z0 or bz - br - 8 > z1:
                continue
            db = np.hypot(X - bx, Z - bz)
            Lb = by - 0.10
            wb = smoothstep(br, br + 6.0, db)
            H = np.where(db < br + 6.0, np.minimum(H, Lb + (H - Lb) * wb), H).astype(np.float32)
            d_eff = np.where(db < br + 0.5, np.minimum(d_eff, hw_med * 0.5), d_eff)
        return H, d_eff.astype(np.float32)

    def in_box(self, P, pad=0.0):
        """Points (N x 2) inside a junction box's circle (plus pad)."""
        P = np.atleast_2d(P)
        out = np.zeros(len(P), bool)
        for bx, bz, br, _ in self.boxes:
            out |= np.hypot(P[:, 0] - bx, P[:, 1] - bz) < br + pad
        return out

    def near(self, x0, z0, x1, z1, pad):
        if not len(self.J):
            return []
        # by each arm's extent (a side street can run 800 m from its junction); pad keeps the old reach
        # for the bell-mouth round the junction
        B = self.box
        m = (B[:, 2] > x0 - pad) & (B[:, 0] < x1 + pad) & (B[:, 3] > z0 - pad) & (B[:, 1] < z1 + pad)
        return [self.arms[k] for k in np.flatnonzero(m)]


def export(arms, route):
    """(vertex array, manifest dict) for the game."""
    verts, meta = [], []
    off = 0
    for a in arms:
        verts.append(a.verts)
        meta.append({"offset": off, "rows": a.rows, "hw": round(a.hw, 2), "surface": a.surface,
                     "length": round(a.length, 1), "give_way": bool(a.give_way), "gw_s": round(a.gw_s, 2),
                     "town": round(float(getattr(a, "town_len", 0.0)), 1),
                     "kind": a.kind, "osm": a.osm_kind, "s": round(a.s, 1), "side": a.side,
                     **({"bridges": [list(b) for b in a.bridges]} if getattr(a, "bridges", None) else {})})
        off += len(a.verts)
    marks = {"left": [], "right": [], "hazard": []}
    for a in arms:
        marks["right" if a.side > 0 else "left"].append([round(a.mouth_s[0], 1), round(a.mouth_s[1], 1)])
        if a.kind == "road":
            marks["hazard"].append([round(a.s - 40.0, 1), round(a.s + 40.0, 1)])
    data = np.concatenate(verts) if verts else np.zeros((0, STRIDE), np.float32)
    return data, {"file": "junctions.zf32", "stride": STRIDE, "cols": COLS, "arms": meta, "marks": marks}
