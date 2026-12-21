class_name Water
extends Node3D
## Lakes (triangulated OSM polygons) and rivers (ribbons) at the builder's water levels.

const WATER_SHADER := preload("res://shaders/water.gdshader")

const WaterMap := preload("res://scripts/water_map.gd")
const WIDE_HW := 2.59     # (V-014) a ribbon this half wide or more (water_banks.gd OPEN_W / 2 + PAD): a stream ends at it
const FADE_LEN := 8.0     # ... fading to the river's look over this many metres (water.gdshader fade_on)
const ROUND_SEGS := 8     # (V-018) a stream's free end: a half disc of this many triangles (water_banks.gd TIP_ROUND)

## A small ribbon's points cut where its line enters a wider ribbon or a lake (_wide): the pieces outside, each with
## its end at the wider water's edge (found to 1/1024 of the segment), as [points, its first end at one, its last].
static func _clip_wide(wm: WaterMap, pts: Array) -> Array:
	var out: Array = []
	var cur: Array = []
	var was := false
	var head := false
	for k in pts.size():
		var p: Array = pts[k]
		var now: bool = _wide(wm, float(p[0]), float(p[1]))
		if k > 0 and now != was:
			var a: Array = pts[k - 1]
			var lo := 0.0
			var hi := 1.0
			for _i in 10:
				var t := (lo + hi) * 0.5
				if _wide(wm, lerpf(a[0], p[0], t), lerpf(a[1], p[1], t)) == was:
					lo = t
				else:
					hi = t
			var te := hi if was else lo        # (the outside end)
			var e := [lerpf(a[0], p[0], te), lerpf(a[1], p[1], te), lerpf(a[2], p[2], te)]
			if was:
				cur = [e]
				head = true
			else:
				cur.append(e)
				if cur.size() >= 2:
					out.append([cur, head, true])
				cur = []
		if not now:
			cur.append(p)
		was = now
	if cur.size() >= 2:
		out.append([cur, head, false])
	# (a line that stops just short of a wider water, at its edge, fades into it too)
	if not out.is_empty():
		var first: Array = out[0]
		var last: Array = out[out.size() - 1]
		if not first[1]:
			first[1] = _runs_into(wm, first[0][1], first[0][0])
		if not last[2]:
			last[2] = _runs_into(wm, last[0][last[0].size() - 2], last[0][last[0].size() - 1])
	return out

## Is (x, z) in a wider ribbon or a lake (the lake drawn there: a stream's level under it showed through as a dark bar,
## trough km 13.21)?
static func _wide(wm: WaterMap, x: float, z: float) -> bool:
	return wm.in_wide(x, z, WIDE_HW) or (wm.in_water(x, z) and not wm.in_ribbon(x, z))

## Does the line from a through b, carried on past b up to 3 m, reach a wider ribbon or a lake?
static func _runs_into(wm: WaterMap, a: Array, b: Array) -> bool:
	var d := Vector2(b[0] - a[0], b[1] - a[1]).normalized()
	for t in [0.5, 1.5, 3.0]:
		if _wide(wm, b[0] + d.x * t, b[1] + d.y * t):
			return true
	return false

## Each point's weight towards a wider river's look (UV.x): 1 at a clipped end, 0 FADE_LEN m from it.
static func _fades(rp: Array, head: bool, tail: bool) -> PackedFloat32Array:
	var n := rp.size()
	var s := PackedFloat32Array()
	s.resize(n)
	for k in range(1, n):
		s[k] = s[k - 1] + Vector2(rp[k][0] - rp[k - 1][0], rp[k][1] - rp[k - 1][1]).length()
	var f := PackedFloat32Array()
	f.resize(n)
	for k in n:
		var d := INF
		if head:
			d = s[k]
		if tail:
			d = minf(d, s[n - 1] - s[k])
		f[k] = clampf(1.0 - d / FADE_LEN, 0.0, 1.0)
	return f

