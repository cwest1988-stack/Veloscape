extends SceneTree
## British regions in the game (V-011, docs/british_regions.md S5 / S6): WorldRegions over a hand-built world.json
## "regions" block (and roadside stock runs) of the shape the builder writes, and the code that deals by it: scatter.gd
## house finishes, stones and churches, hd_walls.gd stone families, furniture.gd farmyards, hd_grass.gd roadside fields,
## voxel_houses.gd styled finishes and assets/models_voxel/styles.json. Also loads every script V-011 touched, so a
## parse error fails the test.
## Run with --headless --path game_hd2d --script res://tests/test_world_regions.gd (exit code 1 on any failure).

const WR := preload("res://scripts/world_regions.gd")

var failed := false
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		push_error("FAIL: " + message)
		failed = true

func _initialize() -> void:
	call_deferred("_run")
	# a script error stops _run before its quit(): fail then rather than hang
	create_timer(120.0).timeout.connect(func():
		push_error("FAIL: test_world_regions did not finish (a script error above?)")
		quit(1))

# --- the hand-built block -------------------------------------------------------------------------------------------
# Grid: 4 x 3 cells of 256 m from (-512, -256). Region bytes, row-major z then x (255 = none):
#   j=0 (z -256..0):   0   0   1   255
#   j=1 (z 0..256):    0   0   1   2
#   j=2 (z 256..512):  0   1   1   3
# Settlements: id 0 (a Pennine stone village) in cell (1, 0); id 300 (a brick town, an id over 255 to test the uint16
# grid) in cell (2, 1); every other cell 65535.
const REGION_BYTES := [0, 0, 1, 255, 0, 0, 1, 2, 0, 1, 1, 3]

static func _region_list() -> Array:
	return [
		{"id": "north_pennines", "name": "North Pennines", "stone": "sand", "moor_line": 400.0, "tree_limit": 450.0,
			"arable_max": 0.0, "stock_arable": 0.0, "arable_mix": {"wheat": 0.5, "rape": 0.1, "ploughed": 0.4},
			"farm": {"stone": 0.7, "timber": 0.0, "dutch": 0.15, "modern": 0.15, "brick": 0.0},
			"church": {"dark": 0.8, "honey": 0.0, "flint": 0.0, "brick": 0.2},
			"default": {"main": 3, "second": 1, "share": 0.85, "stone": "sand"}},
		{"id": "durham_coalfield", "name": "Durham coalfield", "stone": "whin", "moor_line": 420.0, "tree_limit": 500.0,
			"arable_max": 250.0, "stock_arable": 0.5, "arable_mix": {"wheat": 0.6, "rape": 0.2, "ploughed": 0.2},
			"farm": {"stone": 0.0, "timber": 0.0, "dutch": 0.0, "modern": 0.5, "brick": 0.5},
			"church": {"dark": 0.0, "honey": 0.0, "flint": 0.0, "brick": 1.0},
			"default": {"main": 0, "second": 1, "share": 0.8, "stone": ""}},
		{"id": "eden_valley", "name": "Eden Valley", "stone": "redsand", "moor_line": 450.0, "tree_limit": 500.0,
			"arable_max": 300.0, "stock_arable": 0.6,
			"farm": {"stone": 0.5, "brick": 0.5}, "church": {},
			"default": {"main": 3, "second": 0, "share": 0.8}},          # (no stone: stone_at falls to the region's)
		{"id": "lake_district", "name": "Lake District", "stone": "slate", "moor_line": 300.0, "tree_limit": 400.0,
			"arable_max": 0.0, "stock_arable": 0.0},                      # (no default palette at all)
	]

static func _settlements() -> Array:
	return [
		{"id": 0, "s0": 100.0, "s1": 400.0, "x": -128.0, "z": -128.0, "core_r": 115.0, "size": "village", "region": 0,
			"main": 3, "second": 1, "share": 0.88, "stone": "sand", "kit_wall": 9, "kit_roof": 2},
		{"id": 300, "s0": 600.0, "s1": 900.0, "x": 100.0, "z": 100.0, "core_r": 200.0, "size": "town", "region": 1,
			"main": 0, "second": 2, "share": 0.7, "stone": "", "kit_wall": 1, "kit_roof": 0},
	]

static func _grid(region_bytes: Array, sett: Dictionary) -> Dictionary:
	var rb := PackedByteArray()
	for v in region_bytes:
		rb.append(int(v))
	var sb := PackedByteArray()
	sb.resize(region_bytes.size() * 2)
	for c in region_bytes.size():
		sb.encode_u16(2 * c, int(sett.get(c, 65535)))
	return {"x0": -512.0, "z0": -256.0, "cell": 256.0, "nx": 4, "nz": 3,
		"region": Marshalls.raw_to_base64(rb), "settlement": Marshalls.raw_to_base64(sb)}

