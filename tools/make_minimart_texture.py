"""Texture atlas for the mini mart models (owner, 15 Nov 2026: "add a model to add mini mart in sub
urban areas, with a car park in front", with a photo of a small UK convenience store: stone end piers,
dark grey board fascia with the shop's name, a full-width glass shop front with an ATM in a grey panel,
window posters and a big fruit graphic). Generic signage only - no real shop's name or logo.

    python tools/make_minimart_texture.py --variant stone|brick --out <file.png>

Writes one 2048 x 2048 atlas per look and tools/blender/minimart_layout.json (the pixel rectangle of
every region, read by tools/blender/mini_mart.py when it maps the faces). The regions:
  fascia    the sign band, 15.2 x 1.4 m: boards, the shop's name, a basket logo, a tagline
  front     the shop front, 15.2 x 3.0 m: ATM panel, sliding doors, display windows with shelves of
            goods, posters, a fruit graphic and a price roundel, the transom and stall riser
  stone / brick   a 1.6 m tile for the piers and side walls; cladding  a 1.6 m tile of boards
  carpark   17 x 10.8 m: tarmac, five bays nose-in to the shop (one disabled bay), an arrow
  paving    a 4 x 1 m tile of concrete flags (the strip in front of the shop)
  small cells: roof felt, concrete (kerbs), galvanised metal, dark grey, black, the corner sign
  plate, car bodies (red, blue, silver), car glass, tyre, car lights, A-board face, litter bin.
"""
import argparse
import json
import math
import random
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
SIZE = 2048
LAYOUT = {
    "fascia": [0, 0, 2048, 188],
    "front": [0, 188, 2048, 592],
    "stone": [0, 596, 512, 1108],
    "carpark": [512, 596, 1536, 1246],
    "paving": [1536, 596, 2048, 724],
    "roof": [1536, 724, 1792, 980],
    "concrete": [1792, 724, 2048, 852],
    "metal": [1792, 852, 2048, 980],
    "dark": [1536, 980, 1664, 1108],
    "black": [1664, 980, 1792, 1108],
    "sign_plate": [1792, 980, 2048, 1236],
    "car_red": [0, 1253, 128, 1381],
    "car_blue": [128, 1253, 256, 1381],
    "car_silver": [256, 1253, 384, 1381],
    "car_glass": [384, 1253, 512, 1381],
    "tyre": [512, 1253, 640, 1381],
    "car_light": [640, 1253, 768, 1381],
    "aboard": [768, 1253, 1024, 1637],
    "bin": [1024, 1253, 1152, 1381],
    "cladding": [0, 1640, 512, 2048],
    "back_wall": [512, 1640, 1024, 2048],
}
LOOKS = {
    "stone": {"wall": (186, 166, 130), "mortar": (150, 136, 108), "board": (84, 88, 100), "sign": (96, 196, 206),
              "name": "MINI MART", "tag": "Welcome to your local Mini Mart", "frame": (70, 74, 82), "brick": False},
    "brick": {"wall": (146, 66, 46), "mortar": (178, 168, 150), "board": (34, 72, 56), "sign": (238, 228, 196),
              "name": "MINI MARKET", "tag": "Fresh food  -  Groceries  -  Off licence", "frame": (40, 44, 48), "brick": True},
}


def font(size, condensed=True):
    for p in ([ROOT / "game_hd2d" / "fonts" / "BarlowCondensed-ExtraBold.ttf"] if condensed else []) + [
            Path("C:/Windows/Fonts/arialbd.ttf"), ROOT / "game_hd2d" / "fonts" / "Inter-Variable.ttf"]:
        try:
            return ImageFont.truetype(str(p), size)
        except OSError:
            continue
    return ImageFont.load_default()


def noise_fill(img, box, rgb, amount, rng, speck=0.0):
    x0, y0, x1, y1 = box
    px = img.load()
    for y in range(y0, y1):
        for x in range(x0, x1):
            n = rng.uniform(-amount, amount)
            if speck and rng.random() < speck:
                n += rng.choice((-1, 1)) * rng.uniform(15, 35)
            px[x, y] = tuple(max(0, min(255, int(c + n))) for c in rgb)


