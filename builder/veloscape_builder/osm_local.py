"""OpenStreetMap from a local region file instead of the Overpass servers (owner, 16 Nov 2026: "i dont
like how long this is taken. 1 minute max is the aim").

The public Overpass servers took 35-40 s per query and up to 9 minutes when one was busy. Instead the
builder downloads the Geofabrik extract of the county (or counties) a route is in ONCE, reads it with
the small pure-Python + numpy PBF reader below (compiled readers such as pyosmium are blocked by the
owner's Windows application-control policy), keeps only what the builder uses, and splits it into
0.05 deg shards in ~/.veloscape/cache/regions/<region>/. An import then loads the few shards around
its route in well under a second and answers osm._overpass's queries from them, in the same element
format Overpass returns.

    python -m veloscape_builder.osm_local <lat> <lon>     # fetch + index the region(s) at a point

Kinds answered (osm.py / furniture.py): "lc" land cover, "dt" detail (buildings, barriers, roads, railways),
"sg" traffic signals, "places" named place nodes, "coast" natural=coastline ways (coast.py: the sea; asked through
`coastlines(bbox)`, which takes what the regions have without the coverage check). A request outside every indexed
region returns None and osm.py falls back to the servers.
"""
from __future__ import annotations

import json
import math
import os
import pickle
import struct
import time
import zlib

import numpy as np

INDEX_URL = "https://download.geofabrik.de/index-v1.json"
USER_AGENT = "Veloscape/0.1 (personal indoor cycling simulator)"
SHARD = 0.05          # degrees per shard side
FORMAT = 4            # bump when what is kept changes: regions are re-indexed (3: railways, 4: coastline)

LC_NATURAL = {"wood", "water", "scrub", "heath", "fell", "moor", "grassland", "bare_rock", "scree", "shingle",
              "wetland", "sand", "beach"}
LC_NATURAL_REL = {"wood", "water", "scrub", "heath", "fell", "grassland", "bare_rock", "scree", "wetland", "sand"}
LC_LEISURE = {"park", "golf_course", "pitch", "garden"}
LC_WATERWAY = {"river", "canal", "stream"}
DT_BARRIER = {"wall", "hedge", "fence", "retaining_wall"}
RAILWAYS = {"rail", "light_rail", "narrow_gauge", "preserved", "disused"}   # rail.py: bridges over the road
PLACES = {"city", "town", "village", "hamlet", "suburb"}
LC, DT, SG, PL = 1, 2, 4, 8
KIND_BIT = {"lc": LC, "dt": DT, "sg": SG, "places": PL, "coast": LC}


def cache_root():
    d = os.path.join(os.path.expanduser("~"), ".veloscape", "cache", "regions")
    os.makedirs(d, exist_ok=True)
    return d


# ------------------------------------------------------------------------------- PBF reading
def _varint(buf, pos):
    result = 0
    shift = 0
    while True:
        b = buf[pos]
        pos += 1
        result |= (b & 0x7F) << shift
        if b < 0x80:
            return result, pos
        shift += 7


def _fields(buf):
    """(field number, wire type, value) of a protobuf message; length-delimited values as memoryview."""
    pos, n = 0, len(buf)
    while pos < n:
        key, pos = _varint(buf, pos)
        f, wt = key >> 3, key & 7
        if wt == 0:
            v, pos = _varint(buf, pos)
        elif wt == 2:
            ln, pos = _varint(buf, pos)
            v = buf[pos:pos + ln]
            pos += ln
        elif wt == 1:
            v = buf[pos:pos + 8]
            pos += 8
        elif wt == 5:
            v = buf[pos:pos + 4]
            pos += 4
        else:
            raise ValueError("bad wire type %d" % wt)
        yield f, wt, v


def _uvarints(buf) -> np.ndarray:
    """A packed run of unsigned varints, decoded with numpy."""
    b = np.frombuffer(bytes(buf), np.uint8)
    if b.size == 0:
        return np.zeros(0, np.uint64)
    ends = (b & 0x80) == 0
    starts = np.r_[0, np.nonzero(ends)[0][:-1] + 1]
    grp = np.cumsum(ends) - ends
    pos = np.arange(b.size) - starts[grp]
    vals = (b & 0x7F).astype(np.uint64) << (np.uint64(7) * pos.astype(np.uint64))
    return np.add.reduceat(vals, starts)


def _svarints(buf) -> np.ndarray:
    u = _uvarints(buf)
    return ((u >> np.uint64(1)).astype(np.int64)) ^ -((u & np.uint64(1)).astype(np.int64))


