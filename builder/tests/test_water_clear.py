"""Tests for water_clear.py, the builder's check that keeps houses, barns, crags and rocks out of the water the game draws
(backlog V-013). Plain asserts, no pytest:

    python -I -B builder/tests/test_water_clear.py

Hand-built canal, river, stream and a lake with an island: footprints clear by the bank clearance are accepted, ones in
the water or its clearance (the house, or only its front garden or the back of its Voxel Village plot) refused; a lake's
height rule and its islands drawn over; points (crags, rocks) by the drawn edge; scatter._river_clear measured to the
river's line, not its nearest point; scatter's _emit_model / _emit_rect refuse a wet house or barn, and _emit_pieces
leaves out boundary pieces in the water, after the same random draws as when built; plan's village-edge plots;
plot_quad holds every Voxel Village plot the game fits to every card (the plot models measured as Godot measures them);
the numbers match the game's (game_hd2d/scripts/water_map.gd, voxel_houses.gd). Prints one line per test; exit code 1
on a failure."""
from __future__ import annotations

import math
import os
import re
import sys
import time
import traceback
from types import SimpleNamespace

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import numpy as np  # noqa: E402

from veloscape_builder import houses as hs  # noqa: E402
from veloscape_builder import plan as pl  # noqa: E402
from veloscape_builder import scatter as sc  # noqa: E402
from veloscape_builder import water_clear as wc  # noqa: E402
from veloscape_builder.gpx import SPACING  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# A 7 m canal along z = 0 (x 0..400), a 10 m river along x = 1000, a 2.5 m stream along x = 2000, and a lake
# (x 3000..3100, z 0..100) with an island (x 3040..3060, z 40..60).
RIVERS = [{"kind": "canal", "width": 7.0, "pts": np.array([[0.0, 0.0], [200.0, 0.0], [400.0, 0.0]])},
          {"kind": "river", "width": 10.0, "pts": np.array([[1000.0, -200.0], [1000.0, 200.0]])},
          {"kind": "stream", "width": 2.5, "pts": np.array([[2000.0, -200.0], [2000.0, 200.0]])}]
LAKES = [{"outer": [np.array([[3000.0, 0.0], [3100.0, 0.0], [3100.0, 100.0], [3000.0, 100.0]])],
          "inner": [np.array([[3040.0, 40.0], [3060.0, 40.0], [3060.0, 60.0], [3040.0, 60.0]])]}]
W = wc.WaterClear(RIVERS, LAKES)


def box(cx, cz, hx, hz):
    return np.array([[cx - hx, cz - hz], [cx + hx, cz - hz], [cx + hx, cz + hz], [cx - hx, cz + hz]])


def test_constants_match_the_game():
    src = open(os.path.join(ROOT, "game_hd2d", "scripts", "water_map.gd"), encoding="utf-8").read()

    def const(name):
        return float(re.search(r"const %s := ([0-9.]+)" % name, src).group(1))
    assert const("PAD") == wc.GAME_PAD
    for kind, name in (("canal", "CLEAR_CANAL"), ("river", "CLEAR_RIVER"), ("stream", "CLEAR_STREAM"), ("lake", "CLEAR_LAKE")):
        assert const(name) == wc.CLEARANCE[kind], kind
    assert const("ABOVE") == wc.ABOVE
    vox = open(os.path.join(ROOT, "game_hd2d", "scripts", "voxel_houses.gd"), encoding="utf-8").read()
    assert float(re.search(r"const GARAGE_ROOM := ([0-9.]+)", vox).group(1)) == hs.GARAGE_SPACE
    assert float(re.search(r"clampf\(want / ab\.size\.x, ([0-9.]+), 1\.0\)", vox).group(1)) == wc.PLOT_MIN
    # the voxel sets: the game's SETS and model_lists folders
    sets = re.search(r"const SETS := \{(.*?)\}", vox, re.S).group(1)
    for k, v in re.findall(r'"(\w+)": "(\w+)"', sets):
        assert wc.VOXEL_SETS[k] == (v,) or (k == "shop" and wc.VOXEL_SETS[k] == ("shop", "store")), k
    assert '_glbs(root.path_join("school"), true) + _glbs(root.path_join("apartment")' in vox and \
        wc.VOXEL_SETS["flats"] == ("school", "apartment")


