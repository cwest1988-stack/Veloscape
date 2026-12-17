"""Railway bridges over the route (owner, 20 Nov 2026: "can you add bridges over the road, a typical
british train bridge").

Every mapped railway line (osm.py `railways`: rail, light rail, narrow gauge, preserved and disused
lines) that crosses the route where the RAILWAY is the bridge (bridge=* or layer >= 1 on the way at the
crossing) becomes a railway bridge over the road. Level crossings and roads that bridge the railway are
left alone. Parallel tracks mapped as separate ways within MERGE_S m of each other along the road are
one bridge with several tracks. The game draws it (rail_bridges.gd): brick abutments either side of
the road, a painted steel deck across it and the line on embankments either side.

world.json `rail_bridges` [{s, x, z, y, dx, dz, tracks, name, deck}]: s = route distance of the
crossing, (x, z) the crossing point, y the road there, (dx, dz) the railway's direction (unit),
deck = the underside of the deck (y + headroom: 4.3-5.0 m, low like the Victorian ones), spans = water the line crosses on a girder span
([[a0, a1]] along the railway from the crossing).
"""
from __future__ import annotations

import math
import os

import numpy as np

CLEARANCE = 5.1      # m from the road to the underside of the deck (UK minimum for new work 5.03)
MERGE_S = 25.0       # crossings closer than this along the road are one bridge
STRIP = 18.0         # m either side of the line kept clear of scenery (embankment footprint)
STRIP_LEN = 140.0    # m along the line either side of the road


def _cross(p, q, a, b):
    """Intersection of segments p-q and a-b: (t along p-q, u along a-b) or None."""
    r = q - p
    s = b - a
    den = r[0] * s[1] - r[1] * s[0]
    if abs(den) < 1e-9:
        return None
    w = a - p
    t = (w[0] * s[1] - w[1] * s[0]) / den
    u = (w[0] * r[1] - w[1] * r[0]) / den
    if 0.0 <= t <= 1.0 and 0.0 <= u <= 1.0:
        return t, u
    return None


def _over_road(tags: dict) -> bool:
    if tags.get("tunnel") not in (None, "no"):
        return False
    if tags.get("bridge") not in (None, "no"):
        return True
    try:
        return int(str(tags.get("layer", "0")).split(";")[0]) >= 1
    except ValueError:
        return False


def _water_spans(water, b) -> list:
    """Where the line crosses water within STRIP_LEN of the road: [[a0, a1], ...] in metres along the
    railway (signed, from the crossing), each widened by 4 m for its abutments. The game spans these
    with a girder deck instead of embankment."""
    if water is None:
        return []
    from .junctions import _water_along
    a = np.arange(-STRIP_LEN, STRIP_LEN + 0.1, 2.0)
    P = np.column_stack([b["x"] + b["dx"] * a, b["z"] + b["dz"] * a])
    wet, _lvl = _water_along(water, P)
    out = []
    for k in np.flatnonzero(wet):
        ak = float(a[k])
        if abs(ak) < 6.0:
            continue                       # the road itself (a river right beside it is the road's bridge)
        if out and ak - out[-1][1] <= 6.0:
            out[-1][1] = ak
        else:
            out.append([ak, ak])
    return [[round(x0 - 4.0, 1), round(x1 + 4.0, 1)] for x0, x1 in out]


