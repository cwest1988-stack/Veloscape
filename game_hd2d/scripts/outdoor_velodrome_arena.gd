extends Node3D
## 500m Outdoor Concrete Park Velodrome (open-air HD-2D velodrome inspired by Herne Hill & classic 500m tracks).
## Shared exact oval math with worlds/velodrome-outdoor-500m/route.zf32.

const PixelFont := preload("res://scripts/pixel_font.gd")

const TRACK_LEN := 500.0
const STRAIGHT_LEN := 100.0
const HALF_STRAIGHT := STRAIGHT_LEN * 0.5            # 50.0 m
const TURN_ARC := (TRACK_LEN - 2.0 * STRAIGHT_LEN) * 0.5  # 150.0 m per turn
const BANK_MIN := deg_to_rad(8.0)                    # Straights banking (8 deg)
const BANK_MAX := deg_to_rad(30.0)                   # Sweeping outdoor concrete turns (30 deg)
const R_DATUM := TURN_ARC / PI                       # 47.7464829 m (exact 500.000 m at black datum line)
const R_INNER := R_DATUM - 0.20 * cos(BANK_MAX)      # 47.5732778 m inner edge
const TRACK_WIDTH := 8.5                             # Wide 8.5 m outdoor concrete track
const APRON_WIDTH := 2.0                             # Blue Cote d'Azur apron
const APRON_TOP_Y := 0.18
const RIDE_W := 0.55                                 # Riding line (between black 0.20m & red 0.85m)

const SEGMENTS := 360
const TRACK_SUB := 6

var _built := false
var _sb_tex: ImageTexture = null
var _sb_key := ""
var _lamps: Array = []                   # Stadium floodlights (read by sprite_rider._local_light at night!)
var _flood_lamp_mat: StandardMaterial3D = null
var _club_win_mat: StandardMaterial3D = null
var _night_k := 0.0