static func _block() -> Dictionary:
	return {"version": 1, "source": "builder", "override": "", "list": _region_list(),
		"runs": [[0.0, 500.0, 0], [500.0, 756.0, 1], [756.0, 1000.0, 2]],
		"settlements": _settlements(), "grid": _grid(REGION_BYTES, {1: 0, 6: 300})}

static func _roadside() -> Dictionary:
	return {"pasture_left": [[0.0, 100.0, 1], [100.0, 250.0, 0], [300.0, 400.0, 2], [600.0, 700.0, 1]],
		"pasture_right": [[0.0, 1000.0, 0]]}

func _run() -> void:
	_test_parse_and_null()
	var R = WR.parse(_block(), _roadside())
	_test_grid_lookups(R)
	_test_palette_and_stone(R)
	_test_pasture(R)
	_test_scatter(R)
	_test_walls(R)
	_test_farms(R)
	_test_fields(R)
	_test_styles()
	_test_scripts_load()
	print("test_world_regions: %d checks, %s" % [checks, "FAILED" if failed else "all passed"])
	quit(1 if failed else 0)

# --- WorldRegions ---------------------------------------------------------------------------------------------------
func _test_parse_and_null() -> void:
	check(WR.parse(null) == null, "parse(null) is null")
	check(WR.parse("regions") == null, "parse(String) is null")
	check(WR.parse([1, 2]) == null, "parse(Array) is null")
	var e = WR.parse({})
	check(e != null, "parse({}) gives an empty WorldRegions")
	check(e.region_at(0.0, 0.0).is_empty() and e.settlement_at(0.0, 0.0).is_empty(), "empty block: no region or village")
	check(e.house_palette(0.0, 0.0).is_empty() and e.stone_at(0.0, 0.0) == "", "empty block: no palette or stone")
	check(e.pasture_at(10.0, 1.0) == -1, "no roadside block: pasture_at -1")
	check(WR.parse({}, {"pasture_left": [], "pasture_right": []}).pasture_at(10.0, -1.0) == -1, "empty stock runs: -1")
	# a grid whose base64 does not match nx * nz: no lookups (and a warning), never a wrong cell
	var bad := _block()
	var g: Dictionary = (bad["grid"] as Dictionary).duplicate()
	g["region"] = Marshalls.raw_to_base64(PackedByteArray([0, 1, 2]))
	bad["grid"] = g
	var b = WR.parse(bad)
	check(b.region_index_at(-400.0, -200.0) == -1 and b.region_at(-400.0, -200.0).is_empty(), "short region grid: no region")
	check(b.settlement_id_at(-100.0, -100.0) == 0, "short region grid: settlements still read")
	# WorldData keeps null without the block (every old path)
	var w := WorldData.new()
	check(w.regions == null, "WorldData.regions is null by default")

func _test_grid_lookups(R) -> void:
	check(R.version == 1 and R.source == "builder" and R.list.size() == 4 and R.settlements.size() == 2, "header and lists")
	check(R.nx == 4 and R.nz == 3 and is_equal_approx(R.cell, 256.0), "grid size")
	check(R.runs.size() == 3 and int(R.runs[1][2]) == 1, "runs kept")
	# every cell of the base64 grid decodes to its byte (cell centres)
	for j in 3:
		for i in 4:
			var x := -512.0 + (i + 0.5) * 256.0
			var z := -256.0 + (j + 0.5) * 256.0
			var want := int(REGION_BYTES[j * 4 + i])
			check(R.region_index_at(x, z) == (-1 if want == 255 else want), "region byte at cell (%d, %d)" % [i, j])
	check(str(R.region_at(-400.0, -200.0).get("id")) == "north_pennines", "north_pennines at (-400, -200)")
	check(str(R.region_at(100.0, 100.0).get("id")) == "durham_coalfield", "durham_coalfield at (100, 100)")
	check(str(R.region_at(400.0, 100.0).get("id")) == "eden_valley", "eden_valley at (400, 100)")
	check(str(R.region_at(400.0, 400.0).get("id")) == "lake_district", "lake_district at (400, 400)")
	check(R.region_at(300.0, -100.0).is_empty(), "cell 255: no region")
	# cell edges: the lower edge belongs to the cell, as floor() in the builder
	check(R.region_index_at(-0.001, -100.0) == 0 and R.region_index_at(0.0, -100.0) == 1, "cell edge at x = 0")
	# off the grid: the nearest cell
	check(str(R.region_at(-5000.0, -5000.0).get("id")) == "north_pennines", "off the grid (low): nearest cell")
	check(str(R.region_at(5000.0, 5000.0).get("id")) == "lake_district", "off the grid (high): nearest cell")
	# settlements, the uint16 grid (an id over 255)
	check(R.settlement_id_at(-100.0, -100.0) == 0, "settlement 0 at (-100, -100)")
	check(R.settlement_id_at(100.0, 100.0) == 300, "settlement 300 (uint16) at (100, 100)")
	check(str(R.settlement_at(100.0, 100.0).get("size")) == "town", "settlement 300 record")
	check(R.settlement_id_at(-400.0, -200.0) == -1 and R.settlement_at(-400.0, -200.0).is_empty(), "no settlement at (-400, -200)")
	check(R.region(2).get("id") == "eden_valley" and R.region(9).is_empty() and R.region(-1).is_empty(), "region(i)")
	# immutable: the records handed out are frozen
	check(R.region_at(-400.0, -200.0).is_read_only() and (R.region_at(-400.0, -200.0)["default"] as Dictionary).is_read_only(),
		"region records are read-only")
	check(R.settlement_at(-100.0, -100.0).is_read_only() and R.runs.is_read_only(), "settlements and runs are read-only")

