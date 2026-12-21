"""Validate the GLB and style entry of each Veloscape voxel plot."""
import argparse
import io
import json
from pathlib import Path
import struct
import sys

import numpy as np
from PIL import Image

MODELS = Path(__file__).resolve().parents[1] / "assets/models_voxel"
MATERIAL = {"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicFactor": 0},
            "emissiveTexture": {"index": 1}, "emissiveFactor": [0.82, 0.72, 0.58]}
LIMITS = {
    "terrace": (17, 6.6, 11.7, 2500), "cottage_row": (17, 6.9, 9.8, 2500),
    "cottage": (17, 10.9, 9.6, 6600), "semi": (17, 21.8, 11.7, 6600),
    "detached": (17, 12.5, 11.7, 6600), "bungalow": (17, 18.8, 9.2, 6600),
    "church": (19, 22, 19.8, 6000), "pub": (14, 16, 11.9, 6000),
    "farm": (18, 26, 9.4, 4000), "chapel": (19, 22, 16, 6000),
    "field_barn": (10, 12, 8, 2000), "sheepfold": (12, 12, 2, 1500),
    "shop": (14, 16, 13, 4500), "store": (14, 16, 13, 4500),
    "school": (17, 22.6, 13, 4500), "apartment": (17, 22.6, 16, 7500),
}
VOCAB = {"finish": "red light yellow stone", "tone": "lime cots grit sand slate granite redsand whin",
         "church": "dark honey flint brick", "farm": "stone timber dutch modern brick"}


def unpack(path):
    data = path.read_bytes()
    if struct.unpack_from("<4sII", data) != (b"glTF", 2, len(data)):
        raise ValueError("invalid GLB header")
    size, kind = struct.unpack_from("<I4s", data, 12)
    if kind != b"JSON" or size % 4:
        raise ValueError("invalid JSON chunk")
    end = 20 + size
    length, kind = struct.unpack_from("<I4s", data, end)
    if kind != b"BIN\0" or length % 4 or end + 8 + length != len(data):
        raise ValueError("invalid binary chunk")
    return json.loads(data[20:end]), data[end + 8:]


def image(doc, binary, index):
    ref = doc["images"][index]
    if ref.get("mimeType") != "image/png" or "uri" in ref:
        raise ValueError("expected an embedded PNG")
    view = doc["bufferViews"][ref["bufferView"]]
    start = view.get("byteOffset", 0)
    with Image.open(io.BytesIO(binary[start:start + view["byteLength"]])) as img:
        if img.format != "PNG" or img.mode != "RGB" or img.size != (1280, 1280):
            raise ValueError("expected RGB PNG at 1280 x 1280")
        return img.copy()


def accessor(doc, binary, index, kind, component, dtype, width):
    acc = doc["accessors"][index]
    if (acc["type"], acc["componentType"]) != (kind, component) or acc.get("normalized") or "sparse" in acc:
        raise ValueError(f"invalid {kind} accessor")
    view = doc["bufferViews"][acc["bufferView"]]
    start = view.get("byteOffset", 0)
    offset = acc.get("byteOffset", 0)
    item = np.dtype(dtype).itemsize
    stride = view.get("byteStride", width * item)
    count = acc["count"]
    if count <= 0 or min(start, offset) < 0 or stride < width * item or offset + (count - 1) * stride + width * item > view["byteLength"]:
        raise ValueError("accessor exceeds buffer view")
    return np.ndarray((count, width), dtype=dtype, buffer=binary, offset=start + offset, strides=(stride, item))


def name_finish(name):
    name = name.lower()
    for finish, words in (("stone", "stone grit cotswold"), ("yellow", "yellow buff"),
                          ("light", "white render pebbledash roughcast cream thatch lakeland flint")):
        if any(word in name for word in words.split()):
            return finish
    return "red"


