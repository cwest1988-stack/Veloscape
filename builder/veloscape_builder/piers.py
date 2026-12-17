"""Piers and lighthouses from the map (owner, 10 Dec 2026: "Add sandy beach and pier", for the Coast to Coast's finish
at Roker, Sunderland: Roker Pier, ~720 m of granite with its red-and-white lighthouse at the end).

The map has no pier outline there: Roker Pier is a footway (way 34076958) along the top of a thin finger of land that
the coastline wraps round, and the lighthouse is a building tagged man_made=lighthouse at its tip. So a pier is found as
a path or road that runs for at least PIER_MIN along land with the sea close on BOTH sides (within PIER_SIDE), measured
on a 2 m map of the sea: its centre line is moved to the middle of the land finger, its width is the finger's width, and
it is carried on to the finger's tip. A lighthouse building within LIGHT_NEAR of a pier's tip stands on it; others near
the route are kept on their own.

world.json "piers": [{pts: [[x, z, deck_y], ...], width, level, lighthouse?: {x, z, r, name}}] and "lighthouses"
(those on no pier, same keys), drawn by game_hd2d scripts/hd_pier.gd. Both lists are present only in worlds with the
sea (empty when there is nothing)."""
from __future__ import annotations

import numpy as np
from PIL import Image, ImageDraw

RES = 2.0             # the sea map's cell, m
PIER_MIN = 60.0       # shortest stretch of path on a finger of land that counts as a pier, m
PIER_SIDE = 12.0      # the sea within this on both sides of the path, m
PIER_DECK = 5.5       # the deck above the sea's level, m
ROOT_EASE = 30.0      # the deck rises from the ground at the root to its height over this, m
LIGHT_NEAR = 30.0     # a lighthouse this near a pier's tip stands on it, m
REACH = 2000.0        # piers / lighthouses within this of the route are kept, m
PATH_KINDS = {"footway", "path", "pedestrian", "service", "track", "cycleway", "steps", "living_street", "bridleway"}


def _densify(p, step):
    out = [p[0]]
    for a, b in zip(p[:-1], p[1:]):
        n = max(1, int(np.ceil(np.hypot(*(b - a)) / step)))
        for k in range(1, n + 1):
            out.append(a + (b - a) * k / n)
    return np.array(out)


def _merge(raw):
    """Join pier centre lines (each N x 2, 2 m apart) that are one pier: a chain whose points all lie within its width of
    another is dropped; one with a run beyond another's end is joined on there."""
    from scipy.spatial import cKDTree
    chains = [(np.asarray(c, np.float64), w) for c, w in raw]
    changed = True
    while changed and len(chains) > 1:
        changed = False
        for i in range(len(chains)):
            for j in range(len(chains)):
                if i == j:
                    continue
                a, wa = chains[i]
                b, wb = chains[j]
                tol = 0.5 * max(wa, wb) + 2.0
                d, _ = cKDTree(a).query(b)
                out = d > tol
                if not out.any():
                    chains.pop(j)
                    changed = True
                    break
                if out.all():
                    continue
                # the part of b beyond a, joined to whichever end of a it starts next to
                idx = np.flatnonzero(out)
                runs = np.split(idx, np.flatnonzero(np.diff(idx) > 1) + 1)
                run = max(runs, key=len)
                extra = b[run]
                best = None
                for ea, aend in ((0, a[0]), (1, a[-1])):
                    for eb, bend in ((0, extra[0]), (1, extra[-1])):
                        g = float(np.hypot(*(aend - bend)))
                        if g <= 25.0 and (best is None or g < best[0]):
                            best = (g, ea, eb)
                if best is None:
                    continue
                _g, ea, eb = best
                if eb == 1:
                    extra = extra[::-1]                 # extra[0] is now next to a's joining end
                joined = np.vstack([extra[::-1], a]) if ea == 0 else np.vstack([a, extra])
                chains[i] = (joined, max(wa, wb))
                chains.pop(j)
                changed = True
                break
            if changed:
                break
    return chains


