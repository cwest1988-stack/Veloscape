"""Tests for the full British region table, data/regions_gb.json (V-011, docs/british_regions.md S1 / S10.2). Plain
asserts, no pytest:

    python -I -B builder/tests/test_regions.py

Named places resolve to their expected regions; a few village palettes; every UK Top 100 climb start and summit and
every world origin under worlds/ (the main checkout's, when this is a worktree) resolves to a named region, never a
national fallback; places abroad are not British; and table sanity. Prints one line per test; exit code 1 on a
failure."""
from __future__ import annotations

import glob
import json
import os
import sys
import time
import traceback

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import numpy as np  # noqa: E402

from veloscape_builder import regions as R  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TABLE = R.load(R.TABLE_FILE)
with open(R.TABLE_FILE, encoding="utf-8") as _f:
    DATA = json.load(_f)

# (name, lat, lon, expected region id, or a tuple of ids where the place sits on a drawn line)
PLACES = [
    # County Durham, the North Pennines and the North East (the C2C's eastern half)
    ("Stanhope", 54.748, -2.004, "north_pennines"),
    ("St John's Chapel", 54.735, -2.178, "north_pennines"),
    ("Rookhope", 54.776, -2.095, "north_pennines"),
    ("Allenheads", 54.804, -2.218, "north_pennines"),
    ("Nenthead", 54.790, -2.338, "north_pennines"),
    ("Garrigill", 54.770, -2.405, "north_pennines"),
    ("Alston", 54.811, -2.439, "north_pennines"),
    ("Blanchland", 54.849, -2.054, "north_pennines"),
    ("Middleton-in-Teesdale", 54.625, -2.082, "teesdale"),
    ("Barnard Castle", 54.543, -1.925, "teesdale"),
    ("Consett", 54.854, -1.833, "durham_coalfield"),
    ("Stanley", 54.868, -1.698, "durham_coalfield"),
    ("Durham", 54.776, -1.575, "durham_coalfield"),
    ("Chester-le-Street", 54.858, -1.574, "durham_coalfield"),
    ("Bishop Auckland", 54.663, -1.677, "durham_coalfield"),
    ("Washington", 54.900, -1.520, "durham_coalfield"),
    ("Sunderland", 54.906, -1.383, "durham_coalfield"),
    ("Newcastle", 54.978, -1.614, "durham_coalfield"),
    ("South Shields", 54.999, -1.432, "durham_coalfield"),
    ("Ashington", 55.181, -1.566, "durham_coalfield"),
    ("Seaham", 54.839, -1.341, "durham_magnesian_coast"),
    ("Easington Colliery", 54.785, -1.322, "durham_magnesian_coast"),
    ("Peterlee", 54.760, -1.336, "durham_magnesian_coast"),
    ("Hartlepool", 54.686, -1.212, "durham_magnesian_coast"),
    ("Darlington", 54.523, -1.553, "eastern_brick_lowlands"),
    ("Middlesbrough", 54.576, -1.235, "eastern_brick_lowlands"),
    ("Hexham", 54.971, -2.101, "northumberland"),
    ("Haltwhistle", 54.970, -2.458, "northumberland"),
    ("Kielder", 55.234, -2.583, "northumberland"),
    ("Otterburn", 55.233, -2.179, "northumberland"),
    ("Alnwick", 55.413, -1.706, "northumberland"),
    ("Berwick-upon-Tweed", 55.771, -2.007, "northumberland"),
    # Cumbria (the C2C's western half)
    ("Whitehaven", 54.549, -3.587, "west_cumbria"),
    ("Workington", 54.643, -3.544, "west_cumbria"),
    ("Barrow-in-Furness", 54.111, -3.228, "west_cumbria"),
    ("Keswick", 54.601, -3.134, "lake_district"),
    ("Braithwaite", 54.603, -3.192, "lake_district"),
    ("Ambleside", 54.433, -2.962, "lake_district"),
    ("Coniston", 54.369, -3.075, "lake_district"),
    ("Shap", 54.531, -2.683, ("lake_district", "eden_valley")),
    ("Penrith", 54.664, -2.752, "eden_valley"),
    ("Penruddock", 54.640, -2.884, "eden_valley"),             # farmed plateau below 300 m
    ("Mungrisdale", 54.669, -3.003, "lake_district"),
    ("Threlkeld", 54.619, -3.054, "lake_district"),
    ("Langwathby", 54.694, -2.664, "eden_valley"),
    ("Melmerby", 54.728, -2.594, "eden_valley"),
    ("Appleby", 54.578, -2.489, "eden_valley"),
    ("Carlisle", 54.892, -2.934, "eden_valley"),
    ("Kendal", 54.328, -2.745, "kendal_limestone"),
    ("Ulverston", 54.193, -3.093, "kendal_limestone"),
    ("Sedbergh", 54.323, -2.528, "yorkshire_dales"),
    # Yorkshire Dales, Bowland, the South Pennines and the Peak District
    ("Hawes", 54.304, -2.198, "yorkshire_dales"),
    ("Reeth", 54.388, -1.943, "yorkshire_dales"),
    ("Grassington", 54.071, -1.998, "yorkshire_dales"),
    ("Settle", 54.068, -2.277, "yorkshire_dales"),
    ("Clitheroe", 53.871, -2.393, "bowland"),
    ("Dunsop Bridge", 53.945, -2.519, "bowland"),
    ("Skipton", 53.962, -2.017, "pennine_gritstone"),
    ("Haworth", 53.830, -1.957, "pennine_gritstone"),
    ("Hebden Bridge", 53.742, -2.012, "pennine_gritstone"),
    ("Halifax", 53.725, -1.863, "pennine_gritstone"),
    ("Huddersfield", 53.645, -1.785, "pennine_gritstone"),
    ("Holmfirth", 53.570, -1.787, "pennine_gritstone"),
    ("Glossop", 53.443, -1.949, "pennine_gritstone"),
    ("Edale", 53.366, -1.816, "pennine_gritstone"),
    ("Sheffield", 53.381, -1.470, "eastern_brick_lowlands"),   # brick coal-measure towns
    ("Chesterfield", 53.235, -1.421, "eastern_brick_lowlands"),
    ("Barnsley", 53.553, -1.479, "eastern_brick_lowlands"),
    ("Leeds", 53.797, -1.548, "eastern_brick_lowlands"),
    ("Stocksbridge", 53.479, -1.588, "pennine_gritstone"),
    ("Bradford", 53.795, -1.759, "pennine_gritstone"),
    ("Matlock", 53.138, -1.556, "pennine_gritstone"),
    ("Bollington", 53.297, -2.097, "pennine_gritstone"),      # Kerridge stone
    ("Ashbourne", 53.016, -1.731, "west_midlands_marches"),
    ("Castleton", 53.344, -1.776, ("white_peak", "pennine_gritstone")),
    ("Buxton", 53.259, -1.911, "white_peak"),
    ("Tideswell", 53.277, -1.772, "white_peak"),
    ("Bakewell", 53.214, -1.676, "white_peak"),
    ("Hartington", 53.140, -1.810, "white_peak"),
    ("Leek", 53.105, -2.023, "north_staffs_edge"),
    ("Mow Cop", 53.114, -2.215, "north_staffs_edge"),
    # Cheshire and Lancashire
    ("Chester", 53.190, -2.891, "lancashire_cheshire_plain"),
    ("Knutsford", 53.303, -2.372, "lancashire_cheshire_plain"),
    ("Northwich", 53.259, -2.518, "lancashire_cheshire_plain"),
    ("Crewe", 53.099, -2.441, "lancashire_cheshire_plain"),
    ("Nantwich", 53.067, -2.522, "lancashire_cheshire_plain"),
    ("Lymm", 53.381, -2.476, "lancashire_cheshire_plain"),
    ("Warrington", 53.390, -2.597, "lancashire_cheshire_plain"),
    ("Preston", 53.763, -2.703, "lancashire_cheshire_plain"),
    ("Macclesfield", 53.259, -2.126, "lancashire_cheshire_plain"),
    ("Morecambe", 54.070, -2.864, "lancashire_cheshire_plain"),
    ("Lancaster", 54.047, -2.801, "bowland"),                  # sandstone city
    # North Wales
    ("Llangollen", 52.970, -3.171, "clwyd_wrexham"),
    ("Ruthin", 53.115, -3.311, "clwyd_wrexham"),
    ("Denbigh", 53.184, -3.418, "clwyd_wrexham"),
    ("Mold", 53.167, -3.141, "clwyd_wrexham"),
    ("Wrexham", 53.046, -2.993, "clwyd_wrexham"),
    ("Llanberis", 53.118, -4.130, "north_wales_slate"),
    ("Bethesda", 53.181, -4.058, "north_wales_slate"),
    ("Caernarfon", 53.140, -4.273, "north_wales_slate"),
    ("Betws-y-Coed", 53.093, -3.800, "north_wales_slate"),
    ("Blaenau Ffestiniog", 52.994, -3.939, "north_wales_slate"),
    ("Dolgellau", 52.743, -3.885, "north_wales_slate"),
    ("Llandudno", 53.324, -3.828, "north_wales_slate"),
    # Mid and South Wales
    ("Aberystwyth", 52.415, -4.083, "mid_west_wales"),
    ("Rhayader", 52.302, -3.510, "mid_west_wales"),
    ("Llandovery", 51.995, -3.797, "mid_west_wales"),
    ("Newtown", 52.513, -3.313, "mid_west_wales"),
    ("Welshpool", 52.660, -3.147, "west_midlands_marches"),   # Severn valley brick
    ("Montgomery", 52.562, -3.149, "west_midlands_marches"),
    ("Merthyr Tydfil", 51.748, -3.378, "south_wales_valleys"),
    ("Cardiff", 51.481, -3.179, "south_wales_valleys"),
    ("Swansea", 51.621, -3.944, "south_wales_valleys"),
    ("Tenby", 51.673, -4.703, "pembrokeshire"),
    ("St Davids", 51.882, -5.266, "pembrokeshire"),
    ("Fishguard", 51.994, -4.976, "pembrokeshire"),
    # Somerset and the South West
    ("Cheddar", 51.277, -2.776, "mendip"),
    ("Priddy", 51.258, -2.681, "mendip"),
    ("Burrowbridge", 51.070, -2.913, "somerset_levels"),
    ("Westonzoyland", 51.108, -2.926, "somerset_levels"),
    ("Taunton", 51.015, -3.103, "somerset_lias_ham"),
    ("Bristol", 51.454, -2.588, "somerset_lias_ham"),
    ("Frome", 51.228, -2.320, "somerset_lias_ham"),
    ("Yeovil", 50.942, -2.633, "somerset_lias_ham"),
    ("Truro", 50.263, -5.051, "cornwall"),
    ("Penzance", 50.118, -5.537, "cornwall"),
    ("Bodmin", 50.471, -4.719, "cornwall"),
    ("Hugh Town, Scilly", 49.914, -6.315, "cornwall"),
    ("Princetown", 50.544, -3.991, "dartmoor"),
    ("Widecombe-in-the-Moor", 50.576, -3.811, "dartmoor"),
    ("Exeter", 50.718, -3.534, "devon_exmoor"),
    ("Barnstaple", 51.080, -4.058, "devon_exmoor"),
    ("Lynton", 51.230, -3.835, "devon_exmoor"),
    ("Plymouth", 50.375, -4.143, "devon_exmoor"),
    # Southern and eastern England
    ("Corfe Castle", 50.639, -2.056, "purbeck_portland"),
    ("Swanage", 50.609, -1.958, "purbeck_portland"),
    ("Salisbury", 51.069, -1.795, "chalk_downland"),
    ("Winchester", 51.063, -1.308, "chalk_downland"),
    ("Marlborough", 51.420, -1.729, "chalk_downland"),
    ("Wendover", 51.762, -0.742, "chalk_downland"),
    ("Bourton-on-the-Water", 51.885, -1.758, "cotswolds"),
    ("Stow-on-the-Wold", 51.930, -1.723, "cotswolds"),
    ("Cirencester", 51.718, -1.968, "cotswolds"),
    ("Chipping Campden", 52.050, -1.780, "cotswolds"),
    ("Tunbridge Wells", 51.132, 0.263, "weald_kent_sussex"),
    ("Canterbury", 51.280, 1.079, "weald_kent_sussex"),
    ("London", 51.507, -0.128, "london_thames_basin"),
    ("Oxford", 51.752, -1.258, "london_thames_basin"),
    ("Reading", 51.454, -0.973, "london_thames_basin"),
    ("Norwich", 52.630, 1.297, "east_anglia"),
    ("Cambridge", 52.205, 0.122, "east_anglia"),
    ("Ipswich", 52.059, 1.155, "east_anglia"),
    ("Stamford", 52.652, -0.480, "limestone_ironstone_belt"),
    ("Oakham", 52.670, -0.729, "limestone_ironstone_belt"),
    ("Northampton", 52.237, -0.894, "limestone_ironstone_belt"),
    ("Lincoln", 53.231, -0.538, ("eastern_brick_lowlands", "limestone_ironstone_belt")),   # on the Lincoln Edge tongue
    ("York", 53.960, -1.082, "eastern_brick_lowlands"),
    ("Hull", 53.745, -0.336, "eastern_brick_lowlands"),
    ("Nottingham", 52.954, -1.158, "eastern_brick_lowlands"),
    ("Boston", 52.977, -0.027, "eastern_brick_lowlands"),
    ("Birmingham", 52.480, -1.903, "west_midlands_marches"),
    ("Shrewsbury", 52.708, -2.754, "west_midlands_marches"),
    ("Ludlow", 52.367, -2.718, "west_midlands_marches"),
    ("Hereford", 52.056, -2.716, "west_midlands_marches"),
    ("Whitby", 54.486, -0.615, "north_york_moors"),
    ("Helmsley", 54.246, -1.062, "north_york_moors"),
    ("Goathland", 54.400, -0.722, "north_york_moors"),
    # Scotland
    ("Hawick", 55.422, -2.787, "scottish_borders_galloway"),
    ("Moffat", 55.333, -3.441, "scottish_borders_galloway"),
    ("Dumfries", 55.070, -3.605, "scottish_borders_galloway"),
    ("Peebles", 55.652, -3.189, "scottish_borders_galloway"),
    ("Edinburgh", 55.953, -3.188, "central_belt_fife_angus"),
    ("Glasgow", 55.861, -4.251, "central_belt_fife_angus"),
    ("Stirling", 56.117, -3.937, "central_belt_fife_angus"),
    ("Perth", 56.396, -3.437, "central_belt_fife_angus"),
    ("Dundee", 56.462, -2.970, "central_belt_fife_angus"),
    ("Aberdeen", 57.150, -2.094, "north_east_scotland"),
    ("Ballater", 57.049, -3.038, "north_east_scotland"),
    ("Elgin", 57.649, -3.318, "north_east_scotland"),
    ("Braemar", 57.006, -3.398, "highlands_islands"),
    ("Aviemore", 57.195, -3.829, "highlands_islands"),
    ("Inverness", 57.478, -4.224, "highlands_islands"),
    ("Fort William", 56.820, -5.105, "highlands_islands"),
    ("Portree", 57.413, -6.196, "highlands_islands"),
    ("Stornoway", 58.209, -6.389, "highlands_islands"),
    ("Kirkwall", 58.981, -2.960, "highlands_islands"),
    ("Lerwick", 60.155, -1.145, "highlands_islands"),
    # Northern Ireland and the Isle of Man
    ("Belfast", 54.597, -5.930, "northern_ireland"),
    ("Derry", 54.997, -7.309, "northern_ireland"),
    ("Enniskillen", 54.344, -7.632, "northern_ireland"),
    ("Newry", 54.176, -6.340, "northern_ireland"),
    ("Douglas", 54.150, -4.482, "isle_of_man"),
    ("Ramsey", 54.322, -4.383, "isle_of_man"),
]

