"""Map and re-tone a voxel plot's masonry without changing its mesh."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import struct
import sys

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_voxel_plot import MODELS, accessor, image, name_finish, unpack

ROOT = MODELS.parents[1]
CONFIG = ROOT / "tools/voxel_retone.json"
MAPS = MODELS / "cellmaps.json"
STYLE = MODELS / "styles.json"
HELD_STYLE = MODELS / "_hold/styles_hold.json"
ROLES = ("wall", "roof", "stone_copy")
LUMA = np.array([.299, .587, .114])
COLOURS = {"wall": "#ffa941", "roof": "#66bcec", "stone_copy": "#ee87a9"}


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def source(name):
    key = Path(name)
    if key.is_absolute() or len(key.parts) != 2 or ".." in key.parts or key.suffix != ".glb":
        raise ValueError(f"expected set/file.glb, got {name}")
    if read_json(STYLE)["models"].get(key.as_posix(), {}).get("finish") != "stone":
        raise ValueError(f"not an installed stone source: {name}")
    return MODELS / key


def digest(path):
    return hashlib.sha1(path.read_bytes()).hexdigest()


def colour(value):
    return np.array([int(value[i:i+2], 16) for i in (0, 2, 4)], dtype=np.float64)


def stone_ramp(config, tone):
    families = read_json(ROOT / config["wall_json"])["families"]
    if tone not in families:
        raise ValueError(f"missing wall palette for {tone}")
    family = families[tone]
    ramp = np.array([colour(c) for c in family["palette"][1:8]])
    ramp = np.vstack((np.zeros(3), ramp, np.full(3, 255)))
    if (np.diff(ramp @ LUMA) <= 0).any():
        raise ValueError(f"wall ramp is not ordered by luminance: {tone}")
    target = np.asarray(family["face_stone_mean"]) @ LUMA * config["tones"][tone]["lift"]
    return ramp, target


def area(array, cell):
    row, col = cell
    return array[row*160:(row+1)*160, col*160:(col+1)*160]


def validate_map(path, mapping, require_checked=True):
    if require_checked and not mapping.get("checked"):
        raise ValueError(f"cell map needs owner review: {path.name}")
    if mapping.get("sha1") != digest(path):
        raise ValueError(f"source hash changed: {path.name}")
    all_cells = set()
    for role in ROLES:
        for cell in mapping[role]:
            if len(cell) != 2 or any(type(n) is not int or not 0 <= n < 8 for n in cell):
                raise ValueError(f"invalid atlas cell {cell}")
            if tuple(cell) in all_cells:
                raise ValueError(f"atlas cell appears twice: {cell}")
            all_cells.add(tuple(cell))
    if mapping["stone_copy"] and not mapping["wall"]:
        raise ValueError("stone_copy needs a wall cell")


def retone(path, mapping, config, tone, roof, *, require_checked=True):
    validate_map(path, mapping, require_checked)
    ramp, target = stone_ramp(config, tone)
    document, binary = unpack(path)
    atlas = np.array(image(document, binary, 0))
    for role in ("wall", "roof"):
        if role == "roof" and roof == "keep":
            continue
        for cell in mapping[role]:
            tile = area(atlas, cell)
            luminance = tile.astype(np.float64) @ LUMA
            delta = config["contrast"] * (luminance - luminance.mean())
            if role == "wall":
                out = np.stack([np.interp(target + delta, ramp @ LUMA, ramp[:, c]) for c in range(3)], axis=-1)
            else:
                tint = colour(config["roofs"][roof])
                mean = tint @ LUMA
                out = (1 + delta[..., None] / mean) * tint
            tile[:] = np.floor(out + .5).clip(0, 255).astype(np.uint8)
    for cell in mapping["stone_copy"]:
        area(atlas, cell)[:] = area(atlas, mapping["wall"][0])
    png = io.BytesIO()
    Image.fromarray(atlas).save(png, "PNG", compress_level=9)
    view_index = document["images"][0]["bufferView"]
    view = document["bufferViews"][view_index]
    start, size = view.get("byteOffset", 0), view["byteLength"]
    end = start + ((size + 3) & ~3)
    replacement = png.getvalue()
    padded = replacement + bytes(-len(replacement) % 4)
    shift = len(padded) - (end - start)
    payload = binary[:start] + padded + binary[end:]
    view["byteLength"] = len(replacement)
    for i, other in enumerate(document["bufferViews"]):
        if i != view_index and other.get("byteOffset", 0) >= end:
            other["byteOffset"] += shift
    document["buffers"][0]["byteLength"] += shift
    meta = json.dumps(document, separators=(",", ":")).encode()
    meta += b" " * (-len(meta) % 4)
    return struct.pack("<4sII", b"glTF", 2, 28 + len(meta) + len(payload)) + (
        struct.pack("<I4s", len(meta), b"JSON") + meta + struct.pack("<I4s", len(payload), b"BIN\0") + payload)


def mesh_cells(path):
    doc, binary = unpack(path)
    p = doc["meshes"][0]["primitives"][0]
    a = p["attributes"]
    xyz = accessor(doc, binary, a["POSITION"], "VEC3", 5126, "<f4", 3)
    uv = accessor(doc, binary, a["TEXCOORD_0"], "VEC2", 5126, "<f4", 2)
    ids = accessor(doc, binary, p["indices"], "SCALAR", 5123, "<u2", 1).reshape(-1, 3)
    return xyz[ids], np.floor(uv[ids].min(axis=1)[:, ::-1] * 8 + 1e-6).astype(int), image(doc, binary, 0)


def propose(path):
    tris, cells, atlas = mesh_cells(path)
    origins = tris.mean(axis=1)
    cross = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])
    size = np.linalg.norm(cross, axis=1)
    ny = np.divide(cross[:, 1], size, out=np.zeros_like(size), where=size > 0)
    vertical = np.abs(ny) < .15
    sloped = (ny > .3) & (ny < .97)
    front = origins[:, 2] > tris[..., 2].max() - 6
    red = {}
    masonry = {}
    roof = {}
    boundary = {}
    for cell in map(tuple, np.unique(cells, axis=0).tolist()):
        rgb = area(np.asarray(atlas), cell)
        r, g, b = np.mean(rgb, axis=(0, 1))
        mask = (cells == cell).all(axis=1)
        flat = size[mask & vertical].sum() / 2
        slope = size[mask & sloped].sum() / 2
        raised = size[mask & vertical & (origins[:, 1] > 1.6)].sum() / 2
        if slope and slope >= .6 * size[mask].sum() / 2:
            roof[cell] = slope
        if r > g * 1.25 and r > b * 1.3 and 45 < (r+g+b)/3 < 195:
            red[cell] = flat
        if 48 < rgb[80, 80] @ LUMA < 200 and max(r,g,b) - min(r,g,b) < 65 and g <= r + 8:
            masonry[cell] = raised
            boundary[cell] = size[mask & vertical & front & (origins[:, 1] < 1.6)].sum() / 2
    roof_cell = max(roof, key=roof.get) if roof else None
    walls = [c for c in masonry if masonry[c] > 0 and c != roof_cell]
    best = max(walls, key=masonry.get) if walls else None
    garden = max(boundary, key=boundary.get) if boundary else None
    wall_cells = [c for c in (best, garden) if c is not None and c != roof_cell and (c == best or boundary[c] >= 5)]
    brick = [c for c in red if c not in wall_cells and c != roof_cell and red[c] >= 5]
    return {"sha1": digest(path), "wall": list(dict.fromkeys(wall_cells)),
            "roof": [roof_cell] if roof_cell is not None else [], "stone_copy": brick,
            "note": "Candidate from triangle area and atlas colour. Review every role.", "checked": ""}


def map_sheet(path, mapping, output):
    tris, cells, atlas = mesh_cells(path)
    result = Image.new("RGB", (1096, 686), "#1c222b")
    result.paste(atlas.resize((640,640), Image.Resampling.NEAREST), (14, 34))
    draw = ImageDraw.Draw(result)
    draw.text((14, 10), path.name, fill="white", font_size=16)
    by_cell = {tuple(cell): role for role in ROLES for cell in mapping[role]}
    for (r,c),role in by_cell.items():
        x,y=14+80*c,34+80*r
        draw.rectangle((x,y,x+79,y+79), outline=COLOURS[role], width=3)
        draw.text((x+4,y+5), f"{r},{c}", fill="white", stroke_width=2, stroke_fill="black")
    for i, (axes, near_axis, sign, caption) in enumerate([((0,1),2,1,"Front +Z"),((0,2),1,1,"Plan")]):
        y0 = 54+i*276
        draw.text((696,y0-20), caption, fill="white")
        xy = tris[..., list(axes)].copy()
        xy[...,1] *= -1
        low, high = xy.min(axis=(0,1)), xy.max(axis=(0,1))
        scale = min(360/max(.1,high[0]-low[0]),220/max(.1,high[1]-low[1]))
        xy = (xy-low)*scale + [704,y0]
        for j in np.argsort(sign*tris[..., near_axis].mean(axis=1), kind="stable"):
            role = by_cell.get(tuple(cells[j]))
            draw.polygon([tuple(point) for point in xy[j]], fill=COLOURS.get(role,"#586476"))
    for i, role in enumerate(ROLES):
        draw.text((704,598+i*22), f"{role}: {mapping[role]}", fill=COLOURS[role])
    output.parent.mkdir(parents=True, exist_ok=True)
    result.save(output)


def outputs(config):
    for job in config["jobs"]:
        src = source(job["src"])
        suffix = job.get("stem", src.stem.removeprefix("Dale_Stone_"))
        for tone in dict.fromkeys(job["tones"] + job.get("hold_tones", [])):
            name = config["tones"][tone]["prefix"] + suffix + ".glb"
            if name_finish(name) != "stone" or Path(name).name != name:
                raise ValueError(f"invalid stone output name: {name}")
            held = tone in job.get("hold_tones", []) or (src.parent.name in {"farm", "church"} and tone not in {"sand","grit"})
            roof = job.get("roof", {}).get(tone, config["tones"][tone]["roof"])
            dst = (MODELS / "_hold" if held else MODELS) / src.parent.name / name
            style = {"finish": "stone", "tone": tone}
            current = read_json(STYLE)["models"][job["src"]]
            for tag in ("farm","church"):
                value = job.get(tag,{}).get(tone,current.get(tag))
                if value:
                    style[tag] = value
            yield job["src"], src, tone, roof, dst, style, held


def update_styles(path, entries):
    if not path.exists():
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_text('{"version": 1, "models": {}}\n',encoding="utf-8")
    old = path.read_bytes()
    doc = json.loads(old)
    lines = old.splitlines(keepends=True)
    if not doc["models"]:
        doc["models"].update(entries)
        path.write_text(json.dumps(doc,indent=2)+"\n",encoding="utf-8")
        return
    for key, value in sorted(entries.items()):
        if key in doc["models"]:
            if doc["models"][key] != value:
                raise ValueError(f"existing style differs for {key}")
            continue
        quoted=json.dumps(key)
        new=f"    {quoted}: {json.dumps(value)},"
        following=[k for k in doc["models"] if k>key]
        if following:
            marker = json.dumps(min(following)).encode()+b":"
            index=next(i for i,line in enumerate(lines) if line.lstrip().startswith(marker))
            eol=b"\r\n" if lines[index].endswith(b"\r\n") else b"\n"
            lines.insert(index,new.encode()+eol)
        else:
            marker=json.dumps(max(doc["models"])).encode()+b":"
            index=next(i for i,line in enumerate(lines) if line.lstrip().startswith(marker))
            eol=b"\r\n" if lines[index].endswith(b"\r\n") else b"\n"
            lines[index]=lines[index].rstrip(b"\r\n")+b","+eol
            lines.insert(index+1,new.rstrip(",").encode()+eol)
        doc["models"][key]=value
    if b"".join(lines)!=old:
        path.write_bytes(b"".join(lines))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    maps = commands.add_parser("map")
    maps.add_argument("sources", nargs="+")
    maps.add_argument("--sheet", type=Path)
    maps.add_argument("--write", action="store_true")
    for command in ("build","check","preview"):
        p = commands.add_parser(command)
        p.add_argument("--only")
        if command=="build":
            p.add_argument("--dry-run",action="store_true")
        if command=="preview":
            p.add_argument("--out", type=Path, required=True)
    args=parser.parse_args()
    cellmaps = read_json(MAPS) if MAPS.exists() else {"version":1,"models":{}}
    mappings=cellmaps["models"]
    if args.command=="map":
        for name in args.sources:
            src=source(name)
            key=Path(name).as_posix()
            mapping=mappings.get(key) or propose(src)
            print(json.dumps({key:mapping},indent=2))
            if args.sheet:
                map_sheet(src,mapping,args.sheet/f"{src.stem}-cell-map.png")
            mappings.setdefault(key,mapping)
        if args.write:
            MAPS.write_text(json.dumps(cellmaps,indent=2)+"\n",encoding="utf-8")
        return
    config=read_json(CONFIG)
    only=set(args.only.split(",")) if args.only else None
    results=[]
    for key,src,tone,roof,dst,style,held in outputs(config):
        if only and dst.stem not in only:
            continue
        data=retone(src,mappings[key],config,tone,roof,require_checked=args.command!="preview")
        results.append((dst,data,style,held,mappings[key]))
    if not results or (only and only != {item[0].stem for item in results}):
        raise ValueError("unknown or empty output selection")
    styles={False:{},True:{}}
    for dst,data,style,held,mapping in results:
        print(f"{dst.name}: {len(data)} bytes; " + ", ".join(f"{r}={mapping[r]}" for r in ROLES))
        if args.command=="check":
            if dst.read_bytes()!=data:
                raise ValueError(f"output differs from deterministic rebuild: {dst}")
            table=read_json(HELD_STYLE if held else STYLE)["models"]
            if table.get(f"{dst.parent.name}/{dst.name}")!=style:
                raise ValueError(f"output style differs: {dst}")
        elif args.command=="preview":
            target=args.out/dst.relative_to(MODELS)
            target.parent.mkdir(parents=True,exist_ok=True)
            target.write_bytes(data)
        elif not args.dry_run:
            if dst.exists() and dst.read_bytes()!=data:
                raise ValueError(f"refusing to overwrite an existing differently built model: {dst}")
            styles[held][f"{dst.parent.name}/{dst.name}"]=style
    if args.command=="build" and not args.dry_run:
        for held,entries in styles.items():
            if entries:
                update_styles(HELD_STYLE if held else STYLE,entries)
        for dst,data,_,_,_ in results:
            if not dst.exists():
                dst.parent.mkdir(parents=True,exist_ok=True)
                dst.write_bytes(data)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise SystemExit(f"voxel_retone: {exc}")
