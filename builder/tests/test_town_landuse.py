"""Tests for built-up roads from housing land the map hasn't drawn the houses of (backlog V-015; plan.housing_runs,
plan.RoadsidePlan.housing_gate, junctions._built_up). Plain asserts, no pytest:

    python -I -B builder/tests/test_town_landuse.py

Synthetic routes and map polygons only (a straight 3 km road along x, z = 0; side +1 / right is +z). Prints one line
per test; exit code 1 on a failure."""
from __future__ import annotations

import os
import sys
import time
import traceback

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import numpy as np  # noqa: E402

from veloscape_builder import junctions as J  # noqa: E402
from veloscape_builder import osm as O  # noqa: E402
from veloscape_builder import houses as H  # noqa: E402
from veloscape_builder import plan as P  # noqa: E402
from veloscape_builder.gpx import SPACING, Projection, Route  # noqa: E402
from veloscape_builder.landcover import LAND_HOUSING, LAND_TOWN, LAND_WATER, LandcoverRasteriser  # noqa: E402

PROJ = Projection(54.75, -2.00)
X = np.arange(0.0, 3000.0, SPACING)
QUIET = dict(log=lambda *a, **k: None)


def _area(x0, z0, x1, z1, tags, cls=O.URBAN):
    ring = np.array([[x0, z0], [x1, z0], [x1, z1], [x0, z1]], np.float64)
    return O.Area(cls=cls, outer=[ring], area=float((x1 - x0) * (z1 - z0)), tags=dict(tags))


def _estate(x0, z0, x1, z1):
    return _area(x0, z0, x1, z1, {"landuse": "residential"})


def _houses(x0, z0, x1, z1, step=20.0):
    """Map buildings (10 m squares) every `step` m over a box: a place whose houses the map has drawn."""
    out = []
    for cx in np.arange(x0 + step / 2, x1, step):
        for cz in np.arange(z0 + step / 2, z1, step):
            if abs(cz) < 8.0:
                continue                                # not on the road
            out.append(O.Building(pts=np.array([[cx - 5, cz - 5], [cx + 5, cz - 5], [cx + 5, cz + 5],
                                                [cx - 5, cz + 5]]), tags={"building": "house"}))
    return out


def _osm(areas=(), buildings=(), highways=()):
    return O.OsmData(areas=list(areas), buildings=list(buildings), highways=list(highways), available=True)


def _route():
    return Route("estate", 7, PROJ, X.copy(), np.zeros_like(X), np.full(len(X), 100.0), False, kind="climb")


def _plan(osm, route=None):
    route = route or _route()
    pl = P.RoadsidePlan(route, 7, "stone", 400.0, osm.buildings, cover=LandcoverRasteriser(osm), **QUIET)
    # every built-up sample has houses on at least one side (tools/add_regions.py relies on it)
    assert np.array_equal(pl.town, pl.town_side[0] | pl.town_side[1])
    return pl


def _span(mask):
    """(first, last) x of a mask along the test road, or None."""
    k = np.flatnonzero(mask)
    return (float(X[k[0]]), float(X[k[-1]])) if len(k) else None


def _near(span, lo, hi, tol=80.0):
    return span is not None and abs(span[0] - lo) <= tol and abs(span[1] - hi) <= tol


def test_estate_without_outlines_is_built_up():
    # an estate on both sides of the road, x 1000-2000 m, that the map has as housing land but no houses
    pl = _plan(_osm([_estate(1000, -400, 2000, 400)]))
    assert not pl.outline_town.any()
    assert _near(_span(pl.town), 1000, 2000), _span(pl.town)
    assert (pl.town_side[0] == pl.town).all() and (pl.town_side[1] == pl.town).all()
    assert not pl.town[X < 900].any() and not pl.town[X > 2100].any()
    print(f"    built-up {_span(pl.town)} m, both sides")


def test_estate_on_one_side_is_one_sided():
    # the estate only on the right (+z): fields (no map land) on the left
    pl = _plan(_osm([_estate(1000, 4, 2000, 800)]))
    assert _near(_span(pl.town_side[1]), 1000, 2000), _span(pl.town_side[1])
    assert not pl.town_side[0].any(), _span(pl.town_side[0])
    assert (pl.town == pl.town_side[1]).all()


