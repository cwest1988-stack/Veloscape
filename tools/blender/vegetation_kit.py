"""Veloscape seasonal vegetation kit: trees, bushes, hedges and dry stone walls built in Blender
(owner, 15 Nov 2026: "remake tree, bushes, hedge models and dry stone wall with hedges, so that we can
have a change in seasons mode").

Run (Blender's own Python, no window):
    tools\\blender\\blender.exe --background --factory-startup --python tools\\blender\\vegetation_kit.py -- --out <folder> [--only name,name]

Writes <out>/<name>/<name>.glb + lod/far.glb (+ veg.json). Copy each folder into assets/models/<slot>/
(the slot is in veg.json). Every model is one mesh, one material, textured from the shared atlas
assets/textures/vegetation_atlas.png (tools/make_vegetation_textures.py); the game's season shader
(game/shaders/season.gdshader) colours it. What each face IS travels in the second UV set:
  UV2.x = kind  0 bark, 1 broadleaf leaves, 2 conifer, 3 stone, 4 hawthorn (hedge), 5 birch leaves,
                6 bramble, 7 holly, 8 birch bark
  UV2.y = a random number per leaf cluster / stone (when it turns, drops its leaves, blossoms ...)
Leaf-cluster cards carry normals pointing out of the crown, so canopies light like solid shapes.
Units are metres; trees and bushes are scaled to height by the game, hedges and walls stretched over
their boundary pieces (x along, y up, z across - Blender y becomes the game's -z).
"""
import json
import math
import os
import random
import sys

import bpy

# atlas regions (u0, v0, u1, v1), v from the top of the image
R_LEAF = (0.0, 0.0, 0.5, 0.5)
R_CONIFER = (0.0, 0.5, 0.5, 0.75)
R_STONE = (0.5, 0.5, 1.0, 0.75)
R_BARK = (0.0, 0.75, 0.25, 1.0)
R_BIRCH = (0.25, 0.75, 0.5, 1.0)
R_HEDGE = (0.5, 0.75, 1.0, 1.0)
BARK, LEAF, CONIFER, STONE, HAWTHORN, BIRCHLEAF, BRAMBLE, HOLLY, BIRCHBARK = range(9)


def add(a, b): return (a[0] + b[0], a[1] + b[1], a[2] + b[2])
def sub(a, b): return (a[0] - b[0], a[1] - b[1], a[2] - b[2])
def mul(a, k): return (a[0] * k, a[1] * k, a[2] * k)
def dot(a, b): return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
def cross(a, b): return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def norm(a):
    n = math.sqrt(dot(a, a))
    return (a[0] / n, a[1] / n, a[2] / n) if n > 1e-9 else (0.0, 0.0, 1.0)


def ruv(region, u, v):
    """Atlas coordinate inside a region (u, v 0..1, v from the region's top) -> Blender UV."""
    u0, v0, u1, v1 = region
    return (u0 + (u1 - u0) * u, 1.0 - (v0 + (v1 - v0) * v))


