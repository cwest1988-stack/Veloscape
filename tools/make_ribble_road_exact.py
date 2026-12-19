"""Exact photo-matched 3D Ribble Ultra-Road monocoque frame builder.

Traces the exact real-world Ribble Ultra-Road silhouette 1:1 from the user's reference photo
(calibrated directly onto Veloscape's locked garage_v14 rider-fit anchors: Rear Axle, Front Axle,
Bottom Bracket, Saddle Clamp, and Stem Base) so both Male and Female riders fit cleanly with
hands on hoods, hips on saddle, and feet on pedals.

Key signature details matched 1:1 to the photo:
- Sleek sloping endurance-aero top tube (distinctly slimmer & more sloping than Ultra Aero)
- Sculpted hourglass aero head tube + smoothly stepped fork crown transition
- Slim aero seat tube with compact dropped seatstay shoulder (no protruding wing fin)
- Longer, narrower matte-black D-shaped aero seatpost with setback clamp head
- Slim tapered straight aero fork blades with miniature silver RIBBLE mark
- Sculpted tapered aero chainstays & razor-slim straight dropped seatstays
- Metallic Slate Steel-Blue finish + brushed silver-pewter RIBBLE down-tube wordmark
"""
import json
import math
import os
import struct
import sys
import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_pro_bikes import (
    V14, Z_MID, Z_POST, Z_STEM,
    BB, REAR_AXLE, FRONT_AXLE, SADDLE_CLAMP, STEM_BASE,
    MeshBuilder, add_swept_tube, sample_line, sample_bezier,
    inject_frame_into_glb,
)
from make_ribble_ultra_exact import (
    smooth_poly, resample_closed, add_monocoque_shell, add_holographic_ribble_wordmark,
)

REF_PHOTO = r"C:\Users\cwest\.gemini\antigravity\brain\3418e992-6e6e-41ac-b066-91201c3d1f6d\.user_uploaded\media_1797602802312_b387897f.png"


