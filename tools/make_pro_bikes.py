"""Sculpted Monocoque 3D Pro Bike Builder for Veloscape (garage_v14).

Models authentic, architecturally accurate 3D frames for:
  - Canyon:      Aeroad CFR, Ultimate CFR  (alongside existing Canyon Endurace)
  - Ribble:      Ultra SL R, Ultra-Road
  - Specialized: Tarmac SL9, Aethos 2, Roubaix

Key craft upgrades over simple pipe sticks:
  1. Smooth monocoque junction fillets & sculpted gussets (head-tube/top-tube/down-tube
     junctions, fork-crown aero integration, flared BB fairings, recessed seat clamps).
  2. Authentic non-uniform tube tapering & real-world silhouettes (e.g. Tarmac SL9's
     protruding Speed Sniffer nose + skinny rear; Aethos 2's ultra-thin pure round tubes;
     Roubaix's sleek Future Shock collar + sloped arched top tube + recessed Pavé clamp;
     Ribble Ultra SL R's flared bottle-shielding down tube + integrated crown + wheel cutout;
     Canyon Aeroad's razor-flat top tube + vertical faceted aero head tube).
  3. Real TrueType-rendered brand wordmarks (CANYON, RIBBLE, S-WORKS) contoured cleanly
     onto both sides of the down tube.
  4. Authentic multi-tone pro liveries with roughness=0.85, metallic=0.0 matching the
     original garage_v14 lighting & pixel shader (zero washed-out specular glare).
  5. Saddle, handlebars/stem, BB, cranks, pedals, wheels, and animated Male/Female rider
     skeletons preserved 100% verbatim from Canyon_Male/Female.glb.
"""
import json
import math
import os
import struct
import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
V14 = os.path.join(ROOT, "assets", "models", "garage_v14")
FONT_BOLD = os.path.join(ROOT, "game_hd2d", "fonts", "BarlowCondensed-ExtraBold.ttf")
FONT_INTER = os.path.join(ROOT, "game_hd2d", "fonts", "Inter-Variable.ttf")

# Exact locked rider-fit coordinates from Canyon_Male.glb / Canyon_Female.glb:
Z_MID = 0.0030
Z_POST = 0.0068
Z_STEM = 0.0072
BB = np.array([0.4030, 0.2821, Z_MID], dtype=np.float64)
REAR_AXLE = np.array([0.0000, 0.3410, Z_MID], dtype=np.float64)
FRONT_AXLE = np.array([0.9858, 0.3410, Z_MID], dtype=np.float64)
SADDLE_CLAMP = np.array([0.1953, 0.9424, Z_POST], dtype=np.float64)
STEM_BASE = np.array([0.7779, 0.8540, Z_STEM], dtype=np.float64)
HT_BOT_REF = np.array([0.8366, 0.6717, Z_MID + 0.002], dtype=np.float64)
DONOR_FRAME_MATS = {"Endurace", "Leaf", "HashMark", "Onyx"}


# --------------------------------------------------------------------------- Mesh Builder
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
        if not self.verts:
            return (np.zeros((0, 3), np.float32), np.zeros((0, 3), np.float32), np.zeros((0, 3), np.uint16))
        V = np.asarray(self.verts, dtype=np.float32)
        N = np.asarray(self.norms, dtype=np.float32)
        lens = np.linalg.norm(N, axis=1, keepdims=True)
        N = np.where(lens > 1e-6, N / np.maximum(lens, 1e-6), np.array([0.0, 1.0, 0.0], np.float32))
        F = np.asarray(self.tris, dtype=np.uint16)
        return V, N, F


def cross_profile(shape, n_seg=20):
    ang = np.linspace(0.0, 2.0 * math.pi, n_seg, endpoint=False)
    cu, cv = np.cos(ang), np.sin(ang)
    if shape == "round":
        return np.stack([cu, cv], axis=1)
    if shape == "oval":
        return np.stack([cu, cv], axis=1)
    if shape == "squoval":
        p = 0.66
        return np.stack([np.sign(cu) * (np.abs(cu) ** p), np.sign(cv) * (np.abs(cv) ** p)], axis=1)
    if shape == "kamm":
        # True truncated NACA airfoil: smooth pointed nose (+u), flat Kamm tail (-u)
        pts = []
        for a in ang:
            ca, sa = math.cos(a), math.sin(a)
            if ca >= -0.30:
                u = ca * 1.16
                # Airfoil thickness peaks around 30% back from leading edge
                s01 = max(0.0, min(1.0, (1.0 - ca) / 1.30))
                thick = math.sqrt(max(s01, 0.001)) * (1.0 - 0.35 * s01) * 1.32
                v = math.copysign(min(1.0, abs(sa) * (0.55 + 0.55 * thick)), sa)
            else:
                u = -0.62
                v = sa * 0.72
            pts.append([u, v])
        return np.array(pts, dtype=np.float64)
    if shape == "d_post":
        pts = []
        for a in ang:
            ca, sa = math.cos(a), math.sin(a)
            u = ca if ca >= -0.20 else -0.58
            v = sa * (0.94 if ca >= 0 else 0.84)
            pts.append([u, v])
        return np.array(pts, dtype=np.float64)
    if shape == "blade":
        p = 0.78
        return np.stack([np.sign(cu) * (np.abs(cu) ** p), np.sign(cv) * (np.abs(cv) ** p)], axis=1)
    return np.stack([cu, cv], axis=1)


def sample_line(p0, p1, n=10):
    t = np.linspace(0.0, 1.0, n)[:, None]
    return (1 - t) * p0 + t * p1


def sample_bezier(p0, p1, p2, n=14):
    t = np.linspace(0.0, 1.0, n)[:, None]
    return ((1 - t) ** 2) * p0 + 2 * (1 - t) * t * p1 + (t ** 2) * p2


def sample_cubic(p0, p1, p2, p3, n=18):
    t = np.linspace(0.0, 1.0, n)[:, None]
    return ((1 - t) ** 3) * p0 + 3 * ((1 - t) ** 2) * t * p1 + 3 * (1 - t) * (t ** 2) * p2 + (t ** 3) * p3


def add_swept_tube(mb: MeshBuilder, centerline, rx_list, rz_list, shape="squoval",
                   n_seg=20, cap_start=True, cap_end=True, up_hint=None, u_shift=None):
    """Sweep a 2D cross-section along a 3D spline with optional fore-aft asymmetric shift `u_shift`."""
    pts = np.asarray(centerline, dtype=np.float64)
    m = len(pts)
    prof = cross_profile(shape, n_seg)
    rings, ring_norms = [], []

    for i in range(m):
        t = (pts[1] - pts[0]) if i == 0 else ((pts[-1] - pts[-2]) if i == m - 1 else (pts[i + 1] - pts[i - 1]))
        t = t / max(np.linalg.norm(t), 1e-8)
        if up_hint is not None:
            lat = np.asarray(up_hint, dtype=np.float64)
        else:
            lat = np.array([0.0, 0.0, 1.0], dtype=np.float64)
            if abs(np.dot(t, lat)) > 0.92:
                lat = np.array([0.0, 1.0, 0.0], dtype=np.float64)
        u_dir = np.cross(lat, t)
        u_dir /= max(np.linalg.norm(u_dir), 1e-8)
        if abs(u_dir[0]) > 0.25:
            if u_dir[0] < 0:
                u_dir = -u_dir
        elif u_dir[1] < 0:
            u_dir = -u_dir
        v_dir = np.cross(t, u_dir)
        v_dir /= max(np.linalg.norm(v_dir), 1e-8)

        rx = float(rx_list[i])
        rz = float(rz_list[i])
        sh = float(u_shift[i]) if u_shift is not None else 0.0
        ctr = pts[i] + u_dir * sh
        ring = ctr + np.outer(prof[:, 0] * rx, u_dir) + np.outer(prof[:, 1] * rz, v_dir)
        dp = np.roll(prof, -1, axis=0) - np.roll(prof, 1, axis=0)
        p_tan = np.outer(dp[:, 0] * rx, u_dir) + np.outer(dp[:, 1] * rz, v_dir)
        nrm = np.cross(p_tan, t)
        if np.sum(nrm * (ring - ctr)) < 0:
            nrm = -nrm
        nrm /= np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-8)
        rings.append(ring)
        ring_norms.append(nrm)

    V = np.vstack(rings)
    N = np.vstack(ring_norms)
    tris = []
    for i in range(m - 1):
        r0, r1 = i * n_seg, (i + 1) * n_seg
        for k in range(n_seg):
            kn = (k + 1) % n_seg
            a, b, c, d = r0 + k, r0 + kn, r1 + kn, r1 + k
            if np.dot(np.cross(V[b] - V[a], V[c] - V[a]), N[a]) >= 0:
                tris.append([a, b, c]); tris.append([a, c, d])
            else:
                tris.append([a, c, b]); tris.append([a, d, c])
    mb.add_mesh(V, N, np.array(tris, dtype=np.int32))

    for is_end, r_idx, cap_flag in ((False, 0, cap_start), (True, m - 1, cap_end)):
        if not cap_flag:
            continue
        ring = rings[r_idx]
        ctr = ring.mean(axis=0)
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


