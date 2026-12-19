"""Model distinct 3D Specialized Tarmac SL9, Aethos 2, & Roubaix bike frames inside the
garage_v14 rig (Specialized_Tarmac_SL9_Male/Female.glb, Specialized_Aethos_2_Male/Female.glb,
Specialized_Roubaix_Male/Female.glb).

Saddle, handlebars/stem, bottom bracket, cranks, pedals, wheels, and animated Male/Female
rider skeletons are preserved verbatim from Canyon_Male.glb / Canyon_Female.glb so rider
contact points (hands, hips, feet) stay 100% locked.
"""
import json
import os
import struct
import sys
import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_canyon_bikes import (
    ROOT, V14, Z_MID, Z_POST, Z_STEM,
    BB, REAR_AXLE, FRONT_AXLE, SADDLE_CLAMP, STEM_BASE,
    MeshBuilder, add_swept_tube, sample_bezier, sample_line, add_box,
    inject_frame_into_glb,
)

# Crisp geometric S-WORKS block lettering ([x0, y0, x1, y1] strokes in [0..1] x [0..1])
SWORKS_LETTERS = {
    "S": [
        (0.04, 0.84, 0.96, 1.0), (0.0, 0.50, 0.20, 0.92), (0.04, 0.44, 0.96, 0.58),
        (0.80, 0.08, 1.0, 0.50), (0.04, 0.0, 0.96, 0.16),
    ],
    "-": [(0.15, 0.44, 0.85, 0.58)],
    "W": [
        (0.0, 0.0, 0.18, 1.0), (0.82, 0.0, 1.0, 1.0), (0.41, 0.12, 0.59, 0.68),
        (0.14, 0.0, 0.44, 0.22), (0.56, 0.0, 0.86, 0.22),
    ],
    "O": [(0.0, 0.0, 1.0, 0.16), (0.0, 0.84, 1.0, 1.0), (0.0, 0.0, 0.19, 1.0), (0.81, 0.0, 1.0, 1.0)],
    "R": [
        (0.0, 0.0, 0.19, 1.0), (0.0, 0.84, 0.88, 1.0), (0.78, 0.50, 0.96, 0.92),
        (0.0, 0.46, 0.88, 0.60), (0.50, 0.30, 0.72, 0.52), (0.68, 0.0, 0.92, 0.36),
    ],
    "K": [
        (0.0, 0.0, 0.20, 1.0), (0.20, 0.42, 0.46, 0.58), (0.40, 0.54, 0.68, 0.78),
        (0.62, 0.74, 0.94, 1.0), (0.40, 0.24, 0.68, 0.48), (0.62, 0.0, 0.96, 0.28),
    ],
}


def add_sworks_wordmark(mb: MeshBuilder, dt_start, dt_end, tube_rz_fn, height=0.025,
                        length=0.31, t0=0.14, t1=0.84, proud=0.0017):
    """Place crisp geometric 3D 'S-WORKS' lettering along both sides of the down tube."""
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

    word = "S-WORKS"
    n_let = len(word)
    pitch = length / n_let
    let_w = pitch * 0.70
    s_start = axis_len * t0 + (axis_len * (t1 - t0) - length) * 0.5

    for side in (-1.0, 1.0):
        for li, ch in enumerate(word):
            idx_pos = li if side > 0 else (n_let - 1 - li)
            for (x0, y0, x1, y1) in SWORKS_LETTERS[ch]:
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


