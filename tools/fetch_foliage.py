#!/usr/bin/env python3
"""Download the photo leaf sets and barks the realistic trees and hedges are made from (CC0, ambientCG).

    python tools/fetch_foliage.py [--res 2K]

Each set's maps (Color, Opacity, NormalGL, Roughness) land in assets/source/foliage/<ID>_<map>.jpg;
tools/make_twig_textures.py composes them into the twig / spray textures the tree models use
(tools/blender/tree_kit.py). The zips are cached in ~/.veloscape/cache/ambientcg.

Why these (owner, 16 Nov 2026: "realistic ... trees and hedges first"):
  LeafSet016 green oak leaves        LeafSet030 brown (autumn) oak leaves
  LeafSet013 narrow leaflets (ash)   LeafSet014 toothed oval leaves (birch / beech)
  LeafSet019 conifer needle sprays   LeafSet023 oval hedge leaves     LeafSet029 ivy
  Bark001 furrowed grey (oak)        Bark004 smooth grey (ash, beech)
  Bark007 white rough (birch)        Bark012 brown furrowed (pine, spruce)
"""
import argparse
import os
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_assets as fa  # noqa: E402

SETS = ["LeafSet016", "LeafSet030", "LeafSet013", "LeafSet014", "LeafSet019", "LeafSet023", "LeafSet029",
        "Bark001", "Bark004", "Bark007", "Bark012",
        # photographed grass for the verges (tools/make_grass_textures.py): blades, and flowering stems
        "Foliage001", "Foliage006", "Foliage008", "Foliage002", "Foliage003", "Foliage004", "Foliage007"]
MAPS = {"_Color.jpg": "Color", "_Opacity.jpg": "Opacity", "_NormalGL.jpg": "NormalGL", "_Roughness.jpg": "Roughness"}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--res", default="2K", choices=["1K", "2K", "4K"])
    a = ap.parse_args()
    out = os.path.join(fa.ASSETS, "source", "foliage")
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
        fa.credit(f"source/foliage/{aid}_*.jpg", f"ambientCG {aid}", f"https://ambientcg.com/view?id={aid}")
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
