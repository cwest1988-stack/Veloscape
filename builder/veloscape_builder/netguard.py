"""Download guard (9 Dec 2026, Coast to Coast journey). With VELOSCAPE_NO_DOWNLOAD=1 the builder only uses what
is already cached on this PC: every network request (elevation tiles, map regions and their index, the map
servers, satellite tiles) calls check() first and gets DownloadBlocked instead. For test builds, and for
journeys built before the owner has agreed to new downloads. VELOSCAPE_DOWNLOAD_ONLY lets through only the kinds
named (by the start of check()'s description: "elevation tile", "map file", "map servers", "satellite")."""
from __future__ import annotations

import os


class DownloadBlocked(RuntimeError):
    pass


def check(what: str) -> None:
    if os.environ.get("VELOSCAPE_NO_DOWNLOAD"):
        raise DownloadBlocked(f"download blocked (VELOSCAPE_NO_DOWNLOAD=1): {what}")
    # VELOSCAPE_DOWNLOAD_ONLY="elevation tile[,...]" (9 Dec 2026): only downloads whose description starts with one of
    # these may go ahead - e.g. a journey allowed its terrain tiles but no new map files (the Coast to Coast's first
    # try began fetching the whole map of England, 1.3 GB, because of a gap in osm_local.regions_for).
    only = os.environ.get("VELOSCAPE_DOWNLOAD_ONLY", "").strip()
    if only and not any(what.startswith(k.strip()) for k in only.split(",") if k.strip()):
        raise DownloadBlocked(f"download blocked (VELOSCAPE_DOWNLOAD_ONLY={only}): {what}")
