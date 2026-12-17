"""Veloscape house kit: builds British street houses in Blender from measurements and exports them
as GLB models for the game (owner, 15 Nov 2026: "create models of bungalow, terrace, semi
detached, detached houses ... re-texturable ... fit curved and cornered streets ... PS2 realism").

Run (Blender's own Python, no window):
    tools\\blender\\blender.exe --background --factory-startup --python tools\\blender\\house_kit.py -- --out <folder> [--only name,name]

Every model is one mesh with one material. What each face IS (wall, roof, window frame, glass,
door ...) is stored in its texture coordinates: u = metres along the face + 100 x part number,
v = metres up the face. The game's house shader (game/shaders/house_kit.gdshader) reads the part
from u and picks the finish per house: wall and roof textures from a set (brick, render, pebbledash,
stone / tile, slate), door colour, ... so a few shapes give a varied street. Textures tile at real
size because the coordinates are in metres.

Conventions (as the game's other house models): real size in metres, standing on the ground (z 0),
centred left-right, the front-most point of the house at Blender y = 0 and the house reaching back
into +y (the glTF exporter turns that into the game's front edge on z = 0, house into -z, front
facing +z). Detail (window frames, sills, gutters, pots) is only modelled on the fronts and sides
the rider sees; backs get simple windows. Each model also gets a far version (lod/far.glb: the
same massing and roof, windows as flat glass, no small parts) and a house.json card for the
builder (size, doors, drives, where it fits in a terrace ...).

Gardens, front walls, fences, hedges, drives and paths are NOT part of the house models: the world
builder lays them along the pavement's own curve, so they meet the road cleanly on any bend.

HD-2D fork only: `--hd2d` (build into assets/models_hd2d, never assets/models). The pixel-art house
shader of game_hd2d needs to know more than "trim" or "dark" (owner, 28 Nov 2026, HD-2D build spec
A.2), so an --hd2d build adds:
  - part IDs 13-49 in the same u field (HD_PART_NAMES / HD_BASE below say what each is and which old
    part it stands in for): barge, fascia and soffit boards (white / dark), gutter, downpipe, ridge and
    hip capping, chimney cap, quoin, soldier course, letter plate, fanlight, door glass, door panel,
    ledged leaf, the wall strips under the gutters and sills, and glass by its pane layout
    (GLASS_n_t = 38 + 3 (n - 1) + t: n panes 1-4, t 0 none / 1 transom / 2 sash rail), and bay facets'
    glass (BAY_GLASS 50-55: which facet, 2 or 3 panes; UV0 u from the bay's own key, so one bay storey
    can be painted as one window);
  - a second UV layer "Local" (TEXCOORD_1, the only extra layer: a third would reach Godot as CUSTOM0)
    holding each polygon's own size and position: x = W + 0.002 + 0.996 fu, y (as Godot reads it) =
    H + 0.002 + 0.996 fv, with W, H the polygon's extent in centimetres (1-2047) and fu, fv 0-1 across
    it. The frame is the usual one (t across the face, b up it) except barge boards and ridge capping
    (along their longest edge, b up across the board) and soffits (from the outer edge, fv = 1 at the
    wall);
  - the wall faces split under every eave (from the gutter's underside up to the wall top, and the
    EAVES_BAND under it, topped exactly on the gutter's underside) and under every sill (behind the
    sill, and SILL_BAND under it across the sill's full width), so the shader can paint the shadow
    bands on its tile grid; backs and plain sides become such faces too, so every gutter has its band;
  - hip capping on hip roofs and ledged doors on the cottages.
Without --hd2d the output is byte-identical to before (checked by hashing every file), and with it
house.json is too: it keeps the plain build's triangle counts, which the builder never reads anyway;
the HD counts and the part table go in hd2d.json beside it.
"""
import json
import math
import os
import sys

import bpy

# ------------------------------------------------------------------------------------------ parts
WALL, ROOF, TRIM, GLASS, DOOR, DARK, ACCENT, POT, GDOOR, SECOND, PAVE, PLINTH, STONE = range(13)
PART_NAMES = ["wall", "roof", "trim", "glass", "door", "dark", "accent", "pot", "garage_door",
              "second", "paving", "plinth", "stone"]
PART_STRIDE = 100.0   # u offset per part (metres of texture never get near it)

# HD-2D fork only (--hd2d): finer parts. Each stands in for an old part (HD_BASE), so a shader that
# only knows parts 0-12 can still draw it. Chimney caps are CHIM_CAP only where they are brick
# (ACCENT): a stone cap stays STONE, since one ID cannot stand in for both.
(BARGE_W, BARGE_D, FASCIA_W, FASCIA_D, SOFFIT_W, SOFFIT_D, GUTTER, DOWNPIPE, RIDGE, CHIM_CAP, QUOIN,
 SOLDIER, LETTER, FANLIGHT, DOOR_GLASS, DOOR_PANEL, LEDGED) = range(13, 30)
WALL_EAVES, WALL_BEHIND_GUTTER, WALL_SILL, WALL_BEHIND_SILL = range(30, 34)
SECOND_EAVES, SECOND_BEHIND_GUTTER, SECOND_SILL, SECOND_BEHIND_SILL = range(34, 38)
GLASS_N_T = 38                                   # GLASS_n_t = 38 + 3 (n - 1) + t, up to 49
# Bay facets' glass (owner's HD-2D review, 28 Nov 2026: bays are laid out differently from a casement - no
# frame round the glass, posts 0.05 m either side of each facet end, mullions 0.035 either side of w i / n,
# a transom at 0.74 h - and a bay is ONE window, so the shader must also know which facet it is drawing):
# BAY_GLASS_r_n = 50 + 2 r + (n - 2), r = 0 the left facet (seen from outside), 1 the centre, 2 the right,
# n = 2 or 3 panes. Their UV0 u is measured from the bay's own key (Face.bay), so every facet of one bay
# storey shares its lower-left "corner" and the shader can make one decision (curtains, blind, nets, lit at
# night) per bay.
BAY_GLASS = 50                                   # 50-55
# the wall strips per wall finish: (eaves, behind gutter, sill, behind sill)
WALL_STRIPS = {WALL: (WALL_EAVES, WALL_BEHIND_GUTTER, WALL_SILL, WALL_BEHIND_SILL),
               SECOND: (SECOND_EAVES, SECOND_BEHIND_GUTTER, SECOND_SILL, SECOND_BEHIND_SILL)}
HD_PART_NAMES = PART_NAMES + [
    "barge_white", "barge_dark", "fascia_white", "fascia_dark", "soffit_white", "soffit_dark", "gutter",
    "downpipe", "ridge", "chimney_cap", "quoin", "soldier", "letter_plate", "fanlight", "door_glass",
    "door_panel", "ledged_leaf", "wall_eaves", "wall_behind_gutter", "wall_sill", "wall_behind_sill",
    "second_eaves", "second_behind_gutter", "second_sill", "second_behind_sill"] + [
    "glass_%d_%s" % (n, t) for n in range(1, 5) for t in ("plain", "transom", "sash")] + [
    "bay_glass_%s_%d" % (r, n) for r in ("left", "centre", "right") for n in (2, 3)]
HD_BASE = list(range(13)) + [TRIM, DARK, TRIM, DARK, TRIM, DARK, DARK, DARK, ROOF, ACCENT, STONE, ACCENT,
                             DARK, GLASS, GLASS, DOOR, DOOR] + [WALL] * 4 + [SECOND] * 4 + [GLASS] * 12 + [GLASS] * 6
EAVES_BAND = 0.25    # m of wall under a gutter that is one _EAVES strip (5 texel rows at 24/m, 8 at 32/m)
SILL_BAND = 0.10     # m under a sill that is one _SILL strip (2 rows at 24/m, 3 at 32/m)
SNAP = 0.005         # m: an eaves or sill cut this close to an edge already on the wall moves onto it
UV2_MAX_CM = 2047    # UV2 sizes are whole centimetres, kept to 2047 (float32 keeps the fraction exact)


def glass_id(n, t):
    """HD part of a window's glass: n panes (1-4), t = 0 none, 1 transom (0.72 h), 2 sash rail (0.5 h)."""
    assert 1 <= n <= 4 and t in (0, 1, 2), "glass with %d panes / top light %d has no GLASS_n_t" % (n, t)
    return GLASS_N_T + 3 * (n - 1) + t


def bay_glass_id(role, n):
    """HD part of a bay facet's glass: role 0 left, 1 centre, 2 right (seen from outside); n 2 or 3 panes."""
    assert role in (0, 1, 2) and n in (2, 3), "bay facet %d with %d panes has no BAY_GLASS id" % (role, n)
    return BAY_GLASS + 2 * role + (n - 2)


def board(k, boards, white, dark):
    """The HD part of a fascia, barge board or soffit painted white (TRIM) or black (DARK)."""
    return k.pid(white if boards == TRIM else dark, boards)


def vadd(a, b):
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def vsub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def vmul(a, k):
    return (a[0] * k, a[1] * k, a[2] * k)


def vdot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def vcross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def vnorm(a):
    n = math.sqrt(vdot(a, a))
    return (a[0] / n, a[1] / n, a[2] / n) if n > 1e-9 else (0.0, 0.0, 1.0)


class Kit:
    """Collects polygons (with their part) for one model. detail=False skips small parts (far LOD)."""

    def __init__(self, detail=True, hd=False):
        self.polys = []   # (points, part, UV2 frame: None, "long" or (t, b); HD only)
        self.detail = detail
        self.hd = hd      # an HD-2D fork build (--hd2d): finer parts, UV2, strips under eaves and sills
        self.walls = []   # Faces that draw themselves round their openings (finish)
        self.soffits = []  # HD: eave runs (out, wall end a, wall end b, soffit z, gutter underside z)

    def finish(self):
        for f in self.walls:
            f.emit()
        self.walls = []

    def pid(self, hd_part, part):
        """The finer part in an HD build, the old one otherwise (so a plain build stays byte-identical)."""
        return hd_part if self.hd else part

    def eave(self, out, a, b, zs, zg):
        """HD: an eave run along the wall line a-b facing `out`: its soffit meets the wall at zs, and the
        gutter's underside is at zg (zg = zs where there is no gutter). Face.emit cuts the wall there."""
        if self.hd:
            self.soffits.append((vnorm(out), a, b, zs, zg))

    def poly(self, pts, part, out, frame=None):
        """A flat polygon facing `out` (its points are reversed if they wind the other way).
        frame (HD UV2 only): "long" = along the longest edge (barge boards, ridge capping); "soffit" =
        t from pts[0] to pts[1] along the outer edge, b towards pts[3] at the wall (taken before any
        reversal); ("bay", key) = the usual frame, but UV0's u measured from `key` at the polygon's left
        edge instead of from the model origin (bay glass: every facet of a bay shares that corner)."""
        if len(pts) < 3:
            return
        fr = None
        if self.hd and isinstance(frame, tuple) and frame[0] == "bay":
            fr = frame
        elif self.hd and frame == "soffit":
            t = vnorm(vsub(pts[1], pts[0]))
            w = vsub(pts[3] if len(pts) > 3 else pts[2], pts[0])
            fr = (t, vnorm(vsub(w, vmul(t, vdot(w, t)))))
        elif self.hd and frame == "long":
            fr = "long"
        n = vcross(vsub(pts[1], pts[0]), vsub(pts[2], pts[0]))
        if vdot(n, n) < 1e-12 and len(pts) > 3:
            n = vcross(vsub(pts[2], pts[0]), vsub(pts[3], pts[0]))
        if vdot(n, out) < 0:
            pts = list(reversed(pts))
        self.polys.append((list(pts), part, fr))

    def box(self, x0, x1, y0, y1, z0, z1, part, skip=()):
        """An axis-aligned box. skip: faces to leave out ('-x', '+x', '-y', '+y', '-z', '+z')."""
        P = lambda x, y, z: (x, y, z)
        faces = {
            "-y": ([P(x0, y0, z0), P(x1, y0, z0), P(x1, y0, z1), P(x0, y0, z1)], (0, -1, 0)),
            "+y": ([P(x1, y1, z0), P(x0, y1, z0), P(x0, y1, z1), P(x1, y1, z1)], (0, 1, 0)),
            "-x": ([P(x0, y1, z0), P(x0, y0, z0), P(x0, y0, z1), P(x0, y1, z1)], (-1, 0, 0)),
            "+x": ([P(x1, y0, z0), P(x1, y1, z0), P(x1, y1, z1), P(x1, y0, z1)], (1, 0, 0)),
            "+z": ([P(x0, y0, z1), P(x1, y0, z1), P(x1, y1, z1), P(x0, y1, z1)], (0, 0, 1)),
            "-z": ([P(x0, y1, z0), P(x1, y1, z0), P(x1, y0, z0), P(x0, y0, z0)], (0, 0, -1)),
        }
        for k, (pts, out) in faces.items():
            if k not in skip:
                self.poly(pts, part, out)


