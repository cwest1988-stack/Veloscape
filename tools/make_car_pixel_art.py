"""Veloscape HD-2D: voxel pixel-art parked cars (owner, 29-30 Nov 2026: "better pixel cars on drives", then a 360
turnaround GIF of the car they want and three stills of more vehicles to add).

Writes assets/models_hd2d/cars/cars.png (one atlas) and cars.json (each car a near and a far mesh: positions, normals,
uvs, flat triangles, clockwise for Godot).

    .venv\\Scripts\\python.exe -I tools\\make_car_pixel_art.py [--out <dir>]

How a car is made (same method for all, so they match the owner's voxel references):
  * the car is drawn as pixel art in four orthographic views (side, front, rear, top) at PPM texels per metre
    (27 = 3.7 cm, measured off the owner's GIF: ~109 px per metre on the frames, voxel steps ~4 px);
  * its body is a stack of profiles along z (sill with wheel arches, belt line, bonnet, windscreen, roof, rear
    screen / boot, plan-view rounding, tumblehome) filled with cubes of exactly one texel (near) or 4 texels (far);
  * the exposed cube faces are merged into rectangles (greedy, per part) and every face takes its colours from the
    view it faces, so one cube face = one painted texel. Wheels are drums of cubes with a drawn wheel face; mirrors,
    roof fin and spoiler lip are cubes too.
Paint is grey in the atlas with alpha 1 (alpha 0 = not paint); the game multiplies it by each car's paint colour.
Car frame: nose to +Z, x across, y up, wheels on y 0, centred. No makes, real badges or registrations: emblems are
small plain shapes, plates carry unreadable marks.

Kinds: sport (the owner's GIF car: matt dark grey, copper accents), hatch (the same body, silver / black trim),
ev (the owner's light-blue electric coupe-crossover still), suv (the owner's teal compact SUV still), van (the
owner's silver panel-van still), estate and saloon (modern bodies in the same style).
"""
import argparse, json, math, os
import numpy as np
from PIL import Image

PPM = 27                        # texels (= voxels) per metre, measured off the owner's GIF
BLOCK = 256
ATLAS_W, ATLAS_H = 512, 1024
YMAX = 2.1                      # side / front / rear views: row 0 = 2.1 m up
FV_Y = 72                       # front / rear views start this many rows down the car's block

PAINT_BASE = 0.62
GLASS_A = 128                   # atlas alpha for glass (1 = paint, 0 = anything else): the shader flattens its light
P_HI, P_MID, P_LO, P_LINE = 0.76, PAINT_BASE, 0.52, 0.34

UNDER = (14, 14, 16)
TRIM = (20, 20, 22)
PLASTIC = (30, 31, 33)
PLASTIC_HI = (48, 49, 52)
TYRE = (24, 24, 26)
TYRE_HI = (40, 40, 42)
HEAD = (226, 226, 214)
HEAD_LO = (130, 134, 140)
LED = (242, 246, 248)
TAIL = (150, 16, 14)
TAIL_HI = (210, 44, 36)
AMBER = (224, 130, 20)
PLATE_W = (232, 232, 226)
PLATE_Y = (238, 196, 24)
PLATE_INK = (40, 40, 40)
COPPER = (150, 96, 62)          # off the GIF: sill line (86, 60, 49) in shade, rims lit up to ~(190, 130, 90)
COPPER_HI = (196, 136, 92)
COPPER_LO = (100, 64, 42)
SILVER = (150, 152, 156)
SILVER_HI = (198, 200, 204)
SILVER_LO = (92, 94, 98)
CHROME = (176, 178, 182)
HONEY = (16, 16, 18)
HONEY_HI = (40, 40, 44)
# glass, measured off the references: tinted mid grey with light patches (sky / seats seen through), dark interior
GLASS_PAL = {
    "light": dict(base=(70, 72, 78), lo=(42, 42, 46), sky=(178, 180, 184), sky2=(130, 132, 138)),   # GIF car
    "dark": dict(base=(58, 60, 66), lo=(36, 37, 41), sky=(150, 152, 158), sky2=(104, 106, 112)),    # EV / SUV / van
}

# ---------------------------------------------------------------------------- the cars
# Profiles are (z, y) lists, z from the nose (+) to the tail (-). belt = top of the lower body (nose, bonnet, the
# shoulder under the side glass, boot / tail); roof = top of the cabin, from the windscreen base (zA) over the roof to
# the rear screen base (zC). screen = (zA2, zR): windscreen top and roof end, for the painting.
SPORT = dict(
    L=4.37, W=1.80, H=1.45, r=0.355, wf=1.22, wr=-1.48, clear=0.20, nose=0.80, bonnet=1.00,
    belt=[(2.185, 0.74), (2.13, 0.82), (2.02, 0.88), (1.70, 0.94), (0.80, 1.00), (-1.55, 1.03), (-1.96, 1.04),
          (-2.12, 1.01), (-2.185, 0.93)],
    roof=[(0.80, 1.00), (0.40, 1.24), (0.02, 1.43), (-0.30, 1.46), (-1.25, 1.45), (-1.62, 1.40), (-1.70, 1.33),
          (-1.96, 1.04)],
    screen=(0.02, -1.66), tumble=0.17, nose_r=0.48, nose_drop=0.22, flare=0.025, tail_r=0.30, arch_gap=0.03, wheel_out=0.010, tail_top=1.05,
    doors=5, cw=0.26, glass="light", style="sport", wheel="copper", accent="copper", spoiler=True, fin=True,
    head_h=0.06)
