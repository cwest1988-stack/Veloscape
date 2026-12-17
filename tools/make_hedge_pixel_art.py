"""Veloscape HD-2D: pixel-art hedgerows (owner, 29 Nov 2026: "i want the exact same pixel style heges and walls.
make them", with the reference picture of an overgrown hawthorn / hazel lane).

  .venv\\Scripts\\python.exe -I tools\\make_hedge_pixel_art.py [--out assets\\textures_hd2d\\country]
      [--sheet <png>] [--seed N]

Drawn like sprite art, not photos or noise: every leaf is a stamp of 1-6 texels (a lit texel at its upper left,
a dark one at its lower right) hung on a one-texel twig; leaves gather in sprigs and spur rosettes; rosettes lie
in three layers (back dark, middle, front lit) over a near-black interior, so the face is small leaf clusters with
dark holes into the hedge. 32 texels per metre, the house kit's density (a leaf is 1-2 texels = 3-6 cm, a real
hawthorn / hazel leaf).

The textures hold CODES, not colours, so one picture serves every season and species (the game picks the palette
row): RGBA8, filter nearest,
    R = tone (0..7) x 32 + 8 x (a twig lies under this leaf) + 4
    G = class x 16 + 8   (classes below)
    B = a random number per leaf cluster / plant (each cluster turns and drops its leaves at its own time)
    A = 255 drawn, 0 empty (cards only; the body tile is solid)

Writes into --out (fork-only folder; only game_hd2d reads it):
    hedge_tile.png     64 x 64 texels (2 x 2 m), seamless: the hedge's body (UV = metres along the run / round it)
    hedge_tile_low.png 64 x 64: a garden (privet) hedge's body, smaller denser leaves, fewer holes
    hedge_cards.png    512 x 512 atlas of cut-out cards (hedge sprigs, clumps, top shoots, foot plants)
    hedge_pal.png      16 x (palettes x 12): palette p, month m (0 = March) in row p x 12 + m; columns 0-7 the
                       tones, 8 = the body tile's mean with this palette (far body), 9 = a card's mean (far cards);
                       alpha 0 = not drawn that month (bare twigs, flowers out of season)
    hedge_art.json     the cards (name, kind, rect in texels, foot), classes, palettes, ppm
"""
import argparse, json, math, os, random
import numpy as np
from PIL import Image

PPM = 32
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

# ---- classes (G channel) ----
HOLE, LEAF, TWIG, SPOT, IVY, GRASS, NETTLE, UMBEL, STEM, BLEAF, CANE, BFRUIT, PINK, YELLOW, WHITE, OUTLINE = range(16)
CLASS_NAMES = ["hole", "leaf", "twig", "spot", "ivy", "grass", "nettle", "umbel", "stem", "bramble_leaf",
               "bramble_cane", "bramble_fruit", "pink", "yellow", "white", "outline"]

# ---- palettes (rows of hedge_pal.png, 12 months each) ----
PAL_NAMES = ["hole", "hawthorn", "hazel", "maple", "holly", "ivy", "twig", "privet", "spot", "grass", "nettle",
             "umbel", "stem", "bramble_leaf", "bramble_cane", "bramble_fruit", "pink", "yellow", "white", "outline",
             "dead", "blossom_hazel"]
P = {n: i for i, n in enumerate(PAL_NAMES)}
MONTHS = ["Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec", "Jan", "Feb"]


def hx(s):
    s = s.lstrip("#")
    return np.array([int(s[i:i + 2], 16) for i in (0, 2, 4)], float)


def ramp(*hexes):
    return [hx(h) for h in hexes]


def lerp_ramp(a, b, t):
    return [x * (1 - t) + y * t for x, y in zip(a, b)]


def desat(r, k):
    """Each tone part way to its own grey, the lights most (pixel-art lights go pale, not neon)."""
    out = []
    for t, c in enumerate(r):
        g = c @ np.array([0.30, 0.59, 0.11])
        f = k * (0.35 + 0.65 * t / 7.0)
        out.append(c * (1 - f) + g * f)
    return out


