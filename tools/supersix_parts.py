"""The SuperSix EVO 54 with the realistic road bike's wheels, chainset, drivetrain and brakes (owner,
20 Nov 2026: "add wheels and drive train from realistic to super six").

    .venv\\Scripts\\python.exe -I tools\\supersix_parts.py [--check <dir>]

The SuperSix stays the pack's jointed scene (Lean, Crank, Axle_Front / Axle_Rear, SteeringAxis > Steering:
the rider's clips play on it and its bars turn), so this edits its GLB rather than rebuilding it as a
frame bike:
  - the pack's file is kept once as assets/source/supersix_54/supersix_54_pack.glb (+ its two 50 mm wheels)
    and every run starts from that copy;
  - Wheel_Front / Wheel_Rear / Crankset get the realistic bike's meshes (tools/blender/road_bike.py --kit:
    wheels with rotors and cassette, the SRAM-style chainset turned so the LEFT arm is up, as the pack's
    Crank pivot expects), wheels scaled to the pack's 0.34 m radius;
  - new nodes: Drivetrain under Lean (chain, both mechs, rear caliper; laid from this bottom bracket to
    this rear axle) and Caliper_Front under Steering (it turns with the fork);
  - the pack modelled its chain, mechs, rotors and calipers INTO the frame and fork meshes (one welded
    mesh each): those triangles are cut away, keeping only what lies in the tubes' own volumes (the
    main triangle, both stays, the dropouts; the fork's crown and legs) - see FRAME_TUBES / keep_frame;
  - wheels/wheel_front_50.glb and wheel_rear_50.glb are the realistic deep wheels.
Kit material: one "RB_Kit" material with the realistic bike's atlas and roughness / metal map embedded.
Run again after the realistic bike changes (tools/make_frame_bike.py build --all does it too).
"""
import json
import math
import os
import shutil
import struct
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_frame_bike as mf      # noqa: E402

ROOT = mf.ROOT
SS = mf.SS
SRC = os.path.join(ROOT, "assets", "source", "supersix_54")
PACK_R = 0.34                     # the pack's wheel radius (m)
FRONT_CALIPER_TURN = math.radians(26.0)   # the caliper further round behind this fork's leg


# ---------------------------------------------------------------------------------- GLB editing
class Glb:
    def __init__(self, path):
        b = open(path, "rb").read()
        jl = struct.unpack_from("<I", b, 12)[0]
        self.j = json.loads(b[20:20 + jl])
        self.bin = bytearray(b[20 + jl + 8:20 + jl + 8 + struct.unpack_from("<I", b, 20 + jl)[0]])

    def view(self, data, target=None):
        while len(self.bin) % 4:
            self.bin.append(0)
        v = {"buffer": 0, "byteOffset": len(self.bin), "byteLength": len(data)}
        if target:
            v["target"] = target
        self.bin += data
        self.j["bufferViews"].append(v)
        return len(self.j["bufferViews"]) - 1

    def accessor(self, arr, ctype, kind, target=None, minmax=False):
        a = {"bufferView": self.view(np.ascontiguousarray(arr).tobytes(), target), "componentType": ctype,
             "count": int(len(arr) if kind != "SCALAR" else arr.size), "type": kind}
        if minmax:
            a["min"] = np.asarray(arr).min(0).tolist()
            a["max"] = np.asarray(arr).max(0).tolist()
        self.j["accessors"].append(a)
        return len(self.j["accessors"]) - 1

    def image(self, png_bytes, name):
        self.j.setdefault("images", []).append({"bufferView": self.view(png_bytes), "mimeType": "image/png", "name": name})
        self.j.setdefault("samplers", [])
        self.j.setdefault("textures", []).append({"source": len(self.j["images"]) - 1})
        return len(self.j["textures"]) - 1

    def kit_material(self):
        alb = open(os.path.join(mf.RB, "rb_road.png"), "rb").read()
        orm = open(os.path.join(mf.RB, "rb_road_orm.png"), "rb").read()
        ta, to = self.image(alb, "RB_Kit_basecolor"), self.image(orm, "RB_Kit_orm")
        self.j.setdefault("materials", []).append({
            "name": "RB_Kit", "pbrMetallicRoughness": {"baseColorTexture": {"index": ta}, "metallicFactor": 1.0,
                                                       "roughnessFactor": 1.0, "metallicRoughnessTexture": {"index": to}}})
        return len(self.j["materials"]) - 1

    def mesh(self, name, V, N, UV, F, material):
        prim = {"attributes": {"POSITION": self.accessor(np.asarray(V, "<f4"), 5126, "VEC3", 34962, True),
                               "NORMAL": self.accessor(np.asarray(N, "<f4"), 5126, "VEC3", 34962),
                               "TEXCOORD_0": self.accessor(np.asarray(UV, "<f4"), 5126, "VEC2", 34962)},
                "indices": self.accessor(np.asarray(F, "<u4").reshape(-1), 5125, "SCALAR", 34963), "material": material}
        self.j["meshes"].append({"name": name, "primitives": [prim]})
        return len(self.j["meshes"]) - 1

    def node(self, name):
        for i, n in enumerate(self.j["nodes"]):
            if n.get("name") == name:
                return i, n
        raise KeyError(name)

    def save(self, path):
        while len(self.bin) % 4:
            self.bin.append(0)
        self.j["buffers"] = [{"byteLength": len(self.bin)}]
        js = json.dumps(self.j, separators=(",", ":")).encode()
        js += b" " * ((-len(js)) % 4)
        with open(path, "wb") as f:
            f.write(struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(self.bin)))
            f.write(struct.pack("<II", len(js), 0x4E4F534A) + js)
            f.write(struct.pack("<II", len(self.bin), 0x004E4942) + bytes(self.bin))


