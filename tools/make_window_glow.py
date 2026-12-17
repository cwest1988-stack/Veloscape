#!/usr/bin/env python3
"""Night "glow maps" for textured building models (owner, 17 Nov 2026: "carry on the realism upgrades to
all buildings, including cottage"): which texels of a model's texture are window glass (or a lit shop
front / sign), so the game can light them at night (scan.gdshader glow_tex, models.gd).

    python tools/make_window_glow.py [--only cottage,flats,shop] [--debug <dir>]

Writes <model>_glow.png (1024 px, RGB) beside each model in assets/models/house_cottage, house_flats
and house_shop:
    R, G  window glass, in two groups (each window pane cluster is in one of them): the game lights
          each group or not per building, so neighbours differ
    B     always lit at night, showing the texture itself (shop front, illuminated sign)

Cottage / flats (Meshy models with one painted texture): glass = texels of the right colour (cottage:
neutral mid-grey leaded panes; flats: pale grey-blue panes) that lie on triangles facing sideways
(walls, not roofs or the ground), in compact blobs of a window's size. Shop (our own atlas,
tools/make_minimart_texture.py): the shop front and fascia regions of tools/blender/minimart_layout.json.
"""
import argparse
import glob
import json
import os

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODELS = os.path.join(ROOT, "assets", "models")
OUT = 1024

# colour tests on the texture (sRGB 0-255): lum range, max saturation, extra
RULES = {
    # leaded panes: neutral grey and mottled (flat grey render of the same tone is not glass: "std")
    "cottage": {"lum": (72, 170), "sat": 0.10, "blue": False, "area": (150, 9000), "fill": 0.45, "y": (0.9, 6.0),
                "std": 9.0, "close": 4},
    "flats": {"lum": (140, 232), "sat": 0.20, "blue": True, "area": (60, 30000), "fill": 0.40, "y": (0.5, 30.0)},
}


def wall_mask(glb, size, y_range):
    """Texels covered by triangles that face sideways (walls) within a height range."""
    import trimesh
    scene = trimesh.load(glb, process=False)
    meshes = scene.geometry.values() if hasattr(scene, "geometry") else [scene]
    img = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(img)
    n_tri = 0
    for m in meshes:
        uv = getattr(m.visual, "uv", None)
        if uv is None:
            continue
        v = np.asarray(m.vertices)
        f = np.asarray(m.faces)
        nrm = np.asarray(m.face_normals)
        cy = v[f][:, :, 1].mean(1)
        keep = (np.abs(nrm[:, 1]) < 0.35) & (cy > y_range[0]) & (cy < y_range[1])
        px = np.column_stack([uv[:, 0] % 1.0, 1.0 - (uv[:, 1] % 1.0)]) * size   # trimesh flips v: back to image rows
        for tri in f[keep]:
            d.polygon([tuple(px[k]) for k in tri], fill=255)
        n_tri += int(keep.sum())
    return np.asarray(img) > 0, n_tri


def glass_mask(tex, rule, walls):
    a = np.asarray(tex.convert("RGB"), np.float32)
    mx, mn = a.max(2), a.min(2)
    lum = a @ np.array([0.299, 0.587, 0.114], np.float32)
    sat = (mx - mn) / np.maximum(mx, 1.0)
    ok = (lum >= rule["lum"][0]) & (lum <= rule["lum"][1]) & (sat <= rule["sat"]) & walls
    if rule["blue"]:
        ok &= a[:, :, 2] >= a[:, :, 0] - 2
    ok = ndimage.binary_closing(ok, iterations=int(rule.get("close", 2)))   # join panes across glazing bars
    ok = ndimage.binary_opening(ok, iterations=1)
    lab, n = ndimage.label(ok)
    out = np.zeros(ok.shape, np.uint8)
    kept = 0
    if n:
        objs = ndimage.find_objects(lab)
        areas = ndimage.sum(ok, lab, range(1, n + 1))
        scale = (ok.shape[0] / 2048.0) ** 2
        for i, sl in enumerate(objs):
            ar = areas[i]
            h, w = sl[0].stop - sl[0].start, sl[1].stop - sl[1].start
            if not (rule["area"][0] * scale <= ar <= rule["area"][1] * scale):
                continue
            if ar / float(h * w) < rule["fill"] or max(h, w) > 6 * min(h, w):
                continue
            if rule.get("std") and float(lum[sl][lab[sl] == i + 1].std()) < rule["std"]:
                continue
            group = 1 + ((sl[0].start * 7919 + sl[1].start * 104729) // 97) % 2
            out[sl][lab[sl] == i + 1] = group
            kept += 1
    return out, kept


def wall_texels(glb, size, y_range):
    """Every texel on a wall triangle with its 3D position: (rows, cols, points)."""
    import trimesh
    scene = trimesh.load(glb, process=False)
    rows, cols, pts = [], [], []
    for m in (scene.geometry.values() if hasattr(scene, "geometry") else [scene]):
        uv = getattr(m.visual, "uv", None)
        if uv is None:
            continue
        v = np.asarray(m.vertices)
        f = np.asarray(m.faces)
        nrm = np.asarray(m.face_normals)
        cy = v[f][:, :, 1].mean(1)
        keep = (np.abs(nrm[:, 1]) < 0.35) & (cy > y_range[0]) & (cy < y_range[1])
        px = np.column_stack([uv[:, 0] % 1.0, 1.0 - (uv[:, 1] % 1.0)]) * size
        for tri in f[keep]:
            a, b, c = px[tri]
            x0, x1 = int(np.floor(min(a[0], b[0], c[0]))), int(np.ceil(max(a[0], b[0], c[0])))
            y0, y1 = int(np.floor(min(a[1], b[1], c[1]))), int(np.ceil(max(a[1], b[1], c[1])))
            x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, size - 1), min(y1, size - 1)
            if x1 < x0 or y1 < y0:
                continue
            den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
            if abs(den) < 1e-9:
                continue
            gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
            w0 = ((b[1] - c[1]) * (gx - c[0]) + (c[0] - b[0]) * (gy - c[1])) / den
            w1 = ((c[1] - a[1]) * (gx - c[0]) + (a[0] - c[0]) * (gy - c[1])) / den
            w2 = 1.0 - w0 - w1
            ins = (w0 >= -0.02) & (w1 >= -0.02) & (w2 >= -0.02)
            if not ins.any():
                continue
            P = w0[ins][:, None] * v[tri[0]] + w1[ins][:, None] * v[tri[1]] + w2[ins][:, None] * v[tri[2]]
            rows.append(gy[ins].astype(np.int32))
            cols.append(gx[ins].astype(np.int32))
            pts.append(P)
    if not pts:
        return np.zeros(0, np.int32), np.zeros(0, np.int32), np.zeros((0, 3))
    return np.concatenate(rows), np.concatenate(cols), np.concatenate(pts)