# Ramps: 8 tones dark -> light, hue-shifted (shadows to blue-green, lights to warm yellow). sRGB.
# (Calibrated against the reference in game: the renderer brightens and saturates; these are albedos.)
R_HAW_SPRING = ramp("#10180a", "#1a2810", "#273a14", "#36501a", "#4a6820", "#648429", "#84a034", "#aabe4a")
R_HAW_SUMMER = ramp("#090f06", "#121c0b", "#1b2a10", "#253815", "#32481a", "#465c24", "#667a34", "#9aa25a")
R_HAW_LATE = ramp("#10140a", "#1a200e", "#262d12", "#343c17", "#454c1c", "#5a5e23", "#76742e", "#9c9440")
R_HAW_OCT = ramp("#180f08", "#26160a", "#36200d", "#482c10", "#5c3a14", "#704a1a", "#866024", "#a07a34")
R_HAW_NOV = ramp("#170d07", "#231309", "#321a0b", "#42230d", "#542e10", "#663a14", "#7a4a1c", "#925e28")
R_HAZ_SUMMER = ramp("#0b1408", "#14220d", "#1e3112", "#2a4217", "#38561d", "#4c6c27", "#6c8a38", "#9cb05a")
R_HAZ_OCT = ramp("#1a1608", "#28220b", "#3a300f", "#4e4214", "#64561a", "#7a6a20", "#94822a", "#b09c3a")
R_HAZ_NOV = ramp("#1a1208", "#271b0a", "#36260d", "#483210", "#5c4014", "#704e1a", "#866024", "#9e7630")
R_MAP_OCT = ramp("#1c1406", "#2c1e08", "#402c0a", "#56400c", "#6e5410", "#866818", "#a07e22", "#bc9830")
R_HOLLY = ramp("#060d07", "#0b150b", "#10200f", "#162a13", "#1d3618", "#26441e", "#355a2a", "#6a8a5c")
R_IVY = ramp("#070e07", "#0d180b", "#132210", "#1a2d14", "#223a19", "#2c481e", "#3b5a26", "#527034")
R_PRIVET = ramp("#0b1408", "#13200c", "#1c2c10", "#263a14", "#324a18", "#40581c", "#526a22", "#6c802e")
R_TWIG = ramp("#14110d", "#1e1914", "#29221a", "#352c22", "#41372a", "#4e4333", "#5e523f", "#71644e")
R_TWIG_SHADE = ramp("#0b0a07", "#110f0b", "#17140f", "#1d1913", "#231e17", "#2a241b", "#322b20", "#3b3326")
R_HOLE = ramp("#050704", "#0a0d06", "#10130a", "#15180d", "#1b1e10", "#212313", "#272916", "#2d2f19")
R_HOLE_BARE = ramp("#0a0908", "#12100d", "#1a1712", "#211d17", "#28231b", "#2f291f", "#363023", "#3d3627")
R_DEAD = ramp("#1a1009", "#26170c", "#331f0f", "#412812", "#503216", "#5f3d1b", "#704a22", "#82592b")
R_GRASS_SUMMER = ramp("#0e1a08", "#15280c", "#1e3810", "#294a14", "#365c19", "#466e20", "#5c822a", "#789a36")
R_GRASS_SPRING = ramp("#121e09", "#1c2e0d", "#284012", "#355416", "#46681a", "#5a7e20", "#72942a", "#90aa3a")
R_GRASS_AUT = ramp("#16160a", "#22200d", "#302c12", "#3e3a17", "#4e481c", "#5e5622", "#72682a", "#8a7e36")
R_GRASS_WIN = ramp("#16140d", "#211d13", "#2c2719", "#38311f", "#443c25", "#52482c", "#625634", "#74663e")
R_NETTLE = ramp("#0a1208", "#101c0c", "#172610", "#1e3214", "#263e18", "#304c1c", "#3e5c22", "#52702c")
R_NETTLE_AUT = ramp("#14120a", "#1e1a0e", "#2a2412", "#363016", "#423a1a", "#50461e", "#5e5224", "#70622c")
R_UMBEL = ramp("#5c5c50", "#7a7a6c", "#94947f", "#aaa996", "#bebda9", "#d0cfbb", "#e0dfcc", "#eeeedd")
R_UMBEL_SEED = ramp("#1e1c10", "#2a2614", "#383218", "#463e1c", "#544a22", "#625628", "#72642e", "#847436")
R_STEM = ramp("#101a0a", "#18260e", "#223212", "#2c3e16", "#384c1a", "#465a1e", "#566a24", "#6a7c2c")
R_STEM_DRY = ramp("#1a160e", "#252014", "#312a19", "#3d341f", "#4a3f25", "#584b2c", "#685834", "#7a683e")
R_BLEAF = ramp("#0a1109", "#101a0d", "#162411", "#1d2e15", "#25391a", "#2e451e", "#3b5424", "#4e682e")
R_BLEAF_AUT = ramp("#1a0b0c", "#28100f", "#381612", "#481c16", "#58241a", "#682e1e", "#7a3a24", "#8e4a2e")
R_CANE = ramp("#160c0e", "#211214", "#2c181a", "#381f20", "#442627", "#522e2e", "#613837", "#734442")
R_FLOWER_BR = ramp("#8a6a6e", "#a07c80", "#b48e92", "#c6a0a2", "#d4b0b0", "#dec0bf", "#e8cecd", "#f2dcdb")
R_BERRY = ramp("#0c0608", "#16090d", "#200c12", "#2c1018", "#3a141e", "#4a1a26", "#5c2230", "#702c3a")
R_BERRY_RED = ramp("#300808", "#420a0a", "#560e0e", "#6a1210", "#7e1814", "#922018", "#a62a1e", "#ba3626")
R_PINK = ramp("#6a1a38", "#801f44", "#962650", "#aa2e5c", "#bc3868", "#cc4674", "#da5882", "#e66e92")
R_YELLOW = ramp("#7a6008", "#927208", "#aa860a", "#c09a0e", "#d2ac14", "#e0bc1e", "#ecca2c", "#f6d840")
R_WHITE = ramp("#7a7a6e", "#8e8e80", "#a2a292", "#b4b4a4", "#c4c4b4", "#d2d2c2", "#dedece", "#eaeada")
R_OUTLINE = ramp(*(["#080a05"] * 8))
R_BLOSSOM = ramp("#a09a8c", "#b4ae9e", "#c6c0b0", "#d4cfbf", "#dfdacb", "#e8e4d6", "#f0ecdf", "#f8f5ea")
R_HAWS = ramp("#2a0606", "#3a0808", "#4c0a0a", "#5e0e0c", "#701210", "#821814", "#942018", "#a82a1e")
R_CATKIN = ramp("#4a4214", "#5a5018", "#6a5e1c", "#7a6c22", "#8a7a28", "#9a8830", "#aa9838", "#bca842")
R_HAW_SPRING, R_HAW_LATE = desat(R_HAW_SPRING, 0.12), desat(R_HAW_LATE, 0.15)
R_HAW_SUMMER, R_HAZ_SUMMER = desat(R_HAW_SUMMER, 0.12), desat(R_HAZ_SUMMER, 0.12)   # lights a touch paler
NONE = None   # not drawn that month


def months_pal(spec):
    """spec: dict month index -> ramp (or None); missing months copy the previous one."""
    out = []
    cur = None
    for m in range(12):
        if m in spec:
            cur = spec[m]
        out.append(cur)
    return out


# months: 0 Mar 1 Apr 2 May 3 Jun 4 Jul 5 Aug 6 Sep 7 Oct 8 Nov 9 Dec 10 Jan 11 Feb
def palettes():
    pal = {}
    pal["hole"] = months_pal({0: R_HOLE_BARE, 1: lerp_ramp(R_HOLE_BARE, R_HOLE, 0.6), 2: R_HOLE, 8: lerp_ramp(R_HOLE, R_HOLE_BARE, 0.5), 9: R_HOLE_BARE})
    pal["hawthorn"] = months_pal({0: NONE, 1: R_HAW_SPRING, 2: lerp_ramp(R_HAW_SPRING, R_HAW_SUMMER, 0.5), 3: R_HAW_SUMMER,
                                  6: R_HAW_LATE, 7: R_HAW_OCT, 8: R_HAW_NOV, 9: NONE})
    pal["hazel"] = months_pal({0: NONE, 1: lerp_ramp(R_HAW_SPRING, R_HAZ_SUMMER, 0.3), 2: R_HAZ_SUMMER, 6: lerp_ramp(R_HAZ_SUMMER, R_HAZ_OCT, 0.3),
                               7: R_HAZ_OCT, 8: R_HAZ_NOV, 9: NONE})
    pal["maple"] = months_pal({0: NONE, 1: R_HAW_SPRING, 2: R_HAZ_SUMMER, 6: lerp_ramp(R_HAZ_SUMMER, R_MAP_OCT, 0.4), 7: R_MAP_OCT,
                               8: lerp_ramp(R_MAP_OCT, R_HAZ_NOV, 0.5), 9: NONE})
    pal["holly"] = months_pal({0: R_HOLLY})
    pal["ivy"] = months_pal({0: R_IVY})
    # twigs inside a hedge in leaf are in its deep shade; bare, they show grey-brown
    pal["twig"] = months_pal({0: R_TWIG, 1: lerp_ramp(R_TWIG, R_TWIG_SHADE, 0.6), 2: R_TWIG_SHADE, 7: lerp_ramp(R_TWIG, R_TWIG_SHADE, 0.5), 8: R_TWIG})
    pal["privet"] = months_pal({0: lerp_ramp(R_PRIVET, R_HAW_LATE, 0.3), 2: R_PRIVET, 8: lerp_ramp(R_PRIVET, R_HAW_LATE, 0.3)})
    # the flower spot on hawthorn: May blossom, haws from September to February
    pal["spot"] = months_pal({0: NONE, 2: R_BLOSSOM, 3: NONE, 6: R_HAWS, 0 + 12: None})
    pal["spot"][9] = pal["spot"][10] = pal["spot"][11] = R_HAWS
    pal["grass"] = months_pal({0: lerp_ramp(R_GRASS_WIN, R_GRASS_SPRING, 0.5), 1: R_GRASS_SPRING, 3: R_GRASS_SUMMER,
                               5: lerp_ramp(R_GRASS_SUMMER, R_GRASS_AUT, 0.35), 7: R_GRASS_AUT, 8: lerp_ramp(R_GRASS_AUT, R_GRASS_WIN, 0.5),
                               9: R_GRASS_WIN})
    pal["nettle"] = months_pal({0: NONE, 1: R_NETTLE, 7: R_NETTLE_AUT, 9: NONE})
    pal["umbel"] = months_pal({0: NONE, 1: R_UMBEL, 6: R_UMBEL_SEED, 7: NONE})   # cow parsley, then hogweed
    pal["stem"] = months_pal({0: R_STEM_DRY, 1: R_STEM, 6: lerp_ramp(R_STEM, R_STEM_DRY, 0.5), 7: R_STEM_DRY})
    pal["bramble_leaf"] = months_pal({0: lerp_ramp(R_BLEAF, R_BLEAF_AUT, 0.4), 1: R_BLEAF, 7: lerp_ramp(R_BLEAF, R_BLEAF_AUT, 0.7),
                                      8: R_BLEAF_AUT, 9: lerp_ramp(R_BLEAF, R_BLEAF_AUT, 0.6)})
    pal["bramble_cane"] = months_pal({0: R_CANE})
    pal["bramble_fruit"] = months_pal({0: NONE, 3: R_FLOWER_BR, 5: R_BERRY_RED, 6: R_BERRY, 7: NONE})
    pal["pink"] = months_pal({0: NONE, 1: R_PINK, 7: NONE})
    pal["yellow"] = months_pal({0: NONE, 2: R_YELLOW, 6: NONE})
    pal["white"] = months_pal({0: R_WHITE, 8: NONE, 12 - 1: R_WHITE})
    pal["white"][9] = pal["white"][10] = NONE
    pal["outline"] = months_pal({0: R_OUTLINE})
    pal["dead"] = months_pal({0: R_DEAD})
    pal["blossom_hazel"] = months_pal({0: R_CATKIN, 1: NONE, 10: R_CATKIN})   # hazel catkins Jan-Mar
    return pal


