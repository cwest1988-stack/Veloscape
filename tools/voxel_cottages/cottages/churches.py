"""Four British village churches as voxel models in the Voxel Village pack's style (0.2 m voxels, its palette),
each in a walled churchyard with a lychgate, gravestones and yews. Plot 22 x 19 m (the game's church plot),
pivot = middle of the plot at ground level, front (the road) = glTF +Z = vox y 0.

python churches.py <pack .vox for the palette> <out folder> [--only name,...]

K1 Norman gritstone, square tower with battlements, pinnacles and a clock
K2 Cotswold stone with a broach spire
K3 small flint church with a white timber bellcote and shingled spire (no tower)
K4 Victorian red brick with pale stone dressings, tower with pinnacles
"""
import sys, os
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'remake'))
import vox, remake
from cottages import (Plot, G, colours, ground, path, drystone, gable_roof, tree, porch)

NX, NY, NZ = 110, 95, 160

def church_cols(p, C):
    C['flint'] = [p.c(70, 70, 72), p.c(95, 92, 88), p.c(55, 55, 58), p.c(120, 116, 108), p.c(40, 40, 44)]
    C['stained'] = [p.c(35, 55, 95), p.c(35, 55, 95), p.c(150, 40, 45), p.c(200, 170, 60), p.c(40, 100, 70), p.c(30, 40, 75)]
    C['louvre'] = [p.c(40, 38, 36)]
    C['lead'] = [p.c(110, 115, 120), p.c(100, 104, 110), p.c(122, 126, 130)]
    C['shingle'] = [p.c(120, 100, 75), p.c(105, 88, 65), p.c(135, 115, 88)]
    C['yew'] = [p.c(30, 60, 35), p.c(38, 72, 40), p.c(25, 50, 30)]
    C['grave'] = [p.c(150, 148, 140), p.c(130, 128, 122), p.c(170, 166, 156), p.c(110, 108, 104)]
    C['oak'] = [p.c(95, 65, 40), p.c(80, 55, 35)]
    C['clock'] = [p.c(235, 232, 220)]
    C['gold'] = [p.c(220, 180, 60)]
    C['moss'] = [p.c(90, 110, 60), p.c(75, 95, 50)]
    return C

# ---------------------------------------------------------------------------------------------------------- parts

