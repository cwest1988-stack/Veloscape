"""Street furniture along the route, UK style.

  - Telegraph poles: a pole line ~50 m apart a few metres behind the verge, switching sides every
    kilometre or so (so its wires cross over the road) and now and then leaving the road.
  - Town edges: a 30 (or the mapped limit) speed-limit sign on both sides where the road enters a
    built-up stretch, a village name sign (nearest OSM place), and national-speed-limit signs leaving.
  - Fingerposts at side-road junctions: arms pointing into the side road and on along the route,
    each to the nearest sensible village/town in that direction with the distance in miles.

Writes <world>/furniture.json and the sign faces as <world>/signs/*.png. Positions are x/z only:
the game sets each item on the terrain when it loads the world.
"""
from __future__ import annotations

import hashlib
import json
import math
import os
import re

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from . import roadside as rs
from .gpx import SPACING

PLACE_RANK = {"city": 5, "town": 4, "suburb": 2, "village": 3, "hamlet": 1}


# -- OSM places -------------------------------------------------------------------
def fetch_places(proj, route, log=print, pad_m=16000.0) -> list:
    """Named villages, towns and cities within pad_m of the route (cached Overpass query)."""
    from .osm import _overpass

    la, lo = proj.to_latlon(np.array([route.x.min() - pad_m, route.x.max() + pad_m]),
                            np.array([route.z.min() - pad_m, route.z.max() + pad_m]))
    b = f"{la.min():.4f},{lo.min():.4f},{la.max():.4f},{lo.max():.4f}"
    q = f'[out:json][timeout:90];node["place"~"^(city|town|village|hamlet|suburb)$"]["name"]({b});out;'
    data = _overpass(q, log, kind="places", bbox=(float(la.min()), float(lo.min()), float(la.max()), float(lo.max())))
    out = []
    for el in data.get("elements", []):
        name = el.get("tags", {}).get("name")
        kind = el.get("tags", {}).get("place")
        if not name or kind not in PLACE_RANK:
            continue
        x, z = proj.to_local(np.array([el["lat"]]), np.array([el["lon"]]))
        out.append({"name": name, "kind": kind, "x": float(x[0]), "z": float(z[0])})
    log(f"  Places: {len(out)} named villages/towns for signposts")
    return out


# -- sign faces ---------------------------------------------------------------------
def _font(size, bold=False):
    for name in (["arialbd.ttf", "Arial Bold.ttf", "DejaVuSans-Bold.ttf"] if bold else
                 ["arial.ttf", "Arial.ttf", "DejaVuSans.ttf"]):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default(size=size)


def _fit(draw, text, max_w, size, bold=False):
    while size > 10:
        f = _font(size, bold)
        if draw.textlength(text, font=f) <= max_w:
            return f
        size -= 2
    return _font(size, bold)


