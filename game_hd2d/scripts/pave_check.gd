extends RefCounted
## Finds pavement lying on tarmac (owner, 15 Nov 2026: "on my demo route there are still a lot of
## glitched sections where path cross road, find out what is causing it"). Every upward-facing
## triangle of road.gd's pavement meshes (main pavements, side-road corner pavements, junction-box
## corners) is tested at its corners and middle against the route's carriageway (any pass) and every
## side road's tarmac outline (the arm grid without its verge columns). Hits are grouped into places
## along the route and printed as "PAVE_CHECK ..." lines. Run: `--pave-check` (quits after the report).

static func run(world: WorldData, road: Node) -> Dictionary:
	var arms := _arm_tarmac(world)
	var hits: Array = []        # [s, kind, what, x, z, area]
	var tri_n := 0
	for mi in road.get_children():
		if not (mi is MeshInstance3D) or not str(mi.name).begins_with("pave_"):
			continue
		var kind := str(mi.name)
		if kind.begins_with("pave_box"):
			kind = "pave_box"
		var mesh: Mesh = (mi as MeshInstance3D).mesh
		for si in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(si)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx = arr[Mesh.ARRAY_INDEX]
			var tris := PackedInt32Array()
			if idx != null and (idx as PackedInt32Array).size() > 0:
				tris = idx
			else:
				tris.resize(v.size())
				for i in v.size():
					tris[i] = i
			for t in range(0, tris.size() - 2, 3):
				var a: Vector3 = v[tris[t]]
				var b: Vector3 = v[tris[t + 1]]
				var c: Vector3 = v[tris[t + 2]]
				var n := (b - a).cross(c - a)
				if absf(n.normalized().y) < 0.8:
					continue                      # kerb faces and skirts: only the walking surface
				tri_n += 1
				var m := (a + b + c) / 3.0
				for p in [m, a.lerp(m, 0.15), b.lerp(m, 0.15), c.lerp(m, 0.15)]:
					var what := ""
					if world.in_box(p.x, p.z, -0.3):
						continue              # inside a junction box the ribbon and side roads are hidden (shader discard)
					if world.on_road(p.x, p.z, -0.35):
						what = "route"
					else:
						var ai := _on_arm(arms, p.x, p.z)
						if ai >= 0:
							what = "arm %d" % ai
					if what != "":
						hits.append([_nearest_s(world, m.x, m.z), kind, what, m.x, m.z, n.length() * 0.5])
						break
	# Group into places: same kind and what, within 20 m along the route.
	hits.sort_custom(func(p, q): return p[0] < q[0])
	var places: Array = []
	for h in hits:
		var merged := false
		for pl in places:
			if pl["kind"] == h[1] and pl["what"] == h[2] and absf(float(pl["s1"]) - float(h[0])) < 20.0:
				pl["s1"] = maxf(pl["s1"], h[0])
				pl["n"] += 1
				pl["area"] += h[5]
				merged = true
				break
		if not merged:
			places.append({"s0": h[0], "s1": h[0], "kind": h[1], "what": h[2], "n": 1, "area": h[5], "x": h[3], "z": h[4]})
	var by_kind := {}
	for pl in places:
		by_kind[pl["kind"] + " on " + str(pl["what"]).split(" ")[0]] = int(by_kind.get(pl["kind"] + " on " + str(pl["what"]).split(" ")[0], 0)) + 1
	print("PAVE_CHECK %d walking-surface triangles, %d on tarmac, %d places: %s" % [tri_n, hits.size(), places.size(), by_kind])
	for pl in places:
		print("PAVE_CHECK km %.3f-%.3f %s on %s: %d triangles, %.1f m2 at (%.1f, %.1f)" % [float(pl["s0"]) / 1000.0, float(pl["s1"]) / 1000.0,
			pl["kind"], pl["what"], pl["n"], pl["area"], pl["x"], pl["z"]])
	return {"places": places}