def test_farmhouse_polygon_is_not_a_village():
    # a farmhouse and its garden mapped as residential (60 x 60 m, 200 m and one at 240 m of frontage) beside a
    # country road; and HOUSING_MIN on its own: 240 m of housing land along a road is no village, 300 m is
    for x0, w in ((1500, 60), (1200, 200), (1200, 240)):
        pl = _plan(_osm([_estate(x0, 4, x0 + w, 70)]))
        assert not pl.town.any() and not pl.housing_side.any(), (x0, w, _span(pl.town))
    sh = np.zeros(1500)
    sh[500:620] = 1.0                                   # 240 m at 2 m spacing
    assert not P.housing_runs(sh).any()
    sh[500:650] = 1.0                                   # 300 m
    assert _near(_span(np.r_[P.housing_runs(sh), np.zeros(len(X) - 1500, bool)]), 1000, 1300, 40)


def test_fields_parks_industry_are_not_built_up():
    # land beside the road that is not where houses stand: farmland, a park, an industrial estate, retail, a railway
    # yard, rural residential (scattered houses), each over x 1000-2000 both sides
    for a in (_area(1000, -400, 2000, 400, {"landuse": "farmland"}, O.FARMLAND),
              _area(1000, -400, 2000, 400, {"leisure": "park"}, O.PARK),
              _area(1000, -400, 2000, 400, {"landuse": "industrial"}),
              _area(1000, -400, 2000, 400, {"landuse": "retail"}),
              _area(1000, -400, 2000, 400, {"landuse": "railway"}),
              _area(1000, -400, 2000, 400, {"landuse": "residential", "residential": "rural"})):
        pl = _plan(_osm([a]))
        assert not pl.town.any() and not pl.housing_side.any(), (a.tags, _span(pl.town))
    # a park mapped over the middle of an estate: the estate either side of it, not the park
    pl = _plan(_osm([_estate(1000, -400, 2000, 400), _area(1300, -400, 1700, 400, {"leisure": "park"}, O.PARK)]))
    assert not pl.town[(X > 1400) & (X < 1600)].any()
    assert pl.town[(X > 1050) & (X < 1200)].all() and pl.town[(X > 1800) & (X < 1950)].all()


def _old_rule(osm):
    """The plan as it was before V-015: the housing land rule can never fire."""
    keep = P.HOUSING_SHARE
    P.HOUSING_SHARE = 2.0
    try:
        return _plan(osm)
    finally:
        P.HOUSING_SHARE = keep


def test_drawn_places_build_as_before():
    # a village whose houses the map has drawn, inside its housing land: the outline rule decides, exactly as it
    # did before V-015 (same plan arrays); and open country with no map land at all is untouched
    osm = _osm([_estate(1000, -300, 2000, 300)], _houses(1000, -300, 2000, 300))
    new, old = _plan(osm), _old_rule(osm)
    assert new.outline_town.any() and not new.housing_side.any()
    for k in ("town", "town_side", "setting", "kind", "urban_open"):
        assert np.array_equal(getattr(new, k), getattr(old, k)), k
    bare = _plan(_osm())
    assert not bare.town.any() and not bare.housing_side.any()
    # a drawn village with an undrawn estate beyond it: the estate adds its stretch, the village keeps its own
    pl = _plan(_osm([_estate(400, -400, 2600, 400)], _houses(400, -300, 900, 300)))
    assert _near(_span(pl.outline_town), 400, 900), _span(pl.outline_town)
    assert pl.town[(X > 1500) & (X < 2500)].all() and not pl.outline_town[X > 1100].any()


def test_deterministic():
    osm = _osm([_estate(1000, -400, 2000, 400), _estate(2300, 4, 2900, 600)], _houses(200, -100, 500, 100))
    a, b = _plan(osm), _plan(osm)
    for k in ("town", "town_side", "housing_side", "setting", "kind"):
        assert np.array_equal(getattr(a, k), getattr(b, k)), k


def _side_street(areas, length=600.0, kind="residential"):
    """A `kind` street leaving the road at x = 1500 for `length` m to +z; returns its arm's town_len."""
    street = O.Line(kind=kind, pts=np.array([[1500.0, 0.0], [1500.0, length]]), tags={"name": "Test Road"})
    osm = _osm(areas, highways=[street])
    route = _route()
    pl = _plan(osm, route)
    arms = J.find_arms(route, osm, lambda x, z: np.full(np.shape(x), 100.0), roads_only=True, plan=pl, **QUIET)
    arms = [a for a in arms if a.osm_kind == kind]
    assert len(arms) == 1, len(arms)
    return pl, arms[0].town_len


