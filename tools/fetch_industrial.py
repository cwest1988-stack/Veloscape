"""Industrial land for the HD-2D game (owner, 6 Dec 2026: "does the map know when its industrial/warehouse land? could it
add warehouse/factories?" ... "Industrial land only").

Writes worlds/<slug>/industrial.json for worlds that are already built (like fetch_satellite.py: no rebuild):
  {"areas": [[[x, z], ...], ...],          landuse=industrial outlines (outer rings) within REACH of the route
   "buildings": [{"pts": [[x, z], ...], "kind": building tag, "levels": n or 0, "height": m or 0}, ...]}
                                           the map's building outlines inside those areas, within BREACH of the route
World coordinates as the builder's (+X east, -Z north, origin = world.json origin). Reads the local Geofabrik index
(builder osm_local, downloads a region only if it is not cached yet). Building names are not kept (no real brands).

  .venv\\Scripts\\python.exe -I tools\\fetch_industrial.py demo-loop new-file-1 ...   (no slugs = every world)
"""
import json
import os
import struct
import sys
import zlib

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "builder"))
from veloscape_builder import osm_local            # noqa: E402
from veloscape_builder.gpx import Projection       # noqa: E402

REACH = 250.0        # m: areas with any corner / edge point this close to the route
BREACH = 260.0       # m: buildings with a corner this close (the map's industrial land on the routes lies 80-240 m back)
LANDUSE = {"industrial"}


def route_xz(wdir):
    raw = open(os.path.join(wdir, "route.zf32"), "rb").read()
    r = np.frombuffer(zlib.decompress(raw[4:]), np.float32).reshape(-1, 8)
    return r[:, [0, 2]].astype(np.float64)


def _in_ring(px, pz, ring):
    x0, z0 = ring[:, 0], ring[:, 1]
    x1, z1 = np.roll(x0, -1), np.roll(z0, -1)
    c = ((z0 > pz) != (z1 > pz)) & (px < (x1 - x0) * (pz - z0) / (z1 - z0 + 1e-12) + x0)
    return bool(np.count_nonzero(c) % 2)


def _densify(ring, step=10.0):
    out = []
    for a, b in zip(ring, np.roll(ring, -1, axis=0)):
        n = max(1, int(np.hypot(*(b - a)) / step))
        for k in range(n):
            out.append(a + (b - a) * k / n)
    return np.array(out)


def fetch(slug, log=print):
    from scipy.spatial import cKDTree
    wdir = os.path.join(ROOT, "worlds", slug)
    w = json.load(open(os.path.join(wdir, "world.json")))
    pj = Projection(w["origin"]["lat"], w["origin"]["lon"])
    P = route_xz(wdir)
    tree = cKDTree(P)
    la, lo = pj.to_latlon(P[:, 0], P[:, 1])
    bb = (float(la.min()) - 0.004, float(lo.min()) - 0.006, float(la.max()) + 0.004, float(lo.max()) + 0.006)
    if not osm_local.activate(bb, log=lambda *a: None):
        log(f"{slug}: no local map for this area: skipped")
        return None
    lc = osm_local.answer("lc", bb) or {"elements": []}
    dt = osm_local.answer("dt", bb) or {"elements": []}
    areas = []
    for el in lc["elements"]:
        if el["tags"].get("landuse") not in LANDUSE:
            continue
        rings = [el["_ll"]] if el["type"] == "way" else [m["_ll"] for m in el.get("members", []) if m.get("role") != "inner"]
        for g in rings:
            if g is None or len(g) < 4:
                continue
            x, z = pj.to_local(g[:, 0], g[:, 1])
            ring = np.c_[x, z]
            if np.allclose(ring[0], ring[-1]):
                ring = ring[:-1]
            if len(ring) < 3:
                continue
            d, _ = tree.query(_densify(ring))
            inside_any = any(_in_ring(px, pz, ring) for px, pz in P[::25])
            if d.min() < REACH or inside_any:
                areas.append(ring)
    buildings = []
    for el in dt["elements"]:
        t = el["tags"]
        if "building" not in t or el.get("_ll") is None or len(el["_ll"]) < 4:
            continue
        x, z = pj.to_local(el["_ll"][:, 0], el["_ll"][:, 1])
        ring = np.c_[x, z]
        if np.allclose(ring[0], ring[-1]):
            ring = ring[:-1]
        if len(ring) < 3:
            continue
        c = ring.mean(0)
        if not any(_in_ring(c[0], c[1], a) for a in areas):
            continue
        if tree.query(ring)[0].min() > BREACH:
            continue

        def num(v):
            try:
                return float(str(v).split(";")[0].replace("m", "").strip())
            except ValueError:
                return 0.0
        buildings.append({"pts": [[round(float(a), 2), round(float(b), 2)] for a, b in ring], "kind": t.get("building", "yes"),
                          "levels": num(t.get("building:levels", 0)), "height": num(t.get("height", 0))})
    out = {"source": "OpenStreetMap landuse=industrial (ODbL)", "areas": [[[round(float(a), 2), round(float(b), 2)] for a, b in r] for r in areas],
           "buildings": buildings}
    with open(os.path.join(wdir, "industrial.json"), "w") as f:
        json.dump(out, f)
    log(f"{slug}: {len(areas)} industrial areas, {len(buildings)} buildings in them")
    return out


if __name__ == "__main__":
    slugs = sys.argv[1:] or sorted(d for d in os.listdir(os.path.join(ROOT, "worlds"))
                                   if os.path.exists(os.path.join(ROOT, "worlds", d, "world.json")))
    for s in slugs:
        try:
            fetch(s)
        except Exception as e:          # one world's trouble shouldn't stop the rest
            print(f"{s}: failed: {e}")