class Mesh:
    def __init__(self, detail=True, seed=1):
        self.v, self.f, self.uv, self.uv2, self.n = [], [], [], [], []
        self.detail = detail
        self.rng = random.Random(seed)

    def face(self, pts, uvs, kind, rnd, normals):
        base = len(self.v)
        self.v.extend(pts)
        self.f.append(list(range(base, base + len(pts))))
        self.uv.append(uvs)
        self.uv2.append([(float(kind), rnd)] * len(pts))
        self.n.append(normals)

    # -- bark tubes -----------------------------------------------------------------------------
    def tube(self, pts, r0, r1, sides, kind=BARK):
        region = R_BIRCH if kind == BIRCHBARK else R_BARK
        n = len(pts)
        tang = [norm(sub(pts[min(i + 1, n - 1)], pts[max(i - 1, 0)])) for i in range(n)]
        ref = (0.0, 1.0, 0.0) if abs(tang[0][1]) < 0.9 else (1.0, 0.0, 0.0)
        nx = norm(cross(ref, tang[0]))
        rings = []
        L = [0.0]
        for i in range(1, n):
            L.append(L[-1] + math.sqrt(dot(sub(pts[i], pts[i - 1]), sub(pts[i], pts[i - 1]))))
        for i in range(n):
            t = tang[i]
            nx = norm(sub(nx, mul(t, dot(nx, t))))
            ny = cross(t, nx)
            r = r0 + (r1 - r0) * (L[i] / max(L[-1], 1e-6))
            ring = []
            for k in range(sides):
                a = 2 * math.pi * k / sides
                d = add(mul(nx, math.cos(a)), mul(ny, math.sin(a)))
                ring.append((add(pts[i], mul(d, r)), d))
            rings.append(ring)
        rnd = self.rng.random()
        for i in range(n - 1):
            va, vb = (L[i] / 3.0) % 1.0, (L[i + 1] / 3.0) % 1.0
            if vb < va:
                vb = va + (L[i + 1] - L[i]) / 3.0
            vb = min(vb, 1.0)
            for k in range(sides):
                k1 = (k + 1) % sides
                a, b = rings[i][k], rings[i][k1]
                c, d = rings[i + 1][k1], rings[i + 1][k]
                ua, ub = k / sides, (k + 1) / sides
                self.face([a[0], d[0], c[0], b[0]],
                          [ruv(region, ua, va), ruv(region, ua, vb), ruv(region, ub, vb), ruv(region, ub, va)],
                          kind, rnd, [a[1], d[1], c[1], b[1]])

    # -- leaf clusters ----------------------------------------------------------------------------
    def cluster(self, c, size, kind, centre, region=R_LEAF, planes=3, flat=False, rnd=None):
        """Crossed cards with the leaf-cluster texture; normals point away from `centre` (the crown)."""
        rnd = self.rng.random() if rnd is None else rnd
        rot = self.rng.uniform(0, math.pi)
        tilt = self.rng.uniform(-0.35, 0.35)
        aspect = (region[3] - region[1]) / (region[2] - region[0])
        hs = size * 0.5
        hv = hs * aspect * 2.0 if region is not R_LEAF else hs
        axes = []
        for p in range(planes):
            a = rot + math.pi * p / planes
            u = (math.cos(a), math.sin(a), 0.0)
            v = norm((math.sin(a) * tilt, -math.cos(a) * tilt, 1.0)) if not flat else norm((-math.sin(a), math.cos(a), 0.15))
            axes.append((u, v))
        if flat:   # one more lying card on top
            axes.append(((1.0, 0.0, 0.0), (0.0, 1.0, 0.0)))
        out = norm(sub(c, centre))
        for u, v in axes:
            corners = [add(add(c, mul(u, -hs)), mul(v, -hv)), add(add(c, mul(u, hs)), mul(v, -hv)),
                       add(add(c, mul(u, hs)), mul(v, hv)), add(add(c, mul(u, -hs)), mul(v, hv))]
            ns = [norm(add(mul(norm(sub(p, centre)), 0.8), mul(out, 0.4))) for p in corners]
            ns = [norm(add(nn, (0.0, 0.0, 0.25))) for nn in ns]
            self.face(corners, [ruv(region, 0, 1), ruv(region, 1, 1), ruv(region, 1, 0), ruv(region, 0, 0)], kind, rnd, ns)

    # -- stones ---------------------------------------------------------------------------------
    def stone(self, c, hx, hy, hz, rnd):
        """A rough box (a dry stone), its faces textured from the stone region at world scale."""
        P = []
        for sx in (-1, 1):
            for sy in (-1, 1):
                for sz in (-1, 1):
                    j = 0.18
                    P.append(add(c, (sx * hx * (1 + self.rng.uniform(-j, j)), sy * hy * (1 + self.rng.uniform(-j, j)),
                                     sz * hz * (1 + self.rng.uniform(-j * 0.6, j * 0.6)))))
        idx = lambda sx, sy, sz: ((sx > 0) * 4 + (sy > 0) * 2 + (sz > 0))
        faces = [((1, 0, 0), [(1, -1, -1), (1, 1, -1), (1, 1, 1), (1, -1, 1)]),
                 ((-1, 0, 0), [(-1, 1, -1), (-1, -1, -1), (-1, -1, 1), (-1, 1, 1)]),
                 ((0, 1, 0), [(1, 1, -1), (-1, 1, -1), (-1, 1, 1), (1, 1, 1)]),
                 ((0, -1, 0), [(-1, -1, -1), (1, -1, -1), (1, -1, 1), (-1, -1, 1)]),
                 ((0, 0, 1), [(-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)])]
        ou, ov = self.rng.random() * 0.6, self.rng.random() * 0.5
        for n, cs in faces:
            pts = [P[idx(*k)] for k in cs]
            # world-scale texture: 1 m of stone per region width
            if abs(n[2]) > 0.5:
                uvs = [ruv(R_STONE, (ou + (p[0] - c[0] + hx) * 0.4) % 1.0, (ov + (p[1] - c[1] + hy) * 0.4) % 1.0) for p in pts]
            elif abs(n[0]) > 0.5:
                uvs = [ruv(R_STONE, (ou + (p[1] - c[1] + hy) * 0.4) % 1.0, (ov + (p[2] - c[2] + hz) * 0.6) % 1.0) for p in pts]
            else:
                uvs = [ruv(R_STONE, (ou + (p[0] - c[0] + hx) * 0.4) % 1.0, (ov + (p[2] - c[2] + hz) * 0.6) % 1.0) for p in pts]
            self.face(pts, uvs, STONE, rnd, [n] * 4)


