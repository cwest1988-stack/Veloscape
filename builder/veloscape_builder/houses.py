"""Procedural house plots along the built-up stretches of the route.

Owner's rule (Nov 2026): houses do NOT follow the map. The map only says where the built-up areas
are (plan.town, from the density of OSM buildings); what stands there is made up: plots laid out
along the road, every building parallel with it, in a mix of types.

    terrace    a row of 3-6 two-storey houses, on the pavement or behind small front gardens
    cottage    1-3 low cottages (eaves ~3.6 m, steep roof), usually right on the pavement
    semi       a semi-detached pair, set back, a drive down each side
    detached   a house set back behind a front garden, garage at one side with a drive
    bungalow   a wide single-storey house, hipped or gabled, drive at one side
    flats      a 3-4 storey block, flat or shallow roof, forecourt parking in front

Streets keep a character: the roadside is cut into blocks of 70-180 m with one dominant type (70%
of its plots; 35% where that is flats), the two sides agreeing about half the time. Village edges are detached houses,
bungalows, semis and cottages with gaps; the middle of a town has the terraces and flats.

The layout is route-wide (one list per side, cached on the route), so tiles never overlap and a
rebuild gives the same street. scatter.TileScatter._house_plot turns a Plot into instances.
"""
from __future__ import annotations

import glob
import json
import os
from dataclasses import dataclass

import numpy as np

from .gpx import SPACING
from .noise import smoothstep

PAVE = 2.0          # m of pavement between the kerb and the plots (game road.gd PAVE_W)


def pave(plan, s, side) -> float:
    """m from the kerb to the back of the footway at route distance s on `side` (-1 left / +1 right):
    the pavement, plus the grass verge between kerb and footway where the plan has one."""
    v = getattr(plan, "verge", None) if plan is not None else None
    if v is None:
        return PAVE
    i = int(np.clip(round(float(s) / SPACING), 0, v.shape[1] - 1))
    return PAVE + float(v[0 if side < 0 else 1, i])
TYPES = ("terrace", "cottage", "semi", "detached", "bungalow", "flats")
SHALLOW = ("terrace", "cottage")   # fit on a narrow level shelf (steep hillsides)
DRIVE_W = 2.9       # m: a drive down the side of a house
FULL_REACH = 26.0   # m beyond the kerb a plot may need (plan.TOWN_SHELF)

# Share of each type at a village edge and in the middle of a town (TYPES order).
# Cottages belong to small villages (owner, 14 Nov 2026: "save cottages for small villages with a
# couple of houses, not urban areas"): a built-up stretch up to plan.SMALL_VILLAGE long is mostly
# cottages, with a few detached houses and bungalows and wider gaps; anything longer is a town and
# has none.
W_EDGE = np.array([0.07, 0.00, 0.26, 0.38, 0.29, 0.00])
W_CORE = np.array([0.43, 0.00, 0.23, 0.16, 0.10, 0.08])
W_VILLAGE = np.array([0.04, 0.58, 0.06, 0.20, 0.12, 0.00])
# Stone country (upland Britain): more cottages and terraces, fewer flats and bungalows.
STYLE_BIAS = {"stone": np.array([1.2, 1.5, 0.9, 1.0, 0.7, 0.5])}


MODEL_FRONT = 0.2   # m from the back of the pavement to a model's front edge
# Mini marts (owner, 15 Nov 2026: "add a model to add mini mart in sub urban areas, with a car park in
# front"): models in assets/models/house_shop/ (tools/blender/mini_mart.py), kind "shop" - not one of
# TYPES, so the house mix is unchanged. A plot becomes a shop now and then on the suburban streets of a
# town (not a small village, not right in its middle), never within SHOP_GAP of another on either side.
SHOP_P = 0.07       # chance per plot where one may go
SHOP_GAP = 600.0    # m between mini marts along the route
SHOP_CORE = 0.9     # only where town_dist's core weight is below this (the suburbs, not the centre)
# Landmarks (owner, 2 Dec 2026: "I want to add a church and graveyard model and a pub model. Church and graveyard
# will be village. Pub could be village or sub urban."): models in assets/models/house_church/ (village_church.py
# --house: church + walled churchyard) and house_pub/ (village_pub.py, three finishes). Not TYPES: plan_landmarks
# picks their sites route-wide before the houses are laid out, and frontage_plots puts them in the row.
LANDMARKS = ("church", "pub")
CHURCH_VILLAGE = 650.0  # m: built-up stretches up to this long are villages (a church each); longer ones are towns
LANDMARK_RUN = 90.0     # m of built-up road a village needs for a church or a pub
PUB_GAP = 800.0         # m between pubs along the route
PUB_CHURCH_GAP = 45.0   # m along the road between a village's pub and its church (either side of the road)
PUB_CORE = SHOP_CORE    # pubs in towns only where town_dist's core weight is below this (the suburbs)
SITE_EDGE = 10.0        # m a landmark keeps from each end of its built-up stretch
CLEAR_ARM = 9.0         # m beyond a side road's edge (same side) before a landmark plot may start
_models = None
_all_cards = None   # kind -> every card, including terrace end houses (role end_left / end_right)
_garages = None
GARAGE_SPACE = 3.7  # m of plot beside a kit house with a garage (a 3.1 m garage + gaps)
END_ROLES = ("end_left", "end_right")


