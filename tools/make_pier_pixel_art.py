"""Pixel-art dressed granite for the HD-2D piers and lighthouses (owner, 10 Dec 2026: "Add sandy beach and pier": Roker
Pier at the Coast to Coast's finish is big squared blocks of granite, its lighthouse banded red and white). Made in code:
courses of ashlar blocks 0.5 m high and 0.8-1.5 m long with dark 1-texel joints, each block its own tone with a few
flecks and a lighter top edge; a 6-colour pale grey palette that game_hd2d hd_pier.gd tints per part (deck, walls, the
lighthouse's bands) through the vertex colour. Seamless.

    .venv\\Scripts\\python.exe -I tools\\make_pier_pixel_art.py [--check <png>]

Writes assets/textures_hd2d/coast/pier_stone.png (96 x 96 texels = 4 m at 24 per metre)."""
import os
import sys

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "textures_hd2d", "coast")
PPM = 24
N = 96
COURSE = 12                                   # texels: 0.5 m
PAL = np.array([(222, 218, 210), (205, 200, 192), (188, 183, 175), (168, 163, 156), (146, 141, 135), (84, 80, 78)],
               np.float64)


def main():
    rng = np.random.default_rng(1210)
    tone = np.zeros((N, N))
    joint = np.zeros((N, N), bool)
    top = np.zeros((N, N), bool)
    for r in range(N // COURSE):
        y0 = r * COURSE
        x = int(rng.integers(0, 30))
        cuts = []
        while True:
            cuts.append(x % N)
            x += int(rng.integers(19, 37))   # 0.8-1.5 m
            if x - cuts[0] >= N - 12:
                break
        cuts = sorted(set(cuts))
        for k, c0 in enumerate(cuts):
            c1 = cuts[(k + 1) % len(cuts)] + (N if k + 1 == len(cuts) else 0)
            t = rng.normal(0.0, 0.55)
            for xx in range(c0, c1):
                tone[y0:y0 + COURSE, xx % N] = t
            joint[y0:y0 + COURSE, c0 % N] = True
        joint[y0, :] = True
        top[y0 + 1, :] = True
    grain = rng.random((N, N))
    shade = tone + 0.9 * (grain - 0.5) + np.where(top, 0.7, 0.0)
    q = np.quantile(shade, [0.18, 0.45, 0.72, 0.92])
    idx = 4 - np.searchsorted(q, shade)
    idx = np.clip(idx, 0, 4)
    idx[joint] = 5
    fl = rng.random((N, N)) < 0.025
    idx[fl & ~joint] = 4
    img = PAL[idx].astype(np.uint8)
    os.makedirs(OUT, exist_ok=True)
    Image.fromarray(img).save(os.path.join(OUT, "pier_stone.png"))
    print("written", os.path.join(OUT, "pier_stone.png"))
    if "--check" in sys.argv:
        out = sys.argv[sys.argv.index("--check") + 1]
        big = Image.new("RGB", (N * 2, N * 2))
        for i in range(2):
            for j in range(2):
                big.paste(Image.fromarray(img), (i * N, j * N))
        big.resize((N * 8, N * 8), Image.NEAREST).save(out)


if __name__ == "__main__":
    main()
