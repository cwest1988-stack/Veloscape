"""Generate HD-2D pixel-art textures for UK roundabouts (mini & normal).

Outputs to veloscape/assets/textures_hd2d/country/:
  - roundabout_signs.png (256x256 RGBA):
      (0,   0,  64x64)   Diagram 611.1  Mini-roundabout (blue disc, 3 clockwise white arrows)
      (64,  0,  64x64)   Diagram 606    Turn left (blue disc, white left arrow)
      (128, 0,  64x64)   Diagram 510    Roundabout ahead (red warning triangle, 3 black arrows)
      (192, 0,  64x64)   Diagram 610    Keep-left bollard front face (yellow body + blue keep-left disc)
      (0,   64, 192x64)  Diagram 515    Black-and-white left-pointing chevron board (4 chevrons)
      (0,  128, 128x128) Diagram 1003.4 Mini-roundabout road marking (white dome disc + 3 clockwise arrows)
  - roundabout_grass.png (128x128 RGB):
      Seamless pixel-art UK mown roundabout turf with subtle stripes, grass blades, clover & daisies.
"""
from __future__ import annotations

import math
import os
import random
from PIL import Image, ImageDraw

OUT_DIR = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "assets", "textures_hd2d", "country",
)

# UK TSRGD pixel-art palette (slightly earthy/weathered for HD-2D cohesion)
BLUE_MAIN = (14, 78, 158, 255)
BLUE_HI = (28, 98, 182, 255)
BLUE_LO = (9, 58, 126, 255)
RED_MAIN = (196, 30, 26, 255)
RED_LO = (154, 20, 18, 255)
WHITE_MAIN = (238, 237, 230, 255)
WHITE_SHADE = (206, 205, 196, 255)
BLACK_MAIN = (24, 27, 32, 255)
BLACK_HI = (40, 44, 50, 255)
GREY_FRAME = (142, 148, 152, 255)
GREY_DARK = (72, 76, 82, 255)
OUTLINE = (22, 24, 28, 255)
YELLOW_MAIN = (236, 188, 24, 255)
YELLOW_HI = (250, 212, 62, 255)
YELLOW_LO = (188, 142, 14, 255)


def _draw_arc_arrow(
    px, ox: int, oy: int, cx: float, cy: float,
    r: float, a0: float, a1: float, width: float, head_len: float, head_w: float,
    color: tuple[int, int, int, int],
) -> None:
    """Rasterise a crisp clockwise/CCW curved arrow onto pixel buffer `px`."""
    # Sample along the arc from a0 to a1 (angles in radians, screen Y down: clockwise = increasing angle)
    direction = 1.0 if a1 >= a0 else -1.0
    a_neck = a1 - direction * (head_len / max(r, 1.0))
    steps = 48
    hw = width * 0.5
    for i in range(steps + 1):
        t = i / steps
        ang = a0 + (a_neck - a0) * t
        x = cx + math.cos(ang) * r
        y = cy + math.sin(ang) * r
        for dy in range(-int(hw + 2), int(hw + 3)):
            for dx in range(-int(hw + 2), int(hw + 3)):
                if dx * dx + dy * dy <= hw * hw:
                    ix, iy = ox + int(round(x + dx)), oy + int(round(y + dy))
                    if 0 <= ix < 256 and 0 <= iy < 256:
                        px[ix, iy] = color
    # Arrowhead triangle at a1 pointing along tangent
    tip_x = cx + math.cos(a1) * r
    tip_y = cy + math.sin(a1) * r
    nx = cx + math.cos(a_neck) * r
    ny = cy + math.sin(a_neck) * r
    rad_x = math.cos(a_neck)
    rad_y = math.sin(a_neck)
    p0 = (tip_x, tip_y)
    p1 = (nx + rad_x * head_w * 0.55, ny + rad_y * head_w * 0.55)
    p2 = (nx - rad_x * head_w * 0.55, ny - rad_y * head_w * 0.55)
    min_x = max(0, int(min(p0[0], p1[0], p2[0]) - 1))
    max_x = min(127, int(max(p0[0], p1[0], p2[0]) + 1))
    min_y = max(0, int(min(p0[1], p1[1], p2[1]) - 1))
    max_y = min(127, int(max(p0[1], p1[1], p2[1]) + 1))

    def _edge(ax, ay, bx, by, px_, py_):
        return (px_ - ax) * (by - ay) - (py_ - ay) * (bx - ax)

    area = _edge(p0[0], p0[1], p1[0], p1[1], p2[0], p2[1])
    if abs(area) < 1e-4:
        return
    sgn = 1.0 if area > 0 else -1.0
    for yy in range(min_y, max_y + 1):
        for xx in range(min_x, max_x + 1):
            e0 = _edge(p0[0], p0[1], p1[0], p1[1], xx + 0.5, yy + 0.5) * sgn
            e1 = _edge(p1[0], p1[1], p2[0], p2[1], xx + 0.5, yy + 0.5) * sgn
            e2 = _edge(p2[0], p2[1], p0[0], p0[1], xx + 0.5, yy + 0.5) * sgn
            if e0 >= -0.25 and e1 >= -0.25 and e2 >= -0.25:
                px[ox + xx, oy + yy] = color