# ---------------------------------------------------------------- drawing
class Canvas:
    def __init__(self, w, h, wrap=False, solid=False):
        self.w, self.h, self.wrap = w, h, wrap
        self.tone = np.zeros((h, w), np.uint8)
        self.cls = np.zeros((h, w), np.uint8)
        self.rnd = np.zeros((h, w), np.uint8)
        self.alpha = np.zeros((h, w), np.uint8)
        self.under = np.zeros((h, w), bool)
        if solid:
            self.alpha[:] = 255

    def put(self, x, y, cls, tone, rnd):
        x, y = int(round(x)), int(round(y))
        if self.wrap:
            x %= self.w
            y %= self.h
        elif not (0 <= x < self.w and 0 <= y < self.h):
            return
        tone = int(max(0, min(7, tone)))
        if cls in (LEAF, IVY, BLEAF, PRIVET_CLS) and self.alpha[y, x] and self.cls[y, x] in (TWIG, CANE, STEM):
            self.under[y, x] = True
        elif cls in (TWIG, CANE, STEM, HOLE):
            self.under[y, x] = False
        self.tone[y, x] = tone
        self.cls[y, x] = cls
        self.rnd[y, x] = rnd
        self.alpha[y, x] = 255

    def get(self, x, y):
        if self.wrap:
            return self.alpha[y % self.h, x % self.w], self.cls[y % self.h, x % self.w]
        if 0 <= x < self.w and 0 <= y < self.h:
            return self.alpha[y, x], self.cls[y, x]
        return 0, 0


PRIVET_CLS = LEAF   # privet uses the leaf class (the garden material's palette makes it privet)

# Leaf stamps: (dx, dy, tone offset). +1 = the lit upper-left texel, -1 = the shaded lower-right.
STAMPS = {
    "haw": [   # hawthorn: small lobed leaves, 2-5 texels
        [(0, 0, 1), (1, 0, 0), (0, 1, 0), (1, 1, -1)],
        [(0, 0, 1), (0, 1, 0)],
        [(0, 0, 1), (1, 0, 0)],
        [(1, 0, 1), (0, 1, 1), (1, 1, 0), (2, 1, 0), (1, 2, -1)],
        [(0, 0, 1), (1, 0, 0), (1, 1, 0), (2, 1, -1)],
        [(0, 0, 1), (0, 1, 0), (1, 1, 0), (1, 2, -1)],
        [(1, 0, 1), (0, 1, 0), (1, 1, 0), (0, 2, -1)],
    ],
    "haz": [   # hazel / maple: bigger oval or pointed leaves, 4-8 texels
        [(0, 0, 1), (1, 0, 1), (0, 1, 0), (1, 1, 0), (0, 2, 0), (1, 2, -1)],
        [(1, 0, 1), (0, 1, 1), (1, 1, 0), (2, 1, 0), (0, 2, 0), (1, 2, 0), (2, 2, -1), (1, 3, -1)],
        [(0, 0, 1), (1, 0, 0), (2, 0, 0), (0, 1, 0), (1, 1, 0), (2, 1, -1)],
        [(0, 0, 1), (1, 0, 1), (0, 1, 0), (1, 1, 0), (2, 1, -1), (1, 2, -1)],
        [(0, 0, 1), (1, 0, 0), (0, 1, 0), (1, 1, -1)],
    ],
    "priv": [  # privet: tiny dense leaves
        [(0, 0, 1), (1, 0, 0)],
        [(0, 0, 1), (0, 1, 0)],
        [(0, 0, 1), (1, 0, 0), (0, 1, 0), (1, 1, -1)],
        [(0, 0, 0), (1, 0, -1)],
    ],
    "bram": [  # bramble: three leaflets
        [(1, 0, 1), (0, 1, 1), (1, 1, 0), (2, 1, 0), (0, 2, 0), (1, 2, -1), (2, 2, -1), (3, 1, 0), (3, 2, -1)],
        [(0, 0, 1), (1, 0, 0), (0, 1, 0), (1, 1, 0), (2, 1, -1), (1, 2, -1)],
    ],
    "nettle": [  # pointed, toothed: 2 x 3 with a notch
        [(0, 0, 1), (0, 1, 0), (1, 1, 0), (0, 2, 0), (1, 2, -1), (1, 3, -1)],
        [(1, 0, 1), (0, 1, 1), (1, 1, 0), (1, 2, 0), (0, 2, -1), (0, 3, -1)],
    ],
}


def stamp(c, x, y, style, cls, tone, rnd, rng, mirror=None):
    st = STAMPS[style][rng.randrange(len(STAMPS[style]))]
    mx = rng.random() < 0.5 if mirror is None else mirror
    wd = max(d[0] for d in st)
    for dx, dy, dt in st:
        xx = x + (wd - dx if mx else dx)
        # mirrored stamps keep the light at the upper left: swap the lit / shaded texels' tones
        t = dt if not mx else (dt if dy == 0 or dt <= 0 else 0)
        c.put(xx, y + dy, cls, tone + t, rnd)


def line(c, x0, y0, x1, y1, cls, tone, rnd):
    n = int(max(abs(x1 - x0), abs(y1 - y0))) + 1
    for i in range(n):
        t = i / max(n - 1, 1)
        c.put(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, cls, tone, rnd)


