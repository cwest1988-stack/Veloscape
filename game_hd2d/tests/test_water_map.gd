extends SceneTree
## V-013 "No buildings in water" (Chris, 19 Dec 2026: "i saw a house in the canal on my so route"). water_map.gd, the water
## the game draws (WorldData.water_map), over hand-built water: a canal, a lake with an island, the sea. scatter.gd's
## filter (_drop_in_water) over a hand-built tile, its context (water_context) from a hand-built MeshLib, hd_grass.gd's
## garden lawns over a hand-built tile file, then every tile of every world in worlds/ (journey sections too): after the
## filter no house plot, barn, flats block or shed stands in or by the drawn water (bank clearance, water_map.gd CLEAR_*)
## and nothing else stands in it; nor do furniture.gd's churches, farmyards and bothies. Each world is also measured
## against water.gd's own triangles, made here as water.gd makes them (not with water_map.gd): the map covers every one,
## and nothing kept stands on one. Prints each world's counts before and after. Also loads every script V-013 touched,
## so a parse error fails the test.
## Run with --headless --path game_hd2d --script res://tests/test_water_map.gd (exit code 1 on any failure).
## -- --quick: the hand-built checks and sogocycle-route only. -- --dir=<folder>: scan the worlds in that folder instead
## (or the one world it is), e.g. a fresh build.

const WaterMap := preload("res://scripts/water_map.gd")
# (loaded when the test runs: they name the Settings autoload, unknown while a --script is compiled)
var VoxelHouses
var ScatterScript
var Models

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
	create_timer(1500.0).timeout.connect(func():
		push_error("FAIL: test_water_map did not finish (a script error above?)")
		quit(1))

func _run() -> void:
	_test_scripts_load()
	VoxelHouses = load("res://scripts/voxel_houses.gd")
	ScatterScript = load("res://scripts/scatter.gd")
	Models = load("res://scripts/models.gd")
	_test_ribbons()
	_test_lakes()
	_test_world_data()
	_test_filter()
	_test_water_context()
	_test_lawns()
	_test_plot_rect()
	var dir := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--dir="):
			dir = a.substr(6)
	_scan_worlds(OS.get_cmdline_user_args().has("--quick"), dir)
	print("test_water_map: %d checks, %s" % [checks, "FAILED" if failed else "all passed"])
	quit(1 if failed else 0)

func _test_scripts_load() -> void:
	for p in ["res://scripts/water_map.gd", "res://scripts/world_data.gd", "res://scripts/scatter.gd", "res://scripts/voxel_houses.gd",
			"res://scripts/furniture.gd", "res://scripts/hd_industry.gd", "res://scripts/hd_grass.gd", "res://scripts/hd_forestry.gd"]:
		var s = load(p)
		check(s is GDScript and (s as GDScript).can_instantiate(), "%s compiles" % p)

# --- the map ----------------------------------------------------------------------------------------------------------
## A 7 m canal along z = 0 from x 0 to 100 (surface 10), a 2.5 m stream along x = 500 (surface 30).
func _canal_map() -> WaterMap:
	var m := WaterMap.new()
	m.build({"rivers": [{"kind": "canal", "width": 7.0, "pts": [[0, 0, 10], [50, 0, 10], [100, 0, 10]]},
		{"kind": "stream", "width": 2.5, "pts": [[500, -100, 30], [500, 100, 30]]}]})
	return m

func _test_ribbons() -> void:
	var m := _canal_map()
	check(not m.is_empty(), "canal map has water")
	check(m.in_water(50.0, 4.0) and m.in_water(50.0, -4.0) and m.in_water(0.5, 0.0), "inside the drawn ribbon (7 / 2 + 0.6 = 4.1 m)")
	check(not m.in_water(50.0, 4.2) and not m.in_water(50.0, -4.2), "past the drawn edge: dry")
	check(not m.in_water(200.0, 0.0) and not m.in_water(-1000.0, 5000.0), "far away: dry")
	check(is_equal_approx(m.level_at(50.0, 1.0), 10.0) and is_nan(m.level_at(50.0, 9.0)), "level_at: the surface, NAN off it")
	check(m.in_water(50.0, 0.0, 11.9) and not m.in_water(50.0, 0.0, 12.1), "height: counts up to ABOVE (2 m) over the surface")
	check(m.in_ribbon(50.0, 2.0) and not m.in_ribbon(50.0, 6.0), "in_ribbon")
	check(absf(m.edge_distance(50.0, 10.0) - 5.9) < 0.01, "edge_distance outside: 10 - 4.1")
	check(absf(m.edge_distance(50.0, 1.0) + 3.1) < 0.01, "edge_distance inside: -(4.1 - 1)")
	check(is_equal_approx(m.edge_distance(50.0, 300.0, 64.0), 64.0), "edge_distance: the reach when nothing is near")
	# a 10 x 6 house beside the canal, its near side at z = 4.1 + gap
	var ax := Vector2(1, 0)
	var az := Vector2(0, 1)
	check(not m.rect_near(Vector2(50, 4.1 + 3.7 + 3.0), ax, az, 5.0, 3.0), "canal: 3.7 m from the drawn edge is clear (3.6)")
	check(m.rect_near(Vector2(50, 4.1 + 3.5 + 3.0), ax, az, 5.0, 3.0), "canal: 3.5 m from the drawn edge is too near")
	check(not m.rect_near(Vector2(50, 4.1 + 3.5 + 3.0), ax, az, 5.0, 3.0, 0.0, NAN, false), "without the clearance: dry")
	check(m.rect_near(Vector2(50, 4.1 + 4.5 + 3.0), ax, az, 5.0, 3.0, 1.0), "margin adds to the clearance")
	check(m.rect_near(Vector2(50, 0), ax, az, 2.0, 1.0), "a rect in the canal")
	check(m.rect_near(Vector2(50, 0), ax, az, 80.0, 30.0), "a rect over the canal (it runs inside)")
	check(m.rect_near(Vector2(50, 8), ax, az, 5.0, 3.0, 0.0, 30.0), "ribbons count whatever the height (a house over a cutting)")
	var hs := 1.25 + 0.6
	check(not m.rect_near(Vector2(500 + hs + 3.0 + 2, 0), ax, az, 2.0, 2.0), "stream: 3.0 m clear (2.9)")
	check(m.rect_near(Vector2(500 + hs + 2.8 + 2, 0), ax, az, 2.0, 2.0), "stream: 2.8 m too near (2.9)")
	var r := WaterMap.new()
	r.build({"rivers": [{"kind": "river", "width": 10.0, "pts": [[0, 0, 5], [0, 100, 5]]}, {"kind": "drain", "width": 2.0, "pts": [[300, 0, 5], [300, 100, 5]]}]})
	check(not r.rect_near(Vector2(5.6 + 3.3 + 1, 50), ax, az, 1.0, 1.0) and r.rect_near(Vector2(5.6 + 3.1 + 1, 50), ax, az, 1.0, 1.0), "river: 3.2 m")
	check(r.rect_near(Vector2(301.6 + 3.1 + 1, 50), ax, az, 1.0, 1.0), "an unknown kind counts as a river")
	check(WaterMap.CLEAR_CANAL == 3.6 and WaterMap.CLEAR_RIVER == 3.2 and WaterMap.CLEAR_STREAM == 2.9 and WaterMap.CLEAR_LAKE == 0.5 \
		and WaterMap.PAD == 0.6, "clearances (V-014's banks share them)")
	# quick tests
	check(m.near_box(Rect2(-50, -50, 100, 100)) and not m.near_box(Rect2(1000, 1000, 100, 100)), "near_box")
	var g := m.wet_grid(Rect2(0, -64, 256, 128))
	check(int(g["nx"]) * int(g["nz"]) == (g["wet"] as PackedByteArray).size() and (g["wet"] as PackedByteArray).count(1) > 0, "wet_grid")
	var e := WaterMap.new()
	check(e.is_empty() and not e.in_water(0, 0) and not e.poly_near(PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1)])), "empty map: no water")

