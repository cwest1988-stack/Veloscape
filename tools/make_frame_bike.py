"""Build a whole bike from a FRAMESET model (owner, 20 Nov 2026: "from now on i will upload framesets
without bars and stems, use the bar and stem from the supersix on every frame i now add. also use
existing seat post and saddle from either supersix or realistic if it needs to be aero or not (to match
the seat post tube). all wheels and discs and drivetrains to match realistic bike (this model will
change but it works well for now)").

Every added frame is: the frameset (frame + fork) + the SuperSix EVO 54's bar and stem + a seatpost and
saddle (the SuperSix's aero post, or the realistic road bike's round one) + the realistic road bike's
wheels, discs, chainset and drivetrain. The parts are taken fresh from their sources at every build
(the SuperSix model, and tools/blender/road_bike.py --kit), so when the realistic bike changes,
`build --all` brings every frame up to date - and the SuperSix itself, which carries the realistic bike's
wheels, chainset, drivetrain and brakes too (tools/supersix_parts.py).

    .venv\\Scripts\\python.exe -I tools\\make_frame_bike.py add <name> <frameset.glb> --label "Canyon Endurace"
        simplifies the model (tools/house_convert, ~40k triangles), pulls out its textures, and writes
        assets/source/frames/<name>/: frameset.glb, albedo.jpg, mr.jpg, frame.json, view.png
    .venv\\Scripts\\python.exe -I tools\\make_frame_bike.py view <name>
        view.png again: the frameset from the side in its own units on a 0.1 grid, marks drawn
    .venv\\Scripts\\python.exe -I tools\\make_frame_bike.py build <name> | --all
        -> assets/models/bike/<name>/<name>.glb, <name>_deep.glb (50 mm rims), <name>.png, <name>_orm.png,
           fit.json, and assembled.png (a check picture) in the source folder

frame.json (hand-filled from view.png; x along the bike, y up, in the frameset's own units):
    label        the Garage name
    front        "-x" or "+x": which way the frameset's front points in view.png
    marks        bb, rear_axle, front_axle: the centres of the bottom bracket and the dropouts
                 head_top, head_bottom: the ends of the head tube on the steering axis (the stem sits on
                 head_top); seat_top: the top of the seat tube on its axis (where the post goes in);
                 seat_low (optional): a lower point on the seat tube's axis (default: the bottom bracket)
    post         "round" (the realistic bike's post and saddle) or "aero" (the SuperSix's)
    cut_cockpit  true when the model still has its own bar and stem: everything above head_top is cut off
    cut_seat     true when it has its own post / saddle: everything above seat_top is cut off
    stem_lift    metres the stem sits above head_top (default 0.008)
    trim         optional boxes [x0, y0, x1, y1] in the frameset's units whose triangles are cut away
                 (a mech hanger's tail, a stray bottle)
Then add the name to Settings.BIKE_MODELS, garage.gd BIKES and pose_studio.gd ALL_BIKES.

The model: one mesh, UV2.x = what each triangle is (fit.json "parts_uv2": 0 frame, 1 front wheel, 2 rear
wheel, 3 saddle, 4 seatpost, 5 a fixed part that is not frame paint, 6 chainset, 7 bar and stem); one 4096 x 2048 atlas:
the frameset's texture in the left half, right half = the realistic bike's atlas (top left), the SuperSix
cockpit's (top right) and the SuperSix saddle's (bottom left); the same layout for roughness / metal.
File frame (as tools/blender/road_bike.py writes): x = towards the rear, y = up, z = the rider's left.
"""
import json
import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile

import numpy as np
import trimesh
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "assets", "source", "frames")
BIKES = os.path.join(ROOT, "assets", "models", "bike")
RB = os.path.join(BIKES, "rb_road")
SS = os.path.join(BIKES, "supersix_54")
GODOT = os.path.join(ROOT, "tools", "godot", "Godot_v4.7.2-stable_win64_console.exe")
BLENDER = os.path.join(ROOT, "tools", "blender", "blender.exe")
ATLAS = (4096, 2048)
CELLS = {"frame": (0, 0, 2048, 2048), "rb": (2048, 0, 1024, 1024), "cockpit": (3072, 0, 1024, 1024),
         "ss_seat": (2048, 1024, 1024, 1024)}
