#!/usr/bin/env python3
"""Put numbers on HD-2D pictures: texel size, colours, brightness ratios, orphans, sprite budgets, flicker.

Veloscape HD-2D fork, build spec section C ("New tool tools/hd2d_check.py"), for the acceptance criteria in
section D. Owner, 28 Nov 2026: HD-2D = "3D geometry wearing low-res, hard-edged, few-colour pixel-art
textures", characters as pixel sprites. Three looks were turned down after being judged by eye from small
sheets, so this measures instead. Plain numpy + Pillow, no Godot:

    .venv\\Scripts\\python.exe -I tools\\hd2d_check.py <png|dir> [--crop [name=]x,y,w,h]... [options]
    .venv\\Scripts\\python.exe -I tools\\hd2d_check.py --sprite <dump.png | dump dir> [--bands 5]
    .venv\\Scripts\\python.exe -I tools\\hd2d_check.py --movie <frames dir> --crop x,y,w,h --flicker

Shared rules
- "Same colour" = every RGB channel within --tol levels (default 3, i.e. +-3) of the other pixel.
- Background = alpha < 128 (sprite dumps); shots are opaque.
- Y = Rec.709 luma on the sRGB 0-255 values, 0.2126 R + 0.7152 G + 0.0722 B, NOT linearised (spec D).
- Crops: --crop x,y,w,h (image pixels, top left = 0,0), repeatable, optionally named (--crop wall=40,90,24,60).
  No crop = the whole picture. A folder argument runs every .png in it (not *_id.png) with the same crops.

What it prints per crop
- runs (texel / art-pixel size; criteria 1, 16): along every row and every column a run is a stretch of
  pixels within tol of the run's FIRST pixel (so a smooth gradient still breaks up). Runs touching the
  crop's edge and runs of background are left out. Printed: mode (most common length), mode of the runs
  >= 2, median, and the share of runs equal to the mode, to mode +- 1 (the "n +- 1 alternation" of D16)
  and to a multiple of the mode; "both" = rows and columns together (one texel size for criterion 1).
  Runs of 1 in the lead = soft (tilt-shift / depth blur, filtering) or texels under a pixel: either fails
  criterion 1. Scenery round a sprite adds runs of 1 too: read "mode >= 2" or crop inside the figure.
- grid (screen-aligned pixel grids: the sprite on screen): for n = 2..12, the share of colour changes that
  fall on one phase (image position mod n); score = (share - 1/n) / (1 - 1/n), 1 = every change on an n px
  grid, ~0 = none; "on grid" = that raw share. Best n = the largest n within 0.03 of the top score (an
  n = 6 grid is also perfect for 2 and 3). Blocks: purity = share of the n x n blocks on that grid (rows'
  and columns' n and phase) whose pixels are all within tol of the block's first pixel, counted over the
  BUSY blocks only (impure, or unlike a side neighbour block; a flat patch is trivially pure): 1.00 =
  every art pixel exactly n x n (criterion 16). Textures seen in perspective have no fixed screen grid;
  read their run-length mode instead.
- colours (criterion 3): greedy clusters (the commonest colour takes every colour within +-tol, then the
  next commonest left over ...); the number with more than --min-cover (1%) of the crop, each with hex,
  coverage, Y and HSV hue / saturation / value. With --px n|auto the crop is first cut down to one pixel
  per art pixel (the centre of each block on the grid; auto = the grid found above, phase from --phase or
  found), so a 3 x 3 px art pixel counts once.
- Y (criteria 2, 8, 30): mean, median, p10, p90 per crop; --ratio A:B (crop names or 1-based numbers)
  prints A / B of the medians and of the means, and the difference of the medians in levels. A crop one
  pixel high is fine (a bed-joint row against a brick patch).
- orphans (criteria 2, 26): an opaque pixel whose colour matches none of its 8 neighbours (background and
  the outside of the picture count as different); "4-orphans" match none of the 4 side neighbours. Only
  pixels with all 8 neighbours inside the crop are judged (a whole sprite dump is judged to its edge: its
  border is background). With --px the count is in art pixels (that is what D26 means on screen).
- --save <dir>: each crop enlarged --save-scale (4) times, nearest neighbour, to look at; the false-colour
  ID map and head rows of a sprite; the flicker map of a movie.
- --json <file>: everything above as JSON.

Sprite dumps (--sprite <png | dir>; criteria 18-21, 23, 25, 26)
The rider step's `--sprite-dump=<dir>` writes, per sprite frame (first 24 frames, 1 pixel per art pixel,
pass 1's output BEFORE key_gain / AgX):
  <stem>.png     colour, RGBA8, alpha 0 = background.
  <stem>_id.png  ID sidecar, same size, RGB(A)8 (or 8-bit grey = R only):
    R = material id: 0 background; 1 jersey, 2 shorts, 3 socks, 4 shoes, 5 helmet shell, 6 skin, 7 gloves,
        8 lens, 9 glasses frame, 10 helmet straps / foam, 11 sole (the ids of spec B.3); 12 bike (frame,
        parts, the real hub detail); 13 sprite wheels (tyre, rim, spokes, hub disc; write 12 if they cannot
        be told apart). An outline, inner-line or rim pixel carries the id of the material whose ramp it
        took (for an outline pixel: the figure neighbour it was coloured from).
    G = role: 0 band tone, 1 highlight (rim / specular), 2 outline, 3 inner line, 4 detail (trim band,
        dark detail, sole). 0 if not known.
    B = band index + 1 (1..bands) for a band tone; 0 = not a band tone, or not known.
    A ignored.
  GDScript: ids.set_pixel(x, y, Color8(mat_id, role, band + 1, 255)); ids.save_png(dir.path_join(stem +
  "_id.png")). Values are raw (1, 2, 3 ...), not scaled: they look black in a viewer; --save draws them.
Printed per frame: per material the pixels, the number of colours (exact and +-tol, every colour however
few its pixels: it is a budget) against bands + 4 (bands, highlight, outline, <= 2 detail tones), the bike
(12 + 13) against 14 and the whole figure against 48 (bands <= 5) / 56 (bands 6); outline colours; band
tones with their Y spread; orphans (and without highlight pixels); the head ratio. A folder gives the same
per frame plus stability: per pair of consecutive frames, the share of helmet (5) and jersey (1) pixels that
are identical (same id, same colour), and the share of pairs that are wholly identical.

Head ratio (criterion 18: helmet top to sole over helmet top to chin = 5.0-5.8 "heads", side-on)
- From a sidecar (outline pixels, role 2, left out): top = first helmet row (5 or 10); sole = last sole
  row (11, else shoes 4); chin = in the
  skin joined to the helmet / glasses (the face and neck), the row before the biggest step back of the face
  side's edge within two rows (the throat under the chin; a nose bottom steps back less). Face side = the
  glasses' side of the helmet. It prints the rows: check them on the --save picture.
- By hand on any picture: --head top,chin,sole (image rows).
- Also helmet width / shoulder width (criterion 18, chase: >= 0.55): the widest helmet (5) row against the
  widest jersey (1) row in the top 35% of the jersey's rows.

Movies (--movie <dir>; criteria 12 and 25)
Frames = the .png files in name order (Godot `--write-movie <dir>\\f.png` writes f00000000.png ...);
--frames a:b keeps a slice. Per pixel, value = Y; a change = |Y(t+1) - Y(t)| > --level (24).
- --flicker: a pixel flickers when, in any 8 consecutive frames (7 changes), its changes reverse sign 3 or
  more times (frames without a change in between are skipped over). Printed: the share of the crop's pixels
  that flicker (criterion 12: < 1% on a still crop of walls and roofs at 20-40 m in the --cam-drift movie),
  and the shares with at least 1 / 2 reversals in some window.
- changes (always): frames where more than --change-share (2%) of the crop changed, and that per second at
  --fps (30). On a crop inside the sprite (the back of the jersey) that is the sprite's update rate
  (criterion 25: 11-13 a second at ~90 rpm).
"""