func _test_lakes() -> void:
	var m := WaterMap.new()
	m.build({"lakes": [{"level": 5.0, "outer": [[[200, 0], [300, 0], [300, 100], [200, 100], [200, 0]]], "inner": [[[240, 40], [260, 40], [260, 60], [240, 60]]]},
		{"level": 0.0, "sea": true, "outer": [[[-2000, 1000], [2000, 1000], [2000, 3000], [-2000, 3000]]], "inner": []}]})
	check(m.in_water(210.0, 50.0) and m.in_water(299.0, 1.0), "inside the lake")
	check(not m.in_water(250.0, 50.0), "the island is dry")
	check(not m.in_water(310.0, 50.0) and not m.in_water(250.0, 150.0), "outside the lake")
	check(m.in_water(210.0, 50.0, 6.9) and not m.in_water(210.0, 50.0, 7.1), "lake height rule (ABOVE)")
	check(m.in_water(0.0, 2000.0) and is_equal_approx(m.level_at(0.0, 2000.0), 0.0), "the sea (a cell wholly inside)")
	check(absf(m.edge_distance(250.0, 50.0) - 10.0) < 0.01, "on the island: 10 m to the water")
	check(absf(m.edge_distance(220.0, 50.0) + 20.0) < 0.01, "in the lake: 20 m to the nearest shore (outer or island)")
	check(absf(m.edge_distance(320.0, 50.0) - 20.0) < 0.01, "outside: 20 m to the shore")
	var ax := Vector2(1, 0)
	var az := Vector2(0, 1)
	check(not m.rect_near(Vector2(250, 50), ax, az, 9.0, 9.0), "a house on the island, 1 m from its shore (0.5)")
	check(m.rect_near(Vector2(250, 50), ax, az, 9.6, 9.6), "... 0.4 m from it: too near")
	check(m.rect_near(Vector2(250, 20), ax, az, 4.0, 4.0), "wholly in the lake")
	check(m.rect_near(Vector2(250, 50), ax, az, 80.0, 80.0), "round the whole lake")
	check(not m.rect_near(Vector2(195.4, 50), ax, az, 4.0, 4.0) and m.rect_near(Vector2(195.6, 50), ax, az, 4.0, 4.0), "lake shore 0.5 m")
	check(not m.rect_near(Vector2(210, 50), ax, az, 4.0, 4.0, 0.0, 7.5), "a lake 2.5 m below: its outline is hillside (ABOVE)")
	check(m.rect_near(Vector2(210, 50), ax, az, 4.0, 4.0, 0.0, 6.5), "... 1.5 m below: in it")
	check(m.rect_near(Vector2(0, 1500), ax, az, 4.0, 4.0), "in the sea")
	# water.gd draws a lake over its islands: what stands on one below the lake's level stands in the water
	check(m.in_water(250.0, 50.0, 4.0) and not m.in_water(250.0, 50.0, 5.5), "an island below the lake's level is under it")
	check(m.rect_near(Vector2(250, 50), ax, az, 9.0, 9.0, 0.0, 4.5) and not m.rect_near(Vector2(250, 50), ax, az, 9.0, 9.0, 0.0, 5.5),
		"a house on the island, its base below the level: in the water")
	# a big island: cells wholly on it (_island) and wholly in the water (_inside), from the scanline fill
	var big := WaterMap.new()
	big.build({"lakes": [{"level": 10.0, "outer": [[[0, 0], [1000, 0], [1000, 1000], [0, 1000]]],
		"inner": [[[200, 200], [800, 200], [800, 800], [200, 800]]]}]})
	check(big.in_water(100.0, 500.0) and not big.in_water(500.0, 500.0) and big.in_water(500.0, 500.0, 9.0) and not big.in_water(500.0, 500.0, 10.5),
		"a big island: dry, unless below the level")
	check(big._island.size() > 200 and big._inside.size() > 200, "cells wholly on the island (%d) and in the water (%d)" % [big._island.size(), big._inside.size()])
	check(not big.rect_near(Vector2(500, 500), ax, az, 20.0, 20.0, 0.0, 11.0) and big.rect_near(Vector2(500, 500), ax, az, 20.0, 20.0, 0.0, 9.0),
		"a house in the middle of the big island: dry above the level, in the water below it")
	# the scanline fill against point-in-polygon at every cell's middle: a concave lake, two islands, a vertex on a row's
	# middle line (z = 16), a second outer ring
	var odd := WaterMap.new()
	odd.build({"lakes": [{"level": 0.0, "outer": [[[0, 16], [700, 16], [700, 600], [400, 600], [400, 200], [300, 200], [300, 600], [0, 600]],
		[[900, 40], [1300, 70], [1100, 500]]], "inner": [[[50, 100], [250, 80], [200, 400], [100, 380]], [[500, 100], [650, 120], [600, 500]]]}]})
	check(odd._inside.size() > 50 and odd._island.size() > 10 and _cell_mismatches(odd) == 0,
		"the scanline fill agrees with point-in-polygon on every cell (%d in the water, %d on islands)" % [odd._inside.size(), odd._island.size()])

## Cells the map gets wrong: no edge of lake k reaches them, and their middle lies in its water, or on one of its islands,
## but the map does not say so, or the other way round (water_map.gd's scanline fill against point-in-polygon), or its
## _in_lake (what it asks at a point by a shore) says otherwise there. Where Geometry2D.is_point_in_polygon disagrees
## with the map, the cell is checked again with _even_odd: the engine's test works in 32-bit floats along a slanted ray
## and, on 19 Dec 2026, called 9 cells of climb-horseshoe-pass's big lake and 1 on demo-loop water where water.gd draws
## no triangle (and its own ray, in 64-bit floats, says dry).
func _cell_mismatches(m: WaterMap) -> int:
	var bad := 0
	for k in m.lakes.size():
		var rec: Dictionary = m.lakes[k]
		var box: Rect2 = rec["box"]
		var c0 := WaterMap._cell(box.position)
		var c1 := WaterMap._cell(box.end)
		for cz in range(c0.y, c1.y + 1):
			for cx in range(c0.x, c1.x + 1):
				var c := Vector2i(cx, cz)
				if (m._edge_lakes.get(c, PackedInt32Array()) as PackedInt32Array).has(k):
					continue
				var p := Vector2((cx + 0.5) * WaterMap.CELL, (cz + 0.5) * WaterMap.CELL)
				var outer := false
				for ring: PackedVector2Array in rec["outer"]:
					outer = outer or Geometry2D.is_point_in_polygon(p, ring)
				var isle := false
				for ring: PackedVector2Array in rec["inner"]:
					isle = isle or Geometry2D.is_point_in_polygon(p, ring)
				var got_in := (m._inside.get(c, PackedInt32Array()) as PackedInt32Array).has(k)
				var got_isle := (m._island.get(c, PackedInt32Array()) as PackedInt32Array).has(k)
				if got_in != (outer and not isle) or got_isle != (outer and isle):
					outer = false
					for ring: PackedVector2Array in rec["outer"]:
						outer = outer or _even_odd(p, ring)
					isle = false
					for ring: PackedVector2Array in rec["inner"]:
						isle = isle or _even_odd(p, ring)
					if got_in != (outer and not isle) or got_isle != (outer and isle):
						bad += 1
						continue
				if m._in_lake(k, p) != (outer and not isle) or m._in_lake(k, p, float(rec["level"]) - 1.0) != outer:
					bad += 1
	return bad

