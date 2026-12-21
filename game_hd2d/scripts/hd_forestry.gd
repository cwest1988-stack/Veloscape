extends Node3D
## HD-2D conifer plantations and Christmas tree farms (owner, 5 Dec 2026: "Christmas tree farm field. Conifer forest
## biome"). Game-side, no rebuild; the trees are PixelLab pictures (tools/pixel_props/tree_sprites.py ->
## assets/textures_hd2d/trees, loaded by sprite_trees.gd `load_pixel_trees`), drawn as sprite_tree.gdshader quads.
##
## Plantations: where the road runs through a wood (roadside zone FOREST) whose trees the builder made mostly conifers
## (its conifer stands: >= PLANT_SHARE of the trees within 45 m of that side in a BIN of road), the wood becomes a forestry
## plantation: an open grassy ride RIDE m wide beside the road, then dark even rows of one species and age per
## compartment (COMP m of road: Sitka spruce, Norway spruce, Scots pine or larch; mature, pole-stage or young), planted
## out to E_MAX wherever the terrain is wood floor (the tile weight maps). The builder's own trees in that band are left
## out (scatter.gd asks `tree_area`); further in, its broadleaves become conifers too. hd_grass.gd gives the floor its
## plantation look (no bluebells: grassy ride with foxgloves, then bare needles, moss, fly agaric in autumn) and
## road_props.gd stacks timber more often. Runs are kept in world meta "hd_plantations" (side -> [s0, s1, ...]).
##
## Christmas tree farms: hd_grass.gd `field_variant` 5 = a field of Nordmann firs (about one farm of one or two 180 m
## parcels every few km of country road per side). Rows parallel to the road from XMAS_E0 to the field's far boundary,
## blocks of one age (seedlings .. ready to cut), a tractor lane every few rows. From late November the biggest are cut:
## each picked tree disappears on its own day, leaving a stump, until the spring replanting (sprite_tree.gdshader colour
## codes). At Christmas time a painted sign and a few netted trees stand at the field's road edge. Builder trees,
## houses and livestock are kept out of these fields (hd_grass.in_crop_field, scatter.gd).
##
## Switches: --no-forestry (neither), --no-plantations, --no-xmas-farm. Log lines "HD forestry: ...".

const SpriteTrees := preload("res://scripts/sprite_trees.gd")
const HdGrass := preload("res://scripts/hd_grass.gd")

static var ARGS := OS.get_cmdline_user_args()
static var plant_on := not ARGS.has("--no-forestry") and not ARGS.has("--no-plantations")
static var xmas_on := not ARGS.has("--no-forestry") and not ARGS.has("--no-xmas-farm")

# --- plantations
const BIN := 100.0            # m of road per conifer-share count
const PLANT_SHARE := 0.35     # conifers among the builder's trees near that side for a plantation
const PLANT_MIN_TREES := 6
const RIDE := 6.5             # m beyond the tarmac edge: open ride before the first row
const E_MAX := 60.0           # rows planted out to here; beyond, the builder's trees (all conifers)
const ROW_ACROSS := 3.1
const ROW_ALONG := 2.7
const MIN_GAP := 2.1          # m between two planted trees (bends bunch the rows on their inside)
const COMP := 140.0           # m of road per compartment (one species and age)
const WOOD_W := 0.4           # terrain wood-floor weight a planted tree needs
const DEEP_CELL := 32.0
const DEEP_REACH := 230.0     # m: the builder's broadleaves this far out of a plantation become conifers
const CHUNK := 100.0
# species -> [share, sprite species]; ages [share, min h, max h]
const SPECIES := [["sitka", 0.42], ["norway", 0.2], ["scots", 0.18], ["larch", 0.2]]
const AGES := [[0.58, 15.0, 22.0], [0.27, 9.0, 13.5], [0.15, 3.6, 6.5]]

