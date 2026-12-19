"""Region locality of the roadside plan (V-011, docs/british_regions.md S3 "RNG locality", S10.5). Plain asserts, no
pytest:

    python -I -B builder/tests/test_regions_locality.py

A made-up 18 km lane runs west to east across two regions: "west" and "east", both the sample table's North Pennines
record (data/regions_gb.sample.json, never the full table), divided at a line of longitude. One value of one region
is changed, the RoadsidePlan built again and the boundaries (plan.kind) and the stock behind them (plan.pasture)
compared sample by sample. Both regions take their turn: a change could only run on along the route (a carried
boundary, a shared random stream), so it is the region the lane rides through first (west) that tests it. The
dividing line is moved along the lane in 2.5 km steps, so the edge meets hills, moor and dale floors. Nothing is
downloaded.

What is held:
- A value read from the region record (walls, lowland, open, moor_walls, stock): nothing changes more than one field
  stretch beyond that region's own route samples.
- A value the grid blurs over BLUR cells (S2: hedge_top, wall_from, moor_line, tree_limit, arable_max, woodland, ...;
  ~1.7 km either side of the edge): nothing changes more than one stretch beyond the samples whose blurred rule
  changed (the region's samples and that blur fringe) or whose moor changed (a moor run, open or walled, and the
  MOOR_FRINGE of walled rough pasture that hangs off its ends). How far the changes reach past the region's own
  samples is printed: S10.5 as written counts from those, and the blur alone takes a change ~1.7 km past them.
Prints one line per test and the timings; exit code 1 on a failure."""
from __future__ import annotations

import copy
import json
import math
import os
import sys
import time
import traceback

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import numpy as np  # noqa: E402

from veloscape_builder import plan as P  # noqa: E402
from veloscape_builder import regions as R  # noqa: E402
from veloscape_builder.gpx import SPACING, Projection, Route  # noqa: E402
from veloscape_builder.terrain import WorldGrid  # noqa: E402

PROJ = Projection(54.75, -2.00)
SEED = 12345
EDGES = np.arange(-6250.0, 6251.0, 2500.0)      # m east of the plane origin: where the dividing line crosses the lane
with open(R.SAMPLE_FILE, encoding="utf-8") as _f:
    SAMPLE_DATA = json.load(_f)

# a value read from the record at the stretch's middle
RECORD_CASES = [
    ("walls .9 -> .3", {"walls": 0.3}),
    ("no walls", {"walls": 0.0, "moor_walls": 0.0}),
    ("lowland wall", {"lowland": "wall"}),
    ("lowland bank", {"lowland": "bank"}),      # walls only from the hedge line up
    ("open .15 -> .5", {"open": 0.5}),
    ("moor_walls .35 -> .9", {"moor_walls": 0.9}),
    ("stock to cattle", {"stock": {"sheep": 0.1, "cattle": 0.6, "arable": 0.3}}),
]
# a value the grid blurs (and the whole record swapped)
BLURRED_CASES = [
    ("hedge_top 200 -> 120", {"hedge_top": 120}),
    ("wall_from 250 -> 330", {"wall_from": 330}),
    ("moor_line 400 -> 330", {"moor_line": 330}),
    ("moor_line 400 -> 470", {"moor_line": 470, "tree_limit": 520}),
    ("arable_max 250 -> 150", {"arable_max": 150}),
    ("tree_limit 450 -> 360", {"tree_limit": 360}),
    ("woodland .7 -> 1.5", {"woodland": 1.5}),
    ("= durham_coalfield", "durham_coalfield"),
]


def _table(lon_div: float, which: int = 0, values=None) -> R.RegionTable:
    """West (region 0) and east (region 1) of lon_div: two copies of the sample's north_pennines; region `which`
    takes the overrides (a dict) or another sample record's values (its id)."""
    d = copy.deepcopy(SAMPLE_DATA)
    by = {r["id"]: r for r in d["regions"]}
    recs = []
    for k, (rid, ring) in enumerate((("west", [[54.0, -3.0], [54.0, lon_div], [55.5, lon_div], [55.5, -3.0]]),
                                     ("east", [[54.0, lon_div], [54.0, -1.0], [55.5, -1.0], [55.5, lon_div]]))):
        src = values if (k == which and isinstance(values, str)) else "north_pennines"
        r = copy.deepcopy(by[src])
        r.update({"id": rid, "name": rid, "polygons": [ring]})
        if k == which and isinstance(values, dict):
            r.update(values)
        recs.append(r)
    d["regions"] = recs
    return R.RegionTable(d, "synthetic")


