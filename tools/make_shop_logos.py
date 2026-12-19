"""Generate crisp, supersampled transparent PNG manufacturer logos for the Veloscape Bike Shop.

Outputs 256x256 RGBA badges to game_hd2d/assets/ui/shop/logos/<slug>.png:
  - cannondale.png   (Iconic Cannondale 'C' roundel emblem)
  - canyon.png       (Iconic Canyon angular geometric stencil emblem)
  - specialized.png  (Iconic Specialized sweeping red 'S' ribbon mark)
  - wilier.png       (Iconic Wilier Triestina Alabarda halberd crest)
  - kinesis.png      (Iconic Kinesis UK angular racing 'K' mark)
  - ribble.png       (Iconic Ribble Lancashire aero 'R' badge)
  - veloscape.png    (Veloscape Works rainbow stripes + wheel crest)
"""
import math
import os
from PIL import Image, ImageDraw, ImageFont

ROOT = r"C:\Users\cwest\Documents\Codex\Veloscape"
OUT_DIR = os.path.join(ROOT, "game_hd2d", "assets", "ui", "shop", "logos")
FONT_INTER = os.path.join(ROOT, "game_hd2d", "fonts", "Inter-Variable.ttf")
FONT_BOLD = os.path.join(ROOT, "game_hd2d", "fonts", "BarlowCondensed-ExtraBold.ttf")

S = 1024  # 4x supersampled canvas -> downsampled to 256x256 with Lanczos


def new_canvas():
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    return im, ImageDraw.Draw(im)


def rounded_badge(dr, fill, border, radius=190, pad=36, border_w=26):
    dr.rounded_rectangle([pad, pad, S - pad, S - pad], radius=radius, fill=fill, outline=border, width=border_w)


def finish(im, name):
    os.makedirs(OUT_DIR, exist_ok=True)
    out = im.resize((256, 256), Image.Resampling.LANCZOS)
    path = os.path.join(OUT_DIR, f"{name}.png")
    out.save(path)
    return out


def make_cannondale():
    """Iconic Cannondale geometric broken-ring 'C' roundel in vibrant green & crisp white."""
    im, dr = new_canvas()
    rounded_badge(dr, (14, 24, 22, 248), (34, 197, 94, 255))
    cx, cy = S // 2, S // 2
    # Outer crisp white C-ring (gap on right: -38 deg to +38 deg)
    r_out, r_in = 330, 212
    pts_out = []
    pts_in = []
    for deg in range(36, 325, 3):
        a = math.radians(deg)
        pts_out.append((cx + math.cos(a) * r_out, cy + math.sin(a) * r_out))
    for deg in range(324, 35, -3):
        a = math.radians(deg)
        pts_in.append((cx + math.cos(a) * r_in, cy + math.sin(a) * r_in))
    dr.polygon(pts_out + pts_in, fill=(244, 250, 246, 255))

    # Inner signature Cannondale green speed-core ring + horizontal notch accent
    r2_out, r2_in = 164, 96
    p2_out, p2_in = [], []
    for deg in range(44, 317, 4):
        a = math.radians(deg)
        p2_out.append((cx + math.cos(a) * r2_out, cy + math.sin(a) * r2_out))
    for deg in range(316, 43, -4):
        a = math.radians(deg)
        p2_in.append((cx + math.cos(a) * r2_in, cy + math.sin(a) * r2_in))
    dr.polygon(p2_out + p2_in, fill=(34, 197, 94, 255))
    # Clean speed pill right in the C mouth
    dr.rounded_rectangle([cx + 150, cy - 34, cx + 336, cy + 34], radius=16, fill=(34, 197, 94, 255))
    return finish(im, "cannondale")


def make_canyon():
    """Iconic Canyon angular geometric sliced emblem (sharp German industrial minimalism)."""
    im, dr = new_canvas()
    rounded_badge(dr, (14, 20, 30, 248), (56, 189, 248, 255))
    # Sleek Canyon-style faceted hexagonal C-frame + diagonal slash
    # Outer angled C polygon
    outer_c = [
        (780, 290), (700, 190), (310, 190), (195, 330), (195, 694),
        (310, 834), (700, 834), (780, 734), (668, 668), (625, 720),
        (368, 720), (312, 650), (312, 374), (368, 304), (625, 304), (668, 356)
    ]
    dr.polygon(outer_c, fill=(246, 250, 255, 255))
    # Iconic diagonal racing bar / aero fin cutting across the right aperture
    slash = [(470, 560), (800, 420), (832, 488), (502, 628)]
    dr.polygon(slash, fill=(56, 189, 248, 255))
    # Subtle dark bevel cut line separating upper & lower facet
    dr.line([(205, 512), (435, 512)], fill=(14, 20, 30, 255), width=26)
    return finish(im, "canyon")