def test_voxel_boxes_as_godot_measures_them():
    # (measured with the game's models.gd _read_mesh on 19 Dec 2026: every one of the 110 plot models agreed to 1e-6 m)
    godot = {"bungalow/B2_1960s_Brick_Gable.glb": (-6.172, 5.457, -8.5, 8.5),
             "semi/04_Pebbledash_Flat_Garage.glb": (-8.087, 8.087, -8.5, 8.835),
             "detached/D02_Yellow_Stock_Detached_Garage.glb": (-7.955, 7.955, -8.5, 8.5),
             "church/K1_Norman_Gritstone.glb": (-11.0, 11.0, -9.5, 9.5)}
    for f, want in godot.items():
        lo, hi = wc.glb_box(os.path.join(wc.VOXEL_ROOT, f))
        assert np.allclose([lo[0], hi[0], lo[2], hi[2]], want, atol=1e-3), (f, lo, hi)
    vm = wc.voxel_models()
    assert all(vm[k] for k in wc.VOXEL_SETS), {k: len(v) for k, v in vm.items()}


def _game_plot(card, box):
    """The ground voxel_houses.gd's _house gives one plot model (box: x0, x1, z0, z1) fitted to a card (plot_fit /
    plot_rect, written out again here): (x0, x1, z0, z1) in the house frame, z towards the road from its front."""
    want_w = float(card.get("width", 0.0)) + (3.7 if card.get("garage") else 0.0)
    x0, x1, z0, z1 = box
    want = want_w if want_w > 0.0 else x1 - x0
    s = min(max(want / (x1 - x0), 0.75), 1.0)
    zs = float(card.get("front", 0.0)) - s * z1
    return s * x0, s * x1, s * z0 + zs, s * z1 + zs


def test_plot_quad_holds_every_game_plot():
    hs.load_models()
    cards = [c for cs in hs._all_cards.values() for c in cs]
    assert len(cards) > 20
    vm = wc.voxel_models()
    n = 0
    for card in cards:
        vset = wc.voxel_set(card)
        x0, x1, front, back = wc.plot_extent(card)
        width = float(card["width"]) + (hs.GARAGE_SPACE if card.get("garage") else 0.0)
        assert x0 <= -width / 2 + 1e-9 and x1 >= width / 2 - 1e-9 and back >= float(card["depth"]) - 1e-9
        assert front >= max(hs.model_front(card), 0.0) - 1e-9           # the kit house and its front garden
        assert vset in vm, card["type"]
        for box in vm[vset]:
            gx0, gx1, gz0, gz1 = _game_plot(card, box)
            assert x0 <= gx0 + 1e-6 and x1 >= gx1 - 1e-6 and -back <= gz0 + 1e-6 and front >= gz1 - 1e-6, (card["type"], box)
            n += 1
        q = wc.plot_quad(card, (10.0, 20.0), (0.0, 1.0), (-1.0, 0.0))  # turned: x along +z, facing -x
        assert np.allclose(q, [[10 - front, 20 + x0], [10 - front, 20 + x1], [10 + back, 20 + x1], [10 + back, 20 + x0]])
    assert n > 200
    # the two the review found the old fixed sizes short on: the villa's widest plots, the semis' deepest
    villa = next(c for c in cards if c["type"].endswith(":kit_detached_villa"))
    assert wc.plot_extent(villa)[1] >= 0.75 * 15.91 / 2 - 1e-3
    semi = next(c for c in cards if c["type"].endswith(":kit_semi_1930s"))
    assert wc.plot_extent(semi)[3] >= 17.335 - float(semi["front"]) - 1e-3


