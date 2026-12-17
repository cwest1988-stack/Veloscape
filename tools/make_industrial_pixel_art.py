"""Pixel-art tiles for HD-2D industrial units (owner, 6 Dec 2026: "could it add warehouse/factories?"; drawn by
game_hd2d/scripts/hd_industry.gd + shaders/hd_industry.gdshader).

Every layer is SIZE x SIZE texels at 32 texels per metre (5 m), hard-edged, a handful of colours each, no dither (the
HD-2D rule: low-resolution, few-colour textures on 3D shapes). Row 0 of a PNG is the TOP; the shader counts up from the
bottom. Writes assets/textures_hd2d/industrial/ind_<k>.png + industrial.json {ppm, size, layers: [names]}.

  .venv\\Scripts\\python.exe -I tools\\make_industrial_pixel_art.py [--check <sheet.png>]
"""
import json
import os
import sys

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "textures_hd2d", "industrial")
PPM = 32
SIZE = 160
rng = np.random.default_rng(6122026)


def hexc(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)] + [255], np.uint8)


def blank(col=None):
    a = np.zeros((SIZE, SIZE, 4), np.uint8)
    if col is not None:
        a[:] = hexc(col)
    return a


def up(a):
    """Rows counted from the bottom (y = 0 at the foot) -> image rows."""
    return a[::-1]


def cladding(base, hi, mid_dark, lo, speck):
    """Box-profile metal sheet: a rib every 6 texels (crown highlight, flat, shadow side, valley), a sheet lap every
    32 texels (1 m sheets), a few tone specks."""
    a = blank(base)
    prof = [hi, base, base, base, mid_dark, lo]
    for x in range(SIZE):
        a[:, x] = hexc(prof[x % 6])
    for x in range(0, SIZE, 32):           # sheet laps: the valley one texel darker for the full height
        a[:, x + 5] = hexc(lo)
        a[:, (x + 4) % SIZE] = hexc(mid_dark)
    # specks of weathering on the flats (one texel each), never on the crowns
    for _ in range(140):
        x, y = int(rng.integers(0, SIZE)), int(rng.integers(0, SIZE))
        if x % 6 in (1, 2, 3):
            a[y, x] = hexc(speck)
    return a


def roof():
    """Roof sheet: ribs run down the slope (the shader's u = along the ridge, v = down the slope), so the tile's columns
    are ribs; translucent roof-light sheets (1 m wide, pale blue-white, dark laps) every 5 m along the ridge."""
    a = cladding("#7d8186", "#9a9ea2", "#6b6f74", "#55595e", "#8a8d90")
    for x0 in (64,):                       # one 1 m roof light per 5 m (two per tile read as stripes)
        a[:, x0:x0 + 32] = hexc("#a6b2b6")
        a[:, x0 + 3:x0 + 32:6] = hexc("#95a2a7")
        a[:, x0 - 1] = hexc("#4d5156")
        a[:, x0 + 32] = hexc("#4d5156")
    return a


def roller_door():
    """A 4 m wide x 4.5 m high shutter at the bottom left (128 x 144 texels): horizontal slats every 3 texels, a dark
    guide channel each side, the box at the top, a rubber foot; the rest of the tile empty."""
    a = blank()
    w, h = 128, 144
    d = np.zeros((h, w, 4), np.uint8)
    for y in range(h):
        c = ["#8e9499", "#a7adb1", "#7a8085"][y % 3]
        d[y, :] = hexc(c)
    d[:, :4] = hexc("#3a3d41")
    d[:, -4:] = hexc("#3a3d41")
    d[:3, :] = hexc("#1d1e20")             # rubber foot (bottom rows, counted from the bottom)
    d[h - 12:, :] = hexc("#5c6166")        # coil box
    d[h - 12, :] = hexc("#3a3d41")
    d[h - 1, :] = hexc("#3a3d41")
    for x in range(10, w - 10, 3):         # vision slots in one slat band
        d[60:62, x] = hexc("#2a2d31")
    a[SIZE - h:, :w] = up(d)
    return a


