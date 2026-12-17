#!/usr/bin/env python3
"""Street map for the in-ride minimap (HD-2D fork): a crisp road-map picture of the world, drawn
from the local OpenStreetMap index (builder/veloscape_builder/osm_local.py) - no downloads.

    .venv\\Scripts\\python.exe tools\\make_street_map.py <world folder or slug> [...] [--out DIR] [--all]

Writes (into the world folder, or --out):
  streetmap.png           the whole map square at ~1024 px (whole-route view)
  streetmap_mid.png       the same square at ~2.5 m per pixel (4 km / 2 km views)
  streetmap/t_<i>_<j>.png detail tiles at 1 m per pixel, 1024 px = 1024 m, only near the route
                          (1 km / 500 m views)
  streetmap.json          {file, x0, z0, x1, z1, attribution, levels: [{file, x0, z0, x1, z1, mpp}],
                           tiles: {dir, mpp, px, size_m, x0, z0, list: [[i, j], ...]}}
  streetnames.json        {attribution, runs: [[s0, s1, "name"], ...]}: the road the route follows
                          (route distances in metres; name, "name · A537", or just "A537"; unnamed
                          stretches are left out). `--names-only` writes just this file.
x0 / z0 / x1 / z1 are world x / z (the builder's Projection from world.json - for a journey section the journey's
shared plane shifted by its offset, `Projection.from_manifest` - so the map lines up with the route exactly), row 0 =
north (z0), like satellite.json. Journey sections (build_journey.py) get one each as they are built. Tile (i, j) covers
x0 + i * size_m .. + size_m, z0 + j * size_m .. + size_m.

Drawn: land cover (fields, woods, moor, parks, built-up land), water areas, the sea (from the coastline, by
builder/veloscape_builder/coast.py), rivers / canals / streams, buildings, railways, roads by class (motorway ..
lane, tracks and paths dashed). The
route itself is NOT drawn (the game draws it on top). Flat colours, edges anti-aliased by drawing
at 2x and shrinking.
Worlds whose area no indexed map region covers are skipped (it says so).
"""
from __future__ import annotations

import argparse
import json
import math
import os
import struct
import sys
import time
import zlib

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "builder"))

from veloscape_builder import osm_local  # noqa: E402
from veloscape_builder.gpx import Projection  # noqa: E402

ATTRIBUTION = "© OpenStreetMap contributors"
SS = 2                       # supersampling
MARGIN = 1500.0              # metres of map round the route's box (a zoomed view near the edge)
DETAIL_MPP = 1.0
TILE_PX = 1024
DETAIL_REACH = 800.0         # detail tiles within this of the route
MID_MPP = 2.5
MID_MAX = 4096
OVER_PX = 1024

# --------------------------------------------------------------------------- colours
BASE = (238, 239, 228)
LAND = {   # class -> colour, drawn in this order (later on top)
    "farm": (226, 236, 205),
    "heath": (222, 222, 184),
    "rock": (226, 222, 212),
    "grass": (210, 232, 188),
    "scrub": (196, 219, 166),
    "built": (226, 222, 216),
    "industrial": (230, 217, 220),
    "park": (196, 230, 176),
    "cemetery": (186, 214, 182),
    "wood": (160, 203, 145),
    "wetland": (196, 221, 222),
    "water": (160, 199, 232),
}
BUILDING = (205, 193, 181)
BUILDING_EDGE = (176, 163, 150)
WATER = LAND["water"]
WATER_EDGE = (120, 165, 210)
RAIL = (118, 118, 124)