def load_models() -> dict:
    """House models installed by tools/import_house_models.py: kind -> list of their house.json
    cards (width, depth and height in metres, houses in it, front offset ...), in folder order. Each
    card's "type" is its instance type, "house_<kind>:<folder>" (game models.gd registers the same
    names). With models, that kind of plot is built from them, sized to the one it draws; without,
    from the procedural boxes. VELOSCAPE_NO_HOUSE_MODELS=1 turns them off."""
    global _models, _all_cards, _garages
    if _models is None:
        _models, _all_cards, _garages = {}, {}, []
        if not os.environ.get("VELOSCAPE_NO_HOUSE_MODELS"):
            base = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "assets", "models")
            for kind in TYPES + ("garage", "shop") + LANDMARKS:
                cards = []
                for card in sorted(glob.glob(os.path.join(base, "house_" + kind, "*", "house.json"))):
                    try:
                        m = json.load(open(card, encoding="utf-8"))
                        if float(m["width"]) > 2.0 and float(m["depth"]) > 2.0:
                            m["type"] = "house_%s:%s" % (kind, os.path.basename(os.path.dirname(card)))
                            cards.append(m)
                    except (OSError, ValueError, KeyError):
                        continue
                if kind == "garage":
                    _garages = cards
                    continue
                if cards:
                    _all_cards[kind] = cards
                    # Terrace end houses are only used at the ends of a row (role_card).
                    pick = [c for c in cards if c.get("role") not in END_ROLES]
                    if pick:
                        _models[kind] = pick
    return _models


def role_card(kind: str, family: str, role: str):
    """A kit card of this kind, family and role (a terrace's end houses), or None."""
    load_models()
    for c in _all_cards.get(kind, []):
        if c.get("family") == family and c.get("role") == role:
            return c
    return None


def garage_cards() -> list:
    load_models()
    return _garages or []


def model_card(kind: str, variant: int = 0):
    """The card of one of a kind's models (None without models)."""
    cards = load_models().get(kind)
    return cards[variant % len(cards)] if cards else None


def model_front(card) -> float:
    """Metres from the back of the pavement to the model's front edge."""
    return float(card.get("front", MODEL_FRONT))


@dataclass
class Plot:
    s: float            # route distance where the plot starts
    side: int           # -1 left, +1 right
    kind: str           # one of TYPES
    width: float        # along the road, the whole plot
    units: int          # houses in a terrace / cottage row / semi pair
    depth: float        # front to back of the main building
    eaves: float        # m from the ground to the eaves
    setback: float      # m from the back of the pavement to the front wall
    body: float         # width of the main building (detached, bungalow, flats)
    garage: float       # width of an attached garage (0 = none)
    model: int = 0      # built from the installed house model: how many of it side by side (0 = procedural)
    variant: int = 0    # which of the kind's models (houses.model_card)

    @property
    def reach(self) -> float:
        """How far back from the kerb the plot needs level ground."""
        return PAVE + self.setback + self.depth + 1.0


def weights(core: float, style: str, village: bool = False) -> np.ndarray:
    w = W_VILLAGE if village else W_EDGE + (W_CORE - W_EDGE) * core
    w = w * STYLE_BIAS.get(style, 1.0)
    return w / w.sum()


def make_plot(kind: str, rng, s: float, side: int, models: dict | None = None) -> Plot:
    cards = (models or {}).get(kind)
    if cards:
        # The plot takes the size of the model it draws (one of the kind's, at random). A terrace
        # is one or two of it end to end (rows of townhouses: up to three).
        variant = int(rng.integers(len(cards)))
        m = cards[variant]
        n = 1
        if m.get("kit"):
            # House-kit models: a terrace is a row of 3-7 single houses (each placed square to the
            # road, ends with their gables); a detached house or bungalow keeps room for its garage.
            garage = GARAGE_SPACE if (m.get("garage") and garage_cards()) else 0.0
            if kind == "terrace":
                n = int(rng.integers(3, 8))
            elif kind == "cottage" and role_card(kind, m.get("family", ""), "end_left"):
                n = int(rng.choice([2, 3, 4], p=[0.45, 0.4, 0.15]))     # a row of cottages
            return Plot(s, side, kind, n * float(m["width"]) + garage, n * int(m.get("units", 1)), float(m["depth"]),
                        float(m.get("height", 6.0)), max(model_front(m), 0.0), float(m["width"]), garage, n, variant)
        if kind == "terrace":
            n = 2 if rng.random() < 0.45 else 1
            if int(m.get("units", 1)) <= 2 and rng.random() < 0.35:
                n += 1
        return Plot(s, side, kind, n * float(m["width"]), n * int(m.get("units", 1)), float(m["depth"]),
                    float(m.get("height", 6.0)), max(model_front(m), 0.0), float(m["width"]), 0.0, n, variant)
    if kind == "terrace":
        units = int(rng.integers(3, 7))
        uw = rng.uniform(4.8, 6.2)
        eaves = rng.uniform(5.2, 5.9) if rng.random() < 0.92 else rng.uniform(8.1, 8.6)
        setback = 0.0 if rng.random() < 0.55 else rng.uniform(1.5, 3.5)
        return Plot(s, side, kind, units * uw, units, rng.uniform(7.5, 9.0), eaves, setback, units * uw, 0.0)
    if kind == "cottage":
        units = int(rng.choice([1, 2, 3], p=[0.35, 0.40, 0.25]))
        uw = rng.uniform(6.0, 8.5)
        r = rng.random()
        setback = 0.0 if r < 0.5 else (rng.uniform(0.9, 1.5) if r < 0.75 else rng.uniform(2.0, 4.0))
        return Plot(s, side, kind, units * uw, units, rng.uniform(5.4, 6.4), rng.uniform(3.3, 3.9), setback,
                    units * uw, 0.0)
    if kind == "semi":
        uw = rng.uniform(6.0, 7.3)
        return Plot(s, side, kind, 2 * uw + 2 * DRIVE_W, 2, rng.uniform(7.5, 9.0), rng.uniform(5.2, 5.8),
                    rng.uniform(4.0, 7.0), 2 * uw, 0.0)
    if kind == "detached":
        body = rng.uniform(8.0, 11.0)
        garage = rng.uniform(3.0, 3.4) if rng.random() < 0.75 else 0.0
        side_room = garage if garage else DRIVE_W
        return Plot(s, side, kind, body + side_room + 2.6, 1, rng.uniform(7.0, 9.0), rng.uniform(5.2, 6.0),
                    rng.uniform(6.0, 9.0), body, garage)
    if kind == "bungalow":
        body = rng.uniform(10.0, 13.5)
        return Plot(s, side, kind, body + DRIVE_W + 2.4, 1, rng.uniform(8.0, 10.0), rng.uniform(2.7, 3.0),
                    rng.uniform(5.0, 8.0), body, 0.0)
    # flats
    body = rng.uniform(18.0, 30.0)
    storeys = 3 if rng.random() < 0.65 else 4
    return Plot(s, side, "flats", body + 4.0, 1, rng.uniform(11.0, 13.0), storeys * 2.9 + 0.2,
                rng.uniform(5.0, 8.0), body, 0.0)


