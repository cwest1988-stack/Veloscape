#!/usr/bin/env python3
"""Download the photographed cliff rock the roadside crags are textured with (CC0, ambientCG), and
install the chosen one as assets/textures/crag_albedo.jpg / crag_normal.jpg (props shader kind 10).

    python tools/fetch_crag.py [--res 2K] [--use Rock028]

  Rock028  rough grey cliff (installed, the default)
  Rock063  layered, cracked, very mossy grey cliff (reads as green mush on a crag face)
  Rock057  mossy grey cliff
Sources land in assets/source/rock/<ID>_<map>.jpg; zips are cached in ~/.veloscape/cache/ambientcg.
"""
import argparse
import os
import shutil
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_assets as fa  # noqa: E402

SETS = ["Rock063", "Rock057", "Rock028"]
MAPS = {"_Color.jpg": "Color", "_NormalGL.jpg": "NormalGL", "_Roughness.jpg": "Roughness",
        "_AmbientOcclusion.jpg": "AmbientOcclusion", "_Displacement.jpg": "Displacement"}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--res", default="2K", choices=["1K", "2K", "4K"])
    ap.add_argument("--use", default="Rock028")
    a = ap.parse_args()
    out = os.path.join(fa.ASSETS, "source", "rock")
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
        for n in z.namelist():
            for suf, kind in MAPS.items():
                if n.endswith(suf):
                    with open(os.path.join(out, f"{aid}_{kind}.jpg"), "wb") as f:
                        f.write(z.read(n))
        print(f"  {aid} unpacked")
        fa.credit(f"source/rock/{aid}_*.jpg", f"ambientCG {aid}", f"https://ambientcg.com/view?id={aid}")
    tex = os.path.join(fa.ASSETS, "textures")
    shutil.copyfile(os.path.join(out, f"{a.use}_Color.jpg"), os.path.join(tex, "crag_albedo.jpg"))
    shutil.copyfile(os.path.join(out, f"{a.use}_NormalGL.jpg"), os.path.join(tex, "crag_normal.jpg"))
    fa.credit("textures/crag_*.jpg", f"ambientCG {a.use}", f"https://ambientcg.com/view?id={a.use}")
    print(f"Installed {a.use} as textures/crag_albedo.jpg + crag_normal.jpg")


if __name__ == "__main__":
    main()
