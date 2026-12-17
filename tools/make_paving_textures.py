"""Photo materials for pavements and kerbs (game/scripts/road.gd, shaders/pavement.gdshader; owner,
16 Nov 2026: "move on to pavement and curbs. realistic, multiple textures").

    python tools/make_paving_textures.py

Turns the photographed ambientCG sets in assets/source/paving (tools/fetch_paving.py) into the game's
paving layers, assets/textures/paving/:
  surf_<n>.jpg      colour, 1024 px, seamless
  surf_<n>_nr.png   R, G = normal map x, y (OpenGL), B = roughness, A = ambient occlusion
  paving.json       per layer: name, metres per repeat, whether it is a kerb material

Layers 0-5 are footway surfaces, 6-7 kerb / edging materials. Each photo is brought to the brightness
and colour that material has on a dry British street (the scans vary: one flag set is dark blue-grey,
the brown blocks nearly black), keeping its own detail.
"""
import json
import os

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "assets", "source", "paving")
OUT = os.path.join(ROOT, "assets", "textures", "paving")

# name, source set, metres per repeat, target mean colour (sRGB 0-255), saturation kept (0 grey .. 1),
# contrast, kerb material?
LAYERS = [
    ("tarmac", "Asphalt023S", 1.25, (104, 104, 106), 0.5, 1.0, False),            # bitmac footway
    ("flags_grey", "PavingStones112", 2.25, (146, 146, 141), 0.7, 1.0, False),    # weathered 450 mm concrete flags
    ("flags_pale", "PavingStones029", 2.4, (160, 158, 152), 0.25, 1.1, False),    # newer 600 mm flags
    ("block_red", "PavingStones118", 1.75, (150, 104, 88), 0.9, 1.0, False),      # herringbone clay / concrete blocks
    ("block_brown", "PavingStones085", 1.5, (124, 98, 88), 0.8, 0.9, False),      # old brindle blocks, moss in the joints
    ("stone", "PavingStones077", 2.6, (152, 144, 126), 0.8, 1.0, False),          # random-coursed stone flags (York stone)
    ("kerb_concrete", "Concrete049", 1.1, (150, 148, 143), 0.35, 0.8, True),      # precast concrete kerb, exposed aggregate
    ("kerb_granite", "Concrete049", 0.6, (170, 170, 170), 0.0, 1.25, True),       # silver-grey granite kerb
]


def load(set_id, kind, mode):
    p = os.path.join(SRC, f"{set_id}_{kind}.jpg")
    if not os.path.exists(p):
        return None
    return np.asarray(Image.open(p).convert(mode).resize((1024, 1024), Image.LANCZOS), np.float32)


def main():
    os.makedirs(OUT, exist_ok=True)
    meta = []
    for n, (name, src, tile, target, sat, contrast, kerb) in enumerate(LAYERS):
        col = load(src, "Color", "RGB")
        grey = col.mean(2, keepdims=True)
        col = grey + (col - grey) * sat
        mean = col.reshape(-1, 3).mean(0)
        col = (col - mean) * contrast + mean
        col = col * (np.array(target, np.float32) / np.maximum(col.reshape(-1, 3).mean(0), 1.0))
        Image.fromarray(np.clip(col, 0, 255).astype(np.uint8), "RGB").save(os.path.join(OUT, f"surf_{n}.jpg"), quality=93)
        nrm = load(src, "NormalGL", "RGB")
        rough = load(src, "Roughness", "L")
        ao = load(src, "AmbientOcclusion", "L")
        if ao is None:
            ao = np.full((1024, 1024), 255.0, np.float32)
        nr = np.dstack([nrm[:, :, 0], nrm[:, :, 1], rough, ao])
        Image.fromarray(np.clip(nr, 0, 255).astype(np.uint8), "RGBA").save(os.path.join(OUT, f"surf_{n}_nr.png"))
        meta.append({"name": name, "tile": tile, "kerb": kerb, "source": src})
        print(f"{n} {name:14s} <- {src:16s} {tile} m, mean {np.round(col.reshape(-1, 3).mean(0)).astype(int)}, rough {rough.mean() / 255:.2f}")
    with open(os.path.join(OUT, "paving.json"), "w", encoding="utf-8") as f:
        json.dump({"layers": meta}, f, indent=1)


if __name__ == "__main__":
    main()
