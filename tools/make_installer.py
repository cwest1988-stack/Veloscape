"""Package Veloscape (game_hd2d) for another Windows PC (owner, 6 Dec 2026: "package as an .exe to install on another pc").

  .venv\\Scripts\\python.exe -I tools\\make_installer.py [--skip-export] [--no-zip] [--no-records]

Writes release/windows/:
  Veloscape/              the game folder: Veloscape.exe (Godot's own SIGNED program, renamed: Smart App Control blocks
                          unsigned exported programs) + Veloscape.pck (scripts, scenes, shaders, fonts), assets/ (no
                          source), builder/, bridge/, workouts/, climbs/, worlds/ (with their records unless --no-records),
                          python/ (a private Python 3.11 with the venv's packages, for building new routes and the
                          Bluetooth bridge), uninstall.ps1, install.ps1 + "Install Veloscape.cmd", README.txt
  Veloscape.zip           that folder zipped (the fallback installer)
  Veloscape-Setup.exe     tools/installer/Setup.cs compiled with the .NET Framework's csc.exe, the zip appended,
                          then 8 bytes = where the zip starts
The game finds its data beside the program (Settings.data_root: the exe's folder holds assets/ and builder/) and uses
python/python.exe (Settings.python_candidates). Settings, saved devices and caches live in the user folder.
"""
import argparse
import os
import shutil
import struct
import subprocess
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "release", "windows")
STAGE = os.path.join(OUT, "Veloscape")
GODOT_DIRS = [
    os.path.join(ROOT, "tools", "godot"),
    os.path.join(os.path.dirname(ROOT), "2026-12-17", "i-r", "work"),
]
INST = os.path.join(ROOT, "tools", "installer")
CSC = r"C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
STORED = (".png", ".jpg", ".jpeg", ".glb", ".zip", ".pck", ".zf32", ".inst", ".gz", ".pyd", ".dll", ".exe")


def find_godot(explicit_dir=None):
    dirs = ([explicit_dir] if explicit_dir else []) + GODOT_DIRS
    for d in dirs:
        if not d or not os.path.isdir(d):
            continue
        gui = os.path.join(d, "Godot_v4.7.2-stable_win64.exe")
        con = os.path.join(d, "Godot_v4.7.2-stable_win64_console.exe")
        if os.path.exists(gui) and os.path.exists(con):
            return gui, con
    sys.exit(f"Could not find Godot_v4.7.2-stable_win64.exe in {dirs}")


def find_venv_site_packages():
    candidates = [
        os.path.join(ROOT, ".venv", "Lib", "site-packages"),
        os.path.join(ROOT, ".worktrees", "worldgen", ".venv", "Lib", "site-packages"),
        os.path.join(sys.prefix, "Lib", "site-packages"),
    ]
    for p in candidates:
        if os.path.isdir(p):
            return p
    sys.exit(f"Could not find venv site-packages in {candidates}")


def copytree(src, dst, skip_dirs=(), skip_files=()):
    def ign(d, names):
        return [n for n in names if n in skip_dirs or n == "__pycache__" or n in skip_files
                or (os.path.isdir(os.path.join(d, n)) and os.path.join(d, n) in skip_dirs)]
    shutil.copytree(src, dst, ignore=ign, dirs_exist_ok=True)


def export_pack(godot_con):
    pck = os.path.join(STAGE, "Veloscape.pck")
    cmd = [godot_con, "--headless", "--path", os.path.join(ROOT, "game_hd2d"), "--export-pack", "Windows Desktop", pck]
    print("Exporting the game pack ...")
    r = subprocess.run(cmd, capture_output=True, text=True, errors="replace")
    if not os.path.exists(pck):
        print(r.stdout[-3000:], r.stderr[-3000:])
        sys.exit("export failed")
    print(f"  Veloscape.pck {os.path.getsize(pck) / 1e6:.1f} MB")


