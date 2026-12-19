"""Model distinct 3D Canyon Aeroad CFR & Canyon Ultimate CFR bike frames inside the
garage_v14 rig (Canyon_Aeroad_Male/Female.glb, Canyon_Ultimate_Male/Female.glb),
keeping Canyon_Male/Female.glb as the Canyon Endurace.

Saddle, handlebars/stem, bottom bracket, cranks, pedals, wheels, and animated Male/Female
rider skeletons are preserved verbatim from Canyon_Male.glb / Canyon_Female.glb so rider
contact points (hands, hips, feet) stay 100% locked.
"""
import copy
import json
import math
import os
import struct
import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
V14 = os.path.join(ROOT, "assets", "models", "garage_v14")

# Exact bike centerline & anchor points measured from Canyon_Male.glb / Canyon_Female.glb:
Z_MID = 0.0030
Z_POST = 0.0068
Z_STEM = 0.0072
BB = np.array([0.4030, 0.2821, Z_MID], dtype=np.float64)
REAR_AXLE = np.array([0.0000, 0.3410, Z_MID], dtype=np.float64)
FRONT_AXLE = np.array([0.9858, 0.3410, Z_MID], dtype=np.float64)
SADDLE_CLAMP = np.array([0.1953, 0.9424, Z_POST], dtype=np.float64)
STEM_BASE = np.array([0.7779, 0.8540, Z_STEM], dtype=np.float64)
HT_BOT_C = np.array([0.8366, 0.6717, Z_MID + 0.002], dtype=np.float64)

# Frame materials to strip from the donor Canyon Endurace Bike mesh:
DONOR_FRAME_MATS = {"Endurace", "Leaf", "HashMark", "Onyx"}


# --------------------------------------------------------------------------- 3D mesh builders
class MeshBuilder:
    def __init__(self):
        self.verts = []
        self.norms = []
        self.tris = []

    def add_mesh(self, V, N, F):
        base = len(self.verts)
        self.verts.extend(V.tolist())
        self.norms.extend(N.tolist())
        self.tris.extend((F + base).tolist())

    def finalize(self):
        V = np.asarray(self.verts, dtype=np.float32)
        N = np.asarray(self.norms, dtype=np.float32)
        lens = np.linalg.norm(N, axis=1, keepdims=True)
        N = np.where(lens > 1e-6, N / np.maximum(lens, 1e-6), np.array([0.0, 1.0, 0.0], dtype=np.float32))
        F = np.asarray(self.tris, dtype=np.uint16)
        return V, N, F


def cross_profile(shape, n_seg=18):
    """Return unit 2D cross-section points (u=in-plane/fore-aft, v=lateral z) CCW."""
    ang = np.linspace(0.0, 2.0 * math.pi, n_seg, endpoint=False)
    cu, cv = np.cos(ang), np.sin(ang)
    if shape == "round":
        return np.stack([cu, cv], axis=1)
    if shape == "squoval":
        # Rounded superellipse (crisp modern carbon race tube)
        p = 0.68
        u = np.sign(cu) * (np.abs(cu) ** p)
        v = np.sign(cv) * (np.abs(cv) ** p)
        return np.stack([u, v], axis=1)
    if shape == "kamm":
        # Truncated Kamm-tail airfoil: sharp rounded leading edge (+u), flat truncated tail (-u)
        pts = []
        for a in ang:
            ca, sa = math.cos(a), math.sin(a)
            if ca >= -0.35:
                # Aerodynamic teardrop front (+u forward, wider slightly forward of centre)
                u = ca * 1.12
                taper = 0.72 + 0.28 * math.sin(max(0.0, min(math.pi, (ca + 0.35) / 1.35 * math.pi)))
                v = sa * taper
            else:
                # Flat Kamm-tail rear cutoff
                u = -0.68
                v = sa * 0.74
            pts.append([u, v])
        return np.array(pts, dtype=np.float64)
    if shape == "d_post":
        # D-shaped aero carbon seatpost: rounded front (+u), flat back (-u)
        pts = []
        for a in ang:
            ca, sa = math.cos(a), math.sin(a)
            u = ca if ca >= -0.25 else -0.62
            v = sa * (0.95 if ca >= 0 else 0.85)
            pts.append([u, v])
        return np.array(pts, dtype=np.float64)
    if shape == "blade":
        # Flat aero fork/stay blade
        p = 0.75
        u = np.sign(cu) * (np.abs(cu) ** p)
        v = np.sign(cv) * (np.abs(cv) ** p)
        return np.stack([u, v], axis=1)
    return np.stack([cu, cv], axis=1)


