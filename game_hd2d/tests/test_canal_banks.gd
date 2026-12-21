extends SceneTree
## V-014 canal banks on sogocycle-route (headless; its rivers and streams: test_river_banks.gd): the Bridgewater Canal (water.json rivers 1, 4, 7, 8, 9) lifted as one
## pound to 24.51 with no step at its joins; its road bridge (world.json bridges[0]) patched to that level with an arch
## rise of at least 1.5 m; every 20 m along each lined run the drawn ground (the LOD 0 triangles of the baked heights)
## below the water (W - 0.05) and below the coping / strip tops; road texels left exactly as they were (but those next
## to the water where it passes under the road bridge: the water's ceiling cuts through there, inside the masonry); and every
## script V-014 touched loads.
## Run: godot --headless --path game_hd2d --script res://tests/test_canal_banks.gd

const WaterBanks := preload("res://scripts/water_banks.gd")

var failed := false
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		push_error("FAIL: " + message)
		failed = true

func _initialize() -> void:
	call_deferred("_run")
	create_timer(600.0).timeout.connect(func():
		push_error("FAIL: test_canal_banks did not finish (a script error above?)")
		quit(1))

func _run() -> void:
	for p in ["res://scripts/water_banks.gd", "res://scripts/bank_mesh.gd", "res://scripts/world_data.gd", "res://scripts/terrain.gd",
			"res://scripts/water.gd", "res://scripts/scatter.gd", "res://scripts/water_map.gd"]:
		var s = load(p)
		check(s is GDScript and (s as GDScript).can_instantiate(), "%s loads" % p)
	var root := ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
	var dir := root.path_join("worlds").path_join("sogocycle-route")
	var t0 := Time.get_ticks_msec()
	var w := WorldData.new()
	check(w.load_world(dir), "sogocycle-route loads")
	print("load_world %d ms" % (Time.get_ticks_msec() - t0))
	var b: WaterBanks = w.banks
	check(b != null, "banks planned")
	if b == null:
		quit(1)
		return
	print(b.log_line())
	# --- the pound
	var seen := {}
	for e in w.water_data["rivers"]:
		var src := int(e.get("src", -1))
		if src in [1, 4, 7, 8, 9]:
			seen[src] = true
			for q in e["pts"]:
				check(absf(float(q[2]) - 24.51) <= 0.01, "river %d level %.3f is the pound's 24.51" % [src, float(q[2])])
	check(seen.size() == 5, "pieces 1, 4, 7, 8, 9 all there (%d)" % seen.size())
	for r in b.runs:
		if r["kind"] != "canal":
			continue          # (rivers and streams: test_river_banks.gd)
		var W: PackedFloat32Array = r["W"]
		for k in range(1, W.size()):
			check(absf(W[k] - W[k - 1]) <= 0.01, "no level step along a run (%.3f -> %.3f)" % [W[k - 1], W[k]])
	for jp in [Vector2(-205.14, -475.04), Vector2(670.8, -1121.05), Vector2(676.36, -1122.77), Vector2(-198.74, -478.91)]:
		check(absf(w.water_map().level_at(jp.x, jp.y) - 24.51) <= 0.01, "the water map at the join %s: 24.51" % [jp])
	# --- the bridge
	var br: Dictionary = w.bridges[0]
	check(absf(float(br["water_y"]) - 24.51) <= 0.005 and absf(float(br["bed_y"]) - 23.41) <= 0.005,
		"bridges[0] water_y %.2f bed_y %.2f" % [float(br["water_y"]), float(br["bed_y"])])
	var spring := float(br["water_y"]) + 0.35
	var rise := maxf(float(br["road_y"]) - 0.65, spring + 0.6) - spring
	check(rise >= 1.5, "arch rise %.2f m (>= 1.5)" % rise)
	# --- road texels untouched (pinned: the road ceiling within 0.5 m of the original ground)
	var pinned_bad := 0
	var pinned_n := 0
	var under_bridge := 0
	for ij in b.tiles:
		var rec: Dictionary = b.tiles[ij]
		var cpath := w.tile_path(ij, "_c.zf32")
		if not FileAccess.file_exists(cpath):
			continue
		var R := WorldData.read_zf32(cpath)
		var idx: PackedInt32Array = rec["idx"]
		var hn: PackedFloat32Array = rec["h"]
		var ho: PackedFloat32Array = rec["h_old"]
		var zs: PackedByteArray = rec["zone"]
		var wet := {}
		for i in idx.size():
			if zs[i] == WaterBanks.Z_WATER:
				wet[idx[i]] = true
		for i in idx.size():
			if zs[i] != WaterBanks.Z_WATER and R[idx[i]] < ho[i] + 0.5:
				var q := idx[i]
				var by_water := false
				for o in [-w.hi_n - 1, -w.hi_n, -w.hi_n + 1, -1, 1, w.hi_n - 1, w.hi_n, w.hi_n + 1]:
					if wet.has(q + o):
						by_water = true
				if by_water:
					under_bridge += 1        # the water passes under the road here (a bridge): its ceiling cuts through
					continue
				pinned_n += 1
				if absf(hn[i] - ho[i]) > 0.001:
					pinned_bad += 1
					print("  road texel moved: tile %s (%d, %d) zone %d %.3f -> %.3f (ceiling %.3f)" % [ij, idx[i] % w.hi_n,
						idx[i] / w.hi_n, zs[i], ho[i], hn[i], R[idx[i]]])
	check(pinned_bad == 0, "road texels unchanged (%d of %d moved)" % [pinned_bad, pinned_n])
	print("road texels in the band: %d, moved %d; %d more next to the water under the bridge (lowered to its ceiling)" % [pinned_n, pinned_bad, under_bridge])
	# --- cross-sections every 20 m
	var worst_w := -INF
	var worst_s := -INF
	var nw := 0
	var ns := 0
	var skipped := 0
	for r in b.runs:
		if r["kind"] != "canal":
			continue
		var cum: PackedFloat32Array = r["cum"]
		var rw: float = r["rw"]
		var s := 10.0
		while s < cum[-1] - 10.0:
			var f := WaterBanks.frame_at(r, s)
			var k: int = f[0]
			var c: Vector2 = f[1]
			var t: float = f[3]
			var d: Vector2 = r["D"][k]
			var nrm := Vector2(-d.y, d.x)
			var wl := lerpf(r["W"][k], r["W"][k + 1], t)
			for side in 2:
				var sg := 1.0 if side == 0 else -1.0
				var cc := lerpf(r["C"][side][k], r["C"][side][k + 1], t)
				var sw := lerpf(r["S"][side][k], r["S"][side][k + 1], t)
				var du := -rw + 0.25
				while du < sw - 0.05:
					var p := c + nrm * sg * (rw + du)
					du += 0.25
					var dd := du - 0.25
					if w.on_road(p.x, p.y, 1.0) or _near_road_texel(w, p):
						skipped += 1
						continue
					var g := _drawn(w, p)
					if dd < -0.05:
						worst_w = maxf(worst_w, g - wl)
						nw += 1
						check(g <= wl - 0.05, "water at s %.0f side %d du %.2f: ground %.3f over W - 0.05 (%.3f)" % [s, side, dd, g, wl - 0.05])
					elif dd > float(r["cope"]) + 0.05:
						worst_s = maxf(worst_s, g - (cc - 0.03))
						ns += 1
						check(g <= cc - 0.03, "strip at s %.0f side %d du %.2f: ground %.3f over its top %.3f" % [s, side, dd, g, cc - 0.03])
			s += 20.0
	print("cross-sections: water points %d (highest ground W %+.3f), strip points %d (highest ground top %+.3f), %d near the road skipped"
		% [nw, worst_w, ns, worst_s, skipped])
	check(nw > 1000 and ns > 1000, "cross-sections sampled")
	# --- the dry heights (the aprons past the strips follow them): never below the drawn ground, and above it only near
	# the water (within the water ceiling's 3 x 3 reach and the strip: ~2.8 m past the wall face, with the 2 m texels)
	for ij in b.tiles:
		var rec: Dictionary = b.tiles[ij]
		var hn: PackedFloat32Array = rec["h"]
		var hd: PackedFloat32Array = rec["hd"]
		var below := 0
		var far := 0
		for i in hn.size():
			if hd[i] < hn[i] - 0.0001:
				below += 1
			if hd[i] > hn[i] + 0.001:
				var t: int = rec["idx"][i]
				var px: float = ij.x * w.tile_size + (t % w.hi_n) * w.hi_res
				var pz: float = ij.y * w.tile_size + (t / w.hi_n) * w.hi_res
				var near_water := false
				for dj in range(-1, 2):
					for di in range(-1, 2):
						if b.zone_at(px + di * w.hi_res, pz + dj * w.hi_res) == WaterBanks.Z_WATER:
							near_water = true
				if not near_water:
					far += 1
		check(below == 0, "tile %s: %d dry heights below the drawn ground" % [ij, below])
		check(far == 0, "tile %s: %d dry heights differ away from the water" % [ij, far])
	print("test_canal_banks: %d checks, %s" % [checks, "FAILED" if failed else "all passed"])
	quit(1 if failed else 0)

