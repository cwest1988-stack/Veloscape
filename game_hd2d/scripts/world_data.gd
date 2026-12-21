class_name WorldData
extends RefCounted
## Loads a world package produced by the Python builder and answers spatial queries.

const ROUTE_STRIDE := 8   # x, y, z, grade, half_width, surface, duplicate, s

var dir := ""
var manifest := {}
var name := ""
var origin_lat := 0.0
var origin_lon := 0.0

# Route
var route := PackedFloat32Array()
var route_n := 0
var spacing := 2.0
var length := 0.0
var closed := false
var climbs: Array = []
var climb_info := {}     # the climb this world is built for (Climbs page), {} for other routes
## "loop" (the GPX ended within 50 yards of its start) or "out_and_back" (a single line: built as
## out, a turning loop past the end, back along the same road, a turning loop behind the start).
var kind := "loop"
var turn_s := 0.0                    # out_and_back: route distance of the far end, where the end gate is
var turnarounds: Array = []          # turning loops: [{s0, s1, x, z, r}]
## Mapped roundabouts the route goes round (builder junctions.roundabouts): [{x, z, r, passes: [[s0, s1,
## a, b], ...]}]. s0..s1 = on the ring (also listed in turnarounds), a..b = the whole stretch redrawn
## into and out of it: on an out-and-back route the two legs are separate lanes there.
var roundabouts: Array = []
## Kerbed islands between lanes (segment_signs.gd _splitters fills this in at each ride start):
## [{rect, poly}], each outline grown by 0.4 m. Roadside grass keeps off them (on_island).
var islands: Array = []
## Passing-place bays beside single-track roads (street_xings.gd _passing_places, at load): same form.
var bays: Array = []
var _turn_shapes: Array = []         # per turning loop: its circle and road points (on_turnaround)
var _road_grid := {}                 # Vector2i cell -> route samples whose road reaches it (on_road)
# Smoothed route shape (_prepare_route), so turning is continuous between the 2 m samples.
var _head := PackedFloat32Array()    # heading per sample: rad clockwise from north (-Z), unwrapped
var _kappa := PackedFloat32Array()   # signed curvature per sample: 1/m, + = bending right
var _turn := 0.0                     # closed loop: heading gained over one lap (whole turns)
# Riding line (prepare_line): where the rider actually goes, inside their lane.
# Middle of the lane (0.50 of the half width from the centre line).
const LANE := 0.50                   # where the rider rides, as a share of the half width from the centre line
const LINE_CENTRE_GAP := 0.35        # m: the line never comes nearer the centre line than this
const LINE_KERB_GAP := 0.55          # m: the line never comes nearer the kerb / verge edge than this
const LINE_ROOM := 1.0               # m the line may move either side of the lane's middle (less on narrow roads)
const LINE_PASSES := 24              # relaxation passes (smooth, pull back inside the room)
const LINE_BOX := 4                  # samples: half width of the running mean (used twice per pass)
# Roundabouts (5 Dec 2026, see prepare_line): near a ring the line keeps within RING_ROOM of its lane's middle.
const RING_ROOM := 0.3               # m, either way, on a ring and the lanes into and out of it
const RING_FADE := 25.0              # m beyond those over which the usual room comes back (smoothstep)
var lane_side := -1.0                # -1 = riding on the left, +1 on the right
var _lw := PackedFloat32Array()      # per sample: the half width the line keeps to (_line_widths)
var _rw := PackedFloat32Array()      # per sample: 1 near a roundabout, fading to 0 (_ring_weights)
var _lx := PackedFloat32Array()      # the line's x / z per sample
var _lz := PackedFloat32Array()
var _lhead := PackedFloat32Array()   # its heading (as _head)
var _lturn := 0.0

# Terrain
var tile_size := 512.0
var hi_res := 2.0
var hi_n := 257
var base_res := 16.0
var base_nx := 0
var base_nz := 0
var origin_x := 0.0
var origin_z := 0.0
var i0 := 0
var i1 := 0
var j0 := 0
var j1 := 0
var base_h := PackedFloat32Array()
var base_h_img: Image
var base_wa_img: Image
var base_wb_img: Image
var base_c_img: Image          # road ceiling for the base map (null for worlds built before it)
var hi_tiles := {}          # Vector2i -> true (exists on disk)
var hi_cache := {}          # Vector2i -> PackedFloat32Array
var treeline := 1500.0
var snowline := 2400.0
var sea_level := -10000.0     # world.json terrain sea_level (worlds with the sea; terrain.gdshader: sand near it)
var height_min := 0.0
var height_max := 1000.0
var style := "stone"

# Roadside zones from the builder (roadside.py): what lines each side of the road.
const ZONE_NONE := 0
const ZONE_RURAL := 1
const ZONE_TOWN := 2
const ZONE_FOREST := 3
const ZONE_UPLAND := 4
var zones_left: Array = []    # [[s_start, zone], ...] sorted by s
var zones_right: Array = []
# Road hierarchy per route sample (from world.json road_ranks or inferred from streetnames / hw / junction_boxes):
const ROAD_LANE := 0          # single-track / track / service (rank <= 2 or hw < 2.45)
const ROAD_RESIDENTIAL := 1   # residential / minor side street (rank 3..4; no centreline or cat's eyes)
const ROAD_LOCAL := 2         # tertiary / busy local road (rank 5; centreline, no edge lines)
const ROAD_MAIN_B := 3        # B-road / secondary (rank 6; centreline, edge lines, cat's eyes)
const ROAD_MAIN_A := 4        # A-road / primary / trunk (rank >= 7; full main-road markings)
var road_ranks: Array = []    # [[s_start, rank], ...] from builder (empty on older worlds)
var _road_class := PackedByteArray()
# Roadside plan (builder plan.py): one-sided footways [[s0, s1, side], ...] outside village edges.
var footways: Array = []

# Side-road junctions from the builder (junctions.py): one grid mesh per arm.
var junction_arms: Array = []           # [{offset, rows, hw, surface, length, give_way, gw_s, kind, ...}]
var junction_cols := 7
var junction_stride := 8                # x, y, z, u, w, dm, um, skirt
var junction_verts := PackedFloat32Array()
var junction_marks: Dictionary = {}     # {left: [[s0, s1]...], right: [...], hazard: [...]}
var _arm_polys: Array = []              # [{s, rect, poly, bridged}] each arm's footprint with its verges

# Stone bridges where rivers / wide streams pass under the road (builder water.py):
# [{s, s0, s1, a, water_y, bed_y, road_y, width, kind}], sorted by s.
var bridges: Array = []
var rail_bridges: Array = []     # railways over the road (builder rail.py; rail_bridges.gd draws them)
## Traffic signals from the map ([{s, nodes}], builder junctions.signal_sites); null = the world has
## no such data (built before Nov 2026 or without map data): street_xings.gd then guesses.
var traffic_signals = null
## Square junction boxes (builder junctions.junction_boxes): [{x, z, y, s, r, signals, kerb, roads:
## [{dx, dz, hw, rank, route, arm, t}]}]. Inside each circle `r` the game draws the junction itself
## (road.gd / junction_box.gd) instead of the route ribbon, side-road mouths and pavements.
var junction_boxes: Array = []

## Is (x, z) inside a junction box's circle (plus pad)?
func in_box(x: float, z: float, pad := 0.0) -> bool:
	for b in junction_boxes:
		var dx := x - float(b["x"])
		var dz := z - float(b["z"])
		var r := float(b["r"]) + pad
		if dx * dx + dz * dz < r * r:
			return true
	return false

const _KX_PER_DEG := 6371008.8 * PI / 180.0

# --------------------------------------------------------------------------- journeys
## A JOURNEY (owner, 9 Dec 2026: the Coast to Coast, "i dont want it split, i want to be able to stop whenever and it
## remebers how far along route i was. do some clever loading as a i ride to make it work"): one long one-way route
## built by builder/build_journey.py as a chain of overlapping sections, worlds/<journey>/sNN/, each an ordinary world
## with a "journey" block. They share one plane (the journey's), each section shifted by `j_offset` (whole terrain
## tiles), and are built OVERLAP metres past their cut points so both sides of a cut see the same surroundings. The
## game (journey.gd) keeps the section being ridden and its neighbour loaded; each draws only what it OWNS:
## route items between its cuts (`owns_s`), and terrain / scenery tiles the builder gave it (`owns_xz`, `draws_tile`).
var journey := {}              # world.json "journey" ({} for every other route)
## British regions (V-011, world_regions.gd): world.json "regions" and the roadside stock runs; null for worlds without
## the block (not British, or built before it), which keep every old code path.
var regions = null
var j_index := -1              # this section's number (0 = the first)
var j_count := 0
var own_lo := -INF             # route distance where this section's own stretch begins (-INF: first section / not a journey)
var own_hi := INF              # ... and where it ends (INF: last section / not a journey)
var j_offset := Vector2.ZERO   # the section's offset in the journey's plane (m east, m south)
var j_tile_off := Vector2i.ZERO
var j_owner := {}              # Vector2i tile (this world's numbering) -> the section that draws it
var _proj := {}                # world.json "projection" {lat0, lon0, ox, oz} (journey sections: latlon_at)
## The journey's sections that are loaded now (journey.gd): section index -> WorldData. Tiles owned by a section
## that isn't loaded are drawn by the nearest loaded one that has them (terrain only, `draws_tile`).
static var j_live := {}
## Terrain chunks each loaded section has on screen now: section index -> {journey-plane tile Vector2i: true}
## (terrain.gd). A section keeps a tile it shows until the tile's owner has it too, so a hand-over leaves no hole.
static var j_ready := {}

## Does this world draw the route items at route distance s? (Every route but a journey section: always.)
func owns_s(s: float) -> bool:
	return s >= own_lo and s < own_hi

## Does this world draw what stands at (x, z) (scenery, signs, buildings, water placed by position)?
func owns_xz(x: float, z: float) -> bool:
	if j_owner.is_empty():
		return true
	return int(j_owner.get(Vector2i(floori(x / tile_size), floori(z / tile_size)), j_index)) == j_index

## Static owner check of a tile (scatter, lawns): the builder's choice.
func owns_tile(ij: Vector2i) -> bool:
	return j_owner.is_empty() or int(j_owner.get(ij, j_index)) == j_index

## Does this world draw the terrain tile ij now? Its own tiles; a tile whose owner isn't loaded is drawn by the
## loaded section nearest to the owner (in route order) that has it, so the distance never shows a hole.
func draws_tile(ij: Vector2i) -> bool:
	if j_owner.is_empty():
		return true
	var o := int(j_owner.get(ij, j_index))
	if o == j_index:
		return true
	var g := ij + j_tile_off
	if j_live.has(o):
		# the owner is loaded: it draws the tile once it has it; until then whoever shows it now keeps it
		if (j_ready.get(o, {}) as Dictionary).has(g):
			return false
		return (j_ready.get(j_index, {}) as Dictionary).has(g)
	var best := j_index
	for k in j_live:
		var w: WorldData = j_live[k]
		if k == j_index or w == null or not w.j_owner.has(g - w.j_tile_off):
			continue
		var dk := absi(int(k) - o)
		var db := absi(best - o)
		if dk < db or (dk == db and int(k) > best):
			best = int(k)
	return best == j_index

