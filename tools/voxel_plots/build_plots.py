"""Write the four stone farmyards from the regional asset brief."""
import argparse
import io
import json
import math
from pathlib import Path
import struct
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from check_voxel_plot import MATERIAL, MODELS

CELL_DIR = Path(__file__).with_name("cells")
VARIANTS = {
    "F6_Stone_Farm_Sandstone": ((162, 147, 122), (110, 106, 92), False),
    "F7_Stone_Farm_Gritstone": ((138, 127, 106), (92, 86, 75), False),
    "F8_Stone_Farm_Limestone": ((185, 183, 174), (106, 101, 87), True),
    "F9_Teesdale_White_Farm": ((162, 147, 122), (78, 85, 96), False),
}
MATERIALS = ("wall", "flags", "earth", "grass", "door", "metal", "wash", "window",
             "dressings", "barn", "setts")
SLOTS = {key: divmod(i, 8) for i, key in enumerate(MATERIALS)}


def recolour(tile, target):
    values = np.asarray(tile, dtype=np.float64)
    brightness = values @ np.array([.2126, .7152, .0722])
    varied = brightness[..., None] - np.median(brightness)
    return Image.fromarray(np.uint8(np.clip(np.rint(np.array(target) + varied), 1, 255)))


def atlases(name, stone, flag_tone, used):
    output = [Image.new("RGB", (1280, 1280)) for _ in range(2)]
    colours = {"wall": stone, "flags": flag_tone, "wash": (232, 230, 222),
               "barn": (91, 84, 72) if name.startswith("F7") else stone,
               "dressings": (168, 146, 110) if name.startswith("F8") else tuple(max(1, x-8) for x in stone)}
    for key in MATERIALS:
        if key not in used:
            continue
        rr, cc = SLOTS[key]
        for i, target in enumerate(output):
            if i == 1 and key != "window":
                continue
            filename = "window_emissive" if i == 1 else key
            with Image.open(CELL_DIR / f"{filename}.png") as src:
                tile = src.copy()
            if key == "window":
                # Some legacy window cells contain other swatches outside the sprite.
                clean = Image.new("RGB", (160, 160))
                clean.paste(tile.crop((0, 0, 32, 32)))
                tile = clean
            if i == 0 and key in colours:
                tile = recolour(tile, colours[key])
            target.paste(tile, (160*cc, 160*rr))
    return output


class Plot:
    def __init__(self):
        self.vertices = []
        self.indices = []
        self.materials = set()

    def face(self, points, material, sprite=False):
        a, b, c = np.array(points[:3], dtype=float)
        axis = b-a
        u = axis / np.linalg.norm(axis)
        normal = np.cross(axis, c-a)
        normal /= np.linalg.norm(normal)
        v = np.cross(normal, u)
        coords = np.array([[(p-a) @ u, (p-a) @ v] for p in points])
        coords -= coords.min(axis=0)
        coords[:, 1] = coords[:, 1].max() - coords[:, 1]
        coords *= 12
        if sprite:
            coords *= 31 / coords.max(axis=0)
        if coords.max() > 158:
            raise ValueError("split face across multiple rectangles")
        self.materials.add(material)
        row, col = SLOTS[material]
        start = len(self.vertices)
        for pos, uv in zip(points, coords):
            self.vertices.append([*pos, *normal, *((uv + [160*col+.5, 160*row+.5]) / 1280)])
        for i in range(1, len(points)-1):
            self.indices.extend((start, start+i, start+i+1))

    def panel(self, a, b, c, d, material, sprite=False):
        # Split long rectangles so material coordinates stay in one atlas cell.
        n = max(1, math.ceil(math.dist(a, b) / 12.9))
        m = max(1, math.ceil(math.dist(a, d) / 12.9))
        a, b, d = map(np.array, (a, b, d))
        def pos(i,j):
            return a + (b-a)*i/n + (d-a)*j/m
        for i in range(n):
            for j in range(m):
                self.face([pos(i,j),pos(i+1,j),pos(i+1,j+1),pos(i,j+1)], material, sprite)

    def box(self, x, y, z, xx, yy, zz, material, top=None):
        a,b,c,d = (x,y,z),(xx,y,z),(xx,y,zz),(x,y,zz)
        e,f,g,h = (x,yy,z),(xx,yy,z),(xx,yy,zz),(x,yy,zz)
        for points, mat in [( (a,b,c,d),material),((h,g,f,e),top or material),
                            ((d,c,g,h),material),((b,a,e,f),material),
                            ((a,d,h,e),material),((c,b,f,g),material)]:
            self.panel(*points, mat)

    def roof(self, x, z, xx, zz, eave, ridge, walls):
        middle = (z+zz)/2
        self.face([(x,eave,z),(x,eave,zz),(x,ridge,middle)], walls)
        self.face([(xx,eave,zz),(xx,eave,z),(xx,ridge,middle)], walls)
        x -= .2
        xx += .2
        self.panel((x,eave,z-.2),(x,ridge,middle),(xx,ridge,middle),(xx,eave,z-.2),"flags")
        self.panel((x,ridge,middle),(x,eave,zz+.2),(xx,eave,zz+.2),(xx,ridge,middle),"flags")
        self.box(x,ridge-.04,middle-.10,xx,ridge+.12,middle+.10,"flags")

    def window(self, x, y, z, w=.8, height=1.2):
        self.box(x-.16,y-.16,z-.08,x+w+.16,y+height+.16,z+.06,"dressings")
        z += .064
        self.panel((x,y,z),(x+w,y,z),(x+w,y+height,z),(x,y+height,z),"window",True)
        self.box(x-.18,y-.20,z-.07,x+w+.18,y-.10,z+.12,"dressings")


