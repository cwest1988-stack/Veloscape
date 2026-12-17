"""Big road and railway bridges over water near the route (owner, 10 Dec 2026: on the Coast to Coast's last
kilometres in Sunderland, the generic railway bridge over the riverside path "what bridge over the river is that meant to
be?" -> the Monkwearmouth Railway Bridge and the Wearmouth Bridge beside it, both high iron / steel arches over the Wear
gorge, ~27 m up). World.json "river_bridges"; drawn by game_hd2d scripts/hd_river_bridges.gd.

What counts: a mapped railway, or a road of class tertiary or above, tagged bridge, within REACH of the route, whose
deck crosses at least MIN_WET m of mapped water. The map's pieces of one bridge are joined into one line; the two tracks
of a railway (two ways a few metres apart) become one deck; footways / cycleways along a road bridge widen it. The deck
runs straight (in height) between the ground at its two ends; the longest stretch over water gets an arch (map
bridge:structure, else an arch when it is long and high enough, else girders); stone piers hold up the rest wherever
the deck is well above the ground, never on the route or in the water. A railway bridge over the route that is part of
such a bridge is dropped from rail.py's list (its deck is the big bridge's, not a 5 m girder over the path).
"""
from __future__ import annotations

import math

import numpy as np
from scipy.spatial import cKDTree

from .gpx import SPACING

REACH = 400.0            # m from the route
MIN_WET = 40.0           # m of water under the deck
JOIN = 3.0               # m: pieces whose ends meet within this are one bridge
PAIR = 16.0              # m: a parallel way this close (both ends) is the same bridge (second track, footway)
STEP = 4.0               # m between the deck points written out
ROAD_KINDS = {"motorway", "trunk", "primary", "secondary", "tertiary", "motorway_link", "trunk_link", "primary_link",
              "secondary_link", "unclassified", "residential"}
SIDE_KINDS = {"footway", "cycleway", "path", "pedestrian"}
ARCH_SPAN = 60.0         # m of water and ...
ARCH_HEIGHT = 10.0       # ... m of deck above it make an arch when the map does not say
PIER_EVERY = 22.0        # m between piers over land
PIER_MIN_H = 2.5         # m of deck above the ground before a pier is needed
ROUTE_CLEAR = 3.5        # m beyond the route's edge kept clear of piers
END_LOOK = (3.0, 10.0, 20.0)   # m beyond each end: the deck meets the highest ground there (the map's bridge ends often
                               # stop at the top of the river bank, below the road on the gorge's rim: Wearmouth Bridge)
HEADROOM = 5.5          # m: the least clear height over the route where a bridge passes over it (owner, 10 Dec 2026,
                         # the Northern Spire 3.4 m over the riverside path: "bridge is way to low compared to path")
DECK_DEPTH = {"box": 3.0, "viaduct": 3.6, "cable-stayed": 2.4}   # m under the deck top (game hd_river_bridges._deck_t)
FOOT_W = 4.5             # m, a footbridge's deck unless known
# Landmark bridges the map does not describe well (owner, 10 Dec 2026: "yeah get them made", the Wear bridges):
# structure, and for cable-stayed bridges which bank ("north" / "south") the pylon stands on. Map tags win otherwise.
LANDMARKS = {
    "Northern Spire": {"structure": "cable-stayed", "pylon": "south", "width": 22.0},   # leaning white A-frame spire
    "Queen Alexandra Bridge": {"structure": "truss"},       # double-deck steel truss (1909)
    "Hylton Viaduct": {"structure": "viaduct"},             # concrete box girder on tall piers (A19)
    "Keel Crossing": {"structure": "box", "width": 10.0},   # high steel box-girder footbridge (2025)
}


def _tags_bridge(t):
    b = t.get("bridge")
    return b is not None and b not in ("no", "abandoned") and t.get("tunnel") in (None, "no")


def _chains(lines):
    """Join map pieces whose ends meet (same category and name) into polylines."""
    segs = [np.asarray(ln.pts, float) for ln in lines]
    used = [False] * len(segs)
    out = []
    for k in range(len(segs)):
        if used[k]:
            continue
        used[k] = True
        chain = segs[k].copy()
        grown = True
        while grown:
            grown = False
            for m in range(len(segs)):
                if used[m]:
                    continue
                s = segs[m]
                for a_end, b_rev in ((chain[-1], False), (chain[0], True)):
                    for s_end, s_rev in ((s[0], False), (s[-1], True)):
                        if np.hypot(*(a_end - s_end)) <= JOIN:
                            piece = s[::-1] if s_rev else s
                            if not b_rev:
                                chain = np.vstack([chain, piece[1:]])
                            else:
                                chain = np.vstack([piece[::-1][:-1], chain])
                            used[m] = True
                            grown = True
                            break
                    if grown:
                        break
                if grown:
                    break
        out.append({"pts": chain, "tags": lines[k].tags})
    return out


def _resample(P, step):
    d = np.r_[0.0, np.cumsum(np.hypot(*np.diff(P, axis=0).T))]
    if d[-1] < step:
        return P, d
    s = np.linspace(0.0, d[-1], max(2, int(round(d[-1] / step)) + 1))
    return np.column_stack([np.interp(s, d, P[:, 0]), np.interp(s, d, P[:, 1])]), s


