"""Core tests for veloscape_builder/regions.py (V-011, docs/british_regions.md S2 / S5) and plan.py's upland pasture
(S3). Plain asserts, no pytest:

    python -I -B builder/tests/test_regions_core.py

Synthetic routes and tables only (the sample table data/regions_gb.sample.json, never the full one), so the result
does not depend on which regions the full table has. Prints one line per test and the timings; exit code 1 on a
failure."""
from __future__ import annotations

import base64
import copy
import hashlib
import json
import math
import os
import pickle
import sys
import time
import traceback
from types import SimpleNamespace

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import numpy as np  # noqa: E402

from veloscape_builder import regions as R  # noqa: E402
from veloscape_builder.gpx import SPACING, Projection  # noqa: E402
from veloscape_builder.terrain import TILE, WorldGrid  # noqa: E402

SAMPLE = R.load(R.SAMPLE_FILE)
with open(R.SAMPLE_FILE, encoding="utf-8") as _f:
    SAMPLE_DATA = json.load(_f)


def _table(regions, national=None, land=None) -> R.RegionTable:
    """A table from the sample's records with other polygons: regions = [(id, [ring, ...], overrides)]."""
    tmpl = SAMPLE_DATA["regions"][0]
    d = copy.deepcopy(SAMPLE_DATA)
    recs = []
    for rid, polys, extra in regions:
        r = copy.deepcopy(tmpl)
        r.update({"id": rid, "name": rid, "polygons": polys})
        r.update(extra or {})
        recs.append(r)
    d["regions"] = recs
    if national is not None:
        d["national"] = national
    if land is not None:
        d["land"] = land
    return R.RegionTable(d, "synthetic")


def _box(lat0, lon0, lat1, lon1):
    return [[lat0, lon0], [lat0, lon1], [lat1, lon1], [lat1, lon0]]


# ---- the table -------------------------------------------------------------------------------------------------

def test_sample_places():
    t = SAMPLE
    want = {"north_pennines": [(54.748, -2.004), (54.730, -1.883), (54.771, -2.007)],   # Stanhope, Wolsingham, Crawleyside top
            "durham_coalfield": [(54.906, -1.383), (54.776, -1.575), (54.851, -1.832)],  # Sunderland, Durham, Consett
            "lake_district": [(54.600, -3.134)], "cotswolds": [(51.885, -1.758)],
            "east_anglia": [(52.630, 1.297)], "cornwall": [(50.263, -5.051)]}
    for rid, pts in want.items():
        la, lo = np.array(pts).T
        got = t.lookup(la, lo)
        assert (got == t.index(rid)).all(), (rid, [t.regions[g]["id"] for g in got])
        assert t.in_britain(la, lo).all()
    foreign = np.array([(53.35, -6.26), (50.95, 1.86), (49.64, -1.62), (48.86, 2.35)])   # Dublin, Calais, Cherbourg, Paris
    assert not t.in_britain(foreign[:, 0], foreign[:, 1]).any()
    assert (t.lookup(foreign[:, 0], foreign[:, 1]) == -1).all()
    # British but in no sample polygon: the national fallback by box (Leeds south of 54.5, Inverness north)
    nat = t.lookup(np.array([53.80, 57.48]), np.array([-1.55, -4.22]))
    assert [t.regions[k]["id"] for k in nat] == ["national_1", "national_2"], nat
    assert t.is_national(nat[0]) and not t.is_national(t.index("cornwall"))
    # scalar in, 0-d out
    assert int(t.lookup(54.748, -2.004)) == t.index("north_pennines")
    assert bool(t.in_britain(54.748, -2.004))


def test_vectors():
    t = SAMPLE
    sa = t.vector("stock_arable")
    assert sa.dtype == np.float64 and len(sa) == len(t.regions)
    for k, r in enumerate(t.regions):
        st = r["stock"]
        assert abs(sa[k] - st["arable"] / sum(st.values())) < 1e-12
    db = t.vector("ditch_below")
    assert db[t.index("east_anglia")] == 4.0 and db[t.index("north_pennines")] == -np.inf
    assert t.vector("lowland")[t.index("cornwall")] == R.LOWLAND["bank"]
    assert abs(t.vector("village_stone")[t.index("cotswolds")] - 0.90) < 1e-12
    assert t.vector("kit_wall_6")[t.index("cotswolds")] > 0.8
    try:
        t.vector("no_such_field")
    except KeyError:
        pass
    else:
        raise AssertionError("unknown field accepted")


def test_validation():
    def broken(fn):
        d = copy.deepcopy(SAMPLE_DATA)
        fn(d)
        try:
            R.RegionTable(d, "broken.json")
        except R.RegionTableError as e:
            return str(e)
        raise AssertionError("broken table accepted")

    def rec(d, rid):
        return next(r for r in d["regions"] + d["national"] if r["id"] == rid)
    m = broken(lambda d: rec(d, "cotswolds").pop("moor_line"))
    assert "cotswolds" in m and "moor_line" in m and "missing" in m, m
    m = broken(lambda d: rec(d, "lake_district").update(wall_from=50))      # below hedge_top 100
    assert "lake_district" in m and "wall_from" in m, m
    m = broken(lambda d: rec(d, "cornwall").update(tree_limit=100))        # moor_line 230 > 100 + 50
    assert "cornwall" in m and "tree_limit" in m, m
    m = broken(lambda d: rec(d, "east_anglia").update(ditch_below=500))     # not below hedge_top
    assert "east_anglia" in m and "ditch_below" in m, m
    m = broken(lambda d: rec(d, "north_pennines").update(walls=1.5))
    assert "north_pennines" in m and "'walls'" in m, m
    m = broken(lambda d: rec(d, "north_pennines").update(woodland=2.0))
    assert "woodland" in m, m
    m = broken(lambda d: rec(d, "east_anglia").update(moor_walls=0.2))     # walls 0
    assert "moor_walls" in m, m
    m = broken(lambda d: rec(d, "durham_coalfield").update(polygons=[[[54.0, -1.0], [54.1, -1.0]]]))
    assert "durham_coalfield" in m and "polygons[0]" in m and "3" in m, m
    m = broken(lambda d: rec(d, "cotswolds")["stock"].update(goats=0.1))
    assert "cotswolds" in m and "stock" in m and "goats" in m, m
    m = broken(lambda d: rec(d, "cotswolds").update(farm={"stone": 0.0, "timber": 0.0}))
    assert "farm" in m and "above 0" in m, m
    m = broken(lambda d: rec(d, "cotswolds")["church"].update(honey=-0.1))
    assert "church" in m and "honey" in m, m
    # a weight left out counts as 0 (only unknown keys are errors)
    d = copy.deepcopy(SAMPLE_DATA)
    rec(d, "cotswolds")["farm"].pop("dutch")
    t = R.RegionTable(d, "ok.json")
    assert t.vector("farm_dutch")[t.index("cotswolds")] == 0.0
    assert abs(t.vector("farm_stone")[t.index("cotswolds")] - 0.6 / 0.9) < 1e-12
    m = broken(lambda d: rec(d, "cotswolds").update(stones={"marble": 1.0}))
    assert "stones" in m and "marble" in m, m
    m = broken(lambda d: rec(d, "cotswolds").update(lowland="fence"))
    assert "lowland" in m, m
    m = broken(lambda d: rec(d, "cotswolds").update(id="north_pennines"))
    assert "north_pennines" in m and "twice" in m, m
    m = broken(lambda d: rec(d, "national_1").pop("lat_min"))
    assert "national_1" in m and "lat_min" in m, m
    m = broken(lambda d: rec(d, "cornwall").update(kit_roof={"7": 1.0}))
    assert "kit_roof" in m, m
    m = broken(lambda d: d.pop("land"))
    assert "land" in m, m


