"""Photo grass textures for the verges, fields and lawns (game/scripts/ground_cover.gd,
shaders/grass_blades.gdshader; owner, 16 Nov 2026: realistic world, "verge grass").

    python tools/make_grass_textures.py

Built from the photographed grass of ambientCG's Foliage sets (assets/source/foliage, fetched by
tools/fetch_foliage.py): every blade / stem is cut out of its sheet and stood upright.

  assets/textures/grass_bunch.png   1024 x 1024, 4 x 2 cells (a cell = 0.16 x 0.32 m): a small bunch
      of 7-11 real blades (3-6 mm wide) fanning and curving from the bottom middle of the cell, back
      ones darker, dark at the root. The grass carpet is made of thousands of these on small leaning
      cards, so it is thin blades, not wide painted spikes.
  assets/textures/grass_stems.png   2048 x 1024, 8 x 1 cells (a cell = 0.25 x 1.0 m): one or two
      flowering stems with their seed heads, and a few long leaves at the foot: the uncut part of a
      summer verge.

Both keep the photographs' TRUE colours, scaled by one number each so their average brightness
(alpha-weighted linear luminance) is MEAN: the shader brings that to the ground's brightness and
shifts it with the season. (Scaling each channel to grey separately multiplied blue by 11 and turned
every pale stem and highlight white: the whole verge came out cream.)
"""
import math
import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_twig_textures as mt  # noqa: E402

OUT = os.path.join(mt.ROOT, "assets", "textures")
MEAN = 0.2
S = 2


def upright(set_id, tip_narrow, min_h=150, max_aspect=1.0):
    """Sprites of a sheet, long axis vertical. tip_narrow: the narrow end is the tip (a blade), so it
    goes up; otherwise the narrow end is the foot of a stem and goes down."""
    out = []
    for im, _ in mt.leaf_sprites(set_id, max_px=1000):
        if tip_narrow:
            im = im.rotate(180)
        im = im.crop(im.getbbox())
        if im.height < min_h or im.width / im.height > max_aspect:
            continue
        out.append(im)
    return out


def bend(im, k):
    """Curve a sprite sideways: row at height t (0 foot .. 1 tip) shifts k * t^2 * height pixels."""
    a = np.asarray(im)
    h, w = a.shape[:2]
    pad = int(abs(k) * h) + 2
    out = np.zeros((h, w + 2 * pad, 4), np.uint8)
    for y in range(h):
        t = 1.0 - y / max(h - 1, 1)
        dx = int(round(k * t * t * h))
        out[y, pad + dx:pad + dx + w] = a[y]
    return Image.fromarray(out, "RGBA"), pad


def place(dst, sprite, base, length, ang, bright, k_bend=0.0, widen=1.0):
    """Paste a sprite with its foot (bottom middle) at `base`, `length` px long, leaning `ang` rad."""
    k = length / sprite.height
    sp = sprite.resize((max(1, int(sprite.width * k * widen)), max(1, int(length))), Image.LANCZOS)
    pad = 0
    if abs(k_bend) > 1e-3:
        sp, pad = bend(sp, k_bend)
    arr = np.asarray(sp).astype(np.float32)
    arr[:, :, :3] *= bright
    sp = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")
    w, h = sp.size
    big = Image.new("RGBA", (w * 3, h * 3), (0, 0, 0, 0))
    big.paste(sp, (w, h))
    piv = (w + w / 2, h + h - 1)
    rot = big.rotate(-math.degrees(ang), resample=Image.BICUBIC, center=piv)
    x, y = int(base[0] - piv[0]), int(base[1] - piv[1])
    x0, y0 = max(x, 0), max(y, 0)
    x1, y1 = min(x + rot.width, dst.width), min(y + rot.height, dst.height)
    if x1 > x0 and y1 > y0:
        dst.alpha_composite(rot.crop((x0 - x, y0 - y, x1 - x, y1 - y)), (x0, y0))


def bunch(blades, w, h, rng):
    W, H = w * S, h * S
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    n = int(rng.integers(7, 12))
    order = sorted(range(n), key=lambda _: rng.random())
    for i in order:
        depth = rng.random()
        ang = float(np.clip(rng.normal(0, 0.28), -0.6, 0.6))
        length = H * rng.uniform(0.55, 0.98) * (1.0 - 0.25 * abs(ang))
        base = (W * 0.5 + rng.normal(0, W * 0.05), H - 1)
        sp = blades[int(rng.integers(len(blades)))]
        place(im, sp, base, length, ang, 0.6 + 0.5 * depth, k_bend=rng.uniform(-0.22, 0.22), widen=rng.uniform(1.1, 1.7))
    im = im.resize((w, h), Image.LANCZOS)
    a = np.asarray(im).astype(np.float32)
    # the foot of a bunch is down in the sward, in shade
    t = (1.0 - np.arange(h) / (h - 1))[:, None, None]
    a[:, :, :3] *= 0.5 + 0.5 * np.clip(t / 0.35, 0, 1)
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "RGBA")