def add_sculpted_web(mb: MeshBuilder, poly_xy, half_z, z_center=Z_MID, bevel_frac=0.35):
    """Build a smooth beveled 3D monocoque junction gusset / fairing from a 2D XY polygon!
    Eliminates blunt pipe corners at head-tube/down-tube/fork-crown/BB/seat-cluster junctions."""
    pts2 = np.asarray(poly_xy, dtype=np.float64)
    n = len(pts2)
    # Ensure CCW in XY
    area = 0.5 * sum(pts2[i, 0] * pts2[(i + 1) % n, 1] - pts2[(i + 1) % n, 0] * pts2[i, 1] for i in range(n))
    if area < 0:
        pts2 = pts2[::-1]
    ctr2 = pts2.mean(axis=0)

    # 3 z-layers per side for smooth rounded monocoque cross-section:
    # outer edge at z_center, mid-bevel at ±half_z*0.72, flat core at ±half_z
    z_layers = [
        (0.0, 1.00),
        (0.68, 0.90),
        (1.00, 0.72),
    ]
    # Build positive Z shell and negative Z shell
    for side in (1.0, -1.0):
        rings = []
        for zf, sf in z_layers:
            xy = ctr2 + (pts2 - ctr2) * sf
            z = np.full((n, 1), z_center + side * half_z * zf)
            rings.append(np.hstack([xy, z]))
        # Center cap point
        cap = np.array([[ctr2[0], ctr2[1], z_center + side * half_z]], dtype=np.float64)
        V = np.vstack(rings + [cap])
        tris = []
        for li in range(len(z_layers) - 1):
            r0, r1 = li * n, (li + 1) * n
            for k in range(n):
                kn = (k + 1) % n
                if side > 0:
                    tris.append([r0 + k, r0 + kn, r1 + kn])
                    tris.append([r0 + k, r1 + kn, r1 + k])
                else:
                    tris.append([r0 + k, r1 + kn, r0 + kn])
                    tris.append([r0 + k, r1 + k, r1 + kn])
        # Cap fan
        r_top = (len(z_layers) - 1) * n
        c_idx = len(V) - 1
        for k in range(n):
            kn = (k + 1) % n
            if side > 0:
                tris.append([r_top + k, r_top + kn, c_idx])
            else:
                tris.append([r_top + k, c_idx, r_top + kn])
        F = np.array(tris, dtype=np.int32)
        # Smooth vertex normals
        N = np.zeros_like(V)
        v0, v1, v2 = V[F[:, 0]], V[F[:, 1]], V[F[:, 2]]
        fn = np.cross(v1 - v0, v2 - v0)
        for j in range(3):
            np.add.at(N, F[:, j], fn)
        N /= np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-8)
        mb.add_mesh(V, N, F)