# ---------------------------------------------------------------------------------- trees
def branch_path(start, direction, length, droop, segs, rng):
    pts = [start]
    d = norm(direction)
    p = start
    for i in range(segs):
        d = norm(add(d, (rng.uniform(-0.12, 0.12), rng.uniform(-0.12, 0.12), -droop * (i + 1) / segs)))
        p = add(p, mul(d, length / segs))
        pts.append(p)
    return pts


def broadleaf(m, height, trunk_h, crown_r, crown_h, kind=LEAF, bark=BARK, n_main=6, cluster=2.4, upright=0.55,
              droop=0.15):
    rng = m.rng
    sides = 8 if m.detail else 5
    trunk = branch_path((0, 0, 0), (rng.uniform(-0.05, 0.05), rng.uniform(-0.05, 0.05), 1), trunk_h + crown_h * 0.45, 0, 5, rng)
    m.tube(trunk, height * 0.028, height * 0.016, sides, bark)
    centre = (0.0, 0.0, trunk_h + crown_h * 0.5)
    tips = []
    for i in range(n_main):
        a = 2 * math.pi * i / n_main + rng.uniform(-0.3, 0.3)
        k = rng.uniform(0.0, 0.6)
        base = trunk[min(len(trunk) - 1, 2 + int(k * 3))]
        dirv = (math.cos(a), math.sin(a), upright + rng.uniform(-0.2, 0.2))
        L = crown_r * rng.uniform(0.75, 1.0)
        path = branch_path(base, dirv, L, droop, 4, rng)
        m.tube(path, height * 0.014, height * 0.004, max(4, sides - 3), bark)
        tips.append(path[-1])
        if m.detail:
            for sb in range(2):
                p0 = path[2 + sb]
                d2 = add(norm(sub(path[-1], path[0])), (rng.uniform(-0.8, 0.8), rng.uniform(-0.8, 0.8), rng.uniform(0.0, 0.6)))
                sp = branch_path(p0, d2, L * 0.45, droop, 2, rng)
                m.tube(sp, height * 0.006, height * 0.002, 4, bark)
                tips.append(sp[-1])
    # leaf clusters: on the tips, and filling the crown's outer shell
    n_fill = 70 if m.detail else 26
    for t in tips:
        m.cluster(t, cluster * (1.0 if m.detail else 1.5), kind, centre, rnd=rng.random())
    for _ in range(n_fill):
        u, v = rng.uniform(-1, 1), rng.uniform(-1, 1)
        w = rng.uniform(-1, 1)
        L = math.sqrt(u * u + v * v + w * w)
        if L < 1e-3:
            continue
        r = rng.uniform(0.55, 0.95)
        p = (u / L * crown_r * r, v / L * crown_r * r, centre[2] + w / L * crown_h * 0.5 * r)
        if p[2] < trunk_h + 0.3:
            continue
        m.cluster(p, cluster * (1.0 if m.detail else 1.6) * rng.uniform(0.8, 1.15), kind, centre, rnd=rng.random())


