extends SceneTree
## V-014 natural channels (water_banks.gd _carve_tile; Chris, 20 Dec 2026: "Fix buried streams"; headless). Per world,
## along every natural stream (and river narrower than OPEN_W) as the plan carves it, every 1 m (SAMPLE), 3 m in from
## its ends, the drawn ground (the LOD 0 triangles of the heights as loaded) against its ribbon's level W:
##   at the line at least LINE_DROP under W at LINE_SHARE of the samples, and over the ribbon's width (hw = width / 2 +
##   0.6, every 0.25 m) under W over AREA_SHARE of it; samples by a road texel (3 texels), a visible lake, a walled run's
##   zone, or where the cut is capped (the original ground at the line more than CARVE_MAX over the bed) left out (counted);
##   every carved texel (zones Z_NBED, Z_NBANK): lowered only, not a road texel (nor within GUARD of one), not in a visible
##   lake nor a walled run's water, coping or strip (zone_at), and no step between neighbouring texels grown by the
##   carve by more than CARVE_STEP or past CARVE_STEEP (35 degrees) (at a tile edge at most EDGE_STEPS x the texels);
##   at the far LODs (FAR: a vertex every 4 and 8 m, with the channel ceiling, _drawn_far) the line LINE_DROP under W at
##   FAR_LINE of the samples; and the plan's choice of pieces on made-up ones (_plan_kinds).
## With -- --no-stream-carve: the same measures printed (before), nothing checked.
## Run: godot --headless --path game_hd2d --script res://tests/test_stream_carve.gd [-- --worlds=a,b]

const WaterBanks := preload("res://scripts/water_banks.gd")
const SAMPLE := 1.0
const LINE_DROP := 0.1
const LINE_SHARE := 0.98
const AREA_SHARE := 0.85
const EDGE_STEPS := 0.002       # x the carved texels
const FAR := [2, 4]             # the far LODs measured: a vertex every 2 x this m (terrain.gd sub 128, 64)
const FAR_LINE := [0.98, 0.98]  # ... the line at least LINE_DROP under its ribbon at these shares

var failed := false
var checks := 0
var fails := 0
var _orig := {}
var _far := {}                  # [ij, k] -> PackedFloat32Array: the vertex heights at stride k (_drawn_far)

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		if fails <= 40:
			push_error("FAIL: " + message)
		failed = true

func _initialize() -> void:
	call_deferred("_run")
	create_timer(900.0).timeout.connect(func():
		push_error("FAIL: test_stream_carve did not finish (a script error above?)")
		quit(1))

func _run() -> void:
	var worlds := ["sogocycle-route", "climb-trough-of-bowland", "climb-snake-pass", "climb-bank-road-matlock"]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--worlds="):
			worlds = Array(a.trim_prefix("--worlds=").split(",", false))
	var root := ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
	for wn in worlds:
		_world(root.path_join("worlds").path_join(wn), wn)
	print("test_stream_carve: %d checks, %s" % [checks, "FAILED (%d)" % fails if failed else "all passed"])
	quit(1 if failed else 0)

func _world(dir: String, wn: String) -> void:
	var off := "--no-stream-carve" in OS.get_cmdline_user_args()
	_orig.clear()
	_far.clear()
	var w := WorldData.new()
	var t0 := Time.get_ticks_msec()
	check(w.load_world(dir), "%s loads" % wn)
	print("%s: load_world %d ms" % [wn, Time.get_ticks_msec() - t0])
	var b: WaterBanks = w.banks
	var pieces: Array = []
	if b != null and not b.carve.is_empty():
		pieces = b.carve
		print(b.carve_line())
	else:
		# (the carve off: the pieces it would carve, from a plan of its own)
		var raw = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("water.json")))
		var pb := WaterBanks.new()
		pb.plan(w, raw, true, [])
		pieces = pb.carve
		pb.release()
	check(off or not pieces.is_empty(), "%s: natural channels to carve" % wn)
	if not off:
		_plan_kinds()
	_measure(w, b, wn, pieces, off)
	if not off and b != null:
		# (the heights before the carve: the same plan stamped with the carve off)
		var raw = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("water.json")))
		var b0 := WaterBanks.new()
		b0.carve_on = false
		b0.plan(w, raw, true, [])
		if not b0.runs.is_empty():
			b0.stamp_all(w)
		b0.release()
		_texels(w, b, b0, wn)

