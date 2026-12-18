extends Node3D
## Lee Valley VeloPark (London 2012 "Pringle") 250m indoor HD-2D velodrome arena.
## Shared exact oval math with worlds/velodrome-lee-valley/route.zf32.

const PixelFont := preload("res://scripts/pixel_font.gd")

const TRACK_LEN := 250.0
const STRAIGHT_LEN := 38.0
const HALF_STRAIGHT := STRAIGHT_LEN * 0.5            # 19.0 m
const TURN_ARC := (TRACK_LEN - 2.0 * STRAIGHT_LEN) * 0.5  # 87.0 m
const R_INNER := TURN_ARC / PI                       # 27.6929597 m
const TRACK_WIDTH := 7.5                             # UCI 7.5 m Siberian pine width
const APRON_WIDTH := 1.5                             # Blue Cote d'Azur apron width
const APRON_TOP_Y := 0.20                            # Height where timber meets blue apron
const RIDE_W := 0.55                                 # Riding line (between black 0.20m & red 0.85m)
const BANK_MIN := deg_to_rad(12.5)                   # Straights banking
const BANK_MAX := deg_to_rad(42.0)                   # Banked turn apexes (authentic Lee Valley 42 deg!)

const SEGMENTS := 250                                # 1.0 m longitudinal resolution
const TRACK_SUB := 6                                 # Cross-track mesh subdivisions

var _built := false
var _jb_tex: ImageTexture = null
var _jb_key := ""