def _sint(v):
    return (v >> 1) ^ -(v & 1)


def _blocks(path):
    """Decompressed OSMData blocks of a .osm.pbf file."""
    with open(path, "rb") as f:
        while True:
            h = f.read(4)
            if len(h) < 4:
                return
            hl = struct.unpack(">I", h)[0]
            btype, dsize = None, 0
            for fn, _wt, v in _fields(memoryview(f.read(hl))):
                if fn == 1:
                    btype = bytes(v).decode()
                elif fn == 3:
                    dsize = v
            blob = memoryview(f.read(dsize))
            if btype != "OSMData":
                continue
            raw = None
            for fn, _wt, v in _fields(blob):
                if fn == 1:
                    raw = bytes(v)
                elif fn == 3:
                    raw = zlib.decompress(v)
            if raw is not None:
                yield memoryview(raw)


def _block_parts(block):
    """(string table, granularity, lat offset, lon offset, [group buffers])."""
    strings, groups = [], []
    gran, lato, lono = 100, 0, 0
    for fn, _wt, v in _fields(block):
        if fn == 1:
            strings = [bytes(s).decode("utf-8", "replace") for f2, _w, s in _fields(v) if f2 == 1]
        elif fn == 2:
            groups.append(v)
        elif fn == 17:
            gran = v
        elif fn == 19:
            lato = _sint(v)
        elif fn == 20:
            lono = _sint(v)
    return strings, gran, lato, lono, groups


def _tags(keys, vals, st):
    return {st[int(k)]: st[int(v)] for k, v in zip(keys, vals)}


def _way_bits(t):
    bits = 0
    if "building" in t:
        bits |= DT
    if t.get("barrier") in DT_BARRIER:
        bits |= DT
    if "highway" in t or t.get("railway") in RAILWAYS:
        bits |= DT
    if "landuse" in t or t.get("natural") in LC_NATURAL or t.get("leisure") in LC_LEISURE or t.get("waterway") in LC_WATERWAY:
        bits |= LC
    if t.get("natural") == "coastline":     # the sea's edge (coast.py), kept with the land cover
        bits |= LC
    return bits


def _rel_bits(t):
    if t.get("type") != "multipolygon":
        return 0
    return LC if ("landuse" in t or t.get("natural") in LC_NATURAL_REL) else 0


def _node_bits(t):
    bits = 0
    if t.get("highway") == "traffic_signals":
        bits |= SG
    if t.get("place") in PLACES and "name" in t:
        bits |= PL
    return bits


