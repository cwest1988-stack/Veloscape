# British regions: how the world picks its stone, boundaries and land by place and height

Backlog item V-011. Branch `worldgen/british-regions`. Design v2 (after an adversarial review of v1
against the code, 18 Dec 2026).

## What changes for the rider (owner summary)

Until now the builder knew one thing about where a route is: whether its average height is above 150 m
("stone") or not ("brick"). The game dealt house finishes by a 420 m hash, every field wall in every
world was the same grey limestone, the moor line was 300 m from Cornwall to Caithness, and the fields
beside the road were a hash too (wheat, rape, sunflowers or ploughed soil on four parcels in five, at
any height).

Now every point of a British world knows which of about 40 building regions it is in (Cotswolds, White
Peak, Dark Peak, Yorkshire Dales, North Pennines, Durham coalfield, Eden valley, Lake District, Cornwall,
East Anglia, the Weald ...), and the region decides:

1. **The stone.** Each village has one stone, used by its stone houses and by the field walls, gate
   pillars, bridges and cattle-grid walls around it: grey limestone, honey oolite, dark gritstone, buff
   sandstone, Lakeland slate-stone, granite, red sandstone or dark whinstone. Regions without building
   stone (chalk, East Anglia, London, the Weald, the clay vales, the Cheshire plain) get no drystone walls.
2. **One look per village.** Each village or town has one main finish (its stone, or brick, or render)
   and one second finish, from its region's mix. The second finish comes in groups (a side street, the
   edge of a town), not as odd single houses; the village centre is always the main finish. Where no
   house model exists in the village's stone, a near stone stands in (gritstone for buff sandstone, S6),
   else the house takes the second finish: never a stone from another part of the country.
   A village keeps its look whichever road you take through it (as long as the map's buildings are the
   same), because the look comes from the place, not from the route. Two limits: a road that only clips a
   town over a short stretch can read a badly mapped town as a village (the built-up length still counts,
   see S2 item 4), and a world without the map's buildings (a retrofit, or no map) takes its villages'
   identity from where its own road runs through them. On a journey, a village that two sections both see
   gets one look in both (S2 item 7).
3. **Boundaries by height.** Below the region's hedge line the lanes are hedged; above its wall line
   they are walled in the local stone (with the odd open field kept); above the moor line the road is
   open moor or walled intake. The lines differ by region and blend over a few km at region edges.
4. **Land by height.** Crops only below the region's arable limit and only where the region grows them
   (none in the Pennine dales or the Lakes), pasture above, heather or moor grass above the moor line
   (heather in the dry east, grass in the wet west), no trees above the tree limit, conifer blocks on the
   upland fringe. The roadside fields follow the builder's choice: sheep and cattle fields are grass, and
   British worlds have no sunflower fields.
5. **Farms and churches** lean to the region (stone barns in the dales, black timber barns in the Weald
   and East Anglia, flint churches on the chalk, Cotswold spires in the Cotswolds) while keeping variety.

What does not change: road layout, where villages are (still from the map), house placement and sizes,
the pixel style of walls and hedges, gates, collapsed sections, open frontages, livestock by the road,
seasons, snow. Non-British worlds and worlds built before this behave exactly as before.
`tools/add_regions.py` can add the region data to an existing world (houses, walls, farms and
roadside fields then follow the rules; boundary types and land cover need a rebuild).

Visible changes the owner should check (S10 reports them): the moor line moves (North Pennines 300 ->
400 m), so moor bothies and heather verges start higher, and walled pasture with sheep runs higher.

Missing models (regional re-tones of the voxel houses, a stone farmyard without a brick shed, a stone
pub, field barns, chapels, stone stiles ...) are briefed for ChatGPT / Codex in
`docs/briefs/regional_models.md`.

Testing aid: `VELOSCAPE_REGION=<id>` (or `--region <id>` on build_world.py / build_journey.py) builds any
route as if it were in that region.

---

## Specification

