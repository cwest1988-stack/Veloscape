"""Data pack for the Veloscape HD-2D web build (stage 1, 2 Dec 2026).

    .venv\\Scripts\\python.exe -I tools\\make_web_data.py [--world sample-peak-loop] [--cache <dir>]
        [--bikes supersix_54] [--out release\\web] [--records] [--keep-model-files]

Writes <out>/vdata.zip + <out>/vdata.json {file, size, version}. The game (scripts/web_data.gd) downloads
the zip into the browser's storage on the first run and mounts it: everything sits under vdata/, which is
Settings.data_root() (res://vdata) on the web. In it:
  - vdata/worlds/<world>/ : ONE built route (segments.json / climb_bests.json only with --records);
  - vdata/assets/ : models, models_hd2d, textures, textures_hd2d, textures_px*, trimmed:
      no assets/source; bikes other than --bikes; terrain JPGs that have a pixel-art tile in
      textures_px are left out (textures.gd reads the tile first); other JPGs over 1024 px are cut to
      1024 px (the lite build uses at most 512 px), PNGs too (masks NEAREST) except the pixel-art sets
      (*_px, *_px32, house_kit_photo); textures/house_kit_photo *.jpg (not read any more); textures/trees (only the tree
      kit GLBs used it) and textures/paving (paving_px is read instead); riders other
      than --riders;
  - vdata/model_cache/ : the lite model cache made by a --lite run of a private copy (portable keys:
      path below the data folder + file size, Settings.file_stamp), so the browser does not rebuild models;
  - vdata/sizes.json : the size of every file under assets/models (Settings.file_stamp reads it on the web
      when a model file was left out, so cache keys still match). Unless --keep-model-files, model files
      that only feed the cache (.glb / .fbx / .png of models.gd slots, their lod/far.glb; not *_glow.png) become EMPTY stand-ins
      when a cache exists (listed by the folder scan, keyed by sizes.json); bikes, riders, glasses and models_hd2d always keep theirs (they are read at run time).
  - vdata/climbs/uk_top100.json (the Climbs page list; no GPX: climbs are built on the PC).
"""
import argparse
import shutil
import hashlib
import io
import json
import os
import pathlib
import sys
import time
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
STORE = {".jpg", ".jpeg", ".png", ".webp", ".zf32", ".inst", ".zip", ".glb"}   # already compressed (glb: textures inside)
KEEP_MODEL_SLOTS = {"bike", "rider", "glasses"}   # read at run time even with a cache (glasses: rider.gd _add_glasses reads
                                                 # the GLB and its PNG itself; as empty stand-ins the web riders had none)
MODEL_EXT = {".glb", ".fbx", ".gltf"}


