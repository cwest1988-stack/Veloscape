extends SceneTree
## V-014 river and stream banks (headless) on sogocycle-route, climb-trough-of-bowland and climb-snake-pass (the stream
## network). Chris's rule (20 Dec 2026): rivers and streams keep natural banks, and get stone walls with coping only where
## they go under a road. Per world (_crossings): every walled river or stream piece lies within NEAR_ROAD + its width of
## the road, a side road or a lined canal (a junction's culvert); every place a river's or stream's line goes under the
## road, outside lakes and floating or steep parts, has walls on both banks on both sides of the road, or (a narrow
## stream with no bridge) culverts on both sides; no walled piece runs on more than CROSS_EXT (and FACE_EXT x its half
## width) past where its line is on the road (a river along the verge is natural); every river or stream culvert's
## headwall stands by the road, a side road or a canal (none out in a field at an end the builder cut by the road: those
## stay natural). In the walled pieces, every STEP m: the drawn ground
## (the LOD 0 triangles of the baked heights) below the water (W - 0.05) and below the coping / strip tops (road texels
## and their neighbours left out: the verge is never pulled down); no wall piece in a visible lake; every coping within
## the D13 range of its water (river 0.60-1.50 m, stream 0.40-1.00 m) before the road-side rule and slope limit. Natural,
## floating and steep parts: their own ribbon, nothing lined or edited along them. The canal as test_canal_banks.gd has it
## (3.86 km, lifted to 24.51). Junctions (5.4.4): every lesser water that meets a greater one (its line comes onto the
## greater's strip) ends in a culvert (or, both 4 m wide or more, an open junction) and none of its section stands within
## the greater's strip + 1 m; no wall face, coping or strip of any run stands in another run's water or coping band.
## Run: godot --headless --path game_hd2d --script res://tests/test_river_banks.gd [-- --worlds=climb-horseshoe-pass,...]

const WaterBanks := preload("res://scripts/water_banks.gd")
const STEP := 3.0             # (the walled pieces are short: a road's width and CROSS_EXT either side)
const NEAR_ROAD := 15.0

var failed := false
var checks := 0
var _fails := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		_fails += 1
		if _fails <= 60:
			push_error("FAIL: " + message)
		failed = true

func _initialize() -> void:
	call_deferred("_run")
	create_timer(900.0).timeout.connect(func():
		push_error("FAIL: test_river_banks did not finish (a script error above?)")
		quit(1))

func _run() -> void:
	var root := ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
	var names: Array = ["sogocycle-route", "climb-trough-of-bowland", "climb-snake-pass"]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--worlds="):          # (-- --worlds=a,b: others)
			names = Array(a.trim_prefix("--worlds=").split(",", false))
	for name in names:
		_world(root.path_join("worlds").path_join(name), name)
	print("test_river_banks: %d checks, %s" % [checks, ("FAILED (%d)" % _fails) if failed else "all passed"])
	quit(1 if failed else 0)