def bricks():
    a = blank("#5a3a2e")                  # mortar
    bw, bh = 7, 3                          # 215 x 65 mm bricks at 32 / m, 1-texel joints
    tones = ["#8a4632", "#7d3e2c", "#94503a", "#6f3727"]
    for row in range(0, SIZE, bh):
        off = 0 if (row // bh) % 2 == 0 else bw // 2
        for x0 in range(-bw, SIZE, bw):
            c = hexc(tones[int(rng.integers(0, len(tones)))])
            xs = slice(max(0, x0 + off + 1), max(0, min(SIZE, x0 + off + bw)))
            a[SIZE - row - bh:SIZE - row - 1 if row else SIZE - 1, xs] = c
    return a


def windows():
    """Office ribbon window, 1.4 m tall at the bottom of the tile (45 texels): panes 1 m wide (32 texels) with a dark
    mullion, a sky streak, a white sill; above it the tile is a plain light panel (the office's spandrel)."""
    a = blank("#c9ccc8")
    h = 45
    g = np.zeros((h, SIZE, 4), np.uint8)
    g[:] = hexc("#30404e")
    for x in range(SIZE):
        for y in range(h):
            if (x + y) % 32 in range(6, 9) and y > 10:
                g[y, x] = hexc("#5e7484")          # diagonal sky streak
    g[:, ::32] = hexc("#22262a")
    g[:, 1::32] = hexc("#22262a")
    g[:2, :] = hexc("#e6e8e4")                     # sill
    g[h - 2:, :] = hexc("#22262a")
    a[SIZE - h:, :] = up(g)
    a[SIZE - h - 1, :] = hexc("#9a9d99")
    return a


def steel_door():
    """1.0 x 2.1 m steel door (32 x 67 texels) at the bottom left, with a small sign plate."""
    a = blank()
    w, h = 32, 67
    d = np.zeros((h, w, 4), np.uint8)
    d[:] = hexc("#3f5a6e")
    d[:, :2] = hexc("#22262a")
    d[:, -2:] = hexc("#22262a")
    d[h - 2:, :] = hexc("#22262a")
    d[30:32, 4:9] = hexc("#c8c8c0")                # handle
    d[44:50, 10:22] = hexc("#e8e8e0")              # sign plate
    d[46, 12:20] = hexc("#3a3a3a")
    a[SIZE - h:, :w] = up(d)
    return a


def concrete():
    a = blank("#7f7e79")
    tones = ["#87867f", "#797873", "#7f7e79", "#72716c"]
    for _ in range(900):
        x, y = int(rng.integers(0, SIZE)), int(rng.integers(0, SIZE))
        a[y, x] = hexc(tones[int(rng.integers(0, 4))])
    for y in range(0, SIZE, 80):                   # slab joints every 2.5 m
        a[y, :] = hexc("#62615d")
    for x in range(0, SIZE, 80):
        a[:, x] = hexc("#62615d")
    for _ in range(3):                             # oil stains
        cx, cy, r = int(rng.integers(10, SIZE - 10)), int(rng.integers(10, SIZE - 10)), int(rng.integers(3, 7))
        yy, xx = np.mgrid[:SIZE, :SIZE]
        m = (xx - cx) ** 2 + ((yy - cy) * 1.6) ** 2 < r * r
        a[m] = hexc("#6a6964")
    return a


def palisade():
    """Green steel palisade, 2.4 m (77 texels) tall from the bottom: pales 2 texels wide every 5, triple-pointed
    tops, two rails; transparent between the pales and above."""
    a = blank()
    h = 77
    f = np.zeros((h, SIZE, 4), np.uint8)
    for x in range(0, SIZE, 5):
        f[:h - 3, x] = hexc("#2f5a34")
        f[:h - 3, x + 1] = hexc("#24472a")
        f[h - 3:h - 1, x] = hexc("#2f5a34")        # point
        f[h - 1, x] = hexc("#3d7043")
    for y in (12, 13, 62, 63):                     # rails
        f[y, :] = hexc("#1f3d24")
    a[SIZE - h:, :] = up(f)
    return a


def fascia():
    a = blank("#3e4247")
    a[SIZE - 2:, :] = hexc("#2a2d31")
    for y in range(0, SIZE, 20):
        a[y, :] = hexc("#565b60")
    return a


def trailer():
    a = blank("#e4e5e1")
    for x in range(0, SIZE, 20):
        a[:, x] = hexc("#c3c5c1")
        a[:, x + 1] = hexc("#f2f3ef")
    a[SIZE - 6:, :] = hexc("#4a4d51")              # bottom rail
    a[:3, :] = hexc("#b9bbb7")                     # top rail
    return a


LAYERS = [
    ("clad_grey", lambda: cladding("#a9adb0", "#c4c7c9", "#94989b", "#7e8285", "#b6b9bb")),
    ("clad_green", lambda: cladding("#4f6b55", "#64836a", "#435c49", "#344a3a", "#59765f")),
    ("clad_blue", lambda: cladding("#4d6478", "#62798d", "#425568", "#334454", "#57708a")),
    ("clad_cream", lambda: cladding("#d1cdbd", "#e2dfd1", "#bdb9aa", "#a5a192", "#c9c5b5")),
    ("roof", roof), ("roller_door", roller_door), ("bricks", bricks), ("windows", windows),
    ("steel_door", steel_door), ("concrete", concrete), ("palisade", palisade), ("fascia", fascia), ("trailer", trailer),
]


def main():
    os.makedirs(OUT, exist_ok=True)
    imgs = []
    for k, (name, fn) in enumerate(LAYERS):
        a = fn()
        Image.fromarray(a, "RGBA").save(os.path.join(OUT, f"ind_{k}.png"))
        imgs.append(a)
    json.dump({"ppm": PPM, "size": SIZE, "layers": [n for n, _ in LAYERS]}, open(os.path.join(OUT, "industrial.json"), "w"), indent=1)
    print(f"{len(LAYERS)} layers -> {OUT}")
    if "--check" in sys.argv:
        p = sys.argv[sys.argv.index("--check") + 1]
        sheet = Image.new("RGBA", (SIZE * 7 + 60, SIZE * 2 + 30), (40, 40, 40, 255))
        for k, a in enumerate(imgs):
            sheet.paste(Image.fromarray(a, "RGBA"), (10 + (k % 7) * (SIZE + 8), 10 + (k // 7) * (SIZE + 8)))
        sheet.resize((sheet.width * 2, sheet.height * 2), Image.NEAREST).save(p)


if __name__ == "__main__":
    main()