def _route() -> Route:
    """18 km of lane, gently winding, from 85 to 475 m: dale floor, walled pasture and moor on either side of any
    edge."""
    x = np.arange(-9000.0, 9000.0, SPACING)
    z = 300.0 * np.sin(x / 2300.0)
    y = 280.0 + 150.0 * np.sin(2 * math.pi * x / 3100.0) + 45.0 * np.sin(2 * math.pi * x / 870.0 + 1.0)
    r = Route("locality", SEED, PROJ, x, z, y, True, kind="journey")
    r.find_duplicates()
    return r


def _plan(route: Route, table: R.RegionTable):
    """The plan as build.py makes it for a British world, and the blurred rules along the road."""
    wg = WorldGrid((float(route.x.min()), float(route.z.min()), float(route.x.max()), float(route.z.max())), 1500.0)
    grid = R.RegionGrid.for_world(table, PROJ, wg)
    ridx = np.asarray(grid.region_at(route.x, route.z))
    ml = grid.rule("moor_line", route.x, route.z).astype(np.float64)
    pl = P.RoadsidePlan(route, SEED, "stone", float(np.median(ml)), (), log=lambda *a, **k: None,
                        regions={"idx": ridx, "table": table, "grid": grid, "moor_line": ml})
    rules = {f: np.asarray(grid.rule(f, route.x, route.z), np.float64) for f in R.CONTINUOUS}
    return pl, ridx, rules


def _beyond(changed: np.ndarray, inside: np.ndarray, stretch_ids) -> tuple[int, float, int]:
    """Changed samples outside `inside`: how many, the farthest (m) from an inside sample, and the most stretches
    between a changed sample and the nearest stretch holding an inside sample (in the plan where that is fewer: a
    change of setting can move a break)."""
    out = np.flatnonzero(changed & ~inside)
    if not len(out):
        return 0, 0.0, 0
    ins = np.flatnonzero(inside)
    assert len(ins), "the changed region has no route samples"
    pos = np.searchsorted(ins, out)
    near = np.minimum(np.abs(out - ins[np.clip(pos - 1, 0, len(ins) - 1)]),
                      np.abs(ins[np.clip(pos, 0, len(ins) - 1)] - out))
    steps = min(max(int(np.min(np.abs(np.unique(sid[inside]) - sid[i]))) for i in out) for sid in stretch_ids)
    return len(out), float(near.max()) * SPACING, steps