def conifer(m, height, kind="spruce"):
    rng = m.rng
    sides = 7 if m.detail else 4
    if kind == "pine":
        trunk = branch_path((0, 0, 0), (rng.uniform(-0.06, 0.06), rng.uniform(-0.06, 0.06), 1), height * 0.92, 0, 6, rng)
        m.tube(trunk, height * 0.03, height * 0.012, sides, BARK)
        centre = (0.0, 0.0, height * 0.8)
        n = 9 if m.detail else 5
        for i in range(n):
            a = rng.uniform(0, 2 * math.pi)
            z = height * rng.uniform(0.62, 0.9)
            base = (trunk[-1][0] * z / height, trunk[-1][1] * z / height, z)
            path = branch_path(base, (math.cos(a), math.sin(a), 0.25), height * rng.uniform(0.12, 0.22), 0.05, 2, rng)
            if m.detail:
                m.tube(path, height * 0.008, height * 0.003, 4, BARK)
            for _ in range(3 if m.detail else 2):
                c = add(path[-1], (rng.uniform(-0.8, 0.8), rng.uniform(-0.8, 0.8), rng.uniform(-0.2, 0.5)))
                m.cluster(c, height * 0.17, CONIFER, centre, region=R_LEAF, planes=2, flat=True, rnd=rng.random())
        return
    # spruce / fir: a cone of drooping spray tiers round a straight trunk
    m.tube([(0, 0, 0), (0, 0, height)], height * 0.022, height * 0.004, sides, BARK)
    tiers = 11 if m.detail else 6
    centre = (0.0, 0.0, height * 0.45)
    for t in range(tiers):
        f = t / (tiers - 1)
        z = height * (0.08 + 0.86 * f)
        R = height * 0.24 * (1.0 - f) + height * 0.03
        k = 7 if m.detail else 5
        for j in range(k):
            a = 2 * math.pi * j / k + t * 0.7
            c = (math.cos(a) * R * 0.55, math.sin(a) * R * 0.55, z - R * 0.12)
            # a spray card lying out from the trunk, drooping
            u = (math.cos(a), math.sin(a), -0.35)
            v = (-math.sin(a), math.cos(a), 0.0)
            hu, hv = R * 0.6, R * 0.3
            corners = [add(add(c, mul(u, -hu)), mul(v, -hv)), add(add(c, mul(u, hu)), mul(v, -hv)),
                       add(add(c, mul(u, hu)), mul(v, hv)), add(add(c, mul(u, -hu)), mul(v, hv))]
            ns = [norm(add(norm(sub(p, centre)), (0, 0, 0.6))) for p in corners]
            rnd = rng.random()
            m.face(corners, [ruv(R_CONIFER, 0, 1), ruv(R_CONIFER, 1, 1), ruv(R_CONIFER, 1, 0), ruv(R_CONIFER, 0, 0)],
                   CONIFER, rnd, ns)
        if m.detail and t < tiers - 1:
            m.cluster((0, 0, z + height * 0.02), R * 0.9, CONIFER, centre, region=R_CONIFER, planes=2)


