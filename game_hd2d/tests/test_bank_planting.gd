extends SceneTree
## V-014 planting along the natural river and stream banks (bank_planting.gd; headless). For every tile a natural stretch
## reaches, the planting is made from the tile's own scenery as Scatter._read_tile reads it, then checked:
##   every bush and gorse in its tile, off the road (2.9 m past its half width) and side roads, out of the drawn water and
##   the lined banks, its trunk its crown (CROWN x its wider scale) clear of the water's edge and no more than BUSH_OUT +
##   0.3 m past that, clear of buildings, walls, hedges and fences; at most 1 % of them in a roadside crop field
##   (bank_planting.gd _crop_at, judged per slot there), at least 80 % beside water that shows (its nearest line point's
##   ground VIS_DROP below the ribbon; judged there over a slot or block, VIS_MIN of VIS_N points), the same for the
##   fence pieces;
##   every fence piece 1.2..5.4 m long, its ends and middle off the road and side roads, out of the water, FENCE_CLEAR..
##   FENCE_OUT + 0.3 m from its edge, clear of the builder's walls, hedges and fences (1.5 m), buildings (5 m) and gateways, and
##   on the ground (a wire fence's ends within 0.05 m of it, hd_wire.gd drapes the rest; a post-and-rail section never
##   above the ground under its middle);
##   a fence piece's ends shared with its neighbours (hd_wire.gd joins them with one post);
##   the same planting made twice (seeded by place, not by the order tiles load).
## Prints each world's counts and the time it took (one thread).
## Run: godot --headless --path game_hd2d --script res://tests/test_bank_planting.gd [-- --worlds=a,b]

const BankPlanting := preload("res://scripts/bank_planting.gd")
const WaterBanks := preload("res://scripts/water_banks.gd")

var failed := false
var checks := 0
var fails := 0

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
		push_error("FAIL: test_bank_planting did not finish (a script error above?)")
		quit(1))

func _run() -> void:
	var worlds := ["sogocycle-route", "climb-snake-pass", "climb-trough-of-bowland"]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--worlds="):
			worlds = Array(a.trim_prefix("--worlds=").split(",", false))
	var root := ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
	for wn in worlds:
		_world(root.path_join("worlds").path_join(wn), wn)
	print("test_bank_planting: %d checks, %s" % [checks, "FAILED (%d)" % fails if failed else "all passed"])
	quit(1 if failed else 0)