## Is p inside the ring (even-odd rule), in 64-bit floats, along a ray towards +z: not the line the map's scanline
## runs along (x), so not the same sum done again.
static func _even_odd(p: Vector2, ring: PackedVector2Array) -> bool:
	var x := float(p.x)
	var z := float(p.y)
	var inside := false
	var n := ring.size()
	for i in n:
		var ax := float(ring[i].x)
		var az := float(ring[i].y)
		var bx := float(ring[(i + 1) % n].x)
		var bz := float(ring[(i + 1) % n].y)
		if (ax > x) != (bx > x) and az + (x - ax) * (bz - az) / (bx - ax) > z:
			inside = not inside
	return inside

func _test_world_data() -> void:
	var w := WorldData.new()
	check(w.water_map().is_empty() and not w.in_water(50.0, 0.0), "WorldData: no world, no water")
	w._water_map = _canal_map()
	check(w.in_water(50.0, 2.0) and not w.farmable(50.0, 2.0), "WorldData.in_water / farmable: the canal ribbon is water")
	check(not w.in_water(50.0, 20.0) and w.farmable(50.0, 20.0), "WorldData: beside it, dry")

# --- scatter.gd's filter on a hand-built tile ----------------------------------------------------------------------
static func _put(buf: PackedFloat32Array, o: Vector3, x: Vector3, z: Vector3, a := 1.0, y := Vector3.UP) -> void:
	buf.append_array(PackedFloat32Array([x.x, y.x, z.x, o.x, x.y, y.y, z.y, o.y, x.z, y.z, z.z, o.z, 1.0, 1.0, 1.0, a]))

func _test_filter() -> void:
	# tile (1, 0) of 512 m: x 512..1024. A canal along z = 100 (surface 10) across it, a lake (level 20) with an island.
	var m := WaterMap.new()
	m.build({"rivers": [{"kind": "canal", "width": 7.0, "pts": [[400, 100, 10], [1100, 100, 10]]}],
		"lakes": [{"level": 20.0, "outer": [[[600, 300], [800, 300], [800, 500], [600, 500]]], "inner": [[[680, 380], [720, 380], [720, 420], [680, 420]]]}]})
	var org := Vector2(512, 0)
	var rect := Rect2(-5, -17, 10, 23)          # a house type's plot: 10 wide, 17 behind its front, 6 m front garden
	var ctx := {"map": m, "rects": {"house_x:k": rect}, "tile": 512.0, "skip": {"lawn_grass": true}}
	var X := Vector3.RIGHT
	var Z := Vector3.BACK                      # (0, 0, 1): front towards +z, the canal
	var houses := PackedFloat32Array()
	_put(houses, Vector3(100, 12, 80), X, Z)    # plot z 63..86: 9.9 m from the drawn edge (95.9): kept
	_put(houses, Vector3(200, 12, 90), X, Z)    # plot to 96: in the water
	_put(houses, Vector3(300, 12, 88), X, Z)    # plot to 94: 1.9 m from the edge, inside the canal's 3.6: dropped
	_put(houses, Vector3(150, 21, 340), X, Z)   # in the lake (x 657..667, z 323..346): dropped
	_put(houses, Vector3(188, 21.5, 405), X, Z * 0.5) # on the island (x 695..705, z 388..411), 8 m from its shore: kept
	_put(houses, Vector3(150, 25, 400), X, Z)   # in the lake's outline but 5 m over its level (a hillside): kept
	_put(houses, Vector3(211, 12, 80), X, Z)    # plot x 206..216, z 63..86, next to the one dropped at x 200: kept
	var boxes := PackedFloat32Array()
	_put(boxes, Vector3(400, 11, 70), X * 20, Z * 10, 0.8)    # barn z 65..75: kept
	_put(boxes, Vector3(450, 11, 92), X * 20, Z * 10, 0.8)    # barn z 87..97: dropped
	_put(boxes, Vector3(460, 10.5, 86), X * 3, Z * 2, 0.6)    # its drive (within 1.5 m of it): dropped with it
	_put(boxes, Vector3(10, 10.5, 100), X * 2, Z * 2, 0.6)    # paving in the canal: dropped
	_put(boxes, Vector3(10, 10.5, 92), X * 2, Z * 2, 0.6)     # paving 2.9 m from the edge (no clearance for paving): kept
	var roofs := PackedFloat32Array()
	_put(roofs, Vector3(400, 15, 70), X * 20, Z * 10)
	_put(roofs, Vector3(450, 15, 92), X * 20, Z * 10)          # the dropped barn's: dropped
	var chim := PackedFloat32Array()
	_put(chim, Vector3(452, 17, 93), X, Z)                      # on the dropped barn (its y is up on the roof): dropped
	var bush := PackedFloat32Array()
	_put(bush, Vector3(50, 10.2, 101), X, Z)    # in the canal: dropped
	_put(bush, Vector3(60, 13, 101), X, Z)      # 3 m over it (a bridge, an embankment): kept
	_put(bush, Vector3(70, 10, 90), X, Z)       # on the bank: kept
	_put(bush, Vector3(200, 21, 330), X, Z)     # in the lake: dropped
	_put(bush, Vector3(200, 21, 400), X, Z)     # on the island: kept
	var walls := PackedFloat32Array()
	_put(walls, Vector3(205, 12, 95), X, Z)     # a garden wall of the house dropped at x 200: dropped with it
	_put(walls, Vector3(100, 12, 87), X, Z)     # the kept house's: kept
	var pier := PackedFloat32Array()
	_put(pier, Vector3(206.3, 12, 84), X, Z)    # within 1.5 m of the dropped house, but on the plot of its kept neighbour: kept
	var fence := PackedFloat32Array()
	_put(fence, Vector3(198, 12, 95.0), X, Z)   # the dropped house's front fence (dry itself): dropped with it
	_put(fence, Vector3(100, 12, 86.5), X, Z)   # the kept house's: kept
	var hedge := PackedFloat32Array()
	_put(hedge, Vector3(300, 12, 95), X, Z)     # a front hedge of the house dropped at x 300 (dry itself): dropped with it
	var grass := PackedFloat32Array()
	_put(grass, Vector3(50, 10, 100), X, Z)     # not drawn (skip): left as it is
	var garage := PackedFloat32Array()
	_put(garage, Vector3(200, 10, 100), X, Z)   # a type with no rect (drawn as nothing): left as it is
	var read := [["house_x:k", [2, 2, 2, 1], houses, 16], ["house_wall", [3, 0, 2, 0], boxes, 16], ["house_roof", [1, 1, 0, 0], roofs, 16],
		["chimney", [1, 0, 0, 0], chim, 16], ["bush", [0, 3, 0, 2], bush, 16], ["garden_wall", [1, 1, 0, 0], walls, 16],
		["lawn_grass", [1, 0, 0, 0], grass, 16], ["house_garage:g", [1, 0, 0, 0], garage, 16], ["garden_pier", [0, 1, 0, 0], pier, 16],
		["fence_rail", [1, 0, 0, 1], fence, 16], ["hedge_low", [0, 0, 1, 0], hedge, 16]]
	var dropped := {}
	ScatterScript._drop_in_water(read, ctx, org, dropped)
	var want := {"house_x:k": 3, "house_wall": 3, "house_roof": 1, "chimney": 1, "bush": 2, "garden_wall": 1, "fence_rail": 1, "hedge_low": 1}
	check(dropped == want, "filter: dropped %s, want %s" % [dropped, want])
	var left := {}
	for r in read:
		left[r[0]] = (r[2] as PackedFloat32Array).size() / 16
		var cc: Array = r[1]
		check(int(cc[0]) + int(cc[1]) + int(cc[2]) + int(cc[3]) == left[r[0]], "filter: %s cell counts add up" % r[0])
	check(left["house_x:k"] == 4 and left["house_wall"] == 2 and left["bush"] == 3 and left["lawn_grass"] == 1 and left["house_garage:g"] == 1
		and left["garden_pier"] == 1 and left["fence_rail"] == 1 and left["hedge_low"] == 0, "filter: what is left %s" % [left])
	check(read[0][1] == [1, 0, 2, 1], "filter: house cell counts %s" % [read[0][1]])
	check(read[4][1] == [0, 2, 0, 1], "filter: bush cell counts %s" % [read[4][1]])
	check(read[9][1] == [0, 0, 0, 1], "filter: fence cell counts %s" % [read[9][1]])
	var kept_x: Array = []
	var hb: PackedFloat32Array = read[0][2]
	for i in hb.size() / 16:
		kept_x.append(hb[i * 16 + 3])
	check(kept_x == [100.0, 188.0, 150.0, 211.0], "filter: the right houses kept, in order %s" % [kept_x])
	check(is_equal_approx((read[9][2] as PackedFloat32Array)[3], 100.0) and (read[9][2] as PackedFloat32Array).size() == 16,
		"filter: the kept fence's whole instance copied")
	# no water near the tile: nothing changes, nothing counted
	var far := {"map": _canal_map(), "rects": {"house_x:k": rect}, "tile": 512.0, "skip": {}}
	var r2 := [["bush", [1, 0, 0, 0], PackedFloat32Array(bush.slice(0, 16)), 16]]
	var d2 := {}
	ScatterScript._drop_in_water(r2, far, Vector2(5120, 5120), d2)
	check(d2.is_empty() and (r2[0][2] as PackedFloat32Array).size() == 16, "filter: a tile far from water is left alone")
	# buildings.json outlines (tile-local)
	check(ScatterScript.outline_in_water(ctx, {"pts": [[190, 90], [210, 90], [210, 99], [190, 99]], "base": 11.0}, org), "outline in the canal")
	check(not ScatterScript.outline_in_water(ctx, {"pts": [[190, 60], [210, 60], [210, 80], [190, 80]], "base": 11.0}, org), "outline clear of it")
	check(not ScatterScript.outline_in_water({}, {"pts": [[190, 90], [210, 90], [210, 99]], "base": 11.0}, org), "no water: no outline dropped")
	check(ScatterScript.card_rect({"width": 10.0, "depth": 8.0, "front": 6.0}) == Rect2(-5, -8, 10, 14), "card_rect: house and front garden")

