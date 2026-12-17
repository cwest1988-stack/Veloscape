"""Install house models (Meshy "image to 3D" exports) for the builder's house plots.

    python tools/import_house_models.py <zip or folder or model file> [...]
    python tools/import_house_models.py --remove            # take them all out again

Each archive or folder holds one model with its texture. Which house it is comes from its file
or folder name (see HOUSES: e.g. "townhouse", "1930s_semi", "edwardian"), which also says the kind
of plot it builds (terrace, semi, detached, cottage ...). A kind can have several models: the
builder deals them out between its plots. The model is converted by tools/house_convert (a tiny
stand-alone Godot project) into a compact GLB: real size in metres, standing on y = 0, centred in
x, its front edge on z = 0 with the building reaching back into -z (simplified only when it is
heavy: the Meshy "image to 3D" exports were 2-8 million triangles, the "PS2" ones 4-5 thousand).
That goes to

    assets/models/house_<kind>/meshy_<name>/meshy_<name>.glb   (+ .png, the texture at 2048 px)
    assets/models/house_<kind>/meshy_<name>/house.json         (size in metres, houses in it ...)

house.json is what the world builder reads (builder/veloscape_builder/houses.py): with it, that
kind of plot is built from the models instead of the procedural boxes, sized to the model. Worlds
have to be rebuilt afterwards. The game loads the models through game/scripts/models.gd.

Run it with the project's Python (it needs Pillow): .venv\\Scripts\\python.exe tools\\import_house_models.py ...
"""
from __future__ import annotations

import argparse
import glob
import json
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODELS = os.path.join(ROOT, "assets", "models")
GODOT = os.path.join(ROOT, "tools", "godot", "Godot_v4.7.2-stable_win64_console.exe")
CONVERT = os.path.join(ROOT, "tools", "house_convert")
TEX = 2048

