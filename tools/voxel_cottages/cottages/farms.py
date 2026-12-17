"""Five British farmyards as voxel models in the Voxel Village pack's style (0.2 m voxels, its palette). Plot 26 x 18 m,
pivot = middle of the plot at ground level, front (towards the road) = glTF +Z = vox y 0. They replace the game's one
farmstead model (furniture.gd _build_farmsteads).

python farms.py <pack .vox for the palette> <out folder> [--only name,...]

F1 stone bank barn with a cart arch, a little byre, stone yard walls, a muck heap
F2 black weatherboarded barn with a red tile roof and a corrugated lean-to, hay cart
F3 Dutch barn (curved rusty roof on posts) full of bales, beside a green steel shed
F4 modern green portal-frame shed with a roller door, two grain silos, a silage clamp, a tractor
F5 red brick farmhouse with a brick cowshed range round a yard
"""
import sys, os, math
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'remake'))
import vox, remake
from cottages import (Plot, G, colours, ground, path, drystone, gable_roof, tree, window, door, chimney, hedge)

NX, NY, NZ = 130, 90, 90

def farm_cols(p, C):
    C['black_board'] = [p.c(40, 40, 42), p.c(52, 50, 50), p.c(32, 32, 34)]
    C['green_sheet'] = [p.c(70, 100, 75), p.c(60, 88, 66)]
    C['grey_sheet'] = [p.c(150, 155, 158), p.c(132, 136, 140)]
    C['rust'] = [p.c(150, 75, 45), p.c(130, 62, 38), p.c(165, 90, 55)]
    C['block_grey'] = [p.c(165, 162, 155), p.c(150, 148, 140)]
    C['straw'] = [p.c(220, 190, 110), p.c(205, 175, 95), p.c(232, 205, 130)]
    C['silage'] = [p.c(30, 30, 32), p.c(45, 45, 48)]
    C['muck'] = [p.c(75, 55, 35), p.c(60, 45, 30), p.c(90, 70, 45)]
    C['yard'] = [p.c(150, 145, 135), p.c(135, 130, 120), p.c(120, 112, 100)]
    C['mud'] = [p.c(105, 80, 55), p.c(90, 68, 45)]
    C['silo'] = [p.c(185, 190, 195), p.c(170, 175, 180), p.c(200, 204, 208)]
    C['tractor_red'] = [p.c(185, 40, 35)]
    C['tractor_green'] = [p.c(40, 120, 55)]
    C['tyre'] = [p.c(30, 30, 32)]
    C['hub'] = [p.c(230, 200, 60)]
    C['oak'] = [p.c(95, 65, 40), p.c(80, 55, 35)]
    C['red_paint'] = [p.c(150, 40, 35)]
    return C

# ---------------------------------------------------------------------------------------------------------- parts

def boards(p, x0, x1, y0, y1, z0, z1, cols):
    """weatherboarding: alternate courses light / dark."""
    for z in range(z0, z1):
        p.box(x0, x1, y0, y1, z, z + 1, cols[:1] if (z % 2) else cols[1:2])
    p.clear(x0 + 1, x1 - 1, y0 + 1, y1 - 1, z0, z1)

def sheeting(p, x0, x1, y0, y1, z0, z1, cols):
    """profiled steel sheet: vertical ribs (alternating colour along the face)."""
    for x in range(x0, x1):
        for y in range(y0, y1):
            if x in (x0, x1 - 1) or y in (y0, y1 - 1):
                c = cols[0] if ((x + y) % 2) else cols[1]
                p.box(x, x + 1, y, y + 1, z0, z1, [c])

def shed_roof(p, x0, x1, y0, y1, ze, cols, pitch=3):
    """a shallow pitched steel roof (one voxel up every `pitch` voxels in), ridge along x."""
    k = 0
    while True:
        a, b = y0 - 1 + k * pitch, y1 - k * pitch
        if a >= b:
            break
        p.box(x0 - 1, x1 + 1, a, min(a + pitch, b), ze + k, ze + k + 1, cols)
        p.box(x0 - 1, x1 + 1, max(b - pitch, a), b + 1, ze + k, ze + k + 1, cols)
        # gable infill
        p.box(x0, x0 + 1, a, b, ze + k - 1, ze + k, cols)
        p.box(x1 - 1, x1, a, b, ze + k - 1, ze + k, cols)
        k += 1
    return ze + k

