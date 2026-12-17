"""Convenience stores and schools as voxel models in the Voxel Village pack's style (0.2 m voxels, its palette).
Pivot = middle of the plot at ground level, front (the road) = glTF +Z = vox y 0. The shop fascias are plain coloured strips (no
words, no real shop's name or logo).

python town.py <pack .vox for the palette> <out folder> [--only name,...]

Stores (17.2 x 21.2 m, the game's mini-mart plot; car park in front):
  V1_Express    white fascia, blue lettering, red stripe
  V2_Local      light blue fascia, navy lettering
  V3_Stores     green fascia, white lettering, brick
Schools (22.8 x 22.8 m, the game's flats plot; playground in front):
  S1_Victorian_School  red brick board school, gabled wings, bell cupola, railings
  S2_Primary_School    1960s flat roof, ribbon windows, coloured panels, climbing frame
"""
import sys, os
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'remake'))
import vox, remake
from cottages import (Plot, G, colours, ground, path, gable_roof, tree, window, chimney, hedge)

FONT = {   # 3 x 5, rows top to bottom
    'A': ['010', '101', '111', '101', '101'], 'C': ['011', '100', '100', '100', '011'],
    'E': ['111', '100', '110', '100', '111'], 'G': ['011', '100', '101', '101', '011'],
    'H': ['101', '101', '111', '101', '101'], 'I': ['111', '010', '010', '010', '111'],
    'L': ['100', '100', '100', '100', '111'], 'M': ['101', '111', '111', '101', '101'],
    'N': ['101', '111', '111', '111', '101'], 'O': ['010', '101', '101', '101', '010'],
    'P': ['110', '101', '110', '100', '100'], 'R': ['110', '101', '110', '101', '101'],
    'S': ['011', '100', '010', '001', '110'], 'T': ['111', '010', '010', '010', '010'],
    'X': ['101', '101', '010', '101', '101'], 'Y': ['101', '101', '010', '010', '010'],
    ' ': ['000', '000', '000', '000', '000'],
}

def text_width(t):
    return len(t) * 4 - 1

def letters(p, t, x0, y, z_top, col, out=-1):
    """letters on a face looking to -y, standing one voxel proud at y + out (towards the viewer)."""
    x = x0
    for ch in t:
        rows = FONT.get(ch, FONT[' '])
        for r, row in enumerate(rows):
            for c, bit in enumerate(row):
                if bit == '1':
                    p.put(x + c, y + out, z_top - r, col)
        x += 4

def town_cols(p, C):
    C['tarmac'] = [p.c(70, 70, 72), p.c(62, 62, 64), p.c(78, 78, 80)]
    C['line_w'] = [p.c(240, 240, 235)]
    C['line_y'] = [p.c(235, 200, 60)]
    C['fascia_white'] = [p.c(245, 245, 245)]
    C['fascia_blue'] = [p.c(110, 180, 225)]
    C['fascia_green'] = [p.c(40, 120, 70)]
    C['ink_blue'] = [p.c(20, 60, 150)]
    C['ink_navy'] = [p.c(25, 35, 75)]
    C['stripe_red'] = [p.c(200, 30, 40)]
    C['grey_clad'] = [p.c(150, 152, 156), p.c(140, 142, 146)]
    C['shop_glass'] = [p.c(70, 100, 130), p.c(80, 112, 140)]
    C['goods'] = [p.c(200, 60, 50), p.c(240, 200, 60), p.c(60, 140, 70), p.c(240, 240, 240), p.c(60, 90, 170), p.c(230, 130, 40)]
    C['steel'] = [p.c(170, 172, 176)]
    C['rail_green'] = [p.c(35, 75, 50)]
    C['rail_black'] = [p.c(30, 30, 32)]
    C['panel_red'] = [p.c(200, 60, 50)]
    C['panel_yellow'] = [p.c(235, 190, 60)]
    C['panel_blue'] = [p.c(60, 110, 180)]
    C['light_brick'] = [p.c(200, 175, 135), p.c(188, 162, 122), p.c(210, 188, 150)]
    C['astro'] = [p.c(70, 150, 60), p.c(78, 160, 66)]
    C['wood'] = [p.c(120, 85, 55), p.c(105, 72, 45)]
    C['rubber'] = [p.c(60, 110, 160)]
    return C