# --- Christmas tree farm
const XMAS_E0 := 5.4          # m beyond the tarmac edge: first row (behind the roadside hedge / wall and its foot)
const XMAS_ALONG := 1.35
const XMAS_ACROSS := 1.5
const XMAS_LANE := 7          # every this many rows a tractor lane (no row)
const XMAS_BLOCK := 36.0      # m of road per block of one age
# ages: [share, sprite species, min h, max h, share cut at Christmas]
const XMAS_AGES := [[0.18, "fir1m", 0.3, 0.55, 0.0], [0.24, "fir1m", 0.7, 1.15, 0.0], [0.28, "fir2m", 1.2, 1.7, 0.12],
	[0.30, "fir2m", 1.7, 2.4, 0.45]]
const CUT_FROM := 2.84        # season: the first trees go about 26 November ...
const CUT_SPAN := 0.42        # ... the last by Christmas Eve

var stats := {}

# ======================================================================================== plantations (static)

## side (-1 / 1) -> PackedFloat32Array [s0, s1, s0, s1, ...] of plantation runs, worked out once per world.
static func plantations(w: WorldData) -> Dictionary:
	if w.has_meta("hd_plantations"):
		return w.get_meta("hd_plantations")
	var out := {-1: PackedFloat32Array(), 1: PackedFloat32Array()}
	w.set_meta("hd_plantations", out)
	if not plant_on or w.route_n < 3:
		return out
	# forest runs per side (the roadside zones)
	var runs := {-1: [], 1: []}
	for sd in [-1, 1]:
		var s := 0.0
		var a := -1.0
		while s <= w.length:
			var f := w.zone_at(s, float(sd)) == WorldData.ZONE_FOREST
			if f and a < 0.0:
				a = s
			elif not f and a >= 0.0:
				(runs[sd] as Array).append([a, s])
				a = -1.0
			s += 10.0
		if a >= 0.0:
			(runs[sd] as Array).append([a, w.length])
	if (runs[-1] as Array).is_empty() and (runs[1] as Array).is_empty():
		return out
	# tiles the runs pass through (and 60 m round them)
	var tiles := {}
	for sd in [-1, 1]:
		for r in runs[sd]:
			var s: float = r[0]
			while s <= float(r[1]):
				var p: Vector3 = w.pose_at(s)["pos"]
				for dx in [-60.0, 0.0, 60.0]:
					for dz in [-60.0, 0.0, 60.0]:
						tiles[Vector2i(floori((p.x + dx) / w.tile_size), floori((p.z + dz) / w.tile_size))] = true
				s += 40.0
	# the builder's trees on a 16 m grid: cell -> [conifers, broadleaves]
	var grid := {}
	for ij in tiles:
		_tree_cells(w, ij, grid)
	# per BIN of each run: the share of conifers within 45 m on that side
	for sd in [-1, 1]:
		var good := PackedFloat32Array()
		for r in runs[sd]:
			var b0 := floori(float(r[0]) / BIN)
			var b1 := floori(float(r[1]) / BIN)
			for b in range(b0, b1 + 1):
				var c := 0
				var t := 0
				var s := float(b) * BIN + 5.0
				while s < float(b + 1) * BIN:
					if s >= float(r[0]) and s <= float(r[1]):
						var pose := w.pose_at(s)
						var p: Vector3 = pose["pos"]
						var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP).normalized() * float(sd)
						var hw: float = pose["half_width"]
						for e in [8.0, 24.0, 40.0]:
							var q: Vector3 = p + right * (hw + e)
							var cell = grid.get(Vector2i(floori(q.x / 16.0), floori(q.z / 16.0)))
							if cell != null:
								c += int(cell[0])
								t += int(cell[0]) + int(cell[1])
					s += 16.0
				if t >= PLANT_MIN_TREES and float(c) / float(t) >= PLANT_SHARE:
					good.append_array(PackedFloat32Array([maxf(float(b) * BIN, float(r[0])), minf(float(b + 1) * BIN, float(r[1]))]))
		# join touching bins, fill one-bin gaps, drop runs shorter than 120 m
		var merged := PackedFloat32Array()
		var k := 0
		while k < good.size():
			var a := good[k]
			var e := good[k + 1]
			k += 2
			while k < good.size() and good[k] - e <= BIN + 1.0:
				e = good[k + 1]
				k += 2
			if e - a >= 120.0:
				merged.append_array(PackedFloat32Array([a, e]))
		out[sd] = merged
	return out

