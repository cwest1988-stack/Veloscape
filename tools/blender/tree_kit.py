"""Veloscape realistic trees: British trees grown in Blender from a branching skeleton, with photo bark and
photo twig cards (owner, 16 Nov 2026: "realistic ... trees and hedges first").

Run (Blender's own Python, no window):
    tools\\blender\\blender.exe --background --factory-startup --python tools\\blender\\tree_kit.py -- --out <folder> [--only rt_oak_a,...]

Needs the twig and bark textures from tools/make_twig_textures.py (assets/textures/trees). Writes
<out>/<name>/<name>.glb (two materials: bark, opaque with a normal map; twigs, cut out), lod/far.glb
(trunk and limbs, fewer and bigger twig cards) and tree.json. Copy the folders into
assets/models/tree_broad/ or tree_conifer/ (tree.json says which).

How a tree is grown (in the spirit of Weber & Penn, "Creation and rendering of realistic trees",
1995): a trunk; limbs along its upper part, each at a down angle from it and turned round it by the
golden angle; branches along the limbs, twigs implied by the cards. Every stem bends a little at
random and towards the light (or droops: birch); its length follows the species' crown shape by where
it starts, its radius follows its length (thinner the further out), and it tapers. Twig cards (one
quad showing one twig of the 2 x 2 atlas, base on the branch) sit along the outer half of each
branch and in a cluster at its tip, turned outwards, so the crown has a ragged edge and gaps you can
see sky through.
"""
import json
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Quaternion, Vector

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TEX = os.path.join(ROOT, "assets", "textures", "trees")
UP = Vector((0.0, 0.0, 1.0))
GOLDEN = math.radians(137.5)


# ----------------------------------------------------------------------------------- species
# Per level: n children, where on the parent they start (t0..1), down angle from the parent (deg),
# length as a fraction of the parent, curve (deg over the stem, + up / - down), sides, segments.
SPECIES = {
    # English oak: a stout trunk forking low into heavy, crooked, spreading limbs; foliage in dense
    # clumps at the ends of the branches, a broad dome ~ as wide as it is tall.
    "oak": dict(slot="tree_broad", tex="oak", height=16.0, trunk=0.32, r0=0.5, taper=0.5, trunk_curve=8,
                levels=[dict(n=6, t0=0.6, down=(40, 72), length=0.55, curve=18, sides=7, segs=10, jitter=16),
                        dict(n=11, t0=0.2, down=(40, 70), length=0.5, curve=8, sides=4, segs=6, jitter=16)],
                shape="spread", tropism=0.04, droop=0.0, cards_per_m=3.0, tip_cards=8, card=1.1, card_cross=0.45,
                card_from=0.45, card_out=(20, 80)),
    "ash": dict(slot="tree_broad", tex="ash", height=19.0, trunk=0.55, r0=0.36, taper=0.6, trunk_curve=5,
                levels=[dict(n=7, t0=0.55, down=(30, 52), length=0.8, curve=18, sides=7, segs=11, jitter=9),
                        dict(n=11, t0=0.25, down=(35, 60), length=0.45, curve=16, sides=5, segs=6, jitter=12)],
                shape="oval", tropism=0.09, droop=0.0, cards_per_m=4.2, tip_cards=6, card=1.3, card_cross=0.4,
                card_from=0.4, card_out=(20, 60)),
    "birch": dict(slot="tree_broad", tex="birch", height=15.0, trunk=0.95, r0=0.2, taper=0.85, trunk_curve=6,
                  levels=[dict(n=26, t0=0.28, down=(50, 68), length=0.32, curve=-14, sides=5, segs=8, jitter=10),
                          dict(n=7, t0=0.3, down=(30, 55), length=0.5, curve=-26, sides=4, segs=5, jitter=14)],
                  shape="narrow", tropism=0.0, droop=0.08, cards_per_m=5.5, tip_cards=5, card=1.0, card_cross=0.35,
                  card_from=0.3, card_out=(10, 50), card_hang=True),
}


def crown_shape(kind, r):
    """Relative length of a limb starting at r (0 = bottom of the crown, 1 = the top)."""
    if kind == "spread":     # oak: low wide crown, longest limbs low down
        return 0.55 + 0.45 * math.sin(math.pi * (0.25 + 0.6 * (1 - r)))
    if kind == "oval":       # ash: rounded, longest in the middle
        return 0.35 + 0.65 * math.sin(math.pi * min(1.0, 0.15 + r * 0.95))
    if kind == "narrow":     # birch: a narrow tapering crown
        return 0.35 + 0.75 * (1 - r) ** 0.8
    return 1.0