## The plan's choice on made-up pieces (no test world has a natural river under OPEN_W): a natural river 3 m wide and a
## stream are carved, a river OPEN_W wide is not, nor a walled one.
func _plan_kinds() -> void:
	var pb := WaterBanks.new()
	var line := [[0.0, 0.0, 10.0], [40.0, 0.0, 9.8], [80.0, 10.0, 9.6]]
	pb._carve_plan([{"kind": "river", "width": 3.0, "why": "natural", "skip": true, "pts": line},
		{"kind": "river", "width": WaterBanks.OPEN_W, "why": "natural", "skip": true, "pts": line},
		{"kind": "stream", "width": 2.5, "why": "natural", "skip": true, "pts": line},
		{"kind": "stream", "width": 2.5, "pts": line, "run": 0}])
	var kinds: Array = []
	for cv in pb.carve:
		kinds.append(str(cv["kind"]))
	check(kinds == ["river", "stream"], "the plan carves a natural river under %.0f m and a stream, not a wider river nor a walled piece (%s)" % [WaterBanks.OPEN_W, str(kinds)])
	if pb.carve.size() == 2:
		check(is_equal_approx(float(pb.carve[0]["D"]), 0.45) and is_equal_approx(float(pb.carve[0]["hw"]), 2.1),
			"a 3 m river's bed depth and ribbon half width (%.2f, %.2f)" % [float(pb.carve[0]["D"]), float(pb.carve[0]["hw"])])

## The ribbon against the drawn ground along every piece.
func _measure(w: WorldData, b: WaterBanks, wn: String, pieces: Array, off: bool) -> void:
	var st := {"stream": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "river": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]}   # n, line above W,
	# line >= 0.1 under, line >= 0.3 under, area n, area under W, skipped, capped; then per FAR stride the line >= 0.1
	# under and the area under W
	var cap_drop := WaterBanks.CARVE_MAX
	for pc in pieces:
		var P: PackedVector2Array = pc["P"]
		var W: PackedFloat32Array = pc["W"]
		var hw: float = pc["hw"]
		var a: Array = st[pc["kind"]]
		var total: float = pc["len"]
		var acc := 0.0
		for k in P.size() - 1:
			var ln := P[k].distance_to(P[k + 1])
			var d := (P[k + 1] - P[k]) / maxf(ln, 1e-6)
			var nv := Vector2(-d.y, d.x)
			var t := fmod(SAMPLE - fmod(acc, SAMPLE), SAMPLE)
			while t < ln:
				var at := acc + t
				var p := P[k] + d * t
				var wl := lerpf(W[k], W[k + 1], t / ln)
				t += SAMPLE
				if at < 3.0 or at > total - 3.0:
					continue
				if _near_road_texel(w, p, 3) or _by_lake(w, p) or (b != null and _walled_near(b, p, hw + 1.0)):
					a[6] += 1
					continue
				var g0 := _orig_ground(w, p)
				if is_nan(g0):
					a[6] += 1
					continue
				if g0 > wl - float(pc["D"]) + cap_drop + 0.05:
					a[7] += 1
					continue
				var g := _drawn(w, p)
				a[0] += 1
				if g > wl:
					a[1] += 1
				if g <= wl - LINE_DROP:
					a[2] += 1
				if g <= wl - 0.3:
					a[3] += 1
				for f in FAR.size():
					if _drawn_far(w, b, p, FAR[f]) <= wl - LINE_DROP:
						a[8 + 2 * f] += 1
				var e := -hw + 0.125
				while e < hw:
					var q := p + nv * e
					e += 0.25
					var gq := _drawn(w, q)
					if is_nan(gq):
						continue
					a[4] += 1
					if gq < wl:
						a[5] += 1
					for f in FAR.size():
						if _drawn_far(w, b, q, FAR[f]) < wl:
							a[9 + 2 * f] += 1
			acc += ln
	for kind in st:
		var a: Array = st[kind]
		if int(a[0]) == 0:
			continue
		var n := float(a[0])
		print("%s %s %s: %d samples (1 m), line above the ribbon %.1f %%, at least %.1f m under %.1f %%, 0.3 m under %.1f %%; ribbon area showing %.1f %%; left out: by a road, lake or walled run %d, cut capped %d"
			% [wn, kind, "BEFORE (carve off)" if off else "after", int(a[0]), 100.0 * a[1] / n, LINE_DROP, 100.0 * a[2] / n, 100.0 * a[3] / n,
			100.0 * a[5] / maxf(1.0, a[4]), int(a[6]), int(a[7])])
		var fs: Array = []
		for f in FAR.size():
			fs.append("vertex every %d m: line %.1f %%, area %.1f %%" % [2 * FAR[f], 100.0 * a[8 + 2 * f] / n, 100.0 * a[9 + 2 * f] / maxf(1.0, a[4])])
		print("%s %s far LODs: %s" % [wn, kind, "; ".join(fs)])
		if not off:
			for f in FAR.size():
				check(float(a[8 + 2 * f]) / n >= FAR_LINE[f], "%s %s: a vertex every %d m, the line %.1f m under its ribbon at %.1f %% of samples (%.0f %%)" % [wn, kind, 2 * FAR[f], LINE_DROP, 100.0 * a[8 + 2 * f] / n, FAR_LINE[f] * 100.0])
			check(float(a[2]) / n >= LINE_SHARE, "%s %s: the line %.1f m under its ribbon at %.1f %% of samples (%.0f %%)" % [wn, kind, LINE_DROP, 100.0 * a[2] / n, LINE_SHARE * 100.0])
			check(float(a[5]) / maxf(1.0, a[4]) >= AREA_SHARE, "%s %s: ribbon area showing %.1f %% (%.0f %%)" % [wn, kind, 100.0 * a[5] / maxf(1.0, a[4]), AREA_SHARE * 100.0])