func _world(dir: String, wn: String) -> void:
	var w := WorldData.new()
	_hts.clear()
	check(w.load_world(dir), "%s loads" % wn)
	var t0 := Time.get_ticks_usec()
	var ctx := BankPlanting.context(w)
	var ctx_ms := (Time.get_ticks_usec() - t0) / 1000.0
	check(not ctx.is_empty(), "%s: natural banks to plant" % wn)
	if ctx.is_empty():
		return
	var map = w.water_map()
	var tot := {"bush": 0, "gorse": 0, "wire_fence": 0, "fence_rail": 0, "fence_post": 0}
	var fence_m := 0.0
	var n_crop := 0
	var hg := BankPlanting.crop_script()          # (null headless: no crop fields, the check is the game's alone)
	var n_hid := 0
	var n_fhid := 0
	var n_bush := 0
	var n_fence := 0
	var ms := 0.0
	var worst := 0.0
	var ntiles := 0
	var ts := w.tile_size
	for ij: Vector2i in ctx["tiles"]:
		var org := Vector2(ij.x * ts, ij.y * ts)
		var read := _read(w.tile_path(ij, ".inst"))
		var t1 := Time.get_ticks_usec()
		var got := BankPlanting.place(ctx, ij, org, read)
		var dt := (Time.get_ticks_usec() - t1) / 1000.0
		ms += dt
		worst = maxf(worst, dt)
		ntiles += 1
		if got.is_empty():
			continue
		fence_m += float(got.get("fence_m", 0.0))
		var again := BankPlanting.place(ctx, ij, org, read)
		var same := true
		for tname in tot:
			for k in 4:
				same = same and (got[tname][k] as PackedFloat32Array) == (again[tname][k] as PackedFloat32Array)
		check(same, "%s tile %s: the same planting twice" % [wn, ij])
		var ob := BankPlanting._obstacles(read, org, {}, ts)
		var h := w.load_tile_heights(ij)
		var joints := {}
		for tname in tot:
			for k in 4:
				var buf: PackedFloat32Array = got[tname][k]
				var n := buf.size() / 16
				tot[tname] += n
				for i in n:
					var o := i * 16
					var lx := buf[o + 3]
					var lz := buf[o + 11]
					var x := lx + org.x
					var z := lz + org.y
					var cell := (2 if lz >= ts * 0.5 else 0) + (1 if lx >= ts * 0.5 else 0)
					check(lx >= 0.0 and lz >= 0.0 and lx < ts and lz < ts and cell == k, "%s %s in its tile and cell (%.1f, %.1f)" % [wn, tname, x, z])
					if tname == "bush" or tname == "gorse":
						var p := Vector2(x, z)
						check(not w.on_road(x, z, 2.9), "%s %s off the road (%.1f, %.1f)" % [wn, tname, x, z])
						check(not _arm(w, p), "%s %s off side roads (%.1f, %.1f)" % [wn, tname, x, z])
						check(not map.in_water(x, z), "%s %s out of the water (%.1f, %.1f)" % [wn, tname, x, z])
						check(w.banks == null or w.banks.zone_at(x, z) < WaterBanks.Z_GRASS, "%s %s off the lined banks (%.1f, %.1f)" % [wn, tname, x, z])
						var ed: float = map.edge_distance(x, z, 8.0)
						var crown := BankPlanting.CROWN * maxf(Vector2(buf[o], buf[o + 8]).length(), Vector2(buf[o + 2], buf[o + 10]).length())
						check(ed >= crown * 0.9 - 0.05 and ed <= BankPlanting.BUSH_OUT + crown + 0.3, "%s %s %.2f m from the water's edge, crown %.2f (%.1f, %.1f)" % [wn, tname, ed, crown, x, z])
						n_bush += 1
						if BankPlanting._crop_at(w, p, hg):
							n_crop += 1
						if not _shows(ctx, ij, h, w, org, p):
							n_hid += 1
						check(not BankPlanting._blocked(ob, p, false), "%s %s clear of buildings and boundaries (%.1f, %.1f)" % [wn, tname, x, z])
						check(not _near_line(read, org, p, 0.5), "%s %s not in a wall, hedge or fence (%.1f, %.1f)" % [wn, tname, x, z])
					elif tname == "fence_post":
						continue
					else:
						var X := Vector2(buf[o], buf[o + 8])
						var L := X.length()
						var pa := Vector2(x, z) - X * 0.5
						var pb := Vector2(x, z) + X * 0.5
						check(L >= 1.2 and L <= 5.4, "%s %s piece %.2f m (%.1f, %.1f)" % [wn, tname, L, x, z])
						n_fence += 1
						if not _shows(ctx, ij, h, w, org, Vector2(x, z)):
							n_fhid += 1
						for e in [pa, pb]:
							var key := Vector2i(roundi(e.x * 10.0), roundi(e.y * 10.0))
							joints[key] = int(joints.get(key, 0)) + 1
						for t in [0.0, 0.5, 1.0]:
							var q := pa.lerp(pb, t)
							check(not w.on_road(q.x, q.y, 2.9), "%s %s off the road (%.1f, %.1f)" % [wn, tname, q.x, q.y])
							check(not _arm(w, q), "%s %s off side roads (%.1f, %.1f)" % [wn, tname, q.x, q.y])
							check(not map.in_water(q.x, q.y), "%s %s out of the water (%.1f, %.1f)" % [wn, tname, q.x, q.y])
							var ed: float = map.edge_distance(q.x, q.y, 8.0)
							check(ed >= BankPlanting.FENCE_CLEAR - 0.05 and ed <= BankPlanting.FENCE_OUT + 0.3, "%s %s %.2f m from the water's edge (%.1f, %.1f)" % [wn, tname, ed, q.x, q.y])
							check(not _near_line(read, org, q, 1.5), "%s %s 1.5 m clear of walls, hedges and fences (%.1f, %.1f)" % [wn, tname, q.x, q.y])
							check(not BankPlanting._blocked(ob, q, true), "%s %s clear of buildings and gateways (%.1f, %.1f)" % [wn, tname, q.x, q.y])
						var gm := WorldData._bilinear(h, w.hi_n, w.hi_n, lx / w.hi_res, lz / w.hi_res)
						# (a wire fence: hd_wire.gd drapes it over the ground; a post-and-rail section never stands over it)
						var ga := _g(w, pa)           # (an end past the tile's edge: the tile there; past the world's: this one's edge)
						var gb := _g(w, pb)
						if is_nan(ga):
							ga = WorldData._bilinear(h, w.hi_n, w.hi_n, (pa.x - org.x) / w.hi_res, (pa.y - org.y) / w.hi_res)
						if is_nan(gb):
							gb = WorldData._bilinear(h, w.hi_n, w.hi_n, (pb.x - org.x) / w.hi_res, (pb.y - org.y) / w.hi_res)
						if tname == "wire_fence":
							var ya := buf[o + 7] + 0.05 - buf[o + 4] * 0.5
							var yb := buf[o + 7] + 0.05 + buf[o + 4] * 0.5
							check(absf(ya - ga) <= 0.05 and absf(yb - gb) <= 0.05, "%s wire fence ends on the ground (%.2f / %.2f, %.2f / %.2f at %.1f, %.1f)" % [wn, ya, ga, yb, gb, x, z])
						else:
							check(buf[o + 7] <= gm + 0.01 and buf[o + 7] >= minf(ga, gb) - 1.0, "%s post-and-rail not above the ground (foot %.2f, ground %.2f at %.1f, %.1f)" % [wn, buf[o + 7], gm, x, z])
		# fence pieces join end to end: a run of MIN_FENCE pieces or more has two lone ends (one more where the tile's
		# edge cuts it)
		var lone := 0
		var pieces := 0
		for key in joints:
			pieces += int(joints[key])
			if int(joints[key]) == 1:
				lone += 1
		pieces /= 2
		check(lone * BankPlanting.MIN_FENCE <= pieces * 2 + 2 * BankPlanting.MIN_FENCE * 4, "%s tile %s: fence pieces joined (%d lone ends, %d pieces)" % [wn, ij, lone, pieces])
	check(n_crop * 100 <= n_bush, "%s: %d of %d bushes in a roadside crop field" % [wn, n_crop, n_bush])
	check(n_hid * 5 <= n_bush + 5, "%s: %d of %d bushes beside water that does not show" % [wn, n_hid, n_bush])
	check(n_fhid * 5 <= n_fence + 5, "%s: %d of %d fence pieces beside water that does not show" % [wn, n_fhid, n_fence])
	print("%s: bushes in a crop field %d, beside hidden water %d of %d; fence pieces beside hidden water %d of %d" % [wn, n_crop,
		n_hid, n_bush, n_fhid, n_fence])
	print("%s: natural river %.2f km, stream %.2f km; context %.0f ms; %d tiles, place %.0f ms (worst tile %.0f ms, one thread)" % [
		wn, float(ctx["km"]["river"]), float(ctx["km"]["stream"]), ctx_ms, ntiles, ms, worst])
	print("%s: bush %d, gorse %d, wire fence %d pieces, post-and-rail %d pieces (%d posts), %.0f m of fence" % [
		wn, tot["bush"], tot["gorse"], tot["wire_fence"], tot["fence_rail"], tot["fence_post"], fence_m])

