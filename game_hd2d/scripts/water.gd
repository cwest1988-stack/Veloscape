class_name Water
extends Node3D
## Lakes (triangulated OSM polygons) and rivers (ribbons) at the builder's water levels.

const WATER_SHADER := preload("res://shaders/water.gdshader")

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
		if bool(river.get("skip", false)) or river.has("run"):
			continue          # (V-014) in a visible lake (the lake draws it), or a lined run (below)
		var hw: float = float(river["width"]) * 0.5 + 0.6
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var prev_l := Vector3.ZERO
		var prev_r := Vector3.ZERO
		var dist := 0.0
		var n_tri := 0
		for k in pts.size():
			var a: Array = pts[maxi(k - 1, 0)]
			var b: Array = pts[mini(k + 1, pts.size() - 1)]
			var d := Vector2(b[0] - a[0], b[1] - a[1]).normalized()
			var rgt := Vector3(-d.y, 0, d.x)
			var p: Array = pts[k]
			var c := Vector3(p[0], p[2], p[1])  # builder writes [x, z, level]
			var l := c - rgt * hw
			var r := c + rgt * hw
			if k > 0:
				dist += c.distance_to((prev_l + prev_r) * 0.5)
				var mid := (c + (prev_l + prev_r) * 0.5) * 0.5
				if world.owns_xz(mid.x, mid.z):       # (a journey section: only the river on its own tiles)
					MeshLib._tri(st, prev_l, prev_r, r, Vector3.UP)
					MeshLib._tri(st, prev_l, r, l, Vector3.UP)
					n_tri += 2
			prev_l = l
			prev_r = r
		if n_tri > 0:
			_add(st.commit(), river_mat)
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
