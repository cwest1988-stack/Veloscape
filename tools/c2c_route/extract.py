"""Pull the C2C cycle route's ways out of Geofabrik .osm.pbf files (step 1 of 2; see README.md here).

    .venv/Scripts/python.exe -I tools/c2c_route/extract.py <work>/c2c_ways.pkl <region>.osm.pbf [...]

Keeps every way that is a member of the route relations below (with its role per relation),
its tags and node ids, and the coordinates of those nodes. Merged over all files given. The region files are
the builder's own, in ~/.veloscape/cache/regions/<region>/ (cumbria, northumberland, durham, tyne-and-wear).
"""
import sys, os, time, pickle
import numpy as np
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "builder"))
from veloscape_builder.osm_local import _blocks, _block_parts, _fields, _uvarints, _svarints, _tags, _sint

RELS = {162996: "NCN71", 11017: "NCN7", 17051882: "C2C_a", 17051883: "C2C_b", 898750: "C2C_c",
        9479603: "C2C_mtb", 152157: "NCN72", 37391: "NCN14", 270495: "NCN14b", 17056087: "NCN7b"}

out_pkl = sys.argv[1]
rel_tags, members = {}, {}          # rid -> tags ; rid -> [(role, way id)] (ways only, in order)
ways = {}                           # wid -> (tags, refs)
coords = {}                         # nid -> (lat, lon)
for pbf in sys.argv[2:]:
    t0 = time.time()
    for block in _blocks(pbf):
        st, _g, _la, _lo, groups = _block_parts(block)
        for g in groups:
            for fn, _wt, v in _fields(g):
                if fn != 4:
                    continue
                rid, keys, vals, roles, memids, types = 0, [], [], [], [], []
                for f2, _w, x in _fields(v):
                    if f2 == 1: rid = x
                    elif f2 == 2: keys = _uvarints(x)
                    elif f2 == 3: vals = _uvarints(x)
                    elif f2 == 8: roles = _uvarints(x)
                    elif f2 == 9: memids = np.cumsum(_svarints(x))
                    elif f2 == 10: types = _uvarints(x)
                if rid not in RELS or rid in members:
                    continue
                rel_tags[rid] = _tags(keys, vals, st)
                members[rid] = [(st[int(r)], int(m)) for r, m, ty in zip(roles, memids, types) if int(ty) == 1]
    need = {m for mem in members.values() for _r, m in mem}
    for block in _blocks(pbf):
        st, _g, _la, _lo, groups = _block_parts(block)
        for g in groups:
            for fn, _wt, v in _fields(g):
                if fn != 3:
                    continue
                wid, keys, vals, refs = 0, [], [], None
                for f2, _w, x in _fields(v):
                    if f2 == 1: wid = x
                    elif f2 == 2: keys = _uvarints(x)
                    elif f2 == 3: vals = _uvarints(x)
                    elif f2 == 8: refs = x
                if wid in need and wid not in ways and refs is not None:
                    ways[wid] = (_tags(keys, vals, st), np.cumsum(_svarints(refs)).astype(np.int64))
    nneed = np.unique(np.concatenate([w[1] for w in ways.values()])) if ways else np.zeros(0, np.int64)
    for block in _blocks(pbf):
        st, gran, lato, lono, groups = _block_parts(block)
        for g in groups:
            for fn, _wt, v in _fields(g):
                if fn != 2:
                    continue
                ids = lat = lon = None
                for f2, _w, x in _fields(v):
                    if f2 == 1: ids = np.cumsum(_svarints(x))
                    elif f2 == 8: lat = np.cumsum(_svarints(x))
                    elif f2 == 9: lon = np.cumsum(_svarints(x))
                if ids is None or not nneed.size:
                    continue
                k = np.searchsorted(nneed, ids)
                hit = (k < nneed.size) & (nneed[np.minimum(k, nneed.size - 1)] == ids)
                if hit.any():
                    la = (lato + gran * lat[hit]) * 1e-9
                    lo = (lono + gran * lon[hit]) * 1e-9
                    for i, a, b in zip(ids[hit], la, lo):
                        coords[int(i)] = (float(a), float(b))
    print(f"{os.path.basename(pbf)}: {len(ways)} ways, {len(coords)} nodes so far ({time.time() - t0:.0f} s)", flush=True)
pickle.dump({"rels": RELS, "rel_tags": rel_tags, "members": members, "ways": ways, "coords": coords}, open(out_pkl, "wb"))
for rid, name in RELS.items():
    mem = members.get(rid, [])
    have = sum(1 for _r, m in mem if m in ways)
    print(f"{name:8s} {rid}: {len(mem)} member ways, {have} with geometry")
