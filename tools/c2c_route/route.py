"""Shortest path over the C2C relations' ways from Whitehaven harbour eastwards; what it is made of; the GPX
(step 2 of 2; see README.md here).

    .venv/Scripts/python.exe -I tools/c2c_route/route.py <work>/c2c_ways.pkl [end_lat end_lon] [--gpx journeys/c2c.gpx]

Without an end point it runs to the easternmost point it can reach. Also writes <work>/c2c_ways_path.pkl.
"""
import sys, pickle, math, collections
import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import dijkstra

GPX_OUT = None
if "--gpx" in sys.argv:
    k = sys.argv.index("--gpx")
    GPX_OUT = sys.argv[k + 1]
    del sys.argv[k:k + 2]
D = pickle.load(open(sys.argv[1], "rb"))
USE = {"NCN71", "NCN7", "C2C_a", "C2C_b", "C2C_c"}
REL_K = {"NCN7": 1.0}       # others: only to bridge gaps in NCN 7
OTHER_K = 2.5
ALT_K = 4.0
START = (54.5492, -3.5958)     # Whitehaven harbour (C2C start)
END = (float(sys.argv[2]), float(sys.argv[3])) if len(sys.argv) > 3 else None

role_of = {}                    # wid -> best (lowest) multiplier over the relations using it, and names
for rid, mem in D["members"].items():
    name = D["rels"][rid]
    if name not in USE:
        continue
    for role, wid in mem:
        k = (ALT_K if role.startswith("altern") else 1.0) * REL_K.get(name, OTHER_K)
        prev = role_of.get(wid)
        if prev is None or k < prev[0]:
            role_of[wid] = (k, name, role)

coords = D["coords"]
idx, ll = {}, []
def node(n):
    i = idx.get(n)
    if i is None:
        i = idx[n] = len(ll)
        ll.append(coords[n])
    return i

def dist(a, b):
    la = math.radians((a[0] + b[0]) / 2)
    dy = (b[0] - a[0]) * 111195.0
    dx = (b[1] - a[1]) * 111195.0 * math.cos(la)
    return math.hypot(dx, dy)

rows, cols, w, eway = [], [], [], {}
for wid, (k, name, role) in role_of.items():
    if wid not in D["ways"]:
        continue
    t, refs = D["ways"][wid]
    refs = [int(r) for r in refs if int(r) in coords]
    ow = t.get("oneway") in ("yes", "1", "true")
    rev = t.get("oneway") == "-1"
    if t.get("oneway:bicycle") == "no" or t.get("cycleway") in ("opposite", "opposite_lane"):
        ow = rev = False
    for a, b in zip(refs[:-1], refs[1:]):
        ia, ib = node(a), node(b)
        d = dist(coords[a], coords[b])
        if not rev:
            rows.append(ia); cols.append(ib); w.append(d * k); eway[(ia, ib)] = (wid, d)
        if not ow:
            rows.append(ib); cols.append(ia); w.append(d * k); eway[(ib, ia)] = (wid, d)
n = len(ll)
G = coo_matrix((w, (rows, cols)), shape=(n, n)).tocsr()
LL = np.array(ll)
def nearest(p):
    d = (LL[:, 0] - p[0]) ** 2 + ((LL[:, 1] - p[1]) * math.cos(math.radians(p[0]))) ** 2
    return int(np.argmin(d)), math.sqrt(float(d.min())) * 111195
s, sd = nearest(START)
print(f"graph: {n} nodes, {len(w)} edges; start node {LL[s]} ({sd:.0f} m from the harbour point)")
dd, pred = dijkstra(G, indices=s, return_predecessors=True)
reach = np.isfinite(dd)
print(f"reachable: {reach.sum()} nodes, easternmost lon {LL[reach, 1].max():.4f}")
if END is not None:
    e, ed = nearest(END)
    print(f"end node {LL[e]} ({ed:.0f} m from the given end)")
else:
    cand = np.where(reach)[0]
    e = int(cand[np.argmax(LL[cand, 1])])
path = [e]
while path[-1] != s:
    p = pred[path[-1]]
    if p < 0:
        print("no path"); sys.exit(1)
    path.append(int(p))
path.reverse()
tot, by_hw, by_rel, by_surf = 0.0, collections.Counter(), collections.Counter(), collections.Counter()
seq = []
for a, b in zip(path[:-1], path[1:]):
    wid, d = eway[(a, b)]
    t = D["ways"][wid][0]
    tot += d
    hw = t.get("highway", "?")
    by_hw[hw] += d
    by_rel[role_of[wid][1] + ("/" + role_of[wid][2] if role_of[wid][2] else "")] += d
    by_surf[t.get("surface", "?")] += d
    if not seq or seq[-1][0] != wid:
        seq.append([wid, 0.0, hw, t.get("name", t.get("ref", "")), t.get("surface", ""), tot - d])
    seq[-1][1] += d
print(f"route to {LL[e]}: {tot / 1000:.1f} km, {len(seq)} ways")
print("by highway:", ", ".join(f"{k} {v / 1000:.1f}" for k, v in by_hw.most_common()))
print("by relation:", ", ".join(f"{k} {v / 1000:.1f}" for k, v in by_rel.most_common()))
print("by surface:", ", ".join(f"{k} {v / 1000:.1f}" for k, v in by_surf.most_common(12)))
# merged runs by highway kind, km marks
runs = []
for wid, d, hw, nm, sf, at in seq:
    kind = "path" if hw in ("cycleway", "path", "track", "bridleway", "footway", "pedestrian") else "road"
    if runs and runs[-1][0] == kind:
        runs[-1][2] += d; runs[-1][3].add(nm)
    else:
        runs.append([kind, at, d, {nm}])
print("runs (km from start, kind, length km, names):")
for kind, at, d, nms in runs:
    if d > 400:
        print(f"  {at / 1000:6.1f} {kind:4s} {d / 1000:5.1f}  {', '.join(sorted(x for x in nms if x))[:110]}")
pickle.dump({"path_ll": LL[path], "seq": seq, "total": tot}, open(sys.argv[1].replace(".pkl", "_path.pkl"), "wb"))
if GPX_OUT:
    with open(GPX_OUT, "w", encoding="utf-8", newline="\r\n") as f:     # Windows line endings, as journeys/c2c.gpx has
        f.write('<?xml version="1.0" encoding="UTF-8"?>\n'
                '<gpx version="1.1" creator="Veloscape" xmlns="http://www.topografix.com/GPX/1/1">\n'
                '<metadata><name>Coast to Coast</name><desc>Whitehaven harbour to Roker, Sunderland, along National Cycle '
                'Route 7 (the C2C). Route from OpenStreetMap (c) OpenStreetMap contributors, ODbL.</desc></metadata>\n'
                '<trk><name>Coast to Coast</name><trkseg>\n')
        for la, lo in LL[path]:
            f.write(f'<trkpt lat="{la:.7f}" lon="{lo:.7f}"/>\n')
        f.write("</trkseg></trk>\n</gpx>\n")
    print(f"GPX: {GPX_OUT} ({len(path)} points)")