def rail_bridges(route, osm, log=print, water=None) -> list:
    rails = getattr(osm, "railways", []) or []
    if not rails:
        return []
    x = np.asarray(route.x, float)
    z = np.asarray(route.z, float)
    y = np.asarray(route.y, float)
    n = len(x)
    cd = np.r_[0.0, np.cumsum(np.hypot(np.diff(x), np.diff(z)))]
    rep = np.asarray(getattr(route, "repeat", np.zeros(n, bool)), bool)
    lo = np.column_stack([x, z]).min(0) - 50.0
    hi = np.column_stack([x, z]).max(0) + 50.0
    found = []
    for line in rails:
        pts = np.asarray(line.pts, float)
        if len(pts) < 2 or pts[:, 0].max() < lo[0] or pts[:, 0].min() > hi[0] \
                or pts[:, 1].max() < lo[1] or pts[:, 1].min() > hi[1]:
            continue
        if not _over_road(line.tags):
            continue
        for k in range(len(pts) - 1):
            a, b = pts[k], pts[k + 1]
            bx0, bx1 = min(a[0], b[0]) - 2, max(a[0], b[0]) + 2
            bz0, bz1 = min(a[1], b[1]) - 2, max(a[1], b[1]) + 2
            idx = np.nonzero((np.maximum(x[:-1], x[1:]) >= bx0) & (np.minimum(x[:-1], x[1:]) <= bx1)
                             & (np.maximum(z[:-1], z[1:]) >= bz0) & (np.minimum(z[:-1], z[1:]) <= bz1))[0]
            for i in idx:
                if rep[i] or rep[i + 1]:
                    continue
                c = _cross(np.array([x[i], z[i]]), np.array([x[i + 1], z[i + 1]]), a, b)
                if c is None:
                    continue
                t, _u = c
                d = b - a
                d = d / max(np.hypot(*d), 1e-6)
                found.append({"s": float(cd[i] + t * (cd[i + 1] - cd[i])),
                              "x": float(x[i] + t * (x[i + 1] - x[i])), "z": float(z[i] + t * (z[i + 1] - z[i])),
                              "y": float(y[i] + t * (y[i + 1] - y[i])), "dx": float(d[0]), "dz": float(d[1]),
                              "name": str(line.tags.get("name", "")), "kind": line.kind})
    found.sort(key=lambda f: f["s"])
    out = []
    for f in found:
        if out and f["s"] - out[-1]["s0"] < MERGE_S:
            g = out[-1]
            g["tracks"] += 1
            g["_ss"].append(f["s"])
            continue
        f["tracks"] = 1
        f["s0"] = f["s"]
        f["_ss"] = [f["s"]]
        out.append(f)
    res = []
    for g in out:
        s_mid = float(np.mean(g["_ss"]))
        i = int(np.clip(np.searchsorted(cd, s_mid), 1, n - 1))
        t = (s_mid - cd[i - 1]) / max(cd[i] - cd[i - 1], 1e-6)
        xm = x[i - 1] + t * (x[i] - x[i - 1])
        zm = z[i - 1] + t * (z[i] - z[i - 1])
        ym = y[i - 1] + t * (y[i] - y[i - 1])
        tracks = int(min(4, max(g["tracks"], 2 if g["kind"] == "rail" else 1)))
        # Victorian bridges are low: headroom 4.3-5.0 m by a hash of where it is, in 3-inch steps as
        # on the signs (sign shows feet and inches, rounded down, and metres)
        h = (int(abs(xm) * 13.7) ^ int(abs(zm) * 7.3)) % 1000 / 1000.0
        inches = int((4.3 + 0.7 * h) / 0.0254) // 3 * 3
        clear_m = inches * 0.0254
        res.append({"s": round(s_mid, 2), "x": round(float(xm), 2), "z": round(float(zm), 2), "y": round(float(ym), 2),
                    "dx": round(g["dx"], 4), "dz": round(g["dz"], 4), "tracks": tracks, "name": g["name"],
                    "deck": round(float(ym) + clear_m, 2), "headroom": round(clear_m, 2),
                    "headroom_ft": [inches // 12, inches % 12], "number": 10 + int(h * 89),
                    "disused": g["kind"] in ("disused", "abandoned")})
        res[-1]["spans"] = _water_spans(water, res[-1])
    if res:
        log(f"  Railway bridges over the route: {len(res)} at km " + ", ".join(f"{r['s'] / 1000:.2f}" for r in res))
    return res


def draw_signs(bridges: list, out_dir: str) -> None:
    """Sign faces for each bridge in <world>/rail/: the red-ring headroom sign (feet and inches over
    metres, as hung on low bridges) and the bridge's identification plate (white, black letters: a line
    code and number, as on the abutments). Sets b["sign"] / b["plate"] to their paths."""
    from PIL import Image, ImageDraw
    from .furniture import _fit
    d = os.path.join(out_dir, "rail")
    os.makedirs(d, exist_ok=True)
    for k, b in enumerate(bridges):
        S = 256
        img = Image.new("RGB", (S, S), (255, 255, 255))
        dr = ImageDraw.Draw(img)
        dr.ellipse((2, 2, S - 3, S - 3), fill=(196, 20, 28))
        dr.ellipse((28, 28, S - 29, S - 29), fill=(255, 255, 255))
        ft, inch = b["headroom_ft"]
        t1 = f"{ft}'{inch}\""
        t2 = f"{b['headroom']:.1f}m"
        f1 = _fit(dr, t1, 150, 76, bold=True)
        f2 = _fit(dr, t2, 110, 46, bold=True)
        dr.text((S / 2, S / 2 - 30), t1, font=f1, fill=(0, 0, 0), anchor="mm")
        dr.text((S / 2, S / 2 + 42), t2, font=f2, fill=(0, 0, 0), anchor="mm")
        img.save(os.path.join(d, f"headroom_{k}.png"))
        b["sign"] = f"rail/headroom_{k}.png"
        pl = Image.new("RGB", (256, 128), (245, 245, 240))
        dp = ImageDraw.Draw(pl)
        dp.rectangle((3, 3, 252, 124), outline=(20, 20, 20), width=5)
        code = "".join(ch for ch in (b.get("name") or "LNR").upper() if ch.isalpha())[:3].ljust(3, "X")
        fp = _fit(dp, f"{code} {b['number']}", 220, 72, bold=True)
        dp.text((128, 66), f"{code} {b['number']}", font=fp, fill=(15, 15, 15), anchor="mm")
        pl.save(os.path.join(d, f"plate_{k}.png"))
        b["plate"] = f"rail/plate_{k}.png"


def clear_circles(bridges: list) -> list:
    """Circles (x, z, r) along each railway either side of the road: no trees, hedges, walls... (or
    houses) on its embankment."""
    out = []
    for b in bridges:
        for k in range(-int(STRIP_LEN / 6), int(STRIP_LEN / 6) + 1):
            out.append((b["x"] + b["dx"] * k * 6.0, b["z"] + b["dz"] * k * 6.0, STRIP))
    return out