func _test_palette_and_stone(R) -> void:
	# settlement, else region default, else {}
	var p: Dictionary = R.house_palette(-100.0, -100.0)
	check(int(p.get("id", -1)) == 0 and int(p["main"]) == 3 and str(p["stone"]) == "sand", "palette: the village's")
	p = R.house_palette(-400.0, -200.0)
	check(int(p.get("main", -1)) == 3 and is_equal_approx(float(p["share"]), 0.85) and not p.has("core_r"), "palette: region default")
	p = R.house_palette(100.0, 100.0)
	check(int(p.get("id", -1)) == 300 and int(p["main"]) == 0 and int(p["second"]) == 2, "palette: the town's")
	check(R.house_palette(400.0, 400.0).is_empty(), "palette: region with no default -> {}")
	check(R.house_palette(300.0, -100.0).is_empty(), "palette: no region -> {}")
	# stone: settlement, else default stone, else region stone, else ""
	check(R.stone_at(-100.0, -100.0) == "sand", "stone: the village's")
	check(R.stone_at(-400.0, -200.0) == "sand", "stone: region default's")
	check(R.stone_at(100.0, 100.0) == "whin", "stone: town without one -> default '' -> region whin")
	check(R.stone_at(400.0, 100.0) == "redsand", "stone: default without one -> region redsand")
	check(R.stone_at(400.0, 400.0) == "slate", "stone: no default -> region slate")
	check(R.stone_at(300.0, -100.0) == "", "stone: no region -> ''")

func _test_pasture(R) -> void:
	check(R.has_pasture, "stock runs read")
	check(R.pasture_at(50.0, -1.0) == 1, "left 50: sheep")
	check(R.pasture_at(100.0, -1.0) == 0, "left 100: arable run starts")
	check(R.pasture_at(260.0, -1.0) == 0, "left 260: between runs")
	check(R.pasture_at(350.0, -1.0) == 2, "left 350: cattle")
	check(R.pasture_at(400.0, -1.0) == 0, "left 400: run end is exclusive")
	check(R.pasture_at(-10.0, -1.0) == 0, "left before the first run")
	check(R.pasture_at(650.0, -1.0) == 1 and R.pasture_at(5000.0, -1.0) == 0, "left 650 sheep, past the end 0")
	check(R.pasture_at(50.0, 1.0) == 0 and R.pasture_at(650.0, 1.0) == 0, "right: arable")

# --- scatter.gd -----------------------------------------------------------------------------------------------------
static func _buf(points: Array) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	for p in points:
		b.append_array(PackedFloat32Array([1, 0, 0, float(p.x), 0, 1, 0, 0, 0, 0, 1, float(p.y), 1, 1, 1, 1]))
	return b

## The model each point was dealt (index into parts), -1 if none.
static func _dealt(parts: Array, p: Vector2) -> int:
	for v in parts.size():
		var a: PackedFloat32Array = parts[v]
		for i in a.size() / 16:
			if is_equal_approx(a[i * 16 + 3], p.x) and is_equal_approx(a[i * 16 + 11], p.y):
				return v
	return -1

func _deal(Sc, pts: Array, fams: Array, tones: Array, church: Array, regions, cell := 30.0) -> PackedInt32Array:
	var parts: Array = Sc._split_finish(_buf(pts), pts.size(), PackedInt32Array(fams), cell, "", Vector3.ZERO,
		PackedStringArray(tones), PackedStringArray(church), regions)
	var out := PackedInt32Array()
	for p in pts:
		out.append(_dealt(parts, p))
	return out