## Each side road's carriageway outline: the vertex grid's columns 1 and cols - 2 (0 and cols - 1 are
## the verge skirts).
static func _arm_tarmac(world: WorldData) -> Array:
	var out: Array = []
	var cols := world.junction_cols
	var st := world.junction_stride
	for arm in world.junction_arms:
		var rows := int(arm["rows"])
		var o := int(arm["offset"])
		if rows < 2 or cols < 4 or (o + rows * cols) * st > world.junction_verts.size():
			out.append(null)
			continue
		var poly := PackedVector2Array()
		for r in rows:
			var b := (o + r * cols + 1) * st
			poly.append(Vector2(world.junction_verts[b], world.junction_verts[b + 2]))
		for r in range(rows - 1, -1, -1):
			var b := (o + r * cols + cols - 2) * st
			poly.append(Vector2(world.junction_verts[b], world.junction_verts[b + 2]))
		var rect := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			rect = rect.expand(p)
		out.append({"rect": rect, "poly": poly})
	return out

## Which side road's tarmac the point is on, or -1. `inset` metres in from the tarmac's edge do not
## count: kerb stones stand 5 cm on the edge of the road they line by design (since the kerbs were
## remodelled on 16 Nov 2026 the kerb's top is its own strip, and with no inset every side road's
## corner pavement was reported, 45 false places on Demo Loop).
static func _on_arm(arms: Array, x: float, z: float, inset := 0.12) -> int:
	var p := Vector2(x, z)
	for i in arms.size():
		var a = arms[i]
		if a == null or not (a["rect"] as Rect2).has_point(p):
			continue
		var poly: PackedVector2Array = a["poly"]
		if not Geometry2D.is_point_in_polygon(p, poly):
			continue
		var deep := true
		if inset > 0.0:
			for o in [Vector2(inset, 0), Vector2(-inset, 0), Vector2(0, inset), Vector2(0, -inset)]:
				if not Geometry2D.is_point_in_polygon(p + o, poly):
					deep = false
					break
		if deep:
			return i
	return -1

## Roadside grass on tarmac: every blade-grass patch ground_cover.gd would lay along the route (first
## passes only: a second pass uses the first's) whose middle is on the carriageway, on a side road
## or on a junction box's tarmac. Printed as "GRASS_CHECK ..." lines, grouped into places.
## Junction boxes (5 Dec 2026): ground cover now grows inside a box's circle up to its kerbs (junction_box.gd
## cover_ok), so "box" = on one of the box's tarmac pieces (it was: anywhere in the circle). A second part checks
## the HD-2D cards themselves (hd_grass.gd, what is really drawn) in and around every box: how many stand inside
## the circles, and any on the box's tarmac or its kerb lip (within 0.3 m of the tarmac) or on a town corner's
## pavement ("GRASS_CHECK hd ..." lines).
static func run_grass(world: WorldData, cover: Node) -> Dictionary:
	var JB := preload("res://scripts/junction_box.gd")
	var lays: Array = []
	for b in world.junction_boxes:
		lays.append(JB.layout(world, b))
	if not cover.has_method("_blade_patches"):
		# no blade-grass carpet in this game any more (ground_cover.gd, 6 Dec 2026): only the HD cards are checked
		print("GRASS_CHECK blade patches: none in this game")
		return {"places": [], "hd": _grass_hd_boxes(world, cover, lays)}
	var arms := _arm_tarmac(world)
	var hits: Array = []        # [s, what, x, z]
	var total := 0
	var s := 0.0
	while s < world.length:
		var s1 := minf(s + 64.0, world.length)
		var i := clampi(int(round(s / world.spacing)), 0, world.route_n - 1)
		if world.route[i * WorldData.ROUTE_STRIDE + 6] < 0.5:
			var chunks: Dictionary = cover.call("_blade_patches", s, s1, world.arms_between(s, s1))
			for key in chunks:
				var buf: PackedFloat32Array = chunks[key]
				for q in range(0, buf.size() - 15, 16):
					var x := buf[q + 3]
					var z := buf[q + 11]
					total += 1
					var what := ""
					if _on_box_tarmac(world, lays, x, z) >= 0:
						what = "box"
					elif world.in_box(x, z, -0.5):
						what = ""             # in a circle off the box's tarmac: open ground (the ribbon is not drawn here)
					elif world.on_road(x, z, -0.3):
						what = "route"
					else:
						var ai := _on_arm(arms, x, z, 0.1)
						if ai >= 0:
							what = "arm %d" % ai
					if what != "":
						hits.append([_nearest_s(world, x, z), what, x, z])
		s = s1
	hits.sort_custom(func(p, q): return p[0] < q[0])
	var places: Array = []
	for h in hits:
		var merged := false
		for pl in places:
			if pl["what"] == h[1] and absf(float(pl["s1"]) - float(h[0])) < 25.0:
				pl["s1"] = maxf(pl["s1"], h[0])
				pl["n"] += 1
				merged = true
				break
		if not merged:
			places.append({"s0": h[0], "s1": h[0], "what": h[1], "n": 1, "x": h[2], "z": h[3]})
	print("GRASS_CHECK %d blade patches along the route, %d on tarmac, %d places" % [total, hits.size(), places.size()])
	for pl in places:
		print("GRASS_CHECK km %.3f-%.3f on %s: %d patches at (%.1f, %.1f)" % [float(pl["s0"]) / 1000.0, float(pl["s1"]) / 1000.0,
			pl["what"], pl["n"], pl["x"], pl["z"]])
	var hd := _grass_hd_boxes(world, cover, lays)
	return {"places": places, "hd": hd}

