#!/usr/bin/env python3
"""Veloscape realistic rider, stage 2: paint the rider's texture.

    python tools/make_rider_texture.py [--dir assets/models/rider/mh_cyclist] [--size 2048] [--debug]

Reads paint_data.npz written by tools/blender/mh_rider.py (every triangle's texture coordinates and
T-pose positions, the joints, the texture layout) and MakeHuman's CC0 photo skin
(tools/blender/mh_assets/skins/young_caucasian_male), and writes mh_cyclist.png:

  * the skin, squeezed into the body's 80% of the square;
  * cycling kit painted ON the body by where each texel is in 3D (so hems are level and seams meet
    across UV islands): a white short-sleeved jersey with dark cuffs, hem and a chest stripe, charcoal
    bib shorts with leg grippers, white socks, black fingerless mitts, short dark hair;
  * the helmet (a white shell with a soft shadow round its cut-out vents), the wrap-round lens, straps
    and the road shoes.

The kit is WHITE / CHARCOAL on purpose: the game finds light jersey, helmet and shoe texels and dark
shorts texels and recolours them from the Garage (custom_rider.gd _kit_mask), keeping this shading.

Blender axes: the rider faces -Y, +X is the rider's left, Z up, metres.
"""
import argparse
import json
import os

import numpy as np
from PIL import Image
from scipy import ndimage

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIN = os.path.join(ROOT, "tools", "blender", "mh_assets", "skins", "young_caucasian_male",
                    "young_lightskinned_male_diffuse.png")


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0 + 1e-12), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def raster(n, uv, attrs):
    """Rasterise triangles in texture space. attrs: list of (tris, 3, k) arrays -> list of (n, n, k)
    images, plus the triangle index image (-1 = nothing)."""
    idx = np.full((n, n), -1, np.int32)
    outs = [np.zeros((n, n, a.shape[2]), np.float32) for a in attrs]
    px = uv[:, :, 0] * n - 0.5
    py = (1.0 - uv[:, :, 1]) * n - 0.5
    for t in range(len(uv)):
        x0, x1 = int(np.floor(px[t].min())), int(np.ceil(px[t].max()))
        y0, y1 = int(np.floor(py[t].min())), int(np.ceil(py[t].max()))
        x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, n - 1), min(y1, n - 1)
        if x1 < x0 or y1 < y0:
            continue
        ax, ay, bx, by, cx, cy = px[t, 0], py[t, 0], px[t, 1], py[t, 1], px[t, 2], py[t, 2]
        den = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
        if abs(den) < 1e-9:
            continue
        gx, gy = np.meshgrid(np.arange(x0, x1 + 1), np.arange(y0, y1 + 1))
        w0 = ((by - cy) * (gx - cx) + (cx - bx) * (gy - cy)) / den
        w1 = ((cy - ay) * (gx - cx) + (ax - cx) * (gy - cy)) / den
        w2 = 1.0 - w0 - w1
        e = -0.02
        m = (w0 >= e) & (w1 >= e) & (w2 >= e)
        if not m.any():
            continue
        ys, xs = gy[m], gx[m]
        idx[ys, xs] = t
        for a, o in zip(attrs, outs):
            o[ys, xs] = w0[m][:, None] * a[t, 0] + w1[m][:, None] * a[t, 1] + w2[m][:, None] * a[t, 2]
    return outs, idx


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--dir", default=os.path.join(ROOT, "assets", "models", "rider", "mh_cyclist"))
    ap.add_argument("--size", type=int, default=2048)
    ap.add_argument("--debug", action="store_true", help="also write mh_cyclist_regions.png")
    a = ap.parse_args()
    n = a.size
    d = np.load(os.path.join(a.dir, "paint_data.npz"))
    meta = json.loads(str(d["meta"]))
    J = {k: np.array(v) for k, v in meta["joints"].items()}
    L = meta["layout"]
    uv, pos, part = d["uv"], d["pos"], d["part"]
    fn = np.cross(pos[:, 1] - pos[:, 0], pos[:, 2] - pos[:, 0])
    fn /= np.linalg.norm(fn, axis=1, keepdims=True) + 1e-12
    nrm3 = np.repeat(fn[:, None, :], 3, axis=1)
    misc = np.stack([d["scalp"], d["lips"]], axis=2)
    (P, Nn, M, UVi), idx = raster(n, uv, [pos, nrm3, misc, uv])
    cov = idx >= 0
    prt = np.where(cov, part[np.clip(idx, 0, None)], -1)
    x, y, z = P[..., 0], P[..., 1], P[..., 2]
    ax = np.abs(x)
    rng = np.random.default_rng(7)
    grain = ndimage.gaussian_filter(rng.normal(size=(n, n)), 0.7)
    grain /= grain.std()

    # ---------------------------------------------------------------- skin
    skin = Image.open(SKIN).convert("RGB")
    bs = int(round(n * 0.8))
    img = np.zeros((n, n, 3), np.float32)
    img[:] = np.array(skin.resize((1, 1), Image.BOX))[0, 0]
    img[0:bs, 0:bs] = np.asarray(skin.resize((bs, bs), Image.LANCZOS), np.float32)

    def lay(colour, mask):
        img[:] = img * (1.0 - mask[..., None]) + np.asarray(colour, np.float32) * mask[..., None]

    # light from above and in front, for a little form in the flat fabric colours
    light = np.array([0.25, -0.45, 0.86])
    shade = 0.86 + 0.14 * np.clip(Nn @ (light / np.linalg.norm(light)), -0.3, 1.0)
    body = prt == 0

    # ---------------------------------------------------------------- where things are
    sh, el, wr = J["LeftArm"], J["LeftForeArm"], J["LeftHand"]
    hip, knee, ankle = J["LeftUpLeg"], J["LeftLeg"], J["LeftFoot"]
    # the neck: the Neck joint now sits at the neck's base; chin_z is where MPFB had it, under the chin
    nk = meta.get("neck", {"chin_joint": list(J["Neck"])})
    chin_z = float(nk["chin_joint"][2])
    edge = 0.004                                     # m: how soft a hem's edge is
    arm = smooth(sh[0] - 0.035, sh[0] - 0.005, ax) * smooth(sh[2] - 0.115, sh[2] - 0.085, z)
    leg_split = hip[2] - 0.075                       # the crotch: below this, two legs
    front = smooth(0.03, -0.05, y - hip[1])          # 1 on the front of the body
    hem = hip[2] + 0.088 + 0.014 * front             # the jersey's hem (a little longer behind in the saddle)
    # a race jersey's standing collar: 3-4 cm up the neck, under the hairline behind, two fingers
    # under the chin in front. (At the very base of the neck it read as a scoop neck with a long bare
    # neck above it; the first one, as high as this, only looked wrong because the neck did not bend.)
    collar = chin_z + 0.025 - 0.30 * (0.03 - y)
    sleeve_end = sh[0] + 0.56 * (el[0] - sh[0])
    torso = (1.0 - arm)
    jersey = body * (torso * smooth(hem - edge, hem + edge, z) * smooth(collar + edge, collar - edge, z)
                     + arm * smooth(sleeve_end + edge, sleeve_end - edge, ax))
    jersey = np.clip(jersey, 0.0, 1.0)
    short_end = hip[2] - 0.60 * (hip[2] - knee[2])
    shorts = body * torso * smooth(hem + edge, hem - edge, z) * smooth(short_end - edge, short_end + edge, z)
    collar_shoe = min(s["collar"] for s in meta["shoes"].values()) + meta["lift"]
    sock_top = ankle[2] + 0.115
    socks = body * torso * smooth(sock_top + edge, sock_top - edge, z) * (z < hip[2] - 0.3)
    mitt0, mitt1 = wr[0] - 0.02, wr[0] + 0.088
    mitts = body * arm * smooth(mitt0 - edge, mitt0 + edge, ax) * smooth(mitt1 + edge, mitt1 - edge, ax)

    # ---------------------------------------------------------------- hair (under and below the helmet)
    hair = body * np.clip(M[..., 0], 0.0, 1.0) * smooth(chin_z + 0.055, chin_z + 0.105, z)
    stub = 0.75 + 0.25 * ndimage.gaussian_filter(rng.random((n, n)), 0.6) / 0.5
    img[:] = img * (1.0 - hair[..., None]) + (img * np.array([0.30, 0.24, 0.20]) * stub[..., None]) * hair[..., None]

    # ---------------------------------------------------------------- the kit
    weave = 1.0 + 0.012 * grain
    j_col = np.array([236.0, 236.0, 232.0])
    lay(j_col, jersey)
    img[:] = np.where(jersey[..., None] > 0.5, img * (shade * weave)[..., None], img)
    trim = np.array([34.0, 35.0, 38.0])
    # dark trim: sleeve cuffs, hem band, a chest stripe, the collar, the zip
    # (the cuff and collar bands reach a little PAST the jersey's edge and fade straight into the skin:
    # where they faded with the jersey, the pale in-between texels were taken for jersey by the game
    # and coloured, an orange fringe round the collar)
    crisp = 0.0007      # where a dark band meets the jersey: no in-between greys (the game would leave them pale)
    cuff = (body * arm * smooth(sleeve_end - 0.024 - crisp, sleeve_end - 0.024 + crisp, ax)
            * smooth(sleeve_end + 0.008, sleeve_end + 0.005, ax))
    hemband = body * torso * smooth(hem + 0.022 + crisp, hem + 0.022 - crisp, z) * smooth(hem - 0.004, hem - 0.001, z)
    collarband = (body * torso * smooth(collar - 0.004 - crisp, collar - 0.004 + crisp, z)
                  * smooth(collar + 0.007, collar + 0.004, z) * (z > sh[2]))
    zipl = jersey * torso * front * smooth(0.0028, 0.0016, ax) * (z > hem + 0.02)
    for m_ in (cuff, hemband, collarband):
        lay(trim * 1.0, np.clip(m_, 0.0, 1.0))
    lay(np.array([150.0, 150.0, 150.0]), zipl * 0.8)
    # side panels: a faint seam down each side and across the shoulders
    seam = jersey * torso * smooth(0.0022, 0.0012, np.abs(y - (hip[1] + 0.012))) * (ax > 0.08) * 0.35
    lay(np.array([170.0, 170.0, 168.0]), seam)

    s_col = np.array([27.0, 27.0, 30.0])
    lay(s_col, shorts)
    img[:] = np.where(shorts[..., None] > 0.5, img * (0.72 + 1.4 * (shade - 0.8))[..., None] * weave[..., None], img)
    grip = shorts * smooth(short_end + 0.03 + edge, short_end + 0.03 - edge, z)
    lay(np.array([46.0, 46.0, 50.0]), grip * 0.9)
    panel = shorts * smooth(0.002, 0.001, np.abs(ax - (hip[0] + 0.062))) * (z < leg_split) * 0.5
    lay(np.array([60.0, 60.0, 64.0]), panel)

    lay(np.array([238.0, 238.0, 234.0]), socks)
    img[:] = np.where(socks[..., None] > 0.5, img * (shade * weave)[..., None], img)
    ribs = socks * smooth(sock_top - 0.022, sock_top - 0.018, z) * (0.5 + 0.5 * np.sin(z * 2 * np.pi / 0.004))
    lay(np.array([200.0, 200.0, 198.0]), ribs * 0.5)

    lay(np.array([24.0, 24.0, 26.0]), mitts)
    img[:] = np.where(mitts[..., None] > 0.5, img * (0.8 + 0.35 * (shade - 0.8) / 0.2)[..., None], img)
    strapw = mitts * smooth(mitt0 + 0.02 + edge, mitt0 + 0.02 - edge, ax)
    lay(np.array([52.0, 52.0, 56.0]), strapw * 0.9)

    # ---------------------------------------------------------------- helmet
    def cell_uv(name):
        u0, v0, u1, v1 = L[name]
        return (UVi[..., 0] - u0) / (u1 - u0), (UVi[..., 1] - v0) / (v1 - v0)

    # a plain white shell (the vents are real holes in the model): the whole cell white, then a soft
    # shadow round every vent and under the lip, by where each texel is on the helmet
    hm = prt == meta["part"]["helmet"]
    u0, v0, u1, v1 = L["helmet"]
    r0, r1 = int(round((1.0 - v1) * n)), int(round((1.0 - v0) * n))
    c0, c1 = int(round(u0 * n)), int(round(u1 * n))
    white = np.array([243.0, 243.0, 240.0], np.float32)
    img[r0:r1, c0:c1] = white
    hy, hx = np.nonzero(hm)
    if len(hy):
        Pp = P[hy, hx].astype(np.float64)
        edge_d = np.full(len(Pp), 1.0)
        for vent in meta["helmet"].get("vents", []):
            pts = np.array(vent["pts"], np.float64)
            dmin = np.full(len(Pp), 1e9)
            for pa, pb in zip(pts[:-1], pts[1:]):
                ab = pb - pa
                tt = np.clip(((Pp - pa) @ ab) / max(float(ab @ ab), 1e-12), 0.0, 1.0)
                dmin = np.minimum(dmin, np.linalg.norm(Pp - (pa + tt[:, None] * ab), axis=1))
            edge_d = np.minimum(edge_d, dmin - float(vent["w"]))
        ao = 1.0 - 0.17 * smooth(0.011, 0.0, edge_d) - 0.06 * smooth(0.03, 0.0, edge_d)
        img[hy, hx] = white * ao[:, None].astype(np.float32)
    cov[r0:r1, c0:c1] = True

    # ---------------------------------------------------------------- lens, frame, straps, the helmet's underside
    lm = prt == meta["part"]["lens"]
    lu, lv = cell_uv("lens")
    # a mirrored shield: smoke at the brow shading to a blue reflection below, a streak of sky on each side
    lens = (np.array([20.0, 22.0, 30.0])[None, None, :] * lv[..., None] + np.array([52.0, 80.0, 122.0])[None, None, :] * (1.0 - lv[..., None]))
    streak = (smooth(0.05, 0.0, np.abs((lu - 0.27) + (lv - 0.5) * 0.22)) + smooth(0.05, 0.0, np.abs((lu - 0.71) + (lv - 0.5) * 0.22))) * 0.34
    lens = lens + np.array([120.0, 130.0, 140.0])[None, None, :] * streak[..., None]
    img[:] = np.where(lm[..., None], np.clip(lens, 0, 255), img)
    # plain cells: their faces all point at the cell's middle (no area in the texture), so the whole
    # cell is filled (painting only the covered texels left the straps skin-coloured)
    for name, col in (("frame", (14.0, 14.0, 16.0)), ("strap", (30.0, 30.0, 33.0)), ("under", (12.0, 12.0, 13.0))):
        u0, v0, u1, v1 = L[name]
        r0, r1 = int(round((1.0 - v1) * n)), int(round((1.0 - v0) * n))
        c0, c1 = int(round(u0 * n)), int(round(u1 * n))
        img[r0:r1, c0:c1] = np.array(col, np.float32)
        cov[r0:r1, c0:c1] = True

    # ---------------------------------------------------------------- shoes
    sm = prt == meta["part"]["shoe"]
    su, sv = cell_uv("shoe")                      # u heel -> toe, v round the section: 0 top, 0.5 sole
    around = np.abs((sv % 1.0) - 0.5) * 2.0       # 0 at the sole, 1 on top
    scol = np.full((n, n, 3), 240.0, np.float32) * (0.84 + 0.16 * around)[..., None]
    sole = smooth(0.30, 0.26, around)
    scol = scol * (1.0 - sole[..., None]) + np.array([18.0, 18.0, 20.0]) * sole[..., None]
    heel = smooth(0.16, 0.12, su) * (1.0 - sole) * smooth(0.95, 0.8, around)
    scol = scol * (1.0 - heel[..., None]) + np.array([58.0, 60.0, 64.0]) * heel[..., None]
    opening = smooth(0.34, 0.30, su) * smooth(0.06, 0.10, su) * smooth(0.80, 0.86, around)
    scol = scol * (1.0 - opening[..., None]) + np.array([20.0, 20.0, 22.0]) * opening[..., None]
    top_v = (sv + 0.5) % 1.0 - 0.5                # signed distance round from the top line
    for u0 in (0.48, 0.66):                       # two straps over the instep
        st = smooth(0.016, 0.011, np.abs(su - u0 - top_v * 0.12)) * smooth(0.52, 0.6, around) * (1.0 - opening)
        scol = scol * (1.0 - 0.75 * st[..., None]) + np.array([150.0, 152.0, 156.0]) * 0.75 * st[..., None]
    dial = smooth(0.030, 0.022, np.hypot((su - 0.40) * 1.0, (top_v - 0.11) * 0.9))
    scol = scol * (1.0 - dial[..., None]) + np.array([26.0, 26.0, 28.0]) * dial[..., None]
    holes = (np.sin(su * 2 * np.pi * 46) > 0.86) & (np.sin(sv * 2 * np.pi * 60) > 0.86) & (su > 0.72) & (around > 0.5)
    scol = np.where(holes[..., None], scol * 0.55, scol)
    img[:] = np.where(sm[..., None], scol, img)

    # ---------------------------------------------------------------- bleed colours past the islands' edges
    _dist, (iy, ix) = ndimage.distance_transform_edt(~cov, return_indices=True)
    near = img[iy, ix]
    spread = (_dist > 0) & (_dist < 10)
    img[:] = np.where(spread[..., None], near, img)
    Image.fromarray(np.clip(img, 0, 255).astype(np.uint8)).save(os.path.join(a.dir, "mh_cyclist.png"))

    # ---------------------------------------------------------------- where the kit is, for the Garage's colours
    # The game can find a model's kit by its colours (custom_rider.gd _kit_mask), but only at half size
    # and with hard edges: next to the dark trim that left a pale saw-toothed fringe. This painter KNOWS
    # where everything is, so it hands the game exact masks: mh_cyclist_kit.png (R jersey, G helmet,
    # B bib shorts, A shoes), mh_cyclist_skin.png, and the mean brightness of each in mh_cyclist_kit.json.
    bands = np.clip(cuff + hemband + collarband, 0.0, 1.0)
    m_jersey = np.clip(jersey * (1.0 - bands), 0.0, 1.0)
    m_helmet = hm.astype(np.float32)
    hu0, hv0, hu1, hv1 = L["helmet"]            # the whole cell is shell white
    m_helmet[int(round((1.0 - hv1) * n)):int(round((1.0 - hv0) * n)), int(round(hu0 * n)):int(round(hu1 * n))] = 1.0
    m_shorts = np.clip(shorts * (1.0 - bands), 0.0, 1.0)
    shoe_l = scol.mean(axis=2)
    m_shoes = sm * smooth(110.0, 150.0, shoe_l)
    m_skin = np.clip(body * (1.0 - np.clip(jersey + shorts + socks + mitts + bands + hair, 0.0, 1.0)), 0.0, 1.0)
    masks = np.stack([m_jersey, m_helmet, m_shorts, m_shoes, m_skin], axis=2).astype(np.float32)
    lin = (np.clip(img, 0, 255) / 255.0) ** 2.2
    lum = lin @ np.array([0.2126, 0.7152, 0.0722])
    refs = {}
    for k, name in enumerate(("jersey", "helmet", "shorts", "shoe")):
        w = masks[..., k]
        refs[name + "_ref"] = float((lum * w).sum() / max(float(w.sum()), 1.0))
    w = masks[..., 4]
    refs["skin_ref"] = [float((lin[..., c] * w).sum() / max(float(w.sum()), 1.0)) for c in range(3)]
    masks = np.where(spread[..., None], masks[iy, ix], masks)       # past the islands' edges, like the colours
    m8 = np.clip(masks * 255.0 + 0.5, 0, 255).astype(np.uint8)
    Image.fromarray(m8[..., :4], "RGBA").save(os.path.join(a.dir, "mh_cyclist_kit.png"))
    Image.fromarray(m8[..., 4], "L").save(os.path.join(a.dir, "mh_cyclist_skin.png"))
    with open(os.path.join(a.dir, "mh_cyclist_kit.json"), "w", encoding="utf-8") as f:
        json.dump(refs, f, indent=1)
    if a.debug:
        dbg = np.zeros((n, n, 3), np.float32)
        dbg[..., 0] = 255 * jersey
        dbg[..., 1] = 255 * np.maximum(shorts, socks)
        dbg[..., 2] = 255 * np.maximum(mitts, hair)
        dbg[~cov] = 40
        Image.fromarray(dbg.astype(np.uint8)).save(os.path.join(a.dir, "mh_cyclist_regions.png"))
    print("wrote", os.path.join(a.dir, "mh_cyclist.png"), "covered %.0f%%" % (100.0 * cov.mean()),
          "| jersey hem %.3f m, collar %.3f, shorts end %.3f, height %.3f" % (float(np.mean(hip[2] + 0.095)), chin_z - 0.010, short_end, meta["height"]))


if __name__ == "__main__":
    main()
