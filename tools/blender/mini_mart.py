"""Veloscape mini mart: a small UK convenience store with its car park in front (owner, 15 Nov 2026:
"add a model to add mini mart in sub urban areas, with a car park in front", from a photo of a village
store: stone end piers, a dark board fascia with the name, a full-width glass front with an ATM).

Run (after tools/make_minimart_texture.py, which writes the atlas and minimart_layout.json):
    tools\\blender\\blender.exe --background --factory-startup --python tools\\blender\\mini_mart.py -- --out <folder> --atlas-dir <folder with atlas_<look>.png>

Writes <out>/mm_minimart_<look>/mm_minimart_<look>.glb, the atlas as mm_minimart_<look>.png, lod/far.glb
and house.json (kind "shop": the builder's houses.py places it like a house model). Copy the folders
to assets/models/house_shop/.

Model frame (glTF / game): real metres, x across (centred), y up, the front edge (the road side of the
car park) on z = 0 and everything behind it in -z. In Blender: +Y is away from the road.
  car park   y 0 - 10.4: tarmac, five bays nose-in to the shop, kerbs at the sides, bollards along the
             front with the entrance in the middle, two parked hatchbacks
  paving     y 10.4 - 11.4, 10 cm up: concrete flags in front of the shop, A-boards, trolleys, a bin
  shop       y 11.2 - 21.2, 4.6 m: masonry end piers, fascia sign between them, the glazed shop front
             recessed 0.4 m under it, masonry side and back walls, flat roof, a sign plate on a pier
"""
import json
import math
import os
import sys

import bpy
import bmesh

HERE = os.path.dirname(os.path.abspath(__file__))
LAY = json.load(open(os.path.join(HERE, "minimart_layout.json")))
S = float(LAY["size"])
R = LAY["regions"]

W = 17.0           # whole width (m)
HW = W / 2
CP = 10.4          # car park depth
PAVE1 = 11.4       # end of the paving strip
FRONT = 11.6       # shop front plane (recessed behind the piers)
PIER_Y = 11.2      # front of the piers / fascia
BACK = 21.2
H = 4.5            # wall top
FASCIA_Z = 3.05


def uv_of(region, a, b):
    """Texture coordinate for a point a (0 left .. 1 right), b (0 top .. 1 bottom) in a region."""
    x0, y0, x1, y1 = R[region]
    return ((x0 + a * (x1 - x0)) / S, 1.0 - (y0 + b * (y1 - y0)) / S)


