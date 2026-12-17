"""Vectorised, seeded 2D gradient noise (Perlin-style) for numpy arrays."""
from __future__ import annotations

import numpy as np


class Noise:
    """ox, oz: where this world's (0, 0) lies in its journey's shared plane (gpx.Projection; 0 for ordinary
    worlds). Callers sample at (x + ox, z + oz) - `at(x, z)` - so every section of a journey draws the
    same noise at the same spot (the terrain's fine relief, land cover, field patterns) and the sections
    meet without a step or a seam."""

    def __init__(self, seed: int, ox: float = 0.0, oz: float = 0.0):
        rng = np.random.default_rng(seed & 0xFFFFFFFF)
        p = rng.permutation(256).astype(np.int32)
        self.perm = np.concatenate([p, p])
        ang = rng.random(256) * np.pi * 2
        self.gx = np.cos(ang)
        self.gy = np.sin(ang)
        self.ox = float(ox)
        self.oz = float(oz)

    def at(self, x, z):
        """(x, z) in the shared plane (journeys); unchanged for ordinary worlds."""
        if self.ox == 0.0 and self.oz == 0.0:
            return x, z
        return np.asarray(x, dtype=np.float64) + self.ox, np.asarray(z, dtype=np.float64) + self.oz

    def perlin(self, x: np.ndarray, y: np.ndarray) -> np.ndarray:
        """Gradient noise, roughly in [-1, 1]."""
        x = np.asarray(x, dtype=np.float64)
        y = np.asarray(y, dtype=np.float64)
        x0 = np.floor(x)
        y0 = np.floor(y)
        fx = x - x0
        fy = y - y0
        xi = x0.astype(np.int64) & 255
        yi = y0.astype(np.int64) & 255
        perm = self.perm

        def grad(ix, iy, dx, dy):
            h = perm[perm[ix] + iy]
            return self.gx[h] * dx + self.gy[h] * dy

        n00 = grad(xi, yi, fx, fy)
        n10 = grad(xi + 1, yi, fx - 1, fy)
        n01 = grad(xi, yi + 1, fx, fy - 1)
        n11 = grad(xi + 1, yi + 1, fx - 1, fy - 1)
        u = fx * fx * fx * (fx * (fx * 6 - 15) + 10)
        v = fy * fy * fy * (fy * (fy * 6 - 15) + 10)
        nx0 = n00 + u * (n10 - n00)
        nx1 = n01 + u * (n11 - n01)
        return (nx0 + v * (nx1 - nx0)) * 1.41

    def fbm(self, x, y, octaves: int = 5, lacunarity: float = 2.03, gain: float = 0.5) -> np.ndarray:
        amp = 1.0
        freq = 1.0
        total = 0.0
        norm = 0.0
        for o in range(octaves):
            total = total + amp * self.perlin(x * freq + o * 17.31, y * freq - o * 9.17)
            norm += amp
            amp *= gain
            freq *= lacunarity
        return total / norm

    def ridged(self, x, y, octaves: int = 5) -> np.ndarray:
        """Ridged multifractal in [0, 1]."""
        amp = 0.5
        freq = 1.0
        total = 0.0
        norm = 0.0
        weight = 1.0
        for o in range(octaves):
            n = 1.0 - np.abs(self.perlin(x * freq + o * 31.7, y * freq + o * 11.3))
            n = n * n * weight
            weight = np.clip(n * 2, 0, 1)
            total = total + n * amp
            norm += amp
            amp *= 0.5
            freq *= 2.0
        return total / norm


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def hash01(*ints: np.ndarray | int, seed: int = 0) -> np.ndarray:
    """Deterministic integer hash to [0,1) for arrays of ints."""
    h = np.full(np.broadcast(*[np.asarray(i) for i in ints]).shape, (seed ^ 0x811C9DC5) & 0xFFFFFFFF, dtype=np.uint64)
    for v in ints:
        h = (h ^ (np.asarray(v).astype(np.int64).astype(np.uint64) & np.uint64(0xFFFFFFFF))) * np.uint64(0x01000193)
        h &= np.uint64(0xFFFFFFFF)
    h ^= h >> np.uint64(13)
    h = (h * np.uint64(0x5BD1E995)) & np.uint64(0xFFFFFFFF)
    h ^= h >> np.uint64(15)
    return h.astype(np.float64) / 4294967296.0