# Village main finish expected from palette() (S10.2): a fixed, place-seeded draw, never the route seed. alt is the
# height of the village centre (m, rounded), as find_settlements gives it: above the region's wall line the stone
# finish counts 1.5 x.
PALETTE_PLACES = [
    ("Sunderland", 54.906, -1.383, 30, R.FIN_RED),
    ("Seaham", 54.839, -1.341, 40, R.FIN_RED),
    ("Consett", 54.854, -1.833, 265, R.FIN_RED),
    ("Stanhope", 54.748, -2.004, 200, R.FIN_STONE),
    ("Alston", 54.811, -2.439, 290, R.FIN_STONE),
    ("Bourton-on-the-Water", 51.885, -1.758, 130, R.FIN_STONE),
    ("Penrith", 54.664, -2.752, 140, R.FIN_STONE, "town"),       # red sandstone (the red-brick models in the game)
    ("Appleby", 54.578, -2.489, 135, R.FIN_STONE),
]
# The look outside every settlement (S2 region_default): the region's leading finish and stone, never a draw.
DEFAULTS = [
    ("north_pennines", R.FIN_STONE, "sand"), ("cornwall", R.FIN_STONE, "granite"), ("bowland", R.FIN_STONE, "grit"),
    ("eden_valley", R.FIN_STONE, "redsand"), ("east_anglia", R.FIN_RED, "lime"),
    ("lake_district", R.FIN_STONE, "slate"), ("cotswolds", R.FIN_STONE, "cots"),
    ("durham_coalfield", R.FIN_RED, "sand"), ("chalk_downland", R.FIN_RED, "lime"),
    ("scottish_borders_galloway", R.FIN_STONE, "whin"),
]

