"""Veloscape HD-2D farm props generator (Blender 4.5).

Builds:
  - 4 colour variants of a voxel/HD-2D stylized farm tractor:
      tractor_grey.glb, tractor_red.glb, tractor_green.glb, tractor_blue.glb
  - Round spiral-wound golden hay bale:
      hay_bale.glb

Run:
    veloscape\\tools\\blender\\blender.exe --background --factory-startup --python veloscape\\tools\\blender\\farm_props.py -- --out veloscape\\assets\\models
"""
import math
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


def _paint_tex(base_rgb, seed=11):
    def _fn(w=64, h=64):
        rng = np.random.default_rng(seed)
        base = np.array(base_rgb, dtype=np.float32)
        small = rng.uniform(0.90, 1.08, size=(16, 16, 1))
        grid = np.repeat(np.repeat(small, 4, axis=0), 4, axis=1)
        arr = base * grid + rng.uniform(-0.015, 0.015, size=(h, w, 3))
        return arr
    return _fn


def _straw_side_tex(w=64, h=64):
    rng = np.random.default_rng(505)
    base = np.array([0.82, 0.66, 0.28], dtype=np.float32)
    arr = np.zeros((h, w, 3), dtype=np.float32)
    for y in range(h):
        band = 0.88 + 0.18 * math.sin(y * 0.55)
        for x in range(w):
            arr[y, x] = base * band * rng.uniform(0.84, 1.16)
    return arr


def _straw_spiral_tex(w=64, h=64):
    rng = np.random.default_rng(606)
    base = np.array([0.80, 0.64, 0.26], dtype=np.float32)
    arr = np.zeros((h, w, 3), dtype=np.float32)
    cx, cy = w * 0.5, h * 0.5
    for y in range(h):
        for x in range(w):
            dx, dy = (x - cx) / cx, (y - cy) / cy
            r = math.hypot(dx, dy)
            ang = math.atan2(dy, dx)
            spiral = 0.82 + 0.24 * math.sin(r * 22.0 + ang * 1.0)
            arr[y, x] = base * spiral * rng.uniform(0.86, 1.14)
    return arr


def _make_mat(name, img=None, color=(0.5, 0.5, 0.5), rough=0.75, metal=0.1, alpha=1.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal
    bsdf.inputs["Alpha"].default_value = alpha
    if alpha < 0.99:
        mat.blend_method = "BLEND"
    if img is not None:
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = img
        tex.interpolation = "Closest"
        nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    else:
        bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    return mat


def _box_uv(bm, uvl, scale=0.45):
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


def _add_wheel(bm, tyre_idx, rim_idx, cx, cy, cz, radius, width, lugs=12):
    # Main cylinder along X axis (axle along X, forward along +Y)
    m = Matrix.Translation((cx, cy, cz)) @ Matrix.Rotation(math.pi * 0.5, 4, "Y")
    res = bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=lugs,
                                radius1=radius, radius2=radius, depth=width, matrix=m)
    vset = set(res["verts"])
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = tyre_idx
    # Tread lugs around circumference
    for i in range(lugs):
        ang = (2.0 * math.pi * i) / lugs
        ly = cy + math.cos(ang) * (radius + 0.02)
        lz = cz + math.sin(ang) * (radius + 0.02)
        ml = Matrix.Translation((cx, ly, lz)) @ Matrix.Rotation(-ang, 4, "X")
        res_l = bmesh.ops.create_cube(bm, size=1.0)
        for v in res_l["verts"]:
            v.co.x *= width * 0.88
            v.co.y *= 0.09
            v.co.z *= 0.14
            v.co = ml @ v.co
        lset = set(res_l["verts"])
        for f in bm.faces:
            if all(v in lset for v in f.verts):
                f.material_index = tyre_idx
    # Inner wheel hub/rim
    res_r = bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=10,
                                  radius1=radius * 0.50, radius2=radius * 0.50, depth=width + 0.04, matrix=m)
    rset = set(res_r["verts"])
    for f in bm.faces:
        if all(v in rset for v in f.verts):
            f.material_index = rim_idx


