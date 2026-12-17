"""Seven British cottages as voxel models in the Voxel Village pack's style (0.2 m voxels, its palette, a plot with a
garden; pivot = middle of the plot at ground level, front of the plot = glTF +Z).

python cottages.py <pack .vox for the palette> <out folder> [--only name,...]
Writes <out>/<name>.glb and <name>.vox-like preview data (none). Five detached cottages (C1-C5) and two row cottages
(C6-C7, party walls both sides, roof right across, for the village terraces).
"""
import sys, os
import numpy as np
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'remake'))
import vox, remake

G = 3          # top layer of the ground (grass); walls start at G + 1

class Plot:
    def __init__(self, nx, ny, nz, pal, seed):
        self.g = np.zeros((nx, ny, nz), np.uint8)
        self.rng = np.random.default_rng(seed)
        self.pal = pal
        self.nx, self.ny, self.nz = nx, ny, nz

    def c(self, *rgb):
        """nearest palette index (1-based) to an RGB colour."""
        p = self.pal[:255, :3].astype(int)
        return int(np.argmin(((p - np.array(rgb)) ** 2).sum(1))) + 1

    def pick(self, cols, shape):
        cols = cols if isinstance(cols, (list, tuple)) else [cols]
        if len(cols) == 1:
            return np.full(shape, cols[0], np.uint8)
        w = np.array([3] + [1] * (len(cols) - 1), float)       # the first colour most often
        return np.array(cols, np.uint8)[self.rng.choice(len(cols), size=shape, p=w / w.sum())]

    def box(self, x0, x1, y0, y1, z0, z1, cols, only_empty=False):
        x0, y0, z0 = max(x0, 0), max(y0, 0), max(z0, 0)
        x1, y1, z1 = min(x1, self.nx), min(y1, self.ny), min(z1, self.nz)
        if x1 <= x0 or y1 <= y0 or z1 <= z0:
            return
        sub = self.pick(cols, (x1 - x0, y1 - y0, z1 - z0))
        if only_empty:
            cur = self.g[x0:x1, y0:y1, z0:z1]
            sub = np.where(cur == 0, sub, cur)
        self.g[x0:x1, y0:y1, z0:z1] = sub

    def clear(self, x0, x1, y0, y1, z0, z1):
        self.g[max(x0, 0):x1, max(y0, 0):y1, max(z0, 0):z1] = 0

    def put(self, x, y, z, col):
        if 0 <= x < self.nx and 0 <= y < self.ny and 0 <= z < self.nz:
            self.g[x, y, z] = col

# ---------------------------------------------------------------------------------------------------------- parts

def ground(p, grass, dirt, stone):
    p.box(0, p.nx, 0, p.ny, 0, 1, stone)
    p.box(0, p.nx, 0, p.ny, 1, G, dirt)
    p.box(0, p.nx, 0, p.ny, G, G + 1, grass)

def path(p, x0, x1, y0, y1, cols):
    p.box(x0, x1, y0, y1, G, G + 1, cols)

def picket(p, y, x0, x1, gap, white):
    for x in range(x0, x1):
        if gap[0] <= x < gap[1]:
            continue
        p.box(x, x + 1, y, y + 1, G + 1, G + 3, white)       # rail height
        if x % 2 == 0:
            p.box(x, x + 1, y, y + 1, G + 1, G + 5, white)   # pale
    for x in (gap[0] - 1, gap[1]):
        p.box(x, x + 1, y, y + 1, G + 1, G + 6, white)       # gate posts

def drystone(p, y, x0, x1, gap, cols, cap, h=4):
    for x in range(x0, x1):
        if gap[0] <= x < gap[1]:
            continue
        p.box(x, x + 1, y, y + 2, G + 1, G + 1 + h, cols)
        p.box(x, x + 1, y, y + 2, G + 1 + h, G + 2 + h, cap)
    for x in (gap[0] - 1, gap[1]):
        p.box(x, x + 1, y, y + 2, G + 1, G + 3 + h, cap)

def hedge(p, y, x0, x1, gap, greens, h=5):
    for x in range(x0, x1):
        if gap[0] <= x < gap[1]:
            continue
        p.box(x, x + 1, y, y + 3, G + 1, G + 1 + h, greens)
    # a ragged top
    for x in range(x0, x1):
        if not (gap[0] <= x < gap[1]) and p.rng.random() < 0.4:
            p.box(x, x + 1, y + 1, y + 2, G + 1 + h, G + 2 + h, greens)

def side_fence(p, x, y0, y1, cols, h=6):
    p.box(x, x + 1, y0, y1, G + 1, G + 1 + h, cols)

def flowers(p, x0, x1, y0, y1, greens, blooms, density=0.55):
    p.box(x0, x1, y0, y1, G, G + 1, greens[-1:])      # soil / dark leaves under the bed
    for x in range(x0, x1):
        for y in range(y0, y1):
            r = p.rng.random()
            if r < density:
                p.box(x, x + 1, y, y + 1, G + 1, G + 2 + int(p.rng.random() < 0.4), greens)
                if p.rng.random() < 0.55:
                    top = G + 2 + int(p.g[x, y, G + 2] != 0)
                    p.put(x, y, top, blooms[p.rng.integers(len(blooms))])