def lancet_y(p, x, y_face, z, w, h, frame, glass, mull=False):
    """a pointed window in a face looking to -y (front) or +y; y_face = the wall's outer layer."""
    p.box(x - 1, x + w + 1, y_face, y_face + 1, z - 1, z + h + 1, frame)
    for zz in range(z, z + h):
        top = zz - z
        inset = 0
        if top == h - 1:
            inset = (w - 1) // 2
        elif top == h - 2 and w >= 3:
            inset = max(0, (w - 3) // 2)
        p.clear(x + inset, x + w - inset, y_face, y_face + 1, zz, zz + 1)
        for xx in range(x + inset, x + w - inset):
            p.put(xx, y_face + 1, zz, glass[p.rng.integers(len(glass))])
    if mull and w >= 5:
        mx = x + w // 2
        p.box(mx, mx + 1, y_face, y_face + 1, z, z + h - 2, frame)
    p.box(x - 1, x + w + 1, y_face - 1, y_face, z - 1, z, frame)     # sill

def lancet_x(p, x_face, y, z, w, h, frame, glass, inward, mull=False):
    """the same in a face looking to +x / -x; inward = +1 if the building lies at higher x."""
    p.box(x_face, x_face + 1, y - 1, y + w + 1, z - 1, z + h + 1, frame)
    for zz in range(z, z + h):
        top = zz - z
        inset = 0
        if top == h - 1:
            inset = (w - 1) // 2
        elif top == h - 2 and w >= 3:
            inset = max(0, (w - 3) // 2)
        p.clear(x_face, x_face + 1, y + inset, y + w - inset, zz, zz + 1)
        for yy in range(y + inset, y + w - inset):
            p.put(x_face + inward, yy, zz, glass[p.rng.integers(len(glass))])
    if mull and w >= 5:
        my = y + w // 2
        p.box(x_face, x_face + 1, my, my + 1, z, z + h - 2, frame)

def buttress(p, x, y_face, ze, cols, w=2):
    """a stepped buttress on the front face, from the ground to just under the eaves."""
    h = ze - (G + 1)
    p.box(x, x + w, y_face - 3, y_face, G + 1, G + 1 + h // 2, cols)
    p.box(x, x + w, y_face - 2, y_face, G + 1 + h // 2, ze - 3, cols)
    p.box(x, x + w, y_face - 1, y_face, ze - 3, ze - 1, cols)

def battlements(p, x0, x1, y0, y1, z, cols, cap):
    """a parapet ring with merlons every other 2 voxels, and a pinnacle at each corner."""
    p.box(x0, x1, y0, y1, z, z + 2, cols)
    p.clear(x0 + 1, x1 - 1, y0 + 1, y1 - 1, z, z + 2)
    for x in range(x0, x1):
        for y in (y0, y1 - 1):
            if (x - x0) % 4 < 2:
                p.put(x, y, z + 2, cap[0]); p.put(x, y, z + 3, cap[0])
    for y in range(y0, y1):
        for x in (x0, x1 - 1):
            if (y - y0) % 4 < 2:
                p.put(x, y, z + 2, cap[0]); p.put(x, y, z + 3, cap[0])

def pinnacles(p, x0, x1, y0, y1, z, cols, h=8):
    for (x, y) in ((x0, y0), (x1 - 2, y0), (x0, y1 - 2), (x1 - 2, y1 - 2)):
        p.box(x, x + 2, y, y + 2, z, z + h - 2, cols)
        p.box(x, x + 1, y, y + 1, z + h - 2, z + h, cols)

def spire(p, x0, x1, y0, y1, z, height, cols, finial):
    """a broach spire: square layers shrinking evenly to a point over height voxels."""
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    half = (x1 - x0) / 2
    for k in range(height):
        hh = half * (1 - k / height)
        if hh < 0.5:
            p.box(int(cx) - 1, int(cx) + 1, int(cy) - 1, int(cy) + 1, z + k, z + k + 1, cols)
            continue
        a, b = int(round(cx - hh)), int(round(cx + hh))
        c, d = int(round(cy - hh)), int(round(cy + hh))
        p.box(a, b, c, d, z + k, z + k + 1, cols)
    p.box(int(cx) - 1, int(cx) + 1, int(cy) - 1, int(cy) + 1, z + height, z + height + 4, finial)
    p.box(int(cx) - 2, int(cx) + 2, int(cy) - 1, int(cy) + 1, z + height + 2, z + height + 3, finial)

def clock(p, cx, y_face, cz, C):
    for dx in range(-3, 4):
        for dz in range(-3, 4):
            if dx * dx + dz * dz <= 10:
                p.put(cx + dx, y_face - 1, cz + dz, C['clock'][0])
    for dz in range(0, 3):
        p.put(cx, y_face - 2, cz + dz, C['black'][0])
    for dx in range(0, 3):
        p.put(cx + dx, y_face - 2, cz, C['black'][0])
    for (dx, dz) in ((0, 3), (3, 0), (0, -3), (-3, 0)):
        p.put(cx + dx, y_face - 2, cz + dz, C['gold'][0])

def belfry(p, x0, x1, y0, y1, z, cols, louvre):
    """louvred openings near the top of the tower on all four faces."""
    w = 4
    mx = (x0 + x1) // 2 - w // 2
    my = (y0 + y1) // 2 - w // 2
    for (yf, out) in ((y0, -1), (y1 - 1, 1)):
        lancet_y(p, mx, yf, z, w, 10, cols, louvre)
    for (xf, inw) in ((x0, 1), (x1 - 1, -1)):
        lancet_x(p, xf, my, z, w, 10, cols, louvre, inw)

def lychgate(p, x0, x1, y, roof, ridge, oak):
    """oak posts each side of the churchyard gap and a little pitched roof over it (ridge along x)."""
    for x in (x0, x1 - 2):
        p.box(x, x + 2, y, y + 2, G + 1, G + 12, oak)
        p.box(x, x + 2, y + 5, y + 7, G + 1, G + 12, oak)
    p.box(x0, x1, y, y + 7, G + 12, G + 13, oak)
    gable_roof(p, x0, x1, y, y + 7, G + 13, roof, ridge, ov=2, ovx=2, thick=2)
    for x in range(x0 + 2, x1 - 2):                          # the gates, half open
        if x < x0 + 4 or x >= x1 - 4:
            p.box(x, x + 1, y + 3, y + 4, G + 2, G + 7, oak)

def gravestone(p, x, y, C, kind):
    if kind == 0:     # upright headstone
        h = int(p.rng.integers(3, 5))
        p.box(x, x + 2, y, y + 1, G + 1, G + 1 + h, C['grave'])
        if p.rng.random() < 0.4:
            p.put(x, y, G + h, C['moss'][0])
    elif kind == 1:   # cross
        p.box(x + 1, x + 2, y, y + 1, G + 1, G + 6, C['grave'])
        p.box(x, x + 3, y, y + 1, G + 4, G + 5, C['grave'])
    else:             # table tomb
        p.box(x, x + 3, y, y + 5, G + 1, G + 3, C['grave'])
        p.box(x - 1, x + 4, y - 1, y + 6, G + 3, G + 4, C['grave'][2:3])

def churchyard(p, C, wall, cap, gate_x, keep):
    """boundary walls, a lychgate on the road side, a path to the porch, gravestones and yews. keep = boxes to
    stay clear of (x0, x1, y0, y1)."""
    nx, ny = p.nx, p.ny
    drystone(p, 0, 0, nx, (gate_x, gate_x + 10), C[wall], C[cap], h=4)
    for x in (0, nx - 2):
        p.box(x, x + 2, 0, ny, G + 1, G + 5, C[wall])
        p.box(x, x + 2, 0, ny, G + 5, G + 6, C[cap])
    p.box(0, nx, ny - 2, ny, G + 1, G + 5, C[wall])
    p.box(0, nx, ny - 2, ny, G + 5, G + 6, C[cap])
    lychgate(p, gate_x - 2, gate_x + 12, 0, C['tile'] if wall in ('brick',) else C['slate'], C['slate_ridge'], C['oak'])

    def clear_of(x0, x1, y0, y1):
        for (a, b, c, d) in keep:
            if x0 < b + 2 and x1 > a - 2 and y0 < d + 2 and y1 > c - 2:
                return False
        return 3 <= x0 and x1 <= nx - 3 and 4 <= y0 and y1 <= ny - 3
    # yews either side of the path, in the corners
    for (tx, ty) in ((gate_x - 16, 14), (gate_x + 24, 12), (6, ny - 14), (nx - 12, ny - 12)):
        if clear_of(tx - 4, tx + 6, ty - 4, ty + 6):
            tree(p, tx, ty, 6, 5, C['trunk'], C['yew'])
    # gravestones in loose rows
    for y in range(8, ny - 4, 6):
        for x in range(4, nx - 6, 5):
            if p.rng.random() > 0.55:
                continue
            jx = x + int(p.rng.integers(0, 2))
            kind = 0 if p.rng.random() < 0.72 else (1 if p.rng.random() < 0.6 else 2)
            w, d = (3, 6) if kind == 2 else (3, 2)
            if not clear_of(jx, jx + w, y, y + d):
                continue
            if np.any(p.g[jx:jx + w, y:y + d, G + 1:G + 8] != 0):
                continue
            gravestone(p, jx, y, C, kind)

# ---------------------------------------------------------------------------------------------------------- the church

def church(name, pal, seed, wall, dress, roof, ridge, tower, extras):
    p = Plot(NX, NY, NZ, pal, seed)
    C = church_cols(p, colours(p))
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    W, D = C[wall], C[dress]
    small = tower == 'bellcote'
    # nave, chancel, tower footprints (x along the road)
    nx0, nx1, ny0, ny1 = (28, 82, 44, 74) if not small else (24, 76, 46, 74)
    nze = G + 1 + (32 if not small else 26)
    cx0, cx1, cy0, cy1 = nx1, nx1 + (20 if not small else 16), ny0 + 4, ny1 - 4
    cze = nze - 6
    tx0, tx1, ty0, ty1 = 8, nx0, ny0 + 3, ny1 - 3
    # nave and chancel
    p.box(nx0, nx1, ny0, ny1, G + 1, nze, W)
    p.box(cx0, cx1, cy0, cy1, G + 1, cze, W)
    p.box(nx0 - 1, cx1 + 1, ny0 - 1, ny1 + 1, G + 1, G + 3, D)            # plinth
    p.clear(nx1 + 1, cx1 + 1, ny0 - 1, cy0, G + 1, G + 3)
    p.clear(nx1 + 1, cx1 + 1, cy1, ny1 + 1, G + 1, G + 3)
    gable_roof(p, nx0, nx1, ny0, ny1, nze, C[roof], C[ridge], ov=2, ovx=1, thick=2, gable_wall=W)
    gable_roof(p, cx0, cx1, cy0, cy1, cze, C[roof], C[ridge], ov=2, ovx=1, thick=2, gable_wall=W)
    # coped gable ends
    for (x0, y0, y1, ze) in ((nx0, ny0, ny1, nze), (nx1 - 1, ny0, ny1, nze), (cx1 - 1, cy0, cy1, cze)):
        k = 0
        while y0 - 2 + k <= y1 + 1 - k:
            p.box(x0, x0 + 1, y0 - 2 + k, y0 + k, ze + k, ze + k + 1, D)
            p.box(x0, x0 + 1, y1 - k, y1 + 2 - k, ze + k, ze + k + 1, D)
            k += 1
        mid = (y0 + y1) // 2
        p.box(x0, x0 + 1, mid - 1, mid + 1, ze + k - 1, ze + k + 4, D)        # cross on the apex
        p.box(x0, x0 + 1, mid - 2, mid + 2, ze + k + 1, ze + k + 2, D)
    # nave windows and buttresses on the front, back windows
    nw = 4 if not small else 3
    wins = range(nx0 + 6, nx1 - 6, 11 if not small else 12)
    porch_x = nx0 + (nx1 - nx0) // 2 - 5
    for x in wins:
        if porch_x - 3 < x < porch_x + 12:
            continue
        lancet_y(p, x, ny0, G + 10, nw, 15 if not small else 12, D, C['stained'])
        lancet_y(p, x, ny1 - 1, G + 10, nw, 15 if not small else 12, D, C['stained'])
    if not small:
        for x in (nx0, nx1 - 2) + tuple(x - 4 for x in wins if not (porch_x - 3 < x < porch_x + 12))[1:]:
            buttress(p, x, ny0, nze, D)
    # chancel windows and the big east window
    lancet_y(p, cx0 + 6, cy0, G + 9, 3, 11, D, C['stained'])
    lancet_x(p, cx1 - 1, (cy0 + cy1) // 2 - 4, G + 7, 9, 17 if not small else 14, D, C['stained'], -1, mull=True)
    # porch with a pointed doorway
    porch(p, porch_x, ny0, 11, 8, 13, W, C[roof], C[ridge])
    p.clear(porch_x + 3, porch_x + 8, ny0 - 8, ny0 - 7, G + 1, G + 10)
    p.box(porch_x + 3, porch_x + 8, ny0 - 8, ny0 - 7, G + 10, G + 11, D)
    p.clear(porch_x + 4, porch_x + 7, ny0 - 8, ny0 - 7, G + 10, G + 11)
    p.box(porch_x + 3, porch_x + 8, ny0, ny0 + 1, G + 1, G + 10, C['oak'])   # church door inside
    path(p, porch_x + 3, porch_x + 8, 0, ny0, C['flag'])
    # west end: tower, or a bellcote on the nave gable
    keep = [(tx0 - 2, cx1 + 2, ny0 - 9, ny1 + 2)]
    if tower in ('tower', 'spire', 'victorian'):
        th = 70 if tower != 'spire' else 62
        tz = G + 1 + th
        p.box(tx0, tx1, ty0, ty1, G + 1, tz, W)
        p.box(tx0 - 1, tx1 + 1, ty0 - 1, ty1 + 1, G + 1, G + 4, D)
        for z in range(G + 18, tz, 18):                                      # string courses
            p.box(tx0 - 1, tx1 + 1, ty0 - 1, ty1 + 1, z, z + 1, D)
            p.clear(tx0, tx1, ty0, ty1, z, z + 1)
            p.box(tx0, tx1, ty0, ty1, z, z + 1, W)
        for (x, y) in ((tx0, ty0), (tx1 - 2, ty0), (tx0, ty1 - 2), (tx1 - 2, ty1 - 2)):   # corner buttresses
            p.box(x - 1, x + 3, y - 1 if y == ty0 else y, y + 2 if y == ty0 else y + 3, G + 1, tz - 16, W if tower != 'victorian' else D)
        mx = (tx0 + tx1) // 2
        lancet_x(p, tx0, (ty0 + ty1) // 2 - 3, G + 14, 6, 16, D, C['stained'], 1, mull=True)    # west window
        lancet_y(p, mx - 2, ty0, G + 40, 4, 8, D, C['glass'])
        belfry(p, tx0, tx1, ty0, ty1, tz - 15, D, C['louvre'])
        if extras.get('clock'):
            clock(p, mx, ty0, tz - 24, C)
        if tower == 'spire':
            p.box(tx0 - 1, tx1 + 1, ty0 - 1, ty1 + 1, tz, tz + 2, D)
            spire(p, tx0, tx1, ty0, ty1, tz + 2, 60, C[extras.get('spire', 'lead')], C['gold'])
        else:
            battlements(p, tx0 - 1, tx1 + 1, ty0 - 1, ty1 + 1, tz, D, D)
            pinnacles(p, tx0 - 1, tx1 + 1, ty0 - 1, ty1 + 1, tz + 2, D, h=10 if tower == 'victorian' else 7)
            p.box(mx, mx + 1, (ty0 + ty1) // 2, (ty0 + ty1) // 2 + 1, tz, tz + 10, C['black'])     # flagpole / vane
            p.box(mx - 2, mx + 3, (ty0 + ty1) // 2, (ty0 + ty1) // 2 + 1, tz + 8, tz + 9, C['gold'])
    else:
        # bellcote: a white timber turret astride the west end of the ridge, with a shingled spire
        rz = nze + (ny1 - ny0 + 4) // 2
        by0, by1 = (ny0 + ny1) // 2 - 4, (ny0 + ny1) // 2 + 4
        bx0, bx1 = nx0 + 2, nx0 + 10
        p.box(bx0, bx1, by0, by1, rz - 6, rz + 8, C['white'])
        for (yf, x) in ((by0, bx0 + 2), (by1 - 1, bx0 + 2)):
            p.box(x, x + 4, yf, yf + 1, rz + 1, rz + 6, C['louvre'])
        p.box(bx0 - 1, bx1 + 1, by0 - 1, by1 + 1, rz + 8, rz + 9, C['white'])
        spire(p, bx0 - 1, bx1 + 1, by0 - 1, by1 + 1, rz + 9, 24, C['shingle'], C['gold'])
        lancet_x(p, nx0, (ny0 + ny1) // 2 - 3, G + 9, 6, 13, D, C['stained'], 1, mull=True)
        keep = [(nx0 - 2, cx1 + 2, ny0 - 9, ny1 + 2)]
    gate_x = porch_x
    churchyard(p, C, extras.get('yard_wall', wall), dress, gate_x, keep + [(porch_x + 2, porch_x + 9, 0, ny0)])
    return p

DESIGNS = {
    'K1_Norman_Gritstone': lambda pal: church('K1', pal, 31, 'grit', 'pale_stone', 'slate', 'slate_ridge', 'tower',
                                              {'clock': True}),
    'K2_Cotswold_Spire': lambda pal: church('K2', pal, 32, 'cots', 'pale_stone', 'cots_roof', 'slate_ridge', 'spire',
                                            {'spire': 'cots'}),
    'K3_Flint_Bellcote': lambda pal: church('K3', pal, 33, 'flint', 'pale_stone', 'tile', 'tile_ridge', 'bellcote',
                                            {'yard_wall': 'flint'}),
    'K4_Victorian_Brick': lambda pal: church('K4', pal, 34, 'brick', 'pale_stone', 'slate', 'slate_ridge', 'victorian',
                                             {'clock': True, 'yard_wall': 'brick'}),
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