# --------------------------------------------------------------------------- exact 500m track math
static func _smoothstep(e0: float, e1: float, x: float) -> float:
	var t: float = clampf((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func bank_angle_at(s: float) -> float:
	var u: float = fposmod(s, TRACK_LEN)
	var t1_s: float = HALF_STRAIGHT
	var t1_e: float = HALF_STRAIGHT + TURN_ARC
	var t2_s: float = t1_e + STRAIGHT_LEN
	var t2_e: float = t2_s + TURN_ARC
	var d_in: float = 0.0
	if u < (t1_e + t2_s) * 0.5:
		d_in = minf(u - t1_s, t1_e - u)
	else:
		var ds: float = u - t2_s
		var de: float = t2_e - u
		if u < t1_s:
			de = (t2_e - TRACK_LEN) - u
		d_in = minf(ds, de)
	return lerpf(BANK_MIN, BANK_MAX, _smoothstep(-22.0, 22.0, d_in))


static func inner_frame_at(s: float) -> Dictionary:
	var u: float = fposmod(s, TRACK_LEN)
	var t1_s: float = HALF_STRAIGHT
	var t1_e: float = HALF_STRAIGHT + TURN_ARC
	var t2_s: float = t1_e + STRAIGHT_LEN
	var t2_e: float = t2_s + TURN_ARC
	if u < t1_s:
		return {"p": Vector2(u, R_INNER), "t": Vector2(1.0, 0.0), "n": Vector2(0.0, 1.0)}
	elif u < t1_e:
		var a: float = (u - t1_s) / TURN_ARC * PI
		var sa: float = sin(a)
		var ca: float = cos(a)
		return {
			"p": Vector2(HALF_STRAIGHT + R_INNER * sa, R_INNER * ca),
			"t": Vector2(ca, -sa),
			"n": Vector2(sa, ca),
		}
	elif u < t2_s:
		return {"p": Vector2(HALF_STRAIGHT - (u - t1_e), -R_INNER), "t": Vector2(-1.0, 0.0), "n": Vector2(0.0, -1.0)}
	elif u < t2_e:
		var a: float = (u - t2_s) / TURN_ARC * PI
		var sa: float = sin(a)
		var ca: float = cos(a)
		return {
			"p": Vector2(-HALF_STRAIGHT - R_INNER * sa, -R_INNER * ca),
			"t": Vector2(-ca, sa),
			"n": Vector2(-sa, -ca),
		}
	else:
		return {"p": Vector2(-HALF_STRAIGHT + (u - t2_e), R_INNER), "t": Vector2(1.0, 0.0), "n": Vector2(0.0, 1.0)}


static func surface_point(s: float, w: float) -> Vector3:
	var fr: Dictionary = inner_frame_at(s)
	var p: Vector2 = fr["p"]
	var n: Vector2 = fr["n"]
	if w >= 0.0:
		var b: float = bank_angle_at(s)
		var horiz: float = w * cos(b)
		var y: float = APRON_TOP_Y + w * sin(b)
		return Vector3(p.x + n.x * horiz, y, p.y + n.y * horiz)
	else:
		var t: float = clampf((w + APRON_WIDTH) / APRON_WIDTH, 0.0, 1.0)
		return Vector3(p.x + n.x * w, APRON_TOP_Y * t, p.y + n.y * w)


static func surface_normal(s: float) -> Vector3:
	var fr: Dictionary = inner_frame_at(s)
	var n: Vector2 = fr["n"]
	var b: float = bank_angle_at(s)
	return Vector3(-n.x * sin(b), cos(b), -n.y * sin(b)).normalized()


static func rider_pose_at(s: float, w: float = RIDE_W) -> Dictionary:
	var pos: Vector3 = surface_point(s, w)
	var p_next: Vector3 = surface_point(s + 0.45, w)
	var p_prev: Vector3 = surface_point(s - 0.45, w)
	var fwd: Vector3 = (p_next - p_prev).normalized()
	var flat: Vector3 = Vector3(fwd.x, 0.0, fwd.z).normalized()
	var up: Vector3 = surface_normal(s)
	var bank: float = bank_angle_at(s)
	return {"pos": pos, "fwd": fwd, "flat": flat, "up": up, "bank": bank}


# --------------------------------------------------------------------------- build
func build() -> void:
	if _built:
		return
	_built = true
	_build_park_ground_and_infield()
	_build_apron_and_concrete_track()
	_build_track_cross_lines()
	_build_outer_barriers_and_embankments()
	_build_grandstand_and_clubhouse()
	_build_floodlight_towers()
	_build_infield_scoreboard_and_props()
	_build_park_trees()


# --------------------------------------------------------------------------- pixel-art textures
func _make_nearest_mat(img: Image, roughness := 0.72, metallic := 0.0, uv_scale := Vector3.ONE, cull_off := false) -> StandardMaterial3D:
	var tex := ImageTexture.create_from_image(img)
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	m.roughness = roughness
	m.metallic = metallic
	m.uv1_scale = uv_scale
	if cull_off:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _concrete_track_image() -> Image:
	# 256 (across 8.5 m width) x 256 (along 10 m repeat) weathered outdoor pale concrete + crisp UCI lines
	var w := 256
	var h := 256
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 19480807
	var slab_v: Array[float] = []
	for i in 16:
		slab_v.append(rng.randf_range(-0.025, 0.025))

	for y in h:
		var slab_i: int = (y / 32) % 16
		var is_transverse_joint: bool = (y % 64) == 0
		for x in w:
			var u: float = float(x) / float(w)
			var wm: float = u * TRACK_WIDTH
			var col: Color
			if absf(wm - 0.20) <= 0.036:
				col = Color(0.08, 0.09, 0.11) # Black datum line
			elif absf(wm - 0.85) <= 0.036:
				col = Color(0.84, 0.14, 0.14) # Red sprinter's line
			elif absf(wm - 2.45) <= 0.058:
				col = Color(0.12, 0.44, 0.86) # Blue stayer's line
			else:
				var base := Color(0.76, 0.77, 0.75)
				var grain: float = rng.randf_range(-0.022, 0.022)
				# Subtle darker rubber-wear band along riding line (0.35..1.6 m)
				var wear: float = -0.045 * exp(-pow((wm - 0.95) / 0.85, 2.0))
				var long_seam: bool = (x % 64) == 0
				var k: float = 1.0 + slab_v[slab_i] + grain + wear
				if is_transverse_joint or long_seam:
					k *= 0.84
				col = Color(clampf(base.r * k, 0.0, 1.0), clampf(base.g * k, 0.0, 1.0), clampf(base.b * k, 0.0, 1.0))
			img.set_pixel(x, y, col)
	img.generate_mipmaps()
	return img


func _grass_infield_image() -> Image:
	# 512 x 512 classic British mowed-stripes park grass infield + clean white pitch markings
	var w := 512
	var h := 512
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 50011
	var cx: float = w * 0.5
	var cy: float = h * 0.5
	for y in h:
		for x in w:
			var stripe: int = (x / 24) % 2
			var base := Color(0.25, 0.48, 0.23) if stripe == 0 else Color(0.29, 0.53, 0.26)
			var n: float = rng.randf_range(-0.022, 0.022)
			var col := Color(clampf(base.r + n, 0.0, 1.0), clampf(base.g + n, 0.0, 1.0), clampf(base.b + n, 0.0, 1.0))
			var dx: float = (float(x) - cx) / (w * 0.5)
			var dy: float = (float(y) - cy) / (h * 0.5)
			var rr: float = Vector2(dx * 1.45, dy).length()
			if absf(rr - 0.22) < 0.008 or (absf(dx) < 0.004 and absf(dy) < 0.62):
				col = Color(0.86, 0.90, 0.84)
			elif (absf(absf(dx) - 0.56) < 0.005 and absf(dy) < 0.52) or (absf(absf(dy) - 0.52) < 0.005 and absf(dx) < 0.56):
				col = Color(0.86, 0.90, 0.84)
			img.set_pixel(x, y, col)
	img.generate_mipmaps()
	return img


func _park_turf_image() -> Image:
	var w := 128
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 8080
	for y in h:
		for x in w:
			var patch: float = sin(float(x) * 0.14) * cos(float(y) * 0.14) * 0.035
			var n: float = rng.randf_range(-0.028, 0.028) + patch
			var base := Color(0.28, 0.46, 0.24)
			img.set_pixel(x, y, Color(clampf(base.r + n, 0.0, 1.0), clampf(base.g + n, 0.0, 1.0), clampf(base.b + n, 0.0, 1.0)))
	img.generate_mipmaps()
	return img


func _dasher_board_image() -> Image:
	# 512 x 64 heritage British Racing Green + gold/white outdoor velodrome perimeter boards
	var w := 512
	var h := 64
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color8(18, 52, 38))
	for x in w:
		for y in range(0, 4):
			img.set_pixel(x, y, Color8(242, 245, 242))
		for y in range(58, 64):
			img.set_pixel(x, y, Color8(28, 40, 34))
	var uci := [
		Color8(24, 134, 218), Color8(216, 40, 40), Color8(22, 24, 28),
		Color8(240, 194, 34), Color8(38, 166, 74),
	]
	for band in 5:
		var y0: int = 8 + band * 9
		for y in range(y0, y0 + 8):
			for x in range(10, 40):
				img.set_pixel(x, y, uci[band])
			for x in range(w - 40, w - 10):
				img.set_pixel(x, y, uci[band])
	_stamp_pixel_text(img, "500M OUTDOOR VELODROME  -  LONDON", 52, 17, 2, Color8(248, 250, 246))
	_stamp_pixel_text(img, "VELOSCAPE PARK  -  OPEN-AIR CONCRETE TRACK", 66, 39, 1, Color8(244, 206, 86))
	img.generate_mipmaps()
	return img


func _grandstand_seating_image() -> Image:
	var w := 256
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 194899
	var crowd := [
		Color8(210, 56, 56), Color8(48, 126, 208), Color8(240, 196, 56),
		Color8(234, 238, 242), Color8(56, 158, 86), Color8(224, 124, 48),
	]
	for row in 8:
		var y0: int = row * 16
		for y in range(y0, y0 + 16):
			var ly: int = y - y0
			for x in w:
				if (x % 64) < 6:
					img.set_pixel(x, y, Color8(168, 172, 176) if ly < 3 else Color8(102, 108, 114))
				elif ly < 4:
					img.set_pixel(x, y, Color8(58, 64, 72))
				elif ly < 11:
					img.set_pixel(x, y, Color8(146, 98, 56) if ((x % 6) > 0) else Color8(42, 34, 26))
				else:
					img.set_pixel(x, y, Color8(44, 50, 58))
		for seat in 42:
			var sx0: int = seat * 6 + 1
			if (sx0 % 64) < 7 or sx0 + 4 >= w:
				continue
			if rng.randf() < 0.36:
				var jc: Color = crowd[rng.randi_range(0, crowd.size() - 1)]
				for yy in range(y0 + 5, y0 + 12):
					for xx in range(sx0, sx0 + 4):
						img.set_pixel(xx, yy, jc)
				var skin := Color8(228, 186, 152) if rng.randf() < 0.7 else Color8(162, 114, 82)
				for yy in range(y0 + 2, y0 + 5):
					for xx in range(sx0 + 1, sx0 + 3):
						img.set_pixel(xx, yy, skin)
	img.generate_mipmaps()
	return img


func _scoreboard_default_image() -> Image:
	var w := 256
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color8(14, 20, 28))
	for x in w:
		for y in range(0, 4):
			img.set_pixel(x, y, Color8(236, 192, 54))
		for y in range(h - 4, h):
			img.set_pixel(x, y, Color8(236, 192, 54))
	_stamp_pixel_text(img, "500M OUTDOOR TRACK", 20, 22, 2, Color8(248, 250, 252))
	_stamp_pixel_text(img, "OPEN-AIR CONCRETE  -  30 DEG", 24, 52, 1, Color8(118, 220, 255))
	for y in range(74, 112):
		for x in range(14, 242):
			img.set_pixel(x, y, Color8(22, 34, 48))
	_stamp_pixel_text(img, "2 LAPS = 1.0 KM  -  UCI 500M", 30, 88, 1, Color8(246, 206, 76))
	img.generate_mipmaps()
	return img


