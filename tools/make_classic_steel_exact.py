"""Exact photo-matched 3D Classic Steel Road Frame builder for Veloscape's starter Basic Steel Bike.

Traces the exact real-world classic round-tube steel road bike silhouette 1:1 from the user's
reference photo (powder sky-blue custom steel disc road bike), calibrated directly onto
Veloscape's locked garage_v14 rider-fit anchors (Rear Axle, Front Axle, Bottom Bracket,
Saddle Clamp, and Stem Base) so both Male and Female riders fit cleanly.

Authentic classic steel details:
- Dead-horizontal pencil-slim round steel top tube (classic double-diamond triangle!)
- High-joined pencil-slim round steel seatstays meeting right at the top-tube / seat-tube cluster
- Straight slim round steel seat tube + colour-matched seatmast with dark anodized seat collar
- Slim round steel down tube + classic straight cylindrical head tube with black external headset cups
- Straight tapered colour-matched disc fork with crisp crown separation ring
- Slim round tapered steel chainstays + compact dropouts + tiny silver bottle-boss rivets
- Authentic Powder Sky-Blue enamel finish (material "Original" so Garage paints still override!)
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

REF_PHOTO = r"C:\Users\cwest\.gemini\antigravity\brain\3418e992-6e6e-41ac-b066-91201c3d1f6d\.user_uploaded\media_1797606054590_3f6b5e76.jpg"


def build_exact_classic_steel():
    """Build the EXACT Classic Round-Tube Steel road bike traced 1:1 from classic_steel_grid.png!"""
    frame = MeshBuilder()     # Powder Sky-Blue steel tubes ("Original" -> supports Garage paint overrides!)
    hardware = MeshBuilder()  # Crisp black anodized headset cups, seat collar, spacers, saddle clamp
    chrome = MeshBuilder()    # Subtle brushed chrome bottle-boss rivets & dropout hardware

    # ------------------------------------------------------------------
    # EXACT CLASSIC DOUBLE-DIAMOND STEEL GEOMETRY (traced from classic_steel_grid.png)
    # ------------------------------------------------------------------
    # Key frame nodes along exact rider-fit axes:
    st_cluster = np.array([0.256, 0.772, Z_MID + 0.002])   # Seat-tube / top-tube / high seatstay cluster
    ht_top     = np.array([0.790, 0.828, Z_STEM])          # Top of steel head tube (under upper headset cup)
    ht_bot     = np.array([0.846, 0.674, Z_MID + 0.002])   # Bottom of steel head tube (above lower headset cup)
    ht_tt_join = np.array([0.802, 0.794, Z_MID + 0.002])   # Top tube -> head tube weld (just below upper cup)
    ht_dt_join = np.array([0.834, 0.706, Z_MID + 0.002])   # Down tube -> head tube weld (just above lower cup)
    fork_crown = np.array([0.854, 0.654, Z_MID + 0.002])   # Fork crown just below black lower headset cup

    # 1. Straight cylindrical steel head tube (r = 0.0185m = 37mm classic OS steel!)
    ht_pts = sample_line(ht_bot, ht_top, 10)
    add_swept_tube(frame, ht_pts, np.full(10, 0.0185), np.full(10, 0.0185), shape="round", n_seg=22)

    # Crisp black external headset cups (upper + lower) & spacer stack cleanly meeting locked STEM_BASE!
    ht_dir = ht_top - ht_bot
    ht_dir /= np.linalg.norm(ht_dir)
    # Upper headset cup + thin spacers up to STEM_BASE
    cup_u = sample_line(ht_top - ht_dir * 0.002, ht_top + ht_dir * 0.012, 5)
    add_swept_tube(hardware, cup_u, np.full(5, 0.0205), np.full(5, 0.0205), shape="round", n_seg=20)
    sp_pts = sample_line(ht_top + ht_dir * 0.010, STEM_BASE + np.array([0.0, 0.004, 0.0]), 5)
    add_swept_tube(hardware, sp_pts, np.full(5, 0.0155), np.full(5, 0.0155), shape="round", n_seg=18)
    # Lower external headset cup (iconic thin black ring separating head tube from fork crown!)
    cup_l = sample_line(ht_bot - ht_dir * 0.014, ht_bot + ht_dir * 0.003, 5)
    add_swept_tube(hardware, cup_l, np.full(5, 0.0210), np.full(5, 0.0210), shape="round", n_seg=20)

    # 2. DEAD-HORIZONTAL PENCIL-SLIM ROUND STEEL TOP TUBE (r = 0.0132m = 26.4mm!)
    tt_pts = sample_line(st_cluster + np.array([-0.004, 0.0, 0.0]), ht_tt_join + np.array([0.004, 0.0, 0.0]), 12)
    add_swept_tube(frame, tt_pts, np.full(12, 0.0132), np.full(12, 0.0132), shape="round", n_seg=20)

    # 3. PENCIL-SLIM ROUND STEEL DOWN TUBE (r = 0.0162m = 32.4mm!)
    dt_pts = sample_line(BB + np.array([0.004, 0.004, 0.0]), ht_dt_join, 14)
    add_swept_tube(frame, dt_pts, np.full(14, 0.0162), np.full(14, 0.0162), shape="round", n_seg=22)

    # 4. PENCIL-SLIM ROUND STEEL SEAT TUBE + INTEGRATED COLOUR-MATCHED SEATMAST!
    # Runs razor-straight from BB through st_cluster up to the seat collar at y=0.892,
    # then a crisp black anodized collar ring, then colour-matched seatmast topper up to locked SADDLE_CLAMP!
    st_axis = SADDLE_CLAMP - BB
    st_axis /= np.linalg.norm(st_axis)
    collar_p0 = BB + st_axis * 0.635   # y ~ 0.888
    collar_p1 = BB + st_axis * 0.648   # y ~ 0.900
    st_pts = sample_line(BB, collar_p0, 16)
    add_swept_tube(frame, st_pts, np.full(16, 0.0143), np.full(16, 0.0143), shape="round", n_seg=20)
    # Dark anodized machined seatmast collar ring (exact detail from the photo!)
    add_swept_tube(hardware, sample_line(collar_p0, collar_p1, 5), np.full(5, 0.0160), np.full(5, 0.0160), shape="round", n_seg=20)
    # Colour-matched seatmast topper rising cleanly to locked SADDLE_CLAMP
    topper_pts = sample_line(collar_p1, SADDLE_CLAMP + np.array([0.002, -0.006, 0.0]), 6)
    add_swept_tube(frame, topper_pts, np.full(6, 0.0146), np.full(6, 0.0146), shape="round", n_seg=20)
    # Compact silver/dark machined saddle rail clamp head under saddle
    sh_pts = sample_line(SADDLE_CLAMP + np.array([-0.020, -0.005, 0.0]), SADDLE_CLAMP + np.array([0.018, -0.005, 0.0]), 5)
    add_swept_tube(hardware, sh_pts, np.full(5, 0.0072), np.full(5, 0.0085), shape="round", n_seg=14)

    # 5. Classic brazed cylindrical Bottom Bracket shell (68mm English threaded!)
    bb_pts = sample_line(BB + np.array([0, 0, -0.036]), BB + np.array([0, 0, 0.036]), 6)
    add_swept_tube(frame, bb_pts, np.full(6, 0.0225), np.full(6, 0.0225), shape="round", n_seg=20, up_hint=[0, 1, 0])

    # 6. CLASSIC HIGH-JOINED PENCIL-SLIM ROUND STEEL SEATSTAYS (NO dropped stays — true classic steel!)
    for side in (-1.0, 1.0):
        ss_pts = sample_bezier(
            st_cluster + np.array([-0.006, -0.006, side * 0.011]),
            np.array([0.130, 0.560, Z_MID + side * 0.044]),
            REAR_AXLE + np.array([0.002, 0.006, side * 0.056]), 16
        )
        add_swept_tube(frame, ss_pts, np.linspace(0.0072, 0.0058, 16), np.linspace(0.0072, 0.0058, 16), shape="round", n_seg=14)

        # Classic slim round tapered steel chainstays
        cs_pts = sample_bezier(
            BB + np.array([-0.006, -0.004, side * 0.024]),
            np.array([0.202, 0.304, Z_MID + side * 0.052]),
            REAR_AXLE + np.array([0.002, -0.004, side * 0.056]), 14
        )
        add_swept_tube(frame, cs_pts, np.linspace(0.0122, 0.0076, 14), np.linspace(0.0108, 0.0072, 14), shape="round", n_seg=16)

        # Compact hooded forged steel rear dropout boss
        dp_pts = sample_line(
            REAR_AXLE + np.array([-0.006, -0.008, side * 0.056]),
            REAR_AXLE + np.array([0.012, 0.012, side * 0.056]), 4
        )
        add_swept_tube(frame, dp_pts, np.full(4, 0.0095), np.full(4, 0.0045), shape="squoval", n_seg=12)

    # 7. STRAIGHT TAPERED COLOUR-MATCHED DISC FORK (matched 1:1 to photo!)
    # Sculpted round crown right below the black lower headset cup
    cr_top = sample_line(ht_bot - ht_dir * 0.014, fork_crown - ht_dir * 0.006, 5)
    add_swept_tube(frame, cr_top, np.full(5, 0.0215), np.full(5, 0.0215), shape="round", n_seg=20)
    cr_bar = sample_line(fork_crown + np.array([0.0, -0.002, -0.032]), fork_crown + np.array([0.0, -0.002, 0.032]), 6)
    add_swept_tube(frame, cr_bar, np.full(6, 0.0185), np.full(6, 0.0150), shape="round", n_seg=16, up_hint=[0, 1, 0])
    for side in (-1.0, 1.0):
        f_pts = sample_bezier(
            fork_crown + np.array([0.0, -0.004, side * 0.028]),
            np.array([0.922, 0.498, Z_MID + side * 0.056]),
            FRONT_AXLE + np.array([0.0, 0.0, side * 0.054]), 16
        )
        add_swept_tube(frame, f_pts, np.linspace(0.0195, 0.0120, 16), np.linspace(0.0110, 0.0075, 16), shape="squoval", n_seg=16)

    # 8. Subtle authentic steel bottle-cage boss rivets on down tube & seat tube (just like the photo!)
    dt_dir = ht_dt_join - BB
    dt_len = np.linalg.norm(dt_dir)
    dt_u = dt_dir / dt_len
    dt_n = np.array([-dt_u[1], dt_u[0], 0.0])
    for frac in (0.32, 0.44):
        bp = BB + dt_u * (dt_len * frac) + dt_n * 0.0160
        add_swept_tube(chrome, sample_line(bp - dt_n * 0.002, bp + dt_n * 0.0035, 3),
                       np.full(3, 0.0032), np.full(3, 0.0032), shape="round", n_seg=10)
    st_n = np.array([st_axis[1], -st_axis[0], 0.0])
    for frac in (0.24, 0.36):
        bp = BB + st_axis * (0.52 * frac) + st_n * 0.0140
        add_swept_tube(chrome, sample_line(bp - st_n * 0.002, bp + st_n * 0.0035, 3),
                       np.full(3, 0.0030), np.full(3, 0.0030), shape="round", n_seg=10)

    # Authentic Powder Sky-Blue enamel ("Original" is in garage_pair.gd PAINT so custom paints still work!)
    # Calibrated for Garage studio lighting (ambient 0.82 + key 1.95) -> soft classic sky-blue (#8dc6e0)!
    parts = [
        ("Original",      [0.14, 0.34, 0.50, 1.0], 0.85, 0.0, frame.finalize()),
        ("SteelHardware", [0.020, 0.022, 0.028, 1.0], 0.80, 0.05, hardware.finalize()),
        ("SteelChrome",   [0.72, 0.75, 0.80, 1.0], 0.45, 0.35, chrome.finalize()),
    ]
    return parts


def render_overlay_check(out_png):
    """Side-by-side comparison: User's Real Photo vs Our 3D Classic_Steel_Male.glb!"""
    ref = Image.open(REF_PHOTO).convert("RGB")
    W, H = 960, 540
    ref_r = ref.resize((W, H), Image.Resampling.LANCZOS)

    b = open(os.path.join(V14, "Classic_Steel_Male.glb"), "rb").read()
    jl = struct.unpack_from("<I", b, 12)[0]
    j = json.loads(b[20:20 + jl]); bo = 20 + jl + 8
    def acc(i):
        a = j["accessors"][i]; bv = j["bufferViews"][a["bufferView"]]
        off = bo + bv.get("byteOffset", 0) + a.get("byteOffset", 0)
        dt = {5126: np.float32, 5123: np.uint16, 5125: np.uint32, 5121: np.uint8}[a["componentType"]]
        cnt = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
        return np.frombuffer(b, dtype=dt, count=a["count"] * cnt, offset=off).reshape(-1, cnt) if cnt > 1 else np.frombuffer(b, dtype=dt, count=a["count"], offset=off)

    panel = Image.new("RGB", (W, H), (248, 250, 253))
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
        elif mname == "Original":
            rgb = (142, 198, 224)
        elif mname == "SteelHardware":
            rgb = (28, 32, 38)
        pos = acc(pr["attributes"]["POSITION"])
        tris = acc(pr["indices"]).reshape(-1, 3)
        for t in tris:
            dr.polygon([px(pos[i, 0], pos[i, 1]) for i in t], fill=rgb)

    sheet = Image.new("RGB", (W, H * 2), (255, 255, 255))
    sheet.paste(ref_r, (0, 0))
    sheet.paste(panel, (0, H))
    dr_s = ImageDraw.Draw(sheet)
    dr_s.text((16, 12), "REFERENCE PHOTO: CLASSIC STEEL ROAD FRAME", fill=(255, 255, 255))
    dr_s.text((16, H + 12), "OUR 3D MODEL: Classic_Steel_Male.glb (LOCKED RIDER FIT)", fill=(30, 35, 45))
    sheet.save(out_png)
    print(f"Saved comparison -> {out_png}")


def main():
    parts = build_exact_classic_steel()
    for sex in ("Male", "Female"):
        donor = os.path.join(V14, f"Canyon_{sex}.glb")
        inject_frame_into_glb(donor, os.path.join(V14, f"Classic_Steel_{sex}.glb"), parts)
    render_overlay_check(r"C:\Users\cwest\.gemini\antigravity\brain\3418e992-6e6e-41ac-b066-91201c3d1f6d\classic_steel_photo_compare.png")


if __name__ == "__main__":
    main()
