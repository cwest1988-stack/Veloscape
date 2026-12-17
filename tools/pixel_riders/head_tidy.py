# Head tidy, second pass (owner, 6 Dec 2026: "Nice clean cut outs on helmet. Nice clean straps. Female neck is glitched.
# Make ponytail thinner."), run on kit_tidy's output:
#   blender --background --factory-startup --python head_tidy.py -- <in.glb> <out.glb> <m|f> <report.json>
# Rest pose, z up, facing -Y. Positions below are offsets from the helmet's box centre, 0.07 m lower (C).
#  1. the helmet shell's lower edge = a plane fitted to the shell's lowest points all round; a dark band BAND under it.
#     Helmet / strap faces above the plane: dark only where RECESSED (the walls of the real vent holes), the rest plain
#     shell, so the vents are the model's own clean cut-outs (the old dark texture patches go). Faces sticking out past
#     the shell (the woman's leftovers of her own, bigger helmet) are removed.
#  2. straps drawn fresh as clean bands (side view): front + rear strap from the rim to a point under the ear, then one
#     under the chin; cut exactly on their edges. The old ragged strap faces become skin / hair.
#  3. woman: hair faces on her face and neck become skin; the ponytail is made thinner.
#  4. a clean collar line: jersey above it skin, skin below it jersey.
import bpy, bmesh, sys, json, os, numpy as np
from mathutils import Vector
from mathutils.kdtree import KDTree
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
P = {nm: i for i, nm in enumerate(NAMES)}
P["Band"] = len(NAMES)
report = {}
# every piece on the Head bone keeps its weights; join needs one material list: remember each piece's material
for o in meshes:
    a = o.data.attributes.new("pc", 'INT', 'FACE')
    a.data.foreach_set("value", [P[o.name]] * len(o.data.polygons))
H = [o for o in meshes if o.name == "Helmet"][0]
HV = np.array([v.co[:] for v in H.data.vertices]); hlo, hhi = HV.min(0), HV.max(0)
C = (hlo + hhi) / 2; C[2] -= 0.07
# fixed per rider (the frame every position below was measured in; the helmet's box changes as this runs)
C = np.array({"m": [0.00016, 0.01746, 1.65510], "f": [-0.00033, 0.01777, 1.67155]}[who])
print("C", C); report["C"] = C.tolist()
bpy.ops.object.select_all(action='DESELECT')
for o in meshes:
    o.select_set(True)
body = [o for o in meshes if o.name == "Body"][0]
bpy.context.view_layer.objects.active = body
bpy.ops.object.join()
ob = bpy.context.view_layer.objects.active; ob.name = "ALL"; me = ob.data
img = None
for m in me.materials:
    if m and m.node_tree:
        for n in m.node_tree.nodes:
            if n.type == 'TEX_IMAGE' and n.image is not None:
                img = n.image; break
    if img: break
tw, th = img.size
px = np.empty(tw * th * 4, np.float32); img.pixels.foreach_get(px); px = px.reshape(th, tw, 4)[:, :, :3]
bm = bmesh.new(); bm.from_mesh(me)
pcl = bm.faces.layers.int.get("pc"); uvl = bm.loops.layers.uv.active
def off(p):
    return np.array([p[0] - C[0], p[1] - C[1], p[2] - C[2]])
def tex(uv):
    x = int(np.clip(uv[0] % 1.0 * tw, 0, tw - 1)); y = int(np.clip(uv[1] % 1.0 * th, 0, th - 1)); return px[y, x]
def fcol(f):
    return tex(sum((l[uvl].uv for l in f.loops), Vector((0, 0))) / len(f.loops))
# the clean skin texel: the median skin of the thighs (as kit_tidy)
bm.faces.ensure_lookup_table()
sk = [f for f in bm.faces if f[pcl] == P["Body"] and 0.35 < f.calc_center_median().z < 0.6]
cols = np.array([fcol(f) for f in sk]); med = np.median(cols, axis=0)
bs = sk[int(np.argmin(np.linalg.norm(cols - med, axis=1)))]
SKIN_UV = sum((l[uvl].uv for l in bs.loops), Vector((0, 0))) / len(bs.loops)
hairs = [f for f in bm.faces if "Hair" in P and f[pcl] == P["Hair"]]
HAIR_UV = None
if hairs:
    hc = np.array([fcol(f) for f in hairs]); hm = np.median(hc, axis=0)
    hb = hairs[int(np.argmin(np.linalg.norm(hc - hm, axis=1)))]
    HAIR_UV = sum((l[uvl].uv for l in hb.loops), Vector((0, 0))) / len(hb.loops)
def set_piece(f, nm):
    f[pcl] = P[nm]
    if nm == "Body":
        for l in f.loops: l[uvl].uv = SKIN_UV
    elif nm == "Hair" and HAIR_UV is not None:
        for l in f.loops: l[uvl].uv = HAIR_UV

def bisect(faces, co, no):
    faces = [f for f in faces if f.is_valid]
    if not faces: return
    geom = list(set([e for f in faces for e in f.edges] + faces + [v for f in faces for v in f.verts]))
    bmesh.ops.bisect_plane(bm, geom=geom, dist=1e-6, plane_co=Vector(co), plane_no=Vector(no))
    bm.faces.ensure_lookup_table()