func build(world: WorldData, tex: SharedTextures) -> void:
	for c in get_children():
		c.queue_free()
	# (V-014) with banks planned, the water as they left it (canals lifted, split at visible lakes); else the file
	var data = world.water_data
	if world.water_data.is_empty():
		var txt := FileAccess.get_file_as_string(world.dir.path_join("water.json"))
		if txt == "":
			return
		data = JSON.parse_string(txt)
		if typeof(data) != TYPE_DICTIONARY:
			return
	var lake_mat := ShaderMaterial.new()
	lake_mat.shader = WATER_SHADER
	lake_mat.set_shader_parameter("noise_tex", tex.noise)
	var river_mat: ShaderMaterial = lake_mat.duplicate()
	river_mat.set_shader_parameter("flow_speed", 0.6)
	river_mat.set_shader_parameter("shallow_color", Color(0.22, 0.27, 0.22))
	# (V-014, "Fix buried streams") a natural stream or narrow river in its shallow channel (water_banks.gd carve): darker,
	# less foam and more opaque than the pale shallows its 0.3-0.4 m would give (the canal and lined runs keep river_mat)
	var stream_mat: ShaderMaterial = river_mat.duplicate()
	stream_mat.set_shader_parameter("min_depth", 1.2)
	stream_mat.set_shader_parameter("foam_k", 0.3)
	stream_mat.set_shader_parameter("alpha_min", 0.88)
	stream_mat.set_shader_parameter("shallow_color", Color(0.13, 0.17, 0.14))
	stream_mat.set_shader_parameter("fade_on", true)          # (into a wider river: its look, _clip_wide's ends)
	stream_mat.set_shader_parameter("fade_color", Color(0.22, 0.27, 0.22))
	# The sea (builder coast.py, 9 Dec 2026: the Coast to Coast's two ends) and the harbour basins at its level:
	# lake entries with "sea": true. Bluer and deeper than an inland lake.
	var sea_mat: ShaderMaterial = lake_mat.duplicate()
	sea_mat.set_shader_parameter("shallow_color", Color(0.11, 0.25, 0.29))
	sea_mat.set_shader_parameter("deep_color", Color(0.02, 0.07, 0.13))
	for lake in data.get("lakes", []):
		var level: float = lake["level"]
		if not world.j_owner.is_empty() and not (lake["outer"] as Array).is_empty():
			# a journey section: the lake is drawn by the section that owns the middle of its outline
			var cen := Vector2.ZERO
			var ring0: Array = (lake["outer"] as Array)[0]
			for p in ring0:
				cen += Vector2(float(p[0]), float(p[1]))
			cen /= maxf(1.0, float(ring0.size()))
			if not world.owns_xz(cen.x, cen.y):
				continue
		for ring in lake["outer"]:
			var pts := PackedVector2Array()
			for p in ring:
				pts.append(Vector2(p[0], p[1]))
			if pts.size() > 3 and pts[0].distance_to(pts[pts.size() - 1]) < 0.01:
				pts.remove_at(pts.size() - 1)
			var tris := Geometry2D.triangulate_polygon(pts)
			if tris.is_empty():
				continue
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for k in range(0, tris.size(), 3):
				var a := pts[tris[k]]
				var b := pts[tris[k + 1]]
				var c := pts[tris[k + 2]]
				MeshLib._tri(st, Vector3(a.x, level, a.y), Vector3(b.x, level, b.y), Vector3(c.x, level, c.y), Vector3.UP)
			_add(st.commit(), sea_mat if bool(lake.get("sea", false)) else lake_mat)
	# piers and lighthouses by the sea (hd_pier.gd, 10 Dec 2026: Roker Pier at the Coast to Coast's finish)
	preload("res://scripts/hd_pier.gd").build_into(self, world)
	# big road / railway bridges over water near the route (hd_river_bridges.gd, 10 Dec 2026: the Wear bridges)
	preload("res://scripts/hd_river_bridges.gd").build_into(self, world)
	for river in data.get("rivers", []):
		var pts: Array = river["pts"]
		if pts.size() < 2:
			continue
		if (bool(river.get("skip", false)) and not str(river.get("why", "")) in ["floating", "steep", "natural"]) or river.has("run"):
			continue          # (V-014) in a visible lake (the lake draws it), or a lined run (below); natural, floating, steep: as before
		var hw: float = float(river["width"]) * 0.5 + 0.6
		var small := str(river.get("kind", "")) == "stream" or (str(river.get("kind", "")) == "river" and float(river["width"]) < 4.0)
		var tips: Array = river.get("tips", [0, 0])       # (V-018: water_banks.gd TIP_*; a round end gets a half disc)
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var n_tri := 0
		var high := 0
		# (V-014) a stream's ribbon stops at a wider river's edge: drawn on across it, its dark water cut a straight line
		# over the river's (trough km 13.21)
		for piece: Array in (_clip_wide(world.water_map(), pts) if small else [[pts, false, false]]):
			var rp: Array = piece[0]
			var fd := _fades(rp, piece[1], piece[2])
			var prev_l := Vector3.ZERO
			var prev_r := Vector3.ZERO
			for k in rp.size():
				var a: Array = rp[maxi(k - 1, 0)]
				var b: Array = rp[mini(k + 1, rp.size() - 1)]
				var d := Vector2(b[0] - a[0], b[1] - a[1]).normalized()
				var rgt := Vector3(-d.y, 0, d.x)
				var p: Array = rp[k]
				var c := Vector3(p[0], p[2], p[1])  # builder writes [x, z, level]
				var l := c - rgt * hw
				var r := c + rgt * hw
				if small and world.banks != null and world.banks.floats_at(c.x, c.z):
					high += 1
				if k > 0:
					var mid := (c + (prev_l + prev_r) * 0.5) * 0.5
					if world.owns_xz(mid.x, mid.z):       # (a journey section: only the river on its own tiles)
						var u0 := Vector2(fd[k - 1], 0.0)
						var u1 := Vector2(fd[k], 0.0)
						MeshLib._tri(st, prev_l, prev_r, r, Vector3.UP, u0, u0, u1)
						MeshLib._tri(st, prev_l, r, l, Vector3.UP, u0, u1, u1)
						n_tri += 2
				prev_l = l
				prev_r = r
			# (V-018) a stream's free end, round: the water and its carved bed end together (a square end left a dry
			# hollow past it)
			for e in 2:
				var at_end: bool = (not piece[1] and rp[0] == pts[0]) if e == 0 else (not piece[2] and rp[rp.size() - 1] == pts[pts.size() - 1])
				if not at_end or int(tips[e]) != 1 or rp.size() < 2:
					continue
				var p: Array = rp[0] if e == 0 else rp[rp.size() - 1]
				var q: Array = rp[1] if e == 0 else rp[rp.size() - 2]
				var u := Vector2(p[0] - q[0], p[1] - q[1]).normalized()
				var c := Vector3(p[0], p[2], p[1])
				if u == Vector2.ZERO or not world.owns_xz(c.x, c.z):
					continue
				var uv := Vector2(fd[0] if e == 0 else fd[rp.size() - 1], 0.0)
				var rg := Vector2(-u.y, u.x)
				for i in ROUND_SEGS:
					var a0 := PI * float(i) / ROUND_SEGS
					var a1 := PI * float(i + 1) / ROUND_SEGS
					var v0 := c + Vector3(rg.x * cos(a0) + u.x * sin(a0), 0.0, rg.y * cos(a0) + u.y * sin(a0)) * hw
					var v1 := c + Vector3(rg.x * cos(a1) + u.x * sin(a1), 0.0, rg.y * cos(a1) + u.y * sin(a1)) * hw
					MeshLib._tri(st, c, v0, v1, Vector3.UP, uv, uv, uv)
					n_tri += 1
		if n_tri > 0:
			# (a stream whose line stands well above the ground at most of its points floats, the builder's levels:
			# drawn as before, not as a stream in its channel; BACKLOG Inbox "River levels far above the ground")
			_add(st.commit(), stream_mat if small and high * 2 <= pts.size() else river_mat)
	if world.banks != null:
		# (V-014) lined runs: the water from the walls' own mitred frames, tucked 0.05 m under each face
		for r: Dictionary in world.banks.runs:
			var P: PackedVector2Array = r["P"]
			var M: PackedVector2Array = r["M"]
			var W: PackedFloat32Array = r["W"]
			var hw: float = float(r["rw"]) + 0.05
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for k in P.size() - 1:
				var l0 := Vector3(P[k].x + M[k].x * hw, W[k], P[k].y + M[k].y * hw)
				var r0 := Vector3(P[k].x - M[k].x * hw, W[k], P[k].y - M[k].y * hw)
				var l1 := Vector3(P[k + 1].x + M[k + 1].x * hw, W[k + 1], P[k + 1].y + M[k + 1].y * hw)
				var r1 := Vector3(P[k + 1].x - M[k + 1].x * hw, W[k + 1], P[k + 1].y - M[k + 1].y * hw)
				MeshLib._tri(st, l0, r0, r1, Vector3.UP)
				MeshLib._tri(st, l0, r1, l1, Vector3.UP)
			_add(st.commit(), river_mat)
		preload("res://scripts/bank_mesh.gd").build_into(self, world, tex)

func _add(mesh: ArrayMesh, mat: Material) -> void:
	if mesh == null or mesh.get_surface_count() == 0:
		return
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
