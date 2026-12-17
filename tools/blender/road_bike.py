"""Veloscape realistic road bike (owner, 17 Nov 2026: "i want a more realistic bicycle and rider model").

Run (Blender's own Python, no window):
    tools\\blender\\blender.exe --background --factory-startup --python tools\\blender\\road_bike.py -- --out assets\\models\\bike

Writes <out>/rb_road/rb_road.glb (one mesh, geometry + UVs only) and <out>/rb_road/fit.json (the fit
card game/scripts/custom_rider.gd reads). The textures come from tools/make_bike_textures.py
(rb_road.png colour atlas, rb_road_orm.png roughness / metallic, tools/blender/bike_layout.json), run
that first.

Everything is written in the game's "bike axes", metres: X = the rider's right, Y up, Z towards the
rear (front at -Z); the ground is y = 0. A 54 cm road bike: wheelbase 0.98, bottom bracket 7 cm below
the hubs (the game's reference frame, so it is drawn at scale 1), 73 deg head angle, 73.5 deg seat
angle, 700 x 28 tyres on 45 mm carbon rims, disc brakes, 50 / 34 chainset, 11-speed cassette.

How the game cuts the model up (keep these when changing the geometry):
  * wheels = triangles wholly inside a wheel's tests (card wheel_front / wheel_rear): the tyre / rim
    ring, the spoke disc (|x| <= 0.036 inside the tyre radius) and the hub core (rotor, cassette).
    Frame parts that pass through those volumes (stays, chain runs) are therefore LONG single pieces
    with one end outside, never subdivided there.
  * chainset = triangles wholly inside one of the card's "chainset" slabs about the bottom bracket
    (rings + spider; the right arm, pointing UP; the left arm, pointing DOWN): it turns with the cranks.
  * saddle / seatpost by the card's saddle box and post cylinder; everything else is the frame.
"""
import json
import math
import os
import sys

import bpy
import bmesh

HERE = os.path.dirname(os.path.abspath(__file__))

# ------------------------------------------------------------------------------------ geometry
HUB_Y = 0.335
HUB_F = (0.0, HUB_Y, -0.580)
HUB_R = (0.0, HUB_Y, 0.400)
BB = (0.0, 0.265, 0.0)
STEER = (0.0, 0.956, 0.292)                     # steering axis, up
HEAD_TOP = (0.0, 0.820, -0.385)
HEAD_BOT = (0.0, 0.686, -0.426)
SEAT_DIR = (0.0, 0.959, 0.284)                  # seat tube / post axis, up
SEAT_TOP = (0.0, 0.7445, 0.142)
POST_TOP_Y = 0.893
SADDLE_BOX_Y = 0.899
STEM_S = (0.0, 0.841, -0.3786)
CLAMP = (0.0, 0.860, -0.4767)                   # handlebar clamp centre
TYRE_C, TYRE_R = 0.322, 0.0135
WHEEL_R = TYRE_C + TYRE_R
CHAIN_X = 0.0458
RING_R = 0.101                                   # 50T pitch radius
CHAIN_RING_R = 0.108                             # the chain's centre line round the big ring
COG_I = 5                                        # the cog the chain sits on
CRANK = 0.172
# The brake hood's centre line: (metres ahead of the bar clamp, metres BELOW its centre) and, per
# point, (half width, half height). Top of the hood: 16 mm above the clamp at the bar, 24 mm where
# the palm lies, 46 mm at the tip of the horn.
HOOD = [(0.060, 0.004), (0.085, 0.001), (0.110, -0.002), (0.132, -0.007), (0.148, -0.016), (0.158, -0.029),
        (0.164, -0.039)]
HOOD_SIZES = [(0.0170, 0.0200), (0.0172, 0.0215), (0.0165, 0.0225), (0.0150, 0.0215), (0.0135, 0.0200),
              (0.0110, 0.0150), (0.0070, 0.0075)]
HOOD_GRIP = (0.100, 0.024)                       # where the palm lies: ahead of the clamp, above its centre


def cog_x(i):
    return 0.0278 + 0.0036 * i


def cog_r(i):
    return 0.0566 - 0.00344 * i


def add(a, b):
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def mul(a, k):
    return (a[0] * k, a[1] * k, a[2] * k)


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def length(a):
    return math.sqrt(dot(a, a))


def norm(a):
    n = length(a)
    return (a[0] / n, a[1] / n, a[2] / n) if n > 1e-12 else (0.0, 1.0, 0.0)


def lerp(a, b, t):
    return a + (b - a) * t


def lerp3(a, b, t):
    return (lerp(a[0], b[0], t), lerp(a[1], b[1], t), lerp(a[2], b[2], t))


