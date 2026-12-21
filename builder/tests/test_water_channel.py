"""Tests for the builder's stream channel (water.py Channels / channel_cut; V-014, Chris 20 Dec 2026: "Fix buried
streams"). Plain asserts, no pytest:

    python -I -B builder/tests/test_water_channel.py

On a 2 m grid with flat ground 0.3 m over a stream's ribbon (the builder's levels: the export's 0.3 m drop), a 2.5 m
stream straight, one on the diagonal and one with a bend, and a 1.5 m one on a 15 % hillside: the ground drawn at its
line (the 2 m triangles) at least 0.2 m under the ribbon all along, under it over the ribbon's whole width (bar its
last 0.25 m on the hillside's low side), back to the ground by the ribbon's edge + CHANNEL_OUT (and a texel); only ever lowered, by
CHANNEL_MAX at most; no step between neighbouring texels grown by more than 0.5 m; a grid cut in two pieces the same as
cut whole (the builder's tiles); the constants the same as the game's carve (water_banks.gd CARVE_*). Prints one line
per test; exit code 1 on a failure."""
from __future__ import annotations

import os
import re
import sys
import time
import traceback

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "builder"))

import numpy as np  # noqa: E402

from veloscape_builder import water as wt  # noqa: E402

RES = 2.0
LEVEL = 50.0        # the builder's level; the ribbon is drawn at LEVEL - EXPORT_DROP


def grid(x0, x1, z0, z1):
    xs = np.arange(x0, x1 + 0.01, RES)
    zs = np.arange(z0, z1 + 0.01, RES)
    return np.meshgrid(xs, zs)


def stream(pts, width=2.5, slope=0.0):
    p = np.asarray(pts, float)
    return {"kind": "stream", "width": width, "pts": p, "level": np.full(len(p), LEVEL) - slope * 0.0}


def drawn(H, X, Z, x, z):
    """The ground as drawn at (x, z): the 2 m grid's triangle there (split along the b-c diagonal, as the game's mesh)."""
    fx = (x - X[0, 0]) / RES
    fz = (z - Z[0, 0]) / RES
    i = np.clip(np.floor(fx).astype(int), 0, X.shape[1] - 2)
    j = np.clip(np.floor(fz).astype(int), 0, X.shape[0] - 2)
    u, v = fx - i, fz - j
    a, b, c, d = H[j, i], H[j, i + 1], H[j + 1, i], H[j + 1, i + 1]
    lo = a + (b - a) * u + (c - a) * v
    hi = d + (c - d) * (1 - u) + (b - d) * (1 - v)
    return np.where(u + v <= 1.0, lo, hi)


def along(pts, step=1.0):
    p = np.asarray(pts, float)
    out, nrm = [], []
    for a, b in zip(p[:-1], p[1:]):
        L = float(np.hypot(*(b - a)))
        d = (b - a) / L
        t = np.arange(0.5, L, step)
        out.append(a + d * t[:, None])
        nrm.append(np.tile([-d[1], d[0]], (len(t), 1)))
    return np.concatenate(out), np.concatenate(nrm)


def line_dist(q, pts):
    p = np.asarray(pts, float)
    best = np.full(len(q), np.inf)
    for a, b in zip(p[:-1], p[1:]):
        ab = b - a
        t = np.clip(((q - a) @ ab) / (ab @ ab), 0.0, 1.0)
        best = np.minimum(best, np.hypot(*(q - (a + t[:, None] * ab)).T))
    return best


def check_stream(pts, width, ground, edge_slack=0.0):
    X, Z = grid(-60.0, 260.0, -60.0, 260.0)
    G = ground(X, Z)
    ch = wt.Channels([stream(pts, width)])
    H = ch.carve(X, Z, G)
    R = LEVEL - wt.EXPORT_DROP
    hw = width * 0.5 + wt.RIBBON_PAD
    # only lowered, by CHANNEL_MAX at most
    assert (H <= G + 1e-9).all()
    assert (G - H).max() <= wt.CHANNEL_MAX + 1e-9
    # the line at least 0.3 m under the ribbon, the ribbon's width under it (3 m in from the ends)
    P, N = along(pts)
    keep = np.ones(len(P), bool)
    keep[:3] = keep[-3:] = False
    P, N = P[keep], N[keep]
    line = drawn(H, X, Z, P[:, 0], P[:, 1])
    assert (line <= R - 0.2).all(), (line - R).max()
    for e in np.arange(-hw + 0.125, hw, 0.25):
        if abs(e) > hw - edge_slack:
            continue
        q = P + N * e
        g = drawn(H, X, Z, q[:, 0], q[:, 1])
        assert (g < R).all(), (e, (g - R).max())
    # back to the ground by the ribbon's edge + CHANNEL_OUT
    for e in (hw + wt.CHANNEL_OUT + 1.5, -(hw + wt.CHANNEL_OUT + 1.5)):     # (+ a texel's diagonal: the triangles)
        q = P + N * e
        far = line_dist(q, pts) > hw + wt.CHANNEL_OUT + 1.45
        if far.any():
            g0 = drawn(G, X, Z, q[far, 0], q[far, 1])
            g1 = drawn(H, X, Z, q[far, 0], q[far, 1])
            assert np.abs(g1 - g0).max() < 1e-6
    # no step between neighbours grown by more than 0.5 m
    for ax in (0, 1):
        od = np.abs(np.diff(G, axis=ax))
        nd = np.abs(np.diff(H, axis=ax))
        assert (nd <= od + 0.5 + 1e-6).all(), (nd - od).max()
    return X, Z, G, H


