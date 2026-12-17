#!/usr/bin/env python3
"""Veloscape start-up picture (owner, 19 Nov 2026: "create loader that looks more like UI, rather than godot
screen").

    python tools/make_splash.py [--out game/assets/ui/splash.png] [--w 1920 --h 1080]

Draws the boot splash in the game's own look: the dark navy of the HUD panels, the holographic terrain's
contour lines, a route traced in the HUD accent orange, and the menu's logo (Barlow Condensed ExtraBold,
the amber bar under it, the tagline in Inter). Godot shows it while the engine starts
(project.godot application/boot_splash), and main.gd's loader draws the SAME picture with a progress bar
over it, so the hand-over from the engine to the game is invisible. Keep the space under the tagline
(about 0.70-0.80 of the height) clear: the bar and the status line go there.
"""
import argparse
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont
from scipy import ndimage

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONTS = os.path.join(ROOT, "game_hd2d", "fonts")
INK_TOP = np.array([0x0a, 0x0f, 0x1c], np.float32) / 255      # HudKit.INK
INK_BOT = np.array([0x13, 0x1e, 0x36], np.float32) / 255
HOLO = np.array([0.30, 0.85, 1.0], np.float32)                 # the holo grid's cyan
ACCENT = (255, 138, 31)                                        # HudKit accent (#FF8A1F)
AMBER = (250, 194, 64)                                         # UIWidgets.ACCENT (menu bar under the logo)
TEXT = (242, 245, 247)
MUTED = (173, 184, 194)


def smooth_noise(w, h, seed, cells):
    rng = np.random.default_rng(seed)
    g = rng.random((cells[1] + 3, cells[0] + 3))
    z = ndimage.zoom(g, ((h + 64) / g.shape[0], (w + 64) / g.shape[1]), order=3)
    return z[32:32 + h, 32:32 + w].astype(np.float32)


def contours(w, h):
    """Anti-aliased contour lines of a made-up landscape, ~1.2 px wide."""
    hgt = (smooth_noise(w, h, 3, (5, 3)) * 0.65 + smooth_noise(w, h, 7, (11, 6)) * 0.28 +
           smooth_noise(w, h, 11, (23, 13)) * 0.07)
    hgt = ndimage.gaussian_filter(hgt, 6)
    f = hgt * 22.0
    gy, gx = np.gradient(f)
    grad = np.sqrt(gx * gx + gy * gy) + 1e-6
    d = np.abs(f - np.round(f)) / grad                    # distance to the nearest line in pixels
    line = np.clip(1.2 - d, 0, 1)
    major = (np.round(f) % 5 == 0).astype(np.float32)     # every fifth line a little brighter
    return line * (0.55 + 0.45 * major)


