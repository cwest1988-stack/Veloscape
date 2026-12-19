"""Add the British regions block to a world built before V-011 (backlog V-011, docs/british_regions.md S5, S10.7).

    python -I -B tools/add_regions.py <world or journey folder> [...] --out <folder>
    python -I -B tools/add_regions.py <world or journey folder> [...] --in-place
    python -I -B tools/add_regions.py <world or journey folder> [...] --dry-run

Worlds built since V-011 carry world.json "regions" (the builder's regions.RegionGrid.manifest()): which building
region and which village every point of the world is in, and each village's look (main and second finish, stone,
legacy kit finishes). This tool works the same block out for an older world from what the world already holds, so
its houses, field walls, gate pillars, bridges, farmyards, churches and roadside crops follow the region rules in
the game. Hedge, wall and wire boundaries, the moor line and the land cover are baked into the tiles by the
builder: those need a rebuild.

What it reads (nothing is downloaded):
- world.json: the plane ("projection"; a world without one: its "origin", as gpx.Projection.from_manifest), the
  terrain grid (origin_x / origin_z, i0..i1, j0..j1, tile_size: the region grid is the builder's, two 256 m cells
  per tile), the route block (kind, closed, turn_s, turnarounds), "roundabouts", the roadside settings runs ("village"
  on either side = built-up road, the builder's plan.town) and the side roads ("junctions").
- route.zf32 (zlib float32, stride 8: x, y, z, grade, half width, surface, repeat, s): the road and its second
  passes. The builder's route.duplicate is not stored; it is put back together as gpx.Route.find_duplicates makes
  it (repeat, the turning loops and roundabout lanes and 8 m either side, an out-and-back's way home).
- junctions.zf32: the centre line of each built-up side street (its houses belong to the village it leaves).

What it writes: world.json "regions" with source "retrofit" and nothing else. No roadside "pasture_left" /
"pasture_right" runs: they come from the builder's field plan, so the game deals the roadside crops by region alone.
Settlements are found as the builder finds them (regions.find_settlements_arrays), but without the map's buildings,
which a world does not keep: a village's identity (the seed of its look) is its centre to 0.002 degrees, and its size
comes from its length of built-up road (up to 300 m small, from 1500 m a town). The rest of world.json stays byte for
byte as it was (the block is spliced into the text: key order, spacing and numbers untouched). A regions block made
by an earlier run of this tool is replaced where it stands; a new one goes at the end.

Options:
  --out <folder>   copy each world (or journey) folder to <folder>/<its folder name> and write the block there; the
                   original is not touched. The copy must not exist yet.
  --in-place       write the block into the world itself (world.json is kept once as world.json.bak_regions).
  --dry-run        work everything out and report it; write nothing.
  --region <id>    build the block as if the world were in that region (testing aid, as the builder's --region;
                   default: the environment variable VELOSCAPE_REGION, else none). A world outside Britain is then
                   accepted too.
  --table <file>   the region table (default: the builder's, data/regions_gb.json, else the sample table).
  --force          replace a regions block the builder made (one from this tool is always replaced).
One of --out, --in-place and --dry-run is needed: without them nothing is changed.

Journeys: give the journey's folder (journey.json and its sections s00, s01, ...): every section gets its own block
in its own world.json. The sections share one plane and one lattice of grid cells (their frames differ by whole
terrain tiles), so they give the same region at the same place. A village both sections of a cut see gets one look
in both (regions.reconcile_sections, as build_journey.py does for a rebuilt journey): the record of the section that
saw the longer built-up run. A section's folder on its own works too (it is then left as it finds its villages).

Refused, with the reason, and left as they were: a world whose route centre is not in Britain (no land ring of the
table there: Ireland, France, the Alps keep their old look) unless --region is given; velodromes and any world
without a roadside plan; a world whose route file is damaged or too old to have the repeat column; a world whose
block the builder made (unless --force); a journey with any section refused (none of it is written). Exit code 0
when every folder was done, 1 when any was refused, 2 for a usage error (nothing written).
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import re
import shutil
import sys
import zlib

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "builder"))

from veloscape_builder import regions as R                      # noqa: E402
from veloscape_builder.gpx import Projection                    # noqa: E402
from veloscape_builder.houses import STREET_START                # noqa: E402

SOURCE = "retrofit"
BACKUP = "world.json.bak_regions"
# gpx.Route.find_duplicates: the roadside code treats a turning loop or a roundabout's lanes, and 8 m either side,
# as a second pass (nothing is put round or inside them); route.zf32 keeps only `repeat`, without these.
TURN_GUARD = 8.0
# houses.streets_for: a side street is a street of houses when it is built-up this far from the junction.
STREET_MIN = STREET_START + 30.0
_WS = re.compile(r"[ \t\n\r]*")


class Refused(Exception):
    """The world is left as it is; the message says why."""


def log(msg: str = "") -> None:
    print(msg, flush=True)


# ---- reading a world -----------------------------------------------------------------------------------------

def read_zf32(path: str) -> np.ndarray:
    """writer.write_zf32: u32 little-endian raw length + zlib(float32 LE)."""
    with open(path, "rb") as f:
        raw = f.read()
    if len(raw) < 4:
        raise Refused(f"{os.path.basename(path)} is empty")
    n = int.from_bytes(raw[:4], "little")
    try:
        body = zlib.decompress(raw[4:])
    except zlib.error as e:
        raise Refused(f"{os.path.basename(path)} does not decompress ({e})") from None
    return np.frombuffer(body[: len(body) // 4 * 4], dtype="<f4")[: n // 4]


def _runs_to_samples(runs, n: int, spacing: float) -> np.ndarray:
    """Per-sample values from [[s_start, value], ...] (plan.settings_runs, roadside.runs): each value holds from its
    start to the next run's start."""
    v = np.zeros(n, np.int32)
    starts = []
    for r in runs or ():
        if isinstance(r, (list, tuple)) and len(r) >= 2:
            starts.append((int(round(float(r[0]) / spacing)), int(r[1])))
    for k, (i0, code) in enumerate(starts):
        i1 = starts[k + 1][0] if k + 1 < len(starts) else n
        v[min(max(i0, 0), n):min(max(i1, 0), n)] = code
    return v