func _stamp_pixel_text(img: Image, text: String, x0: int, y0: int, scale: int, col: Color) -> void:
	var upper := text.to_upper()
	var cx: int = x0
	var iw: int = img.get_width()
	var ih: int = img.get_height()
	for idx in upper.length():
		var ch := upper.substr(idx, 1)
		if ch == " ":
			cx += 4 * scale
			continue
		var rows: Array = PixelFont.SMALL_GLYPHS.get(ch, [])
		if rows.is_empty():
			cx += 5 * scale
			continue
		for r in rows.size():
			var line: String = str(rows[r])
			for c in line.length():
				if line.substr(c, 1) == "#":
					for dy in scale:
						for dx in scale:
							var px: int = cx + c * scale + dx
							var py: int = y0 + r * scale + dy
							if px >= 0 and px < iw and py >= 0 and py < ih:
								img.set_pixel(px, py, col)
		cx += 6 * scale


# --------------------------------------------------------------------------- 1. Parkland & Grass Infield
func _build_park_ground_and_infield() -> void:
	# Expansive lush green British park ground reaching out to the horizon
	var park := MeshInstance3D.new()
	park.name = "ParklandTurf"
	var pm := PlaneMesh.new()
	pm.size = Vector2(1200.0, 1200.0)
	park.mesh = pm
	park.position = Vector3(0.0, -0.05, 0.0)
	park.material_override = _make_nearest_mat(_park_turf_image(), 0.92, 0.0, Vector3(48.0, 48.0, 1.0), false)
	add_child(park)

	# Mowed-stripes green grass infield inside the 500m oval
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var center := Vector3(0.0, 0.0, 0.0)
	var max_x: float = HALF_STRAIGHT + R_INNER
	var max_z: float = R_INNER
	for i in SEGMENTS:
		var s0: float = TRACK_LEN * float(i) / float(SEGMENTS)
		var s1: float = TRACK_LEN * float(i + 1) / float(SEGMENTS)
		var fr0: Dictionary = inner_frame_at(s0)
		var fr1: Dictionary = inner_frame_at(s1)
		var p0_2d: Vector2 = (fr0["p"] as Vector2) - (fr0["n"] as Vector2) * APRON_WIDTH
		var p1_2d: Vector2 = (fr1["p"] as Vector2) - (fr1["n"] as Vector2) * APRON_WIDTH
		var p0 := Vector3(p0_2d.x, 0.0, p0_2d.y)
		var p1 := Vector3(p1_2d.x, 0.0, p1_2d.y)
		var uv0 := Vector2(0.5 + p0.x / (max_x * 2.0), 0.5 + p0.z / (max_z * 2.0))
		var uv1 := Vector2(0.5 + p1.x / (max_x * 2.0), 0.5 + p1.z / (max_z * 2.0))
		st.set_normal(Vector3.UP); st.set_uv(Vector2(0.5, 0.5)); st.add_vertex(center)
		st.set_normal(Vector3.UP); st.set_uv(uv1); st.add_vertex(p1)
		st.set_normal(Vector3.UP); st.set_uv(uv0); st.add_vertex(p0)
	var mi := MeshInstance3D.new()
	mi.name = "GrassInfield"
	mi.mesh = st.commit()
	mi.material_override = _make_nearest_mat(_grass_infield_image(), 0.88, 0.0, Vector3.ONE, true)
	add_child(mi)