def _near(a, b, tol):
    """Is chain b alongside chain a (every one of b's points within tol of a, and a's ends near b)?"""
    ta = cKDTree(a)
    db, _ = ta.query(b)
    da, _ = cKDTree(b).query(a[[0, -1]])
    return float(db.max()) <= tol and float(da.max()) <= tol * 1.5


def find(osm, water, route, route_tree, raw, log=print):
    """(river bridges for world.json, route distances of rail.py bridges that belong to one)."""
    from .junctions import _water_along
    rx, rz = np.asarray(route.x, float), np.asarray(route.z, float)
    hw = np.asarray(route.half_width, float)
    cand = {"rail": [], "road": [], "side": []}
    for ln in list(getattr(osm, "railways", []) or []) + list(getattr(osm, "highways", []) or []):
        t = ln.tags or {}
        if not _tags_bridge(t) or len(ln.pts) < 2:
            continue
        P = np.asarray(ln.pts, float)
        d, _ = route_tree.query(P)
        if float(d.min()) > REACH:
            continue
        if "railway" in t and t.get("railway") in ("rail", "light_rail", "narrow_gauge", "preserved", "disused"):
            cand["rail"].append(ln)
        elif t.get("highway") in ROAD_KINDS:
            cand["road"].append(ln)
        elif t.get("highway") in SIDE_KINDS:
            cand["side"].append(ln)
    groups = {}
    cand["foot"] = [ln for ln in cand["side"] if ln.tags.get("name")]   # named footbridges (Keel Crossing)
    for cat in ("rail", "road", "foot"):
        for ln in cand[cat]:
            key = (cat, ln.tags.get("name") or ln.tags.get("ref") or "")
            groups.setdefault(key, []).append(ln)
    chains = []
    for (cat, name), lines in groups.items():
        for ch in _chains(lines):
            ch["cat"], ch["name"] = cat, name
            chains.append(ch)
    # Parallel ways of one bridge: keep the longest, count the others (tracks / carriageways).
    chains.sort(key=lambda c: (c["cat"] == "foot", -float(np.hypot(*np.diff(c["pts"], axis=0).T).sum())))
    kept = []
    for ch in chains:
        ch["ways"] = 1
        P, _ = _resample(ch["pts"], 2.0)
        if ch["cat"] == "foot" and any(_near(k["P"], P, PAIR) or (k["name"] and k["name"] == ch["name"])
                                       for k in kept if k["cat"] != "foot"):
            continue    # a named footway along a road / railway bridge is its pavement
        twin = next((k for k in kept if k["cat"] == ch["cat"] and _near(k["P"], P, PAIR)), None)
        if twin is not None:
            twin["ways"] += 1
            twin["shift"].append(P)
            continue
        ch["P"] = P
        ch["shift"] = []
        kept.append(ch)
    sides = [_resample(np.asarray(ln.pts, float), 2.0)[0] for ln in cand["side"]]
    out, rail_s = [], []
    for ch in kept:
        P = ch["P"]
        if ch["shift"]:     # centre line between the twins (e.g. the two tracks)
            tw = cKDTree(np.vstack(ch["shift"]))
            _, j = tw.query(P)
            P = 0.5 * (P + np.vstack(ch["shift"])[j])
        P, s = _resample(P, 2.0)
        L = float(s[-1])
        # The route riding ON this bridge: not ours to draw (the road's own bridge does).
        dr, _ = route_tree.query(P)
        if (dr < 4.0).sum() * 2.0 > 20.0:
            continue
        wet, lvl = _water_along(water, P)
        runs, a = [], None
        for i, w in enumerate(np.r_[wet, False]):
            if w and a is None:
                a = i
            elif not w and a is not None:
                runs.append((a, i - 1))
                a = None
        if not runs:
            continue
        a, b = max(runs, key=lambda r: r[1] - r[0])
        if (s[b] - s[a]) < MIN_WET:
            continue
        water_y = float(np.max(lvl[a:b + 1]))
        t = ch["tags"]
        if ch["cat"] == "rail":
            tracks = max(ch["ways"], 1)
            width = 4.6 + 4.0 * (tracks - 1)
            kind = "rail"
        elif ch["cat"] == "foot":
            width = FOOT_W
            kind = "foot"
        else:
            lanes = int(float(t.get("lanes", "2").split(";")[0])) if str(t.get("lanes", "2")).split(";")[0].replace(".", "").isdigit() else 2
            width = max(7.0, 3.2 * lanes)
            n_side = sum(1 for Q in sides if _near(P, Q, PAIR))
            width += 2.6 * min(n_side, 2)
            kind = "road"
        # Deck heights: straight between the ground just beyond each end.
        def ground_at(i, out_dir):
            q = P[i][None, :] + out_dir[None, :] * np.asarray(END_LOOK)[:, None]
            return float(np.max(raw(q[:, 0], q[:, 1])))
        d0 = (P[0] - P[1]) / max(np.hypot(*(P[0] - P[1])), 1e-6)
        d1 = (P[-1] - P[-2]) / max(np.hypot(*(P[-1] - P[-2])), 1e-6)
        y0, y1 = ground_at(0, d0), ground_at(-1, d1)
        deck = y0 + (y1 - y0) * (s / max(L, 1e-6))
        deck = np.maximum(deck, water_y + 4.0)
        gy = np.asarray(raw(P[:, 0], P[:, 1]), float)
        span = float(s[b] - s[a])
        lm = LANDMARKS.get(ch["name"] or t.get("name") or "", {})
        width = float(lm.get("width", width))
        structure = lm.get("structure") or t.get("bridge:structure")
        if structure is None:
            # Untagged: a long, high railway span is most likely a Victorian iron arch (Monkwearmouth); roads girders
            # (Hylton Viaduct, Queen Alexandra Bridge are girders / trusses, untagged in the map).
            high = float(deck[a:b + 1].min()) - water_y >= ARCH_HEIGHT
            structure = "arch" if kind == "rail" and span >= ARCH_SPAN and high else "girder"
        elif structure not in ("arch", "girder", "truss", "cable-stayed", "viaduct", "box"):
            structure = "girder"
        # Headroom over the route: where the route passes under, lift the deck there and ramp straight back to the
        # ground at both ends (approach ramps), never lower than before.
        dr_all, ri_all = route_tree.query(P)
        under = np.flatnonzero(dr_all < 6.0)
        if len(under):
            ry = np.asarray(route.y, float)[np.clip(ri_all[under], 0, len(route.y) - 1)]
            need = ry + HEADROOM + DECK_DEPTH.get(structure, 1.4) - deck[under]
            j = int(np.argmax(need))
            if need[j] > 0:
                k = int(under[j])
                top = float(deck[k] + need[j])
                sk = float(s[k])
                ramp = np.where(s <= sk, deck[0] + (top - deck[0]) * s / max(sk, 1e-6),
                                deck[-1] + (top - deck[-1]) * (L - s) / max(L - sk, 1e-6))
                deck = np.maximum(deck, ramp)
        # The arch springs a little beyond the water, on the banks.
        sa, sb = max(0.0, float(s[a]) - 6.0), min(L, float(s[b]) + 6.0)
        # Cable-stayed: the pylon at one end of the span (the named bank; -z is north), else the higher bank.
        pylon_s = None
        if structure == "cable-stayed":
            ia, ib = int(round(sa / 2.0)), min(int(round(sb / 2.0)), len(P) - 1)
            bank = lm.get("pylon")
            if bank in ("north", "south"):
                south_b = P[ib, 1] > P[ia, 1]
                at_b = south_b if bank == "south" else not south_b
            else:
                at_b = gy[ib] > gy[ia]
            pylon_s = sb if at_b else sa
        # Piers over land.
        piers = []
        rtree_d, ri = route_tree.query(P)
        k = PIER_EVERY
        while k < L - 4.0:
            if sa - 2.0 < k < sb + 2.0:
                k = sb + PIER_EVERY / 2 if k < sb else k + PIER_EVERY
                continue
            i = int(round(k / 2.0))
            i = min(i, len(P) - 1)
            dy = float(deck[i] - gy[i])
            near_route = rtree_d[i] < hw[min(int(ri[i]), len(hw) - 1)] + ROUTE_CLEAR + 1.5   # (pier 3 m thick)
            if dy > PIER_MIN_H and not wet[i] and not near_route:
                piers.append([round(float(P[i, 0]), 2), round(float(P[i, 1]), 2), round(float(gy[i]), 2)])
            k += PIER_EVERY
        name = ch["name"] or t.get("bridge:name") or ""
        q = np.arange(0, len(P), max(1, int(STEP / 2.0)))
        if q[-1] != len(P) - 1:
            q = np.r_[q, len(P) - 1]
        out.append({"name": name, "kind": kind, "structure": structure, "width": round(width, 2),
                    "water_y": round(water_y, 2), "length": round(L, 1),
                    "pts": [[round(float(P[i, 0]), 2), round(float(P[i, 1]), 2), round(float(deck[i]), 2)] for i in q],
                    "arch": [round(sa, 1), round(sb, 1)], "piers": piers,
                    **({"pylon_s": round(pylon_s, 1)} if pylon_s is not None else {})})
        log(f"  River bridge: {name or kind} ({kind}, {structure}), {L:.0f} m long, {width:.1f} m wide, "
            f"{span:.0f} m over water, deck {float(deck.min()):.0f}-{float(deck.max()):.0f} m (water {water_y:.1f}), "
            f"{len(piers)} piers")
        if kind == "rail":
            # route distances where this railway passes over the route (rail.py's bridges there are this one)
            for i in np.flatnonzero(dr < 12.0):
                j = int(ri[i])
                rail_s.append(float(j) * SPACING)
    return out, rail_s


def drop_covered(rail_br, rail_s, tol=25.0):
    """rail.py's bridges over the route that a river bridge already draws."""
    if not rail_s:
        return rail_br
    keep = [b for b in rail_br if min(abs(float(b["s"]) - s) for s in rail_s) > tol]
    return keep
