# Veloscape

A personal indoor cycling trainer that turns any GPX route into a 3D world. The terrain comes
from real elevation data, the land cover and roads from OpenStreetMap, and procedural generation
fills in the detail: forests, patchwork fields, dry stone walls and hedgerows, villages, street
furniture, livestock and roadside grass.

The game draws that world in an HD-2D style: 3D scenery wearing pixel-art textures, with a
pixel-art rider and bike.

Built on free tools and open data:

| Part | What | Licence |
|---|---|---|
| Game engine | [Godot 4.7](https://godotengine.org) (Vulkan, Forward+) | MIT |
| Terrain | [AWS Terrain Tiles](https://registry.opendata.aws/terrain-tiles/) (SRTM, national LiDAR...) | open data |
| Map data | [OpenStreetMap](https://www.openstreetmap.org) via the Overpass API | ODbL |
| Textures | [ambientCG](https://ambientcg.com) photo-scanned PBR materials | CC0 |
| Models | [Poly Haven](https://polyhaven.com) scanned rocks and plants, plus the project's own riders, bikes, houses and props | CC0 / per model |
| Trainer link | [bleak](https://github.com/hbldh/bleak) Bluetooth LE (FTMS, power, heart rate) | MIT |

## Quick start (Windows)

1. Install **Python 3.10+** from <https://www.python.org/downloads/> and tick *Add python.exe to PATH*
   (or run `winget install Python.Python.3.12`).
2. Double-click **`setup.bat`**. It:
   - creates a Python environment in `.venv` and installs the packages
   - downloads Godot 4.7.2 into `tools/godot` (about 70 MB, no install needed)
   - downloads the free textures and models
   - builds the sample route, if it isn't already in `worlds/`
   - imports the game project (`game_hd2d`)

   The first run takes a few minutes.
3. Double-click **`Veloscape.bat`**. On the town map choose **GO RIDE**, pick a route and press
   **START RIDE**.

No trainer? The rider only moves when power comes in, so in the ride press **Trainer** and drag
**Power**, or use **Up/Down** on the keyboard.

## The town map

The game opens on a town map. Each building is a part of the game:

| Place | What it's for |
|---|---|
| **Go Ride** | Choose a route, import a GPX file, set up the ride, edit segments |
| **Journeys** | Long one-way routes such as the Coast to Coast. Stop anywhere and pick up where you left off |
| **Go Climb** | The UK's top 100 road climbs. Each is built with a warm-up lead-in and ends at the summit; reaching it earns a badge |
| **Velodrome** | Structured workouts and free laps on a track: Lee Valley VeloPark (250 m indoor) or a 500 m outdoor track |
| **Garage** | Your rider, kit colours and bike, and the way to the bike and gear shops |
| **Coffee Shop** | Career stats, ride history, personal records and challenges |

Riding earns **Ride Coins**, which the shops take for bikes, kit and wheels. **Devices** and
**Settings** are on the same screen.

## Riding your own routes

- In the game: **Go Ride**, then **IMPORT GPX...** (Strava, Komoot, RideWithGPS, Garmin exports
  all work), or
- drag a `.gpx` file onto **`build_route.bat`**.

Building a 50 km route takes a couple of minutes the first time. Elevation and map downloads
are cached in `%USERPROFILE%\.veloscape\cache`, so rebuilds are quicker.
**IMPORT OFFLINE...** skips all downloads and makes everything procedurally.

How a route becomes a world:
1. **Route:** the GPX is resampled every 2 m and smoothed. If the file has no elevation, the
   road's gradient comes from the terrain.
2. **Terrain:** real elevation, with metre-scale procedural detail added and a road corridor
   cut and filled into the slopes, like a real road.
3. **Land cover:** OpenStreetMap woods, fields, moorland, water and buildings. Gaps are filled
   procedurally. Open land above about 300 m becomes heather moorland.
4. **Scatter:** individual trees, bushes, rocks, field walls and hedges, farmsteads, villages and
   street furniture, all from a fixed seed, so the same GPX always gives the same world.
5. **Road:** width and surface (asphalt, gravel or cobbles) come from the matching OSM road
   where there is one, along with junctions, roundabouts and crossings.

Other things the builder makes:

- **A climb:** **Go Climb** builds one for you (**BUILD & RIDE**). From the command line:
  ```bat
  .venv\Scripts\python builder\build_world.py --climb <id>
  ```
  The ids are in `climbs/uk_top100.json`.
- **A journey:** a long route built as a chain of overlapping sections that load as you ride:
  ```bat
  .venv\Scripts\python builder\build_journey.py journeys\c2c.gpx --name "Coast to Coast" --slug c2c
  ```
  It downloads nothing unless you add `--allow-downloads`; without it the elevation tiles and map
  regions must already be in the cache.

## Smart trainers, power meters, heart rate

The game starts `bridge/veloscape_bridge.py` automatically. On the **Devices** page press **SCAN
FOR BLUETOOTH DEVICES**, select a device and choose **Use as trainer**, **Use as power meter**,
**Use as heart rate** or **Use as controller**. Devices reconnect automatically next time.

- **Free ride:** the trainer's resistance follows the gradient (SIM mode).
  *Trainer difficulty* scales the gradient sent to the trainer; 50% is a common choice.
  *Feel gentle hills* helps on trainers with a lot of drag of their own, such as rollers.
- **Workouts:** the trainer holds the target power (ERG mode). **Up/Down** changes intensity.
- Any trainer that supports **FTMS** works: Wahoo KICKR (recent firmware), Tacx Neo/Flux,
  Elite, Saris, Zwift Hub, JetBlack, Magene and others. Close other apps (Zwift, the Wahoo
  app...) first, because a trainer accepts only one controller at a time.
- **Zwift Click, Play and Ride** controllers work as game buttons. A Click v2 or Play is two
  devices, so add both. Protocol notes are in `docs/zwift_controllers.md`.
- An **Xbox-style game controller** works in the menus and in the ride.
- To test without hardware, run `python bridge/veloscape_bridge.py --simulate`.

## Workouts and training data

- Workouts are ridden in the velodrome. Built in: Endurance 45, Sweet Spot 3x10, VO2 Max 5x3,
  Over-Unders 3x9 and a **Ramp Test** (it suggests a new FTP at the end).
- Put any Zwift **`.zwo`** file into `workouts/` to ride it (one example is included).
- Every ride is saved as a **TCX** file in `rides/`, with power, cadence, heart rate, speed and
  GPS track, ready to upload to Strava, Garmin Connect, intervals.icu or TrainingPeaks. The
  summary shows NP, IF, TSS, kJ and best 1/5/20-minute power.
- Add an **Intervals.icu** API key in Settings to upload each ride when it ends.

## Settings

- **Quality:** Low / Medium / High / Ultra. High is the default; Ultra draws further, with
  longer shadows. It applies the next time a route loads.
- **Season** (follows today's date by default), **weather** (clear, cloudy, drizzle, valley
  mist, or a different one each ride) and **time of day** (21:00 onwards is night).
- **Upscaling** (FSR 2), **global illumination** and **film grain**.
- **Low power mode:** for small PCs without a graphics card. Always a clear summer afternoon,
  with a shorter view and lighter effects. It applies the next time the game starts.
- **Units:** metric or imperial.

## Adding your own 3D models

Drop `.glb`, `.gltf` or `.fbx` files into these folders and restart the game:

| Folder | Used for | Scaled to |
|---|---|---|
| `assets/models/tree_broad/` | broadleaf trees | height 1 (the world sizes each tree) |
| `assets/models/tree_conifer/` | conifers | height 1 |
| `assets/models/bush/` | bushes | height 1 |
| `assets/models/rock/` | rocks and boulders | unit footprint |
| `assets/models/ground_cover/` | ferns, nettles, flowers by the road | height 1 |
| `assets/models/hedge/` | hedge sections | stretched to each segment |

- Each file is a variant. Heavy scans are simplified automatically and cached, so later
  starts are fast.
- **Sketchfab:** log in, choose *Download, glTF*, unzip, and copy the folder in. Check the
  licence; anything downloadable is fine for personal use.
- **Different textures:** edit the `TEXTURES` list at the top of `tools/fetch_assets.py` (any
  ambientCG ID, e.g. `Grass001`), then run it with `--force`.

The riders and bikes are the ten Garage models in `assets/models/garage_v14/`. Each is a
complete animated rider and bike, so keep all ten.

## Controls

| Key | Action |
|---|---|
| Up / Down (Shift for x5) | keyboard power, ERG target, workout intensity, or a little more or less resistance |
| C | camera: chase or side |
| Mouse wheel | camera distance |
| P | elevation profile: whole route or next 5 km |
| M | minimap zoom |
| T | trainer panel |
| S | in-ride settings |
| Q / Tab, or [ / ] | previous / next cycle computer screen |
| 1 to 8 | jump to a cycle computer screen |
| E | edit the cycle computer layout |
| N | step through the seasons |
| L | night on or off |
| Space | pause |
| Esc | close a panel, then pause, then Esc again to finish and see the summary |
| D (while paused) | Devices page |
| F | FPS counter |
| F12 | screenshot (saved in `rides/`) |

## Project layout

```
game_hd2d/   Godot project: terrain, road, scenery, rider, physics, HUD, menus, workouts
builder/     Python: GPX -> world package (build_world.py), long journeys (build_journey.py)
bridge/      Python: Bluetooth LE <-> game (UDP on localhost:47800/47801)
tools/       asset fetchers and makers, Blender scripts, installer, web build
assets/      textures and models (downloaded, plus the project's own)
worlds/      built routes               worlds_src/  the GPX files behind them
climbs/      the UK top 100 list and GPX files
journeys/    GPX files for journeys     workouts/    .zwo files
rides/       your TCX files (not in source control)
docs/        roadside and roundabout rules, Zwift controller notes
```

`game_hd2d` reads `assets/` and `worlds/` from the folder above it, so keep it inside this
checkout.

To start a ride straight from the command line, put the game's own options after `--`:

```bat
tools\godot\Godot_v4.7.2-stable_win64.exe --path game_hd2d -- --world=sogocycle-route --autostart --start-km=5 --power=220
```

Useful options: `--world=<folder> --autostart --start-km=5 --power=220 --workout=<name>
--camera=first|side|drone --quality=ultra --time=18.5 --weather=clear --season=spring
--menu-page=garage --kit=rider_model:pixel_f,bike_model:wilier`.

## Credits

`assets/CREDITS.txt` lists every downloaded texture and model. Map data © OpenStreetMap
contributors. Elevation: AWS Terrain Tiles (Mapzen/Tilezen sources). The sample route is
generated by `tools/make_sample_gpx.py` over real Peak District terrain; it isn't a real road.
The Coast to Coast route follows National Cycle Route 7 as mapped in OpenStreetMap.
