"""Veloscape British village / suburban pub generator (Blender 4.5, headless).

Owner, 2 Dec 2026: "I want to add a church and graveyard model and a pub model ... Pub could be village
or sub urban." Made the same way as village_church.py (boxes and prisms in bmesh, small procedural
pixel textures packed into the GLB), real size in metres.

A two-storey pub with a gable roof and a chimney stack at each gable, sash windows, a fascia board
with the pub's name in gold letters, a gabled canopy over the door, four hanging baskets on iron
brackets, gooseneck lamps, a pub sign on a post with a gallows arm (a painted picture on both faces),
a flagged forecourt with tubs of flowers and a picnic bench, a single-storey back kitchen with a lean-to
roof, a yard with beer kegs, and a beer garden at the side: lawn, a low hedge with a gap, a
close-boarded fence at the back, picnic benches and two parasols.

Three finishes (generic traditional names, no real pub's name or logo):
  stone    honey Cotswold stone, stone-slate roof, dark green paint      "THE ROYAL OAK" (an oak)
  render   white render, black plinth and sills, slate roof, black paint  "THE CROWN"     (a crown)
  brick    red brick, stone sills and lintels, clay tile roof, blue paint "THE BELL INN"  (a bell)

Run:
    tools\\blender\\blender.exe --background --factory-startup --python tools\\blender\\village_pub.py -- --out assets\\models\\house_pub [--looks stone,render,brick]

Writes <out>/pub_<look>/pub_<look>.glb and house.json (kind "pub": builder houses.py places it on its own
plot, like a house model). No lod/far.glb: under 4000 triangles, so the game uses the model itself far
away too (models.gd HOUSE_CFG far 4000), and the far version keeps every material.

Model frame (glTF / game): real metres, x across (centred), y up, the front edge (the forecourt's edge on the
pavement) on z = 0 and everything behind it in -z. In Blender: +Y is away from the road.
  forecourt     y 0 - 3      flags, two tubs, a picnic bench, the sign post at the left end
  main building y 3 - 11.4   x -11.6 .. 2.4 (14 m), eaves 6.0 m, ridge 9.3 m
  back kitchen  y 11.4 - 15.6, x -10.4 .. -2.0, lean-to; a yard behind the rest with kegs
  beer garden   x 3.0 .. 11.8, y 0.4 .. 17.6: lawn, hedge (gap at x 4.0 - 5.2), fence at the back
"""
import json
import math
import os
import random
import sys

import bpy
import bmesh
import numpy as np
from mathutils import Matrix, Vector

W, D = 24.0, 18.0                  # the plot (card width / depth)
BX0, BX1, BY0, BY1 = -11.6, 2.4, 3.0, 11.4
EAVES = 6.0
PITCH = 38.0
RIDGE = EAVES + (BY1 - BY0) / 2 * math.tan(math.radians(PITCH))
SKIRT = -0.45                      # walls and ground pieces reach below the ground (uneven plots)
DOOR_X = -4.6

FINISHES = {
    "stone": dict(wall="stone", roof="stone_slate", name="THE ROYAL OAK", emblem="oak", paint=(0.13, 0.27, 0.17),
                  field=(0.80, 0.74, 0.52), trim=(0.93, 0.92, 0.86), sill="stonetrim", head="stonetrim", plinth=False),
    "render": dict(wall="render", roof="slate", name="THE CROWN", emblem="crown", paint=(0.07, 0.07, 0.07),
                   field=(0.62, 0.10, 0.10), trim=(0.94, 0.94, 0.92), sill="dark", head=None, plinth=True),
    "brick": dict(wall="brick", roof="clay", name="THE BELL INN", emblem="bell", paint=(0.08, 0.14, 0.33),
                  field=(0.10, 0.18, 0.40), trim=(0.94, 0.93, 0.88), sill="stonetrim", head="stonetrim", plinth=False),
}

# --------------------------------------------------------------------------------------------- textures
# Each picture is an (h, w, 3) array, row 0 at the TOP; values are sRGB.


def _lin(c):
    return tuple(float(v) ** 2.2 for v in c)


def _img(name, arr):
    h, w = arr.shape[:2]
    img = bpy.data.images.new(name, width=w, height=h, alpha=False)
    rgba = np.ones((h, w, 4), np.float32)
    rgba[:, :, :3] = np.clip(arr[::-1], 0.0, 1.0)
    img.pixels.foreach_set(rgba.ravel())
    img.pack()
    return img


def _up(arr, k):
    return np.repeat(np.repeat(arr, k, axis=0), k, axis=1)


def tex_stone(rng, n=128):
    """Coursed honey limestone: courses of 5-9 px, blocks 9-22 px, pale mortar."""
    base = np.array([0.80, 0.69, 0.50])
    a = np.zeros((n, n, 3))
    y = 0
    while y < n:
        h = int(rng.integers(5, 10))
        y1 = min(n, y + h)
        x = -int(rng.integers(0, 20))
        while x < n:
            w = int(rng.integers(9, 23))
            x0, x1 = max(0, x), min(n, x + w)
            if x1 > x0:
                a[y:y1, x0:x1] = base * rng.uniform(0.84, 1.10) + rng.uniform(-0.03, 0.03, 3)
                a[y:y1, x0:x0 + 1] = base * 1.12
            x += w
        a[y:y + 1, :] = base * 1.13
        y = y1
    a += rng.uniform(-0.025, 0.025, (n, n, 3))
    return a


