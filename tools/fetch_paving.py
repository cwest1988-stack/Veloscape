#!/usr/bin/env python3
"""Download the photographed paving, tarmac and concrete the realistic pavements and kerbs are made from
(CC0, ambientCG).

    python tools/fetch_paving.py [--res 1K]

Each set's maps (Color, NormalGL, Roughness, AmbientOcclusion) land in
assets/source/paving/<ID>_<map>.jpg; tools/make_paving_textures.py turns them into the game's
pavement surface layers (assets/textures/paving). The zips are cached in ~/.veloscape/cache/ambientcg.

  PavingStones112  weathered grey concrete flags      PavingStones029  cleaner pale flags
  PavingStones118  red herringbone block paving       PavingStones085  old red-brown block paving
  PavingStones077  mixed-size stone flags (York stone; 125A read as decking)   Asphalt023S  grey tarmac footway
  Concrete049      speckled precast concrete (kerbs)  Concrete015      plain grey concrete (edgings)
"""
import argparse
import os
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_assets as fa  # noqa: E402

SETS = ["PavingStones112", "PavingStones029", "PavingStones118", "PavingStones085", "PavingStones077",
        "Asphalt023S", "Concrete049", "Concrete015"]
MAPS = {"_Color.jpg": "Color", "_NormalGL.jpg": "NormalGL", "_Roughness.jpg": "Roughness",
        "_AmbientOcclusion.jpg": "AmbientOcclusion"}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--res", default="1K", choices=["1K", "2K", "4K"])
    a = ap.parse_args()
    out = os.path.join(fa.ASSETS, "source", "paving")
    os.makedirs(out, exist_ok=True)
    for aid in SETS:
        if os.path.exists(os.path.join(out, f"{aid}_Color.jpg")):
            print(f"  {aid} already present")
            continue
        zpath = os.path.join(fa.cache_dir("ambientcg"), f"{aid}_{a.res}-JPG.zip")
        if not os.path.exists(zpath):
            print(f"  {aid} downloading ...", flush=True)
            fa.download(f"https://ambientcg.com/get?file={aid}_{a.res}-JPG.zip", zpath)
        z = zipfile.ZipFile(zpath)
        got = []
        for n in z.namelist():
            for suf, kind in MAPS.items():
                if n.endswith(suf):
                    with open(os.path.join(out, f"{aid}_{kind}.jpg"), "wb") as f:
                        f.write(z.read(n))
                    got.append(kind)
        print(f"  {aid}: {', '.join(sorted(got))}")
        fa.credit(f"source/paving/{aid}_*.jpg", f"ambientCG {aid}", f"https://ambientcg.com/view?id={aid}")
    cpath = os.path.join(fa.ASSETS, "CREDITS.txt")
    existing = {}
    if os.path.exists(cpath):
        for line in open(cpath, encoding="utf-8"):
            if ": " in line:
                k, v = line.rstrip("\n").split(": ", 1)
                existing[k] = v
    existing.update(fa._credits)
    with open(cpath, "w", encoding="utf-8") as f:
        f.write("Free CC0 assets downloaded by tools/fetch_assets.py\n")
        for k in sorted(existing):
            f.write(f"{k}: {existing[k]}\n")
    print("Done.")


if __name__ == "__main__":
    sys.exit(main())