class SignFaces:
    """Draws sign faces once each and hands back their file names."""

    def __init__(self, out_dir):
        self.dir = os.path.join(out_dir, "signs")
        os.makedirs(self.dir, exist_ok=True)
        for f in os.listdir(self.dir):
            os.remove(os.path.join(self.dir, f))
        self.made = {}

    def _save(self, key, img):
        if key not in self.made:
            name = "s_" + hashlib.sha1(key.encode()).hexdigest()[:10] + ".png"
            img.save(os.path.join(self.dir, name))
            self.made[key] = "signs/" + name
        return self.made[key]

    def speed(self, mph: int) -> str:
        key = f"speed{mph}"
        if key in self.made:
            return self.made[key]
        S = 256
        img = Image.new("RGB", (S, S), (255, 255, 255))
        d = ImageDraw.Draw(img)
        d.ellipse((2, 2, S - 3, S - 3), fill=(196, 20, 28))
        d.ellipse((30, 30, S - 31, S - 31), fill=(255, 255, 255))
        f = _fit(d, str(mph), 150, 130, bold=True)
        d.text((S / 2, S / 2 + 4), str(mph), font=f, fill=(0, 0, 0), anchor="mm")
        return self._save(key, img)

    def national(self) -> str:
        key = "nsl"
        if key in self.made:
            return self.made[key]
        S = 256
        img = Image.new("RGB", (S, S), (255, 255, 255))
        d = ImageDraw.Draw(img)
        # Black diagonal band from top right to bottom left.
        w = 26
        d.polygon([(S * 0.78 + w, S * 0.22 - w * 0.2), (S * 0.78 - w * 0.2, S * 0.22 - w),
                   (S * 0.22 - w, S * 0.78 + w * 0.2), (S * 0.22 + w * 0.2, S * 0.78 + w)], fill=(0, 0, 0))
        return self._save(key, img)

    def village(self, name: str) -> str:
        key = "village:" + name
        if key in self.made:
            return self.made[key]
        W, H = 768, 300
        img = Image.new("RGB", (W, H), (255, 255, 255))
        d = ImageDraw.Draw(img)
        d.rounded_rectangle((10, 10, W - 11, H - 11), radius=18, outline=(0, 0, 0), width=8)
        f = _fit(d, name, W - 90, 120, bold=True)
        d.text((W / 2, H * 0.42), name, font=f, fill=(0, 0, 0), anchor="mm")
        f2 = _fit(d, "Please drive carefully", W - 160, 44)
        d.text((W / 2, H * 0.78), "Please drive carefully", font=f2, fill=(0, 0, 0), anchor="mm")
        return self._save(key, img)

    def warn(self, what: str) -> str:
        """Red-bordered warning triangle (Traffic Signs Manual): "cattle_grid" (diagram 552) or
        "sheep". The triangle's corners sit at (128, 10), (10, 214), (246, 214) of the 256 px face."""
        key = "warn:" + what
        if key in self.made:
            return self.made[key]
        S = 256
        img = Image.new("RGB", (S, S), (255, 255, 255))
        d = ImageDraw.Draw(img)
        d.polygon([(128, 10), (10, 214), (246, 214)], fill=(196, 20, 28))
        d.polygon([(128, 50), (42, 196), (214, 196)], fill=(255, 255, 255))
        k = (0, 0, 0)
        if what == "cattle_grid":
            d.rectangle((80, 160, 176, 170), fill=k)          # the pit edge
            for x in range(84, 176, 12):                        # bars
                d.rectangle((x, 132, x + 5, 160), fill=k)
            d.line((80, 132, 176, 132), fill=k, width=4)
        else:   # sheep
            d.ellipse((92, 122, 160, 160), fill=k)
            d.ellipse((150, 116, 172, 138), fill=k)
            for x in (100, 112, 140, 150):
                d.rectangle((x, 156, x + 5, 180), fill=k)
        return self._save(key, img)

    def footpath(self) -> str:
        key = "footpath"
        if key in self.made:
            return self.made[key]
        W, H = 640, 120
        img = Image.new("RGB", (W, H), (92, 66, 44))
        d = ImageDraw.Draw(img)
        f = _fit(d, "PUBLIC FOOTPATH", W - 120, 64, bold=True)
        d.text((44, H / 2 + 2), "PUBLIC FOOTPATH", font=f, fill=(240, 232, 205), anchor="lm")
        return self._save(key, img)

    def finger(self, text: str) -> str:
        key = "finger:" + text
        if key in self.made:
            return self.made[key]
        W, H = 640, 120
        img = Image.new("RGB", (W, H), (250, 250, 248))
        d = ImageDraw.Draw(img)
        d.rectangle((3, 3, W - 4, H - 4), outline=(0, 0, 0), width=5)
        f = _fit(d, text, W - 150, 76, bold=False)
        d.text((40, H / 2 + 2), text, font=f, fill=(0, 0, 0), anchor="lm")
        return self._save(key, img)


# -- helpers ----------------------------------------------------------------------------
def _frame(route, s):
    i = int(np.clip(round(s / SPACING), 0, route.n - 1))
    a, b = max(i - 3, 0), min(i + 3, route.n - 1)
    t = np.array([route.x[b] - route.x[a], route.z[b] - route.z[a]])
    t /= np.linalg.norm(t) + 1e-9
    return i, np.array([route.x[i], route.z[i]]), t, np.array([-t[1], t[0]])