ABROAD = [
    ("Dublin", 53.350, -6.260),
    ("Dundalk", 54.000, -6.405),
    ("Letterkenny", 54.950, -7.733),
    ("Calais", 50.951, 1.858),
    ("Boulogne-sur-Mer", 50.726, 1.614),
    ("Dunkirk", 51.034, 2.377),
    ("Cherbourg", 49.640, -1.616),
]

REQUIRED = (
    "cornwall", "dartmoor", "devon_exmoor", "somerset_lias_ham", "somerset_levels", "purbeck_portland",
    "chalk_downland", "cotswolds", "weald_kent_sussex", "london_thames_basin", "east_anglia",
    "limestone_ironstone_belt", "eastern_brick_lowlands", "west_midlands_marches", "lancashire_cheshire_plain",
    "north_staffs_edge", "pennine_gritstone", "white_peak", "bowland", "yorkshire_dales", "north_pennines", "teesdale",
    "durham_coalfield", "durham_magnesian_coast", "northumberland", "north_york_moors", "eden_valley", "west_cumbria",
    "kendal_limestone", "lake_district", "scottish_borders_galloway", "central_belt_fife_angus", "north_east_scotland",
    "highlands_islands", "north_wales_slate", "clwyd_wrexham", "mid_west_wales", "south_wales_valleys",
    "pembrokeshire", "northern_ireland", "isle_of_man")