class Mesh:
    def __init__(self):
        self.bm = bmesh.new()
        self.uv = self.bm.loops.layers.uv.new("UVMap")

    def quad(self, p0, p1, p2, p3, region, a0=0.0, b0=0.0, a1=1.0, b1=1.0):
        """p0 bottom-left, p1 bottom-right, p2 top-right, p3 top-left, seen from the front (outside):
        counter-clockwise, so the normal faces the viewer. The region's (a0, b0)-(a1, b1) part is mapped
        on (b grows downwards in the image)."""
        vs = [self.bm.verts.new(p) for p in (p0, p1, p2, p3)]
        f = self.bm.faces.new(vs)
        for loop, uv in zip(f.loops, [uv_of(region, a0, b1), uv_of(region, a1, b1), uv_of(region, a1, b0),
                                      uv_of(region, a0, b0)]):
            loop[self.uv].uv = uv
        return f

    def tiled(self, origin, ua, va, w, h, region, tw, th):
        """A rectangle (origin = bottom-left seen from outside; ua along it, va up it, unit vectors)
        covered by repeats of the region, tw x th metres each (cut at the far edges)."""
        nu = max(1, math.ceil(w / tw - 1e-6))
        nv = max(1, math.ceil(h / th - 1e-6))
        for i in range(nu):
            for j in range(nv):
                u0, u1 = i * tw, min(w, (i + 1) * tw)
                v0, v1 = j * th, min(h, (j + 1) * th)
                P = lambda u, v: tuple(origin[k] + ua[k] * u + va[k] * v for k in range(3))
                self.quad(P(u0, v0), P(u1, v0), P(u1, v1), P(u0, v1), region,
                          0.0, 1.0 - (v1 - v0) / th, (u1 - u0) / tw, 1.0)

    def box(self, x0, x1, y0, y1, z0, z1, region, tile=None, skip=()):
        """An axis-aligned box. tile = (tw, th) to repeat the region over each face, else each face
        takes the whole region. skip: faces to leave out ('bottom', 'top', 'front' (-y), 'back',
        'left' (-x), 'right')."""
        faces = {
            "front": ((x0, y0, z0), (1, 0, 0), (0, 0, 1), x1 - x0, z1 - z0),
            "back": ((x1, y1, z0), (-1, 0, 0), (0, 0, 1), x1 - x0, z1 - z0),
            "left": ((x0, y1, z0), (0, -1, 0), (0, 0, 1), y1 - y0, z1 - z0),
            "right": ((x1, y0, z0), (0, 1, 0), (0, 0, 1), y1 - y0, z1 - z0),
            "top": ((x0, y0, z1), (1, 0, 0), (0, 1, 0), x1 - x0, y1 - y0),
            "bottom": ((x0, y1, z0), (1, 0, 0), (0, -1, 0), x1 - x0, y1 - y0),
        }
        for name, (o, ua, va, w, h) in faces.items():
            if name in skip:
                continue
            if tile:
                self.tiled(o, ua, va, w, h, region, tile[0], tile[1])
            else:
                P = lambda u, v: tuple(o[k] + ua[k] * u + va[k] * v for k in range(3))
                self.quad(P(0, 0), P(w, 0), P(w, h), P(0, h), region, 0.15, 0.15, 0.85, 0.85)

    def prism(self, cx, cy, z0, z1, r, sides, region, axis="z"):
        """An n-sided prism (bollards, wheels). axis 'z' upright, 'x' lying across (wheels)."""
        ring = []
        for k in range(sides):
            a = 2 * math.pi * k / sides
            ring.append((math.cos(a) * r, math.sin(a) * r))

        def P(c, t):
            if axis == "z":
                return (cx + c[0], cy + c[1], t)
            return (t, cy + c[0], z0 + c[1])          # axis x: z0 holds the wheel centre height
        lo, hi = (z0, z1) if axis == "z" else (cx - z1, cx + z1)
        for k in range(sides):
            a, b = ring[k], ring[(k + 1) % sides]
            self.quad(P(a, lo), P(b, lo), P(b, hi), P(a, hi), region, 0.2, 0.2, 0.8, 0.8)     # outward either way
        # caps: counter-clockwise seen from outside (for axis x the ring runs clockwise seen from +x)
        top = [self.bm.verts.new(P(c, hi)) for c in (ring if axis == "z" else list(reversed(ring)))]
        bot = [self.bm.verts.new(P(c, lo)) for c in (list(reversed(ring)) if axis == "z" else ring)]
        for vs in (top, bot):
            f = self.bm.faces.new(vs)
            for loop in f.loops:
                loop[self.uv].uv = uv_of(region, 0.5, 0.5)


def car(m, cx, cy, body, detail=True):
    """A boxy hatchback, nose towards +y (the shop): 4.0 x 1.75 m."""
    L, Wd = 4.0, 1.75
    y0, y1 = cy - L / 2, cy + L / 2
    m.box(cx - Wd / 2, cx + Wd / 2, y0, y1, 0.32, 0.92, body, skip=("bottom",))
    if not detail:
        m.box(cx - Wd / 2 + 0.1, cx + Wd / 2 - 0.1, y0 + 0.5, y1 - 0.9, 0.92, 1.42, "car_glass", skip=("bottom",))
        return
    # cabin: glass sides, sloping screen at the front, upright tailgate, roof in the body colour
    a, b = cx - Wd / 2 + 0.08, cx + Wd / 2 - 0.08
    c, d = cx - Wd / 2 + 0.2, cx + Wd / 2 - 0.2
    yb, yf = y0 + 0.35, y1 - 1.05            # cabin base (rear, front)
    ytb, ytf = y0 + 0.5, y1 - 1.75           # roof (rear, front)
    zl, zh = 0.92, 1.45
    m.quad((b, yf, zl), (a, yf, zl), (c, ytf, zh), (d, ytf, zh), "car_glass")           # windscreen (faces +y)
    m.quad((a, yb, zl), (b, yb, zl), (d, ytb, zh), (c, ytb, zh), "car_glass")           # rear window (-y)
    m.quad((a, yf, zl), (a, yb, zl), (c, ytb, zh), (c, ytf, zh), "car_glass")           # left side (-x)
    m.quad((b, yb, zl), (b, yf, zl), (d, ytf, zh), (d, ytb, zh), "car_glass")           # right side (+x)
    m.quad((c, ytb, zh), (d, ytb, zh), (d, ytf, zh), (c, ytf, zh), body)                # roof
    for wx in (cx - Wd / 2 + 0.05, cx + Wd / 2 - 0.05):
        for wy in (y0 + 0.75, y1 - 0.75):
            # wheel: an 8-sided disc lying across the car
            m.prism(wx, wy, 0.31, 0.11, 0.31, 8, "tyre", axis="x")
    for lx in (cx - Wd / 2 + 0.15, cx + Wd / 2 - 0.45):
        m.quad((lx + 0.3, y1 + 0.002, 0.68), (lx, y1 + 0.002, 0.68), (lx, y1 + 0.002, 0.82), (lx + 0.3, y1 + 0.002, 0.82), "car_light")
        m.quad((lx, y0 - 0.002, 0.7), (lx + 0.3, y0 - 0.002, 0.7), (lx + 0.3, y0 - 0.002, 0.84), (lx, y0 - 0.002, 0.84), "car_red")