func _world(dir: String, name: String) -> void:
	var t0 := Time.get_ticks_msec()
	var w := WorldData.new()
	check(w.load_world(dir), "%s loads" % name)
	print("%s: load_world %d ms" % [name, Time.get_ticks_msec() - t0])
	var b: WaterBanks = w.banks
	if b == null or b.runs.is_empty():
		# (no walled piece at all (the banks then only the natural channels' carve, test_stream_carve.gd): then no river or stream may go under the road; climb-snake-pass's streams are all
		# cut by the builder short of it)
		var n_under := _under_road(w, name)
		check(n_under == 0, "%s: no banks planned, yet %d river or stream crossings under the road" % [name, n_under])
		print("%s: no walled pieces (%d crossings under the road)" % [name, n_under])
		return
	_segs.clear()             # (run indices are per world)
	print(b.log_line())
	_steps(w, b, name)
	var kk: Dictionary = b.stats["kind_km"]
	if name == "sogocycle-route":
		check(absf(float(kk["canal"]) - 3.86) < 0.01, "sogocycle: canal %.3f km (3.86)" % float(kk["canal"]))
		check(b.stats["lifted"] == [24.51], "sogocycle: the pound at 24.51 (%s)" % [b.stats["lifted"]])
	check(float(kk["river"]) + float(kk["stream"]) > 0.01, "%s: river and stream crossings walled (%.2f km)" % [name, float(kk["river"]) + float(kk["stream"])])
	_crossings(w, b, name)
	_junctions(w, b, name)
	_bands(b, name)
	# --- copings: D13 range before the road-side rule and slope limit, which only raise them
	var raised := 0
	var vs := 0
	for r in b.runs:
		if r["kind"] == "canal":
			continue
		var kd: Dictionary = WaterBanks.KINDS[r["kind"]]
		var W: PackedFloat32Array = r["W"]
		for side in 2:
			var C: PackedFloat32Array = r["C"][side]
			var C0: PackedFloat32Array = r["C0"][side]
			for k in W.size():
				vs += 1
				var rise := C0[k] - W[k]
				check(rise >= float(kd["lo"]) - 0.001 and rise <= float(kd["hi"]) + 0.001,
					"%s %s coping %.3f above the water (%.2f-%.2f)" % [name, r["kind"], rise, float(kd["lo"]), float(kd["hi"])])
				check(C[k] >= C0[k] - 0.0001, "%s: the road-side rule / slope limit lowered a coping" % name)
				# (the slope limit is on the road-side rule's raise, not the coping: a steep stream's walls stay low)
				check(C[k] - W[k] <= float(kd["hi"]) + WaterBanks.ROAD_RAISE + 0.001, "%s %s coping %.2f above the water at (%.1f, %.1f) (at most %.2f)"
					% [name, r["kind"], C[k] - W[k], (r["P"][k] as Vector2).x, (r["P"][k] as Vector2).y, float(kd["hi"]) + WaterBanks.ROAD_RAISE])
				if C[k] > C0[k] + 0.001:
					raised += 1
	print("%s: river / stream vertex-sides %d, %d raised by the road-side rule or slope limit" % [name, vs, raised])
	# --- no wall piece in a visible lake
	var lake_bad := 0
	for r in b.runs:
		for side in 2:
			var sg := 1.0 if side == 0 else -1.0
			for pc in r["keep"][side]:
				var s := float(pc[0]) + 0.1
				while s < float(pc[1]) - 0.1:
					var f := WaterBanks.frame_at(r, s)
					var p: Vector2 = f[1] + (f[2] as Vector2) * sg * float(r["rw"])
					if b._vis_lake(p.x, p.y):
						lake_bad += 1
					s += 2.0
	check(lake_bad == 0, "%s: %d wall points in visible lakes" % [name, lake_bad])
	# --- natural, floating and steep parts: a ribbon of their own, no run, nothing edited (zones) away from their ends
	var fl_n := 0
	var fl_bad := 0
	for e in w.water_data["rivers"]:
		if not str(e.get("why", "")) in ["floating", "steep", "natural"]:
			continue
		check(not e.has("run") and bool(e.get("skip", false)), "%s: a %s part is not lined" % [name, e["why"]])
		var pts: Array = e["pts"]
		var acc := 0.0
		var total := WaterBanks._plen(pts)
		# (its end at a walled run's line, a junction: the first metres lie in that run's water and strip)
		var mouth := [1.0, 1.0]
		for r in b.runs:
			for ei in 2:
				var ep := Vector2(pts[0][0], pts[0][1]) if ei == 0 else Vector2(pts[-1][0], pts[-1][1])
				var P: PackedVector2Array = r["P"]
				for k in P.size() - 1:
					if Geometry2D.get_closest_point_to_segment(ep, P[k], P[k + 1]).distance_to(ep) < 1.0:
						mouth[ei] = maxf(mouth[ei], float(r["rw"]) + float(r["sout"]) + 2.0)
		for k in range(1, pts.size()):
			var a := Vector2(pts[k - 1][0], pts[k - 1][1])
			var c := Vector2(pts[k][0], pts[k][1])
			var ln := a.distance_to(c)
			var t := 0.0
			while t < ln:
				var at := acc + t
				if at > float(mouth[0]) and at < total - float(mouth[1]):
					var p := a.lerp(c, t / ln)
					fl_n += 1
					if b.zone_at(p.x, p.y) != WaterBanks.Z_NONE:
						fl_bad += 1
						if fl_bad <= 5:
							print("%s: %s point at (%.1f, %.1f) in zone %d" % [name, e["why"], p.x, p.y, b.zone_at(p.x, p.y)])
				t += 2.0
			acc += ln
	check(fl_bad == 0, "%s: %d of %d natural / floating points in a lined bank's zone" % [name, fl_bad, fl_n])
	print("%s: natural, floating and steep parts: %d points checked, %d in a lined bank's zone" % [name, fl_n, fl_bad])
	# --- cross-sections every STEP m of each river and stream
	var worst_w := -INF
	var worst_s := -INF
	var nw := 0
	var ns := 0
	var skipped := 0
	var by_lake := 0
	for r in b.runs:
		if r["kind"] == "canal":
			continue
		var cum: PackedFloat32Array = r["cum"]
		var rw: float = r["rw"]
		var s := minf(3.0, cum[-1] * 0.5)      # (3 m in from the ends: the triangles there reach texels eased past a cut)
		while s < cum[-1] - 3.0 or s == cum[-1] * 0.5:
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
					var dd := du
					du += 0.25
					if w.on_road(p.x, p.y, 1.0) or _near_road_texel(w, p):
						skipped += 1
						continue
					if _by_lake(w, b, p):
						by_lake += 1      # (a visible lake's texels are never edited: a stream leaving a reservoir)
						continue
					var g := _drawn(w, p)
					if is_nan(g):
						skipped += 1      # (off the 2 m tiles)
						continue
					if dd < -0.05:
						worst_w = maxf(worst_w, g - wl)
						nw += 1
						check(g <= wl - 0.05, "%s %s water at s %.0f side %d du %.2f: ground %.3f over W - 0.05 (%.3f) at (%.1f, %.1f)"
							% [name, r["kind"], s, side, dd, g, wl - 0.05, p.x, p.y])
					elif dd > float(r["cope"]) + 0.05:
						worst_s = maxf(worst_s, g - (cc - 0.03))
						ns += 1
						check(g <= cc - 0.03, "%s %s strip at s %.0f side %d du %.2f: ground %.3f over its top %.3f at (%.1f, %.1f)"
							% [name, r["kind"], s, side, dd, g, cc - 0.03, p.x, p.y])
			s += STEP
	print("%s cross-sections: water points %d (highest ground W %+.3f), strip points %d (highest ground top %+.3f), %d near a road, %d by a visible lake skipped"
		% [name, nw, worst_w, ns, worst_s, skipped, by_lake])
	check(nw > 20 and ns > 20, "%s: cross-sections sampled" % name)
	_orig.clear()