## Reads the builder's tree instances of a tile into `grid` (16 m cells -> [conifers, broadleaves]).
static func _tree_cells(w: WorldData, ij: Vector2i, grid: Dictionary) -> void:
	if not w.tile_exists(ij):
		return
	var path := w.tile_path(ij, ".inst")
	if not FileAccess.file_exists(path):
		return
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 8:
		return
	var raw := bytes.slice(4).decompress(bytes.decode_u32(0), FileAccess.COMPRESSION_DEFLATE)
	var o := 0
	var ntypes := raw.decode_u32(o)
	o += 4
	var ox := float(ij.x) * w.tile_size
	var oz := float(ij.y) * w.tile_size
	for _t in ntypes:
		var nlen := raw.decode_u8(o)
		o += 1
		var tname := raw.slice(o, o + nlen).get_string_from_utf8()
		o += nlen
		var count := raw.decode_u32(o)
		o += 4
		var st := raw.decode_u32(o)
		o += 4 + 16
		var blen := count * st * 4
		if tname.begins_with("tree_") and count > 0:
			var k := 0 if tname.begins_with("tree_conifer") else 1
			var data := raw.slice(o, o + blen).to_float32_array()
			for i in count:
				var key := Vector2i(floori((ox + data[i * st + 3]) / 16.0), floori((oz + data[i * st + 11]) / 16.0))
				var cell = grid.get(key)
				if cell == null:
					cell = [0, 0]
					grid[key] = cell
				cell[k] += 1
		o += blen

static func plantation_at(w: WorldData, s: float, sd: float) -> bool:
	var runs: PackedFloat32Array = plantations(w)[-1 if sd < 0.0 else 1]
	var k := 0
	while k < runs.size():
		if s >= runs[k] and s <= runs[k + 1]:
			return true
		k += 2
	return false

## The compartment at road distance s on side sd: {"species", "sprites": [names], "h0", "h1", "young"}.
static func compartment(s: float, sd: float) -> Dictionary:
	var c := floori(s / COMP)
	var h := absi((c * 73856093) ^ (19349663 if sd > 0.0 else 83492791))
	var r1 := float(h % 1000) / 1000.0
	var r2 := float((h / 1000) % 1000) / 1000.0
	var age: Array = AGES[0]
	var acc := 0.0
	for a in AGES:
		acc += float(a[0])
		if r2 < acc:
			age = a
			break
	var sp := "sitka"
	acc = 0.0
	for it in SPECIES:
		acc += float(it[1])
		if r1 < acc:
			sp = it[0]
			break
	var young := float(age[2]) < 7.0
	if young:
		sp = "youngspruce"
	return {"species": sp, "sprites": SpriteTrees.plant_species.get(sp, SpriteTrees.pixel_species.get(sp, [])), "h0": age[1], "h1": age[2], "young": young}

## Where a builder tree at (x, z) stands: 0 = not in a plantation, 1 = in the planted band (left out: the planted rows
## stand there), 2 = deeper in a plantation (a broadleaf becomes a conifer).
static func tree_area(w: WorldData, x: float, z: float) -> int:
	var cells := _plant_cells(w)
	if cells.is_empty():
		return 0
	var c = cells.get(Vector2i(floori(x / DEEP_CELL), floori(z / DEEP_CELL)))
	if c == null:
		return 0
	if int(c) == 1:
		var nr := HdGrass.nearest_road_edge(w, x, z)
		if bool(nr["ok"]) and float(nr["off"]) < E_MAX + 3.0:
			if plantation_at(w, float(nr["s"]), float(nr["sd"])):
				return 1 if wood_weight(w, x, z) >= 0.25 or float(nr["off"]) < RIDE + 1.0 else 2
			return 0
	return 2 if wood_weight(w, x, z) >= 0.25 else 0

