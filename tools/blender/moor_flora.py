"""Veloscape HD-2D moorland heather & moss cushion generator (Blender 4.5).

Builds lush pixel-textured 3D heather clumps (purple/mauve/pink bloom over
mossy stems) and olive-emerald moss cushions for ZONE_UPLAND moorland:
  - moor_heather/heather_a.glb, heather_b.glb
  - moor_moss/moss_a.glb, moss_b.glb

Run:
    veloscape\\tools\\blender\\blender.exe --background --factory-startup --python veloscape\\tools\\blender\\moor_flora.py -- --out veloscape\\assets\\models
"""
import math
import os
import random
import sys

import bpy
import bmesh
import numpy as np
from mathutils import Matrix


def _make_tex(name, w, h, fn):
    img = bpy.data.images.new(name, width=w, height=h, alpha=False)
    arr = fn(w, h)
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.clip(arr, 0.0, 1.0)
    img.pixels.foreach_set(rgba.ravel())
    img.pack()
    return img


def _heather_tex(seed=71):
    def _fn(w=64, h=64):
        rng = np.random.default_rng(seed)
        # Rich purple, mauve-pink, and deep plum heather bells with green-olive flecks
        palette = np.array([
            [0.61, 0.36, 0.56],  # heather mauve
            [0.72, 0.46, 0.66],  # dusty pink-violet
            [0.47, 0.26, 0.43],  # deep plum
            [0.54, 0.32, 0.50],  # mid purple
            [0.30, 0.38, 0.21],  # mossy stem fleck
        ], dtype=np.float32)
        weights = [0.30, 0.24, 0.18, 0.16, 0.12]
        idx = rng.choice(len(palette), size=(32, 32), p=weights)
        small = palette[idx] * rng.uniform(0.86, 1.14, size=(32, 32, 1))
        return np.repeat(np.repeat(small, 2, axis=0), 2, axis=1)
    return _fn


def _moss_tex(seed=82):
    def _fn(w=64, h=64):
        rng = np.random.default_rng(seed)
        palette = np.array([
            [0.31, 0.43, 0.19],  # olive moss
            [0.42, 0.53, 0.25],  # lush bright moss
            [0.23, 0.33, 0.15],  # deep emerald shadow
            [0.36, 0.47, 0.22],  # mid turf
        ], dtype=np.float32)
        weights = [0.34, 0.28, 0.20, 0.18]
        idx = rng.choice(len(palette), size=(32, 32), p=weights)
        small = palette[idx] * rng.uniform(0.85, 1.15, size=(32, 32, 1))
        return np.repeat(np.repeat(small, 2, axis=0), 2, axis=1)
    return _fn


def _make_mat(name, img=None, color=(0.3, 0.35, 0.2), rough=0.95):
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


def _box_uv(bm, uvl, scale=0.8):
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


def _add_cushion(bm, mat_idx, cx, cy, z0, rx, ry, rz, rot_z=0.0):
    m = Matrix.Translation((cx, cy, z0 + rz * 0.38)) @ Matrix.Rotation(rot_z, 4, "Z")
    res = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=1.0)
    verts = res["verts"]
    for v in verts:
        if v.co.z < -0.25:
            v.co.z = -0.25
        v.co.x *= rx
        v.co.y *= ry
        v.co.z *= rz
        v.co = m @ v.co
    vset = set(verts)
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_idx


def build_clump(out_sub, fname, mode, seed):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    rng = random.Random(seed)
    base_img = _make_tex("MossTex_" + fname, 64, 64, _moss_tex(seed))
    mat_moss = _make_mat("MossMat", base_img, rough=0.95)
    mats = [mat_moss]
    if mode in ("heather", "carpet"):
        ht_img = _make_tex("HeatherTex_" + fname, 64, 64, _heather_tex(seed + 10))
        mat_ht = _make_mat("HeatherMat", ht_img, rough=0.92)
        mats.append(mat_ht)

    bm = bmesh.new()
    if mode == "carpet":
        # Wide low-profile mixed moss & heather ground mat (~4.0 x 3.6 m)
        for _ in range(9):
            cx = rng.uniform(-1.35, 1.35)
            cy = rng.uniform(-1.20, 1.20)
            rx = rng.uniform(0.65, 1.05)
            ry = rng.uniform(0.60, 0.95)
            rz = rng.uniform(0.16, 0.28)
            _add_cushion(bm, 0, cx, cy, 0.0, rx, ry, rz, rng.uniform(0.0, math.pi))
        for _ in range(10):
            cx = rng.uniform(-1.25, 1.25)
            cy = rng.uniform(-1.10, 1.10)
            rx = rng.uniform(0.45, 0.80)
            ry = rng.uniform(0.42, 0.75)
            rz = rng.uniform(0.18, 0.34)
            _add_cushion(bm, 1, cx, cy, rng.uniform(0.04, 0.14), rx, ry, rz, rng.uniform(0.0, math.pi))
    else:
        is_heather = (mode == "heather")
        # Broad mossy base mounds (~2.6 x 2.2 m)
        n_base = 7 if is_heather else 9
        for _ in range(n_base):
            cx = rng.uniform(-0.85, 0.85)
            cy = rng.uniform(-0.75, 0.75)
            rx = rng.uniform(0.48, 0.82)
            ry = rng.uniform(0.44, 0.76)
            rz = rng.uniform(0.20, 0.36) if is_heather else rng.uniform(0.24, 0.44)
            _add_cushion(bm, 0, cx, cy, 0.0, rx, ry, rz, rng.uniform(0.0, math.pi))

        if is_heather:
            # Dense billowing heather bloom cushions on top
            for _ in range(11):
                cx = rng.uniform(-0.80, 0.80)
                cy = rng.uniform(-0.70, 0.70)
                rx = rng.uniform(0.36, 0.65)
                ry = rng.uniform(0.32, 0.60)
                rz = rng.uniform(0.24, 0.42)
                _add_cushion(bm, 1, cx, cy, rng.uniform(0.10, 0.26), rx, ry, rz, rng.uniform(0.0, math.pi))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    uvl = bm.loops.layers.uv.verify()
    _box_uv(bm, uvl, scale=0.85)

    mesh = bpy.data.meshes.new(fname)
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new(fname, mesh)
    for m in mats:
        obj.data.materials.append(m)
    bpy.context.collection.objects.link(obj)

    os.makedirs(out_sub, exist_ok=True)
    glb_path = os.path.join(out_sub, f"{fname}.glb")
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(filepath=glb_path, use_selection=True, export_format="GLB", export_materials="EXPORT")
    print("MOOR_OK: %s -> %s (%d tris)" % (fname, glb_path, sum(len(p.vertices) - 2 for p in obj.data.polygons)))


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = os.path.abspath(argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "models"))
    build_clump(os.path.join(out, "moor_heather"), "heather_a", "heather", 101)
    build_clump(os.path.join(out, "moor_heather"), "heather_b", "heather", 202)
    build_clump(os.path.join(out, "moor_heather"), "heather_carpet", "carpet", 505)
    build_clump(os.path.join(out, "moor_moss"), "moss_a", "moss", 303)
    build_clump(os.path.join(out, "moor_moss"), "moss_b", "moss", 404)


if __name__ == "__main__":
    main()