class Face:
    """A wall face: origin at its left (seen from outside) foot, r along it to the right, n out.
    u (along) and z (up) are measured from that corner: u = 0 at the LEFT end seen from the street.

    With width / height the face is a WALL that draws itself (Kit.finish): rectangles round every
    opening cut in it, each piece in the finish of the region it lies in (plinth, render, tile
    hanging ...), so windows and doors are real recesses with reveals, and nothing can stick out past
    the wall's ends (openings are clipped to it). Without width it only places things on a wall drawn
    elsewhere (the back of a house): windows are then laid flat on it. The far version never cuts."""

    def __init__(self, kit, origin, r, n, width=None, height=None, plinth=0.0):
        self.k, self.o, self.r, self.n = kit, origin, vnorm(r), vnorm(n)
        self.width, self.height = width, height
        self.openings, self.regions = [], []
        self.sills = []   # HD: (u0, u1, bottom, top) of every sill on a cut window
        if width is not None:
            kit.walls.append(self)
            if plinth > 0:
                self.regions.append((0.0, width, 0.0, plinth, PLINTH))

    @property
    def cut(self):
        return self.width is not None and self.k.detail

    def pt(self, u, z, d=0.0):
        return vadd(vadd(self.o, vmul(self.r, u)), vadd((0, 0, z), vmul(self.n, d)))

    def rect(self, u0, u1, z0, z1, d, part):
        self.k.poly([self.pt(u0, z0, d), self.pt(u1, z0, d), self.pt(u1, z1, d), self.pt(u0, z1, d)], part, self.n)

    def block(self, u0, u1, z0, z1, d0, d1, part):
        """A small box standing out from the face (no back face)."""
        k, p = self.k, self.pt
        k.poly([p(u0, z0, d1), p(u1, z0, d1), p(u1, z1, d1), p(u0, z1, d1)], part, self.n)
        k.poly([p(u0, z1, d0), p(u1, z1, d0), p(u1, z1, d1), p(u0, z1, d1)], part, (0, 0, 1))
        k.poly([p(u0, z0, d0), p(u1, z0, d0), p(u1, z0, d1), p(u0, z0, d1)], part, (0, 0, -1))
        k.poly([p(u0, z0, d0), p(u0, z1, d0), p(u0, z1, d1), p(u0, z0, d1)], part, vmul(self.r, -1))
        k.poly([p(u1, z0, d0), p(u1, z1, d0), p(u1, z1, d1), p(u1, z0, d1)], part, self.r)

    # -- the wall itself ----------------------------------------------------------------------
    def region(self, u0, u1, z0, z1, part):
        """Part of the wall in another finish (upper-floor render, tile hanging, a stone band)."""
        if self.width is not None:
            self.regions.append((max(0.0, u0), min(self.width, u1), max(0.0, z0), min(self.height, z1), part))
        else:
            self.rect(u0, u1, z0, z1, 0.015, part)

    def part_at(self, u, z):
        part = WALL
        for (a, b, c, d, p) in self.regions:
            if a <= u <= b and c <= z <= d:
                part = p
        return part

    def emit(self):
        if self.k.hd:
            self._emit_hd()
            return
        W, H = self.width, self.height
        us, zs = {0.0, W}, {0.0, H}
        for (a, b, c, d) in self.openings:
            us |= {a, b}
            zs |= {c, d}
        for (a, b, c, d, p) in self.regions:
            us |= {a, b}
            zs |= {c, d}
        us = sorted(u for u in us if 0.0 <= u <= W)
        zs = sorted(z for z in zs if 0.0 <= z <= H)
        for j in range(len(zs) - 1):
            za, zb = zs[j], zs[j + 1]
            if zb - za < 1e-4:
                continue
            zm = (za + zb) / 2
            run = None   # [u0, u1, part]: merge cells along the row
            for i in range(len(us) - 1):
                ua, ub = us[i], us[i + 1]
                if ub - ua < 1e-4:
                    continue
                um = (ua + ub) / 2
                hole = any(a < um < b and c < zm < d for (a, b, c, d) in self.openings)
                part = None if hole else self.part_at(um, zm)
                if run and run[2] == part and abs(run[1] - ua) < 1e-6:
                    run[1] = ub
                    continue
                if run and run[2] is not None:
                    self.rect(run[0], run[1], za, zb, 0.0, run[2])
                run = [ua, ub, part]
            if run and run[2] is not None:
                self.rect(run[0], run[1], za, zb, 0.0, run[2])

    # -- HD-2D: the wall cut under its eaves and sills ------------------------------------------
    def _eave_runs(self):
        """The eave runs over this wall (same facing, on its plane), in its own u / z:
        (u0, u1, gutter underside)."""
        runs = []
        for (out, a, b, zs, zg) in self.k.soffits:
            if vdot(out, self.n) < 0.999 or abs(vdot(vsub(a, self.o), self.n)) > 0.03:
                continue
            ua, ub = sorted((vdot(vsub(a, self.o), self.r), vdot(vsub(b, self.o), self.r)))
            ua, ub = max(ua, 0.0), min(ub, self.width)
            zg_l = zg - self.o[2]
            if ub - ua > 0.05 and 0.0 < zg_l < self.height - 1e-4:
                runs.append((ua, ub, zg_l))
        return runs

    def _emit_hd(self):
        """emit() for an HD build. The same cells, plus cuts that give the shader the shadow bands
        (spec A.2 step 3, critique issues 1-2: the soffit band is hidden behind the gutter, the sill band
        behind the sill's front):
          - from the gutter's underside to the wall top: _BEHIND_GUTTER (the spec's "gutter to soffit",
            carried on up: above the soffit line the wall is hidden in the near model anyway, but the far
            version has no soffit or gutter and showed it as a light stripe under the roof);
          - EAVES_BAND under the gutter: _EAVES, as column strips that all end exactly at the gutter's
            underside (the shader counts the band's rows down from a polygon's top edge), stopping at
            any opening;
          - behind a sill (its bottom to the opening), across the sill's whole width: _BEHIND_SILL;
          - SILL_BAND under it, the same width: _SILL, column strips ending at the sill's bottom.
        Only plain wall and upper-floor (SECOND) cells change part; plinth, accent bands keep theirs."""
        W, H = self.width, self.height
        us, zs = {0.0, W}, {0.0, H}
        for (a, b, c, d) in self.openings:
            us |= {a, b}
            zs |= {c, d}
        for (a, b, c, d, p) in self.regions:
            us |= {a, b}
            zs |= {c, d}

        def snap(v, vals):
            # an eaves / sill cut within SNAP of an edge already there moves onto it, so no 1 mm slivers
            # (the 1960s bungalow's window head is 0.9 mm above its gutter's underside)
            near = [x for x in vals if abs(x - v) < SNAP]
            if near:
                return min(near, key=lambda x: abs(x - v))
            vals.add(v)
            return v
        runs = [(snap(a, us), snap(b, us), snap(zg, zs)) for (a, b, zg) in self._eave_runs()]
        sills = [(snap(a, us), snap(b, us), snap(zb, zs), z0) for (a, b, zb, z0) in self.sills]
        for (a, b, zg) in runs:
            snap(zg - EAVES_BAND, zs)
        for (a, b, zb, z0) in sills:
            snap(zb - SILL_BAND, zs)

        def splits(vals, hi):
            out = []
            for v in sorted(v for v in vals if 0.0 <= v <= hi):
                if not out or v - out[-1] >= 1e-4:      # near-duplicate cuts would leave slivers
                    out.append(v)
            return out
        us, zs = splits(us, W), splits(zs, H)
        cols = list(zip(us[:-1], us[1:]))
        rows = list(zip(zs[:-1], zs[1:]))
        nc, nr = len(cols), len(rows)
        mid_u = [(a + b) / 2 for (a, b) in cols]
        mid_z = [(a + b) / 2 for (a, b) in rows]

        part = [[None] * nr for _ in range(nc)]          # None = hole
        for i in range(nc):
            for j in range(nr):
                um, zm = mid_u[i], mid_z[j]
                if not any(a < um < b and c < zm < d for (a, b, c, d) in self.openings):
                    part[i][j] = self.part_at(um, zm)
        # the strips behind gutters and sills: a whole cell each, merged along the row below
        for i in range(nc):
            for j in range(nr):
                p = part[i][j]
                if p not in WALL_STRIPS:
                    continue
                um, zm = mid_u[i], mid_z[j]
                if any(a < um < b and zg < zm for (a, b, zg) in runs):
                    part[i][j] = WALL_STRIPS[p][1]
                elif any(a < um < b and zb < zm < z0 for (a, b, zb, z0) in sills):
                    part[i][j] = WALL_STRIPS[p][3]
        # the bands under them: column strips topped exactly at the gutter / sill bottom
        taken = [[False] * nr for _ in range(nc)]
        strips = []
        zones = [(a, b, zg, EAVES_BAND, 0) for (a, b, zg) in runs] + \
                [(a, b, zb, SILL_BAND, 2) for (a, b, zb, z0) in sills]
        for (a, b, ztop, band, slot) in zones:
            jt = min(range(nr), key=lambda j: abs(rows[j][1] - ztop)) if nr else -1
            if jt < 0 or abs(rows[jt][1] - ztop) > 2e-4:
                continue
            for i in range(nc):
                if not (a < mid_u[i] < b):
                    continue
                p = part[i][jt]
                if p not in WALL_STRIPS or taken[i][jt]:
                    continue
                j = jt
                while j - 1 >= 0 and rows[j - 1][0] >= ztop - band - SNAP and part[i][j - 1] == p \
                        and not taken[i][j - 1]:
                    j -= 1
                for jj in range(j, jt + 1):
                    taken[i][jj] = True
                strips.append((rows[j][0], ztop, WALL_STRIPS[p][slot], cols[i][0], cols[i][1]))
        # every other cell, merged along its row as in emit()
        for j in range(nr):
            run = None   # [u0, u1, part]
            for i in range(nc):
                p = None if taken[i][j] else part[i][j]
                ua, ub = cols[i]
                if run and run[2] == p and abs(run[1] - ua) < 1e-6:
                    run[1] = ub
                    continue
                if run and run[2] is not None:
                    self.rect(run[0], run[1], rows[j][0], rows[j][1], 0.0, run[2])
                run = [ua, ub, p]
            if run and run[2] is not None:
                self.rect(run[0], run[1], rows[j][0], rows[j][1], 0.0, run[2])
        # the band strips, neighbours with the same span joined
        strips.sort()
        run = None
        for (za, zb, p, ua, ub) in strips:
            if run and run[:3] == [za, zb, p] and abs(run[4] - ua) < 1e-6:
                run[4] = ub
                continue
            if run:
                self.rect(run[3], run[4], run[0], run[1], 0.0, run[2])
            run = [za, zb, p, ua, ub]
        if run:
            self.rect(run[3], run[4], run[0], run[1], 0.0, run[2])

    def _hole(self, u0, u1, z0, z1, depth, sill_side=True):
        """Cut an opening and line it: jambs, head and (if no sill covers it) the bottom."""
        self.openings.append((u0, u1, z0, z1))
        part = self.part_at((u0 + u1) / 2, (z0 + z1) / 2)
        k, p = self.k, self.pt
        k.poly([p(u0, z0, 0), p(u0, z0, -depth), p(u0, z1, -depth), p(u0, z1, 0)], part, self.r)
        k.poly([p(u1, z0, 0), p(u1, z1, 0), p(u1, z1, -depth), p(u1, z0, -depth)], part, vmul(self.r, -1))
        k.poly([p(u0, z1, 0), p(u0, z1, -depth), p(u1, z1, -depth), p(u1, z1, 0)], part, (0, 0, -1))
        if sill_side:
            k.poly([p(u0, z0, 0), p(u1, z0, 0), p(u1, z0, -depth), p(u0, z0, -depth)], part, (0, 0, 1))

    def _head(self, u0, u1, z1, head):
        if head == "stone":                                       # dressed stone lintel, keystone
            self.block(u0 - 0.1, u1 + 0.1, z1, z1 + 0.22, 0.0, 0.03, STONE)
        elif head == "brick":                                     # soldier course
            self.block(u0 - 0.05, u1 + 0.05, z1, z1 + 0.215, 0.0, 0.012, self.k.pid(SOLDIER, ACCENT))
        elif head == "arch":                                      # stone lintel with a keystone
            self.block(u0 - 0.1, u1 + 0.1, z1, z1 + 0.2, 0.0, 0.03, STONE)
            uc = (u0 + u1) / 2
            self.block(uc - 0.09, uc + 0.09, z1 - 0.02, z1 + 0.27, 0.0, 0.05, STONE)

    # -- openings -------------------------------------------------------------------------------
    def window(self, uc, z0, w, h, panes=None, sill=True, transom=True, head=None, reveal=0.11,
               sill_part=TRIM, sash=False):
        u0, u1, z1 = uc - w / 2, uc + w / 2, z0 + h
        if self.width is not None:                                # never past the wall's ends
            u0, u1 = max(u0, 0.12), min(u1, self.width - 0.12)
            if u1 - u0 < 0.3:
                return
            w = u1 - u0
        n = panes if panes is not None else max(1, int(round(w / 0.8)))
        # HD: the glass says how its panes are laid out (the far and laid-on versions too, so they match)
        top_light = 2 if (sash and h > 0.9) else 1 if (transom and h > 1.0) else 0
        glass = glass_id(n, top_light) if self.k.hd else GLASS
        if not self.cut:
            self.rect(u0, u1, z0, z1, 0.012, glass)
            if not self.k.detail:
                return
            f, dep = 0.07, 0.055
            self.block(u0 - f, u0, z0 - f, z1 + f, 0.0, dep, TRIM)
            self.block(u1, u1 + f, z0 - f, z1 + f, 0.0, dep, TRIM)
            self.block(u0, u1, z1, z1 + f, 0.0, dep, TRIM)
            self.block(u0, u1, z0 - f, z0, 0.0, dep, TRIM)
            for i in range(1, n):
                uu = u0 + w * i / n
                self.block(uu - 0.025, uu + 0.025, z0, z1, 0.0, dep * 0.8, TRIM)
            if sill:
                self.block(u0 - f - 0.06, u1 + f + 0.06, z0 - f - 0.06, z0 - f, 0.0, 0.11, sill_part)
            return
        R = reveal
        self._hole(u0, u1, z0, z1, R, sill_side=not sill)
        g = -R + 0.035                                            # the frame sits back in the opening
        self.rect(u0, u1, z0, z1, g - 0.01, glass)
        f = 0.065
        self.block(u0, u0 + f, z0, z1, g - 0.02, g + 0.045, TRIM)
        self.block(u1 - f, u1, z0, z1, g - 0.02, g + 0.045, TRIM)
        self.block(u0 + f, u1 - f, z1 - f, z1, g - 0.02, g + 0.045, TRIM)
        self.block(u0 + f, u1 - f, z0, z0 + f, g - 0.02, g + 0.045, TRIM)
        iw = (u1 - u0) - 2 * f
        for i in range(1, n):
            uu = u0 + f + iw * i / n
            self.block(uu - 0.03, uu + 0.03, z0 + f, z1 - f, g - 0.02, g + 0.04, TRIM)
        if sash and h > 0.9:                                      # sliding sash: the meeting rail
            zt = z0 + h * 0.5
            self.block(u0 + f, u1 - f, zt - 0.035, zt + 0.035, g - 0.02, g + 0.06, TRIM)
        elif transom and h > 1.0:                                 # top lights
            zt = z0 + h * 0.72
            self.block(u0 + f, u1 - f, zt - 0.03, zt + 0.03, g - 0.02, g + 0.04, TRIM)
        if sill:
            self.block(u0 - 0.07, u1 + 0.07, z0 - 0.07, z0, -R, 0.06, sill_part)
            self.sills.append((u0 - 0.07, u1 + 0.07, z0 - 0.07, z0))
        self._head(u0, u1, z1, head)

    def door(self, uc, w=0.95, h=2.05, z0=0.15, fanlight=True, step=True, head=None, reveal=0.16, glazed=False,
             ledged=False):
        """ledged (HD builds only; plain builds keep the panelled leaf): a cottage's ledged door, a
        planked leaf (LEDGED) with three ledges across it instead of the four raised panels."""
        k = self.k
        ledged = ledged and k.hd and not glazed
        leaf = LEDGED if ledged else DOOR
        panel = k.pid(DOOR_PANEL, DOOR)
        u0, u1, z1 = uc - w / 2, uc + w / 2, z0 + h
        top = z1 + (0.42 if fanlight else 0.0)
        if step:
            self.block(u0 - 0.25, u1 + 0.25, 0.0, z0, 0.0, 0.42, PAVE)
        if not self.cut:
            self.rect(u0, u1, z0, z1, 0.015, leaf)
            if fanlight:
                self.rect(u0, u1, z1 + 0.07, top, 0.012, k.pid(FANLIGHT, GLASS))
            if not self.k.detail:
                return
            f, dep = 0.08, 0.06
            self.block(u0 - f, u0, z0, top + f, 0.0, dep, TRIM)
            self.block(u1, u1 + f, z0, top + f, 0.0, dep, TRIM)
            self.block(u0, u1, top, top + f, 0.0, dep, TRIM)
            return
        R = reveal
        self._hole(u0, u1, z0, top, R)
        g = -R + 0.05
        f = 0.075
        self.block(u0, u0 + f, z0, top, g - 0.03, g + 0.03, TRIM)                 # frame
        self.block(u1 - f, u1, z0, top, g - 0.03, g + 0.03, TRIM)
        self.block(u0 + f, u1 - f, top - f, top, g - 0.03, g + 0.03, TRIM)
        a, b = u0 + f, u1 - f
        self.rect(a, b, z0, z1 - 0.01, g, leaf)                                     # the leaf
        if fanlight:
            self.block(a, b, z1 - 0.01, z1 + 0.06, g - 0.03, g + 0.03, TRIM)       # transom
            self.rect(a, b, z1 + 0.06, top - f, g - 0.01, k.pid(FANLIGHT, GLASS))
        lw = b - a
        if glazed:                                                                   # glass upper half
            self.rect(a + lw * 0.18, b - lw * 0.18, z0 + h * 0.5, z0 + h * 0.88, g + 0.012, k.pid(DOOR_GLASS, GLASS))
            self.block(a + lw * 0.15, b - lw * 0.15, z0 + h * 0.1, z0 + h * 0.42, g, g + 0.025, panel)
        elif ledged:                                                                 # three ledges, full width
            for zc in (0.16, 0.6, 0.86):                                             # (clear of the letter plate)
                self.block(a, b, z0 + h * zc - 0.06, z0 + h * zc + 0.06, g, g + 0.022, panel)
        else:                                                                        # four raised panels
            for (pa, pb) in ((0.14, 0.46), (0.54, 0.86)):
                for (pc, pe) in ((0.08, 0.42), (0.52, 0.9)):
                    self.block(a + lw * pa, a + lw * pb, z0 + h * pc, z0 + h * pe, g, g + 0.022, panel)
        self.block(a + lw * 0.42, a + lw * 0.58, z0 + h * 0.47, z0 + h * 0.5, g, g + 0.04, k.pid(LETTER, DARK))   # letter plate
        self._head(u0, u1, top, head)

    def garage_door(self, u0, u1, h=2.05):
        if not self.cut:
            self.rect(u0, u1, 0.0, h, 0.02, GDOOR)
            return
        self._hole(u0, u1, 0.0, h, 0.09, sill_side=False)
        self.rect(u0, u1, 0.0, h, -0.07, GDOOR)
        for i in range(1, 6):
            z = h * i / 6
            self.block(u0, u1, z - 0.012, z + 0.012, -0.07, -0.055, GDOOR)
        self.block(u0 - 0.07, u1 + 0.07, h, h + 0.08, 0.0, 0.03, TRIM)

    def quoins(self, u_edge, z1, toward):
        """Dressed stone corner blocks up one end of the face (toward = +1 from u = 0, -1 from u = W)."""
        if not self.k.detail:
            return
        z, i = 0.35, 0
        while z + 0.26 < z1:
            ln = 0.42 if i % 2 == 0 else 0.24
            a, b = (u_edge, u_edge + ln) if toward > 0 else (u_edge - ln, u_edge)
            self.block(a, b, z, z + 0.25, 0.0, 0.025, self.k.pid(QUOIN, STONE))
            z += 0.3
            i += 1

    def canopy_flat(self, u0, u1, z, d=0.75):
        self.block(u0, u1, z, z + 0.12, 0.0, d, TRIM)
        if self.k.detail:
            for uu in (u0 + 0.08, u1 - 0.14):
                self.block(uu, uu + 0.06, z - 0.35, z, 0.0, 0.3, TRIM)

    def canopy_pitched(self, u0, u1, z, d=0.85, rise=0.45):
        """A tiled lean-to hood over a door: slopes down from the wall to its front edge."""
        k, p = self.k, self.pt
        k.poly([p(u0, z, d), p(u1, z, d), p(u1, z + rise, 0.0), p(u0, z + rise, 0.0)], ROOF, vadd(self.n, (0, 0, 1)))
        k.poly([p(u0, z, 0.0), p(u0, z, d), p(u0, z + rise, 0.0)], TRIM, vmul(self.r, -1))
        k.poly([p(u1, z, 0.0), p(u1, z, d), p(u1, z + rise, 0.0)], TRIM, self.r)
        k.poly([p(u0, z - 0.1, d), p(u1, z - 0.1, d), p(u1, z, d), p(u0, z, d)], TRIM, self.n)
        k.poly([p(u0, z - 0.1, 0.0), p(u1, z - 0.1, 0.0), p(u1, z - 0.1, d), p(u0, z - 0.1, d)], TRIM, (0, 0, -1))
        if self.k.detail:
            for uu in (u0 + 0.06, u1 - 0.12):
                self.block(uu, uu + 0.07, z - 0.4, z, 0.0, d * 0.7, TRIM)

    def porch_posts(self, u0, u1, z, d=1.1, rise=0.5):
        """An open porch: pitched roof on two posts."""
        self.canopy_pitched(u0, u1, z, d, rise)
        if self.k.detail:
            for uu in (u0 + 0.05, u1 - 0.15):
                self.block(uu, uu + 0.1, 0.0, z, d - 0.15, d - 0.05, TRIM)
        self.block(u0, u1, 0.0, 0.12, 0.0, d, PAVE)

    def band(self, u0, u1, z0, z1, part, d=0.03):
        """A course standing proud of the wall (string course, cill band)."""
        if self.k.detail:
            self.block(u0, u1, z0, z1, 0.0, d, part)

    def bay(self, uc, wc, db, z_top, storeys=1, roof_cap=None, z_floor2=2.85, plinth=0.3):
        """A canted bay window standing out db from the face, centre panel wc wide, 45 deg sides.
        Brick below the sill (a plinth at its foot), glass between mullions, a frieze at the top, and
        a small hipped roof whose back edge meets the wall at roof_cap (or z_top + 0.5)."""
        k = self.k
        if self.width is not None:                                  # keep the whole bay on the wall
            half = wc / 2 + db
            uc = min(max(uc, half + 0.1), self.width - half - 0.1)
        A, B, C, D = (uc - wc / 2 - db, 0.0), (uc - wc / 2, db), (uc + wc / 2, db), (uc + wc / 2 + db, 0.0)
        segs = [(A, B), (B, C), (C, D)]
        bands = [(0.0, z_top)] if storeys == 1 else [(0.0, z_floor2), (z_floor2, z_top)]
        # HD: the bay's key, its centre along the face in the middle of a 10 cm cell (the shader takes it in
        # 10 cm cells, so the centimetre rounding of UV2 never moves it across an edge)
        key = (math.floor(uc * 10.0) + 0.5) / 10.0
        for role, (a, b) in enumerate(segs):
            pa = lambda z, ofs=0.0, a=a: self.pt(a[0], z, a[1] + ofs)
            pb = lambda z, ofs=0.0, b=b: self.pt(b[0], z, b[1] + ofs)
            out = vnorm(vcross(vsub(pb(0), pa(0)), (0, 0, 1)))
            if vdot(out, self.n) < 0:
                out = vmul(out, -1)
            side_r = vnorm(vsub(pb(0), pa(0)))
            inset = vmul(out, -0.06 if k.detail else 0.015)        # glass set back behind the mullions
            nm = 3 if math.dist(a, b) > 1.2 else 2                 # panes in this facet (mullions below)
            glass = bay_glass_id(role, nm) if k.hd else GLASS      # HD: a bay facet, its panes (transom at 0.74)
            for (zb, zt) in bands:
                sill = zb + 0.75 if zb == 0.0 else zb + 0.55
                head = zt - 0.3
                if k.hd and k.detail:
                    # HD: the facet under the stone sill board cut like a wall's (behind it, the band under it)
                    lo, base = zb, WALL if zb == 0.0 else SECOND
                    if zb == 0.0 and plinth > 0:
                        k.poly([pa(0.0), pb(0.0), pb(plinth), pa(plinth)], PLINTH, out)
                        lo = plinth
                    zsb = sill - 0.07
                    k.poly([pa(lo), pb(lo), pb(zsb - SILL_BAND), pa(zsb - SILL_BAND)], base, out)
                    k.poly([pa(zsb - SILL_BAND), pb(zsb - SILL_BAND), pb(zsb), pa(zsb)], WALL_STRIPS[base][2], out)
                    k.poly([pa(zsb), pb(zsb), pb(sill), pa(sill)], WALL_STRIPS[base][3], out)
                elif zb == 0.0 and k.detail and plinth > 0:
                    k.poly([pa(0.0), pb(0.0), pb(plinth), pa(plinth)], PLINTH, out)
                    k.poly([pa(plinth), pb(plinth), pb(sill), pa(sill)], WALL, out)
                else:
                    k.poly([pa(zb), pb(zb), pb(sill), pa(sill)], WALL if zb == 0.0 else SECOND, out)
                k.poly([vadd(pa(sill), inset), vadd(pb(sill), inset), vadd(pb(head), inset), vadd(pa(head), inset)], glass, out,
                       frame=("bay", key))
                k.poly([pa(head), pb(head), pb(zt), pa(zt)], TRIM, out)
                if k.detail:
                    # the glass's reveal (top and bottom), sill board, frieze, mullions and a transom
                    k.poly([pa(sill), pb(sill), vadd(pb(sill), inset), vadd(pa(sill), inset)], TRIM, (0, 0, 1))
                    k.poly([pa(head), vadd(pa(head), inset), vadd(pb(head), inset), pb(head)], TRIM, (0, 0, -1))
                    so = vmul(out, 0.07)
                    k.poly([vadd(pa(sill - 0.07), so), vadd(pb(sill - 0.07), so), vadd(pb(sill), so), vadd(pa(sill), so)], STONE, out)
                    k.poly([vadd(pa(sill), so), vadd(pb(sill), so), pb(sill), pa(sill)], STONE, (0, 0, 1))
                    ko = vmul(out, 0.04)
                    k.poly([vadd(pa(zt - 0.12), ko), vadd(pb(zt - 0.12), ko), vadd(pb(zt), ko), vadd(pa(zt), ko)], TRIM, out)
                    seg_len = math.dist(a, b)
                    nm = 3 if seg_len > 1.2 else 2
                    for i in range(nm + 1):
                        t = i / nm
                        base = vadd(pa(0), vmul(vsub(pb(0), pa(0)), t))
                        w2 = 0.05 if i in (0, nm) else 0.035
                        q0 = vadd(base, vmul(side_r, -w2))
                        q1 = vadd(base, vmul(side_r, w2))
                        o2 = vmul(out, 0.01)
                        k.poly([vadd(vadd(q0, o2), (0, 0, sill)), vadd(vadd(q1, o2), (0, 0, sill)),
                                vadd(vadd(q1, o2), (0, 0, head)), vadd(vadd(q0, o2), (0, 0, head))], TRIM, out)
                    zt2 = sill + (head - sill) * 0.74
                    o3 = vmul(out, -0.03)
                    k.poly([vadd(pa(zt2 - 0.03), o3), vadd(pb(zt2 - 0.03), o3), vadd(pb(zt2 + 0.03), o3), vadd(pa(zt2 + 0.03), o3)], TRIM, out)
        # roof: three slopes from the bay's top edge (out a little) up to a ridge on the wall
        cap = roof_cap if roof_cap is not None else z_top + 0.5
        o = 0.12
        Ao, Bo, Co, Do = (A[0] - o, -0.0), (B[0] - o * 0.4, B[1] + o), (C[0] + o * 0.4, C[1] + o), (D[0] + o, 0.0)
        L, R = (uc - wc / 2 + 0.05, 0.0), (uc + wc / 2 - 0.05, 0.0)
        P = lambda q, z: self.pt(q[0], z, q[1])
        up = (0, 0, 1)
        k.poly([P(Bo, z_top), P(Co, z_top), P(R, cap), P(L, cap)], ROOF, vadd(self.n, up))
        k.poly([P(Ao, z_top), P(Bo, z_top), P(L, cap)], ROOF, vadd(vmul(self.r, -1), up))
        k.poly([P(Co, z_top), P(Do, z_top), P(R, cap)], ROOF, vadd(self.r, up))
        # the flat top of the bay under the roof edge (seen from below as the soffit)
        k.poly([P(Ao, z_top), P(Bo, z_top), P(Co, z_top), P(Do, z_top)], TRIM, (0, 0, -1))
        return uc