## terrain.gd: this section now shows (on) / no longer shows terrain tile ij.
func mark_drawn(ij: Vector2i, on: bool) -> void:
	if j_owner.is_empty():
		return
	var g := ij + j_tile_off
	if not j_ready.has(j_index):
		j_ready[j_index] = {}
	if on:
		(j_ready[j_index] as Dictionary)[g] = true
	else:
		(j_ready[j_index] as Dictionary).erase(g)

## Journey distance (m from the journey's start) at this section's route distance s.
func journey_d(s: float) -> float:
	if journey.is_empty():
		return s
	return float(journey.get("d0", 0.0)) + s - float((journey.get("own", [0.0, 0.0]) as Array)[0])

func _load_journey(m: Dictionary) -> void:
	journey = m.get("journey", {}) if typeof(m.get("journey")) == TYPE_DICTIONARY else {}
	_proj = m.get("projection", {}) if typeof(m.get("projection")) == TYPE_DICTIONARY else {}
	j_index = -1
	j_count = 0
	own_lo = -INF
	own_hi = INF
	j_offset = Vector2.ZERO
	j_tile_off = Vector2i.ZERO
	j_owner = {}
	if journey.is_empty() or not journey.has("own"):
		return
	j_index = int(journey.get("index", 0))
	j_count = int(journey.get("count", 1))
	var own: Array = journey["own"]
	if j_index > 0:
		own_lo = float(own[0])
	if j_index < j_count - 1:
		own_hi = float(own[1])
	var off: Array = journey.get("offset", [0.0, 0.0])
	j_offset = Vector2(float(off[0]), float(off[1]))
	j_tile_off = Vector2i(roundi(j_offset.x / tile_size), roundi(j_offset.y / tile_size))
	var rows: Dictionary = journey.get("tiles", {})
	for jk in rows:
		var j := int(jk)
		for run in rows[jk]:
			for i in range(int(run[0]), int(run[1]) + 1):
				j_owner[Vector2i(i, j)] = int(run[2])