# highway -> (fill, casing, width m, rank); rank decides drawing order and minimum widths
ROADS = {
    "motorway": ((226, 120, 140), (170, 70, 90), 14.0, 9),
    "trunk": ((246, 160, 130), (190, 105, 80), 12.0, 8),
    "primary": ((252, 206, 150), (190, 140, 80), 10.5, 7),
    "secondary": ((246, 240, 170), (168, 160, 100), 9.5, 6),
    "tertiary": ((255, 255, 255), (150, 150, 150), 8.5, 5),
    "unclassified": ((255, 255, 255), (160, 160, 160), 7.0, 4),
    "residential": ((255, 255, 255), (160, 160, 160), 7.0, 4),
    "living_street": ((255, 255, 255), (170, 170, 170), 6.0, 4),
    "road": ((255, 255, 255), (170, 170, 170), 6.0, 4),
    "service": ((255, 255, 255), (175, 175, 175), 4.0, 3),
}
for _k in ("motorway", "trunk", "primary", "secondary", "tertiary"):
    ROADS[_k + "_link"] = (ROADS[_k][0], ROADS[_k][1], ROADS[_k][2] * 0.7, ROADS[_k][3] - 1)
TRACK = ((168, 120, 64), 2.6)
PATHS = {"path", "footway", "bridleway", "cycleway", "steps", "pedestrian"}
PATH = ((210, 110, 100), 1.4)
WATERWAYS = {"river": 10.0, "canal": 10.0, "stream": 2.8}

# per level: minimum widths in pixels (major roads, minor roads, service, track, path, waterway)
LEVEL_MIN = {
    "over": dict(major=2.2, minor=1.2, service=0.0, track=0.0, path=0.0, water=1.0, rail=1.3, buildings=False),
    "mid": dict(major=2.4, minor=1.5, service=1.0, track=1.0, path=0.0, water=1.2, rail=1.5, buildings=True),
    "detail": dict(major=0.0, minor=0.0, service=0.0, track=1.6, path=1.3, water=1.0, rail=2.5, buildings=True),
}


def land_class(t: dict) -> str | None:
    lu = t.get("landuse")
    nat = t.get("natural")
    lei = t.get("leisure")
    if nat == "water" or lu in ("reservoir", "basin") or t.get("water"):
        return "water"
    if nat == "wetland":
        return "wetland"
    if lu == "forest" or nat == "wood":
        return "wood"
    if lu == "cemetery":
        return "cemetery"
    if lei in ("park", "garden", "golf_course", "pitch") or lu in ("recreation_ground", "village_green", "allotments"):
        return "park"
    if lu in ("residential", "garages", "construction", "brownfield"):
        return "built"
    if lu in ("industrial", "commercial", "retail", "railway", "quarry", "landfill", "military"):
        return "industrial"
    if nat == "scrub":
        return "scrub"
    if nat in ("heath", "fell", "moor"):
        return "heath"
    if nat in ("bare_rock", "scree", "shingle", "sand"):
        return "rock"
    if lu in ("grass", "meadow") or nat == "grassland":
        return "grass"
    if lu in ("farmland", "farmyard", "orchard", "vineyard", "plant_nursery", "greenfield"):
        return "farm"
    return None


def join_rings(parts: list) -> list:
    """Join way fragments (Nx2 arrays) end to end into rings."""
    rings, open_ = [], []
    for p in parts:
        if len(p) < 2:
            continue
        if np.allclose(p[0], p[-1]):
            rings.append(p)
        else:
            open_.append(p)
    while open_:
        cur = open_.pop()
        changed = True
        while changed and not np.allclose(cur[0], cur[-1]):
            changed = False
            for k, q in enumerate(open_):
                if np.allclose(cur[-1], q[0]):
                    cur = np.vstack([cur, q[1:]])
                elif np.allclose(cur[-1], q[-1]):
                    cur = np.vstack([cur, q[::-1][1:]])
                elif np.allclose(cur[0], q[-1]):
                    cur = np.vstack([q, cur[1:]])
                elif np.allclose(cur[0], q[0]):
                    cur = np.vstack([q[::-1], cur[1:]])
                else:
                    continue
                open_.pop(k)
                changed = True
                break
        if len(cur) >= 3:
            rings.append(cur)     # closed, or as closed as the region has it
    return rings


