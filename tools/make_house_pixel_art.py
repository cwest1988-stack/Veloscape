"""Veloscape HD-2D: authored pixel-art tiles for the house kit (owner, 28 Nov 2026: "OCTOPATH TRAVELLER STYLE
2.5d PIXEL ART"; build spec C3, sections A.1 / A.3 / A.4).

  .venv\\Scripts\\python.exe -I tools\\make_house_pixel_art.py [--check <sheet.png>] [--from-png] [--force]
      [--out <dir>] [--cotswold-alt]   (--cotswold-alt: the owner's A/B wall_6, only into a scratch --out)

The owner turned down painted procedural patterns, smooth photos on a fine grid and a screen-wide pixel
filter. So these tiles are drawn the way a pixel artist draws them: the STRUCTURE comes from rules (brick
bond, stone courses, roof courses, each unit with a lit top row and a shadowed edge, mortar and shadow lines
one texel wide), and only the TONE of each unit (each brick, stone, tile or pebble) is taken from the real
photo (assets/source/house_photo/*_Color.jpg), snapped to a designed hue-shifted ramp. No per-texel noise.
Every texel is one of its material's palette colours; there are no single stray texels.

Writes assets/textures/house_kit_px/ (only game_hd2d reads it; it refuses to overwrite without --force):
- wall_<f>_v<0..2>.png   192 x 96 texels (6 x 3 m at 32 texels/m), wall finishes 0-9, 3 variants each
                         (other unit tones and specials, the same bond, so any variant joins any other)
- roof_<r>_v<k>.png, roof_4b_v<k>.png, roof_4c_v<k>.png   180 x 80 (5.625 x 2.5 m). NOT 192 wide as the
                         spec first said: 192 is not divisible by its own slate (10) or concrete tile (9)
                         widths; 180 is divisible by 5, 6, 9 and 10, so every roof wraps without a part tile.
- hang_<r>_v<k>.png      tile hanging in roof materials 0-3 (secondary finishes 8-11), 180 x 80
- plinth_0.png / plinth_1.png   engineering brick / dark render band, 192 x 96
- soldier_<f>.png        24 x 7 soldier course (bricks on end) for brick finishes 0, 1, 2
- ridge_<r>.png          192 x 6 half-round ridge capping for each roof material
- parts.png              128 x 64 small parts as palette INDICES (R = slot x 16 + 8, A = 255 where drawn)
- palettes.png           16 x 40: one row per material, slots 0-6 = ramp t0..t6, 7 = accent, 8-15 secondary
- shift/<tile>.png       the tile's five palette-shift layers stacked top to bottom: -3, -2, -1, 0, +1
                         (every texel moved along its own sub-ramp and clamped), ready to slice into a
                         Texture2DArray. STORED IN SAMPLING ORDER: image row 0 of each layer = texel row 0
                         = the wall foot / the eaves course, i.e. upside down compared with the base PNG.
- idx/<tile>.png         8-bit palette slot per texel (upright), for a game that rebuilds the shifts itself
- kit_px.json            everything the game needs: sizes, array layer order, palette rows and sub-ramps,
                         the bed-joint slot per brick finish, part cells, and per-tile stats.

The base PNGs are upright (as seen on the wall: the bottom image row is z = 0 / the eaves) so they can be
edited by hand; --from-png re-reads them, snaps every texel to its palette row and rebuilds idx/ and shift/.
--check prints the asserted rules and writes a sheet with every tile at 1x and an 8x window, plus each
tile at full 8x beside it (<sheet>_8x/).

Where this departs from the spec, and why (all decided while looking at the tiles at 8x):
- Tone LEVEL: each finish starts at the ramp tone its photo's median unit maps to, then moves in 1/8 tones
  only as far as needed for the tile mean to sit within 6% of the photo's mean (the rule is 12%); bricks only
  at levels where the bed joint keeps 1.25-1.45x (render therefore sits round t4..t5, not t2..t4).
- Hue: a wall / roof row's primary ramp is turned toward its photo (or its TARGETS colour) only as far as
  the 10 deg rule needs (7 deg left); the turns are in kit_px.json palettes.hue_fit_deg (red ~3, buff ~-5,
  gritstone ~11; dark brick and Cotswold stone need none since they aim at TARGETS).
- Roof joints are 1 tone under the tile, not t0: with t0 joints every roof read as a brick wall. The t0
  shadow row under every course stays (the dark line under each course).
- Stone specials 1 in 16 (spec 1 in 12) to stay near "about 5%"; seven roof tiles (5 + 4b + 4c), not eight.

Second pass (F1, 29 Nov 2026), on the first in-game pictures (faults in the build report):
- TARGETS: art-directed tile means where the photo is the wrong material for the finish's name (dark
  Victorian brick, Cotswold stone, stone slates), so the 12% / 10 deg rules aim at the right colour.
- Roofs: every course offset half a tile (half bond), a lit lower edge broken by a joint running the full
  height, wider tiles (plain 9, slate 12, concrete 15 texels), one tone of the ramp for most tiles (`tuned`
  tries whole-tone levels first) and odd tiles at most a tone off in the same family (no pink / olive
  slates): from the drone the old slate and concrete read as a checkerboard, roof_1 as a grid, clay as planks.
- Render and pebbledash in half-tone steps (HALF_ROWS): soft zones banded twice, scattered 2-6 texel
  patches, 5-6 tones; pebbledash thrown at random (the first pebbledash was a regular grid of dashes).
- Clay brick on three tones round its level, specials muted (no purple), Flemish headers a plum tone.

Third pass (F2, 29 Nov 2026), on the review's drone pictures:
- Slate (roof_2, hang_2): a darker, bluer ramp and an art-directed mean (TARGETS) so it reads blue-grey slate
  under the warm evening sun instead of a light neutral grey; its lighter / darker slates half a tone off
  (HALF_ROWS), the light ones under 5% of slates; the t0 line under every course as before.
- Stone slates (roof_4, 4b, 4c): fewer slates off the roof's tone and no lit edge above one tone over it.
- --cotswold-alt writes an alternative wall_6 for the owner to compare (see COTSWOLD_ALT); the installed
  Cotswold stone is unchanged until the owner chooses.
"""
import argparse
import json
import os
import sys

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_house_photo_textures as hp  # noqa: E402  (photo list, colour helpers, drawn-finish brightness)

ROOT = hp.ROOT
OUT = os.path.join(ROOT, "assets", "textures", "house_kit_px")
PPM = 32
WALL = (192, 96)
ROOF = (180, 80)
SHIFTS = (-3, -2, -1, 0, 1)
VARIANTS = 3
SEED = 20261128

# ---------------------------------------------------------------- colour

def hexrgb(h):
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))


def ylum(c):
    """Rec.709 luminance on sRGB 0-255 values (the spec's Y)."""
    c = np.asarray(c, dtype=np.float64)
    return 0.2126 * c[..., 0] + 0.7152 * c[..., 1] + 0.0722 * c[..., 2]


def oklab(rgb):
    a = hp.lin(np.asarray(rgb, dtype=np.float64).reshape(-1, 3))
    m1 = np.array([[0.4122214708, 0.5363325363, 0.0514459929], [0.2119034982, 0.6806995451, 0.1073969566],
                   [0.0883024619, 0.2817188376, 0.6299787005]])
    m2 = np.array([[0.2104542553, 0.7936177850, -0.0040720468], [1.9779984951, -2.4285922050, 0.4505937099],
                   [0.0259040371, 0.7827717662, -0.8086757660]])
    lms = np.cbrt(a @ m1.T)
    return (lms @ m2.T).reshape(np.shape(rgb)[:-1] + (3,))


def from_oklab(lab):
    lab = np.asarray(lab, dtype=np.float64).reshape(-1, 3)
    m2i = np.array([[1.0, 0.3963377774, 0.2158037573], [1.0, -0.1055613458, -0.0638541728],
                    [1.0, -0.0894841775, -1.2914855480]])
    m1i = np.array([[4.0767416621, -3.3077115913, 0.2309699292], [-1.2684380046, 2.6097574011, -0.3413193965],
                    [-0.0041960863, -0.7034186147, 1.7076147010]])
    lin = ((lab @ m2i.T) ** 3) @ m1i.T
    return hp.srgb(lin).reshape(-1, 3)


def lch(rgb):
    L, a, b = oklab(np.asarray(rgb, dtype=np.float64)[None])[0]
    return L, float(np.hypot(a, b)), float(np.degrees(np.arctan2(b, a)) % 360.0)


def from_lch(L, C, h):
    r = np.radians(h)
    return tuple(int(v) for v in from_oklab([[L, C * np.cos(r), C * np.sin(r)]])[0])


def toward(h, target, deg):
    d = (target - h + 180.0) % 360.0 - 180.0
    return (h + np.sign(d) * min(abs(d), deg)) % 360.0


def rule(base, t):
    """The spec's generic ramp rule (A.4, OKLCH): tone t (0..6) of a ramp whose t3 is `base`."""
    L, C, h = lch(base)
    if t == 3:
        return tuple(base)
    if t == 0:
        return from_lch(L * 0.38, C * 0.8, toward(h, 265, 15))
    if t == 1:
        return from_lch(L * 0.62, C * 0.9, toward(h, 265, 12))
    if t == 2:
        return from_lch(L * 0.82, C, toward(h, 265, 5))
    if t == 4:
        return from_lch(L + (1 - L) * 0.18, C, toward(h, 70, 6))
    if t == 5:
        return from_lch(L + (1 - L) * 0.35, C * 0.8, toward(h, 70, 10))
    return from_lch(L + (1 - L) * 0.50, C * 0.7, toward(h, 70, 12))