func _test_scatter(R) -> void:
	var Sc = load("res://scripts/scatter.gd")
	check(Sc != null, "scatter.gd loads")
	if Sc == null:
		return
	# models: 0 red, 1 light, 2 grit stone, 3 cots stone, 4 sand stone
	var fams := [0, 1, 3, 3, 3]
	var tones := ["", "", "grit", "cots", "sand"]
	var none := ["", "", "", "", ""]
	# village 0 core (sand, main stone): its own stone
	var core := [Vector2(-130, -130), Vector2(-100, -150), Vector2(-160, -110)]
	var got := _deal(Sc, core, fams, tones, none, R)
	check(got == PackedInt32Array([4, 4, 4]), "village core: sand stone models (got %s)" % got)
	# no sand model: its stand-in grit, never cots
	got = _deal(Sc, core, [0, 1, 3, 3], ["", "", "grit", "cots"], ["", "", "", ""], R)
	check(got == PackedInt32Array([2, 2, 2]), "sand -> grit stand-in (got %s)" % got)
	# Weardale S10.3 (V-011): the cottage_row set in the order the game lists it (C6_Stone_Row grit,
	# C7_Whitewash_Row light, then a sand re-tone of C6, docs/briefs/regional_models.md 8.5, "Sandstone_" prefix).
	# Row plots in a sand village take the sand row once it is installed; until then the grit C6 stands in (S6), which
	# is the mismatch S10.3 counts. A grit village keeps C6 either way.
	var rows := [Vector2(-130.0, -130.0), Vector2(-124.8, -130.0), Vector2(-119.6, -130.0)]
	got = _deal(Sc, rows, [3, 1, 3], ["grit", "", "sand"], ["", "", ""], R, 60.0)
	check(got == PackedInt32Array([2, 2, 2]), "sand village rows: the sand row model (got %s)" % got)
	got = _deal(Sc, rows, [3, 1], ["grit", ""], ["", ""], R, 60.0)
	check(got == PackedInt32Array([0, 0, 0]), "sand village rows, no sand row: grit C6 stands in (got %s)" % got)
	var grit_block := {"version": 1, "list": [{"id": "pennine_gritstone", "stone": "grit",
			"default": {"main": 3, "second": 1, "share": 1.0, "stone": "grit"}}],
		"grid": _grid([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], {})}
	got = _deal(Sc, rows, [3, 1, 3], ["grit", "", "sand"], ["", "", ""], WR.parse(grit_block), 60.0)
	check(got == PackedInt32Array([0, 0, 0]), "grit country rows: still the grit C6 (got %s)" % got)
	# Eden Valley (redsand, no stone in its palette: the region's): the red brick models stand in
	got = _deal(Sc, [Vector2(400, 100), Vector2(420, 60)], fams, tones, none, R)
	check(got == PackedInt32Array([0, 0]), "redsand -> red brick models (got %s)" % got)
	# the town (main red): red in its core
	got = _deal(Sc, [Vector2(100, 100), Vector2(80, 130)], fams, tones, none, R)
	check(got == PackedInt32Array([0, 0]), "brick town core: red (got %s)" % got)
	# the direct stand-in table
	var by_tone := {"grit": [2], "cots": [3], "sand": [4], "lime": [5]}
	check(Sc._stone_pool("whin", by_tone, [0]) == [2], "whin -> grit")
	check(Sc._stone_pool("slate", {"sand": [4]}, [0]) == [4], "slate -> sand when no grit")
	check(Sc._stone_pool("granite", by_tone, [0]) == [5], "granite -> lime")
	check(Sc._stone_pool("lime", {"sand": [4], "grit": [2]}, [0]) == [4], "lime -> sand")
	check(Sc._stone_pool("cots", {"grit": [2], "sand": [4]}, [0]).is_empty(), "cots: no stand-in")
	check(Sc._stone_pool("redsand", by_tone, [0, 7]) == [0, 7], "redsand -> red models")
	# Cotswold country without a cots model: the second finish (light), never another stone
	var cots_block := {"version": 1, "list": [{"id": "cotswolds", "stone": "cots",
			"default": {"main": 3, "second": 1, "share": 1.0, "stone": "cots"}}],
		"grid": _grid([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], {})}
	var C = WR.parse(cots_block)
	var before: int = Sc.region_fallbacks
	got = _deal(Sc, [Vector2(10, 10), Vector2(200, 300)], [0, 1, 3], ["", "", "grit"], ["", "", ""], C)
	check(got == PackedInt32Array([1, 1]), "cots with no cots model -> second finish light (got %s)" % got)
	check(int(Sc.region_fallbacks) - before == 2, "fallbacks counted (%d)" % (int(Sc.region_fallbacks) - before))
	# share: 1.0 all main, 0.0 all second outside a core (a region default has none)
	var pts: Array = []
	for i in 24:
		pts.append(Vector2(-500.0 + i * 41.0, -250.0 + (i % 7) * 97.0))
	var sh := {"version": 1, "list": [{"id": "x", "stone": "grit", "default": {"main": 0, "second": 1, "share": 0.0, "stone": "grit"}}],
		"grid": _grid([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], {})}
	got = _deal(Sc, pts, [0, 1], ["", ""], ["", ""], WR.parse(sh))
	check(Array(got).all(func(v): return v == 1), "share 0: all second finish")
	(sh["list"][0]["default"] as Dictionary)["share"] = 1.0
	got = _deal(Sc, pts, [0, 1], ["", ""], ["", ""], WR.parse(sh))
	check(Array(got).all(func(v): return v == 0), "share 1: all main finish")
	# share 0.5: the second finish comes in 80 m groups (plots of one group agree)
	(sh["list"][0]["default"] as Dictionary)["share"] = 0.5
	var grp := [Vector2(161, 161), Vector2(171, 175), Vector2(181, 189), Vector2(201, 225), Vector2(231, 235)]
	got = _deal(Sc, grp, [0, 1], ["", ""], ["", ""], WR.parse(sh), 10.0)
	check(Array(got).all(func(v): return v == got[0]), "one 80 m group, one finish (got %s)" % got)
	# churches: K1 dark, K2 honey, K3 flint, K4 brick
	var kf := [3, 3, 3, 0]
	var kt := ["grit", "cots", "lime", ""]
	var kc := ["dark", "honey", "flint", "brick"]
	var np: Array = []
	for i in 40:
		np.append(Vector2(-500.0 + (i % 8) * 60.0 + 5.0, -250.0 + floorf(i / 8.0) * 60.0 + 5.0))   # north_pennines
	got = _deal(Sc, np, kf, kt, kc, R, 22.0)
	check(Array(got).all(func(v): return v == 0 or v == 3), "north_pennines churches: dark or brick only (got %s)" % got)
	check(Array(got).has(0), "north_pennines churches: dark leads")
	got = _deal(Sc, [Vector2(60, 60), Vector2(200, 30), Vector2(10, 300)], kf, kt, kc, R, 22.0)
	check(got == PackedInt32Array([3, 3, 3]), "durham churches: brick (got %s)" % got)
	got = _deal(Sc, [Vector2(400, 100)], kf, kt, kc, R, 22.0)
	check(got == PackedInt32Array([3]), "eden (no church weights): dealt as a house, redsand -> brick (got %s)" % got)
	# no regions: the old dealing (same as the call without the new arguments)
	var old_a: Array = Sc._split_finish(_buf(np), np.size(), PackedInt32Array(fams), 30.0, "stone", Vector3(512, 0, 0))
	var old_b: Array = Sc._split_finish(_buf(np), np.size(), PackedInt32Array(fams), 30.0, "stone", Vector3(512, 0, 0),
		PackedStringArray(tones), PackedStringArray(none), null)
	check(old_a == old_b, "regions null: today's dealing")
	# shops / pubs (-1): stretches as before, regions or not
	var s1: Array = Sc._split_finish(_buf(core), core.size(), PackedInt32Array([-1, -1]), 30.0, "", Vector3.ZERO)
	var s2: Array = Sc._split_finish(_buf(core), core.size(), PackedInt32Array([-1, -1]), 30.0, "", Vector3.ZERO,
		PackedStringArray(), PackedStringArray(), R)
	check(s1 == s2, "shops and pubs: dealt as before")

