"""GPX parsing and route processing: projection, resampling, smoothing, gradient, climbs."""
from __future__ import annotations

import hashlib
import math
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field

import numpy as np
from scipy.ndimage import binary_dilation, gaussian_filter1d, median_filter
from scipy.spatial import cKDTree

EARTH_R = 6371008.8
DEG = math.pi / 180
SPACING = 2.0  # metres between route samples

# Route shape limits, so the ride physics never meets an impossible corner or a gradient spike:
R_MIN = 8.0        # tightest bend (m); sharper GPS corners are eased out (corner speed ~22 km/h)
EASE_ITERS = 120   # cap on easing passes, so a squeezed hairpin is rounded off, not pulled back
TURN_R = 9.0       # turning loop radius at a dead-end reversal (above R_MIN, so easing leaves it be)
R_VERT = 60.0      # tightest crest / dip (m): the gradient changes by at most 1/R_VERT per metre
G_MAX = 0.25       # steepest gradient: steeper stretches are spread over a longer distance
E_SMOOTH = 6       # GPX heights: Gaussian sigma in 2 m samples (12 m)
E_SMOOTH_BENDS = 4 # and again after the bends are eased (8 m)
STEP_EXCESS = 0.15 # a bit steeper than this above the median gradient of the ~80 m round it is a step
STEP_WINDOW = 41   # samples in that median (82 m)
STEP_SPREAD = 50   # sigma (samples, 100 m) the step's height is spread over

# Every route can be ridden round and round. One whose ends are within 50 yards of each other is
# closed into a loop; any other is a single line, and becomes an out-and-back: out to the end, round
# a turning circle (the "mini roundabout"), back down the same road, round another at the start.
LOOP_JOIN = 45.72      # m (50 yards)
LOOP_MIN_LEN = 250.0   # m: a track shorter than this is never taken for a loop
TURN_HW = 3.0          # m: a turning loop's road is at least this half width, and always tarmac
RB_LANE_HW = 2.3       # m: half width of the lane into / out of a roundabout where the two legs of an
                       # out-and-back route part before its ring


KD_WORKERS = -1      # threads for big KD-tree queries (build._init_worker sets 1 in the tile processes)


@dataclass
class Track:
    name: str
    lat: np.ndarray
    lon: np.ndarray
    ele: np.ndarray  # NaN where missing
    has_elevation: bool


def parse_gpx(path: str) -> Track:
    tree = ET.parse(path)
    root = tree.getroot()

    def local(tag: str) -> str:
        return tag.rsplit("}", 1)[-1]

    def find_all(name: str):
        return [e for e in root.iter() if local(e.tag) == name]

    pts = find_all("trkpt")
    if len(pts) < 2:
        pts = find_all("rtept")
    if len(pts) < 2:
        pts = find_all("wpt")
    if len(pts) < 2:
        raise ValueError("No track or route points found in GPX")

    name = None
    for container in ("trk", "rte", "metadata"):
        for c in find_all(container):
            for ch in c:
                if local(ch.tag) == "name" and (ch.text or "").strip():
                    name = ch.text.strip()
                    break
            if name:
                break
        if name:
            break
    if not name:
        import os

        name = os.path.splitext(os.path.basename(path))[0]

    lat, lon, ele = [], [], []
    for p in pts:
        try:
            la = float(p.get("lat"))
            lo = float(p.get("lon"))
        except (TypeError, ValueError):
            continue
        e = math.nan
        for ch in p:
            if local(ch.tag) == "ele":
                try:
                    e = float(ch.text)
                except (TypeError, ValueError):
                    pass
        lat.append(la)
        lon.append(lo)
        ele.append(e)
    ele_a = np.array(ele, dtype=np.float64)
    has_ele = np.count_nonzero(~np.isnan(ele_a)) > len(ele_a) * 0.5
    return Track(name, np.array(lat), np.array(lon), ele_a, bool(has_ele))


class Projection:
    """Local tangent plane: +X east, -Z north (Godot/three convention).

    ox, oz (journeys, build_journey.py): every section of a long route shares ONE plane (the journey's
    lat0 / lon0, so the same east-west scale) and is only shifted by (ox, oz) metres - a whole number
    of terrain tiles - so its own coordinates stay small. Section k's (x, z) = the journey's (x - ox_k,
    z - oz_k): sections differ by a translation only and line up exactly where they meet."""

    def __init__(self, lat0: float, lon0: float, ox: float = 0.0, oz: float = 0.0):
        self.lat0 = lat0
        self.lon0 = lon0
        self.ox = float(ox)
        self.oz = float(oz)
        self.kx = EARTH_R * DEG * math.cos(lat0 * DEG)
        self.kz = EARTH_R * DEG

    def to_local(self, lat, lon):
        return (np.asarray(lon) - self.lon0) * self.kx - self.ox, -(np.asarray(lat) - self.lat0) * self.kz - self.oz

    def to_latlon(self, x, z):
        return self.lat0 - (np.asarray(z) + self.oz) / self.kz, self.lon0 + (np.asarray(x) + self.ox) / self.kx

    def manifest(self) -> dict:
        """world.json "projection" (satellite.py and the game rebuild the same plane from it)."""
        return {"lat0": self.lat0, "lon0": self.lon0, "ox": self.ox, "oz": self.oz}

    @classmethod
    def from_manifest(cls, m: dict) -> "Projection":
        p = m.get("projection")
        if isinstance(p, dict):
            return cls(float(p["lat0"]), float(p["lon0"]), float(p.get("ox", 0.0)), float(p.get("oz", 0.0)))
        return cls(float(m["origin"]["lat"]), float(m["origin"]["lon"]))