# ---- 1. the shell's lower edge
hel = [f for f in bm.faces if f[pcl] == P["Helmet"]]
ang, zs, ys = [], [], []
for f in hel:
    for v in f.verts:
        o = off(v.co); ang.append(np.arctan2(o[0], o[1])); zs.append(o[2]); ys.append(o[1])
ang, zs, ys = np.array(ang), np.array(zs), np.array(ys)
bins = np.linspace(-np.pi, np.pi, 33); py, pz = [], []
for i in range(32):
    m = (ang >= bins[i]) & (ang < bins[i + 1])
    if m.sum() < 5: continue
    zz = zs[m]; lo = np.percentile(zz, 3); k = np.argmin(np.abs(zz - lo))
    py.append(ys[m][k]); pz.append(lo)
A = np.c_[np.ones(len(py)), py]; (a0, a1), *_ = np.linalg.lstsq(A, np.array(pz), rcond=None)
RIM_UP = float(os.environ.get("RIM_UP", "0.004"))
a0 += RIM_UP                          # (a little up: the plane cuts through the shell's lip, not under it)
BAND = float(os.environ.get("BAND", "0.010"))
rimz = lambda y: a0 + a1 * y          # offset z of the shell's edge at offset y (a plane: only for its bisect)
NA = 96
_hv0 = np.array([off(v.co) for f in hel for v in f.verts])
_ha0 = np.arctan2(_hv0[:, 0], _hv0[:, 1])
EDGE_A = np.linspace(-np.pi, np.pi, NA, endpoint=False); EDGE_Z = np.zeros(NA)
for i, a in enumerate(EDGE_A):
    d = np.abs((_ha0 - a + np.pi) % (2 * np.pi) - np.pi); m = d < 2 * np.pi / NA * 1.5
    hr_ = np.hypot(_hv0[m, 0], _hv0[m, 1]); w = hr_ > 0.9 * hr_.max()      # (the shell's wide lip, not bits hanging in)
    z = _hv0[m, 2][w]; EDGE_Z[i] = np.median(z[z < z.min() + 0.008])
EDGE_Z = np.array([np.mean(np.take(EDGE_Z, range(i - 3, i + 4), mode='wrap')) for i in range(NA)])
def rz(o):
    i = int(round((np.arctan2(o[0], o[1]) + np.pi) / (2 * np.pi) * NA)) % NA
    return EDGE_Z[i] + RIM_UP
report["rim_plane"] = [float(a0), float(a1)]
print("RIM plane z = %.4f + %.3f y" % (a0, a1))
# the plane's normal (in offset coords z - a1 y = a0): (0, -a1, 1)
nrm = np.array([0.0, -a1, 1.0]); nrm /= np.linalg.norm(nrm)
pco = C + np.array([0, 0, a0]); pco2 = C + np.array([0, 0, a0 - BAND])
def above(c, d=0.0):
    o = off(c); return o[2] - rz(o) > d
if who == "f" and os.environ.get("KEEP_OLD", "") == "":
    # her own helmet's straps / lining / brim (kept by kit_tidy when it swapped in the man's helmet): all below the new
    # shell's edge, sticking out round her head as black and white flakes
    hd = [f for f in bm.faces if f[pcl] in (P["Body"], P["Hair"]) and -0.14 < off(f.calc_center_median())[2] < 0.08]
    hU = []; hR = []
    for f in hd:
        d = off(f.calc_center_median()); r = np.linalg.norm(d); hU.append(d / r); hR.append(r)
    hR = np.array(hR); hk = KDTree(len(hd))
    for i, u in enumerate(hU): hk.insert(Vector(u), i)
    hk.balance()
    def sticks_out(f):
        d = off(f.calc_center_median()); r = np.linalg.norm(d)
        nb = [j for (_, j, _) in hk.find_range(Vector(d / r), 0.12)]
        return (not nb) or r > hR[nb].max() + 0.006
    # the shell's rim radius (top view) by direction, from the man's helmet she now wears
    _hr = [(np.arctan2(off(v.co)[0], off(v.co)[1]), np.hypot(off(v.co)[0], off(v.co)[1])) for f in bm.faces if f[pcl] == P["Helmet"]
           for v in f.verts if off(v.co)[2] - rz(off(v.co)) < 0.02]
    _ha = np.array([h[0] for h in _hr]); _hrr = np.array([h[1] for h in _hr])
    def rim_r0(a):
        d = np.abs((_ha - a + np.pi) % (2 * np.pi) - np.pi); m = d < 0.15
        return _hrr[m].max() if m.any() else 1.0
    def zone(f, lo=-0.035, hi=0.0):
        o = off(f.calc_center_median()); dz = o[2] - rz(o); return lo < dz < hi
    def past_rim(f):
        o = off(f.calc_center_median())
        if abs(o[0]) > 0.11 and o[2] - rz(o) < -0.012: return False      # (the tops of her ears)
        return np.hypot(o[0], o[1]) > rim_r0(np.arctan2(o[0], o[1])) + 0.004
    old_s = [f for f in bm.faces if f[pcl] == P["Straps"] and zone(f, -0.016, 0.0) and sticks_out(f)]
    _hv = [v.co.copy() for f in bm.faces if f[pcl] == P["Helmet"] for v in f.verts]
    _hk = KDTree(len(_hv))
    for i, v in enumerate(_hv): _hk.insert(v, i)
    _hk.balance()
    def off_shell(f):
        return _hk.find(f.calc_center_median())[2] > 0.006
    old_s += [f for f in bm.faces if f[pcl] not in (P["Glasses"], P["Helmet"]) and zone(f, -0.03, 0.045) and past_rim(f) and off_shell(f)]
    old_s += [f for f in bm.faces if f[pcl] == P["Glasses"] and (off(f.calc_center_median())[1] > 0.04 or
              (abs(off(f.calc_center_median())[0]) < 0.09 and off(f.calc_center_median())[1] > -0.05))]
    old_s += [f for f in bm.faces if f[pcl] == P["Hair"] and off(f.calc_center_median())[1] < -0.12]
    old_s = list({f.index: f for f in old_s}.values())
    bmesh.ops.delete(bm, geom=old_s, context='FACES')
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
    bm.faces.ensure_lookup_table()
    report["old_helmet_faces_removed"] = len(old_s); print("OLD helmet faces removed", len(old_s))
