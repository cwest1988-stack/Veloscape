# Veloscape

A personal indoor cycling trainer that turns any GPX route into a 3D world. The terrain comes
from real elevation data, the land cover from OpenStreetMap, and procedural generation fills in
the detail: forests, patchwork fields, dry stone walls and hedgerows, villages, rocks and
roadside grass.

Built entirely from free tools and data:

| Part | What | Licence |
|---|---|---|
| Game engine | [Godot 4.7](https://godotengine.org) (Vulkan, Forward+) | MIT |
| Terrain | [AWS Terrain Tiles](https://registry.opendata.aws/terrain-tiles/) (SRTM, national LiDAR...) | open data |
| Map data | [OpenStreetMap](https://www.openstreetmap.org) via the Overpass API | ODbL |
| Textures | [ambientCG](https://ambientcg.com) photo-scanned PBR materials | CC0 |
| Models | [Poly Haven](https://polyhaven.com) scanned rocks/plants, plus your own (e.g. Sketchfab) | CC0 / per model |
| Trainer link | [bleak](https://github.com/hbldh/bleak) Bluetooth LE (FTMS, power, heart rate) | MIT |

## Quick start (Windows)

1. Install **Python 3.10+** from <https://www.python.org/downloads/> and tick *Add python.exe to PATH*
   (or run `winget install Python.Python.3.12`).
2. Double-click **`setup.bat`**. It:
   - creates a Python environment and installs the packages
   - downloads Godot 4.7.2 (about 70 MB, no install needed)
   - downloads the free textures and models
   - builds the sample route

   The first run takes a few minutes.
3. Double-click **`Veloscape.bat`**, pick a route and press **START RIDE**.

No trainer? Ride with the keyboard: **Up/Down** sets your power.

## World styles

- **VR reveal** (default): realistic scenery materialises around you in a corridor that
  follows the road, 6 m beyond each road edge, 40 m ahead and 30 m behind. Glowing hexagons mark
  the edge where the world is being generated. Beyond that is a dark void: the terrain is a
  holographic grid with contour lines, and the road ahead is a dark ribbon with glowing edges (no markings).
  Change the reveal distances in the menu (*Reveal ahead*, *Reveal beside road*).
- **Realistic**: the whole landscape out to the horizon.

Press **V** while riding to switch between them.

## Riding your own routes

- In the game: **Import GPX...** (Strava, Komoot, RideWithGPS, Garmin exports all work), or
- drag a `.gpx` file onto **`build_route.bat`**.

Building a 50 km route takes a couple of minutes the first time. Elevation and map downloads
are cached in `%USERPROFILE%\.veloscape\cache`, so rebuilds are quicker.
**Import (offline)** skips all downloads and makes everything procedurally.

How a route becomes a world:
1. **Route:** the GPX is resampled every 2 m and smoothed. If the file has no elevation, the
   road's gradient comes from the terrain.
2. **Terrain:** real elevation, with metre-scale procedural detail added and a road corridor
   cut and filled into the slopes, like a real road.
3. **Land cover:** OpenStreetMap woods, fields, moorland, water and buildings. Gaps are filled
   procedurally.
4. **Scatter:** individual trees, bushes, rocks, field walls or hedges (walls on higher ground),
   farmsteads and villages, all from a fixed seed, so the same GPX always gives the same world.
5. **Road:** width and surface (asphalt, gravel or cobbles) come from the matching OSM road
   where there is one.

## Smart trainers, power meters, heart rate

The game starts `bridge/veloscape_bridge.py` automatically. In the menu, press **Scan for
Bluetooth devices**, select your device and choose **Use as trainer**, **Power meter** or
**Heart rate**. Devices reconnect automatically next time.

- **Free ride:** the trainer's resistance follows the gradient (SIM mode).
  *Trainer difficulty* scales the gradient sent to the trainer; 50% is a common choice.
- **Workouts:** the trainer holds the target power (ERG mode). **Up/Down** changes intensity.
- Any trainer that supports **FTMS** works: Wahoo KICKR (recent firmware), Tacx Neo/Flux,
  Elite, Saris, Zwift Hub, JetBlack, Magene and others. Close other apps (Zwift, the Wahoo
  app...) first, because a trainer accepts only one controller at a time.
- To test without hardware, run `python bridge/veloscape_bridge.py --simulate`.

## Workouts and training data

- Built in: Endurance, Sweet Spot 3x10, VO2 5x3, Over-Unders and a **Ramp Test** (it suggests
  a new FTP at the end).
- Put any Zwift **`.zwo`** file into `workouts/` to ride it (one example is included).
- Every ride is saved as a **TCX** file in `rides/`, with power, cadence, heart rate, speed and
  GPS track, ready to upload to Strava, Garmin Connect, intervals.icu or TrainingPeaks. The
  summary shows NP, IF, TSS, kJ and best 1/5/20-minute power.

## Adding your own 3D models

Drop `.glb` / `.gltf` files into these folders and restart the game:

| Folder | Used for | Scaled to |
|---|---|---|
| `assets/models/tree_broad/` | broadleaf trees | height 1 (the world sizes each tree) |
| `assets/models/tree_conifer/` | conifers | height 1 |
| `assets/models/bush/` | bushes | height 1 |
| `assets/models/rock/` | rocks and boulders | unit footprint |
| `assets/models/ground_cover/` | ferns, nettles, flowers by the road | height 1 |
| `assets/models/wall/`, `hedge/` | wall / hedge sections | stretched to each segment |

- Each file is a variant. Heavy scans are simplified automatically and cached, so later
  starts are fast.
- **Sketchfab:** log in, choose *Download, glTF*, unzip, and copy the folder in. Check the
  licence; anything downloadable is fine for personal use.
- **Scanned walls:** run them through the prep tool first. It keeps the wall, removes the
  scanned ground, and cuts it into sections:
  ```bat
  .venv\Scripts\python tools\prepare_wall_model.py path\to\wall.glb
  ```
  Your *Stone wall* scan (noxfcna, CC BY-NC 4.0) is in `assets/source/`, and `setup.bat`
  prepares it automatically. It's drawn within about 160 m; further away the lighter
  procedural walls take over.
- **Different textures:** edit the `TEXTURES` list at the top of `tools/fetch_assets.py` (any
  ambientCG ID, e.g. `Grass001`), then run it with `--force`.

## Controls

| Key | Action |
|---|---|
| Up / Down (Shift for x5) | keyboard power, or workout intensity |
| C | camera: chase, first person, side, drone |
| V | world style: VR reveal or realistic |
| Mouse wheel | camera distance |
| P | elevation profile: whole route or next 5 km |
| Space | pause |
| Esc | pause, then Esc again to finish and see the summary |
| F | FPS counter |
| F12 | screenshot (saved in `rides/`) |

**Graphics:** the menu has Low / Medium / High / Ultra. High is the default and suits a
mid-range GPU such as an RX 9060. Ultra adds volumetric fog and a longer view distance.

## Project layout

```
builder/    Python: GPX -> world package (terrain tiles, land cover, instance buffers)
bridge/     Python: Bluetooth LE <-> game (UDP on localhost:47800/47801)
game/       Godot project: terrain streaming, road, scenery, rider, physics, HUD, workouts
tools/      fetch_assets.py, prepare_wall_model.py, make_sample_gpx.py
assets/     downloaded textures/models (+ your own)
worlds/     built routes        rides/  your TCX files        workouts/  .zwo files
```

Useful command-line options (after `--`) for the game: `--world=<folder> --autostart
--start-km=5 --power=220 --camera=drone --quality=ultra --time=18.5`.

## Credits

The terrain textures and models are downloaded at setup time; `assets/CREDITS.txt` lists every
item used. Map data © OpenStreetMap contributors. Elevation: AWS Terrain Tiles (Mapzen/Tilezen
sources). The sample route is generated by `tools/make_sample_gpx.py` over real Peak District
terrain; it isn't a real road.