FRAME, WHEEL_F, WHEEL_R, SADDLE, POST, FIXED, CHAINSET, COCKPIT = 0, 1, 2, 3, 4, 5, 6, 7
SS_SADDLE_SPLIT_Y = 0.893       # SuperSix "Saddle" mesh: the aero post below, its head and the saddle above


# ------------------------------------------------------------------------------------ files
def load_mesh(path):
    """A single-mesh GLB -> vertices, normals, UVs (glTF convention: v down), faces."""
    m = trimesh.load(path, force="mesh", process=False)
    uv = np.array(m.visual.uv, float)
    uv[:, 1] = 1.0 - uv[:, 1]
    return np.array(m.vertices, float), np.array(m.vertex_normals, float), uv, np.array(m.faces)


def glb_textures(path, out_dir):
    """Pull the base colour and metal / roughness images out of a GLB -> their file names."""
    b = open(path, "rb").read()
    jl = struct.unpack_from("<I", b, 12)[0]
    j = json.loads(b[20:20 + jl])
    bo = 20 + jl + 8
    pbr = j["materials"][0]["pbrMetallicRoughness"]
    got = {}
    for key, name in (("baseColorTexture", "albedo"), ("metallicRoughnessTexture", "mr")):
        if key not in pbr:
            continue
        img = j["images"][j["textures"][pbr[key]["index"]]["source"]]
        bv = j["bufferViews"][img["bufferView"]]
        data = b[bo + bv.get("byteOffset", 0):bo + bv.get("byteOffset", 0) + bv["byteLength"]]
        fn = name + (".png" if img.get("mimeType", "").endswith("png") else ".jpg")
        open(os.path.join(out_dir, fn), "wb").write(data)
        got[name] = fn
    return got


def write_glb(path, V, N, UV, UV2, F):
    V = np.ascontiguousarray(V, "<f4")
    N = np.ascontiguousarray(N, "<f4")
    UV = np.ascontiguousarray(UV, "<f4")
    UV2 = np.ascontiguousarray(UV2, "<f4")
    F = np.ascontiguousarray(F, "<u4")
    blobs = [V.tobytes(), N.tobytes(), UV.tobytes(), UV2.tobytes(), F.tobytes()]
    views, off = [], 0
    for k, bl in enumerate(blobs):
        views.append({"buffer": 0, "byteOffset": off, "byteLength": len(bl), "target": 34963 if k == 4 else 34962})
        off += len(bl) + (-len(bl)) % 4
    binb = b"".join(bl + b"\0" * ((-len(bl)) % 4) for bl in blobs)
    acc = [{"bufferView": 0, "componentType": 5126, "count": len(V), "type": "VEC3",
            "min": V.min(0).tolist(), "max": V.max(0).tolist()},
           {"bufferView": 1, "componentType": 5126, "count": len(N), "type": "VEC3"},
           {"bufferView": 2, "componentType": 5126, "count": len(UV), "type": "VEC2"},
           {"bufferView": 3, "componentType": 5126, "count": len(UV2), "type": "VEC2"},
           {"bufferView": 4, "componentType": 5125, "count": int(F.size), "type": "SCALAR"}]
    name = os.path.splitext(os.path.basename(path))[0]
    j = {"asset": {"version": "2.0", "generator": "veloscape make_frame_bike"}, "scene": 0, "scenes": [{"nodes": [0]}],
         "nodes": [{"mesh": 0, "name": name}],
         "meshes": [{"name": name, "primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2, "TEXCOORD_1": 3},
                                                   "indices": 4, "material": 0}]}],
         "materials": [{"name": name, "pbrMetallicRoughness": {"baseColorFactor": [0.8, 0.8, 0.8, 1.0]}}],
         "buffers": [{"byteLength": len(binb)}], "bufferViews": views, "accessors": acc}
    js = json.dumps(j, separators=(",", ":")).encode()
    js += b" " * ((-len(js)) % 4)
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(binb)))
        f.write(struct.pack("<II", len(js), 0x4E4F534A) + js)
        f.write(struct.pack("<II", len(binb), 0x004E4942) + binb)