def _village(plan, i: int) -> bool:
    """Sample i is in (or beside) a small village rather than a town."""
    sv = getattr(plan, "small_village", None) if plan is not None else None
    return bool(sv[i]) if sv is not None else False


def _estate(plan, i: int) -> bool:
    """Sample i is in (or beside) a stretch built-up only by an estate the map hasn't drawn (plan.estate, V-015):
    part of a town however short, so it gets no village church and its pub goes as a town's."""
    e = getattr(plan, "estate", None) if plan is not None else None
    return bool(e[int(i)]) if e is not None else False


def _characters(route, plan, seed: int) -> np.ndarray:
    """Dominant house type (index into TYPES) per side and route sample: blocks of 70-180 m."""
    n = route.n
    rng = np.random.default_rng([seed & 0xFFFFFFFF, 0xC4A2])
    out = np.zeros((2, n), np.int8)
    i = 0
    while i < n:
        j = min(n, i + int(rng.uniform(70.0, 180.0) / SPACING))
        mid = (i + j) // 2
        core = float(smoothstep(50.0, 200.0, plan.town_dist[mid])) if plan is not None else 0.6
        w = weights(core, plan.style if plan is not None else "", _village(plan, mid))
        left = int(rng.choice(len(TYPES), p=w))
        right = left if rng.random() < 0.55 else int(rng.choice(len(TYPES), p=w))
        out[0, i:j] = left
        out[1, i:j] = right
        i = j
    return out


def frontage_plots(route, plan, seed: int, side: int) -> list:
    """Every house plot along one side of the route, in route order. With a roadside plan they
    only stand in its villages and towns; without one they run the whole route and the caller keeps
    those that land in a TOWN zone."""
    cache = getattr(route, "_plot_cache", None)
    if cache is None:
        cache = route._plot_cache = {}
    if side in cache:
        return cache[side]
    if "char" not in cache:
        cache["char"] = _characters(route, plan, seed)
    if getattr(route, "is_street", False) and "landmarks" not in cache:
        _street_landmarks(route, plan, seed)
    char = cache["char"]
    si = 0 if side < 0 else 1
    n = route.n
    rng = np.random.default_rng([seed & 0xFFFFFFFF, 7 + side])
    town = plan.town if plan is not None else None
    if plan is not None and getattr(plan, "town_side", None) is not None:
        town = plan.town_side[si]          # no houses on the field side of a one-sided village
    shelf = getattr(plan, "shelf_plots", None) if plan is not None else None
    style = plan.style if plan is not None else ""
    plots: list[Plot] = []
    # Church / pub sites on this side (plan_landmarks, _street_landmarks): the row of houses makes room for each.
    sites = sorted((cache.get("landmarks") or {}).get(side, []))
    last_end = -1e9
    s = float(rng.uniform(0.0, 10.0))
    while s < route.length - 12.0:
        while sites and sites[0][0] < last_end + 1.0:      # (passed by: cannot happen with SITE_EDGE, kept safe)
            sites.pop(0)
        i = min(int(s / SPACING), n - 1)
        if town is not None and not town[i]:
            nxt = np.flatnonzero(town[i:])
            if not len(nxt):
                break
            s = (i + int(nxt[0])) * SPACING + float(rng.uniform(1.0, 7.0))
            continue
        core = float(smoothstep(50.0, 200.0, plan.town_dist[i])) if plan is not None else 0.6
        village = _village(plan, i)
        w = weights(core, style, village)
        dom = TYPES[char[si, i]]
        # 70% of a block is its own type (flats only 35%: one or two blocks, not a row of them).
        kind = dom if rng.random() < (0.35 if dom == "flats" else 0.7) else TYPES[int(rng.choice(len(TYPES), p=w))]
        models = load_models()
        shops = cache.setdefault("shops", [])
        if (models.get("shop") and not village and core < SHOP_CORE and rng.random() < SHOP_P
                and all(abs(s - q) > SHOP_GAP for q in shops)):
            kind = "shop"
        p = make_plot(kind, rng, s, side, models)
        # Level ground the plot can count on (less on a steep hillside): there only what fits.
        i1 = min(int((s + p.width) / SPACING) + 1, n)
        reach = float(shelf[si, i:i1].min()) if shelf is not None and i1 > i else FULL_REACH
        if p.reach > reach + 0.5:
            kind = SHALLOW[int(rng.integers(len(SHALLOW)))] if village else "terrace"
            p = make_plot(kind, rng, s, side, models)
            if p.reach > reach + 0.5:
                p = make_plot("terrace", rng, s, side, models)
            if p.reach > reach + 0.5:        # even the model is too deep here: a procedural row on the pavement
                p = make_plot(kind, rng, s, side)
                p.setback = min(p.setback, 1.2)
        if sites and s + p.width + 1.5 > sites[0][0]:
            # This plot would run into a landmark's site: the landmark goes there instead (the gap before
            # it is a garden), and the row carries on after it.
            ls, lkind, lvar = sites.pop(0)
            p = landmark_plot(lkind, lvar, ls, side)
            plots.append(p)
            last_end = ls + p.width
            s = last_end + float(rng.uniform(2.5, 6.0))
            continue
        if town is None or town[min(i1, n - 1)]:
            plots.append(p)
            last_end = s + p.width
            if p.kind == "shop":
                shops.append(s)
        # Side passages mostly; now and then a garden, a yard or an empty plot (more at the edges).
        wide = 0.6 if village else 0.25 + 0.3 * (1.0 - core)   # a small village is a few houses with gaps
        gap = rng.uniform(8.0, 22.0) if rng.random() < wide else rng.uniform(1.5, 4.0)
        s += p.width + float(gap)
    cache[side] = plots
    return plots