def sprig(c, rng, x, y, ang, length, style, tone, rnd, cls=LEAF, stem_cls=TWIG, stem_tone=2, bend=0.0,
          every=2.0, spread=1.6, tip=True, light_k=1.0, top_y=None, top_h=None):
    """A shoot from (x, y) at angle ang (radians, 0 = up, + = right), length texels, leaves along it.
    Leaf tone rises toward the top of the clump (top_y / top_h) and toward the left (light from the upper left)."""
    pts = []
    a = ang
    px, py = float(x), float(y)
    for i in range(int(length) + 1):
        pts.append((px, py))
        px += math.sin(a)
        py -= math.cos(a)
        a += bend / max(length, 1)
    for (qx, qy) in pts[:-1]:
        c.put(qx, qy, stem_cls, stem_tone, rnd)
    k = 0
    i = 2
    while i < len(pts):
        qx, qy = pts[i]
        side = 1 if k % 2 == 0 else -1
        nx, ny = math.cos(ang), math.sin(ang)
        lx = qx + side * nx * spread * rng.uniform(0.5, 1.2)
        ly = qy + side * ny * spread * 0.6 + rng.uniform(-0.5, 0.8)
        t = tone
        if top_y is not None:
            up = 1.0 - (ly - top_y) / max(top_h, 1)
            t += round(light_k * (up * 1.6 - 0.5))
        t += 1 if side < 0 and rng.random() < 0.4 else 0
        stamp(c, int(round(lx)), int(round(ly)), style, cls, t, rnd, rng)
        k += 1
        i += max(1, int(round(every + rng.uniform(-0.4, 0.6))))
    if tip:
        qx, qy = pts[-1]
        t = tone + 1
        if top_y is not None:
            t += round(light_k * ((1.0 - (qy - top_y) / max(top_h, 1)) * 1.6 - 0.5))
        stamp(c, int(round(qx)) - 1, int(round(qy)) - 1, style, cls, t, rnd, rng)
    return pts


def rosette(c, rng, x, y, style, tone, rnd, n=None, r=2.2, cls=LEAF, lit=1.0):
    """A spur cluster: n leaves round a point, the upper-left ones lighter."""
    n = n or rng.randint(3, 6)
    base = rng.uniform(0, math.tau)
    for i in range(n):
        a = base + i * math.tau / n + rng.uniform(-0.4, 0.4)
        rr = r * rng.uniform(0.5, 1.1)
        lx, ly = x + math.cos(a) * rr, y + math.sin(a) * rr * 0.8
        t = tone + (1 if (lx - x) + (ly - y) < -0.6 else (-1 if (lx - x) + (ly - y) > 1.2 else 0)) * lit
        stamp(c, int(round(lx)) - 1, int(round(ly)) - 1, style, cls, int(t), rnd, rng)


def poisson(rng, w, h, rmin, tries=30, wrap=True, k=4000):
    pts = []
    cell = rmin / math.sqrt(2)
    for _ in range(k):
        x, y = rng.uniform(0, w), rng.uniform(0, h)
        ok = True
        for (px, py) in pts:
            dx = abs(px - x)
            dy = abs(py - y)
            if wrap:
                dx = min(dx, w - dx)
                dy = min(dy, h - dy)
            if dx * dx + dy * dy < rmin * rmin:
                ok = False
                break
        if ok:
            pts.append((x, y))
    return pts


# ---------------------------------------------------------------- the body tiles
HOLE_SP = [4.3, 4.8, 5.8]    # spacing of the back / middle / front leaf clusters (texels): ~20% dark holes stay


def body_tile(rng, style="haw", size=64, holes=True, garden=False):
    """The hedge's surface: a near-black interior, a tangle of twigs (what shows in winter), then three layers of
    leaf rosettes and sprigs, back to front, darker to lighter; a few flower spots and an ivy patch."""
    c = Canvas(size, size, wrap=True, solid=True)
    c.cls[:] = HOLE
    # the interior: deep shade, a little lighter in patches (2 x 2 blocks so no texel noise)
    for y in range(0, size, 2):
        for x in range(0, size, 2):
            t = 0 if rng.random() < 0.7 else 1
            for dy in (0, 1):
                for dx in (0, 1):
                    c.tone[y + dy, x + dx] = t
                    c.rnd[y + dy, x + dx] = rng.randrange(256)
    # inner twigs (the winter tangle): long thin lines, mostly rising, some crossing
    for _ in range(int(size * size / 90) if not garden else int(size * size / 60)):
        x, y = rng.uniform(0, size), rng.uniform(0, size)
        a = rng.uniform(-1.1, 1.1) + (math.pi if rng.random() < 0.15 else 0)
        L = rng.uniform(8, 22)
        t = rng.choice([1, 2, 2, 3, 4])
        rn = rng.randrange(256)
        px, py = x, y
        for i in range(int(L)):
            c.put(px, py, TWIG, t, rn)
            px += math.sin(a)
            py -= math.cos(a)
            a += rng.uniform(-0.25, 0.25)
            if rng.random() < 0.08:   # a side twig
                sa = a + rng.choice([-0.9, 0.9])
                sx, sy = px, py
                for j in range(rng.randint(3, 7)):
                    sx += math.sin(sa)
                    sy -= math.cos(sa)
                    c.put(sx, sy, TWIG, t - 1, rn)
    # leaf layers: (spacing, base tone, leaves per cluster, ivy chance)
    if garden:
        layers = [(2.6, 2, (5, 8), 0.0), (2.9, 3, (5, 8), 0.0), (3.4, 4, (4, 7), 0.0)]
    else:
        layers = [(HOLE_SP[0], 1, (3, 5), 0.06), (HOLE_SP[1], 2, (3, 5), 0.06), (HOLE_SP[2], 4, (2, 4), 0.05)]
    ivy_cx, ivy_cy = rng.uniform(0, size), rng.uniform(0, size)
    for li, (sp, tone, nn, ivy_p) in enumerate(layers):
        for (x, y) in poisson(rng, size, size, sp):
            rn = rng.randrange(256)
            dxi = min(abs(x - ivy_cx), size - abs(x - ivy_cx))
            dyi = min(abs(y - ivy_cy), size - abs(y - ivy_cy))
            is_ivy = (not garden) and dxi * dxi + dyi * dyi < 13 * 13 and rng.random() < 0.55
            cls = IVY if is_ivy else LEAF
            t = tone + (1 if rng.random() < 0.25 else 0) - (1 if rng.random() < 0.2 else 0)
            if rng.random() < 0.45 and not garden:
                # a short sprig hanging out and down (leaves droop on an overgrown hedge)
                a = rng.uniform(1.6, 2.9) * rng.choice([-1, 1])
                sprig(c, rng, x, y, a, rng.uniform(3, 6), style if not is_ivy else "haz", t, rn, cls=cls,
                      stem_tone=max(1, t - 1), every=1.6, spread=1.3, tip=True)
            else:
                rosette(c, rng, x, y, style if not is_ivy else "haz", t, rn, n=rng.randint(*nn),
                        r=2.0 if style != "priv" else 1.4, cls=cls)
            if li == 2 and not is_ivy and rng.random() < (0.10 if not garden else 0.0):
                # a flower spot (May blossom / haws), a 2 x 2 or 2 x 1 cluster
                fx, fy = int(x) - 1, int(y) - 2
                for dx, dy in rng.choice([[(0, 0), (1, 0), (0, 1), (1, 1)], [(0, 0), (1, 0)], [(0, 0), (0, 1), (1, 1)]]):
                    c.put(fx + dx, fy + dy, SPOT, 5 if dy == 0 else 4, rn)
    if holes:
        _clean_body(c)
    return c


