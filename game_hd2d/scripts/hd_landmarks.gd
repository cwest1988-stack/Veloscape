extends RefCounted
## Landmarks from the map (owner, 10 Dec 2026, on the Coast to Coast: "can you add some features along the way. anything
## that stands out on the map"). From worlds/<slug>/landmarks.json (tools/fetch_landmarks.py): wind turbines (blades
## turning), radio / phone masts (red light on top of the tall ones), old chimneys, lighthouses, named stone towers,
## clock towers, obelisks, wayside crosses, castles (from their outline), stone circles, stadiums and viaducts the route
## passes but doesn't ride. Built by water.gd after the river bridges; journeys: the section owning a landmark draws it.
## --no-landmarks turns them off.

const P := preload("res://scripts/hd_pier.gd")
const B := preload("res://scripts/hd_river_bridges.gd")

const WIND_FROM := Vector3(-0.92, 0.0, 0.38)  # the prevailing wind, from the west-south-west (turbines face into it)
const C_TURBINE := Color(0.93, 0.94, 0.95)
const C_GALV := Color(0.55, 0.57, 0.60)
const C_STONE := Color(0.72, 0.68, 0.62)
const C_DARKSTONE := Color(0.50, 0.47, 0.44)
const C_SANDSTONE := Color(0.82, 0.66, 0.52)
const C_ROOF := Color(0.30, 0.32, 0.36)
const C_CLOCK := Color(0.95, 0.93, 0.86)
const C_HANDS := Color(0.08, 0.08, 0.10)
const C_CLAD := Color(0.88, 0.89, 0.90)
const C_SEATS := Color(0.78, 0.16, 0.14)
const C_PITCH := Color(0.28, 0.52, 0.24)

class Spinner extends Node3D:
	var speed := 1.4
	func _process(dt: float) -> void:
		rotate_object_local(Vector3.BACK, speed * dt)

static var _red_mat: StandardMaterial3D = null

static func build_into(parent: Node3D, world: WorldData) -> void:
	if OS.get_cmdline_user_args().has("--no-landmarks"):
		return
	var p := world.dir.path_join("landmarks.json")
	if not FileAccess.file_exists(p):
		return
	var j = JSON.parse_string(FileAccess.get_file_as_string(p))
	if not (j is Dictionary):
		return
	P._materials()
	if _red_mat == null:
		_red_mat = StandardMaterial3D.new()
		_red_mat.albedo_color = Color(1.0, 0.1, 0.06)
		_red_mat.emission_enabled = true
		_red_mat.emission = Color(1.0, 0.08, 0.04)
		_red_mat.emission_energy_multiplier = 3.0
	var root := Node3D.new()
	root.name = "landmarks"
	parent.add_child(root)
	var counts := {}
	for it in j.get("items", []):
		var x := float(it["x"])
		var z := float(it["z"])
		if not world.j_owner.is_empty() and not world.owns_xz(x, z):
			continue
		var k := str(it["kind"])
		if k == "lighthouse" and _near_pier_light(world, x, z):
			continue      # Roker's lighthouses: hd_pier.gd draws them
		var ok := true
		match k:
			"turbine":
				_turbine(root, world, it)
			"mast":
				_mast(root, world, it)
			"chimney":
				_chimney(root, world, it)
			"lighthouse":
				P._lighthouse(root, Vector3(x, _g(world, x, z), z), 3.0)
			"tower":
				_tower(root, world, it, false)
			"clock":
				_tower(root, world, it, true)
			"monument":
				_obelisk(root, world, it)
			"cross":
				_cross(root, world, it)
			"castle":
				_castle(root, world, it)
			"stones":
				_stones(root, world, it)
			"stadium":
				_stadium(root, world, it)
			"viaduct":
				_viaduct(root, world, it)
			_:
				ok = false
		if ok:
			counts[k] = int(counts.get(k, 0)) + 1
	print("HD landmarks: ", counts)

static func _g(world: WorldData, x: float, z: float) -> float:
	var ij := Vector2i(int(floor(x / world.tile_size)), int(floor(z / world.tile_size)))
	if world.tile_exists(ij):
		world.load_tile_heights(ij)
	return world.height_at(x, z)

static func _near_pier_light(world: WorldData, x: float, z: float) -> bool:
	for li in world.manifest.get("lighthouses", []):
		if Vector2(float(li["x"]) - x, float(li["z"]) - z).length() < 80.0:
			return true
	for pr in world.manifest.get("piers", []):
		for q in pr["pts"]:
			if Vector2(float(q[0]) - x, float(q[1]) - z).length() < 80.0:
				return true
	return false