def _draw_blue_disc(px, ox: int, oy: int, size: int = 64) -> None:
    cx = cy = (size - 1) * 0.5
    r_out = size * 0.47
    r_rim = size * 0.435
    r_blue = size * 0.395
    for y in range(size):
        for x in range(size):
            d = math.hypot(x - cx, y - cy)
            if d <= r_blue:
                # Subtle top-left highlight & bottom-right shade for HD-2D crispness
                lit = (cx - x) * 0.6 + (cy - y) * 0.8
                if lit > 12 and ((x + y) & 1 == 0):
                    px[ox + x, oy + y] = BLUE_HI
                elif lit < -14 and ((x + y) & 1 == 0):
                    px[ox + x, oy + y] = BLUE_LO
                else:
                    px[ox + x, oy + y] = BLUE_MAIN
            elif d <= r_rim:
                px[ox + x, oy + y] = WHITE_MAIN if y < cy + 8 else WHITE_SHADE
            elif d <= r_out:
                px[ox + x, oy + y] = OUTLINE


def make_signs_atlas() -> Image.Image:
    img = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
    px = img.load()
    draw = ImageDraw.Draw(img)

    # 1. (0, 0, 64x64) Diagram 611.1 — Mini-Roundabout (blue disc + 3 clockwise white arrows)
    _draw_blue_disc(px, 0, 0, 64)
    for k in range(3):
        a0 = -math.pi * 0.5 + 0.20 + k * (2.0 * math.pi / 3.0)
        a1 = a0 + 1.52
        _draw_arc_arrow(px, 0, 0, 31.5, 31.5, 14.2, a0, a1, 4.4, 8.2, 10.5, WHITE_MAIN)

    # 2. (64, 0, 64x64) Diagram 606 — Turn Left (blue disc + bold white left arrow)
    _draw_blue_disc(px, 64, 0, 64)
    # Shaft
    draw.rectangle([64 + 26, 27, 64 + 49, 36], fill=WHITE_MAIN)
    # Arrowhead pointing left
    draw.polygon([(64 + 13, 31), (64 + 30, 17), (64 + 34, 21), (64 + 24, 31), (64 + 34, 42), (64 + 30, 46)], fill=WHITE_MAIN)
    draw.polygon([(64 + 13, 31), (64 + 29, 19), (64 + 29, 44)], fill=WHITE_MAIN)

    # 3. (128, 0, 64x64) Diagram 510 — Roundabout Ahead (red triangle + 3 black clockwise arrows)
    # Equilateral-ish warning triangle with rounded corners
    ax, ay = 31.5, 6.0
    bx, by = 58.0, 54.0
    cx_, cy_ = 5.0, 54.0
    for y in range(64):
        for x in range(64):
            # Signed distance to 3 edges of triangle (positive inside)
            def _sd_edge(x0, y0, x1, y1):
                ex, ey = x1 - x0, y1 - y0
                ln = math.hypot(ex, ey)
                # inward normal (clockwise vertices a->b->c in screen Y-down)
                nx, ny = -ey / ln, ex / ln
                return (x - x0) * nx + (y - y0) * ny

            d0 = _sd_edge(ax, ay, bx, by)
            d1 = _sd_edge(bx, by, cx_, cy_)
            d2 = _sd_edge(cx_, cy_, ax, ay)
            d_in = min(d0, d1, d2)
            # Round outer corners slightly
            if d_in >= 6.8:
                px[128 + x, y] = WHITE_MAIN if y < 44 else WHITE_SHADE
            elif d_in >= 0.0:
                px[128 + x, y] = RED_MAIN if y < 46 else RED_LO
            elif d_in >= -1.8:
                px[128 + x, y] = OUTLINE
    # 3 black clockwise arrows inside the white triangle (cleanly inset from the red border)
    for k in range(3):
        a0 = -math.pi * 0.5 + 0.28 + k * (2.0 * math.pi / 3.0)
        a1 = a0 + 1.42
        _draw_arc_arrow(px, 128, 0, 31.5, 40.0, 6.8, a0, a1, 2.4, 4.4, 5.6, BLACK_MAIN)

    # 4. (192, 0, 64x64) Diagram 610 — Keep-Left Bollard Front Face
    # UK illuminated/reflective yellow bollard body with dark outline + blue keep-left disc
    ox = 192
    for y in range(2, 62):
        # Taper slightly towards top
        inset = 10 + int(max(0, (14 - y) * 0.25))
        x0, x1 = inset, 63 - inset
        for x in range(x0, x1 + 1):
            if x == x0 or x == x1 or y == 2 or y == 61:
                px[ox + x, y] = OUTLINE
            elif y >= 55:
                px[ox + x, y] = BLACK_MAIN
            elif x <= x0 + 3:
                px[ox + x, y] = YELLOW_HI
            elif x >= x1 - 3:
                px[ox + x, y] = YELLOW_LO
            else:
                px[ox + x, y] = YELLOW_MAIN
    # White rectangular reflective inset + blue keep-left roundel in upper half
    draw.rectangle([ox + 15, 7, ox + 48, 42], fill=WHITE_MAIN, outline=OUTLINE)
    bcx, bcy = 31.5, 24.5
    for y in range(8, 42):
        for x in range(15, 49):
            d = math.hypot(x - bcx, y - bcy)
            if d <= 13.5:
                px[ox + x, y] = BLUE_MAIN
            elif d <= 15.0:
                px[ox + x, y] = WHITE_MAIN
    # White down-left 45-deg keep-left arrow
    for t in range(18):
        u = t / 17.0
        ax_ = ox + int(round(37 - u * 12))
        ay_ = int(round(19 + u * 12))
        draw.rectangle([ax_ - 2, ay_ - 2, ax_ + 2, ay_ + 2], fill=WHITE_MAIN)
    draw.polygon([(ox + 22, 34), (ox + 22, 24), (ox + 32, 34)], fill=WHITE_MAIN)
    # Subtle hazard reflector band near base
    draw.rectangle([ox + 16, 46, ox + 47, 51], fill=WHITE_SHADE, outline=GREY_DARK)

    # 5. (0, 64, 192x64) Diagram 515 — Black-and-white Chevron Board (4 left-pointing chevrons)
    ox, oy = 0, 64
    bw, bh = 192, 64
    rng = random.Random(515)
    for y in range(bh):
        for x in range(bw):
            if x < 2 or x >= bw - 2 or y < 2 or y >= bh - 2:
                px[ox + x, oy + y] = OUTLINE
            elif x < 4 or x >= bw - 4 or y < 4 or y >= bh - 4:
                px[ox + x, oy + y] = GREY_FRAME if y < bh // 2 else GREY_DARK
            else:
                # Subtle pixel texture on matte black background
                c = BLACK_HI if ((x * 7 + y * 13) % 19 == 0) else BLACK_MAIN
                px[ox + x, oy + y] = c
    # 4 crisp white "<" chevrons pointing LEFT (guiding traffic clockwise round island)
    cell_w = 44
    start_x = 12
    mid_y = bh * 0.5
    for k in range(4):
        tip_x = start_x + k * cell_w
        for y in range(6, bh - 6):
            dy = abs(y - mid_y)
            # Slanted left-pointing V bar: x goes from tip_x + dy*0.72 to +14 px wide
            lx = tip_x + dy * 0.72
            rx = lx + 15.0
            for x in range(int(lx), int(rx) + 1):
                if 4 <= x < bw - 4:
                    # Slight pixel shading at bottom edge of chevron
                    col = WHITE_SHADE if y > bh - 12 and ((x + y) & 1 == 0) else WHITE_MAIN
                    if rng.random() < 0.03:
                        col = WHITE_SHADE
                    px[ox + x, oy + y] = col

    # 6. (0, 128, 128x128) Diagram 1003.4 — Mini-Roundabout Road Marking
    # White painted central dome circle + 3 curved clockwise white arrows
    ox, oy = 0, 128
    cx = cy = 63.5
    rng2 = random.Random(10034)
    # Central white dome disc (radius ~22 px) with subtle bevel shading & asphalt wear
    for y in range(128):
        for x in range(128):
            d = math.hypot(x - cx, y - cy)
            if d <= 22.0:
                if rng2.random() < 0.04 and d > 17.0:
                    px[ox + x, oy + y] = (210, 209, 202, 180)
                elif d > 19.5:
                    px[ox + x, oy + y] = (205, 204, 198, 235)
                else:
                    px[ox + x, oy + y] = WHITE_MAIN
    # 3 curved clockwise white arrows circling outside the central disc (radius ~42 px)
    for k in range(3):
        a0 = -math.pi * 0.5 + 0.25 + k * (2.0 * math.pi / 3.0)
        a1 = a0 + 1.48
        _draw_arc_arrow(px, ox, oy, cx, cy, 42.0, a0, a1, 8.5, 16.0, 21.0, WHITE_MAIN)

    return img