# --------------------------------------------------------------------------------- roofs etc.
def gable_roof(k, x0, x1, y0, y1, ze, pitch, o=0.3, v=0.25, ends=(True, True), barge=(True, True), boards=TRIM):
    """Ridge along x over the walls x0..x1, y0..y1 with eaves at ze. ends: gable wall triangles.
    boards: the part of the fascia, barge boards and soffit (white TRIM; DARK = painted black)."""
    t = math.tan(math.radians(pitch))
    ym = (y0 + y1) / 2
    zr = ze + t * (y1 - y0) / 2
    zo = ze - t * o
    X0, X1 = x0 - v, x1 + v
    k.poly([(X0, y0 - o, zo), (X1, y0 - o, zo), (X1, ym, zr), (X0, ym, zr)], ROOF, (0, -1, 1))
    k.poly([(X1, y1 + o, zo), (X0, y1 + o, zo), (X0, ym, zr), (X1, ym, zr)], ROOF, (0, 1, 1))
    for yw, out in ((y0, (0, -1, 0)), (y1, (0, 1, 0))):                # HD: eave runs (far version too)
        k.eave(out, (X0, yw, 0.0), (X1, yw, 0.0), zo - 0.03, zo - 0.32)
    for side, x, out in ((0, x0, (-1, 0, 0)), (1, x1, (1, 0, 0))):
        if ends[side]:
            k.poly([(x, y0, ze), (x, y1, ze), (x, ym, zr)], WALL, out)
        if barge[side] and k.detail:
            xb = X0 if side == 0 else X1
            for ya, za in ((y0 - o, zo), (y1 + o, zo)):
                k.poly([(xb, ya, za - 0.18), (xb, ym, zr - 0.18), (xb, ym, zr), (xb, ya, za)],
                       board(k, boards, BARGE_W, BARGE_D), out, frame="long")
    if k.detail:
        for ya in (y0 - o, y1 + o):
            out = (0, -1, 0) if ya < ym else (0, 1, 0)
            k.poly([(X0, ya, zo - 0.2), (X1, ya, zo - 0.2), (X1, ya, zo), (X0, ya, zo)], board(k, boards, FASCIA_W, FASCIA_D), out)
            gy = ya - 0.08 if ya < ym else ya + 0.08
            k.box(X0, X1, min(ya, gy), max(ya, gy), zo - 0.32, zo - 0.2, k.pid(GUTTER, DARK))
            yw = y0 if ya < ym else y1                                # soffit back to the wall
            k.poly([(X0, ya, zo - 0.03), (X1, ya, zo - 0.03), (X1, yw, zo - 0.03), (X0, yw, zo - 0.03)],
                   board(k, boards, SOFFIT_W, SOFFIT_D), (0, 0, -1), frame="soffit")
        ridge_x(k, X0, X1, ym, zr)
    return zr