## 5.7 New steps in the ground (the stamp counts them: water_banks.gd STEP_NEW, over 3 m and the original's + 1.5 m,
## the water and coping left out, the first 40 per tile listed): none over NEAR_STEP within 30 m of the road. (Left: a few
## of 3-5 m by culverts where a stream's level drops steeply under the road.)
const NEAR_STEP := 5.0
func _steps(w: WorldData, b: WaterBanks, name: String) -> void:
	var near := 0
	var near3 := 0
	var worst := 0.0
	for p: Vector2 in b.stats["step_pts"]:
		var d := INF
		for i in w.route_n:
			var o: int = i * 8
			d = minf(d, p.distance_to(Vector2(w.route[o], w.route[o + 2])) - w.route[o + 4])
		if d >= 30.0:
			continue
		near3 += 1
		# its largest new step (the drawn heights; the original's added back)
		var ij := Vector2i(floori(p.x / w.tile_size), floori(p.y / w.tile_size))
		var H := w.load_tile_heights(ij)
		var G := WorldData.read_zf32(w.tile_path(ij, ".zf32"))
		var n := w.hi_n
		var i := roundi((p.x - ij.x * w.tile_size) / w.hi_res)
		var j := roundi((p.y - ij.y * w.tile_size) / w.hi_res)
		var st := 0.0
		for o: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var i2: int = i + o.x
			var j2: int = j + o.y
			if i2 < 0 or j2 < 0 or i2 >= n or j2 >= n:
				continue
			var dn := absf(H[j * n + i] - H[j2 * n + i2])
			if dn > absf(G[j * n + i] - G[j2 * n + i2]) + 1.5:
				st = maxf(st, dn)
		worst = maxf(worst, st)
		if st > NEAR_STEP:
			near += 1
			print("%s: new step %.1f m at (%.0f, %.0f), %.0f m from the road" % [name, st, p.x, p.y, d])
	check(near == 0, "%s: %d new steps over %.0f m within 30 m of the road" % [name, near, NEAR_STEP])
	print("%s: new steps over %.0f m: %d (%d of those listed within 30 m of the road, the largest there %.1f m)" % [
		name, WaterBanks.STEP_NEW, int(b.stats["steps"]), near3, worst])

