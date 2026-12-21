"""Veloscape HD-2D: pixel-art textures made from the real ones (owner, 28 Nov 2026: "OCTOPATH TRAVELLER
STYLE 2.5d PIXEL ART", after smooth photo textures and a screen-wide pixel filter were both wrong).

  .venv\\Scripts\\python.exe tools\\make_pixel_art.py [--check <png>] [--ppm 32 [--out-suffix 32]] [--houses]
      [--photo-ground] [--dest <dir>]

Octopath's world is 3D geometry wearing LOW-RESOLUTION, HARD-EDGED, FEW-COLOUR textures. So every texture
the HD-2D game shows is redrawn here as a pixel-art tile at 24 texels per metre: the real texture is
averaged down to the tile's texel size (so its detail is true to life), sharpened a little, given a
touch more contrast and colour, and cut to a small palette of its own (8-14 colours, no dithering).
The game reads each texel exactly (nearest), so texels are crisp squares on the surfaces.

Writes (only game_hd2d reads these; the main game keeps its own textures):
- assets/textures_px/<name>_albedo.png / _normal.png  ground layers, tarmac, garden-wall brick, field-wall
  stone, at their native texel size (textures.gd looks here first and enlarges without smoothing)
- assets/textures/paving_px/  surf_<n>.png + surf_<n>_nr.png + paving.json (sizes rounded to whole texels)
- assets/textures/house_kit_photo/  wall_<n>.png / roof_<n>.png + _n.png + kit_photo.json: the photo
  finishes of tools/make_house_photo_textures.py as pixel art (a brick course = 3 texels, roof rows 4-5).
  ONLY with --houses (and only at 24 / m with no suffix): that folder is protected now (the main game's
  installed copy; the fork's houses have their own kit, house_kit_px), so no run touches it by accident.

Street surfaces drawn as pixel art, not photos (HD-2D review R1, 29 Nov 2026: the photo-quantised tarmac read
as "brown digital camouflage", the red herringbone paving filled 15% of the frame, the grass was lime where
the reference street, 10.jpg, is olive-gold). These tiles are AUTHORED here texel by texel instead of cut from
a photo: tarmac = a mid grey aggregate (4-5 tones; single light chips on ~10% of texels, dark pits on ~5%, no
cluster over 2 texels; the photo only says where the chips and pits go); concrete / pale flags = large slabs
(each one of 2-3 tones, a 1-texel dark joint with a 1-texel lit edge, a sparse stain or crack); York stone =
random-length flags in courses; grass / meadow = olive-gold turf (hue ~74, saturation ~0.5 in the tile; pale
single-texel flecks on ~6% of texels, dark 2-3 texel clump shadows, light tips). Each ground layer also gets a
FAR tile (<name>_far.png, 8 texels per metre, three times the near tile's size): terrain.gdshader draws it
where the near texels are smaller than a screen pixel, so the drone sees clumps instead of mipmap mush.
The tarmac leans a touch cool and the flags and kerbs are a neutral grey: the evening sun (--time=18.4) adds about
0.15-0.2 of orange saturation on screen (white paint renders hue 36 / saturation 0.29), while open shade beside a
lawn turns a cool grey blue. --photo-ground writes the old photo-cut tiles.

Road option (HD-2D spec C6 b: the houses are drawn at 32 texels per metre now, the road and ground at 24):
--ppm 32 makes the same ground / tarmac / brick / stone / paving tiles at 32 / m into a SEPARATE set,
assets/textures_px32/ and assets/textures/paving_px32/ (the folder suffix is --out-suffix, by default the
ppm), which the fork reads with --px-set=32 (that also puts the shaders' texel grid, pixel_ppm, at 32: a tile
is only drawn texel for texel on its own grid; game_hd2d textures.gd apply_px_grid). Every tile keeps its
size in metres where that is a whole number of texels at the new density (the shaders' LAYER_SCALE 2.5 /
2.25 / 3 / 6 / 7 m, tarmac 3 m, garden-wall brick 3.5 x 1.75 m all are); paving sizes are rounded to whole
texels and written to its paving.json as before; field-wall stone (44 / 24 m, fixed in props.gdshader) is
not whole at 32 and gets the nearest, 59 texels. A non-default set never writes the house finishes
(house_kit_photo belongs to the 24 / m set; the houses have their own kit, house_kit_px), and the default set
writes them only with --houses. --dest <dir> writes everything under <dir> in the same layout instead of the
project (to compare a run with what is installed).
"""
import argparse
import json
import os
import sys

import numpy as np
from PIL import Image, ImageEnhance, ImageFilter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_house_photo_textures as hp  # noqa: E402

ROOT = hp.ROOT
TEX = os.path.join(ROOT, "assets", "textures")
PX = os.path.join(ROOT, "assets", "textures_px")
PAVE_OUT = os.path.join(TEX, "paving_px")
HOUSE_OUT = hp.OUT
PPM = 24
BIG = 1024