def make_specialized():
    """Iconic Specialized racing 'S' ribbon emblem in vivid Specialized Red."""
    im, dr = new_canvas()
    rounded_badge(dr, (22, 14, 18, 248), (225, 29, 38, 255))

    # Crisp iconic Specialized racing 'S' built as two razor-sharp mirrored sweeping flame-hooks
    # meeting cleanly with a sleek diagonal lightning slash at the center!
    red = (235, 30, 40, 255)
    # Upper sweeping S-crest (curves left-down into diagonal center)
    upper = [
        (765, 225), (650, 178), (470, 185), (320, 252), (248, 355),
        (265, 458), (370, 520), (545, 558), (625, 598), (585, 505),
        (430, 458), (380, 405), (410, 332), (518, 292), (668, 282), (765, 225)
    ]
    dr.polygon(upper, fill=red)

    # Lower mirrored sweeping S-crest (curves right-up from diagonal center)
    lower = [
        (259, 799), (374, 846), (554, 839), (704, 772), (776, 669),
        (759, 566), (654, 504), (479, 466), (399, 426), (439, 519),
        (594, 566), (644, 619), (614, 692), (506, 732), (356, 742), (259, 799)
    ]
    dr.polygon(lower, fill=red)

    # Subtle crisp white specular speed accent along the central diagonal spine
    spine = [(412, 462), (455, 444), (612, 562), (569, 580)]
    dr.polygon(spine, fill=(255, 245, 246, 255))
    return finish(im, "specialized")


def make_wilier():
    """Iconic Wilier Triestina Alabarda (Trieste Halberd) crest in Italian Crimson & Gold."""
    im, dr = new_canvas()
    rounded_badge(dr, (28, 12, 16, 248), (239, 68, 68, 255))
    cx = S // 2
    # Crimson heraldic shield backdrop
    shield = [
        (cx - 295, 195), (cx + 295, 195), (cx + 280, 560),
        (cx + 185, 745), (cx, 865), (cx - 185, 745), (cx - 280, 560)
    ]
    dr.polygon(shield, fill=(185, 24, 34, 255), outline=(245, 200, 88, 255), width=18)

    # Iconic Trieste Alabarda (Halberd spearhead + curved side axe-wings + shaft!) in crisp white/gold
    gold = (252, 248, 238, 255)
    # Central spear shaft + needle point
    spear = [
        (cx, 240), (cx + 52, 415), (cx + 24, 435), (cx + 22, 795),
        (cx - 22, 795), (cx - 24, 435), (cx - 52, 415)
    ]
    dr.polygon(spear, fill=gold)
    # Left & Right curved halberd wings (Alabarda di San Sergio)
    for sgn in (-1, 1):
        wing = [
            (cx + sgn * 20, 445),
            (cx + sgn * 165, 390),
            (cx + sgn * 225, 495),
            (cx + sgn * 160, 615),
            (cx + sgn * 20, 555),
        ]
        dr.polygon(wing, fill=gold)
        # Inner cutout scallop for classic heraldic halberd curve
        dr.ellipse([cx + sgn * 110 - 46, 468, cx + sgn * 110 + 46, 540], fill=(185, 24, 34, 255))
    # Cross-guard collar bar
    dr.rounded_rectangle([cx - 105, 598, cx + 105, 640], radius=16, fill=(245, 200, 88, 255))
    return finish(im, "wilier")


def make_kinesis():
    """Iconic Kinesis UK bold slanted 'K' racing emblem in British amber-copper & white."""
    im, dr = new_canvas()
    rounded_badge(dr, (22, 18, 14, 248), (245, 158, 11, 255))
    # Bold forward-slanted industrial 'K' stem
    stem = [(265, 210), (415, 210), (345, 814), (195, 814)]
    dr.polygon(stem, fill=(248, 250, 252, 255))
    # Upper sweeping chevron arm of 'K' (vibrant amber-orange)
    arm_up = [(435, 520), (675, 210), (845, 210), (575, 525)]
    dr.polygon(arm_up, fill=(245, 158, 11, 255))
    # Lower kicking racing leg of 'K' (crisp white)
    arm_dn = [(430, 525), (568, 492), (825, 814), (645, 814)]
    dr.polygon(arm_dn, fill=(248, 250, 252, 255))
    # Subtle UK racing accent bar below
    dr.rounded_rectangle([195, 848, 825, 888], radius=12, fill=(245, 158, 11, 255))
    return finish(im, "kinesis")