def side_picture(path, V, UV, F, tex, marks=None, px=900.0, grid=0.1, origin=None, size=None):
    """The mesh from the side (x right, y up) in its texture's colours; marks = {name: (x, y)}."""
    x0, y0 = (V[:, 0].min() - 0.05, V[:, 1].min() - 0.05) if origin is None else origin
    W, H = size if size else (int((V[:, 0].max() - x0 + 0.05) * px), int((V[:, 1].max() - y0 + 0.05) * px))
    img = Image.new("RGB", (W, H), (236, 236, 236))
    d = ImageDraw.Draw(img)
    t = np.asarray(tex.convert("RGB").resize((512, 512)))
    cen = UV[F].mean(1)
    cols = t[np.clip((cen[:, 1] * 511).astype(int), 0, 511), np.clip((cen[:, 0] * 511).astype(int), 0, 511)]
    order = np.argsort(V[F][:, :, 2].mean(1))
    P = np.column_stack([(V[:, 0] - x0) * px, H - (V[:, 1] - y0) * px])
    for k in order:
        d.polygon([tuple(P[i]) for i in F[k]], fill=tuple(int(c) for c in cols[k]))
    if grid:
        g = math.floor(x0 / grid) * grid
        while g < x0 + W / px:
            X = (g - x0) * px
            d.line([(X, 0), (X, H)], fill=(120, 120, 160) if abs(round(g / grid)) % 5 == 0 else (190, 190, 205))
            d.text((X + 2, 2), "%.1f" % g, fill=(40, 40, 90))
            g += grid
        g = math.floor(y0 / grid) * grid
        while g < y0 + H / px:
            Y = H - (g - y0) * px
            d.line([(0, Y), (W, Y)], fill=(120, 120, 160) if abs(round(g / grid)) % 5 == 0 else (190, 190, 205))
            d.text((2, Y + 2), "%.1f" % g, fill=(40, 40, 90))
            g += grid
    for name, p in (marks or {}).items():
        X, Y = (p[0] - x0) * px, H - (p[1] - y0) * px
        d.ellipse((X - 6, Y - 6, X + 6, Y + 6), outline=(0, 90, 255), width=2)
        d.line([(X - 9, Y), (X + 9, Y)], fill=(0, 90, 255))
        d.line([(X, Y - 9), (X, Y + 9)], fill=(0, 90, 255))
        d.text((X + 8, Y - 14), name, fill=(0, 40, 160))
    img.save(path)


# ------------------------------------------------------------------------------------ add / view
def cmd_add(name, model, label):
    d = os.path.join(SRC, name)
    os.makedirs(d, exist_ok=True)
    out = os.path.join(d, "frameset.glb")
    r = subprocess.run([GODOT, "--headless", "--path", os.path.join(ROOT, "tools", "house_convert"), "--script",
                        "res://convert.gd", "--", "--in=" + model, "--out=" + out, "--scale=1.0", "--tris=40000",
                        "--far-tris=3000"], capture_output=True, text=True, timeout=1800)
    if not os.path.exists(out):
        print(r.stdout[-2000:], r.stderr[-2000:])
        sys.exit("the model could not be converted")
    shutil.rmtree(os.path.join(d, "lod"), ignore_errors=True)
    tex = glb_textures(model, d)
    fj = os.path.join(d, "frame.json")
    if not os.path.exists(fj):
        json.dump({"label": label or name, "front": "-x", "post": "round", "cut_cockpit": False, "cut_seat": False,
                   "albedo": tex.get("albedo", ""), "mr": tex.get("mr", ""),
                   "marks": {"bb": None, "rear_axle": None, "front_axle": None, "head_top": None, "head_bottom": None,
                             "seat_top": None}}, open(fj, "w", encoding="utf-8"), indent=1)
    cmd_view(name)
    print("added", d, "- fill in frame.json's marks from view.png, then: build", name)


def cmd_view(name):
    d = os.path.join(SRC, name)
    cfg = json.load(open(os.path.join(d, "frame.json"), encoding="utf-8"))
    V, N, UV, F = load_mesh(os.path.join(d, "frameset.glb"))
    marks = {k: v for k, v in cfg.get("marks", {}).items() if v}
    side_picture(os.path.join(d, "view.png"), V, UV, F, Image.open(os.path.join(d, cfg["albedo"])), marks, px=1100.0)
    print("view ->", os.path.join(d, "view.png"), "bounds", np.round(V.min(0), 3), np.round(V.max(0), 3))