def test_side_street_into_estate_gets_town_len():
    pl, tl = _side_street([_estate(1000, -400, 2000, 800)])
    assert pl.town[int(1500 / SPACING)]
    assert tl >= 450.0, tl                              # built-up up the street, into the estate
    pl, tl0 = _side_street([])
    assert not pl.town.any() and tl0 == 0.0, tl0
    print(f"    side street built-up for {tl:.0f} m of its 600 m (none without the estate)")


def test_short_estate_street_gets_houses():
    # review finding 1: a 150 m cul-de-sac into an undrawn estate (the road through the estate is built-up) is a
    # built-up street, as an outline-drawn one would be; housing_runs' 250 m minimum is for the route only
    pl, tl = _side_street([_estate(1000, -400, 2000, 800)], length=150.0)
    assert pl.town[int(1500 / SPACING)]
    assert tl >= J.STREET_MIN + 40.0, tl
    sh = np.zeros(150)
    sh[10:150] = 1.0                                    # 140 m at 1 m spacing
    assert not P.housing_runs(sh, 1.0).any() and P.housing_runs(sh, 1.0, J.STREET_MIN)[20:140].all()
    print(f"    150 m cul-de-sac built-up for {tl:.0f} m")


def test_staggered_estates_keep_houses_in_the_gap():
    # review finding 2: an estate on the left that ends 160 m before one on the right starts. The road stays built-up
    # across the gap (as the outline rule joins its gaps), and the gap has houses: each side carries on from its end
    pl = _plan(_osm([_estate(600, -400, 1400, -4), _estate(1560, 4, 2400, 400)]))
    assert _near(_span(pl.town), 600, 2400), _span(pl.town)
    gap = (X > 1400) & (X < 1560)
    assert pl.town[gap].all() and (pl.town_side[0] | pl.town_side[1])[gap].all()
    assert not pl.town_side[1][X < 1300].any() and not pl.town_side[0][X > 1700].any()
    # and a village whose houses the map has drawn with its undrawn estate 150 m on (re-review finding 1): one
    # place, not a village, railings and town signs, then an estate. The gap has houses on both sides (the village's
    # at one end, the estate's at the other), and the whole place is sized by its length, not dressed as an estate
    osm = _osm([_estate(1050, 4, 2000, 400)], _houses(400, -100, 900, 100))
    pl = _plan(osm)
    assert _near(_span(pl.outline_town), 400, 900) and _near(_span(pl.town), 400, 2000), _span(pl.town)
    edge = (X > 930) & (X < 1020)
    assert pl.town[edge].all() and pl.town_side[0][edge].all() and pl.town_side[1][edge].all()
    assert len(P._runs(pl.town)) == 1 and not pl.estate.any() and pl.town_len[int(1500 / SPACING)] >= 1500.0


def _journey_route(ox, oz):
    """The test road as a journey section whose plane is shifted by (ox, oz) (build_journey.py)."""
    proj = Projection(PROJ.lat0, PROJ.lon0, ox, oz)
    return Route("estate", 7, proj, X - ox, np.zeros_like(X) - oz, np.full(len(X), 100.0), False, kind="journey")


def test_journey_sections_agree():
    # review finding 3: two sections of a journey are the same plane moved by whole 512 m tiles; the estate test
    # (800 m squares counted in 160 m cells) must cut the map the same way in both, or each section builds
    # different houses where they overlap. Estates whose share of the square is near HOUSING_CTX_SHARE.
    boxes = [(300, 4, 700, 260), (900, -230, 1500, -4), (1700, 4, 2100, 300), (2300, -200, 2900, -4),
             (1150, 4, 1350, 180), (2500, 4, 2700, 220)]
    ref = None
    for ox, oz in ((0.0, 0.0), (512.0, 0.0), (1536.0, -1024.0), (-2560.0, 512.0)):
        osm = _osm([_estate(a - ox, b - oz, c - ox, d - oz) for a, b, c, d in boxes])
        pl = _plan(osm, _journey_route(ox, oz))
        gx, gz = np.meshgrid(np.arange(-500.0, 3500.0, 37.0), np.arange(-700.0, 700.0, 41.0))
        got = (pl.town_side.copy(), pl.housing_gate(gx.ravel() - ox, gz.ravel() - oz))
        if ref is None:
            ref = got
            assert ref[0].any() and ref[1].any() and not ref[1].all()
        else:
            assert np.array_equal(got[0], ref[0]), (ox, oz, (got[0] != ref[0]).sum(1) * SPACING)
            assert np.array_equal(got[1], ref[1]), (ox, oz, int((got[1] != ref[1]).sum()))


