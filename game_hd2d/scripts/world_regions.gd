class_name WorldRegions
extends RefCounted
## British regions (V-011, docs/british_regions.md S5 / S6): the world.json "regions" block the builder writes for
## British worlds (builder regions.py), and the roadside fields' stock from its "roadside" block. It says which
## building region (Cotswolds, White Peak, North Pennines, Durham coalfield ...) and which village every point of the
## world is in, so the game deals house finishes, wall stone, farmyards, churches and roadside crops by place, not by
## a hash of position. The look comes from the place, not from the route: a village keeps it whichever road you take.
##
## Made once by parse() when the world loads (WorldData.load_world; for a journey's next section that is a worker
## thread) and never changed after: every record is frozen and every lookup is a plain read, so scatter, furniture,
## hd_walls and hd_grass may ask from any thread. Lookups are O(1) reads of two byte grids (256 m cells, the builder's
## regions.CELL, one lattice for every section of a journey); a point off the grid takes the nearest cell, as the
## builder's RegionGrid.region_at does. They return the frozen records themselves (no copies: callers only read).
## Worlds without the block (built before V-011, or not in Britain) have no WorldRegions at all (WorldData.regions
## stays null) and every caller keeps its old code path.

const REGION_NONE := 255          # region grid byte: no region (not British)
const SETTLEMENT_NONE := 65535    # settlement grid uint16: in no village or town
# Finish codes as voxel_houses.gd FIN_* and the builder's regions.FIN_*.
const FIN_RED := 0
const FIN_LIGHT := 1
const FIN_YELLOW := 2
const FIN_STONE := 3

var version := 0
var source := ""                  # "builder", or "retrofit" (tools/add_regions.py)
var override := ""                # the region a test build forced (--region / VELOSCAPE_REGION), else ""
var list: Array = []              # region records (S5 "list"); a region index is an index into this
var settlements: Array = []       # settlement records (S5 "settlements")
var runs: Array = []              # [[s0, s1, region index], ...] along the route
var x0 := 0.0                     # the grid's corner in route coordinates (the builder's WorldGrid origin)
var z0 := 0.0
var cell := 256.0
var nx := 0
var nz := 0
var has_pasture := false          # the roadside block has stock runs (pasture_at)
var _region := PackedByteArray()  # nz * nx bytes, row-major z then x
var _sett := PackedByteArray()    # nz * nx uint16 little-endian (read with decode_u16(2 * i))
var _sett_by_id := {}             # settlement id -> its record
# Roadside stock per side (builder plan.pasture): run starts, ends and codes (0 no stock / arable, 1 sheep, 2 cattle).
var _p_s0: Array = [PackedFloat64Array(), PackedFloat64Array()]    # [left, right]
var _p_s1: Array = [PackedFloat64Array(), PackedFloat64Array()]
var _p_code: Array = [PackedInt32Array(), PackedInt32Array()]
var _none := {}

## The block (world.json "regions") and the manifest's "roadside" block (its "pasture_left" / "pasture_right" runs).
## null when the block is not a Dictionary: the world has no regions and the game keeps its old paths.
## (Returns a WorldRegions. Nothing in this file uses the class name as a type: a game whose class cache is older than
## this file (Veloscape.bat imports only on a fresh install) could not compile it, and world_data.gd with it; tested with
## such a cache. Callers preload the path for the same reason.)
static func parse(d, roadside = null) -> RefCounted:
	if typeof(d) != TYPE_DICTIONARY:
		return null
	var r = load("res://scripts/world_regions.gd").new()
	r._none.make_read_only()
	var dd: Dictionary = d
	r.version = int(dd.get("version", 0))
	r.source = str(dd.get("source", ""))
	r.override = str(dd.get("override", ""))
	var ls = dd.get("list", [])
	if typeof(ls) == TYPE_ARRAY:
		for rec in ls:
			r.list.append(_frozen(rec))      # (a bad record still takes its index: the grid's numbers stay right)
	var ss = dd.get("settlements", [])
	if typeof(ss) == TYPE_ARRAY:
		for i in (ss as Array).size():
			var rec: Dictionary = _frozen(ss[i])
			r.settlements.append(rec)
			if not rec.is_empty():
				r._sett_by_id[int(rec.get("id", i))] = rec
	var rn = dd.get("runs", [])
	if typeof(rn) == TYPE_ARRAY:
		r.runs = _frozen_array(rn)
	var g = dd.get("grid")
	if typeof(g) == TYPE_DICTIONARY:
		var gd: Dictionary = g
		r.x0 = float(gd.get("x0", 0.0))
		r.z0 = float(gd.get("z0", 0.0))
		r.cell = maxf(float(gd.get("cell", 256.0)), 1.0)
		r.nx = maxi(int(gd.get("nx", 0)), 0)
		r.nz = maxi(int(gd.get("nz", 0)), 0)
		var cells: int = r.nx * r.nz
		var rb := Marshalls.base64_to_raw(str(gd.get("region", ""))) if gd.has("region") else PackedByteArray()
		if rb.size() == cells and cells > 0:
			r._region = rb
		elif cells > 0:
			push_warning("World regions: region grid is %d bytes, expected %d (%d x %d): no region lookups" % [rb.size(), cells, r.nx, r.nz])
		var sb := Marshalls.base64_to_raw(str(gd.get("settlement", ""))) if gd.has("settlement") else PackedByteArray()
		if sb.size() == cells * 2 and cells > 0:
			r._sett = sb
		elif cells > 0:
			push_warning("World regions: settlement grid is %d bytes, expected %d: no village lookups" % [sb.size(), cells * 2])
	if typeof(roadside) == TYPE_DICTIONARY:
		for k in 2:
			var pr = (roadside as Dictionary).get("pasture_right" if k == 1 else "pasture_left")
			if typeof(pr) != TYPE_ARRAY:
				continue
			var a0 := PackedFloat64Array()
			var a1 := PackedFloat64Array()
			var ac := PackedInt32Array()
			for run in pr:
				if typeof(run) != TYPE_ARRAY or (run as Array).size() < 3:
					continue
				a0.append(float(run[0]))
				a1.append(float(run[1]))
				ac.append(int(run[2]))
			r._p_s0[k] = a0
			r._p_s1[k] = a1
			r._p_code[k] = ac
			if not a0.is_empty():
				r.has_pasture = true
	return r

