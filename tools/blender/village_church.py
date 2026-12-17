"""Veloscape HD-2D English stone parish church generator (Blender 4.5).

Builds a stylized weathered-stone parish church with crenellated west tower,
short slate spire, nave, lower chancel, gabled south porch, buttresses,
Gothic tracery windows, gravestones, chest tomb, churchyard cross, and
grassy churchyard plot — matching the HD-2D village biome aesthetic.

Run:
    veloscape\\tools\\blender\\blender.exe --background --factory-startup --python veloscape\\tools\\blender\\village_church.py -- --out veloscape\\assets\\models\\village_church

--house (2 Dec 2026: the builder lays churches out as plots among the houses, builder houses.py): the
churchyard grows to 22 x 19 m inside a low stone boundary wall with coping, a gap at the front with an oak
lychgate (slate roof, gates standing open) on the path to the porch, two clipped yews, more gravestones in
rows; and it is written in the house-model frame (x across, front edge on z = 0, everything behind in -z,
like assets/models/house_*/; in Blender +Y away from the road) to <out>/village_church/village_church.glb
with a house.json card (kind "church"):
    tools\\blender\\blender.exe --background --factory-startup --python tools\\blender\\village_church.py -- --house --out assets\\models\\house_church
Without --house the old model (centred, front towards glTF -Z, for game_hd2d furniture.gd's own churches in
worlds built before the plots) is made as before (only the long walls' window hoods, which hung in the air,
are back over their windows).
"""
import json
import math
import os
import random
import sys

import bpy
import bmesh
import numpy as np
from mathutils import Matrix, Vector


def _make_tex(name, w, h, fn):
    img = bpy.data.images.new(name, width=w, height=h, alpha=False)
    arr = fn(w, h)
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.clip(arr, 0.0, 1.0)
    img.pixels.foreach_set(rgba.ravel())
    img.pack()
    return img


