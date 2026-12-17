#!/usr/bin/env python3
"""GPX files for the UK top-100 climbs (owner, 20 Nov 2026), routed along OpenStreetMap roads.

    .venv\\Scripts\\python.exe tools\\make_climb_gpx.py [--climbs climbs/uk_top100.json] [--only id,id]
                                                     [--out climbs/gpx] [--update]

For each climb in the list (start, via points, summit as [lat, lon]):
  - the roads round it come from the local map (builder osm_local: the county's Geofabrik file, downloaded
    and indexed once) - paved public road classes only, no tracks, paths or steps;
  - a shortest route over that road network from the start through each via point to the summit
    (scipy Dijkstra; road classes weighted so the climb keeps to the proper road), then ~EXTRA m more
    over the top, carrying straight on, so the world's road continues past the summit;
  - heights from the DEM (AWS Terrain Tiles, as the builder) every ~5 m;
  - written as climbs/gpx/<region>/<nnn>_<slug>.gpx (track name = the climb's name).
Checks per climb: length and height gain within TOL of the list's expected figures, no descent of more
than 15 m inside the climb, every point snapped within SNAP m of a road. A report line per climb; with
--update the list gets "gpx", "length_m", "gain_m", "avg_pct", "max_pct" (over 100 m) and "summit"
(the summit point on the road).
"""
import argparse
import json
import math
import os
import re
import sys

import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import dijkstra

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "builder"))
from veloscape_builder import osm_local  # noqa: E402
from veloscape_builder.dem import fetch_dem  # noqa: E402
from veloscape_builder.gpx import Projection  # noqa: E402
from veloscape_builder.osm import fetch_osm  # noqa: E402

ROADS = {"motorway": 3.0, "trunk": 1.4, "primary": 1.0, "secondary": 1.0, "tertiary": 1.0, "unclassified": 1.0,
         "residential": 1.1, "living_street": 1.3, "road": 1.2, "service": 2.5,
         "trunk_link": 1.5, "primary_link": 1.3, "secondary_link": 1.3, "tertiary_link": 1.3}
EXTRA = 300.0     # m past the summit
SNAP = 400.0      # m: a point further than this from any road is an error (over SNAP_WARN: checked)
SNAP_WARN = 80.0
TOL = 0.35        # length / gain within 35% of the expected figures
PAD = 0.02        # deg round the climb's points for the road network


def slugify(s):
    return re.sub(r"[^a-z0-9]+", "_", s.lower()).strip("_")


def region_dir(r):
    return slugify(r.replace("&", "and"))


def road_graph(lines):
    """Nodes = road points (shared at junctions), edges along each way, weighted by road class."""
    key_of, xy = {}, []
    rows, cols, w = [], [], []

    def node(p):
        k = (int(round(p[0] * 10)), int(round(p[1] * 10)))
        i = key_of.get(k)
        if i is None:
            i = key_of[k] = len(xy)
            xy.append((float(p[0]), float(p[1])))
        return i

    for ln in lines:
        mult = ROADS.get(ln.kind)
        if mult is None or ln.tags.get("area") == "yes":
            continue
        oneway = ln.tags.get("oneway") in ("yes", "1", "true")
        pts = np.asarray(ln.pts, float)
        ids = [node(p) for p in pts]
        for a, b, pa, pb in zip(ids[:-1], ids[1:], pts[:-1], pts[1:]):
            d = float(np.hypot(*(pb - pa))) * mult
            if a == b:
                continue
            rows.append(a)
            cols.append(b)
            w.append(d)
            if not oneway:
                rows.append(b)
                cols.append(a)
                w.append(d)
    n = len(xy)
    g = coo_matrix((w, (rows, cols)), shape=(n, n)).tocsr()
    return g, np.array(xy)


def path_between(g, xy, a, b):
    dist, pred = dijkstra(g, indices=a, return_predecessors=True)
    if not np.isfinite(dist[b]):
        return None
    out = [b]
    while out[-1] != a:
        out.append(int(pred[out[-1]]))
    return out[::-1]