UPLAND_GRASS = ("north_pennines", "teesdale", "yorkshire_dales", "lake_district", "bowland", "north_wales_slate",
                "mid_west_wales")


def _ids(idx) -> list:
    return [TABLE.regions[int(i)]["id"] if int(i) >= 0 else None for i in np.ravel(idx)]


def _worlds_dir() -> str:
    """worlds/ of this checkout, or of the main checkout when this is a git worktree (.worktrees/<name>)."""
    here = os.path.join(ROOT, "worlds")
    if glob.glob(os.path.join(here, "*", "world.json")):
        return here
    parent = os.path.dirname(ROOT)
    if os.path.basename(parent) == ".worktrees":
        return os.path.join(os.path.dirname(parent), "worlds")
    return here


def _world_origins() -> list:
    wd = _worlds_dir()
    files = sorted(glob.glob(os.path.join(wd, "*", "world.json")) + glob.glob(os.path.join(wd, "*", "*", "world.json")))
    out = []
    for fn in files:
        with open(fn, encoding="utf-8-sig") as f:
            o = json.load(f).get("origin") or {}
        if "lat" in o and "lon" in o:
            out.append((os.path.relpath(os.path.dirname(fn), wd).replace(os.sep, "/"), float(o["lat"]), float(o["lon"])))
    return out