def test_precedence():
    big = _box(54.0, -3.0, 55.0, -1.0)
    small = _box(54.4, -2.2, 54.6, -1.8)
    twin = _box(54.7, -2.9, 54.9, -2.6)
    t = _table([("big", [big], None), ("small", [small], None), ("twin_a", [twin], None), ("twin_b", [twin], None)],
               land=[{"id": "box", "ring": _box(53.5, -3.5, 55.5, -0.5)}])
    la = np.array([54.5, 54.2, 54.8, 53.7, 56.0, np.nan])
    lo = np.array([-2.0, -2.5, -2.8, -3.2, -2.0, -2.0])
    got = t.lookup(la, lo).tolist()
    want = [t.index("small"), t.index("big"), t.index("twin_a"), t.n_polygon + 0, -1, -1]
    assert got == want, (got, want)
    # the same with "small" listed first: area decides, not order
    t2 = _table([("small", [small], None), ("big", [big], None)], land=[{"id": "box", "ring": _box(53.5, -3.5, 55.5, -0.5)}])
    assert int(t2.lookup(54.5, -2.0)) == t2.index("small")
    # a region with two rings: each ring is a polygon of its own
    t3 = _table([("two", [_box(54.0, -3.0, 54.2, -2.8), _box(54.5, -2.0, 54.7, -1.8)], None)])
    assert t3.lookup(np.array([54.1, 54.6, 54.35]), np.array([-2.9, -1.9, -2.4])).tolist() == [0, 0, t3.n_polygon]


def _naive_inside(ring, la, lo):
    ring = np.asarray(ring, np.float64)
    ins = np.zeros(len(la), bool)
    for (y1, x1), (y2, x2) in zip(ring, np.roll(ring, -1, 0)):
        if y1 == y2:
            continue
        cond = (min(y1, y2) <= la) & (la < max(y1, y2))
        ins ^= cond & (lo < x1 + (la - y1) * (x2 - x1) / (y2 - y1))
    return ins


def _forty():
    rng = np.random.default_rng(7)
    regs = []
    for k in range(40):
        c = np.array([rng.uniform(50.5, 58.0), rng.uniform(-5.5, 1.0)])
        m = int(rng.integers(12, 60))
        ang = np.sort(rng.uniform(0, 2 * np.pi, m))
        rad = rng.uniform(0.2, 1.2, m) * rng.uniform(0.3, 1.0)
        ring = np.column_stack([c[0] + rad * np.sin(ang), c[1] + rad * np.cos(ang) * 1.6])
        regs.append((f"r{k:02d}", [ring.tolist()], None))
    return _table(regs), regs


def test_lookup_matches_naive_and_timing():
    t, regs = _forty()
    rng = np.random.default_rng(11)
    N = 1_000_000
    lat = rng.uniform(49.5, 59.0, N)
    lon = rng.uniform(-7.0, 2.5, N)
    t.lookup(lat[:1000], lon[:1000])             # warm up
    best = 1e9
    for _ in range(3):
        t0 = time.perf_counter()
        res = t.lookup(lat, lon)
        best = min(best, time.perf_counter() - t0)
    print(f"    lookup of 10^6 points x 40 polygons (+2 land rings, national fallback): {best:.3f} s (best of 3)")
    assert best < 1.0, best
    M = 20000
    la, lo = lat[:M], lon[:M]
    area = np.full(M, np.inf)
    exp = np.full(M, -1)
    for k, (_rid, polys, _e) in enumerate(regs):
        ring = np.array(polys[0])
        a = R._ring_area(ring)
        upd = _naive_inside(ring, la, lo) & (a < area)
        area[upd] = a
        exp[upd] = k
    land = np.zeros(M, bool)
    for ld in SAMPLE_DATA["land"]:
        land |= _naive_inside(ld["ring"], la, lo)
    exp = np.where(exp >= 0, exp, np.where(land, t.national_at(la, lo), -1))
    assert (exp == res[:M]).all(), int((exp != res[:M]).sum())
    assert (t.in_britain(la, lo) == land).all()


# ---- the grid --------------------------------------------------------------------------------------------------

def _section_grid(table, ox, oz, plane_bounds, override=None):
    """A journey section: the shared plane (lat0 / lon0) shifted by (ox, oz), its WorldGrid round plane_bounds."""
    proj = Projection(54.75, -1.90, ox, oz)
    x0, z0, x1, z1 = plane_bounds
    wg = WorldGrid((x0 - ox, z0 - oz, x1 - ox, z1 - oz), 1500.0)
    return proj, R.RegionGrid.for_world(table, proj, wg, override)


def test_journey_lattice():
    t = SAMPLE      # Stanhope .. Consett: north_pennines / durham_coalfield border at -1.85
    p1, g1 = _section_grid(t, 0.0, 0.0, (-9000.0, -6000.0, 3000.0, 4000.0))
    p2, g2 = _section_grid(t, 5 * TILE, -3 * TILE, (-2000.0, -9000.0, 9000.0, 2000.0))
    assert g1.nx == 2 * (int(np.floor((3000 + 1500) / TILE)) - int(np.floor((-9000 - 1500) / TILE)) + 1)
    assert (g1.x0 + p1.ox) % CELL2 == 0 and (g2.x0 + p2.ox) % CELL2 == 0 and g1.x0 + p1.ox != g2.x0 + p2.ox
    rng = np.random.default_rng(3)
    X = rng.uniform(-3000.0, 4000.0, 20000)       # plane points inside both grids
    Z = rng.uniform(-6000.0, 2000.0, 20000)
    r1 = g1.region_at(X - p1.ox, Z - p1.oz)
    r2 = g2.region_at(X - p2.ox, Z - p2.oz)
    assert (r1 == r2).all() and len(set(r1.tolist())) >= 2, set(r1.tolist())
    for f in R.CONTINUOUS:
        a = g1.rule(f, X - p1.ox, Z - p1.oz)
        b = g2.rule(f, X - p2.ox, Z - p2.oz)
        fin = np.isfinite(a)
        assert (fin == np.isfinite(b)).all() and np.allclose(a[fin], b[fin], atol=1e-3), f
    # lat / lon of the same plane point agree, so do the categorical rules
    assert (g1.rule("lowland", X - p1.ox, Z - p1.oz) == g2.rule("lowland", X - p2.ox, Z - p2.oz)).all()