class Bike:
    def __init__(self, layout):
        self.bm = bmesh.new()
        self.uv = self.bm.loops.layers.uv.new("UVMap")
        # a second UV layer says what every face is (fit card "parts_uv2"; game custom_rider.gd): 0 frame,
        # 1 front wheel, 2 rear wheel, 3 saddle, 4 seatpost, 5 fixed and not frame paint, 6 chainset,
        # 7 bar and stem. Nothing has to be guessed from where a triangle lies any more.
        self.uv2 = self.bm.loops.layers.uv.new("UV2")
        self.part = 0
        self.layout = layout
        self.tris = 0

    # ------------------------------------------------------------------ texture coordinates
    def cell(self, name):
        r = self.layout[name]
        return ((r[0] + r[2]) * 0.5, 1.0 - (r[1] + r[3]) * 0.5)

    def strip(self, name, a, b):
        """a along the strip (0..1), b across it (0..1, from its top edge)."""
        r = self.layout[name]
        m = 0.06 * (r[3] - r[1])      # keep off the strip's top / bottom edges
        return (r[0] + (r[2] - r[0]) * a, 1.0 - (r[1] + m + (r[3] - r[1] - 2 * m) * min(max(b, 0.0), 1.0)))

    # ------------------------------------------------------------------ faces
    def v(self, p):
        return (self.bm.verts.new((p[2], p[0], p[1])), p)

    def face(self, vs, uvs, ref, smooth=True):
        """A face from (vert, position) pairs, wound so that it faces away from the point `ref`."""
        ps = [q[1] for q in vs]
        c = (sum(p[0] for p in ps) / len(ps), sum(p[1] for p in ps) / len(ps), sum(p[2] for p in ps) / len(ps))
        n = (0.0, 0.0, 0.0)
        for i in range(len(ps)):
            n = add(n, cross(sub(ps[i], c), sub(ps[(i + 1) % len(ps)], c)))
        if length(n) < 1e-14:
            return
        order = list(range(len(vs)))
        if dot(n, sub(c, ref)) < 0.0:
            order.reverse()
        try:
            f = self.bm.faces.new([vs[i][0] for i in order])
        except ValueError:
            return
        f.smooth = smooth
        for loop, i in zip(f.loops, order):
            loop[self.uv].uv = uvs[i] if isinstance(uvs, list) else uvs
            loop[self.uv2].uv = (float(self.part), 0.0)
        self.tris += len(vs) - 2

    # ------------------------------------------------------------------ primitives
    def tube(self, pts, sizes, mat=None, segs=12, side=(1.0, 0.0, 0.0), caps=(True, True), strip=None,
             u_range=(0.0, 1.0), cap_mat=None, smooth=True):
        """Sweep an oval along pts. sizes[i] = (a, b): half-size along `side` (made square to the path)
        and along the other axis (the one nearer 'up'). side=None: round tubes on any path (parallel
        transport). strip = a layout strip: u along the path, v round it from the 'up' side, going
        down the +side face first."""
        n = len(pts)
        rings = []
        e2_prev = None
        lens = [0.0]
        for i in range(1, n):
            lens.append(lens[-1] + length(sub(pts[i], pts[i - 1])))
        total = max(lens[-1], 1e-9)
        for i in range(n):
            t = norm(sub(pts[min(i + 1, n - 1)], pts[max(i - 1, 0)]))
            if side is not None:
                e2 = sub(side, mul(t, dot(side, t)))
            elif e2_prev is not None:
                e2 = sub(e2_prev, mul(t, dot(e2_prev, t)))
            else:
                e2 = cross(t, (0.0, 1.0, 0.0))
                if length(e2) < 0.2:
                    e2 = cross(t, (1.0, 0.0, 0.0))
            e2 = norm(e2)
            e2_prev = e2
            e1 = norm(cross(e2, t))
            if side is not None and e1[1] < -1e-6:
                e1 = mul(e1, -1.0)
            a, b = sizes[i]
            ring = []
            for k in range(segs):
                th = 2.0 * math.pi * k / segs
                ring.append(self.v(add(pts[i], add(mul(e1, b * math.cos(th)), mul(e2, a * math.sin(th))))))
            rings.append(ring)
        for i in range(n - 1):
            for k in range(segs):
                k1 = (k + 1) % segs
                vs = [rings[i][k], rings[i][k1], rings[i + 1][k1], rings[i + 1][k]]
                if strip:
                    ua = lerp(u_range[0], u_range[1], lens[i] / total)
                    ub = lerp(u_range[0], u_range[1], lens[i + 1] / total)
                    va, vb = k / segs, (k + 1) / segs
                    uvs = [self.strip(strip, ua, va), self.strip(strip, ua, vb), self.strip(strip, ub, vb), self.strip(strip, ub, va)]
                else:
                    uvs = self.cell(mat)
                self.face(vs, uvs, lerp3(pts[i], pts[i + 1], 0.5), smooth)
        cm = self.cell(cap_mat or mat or "carbon")
        for end, on in ((0, caps[0]), (n - 1, caps[1])):
            if not on:
                continue
            ring = [self.v(q[1]) for q in rings[end]]
            inner = pts[1] if end == 0 else pts[n - 2]
            self.face(ring, cm, inner, False)

    def revolve(self, centre, profile, mat=None, segs=32, strip=None, vs_=None, smooth=True, arc=None, closed=True,
                u_flip=False):
        """Revolve profile [(r, x)] about the X axis through centre (y, z). arc = (a0, a1) for part of
        a turn. strip: u round the turn, v from vs_ (one per profile point) or evenly along the profile."""
        cy, cz = centre
        a0, a1 = arc if arc else (0.0, 2.0 * math.pi)
        full = arc is None
        cols = segs if full else segs + 1
        npf = len(profile)
        rc = sum(p[0] for p in profile) / npf
        xc = sum(p[1] for p in profile) / npf
        grid = []
        for k in range(cols):
            ang = a0 + (a1 - a0) * k / segs
            grid.append([self.v((x, cy + r * math.cos(ang), cz + r * math.sin(ang))) for r, x in profile])
        nj = npf if closed else npf - 1
        for k in range(segs):
            k1 = (k + 1) % cols if full else k + 1
            am = a0 + (a1 - a0) * (k + 0.5) / segs
            ref = (xc, cy + rc * math.cos(am), cz + rc * math.sin(am))
            for j in range(nj):
                j1 = (j + 1) % npf
                vs = [grid[k][j], grid[k][j1], grid[k1][j1], grid[k1][j]]
                if strip:
                    va = vs_[j] if vs_ else j / (npf - 1)
                    vb = vs_[j1] if vs_ else j1 / (npf - 1)
                    ua, ub = k / segs, (k + 1) / segs
                    if u_flip:
                        ua, ub = 1.0 - ua, 1.0 - ub
                    uvs = [self.strip(strip, ua, va), self.strip(strip, ua, vb), self.strip(strip, ub, vb), self.strip(strip, ub, va)]
                else:
                    uvs = self.cell(mat)
                self.face(vs, uvs, ref, smooth)

    def disc(self, centre, x0, x1, r_out, mat, r_in=0.0, segs=24, smooth=False):
        prof = [(r_out, x0), (r_out, x1)] + ([(r_in, x1), (r_in, x0)] if r_in > 0.0 else [(0.0005, x1), (0.0005, x0)])
        self.revolve(centre, prof, mat, segs, smooth=smooth)

    def box(self, c, ax, ay, az, mat, open_z=False):
        """Box from its centre and three half-extent vectors; open_z leaves both +-az ends open."""
        uv = self.cell(mat)
        faces = [(ax, ay, az), (ay, az, ax)] + ([] if open_z else [(az, ax, ay)])
        for n, u, w in faces:
            for sg in (1.0, -1.0):
                q = add(c, mul(n, sg))
                vs = [self.v(add(q, add(mul(u, su), mul(w, sw)))) for su, sw in ((1, 1), (-1, 1), (-1, -1), (1, -1))]
                self.face(vs, uv, c, False)

    def beam(self, p1, p2, hx, hh, mat, open_ends=False):
        """A bar from p1 to p2 in a plane of constant x: half-width hx across, hh in the plane."""
        d = sub(p2, p1)
        ln = length(d)
        t = norm(d)
        up = norm(cross((1.0, 0.0, 0.0), t))
        self.box(lerp3(p1, p2, 0.5), (hx, 0.0, 0.0), mul(up, hh), mul(t, ln * 0.5), mat, open_z=open_ends)

    def gear(self, centre, x0, x1, r_in, r_root, r_tip, teeth, mat):
        cy, cz = centre
        n = teeth * 2
        uv = self.cell(mat)
        xm = (x0 + x1) * 0.5
        outer, inner = [], []
        for k in range(n):
            a = 2.0 * math.pi * k / n
            r = r_tip if k % 2 == 0 else r_root
            outer.append([(x, cy + r * math.cos(a), cz + r * math.sin(a)) for x in (x0, x1)])
            inner.append([(x, cy + r_in * math.cos(a), cz + r_in * math.sin(a)) for x in (x0, x1)])
        for k in range(n):
            k1 = (k + 1) % n
            a = 2.0 * math.pi * (k + 0.5) / n
            rm = (r_in + r_root) * 0.5
            ref = (xm, cy + rm * math.cos(a), cz + rm * math.sin(a))
            quads = [[outer[k][0], outer[k][1], outer[k1][1], outer[k1][0]],
                     [inner[k][0], inner[k][1], inner[k1][1], inner[k1][0]],
                     [outer[k][0], outer[k1][0], inner[k1][0], inner[k][0]],
                     [outer[k][1], outer[k1][1], inner[k1][1], inner[k][1]]]
            for q in quads:
                self.face([self.v(p) for p in q], uv, ref, False)


