"""Veloscape HD-2D: authored pixel-art drystone walls.

Owner, 29 Nov 2026, with a 360-degree turnaround GIF of a pixel-art drystone wall: "See gif attached. Copy this".
The GIF's wall (measured frame by frame, tools/turnaround_compare.py): grey limestone in ~5 rough courses of chunky
stones 6-16 texels long and 4-5 tall, each stone MOTTLED in 3-4 greys in small clusters (lighter along its top and
left, darker along its foot and right end), near-black 1-texel joints and darker voids where stones meet, bright
olive-green MOSS clusters on the upper courses' tops and in their joints (a few lower down); on top a row of tall
UPRIGHT coping stones 3-7 texels wide and 8-12 tall with 1-texel gaps and notched (stepped) top corners, and a big
END CAP stone at each end; ~13 texels thick; the ends and the foot stepped by a texel. Earlier (29 Nov 2026, from a
village picture) the walls were honey Cotswold stone with rounded coping "loaves"; that colour stays as --wall-stone=cots.

  .venv\\Scripts\\python.exe -I tools\\make_wall_pixel_art.py [--out assets\\textures_hd2d\\country] [--check <sheet.png>]

Drawn the way a pixel artist draws a sprite sheet: the STRUCTURE (courses, stones, joints, voids, uprights) comes
from rules, every stone is shaded as sprite art (lit top row and left end, mid face mottled in clusters of 1-2 x 1-2
texels, shaded right end, dark foot), moss in clusters, and every texel is one of its family's palette colours.
The structure is the same for every family; only the palettes differ. 32 texels per metre (the house kit's density).

Families: "lime" (the GIF's grey limestone with moss: the default), "cots" (warm honey Cotswold, the earlier look),
"grit" (darker cool gritstone); for the British regions (V-011, docs/british_regions.md S8) "sand" (buff-grey
Carboniferous sandstone), "slate" (grey-green slate-stone), "granite" (silver-grey granite), "redsand" (red
sandstone) and "whin" (dark whinstone / greywacke). Only game_hd2d reads the output folder (scripts/hd_walls.gd).

The committed lime / cots / grit pictures, wfoot_atlas.png and gate_wood.png are NOT what this script writes for
them today: the same texels, but every colour a little warmer and stronger (a colour grade applied after this script
ran; nothing in the repository makes it). So a run straight into assets\\textures_hd2d\\country would quietly undo
that grade. Write to a scratch folder with --out and copy in only the files you mean to change (and wall.json).

Writes (RGBA PNG; picture row 0 = the TOP as seen on the wall; ALPHA = relief where noted):
- wall_face_<fam>_v<k>.png   192 x 32 (6 m x 1 m from the datum 0.15 m under the ground), k = 0..3. Alpha = the
                             texel's height for the game's voxel relief: 255 stone face, 140 moss in a joint, 0 joint
                             floor. The four share a SEAM band (the stones that cross x = 0 are the same in all), so
                             any variant can follow any other along a wall.
- wall_end_<fam>_v<k>.png    13 x 32 (the wall's end face: 13 texels = its thickness), k = 0..1, alpha = relief.
- wall_cope_<fam>_v<k>.png   192 x 16 coping strips (upright stones side on, bottom row = the body top; alpha 0
                             outside the stones), k = 0..3; the uprights are listed in wall.json (x0, w, h, notch bits)
                             - the game places one stepped block per upright near by, and draws the strip itself as
                             the far wall's top, so near and far agree.
- wall_caps_<fam>.png        64 x 16: two end-cap stones, each a front sprite and an end sprite (wall.json "caps").
- wall_ctop_<fam>.png        32 x 16 the coping stones' tops seen from above.
- wfoot_atlas.png + wfoot.json  foot plants (unchanged).
- wall.json                  ppm, sizes, courses, uprights, caps, families (palettes, means).

Notch bits (a stone's stepped top corners, texels): xL1 | yL1 << 2 | xL2 << 4 | yL2 << 6 | xR1 << 8 | yR1 << 10 |
xR2 << 12 | yR2 << 14. Profile from the left: up to h - yL1 at x 0, in to xL1, up to h - yL2, in to xL2, up to h;
the same mirrored on the right (hd_walls.gd / hd_drystone.gdshader build the block from it).
"""
import argparse
import json
import os

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "textures_hd2d", "country")
PPM = 32
FACE = (192, 32)
END_W = 14
STRIP = (192, 16)
COURSE_ROWS = (0, 5, 10, 15, 20, 25, 32)    # course bottoms (texels from the datum); each starts with a joint row
N_FACE = 4
N_END = 2
SEED = 20261129


def hexrgb(h):
    h = h.strip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


# Palette indices (shared structure; per-family colours)
VOID, JOINT, DARK, SHADE, MID, MIDL, LIGHT, HIGH, MOSS0, MOSS1, MOSS2, MOSS3, PALE = range(13)
STONE = (DARK, SHADE, MID, MIDL, LIGHT, HIGH, PALE)
MOSSES = (MOSS0, MOSS1, MOSS2, MOSS3)

