"""Veloscape HD-2D: house wall and roof textures from real photographs (ambientCG, CC0).

  .venv\\Scripts\\python.exe tools\\fetch_house_photos.py            (once: downloads the sets)
  .venv\\Scripts\\python.exe tools\\make_house_photo_textures.py [--check <png>]

Writes assets/textures/house_kit_photo/: wall_<n>.jpg + wall_<n>_n.jpg (normal map) for the house
kit's ten wall finishes, roof_<n>.jpg + roof_<n>_n.jpg for its five roofs (all 1024 x 1024), and
kit_photo.json with each layer's size in metres. Only the HD-2D game (game_hd2d, models.gd
_kit_material) reads this folder; the main game keeps assets/textures/house_kit.

Per layer:
- the photo's TRUE colours, scaled by one number to the brightness of the finish it replaces (the drawn
  wall_<n>.png / roof_<n>.png), so a dark Victorian brick stays darker than a buff one; the plain
  renders are also tinted (cream, grey);
- for brick and roof tiles the number of courses in the photo is counted (the strongest period of
  its row brightness) and the layer's size is set so ONE COURSE IS A WHOLE NUMBER OF TEXELS at the game's
  32 texels per metre (brick 3 texels = 94 mm, about 1.25x life size; roof tiles 5-7), so the courses
  never beat against the pixel grid;
- flipped top to bottom (the game's wall v runs UP the wall), the normal map's green channel inverted
  to match.
"""
import argparse
import json
import os

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "assets", "source", "house_photo")
OLD = os.path.join(ROOT, "assets", "textures", "house_kit")
OUT = os.path.join(ROOT, "assets", "textures", "house_kit_photo")
PPM = 32.0
SIZE = 1024

# layer: (set, kind, course texels or height in metres, tint or None)
WALLS = [
    ("Bricks085", "brick", 3, None),                      # 0 red brick
    ("Bricks094", "brick", 3, None),                      # 1 dark Victorian brick
    ("Bricks105", "brick", 3, None),                      # 2 buff brick
    ("Plaster003", "plain", 2.2, (1.0, 0.93, 0.76)),      # 3 cream render
    ("PaintedPlaster017", "plain", 1.6, None),            # 4 white render
    ("Gravel023", "plain", 0.9, (1.0, 0.97, 0.90)),       # 5 pebbledash
    ("Bricks084", "stone", 1.5, None),                    # 6 Cotswold stone
    ("Plaster001", "plain", 2.2, (0.66, 0.67, 0.69)),     # 7 grey render
    ("Bricks060", "brick", 3, None),                      # 8 whitewashed (painted brick)
    ("Bricks102", "stone", 1.5, None),                    # 9 gritstone rubble
]
ROOFS = [
    ("RoofingTiles012A", "tile", 5, None),                # 0 red clay tile
    ("RoofingTiles015C", "tile", 5, None),                # 1 brown tile
    ("RoofingTiles013A", "tile", 6, None),                # 2 slate
    ("RoofingTiles015A", "tile", 6, None),                # 3 grey concrete tile
    ("RoofingTiles003", "tile", 6, (1.08, 1.0, 0.86)),    # 4 stone slates
]


# counted by eye where the automatic count is fooled (013A: broad light and dark bands across the photo)
ROWS = {"RoofingTiles013A": 13}


def lin(a):
    a = a.astype(np.float64) / 255.0
    return np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)


def srgb(a):
    a = np.clip(a, 0.0, 1.0)
    return (np.where(a <= 0.0031308, a * 12.92, 1.055 * a ** (1 / 2.4) - 0.055) * 255.0 + 0.5).astype(np.uint8)


def lum(a):
    return float((lin(a)[..., :3] @ np.array([0.2126, 0.7152, 0.0722])).mean())


def courses(img):
    """How many courses run across the photo's height: the lowest strong period of its row brightness."""
    g = np.asarray(img.convert("L"), dtype=np.float64)
    prof = g.mean(axis=1)
    prof -= prof.mean()
    mag = np.abs(np.fft.rfft(prof))
    lo, hi = 4, min(80, len(mag) - 1)
    peak = mag[lo:hi].max()
    for f in range(lo, hi):
        if mag[f] >= 0.6 * peak:
            return f
    return lo


def build(prefix, idx, spec, sizes, sheet):
    aid, kind, val, tint = spec
    col = Image.open(os.path.join(SRC, f"{aid}_Color.jpg")).convert("RGB")
    nrm = Image.open(os.path.join(SRC, f"{aid}_NormalGL.jpg")).convert("RGB")
    aspect = col.width / col.height
    note = ""
    if kind in ("brick", "tile"):
        n = ROWS.get(aid, courses(col))
        ty = n * float(val) / PPM
        note = f"{n} courses x {val} texels"
    else:
        ty = float(val)
    tx = ty * aspect
    a = lin(np.asarray(col.resize((SIZE, SIZE), Image.LANCZOS)))
    if tint is not None:
        a = a * np.array(tint)
    old = os.path.join(OLD, f"{prefix}_{idx}.png")
    if os.path.exists(old):
        target = lum(np.asarray(Image.open(old).convert("RGB")))
        mine = float((a @ np.array([0.2126, 0.7152, 0.0722])).mean())
        k = float(np.clip(target / max(mine, 1e-4), 0.55, 1.6))
        a = a * k
        note += f", brightness x{k:.2f}"
    out_c = Image.fromarray(srgb(a)).transpose(Image.FLIP_TOP_BOTTOM)
    na = np.asarray(nrm.resize((SIZE, SIZE), Image.LANCZOS)).copy()
    na[..., 1] = 255 - na[..., 1]
    out_n = Image.fromarray(na).transpose(Image.FLIP_TOP_BOTTOM)
    out_c.save(os.path.join(OUT, f"{prefix}_{idx}.jpg"), quality=93)
    out_n.save(os.path.join(OUT, f"{prefix}_{idx}_n.jpg"), quality=93)
    sizes.append([round(tx, 4), round(ty, 4)])
    sheet.append(out_c.transpose(Image.FLIP_TOP_BOTTOM).resize((256, 256), Image.LANCZOS))
    print(f"  {prefix}_{idx}: {aid} {tx:.2f} x {ty:.2f} m  {note}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", help="write a contact sheet of the layers here")
    a = ap.parse_args()
    os.makedirs(OUT, exist_ok=True)
    wall_sizes, roof_sizes, sheet = [], [], []
    for i, spec in enumerate(WALLS):
        build("wall", i, spec, wall_sizes, sheet)
    for i, spec in enumerate(ROOFS):
        build("roof", i, spec, roof_sizes, sheet)
    json.dump({"ppm": PPM, "wall_tile": wall_sizes, "roof_tile": roof_sizes,
               "walls": [w[0] for w in WALLS], "roofs": [r[0] for r in ROOFS]},
              open(os.path.join(OUT, "kit_photo.json"), "w"), indent=1)
    if a.check:
        s = Image.new("RGB", (256 * 5, 256 * 3))
        for k, im in enumerate(sheet):
            s.paste(im, ((k % 5) * 256, (k // 5) * 256))
        s.save(a.check)
    print("wrote", OUT)


if __name__ == "__main__":
    main()