# ------------------------------------------------------------------------------------ the bike
def yz(p):
    return (p[1], p[2])


def tangent(c1, r1, c2, r2, upper):
    """Tangent points of the belt line on the same side of two circles in the y / z plane
    ((y, z) centres); upper = the side with more y."""
    u = (c2[0] - c1[0], c2[1] - c1[1])
    L = math.hypot(*u)
    u = (u[0] / L, u[1] / L)
    n = (-u[1], u[0])
    if (n[0] > 0) != upper:
        n = (-n[0], -n[1])
    s = (r1 - r2) / L
    c = math.sqrt(max(0.0, 1.0 - s * s))
    w = (n[0] * c + u[0] * s, n[1] * c + u[1] * s)
    return (c1[0] + r1 * w[0], c1[1] + r1 * w[1]), (c2[0] + r2 * w[0], c2[1] + r2 * w[1])


def wheel(k, hub, rear):
    c = yz(hub)
    segs = 56
    # tyre: the exposed arc of its section, bead - tread - bead
    amax = math.radians(128.0)
    prof, vs = [], []
    for j in range(11):
        a = -amax + 2.0 * amax * j / 10
        prof.append((TYRE_C + TYRE_R * math.cos(a), TYRE_R * math.sin(a)))
        vs.append(j / 10)
    k.revolve(c, prof, strip="tyre", segs=segs, vs_=vs, closed=False)
    # 45 mm carbon rim: brake-track edge down to the nose, both sides on the same strip
    half = [(0.3135, 0.0132, 0.0), (0.3080, 0.0136, 0.10), (0.2950, 0.0118, 0.38), (0.2800, 0.0082, 0.70),
            (0.2690, 0.0040, 0.93), (0.2655, 0.0, 1.0)]
    half = [(0.3135 - (0.3135 - r) * RIM_K, x, v) for r, x, v in half]      # --deep: a 50 mm rim
    # (each side on its own, the strip run the other way round on one, so the wordmark reads from both)
    rim_strip = "rim50" if (RIM_K > 1.01 and "rim50" in k.layout) else "rim"
    for sgn, flip in ((1.0, True), (-1.0, False)):
        k.revolve(c, [(r, sgn * x) for r, x, _ in half], strip=rim_strip, segs=segs, vs_=[v for _, _, v in half],
                  closed=False, u_flip=flip)
    # hub: shell, flanges, end caps
    fl = (-0.033, 0.019) if rear else (-0.030, 0.030)
    cap = 0.063 if rear else 0.046
    k.tube([(fl[0], hub[1], hub[2]), (fl[1], hub[1], hub[2])], [(0.0125, 0.0125)] * 2, "dark_alloy", segs=14,
           side=(0.0, 1.0, 0.0), caps=(False, False))
    for fx in fl:
        k.disc(c, fx - 0.0015, fx + 0.0015, 0.0225, "dark_alloy", segs=20)
    k.tube([(-cap, hub[1], hub[2]), (cap, hub[1], hub[2])], [(0.0085, 0.0085)] * 2, "matte", segs=10,
           side=(0.0, 1.0, 0.0))
    # spokes: 24, alternating flanges, crossing
    n = 24
    for i in range(n):
        fx = fl[i % 2]
        a_rim = 2.0 * math.pi * (i + 0.5) / n
        a_hub = a_rim + (0.95 if (i // 2) % 2 == 0 else -0.95)
        p0 = (fx, hub[1] + 0.0205 * math.cos(a_hub), hub[2] + 0.0205 * math.sin(a_hub))
        rn = 0.3135 - (0.3135 - 0.2665) * RIM_K
        p1 = (0.0, hub[1] + rn * math.cos(a_rim), hub[2] + rn * math.sin(a_rim))
        k.tube([p0, p1], [(0.0012, 0.0012)] * 2, "steel", segs=4, side=None, caps=(False, False))
    # disc rotor on the left, in the style of SRAM's two-piece rotors (owner, 20 Nov 2026): a steel brake
    # track with groups of slanted slots, riveted to a black six-arm carrier
    rr = 0.070 if rear else 0.078
    rx = -0.052 if rear else -0.040
    k.disc(c, rx - 0.0009, rx + 0.0009, rr, "steel", r_in=rr - 0.021, segs=40)
    k.disc(c, rx - 0.0016, rx + 0.0016, 0.026, "matte", r_in=0.012, segs=18)
    for i in range(6):
        a = 2.0 * math.pi * i / 6 + 0.3
        p0 = (rx, hub[1] + 0.022 * math.cos(a), hub[2] + 0.022 * math.sin(a))
        p1 = (rx, hub[1] + (rr - 0.018) * math.cos(a + 0.30), hub[2] + (rr - 0.018) * math.sin(a + 0.30))
        k.beam(p0, p1, 0.0011, 0.0055, "matte")
        for sx in (-1.0, 1.0):                                    # the rivet at the end of each arm
            k.disc((p1[1], p1[2]), rx + sx * 0.0011 - 0.0003, rx + sx * 0.0011 + 0.0003, 0.0030, "alloy", segs=8)
    for i in range(12):                                           # 12 groups of two slanted slots
        a = 2.0 * math.pi * (i + 0.5) / 12 + 0.3
        for j, (r0, r1) in enumerate(((rr - 0.0175, rr - 0.0105), (rr - 0.0095, rr - 0.0030))):
            a0 = a + 0.045 * j - 0.02
            a1 = a0 + 0.10
            for sx in (-1.0, 1.0):
                x = rx + sx * 0.00105
                k.beam((x, hub[1] + r0 * math.cos(a0), hub[2] + r0 * math.sin(a0)),
                       (x, hub[1] + r1 * math.cos(a1), hub[2] + r1 * math.sin(a1)), 0.00015, 0.0013, "saddle")
    if rear:
        # cassette, and the chain round the cog it sits on (part of the wheel: it must be a full ring)
        for i in range(11):
            k.disc(c, cog_x(i) - 0.0009, cog_x(i) + 0.0009, cog_r(i), "alloy", r_in=0.017, segs=22)
        k.tube([(0.024, hub[1], hub[2]), (0.066, hub[1], hub[2])], [(0.0175, 0.0175)] * 2, "dark_alloy", segs=14,
               side=(0.0, 1.0, 0.0))
        rc = cog_r(COG_I)
        k.revolve(c, [(rc - 0.001, CHAIN_X - 0.003), (rc + 0.006, CHAIN_X - 0.003), (rc + 0.006, CHAIN_X + 0.003),
                      (rc - 0.001, CHAIN_X + 0.003)], "chain", segs=24, smooth=False)


def frame(k):
    P = "paint"
    dt_top = add(HEAD_BOT, mul(STEER, 0.04))
    k.tube([HEAD_BOT, HEAD_TOP], [(0.0265, 0.0285), (0.0225, 0.0235)], P, segs=16, caps=(True, True))
    k.tube([dt_top, lerp3(dt_top, BB, 0.5), BB], [(0.020, 0.024), (0.024, 0.028), (0.026, 0.030)], strip="downtube",
           segs=16, caps=(False, False))
    tt0 = (0.0, 0.7865, -0.395)
    tt1 = (0.0, 0.735, 0.139)
    k.tube([tt0, lerp3(tt0, tt1, 0.5), tt1], [(0.020, 0.021), (0.019, 0.016), (0.017, 0.014)], P, segs=14, caps=(False, False))
    k.tube([BB, lerp3(BB, SEAT_TOP, 0.5), SEAT_TOP], [(0.019, 0.024), (0.017, 0.021), (0.0165, 0.019)], P, segs=14,
           caps=(False, True))
    # bottom bracket shell and the (static) spindle
    k.tube([(-0.038, BB[1], BB[2]), (0.038, BB[1], BB[2])], [(0.024, 0.024)] * 2, P, segs=16, side=(0.0, 1.0, 0.0))
    k.tube([(-0.062, BB[1], BB[2]), (0.062, BB[1], BB[2])], [(0.012, 0.012)] * 2, "dark_alloy", segs=12, side=(0.0, 1.0, 0.0))
    # seat collar
    k.tube([add(SEAT_TOP, mul(SEAT_DIR, -0.014)), add(SEAT_TOP, mul(SEAT_DIR, 0.003))], [(0.0195, 0.022)] * 2, "matte", segs=14)
    for s in (1.0, -1.0):
        # chainstays (inside the chainring), seat stays: long single pieces through the wheel's volume
        k.tube([(s * 0.026, BB[1], 0.012), (s * 0.030, 0.276, 0.110), (s * 0.070, HUB_Y, HUB_R[2])],
               [(0.009, 0.014), (0.009, 0.013), (0.0045, 0.009)], P, segs=10, caps=(False, True))
        k.tube([(s * 0.018, 0.630, 0.118), (s * 0.070, HUB_Y + 0.006, HUB_R[2] - 0.004)], [(0.0065, 0.009), (0.0045, 0.007)],
               P, segs=10, caps=(False, True))
        k.box((s * 0.070, HUB_Y, HUB_R[2]), (0.0038, 0, 0), (0, 0.013, 0), (0, 0, 0.012), "matte")
        # fork
        k.tube([(s * 0.047, 0.672, -0.431), (s * 0.050, 0.500, -0.507), (s * 0.054, HUB_Y, HUB_F[2])],
               [(0.0098, 0.022), (0.008, 0.017), (0.0048, 0.010)], P, segs=12, caps=(False, True))
        k.box((s * 0.054, HUB_Y, HUB_F[2]), (0.0038, 0, 0), (0, 0.012, 0), (0, 0, 0.010), "matte")
    # seat stay bridge into the seat tube, fork crown, steerer base
    k.tube([(-0.019, 0.630, 0.118), (0.019, 0.630, 0.118)], [(0.008, 0.010)] * 2, P, segs=10, side=(0.0, 1.0, 0.0))
    k.tube([(-0.056, 0.672, -0.431), (-0.030, 0.676, -0.430), (0.030, 0.676, -0.430), (0.056, 0.672, -0.431)],
           [(0.012, 0.019), (0.015, 0.024), (0.015, 0.024), (0.012, 0.019)], P, segs=12, side=(0.0, 1.0, 0.0))
    k.tube([(0.0, 0.670, -0.4310), HEAD_BOT], [(0.0255, 0.0265), (0.0265, 0.0285)], P, segs=16, caps=(False, False))


def cockpit(k):
    # spacers, top cap, stem
    k.tube([HEAD_TOP, add(HEAD_TOP, mul(STEER, 0.012))], [(0.0185, 0.0185)] * 2, "matte", segs=16)
    k.tube([add(HEAD_TOP, mul(STEER, 0.005)), add(HEAD_TOP, mul(STEER, 0.040))], [(0.021, 0.021)] * 2, "matte", segs=16)
    k.tube([add(HEAD_TOP, mul(STEER, 0.040)), add(HEAD_TOP, mul(STEER, 0.044))], [(0.016, 0.016), (0.014, 0.014)], "carbon", segs=16)
    k.tube([STEM_S, lerp3(STEM_S, CLAMP, 0.5), CLAMP], [(0.018, 0.017), (0.0165, 0.0145), (0.021, 0.019)], "matte", segs=14)
    k.box(add(CLAMP, (0.0, 0.0, -0.016)), (0.021, 0, 0), (0, 0.019, 0), (0, 0, 0.004), "matte")
    cy, cz = CLAMP[1], CLAMP[2]
    # the bar: centre bulge, then per side the taped tops, the bend and the drop
    k.tube([(-0.05, cy, cz), (-0.022, cy, cz), (0.022, cy, cz), (0.05, cy, cz)],
           [(0.012, 0.012), (0.0159, 0.0159), (0.0159, 0.0159), (0.012, 0.012)], "carbon", segs=12, side=None, caps=(False, False))
    hook = [(0.082, 0.010), (0.086, 0.032), (0.080, 0.060), (0.064, 0.088), (0.040, 0.110), (0.010, 0.122),
            (-0.030, 0.125), (-0.065, 0.125)]
    for s in (1.0, -1.0):
        pts = [(s * 0.05, cy, cz), (s * 0.13, cy, cz), (s * 0.150, cy, cz - 0.004), (s * 0.168, cy, cz - 0.014),
               (s * 0.184, cy, cz - 0.030), (s * 0.195, cy, cz - 0.050), (s * 0.200, cy - 0.001, cz - 0.070)]
        for f, d in hook:
            pts.append((s * (0.200 + 0.006 * d / 0.125), cy - d, cz - f))
        k.tube(pts, [(0.0128, 0.0128)] * len(pts), strip="tape", segs=10, side=None, caps=(False, True), cap_mat="pad")
        # brake / shift lever: a rubber hood on the front of the hook - a long body, nearly level on
        # top, rising into a horn at the front as on a hydraulic disc lever, big enough for a hand to
        # lie along and wrap (the first one stopped 3.5 cm ahead of the bar: a stub) - and the lever
        # blade hanging from its front, 6-7 cm ahead of the hook
        x = s * 0.2015
        hood = HOOD
        k.tube([(x, cy - d, cz - f) for f, d in hood], HOOD_SIZES, "rubber", segs=14)
        blade = [(0.160, -0.004), (0.167, 0.030), (0.169, 0.068), (0.164, 0.104), (0.157, 0.122)]
        k.tube([(x + s * 0.001, cy - d, cz - f) for f, d in blade],
               [(0.0075, 0.0060), (0.0068, 0.0048), (0.0062, 0.0042), (0.0056, 0.0036), (0.0048, 0.0030)], "carbon", segs=8)


def seat(k):
    post_len = (POST_TOP_Y - SEAT_TOP[1]) / SEAT_DIR[1]
    post_top = add(SEAT_TOP, mul(SEAT_DIR, post_len))
    k.part = 4
    k.tube([add(SEAT_TOP, mul(SEAT_DIR, -0.004)), post_top], [(0.0136, 0.0136)] * 2, "carbon", segs=14)
    k.part = 3
    k.box((0.0, 0.905, post_top[2] + 0.004), (0.017, 0, 0), (0, 0.006, 0), (0, 0, 0.020), "matte")
    for s in (1.0, -1.0):
        k.tube([(s * 0.012, 0.936, 0.100), (s * 0.021, 0.916, 0.130), (s * 0.021, 0.916, 0.290), (s * 0.030, 0.940, 0.325)],
               [(0.0035, 0.0035)] * 4, "rail", segs=6, side=None)
    # the shell: lofted cross-sections, nose to tail
    st = [(0.070, 0.011, 0.950, 0.012), (0.085, 0.019, 0.954, 0.019), (0.130, 0.024, 0.955, 0.022),
          (0.190, 0.034, 0.955, 0.024), (0.240, 0.052, 0.956, 0.026), (0.285, 0.066, 0.958, 0.026),
          (0.320, 0.068, 0.962, 0.023), (0.340, 0.058, 0.966, 0.015)]
    z0, z1 = st[0][0], st[-1][0]
    m = 9
    rings = []
    for z, hw, top, th in st:
        ring = []
        for j in range(m):
            a = -math.pi / 2 + math.pi * j / (m - 1)
            ring.append(k.v((hw * math.sin(a), top - th + th * abs(math.cos(a)) ** 0.6, z)))
        rings.append(ring)
    hwmax = 0.068
    for i in range(len(st) - 1):
        ref = (0.0, (st[i][2] + st[i + 1][2]) * 0.5 - 0.02, (st[i][0] + st[i + 1][0]) * 0.5)
        for j in range(m - 1):
            vs = [rings[i][j], rings[i][j + 1], rings[i + 1][j + 1], rings[i + 1][j]]
            uvs = [k.strip("seat", (q[1][2] - z0) / (z1 - z0), 0.5 + 0.5 * q[1][0] / hwmax) for q in vs]
            k.face(vs, uvs, ref)
        under = [k.v(rings[i][0][1]), k.v(rings[i][m - 1][1]), k.v(rings[i + 1][m - 1][1]), k.v(rings[i + 1][0][1])]
        k.face(under, k.cell("saddle"), add(ref, (0.0, 0.05, 0.0)), False)
    for ring, inward in ((rings[0], st[1]), (rings[-1], st[-2])):
        k.face([k.v(q[1]) for q in ring], k.cell("saddle"), (0.0, inward[2] - 0.01, inward[0]), False)


def chainset(k):
    c = yz(BB)
    # In the style of SRAM's road cranksets (owner, 20 Nov 2026: "make crankset look more like SRAM crank"):
    # a one-piece direct-mount double ring - a broad black big ring with machined silver teeth - on a round
    # power-meter spider with its circle of eight bolts, and broad flat carbon arms with a matt panel.
    # No maker's name or logo. (Rings and spider between x 0.0385 and 0.0495.)
    k.gear(c, 0.0455, 0.0475, 0.0925, 0.0975, 0.1012, 50, "alloy")          # teeth and the machined edge
    k.disc(c, 0.0451, 0.0479, 0.0925, "matte", r_in=0.066, segs=44)         # the big ring's black band
    k.gear(c, 0.0400, 0.0420, 0.060, 0.0725, 0.0760, 37, "dark_alloy")      # inner ring (37)
    k.disc(c, 0.0412, 0.0486, 0.067, "carbon", r_in=0.012, segs=36)         # spider / power-meter body
    k.disc(c, 0.0486, 0.0493, 0.052, "matte", r_in=0.031, segs=36)          # its raised face
    for i in range(8):
        a = math.pi / 8 + math.pi / 4 * i
        k.disc((BB[1] + 0.059 * math.cos(a), BB[2] + 0.059 * math.sin(a)), 0.0486, 0.0495, 0.0034, "alloy", segs=8)
    # arms: right UP, left DOWN (crank angle 0): a boss at the axle, a broad flat blade, a squared pedal eye
    for s in (1.0, -1.0):
        x0, x1 = sorted((s * 0.0555, s * 0.0610))
        k.disc(c, x0, x1, 0.031, "carbon", r_in=0.011, segs=22)
        x0, x1 = sorted((s * 0.0610, s * 0.0622))
        k.disc(c, x0, x1, 0.013, "alloy", r_in=0.006, segs=12)                # the axle bolt
        pts = [(s * 0.0655, BB[1] - s * 0.030, BB[2]), (s * 0.0655, BB[1], BB[2]), (s * 0.0690, BB[1] + s * 0.085, BB[2]),
               (s * 0.0730, BB[1] + s * CRANK, BB[2]), (s * 0.0730, BB[1] + s * (CRANK + 0.018), BB[2])]
        k.tube(pts, [(0.0062, 0.016), (0.0068, 0.0235), (0.0060, 0.0200), (0.0056, 0.0170), (0.0052, 0.0115)], "carbon",
               segs=12, side=(1.0, 0.0, 0.0))
        # the matt panel down the outside of the blade
        xo = s * (0.0690 + 0.0068)
        k.box((xo, BB[1] + s * 0.092, BB[2]), (0.0004, 0, 0), (0, 0.058, 0), (0, 0, 0.0085), "matte")


def drivetrain(k):
    bb, hub = yz(BB), yz(HUB_R)
    rc = cog_r(COG_I) + 0.0025
    pu = (hub[0] - 0.105, hub[1] - 0.047)        # upper pulley
    pl = (hub[0] - 0.190, hub[1] - 0.025)        # lower pulley
    pr = 0.024
    hx, hh = 0.003, 0.004

    def run(a, b):
        k.beam((CHAIN_X, a[0], a[1]), (CHAIN_X, b[0], b[1]), hx, hh, "chain", open_ends=True)

    t1, t2 = tangent(bb, CHAIN_RING_R, hub, rc, True)            # top run
    run(t1, t2)
    b1, b2 = tangent(bb, CHAIN_RING_R, pl, pr, False)            # ring -> lower pulley
    run(b1, b2)
    run((pl[0] + pr * 0.2, pl[1] + pr), (pu[0] - pr * 0.2, pu[1] - pr))     # between the pulleys
    run((pu[0] + pr * 0.3, pu[1] + pr * 0.95), (hub[0] - rc * 0.8, hub[1] - rc * 0.6))   # upper pulley -> cog
    # the chain round the front of the big ring (static: outside the chainset slab's radius)
    a_top = math.atan2(t1[1] - bb[1], t1[0] - bb[0])
    a_bot = math.atan2(b1[1] - bb[1], b1[0] - bb[0])
    if a_bot > 0.0:
        a_bot -= 2.0 * math.pi
    k.revolve(bb, [(CHAIN_RING_R - 0.0035, CHAIN_X - hx), (CHAIN_RING_R + 0.0035, CHAIN_X - hx),
                   (CHAIN_RING_R + 0.0035, CHAIN_X + hx), (CHAIN_RING_R - 0.0035, CHAIN_X + hx)], "chain", segs=26,
              smooth=False, arc=(a_bot, a_top))
    # rear derailleur: pulleys with their chain, cage plates, body, hanger
    for p in (pu, pl):
        k.disc(p, CHAIN_X - 0.002, CHAIN_X + 0.002, 0.0205, "matte", r_in=0.004, segs=14)
        k.revolve(p, [(pr - 0.0035, CHAIN_X - hx), (pr + 0.0035, CHAIN_X - hx), (pr + 0.0035, CHAIN_X + hx),
                      (pr - 0.0035, CHAIN_X + hx)], "chain", segs=14, smooth=False)
    for x in (CHAIN_X - 0.0048, CHAIN_X + 0.0048):
        k.beam((x, pu[0] + 0.006, pu[1]), (x, pl[0] - 0.006, pl[1]), 0.0008, 0.0085, "dark_alloy")
    k.box((0.078, HUB_Y - 0.058, HUB_R[2] - 0.012), (0.011, 0, 0), (0, 0.027, 0), (0, 0, 0.019), "dark_alloy")
    k.box((0.060, HUB_Y - 0.092, HUB_R[2] - 0.036), (0.009, 0, 0), (0, 0.012, 0), (0, 0, 0.014), "dark_alloy")
    k.box((0.0745, HUB_Y - 0.018, HUB_R[2] + 0.004), (0.0035, 0, 0), (0, 0.022, 0), (0, 0, 0.010), "matte")
    # front derailleur over the big ring
    for x in (0.0410, 0.0515):
        k.box((x, BB[1] + 0.1195, BB[2] + 0.012), (0.0008, 0, 0), (0, 0.0125, 0), (0, 0, 0.045), "dark_alloy")
    k.box((0.04625, BB[1] + 0.133, BB[2] + 0.014), (0.0061, 0, 0), (0, 0.002, 0), (0, 0, 0.040), "dark_alloy")
    k.box((0.030, BB[1] + 0.140, BB[2] + 0.046), (0.015, 0, 0), (0, 0.009, 0), (0, 0, 0.012), "dark_alloy")


def caliper(k, hub, rear):
    """A flat-mount brake caliper over the rotor, in the style of SRAM's road calipers: a chunky black
    two-piston body straddling the brake track, two silver piston caps on its outer face, a hose banjo.
    Front: behind the left fork leg; rear: on the chainstay ahead of the hub. (Its place is given from
    the hub, so it goes with whichever wheel position a frame has.)"""
    rr = 0.070 if rear else 0.078
    rx = -0.052 if rear else -0.040
    ang = math.radians(-66.0 if rear else 30.0)        # from straight up, towards the rear (+z)
    rad = rr - 0.011
    rv = (0.0, math.cos(ang), math.sin(ang))           # radial, out from the hub
    tv = (0.0, -math.sin(ang), math.cos(ang))          # along the brake track
    c = (rx, hub[1] + rad * rv[1], hub[2] + rad * rv[2])
    k.box(c, (0.0150, 0, 0), mul(rv, 0.0150), mul(tv, 0.0250), "dark_alloy")
    k.box(add(c, mul(rv, 0.0150)), (0.0105, 0, 0), mul(rv, 0.0040), mul(tv, 0.0190), "matte")     # the bridge on top
    for sg in (-1.0, 1.0):                                                                      # piston caps
        pc = add(c, mul(tv, sg * 0.0115))
        k.disc((pc[1], pc[2]), rx - 0.0172, rx - 0.0150, 0.0082, "alloy", segs=12)
    k.box(add(add(c, mul(tv, 0.0250)), mul(rv, 0.004)), (0.0050, 0, 0), mul(rv, 0.0050), mul(tv, 0.0060), "alloy")   # banjo
    k.box(add(c, mul(rv, -0.0165)), (0.0040, 0, 0), mul(rv, 0.0030), mul(tv, 0.0200), "matte")  # the mount foot


def bottles(k):
    def cage(a, b, depth, bottle):
        d = norm(sub(b, a))                           # up the tube
        n = norm(cross((1.0, 0.0, 0.0), d))
        mid = lerp3(a, b, 0.5)
        if dot(n, sub((0.0, 0.62, -0.10), mid)) < 0.0:   # towards the inside of the main triangle
            n = mul(n, -1.0)
        axis0 = add(mid, mul(n, depth + 0.041))
        lo = add(axis0, mul(d, -0.085))
        for ang in (-70.0, 70.0, 180.0):
            ra = math.radians(ang)
            off = add(mul(n, -0.039 * math.cos(ra)), (0.039 * math.sin(ra), 0.0, 0.0))
            k.tube([add(lo, off), add(add(lo, off), mul(d, 0.125 if ang != 180.0 else 0.15))], [(0.0032, 0.0032)] * 2,
                   "matte", segs=6, side=None)
        k.box(add(lo, mul(n, -0.020)), (0.022, 0, 0), mul(n, 0.022), mul(d, 0.003), "matte")
        if bottle:
            prof = [(0.002, 0.030), (0.008, 0.0365), (0.125, 0.0365), (0.150, 0.029), (0.164, 0.018)]
            k.tube([add(lo, mul(d, s)) for s, _ in prof], [(r, r) for _, r in prof], "bottle", segs=14, side=None,
                   caps=(True, False))
            cap = [(0.163, 0.0215), (0.183, 0.0215), (0.186, 0.012), (0.197, 0.011)]
            k.tube([add(lo, mul(d, s)) for s, _ in cap], [(r, r) for _, r in cap], "bottle_cap", segs=12, side=None)

    dt_top = add(HEAD_BOT, mul(STEER, 0.04))
    cage(lerp3(BB, dt_top, 0.30), lerp3(BB, dt_top, 0.62), 0.028, True)


def fit_card():
    cy, cz = CLAMP[1], CLAMP[2]
    post_len = (POST_TOP_Y - SEAT_TOP[1]) / SEAT_DIR[1]

    def wheel_card(hub, core):
        return {"hub": list(hub), "r": WHEEL_R, "plane_x": 0.0, "ring_d_dx": [0.262, 0.337, 0.016],
                "spokes_dmin_dx": [0.012, 0.036], "core_d_dx": core}

    return {
        "_about": "Fit card of the realistic road bike, written by tools/blender/road_bike.py (bike axes, metres: "
                  "X rider's right, Y up, Z rear). Read by game/scripts/custom_rider.gd.",
        "bike": "rb_road", "pitch_deg_nose_up": 0.0, "ground_y": 0.0,
        "wheel_front": wheel_card(HUB_F, [0.0795, 0.047]),
        "wheel_rear": wheel_card(HUB_R, [0.072, 0.0635]),
        "bb": list(BB), "cranks": [],
        "chainring": {"x_range": [0.0385, 0.0495], "r": 0.102},
        "chainset": [{"x_range": [0.0385, 0.0495], "r": 0.102}, {"x_range": [0.055, 0.100], "r": 0.195},
                     {"x_range": [-0.100, -0.055], "r": 0.195}],
        "saddle": {"sit": [0.0, 0.956, 0.270], "nose_top": [0.0, 0.951, 0.072], "tail_top": [0.0, 0.966, 0.338],
                   "top_y": 0.960, "width": 0.06},
        "seatpost": {"point": list(SEAT_TOP), "dir_up": list(SEAT_DIR), "radius": 0.0136, "exposed": round(post_len, 4),
                     "saddle_box": {"y_min": SADDLE_BOX_Y, "z_min": -0.05, "x_max": 0.085}},
        "grips": {"hood_right": [0.2015, cy + HOOD_GRIP[1], cz - HOOD_GRIP[0]],
                  "hood_left": [-0.2015, cy + HOOD_GRIP[1], cz - HOOD_GRIP[0]],
                  "tops_right": [0.10, cy, cz], "tops_left": [-0.10, cy, cz],
                  "drops_right": [0.2055, cy - 0.112, cz - 0.035], "drops_left": [-0.2055, cy - 0.112, cz - 0.035],
                  "bar_clamp": list(CLAMP)},
        "standover": [0.0, 0.781, -0.128], "head_top": list(HEAD_TOP), "steer_dir_up": list(STEER),
        "albedo": "rb_road.png", "orm": "rb_road_orm.png",
    }


RIM_K = 1.0     # rim depth relative to the standard rim (48 mm from tyre seat to nose)
# The "50 mm carbon" wheels of the Garage (owner, 20 Nov 2026: "50mm rims dont seem to do much now, so make
# deeper but keep name as 50mm"): 72 mm from tyre seat to nose, half as deep again as the standard rim.
DEEP_K = 72.0 / 48.0


def _export(k, path, name="rb_road"):
    """Write the Bike's mesh as a GLB (geometry + UVs, one mesh) and take it out of the scene again."""
    mesh = bpy.data.meshes.new(name)
    k.bm.to_mesh(mesh)
    k.bm.free()
    mesh.materials.append(bpy.data.materials.new(name))
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    kw = dict(filepath=path, export_format="GLB", use_selection=True, export_yup=True, export_texcoords=True,
              export_normals=True, export_materials="EXPORT", export_apply=True)
    try:
        bpy.ops.export_scene.gltf(**kw, export_vertex_color="NONE")
    except TypeError:
        bpy.ops.export_scene.gltf(**kw)
    bpy.data.objects.remove(obj, do_unlink=True)


def main():
    global RIM_K
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    deep = "--deep" in argv
    with open(os.path.join(HERE, "bike_layout.json"), encoding="utf-8") as f:
        layout = json.load(f)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    def build(b, what):
        b.part = {"frame": 0, "cockpit": 7, "wheel_front": 1, "wheel_rear": 2, "chainset": 6}.get(what, 5)
        if what == "frame":
            frame(b)
        elif what == "cockpit":
            cockpit(b)
        elif what == "seat":
            seat(b)                      # (sets 4 for the post, 3 for the saddle itself)
        elif what == "wheel_front":
            wheel(b, HUB_F, False)
        elif what == "wheel_rear":
            wheel(b, HUB_R, True)
        elif what == "chainset":
            chainset(b)
        elif what == "drivetrain":
            drivetrain(b)
        elif what == "caliper_front":
            caliper(b, HUB_F, False)
        elif what == "caliper_rear":
            caliper(b, HUB_R, True)
        elif what == "bottles":
            bottles(b)

    if "--kit" in argv:
        # The parts every other frame is built up with (tools/make_frame_bike.py; owner, 20 Nov 2026: "all
        # wheels and discs and drivetrains to match realistic bike"): each on its own, where it sits on
        # this bike, plus kit.json (where that is, and this bike's fit card).
        kit = argv[argv.index("--kit") + 1]
        os.makedirs(kit, exist_ok=True)
        for name in ("wheel_front", "wheel_rear", "chainset", "drivetrain", "caliper_front", "caliper_rear", "seat"):
            b = Bike(layout)
            build(b, name)
            _export(b, os.path.join(kit, name + ".glb"), name)
        RIM_K = DEEP_K
        for name in ("wheel_front", "wheel_rear"):
            b = Bike(layout)
            build(b, name)
            _export(b, os.path.join(kit, name + "_deep.glb"), name)
        with open(os.path.join(kit, "kit.json"), "w", encoding="utf-8") as f:
            json.dump({"hub_front": list(HUB_F), "hub_rear": list(HUB_R), "bb": list(BB), "seat_top": list(SEAT_TOP),
                       "seat_dir": list(SEAT_DIR), "post_top_y": POST_TOP_Y, "saddle_box_y": SADDLE_BOX_Y,
                       "card": fit_card()}, f, indent=1)
        print("ROAD_BIKE kit done ->", kit)
        return
    if deep:
        RIM_K = DEEP_K
    out = argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "bike_out")
    k = Bike(layout)
    for what in ("frame", "cockpit", "seat", "wheel_front", "wheel_rear", "chainset", "drivetrain", "caliper_front",
                 "caliper_rear", "bottles"):
        build(k, what)
    tris = k.tris
    folder = os.path.join(out, "rb_road")
    os.makedirs(folder, exist_ok=True)
    if deep:
        # only the model: the game swaps it in for rb_road.glb when Garage > Wheels is "50 mm carbon"
        # (same fit card, same atlas; the hubs and tyres are unchanged)
        _export(k, os.path.join(folder, "rb_road_deep.glb"))
        print("ROAD_BIKE deep done: %d triangles -> %s" % (tris, folder))
        return
    _export(k, os.path.join(folder, "rb_road.glb"))
    card = fit_card()
    card["paint_uv"] = [layout["paint"], layout["downtube"]]
    card["parts_uv2"] = True
    card["triangles"] = tris
    with open(os.path.join(folder, "fit.json"), "w", encoding="utf-8") as f:
        json.dump(card, f, indent=1)
    print("ROAD_BIKE done: %d triangles -> %s" % (tris, folder))


main()