def img_small(path, limit=1024):
    """The image cut to `limit` px on its long side (None when it is that small already). Masks / data
    images (name has "mask") are resampled NEAREST so their per-texel codes survive."""
    from PIL import Image
    im = Image.open(path)
    if max(im.size) <= limit:
        return None
    k = limit / max(im.size)
    size = (max(1, round(im.size[0] * k)), max(1, round(im.size[1] * k)))
    b = io.BytesIO()
    if path.suffix.lower() == ".png":
        if im.mode not in ("RGB", "RGBA", "L", "LA"):
            im = im.convert("RGBA")
        im.resize(size, Image.NEAREST if "mask" in path.stem else Image.LANCZOS).save(b, "PNG", optimize=False)
    else:
        im.convert("RGB").resize(size, Image.LANCZOS).save(b, "JPEG", quality=90)
    return b.getvalue()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--world", default="sample-peak-loop")
    ap.add_argument("--cache", default=os.path.join(os.environ.get("TEMP", ""), "veloscape_web_prep", "model_cache"))
    ap.add_argument("--bikes", default="supersix_54")
    ap.add_argument("--riders", default="pixel_cyclist_m,pixel_cyclist_f")   # the pixel man + woman (6 Dec 2026)
    ap.add_argument("--out", default=str(ROOT / "release" / "web"))
    ap.add_argument("--records", action="store_true")
    ap.add_argument("--keep-model-files", action="store_true")
    # A ready-made rider body above this size is left out: the browser builds it from the rider's model file
    # (always in the pack) in about 10 s. Clive's is 50 MB, and with it the pack went over what the upload
    # route takes (4 Dec 2026: 304 MB failed twice, 239 MB had gone up fine).
    ap.add_argument("--body-max-mb", type=float, default=20.0)
    a = ap.parse_args()

    out = pathlib.Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    zpath = out / "vdata.zip"
    tmp = out / "vdata.zip.part"
    cache = pathlib.Path(a.cache)
    has_cache = cache.is_dir() and any(cache.iterdir())
    if not has_cache:
        print("WARNING: no model cache at %s: the browser will build every model itself (slow)" % cache)
    bikes = set(b for b in a.bikes.split(",") if b)
    riders = set(r for r in a.riders.split(",") if r)
    assets = ROOT / "assets"
    sizes = {}
    stats = {}
    t0 = time.time()

    def add(z, arc, src=None, data=None):
        ext = os.path.splitext(arc)[1].lower()
        comp = zipfile.ZIP_STORED if ext in STORE else zipfile.ZIP_DEFLATED
        if data is None:
            z.write(src, arc, compress_type=comp)
            n = os.path.getsize(src)
        else:
            z.writestr(zipfile.ZipInfo(arc, date_time=(2026, 12, 2, 0, 0, 0)), data, compress_type=comp)
            n = len(data)
        top = "/".join(arc.split("/")[1:3])
        stats[top] = stats.get(top, 0) + n

    with zipfile.ZipFile(tmp, "w", allowZip64=True) as z:
        # the route
        wdir = ROOT / "worlds" / a.world
        if not (wdir / "world.json").is_file():
            sys.exit("no world at %s" % wdir)
        for p in sorted(wdir.rglob("*")):
            if p.is_file() and (a.records or p.name not in ("segments.json", "climb_bests.json")):
                add(z, "vdata/worlds/%s/%s" % (a.world, p.relative_to(wdir).as_posix()), p)
        # assets
        px_tiles = {p.stem for d in assets.glob("textures_px*") for p in d.glob("*.png")}
        for top in ["models", "models_hd2d", "textures", "textures_hd2d", "textures_px", "textures_px32"]:
            base = assets / top
            if not base.is_dir():
                continue
            for p in sorted(base.rglob("*")):
                if not p.is_file():
                    continue
                rel = p.relative_to(assets).as_posix()
                parts = rel.split("/")
                ext = p.suffix.lower()
                if top == "models":
                    sizes["/assets/" + rel] = p.stat().st_size
                    if parts[1] == "bike" and parts[2] not in bikes:
                        continue
                    if parts[1] == "rider" and parts[2] not in riders:
                        continue
                    if (has_cache and not a.keep_model_files and parts[1] not in KEEP_MODEL_SLOTS
                            and (ext in MODEL_EXT or (ext == ".png" and not p.stem.endswith("_glow")))):
                        add(z, "vdata/assets/" + rel, data=b"")   # empty stand-in: the cache has it (size in sizes.json)
                        continue
                if top == "textures":
                    if len(parts) == 2 and ext in (".jpg", ".jpeg") and p.stem in px_tiles:
                        continue
                    if parts[1] == "house_kit_photo" and ext == ".jpg":
                        continue
                    if parts[1] == "trees":
                        continue           # only the tree kit's GLBs used these (built, self-contained)
                    if parts[1] == "paving" and (assets / "textures" / "paving_px" / "paving.json").is_file():
                        continue           # road.gd reads the pixel-art paving_px set when it is there
                    if ext in (".jpg", ".jpeg", ".png") and not parts[1].endswith(("_px", "_px32")) and parts[1] != "house_kit_photo":
                        small = img_small(p)
                        if small is not None:
                            add(z, "vdata/assets/" + rel, data=small)
                            continue
                add(z, "vdata/assets/" + rel, p)
        add(z, "vdata/sizes.json", data=json.dumps(sizes, indent=0).encode())
        if has_cache:
            big = {p.stem for p in cache.glob("body_*.res") if p.stat().st_size > a.body_max_mb * 1048576}
            for b in sorted(big):
                print("  left out (over %.0f MB, the browser builds it): %s" % (a.body_max_mb, b))
            for p in sorted(cache.rglob("*")):
                if p.is_file() and not (p.name.startswith("body_") and p.name.split(".")[0].split("_kit")[0].split("_skin")[0] in big):
                    add(z, "vdata/model_cache/" + p.relative_to(cache).as_posix(), p)
        cl = ROOT / "climbs" / "uk_top100.json"
        if cl.is_file():
            add(z, "vdata/climbs/uk_top100.json", cl)
    os.replace(tmp, zpath)
    h = hashlib.md5()
    with open(zpath, "rb") as f:
        for buf in iter(lambda: f.read(1 << 22), b""):
            h.update(buf)
    info = {"file": "vdata.zip", "size": zpath.stat().st_size, "version": h.hexdigest()[:12], "world": a.world}
    (out / "vdata.json").write_text(json.dumps(info))
    # the page's Web Bluetooth module (loaded by tools/web/veloscape_shell.html before the engine)
    shutil.copyfile(ROOT / "tools" / "web" / "veloscape_bt.js", out / "veloscape_bt.js")
    for k in sorted(stats, key=lambda k: -stats[k])[:25]:
        print("  %-40s %7.1f MB (before zip)" % (k, stats[k] / 1048576))
    print("vdata.zip %.1f MB, version %s, %.0f s" % (info["size"] / 1048576, info["version"], time.time() - t0))


if __name__ == "__main__":
    main()