## 32 m cells round every plantation run on its own side: 1 = within reach of the planted band (E_MAX), 2 = deeper, out
## to DEEP_REACH. Empty when the route has no plantation (most trees then cost nothing).
static func _plant_cells(w: WorldData) -> Dictionary:
	if w.has_meta("hd_plant_cells"):
		return w.get_meta("hd_plant_cells")
	var out := {}
	var runs := plantations(w)
	for sd in [-1, 1]:
		var rr: PackedFloat32Array = runs[sd]
		var k := 0
		while k < rr.size():
			var s := rr[k]
			while s <= rr[k + 1]:
				var pose := w.pose_at(s)
				var p: Vector3 = pose["pos"]
				var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP).normalized() * float(sd)
				var e := 0.0
				while e <= DEEP_REACH:
					var q: Vector3 = p + right * (float(pose["half_width"]) + e)
					var key := Vector2i(floori(q.x / DEEP_CELL), floori(q.z / DEEP_CELL))
					if e <= E_MAX + 8.0:
						out[key] = 1
					elif not out.has(key):
						out[key] = 2
					e += 8.0 if e < E_MAX + 8.0 else 16.0
				s += 8.0
			k += 2
	w.set_meta("hd_plant_cells", out)
	return out

## scatter.gd: a cell's builder trees of type tname (MultiMesh buffer, 16 floats each, tile-local at `org`) ->
## [kept, to draw as conifers instead]. Trees in a plantation's planted band are left out.
static func split_trees(w: WorldData, org: Vector3, tname: String, buf: PackedFloat32Array, n: int) -> Array:
	if not plant_on or _plant_cells(w).is_empty():
		return [buf, PackedFloat32Array()]
	var keep := PackedFloat32Array()
	var conv := PackedFloat32Array()
	var broad := tname.begins_with("tree_broad")
	var dropped := 0
	for i in n:
		var o := i * 16
		var a := tree_area(w, buf[o + 3] + org.x, buf[o + 11] + org.z)
		if a == 1:
			dropped += 1
		elif a == 2 and broad:
			conv.append_array(buf.slice(o, o + 16))
		else:
			keep.append_array(buf.slice(o, o + 16))
	if dropped == 0 and conv.is_empty():
		return [buf, conv]
	w.set_meta("hd_plant_dropped", int(w.get_meta("hd_plant_dropped", 0)) + dropped)
	w.set_meta("hd_plant_converted", int(w.get_meta("hd_plant_converted", 0)) + conv.size() / 16)
	return [keep, conv]

## The terrain's wood-floor weight (tile weight map A, red) at (x, z), 0..1 (0 off the detailed tiles).
static func wood_weight(w: WorldData, x: float, z: float) -> float:
	var ij := Vector2i(floori(x / w.tile_size), floori(z / w.tile_size))
	var cache: Dictionary = w.get_meta("hd_wood_w", {})
	if not w.has_meta("hd_wood_w"):
		w.set_meta("hd_wood_w", cache)
	if not cache.has(ij):
		var img: Image = null
		if w.tile_exists(ij):
			img = WorldData.read_png(w.tile_path(ij, "_a.png"))
		cache[ij] = img
	var im: Image = cache[ij]
	if im == null:
		return 0.0
	var n := im.get_width()
	var fx := clampi(int(round((x - float(ij.x) * w.tile_size) / w.tile_size * float(n - 1))), 0, n - 1)
	var fz := clampi(int(round((z - float(ij.y) * w.tile_size) / w.tile_size * float(n - 1))), 0, im.get_height() - 1)
	return im.get_pixel(fx, fz).r

