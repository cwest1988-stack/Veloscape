"""Veloscape HD-2D: pixel-art road surfaces (owner, 3 Dec 2026: "add in a lot more road textures.. new tarmac,
gravelly tarmac, dirt gravel for narrow countryside lanes, roads with gravel at edges, roads that have signs of
previous road works").

  .venv\Scripts\python.exe -I tools\make_road_pixel_art.py [--check <png>] [--ppm 32 [--out-suffix 32]]

Writes assets/textures_px<suffix>/road/road_<n>.png (3 m tiles, 72 texels at 24 / m, authored texel by texel
like make_pixel_art.py's tarmac: no photo is cut up) + roads.json. game_hd2d road.gd puts them in one texture
array; road.gdshader picks a layer per stretch of road (road.gd _surface_styles):
  0 worn tarmac (the installed asphalt tile, unchanged)   1 new tarmac (near black, smooth)
  2 gravelly tarmac (surface dressing: pale chippings)     3 dirt and gravel (compacted earth with stones)
  4 loose gravel (swept to the edges / the crown)          5 old faded tarmac (pale, exposed stone)
  6 repair tarmac (reinstatement patches)                  7 fresh repair (the newest, darkest patches)
"""
import argparse
import json
import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_pixel_art as mp  # noqa: E402

SIZE_M = 3.0
NAMES = ["worn", "new", "gravelly", "dirt", "loose_gravel", "old", "repair", "fresh_repair"]


def agg(n, pal, rng, chips, pits, shade, light, extra=(), detail=None, cl=2):
    """An aggregate surface: pal = (pit, shade, base, light, chip) + one colour per `extra` (share, colour)."""
    d = detail if detail is not None else rng.random((n, n))
    d = 0.8 * d + 0.2 * rng.random((n, n))
    idx = np.full((n, n), 2)
    c = mp.pick_sparse(d + rng.random((n, n)) * 0.05, chips, cl)
    p = mp.pick_sparse(1.0 - d + rng.random((n, n)) * 0.05, pits, cl, forbid=c)
    used = c | p
    sh = mp.pick_sparse(1.0 - d + rng.random((n, n)) * 0.3, shade, 3, forbid=used)
    used |= sh
    li = mp.pick_sparse(d + rng.random((n, n)) * 0.3, light, 3, forbid=used)
    used |= li
    idx[sh] = 1
    idx[li] = 3
    idx[c] = 4
    idx[p] = 0
    pal = [np.asarray(x, dtype=np.float64) for x in pal]
    for k, (share, col) in enumerate(extra):
        e = mp.pick_sparse(rng.random((n, n)), share, 2, forbid=used)
        used |= e
        idx[e] = 5 + k
        pal.append(np.asarray(col, dtype=np.float64))
    return mp.to_img(idx, np.clip(pal, 0, 255))


def tones(base, ks, warm=(0.0, 0.0, 0.0)):
    b = np.asarray(base, dtype=np.float64)
    return [b * ks[0], b * ks[1], b, b * ks[2], np.minimum(b * ks[3] + np.asarray(warm), 255)]


def dirt(n, rng):
    """Compacted earth in broad soft patches of three tones, stones pressed in (pale, grey, dark)."""
    pat = mp.rank01(mp.smooth_noise(n, 9.0, rng) + 0.35 * mp.smooth_noise(n, 3.0, rng))
    earth = np.array([[104, 86, 62], [121, 101, 74], [136, 116, 87]], dtype=np.float64)
    idx = np.where(pat < 0.3, 0, np.where(pat < 0.75, 1, 2))
    pale = mp.pick_sparse(rng.random((n, n)), 0.09, 2)
    grey = mp.pick_sparse(rng.random((n, n)), 0.09, 2, forbid=pale)
    dark = mp.pick_sparse(rng.random((n, n)), 0.07, 2, forbid=pale | grey)
    idx[pale] = 3
    idx[grey] = 4
    idx[dark] = 5
    pal = np.vstack([earth, [[182, 173, 154], [134, 131, 124], [70, 57, 42]]])
    return mp.to_img(idx, pal)