def ridge_x(k, x0, x1, y, z):
    """Ridge tiles: a capping along a ridge running in x."""
    rp = k.pid(RIDGE, ROOF)
    k.poly([(x0, y - 0.13, z - 0.06), (x1, y - 0.13, z - 0.06), (x1, y, z + 0.07), (x0, y, z + 0.07)], rp, (0, -1, 1), frame="long")
    k.poly([(x1, y + 0.13, z - 0.06), (x0, y + 0.13, z - 0.06), (x0, y, z + 0.07), (x1, y, z + 0.07)], rp, (0, 1, 1), frame="long")
    for x, out in ((x0, (-1, 0, 0)), (x1, (1, 0, 0))):
        k.poly([(x, y - 0.13, z - 0.06), (x, y + 0.13, z - 0.06), (x, y, z + 0.07)], rp, out, frame="long")


def ridge_y(k, y0, y1, x, z):
    rp = k.pid(RIDGE, ROOF)
    k.poly([(x - 0.13, y1, z - 0.06), (x - 0.13, y0, z - 0.06), (x, y0, z + 0.07), (x, y1, z + 0.07)], rp, (-1, 0, 1), frame="long")
    k.poly([(x + 0.13, y0, z - 0.06), (x + 0.13, y1, z - 0.06), (x, y1, z + 0.07), (x, y0, z + 0.07)], rp, (1, 0, 1), frame="long")
    for y, out in ((y0, (0, -1, 0)), (y1, (0, 1, 0))):
        k.poly([(x - 0.13, y, z - 0.06), (x + 0.13, y, z - 0.06), (x, y, z + 0.07)], rp, out, frame="long")


def hip_ridges(k, hips):
    """HD only: capping along hip lines, the profile of ridge_x (the centre 0.07 up, the sides 0.13 out
    and 0.06 down, which lands them on the slopes). hips: (eaves corner, ridge end) pairs. Each starts
    0.19 m (in plan) up from its corner, so it stays on the roof and inside its outline."""
    rp = RIDGE
    for (c, e) in hips:
        d = vsub(e, c)
        plan_len = math.hypot(d[0], d[1])
        if plan_len < 0.4:
            continue
        pl = (d[0] / plan_len, d[1] / plan_len, 0.0)
        s = (-pl[1], pl[0], 0.0)                         # across the hip, level
        A, B = vadd(c, vmul(d, 0.19 / plan_len)), e
        up, dn = (0.0, 0.0, 0.07), (0.0, 0.0, -0.06)
        ca, cb = vadd(A, up), vadd(B, up)
        side = lambda P, sg: vadd(vadd(P, vmul(s, 0.13 * sg)), dn)
        for sg in (1, -1):
            k.poly([side(A, sg), side(B, sg), cb, ca], rp, vadd(vmul(s, sg), (0, 0, 1)), frame="long")
        k.poly([side(A, 1), side(A, -1), ca], rp, vmul(pl, -1), frame="long")   # the lower end


def gable_roof_y(k, x0, x1, y0, y1, ze, pitch, o=0.3, v=0.25, front_end=True, back_end=False, boards=TRIM):
    """Ridge along y (a gable facing the street), walls x0..x1, eaves at ze, y0 = front."""
    t = math.tan(math.radians(pitch))
    xm = (x0 + x1) / 2
    zr = ze + t * (x1 - x0) / 2
    zo = ze - t * o
    Y0, Y1 = y0 - v, y1 + v
    k.poly([(x0 - o, Y1, zo), (x0 - o, Y0, zo), (xm, Y0, zr), (xm, Y1, zr)], ROOF, (-1, 0, 1))
    k.poly([(x1 + o, Y0, zo), (x1 + o, Y1, zo), (xm, Y1, zr), (xm, Y0, zr)], ROOF, (1, 0, 1))
    for xw, out in ((x0, (-1, 0, 0)), (x1, (1, 0, 0))):                # HD: eave runs (far version too)
        k.eave(out, (xw, Y0, 0.0), (xw, Y1, 0.0), zo - 0.03, zo - 0.32)
    if front_end:
        k.poly([(x0, y0, ze), (x1, y0, ze), (xm, y0, zr)], WALL, (0, -1, 0))
        if k.detail:
            for xa in (x0 - o, x1 + o):
                k.poly([(xa, Y0, zo - 0.18), (xm, Y0, zr - 0.18), (xm, Y0, zr), (xa, Y0, zo)],
                       board(k, boards, BARGE_W, BARGE_D), (0, -1, 0), frame="long")
    if back_end:
        k.poly([(x1, y1, ze), (x0, y1, ze), (xm, y1, zr)], WALL, (0, 1, 0))
    if k.detail:
        for xa in (x0 - o, x1 + o):
            out = (-1, 0, 0) if xa < xm else (1, 0, 0)
            k.poly([(xa, Y0, zo - 0.2), (xa, Y1, zo - 0.2), (xa, Y1, zo), (xa, Y0, zo)], board(k, boards, FASCIA_W, FASCIA_D), out)
            gx = xa - 0.08 if xa < xm else xa + 0.08
            k.box(min(xa, gx), max(xa, gx), Y0, Y1, zo - 0.32, zo - 0.2, k.pid(GUTTER, DARK))
            xw = x0 if xa < xm else x1
            k.poly([(xa, Y0, zo - 0.03), (xa, Y1, zo - 0.03), (xw, Y1, zo - 0.03), (xw, Y0, zo - 0.03)],
                   board(k, boards, SOFFIT_W, SOFFIT_D), (0, 0, -1), frame="soffit")
        ridge_y(k, Y0, Y1, xm, zr)
    return zr