## Walls only at road crossings (see the top).
func _crossings(w: WorldData, b: WaterBanks, name: String) -> void:
	# every walled river or stream piece near a road, side road or lined canal
	var far := 0
	var canals: Array = []
	for r in b.runs:
		if r["kind"] == "canal":
			canals.append(r)
	for r in b.runs:
		if r["kind"] == "canal":
			continue
		var lim := NEAR_ROAD + float(r["width"])
		for p: Vector2 in r["P"]:
			var near := false
			var i := _nearest_route(w, p, lim + 12.0)
			if i >= 0 and p.distance_to(Vector2(w.route[i * 8], w.route[i * 8 + 2])) - float(w.route[i * 8 + 4]) <= lim:
				near = true
			for a in w._arm_polys:
				if not near and (a["rect"] as Rect2).grow(lim).has_point(p):
					near = true
			for c in canals:
				for q: Vector2 in c["P"]:
					if not near and p.distance_to(q) <= float(c["rw"]) + float(c["sout"]) + lim + 4.0:
						near = true
			if not near:
				far += 1
				if far <= 10:
					print("%s: a %s wall at (%.1f, %.1f) away from the roads" % [name, r["kind"], p.x, p.y])
	check(far == 0, "%s: %d river / stream wall vertices more than %.0f m + the width from a road, side road or canal" % [name, far, NEAR_ROAD])
	# every place a line goes under the road: walls both sides of it, or culverts
	var raw: Array = (JSON.parse_string(FileAccess.get_file_as_string(w.dir.path_join("water.json"))) as Dictionary)["rivers"]
	var data: Array = w.water_data["rivers"]
	var n_cross := 0
	var n_walled := 0
	var n_culv := 0
	var n_skip := 0
	for src in raw.size():
		var rv: Dictionary = raw[src]
		if not str(rv.get("kind", "")) in ["river", "stream"]:
			continue
		var pts: Array = rv["pts"]
		var hits: Array = []          # [[first, last point on the road, the points], ...]
		for k in range(1, pts.size()):
			var a := Vector2(pts[k - 1][0], pts[k - 1][1])
			var c := Vector2(pts[k][0], pts[k][1])
			var ln := a.distance_to(c)
			var t := 0.0
			while t < ln:
				var q := a.lerp(c, t / ln)
				if w.on_road(q.x, q.y, 0.0):
					if hits.is_empty() or (hits[-1][1] as Vector2).distance_to(q) > 3.0:
						hits.append([q, q, [q]])
					else:
						hits[-1][1] = q
						hits[-1][2].append(q)
				t += 1.0
		# (hits with a face on the road all the way between them, as water_banks.gd _split_crossings sees them: one
		# stretch, judged astray as one)
		var group := {}
		var gi := 0
		var rwf := float(rv.get("width", 2.5)) * 0.5 + WaterBanks.PAD
		for hk in hits.size():
			if hk > 0:
				var a: Vector2 = hits[hk - 1][1]
				var c: Vector2 = hits[hk][0]
				var i := w.nearest_sample(a.x, a.y)
				var joined := i >= 0
				for f in 20:
					var q := a.lerp(c, float(f) / 19.0)
					joined = joined and WaterBanks._route_side(w, _on_line(pts, q), i, rwf + 0.3) == 0.0
				if not joined:
					gi = hk
			group[hk] = gi
		for hk in hits.size():
			var h: Array = hits[hk]
			var m: Vector2 = h[2][(h[2] as Array).size() / 2]          # (its middle point on the line)
			if (h[0] as Vector2).distance_to(h[1]) > WaterBanks.CROSS_MAX:
				continue
			var g0: Vector2 = hits[group[hk]][0]
			var g1: Vector2 = h[1]
			for hl in range(hk + 1, hits.size()):
				if group[hl] == group[hk]:
					g1 = hits[hl][1]
			if _same_side(w, pts, g0, g1):
				print("%s: %s %d on the road from (%.1f, %.1f) to (%.1f, %.1f) leaves it on the side it came on: astray, natural" % [
					name, rv["kind"], src, h[0].x, h[0].y, h[1].x, h[1].y])
				continue
			n_cross += 1
			# its part as drawn: in a lake, floating or steep is left as it was
			var why := ""
			var bd := INF
			for e in data:
				if int(e.get("src", -1)) != src:
					continue
				for q in e["pts"]:
					var d := m.distance_to(Vector2(q[0], q[1]))
					if d < bd:
						bd = d
						why = str(e.get("why", ""))
			# (a crossing by a visible lake: its walls end at the lake, which draws that water)
			for e in data:
				if int(e.get("src", -1)) == src and str(e.get("why", "")) == "lake":
					for q in e["pts"]:
						if m.distance_to(Vector2(q[0], q[1])) < WaterBanks.CROSS_EXT + 6.0:
							why = "by a lake"
			if why in ["lake", "floating", "steep", "by a lake"]:
				n_skip += 1
				if n_skip <= 4:
					print("%s: %s %d under the road at (%.1f, %.1f): %s, left as it was" % [name, rv["kind"], src, m.x, m.y, why])
				continue
			var found := false
			for r in b.runs:
				if r["kind"] == "canal":
					continue
				var P: PackedVector2Array = r["P"]
				var cum: PackedFloat32Array = r["cum"]
				for k in P.size() - 1:
					var cp := Geometry2D.get_closest_point_to_segment(m, P[k], P[k + 1])
					if cp.distance_to(m) > 1.0:
						continue
					var s := cum[k] + cp.distance_to(P[k])
					var both := true
					for side in 2:
						var before := false
						var after := false
						for pc in r["keep"][side]:
							before = before or float(pc[0]) < s - 1.0
							after = after or float(pc[1]) > s + 1.0
						both = both and before and after
					check(both, "%s: %s %d under the road at (%.1f, %.1f): walls %s" % [name, rv["kind"], src, m.x, m.y, str(r["keep"])])
					found = true
					n_walled += 1
					break
				if found:
					break
			if not found:
				# a narrow stream culverted: a culvert end each side, by the road
				var ends := 0
				for r in b.runs:
					for e in 2:
						var ep: Vector2 = r["P"][0] if e == 0 else r["P"][-1]
						if int(r["ends"][e]) == WaterBanks.END_CULVERT and ep.distance_to(m) < 20.0:
							ends += 1
				check(ends >= 2, "%s: %s %d goes under the road at (%.1f, %.1f) with no walls or culverts (%d culvert ends near)" % [name, rv["kind"], src, m.x, m.y, ends])
				n_culv += 1
	# each walled piece no longer than its stretch on the road and CROSS_EXT + FACE_EXT x its half width either side (a
	# small allowance: pieces shorter than MIN_CROSS between fold in); every culvert by the road, a side road or a canal
	var longest := 0.0
	var culverts := 0
	for r in b.runs:
		if r["kind"] == "canal":
			continue
		var P: PackedVector2Array = r["P"]
		var cum: PackedFloat32Array = r["cum"]
		var total: float = cum[-1]
		var u0 := INF
		var u1 := -INF
		var s := 0.0
		while s <= total:
			var f: Array = b.frame_at(r, s)
			var c: Vector2 = f[1]
			if w.on_road(c.x, c.y, 0.0) or w.on_arms(w._arm_polys, c.x, c.y):
				u0 = minf(u0, s)
				u1 = maxf(u1, s)
			s += 1.0
		var by_canal := false
		for cr in canals:
			for q: Vector2 in cr["P"]:
				for ep: Vector2 in [P[0], P[P.size() - 1]]:
					if ep.distance_to(q) <= float(cr["rw"]) + float(cr["sout"]) + float(r["rw"]) + 8.0:
						by_canal = true
		if u0 <= u1 and u1 - u0 > 20.0:
			print("%s: a %s run at (%.1f, %.1f), %.1f m long, has %.1f m on the road" % [name, r["kind"], P[0].x, P[0].y, total, u1 - u0])
		if u0 <= u1 and not by_canal:
			var allow := 2.0 * (WaterBanks.CROSS_EXT + WaterBanks.FACE_EXT * float(r["rw"])) + 2.0 * WaterBanks.MIN_CROSS + 2.0
			longest = maxf(longest, total - (u1 - u0) - allow)
			check(total <= (u1 - u0) + allow, "%s: %s run at (%.1f, %.1f) %.1f m long with %.1f m on the road (at most %.1f)" % [name,
				r["kind"], P[0].x, P[0].y, total, u1 - u0, (u1 - u0) + allow])
		for e in 2:
			if int(r["ends"][e]) != WaterBanks.END_CULVERT:
				continue
			culverts += 1
			var ep: Vector2 = P[0] if e == 0 else P[P.size() - 1]
			var ok := w.on_road(ep.x, ep.y, 3.0) or w.on_arms(w._arm_polys, ep.x, ep.y) or by_canal
			if not ok:
				for a in w._arm_polys:
					if (a["rect"] as Rect2).grow(3.0).has_point(ep):
						for d in [Vector2(3, 0), Vector2(-3, 0), Vector2(0, 3), Vector2(0, -3)]:
							ok = ok or w.on_arms([a], ep.x + d.x, ep.y + d.y)
			if not ok:
				var jr := 0
				for o in b.runs:
					if o != r and o["kind"] != "canal":
						for q: Vector2 in o["P"]:
							if q.distance_to(ep) <= float(o["rw"]) + float(o["sout"]) + float(r["rw"]) + 2.0:
								jr += 1
				ok = jr > 0           # (a lesser water culverted behind a greater walled one's strip)
			check(ok, "%s: a %s culvert at (%.1f, %.1f) away from the road, side roads and canals" % [name, r["kind"], ep.x, ep.y])
	print("%s crossings: %d under the road (%d walled), %d culverted, %d in lakes / floating / steep; %d culvert ends; longest walled piece past its allowance by %.1f m; %s" % [
		name, n_cross, n_walled, n_culv, n_skip, culverts, longest, str(b.stats["cross"])])

