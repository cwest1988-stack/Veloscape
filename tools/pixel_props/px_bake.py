"""Blender: px_bake.py -- <in.glb> <out.glb> <real_size_m> [axis=height|long] [ppm=48] [colours=16] [tris=0] [maxtex=512]
A Meshy model -> HD-2D pixel-art model: joined, optionally decimated, scaled to real metres (standing on z 0, centred),
re-unwrapped on an even texel grid, its colours baked onto that grid at <ppm> texels per metre, cut to <colours> colours.
Writes out.glb (texture embedded) and prints PXJSON {...} (px_texels, size, tris)."""
import bpy, bmesh, sys, math, json, os
import numpy as np
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
src, dst, real = a[0], a[1], float(a[2])
opt = dict(x.split("=", 1) for x in a[3:] if "=" in x)
axis = opt.get("axis", "height"); ppm = float(opt.get("ppm", 48)); K = int(opt.get("colours", 16))
tris_t = int(opt.get("tris", 0)); rot = float(opt.get("rot", 0)); stretch = [float(x) for x in opt.get("stretch", "1,1,1").split(",")]; maxtex = int(opt.get("maxtex", 512)); sat = float(opt.get("sat", 1.12)); con = float(opt.get("con", 1.08))
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
bpy.ops.object.select_all(action="DESELECT")
for o in objs: o.select_set(True)
bpy.context.view_layer.objects.active = objs[0]
if len(objs) > 1: bpy.ops.object.join()
ob = bpy.context.view_layer.objects.active
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
me = ob.data
# scale to real size, stand on z = 0, centred in x / y
vs = np.array([v.co[:] for v in me.vertices])
mn, mx = vs.min(0), vs.max(0)
ext = mx - mn
ref = ext[2] if axis == "height" else max(ext[0], ext[1])
k = real / ref
ctr = (mn + mx) / 2
cr, sr = math.cos(math.radians(rot)), math.sin(math.radians(rot))
for v in me.vertices:
    x, y = (v.co.x - ctr[0]) * k, (v.co.y - ctr[1]) * k
    v.co = Vector(((x * cr - y * sr) * stretch[0], (x * sr + y * cr) * stretch[1], (v.co.z - mn[2]) * k * stretch[2]))