grp = [f for f in bm.faces if f[pcl] in (P["Helmet"], P["Straps"]) and off(f.calc_center_median())[2] > rz(off(f.calc_center_median())) - BAND - 0.03]
pass
grp = [f for f in bm.faces if f[pcl] in (P["Helmet"], P["Straps"]) and off(f.calc_center_median())[2] > rz(off(f.calc_center_median())) - BAND - 0.03]
pass
# shell radius by direction (outer shell = the furthest helmet face from the centre in that direction)
CH = C + np.array([0, 0, a0])         # the middle of the rim
shell = [f for f in bm.faces if f[pcl] in (P["Helmet"], P["Straps"]) and above(f.calc_center_median(), 0.0)]
U = []; R = []
for f in shell:
    d = np.array(f.calc_center_median()[:]) - CH; r = np.linalg.norm(d); U.append(d / r); R.append(r)
U = np.array(U); R = np.array(R)
kd = KDTree(len(shell))
for i, u in enumerate(U): kd.insert(Vector(u), i)
kd.balance()
RECESS = float(os.environ.get("RECESS", "0.007"))
LIP = float(os.environ.get("LIP", "0.015"))   # (the shell's lip: always shell, its inside looked like ragged vents)
# the outer shell as it was (Helmet piece only): a strap face further out than that sticks out
rmax_h = np.zeros(len(shell)); rmax_all = np.zeros(len(shell))
isH = np.array([f[pcl] == P["Helmet"] for f in shell])
for i, u in enumerate(U):
    nb = [j for (_, j, _) in kd.find_range(Vector(u), 0.10)]
    rmax_all[i] = R[nb].max()
    hh = [j for j in nb if isH[j]]
    rmax_h[i] = R[hh].max() if hh else R[nb].max()
n_vent = n_out = n_shell = 0
dead = []
for i, f in enumerate(shell):
    if not isH[i] and R[i] > rmax_h[i] + 0.004:
        dead.append(f); n_out += 1                       # (sticks out past the shell: the woman's old helmet)
    elif R[i] < rmax_h[i] - RECESS and off(f.calc_center_median())[2] > rz(off(f.calc_center_median())) + LIP:
        f[pcl] = P["Straps"]; n_vent += 1                # (a vent's wall or the lining)
    else:
        f[pcl] = P["Helmet"]; n_shell += 1
# specks: vent pieces under VENT_MIN2 faces (left over from the old painted vents) go back to shell
VENT_MIN2 = int(os.environ.get("VENT_MIN2", "15"))
vset = {f.index for f in shell if f.is_valid and f[pcl] == P["Straps"] and f not in dead}
seen = set(); n_speck = 0
fidx = {f.index: f for f in shell}
for f in shell:
    if f.index not in vset or f.index in seen: continue
    comp, stack = [], [f]; seen.add(f.index)
    while stack:
        g = stack.pop(); comp.append(g)
        for e in g.edges:
            for h in e.link_faces:
                if h.index in vset and h.index not in seen:
                    seen.add(h.index); stack.append(h)
    if len(comp) < VENT_MIN2:
        for g in comp: g[pcl] = P["Helmet"]; n_speck += 1
print("SHELL %d, vent walls %d, sticking out %d, specks back to shell %d" % (n_shell, n_vent, n_out, n_speck))
report["shell"] = [n_shell, n_vent, n_out]
# the band under the shell: helmet / strap faces between the plane and BAND below it -> Straps; past the shell's rim
# radius there (horizontal, by direction) -> removed
rim_r = {}
for f in shell:
    if isH[shell.index(f)] if False else False: pass
