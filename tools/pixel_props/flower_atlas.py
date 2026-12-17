# flower_atlas.py [--check <png>] : pack the chosen PixelLab wildflower candidates (flowers/cand/<folder>/<i>.png, made by
# flower_cands.py) into assets/textures_hd2d/country/flower_atlas.png + flowers.json for game_hd2d/scripts/hd_grass.gd.
#
# Each candidate is cut to its outline (alpha >= 128, then hard alpha) and keeps its own pixels (no resampling). A species
# has one real height: the median outline height of its picks is that many metres, so each cell gets texels-per-metre
# `ppm` (shorter candidates stay shorter plants). Alpha carries the petal mask for the shader: 200 = petal / flower head
# (hidden outside the flowering months), 254 = leaf / stem. Petals = not green (HSV hue outside 62-170 deg with some
# colour) or near white; dark texels with two or more petal neighbours (a poppy's black middle) count as petal too.
# flowers.json: {"cells": {"bluebell_0": [x, y, w, h, ppm], ...}, "flowers": {"bluebell_0": [f0, f1, mode], ...},
# "species": {"bluebell": ["bluebell_0", ...]}}; f0 .. f1 = flowering window in the game's season (0 = 1 March, 1 = 1 June,
# 2 = 1 September, 3 = 1 December); mode 0 = stems stay all year, 1 = the whole plant is above ground only round its
# flowering (bulbs: bluebell, daffodil, snowdrop, wild garlic), 2 = evergreen (gorse: no autumn straw colour).
import colorsys, json, os, sys
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(ROOT, "assets", "textures_hd2d", "country")

# name, candidate folder, picks, real height (m) of the median pick's outline, season window, mode
SPECIES = [
    ("bluebell", "bluebell24", [13, 18, 19, 33, 43, 45, 46, 52], 0.38, (0.45, 1.0), 1),
    ("primrose", "primrose", [0, 5, 16, 25, 34, 46, 56], 0.22, (0.0, 0.85), 0),
    ("snowdrop", "snowdrop", [5, 13, 24, 29, 33, 41, 46, 61], 0.22, (3.4, 4.0), 1),
    ("dandelion", "dandelion", [2, 5, 10, 12, 18, 39, 9, 32], 0.22, (0.3, 1.9), 0),
    ("daffodil", "daffodil", [16, 18, 20, 29, 30, 42, 49, 58], 0.38, (0.12, 0.65), 1),
    ("wildgarlic", "wildgarlic", [0, 2, 6, 24, 26, 32, 40, 54], 0.34, (0.35, 0.95), 1),
    ("campion", "campion", [1, 5, 16, 22, 34, 45, 48, 55], 0.62, (0.6, 2.0), 0),
    ("poppy", "poppy", [0, 6, 16, 22, 26, 45, 48, 60], 0.55, (1.0, 2.0), 0),
    ("cowparsley", "cowparsley", [0, 5, 9, 10, 15, 16, 21, 24], 1.0, (0.55, 1.25), 0),
    ("foxglove", "foxglove", [0, 2, 4, 6, 8, 10, 12, 14], 1.25, (1.0, 1.75), 0),
]
MORE = os.path.join(HERE, "flowers", "more_species.json")    # the later batch, same fields
if os.path.exists(MORE):
    SPECIES += [tuple(x) for x in json.load(open(MORE))]

W = 512
PAD = 1