def find(osm, water, route_tree, raw_height, log=print):
    """(piers, lighthouses) for world.json, or ([], []) without the sea."""
    if not getattr(water, "has_sea", False):
        return [], []
    level = float(water.sea_level)
    seas = [lk for lk in water.lakes if lk["sea"]]
    near = []
    for h in osm.highways:
        if h.kind in PATH_KINDS or h.tags.get("man_made") in ("pier", "breakwater"):
            p = np.asarray(h.pts, np.float64)
            if len(p) >= 2 and np.isfinite(route_tree.query(p, distance_upper_bound=REACH)[0]).any():
                near.append(p)
    lights = []
    for b in osm.buildings:
        if b.tags.get("man_made") == "lighthouse" or b.tags.get("building") == "lighthouse":
            q = np.asarray(b.pts, np.float64)
            c = q.mean(0)
            if np.isfinite(route_tree.query(c, distance_upper_bound=REACH)[0]):
                r = float(np.clip(np.mean(np.hypot(*(q - c).T)), 2.0, 8.0))
                lights.append({"x": round(float(c[0]), 2), "z": round(float(c[1]), 2), "r": round(r, 2),
                               "name": b.tags.get("name", "")})
    if not near:
        return [], lights
    allp = np.vstack(near)
    x0, z0 = allp.min(0) - 60.0
    x1, z1 = allp.max(0) + 60.0
    nx, nz = int((x1 - x0) / RES) + 1, int((z1 - z0) / RES) + 1
    img = Image.new("L", (nx, nz), 0)
    d = ImageDraw.Draw(img)

    def px(r):
        return [((q[0] - x0) / RES + 0.5, (q[1] - z0) / RES + 0.5) for q in r]

    for lk in seas:
        for r in lk["outer"]:
            d.polygon(px(r), fill=255)
        for r in lk["inner"]:
            d.polygon(px(r), fill=0)
    sea = np.asarray(img) > 0

    def wet(x, z):
        i = np.clip(np.floor((x - x0) / RES).astype(int), 0, nx - 1)
        j = np.clip(np.floor((z - z0) / RES).astype(int), 0, nz - 1)
        return sea[j, i]

    offs = np.arange(1.0, PIER_SIDE + 3.01, 1.0)

    def sides(p, nrm):
        """Distance to the sea to the left and right of each point (inf: none within PIER_SIDE + 3)."""
        out = []
        for sgn in (1.0, -1.0):
            hit = wet(p[:, 0, None] + sgn * nrm[:, 0, None] * offs, p[:, 1, None] + sgn * nrm[:, 1, None] * offs)
            first = np.where(hit.any(1), offs[np.argmax(hit, 1)], np.inf)
            out.append(first)
        return out

    raw = []
    for p0 in near:
        p = _densify(p0, 2.0)
        tng = np.gradient(p, axis=0)
        tng /= np.maximum(np.linalg.norm(tng, axis=1, keepdims=True), 1e-9)
        nrm = np.column_stack([-tng[:, 1], tng[:, 0]])
        dl, dr = sides(p, nrm)
        on = ~wet(p[:, 0], p[:, 1]) & (dl <= PIER_SIDE) & (dr <= PIER_SIDE)
        edges = np.flatnonzero(np.diff(np.r_[0, on.astype(np.int8), 0]))
        for a, b in zip(edges[::2], edges[1::2]):
            if (b - a) * 2.0 < PIER_MIN:
                continue
            c = p[a:b] + nrm[a:b] * ((dl[a:b] - dr[a:b]) * 0.5)[:, None]
            width = float(np.clip(np.median(dl[a:b] + dr[a:b]), 4.0, 16.0))
            # on to the finger's tip
            t = tng[b - 1]
            tip = []
            q = c[-1].copy()
            for _k in range(40):
                q = q + t * 2.0
                l2, r2 = sides(q[None], np.array([[-t[1], t[0]]]))
                if wet(q[None, 0], q[None, 1])[0] or l2[0] > PIER_SIDE or r2[0] > PIER_SIDE:
                    break
                tip.append(q.copy())
            if tip:
                c = np.vstack([c, tip[:-1]]) if len(tip) > 1 else c
            raw.append((c, width))
    # One pier mapped as several paths (Sunderland's New South Pier: four pieces, two overlapping): a chain lying along
    # another is dropped, one carrying on past its end is joined on.
    chains = _merge(raw)
    piers = []
    for c, width in chains:
        # which end is the root: the end with more land round it
        ring = np.linspace(0, 6.28, 16)
        land = [float((~wet(e[0] + np.cos(ring) * 25, e[1] + np.sin(ring) * 25)).mean()) for e in (c[0], c[-1])]
        if land[1] > land[0]:
            c = c[::-1]
        on_land = max(land) >= 0.3
        k = np.ones(5) / 5.0                      # smoothed, ends kept
        cs = c.copy()
        if len(c) > 8:
            for ax in (0, 1):
                cs[:, ax] = np.convolve(np.r_[[c[0, ax]] * 2, c[:, ax], [c[-1, ax]] * 2], k, mode="valid")
        cs = cs[::2] if len(cs) > 6 else cs        # every ~4 m
        along = np.r_[0.0, np.cumsum(np.hypot(*np.diff(cs, axis=0).T))]
        deck = level + PIER_DECK
        if on_land:
            # the deck rises from the ground at the root (the promenade) to its height
            g0 = float(np.asarray(raw_height(cs[:1, 0], cs[:1, 1]))[0])
            root = min(max(g0, level + 1.5), deck)
            e = np.clip(along / ROOT_EASE, 0.0, 1.0)
            y = root + (deck - root) * (e * e * (3 - 2 * e))
        else:
            y = np.full(len(cs), deck)
        pier = {"pts": [[round(float(x), 2), round(float(z), 2), round(float(yy), 2)] for (x, z), yy in zip(cs, y)],
                "width": round(width, 2), "level": round(level, 2), "length": round(float(along[-1]), 1)}
        for li in list(lights):
            if np.hypot(li["x"] - cs[-1, 0], li["z"] - cs[-1, 1]) <= LIGHT_NEAR + li["r"]:
                pier["lighthouse"] = li
                lights.remove(li)
                break
        piers.append(pier)
    for pr in piers:
        log(f"  Pier: {pr['length']:.0f} m long, {pr['width']:.1f} m wide, deck {pr['pts'][-1][2]:.1f} m"
            + (f", lighthouse '{pr['lighthouse']['name']}'" if "lighthouse" in pr else ""))
    if lights:
        log(f"  Lighthouses on land: {len(lights)}")
    return piers, lights