## Rivers' and streams' crossings under the road (their line on it, 3 m apart; no longer than CROSS_MAX).
func _under_road(w: WorldData, name: String) -> int:
	var raw: Array = (JSON.parse_string(FileAccess.get_file_as_string(w.dir.path_join("water.json"))) as Dictionary)["rivers"]
	var n := 0
	for rv in raw:
		if not str(rv.get("kind", "")) in ["river", "stream"]:
			continue
		var pts: Array = rv["pts"]
		var last := Vector2(INF, INF)
		var first := Vector2(INF, INF)
		for k in range(1, pts.size()):
			var a := Vector2(pts[k - 1][0], pts[k - 1][1])
			var c := Vector2(pts[k][0], pts[k][1])
			var ln := a.distance_to(c)
			var t := 0.0
			while t < ln:
				var q := a.lerp(c, t / ln)
				if w.on_road(q.x, q.y, 0.0):
					if last.distance_to(q) > 3.0:
						if first.x < INF and first.distance_to(last) <= WaterBanks.CROSS_MAX:
							n += 1
							print("%s: %s under the road at (%.1f, %.1f)" % [name, rv["kind"], first.x, first.y])
						first = q
					last = q
				t += 1.0
		if first.x < INF and first.distance_to(last) <= WaterBanks.CROSS_MAX:
			n += 1
			print("%s: %s under the road at (%.1f, %.1f)" % [name, rv["kind"], first.x, first.y])
	return n