# name: words in the file / folder name (first match wins, so the specific ones come first), the
# kind of plot it builds, metres per model unit (chosen so the eaves come out at real British
# heights: ~5.2-5.6 m for a two-storey house, ~6 m to a flat roof's parapet), houses in the model,
# how deep its own front garden is (metres from the model's front edge to the front wall), and
# optionally:
#   front       metres from the back of the pavement to the model's front edge (default 0.2; the
#               Edwardian brings its own strip of paving, which tucks under the game's pavement)
#   front_wall  a low wall along the pavement with gaps (metres from the model's centre line)
# The "PS2" set (Meshy, 14 Nov 2026) replaced the first realistic terrace and semi; the cottage is
# still the realistic one.
HOUSES = {
    # Bungalows and flats (Meshy, 14 Nov 2026): a "PS2" original of each plus three retextures that are
    # the same mesh at 2.09x the units. Scales from the eaves: bungalow ~2.8 m (8.7 m wide with its
    # front garden walls), flats three storeys ~8.7 m (22.8 m wide, parking at the front).
    "bungalow_ps2": {"match": ("bungalow_ps2",), "kind": "bungalow", "scale": 11.5, "tris": 45000, "units": 1, "garden": 3.7},
    "bungalow_cotswold": {"match": ("bungalow_cotswold",), "kind": "bungalow", "scale": 5.49, "tris": 45000, "units": 1, "garden": 3.7},
    "bungalow_cream": {"match": ("bungalow_cream",), "kind": "bungalow", "scale": 5.49, "tris": 45000, "units": 1, "garden": 3.7},
    "bungalow_brick": {"match": ("bungalow_brick",), "kind": "bungalow", "scale": 5.49, "tris": 45000, "units": 1, "garden": 3.7},
    "flats_ps2": {"match": ("flats_ps2",), "kind": "flats", "scale": 24.0, "tris": 45000, "units": 1, "garden": 9.4},
    "flats_dark": {"match": ("flats_dark",), "kind": "flats", "scale": 11.46, "tris": 45000, "units": 1, "garden": 9.4},
    "flats_redbrick": {"match": ("flats_redbrick",), "kind": "flats", "scale": 11.46, "tris": 45000, "units": 1, "garden": 9.4},
    "flats_russet": {"match": ("flats_russet",), "kind": "flats", "scale": 11.46, "tris": 45000, "units": 1, "garden": 9.4},
    "townhouse_1970s": {"match": ("townhouse",), "kind": "terrace", "scale": 10.3, "tris": 45000,
                        "units": 2, "garden": 3.9},
    # The same 1930s pair retextured (Meshy, 14 Nov 2026; OBJ at 2.08x the FBX's units, so scale
    # 7.70 gives the same 12 m): each a semi model of its own, dealt out at random with the others.
    "semi_1930s_tudor": {"match": ("semi_1930s_tudor", "mock_tudor"), "kind": "semi", "scale": 7.70, "tris": 45000,
                         "units": 2, "garden": 4.6, "front_wall": [[-6.0, -4.5], [4.5, 6.0]]},
    "semi_1930s_pebbledash": {"match": ("semi_1930s_pebbledash", "pebble_dash"), "kind": "semi", "scale": 7.70,
                              "tris": 45000, "units": 2, "garden": 4.6, "front_wall": [[-6.0, -4.5], [4.5, 6.0]]},
    "semi_1930s_redbrick": {"match": ("semi_1930s_redbrick", "solid_red"), "kind": "semi", "scale": 7.70, "tris": 45000,
                            "units": 2, "garden": 4.6, "front_wall": [[-6.0, -4.5], [4.5, 6.0]]},
    "semi_1930s_weathered": {"match": ("semi_1930s_weathered", "weathered_urban"), "kind": "semi", "scale": 7.70,
                             "tris": 45000, "units": 2, "garden": 4.6, "front_wall": [[-6.0, -4.5], [4.5, 6.0]]},
    "semi_1930s": {"match": ("1930s_semi", "1930s semi"), "kind": "semi", "scale": 16.0, "tris": 45000,
                   "units": 2, "garden": 4.6, "front_wall": [[-6.0, -4.5], [4.5, 6.0]]},
    "detached_1990s": {"match": ("1990s_detached", "1990s detached"), "kind": "detached", "scale": 12.4,
                       "tris": 45000, "units": 1, "garden": 3.8},
    "house_1950s": {"match": ("1950s",), "kind": "detached", "scale": 12.4, "tris": 45000, "units": 1,
                    "garden": 4.3},
    "edwardian": {"match": ("edwardian",), "kind": "detached", "scale": 12.5, "tris": 45000, "units": 1,
                  "garden": 4.5, "front": -1.2},
    # The first, realistic image-to-3D models (in archive/assets/models_backup except the cottage).
    "terrace": {"match": ("terrace",), "kind": "terrace", "scale": 7.3, "tris": 45000, "units": 3, "garden": 2.6},
    "semi": {"match": ("semi",), "kind": "semi", "scale": 8.2, "tris": 40000, "units": 2, "garden": 8.2},
    "cottage": {"match": ("cottage",), "kind": "cottage", "scale": 6.9, "tris": 70000, "units": 1, "garden": 2.4},
}
KINDS = ("terrace", "cottage", "semi", "detached", "bungalow", "flats")
MODEL_EXTS = (".fbx", ".glb", ".gltf")


def kind_of(name: str):
    """The HOUSES entry a file or folder name matches (its name), or None."""
    low = name.lower()
    for key, cfg in HOUSES.items():
        if any(m in low for m in cfg["match"]):
            return key
    return None


def find_model(folder: str):
    """The model file in a folder (searched two levels down) and the colour texture beside it."""
    for pat in ("*", os.path.join("*", "*"), os.path.join("*", "*", "*")):
        for f in sorted(glob.glob(os.path.join(folder, pat))):
            if f.lower().endswith(MODEL_EXTS):
                png = os.path.splitext(f)[0] + ".png"
                if not os.path.exists(png):
                    # Meshy names the texture after the asset, not the model file
                    # ("Meshy_AI_model.fbx" + "Meshy_AI_<asset>_texture.png"): any PNG beside it.
                    pngs = sorted(glob.glob(os.path.join(os.path.dirname(f), "*.png")))
                    pngs = [p for p in pngs if "normal" not in os.path.basename(p).lower()] or pngs
                    png = pngs[0] if pngs else None
                return f, png
    return None, None


