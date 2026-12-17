"""Binary formats shared with the Godot game.

*.zf32 : u32 little-endian raw byte length + zlib(float32 LE array)
*.inst : u32 raw length + zlib(blob); blob = u32 type count, then per type:
         u8 name length, name (utf-8), u32 instance count, u32 floats per instance,
         u32 x4 instance counts per 256 m sub-cell (row-major 2x2), float32 data sorted by sub-cell
"""
from __future__ import annotations

import json
import os
import struct
import zlib

import numpy as np
from PIL import Image


def write_zf32(path: str, arr: np.ndarray):
    raw = np.ascontiguousarray(arr, dtype="<f4").tobytes()
    with open(path, "wb") as f:
        f.write(struct.pack("<I", len(raw)))
        f.write(zlib.compress(raw, 6))


def write_png(path: str, arr: np.ndarray):
    mode = "RGBA" if arr.ndim == 3 and arr.shape[2] == 4 else "L"
    Image.fromarray(arr, mode).save(path, optimize=False, compress_level=6)


def write_instances(path: str, types: dict[str, np.ndarray], tile_size: float = 512.0) -> dict[str, int]:
    half = tile_size / 2
    parts = [struct.pack("<I", len(types))]
    counts = {}
    for name, data in types.items():
        # Sort instances into the 2x2 sub-cells of the tile (origin x at col 3, z at col 11, tile-local).
        cx = np.clip((data[:, 3] // half).astype(int), 0, 1)
        cz = np.clip((data[:, 11] // half).astype(int), 0, 1)
        cell = cz * 2 + cx
        order = np.argsort(cell, kind="stable")
        data = np.ascontiguousarray(data[order], dtype="<f4")
        cell_counts = np.bincount(cell, minlength=4)[:4]
        nb = name.encode()
        parts.append(struct.pack("<B", len(nb)) + nb + struct.pack("<II", data.shape[0], data.shape[1]))
        parts.append(struct.pack("<4I", *[int(c) for c in cell_counts]))
        parts.append(data.tobytes())
        counts[name] = int(data.shape[0])
    raw = b"".join(parts)
    with open(path, "wb") as f:
        f.write(struct.pack("<I", len(raw)))
        f.write(zlib.compress(raw, 6))
    return counts


def write_json(path: str, obj):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(obj, f, separators=(",", ":"))


def ensure_dir(path: str):
    os.makedirs(path, exist_ok=True)
    return path