def test_canal_river_stream_clearance():
    edge = 3.5 + wc.GAME_PAD                                   # the canal's drawn edge
    assert W.quad_clear(box(100, edge + 3.7 + 3, 5, 3))        # 3.7 m past it: clear of the 3.6 m towpath (V-014)
    assert not W.quad_clear(box(100, edge + 3.5 + 3, 5, 3))    # 3.5 m: too near
    assert W.quad_clear(box(100, edge + 3.5 + 3, 5, 3), clearance=False)
    assert not W.quad_clear(box(100, 0, 2, 2)) and not W.quad_clear(box(100, -edge - 1, 3, 3))
    assert not W.quad_clear(box(200, 0, 300, 50))              # round the whole canal
    assert not W.quad_clear(box(-3, 0, 2, 2))                  # just past its end (rounded there: on the safe side)
    re_ = 5.0 + wc.GAME_PAD                                    # the river: its 3.2 m coping and grass strip
    assert W.quad_clear(box(1000 + re_ + 3.3 + 1, 0, 1, 1)) and not W.quad_clear(box(1000 + re_ + 3.1 + 1, 0, 1, 1))
    se = 1.25 + wc.GAME_PAD                                    # the stream: 2.9 m
    assert W.quad_clear(box(2000 - se - 3.0 - 1, 0, 1, 1)) and not W.quad_clear(box(2000 - se - 2.8 - 1, 0, 1, 1))
    assert not W.quad_clear(box(100, edge + 4.5 + 3, 5, 3), extra=1.0)
    # turned footprints
    c, s = math.cos(0.6), math.sin(0.6)
    q = box(0, 0, 6, 3) @ np.array([[c, s], [-s, c]]) + [150, 20]
    assert W.quad_clear(q) == (float(np.min(q[:, 1])) > edge + wc.CLEARANCE["canal"])


def test_lake_and_island():
    assert W.quad_clear(box(3050, 50, 9, 9))                   # on the island, 1 m from its shore
    assert not W.quad_clear(box(3050, 50, 9.6, 9.6))           # 0.4 m: inside the 0.5 m
    assert not W.quad_clear(box(3050, 20, 4, 4))               # in the lake
    assert not W.quad_clear(box(3050, 50, 80, 80))             # round it
    assert W.quad_clear(box(2995.4, 50, 4, 4)) and not W.quad_clear(box(2995.6, 50, 4, 4))
    assert W.in_lake([3010, 3050, 3200], [50, 50, 50]).tolist() == [True, False, False]
    assert W.in_lake([3050], [38.5], grow=2.0).tolist() == [True]
    # the same lake at level 5: it counts below 7 m (ABOVE: a "lake" mapped on a hillside lies under the ground), and
    # water.gd draws it over the island, so the island is water for what stands on it below 5 m
    lv = wc.WaterClear([], [dict(LAKES[0], level=5.0)])
    assert lv.in_lake([3010, 3010, 3050, 3050, 3050], [50] * 5, y=[6.9, 7.1, 4.9, 5.1, 9.0]).tolist() == [True, False, True, False, False]
    assert lv.in_lake([3010, 3050], [50, 50]).tolist() == [True, False]                    # (no height: as before)
    assert not lv.quad_clear(box(3050, 20, 4, 4), y=6.0) and lv.quad_clear(box(3050, 20, 4, 4), y=7.5)
    assert lv.quad_clear(box(3050, 50, 9, 9), y=5.5) and not lv.quad_clear(box(3050, 50, 9, 9), y=4.5)
    assert lv.quad_clear(box(3050, 50, 9, 9)) and not lv.quad_clear(box(3050, 50, 9.6, 9.6), y=5.5)
    assert lv.points_clear([3050, 3050, 3010], [50, 50, 50], 0.0, [4.0, 6.0, 8.0]).tolist() == [False, True, True]


def test_points():
    edge = 3.5 + wc.GAME_PAD
    ok = W.points_clear([100, 100, 100, 3010, 3050, 3050], [edge - 0.1, edge + 0.1, edge + 1.0, 50, 50, 41], 0.0)
    assert ok.tolist() == [False, True, True, False, True, True], ok
    ok = W.points_clear([100, 100], [edge + 0.5, edge + 1.5], np.array([1.0, 1.0]))
    assert ok.tolist() == [False, True]
    assert wc.WaterClear().points_clear([0.0], [0.0]).tolist() == [True]


def test_river_clear_to_the_line():
    # a river mapped with points 40 m apart: 5 m off its line midway between two is 20.6 m from the nearest point
    rv = [{"kind": "river", "width": 4.0, "pts": np.array([[0.0, 0.0], [40.0, 0.0], [80.0, 0.0]])}]
    w = wc.WaterClear(rv, [])
    gap = w.river_gap([20.0, 20.0, 60.0], [5.0, 2.4, -2.0])
    assert np.allclose(gap, [3.0, 0.4, 0.0]), gap
    fake = SimpleNamespace(water_clear=w)
    ok = sc.TileScatter._river_clear(fake, np.array([20.0, 20.0, 20.0]), np.array([5.0, 2.4, 2.8]), 0.5)
    assert ok.tolist() == [True, False, True], ok           # (2.4: 0.4 past the bank, inside the drawn 0.6)
    ok = sc.TileScatter._river_clear(fake, np.array([20.0, 20.0]), np.array([4.5, 5.5]), 3.0)
    assert ok.tolist() == [False, True], ok
    none = SimpleNamespace(water_clear=None)
    assert sc.TileScatter._river_clear(none, np.array([0.0]), np.array([0.0]), 1.0).tolist() == [True]


