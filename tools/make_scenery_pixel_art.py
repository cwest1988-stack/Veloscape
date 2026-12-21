"""Bake exported Godot surfaces into shared pixel art. Run after export_scenery.gd.

python tools/make_scenery_pixel_art.py PATH_TO_EXPORT
"""
import hashlib
import io
import json
from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageEnhance
from scipy.ndimage import distance_transform_edt

OUT = Path(__file__).resolve().parents[1] / "assets/models_hd2d/scenery"


def paint(src, slot):
    # Keep shop lettering, mullions and arch markings legible. The small
    # architectural tiles (including pub signs) already have their own grid.
    limit = {"house_flats": 384, "house_shop": 512, "climb_arch": 256,
             "ground_cover": 96, "telegraph_pole": 128}.get(slot, 160)
    im = src.convert("RGBA")
    im.thumbnail((limit, limit), Image.Resampling.BOX, reducing_gap=None)
    a = np.array(im.getchannel("A"))
    rgb = im.convert("RGB")
    if a.min() < 255:
        # Match the visible area of thin leaves at the scissor threshold.
        coverage = (np.asarray(src.convert("RGBA"))[:, :, 3] >= 128).mean()
        cut = np.clip(np.quantile(a, 1 - coverage), 32, 160)
        a = np.clip(128 + (a.astype(float) - cut) * 1.6, 0, 255).astype("uint8")
        a[np.array(im.getchannel("A")) == 0] = 0
        # Bleed edge colours into empty texels for clean filtered mipmaps.
        y, x = distance_transform_edt(a < 96, return_distances=False, return_indices=True)
        rgb = Image.fromarray(np.asarray(rgb)[y, x])
    if not rgb.getcolors(16):
        rgb = ImageEnhance.Color(rgb).enhance(1.09)
        rgb = ImageEnhance.Contrast(rgb).enhance(1.08)
        colours = 48 if slot.startswith("house_") or slot == "climb_arch" else 20
        rgb = rgb.quantize(colours, dither=Image.Dither.NONE).convert("RGB")
    if a.min() < 255:
        rgb.putalpha(Image.fromarray(a))
    return rgb


def build(folder):
    OUT.mkdir(exist_ok=True, parents=True)
    index = json.loads((folder / "sources.json").read_text())
    files = set()
    for key, surfaces in index.items():
        for i, source in enumerate(surfaces):
            if not source:
                continue
            with Image.open(folder / source) as src:
                result = paint(src, key.split("/")[0])
            data = io.BytesIO()
            result.save(data, "PNG")
            raw = data.getvalue()
            name = hashlib.sha256(raw).hexdigest()[:16] + ".png"
            path = OUT / name
            if not path.exists() or path.read_bytes() != raw:
                path.write_bytes(raw)
            surfaces[i] = name
            files.add(name)
    (OUT / "maps.json").write_text(json.dumps(index, indent=2) + "\n", encoding="utf8")
    print(len(index), "models,", len(files), "unique textures")


if __name__ == "__main__":
    build(Path(sys.argv[1]))
