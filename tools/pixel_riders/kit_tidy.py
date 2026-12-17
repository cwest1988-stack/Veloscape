# Kit tidy for the pixel riders (owner, 6 Dec 2026: "tidying up the kit, nice clean lines. Where it ends over bibs. Socks and
# shoes are still a bit glitchy as is helmet" + "Female pixel neck is wild").
# blender --background --factory-startup --python tidy.py -- <in.glb> <out.glb> <m|f> <report.json>
# Reads the live rider glb (pieces on Clive's armature), joins the pieces, and re-cuts the borders that the texture's colours
# had made ragged along straight lines (planes in the rest pose, z up, facing -Y):
#   jersey hem over the bib shorts, the shorts' leg ends, sock tops, sock / shoe, and a new Sole piece under the shoe;
# faces that change to skin get one clean skin texel (their old UVs pointed at kit colours); the neck's skin likewise
# (woman: the throat and jaw had been cut as Hair). Then splits back into pieces and exports on the same armature.
import bpy, bmesh, sys, json, numpy as np
from mathutils import Vector
argv = sys.argv[sys.argv.index("--") + 1:]
src, out, who, rep = argv[:4]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
arm = [o for o in bpy.data.objects if o.type == 'ARMATURE'][0]
meshes = [o for o in bpy.data.objects if o.type == 'MESH' and o.parent == arm]
for o in list(bpy.data.objects):
    if o.type == 'MESH' and o not in meshes:
        bpy.data.objects.remove(o)
NAMES = [o.name for o in meshes]
for nm in ("Sole", "Straps"):
    if nm not in NAMES:
        NAMES.append(nm)
print("PIECES IN", [(o.name, len(o.data.polygons)) for o in meshes])
for o in meshes:
    a = o.data.attributes.new("pc", 'INT', 'FACE')
    a.data.foreach_set("value", [NAMES.index(o.name)] * len(o.data.polygons))
bpy.ops.object.select_all(action='DESELECT')
for o in meshes:
    o.select_set(True)
body = [o for o in meshes if o.name == "Body"][0]
bpy.context.view_layer.objects.active = body
bpy.ops.object.join()
ob = bpy.context.view_layer.objects.active
ob.name = "ALL"
me = ob.data
mw = ob.matrix_world.copy()
assert (np.abs(np.array(mw) - np.eye(4)) < 1e-6).all(), "pieces not at identity"

img = None
for n in me.materials[0].node_tree.nodes:
    if n.type == 'TEX_IMAGE' and n.image is not None:
        img = n.image
tw, th = img.size
px = np.empty(tw * th * 4, np.float32); img.pixels.foreach_get(px); px = px.reshape(th, tw, 4)[:, :, :3]

bm = bmesh.new(); bm.from_mesh(me)
n0 = len(bm.verts)
bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-5)
print("WELD", n0, "->", len(bm.verts))
pcl = bm.faces.layers.int.get("pc")
uvl = bm.loops.layers.uv.active
P = {nm: i for i, nm in enumerate(NAMES)}

def tex(uv):
    x = int(np.clip(uv[0] % 1.0 * tw, 0, tw - 1)); y = int(np.clip(uv[1] % 1.0 * th, 0, th - 1))
    return px[y, x]
def fcol(f):
    u = sum((l[uvl].uv for l in f.loops), Vector((0, 0))) / len(f.loops)
    return tex(u)
def lum(c):
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]

report = {}

def best_h(faces, is_a, lo, hi):
    # the height that best splits A (above) from B (below): fewest faces on the wrong side
    z = np.array([f.calc_center_median().z for f in faces]); a = np.array(is_a)
    hs = np.arange(lo, hi, 0.0025)
    err = [((a & (z < h)).sum() + (~a & (z >= h)).sum()) for h in hs]
    k = int(np.argmin(err))
    return float(hs[k]), int(err[k]), len(faces)