# ground layers: metres per repeat in the HD-2D game (textures.gd LAYER_SCALE there), palette size
GROUND = {"grass": (2.5, 9), "meadow": (2.5, 9), "forest_floor": (3.0, 10), "soil": (3.0, 8), "rock": (7.0, 10),
          "heath": (3.0, 10), "gravel": (2.25, 9), "snow": (6.0, 5), "mud": (3.0, 8)}
EXTRA = {"asphalt": (3.0, 7), "wall_stone": (44 / 24, 12)}
sheet = []


def find(base):
    for ext in (".jpg", ".png", ".jpeg"):
        p = os.path.join(TEX, base + ext)
        if os.path.exists(p):
            return p
    return None


def pixel_art(img, w, h, colours, contrast=1.12, colour=1.15, sharpen=70):
    """The picture as a w x h pixel-art tile with its own small palette."""
    small = img.convert("RGB").resize((w, h), Image.BOX)
    if sharpen:
        small = small.filter(ImageFilter.UnsharpMask(radius=1, percent=sharpen, threshold=0))
    small = ImageEnhance.Contrast(small).enhance(contrast)
    small = ImageEnhance.Color(small).enhance(colour)
    q = small.quantize(colors=colours, method=Image.Quantize.MEDIANCUT, kmeans=4, dither=Image.Dither.NONE)
    return q.convert("RGB")


def relief(col, nrm, k):
    """The colour picture shaded by its normal map as if lit from above: the under-edge of every tile and
    brick darker, its upper edge lighter, so rows and joints survive being drawn small."""
    a = np.asarray(col.convert("RGB")).astype(np.float64)
    ny = np.asarray(nrm.convert("RGB").resize(col.size, Image.LANCZOS)).astype(np.float64)[..., 1] / 127.5 - 1.0
    a *= np.clip(1.0 + k * (ny - ny.mean()), 0.45, 1.6)[..., None]
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))


def small_data(img, w, h):
    """A data map (normals, roughness) averaged to the texel grid, not recoloured."""
    return img.resize((w, h), Image.BOX)


def big(img):
    return img.resize((BIG, BIG), Image.NEAREST)


# ---- authored street surfaces (see the docstring) ----
FAR_PPM = 8           # texels per metre of the far ground tiles (whole for every LAYER_SCALE; 1/3 of 24, 1/4 of 32)
FAR_K = 3             # a far tile covers FAR_K x FAR_K near tiles (terrain.gdshader FAR_K)
PHOTO_GROUND = False  # --photo-ground: the old photo-cut grass, meadow, tarmac and paving


def smooth_noise(n, period_px, rng):
    """Seamless (periodic) smooth noise on an n x n tile, features about period_px texels across, 0..1."""
    f = np.fft.fft2(rng.random((n, n)))
    k = np.fft.fftfreq(n)
    r2 = k[None, :] ** 2 + k[:, None] ** 2
    f *= np.exp(-r2 * (period_px ** 2) * 2.0)
    a = np.real(np.fft.ifft2(f))
    a -= a.min()
    return a / max(a.max(), 1e-9)


def rank01(a):
    """Each value's rank in the tile, 0..1 (so thresholds are shares of the texels)."""
    r = np.empty(a.size)
    r[np.argsort(a, axis=None)] = np.arange(a.size)
    return (r / max(a.size - 1, 1)).reshape(a.shape)


def pick_sparse(score, share, max_cluster, forbid=None):
    """The highest-scoring texels, `share` of the tile, in clusters of at most max_cluster texels (8-neighbours,
    the tile wrapping round), so a chip or a pit is one texel, or two side by side, never a blotch."""
    n = score.shape[0]
    want = int(round(share * score.size))
    lab = np.full(score.shape, -1, dtype=np.int64)
    sizes = []
    got = 0
    for idx in np.argsort(-score, axis=None):
        if got >= want:
            break
        y, x = divmod(int(idx), n)
        if forbid is not None and forbid[y, x]:
            continue
        near = {int(lab[(y + dy) % n, (x + dx) % n]) for dy in (-1, 0, 1) for dx in (-1, 0, 1) if dy or dx}
        near.discard(-1)
        if not near:
            lab[y, x] = len(sizes)
            sizes.append(1)
        elif len(near) == 1 and sizes[next(iter(near))] < max_cluster:
            c = next(iter(near))
            lab[y, x] = c
            sizes[c] += 1
        else:
            continue
        got += 1
    return lab >= 0


def to_img(idx, palette):
    return Image.fromarray(np.asarray(palette, dtype=np.uint8)[idx])