# ---------------------------------------------------------------------------------- bushes and hedges
def bush(m, kind, w=1.8, h=1.6, n=22):
    rng = m.rng
    centre = (0.0, 0.0, h * 0.35)
    if m.detail:
        for _ in range(4):
            a = rng.uniform(0, 2 * math.pi)
            m.tube(branch_path((0, 0, 0), (math.cos(a) * 0.5, math.sin(a) * 0.5, 1), h * 0.7, 0.1, 2, rng), 0.04, 0.012, 4)
    cnt = n if m.detail else n // 3
    for _ in range(cnt):
        a = rng.uniform(0, 2 * math.pi)
        r = rng.uniform(0.0, 1.0) ** 0.5 * w * 0.42
        z = rng.uniform(0.25, 0.95) * h * (1.0 - 0.45 * (r / (w * 0.42)) ** 2)
        m.cluster((math.cos(a) * r, math.sin(a) * r, z), h * rng.uniform(0.55, 0.75) * (1.0 if m.detail else 1.5),
                  kind, centre, region=R_HEDGE if kind in (HAWTHORN, BRAMBLE, HOLLY) else R_LEAF, rnd=rng.random())


CORE = 9   # UV2.x of a hedge's solid core (the shader treats it as opaque hawthorn)


def hedge_core(m, L, D, H, z0=0.0, square=2.6, bumps=0.09, seed=0):
    """The solid body of a hedge (owner, 15 Nov 2026: "neither look seamless, and have gaps"): a
    lumpy superellipse cross-section (square = its exponent: 2.6 rounded, 7 box-like) swept along x
    from -L/2 - 0.15 to L/2 + 0.15. Its bumps repeat exactly every L, so a piece's ends match the
    next piece's and a stretch of hedge reads as one continuous mass. No bottom face."""
    rng = random.Random(seed)
    nprof = 14 if m.detail else 8
    nx = 10 if m.detail else 4
    phases = [[rng.uniform(0, 2 * math.pi) for _ in range(3)] for _ in range(nprof + 1)]
    amps = [rng.uniform(0.5, 1.0) for _ in range(nprof + 1)]
    ext = 0.15
    xs = [-L / 2 - ext + (L + 2 * ext) * i / nx for i in range(nx + 1)]
    rings = []
    for x in xs:
        ring = []
        for j in range(nprof + 1):
            a = math.pi * (1.0 - j / nprof)                  # pi (left foot) .. pi/2 (top) .. 0 (right foot)
            ca, sa = math.cos(a), math.sin(a)
            y = (D / 2) * math.copysign(abs(ca) ** (2.0 / square), ca)
            z = H * abs(sa) ** (2.0 / square)
            d = 1.0 + bumps * amps[j] * sum(math.sin(2 * math.pi * k * x / L + phases[j][k - 1]) / k for k in (1, 2, 3))
            if j in (0, nprof):
                d = 1.0 + (d - 1.0) * 0.4                    # feet stay on the ground line
            p = (x, y * d, z0 + z * d if j not in (0, nprof) else z0)
            nrm = norm((0.0, y / (D / 2), (z / H) * 1.2 + 0.25))
            ring.append((p, nrm))
        rings.append(ring)
    rnd = rng.random()
    for i in range(nx):
        for j in range(nprof):
            a, b = rings[i][j], rings[i][j + 1]
            c, d2 = rings[i + 1][j + 1], rings[i + 1][j]
            # each quad maps the whole hedge-leaf region, mirrored every other one, so it tiles
            u0, u1 = (0.0, 1.0) if i % 2 == 0 else (1.0, 0.0)
            v0, v1 = (0.0, 1.0) if j % 2 == 0 else (1.0, 0.0)
            m.face([a[0], d2[0], c[0], b[0]],
                   [ruv(R_HEDGE, u0, v0), ruv(R_HEDGE, u1, v0), ruv(R_HEDGE, u1, v1), ruv(R_HEDGE, u0, v1)],
                   CORE, rnd, [a[1], d2[1], c[1], b[1]])