def make_ribble():
    """Iconic Ribble Cycles sleek sliced italic aero 'R' badge with iridescent oil-slick accent."""
    im, dr = new_canvas()
    rounded_badge(dr, (14, 16, 22, 248), (236, 72, 153, 255))
    # Sleek forward-raked Ribble 'R' monogram (modern aero cut!)
    # Left angled pillar
    pillar = [(260, 215), (410, 215), (320, 805), (170, 805)]
    dr.polygon(pillar, fill=(246, 248, 252, 255))
    # Upper aero bowl (sliced cleanly with diagonal aero gap)
    bowl_outer = [
        (430, 215), (710, 215), (815, 285), (805, 445),
        (695, 540), (390, 540), (412, 420), (632, 420),
        (670, 380), (672, 335), (632, 315), (416, 315)
    ]
    dr.polygon(bowl_outer, fill=(246, 248, 252, 255))
    # Iconic iridescent oil-slick kicking aero leg (rose -> gold -> cyan gradient stripes!)
    leg_poly = [(470, 558), (648, 558), (828, 805), (642, 805)]
    # Paint gradient bands clipped to leg_poly
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).polygon(leg_poly, fill=255)
    grad = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gdr = ImageDraw.Draw(grad)
    cols = [(236, 118, 156, 255), (245, 200, 120, 255), (130, 225, 210, 255), (96, 195, 250, 255), (186, 130, 250, 255)]
    y0, y1 = 555, 810
    for y in range(y0, y1):
        t = (y - y0) / float(y1 - y0) * (len(cols) - 1)
        idx = min(len(cols) - 2, int(t))
        f = t - idx
        c = tuple(int(cols[idx][k] * (1 - f) + cols[idx + 1][k] * f) for k in range(4))
        gdr.line([(450, y), (840, y)], fill=c, width=1)
    im.paste(grad, (0, 0), mask)
    return finish(im, "ribble")


def make_veloscape():
    """Iconic Veloscape Works atelier crest: UCI-style 5-stripe rainbow + precision gold wheel."""
    im, dr = new_canvas()
    rounded_badge(dr, (16, 20, 32, 248), (167, 139, 250, 255))
    # 5 crisp Grand Tour rainbow stripes across the middle
    stripes = [
        (0, 133, 199, 255),    # Blue
        (225, 29, 72, 255),    # Red
        (18, 24, 34, 255),     # Black
        (250, 204, 21, 255),   # Yellow
        (22, 163, 74, 255),    # Green
    ]
    sy0 = 335
    sh = 72
    for i, col in enumerate(stripes):
        dr.rectangle([118, sy0 + i * sh, S - 118, sy0 + (i + 1) * sh], fill=col)
    # Central gold-ringed wheel & crisp 'VW' monogram
    cx, cy = S // 2, S // 2
    dr.ellipse([cx - 245, cy - 245, cx + 245, cy + 245], fill=(16, 22, 34, 250), outline=(247, 181, 56, 255), width=26)
    dr.ellipse([cx - 196, cy - 196, cx + 196, cy + 196], outline=(255, 255, 255, 95), width=8)
    # Crisp white 'V' speed-wing crest inside wheel
    v_poly = [
        (cx - 145, cy - 110), (cx - 65, cy - 110), (cx, cy + 55),
        (cx + 65, cy - 110), (cx + 145, cy - 110), (cx + 34, cy + 145), (cx - 34, cy + 145)
    ]
    dr.polygon(v_poly, fill=(248, 250, 255, 255))
    return finish(im, "veloscape")


def main():
    logos = [
        ("CANNONDALE", make_cannondale()),
        ("CANYON", make_canyon()),
        ("SPECIALIZED", make_specialized()),
        ("WILIER", make_wilier()),
        ("KINESIS UK", make_kinesis()),
        ("RIBBLE", make_ribble()),
        ("VELOSCAPE", make_veloscape()),
    ]
    # Contact sheet preview for verification
    W, H = 220, 260
    sheet = Image.new("RGB", (W * len(logos), H), (16, 24, 38))
    dr = ImageDraw.Draw(sheet)
    for i, (label, img) in enumerate(logos):
        thumb = img.resize((180, 180), Image.Resampling.LANCZOS)
        sheet.paste(thumb, (i * W + 20, 18), thumb)
        dr.text((i * W + 24, 214), label, fill=(240, 244, 250))
    out_sheet = r"C:\Users\cwest\.gemini\antigravity\brain\3418e992-6e6e-41ac-b066-91201c3d1f6d\shop_logos_sheet.png"
    sheet.save(out_sheet)
    print(f"Generated {len(logos)} logos -> {OUT_DIR}")
    print(f"Contact sheet -> {out_sheet}")


if __name__ == "__main__":
    main()
