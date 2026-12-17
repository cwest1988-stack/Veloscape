"""Download the CC0 ambientCG photo sets for Veloscape HD-2D's house walls and roofs
(owner, 28 Nov 2026: "i want the most realistic possible pixel textures"; approved the download).

  .venv\\Scripts\\python.exe tools\\fetch_house_photos.py

Colour and OpenGL normal maps of each set go to assets/source/house_photo/ (the zips are cached in
~/.veloscape/cache/ambientcg); credited in assets/CREDITS.txt. tools/make_house_photo_textures.py then
builds the game's textures from them.
"""
import os
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_assets as fa  # noqa: E402

# what each set is used for (see make_house_photo_textures.py)
SETS = ["Bricks085", "Bricks094", "Bricks105", "Bricks084", "Bricks060", "Bricks102", "Plaster001", "Plaster003",
        "PaintedPlaster017", "Gravel023", "RoofingTiles012A", "RoofingTiles015C", "RoofingTiles013A",
        "RoofingTiles015A", "RoofingTiles003"]
MAPS = {"_Color.jpg": "Color", "_NormalGL.jpg": "NormalGL"}


def main():
    out = os.path.join(fa.ASSETS, "source", "house_photo")
    os.makedirs(out, exist_ok=True)
    total = 0
    for aid in SETS:
        if os.path.exists(os.path.join(out, f"{aid}_Color.jpg")):
            print(f"  {aid} already present")
            continue
        zpath = os.path.join(fa.cache_dir("ambientcg"), f"{aid}_1K-JPG.zip")
        if not os.path.exists(zpath):
            print(f"  {aid} downloading ...", flush=True)
            fa.download(f"https://ambientcg.com/get?file={aid}_1K-JPG.zip", zpath)
        total += os.path.getsize(zpath)
        z = zipfile.ZipFile(zpath)
        got = []
        for n in z.namelist():
            for suf, kind in MAPS.items():
                if n.endswith(suf):
                    with open(os.path.join(out, f"{aid}_{kind}.jpg"), "wb") as f:
                        f.write(z.read(n))
                    got.append(kind)
        print(f"  {aid}: {', '.join(sorted(got))}")
        fa.credit(f"source/house_photo/{aid}_*.jpg", f"ambientCG {aid}", f"https://ambientcg.com/view?id={aid}")
    print(f"downloaded this run: {total / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