# --------------------------------------------------------------------------- 2. Blue Apron + 500m Banked Concrete Surface
func _build_apron_and_concrete_track() -> void:
	# Blue Cote d'Azur apron (-APRON_WIDTH .. 0.0)
	var st_a := SurfaceTool.new()
	st_a.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SEGMENTS:
		var s0: float = TRACK_LEN * float(i) / float(SEGMENTS)
		var s1: float = TRACK_LEN * float(i + 1) / float(SEGMENTS)
		var a0: Vector3 = surface_point(s0, -APRON_WIDTH)
		var b0: Vector3 = surface_point(s0, 0.0)
		var a1: Vector3 = surface_point(s1, -APRON_WIDTH)
		var b1: Vector3 = surface_point(s1, 0.0)
		_add_quad_smooth(st_a, a0, b0, b1, a1, Vector2(0.0, s0 / 10.0), Vector2(1.0, s0 / 10.0), Vector2(1.0, s1 / 10.0), Vector2(0.0, s1 / 10.0), Vector3.UP)
	st_a.generate_normals()
	var mi_a := MeshInstance3D.new()
	mi_a.name = "OutdoorCoteDAzur"
	mi_a.mesh = st_a.commit()
	var amat := StandardMaterial3D.new()
	amat.albedo_color = Color(0.22, 0.56, 0.88)
	amat.roughness = 0.65
	amat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi_a.material_override = amat
	add_child(mi_a)

	# White concrete inner curb
	var st_c := SurfaceTool.new()
	st_c.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SEGMENTS:
		var s0: float = TRACK_LEN * float(i) / float(SEGMENTS)
		var s1: float = TRACK_LEN * float(i + 1) / float(SEGMENTS)
		var a0: Vector3 = surface_point(s0, -APRON_WIDTH - 0.22) + Vector3(0.0, 0.02, 0.0)
		var b0: Vector3 = surface_point(s0, -APRON_WIDTH + 0.04) + Vector3(0.0, 0.02, 0.0)
		var a1: Vector3 = surface_point(s1, -APRON_WIDTH - 0.22) + Vector3(0.0, 0.02, 0.0)
		var b1: Vector3 = surface_point(s1, -APRON_WIDTH + 0.04) + Vector3(0.0, 0.02, 0.0)
		_add_quad_smooth(st_c, a0, b0, b1, a1, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN, Vector3.UP)
	var mi_c := MeshInstance3D.new()
	mi_c.mesh = st_c.commit()
	var cmat := StandardMaterial3D.new()
	cmat.albedo_color = Color(0.92, 0.93, 0.92)
	cmat.roughness = 0.72
	cmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi_c.material_override = cmat
	add_child(mi_c)

	# 500m Banked Concrete Racing Surface (0.0 .. TRACK_WIDTH)
	var st_t := SurfaceTool.new()
	st_t.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v_repeat: float = 10.0
	for i in SEGMENTS:
		var s0: float = TRACK_LEN * float(i) / float(SEGMENTS)
		var s1: float = TRACK_LEN * float(i + 1) / float(SEGMENTS)
		var n0: Vector3 = surface_normal(s0)
		var n1: Vector3 = surface_normal(s1)
		var v0: float = s0 / v_repeat
		var v1: float = s1 / v_repeat
		for j in TRACK_SUB:
			var u0: float = float(j) / float(TRACK_SUB)
			var u1: float = float(j + 1) / float(TRACK_SUB)
			var p00: Vector3 = surface_point(s0, u0 * TRACK_WIDTH)
			var p10: Vector3 = surface_point(s0, u1 * TRACK_WIDTH)
			var p11: Vector3 = surface_point(s1, u1 * TRACK_WIDTH)
			var p01: Vector3 = surface_point(s1, u0 * TRACK_WIDTH)
			_add_quad_normals(st_t, p00, p01, p11, p10,
				Vector2(u0, v0), Vector2(u0, v1), Vector2(u1, v1), Vector2(u1, v0),
				n0, n1, n1, n0)
	var mi_t := MeshInstance3D.new()
	mi_t.name = "ConcreteTrack500m"
	mi_t.mesh = st_t.commit()
	mi_t.material_override = _make_nearest_mat(_concrete_track_image(), 0.72, 0.0, Vector3.ONE, true)
	add_child(mi_t)


func _build_track_cross_lines() -> void:
	# Start / Finish line (s = 0)
	_add_cross_band(0.0, 0.80, Color(0.96, 0.96, 0.96), 0.012)
	_add_cross_band(0.0, 0.16, Color(0.08, 0.08, 0.10), 0.018)
	# Pursuit opposite line (s = 250 m)
	_add_cross_band(250.0, 0.26, Color(0.86, 0.15, 0.15), 0.014)
	# 200 m Sprint line (200 m before finish = s = 300 m)
	_add_cross_band(300.0, 0.24, Color(0.95, 0.96, 0.97), 0.014)


func _add_cross_band(s_center: float, width_m: float, col: Color, lift: float) -> void:
	var hl: float = width_m * 0.5
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var s0: float = s_center - hl
	var s1: float = s_center + hl
	var n0: Vector3 = surface_normal(s0)
	var n1: Vector3 = surface_normal(s1)
	for j in TRACK_SUB:
		var u0: float = float(j) / float(TRACK_SUB)
		var u1: float = float(j + 1) / float(TRACK_SUB)
		var p00: Vector3 = surface_point(s0, u0 * TRACK_WIDTH) + n0 * lift
		var p10: Vector3 = surface_point(s0, u1 * TRACK_WIDTH) + n0 * lift
		var p11: Vector3 = surface_point(s1, u1 * TRACK_WIDTH) + n1 * lift
		var p01: Vector3 = surface_point(s1, u0 * TRACK_WIDTH) + n1 * lift
		_add_quad_normals(st, p00, p10, p11, p01, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN, n0, n0, n1, n1)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.62
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	add_child(mi)