def _clean_body(c):
    """No single-texel holes or single-texel leaves in a hole (the no-confetti rule): fill / clear them."""
    h, w = c.h, c.w
    for it in range(2):
        hole = (c.cls == HOLE)
        n = np.zeros((h, w), int)
        for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
            n += np.roll(np.roll(hole, dy, 0), dx, 1)
        lone_hole = hole & (n == 0)
        ys, xs = np.nonzero(lone_hole)
        for y, x in zip(ys, xs):
            # take the darkest neighbouring leaf's tone - 1
            best = None
            for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
                yy, xx = (y + dy) % h, (x + dx) % w
                if best is None or c.tone[yy, xx] < c.tone[best]:
                    best = (yy, xx)
            c.cls[y, x] = c.cls[best]
            c.tone[y, x] = max(1, int(c.tone[best]) - 1)
            c.rnd[y, x] = c.rnd[best]
        leafy = ~hole
        n = np.zeros((h, w), int)
        for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
            n += np.roll(np.roll(leafy, dy, 0), dx, 1)
        lone = leafy & (n == 0)
        ys, xs = np.nonzero(lone)
        for y, x in zip(ys, xs):
            c.cls[y, x] = HOLE
            c.tone[y, x] = 1
            c.under[y, x] = False


# ---------------------------------------------------------------- cards
def clump_card(rng, w, h, style, kind="clump", rn=None):
    """A leafy mass that sticks out of the hedge (base at the bottom middle, inside the hedge): several shoots fanned
    up and out, each with its own leaves, over a few rosettes low down; an irregular, broken outline, NOT a ball.
    kind: clump (overgrown), spray (one tall shoot for the ragged top), side (a shoot leaning out), trimmed (low,
    wide, flail-cut), privet (garden: compact, small leaves)."""
    c = Canvas(w, h)
    rn = rng.randrange(256) if rn is None else rn
    bx, by = w / 2, h - 1
    if kind == "spray":
        a0 = rng.uniform(-0.35, 0.35)
        L = h * rng.uniform(0.78, 0.95)
        sprig(c, rng, bx, by, a0, L, style, 3, rn, bend=rng.uniform(-0.6, 0.6), every=2.2, spread=1.5,
              top_y=0, top_h=h, light_k=1.6)
        for _ in range(rng.randint(1, 3)):
            t0 = rng.uniform(0.3, 0.7)
            sx, sy = bx + math.sin(a0) * L * t0, by - math.cos(a0) * L * t0
            sprig(c, rng, sx, sy, a0 + rng.choice([-1, 1]) * rng.uniform(0.5, 1.0), L * rng.uniform(0.25, 0.45), style,
                  3, (rn + 37) % 256, every=2.0, spread=1.3, top_y=0, top_h=h, light_k=1.6)
    elif kind == "side":
        a0 = rng.choice([-1, 1]) * rng.uniform(0.7, 1.25)
        L = min(w, h) * rng.uniform(0.75, 0.95)
        sprig(c, rng, bx, by, a0, L, style, 3, rn, bend=-a0 * 0.6, every=2.0, spread=1.6, top_y=0, top_h=h, light_k=1.4)
        for _ in range(rng.randint(2, 4)):
            t0 = rng.uniform(0.25, 0.8)
            sx, sy = bx + math.sin(a0) * L * t0, by - math.cos(a0) * L * t0
            rosette(c, rng, sx, sy - 1, style, 3 + (1 if t0 > 0.5 else 0), (rn + 11) % 256)
    else:
        trimmed = kind == "trimmed"
        priv = kind == "privet"
        n_shoots = rng.randint(5, 8) if not (trimmed or priv) else rng.randint(6, 9)
        lean = rng.uniform(-0.2, 0.2)
        # the mass: rosettes in the lower two thirds (dark low down, lit upper left)
        top = h * (0.25 if not (trimmed or priv) else 0.15)
        for (x, y) in poisson(rng, w, h, 3.7 if not priv else 2.4, wrap=False, k=900):
            # inside an irregular blob: a wobbly half-ellipse on the base
            nx = (x - bx) / (w * 0.5)
            ny = (by - y) / max(h - top, 1)
            wob = 0.18 * math.sin(x * 0.9 + rn) + 0.12 * math.sin(x * 2.3 + rn * 0.3)
            lim = (1.0 - nx * nx) ** (0.5 if not (trimmed or priv) else 0.25) * (0.85 if not (trimmed or priv) else 1.0) + wob
            if ny < 0 or ny > lim or abs(nx) > 0.92:
                continue
            up = ny / max(lim, 0.05)
            t = 1 + round(up * 4.4 - nx * 1.0 + rng.uniform(-0.6, 0.6))
            rosette(c, rng, x, y, style, int(t), (rn + int(x * 7 + y * 13)) % 256, n=rng.randint(3, 5),
                    r=1.9 if not priv else 1.3)
        # shoots fanned out of the top (the ragged edge)
        for i in range(n_shoots):
            fa = (i / max(n_shoots - 1, 1) - 0.5) * (2.2 if not trimmed else 2.8) + lean + rng.uniform(-0.2, 0.2)
            if trimmed or priv:
                L = h * rng.uniform(0.35, 0.7)
            else:
                L = h * rng.uniform(0.5, 0.95) * (1.0 - 0.25 * abs(fa))
            sx = bx + rng.uniform(-w * 0.18, w * 0.18)
            sy = by - rng.uniform(0, h * 0.25)
            sprig(c, rng, sx, sy, fa, L, style, 3, (rn + 53 * i) % 256, bend=fa * rng.uniform(-0.5, 0.2),
                  every=1.8 if not priv else 1.4, spread=1.5 if not priv else 1.1, top_y=0, top_h=h, light_k=2.0)
    _outline_card(c)
    _clean_card(c)
    return c


def _outline_card(c):
    """A selective outline: one dark texel on the shade side (right / below) of the leaves, never on the lit side."""
    a = c.alpha > 0
    add = np.zeros_like(a)
    for dy, dx in ((1, 0), (0, 1), (1, 1)):
        sh = np.zeros_like(a)
        sh[dy:, dx:] = a[:a.shape[0] - dy, :a.shape[1] - dx]
        add |= sh & ~a
    # only where it borders a leaf-like texel (not under stems sticking out alone)
    ys, xs = np.nonzero(add)
    for y, x in zip(ys, xs):
        src = [(y - 1, x), (y, x - 1), (y - 1, x - 1)]
        leafy = [(yy, xx) for (yy, xx) in src if 0 <= yy and 0 <= xx and c.alpha[yy, xx] and c.cls[yy, xx] in (LEAF, IVY, BLEAF, NETTLE)]
        if len(leafy) >= 2:
            c.cls[y, x] = OUTLINE
            c.tone[y, x] = 0
            c.alpha[y, x] = 255
            c.rnd[y, x] = c.rnd[leafy[0]]      # the leaf cluster it outlines: it goes when those leaves fall
            c.under[y, x] = False