def car(p, x0, y0, body, glass, black, length=20, width=9):
    p.box(x0, x0 + width, y0, y0 + length, G + 2, G + 6, body)
    p.box(x0 + 1, x0 + width - 1, y0 + 4, y0 + length - 3, G + 6, G + 9, glass)
    p.box(x0 + 1, x0 + width - 1, y0 + 6, y0 + length - 4, G + 9, G + 10, body)
    for wy in (y0 + 3, y0 + length - 6):
        for wx in (x0, x0 + width - 1):
            p.box(wx, wx + 1, wy, wy + 3, G + 1, G + 4, black)

def railings(p, y, x0, x1, gap, cols, h=8):
    for x in range(x0, x1):
        if gap and gap[0] <= x < gap[1]:
            continue
        p.box(x, x + 1, y, y + 1, G + h - 1, G + h, cols)
        p.box(x, x + 1, y, y + 1, G + 2, G + 3, cols)
        if x % 2 == 0:
            p.box(x, x + 1, y, y + 1, G + 1, G + h + 1, cols)
    if gap:
        for x in (gap[0] - 2, gap[1]):
            p.box(x, x + 2, y - 1, y + 1, G + 1, G + h + 2, cols)

# ---------------------------------------------------------------------------------------------------------- stores

def store(name, pal, seed, fascia, ink, word, wall, stripe=None):
    nx, ny, nz = 86, 106, 40
    p = Plot(nx, ny, nz, pal, seed)
    C = town_cols(p, colours(p))
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    # car park: tarmac with white bay lines, a kerb round it, a disabled bay in yellow, cars
    p.box(0, nx, 0, 50, G, G + 1, C['tarmac'])
    for x in range(4, nx - 2, 13):
        p.box(x, x + 1, 22, 44, G, G + 1, C['line_w'])
    p.box(4, nx - 2, 44, 45, G, G + 1, C['line_w'])
    p.box(5, 17, 24, 44, G, G + 1, C['line_y'][:1])
    p.box(6, 16, 25, 43, G, G + 1, C['tarmac'][:1])
    car(p, 20, 24, C['car_red'] if 'car_red' in C else [p.c(180, 40, 40)], C['glass'], C['black'])
    car(p, 46, 23, [p.c(190, 195, 200)], C['glass'], C['black'])
    for x in (0, nx - 1):
        p.box(x, x + 1, 0, 50, G + 1, G + 2, C['concrete'])
    # pavement apron with bollards
    p.box(0, nx, 50, 58, G, G + 1, C['flag'])
    for x in range(6, nx - 4, 8):
        p.box(x, x + 1, 50, 51, G + 1, G + 5, C['steel'])
    # the store: flat roof with a parapet, brick / clad sides, a full-width shop front
    x0, x1, y0, y1 = 3, 83, 58, 104
    zt = G + 1 + 26
    p.box(x0, x1, y0, y1, G + 1, zt, C[wall])
    p.box(x0, x1, y0, y1, zt, zt + 1, C['concrete'])
    p.clear(x0 + 1, x1 - 1, y0 + 1, y1 - 1, zt, zt + 1)
    p.box(x0 + 1, x1 - 1, y0 + 1, y1 - 1, zt - 1, zt, C['slate'])
    # shop front: glass with goods behind, sliding doors, posters
    p.clear(x0 + 2, x1 - 2, y0, y0 + 1, G + 2, G + 16)
    p.box(x0 + 2, x1 - 2, y0 + 1, y0 + 2, G + 2, G + 16, C['shop_glass'])
    for x in range(x0 + 3, x1 - 3):
        for z in range(G + 3, G + 12):
            if (z - G) % 3 != 0 and p.rng.random() < 0.7:
                p.put(x, y0 + 3, z, C['goods'][p.rng.integers(len(C['goods']))])
    for x in range(x0 + 2, x1 - 2, 10):
        p.box(x, x + 1, y0, y0 + 1, G + 1, G + 16, C['steel'])
    dx = (x0 + x1) // 2 - 6
    p.box(dx, dx + 12, y0, y0 + 1, G + 1, G + 15, C['steel'])
    p.box(dx + 1, dx + 11, y0, y0 + 1, G + 1, G + 14, C['shop_glass'][1:])
    p.box(dx + 6, dx + 7, y0, y0 + 1, G + 1, G + 14, C['steel'])
    for x in (x0 + 4, x1 - 12):
        p.box(x, x + 6, y0, y0 + 1, G + 6, G + 13, [C['goods'][p.rng.integers(len(C['goods']))]])
    p.box(x0, x1, y0, y0 + 1, G + 1, G + 2, C['grey_clad'])
    # fascia: a band with the word in the middle (and a stripe under it on the Express)
    p.box(x0 - 1, x1 + 1, y0 - 1, y0 + 1, G + 17, G + 25, C[fascia])
    if stripe:
        p.box(x0 - 1, x1 + 1, y0 - 2, y0 - 1, G + 17, G + 18, C[stripe])
    # (owner, 15 Dec 2026: "Rather just a coloured strip and no text": the fascia is plain colour; a thin band of the
    # ink colour runs along it instead of the word)
    p.box(x0 - 1, x1 + 1, y0 - 2, y0 - 1, G + 21, G + 22, C[ink])
    word = ''
    w = 0
    tx = 0
    for i, ch in enumerate(word):
        rows = FONT.get(ch, FONT[' '])
        for r, row in enumerate(rows):
            for c, bit in enumerate(row):
                if bit == '1':
                    p.box(tx + i * 8 + c * 2, tx + i * 8 + c * 2 + 2, y0 - 2, y0 - 1, G + 23 - r * 2 - 1, G + 23 - r * 2 + 1, C[ink])
    # ATM, a trolley bay, a bin, a newspaper board, roof plant
    p.box(x1 - 6, x1 - 2, y0, y0 + 1, G + 5, G + 11, C['grey_clad'])
    p.box(x1 - 5, x1 - 3, y0 - 1, y0, G + 8, G + 10, C['black'])
    for i in range(4):
        p.box(8 + i * 2, 9 + i * 2, 52, 56, G + 1, G + 5, C['steel'])
    p.box(x1 - 10, x1 - 8, 52, 54, G + 1, G + 6, C['black'])
    p.box(x0 + 14, x0 + 17, 53, 54, G + 1, G + 7, C['white'])
    for x in (x0 + 10, x0 + 40, x0 + 60):
        p.box(x, x + 8, y0 + 20, y0 + 26, zt - 1, zt + 4, C['grey_clad'])
    # grass strip and a hedge along the road edge, open at the entrance
    p.box(0, nx, 0, 3, G, G + 1, C['grass'])
    hedge(p, 0, 0, nx, (30, 56), C['hedge'], h=3)
    return p

