"""Add trees and vegetation from the "3D_Retro_World" pack (GLTF/*.glb) as drop-in models.

Each model file holds the full-detail mesh (..._LOD0) plus lower-detail versions and a billboard
card; the game's loader (game/scripts/models.gd) keeps only LOD0 and simplifies it itself.
Models are ADDED to what's already in each slot (copied as assets/models/<slot>/rw_<name>/):

    tree_broad    Oak A-C, Birch A-C
    tree_conifer  Scots Pine A-D/G, Douglas Fir A-C, Norway spruce (Picea abies) A-C
    bush          Bush A-F
    ground_cover  Grass A-E, Senecio (ragwort), White clover A/B

Left out: eucalyptus and yerba maté (not British), the fallen-oak and stump "props", saplings,
and the rocks (vegetation only was asked for; add with --rocks).

    python tools/import_retro_world.py ["path/to/3D_Retro_World 0.01"] [--rocks] [--remove]
"""
from __future__ import annotations

import argparse
import glob
import os
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODELS = os.path.join(ROOT, "assets", "models")
PREFIX = "rw_"
DEFAULT_SRC = os.path.join(os.path.expanduser("~"), "Downloads", "3D_Retro_World 0.01", "3D_Retro_World 0.01")

PICK = {
    "tree_broad": ["Oak_A", "Oak_B", "Oak_C", "Birch_A", "Birch_B", "Birch_C"],
    "tree_conifer": ["Scoth_Pine_A", "Scoth_Pine_B", "Scoth_Pine_C", "Scoth_Pine_D", "Scoth_Pine_G",
                     "Douglas_Fir_A", "Douglas_Fir_B", "Douglas_Fir_C",
                     "Picea_Abies_A", "Picea_Abies_B", "Picea_Abies_C"],
    "bush": ["Bush_A", "Bush_b", "Bush_C", "Bush_D", "Bush_E", "Bush_F"],
    "ground_cover": ["Grass_A", "Grass_B", "Grass_C", "Grass_D", "Grass_E", "Senacio_A",
                     "WhiteClover_A", "WhiteClover_B"],
}
ROCKS = ["Rock_01", "Rock_02", "Rock_03", "Rock_04", "RockB_01", "RockB_02", "RockB_03"]


def remove() -> int:
    n = 0
    for d in glob.glob(os.path.join(MODELS, "*", PREFIX + "*")):
        shutil.rmtree(d)
        n += 1
    return n


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src", nargs="?", default=DEFAULT_SRC)
    ap.add_argument("--rocks", action="store_true", help="also add the low-poly rocks")
    ap.add_argument("--remove", action="store_true", help="remove the installed Retro World models")
    args = ap.parse_args()
    removed = remove()
    if args.remove:
        print(f"Removed {removed} Retro World models.")
        return 0
    files = {os.path.splitext(os.path.basename(p))[0]: p
             for p in glob.glob(os.path.join(args.src, "**", "*.glb"), recursive=True)}
    if not files:
        print(f"No .glb files under {args.src}")
        return 1
    pick = dict(PICK)
    if args.rocks:
        pick["rock"] = ROCKS
    count = 0
    for slot, names in pick.items():
        for name in names:
            src = files.get(name)
            if src is None:
                print(f"  missing {name}, skipped")
                continue
            short = PREFIX + name.lower().replace("scoth", "scots")
            dest = os.path.join(MODELS, slot, short)
            os.makedirs(dest, exist_ok=True)
            shutil.copyfile(src, os.path.join(dest, short + ".glb"))
            count += 1
        print(f"  {slot}: {len(names)} models")
    print(f"Installed {count} Retro World models into {MODELS}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