def _clear(route, arm_index, p, margin_route, margin_arm=1.8):
    d, _, hw, _ = route.nearest(np.array([p[0]]), np.array([p[1]]), 40.0)
    if np.isfinite(d[0]) and d[0] - hw[0] < margin_route:
        return False
    if arm_index is not None:
        da, ka = arm_index.tree.query(p, distance_upper_bound=30.0)
        if np.isfinite(da) and da - arm_index.HW[ka] < margin_arm:
            return False
        if len(getattr(arm_index, "boxes", ())) and arm_index.in_box(np.asarray(p, np.float64)[None, :], 0.3)[0]:
            return False     # inside a junction box (the game draws its own kerbs and signals there)
    return True


def _miles(d_m):
    mi = d_m * 1.2 / 1609.34  # roads wind: ~20% longer than straight-line
    if mi >= 3:
        return str(int(round(mi)))
    q = max(0.25, round(mi * 4) / 4)
    whole = int(q)
    frac = {0.25: "¼", 0.5: "½", 0.75: "¾"}.get(round(q - whole, 2), "")
    return f"{whole}{frac}" if whole else frac


def _destination(places, P, direction, used=()):
    """Best place roughly in `direction` from P: nearest bigger places preferred."""
    best, best_score = None, 1e18
    for pl in places:
        v = np.array([pl["x"], pl["z"]]) - P
        dist = float(np.hypot(*v))
        if dist < 700 or dist > 30000 or pl["name"] in used:
            continue
        if float(np.dot(v / dist, direction)) < math.cos(math.radians(50)):
            continue
        score = dist / (0.6 + 0.35 * PLACE_RANK[pl["kind"]])
        if score < best_score:
            best, best_score = (pl, dist), score
    return best


def _route_maxspeed(osm, route, s):
    """Mapped speed limit (mph) of the road the route follows at s, if any."""
    if not (osm and osm.available):
        return None
    i, C, t, _ = _frame(route, s)
    best, bd = None, 25.0
    for h in osm.highways:
        ms = h.tags.get("maxspeed")
        if not ms:
            continue
        p = h.pts
        if p[:, 0].min() > C[0] + 30 or p[:, 0].max() < C[0] - 30 or p[:, 1].min() > C[1] + 30 or p[:, 1].max() < C[1] - 30:
            continue
        for a, b in zip(p[:-1], p[1:]):
            ab = b - a
            L = float(np.hypot(*ab))
            if L < 1e-3 or abs(float(np.dot(ab / L, t))) < 0.8:
                continue
            u = float(np.clip(np.dot(C - a, ab) / (L * L), 0, 1))
            dd = float(np.hypot(*(a + ab * u - C)))
            if dd < bd:
                m = re.match(r"\s*(\d+)\s*(mph)?", ms)
                if m:
                    v = int(m.group(1))
                    best, bd = (v if m.group(2) else int(round(v / 1.609 / 10) * 10)), dd
    return best if best in (20, 30, 40, 50, 60) else None


# -- layout ------------------------------------------------------------------------------
PAVE = 2.0            # town pavement width (game WorldData.PAVE_W; houses stand behind it)
POLE_BACK = 0.3       # in towns a pole stands this far in from the back edge of the pavement