def add_swept_tube(mb: MeshBuilder, centerline, rx_list, rz_list, shape="squoval",
                   n_seg=18, cap_start=True, cap_end=True, up_hint=None):
    """Sweep a 2D cross-section along a 3D centerline.
    rx_list = half-depth in the bike side-profile plane (perpendicular to tangent & Z).
    rz_list = half-width laterally (along Z, or binormal).
    """
    pts = np.asarray(centerline, dtype=np.float64)
    m = len(pts)
    prof = cross_profile(shape, n_seg)
    rings = []
    ring_norms = []

    for i in range(m):
        if i == 0:
            t = pts[1] - pts[0]
        elif i == m - 1:
            t = pts[-1] - pts[-2]
        else:
            t = pts[i + 1] - pts[i - 1]
        t_len = np.linalg.norm(t)
        t = t / max(t_len, 1e-8)

        # Lateral axis ~ +Z (unless tube runs mostly along Z, e.g. BB shell / crown bridge)
        if up_hint is not None:
            lat = np.asarray(up_hint, dtype=np.float64)
        else:
            lat = np.array([0.0, 0.0, 1.0], dtype=np.float64)
            if abs(np.dot(t, lat)) > 0.92:
                lat = np.array([0.0, 1.0, 0.0], dtype=np.float64)
        # In-plane perpendicular (pointing generally "forward/up" in XY plane)
        u_dir = np.cross(lat, t)
        u_dir /= max(np.linalg.norm(u_dir), 1e-8)
        # Ensure +u_dir points generally +X (or +Y if nearly horizontal) so Kamm-tail noses face forward!
        if abs(u_dir[0]) > 0.25:
            if u_dir[0] < 0:
                u_dir = -u_dir
        elif u_dir[1] < 0:
            u_dir = -u_dir
        v_dir = np.cross(t, u_dir)
        v_dir /= max(np.linalg.norm(v_dir), 1e-8)

        rx = float(rx_list[i])
        rz = float(rz_list[i])
        ring = pts[i] + np.outer(prof[:, 0] * rx, u_dir) + np.outer(prof[:, 1] * rz, v_dir)
        # Outward normals on the ellipse/profile
        # Tangent along profile:
        dp = np.roll(prof, -1, axis=0) - np.roll(prof, 1, axis=0)
        p_tan = np.outer(dp[:, 0] * rx, u_dir) + np.outer(dp[:, 1] * rz, v_dir)
        nrm = np.cross(p_tan, t)
        # Verify outward orientation from ring centre
        radial = ring - pts[i]
        if np.sum(nrm * radial) < 0:
            nrm = -nrm
        nrm /= np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-8)
        rings.append(ring)
        ring_norms.append(nrm)

    V = np.vstack(rings)
    N = np.vstack(ring_norms)
    tris = []
    for i in range(m - 1):
        r0 = i * n_seg
        r1 = (i + 1) * n_seg
        for k in range(n_seg):
            kn = (k + 1) % n_seg
            a, b, c, d = r0 + k, r0 + kn, r1 + kn, r1 + k
            # Check winding matches outward normal
            e1 = V[b] - V[a]
            e2 = V[c] - V[a]
            fn = np.cross(e1, e2)
            if np.dot(fn, N[a]) >= 0:
                tris.append([a, b, c])
                tris.append([a, c, d])
            else:
                tris.append([a, c, b])
                tris.append([a, d, c])
    mb.add_mesh(V, N, np.array(tris, dtype=np.int32))

    # Flat end caps (separate vertices for crisp shading)
    for is_end, r_idx, cap_flag in ((False, 0, cap_start), (True, m - 1, cap_end)):
        if not cap_flag:
            continue
        ring = rings[r_idx]
        ctr = pts[r_idx]
        t = (pts[-1] - pts[-2]) if is_end else (pts[0] - pts[1])
        t = t / max(np.linalg.norm(t), 1e-8)
        cv = np.vstack([ctr[None, :], ring])
        cn = np.tile(t, (n_seg + 1, 1))
        ct = []
        for k in range(n_seg):
            kn = (k + 1) % n_seg
            a, b, c = 0, 1 + k, 1 + kn
            if np.dot(np.cross(cv[b] - cv[a], cv[c] - cv[a]), t) >= 0:
                ct.append([a, b, c])
            else:
                ct.append([a, c, b])
        mb.add_mesh(cv, cn, np.array(ct, dtype=np.int32))


def sample_bezier(p0, p1, p2, n=12):
    t = np.linspace(0.0, 1.0, n)[:, None]
    return ((1 - t) ** 2) * p0 + 2 * (1 - t) * t * p1 + (t ** 2) * p2


def sample_line(p0, p1, n=8):
    t = np.linspace(0.0, 1.0, n)[:, None]
    return (1 - t) * p0 + t * p1