## scatter.gd's water_context, the footprints _drop_in_water tests, from what the MeshLib holds: a voxel type, its plot
## models' boxes merged; a kit type, its model and its card's front garden; types drawn as nothing, none.
func _test_water_context() -> void:
	var assets := ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir().path_join("assets")
	var w := WorldData.new()
	var lib := MeshLib.new()
	check(ScatterScript.water_context(w, lib, assets).is_empty(), "water_context: no water, no context")
	w._water_map = _canal_map()
	lib.lod_variants["house_semi:kit_semi_1930s"] = [_box_mesh(AABB(Vector3(-6, 0, -11), Vector3(12, 7, 17))),
		_box_mesh(AABB(Vector3(-4, 0, -14), Vector3(9, 6, 17)))]
	lib.near["house_semi:kit_semi_1930s"] = lib.lod_variants["house_semi:kit_semi_1930s"][0]
	lib.set_meta("voxel_types", {"house_semi:kit_semi_1930s": 14.0})
	lib.lod_variants["house_garage:kit_garage_flat"] = [VoxelHouses._nothing()]
	lib.near["house_garage:kit_garage_flat"] = VoxelHouses._nothing()
	lib.near["house_bungalow:kit_bungalow_hip"] = _box_mesh(AABB(Vector3(-5, 0, -9), Vector3(10, 5, 9)))
	lib.near["house_wall"] = _box_mesh(AABB(Vector3(-0.5, 0, -0.5), Vector3(1, 1, 1)))
	lib.near["bush"] = _box_mesh(AABB(Vector3(-1, 0, -1), Vector3(2, 2, 2)))
	var ctx: Dictionary = ScatterScript.water_context(w, lib, assets)
	var rects: Dictionary = ctx.get("rects", {})
	check(ctx.get("map") == w.water_map() and is_equal_approx(float(ctx.get("tile", 0.0)), w.tile_size)
		and (ctx.get("skip", {}) as Dictionary).has("lawn_grass"), "water_context: the map, the tile size, the types not drawn")
	check(rects.get("house_semi:kit_semi_1930s") == Rect2(-6, -14, 12, 20),
		"water_context: a voxel type, its plot models' boxes merged %s" % [rects.get("house_semi:kit_semi_1930s")])
	var card: Dictionary = VoxelHouses._card("house_bungalow", "kit_bungalow_hip", assets)
	check(card.has("width") and rects.get("house_bungalow:kit_bungalow_hip") == Rect2(-5, -9, 10, 9).merge(ScatterScript.card_rect(card)),
		"water_context: a kit type, its model and its card's front garden %s" % [rects.get("house_bungalow:kit_bungalow_hip")])
	check(not rects.has("house_garage:kit_garage_flat") and not rects.has("house_wall") and not rects.has("bush"),
		"water_context: drawn as nothing, boxes and the rest have no rect %s" % [rects.keys()])

## A mesh whose box is `ab`.
static func _box_mesh(ab: AABB) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([ab.position, ab.end, Vector3(ab.position.x, ab.end.y, ab.end.z)])
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m

## Write a tile's .inst file as the builder does: [[type, per-cell counts (4), 16-float instances]].
static func _write_inst(path: String, types: Array) -> void:
	var raw := PackedByteArray()
	raw.resize(4)
	raw.encode_u32(0, types.size())
	for t in types:
		var name: PackedByteArray = str(t[0]).to_utf8_buffer()
		var data: PackedFloat32Array = t[2]
		var head := PackedByteArray()
		head.resize(1 + name.size() + 24)
		head.encode_u8(0, name.size())
		for i in name.size():
			head[1 + i] = name[i]
		var o := 1 + name.size()
		head.encode_u32(o, data.size() / 16)
		head.encode_u32(o + 4, 16)
		for k in 4:
			head.encode_u32(o + 8 + 4 * k, int(t[1][k]))
		raw.append_array(head)
		raw.append_array(data.to_byte_array())
	var size := PackedByteArray()
	size.resize(4)
	size.encode_u32(0, raw.size())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(size)
	f.store_buffer(raw.compress(FileAccess.COMPRESSION_DEFLATE))
	f.close()