def farmyard(name):
    p = Plot()
    washed = name.startswith("F9")
    house = "wash" if washed else "wall"
    barn = "wash" if washed else "barn"
    # Plot skirt, bare yard, front setts and grass verge.
    p.box(-13,-.46,-9,13,0,9,"earth")
    p.box(-12.8,0,-8.8,-9.8,.025,8.8,"grass")
    p.box(-9.8,0,6,12.8,.025,8.8,"setts")
    p.box(-9.6,0,-6,-.4,4.8,.4,house)
    p.roof(-9.6,-6,-.4,.4,4.8,6.8,house)
    for x in (-9.2,-1.6):
        p.box(x,5.7,-3.2,x+.8,7.4,-2.4,"wall")
        p.box(x-.08,7.36,-3.28,x+.88,7.55,-2.32,"dressings")
        for dx in (.1,.46):
            p.box(x+dx,7.55,-2.98,x+dx+.24,7.93,-2.74,"door")
    for x in (-8.4,-5.4,-2.4):
        p.window(x,2.9,.404)
    for x in (-8.4,-2.4):
        p.window(x,.95,.404)
    p.box(-6.0,0,.4,-4.0,2.3,1.5,house)
    p.roof(-6.0,.4,-4.0,1.5,2.3,2.9,house)
    p.box(-5.6,0,1.497,-4.4,2.05,1.53,"door")
    # Bank barn with a raised rear approach and upper cart door.
    p.box(1.4,0,-5.4,11.8,4.6,1.8,barn)
    p.roof(1.4,-5.4,11.8,1.8,4.6,6.8,barn)
    p.box(1.4,0,-8.8,11.8,1.6,-5.4,"wall","grass")
    p.box(5.4,0,-8.81,8.6,1.64,-5.35,"setts")
    p.box(5.6,1.6,-5.46,8.4,4.0,-5.39,"door")
    p.box(4.7,0,1.79,8.3,2.85,1.85,"dressings")
    p.box(4.94,0,1.845,8.06,2.54,1.89,"door")
    for x in (2.6,4.0,8.9,10.3):
        p.box(x,3.3,1.799,x+.29,3.89,1.85,"dressings")
        p.box(x+.08,3.42,1.848,x+.21,3.77,1.867,"metal")
    for x in (1.42,11.42):
        for level in range(6):
            bottom = .35 + .69*level
            p.box(x, bottom, 1.797, x+.35,bottom+.26,1.85,"dressings")
    # Coping, gate pillars, five galvanised bars and a stone trough.
    for a,b in [(-13,-3),(3,13)]:
        p.box(a,0,8.48,b,.84,8.91,"wall")
        p.box(a,.84,8.4,b,1.0,9.0,"wall")
    for x in (-3.25,2.64):
        p.box(x,0,8.35,x+.60,1.3,9,"dressings")
    for level in range(5):
        y=.25+level*.16
        p.box(-2.65,y,8.66,2.64,y+.055,8.73,"metal")
    for x in (-2.65,-.05,2.56):
        p.box(x,.2,8.651,x+.08,1,8.739,"metal")
    for x in (-10.5,-8.1):
        p.box(x,0,4.5,x+.17,.55,5.32,"wall")
    for z in (4.5,5.15):
        p.box(-10.33,0,z,-8.1,.55,z+.17,"wall")
    p.box(-10.33,0,4.67,-8.1,.16,5.15,"metal")
    # The yard sits on a shallow plinth. Keep the skirt buried on uneven sites.
    for vertex in p.vertices:
        if vertex[1] >= 0:
            vertex[1] += .44
    return p


