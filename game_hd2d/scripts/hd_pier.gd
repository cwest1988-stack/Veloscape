extends RefCounted
## Piers and lighthouses (owner, 10 Dec 2026: "Add sandy beach and pier", for the Coast to Coast's finish at Roker:
## Roker Pier, ~750 m of dressed granite curving out into the North Sea, with its red-and-white banded lighthouse on the
## round head at the end; Sunderland's New South Pier opposite). From world.json "piers" / "lighthouses" (builder
## piers.py: a path on a thin finger of land with the sea both sides; the lighthouse building at its tip).
##
## Each pier is swept along its centre line: battered outer walls from under the water up past the deck, a low parapet
## each side, the deck between (rising from the promenade at the root, builder ROOT_EASE); a round head at the far end
## (Roker's carries the lighthouse) and an end face at the root. Pixel-art granite (assets/textures_hd2d/coast/pier_stone.png,
## tools/make_pier_pixel_art.py) projected in world space with hard texels, tinted per part by vertex colour.
## Built by water.gd with the sea (journeys: the section that owns the pier's middle draws it).

const PARAPET_H := 0.9
const PARAPET_W := 0.6
const BATTER := 0.7           # the walls lean in this much from foot to top, m
const FOOT_BELOW := 3.0       # the walls' foot under the sea's level, m
const STONE_TILE := 4.0       # metres per repeat of the stone tile
const TOWER_H := 18.0         # lighthouse tower above the deck, m (Roker's stands ~23 m with its lantern)
const BAND_H := 1.5           # red / white granite bands
const C_WALL := Color(0.86, 0.78, 0.74)     # warm granite
const C_TOP := Color(0.96, 0.93, 0.89)
const C_DECK := Color(0.90, 0.88, 0.84)
const C_RED := Color(0.78, 0.22, 0.18)
const C_WHITE := Color(1.0, 0.98, 0.95)
const C_DARK := Color(0.22, 0.22, 0.24)

static var _stone_mat: StandardMaterial3D = null
static var _plain_mat: StandardMaterial3D = null
static var _glass_mat: StandardMaterial3D = null

static func build_into(parent: Node3D, world: WorldData) -> void:
	var piers: Array = world.manifest.get("piers", [])
	var lights: Array = world.manifest.get("lighthouses", [])
	if piers.is_empty() and lights.is_empty():
		return
	_materials()
	var n := 0
	for pr in piers:
		var pts: Array = pr["pts"]
		if pts.size() < 2:
			continue
		var mid: Array = pts[pts.size() / 2]
		if not world.j_owner.is_empty() and not world.owns_xz(float(mid[0]), float(mid[1])):
			continue
		_pier(parent, pr)
		n += 1
	for li in lights:
		if not world.j_owner.is_empty() and not world.owns_xz(float(li["x"]), float(li["z"])):
			continue
		var x := float(li["x"])
		var z := float(li["z"])
		_lighthouse(parent, Vector3(x, world.height_at(x, z), z), float(li["r"]))
	print("HD piers: %d piers, %d lighthouses on land" % [n, lights.size()])

static func _materials() -> void:
	if _stone_mat != null:
		return
	var tex: Texture2D = null
	var p := Settings.assets_dir().path_join("textures_hd2d/coast/pier_stone.png")
	if FileAccess.file_exists(p):
		var img := Image.load_from_file(p)
		if img != null and not img.is_empty():
			tex = ImageTexture.create_from_image(img)
	_stone_mat = StandardMaterial3D.new()
	_stone_mat.vertex_color_use_as_albedo = true
	_stone_mat.roughness = 0.9
	_stone_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	if tex != null:
		_stone_mat.albedo_texture = tex
		_stone_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
		_stone_mat.uv1_triplanar = true
		_stone_mat.uv1_world_triplanar = true
		_stone_mat.uv1_triplanar_sharpness = 8.0
		_stone_mat.uv1_scale = Vector3.ONE / STONE_TILE
	_plain_mat = StandardMaterial3D.new()
	_plain_mat.vertex_color_use_as_albedo = true
	_plain_mat.roughness = 0.6
	_plain_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_glass_mat = StandardMaterial3D.new()
	_glass_mat.albedo_color = Color(1.0, 0.92, 0.62)
	_glass_mat.emission_enabled = true
	_glass_mat.emission = Color(1.0, 0.85, 0.5)
	_glass_mat.emission_energy_multiplier = 1.6
	_glass_mat.roughness = 0.1