def build_exact_ribble_ultra_road():
    """Build the EXACT Ribble Ultra-Road traced 1:1 from ribble_road_grid.png!"""
    frame = MeshBuilder()
    post = MeshBuilder()
    dt_logo = MeshBuilder()
    fork_logo = MeshBuilder()

    # Smooth monocoque half-thickness: sleek 16.5mm across main tubes, flaring smoothly at BB
    def frame_hz(x, y):
        d_bb = math.hypot(x - BB[0], y - BB[1])
        if d_bb < 0.085:
            t = 1.0 - d_bb / 0.085
            return 0.0165 + 0.0065 * (t * t)
        return 0.0165

    # ------------------------------------------------------------------
    # EXACT OUTER SILHOUETTE POLYGON traced 1:1 from ribble_road_grid.png
    # ------------------------------------------------------------------
    outer_ctrl = [
        # Bottom bracket underside
        (0.378, 0.258, 0.014),
        (0.444, 0.266, 0.016),
        # Lower edge of sleek straight aero down tube up to stepped fork crown shoulder
        (0.736, 0.618, 0.020),
        (0.792, 0.662, 0.012),
        (0.836, 0.688, 0.008),
        # Front edge of sculpted slim hourglass aero head tube
        (0.844, 0.710, 0.006),
        (0.810, 0.848, 0.006),
        # Top of head tube under locked STEM_BASE (0.778, 0.854)
        (0.768, 0.848, 0.006),
        (0.730, 0.830, 0.018),
        # Sloping gently-arched Ultra-Road top tube (drops smoothly from 0.830 -> 0.746!)
        (0.585, 0.806, 0.036),
        (0.430, 0.778, 0.032),
        (0.286, 0.752, 0.008),
        # Crisp flat-top seatpost entry shoulder (y = 0.746)
        (0.246, 0.746, 0.004),
        # Slim straight rear edge of seat tube dropping to compact dropped seatstay shoulder
        (0.280, 0.638, 0.008),
        (0.275, 0.624, 0.005),
        (0.290, 0.612, 0.012),
        # Sleek gentle curve along back of seat tube down to BB
        (0.340, 0.486, 0.024),
        (0.376, 0.370, 0.020),
        (0.372, 0.286, 0.012),
    ]

    # ------------------------------------------------------------------
    # EXACT INNER TRIANGLE VOID POLYGON traced 1:1 from ribble_road_grid.png
    # (sleek, airy endurance-aero triangle & slender tubes matching the photo!)
    # ------------------------------------------------------------------
    inner_ctrl = [
        # Above BB (tight rounded corner)
        (0.414, 0.332, 0.016),
        (0.440, 0.342, 0.016),
        # Upper edge of sleek straight down tube running up to sculpted head tube
        (0.760, 0.718, 0.016),
        # Concave back wall of slim sculpted aero head tube
        (0.776, 0.768, 0.014),
        (0.760, 0.800, 0.014),
        (0.712, 0.806, 0.022),
        # Underside of sleek slender sloping top tube (~18-22mm thick!)
        (0.580, 0.788, 0.032),
        (0.425, 0.764, 0.028),
        (0.308, 0.738, 0.016),
        # Rounded inner seat-cluster corner dropping along front of slim seat tube
        (0.292, 0.716, 0.016),
        (0.312, 0.648, 0.018),
        (0.392, 0.388, 0.016),
    ]

    outer_pts = resample_closed(smooth_poly(outer_ctrl, pts_per_corner=6), 112)
    inner_pts = resample_closed(smooth_poly(inner_ctrl, pts_per_corner=6), 76)
    add_monocoque_shell(frame, outer_pts, inner_pts, frame_hz, z_center=Z_MID + 0.002)

    # Smooth BB barrel
    bb_pts = sample_line(BB + np.array([0, 0, -0.036]), BB + np.array([0, 0, 0.036]), 6)
    add_swept_tube(frame, bb_pts, np.full(6, 0.030), np.full(6, 0.030), shape="round", n_seg=18, up_hint=[0, 1, 0])

    # Integrated dark aero stem spacer collar under locked STEM_BASE
    sp_pts = sample_line(np.array([0.786, 0.842, Z_STEM]), STEM_BASE + np.array([0.004, 0.008, 0]), 5)
    add_swept_tube(post, sp_pts, np.full(5, 0.018), np.full(5, 0.014), shape="kamm", n_seg=16)

    # ------------------------------------------------------------------
    # LONGER, SLIMMER MATTE-BLACK D-SHAPED AERO SEATPOST (matched 1:1 to photo!)
    # Emerges from sloping seat cluster (0.262, 0.742) up to locked SADDLE_CLAMP (0.195, 0.942)!
    # ------------------------------------------------------------------
    post_pts = sample_bezier(
        np.array([0.262, 0.738, Z_POST]),
        np.array([0.228, 0.858, Z_POST]),
        SADDLE_CLAMP + np.array([0.008, -0.010, 0]), 14
    )
    add_swept_tube(post, post_pts, np.linspace(0.0185, 0.0165, 14), np.linspace(0.010, 0.009, 14), shape="d_post", n_seg=18)
    # Sculpted setback saddle clamp head tucked cleanly under saddle rails
    sh_pts = sample_line(SADDLE_CLAMP + np.array([-0.024, -0.005, 0]), SADDLE_CLAMP + np.array([0.022, -0.005, 0]), 6)
    add_swept_tube(post, sh_pts, np.full(6, 0.008), np.full(6, 0.0095), shape="squoval", n_seg=14)

    # ------------------------------------------------------------------
    # SLIM STRAIGHT TAPERED AERO FORK BLADES (exact straight line from crown to FRONT_AXLE!)
    # ------------------------------------------------------------------
    crown_c = np.array([0.828, 0.686, Z_MID + 0.002])
    for side in (-1.0, 1.0):
        f_pts = sample_bezier(
            crown_c + np.array([0.0, 0.004, side * 0.024]),
            np.array([0.908, 0.514, Z_MID + side * 0.056]),
            FRONT_AXLE + np.array([0.0, 0.0, side * 0.054]), 14
        )
        add_swept_tube(frame, f_pts, np.linspace(0.022, 0.0145, 14), np.linspace(0.0095, 0.007, 14), shape="blade", n_seg=16)
    # Smooth integrated fork crown bridge
    cr_pts = sample_line(crown_c + np.array([0.0, -0.004, -0.030]), crown_c + np.array([0.0, -0.004, 0.030]), 6)
    add_swept_tube(frame, cr_pts, np.full(6, 0.022), np.full(6, 0.015), shape="squoval", n_seg=14, up_hint=[0, 1, 0])

    # Crisp miniature brushed-silver 'RIBBLE' lettering on the lower outer face of BOTH fork blades
    add_holographic_ribble_wordmark(
        [fork_logo],
        np.array([0.924, 0.482, Z_MID]),
        np.array([0.968, 0.382, Z_MID]),
        frame_hz,
        height=0.0105, length=0.088, proud=0.0012,
        z_center=Z_MID, word="RIBBLE", font_px=28, spacing=4, step_r=2, z_fixed=0.0642
    )

    # ------------------------------------------------------------------
    # RAZOR-SLIM STRAIGHT DROPPED SEATSTAYS & SCULPTED TAPERED CHAINSTAYS!
    # ------------------------------------------------------------------
    ss_top = np.array([0.282, 0.625, Z_MID])
    for side in (-1.0, 1.0):
        ss_pts = sample_bezier(
            ss_top + np.array([0.002, 0.0, side * 0.013]),
            np.array([0.145, 0.490, Z_MID + side * 0.050]),
            REAR_AXLE + np.array([0.004, 0.006, side * 0.056]), 14
        )
        add_swept_tube(frame, ss_pts, np.linspace(0.0095, 0.0065, 14), np.linspace(0.0065, 0.0052, 14), shape="blade", n_seg=14)
        # Sculpted deep-to-slim tapered chainstays (exact Ultra-Road signature profile!)
        cs_pts = sample_bezier(
            BB + np.array([-0.012, -0.004, side * 0.028]),
            np.array([0.205, 0.306, Z_MID + side * 0.054]),
            REAR_AXLE + np.array([0.004, -0.003, side * 0.056]), 12
        )
        add_swept_tube(frame, cs_pts, np.linspace(0.020, 0.009, 12), np.linspace(0.0095, 0.0062, 12), shape="squoval", n_seg=14)

    # ------------------------------------------------------------------
    # BRUSHED SILVER-PEWTER 'RIBBLE' WORDMARK ON UPPER-MID DOWN TUBE (matched to photo!)
    # ------------------------------------------------------------------
    dt_word_p0 = np.array([0.556, 0.448, Z_MID + 0.002])
    dt_word_p1 = np.array([0.748, 0.668, Z_MID + 0.002])
    add_holographic_ribble_wordmark(
        [dt_logo], dt_word_p0, dt_word_p1, frame_hz,
        height=0.036, length=0.250, proud=0.0030,
        font_px=56, spacing=9, step_r=1
    )

    # Rich Metallic Gunmetal Slate Steel-Blue ("RibbleRoad" is in garage_pair.gd PAINT so Garage overrides still work!)
    # Calibrated for Garage studio lighting (ambient 0.82 + key 1.95) so it renders rich slate steel-blue (#5a6e82)
    # with high contrast for the brushed-silver RIBBLE wordmark!
    parts = [
        ("RibbleRoad",      [0.048, 0.072, 0.108, 1.0], 0.85, 0.0, frame.finalize()),
        ("RibbleRoadPost",  [0.018, 0.020, 0.026, 1.0], 0.85, 0.0, post.finalize()),
        ("RibbleRoadLogo",  [0.80,  0.83,  0.87,  1.0], 0.65, 0.10, dt_logo.finalize()),
        ("RibbleRoadFork",  [0.82,  0.85,  0.89,  1.0], 0.72, 0.08, fork_logo.finalize()),
    ]
    return parts