## Every carved texel: lowered only, off the roads, lakes and walled zones; no new step over CARVE_STEP.
func _texels(w: WorldData, b: WaterBanks, b0: WaterBanks, wn: String) -> void:
	var n := w.hi_n
	var per := n - 1
	var carved := 0
	var bad_raise := 0
	var bad_road := 0
	var bad_lake := 0
	var bad_zone := 0
	var steps_in := 0
	var steps_edge := 0
	var deepest := 0.0
	for ij: Vector2i in b.tiles:
		var rec: Dictionary = b.tiles[ij]
		var idx: PackedInt32Array = rec["idx"]
		var hn: PackedFloat32Array = rec["h"]
		var ho: PackedFloat32Array = rec["h_old"]
		var zs: PackedByteArray = rec["zone"]
		var o := _orig_tile(w, ij)
		var G: PackedFloat32Array = o[0]
		var R: PackedFloat32Array = o[1]
		var H := w.load_tile_heights(ij)
		var B := b0.apply_heights(ij, G.duplicate())        # (before the carve)
		var pos := {}
		for x in idx.size():
			pos[idx[x]] = x
		for x in idx.size():
			if zs[x] != WaterBanks.Z_NBED and zs[x] != WaterBanks.Z_NBANK:
				continue
			carved += 1
			var q := idx[x]
			var i := q % n
			var j := q / n
			var px := ij.x * w.tile_size + i * w.hi_res
			var pz := ij.y * w.tile_size + j * w.hi_res
			deepest = maxf(deepest, B[q] - hn[x])
			if hn[x] > B[q] + 0.0005:
				bad_raise += 1
			if not R.is_empty():
				for jj in range(maxi(0, j - WaterBanks.GUARD), mini(per - 1, j + WaterBanks.GUARD) + 1):
					for ii in range(maxi(0, i - WaterBanks.GUARD), mini(per - 1, i + WaterBanks.GUARD) + 1):
						if R[jj * n + ii] < G[jj * n + ii] + WaterBanks.PIN:
							bad_road += 1
			if b._vis_lake(px, pz):
				bad_lake += 1
			if b.zone_at(px, pz) != WaterBanks.Z_NONE:
				bad_zone += 1
			# steps to the right and below, the neighbour carved or never edited (walled texels: their own rules)
			for oo in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]:
				var i2: int = i + oo.x
				var j2: int = j + oo.y
				if i2 < 0 or j2 < 0 or i2 > per or j2 > per:
					continue
				var q2 := j2 * n + i2
				if pos.has(q2):
					var z2: int = zs[pos[q2]]
					if z2 != WaterBanks.Z_NBED and z2 != WaterBanks.Z_NBANK and z2 != WaterBanks.Z_NONE and z2 != WaterBanks.Z_ENV:
						continue
					if (z2 == WaterBanks.Z_NBED or z2 == WaterBanks.Z_NBANK) and q2 < q:
						continue          # (each pair of carved texels once)
				var od := absf(B[q] - B[q2])
				if absf(H[q] - H[q2]) > minf(od + WaterBanks.CARVE_STEP, maxf(WaterBanks.CARVE_STEEP, od)) + 0.01:
					if i == 0 or j == 0 or i == per or j == per or i2 == 0 or j2 == 0 or i2 == per or j2 == per:
						steps_edge += 1
					else:
						steps_in += 1
						if steps_in <= 5:
							print("%s: step %.2f (was %.2f) at (%.1f, %.1f)" % [wn, absf(H[q] - H[q2]), od, px, pz])
	print("%s: carved texels %d (deepest %.2f m); raised %d, by a road %d, in a lake %d, in a walled zone %d; steps grown by more than %.1f m or past 35 degrees %d (%d at tile edges)"
		% [wn, carved, deepest, bad_raise, bad_road, bad_lake, bad_zone, WaterBanks.CARVE_STEP, steps_in, steps_edge])
	check(carved > 1000, "%s: texels carved (%d)" % [wn, carved])
	check(deepest <= WaterBanks.CARVE_MAX + 0.001, "%s: deepest cut %.2f m (at most %.1f)" % [wn, deepest, WaterBanks.CARVE_MAX])
	check(bad_raise == 0, "%s: %d carved texels raised" % [wn, bad_raise])
	check(bad_road == 0, "%s: %d carved texels within %d of a road texel" % [wn, bad_road, WaterBanks.GUARD])
	check(bad_lake == 0, "%s: %d carved texels in a visible lake" % [wn, bad_lake])
	check(bad_zone == 0, "%s: %d carved texels in a walled run's zone" % [wn, bad_zone])
	check(steps_in == 0, "%s: %d new steps over %.1f m inside the tiles" % [wn, steps_in, WaterBanks.CARVE_STEP])
	check(steps_edge <= ceili(EDGE_STEPS * carved), "%s: %d new steps at tile edges (at most %d)" % [wn, steps_edge, ceili(EDGE_STEPS * carved)])