def hip_roof(k, x0, x1, y0, y1, ze, pitch, o=0.3):
    """Hipped roof over the walls x0..x1, y0..y1 (wider than deep), eaves at ze."""
    t = math.tan(math.radians(pitch))
    X0, X1, Y0, Y1 = x0 - o, x1 + o, y0 - o, y1 + o
    zo = ze - t * o
    h = (Y1 - Y0) / 2
    ym = (Y0 + Y1) / 2
    zr = zo + t * h
    r0, r1 = X0 + h, X1 - h
    if r1 < r0:
        r0 = r1 = (X0 + X1) / 2
    k.poly([(X0, Y0, zo), (X1, Y0, zo), (r1, ym, zr), (r0, ym, zr)], ROOF, (0, -1, 1))
    k.poly([(X1, Y1, zo), (X0, Y1, zo), (r0, ym, zr), (r1, ym, zr)], ROOF, (0, 1, 1))
    k.poly([(X0, Y1, zo), (X0, Y0, zo), (r0, ym, zr)], ROOF, (-1, 0, 1))
    k.poly([(X1, Y0, zo), (X1, Y1, zo), (r1, ym, zr)], ROOF, (1, 0, 1))
    # HD: eave runs (far version too): gutters front and back, only the soffit on the hipped ends
    k.eave((0, -1, 0), (X0, y0, 0.0), (X1, y0, 0.0), zo - 0.03, zo - 0.32)
    k.eave((0, 1, 0), (X0, y1, 0.0), (X1, y1, 0.0), zo - 0.03, zo - 0.32)
    k.eave((-1, 0, 0), (x0, Y0, 0.0), (x0, Y1, 0.0), zo - 0.03, zo - 0.03)
    k.eave((1, 0, 0), (x1, Y0, 0.0), (x1, Y1, 0.0), zo - 0.03, zo - 0.03)
    if k.detail:
        fa, gp, sp = k.pid(FASCIA_W, TRIM), k.pid(GUTTER, DARK), k.pid(SOFFIT_W, TRIM)
        k.poly([(X0, Y0, zo - 0.2), (X1, Y0, zo - 0.2), (X1, Y0, zo), (X0, Y0, zo)], fa, (0, -1, 0))
        k.poly([(X1, Y1, zo - 0.2), (X0, Y1, zo - 0.2), (X0, Y1, zo), (X1, Y1, zo)], fa, (0, 1, 0))
        k.poly([(X0, Y1, zo - 0.2), (X0, Y0, zo - 0.2), (X0, Y0, zo), (X0, Y1, zo)], fa, (-1, 0, 0))
        k.poly([(X1, Y0, zo - 0.2), (X1, Y1, zo - 0.2), (X1, Y1, zo), (X1, Y0, zo)], fa, (1, 0, 0))
        k.box(X0, X1, Y0 - 0.08, Y0, zo - 0.32, zo - 0.2, gp)
        k.box(X0, X1, Y1, Y1 + 0.08, zo - 0.32, zo - 0.2, gp)
        zs = zo - 0.03                                                # soffits all round
        k.poly([(X0, Y0, zs), (X1, Y0, zs), (x1, y0, zs), (x0, y0, zs)], sp, (0, 0, -1), frame="soffit")
        k.poly([(X1, Y1, zs), (X0, Y1, zs), (x0, y1, zs), (x1, y1, zs)], sp, (0, 0, -1), frame="soffit")
        k.poly([(X0, Y1, zs), (X0, Y0, zs), (x0, y0, zs), (x0, y1, zs)], sp, (0, 0, -1), frame="soffit")
        k.poly([(X1, Y0, zs), (X1, Y1, zs), (x1, y1, zs), (x1, y0, zs)], sp, (0, 0, -1), frame="soffit")
        if r1 - r0 > 0.2:
            ridge_x(k, r0, r1, ym, zr)
        if k.hd:                                                      # HD: capping down the four hips
            hip_ridges(k, [((X0, Y0, zo), (r0, ym, zr)), ((X1, Y0, zo), (r1, ym, zr)),
                           ((X0, Y1, zo), (r0, ym, zr)), ((X1, Y1, zo), (r1, ym, zr))])
    return zr, (r0, r1, ym)


def soffit(k, x0, x1, y0, y1, ze, o):
    """Underside of the eaves all round (seen from the street)."""
    if not k.detail:
        return
    k.poly([(x0 - o, y0 - o, ze), (x1 + o, y0 - o, ze), (x1, y0, ze), (x0, y0, ze)], k.pid(SOFFIT_W, TRIM), (0, 0, -1),
           frame="soffit")


def chimney(k, x, y, z0, z1, w=0.85, d=0.55, pots=2, part=ACCENT, cap=ACCENT):
    k.box(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z0, z1, part)
    if not k.detail:
        return
    cap_part = k.pid(CHIM_CAP, cap) if cap == ACCENT else cap          # HD: a stone cap stays STONE
    k.box(x - w / 2 - 0.05, x + w / 2 + 0.05, y - d / 2 - 0.05, y + d / 2 + 0.05, z1, z1 + 0.1, cap_part)
    for i in range(pots):
        px = x + (i - (pots - 1) / 2) * (w / max(pots, 1)) * 0.9
        k.box(px - 0.1, px + 0.1, y - 0.1, y + 0.1, z1 + 0.1, z1 + 0.45, POT)


def downpipe(k, x, y, z1, front=True):
    if not k.detail:
        return
    yy = (y - 0.12, y - 0.04) if front else (y + 0.04, y + 0.12)
    k.box(x - 0.04, x + 0.04, yy[0], yy[1], 0.0, z1, k.pid(DOWNPIPE, DARK))


def shell(k, x0, x1, y0, y1, ze, walls="f", plinth=0.3, skip=("-z",)):
    """The main box of a house. The faces named in `walls` (f front, b back, l left end, r right end)
    are WALL faces that draw themselves round their openings (returned by letter); the rest are
    plain box faces. Each wall's u runs from its left end as seen from outside: the front from x0,
    the left end from the back (y1) to the front, the right end from the front (y0) to the back."""
    faces = {}
    sk = list(skip)
    W, D = x1 - x0, y1 - y0
    if "f" in walls:
        faces["f"] = Face(k, (x0, y0, 0.0), (1, 0, 0), (0, -1, 0), W, ze, plinth)
        sk.append("-y")
    if "b" in walls:
        faces["b"] = Face(k, (x1, y1, 0.0), (-1, 0, 0), (0, 1, 0), W, ze, plinth)
        sk.append("+y")
    if "l" in walls:
        faces["l"] = Face(k, (x0, y1, 0.0), (0, -1, 0), (-1, 0, 0), D, ze, plinth)
        sk.append("-x")
    if "r" in walls:
        faces["r"] = Face(k, (x1, y0, 0.0), (0, 1, 0), (1, 0, 0), D, ze, plinth)
        sk.append("+x")
    if k.hd:
        # HD: the other sides (backs, plain sides, hidden party walls) become Faces too, so the eaves
        # band runs under every gutter; no plinth on them, so the wall has the same area as the box face
        for key, o, r, n, w in (("+y", (x1, y1, 0.0), (-1, 0, 0), (0, 1, 0), W),
                                ("-x", (x0, y1, 0.0), (0, -1, 0), (-1, 0, 0), D),
                                ("+x", (x1, y0, 0.0), (0, 1, 0), (1, 0, 0), D)):
            if key not in sk:
                Face(k, o, r, n, w, ze, 0.0)
                sk.append(key)
    k.box(x0, x1, y0, y1, 0.0, ze, WALL, skip=tuple(sk))
    return faces


def block(k, x0, x1, y0, y1, z1, part=WALL, skip=("-z",)):
    k.box(x0, x1, y0, y1, 0.0, z1, part, skip=skip)


def rear_windows(k, x0, x1, y1, floors, n):
    """Simple windows on the back wall (back rows and gardens see these), laid flat on it."""
    f = Face(k, (x1, y1, 0.0), (-1, 0, 0), (0, 1, 0))
    w = x1 - x0
    for z0 in floors:
        for i in range(n):
            f.window(w * (i + 0.5) / n, z0, min(1.2, w / n * 0.55), 1.15, sill=k.detail, transom=False)


def end_face(F, role):
    return F.get("l") if role == "end_left" else F.get("r") if role == "end_right" else None


# ------------------------------------------------------------------------------------- houses
# Each builder returns its card: width, depth, height, doors (house x of each front door), front
# (garden depth the builder keeps in front of it), units, kind, plus anything the builder needs.
# Openings on a wall are given in that wall's u (metres from its left end seen from outside), so
# x = x0 + u on the front.

def terrace_victorian(k, role="mid"):
    """Late-Victorian / Edwardian terrace house: canted bay with a hipped roof, panelled door with a
    fanlight under a stone hood, sash windows with stone heads and sills, a stone string course,
    slate roof, a stack on the party wall."""
    W, D, bay = 5.0, 8.2, 0.7
    x0, x1, y0, y1 = -W / 2, W / 2, bay, bay + D
    ze, pitch = 5.3, 38
    walls = "f" + ("l" if role == "end_left" else "r" if role == "end_right" else "")
    F = shell(k, x0, x1, y0, y1, ze, walls, plinth=0.32)
    zr = gable_roof(k, x0, x1, y0, y1, ze, pitch, o=0.3, v=0.0 if role == "mid" else 0.25,
                    ends=(True, True), barge=(role == "end_left", role == "end_right"))
    f = F["f"]
    ub = f.bay(1.5, 1.45, bay, 2.75, roof_cap=3.05)
    ud = 3.95
    f.door(ud, fanlight=True)
    f.canopy_flat(ud - 0.62, ud + 0.62, 2.72, d=0.42)
    f.band(0.0, W, 3.02, 3.12, STONE)
    f.window(ub, 3.3, 1.25, 1.4, panes=2, sash=True, head="arch", sill_part=STONE)
    f.window(ud, 3.3, 0.75, 1.3, panes=1, sash=True, head="arch", sill_part=STONE)
    side = end_face(F, role)
    if side is not None:
        side.window(D * 0.5, 3.3, 0.7, 1.1, panes=1, sash=True, head="stone", sill_part=STONE)
        side.window(D * 0.3, 0.95, 0.7, 1.1, panes=1, sash=True, head="stone", sill_part=STONE)
        side.band(0.0, D, 3.02, 3.12, STONE)
        chimney(k, x0 + 0.45 if role == "end_left" else x1 - 0.45, y0 + D / 2, ze, zr + 0.75, w=0.9, d=0.7)
    chimney(k, x1 - 0.5 if role != "end_right" else x0 + 0.5, y0 + D / 2, zr - 0.6, zr + 0.75)
    downpipe(k, x1 - 0.12, y0, ze - 0.3)
    rear_windows(k, x0, x1, y1, (0.95, 3.4), 2)
    return dict(kind="terrace", family="victorian", role=role, width=W, depth=y1 + 0.3, height=zr + 1.2,
                doors=[x0 + ud], front=2.4, units=1)