# --- hd_walls.gd ----------------------------------------------------------------------------------------------------
func _test_walls(R) -> void:
	var HW = load("res://scripts/hd_walls.gd")
	check(HW != null, "hd_walls.gd loads")
	if HW == null:
		return
	var w := WorldData.new()
	w.regions = R
	var plain := WorldData.new()
	# the stand-in table, with art for the first three families only
	HW.family = "lime"
	HW.forced = ""
	HW.sets = {"lime": {}, "cots": {}, "grit": {}}
	check(HW.family_at(w, -100.0, -100.0) == "lime", "sand without art -> lime")
	check(HW.family_at(w, 100.0, 100.0) == "grit", "whin without art -> grit")
	check(HW.family_at(w, 400.0, 100.0) == "cots", "redsand without art -> cots")
	check(HW.family_at(w, 400.0, 400.0) == "grit", "slate without art -> grit")
	check(HW.family_at(w, 300.0, -100.0) == "lime", "no region -> the configured family")
	check(HW.family_at(plain, -100.0, -100.0) == "lime", "no regions block -> the configured family")
	# with the new families' art: the stone itself
	HW.sets = {"lime": {}, "cots": {}, "grit": {}, "sand": {}, "slate": {}, "redsand": {}, "whin": {}, "granite": {}}
	check(HW.family_at(w, -100.0, -100.0) == "sand" and HW.family_at(w, 400.0, 400.0) == "slate", "own art: sand, slate")
	HW.forced = "cots"
	HW.family = "cots"
	check(HW.family_at(w, -100.0, -100.0) == "cots" and HW.family_at(w, 400.0, 400.0) == "cots", "--wall-stone: everywhere")
	HW.forced = ""
	HW.family = "lime"
	HW.sets = {}
	check(HW.proj_for(w, 0.0, 0.0) == null and HW.pillar_for(w, 0.0, 0.0) == null, "walls not applied: no material")
	# the real art (needs the Settings autoload for the assets folder)
	if root.get_node_or_null("Settings") == null:
		print("test_world_regions: no Settings autoload in --script mode: hd_walls.apply not exercised")
		return
	HW.configure(true, "sand")
	check(HW.family == "sand" and HW.forced == "", "configure accepts a family wall.json lists (sand)")
	HW.configure(true, "marble")
	check(HW.family == "lime", "configure: an unknown family -> lime")
	HW.extras(true, true)
	var lib := MeshLib.new()
	lib.materials["wall"] = StandardMaterial3D.new()
	HW.apply(lib)
	if not HW.active():
		print("test_world_regions: no wall art in the assets folder: hd_walls.apply not exercised")
		return
	var fams: Array = (HW.sets as Dictionary).keys()
	print("test_world_regions: wall families with art: %s" % str(fams))
	check(fams.has("lime") and fams.has("cots") and fams.has("grit"), "sets: the first three families")
	check(lib.materials["wall"] == (HW.sets["lime"] as Dictionary)["proj"], "MeshLib wall = the configured family's")
	check(lib.near["gatepost"] == (HW.sets["lime"] as Dictionary)["pillar_mesh"], "MeshLib gatepost = the configured family's")
	check(HW.proj_for(plain, 0.0, 0.0) == lib.materials["wall"], "no regions: the configured stone")
	var want_np := "sand" if fams.has("sand") else "lime"
	check(HW.family_at(w, -100.0, -100.0) == want_np, "north_pennines walls in %s" % want_np)
	if fams.has("sand"):
		check(HW.proj_for(w, -100.0, -100.0) == (HW.sets["sand"] as Dictionary)["proj"]
			and HW.proj_for(w, -100.0, -100.0) != lib.materials["wall"], "north_pennines bridge stone: sand")
		check(HW.pillar_for(w, -100.0, -100.0) == (HW.sets["sand"] as Dictionary)["pillar_mesh"], "gate pillars: sand")
		check((HW._pillar_set as Dictionary).has((HW.sets["sand"] as Dictionary)["pillar_mesh"]), "sand pillar squared to its wall")