static func list_worlds(root: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(root)
	if d == null:
		return out
	for sub in d.get_directories():
		var mpath := root.path_join(sub).path_join("world.json")
		if FileAccess.file_exists(mpath):
			var txt := FileAccess.get_file_as_string(mpath)
			var m = JSON.parse_string(txt)
			if typeof(m) == TYPE_DICTIONARY:
				m["dir"] = root.path_join(sub)
				out.append(m)
	out.sort_custom(func(a, b): return str(a.get("created", "")) > str(b.get("created", "")))
	return out

static func read_zf32(path: String) -> PackedFloat32Array:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 4:
		return PackedFloat32Array()
	var n := bytes.decode_u32(0)
	return bytes.slice(4).decompress(n, FileAccess.COMPRESSION_DEFLATE).to_float32_array()

static func read_png(path: String) -> Image:
	var bytes := FileAccess.get_file_as_bytes(path)
	var img := Image.new()
	if bytes.size() == 0 or img.load_png_from_buffer(bytes) != OK:
		return null
	return img

## Shared by the route browser and the ride. Maps need the course and elevation only.
func load_route(world_dir: String) -> bool:
	dir = world_dir
	var txt := FileAccess.get_file_as_string(dir.path_join("world.json"))
	var m = JSON.parse_string(txt)
	if typeof(m) != TYPE_DICTIONARY:
		push_error("Invalid world.json in %s" % dir)
		return false
	manifest = m
	name = m.get("name", "Route")
	origin_lat = m["origin"]["lat"]
	origin_lon = m["origin"]["lon"]
	style = m.get("style", "stone")
	var r: Dictionary = m["route"]
	route = read_zf32(dir.path_join(r["file"]))
	route_n = int(r["count"])
	if route_n < 3 or route.size() < route_n * ROUTE_STRIDE:
		return false
	spacing = float(r["spacing"])
	length = float(r["length"])
	closed = bool(r.get("closed", false))
	climbs = r.get("climbs", [])
	kind = str(r.get("kind", "loop"))
	turn_s = float(r.get("turn_s", 0.0))
	turnarounds = r.get("turnarounds", [])
	roundabouts = m.get("roundabouts", [])
	# a UK top-100 climb (builder --climb): {id, name, region, start_s, end_s, lead_in_m, length_m, ...}
	climb_info = m.get("climb", {}) if typeof(m.get("climb")) == TYPE_DICTIONARY else {}
	return true

func load_world(world_dir: String) -> bool:
	if not load_route(world_dir):
		return false
	var m := manifest
	_turn_shapes = []
	_road_grid = {}
	var t: Dictionary = m["terrain"]
	tile_size = float(t["tile_size"])
	hi_res = float(t["hi_res"])
	hi_n = int(t["hi_n"])
	base_res = float(t["base_res"])
	base_nx = int(t["base_nx"])
	base_nz = int(t["base_nz"])
	origin_x = float(t["origin_x"])
	origin_z = float(t["origin_z"])
	i0 = int(t["i0"]); i1 = int(t["i1"]); j0 = int(t["j0"]); j1 = int(t["j1"])
	treeline = float(t.get("treeline", 1500.0))
	snowline = float(t.get("snowline", 2400.0))
	sea_level = float(t.get("sea_level", -10000.0))
	height_min = float(t.get("height_min", 0.0))
	height_max = float(t.get("height_max", 1000.0))
	for ij in t["tiles"]:
		hi_tiles[Vector2i(int(ij[0]), int(ij[1]))] = true
	_load_journey(m)
	_water_map = WaterMap.new()
	_water_map.load_file(dir.path_join("water.json"))
	regions = preload("res://scripts/world_regions.gd").parse(m.get("regions"), m.get("roadside"))
	var rs: Dictionary = m.get("roadside", {})
	zones_left = rs.get("left", [])
	zones_right = rs.get("right", [])
	crossovers_left = rs.get("crossovers_left", [])
	crossovers_right = rs.get("crossovers_right", [])
	_drops.clear()
	verge_left = rs.get("verge_left", [])
	verge_right = rs.get("verge_right", [])
	footways = rs.get("footways", [])
	var jn: Dictionary = m.get("junctions", {})
	junction_arms = jn.get("arms", [])
	junction_cols = int(jn.get("cols", 7))
	junction_stride = int(jn.get("stride", 8))
	junction_marks = jn.get("marks", {})
	if not junction_arms.is_empty():
		junction_verts = read_zf32(dir.path_join(str(jn.get("file", "junctions.zf32"))))
	_first_of = PackedInt32Array()
	_arms_to_first_pass()
	_prepare_arm_polys()
	bridges = m.get("bridges", [])
	rail_bridges = m.get("rail_bridges", [])
	traffic_signals = m.get("traffic_signals", null)
	junction_boxes = _boxes_to_draw(m.get("junction_boxes", []))
	if _fit_plain_mouths() > 0:
		_prepare_arm_polys()
	_lift_mouths()
	road_ranks = m.get("road_ranks", [])
	base_h = read_zf32(dir.path_join("base_h.zf32"))
	base_h_img = Image.create_from_data(base_nx, base_nz, false, Image.FORMAT_RF, base_h.to_byte_array())
	# Road ceiling (builder ceiling.py): the highest terrain may be under a road. Terrain clamps to it.
	base_c_img = null
	var bc := read_zf32(dir.path_join("base_c.zf32")) if FileAccess.file_exists(dir.path_join("base_c.zf32")) else PackedFloat32Array()
	if bc.size() == base_nx * base_nz:
		base_c_img = Image.create_from_data(base_nx, base_nz, false, Image.FORMAT_RF, bc.to_byte_array())
	base_wa_img = read_png(dir.path_join("base_wa.png"))
	base_wb_img = read_png(dir.path_join("base_wb.png"))
	if route_n > 2:
		_ease_widths()
		_prepare_route()
		_prepare_road_classes()
		if base_h.size() == base_nx * base_nz:
			_load_banks()
	return route_n > 2 and base_h.size() == base_nx * base_nz

## (V-014) Square, lined banks (water_banks.gd; Chris, 19 Dec 2026: "can you line river banks and canal banks and make
## them more square"): the plan, made once here, or null. Testing: --no-banks (the old water exactly), --no-bank-lift
## (walls at the builder's levels), --banks=canal,river,stream (wall only those kinds). Journey sections have none yet
## (each section's builder levels differ; to come).
const WaterBanks := preload("res://scripts/water_banks.gd")
var banks: WaterBanks = null
## water.json as the game draws it once banks are planned (canals split at visible lakes, pounds lifted; water.gd, the
## water map), {} = water.gd reads the file itself
var water_data := {}

func _load_banks() -> void:
	banks = null
	water_data = {}
	var args := OS.get_cmdline_user_args()
	if "--no-banks" in args:
		return
	var path := dir.path_join("water.json")
	if not FileAccess.file_exists(path):
		return
	var raw = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(raw) != TYPE_DICTIONARY:
		return
	if not j_owner.is_empty():
		print("BANKS: journey section %d: no banks yet (no lift, no stamp, no walls)" % j_index)
		return
	on_road(0.0, 0.0)         # the road grid, before anything asks it
	var kinds: Array = []     # --banks=canal,river,stream: wall only these ([] = all)
	for a in args:
		if a.begins_with("--banks="):
			for k in a.trim_prefix("--banks=").split(",", false):
				kinds.append(k.strip_edges())
			if kinds.is_empty():
				kinds = ["none"]
	var b := WaterBanks.new()
	b.carve_on = not ("--no-stream-carve" in args)     # (natural channels: the streams' carve, water_banks.gd)
	water_data = b.plan(self, raw, not ("--no-bank-lift" in args), kinds)
	if b.runs.is_empty():
		water_data = {}
		if not b.heads.is_empty() or int(b.stats["road_ends"].get("round", 0)) + int(b.stats["road_ends"].get("stub", 0)) > 0:
			# (V-018: the streams carried on to the road, their ends marked: water.gd and the water map draw that)
			water_data = b.road_data
			_water_map = WaterMap.new()
			_water_map.build(water_data)
		print("BANKS: no walled water (natural rivers and streams %.2f km, plan %d ms)" % [
			float(b.stats["natural_km"]["river"]) + float(b.stats["natural_km"]["stream"]), int(b.stats["plan_ms"])])
		if b.carve.is_empty():
			print(b.carve_line())
			return
		# (the natural channels' carve alone: no walls, the water as the file has it)
		b.stamp_all(self)
		b.release()
		for ij in hi_cache.keys():
			hi_cache[ij] = b.apply_heights(ij, hi_cache[ij])
		banks = b
		print(b.carve_line() + ", stamp %.0f ms" % float(b.stats.get("stamp_ms", 0.0)))
		return
	_water_map = WaterMap.new()
	_water_map.build(water_data)
	b.stamp_all(self)
	b.stamp_base(self)
	b.release()
	for ij in hi_cache.keys():
		hi_cache[ij] = b.apply_heights(ij, hi_cache[ij])
	banks = b
	print(b.log_line())
	print(b.carve_line())

## (V-014) On a bank: the water, coping, towpath or grass edge of a lined river, canal or stream.
func in_bank(x: float, z: float) -> bool:
	return banks != null and banks.zone_at(x, z) >= WaterBanks.Z_GRASS

## The junction boxes the game draws as boxes (9 Dec 2026; owner: "really look at the road markings and layouts,
## still the most glitchy thing in game"). A box with no signals whose main road - the two roads that carry on
## through it with the highest classes, the rule of junction_box.gd major_pair - is the route itself is an
## ordinary junction: the route's ribbon IS the main road and the side roads join it. Drawn as a box it wore a
## second set of markings that never matched the roads around it: give-way lines metres up the side road and
## askew, a broken edge line right across the junction instead of across the mouth, ragged kerbs where the
## straight legs were squared off outside a bend. Those boxes are dropped here, so everything (ribbon, side
## roads, their give-way lines, edge-line breaks, corner pavements, props) treats them like any other side road.
## Kept: signals, and junctions where the route turns onto, off or across the main road. `--keep-boxes` (testing)
## keeps them all; `plain_boxes` lists what was dropped.
var plain_boxes: Array = []
func _boxes_to_draw(all: Array) -> Array:
	plain_boxes = []
	if OS.get_cmdline_user_args().has("--keep-boxes"):
		return all
	var keep: Array = []
	for b in all:
		var rd: Array = b.get("roads", [])
		var plain := false
		if not bool(b.get("signals", false)) and rd.size() >= 3:
			var best_score := -1e18
			var best_route := false
			for i in rd.size():
				var ui := Vector2(float(rd[i]["dx"]), float(rd[i]["dz"])).normalized()
				for j in range(i + 1, rd.size()):
					var uj := Vector2(float(rd[j]["dx"]), float(rd[j]["dz"])).normalized()
					var dp := ui.dot(uj)
					if dp > 0.2:
						continue              # a fork, not one road through (as major_pair)
					var rti := int(rd[i].get("route", 0))
					var rtj := int(rd[j].get("route", 0))
					var score := (float(rd[i].get("rank", 4.0)) + float(rd[j].get("rank", 4.0))) * 100.0 						+ (float(rd[i]["hw"]) + float(rd[j]["hw"])) * 10.0 + (-dp) * 20.0 + (1.0 if (rti != 0 or rtj != 0) else 0.0)
					if score > best_score:
						best_score = score
						best_route = rti != 0 and rtj != 0
			plain = best_route
		if plain:
			plain_boxes.append(b)
		else:
			keep.append(b)
	if not plain_boxes.is_empty():
		var kms := PackedStringArray()
		for b in plain_boxes:
			kms.append("%.2f" % (float(b.get("s", 0.0)) / 1000.0))
		print("Junction boxes: %d drawn as boxes, %d left to the road and its side roads (km %s)" % [keep.size(), plain_boxes.size(), ", ".join(kms)])
	return keep

## The side roads of the plain boxes were built against the box, not the route: their mouths start where the box's
## tarmac edge was (its straight legs on a bend, a chord across a curve), up to 1.1 m beyond the route's own edge
## (Demo Loop km 1.60 / 9.56, New file 1 km 7.12 / 10.62). Drawn without the box, a wedge of verge showed between
## the two and the give-way line stood that far out. Each such mouth is moved onto the route's edge (2 cm inside, so
## the two meshes overlap), column by column, easing back to the side road as built over its first MOUTH_FIT_D m.
## Every other side road outside a drawn box whose first row stops short of the edge by under MOUTH_GAP_MAX (the
## builder's rows start 2-17 cm out) is closed up the same way: a hairline of the verge's earth lip showed across its
## mouth. A side road closed up keeps its paint where it was (its distance from the main road's edge, which places the
## give-way line, goes down by what each vertex moved): carried with the vertices, the line took each column's own
## step and came out jagged (Sample Peak Loop km 3.49: gaps of 1-18 cm across one mouth). The plain boxes' give-way
## lines do move with their mouths, onto the edge. Returns how many side roads moved.
const MOUTH_FIT_D := 4.0
const MOUTH_GAP_MAX := 0.3
func _fit_plain_mouths() -> int:
	if junction_verts.is_empty() or route_n < 3:
		return 0
	var st := junction_stride
	var cols := junction_cols
	var jobs := []      # [arm index, route window from, to, largest gap moved, smallest gap moved, plain box's]
	var seen := {}
	for bx in plain_boxes:
		var bs := float(bx.get("s", 0.0))
		var br := float(bx.get("r", 12.0))
		var i0 := clampi(int((bs - br - 12.0) / spacing), 0, route_n - 2)
		var i1 := clampi(int((bs + br + 12.0) / spacing) + 1, i0 + 1, route_n - 1)
		for rd in bx.get("roads", []):
			var ai := int(rd.get("arm", -1))
			if ai >= 0 and ai < junction_arms.size() and not seen.has(ai):
				seen[ai] = true
				jobs.append([ai, i0, i1, 1.6, 0.08, true])
	var boxed := {}
	for bx in junction_boxes:
		for rd in bx.get("roads", []):
			boxed[int(rd.get("arm", -1))] = true
	for ai in junction_arms.size():
		if seen.has(ai) or boxed.has(ai):
			continue
		var ic := int(round(float(junction_arms[ai].get("s", 0.0)) / spacing))
		var i0 := ic - 15
		var i1 := ic + 15
		if not closed:
			i0 = clampi(i0, 0, route_n - 2)
			i1 = clampi(i1, i0 + 1, route_n - 1)
		jobs.append([ai, i0, i1, MOUTH_GAP_MAX, 0.0, false])
	var moved := 0
	var worst := 0.0
	var closed_up := 0
	for jb in jobs:
		var arm: Dictionary = junction_arms[int(jb[0])]
		var o := int(arm["offset"])
		var rows := int(arm["rows"])
		if rows < 3 or (o + rows * cols) * st > junction_verts.size():
			continue
		var shift := PackedVector2Array()
		var any := false
		for c in cols:
			var b := (o + c) * st
			var e := _edge_gap(Vector2(junction_verts[b], junction_verts[b + 2]), int(jb[1]), int(jb[2]))
			if e.x > float(jb[4]) and e.x < float(jb[3]):
				shift.append(-Vector2(e.y, e.z) * (e.x + 0.02))
				if jb[5]:
					worst = maxf(worst, e.x)
				any = true
			else:
				shift.append(Vector2.ZERO)
		if not any:
			continue
		if jb[5]:
			moved += 1
		else:
			closed_up += 1
		for r in rows:
			var near := false
			for c in cols:
				var b := (o + r * cols + c) * st
				var f := 1.0 - smoothstep(0.0, MOUTH_FIT_D, junction_verts[b + 5])
				if f <= 0.0 or shift[c] == Vector2.ZERO:
					continue
				near = true
				junction_verts[b] += shift[c].x * f
				junction_verts[b + 2] += shift[c].y * f
				if not jb[5]:
					junction_verts[b + 5] -= shift[c].length() * f      # its paint stays put (see above)
			if not near and r > 0:
				break
	if moved + closed_up > 0:
		print("Side-road mouths fitted to the route's edge: %d (up to %.2f m); %d more closed up (gaps under %.2f m)" % [
			moved, worst, closed_up, MOUTH_GAP_MAX])
	return moved + closed_up

## How far p lies beyond the route's edge between samples i0 and i1 (negative = on the tarmac), the outward
## direction there and the route's height at that point: Vector4(gap, out.x, out.y, height). i0 / i1 may run past
## the ends of a loop (they wrap).
func _edge_gap(p: Vector2, i0: int, i1: int) -> Vector4:
	var best := 1e18
	var out := Vector4(-1e9, 0.0, 0.0, 0.0)
	for i in range(i0, i1):
		var ia := _ridx(i) * ROUTE_STRIDE
		var ib := _ridx(i + 1) * ROUTE_STRIDE
		var a := Vector2(route[ia], route[ia + 2])
		var c := Vector2(route[ib], route[ib + 2])
		var seg := c - a
		var ln := seg.length()
		if ln < 1e-4:
			continue
		var t := clampf((p - a).dot(seg) / (ln * ln), 0.0, 1.0)
		var q := a + seg * t
		var d := p.distance_to(q)
		if d < best:
			best = d
			var f := seg / ln
			var rgt := Vector2(-f.y, f.x)
			var u := (p - q).dot(rgt)
			var hw := lerpf(route[ia + 4], route[ib + 4], t)
			var n := rgt * (1.0 if u >= 0.0 else -1.0)
			out = Vector4(absf(u) - hw, n.x, n.y, lerpf(route[ia + 1], route[ib + 1], t))
	return out

## Every side road's surface near its mouth stays VERGE_LIFT above the main road's grass verge (road.gd _chunk's
## PROFILE, Road.verge_y: level with the tarmac edge, 1.5 cm down at 0.22 m, 4 cm at 1.5 m, then down into the
## ground by 2.3 m; grass banks are never drawn on side roads, falling verges only lower it). Where a side road dipped
## under it the verge showed through as a brown band across the mouth: the plain boxes' side roads once their
## mouths were moved onto the edge (_fit_plain_mouths kept their heights, which suited their old place further out:
## New file 1 km 7.12 / 10.62), and side roads falling away from the road, up to 4 cm under it about 1.5 m out
## (Sample Peak Loop km 4.41 / 9.62 / 10.05, New file 1 km 8.44). A lifted side road eases back to its own level at
## LIFT_FADE per metre further out; its skirt columns go up with its edges. The side roads of drawn boxes are left
## alone (the box covers their mouths and takes heights from them). Returns how many side roads were lifted.
## --no-mouth-lift (testing) leaves them as built.
const VERGE_LIFT := 0.006
const LIFT_FADE := 0.02
const VERGE_RIDGE := 1.5     # the verge's outer flat column: past it the verge turns steeply down
func _lift_mouths() -> int:
	if junction_verts.is_empty() or route_n < 3 or OS.get_cmdline_user_args().has("--no-mouth-lift"):
		return 0
	var st := junction_stride
	var cols := junction_cols
	var boxed := {}
	for bx in junction_boxes:
		for rd in bx.get("roads", []):
			boxed[int(rd.get("arm", -1))] = true
	var lifted := 0
	var big := PackedStringArray()
	var worst := 0.0
	var worst_s := 0.0
	for ai in junction_arms.size():
		if boxed.has(ai):
			continue
		var arm: Dictionary = junction_arms[ai]
		var o := int(arm["offset"])
		var rows := int(arm["rows"])
		if rows < 2 or cols < 3 or (o + rows * cols) * st > junction_verts.size():
			continue
		var ic := int(round(float(arm.get("s", 0.0)) / spacing))
		var i0 := ic - 15
		var i1 := ic + 15
		if not closed:
			i0 = clampi(i0, 0, route_n - 2)
			i1 = clampi(i1, i0 + 1, route_n - 1)
		var top := 0.0
		for c in range(1, cols - 1):
			var sc := -1          # the skirt column beside an edge column
			if c == 1:
				sc = 0
			elif c == cols - 2:
				sc = cols - 1
			var carry := 0.0
			var prev_b := -1
			var prev_dm := 0.0
			var prev_e := 0.0
			var prev_y := 0.0
			var prev_h := 0.0
			var prev_lift := 0.0
			for r in rows:
				var b := (o + r * cols + c) * st
				var dm: float = junction_verts[b + 5]
				if dm >= 3.0 and carry <= 0.0:
					break
				var g := _edge_gap(Vector2(junction_verts[b], junction_verts[b + 2]), i0, i1)
				var y: float = junction_verts[b + 1]
				var need := 0.0
				if g.x > -0.05 and g.x < 2.3:
					need = g.w + _verge_drop(g.x) + VERGE_LIFT - y
				var lift := maxf(maxf(need, 0.0), carry - LIFT_FADE * maxf(dm - prev_dm, 0.0))
				# the side road runs straight from row to row: two rows either side of the verge's ridge can each clear
				# it while the line between them dips under it there; then both rows go up by the shortfall
				if prev_b >= 0 and (prev_e - VERGE_RIDGE) * (g.x - VERGE_RIDGE) < 0.0:
					var t := (VERGE_RIDGE - prev_e) / (g.x - prev_e)
					var under := lerpf(prev_h, g.w, t) + _verge_drop(VERGE_RIDGE) + VERGE_LIFT - lerpf(prev_y, y + lift, t)
					if under > 0.0:
						junction_verts[prev_b + 1] += under
						if sc >= 0:
							junction_verts[prev_b + (sc - c) * st + 1] += under
						top = maxf(top, prev_lift + under)
						lift += under
				if lift > 0.0:
					junction_verts[b + 1] = y + lift
					if sc >= 0:
						junction_verts[b + (sc - c) * st + 1] += lift
					top = maxf(top, lift)
				carry = lift
				prev_b = b
				prev_dm = dm
				prev_e = g.x
				prev_y = y + lift
				prev_h = g.w
				prev_lift = lift
		if top > 0.0005:
			lifted += 1
			if top > 0.01:
				big.append("km %.2f %.1f cm" % [float(arm.get("s", 0.0)) / 1000.0, top * 100.0])
			if top > worst:
				worst = top
				worst_s = float(arm.get("s", 0.0))
	if lifted > 0:
		print("Side-road mouths lifted over the main road's verge: %d (up to %.1f cm, km %.2f); over 1 cm: %s" % [lifted,
			worst * 100.0, worst_s / 1000.0, ", ".join(big) if not big.is_empty() else "none"])
	return lifted

## The main road's grass verge e metres beyond its edge, relative to the route's height (road.gd _chunk PROFILE).
static func _verge_drop(e: float) -> float:
	if e <= 0.0:
		return 0.0
	if e < 0.22:
		return -0.015 * e / 0.22
	if e < 1.5:
		return lerpf(-0.015, -0.04, (e - 0.22) / 1.28)
	return lerpf(-0.04, -0.32, minf((e - 1.5) / 0.8, 1.0))

static func _rank_to_class(rk: float, hw: float) -> int:
	if hw < 2.45 or rk <= 2.0:
		return ROAD_LANE
	if rk >= 7.0:
		return ROAD_MAIN_A
	if rk >= 6.0:
		return ROAD_MAIN_B
	if rk >= 5.0:
		return ROAD_LOCAL
	return ROAD_RESIDENTIAL

func _prepare_road_classes() -> void:
	_road_class = PackedByteArray()
	_road_class.resize(route_n)
	if not road_ranks.is_empty():
		var ri := 0
		for i in route_n:
			var sv := float(route[i * ROUTE_STRIDE + 7])
			var hw := float(route[i * ROUTE_STRIDE + 4])
			while ri + 1 < road_ranks.size() and float(road_ranks[ri + 1][0]) <= sv:
				ri += 1
			_road_class[i] = _rank_to_class(float(road_ranks[ri][1]), hw)
		return
	# Fallback for worlds built before road_ranks: infer from streetnames.json + half_width.
	var sn_runs: Array = []
	var sn_path := dir.path_join("streetnames.json")
	if FileAccess.file_exists(sn_path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(sn_path))
		if typeof(parsed) == TYPE_DICTIONARY and parsed.has("runs"):
			sn_runs = parsed["runs"]
	var res_words := ["Avenue", "Close", "Drive", "Way", "Crescent", "Court", "Gardens", "Grove", "Place", "Walk", "Mews"]
	# Precompute one consistent class per streetnames.json run (using its midpoint hw so
	# Gaussian-blurred widths near junctions don't flip a residential street to local/main).
	var run_cls: Array = []
	for rn in sn_runs:
		var s0 := float(rn[0])
		var s1 := float(rn[1])
		var nm := str(rn[2])
		var mid_i := clampi(int(round(((s0 + s1) * 0.5) / maxf(spacing, 0.1))), 0, route_n - 1)
		var mhw := float(route[mid_i * ROUTE_STRIDE + 4])
		var rc := ROAD_LOCAL
		if mhw < 2.45:
			rc = ROAD_LANE
		elif nm.contains("· A") or nm.contains("· M") or mhw >= 3.85:
			rc = ROAD_MAIN_A
		elif nm.contains("· B") or mhw >= 3.45:
			rc = ROAD_MAIN_B
		else:
			var is_res := mhw <= 3.05
			if not is_res and nm != "":
				for w in res_words:
					if nm.ends_with(w) or nm.contains(" " + w + " "):
						is_res = true
						break
			rc = ROAD_RESIDENTIAL if is_res else ROAD_LOCAL
		run_cls.append(rc)
	var si := 0
	for i in route_n:
		var sv := float(route[i * ROUTE_STRIDE + 7])
		var hw := float(route[i * ROUTE_STRIDE + 4])
		while si < sn_runs.size() and float(sn_runs[si][1]) < sv:
			si += 1
		if si < sn_runs.size() and sv >= float(sn_runs[si][0]) and sv <= float(sn_runs[si][1]):
			_road_class[i] = ROAD_LANE if hw < 2.45 else int(run_cls[si])
		else:
			_road_class[i] = ROAD_LANE if hw < 2.45 else (ROAD_MAIN_A if hw >= 3.85 else (ROAD_MAIN_B if hw >= 3.45 else (ROAD_RESIDENTIAL if hw <= 3.05 else ROAD_LOCAL)))

## Road hierarchy class at route distance s (ROAD_LANE .. ROAD_MAIN_A).
## The route's map road class at s (builder junctions.ROAD_RANK: 8 trunk, 7 primary = A-roads, 6 B-road,
## 5 tertiary, 4 unclassified, 3 residential ...), or -1 when the world has no road_ranks (tools/add_road_ranks.py).
func route_rank_at(s: float) -> float:
	if road_ranks.is_empty():
		return -1.0
	if closed:
		s = fposmod(s, length)
	else:
		s = clampf(s, 0.0, length)
	var lo := 0
	var hi := road_ranks.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if float(road_ranks[mid][0]) <= s:
			lo = mid
		else:
			hi = mid - 1
	return float(road_ranks[lo][1])

const ROAD_RANK := {"motorway": 9, "motorway_link": 8, "trunk": 8, "trunk_link": 7, "primary": 7, "primary_link": 6,
	"secondary": 6, "secondary_link": 5, "tertiary": 5, "tertiary_link": 4, "unclassified": 4, "road": 4,
	"residential": 3, "living_street": 2, "service": 1, "track": 0}

## Who gives way where a side road meets the route at an ordinary junction (owner, 2 Dec 2026: follow the
## REAL road priority, not "the route is always the main road"). The two highest-ranking of the three roads
## there - the route before the junction, the route after it, the side road - are the through road; a tie
## goes to the route carrying straight on. {"arm_gives": the side road gives way, "route_gives": 0 = no,
## +1 = the route before the junction (traffic going the way of the route), -1 = the route after it
## (traffic coming back towards the junction)}. Junction boxes and roundabouts decide for themselves.
func arm_priority(arm: Dictionary) -> Dictionary:
	var ra := float(ROAD_RANK.get(str(arm.get("osm", "")), 4))
	var s := float(arm.get("s", 0.0))
	var ri := route_rank_at(s - 25.0)
	var ro := route_rank_at(s + 25.0)
	if str(arm.get("kind", "road")) == "access":
		return {"arm_gives": true, "route_gives": 0}
	if ri < 0.0:
		return {"arm_gives": bool(arm.get("give_way", true)), "route_gives": 0}    # no route classes: the builder's guess
	if ra > minf(ri, ro) and ra >= maxf(ri, ro) and absf(ri - ro) >= 0.5:
		return {"arm_gives": false, "route_gives": 1 if ri < ro else -1}
	return {"arm_gives": true, "route_gives": 0}

func road_class_at(s: float) -> int:
	if _road_class.is_empty():
		return ROAD_LOCAL
	var idx := clampi(int(round(s / maxf(spacing, 0.1))), 0, _road_class.size() - 1)
	return int(_road_class[idx])

# ---------------------------------------------------------------------------- route
## Road width changes eased (owner, 3 Dec 2026: "smooth out transition to single track, ride currently just bashes
## off edge of road"). The builder takes each mapped way's width as it is, so the half width could jump 3.0 -> 1.7 m
## (or 4.0 -> 1.7) between one 2 m sample and the next: a hard step in the ribbon, and the riding line (which keeps to
## its lane) shoved sideways. Here, at load, the WIDE side narrows gradually before the narrow road starts:
## WIDTH_EASE_PER_M metres of road per metre of half-width change (WIDTH_EASE_MIN .. WIDTH_EASE_MAX), smoothstep,
## so the road is never drawn wider than the builder made it (its terrain cut and road ceiling still cover it).
## Left as built: side-road mouths, junction boxes, roundabout lanes, turning loops and bridges (their kerbs, mouths
## and parapets are fitted to the builder's width; a roundabout's lane narrowing is meant). Every road surface,
## pavement and the riding line read the eased width. --no-width-ease turns it off.
const WIDTH_EASE_PER_M := 18.0
const WIDTH_EASE_MIN := 16.0
const WIDTH_EASE_MAX := 48.0
const WIDTH_EASE_FADE := 16.0   # m over which the easing fades out next to a kept stretch

func _ease_widths() -> void:
	if OS.get_cmdline_user_args().has("--no-width-ease"):
		return
	var n := route_n
	var sp := maxf(spacing, 0.1)
	var hw0 := PackedFloat32Array()
	hw0.resize(n)
	for k in n:
		hw0[k] = route[k * ROUTE_STRIDE + 4]
	# samples that keep the builder's width
	var fixed := PackedByteArray()
	fixed.resize(n)
	var spans: Array = []   # [s0, s1]
	for arm in junction_arms:
		var as_: float = float(arm.get("s", -1e9))
		var ah: float = float(arm.get("hw", 3.0)) + 4.0   # the mouth: the side road's width plus its kerbs
		spans.append([as_ - ah, as_ + ah])
	for bx in junction_boxes + plain_boxes:    # plain ones too: their side roads' mouths are fitted to the builder's width
		var bs: float = float(bx.get("s", -1e9))
		var br: float = float(bx.get("r", 12.0)) + 4.0
		spans.append([bs - br, bs + br])
	for rb in roundabouts:
		for ps in rb.get("passes", []):
			if ps is Array and ps.size() >= 4:
				spans.append([float(ps[2]) - 5.0, float(ps[3]) + 5.0])
	for ta in turnarounds:
		spans.append([float(ta.get("s0", 0.0)) - 12.0, float(ta.get("s1", 0.0)) + 12.0])
	for br2 in bridges:
		spans.append([float(br2.get("s0", 0.0)) - 6.0, float(br2.get("s1", 0.0)) + 6.0])
	for sp2 in spans:
		var k0 := floori(float(sp2[0]) / sp)
		var k1 := ceili(float(sp2[1]) / sp)
		for k in range(k0, k1 + 1):
			fixed[_ridx(k)] = 1
	# only samples near a change in width need a look
	var reach := ceili(WIDTH_EASE_MAX / sp)
	var near := _near_width_steps(hw0, reach)
	# distance (samples) to the nearest kept sample: the easing fades out towards it over WIDTH_EASE_FADE, so
	# an eased sample never ends up narrower than the kept one beside it (a new step at the zone's edge)
	var fade_n := ceili(WIDTH_EASE_FADE / sp)
	var to_fixed := PackedInt32Array()
	to_fixed.resize(n)
	to_fixed.fill(fade_n + 1)
	var fixed_w := PackedFloat32Array()   # the width of that kept sample
	fixed_w.resize(n)
	for k in n:
		if fixed[k] == 1:
			for d in range(-fade_n, fade_n + 1):
				var j := k + d
				if closed:
					j = posmod(j, n - 1)
				elif j < 0 or j >= n:
					continue
				if absi(d) < to_fixed[j]:
					to_fixed[j] = absi(d)
					fixed_w[j] = hw0[k]
	var changed := 0
	var steps := 0
	for k in n:
		if fixed[k] == 1 or near[k] == 0:
			continue
		var w := hw0[k]
		var best := _eased_width(hw0, k, reach)
		if to_fixed[k] <= fade_n and fixed_w[k] > best + 0.01:   # (a narrower kept stretch needs no fade)
			var f := float(to_fixed[k]) / float(fade_n + 1)
			best = w + (best - w) * f * f * (3.0 - 2.0 * f)
		if best < w - 0.001:
			route[k * ROUTE_STRIDE + 4] = best
			changed += 1
	for k in n - 1:
		if absf(hw0[k + 1] - hw0[k]) > 0.3 and fixed[k] == 0:
			steps += 1
	if changed > 0:
		print("Road widths: %d steps eased (%d samples narrowed gradually; side-road mouths, boxes, roundabouts, bridges kept)" % [steps, changed])

## Samples within `reach` of a change in the half width hw0 (1 = worth a look in _eased_width).
func _near_width_steps(hw0: PackedFloat32Array, reach: int) -> PackedByteArray:
	var n := hw0.size()
	var near := PackedByteArray()
	near.resize(n)
	for k in n - 1:
		if absf(hw0[k + 1] - hw0[k]) > 0.02:
			for d in range(-reach, reach + 2):
				near[_ridx(k + d)] = 1
	return near

## Half width at sample k with every narrower sample within `reach` eased into: the wide side narrows towards it over
## WIDTH_EASE_PER_M metres of road per metre of half-width change (WIDTH_EASE_MIN .. MAX), smoothstep. Never more than hw0[k].
func _eased_width(hw0: PackedFloat32Array, k: int, reach: int) -> float:
	var n := hw0.size()
	var sp := maxf(spacing, 0.1)
	var w := hw0[k]
	var best := w
	for d in range(1, reach + 1):
		for sgn in 2:
			var j := k + d if sgn == 0 else k - d
			if closed:
				j = posmod(j, n - 1)
			elif j < 0 or j >= n:
				continue
			var wj := hw0[j]
			if wj < w - 0.01:
				var ln := clampf((w - wj) * WIDTH_EASE_PER_M, WIDTH_EASE_MIN, WIDTH_EASE_MAX)
				var dist := d * sp
				if dist < ln:
					var t := dist / ln
					best = minf(best, wj + (w - wj) * t * t * (3.0 - 2.0 * t))
	return best

func _ri(i: int, k: int) -> float:
	return route[i * ROUTE_STRIDE + k]

## Route sample index k, wrapped round a closed loop (its last sample is the same place as the
## first: s = length is s = 0) or clamped to the ends.
func _ridx(k: int) -> int:
	if closed:
		return posmod(k, route_n - 1)
	return clampi(k, 0, route_n - 1)

## Smoothed heading at sample k, continued past the ends (adding whole turns round a loop).
func _head_ext(k: int) -> float:
	if closed:
		var u := route_n - 1
		var q := floori(float(k) / u)
		return _head[k - q * u] + q * _turn
	return _head[clampi(k, 0, route_n - 1)]

## Heading and curvature per sample, smoothed, so the rider, camera, lean, steering and corner
## speed change continuously. Read straight off the 2 m samples they stepped at every sample, which
## made cornering judder. Angles (not direction vectors) are smoothed so that even a dead-end
## reversal turns round smoothly instead of flipping.
func _prepare_route() -> void:
	var n := route_n
	var raw := PackedFloat32Array()
	raw.resize(n)
	var prev := 0.0
	for k in n:
		var a := _ridx(k - 1)
		var b := _ridx(k + 1)
		var dx := _ri(b, 0) - _ri(a, 0)
		var dz := _ri(b, 2) - _ri(a, 2)
		var h := prev if dx * dx + dz * dz < 1e-8 else atan2(dx, -dz)
		if k > 0:
			h = prev + wrapf(h - prev, -PI, PI)
		raw[k] = h
		prev = h
	_turn = roundf((raw[n - 1] - raw[0]) / TAU) * TAU if closed else 0.0
	_head = _smooth(raw, 2.0, 6, _turn)
	_lw = _line_widths()
	_rw = _ring_weights()
	prepare_line(lane_side)   # the line the rider follows, and its curvature (_kappa)

## The riding line: the path the rider takes inside their lane (side -1 = left, +1 = right), and
## its heading and curvature. The lane's middle is relaxed like a string that may move LINE_ROOM
## either way (smooth it, pull it back inside the room, repeat): small left-right wiggles in the
## road straighten out and bends are entered and left more gently, as a rider does on the road.
## The physics (corner speed) and the lean read the curvature of this same line. Before, the rider
## was drawn following every wiggle of the road while the physics used a much smoother curve: at
## 50 km/h down a twisty descent the picture turned at 50-65 deg/s with no braking and a lean that
## didn't match (owner, Nov 2026: "turning corners at speed is janky").
## Roundabouts (5 Dec 2026): the line swung sideways at 1.3-1.7 m/s where the route goes onto and off a ring (New file 1
## km 1.01 / 3.20 / 3.27; elsewhere it stays under ~0.9). Two causes: (1) the lane's middle is LANE x half width, and a
## ring keeps the builder's width (5.5 m on the ring, 2.3-3.0 m on the single lane in), so the middle jumped 0.6 m between
## two samples; (2) the string cut the entry's left kink on the outside of its room, then the ring on the inside of it, a
## 1.2-1.4 m swing in ~12 m. Now the line keeps to its own half width (_line_widths: every widening eased the way
## _ease_widths eases the road, with nothing kept, so never wider than the road) and near a roundabout (_ring_weights)
## its room both ways shrinks to RING_ROOM. Offline at 10 m/s: New file 1 rings 0.67-1.73 -> 0.37-0.78 m/s, Demo Loop
## 1.03-1.33 -> 0.38-0.55, turn rates the same or lower. --no-line-ease gives the old line.
func prepare_line(side: float) -> void:
	lane_side = side
	var n := route_n
	if _lw.size() != n:
		_lw = _line_widths()
	if _rw.size() != n:
		_rw = _ring_weights()
	var bx := PackedFloat64Array()   # the lane's middle
	var bz := PackedFloat64Array()
	var nx := PackedFloat64Array()   # unit vector to the right of travel
	var nz := PackedFloat64Array()
	var room := PackedFloat64Array()     # how far the line may move outwards from the lane's middle
	var room_in := PackedFloat64Array()  # ... and towards the centre line (only as far as LINE_CENTRE_GAP from it)
	var off := PackedFloat64Array()
	bx.resize(n)
	bz.resize(n)
	nx.resize(n)
	nz.resize(n)
	room.resize(n)
	room_in.resize(n)
	off.resize(n)
	for k in n:
		var h := _head[k]
		var hw := _lw[k]
		nx[k] = cos(h)
		nz[k] = sin(h)
		bx[k] = _ri(k, 0) + nx[k] * side * LANE * hw
		bz[k] = _ri(k, 2) + nz[k] * side * LANE * hw
		var r0 := clampf(0.33 * hw, 0.0, LINE_ROOM)
		var ro0 := minf(r0, maxf((1.0 - LANE) * hw - LINE_KERB_GAP, 0.0))
		var ri0 := minf(r0, maxf(LANE * hw - LINE_CENTRE_GAP, 0.0))
		room[k] = lerpf(ro0, minf(ro0, RING_ROOM), _rw[k])
		room_in[k] = lerpf(ri0, minf(ri0, RING_ROOM), _rw[k])
		off[k] = 0.0
	var px := PackedFloat64Array()
	var pz := PackedFloat64Array()
	px.resize(n)
	pz.resize(n)
	for _pass in LINE_PASSES:
		for k in n:
			px[k] = bx[k] + nx[k] * off[k]
			pz[k] = bz[k] + nz[k] * off[k]
		var sx := _box(_box(px, LINE_BOX), LINE_BOX)
		var sz := _box(_box(pz, LINE_BOX), LINE_BOX)
		for k in n:
			off[k] = clampf(((sx[k] - bx[k]) * nx[k] + (sz[k] - bz[k]) * nz[k]) * side, -room_in[k], room[k]) * side
	# Round off where the line meets the edge of its room, then build its points.
	var o32 := PackedFloat32Array()
	o32.resize(n)
	for k in n:
		o32[k] = off[k]
	o32 = _smooth(o32, 2.0, 6, 0.0)
	_lx.resize(n)
	_lz.resize(n)
	for k in n:
		_lx[k] = bx[k] + nx[k] * o32[k]
		_lz[k] = bz[k] + nz[k] * o32[k]
	if closed:
		_lx[n - 1] = _lx[0]
		_lz[n - 1] = _lz[0]
	# Heading of the line, and the curvature of exactly that heading (what the picture shows).
	var raw := PackedFloat32Array()
	raw.resize(n)
	var prev := 0.0
	for k in n:
		var a := _ridx(k - 1)
		var b := _ridx(k + 1)
		var dx := _lx[b] - _lx[a]
		var dz := _lz[b] - _lz[a]
		var h := prev if dx * dx + dz * dz < 1e-8 else atan2(dx, -dz)
		if k > 0:
			h = prev + wrapf(h - prev, -PI, PI)
		raw[k] = h
		prev = h
	_lturn = roundf((raw[n - 1] - raw[0]) / TAU) * TAU if closed else 0.0
	_lhead = _smooth(raw, 2.0, 6, _lturn)
	var pad := _padded(_lhead, 1, _lturn)
	var k0 := PackedFloat32Array()
	k0.resize(n)
	for k in n:
		var span := 2.0 * spacing if closed else float(mini(k + 1, n - 1) - maxi(k - 1, 0)) * spacing
		k0[k] = (pad[k + 2] - pad[k]) / maxf(span, spacing)
	_kappa = _smooth(k0, 1.5, 5, 0.0)

## Running mean over +-r samples (wrapped round a loop, else the end values repeated).
func _box(arr: PackedFloat64Array, r: int) -> PackedFloat64Array:
	var n := arr.size()
	var pre := PackedFloat64Array()
	pre.resize(n + 2 * r + 1)
	pre[0] = 0.0
	for j in range(-r, n + r):
		var i := posmod(j, n - 1) if closed else clampi(j, 0, n - 1)
		pre[j + r + 1] = pre[j + r] + arr[i]
	var out := PackedFloat64Array()
	out.resize(n)
	var w := 1.0 / (2 * r + 1)
	for k in n:
		out[k] = (pre[k + 2 * r + 1] - pre[k]) * w
	return out

## The half width the riding line keeps to, per sample: the road's (already eased by _ease_widths) with every widening
## that is left eased the same way, junction boxes, side-road mouths, roundabouts and bridges included (their kept
## widths could step 2.5 m between samples: 3.0 -> 5.5 m onto New file 1's km 3.20 ring). Never wider than the road, so
## the line (at most 0.57 x this from the centre line) stays on the tarmac.
func _line_widths() -> PackedFloat32Array:
	var n := route_n
	var hw0 := PackedFloat32Array()
	hw0.resize(n)
	for k in n:
		hw0[k] = route[k * ROUTE_STRIDE + 4]
	var out := hw0.duplicate()
	if OS.get_cmdline_user_args().has("--no-line-ease"):
		return out
	var reach := ceili(WIDTH_EASE_MAX / maxf(spacing, 0.1))
	var near := _near_width_steps(hw0, reach)
	for k in n:
		if near[k] == 1:
			out[k] = minf(out[k], _eased_width(hw0, k, reach))
	return out

## Per sample: 1 on a ring (route.turnarounds s0..s1) and on the lanes redrawn into and out of a mapped roundabout
## (roundabouts passes a..b), fading to 0 over RING_FADE beyond them (smoothstep). prepare_line shrinks the line's room
## there to RING_ROOM.
func _ring_weights() -> PackedFloat32Array:
	var n := route_n
	var w := PackedFloat32Array()
	w.resize(n)
	if OS.get_cmdline_user_args().has("--no-line-ease"):
		return w
	var spans: Array = []
	for t in turnarounds:
		spans.append([float(t.get("s0", 0.0)), float(t.get("s1", 0.0))])
	for rb in roundabouts:
		for q in rb.get("passes", []):
			if q is Array and q.size() >= 4:
				spans.append([float(q[2]), float(q[3])])
	var sp := maxf(spacing, 0.1)
	for sp2 in spans:
		var a: float = sp2[0]
		var b: float = sp2[1]
		for k in range(floori((a - RING_FADE) / sp), ceili((b + RING_FADE) / sp) + 1):
			if not closed and (k < 0 or k >= n):
				continue
			var f := clampf(1.0 - maxf(a - k * sp, k * sp - b) / RING_FADE, 0.0, 1.0)
			var j := _ridx(k)
			w[j] = maxf(w[j], f * f * (3.0 - 2.0 * f))
	if closed and n > 1:
		w[n - 1] = maxf(w[n - 1], w[0])   # the last sample is the first one again
		w[0] = w[n - 1]
	return w

func _lhead_ext(k: int) -> float:
	if closed:
		var u := route_n - 1
		var q := floori(float(k) / u)
		return _lhead[k - q * u] + q * _lturn
	return _lhead[clampi(k, 0, route_n - 1)]

## The rider's pose at route distance s: on the riding line, heading along it. Height, gradient and
## the rest come from the road as in pose_at (which stays the road's centre line, for everything
## else: ghosts' lanes, signs, the camera corridor).
func ride_pose(s: float) -> Dictionary:
	var pose := pose_at(s)
	if _lx.size() != route_n:
		return pose
	s = clampf(s, 0.0, length)
	var f := s / spacing
	var i := mini(route_n - 2, int(floor(f)))
	var t := f - i
	var ia := _ridx(i - 1)
	var ib := _ridx(i + 2)
	var cp: Vector3 = pose["pos"]
	var h := cubic_interpolate(_lhead_ext(i), _lhead_ext(i + 1), _lhead_ext(i - 1), _lhead_ext(i + 2), t)
	var dir2 := Vector2(sin(h), -cos(h))
	var grade: float = pose["grade"]
	pose["pos"] = Vector3(cubic_interpolate(_lx[i], _lx[i + 1], _lx[ia], _lx[ib], t), cp.y,
		cubic_interpolate(_lz[i], _lz[i + 1], _lz[ia], _lz[ib], t))
	pose["forward"] = Vector3(dir2.x, grade, dir2.y).normalized()
	pose["flat_forward"] = Vector3(dir2.x, 0, dir2.y)
	return pose

## arr with pad extra samples at each end: wrapped round a loop (adding whole turns trn), else the
## end values repeated.
func _padded(arr: PackedFloat32Array, pad: int, trn: float) -> PackedFloat32Array:
	var n := arr.size()
	var out := PackedFloat32Array()
	out.resize(n + 2 * pad)
	for j in range(-pad, n + pad):
		if closed:
			var q := floori(float(j) / (n - 1))
			out[j + pad] = arr[j - q * (n - 1)] + q * trn
		else:
			out[j + pad] = arr[clampi(j, 0, n - 1)]
	return out

## Gaussian smoothing along the route (sigma and radius in samples).
func _smooth(arr: PackedFloat32Array, sigma: float, rad: int, trn: float) -> PackedFloat32Array:
	var w := PackedFloat32Array()
	var tot := 0.0
	for j in range(-rad, rad + 1):
		var g := exp(-0.5 * (j / sigma) * (j / sigma))
		w.append(g)
		tot += g
	var p := _padded(arr, rad, trn)
	var out := PackedFloat32Array()
	out.resize(arr.size())
	var nw := w.size()
	for k in arr.size():
		var acc := 0.0
		for j in nw:
			acc += p[k + j] * w[j]
		out[k] = acc / tot
	return out

## The same place on the FIRST pass of the route, for a route distance on a second pass (the way back
## of an out-and-back, a road ridden twice): x = that distance, y = +1 when the two passes run the
## same way, -1 when they run opposite ways. The road, its pavements, its markings and its side roads
## belong to the first pass; a second pass is the same road again. Anywhere else: (s, 1).
var _first_of := PackedInt32Array()     # per route sample: the first-pass sample at the same place, or -1
func first_pass(s: float) -> Vector2:
	if route_n < 3:
		return Vector2(s, 1.0)
	var i := clampi(int(round(s / spacing)), 0, route_n - 1)
	if _ri(i, 6) < 0.5:
		return Vector2(s, 1.0)
	if _first_of.size() != route_n:
		_first_of.resize(route_n)
		_first_of.fill(-2)       # -2 = not looked for yet
	if _first_of[i] == -2:
		if _road_grid.is_empty():
			_build_road_grid()
		var x := _ri(i, 0)
		var z := _ri(i, 2)
		var best := -1
		var bd := 16.0           # within 4 m
		var cell = _road_grid.get(Vector2i(int(floor(x / ROAD_CELL)), int(floor(z / ROAD_CELL))))
		if cell != null:
			for kk in (cell as Array):
				var k := int(kk)
				if _ri(k, 6) > 0.5:
					continue
				var dd := (_ri(k, 0) - x) * (_ri(k, 0) - x) + (_ri(k, 2) - z) * (_ri(k, 2) - z)
				if dd < bd:
					bd = dd
					best = k
		_first_of[i] = best
	var j := _first_of[i]
	if j < 0:
		return Vector2(s, 1.0)
	var ia := mini(i + 1, route_n - 1)
	var ib := maxi(i - 1, 0)
	var ja := mini(j + 1, route_n - 1)
	var jb := maxi(j - 1, 0)
	var same := (_ri(ia, 0) - _ri(ib, 0)) * (_ri(ja, 0) - _ri(jb, 0)) + (_ri(ia, 2) - _ri(ib, 2)) * (_ri(ja, 2) - _ri(jb, 2))
	var dir := 1.0 if same >= 0.0 else -1.0
	return Vector2(clampf(float(j) * spacing + (s - float(i) * spacing) * dir, 0.0, length), dir)

## Side roads (and the edge-line breaks at their mouths) that a world filed against a second pass of
## the route are moved to the first pass over the same road; a side flips where the two passes run
## opposite ways. Worlds built before 19 Nov 2026 had this on out-and-back routes (the builder took
## whichever pass its nearest-point search happened to find): everything that looks side roads up by
## route distance - pavements stopping at a mouth, grass, street lights, signs - missed them, because
## only the first pass is drawn. Newer worlds are filed on the first pass already.
func _arms_to_first_pass() -> void:
	var moved := 0
	for arm in junction_arms:
		var s := float(arm["s"])
		var fp := first_pass(s)
		if absf(fp.x - s) < 0.01:
			continue
		arm["s"] = fp.x
		if fp.y < 0.0:
			arm["side"] = -int(arm["side"])
		moved += 1
	if moved == 0:
		return
	var out := {"left": [], "right": [], "hazard": []}
	for nm in ["left", "right", "hazard"]:
		for iv in (junction_marks.get(nm, []) as Array):
			var a := float(iv[0])
			var b := float(iv[1])
			var fm := first_pass((a + b) * 0.5)
			var dest: String = nm
			if absf(fm.x - (a + b) * 0.5) > 0.01:
				var a2 := first_pass(a).x
				var b2 := first_pass(b).x
				a = minf(a2, b2)
				b = maxf(a2, b2)
				if fm.y < 0.0 and nm != "hazard":
					dest = "right" if nm == "left" else "left"
			(out[dest] as Array).append([a, b])
	for nm in out:
		(out[nm] as Array).sort_custom(func(p, q): return float(p[0]) < float(q[0]))
	junction_marks = out
	print("Side roads: %d of %d were filed on a second pass of the route; moved to the first" % [moved, junction_arms.size()])

## Outline of every side-road arm (its outer verge columns), for keeping roadside grass off them.
func _prepare_arm_polys() -> void:
	_arm_polys.clear()
	var cols := junction_cols
	var st := junction_stride
	for arm in junction_arms:
		var rows := int(arm["rows"])
		var o := int(arm["offset"])
		if rows < 2 or (o + rows * cols) * st > junction_verts.size():
			continue
		var poly := PackedVector2Array()
		for r in rows:
			var b := (o + r * cols) * st
			poly.append(Vector2(junction_verts[b], junction_verts[b + 2]))
		for r in range(rows - 1, -1, -1):
			var b := (o + r * cols + cols - 1) * st
			poly.append(Vector2(junction_verts[b], junction_verts[b + 2]))
		var rect := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			rect = rect.expand(p)
		_arm_polys.append({"s": float(arm["s"]), "rect": rect.grow(0.5), "poly": poly,
			"bridged": not (arm.get("bridges", []) as Array).is_empty()})      # (V-014: a stream under it is not culverted)

## Arm footprints whose junction lies within reach of the route stretch s0..s1.
func arms_between(s0: float, s1: float) -> Array:
	var out: Array = []
	for a in _arm_polys:
		var s: float = a["s"]
		if s > s0 - 130.0 and s < s1 + 130.0:
			out.append(a)
		elif closed and (s + length > s0 - 130.0 and s + length < s1 + 130.0 or s - length > s0 - 130.0 and s - length < s1 + 130.0):
			out.append(a)      # across a loop's lap line (a side road just past the start, seen from the end)
	return out

## True where one of these side roads (from arms_between) covers the ground at x, z.
func on_arms(arms: Array, x: float, z: float) -> bool:
	var p := Vector2(x, z)
	for a in arms:
		if (a["rect"] as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, a["poly"]):
			return true
	return false

## Town pavement on this side of the road at s? (town zone, not a repeated pass, not on a bridge,
## not across a side road's mouth). Pavements (road.gd) and street lights (furniture.gd) use it.
const PAVE_W := 2.0     # pavement width behind the kerb (m); the builder's house frontages stand behind
const KERB_H := 0.12    # kerb height (m)
func pavement_at(s: float, side: float) -> bool:
	if on_bridge(s) or in_turnaround(s) or in_flare(s):
		return false
	if zone_at(s, side) != ZONE_TOWN:
		# Village approach: a footway on one side only for the last few tens of metres.
		var fw := false
		for f in footways:
			if float(f[2]) == side and float(f[0]) <= s and s <= float(f[1]):
				fw = true
				break
		if not fw:
			return false
	var f := clampf(s, 0.0, length) / spacing
	var i := mini(route_n - 1, int(round(f)))
	if _ri(i, 6) > 0.5:
		return false
	if _arm_polys.is_empty():
		return true
	var pose := pose_at(s)
	var flat: Vector3 = pose["flat_forward"]
	var hw: float = pose["half_width"]
	var r: Vector3 = flat.cross(Vector3.UP) * side
	var arms := arms_between(s - 8.0, s + 8.0)
	# Across the whole depth (kerb, any grass verge, the footway's back edge), with 0.6 m to spare
	# along the road: a verge makes the pavement up to 5 m deep, and testing 1 m out only let its
	# back run onto a side road leaving at a slant (owner: "check where verges meet side roads").
	var depth := 1.0 + verge_at(s, side) + PAVE_W
	for o in [0.3, 1.0, depth * 0.5, depth - 0.2]:
		for ds in [-1.0, -0.5, 0.0, 0.5, 1.0]:   # samples are 2 m apart: +-1 m leaves no gap between them
			var p: Vector3 = pose["pos"] + r * (hw + float(o)) + flat * float(ds)
			if on_arms(arms, p.x, p.z):
				return false
	return true

## Is s on a turning loop (the mini roundabout at each end of a single-line route), or within
## `pad` metres of one? Pavements, street lights and roadside props keep off them.
func in_turnaround(s: float, pad := 8.0) -> bool:
	for t in turnarounds:
		if s >= float(t["s0"]) - pad and s <= float(t["s1"]) + pad:
			return true
	return false

## Within the stretch of road that was redrawn for a mapped roundabout (the lanes in, the ring, the lanes out)?
func in_roundabout_stretch(s: float, pad := 2.0) -> bool:
	for rb in roundabouts:
		for q in rb["passes"]:
			if s >= float(q[2]) - pad and s <= float(q[3]) + pad:
				return true
	return false

func on_island(x: float, z: float) -> bool:
	var p := Vector2(x, z)
	for isl in islands:
		if (isl["rect"] as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, isl["poly"]):
			return true
	for isl in bays:
		if (isl["rect"] as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, isl["poly"]):
			return true
	return false

## The lanes into and out of a roundabout (between where the route was redrawn for it and its ring)?
## On an out-and-back route the way in and the way out are two lanes side by side there: no pavements,
## street lights, drains or other roadside things go between them.
func in_flare(s: float) -> bool:
	for rb in roundabouts:
		for q in rb["passes"]:
			if (s >= float(q[2]) and s < float(q[0])) or (s > float(q[1]) and s <= float(q[3])):
				return true
	return false

## The mapped roundabout this pass over a ring ({s0, s1}) belongs to, or {}.
func roundabout_of(t: Dictionary) -> Dictionary:
	for rb in roundabouts:
		for q in rb["passes"]:
			if absf(float(q[0]) - float(t["s0"])) < 1.5:
				return rb
	return {}

## Every ring to dress, once each: [{c: centre at road height, r: radius to the road's centre line,
## hw: half width, passes: [{s0, s1, a, b}], mapped: bool}]. A mapped roundabout is one ring however
## many times the route goes over it; a turning loop is a ring with one pass.
func rings() -> Array:
	var out: Array = []
	var seen := {}
	for t in turnarounds:
		var rb := roundabout_of(t)
		if rb.is_empty():
			var circ := turn_circle(t)
			out.append({"c": circ["c"], "r": circ["r"], "hw": circ["hw"], "mapped": false,
				"passes": [{"s0": float(t["s0"]), "s1": float(t["s1"]), "a": float(t["s0"]), "b": float(t["s1"])}]})
			continue
		var key := roundabouts.find(rb)
		if seen.has(key):
			continue
		seen[key] = true
		var circ := turn_circle(t)
		var ps: Array = []
		for q in rb["passes"]:
			ps.append({"s0": float(q[0]), "s1": float(q[1]), "a": float(q[2]), "b": float(q[3])})
		out.append({"c": circ["c"], "r": circ["r"], "hw": circ["hw"], "mapped": true, "passes": ps})
	return out

## The circle a turning loop swings round: {"c": its centre at road height, "r": radius to the
## road's centre line, "hw": the road's half width there}. From three points on the loop's long arc;
## for a mapped roundabout, the ring itself (a pass that only clips the ring fits any circle).
func turn_circle(t: Dictionary) -> Dictionary:
	var s0 := float(t["s0"])
	var s1 := float(t["s1"])
	var rb := roundabout_of(t)
	if not rb.is_empty():
		var pm: Dictionary = pose_at(lerpf(s0, s1, 0.5))
		return {"c": Vector3(float(rb["x"]), (pm["pos"] as Vector3).y, float(rb["z"])), "r": float(rb["r"]),
			"hw": maxf(float(pm["half_width"]), 3.0)}
	var pa: Dictionary = pose_at(lerpf(s0, s1, 0.3))
	var pb: Dictionary = pose_at(lerpf(s0, s1, 0.5))
	var pc: Dictionary = pose_at(lerpf(s0, s1, 0.7))
	var a := Vector2((pa["pos"] as Vector3).x, (pa["pos"] as Vector3).z)
	var b := Vector2((pb["pos"] as Vector3).x, (pb["pos"] as Vector3).z)
	var c := Vector2((pc["pos"] as Vector3).x, (pc["pos"] as Vector3).z)
	var d := 2.0 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y))
	var mid := (a + b + c) / 3.0
	if absf(d) > 1e-6:
		mid = Vector2(
			(a.length_squared() * (b.y - c.y) + b.length_squared() * (c.y - a.y) + c.length_squared() * (a.y - b.y)) / d,
			(a.length_squared() * (c.x - b.x) + b.length_squared() * (a.x - c.x) + c.length_squared() * (b.x - a.x)) / d)
	return {"c": Vector3(mid.x, (pb["pos"] as Vector3).y, mid.y), "r": mid.distance_to(b), "hw": float(pb["half_width"])}