def test_plot_quad_front_garden_and_voxel_back():
    # a kit house of no voxel set: the house, its garage room either side and its front garden
    kit = {"type": "house_test:kit", "width": 10.4, "depth": 10.1, "front": 6.0, "garage": True}
    q = wc.plot_quad(kit, (0.0, 0.0), (1.0, 0.0), (0.0, 1.0))
    assert np.allclose(q.min(0), [-(10.4 + 3.7) / 2, -10.1]) and np.allclose(q.max(0), [(10.4 + 3.7) / 2, 6.0])
    # drawn as a bungalow's Voxel Village plots: every plot model fitted (17 m deep from the back of the pavement)
    card = dict(kit, type="house_bungalow:test")
    x0, x1, front, back = wc.plot_extent(card)
    assert front == 6.0 and abs(back - (17.0 - 6.0)) < 1e-6 and x1 >= (10.4 + 3.7) / 2
    edge = 3.5 + wc.GAME_PAD + wc.CLEARANCE["canal"]
    # facing the canal (zdir -z): the house itself 5 m clear, its front garden (6 m) not
    fm = np.array([100.0, edge + 5.0])
    assert W.quad_clear(np.array([fm + [-5.2, 0], fm + [5.2, 0], fm + [5.2, 10.1], fm + [-5.2, 10.1]]))
    assert not W.quad_clear(wc.plot_quad(card, fm, (1.0, 0.0), (0.0, -1.0)))
    # backing onto it: the kit house (10.1 m) clear, the voxel plot (11 m behind the front) not
    fm2 = np.array([100.0, edge + 10.5])
    assert W.quad_clear(np.array([fm2 + [-5.2, 0], fm2 + [5.2, 0], fm2 + [5.2, -10.1], fm2 + [-5.2, -10.1]]))
    assert not W.quad_clear(wc.plot_quad(card, fm2, (1.0, 0.0), (0.0, 1.0)))
    assert W.quad_clear(wc.plot_quad(card, fm2 + [0, 0.6], (1.0, 0.0), (0.0, 1.0)))
    half, fwd, back = wc.fringe_extent()
    assert half >= 7.0 and fwd >= 6.0 and back >= 10.0


class _Scatter(sc.TileScatter):
    """Just enough of a TileScatter to place one building (no rasters, no roads)."""

    def __init__(self, water):
        self.ox, self.oz = 0.0, 0.0
        self.water = water
        self.inst = sc.Instances()
        self.rng = np.random.default_rng(7)
        self.style = "brick"
        self.regions = None
        self.sampler = lambda x, z: np.zeros(len(np.atleast_1d(x)))

    def _footprint_on_road(self, ring, margin=0.5):
        return False

    def _quad_taken(self, quad):
        return False

    def _mark_block(self, pts, grow=2, mask=None):
        pass


def test_emit_refuses_wet_after_the_same_draws():
    water = SimpleNamespace(rivers=RIVERS, lakes=LAKES)
    card = {"type": "house_detached:test", "kind": "detached", "width": 10.0, "depth": 8.0, "front": 6.0}
    edge = 3.5 + wc.GAME_PAD + wc.CLEARANCE["canal"]
    states = []
    for z, want in ((edge + 4.0, False), (edge + 25.0, True)):       # facing the canal: its front garden in the towpath / clear
        s = _Scatter(water)
        rng = np.random.default_rng(3)
        got = s._emit_model(card, np.array([100.0, z]), np.array([1.0, 0.0]), np.array([0.0, 1.0]), rng=rng)
        assert got == want, (z, got)
        assert ("house_detached:test" in s.inst.data) == want
        assert bool(getattr(s, "model_quads", [])) == want and bool(getattr(s, "pads", [])) == want
        states.append(rng.bit_generator.state)
    assert states[0] == states[1]                    # the refused house drew what a built one does
    states = []
    for z, want in ((edge + 4.0, None), (edge + 30.0, True)):        # a barn: in the towpath / clear
        s = _Scatter(water)
        got = s._emit_rect(100.0, z, 20.0, 10.0, 0.0, 5.0, "barn", wall_col=[0.2, 0.2, 0.2, sc.STYLE_BARN])
        assert (got is not None) == bool(want) and ("house_wall" in s.inst.data) == bool(want)
        states.append(s.rng.bit_generator.state)
    assert states[0] == states[1]
    s = _Scatter(water)
    s._emit_slab(100.0, 3.0, 4.0, 2.0, 0.0, [0.5, 0.5, 0.5, 1.0])     # paving in the canal
    s._emit_slab(100.0, 6.0, 4.0, 2.0, 0.0, [0.5, 0.5, 0.5, 1.0])     # beside it (paving keeps no clearance)
    assert len(s.inst.merged()["house_wall"]) == 1
    # no water: nothing refused, no checks
    s = _Scatter(None)
    assert s.water_clear is None and not s._wet(box(100, 0, 2, 2))