def cut(name, A, B, region, lo, hi, h=None, label=None):
    bm.faces.ensure_lookup_table()
    fs = [f for f in bm.faces if f[pcl] in (P[A], P[B]) and region(f.calc_center_median())]
    if label is None:
        label = lambda f: f[pcl] == P[A]
    if h is None:
        h, err, n = best_h(fs, [label(f) for f in fs], lo, hi)
    else:
        err, n = -1, len(fs)
    # cut the faces near the line exactly on it
    near = [f for f in fs if min(v.co.z for v in f.verts) < h < max(v.co.z for v in f.verts)]
    geom = list(set([e for f in near for e in f.edges] + near + [v for f in near for v in f.verts]))
    if geom:
        bmesh.ops.bisect_plane(bm, geom=geom, dist=1e-6, plane_co=(0, 0, h), plane_no=(0, 0, 1))
    bm.faces.ensure_lookup_table()
    moved = {A: 0, B: 0}
    changed = []
    for f in bm.faces:
        if f[pcl] in (P[A], P[B]) and region(f.calc_center_median()):
            want = P[A] if f.calc_center_median().z > h else P[B]
            if f[pcl] != want:
                f[pcl] = want; moved[NAMES[want]] += 1; changed.append(f)
    print("CUT %-10s %s/%s at z %.4f (split error %d of %d faces), faces now %s" % (name, A, B, h, err, n, moved))
    report[name] = {"z": h, "error": err, "faces": n, "moved": moved}
    return changed

# a clean skin texel: the median skin colour among the thighs' skin faces
bm.faces.ensure_lookup_table()
sk = [f for f in bm.faces if f[pcl] == P["Body"] and 0.35 < f.calc_center_median().z < 0.6]
cols = np.array([fcol(f) for f in sk])
med = np.median(cols, axis=0)
best = sk[int(np.argmin(np.linalg.norm(cols - med, axis=1)))]
SKIN_UV = sum((l[uvl].uv for l in best.loops), Vector((0, 0))) / len(best.loops)
print("SKIN texel", tuple(SKIN_UV), "colour", med)
def to_skin(faces):
    for f in faces:
        if f[pcl] == P["Body"]:
            for l in f.loops:
                l[uvl].uv = SKIN_UV

leg = lambda c: abs(c.x) > 0.03 and abs(c.x) < 0.3
trunk = lambda c: abs(c.x) < 0.26
HEM = {"m": (0.97, 1.08), "f": (1.02, 1.12)}[who]
cut("hem", "Jersey", "BibShorts", lambda c: trunk(c) and 0.9 < c.z < 1.2, *HEM)
to_skin(cut("leg_end", "BibShorts", "Body", lambda c: leg(c) and 0.5 < c.z < 0.78, 0.58, 0.72))
to_skin(cut("sock_top", "Body", "Socks", lambda c: leg(c) and 0.18 < c.z < 0.55, 0.24, 0.40))
cut("sock_shoe", "Socks", "Shoes", lambda c: leg(c) and 0.06 < c.z < 0.2, 0.09, 0.16)
# the sole: the shoe's dark lowest band
cut("sole", "Shoes", "Sole", lambda c: leg(c) and c.z < 0.08, 0.008, 0.06, label=lambda f: lum(fcol(f)) > 0.3)

# neck: plain skin from the collar up to under the chin; the woman's throat / jaw cut as Hair becomes skin
bm.faces.ensure_lookup_table()
NECK = {"m": 1.585, "f": 1.60}[who]
neck = []
for f in bm.faces:
    c = f.calc_center_median()
    if "Hair" in P and f[pcl] == P["Hair"] and c.z < 1.64 and c.y < 0.0:
        f[pcl] = P["Body"]; neck.append(f)
    elif f[pcl] == P["Body"] and c.z < NECK and abs(c.x) < 0.10 and c.z > 1.45:
        neck.append(f)
    elif who == "f" and f[pcl] == P["Body"] and NECK <= c.z < 1.66 and c.y > -0.07:
        neck.append(f)          # (her cheek and jaw at the side: brown specks; the front of the face keeps its texture)
