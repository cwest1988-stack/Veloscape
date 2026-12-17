"""Satellite image for the in-game minimap.

Downloads Sentinel-2 cloudless tiles (EOX IT Services, https://s2maps.eu; free for non-commercial
use with attribution, contains modified Copernicus Sentinel data), stitches them and resamples the
mosaic onto the world's local x/z grid so the game can draw it north-up under the route.
Tiles are cached in ~/.veloscape/cache/s2cloudless.

Writes <world>/satellite.jpg and <world>/satellite.json ({file, x0, z0, x1, z1, attribution}).
"""
from __future__ import annotations

import json
import math
import os
import struct
import zlib
from concurrent.futures import ThreadPoolExecutor
from io import BytesIO

import numpy as np
from PIL import Image
from scipy.ndimage import map_coordinates

from .gpx import Projection

LAYERS = ["s2cloudless-2021_3857", "s2cloudless-2020_3857"]
URL = "https://tiles.maps.eox.at/wmts/1.0.0/{layer}/default/g/{z}/{y}/{x}.jpg"
ATTRIBUTION = "Sentinel-2 cloudless by EOX"   # shown on the minimap; full credit: s2maps.eu
USER_AGENT = "Veloscape/0.1 (personal indoor cycling simulator)"
MAX_ZOOM = 14          # ~6 m per pixel in the UK; the imagery itself is 10 m
MAX_TILES = 400
MAX_PX = 2048


def _cache_dir() -> str:
    base = os.environ.get("VELOSCAPE_CACHE") or os.path.join(os.path.expanduser("~"), ".veloscape", "cache")
    return os.path.join(base, "s2cloudless")


def _read_route_xz(world_dir: str, manifest: dict) -> np.ndarray:
    with open(os.path.join(world_dir, manifest["route"]["file"]), "rb") as f:
        n = struct.unpack("<I", f.read(4))[0]
        raw = zlib.decompress(f.read())
    arr = np.frombuffer(raw[:n], dtype="<f4").reshape(-1, int(manifest["route"].get("stride", 8)))
    return arr[:, [0, 2]].astype(np.float64)


def _tile(session, z, x, y):
    for layer in LAYERS:
        path = os.path.join(_cache_dir(), layer, str(z), str(x), f"{y}.jpg")
        if os.path.exists(path):
            return Image.open(path).convert("RGB")
        from .netguard import check
        check(f"satellite tile {layer} {z}/{x}/{y}")
        try:
            r = session.get(URL.format(layer=layer, z=z, x=x, y=y), timeout=30)
        except Exception:  # noqa: BLE001
            continue
        if r.status_code == 200 and r.headers.get("content-type", "").startswith("image"):
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "wb") as f:
                f.write(r.content)
            return Image.open(BytesIO(r.content)).convert("RGB")
    return None


def build_satellite(world_dir: str, log=print) -> str | None:
    import requests

    with open(os.path.join(world_dir, "world.json"), "r", encoding="utf-8") as f:
        manifest = json.load(f)
    proj = Projection.from_manifest(manifest)   # journeys: the shared plane, shifted (gpx.Projection)
    xz = _read_route_xz(world_dir, manifest)
    # A square around the route (the minimap is square), with some margin.
    mn, mx = xz.min(0), xz.max(0)
    ctr = (mn + mx) / 2
    half = float(max(mx - mn)) / 2 * 1.12 + 250.0
    x0, z0, x1, z1 = ctr[0] - half, ctr[1] - half, ctr[0] + half, ctr[1] + half
    side = 2 * half
    npx = int(np.clip(side / 5.0, 512, MAX_PX))
    mpp = side / npx
    lat0 = proj.lat0
    z = int(np.clip(math.ceil(math.log2(156543.03 * math.cos(math.radians(lat0)) / mpp)), 6, MAX_ZOOM))

    def merc(lat, lon, zz):
        nn = 2.0 ** zz
        lat = np.radians(np.clip(lat, -85.0, 85.0))
        return (np.asarray(lon) + 180.0) / 360.0 * nn, (1.0 - np.arcsinh(np.tan(lat)) / math.pi) / 2.0 * nn

    corners_lat, corners_lon = proj.to_latlon(np.array([x0, x1, x0, x1]), np.array([z0, z0, z1, z1]))
    while True:
        tx, ty = merc(corners_lat, corners_lon, z)
        tx0, tx1 = int(np.floor(tx.min())), int(np.floor(tx.max()))
        ty0, ty1 = int(np.floor(ty.min())), int(np.floor(ty.max()))
        if (tx1 - tx0 + 1) * (ty1 - ty0 + 1) <= MAX_TILES or z <= 6:
            break
        z -= 1
    jobs = [(x, y) for y in range(ty0, ty1 + 1) for x in range(tx0, tx1 + 1)]
    log(f"Satellite map: {len(jobs)} Sentinel-2 tiles at zoom {z} ({mpp:.1f} m/pixel)")
    mosaic = np.full(((ty1 - ty0 + 1) * 256, (tx1 - tx0 + 1) * 256, 3), 40, np.uint8)
    with requests.Session() as session:
        session.headers["User-Agent"] = USER_AGENT
        with ThreadPoolExecutor(4) as pool:
            tiles = list(pool.map(lambda j: _tile(session, z, j[0], j[1]), jobs))
    missing = 0
    for (x, y), im in zip(jobs, tiles):
        if im is None:
            missing += 1
            continue
        r, c = (y - ty0) * 256, (x - tx0) * 256
        mosaic[r:r + 256, c:c + 256] = np.asarray(im.resize((256, 256)))
    if missing == len(jobs):
        raise RuntimeError("no satellite tiles could be downloaded")
    if missing:
        log(f"  {missing} satellite tiles missing")
    # Resample onto the local grid: row 0 = north (smallest z), column 0 = west.
    g = (np.arange(npx) + 0.5) * mpp
    GX, GZ = np.meshgrid(x0 + g, z0 + g)
    lat, lon = proj.to_latlon(GX, GZ)
    mx_, my_ = merc(lat, lon, z)
    coords = [(my_ - ty0) * 256 - 0.5, (mx_ - tx0) * 256 - 0.5]
    out = np.stack([map_coordinates(mosaic[..., k].astype(np.float32), coords, order=1, mode="nearest")
                    for k in range(3)], -1)
    # Gentle contrast stretch (same for all channels, so colours don't shift).
    lo, hi = np.percentile(out, 1.0), np.percentile(out, 99.6)
    out = (out - lo) / max(hi - lo, 1.0)
    out = np.power(np.clip(out, 0, 1), 0.9) * 255.0
    img = Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), "RGB")
    img.save(os.path.join(world_dir, "satellite.jpg"), quality=88)
    meta = {"file": "satellite.jpg", "x0": round(x0, 1), "z0": round(z0, 1), "x1": round(x1, 1),
            "z1": round(z1, 1), "attribution": ATTRIBUTION}
    with open(os.path.join(world_dir, "satellite.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f)
    log(f"  Satellite map written ({npx}x{npx} px)")
    return os.path.join(world_dir, "satellite.jpg")
