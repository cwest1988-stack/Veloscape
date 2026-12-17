"""Veloscape HD-2D: turnaround pictures of the pixel cars (tools/make_car_pixel_art.py's cars.json + cars.png).

    tools\\blender\\blender.exe --background --factory-startup --python tools\\blender\\pixel_cars_sample.py -- --out <dir>

Renders every car (near mesh, a paint colour each) from front, front 3/4, side, rear and above-rear 3/4 with a
low sun, orthographic, texture read nearest (one texel = 3 picture pixels), transparent background; writes
<out>/<car>_<view>.png. Compose with any image tool.
"""
import bpy, json, math, os, sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
out = argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "car_shots")
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
cdir = os.path.join(root, "assets", "models_hd2d", "cars")
data = json.load(open(os.path.join(cdir, "cars.json")))
os.makedirs(out, exist_ok=True)

PAINT = {"sport": (0.042, 0.044, 0.047), "hatch": (0.45, 0.03, 0.025), "ev": (0.31, 0.43, 0.60),
         "suv": (0.07, 0.33, 0.35), "van": (0.40, 0.41, 0.45), "estate": (0.72, 0.72, 0.70),
         "saloon": (0.03, 0.06, 0.18)}
MATT = {"sport"}
# the owner's single stills (30 Nov 2026): front 3/4, nose to the left of the picture, about 38 deg round, 14 deg up
STILLS = {"ev": 36, "suv": 38, "van": 40}
pb = data["paint_base"]
pb_lin = ((pb + 0.055) / 1.055) ** 2.4

scene = bpy.context.scene
for o in list(bpy.data.objects):
    bpy.data.objects.remove(o)
for eng in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE"):
    try:
        scene.render.engine = eng
        break
    except TypeError:
        pass
scene.render.resolution_x, scene.render.resolution_y = 480, 320
scene.render.film_transparent = True
scene.view_settings.view_transform = "Standard"
world = bpy.data.worlds.new("w")
scene.world = world
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.55, 0.62, 0.72, 1)
world.node_tree.nodes["Background"].inputs[1].default_value = 0.9

img = bpy.data.images.load(os.path.join(cdir, data["atlas"]))
img.alpha_mode = "CHANNEL_PACKED"


def material(paint, rough=0.55):
    m = bpy.data.materials.new("car")
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = rough
    t = nt.nodes.new("ShaderNodeTexImage")
    t.image = img
    t.interpolation = "Closest"
    mul = nt.nodes.new("ShaderNodeMix")
    mul.data_type = "RGBA"
    mul.blend_type = "MULTIPLY"
    mul.inputs[0].default_value = 1.0
    mul.inputs[7].default_value = (paint[0] / pb_lin, paint[1] / pb_lin, paint[2] / pb_lin, 1)
    nt.links.new(t.outputs["Color"], mul.inputs[6])
    pa = nt.nodes.new("ShaderNodeMath"); pa.operation = "GREATER_THAN"; pa.inputs[1].default_value = 0.75
    nt.links.new(t.outputs["Alpha"], pa.inputs[0])
    g0 = nt.nodes.new("ShaderNodeMath"); g0.operation = "GREATER_THAN"; g0.inputs[1].default_value = 0.25
    nt.links.new(t.outputs["Alpha"], g0.inputs[0])
    gl = nt.nodes.new("ShaderNodeMath"); gl.operation = "SUBTRACT"
    nt.links.new(g0.outputs[0], gl.inputs[0]); nt.links.new(pa.outputs[0], gl.inputs[1])
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    nt.links.new(pa.outputs[0], mix.inputs[0])
    nt.links.new(t.outputs["Color"], mix.inputs[6])
    nt.links.new(mul.outputs[2], mix.inputs[7])
    # glass (alpha 0.5): darker diffuse plus a flat glow, as hd_car_px.gdshader
    k = nt.nodes.new("ShaderNodeMath"); k.operation = "MULTIPLY_ADD"
    nt.links.new(gl.outputs[0], k.inputs[0]); k.inputs[1].default_value = -0.55; k.inputs[2].default_value = 1.0
    dim = nt.nodes.new("ShaderNodeMix"); dim.data_type = "RGBA"; dim.blend_type = "MULTIPLY"; dim.inputs[0].default_value = 1.0
    nt.links.new(mix.outputs[2], dim.inputs[6])
    kc = nt.nodes.new("ShaderNodeCombineColor")
    for q in range(3):
        nt.links.new(k.outputs[0], kc.inputs[q])
    nt.links.new(kc.outputs[0], dim.inputs[7])
    nt.links.new(dim.outputs[2], bsdf.inputs["Base Color"])
    em = nt.nodes.new("ShaderNodeMix"); em.data_type = "RGBA"; em.blend_type = "MULTIPLY"; em.inputs[0].default_value = 1.0
    nt.links.new(mix.outputs[2], em.inputs[6])
    gc = nt.nodes.new("ShaderNodeMath"); gc.operation = "MULTIPLY"; gc.inputs[1].default_value = 0.30
    nt.links.new(gl.outputs[0], gc.inputs[0])
    gcc = nt.nodes.new("ShaderNodeCombineColor")
    for q in range(3):
        nt.links.new(gc.outputs[0], gcc.inputs[q])
    nt.links.new(gcc.outputs[0], em.inputs[7])
    nt.links.new(em.outputs[2], bsdf.inputs["Emission Color"])
    bsdf.inputs["Emission Strength"].default_value = 1.0
    rr = nt.nodes.new("ShaderNodeMapRange")
    nt.links.new(gl.outputs[0], rr.inputs[0]); rr.inputs[3].default_value = rough; rr.inputs[4].default_value = 0.9
    nt.links.new(rr.outputs[0], bsdf.inputs["Roughness"])
    return m