def _snapped_anchor(lat: float, lon: float) -> str:
    """The anchor find_settlements writes for a settlement without map buildings (centre snapped to 0.002 deg)."""
    return f"{int(round(lat / 0.002)) * 0.002 + 0.0:.3f}|{int(round(lon / 0.002)) * 0.002 + 0.0:.3f}"


def test_table_shape():
    assert DATA["version"] == 1
    assert sorted(DATA["stones"]) == sorted(R.STONES), sorted(DATA["stones"])
    ids = [r["id"] for r in TABLE.regions]
    assert len(ids) == len(set(ids))
    missing = [k for k in REQUIRED if k not in ids]
    assert not missing, missing
    nats = [r["id"] for r in DATA["national"]]
    assert len(nats) >= 3 and all(n.startswith("national_") for n in nats), nats
    assert TABLE.n_polygon == len(DATA["regions"]) and len(TABLE.regions) == TABLE.n_polygon + len(nats)
    land = [d["id"] for d in DATA["land"]]
    for k in ("great_britain", "northern_ireland", "isle_of_man", "isles_of_scilly", "outer_hebrides", "orkney",
              "shetland"):
        assert k in land, (k, land)
    print(f"    {TABLE.n_polygon} regions, {len(nats)} national fallbacks, {len(land)} land rings")