def boards(img, box, rgb, rng, step=18):
    """Vertical tongue-and-groove cladding boards."""
    d = ImageDraw.Draw(img)
    x0, y0, x1, y1 = box
    noise_fill(img, box, rgb, 4, rng)
    for x in range(x0, x1, step):
        k = rng.uniform(0.92, 1.06)
        d.rectangle([x + 1, y0, x + step - 2, y1], fill=tuple(int(c * k) for c in rgb))
        d.line([x, y0, x, y1], fill=tuple(int(c * 0.62) for c in rgb), width=2)
        d.line([x + 2, y0, x + 2, y1], fill=tuple(min(255, int(c * 1.18)) for c in rgb), width=1)


def masonry(img, box, look, rng, rows=8, cols=3):
    """Ashlar stone blocks (stone look) or Flemish-ish brick courses (brick look), seamless."""
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    d = ImageDraw.Draw(img)
    d.rectangle(box, fill=look["mortar"])
    if look["brick"]:
        rows, cols = 24, 7
    rh = h / rows
    for r in range(rows):
        off = (0.5 if r % 2 else 0.0)
        for c in range(-1, cols + 1):
            bx0 = x0 + (c + off) * w / cols
            bx1 = bx0 + w / cols
            g = 3 if look["brick"] else 5
            k = rng.uniform(0.82, 1.12)
            col = tuple(max(0, min(255, int(v * k))) for v in look["wall"])
            rect = [max(x0, bx0 + g / 2), y0 + r * rh + g / 2, min(x1, bx1 - g / 2), y0 + (r + 1) * rh - g / 2]
            if rect[2] > rect[0]:
                d.rectangle(rect, fill=col)
    px = img.load()
    for y in range(y0, y1):
        for x in range(x0, x1):
            n = rng.uniform(-9, 9)
            p = px[x, y]
            px[x, y] = tuple(max(0, min(255, int(v + n))) for v in p)


def basket_logo(d, cx, cy, r, col, bg):
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=col)
    w = r * 1.1
    d.polygon([(cx - w * 0.62, cy - r * 0.18), (cx + w * 0.62, cy - r * 0.18), (cx + w * 0.45, cy + r * 0.5),
               (cx - w * 0.45, cy + r * 0.5)], fill=bg)
    d.arc([cx - w * 0.45, cy - r * 0.75, cx + w * 0.45, cy + r * 0.3], 200, 340, fill=bg, width=max(2, int(r * 0.12)))
    for k in (-0.25, 0.0, 0.25):
        d.line([cx + w * k, cy - r * 0.05, cx + w * k * 0.8, cy + r * 0.4], fill=col, width=max(1, int(r * 0.07)))