Coordinates: "route coordinates" are the frame of route.zf32 (a journey section's own frame; the
builder's `route.x/z`). Instance positions in .inst files are tile-local; add the tile offset. All new
builder randomness is seeded and must not depend on hash randomisation, dict/set order or numpy's
global RNG. Two builds of one input must stay byte-identical apart from world.json "created".

### S1. Region table: `builder/veloscape_builder/data/regions_gb.json`

```jsonc
{
  "version": 1,
  "stones": {"lime": "...", "cots": "...", "grit": "...", "sand": "...", "slate": "...",
             "granite": "...", "redsand": "...", "whin": "..."},
  "land": [                          // "is this British": one ring per island group, lat/lon,
    {"id": "great_britain", "ring": [[lat, lon], ...]},   // coarse (60-150 points), buffered ~10 km
    {"id": "northern_ireland", "ring": [...]}, {"id": "isle_of_man", "ring": [...]}, ...
  ],
  "regions": [ REGION, ... ],
  "national": [ NATIONAL, ... ]
}
```

REGION fields (all required; numbers in metres unless said):

| field | type | meaning |
|---|---|---|
| id, name | str | id snake_case, unique |
| polygons | [[[lat, lon], ...], ...] | rings, decimal degrees, west negative |
| stones | {stone: w} | stone families of the region; one is drawn per settlement (usually one key) |
| walls | 0..1 | how much drystone walling the region has (0 = none at all: no instance type "wall") |
| lowland | "hedge" / "wall" / "bank" / "ditch" | boundary family below hedge_top |
| ditch_below | m or null | below this, ditches: open or wire, never hedge or wall (null = none) |
| hedge_top, wall_from | m | t = smoothstep(hedge_top, wall_from, alt); equal values = a step |
| moor_line | m | open moor begins; lower end of the real enclosure-limit range |
| moor_walls | 0..1 | share of moor runs that are walled intake (0 if walls == 0) |
| open | 0..1 | weight of open frontages on lowland farmland (default 0.25) |
| tree_limit | m | no trees above; >= moor_line - 50 |
| arable_max | m | no crops above |
| stock | {sheep, cattle, arable} | the field behind the boundary below arable_max (arable ~0 in the Pennine dales, Lakes, Wales uplands); above it sheep and cattle only, leaning to sheep towards the moor line (S3 Pasture) |
| arable_mix | {wheat, rape, ploughed} | roadside crop parcels (game hd_grass) where a field is arable |
| conifer | 0..1 | conifer share of unmapped wood between 200 and 550 m |
| woodland | 0.5..1.5 | multiplier on unmapped woodland and the WOOD roadside setting |
| crags | 0..1 | multiplier on roadside crags |
| moor_cover | 0..1 | heather share of moor (dry east high, wet west low = grass moor) |
| village, town | {red, light, yellow, stone} | finish weights; "town" carries the railway-age shift to brick |
| kit_wall | {"0".."9": w} | legacy kit wall finishes (only drawn with --no-voxel-houses) |
| kit_roof | {"0".."4": w} | legacy kit roofs |
| farm | {stone, timber, dutch, modern, brick} | farmyard tags; every plausible tag non-zero (variety) |
| church | {dark, honey, flint, brick} | church tags (only tags that have a model count) |
| pub | {stone, render, brick} | legacy pub finishes |
| notes | str | sources and caveats, plain words |

Region precedence: the smallest polygon (by area) containing the point wins; ties by table order.
NATIONAL: `{"id": "national_<n>", "lat_min", "lat_max", "lon_min", "lon_max", ...REGION fields}` for points
inside a land ring that miss every polygon. A route is British when its centre is inside a land ring;
otherwise no regions at all (Ireland, France, the Alps keep today's code paths).

Required regions (the owner's routes decide the detail; values from the research files, with the
landscape file for heights and the vernacular file for materials): cornwall, dartmoor (granite),
devon_exmoor (to Countisbury), somerset_lias_ham, somerset_levels (ditch), purbeck_portland,
chalk_downland, cotswolds, weald_kent_sussex, london_thames_basin, east_anglia, limestone_ironstone_belt,
eastern_brick_lowlands, west_midlands_marches, lancashire_cheshire_plain, north_staffs_edge (Mow Cop
gritstone), pennine_gritstone (Dark Peak and South Pennines), white_peak, bowland, yorkshire_dales,
north_pennines, teesdale (sand plus whitewashed estate farms), durham_coalfield (east of about -1.85,
under 250 m, Consett to Bishop Auckland and Tyne and Wear: red .60 stone .25 light .15, walls .15,
hedges), durham_magnesian_coast (Seaham to Hartlepool: red, pale limestone, light), northumberland,
north_york_moors, eden_valley (redsand: Penrith, Appleby, Langwathby, Melmerby), west_cumbria
(Whitehaven, Workington, Cleator Moor: light .45, red sandstone, red), kendal_limestone, lake_district,
scottish_borders_galloway, central_belt_fife_angus, north_east_scotland, highlands_islands,
north_wales_slate, clwyd_wrexham (Vale of Clwyd, Clwydian Range, Wrexham, Horseshoe Pass), mid_west_wales,
south_wales_valleys, pembrokeshire, northern_ireland, isle_of_man.

### S2. `builder/veloscape_builder/regions.py`

```python
STONES = ("lime", "cots", "grit", "sand", "slate", "granite", "redsand", "whin")
FIN_RED, FIN_LIGHT, FIN_YELLOW, FIN_STONE = 0, 1, 2, 3      # = game voxel_houses.gd FIN_*
LOWLAND = {"hedge": 0, "wall": 1, "bank": 2, "ditch": 3}
CELL = 256.0                                                 # m; TILE / 2: one lattice for all journey sections

def load(path=None) -> RegionTable      # cached; data/regions_gb.json, else data/regions_gb.sample.json
class RegionTable:
    regions: list[dict]                 # REGION + NATIONAL records; index = region index
    def index(self, region_id) -> int
    def in_britain(self, lat, lon) -> np.ndarray[bool]       # land rings
    def lookup(self, lat, lon) -> np.ndarray[int16]           # -1 = not British
    def vector(self, field) -> np.ndarray[float64]            # per region; enums encoded (LOWLAND),
        # dicts flattened: "stock_sheep", "stock_cattle", "stock_arable", "village_stone" ...;
        # ditch_below None -> -inf
class RegionGrid:                        # one per world; picklable; read-only after set_settlements
    def __init__(self, table, proj, x0, z0, nx, nz, override_id=None)   # x0/z0 = WorldGrid origin
    region: np.ndarray                   # (nz, nx) int16 per cell (centre lookup), -1 = none
    def region_at(self, x, z) -> np.ndarray[int16]                     # nearest cell
    def rule(self, field, x, z) -> np.ndarray[float32]
        # continuous fields (hedge_top, wall_from, moor_line, tree_limit, arable_max, walls, moor_cover,
        # conifer, woodland, crags, stock_*, ditch_below): the per-cell value raster box-blurred over 13
        # cells (~3.3 km, mode nearest), sampled bilinearly. Categorical values stay nearest-cell.
    def settlement_at(self, x, z) -> np.ndarray[int32]                # -1 = none
    def set_settlements(self, settlements)
    def manifest(self) -> dict                                         # world.json "regions" (S5)

def find_settlements(route, plan, grid, streets=(), osm_buildings=(), urban_ctx=None) -> list[dict]
def palette(table, grid, s) -> dict      # fills s["main"], ["second"], ["share"], ["stone"], ...
def region_default(table, idx) -> dict
def reconcile_sections(blocks, offsets, log=print) -> int   # journeys: one look per village across a cut
```

Settlements (`find_settlements`):
1. Runs of `plan.town`; drop a run when under 20 m of it is not `route.duplicate` (FIRST_PASS_MIN: the
   way home of an out-and-back, all duplicate, is not a village of its own). A village round the far
   turning point keeps its run, though the turning loop, its 8 m guards and the way back are all duplicate
   (Rookhope: 24 m of a 136 m run is first pass); 20 m is the shortest run the roadside keeps.
   (`houses.plan_landmarks` still leaves out stretches that are >= 50% duplicate.) Join a run across a
   loop's lap line; merge runs whose footprints come within 120 m (cKDTree + connected components, ordered
   by first sample), so a village is found once.
2. Footprint = the run's non-duplicate route samples, the route 250 m past each end (village fringe), and
   the points of side streets whose junction lies in the run.
3. Identity: all the world's OSM building centroids (build.py fetches them along the route's corridor),
   linked within 70 m into clusters before any is left out, so a cluster, its count and its anchor do not
   depend on how much of the place the route passes; the settlement's cluster = the one with most buildings
   within 60 m of its footprint. Anchor = the cluster building with the smallest
   sha1(f"{lat:.4f}|{lon:.4f}"); without buildings (procedural worlds, retrofits) the footprint point
   nearest the footprint centroid, at lat/lon rounded to 0.002 deg (this one does depend on the route).