def _clean_card(c):
    a = c.alpha > 0
    n = np.zeros(a.shape, int)
    p = np.pad(a, 1)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            if dy or dx:
                n += p[1 + dy:1 + dy + a.shape[0], 1 + dx:1 + dx + a.shape[1]]
    lone = a & (n == 0)
    c.alpha[lone] = 0


def grass_card(rng, w, h, tall=True, seed_heads=True):
    c = Canvas(w, h)
    rn = rng.randrange(256)
    nb = rng.randint(11, 16) if tall else rng.randint(8, 11)
    lean0 = rng.uniform(-0.35, 0.35)
    for i in range(nb):
        x0 = w / 2 + rng.uniform(-w * 0.34, w * 0.34)
        L = h * rng.uniform(0.35, 0.98)
        lean = lean0 + (x0 - w / 2) / w * 1.6 + rng.uniform(-0.3, 0.3)
        t = rng.choice([1, 2, 3, 3, 4, 4, 5])
        px, py = x0, h - 1
        for k in range(int(L)):
            fr = k / max(L, 1)
            c.put(px, py, GRASS, t + (1 if fr > 0.6 else 0) - (1 if fr < 0.15 else 0), rn)
            # a lit edge: the texel left of the blade's upper half
            if fr > 0.35 and k % 3 == 0:
                c.put(px - 1, py, GRASS, t + 2, rn)
            px += lean * (0.15 + fr * 0.9) * 0.7
            py -= 1
        if seed_heads and tall and rng.random() < 0.35:
            for k in range(rng.randint(3, 5)):
                c.put(px + (k % 2), py - k, STEM, 5, rn)
                if k % 2 == 0:
                    c.put(px + 1 + (k % 2), py - k, STEM, 6, rn)
    _clean_card(c)
    return c


def nettle_card(rng, w, h):
    c = Canvas(w, h)
    rn = rng.randrange(256)
    for s in range(rng.randint(1, 3)):
        x = w / 2 + rng.uniform(-3, 3)
        L = h * rng.uniform(0.6, 0.98)
        top = h - 1 - L
        y = h - 1
        line(c, x, h - 1, x, top, STEM, 2, rn)
        k = 0
        yy = h - 3
        while yy > top + 1:
            up = 1 - (yy - top) / L
            t = 1 + round(up * 3)
            stamp(c, int(x) + 1, int(yy) - 2, "nettle", NETTLE, t + 1, rn, rng, mirror=False)
            stamp(c, int(x) - 2, int(yy) - 2, "nettle", NETTLE, t, rn, rng, mirror=True)
            yy -= rng.randint(5, 6)
            k += 1
        stamp(c, int(x) - 1, int(top) - 1, "haw", NETTLE, 5, rn, rng)
    _outline_card(c)
    _clean_card(c)
    return c


def cow_parsley_card(rng, w, h):
    c = Canvas(w, h)
    rn = rng.randrange(256)
    # ferny leaves at the foot
    for _ in range(rng.randint(4, 7)):
        sprig(c, rng, w / 2 + rng.uniform(-4, 4), h - 1, rng.uniform(-1.2, 1.2), rng.uniform(5, 9), "priv", 3, rn,
              cls=NETTLE, stem_cls=STEM, stem_tone=2, every=1.3, spread=1.0, top_y=h * 0.6, top_h=h * 0.4)
    # stems with umbels
    for s in range(rng.randint(2, 4)):
        x0 = w / 2 + rng.uniform(-3, 3)
        tx = x0 + rng.uniform(-w * 0.35, w * 0.35)
        ty = rng.uniform(3, h * 0.35)
        line(c, x0, h - 1, tx, ty + 2, STEM, 3, rn)
        uw = rng.randint(1, 3)          # an umbel 3-7 texels (10-20 cm) across
        for dx in range(-uw, uw + 1):
            dome = int(round((1 - (dx / (uw + 0.5)) ** 2) * 1.6))
            for dy in range(dome + 1):
                t = 6 if dy == dome else (5 if dx < 0 else 3)
                if (dx + dy) % 3 != 2 or dy == dome:
                    c.put(tx + dx, ty + 2 - dy, UMBEL, t, rn)
        for dx in (-uw + 1, 0, uw - 1):   # the rays under the umbel
            c.put(tx + dx * 0.5, ty + 3, STEM, 3, rn)
    _clean_card(c)
    return c


def bramble_card(rng, w, h):
    c = Canvas(w, h)
    rn = rng.randrange(256)
    for k in range(rng.randint(2, 3)):
        # an arching cane: up out of the foot, over, and down
        x0 = rng.uniform(w * 0.15, w * 0.45) if k % 2 == 0 else rng.uniform(w * 0.55, w * 0.85)
        dirx = 1 if x0 < w / 2 else -1
        span = rng.uniform(w * 0.45, w * 0.75)
        ht = rng.uniform(h * 0.55, h * 0.95)
        pts = []
        n = int(span * 1.6)
        for i in range(n + 1):
            t = i / n
            pts.append((x0 + dirx * span * t, h - 1 - ht * math.sin(math.pi * min(t * 0.92, 1.0))))
        for (x, y) in pts:
            c.put(x, y, CANE, 3, rn)
            c.put(x, y + 1, CANE, 1, rn)
        for i in range(2, len(pts), 4):
            x, y = pts[i]
            up = 1 - y / h
            t = 2 + round(up * 3)
            stamp(c, int(x) - 1, int(y) - 3, "bram", BLEAF, t, (rn + i) % 256, rng)
            if rng.random() < 0.3:   # flowers / fruit
                c.put(x + 2, y - 1, BFRUIT, 5, rn)
                c.put(x + 3, y - 1, BFRUIT, 4, rn)
    _outline_card(c)
    _clean_card(c)
    return c


def flowers_card(rng, w, h, cls):
    c = grass_card(rng, w, h, tall=False, seed_heads=False)
    rn = rng.randrange(256)
    for _ in range(rng.randint(3, 6)):
        x = rng.uniform(2, w - 3)
        y = rng.uniform(1, h * 0.55)
        line(c, x, h - 1, x, y + 1, STEM, 3, rn)
        c.put(x, y, cls, 5, rn)          # a flower is one texel (3 cm), as the reference's dots
    _clean_card(c)
    return c


