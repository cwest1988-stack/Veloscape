# glb_retex.py <in.glb> <out.glb> tint=r.g.b [keep=20] [ref=15] [gamma=0.6]
# A copy of a baked pixel model with its texture re-coloured: every texel brighter than `keep` (sum of r+g+b; the
# black tyres / empty texels stay) becomes the tint x (its brightness / ref)^gamma. For bins of other colours.
import sys, json, struct, io
import numpy as np
from PIL import Image
src, dst = sys.argv[1], sys.argv[2]
opt = dict(a.split("=", 1) for a in sys.argv[3:])
tint = np.array([float(v) for v in opt["tint"].split(".")])
keep, ref, gam = float(opt.get("keep", 20)), float(opt.get("ref", 15)), float(opt.get("gamma", 0.6))
b = open(src, "rb").read()
jl = struct.unpack_from("<I", b, 12)[0]
js = json.loads(b[20:20 + jl])
bo = 20 + jl
bl = struct.unpack_from("<I", b, bo)[0]
binc = bytearray(b[bo + 8:bo + 8 + bl])
img = js["images"][0]; bv = js["bufferViews"][img["bufferView"]]
off, ln = bv.get("byteOffset", 0), bv["byteLength"]
im = np.array(Image.open(io.BytesIO(bytes(binc[off:off + ln]))).convert("RGB")).astype(np.float64)
s = im.sum(-1)
lum = im.mean(-1)
k = np.power(np.maximum(lum, 1) / ref, gam)
new = np.clip(tint[None, None, :] * k[..., None], 0, 255)
out = np.where((s > keep)[..., None], new, im).astype(np.uint8)
buf = io.BytesIO(); Image.fromarray(out).save(buf, "PNG"); png = buf.getvalue()
# rebuild the binary chunk with the new image bytes (later views shift; everything 4-byte aligned)
pad = lambda x: x + b"\0" * ((4 - len(x) % 4) % 4)
parts, pos = [], 0
views = js["bufferViews"]
order = sorted(range(len(views)), key=lambda i: views[i].get("byteOffset", 0))
for i in order:
    v = views[i]; data = png if i == img["bufferView"] else bytes(binc[v.get("byteOffset", 0):v.get("byteOffset", 0) + v["byteLength"]])
    v["byteOffset"] = pos; v["byteLength"] = len(data)
    data = pad(data); parts.append(data); pos += len(data)
nb = b"".join(parts)
js["buffers"][0]["byteLength"] = len(nb)
jb = json.dumps(js, separators=(",", ":")).encode(); jb += b" " * ((4 - len(jb) % 4) % 4)
total = 12 + 8 + len(jb) + 8 + len(nb)
open(dst, "wb").write(struct.pack("<III", 0x46546C67, 2, total) + struct.pack("<II", len(jb), 0x4E4F534A) + jb + struct.pack("<II", len(nb), 0x004E4942) + nb)
Image.fromarray(out).save(dst[:-4] + ".png")
print("wrote", dst, len(png), "byte texture")
