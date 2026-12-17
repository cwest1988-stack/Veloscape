import json, struct, sys, io
import numpy as np
from PIL import Image
for p in sys.argv[1:]:
    b = open(p, "rb").read()
    jl = struct.unpack("<I", b[12:16])[0]
    j = json.loads(b[20:20 + jl])
    binoff = 20 + jl + 8
    print(p.split("/")[-1], "materials:", [(m.get("name"), m.get("alphaMode"), m.get("doubleSided")) for m in j.get("materials", [])])
    for n in j.get("nodes", []):
        print("  node", n.get("name"), {k: n[k] for k in n if k in ("translation", "rotation", "scale", "matrix")})
    for m in j["meshes"]:
        for pr in m["primitives"]:
            acc = j["accessors"][pr["attributes"]["POSITION"]]
            print("  pos min", acc.get("min"), "max", acc.get("max"), "count", acc["count"])
    for im in j.get("images", []):
        bv = j["bufferViews"][im["bufferView"]]
        data = b[binoff + bv.get("byteOffset", 0): binoff + bv.get("byteOffset", 0) + bv["byteLength"]]
        img = Image.open(io.BytesIO(data)); a = np.asarray(img.convert("RGBA"))
        print("  image", img.size, img.mode, "alpha<128:", round(float((a[..., 3] < 128).mean()), 3))