func _walled_near(b: WaterBanks, p: Vector2, r: float) -> bool:
	for o in [Vector2.ZERO, Vector2(r, 0.0), Vector2(-r, 0.0), Vector2(0.0, r), Vector2(0.0, -r)]:
		if b.zone_at(p.x + o.x, p.y + o.y) != WaterBanks.Z_NONE:
			return true
	return false

func _orig_tile(w: WorldData, ij: Vector2i) -> Array:
	if not _orig.has(ij):
		var cpath := w.tile_path(ij, "_c.zf32")
		_orig[ij] = [WorldData.read_zf32(w.tile_path(ij, ".zf32")), WorldData.read_zf32(cpath) if FileAccess.file_exists(cpath) else PackedFloat32Array()]
	return _orig[ij]

func _orig_ground(w: WorldData, p: Vector2) -> float:
	var ij := Vector2i(floori(p.x / w.tile_size), floori(p.y / w.tile_size))
	if not w.tile_exists(ij):
		return NAN
	var G: PackedFloat32Array = _orig_tile(w, ij)[0]
	if G.size() != w.hi_n * w.hi_n:
		return NAN
	return WorldData._bilinear(G, w.hi_n, w.hi_n, (p.x - ij.x * w.tile_size) / w.hi_res, (p.y - ij.y * w.tile_size) / w.hi_res)

## Within r texels of a road texel (its road ceiling within PIN of the original ground).
func _near_road_texel(w: WorldData, p: Vector2, r: int) -> bool:
	var ij := Vector2i(floori(p.x / w.tile_size), floori(p.y / w.tile_size))
	if not w.tile_exists(ij):
		return false
	var o := _orig_tile(w, ij)
	var G: PackedFloat32Array = o[0]
	var R: PackedFloat32Array = o[1]
	if R.is_empty():
		return false
	var n := w.hi_n
	var i0 := roundi((p.x - ij.x * w.tile_size) / w.hi_res)
	var j0 := roundi((p.y - ij.y * w.tile_size) / w.hi_res)
	for j in range(maxi(0, j0 - r), mini(n - 1, j0 + r) + 1):
		for i in range(maxi(0, i0 - r), mini(n - 1, i0 + r) + 1):
			if R[j * n + i] < G[j * n + i] + 0.5:
				return true
	return false

