"""Climb start arch (owner, 21 Nov 2026: "new climb start arch, add details to arch", with a Meshy
inflatable arch: yellow legs, red-on-white polka-dot corners, a yellow top banner).

    .venv\\Scripts\\python.exe -I tools\\make_climb_arch.py [Meshy_models_*.zip | model.glb] [--check <dir>]

The Meshy model came with made-up lettering: FINISH and a mountain logo on the banner (both faces), and on
its decorated side (+Z) "King of the Mountains" on the legs' black bands, sign boards with a gradient chart
and "Summit Finish", and two red "12% max climb" badges. The game writes each climb's own details there
(segment_signs.gd), so this tool:
  - paints the banner plain yellow on both faces (the fabric's shading is kept: the lettering is filled in
    from the yellow round it),
  - paints the legs plain on the decorated side (black bands black, the yellow yellow),
  - drops the two sign boards and the two red badges (separate pieces that cut through the legs, so they
    showed as ragged black): the game draws flat boards of its own where they were (arch.json "boards"),
  - writes assets/models/climb_arch/meshy_climb_arch/meshy_climb_arch.glb (+ texture, one mesh) and
    arch.json: where the opening, the banner and the boards are, in the game's "unit" fit (models.gd: the
    longest horizontal side 1, base on y 0, centred in x and z). +Z is the decorated side: it faces the
    rider coming up to the start.
The original model is kept in assets/source/climb_arch/.
"""
import io
import json
import os
import shutil
import struct
import sys
import zipfile

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "assets", "source", "climb_arch")
OUT = os.path.join(ROOT, "assets", "models", "climb_arch", "meshy_climb_arch")
CTYPE = {5120: "i1", 5121: "u1", 5122: "<i2", 5123: "<u2", 5125: "<u4", 5126: "<f4"}
NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


def read_glb(path):
    b = open(path, "rb").read()
    jl = struct.unpack_from("<I", b, 12)[0]
    j = json.loads(b[20:20 + jl])
    binb = b[20 + jl + 8:]
    return j, binb


def accessor(j, binb, i):
    a = j["accessors"][i]
    bv = j["bufferViews"][a["bufferView"]]
    dt = np.dtype(CTYPE[a["componentType"]])
    n = NCOMP[a["type"]]
    off = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    return np.frombuffer(binb, dt, a["count"] * n, off).reshape(a["count"], n).astype(np.float64)


def write_glb(path, V, N, UV, F, png):
    """A plain GLB: one mesh, one material with the texture."""
    bins = bytearray()
    views, accs = [], []

    def view(data, target=None):
        while len(bins) % 4:
            bins.append(0)
        v = {"buffer": 0, "byteOffset": len(bins), "byteLength": len(data)}
        if target:
            v["target"] = target
        bins.extend(data)
        views.append(v)
        return len(views) - 1

    def acc(arr, ctype, kind, target=None, minmax=False):
        a = {"bufferView": view(np.ascontiguousarray(arr).tobytes(), target), "componentType": ctype,
             "count": int(len(arr) if kind != "SCALAR" else arr.size), "type": kind}
        if minmax:
            a["min"] = np.asarray(arr).min(0).tolist()
            a["max"] = np.asarray(arr).max(0).tolist()
        accs.append(a)
        return len(accs) - 1

    prim = {"attributes": {"POSITION": acc(np.asarray(V, "<f4"), 5126, "VEC3", 34962, True),
                           "NORMAL": acc(np.asarray(N, "<f4"), 5126, "VEC3", 34962),
                           "TEXCOORD_0": acc(np.asarray(UV, "<f4"), 5126, "VEC2", 34962)},
            "indices": acc(np.asarray(F, "<u4").reshape(-1), 5125, "SCALAR", 34963), "material": 0}
    img = view(png)
    j = {"asset": {"version": "2.0", "generator": "veloscape make_climb_arch.py"}, "scene": 0,
         "scenes": [{"nodes": [0]}], "nodes": [{"name": "climb_arch", "mesh": 0}],
         "meshes": [{"name": "climb_arch", "primitives": [prim]}],
         "materials": [{"name": "climb_arch", "doubleSided": True,
                        "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicFactor": 0.0, "roughnessFactor": 1.0}}],
         "textures": [{"source": 0}], "images": [{"bufferView": img, "mimeType": "image/png"}],
         "accessors": accs, "bufferViews": views}
    while len(bins) % 4:
        bins.append(0)
    j["buffers"] = [{"byteLength": len(bins)}]
    js = json.dumps(j, separators=(",", ":")).encode()
    js += b" " * ((-len(js)) % 4)
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(bins)))
        f.write(struct.pack("<II", len(js), 0x4E4F534A) + js)
        f.write(struct.pack("<II", len(bins), 0x004E4942) + bytes(bins))


