# find_inst.py <world dir> <type prefix>[,...]  -> each instance's route km and distance from the route
import sys, os, glob, struct, zlib, json
import numpy as np
wd, pref = sys.argv[1], sys.argv[2].split(",")
m = json.load(open(os.path.join(wd, "world.json")))
ts = float(m["terrain"]["tile_size"])
def zf(p):
    b = open(p, "rb").read(); n = struct.unpack("<I", b[:4])[0]
    return np.frombuffer(zlib.decompress(b[4:]), "<f4")
r = zf(os.path.join(wd, "route.zf32")).reshape(-1, 8)
out = []
for f in glob.glob(os.path.join(wd, "tiles", "t_*.inst")):
    i, j = [int(x) for x in os.path.basename(f)[2:-5].split("_")]
    b = open(f, "rb").read(); raw = zlib.decompress(b[4:])
    nt = struct.unpack_from("<I", raw, 0)[0]; o = 4
    for _ in range(nt):
        ln = raw[o]; name = raw[o + 1:o + 1 + ln].decode(); o += 1 + ln
        cnt, stride = struct.unpack_from("<II", raw, o); o += 8 + 16
        d = np.frombuffer(raw, "<f4", cnt * stride, o).reshape(cnt, stride); o += cnt * stride * 4
        if any(name.startswith(p) for p in pref):
            for row in d:
                x, z = row[3] + i * ts, row[11] + j * ts
                k = int(np.argmin((r[:, 0] - x) ** 2 + (r[:, 2] - z) ** 2))
                out.append((r[k, 7] / 1000, name, float(np.hypot(r[k, 0] - x, r[k, 2] - z)), x, z))
for e in sorted(out):
    if e[2] < 60: print("km %.3f %-14s %5.1f m off  (%.0f, %.0f)" % e)
print(len(out), "in all")