## Does the line `pts`, on the road from a to b, leave it on the side it came on (20 m along it before a and after b)?
func _same_side(w: WorldData, pts: Array, a: Vector2, b: Vector2) -> bool:
	var cum := PackedFloat32Array([0.0])
	for k in range(1, pts.size()):
		cum.append(cum[k - 1] + Vector2(pts[k][0], pts[k][1]).distance_to(Vector2(pts[k - 1][0], pts[k - 1][1])))
	var sa := _s_of(pts, cum, a)
	var sb := _s_of(pts, cum, b)
	var sides := []
	for e in 2:
		var sd := 0.0
		var o := 20.0
		var i := w.nearest_sample(a.x, a.y) if e == 0 else w.nearest_sample(b.x, b.y)
		if i < 0:
			return false
		while sd == 0.0:
			var sv := sa - o if e == 0 else sb + o
			if sv < 0.0 or sv > cum[-1] or o > 20.0 + WaterBanks.ASTRAY_MAX:
				return false
			sd = WaterBanks._route_side(w, WaterBanks._pt_on(pts, cum, sv), i)
			o += 4.0
		sides.append(sd)
	return sides[0] == sides[1]

## The point of the line `pts` nearest p.
func _on_line(pts: Array, p: Vector2) -> Vector2:
	var best := p
	var bd := INF
	for k in range(1, pts.size()):
		var q := Geometry2D.get_closest_point_to_segment(p, Vector2(pts[k - 1][0], pts[k - 1][1]), Vector2(pts[k][0], pts[k][1]))
		if q.distance_to(p) < bd:
			bd = q.distance_to(p)
			best = q
	return best

func _s_of(pts: Array, cum: PackedFloat32Array, p: Vector2) -> float:
	var best := 0.0
	var bd := INF
	for k in range(1, pts.size()):
		var a := Vector2(pts[k - 1][0], pts[k - 1][1])
		var c := Vector2(pts[k][0], pts[k][1])
		var q := Geometry2D.get_closest_point_to_segment(p, a, c)
		if q.distance_to(p) < bd:
			bd = q.distance_to(p)
			best = cum[k - 1] + q.distance_to(a)
	return best

## The route sample nearest p within reach, or -1.
func _nearest_route(w: WorldData, p: Vector2, reach: float) -> int:
	var best := -1
	var bd := reach * reach
	var rc: float = WorldData.ROAD_CELL
	var m := ceili(reach / rc)
	for dz in range(-m, m + 1):
		for dx in range(-m, m + 1):
			var cell = w._road_grid.get(Vector2i(floori(p.x / rc) + dx, floori(p.y / rc) + dz))
			if cell == null:
				continue
			for i in (cell as Array):
				var d := p.distance_squared_to(Vector2(w.route[int(i) * 8], w.route[int(i) * 8 + 2]))
				if d < bd:
					bd = d
					best = int(i)
	return best