# ---------------------------------------------------------------- palettes (spec A.4, rows 0-37)
# name, primary ramp (hex), slot of the first primary, accents, secondary (mortar / joints)
PAL = [
    ("wall_0 red brick", "3e2329 5c2c2a 74352a 8c402d a14d33 b5603d c97e52", 0, "6b3d33", "5f5a57 7c7772 948f88 a8a29a bdb8ae"),
    ("wall_1 dark brick", "2a1a1e 3e2327 522f30 663b38 7b4942 905a4e a97162", 0, "553234", "4e4a46 5e5a55 6f6a63 7e7a72 928d84"),
    ("wall_2 buff brick", "4a3e34 66543f 7e684d 957d5c ab926c c0a87f d6c298", 0, "8a6e4e", "7c766c 958f84 aaa497 bcb6a8 cec8b9"),
    ("wall_3 cream render", "5e5a4c 7d7764 9b947c b8ae92 cbc1a3 dbd1b2 eae1c4", 0, "6f6855", ""),
    ("wall_4 white render", "5c5f68 7f828a a0a2a4 c2c2bd d6d5cd e6e3d9 f3f0e6", 0, "8e8a80", ""),
    ("wall_5 pebbledash", "46433f 625e57 7d786f 958f84 aba599 c0b9ab d4cdbf", 0, "", ""),
    ("wall_6 Cotswold stone", "3e3022 5e4a34 816945 9f8257 b89969 ccaf7e dfc79a", 0, "a39272", "4a3c2c 5a4a38 6c5a45"),
    ("wall_7 grey render", "45494e 5f6368 787c7f 909393 a6a8a6 bbbcb8 d0d0ca", 0, "", ""),
    ("wall_8 painted brick", "6a6b70 8a8a8c a6a5a2 bfbdb6 d2cfc6 e2ded3 efebe0", 0, "8c4a36", "7c7a75 95938c"),
    ("wall_9 gritstone", "28221e 3a312b 4f443a 63574a 786a5a 8e7f6c a49580", 0, "", "1f1c1a 2e2925"),
    ("roof_0 clay plain tile", "3a2124 55282a 6a3226 7f3c2b 934a33 a85b3c bd7350", 0, "5e5c30", ""),
    ("roof_1 brown concrete", "241e1c 352a25 44362e 534237 634f41 755e4d 8a715e", 0, "", ""),
    # slate (F2): the spec's ramp (171a20 232831 2e3540 39424e 45505d 535f6c 6b7680) at 0.89x OKLCH lightness,
    # 1.68x chroma (t3 0.024 -> 0.040), hue +2 deg: in the warm evening sun the old slate read neutral grey
    # (on screen hue ~180, saturation 0.01-0.05) and light (median Y 68 against 10.jpg's roof 53)
    ("roof_2 slate", "10141e 19202f 212c3e 29374b 324459 3e5166 546576", 0, "", ""),
    ("roof_3 grey concrete", "222426 313437 3f4246 4e5155 5d6063 6e7072 858684", 0, "", ""),
    ("roof_4 stone slates", "2b2620 3d362b 514838 655a45 7a6d57 907f68 a8977d", 0, "b3a674", ""),
    ("trim white", "6e6a62 918c82 b3aea3 d2cec2 e2ded2 eeeadf f8f5ec", 0, "", ""),
    ("trim dark", "0b0c0e 141619 1c1f23 25292e 30353b 3e444b 555c64", 0, "", ""),
    ("glass", "101417 192024 22292e 2e363c 4b5860 74838c a9b8c0", 0, "", ""),
    ("curtain oatmeal", "5a4a36 74624a 8d7a5e", 1, "", ""),
    ("curtain burgundy", "3a1619 551f22 6e2a2a", 1, "", ""),
    ("curtain navy", "171d2c 222b40 2f3a55", 1, "", ""),
    ("curtain sage", "3e4535 555f47 6f7a5e", 1, "", ""),
    ("nets / blinds", "6f6c64 8a867c a7a398 c0bcb0 d6d2c6", 0, "", ""),
    ("door black", "090a0d 111318 1a1d24 252a33 3a404b", 0, "", ""),
]
# doors 1-7: the house kit's DOOR_COLOURS (linear) through the generic rule; door 4 (white) = the trim row
DOOR_LIN = [(0.06, 0.10, 0.24), (0.06, 0.20, 0.12), (0.36, 0.06, 0.08), None, (0.32, 0.34, 0.36),
            (0.34, 0.22, 0.12), (0.62, 0.10, 0.08)]
PAL_TAIL = [
    ("brass / chrome", "4a3a1c 6e5626 9a7c36 c4a24a e8cc78", 0, "", "3a3e44 6b7078 a6abb2 dfe2e6"),
    ("pot terracotta", "2a1712 4a2418 6a3221 8a442b a85836 c47048", 0, "", ""),
    ("pot buff", "3a3024 6a5a42 8c7a5a ad9a75 cdb88e", 0, "", ""),
    ("stone dressings", "6a6150 857b66 a0967e b9ae94 cfc4a8 e1d7bc eee6cf", 0, "", ""),
    ("steps / paving", "4f4c47 6b6863 85827b 9d9991 b3afa6 c6c2b9", 0, "", ""),
    ("plinth engineering brick", "1f1b1e 2b2528 372f33 433a3e 514649", 0, "", "4e4b48"),
    ("night interior", "3a2414 6e4220 a8682e d89a4e f2c47c fbe2aa", 0, "", ""),
]
ACCENT_RAMPS = {0, 1, 2, 6, 8, 10, 12, 14}      # rows whose accent units take the shift layers too
# Render and pebbledash rows also get HALF tones (slots 8-13: the OKLab midpoint of t_i and t_i+1, their own
# sub-ramp, so a shift moves a half tone as far as a whole one): render's soft variation is half a ramp step
# (grey render's whole steps are ~20 levels of Y apart, far too loud for the faint mottling of real render).
# Slate (12) too, since F2: its lighter / darker slates are half a tone off (whole-tone ones made the roof a
# patchwork of pale squares from the drone).
HALF_ROWS = {3, 4, 5, 7, 12}
# Art-directed mean colours that replace the photo's mean in the tile-mean rules (+-12% Y, 10 deg hue): the
# photos are only tone samples, and two of them are the wrong stone or brick for the finish's name.
# - wall 1: Bricks094 is a mid-brown brick; the dark Victorian brick should be a darker red-brown / plum-brown
#   (the 10-degree rule turned the spec's ramp 17 deg to brown with mauve headers: open fault C3). Its ramp
#   is turned 8 deg toward plum as well: in the evening sun the first try had the same hue as the red brick.
# - wall 6: Bricks084 is a pale khaki sandstone; the rule turned the honey ramp 15 deg to lemon-khaki. Real
#   weathered Cotswold limestone is honey / golden-grey at a mid value (lit faces ~ c8aa78, shaded and greyer
#   stones ~ 9c8a6c, recessed joints ~ 5a4a38), so the wall's mean is about a88c62. Its ramp is the spec's
#   honey with 12% less colour from t2 up (in the evening sun the first honey read orange-peach).
# - roof 4: the stone slates are the same limestone, weathered: a golden grey, a step darker than the walls,
#   not the near-brown of RoofingTiles003 (Y 68: in the game they read dark brown beside the honey walls, F1).
# - roof 2: the slate, darker and bluer than RoofingTiles013A (Y 63, near-neutral), so it still reads blue-grey
#   under the warm evening sun (F2): the mean of the redrawn tile on the ramp above.
TARGETS = {("wall", 1): "634540", ("wall", 6): "a88c62", ("roof", 4): "5a5143", ("roof", 2): "263345"}

# --cotswold-alt (F2, for the owner's A/B; only into a scratch --out): wall_6 with 15% less colour (ramp and
# target), joints moved toward a lime grey, courses mostly 4 or 7 texels, and a 1-texel dark bottom row and right
# column on every stone (light from the upper left). Review: "Cotswold stone over-saturated and very regular,
# with heavy orange joints". Off, wall_6 is drawn exactly as before.
COTSWOLD_ALT = False
COTSWOLD_ALT_JOINTS = "56524a 686359 7a7469"    # OKLCH L 0.44 / 0.50 / 0.56, C 0.014-0.018, hue 82: grey, not orange
COTSWOLD_ALT_COURSES = ((4, 5, 6, 7), (0.4, 0.15, 0.05, 0.4))


def cotswold_alt_row(row):
    """PAL row 6 for --cotswold-alt: the ramp at 0.85x OKLCH chroma, lime-grey joints."""
    name, prim, first, acc, sec = row
    less = []
    for h in prim.split():
        L, C, hh = lch(hexrgb(h))
        less.append("%02x%02x%02x" % from_lch(L, C * 0.85, hh))
    return (name + " (alt)", " ".join(less), first, acc, COTSWOLD_ALT_JOINTS)


def target_of(prefix, i):
    """TARGETS entry, with wall_6's chroma cut 15% under --cotswold-alt."""
    t = TARGETS.get((prefix, i))
    if t and COTSWOLD_ALT and (prefix, i) == ("wall", 6):
        L, C, h = lch(hexrgb(t))
        t = "%02x%02x%02x" % from_lch(L, C * 0.85, h)
    return t


class Palettes:
    """palettes.png: 40 rows x 16 slots. Each row's sub-ramps (dark -> light slot lists) say how a texel moves
    under a shift: the primary ramp t0..t6, each accent's own small ramp (made by the generic rule into free
    secondary slots), and the mortar / joint ramp."""

    def __init__(self):
        self.rgb = np.zeros((40, 16, 3), np.uint8)
        self.used = np.zeros((40, 16), bool)
        self.ramps = {}
        self.names = {}
        self.half = {}
        rows = list(PAL)
        if COTSWOLD_ALT:
            rows[6] = cotswold_alt_row(rows[6])
        for d, lin in enumerate(DOOR_LIN, start=1):
            if lin is None:
                rows.append(("door white = trim white", PAL[15][1], 0, "", ""))
            else:
                base = tuple(int(v) for v in hp.srgb(np.array(lin)))
                rows.append((f"door {d}", " ".join("%02x%02x%02x" % rule(base, t) for t in range(7)), 0, "", ""))
        rows += PAL_TAIL
        for r, (name, prim, first, acc, sec) in enumerate(rows):
            self.names[r] = name
            given = [hexrgb(h) for h in prim.split()]
            ramp = [None] * 7
            for k, c in enumerate(given):
                ramp[first + k] = c
            top = first + len(given) - 1
            for t in range(7):                       # unlisted tones from the generic rule: darker ones about
                if ramp[t] is None:                  # t3, lighter ones stepping up from the lightest listed
                    ramp[t] = rule(ramp[3], t) if t < first else rule(ramp[top], 3 + t - top)
            for t in range(7):
                self._set(r, t, ramp[t])
            ramps = [list(range(7))]
            secs = [hexrgb(h) for h in sec.split()]
            accs = [hexrgb(h) for h in acc.split()]
            sec_slots = list(range(8, 8 + len(secs)))
            for s, c in zip(sec_slots, secs):
                self._set(r, s, c)
            free = 8 + len(secs)
            acc_slots = []
            for k, c in enumerate(accs):             # accent 1 in slot 7, a second one (slate) in a free slot
                s = 7 if k == 0 else free
                free += k > 0
                self._set(r, s, c)
                acc_slots.append(s)
            if sec_slots:
                ramps.append(sec_slots)
            if r == 36:                              # plinth: one listed mortar, give it a darker and lighter one
                ramps[-1] = self._extend(r, sec_slots[0], free)
                free += 2
            if r in ACCENT_RAMPS:
                for s in acc_slots:
                    ramps.append(self._extend(r, s, free))
                    free += 3
            if r in HALF_ROWS:                       # half tones between t_i and t_i+1 (render, pebbledash)
                half = []
                for i in range(6):
                    lab = (oklab(np.array(ramp[i], np.float64)[None])[0] + oklab(np.array(ramp[i + 1], np.float64)[None])[0]) / 2
                    self._set(r, free, from_oklab(lab[None])[0])
                    half.append(free)
                    free += 1
                ramps.append(half)
                self.half[r] = half
            assert free <= 16, f"palette row {r} needs more than 16 slots"
            self.ramps[r] = ramps
        self.spec = {r: [tuple(int(v) for v in self.rgb[r, s]) for s in range(16)] for r in self.ramps}
        self.hue_fit = {}
        for r in self.ramps:                         # sanity: unique colours, ramps dark -> light
            cols = [tuple(self.rgb[r, s]) for s in range(16) if self.used[r, s]]
            assert len(cols) == len(set(cols)), f"palette row {r} repeats a colour"
            for ramp in self.ramps[r]:
                L = [lch(self.rgb[r, s])[0] for s in ramp]
                assert all(L[i] < L[i + 1] for i in range(len(L) - 1)), f"row {r} ramp {ramp} not dark->light"

    def rotate_to(self, r, deg):
        """Turn row r's primary ramp (t0..t6) `deg` degrees of OKLCH hue from the spec's colours, keeping
        lightness and chroma: the ramp's own designed hue shifts between tones stay as they were."""
        for s in range(7):
            L, C, h = lch(self.spec[r][s])
            self.rgb[r, s] = from_lch(L, C, h + deg)
        self.hue_fit[r] = round(float(deg), 1)

    def _set(self, r, s, c):
        c = tuple(int(v) for v in c)
        others = {tuple(self.rgb[r, k]) for k in range(16) if self.used[r, k] and k != s}
        while c in others:                          # generated tones must not repeat a listed one
            c = (min(255, c[0] + 1), c[1], c[2])
        self.rgb[r, s] = c
        self.used[r, s] = True

    def _extend(self, r, s, free):
        """A small ramp round slot s: generic-rule t1 / t2 below it and t4 above, in free slots."""
        base = tuple(int(v) for v in self.rgb[r, s])
        if r == 36:
            self._set(r, free, rule(base, 2))
            self._set(r, free + 1, rule(base, 4))
            return [free, s, free + 1]
        self._set(r, free, rule(base, 1))
        self._set(r, free + 1, rule(base, 2))
        self._set(r, free + 2, rule(base, 4))
        return [free, free + 1, s, free + 2]

    def lut(self, r, shift):
        """Slot -> slot after a shift (moved along its own sub-ramp, clamped)."""
        out = np.arange(16, dtype=np.uint8)
        for ramp in self.ramps[r]:
            for i, s in enumerate(ramp):
                out[s] = ramp[int(np.clip(i + shift, 0, len(ramp) - 1))]
        return out

    def colours(self, r, idx):
        return self.rgb[r][idx]

    def image(self):
        a = np.zeros((40, 16, 4), np.uint8)
        a[..., :3] = self.rgb
        a[..., 3] = np.where(self.used, 255, 0)
        return Image.fromarray(a, "RGBA")


