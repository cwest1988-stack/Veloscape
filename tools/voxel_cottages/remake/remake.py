"""Remake a Voxel Village .vox at half-size voxels (0.2 m -> 0.1 m) and write a glb in the pack's frame.

python remake.py <in.vox> <out.glb> [--plain]   (--plain: same grid, just re-meshed, for checking the frame)

Each block becomes 2 x 2 x 2 smaller ones; then
  - staircases (roof slopes, gable edges) get half steps: a step's outer corner is carved off and its inner
    corner filled, so a 0.2 m stair becomes a 0.1 m one (box corners and flat walls are left crisp);
  - the colour mottling is made finer: some small blocks take the colour of the neighbouring block on their
    side when it is a close shade of the same material (brick, slate, render keep their own colours).
"""
import sys, struct, json, io
import numpy as np
from PIL import Image
sys.path.insert(0, __file__.rsplit('\\', 1)[0] if '\\' in __file__ else __file__.rsplit('/', 1)[0])
import vox

def load(p):
    ms, pal = vox.read_vox(p)
    (s, a), = ms
    g = np.zeros(s, np.uint8)
    g[a[:, 0], a[:, 1], a[:, 2]] = a[:, 3]
    return g, pal

def sh(a, d):
    """a shifted so out[c] = a[c + d] (zeros outside)."""
    out = np.zeros_like(a)
    src = [slice(None)] * 3
    dst = [slice(None)] * 3
    for ax, k in enumerate(d):
        if k > 0:
            src[ax] = slice(k, None); dst[ax] = slice(0, -k)
        elif k < 0:
            src[ax] = slice(None, k); dst[ax] = slice(-k, None)
    out[tuple(dst)] = a[tuple(src)]
    return out

def refine(g, pal):
    S = g > 0
    f = np.repeat(np.repeat(np.repeat(g, 2, 0), 2, 1), 2, 2)
    nx, ny, nz = g.shape
    carve = np.zeros(f.shape, bool)
    fillc = np.zeros(f.shape, np.uint8)
    axes = [0, 1, 2]
    for a in axes:
        for b in axes:
            if b <= a:
                continue
            for sa in (1, -1):
                for sb in (1, -1):
                    da = [0, 0, 0]; da[a] = sa
                    db = [0, 0, 0]; db[b] = sb
                    dab = [da[i] + db[i] for i in range(3)]
                    nab = [-da[i] + db[i] for i in range(3)]
                    anb = [da[i] - db[i] for i in range(3)]
                    mdab = [-x for x in dab]
                    ma = [-x for x in da]; mb = [-x for x in db]
                    # outer corner of a step in the MIDDLE of a staircase (the steps carry on both ways)
                    # of one material along the slope: carve. Ends of a slope, recesses (windows, doors)
                    # and colour changes (trims) are left as they are.
                    st = (S & ~sh(S, da) & ~sh(S, db) & ~sh(S, dab) & sh(S, nab) & sh(S, anb)
                          & ((g == sh(g, nab)) | (g == sh(g, anb))))
                    # inner corner between two such steps, both the same colour: fill
                    fi = (~S & sh(st, ma) & sh(st, mb) & (sh(g, ma) == sh(g, mb)))
                    # fine sub-blocks on the (da, db) corner of a coarse cell, both along the third axis
                    ia = 1 if sa > 0 else 0
                    ib = 1 if sb > 0 else 0
                    for c in np.argwhere(st):
                        for t in (0, 1):
                            idx = [2 * c[0], 2 * c[1], 2 * c[2]]
                            idx[a] += ia; idx[b] += ib
                            third = 3 - a - b
                            idx[third] += t
                            carve[tuple(idx)] = True
                    src = sh(g, [-x for x in da])
                    for c in np.argwhere(fi):
                        for t in (0, 1):
                            idx = [2 * c[0], 2 * c[1], 2 * c[2]]
                            idx[a] += 1 - ia; idx[b] += 1 - ib
                            third = 3 - a - b
                            idx[third] += t
                            fillc[tuple(idx)] = src[tuple(c)]
    f[carve] = 0
    m = (fillc > 0) & (f == 0)
    f[m] = fillc[m]
    # finer mottling: a fine block may take its outward coarse neighbour's colour if it is a close shade
    rgb = pal[:, :3].astype(int)
    rng = np.random.default_rng(7)
    ii = np.indices(f.shape)
    for ax in range(3):
        side = (ii[ax] % 2) * 2 - 1                         # -1 low half, +1 high half of its coarse cell
        nb = np.zeros_like(f)
        for sgn in (-1, 1):
            d = [0, 0, 0]; d[ax] = 2 * sgn
            s2 = sh(f, d)
            nb = np.where(side == sgn, s2, nb)
        pick = (rng.random(f.shape) < 0.22) & (f > 0) & (nb > 0) & (nb != f)
        if pick.any():
            c0 = rgb[np.maximum(f[pick].astype(int) - 1, 0)]
            c1 = rgb[np.maximum(nb[pick].astype(int) - 1, 0)]
            close = np.abs(c0 - c1).sum(axis=1) < 60
            sel = np.argwhere(pick)[close]
            f[tuple(sel.T)] = nb[tuple(sel.T)]
    return f