CELL2 = R.CELL


def test_blur_and_bilinear():
    west = _box(53.0, -4.0, 56.0, -2.0)
    east = _box(53.0, -2.0, 56.0, 0.0)
    t = _table([("west", [west], {"moor_line": 300, "tree_limit": 350, "ditch_below": 3.0}),
                ("east", [east], {"moor_line": 600, "tree_limit": 650, "ditch_below": None})])
    proj = Projection(54.5, -2.0)
    g = R.RegionGrid(t, proj, -10240.0, -2048.0, 80, 16)
    x = np.arange(-10000.0, 10000.0, 5.0)
    z = np.zeros_like(x)
    ml = g.rule("moor_line", x, z)
    assert ml.dtype == np.float32 and ml.shape == x.shape
    step = np.abs(np.diff(ml.astype(np.float64)))
    # 300 m over BLUR cells (3328 m): at most ~0.45 m per 5 m step, never a jump
    assert step.max() < 1.0, step.max()
    assert np.allclose(ml[x < -5000], 300.0) and np.allclose(ml[x > 5000], 600.0)
    mid = ml[np.argmin(np.abs(x))]
    assert 400.0 < mid < 500.0, mid
    # categorical: nearest cell, a clean step at the edge
    reg = g.region_at(x, z)
    assert set(reg[x < -300].tolist()) == {0} and set(reg[x > 300].tolist()) == {1}
    assert set(g.rule("walls", x, z).tolist()) == {np.float32(0.9)}        # nearest-cell field (not blurred)
    # ditch_below: the ditch region's value inside, fading out towards the edge, -inf beyond it
    db = g.rule("ditch_below", x, z)
    assert np.allclose(db[x < -5000], 3.0)
    assert np.isneginf(db[x > 2000]).all()
    edge = db[(x > -1500) & (x < 0)]
    assert np.isfinite(edge).all() and (edge < 3.0).all() and (edge > R.DITCH_NONE).all()
    # 2-D shapes and the points beyond the grid (clamped)
    XX, ZZ = np.meshgrid(np.linspace(-30000, 30000, 7), np.linspace(-9000, 9000, 5))
    assert g.rule("tree_limit", XX, ZZ).shape == (5, 7)
    assert g.region_at(XX, ZZ).shape == (5, 7)


def test_override_and_pickle():
    t = SAMPLE
    proj = Projection(54.75, -1.90)
    g = R.RegionGrid(t, proj, -4096.0, -3072.0, 30, 20, override_id="cotswolds")
    k = t.index("cotswolds")
    assert (g.region == k).all()
    x = np.linspace(-6000, 6000, 101)
    z = np.linspace(3000, -5000, 101)
    assert np.allclose(g.rule("wall_from", x, z), 150.0) and np.allclose(g.rule("walls", x, z), 0.7)
    m = g.manifest()
    assert m["override"] == "cotswolds" and [e["id"] for e in m["list"]] == ["cotswolds"]
    try:
        R.RegionGrid(t, proj, 0.0, 0.0, 2, 2, override_id="atlantis")
    except KeyError as e:
        assert "atlantis" in str(e)
    else:
        raise AssertionError("unknown override accepted")
    g2 = R.RegionGrid(t, proj, -4096.0, -3072.0, 30, 20)
    g3 = pickle.loads(pickle.dumps(g2, protocol=pickle.HIGHEST_PROTOCOL))
    assert (g3.region == g2.region).all()
    assert np.array_equal(g3.rule("moor_line", x, z), g2.rule("moor_line", x, z))
    # a grid over the sea off a British coast still has a region in every cell (national fallback)
    gs = R.RegionGrid(t, Projection(54.9, -1.0), -8192.0, -4096.0, 40, 30)
    assert (gs.region >= 0).all()
    # a world that is not British: no regions at all
    gf = R.RegionGrid(t, Projection(48.86, 2.35), -2048.0, -2048.0, 16, 16)
    assert (gf.region == -1).all()


# ---- settlements -----------------------------------------------------------------------------------------------

def _line(x0, z0, x1, z1):
    L = math.hypot(x1 - x0, z1 - z0)
    t = np.arange(0.0, L, SPACING) / L
    return x0 + (x1 - x0) * t, z0 + (z1 - z0) * t


def _route(segs):
    xs, zs = zip(*[_line(*s) for s in segs])
    x, z = np.concatenate(xs), np.concatenate(zs)
    return x, z, np.full(len(x), 300.0)


def _s(x_lo, x_hi, x, extra=None):
    m = (x >= x_lo) & (x < x_hi)
    return m if extra is None else m & extra


PROJ = Projection(54.75, -2.00)


def test_out_and_back():
    # out along z = 0 to 4 km, back along the same road: the way home is a second pass (duplicate)
    x, z, y = _route([(0, 0, 4000, 0), (4000, 0, 0, 0)])
    n = len(x)
    back = np.arange(n) >= n // 2
    dup = back.astype(np.float32)
    town = (x >= 1000) & (x < 1400)
    S = R.find_settlements_arrays(x, z, y, town, dup, True, (), None, None, None, PROJ)
    assert len(S) == 1, len(S)
    s = S[0]
    assert abs(s["s0"] - 1000.0) <= 2 and abs(s["s1"] - 1398.0) <= 2 and len(s["pieces"]) == 1
    assert s["size"] == "village" and s["buildings"] == 0 and s["region"] == -1
    assert abs(s["x"] - 1200.0) < 10 and s["core_r"] == 120.0, (s["x"], s["core_r"])   # 0.35 * 200 = 70: CORE_MIN
    # a village at the start: the run at the end of the route (the way home, across the lap line) is dropped
    town2 = (x < 300)
    S2 = R.find_settlements_arrays(x, z, y, town2, dup, True, (), None, None, None, PROJ)
    assert len(S2) == 1 and S2[0]["pieces"] == [[0.0, S2[0]["s1"]]] and S2[0]["s0"] == 0.0
    # A village round the far turning point (Rookhope): one run from 3950 m out to the turn and 50 m back. The way
    # back and the last 24 m before the turn (the turning loop's guard) are duplicate, 26 m of the run is first pass:
    # kept, once, with the middle village (the way-home run there is all duplicate: dropped).
    far = (x >= 3950)
    dup_far = np.maximum(dup, ((x >= 3976) & ~back).astype(np.float32))
    run = np.flatnonzero(far)
    assert 0.7 < float(dup_far[run].mean()) < 0.8 and int((dup_far[run] < 0.5).sum()) * SPACING == 26.0
    S3 = R.find_settlements_arrays(x, z, y, town | far, dup_far, True, (), None, None, None, PROJ)
    assert len(S3) == 2 and [len(s["pieces"]) for s in S3] == [1, 1], [s["pieces"] for s in S3]
    assert abs(S3[0]["s0"] - 1000.0) <= 2 and abs(S3[1]["s0"] - 3950.0) <= 2 and abs(S3[1]["s1"] - 4050.0) <= 2
    assert [s["id"] for s in S3] == [0, 1] and S3[1]["core_r"] == R.CORE_MIN
    # ... but under FIRST_PASS_MIN (20 m) of first-pass road is a second pass: no village
    dup_16 = np.maximum(dup, ((x >= 3966) & ~back).astype(np.float32))
    assert int((dup_16[run] < 0.5).sum()) * SPACING == 16.0
    assert R.find_settlements_arrays(x, z, y, far, dup_16, True, (), None, None, None, PROJ) == []
    # the core radius: 0.35 x half the run, between CORE_MIN and CORE_MAX
    xs, zs, ys = _route([(0, 0, 8000, 0)])
    for lo, hi, want in ((1000, 1600, 120.0), (1000, 3000, 350.0), (1000, 6000, 400.0)):
        S4 = R.find_settlements_arrays(xs, zs, ys, _s(lo, hi, xs), None, False, (), None, None, None, PROJ)
        assert len(S4) == 1 and abs(S4[0]["core_r"] - want) < 0.5, (lo, hi, S4[0]["core_r"])


