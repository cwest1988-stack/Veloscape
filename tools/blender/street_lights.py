"""Veloscape street lights: British street-light columns built in Blender (owner, 15 Nov 2026:
"create new british style street lights"), exported as GLB models for the game's street_light slot.

Run (Blender's own Python, no window):
    tools\\blender\\blender.exe --background --factory-startup --python tools\\blender\\street_lights.py -- --out <folder> [--only name,name]

Writes <out>/<name>/<name>.glb, <name>.png (the shared colour palette), lod/far.glb and light.json
(real height in metres, which way the arm reaches, and the style the game picks streets by). Copy
the folders into assets/models/street_light/.

Models (real size, foot of the column on the origin, the arm reaching along +X = over the road):
  sl_led        6 m galvanised column, short curved outreach, slim flat LED lantern (today's
                residential street light)
  sl_concrete   1960s-70s concrete column, swan-neck bracket, canopy and milky bowl lantern
  sl_steel      8 m galvanised column, long upswept bracket, side-entry lantern (main roads)
  sl_heritage   4.5 m black "Victorian" column: stepped base, ladder bar, four-sided post-top
                lantern with a pyramid roof (village centres, conservation areas)

Every model is one mesh with one material; each part's texture coordinates point into one cell of
a small palette (8 x 4 cells of 64 px: galvanised steel, concrete, black paint, lens ...), so a
single 512 x 256 texture colours them all and a cell can be repainted to change every light.
"""
import json
import math
import os
import sys

import bpy
import bmesh

# ---------------------------------------------------------------------------------- palette cells
GALV, GALV_DARK, CONC, CONC_DIRT, DARK, BLACK, GOLD, LENS, BOWL, ALU, HGLASS, GLASS, SOX = range(13)
CELLS = {   # cell -> (sRGB colour, noise amount, speckle)
    GALV: ((150, 154, 152), 10, 0.0),
    GALV_DARK: ((104, 107, 106), 8, 0.0),
    CONC: ((168, 162, 150), 9, 0.12),
    CONC_DIRT: ((116, 110, 98), 10, 0.15),
    DARK: ((50, 52, 56), 4, 0.0),
    BLACK: ((20, 20, 22), 3, 0.0),
    GOLD: ((158, 124, 52), 6, 0.0),
    LENS: ((246, 242, 222), 2, 0.0),
    BOWL: ((228, 220, 196), 5, 0.0),
    ALU: ((178, 182, 184), 6, 0.0),
    HGLASS: ((236, 212, 150), 4, 0.0),
    GLASS: ((196, 204, 200), 4, 0.0),
    SOX: ((226, 146, 70), 5, 0.0),
}
GRID_X, GRID_Y, CELL_PX = 8, 4, 64


def cell_uv(part, a, b):
    """Texture coordinate inside a part's palette cell; a, b in 0..1 spread over its inner 70%."""
    cx, cy = part % GRID_X, part // GRID_X
    return ((cx + 0.15 + 0.7 * (a % 1.0)) / GRID_X, (cy + 0.15 + 0.7 * min(max(b, 0.0), 1.0)) / GRID_Y)


def write_palette(path):
    import random
    rnd = random.Random(1966)
    w, h = GRID_X * CELL_PX, GRID_Y * CELL_PX
    img = bpy.data.images.new("sl_palette", w, h, alpha=False)
    px = [0.0] * (w * h * 4)
    for part, (rgb, noise, speck) in CELLS.items():
        cx, cy = part % GRID_X, part // GRID_X
        for y in range(cy * CELL_PX, (cy + 1) * CELL_PX):      # Blender image rows run bottom-up, as v does
            for x in range(cx * CELL_PX, (cx + 1) * CELL_PX):
                n = rnd.uniform(-noise, noise)
                if speck and rnd.random() < speck:
                    n += rnd.choice((-1, 1)) * rnd.uniform(12, 26)
                o = (y * w + x) * 4
                for c in range(3):
                    px[o + c] = min(max((rgb[c] + n) / 255.0, 0.0), 1.0)
                px[o + 3] = 1.0
    # empty cells: mid grey
    for part in range(GRID_X * GRID_Y):
        if part in CELLS:
            continue
        cx, cy = part % GRID_X, part // GRID_X
        for y in range(cy * CELL_PX, (cy + 1) * CELL_PX):
            for x in range(cx * CELL_PX, (cx + 1) * CELL_PX):
                o = (y * w + x) * 4
                px[o:o + 4] = [0.5, 0.5, 0.5, 1.0]
    img.pixels = px
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)