# --- furniture.gd ---------------------------------------------------------------------------------------------------
func _test_farms(R) -> void:
	var F = load("res://scripts/furniture.gd")
	check(F != null, "furniture.gd loads")
	if F == null:
		return
	var w := WorldData.new()
	w.regions = R
	var tags := PackedStringArray(["stone", "timber", "dutch", "modern", "brick"])
	# north_pennines: stone 0.7, dutch 0.15, modern 0.15
	check(F._regional_farm(w, -400.0, -200.0, 0.10, tags, 4) == 0, "dales: r 0.10 -> stone")
	check(F._regional_farm(w, -400.0, -200.0, 0.75, tags, 4) == 2, "dales: r 0.75 -> dutch")
	check(F._regional_farm(w, -400.0, -200.0, 0.95, tags, 4) == 3, "dales: r 0.95 -> modern")
	for i in 20:
		var v: int = F._regional_farm(w, -400.0, -200.0, i / 20.0, tags, 4)
		check(v != 1 and v != 4, "dales: never timber or brick (r %.2f -> %d)" % [i / 20.0, v])
	# durham: modern 0.5, brick 0.5
	check(F._regional_farm(w, 100.0, 100.0, 0.2, tags, 0) == 3 and F._regional_farm(w, 100.0, 100.0, 0.7, tags, 0) == 4, "durham: modern / brick")
	# lake district: no farm weights -> today's pick
	check(F._regional_farm(w, 400.0, 400.0, 0.3, tags, 2) == 2, "no farm weights: today's pick")
	# two models of one tag: shared by where r falls in the tag's share
	var two := PackedStringArray(["stone", "stone", "brick"])
	check(F._regional_farm(w, -400.0, -200.0, 0.1, two, 2) == 0 and F._regional_farm(w, -400.0, -200.0, 0.9, two, 2) == 1, "two stone yards")

