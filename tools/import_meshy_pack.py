"""Install the user's Meshy AI "ps2" model pack as the game's drop-in models.

The zip (Meshy_models_*.zip) has one folder per model, each with Meshy_AI_model.glb (6-16k
triangles, one 2048 px texture, no rig). Each model that matches a game slot goes into
assets/models/<slot>/meshy_<name>/meshy_<name>.glb, REPLACING what was in that slot: the
previous models (Poly Haven plants, the scanned wall, the low-poly tree pack...) are moved to
archive/assets/models_backup/<slot>/, not deleted. The cyclist goes to assets/models/rider/ and the bikes to
assets/models/bike/ (rigged / split at load by game/scripts/custom_rider.gd). Models with no slot
yet (cyclist on bike, pylon, sign board, kerb) are kept in assets/models/extra/ for later.

    python tools/import_meshy_pack.py [path/to/Meshy_models_*.zip] [--trees]
    python tools/import_meshy_pack.py --remove     # take them out and put the backups back

The Meshy trees (oak, silver birch, Scots pine) are left out unless --trees is given: the user
preferred the 3D Retro World trees. Models from other packs added alongside (rw_*) are kept.

The game converts, simplifies and caches the models on its next start (game/scripts/models.gd).
"""
from __future__ import annotations

import argparse
import glob
import os
import shutil
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODELS = os.path.join(ROOT, "assets", "models")
BACKUP = os.path.join(ROOT, "archive", "assets", "models_backup")   # moved into archive/ on 14 Nov 2026
PREFIX = "meshy_"

# Keyword in the Meshy folder name -> (game slot, short name).
SLOTS = {
    "english_oak_tree": ("tree_broad", "oak"),
    "silver_birch_tree": ("tree_broad", "silver_birch"),
    "scots_pine_tree": ("tree_conifer", "scots_pine"),
    "bramble_bush": ("bush", "bramble"),
    "hawthorn_shrub": ("bush", "hawthorn"),
    "hedgerow": ("hedge", "hedgerow"),
    "drystone_wall": ("wall", "drystone_wall"),
    "roadside_nettles": ("ground_cover", "nettles"),
    "wild_grass": ("ground_cover", "wild_grass"),
    "street_light": ("street_light", "street_light"),
    "telegraph_pole": ("telegraph_pole", "telegraph_pole"),
    "wooden_fence": ("fence", "wooden_fence"),
    # Rider and bikes: rigged and split by game/scripts/custom_rider.gd (Settings > Rider).
    "cyclist_character": ("rider", "cyclist"),
    "giant_tcr_bike": ("bike", "giant_tcr"),
    "supersix_aero_bike": ("bike", "supersix_aero"),
    "steel_bike": ("bike", "steel"),
}
EXTRA = "extra"   # not used by the game yet
TREE_SLOTS = ("tree_broad", "tree_conifer")   # skipped unless --trees
KEEP = ("rw_",)   # other packs' models added alongside: never backed up or replaced


def short_name(folder: str) -> str:
    s = folder.replace("Meshy_AI_ps2_", "")
    return s.split("_2026")[0].split("_2025")[0].replace("_prop", "")


def remove() -> None:
    for d in glob.glob(os.path.join(MODELS, "*", PREFIX + "*")):
        shutil.rmtree(d)
    if os.path.isdir(BACKUP):
        for slot in os.listdir(BACKUP):
            for item in os.listdir(os.path.join(BACKUP, slot)):
                if item.startswith(PREFIX):
                    continue   # Meshy models set aside on purpose (e.g. the trees) stay out
                dst = os.path.join(MODELS, slot, item)
                if not os.path.exists(dst):
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    shutil.move(os.path.join(BACKUP, slot, item), dst)
    print("Meshy models removed; previous models restored from", BACKUP)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("zip", nargs="?", default=None)
    ap.add_argument("--remove", action="store_true")
    ap.add_argument("--trees", action="store_true", help="also install the Meshy trees")
    args = ap.parse_args()
    if args.remove:
        remove()
        return 0
    path = args.zip
    if path is None:
        cands = sorted(glob.glob(os.path.join(os.path.expanduser("~"), "Downloads", "Meshy_models_*.zip")))
        if not cands:
            print("No Meshy_models_*.zip in Downloads; pass the path.")
            return 1
        path = cands[-1]
    with zipfile.ZipFile(path) as z:
        glbs = [n for n in z.namelist() if n.lower().endswith(".glb")]
        plan = []
        for n in glbs:
            folder = n.split("/")[0]
            key = next((k for k in SLOTS if k in folder), None)
            slot, name = SLOTS[key] if key else (EXTRA, short_name(folder))
            if slot in TREE_SLOTS and not args.trees:
                continue
            plan.append((n, slot, name))
        # Back up whatever is in the slots being replaced (once; earlier backups are kept).
        for slot in sorted({s for _, s, _ in plan if s != EXTRA}):
            d = os.path.join(MODELS, slot)
            if not os.path.isdir(d):
                continue
            for item in os.listdir(d):
                if item.startswith(PREFIX):
                    shutil.rmtree(os.path.join(d, item))   # an earlier Meshy install
                    continue
                if item.startswith(KEEP):
                    continue
                dst = os.path.join(BACKUP, slot, item)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                if os.path.exists(dst):
                    shutil.rmtree(dst) if os.path.isdir(dst) else os.remove(dst)
                shutil.move(os.path.join(d, item), dst)
                print(f"  backed up {slot}/{item}")
        for n, slot, name in plan:
            dest = os.path.join(MODELS, slot, PREFIX + name)
            os.makedirs(dest, exist_ok=True)
            with open(os.path.join(dest, PREFIX + name + ".glb"), "wb") as f:
                f.write(z.read(n))
            print(f"  {slot:15s} {name}")
    print(f"Installed {len(plan)} Meshy models from {os.path.basename(path)} into {MODELS}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