def _sweep(cases, blurred: bool):
    """Every case at every edge, changed in each region in turn; returns {case: [worst stretches beyond, worst m,
    samples changed, blur fringe m past the region, (blurred) worst m and stretches past the region's own samples]}.
    Blurred cases also count samples whose moor changed as reached (see the module docstring)."""
    route = _route()
    worst = {}
    for xe in EDGES:
        _lat, lon = PROJ.to_latlon(np.array([xe]), np.array([0.0]))
        lon_div = float(lon[0])
        base = _plan(route, _table(lon_div))
        p0, r0, ru0 = base
        assert (r0 == 0).any() and (r0 == 1).any(), "the lane must cross both regions"
        for (name, values), which in ((c, k) for c in cases for k in (0, 1)):
            own = r0 == which
            p1, r1, ru1 = _plan(route, _table(lon_div, which, values))
            assert np.array_equal(r0, r1), "changing a region's values must not move its edge"
            fringe = own.copy()
            for f in R.CONTINUOUS:
                fringe |= ~np.isclose(ru0[f], ru1[f], rtol=0.0, atol=1e-6, equal_nan=True)
            moor = (p0.moor != p1.moor) | (p0.open_moor != p1.open_moor) | (p0.moor_fringe != p1.moor_fringe)
            inside = (fringe | moor) if blurred else own
            fringe_m = float((fringe & ~own).sum()) * SPACING
            w = worst.setdefault(name, [0, 0.0, 0, 0.0, 0.0, 0])
            w[3] = max(w[3], fringe_m)
            for what in ("kind", "pasture"):
                for si in range(2):
                    changed = getattr(p0, what)[si] != getattr(p1, what)[si]
                    w[2] += int(changed.sum())
                    _n, metres, steps = _beyond(changed, inside, (p0.stretch_id[si], p1.stretch_id[si]))
                    if steps > 1:
                        raise AssertionError(f"{name} ({('west', 'east')[which]}), edge at x {xe:.0f} m, {what} side "
                                             f"{si}: changed {steps} stretches ({metres:.0f} m) beyond the "
                                             f"{'blurred region' if blurred else 'region'}")
                    w[0], w[1] = max(w[0], steps), max(w[1], metres)
                    if blurred:     # (for the report: how far past the region's own samples the change reaches)
                        _n, m_own, s_own = _beyond(changed, own, (p0.stretch_id[si], p1.stretch_id[si]))
                        w[4], w[5] = max(w[4], m_own), max(w[5], s_own)
    return worst


def _show(worst, blurred):
    for name, (steps, metres, n, fringe_m, m_own, s_own) in worst.items():
        extra = (f"; blur fringe up to {fringe_m:.0f} m past the region's samples, changes up to {m_own:.0f} m"
                 f" ({s_own} stretch(es)) past them") if blurred else ""
        print(f"      {name:26s} {n:6d} samples changed; farthest outside: {metres:5.0f} m, {steps} stretch(es)"
              f" beyond{extra}")


def test_plan_repeats():
    # the same route and table give the same plan (no hidden state between builds)
    route = _route()
    a, _r, _u = _plan(route, _table(-2.0))
    b, _r, _u = _plan(route, _table(-2.0))
    for k in ("kind", "pasture", "setting", "stretch_id"):
        assert np.array_equal(getattr(a, k), getattr(b, k)), k


def test_record_values_stay_local():
    worst = _sweep(RECORD_CASES, blurred=False)
    assert sum(w[2] for w in worst.values()) > 0, "the changes must change something"
    _show(worst, False)


def test_blurred_values_stay_within_their_blur():
    worst = _sweep(BLURRED_CASES, blurred=True)
    assert sum(w[2] for w in worst.values()) > 0, "the changes must change something"
    _show(worst, True)


def test_made_up_side_roads_keep_the_old_moor_test():
    """S3, S9: made-up side roads (a map without roads) space out on the moor. In British worlds that is
    plan.moor; in every other world (no regions, or --region none) it stays the plain height test
    route.y > upland_m, since plan.moor's hysteresis and minimum length differ from it and one different step moves
    every later side road. So without regions the arms do not depend on plan.moor at all; with them they do."""
    from veloscape_builder import junctions as J
    route = _route()
    old = P.RoadsidePlan(route, SEED, "stone", 300.0, (), log=lambda *a, **k: None)
    gb, _, _ = _plan(route, _table(0.0))
    assert old.regions is None and (old.moor != (route.y > 300.0)).any()   # the two tests do differ here

    def ground(x, z):
        return np.asarray(route.y)[np.clip(np.round((np.asarray(x) - route.x[0]) / SPACING).astype(int), 0,
                                           route.n - 1)]

    def arms(pl, seed, flip):
        keep = pl.moor.copy()
        if flip:
            pl.moor = ~keep
        try:
            got = J.procedural_arms(route, pl, ground, seed=seed, log=lambda *a, **k: None, side_roads=True)
        finally:
            pl.moor = keep
        return [(round(float(a.s), 1), int(a.side), a.kind) for a in got]

    for seed in (0, 1, 2):
        assert arms(old, seed, False) == arms(old, seed, True), seed
        assert arms(gb, seed, False) != arms(gb, seed, True), seed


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