# ---------------------------------------------------------------- photos (tone sampling only)

class Photo:
    """A photo finish as make_house_photo_textures prepared it (true colours x tint x one brightness number
    matching the drawn finish), so 'the photo's mean' is the colour the photo-finish game showed."""

    def __init__(self, prefix, i):
        aid, kind, val, tint = (hp.WALLS if prefix == "wall" else hp.ROOFS)[i]
        col = Image.open(os.path.join(hp.SRC, f"{aid}_Color.jpg")).convert("RGB")
        a = hp.lin(np.asarray(col))
        if tint is not None:
            a = a * np.array(tint)
        target = hp.lum(np.asarray(Image.open(os.path.join(hp.OLD, f"{prefix}_{i}.png")).convert("RGB")))
        k = float(np.clip(target / max(float((a @ np.array([0.2126, 0.7152, 0.0722])).mean()), 1e-4), 0.55, 1.6))
        self.rgb = hp.srgb(a * k).astype(np.float64)
        self.Y = ylum(self.rgb)
        self.mean = self.rgb.reshape(-1, 3).mean(0)
        ty = hp.ROWS.get(aid, hp.courses(col)) * float(val) / 32.0 if kind in ("brick", "tile") else float(val)
        self.ppm = self.rgb.shape[0] / ty          # photo pixels per (game) metre
        self.aid = aid
        self.target = target_of(prefix, i)
        if self.target:                            # an art-directed mean (TARGETS): the photo keeps giving the
            tgt = np.array(hexrgb(self.target), np.float64)   # unit-to-unit variation, at the target's level
            self.Y = self.Y * float(ylum(tgt) / ylum(self.mean))
            self.mean = tgt

    def tone(self, rng, w, h, keep=(0.0, 1.0)):
        """Median luminance of a random w x h texel patch, over the pixels between the `keep` quantiles
        (bricks drop their light mortar, roofs their dark gaps)."""
        H, W = self.Y.shape
        ph, pw = max(2, int(h / PPM * self.ppm)), max(2, int(w / PPM * self.ppm))
        y0, x0 = rng.integers(0, H), rng.integers(0, W)
        p = self.Y.take(np.arange(y0, y0 + ph) % H, 0).take(np.arange(x0, x0 + pw) % W, 1).ravel()
        lo, hi = np.quantile(p, keep[0]), np.quantile(p, keep[1])
        sel = p[(p >= lo) & (p <= hi)]
        return float(np.median(sel if sel.size else p))

    def lowpass(self, w, h, sigma, roll):
        """The photo's luminance resampled (wrapping) onto a w x h texel grid, blurred by sigma texels."""
        Y = np.roll(self.Y, roll, axis=(0, 1))
        H, W = Y.shape
        Yb = ndimage.gaussian_filter(Y, (H / h * 0.6, W / w * 0.6), mode="wrap")
        yy, xx = np.mgrid[0:h, 0:w]
        small = ndimage.map_coordinates(Yb, [(yy + 0.5) * H / h - 0.5, (xx + 0.5) * W / w - 0.5], order=1,
                                        mode="grid-wrap")
        return ndimage.gaussian_filter(small, sigma, mode="wrap") if sigma > 0 else small


def zscores(v):
    v = np.asarray(v, dtype=np.float64)
    mad = np.median(np.abs(v - np.median(v))) * 1.4826
    return (v - np.median(v)) / max(mad, 1e-6)


def slot_of_Y(pal, row, Yv, lo=0, hi=6):
    """Fractional position on a row's primary ramp of a luminance (interpolated between the tones' Y)."""
    ys = [float(ylum(pal.rgb[row, t])) for t in range(lo, hi + 1)]
    return float(np.interp(Yv, ys, np.arange(lo, hi + 1)))


# ---------------------------------------------------------------- tiles

class Tile:
    """An index map (bottom-up: row 0 = z 0 / the eaves course) on one palette row, plus which texels may be
    single (pebbles) and what was counted while drawing it."""

    def __init__(self, name, row, w, h):
        self.name, self.row = name, row
        self.idx = np.zeros((h, w), np.uint8)
        self.single_ok = np.zeros((h, w), bool)
        self.units = 0
        self.specials = 0
        self.info = {}

    def rgb(self, pal, shift=0):
        return pal.colours(self.row, pal.lut(self.row, shift)[self.idx])


def single_texels(idx):
    """Mask of texels that are alone (4-connected, same slot) on the wrapped tile."""
    h, w = idx.shape
    big = np.tile(idx, (3, 3))
    single = np.zeros_like(big, bool)
    for c in np.unique(idx):
        lab, n = ndimage.label(big == c)
        sizes = np.bincount(lab.ravel())
        single |= (lab > 0) & (sizes[lab] == 1)
    return single[h:2 * h, w:2 * w]


def fix_orphans(t):
    """Authoring clean-up: a stray single texel (where two rules overlapped) takes its neighbours' majority."""
    h, w = t.idx.shape
    for _ in range(6):
        s = single_texels(t.idx) & ~t.single_ok
        if not s.any():
            return t
        for y, x in zip(*np.nonzero(s)):
            nb = [int(t.idx[(y + dy) % h, (x + dx) % w]) for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1))]
            vals, cnt = np.unique(nb, return_counts=True)
            t.idx[y, x] = vals[cnt.argmax()]
    return t


def put_unit(t, r0, rows, x0, ln, base, top_up=False, end_down=False, bottom_down=False):
    """One brick / stone / tile face: `rows` texel rows from r0, `ln` columns from x0 (wrapping)."""
    W = t.idx.shape[1]
    xs = np.arange(x0, x0 + ln) % W
    for k in range(rows):
        v = base
        if top_up and k == rows - 1:
            v = base + 1
        if bottom_down and k == 0 and rows >= 3:
            v = base - 1
        t.idx[r0 + k, xs] = int(np.clip(v, 0, 6))
    if end_down:
        t.idx[r0:r0 + rows, xs[-1]] = int(np.clip(base - 1, 0, 6))


def bond_units(W, courses, pattern, offset):
    """(course, x0, face length, kind) for every unit of a bond; pattern = [(face, kind), ...] repeating, each
    face followed by a one-texel perpend."""
    out = []
    for k in range(courses):
        x = offset(k)
        i = 0
        while x < offset(k) + W:
            f, kind = pattern[i % len(pattern)]
            out.append((k, x % W, f, kind))
            x += f + 1
            i += 1
    return out


def brick_tile(pal, row, photo, seed, centre, bed, perp, flemish=False, painted=False, gain=0.8, w=WALL[0],
               h=WALL[1]):
    """Stretcher bond (Flemish H S H S for the dark Victorian brick): courses of 2 face rows + 1 bed joint,
    stretchers 7 + 1 perpend, headers 3 + 1. Each brick's tone = its photo patch on t2..t5; top row one
    lighter on 60%, right end column one darker on 30%; about 5% specials. Clay brick keeps to THREE tones
    round its level (t2..t4 or t3..t5), lit tops and shadowed ends included (the lightest bricks get no lit top,
    the darkest no dark end): with five brick tones a lit wall showed 11 colours on screen, where criterion 3
    asks for 4-9 (F1)."""
    rng = np.random.default_rng(seed)
    t = Tile("", row, w, h)
    courses = h // 3
    if flemish:
        units = bond_units(w, courses, [(3, "H"), (7, "S")], lambda k: 6 * (k % 2))
    else:
        units = bond_units(w, courses, [(7, "S")], lambda k: 4 * (k % 2))
    for k in range(courses):
        t.idx[3 * k, :] = bed
    keep = (0.0, 0.7)
    Ys = [photo.tone(rng, f, 2, keep) if photo else rng.normal() for (_, _, f, _) in units]
    z = zscores(Ys)
    acc = 7
    mid = int(np.clip(np.floor(centre + 0.5), 3, 4))
    lo, hi = (3, 6) if painted else (mid - 1, mid + 1)
    for (k, x0, f, kind), zi in zip(units, z):
        t.idx[3 * k + 1:3 * k + 3, (x0 + f) % w] = perp
        base = int(np.clip(np.round(centre + gain * zi), lo, hi))
        special = rng.random()
        if flemish and kind == "H":                  # Victorian headers: a tone darker, 1 in 7 burnt plum-brown
            if rng.random() < 0.14:                  # (553234, a step under the bricks: 35% near-black
                                                     # mauve dots read loud, C3 fault)
                t.idx[3 * k + 1:3 * k + 3, np.arange(x0, x0 + f) % w] = acc
            else:
                hb = max(base - 1, lo)
                put_unit(t, 3 * k + 1, 2, x0, f, hb, top_up=rng.random() < 0.6 and hb < hi)
            continue
        t.units += 1                                 # (Flemish headers are the pattern, not units to vary)
        if special < 0.055 and not painted:          # specials, SUBTLE (owner brief: "tone down every loud purple
            t.specials += 1                          # or blue special brick"): a dull sooty brick in the accent
            kind_s = rng.integers(3)                 # (a greyer brick near the body tone, no longer purple), a
            if (kind_s == 0 or zi < -2.2) and pal.used[row, acc]:   # tone-darker brick with no lit top, or a
                t.idx[3 * k + 1:3 * k + 3, np.arange(x0, x0 + f) % w] = acc   # spalled face (a darker chip)
                continue
            if kind_s == 1:
                put_unit(t, 3 * k + 1, 2, x0, f, max(base - 1, lo))
                continue
            sb = min(base, hi - 1)                   # (a chip shows on a brick that is not the darkest)
            put_unit(t, 3 * k + 1, 2, x0, f, max(sb, lo + 1), top_up=True)
            c = x0 + int(rng.integers(1, f - 2))
            t.idx[3 * k + 1, np.arange(c, c + 2) % w] = max(sb, lo + 1) - 1
            continue
        put_unit(t, 3 * k + 1, 2, x0, f, base, top_up=rng.random() < 0.6 and base < hi,
                 end_down=rng.random() < 0.3 and base > lo)
        if painted and special < 0.045:              # paint flaked off, the brick showing (2-3 texels)
            t.specials += 1
            n = int(rng.integers(2, 4))
            c = x0 + int(rng.integers(0, f - n + 1))
            t.idx[3 * k + 1 + int(rng.integers(2)), np.arange(c, c + n) % w] = acc
    return fix_orphans(t)