def town_mask(m: dict, n: int, spacing: float) -> tuple:
    """The builder's plan.town (built-up road) from the roadside block: a sample is built-up when either side's setting
    is "village" (plan._settings gives VILLAGE to plan.town_side, and the two sides' town_side together are plan.town).
    Worlds from before the settings runs: the "town" zone of either side (roadside.runs; runs under 20 m absorbed)."""
    rs = m.get("roadside")
    if not isinstance(rs, dict):
        raise Refused("world.json has no roadside block (no roadside plan to find the villages in)")
    names = rs.get("settings_names")
    if isinstance(names, list) and "village" in names and "settings_left" in rs and "settings_right" in rs:
        code = names.index("village")
        left = _runs_to_samples(rs["settings_left"], n, spacing)
        right = _runs_to_samples(rs["settings_right"], n, spacing)
        return (left == code) | (right == code), "roadside settings (village)"
    zones = rs.get("zones")
    if isinstance(zones, list) and "town" in zones and rs.get("left") is not None and rs.get("right") is not None:
        code = zones.index("town")
        left = _runs_to_samples(rs["left"], n, spacing)
        right = _runs_to_samples(rs["right"], n, spacing)
        return (left == code) | (right == code), "roadside zones (town)"
    raise Refused("world.json's roadside block has neither settings nor zone runs (no roadside plan)")


