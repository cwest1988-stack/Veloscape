class_name Scatter
extends Node3D
## Streams the builder's instance buffers (trees, walls, buildings...) as MultiMeshes.
## Each 512 m tile is split into 2x2 cells; trees switch between detailed and
## low-poly meshes per cell based on distance.

const TREE_TYPES := ["tree_broad_0", "tree_broad_1", "tree_broad_2", "tree_conifer_0", "tree_conifer_1"]
# Max draw distance for small props (m); trees/buildings use the scatter distance.
const PROP_RANGE := {"bush": 650.0, "rock": 700.0, "crag": 900.0, "wall": 1000.0, "hedge": 1100.0, "hedge_low": 400.0, "fence_rail": 450.0, "fence_post": 450.0,
	"heather": 240.0, "lavender": 220.0, "gorse": 320.0, "chimney": 900.0, "gatepost": 500.0,
	"garden_wall": 600.0, "garden_pier": 600.0, "wire_fence": 420.0, "gatepost_wood": 400.0, "field_gate": 400.0,
	"stile": 300.0, "sheep": 350.0, "cow": 450.0, "lawn_grass": 95.0}
# Small or thin props that don't cast shadows (saves shadow-map draw calls).
# Far trees cast shadows too (owner, 30 Nov 2026: "it appears at a set distance for every block rendered"): the near
# and far tree are the same 2-triangle sprite in HD-2D, but only the near one cast a shadow, so every 256 m cell's tree
# shadows switched on at once when it came within near_trees (600 m on Ultra). Now shadows just run out at the sun's
# shadow distance (with its fade). --far-shadow-old: as before.
static var FAR_TREE_SHADOWS := not OS.get_cmdline_user_args().has("--far-shadow-old")
const NO_SHADOW := ["fence_rail", "fence_post", "heather", "lavender", "wire_fence", "lawn_grass"]
# Hedges are drawn as one continuous mesh per run (hedge_rows.gd), not a model per piece.
const HedgeRows := preload("res://scripts/hedge_rows.gd")
const HEDGE_TYPES := ["hedge", "hedge_low"]
const HEDGE_NEAR := {"hedge": 120.0, "hedge_low": 80.0}   # m (x quality lod): leafy near mesh within this
var hedge_jobs: Array = []    # [HedgeRows.Job, tile node]
var _hedge_logged := 0

var world: WorldData
var lib: MeshLib
var preset: Dictionary
var tiles := {}         # Vector2i -> {node, cells: Array}
var complex_buildings := {}
# Tiles stream in two steps (owner, 20 Nov 2026, after the bug pass: a whole tile used to load in one
# frame, up to ~10 ms): the .inst file is read, unpacked and split per cell on a worker thread
# (_read_tile), then its MultiMeshes are made a few per frame within the budget (_jobs), nearest tile
# first. A tile is "ready" (tile_ready) once its last piece is made.
const MAX_READS := 4      # tile files being read at once
# Speculative tiles use the normal worker and build queue, but stay hidden
# until the real camera reaches the existing visibility boundary.
const MAX_PREFETCH := 3
var _ahead := {}
var _plan: Array[Vector2i] = []
var _planned_at := -INF
var _reads := {}          # Vector2i -> {task, out, node}
var _slow_log := OS.get_cmdline_user_args().has("--scatter-slow")   # testing: print pieces over 2.5 ms
var _jobs: Array = []     # [ij, node, k, tname, buf, n], or [ij, node, -1, "", null, 0] = the tile is done
# (V-013) What stands in the drawn water is left out as each tile is read (_drop_in_water). _water_ctx: what that needs
# (water_context; made in setup and read-only after, the reads run on worker threads); then what was left out so far.
const WaterMap := preload("res://scripts/water_map.gd")
const VoxelHouses := preload("res://scripts/voxel_houses.gd")
const WaterBanks := preload("res://scripts/water_banks.gd")
var _water_ctx := {}
var _water_dropped := {}
# (V-014) The reshaped banks (water_banks.gd): what stands on them is left out or stood on the new ground as each tile is
# read (_on_banks). _bank_ctx: bank_context, made in setup, read-only after.
var _bank_ctx := {}
# (V-014) Bushes and fences along the natural river and stream banks (bank_planting.gd), added as each tile is read.
const BankPlanting := preload("res://scripts/bank_planting.gd")
var _plant_ctx := {}
var _planted := {}
var _water_tiles := 0
var _water_logged := false

func setup(w: WorldData, l: MeshLib, p: Dictionary) -> void:
	world = w
	lib = l
	preset = p
	var txt := FileAccess.get_file_as_string(world.dir.path_join("buildings.json"))
	var b = JSON.parse_string(txt) if txt != "" else null
	complex_buildings = b if typeof(b) == TYPE_DICTIONARY else {}
	_water_ctx = water_context(world, lib)
	_bank_ctx = bank_context(world)
	var tp := Time.get_ticks_usec()
	_plant_ctx = BankPlanting.context(world, _water_ctx.get("rects", {}))
	if not _plant_ctx.is_empty():
		print("Bank planting (V-014): context %.0f ms" % ((Time.get_ticks_usec() - tp) / 1000.0))
	_planted = {}
	_water_dropped = {}
	_water_tiles = 0
	_water_logged = false
	# The hedge materials load their photo textures (2048 px, mipmapped) the first time a hedge is shown:
	# ~0.7 s, which froze the ride's intro. Made here instead, while the world loads (they are kept).
	if HedgeRows.available():
		HedgeRows.material(false)
		HedgeRows.material(true)

func clear() -> void:
	for jn in hedge_jobs:
		WorkerThreadPool.wait_for_task_completion(jn[0].task)
	hedge_jobs.clear()
	for ij in _reads:
		WorkerThreadPool.wait_for_task_completion(_reads[ij]["task"])
	_reads.clear()
	_jobs.clear()
	_ahead.clear()
	_plan.clear()
	_planned_at = -INF
	for ij in tiles:
		tiles[ij]["node"].queue_free()
	tiles.clear()

# Called only when current terrain and scenery have no outstanding work.
# Sample the route rather than projecting the heading through corners.
func prefetch_route(cam: Vector3, s: float, speed: float, finish: float) -> void:
	if speed <= 0.0 or world.length <= 0.0:
		return
	var far: float = preset["scatter"]
	var ts := world.tile_size
	if absf(s - _planned_at) >= 12.0:
		_planned_at = s
		_plan.clear()
		var horizon := clampf(speed * 6.0, 48.0, 150.0)
		var radius := ceili(far / ts)
		var samples := ceili(horizon / 32.0)
		for step in range(1, samples + 1):
			var next := s + horizon * step / samples
			if finish >= 0.0:
				next = minf(next, finish)
			elif world.closed:
				next = fposmod(next, world.length)
			var pos: Vector3 = world.pose_at(next)["pos"]
			var center := Vector2i(floori(pos.x / ts), floori(pos.z / ts))
			for j in range(center.y - radius, center.y + radius + 1):
				for i in range(center.x - radius, center.x + radius + 1):
					var ij := Vector2i(i, j)
					if (tiles.has(ij) and not _ahead.has(ij)) or ij in _plan:
						continue
					var origin := Vector2(i * ts, j * ts)
					if _rect_dist(pos, origin, ts) < far and _rect_dist(cam, origin, ts) < far + 400.0 \
							and world.tile_exists(ij) and world.owns_tile(ij):
						_plan.append(ij)
		# Release predictions made obsolete by turns, jumps or route changes.
		for ij in _ahead.keys():
			if ij not in _plan:
				tiles[ij]["node"].queue_free()
				tiles.erase(ij)
				_ahead.erase(ij)
	if _ahead.size() >= MAX_PREFETCH:
		return
	for ij in _plan:
		if not tiles.has(ij) and _rect_dist(cam, Vector2(ij.x * ts, ij.y * ts), ts) < far + 400.0:
			_load_tile(ij, true)
			break

func update(cam: Vector3, budget_ms: float) -> int:
	var t0 := Time.get_ticks_usec()
	var far: float = preset["scatter"]
	var ts := world.tile_size
	var pending: Array = []
	var ci := int(floor(cam.x / ts))
	var cj := int(floor(cam.z / ts))
	var r := int(ceil(far / ts)) + 1
	for j in range(cj - r, cj + r + 1):
		for i in range(ci - r, ci + r + 1):
			var ij := Vector2i(i, j)
			if not world.tile_exists(ij) or tiles.has(ij) or not world.owns_tile(ij):   # (journeys: another section's tile)
				continue
			var d := _rect_dist(cam, Vector2(i * ts, j * ts), ts)
			if d < far:
				pending.append([d, ij])
	for ij in tiles.keys():
		var distance := _rect_dist(cam, Vector2(ij.x * ts, ij.y * ts), ts)
		if distance < far and _ahead.has(ij):
			_ahead.erase(ij)
			tiles[ij]["node"].visible = true
			tiles[ij]["node"].process_mode = Node.PROCESS_MODE_INHERIT
		if distance > far + 400.0:
			_ahead.erase(ij)
			tiles[ij]["node"].queue_free()
			tiles.erase(ij)          # (its read, if still going, is discarded when it finishes)
	pending.sort_custom(func(a, b): return a[0] < b[0])
	var loaded := 0
	for item in pending:
		if _reads.has(item[1]):
			continue  # Drain an obsolete read before reusing this tile key after a jump.
		if _reads.size() >= MAX_READS:
			break
		_load_tile(item[1])
		loaded += 1
	_collect_reads(cam)
	# Make the waiting pieces, nearest tile first, until the budget is spent (always at least one).
	var made := 0
	while not _jobs.is_empty():
		# Spread speculative node creation across frames. Active scenery
		# keeps its normal budget and sorts before more distant tiles.
		var limit := minf(budget_ms, 0.65) if _ahead.has(_jobs[0][0]) else budget_ms
		if made > 0 and (Time.get_ticks_usec() - t0) / 1000.0 > limit:
			break
		var tj := Time.get_ticks_usec()
		var jb: Array = _jobs.pop_front()
		_run_job(jb)
		if _slow_log and Time.get_ticks_usec() - tj > 2500:
			print("SCATTER_SLOW job %s %s n %d: %.1f ms" % [jb[0], jb[3], int(jb[5]), (Time.get_ticks_usec() - tj) / 1000.0])
		made += 1
	var th := Time.get_ticks_usec()
	_finish_hedges()
	if _slow_log and Time.get_ticks_usec() - th > 2500:
		print("SCATTER_SLOW hedges finished: %.1f ms" % ((Time.get_ticks_usec() - th) / 1000.0))
	# Per-cell LOD.
	var half := ts * 0.5
	for ij in tiles:
		var cells: Array = tiles[ij]["cells"]
		for k in 4:
			var cell: Dictionary = cells[k]
			var origin := Vector2(ij.x * ts + (k % 2) * half, ij.y * ts + (k / 2) * half)
			var d := _rect_dist(cam, origin, half)
			var show := d < far
			# All groups keep their current LOD inside [lo, hi). New scenery
			# (including worker-built hedges) appends groups and invalidates the interval.
			var groups: Array = cell["groups"]
			if cell["show"] == show and groups.size() == cell["checked"] and d >= cell["lo"] and d < cell["hi"]:
				continue
			var lo := 0.0
			var hi := INF
			for g in groups:
				var threshold := float(g["dist"])
				var is_near := d < threshold
				if is_near:
					hi = minf(hi, threshold)
				else:
					lo = maxf(lo, threshold)
				var key := int(show) * 2 + int(is_near)
				if g["state"] != key:
					g["state"] = key
					for mmi in g["near"]:
						mmi.visible = show and is_near
					for mmi in g["far"]:
						mmi.visible = show and not is_near
			cell["checked"] = groups.size()
			cell["lo"] = lo
			cell["hi"] = hi
			if cell["show"] != show:
				cell["show"] = show
				for mmi in cell["props"]:
					mmi.visible = show
	var left := pending.size() - loaded + _reads.size() + _jobs.size() + hedge_jobs.size()
	if left == 0 and not _water_logged and _water_tiles > 0:
		_water_logged = true          # once a world, when the first tiles are all made
		_log_water()
	return left

