"""Model distinct 3D Ribble Ultra SL R & Ribble Ultra-Road bike frames inside the
garage_v14 rig (Ribble_Ultra_SLR_Male/Female.glb, Ribble_Ultra_Road_Male/Female.glb).

Saddle, handlebars/stem, bottom bracket, cranks, pedals, wheels, and animated Male/Female
rider skeletons are preserved verbatim from Canyon_Male.glb / Canyon_Female.glb so rider
contact points (hands, hips, feet) stay 100% locked.
"""
import os
import sys
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_canyon_bikes import (
    ROOT, V14, Z_MID, Z_POST, Z_STEM,
    BB, REAR_AXLE, FRONT_AXLE, SADDLE_CLAMP, STEM_BASE,
    MeshBuilder, add_swept_tube, sample_bezier, sample_line, add_box,
    inject_frame_into_glb,
)
from PIL import Image, ImageDraw
import struct, json

# Crisp geometric RIBBLE block lettering ([x0, y0, x1, y1] strokes in [0..1] x [0..1])
RIBBLE_LETTERS = {
    "R": [
        (0.0, 0.0, 0.19, 1.0), (0.0, 0.84, 0.88, 1.0), (0.78, 0.50, 0.96, 0.92),
        (0.0, 0.46, 0.88, 0.60), (0.50, 0.30, 0.72, 0.52), (0.68, 0.0, 0.92, 0.36),
    ],
    "I": [(0.36, 0.0, 0.64, 1.0)],
    "B": [
        (0.0, 0.0, 0.19, 1.0), (0.0, 0.84, 0.86, 1.0), (0.0, 0.44, 0.88, 0.58),
        (0.0, 0.0, 0.88, 0.16), (0.76, 0.54, 0.94, 0.90), (0.80, 0.08, 0.98, 0.48),
    ],
    "L": [(0.0, 0.0, 0.19, 1.0), (0.0, 0.0, 0.94, 0.16)],
    "E": [(0.0, 0.0, 0.19, 1.0), (0.0, 0.84, 0.96, 1.0), (0.0, 0.44, 0.82, 0.58), (0.0, 0.0, 0.96, 0.16)],
}


def add_ribble_wordmark(mb: MeshBuilder, dt_start, dt_end, tube_rz_fn, height=0.026,
                        length=0.29, t0=0.16, t1=0.82, proud=0.0016):
    """Place crisp geometric 3D 'RIBBLE' lettering along both sides of the down tube."""
    p0 = np.asarray(dt_start, dtype=np.float64)
    p1 = np.asarray(dt_end, dtype=np.float64)
    axis = p1 - p0
    axis_len = np.linalg.norm(axis)
    u_dir = axis / axis_len
    z_axis = np.array([0.0, 0.0, 1.0], dtype=np.float64)
    v_dir = np.cross(z_axis, u_dir)
    v_dir /= np.linalg.norm(v_dir)
    if v_dir[1] < 0:
        v_dir = -v_dir

    word = "RIBBLE"
    n_let = len(word)
    pitch = length / n_let
    let_w = pitch * 0.68
    s_start = axis_len * t0 + (axis_len * (t1 - t0) - length) * 0.5

    for side in (-1.0, 1.0):
        for li, ch in enumerate(word):
            idx_pos = li if side > 0 else (n_let - 1 - li)
            for (x0, y0, x1, y1) in RIBBLE_LETTERS[ch]:
                if side < 0:
                    lx0, lx1 = 1.0 - x1, 1.0 - x0
                else:
                    lx0, lx1 = x0, x1
                s_mid = s_start + idx_pos * pitch + (lx0 + lx1) * 0.5 * let_w
                t_norm = s_mid / axis_len
                v_off = ((y0 + y1) * 0.5 - 0.5) * height
                rz = tube_rz_fn(t_norm)
                ctr = p0 + u_dir * s_mid + v_dir * v_off + z_axis * (side * (rz + proud * 0.5))
                hx = max(0.001, (lx1 - lx0) * 0.5 * let_w)
                hy = max(0.001, (y1 - y0) * 0.5 * height)
                hz = proud * 0.65
                add_box(mb, ctr, u_dir, v_dir, z_axis * side, hx, hy, hz)