## hd_grass.gd's garden lawns (_read_lawns, the worker that turns a tile's lawn_grass patches into cards; scatter.gd leaves
## them to it): none in the drawn water. Read from a tile file written here, beside a canal; scatter.gd's _read_tile over
## the same file leaves the lawn alone and drops the bush in the canal.
func _test_lawns() -> void:
	var w := WorldData.new()
	w._water_map = _canal_map()                  # the canal along z = 0 (surface 10), drawn 4.1 m each side
	var route := PackedFloat32Array()
	route.resize(WorldData.ROUTE_STRIDE)
	route[0] = 50.0
	route[2] = 12.0
	route[4] = 4.0                               # a built-up road at (50, 12), 4 m half width
	w.route = route
	var g: Node3D = load("res://scripts/hd_grass.gd").new()
	g.set("world", w)
	var tg := {}
	for cz in range(-3, 4):
		for cx in range(0, 7):
			tg[Vector2i(cx, cz)] = PackedInt32Array([0])
	g.set("_tgrid", tg)
	var cell := [0, 0, 32, 32]
	g.set("cells", {"lawn_0": cell, "lawn_1": cell, "lawn_2": cell, "lawn_3": cell, "lawn_daisy_0": cell, "lawn_daisy_1": cell})
	var lawn := PackedFloat32Array()
	_put(lawn, Vector3(45, 10.0, 1.0), Vector3.RIGHT * 0.5, Vector3.BACK * 0.5)    # in the canal: no cards
	_put(lawn, Vector3(55, 10.0, 6.0), Vector3.RIGHT * 0.5, Vector3.BACK * 0.5)    # beside it: LAWN_PER cards
	_put(lawn, Vector3(60, 13.0, 0.0), Vector3.RIGHT * 0.5, Vector3.BACK * 0.5)    # 3 m over it (a bridge): LAWN_PER cards
	var bush := PackedFloat32Array()
	_put(bush, Vector3(40, 10.0, 0.0), Vector3.RIGHT, Vector3.BACK)                # in the canal
	var path := "user://test_water_map_lawns.inst"
	_write_inst(path, [["bush", [1, 0, 0, 0], bush], ["lawn_grass", [3, 0, 0, 0], lawn]])
	var out := {}
	g.call("_read_lawns", path, Vector3.ZERO, out)
	var cards := 0
	var bufs: Dictionary = out.get("cells", {})
	for k in bufs:
		cards += (bufs[k] as PackedFloat32Array).size() / 20
	var per: int = g.get("LAWN_PER")
	check(int(out.get("seen", 0)) == 3 and cards == 2 * per, "hd_grass lawns: none in the canal (%d patches, %d cards, want %d)" % [int(out.get("seen", 0)), cards, 2 * per])
	g.free()
	var ctx := {"map": w.water_map(), "rects": {}, "tile": 512.0, "skip": {"lawn_grass": true}}
	var out2 := {}
	ScatterScript._read_tile(path, out2, ctx, Vector2.ZERO)
	var left := {}
	for e in out2.get("types", []):
		left[e[0]] = (e[3] as PackedFloat32Array).size() / 16
	check(left == {"bush": 0, "lawn_grass": 3} and out2.get("water_dropped", {}) == {"bush": 1},
		"_read_tile with the water context: the bush in the canal dropped, the lawns left to hd_grass %s %s" % [left, out2.get("water_dropped")])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

## voxel_houses.gd's plot maths, as _house places a plot (the same Transform3D)
func _test_plot_rect() -> void:
	var ab := AABB(Vector3(-6.0, 0.0, -8.5), Vector3(12.0, 7.0, 17.0))
	for card in [{"width": 10.4, "front": 6.0, "garage": true}, {"width": 5.0, "front": 2.4}, {"width": 22.8}, {"width": 4.0, "front": 1.0}]:
		var f: Vector2 = VoxelHouses.plot_fit(ab, card)
		var t := Transform3D(Basis.from_scale(Vector3(f.x, f.x, f.x)), Vector3(0.0, 0.0, f.y))
		var b := t * ab
		var pr: Rect2 = VoxelHouses.plot_rect(ab, card)
		check(pr.position.is_equal_approx(Vector2(b.position.x, b.position.z)) and pr.size.is_equal_approx(Vector2(b.size.x, b.size.z)),
			"plot_rect matches the placed plot for %s" % [card])
		check(is_equal_approx(pr.end.y, float(card.get("front", 0.0))), "the plot's front edge on the card's front %s" % [card])
	check(is_equal_approx(VoxelHouses.plot_fit(ab, {"width": 4.0}).x, 0.75), "plots shrink to 75% at most")
	check(is_equal_approx(VoxelHouses.plot_fit(ab, {"width": 10.0, "garage": true}).x, 1.0), "with its garage room (13.7 m) it keeps its size")

# --- every world --------------------------------------------------------------------------------------------------
var _aabbs := {}
var _rects := {}

func _scan_worlds(quick: bool, only := "") -> void:
	var root := ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
	var assets := root.path_join("assets")
	var lists: Dictionary = VoxelHouses.model_lists(assets.path_join("models_voxel"))
	var wroot := root.path_join("worlds") if only == "" else only
	var dirs: Array = []
	if only != "" and FileAccess.file_exists(only.path_join("water.json")):
		dirs.append(only)
	for d in DirAccess.get_directories_at(wroot):
		if quick and d != "sogocycle-route":
			continue
		if d == "c2c":
			for s in DirAccess.get_directories_at(wroot.path_join(d)):
				dirs.append(wroot.path_join(d).path_join(s))
		else:
			dirs.append(wroot.path_join(d))
	var tot := {}
	var n_worlds := 0
	print("V-013 scan: world | tiles | buildings in water before -> after | in clearance before -> after | paving in water"
		+ " | other in water before -> after | buildings over a lake outline but above it | outlines | dropped | yards, bothies,"
		+ " churches | water.gd's triangles: buildings, paving, other, lawns on them before -> after | map ms")
	for d in dirs:
		if not FileAccess.file_exists(d.path_join("water.json")) or not DirAccess.dir_exists_absolute(d.path_join("tiles")):
			continue
		var st := _scan_world(d, lists, assets)
		n_worlds += 1
		for k in st:
			if typeof(st[k]) == TYPE_INT:
				tot[k] = int(tot.get(k, 0)) + int(st[k])
	print("V-013 scan: %d worlds: buildings in water %d -> %d, in clearance %d -> %d, other in water %d -> %d" % [n_worlds,
		tot.get("b_wet0", 0), tot.get("b_wet1", 0), tot.get("b_near0", 0), tot.get("b_near1", 0), tot.get("o_wet0", 0), tot.get("o_wet1", 0)])
	print("V-013 scan: %d worlds, on water.gd's own triangles: buildings %d -> %d, paving %d -> %d, other %d -> %d, garden lawns %d -> %d;"
		% [n_worlds, tot.get("x_b0", 0), tot.get("x_b1", 0), tot.get("x_p0", 0), tot.get("x_p1", 0), tot.get("x_o0", 0), tot.get("x_o1", 0),
		tot.get("x_l0", 0), tot.get("x_l1", 0)] + " outlines kept on them %d; churches %d (%d in or by water), yards %d, bothies %d (%d)"
		% [tot.get("x_outl", 0), tot.get("churches", 0), tot.get("churches_wet", 0), tot.get("yards", 0), tot.get("bothies", 0), tot.get("yards_wet", 0)])
	check(n_worlds >= (1 if quick or only != "" else 20), "scanned the worlds (%d)" % n_worlds)

func _aabb(path: String) -> AABB:
	if not _aabbs.has(path):
		var m: ArrayMesh = Models._read_mesh(path)
		_aabbs[path] = m.get_aabb() if m != null else AABB()
	return _aabbs[path]

## The ground a house type covers as the game draws it by default (Voxel Village plots; voxel_houses.gd's own maths over
## the plot models), or its kit card for a type with no voxel set; null for one drawn as nothing (kit garages).
func _type_rect(tname: String, lists: Dictionary, assets: String):
	if _rects.has(tname):
		return _rects[tname]
	var src: Dictionary = VoxelHouses.plot_sources(tname, lists, "", assets)
	var r = null
	if src["set"] == "garage":
		r = null
	elif not (src["files"] as Array).is_empty():
		for f in src["files"]:
			var ab := _aabb(str(f))
			if ab.size.x <= 0.0:
				continue
			var pr: Rect2 = VoxelHouses.plot_rect(ab, src["card"])
			r = pr if r == null else (r as Rect2).merge(pr)
	else:
		var card: Dictionary = VoxelHouses._card(tname.get_slice(":", 0), tname.get_slice(":", 1), assets)
		if card.has("width"):
			r = ScatterScript.card_rect(card)
	_rects[tname] = r
	return r