# ---------------------------------------------------------------- atlas
def build(seed):
    rng = random.Random(seed)
    tiles = {"hedge_tile": body_tile(rng, "haw"), "hedge_tile_low": body_tile(rng, "priv", garden=True)}
    cards = []   # (name, kind, canvas)
    for i in range(6):
        cards.append((f"clump_{i}", "clump", clump_card(rng, rng.choice([24, 26, 28]), rng.choice([20, 22, 24]), "haw", "clump")))
    for i in range(3):
        cards.append((f"clump_hz_{i}", "clump", clump_card(rng, 28, 24, "haz", "clump")))
    for i in range(5):
        cards.append((f"spray_{i}", "spray", clump_card(rng, 14, rng.choice([24, 28, 30]), "haw", "spray")))
    for i in range(4):
        cards.append((f"side_{i}", "side", clump_card(rng, 22, 20, "haw", "side")))
    for i in range(3):
        cards.append((f"trimmed_{i}", "trimmed", clump_card(rng, 30, 14, "haw", "trimmed")))
    for i in range(4):
        cards.append((f"privet_{i}", "privet", clump_card(rng, 20, 10, "priv", "privet")))
    for i in range(4):
        cards.append((f"grass_long_{i}", "grass", grass_card(rng, 18, rng.choice([16, 18, 20]))))
    for i in range(3):
        cards.append((f"grass_mid_{i}", "grass", grass_card(rng, 14, 11, tall=False)))
    for i in range(3):
        cards.append((f"nettle_{i}", "nettle", nettle_card(rng, 14, 22)))
    for i in range(3):
        cards.append((f"cow_parsley_{i}", "umbel", cow_parsley_card(rng, 22, 32)))
    for i in range(3):
        cards.append((f"bramble_{i}", "bramble", bramble_card(rng, 40, 26)))
    for i, cl in enumerate([PINK, YELLOW, WHITE]):
        cards.append((f"flowers_{CLASS_NAMES[cl]}", "flowers", flowers_card(rng, 14, 16, cl)))
    # shelf-pack into 512 x 512 (1 texel gap)
    W = H = 512
    atlas = Canvas(W, H)
    x = y = 0
    row_h = 0
    meta = []
    for name, kind, cv in sorted(cards, key=lambda t: -t[2].h):
        if x + cv.w + 1 > W:
            x = 0
            y += row_h + 1
            row_h = 0
        for arr in ("tone", "cls", "rnd", "alpha", "under"):
            getattr(atlas, arr)[y:y + cv.h, x:x + cv.w] = getattr(cv, arr)
        meta.append({"name": name, "kind": kind, "x": x, "y": y, "w": cv.w, "h": cv.h})
        x += cv.w + 1
        row_h = max(row_h, cv.h)
    return tiles, atlas, meta


def encode(c):
    out = np.zeros((c.h, c.w, 4), np.uint8)
    out[..., 0] = c.tone.astype(np.uint16) * 32 + c.under.astype(np.uint16) * 8 + 4
    out[..., 1] = c.cls.astype(np.uint16) * 16 + 8
    out[..., 2] = c.rnd
    out[..., 3] = c.alpha
    out[c.alpha == 0, :3] = 0
    return Image.fromarray(out, "RGBA")


def palette_image(pal, tiles, atlas):
    rows = len(PAL_NAMES) * 12
    img = np.zeros((rows, 16, 4), np.uint8)
    body = tiles["hedge_tile"]
    for pi, name in enumerate(PAL_NAMES):
        for m in range(12):
            rmp = pal[name][m]
            if rmp is None:
                continue
            for t in range(8):
                img[pi * 12 + m, t, :3] = np.clip(rmp[t], 0, 255)
                img[pi * 12 + m, t, 3] = 255
    # column 8: the body tile's mean in linear light with this palette as its leaves (+ hole / twig / ivy as drawn);
    # column 9: the leaves' own mean (a far card)
    def lin(v):
        v = v / 255.0
        return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4)

    def srgb(v):
        v = np.where(v <= 0.0031308, v * 12.92, 1.055 * np.power(np.maximum(v, 0), 1 / 2.4) - 0.055)
        return np.clip(v * 255, 0, 255)

    for pi, name in enumerate(PAL_NAMES):
        for m in range(12):
            leafp = pal[name][m]
            hole = pal["hole"][m]
            twig = pal["twig"][m]
            acc = np.zeros(3)
            n = 0
            for y in range(body.h):
                for x in range(body.w):
                    cl, t = int(body.cls[y, x]), int(body.tone[y, x])
                    if cl in (LEAF, SPOT, IVY) and leafp is not None:
                        acc += lin(np.array(leafp[t]))
                    elif cl in (LEAF, SPOT, IVY) and body.under[y, x]:
                        acc += lin(np.array(twig[max(t - 1, 0)]))
                    elif cl == TWIG:
                        acc += lin(np.array(twig[t]))
                    else:
                        acc += lin(np.array(hole[min(t, 7)]))
                    n += 1
            img[pi * 12 + m, 8, :3] = srgb(acc / n)
            img[pi * 12 + m, 8, 3] = 255
            if leafp is not None:
                w = [0.05, 0.12, 0.2, 0.22, 0.2, 0.12, 0.06, 0.03]
                mm = sum(lin(np.array(leafp[t])) * w[t] for t in range(8))
                img[pi * 12 + m, 9, :3] = srgb(mm)
                img[pi * 12 + m, 9, 3] = 255
            else:
                img[pi * 12 + m, 9, :3] = srgb(sum(lin(np.array(twig[t])) for t in range(2, 6)) / 4)
                img[pi * 12 + m, 9, 3] = 0
    return Image.fromarray(img, "RGBA")


# ---------------------------------------------------------------- preview / checks
CLASS_PAL = {HOLE: "hole", LEAF: "hawthorn", TWIG: "twig", SPOT: "spot", IVY: "ivy", GRASS: "grass", NETTLE: "nettle",
             UMBEL: "umbel", STEM: "stem", BLEAF: "bramble_leaf", CANE: "bramble_cane", BFRUIT: "bramble_fruit",
             PINK: "pink", YELLOW: "yellow", WHITE: "white", OUTLINE: "outline"}


def colourise(c, pal, month, leaf="hawthorn", bg=None):
    rgb = np.zeros((c.h, c.w, 3), float)
    a = np.zeros((c.h, c.w), bool)
    for y in range(c.h):
        for x in range(c.w):
            if not c.alpha[y, x]:
                continue
            cl = int(c.cls[y, x])
            t = int(c.tone[y, x])
            pn = leaf if cl == LEAF else CLASS_PAL[cl]
            # each cluster a little ahead / behind in the year
            mm = int(math.floor(month + (c.rnd[y, x] / 255.0 - 0.5) * 1.4)) % 12 if cl in (LEAF, SPOT, NETTLE, BLEAF, UMBEL) else month
            rmp = pal[pn][mm]
            if cl == SPOT and rmp is None:
                rmp = pal[leaf][mm]
            if rmp is None:
                if cl in (LEAF,) and c.rnd[y, x] < 26:
                    rmp = pal["dead"][mm]
                elif c.under[y, x]:
                    rmp, t = pal["twig"][mm], max(t - 1, 0)
                elif c.cls[y, x] == LEAF and c.alpha[y, x] and bg is None:
                    rmp, t = pal["hole"][mm], min(t, 1)
                else:
                    continue
            rgb[y, x] = rmp[t]
            a[y, x] = True
    return rgb, a