# the legs' skin too: the texture's dark specks on the calves read as dirt in the sprite
legs_sk = [f for f in bm.faces if f[pcl] == P["Body"] and f.calc_center_median().z < 0.8]
neck += legs_sk
to_skin(neck)
report["neck_faces"] = len(neck) - len(legs_sk); report["leg_skin_faces"] = len(legs_sk)
print("NECK faces made plain skin", len(neck))

# the helmet's straps (and the man's hair under it) out of the Helmet piece: the clean shell (rider.gd _helmet_fit) is
# drawn over every Helmet face above the rim it finds, so dark straps / hair low on the head came out shell grey down to
# the jaw. Dark Helmet faces joined to each other reaching below the shell's lower edge go to Hair (id 15, own texture);
# dark patches up in the shell (vents) stay.
bm.faces.ensure_lookup_table()
hel = [f for f in bm.faces if f[pcl] == P["Helmet"]]
dark = {f.index for f in hel if lum(fcol(f)) < 0.28}
lightz = np.array([f.calc_center_median().z for f in hel if f.index not in dark])
RIM = float(np.percentile(lightz, 4))
seen, moved_h = set(), 0
for f in hel:
    if f.index not in dark or f.index in seen:
        continue
    comp, stack = [], [f]
    seen.add(f.index)
    while stack:
        g = stack.pop(); comp.append(g)
        for e in g.edges:
            for h in e.link_faces:
                if h.index in dark and h.index not in seen:
                    seen.add(h.index); stack.append(h)
    if min(g.calc_center_median().z for g in comp) < RIM:
        for g in comp:
            g[pcl] = P["Straps"]; moved_h += 1
report["helmet_rim"] = RIM; report["helmet_to_hair"] = moved_h
print("HELMET rim %.3f, %d dark faces -> Straps" % (RIM, moved_h))

# the vents (owner, 6 Dec 2026: "old style helmet but with just cleaner vents. Not slits"): the helmet keeps its own shape,
# drawn plain; the dark faces left in the shell are its vents. Smoothed (a face follows the majority of itself and its
# neighbours, 3 rounds) and specks under VENT_MIN faces dropped, so each vent is one clean dark shape; they go to Straps
# (plain dark).
VENT_MIN = 14
bm.faces.ensure_lookup_table()
hel = [f for f in bm.faces if f[pcl] == P["Helmet"]]
import os
DONOR = os.environ.get("DONOR_HELMET", "") if who == "f" else ""
if DONOR:
    hel = []        # (her helmet is replaced below)
vent = {f.index: (lum(fcol(f)) < 0.28) for f in hel}
# both sides alike: the texture had the vents on the rider's left only. A face is a vent if it or its mirror image (x -> -x)
# is dark; done before the smoothing below, so both sides are cleaned the same way.
if hel:
    from mathutils.kdtree import KDTree
    kd = KDTree(len(hel))
    for i, f in enumerate(hel):
        kd.insert(f.calc_center_median(), i)
    kd.balance()
    mir = {}
    for f in hel:
        c = f.calc_center_median()
        co, i, d = kd.find(Vector((-c.x, c.y, c.z)))
        mir[f.index] = vent[hel[i].index] if d < 0.012 else False
    vent = {k: v or mir[k] for k, v in vent.items()}
for it in range(3):
    new_v = {}
    for f in hel:
        nb = [g.index for e in f.edges for g in e.link_faces if g.index != f.index and g.index in vent]
        votes = sum(vent[i] for i in nb) + vent[f.index]
        new_v[f.index] = votes * 2 > len(nb) + 1
    vent = new_v