import argparse
import colorsys
import glob
import json
import os
import sys

import numpy as np
from PIL import Image

BG_ALPHA = 128          # alpha below this = background
MAT_NAMES = {1: "jersey", 2: "shorts", 3: "socks", 4: "shoes", 5: "helmet", 6: "skin", 7: "gloves",
             8: "lens", 9: "glasses frame", 10: "straps/foam", 11: "sole", 12: "bike", 13: "sprite wheels"}
ROLE_NAMES = {0: "band", 1: "highlight", 2: "outline", 3: "inner line", 4: "detail"}
RIDER_IDS = range(1, 12)
BIKE_IDS = (12, 13)


# ---------------------------------------------------------------------------------------------- loading
def load_rgba(path):
    """Any PNG / JPEG as an RGBA uint8 array (H, W, 4)."""
    with Image.open(path) as im:
        return np.asarray(im.convert("RGBA"), dtype=np.uint8).copy()


def load_ids(path):
    """ID sidecar as (R, G, B) uint8 arrays; an 8-bit grey file is R only (a grey -> RGB conversion would
    copy the id into G and B as well)."""
    with Image.open(path) as im:
        if im.mode in ("L", "I", "I;16", "1"):
            r = np.asarray(im.convert("L"), dtype=np.uint8).copy()
            z = np.zeros_like(r)
            return r, z, z.copy()
        a = np.asarray(im.convert("RGB"), dtype=np.uint8)
        return a[..., 0].copy(), a[..., 1].copy(), a[..., 2].copy()


def picture_list(path):
    if os.path.isdir(path):
        files = sorted(glob.glob(os.path.join(path, "*.png")))
        return [f for f in files if not f.lower().endswith("_id.png")]
    return [path]


def parse_crop(text, i):
    name, sep, rest = text.partition("=")
    if not sep:
        name, rest = "c%d" % i, text
    vals = [int(float(v)) for v in rest.split(",")]
    if len(vals) != 4:
        raise SystemExit("--crop wants x,y,w,h, got %r" % text)
    return name, vals


def clip_box(box, w, h):
    x, y, bw, bh = box
    x0, y0 = max(0, x), max(0, y)
    x1, y1 = min(w, x + bw), min(h, y + bh)
    if x1 <= x0 or y1 <= y0:
        return None
    return x0, y0, x1 - x0, y1 - y0


# ---------------------------------------------------------------------------------------------- colour
def luma(rgb):
    """Rec.709 Y on sRGB 0-255 values (no linearising), float32."""
    rgb = np.asarray(rgb, dtype=np.float32)
    return 0.2126 * rgb[..., 0] + 0.7152 * rgb[..., 1] + 0.0722 * rgb[..., 2]


def colour_info(rgb):
    r, g, b = (int(v) for v in rgb)
    h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
    return {"hex": "%02x%02x%02x" % (r, g, b), "Y": round(float(luma((r, g, b))), 1),
            "hue": round(h * 360.0, 1), "sat": round(s, 3), "val": round(v, 3)}


def clusters(rgb, tol):
    """Greedy colour clusters of an (N, 3) uint8 list: the commonest colour left takes every colour within
    +-tol per channel. Returns [(pixels, centre rgb, member indices into the unique list)], commonest first,
    plus the unique keys / counts. The +-tol box is looked up by key with searchsorted, so the cost is per
    cluster (343 lookups at tol 3), not per cluster x unique colours."""
    rgb = np.asarray(rgb, dtype=np.int64).reshape(-1, 3)
    if len(rgb) == 0:
        return [], np.zeros(0, np.int64), np.zeros(0, np.int64)
    keys = (rgb[:, 0] << 16) | (rgb[:, 1] << 8) | rgb[:, 2]
    uk, cnt = np.unique(keys, return_counts=True)
    order = np.argsort(-cnt, kind="stable")
    taken = np.zeros(len(uk), bool)
    d = np.arange(-tol, tol + 1)
    dr, dg, db = (a.ravel() for a in np.meshgrid(d, d, d, indexing="ij"))
    out = []
    for i in order:
        if taken[i]:
            continue
        k = int(uk[i])
        r, g, b = k >> 16, (k >> 8) & 255, k & 255
        rr, gg, bb = r + dr, g + dg, b + db
        ok = (rr >= 0) & (rr < 256) & (gg >= 0) & (gg < 256) & (bb >= 0) & (bb < 256)
        cand = (rr[ok] << 16) | (gg[ok] << 8) | bb[ok]
        idx = np.minimum(np.searchsorted(uk, cand), len(uk) - 1)
        m = idx[uk[idx] == cand]
        m = m[~taken[m]]
        taken[m] = True
        out.append((int(cnt[m].sum()), (r, g, b), m))
    out.sort(key=lambda c: -c[0])
    return out, uk, cnt