def index_pbf(pbf, out_dir, log=print):
    """Read a region file and write its shards (see the module docstring)."""
    t0 = time.time()
    # pass 1: relations we keep, and the ways they need
    rels = []                     # (id, tags, [(role, way id)])
    need_ways = set()
    for block in _blocks(pbf):
        st, _g, _la, _lo, groups = _block_parts(block)
        for g in groups:
            for fn, _wt, v in _fields(g):
                if fn != 4:
                    continue
                rid, keys, vals, roles, memids, types = 0, [], [], [], [], []
                for f2, _w, x in _fields(v):
                    if f2 == 1:
                        rid = x
                    elif f2 == 2:
                        keys = _uvarints(x)
                    elif f2 == 3:
                        vals = _uvarints(x)
                    elif f2 == 8:
                        roles = _uvarints(x)
                    elif f2 == 9:
                        memids = np.cumsum(_svarints(x))
                    elif f2 == 10:
                        types = _uvarints(x)
                t = _tags(keys, vals, st)
                if not _rel_bits(t):
                    continue
                mem = [(st[int(r)], int(m)) for r, m, ty in zip(roles, memids, types) if int(ty) == 1]
                rels.append((rid, t, mem))
                need_ways.update(m for _r, m in mem)
    log(f"  region file: {len(rels)} land-cover relations ({time.time() - t0:.0f} s)")
    # pass 2: ways we keep (tagged, or a relation's member)
    ways = []                     # (id, tags or None, refs, bits)
    for block in _blocks(pbf):
        st, _g, _la, _lo, groups = _block_parts(block)
        for g in groups:
            for fn, _wt, v in _fields(g):
                if fn != 3:
                    continue
                wid, keys, vals, refs = 0, [], [], None
                for f2, _w, x in _fields(v):
                    if f2 == 1:
                        wid = x
                    elif f2 == 2:
                        keys = _uvarints(x)
                    elif f2 == 3:
                        vals = _uvarints(x)
                    elif f2 == 8:
                        refs = x
                t = _tags(keys, vals, st) if len(keys) else {}
                bits = _way_bits(t)
                member = wid in need_ways
                if not bits and not member:
                    continue
                ways.append((wid, t if bits else None, np.cumsum(_svarints(refs)) if refs is not None else np.zeros(0, np.int64), bits))
    need = np.unique(np.concatenate([w[2] for w in ways])) if ways else np.zeros(0, np.int64)
    log(f"  region file: {len(ways)} ways, {need.size} of their nodes ({time.time() - t0:.0f} s)")
    # pass 3: node coordinates (those ways need), and the tagged nodes we keep
    ids_l, lat_l, lon_l = [], [], []
    nodes = []                    # (id, tags, lat, lon, bits)
    for block in _blocks(pbf):
        st, gran, lato, lono, groups = _block_parts(block)
        for g in groups:
            for fn, _wt, v in _fields(g):
                if fn == 2:                         # dense nodes
                    ids = lat = lon = None
                    kv = None
                    for f2, _w, x in _fields(v):
                        if f2 == 1:
                            ids = np.cumsum(_svarints(x))
                        elif f2 == 8:
                            lat = np.cumsum(_svarints(x))
                        elif f2 == 9:
                            lon = np.cumsum(_svarints(x))
                        elif f2 == 10:
                            kv = x
                    if ids is None:
                        continue
                    la = (lato + gran * lat) * 1e-9
                    lo = (lono + gran * lon) * 1e-9
                    k = np.searchsorted(need, ids)
                    hit = (k < need.size) & (need[np.minimum(k, need.size - 1)] == ids) if need.size else np.zeros(ids.size, bool)
                    if hit.any():
                        ids_l.append(ids[hit])
                        lat_l.append(la[hit])
                        lon_l.append(lo[hit])
                    if kv is not None and len(kv):
                        a = _uvarints(kv)
                        zero = np.nonzero(a == 0)[0]        # 0 ends each node's key / value list
                        st_i = 0
                        for ni, e in enumerate(zero):
                            if e > st_i:
                                seg = a[st_i:e]
                                t = {st[int(seg[q])]: st[int(seg[q + 1])] for q in range(0, len(seg) - 1, 2)}
                                bits = _node_bits(t)
                                if bits:
                                    nodes.append((int(ids[ni]), t, float(la[ni]), float(lo[ni]), bits))
                            st_i = e + 1
                elif fn == 1:                       # plain nodes (rare)
                    nid, keys, vals, la, lo = 0, [], [], 0, 0
                    for f2, _w, x in _fields(v):
                        if f2 == 1:
                            nid = _sint(x)
                        elif f2 == 2:
                            keys = _uvarints(x)
                        elif f2 == 3:
                            vals = _uvarints(x)
                        elif f2 == 8:
                            la = _sint(x)
                        elif f2 == 9:
                            lo = _sint(x)
                    lat_d, lon_d = (lato + gran * la) * 1e-9, (lono + gran * lo) * 1e-9
                    ids_l.append(np.array([nid]))
                    lat_l.append(np.array([lat_d]))
                    lon_l.append(np.array([lon_d]))
                    t = _tags(keys, vals, st)
                    bits = _node_bits(t)
                    if bits:
                        nodes.append((nid, t, lat_d, lon_d, bits))
    nid = np.concatenate(ids_l) if ids_l else np.zeros(0, np.int64)
    order = np.argsort(nid)
    nid = nid[order]
    nlat = np.concatenate(lat_l)[order] if ids_l else np.zeros(0)
    nlon = np.concatenate(lon_l)[order] if ids_l else np.zeros(0)
    log(f"  region file: {nid.size} node positions, {len(nodes)} signals / places ({time.time() - t0:.0f} s)")

    def geom(refs):
        k = np.searchsorted(nid, refs)
        k = np.minimum(k, max(nid.size - 1, 0))
        ok = nid[k] == refs
        return np.column_stack([nlat[k[ok]], nlon[k[ok]]])

    shards: dict = {}

    def put(el, la0, lo0, la1, lo1):
        for i in range(math.floor(la0 / SHARD), math.floor(la1 / SHARD) + 1):
            for j in range(math.floor(lo0 / SHARD), math.floor(lo1 / SHARD) + 1):
                shards.setdefault((i, j), []).append(el)

    way_geom = {}
    for wid, t, refs, bits in ways:
        g = geom(refs)
        if g.shape[0] < 2:
            continue
        way_geom[wid] = g
        if bits:
            closed = bool(refs.size > 2 and refs[0] == refs[-1])
            put(("way", wid, t, bits, g.astype(np.float64), closed), g[:, 0].min(), g[:, 1].min(), g[:, 0].max(), g[:, 1].max())
    for rid, t, mem in rels:
        mm = [(role, way_geom[w]) for role, w in mem if w in way_geom]
        if not mm:
            continue
        allp = np.concatenate([g for _r, g in mm])
        put(("relation", rid, t, LC, mm, False), allp[:, 0].min(), allp[:, 1].min(), allp[:, 0].max(), allp[:, 1].max())
    for nid_, t, la, lo, bits in nodes:
        put(("node", nid_, t, bits, (la, lo), False), la, lo, la, lo)
    sd = os.path.join(out_dir, "shards")
    os.makedirs(sd, exist_ok=True)
    for (i, j), els in shards.items():
        with open(os.path.join(sd, f"{i}_{j}.pkl"), "wb") as f:
            pickle.dump(els, f, protocol=pickle.HIGHEST_PROTOCOL)
    log(f"  region file: {len(shards)} shards written ({time.time() - t0:.0f} s)")
    return len(shards)