4. Size: "small" / "village" / "town" from the cluster's building count (thresholds tuned on Weardale and
   documented), or "town" when mapped town land covers >= 0.25 within 800 m (plan.URBAN_CTX), read at the
   cluster's own buildings when there is a cluster (along the run's samples otherwise), or the run is
   >= 1500 m (TOWN_RUN). TOWN_RUN is kept on purpose though it depends on the route: patchily mapped towns
   (Wolsingham, 39 buildings) need it. Without buildings, run length (<= 300 m small, < 1500 m village).
5. Centre = the footprint point nearest the footprint centroid; region, altitude (route height there)
   and lat/lon are taken at the centre. core_r = clip(0.35 * run length / 2, 120, 400) (CORE_MIN,
   CORE_MAX): a hamlet's core still holds its side street (with 60 m, Weardale's small village at km 0 put
   its whole side street in the second finish).
6. Settlement cells of the grid: nearest footprint point within 300 m, else none.
7. Journeys (`reconcile_sections`, run by `build_journey.post()` and by `tools/add_regions.py` for a
   journey): each section finds its settlements on its own stretch of road, so a town cut at a section end
   could come out a town on one side and a village on the other. For each cut, the settlements of the two
   sections that share grid cells are paired (each the other's best partner by shared cells), and both take
   the world.json record of the one that saw the longer built-up run ("length"; a tie goes to the earlier
   section): size, core_r, main, second, share, stone, kit_wall, kit_roof and length are copied. Cells, ids,
   centres and route distances stay each section's own. The legacy kit finishes baked into tiles under
   `--no-voxel-houses` are not reconciled.

`palette`:
- rng = default_rng(int.from_bytes(sha1(f"{region_id}|{size}|{anchor}").digest()[:8], "little")).
- weights = region "town" if size == "town" else "village"; altitude above wall_from: stone x 1.5.
- main: weighted pick from weights**2 normalised, but from weights**1 when the top two weights are within
  0.15 of each other. second: weighted pick with main removed (main if nothing else has weight).
- share: 0.88 small and village, 0.72 town. stone: weighted pick from region stones.
- kit_wall: from region kit_wall restricted to the main family (kit families: 0,1 red; 2 yellow; 3,4,5,7,8
  light; 6,9 stone; cots prefers 6, other stones 9); kit_roof: weighted pick (one per settlement).
- `region_default(idx)`: no draw, the region's leading look (houses outside every settlement and every
  wall outside one take it, so a draw would give 18 of the 46 records a finish or stone that is not their
  leading one, such as Cornwall slate): main = the highest "village" weight (ties in FINISHES order),
  second = the highest of the rest (main if nothing else has weight), stone = the highest stones weight
  (ties in STONES order), kit_wall the highest weight within the main family (the cots / gritstone
  preference above stays), kit_roof the highest weight (ties in key order), share 0.88 as a village.
  Settlement palettes stay a seeded draw.