def histogram(rgb, tol, min_cover):
    """Colour histogram of a crop's figure pixels: clusters above min_cover with their coverage."""
    n = len(rgb)
    cl, uk, _ = clusters(rgb, tol)
    rows = []
    for pixels, centre, _m in cl:
        cover = pixels / n if n else 0.0
        if cover > min_cover:
            info = colour_info(centre)
            info["cover"] = round(cover, 4)
            rows.append(info)
    return {"pixels": int(n), "exact_colours": int(len(uk)), "clusters": len(cl),
            "above_min_cover": len(rows), "colours": rows}


# ---------------------------------------------------------------------------------------------- runs / grid
def line_runs(rgb, opaque, tol):
    """(start, length, opaque) runs along one line; a run = pixels within tol of the run's first pixel."""
    vals = rgb.tolist()
    op = opaque.tolist()
    out = []
    start, ref, ref_op = 0, vals[0], op[0]
    for i in range(1, len(vals)):
        p = vals[i]
        if op[i] != ref_op or (ref_op and max(abs(p[0] - ref[0]), abs(p[1] - ref[1]),
                                              abs(p[2] - ref[2])) > tol):
            out.append((start, i - start, ref_op))
            start, ref, ref_op = i, p, op[i]
    out.append((start, len(vals) - start, ref_op))
    return out


def run_stats(lengths):
    a = np.asarray(lengths, dtype=np.int64)
    if len(a) == 0:
        return {"runs": 0}
    bc = np.bincount(a)
    mode = int(bc.argmax())
    big = a[a >= 2]
    mode2 = int(np.bincount(big).argmax()) if len(big) else None
    top = sorted(((int(c), L) for L, c in enumerate(bc) if c), reverse=True)[:8]
    return {"runs": int(len(a)), "mode": mode, "mode_ge2": mode2, "median": float(np.median(a)),
            "share_mode": round(float((a == mode).mean()), 3),
            "share_mode_pm1": round(float(((a == mode - 1) | (a == mode + 1)).mean()), 3),
            "share_multiple": round(float((a % mode == 0).mean()), 3) if mode else None,
            "top": [[L, c] for c, L in top]}


def grid_of(positions, nmax=12):
    """Best screen grid for the colour-change positions along one axis (image coordinates)."""
    pos = np.asarray(positions, dtype=np.int64)
    if len(pos) < 20:
        return None
    table = []
    for n in range(2, nmax + 1):
        c = np.bincount(pos % n, minlength=n)
        share = c.max() / len(pos)
        table.append((n, int(c.argmax()), (share - 1.0 / n) / (1.0 - 1.0 / n)))
    top = max(t[2] for t in table)
    n, phase, score = max((t for t in table if t[2] >= top - 0.03), key=lambda t: t[0])
    on = float((pos % n == phase).mean())        # raw share of the changes on that grid line
    return {"n": n, "phase": phase, "score": round(float(score), 3), "on_grid": round(on, 3),
            "changes": int(len(pos))}


def phase_for(positions, n):
    pos = np.asarray(positions, dtype=np.int64)
    if len(pos) == 0:
        return 0
    return int(np.bincount(pos % n, minlength=n).argmax())


def runs_and_grid(rgba, x0, y0, tol):
    """Run lengths along rows and columns of a crop, and the grid of its colour changes."""
    rgb = rgba[..., :3].astype(np.int16)
    op = rgba[..., 3] >= BG_ALPHA
    res, changes, both = {}, {}, []
    for axis, name in ((0, "rows"), (1, "cols")):
        lengths, pos = [], []
        a = rgb if axis == 0 else rgb.transpose(1, 0, 2)
        o = op if axis == 0 else op.T
        origin = x0 if axis == 0 else y0
        for line, lop in zip(a, o):
            runs = line_runs(line, lop, tol)
            n = len(line)
            for s, L, ro in runs:
                if s > 0:
                    pos.append(origin + s)
                if ro and s > 0 and s + L < n:
                    lengths.append(L)
        res[name] = run_stats(lengths)
        res[name]["grid"] = grid_of(pos)
        changes[name] = pos
        both += lengths
    res["both"] = run_stats(both)          # one texel-size figure for a crop (criterion 1)
    return res, changes