# ----------------------------------------------------------------------------------- skeleton
class Stem:
    def __init__(self, pts, radii, level):
        self.pts, self.radii, self.level = pts, radii, level
        self.length = sum((pts[i + 1] - pts[i]).length for i in range(len(pts) - 1))

    def at(self, t):
        n = len(self.pts) - 1
        q = min(n - 1e-6, max(0.0, t * n))
        i = int(q)
        f = q - i
        p = self.pts[i].lerp(self.pts[i + 1], f)
        d = (self.pts[i + 1] - self.pts[i]).normalized()
        r = self.radii[i] + (self.radii[i + 1] - self.radii[i]) * f
        return p, d, r


def any_perp(d):
    a = Vector((1, 0, 0)) if abs(d.x) < 0.9 else Vector((0, 1, 0))
    return d.cross(a).normalized()


def grow_stem(origin, d, length, r0, r1, segs, curve_deg, jitter_deg, tropism, droop, rng):
    pts, radii = [origin.copy()], [r0]
    d = d.normalized()
    seg = length / segs
    bend_axis = d.cross(UP)
    if bend_axis.length < 1e-4:
        bend_axis = any_perp(d)
    bend_axis.normalize()
    for i in range(segs):
        # curve: towards the sky (+) or down (-) about the stem's own horizontal axis
        q = Quaternion(bend_axis, -math.radians(curve_deg) / segs)
        d = (q @ d).normalized()
        # random kinks
        j = Quaternion(any_perp(d).lerp(d.cross(any_perp(d)), rng.random()).normalized(),
                       math.radians(rng.gauss(0, jitter_deg)) / max(1, math.sqrt(segs)))
        d = (j @ d).normalized()
        d = (d + UP * tropism - UP * droop * (i / segs)).normalized()
        pts.append(pts[-1] + d * seg)
        radii.append(r0 + (r1 - r0) * (i + 1) / segs)
    return Stem(pts, radii, 0)