## Is (x, z) on box k's tarmac (any of its layout pieces, grown by `grow` m; negative = that far inside)? Box index or -1.
static func _on_box_tarmac(world: WorldData, lays: Array, x: float, z: float, grow := 0.0) -> int:
	var p := Vector2(x, z)
	for k in world.junction_boxes.size():
		var b: Dictionary = world.junction_boxes[k]
		var r := float(b["r"]) + maxf(grow, 0.0)
		if p.distance_squared_to(Vector2(float(b["x"]), float(b["z"]))) >= r * r:
			continue
		for pc in lays[k].get("pieces", [lays[k]["outline"]]):
			var ring: PackedVector2Array = pc
			if ring.size() < 3:
				continue
			if absf(grow) < 1e-4:
				if Geometry2D.is_point_in_polygon(p, ring):
					return k
				continue
			for g in Geometry2D.offset_polygon(ring, grow):
				if not Geometry2D.is_polygon_clockwise(g) and Geometry2D.is_point_in_polygon(p, g):
					return k
	return -1

## The HD-2D grass cards (hd_grass.gd _station, as streamed) round every junction box: the stations from r + 30 m
## before each box to r + 30 m after it. Counts the cards inside the circles; any on the box's tarmac grown by 0.3 m
## (COVER_LIP is 0.5) or on a town corner's pavement (JB cover data "pave") is a fault, grouped by box.
static func _grass_hd_boxes(world: WorldData, cover: Node, lays: Array) -> Dictionary:
	var hdg = cover.get("hd_grass")
	if hdg == null or world.junction_boxes.is_empty():
		print("GRASS_CHECK hd: no HD grass or no junction boxes")
		return {}
	var JB := preload("res://scripts/junction_box.gd")
	JB.cover_prepare(world)
	var cov: Array = world.get_meta("jbox_cover")
	var keep: Dictionary = hdg.get("_job")
	var inside := 0
	var boxes_with := 0
	var bad := {}          # box index -> [count, x, z, what]
	var grown := {}        # box index -> grown pieces (0.3 m)
	for k in world.junction_boxes.size():
		var b: Dictionary = world.junction_boxes[k]
		var C := Vector2(float(b["x"]), float(b["z"]))
		var R := float(b["r"])
		var gl: Array = []
		for pc in lays[k].get("pieces", []):
			for g in Geometry2D.offset_polygon(pc, 0.3):
				if not Geometry2D.is_polygon_clockwise(g):
					gl.append(g)
		grown[k] = gl
		var n_in := 0
		var d := floorf(float(b["s"]) - R - 30.0)
		while d < float(b["s"]) + R + 30.0:
			var dd := fposmod(d, world.length) if world.closed else clampf(d, 0.0, world.length - 1.0)
			hdg.set("_job", {"near": PackedFloat32Array(), "far": PackedFloat32Array()})
			hdg.call("_station", dd)
			var buf: PackedFloat32Array = (hdg.get("_job") as Dictionary)["near"]
			for q in range(0, buf.size() - 19, 20):
				var p := Vector2(buf[q + 3], buf[q + 11])
				if p.distance_to(C) >= R:
					continue
				n_in += 1
				var what := ""
				for g in gl:
					if Geometry2D.is_point_in_polygon(p, g):
						what = "box tarmac / kerb lip"
						break
				if what == "":
					for g in (cov[k] as Dictionary)["pave"]:
						if Geometry2D.is_point_in_polygon(p, g):
							what = "town corner pavement"
							break
				if what != "":
					if not bad.has(k):
						bad[k] = [0, p.x, p.y, what]
					bad[k][0] += 1
			d += 1.0
		inside += n_in
		if n_in > 0:
			boxes_with += 1
	hdg.set("_job", keep)
	var nbad := 0
	for k in bad:
		nbad += int(bad[k][0])
	print("GRASS_CHECK hd: %d cards inside %d of %d junction circles, %d on a box's tarmac / kerb lip / town corner pavement, %d places" % [
		inside, boxes_with, world.junction_boxes.size(), nbad, bad.size()])
	for k in bad:
		print("GRASS_CHECK hd box km %.3f: %d cards on %s at (%.1f, %.1f)" % [float(world.junction_boxes[k]["s"]) / 1000.0,
			int(bad[k][0]), bad[k][3], float(bad[k][1]), float(bad[k][2])])
	return {"inside": inside, "bad": bad}