func _scan_world(dir: String, lists: Dictionary, assets: String) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var name := dir.get_file() if dir.get_base_dir().get_file() != "c2c" else "c2c/" + dir.get_file()
	var m := WaterMap.new()
	var wjd = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("water.json")))
	if typeof(wjd) != TYPE_DICTIONARY:
		wjd = {}
	var t_map := Time.get_ticks_usec()
	m.build(wjd)
	var map_ms := (Time.get_ticks_usec() - t_map) / 1000.0
	var D := _drawn(wjd)
	var wj = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("world.json")))
	var ts := float(((wj as Dictionary).get("terrain", {}) as Dictionary).get("tile_size", 512.0))
	var rects := {}
	var ctx := {"map": m, "rects": rects, "tile": ts, "skip": ScatterScript._skip_types()}
	var st := {"tiles": 0, "b_wet0": 0, "b_wet1": 0, "b_near0": 0, "b_near1": 0, "p_wet0": 0, "p_wet1": 0, "o_wet0": 0, "o_wet1": 0,
		"lake_above": 0, "outlines": 0, "x_b0": 0, "x_b1": 0, "x_p0": 0, "x_p1": 0, "x_o0": 0, "x_o1": 0, "x_l0": 0, "x_l1": 0, "x_outl": 0}
	st["cells_bad"] = _cell_mismatches(m)
	st["uncovered"] = _uncovered(D, m)
	check(st["cells_bad"] == 0, "%s: the map's cells agree with point-in-polygon (%d wrong)" % [name, st["cells_bad"]])
	check(st["uncovered"] == 0, "%s: the map covers every triangle water.gd draws (%d not)" % [name, st["uncovered"]])
	var dropped := {}
	var sites_before: Array = []
	var sites_after: Array = []
	var sogo := name == "sogocycle-route"
	var plumbed := false
	for f in DirAccess.get_files_at(dir.path_join("tiles")):
		if not f.ends_with(".inst"):
			continue
		var ij := f.get_basename().substr(2).split("_")
		var org := Vector2(float(ij[0]) * ts, float(ij[1]) * ts)
		var path := dir.path_join("tiles").path_join(f)
		var out := {}
		ScatterScript._read_tile(path, out)
		st["tiles"] += 1
		if m.is_empty() or not m.near_box(Rect2(org, Vector2(ts, ts)).grow(ScatterScript.WATER_REACH)):
			continue
		var read: Array = []
		for e in out.get("types", []):
			var tname: String = e[0]
			if tname.begins_with("house_") and not tname in ["house_wall", "house_wall_flat", "house_roof", "house_roof_hip"]:
				var r = _type_rect(tname, lists, assets)
				if r != null:
					rects[tname] = r
			read.append([tname, (e[2] as Array).duplicate(), e[3], 16])
		_count(read, m, rects, org, ctx["skip"], st, "0", sites_before if sogo else null)
		_xcount(read, D, m, rects, org, ctx["skip"], st, "0")
		var d := {}
		ScatterScript._drop_in_water(read, ctx, org, d)
		for k in d:
			dropped[k] = int(dropped.get(k, 0)) + int(d[k])
		_count(read, m, rects, org, ctx["skip"], st, "1", sites_after if sogo else null)
		_xcount(read, D, m, rects, org, ctx["skip"], st, "1")
		if sogo and not plumbed and f == "t_-3_-1.inst":
			# _read_tile with the context does the same as the steps above
			plumbed = true
			var out2 := {}
			ScatterScript._read_tile(path, out2, ctx, org)
			var same: bool = out2.get("water_dropped", {}) == d and (out2["types"] as Array).size() == read.size()
			for k in read.size():
				same = same and (out2["types"][k][3] as PackedFloat32Array) == (read[k][2] as PackedFloat32Array) and out2["types"][k][2] == read[k][1]
			check(same, "sogocycle t_-3_-1: _read_tile(path, out, ctx, org) = _drop_in_water")
	# buildings.json outlines
	var bj = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("buildings.json"))) if FileAccess.file_exists(dir.path_join("buildings.json")) else null
	if typeof(bj) == TYPE_DICTIONARY:
		for key in bj:
			var ij2 := str(key).split(",")
			var org2 := Vector2(float(ij2[0]) * ts, float(ij2[1]) * ts)
			for b in bj[key]:
				if ScatterScript.outline_in_water(ctx, b, org2):
					st["outlines"] += 1
				else:
					var poly := PackedVector2Array()
					for q in b.get("pts", []):
						poly.append(Vector2(float(q[0]) + org2.x, float(q[1]) + org2.y))
					if poly.size() >= 3 and _drawn_outline(D, poly, float(b.get("base", NAN))):
						st["x_outl"] += 1
	_scan_yards(dir, m, D, st)
	var by := {}
	for k in dropped:
		var base := str(k).get_slice(":", 0)
		by[base] = int(by.get(base, 0)) + int(dropped[k])
	var names: Array = by.keys()
	names.sort()
	print(("V-013 scan: %s | %d | %d -> %d | %d -> %d | %d -> %d | %d -> %d | %d | %d | %s | yards %d, bothies %d (%d by water), churches %d (%d)"
		+ " | %d -> %d, %d -> %d, %d -> %d, %d -> %d, outlines %d | map %.0f ms | %.1f s") % [name,
		st["tiles"], st["b_wet0"], st["b_wet1"], st["b_near0"], st["b_near1"], st["p_wet0"], st["p_wet1"], st["o_wet0"], st["o_wet1"],
		st["lake_above"], st["outlines"], ", ".join(names.map(func(t): return "%s %d" % [t, by[t]])), st["yards"], st["bothies"],
		st["yards_wet"], st["churches"], st["churches_wet"], st["x_b0"], st["x_b1"], st["x_p0"], st["x_p1"], st["x_o0"], st["x_o1"],
		st["x_l0"], st["x_l1"], st["x_outl"], map_ms, (Time.get_ticks_msec() - t0) / 1000.0])
	check(st["yards_wet"] == 0, "%s: no farmyard or bothy in or by the drawn water (%d)" % [name, st["yards_wet"]])
	check(st["churches_wet"] == 0, "%s: no church in or by the drawn water (%d)" % [name, st["churches_wet"]])
	check(st["b_wet1"] == 0 and st["b_near1"] == 0, "%s: no building in or by the drawn water after the filter (%d, %d)" % [name, st["b_wet1"], st["b_near1"]])
	check(st["p_wet1"] == 0 and st["o_wet1"] == 0, "%s: nothing else in the drawn water after it (%d, %d)" % [name, st["p_wet1"], st["o_wet1"]])
	check(st["x_b1"] == 0 and st["x_p1"] == 0 and st["x_o1"] == 0 and st["x_l1"] == 0 and st["x_outl"] == 0,
		"%s: nothing kept stands on water.gd's own triangles (buildings %d, paving %d, other %d, lawns %d, outlines %d)"
		% [name, st["x_b1"], st["x_p1"], st["x_o1"], st["x_l1"], st["x_outl"]])
	if sogo:
		# the four found on 19 Dec 2026 (the owner's bungalow in the Bridgewater Canal first)
		for site in [Vector2(-1153.3, -465.8), Vector2(-1068.7, -514.5), Vector2(66.5, -1704.2), Vector2(1141.5, -1612.1)]:
			check(sites_before.any(func(p): return (p as Vector2).distance_to(site) < 1.0), "sogocycle: a house at %s before" % site)
			check(not sites_after.any(func(p): return (p as Vector2).distance_to(site) < 1.0), "sogocycle: none at %s after" % site)
	return st

## furniture.gd's voxel farmyards (26 x 18 m), moorland bothies and village churches (20 x 17 m; worlds without builder
## landmarks), placed as the game places them on the real world, measured against the drawn water with the bank
## clearance, and against water.gd's own triangles. (A headless MultiMesh keeps no transforms, so a subclass made
## here takes them as furniture.gd hands them to _add_instances.)
const YARD_CATCHER := """extends "res://scripts/furniture.gd"
var got: Array = []
func _add_instances(mesh: Mesh, xforms: Array, col := Color(-1, 0, 0), by_place := true) -> Node3D:
	got.append([mesh, xforms])
	return null
"""

