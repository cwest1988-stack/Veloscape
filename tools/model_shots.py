"""Render models in the model studio (game/scripts/model_studio.gd): four views of each on a grid.

Use it to look at a new asset before deciding how the game should place it: its size in its own
units, which way it faces, where it touches the ground, how many triangles it has.

    python tools/model_shots.py --out DIR <model file or folder> [more ...] [--tile 640] [--timeout 180]

Output in DIR: one <name>.png per model (front, side, top and 3/4 views; grid 0.1 / 0.5 units, dark
line = y 0) and log.txt; the script prints a "MODEL <name>: size ..., tris ..." line per model.
On a timeout it stops only its own Godot process tree (never kill Godot by name).
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GODOT = os.path.join(ROOT, "tools", "godot", "Godot_v4.7.2-stable_win64_console.exe")
BAD = ("SCRIPT ERROR", "SHADER ERROR", "Parse Error", "ERROR:")
IGNORE = ("Could not bind UDP port",)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("models", nargs="+", help="model files (.glb / .gltf / .fbx) or folders holding one")
    ap.add_argument("--out", required=True, help="output folder (created if missing)")
    ap.add_argument("--tile", type=int, default=640)
    ap.add_argument("--timeout", type=float, default=180.0)
    ap.add_argument("--project", default="game_hd2d", help="Godot project folder: game (default) or game_hd2d (the HD-2D fork)")
    ap.add_argument("--back", action="store_true", help="take the 3/4 view from the +Z side")
    a = ap.parse_args()
    out = os.path.abspath(a.out)
    os.makedirs(out, exist_ok=True)
    models = ";".join(os.path.abspath(m) for m in a.models)
    cmd = [GODOT, "--path", os.path.join(ROOT, a.project), "--windowed", "--resolution", "640x360", "--position", "60,60",
           "--", f"--model-shots={out}", f"--models={models}", f"--model-tile={a.tile}"]
    if a.back:
        cmd.append("--model-back")
    log_path = os.path.join(out, "log.txt")
    timed_out = False
    with open(log_path, "w", encoding="utf-8", errors="replace") as log:
        p = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT)
        try:
            p.wait(timeout=a.timeout)
        except subprocess.TimeoutExpired:
            timed_out = True
            subprocess.run(["taskkill", "/F", "/T", "/PID", str(p.pid)], capture_output=True)
    lines = open(log_path, encoding="utf-8", errors="replace").read().splitlines()
    problems = ["\n".join(lines[i:i + 4]) for i, ln in enumerate(lines)
                if any(b in ln for b in BAD) and not any(g in ln for g in IGNORE)]
    if timed_out:
        print(f"TIMED OUT after {a.timeout:.0f}s (process stopped); see {log_path}")
    for pr in problems[:10]:
        print(pr)
        print("--")
    for ln in lines:
        if ln.startswith("MODEL"):
            print(ln)
    done = any("MODEL STUDIO DONE" in ln for ln in lines)
    return 0 if (done and not problems and not timed_out) else 1


if __name__ == "__main__":
    sys.exit(main())