def _resample(x, z, e, spacing):
    d = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(x), np.diff(z)))])
    total = d[-1]
    s = np.arange(0.0, total, spacing)
    if total - s[-1] > spacing * 0.5:
        s = np.append(s, total)
    return np.interp(s, d, x), np.interp(s, d, z), np.interp(s, d, e)


def _turns(x, z):
    """Signed heading change at each interior sample (radians)."""
    h = np.arctan2(np.diff(x), np.diff(z))
    return (np.diff(h) + np.pi) % (2 * np.pi) - np.pi


def _turn_loop(px: float, pz: float, heading: float) -> np.ndarray:
    """A turning loop from (px, pz) travelling along `heading` (atan2(dx, dz)): bear left 60 degrees,
    swing round clockwise through 300, bear left 60 again. With equal radii that ends back at the
    same point facing the other way. Returns its points (N x 2), not including the starting point."""
    a1 = math.radians(60.0)
    loop = []
    # heading = atan2(dx, dz) grows anticlockwise on the map (+X east, -Z north): +1 = bear left.
    for turn, ang in ((1.0, a1), (-1.0, math.pi + 2 * a1), (1.0, a1)):
        steps = max(2, int(ang * TURN_R / 0.5))
        for _ in range(steps):
            da = turn * ang / steps
            heading += da / 2
            px += math.sin(heading) * TURN_R * abs(da)
            pz += math.cos(heading) * TURN_R * abs(da)
            heading += da / 2
            loop.append((px, pz))
    return np.array(loop)


def _path_len(x, z) -> float:
    return float(np.hypot(np.diff(x), np.diff(z)).sum())


def _even_tail(x, z, e, k=50):
    """Re-space the last k steps evenly along the same path (closing a loop exactly leaves the very
    last step 1-3 m long)."""
    k = min(k, len(x) - 2)
    a = len(x) - 1 - k
    cd = np.r_[0.0, np.cumsum(np.hypot(np.diff(x[a:]), np.diff(z[a:])))]
    tgt = np.linspace(0.0, cd[-1], k + 1)
    x[a:], z[a:], e[a:] = np.interp(tgt, cd, x[a:]), np.interp(tgt, cd, z[a:]), np.interp(tgt, cd, e[a:])
    return x, z, e


def _reversed_join(x, z) -> bool:
    """True for a loop that arrives back at its start facing the way it came (a recorded
    out-and-back): the lap line then needs a turning loop, not just a join."""
    if len(x) < 16:
        return False
    h0 = math.atan2(x[6] - x[0], z[6] - z[0])
    h1 = math.atan2(x[-1] - x[-7], z[-1] - z[-7])
    return abs((h1 - h0 + math.pi) % (2 * math.pi) - math.pi) > 2.6