# --------------------------------------------------------------------------- regions
def _get(url, dest, log, progress=None):
    from .netguard import check
    check(f"map file {url}")
    import requests
    tmp = dest + ".part"
    with requests.get(url, headers={"User-Agent": USER_AGENT}, stream=True, timeout=(10, 60)) as r:
        r.raise_for_status()
        total = int(r.headers.get("content-length", 0))
        got = 0
        with open(tmp, "wb") as f:
            for chunk in r.iter_content(1 << 20):
                f.write(chunk)
                got += len(chunk)
                if progress and total:
                    progress(got / total, f"Downloading map region {got >> 20} / {total >> 20} MB")
    os.replace(tmp, dest)


def _region_index(log, force=False):
    path = os.path.join(cache_root(), "index-v1.json")
    if force or not os.path.exists(path) or time.time() - os.path.getmtime(path) > 90 * 86400:
        log("  Downloading the map regions index (Geofabrik)")
        _get(INDEX_URL, path, log)
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def _in_poly(lat, lon, geom):
    """Point in a GeoJSON (Multi)Polygon (coordinates are lon, lat)."""
    polys = geom["coordinates"] if geom["type"] == "MultiPolygon" else [geom["coordinates"]]
    for poly in polys:
        inside = False
        for k, ring in enumerate(poly):
            r = np.asarray(ring)
            x, y = r[:, 0], r[:, 1]
            x2, y2 = np.roll(x, -1), np.roll(y, -1)
            c = ((y > lat) != (y2 > lat)) & (lon < (x2 - x) * (lat - y) / np.where(y2 == y, 1e-12, y2 - y) + x)
            hit = bool(np.count_nonzero(c) % 2)
            if k == 0:
                inside = hit
            elif hit:
                inside = False
        if inside:
            return True
    return False


def _samples(bbox, n=7):
    s, w, nn, e = bbox
    return [(s + (nn - s) * a / (n - 1), w + (e - w) * b / (n - 1)) for a in range(n) for b in range(n)]


def _cell_samples(cells):
    """Sample points of small boxes (s, w, n, e): each one's middle and corners."""
    pts = []
    for s, w, n, e in cells:
        pts += [((s + n) / 2, (w + e) / 2), (s, w), (s, e), (n, w), (n, e)]
    return pts