# -- side streets (owner, 2 Dec 2026: "carry on all houses for .5 miles from the road, so all turn offs and side
# streets look populated") ------------------------------------------------------------------------------------
STREET_START = 26.0     # m up a side street before its own plots start (the corner houses stand before that)


class StreetRoute:
    """A built-up side street (junctions.Arm with town_len) dressed as a route for the house code
    (frontage_plots, scatter._house_plot / _build_kit ...): points every SPACING from the junction, its
    half width, an exact nearest(), no second passes. is_street: no drive crossovers (those are the
    route's kerbs)."""
    is_street = True
    closed = False

    def __init__(self, arm):
        from scipy.spatial import cKDTree
        st = np.asarray(arm.st, np.float64)
        q = np.arange(0.0, float(st[-1]) + 1e-6, SPACING)
        self.x = np.interp(q, st, arm.pts[:, 0])
        self.z = np.interp(q, st, arm.pts[:, 1])
        self.y = np.interp(q, st, np.asarray(getattr(arm, "y_surf", arm.y), np.float64))
        self.n = len(q)
        self.length = float(q[-1])
        self.half_width = np.full(self.n, float(arm.hw), np.float32)
        self.duplicate = np.zeros(self.n, np.float32)
        self.town_len = float(arm.town_len)
        self.s_junction = float(arm.s)
        self._plot_cache = None
        k = 4
        t = np.arange((self.n - 1) * k + 1) / k
        i0 = np.minimum(np.floor(t).astype(int), self.n - 2)
        f = t - i0
        px = self.x[i0] + (self.x[i0 + 1] - self.x[i0]) * f
        pz = self.z[i0] + (self.z[i0 + 1] - self.z[i0]) * f
        self._t = t
        self._tree = cKDTree(np.column_stack([px, pz]))

    def nearest(self, px, pz, max_d):
        pts = np.column_stack([np.ravel(px), np.ravel(pz)])
        d, idx = self._tree.query(pts, distance_upper_bound=max_d)
        ok = np.isfinite(d)
        tt = np.zeros_like(d)
        tt[ok] = self._t[idx[ok]]
        i0 = np.minimum(np.floor(tt).astype(int), self.n - 2)
        f = tt - i0
        y = self.y[i0] + (self.y[i0 + 1] - self.y[i0]) * f
        hw = self.half_width[i0]
        shape = np.shape(px)
        return d.reshape(shape), y.reshape(shape), hw.reshape(shape), (tt * SPACING).reshape(shape)


class StreetPlan:
    """The roadside plan's answers for a side street: built-up from STREET_START to its town_len,
    further into the town the further up it goes, no verges, the route's style and village/town."""

    def __init__(self, street: StreetRoute, plan):
        q = np.arange(street.n) * SPACING
        self.town = (q >= STREET_START) & (q <= street.town_len)
        i = int(np.clip(round(street.s_junction / SPACING), 0, len(plan.town) - 1))
        td0 = float(plan.town_dist[i]) if getattr(plan, "town_dist", None) is not None else 100.0
        self.town_dist = (td0 + q).astype(np.float32)
        self.verge = np.zeros((2, street.n), np.float32)
        self.shelf_plots = np.full((2, street.n), FULL_REACH, np.float32)
        sv = getattr(plan, "small_village", None)
        self.small_village = np.full(street.n, bool(sv[i]) if sv is not None else False)
        self.style = plan.style
        self.regions = getattr(plan, "regions", None)    # British worlds (plan.py): the route's, for its landmarks
        self.root = plan            # the route's plan: its landmark register (a village's church may be up a street)
        self.i_junction = i


def streets_for(arms, plan, seed: int) -> list:
    """[(StreetRoute, StreetPlan, seed)] for every built-up side street, plots worked out (cached)."""
    out = []
    if plan is None:
        return out
    for k, a in enumerate(arms):
        if getattr(a, "town_len", 0.0) < STREET_START + 30.0 or a.kind != "road":
            continue
        sr = StreetRoute(a)
        sp = StreetPlan(sr, plan)
        sd = (seed * 131 + k * 7919 + int(a.s)) & 0xFFFFFFFF
        for side in (-1, 1):
            frontage_plots(sr, sp, sd, side)
        out.append((sr, sp, sd))
    return out


