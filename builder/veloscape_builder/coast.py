"""The sea, from OpenStreetMap's coastline (owner, 9 Dec 2026: "Coast 2 Coast UK Route. whitehaven to sunderland" - the
journey starts on Whitehaven's harbour and ends on Sunderland's seafront, and until then nothing knew where the sea was:
both ends showed fields where the water is).

OpenStreetMap draws the sea only by its edge: natural=coastline ways, joined end to end, LAND ON THEIR LEFT and the sea
on their right. `sea_rings(lines, box)` turns the coastline that crosses a rectangle into the sea inside it:
  1. the ways are joined into chains (one way's last point is the next one's first);
  2. each chain is cut to the rectangle into pieces that come in over its edge and go out again (a chain that stops
     inside, where a region file ends, is carried straight on to the nearest edge);
  3. the pieces are walked: along a piece to where it leaves, then CLOCKWISE round the rectangle (the sea stays on the
     right) to where the next piece comes in, and on until the ring closes - each ring is one stretch of sea;
  4. chains closed inside the rectangle are islands (wound anticlockwise: holes in the sea round them) or, wound the
     other way, sea enclosed by land (rings of their own).
A rectangle no coastline crosses is land (no rings), unless it holds only islands: then it is sea round them.

Coordinates: the builder's local x (east) / z (south). The walk runs with y = -z (north up), where clockwise and "on
the right" mean what they usually do.
Used by build.py (`add_sea`: the sea as a WATER area - land cover, water.py's carving and the game's water surface) and
tools/make_street_map.py (the minimap)."""
from __future__ import annotations

import numpy as np

KEY_DP = 3                  # way ends matched to the millimetre when joining ways
LEVEL_RANGE = (0.0, 3.0)    # the sea's surface (m): a low share of the elevation map along the shore, within this
ROAD_ABOVE = 1.0            # ... and at least this far under the lowest road within ROAD_NEAR of the shore
ROAD_NEAR = 300.0
TIDAL_NEAR = 30.0           # mapped water this close to the sea (or to water at its level) ...
TIDAL_RISE = 4.0            # ... and at most this far above it is a harbour basin / tidal river: the sea's level


def _key(p):
    return (round(float(p[0]), KEY_DP), round(float(p[1]), KEY_DP))


def chains(lines):
    """Join coastline ways (N x 2 arrays, each in its own direction) end to start: [(points, closed)]."""
    segs, seen = [], set()
    for line in lines:
        s = np.asarray(line, np.float64)
        if len(s) < 2:
            continue
        k = (_key(s[0]), _key(s[-1]), len(s))       # the same way from two region files: once
        if k in seen:
            continue
        seen.add(k)
        segs.append(s)
    starts, ends = {}, set()
    for k, s in enumerate(segs):
        starts.setdefault(_key(s[0]), []).append(k)
        ends.add(_key(s[-1]))
    used = [False] * len(segs)

    def follow(k):
        parts = [segs[k]]
        used[k] = True
        first = _key(segs[k][0])
        while True:
            e = _key(parts[-1][-1])
            if e == first:
                break
            nxt = [j for j in starts.get(e, []) if not used[j]]
            if not nxt:
                break
            used[nxt[0]] = True
            parts.append(segs[nxt[0]][1:])
        c = np.vstack(parts)
        return c, len(c) >= 4 and _key(c[0]) == _key(c[-1])

    out = []
    for k, s in enumerate(segs):            # chain heads first: no way ends where this one starts
        if not used[k] and _key(s[0]) not in ends:
            out.append(follow(k))
    for k in range(len(segs)):              # the rest closes on itself
        if not used[k]:
            out.append(follow(k))
    return out


def _clip(a, b, box):
    """Liang-Barsky: the part (t0, t1) of segment a-b inside box, or None."""
    x0, y0, x1, y1 = box
    dx, dy = b[0] - a[0], b[1] - a[1]
    t0, t1 = 0.0, 1.0
    for p, q in ((-dx, a[0] - x0), (dx, x1 - a[0]), (-dy, a[1] - y0), (dy, y1 - a[1])):
        if p == 0.0:
            if q < 0.0:
                return None
            continue
        r = q / p
        if p < 0.0:
            if r > t1:
                return None
            t0 = max(t0, r)
        else:
            if r < t0:
                return None
            t1 = min(t1, r)
    return t0, t1


def _on_edge(p, box, tol):
    x0, y0, x1, y1 = box
    return min(abs(p[0] - x0), abs(p[0] - x1), abs(p[1] - y0), abs(p[1] - y1)) <= tol