def test_straight_on_flat_ground():
    check_stream([[0.0, 100.0], [200.0, 100.0]], 2.5, lambda X, Z: np.full(X.shape, LEVEL))


def test_diagonal_and_bend():
    check_stream([[0.0, 0.0], [100.0, 90.0], [200.0, 60.0]], 2.5, lambda X, Z: np.full(X.shape, LEVEL))


def test_narrow_on_a_hillside():
    # 15 % across the line: the low bank's last 0.25 m may stand over the ribbon's edge (a hillside's lower bank)
    check_stream([[0.0, 100.0], [200.0, 100.0]], 1.5, lambda X, Z: LEVEL + 0.15 * (Z - 100.0), edge_slack=0.25)


def test_tiles_agree():
    pts = [[0.0, 0.0], [100.0, 90.0], [200.0, 60.0]]
    ch = wt.Channels([stream(pts)])
    X, Z = grid(-60.0, 260.0, -60.0, 260.0)
    G = np.full(X.shape, LEVEL) + 0.01 * X
    whole = ch.carve(X, Z, G)
    k = X.shape[1] // 2
    left = ch.carve(X[:, :k + 1], Z[:, :k + 1], G[:, :k + 1])
    right = ch.carve(X[:, k:], Z[:, k:], G[:, k:])
    assert np.array_equal(whole[:, :k + 1], left) and np.array_equal(whole[:, k:], right)


def test_the_old_carve_left_for_wide_water():
    # a river 4 m wide or more keeps the old profile (Channels gets only the narrow ones)
    assert wt.SMALL_WIDTH == 4.0
    ch = wt.Channels([])
    X, Z = grid(0.0, 10.0, 0.0, 10.0)
    G = np.full(X.shape, LEVEL)
    assert ch.carve(X, Z, G) is G


def test_streams_still_found_as_water():
    # every stream stays in river_data / river_tree, where side-road bridges, rail spans, track paths and house
    # plots look water up (junctions._water_along); only the old carve leaves the narrow ones to Channels
    import types
    from veloscape_builder.junctions import _water_along
    wet = {}
    for kind in ("stream", "river"):
        ww = types.SimpleNamespace(kind=kind, pts=np.array([[0.0, -50.0], [0.0, 50.0]]), tags={})
        osm = types.SimpleNamespace(available=True, areas=[], waterways=[ww])
        wf = wt.WaterFeatures(osm, lambda x, z: np.full(np.shape(x), 100.0), (-500, -500, 500, 500),
                              log=lambda *a: None)
        assert wf.river_tree is not None and len(wf.river_data) >= 2
        P = np.column_stack([np.linspace(-20.0, 20.0, 41), np.zeros(41)])
        w, _lvl = _water_along(wf, P)
        wet[kind] = int(w.sum())
        narrow = wf.rivers[0]["width"] < wt.SMALL_WIDTH
        assert (wf._wide_tree is None) == narrow, kind
        assert (wf.channels.tree is not None) == narrow, kind
    assert wet["stream"] > 0 and wet["river"] > wet["stream"], wet


def test_constants_match_the_game():
    src = open(os.path.join(ROOT, "game_hd2d", "scripts", "water_banks.gd"), encoding="utf-8").read()

    def const(name):
        return float(re.search(r"const %s := ([0-9.]+)" % name, src).group(1))
    assert const("CARVE_SLOPE") == wt.CHANNEL_SLOPE
    assert const("CARVE_MAX") == wt.CHANNEL_MAX
    assert const("CARVE_OUT") == wt.CHANNEL_OUT
    assert const("OPEN_W") == wt.SMALL_WIDTH
    assert const("PAD") == wt.RIBBON_PAD
    a, b, lo, hi = wt.CHANNEL_D
    assert '"D": clampf(%s * w + %s, %s, %s)' % (a, b, lo, hi) in src
    assert '"r0": maxf(0.5, w * 0.5 - 0.5)' in src
    assert "var tg := lerpf(wa, wb, t) - D + CARVE_SLOPE * maxf(0.0, d - r0)" in src
    # (V-018) cmax is CARVE_MAX but on a line's last segment to a culvert's headwall by the road, which the game alone adds
    assert "var cmax := CARVE_MAX" in src
    assert "var cut := minf(gq - tg, minf(cmax, CARVE_SLOPE * (out - d)))" in src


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