# sRGB. lime = the GIF's colours on its lit front face (k-means / percentiles of the wall's pixels, f000):
# joints (29,30,24)-(46,46,38), stone (61,62,53) (77,77,67) (104,103,92) (124,124,112) (146,145,134) (160,158,148),
# moss (59,69,36) .. (118,140,57).
# The regional families (V-011) keep the same tonal ladder as lime / cots / grit: near-black VOID and JOINT with the
# stone's own cast, DARK to HIGH in even steps of about 20 in luma (stone about 3x the joint), warm highlights and
# cooler shadows, moss from about DARK to LIGHT in luma, PALE a step above HIGH. They were judged by eye at 4x next to
# the committed (graded, see above) lime / cots / grit, so their luma sits with those (sand and granite about lime's,
# slate and redsand a step darker, whin the darkest) and the real stones' colours (research hex: sand #8F8873
# #A2937A #7C766A, slate #6C7370 #6F7872 #6B6C6C, granite #8E8A82 #92918D #9A9C9C, redsand #94594A #A0574A #7F5648,
# whin #5C5B58 #6B6860 #4F5052) set the hue, with a little more saturation than the real stone, as the graded art has.
# Moss by climate: the wet west's slate the greenest and strongest, granite's paler and greyer (lichen on moorstone),
# redsand and sand in between, whin (the dry east's Whin Sill) the dullest.
FAMILIES = {
    "lime": ["15160e", "25261d", "45463c", "5a5a50", "6f6e63", "807f74", "939287", "a7a69b",
             "3a4520", "57672c", "6f8436", "8a9e44", "c2c1ba"],
    "cots": ["161009", "2a2218", "584834", "7b694e", "9a8667", "b29f7e", "c9b893", "ddd0ad",
             "45502a", "5f6d36", "7a8a44", "96a454", "eee5cc"],
    "grit": ["0e0f10", "1e2022", "38393a", "4c4d4c", "5f605d", "71716d", "84837d", "979690",
             "33402a", "4a5935", "607140", "7a8a50", "aeada6"],
    "sand": ["16110d", "29231d", "52493c", "6a5f4d", "83775f", "978a6e", "aca07f", "c0b696",
             "3f4826", "5b6734", "788640", "94a053", "d4cebb"],
    "slate": ["0c0e11", "1c2124", "32393b", "434c4a", "545f59", "646f67", "768177", "8b958a",
              "2f431e", "476328", "618131", "7e9c41", "a7aea5"],
    "granite": ["111215", "242629", "4a4c4f", "5f6163", "777673", "8b8984", "a09e98", "bab8b2",
                "3f4b2d", "586a35", "758743", "a0a667", "d5d4cf"],
    "redsand": ["170b0c", "2e1a1a", "4c2c2b", "613d38", "774f47", "856055", "947265", "a58577",
                "384224", "505d2f", "67753b", "808b48", "b7a296"],
    "whin": ["0b0c0e", "1a1c1f", "2c2e30", "3e3d3a", "4f4c47", "5d5a54", "6d6a63", "7f7c75",
             "2d3524", "404a2f", "545f39", "6d774c", "9a9892"],
}


def pal_of(fam):
    return np.array([hexrgb(c) for c in FAMILIES[fam]], np.uint8)


def pick(rng, weights):
    ks = list(weights.keys())
    p = np.array([weights[k] for k in ks], float)
    return ks[int(rng.choice(len(ks), p=p / p.sum()))]


STONE_LEN = {4: 4, 5: 8, 6: 12, 7: 14, 8: 14, 9: 12, 10: 10, 11: 8, 12: 6, 13: 5, 14: 3}   # GIF: median ~8


# ------------------------------------------------------------------ stones
class Canvas:
    """Index picture + relief, rows counted UP from the bottom (flipped when saved), x wraps."""

    def __init__(self, w, h, wrap=True):
        self.w, self.h, self.wrap = w, h, wrap
        self.idx = np.full((h, w), JOINT, np.int16)
        self.rel = np.zeros((h, w), np.uint8)

    def ok(self, x, y):
        return 0 <= y < self.h and (self.wrap or 0 <= x < self.w)

    def put(self, x, y, v, r=None):
        if not self.ok(x, y):
            return
        x %= self.w
        self.idx[y, x] = v
        if r is not None:
            self.rel[y, x] = r

    def get(self, x, y):
        if not self.ok(x, y):
            return -1
        return int(self.idx[y, x % self.w])