## Is this point (world x / z) on the route's road (any pass of it, including the far side of a
## bend or a turning loop), or within `margin` metres of its edge? Verge grass and plants use it,
## so nothing ever grows on the tarmac. Route samples are looked up in a grid of ROAD_CELL squares.
const ROAD_CELL := 8.0
func on_road(x: float, z: float, margin := 0.3) -> bool:
	if _road_grid.is_empty():
		_build_road_grid()
	var cell = _road_grid.get(Vector2i(int(floor(x / ROAD_CELL)), int(floor(z / ROAD_CELL))))
	if cell == null:
		return false
	for i in (cell as Array):
		var b: int = int(i) * ROUTE_STRIDE
		var dx := route[b] - x
		var dz := route[b + 2] - z
		var reach := route[b + 4] + margin + 0.2      # + 0.2: samples are 2 m apart along the road
		if dx * dx + dz * dz < reach * reach:
			return true
	return false

## The route sample nearest (x, z) among those whose road comes within ~3 m of it, or -1.
## Single track (owner, 10 Dec 2026: "single track shouldnt have any normal road furnitire... cones/camera..etc",
## "maybe the odd bench"): a path, cycle track or single-track lane, narrower than a two-lane road.
const SINGLE_TRACK_HW := 2.3

func single_track(s: float) -> bool:
	return float(pose_at(s)["half_width"]) < SINGLE_TRACK_HW