# ------------------------------------------------------------------------------------ the shared parts
def make_kit():
    kit = tempfile.mkdtemp(prefix="veloscape_kit_")
    r = subprocess.run([BLENDER, "--background", "--factory-startup", "--python",
                        os.path.join(ROOT, "tools", "blender", "road_bike.py"), "--", "--kit", kit],
                       capture_output=True, text=True, timeout=900)
    if not os.path.exists(os.path.join(kit, "kit.json")):
        print(r.stdout[-3000:], r.stderr[-2000:])
        sys.exit("the realistic bike's parts could not be made (Blender)")
    return kit


def supersix_part(node):
    """A part of the SuperSix scene in the file frame -> V, N, UV, F, colour image, ORM image. Read from
    the pack's own file when tools/supersix_parts.py has put it aside (the live one has had parts swapped)."""
    pack = os.path.join(ROOT, "assets", "source", "supersix_54", "supersix_54_pack.glb")
    sc = trimesh.load(pack if os.path.exists(pack) else os.path.join(SS, "supersix_54.glb"), process=False)
    T, g = sc.graph[node]
    m = sc.geometry[g]
    v = trimesh.transform_points(m.vertices, T)
    n = np.array(m.vertex_normals, float) @ np.array(T)[:3, :3].T
    uv = np.array(m.visual.uv, float)
    uv[:, 1] = 1.0 - uv[:, 1]
    mat = m.visual.material
    # the pack's axes (x = rider's left, z = forward) -> file frame (x = rear, z = rider's left)
    V = np.column_stack([-v[:, 2], v[:, 1], v[:, 0]])
    Nn = np.column_stack([-n[:, 2], n[:, 1], n[:, 0]])
    return V, Nn, uv, np.array(m.faces), mat.baseColorTexture, mat.metallicRoughnessTexture


def cell_uv(uv, cell):
    x0, y0, w, h = CELLS[cell]
    u = np.clip(uv, 0.0, 1.0)
    return np.column_stack([(x0 + u[:, 0] * w) / ATLAS[0], (y0 + u[:, 1] * h) / ATLAS[1]])


class Parts:
    def __init__(self):
        self.V, self.N, self.UV, self.ID, self.F, self.n = [], [], [], [], [], 0

    def add(self, V, N, UV, F, part):
        ids = np.full(len(V), float(part)) if np.isscalar(part) else None
        if ids is None:
            # a class per triangle: give every triangle its own corners
            V, N, UV = V[F].reshape(-1, 3), N[F].reshape(-1, 3), UV[F].reshape(-1, 2)
            ids = np.repeat(np.asarray(part, float), 3)
            F = np.arange(len(V)).reshape(-1, 3)
        self.V.append(V)
        self.N.append(N)
        self.UV.append(UV)
        self.ID.append(ids)
        self.F.append(F + self.n)
        self.n += len(V)

    def arrays(self):
        ids = np.concatenate(self.ID)
        return (np.vstack(self.V), np.vstack(self.N), np.vstack(self.UV), np.column_stack([ids, np.zeros(len(ids))]),
                np.vstack(self.F))


