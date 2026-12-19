#!/usr/bin/env python3
"""Build a Veloscape world from a GPX file.

    python build_world.py my_ride.gpx
    python build_world.py my_ride.gpx --offline          # fully procedural, no downloads
    python build_world.py my_ride.gpx --name "Sunday Loop" --out ../worlds
"""
import argparse
import os
import sys
import traceback

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from veloscape_builder.build import build_world, low_priority  # noqa: E402
from veloscape_builder.satellite import build_satellite  # noqa: E402


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("gpx", nargs="?", help="GPX file (track or route); optional with --climb")
    ap.add_argument("--out", default=os.path.join(here, "..", "worlds"), help="output folder for worlds")
    ap.add_argument("--name", help="display name (default: name in GPX)")
    ap.add_argument("--offline", action="store_true", help="skip downloads; procedural terrain and land cover")
    ap.add_argument("--dem-zoom", type=int, default=13, help="elevation tile zoom (12-14; 13 ~ 15 m pixels)")
    ap.add_argument("--corridor", type=float, default=400, help="metres either side of the route with detailed terrain")
    ap.add_argument("--margin", type=float, default=1500, help="metres of distant terrain around the route")
    ap.add_argument("--scatter-reach", type=float, default=220,
                    help="metres either side of the route with trees, bushes, walls and buildings")
    ap.add_argument("--road-width", type=float, default=6.0, help="default road width (m) when OSM has no match")
    ap.add_argument("--upland", type=float, default=None,
                    help="altitude (m above sea level) where open roadside turns to moorland (default: the region's "
                    "moor line in Britain, 300 m elsewhere)")
    ap.add_argument("--region", default=None,
                    help="build as this British region everywhere (an id in the region table, e.g. east_anglia; "
                    "default: the VELOSCAPE_REGION environment variable); 'none' builds without the regions")
    ap.add_argument("--no-satellite", action="store_true", help="skip the satellite image for the minimap")
    ap.add_argument("--climb", help="build one of the UK top-100 climbs by id (climbs/uk_top100.json): a "
                    "generated lead-in, then the climb, ending at the summit")
    ap.add_argument("--climbs-file", default=os.path.join(here, "..", "climbs", "uk_top100.json"),
                    help="the climbs list (for --climb)")
    ap.add_argument("--lead-in", type=float, default=15000.0, help="metres of generated lead-in before a climb")
    a = ap.parse_args()
    climb = None
    if a.climb:
        import json
        data = json.load(open(a.climbs_file, encoding="utf-8"))
        hit = [c for c in data.get("climbs", []) if c.get("id") == a.climb]
        if not hit:
            print(f"ERROR no climb '{a.climb}' in {a.climbs_file}", flush=True)
            sys.exit(1)
        climb = dict(hit[0])
        climb["lead_in_m"] = a.lead_in
        if not a.gpx:
            a.gpx = os.path.join(os.path.dirname(os.path.abspath(a.climbs_file)), climb["gpx"])
        if not a.name:
            a.name = climb["name"]
    if not a.gpx:
        ap.error("a GPX file (or --climb) is needed")
    low_priority()      # the game (its import window) and the PC stay responsive while a route builds
    try:
        out = build_world(a.gpx, os.path.abspath(a.out), offline=a.offline, dem_zoom=a.dem_zoom,
                          corridor=a.corridor, margin=a.margin, road_half_width=a.road_width / 2, name=a.name,
                          upland_m=a.upland, scatter_reach=a.scatter_reach, climb=climb, region=a.region)
    except Exception as e:  # noqa: BLE001
        traceback.print_exc()
        print(f"ERROR {e}", flush=True)
        sys.exit(1)
    if not (a.offline or a.no_satellite):
        try:
            build_satellite(out)
        except Exception as e:  # noqa: BLE001  the world is fine without it
            print(f"WARNING: satellite map failed ({e}); the minimap will be plain", flush=True)


if __name__ == "__main__":
    main()