def components(P, F):
    key = np.round(P / 1e-4).astype(np.int64)
    _, inv = np.unique(key, axis=0, return_inverse=True)
    inv = inv.ravel()
    par = np.arange(inv.max() + 1)

    def find(x):
        while par[x] != x:
            par[x] = par[par[x]]
            x = par[x]
        return x
    for t in inv[F]:
        a, b, c = find(t[0]), find(t[1]), find(t[2])
        par[b] = a
        par[c] = a
    return np.array([find(x) for x in inv])


def uv_mask(UV, F, tris, size):
    img = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(img)
    P = UV * size
    for t in F[tris]:
        d.polygon([tuple(P[t[0]]), tuple(P[t[1]]), tuple(P[t[2]])], fill=255)
    return np.asarray(img) > 0


def fill_from(a, region, keep):
    """Inside `region`, texels not in `keep` take the colour of the kept texels round them (normalised
    blur, widening until every texel has some): the cloth's shading stays, the lettering goes."""
    out = a.copy()
    todo = region & ~keep
    w = (region & keep).astype(float)
    for sigma in (3, 6, 12, 24, 48):
        if not todo.any():
            break
        num = np.stack([ndimage.gaussian_filter(a[..., k] * w, sigma) for k in range(3)], -1)
        den = ndimage.gaussian_filter(w, sigma)[..., None]
        ok = todo & (den[..., 0] > 1e-3)
        out[ok] = (num / np.maximum(den, 1e-6))[ok]
        todo &= ~ok
    return out


