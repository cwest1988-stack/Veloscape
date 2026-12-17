"""Veloscape livestock, stage 1: cow and sheep bodies (owner, 19 Nov 2026: "add more realistic cows and
sheep closer the road side").

    tools\\blender\\blender.exe --background --factory-startup --python tools\\blender\\livestock.py --
        --out assets\\models [--only cow_friesian_graze,...] [--preview <dir>]

Each animal is built from metaball elements (a smooth, organic body: barrel, shoulders, hips, neck, head,
muzzle, ears, legs with knees / hocks / fetlocks, hooves, udder, tail), turned into a mesh, simplified
to a few thousand triangles, smooth shaded and UV-unwrapped. It is written as
<out>/<slot>/<name>/<name>.glb (metres, standing on the ground, centred, head towards -Z in glTF)
plus paint_data.npz (each triangle's texture coordinates, 3D positions and normals, and the named
anatomy points) for stage 2, tools/make_livestock_textures.py, which paints <name>.png beside it.
The game puts the PNG on the model (models.gd _attach_texture).

Blender axes: the animal faces -Y, +X is its left, Z up, metres.
"""
import json
import math
import os
import sys

import bpy
import bmesh
import numpy as np
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    return argv[argv.index(name) + 1] if name in argv else default


OUT = arg("--out", "assets/models")
ONLY = set(filter(None, (arg("--only", "") or "").split(",")))
PREVIEW = arg("--preview")

# ------------------------------------------------------------------------------------------- shapes
# An element: ("ball", centre, radius) or ("ell", centre, radius, (sx, sy, sz)) - metaball radius; the
# surface sits inside the radius (threshold 0.6, stiffness 2): a lone ball shows at about 0.78 r.


def chain(a, b, r0, r1, n=None, step=0.5):
    """Balls from a to b with the radius tapering r0 -> r1 (a limb, neck or tail)."""
    a, b = Vector(a), Vector(b)
    L = (b - a).length
    n = n or max(2, int(L / (step * min(r0, r1))) + 1)
    return [("ball", a.lerp(b, k / (n - 1)), r0 + (r1 - r0) * k / (n - 1)) for k in range(n)]


def path(pts, radii, step=0.45):
    out = []
    for k in range(len(pts) - 1):
        out += chain(pts[k], pts[k + 1], radii[k], radii[k + 1], step=step)
    return out


def head_dir(neck_base, head_at):
    d = Vector(head_at) - Vector(neck_base)
    return d.normalized()


