# tree_sprites.py [--check <png>] : cut the chosen PixelLab tree candidates (trees/cand/<folder>/NN.png, made by
# flower_cands.py <job> <name> <n> trees) to their outlines and write them, pixels unchanged, as
# assets/textures_hd2d/trees/<species>_<k>.png + trees.json for game_hd2d/scripts/hd_forestry.gd (conifer plantations and
# the Christmas tree farm). Each sprite's foot is the bottom of its outline (the game stands it there; height 1 unit).
# Larch also gets <name>_autumn.png (needles gold) and <name>_winter.png (a haze of twigs), and <name>_strip.png = summer |
# autumn | winter side by side with 1-texel gutters, which the game draws, picking the panel by the season.
# trees.json: {"sprites": {name: [w, h]}, "species": {species: [names]}, "seasonal": {name: panels in its strip}}.
import colorsys, json, os, sys
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(ROOT, "assets", "textures_hd2d", "trees")

# species, candidate folder, picks
SPECIES = [
    ("sitka", "sitka", [0, 2, 3]),
    ("norway", "norway", [0, 1, 2]),
    ("scots", "scots", [0, 1, 3]),
    ("larch", "larch", [0, 2, 3]),
    ("youngspruce", "youngspruce", [0, 2, 4, 8, 13]),
    ("fir2m", "fir2m", [0, 2, 4, 6, 9, 10, 12, 15]),
    ("fir1m", "fir1m", [4, 8, 13, 22, 26, 35, 49, 58]),
    ("netted", "netted", [2, 5, 6, 10]),
]
MORE = os.path.join(HERE, "trees", "more_species.json")     # later picks (stump, sign), same fields
if os.path.exists(MORE):
    SPECIES += [tuple(x) for x in json.load(open(MORE))]