# --------------------------------------------------------------------------- exact track math
static func _smoothstep(e0: float, e1: float, x: float) -> float:
	var t := clampf((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func bank_angle_at(s: float) -> float:
	var u := fposmod(s, TRACK_LEN)
	var t1_s := HALF_STRAIGHT
	var t1_e := HALF_STRAIGHT + TURN_ARC
	var t2_s := t1_e + STRAIGHT_LEN
	var t2_e := t2_s + TURN_ARC
	var d_in := 0.0
	if u < (t1_e + t2_s) * 0.5:
		d_in = minf(u - t1_s, t1_e - u)
	else:
		var ds := u - t2_s
		var de := t2_e - u
		if u < t1_s:
			de = (t2_e - TRACK_LEN) - u
		d_in = minf(ds, de)
	return lerpf(BANK_MIN, BANK_MAX, _smoothstep(-14.0, 14.0, d_in))


static func inner_frame_at(s: float) -> Dictionary:
	var u := fposmod(s, TRACK_LEN)
	var t1_s := HALF_STRAIGHT
	var t1_e := HALF_STRAIGHT + TURN_ARC
	var t2_s := t1_e + STRAIGHT_LEN
	var t2_e := t2_s + TURN_ARC
	if u < t1_s:
		return {"p": Vector2(u, R_INNER), "t": Vector2(1.0, 0.0), "n": Vector2(0.0, 1.0)}
	elif u < t1_e:
		var a := (u - t1_s) / R_INNER
		var sa := sin(a)
		var ca := cos(a)
		return {
			"p": Vector2(HALF_STRAIGHT + R_INNER * sa, R_INNER * ca),
			"t": Vector2(ca, -sa),
			"n": Vector2(sa, ca),
		}
	elif u < t2_s:
		return {"p": Vector2(HALF_STRAIGHT - (u - t1_e), -R_INNER), "t": Vector2(-1.0, 0.0), "n": Vector2(0.0, -1.0)}
	elif u < t2_e:
		var a := (u - t2_s) / R_INNER
		var sa := sin(a)
		var ca := cos(a)
		return {
			"p": Vector2(-HALF_STRAIGHT - R_INNER * sa, -R_INNER * ca),
			"t": Vector2(-ca, sa),
			"n": Vector2(-sa, -ca),
		}
	else:
		return {"p": Vector2(-HALF_STRAIGHT + (u - t2_e), R_INNER), "t": Vector2(1.0, 0.0), "n": Vector2(0.0, 1.0)}


static func surface_point(s: float, w: float) -> Vector3:
	var fr := inner_frame_at(s)
	var p: Vector2 = fr["p"]
	var n: Vector2 = fr["n"]
	if w >= 0.0:
		var b := bank_angle_at(s)
		var horiz := w * cos(b)
		var y := APRON_TOP_Y + w * sin(b)
		return Vector3(p.x + n.x * horiz, y, p.y + n.y * horiz)
	else:
		# Cote d'Azur apron (-APRON_WIDTH .. 0.0): gentle rise from 0.0 to APRON_TOP_Y
		var t := clampf((w + APRON_WIDTH) / APRON_WIDTH, 0.0, 1.0)
		return Vector3(p.x + n.x * w, APRON_TOP_Y * t, p.y + n.y * w)


static func surface_normal(s: float) -> Vector3:
	var fr := inner_frame_at(s)
	var n: Vector2 = fr["n"]
	var b := bank_angle_at(s)
	# Slopes UP toward +n (outward), so surface normal leans INWARD (-n) by angle b
	return Vector3(-n.x * sin(b), cos(b), -n.y * sin(b)).normalized()


static func rider_pose_at(s: float, w: float = RIDE_W) -> Dictionary:
	var pos := surface_point(s, w)
	var p_next := surface_point(s + 0.35, w)
	var p_prev := surface_point(s - 0.35, w)
	var fwd := (p_next - p_prev).normalized()
	var flat := Vector3(fwd.x, 0.0, fwd.z).normalized()
	var up := surface_normal(s)
	var bank := bank_angle_at(s)
	return {"pos": pos, "fwd": fwd, "flat": flat, "up": up, "bank": bank}


static func roof_y(x: float, z: float) -> float:
	# Iconic Hopkins Architects Lee Valley "Pringle" hyperbolic paraboloid saddle:
	# sweeps UP over the North/South straight grandstands and DOWN gracefully over East/West turns.
	var xn := clampf(x / 66.0, -1.15, 1.15)
	var zn := clampf(z / 52.0, -1.15, 1.15)
	return 21.5 + 8.8 * zn * zn - 4.6 * xn * xn


# --------------------------------------------------------------------------- build
func build() -> void:
	if _built:
		return
	_built = true
	_build_infield()
	_build_apron_and_track()
	_build_track_cross_lines()
	_build_outer_barriers_and_skirt()
	_build_stadium_bowls()
	_build_pringle_roof_and_cables()
	_build_lighting_rig_and_jumbotron()
	_build_infield_props()


# --------------------------------------------------------------------------- procedural pixel-art textures
func _make_nearest_mat(img: Image, roughness := 0.65, metallic := 0.0, uv_scale := Vector3.ONE, cull_off := false) -> StandardMaterial3D:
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


func _pine_track_image() -> Image:
	# 256 (across 7.5 m width) x 256 (along 12.5 m repeat) crisp Siberian pine planks + UCI lines
	var w := 256
	var h := 256
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20120802
	# 48 pine battens across width
	var plank_tint: Array[float] = []
	var plank_offset: Array[int] = []
	for p in 52:
		plank_tint.append(rng.randf_range(-0.065, 0.065))
		plank_offset.append(rng.randi_range(0, h - 1))

	for y in h:
		for x in w:
			var u := float(x) / float(w)              # 0.0 .. 1.0 -> 0.0 .. 7.5 m
			var wm := u * TRACK_WIDTH                 # metres from inner edge
			var col: Color
			# Exact UCI lines baked crisp into the pine timber
			if absf(wm - 0.20) <= 0.032:
				# Black measurement / datum line
				col = Color(0.08, 0.08, 0.10)
			elif absf(wm - 0.85) <= 0.032:
				# Red sprinter's line
				col = Color(0.84, 0.13, 0.13)
			elif absf(wm - 2.45) <= 0.055:
				# Blue stayer's line
				col = Color(0.11, 0.42, 0.84)
			else:
				var pf: float = u * 48.0
				var pi: int = clampi(int(floorf(pf)), 0, 51)
				var frac: float = pf - floorf(pf)
				var base := Color(0.88, 0.65, 0.34)
				var tint: float = plank_tint[pi]
				# Subtle wood-grain wave along plank
				var grain: float = sin(float(y + plank_offset[pi]) * 0.16 + float(pi) * 1.7) * 0.018
				var butt: bool = ((y + plank_offset[pi]) % 64) == 0
				var seam: bool = frac < 0.13 or butt
				var k: float = 1.0 + tint + grain
				if seam:
					k *= 0.80
				col = Color(clampf(base.r * k, 0.0, 1.0), clampf(base.g * k, 0.0, 1.0), clampf(base.b * k, 0.0, 1.0))
			img.set_pixel(x, y, col)
	img.generate_mipmaps()
	return img


func _dasher_board_image() -> Image:
	# 512 x 64 pixel-art trackside branding board: deep London navy + UCI rainbow + Lee Valley lettering
	var w := 512
	var h := 64
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color8(15, 26, 44))
	# Top crisp white trim + bottom subtle steel kickplate
	for x in w:
		for y in range(0, 4):
			img.set_pixel(x, y, Color8(238, 242, 248))
		for y in range(58, 64):
			img.set_pixel(x, y, Color8(30, 44, 66))
	# UCI 5-colour rainbow accent block on left & right ends
	var uci := [
		Color8(24, 134, 218),   # Blue
		Color8(216, 40, 40),    # Red
		Color8(22, 24, 28),     # Black
		Color8(240, 194, 34),   # Yellow
		Color8(38, 166, 74),    # Green
	]
	for band in 5:
		var y0 := 8 + band * 9
		for y in range(y0, y0 + 8):
			for x in range(10, 42):
				img.set_pixel(x, y, uci[band])
			for x in range(w - 42, w - 10):
				img.set_pixel(x, y, uci[band])
	# Crisp pixel-font lettering across board
	_stamp_pixel_text(img, "LEE VALLEY VELOPARK  -  LONDON 250M", 56, 17, 2, Color8(246, 248, 252))
	_stamp_pixel_text(img, "VELOSCAPE OLYMPIC TRACK TRAINING CENTRE", 76, 39, 1, Color8(242, 198, 72))
	img.generate_mipmaps()
	return img


func _seating_image() -> Image:
	# 256 x 256 pixel-art tiered stadium seating rows + lively pixel crowd + stair aisles
	var w := 256
	var h := 256
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 201299
	var crowd_cols := [
		Color8(215, 58, 58), Color8(48, 128, 212), Color8(240, 196, 54),
		Color8(232, 236, 242), Color8(52, 168, 96), Color8(230, 124, 46),
		Color8(138, 78, 186), Color8(42, 56, 76),
	]
	for row in 16:
		var y0 := row * 16
		for y in range(y0, y0 + 16):
			var ly := y - y0
			for x in w:
				# Concrete stair aisle every 64 px
				if (x % 64) < 6:
					var step := Color8(168, 176, 186) if (ly < 3) else Color8(92, 102, 116)
					if ly == 1 or ly == 2:
						step = Color8(236, 196, 52) # safety stair nosing
					img.set_pixel(x, y, step)
				else:
					# Concrete riser + warm birch/dark-teal stadium seat
					if ly < 4:
						img.set_pixel(x, y, Color8(44, 52, 66))
					elif ly < 11:
						# Seat back (each seat 6 px wide)
						var sx := x % 6
						if sx == 0:
							img.set_pixel(x, y, Color8(28, 36, 48))
						else:
							# Lee Valley's iconic warm wood-toned / slate stadium seats
							var seat_col := Color8(164, 122, 74) if (row % 2 == 0) else Color8(146, 108, 66)
							img.set_pixel(x, y, seat_col)
					else:
						img.set_pixel(x, y, Color8(32, 40, 54))
		# Scatter lively pixel spectators on ~42% of seats!
		for seat in 42:
			var sx0 := seat * 6 + 1
			if (sx0 % 64) < 7 or sx0 + 4 >= w:
				continue
			if rng.randf() < 0.42:
				var jc: Color = crowd_cols[rng.randi_range(0, crowd_cols.size() - 1)]
				# Torso
				for yy in range(y0 + 5, y0 + 12):
					for xx in range(sx0, sx0 + 4):
						img.set_pixel(xx, yy, jc)
				# Head
				var skin := Color8(228, 186, 152) if rng.randf() < 0.7 else Color8(162, 114, 82)
				for yy in range(y0 + 2, y0 + 5):
					for xx in range(sx0 + 1, sx0 + 3):
						img.set_pixel(xx, yy, skin)
	img.generate_mipmaps()
	return img


func _ceiling_timber_image() -> Image:
	# 256 x 256 warm acoustic cedar ceiling slats + crisp white steel roof ribs
	var w := 256
	var h := 256
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4012
	var slat_v: Array[float] = []
	for i in 32:
		slat_v.append(rng.randf_range(-0.05, 0.05))
	for y in h:
		for x in w:
			var si := (x / 8) % 32
			var sx := x % 8
			var base := Color(0.66, 0.46, 0.28)
			var k := 1.0 + slat_v[si]
			if sx == 0:
				k *= 0.68 # acoustic slat gap
			var col := Color(base.r * k, base.g * k, base.b * k)
			# Subtle steel purlin grid
			if (y % 64) < 3 or (x % 64) < 3:
				col = Color(0.86, 0.89, 0.93)
			img.set_pixel(x, y, col)
	img.generate_mipmaps()
	return img


func _infield_floor_image() -> Image:
	# 512 x 512 dark slate athletic court + crisp track infield markings
	var w := 512
	var h := 512
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var cx := w * 0.5
	var cy := h * 0.5
	for y in h:
		for x in w:
			var dx := (float(x) - cx) / (w * 0.5)
			var dy := (float(y) - cy) / (h * 0.5)
			var col := Color8(36, 48, 62)
			# Subtle central rings and court lines
			var rr := Vector2(dx * 1.35, dy).length()
			if absf(rr - 0.28) < 0.012 or absf(rr - 0.34) < 0.008:
				col = Color8(96, 128, 162)
			elif absf(dx) < 0.006 and absf(dy) < 0.72:
				col = Color8(78, 102, 128)
			elif absf(dy) < 0.008 and absf(dx) < 0.65:
				col = Color8(68, 90, 114)
			elif absf(absf(dx) - 0.55) < 0.006 and absf(dy) < 0.52:
				col = Color8(72, 94, 118)
			elif absf(absf(dy) - 0.52) < 0.006 and absf(dx) < 0.55:
				col = Color8(72, 94, 118)
			img.set_pixel(x, y, col)
	_stamp_pixel_text(img, "LEE VALLEY VELOPARK", 156, 228, 2, Color8(216, 228, 242))
	_stamp_pixel_text(img, "LONDON  250M  OLYMPIC  TRACK", 148, 266, 1, Color8(232, 188, 68))
	img.generate_mipmaps()
	return img


func _jumbotron_image() -> Image:
	# 256 x 128 crisp glowing LED arena scoreboard face
	var w := 256
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color8(12, 18, 30))
	# Border & UCI stripes
	for x in w:
		for y in range(0, 4):
			img.set_pixel(x, y, Color8(236, 192, 54))
		for y in range(h - 4, h):
			img.set_pixel(x, y, Color8(236, 192, 54))
	var uci := [
		Color8(24, 134, 218), Color8(216, 40, 40), Color8(26, 28, 34),
		Color8(240, 194, 34), Color8(38, 166, 74),
	]
	for b in 5:
		var x0 := 12 + b * 46
		for y in range(10, 16):
			for x in range(x0, x0 + 44):
				img.set_pixel(x, y, uci[b])
	_stamp_pixel_text(img, "LEE VALLEY VELOPARK", 26, 28, 2, Color8(246, 250, 255))
	_stamp_pixel_text(img, "LONDON  -  250M TRACK", 42, 56, 1, Color8(102, 214, 255))
	# Bottom telemetry panel graphic
	for y in range(78, 114):
		for x in range(14, 242):
			img.set_pixel(x, y, Color8(20, 32, 50))
	_stamp_pixel_text(img, "WORKOUT ARENA   42 DEG BANKING", 26, 91, 1, Color8(246, 206, 76))
	img.generate_mipmaps()
	return img