def transfer(ref_glb, ref_groups, glb, size, y_range, reach=0.07):
    """The reference building's glass, carried to a retextured copy of the same building through 3D:
    a wall texel of the copy is glass when a glass texel of the reference lies within `reach` metres."""
    from scipy.spatial import cKDTree
    r, c, P = wall_texels(ref_glb, ref_groups.shape[0], y_range)
    g = ref_groups[r, c]
    tree = cKDTree(P[g > 0])
    gid = g[g > 0]
    r2, c2, P2 = wall_texels(glb, size, y_range)
    d, i = tree.query(P2, distance_upper_bound=reach)
    hit = np.isfinite(d)
    out = np.zeros((size, size), np.uint8)
    out[r2[hit], c2[hit]] = gid[i[hit]]
    return out


def save_glow(path, groups=None, always=None, size=None):
    h = size or (groups.shape[0] if groups is not None else always.shape[0])
    rgb = np.zeros((h, h, 3), np.uint8)
    if groups is not None:
        rgb[:, :, 0] = np.where(groups == 1, 255, 0)
        rgb[:, :, 1] = np.where(groups == 2, 255, 0)
    if always is not None:
        rgb[:, :, 2] = always
    im = Image.fromarray(rgb)
    if h != OUT:
        im = im.resize((OUT, OUT), Image.BILINEAR)
    im.save(path)


REFERENCE = {"flats": "meshy_flats_redbrick"}   # the retextures of one building take this one's windows


def do_painted(kind, debug):
    rule = RULES[kind]
    ref = None
    dirs = sorted(glob.glob(os.path.join(MODELS, "house_" + kind, "*")))
    if kind in REFERENCE:
        dirs.sort(key=lambda p: os.path.basename(p) != REFERENCE[kind])
    for d in dirs:
        glbs = [p for p in glob.glob(os.path.join(d, "*.glb"))]
        if not glbs:
            continue
        glb = glbs[0]
        tex_p = os.path.splitext(glb)[0] + ".png"
        if not os.path.exists(tex_p):
            print(f"  {os.path.basename(d)}: no texture beside the model, skipped")
            continue
        tex = Image.open(tex_p)
        walls, n_tri = wall_mask(glb, tex.size[0], rule["y"])
        if ref is not None:
            groups = transfer(ref[0], ref[1], glb, tex.size[0], rule["y"])
            kept = int(ndimage.label(groups > 0)[1])
        else:
            groups, kept = glass_mask(tex, rule, walls)
            if kind in REFERENCE and os.path.basename(d) == REFERENCE[kind]:
                ref = (glb, groups)
        out = os.path.splitext(glb)[0] + "_glow.png"
        save_glow(out, groups=groups)
        share = 100.0 * float((groups > 0).mean())
        print(f"  {os.path.basename(d)}: {kept} windows, {share:.2f}% of the texture, {n_tri} wall triangles -> {os.path.basename(out)}")
        if debug:
            a = np.asarray(tex.convert("RGB")).copy()
            a[groups == 1] = (255, 60, 0)
            a[groups == 2] = (0, 200, 255)
            Image.fromarray(a).resize((1400, 1400)).save(os.path.join(debug, os.path.basename(d) + "_glow_debug.png"))


def do_shop(debug):
    lay_p = os.path.join(ROOT, "tools", "blender", "minimart_layout.json")
    if not os.path.exists(lay_p):
        print("  shop: no minimart_layout.json, skipped")
        return
    lay = json.load(open(lay_p, encoding="utf-8"))
    size = int(lay["size"])
    always = np.zeros((size, size), np.uint8)
    x0, y0, x1, y1 = lay["regions"]["front"]
    always[y0:y1, x0:x1] = 255              # the lit shop seen through its windows
    x0, y0, x1, y1 = lay["regions"]["fascia"]
    always[y0:y1, x0:x1] = 150              # the sign, lit from its trough light
    for d in sorted(glob.glob(os.path.join(MODELS, "house_shop", "*"))):
        glbs = glob.glob(os.path.join(d, "*.glb"))
        if not glbs:
            continue
        out = os.path.splitext(glbs[0])[0] + "_glow.png"
        save_glow(out, always=always, size=size)
        print(f"  {os.path.basename(d)}: shop front + sign -> {os.path.basename(out)}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", default="cottage,flats,shop")
    ap.add_argument("--debug", default="")
    a = ap.parse_args()
    if a.debug:
        os.makedirs(a.debug, exist_ok=True)
    for kind in a.only.split(","):
        if kind == "shop":
            do_shop(a.debug)
        elif kind in RULES:
            do_painted(kind, a.debug)


if __name__ == "__main__":
    main()