## 5.4.4 Every lesser water meeting a greater one is culverted (or open) and stands clear of the greater's strip.
func _junctions(w: WorldData, b: WaterBanks, name: String) -> void:
	var by_kind := {}
	for r in b.runs:
		for e in r["ends"]:
			var key := "%s %s" % [r["kind"], WaterBanks.END_NAMES[e]]
			by_kind[key] = int(by_kind.get(key, 0)) + 1
	print("%s ends by kind: %s" % [name, by_kind])
	var boxes: Array = []
	for r in b.runs:
		var box := Rect2(r["P"][0], Vector2.ZERO)
		for q in r["P"]:
			box = box.expand(q)
		boxes.append(box.grow(float(r["rw"]) + float(r["sout"]) + 25.0))
	var meets := 0
	var pairs := {}
	var culverted := 0
	var opened := 0
	var too_near := 0
	var no_end := 0
	var rivers: Array = w.water_data["rivers"]
	for ai in b.runs.size():
		var A: Dictionary = b.runs[ai]
		var seen := {}
		for bi in b.runs.size():
			var B: Dictionary = b.runs[bi]
			if float(B["prio"]) >= float(A["prio"]) or not (boxes[ai] as Rect2).intersects(boxes[bi]) or seen.has(str(B["own"])):
				continue
			var open: bool = float(A["width"]) >= WaterBanks.OPEN_W and float(B["width"]) >= WaterBanks.OPEN_W
			# does B's water.json line come onto A's strip (not end to end at A's end: those join)?
			var meet := false
			for i in B["own"]:
				for q in rivers[i]["pts"]:
					# (open: not past A's ends, as water_banks.gd _cut_at: end to end they join; trough-of-bowland's two
					# river lines 6.5 m apart)
					var d := _dist(ai, A, Vector2(q[0], q[1]), not open, not open)
					if d < float(A["rw"]) + float(A["sout"]):
						meet = true
						break
				if meet:
					break
			if not meet:
				continue
			seen[str(B["own"])] = true
			meets += 1
			var pk := "%s into %s" % [B["kind"], A["kind"]]
			pairs[pk] = int(pairs.get(pk, 0)) + 1
			# all of B's runs (one water.json line may be split in several): clear of A, a culvert or open end by A
			var lim: float = float(A["rw"]) if open else float(A["rw"]) + float(A["sout"]) + WaterBanks.CULVERT_GAP
			var ended := false
			for ci in b.runs.size():
				var Cr: Dictionary = b.runs[ci]
				if str(Cr["own"]) != str(B["own"]):
					continue
				var cum: PackedFloat32Array = Cr["cum"]
				var s := 0.0
				while s <= cum[-1]:
					var f := WaterBanks.frame_at(Cr, s)
					var offs: Array = [0.0, float(Cr["rw"]), -float(Cr["rw"])] if open else [0.0, float(Cr["rw"]), -float(Cr["rw"]), float(Cr["rw"]) + float(Cr["sout"]), -float(Cr["rw"]) - float(Cr["sout"])]
					var dmax := -INF
					for o in offs:
						var q: Vector2 = f[1] + (f[2] as Vector2) * o
						var d := _dist(ai, A, q, not open)
						dmax = maxf(dmax, d)
						if not open and d < lim - 0.1:
							too_near += 1
							check(false, "%s: %s run %d stands %.2f m from %s run %d's line (culvert limit %.2f) at (%.1f, %.1f)" % [name, Cr["kind"], ci, d, A["kind"], ai, lim, q.x, q.y])
					# open: the lesser's section is never wholly inside the greater's water (it ends there)
					if open and dmax < float(A["rw"]) - 0.25:
						too_near += 1
						check(false, "%s: %s run %d's section wholly in %s run %d's water at (%.1f, %.1f)" % [name, Cr["kind"], ci, A["kind"], ai, (f[1] as Vector2).x, (f[1] as Vector2).y])
					s += 1.0
				for e in 2:
					var et: int = Cr["ends"][e]
					var ep: Vector2 = Cr["P"][0] if e == 0 else Cr["P"][-1]
					if (et == WaterBanks.END_CULVERT or et == WaterBanks.END_MEET) and _dist(ai, A, ep, not open) < lim + float(Cr["rw"]) + float(Cr["sout"]) + 1.5:
						ended = true
						if et == WaterBanks.END_CULVERT:
							culverted += 1
						else:
							opened += 1
			if not ended:
				# (culverted away whole: no run left of it near A is fine too)
				var any := false
				for ci in b.runs.size():
					var Cr: Dictionary = b.runs[ci]
					if str(Cr["own"]) == str(B["own"]):
						for q in Cr["P"]:
							if _dist(ai, A, q, not open) < lim + 15.0:
								any = true
				if any:
					no_end += 1
					check(false, "%s: %s run (entries %s) meets %s run %d with no culvert or open end there" % [name, B["kind"], str(B["own"]), A["kind"], ai])
	print("%s junctions: %d lesser waters meet a greater one (%s): %d culvert ends, %d open ends by it, %d section points too near, %d with no junction end" % [
		name, meets, pairs, culverted, opened, too_near, no_end])
	if name == "sogocycle-route":
		check(int(pairs.get("stream into canal", 0)) >= 2, "sogocycle: streams meeting the canal found (%s)" % pairs)