func _stamp_pixel_text(img: Image, text: String, x0: int, y0: int, scale: int, col: Color) -> void:
	var upper := text.to_upper()
	var cx := x0
	var iw := img.get_width()
	var ih := img.get_height()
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
							var px := cx + c * scale + dx
							var py := y0 + r * scale + dy
							if px >= 0 and px < iw and py >= 0 and py < ih:
								img.set_pixel(px, py, col)
		cx += 6 * scale


# --------------------------------------------------------------------------- 1. Infield Floor
func _build_infield() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var center := Vector3(0.0, 0.0, 0.0)
	var n_ring := SEGMENTS
	var max_x := HALF_STRAIGHT + R_INNER
	var max_z := R_INNER
	for i in n_ring:
		var s0 := TRACK_LEN * float(i) / float(n_ring)
		var s1 := TRACK_LEN * float(i + 1) / float(n_ring)
		var fr0 := inner_frame_at(s0)
		var fr1 := inner_frame_at(s1)
		var p0_2d: Vector2 = fr0["p"] - (fr0["n"] as Vector2) * APRON_WIDTH
		var p1_2d: Vector2 = fr1["p"] - (fr1["n"] as Vector2) * APRON_WIDTH
		var p0 := Vector3(p0_2d.x, 0.0, p0_2d.y)
		var p1 := Vector3(p1_2d.x, 0.0, p1_2d.y)
		var uv_c := Vector2(0.5, 0.5)
		var uv0 := Vector2(0.5 + p0.x / (max_x * 2.0), 0.5 + p0.z / (max_z * 2.0))
		var uv1 := Vector2(0.5 + p1.x / (max_x * 2.0), 0.5 + p1.z / (max_z * 2.0))
		# Counter-clockwise looking down from +Y -> normal +Y
		st.set_normal(Vector3.UP)
		st.set_uv(uv_c)
		st.add_vertex(center)
		st.set_normal(Vector3.UP)
		st.set_uv(uv1)
		st.add_vertex(p1)
		st.set_normal(Vector3.UP)
		st.set_uv(uv0)
		st.add_vertex(p0)
	var mi := MeshInstance3D.new()
	mi.name = "InfieldFloor"
	mi.mesh = st.commit()
	mi.material_override = _make_nearest_mat(_infield_floor_image(), 0.72, 0.0, Vector3.ONE, true)
	add_child(mi)

	# Outer stadium subfloor slab beneath everything so no gap can ever show
	var slab := MeshInstance3D.new()
	slab.name = "ArenaSubfloor"
	var pm := PlaneMesh.new()
	pm.size = Vector2(220.0, 180.0)
	slab.mesh = pm
	slab.position = Vector3(0.0, -0.04, 0.0)
	var smat := StandardMaterial3D.new()
	smat.albedo_color = Color(0.11, 0.14, 0.19)
	smat.roughness = 0.85
	slab.material_override = smat
	add_child(slab)


