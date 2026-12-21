"""Re-tone invariants for the pilot and the two reference plots in the brief."""
import hashlib
from pathlib import Path
import tempfile

import numpy as np

import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_voxel_plot import image, name_finish, unpack, verify
from voxel_retone import (CONFIG, LUMA, MAPS, area, colour, digest,
                          read_json, retone, source, stone_ramp, validate_map)


def view_bytes(doc, data, index):
    view = doc["bufferViews"][index]
    start = view.get("byteOffset", 0)
    return data[start:start + view["byteLength"]]


def same_structure(src, dst, cells):
    a, left = unpack(src)
    b, right = unpack(dst)
    assert a["accessors"] == b["accessors"]
    albedo = a["images"][0]["bufferView"]
    for index in range(len(a["bufferViews"])):
        if index != albedo:
            assert view_bytes(a, left, index) == view_bytes(b, right, index)
    old = np.asarray(image(a, left, 0))
    new = np.asarray(image(b, right, 0))
    for row in range(8):
        for col in range(8):
            changed = not np.array_equal(area(old, (row, col)), area(new, (row, col)))
            assert changed == ((row, col) in cells), (row, col)
    return old, new


def expect_failure(call, message):
    try:
        call()
    except ValueError as exc:
        assert message in str(exc), exc
    else:
        raise AssertionError("expected refusal")


def test():
    config = read_json(CONFIG)
    mapping = read_json(MAPS)["models"]["cottage_row/C6_Stone_Row.glb"]
    cases = [
        ("cottage_row/C6_Stone_Row.glb", "sand", "sand_flags", mapping),
        ("terrace/Dale_Stone_R02_Terrace_All_Brick_Slate.glb", "cots", "cots_slate",
         {"wall": [[0,2]], "roof": [[1,4]], "stone_copy": [[2,0]]}),
        ("farm/F1_Stone_Bank_Barn.glb", "sand", "sand_flags",
         {"wall": [[0,1]], "roof": [[1,5]], "stone_copy": [[2,6]]}),
    ]
    with tempfile.TemporaryDirectory() as temp:
        for name, tone, roof, roles in cases:
            src = source(name)
            # These fixtures exercise the transform. They never install an asset or approve a map.
            signed = dict(roles, sha1=digest(src), checked="test fixture only")
            data = retone(src,signed,config,tone,roof)
            again = retone(src,signed,config,tone,roof)
            assert hashlib.sha1(data).digest() == hashlib.sha1(again).digest()
            dst = Path(temp) / src.parent.name / ("Test_Stone_" + src.name)
            dst.parent.mkdir(exist_ok=True)
            dst.write_bytes(data)
            cells = set(map(tuple, roles["wall"]+roles["roof"]+roles["stone_copy"]))
            old,new = same_structure(src,dst,cells)
            ramp, wall_target = stone_ramp(config,tone)
            roof_target = colour(config["roofs"][roof]) @ LUMA
            for role,target in [("wall",wall_target),("roof",roof_target)]:
                for cell in roles[role]:
                    previous = (area(old,cell) @ LUMA).ravel()
                    actual = (area(new,cell) @ LUMA).ravel()
                    ordered = actual[np.argsort(previous,kind="stable")]
                    assert np.max(np.maximum.accumulate(ordered)-ordered) <= 1.0
                    assert abs(actual.mean()-target)<3
                    if role=="wall":
                        rgb = area(new,cell).reshape(-1,3)
                        expected = np.stack([np.interp(actual,ramp@LUMA,ramp[:,i]) for i in range(3)],axis=1)
                        assert np.max(np.abs(rgb-expected)) < 1.65
            for cell in roles["stone_copy"]:
                assert np.array_equal(area(new,cell),area(new,roles["wall"][0]))
            style={"finish":"stone","tone":tone}
            if src.parent.name=="farm":
                style["farm"]="stone"
            assert not verify(dst,style,name.startswith("cottage_row/")), dst
            assert name_finish(dst.name)=="stone"
            dst.write_bytes(retone(src,dict(signed,wall=[],roof=[],stone_copy=[]),config,tone,roof))
            same_structure(src,dst,set())
        src=source(cases[0][0])
        expect_failure(lambda: validate_map(src,dict(mapping,checked="")), "owner review")
        expect_failure(lambda: validate_map(src,dict(mapping,checked="fixture",sha1="bad")), "hash changed")
        expect_failure(lambda: source("semi/01_Red_Brick_Classic.glb"), "not an installed stone source")
        expect_failure(lambda: stone_ramp(config,"missing"), "missing wall palette")
    print("Passed: geometry, untouched cells and emissive bytes, luminance, ramp, determinism, format and refusal cases")


if __name__ == "__main__":
    test()