def _loop_route(r=2000.0):
    """A closed loop of radius r starting at (0, 0) heading +x, the inside (+z) on the right; last point = first."""
    t = np.linspace(0.0, 2 * np.pi, int(round(2 * np.pi * r / SPACING)) + 1)
    x, z = r * np.sin(t), r - r * np.cos(t)
    x[-1], z[-1] = x[0], z[0]
    return Route("loop", 7, PROJ, x, z, np.full(len(x), 100.0), False, kind="loop")


def test_estate_across_loop_lap_line():
    # review finding 4: an estate 400 m long astride a loop's start / finish is one run, not two 200 m pieces under
    # HOUSING_MIN; and its length (town_len) counts both ends
    route = _loop_route()
    assert route.closed
    pl = _plan(_osm([_estate(-200, -400, 200, 400)]), route)
    n = route.n
    for si in range(2):
        assert pl.town_side[si][:60].all() and pl.town_side[si][-60:].all(), si
        assert not pl.town_side[si][250:n - 250].any(), si
    k = np.flatnonzero(pl.town)
    built = len(k) * SPACING
    assert 300.0 <= built <= 500.0 and 300.0 <= pl.town_len[0] == pl.town_len[-1], (built, pl.town_len[0])
    # housing_runs on its own: 160 m + 160 m across the lap line is one 320 m run
    sh = np.zeros(1001)
    sh[:80] = sh[-81:] = 1.0
    assert P.housing_runs(sh, closed=True)[[0, 40, 960, 1000]].all() and not P.housing_runs(sh).any()
    print(f"    built-up {built:.0f} m across the lap line (town_len {pl.town_len[0]:.0f} m)")


def test_seafront_estate():
    # review finding 7: an estate along a seafront road, the sea just beyond the left verge. Housing land is 24% of
    # the 800 m square but 46% of its land: an estate, judged on its land, not on the sea
    sea = O.Area(cls=O.WATER, outer=[np.array([[-1000.0, -1000.0], [4000.0, -1000.0], [4000.0, -12.0],
                                               [-1000.0, -12.0]])], area=5000.0 * 988.0, sea=0.0)
    pl = _plan(_osm([sea, _estate(800, 4, 2200, 194)]))
    assert pl.town_side[1][(X > 1200) & (X < 1800)].all(), _span(pl.town_side[1])
    assert not pl.town_side[0].any()
    print(f"    built-up {_span(pl.town_side[1])} m on the landward side")


def test_short_estate_run_is_no_village():
    # review finding 8: a 280 m stretch of undrawn estate on a town's edge is a town's street, not a small village
    # (no cottages, no village church); a village as short drawn by its outlines still is one. The estate reaches
    # the road for 280 m and spreads out behind it; the town's industrial estates lie across the road
    estate = [_estate(1000, 4, 1280, 800), _estate(700, 200, 1700, 800)]
    pl = _plan(_osm(estate + [_area(0, -1000, 3000, -300, {"landuse": "industrial"})]))
    run = pl.town & (X > 1050) & (X < 1230)
    assert run.any() and not pl.outline_town.any() and 250.0 <= pl.town_len[run].max() <= 320.0
    assert pl.estate[run].all() and not pl.small_village[run].any()
    assert H._estate(pl, int(np.flatnonzero(run)[0]))
    # re-review finding 2: the same housing land out in fields (town land 0.21 of the 1.76 km square) is a village
    # whose houses the map hasn't drawn: a small village, cottages and a church as any other
    pl = _plan(_osm(estate))
    run = pl.town & (X > 1050) & (X < 1230)
    assert run.any() and not pl.estate.any() and pl.small_village[run].all()
    assert not H._estate(pl, int(np.flatnonzero(run)[0]))
    vil = _plan(_osm((), _houses(1040, -100, 1240, 100)))
    vrun = vil.town & (X > 1050) & (X < 1230)
    assert vrun.any() and vil.town_len[vrun].max() <= P.SMALL_VILLAGE
    assert vil.small_village[vrun].all() and not vil.estate.any() and not H._estate(vil, int(np.flatnonzero(vrun)[0]))


