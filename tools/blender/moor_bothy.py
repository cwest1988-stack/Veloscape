"""Veloscape HD-2D moorland drystone bothy / shepherd's barn generator (Blender 4.5).

Builds a small weathered gritstone/limestone moorland barn with a mossy stone-slate
roof, recessed dark doorway, small ventilation slit, and a low drystone sheepfold
wing wall — matching the moorland reference image.

Run:
    veloscape\\tools\\blender\\blender.exe --background --factory-startup --python veloscape\\tools\\blender\\moor_bothy.py -- --out veloscape\\assets\\models\\moor_bothy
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


def _stone_tex(w=128, h=128):
    rng = np.random.default_rng(901)
    arr = np.zeros((h, w, 3), dtype=np.float32)
    base = np.array([0.46, 0.44, 0.38], dtype=np.float32)
    rows = 16
    rh = h // rows
    for r in range(rows):
        y0, y1 = r * rh, (r + 1) * rh
        cols = 8
        cw = w // cols
        off = (cw // 2) if (r % 2 == 1) else 0
        for c in range(-1, cols + 1):
            x0 = max(0, c * cw + off)
            x1 = min(w, (c + 1) * cw + off)
            if x1 <= x0:
                continue
            tone = rng.uniform(0.76, 1.18)
            moss_t = rng.random() < 0.14
            col = np.array([0.24, 0.31, 0.17], dtype=np.float32) if moss_t else base * tone
            arr[y0:y1, x0:x1] = col
            arr[y0:y0 + 1, x0:x1] *= 0.62
            if x0 > 0:
                arr[y0:y1, x0:x0 + 1] *= 0.68
    arr += rng.uniform(-0.025, 0.025, size=(h, w, 3))
    return arr


def _roof_tex(w=128, h=128):
    rng = np.random.default_rng(902)
    arr = np.zeros((h, w, 3), dtype=np.float32)
    base = np.array([0.34, 0.35, 0.33], dtype=np.float32)
    rows = 14
    rh = h // rows
    for r in range(rows):
        y0, y1 = r * rh, (r + 1) * rh
        cols = 9
        cw = w // cols
        off = (cw // 2) if (r % 2 == 1) else 0
        for c in range(-1, cols + 1):
            x0 = max(0, c * cw + off)
            x1 = min(w, (c + 1) * cw + off)
            if x1 <= x0:
                continue
            moss = rng.random() < 0.22
            col = np.array([0.26, 0.34, 0.18], dtype=np.float32) if moss else base * rng.uniform(0.78, 1.20)
            arr[y0:y1, x0:x1] = col
            arr[y0:y0 + 1, x0:x1] *= 0.60
    return arr


def _make_mat(name, img=None, color=(0.2, 0.18, 0.14), rough=0.94):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = rough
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


def build_bothy(out_dir):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    stone_img = _make_tex("BothyStone", 128, 128, _stone_tex)
    roof_img = _make_tex("BothyRoof", 128, 128, _roof_tex)
    mat_stone = _make_mat("Stone", stone_img, rough=0.94)
    mat_roof = _make_mat("Roof", roof_img, rough=0.88)
    mat_dark = _make_mat("Dark", color=(0.10, 0.08, 0.06), rough=0.95)
    mats = [mat_stone, mat_roof, mat_dark]

    bm = bmesh.new()
    # Main stone barn body (6.2 m x 4.4 m x 3.1 m, sunk 0.6 m foundation so it never floats on slopes)
    _add_box(bm, 0, 0.0, 0.0, -0.6, 6.2, 4.4, 3.7)
    _add_gable(bm, 0, 0.0, 0.0, 3.1, 6.2, 4.4, 1.75)
    _add_gable(bm, 1, 0.0, 0.0, 3.02, 6.55, 4.85, 1.92)
    # Stone ridge capping
    _add_box(bm, 0, 0.0, 0.0, 4.86, 6.50, 0.28, 0.16)
    # Recessed dark doorway (+Y front) & stone lintel + small slit window
    _add_box(bm, 2, -1.1, 2.18, 0.0, 1.05, 0.16, 2.05)
    _add_box(bm, 0, -1.1, 2.24, 2.04, 1.38, 0.18, 0.22)
    _add_box(bm, 2, 1.4, 2.18, 1.35, 0.55, 0.16, 0.72)
    _add_box(bm, 0, 1.4, 2.24, 1.25, 0.74, 0.18, 0.12)
    # Low drystone sheepfold wing walls extending left & right
    _add_box(bm, 0, -4.6, 1.6, -0.5, 3.2, 0.55, 1.55)
    _add_box(bm, 0, 4.4, 1.8, -0.5, 2.8, 0.55, 1.45)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    uvl = bm.loops.layers.uv.verify()
    _box_uv(bm, uvl, scale=0.45)

    mesh = bpy.data.meshes.new("MoorBothy")
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new("MoorBothy", mesh)
    for m in mats:
        obj.data.materials.append(m)
    bpy.context.collection.objects.link(obj)

    os.makedirs(out_dir, exist_ok=True)
    glb_path = os.path.join(out_dir, "moor_bothy.glb")
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(filepath=glb_path, use_selection=True, export_format="GLB", export_materials="EXPORT")
    print("MOOR_BOTHY_OK: -> %s (%d tris)" % (glb_path, sum(len(p.vertices) - 2 for p in obj.data.polygons)))


if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = os.path.abspath(argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "moor_bothy"))
    build_bothy(out)