trim = float(opt.get("trim", 0))
if trim > 0:
    # Drop a base slab that sticks out: faces whose centre is below `trim` m AND outside the x / y bounds of
    # everything above it (+2 cm); then stand on z 0 and re-centre.
    up = np.array([v.co[:] for v in me.vertices if v.co.z > trim])
    lo, hi = up.min(0) - 0.02, up.max(0) + 0.02
    bm = bmesh.new(); bm.from_mesh(me)
    trimr = float(opt.get("trimr", 0))   # (a round footprint of this radius about the middle instead of the box above)
    if trimr > 0:
        kill = [f for f in bm.faces if f.calc_center_median().z < trim and (f.calc_center_median().xy - Vector(((lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2))).length > trimr]
    else:
        kill = [f for f in bm.faces if f.calc_center_median().z < trim and not (lo[0] <= f.calc_center_median().x <= hi[0] and lo[1] <= f.calc_center_median().y <= hi[1])]
    bmesh.ops.delete(bm, geom=kill, context="FACES")
    bm.to_mesh(me); bm.free()
    vs2 = np.array([v.co[:] for v in me.vertices]); mn2, mx2 = vs2.min(0), vs2.max(0); c2 = (mn2 + mx2) / 2
    for v in me.vertices:
        v.co = Vector((v.co.x - c2[0], v.co.y - c2[1], v.co.z - mn2[2]))
    print("TRIM removed", len(kill), "faces; size now", (mx2 - mn2).round(3))
if opt.get("cropx"):
    # keep only faces whose centre lies between fractions a..b of the x extent (cut a model's own end posts off);
    # then re-centre in x / y and stand on z 0 again
    ca, cb = [float(t) for t in opt["cropx"].split(",")]
    vs3 = np.array([v.co[:] for v in me.vertices]); x0, x1 = vs3[:, 0].min(), vs3[:, 0].max()
    bm = bmesh.new(); bm.from_mesh(me)
    kill = [f for f in bm.faces if not (x0 + ca * (x1 - x0) <= f.calc_center_median().x <= x0 + cb * (x1 - x0))]
    bmesh.ops.delete(bm, geom=kill, context="FACES")
    bm.to_mesh(me); bm.free()
    vs3 = np.array([v.co[:] for v in me.vertices]); mn3, mx3 = vs3.min(0), vs3.max(0); c3 = (mn3 + mx3) / 2
    for v in me.vertices:
        v.co = Vector((v.co.x - c3[0], v.co.y - c3[1], v.co.z - mn3[2]))
    print("CROPX removed", len(kill), "faces; size now", (mx3 - mn3).round(3))
if opt.get("xwide"):
    # widen to W m along x, stretching only the middle: the outer fraction e at each end keeps its size (a gate's
    # stiles stay their width, only the bars get longer); done before the unwrap, so the texels stay square
    W, e = [float(t) for t in opt["xwide"].split(",")]
    vs4 = np.array([v.co[:] for v in me.vertices]); x0, x1 = vs4[:, 0].min(), vs4[:, 0].max(); w0 = x1 - x0
    a0, b0 = x0 + e * w0, x1 - e * w0
    km = (W - 2 * e * w0) / (b0 - a0)
    for v in me.vertices:
        x = v.co.x
        if x <= a0: nx = x - x0
        elif x >= b0: nx = e * w0 + (b0 - a0) * km + (x - b0)
        else: nx = e * w0 + (x - a0) * km
        v.co.x = nx - W / 2
    print("XWIDE", round(w0, 3), "->", W)
if opt.get("mirror") == "1":
    # mirror left-right (x), faces turned back so they still face out (a chevron for bends the other way)
    for v in me.vertices:
        v.co.x = -v.co.x
    bm = bmesh.new(); bm.from_mesh(me); bmesh.ops.reverse_faces(bm, faces=bm.faces[:]); bm.to_mesh(me); bm.free()
    print("MIRRORED")
if tris_t > 0:
    nt = sum(len(p.vertices) - 2 for p in me.polygons)
    if nt > tris_t:
        m = ob.modifiers.new("dec", "DECIMATE"); m.ratio = tris_t / nt
        bpy.ops.object.modifier_apply(modifier="dec")
# old texture
old_uv = me.uv_layers.active.name
mat = me.materials[0]
img_old = None
for n in mat.node_tree.nodes:
    if n.type == "TEX_IMAGE" and n.image: img_old = n.image
area = sum(p.area for p in me.polygons)

def bleed_old(me, uvname, im, erode=2, grow=40):
    """Fill everything outside the old UV islands (Meshy leaves it black) with the islands' edge colours, so baking
    across a seam never picks up black."""
    W, H = im.size
    pix = np.array(im.pixels[:], dtype=np.float32).reshape(H, W, 4)
    uvd = me.uv_layers[uvname].data
    mask = np.zeros((H, W), bool)
    for p in me.polygons:
        pts = np.array([uvd[i].uv[:] for i in p.loop_indices]) * np.array([W, H])
        for j in range(1, len(pts) - 1):
            a_, b_, c_ = pts[0], pts[j], pts[j + 1]
            x0 = max(int(np.floor(min(a_[0], b_[0], c_[0]))), 0); x1 = min(int(np.ceil(max(a_[0], b_[0], c_[0]))) + 1, W)
            y0 = max(int(np.floor(min(a_[1], b_[1], c_[1]))), 0); y1 = min(int(np.ceil(max(a_[1], b_[1], c_[1]))) + 1, H)
            if x1 <= x0 or y1 <= y0: continue
            xs, ys = np.meshgrid(np.arange(x0, x1) + 0.5, np.arange(y0, y1) + 0.5)
            d = (b_[1] - c_[1]) * (a_[0] - c_[0]) + (c_[0] - b_[0]) * (a_[1] - c_[1])
            if abs(d) < 1e-12: continue
            l1 = ((b_[1] - c_[1]) * (xs - c_[0]) + (c_[0] - b_[0]) * (ys - c_[1])) / d
            l2 = ((c_[1] - a_[1]) * (xs - c_[0]) + (a_[0] - c_[0]) * (ys - c_[1])) / d
            ins = (l1 >= 0) & (l2 >= 0) & (l1 + l2 <= 1)
            mask[y0:y1, x0:x1] |= ins
    for _ in range(erode):
        m = mask.copy()
        m[1:, :] &= mask[:-1, :]; m[:-1, :] &= mask[1:, :]; m[:, 1:] &= mask[:, :-1]; m[:, :-1] &= mask[:, 1:]
        mask = m
    rgb = pix[:, :, :3] * mask[..., None]
    wsum = mask.astype(np.float32)
    for _ in range(grow):
        if mask.all(): break
        acc = np.zeros_like(rgb); cnt = np.zeros_like(wsum)
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            acc += np.roll(np.roll(rgb, dy, 0), dx, 1); cnt += np.roll(np.roll(wsum, dy, 0), dx, 1)
        new = (~mask) & (cnt > 0)
        rgb[new] = acc[new] / cnt[new][:, None]
        mask = mask | new; wsum = mask.astype(np.float32)
    pix[:, :, :3] = rgb
    im.pixels[:] = pix.ravel()
bleed_old(me, old_uv, img_old)
# new UVs: smart project, even texel density, packed
uvn = me.uv_layers.new(name="px")
me.uv_layers.active = uvn
bpy.ops.object.mode_set(mode="EDIT")
bpy.ops.mesh.select_all(action="SELECT")
bpy.ops.uv.smart_project(angle_limit=math.radians(60), island_margin=0.0, area_weight=0.0, scale_to_bounds=False)
bpy.ops.uv.average_islands_scale()
bpy.ops.object.mode_set(mode="OBJECT")
need = area * ppm * ppm / 0.62
N = int(min(maxtex, max(48, math.ceil(math.sqrt(need) / 16.0) * 16)))
bpy.ops.object.mode_set(mode="EDIT")
bpy.ops.mesh.select_all(action="SELECT")
try:
    bpy.ops.uv.pack_islands(udim_source="CLOSEST_UDIM", rotate=True, margin_method="FRACTION", margin=2.0 / N)
except TypeError:
    bpy.ops.uv.pack_islands(rotate=True, margin=2.0 / N)
bpy.ops.object.mode_set(mode="OBJECT")
me = ob.data
uvd = me.uv_layers["px"].data
fill = 0.0
for p in me.polygons:
    pts = [uvd[i].uv for i in p.loop_indices]
    for j in range(1, len(pts) - 1):
        fill += abs((pts[j][0]-pts[0][0])*(pts[j+1][1]-pts[0][1]) - (pts[j+1][0]-pts[0][0])*(pts[j][1]-pts[0][1])) / 2
dens = N * math.sqrt(fill / area)
# bake: emission from the old texture (old UV) into a new N x N image on the px UV
img = bpy.data.images.new("px_tex", N, N, alpha=False)
nt = mat.node_tree
for n in list(nt.nodes):
    if n.type not in ("TEX_IMAGE", "OUTPUT_MATERIAL"): nt.nodes.remove(n)
tex_n = [n for n in nt.nodes if n.type == "TEX_IMAGE" and n.image == img_old][0]
uvmap = nt.nodes.new("ShaderNodeUVMap"); uvmap.uv_map = old_uv
nt.links.new(uvmap.outputs[0], tex_n.inputs[0])
tex_n.interpolation = "Closest"
em = nt.nodes.new("ShaderNodeEmission")
nt.links.new(tex_n.outputs[0], em.inputs[0])
outn = [n for n in nt.nodes if n.type == "OUTPUT_MATERIAL"][0]
nt.links.new(em.outputs[0], outn.inputs["Surface"])
tgt = nt.nodes.new("ShaderNodeTexImage"); tgt.image = img
for n in nt.nodes: n.select = False
tgt.select = True; nt.nodes.active = tgt
sc = bpy.context.scene
sc.render.engine = "CYCLES"; sc.cycles.device = "CPU"; sc.cycles.samples = 24
sc.render.bake.margin = 3; sc.render.bake.margin_type = "EXTEND"
ob.select_set(True); bpy.context.view_layer.objects.active = ob
bpy.ops.object.bake(type="EMIT")
px = np.array(img.pixels[:]).reshape(N, N, 4)[:, :, :3]
# colour: a little more contrast and colour, then k-means to K colours (in roughly perceptual space)
lin = np.clip(px, 0, 1)
srgb = np.where(lin <= 0.0031308, lin * 12.92, 1.055 * np.power(lin, 1 / 2.4) - 0.055)
lum = srgb @ np.array([0.299, 0.587, 0.114])
srgb = lum[..., None] + (srgb - lum[..., None]) * sat
srgb = np.clip((srgb - 0.5) * con + 0.5, 0, 1)
flat = srgb.reshape(-1, 3)
rng = np.random.default_rng(1)
# seed a centre in every hue that has a real patch of strong colour (a traffic light's small red / amber / green
# lenses were swallowed by the greys of the pole and housing), the rest at random
import colorsys
hsv = np.array([colorsys.rgb_to_hsv(*c) for c in flat[::max(1, len(flat) // 20000)]])
sub = flat[::max(1, len(flat) // 20000)]
seeds = []
for h0 in range(0, 360, 30):
    m = (hsv[:, 1] > 0.45) & (hsv[:, 2] > 0.25) & (((hsv[:, 0] * 360 - h0) % 360) < 30)
    if m.mean() > 0.002:
        seeds.append(sub[m].mean(0))
seeds = seeds[:K // 2]
cent = np.concatenate([np.array(seeds).reshape(-1, 3), flat[rng.choice(len(flat), K - len(seeds), replace=False)]], 0)
w = np.array([1.0, 1.25, 0.9])
for it in range(25):
    d = (((flat[:, None, :] - cent[None, :, :]) * w) ** 2).sum(-1)
    lab = d.argmin(1)
    for c in range(K):
        sel = flat[lab == c]
        if len(sel): cent[c] = sel.mean(0)
# swap=r.g.b:r.g.b[,...] (0-255 sRGB): set the palette colour nearest each first colour to the second
for sw in [x for x in opt.get("swap", "").split(",") if x]:
    # (both in the saved texture's colours; the palette here is one sRGB encoding further on, so encode them)
    a_, b_ = [np.array([float(v) for v in c.split(".")]) / 255.0 for c in sw.split(":")]
    a_, b_ = [np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(x, 1 / 2.4) - 0.055) for x in (a_, b_)]
    i_ = int(np.argmin(((cent - a_) ** 2).sum(1)))
    print("SWAP", (cent[i_] * 255).round(), "->", (b_ * 255).round())
    cent[i_] = b_
q = cent[lab].reshape(N, N, 3)
qlin = np.where(q <= 0.04045, q / 12.92, np.power((q + 0.055) / 1.055, 2.4))
out = np.concatenate([qlin, np.ones((N, N, 1))], -1)
img.pixels[:] = out.ravel()
img.filepath_raw = os.path.splitext(dst)[0] + ".png"; img.file_format = "PNG"; img.save()
img.pack()
# final material: Principled with the new texture on the px UV, old UV removed
for n in list(nt.nodes):
    if n.type != "OUTPUT_MATERIAL": nt.nodes.remove(n)
bs = nt.nodes.new("ShaderNodeBsdfPrincipled"); bs.inputs["Roughness"].default_value = 0.8
ti = nt.nodes.new("ShaderNodeTexImage"); ti.image = img; ti.interpolation = "Closest"
nt.links.new(ti.outputs[0], bs.inputs["Base Color"]); nt.links.new(bs.outputs[0], outn.inputs["Surface"])
me.uv_layers.remove(me.uv_layers[old_uv])
for im in list(bpy.data.images):
    if im != img: bpy.data.images.remove(im)
bpy.ops.object.select_all(action="DESELECT"); ob.select_set(True)
os.makedirs(os.path.dirname(dst), exist_ok=True)
bpy.ops.export_scene.gltf(filepath=dst, export_format="GLB", use_selection=True, export_image_format="AUTO")
vs = np.array([v.co[:] for v in me.vertices])
info = {"px_texels": N, "texels_per_m": round(dens, 1), "size_m": [round(float(x), 3) for x in (vs.max(0) - vs.min(0))],
        "tris": sum(len(p.vertices) - 2 for p in me.polygons), "colours": K}
print("PXJSON", json.dumps(info))
# Colour variants (5 Dec 2026): variants=green:115,blue:215[:value k[:saturation k]] -> <dst>_green.glb ... the palette's red colours
# (hue within 30 deg of red, saturation > 0.3) turned to that hue; everything else unchanged.
if opt.get("variants"):
    import colorsys
    for spec in opt["variants"].split(","):
        parts = spec.split(":"); vname, vhue = parts[0], parts[1]; vk = float(parts[2]) if len(parts) > 2 else 1.0
        vs_ = float(parts[3]) if len(parts) > 3 else 0.95   # saturation factor (0.05 = silver / white / black)
        c2 = cent.copy()
        for i, c in enumerate(c2):
            h, s_, v = colorsys.rgb_to_hsv(*c)
            if s_ > 0.3 and (h < 30 / 360 or h > 330 / 360):
                c2[i] = colorsys.hsv_to_rgb(float(vhue) / 360.0, min(1.0, s_ * vs_), min(1.0, v * vk))
        q2 = c2[lab].reshape(N, N, 3)
        q2lin = np.where(q2 <= 0.04045, q2 / 12.92, np.power((q2 + 0.055) / 1.055, 2.4))
        img.pixels[:] = np.concatenate([q2lin, np.ones((N, N, 1))], -1).ravel()
        img.pack()
        vd = os.path.splitext(dst)[0] + "_" + vname + ".glb"
        bpy.ops.export_scene.gltf(filepath=vd, export_format="GLB", use_selection=True, export_image_format="AUTO")
        print("VARIANT", vd)