# -- landmarks: a parish church per village, pubs in villages and suburbs (owner, 2 Dec 2026) ------------------------
def landmark_card(kind: str, variant: int):
    return model_card(kind, variant)


def landmark_plot(kind: str, variant: int, s: float, side: int) -> Plot:
    """The plot of a church or pub model: the model's own size, built whole (scatter _build_model)."""
    m = landmark_card(kind, variant)
    return Plot(s, side, kind, float(m["width"]), 1, float(m["depth"]), float(m.get("height", 8.0)),
                max(model_front(m), 0.0), float(m["width"]), 0.0, 1, variant)


def _runs(mask) -> list:
    m = np.concatenate([[False], np.asarray(mask, bool), [False]]).astype(np.int8)
    d = np.diff(m)
    return list(zip(np.flatnonzero(d == 1).tolist(), np.flatnonzero(d == -1).tolist()))


def _site(route, plan, s: float, side: int, card, strict: bool, blocked=(), env=None):
    """Can a landmark (its card) stand at distance s on `side`? None if not, else how awkward the spot is
    (0 = dead straight and level). The church (strict) needs a near-straight, near-level stretch it can sit
    square to; a pub a little less. Also: all built-up, no second pass of the road, clear of `blocked` (s0, s1)
    ranges (side roads on this side, junction boxes, roundabouts, bridges), and level ground deep enough
    (plan.shelf_plots: a steep hillside has only 13 m)."""
    w = float(card["width"])
    n = route.n
    i0 = int(np.floor(s / SPACING))
    i1 = int(np.ceil((s + w) / SPACING))
    if i0 < 2 or i1 > n - 3:
        return None
    ts = getattr(plan, "town_side", None)
    town = plan.town if ts is None else ts[0 if side < 0 else 1]
    if not np.all(town[max(i0 - 2, 0):min(i1 + 3, n)]):
        return None
    dup = getattr(route, "duplicate", None)
    if dup is not None and np.any(dup[max(i0 - 6, 0):min(i1 + 7, n)]):
        return None
    for a, b in blocked:
        if a < s + w and b > s:
            return None
    p0 = np.array([route.x[i0], route.z[i0]], np.float64)
    p1 = np.array([route.x[i1], route.z[i1]], np.float64)
    chord = float(np.linalg.norm(p1 - p0))
    if chord < (0.97 if strict else 0.92) * w:
        return None
    t = (p1 - p0) / chord
    nrm = np.array([-t[1], t[0]]) * side
    off = (np.column_stack([route.x[i0:i1 + 1], route.z[i0:i1 + 1]]) - p0) @ nrm
    b_in, b_out = max(0.0, float(off.max())), max(0.0, float(-off.min()))
    if b_in > (1.0 if strict else 2.0) or b_out > (1.8 if strict else 3.0):
        return None
    y = np.asarray(route.y[i0:i1 + 1], np.float64)
    rise = float(y.max() - y.min()) / w
    if rise > (0.05 if strict else 0.07):
        return None
    shelf = getattr(plan, "shelf_plots", None)
    reach = PAVE + max(model_front(card), 0.0) + float(card["depth"]) + 1.0
    if shelf is not None and float(shelf[0 if side < 0 else 1, max(i0 - 1, 0):i1 + 2].min()) < reach + 0.5:
        return None
    if env is not None and not _ground_clear(route, plan, p0, t, nrm, chord, float(route.half_width[i0:i1 + 1].max()),
                                             s + w / 2, side, reach, env):
        return None
    return b_in + 0.5 * b_out + 20.0 * rise


def _ground_clear(route, plan, p0, t, nrm, chord, hw, s_mid, side, reach, env) -> bool:
    """The plot's ground (pavement to its back, 1 m past each end, every 2 m) is clear of every side road (its whole
    centre line: one that bends round behind the plot counts too), of carved stream / river channels with their
    banks, of lakes, and (up a side street) of the route itself. scatter._house_plot would turn the plot down
    there ("side road", "steep" at a channel's bank, "water"), and a landmark has no second site."""
    v0 = hw + pave(plan, s_mid, side)
    U, V = np.meshgrid(np.arange(-1.0, chord + 1.01, 2.0), np.arange(v0 + 0.5, hw + reach + 0.01, 2.0))
    P = p0 + np.outer(U.ravel(), t) + np.outer(V.ravel(), nrm)
    ai = env.get("arms")
    if ai is not None:
        d, idx = ai["tree"].query(P, distance_upper_bound=16.0)
        ok = np.isfinite(d)
        if ok.any():
            k = idx[ok]
            near = d[ok] < ai["hw"][k] + 2.0
            if env.get("skip") is not None:
                near &= ai["id"][k] != env["skip"]
            if near.any():
                return False
    water = env.get("water")
    if water is not None:
        if getattr(water, "river_tree", None) is not None:
            d, idx = water.river_tree.query(P, distance_upper_bound=40.0)
            ok = np.isfinite(d)
            if ok.any():
                half = water.river_data[idx[ok], 3] / 2.0
                if (d[ok] < half + 4.0 + 0.3 * half).any():
                    return False
        x0, z0 = P.min(0) - 6.0
        x1, z1 = P.max(0) + 6.0
        for lk in getattr(water, "lakes", ()) or ():
            bx0, bz0, bx1, bz1 = lk["bbox"]
            if bx0 < x1 and bx1 > x0 and bz0 < z1 and bz1 > z0:
                return False
    main = env.get("main")
    if main is not None:
        d = main.nearest(P[:, 0], P[:, 1], 30.0)[0]
        if (d < float(np.max(main.half_width)) + PAVE + 1.0).any():
            return False
    return True