## A deep copy that no one can change (records are handed out by reference).
static func _frozen(v) -> Dictionary:
	if typeof(v) != TYPE_DICTIONARY:
		var e := {}
		e.make_read_only()
		return e
	var c: Dictionary = (v as Dictionary).duplicate(true)
	_freeze(c)
	return c

static func _frozen_array(v: Array) -> Array:
	var c: Array = v.duplicate(true)
	_freeze(c)
	return c

static func _freeze(v) -> void:
	if typeof(v) == TYPE_DICTIONARY:
		for k in v:
			_freeze(v[k])
		(v as Dictionary).make_read_only()
	elif typeof(v) == TYPE_ARRAY:
		for e in v:
			_freeze(e)
		(v as Array).make_read_only()

## Grid cell index of (x, z) (route coordinates; off the grid: the nearest cell), -1 without a grid.
func cell_index(x: float, z: float) -> int:
	if nx <= 0 or nz <= 0:
		return -1
	var i := clampi(floori((x - x0) / cell), 0, nx - 1)
	var j := clampi(floori((z - z0) / cell), 0, nz - 1)
	return j * nx + i

## Region index at (x, z), -1 = none (not British, or no grid).
func region_index_at(x: float, z: float) -> int:
	if _region.is_empty():
		return -1
	var c := cell_index(x, z)
	if c < 0:
		return -1
	var v := int(_region[c])
	return v if v != REGION_NONE and v < list.size() else -1

## The region record at (x, z) (S5 "list" entry: id, stone, moor_line, tree_limit, arable_max, stock_arable,
## arable_mix, farm, church, default ...), {} = none.
func region_at(x: float, z: float) -> Dictionary:
	var k := region_index_at(x, z)
	return list[k] if k >= 0 else _none

## The region record by index ({} when out of range).
func region(i: int) -> Dictionary:
	return list[i] if i >= 0 and i < list.size() else _none

## Settlement id at (x, z), -1 = in no village or town.
func settlement_id_at(x: float, z: float) -> int:
	if _sett.is_empty():
		return -1
	var c := cell_index(x, z)
	if c < 0:
		return -1
	var v := _sett.decode_u16(2 * c)
	return -1 if v == SETTLEMENT_NONE else v

## The settlement record at (x, z) (S5: id, s0, s1, x, z, core_r, size, region, main, second, share, stone,
## kit_wall, kit_roof), {} = none.
func settlement_at(x: float, z: float) -> Dictionary:
	var v := settlement_id_at(x, z)
	if v < 0:
		return _none
	return _sett_by_id.get(v, _none)

## The house palette at (x, z): its settlement's (main, second, share, stone ...; with x, z, core_r: the core is all
## main finish), else its region's default (main, second, share, stone), else {} (scatter.gd then deals as before).
func house_palette(x: float, z: float) -> Dictionary:
	var s := settlement_at(x, z)
	if not s.is_empty():
		return s
	var r := region_at(x, z)
	if not r.is_empty():
		var dft = r.get("default")
		if typeof(dft) == TYPE_DICTIONARY and not (dft as Dictionary).is_empty():
			return dft
	return _none

## The building stone at (x, z): its village's (each village has one: its stone houses, field walls, gate pillars,
## bridges and cattle-grid walls), else its region's ("lime", "cots", "grit", "sand", "slate", "granite", "redsand",
## "whin"), else "" (not British: hd_walls.gd keeps the configured stone).
func stone_at(x: float, z: float) -> String:
	var s := settlement_at(x, z)
	if not s.is_empty() and str(s.get("stone", "")) != "":
		return str(s["stone"])
	var r := region_at(x, z)
	if r.is_empty():
		return ""
	var dft = r.get("default")
	if typeof(dft) == TYPE_DICTIONARY and str((dft as Dictionary).get("stone", "")) != "":
		return str(dft["stone"])
	return str(r.get("stone", ""))

## The stock in the field behind the boundary at route distance s on `side` (< 0 left, > 0 right), from the builder's
## plan: 0 no stock (arable, or an open frontage), 1 sheep, 2 cattle; -1 when the world has no pasture runs (a world
## retrofitted by tools/add_regions.py). Between runs: 0.
func pasture_at(s: float, side: float) -> int:
	if not has_pasture:
		return -1
	var k := 1 if side > 0.0 else 0
	var a0: PackedFloat64Array = _p_s0[k]
	var lo := 0
	var hi := a0.size() - 1
	if hi < 0 or s < a0[0]:
		return 0
	while lo < hi:                      # the last run starting at or before s
		var mid := (lo + hi + 1) >> 1
		if a0[mid] <= s:
			lo = mid
		else:
			hi = mid - 1
	var a1: PackedFloat64Array = _p_s1[k]
	var ac: PackedInt32Array = _p_code[k]
	return ac[lo] if s < a1[lo] else 0