## Near a visible lake (its water drawn there instead).
func _by_lake(w: WorldData, p: Vector2) -> bool:
	var wm = w.water_map()
	for o in [Vector2.ZERO, Vector2(3.0, 0.0), Vector2(-3.0, 0.0), Vector2(0.0, 3.0), Vector2(0.0, -3.0)]:
		if wm.in_water(p.x + o.x, p.y + o.y) and not wm.in_ribbon(p.x + o.x, p.y + o.y):
			return true
	return false

## The ground as drawn at a far LOD, a vertex every k texels (terrain.gd sub (n - 1) / k): each vertex's height the
## lowest of its texel's, the channel ceiling within +-k texels (water_banks.gd chan_ceiling) and the road and walled
## water's ceiling within +-k (merge_ceiling), as terrain.gdshader; then the triangles as at LOD 0.
func _drawn_far(w: WorldData, b: WaterBanks, p: Vector2, k: int) -> float:
	var ij := Vector2i(floori(p.x / w.tile_size), floori(p.y / w.tile_size))
	if not w.tile_exists(ij):
		return NAN
	var n := w.hi_n
	var sub := (n - 1) / k
	var side := sub + 1
	var key := [ij, k]
	if not _far.has(key):
		var h := w.load_tile_heights(ij)
		if h.size() != n * n:
			return NAN
		var vh := PackedFloat32Array()
		vh.resize(side * side)
		for r in side:
			for c in side:
				vh[r * side + c] = h[(r * k) * n + c * k]
		var cpath := w.tile_path(ij, "_c.zf32")
		var cd := WorldData.read_zf32(cpath) if FileAccess.file_exists(cpath) else PackedFloat32Array()
		var chd := PackedFloat32Array()
		if b != null and b.has_tile(ij):
			cd = b.merge_ceiling(ij, cd)
			chd = b.chan_ceiling(ij)
		for cc in [cd, chd]:
			if (cc as PackedFloat32Array).size() != n * n:
				continue
			var px := _min_filter(cc, n, sub)
			for x in side * side:
				vh[x] = minf(vh[x], px[x])
		_far[key] = vh
	var V: PackedFloat32Array = _far[key]
	var fx := (p.x - ij.x * w.tile_size) / (w.hi_res * k)
	var fz := (p.y - ij.y * w.tile_size) / (w.hi_res * k)
	var i := clampi(floori(fx), 0, side - 2)
	var j := clampi(floori(fz), 0, side - 2)
	var u := fx - i
	var v := fz - j
	var a := V[j * side + i]
	var bb := V[j * side + i + 1]
	var c := V[(j + 1) * side + i]
	var d := V[(j + 1) * side + i + 1]
	if u + v <= 1.0:
		return a + (bb - a) * u + (c - a) * v
	return d + (c - d) * (1.0 - u) + (bb - d) * (1.0 - v)

## Each vertex's lowest within +-k texels (terrain.gd _filter_ceiling, the shader's window; that script needs the
## autoloads, so the same here).
static func _min_filter(data: PackedFloat32Array, n: int, sub: int) -> PackedFloat32Array:
	var k := (n - 1) / sub
	var side := sub + 1
	var rows := PackedFloat32Array()
	rows.resize(n * side)
	for y in n:
		var row := y * n
		for x in side:
			var v := 1.0e9
			for i in range(row + maxi(0, x * k - k), row + mini(n, x * k + k + 1)):
				v = minf(v, data[i])
			rows[y * side + x] = v
	var result := PackedFloat32Array()
	result.resize(side * side)
	for y in side:
		var start := maxi(0, y * k - k) * side
		var end := mini(n, y * k + k + 1) * side
		for x in side:
			var v := 1.0e9
			for i in range(start + x, end + x, side):
				v = minf(v, rows[i])
			result[y * side + x] = v
	return result

## The ground as drawn at LOD 0: the heights' triangle under p (split along the b-c diagonal, as the terrain mesh).
func _drawn(w: WorldData, p: Vector2) -> float:
	var ij := Vector2i(floori(p.x / w.tile_size), floori(p.y / w.tile_size))
	if not w.tile_exists(ij):
		return NAN
	var h := w.load_tile_heights(ij)
	var n := w.hi_n
	if h.size() != n * n:
		return NAN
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