def cow(pose):
    """A Holstein-sized cow: 1.40 m at the withers, ~2.4 m nose to tail head, a deep wide barrel, a short
    thick neck carried low, a big box of a head with a broad muzzle, solid legs."""
    E = []
    lie = pose == "lie"
    dz = -0.60 if lie else 0.0
    # barrel: three overlapping ellipsoids (smooth, no sausage segments)
    E.append(("ell", (0, -0.42, 0.98 + dz), 0.50, (0.78, 0.95, 0.92)))      # chest
    E.append(("ell", (0, 0.02, 0.96 + dz), 0.56, (0.85, 0.95, 0.95)))       # belly
    E.append(("ell", (0, 0.48, 1.00 + dz), 0.48, (0.80, 0.95, 0.92)))       # rump
    # topline: withers, back, hips, tail head
    E += path([(0, -0.55, 1.30 + dz), (0, 0.0, 1.27 + dz), (0, 0.55, 1.30 + dz), (0, 0.82, 1.28 + dz)],
              [0.20, 0.22, 0.22, 0.16], step=0.3)
    for sx in (-1, 1):
        E.append(("ball", (0.19 * sx, 0.56, 1.24 + dz), 0.16))      # hip bones
        E.append(("ball", (0.11 * sx, 0.84, 1.20 + dz), 0.11))      # pin bones
        E.append(("ell", (0.18 * sx, -0.50, 1.05 + dz), 0.24, (0.7, 1.0, 1.1)))   # shoulders
    E.append(("ell", (0, -0.78, 0.86 + dz), 0.20, (0.8, 0.9, 1.1)))         # brisket
    # neck: short, deep, carried forward and a little down from the withers
    nb = Vector((0, -0.70, 1.12 + dz))
    if pose == "graze":
        hb = Vector((0, -1.04, 0.56))
        hd = Vector((0, -0.25, -0.97)).normalized()
    elif lie:
        hb = Vector((0, -1.00, 1.10 + dz))
        hd = Vector((0, -0.65, -0.76)).normalized()
    else:
        hb = Vector((0, -1.00, 1.16))
        hd = Vector((0, -0.52, -0.85)).normalized()
    E += path([nb, nb.lerp(hb, 0.55), hb], [0.33, 0.29, 0.23], step=0.3)
    E.append(("ell", nb.lerp(hb, 0.45) + Vector((0, 0, -0.16)), 0.20, (0.6, 1.0, 1.0)))   # dewlap under the neck
    # head: poll, broad forehead, long face, wide muzzle
    side = Vector((1, 0, 0))
    up = hd.cross(side).normalized()
    if up.z < 0:
        up = -up
    skull = hb + hd * 0.08
    E.append(("ell", skull, 0.24, (1.05, 0.95, 0.95)))
    E += chain(hb + hd * 0.12, hb + hd * 0.42, 0.21, 0.17, step=0.3)
    muzzle = hb + hd * 0.50
    E.append(("ell", muzzle - up * 0.02, 0.17, (1.15, 0.85, 0.85)))
    for sx in (-1, 1):
        E.append(("ell", skull + side * (0.27 * sx) - hd * 0.02, 0.13, (1.35, 0.4, 0.7)))   # ears
        E.append(("ball", skull + side * (0.09 * sx) + up * 0.10, 0.07))                     # poll
        E.append(("ball", hb + hd * 0.22 + side * (0.10 * sx) + up * 0.06, 0.06))           # eyes / brow
    # udder with its four teats attached
    if not lie:
        E.append(("ell", (0, 0.40, 0.72), 0.24, (1.0, 1.15, 0.85)))
        for sx in (-1, 1):
            for sy in (0.30, 0.50):
                E += chain((0.07 * sx, sy, 0.62), (0.07 * sx, sy, 0.50), 0.045, 0.035, n=4)
    # tail
    tend = (0.02, 1.00, (0.42 if not lie else 0.10))
    E += chain((0, 0.88, 1.24 + dz), (0, 0.97, 1.00 + dz), 0.07, 0.04, step=0.3)
    E += chain((0, 0.97, 1.00 + dz), tend, 0.04, 0.035, step=0.3)
    E.append(("ell", (0.02, 1.01, tend[2] - 0.05), 0.08, (0.8, 0.8, 1.6)))
    # legs: solid, with knees, hocks, fetlocks and cloven hooves
    for sx in (-1, 1):
        x = 0.20 * sx
        if lie:
            E += path([(x, -0.50, 0.40), (x * 1.05, -0.72, 0.17), (x * 0.8, -0.92, 0.10)], [0.18, 0.10, 0.08])
            E += path([(x * 1.35, 0.50, 0.45), (x * 1.6, 0.20, 0.16), (x * 1.5, -0.08, 0.10)], [0.24, 0.11, 0.08])
            continue
        E += path([(x, -0.48, 0.86), (x, -0.50, 0.62), (x, -0.51, 0.42), (x, -0.52, 0.17), (x, -0.55, 0.05)],
                  [0.21, 0.15, 0.115, 0.09, 0.09], step=0.3)
        E += path([(x * 1.05, 0.52, 0.98), (x, 0.66, 0.70), (x, 0.78, 0.48), (x, 0.70, 0.17), (x, 0.66, 0.05)],
                  [0.29, 0.19, 0.12, 0.09, 0.09], step=0.3)
    points = {"muzzle": list(muzzle), "skull": list(skull), "head_dir": list(hd), "neck_base": list(nb),
              "hoof_z": 0.11 if not lie else -1.0, "udder": [0, 0.40, 0.72], "tail_tip_z": tend[2],
              "brisket": [0, -0.78, 0.86 + dz], "body_z": 0.98 + dz, "lie": lie}
    return E, points