CARS = {
    "sport": dict(SPORT),
    "hatch": dict(SPORT, accent="silver", wheel="silver", style="hatch", glass="dark"),
    # the owner's still: light-blue electric coupe-crossover, fastback roof, light bar, black lower trim and arches
    "ev": dict(
        L=4.62, W=1.86, H=1.56, r=0.37, wf=1.42, wr=-1.40, clear=0.24, nose=0.70, bonnet=1.03,
        belt=[(2.31, 0.62), (2.27, 0.72), (2.19, 0.80), (2.02, 0.87), (1.70, 0.94), (1.30, 0.995), (1.02, 1.03),
              (-1.70, 1.08), (-2.15, 1.07),
              (-2.27, 1.00), (-2.31, 0.92)],
        roof=[(1.02, 1.03), (0.62, 1.30), (0.20, 1.53), (-0.30, 1.56), (-1.05, 1.50), (-1.65, 1.36), (-2.00, 1.20),
              (-2.15, 1.07)],
        screen=(0.20, -1.95), tumble=0.18, nose_r=0.52, nose_drop=0.24, flare=0.025, tail_r=0.32, arch_gap=0.035, wheel_out=0.010,
        tail_top=1.08, doors=5, cw=0.22, glass="dark", style="ev", wheel="twotone", accent="silver", clad=True,
        flush=True, head_h=0.03),
    # the owner's still: teal compact SUV, upright, short bonnet, black cladding, silver alloys, chrome-ish grille
    "suv": dict(
        L=4.26, W=1.80, H=1.62, r=0.365, wf=1.33, wr=-1.31, clear=0.28, nose=0.88, bonnet=1.07,
        belt=[(2.13, 0.84), (2.07, 0.92), (1.95, 0.98), (1.15, 1.05), (-1.75, 1.09), (-2.04, 1.10), (-2.13, 1.02)],
        roof=[(1.15, 1.05), (0.80, 1.32), (0.48, 1.59), (0.20, 1.62), (-1.62, 1.61), (-1.86, 1.56), (-2.04, 1.13)],
        screen=(0.48, -1.82), tumble=0.15, nose_r=0.36, tail_r=0.22, arch_gap=0.035, wheel_out=0.010, tail_top=1.13,
        doors=5, cw=0.20, glass="dark", style="suv", wheel="silver", accent="silver", clad=True, rails=False,
        head_h=0.06),
    # the owner's still: silver medium panel van, tall boxy body, sliding door, big grille, chunky bumper, steel wheels
    "van": dict(
        L=4.98, W=1.99, H=2.02, r=0.36, wf=1.76, wr=-1.55, clear=0.28, nose=1.04, bonnet=1.22,
        belt=[(2.49, 1.00), (2.43, 1.08), (2.25, 1.14), (1.72, 1.22), (-2.49, 1.20)],
        roof=[(1.72, 1.22), (1.40, 1.50), (1.02, 1.88), (0.85, 1.98), (0.70, 2.02), (-2.40, 2.02), (-2.47, 1.98),
              (-2.49, 1.14)],
        screen=(1.02, -2.40), tumble=0.08, nose_r=0.30, tail_r=0.10, arch_gap=0.04, wheel_out=0.015, tail_top=1.20,
        doors=2, cw=0.0, glass="dark", style="van", wheel="steel", accent="silver", van=True, head_h=0.20,
        bumper_clad=True),
    # modern estate and saloon in the same style (slim LED lamps, black trim, silver alloys)
    "estate": dict(
        L=4.68, W=1.83, H=1.48, r=0.35, wf=1.42, wr=-1.36, clear=0.21, nose=0.78, bonnet=0.98,
        belt=[(2.34, 0.72), (2.28, 0.80), (2.15, 0.87), (1.80, 0.93), (0.98, 0.99), (-1.90, 1.05), (-2.26, 1.04),
              (-2.34, 0.96)],
        roof=[(0.98, 0.99), (0.55, 1.24), (0.15, 1.45), (-0.30, 1.48), (-1.95, 1.43), (-2.18, 1.36), (-2.26, 1.04)],
        screen=(0.15, -2.14), tumble=0.17, nose_r=0.42, tail_r=0.24, arch_gap=0.035, wheel_out=0.010, tail_top=1.04,
        doors=5, cw=0.16, glass="dark", style="estate", wheel="silver", accent="silver", rails=True, head_h=0.05),
    "saloon": dict(
        L=4.76, W=1.84, H=1.45, r=0.35, wf=1.46, wr=-1.40, clear=0.21, nose=0.77, bonnet=0.97,
        belt=[(2.38, 0.71), (2.32, 0.79), (2.19, 0.86), (1.85, 0.92), (1.08, 0.98), (-1.55, 1.03), (-2.20, 1.02),
              (-2.34, 0.97), (-2.38, 0.90)],
        roof=[(1.08, 0.98), (0.62, 1.23), (0.20, 1.43), (-0.25, 1.45), (-0.95, 1.41), (-1.30, 1.28), (-1.55, 1.03)],
        screen=(0.20, -1.12), tumble=0.17, nose_r=0.42, tail_r=0.26, arch_gap=0.035, wheel_out=0.010, tail_top=1.02,
        doors=4, cw=0.18, glass="dark", style="saloon", wheel="silver", accent="silver", boot=True, head_h=0.05),
}
ORDER = ["sport", "hatch", "ev", "suv", "van", "estate", "saloon"]
BLOCK_AT = {k: ((i % 2) * 256, (i // 2) * 256) for i, k in enumerate(ORDER)}
CELL = {"tyre": (40, 220, 8), "under": (52, 220, 8), "paint": (64, 220, 8), "trim": (76, 220, 8),
        "mglass": (88, 220, 8), "plastic": (100, 220, 8), "accent": (112, 220, 8)}
WHEEL_CELL = (0, 208, 32)


def interp(z, pts):
    pts = sorted(pts)
    return float(np.interp(z, [p[0] for p in pts], [p[1] for p in pts]))


class Car:
    def __init__(self, kind, c):
        self.kind, self.c = kind, c
        self.L, self.W, self.H, self.r = c["L"], c["W"], c["H"], c["r"]
        self.zn, self.zt = self.L / 2, -self.L / 2
        self.ra = self.r + c.get("arch_gap", 0.05)
        roof = sorted(c["roof"])
        self.zC, self.zA = roof[0][0], roof[-1][0]
        self.zA2, self.zR = c["screen"]
        self.gp = GLASS_PAL[c.get("glass", "dark")]

    # ---- profile
    def half_w(self, z):
        w = self.W / 2
        for end, cr, drop in ((self.zn, self.c["nose_r"], self.c.get("nose_drop", 0.15)), (self.zt, self.c["tail_r"], 0.10)):
            d = cr - abs(end - z)
            if d > 0:
                t = d / cr
                w -= drop * (1 - math.sqrt(max(0.0, 1 - t * t)))
        return w

    def flare(self, z):
        """Wheel-arch haunches: the lower body a little wider round each wheel."""
        f = 0.0
        for wz in (self.c["wf"], self.c["wr"]):
            d = abs(z - wz) / (self.ra + 0.18)
            if d < 1.0:
                f = max(f, self.c.get("flare", 0.02) * (1 - d * d))
        return f

    def y_bottom(self, z):
        c = self.c
        y = c["clear"]
        for end, reach in ((self.zn, 0.30), (self.zt, 0.22)):
            d = reach - abs(end - z)
            if d > 0:
                y += d * 0.35
        for wz in (c["wf"], c["wr"]):
            dz = z - wz
            if abs(dz) < self.ra:
                y = max(y, self.r + math.sqrt(self.ra ** 2 - dz ** 2))
        return y

    def y_belt(self, z):
        return interp(z, self.c["belt"])

    def y_roof(self, z):
        if z >= self.zA or z <= self.zC:
            return self.y_belt(z)
        return interp(z, self.c["roof"])

    def roof_w(self, z):
        return self.half_w(z) - self.c["tumble"]

    # ---- shared painting helpers
    def _paint(self, tone):
        g = int(round(tone * 255))
        return (g, g, g, 255)

    def _acc(self, lvl=0):
        if self.c.get("accent") == "copper":
            return (COPPER_HI if lvl > 0 else COPPER_LO if lvl < 0 else COPPER) + (0,)
        return (SILVER_HI if lvl > 0 else SILVER_LO if lvl < 0 else SILVER) + (0,)

    def _glass(self, a, t, side=True):
        """Glass: tinted base, its upper part lighter (sky / the far window seen through), a few interior shapes."""
        g = self.gp
        if not side:                                  # screens seen face on: plain, with a soft light top band
            return (*(g["sky2"] if t > 0.55 else g["base"]), GLASS_A)
        if t > 0.48:
            return (*g["sky"], GLASS_A)
        if t > 0.22:
            return (*g["sky2"], GLASS_A)
        return (*g["base"], GLASS_A)

    def _plate(self, x, dy, base):
        ix = int(math.floor((x + 0.26) * PPM))
        iy = int(math.floor(dy * PPM))
        n = int(0.52 * PPM)
        if ix <= 0 or ix >= n:
            return (*PLATE_INK, 0)
        if iy == 1 and ix % 2 == 1 and ix not in (n // 2 - 1, n // 2 + 1) and (ix * 7) % 5 != 0:
            return (*PLATE_INK, 0)
        return (*base, 0)

    # ---- side view
    def side_view(self):
        nx = int(math.ceil(self.L * PPM))
        ny = int(YMAX * PPM)
        img = np.zeros((ny, nx, 4), np.uint8)
        for j in range(ny):
            y = YMAX - (j + 0.5) / PPM
            for i in range(nx):
                img[j, i] = self._side_px(self.zt + (i + 0.5) / PPM, y)
        return img

    def _doors(self):
        c = self.c
        if c.get("van"):
            b = self.zA - 0.95
            return dict(front=self.zA + 0.10, b=b, rear=None, slide=(b - 0.05, b - 1.10))
        b = self.zA - (1.02 if c["doors"] >= 4 else 1.18)
        return dict(front=self.zA + 0.06, b=b, rear=(b - 0.92) if c["doors"] >= 4 else None, slide=None)

    def _side_px(self, z, y):
        c = self.c
        px = 1.0 / PPM
        yb, ybelt, yr = self.y_bottom(z), self.y_belt(z), self.y_roof(z)
        if y < yb - 0.5 * px or y > yr + 0.5 * px:
            return (*UNDER, 0)
        for wz in (c["wf"], c["wr"]):
            d = math.hypot(z - wz, y - self.r)
            if y > self.r - 0.08 and d < self.ra + (3.2 if c.get("clad") else 1.3) * px:
                return (*(PLASTIC if c.get("clad") else TRIM), 0)
        if y <= ybelt + 0.5 * px:
            return self._lower_px(z, y, yb, ybelt)
        return self._glass_px(z, y, ybelt, yr)

    def _lower_px(self, z, y, yb, ybelt):
        c = self.c
        px = 1.0 / PPM
        zn, zt = self.zn, self.zt
        d = self._doors()
        n = c["nose"]
        tt = c["tail_top"]
        sill = yb + (0.15 if c.get("clad") else 0.07)
        if c.get("bumper_clad"):
            if (z > zn - 0.26 or z < zt + 0.16) and y < yb + 0.30:
                return (*(PLASTIC_HI if y > yb + 0.27 else PLASTIC), 0)
            sill = yb + 0.10
        if c.get("accent") == "copper" and c["wr"] + self.ra < z < c["wf"] - self.ra and sill - 0.01 <= y < sill + 0.04:
            return self._acc(1 if y >= sill + 0.015 else 0)                # the GIF's copper line over the sill
        if y < sill:
            return (*(PLASTIC if c.get("clad") or c.get("bumper_clad") else TRIM), 0)
        # lamps wrapping round the corners
        hh = c.get("head_h", 0.06)
        if z > zn - 0.22 and n - 0.02 - hh < y < n - 0.015:
            return (*(LED if c["style"] != "van" else HEAD), 0)
        if z < zt + 0.12 and tt - 0.20 < y < tt - 0.07 and c["style"] != "van":
            return (*(TAIL_HI if y > tt - 0.12 else TAIL), 0)
        if c["style"] == "van" and z < zt + 0.06 and yb + 0.35 < y < tt - 0.05:
            return (*(TAIL if y > yb + 0.55 else AMBER), 0)
        # bumper lines
        if abs(z - (zn - 0.30)) < 0.5 * px and y < n - 0.12:
            return self._paint(P_LINE)
        if abs(z - (zt + 0.20)) < 0.5 * px and y < tt - 0.36:
            return self._paint(P_LINE)
        # door shut lines, handles
        for zl in (d["front"], d["b"], d["rear"]):
            if zl is not None and abs(z - zl) < 0.5 * px and y > sill:
                return self._paint(P_LINE)
        if d["slide"]:
            s0, s1 = d["slide"]
            if (abs(z - s0) < 0.5 * px or abs(z - s1) < 0.5 * px) and y > sill:
                return self._paint(P_LINE)
            if s1 < z < s0 and abs(y - (yb + 0.42)) < 0.5 * px:
                return self._paint(P_LO)                                  # the van's side rubbing strake
            if s1 + 0.1 < z < s0 - 0.1 and abs(y - (ybelt + 0.05)) < 0.5 * px:
                return (*TRIM, 0)                                         # sliding door runner
        hy = ybelt - 0.11
        handles = [zl for zl in (d["b"], d["rear"], d["slide"][0] if d["slide"] else None) if zl is not None]
        for zl in handles:
            if zl - 0.20 < z < zl - 0.08 and abs(y - hy) < 0.5 * px:
                return self._paint(P_HI) if c.get("flush") else (*TRIM, 0)
        # tones: light top edge, a shoulder crease, the lower flank darker
        crease = ybelt - 0.15
        if y > ybelt - 1.5 * px:
            return self._paint(P_HI)
        if abs(y - crease) < 0.5 * px:
            return self._paint(P_HI)
        if y < sill + 0.10:
            return self._paint(P_LO)
        return self._paint(P_MID)

    def _glass_px(self, z, y, ybelt, yr):
        c = self.c
        px = 1.0 / PPM
        d = self._doors()
        if y > yr - 1.0 * px:
            return self._paint(P_HI)
        if y > yr - 2.0 * px or y < ybelt + 1.0 * px:
            return (*TRIM, 0)
        # A pillar along the windscreen, C / D pillar along the rear screen, B pillar at the door line
        y_a0, y_a1 = self.y_belt(self.zA), self.y_roof(self.zA2)
        z_a = self.zA + (self.zA2 - self.zA) * min(1.0, max(0.0, (y - y_a0) / max(1e-3, y_a1 - y_a0)))
        if z > z_a - 0.08:
            return self._paint(P_MID) if z > z_a - 0.045 else (*TRIM, 0)
        y_c0, y_c1 = self.y_belt(self.zC), self.y_roof(self.zR)
        z_c = self.zC + (self.zR - self.zC) * min(1.0, max(0.0, (y - y_c0) / max(1e-3, y_c1 - y_c0)))
        if c.get("van"):
            if z < d["b"] - 0.05:
                if abs(z - d["slide"][1]) < 0.5 * px or abs(z - d["slide"][0]) < 0.5 * px:
                    return self._paint(P_LINE)
                return self._paint(P_MID if y < yr - 0.25 else P_HI)
        elif z < z_c + c["cw"]:
            return (*TRIM, 0) if z < z_c + 0.035 else self._paint(P_MID)
        if abs(z - d["b"]) < 0.05:
            return (*TRIM, 0)
        if d["rear"] is not None and abs(z - (d["rear"] - 0.06)) < 0.025 and self.kind in ("estate", "suv", "ev"):
            return (*TRIM, 0)
        t = (y - ybelt) / max(1e-3, yr - ybelt)
        # head restraints seen through the glass
        if not c.get("van"):
            for hz in (d["b"] + 0.22, d["b"] - 0.62):
                if abs(z - hz) < 0.07 and 0.30 < t < 0.62:
                    return (*self.gp["lo"], GLASS_A)
        return self._glass(z, t)

    # ---- front and rear views
    def end_view(self, rear):
        n = 64
        img = np.zeros((n, n, 4), np.uint8)
        zend = self.zt + 0.02 if rear else self.zn - 0.02
        w = self.half_w(zend)
        for j in range(n):
            y = YMAX - (j + 0.5) / PPM
            for i in range(n):
                x = (i + 0.5) / PPM - 1.0 if True else 0
                img[j, i] = self._rear_px(x, y, w) if rear else self._front_px(x, y, w)
        return img

    def _screen_face(self, x, y, y0, y1, zw, w):
        """A windscreen / rear screen seen face on (its steps), between y0 and y1."""
        px = 1.0 / PPM
        ax = abs(x)
        if y > y1 - 1.5 * px:
            return self._paint(P_HI)
        rw = self.roof_w(zw)
        ww = rw + (w - rw) * max(0.0, min(1.0, (y1 - y) / max(1e-3, y1 - y0)))
        if ax > ww - 0.05:
            return self._paint(P_MID) if ax > ww - 0.025 else (*TRIM, 0)
        if y < y0 + 1.5 * px or y > y1 - 2.5 * px:
            return (*TRIM, 0)
        return self._glass(x, (y - y0) / max(1e-3, y1 - y0), side=False)

    def _front_px(self, x, y, w):
        c = self.c
        px = 1.0 / PPM
        ax = abs(x)
        n = c["nose"]
        yb = c["clear"] + 0.30 * 0.35
        if ax > self.W / 2 + px or y < yb - px:
            return (*UNDER, 0)
        yA = self.y_belt(self.zA)
        if y > yA + 0.5 * px:
            return self._screen_face(x, y, yA, self.H, self.zA2, w)
        if y > n - 0.5 * px:                               # bonnet steps seen face on
            return self._paint(P_MID)
        st = c["style"]
        if st == "sport" or st == "hatch":
            return self._front_sport(x, y, w, yb)
        return getattr(self, "_front_" + st)(x, y, w, yb)

    def _emblem(self, x, y, yc, lvl=1):
        return abs(x) < 0.035 and abs(y - yc) < 0.03 - abs(x) * 0.4

    def _front_sport(self, x, y, w, yb):
        c = self.c
        px = 1.0 / PPM
        ax = abs(x)
        n = c["nose"]
        if y > n - 1.5 * px:
            return self._paint(P_HI)
        if 0.40 < ax < w - 0.03 and n - 0.085 < y < n - 0.02:          # slim LED blade with a hook down inside
            return (*(LED if (y > n - 0.05 or ax < 0.47) else HEAD_LO), 0)
        gt, gb = n - 0.08, n - 0.28
        if gb - px < y < gt + px:
            t = (gt - y) / (gt - gb)
            gw = 0.38 - 0.10 * t
            if ax < gw + px:
                if ax > gw - 0.5 * px or y > gt - 0.5 * px or y < gb + 0.5 * px:
                    return self._acc(1 if y > (gt + gb) / 2 else 0)
                if self._emblem(x, y, (gt + gb) / 2 + 0.01):
                    return self._acc(1)
                iy = int((gt - y) * PPM)
                ix = int((x + 1.0) * PPM) + (iy % 2)
                return (*(HONEY_HI if ix % 2 == 0 and iy % 2 == 0 else HONEY), 0)
        py = yb + 0.08
        if abs(y - (py + 0.055)) < 0.06 and ax < 0.26:
            return self._plate(x, y - py, PLATE_W)
        if yb + 0.02 < y < n - 0.30 and w - 0.34 < ax < w - 0.06:
            if ax > w - 0.10 or y < yb + 0.05:
                return self._acc(0) if c.get("accent") == "copper" else (*PLASTIC, 0)
            return (*HONEY, 0)
        if y < yb + 0.06 and ax < w - 0.1:
            return (*TRIM, 0)
        return self._paint(P_LO if ax > w - 0.03 else P_MID)

    def _front_ev(self, x, y, w, yb):
        c = self.c
        px = 1.0 / PPM
        ax = abs(x)
        n = c["nose"]
        if y > n - 1.5 * px:
            return self._paint(P_HI)
        if abs(y - (n - 0.05)) < 0.6 * px and ax < w - 0.04:                 # the light bar across the nose
            return (*LED, 0)
        if w - 0.36 < ax < w - 0.04 and n - 0.13 < y < n - 0.04:              # headlamp units under the bar's ends
            return (*(LED if (y > n - 0.075 and ax > w - 0.26) else HEAD_LO if y > n - 0.10 else TRIM), 0)
        if self._emblem(x, y, n - 0.11):
            return self._acc(1)
        if yb + 0.15 < y < yb + 0.27 and ax < 0.26:
            return self._plate(x, y - (yb + 0.155), PLATE_W)
        if y < yb + 0.13:                                                     # black lower grille and lip
            if ax < w - 0.15 and yb + 0.03 < y < yb + 0.11:
                return (*(HONEY_HI if int((y - yb) * PPM) % 2 else HONEY), 0)
            return (*PLASTIC, 0)
        return self._paint(P_LO if ax > w - 0.03 else P_MID)

    def _front_suv(self, x, y, w, yb):
        c = self.c
        px = 1.0 / PPM
        ax = abs(x)
        n = c["nose"]
        if y > n - 1.5 * px:
            return self._paint(P_HI)
        if 0.46 < ax < w - 0.03 and n - 0.09 < y < n - 0.02:                  # slim lamps at the upper corners
            return (*(LED if y > n - 0.045 else HEAD_LO), 0)
        gt, gb = n - 0.06, n - 0.36                                           # big grille, horizontal bars
        if gb < y < gt and ax < 0.44 - 0.06 * (gt - y) / (gt - gb):
            if self._emblem(x, y, gt - 0.07):
                return (*CHROME, 0)
            if ax > 0.44 - 0.06 * (gt - y) / (gt - gb) - 1.2 * px or y > gt - px:
                return (*CHROME, 0)
            return (*(SILVER_LO if int((gt - y) * PPM) % 3 == 0 else HONEY), 0)
        py = gb - 0.15
        if abs(y - (py + 0.055)) < 0.06 and ax < 0.26:
            return self._plate(x, y - py, PLATE_W)
        if y < yb + 0.20:                                                     # black bumper, silver skid plate
            if ax < 0.36 and yb + 0.03 < y < yb + 0.07:
                return (*SILVER, 0)
            if w - 0.30 < ax < w - 0.08 and y > yb + 0.10:
                return (*HONEY, 0)
            return (*PLASTIC, 0)
        return self._paint(P_LO if ax > w - 0.03 else P_MID)

    def _front_van(self, x, y, w, yb):
        c = self.c
        px = 1.0 / PPM
        ax = abs(x)
        n = c["nose"]
        if y > n - 1.5 * px:
            return self._paint(P_HI)
        if w - 0.32 < ax < w - 0.03 and n - 0.24 < y < n - 0.03:              # tall headlamps at the corners
            return (*(HEAD if y > n - 0.14 else HEAD_LO), 0)
        if ax < w - 0.34 and n - 0.40 < y < n - 0.04:                         # big grille, three thick bars
            if self._emblem(x, y, n - 0.20) and abs(x) < 0.05:
                return (*SILVER_HI, 0)
            k = int((n - 0.04 - y) * PPM)
            return (*(SILVER if k % 4 == 1 else HONEY), 0)
        if y < yb + 0.34:                                                     # chunky bumper with the plate
            if abs(y - (yb + 0.17)) < 0.06 and ax < 0.26:
                return self._plate(x, y - (yb + 0.115), PLATE_W)
            return (*(PLASTIC_HI if y > yb + 0.31 else PLASTIC), 0)
        return self._paint(P_LO if ax > w - 0.03 else P_MID)

    def _front_estate(self, x, y, w, yb):
        c = self.c
        px = 1.0 / PPM
        ax = abs(x)
        n = c["nose"]
        if y > n - 1.5 * px:
            return self._paint(P_HI)
        if 0.36 < ax < w - 0.03 and n - 0.075 < y < n - 0.02:
            return (*(LED if y > n - 0.045 else HEAD_LO), 0)
        gt, gb = n - 0.05, n - 0.22                                           # hexagonal grille, silver frame
        if gb < y < gt and ax < 0.34 - 0.08 * abs((y - (gt + gb) / 2) / ((gt - gb) / 2)):
            if self._emblem(x, y, (gt + gb) / 2):
                return (*SILVER_HI, 0)
            if ax > 0.34 - 0.08 * abs((y - (gt + gb) / 2) / ((gt - gb) / 2)) - 1.2 * px:
                return (*SILVER, 0)
            return (*(HONEY_HI if int((gt - y) * PPM) % 2 else HONEY), 0)
        py = yb + 0.10
        if abs(y - (py + 0.055)) < 0.06 and ax < 0.26:
            return self._plate(x, y - py, PLATE_W)
        if y < yb + 0.08 or (w - 0.30 < ax < w - 0.08 and yb + 0.10 < y < n - 0.26):
            return (*PLASTIC, 0)
        return self._paint(P_LO if ax > w - 0.03 else P_MID)

    _front_saloon = _front_estate

    def _rear_px(self, x, y, w):
        c = self.c
        px = 1.0 / PPM
        ax = abs(x)
        yb = c["clear"] + 0.22 * 0.35
        if ax > self.W / 2 + px or y < yb - px:
            return (*UNDER, 0)
        tt = c["tail_top"]
        yC = self.y_belt(self.zC)
        if y > max(tt, yC) + 0.5 * px:
            y1 = self.y_roof(self.zR)
            if y > y1 + 0.5 * px:
                return self._paint(P_HI) if y < self.H + 2 * px else (*UNDER, 0)
            if c.get("van") and ax < 0.6 * px + 0.01:
                return (*TRIM, 0)
            return self._screen_face(x, y, max(tt, yC), y1, self.zR, w)
        if y > tt - 1.5 * px:
            return self._paint(P_HI)
        st = c["style"]
        if st == "van":
            if ax > w - 0.13 and yb + 0.35 < y < tt - 0.05:                  # tall lamps up the corner pillars
                return (*(TAIL if y > yb + 0.55 else AMBER), 0)
            if ax < 0.6 * px + 0.01 and y > yb + 0.30:
                return self._paint(P_LINE)                                    # split rear doors
            if y < yb + 0.30:
                if abs(y - (yb + 0.17)) < 0.06 and ax < 0.26:
                    return self._plate(x, y - (yb + 0.115), PLATE_Y)
                return (*PLASTIC, 0)
            return self._paint(P_LO if ax > w - 0.03 else P_MID)
        # lamps: a full-width bar (sport, hatch, ev, saloon) or corner lamps (suv, estate)
        bar = st in ("sport", "hatch", "ev", "saloon")
        if tt - 0.17 < y < tt - 0.07 and ax > w - (0.34 if st != "suv" else 0.22):
            return (*(TAIL_HI if y > tt - 0.11 else TAIL), 0)
        if st == "suv" and ax > w - 0.10 and tt - 0.36 < y <= tt - 0.17:
            return (*TAIL, 0)
        if bar and abs(y - (tt - 0.10)) < 0.6 * px:
            return (*(TAIL if st != "ev" else TAIL_HI), 0)
        if self._emblem(x, y, tt - 0.22):
            return self._acc(1)
        py = tt - (0.46 if st != "saloon" else 0.34)
        if abs(y - (py + 0.055)) < 0.06 and ax < 0.26:
            return self._plate(x, y - py, PLATE_Y)
        if abs(y - (tt - 0.30)) < 0.5 * px and ax < w - 0.05:
            return self._paint(P_LINE)
        lo = 0.20 if c.get("clad") else 0.13
        if y < yb + lo:
            if st == "sport":
                for ex in (0.42, 0.55):
                    dd = math.hypot(ax - ex, y - (yb + 0.06))
                    if dd < 0.045:
                        return (*HONEY, 0) if dd < 0.022 else self._acc(1)
            if st == "suv" and ax < 0.36 and yb + 0.03 < y < yb + 0.07:
                return (*SILVER, 0)
            return (*PLASTIC, 0)
        return self._paint(P_LO if ax > w - 0.03 else P_MID)

    # ---- top view
    def top_view(self):
        nx = 64
        nz = int(math.ceil(self.L * PPM))
        img = np.zeros((nz, nx, 4), np.uint8)
        for j in range(nz):
            z = self.zt + (nz - j - 0.5) / PPM
            for i in range(nx):
                img[j, i] = self._top_px((i + 0.5) / PPM - 1.0, z)
        return img

    def _top_px(self, x, z):
        c = self.c
        px = 1.0 / PPM
        ax = abs(x)
        w = self.half_w(z)
        if ax > w + px:
            return (*UNDER, 0)
        if ax > w - 1.5 * px:
            return self._paint(P_MID)
        rw = self.roof_w(z)
        gw = w - 0.035
        if self.zC < z < self.zA:
            if ax > gw - 0.5 * px:
                return self._paint(P_HI)
            if ax > rw + 0.5 * px:                       # side glass leaning in, from above
                return (*self.gp["sky2"], GLASS_A)
            if ax > rw - 1.5 * px:
                return (*TRIM, 0)
            if z > self.zA2 - px:                        # windscreen: plain glass, as its steps' front faces
                if z > self.zA - 2 * px or z < self.zA2 + 1.5 * px:
                    return (*TRIM, 0)
                return (*self.gp["base"], GLASS_A)
            if z < self.zR + px:                         # rear screen
                if z < self.zC + 2 * px or z > self.zR - 1.5 * px:
                    return (*TRIM, 0)
                return (*self.gp["base"], GLASS_A)
            if c.get("rails") and abs(ax - (rw - 0.10)) < 0.5 * px:
                return (*TRIM, 0)
            if c.get("fin") and ax < 0.035 and self.zR + 0.05 < z < self.zR + 0.30:
                return (*TRIM, 0)
            return self._paint(P_HI if ax < rw - 0.12 else P_MID)
        if z >= self.zA:                                 # bonnet
            if abs(z - (self.zA + 0.03)) < 0.5 * px and ax < rw:
                return (*TRIM, 0)
            if abs(ax - 0.40) < 0.5 * px and z < self.zn - 0.25 and c["style"] != "van":
                return self._paint(P_HI)
            return self._paint(P_LO if z > self.zn - 0.05 else P_MID)
        if abs(z - (self.zC - 0.03)) < 0.5 * px:
            return self._paint(P_LINE)
        return self._paint(P_LO if z < self.zt + 0.05 else P_MID)

    # ---- wheel face
    def wheel_face(self):
        n = WHEEL_CELL[2]
        img = np.zeros((n, n, 4), np.uint8)
        r = self.r * PPM
        st = self.c["wheel"]
        for j in range(n):
            for i in range(n):
                dx, dy = i + 0.5 - n / 2, j + 0.5 - n / 2
                d = math.hypot(dx, dy)
                a = math.atan2(dy, dx)
                if d > r + 0.5:
                    col = UNDER
                elif d > r * (0.70 if st != "steel" else 0.74):
                    col = TYRE_HI if (d > r - 1.0 and dy < -r * 0.4) else TYRE
                elif st == "copper":
                    if d > r * 0.58:
                        col = COPPER_HI if dy < 0 else COPPER
                    elif d > r * 0.16:
                        k = math.cos(a * 5)
                        col = COPPER if 0.30 < k <= 0.55 else (40, 40, 44) if k > 0.55 else (12, 12, 14)
                    else:
                        col = COPPER
                elif st == "twotone":
                    if d > r * 0.62:
                        col = (70, 72, 78)
                    elif d > r * 0.16:
                        k = math.cos(a * 5)
                        col = (176, 178, 184) if k > 0.45 else (96, 98, 104) if k > 0.2 else (22, 22, 26)
                    else:
                        col = (70, 72, 78)
                elif st == "steel":
                    if d > r * 0.66:
                        col = (70, 72, 76)
                    elif d > r * 0.56:
                        col = (40, 41, 44)
                    elif d > r * 0.24:
                        col = (84, 86, 90) if dy < 0 else (66, 68, 72)
                    else:
                        col = (110, 112, 116) if (int(d * 3) % 2 == 0) else (60, 62, 66)
                else:                                     # silver multi-spoke alloy
                    if d > r * 0.62:
                        col = SILVER_HI if dy < 0 else SILVER
                    elif d > r * 0.20:
                        k = math.cos(a * 5)
                        col = (SILVER_HI if dy < 0 else SILVER) if k > 0.30 else (30, 30, 34)
                    else:
                        col = SILVER_LO
                img[j, i] = (*col, 0)
        return img


# ---------------------------------------------------------------------------- meshes
class MeshOut:
    def __init__(self):
        self.p, self.n, self.uv = [], [], []

    def tri(self, a, b, c, uv_fn):
        a, b, c = np.array(a, float), np.array(b, float), np.array(c, float)
        nrm = np.cross(b - a, c - a)
        ln = np.linalg.norm(nrm)
        if ln < 1e-12:
            return
        nrm = nrm / ln
        for v in (a, b, c):
            self.p.append(v)
            self.n.append(nrm)
            self.uv.append(uv_fn(v, nrm))


def _tri_out(m, a, b, c, outward, uv):
    a, b, c = np.array(a, float), np.array(b, float), np.array(c, float)
    if np.dot(np.cross(b - a, c - a), outward) < 0:
        b, c = c, b
    m.tri(a, b, c, uv)


def mesh_json(m):
    P, N, U = np.array(m.p), np.array(m.n), np.array(m.uv)
    idx = np.arange(len(P)).reshape(-1, 3)[:, [0, 2, 1]].reshape(-1)          # clockwise for Godot
    return {"p": np.round(P[idx], 4).reshape(-1).tolist(), "n": np.round(N[idx], 3).reshape(-1).tolist(),
            "uv": np.round(U[idx], 6).reshape(-1).tolist(), "tris": len(P) // 3}


M_BODY, M_WHEEL, M_MIRROR, M_FIN = 1, 2, 3, 4


def voxel_grid(car, vs):
    """Cubes of vs metres inside the car (ids: body, wheel, mirror, fin). x and z start on the atlas texel grid."""
    c = car.c
    x0 = -math.ceil((car.W / 2 + 0.24) * PPM) / PPM
    nx = int(math.ceil((car.W + 0.48) / vs))
    ny = int(math.ceil((car.H + 0.10) / vs))
    nz = int(math.ceil(car.L / vs))
    g = np.zeros((nx, ny, nz), np.uint8)
    xs = x0 + (np.arange(nx) + 0.5) * vs
    ys = (np.arange(ny) + 0.5) * vs
    zs = car.zt + (np.arange(nz) + 0.5) * vs
    for k, z in enumerate(zs):
        w = car.half_w(z)
        yb, ybelt, yr = car.y_bottom(z), car.y_belt(z), car.y_roof(z)
        gw, rw = w - 0.035, car.roof_w(z)
        cab = yr > ybelt + 1e-3
        for j, y in enumerate(ys):
            if y < yb or y > yr:
                continue
            if y <= ybelt:
                hw = w + (car.flare(z) if y < ybelt - 0.10 else 0.0)
                if y < yb + 0.10:
                    hw -= 0.05 * (1 - (y - yb) / 0.10)
                if y > ybelt - 0.06:                             # rounded shoulder / bonnet edge
                    hw -= 0.05 * ((y - (ybelt - 0.06)) / 0.06) ** 2
            else:
                t = min(1.0, (y - ybelt) / max(1e-3, yr - ybelt))
                hw = gw + (rw - gw) * t
                if y > yr - 0.04:
                    hw -= 0.06 * ((y - (yr - 0.04)) / 0.04) ** 2  # rounded roof edge
            g[np.abs(xs) <= hw, j, k] = M_BODY
    # wheels
    tw = 0.22
    xo = car.W / 2 - c.get("wheel_out", 0.02)
    for wz in (c["wf"], c["wr"]):
        sel_x = (np.abs(xs) <= xo) & (np.abs(xs) >= xo - tw)
        for k, z in enumerate(zs):
            for j, y in enumerate(ys):
                if math.hypot(z - wz, y - car.r) <= car.r:
                    g[sel_x, j, k] = M_WHEEL
    # mirrors on the doors just behind the windscreen base
    zm = car.zA - 0.12
    ym = car.y_belt(car.zA) + 0.03
    hwm = car.half_w(zm)
    mh = 0.16 if c.get("van") else 0.08
    for i, x in enumerate(xs):
        if hwm - 0.03 <= abs(x) <= hwm + (0.18 if c.get("van") else 0.11):
            for k, z in enumerate(zs):
                if abs(z - zm) <= 0.04 + 0.02 * (abs(x) - hwm) / 0.11:
                    for j, y in enumerate(ys):
                        if ym <= y <= ym + mh and g[i, j, k] == 0:
                            g[i, j, k] = M_MIRROR
    if c.get("fin"):
        for k, z in enumerate(zs):
            if car.zR + 0.05 < z < car.zR + 0.30:
                yr = car.y_roof(z)
                for j, y in enumerate(ys):
                    if yr < y < yr + 0.06 * (car.zR + 0.30 - z) / 0.25 + 0.01:
                        g[np.abs(xs) <= 0.03, j, k] = M_FIN
    if c.get("spoiler"):                                          # roof spoiler lip over the rear screen
        for k, z in enumerate(zs):
            if car.zR - 0.10 < z < car.zR + 0.05:
                for j, y in enumerate(ys):
                    if car.y_roof(car.zR) - 0.02 < y < car.y_roof(car.zR) + 0.03:
                        g[np.abs(xs) <= car.roof_w(car.zR) - 0.01, j, k] = M_BODY
    return g, x0


def greedy(mask):
    m = mask.copy()
    out = []
    ni, nj = m.shape
    for i in range(ni):
        j = 0
        row = m[i]
        while j < nj:
            v = row[j]
            if v == 0:
                j += 1
                continue
            w = 1
            while j + w < nj and row[j + w] == v:
                w += 1
            h = 1
            while i + h < ni and np.all(m[i + h, j:j + w] == v):
                h += 1
            m[i:i + h, j:j + w] = 0
            out.append((i, j, h, w, int(v)))
            j += w
    return out


def build_voxel(car, vs):
    c = car.c
    bx, by = BLOCK_AT[car.kind]
    g, x0 = voxel_grid(car, vs)
    m = MeshOut()
    nzt = math.ceil(car.L * PPM)

    def uv_px(u, v):
        return ((bx + u) / ATLAS_W, (by + v) / ATLAS_H)

    def cell(name):
        cx, cy, sz = CELL[name]
        return uv_px(cx + sz / 2, cy + sz / 2)

    mirror_cell = "accent" if c.get("accent") == "copper" else ("plastic" if c.get("van") else "paint")
    wc = WHEEL_CELL

    def uv_of(mat, axis, sign, p):
        x, y, z = p
        if mat == M_FIN:
            return cell("trim")
        if mat == M_MIRROR:
            return cell("mglass") if (axis == 2 and sign < 0) else cell(mirror_cell)
        if mat == M_WHEEL:
            if axis == 0:
                wz = c["wf"] if abs(z - c["wf"]) < abs(z - c["wr"]) else c["wr"]
                return uv_px(wc[0] + wc[2] / 2 + (z - wz) * PPM, wc[1] + wc[2] / 2 - (y - car.r) * PPM)
            return cell("tyre")
        if axis == 1 and sign < 0:
            return cell("under")
        if axis == 0:
            return uv_px((z - car.zt) * PPM, (YMAX - y) * PPM)
        if axis == 2:
            return uv_px((0 if sign > 0 else 72) + (x + 1.0) * PPM, FV_Y + (YMAX - y) * PPM)
        return uv_px(176 + (x + 1.0) * PPM, nzt - (z - car.zt) * PPM)

    def pos(ix, iy, iz):
        return np.array([x0 + ix * vs, iy * vs, car.zt + iz * vs])

    pad = np.pad(g, 1)
    for axis in range(3):
        for sign in (-1, 1):
            nb = np.roll(pad, -sign, axis=axis)
            exposed = np.where((pad > 0) & (nb == 0), pad, 0)[1:-1, 1:-1, 1:-1]
            ax_a, ax_b = [d for d in range(3) if d != axis]
            for sl in range(g.shape[axis]):
                mask = np.take(exposed, sl, axis=axis)
                if not mask.any():
                    continue
                lvl = sl + (1 if sign > 0 else 0)
                for (a0, b0, ha, wb, mat) in greedy(mask):
                    corners = []
                    for da, db in ((0, 0), (ha, 0), (ha, wb), (0, wb)):
                        idx = [0, 0, 0]
                        idx[axis] = lvl
                        idx[ax_a] = a0 + da
                        idx[ax_b] = b0 + db
                        corners.append(pos(*idx))
                    nrm = np.zeros(3)
                    nrm[axis] = sign
                    uvf = lambda p, n, mat=mat, axis=axis, sign=sign: uv_of(mat, axis, sign, p)
                    _tri_out(m, corners[0], corners[1], corners[2], nrm, uvf)
                    _tri_out(m, corners[0], corners[2], corners[3], nrm, uvf)
    return m


def main():
    ap = argparse.ArgumentParser()
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    ap.add_argument("--out", default=os.path.join(root, "assets", "models_hd2d", "cars"))
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    atlas = np.zeros((ATLAS_H, ATLAS_W, 4), np.uint8)
    atlas[..., :3] = UNDER
    out = {"ppm": PPM, "atlas": "cars.png", "paint_base": PAINT_BASE, "cars": {}}
    for kind in ORDER:
        car = Car(kind, CARS[kind])
        bx, by = BLOCK_AT[kind]

        def put(img, x, y):
            h, w = img.shape[:2]
            atlas[by + y:by + y + h, bx + x:bx + x + w] = img
        put(car.side_view(), 0, 0)
        put(car.end_view(False), 0, FV_Y)
        put(car.end_view(True), 72, FV_Y)
        put(car.top_view(), 176, 0)
        put(car.wheel_face(), WHEEL_CELL[0], WHEEL_CELL[1])
        acc = car._acc(0)[:3]
        for name, col in (("tyre", TYRE), ("under", UNDER), ("trim", TRIM), ("mglass", car.gp["sky2"]),
                          ("plastic", PLASTIC), ("accent", acc)):
            cx, cy, s = CELL[name]
            atlas[by + cy:by + cy + s, bx + cx:bx + cx + s] = (*col, 0)
        cx, cy, s = CELL["paint"]
        gq = int(round(PAINT_BASE * 255))
        atlas[by + cy:by + cy + s, bx + cx:bx + cx + s] = (gq, gq, gq, 255)
        near, far = build_voxel(car, 1.0 / PPM), build_voxel(car, 4.0 / PPM)
        out["cars"][kind] = {"L": car.L, "W": car.W, "H": car.H, "near": mesh_json(near), "far": mesh_json(far)}
        print(f"{kind}: {car.L} x {car.W} x {car.H} m, near {len(near.p) // 3} tris, far {len(far.p) // 3} tris")
    Image.fromarray(atlas, "RGBA").save(os.path.join(a.out, "cars.png"))
    with open(os.path.join(a.out, "cars.json"), "w") as f:
        json.dump(out, f, separators=(",", ":"))
    print("wrote", a.out)


if __name__ == "__main__":
    main()