# --------------------------------------------------------------------------- 3. Outer Dasher Boards, Guardrail, Skirt & Grassy Spectator Embankments
func _build_outer_barriers_and_embankments() -> void:
	var board_h: float = 0.95
	var rail_h: float = 0.42

	var st_board := SurfaceTool.new()
	st_board.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_rail := SurfaceTool.new()
	st_rail.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_skirt := SurfaceTool.new()
	st_skirt.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_bank := SurfaceTool.new()
	st_bank.begin(Mesh.PRIMITIVE_TRIANGLES)

	for i in SEGMENTS:
		var s0: float = TRACK_LEN * float(i) / float(SEGMENTS)
		var s1: float = TRACK_LEN * float(i + 1) / float(SEGMENTS)
		var fr0: Dictionary = inner_frame_at(s0)
		var fr1: Dictionary = inner_frame_at(s1)
		var n0_2: Vector2 = fr0["n"]
		var n1_2: Vector2 = fr1["n"]
		var n0 := Vector3(n0_2.x, 0.0, n0_2.y)
		var n1 := Vector3(n1_2.x, 0.0, n1_2.y)

		var o0: Vector3 = surface_point(s0, TRACK_WIDTH)
		var o1: Vector3 = surface_point(s1, TRACK_WIDTH)
		var t0 := o0 + Vector3(0.0, board_h, 0.0)
		var t1 := o1 + Vector3(0.0, board_h, 0.0)

		# Readable left-to-right from inside the track!
		var u0: float = -s0 / 16.0
		var u1: float = -s1 / 16.0
		_add_quad_normals(st_board, o0, t0, t1, o1,
			Vector2(u0, 1.0), Vector2(u0, 0.0), Vector2(u1, 0.0), Vector2(u1, 1.0),
			-n0, -n0, -n1, -n1)

		# Steel top guardrail bar
		var r0 := t0 + Vector3(0.0, rail_h, 0.0)
		var r1 := t1 + Vector3(0.0, rail_h, 0.0)
		_add_quad_smooth(st_rail, r0, r0 + Vector3(0.0, 0.08, 0.0), r1 + Vector3(0.0, 0.08, 0.0), r1,
			Vector2.ZERO, Vector2.UP, Vector2.ONE, Vector2.RIGHT, -n0)

		# Concrete outer track retaining skirt down to park turf
		_add_quad_smooth(st_skirt, Vector3(o0.x, 0.0, o0.z), o0, o1, Vector3(o1.x, 0.0, o1.z),
			Vector2.ZERO, Vector2.UP, Vector2.ONE, Vector2.RIGHT, n0)

		# Sweeping green grassy spectator embankment sloping gently outward behind the track!
		var eb_top0 := Vector3(o0.x, o0.y - 0.15, o0.z) + n0 * 0.4
		var eb_top1 := Vector3(o1.x, o1.y - 0.15, o1.z) + n1 * 0.4
		var eb_mid0 := Vector3(o0.x, maxf(o0.y + 1.8, 3.6), o0.z) + n0 * 9.5
		var eb_mid1 := Vector3(o1.x, maxf(o1.y + 1.8, 3.6), o1.z) + n1 * 9.5
		var eb_out0 := Vector3(o0.x, -0.05, o0.z) + n0 * 24.0
		var eb_out1 := Vector3(o1.x, -0.05, o1.z) + n1 * 24.0
		_add_quad_smooth(st_bank, eb_top0, eb_mid0, eb_mid1, eb_top1,
			Vector2(s0 / 12.0, 0.0), Vector2(s0 / 12.0, 1.0), Vector2(s1 / 12.0, 1.0), Vector2(s1 / 12.0, 0.0), Vector3.UP)
		_add_quad_smooth(st_bank, eb_mid0, eb_out0, eb_out1, eb_mid1,
			Vector2(s0 / 12.0, 1.0), Vector2(s0 / 12.0, 2.4), Vector2(s1 / 12.0, 2.4), Vector2(s1 / 12.0, 1.0), Vector3.UP)

	var mi_board := MeshInstance3D.new()
	mi_board.name = "OutdoorDasherBoards"
	mi_board.mesh = st_board.commit()
	mi_board.material_override = _make_nearest_mat(_dasher_board_image(), 0.62, 0.04, Vector3.ONE, true)
	add_child(mi_board)

	st_rail.generate_normals()
	var mi_rail := MeshInstance3D.new()
	mi_rail.mesh = st_rail.commit()
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = Color(0.88, 0.90, 0.92)
	rmat.roughness = 0.35
	rmat.metallic = 0.55
	rmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi_rail.material_override = rmat
	add_child(mi_rail)

	# White guardrail posts every 6 segments
	for i in range(0, SEGMENTS, 6):
		var sp: Vector3 = surface_point(TRACK_LEN * float(i) / float(SEGMENTS), TRACK_WIDTH)
		var post := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.07, rail_h + 0.10, 0.07)
		post.mesh = bm
		post.material_override = rmat
		post.position = sp + Vector3(0.0, board_h + rail_h * 0.5, 0.0)
		add_child(post)

	st_skirt.generate_normals()
	var mi_sk := MeshInstance3D.new()
	mi_sk.mesh = st_skirt.commit()
	var skmat := StandardMaterial3D.new()
	skmat.albedo_color = Color(0.56, 0.58, 0.56)
	skmat.roughness = 0.88
	skmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi_sk.material_override = skmat
	add_child(mi_sk)

	st_bank.generate_normals()
	var mi_bank := MeshInstance3D.new()
	mi_bank.name = "GrassyEmbankment"
	mi_bank.mesh = st_bank.commit()
	mi_bank.material_override = _make_nearest_mat(_park_turf_image(), 0.90, 0.0, Vector3.ONE, true)
	add_child(mi_bank)