def clean(im):
    """Hard alpha (>= 128), and lone opaque texels with no opaque 4-neighbour dropped (stray specks)."""
    im = im.convert("RGBA")
    im.putalpha(im.getchannel("A").point(lambda a: 255 if a >= 128 else 0))
    w, h = im.size
    px = im.load()
    drop = []
    for y in range(h):
        for x in range(w):
            if px[x, y][3] and not any(0 <= x + dx < w and 0 <= y + dy < h and px[x + dx, y + dy][3]
                                       for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                drop.append((x, y))
    for x, y in drop:
        px[x, y] = (0, 0, 0, 0)
    bb = im.getchannel("A").getbbox()
    return im.crop(bb) if bb else None


def is_needle(r, g, b):
    h, s, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
    return 68 <= h * 360 <= 170 and s > 0.25


def larch_season(im, which):
    """autumn: needle texels to a gold / amber ramp by their brightness. winter: a haze of purplish-brown twigs - the
    darker 40% of the needle texels (the shaded inside of each branch tier, so the tiers keep their drooping shape)
    stay as twig if at least two of their 8 neighbours are twig or wood (no lone specks), the rest go, and so do pale
    highlight texels. The winter picture keeps its size (a panel of the larch strip beside the summer one)."""
    out = im.copy()
    px = out.load()
    w, h = out.size
    if which == "autumn":
        gold = [(92, 52, 18), (150, 92, 26), (204, 140, 40), (236, 186, 72), (250, 222, 128)]
        for y in range(h):
            for x in range(w):
                r, g, b, a = px[x, y]
                if a and is_needle(r, g, b):
                    v = max(r, g, b) / 255
                    px[x, y] = gold[min(len(gold) - 1, int(v * len(gold) * 1.05))] + (255,)
        return out
    src = im.load()

    def needle(x, y):
        r, g, b, a = src[x, y]
        return bool(a) and (is_needle(r, g, b) or max(r, g, b) > 178)     # pale highlights count as needles

    vals = sorted(max(src[x, y][:3]) for y in range(h) for x in range(w) if needle(x, y))
    cut = vals[int(len(vals) * 0.30)] if vals else 0
    keep = set((x, y) for y in range(h) for x in range(w) if needle(x, y) and max(src[x, y][:3]) <= cut)

    def solid(x, y):
        if (x, y) in keep:
            return True
        return 0 <= x < w and 0 <= y < h and src[x, y][3] > 0 and not needle(x, y)

    keep = set(k for k in keep if sum(solid(k[0] + dx, k[1] + dy) for dx in (-1, 0, 1) for dy in (-1, 0, 1)
                                      if dx or dy) >= 2)
    for y in range(h):
        for x in range(w):
            if not needle(x, y):
                continue
            if (x, y) in keep:
                t = 0.85 + 0.25 * max(src[x, y][:3]) / 255
                c = (66, 56, 52) if (x * 73856093 ^ y * 19349663) % 100 < 60 else (86, 72, 62)
                px[x, y] = (int(c[0] * t), int(c[1] * t), int(c[2] * t), 255)
            else:
                px[x, y] = (0, 0, 0, 0)
    return out


def tame_orange(im):
    """Scots pine: PixelLab painted the upper trunk traffic-cone orange; real bark there is a softer copper (strong
    orange texels lose 35% of their colour and 8% of their brightness)."""
    out = im.copy()
    px = out.load()
    for y in range(out.height):
        for x in range(out.width):
            r, g, b, a = px[x, y]
            if not a:
                continue
            h, sat, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
            if h * 360 <= 40 and sat > 0.45:
                r2, g2, b2 = colorsys.hsv_to_rgb(h, sat * 0.65, v * 0.92)
                px[x, y] = (int(r2 * 255), int(g2 * 255), int(b2 * 255), a)
    return out


def strip(panels):
    """Same-size pictures side by side, each with a 1-texel clear gutter either side (sprite_tree.gdshader `panels`)."""
    w, h = panels[0].size
    out = Image.new("RGBA", ((w + 2) * len(panels), h), (0, 0, 0, 0))
    for k, im in enumerate(panels):
        out.paste(im, (k * (w + 2) + 1, 0))
    return out


def main():
    os.makedirs(OUT, exist_ok=True)
    sprites, species, seasonal = {}, {}, {}
    made = []
    for sp in SPECIES:
        name, folder, picks = sp[:3]
        species[name] = []
        for k, i in enumerate(picks):
            p = os.path.join(HERE, "trees", "cand", folder, "%02d.png" % i)
            if not os.path.exists(p):
                print("missing", p)
                continue
            im = clean(Image.open(p))
            if im is None:
                continue
            if name == "scots":
                im = tame_orange(im)
            cn = "%s_%d" % (name, k)
            im.save(os.path.join(OUT, cn + ".png"))
            sprites[cn] = [im.width, im.height]
            species[name].append(cn)
            made.append((cn, im))
            if name == "larch":
                # summer | autumn | winter in one strip: the shader picks the panel by the season
                panels = [im]
                for which in ("autumn", "winter"):
                    v = larch_season(im, which)
                    v.save(os.path.join(OUT, "%s_%s.png" % (cn, which)))
                    made.append(("%s_%s" % (cn, which), v))
                    panels.append(v)
                strip(panels).save(os.path.join(OUT, cn + "_strip.png"))
                seasonal[cn] = len(panels)
        print("%-12s %d sprites" % (name, len(species[name])))
    json.dump({"sprites": sprites, "species": species, "seasonal": seasonal}, open(os.path.join(OUT, "trees.json"), "w"), indent=1)
    print("%d sprites -> %s" % (len(sprites), OUT))
    if "--check" in sys.argv:
        chk = sys.argv[sys.argv.index("--check") + 1]
        k = 3
        hmax = max(im.height for _, im in made)
        W = sum(im.width * k + 6 for _, im in made) + 6
        sheet = Image.new("RGBA", (W, hmax * k + 12), (118, 140, 96, 255))
        x = 6
        for _, im in made:
            big = im.resize((im.width * k, im.height * k), Image.NEAREST)
            sheet.alpha_composite(big, (x, hmax * k + 6 - big.height))
            x += big.width + 6
        sheet.save(chk)
        print("check sheet", chk)


main()