def veg_patch(p, x0, x1, y0, y1, soil, greens):
    p.box(x0, x1, y0, y1, G, G + 1, soil)
    for y in range(y0 + 1, y1 - 1, 3):
        for x in range(x0 + 1, x1 - 1):
            if p.rng.random() < 0.8:
                p.box(x, x + 1, y, y + 1, G + 1, G + 2 + int(p.rng.random() < 0.3), greens)

def tree(p, cx, cy, h, r, trunk, leaves):
    p.box(cx, cx + 2, cy, cy + 2, G + 1, G + 1 + h, trunk)
    zc = G + h + r - 1
    for x in range(cx - r, cx + r + 2):
        for y in range(cy - r, cy + r + 2):
            for z in range(zc - r, zc + r + 1):
                d = ((x - cx - 0.5) / (r + 0.5)) ** 2 + ((y - cy - 0.5) / (r + 0.5)) ** 2 + ((z - zc) / (r * 0.85)) ** 2
                if d < 1.0 - 0.25 * p.rng.random():
                    p.put(x, y, z, leaves[0] if p.rng.random() < 0.6 else leaves[p.rng.integers(len(leaves))])

def shed(p, x0, y0, w, d, wood, roof):
    p.box(x0, x0 + w, y0, y0 + d, G + 1, G + 9, wood)
    p.box(x0 - 1, x0 + w + 1, y0 - 1, y0 + d + 1, G + 9, G + 10, roof)
    p.box(x0 + w // 2 - 1, x0 + w // 2 + 1, y0 - 1, y0, G + 1, G + 7, wood[-1:])   # door

def walls(p, x0, x1, y0, y1, z1, cols):
    p.box(x0, x1, y0, y1, G + 1, z1, cols)

def gable_roof(p, x0, x1, y0, y1, ze, cols, ridge, ov=2, ovx=1, thick=2, gable_wall=None, round_eaves=False):
    """ridge along x. Each layer one voxel up and one in (45 degrees). Gable triangles filled with gable_wall."""
    k = 0
    while True:
        a = y0 - ov + k
        b = y1 + ov - 1 - k
        if a > b:
            break
        z = ze + k
        top = a + thick >= b - thick + 1
        if top:
            p.box(x0 - ovx, x1 + ovx, a, b + 1, z, z + 1, ridge)
        else:
            p.box(x0 - ovx, x1 + ovx, a, a + thick, z, z + 1, cols)
            p.box(x0 - ovx, x1 + ovx, b - thick + 1, b + 1, z, z + 1, cols)
        if gable_wall is not None:
            ga, gb = max(a + thick, y0), min(b - thick + 1, y1)
            if ga < gb:
                p.box(x0, x0 + 1, ga, gb, z, z + 1, gable_wall)
                p.box(x1 - 1, x1, ga, gb, z, z + 1, gable_wall)
        k += 1
    if round_eaves:      # thatch: the eaves roll under
        p.box(x0 - ovx, x1 + ovx, y0 - ov, y0 - ov + 1, ze - 1, ze, cols)
        p.box(x0 - ovx, x1 + ovx, y1 + ov - 1, y1 + ov, ze - 1, ze, cols)
    return ze + k  # height above the ridge

def ridge_z(y0, y1, ze, ov=2):
    return ze + (y1 - y0 + 2 * ov) // 2

def window(p, x, y_face, z, w, h, frame, glass, sill=None, bars=True, head=None, recess=1):
    """a window in the front face (y_face = the wall's outer layer; front faces -y)."""
    p.box(x, x + w, y_face, y_face + recess, z, z + h, frame)
    p.clear(x + 1, x + w - 1, y_face, y_face + recess, z + 1, z + h - 1)
    p.box(x + 1, x + w - 1, y_face + recess, y_face + recess + 1, z + 1, z + h - 1, glass)
    if bars:
        mx = x + w // 2
        p.box(mx, mx + 1, y_face + recess, y_face + recess + 1, z + 1, z + h - 1, frame)
        mz = z + h // 2
        p.box(x + 1, x + w - 1, y_face + recess, y_face + recess + 1, mz, mz + 1, frame)
    if sill is not None:
        p.box(x - 1, x + w + 1, y_face - 1, y_face, z - 1, z, sill)
    if head is not None:
        p.box(x - 1, x + w + 1, y_face - 1, y_face + 1, z + h, z + h + 1, head)

def back_window(p, x, y_face, z, w, h, frame, glass):
    """a window in the back face (y_face = the wall's outer layer on the back, faces +y)."""
    p.box(x, x + w, y_face, y_face + 1, z, z + h, frame)
    p.box(x + 1, x + w - 1, y_face, y_face + 1, z + 1, z + h - 1, glass)

def side_window(p, x_face, y, z, w, h, frame, glass, outward):
    p.box(x_face, x_face + 1, y, y + w, z, z + h, frame)
    p.box(x_face, x_face + 1, y + 1, y + w - 1, z + 1, z + h - 1, glass)

def door(p, x, y_face, w, h, col, frame, step, knob=None, fan=None):
    p.box(x - 1, x + w + 1, y_face, y_face + 1, G + 1, G + 2 + h, frame)
    p.clear(x, x + w, y_face, y_face + 1, G + 1, G + 1 + h)
    p.box(x, x + w, y_face + 1, y_face + 2, G + 1, G + 1 + h, col)
    if fan is not None:
        p.box(x, x + w, y_face + 1, y_face + 2, G + h - 1, G + 1 + h, fan)
    if knob is not None:
        p.put(x + w - 2, y_face, G + 1 + h // 2, knob)
    p.box(x - 1, x + w + 1, y_face - 1, y_face, G + 1, G + 2, step)

def chimney(p, x0, y0, w, d, z0, z1, cols, cap, pots):
    p.box(x0, x0 + w, y0, y0 + d, z0, z1, cols)
    p.box(x0 - 1, x0 + w + 1, y0 - 1, y0 + d + 1, z1, z1 + 1, cap)
    for i in range(max(1, w // 3)):
        px = x0 + 1 + i * 3
        if px < x0 + w:
            p.box(px, px + 1, y0 + d // 2, y0 + d // 2 + 1, z1 + 1, z1 + 3, pots)

def dormer(p, x, y_wall, w, z, cols_roof, cheek, frame, glass, ridge):
    """a small gabled dormer on the front slope: its face sits over the front wall."""
    p.box(x, x + w, y_wall, y_wall + 6, z, z + 7, cheek)
    window(p, x + 1, y_wall, z + 1, w - 2, 5, frame, glass, bars=True)
    for k in range(w // 2 + 1):
        p.box(x - 1 + k, x + w + 1 - k, y_wall - 1, y_wall + 7, z + 7 + k, z + 8 + k, cols_roof)
    p.box(x + w // 2 - 1, x + w // 2 + 1, y_wall - 1, y_wall + 7, z + 7 + w // 2, z + 8 + w // 2, ridge)

def eyebrow(p, x, y_wall, w, z, thatch, frame, glass):
    """a thatched eyebrow dormer: the thatch swells over a small window."""
    window(p, x + 2, y_wall, z, w - 4, 4, frame, glass, bars=True)
    for i in range(w):
        bump = int(round(2.5 * np.sin(np.pi * (i + 0.5) / w)))
        p.box(x + i, x + i + 1, y_wall - 2, y_wall + 2, z + 4, z + 5 + bump, thatch)

def porch(p, x, y_face, w, depth, h, wall, roof, ridge, open_front=False):
    p.box(x, x + w, y_face - depth, y_face, G + 1, G + 1 + h, wall)
    p.clear(x + 1, x + w - 1, y_face - depth, y_face, G + 1, G + h - 1)
    if open_front:
        p.clear(x + 1, x + w - 1, y_face - depth, y_face - depth + 1, G + 1, G + h)
    for k in range(w // 2 + 1):
        p.box(x - 1 + k, x + w + 1 - k, y_face - depth - 1, y_face, G + 1 + h + k, G + 2 + h + k, roof)
    p.box(x + w // 2 - 1, x + w // 2 + 1, y_face - depth - 1, y_face, G + 1 + h + w // 2, G + 2 + h + w // 2, ridge)

def climber(p, x0, x1, y_face, z0, z1, leaves, blooms, density=0.5):
    for x in range(x0, x1):
        for z in range(z0, z1):
            if p.g[x, y_face, z] != 0 and p.rng.random() < density * (1.0 - 0.6 * (z - z0) / max(z1 - z0, 1)):
                p.put(x, y_face - 1, z, blooms[p.rng.integers(len(blooms))] if p.rng.random() < 0.3 else leaves[p.rng.integers(len(leaves))])

def window_box(p, x, y_face, z, w, wood, greens, blooms):
    p.box(x, x + w, y_face - 2, y_face, z - 1, z, wood)
    for i in range(w):
        p.put(x + i, y_face - 2, z, greens[0] if p.rng.random() < 0.5 else blooms[p.rng.integers(len(blooms))])

# ---------------------------------------------------------------------------------------------------------- designs

def colours(p):
    C = {}
    C['grass'] = [p.c(84, 150, 52), p.c(70, 130, 45), p.c(100, 165, 60)]
    C['dirt'] = [p.c(110, 75, 45), p.c(95, 62, 38)]
    C['bed'] = [p.c(60, 110, 40), p.c(45, 85, 35), p.c(80, 55, 35)]
    C['stone_base'] = [p.c(120, 115, 110)]
    C['white'] = [p.c(240, 238, 230), p.c(228, 226, 216), p.c(247, 246, 240)]
    C['wash'] = [p.c(236, 234, 224), p.c(226, 222, 210), p.c(244, 242, 234), p.c(214, 210, 198)]
    C['thatch'] = [p.c(196, 160, 90), p.c(180, 140, 75), p.c(210, 175, 105), p.c(165, 128, 70)]
    C['thatch_ridge'] = [p.c(150, 112, 60), p.c(130, 96, 52)]
    C['slate'] = [p.c(70, 75, 85), p.c(60, 64, 74), p.c(82, 88, 98)]
    C['slate_ridge'] = [p.c(50, 52, 60)]
    C['tile'] = [p.c(205, 110, 65), p.c(190, 98, 58), p.c(215, 125, 75), p.c(180, 90, 52)]
    C['tile_ridge'] = [p.c(110, 48, 32)]
    C['brick'] = [p.c(140, 62, 45), p.c(125, 55, 40), p.c(155, 75, 55), p.c(112, 50, 38)]
    C['cots'] = [p.c(214, 186, 130), p.c(200, 170, 115), p.c(225, 200, 145), p.c(190, 160, 108)]
    C['cots_roof'] = [p.c(150, 140, 120), p.c(135, 125, 108), p.c(165, 152, 130), p.c(120, 112, 98)]
    C['grit'] = [p.c(120, 112, 100), p.c(105, 98, 88), p.c(135, 126, 112), p.c(95, 88, 80)]
    C['pale_stone'] = [p.c(200, 192, 175), p.c(185, 178, 160)]
    C['grey_stone'] = [p.c(150, 148, 140), p.c(130, 128, 122), p.c(165, 162, 152)]
    C['black'] = [p.c(35, 35, 38)]
    C['glass'] = [p.c(35, 55, 95)]
    C['flag'] = [p.c(185, 180, 168), p.c(170, 165, 152)]
    C['gravel'] = [p.c(175, 165, 145), p.c(160, 150, 130)]
    C['hedge'] = [p.c(45, 95, 40), p.c(55, 110, 45), p.c(38, 80, 35)]
    C['leaves'] = [p.c(60, 120, 45), p.c(75, 140, 55), p.c(50, 100, 40)]
    C['trunk'] = [p.c(100, 70, 45), p.c(85, 58, 38)]
    C['wood'] = [p.c(120, 85, 55), p.c(105, 72, 45)]
    C['blooms'] = [p.c(220, 90, 140), p.c(240, 210, 60), p.c(240, 240, 240), p.c(140, 90, 200), p.c(210, 40, 50)]
    C['roses'] = [p.c(210, 40, 50), p.c(220, 90, 140), p.c(235, 160, 180)]
    C['lavender'] = [p.c(140, 90, 200), p.c(120, 80, 180)]
    C['pot'] = [p.c(200, 110, 60)]
    C['green_door'] = [p.c(40, 95, 60)]
    C['navy_door'] = [p.c(35, 45, 90)]
    C['red_door'] = [p.c(170, 35, 40)]
    C['plum_door'] = [p.c(95, 40, 70)]
    C['teal_door'] = [p.c(30, 105, 110)]
    C['yellow_door'] = [p.c(235, 195, 60)]
    C['brass'] = [p.c(230, 190, 60)]
    C['soil'] = [p.c(90, 60, 38), p.c(75, 50, 32)]
    C['pebble'] = [p.c(200, 190, 170), p.c(185, 175, 155), p.c(215, 205, 185), p.c(170, 160, 142)]
    C['cream'] = [p.c(235, 225, 195), p.c(225, 214, 182), p.c(242, 233, 205)]
    C['buff'] = [p.c(210, 175, 120), p.c(195, 160, 105), p.c(222, 190, 135), p.c(185, 150, 98)]
    C['tarmac'] = [p.c(70, 70, 72), p.c(62, 62, 64), p.c(80, 80, 82)]
    C['block'] = [p.c(165, 80, 60), p.c(150, 72, 55), p.c(180, 95, 70)]
    C['concrete'] = [p.c(185, 182, 175), p.c(170, 168, 160)]
    C['car_blue'] = [p.c(40, 80, 170)]
    C['car_red'] = [p.c(180, 40, 40)]
    C['car_silver'] = [p.c(190, 195, 200)]
    C['car_green'] = [p.c(40, 110, 70)]
    C['car_white'] = [p.c(240, 240, 240)]
    return C

def detached(name, pal, seed, wall, roof, ridge, roof_kind, frame, door_col, front, extras, eaves=16, stone_trim=None):
    nx, ny, nz = 46, 70, 64
    p = Plot(nx, ny, nz, pal, seed)
    C = colours(p)
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    x0, x1, y0, y1 = 4, 42, 15, 42
    ze = G + 1 + eaves
    walls(p, x0, x1, y0, y1, ze, C[wall])
    if stone_trim:
        for z in range(G + 1, ze, 4):        # quoins on the front corners
            p.box(x0, x0 + 2, y0, y0 + 1, z, z + 2, C[stone_trim])
            p.box(x1 - 2, x1, y0, y0 + 1, z, z + 2, C[stone_trim])
    thick = 3 if roof_kind == 'thatch' else 2
    ov = 3 if roof_kind == 'thatch' else 2
    gable_roof(p, x0, x1, y0, y1, ze, C[roof], C[ridge], ov=ov, ovx=1 if roof_kind != 'thatch' else 2, thick=thick,
               gable_wall=C[wall], round_eaves=roof_kind == 'thatch')
    rz = ridge_z(y0, y1, ze, ov)
    # chimneys at both gable ends
    chim = C['brick'] if wall in ('wash', 'brick') else C[wall]
    for cx in (x0 + 1, x1 - 5):
        chimney(p, cx, (y0 + y1) // 2 - 2, 4, 4, ze, rz + 4, chim, C['pale_stone'][:1], C['pot'])
    # front: door in the middle, windows either side (ground floor), upper windows / dormers
    dx = (x0 + x1) // 2 - 2
    gz = G + 4
    for wx in (x0 + 5, x1 - 13):
        window(p, wx, y0, gz, 8, 8, C[frame], C['glass'], sill=C['pale_stone'], head=C[stone_trim] if stone_trim else None)
    up = extras.get('upper')
    if up == 'eyebrow':
        for wx in (x0 + 4, x1 - 14):
            eyebrow(p, wx, y0 + 1, 10, ze - 5, C[roof], C[frame], C['glass'])
    elif up == 'dormer':
        for wx in (x0 + 5, x1 - 13):
            dormer(p, wx, y0 - 1, 8, ze - 1, C[roof], C[wall], C[frame], C['glass'], C[ridge])
    elif up == 'windows':
        for wx in (x0 + 5, (x0 + x1) // 2 - 3, x1 - 12):
            window(p, wx, y0, ze - 8, 7 if wx != (x0 + x1) // 2 - 3 else 6, 6, C[frame], C['glass'], sill=C['pale_stone'])
    door(p, dx, y0, 4, 10, C[door_col], C[frame], C['flag'][:1], knob=C['brass'][0])
    if extras.get('porch'):
        porch(p, dx - 2, y0, 8, 4, 12, C[wall], C[extras['porch']], C[ridge], open_front=True)
    if extras.get('climber'):
        climber(p, dx - 6, dx + 10, y0, G + 2, ze - 2, C['leaves'], C['roses'], 0.55)
    if extras.get('window_boxes'):
        for wx in (x0 + 5, x1 - 13):
            window_box(p, wx, y0, gz, 8, C['wood'], C['leaves'], C['blooms'])
    # side and back windows
    for wy in (y0 + 6, y1 - 12):
        side_window(p, x0, wy, gz, 6, 7, C[frame], C['glass'], -1)
        side_window(p, x1 - 1, wy, gz, 6, 7, C[frame], C['glass'], 1)
    for wx in (x0 + 6, x1 - 12):
        back_window(p, wx, y1 - 1, gz, 6, 7, C[frame], C['glass'])
    # garden: path to the door, beds, the front boundary
    path(p, dx, dx + 4, 0, y0, C['flag'])
    flowers(p, 2, dx - 2, 4, y0 - 2, C['bed'], C['lavender'] if extras.get('lavender') else C['blooms'])
    flowers(p, dx + 6, nx - 2, 4, y0 - 2, C['bed'], C['blooms'])
    gap = (dx, dx + 4)
    if front == 'picket':
        picket(p, 1, 0, nx, gap, C['white'])
    elif front == 'drystone':
        drystone(p, 0, 0, nx, gap, C[extras.get('wall_stone', wall)], C['pale_stone'])
    elif front == 'hedge':
        hedge(p, 0, 0, nx, gap, C['hedge'])
    side_fence(p, 0, 3, ny, C['hedge'], 5)
    side_fence(p, nx - 1, 3, ny, C['hedge'], 5)
    p.box(0, nx, ny - 1, ny, G + 1, G + 7, C['wood'])
    # back garden
    if extras.get('veg'):
        veg_patch(p, 4, 22, y1 + 6, ny - 4, C['soil'], C['leaves'])
    if extras.get('tree'):
        tree(p, 34, y1 + 12, 12, 5, C['trunk'], C['leaves'])
    if extras.get('shed'):
        shed(p, 30, ny - 12, 10, 8, C['wood'], C['slate'])
    path(p, dx, dx + 4, y1, y1 + 6, C['flag'])
    return p

def row(name, pal, seed, wall, roof, ridge, frame, door_col, front, extras, eaves=24):
    nx, ny, nz = 27, 70, 64
    p = Plot(nx, ny, nz, pal, seed)
    C = colours(p)
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    x0, x1, y0, y1 = 0, nx, 10, 38
    ze = G + 1 + eaves
    walls(p, x0, x1, y0, y1, ze, C[wall])
    gable_roof(p, x0, x1, y0, y1, ze, C[roof], C[ridge], ov=2, ovx=0, thick=2, gable_wall=C[wall])
    rz = ridge_z(y0, y1, ze, 2)
    # a stack on the party wall (left), shared with the next house
    chimney(p, 0, (y0 + y1) // 2 - 2, 3, 4, ze, rz + 4, C['brick'] if wall == 'wash' else C[wall], C['pale_stone'][:1], C['pot'])
    gz = G + 4
    door(p, 3, y0, 4, 10, C[door_col], C[frame], C['flag'][:1], knob=C['brass'][0], fan=C['glass'][0])
    window(p, 12, y0, gz, 9, 8, C[frame], C['glass'], sill=C['pale_stone'], head=C.get(extras.get('head', ''), None))
    window(p, 4, y0, ze - 9, 6, 7, C[frame], C['glass'], sill=C['pale_stone'])
    window(p, 14, y0, ze - 9, 7, 7, C[frame], C['glass'], sill=C['pale_stone'])
    if extras.get('window_boxes'):
        window_box(p, 12, y0, gz, 9, C['wood'], C['leaves'], C['blooms'])
    if extras.get('climber'):
        climber(p, 0, nx, y0, G + 2, ze - 4, C['leaves'], C['roses'], 0.35)
    back_window(p, 6, y1 - 1, gz, 6, 7, C[frame], C['glass'])
    back_window(p, 16, y1 - 1, ze - 9, 6, 6, C[frame], C['glass'])
    path(p, 3, 7, 0, y0, C['flag'])
    flowers(p, 9, nx - 1, 2, y0 - 1, C['bed'], C['blooms'])
    if front == 'drystone':
        drystone(p, 0, 0, nx, (3, 7), C[extras.get('wall_stone', wall)], C['pale_stone'], h=3)
    elif front == 'picket':
        picket(p, 0, 0, nx, (3, 7), C['white'])
    # back yard: flags, a wall between yards, a bit of garden
    path(p, 0, nx, y1, y1 + 8, C['flag'])
    p.box(0, 1, y1, ny, G + 1, G + 8, C[extras.get('wall_stone', 'grey_stone')])
    if extras.get('veg'):
        veg_patch(p, 3, nx - 3, y1 + 12, ny - 4, C['soil'], C['leaves'])
    p.box(0, nx, ny - 1, ny, G + 1, G + 7, C['wood'])
    return p


# ---------------------------------------------------------------------------------------------------------- bungalows

def hip_roof(p, x0, x1, y0, y1, ze, cols, ridge, ov=2, thick=2):
    """hipped roof: every layer one voxel up and one in on all four sides; ridge along x where the sides meet."""
    k = 0
    while True:
        ax, bx = x0 - ov + k, x1 + ov - 1 - k
        ay, by = y0 - ov + k, y1 + ov - 1 - k
        if ay > by or ax > bx:
            break
        z = ze + k
        if ay + thick >= by - thick + 1 or ax + thick >= bx - thick + 1:
            p.box(ax, bx + 1, ay, by + 1, z, z + 1, ridge)
        else:
            p.box(ax, bx + 1, ay, ay + thick, z, z + 1, cols)
            p.box(ax, bx + 1, by - thick + 1, by + 1, z, z + 1, cols)
            p.box(ax, ax + thick, ay, by + 1, z, z + 1, cols)
            p.box(bx - thick + 1, bx + 1, ay, by + 1, z, z + 1, cols)
            p.box(ax + thick, bx - thick + 1, ay + thick, by - thick + 1, z, z + 1, cols[-1:])   # (hidden fill)
        k += 1
    return ze + k

def bay(p, x, y_face, w, d, ze, wall, frame, glass, roof, sill):
    """a canted-looking box bay: a box d deep with glass all round and its own little hipped roof."""
    p.box(x, x + w, y_face - d, y_face, G + 1, ze - 2, wall)
    p.box(x + 1, x + w - 1, y_face - d, y_face - d + 1, G + 4, ze - 4, frame)
    p.box(x + 2, x + w - 2, y_face - d, y_face - d + 1, G + 5, ze - 5, glass)
    for mx in range(x + 2 + (w - 4) // 3, x + w - 2, max((w - 4) // 3, 2)):
        p.box(mx, mx + 1, y_face - d, y_face - d + 1, G + 5, ze - 5, frame)
    for sx in (x, x + w - 1):
        p.box(sx, sx + 1, y_face - d + 1, y_face - 1, G + 5, ze - 5, glass)
    p.box(x - 1, x + w + 1, y_face - d - 1, y_face - d, G + 3, G + 4, sill)
    hip_roof(p, x, x + w, y_face - d, y_face, ze - 2, roof, roof, ov=1, thick=2)

def garage(p, x0, x1, y0, y1, h, wall, roof_kind, roof, door_col, ridge=None):
    p.box(x0, x1, y0, y1, G + 1, G + 1 + h, wall)
    p.box(x0 + 1, x1 - 1, y0, y0 + 1, G + 1, G + h - 1, door_col)
    for z in range(G + 2, G + h - 1, 2):            # up-and-over door ribs
        p.box(x0 + 1, x1 - 1, y0 - 1, y0, z, z + 1, door_col)
    if roof_kind == 'flat':
        p.box(x0 - 1, x1 + 1, y0 - 1, y1 + 1, G + 1 + h, G + 2 + h, roof)
    else:
        k = 0
        while x0 - 1 + k <= x1 - k:
            p.box(x0 - 1 + k, x1 + 1 - k, y0 - 1, y1 + 1, G + 1 + h + k, G + 2 + h + k, roof if x0 + k + 2 < x1 - k - 1 else (ridge or roof))
            if k > 0:
                p.box(x0 + k, x1 - k, y0, y0 + 1, G + h + k, G + 1 + h + k, wall)      # gable over the door
            k += 1

def car(p, x0, y0, body, glass, black, length=20, width=9):
    """a little hatchback parked nose to the road (front = low y)."""
    p.box(x0, x0 + width, y0, y0 + length, G + 2, G + 6, body)
    p.box(x0 + 1, x0 + width - 1, y0 + 4, y0 + length - 3, G + 6, G + 9, glass)
    p.box(x0 + 1, x0 + width - 1, y0 + 6, y0 + length - 4, G + 9, G + 10, body)
    for wy in (y0 + 3, y0 + length - 6):
        for wx in (x0 - 0, x0 + width - 1):
            p.box(wx, wx + 1, wy, wy + 3, G + 1, G + 4, black)
    p.box(x0 + 1, x0 + 3, y0 - 1, y0, G + 4, G + 5, [p.c(245, 240, 200)])
    p.box(x0 + width - 3, x0 + width - 1, y0 - 1, y0, G + 4, G + 5, [p.c(245, 240, 200)])

def bungalow(name, pal, seed, wall, roof, ridge, roof_kind, frame, door_col, front, drive, car_col, extras):
    nx, ny, nz = 70, 85, 48
    p = Plot(nx, ny, nz, pal, seed)
    C = colours(p)
    ground(p, C['grass'], C['dirt'], C['stone_base'])
    x0, x1, y0, y1 = 3, 52, 30, 68
    ze = G + 1 + 13
    walls(p, x0, x1, y0, y1, ze, C[wall])
    if extras.get('plinth'):
        p.box(x0, x1, y0, y1, G + 1, G + 3, C[extras['plinth']])
    gz = G + 4
    if roof_kind == 'hip':
        rz = hip_roof(p, x0, x1, y0, y1, ze, C[roof], C[ridge], ov=2, thick=2)
    else:
        gable_roof(p, x0, x1, y0, y1, ze, C[roof], C[ridge], ov=2, ovx=1, thick=2, gable_wall=C[wall])
        rz = ridge_z(y0, y1, ze, 2)
    chimney(p, x0 + 8, (y0 + y1) // 2 + 2, 4, 4, ze, rz + 3, C[extras.get('chimney', 'brick')], C['pale_stone'][:1], C['pot'])
    dx = (x0 + x1) // 2 - 2
    if extras.get('bays'):
        bay(p, x0 + 4, y0, 13, 4, ze, C[wall], C[frame], C['glass'], C[roof], C['pale_stone'])
        bay(p, x1 - 17, y0, 13, 4, ze, C[wall], C[frame], C['glass'], C[roof], C['pale_stone'])
    else:
        window(p, x0 + 4, y0, gz, 16 if extras.get('picture') else 10, 8, C[frame], C['glass'], sill=C['pale_stone'])
        window(p, x1 - 15, y0, gz, 11, 8, C[frame], C['glass'], sill=C['pale_stone'])
    door(p, dx, y0, 5, 10, C[door_col], C[frame], C['flag'][:1], knob=C['brass'][0], fan=C['glass'][0] if extras.get('fan') else None)
    if extras.get('porch'):
        porch(p, dx - 2, y0, 9, 4, 11, C[wall], C[roof], C[ridge], open_front=False)
        p.clear(dx, dx + 5, y0 - 4, y0 - 3, G + 1, G + 10)
    if extras.get('dormers'):
        for wx in (x0 + 8, x1 - 16):
            dormer(p, wx, y0 - 1, 8, ze - 1, C[roof], C[wall], C[frame], C['glass'], C[ridge])
    for wy in (y0 + 6, y1 - 12):
        side_window(p, x0, wy, gz, 7, 7, C[frame], C['glass'], -1)
    for wx in (x0 + 6, x1 - 14):
        back_window(p, wx, y1 - 1, gz, 8, 7, C[frame], C['glass'])
    # garage to the right, drive in front of it, a car on the drive
    gx0, gx1 = 55, 69
    garage(p, gx0, gx1, y0 + 4, y1 - 6, 12, C[extras.get('garage_wall', wall)], extras.get('garage_roof', 'flat'),
           C['slate'] if extras.get('garage_roof', 'flat') == 'flat' else C[roof], C['white'], C[ridge])
    path(p, gx0 - 1, nx, 0, y0 + 4, C[drive])
    car(p, gx0 + 2, 6, C[car_col], C['glass'], C['black'])
    path(p, dx, dx + 5, 0, y0, C['flag'])
    flowers(p, 2, dx - 2, 5, y0 - 6, C['bed'], C['blooms'], density=0.35)
    if extras.get('lawn_tree'):
        tree(p, 14, 12, 9, 4, C['trunk'], C['leaves'])
    gap = (dx, dx + 5)
    if front == 'brick_wall':
        for x in range(0, gx0 - 1):
            if not (gap[0] <= x < gap[1]):
                p.box(x, x + 1, 0, 2, G + 1, G + 4, C['brick'])
                p.box(x, x + 1, 0, 2, G + 4, G + 5, C['pale_stone'])
    elif front == 'hedge':
        hedge(p, 0, 0, gx0 - 1, gap, C['hedge'], h=4)
    elif front == 'open':
        p.box(0, gx0 - 1, 0, 1, G, G + 1, C['flag'])      # a kerb edge
    elif front == 'picket':
        picket(p, 1, 0, gx0 - 1, gap, C['white'])
    side_fence(p, 0, 3, ny, C['wood'], 6)
    p.box(0, nx, ny - 1, ny, G + 1, G + 7, C['wood'])
    p.box(nx - 1, nx, y1 - 4, ny, G + 1, G + 7, C['wood'])
    if extras.get('patio'):
        path(p, x0 + 4, x1 - 4, y1, y1 + 6, C['flag'])
    return p

DESIGNS = {
    # name: builder
    'C1_Thatched_White': lambda pal: detached('C1', pal, 11, 'wash', 'thatch', 'thatch_ridge', 'thatch', 'white', 'green_door',
                                             'picket', {'upper': 'eyebrow', 'climber': True, 'tree': True, 'veg': True}, eaves=20),
    'C2_Cotswold_Stone': lambda pal: detached('C2', pal, 12, 'cots', 'cots_roof', 'cots_roof', 'slate', 'pale_stone', 'navy_door',
                                             'drystone', {'upper': 'dormer', 'lavender': True, 'shed': True}, eaves=16, stone_trim='pale_stone'),
    'C3_Red_Brick_Porch': lambda pal: detached('C3', pal, 13, 'brick', 'tile', 'tile_ridge', 'tile', 'white', 'black',
                                              'hedge', {'upper': 'windows', 'porch': 'tile', 'climber': True, 'veg': True}, eaves=22),
    'C4_Gritstone': lambda pal: detached('C4', pal, 14, 'grit', 'slate', 'slate_ridge', 'slate', 'pale_stone', 'plum_door',
                                        'drystone', {'upper': 'windows', 'wall_stone': 'grit', 'tree': True}, eaves=22, stone_trim='pale_stone'),
    'C5_Lakeland_White': lambda pal: detached('C5', pal, 15, 'wash', 'slate', 'slate_ridge', 'slate', 'black', 'green_door',
                                             'drystone', {'upper': 'windows', 'porch': 'slate', 'wall_stone': 'grey_stone', 'window_boxes': True, 'shed': True}, eaves=22),
    'C6_Stone_Row': lambda pal: row('C6', pal, 16, 'cots', 'slate', 'slate_ridge', 'white', 'teal_door', 'drystone',
                                   {'wall_stone': 'cots', 'head': 'pale_stone', 'veg': True}),
    'C7_Whitewash_Row': lambda pal: row('C7', pal, 17, 'wash', 'slate', 'slate_ridge', 'black', 'red_door', 'picket',
                                       {'window_boxes': True, 'climber': True, 'wall_stone': 'grey_stone'}),
    'B1_1930s_Hipped_Bays': lambda pal: bungalow('B1', pal, 21, 'pebble', 'tile', 'tile_ridge', 'hip', 'white', 'red_door', 'brick_wall',
                                                 'block', 'car_blue', {'bays': True, 'plinth': 'brick', 'fan': True, 'garage_roof': 'flat', 'garage_wall': 'brick', 'patio': True}),
    'B2_1960s_Brick_Gable': lambda pal: bungalow('B2', pal, 22, 'brick', 'cots_roof', 'slate_ridge', 'gable', 'white', 'teal_door', 'open',
                                                 'concrete', 'car_red', {'picture': True, 'garage_roof': 'flat', 'lawn_tree': True}),
    'B3_Pebbledash_Porch': lambda pal: bungalow('B3', pal, 23, 'pebble', 'slate', 'slate_ridge', 'hip', 'white', 'navy_door', 'hedge',
                                                'tarmac', 'car_silver', {'porch': True, 'garage_roof': 'pitched', 'garage_wall': 'pebble', 'patio': True}),
    'B4_Cream_Chalet': lambda pal: bungalow('B4', pal, 24, 'cream', 'slate', 'slate_ridge', 'gable', 'black', 'green_door', 'picket',
                                            'gravel', 'car_green', {'dormers': True, 'chimney': 'brick', 'garage_roof': 'pitched', 'lawn_tree': True}),
    'B5_Buff_Brick': lambda pal: bungalow('B5', pal, 25, 'buff', 'tile', 'tile_ridge', 'hip', 'white', 'yellow_door', 'hedge',
                                          'block', 'car_white', {'picture': True, 'porch': True, 'garage_roof': 'flat', 'garage_wall': 'buff', 'chimney': 'buff', 'patio': True}),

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
        origin = (-nx * 0.2 / 2, -0.8, ny * 0.2 / 2)
        P, N, U, I = remake.mesh(g, 0.2, origin)
        remake.write_glb(os.path.join(out, name + '.glb'), P, N, U, I, pal, name)
        print(name, 'voxels', int((g > 0).sum()), 'triangles', len(I) // 3, 'size m', np.round(P.max(0) - P.min(0), 2))
