"""Blender: look.py -- <glb> <out_prefix> [size]: renders front / right / back / left / 3-4 views (texture shown flat),
prints bounds + triangles. Views are written as <prefix>_<i>.png."""
import bpy, sys, math
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
glb, out = a[0], a[1]
size = int(a[2]) if len(a) > 2 else 384
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=glb)
objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
mn = Vector((1e9,) * 3); mx = Vector((-1e9,) * 3); tris = 0
for o in objs:
    for c in o.bound_box:
        w = o.matrix_world @ Vector(c)
        mn = Vector(map(min, mn, w)); mx = Vector(map(max, mx, w))
    tris += sum(len(p.vertices) - 2 for p in o.data.polygons)
print("BOUNDS", tuple(round(v, 3) for v in mn), tuple(round(v, 3) for v in mx), "TRIS", tris)
for o in objs:
    for m in o.data.materials:
        if not m or not m.use_nodes: continue
        nt = m.node_tree; bs = nt.nodes.get("Principled BSDF")
        if not bs: continue
        lk = bs.inputs["Base Color"].links
        em = nt.nodes.new("ShaderNodeEmission"); outn = [n for n in nt.nodes if n.type == "OUTPUT_MATERIAL"][0]
        if lk: nt.links.new(lk[0].from_socket, em.inputs["Color"])
        else: em.inputs["Color"].default_value = bs.inputs["Base Color"].default_value
        mix = nt.nodes.new("ShaderNodeMixShader"); mix.inputs[0].default_value = 0.65
        nt.links.new(bs.outputs[0], mix.inputs[1]); nt.links.new(em.outputs[0], mix.inputs[2])
        nt.links.new(mix.outputs[0], outn.inputs["Surface"])
sc = bpy.context.scene
sc.render.engine = "BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in [e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items] else "BLENDER_EEVEE"
sc.render.resolution_x = sc.render.resolution_y = size
sc.render.film_transparent = True
w = bpy.data.worlds.new("w"); sc.world = w; w.use_nodes = True
w.node_tree.nodes["Background"].inputs[1].default_value = 0.6
sun = bpy.data.objects.new("s", bpy.data.lights.new("s", "SUN")); sc.collection.objects.link(sun)
sun.data.energy = 2.5; sun.rotation_euler = (math.radians(50), math.radians(10), math.radians(-35))
ctr = (mn + mx) / 2; ext = max(mx - mn)
cam_d = bpy.data.cameras.new("c"); cam_d.type = "ORTHO"; cam_d.ortho_scale = ext * 1.15
cam = bpy.data.objects.new("c", cam_d); sc.collection.objects.link(cam); sc.camera = cam
views = [(0, 8), (90, 8), (180, 8), (270, 8), (-40, 28)]   # azimuth from +Y?: 0 = looking at the -Y face (glTF +Z front)
for i, (az, el) in enumerate(views):
    r = math.radians
    d = Vector((math.sin(r(az)) * math.cos(r(el)), -math.cos(r(az)) * math.cos(r(el)), math.sin(r(el))))
    cam.location = ctr + d * ext * 3
    cam.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
    sc.render.filepath = "%s_%d.png" % (out, i)
    bpy.ops.render.render(write_still=True)