def carry_on(g, xy, path, length):
    """Continue from the path's last node along the road that turns least, for `length` metres."""
    out = list(path)
    run = 0.0
    while run < length and len(out) >= 2:
        cur, prev = out[-1], out[-2]
        h = xy[cur] - xy[prev]
        best, best_cos = None, -2.0
        row = g.getrow(cur)
        for nb in row.indices:
            if nb in out[-30:]:
                continue
            v = xy[nb] - xy[cur]
            c = float(np.dot(h, v) / (np.linalg.norm(h) * np.linalg.norm(v) + 1e-9))
            if c > best_cos:
                best, best_cos = int(nb), c
        if best is None or best_cos < -0.2:
            break
        run += float(np.hypot(*(xy[best] - xy[cur])))
        out.append(best)
    return out


def densify(x, z, step=5.0):
    d = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(x), np.diff(z)))])
    s = np.arange(0.0, d[-1], step)
    if d[-1] - s[-1] > 0.5:
        s = np.append(s, d[-1])
    return np.interp(s, d, x), np.interp(s, d, z), s


def write_gpx(path, name, lat, lon, ele):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write('<?xml version="1.0" encoding="UTF-8"?>\n<gpx version="1.1" creator="Veloscape make_climb_gpx" '
                'xmlns="http://www.topografix.com/GPX/1/1">\n')
        f.write(f"<metadata><name>{name}</name><desc>Routed on OpenStreetMap roads (c) OpenStreetMap contributors, ODbL</desc></metadata>\n")
        f.write(f"<trk><name>{name}</name><trkseg>\n")
        for a, o, e in zip(lat, lon, ele):
            f.write(f'<trkpt lat="{a:.7f}" lon="{o:.7f}"><ele>{e:.1f}</ele></trkpt>\n')
        f.write("</trkseg></trk>\n</gpx>\n")


