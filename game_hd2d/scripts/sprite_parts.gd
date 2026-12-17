extends RefCounted
## Purpose-built HD-2D 3D meshes for the pixel-art rider and bike (sprite_rider.gd):
## 1. Clean stylized chibi head, face, nose, ears, hair, wrap-around cycling glasses and aero road helmet,
##    mounted on the skeleton's "head" bone so helmet, glasses and face read as crisp separate shapes with
##    zero photogrammetry / strap / beard smudge.
## 2. Clean road drivetrain (5-arm spider chainring with open cutouts and silver teeth ring, alloy crank
##    arms, pedals, upper/lower chain runs, silver rear cassette and rear derailleur).

const LAYER := 1 << 11

static func _code_color(id: int, det: int = 0, flat: float = 0.0) -> Color:
	return Color(float(det) / 8.0, flat, (float(id) + 0.5) / 16.0)

static func _wheel_color(part: int, flat: float = 1.0) -> Color:
	return Color(float(part) / 8.0, flat, 0.0)

static func _add_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color, smooth_center := Vector3.INF) -> void:
	var n := -(b - a).cross(c - a).normalized()
	if n.length_squared() < 1e-8:
		n = Vector3.UP
	for tri in [[a, b, c], [a, c, d]]:
		for p in tri:
			st.set_color(col)
			if smooth_center != Vector3.INF:
				var sn: Vector3 = ((p as Vector3) - smooth_center).normalized()
				st.set_normal(sn if sn.length_squared() > 1e-6 else n)
			else:
				st.set_normal(n)
			st.add_vertex(p)

static func _add_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color, nrm := Vector3.INF) -> void:
	var n := nrm
	if n == Vector3.INF:
		n = -(b - a).cross(c - a).normalized()
	if n.length_squared() < 1e-8:
		n = Vector3.UP
	for p in [a, b, c]:
		st.set_color(col)
		st.set_normal(n)
		st.add_vertex(p)

static func _add_ellipsoid(st: SurfaceTool, center: Vector3, radii: Vector3, col: Color, nu := 16, nv := 10) -> void:
	for iv in nv:
		var v0 := PI * float(iv) / float(nv)
		var v1 := PI * float(iv + 1) / float(nv)
		for iu in nu:
			var u0 := TAU * float(iu) / float(nu)
			var u1 := TAU * float(iu + 1) / float(nu)
			var pts: Array[Vector3] = []
			var nrms: Array[Vector3] = []
			for uv in [[u0, v0], [u1, v0], [u1, v1], [u0, v1]]:
				var su := sin(uv[0])
				var cu := cos(uv[0])
				var sv := sin(uv[1])
				var cv := cos(uv[1])
				var dir := Vector3(sv * su, cv, sv * cu)
				pts.append(center + dir * radii)
				nrms.append((dir / Vector3(maxf(radii.x, 1e-4), maxf(radii.y, 1e-4), maxf(radii.z, 1e-4))).normalized())
			for idx in [[0, 1, 2], [0, 2, 3]]:
				for k in idx:
					st.set_color(col)
					st.set_normal(nrms[k])
					st.add_vertex(pts[k])

static func _add_box_seg(st: SurfaceTool, p0: Vector3, p1: Vector3, up_dir: Vector3, half_w: float, half_t: float, col: Color) -> void:
	var fwd := (p1 - p0)
	if fwd.length_squared() < 1e-8:
		return
	var f := fwd.normalized()
	var u := (up_dir - f * f.dot(up_dir)).normalized()
	if u.length_squared() < 1e-6:
		u = f.cross(Vector3.RIGHT).normalized()
	var s := f.cross(u).normalized()
	var c00 := p0 - u * half_w - s * half_t
	var c01 := p0 + u * half_w - s * half_t
	var c02 := p0 + u * half_w + s * half_t
	var c03 := p0 - u * half_w + s * half_t
	var c10 := p1 - u * half_w - s * half_t
	var c11 := p1 + u * half_w - s * half_t
	var c12 := p1 + u * half_w + s * half_t
	var c13 := p1 - u * half_w + s * half_t
	_add_quad(st, c00, c10, c11, c01, col)
	_add_quad(st, c03, c02, c12, c13, col)
	_add_quad(st, c01, c11, c12, c02, col)
	_add_quad(st, c00, c03, c13, c10, col)
	_add_quad(st, c00, c01, c02, c03, col)
	_add_quad(st, c10, c13, c12, c11, col)