def _to_edge(p, box):
    """The nearest point on the box's edge (a chain that stops inside is carried straight on to it)."""
    x0, y0, x1, y1 = box
    k = int(np.argmin([p[0] - x0, x1 - p[0], p[1] - y0, y1 - p[1]]))
    q = np.array(p, np.float64)
    if k == 0:
        q[0] = x0
    elif k == 1:
        q[0] = x1
    elif k == 2:
        q[1] = y0
    else:
        q[1] = y1
    return q


def _pieces(c, closed, box, tol):
    """Cut one chain to the box: (pieces that cross the box's edge, rings closed inside it)."""
    out = []
    cur = None
    for a, b in zip(c[:-1], c[1:]):
        r = _clip(a, b, box)
        if r is None:
            cur = None
            continue
        t0, t1 = r
        pa, pb = a + (b - a) * t0, a + (b - a) * t1
        if cur is None:
            cur = [pa]
            out.append(cur)
        if np.hypot(*(pb - cur[-1])) > 1e-9:
            cur.append(pb)
        if t1 < 1.0:                        # leaves through the edge
            cur = None
    if closed and len(out) == 1 and not _on_edge(out[0][0], box, tol) and len(out[0]) >= 4:
        return [], [np.array(out[0])]       # never leaves the box: an island (or an enclosed sea)
    if closed and len(out) >= 2 and not _on_edge(out[0][0], box, tol):
        last = out.pop()                    # the ring's seam is inside: its last piece runs on into its first
        out[0][:0] = last[:-1]
    pieces = []
    for p in out:
        if len(p) < 2:
            continue
        p = list(p)
        if not _on_edge(p[0], box, tol):
            p.insert(0, _to_edge(p[0], box))
        if not _on_edge(p[-1], box, tol):
            p.append(_to_edge(p[-1], box))
        pieces.append(np.array(p))
    return pieces, []


def _perim(p, box):
    """Where a point on the box's edge lies round it, clockwise from the top-left corner (north up)."""
    x0, y0, x1, y1 = box
    W, H = x1 - x0, y1 - y0
    k = int(np.argmin([abs(p[1] - y1), abs(p[0] - x1), abs(p[1] - y0), abs(p[0] - x0)]))   # top, right, bottom, left
    if k == 0:
        return min(max(p[0] - x0, 0.0), W)
    if k == 1:
        return W + min(max(y1 - p[1], 0.0), H)
    if k == 2:
        return W + H + min(max(x1 - p[0], 0.0), W)
    return 2 * W + H + min(max(p[1] - y0, 0.0), H)


def _corners(ta, tb, box):
    """The box's corners passed going clockwise round its edge from position ta to tb."""
    x0, y0, x1, y1 = box
    W, H = x1 - x0, y1 - y0
    P = 2.0 * (W + H)
    span = (tb - ta) % P
    cs = [(0.0, (x0, y1)), (W, (x1, y1)), (W + H, (x1, y0)), (2 * W + H, (x0, y0))]
    out = []
    for tc, pt in sorted(cs, key=lambda c: (c[0] - ta) % P):
        if 0.0 < (tc - ta) % P < span:
            out.append(pt)
    return out


def _area(r):
    x, y = r[:, 0], r[:, 1]
    return 0.5 * float(np.dot(x, np.roll(y, -1)) - np.dot(y, np.roll(x, -1)))


def _inside(p, r):
    x, y = r[:, 0], r[:, 1]
    x2, y2 = np.roll(x, -1), np.roll(y, -1)
    c = ((y > p[1]) != (y2 > p[1])) & (p[0] < (x2 - x) * (p[1] - y) / np.where(y2 == y, 1e-12, y2 - y) + x)
    return bool(np.count_nonzero(c) % 2)