def stone_tile(pal, row, photo, seed, centre, joint, rubble=False, w=WALL[0], h=WALL[1]):
    """Coursed stone: course heights 4-7 texels (incl. the bed joint) summing to the tile height, stones 6-16
    long (6-12 for gritstone rubble), 1-texel joints. Each stone: top row lighter, body at its photo tone,
    bottom row and right column darker; 1 stone in 16 gets a 2 x 1 lichen / weathering fleck. Where the row has
    an accent ramp (Cotswold: a weathered golden-grey), about 1 stone in 7 is drawn in it (its body and a lit
    top), so the honey wall has the grey stones real Cotswold walls show. As with brick, the stones keep to three
    tones round the level, lit tops and dark feet included, so a lit wall stays within criterion 3's 9 colours."""
    rng = np.random.default_rng(seed)
    t = Tile("", row, w, h)
    t.idx[:, :] = joint
    alt = COTSWOLD_ALT and row == 6 and not rubble    # --cotswold-alt: mixed 4 / 7 courses, dark bottom-right edges
    hs = []
    while sum(hs) < h:
        hs.append(int(rng.choice(COTSWOLD_ALT_COURSES[0], p=COTSWOLD_ALT_COURSES[1])) if alt
                  else int(rng.integers(4, 8)))
    while sum(hs) != h:                              # trim to exactly the tile height, all 4-7
        i = int(rng.integers(len(hs)))
        d = sum(hs) - h
        if d > 0 and hs[i] > 4:
            hs[i] -= 1
        elif d < 0 and hs[i] < 7:
            hs[i] += 1
        elif d > 0 and all(v == 4 for v in hs):
            hs.pop()
    r0 = 0
    stones = []
    for ch in hs:
        lmin, lmax = (7, 13) if rubble else (7, 17)
        ls = []
        while sum(ls) < w:
            ls.append(int(rng.integers(lmin, lmax + 1)))
        while sum(ls) != w:
            i = int(rng.integers(len(ls)))
            d = sum(ls) - w
            if d > 0 and ls[i] > lmin:
                ls[i] -= 1
            elif d < 0 and ls[i] < lmax:
                ls[i] += 1
            elif d > 0 and all(v == lmin for v in ls):
                ls.pop()
        x = int(rng.integers(w))
        for ln in ls:
            stones.append((r0, ch, x, ln))
            x += ln
        r0 += ch
    Ys = [photo.tone(rng, ln - 1, ch - 1, (0.0, 0.7)) for (_, ch, _, ln) in stones]
    z = zscores(Ys)
    acc_ramp = pal.ramps[row][-1] if row in ACCENT_RAMPS else None
    mid = int(np.clip(np.floor(centre + 0.5), 3, 4))
    lo, hi = mid - 1, mid + 1
    for (r0, ch, x, ln), zi in zip(stones, z):
        face = ch - 1
        if rubble and face >= 4 and rng.random() < 0.35:
            face -= 1                                # rubble: an irregular top, a wider joint above
        base = int(np.clip(np.round(centre + 0.8 * zi), lo, hi))
        put_unit(t, r0 + 1, face, x, ln - 1, base, top_up=base < hi, end_down=alt or base > lo,
                 bottom_down=alt or base > lo)
        if acc_ramp and not rubble and rng.random() < 0.14:      # a weathered grey stone: its body and a lit
            xs = np.arange(x, x + ln - 1) % w                    # top in the accent's own ramp
            t.idx[r0 + 1:r0 + 1 + face, xs] = acc_ramp[2]
            t.idx[r0 + face, xs] = acc_ramp[3]
            if alt:                                              # (alt: its own dark bottom row and right end)
                t.idx[r0 + 1, xs] = acc_ramp[1]
                t.idx[r0 + 1:r0 + 1 + face, xs[-1]] = acc_ramp[1]
        t.units += 1
        if rng.random() < 1 / 16:                  # (spec: 1 in 12; ~6% keeps it to 'about 5% specials')
            t.specials += 1
            rr = r0 + 1 + int(rng.integers(1, max(2, face - 1)))
            c = x + int(rng.integers(1, max(2, ln - 3)))
            if acc_ramp:
                t.idx[rr, np.arange(c, c + 2) % w] = acc_ramp[3]        # pale lichen
            else:
                t.idx[rr, np.arange(c, c + 2) % w] = min(base + 1, 6)   # a paler weathered patch
    return fix_orphans(t)


def clean_small(idx, base, keep):
    """Morphological open with wrap: any non-base patch that cannot hold a 2 x 2 square goes back to base."""
    out = idx.copy()
    for c in np.unique(idx):
        if c == base:
            continue
        m = idx == c
        pad = np.pad(m, 2, mode="wrap")
        op = ndimage.binary_opening(pad, structure=np.ones((2, 2)))[2:-2, 2:-2]
        out[m & ~op & ~keep] = base
    return out


def half_slot(pal, row, L):
    """A level in HALF tones on a HALF_ROWS row: even L = primary tone t(L/2), odd = the half tone above it."""
    L = int(np.clip(L, 0, 12))
    return L // 2 if L % 2 == 0 else pal.half[row][(L - 1) // 2]


def blob(rng, n):
    """A random 4-connected cluster of n texels (offsets from 0, 0), grown a texel at a time, a little wider
    than tall (render patches and pebbles are flattish)."""
    pts = [(0, 0)]
    steps = ((0, 1), (0, -1), (1, 0), (-1, 0))
    while len(pts) < n:
        y, x = pts[int(rng.integers(len(pts)))]
        dy, dx = steps[int(rng.choice(4, p=(0.3, 0.3, 0.2, 0.2)))]
        if (y + dy, x + dx) not in pts:
            pts.append((y + dy, x + dx))
    return pts


def soft_zones(photo, rng, w, h, share, sigma=2.2, deep=0.0):
    """-1 / 0 / +1 per texel: the photo's broad mottling (low-passed, wrapping) cut at the `share` quantiles,
    each zone opened so nothing narrower than 3 texels is left (soft areas, not dust). `deep` > 0: the
    lightest / darkest `deep` part of each zone goes a second step (+-2), stepped inside it the way a pixel
    artist bands a soft damp or faded patch."""
    roll = (int(rng.integers(photo.Y.shape[0])), int(rng.integers(photo.Y.shape[1])))
    v = zscores(photo.lowpass(w, h, sigma, roll).ravel()).reshape(h, w)

    def opened(m):
        return m & ndimage.binary_opening(np.pad(m, 3, mode="wrap"), structure=np.ones((3, 3)))[3:-3, 3:-3]
    up1 = opened(v >= np.quantile(v, 1.0 - share[0]))
    dn1 = opened(v <= np.quantile(v, share[1]))
    z = up1.astype(np.int16) - dn1.astype(np.int16)
    if deep > 0:
        z += (up1 & opened(v >= np.quantile(v, 1.0 - share[0] * deep))).astype(np.int16)
        z -= (dn1 & opened(v <= np.quantile(v, share[1] * deep))).astype(np.int16)
    return z


def render_tile(pal, row, photo, seed, centre, w=WALL[0], h=WALL[1], crack=False):
    """Render, drawn as a pixel artist draws plaster: SOFT and FLAT, in half-tone steps (HALF_ROWS). Broad soft
    zones half a tone up / down where the photo is lighter / darker (its mottling, not its noise), then authored
    patches of 2-6 texels scattered over it on a jittered grid (not noise, not a regular pattern), each half a
    tone (sometimes a whole tone) off the ground it sits on, two or three crisp patched repairs (the specials)
    and, on one variant, a stepped hairline crack. Five or six tones show. (The first version had three
    whole-tone colours in big blotches: owner brief "render walls have only 3 colours".)"""
    rng = np.random.default_rng(seed)
    t = Tile("", row, w, h)
    Lb = int(np.clip(np.floor(centre * 2 + 0.5), 3, 11))    # the ground, in half tones
    frac = centre * 2 - Lb                                  # -0.5..0.5: tips the zones and patches up / down
    lev = Lb + soft_zones(photo, rng, w, h, (0.2 + 0.15 * frac, 0.2 - 0.15 * frac), deep=0.3)
    for cy in range(0, h, 4):                               # authored patches on a jittered 5 x 4 grid
        for cx in range(0, w, 5):
            if rng.random() > 0.6:
                continue
            n = int(rng.choice([2, 3, 4, 5, 6], p=(0.3, 0.25, 0.2, 0.15, 0.1)))
            y0, x0 = cy + int(rng.integers(4)), cx + int(rng.integers(5))
            d = (1 if rng.random() < 0.5 + 0.35 * frac else -1) * (2 if rng.random() < 0.35 else 1)
            ground = int(lev[y0 % h, x0 % w])
            for dy, dx in blob(rng, n):                 # (never more than a tone from the wall's ground)
                lev[(y0 + dy) % h, (x0 + dx) % w] = int(np.clip(ground + d, Lb - 2, Lb + 2))
    for _ in range(int(rng.integers(2, 4))):                # patched repairs: crisp rectangles half a tone off
        pw, ph = int(rng.integers(5, 10)), int(rng.integers(3, 6))
        y, x = int(rng.integers(h)), int(rng.integers(w))
        lev[np.ix_(np.arange(y, y + ph) % h, np.arange(x, x + pw) % w)] = Lb + (1 if rng.random() < 0.5 else -1)
        t.specials += 1
    if crack:                                               # stepped (4-connected) so it never breaks into dots
        y, x = int(rng.integers(h)), int(rng.integers(w))
        for _ in range(int(rng.integers(14, 22))):
            lev[y % h, x % w] = Lb - 4
            if rng.random() < 0.55:
                y -= 1
            else:
                x += 1 if rng.random() < 0.7 else -1
        t.specials += 1
    lut = np.array([half_slot(pal, row, L) for L in range(13)], np.uint8)
    t.idx = lut[np.clip(lev, 0, 12)]
    return fix_orphans(t)