def duplicate_mask(m: dict, repeat: np.ndarray, spacing: float) -> np.ndarray:
    """gpx.Route.find_duplicates' route.duplicate, put back together from route.zf32's repeat column and world.json:
    repeat (its turning loops are 0 there), every turning loop (route.turnarounds, roundabout rings included) and
    TURN_GUARD m either side, an out-and-back's way home (route.back: from the end of the far turning loop to the
    start of the near one), and every roundabout pass from where the lanes part (passes [s0, s1, a, b])
    +- TURN_GUARD."""
    n = len(repeat)
    s = np.arange(n) * spacing
    dup = np.asarray(repeat, np.float64) > 0.5
    r = m.get("route", {})
    turns = []
    for t in r.get("turnarounds") or ():
        if isinstance(t, dict) and "s0" in t and "s1" in t:
            turns.append((float(t["s0"]), float(t["s1"])))
    for a, b in turns:
        dup |= (s >= a - TURN_GUARD) & (s <= b + TURN_GUARD)
    if r.get("kind") == "out_and_back" and len(turns) >= 2:
        turn_s = float(r.get("turn_s", 0.0))
        far = min(turns, key=lambda t: (abs(t[0] - turn_s), t[0]))     # the far loop starts at turn_s
        near = max(turns, key=lambda t: t[0])                           # the near loop closes the lap
        if near[0] > far[1]:
            dup |= (s > far[1]) & (s < near[0])
    for rb in m.get("roundabouts") or ():
        for p in (rb.get("passes") or ()) if isinstance(rb, dict) else ():
            if isinstance(p, (list, tuple)) and len(p) >= 4:
                a, b = float(p[2]), float(p[3])
                dup |= (s >= a - TURN_GUARD) & (s <= b + TURN_GUARD)
    return dup.astype(np.float32)