func _scan_yards(dir: String, m: WaterMap, D: Dictionary, st: Dictionary) -> void:
	st["yards"] = 0
	st["bothies"] = 0
	st["yards_wet"] = 0
	st["churches"] = 0
	st["churches_wet"] = 0
	var w := WorldData.new()
	if not w.load_world(dir):
		return
	load("res://scripts/hd_grass.gd").mark_farmland(w)      # (as main.gd / journey.gd do before furniture.build)
	var gd := GDScript.new()
	gd.source_code = YARD_CATCHER
	gd.reload()
	var f: Node3D = gd.new()
	f.set("_w", w)
	var lib := MeshLib.new()
	var farm := BoxMesh.new()
	var bothy := BoxMesh.new()
	var church := BoxMesh.new()
	lib.set_meta("voxel_farms", [farm])
	lib.near["moor_bothy"] = bothy
	lib.near["village_church"] = church
	f.call("_build_village_churches", w, lib)
	f.call("_build_farmsteads", w, lib)
	f.call("_build_moor_bothies", w, lib)
	for g: Array in f.get("got"):
		var what := "yards" if g[0] == farm else ("churches" if g[0] == church else "bothies")
		var half := Vector2(13.0, 9.0) if what == "yards" else (Vector2(10.0, 8.5) if what == "churches" else Vector2(3.5, 3.5))
		for xf: Transform3D in g[1]:
			var c := Vector2(xf.origin.x, xf.origin.z)
			var ax := Vector2(xf.basis.x.x, xf.basis.x.z).normalized()
			var az := Vector2(xf.basis.z.x, xf.basis.z.z).normalized()
			st[what] += 1
			var wet := m.rect_near(c, ax, az, half.x, half.y) or _drawn_poly(D, PackedVector2Array([c - ax * half.x - az * half.y,
				c + ax * half.x - az * half.y, c + ax * half.x + az * half.y, c - ax * half.x + az * half.y]), xf.origin.y)
			if wet:
				st["churches_wet" if what == "churches" else "yards_wet"] += 1
	f.free()

## Count what stands in (or, for buildings, by) the drawn water, measured here on its own (not with the filter's code).
func _count(read: Array, m: WaterMap, rects: Dictionary, org: Vector2, skip: Dictionary, st: Dictionary, tag: String, sites) -> void:
	for r in read:
		var tname: String = r[0]
		var data: PackedFloat32Array = r[2]
		var house := rects.has(tname)
		var boxes := tname == "house_wall" or tname == "house_wall_flat"
		var point := not tname.begins_with("house_") and tname != "chimney" and not skip.has(tname)
		if not house and not boxes and not point:
			continue
		for i in data.size() / 16:
			var o := i * 16
			var c := Vector2(data[o + 3] + org.x, data[o + 11] + org.y)
			var y := data[o + 7]
			if point:
				if m.in_water(c.x, c.y, y):
					st["o_wet" + tag] += 1
				continue
			var ax := Vector2(data[o], data[o + 8])
			var az := Vector2(data[o + 2], data[o + 10])
			var x0: float
			var x1: float
			var z0: float
			var z1: float
			if house:
				if sites != null:
					sites.append(c)
				var rr: Rect2 = rects[tname]
				x0 = rr.position.x
				x1 = rr.end.x
				z0 = rr.position.y
				z1 = rr.end.y
				ax = ax.normalized()
				az = az.normalized()
			else:
				x0 = -0.5
				x1 = 0.5
				z0 = -0.5
				z1 = 0.5
			var poly := PackedVector2Array([c + ax * x0 + az * z0, c + ax * x1 + az * z0, c + ax * x1 + az * z1, c + ax * x0 + az * z1])
			if boxes and absf(data[o + 15] - 0.6) < 0.05:
				if m.poly_near(poly, 0.0, y, false):
					st["p_wet" + tag] += 1
				continue
			if m.poly_near(poly, 0.0, y, false):
				st["b_wet" + tag] += 1
			elif m.poly_near(poly, 0.0, y, true):
				st["b_near" + tag] += 1
			elif tag == "0" and m.poly_near(poly, 0.0, NAN, false):
				st["lake_above"] += 1      # over a lake's outline, but over 2 m above its water (left alone)

# --- water.gd's own triangles ----------------------------------------------------------------------------------------
const XCELL := 32.0
## m: the river surface here (from a triangle's corners) and water_map.gd's (along its segment) differ a little on a
## steep stream; a point this near the height limit is not called wrong
const XTOL := 0.25

## The triangles water.gd draws from a world's water.json, made here as it makes them (not with water_map.gd): each lake
## ring triangulated at its level (islands drawn over), each river a ribbon width / 2 + 0.6 either side of its line,
## offset along the line from the point before to the point after, at each point's level. {"a", "b", "c": corners,
## "la", "lb", "lc": the surface at each, "lake": the lake (-1: a river), "level": per lake, "inner": per lake its islands,
## "grid": XCELL cell -> triangles}.
func _drawn(wj: Dictionary) -> Dictionary:
	var A := PackedVector2Array()
	var B := PackedVector2Array()
	var C := PackedVector2Array()
	var LA := PackedFloat32Array()
	var LB := PackedFloat32Array()
	var LC := PackedFloat32Array()
	var LK := PackedInt32Array()
	var levels := PackedFloat32Array()
	var inner: Array = []
	for lake in wj.get("lakes", []):
		var k := levels.size()
		var level := float(lake["level"])
		levels.append(level)
		var isl: Array = []
		for ring in lake.get("inner", []):
			var q := PackedVector2Array()
			for p in ring:
				q.append(Vector2(float(p[0]), float(p[1])))
			if q.size() >= 3:
				isl.append(q)
		inner.append(isl)
		for ring in lake["outer"]:
			var pts := PackedVector2Array()
			for p in ring:
				pts.append(Vector2(float(p[0]), float(p[1])))
			if pts.size() > 3 and pts[0].distance_to(pts[pts.size() - 1]) < 0.01:
				pts.remove_at(pts.size() - 1)
			var tris := Geometry2D.triangulate_polygon(pts)
			for t in range(0, tris.size(), 3):
				A.append(pts[tris[t]])
				B.append(pts[tris[t + 1]])
				C.append(pts[tris[t + 2]])
				LA.append(level)
				LB.append(level)
				LC.append(level)
				LK.append(k)
	for river in wj.get("rivers", []):
		var pts: Array = river["pts"]
		if pts.size() < 2:
			continue
		var hw := float(river["width"]) * 0.5 + 0.6
		var prev_l := Vector2.ZERO
		var prev_r := Vector2.ZERO
		var prev_y := 0.0
		for k in pts.size():
			var a: Array = pts[maxi(k - 1, 0)]
			var b: Array = pts[mini(k + 1, pts.size() - 1)]
			var d := Vector2(float(b[0]) - float(a[0]), float(b[1]) - float(a[1])).normalized()
			var rgt := Vector2(-d.y, d.x)
			var c := Vector2(float(pts[k][0]), float(pts[k][1]))
			var y := float(pts[k][2])
			var l := c - rgt * hw
			var r := c + rgt * hw
			if k > 0:
				for tri in [[prev_l, prev_r, r, prev_y, prev_y, y], [prev_l, r, l, prev_y, y, y]]:
					A.append(tri[0])
					B.append(tri[1])
					C.append(tri[2])
					LA.append(tri[3])
					LB.append(tri[4])
					LC.append(tri[5])
					LK.append(-1)
			prev_l = l
			prev_r = r
			prev_y = y
	var grid := {}
	for t in A.size():
		var box := Rect2(A[t], Vector2.ZERO).expand(B[t]).expand(C[t])
		for cz in range(floori(box.position.y / XCELL), floori(box.end.y / XCELL) + 1):
			for cx in range(floori(box.position.x / XCELL), floori(box.end.x / XCELL) + 1):
				var key := Vector2i(cx, cz)
				var lst: PackedInt32Array = grid.get(key, PackedInt32Array())
				lst.append(t)
				grid[key] = lst
	return {"a": A, "b": B, "c": C, "la": LA, "lb": LB, "lc": LC, "lake": LK, "level": levels, "inner": inner, "grid": grid}