hr = [(np.arctan2(*(off(v.co)[[0, 1]])), np.hypot(*off(v.co)[[0, 1]])) for f in hel if f.is_valid for v in f.verts if off(v.co)[2] - rz(off(v.co)) < 0.02]
hb_a = np.array([h[0] for h in hr]); hb_r = np.array([h[1] for h in hr])
def rim_radius(a):
    d = np.abs((hb_a - a + np.pi) % (2 * np.pi) - np.pi); m = d < 0.2
    return hb_r[m].max() if m.any() else 1.0
n_band = n_bdead = 0
for f in list(bm.faces):
    if f[pcl] not in (P["Helmet"], P["Straps"]): continue
    o = off(f.calc_center_median()); dz = o[2] - rz(o)
    if -BAND < dz <= 0:
        if np.hypot(o[0], o[1]) > rim_radius(np.arctan2(o[0], o[1])) + 0.003:
            dead.append(f); n_bdead += 1
        else:
            f[pcl] = P["Straps"]; n_band += 1
    elif dz <= -BAND and f[pcl] == P["Helmet"]:
        f[pcl] = P["Straps"]                              # (the shell never reaches below the band; handled with straps)
print("BAND %d faces, %d past the rim removed" % (n_band, n_bdead))
report["band"] = [n_band, n_bdead]
dead = list({f.index: f for f in dead if f.is_valid}.values())
bmesh.ops.delete(bm, geom=dead, context='FACES')
bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
bm.faces.ensure_lookup_table()

# ---- 1b. a clean band under the shell (owner: "nice clean straps"; the lining under the shell was ragged teeth and, on the
# woman, gone): a new ring of faces following the shell's lower edge all round, from just outside the lip down BAND2
# and in towards the head, dark (Straps), on the Head bone; ragged bits outside it are removed
BAND2 = float(os.environ.get("BAND2", "0.013"))
BTOP = float(os.environ.get("BAND_TOP", "0.009"))   # (over the lip's ragged bottom)
NA = 96
BIN = float(os.environ.get('BAND_IN', '0.007'))
hvs = np.array([off(v.co) for f in bm.faces if f[pcl] == P["Helmet"] for v in f.verts])
ha = np.arctan2(hvs[:, 0], hvs[:, 1]); hrad = np.hypot(hvs[:, 0], hvs[:, 1])
angs = np.linspace(-np.pi, np.pi, NA, endpoint=False)
bz = np.zeros(NA); br = np.zeros(NA)
for i, a in enumerate(angs):
    d = np.abs((ha - a + np.pi) % (2 * np.pi) - np.pi); m = d < 2 * np.pi / NA * 1.5
    w = hrad[m] > 0.9 * hrad[m].max()
    z = hvs[m, 2][w]; lo = z.min(); low = z < lo + 0.008
    bz[i] = np.median(z[low]); br[i] = np.percentile(hrad[m][w][low], 80)
def circ_smooth(x, w=3):
    return np.array([np.mean(np.take(x, range(i - w, i + w + 1), mode='wrap')) for i in range(len(x))])
bz = circ_smooth(bz); br = circ_smooth(br)
for i in range(0, NA, 12): print('RINGPT a %.2f z %.4f r %.4f' % (angs[i], bz[i], br[i]))
dl = bm.verts.layers.deform.verify()
gi = ob.vertex_groups["Head"].index if "Head" in ob.vertex_groups else ob.vertex_groups.new(name="Head").index
hdv = np.array([off(v.co) for f in bm.faces if f[pcl] in [P[k] for k in ("Body", "Hair", "Glasses") if k in P] for v in f.verts])
hda = np.arctan2(hdv[:, 0], hdv[:, 1]); hdr = np.hypot(hdv[:, 0], hdv[:, 1])
bin_r = np.zeros(NA)
for i, a in enumerate(angs):
    d = np.abs((hda - a + np.pi) % (2 * np.pi) - np.pi); m = (d < 2 * np.pi / NA * 1.5) & (np.abs(hdv[:, 2] - (bz[i] - BAND2)) < 0.008)
    bin_r[i] = min(br[i] - BIN, (hdr[m].max() + 0.002) if m.any() else br[i] - BIN)
bin_r = circ_smooth(bin_r)
ring = []
for i, a in enumerate(angs):
    sa, ca = np.sin(a), np.cos(a)
    top = C + np.array([(br[i] + 0.002) * sa, (br[i] + 0.002) * ca, bz[i] + BTOP])
    bot = C + np.array([bin_r[i] * sa, bin_r[i] * ca, bz[i] - BAND2])
    vs = [bm.verts.new(Vector(p_)) for p_ in (top, bot, top, bot)]       # (a second copy for the back side)
    for v in vs: v[dl][gi] = 1.0
    ring.append(vs)
nb_new = 0
for i in range(NA):
    (t0, b0, u0, c0), (t1, b1, u1, c1) = ring[i], ring[(i + 1) % NA]
    for q in ((t0, b0, b1, t1), (u0, u1, c1, c0)):          # (both sides: it is seen from below as well)
        f = bm.faces.new(q); f[pcl] = P["Band"]; nb_new += 1
        for l in f.loops: l[uvl].uv = SKIN_UV