def sea_rings(lines, box_local):
    """The sea inside box_local (x0, z0, x1, z1) from coastline lines (local x / z, each N x 2 in its way's own
    direction): [(outer ring, [island rings])], rings as N x 2 arrays in local x / z (not repeated at the end)."""
    x0, z0, x1, z1 = box_local
    box = (float(x0), -float(z1), float(x1), -float(z0))           # north up: y = -z
    tol = 1e-6 * max(box[2] - box[0], box[3] - box[1], 1.0)
    pieces, closed_rings = [], []
    for c, closed in chains([np.column_stack([np.asarray(l)[:, 0], -np.asarray(l)[:, 1]]) for l in lines if len(l) >= 2]):
        ps, rs = _pieces(c, closed, box, tol)
        pieces += ps
        closed_rings += rs
    rings = []
    if pieces:
        P = 2.0 * ((box[2] - box[0]) + (box[3] - box[1]))
        t_in = [_perim(p[0], box) for p in pieces]
        t_out = [_perim(p[-1], box) for p in pieces]
        used = [False] * len(pieces)
        for s in range(len(pieces)):
            if used[s]:
                continue
            ring, k, ok = [], s, False
            for _ in range(len(pieces) + 1):
                used[k] = True
                ring.extend(map(tuple, pieces[k]))
                nxt = min(range(len(pieces)), key=lambda j: ((t_in[j] - t_out[k]) % P, j != s))
                ring.extend(_corners(t_out[k], t_in[nxt], box))
                if nxt == s:
                    ok = True
                    break
                if used[nxt]:
                    break                   # the coastline does not add up here (bad data): leave this ring out
                k = nxt
            if ok and len(ring) >= 3:
                rings.append(np.array(ring, np.float64))
    islands = []
    for r in closed_rings:
        r = r[:-1] if np.allclose(r[0], r[-1]) else r
        if len(r) < 3:
            continue
        if _area(r) > 0.0:
            islands.append(r)               # anticlockwise: land inside
        else:
            rings.append(r)                 # clockwise: sea inside, land round it
    if not rings and islands:
        rings.append(np.array([(box[0], box[3]), (box[2], box[3]), (box[2], box[1]), (box[0], box[1])], np.float64))
    out = []
    for r in rings:
        holes = [isl for isl in islands if _inside(isl[0], r)]
        out.append((r, holes))
    flip = lambda a: np.column_stack([a[:, 0], -a[:, 1]])           # back to local x / z
    return [(flip(r), [flip(h) for h in hs]) for r, hs in out]


def sea_level(lines_local, extent, raw_height, route=None):
    """The sea's surface: a low share (12%) of the elevation map along the shore inside `extent` (x0, z0, x1, z1),
    within LEVEL_RANGE, and at least ROAD_ABOVE under the lowest road within ROAD_NEAR of the shore (so the sea can't
    stand above a road beside it)."""
    pts = np.vstack([np.asarray(l, np.float64) for l in lines_local if len(l)])
    x0, z0, x1, z1 = extent
    pts = pts[(pts[:, 0] >= x0) & (pts[:, 0] <= x1) & (pts[:, 1] >= z0) & (pts[:, 1] <= z1)]
    if not len(pts):
        return LEVEL_RANGE[0]
    h = np.asarray(raw_height(pts[:, 0], pts[:, 1]), np.float64)
    level = float(np.clip(np.nanpercentile(h, 12), *LEVEL_RANGE)) if np.isfinite(h).any() else LEVEL_RANGE[0]
    if route is not None:
        from scipy.spatial import cKDTree
        d, _ = cKDTree(pts).query(np.column_stack([route.x, route.z]), distance_upper_bound=ROAD_NEAR)
        near = np.isfinite(d)
        if near.any():
            level = min(level, float(np.asarray(route.y)[near].min()) - ROAD_ABOVE)
    return round(max(level, -2.0), 2)


def _in_sea(p, seas):
    return any(_inside(p, o) and not any(_inside(p, h) for h in hs) for o, hs in seas)


def _interior(outer, inner, n=7):
    """Up to n x n grid points inside an area (its outer rings minus its inner ones)."""
    allp = np.vstack(outer)
    x0, z0 = allp.min(0)
    x1, z1 = allp.max(0)
    out = []
    for u in (np.arange(n) + 0.5) / n:
        for v in (np.arange(n) + 0.5) / n:
            p = (x0 + (x1 - x0) * u, z0 + (z1 - z0) * v)
            if any(_inside(p, r) for r in outer) and not any(_inside(p, r) for r in inner):
                out.append(p)
    return out


def _harbour(a):
    """A dock / harbour basin by its map tags: sea water whatever the elevation map says round it (Whitehaven's Queens
    Dock: the quays put its ring 5.1 m up, 4.4 m over the sea's level, beside basins that met the TIDAL_RISE test)."""
    t = getattr(a, "tags", None) or {}
    return (t.get("waterway") == "dock" or "dock" in t or t.get("harbour") == "yes" or t.get("salt") == "yes"
            or t.get("tidal") == "yes" or t.get("water") in ("harbour", "dock", "lock", "basin", "marina"))


def _river(a):
    """River / canal water by its map tags (it can carry the sea's level up from the mouth)."""
    t = getattr(a, "tags", None) or {}
    return t.get("water") in ("river", "canal", "tidal", "oxbow") or t.get("waterway") == "riverbank"