# ---------------------------------------------------------------------------------------------------------- schools

def playground(p, C, x0, x1, y0, y1):
    p.box(x0, x1, y0, y1, G, G + 1, C['tarmac'])
    # hopscotch, a circle, a four-square, painted
    hx, hy = x0 + 6, y0 + 4
    for i in range(6):
        p.box(hx + (i % 2) * 4, hx + (i % 2) * 4 + 3, hy + i * 4, hy + i * 4 + 1, G, G + 1, C['line_y'])
        p.box(hx + (i % 2) * 4, hx + (i % 2) * 4 + 1, hy + i * 4, hy + i * 4 + 4, G, G + 1, C['line_y'])
    cx, cy, r = (x0 + x1) // 2, (y0 + y1) // 2, 8
    for x in range(cx - r - 1, cx + r + 2):
        for y in range(cy - r - 1, cy + r + 2):
            d = ((x - cx) ** 2 + (y - cy) ** 2) ** 0.5
            if abs(d - r) < 0.6:
                p.put(x, y, G, C['line_w'][0])
    sx, sy = x1 - 18, y0 + 4
    p.box(sx, sx + 14, sy, sy + 1, G, G + 1, C['line_w'])
    p.box(sx, sx + 14, sy + 13, sy + 14, G, G + 1, C['line_w'])
    p.box(sx, sx + 1, sy, sy + 14, G, G + 1, C['line_w'])
    p.box(sx + 13, sx + 14, sy, sy + 14, G, G + 1, C['line_w'])
    p.box(sx + 7, sx + 8, sy, sy + 14, G, G + 1, C['line_w'])
    p.box(sx, sx + 14, sy + 7, sy + 8, G, G + 1, C['line_w'])