class Feature:
    __slots__ = ("kind", "cls", "rings", "holes", "line", "box", "w", "layer", "name")

    def __init__(self, kind, cls, rings=None, holes=None, line=None, w=0.0, layer=0, name=""):
        self.kind, self.cls, self.rings, self.holes, self.line, self.w, self.layer = kind, cls, rings or [], holes or [], line, w, layer
        self.name = name
        pts = np.vstack(self.rings + ([self.line] if self.line is not None else []))
        self.box = (pts[:, 0].min() - w, pts[:, 1].min() - w, pts[:, 0].max() + w, pts[:, 1].max() + w)


def road_label(t: dict) -> str:
    """The street name to show: the name (with the road number after it), else the number (A537)."""
    name = str(t.get("name", "")).strip()
    ref = str(t.get("ref", "")).split(";")[0].strip()
    if name and ref:
        return f"{name} · {ref}"
    return name or ref


def _width_tag(t, default):
    try:
        return float(str(t.get("width", "")).split()[0])
    except (ValueError, IndexError):
        return default


def load_features(proj: Projection, box_xz, log=print):
    """Read the local map index for the world's square; returns a list of Feature (world x / z)."""
    x0, z0, x1, z1 = box_xz
    la_a, lo_a = proj.to_latlon(x0, z1)
    la_b, lo_b = proj.to_latlon(x1, z0)
    bbox = (float(min(la_a, la_b)), float(min(lo_a, lo_b)), float(max(la_a, la_b)), float(max(lo_a, lo_b)))
    idx_p = os.path.join(osm_local.cache_root(), "index-v1.json")
    if not os.path.exists(idx_p):
        log("  no map regions index on disk: skipped")
        return None
    with open(idx_p, "r", encoding="utf-8") as f:
        idx = json.load(f)
    osm_local._region_index = lambda log=None, force=False: idx    # never download
    regs = osm_local.regions_for(bbox, log)
    if not regs:
        log("  no map region covers this area: skipped")
        return None
    folders = []
    for r in regs:
        d = os.path.join(osm_local.cache_root(), r["properties"]["id"])
        if not os.path.isdir(os.path.join(d, "shards")):
            log(f"  map region {r['properties']['id']} is not indexed on this PC: skipped")
            return None
        folders.append(d)
    log(f"  map regions: {', '.join(os.path.basename(d) for d in folders)}")
    db = osm_local.LocalOSM(folders, bbox)

    def xz(ll):
        x, z = proj.to_local(ll[:, 0], ll[:, 1])
        return np.column_stack([x, z])

    feats = []
    for el in db.query("lc", bbox)["elements"]:
        t = el["tags"]
        if el["type"] == "way":
            g = xz(el["_ll"])
            ww = t.get("waterway")
            if ww in WATERWAYS and not el["_closed"]:
                feats.append(Feature("waterway", ww, line=g, w=_width_tag(t, WATERWAYS[ww])))
                continue
            c = land_class(t)
            if c and len(g) >= 3:
                feats.append(Feature("area", c, rings=[g]))
        else:
            c = land_class(t)
            if not c:
                continue
            outer = join_rings([xz(m["_ll"]) for m in el["members"] if m["role"] != "inner"])
            inner = join_rings([xz(m["_ll"]) for m in el["members"] if m["role"] == "inner"])
            if outer:
                feats.append(Feature("area", c, rings=outer, holes=inner))
    # The sea (9 Dec 2026): OpenStreetMap has only its edge, the coastline; builder/veloscape_builder/coast.py makes
    # the sea's polygons for a box a little bigger than the map (so their box edges stay off the picture).
    pad = 200.0
    sb = (x0 - pad, z0 - pad, x1 + pad, z1 + pad)
    la_s, lo_s = proj.to_latlon(np.array([sb[0], sb[2]]), np.array([sb[3], sb[1]]))
    cb = (float(la_s.min()), float(lo_s.min()), float(la_s.max()), float(lo_s.max()))
    coast = [xz(el["_ll"]) for el in db.query("coast", cb)["elements"]]
    if coast:
        from veloscape_builder.coast import sea_rings
        seas = sea_rings(coast, sb)
        for outer, holes in seas:
            feats.append(Feature("area", "water", rings=[outer], holes=holes))
        log(f"  sea: {len(seas)} area(s) from {len(coast)} coastline ways")
    for el in db.query("dt", bbox)["elements"]:
        t = el["tags"]
        g = xz(el["_ll"])
        try:
            layer = int(t.get("layer", 0))
        except ValueError:
            layer = 0
        if "building" in t and el["_closed"] and len(g) >= 4:
            feats.append(Feature("building", "b", rings=[g]))
        elif t.get("railway") in osm_local.RAILWAYS:
            if t.get("railway") != "disused" and t.get("tunnel") in (None, "no"):
                feats.append(Feature("rail", t["railway"], line=g, w=4.0, layer=layer))
        elif "highway" in t and t.get("area") != "yes":
            h = t["highway"]
            if t.get("tunnel") not in (None, "no"):
                continue
            if h in ROADS:
                feats.append(Feature("road", h, line=g, w=ROADS[h][2], layer=layer, name=road_label(t)))
            elif h == "track":
                feats.append(Feature("track", h, line=g, w=TRACK[1], layer=layer, name=road_label(t)))
            elif h in PATHS:
                feats.append(Feature("path", h, line=g, w=PATH[1], layer=layer))
    log(f"  {len(feats)} map features")
    return feats


