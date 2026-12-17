"""Landmarks from the map for the HD-2D game (owner, 10 Dec 2026, on the Coast to Coast: "can you add some features along
the way. anything that stands out on the map").

Writes worlds/<slug>/landmarks.json for worlds that are already built (like fetch_industrial.py: no rebuild):
  {"source": ..., "items": [{"kind", "name", "x", "z", "h", "pts"}]}
kind: turbine (wind turbine), mast (radio / phone mast), chimney (incl. old smelt-mill and pit chimneys, Whitehaven's
"Candle Stick"), lighthouse, tower (a named stone tower), clock (clock tower), monument (obelisk / memorial pillar),
cross (wayside cross), castle, stones (a stone circle / standing stones), stadium, viaduct (a mapped viaduct the route
does not ride over). h = the map's height tag in metres (0 = not given), pts = the outline (castle, stadium) or line
(viaduct) in world x / z, else absent. World coordinates as the builder's (+X east, -Z north, origin = world.json origin).

Reads the region .osm.pbf files that are ALREADY on this PC (the builder's map cache); never downloads. The first run in
a region scans its file once (~1 min) and keeps what it found in <region>/landmarks_v1.pkl.

  .venv\\Scripts\\python.exe -I tools\\fetch_landmarks.py c2c/s00 c2c/s01 ...   (no slugs = every world)
"""
import json
import os
import pickle
import sys
import zlib

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "builder"))
from veloscape_builder import osm_local            # noqa: E402
from veloscape_builder.gpx import Projection       # noqa: E402

CACHE = "landmarks_v1.pkl"
# How far from the route each kind is kept, m (tall things are seen from far off).
REACH = {"turbine": 2000.0, "mast": 1500.0, "lighthouse": 1500.0, "chimney": 900.0, "stadium": 900.0, "viaduct": 900.0,
         "castle": 600.0, "tower": 450.0, "clock": 450.0, "monument": 350.0, "cross": 250.0, "stones": 350.0}
KEEP_TAGS = ("name", "height", "man_made", "historic", "power", "generator:source", "generator:method", "tower:type",
             "leisure", "bridge", "railway", "highway", "site_type", "megalith_type", "memorial", "building", "layer",
             "rotor:diameter", "tourism")


def classify(t):
    """The landmark kind of a map feature's tags, or None."""
    mm, hi, name = t.get("man_made"), t.get("historic"), t.get("name", "").lower()
    if t.get("power") == "generator" and (t.get("generator:source") == "wind" or t.get("generator:method") == "wind_turbine"):
        return "turbine"
    if mm in ("mast", "communications_tower") or (mm == "tower" and t.get("tower:type") in ("communication", "antenna")):
        return "mast"
    if mm == "chimney":
        return "chimney"
    if mm == "lighthouse":
        return "lighthouse"
    if hi == "castle":
        return "castle"
    if t.get("leisure") == "stadium":
        return "stadium"
    if t.get("bridge") == "viaduct":
        return "viaduct"
    if hi in ("archaeological_site", "stone") and (t.get("site_type") == "megalith" or t.get("megalith_type")
                                                   or "stone circle" in name or name.endswith(" meg")):
        return "stones"
    if mm in ("cross",) or hi == "wayside_cross" or (hi == "monument" and "cross" in name):
        return "cross"
    if hi == "monument" and "clock" in name:
        return "clock"
    if mm == "obelisk" or hi == "monument":
        return "monument"
    if mm == "tower" and t.get("name") and t.get("tower:type") not in ("cooling", "lighting"):
        return "tower"
    return None


def scan_region(rid, log=print):
    """Every landmark in a region file: [(kind, tags, lat, lon, ll or None)] (ll = way geometry, N x 2 lat / lon)."""
    d = os.path.join(osm_local.cache_root(), rid)
    cp = os.path.join(d, CACHE)
    pbf = os.path.join(d, rid + ".osm.pbf")
    if os.path.exists(cp) and (not os.path.exists(pbf) or os.path.getmtime(cp) > os.path.getmtime(pbf)):
        with open(cp, "rb") as f:
            return pickle.load(f)
    if not os.path.exists(pbf):
        log(f"  {rid}: no map file on this PC: skipped (not downloading)")
        return []
    log(f"  {rid}: scanning the map file for landmarks (once)")
    ol = osm_local
    found, ways = [], []
    for block in ol._blocks(pbf):
        st, gran, lato, lono, groups = ol._block_parts(block)
        for g in groups:
            for fn, _wt, v in ol._fields(g):
                if fn == 3:
                    keys, vals, refs = [], [], None
                    for f2, _w, x in ol._fields(v):
                        if f2 == 2:
                            keys = ol._uvarints(x)
                        elif f2 == 3:
                            vals = ol._uvarints(x)
                        elif f2 == 8:
                            refs = x
                    if not len(keys) or refs is None:
                        continue
                    t = ol._tags(keys, vals, st)
                    k = classify(t)
                    if k:
                        ways.append((k, {a: b for a, b in t.items() if a in KEEP_TAGS}, np.cumsum(ol._svarints(refs))))
                elif fn == 2:
                    ids = lat = lon = kv = None
                    for f2, _w, x in ol._fields(v):
                        if f2 == 1:
                            ids = np.cumsum(ol._svarints(x))
                        elif f2 == 8:
                            lat = np.cumsum(ol._svarints(x))
                        elif f2 == 9:
                            lon = np.cumsum(ol._svarints(x))
                        elif f2 == 10:
                            kv = ol._uvarints(x)
                    if kv is None or ids is None:
                        continue
                    kvl, j = kv.tolist(), 0
                    for n in range(len(ids)):
                        t = {}
                        while j < len(kvl) and kvl[j] != 0:
                            t[st[kvl[j]]] = st[kvl[j + 1]]
                            j += 2
                        j += 1
                        if t:
                            k = classify(t)
                            if k:
                                found.append((k, {a: b for a, b in t.items() if a in KEEP_TAGS},
                                              (lato + gran * lat[n]) * 1e-9, (lono + gran * lon[n]) * 1e-9, None))
    need = np.unique(np.concatenate([w[2] for w in ways])) if ways else np.zeros(0, np.int64)
    coords = {}
    for block in ol._blocks(pbf):
        st, gran, lato, lono, groups = ol._block_parts(block)
        for g in groups:
            for fn, _wt, v in ol._fields(g):
                if fn != 2:
                    continue
                ids = lat = lon = None
                for f2, _w, x in ol._fields(v):
                    if f2 == 1:
                        ids = np.cumsum(ol._svarints(x))
                    elif f2 == 8:
                        lat = np.cumsum(ol._svarints(x))
                    elif f2 == 9:
                        lon = np.cumsum(ol._svarints(x))
                if ids is None or not need.size:
                    continue
                for i in np.flatnonzero(np.isin(ids, need)):
                    coords[int(ids[i])] = ((lato + gran * lat[i]) * 1e-9, (lono + gran * lon[i]) * 1e-9)
    for k, t, rf in ways:
        c = [coords[int(r)] for r in rf if int(r) in coords]
        if len(c) < 2:
            continue
        c = np.array(c)
        found.append((k, t, float(c[:, 0].mean()), float(c[:, 1].mean()), c))
    with open(cp, "wb") as f:
        pickle.dump(found, f)
    log(f"  {rid}: {len(found)} landmarks in the region")
    return found