def _stone_tex(w=128, h=128):
    rng = np.random.default_rng(101)
    arr = np.zeros((h, w, 3), dtype=np.float32)
    base = np.array([0.67, 0.64, 0.56], dtype=np.float32)
    arr[:, :] = base
    rows = 16
    rh = h // rows
    for r in range(rows):
        y0, y1 = r * rh, (r + 1) * rh
        cols = 8 if r % 2 == 0 else 8
        cw = w // cols
        off = (cw // 2) if (r % 2 == 1) else 0
        for c in range(-1, cols + 1):
            x0 = max(0, c * cw + off)
            x1 = min(w, (c + 1) * cw + off)
            if x1 <= x0:
                continue
            tone = rng.uniform(0.84, 1.13)
            tint = rng.uniform(-0.02, 0.02, size=3)
            arr[y0:y1, x0:x1] = base * tone + tint
            # Subtle mortar lines
            arr[y0:y0 + 1, x0:x1] *= 0.72
            if x0 > 0:
                arr[y0:y1, x0:x0 + 1] *= 0.74
    # Fine weathering speckle
    arr += rng.uniform(-0.025, 0.025, size=(h, w, 3))
    return arr


def _slate_tex(w=128, h=128):
    rng = np.random.default_rng(202)
    arr = np.zeros((h, w, 3), dtype=np.float32)
    base = np.array([0.28, 0.32, 0.38], dtype=np.float32)
    rows = 16
    rh = h // rows
    for r in range(rows):
        y0, y1 = r * rh, (r + 1) * rh
        cols = 10
        cw = w // cols
        off = (cw // 2) if (r % 2 == 1) else 0
        for c in range(-1, cols + 1):
            x0 = max(0, c * cw + off)
            x1 = min(w, (c + 1) * cw + off)
            if x1 <= x0:
                continue
            tone = rng.uniform(0.76, 1.24)
            arr[y0:y1, x0:x1] = base * tone
            arr[y0:y0 + 1, x0:x1] *= 0.65
            if x0 > 0:
                arr[y0:y1, x0:x0 + 1] *= 0.72
    arr += rng.uniform(-0.02, 0.02, size=(h, w, 3))
    return arr


def _grass_tex(w=128, h=128):
    rng = np.random.default_rng(303)
    base = np.array([0.33, 0.47, 0.21], dtype=np.float32)
    # Chunky pixel-art turf variation
    small = rng.uniform(0.82, 1.18, size=(32, 32, 1))
    grid = np.repeat(np.repeat(small, 4, axis=0), 4, axis=1)
    arr = base * grid + rng.uniform(-0.02, 0.02, size=(h, w, 3))
    return arr


def _yew_tex(w=64, h=64):
    rng = np.random.default_rng(505)
    base = np.array([0.10, 0.22, 0.10], dtype=np.float32)
    small = rng.uniform(0.70, 1.30, size=(h // 2, w // 2, 1))
    arr = base * np.repeat(np.repeat(small, 2, axis=0), 2, axis=1)
    dark = np.repeat(np.repeat(rng.random((h // 4, w // 4, 1)) < 0.3, 4, axis=0), 4, axis=1)
    return np.where(dark, arr * 0.65, arr) + rng.uniform(-0.01, 0.01, size=(h, w, 3))


def _wood_tex(w=64, h=64):
    rng = np.random.default_rng(404)
    base = np.array([0.40, 0.25, 0.14], dtype=np.float32)
    arr = np.zeros((h, w, 3), dtype=np.float32)
    planks = 8
    pw = w // planks
    for p in range(planks):
        x0, x1 = p * pw, (p + 1) * pw
        arr[:, x0:x1] = base * rng.uniform(0.84, 1.14)
        arr[:, x0:x0 + 1] *= 0.55
    arr += rng.uniform(-0.02, 0.02, size=(h, w, 3))
    return arr


def _make_mat(name, img=None, color=(0.5, 0.5, 0.5), rough=0.88, metal=0.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal
    if img is not None:
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = img
        tex.interpolation = "Closest"
        nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    else:
        bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    return mat


def _box_uv(bm, uvl, scale=0.35):
    for f in bm.faces:
        n = f.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for lp in f.loops:
            c = lp.vert.co
            if az >= ax and az >= ay:
                lp[uvl].uv = (c.x * scale, c.y * scale)
            elif ax >= ay:
                lp[uvl].uv = (c.y * scale, c.z * scale)
            else:
                lp[uvl].uv = (c.x * scale, c.z * scale)


def _add_box(bm, mat_idx, cx, cy, z0, sx, sy, sz, rot_z=0.0, rot_y=0.0):
    m = Matrix.Translation((cx, cy, z0 + sz * 0.5))
    if rot_z != 0.0:
        m = m @ Matrix.Rotation(rot_z, 4, "Z")
    if rot_y != 0.0:
        m = m @ Matrix.Rotation(rot_y, 4, "Y")
    res = bmesh.ops.create_cube(bm, size=1.0)
    verts = res["verts"]
    for v in verts:
        v.co.x *= sx
        v.co.y *= sy
        v.co.z *= sz
        v.co = m @ v.co
    vset = set(verts)
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_idx


def _add_gable_prism(bm, mat_idx, cx, cy, z0, length_x, width_y, ridge_h, axis="X"):
    """Triangular prism roof/gable along X (or Y)."""
    hx = length_x * 0.5
    hy = width_y * 0.5
    if axis == "X":
        pts = [
            Vector((cx - hx, cy - hy, z0)),
            Vector((cx + hx, cy - hy, z0)),
            Vector((cx + hx, cy + hy, z0)),
            Vector((cx - hx, cy + hy, z0)),
            Vector((cx - hx, cy, z0 + ridge_h)),
            Vector((cx + hx, cy, z0 + ridge_h)),
        ]
    else:
        pts = [
            Vector((cx - hy, cy - hx, z0)),
            Vector((cx - hy, cy + hx, z0)),
            Vector((cx + hy, cy + hx, z0)),
            Vector((cx + hy, cy - hx, z0)),
            Vector((cx, cy - hx, z0 + ridge_h)),
            Vector((cx, cy + hx, z0 + ridge_h)),
        ]
    vs = [bm.verts.new(p) for p in pts]
    faces = [
        (vs[0], vs[1], vs[5], vs[4]),
        (vs[2], vs[3], vs[4], vs[5]),
        (vs[3], vs[0], vs[4]),
        (vs[1], vs[2], vs[5]),
        (vs[3], vs[2], vs[1], vs[0]),
    ]
    for fv in faces:
        f = bm.faces.new(fv)
        f.material_index = mat_idx


def _add_cross(bm, mat_idx, cx, cy, z0, scale=1.0):
    _add_box(bm, mat_idx, cx, cy, z0, 0.14 * scale, 0.14 * scale, 0.72 * scale)
    _add_box(bm, mat_idx, cx, cy, z0 + 0.42 * scale, 0.44 * scale, 0.12 * scale, 0.14 * scale)


def _add_prism(bm, mat_idx, cx, cy, z0, z1, r0, r1, n=8):
    """Upright n-sided frustum (yews)."""
    lo = [bm.verts.new((cx + r0 * math.cos(2 * math.pi * k / n), cy + r0 * math.sin(2 * math.pi * k / n), z0)) for k in range(n)]
    hi = [bm.verts.new((cx + r1 * math.cos(2 * math.pi * k / n), cy + r1 * math.sin(2 * math.pi * k / n), z1)) for k in range(n)]
    faces = [bm.faces.new(list(reversed(lo))), bm.faces.new(hi)]
    for k in range(n):
        faces.append(bm.faces.new((lo[k], lo[(k + 1) % n], hi[(k + 1) % n], hi[k])))
    for f in faces:
        f.material_index = mat_idx


def _add_yew(bm, yew_idx, wood_idx, x, y, z0, s=1.0):
    """A clipped churchyard yew: short trunk, three stacked tapering tiers of dark foliage."""
    _add_box(bm, wood_idx, x, y, z0, 0.45 * s, 0.45 * s, 1.1 * s)
    _add_prism(bm, yew_idx, x, y, z0 + 0.7 * s, z0 + 2.5 * s, 1.55 * s, 1.75 * s)
    _add_prism(bm, yew_idx, x, y, z0 + 2.5 * s, z0 + 3.9 * s, 1.75 * s, 1.25 * s)
    _add_prism(bm, yew_idx, x, y, z0 + 3.9 * s, z0 + 5.3 * s, 1.25 * s, 0.25 * s)


def _add_buttress(bm, mat_idx, x, y, z0, w, d, h, dir_x=0.0, dir_y=0.0):
    """Two-stage stepped Gothic buttress."""
    _add_box(bm, mat_idx, x + dir_x * d * 0.15, y + dir_y * d * 0.15, z0, w, d, h * 0.58)
    _add_box(bm, mat_idx, x, y, z0 + h * 0.58, w * 0.86, d * 0.72, h * 0.42)


def _add_window(bm, stone_idx, glass_idx, cx, cy, z0, w, h, along_x=True, outward=1.0):
    """Recessed Gothic window with stone surround, mullion, and pointed top."""
    d_frame = 0.22
    d_glass = 0.08
    if along_x:
        # Stone sill & side jambs + pointed hood
        _add_box(bm, stone_idx, cx, cy + outward * 0.06, z0 - 0.10, w + 0.26, d_frame, 0.12)
        _add_box(bm, stone_idx, cx - w * 0.5 - 0.06, cy + outward * 0.04, z0, 0.12, d_frame, h * 0.76)
        _add_box(bm, stone_idx, cx + w * 0.5 + 0.06, cy + outward * 0.04, z0, 0.12, d_frame, h * 0.76)
        _add_box(bm, stone_idx, cx, cy + outward * 0.04, z0, 0.08, d_frame * 0.8, h * 0.86)
        # (2 Dec 2026: x and y were swapped here, so these hoods hung in the air off the church - two of
        # them high up behind the tower - instead of over their windows)
        _add_gable_prism(bm, stone_idx, cx, cy + outward * 0.04, z0 + h * 0.72, d_frame, w + 0.24, h * 0.34, axis="Y")
        # Recessed glass
        _add_box(bm, glass_idx, cx, cy - outward * 0.02, z0 + 0.02, w, d_glass, h * 0.74)
    else:
        _add_box(bm, stone_idx, cx + outward * 0.06, cy, z0 - 0.10, d_frame, w + 0.26, 0.12)
        _add_box(bm, stone_idx, cx + outward * 0.04, cy - w * 0.5 - 0.06, z0, d_frame, 0.12, h * 0.76)
        _add_box(bm, stone_idx, cx + outward * 0.04, cy + w * 0.5 + 0.06, z0, d_frame, 0.12, h * 0.76)
        _add_box(bm, stone_idx, cx + outward * 0.04, cy, z0, d_frame * 0.8, 0.08, h * 0.86)
        _add_gable_prism(bm, stone_idx, cx + outward * 0.04, cy, z0 + h * 0.72, d_frame, w + 0.24, h * 0.34, axis="X")
        _add_box(bm, glass_idx, cx - outward * 0.02, cy, z0 + 0.02, d_glass, w, h * 0.74)


# --house: the churchyard plot (m) and its boundary wall
HOUSE_W, HOUSE_D = 22.0, 19.0
WALL_T, WALL_H = 0.5, 1.05
GATE_X0, GATE_X1 = -1.25, 0.85          # the gap in the front wall (the path runs at x = -0.2)


def build_church(out_dir, house=False):
    bpy.ops.wm.read_factory_settings(use_empty=True)

    stone_img = _make_tex("ChurchStone", 128, 128, _stone_tex)
    slate_img = _make_tex("ChurchSlate", 128, 128, _slate_tex)
    grass_img = _make_tex("ChurchGrass", 128, 128, _grass_tex)
    wood_img = _make_tex("ChurchWood", 64, 64, _wood_tex)

    mat_stone = _make_mat("Stone", stone_img, rough=0.92)
    mat_slate = _make_mat("Slate", slate_img, rough=0.78)
    mat_grass = _make_mat("Grass", grass_img, rough=0.95)
    mat_wood = _make_mat("Wood", wood_img, rough=0.82)
    mat_glass = _make_mat("Glass", color=(0.14, 0.17, 0.21), rough=0.25, metal=0.1)
    mat_path = _make_mat("Path", color=(0.54, 0.47, 0.36), rough=0.95)
    mat_earth = _make_mat("Earth", color=(0.24, 0.19, 0.13), rough=0.96)

    mats = [mat_stone, mat_slate, mat_grass, mat_wood, mat_glass, mat_path, mat_earth]
    M_STONE, M_SLATE, M_GRASS, M_WOOD, M_GLASS, M_PATH, M_EARTH = range(7)
    if house:
        mats.append(_make_mat("Yew", _make_tex("ChurchYew", 64, 64, _yew_tex), rough=0.95))
    M_YEW = 7

    bm = bmesh.new()
    # Local frame in Blender (Z-up):
    # +Y = towards the road (south front of church faces +Y so porch & churchyard face the road)
    # -X = West (tower), +X = East (chancel)

    # 1. Grassy churchyard plinth (20 m wide x 17 m deep, raised 0.24 m)
    Z0 = 0.24
    if house:
        # The whole walled churchyard, its earth reaching 0.45 m below the ground (plots are not dead level).
        _add_box(bm, M_EARTH, 0.0, 0.0, -0.45, HOUSE_W - 0.1, HOUSE_D - 0.1, 0.57)
        _add_box(bm, M_GRASS, 0.0, 0.0, 0.12, HOUSE_W - 2 * WALL_T, HOUSE_D - 2 * WALL_T, 0.12)
        _add_box(bm, M_PATH, -0.2, 6.85, Z0, 1.9, 5.3, 0.04)        # from the lychgate to the porch
    else:
        _add_box(bm, M_EARTH, 0.0, 0.0, 0.0, 20.0, 17.0, 0.12)
        _add_box(bm, M_GRASS, 0.0, 0.0, 0.12, 19.8, 16.8, 0.12)
        # Gravel path from road edge (+Y = +8.4) to south porch (+Y = +4.4) and to chest tomb
        _add_box(bm, M_PATH, -0.2, 6.2, Z0, 1.9, 4.4, 0.04)
    _add_box(bm, M_PATH, 3.2, 4.6, Z0, 5.4, 1.3, 0.04)

    # 2. West Bell Tower (cx = -5.6, cy = 0.0, 4.2 x 4.2, height 10.2 m)
    tx, ty = -5.6, 0.0
    tw, th = 4.2, 10.2
    _add_box(bm, M_STONE, tx, ty, Z0, tw, tw, th)
    # Tower stepped corner buttresses
    for sx in (-1.0, 1.0):
        for sy in (-1.0, 1.0):
            _add_buttress(bm, M_STONE, tx + sx * 2.05, ty + sy * 2.05, Z0, 0.72, 0.72, 7.6, sx, sy)
    # Crenellated battlements around parapet
    par_z = Z0 + th
    _add_box(bm, M_STONE, tx, ty, par_z - 0.15, tw + 0.30, tw + 0.30, 0.22)  # stringcourse
    merlon_pts = [-1.65, -0.55, 0.55, 1.65]
    for mx in merlon_pts:
        _add_box(bm, M_STONE, tx + mx, ty + 1.95, par_z, 0.65, 0.42, 0.78)
        _add_box(bm, M_STONE, tx + mx, ty - 1.95, par_z, 0.65, 0.42, 0.78)
    for my in (-0.65, 0.65):
        _add_box(bm, M_STONE, tx - 1.95, ty + my, par_z, 0.42, 0.65, 0.78)
        _add_box(bm, M_STONE, tx + 1.95, ty + my, par_z, 0.42, 0.65, 0.78)

    # Short stepped slate spire inside battlements
    spire_z = par_z + 0.05
    for step in range(5):
        f = 1.0 - step * 0.19
        _add_box(bm, M_SLATE, tx, ty, spire_z + step * 0.65, 2.8 * f, 2.8 * f, 0.68)
    _add_cross(bm, M_STONE, tx, ty, spire_z + 5 * 0.65, scale=0.85)

    # Tower belfry windows (4 faces) & west door + lancets
    _add_window(bm, M_STONE, M_GLASS, tx, ty + tw * 0.5, Z0 + 7.2, 0.95, 1.85, along_x=True, outward=1.0)
    _add_window(bm, M_STONE, M_GLASS, tx, ty - tw * 0.5, Z0 + 7.2, 0.95, 1.85, along_x=True, outward=-1.0)
    _add_window(bm, M_STONE, M_GLASS, tx - tw * 0.5, ty, Z0 + 7.2, 0.95, 1.85, along_x=False, outward=-1.0)
    _add_window(bm, M_STONE, M_GLASS, tx + tw * 0.5, ty, Z0 + 7.2, 0.95, 1.85, along_x=False, outward=1.0)
    # West door & lower slit
    _add_box(bm, M_STONE, tx - tw * 0.5 - 0.14, ty, Z0, 0.36, 1.75, 2.55)
    _add_box(bm, M_WOOD, tx - tw * 0.5 - 0.22, ty, Z0, 0.14, 1.25, 2.15)
    _add_box(bm, M_GLASS, tx, ty + tw * 0.5 + 0.02, Z0 + 4.4, 0.24, 0.12, 0.85)

    # 3. Main Nave (cx = 0.6, cy = 0.0, 8.6 x 5.8, wall h = 4.6 m, gable ridge +2.9 m)
    nx, ny = 0.6, 0.0
    nl, nw, nh = 8.6, 5.8, 4.6
    _add_box(bm, M_STONE, nx, ny, Z0, nl, nw, nh)
    # Stone gable wall at east end + slate roof
    _add_gable_prism(bm, M_STONE, nx, ny, Z0 + nh, nl, nw, 2.85, axis="X")
    _add_gable_prism(bm, M_SLATE, nx, ny, Z0 + nh - 0.12, nl + 0.38, nw + 0.52, 3.05, axis="X")
    _add_cross(bm, M_STONE, nx + nl * 0.5 - 0.12, ny, Z0 + nh + 2.95, scale=0.8)

    # Nave buttresses & Gothic windows
    for bx in (-2.4, 0.6, 3.6):
        _add_buttress(bm, M_STONE, bx, ny + nw * 0.5 + 0.22, Z0, 0.58, 0.65, 3.9, 0.0, 1.0)
        _add_buttress(bm, M_STONE, bx, ny - nw * 0.5 - 0.22, Z0, 0.58, 0.65, 3.9, 0.0, -1.0)
    for wx in (2.1,):
        _add_window(bm, M_STONE, M_GLASS, wx, ny + nw * 0.5, Z0 + 1.45, 1.25, 2.35, along_x=True, outward=1.0)
        _add_window(bm, M_STONE, M_GLASS, wx, ny - nw * 0.5, Z0 + 1.45, 1.25, 2.35, along_x=True, outward=-1.0)
    _add_window(bm, M_STONE, M_GLASS, -1.0, ny - nw * 0.5, Z0 + 1.45, 1.25, 2.35, along_x=True, outward=-1.0)

    # 4. South Porch (cx = -0.2, cy = 3.85, 2.3 x 2.2, wall h = 2.6 m)
    px, py = -0.2, 3.85
    _add_box(bm, M_STONE, px, py, Z0, 2.35, 2.15, 2.65)
    _add_gable_prism(bm, M_STONE, px, py, Z0 + 2.65, 2.35, 2.15, 1.35, axis="Y")
    _add_gable_prism(bm, M_SLATE, px, py + 0.08, Z0 + 2.55, 2.68, 2.35, 1.50, axis="Y")
    _add_cross(bm, M_STONE, px, py + 1.05, Z0 + 3.98, scale=0.58)
    # Recessed oak porch door facing road (+Y)
    _add_box(bm, M_STONE, px, py + 1.08, Z0, 1.55, 0.28, 2.25)
    _add_box(bm, M_WOOD, px, py + 1.12, Z0, 1.12, 0.14, 1.92)

    # 5. East Chancel (cx = 6.5, cy = 0.0, 3.8 x 4.6, wall h = 3.8 m)
    cx_ch, cy_ch = 6.5, 0.0
    cl, cw, ch = 3.8, 4.6, 3.8
    _add_box(bm, M_STONE, cx_ch, cy_ch, Z0, cl, cw, ch)
    _add_gable_prism(bm, M_STONE, cx_ch, cy_ch, Z0 + ch, cl, cw, 2.30, axis="X")
    _add_gable_prism(bm, M_SLATE, cx_ch, cy_ch, Z0 + ch - 0.10, cl + 0.34, cw + 0.46, 2.48, axis="X")
    _add_cross(bm, M_STONE, cx_ch + cl * 0.5 - 0.12, cy_ch, Z0 + ch + 2.38, scale=0.72)
    _add_window(bm, M_STONE, M_GLASS, cx_ch, cy_ch + cw * 0.5, Z0 + 1.30, 1.10, 1.95, along_x=True, outward=1.0)
    _add_window(bm, M_STONE, M_GLASS, cx_ch, cy_ch - cw * 0.5, Z0 + 1.30, 1.10, 1.95, along_x=True, outward=-1.0)
    _add_window(bm, M_STONE, M_GLASS, cx_ch + cl * 0.5, cy_ch, Z0 + 1.35, 1.55, 2.35, along_x=False, outward=1.0)
    if house:
        # Stone coped gables over the slate roofs' ends (they ran past the stone gables, so each end read as slate,
        # like a hipped roof): the nave's east end, the chancel's east end and the porch's front.
        _add_gable_prism(bm, M_STONE, nx + (nl + 0.38) * 0.5 + 0.05, ny, Z0 + nh - 0.14, 0.12, nw + 0.62, 3.13, axis="X")
        _add_gable_prism(bm, M_STONE, cx_ch + (cl + 0.34) * 0.5 + 0.05, cy_ch, Z0 + ch - 0.12, 0.12, cw + 0.56, 2.56,
                         axis="X")
        _add_gable_prism(bm, M_STONE, px, py + 0.08 + 1.34 + 0.05, Z0 + 2.53, 0.12, 2.45, 1.57, axis="Y")

    # 6. Chest tomb, churchyard cross, headstones, and grass tufts
    # Chest tomb & cross on south-east lawn
    _add_box(bm, M_STONE, 5.1, 4.5, Z0, 2.15, 1.10, 0.22)
    _add_box(bm, M_STONE, 5.1, 4.5, Z0 + 0.22, 1.80, 0.84, 0.62)
    _add_box(bm, M_STONE, 5.1, 4.5, Z0 + 0.84, 1.98, 0.96, 0.16)
    # Churchyard cross
    _add_box(bm, M_STONE, 7.6, 5.0, Z0, 0.90, 0.90, 0.24)
    _add_box(bm, M_STONE, 7.6, 5.0, Z0 + 0.24, 0.55, 0.55, 0.26)
    _add_cross(bm, M_STONE, 7.6, 5.0, Z0 + 0.50, scale=1.9)

    # Gravestones scattered around the churchyard
    rng = random.Random(777)
    graves = [
        (-8.5, 4.6), (-6.8, 6.2), (-4.5, 5.6), (-3.0, 6.5), (-1.9, 5.5),
        (1.6, 6.1), (2.7, 5.8), (4.0, 6.6), (6.5, 6.2),
        (-8.6, 1.4), (-8.5, -2.5), (-7.2, -5.8), (-4.2, -6.2),
        (0.5, -6.0), (4.2, -5.8), (8.2, -3.5), (8.5, 1.8),
    ]
    for gx, gy in graves:
        gw = rng.uniform(0.52, 0.68)
        gh = rng.uniform(0.82, 1.22)
        gt = rng.uniform(0.14, 0.20)
        rz = rng.uniform(-0.14, 0.14)
        ry = rng.uniform(-0.06, 0.06)
        _add_box(bm, M_STONE, gx, gy, Z0, gw, gt, gh, rot_z=rz, rot_y=ry)

    if house:
        _churchyard(bm, rng, Z0, M_STONE, M_SLATE, M_WOOD, M_YEW)

    # Small grass tufts on the churchyard lawn
    for _ in range(42 if not house else 24):
        tx_g = rng.uniform(-9.2, 9.2)
        ty_g = rng.uniform(-7.6, 7.6)
        if abs(tx_g) < 7.8 and abs(ty_g) < 3.3:
            continue
        if abs(tx_g + 0.2) < 1.3 and ty_g > 3.5:
            continue
        _add_box(bm, M_GRASS, tx_g, ty_g, Z0, rng.uniform(0.14, 0.24), rng.uniform(0.14, 0.24), rng.uniform(0.18, 0.42),
                 rot_z=rng.uniform(0.0, 1.57))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    uvl = bm.loops.layers.uv.verify()
    _box_uv(bm, uvl, scale=0.35)
    if house:
        # House-model frame: turned round (the road side, +Y here, becomes y = 0) and moved back so the
        # whole churchyard lies in +Y (glTF -Z) behind its front wall.
        for v in bm.verts:
            v.co = Vector((-v.co.x, HOUSE_D / 2 - v.co.y, v.co.z))
        out_dir = os.path.join(out_dir, "village_church")

    # Rotate 180 deg around Z? No: +Y is front in Blender, which maps to -Z or +Z in glTF.
    # glTF exports Y-up, with Blender +Y -> glTF -Z! So church front faces -Z in Godot,
    # or +Z when rotated PI around Y. Keep consistent with house models.
    mesh = bpy.data.meshes.new("VillageChurch")
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new("VillageChurch", mesh)
    for m in mats:
        obj.data.materials.append(m)
    bpy.context.collection.objects.link(obj)

    os.makedirs(out_dir, exist_ok=True)
    glb_path = os.path.join(out_dir, "village_church.glb")
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=glb_path,
        use_selection=True,
        export_format="GLB",
        export_materials="EXPORT",
    )
    tris = sum(len(p.vertices) - 2 for p in obj.data.polygons)
    if house:
        top = max(v.co.z for v in obj.data.vertices)
        card = {"kind": "church", "family": "parish_church", "name": "village_church", "landmark": True,
                "width": HOUSE_W, "depth": HOUSE_D, "height": round(top, 2), "units": 1, "front": 0.3,
                "doors": [0.2], "triangles": tris, "source": "tools/blender/village_church.py --house"}
        with open(os.path.join(out_dir, "house.json"), "w", encoding="utf-8") as f:
            json.dump(card, f, indent=1)
    print("VILLAGE_CHURCH_OK: %d tris -> %s" % (tris, glb_path))


def _churchyard(bm, rng, Z0, M_STONE, M_SLATE, M_WOOD, M_YEW):
    """--house: rows of gravestones in the bigger churchyard, the boundary wall with its coping, the
    lychgate over the gap in the front wall, and two yews (church frame: +Y towards the road)."""
    hx, hy = HOUSE_W / 2, HOUSE_D / 2
    more = [(-5.4, 7.9), (-3.4, 8.0), (1.8, 7.9), (3.6, 8.0), (5.6, 7.8),
            (-9.0, -7.9), (-6.6, -8.0), (-4.3, -7.9), (-2.0, -8.0), (0.6, -7.9), (3.0, -8.0), (5.4, -7.9),
            (9.8, -4.6), (9.8, -1.6), (9.8, 1.4), (9.9, 4.0), (-9.9, -4.2), (-9.9, -1.2)]
    for gx, gy in more:
        gw = rng.uniform(0.52, 0.68)
        gh = rng.uniform(0.70, 1.15)
        gt = rng.uniform(0.14, 0.20)
        side = abs(gx) > 9.5
        _add_box(bm, M_STONE, gx, gy, Z0, gt if side else gw, gw if side else gt, gh,
                 rot_z=rng.uniform(-0.12, 0.12), rot_y=rng.uniform(-0.06, 0.06))
    # Boundary wall (coping 0.12 m over it), open between GATE_X0 and GATE_X1 at the front.
    zw0, zw1 = -0.45, WALL_H
    t = WALL_T
    runs = [(-hx, GATE_X0 - 0.6, hy - t, hy), (GATE_X1 + 0.6, hx, hy - t, hy),        # front, either side of the gate
            (-hx, hx, -hy, -hy + t),                                                 # back
            (-hx, -hx + t, -hy + t, hy - t), (hx - t, hx, -hy + t, hy - t)]           # ends
    for x0, x1, y0, y1 in runs:
        _add_box(bm, M_STONE, (x0 + x1) / 2, (y0 + y1) / 2, zw0, x1 - x0, y1 - y0, zw1 - zw0)
        _add_box(bm, M_STONE, (x0 + x1) / 2, (y0 + y1) / 2, zw1, x1 - x0 + 0.1, y1 - y0 + 0.1, 0.12)
    for gx in (GATE_X0 - 0.3, GATE_X1 + 0.3):                                        # gate piers
        _add_box(bm, M_STONE, gx, hy - 0.3, zw0, 0.6, 0.6, WALL_H + 0.45 - zw0)
        _add_box(bm, M_STONE, gx, hy - 0.3, WALL_H + 0.45, 0.68, 0.6, 0.12)
    # Lychgate just inside: four oak posts behind the piers, tie beams, a slate roof with its ridge along the wall.
    lx0, lx1 = GATE_X0 - 0.3, GATE_X1 + 0.3
    ly0, ly1 = hy - 2.6, hy - 0.85
    for px in (lx0, lx1):
        for py in (ly0, ly1):
            _add_box(bm, M_WOOD, px, py, Z0, 0.2, 0.2, 2.25)
        _add_box(bm, M_WOOD, px, (ly0 + ly1) / 2, Z0 + 2.1, 0.18, ly1 - ly0 + 0.3, 0.2)       # tie beams
    for py in (ly0, ly1):
        _add_box(bm, M_WOOD, (lx0 + lx1) / 2, py, Z0 + 2.25, lx1 - lx0 + 0.3, 0.18, 0.18)     # wall plates
    _add_box(bm, M_WOOD, (lx0 + lx1) / 2, (ly0 + ly1) / 2, Z0 + 2.43, 0.16, 0.16, 1.0)       # king post
    _add_gable_prism(bm, M_SLATE, (lx0 + lx1) / 2, (ly0 + ly1) / 2, Z0 + 2.38, lx1 - lx0 + 0.8, ly1 - ly0 + 0.9,
                     1.25, axis="X")
    _add_box(bm, M_WOOD, (lx0 + lx1) / 2, (ly0 + ly1) / 2, Z0 + 3.6, lx1 - lx0 + 0.85, 0.14, 0.1)   # ridge board
    # The gates, standing open into the churchyard (hinged on the piers).
    gw = (GATE_X1 - GATE_X0) / 2 - 0.05
    a70 = math.radians(70.0)
    for hinge, sgn in ((GATE_X0 + 0.02, 1.0), (GATE_X1 - 0.02, -1.0)):
        cx = hinge + sgn * math.cos(a70) * gw / 2
        cy = hy - 0.3 - math.sin(a70) * gw / 2
        _add_box(bm, M_WOOD, cx, cy, Z0 + 0.08, gw, 0.06, 1.0, rot_z=-sgn * a70)
    # Two clipped yews (front-left corner and back-right).
    _add_yew(bm, M_YEW, M_WOOD, -8.7, 6.9, Z0, 0.95)
    _add_yew(bm, M_YEW, M_WOOD, 8.4, -7.0, Z0, 1.05)


if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = os.path.abspath(argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "village_church"))
    build_church(out, house="--house" in argv)