# --------------------------------------------------------------------------- 2. Blue Cote d'Azur Apron + Siberian Pine Banked Track
func _build_apron_and_track() -> void:
	# A. Blue Cote d'Azur safety apron (-APRON_WIDTH .. 0.0)
	var st_apron := SurfaceTool.new()
	st_apron.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SEGMENTS:
		var s0 := TRACK_LEN * float(i) / float(SEGMENTS)
		var s1 := TRACK_LEN * float(i + 1) / float(SEGMENTS)
		var a0 := surface_point(s0, -APRON_WIDTH)
		var b0 := surface_point(s0, 0.0)
		var a1 := surface_point(s1, -APRON_WIDTH)
		var b1 := surface_point(s1, 0.0)
		var v0 := s0 / 10.0
		var v1 := s1 / 10.0
		_add_quad_smooth(st_apron, a0, b0, b1, a1, Vector2(0.0, v0), Vector2(1.0, v0), Vector2(1.0, v1), Vector2(0.0, v1), Vector3.UP)
	st_apron.generate_normals()
	var mi_apron := MeshInstance3D.new()
	mi_apron.name = "CoteDAzurApron"
	mi_apron.mesh = st_apron.commit()
	var amat := StandardMaterial3D.new()
	amat.albedo_color = Color(0.17, 0.51, 0.88)
	amat.roughness = 0.52
	amat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi_apron.material_override = amat
	add_child(mi_apron)

	# White inner safety edge stripe along -APRON_WIDTH
	var st_curb := SurfaceTool.new()
	st_curb.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SEGMENTS:
		var s0 := TRACK_LEN * float(i) / float(SEGMENTS)
		var s1 := TRACK_LEN * float(i + 1) / float(SEGMENTS)
		var a0 := surface_point(s0, -APRON_WIDTH - 0.16) + Vector3(0.0, 0.015, 0.0)
		var b0 := surface_point(s0, -APRON_WIDTH + 0.04) + Vector3(0.0, 0.015, 0.0)
		var a1 := surface_point(s1, -APRON_WIDTH - 0.16) + Vector3(0.0, 0.015, 0.0)
		var b1 := surface_point(s1, -APRON_WIDTH + 0.04) + Vector3(0.0, 0.015, 0.0)
		_add_quad_smooth(st_curb, a0, b0, b1, a1, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN, Vector3.UP)
	var mi_curb := MeshInstance3D.new()
	mi_curb.mesh = st_curb.commit()
	var cmat := StandardMaterial3D.new()
	cmat.albedo_color = Color(0.92, 0.94, 0.97)
	cmat.roughness = 0.6
	cmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi_curb.material_override = cmat
	add_child(mi_curb)

	# B. Banked Siberian Pine Racing Surface (0.0 .. TRACK_WIDTH)
	var st_pine := SurfaceTool.new()
	st_pine.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v_repeat := 12.5 # 20 repeats around 250 m track
	for i in SEGMENTS:
		var s0 := TRACK_LEN * float(i) / float(SEGMENTS)
		var s1 := TRACK_LEN * float(i + 1) / float(SEGMENTS)
		var n0 := surface_normal(s0)
		var n1 := surface_normal(s1)
		var v0 := s0 / v_repeat
		var v1 := s1 / v_repeat
		for j in TRACK_SUB:
			var u0 := float(j) / float(TRACK_SUB)
			var u1 := float(j + 1) / float(TRACK_SUB)
			var p00 := surface_point(s0, u0 * TRACK_WIDTH)
			var p10 := surface_point(s0, u1 * TRACK_WIDTH)
			var p11 := surface_point(s1, u1 * TRACK_WIDTH)
			var p01 := surface_point(s1, u0 * TRACK_WIDTH)
			_add_quad_normals(st_pine, p00, p10, p11, p01,
				Vector2(u0, v0), Vector2(u1, v0), Vector2(u1, v1), Vector2(u0, v1),
				n0, n0, n1, n1)
	var mi_pine := MeshInstance3D.new()
	mi_pine.name = "SiberianPineTrack"
	mi_pine.mesh = st_pine.commit()
	var pmat := _make_nearest_mat(_pine_track_image(), 0.42, 0.04, Vector3.ONE, true)
	mi_pine.material_override = pmat
	add_child(mi_pine)


func _build_track_cross_lines() -> void:
	# 1. Start / Finish Line at s = 0 (Home straight: wide white 0.72m band + crisp 0.14m black center strip)
	_add_cross_band(0.0, 0.72, Color(0.95, 0.96, 0.98), 0.012)
	_add_cross_band(0.0, 0.14, Color(0.07, 0.07, 0.09), 0.018)
	# 2. Pursuit Lines (red, halfway up both straights: s = 125.0 m & subtle marker at s = 0)
	_add_cross_band(125.0, 0.24, Color(0.86, 0.15, 0.15), 0.014)
	# 3. 200m Sprint Flying Line (white, 200m before finish = s = 50.0 m)
	_add_cross_band(50.0, 0.22, Color(0.94, 0.95, 0.97), 0.014)


func _add_cross_band(s_center: float, half_len_total: float, col: Color, lift: float) -> void:
	var hl := half_len_total * 0.5
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var s0 := s_center - hl
	var s1 := s_center + hl
	var n0 := surface_normal(s0)
	var n1 := surface_normal(s1)
	for j in TRACK_SUB:
		var u0 := float(j) / float(TRACK_SUB)
		var u1 := float(j + 1) / float(TRACK_SUB)
		var p00 := surface_point(s0, u0 * TRACK_WIDTH) + n0 * lift
		var p10 := surface_point(s0, u1 * TRACK_WIDTH) + n0 * lift
		var p11 := surface_point(s1, u1 * TRACK_WIDTH) + n1 * lift
		var p01 := surface_point(s1, u0 * TRACK_WIDTH) + n1 * lift
		_add_quad_normals(st, p00, p10, p11, p01, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN, n0, n0, n1, n1)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.48
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	add_child(mi)