def pebble_tile(pal, row, photo, seed, centre, w=WALL[0], h=WALL[1]):
    """Pebbledash: pebbles thrown at random (dart throwing, at least 2.6 texels apart, wrapping) into a matrix
    with soft half-tone zones; each pebble 1-4 texels (single, 2 x 1, 1 x 2, an L or 2 x 2), a tone lighter with
    its upper-left texel lighter again, its shadow a tone down just below and to the right (light from the upper
    left). 4% are dark flints (the specials). Pebbles and shadows may be single texels (the spec's exception).
    (The first version put 2-texel dashes on a jittered 3-texel grid: a visible regular pattern.)"""
    rng = np.random.default_rng(seed)
    t = Tile("", row, w, h)
    Lb = int(np.clip(np.floor(centre * 2 + 0.5), 3, 9))
    frac = centre * 2 - Lb
    lev = Lb + soft_zones(photo, rng, w, h, (0.18 + 0.2 * frac, 0.18 - 0.2 * frac), sigma=1.6)
    peb = np.zeros((h, w), np.int16)                       # 0 matrix, 1 pebble, 2 lit, 3 shadow, 4 flint
    blocked = np.zeros((h, w), bool)
    yy, xx = np.mgrid[-3:4, -3:4]
    disk = (yy ** 2 + xx ** 2) <= 2.6 ** 2
    for _ in range(9000):
        y0, x0 = int(rng.integers(h)), int(rng.integers(w))
        if blocked[y0, x0]:
            continue
        blocked[np.ix_(np.arange(y0 - 3, y0 + 4) % h, np.arange(x0 - 3, x0 + 4) % w)] |= disk
        n = int(rng.choice([1, 2, 3, 4], p=(0.35, 0.38, 0.15, 0.12)))
        pts = [((y0 + dy) % h, (x0 + dx) % w) for dy, dx in blob(rng, n)]
        flint = rng.random() < 0.04
        for y, x in pts:
            peb[y, x] = 4 if flint else 1
        if not flint:
            top = max(pts, key=lambda p: (p[0], -p[1]))     # rows run up: the upper-left texel catches the light
            peb[top] = 2
        for y, x in pts:                                    # shadow just below-right where it falls on matrix
            sy, sx = (y - 1) % h, (x + 1) % w
            if peb[sy, sx] == 0:
                peb[sy, sx] = 3
        t.units += 1
        t.specials += flint
    lev = np.where(peb == 1, Lb + 2, lev)
    lev = np.where(peb == 2, Lb + 3, lev)
    lev = np.where(peb == 3, Lb - 2, lev)
    lev = np.where(peb == 4, Lb - 4, lev)
    t.single_ok = peb > 0
    lut = np.array([half_slot(pal, row, L) for L in range(13)], np.uint8)
    t.idx = lut[np.clip(lev, 0, 12)]
    return fix_orphans(t)


# roof drawing styles (roof_tile): joint drop under the body, share of tiles a tone up / down. `edge` (the joint's
# drop in the lit lower-edge row) must equal `joint`: otherwise the joint's texel in that row is a single texel,
# fix_orphans paints it over and the lit edges run on across the tiles (clay read as planks, F1).
ROOF_STYLE = {   # joint = tones under the body (edge = in the lit lower-edge row), share a tone up / down
    "clay": dict(joint=1, edge=1, up=0.16, dn=0.16),    # hand-made clay plain tiles vary the most
    # slate (F2): the light slates rare and only HALF a tone up (`half`: levels in half tones, palette HALF_ROWS;
    # 2% + about half the 4% odd ones, under 5% in all, asserted as light_pc), the lit lower edge half a tone up
    # too (`edge_cap` 1), the darker slates a whole tone down so they share the joints' colour: from the drone
    # the 13% of whole-tone pale slates made a patchwork of pale squares (R1), and this way the tile keeps 4
    # colours over 1% (criterion 3). The dark t0 line under every course stays.
    "slate": dict(joint=1, edge=1, up=0.02, dn=0.07, odd=0.04, half=True, up_lv=1, edge_cap=1),
    "roll": dict(joint=1, edge=1, up=0.08, dn=0.08),    # interlocking concrete with a roll (brown, roof_1)
    "flat": dict(joint=1, edge=1, up=0.08, dn=0.08),    # flat interlocking concrete (grey, roof_3)
    # stone slates, random widths (joints soft: at 2 tones down every slate was outlined like a paving slab).
    # F2, fewer odd tones (the drone showed 16 colours where 8 are wanted): fewer slates off the roof's tone
    # (light ones under 5%, asserted: 2% + a quarter of the odd ones, which mostly weather darker, `odd_up`) and
    # `edge_cap` 2, the lit edge never above one tone over the roof's level (the lighter slates' edges were t5)
    "stone": dict(joint=1, edge=1, up=0.02, dn=0.06, odd=0.04, odd_up=0.25, edge_cap=2),
}