func single_track_xz(x: float, z: float) -> bool:
	var i := nearest_sample(x, z)
	return i >= 0 and single_track(float(i) * spacing)

func nearest_sample(x: float, z: float) -> int:
	if _road_grid.is_empty():
		_build_road_grid()
	var cell = _road_grid.get(Vector2i(int(floor(x / ROAD_CELL)), int(floor(z / ROAD_CELL))))
	if cell == null:
		return -1
	var best := -1
	var bd := 1e18
	for i in (cell as Array):
		var b: int = int(i) * ROUTE_STRIDE
		var d := (route[b] - x) * (route[b] - x) + (route[b + 2] - z) * (route[b + 2] - z)
		if d < bd:
			bd = d
			best = int(i)
	return best

func _build_road_grid() -> void:
	for i in route_n:
		var b := i * ROUTE_STRIDE
		var reach := route[b + 4] + 3.2               # covers any margin up to 3 m
		var x0 := int(floor((route[b] - reach) / ROAD_CELL))
		var x1 := int(floor((route[b] + reach) / ROAD_CELL))
		var z0 := int(floor((route[b + 2] - reach) / ROAD_CELL))
		var z1 := int(floor((route[b + 2] + reach) / ROAD_CELL))
		for cx in range(x0, x1 + 1):
			for cz in range(z0, z1 + 1):
				var key := Vector2i(cx, cz)
				if not _road_grid.has(key):
					_road_grid[key] = []
				(_road_grid[key] as Array).append(i)