def route_xz(wdir):
    raw = open(os.path.join(wdir, "route.zf32"), "rb").read()
    r = np.frombuffer(zlib.decompress(raw[4:]), np.float32).reshape(-1, 8)
    return r[:, [0, 2]].astype(np.float64)


def _num(v):
    try:
        return float(str(v).split(";")[0].replace("m", "").strip())
    except ValueError:
        return 0.0


def fetch(slug, log=print):
    from scipy.spatial import cKDTree
    wdir = os.path.join(ROOT, "worlds", slug)
    w = json.load(open(os.path.join(wdir, "world.json")))
    pj = Projection(w["origin"]["lat"], w["origin"]["lon"])
    P = route_xz(wdir)
    tree = cKDTree(P)
    la, lo = pj.to_latlon(P[:, 0], P[:, 1])
    pad = max(REACH.values()) / 70000.0
    bb = (float(la.min()) - pad, float(lo.min()) - pad * 1.7, float(la.max()) + pad, float(lo.max()) + pad * 1.7)
    regs = osm_local.regions_for(bb, log=lambda *a: None, points=[(float(a), float(b)) for a, b in zip(la[::200], lo[::200])])
    items, seen = [], []
    for f in regs:
        for k, t, lat, lon, ll in scan_region(f["properties"]["id"], log):
            if not (bb[0] <= lat <= bb[2] and bb[1] <= lon <= bb[3]):
                continue
            x, z = pj.to_local(np.array([lat]), np.array([lon]))
            x, z = float(x[0]), float(z[0])
            pts = None
            if ll is not None:
                px, pz = pj.to_local(ll[:, 0], ll[:, 1])
                pts = np.c_[px, pz]
                dist = float(tree.query(pts)[0].min())
            else:
                dist = float(tree.query([x, z])[0])
            if dist > REACH[k]:
                continue
            if k == "viaduct":
                if pts is None or len(pts) < 2 or np.hypot(*np.ptp(pts, axis=0)) < 60:
                    continue
                dd = tree.query(pts)[0]
                if np.mean(dd < 12.0) > 0.3:        # the route rides along it: the builder's own bridge / road does
                    continue
            if k in ("castle", "stadium") and pts is None:
                continue
            if any(s[0] == k and np.hypot(s[1] - x, s[2] - z) < (15 if k == "turbine" else 40) for s in seen):
                continue                               # the same thing mapped twice (node + outline)
            seen.append((k, x, z))
            it = {"kind": k, "name": t.get("name", ""), "x": round(x, 2), "z": round(z, 2), "h": _num(t.get("height", 0)),
                  "dist": round(dist)}
            if k == "turbine":
                it["rotor"] = _num(t.get("rotor:diameter", 0))
            if k == "viaduct":
                it["rail"] = "railway" in t
            if pts is not None and k in ("castle", "stadium", "viaduct", "chimney", "tower", "clock", "monument"):
                if len(pts) > 1 and np.allclose(pts[0], pts[-1]):
                    pts = pts[:-1]
                it["pts"] = [[round(float(a), 2), round(float(b), 2)] for a, b in pts]
            items.append(it)
    out = {"source": "OpenStreetMap (ODbL)", "items": items}
    with open(os.path.join(wdir, "landmarks.json"), "w") as f:
        json.dump(out, f)
    kinds = {}
    for it in items:
        kinds[it["kind"]] = kinds.get(it["kind"], 0) + 1
    log(f"{slug}: {len(items)} landmarks {kinds}")
    return out


if __name__ == "__main__":
    slugs = sys.argv[1:] or sorted(d for d in os.listdir(os.path.join(ROOT, "worlds"))
                                   if os.path.exists(os.path.join(ROOT, "worlds", d, "world.json")))
    for s in slugs:
        try:
            fetch(s)
        except Exception as e:          # one world's trouble shouldn't stop the rest
            print(f"{s}: failed: {type(e).__name__}: {e}")