def draw_fascia(img, look, rng):
    x0, y0, x1, y1 = LAYOUT["fascia"]
    boards(img, (x0, y0, x1, y1), look["board"], rng, step=16)
    d = ImageDraw.Draw(img)
    h = y1 - y0
    d.rectangle([x0, y1 - 6, x1, y1], fill=tuple(int(c * 0.5) for c in look["board"]))      # drip edge
    basket_logo(d, x0 + 330, y0 + h // 2, int(h * 0.36), look["sign"], look["board"])
    f = font(int(h * 0.62))
    d.text((x0 + 420, y0 + h * 0.18), look["name"], font=f, fill=look["sign"])
    f2 = font(int(h * 0.25), condensed=False)
    tw = d.textlength(look["tag"], font=f2)
    d.text((x1 - tw - 260, y0 + h * 0.38), look["tag"], font=f2, fill=(236, 238, 240))


def shelf_bay(img, box, rng):
    """Shop interior through glass: back wall, shelves of colourful goods, ceiling lights."""
    d = ImageDraw.Draw(img)
    x0, y0, x1, y1 = box
    d.rectangle(box, fill=(52, 56, 60))
    h = y1 - y0
    d.rectangle([x0, y0, x1, y0 + h * 0.14], fill=(214, 216, 210))           # lit ceiling
    for x in range(int(x0) + 30, int(x1), 120):
        d.rectangle([x, y0 + h * 0.03, x + 70, y0 + h * 0.07], fill=(252, 252, 240))
    shelf_top = y0 + h * 0.22
    rows = 5
    for r in range(rows):
        sy = shelf_top + r * (h * 0.72) / rows
        d.rectangle([x0, sy + (h * 0.72) / rows - 6, x1, sy + (h * 0.72) / rows], fill=(160, 162, 166))
        x = x0 + rng.uniform(0, 8)
        while x < x1:
            w = rng.uniform(8, 22)
            hh = rng.uniform(0.45, 0.85) * (h * 0.72) / rows
            col = rng.choice([(196, 40, 36), (232, 196, 40), (40, 96, 180), (240, 240, 236), (60, 150, 70),
                              (220, 120, 30), (120, 60, 140), (30, 30, 30), (200, 60, 120)])
            k = rng.uniform(0.7, 1.0)
            d.rectangle([x, sy + (h * 0.72) / rows - 6 - hh, x + w - 2, sy + (h * 0.72) / rows - 6],
                        fill=tuple(int(c * k) for c in col))
            x += w
    d.rectangle([x0, y1 - h * 0.06, x1, y1], fill=(170, 168, 160))           # floor


def glass_sheen(img, box):
    """Reflections on the glass: diagonal light streaks and a cool tint."""
    x0, y0, x1, y1 = [int(v) for v in box]
    over = Image.new("RGBA", (x1 - x0, y1 - y0), (150, 180, 200, 38))
    d = ImageDraw.Draw(over)
    w, h = x1 - x0, y1 - y0
    for k in range(0, w + h, 260):
        d.polygon([(k, 0), (k + 70, 0), (k + 70 - h * 0.6, h), (k - h * 0.6, h)], fill=(255, 255, 255, 34))
    base = img.crop((x0, y0, x1, y1)).convert("RGBA")
    img.paste(Image.alpha_composite(base, over).convert("RGB"), (x0, y0))


def draw_front(img, look, rng):
    x0, y0, x1, y1 = LAYOUT["front"]
    W, H = x1 - x0, y1 - y0
    m = W / 15.2                                   # px per metre
    d = ImageDraw.Draw(img)
    fr = look["frame"]
    d.rectangle([x0, y0, x1, y1], fill=fr)
    riser = y1 - 0.18 * m
    transom = y0 + 0.55 * m                       # 3.0 m tall: glazing from 0.18 to 2.45 m, transom panel above
    # ATM panel (left 1.6 m)
    ax1 = x0 + 1.6 * m
    d.rectangle([x0, y0, ax1, y1], fill=(76, 82, 92))
    atm = [x0 + 0.35 * m, y0 + 1.05 * m, x0 + 1.25 * m, y0 + 2.25 * m]
    d.rectangle(atm, fill=(200, 204, 206))
    d.rectangle([atm[0], atm[1], atm[2], atm[1] + 0.22 * m], fill=(40, 150, 200))
    d.rectangle([atm[0] + 0.15 * m, atm[1] + 0.32 * m, atm[2] - 0.15 * m, atm[1] + 0.62 * m], fill=(30, 50, 70))
    for r in range(4):
        for c in range(3):
            kx = atm[0] + 0.28 * m + c * 0.12 * m
            ky = atm[1] + 0.72 * m + r * 0.09 * m
            d.rectangle([kx, ky, kx + 0.08 * m, ky + 0.06 * m], fill=(90, 94, 98))
    d.text((atm[0] + 0.1 * m, atm[1] + 0.03 * m), "CASH MACHINE", font=font(int(0.13 * m), False), fill=(255, 255, 255))
    # door bay (1.6 - 4.2 m): frame and two leaves with the shop seen through them
    dx0, dx1 = ax1 + 0.1 * m, ax1 + 2.6 * m
    shelf_bay(img, (dx0, transom, dx1, riser), rng)
    d = ImageDraw.Draw(img)
    d.rectangle([dx0, y0, dx1, transom], fill=(46, 48, 52))
    for xx in (dx0, (dx0 + dx1) / 2, dx1):
        d.rectangle([xx - 6, transom, xx + 6, y1], fill=fr)
    for xx in range(int(dx0) + 10, int(dx1) - 10, 26):                 # dot manifestation at eye level
        d.ellipse([xx, transom + 0.9 * m, xx + 10, transom + 0.9 * m + 10], fill=(220, 224, 228))
    glass_sheen(img, (dx0 + 6, transom, dx1 - 6, y1))
    d = ImageDraw.Draw(img)
    # display windows (4.3 - 15.2 m) in three bays
    wx0 = dx1 + 0.1 * m
    bays = 3
    bw = (x1 - wx0) / bays
    for b in range(bays):
        bx0 = wx0 + b * bw + 6
        bx1 = wx0 + (b + 1) * bw - 6
        shelf_bay(img, (bx0, transom, bx1, riser), rng)
        d = ImageDraw.Draw(img)
        # posters stuck in the glass
        for k in range(rng.randint(2, 4)):
            px0 = bx0 + rng.uniform(0.2, 0.75) * (bx1 - bx0)
            py0 = transom + rng.uniform(0.1, 0.45) * (riser - transom)
            pw, ph = 0.42 * m, 0.6 * m
            d.rectangle([px0, py0, px0 + pw, py0 + ph], fill=(244, 244, 240))
            d.rectangle([px0 + 6, py0 + 6, px0 + pw - 6, py0 + ph * 0.3], fill=rng.choice([(40, 120, 190), (200, 40, 40), (40, 150, 80)]))
            for li in range(4):
                d.line([px0 + 8, py0 + ph * (0.42 + li * 0.13), px0 + pw - 8, py0 + ph * (0.42 + li * 0.13)], fill=(150, 150, 150), width=3)
        if b == 1:
            # a round "GREAT VALUE" price roundel
            cx, cy, r = bx0 + 0.35 * (bx1 - bx0), riser - 0.7 * m, 0.32 * m
            d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(206, 30, 36))
            fv = font(int(0.16 * m))
            for i, word in enumerate(("GREAT", "VALUE")):
                tw = d.textlength(word, font=fv)
                d.text((cx - tw / 2, cy - 0.2 * m + i * 0.17 * m), word, font=fv, fill=(255, 255, 255))
        if b == bays - 1:
            # the fruit graphic: a stack of red apples over the lower half of the end window
            ay0 = transom + 0.35 * (riser - transom)
            for k in range(26):
                ax = bx0 + 0.25 * (bx1 - bx0) + rng.uniform(0, 0.75) * (bx1 - bx0)
                ay = ay0 + rng.uniform(0, 1) * (riser - ay0)
                r = rng.uniform(0.17, 0.26) * m
                d.ellipse([ax - r, ay - r, ax + r, ay + r], fill=rng.choice([(196, 40, 30), (214, 70, 34), (176, 30, 30), (226, 120, 40)]))
                d.ellipse([ax - r * 0.55, ay - r * 0.7, ax - r * 0.1, ay - r * 0.3], fill=(240, 160, 130))
        glass_sheen(img, (bx0, transom, bx1, riser))
        d = ImageDraw.Draw(img)
        d.rectangle([bx1, y0, bx1 + 12, y1], fill=fr)                # mullion
    # transom panel and stall riser
    d.rectangle([wx0, y0, x1, transom], fill=(44, 46, 52))
    d.line([x0, transom, x1, transom], fill=(30, 30, 34), width=6)
    d.rectangle([ax1, riser, x1, y1], fill=(54, 56, 60))