def test_named_places():
    assert len(PLACES) >= 70, len(PLACES)
    la = np.array([p[1] for p in PLACES])
    lo = np.array([p[2] for p in PLACES])
    got = _ids(TABLE.lookup(la, lo))
    bad = []
    for (name, _a, _b, want), g in zip(PLACES, got):
        ok = g in want if isinstance(want, tuple) else g == want
        if not ok:
            bad.append(f"{name}: {g} (want {want})")
    assert TABLE.in_britain(la, lo).all()
    print(f"    {len(PLACES)} places, {len(bad)} wrong")
    assert not bad, "; ".join(bad)


def test_village_palettes():
    bad = []
    for name, lat, lon, alt, want, *size in PALETTE_PLACES:
        idx = int(TABLE.lookup(np.array([lat]), np.array([lon]))[0])
        s = {"id": name, "region": idx, "size": size[0] if size else "village", "anchor": _snapped_anchor(lat, lon),
             "alt": alt}
        R.palette(TABLE, None, s)
        again = R.palette(TABLE, None, dict(s))
        assert again["main"] == s["main"] and again["kit_wall"] == s["kit_wall"]
        fam = R.KIT_FAMILY[s["main"]]
        assert s["kit_wall"] in fam, (name, s)
        print(f"    {name:22s} {TABLE.regions[idx]['id']:24s} main {R.FINISHES[s['main']]:6s} second "
              f"{R.FINISHES[s['second']]:6s} stone {s['stone']:8s} kit wall {s['kit_wall']} roof {s['kit_roof']}")
        if s["main"] != want:
            bad.append(f"{name}: {R.FINISHES[s['main']]} (want {R.FINISHES[want]})")
    assert not bad, "; ".join(bad)


def test_region_defaults():
    bad = []
    for k, r in enumerate(TABLE.regions):
        d = R.region_default(TABLE, k)
        w = TABLE.weights(k, "village", R.FINISHES)
        st = TABLE.weights(k, "stones", R.STONES)
        assert d == R.region_default(TABLE, k)
        assert d["main"] == int(np.argmax(w)) and d["stone"] == R.STONES[int(np.argmax(st))], (r["id"], d)
        assert d["share"] == 0.88 and d["kit_wall"] in R.KIT_FAMILY[d["main"]], (r["id"], d)
        assert d["second"] != d["main"] or (w > 0).sum() == 1, (r["id"], d)
    for rid, main, stone in DEFAULTS:
        d = R.region_default(TABLE, TABLE.index(rid))
        print(f"    {rid:26s} main {R.FINISHES[d['main']]:6s} second {R.FINISHES[d['second']]:6s} stone {d['stone']}")
        if (d["main"], d["stone"]) != (main, stone):
            bad.append(f"{rid}: {R.FINISHES[d['main']]} {d['stone']} (want {R.FINISHES[main]} {stone})")
    assert not bad, "; ".join(bad)