## Is this point (world x / z) on a turning loop's road or on its island? Verge grass and plants
## keep off: on so tight a loop, the grass meant for the far side of one stretch of road would
## otherwise land on the road opposite.
func on_turnaround(x: float, z: float, margin := 0.6) -> bool:
	if turnarounds.is_empty():
		return false
	if _turn_shapes.is_empty():
		for t in turnarounds:
			var circ := turn_circle(t)
			var c3: Vector3 = circ["c"]
			var pts := PackedVector2Array()
			var q := float(t["s0"]) - 2.0
			while q <= float(t["s1"]) + 2.0:
				var pp: Vector3 = pose_at(clampf(q, 0.0, length))["pos"]
				pts.append(Vector2(pp.x, pp.z))
				q += 1.5
			_turn_shapes.append({"c": Vector2(c3.x, c3.z), "r": float(circ["r"]), "hw": float(circ["hw"]), "pts": pts})
	var p := Vector2(x, z)
	for sh in _turn_shapes:
		var r: float = sh["r"]
		var hw: float = sh["hw"]
		var d := p.distance_to(sh["c"])
		if d > 1.74 * r + hw + 2.0:
			continue                       # nowhere near this loop
		if d < r + hw + margin:
			return true                    # the ring of road, and the island inside it
		for pt in (sh["pts"] as PackedVector2Array):
			if p.distance_to(pt) < hw + margin:
				return true                # the short arcs that join the ring to the road
	return false