def _close_with_turn(x, z, e, spacing):
    """Close a recorded out-and-back: bring its last stretch onto the start point, then turn round
    there on a loop. Returns x, z, e and the loop's (start, end) distances along the route."""
    n = len(x)
    tail = max(10, int(n * 0.15))
    d = np.hypot(x[-tail:] - x[0], z[-tail:] - z[0])
    k = n - tail + int(np.argmin(d))
    x, z, e = x[:k + 1].copy(), z[:k + 1].copy(), e[:k + 1].copy()
    m = max(2, min(len(x) // 4, int(150 / spacing)))
    t = np.linspace(0.0, 1.0, m)
    w = t * t * (3 - 2 * t)
    x[-m:] += (x[0] - x[-1]) * w
    z[-m:] += (z[0] - z[-1]) * w
    e[-m:] += (e[0] - e[-1]) * w
    s0 = _path_len(x, z)
    loop = _turn_loop(float(x[0]), float(z[0]), math.atan2(x[0] - x[6], z[0] - z[6]))
    loop[-1] = (x[0], z[0])
    x = np.r_[x, loop[:, 0]]
    z = np.r_[z, loop[:, 1]]
    e = np.r_[e, np.full(len(loop), e[0])]
    s1 = _path_len(x, z)
    x, z, e = _resample(x, z, e, spacing)
    x[-1], z[-1], e[-1] = x[0], z[0], e[0]
    x, z, e = _even_tail(x, z, e)
    return x, z, e, (s0, s1)


def _out_and_back(x, z, e, spacing):
    """Turn a single-line route into one that can be ridden round and round: out to the end, round
    a turning loop just past it, back along the same road, and round another loop behind the start.
    Returns x, z, e and where things are along the new route (metres):
    turn_s = the far end (where the end gate goes), far = (start, end) of the far loop,
    back = (start, end) of the return leg, near = (start, end) of the loop at the start."""
    out_len = _path_len(x, z)
    far = _turn_loop(float(x[-1]), float(z[-1]), math.atan2(x[-1] - x[-4], z[-1] - z[-4]))
    far[-1] = (x[-1], z[-1])
    near = _turn_loop(float(x[0]), float(z[0]), math.atan2(x[0] - x[3], z[0] - z[3]))
    near[-1] = (x[0], z[0])
    far_len = _path_len(np.r_[x[-1], far[:, 0]], np.r_[z[-1], far[:, 1]])
    near_len = _path_len(np.r_[x[0], near[:, 0]], np.r_[z[0], near[:, 1]])
    nx = np.r_[x, far[:, 0], x[-2::-1], near[:, 0]]
    nz = np.r_[z, far[:, 1], z[-2::-1], near[:, 1]]
    ne = np.r_[e, np.full(len(far), e[-1]), e[-2::-1], np.full(len(near), e[0])]
    nx, nz, ne = _resample(nx, nz, ne, spacing)
    nx[-1], nz[-1], ne[-1] = nx[0], nz[0], ne[0]
    nx, nz, ne = _even_tail(nx, nz, ne)
    info = {"turn_s": out_len, "far": (out_len, out_len + far_len),
            "back": (out_len + far_len, 2 * out_len + far_len),
            "near": (2 * out_len + far_len, 2 * out_len + far_len + near_len)}
    return nx, nz, ne, info


def _turning_loops(x, z, e, log=None):
    """Replace each dead-end reversal (an out-and-back that doubles straight back on itself) with a
    turning loop, like the turning head at the end of a lane: bear left, swing round clockwise,
    bear left again back onto the road. Without it the route turns 180 degrees on the spot."""
    h = np.arctan2(np.diff(x), np.diff(z))
    n = len(h)
    w = 4
    if n < 2 * w + 2:
        return x, z, e, 0
    flip = np.zeros(n, bool)
    dh = np.abs((h[2 * w:] - h[:-2 * w] + np.pi) % (2 * np.pi) - np.pi)
    flip[w:n - w] = dh > 2.6
    tips = []
    k = 0
    while k < n:
        if flip[k]:
            j = k
            while j < n and flip[j]:
                j += 1
            seg = np.abs(_turns(x[k - 1:j + 2], z[k - 1:j + 2]))
            tips.append(k + int(np.argmax(seg)))
            k = j
        else:
            k += 1
    if not tips:
        return x, z, e, 0
    out_x, out_z, out_e = [], [], []
    last = 0
    made = 0
    for tip in tips:
        ia, ib = tip - 2, tip + 2
        if ia <= last + 2 or ib >= len(x) - 2:
            continue
        # Only a true dead end, where the way back retraces the way out (hairpins have their legs
        # apart: those are eased like any other bend).
        retrace = all(math.hypot(x[tip - m] - x[tip + m], z[tip - m] - z[tip + m]) < 2.0 + 0.15 * m
                      for m in (6, 12) if tip - m >= 0 and tip + m < len(x))
        if not retrace:
            continue
        d = np.array([x[ia] - x[ia - 3], z[ia] - z[ia - 3]])
        d /= max(np.linalg.norm(d), 1e-6)
        loop = _turn_loop(float(x[ia]), float(z[ia]), math.atan2(d[0], d[1]))
        out_x.append(x[last:ia + 1]); out_z.append(z[last:ia + 1]); out_e.append(e[last:ia + 1])
        out_x.append(loop[:, 0]); out_z.append(loop[:, 1])
        out_e.append(np.linspace(e[ia], e[ib], len(loop)))
        last = ib
        made += 1
    out_x.append(x[last:]); out_z.append(z[last:]); out_e.append(e[last:])
    x, z, e = np.concatenate(out_x), np.concatenate(out_z), np.concatenate(out_e)
    return x, z, e, made


def _ease_bends(x, z, e, spacing):
    """Round off bends tighter than R_MIN by repeatedly relaxing only the samples around them
    (and resampling as they shorten). Capped, so a hairpin squeezed between close legs is rounded
    as far as it can be instead of being dragged back down the hill."""
    limit = spacing / R_MIN
    for it in range(EASE_ITERS):
        bad = np.abs(_turns(x, z)) > limit
        if not bad.any():
            break
        m = np.zeros(len(x), bool)
        m[1:-1] = bad
        m = binary_dilation(m, iterations=2)
        m[0] = m[-1] = False
        xm = np.r_[x[0], 0.5 * (x[:-2] + x[2:]), x[-1]]
        zm = np.r_[z[0], 0.5 * (z[:-2] + z[2:]), z[-1]]
        x = np.where(m, 0.5 * x + 0.5 * xm, x)
        z = np.where(m, 0.5 * z + 0.5 * zm, z)
        if it % 6 == 5:
            x, z, e = _resample(x, z, e, spacing)
    return _resample(x, z, e, spacing)


def _is_loop(x, z, spacing) -> bool:
    """Same test as Route.closed: start and end within 50 yards of each other."""
    return math.hypot(x[0] - x[-1], z[0] - z[-1]) <= LOOP_JOIN and (len(x) - 1) * spacing > LOOP_MIN_LEN


def _close_loop(x, z, e, spacing):
    """Make a loop meet itself exactly. GPX loops rarely do (the sample stopped 8.9 m short), and
    the game wraps s = length straight to s = 0, so the rider jumped at the lap line. Trim any
    overshoot past the start, ease the last ~150 m onto the start point, smooth across the join with
    the loop wrapped round (only near the join), and make the two ends the same point."""
    n = len(x)
    tail = max(10, int(n * 0.15))
    d = np.hypot(x[-tail:] - x[0], z[-tail:] - z[0])
    k = n - tail + int(np.argmin(d))           # closest approach to the start (the end if it falls short)
    x, z, e = x[:k + 1].copy(), z[:k + 1].copy(), e[:k + 1].copy()
    m = max(2, min(len(x) // 4, int(150 / spacing)))
    t = np.linspace(0.0, 1.0, m)
    w = t * t * (3 - 2 * t)
    x[-m:] += (x[0] - x[-1]) * w
    z[-m:] += (z[0] - z[-1]) * w
    e[-m:] += (e[0] - e[-1]) * w
    # Smooth round the join (the arrays without their duplicate last point, wrapped), blending the
    # smoothed shape in only within ~60 samples of the join.
    xs = gaussian_filter1d(x[:-1], 5, mode="wrap")
    zs = gaussian_filter1d(z[:-1], 5, mode="wrap")
    es = gaussian_filter1d(e[:-1], 15, mode="wrap")
    j = np.arange(len(x) - 1)
    near = np.clip(1.0 - np.minimum(j, len(x) - 1 - j) / 60.0, 0.0, 1.0)
    x = np.r_[x[:-1] + (xs - x[:-1]) * near, 0.0]
    z = np.r_[z[:-1] + (zs - z[:-1]) * near, 0.0]
    e = np.r_[e[:-1] + (es - e[:-1]) * near, 0.0]
    x[-1], z[-1], e[-1] = x[0], z[0], e[0]
    x, z, e = _resample(x, z, e, spacing)
    x[-1], z[-1], e[-1] = x[0], z[0], e[0]   # resampling can stop up to 1 m short: close it exactly
    # That leaves the last step 1-3 m long; spread the difference evenly over the last ~100 m.
    k = min(50, len(x) - 2)
    a = len(x) - 1 - k
    cd = np.r_[0.0, np.cumsum(np.hypot(np.diff(x[a:]), np.diff(z[a:])))]
    tgt = np.linspace(0.0, cd[-1], k + 1)
    x[a:], z[a:], e[a:] = np.interp(tgt, cd, x[a:]), np.interp(tgt, cd, z[a:]), np.interp(tgt, cd, e[a:])
    return x, z, e


def _seam_heights(y, closed):
    """On a loop, ease the last stretch of heights so the end meets the start exactly."""
    if not closed or len(y) < 8:
        return y
    y = np.asarray(y, np.float64).copy()
    m = max(2, min(len(y) // 4, 75))
    t = np.linspace(0.0, 1.0, m)
    y[-m:] += (y[0] - y[-1]) * (t * t * (3 - 2 * t))
    return y


def _spread_steps(e, spacing):
    """Height steps no road has (an elevation map's seam: Cat and Fiddle's GPX jumps 7 m in 20 m, 48-52%,
    on flat road) are spread over ~200 m. A bit counts as a step where it is more than STEP_EXCESS steeper
    than the median gradient of the STEP_WINDOW samples round it, so only short jumps go: a real steep
    stretch longer than ~40 m sets its own median and stays. Total height is kept."""
    e = np.asarray(e, np.float64)
    if len(e) < STEP_WINDOW + 2:
        return e
    g = np.diff(e) / spacing
    d = g - median_filter(g, STEP_WINDOW, mode="nearest")
    ex = np.sign(d) * np.maximum(np.abs(d) - STEP_EXCESS, 0.0) * spacing
    if not ex.any():
        return e
    inc = np.diff(e) - ex + gaussian_filter1d(ex, STEP_SPREAD, mode="constant")
    return np.r_[e[0], e[0] + np.cumsum(inc)]


def _ease_profile(y, spacing):
    """Soften crests and dips sharper than R_VERT and gradient spikes (e.g. DEM steps at bridges
    and cuttings) by relaxing only the heights around them."""
    y = np.asarray(y, np.float64).copy()
    # Steeper than G_MAX: hand the excess drop to the neighbouring samples until it fits.
    for _ in range(3000):
        g = np.diff(y) / spacing
        adj = np.sign(g) * np.maximum(np.abs(g) - G_MAX, 0.0) * spacing * 0.5
        if not adj.any():
            break
        y[1:] -= adj
        y[:-1] += adj
        y[0] -= adj[0]
        y[-1] += adj[-1]     # ends stay where they are
    limit = spacing / R_VERT        # most the gradient may change from one sample to the next
    for _ in range(400):
        g = np.diff(y) / spacing
        bad = np.abs(np.diff(g)) > limit
        if not bad.any():
            break
        m = np.zeros(len(y), bool)
        m[1:-1] = bad
        m = binary_dilation(m, iterations=3)
        m[0] = m[-1] = False
        y = np.where(m, 0.5 * y + 0.25 * (np.r_[y[0], y[:-1]] + np.r_[y[1:], y[-1]]), y)
    return y


@dataclass
class Climb:
    start: float
    end: float
    gain: float
    avg_grade: float
    max_grade: float
    category: str


@dataclass
class Route:
    name: str
    seed: int
    proj: Projection
    x: np.ndarray
    z: np.ndarray
    y: np.ndarray
    has_real_elevation: bool
    grade: np.ndarray = field(init=False)
    half_width: np.ndarray = field(init=False)
    surface: np.ndarray = field(init=False)  # 0 asphalt, 1 gravel/track, 2 cobbles
    duplicate: np.ndarray = field(init=False)
    climbs: list = field(default_factory=list)
    # "loop": the GPX came back to within 50 yards of its start. "out_and_back": a single line,
    # built as out + turning loop + back + turning loop (see _out_and_back). "climb": one way, ending at
    # the summit (the UK top-100 climbs, with a generated lead-in before them: leadin.py).
    kind: str = "loop"
    turn_s: float = 0.0                 # out_and_back: route distance of the far end (the end gate)
    turnarounds: list = field(default_factory=list)   # turning loops: [(start, end)] route distances
    back: tuple = (0.0, 0.0)            # out_and_back: (start, end) of the return leg

    def __post_init__(self):
        self.half_width = np.full(len(self.x), 3.0, dtype=np.float32)
        self.surface = np.zeros(len(self.x), dtype=np.float32)
        self._kd = None
        self.recompute()

    # ------------------------------------------------------------------
    @classmethod
    def from_track(cls, tr: Track, kind: str | None = None, proj: "Projection | None" = None,
                   seed: int | None = None) -> "Route":
        """kind "climb": ridden one way and never closed (no loop join, no out-and-back return leg).
        kind "journey": one section of a long one-way route (build_journey.py): one way like a climb;
        `proj` = the journey's shared plane shifted to this section, `seed` = the journey's seed (so every
        section draws the same noise and the same tile scenery where they overlap)."""
        if proj is None:
            lat0 = (tr.lat.min() + tr.lat.max()) / 2
            lon0 = (tr.lon.min() + tr.lon.max()) / 2
            proj = Projection(lat0, lon0)
        x, z = proj.to_local(tr.lat, tr.lon)

        e = tr.ele.copy()
        valid = ~np.isnan(e)
        if valid.any():
            idx = np.arange(len(e))
            e = np.interp(idx, idx[valid], e[valid])
        else:
            e = np.zeros_like(x)

        # Drop near-duplicate consecutive points.
        keep = np.concatenate([[True], np.hypot(np.diff(x), np.diff(z)) > 0.5])
        x, z, e = x[keep], z[keep], e[keep]
        if len(x) < 2:
            raise ValueError("Route too short")

        x, z, e = _resample(x, z, e, SPACING)
        e = _spread_steps(e, SPACING)
        # Smooth GPS jitter (~10 m) and elevation noise. Heights: sigma E_SMOOTH samples (was 15, i.e.
        # 30 m, plus 20 m after the bends: it flattened short steep rises - New file 1's steepest 10.9%
        # became 8.2%, its stretches over 6% went from 40 to 14 - so a rider rolled over them on momentum;
        # owner, 21 Nov 2026: "the time to speed reducing going from decline to incline seems too long").
        x = gaussian_filter1d(x, 5, mode="nearest")
        z = gaussian_filter1d(z, 5, mode="nearest")
        e = gaussian_filter1d(e, E_SMOOTH, mode="nearest")
        x, z, e = _resample(x, z, e, SPACING)
        # No corner tighter than the physics can ride: turning loops at dead-end reversals, then
        # every bend eased out to at least R_MIN.
        x, z, e, n_loops = _turning_loops(x, z, e)
        x, z, e = _resample(x, z, e, SPACING)
        x, z, e = _ease_bends(x, z, e, SPACING)
        # Rounding hairpins shortens the road, squeezing their height change: spread it out again.
        e = gaussian_filter1d(e, E_SMOOTH_BENDS, mode="nearest")
        # Ends within 50 yards: a loop, which must meet itself exactly at the lap line (with a
        # turning loop there if it was recorded as an out-and-back). Otherwise a single line:
        # ridden out, round a turning loop, back, and round another at the start.
        kind_in = kind
        kind, turn_s, turnarounds, back = "loop", 0.0, [], (0.0, 0.0)
        if kind_in in ("climb", "journey"):
            kind = kind_in
        elif _is_loop(x, z, SPACING):
            if _reversed_join(x, z):
                x, z, e, near = _close_with_turn(x, z, e, SPACING)
                turnarounds = [near]
            else:
                x, z, e = _close_loop(x, z, e, SPACING)
        else:
            x, z, e, info = _out_and_back(x, z, e, SPACING)
            kind, turn_s, back = "out_and_back", info["turn_s"], info["back"]
            turnarounds = [info["far"], info["near"]]

        if seed is None:
            h = hashlib.sha1(f"{tr.name}|{len(tr.lat)}|{tr.lat[0]:.5f}|{tr.lon[0]:.5f}".encode()).digest()
            seed = int.from_bytes(h[:4], "little")
        return cls(tr.name, seed, proj, x, z, e, tr.has_elevation, kind=kind, turn_s=float(turn_s),
                   turnarounds=[(float(a), float(b)) for a, b in turnarounds], back=(float(back[0]), float(back[1])))

    @classmethod
    def section_of(cls, whole: "Route", i0: int, i1: int, ox: float, oz: float, name: str) -> "Route":
        """One section of a journey (build_journey.py): samples i0..i1 (both included) of the whole journey's
        route (made once, on the journey's plane with no offset, heights already from the elevation map and
        eased), moved into the section's own frame: the same plane shifted by (ox, oz), a whole number of
        terrain tiles. Same samples, same heights: neighbouring sections have exactly the same road where they
        overlap."""
        proj = Projection(whole.proj.lat0, whole.proj.lon0, ox, oz)
        sl = slice(int(i0), int(i1) + 1)
        return cls(name, whole.seed, proj, whole.x[sl] - ox, whole.z[sl] - oz, np.asarray(whole.y[sl], np.float64).copy(),
                   False, kind="journey")

    # ------------------------------------------------------------------
    @property
    def n(self) -> int:
        return len(self.x)

    @property
    def length(self) -> float:
        return (self.n - 1) * SPACING

    @property
    def closed(self) -> bool:
        if self.kind in ("climb", "journey"):
            return False
        return (math.hypot(self.x[0] - self.x[-1], self.z[0] - self.z[-1]) <= LOOP_JOIN
                and self.length > LOOP_MIN_LEN)

    def set_elevation(self, y: np.ndarray):
        self.y = y.astype(np.float64)
        self.recompute()

    def _mirror_back(self, y: np.ndarray) -> np.ndarray:
        """Out-and-back: the return leg runs along the same road as the way out, so give it exactly
        the same heights (smoothing each direction separately leaves them a few centimetres apart),
        and keep each turning loop level with the road end it hangs off."""
        if self.kind != "out_and_back" or self.turn_s <= 0.0:
            return y
        s = np.arange(len(y)) * SPACING
        y = np.asarray(y, np.float64).copy()
        out = s <= self.turn_s
        b0, b1 = self.back
        on_back = (s > b0) & (s < b1)
        if (getattr(self, "rb_passes", None) or getattr(self, "by_position", False)) and len(self.x) == len(y):
            # Roundabouts on the way (junctions.roundabouts): the two legs go round opposite halves of
            # each ring, so they are no longer the same length and are matched by where they are, not
            # by distance. Within 1 m of the way out the way back takes its height; beyond 3 m (the
            # other half of a ring, the lanes parting before it) it keeps its own.
            xo, zo, yo = self._out_line(s, y)
            bi = np.flatnonzero(on_back)
            dd, kk = cKDTree(np.column_stack([xo, zo])).query(np.column_stack([self.x[bi], self.z[bi]]),
                                                              distance_upper_bound=6.0)
            ok = np.isfinite(dd)
            kk = np.where(ok, kk, 0)
            w = np.where(ok, np.clip((3.0 - dd) / 2.0, 0.0, 1.0), 0.0)
            y[bi] = yo[kk] * w + y[bi] * (1.0 - w)
        else:
            y[on_back] = np.interp(self.turn_s - (s[on_back] - b0), s[out], y[out])
        y[(s > self.turn_s) & (s <= b0)] = np.interp(self.turn_s, s[out], y[out])
        y[s >= b1] = y[0]
        return y

    def _out_line(self, s, y=None):
        """The way out of an out-and-back (route distance up to turn_s) as points every 0.5 m:
        (x, z, y or None)."""
        o = np.flatnonzero(s <= self.turn_s)
        k = 4
        t = np.arange((len(o) - 1) * k + 1) / k
        i0 = np.minimum(np.floor(t).astype(int), len(o) - 2)
        f = t - i0
        xo = self.x[o][i0] + (self.x[o][i0 + 1] - self.x[o][i0]) * f
        zo = self.z[o][i0] + (self.z[o][i0 + 1] - self.z[o][i0]) * f
        yo = None if y is None else y[o][i0] + (y[o][i0 + 1] - y[o][i0]) * f
        return xo, zo, yo

    def recompute(self):
        y = _ease_profile(_seam_heights(self.y, self.closed), SPACING)
        self.y = self._mirror_back(y)
        g = np.gradient(self.y, SPACING)
        g = gaussian_filter1d(g, 4, mode="nearest")
        self.grade = np.clip(g, -0.3, 0.3)
        self.climbs = self._detect_climbs()

    def kdtree(self) -> tuple[cKDTree, np.ndarray]:
        """KD-tree over the centreline densified to 0.5 m; returns (tree, sample index map).
        Once the repeated passes are known (find_duplicates) it holds the FIRST pass over every bit
        of road only. A second pass (the way back of an out-and-back, a road ridden twice) is the
        same road: the game draws it, its pavements and its markings once, at the first pass, and
        looks side roads, signals and zones up by that route distance. With both passes in the tree
        `nearest` gave either at random: on New file 1 (out-and-back) 36 of 97 side roads were filed
        on the return leg, where nothing is drawn, so pavements, edge lines and grass ran straight
        across their mouths (owner, 19 Nov 2026: "glitchy pavements covering roads, grass covering
        side roads")."""
        if self._kd is None:
            k = 4
            t = np.arange((self.n - 1) * k + 1) / k
            i0 = np.minimum(np.floor(t).astype(int), self.n - 2)
            f = t - i0
            xs = self.x[i0] + (self.x[i0 + 1] - self.x[i0]) * f
            zs = self.z[i0] + (self.z[i0 + 1] - self.z[i0]) * f
            rep = getattr(self, "repeat", None)
            if rep is not None and len(rep) == self.n:
                first = np.asarray(rep)[np.minimum(np.round(t).astype(int), self.n - 1)] < 0.5
                if first.sum() >= 2 and not first.all():
                    xs, zs, t = xs[first], zs[first], t[first]
            self._kd = (cKDTree(np.column_stack([xs, zs])), t)
        return self._kd

    def nearest(self, px: np.ndarray, pz: np.ndarray, max_d: float):
        """Distance to the road, road elevation, half width and route position for each point.
        Points farther than max_d get d=inf."""
        tree, t = self.kdtree()
        pts = np.column_stack([px.ravel(), pz.ravel()])
        # threads only pay for big queries, and never inside the tile build's worker processes (KD_WORKERS
        # 1 there): 11 processes each starting a thread per core for a few hundred points cost ~25 s
        wk = KD_WORKERS if len(pts) > 20000 else 1
        d, idx = tree.query(pts, distance_upper_bound=max_d, workers=wk)
        ok = np.isfinite(d)
        tt = np.zeros_like(d)
        tt[ok] = t[idx[ok]]
        i0 = np.minimum(np.floor(tt).astype(int), self.n - 2)
        f = tt - i0
        y = self.y[i0] + (self.y[i0 + 1] - self.y[i0]) * f
        hw = self.half_width[i0]
        shape = np.shape(px)
        return d.reshape(shape), y.reshape(shape), hw.reshape(shape), (tt * SPACING).reshape(shape)

    def find_duplicates(self):
        tree = cKDTree(np.column_stack([self.x, self.z]))
        dup = np.zeros(self.n, dtype=np.float32)
        pairs = tree.query_pairs(2.5, output_type="ndarray")
        if len(pairs):
            i, j = pairs[:, 0], pairs[:, 1]
            lo, hi = np.minimum(i, j), np.maximum(i, j)
            gap = hi - lo
            if self.closed:
                gap = np.minimum(gap, self.n - 1 - gap)   # round a loop, the lap line isn't a repeat pass
            # 20 samples (40 m) apart along the route is enough to tell a second pass from the
            # neighbouring samples of one pass; it used to be 150, which left the first ~120 m after
            # a turning loop counted as new road.
            m = (gap > 20) & (np.abs(self.y[hi] - self.y[lo]) < 3)
            dup[hi[m]] = 1
        s = np.arange(self.n) * SPACING
        on_back = np.zeros(self.n, bool)
        passes = getattr(self, "rb_passes", None) or []
        if self.kind == "out_and_back":
            # The whole return leg repeats the way out, right up to both turning loops ...
            on_back = (s > self.back[0]) & (s < self.back[1])
            dup[on_back] = 1
            if passes:
                # ... except round a roundabout (junctions.roundabouts): the way back takes the other
                # half of the ring, and its own lane into and out of it. There it is new road, drawn,
                # wherever it is more than half a metre from the way out's line.
                xo, zo, _ = self._out_line(s)
                bi = np.flatnonzero(on_back)
                dd, _ = cKDTree(np.column_stack([xo, zo])).query(np.column_stack([self.x[bi], self.z[bi]]))
                dup[bi] = (dd < 0.5).astype(np.float32)
        # `repeat` is what the game needs: a second pass over road that is already there (it draws
        # no second ribbon). `duplicate` is what the roadside code reads, and also covers the
        # turning loops, so no hedges, gates, side roads or poles are put round or inside them.
        for a, b in self.turnarounds:
            dup[(s >= a) & (s <= b)] = 0
        self.repeat = dup.copy()
        for a, b in self.turnarounds:
            dup[(s >= a - 8.0) & (s <= b + 8.0)] = 1
        dup[on_back] = 1                 # nothing is put beside the way back: it is the way out's road
        for p in passes:                 # nor beside the roads into a roundabout, where the lanes part
            dup[(s >= p["a"] - 8.0) & (s <= p["b"] + 8.0)] = 1
        self.duplicate = dup
        self._kd = None     # nearest() now answers with the first pass (see kdtree)

    def _detect_climbs(self) -> list:
        step = 25  # samples = 50 m
        y = self.y
        n = self.n
        climbs = []
        i = 0
        while i < n - step:
            if (y[i + step] - y[i]) / (step * SPACING) < 0.025:
                i += step
                continue
            start = i
            j = i + step
            high = j
            while j < n - step:
                if y[j + step] > y[high]:
                    high = j + step
                if y[high] - y[j + step] > 15:
                    break
                if (j + step - high) > 150:  # 300 m without gaining
                    break
                j += step
            length = (high - start) * SPACING
            gain = y[high] - y[start]
            avg = gain / length if length > 0 else 0
            if length >= 500 and avg >= 0.03 and gain >= 25:
                score = length * avg * 100
                cat = ("HC" if score > 80000 else "Cat 1" if score > 64000 else "Cat 2" if score > 32000
                       else "Cat 3" if score > 16000 else "Cat 4" if score > 8000 else "Climb")
                climbs.append(Climb(start * SPACING, high * SPACING, float(gain), float(avg),
                                    float(self.grade[start:high + 1].max()), cat))
            i = max(high, start + step)
        return climbs

    def stats(self) -> dict:
        dy = np.diff(self.y)
        return {
            "length": float(self.length),
            "ascent": float(dy[dy > 0].sum()),
            "descent": float(-dy[dy < 0].sum()),
            "min_ele": float(self.y.min()),
            "max_ele": float(self.y.max()),
            "max_grade": float(self.grade.max()),
            "closed": bool(self.closed),
            "kind": self.kind,
            "turn_s": float(self.turn_s),
            "turnarounds": [self._turnaround(a, b) for a, b in self.turnarounds],
        }

    def turn_circles(self) -> list:
        """The circle each turning loop swings round, from three points on its long arc:
        (centre x, centre z, radius to the road's centre line, road height, half width)."""
        out = []
        passes = {round(float(p["s0"]), 1): p for p in getattr(self, "rb_passes", None) or ()}
        seen = set()
        for a, b in self.turnarounds:
            # A mapped roundabout (junctions.roundabouts): the ring itself, once however many times the
            # route passes over it (three points of a pass that only clips the ring fit any circle).
            p = passes.get(round(float(a), 1))
            if p is not None:
                if p["ring"] not in seen:
                    seen.add(p["ring"])
                    i = int(np.clip(round((a + b) * 0.5 / SPACING), 0, self.n - 1))
                    out.append((float(p["x"]), float(p["z"]), float(p["r"]), float(self.y[i]),
                                float(max(self.half_width[i], TURN_HW))))
                continue
            idx = [int(np.clip(round((a + (b - a) * f) / SPACING), 0, self.n - 1)) for f in (0.3, 0.5, 0.7)]
            (ax, az), (bx, bz), (cx, cz) = [(float(self.x[i]), float(self.z[i])) for i in idx]
            d = 2.0 * (ax * (bz - cz) + bx * (cz - az) + cx * (az - bz))
            if abs(d) < 1e-6:
                continue
            ux = ((ax * ax + az * az) * (bz - cz) + (bx * bx + bz * bz) * (cz - az) + (cx * cx + cz * cz) * (az - bz)) / d
            uz = ((ax * ax + az * az) * (cx - bx) + (bx * bx + bz * bz) * (ax - cx) + (cx * cx + cz * cz) * (bx - ax)) / d
            out.append((ux, uz, math.hypot(bx - ux, bz - uz), float(self.y[idx[1]]), float(self.half_width[idx[1]])))
        return out

    def dress_turnarounds(self):
        """A turning loop is a little roundabout: tarmac, and at least an ordinary lane wide, whatever
        the road that leads to it is like. The width eases in over the 12 m either side. Call after
        the map has set the road's width and surface."""
        s = np.arange(self.n) * SPACING
        length = self.length
        for a, b in self.turnarounds:
            out = np.full(self.n, 1e9)
            for k in (-length, 0.0, length):          # the loop behind the start is next to both ends of the route
                out = np.minimum(out, np.maximum(np.maximum(a - (s + k), (s + k) - b), 0.0))
            w = np.clip(1.0 - out / 12.0, 0.0, 1.0)
            wide = np.maximum(self.half_width, TURN_HW)
            self.half_width = (self.half_width + (wide - self.half_width) * w).astype(np.float32)
            self.surface = np.where(w >= 0.5, 0.0, self.surface).astype(np.float32)
        # Out and back through a roundabout: the way in and the way out of it are separate lanes
        # (the legs part before the ring), each a lane wide, not a whole two-way road: from the
        # road's own width where the lanes part, down to RB_LANE_HW, and out to the ring's width
        # over the last metres.
        if self.kind == "out_and_back":
            for p in getattr(self, "rb_passes", None) or ():
                for e0, e1 in ((p["a"], p["s0"]), (p["b"], p["s1"])):      # from where the lanes part to the ring
                    span = abs(e1 - e0)
                    if span < 8.0:
                        continue
                    m = (s >= min(e0, e1)) & (s <= max(e0, e1))
                    dist = np.abs(s[m] - e0)                               # 0 where the lanes part
                    f = np.clip((dist / span - 0.25) / 0.45, 0.0, 1.0)
                    f = f * f * (3.0 - 2.0 * f)
                    lane = np.minimum(self.half_width[m], RB_LANE_HW)
                    hw = self.half_width[m] + (lane - self.half_width[m]) * f
                    g = np.clip((dist - (span - 5.0)) / 5.0, 0.0, 1.0)     # opening out onto the ring
                    g = g * g * (3.0 - 2.0 * g)
                    self.half_width[m] = (hw + (np.maximum(hw, TURN_HW) - hw) * g).astype(np.float32)

    def _turnaround(self, s0: float, s1: float) -> dict:
        """A turning loop for the manifest: where it is along the route, its middle and its size."""
        i0 = int(np.clip(round(s0 / SPACING), 0, self.n - 1))
        i1 = int(np.clip(round(s1 / SPACING), i0 + 1, self.n - 1))
        cx, cz = float(self.x[i0:i1 + 1].mean()), float(self.z[i0:i1 + 1].mean())
        r = float(np.hypot(self.x[i0:i1 + 1] - cx, self.z[i0:i1 + 1] - cz).max())
        return {"s0": float(s0), "s1": float(s1), "x": cx, "z": cz, "r": r}