def build_tractor(out_dir, name, body_rgb, rim_rgb, seed=11):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    body_img = _make_tex("TractorBody_" + name, 64, 64, _paint_tex(body_rgb, seed))
    rim_img = _make_tex("TractorRim_" + name, 64, 64, _paint_tex(rim_rgb, seed + 5))

    mat_body = _make_mat("Body", body_img, rough=0.45, metal=0.25)
    mat_rim = _make_mat("Rim", rim_img, rough=0.50, metal=0.20)
    mat_tyre = _make_mat("Tyre", color=(0.11, 0.12, 0.13), rough=0.90, metal=0.0)
    mat_dark = _make_mat("Engine", color=(0.18, 0.19, 0.21), rough=0.72, metal=0.35)
    mat_glass = _make_mat("Glass", color=(0.56, 0.72, 0.80), rough=0.15, metal=0.10, alpha=0.68)
    mat_accent = _make_mat("Accent", color=(0.90, 0.45, 0.12), rough=0.45, metal=0.0)
    mat_light = _make_mat("Light", color=(0.96, 0.95, 0.88), rough=0.20, metal=0.0)

    mats = [mat_body, mat_rim, mat_tyre, mat_dark, mat_glass, mat_accent, mat_light]
    M_BODY, M_RIM, M_TYRE, M_DARK, M_GLASS, M_ACCENT, M_LIGHT = range(7)

    bm = bmesh.new()
    # Local Blender frame: +Y forward, Z up, X width
    # 1. Wheels: front (y = +1.35, r = 0.48), rear (y = -0.95, r = 0.78)
    _add_wheel(bm, M_TYRE, M_RIM, -0.82, 1.35, 0.48, 0.48, 0.34, lugs=12)
    _add_wheel(bm, M_TYRE, M_RIM, 0.82, 1.35, 0.48, 0.48, 0.34, lugs=12)
    _add_wheel(bm, M_TYRE, M_RIM, -0.88, -0.95, 0.78, 0.78, 0.52, lugs=14)
    _add_wheel(bm, M_TYRE, M_RIM, 0.88, -0.95, 0.78, 0.78, 0.52, lugs=14)

    # 2. Dark chassis, axles, and exposed engine block
    _add_box(bm, M_DARK, 0.0, 1.35, 0.42, 1.32, 0.22, 0.20)  # front axle
    _add_box(bm, M_DARK, 0.0, -0.95, 0.66, 1.44, 0.28, 0.26)  # rear axle
    _add_box(bm, M_DARK, 0.0, 0.35, 0.56, 0.76, 2.35, 0.68)  # engine & transmission chassis
    # Exhaust pipe on left side
    _add_box(bm, M_DARK, -0.46, 0.92, 1.38, 0.11, 0.11, 0.88)
    _add_box(bm, M_DARK, -0.48, 0.92, 2.24, 0.14, 0.11, 0.10)

    # 3. Bonnet / Hood
    _add_box(bm, M_BODY, 0.0, 0.88, 1.24, 0.92, 1.72, 0.52)
    _add_box(bm, M_BODY, 0.0, 0.88, 1.76, 0.78, 1.66, 0.10)  # chamfered top
    # Front radiator grille & headlights
    _add_box(bm, M_DARK, 0.0, 1.75, 1.18, 0.66, 0.08, 0.54)
    _add_box(bm, M_BODY, 0.0, 1.77, 1.18, 0.10, 0.08, 0.54)
    _add_box(bm, M_LIGHT, -0.34, 1.76, 1.02, 0.14, 0.08, 0.12)
    _add_box(bm, M_LIGHT, 0.34, 1.76, 1.02, 0.14, 0.08, 0.12)

    # 4. Rear wheel mudguards / fenders & steps
    for sx in (-1.0, 1.0):
        _add_box(bm, M_BODY, sx * 0.88, -0.95, 1.56, 0.54, 1.18, 0.12)
        _add_box(bm, M_BODY, sx * 0.88, -1.52, 1.18, 0.54, 0.12, 0.44)
        _add_box(bm, M_DARK, sx * 0.62, -0.18, 0.58, 0.24, 0.42, 0.08)  # step

    # 5. Glazed Cab & Roof
    _add_box(bm, M_BODY, 0.0, -0.78, 1.18, 1.16, 1.18, 0.32)  # cab lower tub
    _add_box(bm, M_ACCENT, -0.60, -0.40, 1.26, 0.06, 0.14, 0.08)  # amber marker
    _add_box(bm, M_ACCENT, 0.60, -0.40, 1.26, 0.06, 0.14, 0.08)
    # Cab pillars
    for sx in (-0.54, 0.54):
        for sy in (-0.22, -1.32):
            _add_box(bm, M_BODY, sx, sy, 1.50, 0.10, 0.10, 1.02)
    # Cab glass panels
    _add_box(bm, M_GLASS, 0.0, -0.22, 1.52, 0.98, 0.06, 0.96)   # windscreen
    _add_box(bm, M_GLASS, 0.0, -1.32, 1.52, 0.98, 0.06, 0.96)   # rear glass
    _add_box(bm, M_GLASS, -0.54, -0.77, 1.52, 0.06, 1.00, 0.96)  # left glass
    _add_box(bm, M_GLASS, 0.54, -0.77, 1.52, 0.06, 1.00, 0.96)   # right glass
    # Cab roof overhang & work lights
    _add_box(bm, M_BODY, 0.0, -0.78, 2.52, 1.32, 1.38, 0.14)
    _add_box(bm, M_LIGHT, -0.42, -0.08, 2.54, 0.18, 0.06, 0.09)
    _add_box(bm, M_LIGHT, 0.42, -0.08, 2.54, 0.18, 0.06, 0.09)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    uvl = bm.loops.layers.uv.verify()
    _box_uv(bm, uvl, scale=0.45)

    mesh = bpy.data.meshes.new("Tractor_" + name)
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new("Tractor_" + name, mesh)
    for m in mats:
        obj.data.materials.append(m)
    bpy.context.collection.objects.link(obj)

    tdir = os.path.join(out_dir, "tractor")
    os.makedirs(tdir, exist_ok=True)
    glb_path = os.path.join(tdir, f"tractor_{name}.glb")
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(filepath=glb_path, use_selection=True, export_format="GLB", export_materials="EXPORT")
    print("TRACTOR_OK: %s -> %s (%d tris)" % (name, glb_path, sum(len(p.vertices) - 2 for p in obj.data.polygons)))