def regions_for(bbox, log=print, points=None):
    """The smallest Geofabrik regions (counties in England) that together cover bbox (s, w, n, e) - or, given
    `points` [(lat, lon)], those points instead of a grid over the box.

    Only the finest regions of the deepest subdivided region at a point count (9 Dec 2026): a point off the coast of
    Cumbria lies inside "england" (subdivided into counties) but in none of its counties, so it is SKIPPED (the sea
    needs no map) - before, the smallest region covering it was the whole of England (1.3 GB) and the Coast to Coast's
    build began downloading it. Likewise "great-britain" (a leaf beside "united-kingdom") is never chosen."""
    idx = _region_index(log)
    feats = [f for f in idx["features"] if f["properties"].get("urls", {}).get("pbf") and f.get("geometry")]
    parent = {f["properties"]["id"]: f["properties"].get("parent") for f in idx["features"]}
    subdivided = {p for p in parent.values() if p}

    def depth(rid):
        d = 0
        while parent.get(rid) and d < 20:
            rid, d = parent[rid], d + 1
        return d

    def under(rid, top):
        while rid:
            rid = parent.get(rid)
            if rid == top:
                return True
        return False

    def size(f):            # smallest = the one with the smallest bounding box
        g = f["geometry"]
        polys = g["coordinates"] if g["type"] == "MultiPolygon" else [g["coordinates"]]
        a = np.concatenate([np.asarray(p[0]) for p in polys])
        return float(np.ptp(a[:, 0]) * np.ptp(a[:, 1]))

    pts = points if points is not None else _samples(bbox)
    chosen, skipped = [], 0
    for lat, lon in pts:
        if any(_in_poly(lat, lon, f["geometry"]) for f in chosen):
            continue
        cands = [f for f in feats if _in_poly(lat, lon, f["geometry"])]
        tops = [f["properties"]["id"] for f in cands if f["properties"]["id"] in subdivided]
        if tops:
            top = max(tops, key=depth)
            cands = [f for f in cands if f["properties"]["id"] not in subdivided and under(f["properties"]["id"], top)]
        else:
            cands = [f for f in cands if f["properties"]["id"] not in subdivided]
        if not cands:
            skipped += 1        # the sea, or outside every region file
            continue
        chosen.append(min(cands, key=size))
    if skipped and chosen:
        log(f"  ({skipped} of {len(pts)} sample points are in no region file - the sea - and need no map)")
    return chosen or None


def ensure(bbox, log=print, progress=None, max_age_days=120, cells=None) -> list:
    """Make sure the region files covering bbox (or, given, just the small boxes `cells` inside it: a long journey's
    corridor) are downloaded and indexed; returns their folders (empty if that couldn't be done: the caller falls
    back to the servers)."""
    try:
        regs = regions_for(bbox, log, points=_cell_samples(cells) if cells else None)
    except Exception as e:  # noqa: BLE001
        log(f"  Map regions unavailable ({type(e).__name__}: {e}); using the map servers")
        return []
    if not regs:
        log("  No map region file covers this route; using the map servers")
        return []
    out = []
    for f in regs:
        rid = f["properties"]["id"]
        d = os.path.join(cache_root(), rid)
        meta_p = os.path.join(d, "meta.json")
        meta = {}
        if os.path.exists(meta_p):
            with open(meta_p, "r", encoding="utf-8") as fh:
                meta = json.load(fh)
        fresh = meta.get("format") == FORMAT and time.time() - float(meta.get("indexed", 0)) < max_age_days * 86400
        if not fresh:
            os.makedirs(d, exist_ok=True)
            pbf = os.path.join(d, rid + ".osm.pbf")
            if not os.path.exists(pbf) or time.time() - os.path.getmtime(pbf) > max_age_days * 86400:
                log(f"  Downloading the map of {f['properties'].get('name', rid)} (once; Geofabrik)")
                url = f["properties"]["urls"]["pbf"]
                try:
                    _get(url, pbf, log, progress)
                except Exception as e:  # noqa: BLE001
                    # Geofabrik moves files now and then (Nov 2026: the English counties went one folder
                    # deeper and the old addresses redirect to nothing): fetch a fresh index and retry once.
                    log(f"  Map region download failed ({type(e).__name__}); refreshing the regions index")
                    fresh_idx = _region_index(log, force=True)
                    new = [g for g in fresh_idx["features"] if g["properties"].get("id") == rid]
                    url2 = new[0]["properties"]["urls"].get("pbf") if new else None
                    if not url2 or url2 == url:
                        raise
                    f = new[0]
                    _get(url2, pbf, log, progress)
            log(f"  Indexing the map of {f['properties'].get('name', rid)} (once)")
            sd = os.path.join(d, "shards")
            if os.path.isdir(sd):
                for fn in os.listdir(sd):
                    os.remove(os.path.join(sd, fn))
            index_pbf(pbf, d, log)
            meta = {"format": FORMAT, "region": rid, "indexed": time.time(), "source": f["properties"]["urls"]["pbf"]}
            with open(meta_p, "w", encoding="utf-8") as fh:
                json.dump(meta, fh)
        out.append(d)
    return out