def terrace_postwar(k, role="mid"):
    """1960s-70s terrace: flat front, wide picture windows, a tile-hung band between the floors, a
    flat canopy over the door and its side light, concrete tiles."""
    W, D = 5.4, 8.0
    x0, x1, y0, y1 = -W / 2, W / 2, 0.0, D
    ze, pitch = 5.15, 30
    walls = "f" + ("l" if role == "end_left" else "r" if role == "end_right" else "")
    F = shell(k, x0, x1, y0, y1, ze, walls, plinth=0.25)
    zr = gable_roof(k, x0, x1, y0, y1, ze, pitch, o=0.35, v=0.0 if role == "mid" else 0.25,
                    barge=(role == "end_left", role == "end_right"))
    f = F["f"]
    f.region(0.0, W, 2.3, 3.2, SECOND)
    f.window(1.4, 0.85, 2.3, 1.35, panes=3, reveal=0.08)
    ud = 3.55
    f.door(ud, w=0.9, fanlight=False, glazed=True, reveal=0.1)
    f.window(4.28, 0.9, 0.36, 1.25, panes=1, sill=False, transom=False, reveal=0.08)    # side light
    f.canopy_flat(3.0, W - 0.08, 2.3, d=0.9)
    f.window(1.4, 3.35, 2.3, 1.25, panes=3, reveal=0.08)
    f.window(3.9, 3.45, 0.9, 1.1, panes=1, reveal=0.08)
    side = end_face(F, role)
    if side is not None:
        side.region(0.0, D, 2.3, 3.2, SECOND)
        side.window(D * 0.35, 3.45, 0.6, 1.0, panes=1, reveal=0.08)
        side.window(D * 0.6, 0.95, 0.6, 1.0, panes=1, reveal=0.08)
    else:
        chimney(k, x1 - 0.4, y0 + D / 2, zr - 0.5, zr + 0.6, w=0.6, d=0.5, pots=1)
    downpipe(k, x0 + 0.12, y0, ze - 0.3)
    rear_windows(k, x0, x1, y1, (0.95, 3.4), 2)
    return dict(kind="terrace", family="postwar", role=role, width=W, depth=y1 + 0.35, height=zr + 0.9,
                doors=[x0 + ud], front=3.2, units=1)


def semi_1930s(k):
    """Interwar semi-detached pair: two-storey canted bays at the outer ends, rendered upper floor,
    hipped tiled roof, tiled hoods over the doors near the middle, side doors, stacks on the ridge."""
    hw, D, bay = 6.3, 8.6, 0.75
    x0, x1, y0, y1 = -hw, hw, bay, bay + D
    ze, pitch = 5.45, 40
    F = shell(k, x0, x1, y0, y1, ze, "flr", plinth=0.3)
    zr, (r0, r1, ym) = hip_roof(k, x0, x1, y0, y1, ze, pitch, o=0.32)
    f = F["f"]
    f.region(0.0, 2 * hw, 2.95, ze, SECOND)
    f.band(0.0, 2 * hw, 2.88, 2.98, ACCENT, 0.02)
    for s in (-1, 1):
        f.bay(hw + s * (hw - 2.05), 1.65, bay, ze - 0.12, storeys=2, roof_cap=ze - 0.02, z_floor2=2.95)
        ud = hw + s * 1.3
        f.door(ud, fanlight=True, glazed=True)
        f.canopy_pitched(ud - 0.75, ud + 0.75, 2.75, d=0.8)
        f.window(hw + s * 1.3, 3.5, 0.6, 1.05, panes=1)                     # landing window above the door
        f.window(hw + s * 3.3, 0.95, 0.5, 1.4, panes=1, head="brick")       # small side light by the bay
    for side in (F["l"], F["r"]):
        side.region(0.0, D, 2.95, ze, SECOND)
        side.band(0.0, D, 2.88, 2.98, ACCENT, 0.02)
        side.door(D * 0.42, w=0.85, fanlight=False, glazed=True)
        side.window(D * 0.42, 3.55, 0.6, 1.0, panes=1)
        side.window(D * 0.75, 1.0, 0.9, 1.1, panes=2, head="brick")
    for xs in (r0 + 0.3, r1 - 0.3):
        chimney(k, xs, ym, zr - 0.8, zr + 0.9)
    downpipe(k, 0.0, y0, ze - 0.3)
    rear_windows(k, x0, x1, y1, (0.95, 3.45), 4)
    return dict(kind="semi", family="1930s", role="pair", width=2 * hw + 2 * 2.8, body=2 * hw, depth=y1 + 0.32,
                height=zr + 1.4, doors=[-1.3, 1.3], drives=[[-hw - 2.8, -hw], [hw, hw + 2.8]], front=6.0, units=2)


def semi_1960s(k):
    """1960s semi pair: flat front, wide windows, a tile-hung band, a shared flat canopy, gable roof
    with a stack on the party wall, gable ends with side doors."""
    hw, D = 5.6, 8.0
    x0, x1, y0, y1 = -hw, hw, 0.0, D
    ze, pitch = 5.2, 32
    F = shell(k, x0, x1, y0, y1, ze, "flr", plinth=0.25)
    zr = gable_roof(k, x0, x1, y0, y1, ze, pitch, o=0.35, v=0.3, barge=(True, True))
    f = F["f"]
    f.region(0.0, 2 * hw, 2.35, 3.2, SECOND)
    for s in (-1, 1):
        f.window(hw + s * 3.6, 0.85, 2.4, 1.35, panes=3, reveal=0.08)
        f.door(hw + s * 1.0, w=0.9, fanlight=False, glazed=True, reveal=0.1)
        f.window(hw + s * 3.6, 3.35, 2.4, 1.25, panes=3, reveal=0.08)
        f.window(hw + s * 1.2, 3.45, 0.9, 1.1, panes=1, reveal=0.08)
    f.canopy_flat(hw - 1.75, hw + 1.75, 2.35, d=0.9)
    for side in (F["l"], F["r"]):
        side.region(0.0, D, 2.35, 3.2, SECOND)
        side.door(D * 0.5, w=0.85, fanlight=False, glazed=True, reveal=0.1)
        side.window(D * 0.5, 3.45, 0.6, 1.0, panes=1, reveal=0.08)
    chimney(k, 0.0, y0 + D / 2, zr - 0.5, zr + 0.7, w=0.9, d=0.6, pots=2)
    for xs in (x0 + 0.12, x1 - 0.12):
        downpipe(k, xs, y0, ze - 0.3)
    rear_windows(k, x0, x1, y1, (0.95, 3.4), 4)
    return dict(kind="semi", family="1960s", role="pair", width=2 * hw + 2 * 2.6, body=2 * hw, depth=y1 + 0.35,
                height=zr + 1.0, doors=[-1.0, 1.0], drives=[[-hw - 2.6, -hw], [hw, hw + 2.6]], front=5.5, units=2)


def detached_1990s(k):
    """1990s estate detached: front gable projection, porch on posts, brick soldier heads over the
    windows, brown concrete tiles."""
    W, D, proj = 8.6, 8.4, 1.0
    x0, x1, y0, y1 = -W / 2, W / 2, proj, proj + D
    ze, pitch = 5.2, 35
    F = shell(k, x0, x1, y0, y1, ze, "flr", plinth=0.3)
    zr = gable_roof(k, x0, x1, y0, y1, ze, pitch, o=0.3, v=0.3)
    px0, px1 = x0, x0 + 3.7
    P = shell(k, px0, px1, 0.0, y0 + 0.01, ze, "fl", plinth=0.3, skip=("-z", "+y"))
    gable_roof_y(k, px0, px1, 0.0, y0 + 2.6, ze, 40, o=0.3, v=0.3)
    pf = P["f"]
    pf.window(1.85, 0.9, 1.9, 1.3, panes=3, head="brick")
    pf.window(1.85, 3.4, 1.4, 1.2, panes=2, head="brick")
    pf.band(0.0, 3.7, 2.62, 2.7, ACCENT, 0.015)
    f = F["f"]
    ud = 5.2
    f.door(ud, w=0.95, fanlight=False, glazed=True)
    f.porch_posts(ud - 0.75, ud + 0.75, 2.45, d=1.1)
    f.window(7.3, 0.9, 1.3, 1.3, panes=2, head="brick")
    f.window(ud, 3.45, 0.7, 1.05, panes=1, head="brick")
    f.window(7.3, 3.4, 1.3, 1.2, panes=2, head="brick")
    F["r"].window(D * 0.4, 3.45, 0.7, 1.0, panes=1, head="brick")
    F["r"].door(D * 0.7, w=0.85, fanlight=False, glazed=True)
    F["l"].window(D * 0.4, 1.0, 1.0, 1.1, panes=2, head="brick")
    chimney(k, x1 - 0.5, y0 + D / 2, zr - 0.6, zr + 0.7, w=0.7, d=0.55, pots=1)
    downpipe(k, x1 - 0.12, y0, ze - 0.3)
    rear_windows(k, x0, x1, y1, (0.95, 3.4), 3)
    return dict(kind="detached", family="1990s", role="single", width=W, depth=y1 + 0.3, height=zr + 0.9,
                doors=[x0 + ud], front=6.0, units=1, garage=True)


def detached_villa(k):
    """Edwardian double-fronted villa: bays both sides of a central door under an open porch, stone
    quoins, heads and string course, sash windows, hipped slate roof, stacks at both ends."""
    W, D, bay = 9.4, 8.8, 0.75
    x0, x1, y0, y1 = -W / 2, W / 2, bay, bay + D
    ze, pitch = 5.6, 38
    F = shell(k, x0, x1, y0, y1, ze, "flr", plinth=0.35)
    zr, (r0, r1, ym) = hip_roof(k, x0, x1, y0, y1, ze, pitch, o=0.32)
    f = F["f"]
    for uc in (W / 2 - 2.6, W / 2 + 2.6):
        u = f.bay(uc, 1.6, bay, 2.85, roof_cap=3.2)
        f.window(u, 3.5, 1.3, 1.45, panes=2, sash=True, head="arch", sill_part=STONE)
    f.door(W / 2, fanlight=True)
    f.porch_posts(W / 2 - 0.85, W / 2 + 0.85, 2.85, d=1.2)
    f.window(W / 2, 3.6, 0.8, 1.3, panes=1, sash=True, head="arch", sill_part=STONE)
    f.band(0.0, W, 3.2, 3.32, STONE)
    f.quoins(0.0, ze - 0.3, 1)
    f.quoins(W, ze - 0.3, -1)
    for side in (F["l"], F["r"]):
        side.band(0.0, D, 3.2, 3.32, STONE)
        side.window(D * 0.62, 3.5, 0.9, 1.35, panes=1, sash=True, head="stone", sill_part=STONE)
        side.window(D * 0.62, 0.95, 0.9, 1.45, panes=1, sash=True, head="stone", sill_part=STONE)
    F["l"].quoins(D, ze - 0.3, -1)
    F["r"].quoins(0.0, ze - 0.3, 1)
    for xs in (x0 + 0.5, x1 - 0.5):
        chimney(k, xs, ym, ze - 0.5, zr + 0.9, w=0.9, d=0.65, pots=3)
    downpipe(k, x0 + 0.12, y0, ze - 0.3)
    rear_windows(k, x0, x1, y1, (0.95, 3.5), 3)
    return dict(kind="detached", family="villa", role="single", width=W, depth=y1 + 0.32, height=zr + 1.5,
                doors=[0.0], front=7.0, units=1, garage=False)


def detached_1970s(k):
    """1970s detached: long and low, wide windows, a clad panel on the upper floor, flat canopy."""
    W, D = 10.0, 8.0
    x0, x1, y0, y1 = -W / 2, W / 2, 0.0, D
    ze, pitch = 5.05, 26
    F = shell(k, x0, x1, y0, y1, ze, "flr", plinth=0.25)
    zr = gable_roof(k, x0, x1, y0, y1, ze, pitch, o=0.4, v=0.35)
    f = F["f"]
    f.region(0.0, 3.6, 2.4, ze, SECOND)
    f.window(1.8, 0.8, 2.5, 1.4, panes=3, reveal=0.08)
    ud = 5.15
    f.door(ud, w=0.95, fanlight=False, glazed=True, reveal=0.1)
    f.window(5.95, 0.9, 0.4, 1.3, panes=1, sill=False, transom=False, reveal=0.08)
    f.canopy_flat(4.4, 6.4, 2.35, d=1.0)
    f.window(8.1, 0.85, 1.9, 1.35, panes=2, reveal=0.08)
    f.window(1.8, 3.25, 2.5, 1.2, panes=3, reveal=0.08)
    f.window(5.3, 3.4, 0.9, 1.05, panes=1, reveal=0.08)
    f.window(8.1, 3.25, 1.9, 1.2, panes=2, reveal=0.08)
    F["l"].region(D - 0.0, D, 2.4, ze, SECOND)
    F["l"].window(D * 0.5, 3.4, 0.6, 1.0, panes=1, reveal=0.08)
    F["r"].door(D * 0.6, w=0.85, fanlight=False, glazed=True, reveal=0.1)
    F["r"].window(D * 0.3, 3.4, 0.6, 1.0, panes=1, reveal=0.08)
    chimney(k, x0 + 2.5, y0 + D / 2, zr - 0.5, zr + 0.6, w=0.6, d=0.5, pots=1)
    downpipe(k, x1 - 0.12, y0, ze - 0.3)
    rear_windows(k, x0, x1, y1, (0.95, 3.35), 3)
    return dict(kind="detached", family="1970s", role="single", width=W, depth=y1 + 0.4, height=zr + 0.8,
                doors=[x0 + ud], front=6.5, units=1, garage=True)