def roof_tile(pal, row, photo, seed, centre, course, width, offset, style, random_w=None, w=ROOF[0], h=ROOF[1]):
    """Roof courses from the eaves up, drawn so they read as TILES (owner brief: slate "a checkerboard", roof_1
    "a strong grid", roof_0 "planks"): every course is offset half a tile from the one below (half bond); in each
    course row 0 is the tile's lower edge, lit (one tone up) on 85% of tiles, the body rows sit at the tile's
    tone, and the top row is t0, the dark line in the shadow of the course above. A 1-texel joint closes each tile
    (`joint` tones under the body) and runs down through the lit edge, so edges never run on across tiles. Most
    tiles sit at ONE tone of the ramp; the photo's darkest / lightest tiles (by rank) go one tone down / up, and
    6% odd tiles are one tone off at most (no other hues). Interlocking "roll" tiles carry a lit roll column
    (no trough). Stone slates take random widths (`random_w`) and 2.5% lichen; clay 2.5% moss."""
    rng = np.random.default_rng(seed)
    st = ROOF_STYLE[style]
    t = Tile("", row, w, h)
    courses = h // course
    tiles = []
    for k in range(courses):
        if random_w:
            ls = []
            while sum(ls) < w:
                ls.append(int(rng.integers(random_w[0], random_w[1] + 1)))
            while sum(ls) != w:
                i = int(rng.integers(len(ls)))
                d = sum(ls) - w
                if d > 0 and ls[i] > random_w[0]:
                    ls[i] -= 1
                elif d < 0 and ls[i] < random_w[1]:
                    ls[i] += 1
                elif d > 0 and all(v == random_w[0] for v in ls):
                    ls.pop()
            x = int(rng.integers(w))
            for ln in ls:
                tiles.append((k, x % w, ln))
                x += ln
        else:
            x0 = offset * (k % 2)
            for j in range(w // width):
                tiles.append((k, (x0 + j * width) % w, width))
    Ys = [photo.tone(rng, ln - 1, course - 2, (0.2, 0.9)) for (_, _, ln) in tiles]
    rank = np.argsort(np.argsort(Ys)) / max(len(Ys) - 1, 1)     # 0 darkest .. 1 lightest photo tile
    b = int(np.clip(np.floor(centre + 0.5), 1, 5))
    frac = centre - b                                         # -0.5..0.5 moves tiles between the tones
    half = st.get("half", False)                              # levels below are in HALF tones (t_i = 2i); only a
    up, dn = np.clip(st["up"] + 0.3 * frac, 0.02, 0.4), np.clip(st["dn"] - 0.3 * frac, 0.02, 0.4)   # HALF_ROWS
    if half or "edge_cap" in st:                              # row draws the odd ones. Slate and stone slates keep
        up, dn = st["up"], st["dn"]                           # their shares (a level between tones must not add
    up_lv, dn_lv = st.get("up_lv", 2), st.get("dn_lv", 2)     # light slates); off-tone = half (1) or whole (2)
    B = 2 * b
    acc_ramps = pal.ramps[row][1:] if row in ACCENT_RAMPS else []
    odd = set(rng.choice(len(tiles), max(1, int(round(st.get("odd", 0.06) * len(tiles)))), replace=False).tolist())
    light = 0
    for i, ((k, x0, ln), rk) in enumerate(zip(tiles, rank)):
        r0 = k * course
        xs = np.arange(x0, x0 + ln) % w
        lv = B + (up_lv if rk >= 1.0 - up else (-dn_lv if rk < dn else 0))
        t.units += 1
        if i in odd:                                         # odd tiles (3-6%): a newer or older one, off-tone
            t.specials += 1
            lv = (B + (up_lv if rng.random() < st.get("odd_up", 0.5) else -dn_lv)) if lv == B else B
        lv = int(np.clip(lv, 2, 10))
        light += lv > B
        body = np.full(ln, lv, np.int16)
        if style == "roll" and ln >= 6:                      # the roll: one lit column up the body (no trough:
            body[2] = lv + 2                                 # roll + trough + joint made a grid of stripes)
        jl = min(lv, B) if half else lv                      # (a half-tone light slate's joint stays on a whole
        body[ln - 1] = max(jl - 2 * st["joint"], 2)          # tone) the joint
        edge = np.clip(np.full(ln, lv, np.int16) + (2 if rng.random() < 0.85 else 0), 0, 12)
        if "edge_cap" in st:                                 # (capped: never above the roof's level + edge_cap
            edge = np.minimum(edge, B + st["edge_cap"])      # half tones; a light slate then shows no lit edge)
        edge[ln - 1] = max(jl - 2 * st["edge"], 2)           # the lower edge, lit on 85%, broken at the joint
        if half:
            lut = np.array([half_slot(pal, row, L) for L in range(13)], np.uint8)
            body, edge = lut[body], lut[edge]
        else:
            body, edge = body // 2, edge // 2
        t.idx[r0:r0 + course - 1, xs] = body
        t.idx[r0, xs] = edge
        t.idx[r0 + course - 1, xs] = 0                       # t0: the shadow under the course above
        if acc_ramps and style in ("clay", "stone") and rng.random() < 0.025:   # moss / lichen, 2 x 1
            rr = r0 + 1 + int(rng.integers(0, max(1, course - 3)))
            c = int(rng.integers(0, max(1, ln - 3)))
            t.idx[rr, xs[c:c + 2]] = 7 if style == "clay" else acc_ramps[0][1]   # stone-slate lichen a tone softer
            t.info["moss"] = t.info.get("moss", 0) + 1
    t.info["light_pc"] = round(100.0 * light / max(t.units, 1), 1)     # tiles above the roof's tone
    return fix_orphans(t)


def soldier_tile(pal, row, photo, seed, bed):
    """Soldier course over a window: bricks on end, columns of 2 face + 1 joint, 7 texels tall."""
    rng = np.random.default_rng(seed)
    t = Tile("", row, 24, 7)
    t.idx[:, :] = bed
    Ys = [photo.tone(rng, 2, 7, (0.0, 0.7)) for _ in range(8)]
    z = zscores(Ys)
    for j, zi in enumerate(z):
        base = int(np.clip(np.round(3.4 + 0.8 * zi), 2, 5))
        t.idx[:, 3 * j:3 * j + 2] = base
        t.idx[6, 3 * j:3 * j + 2] = min(base + 1, 6)       # lit top
        t.idx[0, 3 * j:3 * j + 2] = max(base - 1, 1)       # shadowed foot
        t.units += 1
    return t


def ridge_tile(row):
    """Half-round ridge: lit top row down to a dark lower edge (t6 t5 t4 t3 t2 t1), a joint every 12."""
    t = Tile("", row, 192, 6)
    for r, v in enumerate([1, 2, 3, 4, 5, 6]):          # r = rows up from the lower edge
        t.idx[r, :] = v
    t.idx[:, 11::12] = 0
    return t


# ---------------------------------------------------------------- the finishes

# wall finish -> how it is drawn
WALL_KIND = {0: "brick", 1: "flemish", 2: "brick", 3: "render", 4: "render", 5: "pebble", 6: "stone",
             7: "render", 8: "painted", 9: "rubble"}
# Course heights are the spec's and must stay (the shader's px_course has them for the double eaves course
# and the stone-slate zones). Tile widths are wider than the spec's 6 / 10 / 9 (owner brief, F1: plain tiles
# read as planks, slate and concrete as a checkerboard / grid): at 1.25x life a plain tile (265 mm) is ~10
# texels, a slate (300 mm) 12 and a large interlocking concrete tile (~380 mm) 15; every width divides 180.
ROOF_SPEC = {   # name: (palette row, photo roof index, course, tile width, half-bond offset, style, random widths)
    "roof_0": (10, 0, 5, 9, 4, "clay", None),         # plain clay: 8 x 4 faces, half bond
    "roof_1": (11, 1, 10, 15, 7, "roll", None),       # brown interlocking concrete with a roll, half bond
    "roof_2": (12, 2, 8, 12, 6, "slate", None),       # slate: 11 x 7 faces, half bond
    "roof_3": (13, 3, 10, 15, 7, "flat", None),       # grey flat interlocking concrete, half bond
    "roof_4": (14, 4, 8, None, 0, "stone", (7, 14)),
    "roof_4b": (14, 4, 5, None, 0, "stone", (7, 14)),
    "roof_4c": (14, 4, 4, None, 0, "stone", (7, 14)),
}
# tile hanging on the upper floor, in roof materials 0-3: course 4 (the spec's), small tiles, half bond
HANG_SPEC = {"hang_0": (10, 0, 4, 5, 2, "clay"), "hang_1": (11, 1, 4, 5, 2, "flat"),
             "hang_2": (12, 2, 4, 6, 3, "slate"), "hang_3": (13, 3, 4, 5, 2, "flat")}


def mortar_choice(pal, row, t, extra_ok=True):
    """The bed-joint slot: the secondary slot whose Y / brick median Y is nearest 1.35 (must be 1.25-1.45)."""
    face = np.ones(t.idx.shape, bool)
    face[0::3, :] = False
    sec = pal.ramps[row][1]
    face &= ~np.isin(t.idx, sec)
    med = float(np.median(ylum(t.rgb(pal)[face])))
    ratios = {s: float(ylum(pal.rgb[row, s])) / med for s in sec}
    s = min(ratios, key=lambda k: abs(ratios[k] - 1.35))
    return s, ratios[s], med


def fit_hues(pal, tiles):
    """The spec asks each tile's mean to sit within 10 deg of OKLCH hue of its photo's mean, but some spec
    ramps are further off than that (dark Victorian brick 24 deg mauve of the photo's red-brown, Cotswold
    stone 19 deg orange of its honey). So each wall / roof row's primary ramp is turned toward its photo, the
    angle solved from the tiles' slot counts (the mortar and accents keep their colours)."""
    rows = {}
    for t in tiles:
        if hasattr(t, "photo"):
            rows.setdefault(t.row, []).append(t)
    for row, ts in sorted(rows.items()):
        L2, C2, h2 = lch(ts[0].photo.mean)
        if C2 < 0.02:
            continue
        counts = sum(np.bincount(t.idx.ravel(), minlength=16) for t in ts).astype(np.float64)
        total, keep = 0.0, None
        for _ in range(10):
            m = (counts[:, None] * pal.rgb[row].astype(np.float64)).sum(0) / counts.sum()
            L1, C1, h1 = lch(m)
            d = (h2 - h1 + 180.0) % 360.0 - 180.0
            if keep is None:
                if C1 < 0.02 or abs(d) <= 8.0:       # already inside the rule: leave the spec's ramp alone
                    break
                keep = 7.0 * np.sign(d)              # turn only until 7 deg are left (margin under 10)
            if abs(d - keep) < 0.3:
                break
            total += d - keep
            pal.rotate_to(row, total)


def tile_mean(pal, t):
    return t.rgb(pal).reshape(-1, 3).astype(np.float64).mean(0)


def check_mean(pal, t, photo):
    m = tile_mean(pal, t)
    dY = float(ylum(m) / ylum(photo.mean) - 1.0)
    L1, C1, h1 = lch(m)
    L2, C2, h2 = lch(photo.mean)
    dh = abs((h1 - h2 + 180) % 360 - 180) if min(C1, C2) >= 0.02 else None
    return dY, dh, m


def tuned(build, c_photo, lo, hi, photo, pal, tol=0.06, valid=None, whole=False):
    """Start at the tone the photo gives and move the level (in 1/8 tones) only as far as needed to bring the
    tile's mean within `tol` of the photo's (the spec allows 12%), skipping levels `valid` refuses. whole=True
    (roofs): whole-tone levels are tried first, so most tiles of a roof sit at ONE tone and only the photo's
    lightest / darkest few move (a level between two tones moved up to 40% of the tiles a tone down: the
    stone slates went murky and slate read as a checkerboard, F1)."""
    cands = sorted(np.arange(lo, hi + 1e-6, 0.125),
                   key=lambda c: (abs(c - round(c)) if whole else 0.0, abs(c - c_photo)))
    best = None
    for c in cands:
        t = build(c)
        if valid is not None and not valid(t):
            continue
        dY = check_mean(pal, t, photo)[0]
        if abs(dY) <= tol:
            return t, c
        if best is None or abs(dY) < best[0]:
            best = (abs(dY), t, c)
    return best[1], best[2]


def make_walls(pal):
    tiles = []
    for f in range(10):
        photo = Photo("wall", f)
        kind = WALL_KIND[f]
        names = [f"wall_{f}_v{v}" for v in range(VARIANTS)]
        for v, name in enumerate(names):
            seed = SEED + f * 101 + v * 7
            info = {}
            if kind in ("brick", "flemish"):
                Yb = [photo.tone(np.random.default_rng(seed), 7, 2, (0.0, 0.7)) for _ in range(200)]
                c_photo = slot_of_Y(pal, f, float(np.median(Yb)), 2, 5)
                sec = pal.ramps[f][1]

                def build(c, bed=sec[1]):
                    t0 = brick_tile(pal, f, photo, seed, c, bed, sec[0], flemish=kind == "flemish")
                    s, ratio, med = mortar_choice(pal, f, t0)
                    t1 = brick_tile(pal, f, photo, seed, c, s, sec[0], flemish=kind == "flemish")
                    t1.info.update(bed_slot=int(s), perp_slot=int(sec[0]), mortar_ratio=round(ratio, 3),
                                   brick_median_Y=round(med, 1))
                    return t1
                t, c = tuned(build, c_photo, 2.0, 4.5, photo, pal,
                             valid=lambda t: 1.25 <= t.info["mortar_ratio"] <= 1.45)
                info["tone_photo"], info["tone_used"] = round(c_photo, 2), float(c)
            elif kind == "painted":
                Yb = [photo.tone(np.random.default_rng(seed), 7, 2, (0.0, 0.7)) for _ in range(200)]
                c_photo = slot_of_Y(pal, f, float(np.median(Yb)), 3, 6)
                t, c = tuned(lambda c: brick_tile(pal, f, photo, seed, c, 1, 2, painted=True), c_photo, 3.0, 5.5,
                             photo, pal)
                t.info.update(bed_slot=1, perp_slot=2)
                info["tone_photo"], info["tone_used"] = round(c_photo, 2), float(c)
            elif kind in ("stone", "rubble"):
                Yb = [photo.tone(np.random.default_rng(seed), 10, 4, (0.0, 0.7)) for _ in range(200)]
                c_photo = slot_of_Y(pal, f, float(np.median(Yb)), 2, 5)
                joint = pal.ramps[f][1][1]           # (gritstone's near-black 1f1c1a joints outlined every stone)
                t, c = tuned(lambda c: stone_tile(pal, f, photo, seed, c, joint, rubble=kind == "rubble"),
                             c_photo, 2.0, 4.75, photo, pal)
                t.info.update(joint_slot=int(joint))
                info["tone_photo"], info["tone_used"] = round(c_photo, 2), float(c)
            elif kind == "render":
                c_photo = slot_of_Y(pal, f, float(np.median(photo.Y)), 1, 5)
                t, c = tuned(lambda c: render_tile(pal, f, photo, seed, c, crack=v == 2), c_photo, 1.5, 5.4,
                             photo, pal)
                info["tone_photo"], info["tone_used"] = round(c_photo, 2), float(c)
            else:
                c_photo = slot_of_Y(pal, f, float(np.median(photo.Y)), 2, 5) - 0.5
                t, c = tuned(lambda c: pebble_tile(pal, f, photo, seed, c), c_photo, 2.0, 4.4, photo, pal)
                info["tone_photo"], info["tone_used"] = round(c_photo, 2), float(c)
            t.name = name
            t.info.update(info)
            t.photo = photo
            tiles.append(t)
    return tiles


def make_roofs(pal):
    tiles = []
    for name, (row, pi, course, width, off, style, rw) in ROOF_SPEC.items():
        photo = Photo("roof", pi)
        for v in range(VARIANTS):
            seed = SEED + 5000 + row * 97 + course * 13 + v * 7
            Yb = [photo.tone(np.random.default_rng(seed), 6, course - 2, (0.2, 0.9)) for _ in range(200)]
            c_photo = slot_of_Y(pal, row, float(np.median(Yb)), 1, 5)

            def build(c):
                return roof_tile(pal, row, photo, seed, c, course, width, off, style, rw)
            t, c = tuned(build, c_photo, 1.0, 5.0, photo, pal, whole=True)
            t.name = f"{name}_v{v}"
            t.info.update(tone_photo=round(c_photo, 2), tone_used=float(c), course=course,
                          tile=width if width else list(rw))
            t.photo = photo
            tiles.append(t)
    return tiles


def make_hang(pal):
    tiles = []
    for name, (row, pi, course, width, off, style) in HANG_SPEC.items():
        photo = Photo("roof", pi)
        for v in range(VARIANTS):
            seed = SEED + 9000 + row * 31 + v * 7
            Yb = [photo.tone(np.random.default_rng(seed), 4, 2, (0.2, 0.9)) for _ in range(200)]
            c_photo = slot_of_Y(pal, row, float(np.median(Yb)), 1, 5)
            t, c = tuned(lambda c: roof_tile(pal, row, photo, seed, c, course, width, off, style), c_photo, 1.0,
                         5.0, photo, pal, whole=True)
            t.name = f"{name}_v{v}"
            t.info.update(tone_photo=round(c_photo, 2), tone_used=float(c), course=course, tile=width)
            t.photo = photo
            tiles.append(t)
    return tiles


def make_small(pal, walls):
    out = {"plinth": [], "soldier": [], "ridge": []}
    # plinth_0: engineering brick (row 36) in stretcher bond, the dark brick photo's unit tones
    photo = Photo("wall", 1)
    ramp_m = pal.ramps[36][1]
    t0 = brick_tile(pal, 36, photo, SEED + 77, 2.7, ramp_m[1], ramp_m[0], gain=0.45)   # engineering brick:
    s, ratio, med = mortar_choice(pal, 36, t0)                                        # much of a colour
    t = brick_tile(pal, 36, photo, SEED + 77, 2.7, s, ramp_m[0], gain=0.45)
    t.name = "plinth_0"
    t.info.update(bed_slot=int(s), perp_slot=int(ramp_m[0]), mortar_ratio=round(ratio, 3))
    out["plinth"].append(t)
    # plinth_1: the grey render, two tones darker (spec: row 7 d2)
    g = [w for w in walls if w.name == "wall_7_v0"][0]
    t = Tile("plinth_1", 7, *WALL)
    t.idx = pal.lut(7, -2)[g.idx]
    out["plinth"].append(t)
    for f in (0, 1, 2):
        wt = [w for w in walls if w.name == f"wall_{f}_v0"][0]
        t = soldier_tile(pal, f, Photo("wall", f), SEED + 300 + f, wt.info["bed_slot"])
        t.name = f"soldier_{f}"
        out["soldier"].append(t)
    for r in range(5):
        t = ridge_tile(10 + r)
        t.name = f"ridge_{r}"
        out["ridge"].append(t)
    return out


# ---------------------------------------------------------------- parts.png (palette indices)

DIGITS = ["111101101101111", "010110010010111", "111001111100111", "111001111001111", "101101111001001",
          "111100111001111", "111100111101111", "111001001010010", "111101111101111", "111101111001111"]


def make_parts():
    """Small parts as palette slots (the shader picks the row: curtain colour, nets, brass, glass, trim)."""
    a = np.zeros((64, 128), np.int16) - 1               # -1 = empty
    cells, rows = {}, {}

    def put(name, x, y, arr, row):
        arr = np.asarray(arr)
        a[y:y + arr.shape[0], x:x + arr.shape[1]] = arr
        cells[name] = [x, y, int(arr.shape[1]), int(arr.shape[0])]
        rows[name] = row
    folds = [[1, 2, 3, 4, 3, 2], [2, 3, 4, 2, 1, 2], [3, 4, 3, 2, 2, 1], [2, 4, 4, 3, 2, 1]]
    for k, f in enumerate(folds):                       # curtain folds, 6 x 16, a gentle drape lower down
        strip = np.tile(np.array(f), (16, 1))
        strip[10:, :] = np.roll(np.array(f), 1 if k % 2 else -1)
        put(f"curtain_{k}", 8 * k, 0, strip, "curtain 18-21")
    net = np.full((8, 12), 2)
    net[:, 0::3] = 1
    net[3, 1:3] = 3
    net[3, 7:9] = 3
    put("net", 32, 0, net, 22)
    put("blind", 48, 0, np.array([[4] * 8, [3] * 8, [3] * 8, [1] * 8]), 22)
    put("reeded", 60, 0, np.tile(np.array([4, 3, 2, 1]), (8, 1)), 17)
    put("rib", 68, 0, np.array([[4] * 8, [3] * 8, [3] * 8, [1] * 8]), "15 or door")
    put("letter", 80, 0, np.array([[4] * 5, [1] * 5]), 31)
    for d, g in enumerate(DIGITS):
        m = np.array([int(ch) for ch in g]).reshape(5, 3)
        put(f"digit_{d}", 4 * d, 20, np.where(m == 1, 4, -1), "31 (brass t4) or 15")
    img = np.zeros((64, 128, 4), np.uint8)
    img[..., 0] = np.where(a >= 0, a * 16 + 8, 0)
    img[..., 3] = np.where(a >= 0, 255, 0)
    return Image.fromarray(img, "RGBA"), a, cells, rows


# ---------------------------------------------------------------- checks

def orphans(t):
    """Single texels (4-connected, same slot, on the wrapped tile) that are not allowed to be single."""
    return int((single_texels(t.idx) & ~t.single_ok).sum())


def seam_ok(t, pal, wrap_v=True):
    """The wrap edge looks like the inside: share of rows (columns) whose texel pair differs across the seam,
    against the pair at half the tile (the same phase of every bond here), with a little slack."""
    a = t.idx
    h, w = a.shape
    res = []
    for ax, n in ((1, w), (0, h)):
        if ax == 0 and not wrap_v:
            continue
        e = np.take(a, n - 1, ax) != np.take(a, 0, ax)
        m = np.take(a, n // 2 - 1, ax) != np.take(a, n // 2, ax)
        allp = (a != np.roll(a, -1, ax)).mean()
        res.append(e.mean() <= max(m.mean(), allp) * 1.6 + 0.2)
    return all(res)


def stats(t, pal, kind):
    rgb = t.rgb(pal)
    flat = rgb.reshape(-1, 3)
    cols, counts = np.unique(flat, axis=0, return_counts=True)
    s = {"colours": int(len(cols)), "colours_over_1pc": int((counts / flat.shape[0] > 0.01).sum()),
         "orphans": orphans(t), "seamless": bool(seam_ok(t, pal, kind != "soldier")), "units": t.units, "specials": t.specials,
         "special_pc": round(100.0 * t.specials / max(t.units, 1), 1) if t.units else None,
         "mean": [round(float(v), 1) for v in flat.astype(np.float64).mean(0)],
         "mean_Y": round(float(ylum(flat.astype(np.float64).mean(0))), 1)}
    if hasattr(t, "photo"):
        dY, dh, _ = check_mean(pal, t, t.photo)
        s.update(photo=t.photo.aid, photo_Y=round(float(ylum(t.photo.mean)), 1), dY_pc=round(100 * dY, 1),
                 dHue_deg=None if dh is None else round(dh, 1))
    s.update(t.info)
    return s


def rules(name, s, kind):
    """The asserted rules: (rule, passed, note)."""
    out = [("palette", True, "by construction + reload"), ("orphans", s["orphans"] == 0, str(s["orphans"])),
           ("seamless", s["seamless"], "")]
    if "dY_pc" in s:
        out.append(("mean Y +-12%", abs(s["dY_pc"]) <= 12.0, f"{s['dY_pc']:+.1f}%"))
        if s["dHue_deg"] is not None:
            out.append(("mean hue 10 deg", s["dHue_deg"] <= 10.0, f"{s['dHue_deg']:.1f}"))
    if "mortar_ratio" in s and name.startswith("wall"):
        out.append(("mortar 1.25-1.45", 1.25 <= s["mortar_ratio"] <= 1.45, f"{s['mortar_ratio']:.2f}"))
    if kind in ("wall", "roof", "hang") and s["special_pc"] is not None and s["units"] > 50:
        lo, hi = (3.0, 9.0)
        out.append(("specials ~5-6%", lo <= s["special_pc"] <= hi, f"{s['special_pc']}%"))
    if name.startswith(("roof_2", "hang_2", "roof_4")):      # slate and stone slates (F2): light slates <= 5%
        out.append(("light slates <= 5%", s["light_pc"] <= 5.0, f"{s['light_pc']}%"))
    return out


# ---------------------------------------------------------------- writing

def save_tile(t, pal, out):
    """Base PNG (upright), idx/ (upright slots) and shift/ (5 layers, sampling order: row 0 = texel row 0)."""
    Image.fromarray(np.flipud(t.rgb(pal)).astype(np.uint8), "RGB").save(os.path.join(out, t.name + ".png"))
    Image.fromarray(np.flipud(t.idx).astype(np.uint8), "L").save(os.path.join(out, "idx", t.name + ".png"))
    strip = np.concatenate([t.rgb(pal, s) for s in SHIFTS], axis=0).astype(np.uint8)
    Image.fromarray(strip, "RGB").save(os.path.join(out, "shift", t.name + ".png"))


def snap_png(path, pal, row):
    """--from-png: a (hand-edited) base PNG back to palette slots of its row (nearest in OKLab)."""
    a = np.asarray(Image.open(path).convert("RGB")).astype(np.float64)
    slots = [s for s in range(16) if pal.used[row, s]]
    lab = oklab(a)
    ref = oklab(pal.rgb[row, slots].astype(np.float64))
    d = ((lab[..., None, :] - ref[None, None]) ** 2).sum(-1)
    return np.flipud(np.array(slots, np.uint8)[d.argmin(-1)])


def verify_files(out, groups, pal):
    """Reload every written PNG: sizes and palette membership of every texel in every shift layer."""
    bad = []
    for arr, (tiles, size) in groups.items():
        for t in tiles:
            base = np.asarray(Image.open(os.path.join(out, t.name + ".png")).convert("RGB"))
            strip = np.asarray(Image.open(os.path.join(out, "shift", t.name + ".png")).convert("RGB"))
            if base.shape[:2] != (size[1], size[0]) or strip.shape[:2] != (5 * size[1], size[0]):
                bad.append(f"{t.name}: size {base.shape} / {strip.shape}")
            allowed = {tuple(c) for c in pal.rgb[t.row][pal.used[t.row]]}
            got = {tuple(c) for c in np.unique(strip.reshape(-1, 3), axis=0)}
            if not got <= allowed:
                bad.append(f"{t.name}: {len(got - allowed)} colours not in palette row {t.row}")
    return bad


def sheet(path, groups, pal, parts_idx, cells):
    """Every tile at 1x (top) and an 8x window (below); full 8x copies go to <sheet>_8x/."""
    full = os.path.splitext(path)[0] + "_8x"
    os.makedirs(full, exist_ok=True)
    blocks = []
    for arr, (tiles, size) in groups.items():
        cols = 3 if arr in ("walls", "roofs", "hang") else (3 if arr in ("soldier", "plinth") else 5)
        win = (min(size[0], 72), min(size[1], 36))
        cw, chh = max(win[0] * 8, size[0]) + 16, size[1] + win[1] * 8 + 34
        rows = (len(tiles) + cols - 1) // cols
        im = Image.new("RGB", (cw * cols, chh * rows + 22), (24, 24, 30))
        d = ImageDraw.Draw(im)
        d.text((6, 4), f"{arr}: {size[0]} x {size[1]} texels ({size[0] / PPM:g} x {size[1] / PPM:g} m)", fill=(240, 220, 120))
        for k, t in enumerate(tiles):
            x, y = (k % cols) * cw + 8, (k // cols) * chh + 22
            up = Image.fromarray(np.flipud(t.rgb(pal)).astype(np.uint8))
            im.paste(up, (x, y + 12))
            d.text((x + size[0] + 6 if size[0] < 300 else x, y), t.name, fill=(220, 220, 220))
            crop = up.crop((0, size[1] - win[1], win[0], size[1])).resize((win[0] * 8, win[1] * 8), Image.NEAREST)
            im.paste(crop, (x, y + 14 + size[1]))
            up.resize((size[0] * 8, size[1] * 8), Image.NEAREST).save(os.path.join(full, t.name + ".png"))
        blocks.append(im)
    # parts at 8x in the colours of a sample row each, and the palettes at 12x
    pi = np.zeros((64, 128, 3), np.uint8) + 40
    rowpick = {"curtain": 19, "net": 22, "blind": 22, "reeded": 17, "rib": 15, "letter": 31, "digit": 31}
    for name, (x, y, w, h) in cells.items():
        r = rowpick[name.split("_")[0]]
        sub = parts_idx[y:y + h, x:x + w]
        pi[y:y + h, x:x + w] = np.where(sub[..., None] >= 0, pal.rgb[r][np.clip(sub, 0, 15)], 40)
    pim = Image.fromarray(pi).resize((128 * 8, 64 * 8), Image.NEAREST)
    pal_im = pal.image().convert("RGB").resize((16 * 12, 40 * 12), Image.NEAREST)
    last = Image.new("RGB", (128 * 8 + 16 * 12 + 300, max(64 * 8, 40 * 12) + 30), (24, 24, 30))
    d = ImageDraw.Draw(last)
    d.text((6, 4), "parts.png (8x, sample rows) and palettes.png (12x, rows 0-39)", fill=(240, 220, 120))
    last.paste(pim, (8, 24))
    last.paste(pal_im, (128 * 8 + 24, 24))
    for r in range(40):
        d.text((128 * 8 + 24 + 16 * 12 + 6, 24 + r * 12), f"{r} {pal.names.get(r, 'spare')}", fill=(200, 200, 200))
    blocks.append(last)
    W = max(b.width for b in blocks)
    out = Image.new("RGB", (W, sum(b.height for b in blocks)), (24, 24, 30))
    y = 0
    for b in blocks:
        out.paste(b, (0, y))
        y += b.height
    out.save(path)
    return out.size


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", help="write the review sheet here (every tile at 1x and 8x)")
    ap.add_argument("--from-png", action="store_true", help="re-read hand-edited base PNGs and rebuild the rest")
    ap.add_argument("--force", action="store_true", help="overwrite an existing house_kit_px folder")
    ap.add_argument("--out", default=OUT)
    ap.add_argument("--cotswold-alt", action="store_true",
                    help="the owner's A/B Cotswold stone (wall_6) instead of the installed one; needs a scratch --out")
    a = ap.parse_args()
    out = a.out
    if a.cotswold_alt:
        if os.path.normcase(os.path.abspath(out)) == os.path.normcase(os.path.abspath(OUT)):
            sys.exit("--cotswold-alt is an A/B set for the owner: write it to a scratch folder with --out")
        global COTSWOLD_ALT
        COTSWOLD_ALT = True
    if os.path.exists(os.path.join(out, "kit_px.json")) and not (a.force or a.from_png):
        sys.exit(f"{out} already has tiles: use --force to overwrite (or --from-png to rebuild from edited PNGs)")
    os.makedirs(os.path.join(out, "idx"), exist_ok=True)
    os.makedirs(os.path.join(out, "shift"), exist_ok=True)
    pal = Palettes()
    walls, roofs, hang = make_walls(pal), make_roofs(pal), make_hang(pal)
    fit_hues(pal, walls + roofs + hang)
    if pal.hue_fit:                                   # draw again on the turned ramps (tone levels re-tuned)
        print("hue fitted rows:", pal.hue_fit)
        walls, roofs, hang = make_walls(pal), make_roofs(pal), make_hang(pal)
    small = make_small(pal, walls)
    groups = {"walls": (walls, WALL), "roofs": (roofs, ROOF), "hang": (hang, ROOF),
              "plinth": (small["plinth"], WALL), "soldier": (small["soldier"], (24, 7)),
              "ridge": (small["ridge"], (192, 6))}
    if a.from_png:                                    # the PNGs on disk win over what was just drawn
        for arr, (tiles, size) in groups.items():
            for t in tiles:
                p = os.path.join(out, t.name + ".png")
                if os.path.exists(p):
                    t.idx = snap_png(p, pal, t.row)
                    t.single_ok[:] = True             # hand edits may place single texels on purpose
    for arr, (tiles, size) in groups.items():
        for t in tiles:
            save_tile(t, pal, out)
    pal.image().save(os.path.join(out, "palettes.png"))
    parts_img, parts_idx, cells, part_rows = make_parts()
    parts_img.save(os.path.join(out, "parts.png"))

    report, failed = {}, []
    kinds = {"walls": "wall", "roofs": "roof", "hang": "hang", "plinth": "plinth", "soldier": "soldier",
             "ridge": "ridge"}
    print(f"{'tile':12s} {'col':>3s} {'>1%':>3s} {'orph':>4s} {'spec%':>5s} {'meanY':>6s} {'photoY':>6s} {'dY%':>6s} "
          f"{'dHue':>5s} {'mortar':>6s} {'tone':>9s}  rules")
    for arr, (tiles, size) in groups.items():
        for t in tiles:
            s = stats(t, pal, kinds[arr])
            rs = rules(t.name, s, kinds[arr])
            s["rules"] = {r: ok for r, ok, _ in rs}
            report[t.name] = s
            bad = [f"{r} {note}" for r, ok, note in rs if not ok]
            failed += [f"{t.name}: {b}" for b in bad]
            tone = f"{s.get('tone_photo', '')}->{s.get('tone_used', '')}" if "tone_used" in s else ""
            print(f"{t.name:12s} {s['colours']:3d} {s['colours_over_1pc']:3d} {s['orphans']:4d} "
                  f"{s['special_pc'] if s['special_pc'] is not None else '':>5} {s['mean_Y']:6.1f} "
                  f"{s.get('photo_Y', ''):>6} {s.get('dY_pc', ''):>6} "
                  f"{'' if s.get('dHue_deg') is None else s['dHue_deg']:>5} {s.get('mortar_ratio', ''):>6} {tone:>9s}  "
                  + ("ok" if not bad else "FAIL " + "; ".join(bad)))
    bad_files = verify_files(out, groups, pal)
    failed += bad_files

    def arr_json(arr, tiles, size, variants):
        base = []
        for t in tiles:
            b = t.name.rsplit("_v", 1)[0] if variants > 1 else t.name
            if b not in base:
                base.append(b)
        return {"size": list(size), "metres": [size[0] / PPM, size[1] / PPM], "variants": variants,
                "tiles": base, "palette_row": {b: int([t for t in tiles if t.name.startswith(b)][0].row) for b in base},
                "files": [t.name + ".png" for t in tiles], "layers": len(tiles) * len(SHIFTS)}
    meta = {
        "ppm": PPM,
        "made_by": "tools/make_house_pixel_art.py",
        "orientation": ("Base PNGs and idx/ are UPRIGHT as seen on the wall or roof: the bottom image row is texel "
                        "row 0 (z = 0 at the wall foot; course 0 at the eaves). shift/<tile>.png holds the five "
                        "shift layers stacked top to bottom in the order of 'shifts', each layer in SAMPLING ORDER: "
                        "image row 0 = texel row 0, so v = rows_up / height. Columns run left to right as seen "
                        "from outside in every file."),
        "shifts": list(SHIFTS),
        "layer_formula": "layer = (tile_index * variants + variant) * 5 + (shift + 3); tile_index = position in "
                         "'tiles'; arrays without variants have variants = 1",
        "arrays": {"walls": arr_json("walls", walls, WALL, VARIANTS), "roofs": arr_json("roofs", roofs, ROOF, VARIANTS),
                   "hang": arr_json("hang", hang, ROOF, VARIANTS),
                   "plinth": arr_json("plinth", small["plinth"], WALL, 1),
                   "soldier": arr_json("soldier", small["soldier"], (24, 7), 1),
                   "ridge": arr_json("ridge", small["ridge"], (192, 6), 1)},
        "use": {
            "walls": "wall finish f -> tile 'wall_f'; ACCENT (stacks) on render finishes 3/4/5/7 -> wall_0",
            "roofs": "roof finish r -> 'roof_r'; stone slates: bottom 40% roof_4, next 35% roof_4b, rest roof_4c "
                     "(whole courses: 8 / 5 / 4 rows); Cotswold rule: wall 6 or 9 with roof 2 draws roof_4",
            "hang": "secondary finish 8-11 -> hang_0..3",
            "plinth": "plinth_0 under brick / stone, plinth_1 under render (wall 3/4/5/7)",
            "soldier": "soldier_f for brick finishes 0/1/2 (soldier_0 for any other finish); 24 wide, 7 tall",
            "ridge": "ridge_r for roof finish r (ridge_4 for stone slates); v runs across the capping",
        },
        "courses": {"brick": "3 rows (bed joint at row 3k, face 3k+1..3k+2), stretcher 7+1, half bond 4; Flemish "
                             "(wall_1) header 3+1 + stretcher 7+1, alternate courses offset 6",
                    "stone": "courses 4-7 rows summing to 96, 1-row bed joint at the bottom of each course",
                    "roofs": {k: {"course": v[2], "tile": v[3] if v[3] else list(v[6]), "offset": v[4],
                                  "style": v[5]} for k, v in ROOF_SPEC.items()},
                    "hang": {k: {"course": v[2], "tile": v[3], "offset": v[4], "style": v[5]}
                             for k, v in HANG_SPEC.items()}},
        "palettes": {"file": "palettes.png", "size": [16, 40],
                     "slots": "0-6 primary ramp t0..t6, 7 accent, 8-15 secondary (mortar / joints / extra accents); "
                              "alpha 0 = unused", "rows": {str(r): n for r, n in pal.names.items()},
                     "row_index": {"walls": list(range(10)), "roofs": list(range(10, 15)), "trim_white": 15,
                                   "trim_dark": 16, "glass": 17, "curtains": [18, 19, 20, 21], "nets_blinds": 22,
                                   "doors": list(range(23, 31)), "brass_chrome": 31, "pot_terracotta": 32,
                                   "pot_buff": 33, "stone_dressings": 34, "steps": 35, "plinth": 36,
                                   "night_interior": 37, "spare": [38, 39]},
                     "ramps": {str(r): v for r, v in pal.ramps.items()},
                     "hue_fit_deg": {str(r): v for r, v in pal.hue_fit.items()},
                     "note": "Shifting = moving a texel along the sub-ramp that holds its slot (dark -> light), "
                             "clamped. Doors 23-30 = the kit's DOOR_COLOURS 0-7 (27 white = trim white). Brass "
                             "slots 0-4, chrome 8-11 in row 31."},
        "mortar": {f"wall_{f}": {"bed_slot": report[f"wall_{f}_v0"].get("bed_slot"),
                                 "perp_slot": report[f"wall_{f}_v0"].get("perp_slot"),
                                 "ratio": report[f"wall_{f}_v0"].get("mortar_ratio")} for f in (0, 1, 2, 8)},
        "parts": {"file": "parts.png", "size": [128, 64],
                  "encoding": "R = slot * 16 + 8 (slot = int(R * 255) >> 4), A = 255 where drawn; the shader "
                              "picks the palette row", "orientation": "cells upright (cell row 0 = top)",
                  "cells": cells, "rows": part_rows},
        "stats": report,
    }
    json.dump(meta, open(os.path.join(out, "kit_px.json"), "w"), indent=1)
    if a.check:
        size = sheet(a.check, groups, pal, parts_idx, cells)
        print(f"sheet {a.check} {size[0]} x {size[1]}")
    n = sum(len(v[0]) for v in groups.values())
    print(f"{n} tiles, {sum(len(v[0]) * 5 for v in groups.values())} shift layers -> {out}")
    if failed:
        print("RULES FAILED:\n  " + "\n  ".join(failed))
        sys.exit(1)
    print("all asserted rules pass")


if __name__ == "__main__":
    main()