def greedy(mask):
    """mask: 2D int array of colour ids (0 none) -> list of (i, j, h, w, colour)."""
    h, w = mask.shape
    used = np.zeros_like(mask, bool)
    out = []
    pts = np.argwhere(mask > 0)
    for i, j in pts:
        if used[i, j]:
            continue
        c = mask[i, j]
        ww = 1
        while j + ww < w and mask[i, j + ww] == c and not used[i, j + ww]:
            ww += 1
        hh = 1
        while i + hh < h:
            row = mask[i + hh, j:j + ww]
            if (row == c).all() and not used[i + hh, j:j + ww].any():
                hh += 1
            else:
                break
        used[i:i + hh, j:j + ww] = True
        out.append((i, j, hh, ww, c))
    return out

def mesh(f, vs, origin):
    """quads in grid units -> positions / normals / uvs / indices in the pack's glTF frame."""
    P, N, U, I = [], [], [], []
    S = f > 0
    def to_gltf(p):
        x, y, z = p
        return [x * vs + origin[0], z * vs + origin[1], origin[2] - y * vs]
    for ax in range(3):
        for sgn in (1, -1):
            d = [0, 0, 0]; d[ax] = sgn
            exp = S & ~sh(S, d)
            col = np.where(exp, f, 0)
            o1, o2 = [k for k in range(3) if k != ax]
            n_grid = [0, 0, 0]; n_grid[ax] = sgn
            ng = to_gltf(n_grid); ng = np.array([n_grid[0], n_grid[2], -n_grid[1]], float)
            for k in range(f.shape[ax]):
                sl = [slice(None)] * 3; sl[ax] = k
                m2 = col[tuple(sl)]
                if not m2.any():
                    continue
                for i, j, hh, ww, c in greedy(m2):
                    plane = k + (1 if sgn > 0 else 0)
                    corners = []
                    for (di, dj) in ((0, 0), (hh, 0), (hh, ww), (0, ww)):
                        p = [0, 0, 0]
                        p[ax] = plane; p[o1] = i + di; p[o2] = j + dj
                        corners.append(to_gltf(p))
                    c4 = np.array(corners)
                    nrm = np.cross(c4[1] - c4[0], c4[2] - c4[0])
                    if np.dot(nrm, ng) < 0:
                        c4 = c4[::-1]
                    b = len(P)
                    P.extend(c4.tolist())
                    N.extend([ng.tolist()] * 4)
                    u = (int(c) - 1 + 0.5) / 256.0
                    U.extend([[u, 0.5]] * 4)
                    I.extend([b, b + 1, b + 2, b, b + 2, b + 3])
    return np.array(P, np.float32), np.array(N, np.float32), np.array(U, np.float32), np.array(I, np.uint32)

def write_glb(path, P, N, U, I, pal, name):
    img = Image.fromarray(pal[:, :3].reshape(1, 256, 3).astype(np.uint8), 'RGB')
    bio = io.BytesIO(); img.save(bio, 'PNG'); png = bio.getvalue()
    blobs = [P.tobytes(), N.tobytes(), U.tobytes(), I.tobytes(), png]
    views, off, buf = [], 0, b''
    for bl in blobs:
        pad = (-len(buf)) % 4
        buf += b'\0' * pad
        views.append({"buffer": 0, "byteOffset": len(buf), "byteLength": len(bl)})
        buf += bl
    for v, t in zip(views[:4], [34962, 34962, 34962, 34963]):
        v["target"] = t
    j = {"asset": {"version": "2.0", "generator": "veloscape voxel remake"},
         "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"name": name, "mesh": 0}],
         "meshes": [{"name": name, "primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
                                                   "indices": 3, "material": 0}]}],
         "materials": [{"name": "HouseVoxel", "pbrMetallicRoughness": {"baseColorTexture": {"index": 0},
                        "metallicFactor": 0, "roughnessFactor": 0.85}}],
         "textures": [{"sampler": 0, "source": 0}], "samplers": [{"magFilter": 9728, "minFilter": 9984}],
         "images": [{"bufferView": 4, "mimeType": "image/png"}],
         "accessors": [
             {"bufferView": 0, "componentType": 5126, "count": len(P), "type": "VEC3",
              "min": P.min(0).tolist(), "max": P.max(0).tolist()},
             {"bufferView": 1, "componentType": 5126, "count": len(N), "type": "VEC3"},
             {"bufferView": 2, "componentType": 5126, "count": len(U), "type": "VEC2"},
             {"bufferView": 3, "componentType": 5125, "count": len(I), "type": "SCALAR"}],
         "buffers": [{"byteLength": len(buf)}], "bufferViews": views}
    js = json.dumps(j).encode()
    js += b' ' * ((-len(js)) % 4)
    buf += b'\0' * ((-len(buf)) % 4)
    out = struct.pack('<III', 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(buf))
    out += struct.pack('<II', len(js), 0x4E4F534A) + js + struct.pack('<II', len(buf), 0x004E4942) + buf
    open(path, 'wb').write(out)

if __name__ == '__main__':
    src, dst = sys.argv[1], sys.argv[2]
    g, pal = load(src)
    nx, ny, nz = g.shape
    origin = (-nx * 0.2 / 2, -0.8, ny * 0.2 / 2)
    if '--plain' in sys.argv:
        f, vs = g, 0.2
    else:
        f, vs = refine(g, pal), 0.1
    P, N, U, I = mesh(f, vs, origin)
    write_glb(dst, P, N, U, I, pal, dst.rsplit('/', 1)[-1].rsplit('\\', 1)[-1][:-4])
    print('voxels', int((f > 0).sum()), 'triangles', len(I) // 3, 'bounds', P.min(0), P.max(0))