bm.faces.ensure_lookup_table(); bm.normal_update()
def band_r(a, z):
    i = int(round((a + np.pi) / (2 * np.pi) * NA)) % NA
    t = np.clip((bz[i] + BTOP - z) / (BTOP + BAND2), 0, 1)
    return (br[i] + 0.002) * (1 - t) + bin_r[i] * t, bz[i]
ring_f = set(f.index for f in bm.faces[-nb_new:])
gone = []
for f in bm.faces:
    if f.index in ring_f or f[pcl] not in ([P["Helmet"], P["Straps"]] + ([P["Hair"]] if "Hair" in P else [])): continue
    o = off(f.calc_center_median()); a = np.arctan2(o[0], o[1]); r = np.hypot(o[0], o[1]); rb, zt = band_r(a, o[2])
    if zt - BAND2 < o[2] < zt + BTOP and r > rb + (0.001 if f[pcl] == P.get("Hair", -1) else -0.003):
        if f[pcl] == P["Helmet"] and o[2] > zt + BTOP - 0.001: continue
        gone.append(f)
bmesh.ops.delete(bm, geom=gone, context='FACES')
bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
bm.faces.ensure_lookup_table()
report["band_ring"] = [nb_new, len(gone)]; print("BAND RING %d faces, %d ragged removed" % (nb_new, len(gone)))

# ---- 2. straps: the old ragged ones below the band become skin / hair
n_old = 0
for f in bm.faces:
    if f[pcl] != P["Straps"]: continue
    o = off(f.calc_center_median())
    if o[2] - rz(o) > -BAND - 1e-4: continue
    if o[1] > 0.03 and o[2] > -0.07:          # behind the ears: the man's short hair stays (dark); her hair
        if who == "f": set_piece(f, "Hair")
    else:
        set_piece(f, "Body")
    n_old += 1
report["old_strap_faces"] = n_old
# woman: hair on her face and neck -> skin (the fringe above the glasses and the hair behind the ears stay)
if who == "f":
    nh = 0
    for f in bm.faces:
        if f[pcl] != P["Hair"]: continue
        o = off(f.calc_center_median())
        if (o[1] < 0.03 and o[2] < 0.045) or (o[1] < -0.02 and o[2] < 0.06 and abs(o[0]) > 0.075):
            set_piece(f, "Body"); nh += 1
    report["hair_to_skin"] = nh; print("HAIR -> skin", nh)
# the new straps: segments in the side view (offset y, z), width SW
SEG = {"m": {"F": ((-0.050, 0.075), (-0.002, -0.050)), "R": ((0.068, 0.055), (-0.002, -0.050)),
             "C": ((-0.002, -0.050), (-0.095, -0.112))},
       "f": {"F": ((-0.045, 0.065), (0.000, -0.042)), "R": ((0.060, 0.055), (0.000, -0.042)),
             "C": ((0.000, -0.042), (-0.060, -0.092))}}[who]
SW = float(os.environ.get("STRAP_W", "0.013"))
def seg_planes(a, b):
    a = np.array(a); b = np.array(b); t = (b - a) / np.linalg.norm(b - a); n = np.array([-t[1], t[0]])
    return a, b, t, n
def in_seg(o, a, b, t, n, w):
    q = np.array([o[1], o[2]]) - a; along = q @ t; L = np.linalg.norm(b - a)
    return -w * 0.5 <= along <= L + w * 0.5 and abs(q @ n) <= w / 2
cand_pc = [P["Body"], P["Straps"]] + ([P["Hair"]] if "Hair" in P else []) + [P["Jersey"]]
def cand(f, key):
    if f[pcl] not in cand_pc: return False
    c = f.calc_center_median(); o = off(c)
    if o[2] - rz(o) > -BAND + 1e-4: return False
    if key != "C" and abs(o[0]) < 0.045: return False
    return True
n_strap = 0
for key, (a, b) in SEG.items():
    a_, b_, t, n = seg_planes(a, b)
    for sgn in (1, -1):
        fs = [f for f in bm.faces if cand(f, key) and abs((np.array([off(f.calc_center_median())[1], off(f.calc_center_median())[2]]) - a_) @ n) < SW]
        # a plane through the side-view line: normal (0, n_y, n_z) in offset coords; point = a + n * w/2
        pt = a_ + n * SW / 2 * sgn
        bisect(fs, C + np.array([0, pt[0], pt[1]]), (0, n[0], n[1]))
    for f in bm.faces:
        if cand(f, key) and in_seg(off(f.calc_center_median()), a_, b_, t, n, SW):
            f[pcl] = P["Straps"]; n_strap += 1
report["strap_faces"] = n_strap; print("STRAPS", n_strap)
# the hair: everything behind the rear strap, above a level hairline, between the ears (a clean edge on every side)
HAIRLINE = {"m": -0.085, "f": -0.090}[who]
HAIR = "Hair" if who == "f" else "Straps"
ra, rb, rt, rn = seg_planes(*SEG["R"])
def behind(o):
    return (np.array([o[1], o[2]]) - ra) @ rn > SW / 2