def street_points(world_dir: str, m: dict, n: int, spacing: float, x: np.ndarray, z: np.ndarray) -> list:
    """[(junction sample index, (N, 2) points)] of the built-up side streets, as build.py feeds find_settlements:
    houses.streets_for's streets (kind "road", built-up STREET_MIN m or more), each its centre line every `spacing` m
    from the junction to its built-up length (StreetRoute x / z up to town_len). The centre line is the junction point
    on the route (junctions.Arm.J, at the arm's s) and then the middle column of the arm's road mesh in junctions.zf32
    (junctions.Arm.verts: rows x cols vertices of x, y, z, u, w (the distance out along the arm), ...)."""
    jn = m.get("junctions")
    if not isinstance(jn, dict):
        return []
    arms = [a for a in jn.get("arms") or () if isinstance(a, dict) and a.get("kind") == "road"
            and float(a.get("town", 0.0)) >= STREET_MIN]
    if not arms:
        return []
    path = os.path.join(world_dir, str(jn.get("file", "junctions.zf32")))
    if not os.path.exists(path):
        log(f"  (no {os.path.basename(path)}: side streets left out of the village footprints)")
        return []
    stride, cols = int(jn.get("stride", 8)), int(jn.get("cols", 7))
    data = read_zf32(path)
    V = data[: len(data) // stride * stride].reshape(-1, stride)
    S = np.arange(n) * spacing
    out = []
    for a in arms:
        off, rows = int(a.get("offset", 0)), int(a.get("rows", 0))
        if rows < 2 or off < 0 or off + rows * cols > len(V):
            continue
        s = float(a.get("s", 0.0))
        c = V[off:off + rows * cols].reshape(rows, cols, stride)[:, cols // 2].astype(np.float64)
        w = np.concatenate([[0.0], c[:, 4]])
        px = np.concatenate([[np.interp(s, S, x)], c[:, 0]])
        pz = np.concatenate([[np.interp(s, S, z)], c[:, 2]])
        # the bell-mouth's rows may step back a little: keep the rows that go further out than all before them
        keep = w > np.maximum.accumulate(np.concatenate([[-np.inf], w[:-1]]))
        w, px, pz = w[keep], px[keep], pz[keep]
        if len(w) < 2:
            continue
        q = np.arange(int(float(a["town"]) / spacing) + 1) * spacing
        j = int(np.clip(round(s / spacing), 0, n - 1))
        out.append((j, np.column_stack([np.interp(q, w, px), np.interp(q, w, pz)])))
    return out


# ---- world.json as text --------------------------------------------------------------------------------------

def _members(text: str) -> tuple:
    """The top-level object's members as [(key, value start, value end)] (character offsets) and the offset of its
    closing brace, read with the json module's own scanner, so the text can be changed in one place only."""
    dec = json.JSONDecoder()
    i = _WS.match(text, 0).end()
    if text[i:i + 1] != "{":
        raise ValueError("world.json is not a JSON object")
    i = _WS.match(text, i + 1).end()
    out = []
    if text[i:i + 1] == "}":
        return out, i
    while True:
        key, i = dec.raw_decode(text, i)
        if not isinstance(key, str):
            raise ValueError("world.json: a key is not a string")
        i = _WS.match(text, i).end()
        if text[i:i + 1] != ":":
            raise ValueError(f"world.json: no ':' after key '{key}'")
        v0 = _WS.match(text, i + 1).end()
        _, v1 = dec.raw_decode(text, v0)
        out.append((key, v0, v1))
        i = _WS.match(text, v1).end()
        if text[i:i + 1] == ",":
            i = _WS.match(text, i + 1).end()
            continue
        if text[i:i + 1] == "}":
            return out, i
        raise ValueError(f"world.json: unexpected text after the value of '{key}'")


def splice(text: str, key: str, value_json: str) -> str:
    """text with the top-level member `key` set to value_json: its old value replaced where it stands, else the member
    added after the last one. Nothing else in the text changes."""
    members, close = _members(text)
    for k, v0, v1 in members:
        if k == key:
            return text[:v0] + value_json + text[v1:]
    member = json.dumps(key) + ":" + value_json
    if not members:
        return text[:close] + member + text[close:]
    end = members[-1][2]
    return text[:end] + "," + member + text[end:]


# ---- the block -----------------------------------------------------------------------------------------------

class Plan:
    """One world's new world.json, worked out and checked, not yet written. offset: the plane offset of a journey
    section (world.json journey "offset"), else None."""

    def __init__(self, world_dir: str, new_text: str, block: dict, body: str = "", bom: bool = False,
                 keys=(), offset=None):
        self.world_dir, self.new_text, self.block = world_dir, new_text, block
        self.body, self.bom, self.keys, self.offset = body, bom, list(keys), offset


def render(body: str, bom: bool, keys: list, block: dict) -> str:
    """world.json with the block in it, the rest of the text untouched; read back and checked. Written as
    writer.write_json writes, except that a NaN is an error here (the game's JSON reader cannot read one)."""
    block_json = json.dumps(block, separators=(",", ":"), allow_nan=False)
    new_body = splice(body, "regions", block_json)
    back = json.loads(new_body)
    if back.get("regions") != json.loads(block_json):
        raise RuntimeError("the regions block did not read back as written")
    if list(back) != keys:
        raise RuntimeError("world.json's keys changed order")
    g = back["regions"]["grid"]
    if (len(base64.b64decode(g["region"])) != g["nx"] * g["nz"]
            or len(base64.b64decode(g["settlement"])) != 2 * g["nx"] * g["nz"]):
        raise RuntimeError("the region grids do not decode to nx * nz cells")
    return ("\ufeff" if bom else "") + new_body


def _fmt_finish(code: int) -> str:
    return R.FINISHES[int(code)] if 0 <= int(code) < len(R.FINISHES) else str(code)


def plan_world(world_dir: str, table: R.RegionTable, override: str | None, force: bool) -> Plan:
    """Work out one world's regions block (no writing). Raises Refused with the reason when it is to be left alone."""
    name = os.path.basename(os.path.normpath(world_dir))
    path = os.path.join(world_dir, "world.json")
    if not os.path.isfile(path):
        raise Refused("no world.json")
    with open(path, "rb") as f:
        raw = f.read()
    text = raw.decode("utf-8")
    bom = text[:1] == "\ufeff"
    body = text[1:] if bom else text
    try:
        m = json.loads(body)
    except ValueError as e:
        raise Refused(f"world.json does not load ({e})") from None
    if not isinstance(m, dict):
        raise Refused("world.json is not a JSON object")
    r, t = m.get("route"), m.get("terrain")
    kind = str((r or {}).get("kind", m.get("kind", "")))
    if kind == "velodrome" or m.get("kind") == "velodrome":
        raise Refused("a velodrome: no roads, fields or villages round it, nothing to add")
    if not isinstance(r, dict) or not isinstance(t, dict):
        raise Refused("world.json has no route or terrain block")
    need = [k for k in ("origin_x", "origin_z", "i0", "i1", "j0", "j1", "tile_size") if k not in t]
    if need:
        raise Refused(f"world.json terrain block lacks {', '.join(need)}")
    old = m.get("regions")
    replaced = None
    if old is not None:
        src = str(old.get("source", "")) if isinstance(old, dict) else ""
        if src != SOURCE and not force:
            raise Refused(f"it already has a regions block made by the {src or 'unknown tool'} "
                          f"(a rebuild's own block is better than a retrofit; --force replaces it)")
        replaced = src or "unknown"

    # The route (route.zf32: x, y, z, grade, half width, surface, repeat, s).
    count, stride = int(r.get("count", 0)), int(r.get("stride", 8))
    spacing = float(r.get("spacing", 2.0))
    rp = os.path.join(world_dir, str(r.get("file", "route.zf32")))
    if not os.path.isfile(rp):
        raise Refused(f"no {os.path.basename(rp)}")
    if stride < 7:
        raise Refused(f"{os.path.basename(rp)} has {stride} values a sample: no repeat column to find the second "
                      "passes from (a world this old needs a rebuild)")
    data = read_zf32(rp)
    if count < 3 or len(data) < count * stride:
        raise Refused(f"{os.path.basename(rp)} holds {len(data)} floats, not {count} samples of {stride}")
    A = data[: count * stride].reshape(count, stride)
    x, y, z = A[:, 0].astype(np.float64), A[:, 1].astype(np.float64), A[:, 2].astype(np.float64)
    repeat = A[:, 6]
    n = count
    closed = bool(r.get("closed", False))
    proj = Projection.from_manifest(m)

    # British? (S1: the route's centre inside a land ring; the centre of its extent, in its own frame)
    cx, cz = 0.5 * (float(x.min()) + float(x.max())), 0.5 * (float(z.min()) + float(z.max()))
    clat, clon = (float(v) for v in proj.to_latlon(cx, cz))
    british = bool(table.in_britain(np.array([clat]), np.array([clon]))[0])
    where = f"{abs(clat):.4f} {'N' if clat >= 0 else 'S'} {abs(clon):.4f} {'E' if clon >= 0 else 'W'}"
    if not british and not override:
        raise Refused(f"its route centre ({where}) is not in Britain (no land ring of {table.source} there): "
                      "it keeps the look it has (--region <id> would force one)")
    town, town_from = town_mask(m, n, spacing)
    dup = duplicate_mask(m, repeat, spacing)

    # The builder's grid: the WorldGrid origin, two CELL cells per terrain tile each way (RegionGrid.for_world).
    tile = float(t["tile_size"])
    k = int(round(tile / R.CELL))
    if k < 1 or abs(k * R.CELL - tile) > 1e-6:
        raise Refused(f"terrain tiles of {tile:g} m are not a whole number of {R.CELL:g} m region cells")
    nx = (int(t["i1"]) - int(t["i0"]) + 1) * k
    nz = (int(t["j1"]) - int(t["j0"]) + 1) * k
    grid = R.RegionGrid(table, proj, float(t["origin_x"]), float(t["origin_z"]), nx, nz, override_id=override or None)

    streets = street_points(world_dir, m, n, spacing, x, z)
    S = R.find_settlements_arrays(x, z, y, town, dup, closed, streets, None, None, None, proj, grid, spacing)
    kept = []
    for s in S:
        if int(s.get("region", -1)) < 0:
            log(f"  settlement at km {s['s0'] / 1000.0:.2f} has no region: left out")
            continue
        R.palette(table, grid, s)
        kept.append(s)
    grid.set_settlements(kept)
    ridx = grid.region_at(x, z)
    block = grid.manifest(np.arange(n) * spacing, ridx, source=SOURCE)

    # world.json with the block in it (render: the rest of the text untouched, read back and checked)
    keys = list(m) + ([] if "regions" in m else ["regions"])
    new_text = render(body, bom, keys, block)
    block_json = json.dumps(block, separators=(",", ":"), allow_nan=False)

    # The report.
    lst = block["list"]
    ids = [e["id"] for e in lst]
    log(f"{name}: {kind or 'route'}, {(n - 1) * spacing / 1000.0:.1f} km, centre {where}: "
        f"{'in Britain' if british else 'NOT in Britain'} ({table.source})"
        + (f"; forced to region '{override}'" if override else ""))
    vals, cnt = np.unique(grid.region, return_counts=True)
    share = ", ".join(f"{table.regions[int(v)]['id']} {100.0 * c / grid.region.size:.0f}%"
                      for v, c in sorted(zip(vals.tolist(), cnt.tolist()), key=lambda vc: (-vc[1], vc[0])) if v >= 0)
    log(f"  grid {nx} x {nz} cells of {R.CELL:.0f} m from ({grid.x0:.0f}, {grid.z0:.0f}): {share or 'no region'}")
    log("  along the route: " + "; ".join(f"km {a / 1000.0:.1f}-{b / 1000.0:.1f} {ids[i] if i >= 0 else 'none'}"
                                          for a, b, i in block["runs"]))
    log(f"  built-up road {int(town.sum()) * spacing / 1000.0:.2f} km (from {town_from}), second passes "
        f"{int((dup > 0.5).sum()) * spacing / 1000.0:.2f} km, {len(streets)} built-up side street(s)")
    log(f"  {len(block['settlements'])} settlement(s):")
    for s in block["settlements"]:
        log(f"    {s['id']:>2}  km {s['s0'] / 1000.0:6.2f}-{s['s1'] / 1000.0:6.2f}  {s['size']:<7}  "
            f"{ids[s['region']] if s['region'] >= 0 else 'none':<18} main {_fmt_finish(s['main'])}, second "
            f"{_fmt_finish(s['second'])}, share {s['share']:.2f}, stone {s['stone']}, kit wall {s['kit_wall']}, "
            f"kit roof {s['kit_roof']}, core {s['core_r']:.0f} m, centre ({s['x']:.0f}, {s['z']:.0f})")
    for e in lst:
        d = e["default"]
        log(f"  region {e['id']} ({e['name']}): stone {e['stone']}, default main {_fmt_finish(d['main'])} / second "
            f"{_fmt_finish(d['second'])}, moor line {e['moor_line']:.0f} m, tree limit {e['tree_limit']:.0f} m, "
            f"arable to {e['arable_max']:.0f} m")
    if replaced:
        log(f"  replaces the regions block made by the {replaced}")
    log(f"  block {len(block_json) / 1024.0:.1f} kB")
    jo = (m.get("journey") or {}).get("offset") if isinstance(m.get("journey"), dict) else None
    offset = (float(jo[0]), float(jo[1])) if isinstance(jo, list) and len(jo) == 2 else None
    return Plan(world_dir, new_text, block, body, bom, keys, offset)


# ---- folders -------------------------------------------------------------------------------------------------

def world_dirs(target: str) -> list:
    """[(folder relative to target, world folder)]: the target itself (a world), or a journey's sections in order."""
    if os.path.isfile(os.path.join(target, "world.json")):
        return [("", target)]
    jp = os.path.join(target, "journey.json")
    if os.path.isfile(jp):
        with open(jp, encoding="utf-8") as f:
            j = json.load(f)
        out = []
        for sec in j.get("sections") or ():
            d = str(sec.get("dir", "")) if isinstance(sec, dict) else ""
            if not d or not os.path.isfile(os.path.join(target, d, "world.json")):
                raise Refused(f"journey section '{d}' has no world.json")
            out.append((d, os.path.join(target, d)))
        if not out:
            raise Refused("journey.json lists no sections")
        return out
    raise Refused("neither a world (world.json) nor a journey (journey.json)")


def _write(path: str, text: str) -> None:
    tmp = path + ".tmp_regions"
    with open(tmp, "wb") as f:
        f.write(text.encode("utf-8"))
    os.replace(tmp, path)


def _inside(path: str, folder: str) -> bool:
    p, f = os.path.normcase(os.path.abspath(path)), os.path.normcase(os.path.abspath(folder))
    return p == f or p.startswith(f.rstrip("\\/") + os.sep)


def process(target: str, table: R.RegionTable, args) -> bool:
    target = os.path.abspath(target)
    name = os.path.basename(os.path.normpath(target))
    try:
        dirs = world_dirs(target)
        plans = []
        for rel, wd in dirs:
            try:
                plans.append((rel, plan_world(wd, table, args.region, args.force)))
            except Refused as e:
                raise Refused(f"{rel}: {e}" if rel else str(e)) from None
    except Refused as e:
        log(f"{name}: not changed: {e}")
        return False
    if len(dirs) > 1:
        log(f"{name}: journey, {len(dirs)} sections worked out")
        # one look per village across each cut, as build_journey.post() gives a rebuilt journey
        if all(p.offset is not None for _rel, p in plans):
            n_rec = R.reconcile_sections([p.block for _rel, p in plans], [p.offset for _rel, p in plans], log=log)
            for _rel, p in plans:
                p.new_text = render(p.body, p.bom, p.keys, p.block)
            log(f"{name}: {n_rec} settlement record(s) given the look of the same place in the next section")
        else:
            log(f"{name}: a section has no journey offset in world.json: villages across a cut are left as each "
                "section found them")
    if args.dry_run:
        log(f"{name}: dry run, nothing written")
        return True
    if args.in_place:
        for rel, p in plans:
            wj = os.path.join(p.world_dir, "world.json")
            bak = os.path.join(p.world_dir, BACKUP)
            if not os.path.exists(bak):
                shutil.copy2(wj, bak)
            _write(wj, p.new_text)
        log(f"{name}: written in place ({len(plans)} world.json; the first original kept as {BACKUP})")
        return True
    dest = os.path.join(os.path.abspath(args.out), name)
    partial = dest + ".partial"
    if os.path.exists(dest):
        log(f"{name}: not changed: {dest} already exists")
        return False
    if os.path.exists(partial):
        log(f"{name}: not changed: {partial} is left from an earlier run (remove it first)")
        return False
    if _inside(dest, target):
        log(f"{name}: not changed: the copy would be inside the world itself")
        return False
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    try:
        shutil.copytree(target, partial)
        for rel, p in plans:
            _write(os.path.join(partial, rel, "world.json"), p.new_text)
        os.rename(partial, dest)
    except BaseException:
        shutil.rmtree(partial, ignore_errors=True)
        raise
    log(f"{name}: copied to {dest} with the regions block in {len(plans)} world.json")
    return True


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="Add the British regions block (world.json \"regions\", source "
                                             "\"retrofit\") to worlds built before V-011.")
    ap.add_argument("worlds", nargs="+", help="world folders (with world.json) or journey folders (journey.json)")
    ap.add_argument("--out", help="copy each folder to <out>/<its name> and write there (the original is not touched)")
    ap.add_argument("--in-place", action="store_true", help="write into the world itself (world.json kept once as "
                                                            + BACKUP + ")")
    ap.add_argument("--dry-run", action="store_true", help="work it out and report; write nothing")
    ap.add_argument("--region", default=os.environ.get("VELOSCAPE_REGION", "").strip() or None,
                    help="as if the world were in this region (default: $VELOSCAPE_REGION)")
    ap.add_argument("--table", help="region table file (default: the builder's)")
    ap.add_argument("--force", action="store_true", help="replace a regions block the builder made")
    args = ap.parse_args(argv)
    if args.out and args.in_place:
        ap.error("--out and --in-place: give one")
    if not (args.out or args.in_place or args.dry_run):
        ap.error("nothing would be written: give --out <folder> (a copy), --in-place, or --dry-run")
    try:
        table = R.load(args.table)
    except (OSError, ValueError) as e:          # R.RegionTableError is a ValueError and names the field
        ap.error(f"the region table could not be read: {e}")
    from_env = os.environ.get("VELOSCAPE_REGION", "").strip() == args.region
    if args.region == "none":
        # the builder's "region none" builds a British world the old way, without regions: nothing to add here
        ap.error("region 'none'" + (" (VELOSCAPE_REGION)" if from_env else "") + " means no regions: nothing to add")
    if args.region:
        try:
            table.index(args.region)
        except KeyError as e:
            ap.error(str(e.args[0]))
        log(f"Region forced: {args.region}" + (" (from VELOSCAPE_REGION)" if from_env else ""))
    ok = True
    for w in args.worlds:
        ok = process(w, table, args) and ok
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