# ======================================================================================== build (at world load)

var _w: WorldData = null      # the world being built (journey sections: what it owns, _flush)

func build(world: WorldData) -> void:
	for c in get_children():
		c.queue_free()
	_w = world
	stats = {}
	if not (plant_on or xmas_on):
		return
	if not SpriteTrees.load_pixel_trees():
		print("HD forestry: no PixelLab tree pictures (assets/textures_hd2d/trees): off")
		world.set_meta("hd_plantations", {-1: PackedFloat32Array(), 1: PackedFloat32Array()})    # (nothing left out)
		return
	var t0 := Time.get_ticks_msec()
	if Settings.lite:
		world.set_meta("hd_plantations", {-1: PackedFloat32Array(), 1: PackedFloat32Array()})
	elif plant_on:
		_build_plantations(world)
	if xmas_on:
		_build_xmas(world)
	print("HD forestry: built in %d ms" % (Time.get_ticks_msec() - t0))

## chunk key -> {sprite name -> [[Transform3D, Color], ...]}, flushed into MultiMeshes per chunk.
func _flush(groups: Dictionary, vis: Dictionary, shadows: Dictionary) -> int:
	var made := 0
	for ck in groups:
		var g: Dictionary = groups[ck]
		for nm: String in g:
			var items: Array = g[nm]
			if _w != null and not _w.j_owner.is_empty():      # a journey section: only trees on its own tiles
				items = items.filter(func(it): return _w.owns_xz((it[0] as Transform3D).origin.x, (it[0] as Transform3D).origin.z))
			if items.is_empty() or not SpriteTrees.pixel_trees.has(nm):
				continue
			var centre := Vector3.ZERO
			for it in items:
				centre += (it[0] as Transform3D).origin
			centre /= float(items.size())
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.mesh = SpriteTrees.pixel_trees[nm]
			mm.instance_count = items.size()
			for i in items.size():
				var xf: Transform3D = items[i][0]
				xf.origin -= centre
				mm.set_instance_transform(i, xf)
				mm.set_instance_color(i, items[i][1])
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			mi.position = centre
			var sp := nm.get_slice("_", 0)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if bool(shadows.get(sp, true)) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.visibility_range_end = float(vis.get(sp, 900.0))
			mi.visibility_range_end_margin = 25.0
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			add_child(mi)
			made += 1
	return made

static func _put(groups: Dictionary, ck: Variant, nm: String, xf: Transform3D, col: Color) -> void:
	if not groups.has(ck):
		groups[ck] = {}
	var g: Dictionary = groups[ck]
	if not g.has(nm):
		g[nm] = []
	(g[nm] as Array).append([xf, col])

func _clear_spot(world: WorldData, arms: Array, x: float, z: float, road_m: float) -> bool:
	if world.on_road(x, z, road_m):
		return false
	if not arms.is_empty():
		if world.on_arms(arms, x, z):
			return false
		for o in [Vector2(1.8, 0.0), Vector2(-1.8, 0.0), Vector2(0.0, 1.8), Vector2(0.0, -1.8)]:
			if world.on_arms(arms, x + o.x, z + o.y):
				return false
	if world.on_island(x, z) or world.on_turnaround(x, z, 1.0) or world.in_box(x, z, 1.0):
		return false
	if world.in_water(x, z):          # (9 Dec 2026: the sea and lakes, from the land-cover map)
		return false
	# (V-014) nor on a lined bank's water, walls, coping or strip, nor so near one that the tree stands over it
	if world.banks != null:
		for o in [Vector2.ZERO, Vector2(1.5, 0.0), Vector2(-1.5, 0.0), Vector2(0.0, 1.5), Vector2(0.0, -1.5)]:
			if world.in_bank(x + o.x, z + o.y):
				return false
	# (V-014) nor at a natural river's or stream's very edge, its trunk over the ribbon
	var wm := world.water_map()
	for o in [Vector2(1.2, 0.0), Vector2(-1.2, 0.0), Vector2(0.0, 1.2), Vector2(0.0, -1.2)]:
		if wm.in_ribbon(x + o.x, z + o.y):
			return false
	return true

