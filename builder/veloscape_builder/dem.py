"""Real-world elevation from AWS Terrain Tiles (Mapzen 'terrarium' encoding).

Free, global, no account or key. Data is a blend of SRTM, NED, ETOPO, national
LiDAR etc. (see https://github.com/tilezen/joerd/blob/master/docs/attribution.md).
Tiles are cached on disk so a route only downloads once.
"""
from __future__ import annotations

import io
import math
import os
from concurrent.futures import ThreadPoolExecutor

import numpy as np
from PIL import Image
from scipy.ndimage import map_coordinates, spline_filter

TILE_URLS = [
    "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png",
    "https://elevation-tiles-prod.s3.amazonaws.com/terrarium/{z}/{x}/{y}.png",
]
NPAD = 12          # scipy pads by this much for mode "nearest" before its spline filter
USER_AGENT = "Veloscape/0.1 (personal indoor cycling simulator)"


def _lonlat_to_tile(lon, lat, z):
    n = 2.0 ** z
    x = (np.asarray(lon) + 180.0) / 360.0 * n
    lat_r = np.radians(np.asarray(lat))
    y = (1.0 - np.log(np.tan(lat_r) + 1.0 / np.cos(lat_r)) / math.pi) / 2.0 * n
    return x, y


class DemMosaic:
    """A stitched block of terrarium tiles with bicubic sampling by lat/lon."""

    def __init__(self, heights: np.ndarray, z: int, tx0: int, ty0: int):
        self.h = heights
        self.z = z
        self.tx0 = tx0
        self.ty0 = ty0
        self._coef = None

    def __getstate__(self):
        d = self.__dict__.copy()
        d["_coef"] = None          # rebuilt in each worker process rather than pickled (twice the size)
        return d

    def sample(self, lat, lon) -> np.ndarray:
        fx, fy = _lonlat_to_tile(lon, lat, self.z)
        px = (fx - self.tx0) * 256 - 0.5
        py = (fy - self.ty0) * 256 - 0.5
        shape = np.shape(px)
        # The bicubic spline's coefficients for the whole mosaic, worked out once. map_coordinates with
        # its default prefilter recomputed them over the entire mosaic on EVERY call (~28 ms each, ~15 s
        # a build); this is exactly what it does inside, so the heights are identical.
        # (Like map_coordinates, the mosaic is padded by NPAD edge copies before filtering.)
        if getattr(self, "_coef", None) is None:
            self._coef = spline_filter(np.pad(self.h, NPAD, mode="edge"), order=3, output=np.float64, mode="nearest")
        out = map_coordinates(self._coef, [np.ravel(py) + NPAD, np.ravel(px) + NPAD], order=3, mode="nearest", output=self.h.dtype,
                              prefilter=False)
        return out.reshape(shape)


def _cache_dir() -> str:
    base = os.environ.get("VELOSCAPE_CACHE") or os.path.join(os.path.expanduser("~"), ".veloscape", "cache")
    d = os.path.join(base, "terrarium")
    os.makedirs(d, exist_ok=True)
    return d


def _fetch_tile(z: int, x: int, y: int, session) -> np.ndarray:
    path = os.path.join(_cache_dir(), str(z), str(x), f"{y}.png")
    data = None
    if os.path.exists(path):
        with open(path, "rb") as f:
            data = f.read()
    else:
        from .netguard import check
        check(f"elevation tile {z}/{x}/{y}")
        last_err = None
        for url in TILE_URLS:
            try:
                r = session.get(url.format(z=z, x=x, y=y), timeout=30)
                if r.status_code == 200:
                    data = r.content
                    break
                last_err = RuntimeError(f"HTTP {r.status_code}")
            except Exception as e:  # noqa: BLE001
                last_err = e
        if data is None:
            raise RuntimeError(f"Failed to download elevation tile {z}/{x}/{y}: {last_err}")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(data)
    img = np.asarray(Image.open(io.BytesIO(data)).convert("RGB"), dtype=np.float64)
    return img[..., 0] * 256.0 + img[..., 1] + img[..., 2] / 256.0 - 32768.0


def fetch_dem(lat_min, lat_max, lon_min, lon_max, zoom=13, progress=None) -> DemMosaic:
    import requests

    fx0, fy1 = _lonlat_to_tile(lon_min, lat_min, zoom)
    fx1, fy0 = _lonlat_to_tile(lon_max, lat_max, zoom)
    tx0, tx1 = int(math.floor(fx0)) - 1, int(math.floor(fx1)) + 1
    ty0, ty1 = int(math.floor(fy0)) - 1, int(math.floor(fy1)) + 1
    nx, ny = tx1 - tx0 + 1, ty1 - ty0 + 1
    if nx * ny > 2500:
        raise RuntimeError(f"Area too large for zoom {zoom} ({nx * ny} tiles); use a lower --dem-zoom")
    mosaic = np.zeros((ny * 256, nx * 256), dtype=np.float32)

    session = requests.Session()
    session.headers["User-Agent"] = USER_AGENT
    jobs = [(x, y) for y in range(ty0, ty1 + 1) for x in range(tx0, tx1 + 1)]
    done = 0

    def work(job):
        x, y = job
        return job, _fetch_tile(zoom, x, y, session)

    with ThreadPoolExecutor(max_workers=8) as ex:
        for (x, y), h in ex.map(work, jobs):
            mosaic[(y - ty0) * 256:(y - ty0 + 1) * 256, (x - tx0) * 256:(x - tx0 + 1) * 256] = h
            done += 1
            if progress and done % 8 == 0:
                progress(done / len(jobs), f"Elevation tiles {done}/{len(jobs)}")
    # Clamp sea / no-data artefacts.
    np.maximum(mosaic, -50, out=mosaic)
    return DemMosaic(mosaic, zoom, tx0, ty0)