def draw_carpark(img, rng):
    x0, y0, x1, y1 = LAYOUT["carpark"]
    W, H = x1 - x0, y1 - y0
    m = W / 17.0
    noise_fill(img, (x0, y0, x1, y1), (62, 62, 64), 10, rng, speck=0.04)
    d = ImageDraw.Draw(img)
    # Image top = the shop end (y = 10.8 m in the model), bottom = the road end (y = 0).
    bay_len, bay_w = 4.8, 2.5
    nb = 5
    span = nb * bay_w
    bx = x0 + (W - span * m) / 2
    for k in range(nb + 1):
        xx = bx + k * bay_w * m
        d.rectangle([xx - 4, y0, xx + 4, y0 + bay_len * m], fill=(232, 232, 226))
    d.rectangle([bx - 4, y0 + bay_len * m - 4, bx + span * m + 4, y0 + bay_len * m + 4], fill=(232, 232, 226))
    # the disabled bay (first): yellow hatching beside it and a wheelchair sign in it
    dx0 = bx
    cx, cy = dx0 + bay_w * m / 2, y0 + bay_len * m * 0.55
    d.rectangle([cx - 0.55 * m, cy - 0.55 * m, cx + 0.55 * m, cy + 0.55 * m], outline=(232, 232, 226), width=6)
    d.ellipse([cx - 0.08 * m, cy - 0.45 * m, cx + 0.08 * m, cy - 0.29 * m], fill=(232, 232, 226))
    d.line([cx, cy - 0.27 * m, cx, cy + 0.05 * m], fill=(232, 232, 226), width=10)
    d.arc([cx - 0.3 * m, cy - 0.15 * m, cx + 0.3 * m, cy + 0.45 * m], 30, 300, fill=(232, 232, 226), width=8)
    # arrow down the aisle and a "SLOW" at the entrance
    ay = y0 + (bay_len + 3.0) * m
    d.polygon([(x0 + W * 0.3, ay), (x0 + W * 0.5, ay), (x0 + W * 0.5, ay - 0.3 * m), (x0 + W * 0.6, ay + 0.2 * m),
               (x0 + W * 0.5, ay + 0.7 * m), (x0 + W * 0.5, ay + 0.4 * m), (x0 + W * 0.3, ay + 0.4 * m)], fill=(232, 232, 226))
    fs = font(int(0.9 * m))
    d.text((x0 + W * 0.42, y1 - 1.8 * m), "SLOW", font=fs, fill=(232, 232, 226))
    # oil stains in the bays
    for k in range(nb):
        sx = bx + (k + 0.5) * bay_w * m
        d.ellipse([sx - 0.35 * m, y0 + 1.4 * m, sx + 0.35 * m, y0 + 2.1 * m], fill=(44, 44, 46))