def car_object(kind):
    d = data["cars"][kind]["near"]
    p, uv = d["p"], d["uv"]
    n = len(p) // 3
    verts = [(p[3 * i], -p[3 * i + 2], p[3 * i + 1]) for i in range(n)]     # game y-up, +Z nose -> Blender z-up
    faces = [(3 * t, 3 * t + 2, 3 * t + 1) for t in range(n // 3)]          # the json is clockwise (Godot)
    me = bpy.data.meshes.new(kind)
    me.from_pydata(verts, [], faces)
    lay = me.uv_layers.new()
    for poly in me.polygons:
        for li in poly.loop_indices:
            vi = me.loops[li].vertex_index
            lay.data[li].uv = (uv[2 * vi], 1.0 - uv[2 * vi + 1])
    me.materials.append(material(PAINT[kind], 0.85 if kind in MATT else 0.45))
    ob = bpy.data.objects.new(kind, me)
    scene.collection.objects.link(ob)
    return ob


sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
sun.data.energy = 3.2
sun.data.angle = 0.02
sun.rotation_euler = (math.radians(50), 0, math.radians(-35))
scene.collection.objects.link(sun)
cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
cam.data.type = "ORTHO"
cam.data.ortho_scale = 5.0
scene.collection.objects.link(cam)
scene.camera = cam

# Blender: nose = -Y (game +Z -> -Y), x = x, up = z
VIEWS = {"front": (0, -1, 0.12), "front34": (0.75, -0.75, 0.42), "side": (1, 0, 0.10), "rear": (0, 1, 0.12),
         "top34": (-0.55, 0.62, 0.95)}
# the owner's GIF (29 Nov 2026): 12 of its frames, perspective, about 10 deg up, from front 3/4 round the car's
# side (nose to the right of the picture) to rear 3/4; frame f -> about 20 + 4.4 f degrees from straight ahead
GIF_FRAMES = [0, 2, 5, 7, 10, 12, 15, 17, 20, 22, 25, 28]
if "sport" in data["cars"]:
    ob = car_object("sport")
    scene.render.resolution_x, scene.render.resolution_y = 640, 360
    cam.data.type = "PERSP"
    cam.data.lens = 50
    for f in GIF_FRAMES:
        a = math.radians(20 + 4.4 * f)
        el = math.radians(9)
        dist = 8.2
        loc = (-math.sin(a) * math.cos(el) * dist, -math.cos(a) * math.cos(el) * dist, math.sin(el) * dist + 0.7)
        cam.location = loc
        dx, dy, dz = -loc[0], -loc[1], 0.7 - loc[2]
        cam.rotation_euler = (math.atan2(math.hypot(dx, dy), -dz), 0, math.atan2(dy, dx) - math.pi / 2)
        scene.render.filepath = os.path.join(out, f"gif_sport_f{f:03d}.png")
        bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(ob)
    scene.render.resolution_x, scene.render.resolution_y = 480, 320
    cam.data.type = "ORTHO"
for kind, az in STILLS.items():
    if kind not in data["cars"]:
        continue
    ob = car_object(kind)
    scene.render.resolution_x, scene.render.resolution_y = 640, 360
    cam.data.type = "PERSP"
    cam.data.lens = 50
    a, el, dist = math.radians(az), math.radians(14), 8.6
    loc = (math.sin(a) * math.cos(el) * dist, -math.cos(a) * math.cos(el) * dist, math.sin(el) * dist + 0.75)
    cam.location = loc
    dx, dy, dz = -loc[0], -loc[1], 0.75 - loc[2]
    cam.rotation_euler = (math.atan2(math.hypot(dx, dy), -dz), 0, math.atan2(dy, dx) - math.pi / 2)
    scene.render.filepath = os.path.join(out, f"still_{kind}.png")
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(ob)
scene.render.resolution_x, scene.render.resolution_y = 480, 320
cam.data.type = "ORTHO"
for kind in data["cars"]:
    ob = car_object(kind)
    for vn, (x, y, z) in VIEWS.items():
        d = math.sqrt(x * x + y * y + z * z)
        loc = (x / d * 12, y / d * 12, z / d * 12 + 0.75)
        cam.data.ortho_scale = 5.6 if vn == "top34" else 5.0
        cam.location = loc
        dx, dy, dz = 0 - loc[0], 0 - loc[1], 0.75 - loc[2]
        cam.rotation_euler = (math.atan2(math.hypot(dx, dy), -dz), 0, math.atan2(dy, dx) - math.pi / 2)
        scene.render.filepath = os.path.join(out, f"{kind}_{vn}.png")
        bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(ob)
print("PIXEL_CARS_SAMPLE done", out)