def hedgerow(m, kinds, L=2.0, D=1.5, H=2.1, z0=0.0, n=44):
    """A hedge section along x (-L/2..L/2), D deep, from z0 to z0 + H, rounded on top; tiles end to end."""
    rng = m.rng
    hedge_core(m, L, D * 0.82, H * 0.86, z0, square=2.6, bumps=0.10, seed=int(rng.random() * 1e6))
    cnt = n if m.detail else n // 3
    if m.detail:
        for _ in range(5):
            x = rng.uniform(-L / 2, L / 2)
            m.tube(branch_path((x, rng.uniform(-0.2, 0.2), z0), (rng.uniform(-0.3, 0.3), rng.uniform(-0.3, 0.3), 1),
                               H * 0.6, 0.0, 2, rng), 0.035, 0.01, 4)
    for i in range(cnt):
        x = -L / 2 - 0.1 + (L + 0.2) * (i + rng.random()) / cnt
        # on the surface of the core: either face, or along the top
        if rng.random() < 0.3:
            y = rng.uniform(-0.3, 0.3) * D
            z = z0 + H * rng.uniform(0.86, 0.98)
        else:
            y = math.copysign(rng.uniform(0.36, 0.47) * D, rng.random() - 0.5)
            z = rng.uniform(z0 + 0.35, z0 + H * 0.82)
        centre = (x, 0.0, z0 + H * 0.45)
        kind = kinds[int(rng.random() * len(kinds))]
        m.cluster((x, y, z), rng.uniform(0.85, 1.2) * (1.0 if m.detail else 1.4), kind, centre, region=R_HEDGE,
                  rnd=rng.random())


def clipped_hedge(m, kinds, L=2.0, D=1.1, H=2.0):
    """A tall, square-cut hedge (owner, 15 Nov 2026: "a taller hedge too, taller and squarer"): leaf
    cards laid flat on both long faces and the top in a jittered grid, facing out, with a few crossed
    clusters inside for depth; very slightly wider at the foot (a hedge trimmed with a batter)."""
    rng = m.rng
    hedge_core(m, L, D * 0.92, H * 0.97, 0.0, square=7.0, bumps=0.035, seed=int(rng.random() * 1e6))
    step = 0.42 if m.detail else 0.85
    size = 0.62 if m.detail else 1.1
    centre_z = H * 0.5

    def card(c, u, v, n, kind):
        hs = size * 0.5 * rng.uniform(0.85, 1.15)
        corners = [add(add(c, mul(u, -hs)), mul(v, -hs)), add(add(c, mul(u, hs)), mul(v, -hs)),
                   add(add(c, mul(u, hs)), mul(v, hs)), add(add(c, mul(u, -hs)), mul(v, hs))]
        ns = [norm(add(n, (rng.uniform(-0.2, 0.2), rng.uniform(-0.2, 0.2), 0.15))) for _ in corners]
        m.face(corners, [ruv(R_HEDGE, 0, 1), ruv(R_HEDGE, 1, 1), ruv(R_HEDGE, 1, 0), ruv(R_HEDGE, 0, 0)],
               kind, rng.random(), ns)

    nx = max(2, int(round(L / step)))
    nz = max(2, int(round(H / step)))
    for side in (-1, 1):
        for i in range(nx):
            for j in range(nz):
                x = -L / 2 + L * (i + 0.5 + rng.uniform(-0.25, 0.25)) / nx
                z = H * (j + 0.5 + rng.uniform(-0.2, 0.2)) / nz
                y = side * (D / 2 * (1.0 + 0.06 * (1.0 - z / H)) + rng.uniform(-0.05, 0.05))
                a = rng.uniform(-0.3, 0.3)
                u = (math.cos(a), 0.0, math.sin(a))
                card((x, y, z), u, (0.0, 0.0, 1.0) if abs(a) < 1 else (0.0, 0.0, 1.0), (0.0, float(side), 0.0),
                     kinds[int(rng.random() * len(kinds))])
    ny = max(2, int(round(D / step)))
    for i in range(nx):
        for j in range(ny):
            x = -L / 2 + L * (i + 0.5 + rng.uniform(-0.25, 0.25)) / nx
            y = -D / 2 + D * (j + 0.5 + rng.uniform(-0.25, 0.25)) / ny
            card((x, y, H + rng.uniform(-0.04, 0.04)), (1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0),
                 kinds[int(rng.random() * len(kinds))])
    if m.detail:
        for _ in range(8):
            c = (rng.uniform(-L / 2, L / 2), rng.uniform(-D / 4, D / 4), rng.uniform(0.3, H - 0.3))
            m.cluster(c, 0.9, kinds[0], (c[0], 0.0, centre_z), region=R_HEDGE, rnd=rng.random())
        for _ in range(3):
            x = rng.uniform(-L / 2, L / 2)
            m.tube(branch_path((x, 0.0, 0.0), (0.0, 0.0, 1.0), H * 0.5, 0.0, 2, rng), 0.04, 0.015, 4)