def test_climbs_resolve_to_named_regions():
    with open(os.path.join(ROOT, "climbs", "uk_top100.json"), encoding="utf-8-sig") as f:
        climbs = json.load(f)["climbs"]
    assert len(climbs) >= 100, len(climbs)
    pts = [(f"#{c['n']} {c['name']} {k}", float(c[k][0]), float(c[k][1])) for c in climbs for k in ("start", "summit")]
    idx = TABLE.lookup(np.array([p[1] for p in pts]), np.array([p[2] for p in pts]))
    bad = [f"{p[0]}: {g}" for p, i, g in zip(pts, idx, _ids(idx)) if int(i) < 0 or TABLE.is_national(int(i))]
    used = sorted(set(_ids(idx)) - {None})
    print(f"    {len(pts)} climb points in {len(used)} regions")
    assert not bad, "; ".join(bad)


def test_world_origins_resolve_to_named_regions():
    worlds = _world_origins()
    print(f"    {len(worlds)} world origins under {_worlds_dir()}")
    assert worlds, "no worlds/*/world.json found (this test reads the main checkout's worlds/ from a worktree)"
    idx = TABLE.lookup(np.array([w[1] for w in worlds]), np.array([w[2] for w in worlds]))
    bad = [f"{w[0]}: {g}" for w, i, g in zip(worlds, idx, _ids(idx)) if int(i) < 0 or TABLE.is_national(int(i))]
    assert not bad, "; ".join(bad)


def test_c2c_sections_cross_the_regions_in_order():
    """The C2C journey sections (worlds/c2c/s00..s10) from Whitehaven to Sunderland: west Cumbria, the Lakes, the Eden,
    the North Pennines (Hartside to Stanhope), the Durham coalfield. Skipped when the journey is not on this machine."""
    secs = sorted((w for w in _world_origins() if w[0].startswith("c2c/")), key=lambda w: w[0])
    if not secs:
        print("    skipped: worlds/c2c not found")
        return
    got = _ids(TABLE.lookup(np.array([w[1] for w in secs]), np.array([w[2] for w in secs])))
    print("    " + ", ".join(f"{w[0][4:]} {g}" for w, g in zip(secs, got)))
    order = ["west_cumbria", "lake_district", "eden_valley", "north_pennines", "durham_coalfield"]
    seq = [order.index(g) if g in order else -1 for g in got]
    assert -1 not in seq, got
    assert seq == sorted(seq), got
    assert got[0] == "west_cumbria" and got[-1] == "durham_coalfield", got


def test_abroad_is_not_british():
    la = np.array([p[1] for p in ABROAD])
    lo = np.array([p[2] for p in ABROAD])
    idx = TABLE.lookup(la, lo)
    bad = [f"{p[0]}: {g}" for p, g in zip(ABROAD, _ids(idx)) if g is not None]
    assert not bad, "; ".join(bad)
    assert not TABLE.in_britain(la, lo).any()