def test_merge_within_120():
    # a straight road with built-up runs 300 m apart: their 250 m fringes meet, one settlement
    x, z, y = _route([(0, 0, 6000, 0)])
    town = _s(1000, 1400, x) | _s(1700, 2000, x) | _s(4500, 4800, x)
    S = R.find_settlements_arrays(x, z, y, town, None, False, (), None, None, None, PROJ)
    assert len(S) == 2 and len(S[0]["pieces"]) == 2 and len(S[1]["pieces"]) == 1, [s["pieces"] for s in S]
    assert S[0]["s0"] == 1000.0 and S[1]["s0"] == 4500.0 and [s["id"] for s in S] == [0, 1]
    # a hairpin: out along z = 0, back along z = 100 (new road, 2.5 km later along the route): the two runs are
    # 100 m apart, so one place
    x, z, y = _route([(0, 0, 3000, 0), (3000, 0, 3000, 100), (3000, 100, 0, 100)])
    town = (x >= 500) & (x < 800)
    S = R.find_settlements_arrays(x, z, y, town, None, False, (), None, None, None, PROJ)
    assert len(S) == 1 and len(S[0]["pieces"]) == 2, [s["pieces"] for s in S]
    # ... and 400 m apart: two places
    x, z, y = _route([(0, 0, 3000, 0), (3000, 0, 3000, 400), (3000, 400, 0, 400)])
    town = (x >= 500) & (x < 800)
    S = R.find_settlements_arrays(x, z, y, town, None, False, (), None, None, None, PROJ)
    assert len(S) == 2, len(S)


def test_lap_line():
    # a closed loop (circle, r = 1 km) built up either side of the lap line: one settlement, s0 > s1
    L = 2 * math.pi * 1000.0
    a = np.arange(0.0, L + SPACING / 2, SPACING) / 1000.0
    x, z = 1000.0 * np.cos(a), 1000.0 * np.sin(a)
    x[-1], z[-1] = x[0], z[0]
    y = np.full(len(x), 200.0)
    s = np.arange(len(x)) * SPACING
    town = (s < 200) | (s > L - 300)
    S = R.find_settlements_arrays(x, z, y, town, None, True, (), None, None, None, PROJ)
    assert len(S) == 1, len(S)
    assert S[0]["s0"] > S[0]["s1"] and abs(S[0]["s0"] - (L - 300)) < 4 and abs(S[0]["s1"] - 198) < 4, (S[0]["s0"], S[0]["s1"])
    assert len(S[0]["pieces"]) == 2
    assert abs(S[0]["length"] - 500.0) < 6
    # not closed (a climb that ends where it started): no lap-line join, but the two runs' footprints meet (the
    # same place), so they are merged into one settlement, ordered from the route's start
    S = R.find_settlements_arrays(x, z, y, town, None, False, (), None, None, None, PROJ)
    assert len(S) == 1
    assert S[0]["s0"] == 0.0 and len(S[0]["pieces"]) == 2


def _buildings(cx, cz, k, step=20.0):
    """k building centroids on a square grid (step m) centred on (cx, cz)."""
    m = int(math.ceil(math.sqrt(k)))
    g = (np.arange(m) - (m - 1) / 2) * step
    X, Z = np.meshgrid(cx + g, cz + g)
    return np.column_stack([X.ravel(), Z.ravel()])[:k]


def test_identity_size_and_palette():
    t = SAMPLE
    # a town of 700 buildings round (1200, 60) and a hamlet of 12 round (4600, -40), in the north_pennines sample
    proj = Projection(54.70, -2.20)
    Bxy = np.vstack([_buildings(1200.0, 60.0, 700), _buildings(4600.0, -40.0, 12)])
    la, lo = proj.to_latlon(Bxy[:, 0], Bxy[:, 1])
    Bll = np.column_stack([la, lo])
    wg = WorldGrid((-2000.0, -2000.0, 8000.0, 2000.0), 1500.0)
    grid = R.RegionGrid.for_world(t, proj, wg)
    x, z, y = _route([(0, 0, 6000, 0)])
    town = _s(1000, 1400, x) | _s(4500, 4700, x)
    S = R.find_settlements_arrays(x, z, y, town, None, False, (), Bxy, Bll, None, proj, grid=grid)
    assert [s["size"] for s in S] == ["town", "small"], [(s["size"], s["buildings"]) for s in S]
    assert S[0]["buildings"] == 700 and S[1]["buildings"] == 12
    assert all(s["region"] == t.index("north_pennines") for s in S)
    want = min(R._anchor_key(a, b) for a, b in Bll[:700])[1]
    assert S[0]["anchor"] == want, (S[0]["anchor"], want)
    # mapped town land makes the hamlet a town
    ush = np.zeros(len(x))
    ush[(x >= 4500) & (x < 4700)] = 0.4
    S_u = R.find_settlements_arrays(x, z, y, town, None, False, (), Bxy, Bll, ush, proj, grid=grid)
    assert S_u[1]["size"] == "town"
    # Another road through the same town (from the north, in another frame of the same plane): same identity, same
    # look. The palette has no route seed at all.
    proj2 = Projection(54.70, -2.20, 3 * TILE, -2 * TILE)
    B2 = Bxy - np.array([proj2.ox, proj2.oz])
    la2, lo2 = proj2.to_latlon(B2[:, 0], B2[:, 1])
    x2, z2, y2 = _route([(1200 - proj2.ox, -3000 - proj2.oz, 1200 - proj2.ox, 3000 - proj2.oz)])
    t2 = _s(-300 - proj2.oz, 400 - proj2.oz, z2)
    grid2 = R.RegionGrid.for_world(t, proj2, WorldGrid((-2000.0 - proj2.ox, -4000.0 - proj2.oz, 8000.0 - proj2.ox,
                                                        4000.0 - proj2.oz), 1500.0))
    S2 = R.find_settlements_arrays(x2, z2, y2, t2, None, False, (), B2, np.column_stack([la2, lo2]), None, proj2, grid=grid2)
    assert len(S2) == 1 and S2[0]["anchor"] == S[0]["anchor"] and S2[0]["size"] == "town"
    p1 = R.palette(t, grid, dict(S[0]))
    p2 = R.palette(t, grid2, dict(S2[0]))
    keys = ("main", "second", "share", "stone", "kit_wall", "kit_roof")
    assert all(p1[k] == p2[k] for k in keys), ({k: p1[k] for k in keys}, {k: p2[k] for k in keys})
    assert p1["share"] == 0.72 and p1["stone"] == "sand"
    # without map buildings: the anchor is the centre to 0.002 degrees
    S3 = R.find_settlements_arrays(x, z, y, town, None, False, (), None, None, None, proj, grid=grid)
    a = S3[0]["anchor"].split("|")
    assert len(a) == 2 and all(abs(float(v) / 0.002 - round(float(v) / 0.002)) < 1e-6 for v in a), S3[0]["anchor"]
    assert S3[0]["size"] == "village" and S3[1]["size"] == "small"