# --- hd_grass.gd ----------------------------------------------------------------------------------------------------
## A straight 1 km road along x at z = -100 from x = -500 (north_pennines to s 500, durham to s 756, no region after).
static func _road(h: float, regions) -> WorldData:
	var w := WorldData.new()
	w.spacing = 2.0
	w.route_n = 501
	w.length = 1000.0
	var r := PackedFloat32Array()
	r.resize(w.route_n * WorldData.ROUTE_STRIDE)
	for i in w.route_n:
		var b := i * WorldData.ROUTE_STRIDE
		r[b] = -500.0 + i * 2.0
		r[b + 1] = h
		r[b + 2] = -100.0
		r[b + 4] = 3.0
		r[b + 7] = i * 2.0
	w.route = r
	w.regions = regions
	return w

func _test_fields(R) -> void:
	var G = load("res://scripts/hd_grass.gd")
	check(G != null, "hd_grass.gd loads")
	if G == null:
		return
	var low := _road(100.0, R)
	var seen := {}
	for sd in [-1.0, 1.0]:
		for k in 200:
			var d := k * 5.0 + 0.5
			var v: int = G.field_variant(d, sd, low)
			seen[v] = true
			check(v != 2, "no sunflowers (d %.1f side %d)" % [d, sd])
			if d < 500.0:
				check(v == 4 or v == 5, "north_pennines (arable_max 0): grass or Christmas trees, d %.1f side %d -> %d" % [d, sd, v])
			if sd < 0.0 and d >= 600.0 and d < 700.0:
				check(v == 4, "sheep run: grass (d %.1f -> %d)" % [d, v])
			if sd > 0.0 and d >= 540.0 and d < 720.0:
				check(v in [0, 1, 3, 5], "durham arable below arable_max: a crop (d %.1f -> %d)" % [d, v])
	print("test_world_regions: field variants seen on the low road: %s" % str(seen.keys()))
	# above durham's arable_max (250 m), below its tree limit: grass (or Christmas trees)
	var high := _road(300.0, R)
	for k in 36:
		var d := 540.0 + k * 5.0
		var v: int = G.field_variant(d, 1.0, high)
		check(v == 4 or v == 5, "durham above arable_max: grass (d %.1f -> %d)" % [d, v])
	# above both regions' tree limits: no Christmas trees (parcels 0-3; the parcels off the regions keep the old rule)
	var top := _road(700.0, R)
	for k in 144:
		var v: int = G.field_variant(k * 5.0, 1.0, top)
		check(v != 5 and v != 2, "above the tree limits: no Christmas trees or sunflowers (d %.1f -> %d)" % [k * 5.0, v])
	# Christmas trees are whole parcels (hd_forestry.gd plants the whole parcel)
	for sd in [-1.0, 1.0]:
		for p in 6:
			var vals: Array = []
			for o in [1.0, 45.0, 90.0, 135.0, 179.0]:
				vals.append(G.field_variant(p * 180.0 + o, sd, low))
			check(not vals.has(5) or vals.all(func(v): return v == 5), "Christmas parcel %d side %d whole: %s" % [p, sd, str(vals)])
	# a world without the block: today's hash exactly
	var plain := _road(100.0, null)
	for k in 60:
		var d := k * 17.0
		for sd in [-1.0, 1.0]:
			var parcel := int(floor(d / 180.0))
			var want := 5 if G.xmas_parcel(parcel, sd) else int(abs(parcel * 73856093 ^ (19349663 if sd > 0.0 else 83492791))) % 5
			check(G.field_variant(d, sd, plain) == want and G.field_variant(d, sd) == want, "no regions: today's field (d %.1f)" % d)