def tex_render(rng, n=128):
    base = np.array([0.93, 0.92, 0.88])
    blot = _up(rng.uniform(0.965, 1.02, (n // 4, n // 4, 1)), 4)
    return base * blot + rng.uniform(-0.012, 0.012, (n, n, 3))


def tex_brick(rng, n=128):
    """Red brick, stretcher bond: 4 px courses (3 brick + 1 mortar), 12 px bricks."""
    mortar = np.array([0.72, 0.69, 0.63])
    a = np.zeros((n, n, 3))
    a[:] = mortar
    for r in range(n // 4):
        off = 6 if r % 2 else 0
        for c in range(-1, n // 12 + 2):
            x0, x1 = c * 12 + off, c * 12 + off + 11
            x0c, x1c = max(0, x0), min(n, x1)
            if x1c <= x0c:
                continue
            tone = rng.uniform(0.80, 1.12)
            col = np.array([0.62, 0.27, 0.18]) * tone + rng.uniform(-0.03, 0.03, 3)
            if rng.random() < 0.08:
                col = np.array([0.40, 0.22, 0.18]) * tone          # the odd dark (over-burnt) brick
            a[r * 4:r * 4 + 3, x0c:x1c] = col
    a += rng.uniform(-0.02, 0.02, (n, n, 3))
    return a


def tex_slate(rng, n=128):
    base = np.array([0.30, 0.33, 0.38])
    a = np.zeros((n, n, 3))
    for r in range(n // 8):
        off = 6 if r % 2 else 0
        for c in range(-1, n // 12 + 2):
            x0, x1 = max(0, c * 12 + off), min(n, c * 12 + off + 12)
            if x1 > x0:
                a[r * 8:r * 8 + 8, x0:x1] = base * rng.uniform(0.80, 1.18)
                a[r * 8:r * 8 + 8, x0:x0 + 1] *= 0.7
        a[r * 8 + 7:r * 8 + 8, :] *= 0.62
    a += rng.uniform(-0.02, 0.02, (n, n, 3))
    return a


def tex_clay(rng, n=128):
    """Plain clay tiles: 6 px rows with a dark shadow line, 8 px tiles."""
    a = np.zeros((n, n, 3))
    for r in range(n // 6 + 1):
        off = 4 if r % 2 else 0
        for c in range(-1, n // 8 + 2):
            x0, x1 = max(0, c * 8 + off), min(n, c * 8 + off + 8)
            if x1 > x0:
                col = np.array([0.66, 0.33, 0.21]) * rng.uniform(0.80, 1.12) + rng.uniform(-0.03, 0.03, 3)
                a[r * 6:r * 6 + 6, x0:x1] = col
                a[r * 6:r * 6 + 6, x0:x0 + 1] *= 0.78
        a[min(n - 1, r * 6 + 5):min(n, r * 6 + 6), :] *= 0.55
    a += rng.uniform(-0.02, 0.02, (n, n, 3))
    return a


def tex_stone_slate(rng, n=128):
    """Stone slates: grey-brown, courses getting smaller up the roof (a texture repeat = 2.4 m)."""
    a = np.zeros((n, n, 3))
    y = 0
    hs = [12, 11, 10, 10, 9, 9, 8, 8, 8, 7, 7, 7, 6, 6, 6, 6]
    for h in hs:
        if y >= n:
            break
        y1 = min(n, y + h)
        x = -int(rng.integers(0, 12))
        while x < n:
            w = int(rng.integers(8, 16))
            x0, x1 = max(0, x), min(n, x + w)
            if x1 > x0:
                a[y:y1, x0:x1] = np.array([0.50, 0.46, 0.40]) * rng.uniform(0.75, 1.15) + rng.uniform(-0.03, 0.03, 3)
                a[y:y1, x0:x0 + 1] *= 0.7
            x += w
        a[y1 - 1:y1, :] *= 0.55
        y = y1
    if y < n:
        a[y:] = a[:n - y]
    # a few patches of moss / lichen
    m = _up(rng.random((n // 4, n // 4, 1)) < 0.06, 4)
    a = np.where(m, a * np.array([0.85, 1.05, 0.7]), a)
    a += rng.uniform(-0.02, 0.02, (n, n, 3))
    return a


def tex_stonetrim(rng, n=64):
    base = np.array([0.82, 0.79, 0.70])
    return base * _up(rng.uniform(0.94, 1.04, (n // 4, n // 4, 1)), 4) + rng.uniform(-0.015, 0.015, (n, n, 3))


def tex_wood(rng, n=64):
    base = np.array([0.50, 0.36, 0.22])
    a = np.zeros((n, n, 3))
    for p in range(8):
        a[:, p * 8:(p + 1) * 8] = base * rng.uniform(0.84, 1.12)
        a[:, p * 8:p * 8 + 1] *= 0.6
    a *= 1.0 + 0.05 * np.sin(np.arange(n)[:, None, None] * 0.7 + rng.uniform(0, 6, (1, n, 1)))
    return a + rng.uniform(-0.02, 0.02, (n, n, 3))


def tex_grass(rng, n=128):
    base = np.array([0.36, 0.52, 0.22])
    a = base * _up(rng.uniform(0.82, 1.16, (n // 4, n // 4, 1)), 4)
    a += rng.uniform(-0.02, 0.02, (n, n, 3))
    # mown stripes
    a[:, :n // 2] *= 1.05
    return a


def tex_paving(rng, n=128):
    """York stone flags: rows of 16-28 px, random lengths, dark joints."""
    a = np.zeros((n, n, 3))
    y = 0
    while y < n:
        h = int(rng.integers(16, 29))
        y1 = min(n, y + h)
        x = -int(rng.integers(0, 24))
        while x < n:
            w = int(rng.integers(18, 40))
            x0, x1 = max(0, x), min(n, x + w)
            if x1 > x0:
                a[y:y1, x0:x1] = np.array([0.62, 0.58, 0.50]) * rng.uniform(0.85, 1.10) + rng.uniform(-0.03, 0.03, 3)
                a[y:y1, x0:x0 + 1] = 0.33
            x += w
        a[y:y + 1, :] = 0.33
        y = y1
    return a + rng.uniform(-0.02, 0.02, (n, n, 3))


def tex_leaves(rng, n=64):
    base = np.array([0.20, 0.38, 0.14])
    a = base * _up(rng.uniform(0.7, 1.25, (n // 2, n // 2, 1)), 2)
    dark = _up(rng.random((n // 4, n // 4, 1)) < 0.25, 4)
    return np.where(dark, a * 0.72, a) + rng.uniform(-0.02, 0.02, (n, n, 3))


def tex_flowers(rng, n=64):
    """Hanging-basket and tub planting: leaves with petunia / geranium / lobelia dots."""
    a = np.array([0.24, 0.45, 0.16]) * _up(rng.uniform(0.75, 1.2, (n // 2, n // 2, 1)), 2)
    cols = np.array([[0.90, 0.18, 0.25], [0.95, 0.45, 0.70], [0.55, 0.30, 0.80], [0.95, 0.95, 0.92],
                     [0.98, 0.80, 0.20], [0.30, 0.40, 0.90]])
    for _ in range(int(n * n / 14)):
        x, y = int(rng.integers(0, n - 1)), int(rng.integers(0, n - 1))
        a[y:y + 2, x:x + 2] = cols[int(rng.integers(len(cols)))] * rng.uniform(0.85, 1.05)
    return a


# 5 x 7 capitals for the fascia
FONT = {
    "A": [" ### ", "#   #", "#   #", "#####", "#   #", "#   #", "#   #"],
    "B": ["#### ", "#   #", "#   #", "#### ", "#   #", "#   #", "#### "],
    "C": [" ### ", "#   #", "#    ", "#    ", "#    ", "#   #", " ### "],
    "E": ["#####", "#    ", "#    ", "#### ", "#    ", "#    ", "#####"],
    "H": ["#   #", "#   #", "#   #", "#####", "#   #", "#   #", "#   #"],
    "I": [" ### ", "  #  ", "  #  ", "  #  ", "  #  ", "  #  ", " ### "],
    "K": ["#   #", "#  # ", "# #  ", "##   ", "# #  ", "#  # ", "#   #"],
    "L": ["#    ", "#    ", "#    ", "#    ", "#    ", "#    ", "#####"],
    "N": ["#   #", "##  #", "# # #", "#  ##", "#   #", "#   #", "#   #"],
    "O": [" ### ", "#   #", "#   #", "#   #", "#   #", "#   #", " ### "],
    "R": ["#### ", "#   #", "#   #", "#### ", "# #  ", "#  # ", "#   #"],
    "T": ["#####", "  #  ", "  #  ", "  #  ", "  #  ", "  #  ", "  #  "],
    "W": ["#   #", "#   #", "#   #", "# # #", "# # #", "## ##", "#   #"],
    "Y": ["#   #", "#   #", " # # ", "  #  ", "  #  ", "  #  ", "  #  "],
    " ": ["   ", "   ", "   ", "   ", "   ", "   ", "   "],
}


def tex_fascia(text, board, gold=(0.88, 0.70, 0.28)):
    """160 x 10 art (a 10.0 x 0.6 m board: square pixels), upscaled 4x so filtering stays crisp."""
    a = np.zeros((10, 160, 3))
    a[:] = board
    a[0, :] = a[-1, :] = np.array(gold) * 0.8           # gold lining top and bottom
    cols = []
    for ch in text:
        g = FONT[ch]
        cols.append(g)
    total = sum(len(g[0]) + 1 for g in cols) - 1
    x = (160 - total) // 2
    for g in cols:
        for r, row in enumerate(g):
            for c, px in enumerate(row):
                if px == "#":
                    a[1 + r, x + c] = gold
        x += len(g[0]) + 1
    return _up(a, 4)


def tex_sign(emblem, field, gold=(0.86, 0.68, 0.26)):
    """The pub sign's painted picture: 32 x 40 art in a gold frame, upscaled 4x."""
    w, h = 32, 40
    a = np.zeros((h, w, 3))
    a[:] = field
    yy, xx = np.mgrid[0:h, 0:w].astype(float)
    if emblem == "oak":
        # sky to meadow, a broad oak
        a[:] = (0.62, 0.78, 0.92)
        a[28:] = (0.36, 0.56, 0.22)
        trunk = (np.abs(xx - 15.5) < 1.6 + (yy - 22) * 0.12) & (yy > 18) & (yy < 31)
        a[trunk] = (0.36, 0.24, 0.14)
        for cx, cy, r, c in ((10, 13, 6.5, (0.16, 0.38, 0.12)), (21, 13, 6.5, (0.16, 0.38, 0.12)),
                             (15.5, 9, 7.5, (0.20, 0.44, 0.14)), (15.5, 16, 6, (0.18, 0.40, 0.13)),
                             (12, 9, 3, (0.30, 0.55, 0.20)), (19, 8, 2.5, (0.30, 0.55, 0.20))):
            a[(xx - cx) ** 2 + (yy - cy) ** 2 < r * r] = c
    elif emblem == "crown":
        gd = np.array(gold)
        band = (yy > 23) & (yy < 29) & (xx > 6) & (xx < 26)
        body = (yy > 15) & (yy <= 23) & (xx > 7) & (xx < 25)
        a[body] = gd * 0.9
        for px in (8.5, 16, 23.5):
            tri = (yy > 9) & (yy <= 16) & (np.abs(xx - px) < (yy - 9) * 0.55)
            a[tri] = gd
            a[(xx - px) ** 2 + (yy - 8.5) ** 2 < 2.2] = gd * 1.05
        a[(yy > 15) & (yy < 23) & (np.abs(xx - 16) < 0.8)] = gd * 0.7
        a[band] = gd * 0.75
        for jx, jc in ((10, (0.15, 0.35, 0.80)), (16, (0.85, 0.12, 0.12)), (22, (0.15, 0.55, 0.25))):
            a[(xx - jx) ** 2 + (yy - 26) ** 2 < 2.0] = jc
        a[(xx - 16) ** 2 + (yy - 5.5) ** 2 < 2.0] = gd
        a[(yy > 4) & (yy < 7.5) & (np.abs(xx - 16) < 0.6)] = gd
    elif emblem == "bell":
        gd = np.array(gold)
        prof = 4.0 + 1.2 * np.clip((yy - 9) / 4.0, 0, 1) + np.clip((yy - 20) / 6.0, 0, 1) ** 2 * 5.5
        bell = (yy > 8) & (yy < 28) & (np.abs(xx - 15.5) < prof)
        a[bell] = gd
        a[bell & (xx > 15.5 + prof * 0.35)] = gd * 0.72          # shade on one side
        a[bell & (xx < 15.5 - prof * 0.6)] = gd * 1.08
        a[(yy >= 26) & (yy < 28) & (np.abs(xx - 15.5) < prof + 0.5)] = gd * 0.8   # lip
        a[(xx - 15.5) ** 2 + (yy - 30) ** 2 < 4.5] = gd * 0.85                     # clapper
        a[((xx - 15.5) ** 2 + (yy - 6.5) ** 2 < 6.5) & ((xx - 15.5) ** 2 + (yy - 6.5) ** 2 > 2.0)] = gd * 0.9  # loop
    # gold frame, dark outline
    a[:2, :] = a[-2:, :] = gold
    a[:, :2] = a[:, -2:] = gold
    a[0, :] = a[-1, :] = a[:, 0] = a[:, -1] = (0.15, 0.10, 0.05)
    return _up(a, 4)


PALETTE = ["trim", "glass", "paint", "iron", "pot", "canvas", "canvas2", "steel", "lamp", "plinth", "gold", "bin"]


def tex_palette(fin):
    cols = {"trim": fin["trim"], "glass": (0.17, 0.21, 0.26), "paint": fin["paint"], "iron": (0.07, 0.07, 0.08),
            "pot": (0.64, 0.34, 0.22), "canvas": (0.92, 0.88, 0.74), "canvas2": (0.20, 0.44, 0.30),
            "steel": (0.66, 0.68, 0.70), "lamp": (1.0, 0.90, 0.62), "plinth": (0.11, 0.11, 0.11),
            "gold": (0.86, 0.68, 0.26), "bin": (0.16, 0.24, 0.18)}
    a = np.zeros((64, 64, 3))
    for k, name in enumerate(PALETTE):
        r, c = divmod(k, 4)
        a[r * 16:(r + 1) * 16, c * 16:(c + 1) * 16] = cols[name]
    return a


def palette_uv(name):
    k = PALETTE.index(name)
    r, c = divmod(k, 4)
    return ((c + 0.5) / 4.0, 1.0 - (r + 0.5) / 4.0)


# --------------------------------------------------------------------------------------------- geometry
MATS = ["wall", "roof", "stonetrim", "wood", "grass", "paving", "leaves", "flowers", "fascia", "sign", "paint"]
M = {k: i for i, k in enumerate(MATS)}
# metres per texture repeat for the box-mapped materials
REPEAT = {"wall": 2.4, "roof": 2.4, "stonetrim": 1.2, "wood": 1.6, "grass": 3.2, "paving": 3.0, "leaves": 1.6,
          "flowers": 0.9}


class Build:
    def __init__(self):
        self.bm = bmesh.new()
        self.uvl = self.bm.loops.layers.uv.verify()
        self.fixed = set()             # faces whose UVs are set already (signs, palette colours)
        self.colour = {}               # face -> palette entry

    # closed solids ------------------------------------------------------------
    def _solid(self, mat, verts, faces, colour=None):
        vs = [self.bm.verts.new(p) for p in verts]
        out = []
        for f in faces:
            try:
                face = self.bm.faces.new([vs[i] for i in f])
            except ValueError:
                continue
            face.material_index = M[mat]
            if colour is not None:
                self.colour[face] = colour
            out.append(face)
        return out

    def hexa(self, mat, pts, colour=None):
        """8 points: bottom 0-3 then top 4-7, both counter-clockwise seen from above."""
        return self._solid(mat, pts, [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)],
                           colour)

    def box(self, mat, x0, x1, y0, y1, z0, z1, colour=None):
        x0, x1 = min(x0, x1), max(x0, x1)
        y0, y1 = min(y0, y1), max(y0, y1)
        return self.hexa(mat, [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
                               (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)], colour)

    def box_r(self, mat, cx, cy, z0, sx, sy, sz, ang=0.0, colour=None, pivot=None, tilt=0.0):
        """A box sx x sy x sz centred at (cx, cy), base z0, turned `ang` about z (round `pivot` if
        given, else its centre); `tilt` leans it about its own x axis (rad)."""
        c, s = math.cos(ang), math.sin(ang)
        px, py = pivot if pivot is not None else (cx, cy)
        pts = []
        for zz in (z0, z0 + sz):
            for dx, dy in ((-sx / 2, -sy / 2), (sx / 2, -sy / 2), (sx / 2, sy / 2), (-sx / 2, sy / 2)):
                dz = zz - z0
                ly, lz = dy * math.cos(tilt) - dz * math.sin(tilt), dy * math.sin(tilt) + dz * math.cos(tilt)
                x, y = cx + dx - px, cy + ly - py
                pts.append((px + x * c - y * s, py + x * s + y * c, z0 + lz))
        return self.hexa(mat, pts, colour)

    def prism(self, mat, cx, cy, z0, z1, r, n=8, r_top=None, colour=None):
        rt = r if r_top is None else r_top
        pts = [(cx + r * math.cos(2 * math.pi * k / n), cy + r * math.sin(2 * math.pi * k / n), z0) for k in range(n)]
        pts += [(cx + rt * math.cos(2 * math.pi * k / n), cy + rt * math.sin(2 * math.pi * k / n), z1) for k in range(n)]
        faces = [tuple(range(n - 1, -1, -1)), tuple(range(n, 2 * n))]
        faces += [(k, (k + 1) % n, n + (k + 1) % n, n + k) for k in range(n)]
        return self._solid(mat, pts, faces, colour)

    def gable_x(self, mat, x0, x1, y0, y1, z0, rise):
        """Triangular prism along x (a gable end's wall triangle), ridge over the middle of y0..y1."""
        ym = (y0 + y1) / 2
        pts = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, ym, z0 + rise), (x1, ym, z0 + rise)]
        return self._solid(mat, pts, [(0, 3, 2, 1), (0, 1, 5, 4), (2, 3, 4, 5), (3, 0, 4), (1, 2, 5)])

    def gable_y(self, mat, x0, x1, y0, y1, z0, rise, colour=None):
        xm = (x0 + x1) / 2
        pts = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (xm, y0, z0 + rise), (xm, y1, z0 + rise)]
        return self._solid(mat, pts, [(0, 3, 2, 1), (1, 2, 5, 4), (3, 0, 4, 5), (0, 1, 4), (2, 3, 5)], colour)

    def slab(self, mat, a, b, c, d, t=0.14, colour=None):
        """A thin plate whose top is the quad a-b-c-d (counter-clockwise from above), t thick downwards."""
        top = [Vector(p) for p in (a, b, c, d)]
        bot = [p - Vector((0, 0, t)) for p in top]
        return self.hexa(mat, [tuple(p) for p in bot + top], colour)

    def blob(self, mat, cx, cy, cz, r, rz=None, colour=None):
        res = bmesh.ops.create_uvsphere(self.bm, u_segments=6, v_segments=4, radius=1.0)
        for v in res["verts"]:
            v.co = Vector((cx + v.co.x * r, cy + v.co.y * r, cz + v.co.z * (rz or r)))
        fs = {f for v in res["verts"] for f in v.link_faces}
        for f in fs:
            f.material_index = M[mat]
            if colour is not None:
                self.colour[f] = colour
        return list(fs)

    # explicit-UV picture quads (not closed: kept out of the normal fix) -------------
    def picture(self, mat, p0, p1, p2, p3, uv=((0, 0), (1, 0), (1, 1), (0, 1))):
        """p0 bottom-left, p1 bottom-right, p2 top-right, p3 top-left seen from the front."""
        vs = [self.bm.verts.new(p) for p in (p0, p1, p2, p3)]
        f = self.bm.faces.new(vs)
        f.material_index = M[mat]
        for lp, t in zip(f.loops, uv):
            lp[self.uvl].uv = t
        self.fixed.add(f)
        return f

    def finish(self):
        bm = self.bm
        bmesh.ops.recalc_face_normals(bm, faces=[f for f in bm.faces if f not in self.fixed])
        for f in bm.faces:
            if f in self.fixed:
                continue
            if f in self.colour:
                uv = palette_uv(self.colour[f])
                for lp in f.loops:
                    lp[self.uvl].uv = uv
                continue
            k = 1.0 / REPEAT.get(MATS[f.material_index], 2.0)
            n = f.normal
            ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
            for lp in f.loops:
                c = lp.vert.co
                if az >= ax and az >= ay:
                    lp[self.uvl].uv = (c.x * k, c.y * k)
                elif ax >= ay:
                    lp[self.uvl].uv = (c.y * k, c.z * k)
                else:
                    lp[self.uvl].uv = (c.x * k, c.z * k)


# walls: (axis of the wall plane, its coordinate, outward sign)
FRONT = ("y", BY0, -1.0)
BACK = ("y", BY1, 1.0)
LEFT = ("x", BX0, -1.0)
RIGHT = ("x", BX1, 1.0)


def wbox(b, wall, mat, u0, u1, z0, z1, d0, d1, colour=None):
    """A box on a wall: u along it (world x on front / back, world y on the ends), z up, d out from it."""
    ax, pc, out = wall
    a, c = pc + out * d0, pc + out * d1
    if ax == "y":
        return b.box(mat, u0, u1, a, c, z0, z1, colour)
    return b.box(mat, a, c, u0, u1, z0, z1, colour)


def window(b, fin, wall, u, z0, w, h, bars=True):
    sill = fin["sill"]
    wbox(b, wall, "paint", u - w / 2, u + w / 2, z0, z0 + h, -0.03, 0.05, colour="trim")
    fw = 0.075
    wbox(b, wall, "paint", u - w / 2 + fw, u + w / 2 - fw, z0 + fw, z0 + h - fw, 0.05, 0.062, colour="glass")
    if bars:
        wbox(b, wall, "paint", u - 0.025, u + 0.025, z0 + fw, z0 + h - fw, 0.062, 0.078, colour="trim")
        wbox(b, wall, "paint", u - w / 2 + fw, u + w / 2 - fw, z0 + h / 2 - 0.03, z0 + h / 2 + 0.03, 0.062, 0.08,
             colour="trim")
    if sill == "dark":
        wbox(b, wall, "paint", u - w / 2 - 0.07, u + w / 2 + 0.07, z0 - 0.1, z0, -0.03, 0.12, colour="plinth")
    else:
        wbox(b, wall, "stonetrim", u - w / 2 - 0.08, u + w / 2 + 0.08, z0 - 0.11, z0, -0.03, 0.12)
    if fin["head"]:
        wbox(b, wall, "stonetrim", u - w / 2 - 0.1, u + w / 2 + 0.1, z0 + h, z0 + h + 0.2, -0.03, 0.06)


def door(b, fin, wall, u, w=1.0, h=2.15, canopy=False):
    wbox(b, wall, "paint", u - w / 2 - 0.12, u + w / 2 + 0.12, 0.0, h + 0.62, -0.03, 0.06, colour="trim")
    wbox(b, wall, "paint", u - w / 2, u + w / 2, 0.08, h, 0.06, 0.08, colour="paint")              # door leaf
    wbox(b, wall, "paint", u - w / 2, u + w / 2, h + 0.1, h + 0.5, 0.06, 0.075, colour="glass")    # fanlight
    wbox(b, wall, "paint", u - 0.06, u + 0.06, 1.0, 1.06, 0.08, 0.11, colour="gold")               # handle plate
    wbox(b, wall, "stonetrim", u - w / 2 - 0.25, u + w / 2 + 0.25, SKIRT, 0.12, 0.0, 0.42)        # step
    if canopy:
        # a flat lead-topped hood on two brackets (a gabled one would hide the fascia's lettering)
        z = h + 0.68
        wbox(b, wall, "paint", u - w / 2 - 0.25, u - w / 2 - 0.13, z - 0.4, z, 0.0, 0.7, colour="trim")   # brackets
        wbox(b, wall, "paint", u + w / 2 + 0.13, u + w / 2 + 0.25, z - 0.4, z, 0.0, 0.7, colour="trim")
        wbox(b, wall, "paint", u - w / 2 - 0.4, u + w / 2 + 0.4, z, z + 0.1, 0.0, 0.85, colour="trim")
        wbox(b, wall, "paint", u - w / 2 - 0.42, u + w / 2 + 0.42, z + 0.1, z + 0.16, 0.0, 0.88, colour="iron")


def bench(b, cx, cy, ang):
    """Picnic bench, 1.8 m long along its x: table 0.75 m, seats 0.45 m either side."""
    p = (cx, cy)
    b.box_r("wood", cx, cy, 0.70, 1.8, 0.72, 0.06, ang, pivot=p)
    for sy in (-0.62, 0.62):
        b.box_r("wood", cx, cy + sy, 0.42, 1.8, 0.27, 0.05, ang, pivot=p)
    for sx in (-0.68, 0.68):
        for sy, tl in ((-0.62, -0.5), (0.62, 0.5)):        # A-frame legs: feet out wide, tops under the table
            b.box_r("wood", cx + sx, cy + sy, 0.0, 0.08, 0.09, 0.84, ang, pivot=p, tilt=tl)
        b.box_r("wood", cx + sx, cy, 0.36, 0.08, 1.5, 0.06, ang, pivot=p)


def parasol(b, cx, cy, colour):
    b.prism("paint", cx, cy, 0.0, 2.35, 0.03, 6, colour="steel")
    b.prism("paint", cx, cy, 1.95, 2.45, 1.35, 8, r_top=0.06, colour=colour)


def basket(b, wall, u):
    ax, pc, out = wall
    wbox(b, wall, "paint", u - 0.025, u + 0.025, 2.85, 2.9, 0.0, 0.62, colour="iron")       # bracket
    wbox(b, wall, "paint", u - 0.02, u + 0.02, 2.6, 2.88, 0.03, 0.06, colour="iron")        # its stay
    wbox(b, wall, "paint", u - 0.012, u + 0.012, 2.45, 2.86, 0.52, 0.55, colour="iron")     # chain
    d = pc + out * 0.54
    x, y = (u, d) if ax == "y" else (d, u)
    b.blob("flowers", x, y, 2.3, 0.36, 0.3)
    b.blob("flowers", x, y, 2.08, 0.26, 0.2)          # trailing planting under it


def lamp(b, wall, u, z):
    wbox(b, wall, "paint", u - 0.02, u + 0.02, z - 0.02, z + 0.02, 0.0, 0.42, colour="iron")
    wbox(b, wall, "paint", u - 0.09, u + 0.09, z - 0.16, z - 0.02, 0.32, 0.5, colour="iron")
    wbox(b, wall, "paint", u - 0.07, u + 0.07, z - 0.19, z - 0.16, 0.34, 0.48, colour="lamp")


def chimney(b, x, y, z0, z1, sx=0.9, sy=0.7):
    b.box("wall", x - sx / 2, x + sx / 2, y - sy / 2, y + sy / 2, z0, z1)
    b.box("stonetrim", x - sx / 2 - 0.06, x + sx / 2 + 0.06, y - sy / 2 - 0.06, y + sy / 2 + 0.06, z1, z1 + 0.12)
    for k in (-1, 1):
        b.prism("paint", x + k * sx * 0.22, y, z1 + 0.12, z1 + 0.55, 0.12, 6, r_top=0.1, colour="pot")


def build_pub(look):
    fin = FINISHES[look]
    rng = np.random.default_rng({"stone": 11, "render": 12, "brick": 13}[look])
    b = Build()
    # -- ground: forecourt flags, beer garden lawn, back yard -------------------------------------------
    b.box("paving", -12.0, 2.95, 0.0, BY0 + 0.05, SKIRT, 0.08)
    b.box("paving", -12.0, 2.95, BY1 - 0.05, D - 0.2, SKIRT, 0.06)
    b.box("paving", BX0 - 0.4, BX0, BY0, BY1, SKIRT, 0.06)
    b.box("paving", BX1, 2.95, BY0, BY1, SKIRT, 0.06)
    b.box("grass", 2.95, 11.9, 0.0, D - 0.2, SKIRT, 0.05)
    b.box("paving", 4.0, 5.2, 0.0, 2.2, 0.05, 0.075)                     # path in through the hedge gap
    b.box("paving", 2.95, 4.6, 2.2, 6.8, 0.05, 0.075)                    # ... round to the side door
    # -- main building ------------------------------------------------------------------------------
    b.box("wall", BX0, BX1, BY0, BY1, SKIRT, EAVES)
    if fin["plinth"]:
        b.box("paint", BX0 - 0.03, BX1 + 0.03, BY0 - 0.03, BY1 + 0.03, SKIRT, 0.45, colour="plinth")
    b.gable_x("wall", BX0, BX1, BY0, BY1, EAVES, RIDGE - EAVES)
    oh, og = 0.38, 0.3
    ym = (BY0 + BY1) / 2
    dz = oh * math.tan(math.radians(PITCH))
    for y_e, sgn in ((BY0 - oh, 1), (BY1 + oh, -1)):
        a = (BX0 - og, y_e, EAVES - dz + 0.14)
        bb = (BX1 + og, y_e, EAVES - dz + 0.14)
        c = (BX1 + og, ym, RIDGE + 0.14)
        d = (BX0 - og, ym, RIDGE + 0.14)
        b.slab("roof", *((a, bb, c, d) if sgn > 0 else (bb, a, d, c)))
    b.box("roof", BX0 - og, BX1 + og, ym - 0.14, ym + 0.14, RIDGE + 0.05, RIDGE + 0.24)           # ridge tiles
    for x_g in (BX0 - og + 0.02, BX1 + og - 0.06):                                                    # barge boards
        for y_e, sgn in ((BY0 - oh, 1), (BY1 + oh, -1)):
            b.hexa("paint", [(x_g, y_e, EAVES - dz - 0.12), (x_g + 0.04, y_e, EAVES - dz - 0.12),
                             (x_g + 0.04, ym, RIDGE - 0.12), (x_g, ym, RIDGE - 0.12),
                             (x_g, y_e, EAVES - dz + 0.06), (x_g + 0.04, y_e, EAVES - dz + 0.06),
                             (x_g + 0.04, ym, RIDGE + 0.06), (x_g, ym, RIDGE + 0.06)], colour="trim")
    b.box("paint", BX0 - og, BX1 + og, BY0 - oh, BY0 - oh + 0.12, EAVES - dz - 0.1, EAVES - dz + 0.02, colour="iron")   # gutters
    b.box("paint", BX0 - og, BX1 + og, BY1 + oh - 0.12, BY1 + oh, EAVES - dz - 0.1, EAVES - dz + 0.02, colour="iron")
    b.box("paint", BX1 - 0.25, BX1 - 0.15, BY0 - 0.12, BY0 - 0.02, 0.0, EAVES - dz, colour="iron")                    # down pipe
    chimney(b, BX0 + 0.55, ym, RIDGE - 1.0, RIDGE + 1.15)
    chimney(b, BX1 - 0.55, ym, RIDGE - 1.0, RIDGE + 1.15)
    # front: ground floor windows, door with canopy, fascia, baskets, lamps, first floor windows
    for u in (-9.6, -7.0, -2.2, 0.4):
        window(b, fin, FRONT, u, 0.75, 1.6, 1.5)
    door(b, fin, FRONT, DOOR_X, canopy=True)
    for u in (-9.6, -7.0, DOOR_X, -2.2, 0.4):
        window(b, fin, FRONT, u, 3.95, 1.15, 1.3)
    fx0, fx1, fz0, fz1 = -10.9, 1.7, 2.98, 3.58
    wbox(b, FRONT, "paint", fx0 - 0.06, fx1 + 0.06, fz0 - 0.06, fz1 + 0.06, -0.02, 0.09, colour="paint")
    y = BY0 - 0.095
    b.picture("fascia", (fx0, y, fz0), (fx1, y, fz0), (fx1, y, fz1), (fx0, y, fz1))
    for u in (-8.3, -5.85, -3.35, -0.9):
        basket(b, FRONT, u)
    for u in (-8.3, -0.9):
        lamp(b, FRONT, u, 3.95)
    # garden end (+x): side door to the garden, windows
    door(b, fin, RIGHT, 5.6, w=0.9, h=2.05)
    window(b, fin, RIGHT, 8.6, 0.85, 1.3, 1.3)
    window(b, fin, RIGHT, 7.2, 3.95, 1.0, 1.2)
    basket(b, RIGHT, 4.6)
    # far end (-x) and the back
    window(b, fin, LEFT, 7.2, 3.95, 0.9, 1.1)
    for u in (-8.0, -4.6, -0.6):
        window(b, fin, BACK, u, 3.95, 1.1, 1.2)
    window(b, fin, BACK, 0.4, 0.9, 1.2, 1.2)
    # -- back kitchen (lean-to) ---------------------------------------------------------------------
    kx0, kx1, ky0, ky1, kh = -10.4, -2.0, BY1, BY1 + 4.2, 3.2
    b.box("wall", kx0, kx1, ky0, ky1, SKIRT, kh)
    b.hexa("wall", [(kx0, ky0, kh), (kx1, ky0, kh), (kx1, ky1, kh), (kx0, ky1, kh),
                    (kx0, ky0, kh + 1.1), (kx1, ky0, kh + 1.1), (kx1, ky1, kh + 0.05), (kx0, ky1, kh + 0.05)])
    b.slab("roof", (kx0 - 0.25, ky1 + 0.35, kh - 0.05), (kx1 + 0.25, ky1 + 0.35, kh - 0.05),
           (kx1 + 0.25, ky0, kh + 1.25), (kx0 - 0.25, ky0, kh + 1.25), t=0.12)
    KB = ("y", ky1, 1.0)
    door(b, fin, KB, -8.6, w=0.9, h=2.0)
    window(b, fin, KB, -5.2, 1.0, 1.1, 0.9, bars=False)
    KR = ("x", kx1, 1.0)
    window(b, fin, KR, ky0 + 2.1, 1.0, 0.9, 0.9, bars=False)
    for k in range(3):                                                    # kegs by the back door
        b.prism("paint", -7.0 + k * 0.62, ky1 + 0.6, 0.05, 0.62, 0.27, 8, colour="steel")
    b.box("paint", -1.7, -0.5, BY1 + 0.6, BY1 + 1.4, 0.05, 1.25, colour="bin")   # big bin
    # -- forecourt: tubs either side of the door, a bench, the sign ---------------------------------------
    for u in (DOOR_X - 1.0, DOOR_X + 1.0):
        b.prism("wood", u, BY0 - 0.55, 0.05, 0.5, 0.36, 8, r_top=0.4)
        b.blob("flowers", u, BY0 - 0.55, 0.58, 0.36, 0.28)
    bench(b, -0.9, 1.35, 0.0)
    sx, sy = -11.25, 2.2                                                # sign post with a gallows arm
    b.box("wood", sx - 0.1, sx + 0.1, sy - 0.1, sy + 0.1, SKIRT, 4.3)
    b.box("wood", sx - 0.07, sx + 0.07, sy - 1.55, sy + 0.1, 3.95, 4.12)
    b.hexa("wood", [(sx - 0.04, sy - 0.05, 3.2), (sx + 0.04, sy - 0.05, 3.2), (sx + 0.04, sy, 3.2), (sx - 0.04, sy, 3.2),
                    (sx - 0.04, sy - 0.78, 3.97), (sx + 0.04, sy - 0.78, 3.97), (sx + 0.04, sy - 0.73, 3.97),
                    (sx - 0.04, sy - 0.73, 3.97)])
    by0, by1, bz0, bz1 = sy - 1.45, sy - 0.45, 2.55, 3.75
    b.box("paint", sx - 0.04, sx + 0.04, by0 - 0.05, by1 + 0.05, bz0 - 0.05, bz1 + 0.05, colour="paint")
    for yy in (by0 + 0.1, by1 - 0.1):
        b.box("paint", sx - 0.01, sx + 0.01, yy - 0.01, yy + 0.01, bz1 + 0.05, 3.95, colour="iron")
    xe = sx + 0.045
    b.picture("sign", (xe, by0, bz0), (xe, by1, bz0), (xe, by1, bz1), (xe, by0, bz1))           # faces +x
    xe = sx - 0.045
    b.picture("sign", (xe, by1, bz0), (xe, by0, bz0), (xe, by0, bz1), (xe, by1, bz1))           # faces -x
    # -- beer garden --------------------------------------------------------------------------------
    b.box("leaves", 5.2, 11.9, 0.35, 1.05, SKIRT, 1.0)              # front hedge (gap 4.0 - 5.2 for the path)
    b.box("leaves", 2.95, 4.0, 0.35, 1.05, SKIRT, 1.0)
    b.box("leaves", 11.2, 11.9, 1.05, D - 0.6, SKIRT, 1.1)          # far side
    b.box("wood", 2.95, 11.9, D - 0.6, D - 0.5, SKIRT, 1.7)          # close-boarded fence at the back
    for xx in np.arange(2.95, 11.95, 1.8):
        b.box("wood", xx - 0.05, xx + 0.05, D - 0.68, D - 0.5, SKIRT, 1.78)
    b.box("wood", -12.0, 2.95, D - 0.6, D - 0.5, SKIRT, 1.7)         # ... and behind the yard
    spots = [(6.6, 3.6, 0.0), (9.4, 4.0, 0.08), (7.0, 8.4, -0.05), (9.6, 9.6, 0.1), (7.6, 13.6, 0.0)]
    for k, (cx, cy, a) in enumerate(spots):
        bench(b, cx, cy, a + float(rng.uniform(-0.06, 0.06)))
    parasol(b, 6.6, 3.6, "canvas")
    parasol(b, 9.6, 9.6, "canvas2")
    b.finish()
    return b


def to_object(b, look):
    fin = FINISHES[look]
    rng = np.random.default_rng(77)
    imgs = {
        "wall": {"stone": tex_stone, "render": tex_render, "brick": tex_brick}[fin["wall"]](rng),
        "roof": {"slate": tex_slate, "clay": tex_clay, "stone_slate": tex_stone_slate}[fin["roof"]](rng),
        "stonetrim": tex_stonetrim(rng), "wood": tex_wood(rng), "grass": tex_grass(rng), "paving": tex_paving(rng),
        "leaves": tex_leaves(rng), "flowers": tex_flowers(rng),
        "fascia": tex_fascia(fin["name"], fin["paint"]), "sign": tex_sign(fin["emblem"], fin["field"]),
        "paint": tex_palette(fin),
    }
    name = "pub_" + look
    mesh = bpy.data.meshes.new(name)
    b.bm.normal_update()
    b.bm.to_mesh(mesh)
    b.bm.free()
    obj = bpy.data.objects.new(name, mesh)
    for k in MATS:
        mat = bpy.data.materials.new("%s_%s" % (name, k))
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes["Principled BSDF"]
        bsdf.inputs["Roughness"].default_value = 0.85
        tex = mat.node_tree.nodes.new("ShaderNodeTexImage")
        tex.image = _img("%s_%s" % (name, k), imgs[k])
        tex.interpolation = "Closest"
        mat.node_tree.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
        obj.data.materials.append(mat)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def export(obj, path):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    os.makedirs(os.path.dirname(path), exist_ok=True)
    kw = dict(filepath=path, export_format="GLB", use_selection=True, export_yup=True, export_texcoords=True,
              export_normals=True, export_materials="EXPORT", export_apply=True)
    try:
        bpy.ops.export_scene.gltf(**kw, export_vertex_color="NONE")
    except TypeError:
        bpy.ops.export_scene.gltf(**kw)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = os.path.abspath(argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "house_pub"))
    looks = argv[argv.index("--looks") + 1].split(",") if "--looks" in argv else list(FINISHES)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    summary = []
    for look in looks:
        name = "pub_" + look
        folder = os.path.join(out, name)
        obj = to_object(build_pub(look), look)
        export(obj, os.path.join(folder, name + ".glb"))
        tris = sum(len(p.vertices) - 2 for p in obj.data.polygons)
        card = {"kind": "pub", "family": "pub", "name": name, "landmark": True, "width": W, "depth": D,
                "height": round(RIDGE + 1.15 + 0.67, 2), "units": 1, "front": 0.0, "doors": [DOOR_X],
                "pub_name": FINISHES[look]["name"], "finish": look,
                "triangles": tris, "source": "tools/blender/village_pub.py"}
        with open(os.path.join(folder, "house.json"), "w", encoding="utf-8") as f:
            json.dump(card, f, indent=1)
        summary.append("%s: %d tris" % (name, tris))
        bpy.data.objects.remove(obj)
    print("VILLAGE_PUB done: " + "; ".join(summary))


main()