def trolley(m, cx, cy):
    m.box(cx - 0.27, cx + 0.27, cy - 0.45, cy + 0.45, 0.45, 0.92, "metal")
    m.box(cx - 0.3, cx + 0.3, cy + 0.45, cy + 0.5, 0.95, 1.0, "dark")           # handle
    for dx in (-0.22, 0.22):
        for dy in (-0.38, 0.38):
            m.box(cx + dx - 0.02, cx + dx + 0.02, cy + dy - 0.02, cy + dy + 0.02, 0.12, 0.45, "metal")


def aboard(m, cx, cy):
    """A-frame pavement sign, its faces towards -y and +y."""
    w, h, lean = 0.6, 1.0, 0.18
    for s in (-1, 1):
        y_foot = cy + s * lean
        if s < 0:
            m.quad((cx - w / 2, y_foot, 0.1), (cx + w / 2, y_foot, 0.1), (cx + w / 2, cy, 0.1 + h), (cx - w / 2, cy, 0.1 + h), "aboard")
        else:
            m.quad((cx + w / 2, y_foot, 0.1), (cx - w / 2, y_foot, 0.1), (cx - w / 2, cy, 0.1 + h), (cx + w / 2, cy, 0.1 + h), "aboard")


def build(look, detail=True):
    m = Mesh()
    masonry = "stone"
    # car park: tarmac, a skirt down into the ground round it, kerbs at the sides
    # (the image's top is the shop end: b 0 at y = CP)
    f = m.quad((-HW, 0.0, 0.02), (HW, 0.0, 0.02), (HW, CP, 0.02), (-HW, CP, 0.02), "carpark", 0.0, 0.0, 1.0, 1.0)
    for loop, (a, b) in zip(f.loops, [(0.0, 1.0), (1.0, 1.0), (1.0, 0.0), (0.0, 0.0)]):
        loop[m.uv].uv = uv_of("carpark", a, b)
    for x0, x1 in ((-HW, -HW + 0.15), (HW - 0.15, HW)):
        m.box(x0, x1, 0.0, CP, -0.3, 0.14, "concrete", skip=("bottom",))
    # paving strip in front of the shop, 10 cm up, with its kerb face to the car park
    m.tiled((-HW, CP, 0.10), (1, 0, 0), (0, 1, 0), W, PAVE1 - CP, "paving", 4.0, 1.0)
    m.quad((-HW, CP, -0.3), (HW, CP, -0.3), (HW, CP, 0.10), (-HW, CP, 0.10), "concrete")
    # the shop: piers, fascia, recessed front, walls, roof
    tile = (1.6, 1.6)
    for x0, x1 in ((-HW, -HW + 0.9), (HW - 0.9, HW)):
        m.box(x0, x1, PIER_Y, FRONT, -0.3, H, masonry, tile=tile, skip=("bottom", "back"))
    m.quad((-HW + 0.9, PIER_Y, FASCIA_Z), (HW - 0.9, PIER_Y, FASCIA_Z), (HW - 0.9, PIER_Y, H), (-HW + 0.9, PIER_Y, H), "fascia")
    m.quad((-HW + 0.9, PIER_Y, FASCIA_Z), (-HW + 0.9, FRONT, FASCIA_Z), (HW - 0.9, FRONT, FASCIA_Z), (HW - 0.9, PIER_Y, FASCIA_Z), "dark")  # soffit (faces down)
    m.quad((-HW + 0.9, FRONT, 0.10), (HW - 0.9, FRONT, 0.10), (HW - 0.9, FRONT, FASCIA_Z), (-HW + 0.9, FRONT, FASCIA_Z), "front")
    m.box(-HW - 0.05, HW + 0.05, PIER_Y - 0.08, FRONT + 0.1, H, H + 0.12, "metal", skip=("bottom",))      # coping
    m.tiled((-HW, BACK, -0.3), (0, -1, 0), (0, 0, 1), BACK - FRONT, H + 0.3, masonry, *tile)           # left wall
    m.tiled((HW, FRONT, -0.3), (0, 1, 0), (0, 0, 1), BACK - FRONT, H + 0.3, masonry, *tile)            # right wall
    m.tiled((HW, BACK, -0.3), (-1, 0, 0), (0, 0, 1), W, H + 0.3, "back_wall", *tile)                  # back wall
    m.quad((-HW, FRONT, H), (HW, FRONT, H), (HW, BACK, H), (-HW, BACK, H), "roof")
    if detail:
        m.box(HW - 0.8, HW - 0.1, PIER_Y - 0.03, PIER_Y, 3.2, 3.9, "sign_plate", skip=("bottom", "back"))
        m.box(-HW + 0.2, -HW + 0.6, PIER_Y - 0.1, PIER_Y, 3.55, 3.85, "car_light", skip=("back",))     # alarm box
        # bollards along the front, the entrance in the middle
        for x in (-8.0, -6.5, -5.0, 5.0, 6.5, 8.0):
            m.prism(x, 0.35, 0.02, 0.95, 0.08, 8, "dark")
        aboard(m, -5.6, PAVE1 - 0.45)
        aboard(m, 1.2, PAVE1 - 0.45)
        for k in range(3):
            trolley(m, 6.0 + k * 0.62, PAVE1 - 0.6)
        m.box(-3.9, -3.5, PAVE1 - 0.55, PAVE1 - 0.15, 0.10, 1.0, "bin", skip=("bottom",))
    bay_y = CP - 4.8 * CP / 10.8 / 2 - 0.1
    car(m, -2.5, bay_y, "car_red", detail)
    car(m, 2.5, bay_y, "car_silver", detail)
    return m