## Does what stands at p (its base at y) stand on one of water.gd's triangles? A lake counts below its level + ABOVE,
## and on an island only below its level; a river (when `footprint`, any height: a house over a cutting) below its
## surface there + ABOVE.
func _drawn_at(D: Dictionary, p: Vector2, y: float, footprint := false) -> bool:
	var lst = (D["grid"] as Dictionary).get(Vector2i(floori(p.x / XCELL), floori(p.y / XCELL)))
	if lst == null:
		return false
	var A: PackedVector2Array = D["a"]
	var B: PackedVector2Array = D["b"]
	var C: PackedVector2Array = D["c"]
	var LK: PackedInt32Array = D["lake"]
	for t: int in lst:
		if not Geometry2D.point_is_inside_triangle(p, A[t], B[t], C[t]):
			continue
		var k := LK[t]
		if k >= 0:
			var level: float = (D["level"] as PackedFloat32Array)[k]
			if is_nan(y):
				return true
			if y >= level + WaterMap.ABOVE:
				continue
			if y >= level:
				var isle := false
				for ring: PackedVector2Array in D["inner"][k]:
					if Geometry2D.is_point_in_polygon(p, ring):
						isle = true
						break
				if isle:
					continue
			return true
		if footprint or is_nan(y):
			return true
		if y < _surface(D, t, p) + WaterMap.ABOVE - XTOL:
			return true
	return false

## The surface of river triangle t at p (from its corners).
func _surface(D: Dictionary, t: int, p: Vector2) -> float:
	var a: Vector2 = (D["a"] as PackedVector2Array)[t]
	var b: Vector2 = (D["b"] as PackedVector2Array)[t]
	var c: Vector2 = (D["c"] as PackedVector2Array)[t]
	var den := (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
	if absf(den) < 1e-9:
		return (D["la"] as PackedFloat32Array)[t]
	var wa := ((b.y - c.y) * (p.x - c.x) + (c.x - b.x) * (p.y - c.y)) / den
	var wb := ((c.y - a.y) * (p.x - c.x) + (a.x - c.x) * (p.y - c.y)) / den
	return wa * (D["la"] as PackedFloat32Array)[t] + wb * (D["lb"] as PackedFloat32Array)[t] + (1.0 - wa - wb) * (D["lc"] as PackedFloat32Array)[t]

## Does a footprint (4 corners in order: a parallelogram) stand on any of water.gd's triangles (_drawn_at, every 0.75 m)?
func _drawn_poly(D: Dictionary, poly: PackedVector2Array, y: float) -> bool:
	if not _drawn_near(D, poly):
		return false
	var u := poly[1] - poly[0]
	var v := poly[3] - poly[0]
	var nu := maxi(1, ceili(u.length() / 0.75))
	var nv := maxi(1, ceili(v.length() / 0.75))
	for i in nu + 1:
		for j in nv + 1:
			if _drawn_at(D, poly[0] + u * (float(i) / nu) + v * (float(j) / nv), y, true):
				return true
	return false

## Does an outline (any polygon) stand on any of water.gd's triangles (its corners, and inside it every 0.75 m)?
func _drawn_outline(D: Dictionary, poly: PackedVector2Array, y: float) -> bool:
	if not _drawn_near(D, poly):
		return false
	for p in poly:
		if _drawn_at(D, p, y, true):
			return true
	var box := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		box = box.expand(p)
	var x := box.position.x
	while x <= box.end.x:
		var z := box.position.y
		while z <= box.end.y:
			var p := Vector2(x, z)
			if Geometry2D.is_point_in_polygon(p, poly) and _drawn_at(D, p, y, true):
				return true
			z += 0.75
		x += 0.75
	return false

## Any of water.gd's triangles in the cells round the polygon?
func _drawn_near(D: Dictionary, poly: PackedVector2Array) -> bool:
	var box := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		box = box.expand(p)
	var grid: Dictionary = D["grid"]
	for cz in range(floori(box.position.y / XCELL), floori(box.end.y / XCELL) + 1):
		for cx in range(floori(box.position.x / XCELL), floori(box.end.x / XCELL) + 1):
			if grid.has(Vector2i(cx, cz)):
				return true
	return false

## water.gd's triangles the map does not cover: the middle of each, just under its surface, must be in the map's water.
## (Slivers under 0.01 m2 draw nothing: the triangulation leaves a few along a lake's straight shore, their middle on
## the shore line itself, e.g. one of 0.005 m2 on climb-horseshoe-pass.)
func _uncovered(D: Dictionary, m: WaterMap) -> int:
	var A: PackedVector2Array = D["a"]
	var B: PackedVector2Array = D["b"]
	var C: PackedVector2Array = D["c"]
	var LK: PackedInt32Array = D["lake"]
	var bad := 0
	for t in A.size():
		if absf((B[t] - A[t]).cross(C[t] - A[t])) < 0.02:
			continue
		var p := (A[t] + B[t] + C[t]) / 3.0
		var lv: float = (D["level"] as PackedFloat32Array)[LK[t]] if LK[t] >= 0 else _surface(D, t, p)
		if not m.in_water(p.x, p.y, lv - 0.1):
			bad += 1
	return bad

## Count what stands on water.gd's triangles (_drawn_at), measured without water_map.gd: buildings (x_b) and paving
## (x_p) by their footprints, the rest (x_o) by their origin, the garden lawns (x_l) as hd_grass.gd draws them (after the
## filter, those it leaves out are left out here too).
func _xcount(read: Array, D: Dictionary, m: WaterMap, rects: Dictionary, org: Vector2, skip: Dictionary, st: Dictionary, tag: String) -> void:
	for r in read:
		var tname: String = r[0]
		var data: PackedFloat32Array = r[2]
		var house := rects.has(tname)
		var boxes := tname == "house_wall" or tname == "house_wall_flat"
		var lawn := tname == "lawn_grass"
		var point := not tname.begins_with("house_") and tname != "chimney" and not skip.has(tname)
		if not (house or boxes or lawn or point):
			continue
		for i in data.size() / 16:
			var o := i * 16
			var c := Vector2(data[o + 3] + org.x, data[o + 11] + org.y)
			var y := data[o + 7]
			if lawn:
				if tag == "1" and m.in_water(c.x, c.y, y):
					continue          # (hd_grass.gd _read_lawns leaves it out)
				if _drawn_at(D, c, y):
					st["x_l" + tag] += 1
				continue
			if point:
				if _drawn_at(D, c, y):
					st["x_o" + tag] += 1
				continue
			var ax := Vector2(data[o], data[o + 8])
			var az := Vector2(data[o + 2], data[o + 10])
			var rr := Rect2(-0.5, -0.5, 1.0, 1.0)
			if house:
				rr = rects[tname]
				ax = ax.normalized()
				az = az.normalized()
			var poly := PackedVector2Array([c + ax * rr.position.x + az * rr.position.y, c + ax * rr.end.x + az * rr.position.y,
				c + ax * rr.end.x + az * rr.end.y, c + ax * rr.position.x + az * rr.end.y])
			if _drawn_poly(D, poly, y):
				st[("x_p" if boxes and absf(data[o + 15] - 0.6) < 0.05 else "x_b") + tag] += 1