# ------------------------------------------------------------------------------------- vectors
def add(a, b):
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def mul(a, k):
    return (a[0] * k, a[1] * k, a[2] * k)


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def norm(a):
    n = math.sqrt(dot(a, a))
    return (a[0] / n, a[1] / n, a[2] / n) if n > 1e-9 else (0.0, 0.0, 1.0)


def arc(centre, radius, a0, a1, steps, plane=("x", "z")):
    """Points on a circle in the x-z plane (the plane of the arm): angle 0 = +x, 90 = +z."""
    out = []
    for i in range(steps + 1):
        a = math.radians(a0 + (a1 - a0) * i / steps)
        out.append((centre[0] + radius * math.cos(a), centre[1], centre[2] + radius * math.sin(a)))
    return out


# ------------------------------------------------------------------------------------ builder
class Light:
    """Collects closed pieces in one bmesh. detail=False (far version): fewer sides, no small parts."""

    def __init__(self, detail=True):
        self.bm = bmesh.new()
        self.uv = self.bm.loops.layers.uv.new("UVMap")
        self.detail = detail

    def sides(self, n):
        return n if self.detail else max(4, n // 2)

    def _face(self, verts, uvs, smooth, faces):
        try:
            f = self.bm.faces.new(verts)
        except ValueError:
            return
        f.smooth = smooth
        for loop, uv in zip(f.loops, uvs):
            loop[self.uv].uv = uv
        faces.append(f)

    def _finish(self, faces):
        if faces:
            bmesh.ops.recalc_face_normals(self.bm, faces=faces)

    def sweep(self, origin, axis, ref, profile, sides, smooth=True, rot=0.0, sx=1.0, sy=1.0):
        """Surface of revolution about `axis` from `origin`. profile: [(t, r, part), ...] with t along
        the axis (metres) and r the radius; part colours the band from that ring to the next. A ring of
        r = 0 at either end closes it to a point, otherwise the end is capped. sx / sy stretch the
        cross-section along `ref` / axis x ref (flat lanterns), rot turns it (4 sides: a square)."""
        axis = norm(axis)
        ex = norm(sub(ref, mul(axis, dot(ref, axis))))
        ey = cross(axis, ex)
        rings = []
        faces = []
        L = max(profile[-1][0] - profile[0][0], 1e-6)
        for (t, r, part) in profile:
            c = add(origin, mul(axis, t))
            if r <= 1e-6:
                rings.append([self.bm.verts.new(c)])
                continue
            ring = []
            for k in range(sides):
                a = 2 * math.pi * k / sides + math.radians(rot)
                p = add(c, add(mul(ex, r * sx * math.cos(a)), mul(ey, r * sy * math.sin(a))))
                ring.append(self.bm.verts.new(p))
            rings.append(ring)
        for i in range(len(profile) - 1):
            ra, rb = rings[i], rings[i + 1]
            part = profile[i][2]
            ta, tb = (profile[i][0] - profile[0][0]) / L, (profile[i + 1][0] - profile[0][0]) / L
            for k in range(sides):
                k1 = (k + 1) % sides
                ua, ub = k / sides, (k + 1) / sides
                if len(ra) == 1 and len(rb) == 1:
                    continue
                if len(ra) == 1:
                    self._face([ra[0], rb[k], rb[k1]], [cell_uv(part, ua, ta), cell_uv(part, ua, tb), cell_uv(part, ub, tb)], smooth, faces)
                elif len(rb) == 1:
                    self._face([ra[k], rb[0], ra[k1]], [cell_uv(part, ua, ta), cell_uv(part, ua, tb), cell_uv(part, ub, ta)], smooth, faces)
                else:
                    self._face([ra[k], rb[k], rb[k1], ra[k1]],
                               [cell_uv(part, ua, ta), cell_uv(part, ua, tb), cell_uv(part, ub, tb), cell_uv(part, ub, ta)], smooth, faces)
        for idx, end_part in ((0, profile[0][2]), (len(rings) - 1, profile[-2][2] if len(profile) > 1 else profile[-1][2])):
            ring = rings[idx]
            if len(ring) > 2:
                self._face(list(ring), [cell_uv(end_part, 0.5 + 0.4 * math.cos(2 * math.pi * k / len(ring)),
                                                0.5 + 0.4 * math.sin(2 * math.pi * k / len(ring))) for k in range(len(ring))],
                           False, faces)
        self._finish(faces)

    def column(self, profile, sides, smooth=True, rot=0.0):
        """A vertical column: profile [(z, r, part)] about the z axis through the origin."""
        self.sweep((0.0, 0.0, 0.0), (0.0, 0.0, 1.0), (1.0, 0.0, 0.0), profile, sides, smooth, rot)

    def tube(self, pts, r0, r1, part, sides, smooth=True, cap=True):
        """A tube along a polyline, radius r0 -> r1 (parallel-transported rings, so no twisting)."""
        faces = []
        n = len(pts)
        tang = []
        for i in range(n):
            a, b = pts[max(i - 1, 0)], pts[min(i + 1, n - 1)]
            tang.append(norm(sub(b, a)))
        up = (0.0, 1.0, 0.0) if abs(tang[0][1]) < 0.9 else (1.0, 0.0, 0.0)
        nx = norm(cross(up, tang[0]))
        rings = []
        length = [0.0]
        for i in range(1, n):
            length.append(length[-1] + math.sqrt(dot(sub(pts[i], pts[i - 1]), sub(pts[i], pts[i - 1]))))
        L = max(length[-1], 1e-6)
        for i in range(n):
            t = tang[i]
            nx = norm(sub(nx, mul(t, dot(nx, t))))
            ny = cross(t, nx)
            r = r0 + (r1 - r0) * length[i] / L
            rings.append([self.bm.verts.new(add(pts[i], add(mul(nx, r * math.cos(2 * math.pi * k / sides)),
                                                               mul(ny, r * math.sin(2 * math.pi * k / sides)))))
                          for k in range(sides)])
        for i in range(n - 1):
            for k in range(sides):
                k1 = (k + 1) % sides
                self._face([rings[i][k], rings[i + 1][k], rings[i + 1][k1], rings[i][k1]],
                           [cell_uv(part, k / sides, length[i] / L), cell_uv(part, k / sides, length[i + 1] / L),
                            cell_uv(part, (k + 1) / sides, length[i + 1] / L), cell_uv(part, (k + 1) / sides, length[i] / L)],
                           smooth, faces)
        if cap:
            for ring in (rings[0], rings[-1]):
                self._face(list(ring), [cell_uv(part, 0.5, 0.5)] * sides, False, faces)
        self._finish(faces)

    def box(self, c, hx, hy, hz, part, ax=(1.0, 0.0, 0.0), ay=(0.0, 1.0, 0.0)):
        """A box from its centre, half sizes and two axes (the third is ax x ay)."""
        ax, ay = norm(ax), norm(ay)
        az = cross(ax, ay)
        P = lambda i, j, k: add(c, add(mul(ax, hx * i), add(mul(ay, hy * j), mul(az, hz * k))))
        v = {(i, j, k): self.bm.verts.new(P(i, j, k)) for i in (-1, 1) for j in (-1, 1) for k in (-1, 1)}
        quads = [[(-1, -1, -1), (-1, 1, -1), (-1, 1, 1), (-1, -1, 1)], [(1, -1, -1), (1, -1, 1), (1, 1, 1), (1, 1, -1)],
                 [(-1, -1, -1), (-1, -1, 1), (1, -1, 1), (1, -1, -1)], [(-1, 1, -1), (1, 1, -1), (1, 1, 1), (-1, 1, 1)],
                 [(-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1)], [(-1, -1, 1), (-1, 1, 1), (1, 1, 1), (1, -1, 1)]]
        faces = []
        for q in quads:
            self._face([v[k] for k in q], [cell_uv(part, 0.1, 0.1), cell_uv(part, 0.9, 0.1), cell_uv(part, 0.9, 0.9),
                                            cell_uv(part, 0.1, 0.9)], False, faces)
        self._finish(faces)


# ------------------------------------------------------------------------------------- models
def sl_led(k):
    """Today's residential light: 6 m galvanised column with a curved top, slim flat LED lantern."""
    s = k.sides(16)
    k.column([(0.0, 0.098, GALV_DARK), (0.22, 0.098, GALV), (0.24, 0.086, GALV), (5.70, 0.060, GALV), (5.70, 0.0, GALV)], s)
    if k.detail:
        k.box((-0.083, 0.0, 1.05), 0.012, 0.045, 0.19, GALV_DARK)                     # door, away from the road
    R = 0.38
    bend = arc((R, 0.0, 5.68), R, 180.0, 95.0, 8 if k.detail else 4)
    tilt = math.radians(5.0)
    end = add(bend[-1], (0.22 * math.cos(tilt), 0.0, 0.22 * math.sin(tilt)))
    k.tube([(0.0, 0.0, 5.55)] + bend + [end], 0.058, 0.034, GALV, k.sides(12))
    axis = (math.cos(tilt), 0.0, math.sin(tilt))
    o = sub(end, mul(axis, 0.04))
    body = [(0.0, 0.035, DARK), (0.05, 0.10, DARK), (0.16, 0.135, DARK), (0.50, 0.135, DARK), (0.60, 0.10, DARK),
            (0.66, 0.0, DARK)]
    k.sweep(o, axis, (0.0, 1.0, 0.0), body, k.sides(16), sx=1.0, sy=0.32)
    down = cross(axis, (0.0, 1.0, 0.0))                                          # the lantern's underside
    lens = [(0.10, 0.0, LENS), (0.12, 0.085, LENS), (0.50, 0.085, LENS), (0.53, 0.0, LENS)]
    k.sweep(add(o, mul(down, -0.028)), axis, (0.0, 1.0, 0.0), lens, k.sides(16), sx=1.0, sy=0.12)
    if k.detail:
        top = add(o, add(mul(axis, 0.12), mul(down, 0.045)))
        k.sweep(top, (0.0, 0.0, 1.0), (1.0, 0.0, 0.0), [(0.0, 0.022, DARK), (0.035, 0.022, DARK), (0.05, 0.0, DARK)], 8)
    return {"style": "led", "areas": ["town", "village"]}


def sl_concrete(k):
    """1960s-70s concrete column: octagonal tapered shaft, concrete swan neck, bowl lantern."""
    s = k.sides(8)
    k.column([(0.0, 0.135, CONC_DIRT), (0.55, 0.128, CONC), (5.25, 0.090, CONC), (5.25, 0.0, CONC)], s, smooth=False,
             rot=22.5)
    if k.detail:
        k.box((-0.118, 0.0, 1.0), 0.014, 0.06, 0.22, GALV_DARK)                     # door
        k.column([(5.05, 0.105, CONC_DIRT), (5.12, 0.105, CONC_DIRT), (5.14, 0.0, CONC_DIRT)], 8, smooth=False, rot=22.5)
    R = 0.52
    neck = [(0.0, 0.0, 5.0), (0.0, 0.0, 5.45)] + arc((R, 0.0, 5.45), R, 180.0, 88.0, 10 if k.detail else 5)[1:]
    tip = add(neck[-1], (0.34, 0.0, -0.02))
    k.tube(neck + [tip], 0.075, 0.052, CONC, k.sides(10))
    axis = norm((1.0, 0.0, -0.06))
    o = sub(tip, mul(axis, 0.08))
    canopy = [(0.0, 0.05, ALU), (0.06, 0.12, ALU), (0.2, 0.15, ALU), (0.55, 0.14, ALU), (0.68, 0.09, ALU), (0.74, 0.0, ALU)]
    k.sweep(o, axis, (0.0, 1.0, 0.0), canopy, k.sides(16), sx=1.0, sy=0.42)
    down = cross(axis, (0.0, 1.0, 0.0))
    bowl = [(0.08, 0.0, BOWL), (0.12, 0.08, BOWL), (0.25, 0.115, BOWL), (0.52, 0.11, BOWL), (0.64, 0.06, BOWL),
            (0.68, 0.0, BOWL)]
    k.sweep(add(o, mul(down, -0.05)), axis, (0.0, 1.0, 0.0), bowl, k.sides(16), sx=1.0, sy=0.75)
    return {"style": "concrete", "areas": ["town", "village"]}


def sl_steel(k):
    """1990s main-road light: 8 m galvanised column, long upswept bracket, side-entry lantern."""
    s = k.sides(14)
    k.column([(0.0, 0.118, GALV_DARK), (0.30, 0.118, GALV), (0.33, 0.102, GALV), (7.15, 0.064, GALV), (7.15, 0.0, GALV)], s)
    if k.detail:
        k.box((-0.098, 0.0, 1.1), 0.013, 0.05, 0.22, GALV_DARK)
    R = 1.25
    sweep = arc((R, 0.0, 7.0), R, 180.0, 102.0, 12 if k.detail else 6)
    a = math.radians(102.0)
    tang = norm((math.sin(a), 0.0, -math.cos(a)))
    end = add(sweep[-1], mul(tang, 0.28))
    k.tube([(0.0, 0.0, 6.9)] + sweep + [end], 0.062, 0.040, GALV, k.sides(12))
    axis = tang
    o = sub(end, mul(axis, 0.05))
    body = [(0.0, 0.045, ALU), (0.07, 0.13, ALU), (0.22, 0.165, ALU), (0.62, 0.15, ALU), (0.76, 0.09, ALU), (0.82, 0.0, ALU)]
    k.sweep(o, axis, (0.0, 1.0, 0.0), body, k.sides(16), sx=1.0, sy=0.36)
    down = cross(axis, (0.0, 1.0, 0.0))
    glass = [(0.14, 0.0, GLASS), (0.17, 0.11, GLASS), (0.62, 0.10, GLASS), (0.68, 0.0, GLASS)]
    k.sweep(add(o, mul(down, -0.035)), axis, (0.0, 1.0, 0.0), glass, k.sides(16), sx=1.0, sy=0.2)
    return {"style": "steel", "areas": ["town"]}


def sl_heritage(k):
    """Victorian-style village light: black column with a stepped base, ladder bar, and a four-sided
    post-top lantern under a pyramid roof."""
    s = k.sides(16)
    prof = [(0.0, 0.17, BLACK), (0.07, 0.17, BLACK), (0.11, 0.145, BLACK), (0.26, 0.145, BLACK), (0.31, 0.122, BLACK),
            (0.70, 0.112, BLACK), (0.74, 0.132, GOLD), (0.79, 0.132, BLACK), (0.88, 0.092, BLACK), (1.00, 0.076, BLACK),
            (3.20, 0.058, BLACK), (3.24, 0.076, GOLD), (3.29, 0.076, BLACK), (3.34, 0.060, BLACK), (3.48, 0.060, BLACK),
            (3.56, 0.095, BLACK), (3.60, 0.0, BLACK)]
    if not k.detail:
        prof = [(0.0, 0.16, BLACK), (0.30, 0.13, BLACK), (0.85, 0.10, BLACK), (1.0, 0.075, BLACK), (3.5, 0.06, BLACK),
                (3.58, 0.095, BLACK), (3.60, 0.0, BLACK)]
    k.column(prof, s)
    if k.detail:                                                             # the ladder bar, along the road
        k.tube([(0.0, -0.31, 3.12), (0.0, 0.31, 3.12)], 0.014, 0.014, BLACK, 6)
        for y in (-0.33, 0.33):
            k.sweep((0.0, y, 3.12), (0.0, 0.0, 1.0), (1.0, 0.0, 0.0), [(-0.03, 0.0, BLACK), (-0.02, 0.025, BLACK),
                                                                         (0.02, 0.025, BLACK), (0.03, 0.0, BLACK)], 6)
    z0, z1 = 3.62, 4.12
    k.column([(3.58, 0.17, BLACK), (z0, 0.17, BLACK), (z0, 0.0, BLACK)], 4, smooth=False, rot=45.0)        # bottom frame
    k.column([(z0, 0.15, HGLASS), (z1, 0.21, HGLASS), (z1, 0.0, HGLASS)], 4, smooth=False, rot=45.0)        # glass
    k.column([(z1, 0.235, BLACK), (z1 + 0.05, 0.235, BLACK), (z1 + 0.32, 0.03, BLACK), (z1 + 0.32, 0.0, BLACK)], 4,
             smooth=False, rot=45.0)                                                                     # roof
    if k.detail:
        for sx in (-1, 1):                                                   # corner posts
            for sy in (-1, 1):
                p0 = (sx * 0.106, sy * 0.106, z0)
                p1 = (sx * 0.149, sy * 0.149, z1)
                k.tube([p0, p1], 0.011, 0.011, BLACK, 5)
        k.column([(z1 + 0.30, 0.0, BLACK), (z1 + 0.32, 0.03, BLACK), (z1 + 0.37, 0.035, GOLD), (z1 + 0.42, 0.0, GOLD)], 8)
    return {"style": "heritage", "areas": ["village"]}


MODELS = {"sl_led": sl_led, "sl_concrete": sl_concrete, "sl_steel": sl_steel, "sl_heritage": sl_heritage}


# ---------------------------------------------------------------------------------- Blender I/O
def to_object(k, name):
    mesh = bpy.data.meshes.new(name)
    k.bm.to_mesh(mesh)
    k.bm.free()
    mat = bpy.data.materials.get("street_light") or bpy.data.materials.new("street_light")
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
    out = argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "street_lights_out")
    only = set(argv[argv.index("--only") + 1].split(",")) if "--only" in argv else None
    bpy.ops.wm.read_factory_settings(use_empty=True)
    summary = []
    for name, build in MODELS.items():
        if only and name not in only:
            continue
        near = Light(True)
        card = build(near)
        far = Light(False)
        build(far)
        obj = to_object(near, name)
        fobj = to_object(far, name + "_far")
        folder = os.path.join(out, name)
        export(obj, os.path.join(folder, name + ".glb"))
        export(fobj, os.path.join(folder, "lod", "far.glb"))
        write_palette(os.path.join(folder, name + ".png"))
        zs = [v.co.z for v in obj.data.vertices]
        xs = [v.co.x for v in obj.data.vertices]
        tris = sum(len(p.vertices) - 2 for p in obj.data.polygons)
        ftris = sum(len(p.vertices) - 2 for p in fobj.data.polygons)
        card.update(name=name, height=round(max(zs) - min(zs), 3), reach=round(max(xs), 3), arm=[1.0, 0.0, 0.0],
                    triangles=tris, far_triangles=ftris, source="tools/blender/street_lights.py")
        with open(os.path.join(folder, "light.json"), "w", encoding="utf-8") as f:
            json.dump(card, f, indent=1)
        summary.append("%-12s %-9s %4.2f m tall, reach %4.2f m, %4d tris (far %d)" % (
            name, card["style"], card["height"], card["reach"], tris, ftris))
        bpy.data.objects.remove(obj)
        bpy.data.objects.remove(fobj)
    print("STREET_LIGHTS done:\n" + "\n".join(summary))


main()