func _build_plantations(world: WorldData) -> void:
	var runs := plantations(world)
	var groups := {}
	var spaced := {}          # 2 m cells -> [Vector2] planted
	var n := 0
	var log_runs := []
	for sd in [-1, 1]:
		var rr: PackedFloat32Array = runs[sd]
		var k := 0
		while k < rr.size():
			log_runs.append("%s %.2f-%.2f" % ["L" if sd < 0 else "R", rr[k] / 1000.0, rr[k + 1] / 1000.0])
			var s := rr[k] + 1.0
			var row_i := 0
			while s < rr[k + 1]:
				if world.on_bridge(s) or world.in_turnaround(s, 6.0) or world.in_flare(s):
					s += ROW_ALONG
					continue
				var comp := compartment(s, float(sd))
				var sprites: Array = comp["sprites"]
				if sprites.is_empty():
					s += ROW_ALONG
					continue
				var pose := world.pose_at(s)
				var base: Vector3 = pose["pos"]
				var flat: Vector3 = pose["flat_forward"]
				var right: Vector3 = flat.cross(Vector3.UP).normalized() * float(sd)
				var hw: float = pose["half_width"]
				var arms := world.arms_between(s - 3.0, s + 3.0)
				var rng := RandomNumberGenerator.new()
				rng.seed = int(s * 10.0) * 31 + (7 if sd > 0 else 3)
				var e := RIDE + rng.randf_range(0.0, 0.8)
				var j := 0
				while e <= E_MAX:
					# staggered rows (every other row half a step along), a little out of line
					var along := (ROW_ALONG * 0.5 if (j + row_i) % 2 == 1 else 0.0) + rng.randf_range(-0.3, 0.3)
					var p: Vector3 = base + right * (hw + e + rng.randf_range(-0.3, 0.3)) + flat * along
					j += 1
					e += ROW_ACROSS
					if wood_weight(world, p.x, p.z) < WOOD_W:
						continue
					if not _clear_spot(world, arms, p.x, p.z, RIDE - 1.0):
						continue
					var cell := Vector2i(floori(p.x / 2.0), floori(p.z / 2.0))
					var near := false
					for dx in range(-1, 2):
						for dz in range(-1, 2):
							for q in spaced.get(cell + Vector2i(dx, dz), []):
								if (q as Vector2).distance_to(Vector2(p.x, p.z)) < MIN_GAP:
									near = true
					if near:
						continue
					if not spaced.has(cell):
						spaced[cell] = []
					(spaced[cell] as Array).append(Vector2(p.x, p.z))
					var y := Road._gh(world, p.x, p.z)
					if absf(y - base.y) > 25.0:
						continue
					var hgt := rng.randf_range(float(comp["h0"]), float(comp["h1"]))
					# the edge row grows a little bigger (more light)
					if j == 1:
						hgt *= 1.06
					var nm: String = sprites[rng.randi() % sprites.size()]
					var xf := Transform3D(Basis.from_scale(Vector3(hgt, hgt, hgt)), Vector3(p.x, y - 0.25, p.z))
					_put(groups, Vector2i(int(s / CHUNK), sd), nm, xf, Color(1, 1, 1, 1))
					n += 1
				row_i += 1
				s += ROW_ALONG
			k += 2
	var made := _flush(groups, {"youngspruce": 700.0}, {})
	stats["plantation_trees"] = n
	print("HD forestry: plantations %s; %d trees planted in %d groups" % [str(log_runs), n, made])