## The tile's scenery is all made (its file read and every piece built; hedges may still be growing).
func tile_ready(ij: Vector2i) -> bool:
	return tiles.has(ij) and bool(tiles[ij].get("ready", false))

## Finished file reads become jobs: one per type and cell, then a last one that marks the tile ready.
func _collect_reads(cam: Vector3) -> void:
	var added := false
	for ij in _reads.keys():
		var rd: Dictionary = _reads[ij]
		if not WorkerThreadPool.is_task_completed(rd["task"]):
			continue
		WorkerThreadPool.wait_for_task_completion(rd["task"])
		_reads.erase(ij)
		var node: Node3D = rd["node"]
		if not tiles.has(ij) or tiles[ij]["node"] != node:
			continue                 # unloaded while it was being read
		if rd["out"].has("water_dropped"):
			_water_tiles += 1
			var wd: Dictionary = rd["out"]["water_dropped"]
			for t in wd:
				_water_dropped[t] = int(_water_dropped.get(t, 0)) + int(wd[t])
		if rd["out"].has("planted"):
			var pl: Dictionary = rd["out"]["planted"]
			if pl.size() > 1:
				_planted["tiles"] = int(_planted.get("tiles", 0)) + 1
			for t in pl:
				_planted[t] = _planted.get(t, 0) + pl[t]
		var hedge_bufs := {}
		for ent in rd["out"].get("types", []):
			var tname: String = ent[0]
			if _skip_types().has(tname) or (_skip_types().has("tree") and tname.begins_with("tree_")) \
					or (_skip_types().has("house") and tname.begins_with("house_")):
				continue          # testing: --hide-types=... (what each kind of scenery costs the frame)
			if tname in HEDGE_TYPES and HedgeRows.available():
				# (HD industry: no hedge across an industrial yard)
				hedge_bufs[tname] = HdIndustry.filter(world, node.position, ent[3], (ent[3] as PackedFloat32Array).size() / 16)
				continue
			for k in 4:
				var n: int = ent[2][k]
				if n > 0:
					_jobs.append([ij, node, k, tname, ent[1][k], n])
		if not hedge_bufs.is_empty():
			hedge_jobs.append([HedgeRows.start(world, ij, hedge_bufs), node])
		_jobs.append([ij, node, -1, "", null, 0])
		added = true
	if added:
		var ts := world.tile_size
		_jobs.sort_custom(func(a, b): return _rect_dist(cam, Vector2(a[0].x * ts, a[0].y * ts), ts) \
			< _rect_dist(cam, Vector2(b[0].x * ts, b[0].y * ts), ts))

func _run_job(job: Array) -> void:
	var ij: Vector2i = job[0]
	var node: Node3D = job[1]
	if not tiles.has(ij) or tiles[ij]["node"] != node or not is_instance_valid(node):
		return                       # the tile went (out of range) before this piece was made
	if int(job[2]) < 0:
		_add_complex_buildings(node, ij)
		tiles[ij]["ready"] = true
		return
	_add_type(node, tiles[ij]["cells"][int(job[2])], job[3], job[4], int(job[5]))

## Hand finished hedge jobs' meshes to their tile's cells (near leafy mesh / far plain core).
func _finish_hedges() -> void:
	var keep: Array = []
	for jn in hedge_jobs:
		var job = jn[0]
		if not HedgeRows.done(job):
			keep.append(jn)
			continue
		var node: Node3D = jn[1]
		if not tiles.has(job.ij) or tiles[job.ij]["node"] != node or not is_instance_valid(node):
			continue
		var cells: Array = tiles[job.ij]["cells"]
		for tname in job.out:
			var mat := HedgeRows.material(tname == "hedge_low")
			var per_cell: Array = job.out[tname]
			for k in 4:
				var near_list: Array = []
				var far_list: Array = []
				for lod in 2:
					var arr = per_cell[k][lod]
					if arr == null:
						continue
					var mesh: ArrayMesh = arr if arr is ArrayMesh else null   # made by the hedge job's worker
					if mesh == null:
						mesh = ArrayMesh.new()
						mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
					mesh.surface_set_material(0, mat)
					var mi := MeshInstance3D.new()
					mi.mesh = mesh
					mi.visible = false
					node.add_child(mi)
					if lod == 0:
						near_list.append(mi)
					else:
						_prop_range(mi, tname)
						far_list.append(mi)
				if near_list.size() + far_list.size() > 0:
					# (HD-2D, 29 Nov 2026: a job without a near version - the lite / far-only build - must show its
					# far body close up too; with the near distance it showed nothing within ~120 m of the camera)
					(cells[k] as Dictionary)["groups"].append({"near": near_list, "far": far_list,
						"dist": 0.0 if near_list.is_empty() else float(HEDGE_NEAR[tname]) * Settings.lod_for("hedge", preset), "state": null})
		if _hedge_logged < 3:
			_hedge_logged += 1
			print("Hedges tile %s: %s, %.0f ms (worker)" % [job.ij, job.stats, job.stats.get("ms", 0.0)])
	hedge_jobs = keep

static func _rect_dist(cam: Vector3, origin: Vector2, size: float) -> float:
	var dx := maxf(maxf(origin.x - cam.x, 0.0), cam.x - (origin.x + size))
	var dz := maxf(maxf(origin.y - cam.z, 0.0), cam.z - (origin.y + size))
	return sqrt(dx * dx + dz * dz)

func _load_tile(ij: Vector2i, ahead := false) -> void:
	var node := Node3D.new()
	if ahead:
		_ahead[ij] = true
		node.visible = false
		node.process_mode = Node.PROCESS_MODE_DISABLED
	node.position = Vector3(ij.x * world.tile_size, 0, ij.y * world.tile_size)
	add_child(node)
	var cells: Array = []
	for k in 4:
		cells.append({"show": null, "groups": [], "props": [], "checked": -1, "lo": 0.0, "hi": INF})
	tiles[ij] = {"node": node, "cells": cells, "ready": false}
	var out := {}
	_reads[ij] = {"task": WorkerThreadPool.add_task(_read_tile.bind(world.tile_path(ij, ".inst"), out, _water_ctx,
		Vector2(node.position.x, node.position.z), _bank_ctx, _plant_ctx)), "out": out, "node": node}

## Worker thread: read and unpack a tile's .inst file into out["types"] = [[name, per-cell buffers (4),
## per-cell counts (4), the whole buffer], ...]. Only file and packed-array work: no nodes.
## water: water_context (V-013; {} = keep everything), org: the tile's corner (x, z). What it leaves out of the water:
## out["water_dropped"] = type -> count.
## plant: BankPlanting.context ({} = none): the natural banks' bushes and fences added (out["planted"] = type -> count).
static func _read_tile(path: String, out: Dictionary, water := {}, org := Vector2.ZERO, banks := {}, plant := {}) -> void:
	var read: Array = []
	if FileAccess.file_exists(path):
		var bytes := FileAccess.get_file_as_bytes(path)
		var raw := bytes.slice(4).decompress(bytes.decode_u32(0), FileAccess.COMPRESSION_DEFLATE)
		var o := 0
		var ntypes := raw.decode_u32(o); o += 4
		for t in ntypes:
			var nlen := raw.decode_u8(o); o += 1
			var tname := raw.slice(o, o + nlen).get_string_from_utf8(); o += nlen
			var count := raw.decode_u32(o); o += 4
			var stride := raw.decode_u32(o); o += 4
			var cell_counts: Array = []
			for k in 4:
				cell_counts.append(raw.decode_u32(o)); o += 4
			var data := raw.slice(o, o + count * stride * 4).to_float32_array()
			o += count * stride * 4
			read.append([tname, cell_counts, data, stride])
	if not water.is_empty():
		var dropped := {}
		_drop_in_water(read, water, org, dropped)
		out["water_dropped"] = dropped
	if not banks.is_empty():
		var gone := {}
		_on_banks(read, banks, org, path, gone)
		out["bank_dropped"] = gone
	if not plant.is_empty():
		var ts := float(plant["tile"])
		out["planted"] = BankPlanting.plant(plant, Vector2i(roundi(org.x / ts), roundi(org.y / ts)), org, read)
	var types: Array = []
	for r in read:
		var cell_counts: Array = r[1]
		var data: PackedFloat32Array = r[2]
		var stride: int = r[3]
		var bufs: Array = []
		var start := 0
		for k in 4:
			var n: int = cell_counts[k]
			bufs.append(data.slice(start * stride, (start + n) * stride) if n > 0 else PackedFloat32Array())
			start += n
		types.append([r[0], bufs, cell_counts, data])
	out["types"] = types