def _cut_section(table, region, ox, oz, keep, xw, town_w, Bw, Bll):
    """One journey section of the made-up 8 km road (plane x = xw, z = 0): the samples `keep`, its own frame shifted
    by (ox, oz) (whole tiles), its own grid, settlements, palettes and world.json block."""
    proj = Projection(54.85, -1.70, ox, oz)
    x, z = xw[keep] - ox, np.zeros(int(keep.sum())) - oz
    y = np.full(len(x), 120.0)
    wg = WorldGrid((float(x.min()), float(z.min()) - 1.0, float(x.max()), float(z.max()) + 1.0), 1500.0)
    g = R.RegionGrid.for_world(table, proj, wg, region)
    S = R.find_settlements_arrays(x, z, y, town_w[keep], None, False, (), Bw - np.array([ox, oz]), Bll, None, proj,
                                  grid=g)
    for s_ in S:
        R.palette(table, g, s_)
    g.set_settlements(S)
    return S, g.manifest()


def test_section_cut_one_look():
    """A town that a journey cut passes through (or a cut a few hundred m past its end) has one look in
    both sections once reconcile_sections has run, as build_journey.post() and tools/add_regions.py run it; a village
    only one section sees is left alone; both sections see the whole building cluster (one anchor)."""
    t = SAMPLE
    s = np.arange(0.0, 8000.0, SPACING)
    xw = s - 4000.0
    town_w = ((s >= 1000) & (s < 2800)) | ((s >= 6000) & (s < 6300))
    before = after = 0
    for region in ("durham_coalfield", "east_anglia", "cornwall", "north_pennines"):
        for shift in range(6):
            Bw = np.column_stack([np.repeat(np.arange(1000, 2800, 9.0)[:200], 2) - 4000.0 + shift * 37.0,
                                  np.tile([25.0, -25.0], 200)])
            Bw = np.vstack([Bw, _buildings(6150.0 - 4000.0, 40.0, 40)])
            la, lo = Projection(54.85, -1.70).to_latlon(Bw[:, 0], Bw[:, 1])
            Bll = np.column_stack([la, lo])
            for a_hi, b_lo in ((3400, 2600), (2000, 1500)):       # a clean cut past the town, a cut through it
                SA, mA = _cut_section(t, region, 0.0, 0.0, s < a_hi, xw, town_w, Bw, Bll)
                SB, mB = _cut_section(t, region, 2 * TILE, -TILE, s >= b_lo, xw, town_w, Bw, Bll)
                assert SA[0]["anchor"] == SB[0]["anchor"] and SA[0]["buildings"] == SB[0]["buildings"] == 400
                ta, tb = mA["settlements"][0], mB["settlements"][0]
                before += any(ta[k] != tb[k] for k in ("size", "main", "second", "stone"))
                longest = max(ta["length"], tb["length"])
                village = dict(mB["settlements"][-1])
                n = R.reconcile_sections([mA, mB], [(0.0, 0.0), (2 * TILE, -TILE)], log=lambda *a: None)
                ta, tb = mA["settlements"][0], mB["settlements"][0]
                assert all(ta[k] == tb[k] for k in R.RECONCILE_KEYS), (region, shift, a_hi, ta, tb)
                assert ta["length"] == longest      # the record of the section that saw the longer run
                assert mB["settlements"][-1] == village and len(mB["settlements"]) == 2
                after += n
                # idempotent: a second run changes nothing
                assert R.reconcile_sections([mA, mB], [(0.0, 0.0), (2 * TILE, -TILE)], log=lambda *a: None) == 0
    print(f"    48 cuts: size or look differed in {before} before, {after} records changed, one look in all after")
    assert before > 0 and after == 48