## Christmas tree farm parcels: [s0, s1, side] (rural, no pavement, field variant 5).
static func xmas_parcels(w: WorldData) -> Array:
	var out: Array = []
	var p := 0
	while float(p) * 180.0 < w.length:
		for sd in [-1.0, 1.0]:
			var s0 := float(p) * 180.0
			var mid := s0 + 90.0
			if HdGrass.field_variant(mid, sd, w) == 5 and w.zone_at(mid, sd) == WorldData.ZONE_RURAL and not w.pavement_at(mid, sd):
				out.append([s0, minf(s0 + 180.0, w.length), sd])
		p += 1
	return out

func _build_xmas(world: WorldData) -> void:
	var parcels := xmas_parcels(world)
	if parcels.is_empty():
		print("HD forestry: no Christmas tree farm on this route")
		return
	var groups := {}
	var n := 0
	var cut := 0
	var where := []
	var sp := SpriteTrees.pixel_species
	var stumps: Array = sp.get("stump", [])
	var signs: Array = sp.get("xsign", [])
	var netted: Array = sp.get("netted", [])
	for pc in parcels:
		var s0: float = pc[0]
		var s1: float = pc[1]
		var sd: float = pc[2]
		var zone_ok := 0
		var s := s0 + 2.0
		while s < s1 - 1.0:
			if world.zone_at(s, sd) != WorldData.ZONE_RURAL or world.pavement_at(s, sd) or world.on_bridge(s) \
					or world.in_turnaround(s, 6.0) or world.in_flare(s):
				s += XMAS_ALONG
				continue
			var pose := world.pose_at(s)
			var base: Vector3 = pose["pos"]
			var flat: Vector3 = pose["flat_forward"]
			var right: Vector3 = flat.cross(Vector3.UP).normalized() * sd
			var hw: float = pose["half_width"]
			var e_far := HdGrass.crop_boundary_dist(world, base, right, hw) - 1.0
			var arms := world.arms_between(s - 3.0, s + 3.0)
			var blk := floori((s - s0) / XMAS_BLOCK)
			var hb := absi((int(s0) * 2654435 + blk * 40503) ^ (977 if sd > 0.0 else 331))
			var ra := float(hb % 1000) / 1000.0
			var age: Array = XMAS_AGES[3]
			var acc := 0.0
			for a in XMAS_AGES:
				acc += float(a[0])
				if ra < acc:
					age = a
					break
			var names: Array = sp.get(str(age[1]), [])
			if names.is_empty():
				s += XMAS_ALONG
				continue
			var rng := RandomNumberGenerator.new()
			rng.seed = int(s * 10.0) * 17 + (5 if sd > 0.0 else 9)
			var e := XMAS_E0
			var row := 0
			while e <= e_far:
				row += 1
				if row % XMAS_LANE == 0:
					e += XMAS_ACROSS * 1.4                    # tractor lane
					continue
				var p: Vector3 = base + right * (hw + e + rng.randf_range(-0.08, 0.08)) + flat * rng.randf_range(-0.1, 0.1)
				e += XMAS_ACROSS
				if not _clear_spot(world, arms, p.x, p.z, 2.0):
					continue
				var y := Road._gh(world, p.x, p.z)
				if absf(y - base.y) > 12.0:
					continue
				zone_ok += 1
				var hgt := rng.randf_range(float(age[2]), float(age[3]))
				var nm: String = names[rng.randi() % names.size()]
				var col := Color(1, 1, 1, 1)
				var r := rng.randf()
				if r < float(age[4]):
					# picked this Christmas: gone from its day (CUT_FROM .. + CUT_SPAN) until the spring replanting
					var day := CUT_FROM + CUT_SPAN * r / maxf(float(age[4]), 0.01)
					col = Color(day / 4.0, 1, 1, 0.75)
					if not stumps.is_empty():
						var sh := rng.randf_range(0.12, 0.2)
						_put(groups, Vector2i(int(s / CHUNK), int(sd)), stumps[rng.randi() % stumps.size()],
							Transform3D(Basis.from_scale(Vector3(sh, sh, sh)), Vector3(p.x, y - 0.03, p.z)), Color(day / 4.0, 1, 1, 0.8))
					cut += 1
				_put(groups, Vector2i(int(s / CHUNK), int(sd)), nm, Transform3D(Basis.from_scale(Vector3(hgt, hgt, hgt)), Vector3(p.x, y - 0.04, p.z)), col)
				n += 1
			s += XMAS_ALONG
		if zone_ok > 0:
			where.append("km %.2f-%.2f %s" % [s0 / 1000.0, s1 / 1000.0, "L" if sd < 0.0 else "R"])
			_dress_xmas(world, groups, s0, s1, sd, signs, netted)
	var made := _flush(groups, {"fir1m": 320.0, "stump": 120.0, "fir2m": 520.0, "netted": 260.0, "xsign": 260.0},
		{"fir1m": false, "stump": false})
	stats["xmas_trees"] = n
	print("HD forestry: Christmas tree farms %s; %d trees (%d picked this Christmas) in %d groups" % [str(where), n, cut, made])