def add_box(mb: MeshBuilder, center, x_axis, y_axis, z_axis, hx, hy, hz):
    """Add an oriented crisp box (e.g. for 3D CANYON wordmark strokes & dropouts)."""
    c = np.asarray(center, dtype=np.float64)
    xa = np.asarray(x_axis, dtype=np.float64); xa /= np.linalg.norm(xa)
    ya = np.asarray(y_axis, dtype=np.float64); ya /= np.linalg.norm(ya)
    za = np.asarray(z_axis, dtype=np.float64); za /= np.linalg.norm(za)
    faces = [
        ( xa,  ya,  za, hx, hy, hz),
        (-xa,  ya, -za, hx, hy, hz),
        ( ya, -xa,  za, hy, hx, hz),
        (-ya,  xa,  za, hy, hx, hz),
        ( za,  xa,  ya, hz, hx, hy),
        (-za, -xa,  ya, hz, hx, hy),
    ]
    for nrm, u, v, hn, hu, hv in faces:
        fc = c + nrm * hn
        p0 = fc - u * hu - v * hv
        p1 = fc + u * hu - v * hv
        p2 = fc + u * hu + v * hv
        p3 = fc - u * hu + v * hv
        V = np.array([p0, p1, p2, p3], dtype=np.float64)
        N = np.tile(nrm, (4, 1))
        if np.dot(np.cross(p1 - p0, p2 - p0), nrm) >= 0:
            F = np.array([[0, 1, 2], [0, 2, 3]], dtype=np.int32)
        else:
            F = np.array([[0, 2, 1], [0, 3, 2]], dtype=np.int32)
        mb.add_mesh(V, N, F)


# Crisp Canyon geometric lettering (each letter is [x0, y0, x1, y1] strokes in [0..1] x [0..1])
CANYON_LETTERS = {
    "C": [(0.0, 0.0, 1.0, 0.16), (0.0, 0.84, 1.0, 1.0), (0.0, 0.0, 0.19, 1.0)],
    "A": [(0.0, 0.0, 0.18, 1.0), (0.82, 0.0, 1.0, 1.0), (0.0, 0.84, 1.0, 1.0), (0.12, 0.38, 0.88, 0.52)],
    "N": [(0.0, 0.0, 0.18, 1.0), (0.82, 0.0, 1.0, 1.0), (0.16, 0.72, 0.38, 0.96), (0.34, 0.44, 0.62, 0.76), (0.58, 0.06, 0.84, 0.48)],
    "Y": [(0.0, 0.52, 0.18, 1.0), (0.82, 0.52, 1.0, 1.0), (0.0, 0.44, 1.0, 0.58), (0.41, 0.0, 0.59, 0.52)],
    "O": [(0.0, 0.0, 1.0, 0.16), (0.0, 0.84, 1.0, 1.0), (0.0, 0.0, 0.18, 1.0), (0.82, 0.0, 1.0, 1.0)],
}


def add_canyon_wordmark(mb: MeshBuilder, dt_start, dt_end, tube_rz_fn, height=0.024,
                        length=0.29, t0=0.16, t1=0.82, proud=0.0014):
    """Place crisp geometric 3D 'CANYON' lettering along both sides of the down tube."""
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

    word = "CANYON"
    n_let = len(word)
    pitch = length / n_let
    let_w = pitch * 0.66
    s_start = axis_len * t0 + (axis_len * (t1 - t0) - length) * 0.5

    for side in (-1.0, 1.0):
        for li, ch in enumerate(word):
            # Read left-to-right on BOTH sides of the bike!
            idx_pos = li if side > 0 else (n_let - 1 - li)
            for (x0, y0, x1, y1) in CANYON_LETTERS[ch]:
                # Flip letter X on the far side so it reads properly from that side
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