def loose(n, rng):
    """Loose gravel: every texel a stone or the gap between stones; stones mostly pairs of one tone."""
    a = mp.rank01(mp.smooth_noise(n, 1.1, rng) + 0.6 * rng.random((n, n)))
    pal = np.array([[84, 77, 68], [128, 122, 112], [152, 146, 134], [174, 168, 154], [198, 192, 177], [150, 127, 100]])
    idx = np.digitize(a, [0.13, 0.36, 0.62, 0.84]).astype(np.int64)      # 0 gap .. 4 pale
    brown = mp.pick_sparse(rng.random((n, n)), 0.09, 2, forbid=idx == 0)
    idx[brown] = 5
    return mp.to_img(idx, pal)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", help="write a contact sheet of the tiles here")
    ap.add_argument("--ppm", type=int, default=24)
    ap.add_argument("--out-suffix", default=None)
    a = ap.parse_args()
    suffix = a.out_suffix if a.out_suffix is not None else ("" if a.ppm == 24 else str(a.ppm))
    px = os.path.join(mp.ROOT, "assets", "textures_px" + suffix)
    out = os.path.join(px, "road")
    os.makedirs(out, exist_ok=True)
    n = int(round(SIZE_M * a.ppm))
    mp.PPM = a.ppm
    det = mp.photo_detail("asphalt", n)
    tiles = []
    worn = os.path.join(px, "asphalt_albedo.png")
    rng = lambda k: np.random.default_rng(9100 + k * 37 + a.ppm)  # noqa: E731
    tiles.append(Image.open(worn).convert("RGB").resize((n, n), Image.NEAREST) if os.path.exists(worn)
                 else mp.tarmac_tile(n, (103, 105, 109), rng(0), det))
    # new: near black with a blue cast, very even (few chips, shallow pits)
    tiles.append(agg(n, tones((57, 59, 65), (0.84, 0.94, 1.06, 1.16)), rng(1), 0.05, 0.04, 0.14, 0.10, detail=det))
    # gravelly (surface dressing): pale warm grey, a third of it chippings and the dark tar between them
    tiles.append(agg(n, tones((126, 120, 110), (0.62, 0.86, 1.10, 1.26), (6, 4, 0)), rng(2), 0.20, 0.13, 0.18, 0.16,
                     extra=[(0.05, (138, 108, 80)), (0.04, (98, 104, 114))], detail=det))
    tiles.append(dirt(n, rng(3)))
    tiles.append(loose(n, rng(4)))
    # old: bleached pale grey, the stone showing through, deeper pits where it has fretted
    tiles.append(agg(n, tones((128, 128, 125), (0.66, 0.90, 1.07, 1.20), (4, 2, 0)), rng(5), 0.16, 0.09, 0.18, 0.15,
                     extra=[(0.03, (140, 124, 104))], detail=det))
    tiles.append(agg(n, tones((80, 81, 86), (0.76, 0.93, 1.07, 1.18)), rng(6), 0.09, 0.05, 0.16, 0.12))
    tiles.append(agg(n, tones((64, 65, 70), (0.82, 0.94, 1.06, 1.15)), rng(7), 0.06, 0.04, 0.14, 0.10))
    means = []
    for k, t in enumerate(tiles):
        t.save(os.path.join(out, "road_%d.png" % k))
        means.append([round(float(v), 1) for v in np.asarray(t).reshape(-1, 3).mean(0)])
        print("  road_%d %-13s %d x %d, mean %s" % (k, NAMES[k], n, n, means[-1]))
    json.dump({"tile_m": SIZE_M, "ppm": a.ppm, "layers": [{"name": NAMES[k], "mean": means[k]} for k in range(len(tiles))]},
              open(os.path.join(out, "roads.json"), "w"), indent=1)
    if a.check:
        s = Image.new("RGB", (len(tiles) * 296 + 8, 304), (20, 20, 24))
        for k, t in enumerate(tiles):
            s.paste(t.resize((288, 288), Image.NEAREST), (8 + k * 296, 8))
        s.save(a.check)


if __name__ == "__main__":
    main()
