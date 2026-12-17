"""Add the route's real road class to a world that was built before the builder saved it (2 Dec 2026).

    .venv\\Scripts\\python.exe -I tools\\add_road_ranks.py <world folder> [<world folder> ...]

Owner's rule (2 Dec 2026): junction priority follows the REAL roads (an A-road meeting your lane has
priority over it), not "the route is always the main road". The game needs the route's own class along
its length for that: world.json `road_ranks` [[s_start, rank], ...] (junctions.ROAD_RANK: 7 trunk /
primary = A-road, 6 secondary = B-road, 5 tertiary, 4 unclassified, 3 residential, ...). New builds write
it; this adds it to an old world by matching the route, exactly as built, against the OpenStreetMap roads
(the builder's own apply_highway_attributes, from the local map region file). Nothing else in the world
changes: no geometry, so segment records stay where they are. world.json is backed up beside itself
(world.json.bak_ranks) the first time.
"""
import json
import pathlib
import shutil
import sys
import types
import zlib

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "builder"))

from veloscape_builder import build as bmod                     # noqa: E402
from veloscape_builder import osm_local                         # noqa: E402
from veloscape_builder import roadside as rsmod                 # noqa: E402
from veloscape_builder.gpx import SPACING, Projection           # noqa: E402
from veloscape_builder.osm import apply_highway_attributes, fetch_osm   # noqa: E402


def read_route(world: pathlib.Path) -> np.ndarray:
    raw = (world / "route.zf32").read_bytes()
    n = int.from_bytes(raw[:4], "little")
    return np.frombuffer(zlib.decompress(raw[4:]), dtype=np.float32)[: n // 4].reshape(-1, 8)


def add_ranks(world: pathlib.Path) -> None:
    man_p = world / "world.json"
    man = json.loads(man_p.read_text(encoding="utf-8"))
    R = read_route(world)
    route = types.SimpleNamespace(x=R[:, 0].astype(np.float64), z=R[:, 2].astype(np.float64), n=len(R),
                                  proj=Projection(float(man["origin"]["lat"]), float(man["origin"]["lon"])))
    cells = bmod._corridor_cells(route)
    need = (min(c[0] for c in cells), min(c[1] for c in cells), max(c[2] for c in cells), max(c[3] for c in cells))
    if not osm_local.activate(need, log=print):
        print(f"{world.name}: no local map covers it - not changed")
        return
    osm = fetch_osm(route.proj, need, cells, log=lambda *a: None)
    apply_highway_attributes(route, osm, 3.0, log=print)
    ranks = rsmod.runs(np.rint(route.road_rank).astype(int), SPACING)
    bak = world / "world.json.bak_ranks"
    if not bak.exists():
        shutil.copy2(man_p, bak)
    man["road_ranks"] = ranks
    man_p.write_text(json.dumps(man, separators=(",", ":")), encoding="utf-8")
    print(f"{world.name}: {len(ranks)} road-class runs: " + ", ".join(f"{s:.0f} m {r}" for s, r in ranks[:12])
          + (" ..." if len(ranks) > 12 else ""))


if __name__ == "__main__":
    for a in sys.argv[1:]:
        add_ranks(pathlib.Path(a).resolve())