def test_table_sanity():
    bad = []
    for r in TABLE.regions:
        rid = r["id"]
        if not 0 < float(r["moor_line"]) <= 700 or not 0 < float(r["tree_limit"]) <= 700:
            bad.append(f"{rid}: moor_line / tree_limit not finite British heights")      # 'none' is ~600-650 m
        farm = r["farm"]
        if any(float(farm.get(k, 0)) <= 0 for k in R.WEIGHTS["farm"]):
            bad.append(f"{rid}: a farm tag is zero ({farm})")
        if set(r["church"]) - {"dark", "honey", "flint", "brick"}:
            bad.append(f"{rid}: church tags {sorted(r['church'])}")
        if not r.get("notes"):
            bad.append(f"{rid}: no notes")
    for rid in UPLAND_GRASS:
        st = TABLE.regions[TABLE.index(rid)]["stock"]
        if st["arable"] / sum(st.values()) > 0.05:
            bad.append(f"{rid}: stock arable {st['arable']}")
    g = {r["id"]: r for r in TABLE.regions}
    npn = g["north_pennines"]
    if [npn[k] for k in ("hedge_top", "wall_from", "moor_line", "tree_limit")] != [200, 250, 400, 450]:
        bad.append("north_pennines heights are not the S4 example 200/250/400/450")
    if g["cotswolds"]["wall_from"] > 150 or g["cotswolds"]["moor_line"] < 600:
        bad.append("cotswolds: walls from 150 m and no moor (S4)")
    if g["cornwall"]["walls"] != 0.25 or g["cornwall"]["moor_line"] != 230:
        bad.append("cornwall: walls 0.25, moor line 230 (S4)")
    if g["white_peak"]["lowland"] != "wall" or g["somerset_levels"]["lowland"] != "ditch":
        bad.append("white_peak lowland wall / somerset_levels lowland ditch (S1, S4)")
    if g["eastern_brick_lowlands"]["ditch_below"] != 5 or g["east_anglia"]["ditch_below"] != 5:
        bad.append("the Fens: ditch_below 5 (S4)")
    cf = g["durham_coalfield"]
    if cf["village"] != {"red": 0.6, "light": 0.15, "yellow": 0.0, "stone": 0.25} or cf["walls"] != 0.15:
        bad.append(f"durham_coalfield village / walls not the S1 values ({cf['village']}, {cf['walls']})")
    if g["west_cumbria"]["village"]["light"] < 0.4:
        bad.append("west_cumbria: light should lead (S1 light .45)")
    for rid, stone in (("north_pennines", "sand"), ("teesdale", "sand"), ("eden_valley", "redsand"),
                       ("lake_district", "slate"), ("pennine_gritstone", "grit"), ("white_peak", "lime"),
                       ("north_staffs_edge", "grit"), ("cotswolds", "cots"), ("dartmoor", "granite"),
                       ("kendal_limestone", "lime"), ("durham_magnesian_coast", "lime")):
        st = g[rid]["stones"]
        if max(st, key=lambda k: (st[k], k)) != stone:
            bad.append(f"{rid}: leading stone {st} (want {stone})")
    for r in DATA["regions"]:
        for ring in r["polygons"]:
            if not 3 <= len(ring) <= 60 or any(round(v, 3) != v for p in ring for v in p):
                bad.append(f"{r['id']}: a ring of {len(ring)} points or more than 3 decimals")
    assert not bad, "; ".join(bad)


def test_coverage_of_the_land():
    """Points inside the land rings (a 0.05 degree lattice) that miss every region polygon fall back to a national
    record: only the offshore margin of the land rings and a few estuaries should."""
    la, lo = np.meshgrid(np.arange(49.8, 61.0, 0.05), np.arange(-8.3, 1.9, 0.05), indexing="ij")
    la, lo = la.ravel(), lo.ravel()
    inl = TABLE.in_britain(la, lo)
    idx = TABLE.lookup(la[inl], lo[inl])
    assert (idx >= 0).all()
    share = float((idx >= TABLE.n_polygon).mean())
    counts = np.bincount(idx, minlength=len(TABLE.regions))
    print(f"    {int(inl.sum())} lattice points in the land rings, {100 * share:.1f} % national; smallest region "
          f"{min((int(c), TABLE.regions[k]['id']) for k, c in enumerate(counts[:TABLE.n_polygon]))}")
    assert share < 0.05, share
    assert (counts[:TABLE.n_polygon] > 0).all()


def main():
    tests = [(k, v) for k, v in globals().items() if k.startswith("test_") and callable(v)]
    failed = 0
    for name, fn in tests:
        t0 = time.perf_counter()
        try:
            fn()
            print(f"ok    {name} ({time.perf_counter() - t0:.2f} s)")
        except Exception:  # noqa: BLE001
            failed += 1
            print(f"FAIL  {name}")
            traceback.print_exc()
    print(f"{len(tests) - failed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