def install(src: str, tmp_root: str) -> bool:
    key = kind_of(os.path.basename(os.path.normpath(src)))
    if key is None:
        print(f"SKIPPED {os.path.basename(src)}: its name matches none of " + ", ".join(HOUSES))
        return False
    cfg = HOUSES[key]
    kind = cfg["kind"]
    if os.path.isfile(src) and src.lower().endswith(".zip"):
        work = tempfile.mkdtemp(prefix=kind + "_", dir=tmp_root)     # its own new, empty folder
        with zipfile.ZipFile(src) as z:
            z.extractall(work)
        model, png = find_model(work)
    elif os.path.isdir(src):
        model, png = find_model(src)
    else:
        model, png = find_model(os.path.dirname(src))
        model = src
    if model is None:
        print(f"SKIPPED {os.path.basename(src)}: no model file inside")
        return False
    slot = "house_" + kind
    name = "meshy_" + key
    dest = os.path.join(MODELS, slot, name)
    os.makedirs(dest, exist_ok=True)
    glb = os.path.join(dest, name + ".glb")
    r = subprocess.run([GODOT, "--headless", "--path", CONVERT, "--script", "res://convert.gd", "--",
                        f"--in={model}", f"--out={glb}", f"--scale={cfg['scale']}", f"--tris={cfg['tris']}"],
                       capture_output=True, text=True, timeout=1800)
    out = r.stdout + r.stderr
    info = None
    for line in out.splitlines():
        if line.startswith("HOUSE_OUT "):
            info = json.loads(line[len("HOUSE_OUT "):])
        elif line.startswith("HOUSE_ERROR") or "SCRIPT ERROR" in line:
            print("  " + line)
    if info is None or not os.path.exists(glb):
        print(f"FAILED {kind}: the converter wrote nothing\n" + "\n".join(out.splitlines()[-8:]))
        return False
    if not png:
        print(f"  WARNING {key}: no texture found beside {os.path.basename(model)}: it will be white in the game")
    if png:
        from PIL import Image
        Image.MAX_IMAGE_PIXELS = None
        im = Image.open(png).convert("RGB")
        if max(im.size) > TEX:
            im = im.resize((TEX, TEX * im.size[1] // im.size[0]), Image.LANCZOS)
        im.save(os.path.join(dest, name + ".png"), optimize=True)
    card = {"kind": kind, "name": key, "units": cfg["units"], "width": info["width"], "depth": info["depth"],
            "height": info["height"], "garden": cfg["garden"], "scale": cfg["scale"], "triangles": info["tris"],
            "far_triangles": info.get("far_tris", 0), "method": info.get("method", ""),
            "source": os.path.basename(model), "source_triangles": info["source_tris"]}
    for k in ("front", "front_wall"):
        if k in cfg:
            card[k] = cfg[k]
    with open(os.path.join(dest, "house.json"), "w", encoding="utf-8") as f:
        json.dump(card, f, indent=1)
    print(f"INSTALLED {key} ({kind}): {info['width']:.1f} m wide x {info['depth']:.1f} m deep x {info['height']:.1f} m high, "
          f"{cfg['units']} house(s), {info['tris']} triangles near / {info.get('far_tris', 0)} far "
          f"(from {info['source_tris']:,}, {info.get('method', '')}), "
          f"{os.path.getsize(glb) / 1e6:.1f} MB -> {os.path.relpath(dest, ROOT)}")
    return True


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("sources", nargs="*", help="zip files, folders or model files")
    ap.add_argument("--remove", action="store_true", help="remove every installed house model")
    a = ap.parse_args()
    if a.remove:
        for kind in KINDS:
            d = os.path.join(MODELS, "house_" + kind)
            if os.path.isdir(d):
                shutil.rmtree(d)
                print("removed", os.path.relpath(d, ROOT))
        print("Rebuild the worlds: their house plots go back to the procedural houses.")
        return 0
    if not a.sources:
        ap.print_help()
        return 1
    ok = 0
    with tempfile.TemporaryDirectory(prefix="veloscape_houses_") as tmp:
        for src in a.sources:
            ok += bool(install(os.path.abspath(src), tmp))
    if ok:
        print("Now rebuild the worlds (builder/build_world.py): the house plots take their size from these models.")
    return 0 if ok == len(a.sources) else 1


if __name__ == "__main__":
    sys.exit(main())