def hair_zone(o):
    return behind(o) and o[2] > HAIRLINE and (abs(o[0]) < 0.10 or o[1] > 0.06) and o[2] - rz(o) < -BAND
def pony(o):
    return who == "f" and o[1] > 0.08 and o[2] < -0.03
hfs = [f for f in bm.faces if f[pcl] in cand_pc and f[pcl] != P["Jersey"] and off(f.calc_center_median())[2] - rz(off(f.calc_center_median())) < -BAND]
bisect([f for f in hfs if abs(off(f.calc_center_median())[2] - HAIRLINE) < 0.02], C + np.array([0, 0, HAIRLINE]), (0, 0, 1))
n_h = n_s = 0
for f in bm.faces:
    if f[pcl] not in cand_pc or f[pcl] == P["Jersey"]: continue
    o = off(f.calc_center_median())
    if o[2] - rz(o) >= -BAND: continue
    is_strap = f[pcl] == P["Straps"] and any(in_seg(o, *seg_planes(a, b)[:2], *seg_planes(a, b)[2:], SW * 1.01) for a, b in SEG.values())
    if is_strap: continue
    if hair_zone(o) or pony(o):
        if f[pcl] != P[HAIR]: set_piece(f, HAIR); n_h += 1
    elif f[pcl] == P[HAIR] and not (who == "f" and o[2] > 0.0 and o[1] < -0.02 and abs(o[0]) < 0.07):     # (her fringe stays)
        set_piece(f, "Body"); n_s += 1
report["hair_zone"] = [n_h, n_s]; print("HAIR zone +%d, -> skin %d" % (n_h, n_s))

# ---- 3. the ponytail thinner (woman): hair below the head and behind it pulled towards its own middle line
if who == "f":
    PK = float(os.environ.get("PONY_K", "0.35"))
    hv = {v for f in bm.faces if f[pcl] == P["Hair"] for v in f.verts}
    pv = [v for v in hv if off(v.co)[1] > 0.06 and off(v.co)[2] < 0.0]
    if pv:
        Z = np.array([off(v.co)[2] for v in pv]); XY = np.array([off(v.co)[[0, 1]] for v in pv])
        moved = 0
        for v, z, xy in zip(pv, Z, XY):
            m = np.abs(Z - z) < 0.015; mid = XY[m].mean(0)
            k = 1 - (1 - PK) * float(np.clip((-z - 0.0) / 0.04, 0, 1))
            if k < 1:
                nxy = mid + (xy - mid) * k
                v.co.x = nxy[0] + C[0]; v.co.y = nxy[1] + C[1]; moved += 1
        report["pony_verts"] = moved; print("PONYTAIL verts", moved)

# ---- 4. the collar: a clean line, higher at the back
COL = {"m": ((-0.07, -0.118), (0.08, -0.078)), "f": ((-0.06, -0.108), (0.06, -0.094))}[who]
(cy0, cz0), (cy1, cz1) = COL; cs = (cz1 - cz0) / (cy1 - cy0)
colz = lambda y: cz0 + cs * (y - cy0)
nc = np.array([0.0, -cs, 1.0]); nc /= np.linalg.norm(nc)
def neck(f):
    o = off(f.calc_center_median()); return f[pcl] in (P["Jersey"], P["Body"]) and abs(o[0]) < 0.095 and -0.20 < o[2] < -0.03 and -0.14 < o[1] < 0.14
bisect([f for f in bm.faces if neck(f)], C + np.array([0, 0, colz(0)]), nc)
nj = nb_ = 0
for f in bm.faces:
    if not neck(f): continue
    o = off(f.calc_center_median())
    if o[2] > colz(o[1]):
        if f[pcl] == P["Jersey"]: set_piece(f, "Body"); nj += 1
    else:
        if f[pcl] == P["Body"]: f[pcl] = P["Jersey"]; nb_ += 1
report["collar"] = [nj, nb_]; print("COLLAR jersey->skin %d, skin->jersey %d" % (nj, nb_))

for f in bm.faces:
    if f[pcl] == P["Band"]: f[pcl] = P["Straps"]
# ---- 5. the collar follows the neck (owner, 6 Dec 2026: "Womens neck has random square section sticking out"): in the riding
# pose the head lifts and the neck skin goes with it while the jersey's collar stayed with the chest, so it stood out under the
# chin as a box. The collar's vertices take the weights of the nearest neck skin, fully at its top, fading out COLLAR_FADE down.
COLLAR_TOP = {"m": -0.075, "f": -0.094}[who]; COLLAR_FADE = float(os.environ.get("COLLAR_FADE", "0.06"))
dl = bm.verts.layers.deform.verify()
nk = [v for v in {v for f in bm.faces if f[pcl] == P["Body"] for v in f.verts}
      if -0.16 < off(v.co)[2] < -0.02 and abs(off(v.co)[0]) < 0.1 and abs(off(v.co)[1]) < 0.12]