## How far s is onto a bridge: 1 between its ends, fading to 0 over `fade` metres outside them.
func bridge_weight(s: float, fade := 3.0) -> float:
	var best := 0.0
	for b in bridges:
		var out := maxf(float(b["s0"]) - s, s - float(b["s1"]))
		if out < fade:
			best = maxf(best, 1.0 - clampf(out / fade, 0.0, 1.0))
	return best

func on_bridge(s: float) -> bool:
	return bridge_weight(s, 1.0) > 0.0

## Signed curvature (1/m, + = bending right) of the riding line at route distance s.
func curvature_at(s: float) -> float:
	var f := clampf(s, 0.0, length) / spacing
	var i := mini(route_n - 2, int(floor(f)))
	return lerpf(_kappa[i], _kappa[i + 1], f - i)

## Curvature of the riding line at route sample k (wrapped round a loop; 0 past the ends of an open route).
func kappa_sample(k: int) -> float:
	if closed:
		return _kappa[posmod(k, route_n - 1)]
	return _kappa[k] if k >= 0 and k < route_n else 0.0

func pose_at(s: float) -> Dictionary:
	s = clampf(s, 0.0, length)
	var f := s / spacing
	var i := mini(route_n - 2, int(floor(f)))
	var t := f - i
	# Position: Catmull-Rom through the samples across the ground (no kink at each sample), height
	# linear between samples to match the road mesh.
	var ia := _ridx(i - 1)
	var ib := _ridx(i + 2)
	var p := Vector3(cubic_interpolate(_ri(i, 0), _ri(i + 1, 0), _ri(ia, 0), _ri(ib, 0), t),
		lerpf(_ri(i, 1), _ri(i + 1, 1), t),
		cubic_interpolate(_ri(i, 2), _ri(i + 1, 2), _ri(ia, 2), _ri(ib, 2), t))
	# Heading: spline through the smoothed headings, so the turn rate is continuous as well.
	var h := cubic_interpolate(_head_ext(i), _head_ext(i + 1), _head_ext(i - 1), _head_ext(i + 2), t)
	var dir2 := Vector2(sin(h), -cos(h))
	var grade := lerpf(_ri(i, 3), _ri(i + 1, 3), t)
	var fwd := Vector3(dir2.x, grade, dir2.y).normalized()
	return {
		"pos": p, "forward": fwd, "flat_forward": Vector3(dir2.x, 0, dir2.y),
		"grade": grade, "half_width": lerpf(_ri(i, 4), _ri(i + 1, 4), t),
		"surface": int(_ri(i, 5)), "index": i,
	}