def sheep(pose):
    """A mule ewe: 0.75 m at the withers, ~1.15 m long, in a full fleece; a short neck lost in the wool,
    a blunt Roman-nosed face, slim legs."""
    E = []
    lie = pose == "lie"
    dz = -0.32 if lie else 0.0
    E.append(("ell", (0, -0.16, 0.60 + dz), 0.34, (0.82, 1.0, 0.95)))
    E.append(("ell", (0, 0.16, 0.60 + dz), 0.36, (0.86, 1.0, 0.95)))
    E.append(("ell", (0, 0.38, 0.58 + dz), 0.28, (0.80, 0.9, 0.92)))
    rng = np.random.default_rng(7 if pose != "lie" else 9)
    for k in range(0):         # (lumps in the fleece read as balls stuck on: the painted fleece does it)
        y = rng.uniform(-0.28, 0.38)
        a = rng.uniform(-0.2, math.pi + 0.2)
        E.append(("ball", (math.cos(a) * 0.22, y, 0.60 + dz + math.sin(a) * 0.19), rng.uniform(0.06, 0.085)))
    nb = Vector((0, -0.34, 0.68 + dz))
    if pose == "graze":
        hb = Vector((0, -0.50, 0.30))
        hd = Vector((0, -0.2, -0.98)).normalized()
    elif lie:
        hb = Vector((0, -0.50, 0.68 + dz))
        hd = Vector((0, -0.75, -0.66)).normalized()
    else:
        hb = Vector((0, -0.50, 0.82))
        hd = Vector((0, -0.62, -0.78)).normalized()
    E += path([nb, hb], [0.23, 0.15], step=0.3)                      # woolly neck
    side = Vector((1, 0, 0))
    up = hd.cross(side).normalized()
    if up.z < 0:
        up = -up
    skull = hb + hd * 0.05
    E.append(("ell", skull, 0.135, (0.95, 1.0, 1.0)))
    E += chain(hb + hd * 0.07, hb + hd * 0.17, 0.115, 0.095, step=0.3)
    muzzle = hb + hd * 0.20
    E.append(("ell", muzzle, 0.09, (1.05, 0.9, 0.9)))
    for sx in (-1, 1):
        E.append(("ell", skull + side * (0.15 * sx) - hd * 0.01, 0.085, (1.35, 0.35, 0.55)))
    E.append(("ball", (0, 0.46, 0.56 + dz), 0.10))
    for sx in (-1, 1):
        x = 0.12 * sx
        if lie:
            E += chain((x, -0.24, 0.18), (x * 1.2, -0.38, 0.06), 0.065, 0.04)
            E += chain((x * 1.3, 0.30, 0.20), (x * 1.6, 0.10, 0.06), 0.085, 0.04)
            continue
        E += path([(x, -0.22, 0.42), (x, -0.23, 0.22), (x, -0.24, 0.04)], [0.07, 0.04, 0.04], step=0.35)
        E += path([(x, 0.30, 0.44), (x, 0.36, 0.25), (x, 0.31, 0.04)], [0.09, 0.043, 0.04], step=0.35)
    points = {"muzzle": list(muzzle), "skull": list(skull), "head_dir": list(hd), "neck_base": list(nb),
              "wool_z": (0.36 if not lie else 0.12), "body_z": 0.60 + dz, "lie": lie,
              "head_start": list(nb.lerp(hb, 0.8))}
    return E, points


ANIMALS = {
    # name: (slot, builder, pose, coat, resolution m, triangles). Only standing poses: grazing and lying
    # ones were tried and read as tubes (the head runs into the neck), see docs.
    "cow_friesian": ("cow", cow, "stand", "friesian", 0.03, 6000),
    "cow_hereford": ("cow", cow, "stand", "hereford", 0.03, 6000),
    "cow_angus": ("cow", cow, "stand", "angus", 0.03, 6000),
    "sheep_mule": ("sheep", sheep, "stand", "mule", 0.018, 4000),
    "sheep_suffolk": ("sheep", sheep, "stand", "suffolk", 0.018, 4000),
}