# --- V-013: nothing in the water ------------------------------------------------------------------------------------
## house_wall boxes with this alpha (the builder's STYLE_BLANK) are paving slabs and porches, not buildings
const WATER_BLANK := 0.6
## m: how far round a tile's corner square its instances' footprints can reach (a back-row house stands up to ~40 m
## outside its tile, and its plot and the bank clearance reach ~20 m past that)
const WATER_REACH := 64.0
## m round a building left out of the water: what stands in that (its roof, chimneys, porch, drive, garden) goes too
const WATER_GROW := 1.5
## types that go with a building left out (their origin within WATER_GROW of it, and not on a building kept): roofs,
## chimneys and porches only so; the garden's walls, piers, gateposts, hedges, fences and gates, and the drive, also
## when they stand in the water themselves
const WATER_WITH := ["house_roof", "house_roof_hip", "chimney", "house_wall", "house_wall_flat", "garden_wall", "garden_pier",
	"gatepost", "gatepost_wood", "hedge_low", "fence_rail", "fence_post", "field_gate"]

## What _drop_in_water needs, made once a world (setup): the drawn water (WorldData.water_map) and, per house type, the
## ground its model covers as drawn, in the house frame (x across, z toward the road; Rect2 position = (x0, z0)): Voxel
## Village plots (voxel_houses.gd), the plot models' own boxes; kit models (--no-voxel-houses), the model with its kit
## card's front garden up to the pavement. Types drawn as nothing (the kit garages among voxel plots) are left as they
## are. {} when the world has no water. assets: where the kit cards are ("" = Settings.assets_dir(); tests have none).
static func water_context(w: WorldData, l: MeshLib, assets := "") -> Dictionary:
	var map: WaterMap = w.water_map()
	if map.is_empty():
		return {}
	var vox: Dictionary = l.get_meta("voxel_types", {}) if l.has_meta("voxel_types") else {}
	var rects := {}
	var names := {}
	for k in l.near.keys() + l.lod_variants.keys():
		names[str(k)] = true
	for tname: String in names:
		if not tname.begins_with("house_") or tname in ["house_wall", "house_wall_flat", "house_roof", "house_roof_hip"]:
			continue
		var meshes: Array = l.lod_variants.get(tname, [])
		if meshes.is_empty() and l.near.has(tname):
			meshes = [l.near[tname]]
		var have := false
		var r := Rect2()
		for m in meshes:
			if not (m is Mesh):
				continue
			var ab: AABB = (m as Mesh).get_aabb()
			if ab.size.x * ab.size.z < 0.5:
				continue            # (drawn as nothing)
			var mr := Rect2(ab.position.x, ab.position.z, ab.size.x, ab.size.z)
			r = r.merge(mr) if have else mr
			have = true
		if not have:
			continue
		if not vox.has(tname) and tname.contains(":"):
			var card := VoxelHouses._card(tname.get_slice(":", 0), tname.get_slice(":", 1), assets)
			if card.has("width"):
				r = r.merge(card_rect(card))
		rects[tname] = r
	return {"map": map, "rects": rects, "tile": w.tile_size, "skip": _skip_types()}

## A kit card's house with its front garden, in the house frame (the builder puts the house front on z = 0 and the back
## of the pavement on z = card front: houses.py model_front).
static func card_rect(card: Dictionary) -> Rect2:
	var w := float(card.get("width", 0.0))
	var d := float(card.get("depth", 0.0))
	return Rect2(-w * 0.5, -d, w, d + float(card.get("front", 0.2)))

## Leave out what stands in the water the game draws (V-013, Chris, 19 Dec 2026: "i saw a house in the canal on my so
## route"), on worlds built before the builder kept clear of it:
##   houses (their plot or model as drawn: water_context) and the builder's own buildings (house_wall boxes: barns,
##     flats, cottages, garages): the whole footprint, with the bank clearance (water_map.gd CLEAR_*);
##   what goes with a building left out (WATER_WITH within WATER_GROW of it: roof, chimneys, porch, drive, garden walls,
##     hedges, fences and gates), unless it stands on the footprint of a building kept (a neighbour's garden);
##   paving slabs (drives, paths, porches): any part of the slab in the water (no bank clearance);
##   everything else (trees, bushes, crags, rocks, hedges, walls, fences, animals...): its origin in the water, unless
##     it stands more than water_map.gd ABOVE over that water (an embankment, or hillside inside a lake's outline).
## types: [[name, per-cell counts (4), whole buffer, stride]] (tile-local; org = the tile's corner), changed in place;
## dropped: type -> count, added to. Worker thread: reads ctx and the map only.
static func _drop_in_water(types: Array, ctx: Dictionary, org: Vector2, dropped: Dictionary) -> void:
	var map: WaterMap = ctx["map"]
	var ts := float(ctx["tile"])
	var area := Rect2(org, Vector2(ts, ts)).grow(WATER_REACH)
	if not map.near_box(area):
		return
	var grid := map.wet_grid(area)
	var c0: Vector2i = grid["c0"]
	var gnx: int = grid["nx"]
	var gnz: int = grid["nz"]
	var wet: PackedByteArray = grid["wet"]
	var rects: Dictionary = ctx["rects"]
	var skip: Dictionary = ctx.get("skip", {})
	var gone: Array = []          # grown outlines of the buildings left out
	var kept: Array = []          # footprints of the buildings kept
	var keeps := {}               # type index -> PackedByteArray (1 = keep)
	var done := {}                # type index -> PackedByteArray (1 = decided in the first pass)
	# 1. buildings (what goes with them needs their outlines)
	for ti in types.size():
		var tname: String = types[ti][0]
		var house := rects.has(tname)
		var boxes := tname == "house_wall" or tname == "house_wall_flat"
		if (not house and not boxes) or skip.has(tname) or int(types[ti][3]) != 16:
			continue
		var data: PackedFloat32Array = types[ti][2]
		var n := data.size() / 16
		var keep := PackedByteArray()
		keep.resize(n)
		keep.fill(1)
		var seen := PackedByteArray()
		seen.resize(n)
		for i in n:
			var o := i * 16
			if boxes and absf(data[o + 15] - WATER_BLANK) < 0.05:
				continue          # paving / porch: the second pass
			seen[i] = 1
			var poly := _footprint(data, o, org, rects.get(tname), 0.0)
			if map.poly_near(poly, 0.0, data[o + 7]):
				keep[i] = 0
				gone.append(_footprint(data, o, org, rects.get(tname), WATER_GROW))
			else:
				kept.append(poly)
		keeps[ti] = keep
		done[ti] = seen
	# (only the kept buildings beside one left out can shelter what stands near it)
	var near_kept: Array = []
	if not gone.is_empty():
		var reach := _poly_box(gone[0])
		for g: PackedVector2Array in gone:
			reach = reach.merge(_poly_box(g))
		for k: PackedVector2Array in kept:
			if reach.intersects(_poly_box(k)):
				near_kept.append(k)
	# 2. the rest
	for ti in types.size():
		var tname: String = types[ti][0]
		if skip.has(tname) or (tname.begins_with("house_") and not rects.has(tname) and tname not in WATER_WITH):
			continue                  # (not drawn: left as they are)
		if int(types[ti][3]) != 16:
			continue                  # (only the builder's 16-float instances: Instances.add)
		var data: PackedFloat32Array = types[ti][2]
		var n := data.size() / 16
		var keep: PackedByteArray = keeps.get(ti, PackedByteArray())
		var seen: PackedByteArray = done.get(ti, PackedByteArray())
		if keep.is_empty():
			keep.resize(n)
			keep.fill(1)
			seen.resize(n)
		var with := tname in WATER_WITH
		var on_top := tname in ["house_roof", "house_roof_hip", "chimney"]
		var slabs := tname == "house_wall" or tname == "house_wall_flat"
		for i in n:
			if seen[i] == 1:
				continue
			var o := i * 16
			var x := data[o + 3] + org.x
			var z := data[o + 11] + org.y
			if with and not gone.is_empty() and _in_any(Vector2(x, z), gone) and not _in_any(Vector2(x, z), near_kept):
				keep[i] = 0
				continue
			if on_top:
				continue
			if slabs:
				if map.poly_near(_footprint(data, o, org, null, 0.0), 0.0, data[o + 7], false):
					keep[i] = 0
				continue
			var cx := floori(x / WaterMap.CELL) - c0.x
			var cz := floori(z / WaterMap.CELL) - c0.y
			if cx < 0 or cz < 0 or cx >= gnx or cz >= gnz or wet[cz * gnx + cx] == 0:
				continue
			if map.in_water(x, z, data[o + 7]):
				keep[i] = 0
		keeps[ti] = keep
	# 3. rebuild the buffers that lost something (cell order kept; each run of kept instances copied at once)
	for ti in keeps:
		var keep: PackedByteArray = keeps[ti]
		if keep.count(0) == 0:
			continue
		var tname: String = types[ti][0]
		var cell_counts: Array = types[ti][1]
		var data: PackedFloat32Array = types[ti][2]
		var stride: int = types[ti][3]
		var out := PackedFloat32Array()
		var counts: Array = []
		var i := 0
		for k in 4:
			var end := i + int(cell_counts[k])
			var kept_n := 0
			while i < end:
				if keep[i] == 0:
					i += 1
					continue
				var run := i
				while i < end and keep[i] == 1:
					i += 1
				out.append_array(data.slice(run * stride, i * stride))
				kept_n += i - run
			counts.append(kept_n)
		dropped[tname] = int(dropped.get(tname, 0)) + keep.count(0)
		types[ti][1] = counts
		types[ti][2] = out