# --------------------------------------------------------------------------- answering queries
class LocalOSM:
    """Answers osm._overpass's queries from the shards of the given region folders."""

    def __init__(self, folders, bbox):
        self.folders = folders
        self.bbox = bbox                 # the area the regions were checked to cover
        self._cache = {}

    def covers(self, bbox, frac=0.98):
        s, w, n, e = bbox
        S, W, N, E = self.bbox
        inter = max(0.0, min(n, N) - max(s, S)) * max(0.0, min(e, E) - max(w, W))
        return inter >= frac * max((n - s) * (e - w), 1e-12)

    def _shard(self, i, j):
        key = (i, j)
        if key not in self._cache:
            els = []
            for d in self.folders:
                p = os.path.join(d, "shards", f"{i}_{j}.pkl")
                if os.path.exists(p):
                    with open(p, "rb") as f:
                        els.extend(pickle.load(f))
            self._cache[key] = els
        return self._cache[key]

    def query(self, kind, bbox):
        bit = KIND_BIT[kind]
        s, w, n, e = bbox
        seen = set()
        out = []
        for i in range(math.floor(s / SHARD), math.floor(n / SHARD) + 1):
            for j in range(math.floor(w / SHARD), math.floor(e / SHARD) + 1):
                for el in self._shard(i, j):
                    typ, eid, tags, bits, data, closed = el
                    if not (bits & bit) or (typ, eid) in seen:
                        continue
                    if not self._select(kind, typ, tags):
                        continue
                    if typ == "node":
                        la, lo = data
                        if not (s <= la <= n and w <= lo <= e):
                            continue
                        out.append({"type": "node", "id": eid, "lat": la, "lon": lo, "tags": tags})
                    elif typ == "way":
                        g = data
                        if g[:, 0].max() < s or g[:, 0].min() > n or g[:, 1].max() < w or g[:, 1].min() > e:
                            continue
                        out.append({"type": "way", "id": eid, "tags": tags, "_ll": g, "_closed": closed})
                    else:
                        allp = np.concatenate([gg for _r, gg in data])
                        if allp[:, 0].max() < s or allp[:, 0].min() > n or allp[:, 1].max() < w or allp[:, 1].min() > e:
                            continue
                        out.append({"type": "relation", "id": eid, "tags": tags,
                                    "members": [{"type": "way", "role": r, "_ll": gg} for r, gg in data]})
                    seen.add((typ, eid))
        return {"elements": out}

    @staticmethod
    def _select(kind, typ, t):
        if kind == "lc":
            if typ == "relation":
                return True
            return "landuse" in t or t.get("natural") in LC_NATURAL or t.get("leisure") in LC_LEISURE or t.get("waterway") in LC_WATERWAY
        if kind == "dt":
            return typ == "way" and ("building" in t or t.get("barrier") in DT_BARRIER or "highway" in t
                                     or t.get("railway") in RAILWAYS)
        if kind == "sg":
            return typ == "node" and t.get("highway") == "traffic_signals"
        if kind == "places":
            return typ == "node" and t.get("place") in PLACES and "name" in t
        if kind == "coast":
            return typ == "way" and t.get("natural") == "coastline"
        return False


_active: LocalOSM | None = None


def activate(bbox, log=print, progress=None, cells=None):
    """Called once per build with the whole area the build will ask about (`cells`: choose the regions from these
    small boxes only, e.g. a journey's corridor, whose bounding box spans far more than it needs)."""
    global _active
    folders = ensure(bbox, log, progress, cells=cells)
    _active = LocalOSM(folders, bbox) if folders else None
    return _active is not None


def coastlines(bbox):
    """natural=coastline ways (lat / lon arrays, each in its way's direction: land on the left) that the active regions
    hold round bbox (s, w, n, e), or None without an active region. No coverage check: the coastline is long, and what
    the regions have is enough for the sea near a route (coast.py)."""
    if _active is None:
        return None
    return [el["_ll"] for el in _active.query("coast", bbox)["elements"]]


def answer(kind, bbox):
    """The elements for an osm._overpass query, or None (not covered: ask the servers)."""
    if _active is None or kind not in KIND_BIT:
        return None
    if kind != "places" and not _active.covers(bbox, 0.98):     # place names: what the region has is enough
        return None
    return _active.query(kind, bbox)


if __name__ == "__main__":
    import sys
    la, lo = float(sys.argv[1]), float(sys.argv[2])
    t = time.time()
    print(ensure((la - 0.02, lo - 0.03, la + 0.02, lo + 0.03)), f"{time.time() - t:.0f} s")