def cylinder(p, cx, cy, r, z0, z1, cols, cone=0, cone_cols=None):
    for x in range(int(cx - r) - 1, int(cx + r) + 2):
        for y in range(int(cy - r) - 1, int(cy + r) + 2):
            if (x + 0.5 - cx) ** 2 + (y + 0.5 - cy) ** 2 <= r * r:
                p.box(x, x + 1, y, y + 1, z0, z1, [cols[(z0 + x) % len(cols)]])
    for k in range(cone):
        rr = r * (1 - (k + 1) / (cone + 1))
        for x in range(int(cx - r) - 1, int(cx + r) + 2):
            for y in range(int(cy - r) - 1, int(cy + r) + 2):
                if (x + 0.5 - cx) ** 2 + (y + 0.5 - cy) ** 2 <= rr * rr + 0.3:
                    p.put(x, y, z1 + k, (cone_cols or cols)[0])

def bales_round(p, x0, x1, y0, y1, z0, layers, cols, wrap=False):
    """round bales (lying on their side, axis along y): 6 voxels across."""
    for L in range(layers):
        off = 3 * (L % 2)
        for bx in range(x0 + off, x1 - 5, 6):
            for by in range(y0, y1 - 4, 5):
                for x in range(bx, bx + 6):
                    for z in range(6):
                        if (x - bx - 2.5) ** 2 + (z - 2.5) ** 2 <= 9.5:
                            p.box(x, x + 1, by, by + 5, z0 + L * 5 + z, z0 + L * 5 + z + 1, cols)
                if wrap:
                    p.box(bx + 2, bx + 4, by - 1, by, z0 + L * 5 + 1, z0 + L * 5 + 5, cols[:1])

def bales_square(p, x0, x1, y0, y1, z0, z1, cols):
    for z in range(z0, z1, 3):
        for x in range(x0, x1, 6):
            for y in range(y0, y1, 4):
                p.box(x, min(x + 6, x1), y, min(y + 4, y1), z, min(z + 3, z1), cols)
                p.box(x, min(x + 6, x1), y, y + 1, z + 2, z + 3, cols[1:2])     # the darker string line

def tractor(p, x, y, body, tyre, hub, glass):
    """a tractor facing -y (towards the road): big rear wheels, small front, bonnet, cab."""
    for wx in (x, x + 9):
        for yy in range(y + 10, y + 17):
            for zz in range(8):
                if (yy - y - 13) ** 2 + (zz - 3.5) ** 2 <= 13:
                    p.box(wx, wx + 2, yy, yy + 1, G + 1 + zz, G + 2 + zz, tyre)
        p.box(wx, wx + 2, y + 13, y + 14, G + 4, G + 5, hub)
        for yy in range(y + 1, y + 6):
            for zz in range(5):
                if (yy - y - 3.5) ** 2 + (zz - 2) ** 2 <= 5:
                    p.box(wx, wx + 2, yy, yy + 1, G + 1 + zz, G + 2 + zz, tyre)
    p.box(x + 3, x + 8, y, y + 10, G + 4, G + 8, body)          # bonnet
    p.box(x + 2, x + 9, y + 10, y + 17, G + 5, G + 8, body)     # body over the rear axle
    p.box(x + 2, x + 9, y + 10, y + 17, G + 8, G + 15, glass)   # cab
    p.box(x + 2, x + 9, y + 10, y + 17, G + 15, G + 16, body)
    p.box(x + 4, x + 5, y + 2, y + 3, G + 8, G + 12, tyre)      # exhaust

def cart(p, x, y, wood, tyre, load):
    p.box(x, x + 14, y, y + 8, G + 3, G + 4, wood)
    p.box(x, x + 14, y, y + 1, G + 4, G + 6, wood)
    p.box(x, x + 14, y + 7, y + 8, G + 4, G + 6, wood)
    p.box(x + 4, x + 7, y - 1, y, G + 1, G + 4, tyre)
    p.box(x + 4, x + 7, y + 8, y + 9, G + 1, G + 4, tyre)
    p.box(x - 5, x, y + 3, y + 5, G + 3, G + 4, wood)
    if load:
        bales_square(p, x + 1, x + 13, y + 1, y + 7, G + 4, G + 10, load)