### S3. Builder

`build_world(..., upland_m: float | None = None, region: str | None = None)`; `build_world.py` and
`build_journey.py` get `--upland` (default None) and `--region` (default None; env `VELOSCAPE_REGION` is
the same) and pass them to every build_world call.

`build.py`
- Right after `grid = WorldGrid(...)`: table = regions.load(); british = table.in_britain(route centre).
  Not British: `upland_m = 300.0 if None`, no grid, everything as today.
- British: `region_grid = RegionGrid(table, proj, grid.origin_x, grid.origin_z, nx, nz, override)`;
  `ridx = region_grid.region_at(route.x, route.z)`; `moor_line` per sample = rule("moor_line") unless
  upland_m was given (then a constant array).
- `style` (legacy) from the dominant region's village weights (stone / brick / render).
- RoadsidePlan(..., regions={"idx": ridx, "table": table, "grid": region_grid, "moor_line": moor_line})
  (None for non-British worlds = today's code exactly). `plan.upland_m` stays a float (median moor_line).
- `treeline` keeps its meaning for non-British worlds; manifest treeline / snowline unchanged.
- After streets: settlements = find_settlements(...), palette() each, region_grid.set_settlements(...).
  ctx gets "region_grid", "region_table" (None when not British).
- Manifest: "regions": region_grid.manifest(); roadside "pasture_left" / "pasture_right" =
  runs of plan.pasture ([[s0, s1, code]], 0 = no stock / arable, 1 sheep, 2 cattle) for every world.
- Budget: the whole regions step < 1 s for 100 km; no downloads.

`plan.py` (all rules only when `regions` is given)
- RNG locality: each field stretch draws from default_rng([seed & 0xFFFFFFFF, 0xB0DA, sid]), each moor
  run from default_rng([seed & 0xFFFFFFFF, 0x300F, a]); draw counts must not depend on region values
  (draw u first, then compare). Setting blocks keep the main stream but with fixed draw counts.
- Moor: per sample `h > moor_line` (hysteresis and minimum length as now). In British worlds `plan.moor`
  is what junctions.procedural_arms uses for the spacing of made-up side roads; other worlds (no regions)
  keep `route.y[i] > plan.upland_m` there, since plan.moor's hysteresis and minimum length would move
  every later made-up side road.
- `_settings`: WOOD weight x woodland, and 0 when the block's highest ground >= tree_limit - 30.
- `_pick_boundary`, region record at the stretch midpoint (rec = table.regions[idx[mid]]), alt = stretch
  mean height, limits from the blurred rules at the midpoint, t as S1:
  - ditch (alt < ditch_below): NONE 0.6 / WIRE 0.4; stock cattle or none.
  - walls == 0: no WALL anywhere: HEDGE/FENCE/NONE as today, WIRE + 0.3*t; moor fringe WIRE 0.7 / FENCE
    0.3; walled moor -> WIRE; WOOD WALL weight 0.25*walls; town park WALL -> FENCE.
  - walls > 0: WALL = walls*(0.05 + 1.5*steep + 2.2*t + (1.5 if lowland == wall else 0)); HEDGE = today's
    hedge weight*(1-t)*(0.15 if lowland == wall else 1); WIRE = 0.12 + 0.25*t; FENCE as today;
    NONE = open-share*(1-t) + 0.08*open (open fields stay possible in walled country).
  - bank: coded HEDGE; `_blends` sets trim 0 where the stretch's lowland is bank. In bank country the bank
    is the boundary below the hedge line, steep or not: the WALL weight above, the WOOD wall share
    (0.25*walls) and the back fields' p_wall are multiplied by t, and a town park's wall becomes a fence
    while t < 0.5. This takes steep lowland walls out of Cornwall, Pembrokeshire, Devon and
    Exmoor, Dartmoor's edge, the Isle of Man and north_wales_slate below 150 m (its Snowdonia valley floors
    too: their walls start at the hedge line).
  - moor: walled with p = moor_walls*(0.4 + 0.6*steep) when walls > 0, else open; moor fringe WALL with
    p = 0.3 + 0.65*walls when walls > 0.
  - keep: one boundary per stretch, field-corner breaks, matching sides 65%, prev-kind carry, villages,
    seafronts, parks.