# --------------------------------------------------------------------------- 3. Outer Dasher Boards, Glass Safety Rail & Structural Track Skirt
func _build_outer_barriers_and_skirt() -> void:
	var board_h := 0.92
	var glass_h := 0.55

	# A. Perimeter Dasher Boards (LEE VALLEY VELOPARK · LONDON 250M)
	var st_board := SurfaceTool.new()
	st_board.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SEGMENTS:
		var s0 := TRACK_LEN * float(i) / float(SEGMENTS)
		var s1 := TRACK_LEN * float(i + 1) / float(SEGMENTS)
		var b0 := surface_point(s0, TRACK_WIDTH)
		var b1 := surface_point(s1, TRACK_WIDTH)
		var t0 := b0 + Vector3(0.0, board_h, 0.0)
		var t1 := b1 + Vector3(0.0, board_h, 0.0)
		var u0 := -s0 / 12.5
		var u1 := -s1 / 12.5
		var n0 := Vector3(-(inner_frame_at(s0)["n"] as Vector2).x, 0.0, -(inner_frame_at(s0)["n"] as Vector2).y)
		var n1 := Vector3(-(inner_frame_at(s1)["n"] as Vector2).x, 0.0, -(inner_frame_at(s1)["n"] as Vector2).y)
		_add_quad_normals(st_board, b0, t0, t1, b1,
			Vector2(u0, 1.0), Vector2(u0, 0.0), Vector2(u1, 0.0), Vector2(u1, 1.0),
			n0, n0, n1, n1)
	var mi_board := MeshInstance3D.new()
	mi_board.name = "PerimeterDasherBoards"
	mi_board.mesh = st_board.commit()
	mi_board.material_override = _make_nearest_mat(_dasher_board_image(), 0.55, 0.08, Vector3.ONE, true)
	add_child(mi_board)

	# B. Clear Tinted Acrylic Safety Shield + Brushed Steel Top Rail
	var st_glass := SurfaceTool.new()
	st_glass.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_rail := SurfaceTool.new()
	st_rail.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SEGMENTS:
		var s0 := TRACK_LEN * float(i) / float(SEGMENTS)
		var s1 := TRACK_LEN * float(i + 1) / float(SEGMENTS)
		var b0 := surface_point(s0, TRACK_WIDTH) + Vector3(0.0, board_h, 0.0)
		var b1 := surface_point(s1, TRACK_WIDTH) + Vector3(0.0, board_h, 0.0)
		var t0 := b0 + Vector3(0.0, glass_h, 0.0)
		var t1 := b1 + Vector3(0.0, glass_h, 0.0)
		_add_quad_smooth(st_glass, b0, t0, t1, b1, Vector2.ZERO, Vector2.UP, Vector2.ONE, Vector2.RIGHT, Vector3.UP)
		# Top metal rail ribbon
		var r0 := t0
		var r1 := t1
		var r0o := t0 + Vector3(0.0, 0.07, 0.0)
		var r1o := t1 + Vector3(0.0, 0.07, 0.0)
		_add_quad_smooth(st_rail, r0, r0o, r1o, r1, Vector2.ZERO, Vector2.UP, Vector2.ONE, Vector2.RIGHT, Vector3.UP)
	st_glass.generate_normals()
	var mi_glass := MeshInstance3D.new()
	mi_glass.mesh = st_glass.commit()
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.76, 0.88, 0.98, 0.22)
	gmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	gmat.roughness = 0.15
	gmat.metallic = 0.1
	gmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi_glass.material_override = gmat
	mi_glass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi_glass)

	st_rail.generate_normals()
	var mi_rail := MeshInstance3D.new()
	mi_rail.mesh = st_rail.commit()
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = Color(0.84, 0.87, 0.91)
	rmat.roughness = 0.3
	rmat.metallic = 0.65
	rmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi_rail.material_override = rmat
	add_child(mi_rail)

	# Sleek vertical stainless stanchion posts every 5 m along the acrylic safety shield
	for i in range(0, SEGMENTS, 5):
		var sp := surface_point(TRACK_LEN * float(i) / float(SEGMENTS), TRACK_WIDTH)
		var post := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(0.06, glass_h + 0.08, 0.06)
		post.mesh = pm
		post.material_override = rmat
		post.position = sp + Vector3(0.0, board_h + glass_h * 0.5, 0.0)
		post.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(post)

	# C. Solid Timber Under-Track Support Skirt (outer edge down to floor y=0)
	var st_skirt := SurfaceTool.new()
	st_skirt.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SEGMENTS:
		var s0 := TRACK_LEN * float(i) / float(SEGMENTS)
		var s1 := TRACK_LEN * float(i + 1) / float(SEGMENTS)
		var top0 := surface_point(s0, TRACK_WIDTH)
		var top1 := surface_point(s1, TRACK_WIDTH)
		var bot0 := Vector3(top0.x, 0.0, top0.z)
		var bot1 := Vector3(top1.x, 0.0, top1.z)
		_add_quad_smooth(st_skirt, bot0, top0, top1, bot1, Vector2.ZERO, Vector2.UP, Vector2.ONE, Vector2.RIGHT, Vector3.UP)
	st_skirt.generate_normals()
	var mi_skirt := MeshInstance3D.new()
	mi_skirt.mesh = st_skirt.commit()
	var skmat := StandardMaterial3D.new()
	skmat.albedo_color = Color(0.20, 0.16, 0.13)
	skmat.roughness = 0.85
	skmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi_skirt.material_override = skmat
	add_child(mi_skirt)