# then an opening (shrink, then grow back by the same): thin channels and ragged fingers go, wide vents keep their shape
# (the woman's helmet has twice the faces and long thin painted channels: two rounds)
def _nb(f):
    return [g.index for e in f.edges for g in e.link_faces if g.index != f.index and g.index in vent]
OPEN = {"m": 1, "f": 2}[who]
for it in range(OPEN):
    vent = {f.index: vent[f.index] and all(vent[i] for i in _nb(f)) for f in hel}
for it in range(OPEN):
    vent = {f.index: vent[f.index] or any(vent[i] for i in _nb(f)) for f in hel}
VENT_MIN = {"m": 14, "f": 40}[who]
seen, kept = set(), 0
for f in hel:
    if not vent[f.index] or f.index in seen:
        continue
    comp, stack = [], [f]; seen.add(f.index)
    while stack:
        g = stack.pop(); comp.append(g)
        for e in g.edges:
            for h in e.link_faces:
                if h.index in vent and vent[h.index] and h.index not in seen:
                    seen.add(h.index); stack.append(h)
    if len(comp) >= VENT_MIN:
        for g in comp:
            g[pcl] = P["Straps"]; kept += 1
report["vent_faces"] = kept
print("VENTS %d faces" % kept)

# the hair's colour (for a plain-hair option) and the shoe / sole colours
for nm in ("Hair", "Shoes", "Sole", "Socks", "Helmet"):
    if nm in P:
        cs = np.array([fcol(f) for f in bm.faces if f[pcl] == P[nm]])
        if len(cs):
            report["colour_" + nm] = "#%02X%02X%02X" % tuple(int(round(v * 255)) for v in np.median(cs, axis=0))
bm.to_mesh(me); bm.free()
me.normals_split_custom_set_from_vertices([v.normal[:] for v in me.vertices])

# split back into pieces
vals = np.empty(len(me.polygons), np.int32); me.attributes["pc"].data.foreach_get("value", vals)
objs = {}
for i, nm in enumerate(NAMES):
    sel = vals == i
    if not sel.any():
        continue
    o = ob.copy(); o.data = me.copy(); o.name = nm; o.data.name = nm
    bpy.context.scene.collection.objects.link(o)
    b2 = bmesh.new(); b2.from_mesh(o.data); b2.faces.ensure_lookup_table()
    bmesh.ops.delete(b2, geom=[f for f in b2.faces if not sel[f.index]], context='FACES')
    bmesh.ops.delete(b2, geom=[v for v in b2.verts if not v.link_faces], context='VERTS')
    b2.to_mesh(o.data); b2.free()
    o.data.attributes.remove(o.data.attributes["pc"])
    objs[nm] = o
bpy.data.objects.remove(ob)
for nm, o in objs.items():
    o.name = nm; o.data.name = nm
    o.parent = arm
    if not any(m.type == 'ARMATURE' for m in o.modifiers):
        m = o.modifiers.new("Armature", 'ARMATURE'); m.object = arm