def clear():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def build(name, spec):
    slot, fn, pose, coat, res, tris = spec
    elements, points = fn(pose)
    mb = bpy.data.metaballs.new(name)
    mb.resolution = res
    mb.render_resolution = res
    mb.threshold = 0.6
    ob = bpy.data.objects.new(name, mb)
    bpy.context.scene.collection.objects.link(ob)
    for e in elements:
        el = mb.elements.new(type="ELLIPSOID" if e[0] == "ell" else "BALL")
        el.co = Vector(e[1])
        el.radius = e[2]
        el.stiffness = 2.0
        if e[0] == "ell":
            el.size_x, el.size_y, el.size_z = e[3]       # multipliers of the radius
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)
    bpy.ops.object.convert(target="MESH")
    me_ob = bpy.context.view_layer.objects.active
    # simplify to the triangle budget
    n_tri = sum(len(p.vertices) - 2 for p in me_ob.data.polygons)
    if n_tri > tris:
        mod = me_ob.modifiers.new("dec", "DECIMATE")
        mod.ratio = tris / n_tri
        bpy.ops.object.modifier_apply(modifier="dec")
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.quads_convert_to_tris()
    bpy.ops.uv.smart_project(angle_limit=math.radians(60), island_margin=0.004, area_weight=0.0)
    bpy.ops.object.mode_set(mode="OBJECT")
    for p in me_ob.data.polygons:
        p.use_smooth = True
    # stand on the ground: lowest point to z = 0 (a lying animal's belly / a standing one's hooves)
    zmin = min(v.co.z for v in me_ob.data.vertices)
    for v in me_ob.data.vertices:
        v.co.z -= zmin
    points["lift"] = -zmin
    me = me_ob.data
    me.calc_loop_triangles() if hasattr(me, "calc_loop_triangles") else None
    uvl = me.uv_layers.active.data
    me.calc_loop_triangles()
    n = len(me.loop_triangles)
    t_uv = np.zeros((n, 3, 2), np.float32)
    t_pos = np.zeros((n, 3, 3), np.float32)
    t_nrm = np.zeros((n, 3, 3), np.float32)
    for i, lt in enumerate(me.loop_triangles):
        for k in range(3):
            li = lt.loops[k]
            vi = lt.vertices[k]
            t_uv[i, k] = uvl[li].uv
            t_pos[i, k] = me.vertices[vi].co
            t_nrm[i, k] = me.vertices[vi].normal
    folder = os.path.join(OUT, slot, name)
    os.makedirs(folder, exist_ok=True)
    points.update({"coat": coat, "pose": pose, "slot": slot, "triangles": n,
                   "size": [max(v.co[a] for v in me.vertices) - min(v.co[a] for v in me.vertices) for a in range(3)]})
    np.savez_compressed(os.path.join(folder, "paint_data.npz"), uv=t_uv, pos=t_pos, nrm=t_nrm,
                        meta=np.array(json.dumps(points)))
    mat = bpy.data.materials.new(name)
    me.materials.clear()
    me.materials.append(mat)
    bpy.ops.object.select_all(action="DESELECT")
    me_ob.select_set(True)
    kw = dict(filepath=os.path.join(folder, name + ".glb"), export_format="GLB", use_selection=True,
              export_yup=True, export_apply=True, export_texcoords=True, export_normals=True,
              export_materials="EXPORT", export_animations=False)
    try:
        bpy.ops.export_scene.gltf(**kw, export_vertex_color="NONE")
    except TypeError:
        bpy.ops.export_scene.gltf(**kw)
    with open(os.path.join(folder, "animal.json"), "w") as f:
        json.dump({"slot": slot, "coat": coat, "pose": pose, "breed": name.split("_")[1],
                   "size_m": points["size"], "triangles": n}, f, indent=1)
    print("LIVESTOCK %s: %d triangles, size %.2f x %.2f x %.2f m" % (name, n, *points["size"]))
    if PREVIEW:
        preview(me_ob, os.path.join(PREVIEW, name + ".png"))


def preview(ob, path):
    """A quick grey workbench render from the side and three quarters, to check the shape."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_WORKBENCH"
    sc.render.resolution_x, sc.render.resolution_y = 900, 600
    sc.display.shading.light = "STUDIO"
    sc.display.shading.color_type = "SINGLE"
    size = max(ob.dimensions)
    cam_d = bpy.data.cameras.new("cam")
    cam_d.type = "ORTHO"
    cam_d.ortho_scale = size * 1.25
    cam = bpy.data.objects.new("cam", cam_d)
    sc.collection.objects.link(cam)
    sc.camera = cam
    c = Vector((0, 0, ob.dimensions.z * 0.5))
    for k, (pos, tag) in enumerate((((size * 3, 0, 0), "side"), ((size * 2.2, -size * 2.2, size * 1.2), "q34"))):
        cam.location = c + Vector(pos)
        cam.rotation_euler = (c - cam.location).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = path.replace(".png", "_%s.png" % tag)
        bpy.ops.render.render(write_still=True)


def main():
    for name, spec in ANIMALS.items():
        if ONLY and name not in ONLY:
            continue
        clear()
        build(name, spec)


main()