## Does the rider stay on tarmac (owner, 18 Nov 2026: "glitchy pavements covering roads")? Every
## 2 m of the riding line (WorldData.ride_pose: where the wheels really go, all passes of the route),
## at the line and 0.5 m either side of it across the road:
## - inside a junction box the point must be inside the box's tarmac (junction_box.gd layout(): the
##   ribbon is not drawn there);
## - it must not be under the walking surface of a pavement (inside a box only the box's own corner
##   pavements count: the others are not drawn there).
## Printed as "RIDE_CHECK ..." lines, grouped into places.
static func run_ride(world: WorldData, road: Node) -> Dictionary:
	var JB := preload("res://scripts/junction_box.gd")
	# pavement walking-surface triangles in a 4 m grid: [a, b, c (Vector2), is a box's]
	var grid := {}
	var tris: Array = []
	for mi in road.get_children():
		if not (mi is MeshInstance3D) or not str(mi.name).begins_with("pave_"):
			continue
		var boxy := str(mi.name).begins_with("pave_box")
		var mesh: Mesh = (mi as MeshInstance3D).mesh
		for si in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(si)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx = arr[Mesh.ARRAY_INDEX]
			var ti := PackedInt32Array()
			if idx != null and (idx as PackedInt32Array).size() > 0:
				ti = idx
			else:
				ti.resize(v.size())
				for i in v.size():
					ti[i] = i
			for t in range(0, ti.size() - 2, 3):
				var a: Vector3 = v[ti[t]]
				var b: Vector3 = v[ti[t + 1]]
				var c: Vector3 = v[ti[t + 2]]
				var nn := (b - a).cross(c - a)
				if nn.length() < 1e-9 or absf(nn.normalized().y) < 0.8:
					continue
				var a2 := Vector2(a.x, a.z)
				var b2 := Vector2(b.x, b.z)
				var c2 := Vector2(c.x, c.z)
				tris.append([a2, b2, c2, boxy])
				var lo := Vector2(minf(a2.x, minf(b2.x, c2.x)), minf(a2.y, minf(b2.y, c2.y)))
				var hi := Vector2(maxf(a2.x, maxf(b2.x, c2.x)), maxf(a2.y, maxf(b2.y, c2.y)))
				for gx in range(int(floor(lo.x / 4.0)), int(floor(hi.x / 4.0)) + 1):
					for gz in range(int(floor(lo.y / 4.0)), int(floor(hi.y / 4.0)) + 1):
						var key := Vector2i(gx, gz)
						if not grid.has(key):
							grid[key] = PackedInt32Array()
						(grid[key] as PackedInt32Array).append(tris.size() - 1)
	var lays: Array = []
	for b in world.junction_boxes:
		lays.append(JB.layout(world, b))
	var hits: Array = []        # [s, what]
	var n_pts := 0
	var s := 0.0
	while s <= world.length:
		var po := world.ride_pose(s)
		var pos: Vector3 = po["pos"]
		var right: Vector3 = (po["flat_forward"] as Vector3).cross(Vector3.UP).normalized()
		for lat: float in [0.0, -0.5, 0.5]:
			var p := Vector2(pos.x + right.x * lat, pos.z + right.z * lat)
			n_pts += 1
			var box := -1
			for k in world.junction_boxes.size():
				var bb: Dictionary = world.junction_boxes[k]
				if p.distance_to(Vector2(float(bb["x"]), float(bb["z"]))) < float(bb["r"]) - 0.05:
					box = k
					break
			var what := ""
			if box >= 0:
				var on := false
				for ring in lays[box].get("pieces", [lays[box]["outline"]]):
					if (ring as PackedVector2Array).size() >= 3 and Geometry2D.is_point_in_polygon(p, ring):
						on = true
						break
				if not on:
					what = "off the tarmac in the box at km %.3f" % (float(world.junction_boxes[box]["s"]) / 1000.0)
			if what == "":
				var cell = grid.get(Vector2i(int(floor(p.x / 4.0)), int(floor(p.y / 4.0))))
				if cell != null:
					for tk in (cell as PackedInt32Array):
						var tr: Array = tris[tk]
						if box >= 0 and not bool(tr[3]):
							continue
						if Geometry2D.point_is_inside_triangle(p, tr[0], tr[1], tr[2]):
							what = "on a pavement" + (" of the box" if bool(tr[3]) else "")
							break
			if what != "":
				hits.append([s, what])
				break
		s += 2.0
	var places: Array = []
	for h in hits:
		if not places.is_empty() and places[-1]["what"] == h[1] and float(h[0]) - float(places[-1]["s1"]) < 20.0:
			places[-1]["s1"] = h[0]
			places[-1]["n"] += 1
		else:
			places.append({"s0": h[0], "s1": h[0], "what": h[1], "n": 1})
	print("RIDE_CHECK %d points on the riding line, %d stations not on clear tarmac, %d places" % [n_pts, hits.size(), places.size()])
	for pl in places:
		print("RIDE_CHECK km %.3f-%.3f %s (%d stations)" % [float(pl["s0"]) / 1000.0, float(pl["s1"]) / 1000.0, pl["what"], pl["n"]])
	return {"places": places}

static var _ns_cache := {}
static func _nearest_s(world: WorldData, x: float, z: float) -> float:
	var key := Vector2i(int(floor(x / 3.0)), int(floor(z / 3.0)))
	if _ns_cache.has(key):
		return _ns_cache[key]
	var best := 1e18
	var bs := 0.0
	var S := WorldData.ROUTE_STRIDE
	for i in range(0, world.route_n, 1):
		var dx := world.route[i * S] - x
		var dz := world.route[i * S + 2] - z
		var d := dx * dx + dz * dz
		if d < best:
			best = d
			bs = world.route[i * S + 7]
	_ns_cache[key] = bs
	return bs