def drystone(m, L=2.0, H=1.35, D0=0.7, D1=0.42, z0=0.0, coping=True):
    """A dry stone wall section: two battered faces of rough stones in courses, with a row of upright
    coping stones; x along (-L/2..L/2), y across, z up."""
    rng = m.rng
    z = z0
    course = 0
    top = z0 + H - (0.28 if coping else 0.0)
    while z < top - 0.05:
        ch = rng.uniform(0.13, 0.22)
        f = (z - z0) / max(H, 1e-3)
        half = (D0 + (D1 - D0) * f) / 2
        x = -L / 2 - rng.uniform(0, 0.3)
        while x < L / 2:
            sl = rng.uniform(0.28, 0.52)
            xm = x + sl / 2
            for side in (-1, 1):
                m.stone((xm, side * (half - 0.09), z + ch / 2), sl / 2 * 0.96, 0.11, ch / 2 * 0.94, rng.random())
            x += sl
        # hearting between the faces
        m.stone((0.0, 0.0, z + ch / 2), L / 2, half - 0.15, ch / 2, rng.random())
        z += ch
        course += 1
    if coping:
        x = -L / 2
        while x < L / 2:
            w = rng.uniform(0.09, 0.15)
            m.stone((x + w / 2, 0.0, top + 0.14), w / 2 * 0.9, D1 / 2 * 0.95, 0.15, rng.random())
            x += w