# ------------------------------------------------------------------------------------ build
def cmd_build(name, kit):
    d = os.path.join(SRC, name)
    cfg = json.load(open(os.path.join(d, "frame.json"), encoding="utf-8"))
    mk = {k: np.array(v, float) for k, v in cfg["marks"].items() if v}
    for need in ("bb", "rear_axle", "front_axle", "head_top", "head_bottom", "seat_top"):
        if need not in mk:
            sys.exit("%s: frame.json has no mark '%s' (read it off view.png)" % (name, need))
    kj = json.load(open(os.path.join(kit, "kit.json"), encoding="utf-8"))
    rb_card = kj["card"]
    f2 = lambda p: np.array([p[2], p[1]])          # bike axes (x right, y up, z rear) -> file (x, y)
    BB_T, REAR_T, FRONT_RB = f2(kj["bb"]), f2(kj["hub_rear"]), f2(kj["hub_front"])
    V, N, UV, F = load_mesh(os.path.join(d, "frameset.glb"))
    flip = -1.0 if cfg.get("front", "-x") == "+x" else 1.0
    # ---- the frameset into the file frame: scaled to the realistic bike's wheelbase (the game brings
    # every bike to one wheelbase anyway), turned until both axles are level at hub height, the bottom
    # bracket at x = 0. (A frame's rear end is rarely the realistic bike's length: the chain and rear
    # mech are fitted to this frame's own bottom bracket and dropout further down.)
    F2 = np.array([flip, 1.0])
    wb = np.linalg.norm(FRONT_RB - REAR_T)
    axle = (mk["front_axle"] - mk["rear_axle"]) * F2
    s_ = wb / np.linalg.norm(axle)
    ang = math.pi - math.atan2(axle[1], axle[0])
    ang = (ang + math.pi) % (2 * math.pi) - math.pi
    ca, sa = math.cos(ang), math.sin(ang)

    def turn(P):
        q = (np.atleast_2d(np.asarray(P, float)) * F2 - mk["rear_axle"] * F2) * s_
        return np.column_stack([q[:, 0] * ca - q[:, 1] * sa, q[:, 0] * sa + q[:, 1] * ca])

    off = np.array([-turn(mk["bb"])[0][0], REAR_T[1]])

    def tf(P):
        return turn(P) + off

    a2 = 0.0
    scale = s_
    M = {k: tf(v)[0] for k, v in mk.items()}
    XY = tf(V[:, :2])
    mid = np.abs(V[:, 0] - mk["bb"][0]) < 0.15 / scale * 1.0
    zc = (V[mid, 2].min() + V[mid, 2].max()) * 0.5
    Vf = np.column_stack([XY[:, 0], XY[:, 1], (V[:, 2] - zc) * scale * flip])
    rot = ang + a2
    cr, sr = math.cos(rot), math.sin(rot)
    Nf = np.column_stack([(N[:, 0] * flip) * cr - N[:, 1] * sr, (N[:, 0] * flip) * sr + N[:, 1] * cr, N[:, 2] * flip])
    steer = M["head_top"] - M["head_bottom"]
    steer /= np.linalg.norm(steer)
    seat_low = M.get("seat_low", M["bb"])
    sdir = M["seat_top"] - seat_low
    sdir /= np.linalg.norm(sdir)
    print("%s: scale %.4f, turned %.2f deg, BB (%.4f, %.4f), rear axle x %.4f, front axle (%.4f, %.4f), head angle %.1f, seat angle %.1f" % (
        name, scale, math.degrees(rot), M["bb"][0], M["bb"][1], M["rear_axle"][0], M["front_axle"][0], M["front_axle"][1],
        math.degrees(math.atan2(steer[1], steer[0])), math.degrees(math.atan2(sdir[1], sdir[0]))))
    # ---- cut off its own bar / stem and post / saddle
    cen = Vf[F].mean(1)
    keep = np.ones(len(F), bool)
    if cfg.get("cut_cockpit"):
        # above the head tube's top plane (square to the steering axis) as far as just behind the tube,
        # and anything standing higher than the head tube further back (a stem's tail): the top tube,
        # which the tilted plane would bite into behind the head tube, is left whole
        above = (cen[:, :2] - M["head_top"]) @ steer > -0.001
        keep &= ~(above & (cen[:, 0] < M["head_top"][0] + 0.03))
        keep &= ~((cen[:, 1] > M["head_top"][1] + 0.012) & (cen[:, 0] < M["head_top"][0] + 0.14))
        # ... and the drops and levers, which hang below that plane out in front of the head tube: any
        # triangle with a corner well out in front of the tube (the simplifier welds a drop that touches
        # the head tube to it, leaving long slivers), and anything unpainted (dark) just in front of it
        fwd = np.array([-steer[1], steer[0]])
        up_crown = lambda P: (P - M["head_bottom"]) @ steer
        v_ahead = (Vf[:, :2] - M["head_top"]) @ fwd
        v_zone = (v_ahead > 0.05) & (up_crown(Vf[:, :2]) > 0.03)
        keep &= ~v_zone[F].any(1)
        tex_s = np.asarray(Image.open(os.path.join(d, cfg["albedo"])).convert("RGB").resize((1024, 1024)), float) / 255.0
        cuv = UV[F].mean(1)
        tc = tex_s[np.clip((cuv[:, 1] * 1023).astype(int), 0, 1023), np.clip((cuv[:, 0] * 1023).astype(int), 0, 1023)]
        dark = tc.max(1) < 0.22
        c_ahead = (cen[:, :2] - M["head_top"]) @ fwd
        keep &= ~(dark & (c_ahead > 0.03) & (up_crown(cen[:, :2]) > 0.03))
    if cfg.get("cut_seat"):
        above = (cen[:, :2] - M["seat_top"]) @ sdir > -0.001
        keep &= ~(above & (cen[:, 0] > M["head_top"][0] + 0.15))
    for x0, y0, x1, y1 in cfg.get("trim", []):          # boxes in the frameset's own units: cut away
        raw = V[F].mean(1)
        keep &= ~((raw[:, 0] > x0) & (raw[:, 0] < x1) & (raw[:, 1] > y0) & (raw[:, 1] < y1))
    Ff = F[keep]
    print("  frameset: %d triangles kept of %d" % (len(Ff), len(F)))
    out = os.path.join(BIKES, name)
    os.makedirs(out, exist_ok=True)
    A = Image.new("RGB", ATLAS, (128, 128, 128))
    O = Image.new("RGB", ATLAS, (255, 200, 0))

    def paste(cell, alb, orm):
        x0, y0, w, h = CELLS[cell]
        A.paste(alb.convert("RGB").resize((w, h), Image.LANCZOS), (x0, y0))
        if orm is not None:
            O.paste(orm.convert("RGB").resize((w, h), Image.LANCZOS), (x0, y0))

    f_alb = Image.open(os.path.join(d, cfg["albedo"]))
    paste("frame", f_alb, Image.open(os.path.join(d, cfg["mr"])) if cfg.get("mr") else None)
    paste("rb", Image.open(os.path.join(RB, "rb_road.png")), Image.open(os.path.join(RB, "rb_road_orm.png")))
    # ---- the SuperSix bar and stem, sitting on the head tube
    ss = json.load(open(os.path.join(SS, "fit.json"), encoding="utf-8"))
    sf = lambda p: np.array([-p[2], p[1]])             # the pack's axes -> file (x, y)
    cV, cN, cUV, cF, c_alb, c_orm = supersix_part("Cockpit")
    dc = M["head_top"] + steer * float(cfg.get("stem_lift", 0.008)) - sf(ss["head_top"])
    cV = cV + np.array([dc[0], dc[1], 0.0])
    paste("cockpit", c_alb, c_orm)
    grip = lambda p, side: [round(side * abs(p[0]), 4), round(p[1] + dc[1], 4), round(-p[2] + dc[0], 4)]
    grips = {}
    for key in ("hood", "tops", "drops"):
        grips[key + "_right"] = grip(ss[key], 1.0)
        grips[key + "_left"] = grip(ss[key], -1.0)
    grips["bar_clamp"] = [0.0, round(ss["bar_clamp"][1] + dc[1], 4), round(-ss["bar_clamp"][2] + dc[0], 4)]
    # ---- post and saddle: the SuperSix's aero post or the realistic bike's round one, along this seat tube
    aero = cfg.get("post", "round") == "aero"
    if aero:
        sV, sN, sUV, sF, s_alb, s_orm = supersix_part("Saddle")
        paste("ss_seat", s_alb, s_orm)
        sUV = cell_uv(sUV, "ss_seat")
        src_dir = sf(ss["seat_dir"])
        ytop = sV[:, 1].max() - float(ss["post_exposed"]) * src_dir[1]
        band = sV[np.abs(sV[:, 1] - ytop) < 0.03]
        src_top = np.array([(band[:, 0].min() + band[:, 0].max()) * 0.5, ytop])
        split = SS_SADDLE_SPLIT_Y
        pts = {"sit": sf(ss["saddle_top"]), "nose": sf(ss["saddle_nose"]), "tail": sf(ss["saddle_tail"])}
        radius = 0.03
    else:
        sV, sN, sUV, sF = load_mesh(os.path.join(kit, "seat.glb"))
        sUV = cell_uv(sUV, "rb")
        src_dir, src_top, split = f2(kj["seat_dir"]), f2(kj["seat_top"]), float(kj["saddle_box_y"]) - 0.003
        c = rb_card["saddle"]
        pts = {"sit": f2(c["sit"]), "nose": f2(c["nose_top"]), "tail": f2(c["tail_top"])}
        radius = float(rb_card["seatpost"]["radius"])
    is_saddle = sV[sF][:, :, 1].min(1) >= split
    exposed = (split - src_top[1]) / (src_dir[1] / np.linalg.norm(src_dir))
    shear = sdir[0] / sdir[1] - src_dir[0] / src_dir[1]
    ds = M["seat_top"] - src_top

    def seat_tf(P):                  # the post leans to this frame's seat angle, the saddle stays level
        P = np.atleast_2d(P)
        return np.column_stack([P[:, 0] + (P[:, 1] - src_top[1]) * shear + ds[0], P[:, 1] + ds[1]])

    sXY = seat_tf(sV[:, :2])
    sV = np.column_stack([sXY[:, 0], sXY[:, 1], sV[:, 2]])
    pts = {k: seat_tf(v)[0] for k, v in pts.items()}
    # ---- the realistic bike's wheels, chainset and drivetrain
    cs = load_mesh(os.path.join(kit, "chainset.glb"))
    dt_ = load_mesh(os.path.join(kit, "drivetrain.glb"))
    cal_f = load_mesh(os.path.join(kit, "caliper_front.glb"))      # each goes with its own hub
    cal_r = load_mesh(os.path.join(kit, "caliper_rear.glb"))
    d_bb = M["bb"] - BB_T
    d_front = M["front_axle"] - FRONT_RB
    d_rear = M["rear_axle"] - REAR_T
    # the chain and mechs: the realistic bike's BB -> rear hub line laid onto this frame's
    ua, ub = REAR_T - BB_T, M["rear_axle"] - M["bb"]
    ks = np.linalg.norm(ub) / np.linalg.norm(ua)
    ka = math.atan2(ub[1], ub[0]) - math.atan2(ua[1], ua[0])
    kc, ksn = math.cos(ka) * ks, math.sin(ka) * ks

    def chain_tf(Vv):
        q = Vv[:, :2] - BB_T
        return np.column_stack([M["bb"][0] + q[:, 0] * kc - q[:, 1] * ksn, M["bb"][1] + q[:, 0] * ksn + q[:, 1] * kc, Vv[:, 2]])

    print("  rear end %.3f m (the realistic bike's %.3f): chain fitted x%.3f" % (np.linalg.norm(ub), np.linalg.norm(ua), ks))
    shift = lambda Vv, dxy: Vv + np.array([dxy[0], dxy[1], 0.0])
    made = []
    for variant in ("", "_deep"):
        wf = load_mesh(os.path.join(kit, "wheel_front%s.glb" % variant))
        wr = load_mesh(os.path.join(kit, "wheel_rear%s.glb" % variant))
        P = Parts()
        P.add(Vf, Nf, cell_uv(UV, "frame"), Ff, FRAME)
        P.add(cV, cN, cell_uv(cUV, "cockpit"), cF, COCKPIT)
        P.add(sV, sN, sUV, sF, np.where(is_saddle, SADDLE, POST))
        P.add(shift(wf[0], d_front), wf[1], cell_uv(wf[2], "rb"), wf[3], WHEEL_F)
        P.add(shift(wr[0], d_rear), wr[1], cell_uv(wr[2], "rb"), wr[3], WHEEL_R)
        P.add(shift(cs[0], d_bb), cs[1], cell_uv(cs[2], "rb"), cs[3], CHAINSET)
        P.add(chain_tf(dt_[0]), dt_[1], cell_uv(dt_[2], "rb"), dt_[3], FIXED)
        P.add(shift(cal_f[0], d_front), cal_f[1], cell_uv(cal_f[2], "rb"), cal_f[3], FIXED)
        P.add(shift(cal_r[0], d_rear), cal_r[1], cell_uv(cal_r[2], "rb"), cal_r[3], FIXED)
        aV, aN, aUV, aID, aF = P.arrays()
        write_glb(os.path.join(out, name + variant + ".glb"), aV, aN, aUV, aID, aF)
        made.append((aV, aUV, aF))
    A.save(os.path.join(out, name + ".png"))
    O.save(os.path.join(out, name + "_orm.png"))
    # ---- the fit card
    b3 = lambda p, x=0.0: [x, round(float(p[1]), 4), round(float(p[0]), 4)]      # file (x, y) -> bike axes
    fr = Vf[np.unique(Ff)]
    so = fr[(np.abs(fr[:, 0] + 0.128) < 0.02) & (np.abs(fr[:, 2]) < 0.03)]
    # the frame's paint: saturated -> matched by hue in every shade; black / white / grey -> by colour
    t = np.asarray(f_alb.convert("RGB").resize((256, 256)), float) / 255.0
    cuv = UV[Ff].mean(1)
    px = t[np.clip((cuv[:, 1] * 255).astype(int), 0, 255), np.clip((cuv[:, 0] * 255).astype(int), 0, 255)]
    sat = (px.max(1) - px.min(1)) / np.maximum(px.max(1), 1e-3)
    card = dict(rb_card)
    card.update({
        "_about": "Fit card written by tools/make_frame_bike.py: the %s frameset with the SuperSix bar and stem, %s "
                  "post and saddle, and the realistic road bike's wheels and drivetrain. Bike axes, metres: X rider's "
                  "right, Y up, Z rear." % (cfg["label"], "the SuperSix's aero" if aero else "the realistic bike's round"),
        "bike": name, "label": cfg["label"], "parts_uv2": True,
        "bb": b3(M["bb"]),
        "saddle": {"sit": b3(pts["sit"]), "nose_top": b3(pts["nose"]), "tail_top": b3(pts["tail"]),
                   "top_y": round(float(pts["tail"][1]), 4), "width": 0.06},
        "seatpost": {"point": b3(M["seat_top"]), "dir_up": [0.0, round(float(sdir[1]), 4), round(float(sdir[0]), 4)],
                     "radius": radius, "exposed": round(float(exposed), 4),
                     "saddle_box": {"y_min": round(float(split + ds[1]), 4), "z_min": round(float(pts["nose"][0] - 0.03), 4),
                                    "x_max": 0.085}},
        "grips": grips,
        "standover": [0.0, round(float(so[:, 1].max()) if len(so) else 0.78, 4), -0.128],
        "head_top": b3(M["head_top"]),
        "steer_dir_up": [0.0, round(float(steer[1]), 4), round(float(steer[0]), 4)],
        "albedo": name + ".png", "orm": name + "_orm.png",
        "paint_uv": [[0.0, 0.0, 0.5, 1.0]],
        "paint_hue": bool(np.median(sat) > 0.35), "paint_two_tone": False,
        "triangles": int(len(made[0][2])),
    })
    card["wheel_front"] = dict(rb_card["wheel_front"], hub=b3(M["front_axle"]))
    card["wheel_rear"] = dict(rb_card["wheel_rear"], hub=b3(M["rear_axle"]))
    card.pop("chainset_uv", None)
    json.dump(card, open(os.path.join(out, "fit.json"), "w", encoding="utf-8"), indent=1)
    aV, aUV, aF = made[0]
    show = {"head_top": M["head_top"], "seat_top": M["seat_top"], "bb": M["bb"], "hood": (grips["hood_right"][2], grips["hood_right"][1]),
            "sit": pts["sit"], "clamp": (grips["bar_clamp"][2], grips["bar_clamp"][1])}
    side_picture(os.path.join(d, "assembled.png"), aV, aUV, aF, A, show, px=1000.0, grid=0, origin=(-1.0, -0.02), size=(1800, 1040))
    print("  written %s: %d triangles (%s post), paint by %s" % (out, len(aF), "aero" if aero else "round",
                                                                 "hue" if card["paint_hue"] else "colour"))


def main():
    a = sys.argv[1:]
    if len(a) >= 3 and a[0] == "add":
        cmd_add(a[1], a[2], a[a.index("--label") + 1] if "--label" in a else "")
    elif len(a) == 2 and a[0] == "view":
        cmd_view(a[1])
    elif len(a) == 2 and a[0] == "build":
        names = sorted(n for n in os.listdir(SRC) if os.path.exists(os.path.join(SRC, n, "frame.json"))) if a[1] == "--all" else [a[1]]
        kit = make_kit()
        for n in names:
            cmd_build(n, kit)
        if a[1] == "--all":
            # the SuperSix carries the realistic bike's wheels and drivetrain too (tools/supersix_parts.py)
            sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
            import supersix_parts
            supersix_parts.build(kit)
        shutil.rmtree(kit, ignore_errors=True)
    else:
        print(__doc__)


if __name__ == "__main__":
    main()