# --------------------------------------------------------------------------- Specialized Tarmac SL9
def build_tarmac_sl9():
    """Specialized S-Works Tarmac SL9 — WorldTour aero all-rounder:
    - Signature 'Speed Sniffer' forward-projecting aero nose-cone head tube!
    - Gently arched, tapering aero race top tube (y=0.798 -> 0.846)
    - Deep sculpted truncated-airfoil down tube (0.064m chord) & razor-trim aero seat tube
    - Dropped race seatstays (y=0.655) + crisp tapered race chainstays
    - Slim aero carbon seatpost -> exact locked SADDLE_CLAMP
    - Bold 3D 'S-WORKS' down-tube wordmark
    """
    frame = MeshBuilder()
    post = MeshBuilder()
    logo = MeshBuilder()
    accent = MeshBuilder()

    ht_top = np.array([0.781, 0.850, Z_STEM], dtype=np.float64)
    ht_bot = np.array([0.836, 0.674, Z_MID + 0.002], dtype=np.float64)
    st_dir = SADDLE_CLAMP - BB
    st_dir /= np.linalg.norm(st_dir)
    st_top = BB + st_dir * ((0.798 - BB[1]) / st_dir[1])
    st_top[2] = Z_POST

    # 1. Signature 'Speed Sniffer' Aero Head Tube (prominent forward nose cone bulge!)
    ht_mid = np.array([0.818, 0.770, Z_STEM])  # bows forward for the iconic Tarmac Speed Sniffer nose!
    ht_pts = sample_bezier(ht_bot + np.array([0.004, -0.010, 0.0]), ht_mid, ht_top + np.array([-0.002, 0.005, 0.0]), 12)
    # Deeper chord in the middle/upper nose cone (0.039m half-chord = 78mm nose!)
    ht_rx = np.array([0.032, 0.034, 0.036, 0.038, 0.039, 0.039, 0.038, 0.036, 0.034, 0.032, 0.030, 0.028])
    ht_rz = np.linspace(0.021, 0.018, len(ht_pts))
    add_swept_tube(frame, ht_pts, ht_rx, ht_rz, shape="kamm", n_seg=20)

    sp_pts = sample_line(ht_top - np.array([0.0, 0.003, 0.0]), STEM_BASE + np.array([0.0, 0.008, 0.0]), 5)
    add_swept_tube(accent, sp_pts, np.full(5, 0.023), np.full(5, 0.016), shape="kamm", n_seg=16)

    # 2. Gently Arched Tapering Tarmac Race Top Tube
    tt_p0 = st_top + np.array([0.002, -0.010, 0.0])
    tt_mid = np.array([0.525, 0.830, Z_STEM])
    tt_p1 = ht_top + np.array([-0.010, -0.013, 0.0])
    tt_pts = sample_bezier(tt_p0, tt_mid, tt_p1, 12)
    tt_rx = np.linspace(0.013, 0.022, len(tt_pts))
    tt_rz = np.linspace(0.014, 0.021, len(tt_pts))
    add_swept_tube(frame, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)

    # 3. Sculpted Tarmac Aero Down Tube (64mm chord — fast & lightweight)
    dt_p0 = BB + np.array([0.015, 0.016, 0.0])
    dt_p1 = ht_bot + np.array([-0.010, 0.024, 0.0])
    dt_pts = sample_line(dt_p0, dt_p1, 14)
    dt_rx = np.linspace(0.031, 0.033, len(dt_pts))
    dt_rz = np.linspace(0.023, 0.019, len(dt_pts))
    add_swept_tube(frame, dt_pts, dt_rx, dt_rz, shape="kamm", n_seg=20)

    bb_pts = sample_line(BB + np.array([0.0, 0.0, -0.036]), BB + np.array([0.0, 0.0, 0.036]), 6)
    add_swept_tube(frame, bb_pts, np.full(6, 0.032), np.full(6, 0.032), shape="round", n_seg=18,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 4. Razor-Trim Aero Seat Tube (SL8/SL9 hallmark: skinny aero blade seat tube!)
    st_pts = sample_line(BB + np.array([0.0, 0.005, 0.0]), st_top, 12)
    st_rx = np.linspace(0.024, 0.020, len(st_pts))
    st_rz = np.linspace(0.017, 0.013, len(st_pts))
    add_swept_tube(frame, st_pts, st_rx, st_rz, shape="kamm", n_seg=18)

    # 5. Slim Aero Carbon Seatpost -> exact locked SADDLE_CLAMP!
    post_pts = sample_line(st_top - st_dir * 0.016, SADDLE_CLAMP + np.array([0.0, -0.002, 0.0]), 10)
    post_rx = np.linspace(0.017, 0.015, len(post_pts))
    post_rz = np.linspace(0.0095, 0.009, len(post_pts))
    add_swept_tube(post, post_pts, post_rx, post_rz, shape="d_post", n_seg=16)
    col_pts = sample_line(st_top - st_dir * 0.010, st_top + st_dir * 0.006, 4)
    add_swept_tube(accent, col_pts, np.full(4, 0.021), np.full(4, 0.0135), shape="kamm", n_seg=16)

    # 6. Sleek Straight Aero Race Fork
    crown_c = ht_bot + np.array([0.006, -0.007, 0.0])
    for side in (-1.0, 1.0):
        f0 = crown_c + np.array([0.0, 0.005, side * 0.023])
        f1 = np.array([0.908, 0.545, Z_MID + side * 0.056])
        f2 = FRONT_AXLE + np.array([0.0, 0.0, side * 0.055])
        f_pts = sample_bezier(f0, f1, f2, 12)
        f_rx = np.linspace(0.025, 0.016, len(f_pts))
        f_rz = np.linspace(0.0095, 0.007, len(f_pts))
        add_swept_tube(frame, f_pts, f_rx, f_rz, shape="blade", n_seg=16)
        add_box(accent, FRONT_AXLE + np.array([0.0, 0.0, side * 0.055]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.012, 0.012, 0.005)
    cr_pts = sample_line(crown_c + np.array([0.003, -0.005, -0.030]), crown_c + np.array([0.003, -0.005, 0.030]), 6)
    add_swept_tube(frame, cr_pts, np.full(6, 0.023), np.full(6, 0.016), shape="squoval", n_seg=14,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 7. Dropped Tarmac Race Seatstays (y=0.655 — sleek fast race rear triangle)
    ss_join = BB + st_dir * ((0.655 - BB[1]) / st_dir[1])
    for side in (-1.0, 1.0):
        s0 = ss_join + np.array([-0.009, 0.0, side * 0.011])
        s1 = np.array([0.155, 0.515, Z_MID + side * 0.050])
        s2 = REAR_AXLE + np.array([0.004, 0.005, side * 0.058])
        ss_pts = sample_bezier(s0, s1, s2, 12)
        ss_rx = np.linspace(0.0095, 0.0070, len(ss_pts))
        ss_rz = np.linspace(0.0065, 0.0055, len(ss_pts))
        add_swept_tube(frame, ss_pts, ss_rx, ss_rz, shape="blade", n_seg=14)

    # 8. Crisp Tapered Race Chainstays
    for side in (-1.0, 1.0):
        c0 = BB + np.array([-0.007, -0.002, side * 0.029])
        c1 = np.array([0.208, 0.300, Z_MID + side * 0.055])
        c2 = REAR_AXLE + np.array([0.004, -0.004, side * 0.058])
        cs_pts = sample_bezier(c0, c1, c2, 12)
        cs_rx = np.linspace(0.016, 0.009, len(cs_pts))
        cs_rz = np.linspace(0.0095, 0.006, len(cs_pts))
        add_swept_tube(frame, cs_pts, cs_rx, cs_rz, shape="squoval", n_seg=14)
        add_box(accent, REAR_AXLE + np.array([0.0, 0.0, side * 0.058]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.013, 0.013, 0.0055)

    # 9. Bold 3D 'S-WORKS' Down-Tube Wordmark
    add_sworks_wordmark(logo, dt_p0, dt_p1, lambda t: 0.023 * (1 - t) + 0.019 * t,
                        height=0.027, length=0.315, t0=0.14, t1=0.84, proud=0.0018)

    return [
        ("TarmacSL9", [0.42, 0.020, 0.032, 1.0], 0.34, 0.16, frame.finalize()),
        ("TarmacPost", [0.018, 0.022, 0.030, 1.0], 0.65, 0.05, post.finalize()),
        ("SWorksLogo", [0.95, 0.96, 0.98, 1.0], 0.30, 0.10, logo.finalize()),
        ("TarmacAccent", [0.014, 0.018, 0.025, 1.0], 0.50, 0.10, accent.finalize()),
    ]


# --------------------------------------------------------------------------- Specialized Aethos 2
def build_aethos_2():
    """Specialized S-Works Aethos 2 — pure minimalist featherweight round-tube climber:
    - Pure circular pencil-slim tubes everywhere (ZERO aero fins, ZERO dropped stays!)
    - Ultra-lean round down tube (36mm) & classic pencil-thin top tube (25mm)
    - Classic HIGH round seatstays joining right at the seat cluster (y=0.774!)
    - Classic round Alpinist carbon seatpost (24mm) -> exact locked SADDLE_CLAMP
    - Ultra-slender straight round climbing fork (28mm -> 20mm)
    - Refined champagne-silver 'S-WORKS' down-tube wordmark
    """
    frame = MeshBuilder()
    post = MeshBuilder()
    logo = MeshBuilder()
    accent = MeshBuilder()

    ht_top = np.array([0.779, 0.848, Z_STEM], dtype=np.float64)
    ht_bot = np.array([0.836, 0.680, Z_MID + 0.002], dtype=np.float64)
    st_dir = SADDLE_CLAMP - BB
    st_dir /= np.linalg.norm(st_dir)
    st_top = BB + st_dir * ((0.788 - BB[1]) / st_dir[1])
    st_top[2] = Z_POST

    # 1. Pure Classic Round Slim Head Tube
    ht_pts = sample_line(ht_bot + np.array([0.002, -0.005, 0.0]), ht_top + np.array([-0.001, 0.004, 0.0]), 10)
    ht_rx = np.linspace(0.020, 0.018, len(ht_pts))
    ht_rz = np.linspace(0.020, 0.018, len(ht_pts))
    add_swept_tube(frame, ht_pts, ht_rx, ht_rz, shape="round", n_seg=18)

    sp_pts = sample_line(ht_top - np.array([0.0, 0.002, 0.0]), STEM_BASE + np.array([0.0, 0.007, 0.0]), 5)
    add_swept_tube(accent, sp_pts, np.full(5, 0.0155), np.full(5, 0.0155), shape="round", n_seg=16)

    # 2. Pencil-Thin Pure Round Top Tube
    tt_p0 = st_top + np.array([0.002, -0.008, 0.0])
    tt_p1 = ht_top + np.array([-0.006, -0.011, 0.0])
    tt_pts = sample_line(tt_p0, tt_p1, 10)
    tt_rx = np.linspace(0.0110, 0.0135, len(tt_pts))
    tt_rz = np.linspace(0.0110, 0.0135, len(tt_pts))
    add_swept_tube(frame, tt_pts, tt_rx, tt_rz, shape="round", n_seg=18)

    # 3. Ultra-Lean Pure Round Climbing Down Tube (36mm diameter — unmistakable Aethos!)
    dt_p0 = BB + np.array([0.010, 0.012, 0.0])
    dt_p1 = ht_bot + np.array([-0.006, 0.016, 0.0])
    dt_pts = sample_line(dt_p0, dt_p1, 12)
    dt_rx = np.linspace(0.0185, 0.0175, len(dt_pts))
    dt_rz = np.linspace(0.0185, 0.0175, len(dt_pts))
    add_swept_tube(frame, dt_pts, dt_rx, dt_rz, shape="round", n_seg=18)

    # Trim Round Threaded BB Shell
    bb_pts = sample_line(BB + np.array([0.0, 0.0, -0.034]), BB + np.array([0.0, 0.0, 0.034]), 6)
    add_swept_tube(frame, bb_pts, np.full(6, 0.024), np.full(6, 0.024), shape="round", n_seg=16,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 4. Ultra-Slim Round Seat Tube
    st_pts = sample_line(BB + np.array([0.0, 0.004, 0.0]), st_top, 12)
    st_rx = np.linspace(0.0155, 0.0145, len(st_pts))
    st_rz = np.linspace(0.0155, 0.0145, len(st_pts))
    add_swept_tube(frame, st_pts, st_rx, st_rz, shape="round", n_seg=18)

    # 5. Classic Round Alpinist Carbon Seatpost (24mm) -> exact locked SADDLE_CLAMP!
    post_pts = sample_line(st_top - st_dir * 0.015, SADDLE_CLAMP + np.array([0.0, -0.002, 0.0]), 10)
    add_swept_tube(post, post_pts, np.full(10, 0.0115), np.full(10, 0.0115), shape="round", n_seg=16)
    # Traditional round lightweight seat collar
    col_pts = sample_line(st_top - st_dir * 0.006, st_top + st_dir * 0.007, 4)
    add_swept_tube(accent, col_pts, np.full(4, 0.0160), np.full(4, 0.0160), shape="round", n_seg=16)

    # 6. Ultra-Slender Straight Round Climbing Fork
    crown_c = ht_bot + np.array([0.003, -0.005, 0.0])
    for side in (-1.0, 1.0):
        f0 = crown_c + np.array([0.0, 0.004, side * 0.019])
        f1 = np.array([0.908, 0.520, Z_MID + side * 0.055])
        f2 = FRONT_AXLE + np.array([0.0, 0.0, side * 0.054])
        f_pts = sample_bezier(f0, f1, f2, 12)
        f_rx = np.linspace(0.0145, 0.0100, len(f_pts))
        f_rz = np.linspace(0.0085, 0.0065, len(f_pts))
        add_swept_tube(frame, f_pts, f_rx, f_rz, shape="round", n_seg=16)
    cr_pts = sample_line(crown_c + np.array([0.002, -0.004, -0.025]), crown_c + np.array([0.002, -0.004, 0.025]), 6)
    add_swept_tube(frame, cr_pts, np.full(6, 0.015), np.full(6, 0.012), shape="round", n_seg=14,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 7. Classic HIGH Pencil-Thin Round Seatstays (join right at y=0.774 — pure diamond!)
    ss_join = BB + st_dir * ((0.774 - BB[1]) / st_dir[1])
    for side in (-1.0, 1.0):
        s0 = ss_join + np.array([-0.005, 0.0, side * 0.010])
        s1 = np.array([0.132, 0.568, Z_MID + side * 0.047])
        s2 = REAR_AXLE + np.array([0.004, 0.004, side * 0.057])
        ss_pts = sample_bezier(s0, s1, s2, 12)
        ss_rx = np.linspace(0.0060, 0.0050, len(ss_pts))
        ss_rz = np.linspace(0.0060, 0.0050, len(ss_pts))
        add_swept_tube(frame, ss_pts, ss_rx, ss_rz, shape="round", n_seg=12)

    # 8. Ultra-Slim Round Tapered Chainstays
    for side in (-1.0, 1.0):
        c0 = BB + np.array([-0.005, -0.002, side * 0.024])
        c1 = np.array([0.205, 0.308, Z_MID + side * 0.054])
        c2 = REAR_AXLE + np.array([0.004, -0.004, side * 0.057])
        cs_pts = sample_bezier(c0, c1, c2, 12)
        cs_rx = np.linspace(0.0105, 0.0065, len(cs_pts))
        cs_rz = np.linspace(0.0080, 0.0055, len(cs_pts))
        add_swept_tube(frame, cs_pts, cs_rx, cs_rz, shape="round", n_seg=14)
        add_box(accent, REAR_AXLE + np.array([0.0, 0.0, side * 0.057]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.010, 0.010, 0.0045)

    # 9. Understated Champagne-Gold 'S-WORKS' Down-Tube Wordmark
    add_sworks_wordmark(logo, dt_p0, dt_p1, lambda t: 0.0185 * (1 - t) + 0.0175 * t,
                        height=0.018, length=0.265, t0=0.18, t1=0.80, proud=0.0014)

    return [
        ("Aethos2", [0.022, 0.068, 0.048, 1.0], 0.44, 0.14, frame.finalize()),
        ("AethosPost", [0.018, 0.022, 0.030, 1.0], 0.65, 0.05, post.finalize()),
        ("AethosLogo", [0.82, 0.72, 0.48, 1.0], 0.32, 0.25, logo.finalize()),
        ("AethosAccent", [0.016, 0.020, 0.026, 1.0], 0.55, 0.10, accent.finalize()),
    ]


# --------------------------------------------------------------------------- Specialized Roubaix
def build_roubaix():
    """Specialized S-Works Roubaix — cobblestone endurance icon:
    - Signature Future Shock 3.0 ribbed rubber suspension boot right under the stem (y=0.822..0.858)!
    - Strongly sloped compact endurance top tube (y=0.735 -> 0.822) — dropped Pavé clamp silhouette!
    - Extra-long exposed Pavé D-carbon compliance seatpost (y=0.735 -> 0.942) with sculpted rubber clamp boot
    - Mid-dropped comfort-curved seatstays (y=0.648) & robust all-road chainstays
    - Gently swept cobble-absorbing endurance carbon fork
    - Bold 3D 'S-WORKS' down-tube wordmark
    """
    frame = MeshBuilder()
    post = MeshBuilder()
    logo = MeshBuilder()
    accent = MeshBuilder()

    # Head tube ends LOWER (y=0.822) to leave room for the iconic Future Shock 3.0 boot up to STEM_BASE (y=0.854)!
    ht_top = np.array([0.788, 0.822, Z_STEM], dtype=np.float64)
    ht_bot = np.array([0.837, 0.674, Z_MID + 0.002], dtype=np.float64)
    st_dir = SADDLE_CLAMP - BB
    st_dir /= np.linalg.norm(st_dir)
    # Iconic Roubaix dropped seat-clamp silhouette: top tube joins seat tube LOW at y=0.735!
    st_top = BB + st_dir * ((0.735 - BB[1]) / st_dir[1])
    st_top[2] = Z_POST

    # 1. Sturdy Endurance Head Tube + Iconic Future Shock 3.0 Ribbed Rubber Boot beneath Stem!
    ht_pts = sample_line(ht_bot + np.array([0.003, -0.008, 0.0]), ht_top, 10)
    ht_rx = np.linspace(0.028, 0.025, len(ht_pts))
    ht_rz = np.linspace(0.022, 0.021, len(ht_pts))
    add_swept_tube(frame, ht_pts, ht_rx, ht_rz, shape="squoval", n_seg=18)

    # Future Shock 3.0 rubber bellows boot (3 distinct accordion ribs from ht_top up into STEM_BASE!)
    fs_pts = sample_line(ht_top - np.array([0.0, 0.004, 0.0]), STEM_BASE + np.array([0.0, 0.006, 0.0]), 9)
    fs_r = np.array([0.022, 0.025, 0.020, 0.024, 0.019, 0.023, 0.018, 0.021, 0.018])
    add_swept_tube(accent, fs_pts, fs_r, fs_r, shape="round", n_seg=18)

    # 2. Strongly Sloped Compact Endurance Top Tube (unmistakable Roubaix geometry!)
    tt_p0 = st_top + np.array([0.002, -0.010, 0.0])
    tt_mid = np.array([0.525, 0.778, Z_STEM])
    tt_p1 = ht_top + np.array([-0.009, -0.011, 0.0])
    tt_pts = sample_bezier(tt_p0, tt_mid, tt_p1, 12)
    tt_rx = np.linspace(0.014, 0.020, len(tt_pts))
    tt_rz = np.linspace(0.016, 0.021, len(tt_pts))
    add_swept_tube(frame, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)

    # 3. Sturdy Endurance Aero-Truncated Down Tube (56mm chord)
    dt_p0 = BB + np.array([0.014, 0.016, 0.0])
    dt_p1 = ht_bot + np.array([-0.009, 0.022, 0.0])
    dt_pts = sample_line(dt_p0, dt_p1, 14)
    dt_rx = np.linspace(0.028, 0.029, len(dt_pts))
    dt_rz = np.linspace(0.022, 0.020, len(dt_pts))
    add_swept_tube(frame, dt_pts, dt_rx, dt_rz, shape="kamm", n_seg=20)

    bb_pts = sample_line(BB + np.array([0.0, 0.0, -0.037]), BB + np.array([0.0, 0.0, 0.037]), 6)
    add_swept_tube(frame, bb_pts, np.full(6, 0.031), np.full(6, 0.031), shape="round", n_seg=16,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 4. Compact Seat Tube (stops low at y=0.735 with Roubaix Dropped Clamp boot!)
    st_pts = sample_line(BB + np.array([0.0, 0.005, 0.0]), st_top, 12)
    st_rx = np.linspace(0.022, 0.020, len(st_pts))
    st_rz = np.linspace(0.018, 0.016, len(st_pts))
    add_swept_tube(frame, st_pts, st_rx, st_rz, shape="d_post", n_seg=18)

    # Sculpted Rubber Dropped-Clamp Flex Boot at seat tube top
    boot_pts = sample_line(st_top - st_dir * 0.014, st_top + st_dir * 0.022, 6)
    boot_rx = np.linspace(0.022, 0.017, 6)
    boot_rz = np.linspace(0.018, 0.014, 6)
    add_swept_tube(accent, boot_pts, boot_rx, boot_rz, shape="d_post", n_seg=16)

    # 5. Extra-Long Exposed Pavé D-Carbon Seatpost (21cm exposed!) -> exact locked SADDLE_CLAMP!
    post_pts = sample_line(st_top - st_dir * 0.010, SADDLE_CLAMP + np.array([0.0, -0.002, 0.0]), 14)
    post_rx = np.linspace(0.0150, 0.0135, len(post_pts))
    post_rz = np.linspace(0.0115, 0.0110, len(post_pts))
    add_swept_tube(post, post_pts, post_rx, post_rz, shape="d_post", n_seg=16)

    # 6. Gently Swept Cobble-Smoothing Endurance Carbon Fork
    crown_c = ht_bot + np.array([0.005, -0.006, 0.0])
    for side in (-1.0, 1.0):
        f0 = crown_c + np.array([0.0, 0.005, side * 0.023])
        f1 = np.array([0.898, 0.512, Z_MID + side * 0.057])  # graceful endurance forward curve
        f2 = FRONT_AXLE + np.array([0.0, 0.0, side * 0.055])
        f_pts = sample_bezier(f0, f1, f2, 12)
        f_rx = np.linspace(0.022, 0.0145, len(f_pts))
        f_rz = np.linspace(0.010, 0.0075, len(f_pts))
        add_swept_tube(frame, f_pts, f_rx, f_rz, shape="blade", n_seg=16)
        add_box(accent, FRONT_AXLE + np.array([0.0, 0.0, side * 0.055]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.012, 0.012, 0.005)
    cr_pts = sample_line(crown_c + np.array([0.003, -0.005, -0.031]), crown_c + np.array([0.003, -0.005, 0.031]), 6)
    add_swept_tube(frame, cr_pts, np.full(6, 0.022), np.full(6, 0.016), shape="squoval", n_seg=14,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 7. Dropped Comfort-Arched Seatstays (y=0.645 with pronounced vertical compliance bow!)
    ss_join = BB + st_dir * ((0.645 - BB[1]) / st_dir[1])
    for side in (-1.0, 1.0):
        s0 = ss_join + np.array([-0.009, 0.0, side * 0.012])
        s1 = np.array([0.135, 0.535, Z_MID + side * 0.051])
        s2 = REAR_AXLE + np.array([0.004, 0.005, side * 0.058])
        ss_pts = sample_bezier(s0, s1, s2, 12)
        ss_rx = np.linspace(0.0095, 0.0075, len(ss_pts))
        ss_rz = np.linspace(0.0080, 0.0065, len(ss_pts))
        add_swept_tube(frame, ss_pts, ss_rx, ss_rz, shape="squoval", n_seg=14)

    # 8. Cobble-Clearance Dropped Chainstays
    for side in (-1.0, 1.0):
        c0 = BB + np.array([-0.007, -0.004, side * 0.029])
        c1 = np.array([0.205, 0.286, Z_MID + side * 0.056])
        c2 = REAR_AXLE + np.array([0.004, -0.004, side * 0.058])
        cs_pts = sample_bezier(c0, c1, c2, 12)
        cs_rx = np.linspace(0.016, 0.0095, len(cs_pts))
        cs_rz = np.linspace(0.010, 0.0065, len(cs_pts))
        add_swept_tube(frame, cs_pts, cs_rx, cs_rz, shape="squoval", n_seg=14)
        add_box(accent, REAR_AXLE + np.array([0.0, 0.0, side * 0.058]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.013, 0.013, 0.0055)

    # 9. Crisp 3D 'S-WORKS' Down-Tube Wordmark
    add_sworks_wordmark(logo, dt_p0, dt_p1, lambda t: 0.022 * (1 - t) + 0.020 * t,
                        height=0.025, length=0.305, t0=0.15, t1=0.83, proud=0.0018)

    return [
        ("Roubaix", [0.025, 0.085, 0.220, 1.0], 0.36, 0.16, frame.finalize()),
        ("RoubaixPost", [0.018, 0.022, 0.030, 1.0], 0.65, 0.05, post.finalize()),
        ("RoubaixLogo", [0.95, 0.96, 0.98, 1.0], 0.32, 0.05, logo.finalize()),
        ("RoubaixBoot", [0.014, 0.016, 0.022, 1.0], 0.80, 0.02, accent.finalize()),
    ]


def render_specialized_trio_preview(out_png):
    models = [
        ("SPECIALIZED TARMAC SL9", os.path.join(V14, "Specialized_Tarmac_SL9_Male.glb")),
        ("SPECIALIZED AETHOS 2",   os.path.join(V14, "Specialized_Aethos_2_Male.glb")),
        ("SPECIALIZED ROUBAIX",    os.path.join(V14, "Specialized_Roubaix_Male.glb")),
    ]
    W, H = 640, 480
    sheet = Image.new("RGB", (W * 3, H), (22, 26, 34))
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
    sl9 = build_tarmac_sl9()
    aethos = build_aethos_2()
    roubaix = build_roubaix()
    for sex in ("Male", "Female"):
        donor = os.path.join(V14, f"Canyon_{sex}.glb")
        inject_frame_into_glb(donor, os.path.join(V14, f"Specialized_Tarmac_SL9_{sex}.glb"), sl9)
        inject_frame_into_glb(donor, os.path.join(V14, f"Specialized_Aethos_2_{sex}.glb"), aethos)
        inject_frame_into_glb(donor, os.path.join(V14, f"Specialized_Roubaix_{sex}.glb"), roubaix)
    preview_out = r"C:\Users\cwest\.gemini\antigravity\brain\3418e992-6e6e-41ac-b066-91201c3d1f6d\specialized_trio_orthographic.png"
    render_specialized_trio_preview(preview_out)


if __name__ == "__main__":
    main()