# --------------------------------------------------------------------------- Canyon Aeroad CFR
def build_aeroad():
    """Deep-section Canyon Aeroad CFR:
    - Horizontal aero top tube (y=0.818 -> 0.844)
    - Deep Kamm-tail aero down tube (depth 0.072m) & aero head tube (depth 0.068m)
    - Deep aero seat tube with subtle rear-wheel cutout + deep D-blade aero carbon seatpost
    - Ultra-dropped aero seatstays (joining seat tube low at y=0.615!)
    - Wide-stance deep straight aero fork blades (chord 0.056m)
    - Beefy boxed aero chainstays + crisp CANYON down-tube wordmark
    """
    frame = MeshBuilder()
    post = MeshBuilder()
    logo = MeshBuilder()
    accent = MeshBuilder()

    # Key frame nodes (all aligned to locked BB, REAR_AXLE, FRONT_AXLE, SADDLE_CLAMP, STEM_BASE!)
    ht_top = np.array([0.779, 0.850, Z_STEM], dtype=np.float64)
    ht_bot = np.array([0.836, 0.674, Z_MID + 0.002], dtype=np.float64)
    # Seat tube axis from BB up toward SADDLE_CLAMP:
    st_dir = SADDLE_CLAMP - BB
    st_dir /= np.linalg.norm(st_dir)
    st_top = BB + st_dir * ((0.822 - BB[1]) / st_dir[1])  # High aero seat cluster y=0.822!
    st_top[2] = Z_POST

    # 1. Deep Kamm-tail Aero Head Tube + aero top spacer fairing into stem
    ht_pts = sample_line(ht_bot + np.array([0.004, -0.012, 0.0]), ht_top + np.array([-0.002, 0.006, 0.0]), 10)
    ht_rx = np.linspace(0.036, 0.031, len(ht_pts))
    ht_rz = np.linspace(0.022, 0.019, len(ht_pts))
    add_swept_tube(frame, ht_pts, ht_rx, ht_rz, shape="kamm", n_seg=20)

    # Aero spacer collar seamlessly meeting the stem underside
    sp_pts = sample_line(ht_top - np.array([0.0, 0.004, 0.0]), STEM_BASE + np.array([0.0, 0.008, 0.0]), 5)
    add_swept_tube(accent, sp_pts, np.full(5, 0.024), np.full(5, 0.016), shape="kamm", n_seg=16)

    # 2. Horizontal Aero Top Tube (high, level, squared Kamm profile!)
    tt_p0 = st_top + np.array([0.002, -0.014, 0.0])
    tt_p1 = ht_top + np.array([-0.012, -0.014, 0.0])
    tt_pts = sample_line(tt_p0, tt_p1, 10)
    tt_rx = np.linspace(0.017, 0.023, len(tt_pts))   # deep front cluster tapering cleanly
    tt_rz = np.linspace(0.017, 0.022, len(tt_pts))
    add_swept_tube(frame, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)

    # 3. Massive Deep Kamm-Tail Aero Down Tube (signature Aeroad beam!)
    dt_p0 = BB + np.array([0.016, 0.018, 0.0])
    dt_p1 = ht_bot + np.array([-0.012, 0.028, 0.0])
    dt_pts = sample_line(dt_p0, dt_p1, 14)
    dt_rx = np.linspace(0.035, 0.038, len(dt_pts))   # 72-76mm deep aero chord!
    dt_rz = np.linspace(0.025, 0.021, len(dt_pts))
    add_swept_tube(frame, dt_pts, dt_rx, dt_rz, shape="kamm", n_seg=22)

    # Sculpted Aero BB Shell (wide, stiff, flush with down tube & chainstays)
    bb_pts = sample_line(BB + np.array([0.0, 0.0, -0.037]), BB + np.array([0.0, 0.0, 0.037]), 6)
    add_swept_tube(frame, bb_pts, np.full(6, 0.035), np.full(6, 0.035), shape="round", n_seg=18,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 4. Deep Aero Seat Tube (with subtle forward sweep/cutout clearing rear tyre)
    st_mid = BB + st_dir * 0.25 + np.array([0.010, 0.0, 0.0])
    st_pts = sample_bezier(BB + np.array([0.0, 0.005, 0.0]), st_mid, st_top, 14)
    st_rx = np.linspace(0.031, 0.027, len(st_pts))   # 56-62mm aero chord!
    st_rz = np.linspace(0.021, 0.015, len(st_pts))
    add_swept_tube(frame, st_pts, st_rx, st_rz, shape="kamm", n_seg=20)

    # 5. Deep Carbon Aero Blade Seatpost (SP0046) connecting st_top -> exact SADDLE_CLAMP!
    post_pts = sample_line(st_top - st_dir * 0.018, SADDLE_CLAMP + np.array([0.0, -0.002, 0.0]), 10)
    post_rx = np.linspace(0.022, 0.019, len(post_pts))  # 40-44mm deep aero blade
    post_rz = np.linspace(0.010, 0.009, len(post_pts))
    add_swept_tube(post, post_pts, post_rx, post_rz, shape="d_post", n_seg=18)
    # Seatpost wedge clamp collar (accent)
    col_pts = sample_line(st_top - st_dir * 0.012, st_top + st_dir * 0.008, 4)
    add_swept_tube(accent, col_pts, np.full(4, 0.026), np.full(4, 0.015), shape="kamm", n_seg=16)

    # 6. Wide-Stance Deep Aero Fork (sculpted crown + straight deep blade legs to FRONT_AXLE)
    crown_c = ht_bot + np.array([0.006, -0.008, 0.0])
    for side in (-1.0, 1.0):
        f0 = crown_c + np.array([0.0, 0.004, side * 0.024])
        f1 = np.array([0.905, 0.560, Z_MID + side * 0.056])
        f2 = FRONT_AXLE + np.array([0.0, 0.0, side * 0.055])
        f_pts = sample_bezier(f0, f1, f2, 12)
        f_rx = np.linspace(0.029, 0.020, len(f_pts))  # 58mm deep at crown -> 40mm at tip!
        f_rz = np.linspace(0.010, 0.0075, len(f_pts))
        add_swept_tube(frame, f_pts, f_rx, f_rz, shape="blade", n_seg=16)
        # Sleek compact dropout boss at the very tip
        add_box(accent, FRONT_AXLE + np.array([0.0, 0.0, side * 0.055]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.013, 0.013, 0.0055)
    # Fork crown bridge
    cr_pts = sample_line(crown_c + np.array([0.004, -0.006, -0.032]), crown_c + np.array([0.004, -0.006, 0.032]), 6)
    add_swept_tube(frame, cr_pts, np.full(6, 0.026), np.full(6, 0.018), shape="squoval", n_seg=14,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 7. Ultra-Dropped Aero Seatstays (join seat tube LOW at y=0.615 — unmistakable Aeroad profile!)
    ss_join = BB + st_dir * ((0.615 - BB[1]) / st_dir[1])
    for side in (-1.0, 1.0):
        s0 = ss_join + np.array([-0.012, 0.0, side * 0.012])
        s1 = np.array([0.165, 0.495, Z_MID + side * 0.052])
        s2 = REAR_AXLE + np.array([0.004, 0.006, side * 0.058])
        ss_pts = sample_bezier(s0, s1, s2, 12)
        ss_rx = np.linspace(0.012, 0.009, len(ss_pts))
        ss_rz = np.linspace(0.007, 0.006, len(ss_pts))
        add_swept_tube(frame, ss_pts, ss_rx, ss_rz, shape="blade", n_seg=14)

    # 8. Beefy Boxed Aero Chainstays (deep rectangular profile from BB to rear dropout)
    for side in (-1.0, 1.0):
        c0 = BB + np.array([-0.008, -0.002, side * 0.030])
        c1 = np.array([0.210, 0.298, Z_MID + side * 0.056])
        c2 = REAR_AXLE + np.array([0.004, -0.004, side * 0.058])
        cs_pts = sample_bezier(c0, c1, c2, 12)
        cs_rx = np.linspace(0.018, 0.010, len(cs_pts))
        cs_rz = np.linspace(0.010, 0.0065, len(cs_pts))
        add_swept_tube(frame, cs_pts, cs_rx, cs_rz, shape="squoval", n_seg=14)
        # Dropout boss
        add_box(accent, REAR_AXLE + np.array([0.0, 0.0, side * 0.058]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.014, 0.014, 0.006)

    # 9. Crisp 3D CANYON Wordmark along the massive aero down tube + racing top-tube slash
    add_canyon_wordmark(logo, dt_p0, dt_p1, lambda t: 0.025 * (1 - t) + 0.021 * t,
                        height=0.030, length=0.305, t0=0.14, t1=0.84, proud=0.0018)
    # Racing contrast stripe on top tube sides
    for side in (-1.0, 1.0):
        tt_dir = tt_p1 - tt_p0
        tt_l = np.linalg.norm(tt_dir)
        tt_u = tt_dir / tt_l
        tt_v = np.cross([0, 0, 1], tt_u); tt_v /= np.linalg.norm(tt_v)
        if tt_v[1] < 0: tt_v = -tt_v
        ctr = tt_p0 + tt_u * (tt_l * 0.68) + tt_v * 0.004 + np.array([0, 0, side * 0.0205])
        add_box(accent, ctr, tt_u, tt_v, [0, 0, side], 0.095, 0.0035, 0.0014)

    return [
        ("Aeroad", [0.76, 0.035, 0.035, 1.0], 0.38, 0.12, frame.finalize()),
        ("AeroPost", [0.022, 0.026, 0.036, 1.0], 0.65, 0.05, post.finalize()),
        ("CanyonLogo", [0.95, 0.96, 0.98, 1.0], 0.35, 0.0, logo.finalize()),
        ("AeroAccent", [0.018, 0.022, 0.030, 1.0], 0.55, 0.10, accent.finalize()),
    ]


# --------------------------------------------------------------------------- Canyon Ultimate CFR
def build_ultimate():
    """Lightweight Climbing Canyon Ultimate CFR:
    - Sleek classic race top tube (y=0.796 -> 0.840, clean slim chamfered tube)
    - Slender lightweight down tube (depth 0.044m) & compact round BB
    - Pencil-slim seat tube (diameter 0.031m) + slender carbon D-seatpost (0.024m)
    - Classic HIGH climbing seatstays (joining seat tube up at y=0.768 — iconic diamond triangle!)
    - Slender straight carbon climbing fork blades (chord 0.033m)
    - Minimalist CANYON dark-onyx wordmark + crisp top-tube pinstripe
    """
    frame = MeshBuilder()
    post = MeshBuilder()
    logo = MeshBuilder()
    accent = MeshBuilder()

    ht_top = np.array([0.779, 0.848, Z_STEM], dtype=np.float64)
    ht_bot = np.array([0.836, 0.678, Z_MID + 0.002], dtype=np.float64)
    st_dir = SADDLE_CLAMP - BB
    st_dir /= np.linalg.norm(st_dir)
    st_top = BB + st_dir * ((0.796 - BB[1]) / st_dir[1])  # Classic racing cluster y=0.796!
    st_top[2] = Z_POST

    # 1. Slim Tapered Racing Head Tube
    ht_pts = sample_line(ht_bot + np.array([0.002, -0.006, 0.0]), ht_top + np.array([-0.001, 0.004, 0.0]), 10)
    ht_rx = np.linspace(0.023, 0.021, len(ht_pts))
    ht_rz = np.linspace(0.021, 0.018, len(ht_pts))
    add_swept_tube(frame, ht_pts, ht_rx, ht_rz, shape="squoval", n_seg=18)

    # Low-profile round/D spacer into stem
    sp_pts = sample_line(ht_top - np.array([0.0, 0.002, 0.0]), STEM_BASE + np.array([0.0, 0.007, 0.0]), 5)
    add_swept_tube(accent, sp_pts, np.full(5, 0.017), np.full(5, 0.015), shape="round", n_seg=16)

    # 2. Slender Straight Climbing Top Tube
    tt_p0 = st_top + np.array([0.002, -0.010, 0.0])
    tt_p1 = ht_top + np.array([-0.008, -0.012, 0.0])
    tt_pts = sample_line(tt_p0, tt_p1, 10)
    tt_rx = np.linspace(0.012, 0.016, len(tt_pts))
    tt_rz = np.linspace(0.013, 0.016, len(tt_pts))
    add_swept_tube(frame, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)

    # 3. Lean Climbing Down Tube (44mm deep — crisp & ultralight!)
    dt_p0 = BB + np.array([0.012, 0.014, 0.0])
    dt_p1 = ht_bot + np.array([-0.008, 0.018, 0.0])
    dt_pts = sample_line(dt_p0, dt_p1, 12)
    dt_rx = np.linspace(0.022, 0.023, len(dt_pts))
    dt_rz = np.linspace(0.019, 0.017, len(dt_pts))
    add_swept_tube(frame, dt_pts, dt_rx, dt_rz, shape="squoval", n_seg=18)

    # Compact BB Shell
    bb_pts = sample_line(BB + np.array([0.0, 0.0, -0.035]), BB + np.array([0.0, 0.0, 0.035]), 6)
    add_swept_tube(frame, bb_pts, np.full(6, 0.027), np.full(6, 0.027), shape="round", n_seg=16,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 4. Pencil-Slim Climbing Seat Tube
    st_pts = sample_line(BB + np.array([0.0, 0.004, 0.0]), st_top, 12)
    st_rx = np.linspace(0.017, 0.0155, len(st_pts))
    st_rz = np.linspace(0.016, 0.0150, len(st_pts))
    add_swept_tube(frame, st_pts, st_rx, st_rz, shape="round", n_seg=18)

    # 5. Ultralight Slender Carbon Race Seatpost (SP0055) -> exact SADDLE_CLAMP!
    post_pts = sample_line(st_top - st_dir * 0.016, SADDLE_CLAMP + np.array([0.0, -0.002, 0.0]), 10)
    post_rx = np.linspace(0.0125, 0.0115, len(post_pts))
    post_rz = np.linspace(0.0110, 0.0105, len(post_pts))
    add_swept_tube(post, post_pts, post_rx, post_rz, shape="d_post", n_seg=16)
    # Minimalist hidden seat clamp collar
    col_pts = sample_line(st_top - st_dir * 0.008, st_top + st_dir * 0.006, 4)
    add_swept_tube(accent, col_pts, np.full(4, 0.0165), np.full(4, 0.0155), shape="round", n_seg=16)

    # 6. Slender Straight Carbon Climbing Fork
    crown_c = ht_bot + np.array([0.004, -0.006, 0.0])
    for side in (-1.0, 1.0):
        f0 = crown_c + np.array([0.0, 0.004, side * 0.020])
        f1 = np.array([0.908, 0.525, Z_MID + side * 0.055])
        f2 = FRONT_AXLE + np.array([0.0, 0.0, side * 0.054])
        f_pts = sample_bezier(f0, f1, f2, 12)
        f_rx = np.linspace(0.0175, 0.0115, len(f_pts))  # svelte 35mm -> 23mm climbing blades!
        f_rz = np.linspace(0.009, 0.0065, len(f_pts))
        add_swept_tube(frame, f_pts, f_rx, f_rz, shape="squoval", n_seg=16)
    cr_pts = sample_line(crown_c + np.array([0.002, -0.004, -0.028]), crown_c + np.array([0.002, -0.004, 0.028]), 6)
    add_swept_tube(frame, cr_pts, np.full(6, 0.018), np.full(6, 0.014), shape="squoval", n_seg=14,
                   up_hint=np.array([0.0, 1.0, 0.0]))

    # 7. Classic HIGH Pencil-Thin Climbing Seatstays (y=0.768 — tall classic climber triangle!)
    ss_join = BB + st_dir * ((0.768 - BB[1]) / st_dir[1])
    for side in (-1.0, 1.0):
        s0 = ss_join + np.array([-0.006, 0.0, side * 0.011])
        s1 = np.array([0.138, 0.568, Z_MID + side * 0.048])
        s2 = REAR_AXLE + np.array([0.004, 0.004, side * 0.057])
        ss_pts = sample_bezier(s0, s1, s2, 12)
        ss_rx = np.linspace(0.0070, 0.0055, len(ss_pts))
        ss_rz = np.linspace(0.0065, 0.0055, len(ss_pts))
        add_swept_tube(frame, ss_pts, ss_rx, ss_rz, shape="round", n_seg=12)

    # 8. Slender Tapered Climbing Chainstays
    for side in (-1.0, 1.0):
        c0 = BB + np.array([-0.006, -0.002, side * 0.026])
        c1 = np.array([0.205, 0.305, Z_MID + side * 0.054])
        c2 = REAR_AXLE + np.array([0.004, -0.004, side * 0.057])
        cs_pts = sample_bezier(c0, c1, c2, 12)
        cs_rx = np.linspace(0.0125, 0.0075, len(cs_pts))
        cs_rz = np.linspace(0.0085, 0.0055, len(cs_pts))
        add_swept_tube(frame, cs_pts, cs_rx, cs_rz, shape="squoval", n_seg=14)
        add_box(accent, REAR_AXLE + np.array([0.0, 0.0, side * 0.057]),
                [1, 0, 0], [0, 1, 0], [0, 0, 1], 0.011, 0.011, 0.005)

    # 9. Crisp 3D CANYON Wordmark + sleek top-tube racing pinstripe
    add_canyon_wordmark(logo, dt_p0, dt_p1, lambda t: 0.019 * (1 - t) + 0.017 * t,
                        height=0.022, length=0.285, t0=0.16, t1=0.82, proud=0.0016)
    for side in (-1.0, 1.0):
        tt_dir = tt_p1 - tt_p0
        tt_l = np.linalg.norm(tt_dir)
        tt_u = tt_dir / tt_l
        tt_v = np.cross([0, 0, 1], tt_u); tt_v /= np.linalg.norm(tt_v)
        if tt_v[1] < 0: tt_v = -tt_v
        ctr = tt_p0 + tt_u * (tt_l * 0.50) + tt_v * 0.006 + np.array([0, 0, side * 0.0148])
        add_box(logo, ctr, tt_u, tt_v, [0, 0, side], 0.140, 0.0020, 0.0012)

    return [
        ("Ultimate", [0.88, 0.90, 0.93, 1.0], 0.42, 0.08, frame.finalize()),
        ("UltimatePost", [0.020, 0.024, 0.032, 1.0], 0.68, 0.05, post.finalize()),
        ("CanyonOnyx", [0.014, 0.016, 0.022, 1.0], 0.40, 0.0, logo.finalize()),
        ("UltimateAccent", [0.025, 0.030, 0.040, 1.0], 0.58, 0.12, accent.finalize()),
    ]


# --------------------------------------------------------------------------- GLB injector
def inject_frame_into_glb(donor_path, out_path, parts):
    """Copy donor GLB (preserving Rider, Helmet, Glasses, Skeleton, Animations, and all
    Bike wheels/cranks/cockpit/saddle), replacing ONLY the donor frame primitives with `parts`."""
    raw = open(donor_path, "rb").read()
    jlen = struct.unpack_from("<I", raw, 12)[0]
    j = json.loads(raw[20:20 + jlen])
    blen = struct.unpack_from("<I", raw, 20 + jlen)[0]
    bin_buf = bytearray(raw[20 + jlen + 8:20 + jlen + 8 + blen])
    while len(bin_buf) % 4 != 0:
        bin_buf.append(0)

    def append_bytes(data: bytes, target: int) -> int:
        while len(bin_buf) % 4 != 0:
            bin_buf.append(0)
        off = len(bin_buf)
        bin_buf.extend(data)
        bv_idx = len(j["bufferViews"])
        j["bufferViews"].append({"buffer": 0, "byteOffset": off, "byteLength": len(data), "target": target})
        return bv_idx

    bike_mesh = [m for m in j["meshes"] if m["name"] == "Bike"][0]
    kept_prims = []
    for pr in bike_mesh["primitives"]:
        mname = j["materials"][pr["material"]]["name"]
        if mname not in DONOR_FRAME_MATS:
            kept_prims.append(pr)

    new_prims = []
    for (mat_name, rgba, rough, metal, (V, N, F)) in parts:
        mat_idx = len(j["materials"])
        j["materials"].append({
            "name": mat_name,
            "doubleSided": True,
            "pbrMetallicRoughness": {
                "baseColorFactor": rgba,
                "roughnessFactor": rough,
                "metallicFactor": metal,
            },
        })
        n_v = len(V)
        J0 = np.zeros((n_v, 4), dtype=np.uint8)
        W0 = np.zeros((n_v, 4), dtype=np.float32)
        W0[:, 0] = 1.0

        bv_p = append_bytes(np.ascontiguousarray(V, "<f4").tobytes(), 34962)
        bv_n = append_bytes(np.ascontiguousarray(N, "<f4").tobytes(), 34962)
        bv_j = append_bytes(np.ascontiguousarray(J0, "<u1").tobytes(), 34962)
        bv_w = append_bytes(np.ascontiguousarray(W0, "<f4").tobytes(), 34962)
        bv_i = append_bytes(np.ascontiguousarray(F, "<u2").tobytes(), 34963)

        acc_p = len(j["accessors"])
        j["accessors"].append({
            "bufferView": bv_p, "componentType": 5126, "count": n_v, "type": "VEC3",
            "min": V.min(0).astype(float).tolist(), "max": V.max(0).astype(float).tolist(),
        })
        acc_n = len(j["accessors"])
        j["accessors"].append({"bufferView": bv_n, "componentType": 5126, "count": n_v, "type": "VEC3"})
        acc_j = len(j["accessors"])
        j["accessors"].append({"bufferView": bv_j, "componentType": 5121, "count": n_v, "type": "VEC4"})
        acc_w = len(j["accessors"])
        j["accessors"].append({"bufferView": bv_w, "componentType": 5126, "count": n_v, "type": "VEC4"})
        acc_i = len(j["accessors"])
        j["accessors"].append({"bufferView": bv_i, "componentType": 5123, "count": int(F.size), "type": "SCALAR"})

        new_prims.append({
            "attributes": {"POSITION": acc_p, "NORMAL": acc_n, "JOINTS_0": acc_j, "WEIGHTS_0": acc_w},
            "indices": acc_i,
            "material": mat_idx,
            "mode": 4,
        })

    # Insert new frame primitives right before Carbon (keeping Tyre at surface 0 for _resize_rims!)
    bike_mesh["primitives"] = kept_prims[:-1] + new_prims + kept_prims[-1:]

    while len(bin_buf) % 4 != 0:
        bin_buf.append(0)
    j["buffers"][0]["byteLength"] = len(bin_buf)

    jb = json.dumps(j, separators=(",", ":")).encode("utf-8")
    while len(jb) % 4 != 0:
        jb += b" "

    total_len = 12 + 8 + len(jb) + 8 + len(bin_buf)
    with open(out_path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total_len))
        f.write(struct.pack("<II", len(jb), 0x4E4F534A))
        f.write(jb)
        f.write(struct.pack("<II", len(bin_buf), 0x004E4942))
        f.write(bin_buf)
    print(f"Wrote {os.path.basename(out_path)} ({total_len / 1e6:.2f} MB, {sum(len(p[4][0]) for p in parts)} new frame verts)")


def render_trio_preview(out_png):
    """Orthographic side-by-side silhouette check of Endurace vs Ultimate vs Aeroad."""
    models = [
        ("CANYON ENDURACE", os.path.join(V14, "Canyon_Male.glb")),
        ("CANYON ULTIMATE", os.path.join(V14, "Canyon_Ultimate_Male.glb")),
        ("CANYON AEROAD",   os.path.join(V14, "Canyon_Aeroad_Male.glb")),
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
        # Draw painter's order (wheels first, frame/logo last)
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
        # Reference crosshairs for locked Saddle Clamp & Stem Base
        for pt, col in ((SADDLE_CLAMP, (80, 255, 120)), (STEM_BASE, (80, 255, 120)), (BB, (255, 220, 60))):
            cx, cy = px(pt[0], pt[1])
            dr.line([(cx - 8, cy), (cx + 8, cy)], fill=col, width=2)
            dr.line([(cx, cy - 8), (cx, cy + 8)], fill=col, width=2)
        dr.text((16, 12), title, fill=(245, 248, 255))
        sheet.paste(panel, (idx_m * W, 0))
    sheet.save(out_png)
    print(f"Saved preview -> {out_png}")


def main():
    aeroad_parts = build_aeroad()
    ultimate_parts = build_ultimate()
    for sex in ("Male", "Female"):
        donor = os.path.join(V14, f"Canyon_{sex}.glb")
        inject_frame_into_glb(donor, os.path.join(V14, f"Canyon_Aeroad_{sex}.glb"), aeroad_parts)
        inject_frame_into_glb(donor, os.path.join(V14, f"Canyon_Ultimate_{sex}.glb"), ultimate_parts)
    preview_out = os.path.join(ROOT, "release", "_canyon_trio_preview.png")
    os.makedirs(os.path.dirname(preview_out), exist_ok=True)
    render_trio_preview(preview_out)


if __name__ == "__main__":
    main()
