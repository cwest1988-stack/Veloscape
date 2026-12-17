"""Carry a world's records over to a rebuilt copy of it (2 Dec 2026).

    .venv\\Scripts\\python.exe -I tools\\move_records.py <old world folder> <new world folder>

A rebuild can move route distances a little (junction corners redrawn, roundabouts): segments.json and
climb_bests.json (written by the game, never by the builder) are copied into the new world with every
segment's start / end moved to the same place on the new route - the nearest point of the new route
going the same way as the old one there. Histories, PRs and ghost traces are measured from the segment's
own start, so they stay as they are. Nothing in the old world is changed.
"""
import json
import math
import pathlib
import sys
import zlib

import numpy as np


def read_route(world: pathlib.Path) -> np.ndarray:
    raw = (world / "route.zf32").read_bytes()
    n = int.from_bytes(raw[:4], "little")
    return np.frombuffer(zlib.decompress(raw[4:]), dtype=np.float32)[: n // 4].reshape(-1, 8).astype(np.float64)


def frame(R: np.ndarray, s: float):
    S = R[:, 7]
    i = int(np.clip(np.searchsorted(S, s) - 1, 0, len(R) - 2))
    t = (s - S[i]) / max(S[i + 1] - S[i], 1e-6)
    p = R[i, [0, 2]] + (R[i + 1, [0, 2]] - R[i, [0, 2]]) * t
    a, b = max(i - 3, 0), min(i + 4, len(R) - 1)
    d = R[b, [0, 2]] - R[a, [0, 2]]
    return p, d / (np.linalg.norm(d) + 1e-9)


def move(old_R: np.ndarray, new_R: np.ndarray, s: float, near_s=None) -> float:
    p, d = frame(old_R, s)
    P = new_R[:, [0, 2]]
    D = np.gradient(P, axis=0)
    D /= np.linalg.norm(D, axis=1, keepdims=True) + 1e-9
    dist = np.hypot(*(P - p).T)
    ok = (D @ d) > 0.5
    if near_s is not None:                      # several passes over one road: the one near where it was
        ok &= np.abs(new_R[:, 7] - near_s) < 400.0
    if not ok.any():
        ok = (D @ d) > 0.5
    k = int(np.argmin(np.where(ok, dist, 1e18)))
    # between sample k and its neighbours: project p onto the segment
    best = (dist[k], new_R[k, 7])
    for j in (k - 1, k):
        if 0 <= j < len(P) - 1:
            a, b = P[j], P[j + 1]
            ab = b - a
            t = float(np.clip(np.dot(p - a, ab) / max(np.dot(ab, ab), 1e-9), 0.0, 1.0))
            q = a + ab * t
            dq = float(np.hypot(*(p - q)))
            if dq < best[0]:
                best = (dq, new_R[j, 7] + (new_R[j + 1, 7] - new_R[j, 7]) * t)
    return round(float(best[1]), 1)


def main(old: pathlib.Path, new: pathlib.Path) -> None:
    old_R, new_R = read_route(old), read_route(new)
    for name in ("segments.json", "climb_bests.json"):
        src = old / name
        if not src.exists():
            continue
        data = json.loads(src.read_text(encoding="utf-8"))
        for sg in data.get("segments", []):
            s0, s1 = float(sg["start"]), float(sg["end"])
            n0 = move(old_R, new_R, s0, near_s=s0)
            n1 = move(old_R, new_R, s1, near_s=s1)
            print(f"{new.name}/{name}: {sg.get('name', sg.get('id'))}: {s0:.0f}-{s1:.0f} m -> {n0:.0f}-{n1:.0f} m")
            sg["start"], sg["end"] = n0, n1
        (new / name).write_text(json.dumps(data, separators=(",", ":")), encoding="utf-8")


if __name__ == "__main__":
    main(pathlib.Path(sys.argv[1]).resolve(), pathlib.Path(sys.argv[2]).resolve())