def main():
    av = sys.argv[1:]
    check = av[av.index("--check") + 1] if "--check" in av else None
    args = [x for i, x in enumerate(av) if not x.startswith("--") and (i == 0 or av[i - 1] != "--check")]
    os.makedirs(SRC, exist_ok=True)
    os.makedirs(OUT, exist_ok=True)
    keep_src = os.path.join(SRC, "climb_arch_meshy.glb")
    if args:
        a0 = args[0]
        if a0.lower().endswith(".zip"):
            with zipfile.ZipFile(a0) as z:
                names = [n for n in z.namelist() if n.lower().endswith(".glb") and "texture" in n.lower()]
                names = names or [n for n in z.namelist() if n.lower().endswith(".glb")]
                with z.open(sorted(names)[0]) as f, open(keep_src, "wb") as g:
                    shutil.copyfileobj(f, g)
        else:
            shutil.copy2(a0, keep_src)
        print("kept the original in", keep_src)
    j, binb = read_glb(keep_src)
    pr = j["meshes"][0]["primitives"][0]
    P = accessor(j, binb, pr["attributes"]["POSITION"])
    N = accessor(j, binb, pr["attributes"]["NORMAL"])
    UV = accessor(j, binb, pr["attributes"]["TEXCOORD_0"])
    F = accessor(j, binb, pr["indices"]).astype(int).reshape(-1, 3)
    im = j["images"][j["textures"][j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"]["index"]]["source"]]
    bv = j["bufferViews"][im["bufferView"]]
    tex = np.asarray(Image.open(io.BytesIO(binb[bv.get("byteOffset", 0):bv.get("byteOffset", 0) + bv["byteLength"]])).convert("RGB"), np.float64) / 255.0
    size = tex.shape[0]
    root = components(P, F)
    ids, cnt = np.unique(root, return_counts=True)
    body = ids[cnt.argmax()]
    tri_root = root[F[:, 0]]
    C = P[F].mean(1)
    FN = np.cross(P[F[:, 1]] - P[F[:, 0]], P[F[:, 2]] - P[F[:, 0]])
    FN /= np.maximum(np.linalg.norm(FN, axis=1, keepdims=True), 1e-12)
    # the pieces in front of the legs on the decorated side: two sign boards and two red badges
    pieces = []
    for r in ids:
        if r == body:
            continue
        q = P[root == r]
        lo, hi = q.min(0), q.max(0)
        if lo[2] > 0.0 and 0.2 < abs(q[:, 0].mean()) < 0.42 and hi[1] < 0.1:
            pieces.append((r, lo, hi, int((root == r).sum())))
    pieces.sort(key=lambda t: -t[3])
    boards = [p for p in pieces if (p[2] - p[1])[1] > 0.15]
    badges = [p for p in pieces if p not in boards]
    print("sign boards:", [(np.round(b[1], 3).tolist(), np.round(b[2], 3).tolist()) for b in boards])
    print("pieces dropped: %d (sign boards %d, badges %d)" % (len(pieces), len(boards), len(badges)))
    drop = np.isin(tri_root, [b[0] for b in pieces])
    # ---- texture
    lum = tex @ np.array([0.3, 0.59, 0.11])
    yellow = (tex[..., 0] > 0.55) & (tex[..., 1] > 0.45) & (tex[..., 2] < 0.4) & (tex[..., 0] - tex[..., 2] > 0.3)
    dark = lum < 0.2
    out = tex.copy()
    # banner: both faces and the top of the beam between the polka-dot corners
    banner = (tri_root == body) & (np.abs(C[:, 0]) < 0.224) & (C[:, 1] > 0.16)
    m_ban = uv_mask(UV, F, np.nonzero(banner)[0], size)
    # (the letters' soft edges are orange-ish and pass as yellow: keep only yellow well clear of any letter)
    clean_yellow = yellow & ~ndimage.binary_dilation(~yellow & m_ban, iterations=4)
    out = fill_from(out, m_ban, clean_yellow)
    # the legs' black bands on the decorated side (lettering, crown, mountain): plain black
    bands = (tri_root == body) & (np.abs(C[:, 0]) > 0.2) & (C[:, 1] > 0.02) & (C[:, 1] < 0.17) & (FN[:, 2] > 0.25)
    m_band = uv_mask(UV, F, np.nonzero(bands)[0], size) & ~m_ban
    out = fill_from(out, m_band, dark & ~ndimage.binary_dilation(~dark & m_band, iterations=3))
    # the legs' yellow on the decorated side (a gradient chart, "Summit Finish"): plain yellow
    legs_y = (tri_root == body) & (np.abs(C[:, 0]) > 0.2) & (C[:, 1] > -0.255) & (C[:, 1] <= 0.02) & (FN[:, 2] > 0.0)
    m_legy = uv_mask(UV, F, np.nonzero(legs_y)[0], size) & ~m_ban & ~m_band
    out = fill_from(out, m_legy, yellow & ~ndimage.binary_dilation(~yellow & m_legy, iterations=4))
    png = io.BytesIO()
    Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8)).save(png, "PNG", optimize=True)
    F2 = F[~drop]
    used = np.unique(F2)
    remap = -np.ones(len(P), int)
    remap[used] = np.arange(len(used))
    write_glb(os.path.join(OUT, "meshy_climb_arch.glb"), P[used], N[used], UV[used], remap[F2], png.getvalue())
    # ---- the card, in the game's unit fit (models.gd: longest horizontal side 1, base y 0, centred x / z)
    Pk = P[used]
    lo, hi = Pk.min(0), Pk.max(0)
    s = 1.0 / max(hi[0] - lo[0], hi[2] - lo[2])
    cen = np.array([(lo[0] + hi[0]) / 2, lo[1], (lo[2] + hi[2]) / 2])
    U = lambda v: ((np.asarray(v, float) - cen) * s).round(4).tolist()
    legs = (root == body) & (np.abs(P[:, 0]) > 0.1) & (P[:, 1] < lo[1] + 0.25) & (P[:, 1] > lo[1] + 0.03)
    inner = float(np.abs(P[legs, 0]).min())
    beam = (root == body) & (np.abs(P[:, 0]) < 0.15)
    under = float(P[beam, 1].min())
    front_tris = banner & (FN[:, 2] > 0.5)
    bq = P[F[front_tris]].reshape(-1, 3)
    card = {
        "about": "tools/make_climb_arch.py; unit fit; +Z = the decorated side, towards the rider",
        "opening_half": round((inner - cen[0]) * s, 4),
        "opening_h": round((under - cen[1]) * s, 4),
        "height": round((hi[1] - lo[1]) * s, 4),
        "banner": {"x0": U([bq[:, 0].min(), 0, 0])[0], "x1": U([bq[:, 0].max(), 0, 0])[0],
                   "y0": U([0, bq[:, 1].min(), 0])[1], "y1": U([0, bq[:, 1].max(), 0])[1],
                   "z": U([0, 0, bq[:, 2].max()])[2]},
        "boards": [],
    }
    for b in sorted(boards, key=lambda t: t[1][0]):
        # flat, just in front of the leg's surface over the board's area
        near = (root == body) & (P[:, 0] >= b[1][0]) & (P[:, 0] <= b[2][0]) & (P[:, 1] >= b[1][1]) & (P[:, 1] <= b[2][1])
        zf = float(P[near, 2].max()) + 0.004 if near.any() else float(b[2][2])
        card["boards"].append({"x0": U(b[1])[0], "x1": U(b[2])[0], "y0": U(b[1])[1], "y1": U(b[2])[1], "z": U([0, 0, zf])[2]})
    with open(os.path.join(OUT, "arch.json"), "w", encoding="utf-8") as f:
        json.dump(card, f, indent=1)
    print("written", os.path.join(OUT, "meshy_climb_arch.glb"), "%d triangles" % len(F2))
    print("card", json.dumps(card))
    if check:
        Image.fromarray((np.clip(np.concatenate([tex, out], 1), 0, 1) * 255).astype(np.uint8)).resize((2048, 1024)).save(
            os.path.join(check, "climb_arch_texture.png"))


if __name__ == "__main__":
    main()