def test_palette_rules():
    t = SAMPLE
    np_ = t.index("north_pennines")
    seen = {}
    for k in range(400):
        s = {"region": np_, "size": "village", "anchor": f"54.{k:04d}|-2.0000", "alt": 220.0, "x": 0.0, "z": 0.0}
        p = R.palette(t, None, s)
        assert p is s
        seen[p["main"]] = seen.get(p["main"], 0) + 1
        assert p["second"] != p["main"] and p["share"] == 0.88 and p["stone"] == "sand"
        assert p["kit_wall"] in R.KIT_FAMILY[p["main"]], p
        if p["main"] == R.FIN_STONE:
            assert p["kit_wall"] == 9                   # sand: gritstone kit finish
        assert 0 <= p["kit_roof"] <= 4 and str(p["kit_roof"]) in t.regions[np_]["kit_roof"]
        q = R.palette(t, None, dict(s))
        assert all(q[kk] == p[kk] for kk in ("main", "second", "share", "stone", "kit_wall", "kit_roof"))
    # stone .84 of the village weights: squared, stone is the main finish almost everywhere
    assert seen.get(R.FIN_STONE, 0) >= 380, seen
    # near-equal top weights (within 0.15): not squared, both finishes common
    tie = _table([("tie", [_box(54.0, -3.0, 55.0, -1.0)],
                   {"village": {"red": 0.45, "light": 0.40, "yellow": 0.0, "stone": 0.15}})])
    cnt = {}
    for k in range(400):
        p = R.palette(tie, None, {"region": 0, "size": "village", "anchor": str(k)})
        cnt[p["main"]] = cnt.get(p["main"], 0) + 1
    assert 120 < cnt.get(R.FIN_RED, 0) < 240 and 110 < cnt.get(R.FIN_LIGHT, 0) < 230, cnt
    # high villages (above wall_from) lean to stone: x1.5
    lo_hi = []
    mix = _table([("mix", [_box(54.0, -3.0, 55.0, -1.0)],
                   {"village": {"red": 0.5, "light": 0.0, "yellow": 0.0, "stone": 0.5}, "wall_from": 250})])
    for alt in (100.0, 400.0):
        c = sum(R.palette(mix, None, {"region": 0, "size": "village", "anchor": str(k), "alt": alt})["main"] == R.FIN_STONE
                for k in range(600))
        lo_hi.append(c)
    assert lo_hi[1] > lo_hi[0] + 100, lo_hi
    # cots: the Cotswold stone kit finish
    cw = t.index("cotswolds")
    for k in range(50):
        p = R.palette(t, None, {"region": cw, "size": "small", "anchor": str(k)})
        if p["main"] == R.FIN_STONE:
            assert p["kit_wall"] == 6 and p["stone"] == "cots"
    # the seed is sha1(f"{region_id}|{size}|{anchor}") (first 8 bytes, little-endian)
    s = {"region": np_, "size": "town", "anchor": "54.7467|-2.0050"}
    rng = np.random.default_rng(int.from_bytes(hashlib.sha1(b"north_pennines|town|54.7467|-2.0050").digest()[:8], "little"))
    u = rng.random(5)
    w = t.weights(np_, "town", R.FINISHES)
    w = w / w.sum()
    assert R.palette(t, None, s)["main"] == R._pick(w ** 2, u[0])     # top two .68 / .14: squared
    # region_default: no draw, the region's leading look (the heaviest village finish and stone)
    d1, d2 = R.region_default(t, np_), R.region_default(t, np_)
    assert d1 == d2 and d1 == R._palette(t, np_, "village", "default", leading=True)
    assert (d1["main"], d1["second"], d1["stone"], d1["share"], d1["kit_wall"]) == (R.FIN_STONE, R.FIN_LIGHT, "sand",
                                                                                  0.88, 9), d1
    # ties go in FINISHES / STONES order; second = the heaviest of the rest; the kit wall the heaviest within the
    # main family (kit wall 3 weighs most but is not red brick); the kit roof the heaviest, first of equals
    box = [_box(54.0, -3.0, 55.0, -1.0)]
    lead = _table([("lead", box, {"village": {"red": 0.3, "light": 0.3, "yellow": 0.1, "stone": 0.3},
                                  "stones": {"granite": 0.5, "slate": 0.5},
                                  "kit_wall": {"0": 0.2, "1": 0.5, "3": 0.9}, "kit_roof": {"1": 0.4, "2": 0.4}})])
    d = R.region_default(lead, 0)
    got = (d["main"], d["second"], d["stone"], d["kit_wall"], d["kit_roof"])
    assert got == (R.FIN_RED, R.FIN_LIGHT, "slate", 1, 1), d
    # one finish only: second = main; stone main with cots and no Cotswold kit wall: the family's heaviest (9)
    one = _table([("one", box, {"village": {"red": 0.0, "light": 0.0, "yellow": 0.0, "stone": 1.0},
                                "stones": {"cots": 1.0}, "kit_wall": {"0": 0.6, "9": 0.4}})])
    d = R.region_default(one, 0)
    assert (d["main"], d["second"], d["stone"], d["kit_wall"]) == (R.FIN_STONE, R.FIN_STONE, "cots", 9), d
    # near-equal top weights: settlements draw either finish, the default always takes the heavier
    assert R.region_default(tie, 0)["main"] == R.FIN_RED and R.region_default(tie, 0)["second"] == R.FIN_LIGHT


def test_upland_pasture():
    # plan.py (S3 Pasture): the field behind a British boundary, on a stand-in plan: one 40 m lane stretch at height h,
    # hedge line 200, wall line 250, arable to 220, moor line 400, stock sheep .55 / cattle .43 / arable .02. With no
    # open frontages the boundary is never NONE, so the stock draw u decides.
    from veloscape_builder import plan as P
    n = 20
    base = dict(SAMPLE.regions[SAMPLE.index("north_pennines")])
    base.update({"stock": {"sheep": 0.55, "cattle": 0.43, "arable": 0.02}, "open": 0.0, "walls": 0.8,
                 "lowland": "hedge"})

    def field(h, u, rec=base, u_pick=0.5):
        lim = {"hedge_top": 200.0, "wall_from": 250.0, "arable_max": 220.0, "ditch_below": -10.0}
        stub = SimpleNamespace(setting=np.full((2, n), P.LANE), g_local=np.zeros(n), h=np.full(n, float(h)),
                               route=SimpleNamespace(n=n), _rec=lambda i: rec,
                               _lim={k: np.full(n, v) for k, v in lim.items()}, sea_side=np.zeros((2, n)),
                               urban_open=np.zeros((2, n)), moor_fringe=np.zeros(n, bool), village_fringe=np.zeros(n),
                               moor_line=np.full(n, 400.0))
        code, past, _own = P.RoadsidePlan._pick_boundary_gb(stub, 0, 0, n, None, (0.5, 0.9, u_pick, u))
        return code, past

    S, C, A = P.SHEEP, P.CATTLE, P.ARABLE
    # below arable_max: the region's stock weights
    assert [field(200, u)[1] for u in (0.54, 0.56, 0.97, 0.99)] == [S, C, C, A]
    # above it, at the wall line: the region's grazing, arable left out (sheep .55 / .98 = .561), not a fixed .8
    assert [field(240, u)[1] for u in (0.55, 0.57)] == [S, C]
    # half way to the moor line: half way to UPLAND_SHEEP (.706); at the moor line UPLAND_SHEEP (.85)
    assert [field(325, u)[1] for u in (0.70, 0.71)] == [S, C]
    assert [field(400, u)[1] for u in (0.84, 0.86)] == [S, C] and P.UPLAND_SHEEP == 0.85
    # a region with no grazing weight at all: UPLAND_SHEEP above arable_max
    crops = dict(base, stock={"sheep": 0.0, "cattle": 0.0, "arable": 1.0})
    assert [field(240, u, crops)[1] for u in (0.84, 0.86)] == [S, C]
    # an open frontage never has stock
    opened = dict(base, open=1.0)
    code, past = field(300, 0.1, opened, u_pick=0.9999)
    assert code == P.NONE and past == A, (code, past)