# --------------------------------------------------------------------------- 4. Lee Valley "Pringle" Tiered Bowls & 360° Clerestory Ribbon Window
func _build_stadium_bowls() -> void:
	var seat_mat := _make_nearest_mat(_seating_image(), 0.78, 0.0, Vector3.ONE, true)
	var conc_mat := StandardMaterial3D.new()
	conc_mat.albedo_color = Color(0.26, 0.30, 0.36)
	conc_mat.roughness = 0.82
	conc_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var glass_band_mat := StandardMaterial3D.new()
	glass_band_mat.albedo_color = Color(0.84, 0.92, 0.99)
	glass_band_mat.emission_enabled = true
	glass_band_mat.emission = Color(0.76, 0.86, 0.96)
	glass_band_mat.emission_energy_multiplier = 0.65 # Bright natural London daylight streaming through the 360° ribbon!
	glass_band_mat.roughness = 0.25
	glass_band_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var wall_mat := StandardMaterial3D.new()
	wall_mat.albedo_color = Color(0.18, 0.22, 0.28)
	wall_mat.roughness = 0.85
	wall_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var mullion_mat := StandardMaterial3D.new()
	mullion_mat.albedo_color = Color(0.14, 0.17, 0.22)
	mullion_mat.metallic = 0.45
	mullion_mat.roughness = 0.45

	var st_lower := SurfaceTool.new()
	st_lower.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_walk := SurfaceTool.new()
	st_walk.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_upper := SurfaceTool.new()
	st_upper.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_ribbon := SurfaceTool.new()
	st_ribbon.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_outer_wall := SurfaceTool.new()
	st_outer_wall.begin(Mesh.PRIMITIVE_TRIANGLES)

	var bowl_segs := 125
	var lower_depth := 12.0
	var walk_depth := 3.2
	var upper_depth := 13.5

	for i in bowl_segs:
		var s0 := TRACK_LEN * float(i) / float(bowl_segs)
		var s1 := TRACK_LEN * float(i + 1) / float(bowl_segs)
		var fr0 := inner_frame_at(s0)
		var fr1 := inner_frame_at(s1)
		var n0: Vector2 = fr0["n"]
		var n1: Vector2 = fr1["n"]
		var n0_3 := Vector3(n0.x, 0.0, n0.y)
		var n1_3 := Vector3(n1.x, 0.0, n1.y)

		var o0 := surface_point(s0, TRACK_WIDTH)
		var o1 := surface_point(s1, TRACK_WIDTH)

		# Lower bowl starts cleanly at track outer balustrade top and rises to mid-concourse (y = 10.6 m)
		var lb0 := o0 + Vector3(0.0, 0.65, 0.0) + n0_3 * 0.4
		var lb1 := o1 + Vector3(0.0, 0.65, 0.0) + n1_3 * 0.4
		var lt0 := Vector3(o0.x, 10.6, o0.z) + n0_3 * lower_depth
		var lt1 := Vector3(o1.x, 10.6, o1.z) + n1_3 * lower_depth

		var u0 := s0 / 16.0
		var u1 := s1 / 16.0
		_add_quad_smooth(st_lower, lb0, lt0, lt1, lb1,
			Vector2(u0, 1.0), Vector2(u0, 0.0), Vector2(u1, 0.0), Vector2(u1, 1.0), Vector3.UP)

		# Mid-concourse walkway
		var wt0 := lt0 + n0_3 * walk_depth
		var wt1 := lt1 + n1_3 * walk_depth
		_add_quad_smooth(st_walk, lt0, wt0, wt1, lt1, Vector2.ZERO, Vector2.UP, Vector2.ONE, Vector2.RIGHT, Vector3.UP)

		# Lee Valley signature saddle upper seating!
		# High along the North & South straights (where |n.y| is large), sweeping smoothly down to 0 at East & West ends!
		var sad0 := pow(absf(n0.y), 1.65)
		var sad1 := pow(absf(n1.y), 1.65)
		var up_h0 := 10.6 + 11.4 * sad0
		var up_h1 := 10.6 + 11.4 * sad1

		# 360° Panoramic Clerestory Ribbon Window band right behind mid-concourse / beneath upper saddle
		var rb0 := wt0
		var rb1 := wt1
		var rt0 := Vector3(wt0.x, 14.8, wt0.z)
		var rt1 := Vector3(wt1.x, 14.8, wt1.z)
		# On the ends where there is no upper tier, the ribbon window sits right at the concourse edge!
		# On the straights, the upper seating tier sweeps UP behind the concourse, and the ribbon window sits behind the upper tier!
		var back0 := Vector3(wt0.x, up_h0, wt0.z) + n0_3 * (upper_depth * (0.25 + 0.75 * sad0))
		var back1 := Vector3(wt1.x, up_h1, wt1.z) + n1_3 * (upper_depth * (0.25 + 0.75 * sad1))

		# Upper grandstand slope (rises smoothly on straights, acts as wide upper promenade on turns)
		var up_base0 := wt0 + Vector3(0.0, 0.9 * sad0, 0.0)
		var up_base1 := wt1 + Vector3(0.0, 0.9 * sad1, 0.0)
		_add_quad_smooth(st_upper, up_base0, back0, back1, up_base1,
			Vector2(u0, 1.0), Vector2(u0, 1.0 - maxf(0.18, sad0)), Vector2(u1, 1.0 - maxf(0.18, sad1)), Vector2(u1, 1.0), Vector3.UP)

		# Glowing 360° Clerestory Ribbon Window wrapping around the outer perimeter above the upper deck up to the Pringle roof!
		var r_top0 := roof_y(back0.x, back0.z) + 0.6
		var r_top1 := roof_y(back1.x, back1.z) + 0.6
		var win_bot0 := Vector3(back0.x, back0.y, back0.z)
		var win_bot1 := Vector3(back1.x, back1.y, back1.z)
		var win_mid0 := Vector3(back0.x, minf(back0.y + 3.8, r_top0 - 0.5), back0.z)
		var win_mid1 := Vector3(back1.x, minf(back1.y + 3.8, r_top1 - 0.5), back1.z)
		var wall_top0 := Vector3(back0.x, r_top0, back0.z)
		var wall_top1 := Vector3(back1.x, r_top1, back1.z)

		_add_quad_smooth(st_ribbon, win_bot0, win_mid0, win_mid1, win_bot1, Vector2.ZERO, Vector2.UP, Vector2.ONE, Vector2.RIGHT, -n0_3)
		_add_quad_smooth(st_outer_wall, win_mid0, wall_top0, wall_top1, win_mid1, Vector2.ZERO, Vector2.UP, Vector2.ONE, Vector2.RIGHT, -n0_3)

		# Sleek dark steel vertical window mullions every 4 segments
		if i % 4 == 0:
			var mh := maxf(0.5, r_top0 - back0.y)
			var mul := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(0.28, mh, 0.45)
			mul.mesh = bm
			mul.material_override = mullion_mat
			mul.position = Vector3(back0.x, back0.y + mh * 0.5, back0.z) - n0_3 * 0.15
			mul.rotation.y = atan2(n0.x, n0.y)
			mul.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mul)

	for pair in [
		["LowerBowlSeating", st_lower, seat_mat],
		["MidConcourseWalk", st_walk, conc_mat],
		["UpperSaddleGrandstands", st_upper, seat_mat],
		["ClerestoryRibbonWindow", st_ribbon, glass_band_mat],
		["UpperEnclosureWall", st_outer_wall, wall_mat],
	]:
		var st: SurfaceTool = pair[1]
		st.generate_normals()
		var mi := MeshInstance3D.new()
		mi.name = str(pair[0])
		mi.mesh = st.commit()
		mi.material_override = pair[2]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)


# --------------------------------------------------------------------------- 5. Iconic Lee Valley Hyperbolic Paraboloid ("Pringle") Timber Roof
func _build_pringle_roof_and_cables() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var nx := 36
	var nz := 28
	var rx := 74.0
	var rz := 62.0

	for ix in nx:
		var x0 := lerpf(-rx, rx, float(ix) / float(nx))
		var x1 := lerpf(-rx, rx, float(ix + 1) / float(nx))
		var u0 := float(ix) / float(nx) * 8.0
		var u1 := float(ix + 1) / float(nx) * 8.0
		for iz in nz:
			var z0 := lerpf(-rz, rz, float(iz) / float(nz))
			var z1 := lerpf(-rz, rz, float(iz + 1) / float(nz))
			var v0 := float(iz) / float(nz) * 6.0
			var v1 := float(iz + 1) / float(nz) * 6.0
			# Keep grid covering the entire stadium oval with comfortable margin
			var cx := (x0 + x1) * 0.5
			var cz := (z0 + z1) * 0.5
			if (cx * cx) / (rx * rx) + (cz * cz) / (rz * rz) > 1.25:
				continue
			var p00 := Vector3(x0, roof_y(x0, z0), z0)
			var p10 := Vector3(x1, roof_y(x1, z0), z0)
			var p11 := Vector3(x1, roof_y(x1, z1), z1)
			var p01 := Vector3(x0, roof_y(x0, z1), z1)
			# Facing DOWN into the arena
			_add_quad_smooth(st, p00, p01, p11, p10,
				Vector2(u0, v0), Vector2(u0, v1), Vector2(u1, v1), Vector2(u1, v0), Vector3.DOWN)
	st.generate_normals()
	var mi_roof := MeshInstance3D.new()
	mi_roof.name = "PringleTimberRoof"
	mi_roof.mesh = st.commit()
	mi_roof.material_override = _make_nearest_mat(_ceiling_timber_image(), 0.72, 0.0, Vector3.ONE, true)
	# Never block overhead arena directional light!
	mi_roof.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi_roof)

	# Sleek white steel cable-net structural ribs slung cleanly beneath the Pringle ceiling
	var cable_mat := StandardMaterial3D.new()
	cable_mat.albedo_color = Color(0.88, 0.91, 0.95)
	cable_mat.roughness = 0.35
	cable_mat.metallic = 0.5
	cable_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var st_c := SurfaceTool.new()
	st_c.begin(Mesh.PRIMITIVE_TRIANGLES)
	# North-South sweeping suspension cables every 10 m along X
	for ix in range(-6, 7):
		var x := float(ix) * 10.0
		var z_max := rz * sqrt(maxf(0.05, 1.0 - (x * x) / (rx * rx)))
		var steps := 18
		for k in steps:
			var za := lerpf(-z_max, z_max, float(k) / float(steps))
			var zb := lerpf(-z_max, z_max, float(k + 1) / float(steps))
			var pa := Vector3(x, roof_y(x, za) - 0.35, za)
			var pb := Vector3(x, roof_y(x, zb) - 0.35, zb)
			_add_beam_ribbon(st_c, pa, pb, Vector3(0.22, 0.0, 0.0), Vector3(0.0, 0.28, 0.0))
	# East-West transverse cables every 10 m along Z
	for iz in range(-5, 6):
		var z := float(iz) * 10.0
		var x_max := rx * sqrt(maxf(0.05, 1.0 - (z * z) / (rz * rz)))
		var steps := 22
		for k in steps:
			var xa := lerpf(-x_max, x_max, float(k) / float(steps))
			var xb := lerpf(-x_max, x_max, float(k + 1) / float(steps))
			var pa := Vector3(xa, roof_y(xa, z) - 0.35, z)
			var pb := Vector3(xb, roof_y(xb, z) - 0.35, z)
			_add_beam_ribbon(st_c, pa, pb, Vector3(0.0, 0.0, 0.22), Vector3(0.0, 0.28, 0.0))
	st_c.generate_normals()
	var mi_cables := MeshInstance3D.new()
	mi_cables.name = "PringleRoofCables"
	mi_cables.mesh = st_c.commit()
	mi_cables.material_override = cable_mat
	mi_cables.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi_cables)