# --------------------------------------------------------------------------- 4. Heritage Covered Grandstand Pavilion & Brick Clubhouse
func _build_grandstand_and_clubhouse() -> void:
	var z_home: float = R_INNER + TRACK_WIDTH * cos(BANK_MIN) + 2.2
	var y_base: float = APRON_TOP_Y + TRACK_WIDTH * sin(BANK_MIN)

	# A. Covered Heritage Grandstand Pavilion on Home Straight (+Z)
	var gs := Node3D.new()
	gs.name = "HomeGrandstandPavilion"
	gs.position = Vector3(0.0, 0.0, z_home)
	add_child(gs)

	var stand_w: float = 72.0
	var stand_d: float = 12.0

	# Stepped seating slope facing -Z (toward track)
	var st_s := SurfaceTool.new()
	st_s.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := Vector3(-stand_w * 0.5, y_base + 0.3, 0.0)
	var b := Vector3(stand_w * 0.5, y_base + 0.3, 0.0)
	var c := Vector3(stand_w * 0.5, y_base + 7.2, stand_d)
	var d := Vector3(-stand_w * 0.5, y_base + 7.2, stand_d)
	_add_quad_smooth(st_s, a, b, c, d, Vector2(0.0, 1.0), Vector2(4.0, 1.0), Vector2(4.0, 0.0), Vector2(0.0, 0.0), Vector3(0.0, 0.85, -0.52).normalized())
	var mi_s := MeshInstance3D.new()
	mi_s.mesh = st_s.commit()
	mi_s.material_override = _make_nearest_mat(_grandstand_seating_image(), 0.80, 0.0, Vector3.ONE, true)
	gs.add_child(mi_s)

	# Warm heritage brick back wall & side walls
	var brick_mat := StandardMaterial3D.new()
	brick_mat.albedo_color = Color(0.58, 0.31, 0.24)
	brick_mat.roughness = 0.86

	var back_w := MeshInstance3D.new()
	var bwm := BoxMesh.new()
	bwm.size = Vector3(stand_w, y_base + 11.2, 0.6)
	back_w.mesh = bwm
	back_w.material_override = brick_mat
	back_w.position = Vector3(0.0, (y_base + 11.2) * 0.5, stand_d + 0.3)
	gs.add_child(back_w)

	# Cantilevered dark slate pavilion roof + white fascia trim
	var roof_mat := StandardMaterial3D.new()
	roof_mat.albedo_color = Color(0.22, 0.26, 0.32)
	roof_mat.roughness = 0.72
	var roof := MeshInstance3D.new()
	var rm := BoxMesh.new()
	rm.size = Vector3(stand_w + 3.0, 0.45, stand_d + 4.5)
	roof.mesh = rm
	roof.material_override = roof_mat
	roof.position = Vector3(0.0, y_base + 11.4, stand_d * 0.5 - 0.8)
	roof.rotation.x = deg_to_rad(-7.0)
	gs.add_child(roof)

	var col_mat := StandardMaterial3D.new()
	col_mat.albedo_color = Color(0.92, 0.94, 0.95)
	col_mat.roughness = 0.45
	for k in range(-3, 4):
		var col := MeshInstance3D.new()
		var cm := BoxMesh.new()
		cm.size = Vector3(0.32, 10.6, 0.32)
		col.mesh = cm
		col.material_override = col_mat
		col.position = Vector3(float(k) * 11.0, y_base + 5.8, 1.4)
		gs.add_child(col)

	# B. Heritage Brick Clubhouse & Cafe Pavilion on Back Straight (-Z)
	var z_back: float = -(R_INNER + TRACK_WIDTH * cos(BANK_MIN) + 5.5)
	var club := Node3D.new()
	club.name = "BackStraightClubhouse"
	club.position = Vector3(0.0, 0.0, z_back)
	add_child(club)

	var c_body := MeshInstance3D.new()
	var cbm := BoxMesh.new()
	cbm.size = Vector3(44.0, 7.6, 11.0)
	c_body.mesh = cbm
	c_body.material_override = brick_mat
	c_body.position = Vector3(0.0, 3.8, -5.5)
	club.add_child(c_body)

	var cream_mat := StandardMaterial3D.new()
	cream_mat.albedo_color = Color(0.91, 0.89, 0.82)
	cream_mat.roughness = 0.72
	var c_upper := MeshInstance3D.new()
	var cum := BoxMesh.new()
	cum.size = Vector3(44.4, 3.2, 11.4)
	c_upper.mesh = cum
	c_upper.material_override = cream_mat
	c_upper.position = Vector3(0.0, 6.2, -5.5)
	club.add_child(c_upper)

	var c_roof := MeshInstance3D.new()
	var crm := BoxMesh.new()
	crm.size = Vector3(46.8, 0.8, 14.0)
	c_roof.mesh = crm
	c_roof.material_override = roof_mat
	c_roof.position = Vector3(0.0, 8.2, -5.0)
	club.add_child(c_roof)

	# Clubhouse panoramic windows facing the track (+Z) — glow warmly at night!
	var win_mat := StandardMaterial3D.new()
	win_mat.albedo_color = Color(0.22, 0.34, 0.46)
	win_mat.roughness = 0.18
	win_mat.metallic = 0.25
	win_mat.emission_enabled = true
	win_mat.emission = Color(1.0, 0.84, 0.54)
	win_mat.emission_energy_multiplier = 0.0
	_club_win_mat = win_mat
	for i in range(-4, 5):
		var win := MeshInstance3D.new()
		var wm := BoxMesh.new()
		wm.size = Vector3(3.6, 2.0, 0.15)
		win.mesh = wm
		win.material_override = win_mat
		win.position = Vector3(float(i) * 4.6, 6.1, 0.22)
		club.add_child(win)


# --------------------------------------------------------------------------- 5. Eight Tall Outdoor Stadium Floodlight Towers (Illuminate the entire 500m track at night!)
func _build_floodlight_towers() -> void:
	var steel_mat := StandardMaterial3D.new()
	steel_mat.albedo_color = Color(0.76, 0.80, 0.84)
	steel_mat.metallic = 0.55
	steel_mat.roughness = 0.42

	var lamp_mat := StandardMaterial3D.new()
	lamp_mat.albedo_color = Color(1.0, 0.98, 0.92)
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color(1.0, 0.96, 0.88)
	lamp_mat.emission_energy_multiplier = 0.8
	_flood_lamp_mat = lamp_mat

	# 8 stadium masts ringing the 500m oval: 4 corners + 2 straights + 2 turn apexes
	var masts := [
		[Vector3(68.0, 0.0, 56.0), Vector3(52.0, 1.2, 34.0), 28.0],
		[Vector3(-68.0, 0.0, 56.0), Vector3(-52.0, 1.2, 34.0), 28.0],
		[Vector3(68.0, 0.0, -56.0), Vector3(52.0, 1.2, -34.0), 28.0],
		[Vector3(-68.0, 0.0, -56.0), Vector3(-52.0, 1.2, -34.0), 28.0],
		[Vector3(0.0, 0.0, 69.0), Vector3(0.0, 1.0, 44.0), 25.0],
		[Vector3(0.0, 0.0, -69.0), Vector3(0.0, 1.0, -44.0), 25.0],
		[Vector3(114.0, 0.0, 0.0), Vector3(92.0, 2.0, 0.0), 26.0],
		[Vector3(-114.0, 0.0, 0.0), Vector3(-92.0, 2.0, 0.0), 26.0],
	]
	for ms in masts:
		var pos: Vector3 = ms[0]
		var aim: Vector3 = ms[1]
		var h: float = float(ms[2])
		var tower := Node3D.new()
		tower.position = pos
		tower.look_at_from_position(pos, Vector3(aim.x, 0.0, aim.z), Vector3.UP)
		add_child(tower)

		var pole := MeshInstance3D.new()
		var pm := CylinderMesh.new()
		pm.top_radius = 0.26
		pm.bottom_radius = 0.62
		pm.height = h
		pole.mesh = pm
		pole.material_override = steel_mat
		pole.position = Vector3(0.0, h * 0.5, 0.0)
		tower.add_child(pole)

		var head := MeshInstance3D.new()
		var hm := BoxMesh.new()
		hm.size = Vector3(7.0, 3.2, 0.7)
		head.mesh = hm
		head.material_override = steel_mat
		head.position = Vector3(0.0, h - 0.4, -0.4)
		head.rotation.x = deg_to_rad(-26.0)
		tower.add_child(head)

		var lights := MeshInstance3D.new()
		var lm := BoxMesh.new()
		lm.size = Vector3(6.4, 2.6, 0.22)
		lights.mesh = lm
		lights.material_override = lamp_mat
		lights.position = Vector3(0.0, h - 0.6, -0.82)
		lights.rotation.x = deg_to_rad(-26.0)
		lights.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		tower.add_child(lights)

		# Directional Stadium SpotLight3D aimed right onto the banked concrete track & infield!
		var sp := SpotLight3D.new()
		sp.light_color = Color(1.0, 0.96, 0.89)
		sp.light_energy = 0.0
		sp.spot_range = 115.0
		sp.spot_angle = 62.0
		sp.spot_attenuation = 0.65
		sp.spot_angle_attenuation = 0.55
		sp.shadow_enabled = false
		sp.visible = false
		sp.position = pos + Vector3(0.0, h - 1.2, 0.0)
		sp.look_at_from_position(sp.position, aim, Vector3.UP)
		add_child(sp)
		_lamps.append(sp)

	# 8 overhead stadium OmniLight3D floodlight fill pools positioned over the concrete track oval
	# so the concrete racing lanes, blue apron, grass infield, dasher boards & rider glow evenly at night!
	var pool_pts := [
		Vector3(0.0, 20.0, 53.0),
		Vector3(0.0, 20.0, -53.0),
		Vector3(56.0, 20.0, 44.0),
		Vector3(-56.0, 20.0, 44.0),
		Vector3(56.0, 20.0, -44.0),
		Vector3(-56.0, 20.0, -44.0),
		Vector3(102.0, 20.0, 0.0),
		Vector3(-102.0, 20.0, 0.0),
	]
	for pt in pool_pts:
		var ol := OmniLight3D.new()
		ol.light_color = Color(1.0, 0.96, 0.90)
		ol.light_energy = 0.0
		ol.omni_range = 78.0
		ol.omni_attenuation = 1.15
		ol.shadow_enabled = false
		ol.visible = false
		ol.position = pt
		add_child(ol)
		_lamps.append(ol)