def test_bank_country_lowland_has_no_walls():
    """S3, S10.4: in bank country (Cornwall: Cornish hedges) drystone walls only come in from the hedge
    line up, steep ground or not: a lane at 15-145 m with 21 % grades has no wall in the roadside plan (lane, farm,
    wood and town-park stretches) nor in the back fields; the same lane 150 m higher has walls."""
    from veloscape_builder import plan as P
    from veloscape_builder import scatter as SC
    from veloscape_builder.gpx import Route
    proj = Projection(50.40, -4.90)
    x = np.arange(-6000.0, 6000.0, SPACING)
    z = 200.0 * np.sin(x / 1700.0)
    walls_by_lift = []
    for lift in (0.0, 150.0):
        y = 80.0 + lift + 65.0 * np.sin(2 * math.pi * x / 1950.0)        # 15-145 m, grades to 21 %
        route = Route("bank", 7, proj, x, z, y, False, kind="climb")
        route.find_duplicates()
        wg = WorldGrid((float(x.min()), float(z.min()), float(x.max()), float(z.max())), 1500.0)
        grid = R.RegionGrid.for_world(SAMPLE, proj, wg, "cornwall")
        ml = grid.rule("moor_line", x, z).astype(np.float64)
        pl = P.RoadsidePlan(route, 7, "stone", float(np.median(ml)), (), log=lambda *a, **k: None,
                            regions={"idx": np.asarray(grid.region_at(x, z)), "table": SAMPLE, "grid": grid,
                                     "moor_line": ml})
        walls_by_lift.append(int((pl.kind == P.WALL).sum()))
        if lift == 0.0:
            assert float(np.abs(np.diff(y)).max()) / SPACING > 0.2 and y.max() < 150.0
            # the back fields: no wall below the hedge line at any slope
            rules = SC.TileScatter._field_rules(SimpleNamespace(regions=grid), x[::50], z[::50])
            stub = SimpleNamespace(rng=np.random.default_rng(5), plan=None, style="stone")
            kinds = [SC.TileScatter._boundary_kind(stub, h, sl, rl) for rl in rules
                     for h in (15.0, 80.0, 145.0) for sl in (0.0, 12.0, 30.0)]
            assert "wall" not in kinds and "hedge" in kinds, sorted(set(map(str, kinds)))
            # wood and town-park stretches (stand-in plan, every draw): no wall either
            rec = SAMPLE.regions[SAMPLE.index("cornwall")]
            n = 20
            for setting, park in ((P.WOOD, 0.0), (P.LANE, 1.0)):
                stub = SimpleNamespace(setting=np.full((2, n), setting), g_local=np.full(n, 20.0),
                                       h=np.full(n, 100.0), route=SimpleNamespace(n=n), _rec=lambda i: rec,
                                       _lim={"hedge_top": np.full(n, 150.0), "wall_from": np.full(n, 200.0),
                                             "arable_max": np.full(n, 150.0), "ditch_below": np.full(n, -10.0)},
                                       sea_side=np.zeros((2, n)), urban_open=np.full((2, n), park),
                                       moor_fringe=np.zeros(n, bool), village_fringe=np.zeros(n),
                                       moor_line=np.full(n, 230.0), open_moor=np.zeros(n, bool))
                codes = {P.RoadsidePlan._pick_boundary_gb(stub, 0, 0, n, None, (u, 0.9, u, 0.5))[0]
                         for u in np.linspace(0.0, 0.999, 200)}
                assert P.WALL not in codes, (setting, codes)
    print(f"    wall samples in the plan: lane at 15-145 m {walls_by_lift[0]}, the same lane 150 m higher "
          f"{walls_by_lift[1]}")
    assert walls_by_lift[0] == 0 and walls_by_lift[1] > 0, walls_by_lift


def test_streets_and_adapter():
    # the adapter feeds route / plan / StreetRoute / StreetPlan / osm.Building objects through to the arrays core
    x, z, y = _route([(0, 0, 4000, 0)])
    n = len(x)
    town = _s(1000, 1300, x)
    route = SimpleNamespace(x=x, z=z, y=y, n=n, duplicate=np.zeros(n, np.float32), closed=False, proj=PROJ)
    plan = SimpleNamespace(town=town)
    sz = np.arange(0.0, 600.0, SPACING)

    def street(j, xs, length):
        sr = SimpleNamespace(x=np.full(len(sz), xs), z=sz + 5.0, town_len=length)
        return sr, SimpleNamespace(i_junction=j), 0
    s_in = street(int(1100 / SPACING), 1100.0, 400.0)          # off the village: its built-up part joins the footprint
    s_out = street(int(3000 / SPACING), 3000.0, 400.0)          # off open road: ignored
    base = R.find_settlements(route, plan, None)
    S = R.find_settlements(route, plan, None, streets=[s_in, s_out])
    assert len(S) == 1 and len(S[0]["footprint"]) == len(base[0]["footprint"]) + int(400.0 / SPACING) + 1
    assert S[0]["z"] > base[0]["z"]                             # the centre moves up the street
    bld = [SimpleNamespace(pts=np.array([[cx - 4, cz - 4], [cx + 4, cz - 4], [cx + 4, cz + 4], [cx - 4, cz + 4]]))
           for cx, cz in _buildings(1150.0, 40.0, 50)]
    S = R.find_settlements(route, plan, None, osm_buildings=bld)
    assert S[0]["buildings"] == 50 and S[0]["size"] == "village"
    # build.py's town_ctx tuple: (share raster, origin x, origin z, resolution)
    share = np.zeros((20, 300), np.float32)
    share[:, 60:90] = 0.5                                       # x 960 .. 1440 at 16 m
    S = R.find_settlements(route, plan, None, osm_buildings=bld, urban_ctx=(share, 0.0, -160.0, 16.0))
    assert S[0]["size"] == "town"