def bungalow_hip(k):
    """1930s bungalow: bays either side of a central door under a little porch roof, hipped tiles."""
    W, D, bay = 10.4, 9.0, 0.75
    x0, x1, y0, y1 = -W / 2, W / 2, bay, bay + D
    ze, pitch = 2.75, 33
    F = shell(k, x0, x1, y0, y1, ze, "flr", plinth=0.3)
    zr, (r0, r1, ym) = hip_roof(k, x0, x1, y0, y1, ze, pitch, o=0.35)
    f = F["f"]
    for uc in (W / 2 - 3.0, W / 2 + 3.0):
        f.bay(uc, 1.7, bay, ze - 0.12, roof_cap=ze - 0.02)
    f.door(W / 2, fanlight=False, h=1.95, glazed=True)
    f.canopy_pitched(W / 2 - 0.8, W / 2 + 0.8, 2.2, d=0.9, rise=0.3)
    for side in (F["l"], F["r"]):
        side.window(D * 0.35, 0.95, 1.0, 1.15, panes=2, head="brick")
        side.window(D * 0.75, 1.0, 0.6, 1.0, panes=1)
    chimney(k, (r0 + r1) / 2 + 1.0, ym, zr - 0.8, zr + 0.8)
    downpipe(k, x1 - 0.12, y0, ze - 0.25)
    rear_windows(k, x0, x1, y1, (0.95,), 3)
    return dict(kind="bungalow", family="1930s", role="single", width=W, depth=y1 + 0.35, height=zr + 1.3,
                doors=[0.0], front=6.0, units=1, garage=True)


def bungalow_gable(k):
    """1960s bungalow: front gable wing on one side with a picture window, low gable roof."""
    W, D, proj = 11.0, 8.4, 1.2
    x0, x1, y0, y1 = -W / 2, W / 2, proj, proj + D
    ze, pitch = 2.7, 30
    F = shell(k, x0, x1, y0, y1, ze, "flr", plinth=0.25)
    zr = gable_roof(k, x0, x1, y0, y1, ze, pitch, o=0.4, v=0.35)
    px0, px1 = x1 - 4.2, x1
    P = shell(k, px0, px1, 0.0, y0 + 0.01, ze, "fr", plinth=0.25, skip=("-z", "+y"))
    gable_roof_y(k, px0, px1, 0.0, y0 + 2.9, ze, 30, o=0.35, v=0.35)
    pf = P["f"]
    pf.window(2.1, 0.75, 2.6, 1.4, panes=4, reveal=0.08)
    pf.rect(0.2, 4.0, ze + 0.1, ze + 1.0, 0.015, SECOND)          # boarding in the gable
    f = F["f"]
    f.window(2.4, 0.85, 2.2, 1.3, panes=3, reveal=0.08)
    ud = 5.2
    f.door(ud, w=0.9, fanlight=False, h=1.95, glazed=True, reveal=0.1)
    f.window(5.95, 0.85, 0.4, 1.25, panes=1, sill=False, transom=False, reveal=0.08)
    f.canopy_flat(4.5, 6.5, 2.25, d=0.9)
    F["l"].window(D * 0.4, 0.95, 1.0, 1.1, panes=2, reveal=0.08)
    F["r"].door(D * 0.6, w=0.85, fanlight=False, h=1.95, glazed=True, reveal=0.1)
    chimney(k, x0 + 2.5, y0 + D / 2, zr - 0.5, zr + 0.7, w=0.6, d=0.5, pots=1)
    downpipe(k, x0 + 0.12, y0, ze - 0.25)
    rear_windows(k, x0, x1, y1, (0.95,), 3)
    return dict(kind="bungalow", family="1960s", role="single", width=W, depth=y1 + 0.4, height=zr + 0.9,
                doors=[x0 + ud], front=6.0, units=1, garage=True)


def garage_pitched(k):
    """Single garage, gable to the front, up-and-over door."""
    W, D = 3.1, 5.6
    x0, x1 = -W / 2, W / 2
    ze = 2.3
    F = shell(k, x0, x1, 0.0, D, ze, "fr", plinth=0.2)
    zr = gable_roof_y(k, x0, x1, 0.0, D, ze, 30, o=0.2, v=0.2, back_end=True)
    F["f"].garage_door(0.35, W - 0.35)
    F["r"].window(D * 0.55, 1.1, 0.9, 0.7, panes=1, transom=False, reveal=0.08)
    return dict(kind="garage", family="pitched", role="garage", width=W, depth=D + 0.2, height=zr + 0.1,
                doors=[], front=0.0, units=1)


def garage_flat(k):
    """Single garage with a flat felt roof."""
    W, D, H = 3.0, 5.4, 2.5
    x0, x1 = -W / 2, W / 2
    F = shell(k, x0, x1, 0.0, D, H, "f", plinth=0.2)
    k.box(x0 - 0.05, x1 + 0.05, -0.05, D + 0.05, H, H + 0.2, DARK, skip=("-z",))
    F["f"].garage_door(0.3, W - 0.3)
    return dict(kind="garage", family="flat", role="garage", width=W, depth=D + 0.05, height=H + 0.2,
                doors=[], front=0.0, units=1)


# ------------------------------------------------------------------------------------- cottages
# Village cottages (owner, 20 Nov 2026: "swap the cottage models to something in a similar style to the
# other buildings ... with a few different textures"). They replace the Meshy cottage and take the kit
# finishes, mostly the cottage ones: whitewashed rubble (wall 8), gritstone rubble (9), Cotswold stone
# (6), stone slates (roof 4), slate, red clay tile. Low eaves, steep roofs, small casements under stone
# lintels in deep reveals, stone stacks on the gables, eaves and barge boards painted black.

def gable_window(k, role_side, x, D, z0, w=0.55, h=0.75):
    """A small window laid on a gable end above the eaves (the gable triangle is not cut)."""
    if role_side < 0:
        f = Face(k, (x, D, 0.0), (0, -1, 0), (-1, 0, 0))
    else:
        f = Face(k, (x, 0.0, 0.0), (0, 1, 0), (1, 0, 0))
    f.window(D / 2, z0, w, h, panes=1, transom=False, sill=k.detail, sill_part=STONE)


def dormer(k, xc, w, y0, ze, pitch, h=0.95, dpitch=45.0):
    """A gabled dormer standing on the front slope of a roof (eaves ze at the wall line y0, `pitch`):
    a casement in its face, tile-hung cheeks, its own little gable roof running back into the main roof."""
    t = math.tan(math.radians(pitch))
    yf = y0 + 0.45                               # the face stands a little up the slope
    z_rf = ze + t * (yf - y0)                    # main roof surface at the face
    zb = z_rf - 0.3                              # the box starts inside the roof
    z_sill = z_rf + 0.1
    zt = z_sill + h + 0.2                        # top of the dormer's walls
    yb = y0 + (zt - ze) / t + 0.05               # where its top meets the main roof
    x0d, x1d = xc - w / 2, xc + w / 2
    k.box(x0d, x1d, yf, yb, zb, zt, ROOF, skip=("-y", "-z", "+z", "+y"))    # cheeks
    f = Face(k, (x0d, yf, zb), (1, 0, 0), (0, -1, 0), w, zt - zb)
    f.window(w / 2, z_sill - zb, w - 0.36, h, panes=2, transom=False, reveal=0.1)
    zrd = zt + math.tan(math.radians(dpitch)) * w / 2
    yback = y0 + (zrd - ze) / t + 0.1            # far enough back to be hidden in the main roof
    gable_roof_y(k, x0d, x1d, yf, yback, zt, dpitch, o=0.12, v=0.12, front_end=True, boards=DARK)


def cottage_row(k, role="mid"):
    """A row of two-storey stone cottages, one per model: low eaves, a steep roof, small casements
    under stone lintels in deep reveals, a ledged door under a tiled hood, a stack on each party wall
    and on the gable ends of the row, dressed quoins at the row's corners."""
    W, D = 5.2, 6.0
    x0, x1, y0, y1 = -W / 2, W / 2, 0.0, D
    ze, pitch = 4.2, 42
    walls = "f" + ("l" if role == "end_left" else "r" if role == "end_right" else "")
    F = shell(k, x0, x1, y0, y1, ze, walls, plinth=0.18)
    zr = gable_roof(k, x0, x1, y0, y1, ze, pitch, o=0.22, v=0.0 if role == "mid" else 0.2,
                    barge=(role == "end_left", role == "end_right"), boards=DARK)
    f = F["f"]
    ud = 1.15
    f.door(ud, w=0.85, h=1.95, z0=0.12, fanlight=False, head="stone", reveal=0.22, ledged=True)
    f.canopy_pitched(ud - 0.62, ud + 0.62, 2.32, d=0.55, rise=0.32)
    f.window(3.55, 0.85, 1.15, 1.1, panes=2, transom=False, head="stone", sill_part=STONE, reveal=0.2)
    f.window(3.55, 2.65, 1.0, 0.9, panes=2, transom=False, head="stone", sill_part=STONE, reveal=0.2)
    f.window(ud, 2.75, 0.6, 0.8, panes=1, transom=False, head="stone", sill_part=STONE, reveal=0.2)
    side = end_face(F, role)
    if role == "end_left":
        f.quoins(0.0, ze - 0.15, 1)
        side.quoins(D, ze - 0.15, -1)
        side.window(D * 0.4, 0.95, 0.6, 0.9, panes=1, transom=False, head="stone", sill_part=STONE, reveal=0.2)
        gable_window(k, -1, x0, D, ze + 0.45)
        chimney(k, x0 + 0.35, y0 + D / 2, zr - 1.0, zr + 0.85, w=0.75, d=0.6, pots=2, part=WALL, cap=STONE)
    elif role == "end_right":
        f.quoins(W, ze - 0.15, -1)
        side.quoins(0.0, ze - 0.15, 1)
        side.window(D * 0.6, 0.95, 0.6, 0.9, panes=1, transom=False, head="stone", sill_part=STONE, reveal=0.2)
        gable_window(k, 1, x1, D, ze + 0.45)
        chimney(k, x1 - 0.35, y0 + D / 2, zr - 1.0, zr + 0.85, w=0.75, d=0.6, pots=2, part=WALL, cap=STONE)
    if role != "end_right":
        chimney(k, x1, y0 + D / 2, zr - 0.6, zr + 0.8, w=0.6, d=0.55, pots=2, part=WALL, cap=STONE)   # on the party wall
        downpipe(k, x1 - 0.1, y0, ze - 0.25)
    rear_windows(k, x0, x1, y1, (0.9, 2.65), 1)
    return dict(kind="cottage", family="cottage_row", role=role, width=W, depth=y1 + 0.22, height=zr + 1.3,
                doors=[x0 + ud], front=0.8, units=1)


def cottage_double(k):
    """A double-fronted two-storey stone cottage: central door under a tiled hood, a window either side
    and three small ones close under the eaves, quoins at every corner, stacks on both gables."""
    W, D = 8.2, 6.2
    x0, x1, y0, y1 = -W / 2, W / 2, 0.0, D
    ze, pitch = 4.4, 40
    F = shell(k, x0, x1, y0, y1, ze, "flr", plinth=0.18)
    zr = gable_roof(k, x0, x1, y0, y1, ze, pitch, o=0.25, v=0.25, boards=DARK)
    f = F["f"]
    f.door(W / 2, w=0.9, h=2.0, z0=0.14, fanlight=False, head="stone", reveal=0.24, ledged=True)
    f.canopy_pitched(W / 2 - 0.75, W / 2 + 0.75, 2.42, d=0.7, rise=0.38)
    for u in (1.9, W - 1.9):
        f.window(u, 0.8, 1.3, 1.2, panes=2, head="stone", sill_part=STONE, reveal=0.22)
        f.window(u, 2.72, 1.1, 0.95, panes=2, transom=False, head="stone", sill_part=STONE, reveal=0.22)
    f.window(W / 2, 2.8, 0.65, 0.85, panes=1, transom=False, head="stone", sill_part=STONE, reveal=0.22)
    f.quoins(0.0, ze - 0.15, 1)
    f.quoins(W, ze - 0.15, -1)
    F["l"].quoins(D, ze - 0.15, -1)
    F["r"].quoins(0.0, ze - 0.15, 1)
    F["l"].window(D * 0.45, 0.95, 0.6, 0.9, panes=1, transom=False, head="stone", sill_part=STONE, reveal=0.22)
    F["r"].door(D * 0.62, w=0.8, h=1.9, fanlight=False, head="stone", reveal=0.22, ledged=True)
    gable_window(k, -1, x0, D, ze + 0.5)
    gable_window(k, 1, x1, D, ze + 0.5)
    for xs in (x0 + 0.35, x1 - 0.35):
        chimney(k, xs, y0 + D / 2, zr - 1.0, zr + 0.85, w=0.8, d=0.6, pots=2, part=WALL, cap=STONE)
    for xs in (x0 + 0.12, x1 - 0.12):
        downpipe(k, xs, y0, ze - 0.25)
    rear_windows(k, x0, x1, y1, (0.9, 2.72), 2)
    return dict(kind="cottage", family="cottage_double", role="single", width=W, depth=y1 + 0.25,
                height=zr + 1.3, doors=[0.0], front=1.8, units=1, garage=False)