# the woman's helmet (owner, 6 Dec 2026, "old style helmet but with just cleaner vents"): her model's helmet is a double
# shell with real holes, so the dark lining showed through every vent as ragged slivers whatever its colour. She wears the
# man's tidied helmet instead (its solid shell and clean vents), fitted to her own shell's box, on the Head bone alone.
if DONOR:
    her = objs["Helmet"]
    HV = np.array([v.co[:] for v in her.data.vertices]); hlo, hhi = HV.min(0), HV.max(0)
    mat = her.data.materials[0]
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=DONOR)
    new_objs = [o for o in bpy.data.objects if o not in before]
    dh = [o for o in new_objs if o.type == 'MESH' and o.name.startswith("Helmet")][0]
    ds = [o for o in new_objs if o.type == 'MESH' and o.name.startswith("Straps")][0]
    DV = np.array([v.co[:] for v in dh.data.vertices]); dlo, dhi = DV.min(0), DV.max(0)
    # (owner, 6 Dec 2026: "Womens helmet looks bigger and wider. Just match the male version"): the man's helmet at its own
    # size, centred on her shell across and along, its top at her shell's top
    # then (same day: "just make it a touch smaller to fit her head better. Too much overlap out front"): x HELMET_K about its
    # top middle, and HELMET_BACK metres further back (+y = back)
    HK = float(os.environ.get("HELMET_K", "0.92")); HB = float(os.environ.get("HELMET_BACK", "0.012"))
    k = np.full(3, HK)
    top_d = np.array([(dlo[0] + dhi[0]) / 2, (dlo[1] + dhi[1]) / 2, dhi[2]])
    top_h = np.array([(hlo[0] + hhi[0]) / 2, (hlo[1] + hhi[1]) / 2 + HB, hhi[2]])
    hlo = top_h + (dlo - top_d) * HK
    def fit(o, keep=None):
        c = o.copy(); c.data = o.data.copy(); bpy.context.scene.collection.objects.link(c)
        c.parent = None; c.modifiers.clear(); c.matrix_world = arm.matrix_world.copy() if False else c.matrix_world
        b3 = bmesh.new(); b3.from_mesh(c.data); b3.faces.ensure_lookup_table()
        if keep is not None:
            bmesh.ops.delete(b3, geom=[f for f in b3.faces if not keep(f)], context='FACES')
            bmesh.ops.delete(b3, geom=[v for v in b3.verts if not v.link_faces], context='VERTS')
        for v in b3.verts:
            p = (np.array(v.co[:]) - dlo) * k + hlo
            v.co = Vector(p)
        b3.to_mesh(c.data); b3.free()
        c.vertex_groups.clear()
        g = c.vertex_groups.new(name="Head")
        g.add(list(range(len(c.data.vertices))), 1.0, 'REPLACE')
        c.data.materials.clear(); c.data.materials.append(mat)
        return c
    nh = fit(dh)
    DREP = os.environ.get("DONOR_REPORT", "")
    if DREP:
        # the donor has been through head_tidy: keep its vents AND the dark band under its shell (her own rim was
        # removed with her old helmet, which left a see-through gap), not its straps / hair below the band
        _r = json.load(open(DREP)); _C = np.array(_r["C"]); _a0, _a1 = _r["rim_plane"]; _B = float(os.environ.get("BAND", "0.010"))
        def _keep(f):
            c = np.array(f.calc_center_median()[:]) - _C
            return c[2] - (_a0 + _a1 * c[1]) > -_B - 0.001
        nv = fit(ds, keep=_keep)
    else:
        nv = fit(ds, keep=lambda f: f.calc_center_median().z > 1.70)
    for o in new_objs:
        bpy.data.objects.remove(o)
    bpy.data.objects.remove(her)
    nh.name = "Helmet"; nh.data.name = "Helmet"; objs["Helmet"] = nh
    # the vents join her Straps piece
    st = objs["Straps"]
    bpy.ops.object.select_all(action='DESELECT')
    nv.select_set(True); st.select_set(True); bpy.context.view_layer.objects.active = st
    bpy.ops.object.join()
    for o in (nh, st):
        o.parent = arm
        o.modifiers.clear()
        m = o.modifiers.new("Armature", 'ARMATURE'); m.object = arm
        for poly in o.data.polygons:
            poly.use_smooth = True
    report["donor_helmet"] = {"scale": k.tolist(), "box": [hlo.tolist(), hhi.tolist()]}
    print("DONOR HELMET fitted, scale", k)
report["pieces"] = {nm: len(o.data.polygons) for nm, o in objs.items()}
print("PIECES OUT", report["pieces"])
json.dump(report, open(rep, "w"), indent=1)
bpy.ops.object.select_all(action='SELECT')
bpy.ops.export_scene.gltf(filepath=out, export_format='GLB', export_animations=True, export_skins=True,
                          export_yup=True, export_apply=False, export_image_format='AUTO')
print("EXPORTED", out)