def S1(pal):
    n = 114
    p = Plot(n, n, 80, pal, 51)
    C = town_cols(p, colours(p))
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    playground(p, C, 4, n - 4, 4, 50)
    railings(p, 1, 0, n, (50, 64), C['rail_green'], h=9)
    path(p, 50, 64, 0, 4, C['tarmac'])
    # board school: a long hall with two gabled wings coming forward, tall windows, a bell cupola
    W = C['brick']
    hx0, hx1, hy0, hy1 = 22, 92, 66, 108
    ze = G + 1 + 26
    p.box(hx0, hx1, hy0, hy1, G + 1, ze, W)
    gable_roof(p, hx0, hx1, hy0, hy1, ze, C['slate'], C['slate_ridge'], ov=2, ovx=1, thick=2, gable_wall=W)
    for (a, b) in ((4, 26), (88, 110)):
        p.box(a, b, 52, 108, G + 1, ze, W)
        # gable facing the road: roof ridge along y
        k = 0
        while a - 2 + k <= b + 1 - k:
            p.box(a - 2 + k, a + k, 50, 109, ze + k, ze + k + 1, C['slate'])
            p.box(b - k, b + 2 - k, 50, 109, ze + k, ze + k + 1, C['slate'])
            if a + k < b - k:
                p.box(a + k, b - k, 52, 53, ze + k, ze + k + 1, W)
            k += 1
        p.box((a + b) // 2 - 1, (a + b) // 2 + 1, 50, 109, ze + k - 1, ze + k, C['slate_ridge'])
        # a tall three-light window in the gable, stone heads
        wx = (a + b) // 2 - 6
        for j in range(3):
            window(p, wx + j * 4, 52, G + 5, 4, 18, C['white'], C['glass'], bars=True)
        p.box(wx - 1, wx + 13, 51, 52, G + 23, G + 24, C['pale_stone'])
        p.box(wx - 1, wx + 13, 51, 52, G + 4, G + 5, C['pale_stone'])
        p.box(a, b, 51, 52, G + 1, G + 3, C['pale_stone'])
    for x in range(hx0 + 6, hx1 - 6, 10):
        window(p, x, hy0, G + 6, 6, 15, C['white'], C['glass'], bars=True, head=C['pale_stone'], sill=C['pale_stone'])
    # entrance porch in the middle
    mx = (hx0 + hx1) // 2
    p.box(mx - 6, mx + 6, 58, hy0, G + 1, G + 16, W)
    for k in range(7):
        p.box(mx - 7 + k, mx + 7 - k, 57, hy0, G + 16 + k, G + 17 + k, C['slate'])
    p.clear(mx - 2, mx + 2, 58, 59, G + 1, G + 11)
    p.box(mx - 2, mx + 2, 59, 60, G + 1, G + 11, C['navy_door'])
    p.box(mx - 3, mx + 3, 57, 58, G + 11, G + 12, C['pale_stone'])
    # bell cupola on the ridge, chimneys
    rz = ze + (hy1 - hy0 + 4) // 2
    p.box(mx - 3, mx + 3, 84, 90, rz - 4, rz + 6, C['white'])
    p.clear(mx - 2, mx + 2, 84, 85, rz, rz + 5)
    p.box(mx - 1, mx + 1, 85, 86, rz + 1, rz + 4, C['gold'] if 'gold' in C else [p.c(220, 180, 60)])
    for k in range(5):
        p.box(mx - 4 + k, mx + 4 - k, 83 + k, 91 - k, rz + 6 + k, rz + 7 + k, C['slate'])
    for x in (hx0 + 4, hx1 - 8):
        chimney(p, x, 86, 4, 4, ze, rz + 4, W, C['pale_stone'][:1], C['pot'])
    p.box(mx - 1, mx + 1, 4, 50, G, G + 1, C['flag'])
    tree(p, 12, 30, 12, 6, C['trunk'], C['leaves'])
    tree(p, 100, 34, 12, 6, C['trunk'], C['leaves'])
    return p

def S2(pal):
    n = 114
    p = Plot(n, n, 60, pal, 52)
    C = town_cols(p, colours(p))
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    # a green mesh fence along the road with a gate, a sign board
    for x in range(0, n):
        if 48 <= x < 66:
            continue
        p.box(x, x + 1, 1, 2, G + 1, G + 10, C['rail_green'] if x % 4 == 0 else [p.c(60, 110, 70)])
    p.clear(0, n, 1, 2, G + 3, G + 9)
    for x in range(0, n, 2):
        if not (48 <= x < 66):
            p.box(x, x + 1, 1, 2, G + 3, G + 9, C['rail_green'])
    path(p, 48, 66, 0, 8, C['tarmac'])
    p.box(36, 46, 3, 4, G + 1, G + 9, C['steel'])
    p.box(34, 48, 2, 3, G + 5, G + 11, C['fascia_white'])
    letters(p, 'SCHOOL', 35, 2, G + 10, C['ink_blue'][0], out=-1)
    # playground on the left, a little field and a climbing frame on the right
    playground(p, C, 4, 58, 10, 56)
    p.box(62, n - 4, 10, 56, G, G + 1, C['astro'])
    fx, fy = 80, 22
    p.box(fx, fx + 16, fy, fy + 12, G, G + 1, C['rubber'])
    for (x, y) in ((fx + 1, fy + 1), (fx + 14, fy + 1), (fx + 1, fy + 10), (fx + 14, fy + 10)):
        p.box(x, x + 1, y, y + 1, G + 1, G + 12, C['panel_red'])
    p.box(fx + 1, fx + 15, fy + 1, fy + 11, G + 7, G + 8, C['wood'])
    p.box(fx + 1, fx + 15, fy + 1, fy + 2, G + 11, G + 12, C['panel_yellow'])
    p.box(fx + 1, fx + 15, fy + 10, fy + 11, G + 11, G + 12, C['panel_yellow'])
    for i in range(6):                                                      # slide
        p.box(fx + 15 + i, fx + 16 + i, fy + 4, fy + 7, G + 7 - i, G + 8 - i, C['panel_blue'])
    # the school: flat roof, light brick, ribbon windows, coloured panels under them, a canopy at the entrance
    x0, x1, y0, y1 = 4, 110, 64, 110
    zt = G + 1 + 20
    p.box(x0, x1, y0, y1, G + 1, zt, C['light_brick'])
    p.box(x0 - 1, x1 + 1, y0 - 1, y1 + 1, zt, zt + 2, C['white'])               # fascia board
    p.box(x0, x1, y0, y1, zt + 2, zt + 3, C['slate'])
    panels = [C['panel_red'], C['panel_yellow'], C['panel_blue']]
    i = 0
    for x in range(x0 + 3, x1 - 3, 8):
        if 52 <= x < 66:
            continue
        p.box(x, x + 6, y0, y0 + 1, G + 3, G + 7, panels[i % 3])
        p.clear(x, x + 6, y0, y0 + 1, G + 7, G + 17)
        p.box(x, x + 6, y0 + 1, y0 + 2, G + 7, G + 17, C['glass'])
        p.box(x + 3, x + 4, y0, y0 + 1, G + 7, G + 17, C['white'])
        i += 1
    # a taller hall block at the back
    p.box(70, 108, 84, 110, G + 1, G + 31, C['light_brick'])
    p.box(69, 109, 83, 111, G + 31, G + 33, C['white'])
    for x in range(74, 106, 6):
        p.box(x, x + 4, 83, 84, G + 22, G + 29, C['glass'])
    # entrance with a canopy
    p.clear(54, 64, y0, y0 + 1, G + 1, G + 14)
    p.box(54, 64, y0 + 1, y0 + 2, G + 1, G + 14, C['glass'])
    p.box(58, 60, y0 + 1, y0 + 2, G + 1, G + 12, C['panel_blue'])
    p.box(50, 68, y0 - 8, y0, G + 15, G + 16, C['white'])
    for x in (50, 67):
        p.box(x, x + 1, y0 - 8, y0 - 7, G + 1, G + 15, C['steel'])
    path(p, 54, 64, 8, y0, C['flag'])
    tree(p, 104, 60, 10, 5, C['trunk'], C['leaves'])
    return p

DESIGNS = {
    'V1_Express': lambda pal: store('V1', pal, 61, 'fascia_white', 'ink_blue', 'EXPRESS', 'grey_clad', stripe='stripe_red'),
    'V2_Local': lambda pal: store('V2', pal, 62, 'fascia_blue', 'ink_navy', 'LOCAL', 'light_brick'),
    'V3_Stores': lambda pal: store('V3', pal, 63, 'fascia_green', 'white', 'STORES', 'brick'),
    'S1_Victorian_School': S1,
    'S2_Primary_School': S2,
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