def render_overlay_check(out_png):
    """Side-by-side comparison: User's Real Photo vs Our 3D Ribble_Ultra_Road_Male.glb (+Z drive side)!"""
    ref_rgba = Image.open(REF_PHOTO).convert("RGBA")
    bg = Image.new("RGBA", ref_rgba.size, (255, 255, 255, 255))
    ref = Image.alpha_composite(bg, ref_rgba).convert("RGB")
    W, H = 960, 540
    ref_r = ref.resize((W, H), Image.Resampling.LANCZOS)

    b = open(os.path.join(V14, "Ribble_Ultra_Road_Male.glb"), "rb").read()
    jl = struct.unpack_from("<I", b, 12)[0]
    j = json.loads(b[20:20 + jl]); bo = 20 + jl + 8
    def acc(i):
        a = j["accessors"][i]; bv = j["bufferViews"][a["bufferView"]]
        off = bo + bv.get("byteOffset", 0) + a.get("byteOffset", 0)
        dt = {5126: np.float32, 5123: np.uint16, 5125: np.uint32, 5121: np.uint8}[a["componentType"]]
        cnt = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
        return np.frombuffer(b, dtype=dt, count=a["count"] * cnt, offset=off).reshape(-1, cnt) if cnt > 1 else np.frombuffer(b, dtype=dt, count=a["count"], offset=off)

    panel = Image.new("RGB", (W, H), (252, 253, 255))
    dr = ImageDraw.Draw(panel)
    def px(x, y):
        return (int((x + 0.42) / 1.84 * W), int(H - (y + 0.04) / 1.06 * H))
    bike = [m for m in j["meshes"] if m["name"] == "Bike"][0]
    for pr in bike["primitives"]:
        mat = j["materials"][pr["material"]]
        mname = mat["name"]
        col_f = mat.get("pbrMetallicRoughness", {}).get("baseColorFactor", [0.8, 0.8, 0.8, 1.0])
        rgb = tuple(int(min(255, max(0, (c ** (1.0 / 2.2)) * 255))) for c in col_f[:3])
        if mname in ("Tyre", "Ink"):
            rgb = (36, 40, 48)
        elif mname == "RibbleRoad":
            rgb = (94, 114, 134)
        elif mname == "RibbleRoadPost":
            rgb = (34, 38, 46)
        pos = acc(pr["attributes"]["POSITION"])
        tris = acc(pr["indices"]).reshape(-1, 3)
        is_decal = mname in ("RibbleRoadLogo", "RibbleRoadFork")
        for t in tris:
            if is_decal and pos[t, 2].mean() < Z_MID:
                continue
            dr.polygon([px(pos[i, 0], pos[i, 1]) for i in t], fill=rgb)

    sheet = Image.new("RGB", (W, H * 2), (255, 255, 255))
    sheet.paste(ref_r, (0, 0))
    sheet.paste(panel, (0, H))
    dr_s = ImageDraw.Draw(sheet)
    dr_s.text((16, 12), "REFERENCE PHOTO: RIBBLE ULTRA-ROAD", fill=(30, 35, 45))
    dr_s.text((16, H + 12), "OUR 3D MODEL: Ribble_Ultra_Road_Male.glb (LOCKED RIDER FIT)", fill=(30, 35, 45))
    sheet.save(out_png)
    print(f"Saved comparison -> {out_png}")


def main():
    parts = build_exact_ribble_ultra_road()
    for sex in ("Male", "Female"):
        donor = os.path.join(V14, f"Canyon_{sex}.glb")
        inject_frame_into_glb(donor, os.path.join(V14, f"Ribble_Ultra_Road_{sex}.glb"), parts)
    render_overlay_check(r"C:\Users\cwest\.gemini\antigravity\brain\3418e992-6e6e-41ac-b066-91201c3d1f6d\ribble_road_photo_compare.png")


if __name__ == "__main__":
    main()