def stems(heads, blades, w, h, rng):
    W, H = w * S, h * S
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    for _ in range(int(rng.integers(2, 5))):                 # long leaves at the foot
        sp = blades[int(rng.integers(len(blades)))]
        place(im, sp, (W * 0.5 + rng.normal(0, W * 0.06), H - 1), H * rng.uniform(0.25, 0.5),
              float(np.clip(rng.normal(0, 0.22), -0.45, 0.45)), rng.uniform(0.6, 0.9), k_bend=rng.uniform(-0.3, 0.3), widen=1.5)
    for _ in range(int(rng.integers(1, 3))):                 # the flowering stems
        sp = heads[int(rng.integers(len(heads)))]
        ang = float(np.clip(rng.normal(0, 0.07), -0.14, 0.14))
        place(im, sp, (W * 0.5 + rng.normal(0, W * 0.05), H - 1), H * rng.uniform(0.72, 0.98), ang, rng.uniform(0.85, 1.1),
              k_bend=rng.uniform(-0.06, 0.06), widen=rng.uniform(1.0, 1.3))
    return im.resize((w, h), Image.LANCZOS)


def normalise(atlas):
    """Scale the colour by one factor so the alpha-weighted linear luminance mean is MEAN; returns the
    image and its mean colour after scaling (the shader needs it: hue of the average blade)."""
    a = np.asarray(atlas).astype(np.float32) / 255.0
    lin = np.where(a[:, :, :3] <= 0.04045, a[:, :, :3] / 12.92, ((a[:, :, :3] + 0.055) / 1.055) ** 2.4)
    wgt = a[:, :, 3:4]
    mean = (lin * wgt).sum((0, 1)) / max(float(wgt.sum()), 1e-6)
    lum = float(mean @ np.array([0.2126, 0.7152, 0.0722]))
    lin = np.clip(lin * (MEAN / max(lum, 1e-4)), 0, 1)
    mean = mean * (MEAN / max(lum, 1e-4))
    srgb = np.where(lin <= 0.0031308, lin * 12.92, 1.055 * lin ** (1 / 2.4) - 0.055)
    out = np.dstack([srgb, a[:, :, 3]])
    return Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA"), mean


def main():
    rng = np.random.default_rng(1606)
    blades = upright("Foliage001", True, max_aspect=0.14) + upright("Foliage006", True, max_aspect=0.1) \
        + upright("Foliage008", True, max_aspect=0.14)
    heads = upright("Foliage002", False, min_h=400, max_aspect=0.45) + upright("Foliage003", False, min_h=400, max_aspect=0.6) \
        + upright("Foliage004", False, min_h=300, max_aspect=0.25) + upright("Foliage007", False, min_h=250, max_aspect=0.5)
    print(f"{len(blades)} blades, {len(heads)} flowering stems")
    cw, ch = 256, 512
    atlas = Image.new("RGBA", (cw * 4, ch * 2), (0, 0, 0, 0))
    for v in range(8):
        atlas.paste(bunch(blades, cw, ch, rng), ((v % 4) * cw, (v // 4) * ch))
    atlas, m1 = normalise(atlas)
    cover = float((np.asarray(atlas)[:, :, 3] > 128).mean())
    mt.bleed(atlas, passes=8).save(os.path.join(OUT, "grass_bunch.png"))
    cw, ch = 256, 1024
    atlas = Image.new("RGBA", (cw * 8, ch), (0, 0, 0, 0))
    for v in range(8):
        atlas.paste(stems(heads, blades, cw, ch, rng), (v * cw, 0))
    atlas, m2 = normalise(atlas)
    mt.bleed(atlas, passes=8).save(os.path.join(OUT, "grass_stems.png"))
    import json
    with open(os.path.join(OUT, "grass_photo.json"), "w", encoding="utf-8") as f:
        json.dump({"mean": MEAN, "bunch_mean": [round(float(v), 4) for v in m1], "stems_mean": [round(float(v), 4) for v in m2]}, f)
    print("grass_bunch.png cover %.2f, mean colour %s; grass_stems.png mean colour %s" % (cover, np.round(m1, 3), np.round(m2, 3)))


if __name__ == "__main__":
    main()