def write_glb(path, plot, textures):
    data = bytearray()
    views = []

    def append(blob, **options):
        views.append(dict(buffer=0, byteOffset=len(data), byteLength=len(blob), **options))
        data.extend(blob)
        data.extend(bytes(-len(data) % 4))
        return len(views)-1

    vertices = np.asarray(plot.vertices, dtype="<f4")
    indices = np.asarray(plot.indices, dtype="<u2")
    vertex_view = append(vertices.tobytes(), byteStride=32, target=34962)
    index_view = append(indices.tobytes(), target=34963)
    access = [{"bufferView": vertex_view, "byteOffset": i, "componentType": 5126,
               "count": len(vertices), "type": t} for i,t in [(0,"VEC3"),(12,"VEC3"),(24,"VEC2")]]
    access[0].update(min=vertices[:,:3].min(axis=0).tolist(), max=vertices[:,:3].max(axis=0).tolist())
    access.append({"bufferView": index_view, "componentType": 5123, "count": indices.size, "type": "SCALAR"})
    images = []
    for texture in textures:
        png = io.BytesIO()
        texture.save(png, "PNG", optimize=True)
        images.append({"bufferView": append(png.getvalue()), "mimeType": "image/png"})
    gltf = {"asset":{"version":"2.0"}, "accessors":access, "bufferViews":views,
            "buffers":[{"byteLength":len(data)}], "images":images, "materials":[MATERIAL],
            "meshes":[{"primitives":[{"attributes":{"POSITION":0,"NORMAL":1,"TEXCOORD_0":2},
                                     "indices":3,"material":0,"mode":4}]}],
            "nodes":[{"mesh":0}], "scene":0, "scenes":[{"nodes":[0]}],
            "samplers":[{"magFilter":9728,"minFilter":9984}],
            "textures":[{"sampler":0,"source":i} for i in range(2)]}
    metadata = json.dumps(gltf, separators=(",", ":")).encode()
    metadata += b" " * (-len(metadata) % 4)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(struct.pack("<4sII", b"glTF", 2, 28+len(metadata)+len(data))
                     + struct.pack("<I4s", len(metadata), b"JSON") + metadata
                     + struct.pack("<I4s", len(data), b"BIN\0") + data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", default=",".join(VARIANTS))
    parser.add_argument("--out", type=Path, default=MODELS)
    args = parser.parse_args()
    for name in args.only.split(","):
        if name not in VARIANTS:
            parser.error(f"unknown farmyard {name}")
        stone, flags, held = VARIANTS[name]
        path = args.out / ("_hold/farm" if held else "farm") / f"{name}.glb"
        mesh = farmyard(name)
        write_glb(path, mesh, atlases(name, stone, flags, mesh.materials))
        print(f"{path}: {len(mesh.indices)//3} triangles, {path.stat().st_size} bytes")


if __name__ == "__main__":
    main()
