"""Veloscape HD-2D rural British farmstead generator (Blender 4.5).

Builds an authentic British stone & slate farmyard:
  - Traditional weathered coursed-stone barn with dark Welsh slate roof,
    timber cart doors, and an open-fronted stone/timber tractor lean-to
  - British stone farmhouse with dark slate roof, twin stone chimneys &
    terracotta pots, white-framed cottage windows, and pitched stone porch
  - Low drystone courtyard wall with timber farm gate posts and straw bales

Run:
    veloscape\\tools\\blender\\blender.exe --background --factory-startup --python veloscape\\tools\\blender\\farmstead.py -- --out veloscape\\assets\\models\\farmstead
"""
import os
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


def _stone_tex(base_rgb, seed=11, rows=12, cols=8):
    def _fn(w=64, h=64):
        rng = np.random.default_rng(seed)
        base = np.array(base_rgb, dtype=np.float32)
        arr = np.zeros((h, w, 3), dtype=np.float32)
        rh = max(1, h // rows)
        cw = max(1, w // cols)
        for r in range(rows):
            y0, y1 = r * rh, min(h, (r + 1) * rh)
            off = (cw // 2) if (r % 2 == 1) else 0
            for c in range(-1, cols + 1):
                x0 = max(0, c * cw + off)
                x1 = min(w, (c + 1) * cw + off)
                if x1 <= x0:
                    continue
                tint = rng.uniform(0.80, 1.16)
                warm = np.array([rng.uniform(-0.025, 0.025), rng.uniform(-0.02, 0.02), rng.uniform(-0.03, 0.01)], dtype=np.float32)
                arr[y0:y1, x0:x1] = base * tint + warm
                # Dark mortar lines
                arr[y0:y0 + 1, x0:x1] *= 0.62
                arr[y0:y1, x0:x0 + 1] *= 0.68
        return arr + rng.uniform(-0.015, 0.015, size=(h, w, 3))
    return _fn


def _slate_tex(base_rgb=(0.24, 0.26, 0.30), seed=22):
    def _fn(w=64, h=64):
        rng = np.random.default_rng(seed)
        base = np.array(base_rgb, dtype=np.float32)
        arr = np.zeros((h, w, 3), dtype=np.float32)
        for r in range(16):
            y0, y1 = r * 4, (r + 1) * 4
            off = 4 if (r % 2 == 1) else 0
            for c in range(-1, 9):
                x0 = max(0, c * 8 + off)
                x1 = min(w, (c + 1) * 8 + off)
                if x1 <= x0:
                    continue
                arr[y0:y1, x0:x1] = base * rng.uniform(0.82, 1.18)
                arr[y0:y0 + 1, x0:x1] *= 0.68
        return arr
    return _fn


def _timber_tex(base_rgb=(0.30, 0.21, 0.14), seed=33):
    def _fn(w=64, h=64):
        rng = np.random.default_rng(seed)
        base = np.array(base_rgb, dtype=np.float32)
        arr = np.zeros((h, w, 3), dtype=np.float32)
        for p in range(8):
            x0, x1 = p * 8, (p + 1) * 8
            arr[:, x0:x1] = base * rng.uniform(0.82, 1.15)
            arr[:, x0:x0 + 1] *= 0.60
        return arr
    return _fn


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


def _add_box(bm, mat_idx, cx, cy, z0, sx, sy, sz):
    m = Matrix.Translation((cx, cy, z0 + sz * 0.5))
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


def _add_gable(bm, mat_idx, cx, cy, z0, lx, wy, rh):
    hx, hy = lx * 0.5, wy * 0.5
    pts = [
        Vector((cx - hx, cy - hy, z0)),
        Vector((cx + hx, cy - hy, z0)),
        Vector((cx + hx, cy + hy, z0)),
        Vector((cx - hx, cy + hy, z0)),
        Vector((cx - hx, cy, z0 + rh)),
        Vector((cx + hx, cy, z0 + rh)),
    ]
    vs = [bm.verts.new(p) for p in pts]
    for fv in [(vs[0], vs[1], vs[5], vs[4]), (vs[2], vs[3], vs[4], vs[5]),
               (vs[3], vs[0], vs[4]), (vs[1], vs[2], vs[5]), (vs[3], vs[2], vs[1], vs[0])]:
        f = bm.faces.new(fv)
        f.material_index = mat_idx


def _add_lean_to_roof(bm, mat_idx, cx, cy, z_front, z_back, lx, wy):
    """Sloping monopitch roof from z_back at cy - wy/2 down to z_front at cy + wy/2."""
    hx, hy = lx * 0.5, wy * 0.5
    t = 0.22
    pts = [
        Vector((cx - hx, cy + hy, z_front)),
        Vector((cx + hx, cy + hy, z_front)),
        Vector((cx + hx, cy - hy, z_back)),
        Vector((cx - hx, cy - hy, z_back)),
        Vector((cx - hx, cy + hy, z_front + t)),
        Vector((cx + hx, cy + hy, z_front + t)),
        Vector((cx + hx, cy - hy, z_back + t)),
        Vector((cx - hx, cy - hy, z_back + t)),
    ]
    vs = [bm.verts.new(p) for p in pts]
    for fv in [(vs[4], vs[5], vs[6], vs[7]), (vs[3], vs[2], vs[1], vs[0]),
               (vs[0], vs[1], vs[5], vs[4]), (vs[2], vs[3], vs[7], vs[6]),
               (vs[3], vs[0], vs[4], vs[7]), (vs[1], vs[2], vs[6], vs[5])]:
        f = bm.faces.new(fv)
        f.material_index = mat_idx


def build_farmstead(out_dir):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    barn_stone_img = _make_tex("BarnStone", 64, 64, _stone_tex((0.55, 0.52, 0.45), 11))
    house_stone_img = _make_tex("HouseStone", 64, 64, _stone_tex((0.63, 0.59, 0.51), 17))
    slate_img = _make_tex("WelshSlate", 64, 64, _slate_tex((0.23, 0.25, 0.29), 22))
    timber_img = _make_tex("BarnTimber", 64, 64, _timber_tex((0.29, 0.20, 0.13), 33))

    mat_bstone = _make_mat("BarnStoneMat", barn_stone_img, rough=0.92)
    mat_hstone = _make_mat("HouseStoneMat", house_stone_img, rough=0.90)
    mat_slate = _make_mat("SlateRoofMat", slate_img, rough=0.78)
    mat_timber = _make_mat("TimberMat", timber_img, rough=0.88)
    mat_dark = _make_mat("DarkMat", color=(0.11, 0.12, 0.13), rough=0.85)
    mat_frame = _make_mat("WindowFrameMat", color=(0.86, 0.85, 0.80), rough=0.82)
    mat_pot = _make_mat("ChimneyPotMat", color=(0.56, 0.28, 0.18), rough=0.86)
    mat_straw = _make_mat("StrawMat", color=(0.78, 0.65, 0.30), rough=0.95)
    mats = [mat_bstone, mat_hstone, mat_slate, mat_timber, mat_dark, mat_frame, mat_pot, mat_straw]
    M_BSTONE, M_HSTONE, M_SLATE, M_TIMBER, M_DARK, M_FRAME, M_POT, M_STRAW = range(8)

    bm = bmesh.new()

    # 1. Traditional British Stone Barn (cx = -4.0, cy = -0.5, 11.4 x 6.8 x 4.2 m)
    _add_box(bm, M_BSTONE, -4.0, -0.5, -0.5, 11.4, 6.8, 4.7)
    _add_gable(bm, M_BSTONE, -4.0, -0.5, 4.2, 11.4, 6.8, 2.7)
    _add_gable(bm, M_SLATE, -4.0, -0.5, 4.12, 12.0, 7.5, 2.85)
    # Stone ridge coping
    _add_box(bm, M_BSTONE, -4.0, -0.5, 6.92, 12.0, 0.30, 0.16)
    # Timber double cart doors & dark doorway on front (+Y)
    _add_box(bm, M_DARK, -4.2, 2.92, 0.0, 3.2, 0.14, 3.2)
    _add_box(bm, M_TIMBER, -5.0, 2.98, 0.0, 1.45, 0.12, 3.15)
    _add_box(bm, M_TIMBER, -3.4, 2.98, 0.0, 1.45, 0.12, 3.15)
    # Small stone-framed hayloft door & ventilation slits
    _add_box(bm, M_TIMBER, -0.2, 2.94, 2.1, 1.2, 0.12, 1.4)
    for vx in (-7.8, -6.9, -1.6, 0.9):
        _add_box(bm, M_DARK, vx, 2.92, 2.2, 0.22, 0.12, 0.95)

    # 2. Open-fronted Stone & Timber Lean-To / Tractor Shed (attached right of barn, cx = 3.8, cy = -1.2)
    _add_box(bm, M_BSTONE, 3.8, -3.6, -0.5, 4.6, 0.45, 4.0)  # back wall
    _add_box(bm, M_BSTONE, 6.0, -1.4, -0.5, 0.45, 4.8, 3.4)  # side gable wall
    for px in (2.2, 4.1, 5.9):
        _add_box(bm, M_TIMBER, px, 0.85, -0.2, 0.26, 0.26, 2.95)
    _add_lean_to_roof(bm, M_SLATE, 3.85, -1.35, 2.65, 3.65, 5.0, 5.2)

    # 3. British Stone Farmhouse (cx = 9.4, cy = 1.2, 8.2 x 5.8 x 4.6 m)
    _add_box(bm, M_HSTONE, 9.4, 1.2, -0.5, 8.2, 5.8, 5.1)
    _add_gable(bm, M_HSTONE, 9.4, 1.2, 4.6, 8.2, 5.8, 2.5)
    _add_gable(bm, M_SLATE, 9.4, 1.2, 4.52, 8.7, 6.4, 2.65)
    # Twin stone gable chimneys with terracotta pots
    for chx in (5.8, 13.0):
        _add_box(bm, M_HSTONE, chx, 1.2, 5.4, 0.90, 0.90, 2.4)
        _add_box(bm, M_POT, chx - 0.18, 1.2, 7.8, 0.22, 0.22, 0.48)
        _add_box(bm, M_POT, chx + 0.18, 1.2, 7.8, 0.22, 0.22, 0.48)
    # Small stone front porch + dark timber door (+Y)
    _add_box(bm, M_HSTONE, 9.4, 4.55, -0.3, 1.9, 1.1, 2.5)
    _add_gable(bm, M_SLATE, 9.4, 4.55, 2.2, 2.1, 1.3, 0.7)
    _add_box(bm, M_TIMBER, 9.4, 5.12, 0.0, 0.95, 0.12, 1.95)
    # White-framed cottage sash windows (+Y)
    for wx in (7.0, 11.8):
        for wz, wh in ((1.05, 1.2), (2.85, 1.05)):
            _add_box(bm, M_FRAME, wx, 4.12, wz, 1.22, 0.10, wh)
            _add_box(bm, M_DARK, wx, 4.16, wz + 0.08, 1.02, 0.10, wh - 0.16)
    _add_box(bm, M_FRAME, 9.4, 4.12, 2.85, 1.15, 0.10, 1.05)
    _add_box(bm, M_DARK, 9.4, 4.16, 2.93, 0.95, 0.10, 0.89)

    # 4. Low Drystone Courtyard Wall + Timber Gate Posts + Yard Straw Bales
    _add_box(bm, M_BSTONE, -9.6, 3.0, -0.3, 0.55, 7.2, 1.45)  # left yard wall
    _add_box(bm, M_BSTONE, -6.4, 6.4, -0.3, 6.6, 0.55, 1.45)  # front-left wall
    _add_box(bm, M_BSTONE, 7.4, 6.4, -0.3, 12.2, 0.55, 1.45)  # front-right wall
    _add_box(bm, M_TIMBER, -2.9, 6.4, -0.2, 0.28, 0.28, 1.6)  # gate post L
    _add_box(bm, M_TIMBER, 1.1, 6.4, -0.2, 0.28, 0.28, 1.6)   # gate post R
    # Neat straw bale stack tucked inside the stone yard
    for bx in (2.5, 3.8):
        _add_box(bm, M_STRAW, bx, 2.2, 0.0, 1.15, 1.65, 0.95)
    _add_box(bm, M_STRAW, 3.15, 2.2, 0.95, 1.15, 1.65, 0.90)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    uvl = bm.loops.layers.uv.verify()
    _box_uv(bm, uvl, scale=0.35)

    mesh = bpy.data.meshes.new("Farmstead")
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new("Farmstead", mesh)
    for m in mats:
        obj.data.materials.append(m)
    bpy.context.collection.objects.link(obj)

    os.makedirs(out_dir, exist_ok=True)
    glb_path = os.path.join(out_dir, "farmstead.glb")
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(filepath=glb_path, use_selection=True, export_format="GLB", export_materials="EXPORT")
    print("FARMSTEAD_OK: -> %s (%d tris)" % (glb_path, sum(len(p.vertices) - 2 for p in obj.data.polygons)))


if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = os.path.abspath(argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "farmstead"))
    build_farmstead(out)