def draw_paving(img, rng):
    x0, y0, x1, y1 = LAYOUT["paving"]
    d = ImageDraw.Draw(img)
    noise_fill(img, (x0, y0, x1, y1), (168, 166, 160), 8, rng, speck=0.05)
    fw = (x1 - x0) / 6
    for k in range(7):
        d.line([x0 + k * fw, y0, x0 + k * fw, y1], fill=(118, 116, 110), width=3)
    d.line([x0, (y0 + y1) // 2, x1, (y0 + y1) // 2], fill=(118, 116, 110), width=3)


def draw_cells(img, look, rng):
    d = ImageDraw.Draw(img)
    noise_fill(img, LAYOUT["roof"], (64, 64, 66), 8, rng, speck=0.08)
    noise_fill(img, LAYOUT["concrete"], (176, 172, 164), 9, rng, speck=0.1)
    noise_fill(img, LAYOUT["metal"], (168, 172, 174), 6, rng)
    noise_fill(img, LAYOUT["dark"], (60, 62, 68), 4, rng)
    noise_fill(img, LAYOUT["black"], (22, 22, 24), 3, rng)
    for name, rgb in (("car_red", (170, 28, 30)), ("car_blue", (34, 70, 140)), ("car_silver", (178, 182, 186)),
                      ("car_glass", (30, 38, 46)), ("tyre", (26, 26, 28)), ("car_light", (236, 232, 210)),
                      ("bin", (36, 66, 44))):
        noise_fill(img, LAYOUT[name], rgb, 4, rng)
    # corner sign plate: the logo on the board colour
    x0, y0, x1, y1 = LAYOUT["sign_plate"]
    d.rectangle([x0, y0, x1, y1], fill=look["board"])
    basket_logo(d, (x0 + x1) // 2, (y0 + y1) // 2, int((x1 - x0) * 0.36), look["sign"], look["board"])
    # A-board face
    x0, y0, x1, y1 = LAYOUT["aboard"]
    d.rectangle([x0, y0, x1, y1], fill=(30, 32, 36))
    d.rectangle([x0 + 14, y0 + 14, x1 - 14, y1 - 14], fill=(236, 238, 240))
    d.rectangle([x0 + 14, y0 + 14, x1 - 14, y0 + 110], fill=look["board"])
    basket_logo(d, (x0 + x1) // 2, y0 + 62, 38, look["sign"], look["board"])
    fa = font(46)
    for i, line in enumerate(("OPEN", "7am - 10pm", "Fresh bread", "Hot drinks")):
        tw = d.textlength(line, font=fa)
        d.text(((x0 + x1) / 2 - tw / 2, y0 + 130 + i * 58), line, font=fa, fill=(40, 44, 50))
    boards(img, LAYOUT["cladding"], look["board"], rng, step=32)
    masonry(img, LAYOUT["stone"], look, rng)
    masonry(img, LAYOUT["back_wall"], look, rng)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--variant", default="stone", choices=sorted(LOOKS))
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    rng = random.Random(41 if args.variant == "stone" else 59)
    look = LOOKS[args.variant]
    img = Image.new("RGB", (SIZE, SIZE), (128, 128, 128))
    draw_fascia(img, look, rng)
    draw_front(img, look, rng)
    draw_carpark(img, rng)
    draw_paving(img, rng)
    draw_cells(img, look, rng)
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    img.save(args.out)
    lay = ROOT / "tools" / "blender" / "minimart_layout.json"
    json.dump({"size": SIZE, "regions": LAYOUT}, open(lay, "w"), indent=1)
    print("wrote", args.out, "and", lay)


if __name__ == "__main__":
    main()