def test_settlement_cells_and_manifest():
    t = SAMPLE
    proj = Projection(54.70, -2.20)
    wg = WorldGrid((-500.0, -500.0, 9000.0, 500.0), 1500.0)
    grid = R.RegionGrid.for_world(t, proj, wg)
    x, z, y = _route([(0, 0, 8000, 0)])
    z = z + np.where(x > 6000, (x - 6000) * 0.5, 0.0)            # the last 2 km climb away north-east
    town = _s(1000, 1500, x) | _s(5000, 5600, x)
    S = R.find_settlements_arrays(x, z, y, town, None, False, (), None, None, None, proj, grid=grid)
    for s in S:
        R.palette(t, grid, s)
    grid.set_settlements(S)
    assert [s["id"] for s in S] == [0, 1]
    assert int(grid.settlement_at(1200.0, 0.0)) == 0 and int(grid.settlement_at(5300.0, 0.0)) == 1
    assert int(grid.settlement_at(3200.0, 0.0)) == -1 and int(grid.settlement_at(1200.0, 1200.0)) == -1
    pa = grid.palette_at(1200.0, 0.0)
    assert pa["settlement"] == 0 and all(pa[k] == S[0][k] for k in R.PALETTE_KEYS)
    pb = grid.palette_at(3200.0, 0.0)
    assert pb["settlement"] == -1 and pb["region"] == int(grid.region_at(3200.0, 0.0))
    assert {k: pb[k] for k in R.PALETTE_KEYS} == R.region_default(t, pb["region"])
    # every cell whose centre is within 300 m of a footprint point is the settlement's, others none
    gx = grid.x0 + (np.arange(grid.nx) + 0.5) * R.CELL
    gz = grid.z0 + (np.arange(grid.nz) + 0.5) * R.CELL
    X, Z = np.meshgrid(gx, gz)
    from scipy.spatial import cKDTree
    d0, _ = cKDTree(S[0]["footprint"]).query(np.column_stack([X.ravel(), Z.ravel()]))
    d1, _ = cKDTree(S[1]["footprint"]).query(np.column_stack([X.ravel(), Z.ravel()]))
    exp = np.where(np.minimum(d0, d1) <= 300.0, np.where(d0 <= d1, 0, 1), -1).reshape(grid.nz, grid.nx)
    assert (exp == grid.settlement).all()
    ridx = grid.region_at(x, z)
    m = grid.manifest(np.arange(len(x)) * SPACING, ridx)
    txt = json.dumps(m)                                         # plain JSON types only
    m = json.loads(txt)
    assert set(m) == {"version", "source", "override", "list", "runs", "settlements", "grid"}
    assert m["version"] == 1 and m["source"] == "builder" and m["override"] == ""
    G = m["grid"]
    assert (G["x0"], G["z0"], G["cell"], G["nx"], G["nz"]) == (grid.x0, grid.z0, 256.0, grid.nx, grid.nz)
    reg = np.frombuffer(base64.b64decode(G["region"]), np.uint8).reshape(G["nz"], G["nx"])
    ids = [e["id"] for e in m["list"]]
    back = np.array([t.index(ids[v]) if v != 255 else -1 for v in reg.ravel()]).reshape(reg.shape)
    assert (back == grid.region).all()
    assert ids == sorted(ids, key=t.index) and len(set(ids)) == len(ids)
    assert set(ids) == {t.regions[v]["id"] for v in np.unique(grid.region)}      # only regions present
    st = np.frombuffer(base64.b64decode(G["settlement"]), "<u2").reshape(G["nz"], G["nx"]).astype(np.int64)
    assert (np.where(st == 65535, -1, st) == grid.settlement).all()
    for e in m["list"]:
        assert set(e) == {"id", "name", "stone", "moor_line", "tree_limit", "arable_max", "stock_arable", "arable_mix",
                          "farm", "church", "default"}
        assert set(e["default"]) == {"main", "second", "share", "stone"} and e["stone"] == e["default"]["stone"]
        assert abs(sum(e["arable_mix"].values()) - 1.0) < 1e-3
    for s in m["settlements"]:
        assert set(s) == {"id", "s0", "s1", "x", "z", "core_r", "size", "region", "main", "second", "share", "stone",
                          "kit_wall", "kit_roof", "length"}
        assert 0 <= s["region"] < len(ids)
    runs = m["runs"]
    assert runs[0][0] == 0.0 and abs(runs[-1][1] - (len(x) - 1) * SPACING) < 0.11
    assert all(a[1] == b[0] for a, b in zip(runs, runs[1:])) and all(0 <= r[2] < len(ids) for r in runs)
    for s0, s1, i in runs:                                      # each run's samples are in its region
        k = int(round((s0 + s1) / 2 / SPACING))
        assert ids[i] == t.regions[ridx[k]]["id"]
    assert R.value_runs([1, 1, 2, 2, 2, 0], np.arange(6) * 2.0) == [(1, 0.0, 4.0), (2, 4.0, 10.0), (0, 10.0, 10.0)]


def test_regions_step_timing():
    """The whole regions step for a 100 km route: grid, settlements, palettes, cells, manifest (S3 budget: < 1 s)."""
    t = SAMPLE
    proj = Projection(54.70, -2.00)
    rng = np.random.default_rng(5)
    # a ~100 km figure-of-eight over ~28 x 18 km (with the margin a 124 x 88 cell grid), 30 villages, ~17 500 map
    # buildings
    th = np.linspace(0.0, 2 * np.pi, 200001)
    cx, cz = 14000.0 * np.sin(th), 9000.0 * np.sin(2 * th) + 600.0 * np.sin(17 * th)
    arc = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(cx), np.diff(cz)))])
    k = np.arange(0.0, arc[-1], SPACING)
    x, z = np.interp(k, arc, cx), np.interp(k, arc, cz)
    y = 150.0 + 200.0 * (0.5 + 0.5 * np.sin(k / 7000.0))
    n = len(x)
    town = np.zeros(n, bool)
    centres = np.sort(rng.choice(np.arange(2000, n - 2000), 30, replace=False))
    B = []
    for c in centres:
        L = int(rng.integers(100, 700))
        town[c:c + L] = True
        B.append(_buildings(float(x[c + L // 2]), float(z[c + L // 2]) + 40.0, int(rng.integers(20, 1200))))
    Bxy = np.vstack(B)
    la, lo = proj.to_latlon(Bxy[:, 0], Bxy[:, 1])
    Bll = np.column_stack([la, lo])
    wg = WorldGrid((x.min(), z.min(), x.max(), z.max()), 1500.0)
    t0 = time.perf_counter()
    grid = R.RegionGrid.for_world(t, proj, wg)
    ridx = grid.region_at(x, z)
    moor = grid.rule("moor_line", x, z)
    t1 = time.perf_counter()
    S = R.find_settlements_arrays(x, z, y, town, None, False, (), Bxy, Bll, None, proj, grid=grid)
    t2 = time.perf_counter()
    for s in S:
        R.palette(t, grid, s)
    grid.set_settlements(S)
    m = grid.manifest(np.arange(n) * SPACING, ridx)
    t3 = time.perf_counter()
    print(f"    100 km route, {grid.nx} x {grid.nz} cells, {len(S)} settlements, {len(Bxy)} buildings: grid + rules "
          f"{t1 - t0:.3f} s, settlements {t2 - t1:.3f} s, palettes + cells + manifest {t3 - t2:.3f} s, "
          f"total {t3 - t0:.3f} s")
    assert len(S) >= 10 and len(m["settlements"]) == len(S) and moor.shape == x.shape
    assert t3 - t0 < 1.0, t3 - t0


def main():
    tests = [(k, v) for k, v in globals().items() if k.startswith("test_") and callable(v)]
    failed = 0
    for name, fn in tests:
        t0 = time.perf_counter()
        try:
            fn()
            print(f"ok    {name} ({time.perf_counter() - t0:.2f} s)")
        except Exception:  # noqa: BLE001
            failed += 1
            print(f"FAIL  {name}")
            traceback.print_exc()
    print(f"{len(tests) - failed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