def _poles(route, arm_index, rng, zone_left=None, zone_right=None, verge=None):
    """Telegraph pole lines. Out of town a few metres behind the verge; in built-up areas on the
    pavement at its back edge, the house side (owner, 14 Nov 2026: they used to stand 4-6 m out,
    which is inside the front rooms of the houses)."""
    lines, cur = [], []
    s = rng.uniform(0, 40)
    side = 1 if rng.random() < 0.5 else -1
    run_end = s + rng.uniform(500, 1600)
    last_s = None
    while s < route.length - 5:
        if s > run_end:
            if rng.random() < 0.22:  # the line heads off across the fields for a while
                if len(cur) > 1:
                    lines.append(cur)
                cur = []
                s += rng.uniform(300, 1200)
            else:
                side = -side  # crosses over the road
            run_end = s + rng.uniform(500, 1600)
            continue
        i, C, t, n = _frame(route, s)
        if route.duplicate[i] > 0.5:
            if len(cur) > 1:
                lines.append(cur)
            cur, s = [], s + 50
            continue
        placed = False
        for ds in (0.0, 6.0, -6.0, 12.0):
            i2, C2, t2, n2 = _frame(route, s + ds)
            zones = zone_left if side < 0 else zone_right
            town = zones is not None and int(zones[i2]) == rs.TOWN
            if town:
                vg = float(verge[0 if side < 0 else 1, i2]) if verge is not None else 0.0   # a grass verge first
                p = C2 + n2 * side * (route.half_width[i2] + vg + PAVE - POLE_BACK)
            else:
                p = C2 + n2 * side * (route.half_width[i2] + rng.uniform(4.2, 6.2))
            if _clear(route, arm_index, p, PAVE - POLE_BACK - 0.3 if town else 3.5):
                if cur and last_s is not None and s + ds - last_s > 140:
                    if len(cur) > 1:
                        lines.append(cur)
                    cur = []
                cur.append([round(float(p[0]), 2), round(float(p[1]), 2), round(float(rng.uniform(8.0, 9.3)), 2)])
                last_s = s + ds
                placed = True
                break
        s += rng.uniform(42, 58) if placed else 20
    if len(cur) > 1:
        lines.append(cur)
    return lines


def _town_runs(zl, zr, min_len=150.0, bridge=100.0):
    town = (zl == rs.TOWN) | (zr == rs.TOWN)
    n = len(town)
    runs = []
    k = 0
    while k < n:
        if not town[k]:
            k += 1
            continue
        a = k
        while k < n and town[k]:
            k += 1
        runs.append([a, k])
    merged = []
    for a, b in runs:
        if merged and (a - merged[-1][1]) * SPACING < bridge:
            merged[-1][1] = b
        else:
            merged.append([a, b])
    return [(a * SPACING, b * SPACING) for a, b in merged if (b - a) * SPACING >= min_len]


BRIDGE_CLEAR = 20.0   # no road signs within this distance of either end of a bridge


def _off_bridges(s, bridges):
    """Route distance s moved just outside any bridge's no-sign zone (the nearer way out)."""
    for b in bridges:
        lo, hi = b["s0"] - BRIDGE_CLEAR, b["s1"] + BRIDGE_CLEAR
        if lo < s < hi:
            s = lo if s - lo < hi - s else hi
    return s