# --- V-014: what stands on the reshaped banks ----------------------------------------------------------------------
## Types left out of a bank's grass strip (the water, coping and towpath lose everything): crags and rocks, hedges,
## walls, fences, gates, stiles and buildings
const BANK_GONE := ["crag", "rock", "wall", "wire_fence", "field_gate", "stile", "garden_wall", "garden_pier"]
const BANK_GONE_PREFIX := ["hedge", "fence_", "gatepost", "house_"]

## What _on_banks needs (setup): the plan, and the types that drape themselves over the edited heights (HD walls, the
## pixel wire fence, continuous hedges) so are not moved. {} without banks.
static func bank_context(w: WorldData) -> Dictionary:
	if w.banks == null:
		return {}
	var drape := {}
	if HdWalls.active():
		drape["wall"] = true
	if HdWire.active():
		drape["wire_fence"] = true
	if HedgeRows.available():
		drape["hedge"] = true
		drape["hedge_low"] = true
	return {"banks": w.banks, "tile": w.tile_size, "drape": drape}

## (V-014, spec 5.12) Instances on a tile the banks reshaped: on the water, coping or gravel towpath: left out; on a grass
## strip: BANK_GONE types left out, the rest stood on the strip at the height they stood over the old ground; elsewhere
## moved by the ground's change (bilinear), except crags and rocks where it changed by more than 0.3 m (left out) and
## the draping types; a building whose footprint's corners change by more than 0.25 m between them is left out, else
## moved by their mean. types as _drop_in_water; gone: type -> count, added to. Worker thread: reads the plan only.
static func _on_banks(types: Array, ctx: Dictionary, org: Vector2, path: String, gone: Dictionary) -> void:
	var banks = ctx["banks"]
	var ts := float(ctx["tile"])
	var ij := Vector2i(roundi(org.x / ts), roundi(org.y / ts))
	if not banks.has_tile(ij):
		return
	var drape: Dictionary = ctx["drape"]
	var n: int = banks.tile_n()
	var res: float = banks.tile_res()
	var delta: PackedFloat32Array = banks.delta_grid(ij)
	var g_old := PackedFloat32Array()
	for ti in types.size():
		var tname: String = types[ti][0]
		if int(types[ti][3]) != 16:
			continue
		var data: PackedFloat32Array = types[ti][2]
		var cnt := data.size() / 16
		var keep := PackedByteArray()
		keep.resize(cnt)
		keep.fill(1)
		var removable := tname in BANK_GONE
		for pre in BANK_GONE_PREFIX:
			if tname.begins_with(pre):
				removable = true
		var rocky := tname == "crag" or tname == "rock"
		var building := tname.begins_with("house_")
		var moved := false
		for i in cnt:
			var o := i * 16
			var lx := data[o + 3]
			var lz := data[o + 11]
			var zone: int = banks.zone_at(lx + org.x, lz + org.y)
			if zone >= WaterBanks.Z_GRAVEL or (zone == WaterBanks.Z_GRASS and removable):
				keep[i] = 0
				continue
			if zone == WaterBanks.Z_GRASS:
				if g_old.is_empty():
					g_old = WorldData.read_zf32(path.get_basename() + ".zf32")
				if g_old.size() == n * n:
					var top: float = banks.strip_top_at(lx + org.x, lz + org.y)
					if not is_nan(top):
						data[o + 7] = top + (data[o + 7] - WorldData._bilinear(g_old, n, n, lx / res, lz / res))
						moved = true
				continue
			if drape.has(tname):
				continue
			var dy := WorldData._bilinear(delta, n, n, lx / res, lz / res)
			if building:
				var lo := dy
				var hi := dy
				for c in _footprint(data, o, Vector2.ZERO, null, 0.0):
					var dc := WorldData._bilinear(delta, n, n, c.x / res, c.y / res)
					lo = minf(lo, dc)
					hi = maxf(hi, dc)
				if hi - lo > 0.25:
					keep[i] = 0
					continue
				dy = (lo + hi) * 0.5
			elif rocky and absf(dy) > 0.3:
				keep[i] = 0
				continue
			if absf(dy) > 0.0005:
				data[o + 7] += dy
				moved = true
		if moved:
			types[ti][2] = data
		if keep.count(0) > 0:
			var cell_counts: Array = types[ti][1]
			var out := PackedFloat32Array()
			var counts: Array = []
			var i := 0
			for k in 4:
				var end := i + int(cell_counts[k])
				var kept_n := 0
				while i < end:
					if keep[i] == 1:
						out.append_array(data.slice(i * 16, (i + 1) * 16))
						kept_n += 1
					i += 1
				counts.append(kept_n)
			gone[tname] = int(gone.get(tname, 0)) + keep.count(0)
			types[ti][1] = counts
			types[ti][2] = out

static func _in_any(p: Vector2, polys: Array) -> bool:
	for g: PackedVector2Array in polys:
		if Geometry2D.is_point_in_polygon(p, g):
			return true
	return false