def petal_mask(im, rule=None):
    """rule (optional, per species): {"hues": [[h0, h1], ...] deg, "vmin", "smin", "white": [vmin, smax]} = only
    texels inside one hue band with at least that value / saturation (or white enough) are petals (willowherb's red
    stems, meadowsweet's brown ones and gorse's olive spines are not)."""
    w, h = im.size
    px = im.load()
    pet = [[False] * w for _ in range(h)]
    dark = [[False] * w for _ in range(h)]
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a < 128:
                continue
            hh, s, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
            hd = hh * 360
            greenish = 62 <= hd <= 170 and s > 0.18
            white = v > 0.72 and s < 0.22
            if rule is not None:
                ok = any(a <= hd <= b for a, b in rule.get("hues", [])) and v >= rule.get("vmin", 0) and s >= rule.get("smin", 0)
                wr = rule.get("white")
                if wr and v >= wr[0] and s <= wr[1]:
                    ok = True
                pet[y][x] = ok
            elif v < 0.22:
                dark[y][x] = True
            elif white or (not greenish and s > 0.22):
                pet[y][x] = True
    # grow the petals over their own outline: a texel next to a petal that is not green (dark purple / red edges,
    # a poppy's black middle, a daisy's grey rim) is part of the flower (two passes)
    info = {}
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a >= 128:
                hh, s, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
                info[(x, y)] = (not (62 <= hh * 360 <= 170)) or s < 0.25
    for _ in range(2):
        add = []
        for (x, y), loose in info.items():
            if loose and not pet[y][x]:
                if any(0 <= x + dx < w and 0 <= y + dy < h and pet[y + dy][x + dx] for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                    add.append((x, y))
        for x, y in add:
            pet[y][x] = True
    return pet


def main():
    cells, flowers, species = {}, {}, {}
    sprites = []
    for sp in SPECIES:
        name, folder, picks, height, win, mode = sp[:6]
        rule = sp[6] if len(sp) > 6 else None
        ims = []
        for i in picks:
            p = os.path.join(HERE, "flowers", "cand", folder, "%02d.png" % i)
            if not os.path.exists(p):
                print("missing", p)
                continue
            im = Image.open(p).convert("RGBA")
            al = im.getchannel("A").point(lambda a: 255 if a >= 128 else 0)
            im.putalpha(al)
            bb = al.getbbox()
            if bb is None:
                continue
            ims.append(im.crop(bb))
        if not ims:
            continue
        hs = sorted(im.height for im in ims)
        ppm = hs[len(hs) // 2] / height
        species[name] = []
        for k, im in enumerate(ims):
            pet = petal_mask(im, rule)
            px = im.load()
            for y in range(im.height):
                for x in range(im.width):
                    r, g, b, a = px[x, y]
                    if a:
                        px[x, y] = (r, g, b, 200 if pet[y][x] else 254)
            cn = "%s_%d" % (name, k)
            sprites.append((cn, im))
            species[name].append(cn)
            flowers[cn] = [win[0], win[1], mode]
            cells[cn] = [0, 0, im.width, im.height, round(ppm, 2)]
        print("%-11s %d picks, %.0f texels/m, median %d px = %.2f m" % (name, len(ims), ppm, hs[len(hs) // 2], height))
    # shelf packing, tallest first
    order = sorted(sprites, key=lambda t: -t[1].height)
    x = y = shelf = 0
    pos = {}
    for cn, im in order:
        if x + im.width > W:
            x, y = 0, y + shelf + PAD
            shelf = 0
        pos[cn] = (x, y)
        x += im.width + PAD
        shelf = max(shelf, im.height)
    H = y + shelf
    atlas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    for cn, im in sprites:
        atlas.paste(im, pos[cn])
        cells[cn][0], cells[cn][1] = pos[cn]
    os.makedirs(OUT, exist_ok=True)
    atlas.save(os.path.join(OUT, "flower_atlas.png"))
    json.dump({"size": [W, H], "cells": cells, "flowers": flowers, "species": species}, open(os.path.join(OUT, "flowers.json"), "w"), indent=1)
    print("atlas %d x %d, %d cells, %d species -> %s" % (W, H, len(cells), len(species), OUT))
    if "--check" in sys.argv:
        chk = sys.argv[sys.argv.index("--check") + 1]
        bg = Image.new("RGBA", atlas.size, (118, 140, 96, 255))
        a2 = atlas.copy()
        bg.alpha_composite(a2)
        # second copy: petals hidden (out of season)
        b2 = Image.new("RGBA", atlas.size, (118, 140, 96, 255))
        a3 = atlas.copy()
        a3.putalpha(atlas.getchannel("A").point(lambda a: 255 if a == 254 else 0))
        b2.alpha_composite(a3)
        sheet = Image.new("RGBA", (W, H * 2 + 4), (30, 30, 30, 255))
        sheet.paste(bg, (0, 0))
        sheet.paste(b2, (0, H + 4))
        sheet.resize((sheet.width * 3, sheet.height * 3), Image.NEAREST).save(chk)
        print("check sheet", chk)


main()