# --------------------------------------------------------------------------- drawing
def _dashes(pts, on, off):
    """Split a pixel polyline into dash pieces."""
    out, cur, left, drawing = [], [tuple(pts[0])], on, True
    for a, b in zip(pts[:-1], pts[1:]):
        seg = b - a
        L = float(np.hypot(*seg))
        pos = 0.0
        while L - pos > left:
            pos += left
            p = tuple(a + seg * (pos / L))
            if drawing:
                cur.append(p)
                out.append(cur)
            cur = [p]
            drawing = not drawing
            left = off if not drawing else on
        left -= L - pos
        if drawing:
            cur.append(tuple(b))
    if drawing and len(cur) >= 2:
        out.append(cur)
    return out


def render(feats, x0, z0, w_px, h_px, mpp, level):
    """Draw the features into an image of w_px x h_px covering x0.., z0.. at mpp metres / px."""
    lm = LEVEL_MIN[level]
    k = SS / mpp
    W, H = w_px * SS, h_px * SS
    x1, z1 = x0 + w_px * mpp, z0 + h_px * mpp
    img = Image.new("RGB", (W, H), BASE)
    dr = ImageDraw.Draw(img)
    vis = [f for f in feats if f.box[2] >= x0 and f.box[0] <= x1 and f.box[3] >= z0 and f.box[1] <= z1]

    def P(a):
        return np.column_stack([(a[:, 0] - x0) * k, (a[:, 1] - z0) * k])

    def flat(a):
        return [tuple(p) for p in P(a)]

    def wpx(width_m, minpx):
        return max(width_m * k, minpx * SS)

    # land cover: per class a mask (outer rings on, holes off), then filled in order
    order = list(LAND.keys())
    by = {c: [] for c in order}
    for f in vis:
        if f.kind == "area":
            by[f.cls].append(f)
    for c in order:
        if not by[c]:
            continue
        mask = Image.new("L", (W, H), 0)
        md = ImageDraw.Draw(mask)
        for f in by[c]:
            for r in f.rings:
                if len(r) >= 3:
                    md.polygon(flat(r), fill=255)
            for r in f.holes:
                if len(r) >= 3:
                    md.polygon(flat(r), fill=0)
        img.paste(LAND[c], (0, 0), mask)
        if c == "water":
            for f in by[c]:
                for r in f.rings:
                    if len(r) >= 3:
                        dr.line(flat(np.vstack([r, r[:1]])), fill=WATER_EDGE, width=max(1, int(SS * 0.8)))
    # waterways
    for f in vis:
        if f.kind == "waterway":
            dr.line(flat(f.line), fill=WATER, width=max(1, int(round(wpx(f.w, lm["water"])))), joint="curve")
    # buildings
    if lm["buildings"]:
        for f in vis:
            if f.kind == "building":
                pts = flat(f.rings[0])
                dr.polygon(pts, fill=BUILDING, outline=BUILDING_EDGE if mpp <= 1.5 else None)
    # paths and tracks (under the roads)
    for f in vis:
        if f.kind == "path" and lm["path"] > 0:
            wd = max(1, int(round(wpx(f.w, lm["path"]))))
            for d in _dashes(P(f.line), 5.0 * SS, 3.5 * SS):
                dr.line(d, fill=PATH[0], width=wd)
        elif f.kind == "track" and lm["track"] > 0:
            wd = max(1, int(round(wpx(f.w, lm["track"]))))
            for d in _dashes(P(f.line), 8.0 * SS, 4.0 * SS):
                dr.line(d, fill=TRACK[0], width=wd)
    # roads: casings of every road at a layer, then fills, lowest rank first
    roads = [f for f in vis if f.kind in ("road", "rail")]
    for layer in sorted({f.layer for f in roads} or {0}):
        lay = [f for f in roads if f.layer == layer]
        lay.sort(key=lambda f: ROADS[f.cls][3] if f.kind == "road" else 3.5)
        sizes = {}
        for f in lay:
            if f.kind == "rail":
                continue
            fill, case, wm, rank = ROADS[f.cls]
            minpx = lm["major"] if rank >= 6 else (lm["minor"] if rank >= 4 else lm["service"])
            if minpx <= 0 and wm * k < 0.8 * SS:
                continue
            w = wpx(wm, minpx)
            edge = max(SS * 0.9, w * 0.14)
            sizes[id(f)] = (w, edge)
            dr.line(flat(f.line), fill=case, width=max(1, int(round(w + 2 * edge))), joint="curve")
        for f in lay:
            if f.kind == "rail":
                w = max(1, int(round(wpx(f.w, lm["rail"]))))
                pts = P(f.line)
                dr.line([tuple(p) for p in pts], fill=RAIL, width=w, joint="curve")
                if mpp <= 3.0:
                    for d in _dashes(pts, 9.0 * SS, 9.0 * SS):
                        dr.line(d, fill=(250, 250, 250), width=max(1, w // 3))
                continue
            if id(f) not in sizes:
                continue
            w, _e = sizes[id(f)]
            dr.line(flat(f.line), fill=ROADS[f.cls][0], width=max(1, int(round(w))), joint="curve")
    return img.resize((w_px, h_px), Image.BOX)


# --------------------------------------------------------------------------- world
def read_route_xz(world_dir, manifest):
    with open(os.path.join(world_dir, manifest["route"]["file"]), "rb") as f:
        n = struct.unpack("<I", f.read(4))[0]
        raw = zlib.decompress(f.read())
    arr = np.frombuffer(raw[:n], dtype="<f4").reshape(-1, int(manifest["route"].get("stride", 8)))
    return arr[:, [0, 2]].astype(np.float64)


NAME_REACH = 15.0      # metres: a way this near the route can be the one it follows...
NAME_COS = 0.8         # ...if it runs within ~37 deg of the route's direction there
NAME_MIN_RUN = 40.0    # shorter runs (junctions, a crossing road caught at an angle) take the run before


def street_names(feats, route):
    """Runs [[s0, s1, name]] of the road the route follows (no unnamed runs). route: N x 8 floats."""
    from scipy.spatial import cKDTree
    xz = route[:, [0, 2]].astype(np.float64)
    s = route[:, 7].astype(np.float64)
    labels = [""]
    lab_ix = {"": 0}
    pts, dirs, lab = [], [], []
    for f in feats:
        if f.kind not in ("road", "track") or f.line is None or len(f.line) < 2:
            continue
        li = lab_ix.setdefault(f.name, len(labels))
        if li == len(labels):
            labels.append(f.name)
        a, b = f.line[:-1], f.line[1:]
        seg = b - a
        L = np.hypot(seg[:, 0], seg[:, 1])
        for k in np.nonzero(L > 0.01)[0]:
            n = max(1, int(L[k] / 3.0))
            t = (np.arange(n) + 0.5) / n
            pts.append(a[k] + seg[k] * t[:, None])
            dirs.append(np.repeat((seg[k] / L[k])[None, :], n, 0))
            lab.append(np.full(n, li))
    if not pts:
        return []
    P, D, LB = np.vstack(pts), np.vstack(dirs), np.concatenate(lab)
    tree = cKDTree(P)
    h = np.gradient(xz, axis=0)
    h /= np.maximum(np.hypot(h[:, 0], h[:, 1]), 1e-9)[:, None]
    dist, idx = tree.query(xz, k=16, distance_upper_bound=NAME_REACH)
    out = np.full(len(xz), -1)
    for i in range(len(xz)):
        best = None
        for d, j in zip(dist[i], idx[i]):
            if not np.isfinite(d):
                break
            if abs(float(D[j] @ h[i])) >= NAME_COS:
                best = LB[j]
                break                 # results come nearest first
        out[i] = 0 if best is None else best
    # runs, then fold short ones into the run before (or after, at the start)
    def runs_of(a):
        r, st = [], 0
        for i in range(1, len(a) + 1):
            if i == len(a) or a[i] != a[st]:
                r.append([st, i - 1, int(a[st])])
                st = i
        return r
    for _ in range(200):           # the shortest run first, one at a time, until none is short
        r = runs_of(out)
        if len(r) < 2:
            break
        k = min(range(len(r)), key=lambda q: s[r[q][1]] - s[r[q][0]])
        i0, i1, v = r[k]
        if s[i1] - s[i0] >= NAME_MIN_RUN:
            break
        out[i0:i1 + 1] = r[k - 1][2] if k > 0 else r[k + 1][2]
    res = []
    for i0, i1, v in runs_of(out):
        if labels[v]:
            s1 = float(s[min(i1 + 1, len(s) - 1)])
            res.append([round(float(s[i0]), 1), round(s1, 1), labels[v]])
    # the same street with and without its road number on some of its ways: one run, with the number
    merged = []
    for r in res:
        if merged and merged[-1][1] >= r[0] - 0.5 and merged[-1][2].split(" · ")[0] == r[2].split(" · ")[0]:
            if len(r[2]) > len(merged[-1][2]):
                merged[-1][2] = r[2]
            merged[-1][1] = r[1]
        else:
            merged.append(list(r))
    return merged


def read_route(world_dir, manifest):
    with open(os.path.join(world_dir, manifest["route"]["file"]), "rb") as f:
        n = struct.unpack("<I", f.read(4))[0]
        raw = zlib.decompress(f.read())
    return np.frombuffer(raw[:n], dtype="<f4").reshape(-1, int(manifest["route"].get("stride", 8)))


def make(world_dir, out_dir=None, log=print, detail=True, names_only=False):
    t0 = time.time()
    with open(os.path.join(world_dir, "world.json"), "r", encoding="utf-8") as f:
        manifest = json.load(f)
    out_dir = out_dir or world_dir
    proj = Projection.from_manifest(manifest)   # a journey section: the journey's one plane, shifted (gpx.Projection)
    xz = read_route_xz(world_dir, manifest)
    mn, mx = xz.min(0), xz.max(0)
    ctr = (mn + mx) / 2
    half = float(max(mx - mn)) / 2 * 1.12 + MARGIN
    half = math.ceil(half / 64.0) * 64.0
    X0, Z0, X1, Z1 = ctr[0] - half, ctr[1] - half, ctr[0] + half, ctr[1] + half
    side = 2 * half
    feats = load_features(proj, (X0, Z0, X1, Z1), log)
    if feats is None:
        return None
    os.makedirs(out_dir, exist_ok=True)
    runs = street_names(feats, read_route(world_dir, manifest))
    with open(os.path.join(out_dir, "streetnames.json"), "w", encoding="utf-8") as f:
        json.dump({"attribution": ATTRIBUTION, "runs": runs}, f, ensure_ascii=False)
    named = sum(r[1] - r[0] for r in runs)
    log(f"  street names: {len(runs)} runs, {named / 1000:.1f} of {float(manifest['route']['length']) / 1000:.1f} km named")
    if names_only:
        return runs
    levels = []
    over = render(feats, X0, Z0, OVER_PX, OVER_PX, side / OVER_PX, "over")
    over.save(os.path.join(out_dir, "streetmap.png"), optimize=True)
    levels.append({"file": "streetmap.png", "x0": X0, "z0": Z0, "x1": X1, "z1": Z1, "mpp": side / OVER_PX})
    mid_px = int(min(MID_MAX, math.ceil(side / MID_MPP)))
    mid = render(feats, X0, Z0, mid_px, mid_px, side / mid_px, "mid")
    mid.save(os.path.join(out_dir, "streetmap_mid.png"), optimize=True)
    levels.append({"file": "streetmap_mid.png", "x0": X0, "z0": Z0, "x1": X1, "z1": Z1, "mpp": side / mid_px})
    log(f"  overview {OVER_PX} px, mid {mid_px} px ({side / mid_px:.2f} m/px), {time.time() - t0:.1f} s")
    tiles = []
    size_m = TILE_PX * DETAIL_MPP
    if detail:
        from scipy.spatial import cKDTree
        tree = cKDTree(xz[::3])
        nt = int(math.ceil(side / size_m))
        tdir = os.path.join(out_dir, "streetmap")
        os.makedirs(tdir, exist_ok=True)
        for j in range(nt):
            for i in range(nt):
                tx, tz = X0 + i * size_m, Z0 + j * size_m
                c = (tx + size_m / 2, tz + size_m / 2)
                d, _ = tree.query(c)
                if d > DETAIL_REACH + size_m * 0.7072:
                    continue
                # nearest route point to the tile's rectangle
                pts = xz[::3]
                dx = np.maximum(np.maximum(tx - pts[:, 0], pts[:, 0] - (tx + size_m)), 0)
                dz = np.maximum(np.maximum(tz - pts[:, 1], pts[:, 1] - (tz + size_m)), 0)
                if np.hypot(dx, dz).min() > DETAIL_REACH:
                    continue
                im = render(feats, tx, tz, TILE_PX, TILE_PX, DETAIL_MPP, "detail")
                im.save(os.path.join(tdir, f"t_{i}_{j}.png"), optimize=True)
                tiles.append([i, j])
        log(f"  {len(tiles)} detail tiles, {time.time() - t0:.1f} s")
    meta = {"file": "streetmap.png", "x0": X0, "z0": Z0, "x1": X1, "z1": Z1, "attribution": ATTRIBUTION,
            "levels": levels,
            "tiles": {"dir": "streetmap", "mpp": DETAIL_MPP, "px": TILE_PX, "size_m": size_m, "x0": X0, "z0": Z0,
                      "list": tiles}}
    with open(os.path.join(out_dir, "streetmap.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False)
    return meta


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("worlds", nargs="*")
    ap.add_argument("--out", help="write here instead of the world folder (one world: this folder; several: a sub-folder each)")
    ap.add_argument("--all", action="store_true", help="every world in worlds/")
    ap.add_argument("--no-detail", action="store_true")
    ap.add_argument("--names-only", action="store_true", help="only (re)write streetnames.json")
    a = ap.parse_args()
    wroot = os.path.join(ROOT, "worlds")
    names = a.worlds
    if a.all:
        names = sorted(d for d in os.listdir(wroot) if os.path.exists(os.path.join(wroot, d, "world.json")))
    for name in names:
        path = name if os.path.isdir(name) else os.path.join(wroot, name)
        slug = os.path.basename(os.path.normpath(path))
        print(f"{slug}:")
        out = None
        if a.out:
            out = a.out if len(names) == 1 else os.path.join(a.out, slug)
        make(path, out, detail=not a.no_detail, names_only=a.names_only)


if __name__ == "__main__":
    main()