- Pasture is stock only (ARABLE = no stock): below arable_max region stock weights; above, grazing only:
  the region's sheep and cattle weights renormalised (arable removed; sheep 0.85 if both are 0), blended
  towards sheep 0.85 / cattle 0.15 (UPLAND_SHEEP) by t = smoothstep(wall_from, moor_line, alt) (the
  sample's moor line, so --upland moves it); a NONE frontage never has stock (as today); WALL above
  wall_from never arable. The stock draw is the stretch's fourth fixed draw, as before.

`scatter.py` (TileScatter reads ctx["region_grid"], ctx["region_table"]; None = today)
- `_plan_kind`: a planned hedge on an UPLAND pixel becomes a wall only where walls > 0, else wire.
- `_boundary_kind` (back fields): t = smoothstep(hedge_top, wall_from, h), steep = smoothstep(7, 18,
  slope_deg); below ditch_below: WIRE 0.5 / none 0.5; walls == 0: HEDGE 0.7*((1-t) + 0.2) / WIRE 0.24 /
  FENCE 0.06 (normalised); else p_wall = min(0.95, walls*(0.06 + 0.75*steep + 0.9*t + (0.5 if lowland ==
  wall else 0))), times t where the lowland is bank (no back-field walls below the hedge line in bank
  country), the rest as today. One draw per ridge (count unchanged).
- `_moor_shrubs`: moor_line per point (rule), heather share x moor_cover; in British worlds the lavender
  share goes to heather (above the moor line) or gorse (below): no lavender on British moors.
- Trees (`_emit_trees`, hedgerow and gap trees included): none above tree_limit except inside mapped
  forest; near_line = smoothstep(tree_limit, tree_limit - 150, h)*0.5 + 0.5 in British worlds; conifer
  share of unmapped wood from region conifer between 200 and 550 m.
- Crags: probability x crags.
- `_kit_finish` (legacy path, --no-voxel-houses): lookup point = the plot's route point for _build_kit,
  front_mid for _emit_model; wall = palette kit_wall if the card offers it, else the card's first wall in
  the main family, else in the second family, else the card's own pick; same for roofs. Farmhouses use
  their own rng: default_rng([seed, i, j, 0xFA, k]), never the tile stream.

`roadside.py restyle_ground(..., ridx, table)`: stand bias = conifer*smoothstep(200, 550, ground) instead
of smoothstep(150, 380); UPLAND-zone open land -> HEATH where noise < moor_cover, else GRASS; map woods
the plan did not choose -> FARMLAND only below arable_max where stock_arable > 0.15, else MEADOW, and on
UPLAND pixels test the output class (they end HEATH / GRASS). `zone_raster` gets the per-pixel moor_line.

`landcover.py procedural_classes_gb(X, Z, H, slope, noise, ridx, table)` for British worlds' unset pixels
(evaluate rules only where needed, float32): above moor_line + 15*n: HEATH where noise < moor_cover else
GRASS; rock where slope > 38 or H > moor_line + 450; below: woodland where n1 > 0.3/woodland and H <
tree_limit and slope < 42 (conifer bias from conifer, 200-550 m); FARMLAND only where slope < 11 and H <
arable_max and n2 > 0.12 and stock_arable > 0.15; else GRASS / MEADOW. Town / park / water handling of
fill_unset unchanged.

`houses.py`: `_pick_variant(kind, weights, rng, used)` with weights from the region at the village's middle
route sample (plan.regions["grid"]); a StreetPlan copies `regions` from its plan. Legacy path only.

### S4. Elevation and biome rules in one place

Per region (S1): ditch_below < hedge_top <= wall_from <= moor_line <= tree_limit + 50; arable_max;
stock; moor_cover; conifer. Limits blend across region edges (S2 rule()); stone, palettes and lowland
family switch at the region edge, but walls change only at field corners (stretch breaks) in the plan.
Example targets: North Pennines hedge_top 200, wall_from 250, moor_line 400, tree_limit 450, stock arable
~0; Cotswolds walls from 150 m on the plateau, no moor; Cornwall walls 0.25, moor_line 230; Fens
ditch_below 5; White Peak lowland wall at every height.

### S5. world.json (the game's contract)

```jsonc
"regions": {
  "version": 1,
  "source": "builder",                 // or "retrofit"
  "override": "",
  "list": [ {"id": "north_pennines", "name": "...", "stone": "sand", "moor_line": 400.0,
             "tree_limit": 450.0, "arable_max": 0.0, "stock_arable": 0.0,
             "arable_mix": {"wheat": 0.5, "rape": 0.1, "ploughed": 0.4},
             "farm": {...}, "church": {...},
             "default": {"main": 3, "second": 1, "share": 0.85, "stone": "sand"}} ],
  "runs": [[s0, s1, i], ...],
  "settlements": [ {"id": 0, "s0": 1234.0, "s1": 1890.0, "x": 10.5, "z": -40.2, "core_r": 115.0,
                    "size": "village", "region": 0, "main": 3, "second": 1, "share": 0.88,
                    "stone": "sand", "kit_wall": 9, "kit_roof": 2, "length": 640.0} ],
  "grid": {"x0": -3072.0, "z0": -2560.0, "cell": 256.0, "nx": 120, "nz": 90,
           "region": "<base64: nz*nx uint8, row-major z then x, 255 none>",
           "settlement": "<base64: nz*nx uint16 little-endian, 65535 none>"}
},
"roadside": { ..., "pasture_left": [[s0, s1, code], ...], "pasture_right": [...] }
```

Finish codes 0 red, 1 light, 2 yellow, 3 stone. Region index in the grid = index into "list".
A settlement's "length" (m of built-up road its section saw, the longest stretch) is for the builder's
journey reconcile (S2 item 7); the game does not need it.

### S6. Game

`game_hd2d/scripts/world_regions.gd` (class_name WorldRegions, RefCounted, immutable after parse):
`static func parse(d) -> WorldRegions` (null when d is not a Dictionary); grids decoded with
Marshalls.base64_to_raw(); settlement grid kept as PackedByteArray read with decode_u16(2*i). Methods:
`region_at(x, z) -> Dictionary`, `settlement_at(x, z) -> Dictionary`, `house_palette(x, z) -> Dictionary`
(settlement, else region default, else {}), `stone_at(x, z) -> String`, `pasture_at(s, side) -> int`
(-1 when the world has no pasture runs).

`world_data.gd` (another tool has uncommitted hunks at about :40-48 and :974-981; touch nothing else):
`var regions = null` beside `var journey` (~:145) and, in `load_world` right after `_load_journey(m)`
(~:330), `regions = WorldRegions.parse(m.get("regions"))`. Not in `load_route`. Pasture runs are read by
WorldRegions from the manifest's roadside block at the same time.

`scatter.gd`:
- `_split_finish` gains `tones: PackedStringArray, church: PackedStringArray, regions` (call site passes
  world.regions and the type's metas). With regions == null: today's code, unchanged.
- With regions: palette = house_palette(world x, z). Main finish unless the plot lies outside the
  settlement core (distance to its centre > core_r) and `_hash01` of an 80 m group cell < 1 - share (so the
  second finish comes in groups). Stone plots: models whose tone is the palette stone, else its stand-ins
  (sand: grit, lime; grit: sand; whin, slate: grit, sand; lime, granite: lime, sand; cots: none; redsand:
  use FIN_RED models); none -> the palette's second finish (FIN_FALLBACK of second). Never "any stone".
  Count fallbacks in the log.
- Churches (types with church tags): weighted by region church weights over tags that have a model,
  hashed per plot; none -> today's dealing.
- `_add_type` "gatepost" with HdWalls active and regions: the pillar mesh of the cell's stone family.

`hd_walls.gd`:
- `forced` is decided here from OS.get_cmdline_user_args() (an arg starting "--wall-stone="); main.gd is
  not edited. configure() accepts any family listed in wall.json "families".
- apply() builds, for every family with art, sets[fam] = {body, cope, proj, cope_mesh, pillar_mesh,
  rubble_mesh}. lib.materials["wall"] and lib.near["gatepost"] stay the configured family (old worlds
  unchanged).
- Pure lookups: `family_at(world, x, z)` (forced family; else world.regions stone when wall.json has art
  for it, as all eight stones do since S8; else its stand-in family with art (STONE_ART: sand->lime,
  slate->grit, granite->lime, redsand->cots, whin->grit); else the configured family) and
  `proj_for(world, x, z)`.
- add() (main thread) stores job.family = family_at(world, mean instance origin + node.position); _finish
  uses sets[job.family]; the first-call cope_near/foot_near loop covers every family; _square() tests
  membership in the set of all pillar meshes; bridge_copings uses the bridge's family.
- Shaders are not edited.

`furniture.gd`: bridges, arm bridges and cattle-grid walls use HdWalls.proj_for(world, x, z) when
world.regions != null; `_build_farmsteads` picks by region farm weights over the farm tags that have
models, with today's hash r = fposmod(sin(s*0.0291 + 3.1)*15731.7, 1.0); else today's pick.

`hd_grass.gd field_variant` (only hd_grass.gd, not its shader): when world.regions != null: pasture
sheep/cattle -> 4 (grass); arable (or no pasture runs) -> grass above the region's arable_max (route height
at the parcel) or where stock_arable < 0.15, else wheat / rape / ploughed by arable_mix; never sunflowers
(2) in British worlds; Christmas trees only on arable parcels below tree_limit. Without regions: today's
hash.

`voxel_houses.gd` (another tool has uncommitted hunks at about :29-42 and :249-480): touch only apply()'s
model and farm loops and finish_of. Load styles.json as a local in apply(); keys "set/file.glb". Keep
"voxel_finish" exactly as today; add metas "voxel_finish_styled", "voxel_tone", "voxel_church" (index-
parallel to lod_variants[type], appended in the same `if m != null` branch) and "voxel_farm_tags"
(parallel to voxel_farms). No new static vars.

Tests: `game_hd2d/tests/test_world_regions.gd` (headless, `--script`), covering parse, lookups, null block.

### S7. `assets/models_voxel/styles.json`

`{"version": 1, "models": {"<set>/<file>.glb": {"finish": "red|light|yellow|stone", "tone": "<stone key>",
"church": "dark|honey|flint|brick", "farm": "stone|timber|dutch|modern|brick"}}}` written from what each
model shows: Dale_Stone R02/R08 and the Dale_Stone semis, detached, bungalows and C3 = sand; Dale_Stone R06,
C4, C6 = grit; C2 and HW_Stone_Honeycomb = cots; Modern_Stone_Ash = lime; B2 shows buff brick (yellow),
B5 red brick (red); K1 church dark (finish stone, tone grit), K2 honey (finish stone, tone cots), K3 flint
(finish stone, tone lime), K4 brick; F1 stone, F2
timber, F3 dutch, F4 modern, F5 brick. Used only for worlds with regions.

### S8. Wall art

`tools/make_wall_pixel_art.py` FAMILIES gets sand, slate, granite, redsand, whin (13 colours each, same
order as the others). Structure unchanged (the owner's approved look). Existing families' files stay
byte-identical; wall.json lists every family; a check sheet is rendered for review.

### S9. Unchanged behaviour

Not British (no land ring at the route centre), `--region none`, worlds without a regions block,
`--upland <m>`, `--wall-stone=<fam>`, `--no-voxel-houses`, `--no-hd-walls`: as today. (A build without
regions, not British or `--region none`, still gains the roadside "pasture_left" / "pasture_right" runs in
world.json, S3; the game reads them only with regions.) The made-up side
roads in junctions.py (only when the map gives none) follow plan.moor in British worlds and today's
`route.y > upland_m` everywhere else: plan.moor is not the same test (its 8 m hysteresis and 400 m minimum
length would move every later made-up side road), so a non-British world or a `--region none`
build without map side roads stays byte for byte as before.

### S10. Acceptance (the test workflow reports every number)

1. Determinism: two builds identical apart from "created"; build time within +10% of baseline.
2. `builder/tests/test_regions.py` (plain asserts, `python -I`): >= 60 named places in the expected region,
   including the owner's (Stanhope north_pennines/sand; Sunderland and Seaham brick-led; Durham, Consett
   durham_coalfield; Penrith eden_valley/redsand; Keswick lake_district/slate; Kendal kendal_limestone;
   Castleton white_peak or pennine_gritstone; Hebden Bridge grit; Buxton lime; Whitehaven west_cumbria;
   Llangollen / Horseshoe Pass clwyd_wrexham); every start and summit in climbs/uk_top100.json and every
   world in worlds/ resolves to a named region, never national_*; Dublin, Calais, Cherbourg not British;
   table sanity (ranges, ordering, polygons valid); palettes independent of the route seed; journey
   lattice: two section grids give the same region at the same plane point.
3. Weardale (`gpx/weardale_valley.gpx`), emulating the game: per settlement with >= 12 voxel plots the main
   finish covers >= 78% (villages) / 65% (towns); >= 90% of stone-finish houses within 150 m of a wall share
   its stone key; drystone walls >= 65% of boundary length at 200-300 m, hedges <= 15% above 300 m; 0
   sunflower parcels and 0 crop parcels above arable_max; sheep and cattle within 60 m of the road >= the
   baseline; moor-zone length per side and bothy sites before / after, reported for the owner.
4. Override builds of weardale_valley.gpx: east_anglia has 0 instances of type "wall"; cotswolds stone
   main with cots stone; lake_district slate and its moor line; cornwall granite. No walls below the hedge
   line in bank country (Cornwall): Weardale never goes below Cornwall's hedge line (150 m), so this is
   held by `builder/tests/test_regions_core.py` test_bank_country_lowland_has_no_walls (a lane at 15-145 m
   with 21% grades: no wall in the roadside plan, its wood and park stretches or the back fields; the same
   lane 150 m higher has walls).
5. Changing one region's record values (walls, lowland, open, moor_walls, stock, stone, palettes) changes
   no boundary more than one stretch outside that region's samples. Changing a value the grid blurs (S2
   rule(): 13 cells, reaching about 1.7 km either side) changes no boundary more than one stretch outside
   the samples where the blurred rules, or the moor runs they move, change. Checked by
   `builder/tests/test_regions_locality.py`, which also prints how far past the region's own samples each
   change reaches (up to about 2 km for a moor line change: the blur fringe plus the moor runs it moves).
6. Game scripts parse with Godot 4.7.2 headless; test_world_regions.gd passes; with no regions block the
   game paths are unchanged.
7. `tools/add_regions.py <world dir> [--out <dir>]` adds a valid block (no pasture runs) to a copy of an
   existing world.