func grade_at(s: float) -> float:
	var f := clampf(s, 0.0, length) / spacing
	var i := mini(route_n - 2, int(floor(f)))
	return lerpf(_ri(i, 3), _ri(i + 1, 3), f - i)

func elevation_at(s: float) -> float:
	var f := clampf(s, 0.0, length) / spacing
	var i := mini(route_n - 2, int(floor(f)))
	return lerpf(_ri(i, 1), _ri(i + 1, 1), f - i)

func surface_at(s: float) -> int:
	var i := clampi(int(s / spacing), 0, route_n - 1)
	return int(_ri(i, 5))

func latlon_at(s: float) -> Vector2:
	var p: Vector3 = pose_at(s)["pos"]
	if _proj.has("lat0"):
		# the builder's own projection (journey sections: the journey's plane, shifted by the section's offset)
		var la0 := float(_proj["lat0"])
		var kxp := _KX_PER_DEG * cos(deg_to_rad(la0))
		return Vector2(la0 - (p.z + float(_proj.get("oz", 0.0))) / _KX_PER_DEG, float(_proj["lon0"]) + (p.x + float(_proj.get("ox", 0.0))) / kxp)
	var kx := _KX_PER_DEG * cos(deg_to_rad(origin_lat))
	return Vector2(origin_lat - p.z / _KX_PER_DEG, origin_lon + p.x / kx)

## Roadside zone at distance s on the left (side < 0) or right (side > 0); ZONE_NONE for old worlds.
## Grass verge between the kerb and the footway at s on `side` (m; builder plan._verges, towns only).
var verge_left: Array = []
var verge_right: Array = []

## Vehicle crossovers (builder: drives of the houses, world.json roadside crossovers_left / right,
## [[s0, s1], ...] sorted) and where the kerb drops: pave_drops(side) = sorted [[s0, s1, kind], ...]
## with kind 1 = a drive's crossover, 2 = a zebra / pelican crossing (red blister paving). Crossovers
## closer together than two sloping kerbs are one dropped stretch.
var crossovers_left: Array = []
var crossovers_right: Array = []
var _drops := {}
const DROP_KERB := 0.915    # m: the sloping kerb at each end of a dropped stretch

func pave_drops(side: float) -> Array:
	var key := 1 if side > 0.0 else -1
	if _drops.has(key):
		return _drops[key]
	var out: Array = []
	for c in (crossovers_right if side > 0.0 else crossovers_left):
		var a := float(c[0])
		var b := float(c[1])
		if not out.is_empty() and a - float(out[-1][1]) < DROP_KERB * 2.0 + 0.3 and int(out[-1][2]) == 1:
			out[-1][1] = maxf(float(out[-1][1]), b)
		else:
			out.append([a, b, 1])
	var xp: Dictionary = load("res://scripts/street_xings.gd").plan(self)
	for c in xp.get("crossings", []):
		out.append([float(c["s"]) - 1.5, float(c["s"]) + 1.5, 2])
	out.sort_custom(func(p, q): return float(p[0]) < float(q[0]))
	_drops[key] = out
	return out

## The dropped stretch (with its sloping kerbs, plus pad) that s lies in on `side`: its kind, or 0.
func drop_kind_at(s: float, side: float, pad := 0.0) -> int:
	var dr := pave_drops(side)
	var lo := 0
	var hi := dr.size() - 1
	while lo <= hi:
		var mid := (lo + hi) >> 1
		if float(dr[mid][1]) + DROP_KERB + pad < s:
			lo = mid + 1
		elif float(dr[mid][0]) - DROP_KERB - pad > s:
			hi = mid - 1
		else:
			return int(dr[mid][2])
	return 0

## How far along the road (m, signed) something at s must move to stand clear of the dropped kerb
## it is in on `side` (0 = it is in none): the nearer way out (or always onwards), plus pad.
func drop_escape(s: float, side: float, pad := 0.3, onward := false) -> float:
	for d in pave_drops(side):
		var a := float(d[0]) - DROP_KERB - pad
		var b := float(d[1]) + DROP_KERB + pad
		if s > a and s < b:
			return (a - s) if ((s - a) < (b - s) and not onward) else (b - s)
		if a > s:
			break
	return 0.0

func verge_at(s: float, side: float) -> float:
	var vr: Array = verge_right if side > 0.0 else verge_left
	if vr.is_empty():
		return 0.0
	var lo := 0
	var hi := vr.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if float(vr[mid][0]) <= s:
			lo = mid
		else:
			hi = mid - 1
	return float(vr[lo][1])

func zone_at(s: float, side: float) -> int:
	var zr: Array = zones_right if side > 0.0 else zones_left
	if zr.is_empty():
		return ZONE_NONE
	var lo := 0
	var hi := zr.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if float(zr[mid][0]) <= s:
			lo = mid
		else:
			hi = mid - 1
	return int(zr[lo][1])

func climb_at(s: float):
	for c in climbs:
		if s >= c["start"] - 1.0 and s <= c["end"]:
			return c
	return null

func next_climb(s: float):
	for c in climbs:
		if c["start"] > s:
			return c
	return null

# --------------------------------------------------------------------------- terrain
func tile_exists(ij: Vector2i) -> bool:
	return hi_tiles.has(ij)

func tile_path(ij: Vector2i, suffix: String) -> String:
	return dir.path_join("tiles").path_join("t_%d_%d%s" % [ij.x, ij.y, suffix])

func load_tile_heights(ij: Vector2i) -> PackedFloat32Array:
	if hi_cache.has(ij):
		return hi_cache[ij]
	var h := read_zf32(tile_path(ij, ".zf32"))
	if h.size() == hi_n * hi_n:
		if banks != null:
			h = banks.apply_heights(ij, h)     # (V-014) the banks' edits
		hi_cache[ij] = h
	return h

func base_region(img: Image, ij: Vector2i) -> Image:
	var per := int(round(tile_size / base_res))
	var x := (ij.x - i0) * per
	var z := (ij.y - j0) * per
	return img.get_region(Rect2i(x, z, per + 1, per + 1))

## The land cover under a point (9 Dec 2026, Coast to Coast: the game's own crop fields, grass cards and Christmas tree
## farms knew nothing of the map - wheat and ploughed soil on Whitehaven's gardens, a sunflower field running out into the
## sea at Roker). Read from the tile's second land-cover weight map (builder landcover.weights, blurred a little):
## R meadow / wetland, G built-up / gravel / sand, B mown park (also the map's built-up land behind the houses, builder
## roadside.restyle_ground), A the water bed (mapped water and the sea, plus 0.4 x wetland; about 0.5 on the shore).
## Each tile's map is read once; all 0 where there is no detailed tile. Main thread only.
const WATER_SOLID := 0.5      # above this a point counts as water (wetland, 0.4, does not)
var _land_tiles := {}

func land_b(x: float, z: float) -> Color:
	var ij := Vector2i(floori(x / tile_size), floori(z / tile_size))
	if not _land_tiles.has(ij):
		var img: Image = null
		if tile_exists(ij):
			img = read_png(tile_path(ij, "_b.png"))
		_land_tiles[ij] = img
	var im = _land_tiles[ij]
	if im == null:
		return Color(0, 0, 0, 0)
	var wimg: Image = im
	var n := wimg.get_width()
	var c := clampi(roundi((x - float(ij.x) * tile_size) / tile_size * float(n - 1)), 0, n - 1)
	var r := clampi(roundi((z - float(ij.y) * tile_size) / tile_size * float(n - 1)), 0, n - 1)
	return wimg.get_pixel(c, r)

## (V-013) also on a river, canal or stream ribbon: the map draws most of those as lines, which the land-cover map leaves
## out (the Bridgewater Canal on the Sogocycle route), so grass and crop cards and plantations stood in them.
func in_water(x: float, z: float) -> bool:
	return land_b(x, z).a > WATER_SOLID or water_map().in_ribbon(x, z)

## Could a farm field be here: not water, mown park / gardens or built-up ground (hd_grass.gd mark_farmland)?
func farmable(x: float, z: float) -> bool:
	var c := land_b(x, z)
	return c.a <= WATER_SOLID and c.b <= 0.5 and c.g <= 0.5 and not water_map().in_ribbon(x, z) and not in_bank(x, z)

## (V-013) The water the game draws (water_map.gd), made once in load_world from water.json and read-only after, so worker
## threads may share it. Empty before a world is loaded (made here, never on first use: two threads could race to it).
const WaterMap := preload("res://scripts/water_map.gd")
var _water_map: WaterMap = WaterMap.new()

func water_map() -> WaterMap:
	return _water_map

## hd_grass.gd mark_farmland's marks for this world (journey.gd builds sections on a worker thread, so they live here,
## not in a shared table): side (-1 / 1) -> PackedByteArray, one byte per NOFARM_STEP of road, 1 = no farm field
var nofarm := {}
var nofarm_n := 0

func height_at(x: float, z: float) -> float:
	var ij := Vector2i(int(floor(x / tile_size)), int(floor(z / tile_size)))
	if hi_cache.has(ij):
		var h: PackedFloat32Array = hi_cache[ij]
		return _bilinear(h, hi_n, hi_n, (x - ij.x * tile_size) / hi_res, (z - ij.y * tile_size) / hi_res)
	return _bilinear(base_h, base_nx, base_nz, (x - origin_x) / base_res, (z - origin_z) / base_res)

static func _bilinear(h: PackedFloat32Array, nx: int, nz: int, fx: float, fz: float) -> float:
	fx = clampf(fx, 0.0, nx - 1.001)
	fz = clampf(fz, 0.0, nz - 1.001)
	var x0 := int(fx)
	var z0 := int(fz)
	var tx := fx - x0
	var tz := fz - z0
	var a := lerpf(h[z0 * nx + x0], h[z0 * nx + x0 + 1], tx)
	var b := lerpf(h[(z0 + 1) * nx + x0], h[(z0 + 1) * nx + x0 + 1], tx)
	return lerpf(a, b, tz)