def test_emit_pieces_keep_out_of_the_water():
    """A field wall and a fence across the canal: the pieces whose middle (posts: their foot) is in the drawn water are
    left out, after the same draws as when every piece is built."""
    line = np.array([[100.0, -30.0], [100.0, 30.0]])
    got = {}
    for water in (SimpleNamespace(rivers=RIVERS, lakes=LAKES), None):
        s = _Scatter(water)
        s.cls = np.zeros((300, 300), np.uint8)
        s.road_d = np.full((300, 300), 1e9)
        s.route = SimpleNamespace(half_width=np.array([3.0]))
        s.plan = None
        s._emit_pieces("wall", line, clip=False)
        s._emit_pieces("fence", line, clip=False)
        got[water is None] = (s.inst.merged(), s.rng.bit_generator.state)
    (wet, st_wet), (dry, st_dry) = got[False], got[True]
    assert st_wet == st_dry                                  # the same draws
    edge = 3.5 + wc.GAME_PAD
    for kind in ("wall", "fence_rail", "fence_post"):
        z = wet[kind][:, 11]                                 # (origin z, tile-local; the tile's corner at 0, 0)
        assert len(dry[kind]) > len(wet[kind]) > 0 and (np.abs(z) > edge).all(), (kind, len(dry[kind]), len(wet[kind]))
        assert (np.abs(dry[kind][:, 11]) <= edge).sum() == len(dry[kind]) - len(wet[kind]), kind


def test_fringe_plots_keep_out_of_the_water():
    # a straight road along z = 0 (x 0..1000) and the canal 40 m to its right (+z), parallel
    n = int(1000 / SPACING) + 1
    route = SimpleNamespace(x=np.arange(n) * SPACING, z=np.zeros(n), n=n, half_width=np.full(n, 3.0), length=1000.0)
    canal = [{"kind": "canal", "width": 7.0, "pts": np.array([[0.0, 40.0], [1000.0, 40.0]])}]
    plan = SimpleNamespace(route=route, water=SimpleNamespace(rivers=canal, lakes=[]))
    dry = pl.RoadsidePlan._fringe_dry
    # side -1 (left of the road's direction, +x): the normal (-t.z, t.x) * side = (0, -1): away from the canal
    assert dry(plan, 500.0, -1, 5.0, "hedge")
    # side 1: towards it; a 5 m setback puts the house front 3 + 3.2 + 0.6 + 5 = 11.8 m out, its plot to ~28 m: clear
    # of the canal's towpath (40 - 4.1 - 3.6 = 32.3 m)
    assert dry(plan, 500.0, 1, 5.0, "hedge")
    assert not dry(plan, 500.0, 1, 14.0, "hedge")      # 14 m back: the plot reaches the towpath
    plan.water = None
    assert dry(plan, 500.0, 1, 14.0, "hedge")


def test_deterministic():
    a = wc.WaterClear(RIVERS, LAKES)
    x = np.linspace(-50, 3200, 400)
    z = np.linspace(-20, 120, 400)
    assert (a.points_clear(x, z, 0.5) == W.points_clear(x, z, 0.5)).all()
    assert wc.WaterClear.of(None) is None and wc.WaterClear.of(SimpleNamespace(rivers=[], lakes=[])) is None
    holder = SimpleNamespace(rivers=RIVERS, lakes=LAKES)
    assert wc.WaterClear.of(holder) is wc.WaterClear.of(holder)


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