static func _poly_box(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r

## An instance's footprint (world x, z): a house type's drawn rect (Rect2 in its frame) placed by its basis, or (rect
## null) the unit box its basis scales (house_wall); grown by `grow` m all round.
static func _footprint(data: PackedFloat32Array, o: int, org: Vector2, rect, grow: float) -> PackedVector2Array:
	var c := Vector2(data[o + 3] + org.x, data[o + 11] + org.y)
	var ax := Vector2(data[o], data[o + 8])
	var az := Vector2(data[o + 2], data[o + 10])
	var r: Rect2
	if rect == null:
		r = Rect2(-0.5 * ax.length(), -0.5 * az.length(), ax.length(), az.length())
	else:
		r = rect
	ax = ax.normalized()
	az = az.normalized()
	r = r.grow(grow)
	return PackedVector2Array([c + ax * r.position.x + az * r.position.y, c + ax * r.end.x + az * r.position.y,
		c + ax * r.end.x + az * r.end.y, c + ax * r.position.x + az * r.end.y])

## A buildings.json outline (tile-local points; org = the tile's corner) that stands in or by the drawn water (V-013).
static func outline_in_water(ctx: Dictionary, b: Dictionary, org: Vector2) -> bool:
	if ctx.is_empty():
		return false
	var poly := PackedVector2Array()
	for p in b.get("pts", []):
		poly.append(Vector2(float(p[0]) + org.x, float(p[1]) + org.y))
	return poly.size() >= 3 and (ctx["map"] as WaterMap).poly_near(poly, 0.0, float(b.get("base", NAN)))

func _log_water() -> void:
	var by := {}
	for t in _water_dropped:
		var base := str(t).get_slice(":", 0)
		by[base] = int(by.get(base, 0)) + int(_water_dropped[t])
	var names: Array = by.keys()
	names.sort()
	var parts: Array = names.map(func(t): return "%s %d" % [t, by[t]])
	print("Water (V-013): left out of the drawn water in the first %d tiles: %s" % [_water_tiles,
		", ".join(parts) if not parts.is_empty() else "nothing"])
	if not _plant_ctx.is_empty():
		print("Bank planting (V-014): natural river %.2f km, stream %.2f km; in the first %d tiles (%d planted): bush %d, gorse %d, wire fence %d, rail %d (%.0f m of fence); worker %.0f ms" % [
			float(_plant_ctx["km"]["river"]), float(_plant_ctx["km"]["stream"]), _water_tiles, int(_planted.get("tiles", 0)),
			int(_planted.get("bush", 0)), int(_planted.get("gorse", 0)), int(_planted.get("wire_fence", 0)), int(_planted.get("fence_rail", 0)),
			float(_planted.get("fence_m", 0.0)), float(_planted.get("us", 0)) / 1000.0])

static var _skip: Dictionary = {}
static var _skip_read := false
static func _skip_types() -> Dictionary:
	if not _skip_read:
		_skip_read = true
		if true:      # HD-2D: lawns are painted ground
			_skip["lawn_grass"] = true   # the lite build: garden lawns were ~2M triangles a frame
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--hide-types="):
				for t in a.trim_prefix("--hide-types=").split(","):
					_skip[t] = true
	return _skip

func _make_mmi(parent: Node3D, mesh: Mesh, buf: PackedFloat32Array, n: int, shadows: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = n
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visible = false
	parent.add_child(mmi)
	return mmi

const LiveSheep := preload("res://scripts/live_sheep.gd")

## (5 Dec 2026) Two or three pixel picnic tables in front of every pub (its door side is +Z), never on a pavement or
## the road. `pub_tables` counts them; `pub_where` keeps the first few spots (world x, z) for testing.
var pub_tables := 0
var pub_signs := 0
var pub_where: Array = []
func _hd_pub_tables(node: Node3D, cell: Dictionary, tname: String, buf: PackedFloat32Array, n: int) -> void:
	var hm: Mesh = null
	if lib.lod_variants.has(tname) and not (lib.lod_variants[tname] as Array).is_empty():
		hm = lib.lod_variants[tname][0]
	elif lib.near.has(tname):
		hm = lib.near[tname]
	if hm == null:
		return
	var ab := hm.get_aabb()
	var out := PackedFloat32Array()
	var signs := PackedFloat32Array()
	var rng := RandomNumberGenerator.new()
	for i in n:
		var o := i * 16
		var ax := Vector3(buf[o], buf[o + 4], buf[o + 8])
		var az := Vector3(buf[o + 2], buf[o + 6], buf[o + 10])
		var og := Vector3(buf[o + 3], buf[o + 7], buf[o + 11])
		var axn := ax.normalized()
		var azn := az.normalized()
		rng.seed = hash(Vector3i(int(og.x * 10.0), int(og.z * 10.0), 11))
		var k := 2 + rng.randi() % 2
		# in front if there is room (pubs mostly stand right at the pavement), else a beer garden down either side
		var cands: Array[Vector3] = []
		for j in k:
			cands.append(og + ax * lerpf(ab.position.x + 1.3, ab.end.x - 1.3, (j + 0.5) / float(k)) + az * ab.end.z + azn * rng.randf_range(1.5, 2.3))
		for sx: float in [1.0, -1.0]:
			for j in 3:
				var ex := ab.end.x if sx > 0.0 else ab.position.x
				cands.append(og + ax * ex + axn * sx * rng.randf_range(1.6, 2.2) + az * lerpf(ab.end.z - 1.2, ab.position.z + 1.5, j / 2.0))
		# the pub's hanging sign on its post (batch 6, 5 Dec 2026): at the corner of the pub nearest the road (some pubs
		# turn their door to the garden), 1.1 m out from the wall, board towards the road
		if lib.near.has("pub_sign"):
			var best_d := 99.0
			var best_p := Vector3.ZERO
			var best_n := Vector3.ZERO
			for side_n: Vector3 in [Vector3(0, 0, 1), Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(-1, 0, 0)]:
				for t: float in [0.15, 0.85]:
					var lx := ab.end.x + 1.1 / ax.length() if side_n.x > 0.0 else (ab.position.x - 1.1 / ax.length() if side_n.x < 0.0 else lerpf(ab.position.x + 0.5, ab.end.x - 0.5, t))
					var lz := ab.end.z + 1.1 / az.length() if side_n.z > 0.0 else (ab.position.z - 1.1 / az.length() if side_n.z < 0.0 else lerpf(ab.position.z + 0.5, ab.end.z - 0.5, t))
					var sp := og + ax * lx + az * lz
					var swx := sp.x + node.position.x
					var swz := sp.z + node.position.z
					if world.on_road(swx, swz, 0.8) or world.in_box(swx, swz, 1.5):
						continue
					var dr := 99.0
					for r: float in [2.0, 3.0, 4.5, 6.5, 9.0, 13.0]:
						if world.on_road(swx, swz, r):
							dr = r
							break
					if dr < best_d:
						best_d = dr
						best_p = sp
						best_n = (axn * side_n.x + azn * side_n.z).normalized()
			if best_d < 99.0:
				var sb := Basis(Vector3.UP.cross(best_n).normalized(), Vector3.UP, best_n)
				signs.append_array(PackedFloat32Array([sb.x.x, sb.y.x, sb.z.x, best_p.x, sb.x.y, sb.y.y, sb.z.y, best_p.y, sb.x.z, sb.y.z, sb.z.z, best_p.z, 1, 1, 1, 1]))
		var placed := 0
		for p in cands:
			if placed >= k:
				break
			var wx := p.x + node.position.x
			var wz := p.z + node.position.z
			if HdCars.on_paving(world, wx, wz, 1.0) or world.on_road(wx, wz, 1.6) or world.in_box(wx, wz, 2.0):
				continue
			placed += 1
			var b := Basis(axn, Vector3.UP, azn).rotated(Vector3.UP, rng.randf_range(-0.25, 0.25))
			out.append_array(PackedFloat32Array([b.x.x, b.y.x, b.z.x, p.x, b.x.y, b.y.y, b.z.y, p.y, b.x.z, b.y.z, b.z.z, p.z, 1, 1, 1, 1]))
			pub_tables += 1
			if pub_where.size() < 6:
				pub_where.append(Vector2(wx, wz))
	var cnt := out.size() / 16
	if cnt > 0:
		var gm := _make_mmi(node, lib.near["picnic_table"], out, cnt, true)
		gm.visibility_range_end = 220.0 * Settings.lod_for("prop", preset)
		gm.visibility_range_end_margin = 30.0
		gm.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		cell["props"].append(gm)
		cell["show"] = null
	var sc := signs.size() / 16
	if sc > 0:
		var sm := _make_mmi(node, lib.near["pub_sign"], signs, sc, true)
		sm.visibility_range_end = 260.0 * Settings.lod_for("prop", preset)
		sm.visibility_range_end_margin = 30.0
		sm.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		cell["props"].append(sm)
		cell["show"] = null
		pub_signs += sc

## HD-2D: garden shrubs along the front of every house (bush sprites; the house's door side is +Z).
func _hd_gardens(node: Node3D, cell: Dictionary, tname: String, buf: PackedFloat32Array, n: int) -> void:
	var hm: Mesh = null
	if lib.lod_variants.has(tname) and not (lib.lod_variants[tname] as Array).is_empty():
		hm = lib.lod_variants[tname][0]
	elif lib.near.has(tname):
		hm = lib.near[tname]
	if hm == null:
		return
	var ab := hm.get_aabb()
	if ab.size.x < 3.0:
		return
	var bms: Array = lib.variant_meshes.get("bush", [lib.near["bush"]])
	var outs: Array = []
	for b in bms:
		outs.append(PackedFloat32Array())
	var rng := RandomNumberGenerator.new()
	for i in n:
		var o := i * 16
		var ax := Vector3(buf[o], buf[o + 4], buf[o + 8])
		var az := Vector3(buf[o + 2], buf[o + 6], buf[o + 10])
		var og := Vector3(buf[o + 3], buf[o + 7], buf[o + 11])
		rng.seed = hash(Vector3i(int(og.x * 10.0), int(og.z * 10.0), 7))
		for j in rng.randi_range(2, 4):
			var p := og + ax * lerpf(ab.position.x + 0.6, ab.end.x - 0.6, rng.randf()) + az * (ab.end.z + rng.randf_range(0.5, 1.3))
			var sz := rng.randf_range(0.75, 1.35)
			if HdCars.on_paving(world, p.x + node.position.x, p.z + node.position.z):    # (never on a pavement)
				paving_dropped += 1
				continue
			var k := rng.randi() % bms.size()
			var arr: PackedFloat32Array = outs[k]
			# about half of them in flower: pink, white, yellow or mauve (colour alpha 0.5 = blossom, sprite_tree.gdshader)
			var petal: Color = [Color(0.88, 0.52, 0.62), Color(0.92, 0.92, 0.86), Color(0.90, 0.76, 0.25), Color(0.66, 0.46, 0.80)][rng.randi() % 4]
			var fl := rng.randf() < 0.55
			arr.append_array(PackedFloat32Array([sz, 0, 0, p.x, 0, sz, 0, p.y, 0, 0, sz, p.z,
				petal.r if fl else 1.0, petal.g if fl else 1.0, petal.b if fl else 1.0, 0.5 if fl else 1.0]))
			outs[k] = arr
	for k in bms.size():
		var cnt: int = (outs[k] as PackedFloat32Array).size() / 16
		if cnt > 0:
			var gm := _make_mmi(node, bms[k], outs[k], cnt, true)
			_prop_range(gm, "bush")
			cell["props"].append(gm)
			cell["show"] = null

## HD-2D drystone walls (hd_walls.gd, wall track): the cell's wall pieces become runs with coping stones and foot
## plants, built on a worker; --no-hd-walls keeps the old wall.
const HdWalls := preload("res://scripts/hd_walls.gd")
const HdWire := preload("res://scripts/hd_wire.gd")
const HdCars := preload("res://scripts/hd_cars.gd")
const HdGrass := preload("res://scripts/hd_grass.gd")
const HdForestry := preload("res://scripts/hd_forestry.gd")
var paving_dropped := 0     # trees / bushes left out because their trunk stood on a pavement (logged)
var crop_trees_dropped := 0 # trees left out because they stood inside wheat/rapeseed/sunflower fields

func _off_paving(node: Node3D, tname: String, buf: PackedFloat32Array, n: int) -> PackedFloat32Array:
	var keep := PackedFloat32Array()
	var dropped := 0
	for idx in n:
		var o := idx * 16
		if HdCars.on_paving(world, buf[o + 3] + node.position.x, buf[o + 11] + node.position.z):
			dropped += 1
			if paving_dropped + dropped <= 12:
				print("HD-2D trees: %s on paving left out at (%.1f, %.1f)" % [tname, buf[o + 3] + node.position.x, buf[o + 11] + node.position.z])
		else:
			keep.append_array(buf.slice(o, o + 16))
	if dropped == 0:
		return buf
	paving_dropped += dropped
	return keep

func _off_crop_fields(node: Node3D, tname: String, buf: PackedFloat32Array, n: int, include_ploughed := false) -> PackedFloat32Array:
	var keep := PackedFloat32Array()
	var dropped := 0
	for idx in n:
		var o := idx * 16
		var wx := buf[o + 3] + node.position.x
		var wz := buf[o + 11] + node.position.z
		if HdGrass.in_crop_field(world, wx, wz, include_ploughed):
			dropped += 1
			if crop_trees_dropped + dropped <= 12:
				print("HD-2D scatter: %s in crop field left out at (%.1f, %.1f)" % [tname, wx, wz])
		else:
			keep.append_array(buf.slice(o, o + 16))
	if dropped == 0:
		return buf
	crop_trees_dropped += dropped
	return keep

var _drive_mat: StandardMaterial3D = null

func _driveway_mat() -> StandardMaterial3D:
	if _drive_mat == null:
		_drive_mat = StandardMaterial3D.new()
		_drive_mat.vertex_color_use_as_albedo = true
		_drive_mat.roughness = 0.94
		_drive_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _drive_mat

## Add a gravel driveway flanked by a small trimmed hedge ONLY for isolated rural houses
## set back out in open fields (10..45 m off a rural road without pavement).
func _hd_driveways(node: Node3D, cell: Dictionary, buf: PackedFloat32Array, n: int) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var has_geom := false
	var bms: Array = lib.variant_meshes.get("bush", [lib.near["bush"]]) if lib.near.has("bush") else []
	var hedge_outs: Array = []
	for _k in bms.size():
		hedge_outs.append(PackedFloat32Array())
	var gravel_c := Color(0.45, 0.42, 0.37)
	var edge_c := Color(0.36, 0.34, 0.29)
	for idx in n:
		var o := idx * 16
		var wx := buf[o + 3] + node.position.x
		var wz := buf[o + 11] + node.position.z
		var nr := HdGrass.nearest_road_edge(world, wx, wz)
		if not bool(nr["ok"]):
			continue
		var s: float = nr["s"]
		var sd: float = nr["sd"]
		if world.zone_at(s, sd) != WorldData.ZONE_RURAL or world.pavement_at(s, sd):
			continue
		var off: float = nr["off"]
		if off < 10.0 or off > 45.0:
			continue
		var edge_w: Vector3 = nr["edge"]
		var dir: Vector3 = nr["dir"]
		var perp := Vector3(-dir.z, 0.0, dir.x)
		var total_d := Vector2(wx - edge_w.x, wz - edge_w.z).length()
		var drive_len := total_d - 3.6
		if drive_len < 4.0:
			continue
		var dw := 1.85
		var segs := maxi(2, int(ceil(drive_len / 2.6)))
		var step := drive_len / float(segs)
		# 1) Ground-following crushed-gravel driveway ribbon
		for si in segs:
			var t0 := float(si) * step
			var t1 := float(si + 1) * step
			var c0w := edge_w + dir * t0
			var c1w := edge_w + dir * t1
			var l0w := c0w - perp * dw
			var r0w := c0w + perp * dw
			var l1w := c1w - perp * dw
			var r1w := c1w + perp * dw
			var p_l0 := Vector3(l0w.x - node.position.x, Road._gh(world, l0w.x, l0w.z) + 0.05, l0w.z - node.position.z)
			var p_r0 := Vector3(r0w.x - node.position.x, Road._gh(world, r0w.x, r0w.z) + 0.05, r0w.z - node.position.z)
			var p_l1 := Vector3(l1w.x - node.position.x, Road._gh(world, l1w.x, l1w.z) + 0.05, l1w.z - node.position.z)
			var p_r1 := Vector3(r1w.x - node.position.x, Road._gh(world, r1w.x, r1w.z) + 0.05, r1w.z - node.position.z)
			st.set_normal(Vector3.UP)
			st.set_color(gravel_c if si % 2 == 0 else edge_c)
			st.add_vertex(p_l0); st.add_vertex(p_r0); st.add_vertex(p_r1)
			st.add_vertex(p_l0); st.add_vertex(p_r1); st.add_vertex(p_l1)
			has_geom = true
		# 2) Small trimmed hedge lining both sides of the rural driveway
		if not bms.is_empty():
			var hkey := absi((floori(wx * 0.5) * 73856093) ^ (floori(wz * 0.5) * 19349663))
			var hs := 1.45
			var hn := maxi(2, int(floor(drive_len / hs)))
			for side_d: float in [-1.0, 1.0]:
				for hi in range(1, hn + 1):
					var td := float(hi) * hs - 0.5
					var bw := edge_w + dir * td + perp * side_d * (dw + 0.50)
					if world.on_road(bw.x, bw.z, 0.8):
						continue
					var by := Road._gh(world, bw.x, bw.z) - 0.05
					var sz := 0.82 + 0.14 * float((hkey + hi * 17) % 5) / 4.0
					var bk := (hkey + hi) % bms.size()
					var arr: PackedFloat32Array = hedge_outs[bk]
					arr.append_array(PackedFloat32Array([sz, 0.0, 0.0, bw.x - node.position.x,
						0.0, sz, 0.0, by, 0.0, 0.0, sz, bw.z - node.position.z, 1.0, 1.0, 1.0, 1.0]))
					hedge_outs[bk] = arr
	if has_geom:
		var mi := MeshInstance3D.new()
		var dm := st.commit()
		dm.surface_set_material(0, _driveway_mat())
		mi.mesh = dm
		mi.visible = false
		mi.visibility_range_end = 420.0 * Settings.lod_for("prop", preset)
		mi.visibility_range_end_margin = 60.0
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		node.add_child(mi)
		cell["props"].append(mi)
		cell["show"] = null
	for bk in bms.size():
		var cnt: int = (hedge_outs[bk] as PackedFloat32Array).size() / 16
		if cnt > 0:
			var hm := _make_mmi(node, bms[bk], hedge_outs[bk], cnt, true)
			_prop_range(hm, "bush")
			cell["props"].append(hm)
			cell["show"] = null

const HdIndustry := preload("res://scripts/hd_industry.gd")

func _add_type(node: Node3D, cell: Dictionary, tname: String, buf: PackedFloat32Array, n: int) -> void:
	# HD industry (hd_industry.gd): nothing of the builder's (houses, gardens, walls, trees...) inside an industrial yard
	buf = HdIndustry.filter(world, node.position, buf, n)
	n = buf.size() / 16
	if n == 0:
		return
	if tname == "wall" and HdWalls.active():
		HdWalls.add(self, node, cell, buf, n)
		return
	if tname == "wire_fence" and HdWire.active():    # (hd_wire.gd: the pixel stock fence; --no-hd-wire = the old one)
		HdWire.add(self, node, cell, buf, n)
		return
	if tname.begins_with("house_"):
		# No houses standing inside wheat, rapeseed, sunflower, or ploughed farmland fields.
		buf = _off_crop_fields(node, tname, buf, n, true)
		n = buf.size() / 16
		if n == 0:
			return
		# (not along a churchyard wall or a pub's forecourt: those models bring their own planting)
		# (Voxel Village plots bring their own gardens, drives and front walls: voxel_houses.gd)
		var vox_plot: bool = lib.has_meta("voxel_types") and (lib.get_meta("voxel_types") as Dictionary).has(tname)
		if lib.near.has("bush") and not tname.begins_with("house_church") and not tname.begins_with("house_pub") and not vox_plot:
			_hd_gardens(node, cell, tname, buf, n)
		if tname.begins_with("house_pub") and lib.near.has("picnic_table"):
			_hd_pub_tables(node, cell, tname, buf, n)
		if not vox_plot:
			_hd_driveways(node, cell, buf, n)
	# No cows or sheep standing in a wheat / rapeseed / sunflower field or among the Christmas trees (hd_forestry.gd).
	if tname == "cow" or tname == "sheep":
		buf = _off_crop_fields(node, tname, buf, n)
		n = buf.size() / 16
		if n == 0:
			return
	# Sheep near the road come alive (live_sheep.gd: they bolt from the rider); the rest stay put.
	if tname == "sheep" and lib.variant_meshes.has("sheep") and not OS.get_cmdline_user_args().has("--no-live-sheep"):
		var live := PackedFloat32Array()
		var rest := PackedFloat32Array()
		var which := PackedInt32Array()
		var k := (lib.variant_meshes["sheep"] as Array).size()
		for idx in n:
			var lx := buf[idx * 16 + 3]
			var lz := buf[idx * 16 + 11]
			var seg := buf.slice(idx * 16, idx * 16 + 16)
			if world.on_road(lx + node.position.x, lz + node.position.z, LiveSheep.NEAR_ROAD):
				live.append_array(seg)
				# the same breed as the static sheep of its herd (_split_stretches, tile-local cells)
				which.append(absi((floori(lx / HERD_CELL) * 73856093) ^ (floori(lz / HERD_CELL) * 19349663)) % k)
			else:
				rest.append_array(seg)
		if not live.is_empty():
			var ls := Node3D.new()
			ls.set_script(LiveSheep)
			node.add_child(ls)
			ls.call("setup", world, node.position, live, live.size() / 16, lib.variant_meshes["sheep"], which)
		buf = rest
		n = rest.size() / 16
		if n == 0:
			return
	if tname in TREE_TYPES or tname == "bush":
		# No tree or bush trunk on a town pavement (owner, 29 Nov 2026: "No trees in pavement but they can appear on
		# verges"): the builder's trees / bushes standing on paving are left out (hd_cars.on_paving).
		buf = _off_paving(node, tname, buf, n)
		n = buf.size() / 16
		if n == 0:
			return
	if tname in TREE_TYPES:
		# No trees standing inside wheat, rapeseed, or sunflower fields.
		buf = _off_crop_fields(node, tname, buf, n)
		n = buf.size() / 16
		if n == 0:
			return
		# Conifer plantations (hd_forestry.gd): the builder's trees in the planted band are left out (its rows stand
		# there); deeper in, its broadleaves are drawn as conifers.
		var fs: Array = HdForestry.split_trees(world, node.position, tname, buf, n)
		buf = fs[0]
		n = buf.size() / 16
		var conv: PackedFloat32Array = fs[1]
		if not conv.is_empty() and lib.near.has("tree_conifer_0"):
			_add_type(node, cell, "tree_conifer_0", conv, conv.size() / 16)
		if n == 0:
			return
	if tname in TREE_TYPES:
		if lib.tree_variants.has(tname):
			# Several custom tree models for this type: deal the instances out between them.
			var tv: Array = lib.tree_variants[tname]
			var tparts := _split(buf, n, tv.size())
			for v in tv.size():
				var tn: int = (tparts[v] as PackedFloat32Array).size() / 16
				if tn > 0:
					# Each model its own group: the realistic tree-kit trees (models.gd "near_dist") go
					# to their far version sooner than the light low-poly ones.
					var dist: float = preset["near_trees"]
					if (tv[v] as Dictionary).has("near_dist"):
						dist = minf(dist, float(tv[v]["near_dist"]) * Settings.lod_for("tree", preset))
					# (the lite build: the far version only)
					cell["groups"].append({"near": [] if Settings.lite else [_make_mmi(node, tv[v]["near"], tparts[v], tn, true)],
						"far": [_make_mmi(node, tv[v]["far"], tparts[v], tn, FAR_TREE_SHADOWS)], "dist": 0.0 if Settings.lite else dist, "state": null})
			return
		cell["groups"].append({"near": [] if Settings.lite else [_make_mmi(node, lib.near[tname], buf, n, true)],
			"far": [_make_mmi(node, lib.far[tname], buf, n, FAR_TREE_SHADOWS)], "dist": 0.0 if Settings.lite else preset["near_trees"], "state": null})
		return
	if not lib.near.has(tname):
		return
	# Scanned wall sections only when chosen in the menu; otherwise the textured procedural wall.
	if lib.lod_variants.has(tname) and (tname != "wall" or Settings.scanned_walls or not lib.materials["wall"].get_shader_parameter("use_detail")):
		# Detailed custom sections close up, procedural mesh further away.
		var near_list: Array = []
		var meshes: Array = lib.lod_variants[tname]
		# Boundaries (walls, hedges, fences) keep one model along a stretch instead of changing every
		# 2 m piece; other types are dealt out round-robin.
		# Voxel Village houses (voxel_houses.gd, lib meta "voxel_types": type -> grid cell): one model per cell, and the
		# same model far away (each mesh has its own levels of detail), so a house never changes as it nears.
		var vox: Dictionary = lib.get_meta("voxel_types", {}) if lib.has_meta("voxel_types") else {}
		var parts: Array
		if vox.has(tname):
			var fin: Dictionary = lib.get_meta("voxel_finish", {}) if lib.has_meta("voxel_finish") else {}
			var fams: PackedInt32Array = fin.get(tname, PackedInt32Array())
			var tones := PackedStringArray()
			var chs := PackedStringArray()
			if world.regions != null and lib.has_meta("voxel_finish_styled"):
				# British regions (V-011): what each model shows (styles.json via voxel_houses.gd), its stone and church tag
				fams = (lib.get_meta("voxel_finish_styled") as Dictionary).get(tname, fams)
				tones = (lib.get_meta("voxel_tone", {}) as Dictionary).get(tname, tones)
				chs = (lib.get_meta("voxel_church", {}) as Dictionary).get(tname, chs)
			parts = _split_finish(buf, n, fams, float(vox[tname]), str(world.manifest.get("style", "")), node.position, tones, chs, world.regions)
		else:
			parts = _split_stretches(buf, n, meshes.size()) if tname in STRETCH_TYPES else _split(buf, n, meshes.size())
		var far_list: Array = []
		for v in meshes.size():
			var pn: int = (parts[v] as PackedFloat32Array).size() / 16
			if pn > 0:
				near_list.append(_make_mmi(node, meshes[v], parts[v], pn, true))
				if vox.has(tname):
					var fm := _make_mmi(node, meshes[v], parts[v], pn, true)
					_prop_range(fm, tname)
					far_list.append(fm)
		if far_list.is_empty():
			var far_mmi := _make_mmi(node, lib.near[tname], buf, n, true)
			_prop_range(far_mmi, tname)
			far_list = [far_mmi]
		cell["groups"].append({"near": near_list, "far": far_list, "dist": 160.0 * Settings.lod_for("house", preset), "state": null})
		return
	if lib.variant_meshes.has(tname):
		# Spread instances over the custom model variants.
		var meshes2: Array = lib.variant_meshes[tname]
		# Animals: one breed per field (every animal in the same HERD_CELL gets the same model).
		var parts2 := _split_stretches(buf, n, meshes2.size(), HERD_CELL) if tname in ["cow", "sheep"] else _split(buf, n, meshes2.size())
		for v in meshes2.size():
			var pn2: int = (parts2[v] as PackedFloat32Array).size() / 16
			if pn2 > 0:
				var vm := _make_mmi(node, meshes2[v], parts2[v], pn2, true)
				_prop_range(vm, tname)
				cell["props"].append(vm)
				cell["show"] = null      # made hidden: the next LOD pass shows it with the cell
		return
	var pmesh: Mesh = lib.near[tname]
	if tname == "gatepost" and world.regions != null and n > 0 and HdWalls.active():
		# British regions (V-011): the cell's gateway pillars in the stone of the village / region round them (hd_walls.gd)
		var mx := 0.0
		var mz := 0.0
		for idx in n:
			mx += buf[idx * 16 + 3]
			mz += buf[idx * 16 + 11]
		var gm: Mesh = HdWalls.pillar_for(world, node.position.x + mx / n, node.position.z + mz / n)
		if gm != null:
			pmesh = gm
	var mmi := _make_mmi(node, pmesh, buf, n, not (tname in NO_SHADOW))
	_prop_range(mmi, tname)
	cell["props"].append(mmi)
	# Pieces arrive over several frames (_jobs) and are made hidden; a cell already shown would never
	# show this one (drives, paths, gateposts... stayed invisible), so the next LOD pass sets it again.
	cell["show"] = null

const STRETCH_TYPES := ["wall", "hedge", "hedge_low", "fence_rail", "wire_fence"]
const STRETCH_CELL := 40.0   # m: boundary pieces in the same cell of this grid share a model
const HERD_CELL := 150.0     # m: cows / sheep in the same cell of this grid are one breed

## Deal instances into k buffers by where they stand: every instance in the same STRETCH_CELL grid
## cell gets the same variant (a hash of the cell), so a hedge or wall keeps one model for tens of
## metres (owner, 14 Nov 2026: a second hedge model; round-robin changed it every 2 m piece).
static func _split_stretches(buf: PackedFloat32Array, n: int, k: int, cell := STRETCH_CELL) -> Array:
	# Which variant each instance gets, then each buffer built once (packed arrays inside an Array
	# are copy-on-write: appending through it would copy the whole buffer every time).
	var which := PackedInt32Array()
	which.resize(n)
	for idx in n:
		var cx := floori(buf[idx * 16 + 3] / cell)
		var cz := floori(buf[idx * 16 + 11] / cell)
		which[idx] = absi((cx * 73856093) ^ (cz * 19349663)) % k
	var parts: Array = []
	for v in k:
		var p := PackedFloat32Array()
		for idx in n:
			if which[idx] == v:
				p.append_array(buf.slice(idx * 16, idx * 16 + 16))
		parts.append(p)
	return parts

## Voxel houses by area (owner: "Make villages or areas have similar styles finishes"): the world is cut into
## areas of about AREA_M with wavy edges; each area has a main finish (FIN_SHARE of its plots) and a second one,
## from the model's finish (voxel_houses.gd finish_of). A plot cell (cell m) picks its finish, then one of that
## finish's models of this house type; a type with no model of that finish falls back (FIN_FALLBACK).
## Shops and pubs (finish -1) are dealt as before.
const AREA_M := 420.0
const FIN_SHARE := 0.82
const FIN_WEIGHTS := [0.42, 0.30, 0.13, 0.15]     # red brick, light render, yellow brick, stone
const FIN_FALLBACK := [[0, 1, 2, 3], [1, 0, 2, 3], [2, 0, 1, 3], [3, 1, 0, 2]]
static func _hash01(a: int, b: int, salt: int) -> float:
	var h := (a * 73856093) ^ (b * 19349663) ^ (salt * 83492791)
	h = (h ^ (h >> 13)) * 1274126177
	return float(absi(h ^ (h >> 16)) % 100000) / 100000.0

static func _pick_fin(r: float) -> int:
	var acc := 0.0
	for f in FIN_WEIGHTS.size():
		acc += float(FIN_WEIGHTS[f])
		if r < acc:
			return f
	return 0

static func area_finish(x: float, z: float) -> Vector2i:
	# main and second finish of the area round (x, z)
	var wx := x + 95.0 * sin(z / 173.0) + 55.0 * sin(z / 61.0 + 1.3)
	var wz := z + 95.0 * sin(x / 191.0 + 0.7) + 55.0 * sin(x / 67.0)
	var ax := floori(wx / AREA_M)
	var az := floori(wz / AREA_M)
	var main := _pick_fin(_hash01(ax, az, 1))
	var second := _pick_fin(_hash01(ax, az, 2))
	if second == main:
		second = (main + 1 + int(_hash01(ax, az, 3) * 3.0)) % 4
	return Vector2i(main, second)

static func _split_finish(buf: PackedFloat32Array, n: int, fams: PackedInt32Array, cell: float, district: String, tile_offset: Vector3,
		tones := PackedStringArray(), church := PackedStringArray(), regions = null) -> Array:
	var k := fams.size()
	if k == 0 or fams[0] < 0:
		return _split_stretches(buf, n, maxi(k, 1), cell)
	if regions != null:
		return _split_regional(buf, n, fams, cell, tile_offset, tones, church, regions)
	var by_fin: Array = [[], [], [], []]
	for v in k:
		(by_fin[clampi(fams[v], 0, 3)] as Array).append(v)
	var which := PackedInt32Array()
	which.resize(n)
	for idx in n:
		var x := buf[idx * 16 + 3]
		var z := buf[idx * 16 + 11]
		var cx := floori(x / cell)
		var cz := floori(z / cell)
		var af := area_finish(x + tile_offset.x, z + tile_offset.z)
		var district_roll := _hash01(floori((x + tile_offset.x)/AREA_M), floori((z + tile_offset.z)/AREA_M), 25)
		if district == "stone" and district_roll < 0.73:
			af = Vector2i(3, af.x)
		elif district == "brick" and district_roll < 0.53:
			af = Vector2i(0, af.x)
		var f := af.x if _hash01(cx, cz, 4) < FIN_SHARE else af.y
		# Keep terrace rows cohesive, but allow more variety on detached streets.
		if cell < 30.0 and _hash01(cx,cz,18) < 0.20:
			f = af.y
		var pool: Array = []
		for g in FIN_FALLBACK[f]:
			if not (by_fin[g] as Array).is_empty():
				pool = by_fin[g]
				break
		which[idx] = int(pool[int(_hash01(cx, cz, 5) * pool.size()) % pool.size()])
	var parts: Array = []
	for v in k:
		var p := PackedFloat32Array()
		for idx in n:
			if which[idx] == v:
				p.append_array(buf.slice(idx * 16, idx * 16 + 16))
		parts.append(p)
	return parts

## British regions (V-011, docs/british_regions.md S6; world.regions): one look per village. A plot cell (the same
## cell m as above: a terrace row keeps one model) takes the palette of the village it is in (WorldRegions.house_palette
## at the cell's middle: main and second finish, the main one's share, the village's stone), or its region's default
## outside villages. The village core (within core_r of its centre) is all main finish; outside it the second finish
## comes in GROUP_M groups (a side street, the edge of a town), never as odd single houses. A stone plot takes a model
## of the village's stone (voxel_tone, from styles.json), else of a stone that stands in for it (STONE_STAND_INS; red
## sandstone: the red brick models), else the second finish: never a stone of another country. Churches (models with a
## church tag) deal by the region's church weights over the tags that have a model; a region without any deals them as
## houses. Cells are in world metres, so a village looks the same whichever tile its plots come with. No palette at all
## (a cell off the regions): the area finish of before.
const GROUP_M := 80.0
const STONE_STAND_INS := {"sand": ["sand", "grit", "lime"], "grit": ["grit", "sand"], "whin": ["whin", "grit", "sand"],
	"slate": ["slate", "grit", "sand"], "lime": ["lime", "sand"], "granite": ["granite", "lime", "sand"], "cots": ["cots"]}
static var region_cells := 0        # plot cells dealt by region (all tiles so far)
static var region_fallbacks := 0    # ... of them stone plots with no model of their stone: the second finish instead
static var _region_logged := 0

static func _split_regional(buf: PackedFloat32Array, n: int, fams: PackedInt32Array, cell: float, tile_offset: Vector3,
		tones: PackedStringArray, church: PackedStringArray, regions) -> Array:
	var k := fams.size()
	var by_fin: Array = [[], [], [], []]
	for v in k:
		(by_fin[clampi(fams[v], 0, 3)] as Array).append(v)
	# church tags that have a model, in model order -> the models with that tag
	var by_tag := {}
	if church.size() == k:
		for v in k:
			if church[v] != "":
				if not by_tag.has(church[v]):
					by_tag[church[v]] = []
				(by_tag[church[v]] as Array).append(v)
	var tags: Array = by_tag.keys()
	# stone models by their stone (voxel_tone), made once per call
	var by_tone := {}
	for v in by_fin[3]:
		var t: String = tones[int(v)] if int(v) < tones.size() else ""
		if t != "":
			if not by_tone.has(t):
				by_tone[t] = []
			(by_tone[t] as Array).append(v)
	var which := PackedInt32Array()
	which.resize(n)
	var memo := {}                  # plot cell -> model (one look per cell; the palette is fetched once per cell)
	var falls := 0
	var fell_stones := PackedStringArray()
	for idx in n:
		var cx := floori((buf[idx * 16 + 3] + tile_offset.x) / cell)
		var cz := floori((buf[idx * 16 + 11] + tile_offset.z) / cell)
		var key := Vector2i(cx, cz)
		if memo.has(key):
			which[idx] = memo[key]
			continue
		var px := (float(cx) + 0.5) * cell
		var pz := (float(cz) + 0.5) * cell
		var v := -1
		if not tags.is_empty():
			v = _church_pick(regions.region_at(px, pz), tags, by_tag, cx, cz)
		if v < 0:
			var pal: Dictionary = regions.house_palette(px, pz)
			var pool: Array = []
			if pal.is_empty():
				# off the regions (no palette here): the area finish of before, any model of it
				var af := area_finish(px, pz)
				for g in FIN_FALLBACK[af.x if _hash01(cx, cz, 4) < FIN_SHARE else af.y]:
					if not (by_fin[g] as Array).is_empty():
						pool = by_fin[g]
						break
				v = int(pool[int(_hash01(cx, cz, 5) * pool.size()) % pool.size()])
				memo[key] = v
				which[idx] = v
				continue
			var f := clampi(int(pal.get("main", 0)), 0, 3)
			var second := clampi(int(pal.get("second", f)), 0, 3)
			var stone := str(pal.get("stone", ""))
			if stone == "":
				stone = regions.stone_at(px, pz)     # (a palette without one: the region's stone)
			var outside := true
			if pal.has("core_r"):
				var dx := px - float(pal.get("x", 0.0))
				var dz := pz - float(pal.get("z", 0.0))
				var cr := float(pal["core_r"])
				outside = dx * dx + dz * dz > cr * cr
			if outside and _hash01(floori(px / GROUP_M), floori(pz / GROUP_M), 31) < 1.0 - float(pal.get("share", FIN_SHARE)):
				f = second
			if f == 3:
				pool = _stone_pool(stone, by_tone, by_fin[0])
				if pool.is_empty():
					falls += 1
					if fell_stones.size() < 4 and not fell_stones.has(stone):
						fell_stones.append(stone)
					f = second
			if pool.is_empty():
				for g in FIN_FALLBACK[f]:
					if g != 3 and not (by_fin[g] as Array).is_empty():
						pool = by_fin[g]
						break
			if pool.is_empty():
				# (a type with stone models only: its own stone, else any of them)
				pool = _stone_pool(stone, by_tone, by_fin[0])
				if pool.is_empty():
					pool = by_fin[3]
			v = int(pool[int(_hash01(cx, cz, 5) * pool.size()) % pool.size()])
		memo[key] = v
		which[idx] = v
	region_cells += memo.size()
	region_fallbacks += falls
	if falls > 0 and _region_logged < 8:
		_region_logged += 1
		print("Regional houses: %d of %d plot cells near (%.0f, %.0f) are stone with no model of their stone (%s): second finish (%d of %d cells so far)"
			% [falls, memo.size(), tile_offset.x, tile_offset.z, ", ".join(fell_stones), region_fallbacks, region_cells])
	var parts: Array = []
	for v in k:
		var p := PackedFloat32Array()
		for idx in n:
			if which[idx] == v:
				p.append_array(buf.slice(idx * 16, idx * 16 + 16))
		parts.append(p)
	return parts

## The models of a stone finish that show `stone` or the nearest stand-in for it ([] if none: the caller takes the
## second finish). Red sandstone has no stone model: the red brick ones stand in (S6).
static func _stone_pool(stone: String, by_tone: Dictionary, red_models: Array) -> Array:
	if stone == "redsand":
		return red_models
	for t in STONE_STAND_INS.get(stone, [stone]):
		if by_tone.has(t):
			return by_tone[t]
	return _NO_MODELS

const _NO_MODELS := []

## A church by its region's church weights (region "church": {dark, honey, flint, brick}) over the tags that have a
## model; -1 when the region has no weight for any of them.
static func _church_pick(rec: Dictionary, tags: Array, by_tag: Dictionary, cx: int, cz: int) -> int:
	var cw = rec.get("church")
	if typeof(cw) != TYPE_DICTIONARY:
		return -1
	var tot := 0.0
	for t in tags:
		tot += maxf(float((cw as Dictionary).get(t, 0.0)), 0.0)
	if tot <= 0.0:
		return -1
	var r := _hash01(cx, cz, 41) * tot
	var acc := 0.0
	var pool: Array = []
	for t in tags:
		var w := maxf(float((cw as Dictionary).get(t, 0.0)), 0.0)
		if w <= 0.0:
			continue
		pool = by_tag[t]
		acc += w
		if r < acc:
			break
	return int(pool[int(_hash01(cx, cz, 5) * pool.size()) % pool.size()])

## Deal instances round-robin into k buffers (one per model variant).
static func _split(buf: PackedFloat32Array, n: int, k: int) -> Array:
	# Packed arrays are copy-on-write: build each one locally, then store it.
	var parts: Array = []
	for v in k:
		var p := PackedFloat32Array()
		for idx in range(v, n, k):
			p.append_array(buf.slice(idx * 16, idx * 16 + 16))
		parts.append(p)
	return parts

func _prop_range(mmi: GeometryInstance3D, tname: String) -> void:
	if PROP_RANGE.has(tname):
		mmi.visibility_range_end = PROP_RANGE[tname] * Settings.lod_for("prop", preset)
		mmi.visibility_range_end_margin = 60.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF

func _add_complex_buildings(node: Node3D, ij: Vector2i) -> void:
	var list = complex_buildings.get("%d,%d" % [ij.x, ij.y])
	if list == null:
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for b in list:
		var pts := PackedVector2Array()
		var cx_b := 0.0
		var cz_b := 0.0
		for p in b["pts"]:
			pts.append(Vector2(p[0], p[1]))
			cx_b += float(p[0])
			cz_b += float(p[1])
		if not pts.is_empty():
			cx_b /= float(pts.size())
			cz_b /= float(pts.size())
			if HdGrass.in_crop_field(world, cx_b + node.position.x, cz_b + node.position.z, true):
				continue
		if outline_in_water(_water_ctx, b, Vector2(node.position.x, node.position.z)):
			_water_dropped["buildings.json"] = int(_water_dropped.get("buildings.json", 0)) + 1
			continue
		var base: float = b["base"]
		var top: float = b["top"]
		var wc: Array = b["wall"]
		var rc: Array = b["roof"]
		var wall_col := Color(wc[0], wc[1], wc[2])
		var roof_col := Color(rc[0], rc[1], rc[2])
		# Ensure consistent (clockwise in x/z) winding for outward walls.
		var area := 0.0
		for k in pts.size():
			var a := pts[k]
			var c := pts[(k + 1) % pts.size()]
			area += a.x * c.y - c.x * a.y
		for k in pts.size():
			var a := pts[k]
			var c := pts[(k + 1) % pts.size()]
			var edge := c - a
			var nrm := Vector3(edge.y, 0, -edge.x).normalized()
			if area < 0:
				nrm = -nrm
			var p0 := Vector3(a.x, base, a.y)
			var p1 := Vector3(c.x, base, c.y)
			var p2 := Vector3(c.x, top, c.y)
			var p3 := Vector3(a.x, top, a.y)
			st.set_color(wall_col)
			MeshLib._quad(st, p0, p1, p2, p3, nrm)
		var tris := Geometry2D.triangulate_polygon(pts)
		st.set_color(roof_col)
		for k in range(0, tris.size(), 3):
			var a := pts[tris[k]]
			var b2 := pts[tris[k + 1]]
			var c := pts[tris[k + 2]]
			MeshLib._tri(st, Vector3(a.x, top, a.y), Vector3(b2.x, top, b2.y), Vector3(c.x, top, c.y), Vector3.UP)
	var mi := MeshInstance3D.new()
	var mesh := st.commit()
	if mesh.get_surface_count() == 0:
		return
	mesh.surface_set_material(0, lib.materials["plain"])
	mi.mesh = mesh
	node.add_child(mi)