# --------------------------------------------------------------------------- 6. Overhead Floodlight Gantry & Suspended Center Jumbotron
func _build_lighting_rig_and_jumbotron() -> void:
	var gantry_y := 15.6
	var gantry_mat := StandardMaterial3D.new()
	gantry_mat.albedo_color = Color(0.84, 0.87, 0.91)
	gantry_mat.metallic = 0.55
	gantry_mat.roughness = 0.35
	gantry_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var led_mat := StandardMaterial3D.new()
	led_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	led_mat.albedo_color = Color(1.0, 0.98, 0.94)
	led_mat.emission_enabled = true
	led_mat.emission = Color(1.0, 0.97, 0.90)
	led_mat.emission_energy_multiplier = 4.5

	# Oval steel lighting ring suspended cleanly above the inner edge of the track
	var st_g := SurfaceTool.new()
	st_g.begin(Mesh.PRIMITIVE_TRIANGLES)
	var g_segs := 60
	for i in g_segs:
		var s0 := TRACK_LEN * float(i) / float(g_segs)
		var s1 := TRACK_LEN * float(i + 1) / float(g_segs)
		var p0_2d: Vector2 = inner_frame_at(s0)["p"]
		var p1_2d: Vector2 = inner_frame_at(s1)["p"]
		var pa := Vector3(p0_2d.x, gantry_y, p0_2d.y)
		var pb := Vector3(p1_2d.x, gantry_y, p1_2d.y)
		_add_beam_ribbon(st_g, pa, pb, Vector3(0.0, 0.45, 0.0), Vector3(0.32, 0.0, 0.32))
		# Glowing LED floodlight bank every 2nd segment (30 fixtures ringing the track!)
		if i % 2 == 0:
			var lamp := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(1.4, 0.24, 0.72)
			lamp.mesh = bm
			lamp.material_override = led_mat
			lamp.position = (pa + pb) * 0.5 + Vector3(0.0, -0.34, 0.0)
			var dir := (pb - pa).normalized()
			lamp.rotation.y = atan2(dir.x, dir.z)
			lamp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(lamp)
	st_g.generate_normals()
	var mi_g := MeshInstance3D.new()
	mi_g.name = "LightingGantryRing"
	mi_g.mesh = st_g.commit()
	mi_g.material_override = gantry_mat
	mi_g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi_g)

	# Balanced warm-white indoor arena OmniLight3D pools (6 around the oval)
	var light_pts := [
		Vector3(0.0, 14.0, 26.0),
		Vector3(0.0, 14.0, -26.0),
		Vector3(38.0, 13.5, 0.0),
		Vector3(-38.0, 13.5, 0.0),
		Vector3(18.0, 15.0, 0.0),
		Vector3(-18.0, 15.0, 0.0),
	]
	for pt in light_pts:
		var ol := OmniLight3D.new()
		ol.position = pt
		ol.light_color = Color(1.0, 0.96, 0.90)
		ol.light_energy = 2.6
		ol.omni_range = 62.0
		ol.omni_attenuation = 1.15
		ol.shadow_enabled = false
		add_child(ol)

	# Suspended Center-Infield 4-Sided LED Jumbotron (y = 12.2 m)
	var jb := Node3D.new()
	jb.name = "CenterJumbotron"
	jb.position = Vector3(0.0, 12.2, 0.0)
	add_child(jb)

	var body := MeshInstance3D.new()
	var body_m := BoxMesh.new()
	body_m.size = Vector3(11.0, 4.8, 7.2)
	body.mesh = body_m
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.09, 0.11, 0.16)
	body_mat.metallic = 0.4
	body_mat.roughness = 0.4
	body.material_override = body_mat
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	jb.add_child(body)

	var screen_tex := ImageTexture.create_from_image(_jumbotron_image())
	_jb_tex = screen_tex
	var scr_mat := StandardMaterial3D.new()
	scr_mat.albedo_texture = screen_tex
	scr_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	scr_mat.emission_enabled = true
	scr_mat.emission_texture = screen_tex
	scr_mat.emission_energy_multiplier = 1.15
	scr_mat.roughness = 0.25

	var faces := [
		[Vector3(0.0, 0.0, 3.66), Vector3(0.0, 0.0, 0.0), Vector2(10.2, 4.3)],
		[Vector3(0.0, 0.0, -3.66), Vector3(0.0, PI, 0.0), Vector2(10.2, 4.3)],
		[Vector3(5.56, 0.0, 0.0), Vector3(0.0, PI * 0.5, 0.0), Vector2(6.6, 4.3)],
		[Vector3(-5.56, 0.0, 0.0), Vector3(0.0, -PI * 0.5, 0.0), Vector2(6.6, 4.3)],
	]
	for f in faces:
		var q := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = f[2]
		q.mesh = qm
		q.material_override = scr_mat
		q.position = f[0]
		q.rotation = f[1]
		q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		jb.add_child(q)

	# 4 suspension cables connecting Jumbotron up to the Pringle roof
	for off in [Vector2(-4.8, -3.0), Vector2(4.8, -3.0), Vector2(-4.8, 3.0), Vector2(4.8, 3.0)]:
		var h_span := roof_y(off.x, off.y) - 14.5
		var c := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.06
		cm.bottom_radius = 0.06
		cm.height = maxf(1.0, h_span)
		c.mesh = cm
		c.material_override = gantry_mat
		c.position = Vector3(off.x, 14.5 + h_span * 0.5, off.y)
		c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(c)


