#!/usr/bin/env python3
"""Download free CC0 assets used by Veloscape.

* PBR textures from ambientCG (https://ambientcg.com, CC0)
* Scanned rocks and plants from Poly Haven (https://polyhaven.com, CC0)

    python tools/fetch_assets.py            # 2K textures + models
    python tools/fetch_assets.py --res 1K   # smaller download
    python tools/fetch_assets.py --no-models

Everything lands in assets/ (textures/ and models/<slot>/). Re-running skips files
that already exist. To try a different texture, edit TEXTURES below (any ambientCG
material ID works - browse the site and copy the ID, e.g. "Grass001").
"""
import argparse
import io
import json
import os
import sys
import zipfile

import requests

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
ASSETS = os.path.join(ROOT, "assets")
UA = {"User-Agent": "Veloscape-asset-fetch/0.1 (personal use)"}

# Game texture slot -> ambientCG material IDs (first that downloads wins).
TEXTURES = {
    "grass": ["Grass004", "Grass001"],
    "meadow": ["Grass003", "Grass002"],
    "forest_floor": ["Ground078", "Ground067"],
    "soil": ["Ground048", "Ground103"],
    "rock": ["Rock030", "Rock051"],
    "heath": ["Ground068", "Moss001"],
    "gravel": ["Ground110", "Gravel043"],
    "snow": ["Snow006", "Snow010A"],
    "mud": ["Ground067", "Ground085"],
    "asphalt": ["Road012A", "Asphalt031"],
    "bark": ["Bark014", "Bark012"],
    "roof_tiles": ["RoofingTiles013A", "RoofingTiles006"],
    "stone_wall": ["Rock030", "Rock022"],
}

# Poly Haven models -> game model slot. These are photo-scanned and get simplified
# automatically by the game. Add your own .glb/.gltf files to the same folders.
MODELS = {
    "rock": ["rock_07", "rock_09", "stone_01", "namaqualand_boulder_04"],
    "ground_cover": ["fern_02", "shrub_03", "nettle_plant"],
}


def cache_dir(sub):
    d = os.path.join(os.path.expanduser("~"), ".veloscape", "cache", sub)
    os.makedirs(d, exist_ok=True)
    return d


def download(url, dest=None):
    r = requests.get(url, headers=UA, timeout=120)
    r.raise_for_status()
    if dest:
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, "wb") as f:
            f.write(r.content)
    return r.content


def fetch_texture(slot, ids, res):
    out_dir = os.path.join(ASSETS, "textures")
    os.makedirs(out_dir, exist_ok=True)
    albedo = os.path.join(out_dir, f"{slot}_albedo.jpg")
    if os.path.exists(albedo):
        print(f"  {slot:13s} already present")
        return True
    for aid in ids:
        zpath = os.path.join(cache_dir("ambientcg"), f"{aid}_{res}-JPG.zip")
        try:
            if not os.path.exists(zpath):
                download(f"https://ambientcg.com/get?file={aid}_{res}-JPG.zip", zpath)
            z = zipfile.ZipFile(zpath)
        except Exception as e:  # noqa: BLE001
            print(f"  {slot:13s} {aid}: {e}")
            if os.path.exists(zpath):
                os.remove(zpath)
            continue
        names = z.namelist()
        picked = {}
        for n in names:
            if n.endswith("_Color.jpg"):
                picked["albedo"] = n
            elif n.endswith("_NormalGL.jpg"):
                picked["normal"] = n
        if "albedo" not in picked:
            print(f"  {slot:13s} {aid}: no colour map in archive")
            continue
        for kind, n in picked.items():
            with open(os.path.join(out_dir, f"{slot}_{kind}.jpg"), "wb") as f:
                f.write(z.read(n))
        print(f"  {slot:13s} <- ambientCG {aid} ({res})")
        credit(f"textures/{slot}_*.jpg", f"ambientCG {aid}", f"https://ambientcg.com/view?id={aid}")
        return True
    return False


def fetch_model(slot, pid, res="1k"):
    dest = os.path.join(ASSETS, "models", slot, pid)
    if os.path.isdir(dest) and any(f.endswith(".gltf") for f in os.listdir(dest)):
        print(f"  {slot}/{pid} already present")
        return True
    try:
        files = requests.get(f"https://api.polyhaven.com/files/{pid}", headers=UA, timeout=60).json()
        g = files["gltf"]
        r = res if res in g else sorted(g.keys())[0]
        entry = g[r]["gltf"]
        os.makedirs(dest, exist_ok=True)
        download(entry["url"], os.path.join(dest, os.path.basename(entry["url"])))
        for rel, inc in entry.get("include", {}).items():
            download(inc["url"], os.path.join(dest, rel))
        print(f"  {slot}/{pid} <- Poly Haven ({r})")
        credit(f"models/{slot}/{pid}", f"Poly Haven {pid}", f"https://polyhaven.com/a/{pid}")
        return True
    except Exception as e:  # noqa: BLE001
        print(f"  {slot}/{pid}: {e}")
        return False


_credits = {}


def credit(path, name, url):
    _credits[path] = f"{name} - {url} (CC0)"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--res", default="2K", choices=["1K", "2K", "4K"], help="texture resolution")
    ap.add_argument("--no-models", action="store_true")
    ap.add_argument("--force", action="store_true", help="re-download textures")
    a = ap.parse_args()
    if a.force:
        tdir = os.path.join(ASSETS, "textures")
        if os.path.isdir(tdir):
            for f in os.listdir(tdir):
                os.remove(os.path.join(tdir, f))
    print("Textures (ambientCG, CC0):")
    ok = all([fetch_texture(slot, ids, a.res) for slot, ids in TEXTURES.items()])
    if not a.no_models:
        print("Models (Poly Haven, CC0):")
        for slot, ids in MODELS.items():
            for pid in ids:
                fetch_model(slot, pid)
    cpath = os.path.join(ASSETS, "CREDITS.txt")
    existing = {}
    if os.path.exists(cpath):
        for line in open(cpath, encoding="utf-8"):
            if ": " in line:
                k, v = line.rstrip("\n").split(": ", 1)
                existing[k] = v
    existing.update(_credits)
    with open(cpath, "w", encoding="utf-8") as f:
        f.write("Free CC0 assets downloaded by tools/fetch_assets.py\n")
        for k in sorted(existing):
            f.write(f"{k}: {existing[k]}\n")
    print("Done." if ok else "Done (some textures missing - the game falls back to procedural colours for those).")


if __name__ == "__main__":
    sys.exit(main())