def photo_detail(name, n):
    """The photo's fine detail at the tile's texel size (high-pass, ranked 0..1), or None without a photo: it
    only decides WHERE chips, pits and darker texels go, so the grain is true to life, not a dice roll."""
    src = find(name + "_albedo")
    if src is None:
        return None
    g = np.asarray(Image.open(src).convert("L").resize((n, n), Image.BOX)).astype(np.float64)
    blur = np.real(np.fft.ifft2(np.fft.fft2(g) * np.exp(-(np.fft.fftfreq(n)[None, :] ** 2 + np.fft.fftfreq(n)[:, None] ** 2) * 18.0)))
    return rank01(g - blur)


def tarmac_tile(n, base, rng, detail=None):
    """Tarmac as pixel art: a mid grey aggregate. Tones (darkest first): pit, shade, base, light, chip.
    base = the base tone (sRGB). About 55% base, 17% shade, 13% light, chips 10% and pits 5%. Chips and pits are
    single texels or pairs; the shade and light texels groups of at most 3 (F2 road pass, 29 Nov 2026: picked by
    rank they ran into 14-23 texel smudges, a faint camouflage again). The photo's own fine detail only decides
    where each goes, so the grain is true to life, not a dice roll."""
    b = np.asarray(base, dtype=np.float64)
    pal = [b * 0.74, b * 0.93, b, b * 1.07, np.minimum(b * 1.19 + np.array([5.0, 3.0, 0.0]), 255)]
    d = detail if detail is not None else rng.random((n, n))
    d = 0.8 * d + 0.2 * rng.random((n, n))
    idx = np.full((n, n), 2)
    chips = pick_sparse(d + rng.random((n, n)) * 0.05, 0.10, 2)
    pits = pick_sparse(1.0 - d + rng.random((n, n)) * 0.05, 0.05, 2, forbid=chips)
    shade = pick_sparse(1.0 - d + rng.random((n, n)) * 0.3, 0.17, 3, forbid=chips | pits)
    light = pick_sparse(d + rng.random((n, n)) * 0.3, 0.13, 3, forbid=chips | pits | shade)
    idx[shade] = 1
    idx[light] = 3
    idx[chips] = 4
    idx[pits] = 0
    return to_img(idx, pal)