def _tidal(osm, seas, coast_local, level, raw_height, log=print):
    """Mapped water beside the sea (9 Dec 2026, Whitehaven: the outer harbour is in the map twice, as sea inside the
    coastline and as a basin of its own; the marina's basins open off it): an area lying mostly inside the sea is
    dropped (the sea is drawn there already: two surfaces would fight), and areas within TIDAL_NEAR of the coastline -
    or of water already given the sea's level - that sit no more than TIDAL_RISE above it, or are docks / harbour
    basins by their tags (`_harbour`), get the sea's level too, so the water has no steps where a harbour opens to the
    sea. Returns (dropped, levelled)."""
    from scipy.spatial import cKDTree
    from .osm import WATER
    from .water import _densify
    cands = [a for a in osm.areas if a.cls == WATER and getattr(a, "sea", None) is None and len(a.outer)]
    dropped = []
    for a in cands:
        pts = _interior(a.outer, a.inner)
        if pts and np.mean([_in_sea(p, seas) for p in pts]) > 0.5:
            dropped.append(a)
    gone = {id(a) for a in dropped}          # by identity: Area's dataclass == compares numpy arrays
    osm.areas[:] = [a for a in osm.areas if id(a) not in gone]
    cands = [a for a in cands if id(a) not in gone]
    if not cands:
        return len(dropped), 0
    rings = [np.concatenate([_densify(np.asarray(r, np.float64), 8.0) for r in a.outer]) for a in cands]
    lv = [float(np.percentile(raw_height(r[:, 0], r[:, 1]), 12)) for r in rings]
    near = [r for r in (np.asarray(l, np.float64) for l in coast_local) if len(r) >= 2]
    tree = cKDTree(np.vstack([_densify(r, 8.0) for r in near]))
    low = [lv[k] <= level + TIDAL_RISE or _harbour(a) for k, a in enumerate(cands)]
    # 1. water at the shore itself
    done = [low[k] and bool(np.isfinite(tree.query(rings[k], distance_upper_bound=TIDAL_NEAR)[0]).any())
            for k in range(len(cands))]
    # 2. on through the docks, harbour basins and tidal river water that open off it (a marina's inner basins, the
    #    Wear up from its mouth) - but not into ponds: one beside a tidal river keeps its own level
    grew = any(done)
    while grew:
        grew = False
        tree = cKDTree(np.vstack([rings[k] for k in range(len(cands)) if done[k]]))
        for k, a in enumerate(cands):
            if done[k] or not low[k] or not (_harbour(a) or _river(a)):
                continue
            if np.isfinite(tree.query(rings[k], distance_upper_bound=TIDAL_NEAR)[0]).any():
                done[k] = grew = True
    for k, a in enumerate(cands):
        if done[k]:
            a.sea = level
    return len(dropped), sum(done)


def add_sea(osm, proj, box_local, extent, raw_height, route=None, log=print):
    """build.py: the sea inside box_local from the local map's coastline, added to osm.areas as WATER areas whose
    `sea` is the water level (water.py uses it instead of guessing a lake's level). Returns how many."""
    from . import osm_local
    from .osm import WATER, Area, _polygon_area
    x0, z0, x1, z1 = box_local
    la, lo = proj.to_latlon(np.array([x0, x1]), np.array([z1, z0]))
    lines = osm_local.coastlines((float(la.min()), float(lo.min()), float(la.max()), float(lo.max())))
    if not lines:
        return 0
    loc = []
    for ll in lines:
        x, z = proj.to_local(ll[:, 0], ll[:, 1])
        loc.append(np.column_stack([x, z]))
    seas = sea_rings(loc, box_local)
    if not seas:
        log(f"  Sea: {len(lines)} coastline ways near, none crossing the world's area")
        return 0
    level = sea_level(loc, extent, raw_height, route)
    n_drop, n_tidal = _tidal(osm, seas, loc, level, raw_height, log)
    for outer, holes in seas:
        area = _polygon_area(outer) - sum(_polygon_area(h) for h in holes)
        osm.areas.append(Area(WATER, [outer], holes, area, sea=level))
    tot = sum(_polygon_area(o) for o, _h in seas) / 1e6
    log(f"  Sea: {len(seas)} area(s), {tot:.1f} km2, {sum(len(h) for _o, h in seas)} islands, water at {level:.2f} m "
        f"(from {len(lines)} coastline ways); mapped water: {n_drop} inside the sea dropped, {n_tidal} beside it "
        f"set to the sea's level")
    return len(seas)