def cottage_dormer(k):
    """A one-and-a-half storey cottage: the upstairs rooms in a steep roof lit by two gabled dormers,
    a door under an open porch between two ground-floor windows, stacks on both gables."""
    W, D = 8.6, 6.6
    x0, x1, y0, y1 = -W / 2, W / 2, 0.0, D
    ze, pitch = 2.85, 47
    F = shell(k, x0, x1, y0, y1, ze, "flr", plinth=0.18)
    zr = gable_roof(k, x0, x1, y0, y1, ze, pitch, o=0.25, v=0.25, boards=DARK)
    f = F["f"]
    f.door(W / 2, w=0.9, h=1.85, z0=0.12, fanlight=False, reveal=0.22, ledged=True)
    f.porch_posts(W / 2 - 0.85, W / 2 + 0.85, 2.05, d=1.1, rise=0.4)
    for u in (1.8, W - 1.8):
        f.window(u, 0.8, 1.3, 1.15, panes=2, head="stone", sill_part=STONE, reveal=0.22)
        dormer(k, x0 + u, 1.45, y0, ze, pitch)
    F["l"].window(D * 0.45, 0.9, 0.6, 0.9, panes=1, transom=False, head="stone", sill_part=STONE, reveal=0.22)
    F["r"].door(D * 0.62, w=0.8, h=1.85, fanlight=False, reveal=0.22, ledged=True)
    gable_window(k, -1, x0, D, ze + 0.6, w=0.6, h=0.85)
    gable_window(k, 1, x1, D, ze + 0.6, w=0.6, h=0.85)
    for xs in (x0 + 0.35, x1 - 0.35):
        chimney(k, xs, y0 + D / 2, zr - 1.0, zr + 0.85, w=0.8, d=0.6, pots=2, part=WALL, cap=STONE)
    downpipe(k, x1 - 0.12, y0, ze - 0.25)
    rear_windows(k, x0, x1, y1, (0.9,), 3)
    return dict(kind="cottage", family="cottage_dormer", role="single", width=W, depth=y1 + 0.25,
                height=zr + 1.3, doors=[0.0], front=3.0, units=1, garage=False)


MODELS = {
    "kit_terrace_victorian": lambda k: terrace_victorian(k, "mid"),
    "kit_terrace_victorian_end_l": lambda k: terrace_victorian(k, "end_left"),
    "kit_terrace_victorian_end_r": lambda k: terrace_victorian(k, "end_right"),
    "kit_terrace_postwar": lambda k: terrace_postwar(k, "mid"),
    "kit_terrace_postwar_end_l": lambda k: terrace_postwar(k, "end_left"),
    "kit_terrace_postwar_end_r": lambda k: terrace_postwar(k, "end_right"),
    "kit_semi_1930s": semi_1930s,
    "kit_semi_1960s": semi_1960s,
    "kit_detached_1990s": detached_1990s,
    "kit_detached_villa": detached_villa,
    "kit_detached_1970s": detached_1970s,
    "kit_bungalow_hip": bungalow_hip,
    "kit_bungalow_gable": bungalow_gable,
    "kit_garage_pitched": garage_pitched,
    "kit_garage_flat": garage_flat,
    "kit_cottage_row": lambda k: cottage_row(k, "mid"),
    "kit_cottage_row_end_l": lambda k: cottage_row(k, "end_left"),
    "kit_cottage_row_end_r": lambda k: cottage_row(k, "end_right"),
    "kit_cottage_double": cottage_double,
    "kit_cottage_dormer": cottage_dormer,
}

# Default finishes per family (the game varies them per house; these are just the most typical).
FAMILY_FINISHES = {
    "victorian": {"walls": [0, 1, 2, 4], "roofs": [2], "second": [0]},
    "postwar": {"walls": [0, 2, 3], "roofs": [1, 3], "second": [8, 9, 11, 4]},
    "1930s": {"walls": [0, 1, 2], "roofs": [0, 1], "second": [3, 5, 4]},
    "1960s": {"walls": [0, 2, 7], "roofs": [1, 3], "second": [8, 9, 4, 11]},
    "1990s": {"walls": [0, 2, 6], "roofs": [1, 3], "second": [3]},
    "villa": {"walls": [0, 1, 6, 4], "roofs": [2], "second": [3]},
    "1970s": {"walls": [0, 2, 1], "roofs": [1, 3], "second": [9, 8, 4]},
    "pitched": {"walls": [0, 2, 3], "roofs": [1, 3]},
    "flat": {"walls": [0, 2, 3], "roofs": [3]},
    "cottage_row": {"walls": [9, 8, 6, 9, 8, 4], "roofs": [4, 2, 0, 4], "second": [3]},
    "cottage_double": {"walls": [9, 6, 8, 9, 1], "roofs": [4, 2, 4, 0], "second": [3]},
    "cottage_dormer": {"walls": [8, 4, 6, 9, 3], "roofs": [2, 4, 0], "second": [3]},
}


# ---------------------------------------------------------------------------------- Blender I/O
def local_uv(pts, n, t, b, fr, name):
    """HD UV2 of one polygon (spec A.2 step 2): x = W + 0.002 + 0.996 fu and, as Godot reads it,
    y = H + 0.002 + 0.996 fv (Blender's v is stored as 1 - that: the glTF exporter flips v), with W, H
    the polygon's extent along t / b in whole centimetres (1-2047) and fu, fv 0-1 across it. The frame
    is the UV0 one (t, b), the longest edge for "long" (b turned to point up), or the soffit's own."""
    if fr == "long":
        m = len(pts)
        i = max(range(m), key=lambda i: vdot(vsub(pts[(i + 1) % m], pts[i]), vsub(pts[(i + 1) % m], pts[i])))
        t = vnorm(vsub(pts[(i + 1) % m], pts[i]))
        b = vcross(n, t)
        if b[2] < -1e-6 or (abs(b[2]) <= 1e-6 and max(b, key=abs) < 0):
            t, b = vmul(t, -1), vmul(b, -1)
    elif fr is not None:
        t, b = fr
    us = [vdot(p, t) for p in pts]
    vs = [vdot(p, b) for p in pts]
    u0, v0 = min(us), min(vs)
    wu, wv = max(us) - u0, max(vs) - v0
    assert wu * 100 <= UV2_MAX_CM + 0.5 and wv * 100 <= UV2_MAX_CM + 0.5, \
        "%s: a polygon %.2f x %.2f m is too big for UV2 (20.47 m)" % (name, wu, wv)
    W = min(max(int(round(wu * 100)), 1), UV2_MAX_CM)
    H = min(max(int(round(wv * 100)), 1), UV2_MAX_CM)
    out = []
    for u, v in zip(us, vs):
        fu = (u - u0) / wu if wu > 1e-9 else 0.0
        fv = (v - v0) / wv if wv > 1e-9 else 0.0
        out.append((W + 0.002 + 0.996 * fu, 1.0 - (H + 0.002 + 0.996 * fv)))
    return out


def to_object(kit, name):
    kit.finish()
    verts, faces, uvs, uv2s = [], [], [], []
    for pts, part, fr in kit.polys:
        n = vnorm(vcross(vsub(pts[1], pts[0]), vsub(pts[2], pts[0])))
        if abs(n[2]) > 0.999:
            t = (1.0, 0.0, 0.0)
        else:
            t = vnorm(vcross((0.0, 0.0, 1.0), n))
        b = vcross(n, t)
        idx = []
        bay = isinstance(fr, tuple) and fr[0] == "bay"     # HD bay glass: u from the bay's key (Face.bay)
        u_min = min(vdot(p, t) for p in pts)
        for p in pts:
            idx.append(len(verts))
            verts.append(p)
            u = fr[1] + vdot(p, t) - u_min if bay else vdot(p, t)
            uvs.append((u + PART_STRIDE * part, vdot(p, b)))
        faces.append(idx)
        if kit.hd:
            uv2s.extend(local_uv(pts, n, t, b, None if bay else fr, name))
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    uv = mesh.uv_layers.new(name="UVMap")
    for poly in mesh.polygons:
        poly.use_smooth = False
        for li in poly.loop_indices:
            vi = mesh.loops[li].vertex_index
            uv.data[li].uv = uvs[vi]
    if kit.hd:                                     # TEXCOORD_1, the only extra layer (a third = CUSTOM0)
        uv2 = mesh.uv_layers.new(name="Local")
        for poly in mesh.polygons:
            for li in poly.loop_indices:
                uv2.data[li].uv = uv2s[mesh.loops[li].vertex_index]
        mesh.uv_layers.active_index = 0
        uv.active_render = True
    mat = bpy.data.materials.get("house_kit") or bpy.data.materials.new("house_kit")
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj, len(faces)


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


def tri_count(obj):
    return sum(len(p.vertices) - 2 for p in obj.data.polygons)


def plain_triangles(build, detail):
    """Triangles of the plain (non-HD) build, for an HD build's house.json (which stays identical)."""
    k = Kit(detail=detail)
    build(k)
    k.finish()
    return sum(len(pts) - 2 for pts, _, _ in k.polys)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = argv[argv.index("--out") + 1] if "--out" in argv else os.path.join(os.getcwd(), "house_kit_out")
    only = set(argv[argv.index("--only") + 1].split(",")) if "--only" in argv else None
    hd = "--hd2d" in argv           # HD-2D fork build: for assets/models_hd2d only
    bpy.ops.wm.read_factory_settings(use_empty=True)
    summary = []
    for name, build in MODELS.items():
        if only and name not in only:
            continue
        near = Kit(detail=True, hd=hd)
        card = build(near)
        far = Kit(detail=False, hd=hd)
        build(far)
        obj, _ = to_object(near, name)
        fobj, _ = to_object(far, name + "_far")
        folder = os.path.join(out, name)
        export(obj, os.path.join(folder, name + ".glb"))
        export(fobj, os.path.join(folder, "lod", "far.glb"))
        tris, far_tris = tri_count(obj), tri_count(fobj)
        if hd:   # house.json as the plain build writes it; the HD figures go in hd2d.json
            card.update(name=name, kit=True, triangles=plain_triangles(build, True),
                        far_triangles=plain_triangles(build, False))
        else:
            card.update(name=name, kit=True, triangles=tris, far_triangles=far_tris)
        card.update(parts=PART_NAMES, finishes=FAMILY_FINISHES.get(card["family"], {}),
                    source="tools/blender/house_kit.py")
        for key in ("width", "depth", "height", "front"):
            card[key] = round(float(card[key]), 3)
        with open(os.path.join(folder, "house.json"), "w", encoding="utf-8") as f:
            json.dump(card, f, indent=1)
        if hd:
            with open(os.path.join(folder, "hd2d.json"), "w", encoding="utf-8") as f:
                json.dump(dict(name=name, triangles=tris, far_triangles=far_tris, parts=HD_PART_NAMES,
                               base=HD_BASE, eaves_band=EAVES_BAND, sill_band=SILL_BAND,
                               uv2="TEXCOORD_1: x = W + 0.002 + 0.996 fu, y = H + 0.002 + 0.996 fv (W, H in cm)",
                               source="tools/blender/house_kit.py --hd2d"), f, indent=1)
        summary.append("%-30s %-9s %5.1f x %5.1f x %4.1f m  %5d tris (far %d)" % (
            name, card["kind"], card["width"], card["depth"], card["height"], tris, far_tris))
        bpy.data.objects.remove(obj)
        bpy.data.objects.remove(fobj)
    print("HOUSE_KIT done%s:\n" % (" (HD-2D)" if hd else "") + "\n".join(summary))


main()