def art_blocks(rgba, x0, y0, nx, px, ny, py, tol):
    """Blocks of nx x ny on the grid with phase (px, py) in image coordinates. Returns the purity (share of
    blocks whose pixels all match the block's first pixel), counted over the BUSY blocks only (impure, or
    differing from a side neighbour block): a flat patch is trivially pure and would hide a bad grid. Also
    the down-sampled picture (each block's centre pixel) and where its top left lies in the image."""
    h, w = rgba.shape[:2]
    ox, oy = (px - x0) % nx, (py - y0) % ny
    bw, bh = (w - ox) // nx, (h - oy) // ny
    if bw < 1 or bh < 1:
        return None, None
    a = rgba[oy:oy + bh * ny, ox:ox + bw * nx].astype(np.int16)
    blocks = a.reshape(bh, ny, bw, nx, 4).transpose(0, 2, 1, 3, 4)
    ref = blocks[:, :, :1, :1, :]
    op = blocks[..., 3] >= BG_ALPHA
    op_ref = ref[..., 3] >= BG_ALPHA
    same = (op == op_ref) & ((np.abs(blocks[..., :3] - ref[..., :3]).max(axis=-1) <= tol) | ~op)
    pure = same.all(axis=(2, 3))
    figure = op.any(axis=(2, 3))
    art = blocks[:, :, ny // 2, nx // 2, :].astype(np.uint8)
    cen = art.astype(np.int16)
    cop = cen[..., 3] >= BG_ALPHA
    busy = ~pure
    for dy, dx in ((0, 1), (1, 0)):
        if cen.shape[0] > dy and cen.shape[1] > dx:
            d = (cop[dy:, dx:] != cop[:cen.shape[0] - dy, :cen.shape[1] - dx]) | \
                (np.abs(cen[dy:, dx:, :3] - cen[:cen.shape[0] - dy, :cen.shape[1] - dx, :3]).max(-1) > tol)
            busy[dy:, dx:] |= d
            busy[:cen.shape[0] - dy, :cen.shape[1] - dx] |= d
    sel = busy & figure
    info = {"n": [nx, ny], "phase": [px, py], "blocks": [int(bw), int(bh)], "busy_blocks": int(sel.sum()),
            "purity": round(float(pure[sel].mean()), 3) if sel.any() else None,
            "origin": [x0 + ox, y0 + oy]}
    return info, art


# ---------------------------------------------------------------------------------------------- orphans
def orphans(rgba, tol, edge_ok=False):
    """Opaque pixels matching none of their 8 (and 4) neighbours. edge_ok judges the border pixels too
    (outside = background), for whole sprite dumps."""
    a = rgba.astype(np.int16)
    h, w = a.shape[:2]
    op = a[..., 3] >= BG_ALPHA
    pad = np.zeros((h + 2, w + 2, 4), np.int16)
    pad[1:-1, 1:-1] = a
    pop = pad[..., 3] >= BG_ALPHA
    any8 = np.zeros((h, w), bool)
    any4 = np.zeros((h, w), bool)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            if dx == 0 and dy == 0:
                continue
            nb = pad[1 + dy:1 + dy + h, 1 + dx:1 + dx + w]
            same = pop[1 + dy:1 + dy + h, 1 + dx:1 + dx + w] & (np.abs(nb[..., :3] - a[..., :3]).max(-1) <= tol)
            any8 |= same
            if dx == 0 or dy == 0:
                any4 |= same
    o8, o4 = op & ~any8, op & ~any4
    if not edge_ok:
        for m in (o8, o4):
            m[0, :] = m[-1, :] = False
            m[:, 0] = m[:, -1] = False
    judged = op.copy()
    if not edge_ok:
        judged[0, :] = judged[-1, :] = False
        judged[:, 0] = judged[:, -1] = False
    ys, xs = np.nonzero(o8)
    return {"judged": int(judged.sum()), "orphans": int(o8.sum()), "orphans_4": int(o4.sum()),
            "share": round(float(o8.sum()) / max(1, int(judged.sum())), 4),
            "where": [[int(x), int(y)] for y, x in zip(ys[:20], xs[:20])]}, o8


# ---------------------------------------------------------------------------------------------- Y
def y_stats(rgba):
    op = rgba[..., 3] >= BG_ALPHA
    y = luma(rgba[..., :3])[op]
    if len(y) == 0:
        return None
    return {"mean": round(float(y.mean()), 2), "median": round(float(np.median(y)), 2),
            "p10": round(float(np.percentile(y, 10)), 2), "p90": round(float(np.percentile(y, 90)), 2),
            "min": round(float(y.min()), 1), "max": round(float(y.max()), 1)}


# ---------------------------------------------------------------------------------------------- masks
def shift(m, dy, dx):
    out = np.zeros_like(m)
    h, w = m.shape
    out[max(0, dy):h + min(0, dy), max(0, dx):w + min(0, dx)] = m[max(0, -dy):h + min(0, -dy),
                                                                  max(0, -dx):w + min(0, -dx)]
    return out


def dilate(m):
    out = m.copy()
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            if dy or dx:
                out |= shift(m, dy, dx)
    return out


def flood(mask, seed):
    """8-connected part of mask reachable from seed (both bool arrays)."""
    cur = seed & mask
    while True:
        nxt = dilate(cur) & mask
        if (nxt == cur).all():
            return cur
        cur = nxt


def row_extent(m):
    """Widest row of a mask: (width, row)."""
    best = (0, None)
    for y in np.nonzero(m.any(axis=1))[0]:
        xs = np.nonzero(m[y])[0]
        wdt = int(xs[-1] - xs[0] + 1)
        if wdt > best[0]:
            best = (wdt, int(y))
    return best


# ---------------------------------------------------------------------------------------------- head ratio
def head_from_ids(idr):
    """Head ratio and helmet / shoulder width from a material-id map (see the docstring)."""
    out = {}
    helmet = (idr == 5) | (idr == 10)
    if not helmet.any():
        return {"note": "no helmet pixels (id 5 / 10)"}
    hy, hx = np.nonzero(helmet)
    top = int(hy.min())
    sole_m = idr == 11
    if not sole_m.any():
        sole_m = idr == 4
    sole = int(np.nonzero(sole_m)[0].max()) if sole_m.any() else None
    glasses = (idr == 8) | (idr == 9)
    face = flood(idr == 6, dilate(helmet | glasses))
    chin, how = None, ""
    if face.any():
        fy, fx = np.nonzero(face)
        if glasses.any():
            gy, gx = np.nonzero(glasses)
            facing = 1 if gx.mean() >= hx.mean() else -1
            start = int(gy.max())
        else:
            facing = 1 if fx.mean() >= hx.mean() else -1
            start = int(hy.max())
        rows = range(max(start, int(fy.min())), int(fy.max()) + 1)
        front = {}
        for y in rows:
            xs = np.nonzero(face[y])[0]
            if len(xs):
                front[y] = int(xs.max()) if facing > 0 else -int(xs.min())
        best = (0, None)
        for y in sorted(front):
            nxt = [front[y + k] for k in (1, 2) if (y + k) in front]
            if nxt:
                step = front[y] - min(nxt)
                if step > best[0]:
                    best = (step, y)
        if best[1] is not None:
            chin = best[1]
            while (chin + 1) in front and front[chin + 1] >= front[chin]:
                chin += 1                     # the look-ahead finds the step a row early on a flat chin
            how = "face edge steps back %d px under row %d" % (best[0], chin)
        else:
            chin, how = int(fy.max()), "no step found: bottom of the skin joined to the helmet"
        out["facing"] = "right" if facing > 0 else "left"
    else:
        how = "no skin joined to the helmet"
    out.update({"top": top, "chin": chin, "sole": sole, "chin_rule": how})
    if chin is not None and sole is not None and chin > top:
        out["heads"] = round((sole - top + 1) / (chin - top + 1), 2)
    hw, _ = row_extent(idr == 5)
    jersey = idr == 1
    if jersey.any() and hw:
        jy = np.nonzero(jersey.any(axis=1))[0]
        cut = int(jy.min() + 0.35 * (jy.max() - jy.min() + 1))
        upper = jersey.copy()
        upper[cut + 1:, :] = False
        sw, srow = row_extent(upper)
        out.update({"helmet_w": hw, "shoulder_w": sw, "shoulder_row": srow,
                    "helmet_over_shoulder": round(hw / sw, 3) if sw else None})
    return out


# ---------------------------------------------------------------------------------------------- sprites
ID_COLOURS = np.array([[0, 0, 0], [220, 40, 40], [40, 40, 60], [240, 240, 240], [250, 160, 40],
                       [80, 160, 255], [230, 180, 140], [90, 90, 90], [30, 200, 220], [200, 60, 200],
                       [255, 255, 0], [150, 80, 20], [60, 220, 60], [140, 255, 140]] + [[255, 255, 255]] * 242,
                      dtype=np.uint8)


def sprite_frame(png, tol, bands, save_dir=None, save_scale=4):
    col = load_rgba(png)
    idp = png[:-4] + "_id.png"
    have_ids = os.path.exists(idp)
    res = {"file": png, "size": [int(col.shape[1]), int(col.shape[0])], "id_sidecar": have_ids}
    has_alpha = (col[..., 3] < 255).any()
    if have_ids:
        idr, idg, idb = load_ids(idp)
        if idr.shape != col.shape[:2]:
            raise SystemExit("%s: sidecar size %s differs from the colour frame %s" % (idp, idr.shape, col.shape[:2]))
    else:
        idr = idg = idb = None
    figure = col[..., 3] >= BG_ALPHA if has_alpha or not have_ids else idr > 0
    res["figure_pixels"] = int(figure.sum())
    rgb = col[..., :3]
    allc, uk, _ = clusters(rgb[figure], tol)
    res["total"] = {"exact": int(len(uk)), "within_tol": len(allc)}
    limit_total = 48 if bands <= 5 else 56
    res["total"]["limit"] = limit_total
    o, omask = orphans(col if has_alpha else np.dstack([rgb, np.where(figure, 255, 0).astype(np.uint8)]),
                       tol, edge_ok=True)
    res["orphans"] = o
    if have_ids:
        res["unlabelled"] = int((figure & (idr == 0)).sum())
        res["labelled_background"] = int((~figure & (idr > 0)).sum())
        mats = {}
        groups = [(i, [i]) for i in RIDER_IDS] + [("bike", list(BIKE_IDS))] + \
                 [(i, [i]) for i in sorted(set(np.unique(idr[figure]).tolist()) - set(range(0, 14)))]
        for key, ids in groups:
            m = figure & np.isin(idr, ids)
            if not m.any():
                continue
            cl, muk, _ = clusters(rgb[m], tol)
            name = MAT_NAMES.get(key, "other %s" % key) if key != "bike" else "bike (12+13)"
            limit = 14 if key == "bike" else (bands + 4 if key in RIDER_IDS else None)
            entry = {"pixels": int(m.sum()), "exact": int(len(muk)), "within_tol": len(cl), "limit": limit}
            # band tones (role 0 when roles are written) and their Y spread (criterion 19)
            bmask = m & (idg == 0) if idg.any() else m
            bcl, _, _ = clusters(rgb[bmask], tol)
            if bcl:
                ys = [float(luma(c[1])) for c in bcl]
                entry["band_tones"] = len(bcl)
                entry["band_Y_spread"] = round(max(ys) - min(ys), 1)
            if idg.any():
                entry["roles"] = {ROLE_NAMES.get(int(r), str(int(r))): int((m & (idg == r)).sum())
                                  for r in np.unique(idg[m])}
                oc = m & (idg == 2)
                if oc.any():
                    entry["outline_colours"] = int(len(np.unique(rgb[oc].reshape(-1, 3), axis=0)))
            if idb.any():
                entry["bands_seen"] = sorted(int(b) - 1 for b in np.unique(idb[m]) if b > 0)
            # the colours themselves, light to dark, the commonest 16
            pal = sorted(cl[:16], key=lambda c: -float(luma(c[1])))
            entry["colours"] = []
            for pixels, centre, _mm in pal:
                info = colour_info(centre)
                info["pixels"] = pixels
                entry["colours"].append(info)
            mats[name] = entry
        res["materials"] = mats
        if idg.any():
            oc = figure & (idg == 2)
            res["outline_colours"] = int(len(np.unique(rgb[oc].reshape(-1, 3), axis=0))) if oc.any() else 0
            hl = omask & (idg == 1)
            res["orphans"]["without_highlights"] = int((omask & ~hl).sum())
        # outline pixels carry their material's id: leave them out of the head geometry (else the helmet
        # top and the sole each move out by the 1 px outline)
        res["head"] = head_from_ids(np.where(idg == 2, 0, idr) if idg.any() else idr)
    if save_dir:
        os.makedirs(save_dir, exist_ok=True)
        stem = os.path.splitext(os.path.basename(png))[0]
        big = lambda a: Image.fromarray(a).resize((a.shape[1] * save_scale, a.shape[0] * save_scale),
                                                  Image.NEAREST)
        big(col).save(os.path.join(save_dir, stem + "_x%d.png" % save_scale))
        if have_ids:
            fc = ID_COLOURS[idr].copy()
            hd = res["head"]
            for key, c in (("top", (255, 0, 255)), ("chin", (255, 128, 0)), ("sole", (0, 255, 255))):
                if hd.get(key) is not None:
                    fc[hd[key], :] = c
            big(fc).save(os.path.join(save_dir, stem + "_ids_x%d.png" % save_scale))
    return res, col, idr


def stability(frames):
    """Helmet (5) and jersey (1) pixels identical between consecutive sprite frames (criterion 25)."""
    pairs = []
    for (a, ia), (b, ib) in zip(frames, frames[1:]):
        if ia is None or ib is None or a.shape != b.shape:
            pairs.append(None)
            continue
        m = np.isin(ia, (1, 5)) | np.isin(ib, (1, 5))
        same = m & (ia == ib) & (a == b).all(axis=-1)
        pairs.append(float(same.sum()) / max(1, int(m.sum())))
    ok = [p for p in pairs if p is not None]
    if not ok:
        return None
    return {"pairs": len(ok), "mean_identical": round(float(np.mean(ok)), 3),
            "min_identical": round(float(np.min(ok)), 3),
            "pairs_wholly_identical": round(sum(1 for p in ok if p >= 1.0) / len(ok), 3),
            "per_pair": [round(p, 3) if p is not None else None for p in pairs]}


# ---------------------------------------------------------------------------------------------- movies
def movie(path, box, level, fps, frames, do_flicker, change_share, save_dir=None):
    files = picture_list(path)
    if frames:
        a, _, b = frames.partition(":")
        files = files[int(a) if a else None:int(b) if b else None]
    if len(files) < 2:
        raise SystemExit("--movie: fewer than two frames in %s" % path)
    first = load_rgba(files[0])
    h, w = first.shape[:2]
    cb = clip_box(box, w, h) if box else (0, 0, w, h)
    if cb is None:
        raise SystemExit("--movie: crop outside the frame")
    x0, y0, cw, ch = cb
    prev = luma(first[y0:y0 + ch, x0:x0 + cw, :3])
    window = []                                   # last 7 change signs (int8 arrays)
    flag = np.zeros((ch, cw), bool)
    best_rev = np.zeros((ch, cw), np.int8)
    changed_frames = []
    for t, f in enumerate(files[1:], start=1):
        img = load_rgba(f)
        if img.shape[:2] != (h, w):
            raise SystemExit("--movie: %s is %s, the first frame %s" % (f, img.shape[:2], (h, w)))
        cur = luma(img[y0:y0 + ch, x0:x0 + cw, :3])
        d = cur - prev
        sig = np.where(d > level, 1, np.where(d < -level, -1, 0)).astype(np.int8)
        if (sig != 0).mean() > change_share:
            changed_frames.append(t)
        prev = cur
        if do_flicker:
            window.append(sig)
            if len(window) > 7:
                window.pop(0)
            if len(window) == 7:              # 8 consecutive frames
                last = np.zeros((ch, cw), np.int8)
                rev = np.zeros((ch, cw), np.int8)
                for s in window:
                    nz = s != 0
                    rev += (nz & (last != 0) & (s != last)).astype(np.int8)
                    last = np.where(nz, s, last)
                best_rev = np.maximum(best_rev, rev)
                flag |= rev >= 3
    n = len(files)
    res = {"frames": n, "crop": [x0, y0, cw, ch], "level": level,
           "changed_frames": len(changed_frames),
           "changes_per_second": round(len(changed_frames) * fps / (n - 1), 2),
           "changed_at": changed_frames[:60]}
    if do_flicker:
        if n < 8:
            res["flicker_note"] = "fewer than 8 frames: no window"
        res["flicker_share"] = round(float(flag.mean()), 5)
        res["reversal_ge1_share"] = round(float((best_rev >= 1).mean()), 5)
        res["reversal_ge2_share"] = round(float((best_rev >= 2).mean()), 5)
        if save_dir:
            os.makedirs(save_dir, exist_ok=True)
            base = first[y0:y0 + ch, x0:x0 + cw, :3].copy()
            base[flag] = (255, 0, 0)
            Image.fromarray(base).resize((cw * 2, ch * 2), Image.NEAREST).save(
                os.path.join(save_dir, "flicker_map_x2.png"))
    return res


# ---------------------------------------------------------------------------------------------- pictures
def analyse_crop(img, name, box, args):
    x0, y0, w, h = box
    crop = img[y0:y0 + h, x0:x0 + w]
    res = {"name": name, "box": [x0, y0, w, h]}
    runs, changes = runs_and_grid(crop, x0, y0, args.tol)
    res["runs"] = runs
    gx, gy = runs["rows"].get("grid"), runs["cols"].get("grid")
    if gx and gy:
        info, _ = art_blocks(crop, x0, y0, gx["n"], gx["phase"], gy["n"], gy["phase"], args.tol)
        res["blocks"] = info
    # art-pixel version of the crop (--px)
    target, art_note, origin, step = crop, None, (x0, y0), (1, 1)
    if args.px:
        if args.px == "auto":
            if gx and gy and min(gx["score"], gy["score"]) >= 0.6:
                nx, px, ny, py = gx["n"], gx["phase"], gy["n"], gy["phase"]
            else:
                nx = None
                art_note = "--px auto: no clear grid (score < 0.6); judged at 1 px"
        else:
            nx = ny = int(args.px)
            if args.phase:
                px, py = (int(v) for v in args.phase.split(","))
            else:
                px, py = phase_for(changes["rows"], nx), phase_for(changes["cols"], ny)
        if nx:
            info, art = art_blocks(crop, x0, y0, nx, px, ny, py, args.tol)
            if art is not None:
                target, origin, step = art, info["origin"], (nx, ny)
                art_note = "art pixels %dx%d phase %d,%d (%d x %d blocks), purity of %d busy blocks %s" % (
                    nx, ny, px, py, art.shape[1], art.shape[0], info["busy_blocks"],
                    "%.3f" % info["purity"] if info["purity"] is not None else "-")
    if art_note:
        res["art"] = art_note
    op = target[..., 3] >= BG_ALPHA
    res["colours"] = histogram(target[..., :3][op], args.tol, args.min_cover)
    res["Y"] = y_stats(crop)
    res["orphans"], _ = orphans(target, args.tol)
    # orphan positions in image pixels (an art pixel: its block's top left)
    res["orphans"]["where"] = [[origin[0] + x * step[0], origin[1] + y * step[1]]
                               for x, y in res["orphans"]["where"]]
    if args.save:
        os.makedirs(args.save, exist_ok=True)
        stem = os.path.splitext(os.path.basename(args._current))[0]
        k = args.save_scale
        Image.fromarray(crop).resize((w * k, h * k), Image.NEAREST).save(
            os.path.join(args.save, "%s_%s_x%d.png" % (stem, name, k)))
    return res


def ratios(crops, specs):
    out = []
    lookup = {c["name"]: c for c in crops}
    for i, c in enumerate(crops, start=1):
        lookup[str(i)] = c
    for spec in specs:
        a, _, b = spec.partition(":")
        if a not in lookup or b not in lookup:
            out.append({"ratio": spec, "error": "unknown crop"})
            continue
        ya, yb = lookup[a]["Y"], lookup[b]["Y"]
        if not ya or not yb:
            continue
        out.append({"ratio": spec,
                    "median": round(ya["median"] / yb["median"], 3) if yb["median"] else None,
                    "mean": round(ya["mean"] / yb["mean"], 3) if yb["mean"] else None,
                    "median_diff": round(ya["median"] - yb["median"], 1)})
    return out


# ---------------------------------------------------------------------------------------------- printing
def fmt_runs(r):
    if not r.get("runs"):
        return "no runs"
    g = r.get("grid")
    gs = ("grid n %d phase %d score %.2f (on grid %.2f)" % (g["n"], g["phase"], g["score"], g["on_grid"])
          if g else "grid -")
    return ("mode %d (>=2: %s) median %.1f | =mode %.2f  mode+-1 %.2f  multiple %.2f | %s | top %s" % (
        r["mode"], r["mode_ge2"], r["median"], r["share_mode"], r["share_mode_pm1"],
        r["share_multiple"] or 0, gs, " ".join("%d:%d" % (L, c) for L, c in r["top"][:6])))


def print_crop(c):
    print("  [%s] %d,%d %dx%d" % (c["name"], *c["box"]))
    print("    runs rows: " + fmt_runs(c["runs"]["rows"]))
    print("    runs cols: " + fmt_runs(c["runs"]["cols"]))
    print("    runs both: " + fmt_runs(c["runs"]["both"]))
    b = c.get("blocks")
    if b:
        print("    blocks %dx%d on the found grid: purity %s over %d busy blocks" % (
            b["n"][0], b["n"][1], b["purity"], b["busy_blocks"]))
    if "art" in c:
        print("    " + c["art"])
    h = c["colours"]
    print("    colours: %d above %.0f%% (%d clusters, %d exact) of %d px" % (
        h["above_min_cover"], 100 * ARGS.min_cover, h["clusters"], h["exact_colours"], h["pixels"]))
    for col in h["colours"][:14]:
        print("      #%s %5.1f%%  Y %5.1f  hue %5.1f sat %.2f val %.2f" % (
            col["hex"], 100 * col["cover"], col["Y"], col["hue"], col["sat"], col["val"]))
    y = c["Y"]
    if y:
        print("    Y mean %.1f median %.1f p10 %.1f p90 %.1f (min %.0f max %.0f)" % (
            y["mean"], y["median"], y["p10"], y["p90"], y["min"], y["max"]))
    o = c["orphans"]
    print("    orphans %d (4-orphans %d) of %d judged px (%.2f%%)%s" % (
        o["orphans"], o["orphans_4"], o["judged"], 100 * o["share"],
        ("  first: " + " ".join("%d,%d" % tuple(p) for p in o["where"][:6])) if o["orphans"] else ""))


def print_sprite(s, bands):
    print("SPRITE %s  %dx%d, %d figure px, sidecar %s" % (s["file"], *s["size"], s["figure_pixels"],
                                                         "yes" if s["id_sidecar"] else "NO"))
    t = s["total"]
    print("  total colours %d exact / %d within tol (limit %d, bands %d): %s" % (
        t["exact"], t["within_tol"], t["limit"], bands, "ok" if t["exact"] <= t["limit"] else "OVER"))
    o = s["orphans"]
    extra = (", %d without highlights" % o["without_highlights"]) if "without_highlights" in o else ""
    print("  orphans %d (4-orphans %d)%s%s" % (o["orphans"], o["orphans_4"], extra,
          ("  first: " + " ".join("%d,%d" % tuple(p) for p in o["where"][:8])) if o["orphans"] else ""))
    if "unlabelled" in s and (s["unlabelled"] or s["labelled_background"]):
        print("  WARNING: %d figure px without an id, %d background px with one" % (
            s["unlabelled"], s["labelled_background"]))
    if "outline_colours" in s:
        print("  outline colours: %d" % s["outline_colours"])
    for name, e in s.get("materials", {}).items():
        lim = e["limit"]
        verdict = "" if lim is None else ("ok" if e["exact"] <= lim else "OVER")
        bits = ["%-14s %5d px  colours %2d exact / %2d tol" % (name, e["pixels"], e["exact"], e["within_tol"])]
        if lim is not None:
            bits.append("limit %d %s" % (lim, verdict))
        if "band_tones" in e:
            bits.append("band tones %d, Y spread %.0f" % (e["band_tones"], e["band_Y_spread"]))
        if "outline_colours" in e:
            bits.append("outline %d" % e["outline_colours"])
        if "bands_seen" in e:
            bits.append("bands %s" % e["bands_seen"])
        print("  " + " | ".join(bits))
        print("      " + " ".join("#%s(Y%.0f h%.0f s%.2f %d)" % (c["hex"], c["Y"], c["hue"], c["sat"], c["pixels"])
                                  for c in e["colours"][:10]))
    if "head" in s:
        hd = s["head"]
        if "note" in hd:
            print("  head: " + hd["note"])
        else:
            print("  head: top %s chin %s sole %s -> %s heads (%s; facing %s)" % (
                hd.get("top"), hd.get("chin"), hd.get("sole"), hd.get("heads", "-"), hd.get("chin_rule"),
                hd.get("facing", "?")))
            if "helmet_over_shoulder" in hd:
                print("  helmet width %d px / shoulder width %d px (row %s) = %s" % (
                    hd["helmet_w"], hd["shoulder_w"], hd["shoulder_row"], hd["helmet_over_shoulder"]))


ARGS = None


def main(argv=None):
    global ARGS
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("path", nargs="?", help="picture or folder of pictures")
    ap.add_argument("--crop", action="append", default=[], help="[name=]x,y,w,h (repeatable)")
    ap.add_argument("--tol", type=int, default=3, help="same colour = every channel within this (3)")
    ap.add_argument("--min-cover", type=float, default=0.01, help="histogram: coverage above this (0.01)")
    ap.add_argument("--px", help="judge colours / orphans in art pixels: n or auto")
    ap.add_argument("--phase", help="grid phase px,py in image pixels for --px n (default: found)")
    ap.add_argument("--ratio", action="append", default=[], help="A:B Y ratio of crops (names or 1-based)")
    ap.add_argument("--head", help="top,chin,sole rows by hand -> heads")
    ap.add_argument("--sprite", help="sprite dump png or folder (with <stem>_id.png sidecars)")
    ap.add_argument("--bands", type=int, default=5, help="sprite band count for the budgets (5)")
    ap.add_argument("--movie", help="folder of movie frames")
    ap.add_argument("--flicker", action="store_true", help="movie: flicker share")
    ap.add_argument("--level", type=float, default=24.0, help="movie: change threshold in Y levels (24)")
    ap.add_argument("--fps", type=float, default=30.0, help="movie frame rate (30)")
    ap.add_argument("--frames", help="movie: a:b slice of the frame list")
    ap.add_argument("--change-share", type=float, default=0.02, help="movie: changed frame = this share (0.02)")
    ap.add_argument("--save", help="folder for enlarged crops / maps")
    ap.add_argument("--save-scale", type=int, default=4)
    ap.add_argument("--json", help="write the results here")
    args = ap.parse_args(argv)
    ARGS = args
    if not (args.path or args.sprite or args.movie or args.head):
        ap.error("give a picture / folder, --sprite, --movie or --head")
    crops = [parse_crop(c, i) for i, c in enumerate(args.crop, start=1)]
    result = {}

    if args.path and not args.movie:
        result["pictures"] = []
        for f in picture_list(args.path):
            img = load_rgba(f)
            h, w = img.shape[:2]
            args._current = f
            print("PICTURE %s (%dx%d)" % (f, w, h))
            entry = {"file": f, "size": [w, h], "crops": []}
            for name, box in (crops or [("whole", [0, 0, w, h])]):
                cb = clip_box(box, w, h)
                if cb is None:
                    print("  [%s] outside the picture" % name)
                    continue
                c = analyse_crop(img, name, cb, args)
                entry["crops"].append(c)
                print_crop(c)
            if args.ratio:
                entry["ratios"] = ratios(entry["crops"], args.ratio)
            elif len(entry["crops"]) == 2:
                entry["ratios"] = ratios(entry["crops"], ["1:2"])
            for r in entry.get("ratios", []):
                if "error" in r:
                    print("  ratio %s: %s" % (r["ratio"], r["error"]))
                else:
                    print("  Y ratio %s: medians %.3f, means %.3f, median difference %+.1f levels" % (
                        r["ratio"], r["median"] or 0, r["mean"] or 0, r["median_diff"]))
            result["pictures"].append(entry)

    if args.head:
        top, chin, sole = (int(v) for v in args.head.split(","))
        heads = (sole - top + 1) / max(1, chin - top + 1)
        result["head"] = {"top": top, "chin": chin, "sole": sole, "heads": round(heads, 2)}
        print("HEAD top %d chin %d sole %d -> %.2f heads" % (top, chin, sole, heads))

    if args.sprite:
        frames, out = [], []
        for f in picture_list(args.sprite):
            s, col, idr = sprite_frame(f, args.tol, args.bands, args.save, args.save_scale)
            print_sprite(s, args.bands)
            out.append(s)
            frames.append((col, idr))
        result["sprite"] = {"frames": out}
        if len(frames) > 1:
            st = stability(frames)
            result["sprite"]["stability"] = st
            if st:
                print("STABILITY helmet + jersey px identical between frames: mean %.3f, min %.3f, "
                      "pairs wholly identical %.3f (%d pairs)" % (st["mean_identical"], st["min_identical"],
                                                                  st["pairs_wholly_identical"], st["pairs"]))
        if len(out) > 1:
            worst = max(out, key=lambda s: s["total"]["exact"])
            print("SPRITE worst frame: %s with %d colours" % (os.path.basename(worst["file"]),
                                                             worst["total"]["exact"]))

    if args.movie:
        box = crops[0][1] if crops else None
        m = movie(args.movie, box, args.level, args.fps, args.frames, args.flicker, args.change_share, args.save)
        result["movie"] = m
        print("MOVIE %s: %d frames, crop %s" % (args.movie, m["frames"], m["crop"]))
        print("  changed frames %d (> %.0f%% of the crop by > %.0f levels) = %.2f a second at %.0f fps" % (
            m["changed_frames"], 100 * args.change_share, args.level, m["changes_per_second"], args.fps))
        if args.flicker:
            print("  flicker share %.3f%% (>= 3 reversals in 8 frames); >= 1: %.3f%%, >= 2: %.3f%%" % (
                100 * m["flicker_share"], 100 * m["reversal_ge1_share"], 100 * m["reversal_ge2_share"]))

    if args.json:
        with open(args.json, "w", encoding="utf-8") as fh:
            json.dump(result, fh, indent=1)
        print("JSON -> %s" % args.json)
    return result


if __name__ == "__main__":
    main()