static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color) -> void:
	## a-b-c-d anticlockwise seen from outside; flat normal
	var nrm := (b - a).cross(d - a)
	if nrm.length_squared() < 1e-10:
		nrm = (c - b).cross(d - b)
	nrm = nrm.normalized()
	for v in [a, c, b, a, d, c]:     # (Godot's front faces wind clockwise; the normal is worked out anticlockwise)
		st.set_color(col)
		st.set_normal(nrm)
		st.add_vertex(v)

static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	var nrm := (b - a).cross(c - a).normalized()
	for v in [a, c, b]:
		st.set_color(col)
		st.set_normal(nrm)
		st.add_vertex(v)

static func _profile(h: float, deck: float, foot: float) -> Array:
	## [lateral u, y] left to right across the pier, and each segment's colour
	return [[-h - BATTER, foot], [-h, deck + PARAPET_H], [-h + PARAPET_W, deck + PARAPET_H], [-h + PARAPET_W, deck],
		[h - PARAPET_W, deck], [h - PARAPET_W, deck + PARAPET_H], [h, deck + PARAPET_H], [h + BATTER, foot]]

const SEG_COL := [0, 1, 1, 2, 1, 1, 0]   # 0 wall, 1 parapet, 2 deck

static func _seg_col(k: int) -> Color:
	return [C_WALL, C_TOP, C_DECK][SEG_COL[k]]

static func _pier(parent: Node3D, pr: Dictionary) -> void:
	var raw: Array = pr["pts"]
	var w := float(pr["width"])
	var h := w * 0.5
	var foot := float(pr["level"]) - FOOT_BELOW
	var head_r := h + 1.2
	var last: Array = raw[raw.size() - 1]
	var hc := Vector3(float(last[0]), float(last[2]), float(last[1]))
	# the swept part stops inside the round head
	var pts: Array[Vector3] = []
	for p in raw:
		var v := Vector3(float(p[0]), float(p[2]), float(p[1]))
		if Vector2(v.x - hc.x, v.z - hc.z).length() > head_r - 0.6:
			pts.append(v)
	if pts.size() < 2:
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array = []
	for k in pts.size():
		var a := pts[maxi(k - 1, 0)]
		var b := pts[mini(k + 1, pts.size() - 1)]
		var f := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		var rgt := Vector3(-f.z, 0, f.x)
		var ring: Array[Vector3] = []
		for q in _profile(h, pts[k].y, foot):
			ring.append(Vector3(pts[k].x, 0, pts[k].z) + rgt * float(q[0]) + Vector3(0, float(q[1]), 0))
		rings.append(ring)
	for k in range(rings.size() - 1):
		var r0: Array = rings[k]
		var r1: Array = rings[k + 1]
		for s in range(r0.size() - 1):
			_quad(st, r0[s], r0[s + 1], r1[s + 1], r1[s], _seg_col(s))
	# root end face: a fan from the middle of the foot (the profile is star-shaped from there)
	var r0: Array = rings[0]
	var c0: Vector3 = (r0[0] + r0[r0.size() - 1]) * 0.5
	for s in range(r0.size() - 1):
		_tri(st, c0, r0[s + 1], r0[s], C_WALL)
	# the round head: outer wall, parapet ring (open towards the pier), deck disk
	var back := Vector2(pts[pts.size() - 1].x - hc.x, pts[pts.size() - 1].z - hc.z).normalized()
	var gap := asin(clampf((h - PARAPET_W) / head_r, 0.0, 1.0)) + 0.08
	var seg := 32
	for i in seg:
		var a0 := TAU * i / seg
		var a1 := TAU * (i + 1) / seg
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		var dk := hc.y
		var top := dk + PARAPET_H
		var o0 := hc + d0 * (head_r + BATTER)
		var o1 := hc + d1 * (head_r + BATTER)
		o0.y = foot
		o1.y = foot
		var t0 := Vector3(hc.x, top, hc.z) + d0 * head_r
		var t1 := Vector3(hc.x, top, hc.z) + d1 * head_r
		_quad(st, o1, o0, t0, t1, C_WALL)
		var am := Vector2(cos((a0 + a1) * 0.5), sin((a0 + a1) * 0.5))
		var opening := absf(am.angle_to(back)) < gap
		var i0 := Vector3(hc.x, top, hc.z) + d0 * (head_r - PARAPET_W)
		var i1 := Vector3(hc.x, top, hc.z) + d1 * (head_r - PARAPET_W)
		var f0 := Vector3(i0.x, dk, i0.z)
		var f1 := Vector3(i1.x, dk, i1.z)
		if opening:
			_quad(st, t1, t0, f0, f1, C_DECK)        # (sloping lip where the walkway comes in)
		else:
			_quad(st, t1, t0, i0, i1, C_TOP)
			_quad(st, i1, i0, f0, f1, C_TOP)
		_tri(st, Vector3(hc.x, dk, hc.z), f1, f0, C_DECK)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _stone_mat
	mi.name = "pier"
	parent.add_child(mi)
	if pr.has("lighthouse"):
		var li: Dictionary = pr["lighthouse"]
		_lighthouse(parent, hc, float(li["r"]))