# --------------------------------------------------------------------------- 7. Infield Track Props (Team Pens, Judges' Stand, Access Tunnel)
func _build_infield_props() -> void:
	var dark_mat := StandardMaterial3D.new()
	dark_mat.albedo_color = Color(0.14, 0.18, 0.24)
	dark_mat.roughness = 0.65

	var white_mat := StandardMaterial3D.new()
	white_mat.albedo_color = Color(0.92, 0.94, 0.97)
	white_mat.roughness = 0.5

	# Home-straight Finish Judges' Podium on the infield edge (near s = 0, z = +20.5)
	var podium := MeshInstance3D.new()
	var pm := BoxMesh.new()
	pm.size = Vector3(4.6, 1.35, 2.2)
	podium.mesh = pm
	podium.material_override = dark_mat
	podium.position = Vector3(0.0, 0.675, R_INNER - 5.2)
	add_child(podium)

	var pod_top := MeshInstance3D.new()
	var ptm := BoxMesh.new()
	ptm.size = Vector3(4.8, 0.14, 2.4)
	pod_top.mesh = ptm
	pod_top.material_override = white_mat
	pod_top.position = Vector3(0.0, 1.42, R_INNER - 5.2)
	add_child(pod_top)

	# Team Warm-up Pens along East & West infield pockets (British Cycling navy/red/gold accents!)
	var pen_specs := [
		[Vector3(-12.0, 0.0, 13.5), Color(0.12, 0.36, 0.72)],
		[Vector3(12.0, 0.0, 13.5), Color(0.78, 0.16, 0.18)],
		[Vector3(-12.0, 0.0, -13.5), Color(0.16, 0.56, 0.36)],
		[Vector3(12.0, 0.0, -13.5), Color(0.84, 0.64, 0.16)],
	]
	for spec in pen_specs:
		var base_p: Vector3 = spec[0]
		var col: Color = spec[1]
		var tmat := StandardMaterial3D.new()
		tmat.albedo_color = col
		tmat.roughness = 0.55

		# Low team partition wall
		var wall := MeshInstance3D.new()
		var wm := BoxMesh.new()
		wm.size = Vector3(6.4, 1.05, 0.24)
		wall.mesh = wm
		wall.material_override = tmat
		wall.position = base_p + Vector3(0.0, 0.525, 0.0)
		add_child(wall)

		# Mechanic worktable + spare carbon disc wheels
		var tbl := MeshInstance3D.new()
		var tbm := BoxMesh.new()
		tbm.size = Vector3(2.4, 0.85, 0.9)
		tbl.mesh = tbm
		tbl.material_override = dark_mat
		tbl.position = base_p + Vector3(0.0, 0.425, -1.6 if base_p.z > 0.0 else 1.6)
		add_child(tbl)

		for k in 3:
			var wheel := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.34
			cm.bottom_radius = 0.34
			cm.height = 0.06
			wheel.mesh = cm
			wheel.material_override = dark_mat
			wheel.position = base_p + Vector3(-2.4 + float(k) * 0.45, 0.36, -0.45 if base_p.z > 0.0 else 0.45)
			wheel.rotation.z = PI * 0.5
			add_child(wheel)

	# Back-straight infield access tunnel portal heading under the track (z = -20.5)
	var tunnel := MeshInstance3D.new()
	var tun_m := BoxMesh.new()
	tun_m.size = Vector3(5.6, 2.2, 4.4)
	tunnel.mesh = tun_m
	tunnel.material_override = dark_mat
	tunnel.position = Vector3(0.0, 1.1, -(R_INNER - 6.8))
	add_child(tunnel)


## Live 1 Hz update for the suspended 4-sided center LED Jumbotron during workouts.
func set_workout_display(wk_name: String, step_label: String, target_w: float, rem_s: float, live_w: float, active: bool) -> void:
	if _jb_tex == null:
		return
	var sec := int(floorf(maxf(rem_s, 0.0)))
	var key := "%s|%s|%d|%d|%d|%d" % [wk_name, step_label, int(round(target_w)), sec, int(round(live_w)), int(active)]
	if key == _jb_key:
		return
	_jb_key = key
	if not active:
		_jb_tex.update(_jumbotron_image())
		return
	var w := 256
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color8(12, 18, 30))
	for x in w:
		for y in range(0, 4):
			img.set_pixel(x, y, Color8(236, 192, 54))
		for y in range(h - 4, h):
			img.set_pixel(x, y, Color8(236, 192, 54))
	var uci := [
		Color8(24, 134, 218), Color8(216, 40, 40), Color8(26, 28, 34),
		Color8(240, 194, 34), Color8(38, 166, 74),
	]
	for b in 5:
		var x0 := 12 + b * 46
		for y in range(8, 13):
			for x in range(x0, x0 + 44):
				img.set_pixel(x, y, uci[b])
	var title := wk_name.to_upper().left(18)
	_stamp_pixel_text(img, title, 14, 18, 2, Color8(246, 206, 76))
	var mm := sec / 60
	var ss := sec % 60
	var step_line := "%s  %02d:%02d" % [step_label.to_upper().left(14), mm, ss]
	_stamp_pixel_text(img, step_line, 14, 42, 2, Color8(116, 218, 255))
	for y in range(68, 114):
		for x in range(12, 244):
			img.set_pixel(x, y, Color8(20, 32, 50))
	var erg_txt := ("ERG %dW" % int(round(target_w))) if target_w >= 0.0 else "FREE RIDE"
	_stamp_pixel_text(img, erg_txt, 18, 82, 2, Color8(88, 232, 136))
	_stamp_pixel_text(img, "%dW" % int(round(live_w)), 162, 82, 2, Color8(246, 250, 255))
	img.generate_mipmaps()
	_jb_tex.update(img)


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


func _add_beam_ribbon(st: SurfaceTool, a: Vector3, b: Vector3, off_h: Vector3, off_v: Vector3) -> void:
	# Cross-shaped light truss segment (2 perpendicular ribbons)
	_add_quad_smooth(st, a - off_h, a + off_h, b + off_h, b - off_h, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN, Vector3.UP)
	_add_quad_smooth(st, a - off_v, a + off_v, b + off_v, b - off_v, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN, Vector3.RIGHT)