## Christmas-time dressing at the end of the farm's field the rider meets first: a painted sign on the verge facing the
## road and a few netted trees leaning against the hedge behind it (shown late November to early January).
func _dress_xmas(world: WorldData, groups: Dictionary, s0: float, s1: float, sd: float, signs: Array, netted: Array) -> void:
	# only once per farm: skip a parcel that carries on the previous one
	if s0 >= 180.0 and HdGrass.field_variant(s0 - 90.0, sd, world) == 5:
		return
	var s := s0 + 8.0
	while s < s0 + 40.0:
		var arms := world.arms_between(s - 6.0, s + 6.0)
		var pose := world.pose_at(s)
		var base: Vector3 = pose["pos"]
		var flat: Vector3 = pose["flat_forward"]
		var right: Vector3 = flat.cross(Vector3.UP).normalized() * sd
		var hw: float = pose["half_width"]
		var ps: Vector3 = base + right * (hw + 1.3)
		if world.zone_at(s, sd) == WorldData.ZONE_RURAL and _clear_spot(world, arms, ps.x, ps.z, 0.9) and not world.on_bridge(s):
			var code := Color(1, 1, 1, 0.85)
			if not signs.is_empty():
				var nm: String = signs[absi(int(s0)) % signs.size()]
				_put(groups, Vector2i(int(s / CHUNK), int(sd)), nm,
					Transform3D(Basis.from_scale(Vector3(1.25, 1.25, 1.25)), Vector3(ps.x, Road._gh(world, ps.x, ps.z) - 0.05, ps.z)), code)
				var gc: Dictionary = world.get_meta("grass_clear", {})
				var key := Vector2i(floori(ps.x / 4.0), floori(ps.z / 4.0))
				if not gc.has(key):
					gc[key] = []
				(gc[key] as Array).append([ps.x, ps.z, 0.8])
				world.set_meta("grass_clear", gc)
			for k in (5 if not netted.is_empty() else 0):
				var pn: Vector3 = base + right * (hw + 2.55 + 0.1 * float(k % 2)) + flat * (2.2 + 0.75 * float(k))
				if not _clear_spot(world, arms, pn.x, pn.z, 1.6):
					continue
				var h := 1.6 + 0.12 * float((k * 7) % 5)
				_put(groups, Vector2i(int(s / CHUNK), int(sd)), netted[(k + absi(int(s0))) % netted.size()],
					Transform3D(Basis.from_scale(Vector3(h, h, h)), Vector3(pn.x, Road._gh(world, pn.x, pn.z) - 0.05, pn.z)), code)
			return
		s += 4.0