def _arm_index(arms):
    """Every side road's centre line beyond the main road's edge, for _ground_clear: points, half widths, arm ids."""
    from scipy.spatial import cKDTree
    P, HW, ID = [], [], []
    for k, a in enumerate(arms or ()):
        try:
            st = np.asarray(a.st, np.float64)
            out = st > a.hw_main / max(float(np.dot(a.v, a.n)), 0.3) - 0.5
        except (TypeError, AttributeError, ValueError):
            continue
        if out.any():
            P.append(np.asarray(a.pts, np.float64)[out])
            HW.append(np.full(int(out.sum()), float(a.hw)))
            ID.append(np.full(int(out.sum()), k))
    if not P:
        return None
    return {"tree": cKDTree(np.vstack(P)), "hw": np.concatenate(HW), "id": np.concatenate(ID),
            "J": np.array([np.asarray(a.J, np.float64) for a in arms])}


def finish_weights(plan, kind: str, i: int) -> dict:
    """Weights of a landmark kind's model finishes (the cards' "finish"), for _pick_variant. Not British: pubs lean to
    the stone finish in stone country, to brick elsewhere (a finish not named weighs 1.2). British worlds (plan.regions,
    S3): the region's own "pub" (stone / render / brick) or "church" weights at route sample i (the village's middle);
    a finish the region does not list weighs nothing."""
    reg = getattr(plan, "regions", None) if plan is not None else None
    if reg is not None:
        idx = np.asarray(reg["idx"])
        r = int(idx[int(np.clip(i, 0, len(idx) - 1))])
        if r >= 0:
            w = reg["table"].regions[r].get(kind)
            if isinstance(w, dict):
                out = {str(k): float(v) for k, v in w.items()}
                out["*"] = 0.0
                return out
    style = getattr(plan, "style", "") if plan is not None else ""
    return {"stone": 3.0 if style == "stone" else 0.8, "brick": 0.6 if style == "stone" else 1.8, "*": 1.2}


def _pick_variant(kind: str, weights: dict, rng, used=None) -> int:
    """Which of a kind's models, by its finish (weights: finish_weights); each finish already used (used: variant ->
    times) a third as likely again, so a route's pubs are not all alike."""
    cards = load_models().get(kind) or []
    if len(cards) <= 1:
        return 0
    w = np.ones(len(cards))
    for k, c in enumerate(cards):
        f = c.get("finish", "")
        w[k] = weights.get(f, weights.get("*", 1.2))
        w[k] *= 0.33 ** (used or {}).get(k, 0)
    if not w.sum() > 0:         # (a region with no weight for any finish there is: every one alike)
        w = np.array([0.33 ** (used or {}).get(k, 0) for k in range(len(cards))])
    k = int(rng.choice(len(cards), p=w / w.sum()))
    if used is not None:
        used[k] = used.get(k, 0) + 1
    return k


def _scan(route, plan, card, s0: float, s1: float, strict: bool, blocked_by_side: dict, rng, avoid=(),
          keep=None, centre=None, env=None):
    """Best site for `card` with its start in [s0, s1] (2 m steps, both sides): (badness, s, side) or None.
    avoid: (a, b) ranges the plot may not touch (either side); keep(s) -> False drops a start; centre:
    (distance, scale) to stay near (the middle of a village)."""
    w = float(card["width"])
    best = None
    for side in (-1, 1):
        for s in np.arange(s0, s1 + 1e-6, 2.0):
            s = float(s)
            if any(a < s + w and b > s for a, b in avoid):
                continue
            if keep is not None and not keep(s):
                continue
            bad = _site(route, plan, s, side, card, strict, blocked_by_side.get(side, ()), env)
            if bad is None:
                continue
            if centre is not None:
                bad += 2.0 * abs(s + w / 2 - centre[0]) / max(centre[1], 1.0)
            bad += float(rng.uniform(0.0, 0.25))
            if best is None or bad < best[0]:
                best = (bad, s, side)
    return best