## The ground as drawn at LOD 0: the baked heights' triangle under p (split along the b-c diagonal, as the terrain mesh).
func _drawn(w: WorldData, p: Vector2) -> float:
	var ij := Vector2i(floori(p.x / w.tile_size), floori(p.y / w.tile_size))
	var h := w.load_tile_heights(ij)
	var n := w.hi_n
	var fx := (p.x - ij.x * w.tile_size) / w.hi_res
	var fz := (p.y - ij.y * w.tile_size) / w.hi_res
	var i := clampi(floori(fx), 0, n - 2)
	var j := clampi(floori(fz), 0, n - 2)
	var u := fx - i
	var v := fz - j
	var a := h[j * n + i]
	var bb := h[j * n + i + 1]
	var c := h[(j + 1) * n + i]
	var d := h[(j + 1) * n + i + 1]
	if u + v <= 1.0:
		return a + (bb - a) * u + (c - a) * v
	return d + (c - d) * (1.0 - u) + (bb - d) * (1.0 - v)

var _orig := {}

## Within 3 texels of a road texel (the road-side rule's exceptions: the verge is never pulled down).
func _near_road_texel(w: WorldData, p: Vector2) -> bool:
	var ij := Vector2i(floori(p.x / w.tile_size), floori(p.y / w.tile_size))
	if not _orig.has(ij):
		var cpath := w.tile_path(ij, "_c.zf32")
		_orig[ij] = [WorldData.read_zf32(w.tile_path(ij, ".zf32")), WorldData.read_zf32(cpath) if FileAccess.file_exists(cpath) else PackedFloat32Array()]
	var G: PackedFloat32Array = _orig[ij][0]
	var R: PackedFloat32Array = _orig[ij][1]
	if R.is_empty():
		return false
	var n := w.hi_n
	var i0 := roundi((p.x - ij.x * w.tile_size) / w.hi_res)
	var j0 := roundi((p.y - ij.y * w.tile_size) / w.hi_res)
	for j in range(maxi(0, j0 - 3), mini(n - 1, j0 + 3) + 1):
		for i in range(maxi(0, i0 - 3), mini(n - 1, i0 + 3) + 1):
			if R[j * n + i] < G[j * n + i] + 0.5:
				return true
	return false