def build_hay_bale(out_dir):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    side_img = _make_tex("StrawSide", 64, 64, _straw_side_tex)
    end_img = _make_tex("StrawSpiral", 64, 64, _straw_spiral_tex)
    mat_side = _make_mat("StrawSideMat", side_img, rough=0.95, metal=0.0)
    mat_end = _make_mat("StrawEndMat", end_img, rough=0.95, metal=0.0)

    bm = bmesh.new()
    radius = 0.72
    width = 1.25
    segs = 14
    m = Matrix.Translation((0.0, 0.0, radius)) @ Matrix.Rotation(math.pi * 0.5, 4, "Y")
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=segs,
                          radius1=radius, radius2=radius, depth=width, matrix=m)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    uvl = bm.loops.layers.uv.verify()
    for f in bm.faces:
        if abs(f.normal.x) > 0.7:
            f.material_index = 1
            for lp in f.loops:
                c = lp.vert.co
                lp[uvl].uv = ((c.y / (radius * 2.0)) + 0.5, ((c.z - radius) / (radius * 2.0)) + 0.5)
        else:
            f.material_index = 0
            for lp in f.loops:
                c = lp.vert.co
                ang = math.atan2(c.z - radius, c.y) / (2.0 * math.pi) + 0.5
                lp[uvl].uv = ((c.x / width) + 0.5, ang * 2.0)

    mesh = bpy.data.meshes.new("HayBale")
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new("HayBale", mesh)
    obj.data.materials.append(mat_side)
    obj.data.materials.append(mat_end)
    bpy.context.collection.objects.link(obj)

    hdir = os.path.join(out_dir, "hay_bale")
    os.makedirs(hdir, exist_ok=True)
    glb_path = os.path.join(hdir, "hay_bale.glb")
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(filepath=glb_path, use_selection=True, export_format="GLB", export_materials="EXPORT")
    print("HAY_BALE_OK: -> %s (%d tris)" % (glb_path, sum(len(p.vertices) - 2 for p in obj.data.polygons)))


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = os.path.abspath(argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "models"))
    variants = [
        ("grey", (0.74, 0.76, 0.78), (0.72, 0.74, 0.76), 11),
        ("red", (0.76, 0.14, 0.10), (0.82, 0.80, 0.74), 22),
        ("green", (0.17, 0.44, 0.19), (0.86, 0.72, 0.16), 33),
        ("blue", (0.14, 0.36, 0.68), (0.82, 0.82, 0.84), 44),
    ]
    for nm, b_col, r_col, sd in variants:
        build_tractor(out, nm, b_col, r_col, sd)
    build_hay_bale(out)


if __name__ == "__main__":
    main()