static func _lighthouse(parent: Node3D, base: Vector3, r_map: float) -> void:
	var r0 := clampf(r_map * 0.8, 2.0, 3.6)
	var r1 := r0 * 0.72
	var sides := 16
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var y := 0.0
	var band := 0
	for row in range(3,int(TOWER_H)-1,4):
		var radius := lerpf(r0,r1,float(row)/TOWER_H)
		for j in 4:
			var radial := Vector3(cos(PI*0.5*j),0,sin(PI*0.5*j))
			var horizontal := radial.cross(Vector3.UP)
			var c := base + radial*(radius+0.045) + Vector3.UP*row
			var dx := horizontal*0.26
			var dy := Vector3.UP*0.48
			_quad(st,c-dx-dy,c+dx-dy,c+dx+dy,c-dx+dy,Color(0.14,0.21,0.31))
			_quad(st,c+dx-dy,c-dx-dy,c-dx+dy,c+dx+dy,Color(0.14,0.21,0.31))
	while y < TOWER_H - 0.01:
		var y1 := minf(y + BAND_H, TOWER_H)
		var ra := lerpf(r0, r1, y / TOWER_H)
		var rb := lerpf(r0, r1, y1 / TOWER_H)
		var col := C_RED if band % 2 == 1 else C_WHITE
		for i in sides:
			var a0 := TAU * i / sides
			var a1 := TAU * (i + 1) / sides
			var p00 := base + Vector3(cos(a0) * ra, y, sin(a0) * ra)
			var p10 := base + Vector3(cos(a1) * ra, y, sin(a1) * ra)
			var p01 := base + Vector3(cos(a0) * rb, y1, sin(a0) * rb)
			var p11 := base + Vector3(cos(a1) * rb, y1, sin(a1) * rb)
			_quad(st, p10, p00, p01, p11, col)
		y = y1
		band += 1
	var tower := MeshInstance3D.new()
	tower.mesh = st.commit()
	tower.material_override = _stone_mat
	tower.name = "lighthouse"
	parent.add_child(tower)
	# gallery, lantern and dome
	var top := base + Vector3(0, TOWER_H, 0)
	var sp := SurfaceTool.new()
	sp.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rg := r1 + 0.7
	var rl := r1 * 0.62
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		# gallery floor (a thick ring) and its rail
		_quad(sp, top + d0 * r1, top + d1 * r1, top + d1 * rg, top + d0 * rg, C_DARK)
		_quad(sp, top + d1 * rg + Vector3(0, -0.35, 0), top + d0 * rg + Vector3(0, -0.35, 0), top + d0 * rg, top + d1 * rg, C_DARK)
		_quad(sp, top + d1 * rg, top + d0 * rg, top + d0 * rg + Vector3(0, 1.0, 0), top + d1 * rg + Vector3(0, 1.0, 0), C_DARK)
		# dome over the lantern
		var dy := 2.8
		_tri(sp, top + Vector3(0, dy + 1.6, 0), top + d1 * (rl + 0.25) + Vector3(0, dy, 0), top + d0 * (rl + 0.25) + Vector3(0, dy, 0), C_RED.darkened(0.35))
		_quad(sp, top + d0 * (rl + 0.25) + Vector3(0, dy, 0), top + d1 * (rl + 0.25) + Vector3(0, dy, 0),
			top + d1 * rl + Vector3(0, dy - 0.25, 0), top + d0 * rl + Vector3(0, dy - 0.25, 0), C_DARK)
	var gal := MeshInstance3D.new()
	gal.mesh = sp.commit()
	gal.material_override = _plain_mat
	parent.add_child(gal)
	var sg := SurfaceTool.new()
	sg.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		_quad(sg, top + d1 * rl, top + d0 * rl, top + d0 * rl + Vector3(0, 2.6, 0), top + d1 * rl + Vector3(0, 2.6, 0), Color.WHITE)
	var lantern := MeshInstance3D.new()
	lantern.mesh = sg.commit()
	lantern.material_override = _glass_mat
	lantern.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(lantern)
