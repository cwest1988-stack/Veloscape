"""Pixel-art beach sand for the HD-2D ground (owner, 10 Dec 2026: "Add sandy beach and pier", for the Coast to Coast's
finish at Roker). Made in code (no photo to download): a pale golden sand in its own 7-colour palette, faint wind
ripples, darker grains and the odd shell fleck, seamless (every pattern repeats exactly across the tile).

    .venv\\Scripts\\python.exe -I tools\\make_sand_pixel_art.py [--check <png>]

Writes assets/textures_px/sand_albedo.png (72 x 72 texels = 3 m at 24 per metre, like mud), sand_normal.png and
sand_far.png (72 x 72 = 9 m at 8 per metre, the far tile terrain.gdshader draws where near texels are under a pixel).
textures.gd layer 9 "sand"."""
import os
import sys

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "textures_px")
N = 72
# light to dark (sRGB); the last two are rare flecks
PALETTE = np.array([(241, 228, 193), (233, 216, 175), (224, 204, 160), (214, 191, 146), (201, 176, 131),
                    (184, 157, 114), (162, 136, 98)], np.float64)
SHELL = np.array((247, 242, 230), np.float64)


def _noise(rng, n, cutoff):
    """Periodic smooth noise in 0..1: white noise low-passed in the frequency domain (wraps at the tile edge)."""
    f = np.fft.fft2(rng.standard_normal((n, n)))
    k = np.fft.fftfreq(n) * n
    kk = np.sqrt(k[None, :] ** 2 + k[:, None] ** 2)
    v = np.real(np.fft.ifft2(f * np.exp(-(kk / cutoff) ** 2)))
    return (v - v.min()) / max(v.max() - v.min(), 1e-9)


def _fields(seed, n, ripple_k, cut_lo, cut_mid):
    rng = np.random.default_rng(seed)
    y, x = np.mgrid[0:n, 0:n].astype(np.float64)
    lo = _noise(rng, n, cut_lo)
    mid = _noise(rng, n, cut_mid)
    kx, ky = ripple_k
    ph = 2 * np.pi * (kx * x + ky * y) / n + 1.6 * (mid - 0.5)          # wavy ripple crests
    rip = 0.5 + 0.5 * np.sin(ph)
    amp = np.clip((lo - 0.25) * 1.6, 0.0, 1.0)                          # ripples in patches, smooth sand between
    grain = rng.random((n, n))
    height = rip * amp * 0.8 + lo * 0.4
    shade = 0.12 * lo + 0.30 * mid + 0.22 * (rip * (0.4 + 0.6 * amp)) + 0.30 * (grain - 0.5)
    return shade, height, rng


def _paint(shade, rng, fleck_dark, fleck_shell):
    n = shade.shape[0]
    q = np.quantile(shade, [0.14, 0.34, 0.58, 0.80, 0.93])               # 6 tones; brightest most common
    idx = 5 - np.searchsorted(q, shade)                                 # high shade = light colour (0)
    idx = np.clip(idx, 0, 5)
    img = PALETTE[idx]
    r = rng.random((n, n))
    img[r < fleck_dark] = PALETTE[6]
    img[(r > 1 - fleck_shell)] = SHELL
    return img.astype(np.uint8)


def _normal(height, strength):
    dx = (np.roll(height, -1, 1) - np.roll(height, 1, 1)) * 0.5 * strength
    dy = (np.roll(height, -1, 0) - np.roll(height, 1, 0)) * 0.5 * strength
    n = np.dstack([-dx, dy, np.ones_like(dx)])                           # OpenGL style (green up)
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    return ((n * 0.5 + 0.5) * 255).round().astype(np.uint8)


def main():
    os.makedirs(OUT, exist_ok=True)
    shade, height, rng = _fields(20261210, N, (11, 4), 3.0, 14.0)        # near: 3 m, ripples ~26 cm apart
    Image.fromarray(_paint(shade, rng, 0.012, 0.004)).save(os.path.join(OUT, "sand_albedo.png"))
    Image.fromarray(_normal(height, 1.4)).save(os.path.join(OUT, "sand_normal.png"))
    fshade, _fh, frng = _fields(77, N, (17, 6), 4.0, 16.0)              # far: 9 m, broader patches
    Image.fromarray(_paint(fshade, frng, 0.006, 0.002)).save(os.path.join(OUT, "sand_far.png"))
    print("sand tiles written to", OUT)
    if "--check" in sys.argv:
        out = sys.argv[sys.argv.index("--check") + 1]
        a = Image.open(os.path.join(OUT, "sand_albedo.png"))
        big = Image.new("RGB", (N * 3, N * 3))
        for i in range(3):
            for j in range(3):
                big.paste(a, (i * N, j * N))                            # 3 x 3 repeats: the seams should not show
        big.resize((N * 3 * 4, N * 3 * 4), Image.NEAREST).save(out)
        print("check picture", out)


if __name__ == "__main__":
    main()