# --------------------------------------------------------------------------- Ribble Ultra SL R
def build_ribble_ultra_slr():
    """Ribble Ultra SL R — extreme sculpted British aero flagship:
    - Deepest truncated-airfoil down tube (0.078m chord) fairing directly into wide BB & fork crown
    - Aggressive flat aero top tube (y=0.816 -> 0.848) with sharp sculpted nose
    - Deep airfoil seat tube with concave rear-wheel cutout + deep blade aero carbon seatpost
    - Broad-shouldered wide aero fork blades (0.060m chord at crown -> 0.042m)
    - Lowest ultra-dropped aero seatstays (y=0.595) + massive boxed chainstays
    - Bold 3D 'RIBBLE' wordmark & aero contrast seat-cluster/fork-crown trim
    """
    frame = MeshBuilder()
    post = MeshBuilder()
    logo = MeshBuilder()
    accent = MeshBuilder()

    ht_top = np.array([0.779, 0.851, Z_STEM], dtype=np.float64)
    ht_bot = np.array([0.838, 0.668, Z_MID + 0.002], dtype=np.float64)
    st_dir = SADDLE_CLAMP - BB
    st_dir /= np.linalg.norm(st_dir)
    st_top = BB + st_dir * ((0.816 - BB[1]) / st_dir[1])
    st_top[2] = Z_POST

    # 1. Deep Sculpted Aero Head Tube + integrated aero fairing into stem
    ht_pts = sample_line(ht_bot + np.array([0.006, -0.014, 0.0]), ht_top + np.array([-0.002, 0.006, 0.0]), 10)
    ht_rx = np.linspace(0.041, 0.034, len(ht_pts))
    ht_rz = np.linspace(0.023, 0.019, len(ht_pts))
    add_swept_tube(frame, ht_pts, ht_rx, ht_rz, shape="kamm", n_seg=20)

    sp_pts = sample_line(ht_top - np.array([0.0, 0.004, 0.0]), STEM_BASE + np.array([0.0, 0.008, 0.0]), 5)
    add_swept_tube(accent, sp_pts, np.full(5, 0.027), np.full(5, 0.016), shape="kamm", n_seg=16)

    # 2. Aggressive Flat Aero Top Tube (slightly arched aero back, flat upper deck)
    tt_p0 = st_top + np.array([0.002, -0.014, 0.0])
    tt_mid = np.array([0.525, 0.828, Z_STEM])
    tt_p1 = ht_top + np.array([-0.012, -0.014, 0.0])
    tt_pts = sample_bezier(tt_p0, tt_mid, tt_p1, 12)
    tt_rx = np.linspace(0.018, 0.026, len(tt_pts))
    tt_rz = np.linspace(0.018, 0.023, len(tt_pts))
    add_swept_tube(frame, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)

    # 3. Massive Sculpted Ultra SL R Down Tube (deepest front wheel fairing + broad aero wall)
    dt_p0 = BB + np.array([0.018, 0.020, 0.0])
    dt_mid = np.array([0.640, 0.480, Z_MID + 0.001])  # subtle concave front-wheel tuck!
    dt_p1 = ht_bot + np.array([-0.010, 0.026, 0.0])
    dt_pts = sample_bezier(dt_p0, dt_mid, dt_p1, 16)
    dt_rx = np.linspace(0.038, 0.041, len(dt_pts))   # 78-82mm massive aero chord!
    dt_rz = np.linspace(0.026, 0.022, len(dt_pts))
    add_swept_tube(frame, dt_pts, dt_rx, dt_rz, shape="kamm", n_seg=22)

    # Sculpted Aero BB Shell
    bb_pts = sample_line(BB + np.array([0.0, 0.0, -0.039]), BB + np.array([0.0, 0.0, 0.039]), 6)
    add_swept_tube(frame, bb_pts, np.full(6, 0.038), np.full(6, 0.038), shape="round", n_seg=18,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 4. Deep Aero Seat Tube with Pronounced Rear-Wheel Cutout Curve
    st_mid = BB + st_dir * 0.24 + np.array([0.015, 0.0, 0.0])
    st_pts = sample_bezier(BB + np.array([0.0, 0.006, 0.0]), st_mid, st_top, 16)
    st_rx = np.linspace(0.034, 0.028, len(st_pts))
    st_rz = np.linspace(0.021, 0.015, len(st_pts))
    add_swept_tube(frame, st_pts, st_rx, st_rz, shape="kamm", n_seg=20)

    # 5. Deep Blade Aero Carbon Seatpost -> exact locked SADDLE_CLAMP!
    post_pts = sample_line(st_top - st_dir * 0.018, SADDLE_CLAMP + np.array([0.0, -0.002, 0.0]), 10)
    post_rx = np.linspace(0.024, 0.020, len(post_pts))
    post_rz = np.linspace(0.010, 0.009, len(post_pts))
    add_swept_tube(post, post_pts, post_rx, post_rz, shape="d_post", n_seg=18)
    col_pts = sample_line(st_top - st_dir * 0.012, st_top + st_dir * 0.008, 4)
    add_swept_tube(accent, col_pts, np.full(4, 0.028), np.full(4, 0.015), shape="kamm", n_seg=16)

    # 6. Broad-Shouldered Ultra-Wide Aero Fork Blades (signature Ultra SL R stance!)
    crown_c = ht_bot + np.array([0.008, -0.008, 0.0])
    for side in (-1.0, 1.0):
        f0 = crown_c + np.array([0.0, 0.006, side * 0.028])
        f1 = np.array([0.910, 0.565, Z_MID + side * 0.060])
        f2 = FRONT_AXLE + np.array([0.0, 0.0, side * 0.056])
        f_pts = sample_bezier(f0, f1, f2, 12)
        f_rx = np.linspace(0.032, 0.021, len(f_pts))  # huge 64mm crown chord -> 42mm tip!
        f_rz = np.linspace(0.011, 0.008, len(f_pts))
        add_swept_tube(frame, f_pts, f_rx, f_rz, shape="blade", n_seg=16)
        add_box(accent, FRONT_AXLE + np.array([0.0, 0.0, side * 0.056]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.014, 0.014, 0.0055)
    cr_pts = sample_line(crown_c + np.array([0.004, -0.006, -0.035]), crown_c + np.array([0.004, -0.006, 0.035]), 6)
    add_swept_tube(frame, cr_pts, np.full(6, 0.029), np.full(6, 0.020), shape="squoval", n_seg=14,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 7. Super-Dropped Aero Seatstays (join seat tube VERY LOW at y=0.595!)
    ss_join = BB + st_dir * ((0.595 - BB[1]) / st_dir[1])
    for side in (-1.0, 1.0):
        s0 = ss_join + np.array([-0.014, 0.0, side * 0.013])
        s1 = np.array([0.168, 0.480, Z_MID + side * 0.053])
        s2 = REAR_AXLE + np.array([0.004, 0.006, side * 0.058])
        ss_pts = sample_bezier(s0, s1, s2, 12)
        ss_rx = np.linspace(0.013, 0.0095, len(ss_pts))
        ss_rz = np.linspace(0.0075, 0.006, len(ss_pts))
        add_swept_tube(frame, ss_pts, ss_rx, ss_rz, shape="blade", n_seg=14)

    # 8. Deep Boxy Aero Chainstays
    for side in (-1.0, 1.0):
        c0 = BB + np.array([-0.008, -0.002, side * 0.032])
        c1 = np.array([0.210, 0.296, Z_MID + side * 0.056])
        c2 = REAR_AXLE + np.array([0.004, -0.004, side * 0.058])
        cs_pts = sample_bezier(c0, c1, c2, 12)
        cs_rx = np.linspace(0.020, 0.011, len(cs_pts))
        cs_rz = np.linspace(0.011, 0.007, len(cs_pts))
        add_swept_tube(frame, cs_pts, cs_rx, cs_rz, shape="squoval", n_seg=14)
        add_box(accent, REAR_AXLE + np.array([0.0, 0.0, side * 0.058]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.014, 0.014, 0.006)

    # 9. Bold 3D 'RIBBLE' Wordmark along the deep aero down tube + signature Ribble fork/top-tube accent
    add_ribble_wordmark(logo, dt_p0, dt_p1, lambda t: 0.026 * (1 - t) + 0.022 * t,
                        height=0.030, length=0.310, t0=0.14, t1=0.84, proud=0.0020)
    # Two-tone dark aero band across rear seat cluster
    for side in (-1.0, 1.0):
        tt_dir = tt_p1 - tt_p0
        tt_l = np.linalg.norm(tt_dir)
        tt_u = tt_dir / tt_l
        tt_v = np.cross([0, 0, 1], tt_u); tt_v /= np.linalg.norm(tt_v)
        if tt_v[1] < 0: tt_v = -tt_v
        ctr = tt_p0 + tt_u * (tt_l * 0.28) + tt_v * 0.003 + np.array([0, 0, side * 0.020])
        add_box(accent, ctr, tt_u, tt_v, [0, 0, side], 0.085, 0.0045, 0.0014)

    return [
        ("RibbleUltra", [0.014, 0.16, 0.24, 1.0], 0.36, 0.16, frame.finalize()),
        ("RibblePost", [0.018, 0.022, 0.032, 1.0], 0.65, 0.05, post.finalize()),
        ("RibbleLogo", [0.96, 0.97, 0.99, 1.0], 0.32, 0.0, logo.finalize()),
        ("RibbleAccent", [0.014, 0.018, 0.026, 1.0], 0.52, 0.10, accent.finalize()),
    ]


# --------------------------------------------------------------------------- Ribble Ultra-Road
def build_ribble_ultra_road():
    """Ribble Ultra-Road — refined semi-aero all-road / endurance carbon roadster:
    - Noticeably sloped endurance top tube (y=0.774 -> 0.844) exposing sleek carbon seatpost
    - Medium-deep truncated-D aero down tube (0.054m chord — balanced between climber & full aero)
    - Mid-dropped comfort-bowed seatstays (y=0.675 with subtle vertical compliance arc!)
    - Clean tapered semi-aero carbon fork (0.044m -> 0.030m) with gentle forward sweep
    - Slender D-shaped compliance carbon seatpost -> exact locked SADDLE_CLAMP
    - Crisp 3D 'RIBBLE' wordmark & subtle metallic contrast trim
    """
    frame = MeshBuilder()
    post = MeshBuilder()
    logo = MeshBuilder()
    accent = MeshBuilder()

    ht_top = np.array([0.779, 0.849, Z_STEM], dtype=np.float64)
    ht_bot = np.array([0.836, 0.676, Z_MID + 0.002], dtype=np.float64)
    st_dir = SADDLE_CLAMP - BB
    st_dir /= np.linalg.norm(st_dir)
    st_top = BB + st_dir * ((0.774 - BB[1]) / st_dir[1])  # Sloped endurance cluster y=0.774!
    st_top[2] = Z_POST

    # 1. Refined Semi-Aero Tapered Head Tube
    ht_pts = sample_line(ht_bot + np.array([0.003, -0.008, 0.0]), ht_top + np.array([-0.001, 0.004, 0.0]), 10)
    ht_rx = np.linspace(0.029, 0.025, len(ht_pts))
    ht_rz = np.linspace(0.021, 0.019, len(ht_pts))
    add_swept_tube(frame, ht_pts, ht_rx, ht_rz, shape="kamm", n_seg=18)

    sp_pts = sample_line(ht_top - np.array([0.0, 0.003, 0.0]), STEM_BASE + np.array([0.0, 0.007, 0.0]), 5)
    add_swept_tube(accent, sp_pts, np.full(5, 0.020), np.full(5, 0.016), shape="kamm", n_seg=16)

    # 2. Sloped Endurance Semi-Aero Top Tube (distinct compact endurance stance!)
    tt_p0 = st_top + np.array([0.002, -0.011, 0.0])
    tt_p1 = ht_top + np.array([-0.010, -0.013, 0.0])
    tt_pts = sample_line(tt_p0, tt_p1, 10)
    tt_rx = np.linspace(0.014, 0.019, len(tt_pts))
    tt_rz = np.linspace(0.016, 0.020, len(tt_pts))
    add_swept_tube(frame, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)

    # 3. Semi-Aero Truncated-D Down Tube (54mm chord — sleek, fast, all-road capable)
    dt_p0 = BB + np.array([0.014, 0.016, 0.0])
    dt_p1 = ht_bot + np.array([-0.009, 0.021, 0.0])
    dt_pts = sample_line(dt_p0, dt_p1, 14)
    dt_rx = np.linspace(0.027, 0.029, len(dt_pts))
    dt_rz = np.linspace(0.022, 0.019, len(dt_pts))
    add_swept_tube(frame, dt_pts, dt_rx, dt_rz, shape="kamm", n_seg=20)

    # Smooth BB Shell
    bb_pts = sample_line(BB + np.array([0.0, 0.0, -0.036]), BB + np.array([0.0, 0.0, 0.036]), 6)
    add_swept_tube(frame, bb_pts, np.full(6, 0.031), np.full(6, 0.031), shape="round", n_seg=16,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 4. Tapered D-Section Seat Tube
    st_pts = sample_line(BB + np.array([0.0, 0.005, 0.0]), st_top, 12)
    st_rx = np.linspace(0.022, 0.019, len(st_pts))
    st_rz = np.linspace(0.018, 0.0155, len(st_pts))
    add_swept_tube(frame, st_pts, st_rx, st_rz, shape="d_post", n_seg=18)

    # 5. Tall Exposed Compliance Carbon D-Seatpost -> exact locked SADDLE_CLAMP!
    post_pts = sample_line(st_top - st_dir * 0.016, SADDLE_CLAMP + np.array([0.0, -0.002, 0.0]), 12)
    post_rx = np.linspace(0.0145, 0.0130, len(post_pts))
    post_rz = np.linspace(0.0115, 0.0110, len(post_pts))
    add_swept_tube(post, post_pts, post_rx, post_rz, shape="d_post", n_seg=16)
    col_pts = sample_line(st_top - st_dir * 0.010, st_top + st_dir * 0.006, 4)
    add_swept_tube(accent, col_pts, np.full(4, 0.020), np.full(4, 0.016), shape="d_post", n_seg=16)

    # 6. Gently Swept Semi-Aero Endurance Carbon Fork
    crown_c = ht_bot + np.array([0.005, -0.006, 0.0])
    for side in (-1.0, 1.0):
        f0 = crown_c + np.array([0.0, 0.005, side * 0.022])
        f1 = np.array([0.900, 0.515, Z_MID + side * 0.056])  # subtle swept endurance rake
        f2 = FRONT_AXLE + np.array([0.0, 0.0, side * 0.055])
        f_pts = sample_bezier(f0, f1, f2, 12)
        f_rx = np.linspace(0.023, 0.015, len(f_pts))
        f_rz = np.linspace(0.0095, 0.007, len(f_pts))
        add_swept_tube(frame, f_pts, f_rx, f_rz, shape="blade", n_seg=16)
        add_box(accent, FRONT_AXLE + np.array([0.0, 0.0, side * 0.055]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.012, 0.012, 0.005)
    cr_pts = sample_line(crown_c + np.array([0.003, -0.005, -0.030]), crown_c + np.array([0.003, -0.005, 0.030]), 6)
    add_swept_tube(frame, cr_pts, np.full(6, 0.022), np.full(6, 0.016), shape="squoval", n_seg=14,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 7. Mid-Dropped Bowed Endurance Seatstays (y=0.675 with subtle comfort curve!)
    ss_join = BB + st_dir * ((0.675 - BB[1]) / st_dir[1])
    for side in (-1.0, 1.0):
        s0 = ss_join + np.array([-0.009, 0.0, side * 0.012])
        s1 = np.array([0.140, 0.545, Z_MID + side * 0.050])  # subtle upward comfort bow!
        s2 = REAR_AXLE + np.array([0.004, 0.005, side * 0.058])
        ss_pts = sample_bezier(s0, s1, s2, 12)
        ss_rx = np.linspace(0.0095, 0.0070, len(ss_pts))
        ss_rz = np.linspace(0.0075, 0.0060, len(ss_pts))
        add_swept_tube(frame, ss_pts, ss_rx, ss_rz, shape="squoval", n_seg=14)

    # 8. Slightly Dropped All-Road Chainstays (extra tyre clearance)
    for side in (-1.0, 1.0):
        c0 = BB + np.array([-0.007, -0.004, side * 0.028])
        c1 = np.array([0.205, 0.288, Z_MID + side * 0.056])  # dropped for all-road tyre clearance
        c2 = REAR_AXLE + np.array([0.004, -0.004, side * 0.058])
        cs_pts = sample_bezier(c0, c1, c2, 12)
        cs_rx = np.linspace(0.015, 0.009, len(cs_pts))
        cs_rz = np.linspace(0.0095, 0.006, len(cs_pts))
        add_swept_tube(frame, cs_pts, cs_rx, cs_rz, shape="squoval", n_seg=14)
        add_box(accent, REAR_AXLE + np.array([0.0, 0.0, side * 0.058]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.012, 0.012, 0.0055)

    # 9. Crisp 3D 'RIBBLE' Wordmark + subtle top-tube stripe
    add_ribble_wordmark(logo, dt_p0, dt_p1, lambda t: 0.022 * (1 - t) + 0.019 * t,
                        height=0.025, length=0.295, t0=0.16, t1=0.82, proud=0.0018)
    for side in (-1.0, 1.0):
        tt_dir = tt_p1 - tt_p0
        tt_l = np.linalg.norm(tt_dir)
        tt_u = tt_dir / tt_l
        tt_v = np.cross([0, 0, 1], tt_u); tt_v /= np.linalg.norm(tt_v)
        if tt_v[1] < 0: tt_v = -tt_v
        ctr = tt_p0 + tt_u * (tt_l * 0.55) + tt_v * 0.005 + np.array([0, 0, side * 0.0185])
        add_box(accent, ctr, tt_u, tt_v, [0, 0, side], 0.120, 0.0028, 0.0012)

    return [
        ("RibbleRoad", [0.032, 0.105, 0.245, 1.0], 0.38, 0.14, frame.finalize()),
        ("RibbleRoadPost", [0.018, 0.022, 0.032, 1.0], 0.65, 0.05, post.finalize()),
        ("RibbleRoadLogo", [0.96, 0.97, 0.99, 1.0], 0.35, 0.0, logo.finalize()),
        ("RibbleRoadAccent", [0.015, 0.019, 0.028, 1.0], 0.55, 0.10, accent.finalize()),
    ]


def render_ribble_pair_preview(out_png):
    models = [
        ("RIBBLE ULTRA SL R", os.path.join(V14, "Ribble_Ultra_SLR_Male.glb")),
        ("RIBBLE ULTRA-ROAD", os.path.join(V14, "Ribble_Ultra_Road_Male.glb")),
    ]
    W, H = 640, 480
    sheet = Image.new("RGB", (W * 2, H), (22, 26, 34))
    for idx_m, (title, path) in enumerate(models):
        b = open(path, "rb").read()
        jl = struct.unpack_from("<I", b, 12)[0]
        j = json.loads(b[20:20 + jl]); bo = 20 + jl + 8
        def acc(i):
            a = j["accessors"][i]; bv = j["bufferViews"][a["bufferView"]]
            off = bo + bv.get("byteOffset", 0) + a.get("byteOffset", 0)
            dt = {5126: np.float32, 5123: np.uint16, 5125: np.uint32, 5121: np.uint8}[a["componentType"]]
            cnt = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
            return np.frombuffer(b, dtype=dt, count=a["count"] * cnt, offset=off).reshape(-1, cnt) if cnt > 1 else np.frombuffer(b, dtype=dt, count=a["count"], offset=off)

        panel = Image.new("RGB", (W, H), (24, 28, 36))
        dr = ImageDraw.Draw(panel)
        def px(x, y):
            return (int((x + 0.42) / 1.84 * W), int(H - (y + 0.06) / 1.18 * H))
        for gx in np.arange(-0.4, 1.41, 0.1):
            dr.line([px(gx, -0.05), px(gx, 1.15)], fill=(38, 44, 54))
        for gy in np.arange(0.0, 1.15, 0.1):
            dr.line([px(-0.4, gy), px(1.4, gy)], fill=(38, 44, 54))

        bike = [m for m in j["meshes"] if m["name"] == "Bike"][0]
        for pr in bike["primitives"]:
            mat = j["materials"][pr["material"]]
            col_f = mat.get("pbrMetallicRoughness", {}).get("baseColorFactor", [0.8, 0.8, 0.8, 1.0])
            rgb = tuple(int(min(255, max(0, (c ** (1.0 / 2.2)) * 255))) for c in col_f[:3])
            if mat["name"] in ("Tyre", "Ink"):
                rgb = (50, 56, 68)
            elif mat["name"] == "Carbon":
                rgb = (185, 170, 95)
            pos = acc(pr["attributes"]["POSITION"])
            tris = acc(pr["indices"]).reshape(-1, 3)
            for t in tris:
                dr.polygon([px(pos[i, 0], pos[i, 1]) for i in t], fill=rgb)
        for pt, col in ((SADDLE_CLAMP, (80, 255, 120)), (STEM_BASE, (80, 255, 120)), (BB, (255, 220, 60))):
            cx, cy = px(pt[0], pt[1])
            dr.line([(cx - 8, cy), (cx + 8, cy)], fill=col, width=2)
            dr.line([(cx, cy - 8), (cx, cy + 8)], fill=col, width=2)
        dr.text((16, 12), title, fill=(245, 248, 255))
        sheet.paste(panel, (idx_m * W, 0))
    sheet.save(out_png)
    print(f"Saved preview -> {out_png}")


def main():
    slr_parts = build_ribble_ultra_slr()
    road_parts = build_ribble_ultra_road()
    for sex in ("Male", "Female"):
        donor = os.path.join(V14, f"Canyon_{sex}.glb")
        inject_frame_into_glb(donor, os.path.join(V14, f"Ribble_Ultra_SLR_{sex}.glb"), slr_parts)
        inject_frame_into_glb(donor, os.path.join(V14, f"Ribble_Ultra_Road_{sex}.glb"), road_parts)
    preview_out = r"C:\Users\cwest\.gemini\antigravity\brain\3418e992-6e6e-41ac-b066-91201c3d1f6d\ribble_pair_orthographic.png"
    render_ribble_pair_preview(preview_out)


if __name__ == "__main__":
    main()