def sheet(path, tiles, atlas, meta, pal):
    S = 8
    blocks = []
    bg = np.array([96, 112, 72], float)
    # 1. the body tile in four months, 3 x 2 repeats at 4x
    rowimgs = []
    for month in (3, 7, 8, 10):
        rgb, a = colourise(tiles["hedge_tile"], pal, month)
        rep = np.tile(rgb, (2, 3, 1))
        rowimgs.append(np.kron(rep, np.ones((4, 4, 1))))
    blocks.append(np.concatenate([np.pad(r, ((4, 4), (4, 4), (0, 0)), constant_values=40) for r in rowimgs], 1))
    rgb, a = colourise(tiles["hedge_tile_low"], pal, 3, leaf="privet")
    blocks.append(np.pad(np.kron(np.tile(rgb, (2, 3, 1)), np.ones((4, 4, 1))), ((4, 4), (4, 4), (0, 0)), constant_values=40))
    # 2. every card at 8x, summer and November
    for month in (3, 8):
        rgb, a = colourise(atlas, pal, month)
        used_h = max(m["y"] + m["h"] for m in meta)
        img = np.where(a[..., None], rgb, bg)[:used_h]
        blocks.append(np.kron(img, np.ones((S // 2, S // 2, 1))))
    wmax = max(b.shape[1] for b in blocks)
    blocks = [np.pad(b, ((0, 8), (0, wmax - b.shape[1]), (0, 0)), constant_values=30) for b in blocks]
    Image.fromarray(np.concatenate(blocks, 0).clip(0, 255).astype(np.uint8)).save(path)


def mock(path, tiles, atlas, meta, pal, month=3, texel_px=16, ref_crop=None):
    """A side-on strip of hedge made of the tile and the cards, roughly as the game assembles it, at texel_px
    screen pixels per texel, beside the reference crop: for judging the art before any game code."""
    rng = random.Random(5)
    Wt, Ht = 220, 90                   # texels: ~6.9 x 2.8 m
    sky = np.array([150, 160, 120], float)
    img = np.zeros((Ht, Wt, 3)) + sky
    field = np.array([92, 110, 50], float)
    img[30:] = field
    body = tiles["hedge_tile"]
    brgb, _ = colourise(body, pal, month)
    top = np.zeros(Wt)
    for x in range(Wt):
        top[x] = 34 + 6 * math.sin(x * 0.07) + 3 * math.sin(x * 0.21 + 1) + 2 * math.sin(x * 0.53)
    foot = 84
    for x in range(Wt):
        for y in range(int(top[x]), foot):
            shade = 0.75 + 0.45 * (1 - (y - top[x]) / (foot - top[x]))
            img[y, x] = brgb[y % 64, x % 64] * shade
    byname = {m["name"]: m for m in meta}
    argb, aa = colourise(atlas, pal, month)
    def place(name, cx, by, sh=1.0):
        m = byname[name]
        x0 = int(cx - m["w"] / 2)
        y0 = int(by - m["h"])
        for yy in range(m["h"]):
            for xx in range(m["w"]):
                if aa[m["y"] + yy, m["x"] + xx]:
                    X, Y = x0 + xx, y0 + yy
                    if 0 <= X < Wt and 0 <= Y < Ht:
                        img[Y, X] = argb[m["y"] + yy, m["x"] + xx] * sh
    names_top = [m["name"] for m in meta if m["kind"] in ("clump", "spray")]
    names_side = [m["name"] for m in meta if m["kind"] in ("side", "clump")]
    x = 0
    while x < Wt:
        place(rng.choice(names_top), x, top[int(min(x, Wt - 1))] + rng.uniform(6, 12), 1.08)
        x += rng.uniform(5, 11)
    for _ in range(26):
        x = rng.uniform(0, Wt)
        place(rng.choice(names_side), x, rng.uniform(top[int(x) % Wt] + 22, foot - 6), 0.95)
    for _ in range(40):
        x = rng.uniform(0, Wt)
        place(rng.choice([m["name"] for m in meta if m["kind"] in ("grass", "nettle", "umbel", "bramble", "flowers")]), x, Ht - 1 + rng.uniform(-2, 1))
    img = img[18:58, 60:112]     # a 1.6 x 1.25 m window: the reference crop's on-screen scale (~19 px a texel)
    big = np.kron(img, np.ones((texel_px, texel_px, 1))).clip(0, 255).astype(np.uint8)
    out = Image.fromarray(big)
    if ref_crop is not None:
        r = Image.open(ref_crop).convert("RGB")
        r = r.resize((int(r.width * big.shape[0] / r.height), big.shape[0]), Image.NEAREST)
        canvas = Image.new("RGB", (r.width + out.width + 10, big.shape[0]), (30, 30, 30))
        canvas.paste(r, (0, 0))
        canvas.paste(out, (r.width + 10, 0))
        out = canvas
    out.save(path)


def checks(tiles, atlas, meta):
    rep = []
    for name, c in tiles.items():
        hole = (c.cls == HOLE).mean()
        rep.append(f"{name}: {c.w}x{c.h}, holes {hole:.0%}, twig {(c.cls == TWIG).mean():.0%}, classes {sorted(set(c.cls.ravel().tolist()))}")
    for m in meta:
        sub = atlas.alpha[m["y"]:m["y"] + m["h"], m["x"]:m["x"] + m["w"]] > 0
        p = np.pad(sub, 1)
        n = sum(p[1 + dy:1 + dy + sub.shape[0], 1 + dx:1 + dx + sub.shape[1]] for dy in (-1, 0, 1) for dx in (-1, 0, 1) if dy or dx)
        lone = (sub & (n == 0)).sum()
        tones = len(set(zip(atlas.cls[m["y"]:m["y"] + m["h"], m["x"]:m["x"] + m["w"]][sub].tolist(),
                            atlas.tone[m["y"]:m["y"] + m["h"], m["x"]:m["x"] + m["w"]][sub].tolist())))
        rep.append(f"  {m['name']:16s} {m['w']}x{m['h']} cover {sub.mean():.0%} lone {lone} colours {tones}")
    return rep


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(ROOT, "assets", "textures_hd2d", "country"))
    ap.add_argument("--sheet", default="")
    ap.add_argument("--mock", default="")
    ap.add_argument("--ref", default="")
    ap.add_argument("--seed", type=int, default=29112026)
    a = ap.parse_args()
    tiles, atlas, meta = build(a.seed)
    pal = palettes()
    os.makedirs(a.out, exist_ok=True)
    for name, c in tiles.items():
        encode(c).save(os.path.join(a.out, name + ".png"))
    encode(atlas).save(os.path.join(a.out, "hedge_cards.png"))
    palette_image(pal, tiles, atlas).save(os.path.join(a.out, "hedge_pal.png"))
    info = {"ppm": PPM, "classes": CLASS_NAMES, "palettes": PAL_NAMES, "months": MONTHS, "cards": meta,
            "tile_texels": 64, "atlas": 512, "tool": "tools/make_hedge_pixel_art.py", "seed": a.seed}
    with open(os.path.join(a.out, "hedge_art.json"), "w") as f:
        json.dump(info, f, indent=1)
    for line_ in checks(tiles, atlas, meta):
        print(line_)
    if a.sheet:
        sheet(a.sheet, tiles, atlas, meta, pal)
    if a.mock:
        for month in (3, 8):
            mock(a.mock.replace(".png", f"_{MONTHS[month]}.png"), tiles, atlas, meta, pal, month, ref_crop=a.ref or None)
    print("wrote", a.out)


if __name__ == "__main__":
    main()