def grow_tree(sp, rng, detail):
    H = sp["height"]
    trunk_len = H * sp["trunk"]
    r0 = sp["r0"]
    lean = Vector((rng.gauss(0, 0.04), rng.gauss(0, 0.04), 1)).normalized()
    if sp["shape"] == "narrow":         # birch: the trunk runs to the top
        trunk_len = H * 0.97
    trunk = grow_stem(Vector((0, 0, 0)), lean, trunk_len, r0, r0 * (1 - sp["taper"]), 12 if detail else 6,
                      0, sp["trunk_curve"], 0.0, 0.0, rng)
    trunk.level = 0
    stems = [trunk]
    parents = [trunk]
    lvls = sp["levels"]
    for li, L in enumerate(lvls):
        kids = []
        for par in parents:
            n = L["n"] if li == 0 else max(2, int(round(L["n"] * min(1.4, par.length / (H * 0.45)))))
            if not detail:
                n = max(2, n // 2) if li == 1 else n
            phi = rng.random() * math.tau
            for k in range(n):
                t = L["t0"] + (1 - L["t0"]) * (k + rng.random() * 0.8) / n
                t = min(t, 0.97)
                p, d, r = par.at(t)
                phi += GOLDEN + rng.gauss(0, 0.25)
                down = math.radians(rng.uniform(*L["down"]))
                side = any_perp(d)
                side = (Quaternion(d, phi) @ side).normalized()
                cd = (Quaternion(d.cross(side).normalized(), down) @ d).normalized()
                if cd.z < -0.2 and li == 0 and sp["shape"] != "narrow":
                    cd.z = -0.2
                    cd.normalize()
                rel = (t - L["t0"]) / max(1e-3, 1 - L["t0"])
                if li == 0:
                    length = H * L["length"] * crown_shape(sp["shape"], rel) * (1 - 0.15 * rng.random())
                    if par is trunk and sp["shape"] != "narrow":
                        length *= 0.85 + 0.3 * rng.random()
                else:
                    length = par.length * L["length"] * (1.05 - 0.6 * t) * (0.75 + 0.5 * rng.random())
                length = max(length, 0.4)
                rr = min(r * 0.8, r0 * (length / (H * 0.6)) ** 1.3 * 0.9)
                rr = max(rr, 0.012)
                st = grow_stem(p, cd, length, rr, rr * 0.18, L["segs"] if detail else max(3, L["segs"] // 2),
                               L["curve"], L["jitter"], sp["tropism"], sp["droop"] * (1 + li), rng)
                st.level = li + 1
                kids.append(st)
        stems += kids
        parents = kids
    return stems


# ------------------------------------------------------------------------------------ meshing
class Builder:
    def __init__(self):
        self.bm = bmesh.new()
        self.uv = self.bm.loops.layers.uv.new("UVMap")

    def tube(self, st, sides, mat):
        rings = []
        vlen = 0.0
        prev = None
        n = len(st.pts)
        for i in range(n):
            if i < n - 1:
                d = (st.pts[i + 1] - st.pts[i]).normalized()
            else:
                d = (st.pts[i] - st.pts[i - 1]).normalized()
            if prev is None:
                ax = any_perp(d)
            else:
                ax = (prev - d * prev.dot(d)).normalized()
            prev = ax
            ay = d.cross(ax)
            ring = []
            for k in range(sides):
                a = math.tau * k / sides
                ring.append(self.bm.verts.new(st.pts[i] + (ax * math.cos(a) + ay * math.sin(a)) * st.radii[i]))
            if i > 0:
                vlen += (st.pts[i] - st.pts[i - 1]).length
            rings.append((ring, vlen))
        circ = max(0.25, math.tau * st.radii[0])
        ureps = max(1, round(circ / 0.7))           # bark repeats every ~0.7 m round the stem
        for i in range(n - 1):
            (ra, va), (rb, vb) = rings[i], rings[i + 1]
            for k in range(sides):
                k1 = (k + 1) % sides
                try:
                    f = self.bm.faces.new([ra[k], ra[k1], rb[k1], rb[k]])
                except ValueError:
                    continue
                f.material_index = mat
                f.smooth = True
                u0, u1 = k / sides * ureps, (k + 1) / sides * ureps
                for loop, uv in zip(f.loops, [(u0, va / 1.4), (u1, va / 1.4), (u1, vb / 1.4), (u0, vb / 1.4)]):
                    loop[self.uv].uv = uv

    def card(self, base, d, normal, size, cell, mat):
        """A twig card: base edge centred on `base`, reaching along d, facing `normal`."""
        d = d.normalized()
        w = d.cross(normal).normalized() * (size * 0.5)
        corners = [base - w, base + w, base + w + d * size, base - w + d * size]
        cx, cy = cell % 2, cell // 2
        u0, u1 = cx * 0.5 + 0.004, cx * 0.5 + 0.496
        v0 = 1.0 - (cy + 1) * 0.5 + 0.004       # base of the twig = bottom of its cell
        v1 = 1.0 - cy * 0.5 - 0.004
        vs = [self.bm.verts.new(c) for c in corners]
        f = self.bm.faces.new(vs)
        f.material_index = mat
        f.smooth = True
        for loop, uv in zip(f.loops, [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]):
            loop[self.uv].uv = uv


def leaf_cards(b, sp, stems, rng, detail):
    last = max(s.level for s in stems)
    size = sp["card"] * (1.0 if detail else 2.3)
    per_m = sp["cards_per_m"] * (1.0 if detail else 0.16)
    n = 0
    for st in stems:
        if st.level != last and not (st.level == last - 1 and rng.random() < 0.5):
            continue
        L = st.length
        count = int(L * per_m * (1.0 if st.level == last else 0.4)) + (sp["tip_cards"] if detail else 1)
        for k in range(count):
            tip = k >= count - (sp["tip_cards"] if detail else 1)
            t = 1.0 if tip else sp["card_from"] + (1 - sp["card_from"]) * rng.random()
            p, d, r = st.at(min(t, 0.999))
            out = math.radians(rng.uniform(*sp["card_out"]))
            ax = (Quaternion(d, rng.random() * math.tau) @ any_perp(d)).normalized()
            cd = (Quaternion(ax, out) @ d).normalized()
            if sp.get("card_hang"):
                cd = (cd - UP * rng.uniform(0.4, 0.9)).normalized()
            else:
                cd = (cd + UP * 0.25).normalized()
            nrm = (Quaternion(cd, rng.random() * math.tau) @ any_perp(cd)).normalized()
            s = size * rng.uniform(0.8, 1.2)
            cell = rng.randrange(4)
            b.card(p, cd, nrm, s, cell, 1)
            n += 1
            if rng.random() < sp["card_cross"]:
                b.card(p, cd, cd.cross(nrm).normalized(), s * 0.9, rng.randrange(4), 1)
                n += 1
    return n


# ----------------------------------------------------------------------------------- materials
def material(name, tex, normal=None, cutout=False):
    m = bpy.data.materials.get(name)
    if m:
        return m
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    img = nt.nodes.new("ShaderNodeTexImage")
    img.image = bpy.data.images.load(tex, check_existing=True)
    nt.links.new(img.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = 0.85 if not cutout else 0.92   # leaves: matt, no white glints
    if cutout:
        nt.links.new(img.outputs["Alpha"], bsdf.inputs["Alpha"])
        m.blend_method = "CLIP"
        try:
            m.alpha_threshold = 0.5
        except AttributeError:
            pass
        m.use_backface_culling = False
    if normal:
        nimg = nt.nodes.new("ShaderNodeTexImage")
        nimg.image = bpy.data.images.load(normal, check_existing=True)
        nimg.image.colorspace_settings.name = "Non-Color"
        nmap = nt.nodes.new("ShaderNodeNormalMap")
        nt.links.new(nimg.outputs["Color"], nmap.inputs["Color"])
        nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])
    return m


def build(name, sp, seed, detail):
    rng = random.Random(seed)
    stems = grow_tree(sp, rng, detail)
    b = Builder()
    for st in stems:
        if not detail and st.level >= len(sp["levels"]):
            continue                                 # far version: trunk and limbs only
        sides = 8 if st.level == 0 else sp["levels"][st.level - 1]["sides"]
        if not detail:
            sides = max(3, sides // 2 + 1)
        b.tube(st, sides, 0)
    cards = leaf_cards(b, sp, stems, random.Random(seed + 1), detail)
    mesh = bpy.data.meshes.new(name)
    b.bm.to_mesh(mesh)
    b.bm.free()
    tex = sp["tex"]
    mesh.materials.append(material("bark_" + tex, os.path.join(TEX, f"{tex}_bark.png"),
                                   os.path.join(TEX, f"{tex}_bark_normal.png")))
    mesh.materials.append(material("twigs_" + tex, os.path.join(TEX, f"{tex}_twigs.png"), cutout=True))
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj, cards


def export(obj, path):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    os.makedirs(os.path.dirname(path), exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_yup=True,
                              export_texcoords=True, export_normals=True, export_materials="EXPORT",
                              export_apply=True, export_image_format="AUTO")


MODELS = {
    "rt_oak_a": ("oak", 11), "rt_oak_b": ("oak", 23), "rt_oak_c": ("oak", 37),
    "rt_ash_a": ("ash", 5), "rt_ash_b": ("ash", 17),
    "rt_birch_a": ("birch", 3), "rt_birch_b": ("birch", 29),
}


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "tree_kit_out")
    only = set(argv[argv.index("--only") + 1].split(",")) if "--only" in argv else None
    bpy.ops.wm.read_factory_settings(use_empty=True)
    lines = []
    for name, (kind, seed) in MODELS.items():
        if only and name not in only:
            continue
        sp = SPECIES[kind]
        near, cards = build(name, sp, seed, True)
        far, fcards = build(name + "_far", sp, seed, False)
        folder = os.path.join(out, name)
        export(near, os.path.join(folder, name + ".glb"))
        export(far, os.path.join(folder, "lod", "far.glb"))
        tris = sum(len(p.vertices) - 2 for p in near.data.polygons)
        ftris = sum(len(p.vertices) - 2 for p in far.data.polygons)
        zs = [v.co.z for v in near.data.vertices]
        xs = [v.co.x for v in near.data.vertices]
        card = {"name": name, "species": kind, "slot": sp["slot"], "height": round(max(zs), 2),
                "spread": round(max(xs) - min(xs), 2), "triangles": tris, "far_triangles": ftris, "cards": cards,
                "source": "tools/blender/tree_kit.py"}
        with open(os.path.join(folder, "tree.json"), "w", encoding="utf-8") as f:
            json.dump(card, f, indent=1)
        lines.append("%-12s %-6s %5.1f m tall, %5.1f m wide, %5d tris (%d cards), far %d" % (
            name, kind, card["height"], card["spread"], tris, cards, ftris))
        bpy.data.objects.remove(near)
        bpy.data.objects.remove(far)
    print("TREE_KIT done:\n" + "\n".join(lines))


main()