def test_housing_raster():
    # osm.is_housing and LandcoverRasteriser.housing_codes: residential only, and not under a park drawn over it
    assert O.is_housing(_estate(0, 0, 10, 10))
    assert not O.is_housing(_area(0, 0, 10, 10, {"landuse": "industrial"}))
    assert not O.is_housing(_area(0, 0, 10, 10, {"landuse": "residential", "residential": "rural"}))
    assert not O.is_housing(O.Area(cls=O.URBAN, outer=[np.zeros((3, 2))]))         # coast areas carry no tags
    # caravan, park-home and traveller sites and holiday parks are no streets of houses (Crimdon, hunt finding 1)
    for t in ({"residential": "trailer_park"}, {"residential": "halting_site"}, {"tourism": "caravan_site"}):
        assert not O.is_housing(_area(0, 0, 10, 10, {"landuse": "residential", **t})), t
    lr = LandcoverRasteriser(_osm([_estate(0, 0, 100, 100), _area(40, 40, 60, 60, {"leisure": "park"}, O.PARK),
                                   _area(0, 0, 20, 20, {"landuse": "retail"}),
                                   _area(80, 80, 100, 100, {"natural": "water"}, O.WATER)]))
    c = lr.housing_codes(0.0, 0.0, 5.0, 20, 20)
    cls = lr.rasterise(0.0, 0.0, 5.0, 20, 20)
    assert c[6, 6] == LAND_HOUSING and c[10, 10] == 0 and c[1, 1] == LAND_TOWN and c[18, 18] == LAND_WATER
    assert ((c == LAND_HOUSING) | (c == LAND_TOWN) == (cls == O.URBAN)).all()


def test_trunk_road_and_path_are_left_to_outlines():
    # hunt findings 2-4: estates back onto a trunk road (the A167, the loop's dual carriageway) and a cycle path
    # (the C2C past Sunderland); no house fronts them, so only drawn houses (the outline rule) make them built-up.
    # A primary road through the same estate is a street
    osm = _osm([_estate(1000, -400, 2000, 400)])
    for rank, hw, built in ((8.0, 5.5, False), (9.0, 7.0, False), (4.0, 1.6, False), (7.0, 4.0, True)):
        route = _route()
        route.road_rank = np.full(route.n, rank, np.float32)
        route.half_width = np.full(route.n, hw, np.float32)
        pl = _plan(osm, route)
        assert pl.town.any() == built and pl.housing_side.any() == built, (rank, hw)
    # and a trunk road as a side street into the estate is no street of houses either
    _, tl = _side_street([_estate(1000, -400, 2000, 800)], kind="trunk")
    assert tl == 0.0, tl


def test_gap_without_housing_land_stays_open():
    # hunt finding 5: a school's grounds (land the map has as no housing at all) 150 m along the right side of an
    # estate road: that side stays open there (railings, not houses), the left goes on. A gap with some housing land
    # in it (the estate set back behind a 47 m strip, its farthest probe on housing land) is joined as before
    left = _estate(600, -400, 2400, -4)
    for gap_z0, joined in ((4.0, False), (50.0, True)):
        pl = _plan(_osm([left, _estate(600, 4, 1400, 400), _estate(1400, gap_z0, 1550, 400),
                         _estate(1550, 4, 2400, 400)] if joined else
                        [left, _estate(600, 4, 1400, 400), _estate(1550, 4, 2400, 400)]))
        gap = (X > 1420) & (X < 1530)
        assert pl.town_side[0][gap].all() and pl.town[gap].all()
        assert pl.town_side[1][gap].all() == joined and pl.town_side[1][gap].any() == joined, (gap_z0, joined)
        assert pl.town_side[1][(X > 700) & (X < 1350)].all() and pl.town_side[1][(X > 1600) & (X < 2300)].all()