## Distance from p to run ri's line r (INF past ~40 m); with `clip`, its trench carried on past a clipped end (sout +
## REACH).
var _segs := {}               # run -> {cell: [segment, ...]} (segment boxes grown 40 m, a clipped end's 60 m)
func _dist(ri: int, r: Dictionary, p: Vector2, clip: bool, past := true) -> float:
	var P: PackedVector2Array = r["P"]
	var n := P.size()
	if not _segs.has(ri):
		var g := {}
		for k in n - 1:
			var box := Rect2(P[k], Vector2.ZERO).expand(P[k + 1]).grow(60.0 if k == 0 or k == n - 2 else 40.0)
			for cz in range(floori(box.position.y / 32.0), floori(box.end.y / 32.0) + 1):
				for cx in range(floori(box.position.x / 32.0), floori(box.end.x / 32.0) + 1):
					var c := Vector2i(cx, cz)
					if not g.has(c):
						g[c] = []
					g[c].append(k)
		_segs[ri] = g
	var lst = (_segs[ri] as Dictionary).get(Vector2i(floori(p.x / 32.0), floori(p.y / 32.0)))
	if lst == null:
		return INF
	var best := INF
	for k: int in lst:
		var a := P[k]
		var ab := P[k + 1] - a
		var l2 := maxf(ab.length_squared(), 1e-9)
		var ext := (float(r["sout"]) + WaterBanks.REACH) / sqrt(l2)
		var t0 := -ext if clip and k == 0 and int(r["ends"][0]) == WaterBanks.END_CLIP else 0.0
		var t1 := 1.0 + ext if clip and k == n - 2 and int(r["ends"][1]) == WaterBanks.END_CLIP else 1.0
		var tr := (p - a).dot(ab) / l2
		if not past and ((k == 0 and tr < 0.0) or (k == n - 2 and tr > 1.0)):
			continue
		var t := clampf(tr, t0, t1)
		best = minf(best, p.distance_to(a + ab * t))
	return best

## No wall face or coping back of any run in another run's water or coping band, no strip edge in its water (between
## the clip boundaries: sampled every metre, 0.25 m in from each piece's ends).
func _bands(b: WaterBanks, name: String) -> void:
	var n := 0
	var bad := 0
	for ri in b.runs.size():
		var r: Dictionary = b.runs[ri]
		for side in 2:
			var sg := 1.0 if side == 0 else -1.0
			for pc in r["keep"][side]:
				var s := float(pc[0]) + 0.25
				while s < float(pc[1]) - 0.25:
					var f := WaterBanks.frame_at(r, s)
					var k: int = f[0]
					var m: Vector2 = (f[2] as Vector2) * sg
					var rw: float = r["rw"]
					var sw := lerpf(r["S"][side][k], r["S"][side][k + 1], f[3])
					for e in [[rw, true], [rw + float(r["cope"]), true], [rw + sw, false]]:
						var p: Vector2 = f[1] + m * float(e[0])
						n += 1
						var du := _other_du(b, p, ri, bool(e[1]))
						if du < -0.05:
							bad += 1
							check(false, "%s: %s run %d side %d at s %.1f: %s %.2f m inside run's %s band at (%.1f, %.1f)" % [
								name, r["kind"], ri, side, s, "face/coping" if e[1] else "strip edge", -du, "coping" if e[1] else "water", p.x, p.y])
					s += 2.0
	print("%s bands: %d wall, coping and strip points, %d in another run's water or coping band" % [name, n, bad])

## How far p lies outside every other run's band (water and coping with `cope`, else water): < 0 inside one. Within
## each run's own length (past a box end or a clipped end it is that end's, not a band).
func _other_du(b: WaterBanks, p: Vector2, ri: int, cope: bool) -> float:
	var best := INF
	var lst = b._bgrid.get(Vector2i(floori(p.x / WaterBanks.CELL), floori(p.y / WaterBanks.CELL)))
	if lst == null:
		return best
	for code: int in lst:
		var rj := code >> 16
		if rj == ri:
			continue
		var k := code & 0xffff
		var o: Dictionary = b.runs[rj]
		var a: Vector2 = o["P"][k]
		var ln: float = float(o["cum"][k + 1]) - float(o["cum"][k])
		var al := (p - a).dot(o["D"][k])
		if (k == 0 and al < 0.0) or (k == (o["P"] as PackedVector2Array).size() - 2 and al > ln):
			continue
		var m := b.measure(rj, k, p)
		if m.is_empty():
			continue
		best = minf(best, float(m[0]) - (float(o["cope"]) if cope else 0.0))
	return best

## The ground as drawn at LOD 0: the baked heights' triangle under p (split along the b-c diagonal, as the terrain mesh);
## NAN off the 2 m tiles.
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

var _orig := {}

## A corner of the 2 m cell under p in a visible lake (never edited, D8).
func _by_lake(w: WorldData, b: WaterBanks, p: Vector2) -> bool:
	var i := floori(p.x / w.hi_res)
	var j := floori(p.y / w.hi_res)
	for o in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
		if b._vis_lake((i + o.x) * w.hi_res, (j + o.y) * w.hi_res):
			return true
	return false

## Within 3 texels of a road texel (the road-side rule's exceptions: the verge is never pulled down).
func _near_road_texel(w: WorldData, p: Vector2) -> bool:
	var ij := Vector2i(floori(p.x / w.tile_size), floori(p.y / w.tile_size))
	if not w.tile_exists(ij):
		return false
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