static func _add_annulus_x(st: SurfaceTool, center: Vector3, x_off: float, r0: float, r1: float, nx: float, col: Color, segs := 32, a0 := 0.0, a1 := TAU) -> void:
	var n := Vector3(nx, 0.0, 0.0)
	for i in segs:
		var t0 := lerpf(a0, a1, float(i) / float(segs))
		var t1 := lerpf(a0, a1, float(i + 1) / float(segs))
		var p0 := center + Vector3(x_off, cos(t0) * r0, sin(t0) * r0)
		var p1 := center + Vector3(x_off, cos(t0) * r1, sin(t0) * r1)
		var p2 := center + Vector3(x_off, cos(t1) * r1, sin(t1) * r1)
		var p3 := center + Vector3(x_off, cos(t1) * r0, sin(t1) * r0)
		var quad := [p0, p1, p2, p3] if nx > 0.0 else [p0, p3, p2, p1]
		_add_tri(st, quad[0], quad[1], quad[2], col, n)
		_add_tri(st, quad[0], quad[2], quad[3], col, n)

static func _make_mi(mesh: Mesh, mat: Material, nm: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = mesh
	mi.material_override = mat
	mi.layers = LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 1.0
	return mi

## Measure rest-pose head landmarks on the cyclist mesh so the sculpted HD-2D head registers onto the neck
## and returns the Y cut plane for discarding the raw Meshy head in PIECE_SHADER.
static func measure_head(body_mesh: ArrayMesh, body_data: Dictionary) -> Dictionary:
	var rest: Dictionary = body_data.get("rest", {})
	var head_p: Vector3 = rest.get("head_p", Vector3(0.0, 1.639, 0.002))
	var nose := Vector3(0.0, head_p.y + 0.015, head_p.z - 0.112)
	var chin := Vector3(0.0, head_p.y - 0.072, head_p.z - 0.096)
	var crown_y := head_p.y + 0.215
	if body_mesh != null:
		var best_nose := Vector3(0, 0, 1e9)
		var face := PackedVector3Array()
		var pieces: Dictionary = body_data.get("pieces", {})
		for si in body_mesh.get_surface_count():
			if str(pieces.get(body_mesh.surface_get_name(si), "")) != "skin":
				continue
			var va: PackedVector3Array = body_mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
			for v in va:
				if absf(v.x) < 0.09 and v.y > head_p.y - 0.09:
					crown_y = maxf(crown_y, v.y)
				if absf(v.x) < 0.022 and v.y > head_p.y - 0.085 and v.y < head_p.y + 0.16:
					face.append(v)
					if v.y > head_p.y - 0.01 and v.z < best_nose.z:
						best_nose = v
		if best_nose.z < 1e8:
			nose = best_nose
			var best_chin := Vector3(0, 1e9, 0)
			for v in face:
				if absf(v.x) < 0.018 and v.z < nose.z + 0.048 and v.y < nose.y - 0.02 and v.y < best_chin.y:
					best_chin = v
			if best_chin.y < 1e8:
				chin = best_chin
	return {"head_p": head_p, "nose": nose, "chin": chin, "crown_y": crown_y}

## Build clean sculpted HD-2D head + hair + wrap-around sunglasses + sleek aero helmet on `skel` ("head" bone).
static func build_head(skel: Skeleton3D, info: Dictionary, mat: Material, glasses_mode: String) -> BoneAttachment3D:
	var att := BoneAttachment3D.new()
	att.name = "SpriteHeadAttachment"
	att.bone_name = "head"
	skel.add_child(att)

	var head_p: Vector3 = info["head_p"]
	var nose: Vector3 = info["nose"]
	var chin: Vector3 = info["chin"]
	var sc := clampf((nose.y - chin.y) / 0.078, 0.78, 1.28)
	# Local head centre: midway up the skull, aligned to the face (-Z forward).
	var cx := 0.0
	var cy := chin.y + 0.098 * sc
	var cz := lerpf(head_p.z, nose.z, 0.34)
	var center := Vector3(cx, cy, cz)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var c_skin := _code_color(6, 0, 0.0)
	var c_hair := _code_color(15, 0, 0.0)
	var c_helm := _code_color(5, 0, 0.0)
	var c_vent := _code_color(5, 2, 0.0)
	var c_lens := _code_color(8, 0, 0.0)
	var c_frame := _code_color(9, 0, 1.0)

	# 1. Seamless neck plug from below head_p up into the skull base.
	var neck_bot := Vector3(0.0, head_p.y - 0.036 * sc, head_p.z - 0.008 * sc)
	var neck_top := Vector3(0.0, cy - 0.035 * sc, cz + 0.012 * sc)
	var n_nu := 18
	for iu in n_nu:
		var a0 := TAU * float(iu) / float(n_nu)
		var a1 := TAU * float(iu + 1) / float(n_nu)
		var r_bot := Vector2(0.046, 0.048) * sc
		var r_top := Vector2(0.052, 0.056) * sc
		var b0 := neck_bot + Vector3(sin(a0) * r_bot.x, 0.0, cos(a0) * r_bot.y)
		var b1 := neck_bot + Vector3(sin(a1) * r_bot.x, 0.0, cos(a1) * r_bot.y)
		var t0 := neck_top + Vector3(sin(a0) * r_top.x, 0.0, cos(a0) * r_top.y)
		var t1 := neck_top + Vector3(sin(a1) * r_top.x, 0.0, cos(a1) * r_top.y)
		var n0 := Vector3(sin(a0), 0.0, cos(a0)).normalized()
		var n1 := Vector3(sin(a1), 0.0, cos(a1)).normalized()
		for tri in [[b0, b1, t1, n0, n1, n1], [b0, t1, t0, n0, n1, n0]]:
			for k in 3:
				st.set_color(c_skin)
				st.set_normal(tri[k + 3])
				st.add_vertex(tri[k])

	# 2. Clean stylized cranium, flat-clean front cheek plane and tapered chin (zero lumpy mesh noise).
	# Profile rows [dy, rx, rz_front (-Z), rz_back (+Z), z_shift]:
	var head_prof := [
		[-0.098, 0.018, 0.044, 0.016, -0.028],  # chin tip
		[-0.084, 0.040, 0.062, 0.038, -0.014],  # lower jaw
		[-0.056, 0.058, 0.072, 0.062, -0.004],  # mouth / mid jaw
		[-0.022, 0.068, 0.076, 0.078,  0.000],  # cheekbones
		[ 0.012, 0.072, 0.077, 0.084,  0.002],  # eye / brow band
		[ 0.048, 0.071, 0.072, 0.084,  0.004],  # forehead
		[ 0.082, 0.058, 0.056, 0.068,  0.006],  # upper skull
		[ 0.104, 0.022, 0.022, 0.026,  0.006],  # skull top
	]
	var h_nu := 24
	var rings: Array = []
	for row in head_prof:
		var dy: float = float(row[0]) * sc
		var rx: float = float(row[1]) * sc
		var rzf: float = float(row[2]) * sc
		var rzb: float = float(row[3]) * sc
		var zs: float = float(row[4]) * sc
		var ring: Array[Vector3] = []
		for iu in h_nu:
			var a := TAU * float(iu) / float(h_nu) # 0 = +Z (back), PI = -Z (front)
			var ca := cos(a)
			var sa := sin(a)
			var rz := rzb if ca >= 0.0 else rzf
			ring.append(center + Vector3(sa * rx, dy, zs + ca * rz))
		rings.append(ring)
	var face_norm := center + Vector3(0.0, -0.078 * sc, 0.024 * sc)
	for ir in rings.size() - 1:
		var r0: Array = rings[ir]
		var r1: Array = rings[ir + 1]
		for iu in h_nu:
			var j := (iu + 1) % h_nu
			_add_quad(st, r0[iu], r0[j], r1[j], r1[iu], c_skin, face_norm)
	# Cap bottom & top of cranium
	var bot_c := center + Vector3(0, -0.100 * sc, -0.028 * sc)
	var top_c := center + Vector3(0, 0.106 * sc, 0.006 * sc)
	for iu in h_nu:
		var j := (iu + 1) % h_nu
		_add_tri(st, bot_c, rings[0][j], rings[0][iu], c_skin, Vector3(0, -0.35, -0.94).normalized())
		_add_tri(st, top_c, rings[rings.size() - 1][iu], rings[rings.size() - 1][j], c_skin, Vector3.UP)

	# Crisp cute nose bridge & tip below the glasses (-Z front) + neat small ears at +-X.
	var nose_tip := center + Vector3(0.0, -0.028 * sc, -0.091 * sc)
	var nose_top := center + Vector3(0.0, -0.006 * sc, -0.076 * sc)
	var nose_bot := center + Vector3(0.0, -0.038 * sc, -0.074 * sc)
	var nose_l := center + Vector3(-0.013 * sc, -0.030 * sc, -0.073 * sc)
	var nose_r := center + Vector3(0.013 * sc, -0.030 * sc, -0.073 * sc)
	_add_tri(st, nose_top, nose_l, nose_tip, c_skin, Vector3(-0.45, 0.25, -0.85).normalized())
	_add_tri(st, nose_top, nose_tip, nose_r, c_skin, Vector3(0.45, 0.25, -0.85).normalized())
	_add_tri(st, nose_tip, nose_l, nose_bot, c_skin, Vector3(-0.35, -0.15, -0.92).normalized())
	_add_tri(st, nose_tip, nose_bot, nose_r, c_skin, Vector3(0.35, -0.15, -0.92).normalized())

	for sx in [-1.0, 1.0]:
		_add_ellipsoid(st, center + Vector3(sx * 0.070 * sc, -0.016 * sc, 0.006 * sc),
			Vector3(0.013, 0.022, 0.016) * sc, c_skin, 10, 8)

	# 3. Neat short hair cap ONLY at the nape / back and behind the ears (never on the face/jaw).
	var hair_prof := [
		[-0.044, 0.056, 0.068],
		[-0.014, 0.074, 0.086],
		[ 0.022, 0.076, 0.090],
	]
	var hair_nu := 14
	var h_rings: Array = []
	for row in hair_prof:
		var dy: float = float(row[0]) * sc
		var rx: float = float(row[1]) * sc
		var rz: float = float(row[2]) * sc
		var ring: Array[Vector3] = []
		for iu in hair_nu + 1:
			# Angle from -0.44 PI (right behind ear) through 0 (back +Z) to +0.44 PI (left behind ear)
			var a := lerpf(-0.44 * PI, 0.44 * PI, float(iu) / float(hair_nu))
			ring.append(center + Vector3(sin(a) * rx, dy, 0.004 * sc + cos(a) * rz))
		h_rings.append(ring)
	for ir in h_rings.size() - 1:
		var r0: Array = h_rings[ir]
		var r1: Array = h_rings[ir + 1]
		for iu in hair_nu:
			_add_quad(st, r0[iu], r0[iu + 1], r1[iu + 1], r1[iu], c_hair, center)

	# 4. Sleek wrap-around cycling shield sunglasses (lens id 8 + thin brow frame & arms id 9).
	if glasses_mode != "none":
		var g_segs := 18
		var g_rx := 0.078 * sc
		var g_rz := 0.086 * sc
		var y_bot := -0.015 * sc
		var y_mid :=  0.014 * sc
		var y_top :=  0.021 * sc
		for i in g_segs:
			# PI = front (-Z); sweep +-0.37 PI across the front of the face
			var a0 := PI + lerpf(-0.37 * PI, 0.37 * PI, float(i) / float(g_segs))
			var a1 := PI + lerpf(-0.37 * PI, 0.37 * PI, float(i + 1) / float(g_segs))
			# Gently arched lower cut over the nose bridge in the centre
			var arch0 := 0.009 * sc * pow(maxf(0.0, cos((a0 - PI) * 2.4)), 2.0)
			var arch1 := 0.009 * sc * pow(maxf(0.0, cos((a1 - PI) * 2.4)), 2.0)
			var x0 := sin(a0) * g_rx
			var z0 := cos(a0) * g_rz
			var x1 := sin(a1) * g_rx
			var z1 := cos(a1) * g_rz
			var lb0 := center + Vector3(x0, y_bot + arch0, z0)
			var lb1 := center + Vector3(x1, y_bot + arch1, z1)
			var lm0 := center + Vector3(x0, y_mid, z0)
			var lm1 := center + Vector3(x1, y_mid, z1)
			var lt0 := center + Vector3(x0, y_top, z0)
			var lt1 := center + Vector3(x1, y_top, z1)
			_add_quad(st, lb0, lb1, lm1, lm0, c_lens, center)
			_add_quad(st, lm0, lm1, lt1, lt0, c_frame, center)
		# Sleek straight temple arms back over the ears
		for sx: float in [-1.0, 1.0]:
			var a_end: float = PI + sx * 0.37 * PI
			var arm_front := center + Vector3(sin(a_end) * g_rx, (y_mid + y_top) * 0.5 - 0.002 * sc, cos(a_end) * g_rz)
			var arm_back := center + Vector3(sx * 0.074 * sc, 0.010 * sc, 0.016 * sc)
			_add_box_seg(st, arm_front, arm_back, Vector3.UP, 0.0045 * sc, 0.003 * sc, c_frame)

	# 5. Sleek compact aero road helmet sitting cleanly above the sunglasses brow (zero black underside!).
	# Rows: [v (0 = lower rim .. 1 = crown), height, rx, rz_front, rz_back, z_shift]
	var helm_prof := [
		[0.00, 0.023, 0.089, 0.104, 0.120,  0.006],  # crisp lower rim & visor brow above glasses & ear
		[0.22, 0.048, 0.095, 0.108, 0.126,  0.008],  # lower shell
		[0.50, 0.082, 0.090, 0.098, 0.116,  0.008],  # mid dome
		[0.76, 0.112, 0.068, 0.074, 0.088,  0.006],  # upper dome
		[0.93, 0.127, 0.036, 0.038, 0.046,  0.005],  # near crown
	]
	var m_nu := 28
	var m_rings: Array = []
	var inner_rim: Array[Vector3] = []
	for ir in helm_prof.size():
		var row: Array = helm_prof[ir]
		var dy: float = float(row[1]) * sc
		var rx: float = float(row[2]) * sc
		var rzf: float = float(row[3]) * sc
		var rzb: float = float(row[4]) * sc
		var zs: float = float(row[5]) * sc
		var ring: Array[Vector3] = []
		for iu in m_nu:
			var a := TAU * float(iu) / float(m_nu) # 0 = +Z (rear tail), PI = -Z (front brow)
			var ca := cos(a)
			var sa := sin(a)
			# Subtle rear drop for pro aero road silhouette, slight lift over the ear
			var drop := -0.010 * sc * pow(maxf(0.0, ca), 1.6) * (1.0 - float(row[0]))
			var rz := rzb if ca >= 0.0 else rzf
			var pt := center + Vector3(sa * rx, dy + drop, zs + ca * rz)
			ring.append(pt)
			if ir == 0:
				inner_rim.append(center + Vector3(sa * rx * 0.80, dy + drop + 0.003 * sc, zs + ca * rz * 0.80))
		m_rings.append(ring)

	for ir in m_rings.size() - 1:
		var r0: Array = m_rings[ir]
		var r1: Array = m_rings[ir + 1]
		for iu in m_nu:
			var j := (iu + 1) % m_nu
			# Clean geometric aero vents coded onto specific shell quads (det = 2):
			# - Two sleek horizontal aero side vents per side (ir == 1 and ir == 2)
			# - Three vertical exhaust vents on the rear tail (ir == 1..2 near iu == 0, 2, m_nu - 2)
			var a_mid := TAU * (float(iu) + 0.5) / float(m_nu)
			var deg := rad_to_deg(a_mid) # 0 = rear, 90 = +X right, 180 = front, 270 = -X left
			var side_deg := minf(absf(deg - 90.0), absf(deg - 270.0))
			var front_side := minf(absf(deg - 128.0), absf(deg - 232.0))
			var rear_deg := minf(deg, 360.0 - deg)
			var is_vent := false
			if ir == 1 and (front_side < 14.0 or (side_deg < 16.0 and side_deg > 2.0)):
				is_vent = true
			elif ir == 2 and (minf(absf(deg - 115.0), absf(deg - 245.0)) < 14.0):
				is_vent = true
			elif (ir == 1 or ir == 2) and (rear_deg < 7.0 or absf(rear_deg - 22.0) < 6.5):
				is_vent = true
			_add_quad(st, r0[iu], r0[j], r1[j], r1[iu], c_vent if is_vent else c_helm, center)

	var helm_top := center + Vector3(0.0, 0.133 * sc, 0.005 * sc)
	var last_r: Array = m_rings[m_rings.size() - 1]
	for iu in m_nu:
		var j := (iu + 1) % m_nu
		_add_tri(st, helm_top, last_r[iu], last_r[j], c_helm, Vector3.UP)
		# Tuck rim inward in the helmet's own colour (not black!) so angled views stay clean
		_add_quad(st, inner_rim[iu], inner_rim[j], m_rings[0][j], m_rings[0][iu], c_helm, center)

	var mi := _make_mi(st.commit(), mat, "SpriteHeadMesh")
	att.add_child(mi)
	return att

## Build crisp pixel-art drivetrain (5-arm cutout spider chainring with silver teeth, two-tone alloy crank
## arms, pedals, top/bottom chain lines, silver rear cassette and rear derailleur) in bike-local metres.
static func build_drivetrain(target: Node3D, wheels: Array, art: float, mat: Material) -> Dictionary:
	var bike := target.get("bike") as Node3D
	if bike == null:
		return {}
	# Attach under the scene bike's Lean pivot (in bike-local metres via an inverse-scaled adapter) if present,
	# else directly under target.bike so bike-local coordinates (1 unit = 1 m, +X right, +Y up, -Z fwd) hold.
	for old in bike.get_children():
		if old.name.begins_with("SpriteDrive"):
			bike.remove_child(old)
			old.queue_free()

	var root := Node3D.new()
	root.name = "SpriteDriveRoot"
	bike.add_child(root)

	var bb: Vector3 = target.get("bb_pos")
	var crank_len := float(target.get("crank_len"))
	var pedal_x := float(target.get("pedal_x"))
	var rear_hub := Vector3(0.0, 0.34, 0.41)
	var front_hub := Vector3(0.0, 0.34, -0.585)
	for e in wheels:
		var par := e["parent"] as Node3D
		if par != null and par.is_inside_tree() and bike.is_inside_tree():
			var hp_bike := bike.global_transform.affine_inverse() * (par.global_transform * (e["hub"] as Vector3))
			if str(e["which"]) == "rear":
				rear_hub = hp_bike
			else:
				front_hub = hp_bike

	var a_m := clampf(1.0 / maxf(art, 25.0), 0.008, 0.024)
	var c_dark := _wheel_color(3, 1.0)    # BLACK_T[3] dark anodised spider / derailleur / pedals
	var c_silv_hi := _wheel_color(5, 1.0) # SILVER_T[1] bright silver teeth / cassette / rotors / BB cap
	var c_alloy := _wheel_color(6, 1.0)   # SILVER_T[0] mid alloy crank arm & chain
	var c_paint := _code_color(14, 0, 1.0) # Bike's own frame paint (id 14)

	# --- Static parts: frame stay continuity rods, rear cassette, rotors, chain runs, rear derailleur ---
	var st_stat := SurfaceTool.new()
	st_stat.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Ensure sub-pixel thin seatstays, chainstays & fork blades rasterize unbrokenly OVER the near wheel to the hubs:
	# measure the actual seatstay & fork midpoints on this bike's frame mesh so dropped vs classic stays match!
	var saddle: Vector3 = target.get("saddle")
	var ss_top := bb.lerp(saddle, 0.56) + Vector3(0.0, 0.0, 0.02)
	var fk_top := front_hub + Vector3(0.0, 0.34, 0.12)
	var hb_bot = target.get("head_bot")
	if hb_bot is Vector3 and (hb_bot as Vector3).length_squared() > 0.01:
		fk_top = (hb_bot as Vector3) + Vector3(0.0, -0.02, -0.01)
	var fmi := target.get("_bike_frame_mi") as MeshInstance3D
	if fmi != null and fmi.mesh != null:
		var z_ss := lerpf(ss_top.z, rear_hub.z, 0.55)
		var sum_y := 0.0
		var cnt_y := 0
		for si in fmi.mesh.get_surface_count():
			var va: PackedVector3Array = fmi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
			for v in va:
				if v.x > 0.015 and absf(v.z - z_ss) < 0.035 and v.y > rear_hub.y + 0.05 and v.y < saddle.y - 0.08:
					sum_y += v.y
					cnt_y += 1
		if cnt_y >= 3:
			var y_mid := sum_y / float(cnt_y)
			# Extrapolate from rear_hub through (z_ss, y_mid) back to ss_top.z
			var t_ex := (ss_top.z - rear_hub.z) / (z_ss - rear_hub.z)
			ss_top.y = clampf(rear_hub.y + (y_mid - rear_hub.y) * t_ex, bb.y + 0.24, saddle.y - 0.10)
	var stay_r := maxf(0.0085, 0.56 * a_m)
	var fork_r := maxf(0.010, 0.64 * a_m)
	for sx: float in [-1.0, 1.0]:
		# Seatstay from seat tube cluster over the wheel & cassette right to the rear dropout
		_add_box_seg(st_stat, Vector3(sx * 0.018, ss_top.y, ss_top.z),
			rear_hub + Vector3(sx * 0.048, 0.008, -0.004), Vector3.UP, stay_r, 0.004, c_paint)
		# Chainstay from BB shell over the wheel & cassette right to the rear dropout
		_add_box_seg(st_stat, bb + Vector3(sx * 0.032, -0.006, 0.035),
			rear_hub + Vector3(sx * 0.048, -0.006, -0.004), Vector3.UP, stay_r * 1.12, 0.004, c_paint)
		# Fork blade from crown over the front wheel right to the front dropout
		_add_box_seg(st_stat, Vector3(sx * 0.022, fk_top.y, fk_top.z),
			front_hub + Vector3(sx * 0.044, 0.0, 0.0), Vector3(0, 0, 1), fork_r, 0.004, c_paint)

	# Rear cassette on drive side (+X = +0.020 m, safely inside the +0.048 m rear stays!)
	_add_annulus_x(st_stat, rear_hub, 0.020, 0.030, 0.054, 1.0, c_silv_hi, 24)
	_add_annulus_x(st_stat, rear_hub, 0.021, 0.014, 0.031, 1.0, c_dark, 20)
	_add_annulus_x(st_stat, rear_hub, -0.020, 0.044, 0.068, -1.0, c_silv_hi, 24) # rear disc rotor (-X)
	_add_annulus_x(st_stat, front_hub, -0.020, 0.044, 0.068, -1.0, c_silv_hi, 24) # front disc rotor (-X)

	# Upper & lower chain runs at x = +0.044 m (outside chainstay yoke, inside chainring & right shoe)
	var ch_half := maxf(0.0065, 0.58 * a_m)
	var r_ring := 0.100
	var r_cass := 0.046
	var ch_top_a := Vector3(0.044, bb.y + r_ring - ch_half * 0.4, bb.z)
	var ch_top_b := Vector3(0.044, rear_hub.y + r_cass, rear_hub.z)
	var rd_pulley := rear_hub + Vector3(0.046, -0.078, 0.014)
	var ch_bot_a := Vector3(0.044, bb.y - r_ring + ch_half * 0.4, bb.z)
	var ch_bot_b := Vector3(0.044, rd_pulley.y - 0.008, rd_pulley.z)
	_add_box_seg(st_stat, ch_top_a, ch_top_b, Vector3.UP, ch_half, 0.002, c_alloy)
	_add_box_seg(st_stat, ch_bot_a, ch_bot_b, Vector3.UP, ch_half, 0.002, c_alloy)

	# Compact rear derailleur cage & silver lower jockey wheel below rear dropout
	var rd_top := rear_hub + Vector3(0.050, -0.018, 0.004)
	var rd_bot := rear_hub + Vector3(0.050, -0.078, 0.014)
	_add_box_seg(st_stat, rd_top, rd_bot, Vector3(0, 0, 1), maxf(0.013, 0.75 * a_m), 0.004, c_dark)
	_add_annulus_x(st_stat, rd_bot + Vector3(0.004, 0, 0), 0.0, 0.0, maxf(0.015, 0.85 * a_m), 1.0, c_silv_hi, 12)

	root.add_child(_make_mi(st_stat.commit(), mat, "SpriteDriveStatic"))

	# --- Spinning crankset pivot at bb_pos (turns around X by -target._cd) ---
	var crank_piv := Node3D.new()
	crank_piv.name = "SpriteDriveCrank"
	crank_piv.position = bb
	root.add_child(crank_piv)

	var st_cr := SurfaceTool.new()
	st_cr.begin(Mesh.PRIMITIVE_TRIANGLES)

	# 1. Outer chainring at x = +0.047 m: bright silver teeth ring + dark anodised band + 5 radial spider arms
	var x_ring := 0.047
	_add_annulus_x(st_cr, Vector3.ZERO, x_ring, 0.090, 0.106, 1.0, c_silv_hi, 32)
	_add_annulus_x(st_cr, Vector3.ZERO, x_ring - 0.001, 0.090, 0.106, -1.0, c_silv_hi, 32)
	_add_annulus_x(st_cr, Vector3.ZERO, x_ring + 0.0005, 0.070, 0.091, 1.0, c_dark, 32)
	_add_annulus_x(st_cr, Vector3.ZERO, x_ring - 0.0015, 0.070, 0.091, -1.0, c_dark, 32)
	# Inner chainring edge glimpse
	_add_annulus_x(st_cr, Vector3.ZERO, x_ring - 0.005, 0.056, 0.068, 1.0, c_alloy, 24)
	# Center spider boss + 5 distinct radial spider arms (leaving 5 see-through window cutouts!)
	_add_annulus_x(st_cr, Vector3.ZERO, x_ring + 0.001, 0.0, 0.025, 1.0, c_dark, 18)
	var arm_hw := maxf(0.010, 0.62 * a_m)
	for i in 5:
		var th := TAU * float(i) / 5.0
		var dir := Vector3(0.0, cos(th), -sin(th))
		var perp := Vector3(0.0, sin(th), cos(th))
		_add_box_seg(st_cr, Vector3(x_ring + 0.001, 0, 0) + dir * 0.020,
			Vector3(x_ring + 0.001, 0, 0) + dir * 0.075, perp, arm_hw, 0.002, c_dark)

	# 2. Right (+X, angle 0 = +Y) and Left (-X, angle PI = -Y) crank arms
	var cr_hw := maxf(0.014, 0.78 * a_m)
	# Drive-side crank arm (+X = +0.055 m): alloy body + bright silver highlight spine + silver BB cap
	_add_box_seg(st_cr, Vector3(0.055, -0.016, 0.0), Vector3(0.055, crank_len + 0.010, 0.0),
		Vector3(0, 0, 1), cr_hw, 0.003, c_alloy)
	_add_box_seg(st_cr, Vector3(0.059, 0.018, 0.0), Vector3(0.059, crank_len - 0.012, 0.0),
		Vector3(0, 0, 1), maxf(0.006, 0.38 * a_m), 0.0015, c_silv_hi)
	_add_annulus_x(st_cr, Vector3.ZERO, 0.060, 0.0, maxf(0.016, 0.85 * a_m), 1.0, c_silv_hi, 14)

	# Non-drive-side crank arm (-X = -0.055 m, opposite direction -Y)
	_add_box_seg(st_cr, Vector3(-0.055, 0.016, 0.0), Vector3(-0.055, -(crank_len + 0.010), 0.0),
		Vector3(0, 0, 1), cr_hw, 0.003, c_alloy)
	_add_annulus_x(st_cr, Vector3.ZERO, -0.060, 0.0, maxf(0.016, 0.85 * a_m), -1.0, c_silv_hi, 14)

	crank_piv.add_child(_make_mi(st_cr.commit(), mat, "SpriteDriveCrankMesh"))

	# Level pedal platforms at the crank tips
	var ped_r := Node3D.new()
	ped_r.position = Vector3(pedal_x * 0.78, crank_len, 0.0)
	crank_piv.add_child(ped_r)
	var ped_l := Node3D.new()
	ped_l.position = Vector3(-pedal_x * 0.78, -crank_len, 0.0)
	crank_piv.add_child(ped_l)
	for ped in [ped_r, ped_l]:
		var st_p := SurfaceTool.new()
		st_p.begin(Mesh.PRIMITIVE_TRIANGLES)
		_add_box_seg(st_p, Vector3(0, -0.004, -0.032), Vector3(0, -0.004, 0.032),
			Vector3.UP, maxf(0.008, 0.48 * a_m), 0.022, c_dark)
		ped.add_child(_make_mi(st_p.commit(), mat, "SpritePedal"))

	return {"root": root, "crank": crank_piv, "ped_r": ped_r, "ped_l": ped_l, "art": art}