# ---------------------------------------------------------------------------------- models
MODELS = {
    "veg_oak": ("tree_broad", lambda m: broadleaf(m, 13.0, 3.0, 6.0, 9.0, n_main=6, cluster=2.6, upright=0.45)),
    "veg_ash": ("tree_broad", lambda m: broadleaf(m, 15.0, 4.5, 4.5, 10.0, n_main=5, cluster=2.4, upright=0.9)),
    "veg_birch": ("tree_broad", lambda m: broadleaf(m, 13.0, 3.5, 3.0, 9.0, kind=BIRCHLEAF, bark=BIRCHBARK, n_main=6,
                                                    cluster=1.8, upright=1.3, droop=0.45)),
    "veg_scots_pine": ("tree_conifer", lambda m: conifer(m, 16.0, "pine")),
    "veg_spruce": ("tree_conifer", lambda m: conifer(m, 17.0, "spruce")),
    "veg_hawthorn_bush": ("bush", lambda m: bush(m, HAWTHORN, 2.0, 1.9, 24)),
    "veg_bramble": ("bush", lambda m: bush(m, BRAMBLE, 2.4, 1.1, 22)),
    "veg_holly": ("bush", lambda m: bush(m, HOLLY, 1.6, 2.2, 22)),
    "veg_hedgerow_hawthorn": ("hedge", lambda m: hedgerow(m, [HAWTHORN])),
    "veg_hedgerow_mixed": ("hedge", lambda m: hedgerow(m, [HAWTHORN, HAWTHORN, LEAF, HOLLY, BRAMBLE])),
    "veg_hedge_on_wall": ("hedge", lambda m: (drystone(m, L=2.0, H=0.95, D0=1.3, D1=1.1, coping=False),
                                              hedgerow(m, [HAWTHORN, HAWTHORN, BRAMBLE], D=1.2, H=1.3, z0=0.9, n=34))),
    "veg_drystone_wall": ("wall", lambda m: drystone(m)),
    "veg_hedge_tall": ("hedge", lambda m: clipped_hedge(m, [HAWTHORN, HAWTHORN, HAWTHORN, HOLLY])),
}
# Height in the game relative to the builder's hedge box (box-fit models fill it exactly otherwise).
HEIGHT_FACTOR = {"veg_hedge_tall": 1.45}


def to_object(m, name):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(m.v, [], m.f)
    mesh.update()
    uv = mesh.uv_layers.new(name="UVMap")
    uv2 = mesh.uv_layers.new(name="UV2")
    loops_n = []
    for pi, poly in enumerate(mesh.polygons):
        for k, li in enumerate(poly.loop_indices):
            uv.data[li].uv = m.uv[pi][k]
            uv2.data[li].uv = m.uv2[pi][k]
    # custom normals, in loop order
    for pi, poly in enumerate(mesh.polygons):
        for k, li in enumerate(poly.loop_indices):
            loops_n.append(m.n[pi][k])
    try:
        mesh.normals_split_custom_set(loops_n)
    except Exception as e:  # noqa: BLE001
        print("custom normals failed:", e)
    mat = bpy.data.materials.get("vegetation") or bpy.data.materials.new("vegetation")
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def export(obj, path):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    os.makedirs(os.path.dirname(path), exist_ok=True)
    kw = dict(filepath=path, export_format="GLB", use_selection=True, export_yup=True, export_texcoords=True,
              export_normals=True, export_materials="EXPORT", export_apply=True)
    try:
        bpy.ops.export_scene.gltf(**kw, export_vertex_color="NONE")
    except TypeError:
        bpy.ops.export_scene.gltf(**kw)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "vegetation_out")
    only = set(argv[argv.index("--only") + 1].split(",")) if "--only" in argv else None
    bpy.ops.wm.read_factory_settings(use_empty=True)
    lines = []
    for k, (name, (slot, build)) in enumerate(MODELS.items()):
        if only and name not in only:
            continue
        near = Mesh(True, seed=100 + k)
        build(near)
        far = Mesh(False, seed=100 + k)
        build(far)
        o1, o2 = to_object(near, name), to_object(far, name + "_far")
        folder = os.path.join(out, name)
        export(o1, os.path.join(folder, name + ".glb"))
        export(o2, os.path.join(folder, "lod", "far.glb"))
        tris = sum(len(f) - 2 for f in near.f)
        ftris = sum(len(f) - 2 for f in far.f)
        with open(os.path.join(folder, "veg.json"), "w", encoding="utf-8") as fh:
            json.dump({"name": name, "slot": slot, "triangles": tris, "far_triangles": ftris,
                       "height_factor": HEIGHT_FACTOR.get(name, 1.0),
                       "source": "tools/blender/vegetation_kit.py"}, fh, indent=1)
        lines.append("%-24s %-13s %5d tris (far %d)" % (name, slot, tris, ftris))
        bpy.data.objects.remove(o1)
        bpy.data.objects.remove(o2)
    print("VEGETATION_KIT done:\n" + "\n".join(lines))


main()