## Smoothly powers up all 8 stadium floodlight towers & clubhouse windows at dusk/night.
func set_night(k: float) -> void:
	_night_k = clampf(k, 0.0, 1.0)
	var on_k: float = smoothstep(0.10, 0.65, _night_k)
	if _flood_lamp_mat != null:
		_flood_lamp_mat.emission_energy_multiplier = lerpf(0.7, 5.2, on_k)
	if _club_win_mat != null:
		_club_win_mat.emission_energy_multiplier = 2.0 * on_k
	for l0 in _lamps:
		if not is_instance_valid(l0):
			continue
		var l := l0 as Light3D
		l.visible = on_k > 0.01
		if l is SpotLight3D:
			l.light_energy = 4.6 * on_k
		else:
			l.light_energy = 1.65 * on_k


# --------------------------------------------------------------------------- 6. Infield Scoreboard Tower, Judges' Box & Team Gazebos
func _build_infield_scoreboard_and_props() -> void:
	var dark_mat := StandardMaterial3D.new()
	dark_mat.albedo_color = Color(0.14, 0.18, 0.24)
	dark_mat.roughness = 0.65

	var white_mat := StandardMaterial3D.new()
	white_mat.albedo_color = Color(0.94, 0.95, 0.95)
	white_mat.roughness = 0.55

	# Trackside Live LED Workout Scoreboard Tower in the infield near Home Straight
	var sb := Node3D.new()
	sb.name = "OutdoorScoreboardTower"
	sb.position = Vector3(14.0, 0.0, R_INNER - 11.0)
	add_child(sb)

	for lx in [-3.4, 3.4]:
		var leg := MeshInstance3D.new()
		var lm := BoxMesh.new()
		lm.size = Vector3(0.38, 6.2, 0.38)
		leg.mesh = lm
		leg.material_override = dark_mat
		leg.position = Vector3(lx, 3.1, 0.0)
		sb.add_child(leg)

	var frame := MeshInstance3D.new()
	var fm := BoxMesh.new()
	fm.size = Vector3(9.4, 4.6, 0.65)
	frame.mesh = fm
	frame.material_override = dark_mat
	frame.position = Vector3(0.0, 6.2, 0.0)
	sb.add_child(frame)

	var tex := ImageTexture.create_from_image(_scoreboard_default_image())
	_sb_tex = tex
	var smat := StandardMaterial3D.new()
	smat.albedo_texture = tex
	smat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	smat.emission_enabled = true
	smat.emission_texture = tex
	smat.emission_energy_multiplier = 1.05
	smat.roughness = 0.28

	# Double-sided LED screen (readable from both Home Straight and Back Straight!)
	for face_spec in [[Vector3(0.0, 6.2, 0.36), 0.0], [Vector3(0.0, 6.2, -0.36), PI]]:
		var q := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(8.8, 4.1)
		q.mesh = qm
		q.material_override = smat
		q.position = face_spec[0]
		q.rotation.y = float(face_spec[1])
		q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sb.add_child(q)

	# Finish-line Judges' Timing Cabin at s = 0
	var cabin := MeshInstance3D.new()
	var cm := BoxMesh.new()
	cm.size = Vector3(4.8, 2.6, 2.8)
	cabin.mesh = cm
	cabin.material_override = white_mat
	cabin.position = Vector3(0.0, 1.3, R_INNER - 6.8)
	add_child(cabin)

	var cab_roof := MeshInstance3D.new()
	var crm := BoxMesh.new()
	crm.size = Vector3(5.4, 0.32, 3.4)
	cab_roof.mesh = crm
	cab_roof.material_override = dark_mat
	cab_roof.position = Vector3(0.0, 2.76, R_INNER - 6.8)
	add_child(cab_roof)

	# Colorful Club Warm-up Gazebos scattered on the lush green infield
	var gazebos := [
		[Vector3(-26.0, 0.0, 26.0), Color(0.14, 0.42, 0.78)],
		[Vector3(-18.0, 0.0, 26.0), Color(0.80, 0.18, 0.18)],
		[Vector3(28.0, 0.0, -24.0), Color(0.18, 0.56, 0.34)],
		[Vector3(-24.0, 0.0, -24.0), Color(0.86, 0.64, 0.16)],
	]
	for gz in gazebos:
		var gp: Vector3 = gz[0]
		var gc: Color = gz[1]
		var gmat := StandardMaterial3D.new()
		gmat.albedo_color = gc
		gmat.roughness = 0.65
		var top := MeshInstance3D.new()
		var tm := BoxMesh.new()
		tm.size = Vector3(4.2, 0.35, 4.2)
		top.mesh = tm
		top.material_override = gmat
		top.position = gp + Vector3(0.0, 2.6, 0.0)
		add_child(top)
		for px in [-1.9, 1.9]:
			for pz in [-1.9, 1.9]:
				var post := MeshInstance3D.new()
				var pm := BoxMesh.new()
				pm.size = Vector3(0.12, 2.6, 0.12)
				post.mesh = pm
				post.material_override = white_mat
				post.position = gp + Vector3(px, 1.3, pz)
				add_child(post)