def to_object(m, name):
    mesh = bpy.data.meshes.new(name)
    m.bm.normal_update()
    m.bm.to_mesh(mesh)
    m.bm.free()
    mat = bpy.data.materials.get("mini_mart") or bpy.data.materials.new("mini_mart")
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def export(obj, path):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    os.makedirs(os.path.dirname(path), exist_ok=True)
    kw = dict(filepath=path, export_format="GLB", use_selection=True, export_yup=True, export_texcoords=True,
              export_normals=True, export_materials="EXPORT", export_apply=True)
    try:
        bpy.ops.export_scene.gltf(**kw, export_vertex_color="NONE")
    except TypeError:
        bpy.ops.export_scene.gltf(**kw)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "mini_mart_out")
    atlas_dir = argv[argv.index("--atlas-dir") + 1] if "--atlas-dir" in argv else out
    looks = argv[argv.index("--looks") + 1].split(",") if "--looks" in argv else ["stone", "brick"]
    bpy.ops.wm.read_factory_settings(use_empty=True)
    summary = []
    for look in looks:
        name = "mm_minimart_" + look
        folder = os.path.join(out, name)
        near = to_object(build(look, True), name)
        far = to_object(build(look, False), name + "_far")
        export(near, os.path.join(folder, name + ".glb"))
        export(far, os.path.join(folder, "lod", "far.glb"))
        src = os.path.join(atlas_dir, "atlas_%s.png" % look)
        if os.path.exists(src):
            import shutil
            shutil.copyfile(src, os.path.join(folder, name + ".png"))
        tris = sum(len(p.vertices) - 2 for p in near.data.polygons)
        ftris = sum(len(p.vertices) - 2 for p in far.data.polygons)
        card = {"kind": "shop", "family": "minimart", "name": name, "width": round(W + 0.1, 2),
                "depth": round(BACK, 2), "height": round(H + 0.12, 2), "units": 1, "front": 0.0,
                "triangles": tris, "far_triangles": ftris, "source": "tools/blender/mini_mart.py"}
        with open(os.path.join(folder, "house.json"), "w", encoding="utf-8") as f:
            json.dump(card, f, indent=1)
        summary.append("%s: %d tris (far %d)" % (name, tris, ftris))
        bpy.data.objects.remove(near)
        bpy.data.objects.remove(far)
    print("MINI_MART done: " + "; ".join(summary))


main()