def make_one(c, out_root, log):
    pts = [c["start"]] + list(c.get("via") or []) + [c["summit"]]
    lats = [p[0] for p in pts]
    lons = [p[1] for p in pts]
    bbox = (min(lats) - PAD, min(lons) - PAD * 1.6, max(lats) + PAD, max(lons) + PAD * 1.6)
    proj = Projection((bbox[0] + bbox[2]) / 2, (bbox[1] + bbox[3]) / 2)
    osm_local.activate(bbox, log=lambda *_: None)
    osm = fetch_osm(proj, bbox, [bbox], log=lambda *_: None)
    if not osm.available or not osm.highways:
        return None, "no map data"
    g, xy = road_graph(osm.highways)
    if len(xy) < 2:
        return None, "no roads"
    from scipy.spatial import cKDTree
    tree = cKDTree(xy)
    ids, far, notes = [], [], []
    for p in pts:
        x, z = proj.to_local(np.array([p[0]]), np.array([p[1]]))
        d, i = tree.query([float(x[0]), float(z[0])])
        if d > SNAP:
            return None, f"point {p} is {d:.0f} m from any road"
        if d > SNAP_WARN:
            far.append(f"point {p} snapped {d:.0f} m")
        ids.append(int(i))
    path = [ids[0]]
    for a, b in zip(ids[:-1], ids[1:]):
        seg = path_between(g, xy, a, b)
        if seg is None:
            return None, f"no road route between {xy[a]} and {xy[b]}"
        path += seg[1:]
    summit_node = path[-1]
    full = carry_on(g, xy, path, EXTRA)
    px, pz = xy[full, 0], xy[full, 1]
    dx, dz, ds = densify(px, pz)
    lat, lon = proj.to_latlon(dx, dz)
    dem = fetch_dem(float(lat.min()) - 0.005, float(lat.max()) + 0.005, float(lon.min()) - 0.008, float(lon.max()) + 0.008)
    ele = dem.sample(lat, lon).astype(float)
    # the climb itself: up to the summit node, then trimmed to the real top and bottom along the road (a
    # summit point a little past the top would otherwise take the climb down the far side, a start point
    # a little early would put a dip at its foot)
    sx, sz = xy[summit_node]
    k_sum = int(np.argmin(np.hypot(dx - sx, dz - sz)))
    k_top = int(np.argmax(ele[:k_sum + 1]))
    if ele[k_top] - ele[k_sum] > 3.0:
        notes.append(f"summit moved back {ds[k_sum] - ds[k_top]:.0f} m to the top")
        k_sum = k_top
    k_bot = int(np.argmin(ele[:k_sum + 1]))
    if k_bot > 0 and ele[0] - ele[k_bot] > 3.0:
        notes.append(f"start moved on {ds[k_bot]:.0f} m to the foot")
    else:
        k_bot = 0
    k_end = int(np.searchsorted(ds, ds[k_sum] + EXTRA))
    dx, dz, ds, ele = dx[k_bot:k_end + 1], dz[k_bot:k_end + 1], ds[k_bot:k_end + 1] - ds[k_bot], ele[k_bot:k_end + 1]
    lat, lon = lat[k_bot:k_end + 1], lon[k_bot:k_end + 1]
    k_sum -= k_bot
    sx, sz = dx[k_sum], dz[k_sum]
    e_c = ele[:k_sum + 1]
    length = float(ds[k_sum])
    gain = float(e_c[-1] - e_c[0])
    # max gradient over 100 m windows
    w = max(1, int(100.0 / 5.0))
    grads = (e_c[w:] - e_c[:-w]) / (ds[w:k_sum + 1] - ds[:k_sum + 1 - w]) if k_sum > w else np.array([gain / max(length, 1)])
    # biggest descent inside the climb
    peak, drop = e_c[0], 0.0
    for e in e_c:
        peak = max(peak, e)
        drop = max(drop, peak - e)
    slat, slon = proj.to_latlon(np.array([sx]), np.array([sz]))
    rel = os.path.join("gpx", region_dir(c["region"]), f"{int(c['n']):03d}_{slugify(c['name'])}.gpx")
    write_gpx(os.path.join(out_root, rel), c["name"], lat, lon, ele)
    res = {"gpx": rel.replace("\\", "/"), "length_m": round(length), "gain_m": round(gain),
           "avg_pct": round(100 * gain / max(length, 1), 1), "max_pct": round(100 * float(grads.max()), 1),
           "summit": [round(float(slat[0]), 6), round(float(slon[0]), 6)], "_drop": round(drop, 1),
           "_notes": "; ".join(notes)}
    problems = list(far)
    el, eg = c.get("expected_length_m"), c.get("expected_gain_m")
    if el and abs(length - el) > TOL * el:
        problems.append(f"length {length:.0f} vs {el}")
    if eg and abs(gain - eg) > TOL * eg:
        problems.append(f"gain {gain:.0f} vs {eg}")
    if drop > 15.0:
        problems.append(f"descends {drop:.0f} m inside the climb")
    if gain <= 0:
        problems.append("does not climb")
    return res, "; ".join(problems)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--climbs", default=os.path.join(ROOT, "climbs", "uk_top100.json"))
    ap.add_argument("--only", help="comma-separated climb ids")
    ap.add_argument("--out", help="folder the gpx/ tree goes in (default: beside the climbs file)")
    ap.add_argument("--update", action="store_true", help="write the results back into the climbs file")
    a = ap.parse_args()
    data = json.load(open(a.climbs, encoding="utf-8"))
    out_root = a.out or os.path.dirname(os.path.abspath(a.climbs))
    only = set(a.only.split(",")) if a.only else None
    ok = bad = 0
    for c in data["climbs"]:
        if only and c["id"] not in only:
            continue
        try:
            res, prob = make_one(c, out_root, print)
        except Exception as e:  # noqa: BLE001
            res, prob = None, f"{type(e).__name__}: {e}"
        if res is None:
            bad += 1
            print(f"FAIL {c['n']:>3} {c['name']} ({c['id']}): {prob}", flush=True)
            continue
        flag = "CHECK" if prob else "ok   "
        ok += 0 if prob else 1
        bad += 1 if prob else 0
        print(f"{flag} {c['n']:>3} {c['name']:<32} {res['length_m']:>6} m  +{res['gain_m']:>4} m  "
              f"avg {res['avg_pct']:>4}%  max {res['max_pct']:>4}%  {res['gpx']}" + (f"   <- {prob}" if prob else "")
              + (f"   ({res['_notes']})" if res.get("_notes") else ""), flush=True)
        if a.update:
            c.update({k: v for k, v in res.items() if not k.startswith("_")})
    if a.update:
        with open(a.climbs, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=1, ensure_ascii=False)
    print(f"CLIMB_GPX {ok} ok, {bad} to check or failed")


if __name__ == "__main__":
    main()