static func _h(a: float, b := 0.0) -> float:
	return fposmod(sin(a * 12.9898 + b * 78.233) * 43758.5453, 1.0)

static func _mesh(parent: Node3D, st: SurfaceTool, mat: Material, nm: String, shadows := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.name = nm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

static func _st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st

## A tapered round (or many-sided) column from base up h, radius r0 -> r1; with a top cap.
static func _cyl(st: SurfaceTool, base: Vector3, h: float, r0: float, r1: float, sides: int, col: Color, cap := true) -> void:
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		P._quad(st, base + d1 * r0, base + d0 * r0, base + d0 * r1 + Vector3(0, h, 0), base + d1 * r1 + Vector3(0, h, 0), col)
		if cap:
			P._tri(st, base + Vector3(0, h, 0), base + d1 * r1 + Vector3(0, h, 0), base + d0 * r1 + Vector3(0, h, 0), col)

static func _boxy(st: SurfaceTool, c: Vector3, hx: float, hy: float, hz: float, col: Color) -> void:
	B._box(st, c, Vector3.RIGHT, Vector3.BACK, Vector3.UP, hx, hz, hy, col)

## A small glowing red light (aircraft warning) at p.
static func _red_light(parent: Node3D, p: Vector3, r: float) -> void:
	var st := _st()
	_boxy(st, p, r, r, r, Color.WHITE)
	_mesh(parent, st, _red_mat, "warning_light", false)

# --------------------------------------------------------------------------------------------------------- turbines
static func _turbine(parent: Node3D, world: WorldData, it: Dictionary) -> void:
	var x := float(it["x"])
	var z := float(it["z"])
	var base := Vector3(x, _g(world, x, z) - 0.5, z)
	var tag := float(it.get("h", 0.0))
	var hub := 60.0
	if tag >= 25.0 and tag <= 140.0:
		hub = tag
	elif tag > 140.0:
		hub = tag * 0.65          # a tip height
	var R := float(it.get("rotor", 0.0)) * 0.5
	if R < 8.0:
		R = hub * 0.45
	var k := hub / 60.0
	var st := _st()
	_cyl(st, base, hub, 2.1 * k, 1.25 * k, 16, C_TURBINE)
	# nacelle along the wind, hub on the upwind end
	var a := WIND_FROM.rotated(Vector3.UP, (_h(x, z) - 0.5) * 0.3).normalized()
	var s := a.cross(Vector3.UP).normalized()
	var top := base + Vector3(0, hub + 1.6 * k, 0)
	B._box(st, top - a * 1.2 * k, a, s, Vector3.UP, 4.5 * k, 1.6 * k, 1.7 * k, C_TURBINE)
	_mesh(parent, st, P._plain_mat, "turbine")
	var hubp := top + a * 3.6 * k
	var sp := Spinner.new()
	sp.name = "rotor"
	sp.speed = 1.1 + _h(z, x) * 0.6
	parent.add_child(sp)
	sp.global_transform = Transform3D(Basis(s, Vector3.UP, a), hubp)
	sp.rotate_object_local(Vector3.BACK, _h(x * 3.0, z) * TAU)
	var bl := _st()
	# nose cone
	for i in 10:
		var a0 := TAU * i / 10.0
		var a1 := TAU * (i + 1) / 10.0
		var r := 1.3 * k
		P._tri(bl, Vector3(0, 0, 2.2 * k), Vector3(cos(a1) * r, sin(a1) * r, 0), Vector3(cos(a0) * r, sin(a0) * r, 0), C_TURBINE)
	for b in 3:
		var ang := TAU * b / 3.0
		var d := Vector3(cos(ang), sin(ang), 0)
		var w := Vector3(-sin(ang), cos(ang), 0)
		var r0 := 1.0 * k
		var c0 := 1.6 * k
		var c1 := 0.35 * k
		var t := 0.35 * k
		var p0 := d * r0
		var p1 := d * R
		var pm := d * (R * 0.25)
		# root to widest chord (a quarter out), then tapering to the tip; thin slab, twisted a little at the root
		for seg in [[p0, pm, c0 * 0.6, c0], [pm, p1, c0, c1]]:
			var qa: Vector3 = seg[0]
			var qb: Vector3 = seg[1]
			var ca: float = seg[2]
			var cb: float = seg[3]
			var f := Vector3(0, 0, t)
			P._quad(bl, qa - w * ca * 0.3 + f, qb - w * cb * 0.3 + f, qb + w * cb * 0.7 + f, qa + w * ca * 0.7 + f, C_TURBINE)
			P._quad(bl, qa + w * ca * 0.7 - f, qb + w * cb * 0.7 - f, qb - w * cb * 0.3 - f, qa - w * ca * 0.3 - f, C_TURBINE)
			P._quad(bl, qa + w * ca * 0.7 + f, qb + w * cb * 0.7 + f, qb + w * cb * 0.7 - f, qa + w * ca * 0.7 - f, C_TURBINE)
			P._quad(bl, qa - w * ca * 0.3 - f, qb - w * cb * 0.3 - f, qb - w * cb * 0.3 + f, qa - w * ca * 0.3 + f, C_TURBINE)
	var bm := MeshInstance3D.new()
	bm.mesh = bl.commit()
	bm.material_override = P._plain_mat
	sp.add_child(bm)

# ------------------------------------------------------------------------------------------------------------ masts
static func _mast(parent: Node3D, world: WorldData, it: Dictionary) -> void:
	var x := float(it["x"])
	var z := float(it["z"])
	var base := Vector3(x, _g(world, x, z) - 0.3, z)
	var h := float(it.get("h", 0.0))
	if h <= 3.0:
		h = 18.0 if float(it.get("dist", 9999.0)) < 400.0 else 32.0    # phone masts in towns, radio masts out on the hills
	var st := _st()
	if h < 25.0:
		# monopole with a triangular head of antenna panels
		_cyl(st, base, h, 0.42, 0.28, 10, C_GALV)
		for i in 3:
			var ang := TAU * i / 3.0 + _h(x, z)
			var d := Vector3(cos(ang), 0, sin(ang))
			var c := base + Vector3(0, h - 1.4, 0) + d * 0.75
			B._box(st, c, d, d.cross(Vector3.UP), Vector3.UP, 0.12, 0.18, 1.3, C_TURBINE)
			B._member(st, base + Vector3(0, h - 0.6, 0), c + Vector3(0, 0.8, 0), 0.08, 0.08, C_GALV)
		_mesh(parent, st, P._plain_mat, "phone_mast")
		return
	# lattice tower: three legs tapering in, rings and diagonals every bay
	var r0 := clampf(h * 0.06, 1.2, 4.0)
	var r1 := 0.55
	var bay := clampf(h / 10.0, 2.5, 5.0)
	var n := int(ceil(h / bay))
	var turn := _h(z, x) * TAU
	for i in n:
		var y0 := h * i / n
		var y1 := h * (i + 1) / n
		var ra := lerpf(r0, r1, y0 / h)
		var rb := lerpf(r0, r1, y1 / h)
		for l in 3:
			var a0 := turn + TAU * l / 3.0
			var a1 := turn + TAU * (l + 1) / 3.0
			var p00 := base + Vector3(cos(a0) * ra, y0, sin(a0) * ra)
			var p01 := base + Vector3(cos(a0) * rb, y1, sin(a0) * rb)
			var p11 := base + Vector3(cos(a1) * rb, y1, sin(a1) * rb)
			var p10 := base + Vector3(cos(a1) * ra, y0, sin(a1) * ra)
			B._member(st, p00, p01, 0.22, 0.22, C_GALV)
			B._member(st, p01, p11, 0.1, 0.1, C_GALV)
			B._member(st, p00, p11, 0.08, 0.08, C_GALV)
			B._member(st, p10, p01, 0.08, 0.08, C_GALV)
	# antennas and a dish near the top
	var top := base + Vector3(0, h, 0)
	_cyl(st, top, 4.0, 0.12, 0.08, 6, C_GALV)
	for i in 3:
		var ang := turn + TAU * i / 3.0 + 0.5
		var d := Vector3(cos(ang), 0, sin(ang))
		B._box(st, top + Vector3(0, -2.0, 0) + d * (r1 + 0.4), d, d.cross(Vector3.UP), Vector3.UP, 0.15, 0.25, 1.3, C_TURBINE)
	_cyl(st, top + Vector3(0, -5.0, 0) + Vector3(cos(turn), 0, sin(turn)) * (r1 + 0.6), 0.2, 0.9, 0.9, 12, C_TURBINE)
	_mesh(parent, st, P._plain_mat, "radio_mast")
	_red_light(parent, top + Vector3(0, 4.2, 0), 0.35)

# --------------------------------------------------------------------------------------------- chimneys and towers
static func _centre(world: WorldData, it: Dictionary) -> Vector3:
	var x := float(it["x"])
	var z := float(it["z"])
	return Vector3(x, _g(world, x, z), z)

static func _chimney(parent: Node3D, world: WorldData, it: Dictionary) -> void:
	var base := _centre(world, it) - Vector3(0, 0.5, 0)
	var nm := str(it.get("name", "")).to_lower()
	var h := float(it.get("h", 0.0))
	if h <= 3.0:
		h = 30.0 if nm.contains("candle") else 16.0
	var r0 := clampf(h * 0.075, 0.9, 2.6)
	var r1 := r0 * 0.68
	var st := _st()
	var col := C_SANDSTONE if nm.contains("candle") else C_DARKSTONE
	_cyl(st, base, h, r0, r1, 12, col, false)
	_cyl(st, base + Vector3(0, h, 0), 0.9, r1 * 1.22, r1 * 1.22, 12, col.darkened(0.2), false)    # the cap band
	_cyl(st, base, 1.2, r0 * 1.3, r0 * 1.25, 12, col.darkened(0.1))                             # the plinth
	if nm.contains("candle"):
		# Whitehaven's Candle Stick: a stone "flame" on top
		_cyl(st, base + Vector3(0, h + 0.9, 0), h * 0.12, r1 * 1.1, 0.05, 12, col.lightened(0.1))
	else:
		# the dark flue opening
		for i in 12:
			var a0 := TAU * i / 12.0
			var a1 := TAU * (i + 1) / 12.0
			P._tri(st, base + Vector3(0, h + 0.85, 0), base + Vector3(cos(a1) * r1, h + 0.85, sin(a1) * r1),
				base + Vector3(cos(a0) * r1, h + 0.85, sin(a0) * r1), Color(0.08, 0.07, 0.07))
	_mesh(parent, st, P._stone_mat, "chimney")

## Battlements: merlons along a top edge from a to b (outward side s).
static func _merlons(st: SurfaceTool, a: Vector3, b: Vector3, thick: float, col: Color) -> void:
	var L := Vector2(b.x - a.x, b.z - a.z).length()
	if L < 1.0:
		return
	var d := (b - a) / L
	var s := d.cross(Vector3.UP).normalized()
	var n := int(floor(L / 1.6))
	for i in n:
		var t := (i + 0.5) / n
		var c := a.lerp(b, t) + Vector3(0, 0.5, 0)
		B._box(st, c, d, s, Vector3.UP, minf(0.45, L / n * 0.3), thick * 0.5, 0.5, col)

static func _tower(parent: Node3D, world: WorldData, it: Dictionary, clock: bool) -> void:
	var c := _centre(world, it)
	var h := float(it.get("h", 0.0))
	if h <= 3.0:
		h = 15.0 if clock else 10.0
	var hw := 1.8 if clock else 2.4
	var base := c - Vector3(0, 0.6, 0)
	var st := _st()
	var col := C_SANDSTONE if clock else C_STONE
	_boxy(st, base + Vector3(0, h * 0.5, 0), hw, h * 0.5, hw, col)
	_boxy(st, base + Vector3(0, 0.8, 0), hw + 0.3, 0.8, hw + 0.3, col.darkened(0.15))    # plinth
	# Raised stone string courses, narrow slit lights and corner quoins.
	for level in range(4, int(minf(h - 2.8, 64.0)), 3):
		_boxy(st, base + Vector3.UP * level, hw+0.1, 0.1, hw+0.1, col.darkened(0.24))
		for sign_x in [-1.0,1.0]:
			_boxy(st, base + Vector3(hw*sign_x,level-0.91,0),0.07,0.54,0.17,C_ROOF)
			_boxy(st, base + Vector3(0,level-0.91,hw*sign_x),0.17,0.54,0.07,C_ROOF)
			for sign_z in [-1.0,1.0]:
				_boxy(st, base + Vector3(hw*sign_x,level-1.45,hw*sign_z),0.18,1.42,0.18,C_SANDSTONE)
	# door on the side towards the south
	_boxy(st, base + Vector3(0, 1.6, hw + 0.02), 0.55, 1.1, 0.04, Color(0.18, 0.12, 0.08))
	if clock:
		var top := base + Vector3(0, h, 0)
		_boxy(st, top + Vector3(0, 0.25, 0), hw + 0.25, 0.25, hw + 0.25, col.darkened(0.15))
		# pyramid roof
		var r := hw + 0.25
		var apex := top + Vector3(0, 0.5 + h * 0.25, 0)
		var cs := [Vector3(-r, 0.5, -r), Vector3(r, 0.5, -r), Vector3(r, 0.5, r), Vector3(-r, 0.5, r)]
		for i in 4:
			P._tri(st, apex, top + cs[(i + 1) % 4], top + cs[i], C_ROOF)
		_mesh(parent, st, P._stone_mat, "clock_tower")
		# four clock faces
		var cf := _st()
		for i in 4:
			var ang := TAU * i / 4.0
			var n := Vector3(sin(ang), 0, cos(ang))
			var s := n.cross(Vector3.UP)
			var fc := base + Vector3(0, h - 1.6, 0) + n * (hw + 0.03)
			for k in 16:
				var a0 := TAU * k / 16.0
				var a1 := TAU * (k + 1) / 16.0
				P._tri(cf, fc, fc + (s * cos(a0) + Vector3.UP * sin(a0)) * 0.9, fc + (s * cos(a1) + Vector3.UP * sin(a1)) * 0.9, C_CLOCK)
			B._box(cf, fc + n * 0.02 + Vector3(0, 0.3, 0), Vector3.UP, s, n, 0.3, 0.05, 0.01, C_HANDS)
			B._box(cf, fc + n * 0.02 + s * 0.22, s, Vector3.UP, n, 0.22, 0.05, 0.01, C_HANDS)
		_mesh(parent, cf, P._plain_mat, "clock_faces", false)
		return
	var t := base + Vector3(0, h, 0)
	var r2 := hw
	var cs2 := [t + Vector3(-r2, 0, -r2), t + Vector3(r2, 0, -r2), t + Vector3(r2, 0, r2), t + Vector3(-r2, 0, r2)]
	for i in 4:
		_merlons(st, cs2[i], cs2[(i + 1) % 4], 0.5, col)
	_mesh(parent, st, P._stone_mat, "tower")

static func _obelisk(parent: Node3D, world: WorldData, it: Dictionary) -> void:
	var base := _centre(world, it) - Vector3(0, 0.3, 0)
	var h := float(it.get("h", 0.0))
	if h <= 2.0:
		h = 6.5
	var st := _st()
	_boxy(st, base + Vector3(0, 0.35, 0), 1.6, 0.35, 1.6, C_DARKSTONE)
	_boxy(st, base + Vector3(0, 1.1, 0), 1.0, 0.45, 1.0, C_STONE)
	var y0 := 1.55
	var w0 := 0.55
	var w1 := 0.36
	var y1 := h - 0.6
	var c0 := [Vector3(-w0, y0, -w0), Vector3(w0, y0, -w0), Vector3(w0, y0, w0), Vector3(-w0, y0, w0)]
	var c1 := [Vector3(-w1, y1, -w1), Vector3(w1, y1, -w1), Vector3(w1, y1, w1), Vector3(-w1, y1, w1)]
	for i in 4:
		var j := (i + 1) % 4
		P._quad(st, base + c0[j], base + c0[i], base + c1[i], base + c1[j], C_STONE)
		P._tri(st, base + Vector3(0, h, 0), base + c1[j], base + c1[i], C_STONE)
	_mesh(parent, st, P._stone_mat, "monument")

static func _cross(parent: Node3D, world: WorldData, it: Dictionary) -> void:
	var base := _centre(world, it) - Vector3(0, 0.2, 0)
	var st := _st()
	for k in 3:
		var w := 1.4 - k * 0.4
		_boxy(st, base + Vector3(0, 0.15 + k * 0.3, 0), w, 0.15, w, C_DARKSTONE)
	_boxy(st, base + Vector3(0, 0.9 + 1.3, 0), 0.18, 1.3, 0.18, C_STONE)
	var ang := _h(base.x, base.z) * PI
	B._box(st, base + Vector3(0, 2.9, 0), Vector3(cos(ang), 0, sin(ang)), Vector3(-sin(ang), 0, cos(ang)), Vector3.UP, 0.6, 0.16, 0.16, C_STONE)
	_mesh(parent, st, P._stone_mat, "cross")

static func _stones(parent: Node3D, world: WorldData, it: Dictionary) -> void:
	var c := _centre(world, it)
	var nm := str(it.get("name", "")).to_lower()
	var big := nm.contains("long meg") or nm.contains("castlerigg")
	var R := 22.0 if big else 6.0
	var n := 22 if big else 12
	var st := _st()
	for i in n:
		var ang := TAU * (i + _h(c.x, i) * 0.4) / n
		var p := c + Vector3(cos(ang) * R, 0, sin(ang) * R)
		p.y = _g(world, p.x, p.z) - 0.2
		var h := (0.7 + _h(i, c.z) * 1.2) * (1.4 if big else 1.0)
		var w := 0.35 + _h(c.x, i * 3.0) * 0.4
		var d := Vector3(cos(ang + 1.0), 0, sin(ang + 1.0))
		var up := Vector3(_h(i, 1.0) - 0.5, 4.0, _h(i, 2.0) - 0.5).normalized()
		B._box(st, p + up * h * 0.5, d, d.cross(up).normalized(), up, w, 0.3, h * 0.5, C_STONE.darkened(_h(i, 5.0) * 0.25))
	_mesh(parent, st, P._stone_mat, "stone_circle")

# -------------------------------------------------------------------------------------------------- outlines
static func _poly(it: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in it.get("pts", []):
		out.append(Vector2(float(q[0]), float(q[1])))
	return out

static func _area(p: PackedVector2Array) -> float:
	var a := 0.0
	for i in p.size():
		var q := p[(i + 1) % p.size()]
		a += p[i].x * q.y - q.x * p[i].y
	return absf(a) * 0.5

## A block on the outline: walls from the lowest ground under it up to `h`, a flat roof (triangulated outline).
static func _extrude(st: SurfaceTool, world: WorldData, poly: PackedVector2Array, y0: float, h: float, wall: Color, roof: Color) -> void:
	var n := poly.size()
	for i in n:
		var a := poly[i]
		var b := poly[(i + 1) % n]
		P._quad(st, Vector3(a.x, y0 - 3.0, a.y), Vector3(b.x, y0 - 3.0, b.y), Vector3(b.x, y0 + h, b.y), Vector3(a.x, y0 + h, a.y), wall)
	var tri := Geometry2D.triangulate_polygon(poly)
	for i in range(0, tri.size(), 3):
		var p0 := poly[tri[i]]
		var p1 := poly[tri[i + 1]]
		var p2 := poly[tri[i + 2]]
		P._tri(st, Vector3(p0.x, y0 + h, p0.y), Vector3(p2.x, y0 + h, p2.y), Vector3(p1.x, y0 + h, p1.y), roof)

static func _castle(parent: Node3D, world: WorldData, it: Dictionary) -> void:
	var poly := _poly(it)
	if poly.size() < 3:
		return
	var y0 := 1e9
	for q in poly:
		y0 = minf(y0, _g(world, q.x, q.y))
	var h := float(it.get("h", 0.0))
	if h <= 3.0:
		h = 12.0
	var st := _st()
	_extrude(st, world, poly, y0, h, C_STONE, C_DARKSTONE)
	var n := poly.size()
	for i in n:
		_merlons(st, Vector3(poly[i].x, y0 + h, poly[i].y), Vector3(poly[(i + 1) % n].x, y0 + h, poly[(i + 1) % n].y), 0.6, C_STONE)
		var span := poly[i].distance_to(poly[(i+1)%n])
		var slots := clampi(int(span/3.8),0,16)
		for j in slots:
			var q := poly[i].lerp(poly[(i+1)%n],(j+0.5)/float(slots))
			_boxy(st,Vector3(q.x,y0+h-2.25,q.y),0.15,0.77,0.15,C_ROOF)
	# towers at the sharpest corners (up to four)
	var corners := []
	for i in n:
		var a := (poly[i] - poly[(i - 1 + n) % n]).normalized()
		var b := (poly[(i + 1) % n] - poly[i]).normalized()
		corners.append([absf(a.angle_to(b)), i])
	corners.sort_custom(func(p, q): return p[0] > q[0])
	for c in corners.slice(0, 4):
		var q := poly[int(c[1])]
		var tb := Vector3(q.x, y0, q.y)
		_boxy(st, tb + Vector3(0, (h + 4.0) * 0.5 - 1.5, 0), 3.0, (h + 4.0) * 0.5 + 1.5, 3.0, C_STONE.darkened(0.05))
		var t := tb + Vector3(0, h + 4.0, 0)
		var cs := [t + Vector3(-3, 0, -3), t + Vector3(3, 0, -3), t + Vector3(3, 0, 3), t + Vector3(-3, 0, 3)]
		for k in 4:
			_merlons(st, cs[k], cs[(k + 1) % 4], 0.5, C_STONE)
	_mesh(parent, st, P._stone_mat, "castle")

static func _stadium(parent: Node3D, world: WorldData, it: Dictionary) -> void:
	var poly := _poly(it)
	if poly.size() < 3:
		return
	var y0 := 1e9
	var ctr := Vector2.ZERO
	for q in poly:
		y0 = minf(y0, _g(world, q.x, q.y))
		ctr += q
	ctr /= poly.size()
	var area := _area(poly)
	var st := _st()
	var n := poly.size()
	if area > 20000.0 or float(it.get("h", 0.0)) > 15.0:
		# a big bowl: clad outer wall, red seats sloping down inside, a roof band over the seats
		var H := float(it.get("h", 0.0))
		if H <= 15.0:
			H = 28.0
		var inner := PackedVector2Array()
		var roof := PackedVector2Array()
		for q in poly:
			var d := q - ctr
			var L := d.length()
			inner.append(ctr + d * maxf(0.3, 1.0 - 32.0 / maxf(L, 1.0)))
			roof.append(ctr + d * maxf(0.35, 1.0 - 26.0 / maxf(L, 1.0)))
		for i in n:
			var j := (i + 1) % n
			var a := Vector3(poly[i].x, y0, poly[i].y)
			var b := Vector3(poly[j].x, y0, poly[j].y)
			P._quad(st, a - Vector3(0, 3, 0), b - Vector3(0, 3, 0), b + Vector3(0, H, 0), a + Vector3(0, H, 0), C_CLAD)
			P._quad(st, a + Vector3(0, H - 3.0, 0) * 1.0, b + Vector3(0, H - 3.0, 0), b + Vector3(0, H - 2.0, 0), a + Vector3(0, H - 2.0, 0), C_SEATS)
			var bays := clampi(int(a.distance_to(b)/5.5),0,24)
			for bay in bays:
				var column := a.lerp(b,(bay+0.5)/float(bays))
				_boxy(st,column+Vector3.UP*(H*0.5),0.31,H*0.5,0.31,C_ROOF)
				_boxy(st,column+Vector3.UP*(H-1.48),0.48,0.34,0.48,C_SEATS)
			var ia := Vector3(inner[i].x, y0 + 3.0, inner[i].y)
			var ib := Vector3(inner[j].x, y0 + 3.0, inner[j].y)
			P._quad(st, ia, ib, b + Vector3(0, H - 5.0, 0), a + Vector3(0, H - 5.0, 0), C_SEATS)
			P._quad(st, Vector3(ia.x, y0 - 1.0, ia.z), Vector3(ib.x, y0 - 1.0, ib.z), ib, ia, C_CLAD.darkened(0.3))
			var ra := Vector3(roof[i].x, y0 + H + 1.0, roof[i].y)
			var rb := Vector3(roof[j].x, y0 + H + 1.0, roof[j].y)
			P._quad(st, a + Vector3(0, H, 0), b + Vector3(0, H, 0), rb, ra, C_CLAD.darkened(0.08))
		var tri := Geometry2D.triangulate_polygon(inner)
		for i in range(0, tri.size(), 3):
			var p0 := inner[tri[i]]
			var p1 := inner[tri[i + 1]]
			var p2 := inner[tri[i + 2]]
			P._tri(st, Vector3(p0.x, y0 + 0.15, p0.y), Vector3(p2.x, y0 + 0.15, p2.y), Vector3(p1.x, y0 + 0.15, p1.y), C_PITCH)
		_mesh(parent, st, P._plain_mat, "stadium")
		return
	# a local ground: one covered grandstand along the longest side, floodlights at four corners
	var best := 0
	var bl := 0.0
	for i in n:
		var L := poly[i].distance_to(poly[(i + 1) % n])
		if L > bl:
			bl = L
			best = i
	var a2 := poly[best]
	var b2 := poly[(best + 1) % n]
	var d2 := (b2 - a2).normalized()
	var inward := Vector2(-d2.y, d2.x)
	if inward.dot(ctr - a2) < 0.0:
		inward = -inward
	var L2 := minf(bl * 0.6, 80.0)
	var mid := (a2 + b2) * 0.5 + inward * 6.0
	var dir3 := Vector3(d2.x, 0, d2.y)
	var in3 := Vector3(inward.x, 0, inward.y)
	var c3 := Vector3(mid.x, y0, mid.y)
	B._box(st, c3 + Vector3(0, 3.0, 0) - in3 * 3.0, dir3, in3, Vector3.UP, L2 * 0.5, 1.0, 5.0, C_CLAD)       # back wall
	var s0 := c3 - in3 * 3.0
	P._quad(st, s0 - dir3 * L2 * 0.5 + Vector3(0, 6.5, 0), s0 + dir3 * L2 * 0.5 + Vector3(0, 6.5, 0),
		s0 + dir3 * L2 * 0.5 + in3 * 9.0 + Vector3(0, 1.0, 0), s0 - dir3 * L2 * 0.5 + in3 * 9.0 + Vector3(0, 1.0, 0), C_SEATS)
	P._quad(st, s0 - dir3 * L2 * 0.5 + Vector3(0, 8.0, 0), s0 + dir3 * L2 * 0.5 + Vector3(0, 8.0, 0),
		s0 + dir3 * L2 * 0.5 + in3 * 11.0 + Vector3(0, 8.6, 0), s0 - dir3 * L2 * 0.5 + in3 * 11.0 + Vector3(0, 8.6, 0), C_ROOF)
	_mesh(parent, st, P._plain_mat, "grandstand")
	var fl := _st()
	for q: float in [0.15, 0.85]:
		for side: float in [0.0, 1.0]:
			var e: Vector2 = a2.lerp(b2, q) + inward * (side * minf(70.0, sqrt(area) * 0.8))
			var b := Vector3(e.x, _g(world, e.x, e.y) - 0.3, e.y)
			_cyl(fl, b, 18.0, 0.35, 0.22, 8, C_GALV)
			_boxy(fl, b + Vector3(0, 18.6, 0), 1.4, 0.7, 0.3, C_GALV)
	_mesh(parent, fl, P._plain_mat, "floodlights")

# --------------------------------------------------------------------------------------------------------- viaducts
static func _viaduct(parent: Node3D, world: WorldData, it: Dictionary) -> void:
	var raw: Array = it.get("pts", [])
	if raw.size() < 2:
		return
	var line: Array[Vector2] = []
	for q in raw:
		line.append(Vector2(float(q[0]), float(q[1])))
	# resample every metre
	var pts: Array[Vector2] = [line[0]]
	for i in range(1, line.size()):
		var a := line[i - 1]
		var b := line[i]
		var L := a.distance_to(b)
		var k := maxi(1, int(L))
		for m in range(1, k + 1):
			pts.append(a.lerp(b, float(m) / k))
	var n := pts.size()
	var gy := PackedFloat32Array()
	gy.resize(n)
	for i in n:
		gy[i] = _g(world, pts[i].x, pts[i].y)
	var deck := maxf(gy[0], gy[n - 1]) + 0.5
	for i in n:
		deck = maxf(deck, gy[i] + 1.0)
	if deck - gy[0] > 12.0 and deck - gy[n - 1] > 12.0:
		deck = maxf(gy[0], gy[n - 1]) + 0.5   # a lump in the middle: keep the ends' level, let the hill through
	var hw := 3.6 if bool(it.get("rail", false)) else 2.6
	var span := 18.0
	var st := _st()
	var col := C_SANDSTONE if not bool(it.get("rail", false)) else C_STONE
	for i in range(0, n - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var d := Vector3(b.x - a.x, 0, b.y - a.y).normalized()
		var s := d.cross(Vector3.UP).normalized()
		var c := Vector3((a.x + b.x) * 0.5, 0, (a.y + b.y) * 0.5)
		var g := minf(gy[i], gy[i + 1])
		var sv := float(i) + 0.5
		var u := fposmod(sv, span) - span * 0.5            # -9..9 along each span, pier at |u| > 7.5
		var bottom := g - 2.0
		if deck - g > 5.0 and absf(u) < span * 0.5 - 1.5:
			var r := span * 0.5 - 1.5
			var spring := deck - 2.0 - r
			bottom = maxf(spring + sqrt(maxf(r * r - u * u, 0.0)), g - 2.0)
		if deck - bottom < 0.3:
			continue
		var mid := (deck + bottom) * 0.5
		B._box(st, Vector3(c.x, mid, c.z), d, s, Vector3.UP, 0.52, hw, (deck - bottom) * 0.5, col.darkened(_h(float(int(sv / span)), 3.0) * 0.08))
		# parapets
		for sd in [-1.0, 1.0]:
			B._box(st, Vector3(c.x, deck + 0.5, c.z) + s * (hw - 0.25) * sd, d, s, Vector3.UP, 0.52, 0.25, 0.5, col.darkened(0.12))
	_mesh(parent, st, P._stone_mat, "viaduct")