def paint_stone(cv, x0, y0, w, h, rng, moss_p=0.0, notch=None, ext=None):
    """One stone, sprite-shaded, bottom-left texel (x0, y0). Its corner texels may be left as joint (rounded).
    ext[c]: rows the stone reaches further DOWN in column c (it settles into a lower spot of the course below)."""
    if notch is None:
        notch = (rng.random() < 0.38, rng.random() < 0.32, rng.random() < 0.2, rng.random() < 0.25)   # TL TR BL BR
    tl, tr, bl, br = notch
    shift = int(rng.choice([-1, -1, 0, 0, 0, 1, 1]))
    tone = {}
    ext = ext if ext is not None else [0] * w
    for c in range(w):
        for r in range(-ext[c], h):
            top, bot, left, right = r == h - 1, r == -ext[c], c == 0, c == w - 1
            if (top and left and tl) or (top and right and tr) or (bot and left and bl) or (bot and right and br):
                continue
            fr = c / max(w - 1, 1)
            if top:
                t = LIGHT if fr < 0.7 else MIDL
            elif bot:
                t = SHADE if fr < 0.7 else DARK
            elif left:
                t = MIDL
            elif right:
                t = SHADE
            elif r == h - 2 and fr < 0.35:
                t = MIDL
            else:
                t = MID
            tone[(c, r)] = t
    # mottling: clusters in the face (upper half lighter, lower half darker)
    n = max(2, (w * h) // 5)
    for _ in range(n):
        bw, bh = [(1, 1), (2, 1), (2, 1), (1, 2), (2, 2), (3, 1)][int(rng.integers(0, 6))]
        bx = int(rng.integers(1, max(2, w - bw)))
        by = int(rng.integers(1, max(2, h - 1 - bh + 1)))
        upper = (by + bh / 2) / h > 0.5
        t = int(rng.choice([LIGHT, LIGHT, HIGH, MIDL, SHADE] if upper else [MIDL, LIGHT, SHADE, SHADE, DARK]))
        for dy in range(bh):
            for dx in range(bw):
                k = (bx + dx, by + dy)
                if k in tone and 0 < k[1] < h - 1 and 0 < k[0] < w - 1:
                    tone[k] = t
    # a highlight on the top row near the left end, sometimes a pit
    if rng.random() < 0.6 and w >= 6:
        c = int(rng.integers(1, 3))
        for dc in (0, 1):
            if (c + dc, h - 1) in tone:
                tone[(c + dc, h - 1)] = HIGH
    if rng.random() < 0.12 and w >= 7 and h >= 4:
        c = int(rng.integers(2, w - 3))
        r = int(rng.integers(1, h - 2))
        tone[(c, r)] = DARK
        if rng.random() < 0.5 and (c + 1, r) in tone:
            tone[(c + 1, r)] = DARK
    for (c, r), t in tone.items():
        if t in STONE:
            t = int(np.clip(t + shift, DARK, HIGH))
        cv.put(x0 + c, y0 + r, t, 255)
    # moss on its top (and in the joint above it)
    if moss_p > 0 and rng.random() < moss_p:
        mw = int(rng.integers(2, min(9, w) + 1))
        mc = int(rng.integers(0, w - mw + 1))
        for c in range(mc, mc + mw):
            edge = c in (mc, mc + mw - 1)
            if (c, h - 1) in tone:
                cv.put(x0 + c, y0 + h - 1, MOSS2 if not edge else MOSS1, 255)
            if (c, h - 2) in tone and not edge and rng.random() < 0.6:
                cv.put(x0 + c, y0 + h - 2, MOSS1, 255)
            if cv.get(x0 + c, y0 + h) == JOINT and rng.random() < 0.7:
                cv.put(x0 + c, y0 + h, MOSS1 if not edge else MOSS0, 140)
        hc = mc + int(rng.integers(0, mw))
        if (hc, h - 1) in tone:
            cv.put(x0 + hc, y0 + h - 1, MOSS3, 255)
            if hc + 1 < mc + mw and (hc + 1, h - 1) in tone:
                cv.put(x0 + hc + 1, y0 + h - 1, MOSS3, 255)
    return tone


def fill_course(rng, start, end, lo=4):
    """Stone lengths (with 1- or 2-texel joints) exactly filling [start, end)."""
    for _ in range(200):
        xs = []
        x = start
        ok = True
        while x < end:
            ln = pick(rng, STONE_LEN)
            gap = 2 if rng.random() < 0.06 else 1
            rest = end - x
            if rest - (ln + gap) < lo + 1 and rest - (ln + gap) != 0:
                ln = rest - gap
                if ln < lo or ln > 15:
                    ok = False
                    break
            xs.append((x, ln, gap))
            x += ln + gap
        if ok and x == end:
            return xs
    raise RuntimeError("could not fill a course")


def face_tiles(rng):
    """N_FACE face canvases. Stones sit on the highest stone under them (as a waller lays them), so the courses wander
    a texel or two and leave voids where a stone below is lower; each stone's top aims at its course's nominal top.
    A SEAM BAND - one stone per course crossing x = 0, at its course's nominal rows - is the same in every variant,
    so any variant can follow any other along a wall."""
    W, H = FACE
    NC = len(COURSE_ROWS) - 1
    band = []
    for ci in range(NC):
        for _ in range(40):
            a = -int(rng.integers(3, 13))
            b = int(rng.integers(3, 13))
            if not (8 <= b - a <= 16):
                continue
            if band and (abs(a - band[-1][0]) < 3 or abs(b - band[-1][1]) < 3):
                continue
            break
        band.append((a, b))
    band_seed = int(rng.integers(0, 1 << 30))
    canv = []
    for v in range(N_FACE):
        cv = Canvas(W, H)
        top_at = np.full(W, -1, int)            # top row of the highest stone so far, per column
        for ci in range(NC):
            n0, n1 = COURSE_ROWS[ci], COURSE_ROWS[ci + 1]
            moss_p = 0.6 if ci >= 4 else (0.14 if ci >= 2 else 0.08)
            # the ceiling: the next course's band stone may not be undercut
            ceil = np.full(W, H - 1, int)
            if ci + 1 < NC:
                a1, b1 = band[ci + 1]
                for x in range(a1 - 1, b1 + 1):
                    ceil[x % W] = COURSE_ROWS[ci + 2 - 1] - 1 if False else COURSE_ROWS[ci + 1] - 1
            new_top = top_at.copy()
            a, b = band[ci]
            rb = np.random.default_rng(band_seed + ci)
            paint_stone(cv, a, n0 + 1, b - a, n1 - n0 - 1, rb, moss_p)
            for x in range(a, b):
                new_top[x % W] = n1 - 1
            xs = fill_course(rng, b + 1, W + a - 1)
            for (x, l, g) in xs:
                cols = [(x + c) % W for c in range(l)]
                bot = max(int(top_at[c]) for c in cols) + 2
                bot = max(bot, n0)
                jit = int(rng.choice([-1, 0, 0, 0, 0, 0, 1]))
                top = min(n1 - 1 + jit, min(int(ceil[c]) for c in cols), H - 1)
                if top - bot + 1 < 3:
                    top = min(bot + 2, min(int(ceil[c]) for c in cols), H - 1)
                hgt = top - bot + 1
                if hgt < 2:
                    continue
                # where the stone below is lower it settles down into the gap (an uneven foot), except a texel or
                # two at random that stays a dark void
                gaps = [bot - int(top_at[(x + c) % W]) - 2 for c in range(1, l - 1)]
                e = max(0, min(gaps)) if gaps else 0
                ext = [e if 0 < c < l - 1 else 0 for c in range(l)]
                paint_stone(cv, x, bot, l, hgt, rng, moss_p, ext=ext)
                for c in range(l):
                    col = (x + c) % W
                    for y in range(int(top_at[col]) + 1, bot - ext[c]):
                        if bot - ext[c] - int(top_at[col]) > 2 and cv.get(col, y) == JOINT:
                            cv.put(col, y, VOID, 0)
                    new_top[col] = top
            top_at = new_top
        voids(cv, rng)
        moss_blobs(cv, rng, 7, 17, 30)
        moss_blobs(cv, rng, 4, 5, 17)
        canv.append(cv)
    # seam check: the band stones' texels are the same in every variant
    for cv in canv[1:]:
        for ci, (a, b) in enumerate(band):
            y0, y1 = COURSE_ROWS[ci] + 1, COURSE_ROWS[ci + 1] - 1
            for x in range(a, b):
                m = (canv[0].rel[y0:y1, x % W] == 255) & (cv.rel[y0:y1, x % W] == 255)
                assert (canv[0].idx[y0:y1, x % W][m] == cv.idx[y0:y1, x % W][m]).all(), ("seam", ci, x)
    return canv


def moss_blobs(cv, rng, n, y_lo, y_hi):
    """Moss cushions over stones and the joints between them: lighter on top, ragged edges (the GIF's moss runs in a
    band along the upper courses, a few cushions lower down)."""
    for _ in range(n):
        cx = int(rng.integers(16, cv.w - 24)) if cv.w > 60 else int(rng.integers(0, cv.w))   # (off the seam band)
        cy = int(rng.integers(y_lo, y_hi))
        bw = int(rng.integers(3, 8))
        bh = int(rng.integers(2, 4))
        for dy in range(-1, bh + 1):
            for dx in range(-1, bw + 1):
                x, y = cx + dx, cy + dy
                inside = 0 <= dx < bw and 0 <= dy < bh
                if not inside and rng.random() < 0.7:
                    continue
                if inside and (dx in (0, bw - 1)) and (dy in (0, bh - 1)) and rng.random() < 0.5:
                    continue
                v = cv.get(x, y)
                if v < 0:
                    continue
                t = MOSS1
                if dy >= bh - 1:
                    t = MOSS2 if rng.random() < 0.7 else MOSS3
                elif dy <= 0:
                    t = MOSS0 if rng.random() < 0.6 else MOSS1
                elif rng.random() < 0.3:
                    t = MOSS2
                cv.put(x, y, t, 255 if cv.rel[y, x % cv.w] == 255 else 140)


def voids(cv, rng):
    """Dark voids where joints cross (three stones meet), and a few along joints."""
    for y in range(cv.h):
        for x in range(cv.w):
            if cv.get(x, y) != JOINT:
                continue
            nb = [cv.get(x + 1, y), cv.get(x - 1, y), cv.get(x, y + 1), cv.get(x, y - 1)]
            joints = sum(1 for n in nb if n in (JOINT, VOID))
            if joints >= 3 and rng.random() < 0.4:
                cv.put(x, y, VOID, 0)
            elif joints == 2 and rng.random() < 0.02:
                cv.put(x, y, VOID, 0)


def end_tiles(rng):
    """The end face: 13 texels across, the same course rows; one or two stones per course."""
    out = []
    for v in range(N_END):
        cv = Canvas(END_W, FACE[1], wrap=False)
        for ci in range(len(COURSE_ROWS) - 1):
            y0, y1 = COURSE_ROWS[ci], COURSE_ROWS[ci + 1]
            hgt = y1 - y0 - 1
            q = rng.random()
            if q < 0.35:
                parts = [(0, END_W)]
            else:
                a = int(rng.integers(4, 9))
                parts = [(0, a), (a + 1, END_W - a - 1)]
            for x, l in parts:
                jt = 1 if (rng.random() < 0.2 and hgt > 3) else 0
                paint_stone(cv, x, y0 + 1, l, hgt - jt, rng, 0.35 if ci >= 4 else 0.05)
        voids(cv, rng)
        out.append(cv)
    return out


# ------------------------------------------------------------------ coping
UP_W = {3: 8, 4: 27, 5: 30, 6: 22, 7: 13}
UP_H = {8: 12, 9: 24, 10: 28, 11: 22, 12: 14}


def notch_bits(xl1, yl1, xl2, yl2, xr1, yr1, xr2, yr2):
    return xl1 | yl1 << 2 | xl2 << 4 | yl2 << 6 | xr1 << 8 | yr1 << 10 | xr2 << 12 | yr2 << 14


def unbits(b):
    return [(b >> s) & 3 for s in range(0, 16, 2)]


def profile_top(w, h, bits):
    """Top height (texels) of each column of a stepped block."""
    xl1, yl1, xl2, yl2, xr1, yr1, xr2, yr2 = unbits(bits)
    tops = []
    for c in range(w):
        t = h
        if c < xl1:
            t = h - yl1
        elif c < xl2:
            t = h - yl2
        if c >= w - xr1:
            t = min(t, h - yr1)
        elif c >= w - xr2:
            t = min(t, h - yr2)
        tops.append(t)
    return tops


def corner(rng, w):
    q = rng.random()
    if w >= 5 and q < 0.18:
        return (1, 2, 2, 1)          # two steps
    if q < 0.72:
        return (1, 1, 1, 0)          # one texel off the corner
    return (0, 0, 0, 0)


def paint_upright(cv, x0, w, h, bits, rng, moss_p, y0=0):
    tops = profile_top(w, h, bits)
    shift = int(rng.choice([-1, 0, 0, 1]))
    for c in range(w):
        t_top = tops[c]
        # vertical streaks down the stone
        col_tone = MIDL if c == 0 else (SHADE if c == w - 1 else MID)
        r = 0
        runs = []
        while r < t_top:
            ln = int(rng.integers(2, 5))
            t = col_tone if (c in (0, w - 1) and rng.random() < 0.7) else int(rng.choice([MID, MID, MIDL, SHADE, LIGHT]))
            runs.append((r, min(t_top, r + ln), t))
            r += ln
        for (ra, rb, t) in runs:
            for rr in range(ra, rb):
                tt = t
                if rr == 0:
                    tt = DARK
                elif rr == 1:
                    tt = min(tt, SHADE) if tt in STONE else SHADE
                elif rr == t_top - 1:
                    tt = LIGHT if c < w - 1 else MIDL
                    if c in (1, 2) and t_top == h:
                        tt = HIGH
                if tt in STONE:
                    tt = int(np.clip(tt + shift, DARK, HIGH))
                cv.put(x0 + c, y0 + rr, tt, 255)
    if rng.random() < moss_p:
        mc = int(rng.integers(0, max(1, w - 2)))
        base = rng.random() < 0.6
        for c in range(mc, min(w, mc + int(rng.integers(2, 4)))):
            if base:
                for rr in (1, 2):
                    cv.put(x0 + c, y0 + rr, MOSS1 if rr == 1 else MOSS2, 255)
            else:
                rr = tops[c] - 1
                cv.put(x0 + c, y0 + rr, MOSS2, 255)
                cv.put(x0 + c, y0 + rr - 1, MOSS1, 255)


def cope_strips(rng):
    out = []
    lists = []
    W, H = STRIP
    for v in range(N_FACE):
        cv = Canvas(W, H, wrap=False)
        cv.idx[:] = -1                              # transparent
        ups = []
        x = 0
        while True:
            w = pick(rng, UP_W)
            if x + w > W - 2:
                break
            h = pick(rng, UP_H)
            l = corner(rng, w)
            r = corner(rng, w)
            while l[2] + r[2] >= w - 1:              # keep at least a texel or two of flat top
                l = (1, 1, 1, 0) if l[2] > 1 else (0, 0, 0, 0)
                r = (0, 0, 0, 0)
            bits = notch_bits(l[0], l[1], l[2], l[3], r[0], r[1], r[2], r[3])
            paint_upright(cv, x, w, h, bits, rng, 0.16)
            ups.append([x, w, h, bits])
            x += w + (2 if rng.random() < 0.15 else 1)
        out.append(cv)
        lists.append(ups)
    return out, lists


def caps_atlas(rng):
    """Two end caps: a front sprite (along the wall) and an end sprite (across, 14 texels) each."""
    cv = Canvas(64, 16, wrap=False)
    cv.idx[:] = -1
    caps = []
    x = 0
    for k in range(2):
        w = int(rng.integers(9, 11))
        h = int(rng.integers(13, 15))
        bits = notch_bits(1, 2, 2, 1, 1, 2, 2, 1)
        paint_upright(cv, x, w, h, bits, rng, 0.3)
        ew = 14
        bits_e = notch_bits(1, 2, 3, 1, 1, 2, 3, 1)
        paint_upright(cv, x + w, ew, h, bits_e, rng, 0.25)
        # a diagonal crack / lighter vein across the end (the GIF's end cap)
        for i in range(6):
            cv.put(x + w + 3 + i, 3 + i, LIGHT if i % 2 else HIGH, 255)
            cv.put(x + w + 4 + i, 3 + i, MIDL, 255)
        caps.append([x, w, h, bits, x + w, ew])
        x += w + ew + 2
    return cv, caps


def ctop_tile(rng):
    cv = Canvas(32, 16)
    cv.idx[:] = MIDL
    for _ in range(40):
        bx, by = int(rng.integers(0, 32)), int(rng.integers(0, 16))
        bw, bh = [(1, 1), (2, 1), (1, 2), (2, 2)][int(rng.integers(0, 4))]
        t = int(rng.choice([LIGHT, LIGHT, HIGH, MID, MID, SHADE]))
        for dy in range(bh):
            for dx in range(bw):
                cv.put(bx + dx, (by + dy) % 16, t, 255)
    cv.rel[:] = 255
    return cv


# ------------------------------------------------------------------ foot plants
FOOT_PAL = {
    "g0": "1f3317", "g1": "2f4a20", "g2": "44652b", "g3": "5f8236", "g4": "86a447", "g5": "b0bf63",
    "seed": "b49c5c", "seed2": "8a7444",
    "pink0": "9a3a62", "pink1": "d06a92", "white0": "c9cbbf", "white1": "f2f2e6", "yel0": "c99a12", "yel1": "f2cf3a",
    "nettle0": "1e3018", "nettle1": "33502a",
}


def foot_atlas(rng):
    """The plants along a wall's feet, as cut-out cells (base row at the bottom of each cell). Drawn as tufts: blades
    fan out from a few roots, two texels wide low down, dark at the root, lighter towards the tips; flowers in
    clusters of 2 x 2 texels with a shade texel; no lone texels of a colour."""
    W, H = 256, 64
    img = np.zeros((H, W, 4), np.uint8)
    cells = {}
    P = {k: hexrgb(v) for k, v in FOOT_PAL.items()}

    def put(x, y, c, box=None):
        if box is not None:
            x0, y0, x1, y1 = box
            if not (x0 <= x < x1 and y0 <= y < y1):
                return
        if 0 <= x < W and 0 <= y < H:
            img[y, x, :3] = P[c]
            img[y, x, 3] = 255

    def blade(ox, oy, h, lean, cols, box, wide=2):
        for k in range(h):
            t = k / max(h - 1, 1)
            x = int(round(ox + lean * t ** 1.5))
            ci = min(int(t * len(cols) * 0.999 + 0.2), len(cols) - 1)
            put(x, oy - k, cols[ci], box)
            if k < wide:
                put(x + (1 if lean >= 0 else -1), oy - k, cols[max(ci - 1, 0)], box)

    def tufts(box, n_fans, blades, hmin, hmax, spread, cols_set):
        x0, y0, x1, y1 = box
        for f in range(n_fans):
            fx = int(rng.integers(x0 + 2, x1 - 2))
            for b in range(blades):
                lean = float(rng.normal(0, spread)) + (fx - (x0 + x1) / 2) * 0.35
                hh = int(rng.integers(hmin, hmax + 1))
                cols = cols_set[int(rng.integers(0, len(cols_set)))]
                blade(fx + int(rng.integers(-1, 2)), y1 - 1, hh, lean, cols, box)

    G_LIGHT = ["g1", "g2", "g3", "g4"]
    G_DARK = ["g0", "g1", "g2", "g3"]
    G_TIP = ["g1", "g2", "g3", "g4", "g5"]

    def grass(name, x0, y0, w, h, fans, blades, tall, seeds):
        box = (x0, y0, x0 + w, y0 + h)
        tufts(box, fans, blades, int(h * (0.45 if tall else 0.4)), h - 1, 3.6 if tall else 2.6,
              [G_LIGHT, G_DARK, G_TIP, G_LIGHT])
        for i in range(seeds):        # seed heads: a tan spike on a long stem
            sx = int(rng.integers(x0 + 2, x0 + w - 2))
            top = y0 + int(rng.integers(0, 2))
            for k in range(top + 3, y0 + h - 1):
                put(sx, k, "g3", box)
            for dy in range(4):
                put(sx, top + dy, "seed" if dy < 3 else "seed2", box)
                if dy in (1, 2):
                    put(sx + 1, top + dy, "seed2", box)
        cells[name] = [x0, y0, w, h]

    def flowers(name, x0, y0, w, h, petal, n_fl, fans, umbel=False, star=False):
        box = (x0, y0, x0 + w, y0 + h)
        tufts(box, fans, 7, int(h * 0.3), int(h * 0.7), 2.6, [G_DARK, G_LIGHT])
        p0, p1 = petal
        for i in range(n_fl):
            fx = int(rng.integers(x0 + 2, x0 + w - 3))
            fy = y0 + int(rng.integers(0, max(1, h // 3)))
            lean = int(rng.integers(-1, 2))
            for k in range(fy + 2, y0 + h - 1):
                put(fx + (lean if k < fy + 5 else 0), k, "g2", box)
            if umbel:               # cow parsley: a domed white head 4-5 wide, shade under
                wd = int(rng.integers(4, 6))
                for dx in range(1, wd - 1):
                    put(fx - wd // 2 + dx, fy, p1, box)
                for dx in range(wd):
                    put(fx - wd // 2 + dx, fy + 1, p1 if 0 < dx < wd - 1 else p0, box)
                put(fx, fy + 2, p0, box)
            else:
                put(fx, fy, p1, box); put(fx + 1, fy, p1, box)
                put(fx, fy + 1, p1, box); put(fx + 1, fy + 1, p0, box)
                if star:
                    put(fx - 1, fy, p0, box)
                elif rng.random() < 0.5:
                    put(fx, fy - 1, p1, box)
        cells[name] = [x0, y0, w, h]

    grass("grass_long_0", 0, 0, 20, 28, 4, 6, True, 2)
    grass("grass_long_1", 20, 0, 20, 28, 5, 6, True, 1)
    grass("grass_long_2", 40, 0, 22, 32, 5, 7, True, 3)
    grass("grass_mid_0", 62, 0, 18, 18, 4, 6, False, 0)
    grass("grass_mid_1", 80, 0, 18, 18, 4, 6, False, 1)
    flowers("campion", 98, 0, 18, 26, ("pink0", "pink1"), 4, 3)
    flowers("stitchwort", 116, 0, 20, 20, ("white0", "white1"), 6, 3, star=True)
    flowers("buttercup", 136, 0, 16, 18, ("yel0", "yel1"), 4, 3)
    flowers("cow_parsley", 152, 0, 24, 36, ("white0", "white1"), 3, 3, umbel=True)
    # nettle: dark serrated leaves in pairs up a stem
    x0, y0, w, h = 176, 0, 16, 26
    box = (x0, y0, x0 + w, y0 + h)
    for k in range(h - 2):
        put(x0 + 8, y0 + h - 1 - k, "nettle1", box)
    for lv in range(6):
        y = y0 + h - 4 - lv * 4
        for dx in range(1, 6 - lv // 2):
            for side in (-1, 1):
                put(x0 + 8 + side * dx, y - (dx // 2), "nettle0" if dx > 2 else "nettle1", box)
                put(x0 + 8 + side * dx, y - (dx // 2) + 1, "nettle0", box)
    cells["nettle"] = [x0, y0, w, h]
    # leafy rosette (dock / plantain): broad leaves fanning out low
    x0, y0, w, h = 192, 0, 22, 14
    box = (x0, y0, x0 + w, y0 + h)
    cx = x0 + w // 2
    for ang in np.linspace(0.25, np.pi - 0.25, 6):
        L = int(rng.integers(7, 10))
        for k in range(L):
            x = int(round(cx + np.cos(ang) * k * 1.1))
            y = int(round(y0 + h - 1 - np.sin(ang) * k * 0.9))
            put(x, y, "g2" if k < L - 2 else "g3", box)
            put(x, y - 1, "g3" if k < L - 2 else "g4", box)
            if 2 < k < L - 1:
                put(x + (1 if np.cos(ang) > 0 else -1), y, "g1", box)
    cells["dock"] = [x0, y0, w, h]
    # moss / clover low mat
    x0, y0, w, h = 214, 0, 22, 8
    box = (x0, y0, x0 + w, y0 + h)
    x = x0
    while x < x0 + w:
        ww = int(rng.integers(2, 4))
        top = y0 + int(rng.integers(2, 5))
        for xx in range(x, min(x + ww, x0 + w)):
            for y in range(top, y0 + h):
                put(xx, y, "g2" if y > top else "g4", box)
        x += ww
    cells["moss_mat"] = [x0, y0, w, h]
    return img, cells



# ------------------------------------------------------------------ output
def to_rgba(cv, pal, relief=True):
    """Upright picture (row 0 = top). Transparent where the canvas is -1."""
    idx = cv.idx[::-1]
    rel = cv.rel[::-1]
    img = np.zeros(idx.shape + (4,), np.uint8)
    solid = idx >= 0
    img[..., :3] = pal[np.clip(idx, 0, len(pal) - 1)]
    if relief:
        img[..., 3] = rel
    else:
        img[..., 3] = np.where(solid, 255, 0)
    img[~solid] = 0
    return img


def save(img, path):
    Image.fromarray(img, "RGBA" if img.shape[2] == 4 else "RGB").save(path)


def lone(cv):
    """Lone stone texels (all 4 neighbours a different index): the pixel-art 'confetti' count."""
    H, W = cv.idx.shape
    n = 0
    for y in range(1, H - 1):
        for x in range(1, W - 1):
            v = cv.idx[y, x]
            if v in (JOINT, VOID, -1):
                continue
            if all(cv.idx[y + dy, x + dx] != v for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                n += 1
    return n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=OUT)
    ap.add_argument("--check", default="")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    rng = np.random.default_rng(SEED)
    faces = face_tiles(rng)
    ends = end_tiles(rng)
    strips, ups = cope_strips(rng)
    caps_cv, caps = caps_atlas(rng)
    ctop = ctop_tile(rng)
    for k, cv in enumerate(faces):
        st = cv.idx
        print("face v%d: joints/voids %.1f%%, moss %.1f%%, lone texels %d" % (
            k, 100 * np.isin(st, (JOINT, VOID)).mean(), 100 * np.isin(st, MOSSES).mean(), lone(cv)))
    meta = {"ppm": PPM, "face": list(FACE), "end_w": END_W, "strip": list(STRIP), "courses": list(COURSE_ROWS),
            "n_face": N_FACE, "n_end": N_END, "uprights": ups, "caps": caps, "caps_size": [64, 16],
            "ctop": [32, 16], "families": {}}
    sheet_parts = []
    for fam in FAMILIES:
        pal = pal_of(fam)
        fimgs = []
        for k, cv in enumerate(faces):
            img = to_rgba(cv, pal)
            save(img, os.path.join(a.out, f"wall_face_{fam}_v{k}.png"))
            fimgs.append(img)
        for k, cv in enumerate(ends):
            save(to_rgba(cv, pal), os.path.join(a.out, f"wall_end_{fam}_v{k}.png"))
        simgs = []
        for k, cv in enumerate(strips):
            img = to_rgba(cv, pal, relief=False)
            save(img, os.path.join(a.out, f"wall_cope_{fam}_v{k}.png"))
            simgs.append(img)
        cimg = to_rgba(caps_cv, pal, relief=False)
        save(cimg, os.path.join(a.out, f"wall_caps_{fam}.png"))
        save(to_rgba(ctop, pal, relief=False), os.path.join(a.out, f"wall_ctop_{fam}.png"))
        stone = np.concatenate([f[..., :3][f[..., 3] == 255] for f in fimgs])
        meta["families"][fam] = {"palette": FAMILIES[fam],
                                 "face_stone_mean": [round(float(c), 1) for c in stone.mean(0)]}
        sheet_parts.append((fam, fimgs, [to_rgba(e, pal) for e in ends], simgs, cimg))
    # old files from the first pass that nothing reads any more
    for old in ("wall_band_cots.png", "wall_band_grit.png", "wall_btop_cots.png", "wall_btop_grit.png",
                "wall_cope_cots.png", "wall_cope_grit.png"):
        p = os.path.join(a.out, old)
        if os.path.exists(p):
            os.remove(p)
    for fam in ("cots", "grit"):
        for v in range(3):
            p = os.path.join(a.out, f"wall_face_{fam}_v{v}_n.png")
            if os.path.exists(p):
                os.remove(p)
    foot, cells = foot_atlas(np.random.default_rng(SEED + 7))
    save(foot, os.path.join(a.out, "wfoot_atlas.png"))
    json.dump({"size": [foot.shape[1], foot.shape[0]], "ppm": PPM, "cells": cells},
              open(os.path.join(a.out, "wfoot.json"), "w"), indent=1)
    json.dump(meta, open(os.path.join(a.out, "wall.json"), "w"), indent=1)
    gate_art(a.out)
    print("written to", a.out, "uprights per strip", [len(u) for u in ups])
    if a.check:
        sheet(a.check, sheet_parts)


# ------------------------------------------------------------------ gateway (owner, 29 Nov 2026: 360 GIF of a wooden
# five-bar gate between two square stone pillars of the wall's stone, "Add these occasionally"). Added after the wall
# art with its own random generator, so every wall file above stays byte-identical.
PILLAR_W = 15          # body face width (texels; the builder's gatepost is 0.45 m)
PILLAR_BODY = 44       # body height from the pillar's base (0.1 m in the ground; it stands ~0.2 m over the coping)
PILLAR_CAP = 7         # cap stone height
CAP_W = 17             # cap face width (1 texel proud each side)
PILLAR_COURSES = (8, 8, 7, 7, 7, 7)
# sRGB timber of the GIF's gate (percentiles of its wood pixels, f000) and its black strap hinges
WOOD = ["342115", "4e3624", "624632", "6c4f39", "7a5a42", "886a50"]
IRON = ["1c1c1d", "3a3a3d"]


def pillar_atlas(rng):
    """Pillar atlas, rows counted up: rows 0..35 four body faces (cells 18 wide), rows 38..44 four cap side faces,
    rows 46..62 the cap top (17 x 17). Big blocks, one or two to a course, bonded round the corners like quoins;
    moss on the foot courses (the GIF's pillars are mossy at the bottom)."""
    cv = Canvas(72, 72, wrap=False)
    for f in range(4):
        x0 = f * 18
        y = 0
        for ci, ch in enumerate(PILLAR_COURSES):
            h = ch - 1
            split = (ci + f) % 2 == 1
            moss = 0.75 if ci < 2 else 0.12
            if split:
                a = int(rng.integers(5, 10))
                paint_stone(cv, x0, y + 1, a, h, rng, moss)
                paint_stone(cv, x0 + a + 1, y + 1, PILLAR_W - a - 1, h, rng, moss)
            else:
                paint_stone(cv, x0, y + 1, PILLAR_W, h, rng, moss, notch=(False, False, False, False))
            y += ch
        # a moss patch at the foot (one or two faces strongly)
        n = 14 if f in (0, 2) else 5
        for _ in range(n):
            mx = x0 + int(rng.integers(0, PILLAR_W))
            my = int(rng.integers(1, 11))
            if cv.get(mx, my) not in (JOINT, VOID, -1):
                cv.put(mx, my, int(rng.choice([MOSS1, MOSS2, MOSS2, MOSS3])), 255)
                if mx + 1 < x0 + PILLAR_W and cv.get(mx + 1, my) not in (JOINT, VOID, -1):
                    cv.put(mx + 1, my, MOSS1, 255)
        # cap side: one long stone with a lit top edge
        paint_stone(cv, x0, 46, CAP_W, PILLAR_CAP - 1, rng, 0.25, notch=(True, True, False, False))
    # cap top: a slab, lit, with mottling and a darker rim on two sides
    for x in range(CAP_W):
        for y in range(CAP_W):
            t = LIGHT
            if x == CAP_W - 1 or y == 0:
                t = MIDL
            if (x in (0, CAP_W - 1)) and (y in (0, CAP_W - 1)):
                t = JOINT
            cv.put(x, 54 + y, t, 255)
    for _ in range(40):
        x, y = int(rng.integers(1, CAP_W - 1)), int(rng.integers(1, CAP_W - 1))
        cv.put(x, 54 + y, int(rng.choice([HIGH, MIDL, MID, LIGHT, MOSS1])), 255)
    return cv


def wood_strip(rng):
    """64 x 8 timber strip (row 0 = the top edge of a bar ... row 5 its shaded underside; grain runs along x, knots),
    rows 6-7 = the strap hinges' black iron and its highlight."""
    W = [hexrgb(c[:6]) for c in WOOD]
    img = np.zeros((8, 64, 4), np.uint8)
    img[..., 3] = 255
    base = [4, 3, 3, 2, 2, 1]
    for r in range(6):
        x = 0
        while x < 64:
            ln = int(rng.integers(3, 11))
            t = base[r] + int(rng.choice([0, 0, 0, 1, -1]))
            t = int(np.clip(t, 1, 5)) if r not in (0, 5) else (5 if r == 0 else 0)
            if r == 0 and rng.random() < 0.3:
                t = 4
            img[r, x:x + ln, :3] = W[t]
            x += ln
    for _ in range(3):
        kx = int(rng.integers(2, 60))
        img[2:4, kx:kx + 2, :3] = W[0]
        img[1, kx, :3] = W[1]
    img[6, :, :3] = hexrgb(IRON[0])
    img[7, :, :3] = hexrgb(IRON[1])
    return img


def gate_art(out):
    rng = np.random.default_rng(SEED + 31)
    pcv = pillar_atlas(rng)
    for fam in FAMILIES:
        save(to_rgba(pcv, pal_of(fam), relief=False), os.path.join(out, f"gate_pillar_{fam}.png"))
    save(wood_strip(rng), os.path.join(out, "gate_wood.png"))
    json.dump({"ppm": PPM, "pillar_w": PILLAR_W, "pillar_body": PILLAR_BODY, "pillar_cap": PILLAR_CAP, "cap_w": CAP_W,
               "atlas": [72, 72], "cell": 18, "cap_row": 46, "top_row": 54, "wood": WOOD, "iron": IRON},
              open(os.path.join(out, "gate.json"), "w"), indent=1)
    print("gateway art: gate_pillar_<family>.png, gate_wood.png, gate.json")


def up(img, k):
    return np.repeat(np.repeat(img, k, 0), k, 1)


def mock_wall(face, strip, k):
    """A side-on mock at k px per texel: 2 m of face (rows to the body top ~30) under the coping strip."""
    W = 72
    body = face[2:, :W, :3].copy()           # the body's top rows 30..32 hidden under the coping
    cop = strip[:, :W]
    sky = np.zeros(cop.shape[:2] + (3,), np.uint8)
    sky[...] = (205, 205, 205)
    cop3 = np.where(cop[..., 3:4] > 0, cop[..., :3], sky)
    return up(np.concatenate([cop3, body[:25]], 0), k)


def sheet(path, parts):
    rows = []
    for fam, fimgs, eimgs, simgs, cimg in parts:
        row = [up(f[..., :3], 3) for f in fimgs[:2]]
        rows.append(np.concatenate([np.pad(r, ((0, 6), (0, 6), (0, 0))) for r in row], 1))
        row = [up(s[..., :3] * (s[..., 3:4] > 0), 3) for s in simgs[:2]] + [up(cimg[..., :3], 3)] + [up(e[..., :3], 3) for e in eimgs]
        hm = max(r.shape[0] for r in row)
        rows.append(np.concatenate([np.pad(r, ((0, hm - r.shape[0] + 6), (0, 6), (0, 0))) for r in row], 1))
        rows.append(np.pad(mock_wall(fimgs[0], simgs[0], 6), ((0, 12), (0, 0), (0, 0))))
    Wm = max(r.shape[1] for r in rows)
    rows = [np.pad(r, ((0, 0), (0, Wm - r.shape[1]), (0, 0)), constant_values=40) for r in rows]
    Image.fromarray(np.concatenate(rows, 0).astype(np.uint8), "RGB").save(path)
    print("sheet", path)


if __name__ == "__main__":
    main()