def gate5(p, x0, y, cols):
    """a five-bar gate along x, from x0, 12 voxels long."""
    for z in range(G + 1, G + 7, 1):
        if (z - G) % 1 == 0 and z in (G + 2, G + 3, G + 4, G + 5, G + 6):
            p.box(x0, x0 + 12, y, y + 1, z, z + 1, cols)
    p.box(x0, x0 + 1, y, y + 1, G + 1, G + 7, cols)
    p.box(x0 + 11, x0 + 12, y, y + 1, G + 1, G + 7, cols)
    for i in range(10):
        p.put(x0 + 1 + i, y, G + 2 + i // 2, cols[0])

def yard(p, x0, x1, y0, y1, cols):
    p.box(x0, x1, y0, y1, G, G + 1, cols)

def muck(p, cx, cy, r, cols):
    for x in range(cx - r, cx + r + 1):
        for y in range(cy - r, cy + r + 1):
            d = math.hypot(x - cx, y - cy)
            if d <= r:
                h = int((r - d) * 0.7) + 1
                p.box(x, x + 1, y, y + 1, G + 1, G + 1 + h, cols)

def slits(p, x0, x1, y_face, z0, z1, step, cols):
    for x in range(x0, x1, step):
        p.box(x, x + 1, y_face, y_face + 1, z0, z1, cols)

def stone_wall_run(p, x0, x1, y0, y1, cols, cap, h=5):
    p.box(x0, x1, y0, y1, G + 1, G + 1 + h, cols)
    p.box(x0, x1, y0, y1, G + 1 + h, G + 2 + h, cap)

# ---------------------------------------------------------------------------------------------------------- designs

def F1(pal):
    p = Plot(NX, NY, NZ, pal, 41)
    C = farm_cols(p, colours(p))
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    yard(p, 8, 122, 30, 74, C['yard'])
    yard(p, 52, 64, 0, 30, C['mud'])
    # the bank barn: long, stone, slate, cart arch in the middle, slit vents, owl hole in the gable
    bx0, bx1, by0, by1 = 10, 100, 52, 80
    ze = G + 1 + 30
    p.box(bx0, bx1, by0, by1, G + 1, ze, C['grit'])
    for x in range(bx0, bx1, 12):
        p.box(x, x + 2, by0, by0 + 1, G + 1, ze, C['grey_stone'])       # through stones / quoins
    gable_roof(p, bx0, bx1, by0, by1, ze, C['slate'], C['slate_ridge'], ov=2, ovx=1, thick=2, gable_wall=C['grit'])
    ax = 48
    p.clear(ax, ax + 14, by0, by0 + 2, G + 1, G + 16)
    for z in range(G + 16, G + 19):                                    # arch head
        w = 14 - 2 * (z - G - 16) * 2
        p.box(ax, ax + 14, by0, by0 + 1, z, z + 1, C['pale_stone'])
        if w > 0:
            p.clear(ax + (14 - w) // 2, ax + (14 + w) // 2, by0, by0 + 1, z, z + 1)
    p.box(ax, ax + 14, by0 + 2, by0 + 3, G + 1, G + 16, C['oak'])       # barn doors behind the arch
    slits(p, bx0 + 4, ax - 2, by0, G + 10, G + 18, 6, C['black'])
    slits(p, ax + 18, bx1 - 4, by0, G + 10, G + 18, 6, C['black'])
    for x in (bx0 + 8, bx1 - 14):
        p.box(x, x + 5, by0, by0 + 1, G + 1, G + 11, C['oak'])          # byre doors
        p.box(x - 1, x + 6, by0, by0 + 1, G + 11, G + 12, C['pale_stone'])
    p.box(bx0, bx0 + 1, 64, 67, ze + 6, ze + 9, C['black'])             # owl hole
    # a lower byre at right angles
    p.box(102, 124, 36, 80, G + 1, G + 1 + 18, C['grit'])
    for k in range(13):
        p.box(101 + k, 125 - k, 35, 81, G + 19 + k, G + 20 + k, C['slate'] if 101 + k < 125 - k - 2 else C['slate_ridge'])
    for y in (42, 54, 66):
        p.box(101, 102, y, y + 5, G + 1, G + 11, C['oak'])
    # yard walls, a gate to the road, a muck heap, a water trough
    stone_wall_run(p, 0, 52, 22, 24, C['grit'], C['pale_stone'])
    stone_wall_run(p, 64, 102, 22, 24, C['grit'], C['pale_stone'])
    gate5(p, 52, 23, C['oak'])
    muck(p, 24, 38, 6, C['muck'])
    p.box(80, 92, 32, 35, G + 1, G + 4, C['grey_stone'])
    p.box(81, 91, 33, 34, G + 3, G + 4, C['glass'])
    tree(p, 116, 12, 10, 6, C['trunk'], C['leaves'])
    tree(p, 6, 10, 8, 5, C['trunk'], C['leaves'])
    return p

def F2(pal):
    p = Plot(NX, NY, NZ, pal, 42)
    C = farm_cols(p, colours(p))
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    yard(p, 20, 120, 24, 50, C['gravel'])
    yard(p, 56, 66, 0, 24, C['gravel'])
    # black timber barn on a brick plinth, red tile roof, big double doors (with a smaller wicket) to the yard
    bx0, bx1, by0, by1 = 14, 88, 50, 82
    ze = G + 1 + 26
    p.box(bx0, bx1, by0, by1, G + 1, G + 4, C['brick'])
    boards(p, bx0, bx1, by0, by1, G + 4, ze, C['black_board'])
    gable_roof(p, bx0, bx1, by0, by1, ze, C['tile'], C['tile_ridge'], ov=3, ovx=2, thick=2, gable_wall=C['black_board'])
    # midstrey (the porch over the threshing doors), black boards, its own tile roof running to the yard
    mx0, mx1 = 42, 60
    boards(p, mx0, mx1, 40, by0 + 1, G + 1, ze - 2, C['black_board'])
    for k in range(10):
        p.box(mx0 - 1 + k, mx1 + 1 - k, 38, by0 + 2, ze - 2 + k, ze - 1 + k, C['tile'])
    p.clear(mx0 + 2, mx1 - 2, 40, 41, G + 1, G + 20)
    p.box(mx0 + 2, mx1 - 2, 41, 42, G + 1, G + 20, C['oak'])
    p.box(mx0 + 10, mx0 + 11, 40, 41, G + 1, G + 20, C['black'])
    # corrugated lean-to on the right end
    sheeting(p, bx1, bx1 + 26, 54, 82, G + 1, G + 16, C['grey_sheet'])
    p.clear(bx1 + 1, bx1 + 25, 54, 55, G + 1, G + 15)
    for k in range(8):
        p.box(bx1 - 1, bx1 + 27, 53 + k * 4, min(53 + k * 4 + 4, 83), G + 16 + (7 - k) // 2, G + 17 + (7 - k) // 2, C['rust'])
    bales_square(p, bx1 + 2, bx1 + 24, 60, 80, G + 1, G + 13, C['straw'])
    cart(p, 96, 32, C['red_paint'], C['tyre'], C['straw'])
    # hedge to the road with a gate, an oak
    hedge(p, 18, 0, NX, (56, 68), C['hedge'], h=6)
    gate5(p, 56, 19, C['oak'])
    tree(p, 8, 40, 14, 7, C['trunk'], C['leaves'])
    return p

def F3(pal):
    p = Plot(NX, NY, NZ, pal, 43)
    C = farm_cols(p, colours(p))
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    yard(p, 0, NX, 22, 60, C['concrete'])
    yard(p, 50, 62, 0, 22, C['concrete'])
    # Dutch barn: steel posts every 20, a curved roof, open sides, full of round and square bales
    bx0, bx1, by0, by1 = 8, 68, 40, 84
    ze = G + 1 + 26
    for x in range(bx0, bx1 + 1, 20):
        xx = min(x, bx1 - 2)
        for y in (by0, by1 - 2):
            p.box(xx, xx + 2, y, y + 2, G + 1, ze, C['green_sheet'][:1])
    yc, a = (by0 + by1) / 2, (by1 - by0) / 2 + 2
    prev = None
    for y in range(by0 - 2, by1 + 2):
        t = (y + 0.5 - yc) / a
        z = ze + int(round(9 * math.sqrt(max(0.0, 1 - t * t))))
        z0 = z if prev is None else min(z, prev)
        p.box(bx0 - 1, bx1 + 1, y, y + 1, z0, z + 2, C['rust'])
        prev = z
    bales_round(p, bx0 + 2, bx1 - 2, by0 + 3, by1 - 3, G + 1, 3, C['straw'])
    # a green steel shed, the yard, wrapped silage bales stacked outside
    sx0, sx1, sy0, sy1 = 76, 124, 48, 84
    sz = G + 1 + 22
    sheeting(p, sx0, sx1, sy0, sy1, G + 1, sz, C['green_sheet'])
    p.box(sx0, sx1, sy0, sy1, G + 1, G + 5, C['block_grey'])
    p.clear(sx0 + 1, sx1 - 1, sy0 + 1, sy1 - 1, G + 1, G + 5)
    shed_roof(p, sx0, sx1, sy0, sy1, sz, C['grey_sheet'])
    p.clear(sx0 + 8, sx0 + 24, sy0, sy0 + 1, G + 1, G + 17)
    p.box(sx0 + 8, sx0 + 24, sy0 + 1, sy0 + 2, G + 1, G + 17, C['grey_sheet'])
    bales_round(p, 84, 120, 28, 38, G + 1, 2, C['silage'], wrap=True)
    p.box(0, NX, 16, 17, G + 1, G + 5, C['wood'])                       # post-and-rail along the road
    for x in range(0, NX, 6):
        p.box(x, x + 1, 16, 17, G + 1, G + 7, C['wood'])
    p.clear(50, 62, 16, 17, G + 1, G + 7)
    tree(p, 112, 6, 10, 6, C['trunk'], C['leaves'])
    return p

def F4(pal):
    p = Plot(NX, NY, NZ, pal, 44)
    C = farm_cols(p, colours(p))
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    yard(p, 0, NX, 20, 88, C['concrete'])
    # big portal-frame shed: block walls, green sheeting, a roller door and roof lights
    sx0, sx1, sy0, sy1 = 6, 78, 46, 86
    sz = G + 1 + 30
    p.box(sx0, sx1, sy0, sy1, G + 1, G + 9, C['block_grey'])
    sheeting(p, sx0, sx1, sy0, sy1, G + 9, sz, C['green_sheet'])
    p.clear(sx0 + 1, sx1 - 1, sy0 + 1, sy1 - 1, G + 1, G + 9)
    top = shed_roof(p, sx0, sx1, sy0, sy1, sz, C['grey_sheet'])
    for x in range(sx0 + 6, sx1 - 4, 14):
        for k in range(1, 5):
            p.box(x, x + 4, sy0 - 1 + (k - 1) * 3, sy0 - 1 + k * 3, sz + k - 1, sz + k, C['white'])
    p.clear(sx0 + 30, sx0 + 50, sy0, sy0 + 1, G + 1, G + 24)
    for z in range(G + 1, G + 24):
        p.box(sx0 + 30, sx0 + 50, sy0 + 1, sy0 + 2, z, z + 1, C['grey_sheet'][z % 2:z % 2 + 1])
    p.box(sx0 + 8, sx0 + 13, sy0, sy0 + 1, G + 1, G + 11, C['black'])  # side door
    # two grain silos with cones and a ladder, a silage clamp with tyres, a tractor
    for cx in (92, 110):
        cylinder(p, cx, 72, 7.5, G + 1, G + 1 + 44, C['silo'], cone=7, cone_cols=C['silo'])
        p.box(cx - 1, cx, 64, 65, G + 3, G + 45, C['black'])
    p.box(84, 120, 82, 84, G + 6, G + 7, C['black'])
    # silage clamp: two concrete walls, a black sheet heap with tyres
    p.box(84, 128, 24, 26, G + 1, G + 10, C['concrete'])
    p.box(84, 128, 44, 46, G + 1, G + 10, C['concrete'])
    for y in range(26, 44):
        h = 9 - abs(y - 35) // 2
        p.box(86, 128, y, y + 1, G + 1, G + 1 + h, C['silage'])
    for x in range(88, 126, 5):
        for y in (29, 35, 41):
            top_z = G + 1 + 9 - abs(y - 35) // 2
            p.box(x, x + 2, y, y + 2, top_z, top_z + 1, C['tyre'])
    tractor(p, 40, 22, C['tractor_green'], C['tyre'], C['hub'], C['glass'])
    p.box(0, NX, 12, 13, G + 1, G + 5, C['grey_stone'])                 # a low concrete edge to the road
    p.clear(56, 74, 12, 13, G + 1, G + 5)
    return p

def F5(pal):
    p = Plot(NX, NY, NZ, pal, 45)
    C = farm_cols(p, colours(p))
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    yard(p, 36, 124, 22, 70, C['yard'])
    yard(p, 70, 82, 0, 22, C['yard'])
    # red brick farmhouse, two storeys, gable roof, chimneys, sash windows, front garden to the road
    hx0, hx1, hy0, hy1 = 4, 34, 22, 52
    ze = G + 1 + 28
    p.box(hx0, hx1, hy0, hy1, G + 1, ze, C['brick'])
    gable_roof(p, hx0, hx1, hy0, hy1, ze, C['slate'], C['slate_ridge'], ov=2, ovx=1, thick=2, gable_wall=C['brick'])
    for (x0, y) in ((hx0 + 3, 38), (hx1 - 6, 38)):
        chimney(p, x0, y - 2, 4, 4, ze, ze + 20, C['brick'], C['pale_stone'][:1], C['pot'])
    for x in (hx0 + 4, hx1 - 10):
        window(p, x, hy0, G + 5, 6, 8, C['white'], C['glass'], sill=C['pale_stone'], head=C['pale_stone'])
        window(p, x, hy0, G + 17, 6, 8, C['white'], C['glass'], sill=C['pale_stone'], head=C['pale_stone'])
    window(p, (hx0 + hx1) // 2 - 3, hy0, G + 17, 6, 8, C['white'], C['glass'], sill=C['pale_stone'], head=C['pale_stone'])
    door(p, (hx0 + hx1) // 2 - 2, hy0, 5, 10, C['green_door'], C['white'], C['flag'][:1], knob=C['brass'][0])
    path(p, (hx0 + hx1) // 2 - 2, (hx0 + hx1) // 2 + 3, 0, hy0, C['flag'])
    p.box(0, 36, 8, 10, G + 1, G + 4, C['brick'])
    p.box(0, 36, 8, 10, G + 4, G + 5, C['pale_stone'])
    p.clear((hx0 + hx1) // 2 - 2, (hx0 + hx1) // 2 + 3, 8, 10, G + 1, G + 5)
    # an L of brick cowsheds round the yard, tiled roofs, stable doors
    p.box(38, 126, 70, 86, G + 1, G + 15, C['brick'])
    for k in range(10):
        p.box(37, 127, 69 + k, 87 - k, G + 15 + k, G + 16 + k, C['tile'] if 69 + k < 87 - k - 2 else C['tile_ridge'])
    for x in range(44, 124, 12):
        p.box(x, x + 5, 69, 70, G + 1, G + 11, C['oak'])
        p.box(x, x + 5, 68, 69, G + 6, G + 7, C['black'])
    p.box(110, 126, 26, 70, G + 1, G + 15, C['brick'])
    for k in range(10):
        p.box(109 + k, 127 - k, 25, 71, G + 15 + k, G + 16 + k, C['tile'] if 109 + k < 127 - k - 2 else C['tile_ridge'])
    for y in range(32, 66, 12):
        p.box(109, 110, y, y + 5, G + 1, G + 11, C['oak'])
    # yard wall + gate, a muck heap, a tractor, a tree behind the house
    p.box(36, 70, 18, 20, G + 1, G + 6, C['brick'])
    p.box(82, 110, 18, 20, G + 1, G + 6, C['brick'])
    gate5(p, 70, 19, C['oak'])
    muck(p, 96, 46, 6, C['muck'])
    tractor(p, 54, 28, C['tractor_red'], C['tyre'], C['hub'], C['glass'])
    tree(p, 14, 70, 14, 8, C['trunk'], C['leaves'])
    return p

DESIGNS = {
    'F1_Stone_Bank_Barn': F1,
    'F2_Black_Timber_Barn': F2,
    'F3_Dutch_Barn': F3,
    'F4_Modern_Shed_Silos': F4,
    'F5_Brick_Farmyard': F5,
}

if __name__ == '__main__':
    src, out = sys.argv[1], sys.argv[2]
    only = None
    if '--only' in sys.argv:
        only = sys.argv[sys.argv.index('--only') + 1].split(',')
    _, pal = vox.read_vox(src)
    os.makedirs(out, exist_ok=True)
    for name, make in DESIGNS.items():
        if only and name not in only:
            continue
        p = make(pal)
        g = p.g
        nx, ny, nz = g.shape
        top = int(np.nonzero(g.any(axis=(0, 1)))[0].max()) + 1
        g = g[:, :, :top]
        origin = (-nx * 0.2 / 2, -0.8, ny * 0.2 / 2)
        P, N, U, I = remake.mesh(g, 0.2, origin)
        remake.write_glb(os.path.join(out, name + '.glb'), P, N, U, I, pal, name)
        print(name, 'voxels', int((g > 0).sum()), 'triangles', len(I) // 3, 'size m', np.round(P.max(0) - P.min(0), 2))