# --- voxel_houses.gd and styles.json --------------------------------------------------------------------------------
func _test_styles() -> void:
	var VH = load("res://scripts/voxel_houses.gd")
	check(VH != null, "voxel_houses.gd loads")
	if VH != null:
		check(VH.finish_of("res://x/terrace/Dale_Stone_R06.glb") == 3, "finish_of by name unchanged (stone)")
		check(VH.finish_of("x/bungalow/B2.glb", {"finish": "yellow"}) == 2, "styled finish wins (yellow)")
		check(VH.finish_of("x/terrace/Dale_Stone_R06.glb", {"tone": "grit"}) == 3, "styled without finish: by name")
		check(VH.finish_of("x/terrace/Dale_Stone_R06.glb", {"finish": "bogus"}) == 3, "unknown styled finish: by name")
	var path := ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir().path_join("assets/models_voxel/styles.json")
	check(FileAccess.file_exists(path), "styles.json at %s" % path)
	if not FileAccess.file_exists(path):
		return
	var sj = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(typeof(sj) == TYPE_DICTIONARY and int(sj.get("version", 0)) == 1, "styles.json version 1")
	if typeof(sj) != TYPE_DICTIONARY:
		return
	var models: Dictionary = sj.get("models", {})
	check(models.size() >= 60, "styles.json lists the models (%d)" % models.size())
	var allowed := {"finish": ["red", "light", "yellow", "stone"], "tone": ["lime", "cots", "grit", "sand", "slate", "granite", "redsand", "whin"],
		"church": ["dark", "honey", "flint", "brick"], "farm": ["stone", "timber", "dutch", "modern", "brick"]}
	for key in models:
		var ks := str(key)
		check(ks.count("/") == 1 and ks.ends_with(".glb"), "styles key '%s' is set/file.glb" % ks)
		var e: Dictionary = models[key]
		for f in e:
			check(allowed.has(f) and str(e[f]) in allowed[f], "styles '%s' %s = %s" % [ks, f, str(e[f])])
		check(not e.has("tone") or str(e.get("finish", "")) == "stone", "styles '%s': a tone only on stone" % ks)
	var want := {"church/K1_Norman_Gritstone.glb": ["church", "dark"], "church/K2_Cotswold_Spire.glb": ["church", "honey"],
		"church/K3_Flint_Bellcote.glb": ["church", "flint"], "church/K4_Victorian_Brick.glb": ["church", "brick"],
		"farm/F1_Stone_Bank_Barn.glb": ["farm", "stone"], "farm/F2_Black_Timber_Barn.glb": ["farm", "timber"],
		"farm/F3_Dutch_Barn.glb": ["farm", "dutch"], "farm/F4_Modern_Shed_Silos.glb": ["farm", "modern"],
		"farm/F5_Brick_Farmyard.glb": ["farm", "brick"]}
	for k in want:
		check(models.has(k) and str((models[k] as Dictionary).get(want[k][0], "")) == want[k][1], "styles %s %s" % [k, str(want[k])])
	check(str((models.get("church/K3_Flint_Bellcote.glb", {}) as Dictionary).get("tone", "")) == "lime", "K3 flint: tone lime")
	var tones := {}
	for key in models:
		var t := str((models[key] as Dictionary).get("tone", ""))
		if t != "":
			tones[t] = int(tones.get(t, 0)) + 1
	print("test_world_regions: styles.json %d models, stone tones %s" % [models.size(), str(tones)])
	# Which stones each house set can show (S6 stand-ins fill the gaps). Printed for the owner, not judged: a gap is
	# a missing model, not a code fault (V-011: cottage_row has only the grit C6, so sand villages' rows are
	# grit until a sand re-tone of C6 is installed).
	var keys: Array = models.keys()
	keys.sort()
	var by_set := {}
	for key in keys:
		var t := str((models[key] as Dictionary).get("tone", ""))
		var sname := str(key).get_slice("/", 0)
		if t == "" or not sname in ["terrace", "cottage_row", "cottage", "semi", "detached", "bungalow"]:
			continue
		var have: Array = by_set.get(sname, [])
		if not have.has(t):
			have.append(t)
		by_set[sname] = have
	for sname in ["terrace", "cottage_row", "cottage", "semi", "detached", "bungalow"]:
		print("test_world_regions: %s stone tones %s" % [sname, str(by_set.get(sname, []))])
	check(str((models.get("cottage_row/C6_Stone_Row.glb", {}) as Dictionary).get("tone", "")) == "grit", "C6 row: tone grit (S7)")
	check(tones.has("sand") and tones.has("grit") and tones.has("cots") and tones.has("lime"), "the four stone tones S7 names")

func _test_scripts_load() -> void:
	for p in ["res://scripts/world_regions.gd", "res://scripts/world_data.gd", "res://scripts/scatter.gd", "res://scripts/hd_walls.gd",
			"res://scripts/furniture.gd", "res://scripts/hd_grass.gd", "res://scripts/voxel_houses.gd"]:
		var s = load(p)
		check(s is GDScript and (s as GDScript).can_instantiate(), "%s compiles" % p)