nkk = KDTree(len(nk))
for i, v in enumerate(nk): nkk.insert(v.co, i)
nkk.balance()
jv = [v for v in {v for f in bm.faces if f[pcl] == P["Jersey"] for v in f.verts}
      if off(v.co)[2] > COLLAR_TOP - 0.03 - COLLAR_FADE and abs(off(v.co)[0]) < 0.11 and abs(off(v.co)[1]) < 0.13]
n_cw = 0
for v in jv:
    o = off(v.co); t = float(np.clip((o[2] - (COLLAR_TOP - 0.03 - COLLAR_FADE)) / COLLAR_FADE, 0, 1))
    if t <= 0: continue
    _, j, _ = nkk.find(v.co); src = dict(nk[j][dl]); own = dict(v[dl])
    w = {k: (1 - t) * own.get(k, 0.0) + t * src.get(k, 0.0) for k in set(own) | set(src)}
    tot = sum(w.values())
    v[dl].clear()
    for k, x in w.items():
        if x > 1e-4: v[dl][k] = x / tot
    n_cw += 1
report["collar_weights"] = n_cw; print("COLLAR verts following the neck", n_cw)
# ---- 5b. (owner: "Remove the lumpy bit" ... "On her neck", with a picture: the jersey collar sticking out in front of her throat
# like a wedge). Her throat and collar front were weighted wholly to Head down to z -0.125, then jumped to the shoulders: when the
# head lifts in the riding pose that whole block swung forward. Now the front of the neck (skin and jersey) ramps smoothly from
# Head under the chin (RAMP_TOP) through Neck to the shoulders' own weights at RAMP_BOT, fading back to its own weights round
# the sides towards the back.
RAMP = os.environ.get("NECK_RAMP", "1") == "1" and who == "f"
n_ramp = 0
if RAMP:
    RAMP_TOP, RAMP_BOT = -0.088, -0.165
    gidx = {g.name: g.index for g in ob.vertex_groups}
    iH, iN = gidx["Head"], gidx["Neck"]
    ref = [v for v in {v for f in bm.faces if f[pcl] == P["Jersey"] for v in f.verts}
           if RAMP_BOT - 0.008 < off(v.co)[2] < RAMP_BOT + 0.008 and abs(off(v.co)[0]) < 0.12 and off(v.co)[1] < 0.06]
    rk = KDTree(len(ref))
    for i, v in enumerate(ref): rk.insert(Vector((v.co.x, v.co.y, 0.0)), i)
    rk.balance()
    rw = [dict(v[dl]) for v in ref]
    for v in {v for f in bm.faces if f[pcl] in (P["Jersey"], P["Body"]) for v in f.verts}:
        o = off(v.co)
        if not (RAMP_BOT < o[2] < RAMP_TOP and abs(o[0]) < 0.11 and o[1] < 0.04): continue
        t = (o[2] - RAMP_BOT) / (RAMP_TOP - RAMP_BOT); t = t * t * (3 - 2 * t)        # 1 under the chin .. 0 at the bottom
        _, j, _ = rk.find(Vector((v.co.x, v.co.y, 0.0))); bot = rw[j]
        if t > 0.5:
            a = (t - 0.5) * 2; new = {iH: a, iN: 1 - a}
        else:
            a = t * 2; new = {k: (1 - a) * x for k, x in bot.items()}; new[iN] = new.get(iN, 0.0) + a
        f_ = float(np.clip((0.04 - o[1]) / 0.04, 0, 1)) * float(np.clip((0.11 - abs(o[0])) / 0.02, 0, 1))
        own = dict(v[dl])
        w = {k: f_ * new.get(k, 0.0) + (1 - f_) * own.get(k, 0.0) for k in set(own) | set(new)}
        tot = sum(w.values()); v[dl].clear()
        for k, x in w.items():
            if x > 1e-4: v[dl][k] = x / tot
        n_ramp += 1
report["neck_ramp"] = n_ramp; print("NECK weight ramp verts", n_ramp)
# (owner, next: "Remove the lumpy bit"): the collar's thickness still bulged out at the throat. The collar's vertices near the
# neck are pressed onto the neck skin (COLLAR_GAP outside it along the skin's normal), fully at the top, fading down.
COLLAR_GAP = float(os.environ.get("COLLAR_GAP", "0.003")); FLAT = os.environ.get("COLLAR_FLAT", "0") == "1"   # (tried; barely helped: off)
n_flat = 0
if FLAT:
    bm.normal_update()
    for v in jv:
        o = off(v.co); t = float(np.clip((o[2] - (COLLAR_TOP - 0.03 - COLLAR_FADE)) / COLLAR_FADE, 0, 1))
        if t <= 0: continue
        co, j, d = nkk.find(v.co)
        if d > 0.04: continue
        n = nk[j].normal
        target = nk[j].co + n * COLLAR_GAP
        if (v.co - nk[j].co).dot(n) > COLLAR_GAP:            # (only pull in what stands out, never push out)
            v.co = v.co.lerp(target, t); n_flat += 1