def empty_glb():
    g = Glb.__new__(Glb)
    g.j = {"asset": {"version": "2.0", "generator": "veloscape supersix_parts"}, "scene": 0, "scenes": [{"nodes": [0]}],
           "nodes": [], "meshes": [], "materials": [], "accessors": [], "bufferViews": [], "images": [], "textures": []}
    g.bin = bytearray()
    return g


# ---------------------------------------------------------------------------------- axes
def to_pack(V, N):
    """File frame (x rear, y up, z rider's left) -> the pack's axes (x rider's left, y up, z forward)."""
    return np.column_stack([V[:, 2], V[:, 1], -V[:, 0]]), np.column_stack([N[:, 2], N[:, 1], -N[:, 0]])


def quat_matrix(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


# ---------------------------------------------------------------------------------- what is frame
# Tubes in the file frame: (name, (x0, y0), (x1, y1), half-thickness in the side view,
#                           lateral centre at each end (mirrored to both sides when > 0), lateral half-width)
FRAME_TUBES = [
    ("down tube", (0.0, 0.270), (-0.445, 0.705), 0.052, (0.0, 0.0), 0.036),
    ("seat tube", (0.0, 0.270), (0.170, 0.830), 0.046, (0.0, 0.0), 0.028),
    ("top tube", (0.140, 0.738), (-0.430, 0.812), 0.042, (0.0, 0.0), 0.032),
    ("head tube", (-0.485, 0.680), (-0.428, 0.835), 0.055, (0.0, 0.0), 0.042),
    ("bottom bracket", (0.0, 0.270), (0.0, 0.2701), 0.050, (0.0, 0.0), 0.043),
    ("chainstay", (0.030, 0.276), (0.391, 0.340), 0.023, (0.036, 0.064), 0.017),
    ("seat stay", (0.135, 0.585), (0.391, 0.340), 0.021, (0.036, 0.064), 0.017),
    ("dropout", (0.391, 0.340), (0.391, 0.3401), 0.026, (0.064, 0.064), 0.013),
]
FORK_TUBES = [
    ("leg", (-0.478, 0.630), (-0.5898, 0.340), 0.027, (0.050, 0.062), 0.019),
    ("dropout", (-0.5898, 0.340), (-0.5898, 0.3401), 0.024, (0.062, 0.062), 0.016),
]
FORK_CROWN_Y = 0.615        # everything above this is crown / steerer


def in_tubes(P, tubes):
    """Is each point (file frame) inside one of the tube volumes?"""
    ok = np.zeros(len(P), bool)
    for _name, a, b, half, (z0, z1), zw in tubes:
        a, b = np.array(a), np.array(b)
        ab = b - a
        t = np.clip(((P[:, :2] - a) @ ab) / max(ab @ ab, 1e-12), 0.0, 1.0)
        d = np.linalg.norm(P[:, :2] - (a + t[:, None] * ab), axis=1)
        zc = z0 + (z1 - z0) * t
        lat = np.abs(np.abs(P[:, 2]) - zc) if (z0 > 0.0 or z1 > 0.0) else np.abs(P[:, 2])
        ok |= (d <= half) & (lat <= zw)
    return ok


def keep_faces(V, F, tubes, extra=None):
    inside = in_tubes(V, tubes)
    if extra is not None:
        inside |= extra(V)
    cen = V[F].mean(1)
    cin = in_tubes(cen, tubes)
    if extra is not None:
        cin |= extra(cen)
    return (inside[F].sum(1) >= 2) & cin


# ---------------------------------------------------------------------------------- build
def build(kit, check_dir=None):
    os.makedirs(SRC, exist_ok=True)
    pack_glb = os.path.join(SRC, "supersix_54_pack.glb")
    live = os.path.join(SS, "supersix_54.glb")
    if not os.path.exists(pack_glb):
        shutil.copy2(live, pack_glb)
        for f in ("wheel_front_50.glb", "wheel_rear_50.glb"):
            shutil.copy2(os.path.join(SS, "wheels", f), os.path.join(SRC, f))
        print("kept the pack's SuperSix in", SRC)
    kj = json.load(open(os.path.join(kit, "kit.json"), encoding="utf-8"))
    card = json.load(open(os.path.join(SS, "fit.json"), encoding="utf-8"))
    hub_f = np.array([kj["hub_front"][2], kj["hub_front"][1]])           # file (x, y) of the kit's hubs / BB
    hub_r = np.array([kj["hub_rear"][2], kj["hub_rear"][1]])
    bb_k = np.array([kj["bb"][2], kj["bb"][1]])
    # the SuperSix's own, in the file frame (pack z forward -> file x = -z)
    S_bb = np.array([-card["bb"][2], card["bb"][1]])
    S_rear = np.array([-card["rear_axle"][2], card["rear_axle"][1]])
    S_front = np.array([-card["front_axle"][2], card["front_axle"][1]])
    g = Glb(pack_glb)
    mat = g.kit_material()
    wk = PACK_R / float(kj["card"]["wheel_front"]["r"])

    def wheel(name, hub):
        V, N, UV, F = mf.load_mesh(os.path.join(kit, name + ".glb"))
        V = (V - np.array([hub[0], hub[1], 0.0])) * wk
        return to_pack(V, N) + (UV, F)

    # ---- wheels, on their axle nodes (mesh centred on the hub)
    for node, part, hub in (("Wheel_Front", "wheel_front", hub_f), ("Wheel_Rear", "wheel_rear", hub_r)):
        V, N, UV, F = wheel(part, hub)
        g.node(node)[1]["mesh"] = g.mesh(node, V, N, UV, F, mat)
        Vd, Nd, UVd, Fd = wheel(part + "_deep", hub)
        w = empty_glb()
        wm = w.kit_material()
        w.j["nodes"].append({"name": node, "mesh": w.mesh(node, Vd, Nd, UVd, Fd, wm)})
        w.save(os.path.join(SS, "wheels", part + "_50.glb"))
    # ---- chainset on the Crank pivot: about the BB, turned half a turn (the pack has the LEFT arm up at rest)
    V, N, UV, F = mf.load_mesh(os.path.join(kit, "chainset.glb"))
    V = V - np.array([bb_k[0], bb_k[1], 0.0])
    V = V * np.array([-1.0, -1.0, 1.0])
    N = N * np.array([-1.0, -1.0, 1.0])
    Vp, Np = to_pack(V, N)
    g.node("Crankset")[1]["mesh"] = g.mesh("Crankset", Vp, Np, UV, F, mat)
    # ---- chain and mechs from this BB to this rear axle; rear caliper with the rear hub
    ua, ub = hub_r - bb_k, S_rear - S_bb
    ks = np.linalg.norm(ub) / np.linalg.norm(ua)
    ka = math.atan2(ub[1], ub[0]) - math.atan2(ua[1], ua[0])
    kc, ksn = math.cos(ka) * ks, math.sin(ka) * ks
    V, N, UV, F = mf.load_mesh(os.path.join(kit, "drivetrain.glb"))
    q = V[:, :2] - bb_k
    V = np.column_stack([S_bb[0] + q[:, 0] * kc - q[:, 1] * ksn, S_bb[1] + q[:, 0] * ksn + q[:, 1] * kc, V[:, 2]])
    Vc, Nc, UVc, Fc = mf.load_mesh(os.path.join(kit, "caliper_rear.glb"))
    Vc = Vc + np.array([S_rear[0] - hub_r[0], S_rear[1] - hub_r[1], 0.0])
    Vd_, Nd_ = to_pack(np.vstack([V, Vc]), np.vstack([N, Nc]))
    lean_i, lean = g.node("Lean")
    g.j["nodes"].append({"name": "Drivetrain", "mesh": g.mesh("Drivetrain", Vd_, Nd_, np.vstack([UV, UVc]),
                                                             np.vstack([F, Fc + len(V)]), mat)})
    lean.setdefault("children", []).append(len(g.j["nodes"]) - 1)
    # ---- front caliper under Steering (in its frame), turned a little further round behind the leg
    V, N, UV, F = mf.load_mesh(os.path.join(kit, "caliper_front.glb"))
    q = V[:, :2] - hub_f
    ca, sa = math.cos(FRONT_CALIPER_TURN), math.sin(FRONT_CALIPER_TURN)
    # (file frame: x rear, y up; turning from "up" towards the rear is clockwise seen from the left)
    V = np.column_stack([S_front[0] + q[:, 0] * ca + q[:, 1] * sa, S_front[1] - q[:, 0] * sa + q[:, 1] * ca, V[:, 2]])
    N = np.column_stack([N[:, 0] * ca + N[:, 1] * sa, -N[:, 0] * sa + N[:, 1] * ca, N[:, 2]])
    Vp, Np = to_pack(V, N)
    sa_i, sa_n = g.node("SteeringAxis")
    R = quat_matrix(sa_n.get("rotation", [0, 0, 0, 1]))
    t = np.array(sa_n.get("translation", [0, 0, 0]), float)
    Vl = (Vp - t) @ R                    # R^-1 (p - t), row vectors
    Nl = Np @ R
    st_i, st_n = g.node("Steering")
    g.j["nodes"].append({"name": "Caliper_Front", "mesh": g.mesh("Caliper_Front", Vl, Nl, UV, F, mat)})
    st_n.setdefault("children", []).append(len(g.j["nodes"]) - 1)
    # ---- cut the pack's own chain, mechs, rotors and calipers out of the frame and the fork
    report = {}
    for node, tubes, extra in (("Frame", FRAME_TUBES, None),
                               ("Fork", FORK_TUBES, lambda P: P[:, 1] >= FORK_CROWN_Y)):
        V, N, UV, F, alb, orm = mf.supersix_part(node)
        keep = keep_faces(V, F, tubes, extra)
        ni, nd = g.node(node)
        prim = g.j["meshes"][nd["mesh"]]["primitives"][0]
        assert g.j["accessors"][prim["indices"]]["count"] == F.size, "face order changed"
        prim["indices"] = g.accessor(np.asarray(F[keep], "<u4").reshape(-1), 5125, "SCALAR", 34963)
        report[node] = (int(keep.sum()), int(len(F)))
        if check_dir:
            mf.side_picture(os.path.join(check_dir, "ss_cut_%s.png" % node.lower()), V, UV, F[keep], alb, None,
                            px=1500.0, grid=0.1, origin=(-0.72, 0.10), size=(1900, 1150))
            V2 = V * np.array([-1.0, 1.0, -1.0])
            mf.side_picture(os.path.join(check_dir, "ss_cut_%s_right.png" % node.lower()), V2, UV, F[keep], alb, None,
                            px=1500.0, grid=0.1, origin=(-0.72, 0.10), size=(1900, 1150))
    g.save(live)
    print("SuperSix: realistic wheels, chainset, drivetrain and brakes fitted (chain x%.3f); kept %s" % (
        ks, ", ".join("%s %d of %d triangles" % (k, v[0], v[1]) for k, v in report.items())))


def main():
    check = sys.argv[sys.argv.index("--check") + 1] if "--check" in sys.argv else None
    kit = mf.make_kit()
    build(kit, check)
    shutil.rmtree(kit, ignore_errors=True)


if __name__ == "__main__":
    main()