def python_bundle():
    dst = os.path.join(STAGE, "python")
    py_home = sys.base_prefix
    sp_src = find_venv_site_packages()
    ver_tag = f"python{sys.version_info.major}{sys.version_info.minor}"
    print(f"Copying private Python ({py_home}) + packages ({sp_src}) ...")
    copytree(py_home, dst, skip_dirs={"tcl", "Tools", "Doc", "Scripts", "include", "libs", "test", "idlelib",
                                      "tkinter", "turtledemo", "ensurepip", "site-packages"})
    copytree(sp_src, os.path.join(dst, "Lib", "site-packages"),
             skip_dirs={"pip", "_distutils_hack"}, skip_files={"distutils-precedence.pth"})
    with open(os.path.join(dst, f"{ver_tag}._pth"), "w") as f:     # only its own folders, never the PC's Python
        f.write("DLLs\nLib\nLib\\site-packages\n.\nimport site\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--skip-export", action="store_true")
    ap.add_argument("--no-zip", action="store_true")
    ap.add_argument("--no-records", action="store_true")
    ap.add_argument("--godot-dir", default=None)
    a = ap.parse_args()
    godot_gui, godot_con = find_godot(a.godot_dir)
    if os.path.isdir(STAGE):
        pck = os.path.join(STAGE, "Veloscape.pck")
        keep = a.skip_export and os.path.exists(pck)
        if keep:
            shutil.move(pck, os.path.join(OUT, "_keep.pck"))
        shutil.rmtree(STAGE)
        os.makedirs(STAGE)
        if keep:
            shutil.move(os.path.join(OUT, "_keep.pck"), pck)
    os.makedirs(STAGE, exist_ok=True)
    if not a.skip_export:
        export_pack(godot_con)
    shutil.copy2(godot_gui, os.path.join(STAGE, "Veloscape.exe"))
    print("Copying the game data ...")
    copytree(os.path.join(ROOT, "assets"), os.path.join(STAGE, "assets"), skip_dirs={os.path.join(ROOT, "assets", "source")})
    for d in ("builder", "bridge", "workouts", "climbs", "journeys"):
        src_d = os.path.join(ROOT, d)
        if os.path.isdir(src_d):
            copytree(src_d, os.path.join(STAGE, d))
    copytree(os.path.join(ROOT, "worlds"), os.path.join(STAGE, "worlds"),
             skip_files={"segments.json", "climb_bests.json"} if a.no_records else ())
    python_bundle()
    for f in ("install.ps1", "uninstall.ps1", "Install Veloscape.cmd", "README.txt"):
        shutil.copy2(os.path.join(INST, f), os.path.join(STAGE, f))
    n = sum(len(fs) for _, _, fs in os.walk(STAGE))
    size = sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(STAGE) for f in fs)
    print(f"Game folder: {n} files, {size / 1e9:.2f} GB")
    if a.no_zip:
        return
    zpath = os.path.join(OUT, "Veloscape.zip")
    payload = os.path.join(OUT, "_payload.zip")        # for Setup.exe: paths inside Veloscape/, no zip installer files
    print("Zipping ...")
    with zipfile.ZipFile(zpath, "w", zipfile.ZIP_DEFLATED, compresslevel=6, allowZip64=True) as z,             zipfile.ZipFile(payload, "w", zipfile.ZIP_DEFLATED, compresslevel=6, allowZip64=True) as zp:
        for d, _, fs in os.walk(STAGE):
            for f in fs:
                p = os.path.join(d, f)
                kind = zipfile.ZIP_STORED if f.lower().endswith(STORED) else zipfile.ZIP_DEFLATED
                z.write(p, os.path.relpath(p, OUT).replace("\\", "/"), kind)
                if f not in ("install.ps1", "Install Veloscape.cmd"):
                    zp.write(p, os.path.relpath(p, STAGE).replace("\\", "/"), kind)
    print(f"  Veloscape.zip {os.path.getsize(zpath) / 1e9:.2f} GB")
    stub = os.path.join(OUT, "_stub.exe")
    r = subprocess.run([CSC, "/nologo", "/target:exe", "/optimize+", f"/out:{stub}", "/r:System.IO.Compression.dll",
                        os.path.join(INST, "Setup.cs")], capture_output=True, text=True, errors="replace")
    if r.returncode != 0:
        print(r.stdout, r.stderr)
        sys.exit("setup compile failed")
    setup = os.path.join(OUT, "Veloscape-Setup.exe")
    with open(setup, "wb") as o:
        with open(stub, "rb") as s:
            shutil.copyfileobj(s, o)
        start = o.tell()
        with open(payload, "rb") as p:
            shutil.copyfileobj(p, o, 16 << 20)
        o.write(struct.pack("<q", start))
    os.remove(stub)
    os.remove(payload)
    print(f"  Veloscape-Setup.exe {os.path.getsize(setup) / 1e9:.2f} GB")


if __name__ == "__main__":
    main()