def add_ttf_wordmark(mb: MeshBuilder, text: str, dt_pts, rz_list, height=0.025, length=0.28,
                     t0=0.18, t1=0.82, proud=0.0012, font_path=FONT_BOLD, letter_spacing=4, v_bias=0.0):
    """Render REAL TrueType brand typography cleanly onto BOTH sides of the down tube
    by rasterizing the TTF at crisp resolution and generating horizontal-run quads contoured
    directly onto the down tube's exact 3D spline & lateral width."""
    pts = np.asarray(dt_pts, dtype=np.float64)
    # Arc-length parameterization of down tube spline
    segs = np.linalg.norm(np.diff(pts, axis=0), axis=1)
    arc = np.concatenate([[0.0], np.cumsum(segs)])
    total_len = float(arc[-1])

    # Render crisp wide sans-serif brand typography in Pillow using Inter (wide, authentic cycling wordmarks!)
    font_px = 42
    fnt = ImageFont.truetype(FONT_INTER, font_px)
    try:
        fnt.set_variation_by_axes([800])
    except Exception:
        pass
    # Measure with generous pro-bike letter tracking
    advs = [int(fnt.getlength(ch)) for ch in text]
    w_img = sum(advs) + letter_spacing * max(0, len(text) - 1) + 16
    h_img = font_px + 20
    im = Image.new("L", (w_img, h_img), 0)
    dr = ImageDraw.Draw(im)
    cx = 8
    for ch, adv in zip(text, advs):
        dr.text((cx, 6), ch, fill=255, font=fnt)
        cx += adv + letter_spacing
    arr = np.array(im) > 115
    ys, xs = np.where(arr)
    if len(xs) == 0:
        return
    arr = arr[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    gh, gw = arr.shape
    # Stretch cleanly along down tube to authentic pro-bike wordmark span
    real_len = min(length, height * (float(gw) / float(gh)) * 1.18)
    real_h = min(height, real_len * (float(gh) / float(gw)) * 1.05)
    s_center = total_len * (t0 + t1) * 0.5
    s_start = s_center - real_len * 0.5

    def eval_spline(s_val):
        s_c = max(0.0, min(total_len, s_val))
        idx = int(np.searchsorted(arc, s_c, side="right")) - 1
        idx = max(0, min(len(pts) - 2, idx))
        f = (s_c - arc[idx]) / max(arc[idx + 1] - arc[idx], 1e-8)
        p = pts[idx] * (1 - f) + pts[idx + 1] * f
        rz = float(rz_list[idx]) * (1 - f) + float(rz_list[idx + 1]) * f
        u = pts[idx + 1] - pts[idx]
        u /= max(np.linalg.norm(u), 1e-8)
        v = np.cross(np.array([0.0, 0.0, 1.0]), u)
        v /= max(np.linalg.norm(v), 1e-8)
        if v[1] < 0:
            v = -v
        return p, u, v, rz

    # Downsample slightly vertically if tall so triangle budget stays crisp (~1200-2200 verts)
    step_r = 2 if gh > 24 else 1
    for side in (-1.0, 1.0):
        z_nrm = np.array([0.0, 0.0, side], dtype=np.float64)
        for r in range(0, gh, step_r):
            r2 = min(gh, r + step_r)
            row_on = arr[r:r2].any(axis=0)
            v0_n = 0.5 - float(r2) / float(gh)
            v1_n = 0.5 - float(r) / float(gh)
            # Extract contiguous horizontal runs
            run_s = -1
            for c in range(gw + 1):
                on = c < gw and bool(row_on[c])
                if on and run_s < 0:
                    run_s = c
                elif not on and run_s >= 0:
                    # Flip horizontal coordinate on -Z side so text reads left-to-right on BOTH sides!
                    if side > 0:
                        u0_n = float(run_s) / float(gw)
                        u1_n = float(c) / float(gw)
                    else:
                        u0_n = 1.0 - float(c) / float(gw)
                        u1_n = 1.0 - float(run_s) / float(gw)
                    pa, ua, va, rza = eval_spline(s_start + u0_n * real_len)
                    pb, ub, vb, rzb = eval_spline(s_start + u1_n * real_len)
                    # Contour decal cleanly to the oval/kamm surface cross-section height
                    def surf_z(rz_val, vn):
                        # Elliptical bulge across tube side face
                        c_fac = math.sqrt(max(0.45, 1.0 - (vn * 1.45) ** 2))
                        return side * (rz_val * c_fac + proud)
                    p00 = pa + va * (v0_n * real_h + v_bias) + np.array([0, 0, surf_z(rza, v0_n)])
                    p10 = pb + vb * (v0_n * real_h + v_bias) + np.array([0, 0, surf_z(rzb, v0_n)])
                    p11 = pb + vb * (v1_n * real_h + v_bias) + np.array([0, 0, surf_z(rzb, v1_n)])
                    p01 = pa + va * (v1_n * real_h + v_bias) + np.array([0, 0, surf_z(rza, v1_n)])
                    V = np.array([p00, p10, p11, p01], dtype=np.float64)
                    N = np.tile(z_nrm, (4, 1))
                    if np.dot(np.cross(p10 - p00, p11 - p00), z_nrm) >= 0:
                        F = np.array([[0, 1, 2], [0, 2, 3]], dtype=np.int32)
                    else:
                        F = np.array([[0, 2, 1], [0, 3, 2]], dtype=np.int32)
                    mb.add_mesh(V, N, F)
                    run_s = -1


def add_paint_stripe(mb: MeshBuilder, pts, rz_list, t_a, t_b, v_lo, v_hi, proud=0.0011):
    """Add a crisp sleek racing paint stripe hugging both sides of any tube."""
    pts = np.asarray(pts, dtype=np.float64)
    n = len(pts)
    i0 = max(0, int(round(t_a * (n - 1))))
    i1 = min(n - 1, int(round(t_b * (n - 1))))
    if i1 <= i0:
        return
    for side in (-1.0, 1.0):
        z_nrm = np.array([0.0, 0.0, side], dtype=np.float64)
        for i in range(i0, i1):
            pa, pb = pts[i], pts[i + 1]
            u = pb - pa; u /= max(np.linalg.norm(u), 1e-8)
            v = np.cross(np.array([0.0, 0.0, 1.0]), u); v /= max(np.linalg.norm(v), 1e-8)
            if v[1] < 0: v = -v
            rza, rzb = float(rz_list[i]) + proud, float(rz_list[i + 1]) + proud
            p00 = pa + v * v_lo + np.array([0, 0, side * rza])
            p10 = pb + v * v_lo + np.array([0, 0, side * rzb])
            p11 = pb + v * v_hi + np.array([0, 0, side * rzb])
            p01 = pa + v * v_hi + np.array([0, 0, side * rza])
            V = np.array([p00, p10, p11, p01], dtype=np.float64)
            N = np.tile(z_nrm, (4, 1))
            if np.dot(np.cross(p10 - p00, p11 - p00), z_nrm) >= 0:
                F = np.array([[0, 1, 2], [0, 2, 3]], dtype=np.int32)
            else:
                F = np.array([[0, 2, 1], [0, 3, 2]], dtype=np.int32)
            mb.add_mesh(V, N, F)


def seat_pt(y):
    """Exact point along the seat tube axis BB -> SADDLE_CLAMP at height y."""
    d = SADDLE_CLAMP - BB
    t = (y - BB[1]) / d[1]
    p = BB + d * t
    p[2] = Z_MID + (Z_POST - Z_MID) * max(0.0, min(1.0, t))
    return p


def ht_pt(y):
    """Exact point along the head tube axis HT_BOT_REF -> STEM_BASE at height y."""
    d = STEM_BASE - HT_BOT_REF
    t = (y - HT_BOT_REF[1]) / d[1]
    p = HT_BOT_REF + d * t
    p[2] = Z_MID + (Z_STEM - Z_MID) * max(0.0, min(1.0, t))
    return p


# --------------------------------------------------------------------------- 1. CANYON AEROAD CFR
def build_canyon_aeroad():
    """Authentic Canyon Aeroad CFR:
    - Razor-flat horizontal top tube (y=0.818 -> 0.838) with sharp Canyon angular junctions
    - Faceted vertical-front aero head tube merging seamlessly into deep straight aero fork blades
    - Deep Kamm-tail down tube & deep airfoil seat tube with tight rear-wheel cutout
    - Thick wide aero seatstays dropped cleanly to y=0.635 + sculpted monocoque BB gusset
    - Iconic Canyon CFR two-tone livery: Canyon Pro Red main frame + Stealth Black rear stays,
      fork inner accent & aero seatpost + huge crisp real-font white CANYON wordmark!
    """
    main = MeshBuilder()
    stealth = MeshBuilder()
    logo = MeshBuilder()

    ht_top = ht_pt(0.848)
    ht_bot = ht_pt(0.672)
    st_top = seat_pt(0.818)

    # Monocoque head-tube + upper down-tube + fork-crown seamless aero gusset (no pipe gaps!)
    add_sculpted_web(main, [
        [0.720, 0.844], [0.806, 0.850], [0.868, 0.662], [0.822, 0.640], [0.768, 0.720], [0.742, 0.795],
    ], half_z=0.020, z_center=Z_MID + 0.002)

    # Monocoque BB aero gusset blending down tube + seat tube + chainstays
    add_sculpted_web(main, [
        [0.360, 0.258], [0.448, 0.260], [0.478, 0.340], [0.398, 0.375], [0.348, 0.310],
    ], half_z=0.028, z_center=Z_MID)

    # Head tube (deep Kamm-tail, vertical aero front edge)
    ht_pts = sample_line(ht_bot + np.array([0.004, -0.008, 0.0]), ht_top + np.array([-0.001, 0.004, 0.0]), 10)
    add_swept_tube(main, ht_pts, np.linspace(0.036, 0.031, 10), np.linspace(0.021, 0.018, 10), shape="kamm", n_seg=20)
    # Flush aero spacer stack into stem
    sp_pts = sample_line(ht_top - np.array([0.0, 0.003, 0.0]), STEM_BASE + np.array([0.0, 0.007, 0.0]), 5)
    add_swept_tube(stealth, sp_pts, np.full(5, 0.024), np.full(5, 0.016), shape="kamm", n_seg=16)

    # Dead-flat horizontal aero top tube (signature Aeroad!)
    tt_pts = sample_line(st_top + np.array([0.004, -0.013, 0.0]), ht_top + np.array([-0.014, -0.014, 0.0]), 12)
    tt_rx = np.linspace(0.016, 0.022, 12)
    tt_rz = np.linspace(0.017, 0.021, 12)
    add_swept_tube(main, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)
    # Sleek top-tube CFR black stripe
    add_paint_stripe(stealth, tt_pts, tt_rz, 0.08, 0.88, 0.006, 0.013)

    # Deep straight Kamm-tail down tube
    dt_pts = sample_line(BB + np.array([0.014, 0.018, 0.0]), ht_bot + np.array([-0.012, 0.028, 0.0]), 16)
    dt_rx = np.linspace(0.036, 0.037, 16)
    dt_rz = np.linspace(0.024, 0.020, 16)
    add_swept_tube(main, dt_pts, dt_rx, dt_rz, shape="kamm", n_seg=22)

    # BB shell
    bb_pts = sample_line(BB + np.array([0, 0, -0.036]), BB + np.array([0, 0, 0.036]), 6)
    add_swept_tube(main, bb_pts, np.full(6, 0.034), np.full(6, 0.034), shape="round", n_seg=18, up_hint=[0, 1, 0])

    # Deep vertical aero seat tube with smooth rear-wheel cutout
    st_mid = seat_pt(0.54) + np.array([0.012, 0.0, 0.0])
    st_pts = sample_bezier(BB + np.array([0, 0.006, 0]), st_mid, st_top, 16)
    add_swept_tube(main, st_pts, np.linspace(0.032, 0.026, 16), np.linspace(0.020, 0.014, 16), shape="kamm", n_seg=20)
    # Seat-cluster monocoque gusset
    add_sculpted_web(main, [
        [st_top[0] - 0.018, st_top[1] + 0.004], [st_top[0] + 0.055, st_top[1] + 0.002],
        [st_top[0] + 0.045, st_top[1] - 0.045], [st_top[0] - 0.012, st_top[1] - 0.040],
    ], half_z=0.016, z_center=Z_POST)

    # Deep SP0046 carbon aero blade seatpost -> exact locked SADDLE_CLAMP!
    post_pts = sample_line(st_top - np.array([-0.005, 0.016, 0.0]), SADDLE_CLAMP + np.array([0, -0.002, 0]), 10)
    add_swept_tube(stealth, post_pts, np.linspace(0.023, 0.019, 10), np.linspace(0.010, 0.009, 10), shape="d_post", n_seg=18)

    # Wide straight deep-blade aero fork (integrated seamlessly with lower head tube!)
    crown_c = ht_bot + np.array([0.008, -0.010, 0.0])
    for side in (-1.0, 1.0):
        f_pts = sample_bezier(
            crown_c + np.array([0.0, 0.008, side * 0.025]),
            np.array([0.912, 0.540, Z_MID + side * 0.057]),
            FRONT_AXLE + np.array([0.0, 0.0, side * 0.055]), 14
        )
        # Upper 70% painted frame color, lower 30% sleek gloss black CFR fade!
        add_swept_tube(main, f_pts[:10], np.linspace(0.030, 0.022, 10), np.linspace(0.010, 0.008, 10), shape="blade", n_seg=16)
        add_swept_tube(stealth, f_pts[9:], np.linspace(0.022, 0.018, 5), np.linspace(0.008, 0.007, 5), shape="blade", n_seg=16)

    # Dropped broad aero seatstays (y=0.635, sleek stealth carbon CFR finish!)
    ss_j = seat_pt(0.635)
    for side in (-1.0, 1.0):
        ss_pts = sample_bezier(
            ss_j + np.array([-0.012, 0.0, side * 0.012]),
            np.array([0.165, 0.505, Z_MID + side * 0.051]),
            REAR_AXLE + np.array([0.004, 0.006, side * 0.058]), 12
        )
        add_swept_tube(stealth, ss_pts, np.linspace(0.013, 0.009, 12), np.linspace(0.0075, 0.006, 12), shape="blade", n_seg=14)
        # Beefy aero chainstays
        cs_pts = sample_bezier(
            BB + np.array([-0.008, -0.002, side * 0.030]),
            np.array([0.205, 0.298, Z_MID + side * 0.056]),
            REAR_AXLE + np.array([0.004, -0.004, side * 0.058]), 12
        )
        add_swept_tube(main, cs_pts[:7], np.linspace(0.019, 0.014, 7), np.linspace(0.010, 0.008, 7), shape="squoval", n_seg=14)
        add_swept_tube(stealth, cs_pts[6:], np.linspace(0.014, 0.010, 6), np.linspace(0.008, 0.0065, 6), shape="squoval", n_seg=14)

    # Real TrueType crisp white CANYON down-tube wordmark
    add_ttf_wordmark(logo, "CANYON", dt_pts, dt_rz, height=0.030, length=0.31, t0=0.14, t1=0.84,
                     proud=0.0014, font_path=FONT_BOLD, letter_spacing=8)

    # Exact roughness=0.85, metallic=0.0 matching original garage_v14 cel/pixel lighting!
    return [
        ("Aeroad", [0.68, 0.025, 0.022, 1.0], 0.85, 0.0, main.finalize()),
        ("AeroStealth", [0.014, 0.016, 0.022, 1.0], 0.85, 0.0, stealth.finalize()),
        ("AeroLogo", [0.94, 0.95, 0.97, 1.0], 0.85, 0.0, logo.finalize()),
    ]


# --------------------------------------------------------------------------- 2. CANYON ULTIMATE CFR
def build_canyon_ultimate():
    """Authentic Canyon Ultimate CFR:
    - Crisp classic open diamond climbing silhouette (slight refined slope y=0.798 -> 0.840)
    - Sharp sculpted Canyon head-tube & seat-tube junctions (monocoque webs, zero clumsy blobs)
    - Lean semi-aero D-shaped climbing tubes & slender straight fork blades
    - Delicate high-mid climbing seatstays (y=0.764) + slender SP0064 carbon seatpost
    - Iconic Canyon Ultimate Stealth Silver/White + Black CFR wordmark & accents!
    """
    main = MeshBuilder()
    stealth = MeshBuilder()
    logo = MeshBuilder()

    ht_top = ht_pt(0.846)
    ht_bot = ht_pt(0.678)
    st_top = seat_pt(0.798)

    # Sleek minimal monocoque head-tube junction web
    add_sculpted_web(main, [
        [0.742, 0.840], [0.798, 0.846], [0.854, 0.674], [0.822, 0.664], [0.778, 0.742], [0.754, 0.806],
    ], half_z=0.017, z_center=Z_MID + 0.002)

    ht_pts = sample_line(ht_bot + np.array([0.002, -0.005, 0.0]), ht_top + np.array([-0.001, 0.004, 0.0]), 10)
    add_swept_tube(main, ht_pts, np.linspace(0.023, 0.021, 10), np.linspace(0.019, 0.017, 10), shape="squoval", n_seg=18)
    sp_pts = sample_line(ht_top - np.array([0, 0.002, 0]), STEM_BASE + np.array([0, 0.007, 0]), 5)
    add_swept_tube(stealth, sp_pts, np.full(5, 0.017), np.full(5, 0.015), shape="round", n_seg=16)

    # Crisp slender racing top tube
    tt_pts = sample_line(st_top + np.array([0.002, -0.010, 0.0]), ht_top + np.array([-0.008, -0.012, 0.0]), 12)
    tt_rx = np.linspace(0.011, 0.015, 12)
    tt_rz = np.linspace(0.013, 0.016, 12)
    add_swept_tube(main, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)
    add_paint_stripe(stealth, tt_pts, tt_rz, 0.04, 0.94, 0.005, 0.009)

    # Lean D-shaped climbing down tube
    dt_pts = sample_line(BB + np.array([0.012, 0.014, 0.0]), ht_bot + np.array([-0.008, 0.018, 0.0]), 14)
    dt_rx = np.linspace(0.023, 0.022, 14)
    dt_rz = np.linspace(0.019, 0.017, 14)
    add_swept_tube(main, dt_pts, dt_rx, dt_rz, shape="squoval", n_seg=18)

    bb_pts = sample_line(BB + np.array([0, 0, -0.034]), BB + np.array([0, 0, 0.034]), 6)
    add_swept_tube(main, bb_pts, np.full(6, 0.026), np.full(6, 0.026), shape="round", n_seg=16, up_hint=[0, 1, 0])

    # Pencil-slim climbing seat tube
    st_pts = sample_line(BB + np.array([0, 0.004, 0]), st_top, 12)
    add_swept_tube(main, st_pts, np.linspace(0.017, 0.015, 12), np.linspace(0.016, 0.0145, 12), shape="round", n_seg=18)

    # Slender SP0064 D-carbon seatpost -> exact locked SADDLE_CLAMP!
    post_pts = sample_line(st_top - np.array([-0.004, 0.015, 0]), SADDLE_CLAMP + np.array([0, -0.002, 0]), 10)
    add_swept_tube(stealth, post_pts, np.linspace(0.013, 0.0115, 10), np.linspace(0.011, 0.010, 10), shape="d_post", n_seg=16)

    # Slender straight carbon climbing fork (classic crisp Ultimate look)
    crown_c = ht_bot + np.array([0.004, -0.006, 0.0])
    for side in (-1.0, 1.0):
        f_pts = sample_bezier(
            crown_c + np.array([0.0, 0.004, side * 0.020]),
            np.array([0.908, 0.525, Z_MID + side * 0.055]),
            FRONT_AXLE + np.array([0.0, 0.0, side * 0.054]), 12
        )
        add_swept_tube(main, f_pts, np.linspace(0.0175, 0.0115, 12), np.linspace(0.0085, 0.0065, 12), shape="squoval", n_seg=16)

    # Classic high delicate climbing seatstays (y=0.764)
    ss_j = seat_pt(0.764)
    for side in (-1.0, 1.0):
        ss_pts = sample_bezier(
            ss_j + np.array([-0.006, 0.0, side * 0.011]),
            np.array([0.136, 0.568, Z_MID + side * 0.048]),
            REAR_AXLE + np.array([0.004, 0.004, side * 0.057]), 12
        )
        add_swept_tube(main, ss_pts, np.linspace(0.0068, 0.0052, 12), np.linspace(0.0065, 0.0052, 12), shape="round", n_seg=12)
        cs_pts = sample_bezier(
            BB + np.array([-0.006, -0.002, side * 0.025]),
            np.array([0.205, 0.305, Z_MID + side * 0.054]),
            REAR_AXLE + np.array([0.004, -0.004, side * 0.057]), 12
        )
        add_swept_tube(main, cs_pts, np.linspace(0.0125, 0.0075, 12), np.linspace(0.0085, 0.0055, 12), shape="squoval", n_seg=14)

    # Crisp real-font black CANYON wordmark on light frame
    add_ttf_wordmark(logo, "CANYON", dt_pts, dt_rz, height=0.022, length=0.28, t0=0.16, t1=0.82,
                     proud=0.0013, font_path=FONT_BOLD, letter_spacing=7)

    return [
        ("Ultimate", [0.76, 0.79, 0.83, 1.0], 0.85, 0.0, main.finalize()),
        ("UltimateStealth", [0.016, 0.019, 0.026, 1.0], 0.85, 0.0, stealth.finalize()),
        ("UltimateLogo", [0.012, 0.014, 0.018, 1.0], 0.85, 0.0, logo.finalize()),
    ]


# --------------------------------------------------------------------------- 3. RIBBLE ULTRA SL R
def build_ribble_ultra_slr():
    """Authentic Ribble Ultra SL R:
    - Seamless unified aero front end: deep extended aero head tube + flush integrated fork crown
      with ZERO step into the down tube + broad wide-stance deep fork blades!
    - Signature FLARED aero down tube (tapered behind front wheel, then flaring MASSIVELY wider/deeper
      toward the BB to shelter the bottle zone — Ribble Ultra SL R's defining wind-tunnel hallmark!)
    - Aggressive low-slung horizontal aero top tube + concave rear-wheel cutout on the deep seat tube
    - Super-dropped flat aero seatstays (y=0.595) + deep boxed chainstays
    - Authentic Ribble CustomColour two-tone livery: Gloss Deep Carbon rear triangle & fork + vibrant
      Metallic Teal/Anthracite front + crisp real-font RIBBLE down-tube wordmark!
    """
    main = MeshBuilder()
    carbon = MeshBuilder()
    logo = MeshBuilder()

    ht_top = ht_pt(0.849)
    ht_bot = ht_pt(0.665)
    st_top = seat_pt(0.814)

    # Seamless unified aero head-tube + fork-crown + upper-downtube fairing (ZERO gap!)
    add_sculpted_web(main, [
        [0.715, 0.846], [0.812, 0.850], [0.884, 0.654], [0.836, 0.620], [0.752, 0.695], [0.735, 0.795],
    ], half_z=0.022, z_center=Z_MID + 0.002)

    # Smooth flared bottle-shielding BB fairing (Ribble Ultra SL R hallmark, sleek continuous curve!)
    add_sculpted_web(main, [
        [0.355, 0.258], [0.456, 0.264], [0.515, 0.352], [0.435, 0.388], [0.348, 0.312],
    ], half_z=0.029, z_center=Z_MID)

    # Deep aero head tube
    ht_pts = sample_line(ht_bot + np.array([0.008, -0.012, 0.0]), ht_top + np.array([-0.002, 0.005, 0.0]), 10)
    add_swept_tube(main, ht_pts, np.linspace(0.042, 0.034, 10), np.linspace(0.023, 0.019, 10), shape="kamm", n_seg=20)
    sp_pts = sample_line(ht_top - np.array([0, 0.003, 0]), STEM_BASE + np.array([0, 0.008, 0]), 5)
    add_swept_tube(carbon, sp_pts, np.full(5, 0.026), np.full(5, 0.016), shape="kamm", n_seg=16)

    # Low-slung aggressive flat-arched aero top tube
    tt_pts = sample_bezier(st_top + np.array([0.003, -0.014, 0]), np.array([0.525, 0.824, Z_STEM]), ht_top + np.array([-0.014, -0.014, 0]), 12)
    tt_rx = np.linspace(0.017, 0.025, 12)
    tt_rz = np.linspace(0.017, 0.022, 12)
    add_swept_tube(main, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)

    # FLARED Ribble Ultra SL R Down Tube: wraps front wheel tightly then flares huge toward BB!
    dt_pts = sample_cubic(
        BB + np.array([0.020, 0.022, 0.0]),
        np.array([0.550, 0.380, Z_MID]),
        np.array([0.700, 0.545, Z_MID + 0.001]),
        ht_bot + np.array([-0.008, 0.024, 0.0]), 18
    )
    # Dramatically flared lower section (44mm half-depth = 88mm deep!) tapering slightly toward head tube
    dt_rx = np.concatenate([np.linspace(0.044, 0.040, 9), np.linspace(0.039, 0.036, 9)])
    dt_rz = np.linspace(0.028, 0.021, 18)
    add_swept_tube(main, dt_pts, dt_rx, dt_rz, shape="kamm", n_seg=22)

    bb_pts = sample_line(BB + np.array([0, 0, -0.039]), BB + np.array([0, 0, 0.039]), 6)
    add_swept_tube(carbon, bb_pts, np.full(6, 0.037), np.full(6, 0.037), shape="round", n_seg=18, up_hint=[0, 1, 0])

    # Deep aero seat tube with dramatic concave rear-wheel cutout
    st_pts = sample_cubic(
        BB + np.array([0.0, 0.006, 0.0]),
        seat_pt(0.45) + np.array([0.020, 0.0, 0.0]),
        seat_pt(0.66) + np.array([0.014, 0.0, 0.0]),
        st_top, 16
    )
    add_swept_tube(carbon, st_pts[:9], np.linspace(0.036, 0.032, 9), np.linspace(0.021, 0.016, 9), shape="kamm", n_seg=20)
    add_swept_tube(main, st_pts[8:], np.linspace(0.032, 0.027, 8), np.linspace(0.016, 0.014, 8), shape="kamm", n_seg=20)

    # Deep aero carbon seatpost -> exact locked SADDLE_CLAMP!
    post_pts = sample_line(st_top - np.array([-0.005, 0.016, 0]), SADDLE_CLAMP + np.array([0, -0.002, 0]), 10)
    add_swept_tube(carbon, post_pts, np.linspace(0.024, 0.020, 10), np.linspace(0.010, 0.009, 10), shape="d_post", n_seg=18)

    # Broad wide-stance Ribble Ultra aero fork blades (integrated flush crown + stealth carbon lower)
    crown_c = ht_bot + np.array([0.009, -0.010, 0.0])
    for side in (-1.0, 1.0):
        f_pts = sample_bezier(
            crown_c + np.array([0.0, 0.008, side * 0.028]),
            np.array([0.916, 0.562, Z_MID + side * 0.062]),
            FRONT_AXLE + np.array([0.0, 0.0, side * 0.056]), 14
        )
        add_swept_tube(main, f_pts[:7], np.linspace(0.034, 0.027, 7), np.linspace(0.011, 0.0095, 7), shape="blade", n_seg=16)
        add_swept_tube(carbon, f_pts[6:], np.linspace(0.027, 0.020, 8), np.linspace(0.0095, 0.0075, 8), shape="blade", n_seg=16)

    # Ultra-dropped flat aero seatstays (y=0.592) & massive boxed chainstays in stealth carbon!
    ss_j = seat_pt(0.592)
    for side in (-1.0, 1.0):
        ss_pts = sample_bezier(
            ss_j + np.array([-0.012, 0.0, side * 0.013]),
            np.array([0.168, 0.478, Z_MID + side * 0.053]),
            REAR_AXLE + np.array([0.004, 0.006, side * 0.058]), 12
        )
        add_swept_tube(carbon, ss_pts, np.linspace(0.014, 0.010, 12), np.linspace(0.008, 0.006, 12), shape="blade", n_seg=14)
        cs_pts = sample_bezier(
            BB + np.array([-0.008, -0.002, side * 0.032]),
            np.array([0.208, 0.295, Z_MID + side * 0.056]),
            REAR_AXLE + np.array([0.004, -0.004, side * 0.058]), 12
        )
        add_swept_tube(carbon, cs_pts, np.linspace(0.021, 0.011, 12), np.linspace(0.011, 0.007, 12), shape="squoval", n_seg=14)

    # Crisp real-font white RIBBLE wordmark
    add_ttf_wordmark(logo, "RIBBLE", dt_pts, dt_rz, height=0.031, length=0.31, t0=0.14, t1=0.84,
                     proud=0.0014, font_path=FONT_BOLD, letter_spacing=9)

    return [
        ("RibbleUltra", [0.012, 0.175, 0.245, 1.0], 0.85, 0.0, main.finalize()),
        ("RibbleCarbon", [0.014, 0.017, 0.024, 1.0], 0.85, 0.0, carbon.finalize()),
        ("RibbleLogo", [0.95, 0.96, 0.98, 1.0], 0.85, 0.0, logo.finalize()),
    ]


# --------------------------------------------------------------------------- 4. RIBBLE ULTRA-ROAD
def build_ribble_ultra_road():
    """Authentic Ribble Ultra-Road:
    - Sleek semi-aero sculpted front end (flush aero crown & tapered down tube from Ultra family)
    - Noticeably sloped compact endurance top tube (y=0.768 -> 0.842)
    - Mid-dropped bowed comfort seatstays (y=0.675) + dropped all-road chainstays
    - Tall exposed D-carbon compliance seatpost -> exact locked SADDLE_CLAMP
    - Two-tone Ribble Slate Blue + Matte Carbon rear/fork-inner contrast + crisp RIBBLE wordmark!
    """
    main = MeshBuilder()
    carbon = MeshBuilder()
    logo = MeshBuilder()

    ht_top = ht_pt(0.847)
    ht_bot = ht_pt(0.676)
    st_top = seat_pt(0.768)

    add_sculpted_web(main, [
        [0.735, 0.840], [0.802, 0.846], [0.862, 0.670], [0.826, 0.654], [0.768, 0.732], [0.748, 0.802],
    ], half_z=0.019, z_center=Z_MID + 0.002)

    ht_pts = sample_line(ht_bot + np.array([0.004, -0.008, 0.0]), ht_top + np.array([-0.001, 0.004, 0.0]), 10)
    add_swept_tube(main, ht_pts, np.linspace(0.029, 0.025, 10), np.linspace(0.021, 0.018, 10), shape="kamm", n_seg=18)
    sp_pts = sample_line(ht_top - np.array([0, 0.002, 0]), STEM_BASE + np.array([0, 0.007, 0]), 5)
    add_swept_tube(carbon, sp_pts, np.full(5, 0.020), np.full(5, 0.016), shape="kamm", n_seg=16)

    # Sloped endurance semi-aero top tube
    tt_pts = sample_bezier(st_top + np.array([0.002, -0.011, 0]), np.array([0.525, 0.804, Z_STEM]), ht_top + np.array([-0.010, -0.013, 0]), 12)
    tt_rx = np.linspace(0.013, 0.019, 12)
    tt_rz = np.linspace(0.015, 0.020, 12)
    add_swept_tube(main, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)
    add_paint_stripe(carbon, tt_pts, tt_rz, 0.06, 0.90, 0.005, 0.010)

    # Tapered semi-aero down tube
    dt_pts = sample_line(BB + np.array([0.014, 0.016, 0.0]), ht_bot + np.array([-0.009, 0.021, 0.0]), 14)
    dt_rx = np.linspace(0.028, 0.027, 14)
    dt_rz = np.linspace(0.022, 0.019, 14)
    add_swept_tube(main, dt_pts, dt_rx, dt_rz, shape="kamm", n_seg=20)

    bb_pts = sample_line(BB + np.array([0, 0, -0.036]), BB + np.array([0, 0, 0.036]), 6)
    add_swept_tube(main, bb_pts, np.full(6, 0.030), np.full(6, 0.030), shape="round", n_seg=16, up_hint=[0, 1, 0])

    # Tapered D-section seat tube + tall exposed compliance carbon post
    st_pts = sample_line(BB + np.array([0, 0.005, 0]), st_top, 12)
    add_swept_tube(main, st_pts, np.linspace(0.021, 0.018, 12), np.linspace(0.017, 0.015, 12), shape="d_post", n_seg=18)
    post_pts = sample_line(st_top - np.array([-0.004, 0.014, 0]), SADDLE_CLAMP + np.array([0, -0.002, 0]), 12)
    add_swept_tube(carbon, post_pts, np.linspace(0.0145, 0.013, 12), np.linspace(0.0115, 0.011, 12), shape="d_post", n_seg=16)

    # Gently swept semi-aero endurance carbon fork
    crown_c = ht_bot + np.array([0.005, -0.006, 0.0])
    for side in (-1.0, 1.0):
        f_pts = sample_bezier(
            crown_c + np.array([0.0, 0.005, side * 0.022]),
            np.array([0.900, 0.515, Z_MID + side * 0.056]),
            FRONT_AXLE + np.array([0.0, 0.0, side * 0.055]), 12
        )
        add_swept_tube(main, f_pts[:8], np.linspace(0.023, 0.017, 8), np.linspace(0.0095, 0.0075, 8), shape="blade", n_seg=16)
        add_swept_tube(carbon, f_pts[7:], np.linspace(0.017, 0.014, 5), np.linspace(0.0075, 0.0065, 5), shape="blade", n_seg=16)

    # Mid-dropped comfort-bowed seatstays (y=0.672) & dropped all-road chainstays
    ss_j = seat_pt(0.672)
    for side in (-1.0, 1.0):
        ss_pts = sample_bezier(
            ss_j + np.array([-0.009, 0.0, side * 0.012]),
            np.array([0.138, 0.545, Z_MID + side * 0.050]),
            REAR_AXLE + np.array([0.004, 0.005, side * 0.058]), 12
        )
        add_swept_tube(main, ss_pts, np.linspace(0.009, 0.0068, 12), np.linspace(0.0072, 0.0058, 12), shape="squoval", n_seg=14)
        cs_pts = sample_bezier(
            BB + np.array([-0.007, -0.004, side * 0.028]),
            np.array([0.205, 0.288, Z_MID + side * 0.056]),
            REAR_AXLE + np.array([0.004, -0.004, side * 0.058]), 12
        )
        add_swept_tube(carbon, cs_pts, np.linspace(0.015, 0.009, 12), np.linspace(0.0095, 0.006, 12), shape="squoval", n_seg=14)

    add_ttf_wordmark(logo, "RIBBLE", dt_pts, dt_rz, height=0.024, length=0.29, t0=0.16, t1=0.82,
                     proud=0.0013, font_path=FONT_BOLD, letter_spacing=8)

    return [
        ("RibbleRoad", [0.045, 0.145, 0.300, 1.0], 0.85, 0.0, main.finalize()),
        ("RibbleRoadCarbon", [0.015, 0.018, 0.025, 1.0], 0.85, 0.0, carbon.finalize()),
        ("RibbleRoadLogo", [0.95, 0.96, 0.98, 1.0], 0.85, 0.0, logo.finalize()),
    ]


# --------------------------------------------------------------------------- 5. SPECIALIZED TARMAC SL9
def build_tarmac_sl9():
    """Authentic Specialized S-Works Tarmac SL9 (SL8/SL9 silhouette):
    - Iconic protruding 'SPEED SNIFFER' pointed forward aero nose cone ahead of the head tube!
    - Dramatically tapered arched top tube: deep & muscular at the Speed Sniffer head tube,
      tapering super slim into the skinny Aethos-inspired rear seat cluster!
    - Deep truncated aero down tube + razor-narrow vertical aero seat tube & skinny aero post
    - Low-dropped ultra-thin flattened aero seatstays (y=0.655)
    - Iconic S-Works pro livery: Gloss Deep Red/Crimson front sweeping into Satin Raw Carbon
      rear triangle & lower fork + razor-sharp real-font white S-WORKS down-tube wordmark!
    """
    main = MeshBuilder()
    carbon = MeshBuilder()
    logo = MeshBuilder()

    ht_top = ht_pt(0.848)
    ht_bot = ht_pt(0.672)
    st_top = seat_pt(0.794)

    # THE ICONIC SPEED SNIFFER NOSE CONE + monocoque head-tube/fork-crown fairing (sleek tapered shark nose!)
    add_sculpted_web(main, [
        [0.728, 0.844], [0.802, 0.850], [0.830, 0.812], [0.850, 0.742],
        [0.862, 0.664], [0.826, 0.652], [0.768, 0.730], [0.748, 0.798],
    ], half_z=0.019, z_center=Z_MID + 0.002)

    # Head tube with forward-shifted Speed Sniffer airfoil core
    ht_pts = sample_bezier(ht_bot + np.array([0.005, -0.008, 0]), np.array([0.818, 0.772, Z_STEM]), ht_top + np.array([-0.001, 0.004, 0]), 12)
    ht_rx = np.array([0.031, 0.033, 0.035, 0.037, 0.038, 0.037, 0.035, 0.033, 0.031, 0.029, 0.026, 0.024])
    add_swept_tube(main, ht_pts, ht_rx, np.linspace(0.021, 0.017, 12), shape="kamm", n_seg=20)
    sp_pts = sample_line(ht_top - np.array([0, 0.003, 0]), STEM_BASE + np.array([0, 0.008, 0]), 5)
    add_swept_tube(carbon, sp_pts, np.full(5, 0.023), np.full(5, 0.016), shape="kamm", n_seg=16)

    # Dramatically tapered, gracefully arched Tarmac SL8/SL9 top tube (thick front -> razor-thin rear!)
    tt_pts = sample_cubic(
        st_top + np.array([0.002, -0.009, 0.0]),
        np.array([0.420, 0.814, Z_STEM]),
        np.array([0.620, 0.836, Z_STEM]),
        ht_top + np.array([-0.010, -0.014, 0.0]), 16
    )
    tt_rx = np.linspace(0.010, 0.023, 16)   # dramatic taper!
    tt_rz = np.linspace(0.012, 0.020, 16)
    add_swept_tube(main, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)

    # Deep Kamm-tail aero down tube
    dt_pts = sample_line(BB + np.array([0.014, 0.016, 0.0]), ht_bot + np.array([-0.010, 0.024, 0.0]), 16)
    dt_rx = np.linspace(0.031, 0.034, 16)
    dt_rz = np.linspace(0.022, 0.019, 16)
    add_swept_tube(main, dt_pts, dt_rx, dt_rz, shape="kamm", n_seg=20)

    # Smooth BB fairing
    add_sculpted_web(main, [
        [0.368, 0.258], [0.446, 0.260], [0.468, 0.332], [0.398, 0.358], [0.362, 0.305],
    ], half_z=0.025, z_center=Z_MID)
    bb_pts = sample_line(BB + np.array([0, 0, -0.035]), BB + np.array([0, 0, 0.035]), 6)
    add_swept_tube(carbon, bb_pts, np.full(6, 0.031), np.full(6, 0.031), shape="round", n_seg=16, up_hint=[0, 1, 0])

    # Razor-narrow Tarmac SL8/SL9 aero seat tube & ultra-slim carbon aero seatpost (SL8/SL9 signature!)
    st_pts = sample_line(BB + np.array([0, 0.005, 0]), st_top, 12)
    add_swept_tube(carbon, st_pts[:6], np.linspace(0.023, 0.019, 6), np.linspace(0.016, 0.013, 6), shape="kamm", n_seg=18)
    add_swept_tube(main, st_pts[5:], np.linspace(0.019, 0.017, 7), np.linspace(0.013, 0.0115, 7), shape="kamm", n_seg=18)
    post_pts = sample_line(st_top - np.array([-0.004, 0.015, 0]), SADDLE_CLAMP + np.array([0, -0.002, 0]), 10)
    add_swept_tube(carbon, post_pts, np.linspace(0.0155, 0.0135, 10), np.linspace(0.0088, 0.0082, 10), shape="d_post", n_seg=16)

    # Deep-bladed wide-stance aero fork (sweeping cleanly from the Speed Sniffer crown!)
    crown_c = ht_bot + np.array([0.007, -0.008, 0.0])
    for side in (-1.0, 1.0):
        f_pts = sample_bezier(
            crown_c + np.array([0.0, 0.006, side * 0.024]),
            np.array([0.912, 0.548, Z_MID + side * 0.058]),
            FRONT_AXLE + np.array([0.0, 0.0, side * 0.055]), 14
        )
        add_swept_tube(main, f_pts[:9], np.linspace(0.027, 0.019, 9), np.linspace(0.0095, 0.0075, 9), shape="blade", n_seg=16)
        add_swept_tube(carbon, f_pts[8:], np.linspace(0.019, 0.015, 6), np.linspace(0.0075, 0.0065, 6), shape="blade", n_seg=16)

    # Ultra-thin dropped flattened race seatstays (y=0.650) & carbon rear stays (S-Works two-tone fade!)
    ss_j = seat_pt(0.650)
    for side in (-1.0, 1.0):
        ss_pts = sample_bezier(
            ss_j + np.array([-0.008, 0.0, side * 0.010]),
            np.array([0.155, 0.512, Z_MID + side * 0.049]),
            REAR_AXLE + np.array([0.004, 0.005, side * 0.058]), 12
        )
        add_swept_tube(carbon, ss_pts, np.linspace(0.0085, 0.0060, 12), np.linspace(0.0065, 0.0050, 12), shape="blade", n_seg=14)
        cs_pts = sample_bezier(
            BB + np.array([-0.007, -0.002, side * 0.028]),
            np.array([0.208, 0.300, Z_MID + side * 0.055]),
            REAR_AXLE + np.array([0.004, -0.004, side * 0.058]), 12
        )
        add_swept_tube(carbon, cs_pts, np.linspace(0.0155, 0.0088, 12), np.linspace(0.0092, 0.0058, 12), shape="squoval", n_seg=14)

    # Real TrueType crisp white S-WORKS down-tube wordmark
    add_ttf_wordmark(logo, "S-WORKS", dt_pts, dt_rz, height=0.026, length=0.32, t0=0.14, t1=0.84,
                     proud=0.0014, font_path=FONT_BOLD, letter_spacing=6)

    return [
        ("TarmacSL9", [0.46, 0.015, 0.024, 1.0], 0.85, 0.0, main.finalize()),
        ("TarmacCarbon", [0.014, 0.016, 0.022, 1.0], 0.85, 0.0, carbon.finalize()),
        ("TarmacLogo", [0.95, 0.96, 0.98, 1.0], 0.85, 0.0, logo.finalize()),
    ]


# --------------------------------------------------------------------------- 6. SPECIALIZED AETHOS 2
def build_aethos_2():
    """Authentic Specialized S-Works Aethos 2:
    - Timeless ultra-minimalist classic diamond silhouette — ZERO aero bulk, ZERO dropped stays!
    - Complexly tapered slender round tubes (thicker gently at head-tube/BB, impossibly thin mid-span!)
    - Hourglass round head tube + traditional exposed round spacers + round seat clamp collar
    - Exceptionally delicate classic HIGH round seatstays (y=0.778) + classically curved slender fork!
    - Stealth Satin Pine / Raw Carbon aesthetic with understated Champagne-Gold S-WORKS wordmark!
    """
    main = MeshBuilder()
    carbon = MeshBuilder()
    logo = MeshBuilder()

    ht_top = ht_pt(0.846)
    ht_bot = ht_pt(0.680)
    st_top = seat_pt(0.790)

    # Hourglass classic round head tube (slim waist in the middle — unmistakable Aethos elegance!)
    ht_pts = sample_line(ht_bot + np.array([0.002, -0.004, 0]), ht_top + np.array([-0.001, 0.003, 0]), 11)
    ht_r = np.array([0.021, 0.0195, 0.0182, 0.0175, 0.0172, 0.0172, 0.0174, 0.0178, 0.0184, 0.0190, 0.0195])
    add_swept_tube(main, ht_pts, ht_r, ht_r, shape="round", n_seg=18)
    # Traditional round spacers into stem
    sp_pts = sample_line(ht_top - np.array([0, 0.002, 0]), STEM_BASE + np.array([0, 0.007, 0]), 5)
    add_swept_tube(carbon, sp_pts, np.full(5, 0.0155), np.full(5, 0.0155), shape="round", n_seg=16)

    # Gracefully tapered pencil-thin round top tube (subtly thicker at head tube -> dainty at seat cluster)
    tt_pts = sample_line(st_top + np.array([0.002, -0.008, 0]), ht_top + np.array([-0.005, -0.010, 0]), 12)
    tt_r = np.linspace(0.0102, 0.0142, 12)
    add_swept_tube(main, tt_pts, tt_r, tt_r, shape="round", n_seg=18)

    # Ultra-slender tapered round climbing down tube (gently curved flare into BB)
    dt_pts = sample_bezier(BB + np.array([0.010, 0.012, 0]), np.array([0.612, 0.486, Z_MID]), ht_bot + np.array([-0.005, 0.015, 0]), 14)
    dt_r = np.array([0.020, 0.0185, 0.0175, 0.0170, 0.0168, 0.0168, 0.0168, 0.0168, 0.0170, 0.0172, 0.0176, 0.0182, 0.0188, 0.0195])
    add_swept_tube(main, dt_pts, dt_r, dt_r, shape="round", n_seg=18)

    bb_pts = sample_line(BB + np.array([0, 0, -0.034]), BB + np.array([0, 0, 0.034]), 6)
    add_swept_tube(main, bb_pts, np.full(6, 0.023), np.full(6, 0.023), shape="round", n_seg=16, up_hint=[0, 1, 0])

    # Pencil-thin round seat tube + traditional round seat clamp + Alpinist round carbon seatpost!
    st_pts = sample_line(BB + np.array([0, 0.004, 0]), st_top, 12)
    add_swept_tube(main, st_pts, np.linspace(0.0158, 0.0142, 12), np.linspace(0.0158, 0.0142, 12), shape="round", n_seg=18)
    col_pts = sample_line(st_top - np.array([-0.002, 0.005, 0]), st_top + np.array([-0.002, 0.007, 0]), 4)
    add_swept_tube(carbon, col_pts, np.full(4, 0.0158), np.full(4, 0.0158), shape="round", n_seg=16)
    post_pts = sample_line(st_top - np.array([-0.004, 0.014, 0]), SADDLE_CLAMP + np.array([0, -0.002, 0]), 10)
    add_swept_tube(carbon, post_pts, np.full(10, 0.0112), np.full(10, 0.0112), shape="round", n_seg=16)

    # Slender classically curved non-aero climbing fork blades!
    crown_c = ht_bot + np.array([0.003, -0.004, 0.0])
    for side in (-1.0, 1.0):
        f_pts = sample_cubic(
            crown_c + np.array([0.0, 0.004, side * 0.019]),
            np.array([0.878, 0.585, Z_MID + side * 0.044]),
            np.array([0.922, 0.440, Z_MID + side * 0.054]),
            FRONT_AXLE + np.array([0.0, 0.0, side * 0.054]), 14
        )
        add_swept_tube(main, f_pts, np.linspace(0.0142, 0.0095, 14), np.linspace(0.0085, 0.0062, 14), shape="round", n_seg=16)

    # Exceptionally dainty classic HIGH round seatstays (y=0.778) & whisper-thin round chainstays!
    ss_j = seat_pt(0.778)
    for side in (-1.0, 1.0):
        ss_pts = sample_bezier(
            ss_j + np.array([-0.005, 0.0, side * 0.010]),
            np.array([0.130, 0.570, Z_MID + side * 0.046]),
            REAR_AXLE + np.array([0.004, 0.004, side * 0.057]), 12
        )
        add_swept_tube(main, ss_pts, np.linspace(0.0056, 0.0048, 12), np.linspace(0.0056, 0.0048, 12), shape="round", n_seg=12)
        cs_pts = sample_bezier(
            BB + np.array([-0.005, -0.002, side * 0.023]),
            np.array([0.205, 0.308, Z_MID + side * 0.053]),
            REAR_AXLE + np.array([0.004, -0.004, side * 0.057]), 12
        )
        add_swept_tube(main, cs_pts, np.linspace(0.0102, 0.0062, 12), np.linspace(0.0078, 0.0052, 12), shape="round", n_seg=14)

    # Understated refined Satin Champagne-Gold S-WORKS wordmark
    add_ttf_wordmark(logo, "S-WORKS", dt_pts, dt_r, height=0.017, length=0.25, t0=0.20, t1=0.78,
                     proud=0.0012, font_path=FONT_BOLD, letter_spacing=6)

    return [
        ("Aethos2", [0.018, 0.062, 0.042, 1.0], 0.85, 0.0, main.finalize()),
        ("AethosCarbon", [0.014, 0.016, 0.022, 1.0], 0.85, 0.0, carbon.finalize()),
        ("AethosLogo", [0.82, 0.72, 0.46, 1.0], 0.85, 0.0, logo.finalize()),
    ]


# --------------------------------------------------------------------------- 7. SPECIALIZED ROUBAIX SL8
def build_roubaix():
    """Authentic Specialized Roubaix SL8:
    - Sleek integrated Future Shock 3.0 mechanical suspension cartridge + conical upper head-tube
      collar tucked cleanly below the stem (no lumpy balls!)
    - Strongly sloped, gracefully arched endurance top tube (y=0.732 -> 0.818)
    - Dropped AfterShock seat-clamp cutout & rubber flex boot exposing a tall offset Pavé D-seatpost!
    - Wide airy 40mm-clearance fork crown & splayed curved endurance stays!
    - Deep Metallic Cobalt Navy + Matte Carbon lower stays/fork & Future Shock collar + crisp S-WORKS!
    """
    main = MeshBuilder()
    carbon = MeshBuilder()
    logo = MeshBuilder()

    # Shorter head tube topped by the sleek Future Shock 3.0 mechanical collar right beneath the stem
    ht_top = ht_pt(0.818)
    ht_bot = ht_pt(0.678)   # Slightly higher crown for generous airy 40mm tyre clearance!
    st_top = seat_pt(0.732) # Famous dropped Pavé seatpost clamp height!

    # Smooth monocoque flared upper head-tube / Future Shock housing
    add_sculpted_web(main, [
        [0.738, 0.812], [0.808, 0.818], [0.862, 0.674], [0.828, 0.662], [0.774, 0.732], [0.752, 0.784],
    ], half_z=0.020, z_center=Z_MID + 0.002)

    ht_pts = sample_line(ht_bot + np.array([0.003, -0.004, 0]), ht_top, 10)
    add_swept_tube(main, ht_pts, np.linspace(0.028, 0.026, 10), np.linspace(0.022, 0.022, 10), shape="squoval", n_seg=18)

    # Sleek Future Shock 3.0 cartridge: smooth conical base cover + tidy matte rubber boot directly into stem!
    fs_base = sample_line(ht_top - np.array([0, 0.002, 0]), ht_pt(0.834), 5)
    add_swept_tube(carbon, fs_base, np.linspace(0.025, 0.020, 5), np.linspace(0.022, 0.019, 5), shape="round", n_seg=18)
    fs_boot = sample_line(ht_pt(0.833), STEM_BASE + np.array([0, 0.006, 0]), 6)
    add_swept_tube(carbon, fs_boot, np.full(6, 0.0185), np.full(6, 0.0185), shape="round", n_seg=18)

    # Gracefully arched, strongly sloped endurance top tube
    tt_pts = sample_cubic(
        st_top + np.array([0.002, -0.009, 0]),
        np.array([0.420, 0.768, Z_STEM]),
        np.array([0.620, 0.800, Z_STEM]),
        ht_top + np.array([-0.008, -0.011, 0]), 16
    )
    tt_rx = np.linspace(0.014, 0.021, 16)
    tt_rz = np.linspace(0.016, 0.021, 16)
    add_swept_tube(main, tt_pts, tt_rx, tt_rz, shape="squoval", n_seg=18)

    # Broad squared-off FreeFoil endurance down tube
    dt_pts = sample_line(BB + np.array([0.014, 0.016, 0]), ht_bot + np.array([-0.008, 0.020, 0]), 14)
    dt_rx = np.linspace(0.029, 0.028, 14)
    dt_rz = np.linspace(0.023, 0.020, 14)
    add_swept_tube(main, dt_pts, dt_rx, dt_rz, shape="kamm", n_seg=20)

    bb_pts = sample_line(BB + np.array([0, 0, -0.037]), BB + np.array([0, 0, 0.037]), 6)
    add_swept_tube(main, bb_pts, np.full(6, 0.031), np.full(6, 0.031), shape="round", n_seg=16, up_hint=[0, 1, 0])

    # Compact seat tube with sculpted AfterShock dropped-clamp flex pocket + extra-long Pavé seatpost!
    st_pts = sample_line(BB + np.array([0, 0.005, 0]), st_top, 12)
    add_swept_tube(main, st_pts, np.linspace(0.022, 0.020, 12), np.linspace(0.018, 0.016, 12), shape="d_post", n_seg=18)
    # Recessed dropped-clamp rubber collar
    boot_pts = sample_line(st_top - np.array([-0.004, 0.010, 0]), seat_pt(0.754), 5)
    add_swept_tube(carbon, boot_pts, np.linspace(0.021, 0.016, 5), np.linspace(0.017, 0.013, 5), shape="d_post", n_seg=16)
    # Extra-long visibly flexing Pavé carbon seatpost (slight graceful rearward sweep into exact SADDLE_CLAMP!)
    post_pts = sample_bezier(
        st_top - np.array([-0.003, 0.008, 0]),
        seat_pt(0.840) + np.array([0.005, 0.0, 0.0]),
        SADDLE_CLAMP + np.array([0, -0.002, 0]), 14
    )
    add_swept_tube(carbon, post_pts, np.linspace(0.0145, 0.013, 14), np.linspace(0.0115, 0.011, 14), shape="d_post", n_seg=16)

    # Wide airy 40mm-clearance curved endurance fork!
    crown_c = ht_bot + np.array([0.004, -0.002, 0.0])
    for side in (-1.0, 1.0):
        f_pts = sample_cubic(
            crown_c + np.array([0.0, 0.004, side * 0.025]),
            np.array([0.875, 0.595, Z_MID + side * 0.048]),
            np.array([0.922, 0.445, Z_MID + side * 0.058]),
            FRONT_AXLE + np.array([0.0, 0.0, side * 0.055]), 14
        )
        add_swept_tube(main, f_pts[:9], np.linspace(0.022, 0.016, 9), np.linspace(0.010, 0.0075, 9), shape="blade", n_seg=16)
        add_swept_tube(carbon, f_pts[8:], np.linspace(0.016, 0.0135, 6), np.linspace(0.0075, 0.0065, 6), shape="blade", n_seg=16)

    # Wide-clearance dropped endurance seatstays (y=0.642, arched clear of 40mm rear tyre) & dropped chainstays!
    ss_j = seat_pt(0.642)
    for side in (-1.0, 1.0):
        ss_pts = sample_bezier(
            ss_j + np.array([-0.008, 0.0, side * 0.013]),
            np.array([0.130, 0.548, Z_MID + side * 0.054]),
            REAR_AXLE + np.array([0.004, 0.005, side * 0.058]), 12
        )
        add_swept_tube(main, ss_pts, np.linspace(0.009, 0.007, 12), np.linspace(0.0075, 0.006, 12), shape="squoval", n_seg=14)
        cs_pts = sample_bezier(
            BB + np.array([-0.007, -0.005, side * 0.030]),
            np.array([0.205, 0.282, Z_MID + side * 0.058]),
            REAR_AXLE + np.array([0.004, -0.004, side * 0.058]), 12
        )
        add_swept_tube(carbon, cs_pts, np.linspace(0.016, 0.0095, 12), np.linspace(0.010, 0.0065, 12), shape="squoval", n_seg=14)

    add_ttf_wordmark(logo, "S-WORKS", dt_pts, dt_rz, height=0.024, length=0.30, t0=0.16, t1=0.82,
                     proud=0.0013, font_path=FONT_BOLD, letter_spacing=6)

    return [
        ("Roubaix", [0.020, 0.075, 0.210, 1.0], 0.85, 0.0, main.finalize()),
        ("RoubaixCarbon", [0.014, 0.016, 0.022, 1.0], 0.85, 0.0, carbon.finalize()),
        ("RoubaixLogo", [0.95, 0.96, 0.98, 1.0], 0.85, 0.0, logo.finalize()),
    ]


# --------------------------------------------------------------------------- GLB Injector
def inject_frame_into_glb(donor_path, out_path, parts):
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
    kept_prims = [pr for pr in bike_mesh["primitives"] if j["materials"][pr["material"]]["name"] not in DONOR_FRAME_MATS]

    new_prims = []
    for (mat_name, rgba, rough, metal, (V, N, F)) in parts:
        if len(V) == 0:
            continue
        mat_idx = len(j["materials"])
        j["materials"].append({
            "name": mat_name, "doubleSided": True,
            "pbrMetallicRoughness": {"baseColorFactor": rgba, "roughnessFactor": rough, "metallicFactor": metal},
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
        j["accessors"].append({"bufferView": bv_p, "componentType": 5126, "count": n_v, "type": "VEC3",
                               "min": V.min(0).astype(float).tolist(), "max": V.max(0).astype(float).tolist()})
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
            "indices": acc_i, "material": mat_idx, "mode": 4,
        })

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
        f.write(struct.pack("<II", len(jb), 0x4E4F534A)); f.write(jb)
        f.write(struct.pack("<II", len(bin_buf), 0x004E4942)); f.write(bin_buf)
    print(f"Wrote {os.path.basename(out_path)} ({total_len / 1e6:.2f} MB, {sum(len(p[4][0]) for p in parts)} verts)")


def render_all_sheet(out_png):
    models = [
        ("CANYON AEROAD CFR",      "Canyon_Aeroad_Male.glb"),
        ("CANYON ULTIMATE CFR",    "Canyon_Ultimate_Male.glb"),
        ("CANYON ENDURACE",        "Canyon_Male.glb"),
        ("RIBBLE ULTRA SL R",      "Ribble_Ultra_SLR_Male.glb"),
        ("RIBBLE ULTRA-ROAD",      "Ribble_Ultra_Road_Male.glb"),
        ("SPECIALIZED TARMAC SL9", "Specialized_Tarmac_SL9_Male.glb"),
        ("SPECIALIZED AETHOS 2",   "Specialized_Aethos_2_Male.glb"),
        ("SPECIALIZED ROUBAIX",    "Specialized_Roubaix_Male.glb"),
    ]
    W, H = 640, 440
    cols, rows = 4, 2
    sheet = Image.new("RGB", (W * cols, H * rows), (20, 24, 32))
    for idx_m, (title, fn) in enumerate(models):
        path = os.path.join(V14, fn)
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
        bike = [m for m in j["meshes"] if m["name"] == "Bike"][0]
        for pr in bike["primitives"]:
            mat = j["materials"][pr["material"]]
            col_f = mat.get("pbrMetallicRoughness", {}).get("baseColorFactor", [0.8, 0.8, 0.8, 1.0])
            rgb = tuple(int(min(255, max(0, (c ** (1.0 / 2.2)) * 255))) for c in col_f[:3])
            if mat["name"] in ("Tyre", "Ink"):
                rgb = (44, 50, 62)
            pos = acc(pr["attributes"]["POSITION"])
            tris = acc(pr["indices"]).reshape(-1, 3)
            for t in tris:
                dr.polygon([px(pos[i, 0], pos[i, 1]) for i in t], fill=rgb)
        dr.text((16, 12), title, fill=(245, 248, 255))
        sheet.paste(panel, ((idx_m % cols) * W, (idx_m // cols) * H))
    sheet.save(out_png)
    print(f"Saved lineup sheet -> {out_png}")


def main():
    builders = [
        ("Canyon_Aeroad",          build_canyon_aeroad()),
        ("Canyon_Ultimate",        build_canyon_ultimate()),
        ("Ribble_Ultra_SLR",       build_ribble_ultra_slr()),
        ("Ribble_Ultra_Road",      build_ribble_ultra_road()),
        ("Specialized_Tarmac_SL9", build_tarmac_sl9()),
        ("Specialized_Aethos_2",   build_aethos_2()),
        ("Specialized_Roubaix",    build_roubaix()),
    ]
    for prefix, parts in builders:
        for sex in ("Male", "Female"):
            donor = os.path.join(V14, f"Canyon_{sex}.glb")
            inject_frame_into_glb(donor, os.path.join(V14, f"{prefix}_{sex}.glb"), parts)
    out_sheet = r"C:\Users\cwest\.gemini\antigravity\brain\3418e992-6e6e-41ac-b066-91201c3d1f6d\pro_bikes_v2_lineup.png"
    render_all_sheet(out_sheet)


if __name__ == "__main__":
    main()