# --------------------------------------------------------------------------- 7. Ring of Lush HD-2D Park Trees Surrounding the Velodrome
func _build_park_trees() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026500
	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.32, 0.23, 0.16)
	trunk_mat.roughness = 0.90

	var leaf_mats: Array[StandardMaterial3D] = []
	for c in [
		Color(0.20, 0.44, 0.20),
		Color(0.25, 0.50, 0.22),
		Color(0.16, 0.38, 0.19),
		Color(0.32, 0.52, 0.24),
	]:
		var lm := StandardMaterial3D.new()
		lm.albedo_color = c
		lm.roughness = 0.85
		leaf_mats.append(lm)

	# Place 110 lush park trees in two scenic rings outside the embankment & pavilions
	for ring in 2:
		var count: int = 50 if ring == 0 else 64
		var rad_pad: float = 28.0 if ring == 0 else 48.0
		for i in count:
			var ang: float = TAU * (float(i) + rng.randf_range(-0.3, 0.3)) / float(count)
			var rx: float = HALF_STRAIGHT + R_INNER + TRACK_WIDTH + rad_pad + rng.randf_range(-5.0, 9.0)
			var rz: float = R_INNER + TRACK_WIDTH + rad_pad + rng.randf_range(-5.0, 9.0)
			var tx: float = cos(ang) * rx
			var tz: float = sin(ang) * rz
			# Keep clear of grandstand & clubhouse roofs
			if absf(tx) < 42.0 and tz > 50.0 and tz < 76.0:
				continue
			if absf(tx) < 28.0 and tz < -50.0 and tz > -76.0:
				continue
			var h_scale: float = rng.randf_range(0.85, 1.55)
			var lm: StandardMaterial3D = leaf_mats[rng.randi_range(0, leaf_mats.size() - 1)]

			var trunk := MeshInstance3D.new()
			var trm := CylinderMesh.new()
			trm.top_radius = 0.25 * h_scale
			trm.bottom_radius = 0.42 * h_scale
			trm.height = 4.6 * h_scale
			trunk.mesh = trm
			trunk.material_override = trunk_mat
			trunk.position = Vector3(tx, 2.3 * h_scale, tz)
			add_child(trunk)

			# Chunky stylized 2-tier canopy (reads crisply in HD-2D!)
			var c1 := MeshInstance3D.new()
			var s1 := SphereMesh.new()
			s1.radial_segments = 8
			s1.rings = 5
			s1.radius = 3.4 * h_scale
			s1.height = 5.2 * h_scale
			c1.mesh = s1
			c1.material_override = lm
			c1.position = Vector3(tx, 6.4 * h_scale, tz)
			add_child(c1)

			var c2 := MeshInstance3D.new()
			var s2 := SphereMesh.new()
			s2.radial_segments = 8
			s2.rings = 4
			s2.radius = 2.4 * h_scale
			s2.height = 3.8 * h_scale
			c2.mesh = s2
			c2.material_override = lm
			c2.position = Vector3(tx + rng.randf_range(-0.9, 0.9), 8.6 * h_scale, tz + rng.randf_range(-0.9, 0.9))
			add_child(c2)


# --------------------------------------------------------------------------- live workout scoreboard update
func set_workout_display(wk_name: String, step_label: String, target_w: float, rem_s: float, live_w: float, active: bool) -> void:
	if _sb_tex == null:
		return
	var sec: int = int(floorf(maxf(rem_s, 0.0)))
	var key := "%s|%s|%d|%d|%d|%d" % [wk_name, step_label, int(round(target_w)), sec, int(round(live_w)), int(active)]
	if key == _sb_key:
		return
	_sb_key = key
	if not active:
		_sb_tex.update(_scoreboard_default_image())
		return
	var w := 256
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color8(14, 20, 28))
	for x in w:
		for y in range(0, 4):
			img.set_pixel(x, y, Color8(236, 192, 54))
		for y in range(h - 4, h):
			img.set_pixel(x, y, Color8(236, 192, 54))
	_stamp_pixel_text(img, wk_name.to_upper().left(18), 14, 16, 2, Color8(246, 206, 76))
	var mm: int = sec / 60
	var ss: int = sec % 60
	_stamp_pixel_text(img, "%s  %02d:%02d" % [step_label.to_upper().left(14), mm, ss], 14, 42, 2, Color8(118, 220, 255))
	for y in range(68, 114):
		for x in range(12, 244):
			img.set_pixel(x, y, Color8(22, 34, 48))
	var erg_txt := ("ERG %dW" % int(round(target_w))) if target_w >= 0.0 else "FREE RIDE"
	_stamp_pixel_text(img, erg_txt, 18, 82, 2, Color8(88, 232, 136))
	_stamp_pixel_text(img, "%dW" % int(round(live_w)), 162, 82, 2, Color8(248, 250, 252))
	img.generate_mipmaps()
	_sb_tex.update(img)


# --------------------------------------------------------------------------- mesh helpers
func _add_quad_smooth(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3,
		uva: Vector2, uvb: Vector2, uvc: Vector2, uvd: Vector2, n: Vector3) -> void:
	_add_quad_normals(st, a, b, c, d, uva, uvb, uvc, uvd, n, n, n, n)


func _add_quad_normals(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3,
		uva: Vector2, uvb: Vector2, uvc: Vector2, uvd: Vector2,
		na: Vector3, nb: Vector3, nc: Vector3, nd: Vector3) -> void:
	st.set_normal(na); st.set_uv(uva); st.add_vertex(a)
	st.set_normal(nb); st.set_uv(uvb); st.add_vertex(b)
	st.set_normal(nc); st.set_uv(uvc); st.add_vertex(c)
	st.set_normal(na); st.set_uv(uva); st.add_vertex(a)
	st.set_normal(nc); st.set_uv(uvc); st.add_vertex(c)
	st.set_normal(nd); st.set_uv(uvd); st.add_vertex(d)