def verify(path, style, strict):
    errors = []

    def check(ok, message):
        if not ok:
            errors.append(message)

    group = path.parent.name
    depth, width, height, budget = LIMITS[group]
    check(style is not None, "missing style entry")
    if style is not None:
        check(all(k in VOCAB and v in VOCAB[k].split() for k, v in style.items()), "invalid style vocabulary")
        if strict:
            finish = style.get("finish")
            check(finish and name_finish(path.name) == finish, "finish missing or inconsistent with filename")
            check(finish != "stone" or "tone" in style, "stone tone required")
            check(group not in {"church", "farm"} or group in style, f"{group} style tag required")

    doc, binary = unpack(path)
    check(set(doc) == set("accessors asset bufferViews buffers images materials meshes nodes samplers scene scenes textures".split())
          and doc["asset"] == {"version": "2.0"}, "unexpected glTF document keys")
    check(doc["scene"] == 0 and doc["scenes"] == [{"nodes": [0]}] and doc["nodes"] == [{"mesh": 0}], "expected one untransformed mesh node")
    check(len(doc["meshes"]) == 1 and len(doc["meshes"][0]["primitives"]) == 1, "expected one mesh and primitive")
    check(doc["materials"] == [MATERIAL], "material does not match voxel specification")
    check(doc["samplers"] == [{"magFilter": 9728, "minFilter": 9984}], "incorrect atlas sampler")
    check(len(doc["images"]) == 2 and doc["textures"] == [{"sampler": 0, "source": i} for i in range(2)], "incorrect atlas bindings")
    primitive = doc["meshes"][0]["primitives"][0]
    attributes = primitive["attributes"]
    check(set(attributes) == {"POSITION", "NORMAL", "TEXCOORD_0"} and primitive.get("mode", 4) == 4 and primitive["material"] == 0, "incorrect triangle attributes")
    xyz = accessor(doc, binary, attributes["POSITION"], "VEC3", 5126, "<f4", 3)
    normal = accessor(doc, binary, attributes["NORMAL"], "VEC3", 5126, "<f4", 3)
    uv = accessor(doc, binary, attributes["TEXCOORD_0"], "VEC2", 5126, "<f4", 2)
    indices = accessor(doc, binary, primitive["indices"], "SCALAR", 5123, "<u2", 1).ravel()
    if len(indices) % 3 or int(indices.max()) >= len(xyz) or len(xyz) != len(uv) or len(xyz) != len(normal):
        raise ValueError("invalid vertex or index arrays")
    if not all(np.isfinite(a).all() for a in (xyz, normal, uv)):
        raise ValueError("non-finite vertex data")
    check(len(xyz) <= 65535 and len(indices) // 3 <= budget, "mesh exceeds vertex or triangle budget")
    lo, hi = xyz.min(axis=0), xyz.max(axis=0)
    span = hi - lo
    if not strict:
        width = max(width, {"detached": 15.91, "cottage": 11.0}.get(group, 0))
    check(span[0] <= width + .015, "plot too wide")
    check(abs(hi[0] + lo[0]) <= 1.11 and abs(hi[2] + lo[2]) <= (.02 if strict else .35), "off-centre plot")
    slack = .34 if group == "semi" and not strict else .015
    check(abs(span[2] - depth) <= slack and abs(hi[2] - depth / 2) <= slack, "wrong depth or front boundary")
    check(-.701 <= lo[1] <= (-.4 if strict else .001) and hi[1] <= height + .02, "incorrect skirt or height")
    check(path.stat().st_size <= (700_000 if strict else 702_000), "GLB exceeds size budget")
    check((uv >= 0).all() and (uv < 1).all(), "UV outside atlas")
    tile_uv = uv[indices.reshape(-1, 3)] * 8
    cells = np.floor(tile_uv.min(axis=1) + 1e-6)
    crosses = (tile_uv.max(axis=1) > cells + 1.000001).any(axis=1)
    if strict:
        check(not crosses.any(), "triangle crosses atlas cells")
    elif crosses.any():
        print(f"{path}: legacy UV warning on {np.count_nonzero(crosses)} triangles", file=sys.stderr)
    albedo, emissive = (np.asarray(image(doc, binary, i)) for i in range(2))
    if strict:
        used = set(map(tuple, cells.astype(int)))
        solid = set()
        for col, row in used:
            if not 0 <= row < 8 or not 0 <= col < 8:
                continue
            y, x = 160 * row, 160 * col
            a = albedo[y:y+160, x:x+160]
            e = emissive[y:y+160, x:x+160]
            if a[80, 80].sum() >= 8 and e[80, 80].sum() <= 20:
                solid.add((col, row))
                check(not e.any(), f"material cell ({row}, {col}) has emissive pixels")
            elif e[80, 80].sum() <= 20 and group not in {"shop", "store"}:
                sprite = not a[34:].any() and not a[:, 34:].any()
                # Legacy paint swatches use flat columns in two bands at the top.
                band_changes = np.count_nonzero(np.any(a[1:] != a[:-1], axis=(1, 2)))
                swatch = not e.any() and not a[40:].any() and band_changes <= 2
                check(sprite or swatch, f"sprite cell ({row}, {col}) exceeds sprite bounds")
        for row in range(8):
            for col in range(8):
                if (col, row) in used:
                    continue
                bounds = np.s_[160*row:160*(row+1), 160*col:160*(col+1)]
                check(not albedo[bounds].any() and not emissive[bounds].any(),
                      f"unused atlas cell ({row}, {col}) is not black")
        material = np.array([tuple(cell) in solid for cell in cells], dtype=bool)
        tris = indices.reshape(-1, 3)[material]
        if len(tris):
            edges_3d = np.linalg.norm(xyz[tris] - xyz[np.roll(tris, 1, axis=1)], axis=2)
            edges_uv = np.linalg.norm(uv[tris] - uv[np.roll(tris, 1, axis=1)], axis=2) * 1280
            usable = (edges_3d >= .15) & (edges_uv > .1)
            if usable.any():
                check(abs(np.median(edges_uv[usable] / edges_3d[usable]) - 12) <= .25,
                      "material texel density differs from 12 px/m")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="+", type=Path)
    parser.add_argument("--strict", action="store_true")
    parser.add_argument("--styles", type=Path, default=MODELS / "styles.json")
    parser.add_argument("--held-styles", type=Path, default=MODELS / "_hold/styles_hold.json")
    args = parser.parse_args()
    installed = json.loads(args.styles.read_text(encoding="utf-8"))["models"]
    held = json.loads(args.held_styles.read_text(encoding="utf-8"))["models"] if args.held_styles.exists() else {}
    files = sorted({f for path in args.paths for f in (path.rglob("*.glb") if path.is_dir() else [path])})
    if not files:
        parser.error("no models found")
    failures = 0
    for path in files:
        styles = held if "_hold" in path.parts else installed
        try:
            errors = verify(path, styles.get(f"{path.parent.name}/{path.name}"), args.strict)
        except (ValueError, TypeError, OSError, KeyError, IndexError, struct.error) as exc:
            errors = [str(exc)]
        for error in errors:
            print(f"{path}: {error}", file=sys.stderr)
        failures += bool(errors)
    print(f"{len(files) - failures}/{len(files)} models passed")
    return int(bool(failures))


if __name__ == "__main__":
    raise SystemExit(main())