def plan_landmarks(route, plan, seed: int, arms=(), boxes=(), bridges=(), water=None, log=None):
    """Choose where the churches and pubs go, route-wide, before the houses are laid out (frontage_plots
    leaves their sites free). Owner (2 Dec 2026): one church per village (a built-up stretch up to
    CHURCH_VILLAGE long, not a town), on a plot wide and deep enough for the churchyard, never on a bend or slope
    that can't take it; pubs in villages (one each, PUB_CHURCH_GAP clear of the church) or in the suburbs of a
    town (not its centre), PUB_GAP apart along the route. Side roads on the same side, junction boxes,
    roundabouts and bridges keep them away. The register on the plan (plan._landmarks) lets a village whose
    main road had no room have its church or pub up one of its side streets (_street_landmarks)."""
    cache = getattr(route, "_plot_cache", None)
    if cache is None:
        cache = route._plot_cache = {}
    sites = {-1: [], 1: []}
    cache["landmarks"] = sites
    models = load_models()
    if plan is None or not (models.get("church") or models.get("pub")):
        return sites
    reg = {"church_runs": set(), "pub_runs": set(), "pub_s": [], "length": float(route.length),
           "closed": bool(getattr(route, "closed", False)), "planned": []}
    plan._landmarks = reg
    rng = np.random.default_rng([seed & 0xFFFFFFFF, 0x7C4C])
    n = route.n
    runs = _runs(plan.town)
    # One village across a loop's lap line is two runs here: give them one id.
    ids = list(range(len(runs)))
    if reg["closed"] and len(runs) > 1 and runs[0][0] == 0 and runs[-1][1] >= n:
        ids[-1] = 0
    reg["run_of"] = np.full(n, -1, np.int32)
    for k, (a, b) in enumerate(runs):
        reg["run_of"][a:b] = ids[k]
    # The middle of each village's longest built-up run: British worlds take its landmarks' finishes from the region
    # there (finish_weights).
    mid_of = {}
    for k, (a, b) in enumerate(runs):
        if ids[k] not in mid_of or b - a > mid_of[ids[k]][1]:
            mid_of[ids[k]] = ((a + b) // 2, b - a)
    reg["mid_of"] = {v: m for v, (m, _len) in mid_of.items()}
    blocked = {-1: [], 1: []}
    for arm in arms or ():
        r = float(getattr(arm, "hw", 3.0)) + CLEAR_ARM
        blocked[int(arm.side)].append((float(arm.s) - r, float(arm.s) + r))
    for bx in boxes or ():
        r = float(bx.get("r", 12.0)) + 15.0
        for sd in (-1, 1):
            blocked[sd].append((float(bx["s"]) - r, float(bx["s"]) + r))
    for p in getattr(route, "rb_passes", None) or ():
        for sd in (-1, 1):
            blocked[sd].append((float(p["a"]) - 15.0, float(p["b"]) + 15.0))
    for br in bridges or ():
        for sd in (-1, 1):
            blocked[sd].append((float(br["s0"]) - 10.0, float(br["s1"]) + 10.0))
    env = {"arms": _arm_index(arms), "water": water}
    reg["env"] = env
    if os.environ.get("VELOSCAPE_LANDMARK_TEST") == "streets":
        return sites          # testing: nothing on the road, so every village tries its side streets (_street_landmarks)
    dup = getattr(route, "duplicate", None)

    def village_pieces(vid):
        # (a stretch that is all a second pass of the road - an out-and-back's way home - has its houses drawn on the
        # way out: it is no village of its own)
        return [(a, b) for k, (a, b) in enumerate(runs) if ids[k] == vid
                and (dup is None or float(np.mean(np.asarray(dup[a:b]) > 0)) < 0.5)]

    churches = {}
    # 1. A church for each village.
    if models.get("church"):
        for vid in sorted(set(ids)):
            pieces = village_pieces(vid)
            if not pieces:
                continue
            length = float(plan.town_len[pieces[0][0]])
            if (length > CHURCH_VILLAGE or _estate(plan, pieces[0][0])
                    or sum(b - a for a, b in pieces) * SPACING < LANDMARK_RUN):
                continue
            var = _pick_variant("church", finish_weights(plan, "church", reg["mid_of"][vid]), rng)
            card = landmark_card("church", var)
            best = None
            for a, b in pieces:
                got = _scan(route, plan, card, a * SPACING + SITE_EDGE, b * SPACING - SITE_EDGE - float(card["width"]),
                            True, blocked, rng, centre=((a + b) / 2 * SPACING, (b - a) * SPACING), env=env)
                if got is not None and (best is None or got[0] < best[0]):
                    best = got
            if best is None:
                reg["planned"].append(("church", None, vid, "village at km %.2f (%.0f m): no church site on the road"
                                       % (pieces[0][0] * SPACING / 1000.0, length)))
                continue
            _, s, side = best
            sites[side].append((s, "church", var))
            churches[vid] = (s, s + float(card["width"]))
            reg["church_runs"].add(vid)
            reg["planned"].append(("church", s, side, "route"))
    # 2. Pub candidates: the best spot in each village, and at each suburban end of a town.
    cands = []
    if models.get("pub"):
        for vid in sorted(set(ids)):
            pieces = village_pieces(vid)
            if not pieces:
                continue
            length = float(plan.town_len[pieces[0][0]])
            village = length <= CHURCH_VILLAGE and not _estate(plan, pieces[0][0])
            if village and sum(b - a for a, b in pieces) * SPACING < LANDMARK_RUN:
                continue
            var = _pick_variant("pub", finish_weights(plan, "pub", reg["mid_of"][vid]), rng)
            card = landmark_card("pub", var)
            pw = float(card["width"])
            avoid = []
            if vid in churches:
                c0, c1 = churches[vid]
                avoid.append((c0 - PUB_CHURCH_GAP, c1 + PUB_CHURCH_GAP))
            for a, b in pieces:
                lo, hi = a * SPACING + SITE_EDGE, b * SPACING - SITE_EDGE - pw
                if village:
                    got = _scan(route, plan, card, lo, hi, False, blocked, rng, avoid=avoid, env=env)
                    if got is not None:
                        cands.append((0, got[0], got[1], got[2], var, vid))
                    continue

                # a town: its suburbs only (core weight below PUB_CORE over the whole plot), each end apart
                def suburb(s, pw=pw):
                    i0, i1 = int(s / SPACING), min(int((s + pw) / SPACING) + 1, n)
                    return float(np.max(smoothstep(50.0, 200.0, plan.town_dist[i0:i1]))) < PUB_CORE
                mid = (a + b) / 2 * SPACING
                for e0, e1 in ((lo, min(hi, mid - pw)), (max(lo, mid), hi)):
                    if e1 < e0:
                        continue
                    got = _scan(route, plan, card, e0, e1, False, blocked, rng, avoid=avoid, keep=suburb, env=env)
                    if got is not None:
                        cands.append((1, got[0], got[1], got[2], var, vid))
    # Villages first, then the straightest spots, each PUB_GAP from every pub taken (round a loop too).
    L = float(route.length)

    def gap(s, q):
        d = abs(s - q)
        return min(d, L - d) if reg["closed"] else d
    used = reg.setdefault("pub_finishes", {})
    for pri, bad, s, side, var, vid in sorted(cands, key=lambda c: (c[0], c[1])):
        if vid in reg["pub_runs"] and pri == 0:
            continue
        if any(gap(s, q) < PUB_GAP for q in reg["pub_s"]):
            continue
        var = _pick_variant("pub", finish_weights(plan, "pub", reg["mid_of"][vid]), rng, used)   # (one size: still fits)
        sites[side].append((s, "pub", var))
        reg["pub_s"].append(s)
        if pri == 0:
            reg["pub_runs"].add(vid)
        reg["planned"].append(("pub", s, side, "suburb" if pri else "route"))
    for sd in sites:
        sites[sd].sort()
    if log is not None:
        log("  Landmarks planned on the road: " + landmark_summary(reg, street=False))
    return sites


def landmark_summary(reg, street=None) -> str:
    """'2 churches (km 3.10 L, 11.95 R), 3 pubs (...)' from a plan's register (street: None = all, False =
    on the road only, True = up side streets only); villages without room listed after."""
    def pick(kind):
        return [(s, sd, w) for k, s, sd, w in reg.get("planned", []) if k == kind and s is not None
                and (street is None or (w.startswith("side street") == street))]
    out = []
    for kind, plural in (("church", "churches"), ("pub", "pubs")):
        got = pick(kind)
        where = ", ".join("%.2f %s%s" % (s / 1000.0, "L" if sd < 0 else "R",
                                         " %s" % w if w != "route" else "") for s, sd, w in got)
        out.append("%d %s%s" % (len(got), kind if len(got) == 1 else plural, " (km %s)" % where if got else ""))
    miss = [w for k, s, _, w in reg.get("planned", []) if s is None]
    return ", ".join(out) + (("; " + "; ".join(miss)) if miss and street is not True else "")


def _street_landmarks(street, splan, seed: int):
    """A built-up side street's church or pub: only for a village whose main road had no room for one (its
    church) or no pub yet, or a suburb street PUB_GAP from every pub; registered on the route's plan."""
    cache = street._plot_cache
    if cache is None:
        cache = street._plot_cache = {}
    sites = {-1: [], 1: []}
    cache["landmarks"] = sites
    root = getattr(splan, "root", None)
    reg = getattr(root, "_landmarks", None) if root is not None else None
    if reg is None or "run_of" not in reg:
        return sites
    i = int(splan.i_junction)
    vid = int(reg["run_of"][i])
    if vid < 0:
        near = np.flatnonzero(reg["run_of"] >= 0)
        if not len(near):
            return sites
        vid = int(reg["run_of"][near[np.argmin(np.abs(near - i))]])
    village = float(root.town_len[i]) <= CHURCH_VILLAGE and not _estate(root, i)
    mid = int(reg.get("mid_of", {}).get(vid, i))     # the village's middle on the route (finish_weights)
    rng = np.random.default_rng([seed & 0xFFFFFFFF, 0x5713])
    env = dict(reg.get("env") or {})
    ai = env.get("arms")
    if ai is not None:        # the street's own arm is the street: not in the way
        env["skip"] = int(np.argmin(np.hypot(ai["J"][:, 0] - street.x[0], ai["J"][:, 1] - street.z[0])))
    env["main"] = getattr(root, "route", None)
    models = load_models()
    lo, hi_end = STREET_START + 4.0, street.town_len - SITE_EDGE
    taken = []
    if village and models.get("church") and vid not in reg["church_runs"]:
        var = _pick_variant("church", finish_weights(splan, "church", mid), rng)
        card = landmark_card("church", var)
        got = _scan(street, splan, card, lo, hi_end - float(card["width"]), True, {}, rng, env=env)
        if got is not None:
            _, q, side = got
            sites[side].append((q, "church", var))
            taken.append((q - PUB_CHURCH_GAP, q + float(card["width"]) + PUB_CHURCH_GAP))
            reg["church_runs"].add(vid)
            reg["planned"].append(("church", street.s_junction, side, "side street, %.0f m up" % q))
            # (the village no longer lacks a church)
            reg["planned"] = [e for e in reg["planned"] if not (e[0] == "church" and e[1] is None and e[2] == vid)]
    if models.get("pub"):
        L = reg["length"]

        def gap(q):
            d = abs(street.s_junction - q)
            return min(d, L - d) if reg["closed"] else d
        want = (village and vid not in reg["pub_runs"]) or (not village and float(splan.town_dist[0]) < 120.0)
        if want and all(gap(q) >= PUB_GAP for q in reg["pub_s"]):
            var = _pick_variant("pub", finish_weights(splan, "pub", mid), rng, reg.setdefault("pub_finishes", {}))
            card = landmark_card("pub", var)
            pw = float(card["width"])
            keep = None
            if not village:
                def keep(q, pw=pw):
                    i1 = min(int((q + pw) / SPACING) + 1, street.n - 1)
                    return float(smoothstep(50.0, 200.0, splan.town_dist[i1])) < PUB_CORE
            got = _scan(street, splan, card, lo, hi_end - pw, False, {}, rng, avoid=taken, keep=keep, env=env)
            if got is not None:
                _, q, side = got
                sites[side].append((q, "pub", var))
                reg["pub_s"].append(street.s_junction)
                if village:
                    reg["pub_runs"].add(vid)
                reg["planned"].append(("pub", street.s_junction, side, "side street, %.0f m up" % q))
    for sd in sites:
        sites[sd].sort()
    return sites


def finish_landmarks(plan):
    """After the route and its side streets are planned: drop the lookups only planning needed (the plan goes to
    every tile worker)."""
    reg = getattr(plan, "_landmarks", None)
    if reg is not None:
        reg.pop("env", None)