def build_furniture(route, zone_left, zone_right, arms, arm_index, places, osm, out_dir, seed, log=print,
                    bridges=(), plan=None):
    rng = np.random.default_rng([seed & 0xFFFFFFFF, 0xF00D])
    faces = SignFaces(out_dir)
    signs = []
    dropped = 0

    def sign(kind, p, face_dir, tex, **extra):
        nonlocal dropped
        if bridges:
            _, _, _, sp = route.nearest(np.array([p[0]]), np.array([p[1]]), 60.0)
            if any(b["s0"] - BRIDGE_CLEAR < float(sp[0]) < b["s1"] + BRIDGE_CLEAR for b in bridges):
                dropped += 1
                return
        signs.append({"type": kind, "x": round(float(p[0]), 2), "z": round(float(p[1]), 2),
                      "fx": round(float(face_dir[0]), 4), "fz": round(float(face_dir[1]), 4), "tex": tex, **extra})

    def facing(t, n, side):
        f = -t * math.cos(math.radians(8)) - n * side * math.sin(math.radians(8))  # towards oncoming rider, angled to the road
        return f / np.linalg.norm(f)

    # Town edges.
    for s0, s1 in _town_runs(zone_left, zone_right):
        mph = _route_maxspeed(osm, route, min(s0 + 60, s1)) or 30
        if s0 > 40:
            for side in (-1, 1):
                i, C, t, n = _frame(route, _off_bridges(s0 - 12, bridges))
                p = C + n * side * (route.half_width[i] + 1.3)
                if _clear(route, arm_index, p, 0.8, 0.8):
                    sign("speed", p, facing(t, n, side), faces.speed(mph))
            mid = _frame(route, (s0 + s1) / 2)[1]
            cand = sorted(places, key=lambda pl: math.hypot(pl["x"] - mid[0], pl["z"] - mid[1]))
            if cand and math.hypot(cand[0]["x"] - mid[0], cand[0]["z"] - mid[1]) < 2500:
                i, C, t, n = _frame(route, _off_bridges(s0 - 40, bridges))
                p = C + n * -1 * (route.half_width[i] + 1.6)
                if _clear(route, arm_index, p, 0.8, 0.8):
                    sign("village", p, facing(t, n, -1), faces.village(cand[0]["name"]))
        if s1 < route.length - 40:
            for side in (-1, 1):
                i, C, t, n = _frame(route, _off_bridges(s1 + 10, bridges))
                p = C + n * side * (route.half_width[i] + 1.3)
                if _clear(route, arm_index, p, 0.8, 0.8):
                    sign("nsl", p, facing(t, n, side), faces.national())

    # Fingerposts at side roads.
    nf = 0
    for a in arms or []:
        if a.kind != "road" or not places:
            continue
        P = a.J + a.n * (a.hw_main + 1.7) + a.t * (a.excl_a[0] - 1.8)
        if not _clear(route, arm_index, P, 1.0, 1.0):
            continue
        fingers, used = [], []
        for direction in (a.v, a.t):
            dest = _destination(places, a.J, direction, used)
            if dest is None:
                continue
            pl, dist = dest
            used.append(pl["name"])
            fingers.append({"dx": round(float(direction[0]), 4), "dz": round(float(direction[1]), 4),
                            "tex": faces.finger(f"{pl['name']}  {_miles(dist)}"),
                            "len": round(min(1.6, 0.75 + 0.045 * len(pl["name"])), 2)})
        if fingers:
            sign("finger", P, -a.t, "", fingers=fingers)
            nf += 1

    # Roadside plan furniture (plan.py): warning signs, footpath fingerposts, post boxes, grit bins,
    # snow poles, and cattle grids.
    props, grids = [], []
    for pr in (plan.props if plan is not None else []):
        i, C, t, n = _frame(route, pr["s"])
        side = pr["side"]
        p = C + n * side * (route.half_width[i] + pr["off"])
        if not _clear(route, arm_index, p, 0.6, 0.8):
            continue
        if pr["type"] == "warn":
            sign("warn", p, facing(t, n, side), faces.warn(pr["what"]))
        elif pr["type"] == "footpath":
            # The finger points along the path, away from the road into the field.
            sign("footpath", p, -t, faces.footpath(), fingers=[{"dx": round(float(n[0] * side), 4),
                                                                  "dz": round(float(n[1] * side), 4)}])
        else:
            props.append({"type": pr["type"], "x": round(float(p[0]), 2), "z": round(float(p[1]), 2),
                          "fx": round(float(-n[0] * side), 4), "fz": round(float(-n[1] * side), 4)})
    for g in (plan.grids if plan is not None else []):
        i, C, t, n = _frame(route, g["s"])
        grids.append({"x": round(float(C[0]), 2), "z": round(float(C[1]), 2), "dx": round(float(t[0]), 4),
                      "dz": round(float(t[1]), 4), "hw": round(float(route.half_width[i]), 2),
                      "gate_side": int(g["gate_side"]), "s": g["s"]})
    poles = _poles(route, arm_index, rng, zone_left, zone_right, verge=getattr(plan, "verge", None))
    data = {"poles": poles, "signs": signs, "props": props, "grids": grids}
    with open(os.path.join(out_dir, "furniture.json"), "w", encoding="utf-8") as f:
        json.dump(data, f, separators=(",", ":"))
    ns = sum(1 for s in signs if s["type"] != "finger")
    log(f"  Furniture: {sum(len(l) for l in poles)} telegraph poles in {len(poles)} lines, {ns} road signs, "
        f"{nf} fingerposts" + (f" ({dropped} kept off bridges)" if dropped else ""))
    return data