report["collar_flat"] = n_flat; print("COLLAR verts pressed onto the neck", n_flat)
# ---- 6. (owner: "Remove the lumpy bit" ... "On her neck"): ragged spikes of skin hung under her chin and jaw (left over from
# the old chin strap and the cuts). The skin (and the collar edge) under the chin is smoothed: points that share a position
# move together, NECK_ITERS rounds of moving halfway to their neighbours' mean, fading out at the zone's edges.
# The lump itself was the chin's square bottom front corner (rest y -0.115..-0.065, z -0.09..-0.06): in the riding pose the head
# tips back and that corner points forward and down. It is rounded off in the side view: skin past a quarter circle of CHIN_R
# inside the corner goes onto the circle (full across the chin, fading out towards the jaw's sides).
CHIN_R = float(os.environ.get("CHIN_R", "0")) if who == "f" else 0.0
n_chin = 0
if CHIN_R > 0:
    cy, cz = -0.114 + CHIN_R, -0.086 + CHIN_R
    for v in {v for f in bm.faces if f[pcl] == P["Body"] for v in f.verts}:
        o = off(v.co)
        if not (o[1] < cy and cz > o[2] > -0.12 and abs(o[0]) < 0.095): continue
        d = np.hypot(o[1] - cy, o[2] - cz)
        if d <= CHIN_R: continue
        t = float(np.clip((0.095 - abs(o[0])) / 0.03, 0, 1))
        k = 1 - t * (1 - CHIN_R / d)
        v.co.y = C[1] + cy + (o[1] - cy) * k; v.co.z = C[2] + cz + (o[2] - cz) * k
        n_chin += 1
report["chin_round"] = n_chin; print("CHIN corner points rounded", n_chin)
NECK_ITERS = int(os.environ.get("NECK_ITERS", "0")) if who == "f" else 0
n_sm = 0
if NECK_ITERS:
    from collections import defaultdict
    def nzone(o):          # 1 inside the zone under the chin, fading to 0 over 1.5 cm at its edges
        a = np.clip((0.095 - abs(o[0])) / 0.015, 0, 1); b = np.clip((o[2] + 0.125) / 0.015, 0, 1)
        c = np.clip((-0.035 - o[2]) / 0.015, 0, 1); d = np.clip((0.03 - o[1]) / 0.015, 0, 1)
        return float(a * b * c * d)
    grp = defaultdict(list)
    for f in bm.faces:
        if f[pcl] not in (P["Body"], P["Jersey"]): continue
        for v in f.verts:
            grp[tuple(np.round(np.array(v.co) / 2e-4).astype(int))].append(v)
    grp = {k: list({id(v): v for v in vs}.values()) for k, vs in grp.items()}
    kof = {id(v): k for k, vs in grp.items() for v in vs}
    w = {k: nzone(off(vs[0].co)) for k, vs in grp.items()}
    keys = [k for k in grp if w[k] > 0]
    nbr = {k: set() for k in keys}
    for k in keys:
        for v in grp[k]:
            for e in v.link_edges:
                j = kof.get(id(e.other_vert(v)))
                if j is not None and j != k: nbr[k].add(j)
    pos = {k: np.array(grp[k][0].co) for k in grp}
    for it in range(NECK_ITERS):
        new = {}
        for k in keys:
            if not nbr[k]: continue
            m = np.mean([pos[j] for j in nbr[k]], 0)
            new[k] = pos[k] + 0.5 * w[k] * (m - pos[k])
        pos.update(new)
    for k in keys:
        for v in grp[k]: v.co = Vector(pos[k])
        n_sm += 1
report["neck_smooth"] = n_sm; print("NECK smoothed points", n_sm)
n_plain = 0
for f in bm.faces:
    if f[pcl] != P["Body"]: continue
    o = off(f.calc_center_median())
    if o[2] < -0.14 or o[2] > 0.12 or abs(o[0]) > 0.16 or abs(o[1]) > 0.2: continue
    if o[1] < -0.09 and abs(o[0]) < 0.035 and -0.08 < o[2] < -0.02: continue      # (the mouth)
    for l in f.loops: l[uvl].uv = SKIN_UV
    n_plain += 1
report["head_plain_skin"] = n_plain; print("HEAD plain skin", n_plain)
bm.to_mesh(me); bm.free()
me.normals_split_custom_set_from_vertices([v.normal[:] for v in me.vertices])
vals = np.empty(len(me.polygons), np.int32); me.attributes["pc"].data.foreach_get("value", vals)
objs = {}
for i, nm in enumerate(NAMES):
    sel = vals == i
    if not sel.any(): continue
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
    o.name = nm; o.data.name = nm; o.parent = arm
    if not any(m.type == 'ARMATURE' for m in o.modifiers):
        m = o.modifiers.new("Armature", 'ARMATURE'); m.object = arm
report["pieces"] = {nm: len(o.data.polygons) for nm, o in objs.items()}
print("PIECES OUT", report["pieces"])
json.dump(report, open(rep, "w"), indent=1)
bpy.ops.object.select_all(action='SELECT')
bpy.ops.export_scene.gltf(filepath=out, export_format='GLB', export_animations=True, export_skins=True,
                          export_yup=True, export_apply=False, export_image_format='AUTO')
print("EXPORTED", out)