def route_points(w, h):
    """A winding lap round the lower right, like a GPX loop seen from above."""
    t = np.linspace(0, 2 * np.pi, 900)
    cx, cy = w * 0.80, h * 0.71
    r = 1 + 0.18 * np.sin(3 * t + 0.6) + 0.10 * np.sin(5 * t + 2.0) + 0.05 * np.sin(9 * t)
    x = cx + w * 0.115 * r * np.cos(t) + w * 0.02 * np.sin(2 * t)
    y = cy + h * 0.17 * r * np.sin(t)
    return list(zip(x, y))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(ROOT, "game_hd2d", "assets", "ui", "splash.png"))
    ap.add_argument("--w", type=int, default=1920)
    ap.add_argument("--h", type=int, default=1080)
    a = ap.parse_args()
    w, h = a.w, a.h
    k = h / 1080.0

    # background: vertical ink gradient, a soft glow low down, vignette
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    v = yy / h
    bg = INK_TOP[None, None] * (1 - v[..., None]) + INK_BOT[None, None] * v[..., None]
    glow = np.exp(-(((xx - w * 0.5) / (w * 0.55)) ** 2 + ((yy - h * 1.05) / (h * 0.55)) ** 2))
    bg += glow[..., None] * np.array([0.03, 0.06, 0.10], np.float32)
    # contour lines, faded out behind the logo and towards the edges
    c = contours(w, h)
    clear = np.exp(-(((xx - w * 0.5) / (w * 0.30)) ** 2 + ((yy - h * 0.45) / (h * 0.22)) ** 2))
    fade = (1 - 0.85 * clear) * (0.35 + 0.65 * v)
    bg += (c * fade * 0.10)[..., None] * HOLO[None, None]
    vig = 1 - 0.35 * (((xx - w / 2) / (w / 2)) ** 2 + ((yy - h / 2) / (h / 2)) ** 2) / 2
    bg *= vig[..., None]
    img = Image.fromarray((np.clip(bg, 0, 1) * 255 + 0.5).astype(np.uint8), "RGB").convert("RGBA")

    # the route: a glow under a thin line, drawn at 2x and scaled down
    ss = 2
    lay = Image.new("RGBA", (w * ss, h * ss), (0, 0, 0, 0))
    dr = ImageDraw.Draw(lay)
    pts = [(x * ss, y * ss) for x, y in route_points(w, h)]
    dr.line(pts, fill=ACCENT + (150,), width=int(10 * k * ss), joint="curve")
    glow_l = lay.filter(ImageFilter.GaussianBlur(14 * k * ss))
    line_l = Image.new("RGBA", lay.size, (0, 0, 0, 0))
    ImageDraw.Draw(line_l).line(pts, fill=ACCENT + (190,), width=int(3.2 * k * ss), joint="curve")
    sx, sy = pts[0]
    rr = 9 * k * ss
    ImageDraw.Draw(line_l).ellipse([sx - rr, sy - rr, sx + rr, sy + rr], fill=(255, 255, 255, 230),
                                   outline=ACCENT + (255,), width=int(4 * k * ss))
    route = Image.alpha_composite(glow_l, line_l).resize((w, h), Image.LANCZOS)
    route.putalpha(route.getchannel("A").point(lambda p: int(p * 0.75)))
    img = Image.alpha_composite(img, route)

    # logo, amber bar and tagline, centred like a title card
    d = ImageDraw.Draw(img)
    logo_f = ImageFont.truetype(os.path.join(FONTS, "BarlowCondensed-ExtraBold.ttf"), int(168 * k))
    tag_f = ImageFont.truetype(os.path.join(FONTS, "Inter-Variable.ttf"), int(30 * k))
    try:
        tag_f.set_variation_by_axes([24, 500])
    except Exception:
        pass
    word = "VELOSCAPE"
    bb = d.textbbox((0, 0), word, font=logo_f)
    lw, lh = bb[2] - bb[0], bb[3] - bb[1]
    lx, ly = (w - lw) / 2 - bb[0], h * 0.33 - bb[1]
    shadow = Image.new("RGBA", img.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).text((lx + 5 * k, ly + 6 * k), word, font=logo_f, fill=(0, 0, 0, 170))
    img = Image.alpha_composite(img, shadow.filter(ImageFilter.GaussianBlur(3 * k)))
    d = ImageDraw.Draw(img)
    d.text((lx, ly), word, font=logo_f, fill=TEXT)
    bar_y = h * 0.33 + lh + 26 * k
    d.rectangle([w / 2 - 90 * k, bar_y, w / 2 + 90 * k, bar_y + 7 * k], fill=AMBER)
    tag = "Ride your own roads, rebuilt in 3D"
    tb = d.textbbox((0, 0), tag, font=tag_f)
    d.text(((w - (tb[2] - tb[0])) / 2 - tb[0], bar_y + 34 * k), tag, font=tag_f, fill=MUTED)

    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    img.convert("RGB").save(a.out)
    print("splash:", a.out, "logo bottom at %.3f of the height, tagline ends at %.3f" %
          ((bar_y + 7 * k) / h, (bar_y + 34 * k + tb[3]) / h))


if __name__ == "__main__":
    main()