def flag_tile(n, slab_l, slab_w, tones, rng, stain=0.03, cracks=0.12):
    """Large concrete / pale flags: slabs slab_l texels along the road (x) by slab_w across (y), courses half a
    slab on; each slab one of the given tones (2-3), a 1-texel dark joint along its near and left edges and a
    1-texel lit edge just inside it; a few single darker stains and the odd 1-texel crack. Palette: tones...,
    joint, lit, stain."""
    t = [np.asarray(c, dtype=np.float64) for c in tones]
    mean = sum(t) / len(t)
    pal = t + [mean * 0.60, np.minimum(mean * 1.11, 255), mean * 0.87]     # (joint 0.56 read as heavy black lines)
    J, L, S = len(t), len(t) + 1, len(t) + 2
    idx = np.zeros((n, n), dtype=np.int64)
    courses = n // slab_w
    for y in range(n):
        c = y // slab_w
        ly = y - c * slab_w
        off = (c % 2) * (slab_l // 2)
        for x in range(n):
            sx = (x + off) % n
            k = sx // slab_l
            lx = sx - k * slab_l
            h = (k * 7919 + c * 104729 + 13) % 1000 / 1000.0
            tone = 0 if h < 0.42 else (1 if h < 0.78 or len(t) < 3 else 2)
            idx[y, x] = J if (lx == 0 or ly == 0) else (L if (lx == 1 or ly == 1) else tone)
    inner = idx < J
    # weathering: inside each slab ~14% of texels take the next tone, in soft little patches (concrete, not plastic)
    mot = rank01(smooth_noise(n, 2.5, rng) * 0.6 + rng.random((n, n)) * 0.4) > 0.86
    idx[inner & mot] = (idx[inner & mot] + 1) % len(t)
    st = pick_sparse(rng.random((n, n)), stain * inner.mean(), 2, forbid=~inner)
    idx[st] = S
    # the odd hairline crack: a short diagonal of joint-dark texels across a slab
    for c in range(courses):
        for k in range(n // slab_l):
            if rng.random() < cracks:
                off = (c % 2) * (slab_l // 2)
                x0 = (k * slab_l + 2 + int(rng.integers(0, max(slab_l - 6, 1))) - off) % n
                y0 = c * slab_w + 2
                dx = 1 if rng.random() < 0.5 else -1
                for i in range(int(rng.integers(3, max(slab_w - 2, 4)))):
                    yy, xx = y0 + i, (x0 + dx * (i // 2)) % n
                    if yy < (c + 1) * slab_w - 1 and idx[yy, xx] < J:
                        idx[yy, xx] = S if i % 3 == 2 else J
    return to_img(idx, pal)


def york_tile(n, tones, rng):
    """York stone flags (village pavements): courses of different widths across the footway, flags of random
    length along it, each flag one of 4 buff-grey tones, 1-texel dark joints and a lit edge, a few stains."""
    t = [np.asarray(c, dtype=np.float64) for c in tones]
    mean = sum(t) / len(t)
    pal = t + [mean * 0.55, np.minimum(mean * 1.1, 255), mean * 0.86]
    J, L, S = len(t), len(t) + 1, len(t) + 2
    idx = np.zeros((n, n), dtype=np.int64)
    y = 0
    widths = []
    while y < n:
        w = int(rng.integers(max(n // 8, 8), max(n // 5, 10) + 1))
        w = n - y if n - y < w + 6 else w
        widths.append((y, w))
        y += w
    for ci, (y0, w) in enumerate(widths):
        x = int(rng.integers(0, n))
        cuts = []
        total = 0
        while total < n:
            ln = int(rng.integers(max(w, 10), max(int(w * 2.2), 14) + 1))
            ln = n - total if n - total < ln + 8 else ln
            cuts.append((total, ln))
            total += ln
        for k, (x0, ln) in enumerate(cuts):
            tone = int(rng.integers(0, len(t)))
            for yy in range(y0, y0 + w):
                for i in range(ln):
                    xx = (x + x0 + i) % n
                    idx[yy, xx] = J if (yy == y0 or i == 0) else (L if (yy == y0 + 1 or i == 1) else tone)
    inner = idx < J
    idx[pick_sparse(rng.random((n, n)), 0.04 * inner.mean(), 2, forbid=~inner)] = S
    return to_img(idx, pal)


def hsv(h, s, v):
    import colorsys
    return [round(c * 255) for c in colorsys.hsv_to_rgb(h / 360.0, s, v)]


def turf_tile(n, pal, rng, fleck=0.055, clump=0.03, tips=0.08, seeds=0.0, patch_px=6.0):
    """Turf as pixel art. pal: deep, dark, base, light, tip, fleck (+ seed). Broad soft patches decide how many
    texels are dark / base / light round about; dark clump shadows grow in groups of 2-3 texels away from the
    light (down / right in the tile), each with a light tip on the texel before it; pale flecks (clover, daisies)
    are single texels, never touching; meadows add straw seed heads."""
    p = smooth_noise(n, patch_px, rng)
    # dark and light texels in groups of at most 3, more of them where the broad patches say (by rank they ran
    # into 10-22 texel smudges, which read as camouflage up close and as speckled khaki from the drone)
    idx = np.full((n, n), 2)
    dk = pick_sparse((1.0 - p) * 0.45 + rng.random((n, n)) * 0.55, 0.17, 3)
    lt = pick_sparse(p * 0.45 + rng.random((n, n)) * 0.55, 0.13, 3, forbid=dk)
    idx[dk] = 1
    idx[lt] = 3
    # clump shadows: seeds in the darker patches, each 2-3 texels (seed + one or two down / right)
    seed = pick_sparse((1.0 - p) * 0.6 + rng.random((n, n)) * 0.4, clump, 1)
    owner = np.full((n, n), -1)                         # which clump a deep texel belongs to
    tip = np.zeros((n, n), bool)
    spots = list(zip(*np.nonzero(seed)))
    for c, (y, x) in enumerate(spots):
        owner[y, x] = c
    for c, (y, x) in enumerate(spots):
        steps = [(1, 0), (0, 1), (1, 1)]
        rng.shuffle(steps)
        for dy, dx in steps[: int(rng.integers(1, 3))]:
            yy, xx = (y + dy) % n, (x + dx) % n
            # grow only where it touches no other clump (so they stay 2-3 texels, never a blotch)
            if all(owner[(yy + j) % n, (xx + i) % n] in (-1, c) for j in (-1, 0, 1) for i in (-1, 0, 1)):
                owner[yy, xx] = c
        tip[(y - 1) % n, (x - 1) % n] = True              # the lit blade tips just above the shadow
    deep = owner >= 0
    idx[deep] = 0
    tip &= ~deep
    extra_tip = pick_sparse(p * 0.5 + rng.random((n, n)) * 0.5, max(tips - tip.mean(), 0.0), 2, forbid=deep | tip)
    idx[tip | extra_tip] = 4
    taken = (idx == 0) | (idx == 4)
    fl = pick_sparse(rng.random((n, n)) + p * 0.3, fleck, 1, forbid=taken)
    idx[fl] = 5
    if seeds > 0.0 and len(pal) > 6:
        sd = pick_sparse(rng.random((n, n)), seeds, 2, forbid=(idx == 0) | (idx >= 4))
        idx[sd] = 6
    return to_img(idx, pal)


# (F2 road pass: about 5 deg greener and the light tones a step lower than the first authored turf, which the
# evening sun turned khaki on screen (sunlit lawn hue 54 / saturation 0.71; 10.jpg 60 / 0.62); shaded lawn now
# about hue 72, sunlit about 60)
GRASS_PAL = [hsv(84, 0.62, 0.21), hsv(79, 0.56, 0.31), hsv(75, 0.50, 0.41), hsv(71, 0.47, 0.49),
             hsv(66, 0.43, 0.57), hsv(58, 0.24, 0.72)]
MEADOW_PAL = [hsv(80, 0.60, 0.20), hsv(75, 0.54, 0.30), hsv(71, 0.50, 0.39), hsv(67, 0.47, 0.47),
              hsv(62, 0.44, 0.55), hsv(55, 0.24, 0.70), hsv(46, 0.44, 0.58)]


# (V-017) Moor ground in the moor carpet's colours (hd_grass.gd _pick_moor; grass_atlas cells heather_*, moss_*,
# heather_rust_0, rush_0, scrag_*). Owner, 21 Dec 2026: the carpet faded out onto a flat ochre heath (cut from a photo,
# mean (125, 93, 25)) that showed as a line wherever the carpet ended. Drifts of dark heather and olive moss, rusty
# heather between them, pale moor grass and the odd grey stone; about the carpet's mean on screen.
HEATH_PAL = {"moss_deep": (44, 60, 31), "moss": (54, 72, 36), "moss_light": (66, 84, 41),
             "heather_deep": (60, 52, 47), "heather": (70, 60, 54), "heather_light": (82, 68, 61),
             "rust": (100, 66, 41), "rust_light": (116, 78, 46), "straw": (104, 100, 58), "stone": (92, 96, 88)}


def heath_tile(n, rng, patch_px=None):
    """Heather moor as pixel art: broad drifts (about 1 m) of heather and of moss, rust heather where a second
    noise is high, each class shaded light / deep in groups of 1-3 texels, then pale grass tips and stone flecks."""
    pp = patch_px or n / 9.0
    fine = rng.random((n, n))
    # ragged drift edges from a second, finer noise (not texel grain: single texels of purple in green ran into moire
    # rings once a texel was smaller than a screen pixel)
    p = rank01(smooth_noise(n, pp, rng) + 0.35 * smooth_noise(n, pp / 3.0, rng))   # heather .. moss
    q = rank01(smooth_noise(n, pp * 0.8, rng) + 0.3 * smooth_noise(n, pp / 3.0, rng))   # rust
    cls = np.where(p > 0.58, 1, 0)                     # 0 moss, 1 heather, 2 rust
    cls[(q > 0.84) & (p > 0.25)] = 2
    names = [["moss_deep", "moss", "moss_light"], ["heather_deep", "heather", "heather_light"],
             ["rust", "rust", "rust_light"]]
    keys = list(HEATH_PAL)
    idx = np.zeros((n, n), int)
    for c in range(3):
        m = cls == c
        dk = pick_sparse(np.where(m, fine, -1.0), 0.14 * m.mean(), 3) & m
        lt = pick_sparse(np.where(m, 1.0 - fine, -1.0), 0.10 * m.mean(), 2, forbid=dk) & m
        idx[m] = keys.index(names[c][1])
        idx[dk] = keys.index(names[c][0])
        idx[lt] = keys.index(names[c][2])
    tips = pick_sparse(rng.random((n, n)) + (1.0 - p) * 0.3, 0.035, 2)
    idx[tips] = keys.index("straw")
    st = pick_sparse(rng.random((n, n)), 0.008, 2, forbid=tips)
    idx[st] = keys.index("stone")
    return to_img(idx, [HEATH_PAL[k] for k in keys])


def authored(name, n, rng):
    """The authored near tile of a ground layer / the tarmac, or None (= cut from the photo as before)."""
    if PHOTO_GROUND:
        return None
    if name == "asphalt":
        return tarmac_tile(n, (103, 105, 109), rng, photo_detail("asphalt", n))
    if name == "grass":
        return turf_tile(n, GRASS_PAL, rng)
    if name == "meadow":
        return turf_tile(n, MEADOW_PAL, rng, fleck=0.035, clump=0.04, tips=0.1, seeds=0.04, patch_px=8.0)
    if name == "heath":
        return heath_tile(n, rng)
    return None


def far_tile(name, near, size_m, rng):
    """The far version of a ground tile: FAR_K x FAR_K near tiles at FAR_PPM texels per metre, with the same
    mean colour as the near tile. Turf is drawn again at that scale (clumps of 2-3 far texels, sparse daisy
    patches); every other layer is its near tile, tiled and box-averaged down, back on its own palette."""
    m = int(round(size_m * FAR_K * FAR_PPM))
    nm = np.asarray(near).reshape(-1, 3).astype(np.float64).mean(0)
    if name in ("grass", "meadow") and not PHOTO_GROUND:
        pal = GRASS_PAL if name == "grass" else MEADOW_PAL
        art = turf_tile(m, pal, rng, fleck=0.025, clump=0.06, tips=0.07, seeds=0.03 if name == "meadow" else 0.0,
                        patch_px=5.0)
    else:
        tiled = Image.new("RGB", (near.width * FAR_K, near.height * FAR_K))
        for j in range(FAR_K):
            for i in range(FAR_K):
                tiled.paste(near, (i * near.width, j * near.height))
        cols = len(np.unique(np.asarray(near).reshape(-1, 3), axis=0))
        art = tiled.resize((m, m), Image.BOX).quantize(colors=max(min(cols, 8), 2), method=Image.Quantize.MEDIANCUT,
                                                        kmeans=4, dither=Image.Dither.NONE).convert("RGB")
    a = np.asarray(art).astype(np.float64)
    a *= nm / np.maximum(a.reshape(-1, 3).mean(0), 1.0)
    if name == "heath":
        # (V-017) the purple / green drifts at full contrast ran into moire rings in the middle distance
        a = nm + (a - nm) * 0.45
    return Image.fromarray(np.clip(np.round(a), 0, 255).astype(np.uint8))


def flat_normal(n):
    return Image.new("RGB", (n, n), (128, 128, 255))


def ground():
    os.makedirs(PX, exist_ok=True)
    table = dict(GROUND)
    table.update(EXTRA)
    for name, (size_m, colours) in table.items():
        src = find(name + "_albedo")
        if src is None:
            print("  (no", name + "_albedo)")
            continue
        n = int(round(size_m * PPM))          # (whole at 24 and 32 / m, except wall_stone at 32: 58.7 -> 59)
        rng = np.random.default_rng(sum(map(ord, name)) * 131 + PPM)     # (fixed seeds: a re-run gives the same tiles)
        art = authored(name, n, rng)
        mine = art is not None
        if art is None:
            art = pixel_art(Image.open(src), n, n, colours)
        if name == "asphalt" and not mine:
            # a warm mid grey like the reference's tarmac (the photo is very dark): brightness only
            a = np.asarray(art).astype(np.float64)
            art = Image.fromarray(np.clip(a * (96.0 / max(a.mean(), 1.0)) * np.array([1.03, 1.0, 0.95]), 0, 255).astype(np.uint8))
        art.save(os.path.join(PX, name + "_albedo.png"))
        sheet.append(art.resize((192, 192), Image.NEAREST))
        nsrc = find(name + "_normal")
        if mine:
            flat_normal(n).save(os.path.join(PX, name + "_normal.png"))     # (drawn tiles carry their relief in colour)
        elif nsrc:
            small_data(Image.open(nsrc).convert("RGB"), n, n).save(os.path.join(PX, name + "_normal.png"))
        if name in GROUND:
            far = far_tile(name, art, size_m, rng)
            far.save(os.path.join(PX, name + "_far.png"))
            sheet.append(far.resize((192, 192), Image.NEAREST))
        print(f"  {name}: {n} x {n} texels ({n / PPM:.4g} m), " + ("authored" if mine else f"{colours} colours")
              + (f", far {int(round(size_m * FAR_K * FAR_PPM))} texels at {FAR_PPM} / m" if name in GROUND else ""))
    # garden-wall brick: the red house brick photo, one course = 3 texels (the old bricks texture has a
    # grey band along its foot, which showed as a rendered plinth on some walls and not others). The
    # repeat stays the same size in metres at any density (props.gdshader reads it as 3.5 x 1.75 m):
    # at 32 / m a course is 4 texels.
    im = Image.open(os.path.join(hp.SRC, "Bricks085_Color.jpg")).convert("RGB")
    nc = hp.courses(im)
    h = int(round(nc * 3 * PPM / 24))
    w = int(round(h * im.width / im.height))
    art = pixel_art(relief(im, Image.open(os.path.join(hp.SRC, "Bricks085_NormalGL.jpg")), 0.5), w, h, 12, sharpen=90)
    art.save(os.path.join(PX, "bricks_albedo.png"))
    sheet.append(art.resize((192, 192), Image.NEAREST))
    print(f"  bricks: {w} x {h} texels = {w / PPM:.3f} x {h / PPM:.3f} m per repeat (props.gdshader garden walls)")
    json.dump({"bricks_m": [w / PPM, h / PPM], "wall_stone_m": round(EXTRA["wall_stone"][0] * PPM) / PPM},
              open(os.path.join(PX, "sizes.json"), "w"))


def paving():
    src = os.path.join(TEX, "paving")
    out = PAVE_OUT
    if not os.path.exists(os.path.join(src, "paving.json")):
        return
    os.makedirs(out, exist_ok=True)
    meta = json.load(open(os.path.join(src, "paving.json")))
    # authored layers: flags in slabs of 0.875 x 0.625 m (whole texels at 24 and 32 / m: 21 x 15, 28 x 20), the
    # tile 5 slabs along by 7 courses across = 4.375 m; York stone 3.5 m; the footway tarmac keeps its 1.25 m
    sl, sw = int(round(0.875 * PPM)), int(round(0.625 * PPM))
    for k, layer in enumerate(meta["layers"]):
        name = layer["name"]
        rng = np.random.default_rng(7001 + k * 31 + PPM)
        art = None
        if not PHOTO_GROUND:
            # (F2 road pass: the flags are a NEUTRAL grey, a hair warm, not the first pass's blue-grey: in the open
            # shade beside a lawn the blue sky made those read blue (hue 200, saturation 0.15), while the evening
            # sun warms a neutral grey only to about 10.jpg's sunlit flags)
            if name == "tarmac":
                n = int(round(1.25 * PPM))
                art = tarmac_tile(n, (90, 91, 94), rng)                          # footway tarmac: a shade darker
            elif name == "flags_grey":
                # (the cooler of the two concretes, by a hair: sunlit it warms to a grey-beige, shaded a soft grey)
                n = sl * 5
                art = flag_tile(n, sl, sw, [(142, 143, 145), (135, 136, 138), (149, 150, 151)], rng)
            elif name == "flags_pale":
                n = sl * 5
                art = flag_tile(n, sl, sw, [(158, 155, 150), (150, 147, 143), (165, 161, 156)], rng, cracks=0.08)
            elif name == "stone":
                n = int(round(3.5 * PPM))
                # York stone: a light buff-grey (saturation ~0.07), warmer than the town's concrete, so the village's
                # flags go with its honey stone (the first authored pass was plain grey concrete-coloured)
                art = york_tile(n, [(156, 151, 142), (146, 142, 134), (163, 157, 147), (139, 136, 129)], rng)
        if art is not None:
            layer["tile"] = n / PPM
            layer["source"] = "authored (tools/make_pixel_art.py)"
            a = np.asarray(art).astype(np.float64)
            lum = a @ np.array([0.2126, 0.7152, 0.0722])
            groove = lum < np.median(lum) * 0.7                                  # joints and cracks: rougher, shadowed
            nr = np.zeros((n, n, 4), np.uint8)
            nr[..., 0] = 128
            nr[..., 1] = 128
            nr[..., 2] = np.where(groove, 235, 205)
            nr[..., 3] = np.where(groove, 160, 236)
            nr_img = Image.fromarray(nr, "RGBA")
        else:
            n = max(8, int(round(float(layer["tile"]) * PPM)))
            layer["tile"] = n / PPM
            col = Image.open(os.path.join(src, f"surf_{k}.jpg"))
            art = pixel_art(col, n, n, 7 if name == "tarmac" else 12)
            if not PHOTO_GROUND and name == "block_red":
                # red block stays only on the odd short street (road.gd styles): muted to saturation ~0.38
                a = np.asarray(art).astype(np.float64)
                g = (a @ np.array([0.2126, 0.7152, 0.0722]))[..., None]
                art = Image.fromarray(np.clip(g + (a - g) * 0.62, 0, 255).astype(np.uint8)).quantize(
                    colors=6, method=Image.Quantize.MEDIANCUT, kmeans=4, dither=Image.Dither.NONE).convert("RGB")
            elif not PHOTO_GROUND and layer.get("kerb"):
                # kerbs: neutral grey like the flags (the photo's colour cast taken out; the cool-leaning first
                # pass read blue-grey in shade)
                a = np.asarray(art).astype(np.float64)
                m = a.reshape(-1, 3).mean(0)
                art = Image.fromarray(np.clip(a * (m.mean() * np.array([1.0, 1.0, 1.01]) / m), 0, 255).astype(np.uint8))
            nr_img = small_data(Image.open(os.path.join(src, f"surf_{k}_nr.png")), n, n)
        big(art).save(os.path.join(out, f"surf_{k}.png"))
        sheet.append(art.resize((192, 192), Image.NEAREST))
        big(nr_img).save(os.path.join(out, f"surf_{k}_nr.png"))
        print(f"  paving {k} {name}: {n} texels = {n / PPM:.3f} m" + (" (authored)" if "authored" in str(layer.get("source")) else ""))
    json.dump(meta, open(os.path.join(out, "paving.json"), "w"), indent=1)


def houses():
    out = HOUSE_OUT
    os.makedirs(out, exist_ok=True)
    sizes = {"wall": [], "roof": []}
    for prefix, specs, row_tx in (("wall", hp.WALLS, 3), ("roof", hp.ROOFS, None)):
        for i, (aid, kind, val, tint) in enumerate(specs):
            col = Image.open(os.path.join(hp.SRC, f"{aid}_Color.jpg")).convert("RGB")
            nrm = Image.open(os.path.join(hp.SRC, f"{aid}_NormalGL.jpg")).convert("RGB")
            aspect = col.width / col.height
            if kind == "brick":
                h = hp.ROWS.get(aid, hp.courses(col)) * 3
            elif kind == "tile":
                h = hp.ROWS.get(aid, hp.courses(col)) * (4 if i < 2 else 5)
            elif kind == "stone":
                h = 36
            else:
                h = 24 if aid.startswith("Gravel") else 54
            w = int(round(h * aspect))
            a = hp.lin(np.asarray(col))
            if tint is not None:
                a = a * np.array(tint)
            old = os.path.join(hp.OLD, f"{prefix}_{i}.png")
            if os.path.exists(old):
                target = hp.lum(np.asarray(Image.open(old).convert("RGB")))
                mine = float((a @ np.array([0.2126, 0.7152, 0.0722])).mean())
                a = a * float(np.clip(target / max(mine, 1e-4), 0.55, 1.6))
            colours = {"brick": 12, "tile": 9, "stone": 12, "plain": 6}[kind]
            pic = Image.fromarray(hp.srgb(a))
            if kind in ("brick", "tile", "stone"):
                pic = relief(pic, nrm, {"tile": 1.6, "brick": 0.5, "stone": 0.5}[kind])
            art = pixel_art(pic, w, h, colours, sharpen=90 if kind in ("brick", "tile") else 50)
            sheet.append(art.resize((192, 192), Image.NEAREST))
            big(art.transpose(Image.FLIP_TOP_BOTTOM)).save(os.path.join(out, f"{prefix}_{i}.png"))
            na = np.asarray(small_data(nrm, w, h)).copy()
            na[..., 1] = 255 - na[..., 1]
            big(Image.fromarray(na).transpose(Image.FLIP_TOP_BOTTOM)).save(os.path.join(out, f"{prefix}_{i}_n.png"))
            sizes[prefix].append([round(w / PPM, 5), round(h / PPM, 5)])
            print(f"  {prefix}_{i}: {aid} {w} x {h} texels = {w / PPM:.2f} x {h / PPM:.2f} m, {colours} colours")
    json.dump({"ppm": PPM, "wall_tile": sizes["wall"], "roof_tile": sizes["roof"], "format": "png",
               "walls": [w[0] for w in hp.WALLS], "roofs": [r[0] for r in hp.ROOFS]},
              open(os.path.join(out, "kit_photo.json"), "w"), indent=1)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", help="write a contact sheet of every tile here")
    ap.add_argument("--ppm", type=int, default=24, help="texels per metre (24 = the installed set)")
    ap.add_argument("--out-suffix", default=None,
                    help="folder suffix: textures_px<S>, paving_px<S> (default: none at 24 / m, else the ppm)")
    ap.add_argument("--houses", action="store_true",
                    help="ALSO rewrite the house finishes (assets/textures/house_kit_photo; protected, 24 / m only)")
    ap.add_argument("--no-houses", action="store_true", help="(the default now; kept so old command lines still work)")
    ap.add_argument("--photo-ground", action="store_true",
                    help="cut grass, meadow, tarmac and paving from the photos as before (no authored tiles)")
    ap.add_argument("--dest", help="write under this folder (same layout) instead of the project")
    a = ap.parse_args()
    global PPM, PX, PAVE_OUT, HOUSE_OUT, PHOTO_GROUND
    PPM = a.ppm
    PHOTO_GROUND = a.photo_ground
    suffix = a.out_suffix if a.out_suffix is not None else ("" if PPM == 24 else str(PPM))
    dest = os.path.abspath(a.dest) if a.dest else ROOT
    PX = os.path.join(dest, "assets", "textures_px" + suffix)
    PAVE_OUT = os.path.join(dest, "assets", "textures", "paving_px" + suffix)
    HOUSE_OUT = os.path.join(dest, os.path.relpath(hp.OUT, ROOT))
    # House finishes only on request (--houses) and only with the installed set: house_kit_photo is protected
    # (29 Nov 2026: the HD-2D review keeps it byte-identical) and belongs to the 24 / m set (a 32 / m run must
    # never overwrite it; the houses' own 32 / m tiles are tools/make_house_pixel_art.py's house_kit_px).
    with_houses = a.houses and not a.no_houses and PPM == 24 and suffix == ""
    if a.houses and not with_houses:
        print("  --houses ignored: the house finishes are only made at 24 / m with no suffix")
    print(f"pixel art at {PPM} texels per metre -> {PX}, {PAVE_OUT}" + (f", {HOUSE_OUT}" if with_houses else " (no house finishes)"))
    ground()
    paving()
    if with_houses:
        houses()
    if a.check and sheet:
        cols = 8
        rows = (len(sheet) + cols - 1) // cols
        s = Image.new("RGB", (cols * 192, rows * 192), (20, 20, 24))
        for k, im in enumerate(sheet):
            s.paste(im, ((k % cols) * 192, (k // cols) * 192))
        s.save(a.check)


if __name__ == "__main__":
    main()
