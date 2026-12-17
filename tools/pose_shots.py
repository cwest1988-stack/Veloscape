"""Render the rider pose studio (game/scripts/pose_studio.gd) and report what happened.

The pose studio draws the rider on the bike in every riding position from fixed cameras (one
contact sheet per pose) and writes joint-angle metrics. It is the test bench for the rider rig.

    python tools/pose_shots.py --out DIR [--bike all|giant_tcr,supersix_aero,steel,classic]
        [--rider meshy|classic] [--poses hoods,stand,wait,...] [--views side_r,side_l,front,rear,top,persp]
        [--tile 640] [--markers] [--zoom 2.5 --center 0,0.95,-0.5] [--timeout 240]

Output in DIR: <bike>__<pose>.png (tiles in the order of --views, three per row),
<bike>__metrics.json (joint angles and contact errors per pose) and log.txt (Godot's output).
Poses match by prefix ("stand" = stand_000/090/180/270). See pose_studio.gd for the pose list.

The script starts its own Godot window and, on a timeout, stops only that process tree. Never kill
Godot processes by name: other runs may be going on at the same time. Exit code 0 = finished without
script errors.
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
    ap.add_argument("--out", required=True, help="output folder (created if missing)")
    ap.add_argument("--bike", default=None, help="bike model(s), comma separated, or 'all' (default: the saved setting)")
    ap.add_argument("--rider", default=None, help="anim, mh, meshy, meshy_slim or classic (default: the saved setting)")
    ap.add_argument("--poses", default=None, help="pose names or prefixes, comma separated (default: all)")
    ap.add_argument("--views", default=None, help="views, comma separated (default: all six)")
    ap.add_argument("--tile", type=int, default=640, help="pixels per view tile")
    ap.add_argument("--markers", action="store_true", help="draw joint dots, the stick figure and contact rings")
    ap.add_argument("--zoom", type=float, default=None, help="zoom factor for close-ups (1 = whole bike)")
    ap.add_argument("--center", default=None, help="x,y,z the views are centred on (default 0,1.0,-0.09)")
    ap.add_argument("--timeout", type=float, default=240.0, help="seconds before the run is stopped")
    ap.add_argument("--jersey", default=None, help="jersey colour for this run (red, blue, ... ; not saved)")
    ap.add_argument("--helmet", default=None, help="helmet colour for this run (auto or a colour; not saved)")
    ap.add_argument("--shorts", default=None, help="bib shorts colour for this run (black = the rider's own; not saved)")
    ap.add_argument("--shoes", default=None, help="shoe colour for this run (white = the rider's own; not saved)")
    ap.add_argument("--skin", default=None, help="skin tone for this run (auto, pale ... dark; not saved)")
    ap.add_argument("--frame", default=None, help="frame colour for this run (auto or a colour; not saved)")
    ap.add_argument("--height", default=None, help="rider height in cm for this run (not saved)")
    ap.add_argument("--wheels", default=None, help="standard or deep (the 50 mm pair of the size-54 bikes) for this run (not saved)")
    ap.add_argument("--ik", action="store_true", help="a rider with clips: show the solved pose where a clip would play")
    ap.add_argument("--ghost", action="store_true", help="draw the rider as a segment ghost (translucent)")
    ap.add_argument("--dump", action="store_true", help="also write <bike>__<pose>.skin (the posed body as numbers, for tools/kit_clip_check.py)")
    ap.add_argument("--dump-only", action="store_true", help="--dump without the pictures")
    ap.add_argument("--project", default="game_hd2d", help="Godot project folder: game (default) or game_hd2d (the HD-2D fork)")
    ap.add_argument("--bench", action="store_true", help="print what posing one frame costs (POSE BENCH lines in log.txt)")
    a = ap.parse_args()

    out = os.path.abspath(a.out)
    os.makedirs(out, exist_ok=True)
    cmd = [GODOT, "--path", os.path.join(ROOT, a.project), "--windowed", "--resolution", "640x360", "--position", "40,40",
           "--", f"--pose-shots={out}", f"--pose-tile={a.tile}"]
    for flag, val in (("bike", a.bike), ("rider", a.rider), ("pose-list", a.poses), ("pose-views", a.views),
                      ("pose-zoom", a.zoom), ("pose-center", a.center), ("pose-jersey", a.jersey),
                      ("pose-helmet", a.helmet), ("pose-shorts", a.shorts), ("pose-shoes", a.shoes),
                      ("pose-skin", a.skin), ("pose-frame", a.frame), ("pose-height", a.height),
                      ("pose-wheels", a.wheels)):
        if val is not None:
            cmd.append(f"--{flag}={val}")
    if a.markers:
        cmd.append("--pose-markers")
    if a.ik:
        cmd.append("--pose-ik")
    if a.ghost:
        cmd.append("--pose-ghost")
    if a.bench:
        cmd.append("--pose-bench")
    if a.dump or a.dump_only:
        cmd.append("--pose-dump")
    if a.dump_only:
        cmd.append("--pose-dump-only")
    log_path = os.path.join(out, "log.txt")
    timed_out = False
    with open(log_path, "w", encoding="utf-8", errors="replace") as log:
        p = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT)
        try:
            p.wait(timeout=a.timeout)
        except subprocess.TimeoutExpired:
            timed_out = True
            subprocess.run(["taskkill", "/F", "/T", "/PID", str(p.pid)], capture_output=True)
    text = open(log_path, encoding="utf-8", errors="replace").read()
    lines = text.splitlines()
    problems = []
    for i, ln in enumerate(lines):
        if any(b in ln for b in BAD) and not any(g in ln for g in IGNORE):
            problems.append("\n".join(lines[i:i + 4]))
    done = [ln for ln in lines if "POSE STUDIO DONE" in ln]
    if timed_out:
        print(f"TIMED OUT after {a.timeout:.0f}s (process stopped). A script error can leave the window stuck: see {log_path}")
    for pr in problems[:12]:
        print(pr)
        print("--")
    if done:
        print(done[-1])
    pngs = sorted(f for f in os.listdir(out) if f.endswith(".png"))
    print(f"{len(pngs)} sheets in {out}")
    return 0 if (done and not problems and not timed_out) else 1


if __name__ == "__main__":
    sys.exit(main())