def test_estates_across_loop_lap_line_join():
    # re-review finding 3: an estate on the left ends 56 m before a loop's finish, one on the right starts 62 m after
    # its start: one built-up road across the lap line, as on an open road, with houses in the gap
    route = _loop_route()
    n = route.n
    pl = _plan(_osm([_estate(-600, -400, -56, -4), _estate(62, 4, 600, 400)]), route)
    assert pl.town[:40].all() and pl.town[-40:].all() and (pl.town_side[0] | pl.town_side[1])[:40].all()
    assert len(P._runs(pl.town)) == 2 and pl.town_len[0] == pl.town_len[-1] >= 900.0, pl.town_len[0]
    assert not pl.town[400:n - 400].any()
    print(f"    built-up across the lap line, town_len {pl.town_len[0]:.0f} m")


def test_short_gap_on_both_sides_keeps_one_place():
    # final review finding 1 (kept as it was, by choice): a park 150 m long on both sides between two estates, and
    # 160 m of trunk road through one, stay one place with houses, as a drawn town's gap under 200 m does
    # (docs/roadside_rules.md: a village doesn't stop for a gap of less than 200 m). Split, the town would get speed
    # signs and village-fringe houses in the gap, and a short piece a village's church
    pl = _plan(_osm([_estate(600, -400, 1400, 400), _estate(1550, -400, 2400, 400),
                     _area(1400, -400, 1550, 400, {"leisure": "park"}, O.PARK)]))
    assert len(P._runs(pl.town)) == 1 and pl.town[(X > 1420) & (X < 1530)].all(), _span(pl.town)
    route = _route()
    route.road_rank = np.full(route.n, 4.0, np.float32)
    route.road_rank[(X >= 1420) & (X < 1580)] = 8.0
    pl = _plan(_osm([_estate(600, -400, 2400, 400)]), route)
    assert len(P._runs(pl.town)) == 1 and not pl.housing_side[:, (X > 1440) & (X < 1560)].any()


def test_width_tag_is_no_path():
    # final review finding 3: a residential street tagged width=3.5 (half width 1.75 after the tag) is still a
    # street of houses; a cycle track is not (its class's half width, osm.HIGHWAY_HALF_WIDTH)
    for kind, tags, built in (("residential", {"width": "3.5"}, True), ("cycleway", {}, False)):
        osm = _osm([_estate(600, -400, 2400, 400)],
                   highways=[O.Line(kind=kind, pts=np.array([[-100.0, 0.0], [3100.0, 0.0]]), tags=tags)])
        route = _route()
        O.apply_highway_attributes(route, osm, 3.0, log=lambda *a: None)
        pl = _plan(osm, route)
        assert pl.town[(X > 700) & (X < 2300)].all() == built and pl.town.any() == built, (kind, built)


def test_caravan_park_is_no_town_land():
    # final review finding 2: residential land that is no housing (a caravan park, rural) is not town land either, so
    # an undrawn village with a caravan park across the road is still a village (test_short_estate_run_is_no_village)
    estate = [_estate(1000, 4, 1280, 800), _estate(700, 200, 1700, 800)]
    for t in ({"residential": "trailer_park"}, {"tourism": "caravan_site"}, {"residential": "rural"}):
        pl = _plan(_osm(estate + [_area(300, -1000, 2300, -100, {"landuse": "residential", **t})]))
        run = pl.town & (X > 1050) & (X < 1230)
        assert run.any() and not pl.estate.any() and pl.small_village[run].all(), t
    lr = LandcoverRasteriser(_osm([_area(0, 0, 100, 100, {"landuse": "residential", "residential": "trailer_park"})]))
    assert (lr.housing_codes(0.0, 0.0, 5.0, 20, 20) == 0).all()


def test_side_without_houses_is_repaired():
    # final review finding 6: a built-up sample with houses on neither side (the rules never make one) takes its
    # nearest neighbour's sides with a warning; it doesn't stop the build
    pl = _plan(_osm([_estate(1000, -400, 2000, 4)]))
    k = np.flatnonzero(pl.town)
    assert len(k) and not pl.town_side[1].any()
    said = []
    pl.log = said.append
    pl.town = pl.town.copy()
    pl.town[k[-1] + 1:k[-1] + 6] = True
    pl._sided()
    assert pl.town_side[0][k[-1] + 1:k[-1] + 6].all() and not pl.town_side[1].any()
    assert np.array_equal(pl.town, pl.town_side[0] | pl.town_side[1]) and any("WARNING" in m for m in said)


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