## Does the water show at the nearest point of the tile's natural lines to p (its ground VIS_DROP below the ribbon)?
func _shows(ctx: Dictionary, ij: Vector2i, h: PackedFloat32Array, w: WorldData, org: Vector2, p: Vector2) -> bool:
	var bd := INF
	var q := p
	var lv := NAN
	for pi: int in ctx["tiles"][ij]:
		var pc: Dictionary = ctx["pieces"][pi]
		var P: PackedVector2Array = pc["P"]
		var Lv: PackedFloat32Array = pc["L"]
		for k in P.size() - 1:
			var c := Geometry2D.get_closest_point_to_segment(p, P[k], P[k + 1])
			var d := c.distance_to(p)
			if d < bd:
				bd = d
				q = c
				var t := c.distance_to(P[k]) / maxf(P[k].distance_to(P[k + 1]), 1e-6)
				lv = lerpf(Lv[k], Lv[k + 1], t)
	if is_nan(lv):
		return true
	var g := WorldData._bilinear(h, w.hi_n, w.hi_n, (q.x - org.x) / w.hi_res, (q.y - org.y) / w.hi_res)
	return lv - g >= BankPlanting.VIS_DROP

var _hts := {}
## The drawn ground at p (its tile's heights, the bank edits applied).
func _g(w: WorldData, p: Vector2) -> float:
	var ij := Vector2i(floori(p.x / w.tile_size), floori(p.y / w.tile_size))
	if not _hts.has(ij):
		_hts[ij] = w.load_tile_heights(ij) if w.tile_exists(ij) else PackedFloat32Array()
	var h: PackedFloat32Array = _hts[ij]
	if h.size() != w.hi_n * w.hi_n:
		return NAN
	return WorldData._bilinear(h, w.hi_n, w.hi_n, (p.x - ij.x * w.tile_size) / w.hi_res, (p.y - ij.y * w.tile_size) / w.hi_res)

func _arm(w: WorldData, p: Vector2) -> bool:
	for a in w._arm_polys:
		if (a["rect"] as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, a["poly"]):
			return true
	return false

## Within r of a builder wall, hedge or fence line (past its half thickness)?
func _near_line(read: Array, org: Vector2, p: Vector2, r: float) -> bool:
	for t in read:
		if not (t[0] in BankPlanting.LINES) or int(t[3]) != 16:
			continue
		var data: PackedFloat32Array = t[2]
		for i in data.size() / 16:
			var o := i * 16
			var c := Vector2(data[o + 3] + org.x, data[o + 11] + org.y)
			var X := Vector2(data[o], data[o + 8])
			if c.distance_to(p) > X.length() * 0.5 + r + 2.0:
				continue
			var th := Vector2(data[o + 2], data[o + 10]).length() * 0.5
			if p.distance_to(Geometry2D.get_closest_point_to_segment(p, c - X * 0.5, c + X * 0.5)) < th + r:
				return true
	return false

## A tile's .inst as Scatter._read_tile reads it: [[name, per-cell counts (4), whole buffer, stride], ...].
func _read(path: String) -> Array:
	var read: Array = []
	if not FileAccess.file_exists(path):
		return read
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
	return read