def make_roundabout_grass() -> Image.Image:
    """128x128 seamless HD-2D pixel-art mown grass & wildflower turf texture."""
    w = h = 128
    img = Image.new("RGB", (w, h))
    px = img.load()
    rng = random.Random(9801)

    # Earthy British council-mown turf palette (matches HD-2D countryside greens)
    base_light = (84, 122, 48)
    base_mid = (66, 102, 38)
    base_dark = (52, 84, 30)
    blade_hi = (108, 146, 62)
    blade_lo = (40, 68, 24)
    clover = (58, 96, 44)
    daisy_w = (232, 230, 218)
    daisy_y = (224, 194, 54)

    for y in range(h):
        # Subtle council mower stripe every 16 px
        stripe = 1 if ((x_band := (y // 16)) % 2 == 0) else 0
        for x in range(w):
            # Seamless low-frequency mottling
            m = (
                math.sin(2.0 * math.pi * x / w * 2.0 + math.sin(2.0 * math.pi * y / h))
                + math.cos(2.0 * math.pi * y / h * 2.0 + math.cos(2.0 * math.pi * x / w))
            )
            r = rng.random()
            if stripe:
                col = base_light if (m > -0.2 or r < 0.35) else base_mid
            else:
                col = base_mid if (m > -0.3 or r < 0.45) else base_dark
            px[x, y] = col

    # Pixel grass blade tufts (2x3 / 1x2 vertical dabs)
    for _ in range(950):
        x = rng.randrange(w)
        y = rng.randrange(h)
        hi = rng.random() < 0.52
        col = blade_hi if hi else blade_lo
        px[x, y] = col
        px[x, (y - 1) % h] = col
        if rng.random() < 0.35:
            px[(x + 1) % w, y] = clover

    # Occasional tiny daisy / buttercup pixel specks
    for _ in range(42):
        x = rng.randrange(w)
        y = rng.randrange(h)
        if rng.random() < 0.65:
            px[x, y] = daisy_w
            px[(x + 1) % w, y] = daisy_y
        else:
            px[x, y] = daisy_y

    return img


def make_roundabout_hedge() -> Image.Image:
    """128x64 seamless HD-2D pixel-art trimmed British privet/hawthorn hedge texture."""
    w, h = 128, 64
    img = Image.new("RGB", (w, h))
    px = img.load()
    rng = random.Random(4242)

    # Rich British trimmed-hedge greens (dark shadowed crevices -> deep privet -> sunlit crown)
    deep_shadow = (22, 42, 18)
    dark_leaf = (34, 64, 24)
    mid_leaf = (48, 86, 32)
    bright_leaf = (72, 114, 42)
    crown_hi = (98, 138, 54)
    twig_dark = (36, 32, 22)
    blossom = (228, 224, 206)

    for y in range(h):
        # Vertical shading: v=0..0.3 is top crown (brighter), v=0.7..1.0 is lower base (darker)
        vf = y / float(h - 1)
        for x in range(w):
            n = math.sin(2.0 * math.pi * x / w * 4.0) * 0.3 + math.cos(2.0 * math.pi * y / h * 3.0) * 0.3
            r = rng.random()
            if vf < 0.32:
                col = crown_hi if (r + n * 0.3 > 0.68) else (bright_leaf if r > 0.25 else mid_leaf)
            elif vf < 0.72:
                col = bright_leaf if (r + n * 0.25 > 0.78) else (mid_leaf if r > 0.32 else dark_leaf)
            else:
                col = mid_leaf if r > 0.72 else (dark_leaf if r > 0.30 else deep_shadow)
            px[x, y] = col

    # Chunky 2x2 / 3x2 pixel leaf clusters for unmistakable HD-2D foliage texture
    for _ in range(720):
        cx = rng.randrange(w)
        cy = rng.randrange(h)
        vf = cy / float(h - 1)
        r = rng.random()
        if r < 0.22:
            col = deep_shadow if vf > 0.35 else dark_leaf
        elif r < 0.55:
            col = dark_leaf if vf > 0.6 else mid_leaf
        elif r < 0.86:
            col = bright_leaf if vf < 0.7 else mid_leaf
        else:
            col = crown_hi if vf < 0.55 else bright_leaf
        cw = rng.choice([2, 2, 3])
        ch = rng.choice([1, 2, 2])
        for dy in range(ch):
            for dx in range(cw):
                px[(cx + dx) % w, (cy + dy) % h] = col

    # Tiny dark crevices & occasional hawthorn blossom specks
    for _ in range(90):
        x, y = rng.randrange(w), rng.randrange(h)
        px[x, y] = twig_dark if y > h * 0.55 else deep_shadow
    for _ in range(24):
        x, y = rng.randrange(w), rng.randrange(int(h * 0.65))
        px[x, y] = blossom

    return img


def main() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    signs = make_signs_atlas()
    signs_path = os.path.join(OUT_DIR, "roundabout_signs.png")
    signs.save(signs_path)
    print(f"Wrote {signs_path} ({signs.size[0]}x{signs.size[1]})")

    grass = make_roundabout_grass()
    grass_path = os.path.join(OUT_DIR, "roundabout_grass.png")
    grass.save(grass_path)
    print(f"Wrote {grass_path} ({grass.size[0]}x{grass.size[1]})")

    hedge = make_roundabout_hedge()
    hedge_path = os.path.join(OUT_DIR, "roundabout_hedge.png")
    hedge.save(hedge_path)
    print(f"Wrote {hedge_path} ({hedge.size[0]}x{hedge.size[1]})")


if __name__ == "__main__":
    main()
