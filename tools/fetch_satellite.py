#!/usr/bin/env python3
"""Add (or refresh) the minimap satellite image for worlds that are already built.

    python tools/fetch_satellite.py                     # every world in worlds/
    python tools/fetch_satellite.py sample-peak-loop    # one world (folder name or path)
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "builder"))

from veloscape_builder.satellite import build_satellite  # noqa: E402


def main():
    worlds = os.path.join(ROOT, "worlds")
    names = sys.argv[1:] or sorted(d for d in os.listdir(worlds) if os.path.exists(os.path.join(worlds, d, "world.json")))
    for name in names:
        path = name if os.path.isdir(name) else os.path.join(worlds, name)
        print(f"{os.path.basename(os.path.normpath(path))}:")
        build_satellite(path)


if __name__ == "__main__":
    main()
