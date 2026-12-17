extends Node3D
## HD-2D: parked cars on house drives (owner, 28 Nov 2026, reference picture of a suburban street: "make
## new models if needed"). A small British hatchback built here in code (no file): body in one of a few
## paint colours, dark glass, black tyres, lights. One stands on about six drives in ten
## (WorldData.pave_drops kind 1 = a drive's dropped kerb), a car's length behind the pavement, nose to
## the road or to the house. Rebuilt whenever a world loads (main._load_world).

const SHADER := preload("res://shaders/hd_car.gdshader")
const SHARE := 0.6
const PAINTS := [Color(0.50, 0.045, 0.04), Color(0.78, 0.78, 0.75), Color(0.40, 0.42, 0.45), Color(0.06, 0.13, 0.36),
	Color(0.03, 0.03, 0.035), Color(0.17, 0.18, 0.19), Color(0.06, 0.18, 0.11), Color(0.62, 0.50, 0.10)]
const BODY := Color(1, 1, 1, 1)          # vertex alpha 1 = takes the car's paint colour
const GLASS := Color(0.035, 0.05, 0.075, 0)
const TYRE := Color(0.012, 0.012, 0.014, 0)
const TRIM := Color(0.03, 0.03, 0.035, 0)
const LAMP := Color(0.85, 0.82, 0.70, 0)
const TAIL := Color(0.55, 0.03, 0.02, 0)

var _mesh: ArrayMesh
const VERGE_TREE := 1.2       # m: a grass verge this wide between kerb and footway takes a street tree
const GARDEN_SHARE := 95     # % of the other street-tree places: a tree in the front garden instead
const GARDEN_BACK := 1.6      # m behind the back of the footway (past the garden wall / hedge line)
var tree_stats := {}

# ------------------------------------------------------------------ pixel-art cars (29 Nov 2026)
## Owner: "better pixel cars on drives". Five ordinary British cars (hatch, estate, compact SUV, saloon, small van)
## from tools/make_car_pixel_art.py: assets/models_hd2d/cars/cars.json (near + far meshes) and cars.png (atlas,
## 32 texels / m, paint in grey with alpha 1), drawn by hd_car_px.gdshader with each car's paint in the custom
## data. Type and paint are dealt by a hash of where the car stands, so they are the same every ride. MultiMeshes
## per type and CAR_CHUNK of road: near within CAR_NEAR, far version to CAR_FAR. --old-cars = the code hatchback.
const CarShader := preload("res://shaders/hd_car_px.gdshader")
const CAR_KINDS := ["sport", "hatch", "ev", "suv", "van", "estate", "saloon"]
const CAR_KIND_W := [20, 20, 16, 18, 8, 10, 8]    # sport = the owner's GIF car (matt dark grey, copper accents), 1 in 5
const SPORT_PAINT := Color(0.042, 0.044, 0.047, 1.0)   # alpha 1 = matt paint (hd_car_px.gdshader); off the GIF frames
## The owner's stills (30 Nov 2026) came in one colour each: about half of those cars keep it.
const KIND_PAINT := {"ev": Color(0.31, 0.43, 0.60), "suv": Color(0.07, 0.33, 0.35), "van": Color(0.40, 0.41, 0.45)}
const CAR_PAINTS := [[Color(0.50, 0.51, 0.52), 22], [Color(0.17, 0.18, 0.19), 16], [Color(0.025, 0.025, 0.028), 14],
	[Color(0.78, 0.78, 0.76), 15], [Color(0.03, 0.06, 0.18), 11], [Color(0.45, 0.03, 0.025), 9],
	[Color(0.03, 0.09, 0.05), 4], [Color(0.30, 0.17, 0.07), 3], [Color(0.20, 0.32, 0.45), 3], [Color(0.33, 0.30, 0.25), 3]]
const CAR_CHUNK := 60.0
const CAR_NEAR := 95.0
const CAR_FAR := 900.0
static var _cars := {}                 # kind -> {L, W, H, near: ArrayMesh, far: ArrayMesh}
var old_cars := false
var _car_groups := {}                  # "kind:chunk" -> {kind, xf: [], cols: []}
var car_counts := {}

static func _load_cars() -> bool:
	if not _cars.is_empty():
		return true
	var dir := Settings.assets_dir().path_join("models_hd2d/cars")
	var data = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("cars.json")))
	if typeof(data) != TYPE_DICTIONARY or not (data as Dictionary).has("cars"):
		print("HD-2D cars: no pixel cars in %s (tools/make_car_pixel_art.py): the old hatchback" % dir)
		return false
	var im := Image.load_from_file(dir.path_join(str(data["atlas"])))
	if im == null or im.is_empty():
		return false
	im.convert(Image.FORMAT_RGBA8)
	im.generate_mipmaps()
	var mat := ShaderMaterial.new()
	mat.shader = CarShader
	mat.set_shader_parameter("atlas", ImageTexture.create_from_image(im))
	var pb := float(data.get("paint_base", 0.62))
	mat.set_shader_parameter("paint_base", pow((pb + 0.055) / 1.055, 2.4))
	for kind in data["cars"]:
		var c: Dictionary = data["cars"][kind]
		_cars[kind] = {"L": float(c["L"]), "W": float(c["W"]), "H": float(c["H"]),
			"near": _json_mesh(c["near"], mat), "far": _json_mesh(c["far"], mat), "tris": int(c["near"]["tris"])}
	return true

static func _json_mesh(d: Dictionary, mat: Material) -> ArrayMesh:
	var p: Array = d["p"]
	var n: Array = d["n"]
	var uv: Array = d["uv"]
	var cnt := p.size() / 3
	var pv := PackedVector3Array()
	var nv := PackedVector3Array()
	var tv := PackedVector2Array()
	pv.resize(cnt)
	nv.resize(cnt)
	tv.resize(cnt)
	for i in cnt:
		pv[i] = Vector3(p[3 * i], p[3 * i + 1], p[3 * i + 2])
		nv[i] = Vector3(n[3 * i], n[3 * i + 1], n[3 * i + 2])
		tv[i] = Vector2(uv[2 * i], uv[2 * i + 1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = pv
	arr[Mesh.ARRAY_NORMAL] = nv
	arr[Mesh.ARRAY_TEX_UV] = tv
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, mat)
	return mesh

func _kind_of(h: int) -> String:
	var tot := 0
	for w in CAR_KIND_W:
		tot += int(w)
	var r := absi(h) % tot
	for i in CAR_KINDS.size():
		r -= int(CAR_KIND_W[i])
		if r < 0:
			return CAR_KINDS[i] if _cars.has(CAR_KINDS[i]) else str(_cars.keys()[0])
	return str(_cars.keys()[0])

func _paint_of(h: int) -> Color:
	var tot := 0
	for pw in CAR_PAINTS:
		tot += int(pw[1])
	var r := absi(h) % tot
	for pw in CAR_PAINTS:
		r -= int(pw[1])
		if r < 0:
			return pw[0]
	return CAR_PAINTS[0][0]

func _add_car(kind: String, xf: Transform3D, paint: Color, s: float) -> void:
	if kind == "sport":
		paint = SPORT_PAINT
	else:
		if KIND_PAINT.has(kind) and int(absf(xf.origin.x * 7.0 + xf.origin.z * 3.0)) % 2 == 0:
			paint = KIND_PAINT[kind]
		elif kind == "van" and int(absf(xf.origin.x * 5.0)) % 3 != 0:
			paint = Color(0.78, 0.78, 0.76)      # vans: mostly white or silver
		paint.a = 0.0                            # glossy paint
	if int(car_counts.get("_first", 0)) < 8:
		car_counts["_first"] = int(car_counts.get("_first", 0)) + 1
		car_counts["_km"] = str(car_counts.get("_km", "")) + " %s@%.2f" % [kind, s / 1000.0]
	var key := "%s:%d" % [kind, int(s / CAR_CHUNK)]
	if not _car_groups.has(key):
		_car_groups[key] = {"kind": kind, "xf": [], "cols": []}
	(_car_groups[key]["xf"] as Array).append(xf)
	(_car_groups[key]["cols"] as Array).append(paint)
	car_counts[kind] = int(car_counts.get(kind, 0)) + 1

func _place_cars() -> void:
	var total := 0
	var tris := 0
	for key in _car_groups:
		var g: Dictionary = _car_groups[key]
		var c: Dictionary = _cars[g["kind"]]
		var xs: Array = g["xf"]
		for lod in ["near", "far"]:
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = true
			mm.mesh = c[lod]
			mm.instance_count = xs.size()
			for i in xs.size():
				mm.set_instance_transform(i, xs[i])
				mm.set_instance_custom_data(i, g["cols"][i])
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			if lod == "near":
				mmi.visibility_range_end = CAR_NEAR
			else:
				mmi.visibility_range_begin = CAR_NEAR
				mmi.visibility_range_end = CAR_FAR
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mmi)
		total += xs.size()
		tris += xs.size() * int(c["tris"])
	print("HD-2D pixel cars: %d %s, %d groups, %d near triangles if all were near" % [total, str(car_counts), _car_groups.size(), tris])

const HdIndustry := preload("res://scripts/hd_industry.gd")

var _w: WorldData = null      # the world being built (journey sections: what it owns, _place)

func build(world: WorldData, lib: MeshLib = null) -> void:
	for c in get_children():
		c.queue_free()
	_w = world
	if world == null:
		return
	if _mesh == null:
		_mesh = _car_mesh()
	old_cars = OS.get_cmdline_user_args().has("--old-cars")
	if not old_cars and not _load_cars():
		old_cars = true
	_car_groups = {}
	car_counts = {}
	_dress(world, lib)
	var xf: Array = []
	var cols: Array = []
	# (Voxel Village plots bring their own cars and bins on their drives: voxel_houses.gd)
	var vox_on: bool = lib != null and lib.has_meta("voxel_types") and not (lib.get_meta("voxel_types") as Dictionary).is_empty()
	for side in [-1.0, 1.0]:
		for d in ([] if vox_on else world.pave_drops(side)):
			if int(d[2]) != 1:
				continue
			var s: float = (float(d[0]) + float(d[1])) * 0.5
			if not world.owns_s(s):
				continue          # (a journey section: the next / previous section's drive)
			if HdIndustry.frontage(world, s, side):
				continue          # (an industrial yard: hd_industry.gd)
			var h := hash(int(s * 10.0) * 31 + int(side) * 7)
			if float(h % 1000) / 1000.0 > SHARE or world.on_bridge(s):
				continue
			var pose := world.pose_at(s)
			var flat: Vector3 = pose["flat_forward"]
			var right := flat.cross(Vector3.UP)
			var kind := "" if old_cars else _kind_of(h >> 14)
			var half_l := 1.9 if old_cars else float(_cars[kind]["L"]) * 0.5
			var out := float(pose["half_width"]) + WorldData.PAVE_W + world.verge_at(s, side) + 0.5 + half_l + 0.5
			var p: Vector3 = (pose["pos"] as Vector3) + right * side * out
			p.y = world.height_at(p.x, p.z) + 0.03
			var nose: Vector3 = -right * side if (h >> 10) % 2 == 0 else right * side     # to the road, or to the house
			var yaw := atan2(nose.x, nose.z) + (float((h >> 12) % 100) / 100.0 - 0.5) * 0.12
			if old_cars:
				xf.append(Transform3D(Basis(Vector3.UP, yaw), p))
				cols.append(PAINTS[(h >> 4) % PAINTS.size()])
			else:
				_add_car(kind, Transform3D(Basis(Vector3.UP, yaw), p), _paint_of(h >> 4), s)
	if not old_cars:
		_place_cars()
		return
	if xf.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = _mesh
	mm.instance_count = xf.size()
	for i in xf.size():
		mm.set_instance_transform(i, xf[i])
		mm.set_instance_custom_data(i, cols[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	add_child(mmi)
	print("HD-2D cars: %d parked on drives" % xf.size())

# ------------------------------------------------------------------ the model
## A five-door hatchback about 4.0 x 1.7 x 1.45 m: nose to +Z, wheels on y 0.
func _car_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# side outline (z, y), clockwise seen from the car's right: tail, roof, windscreen, bonnet, nose
	var prof := [Vector2(-1.95, 0.30), Vector2(-2.0, 0.66), Vector2(-1.92, 0.94), Vector2(-1.5, 1.42), Vector2(0.22, 1.42),
		Vector2(1.02, 0.96), Vector2(1.88, 0.84), Vector2(2.0, 0.58), Vector2(1.95, 0.30)]
	var hw := 0.84
	var n := prof.size()
	for i in n:                                    # the skin round the outline, and the two sides as fans
		var a: Vector2 = prof[i]
		var b: Vector2 = prof[(i + 1) % n]
		var nz := (b - a).orthogonal().normalized()
		var nrm := Vector3(0, -nz.x, nz.y)
		if nrm.dot(Vector3(0, a.y + b.y - 1.6, a.x + b.x)) < 0.0:
			nrm = -nrm
		# cabin faces (above the waist) narrow in a little, like real glasshouses
		var wa := hw - (0.07 if a.y > 1.0 else 0.0)
		var wb := hw - (0.07 if b.y > 1.0 else 0.0)
		_quad(st, Vector3(-wa, a.y, a.x), Vector3(wa, a.y, a.x), Vector3(wb, b.y, b.x), Vector3(-wb, b.y, b.x), nrm, BODY)
	for sx in [-1.0, 1.0]:
		for i in range(1, n - 1):
			var p0: Vector2 = prof[0]
			var p1: Vector2 = prof[i]
			var p2: Vector2 = prof[i + 1]
			_tri(st, _side(p0, sx, hw), _side(p1, sx, hw), _side(p2, sx, hw), Vector3(sx, 0, 0), BODY)
		# side windows (a touch proud of the body), a dark sill, wheel arches as dark discs behind the tyres
		var x: float = sx * (hw - 0.065)
		_quad(st, Vector3(x, 1.0, -1.42), Vector3(x, 1.36, -1.3), Vector3(x, 1.36, 0.16), Vector3(x, 1.0, 0.82), Vector3(sx, 0.12, 0).normalized(), GLASS, 0.012 * sx)
		_quad(st, Vector3(sx * hw, 0.30, -1.9), Vector3(sx * hw, 0.40, -1.9), Vector3(sx * hw, 0.40, 1.9), Vector3(sx * hw, 0.30, 1.9), Vector3(sx, 0, 0), TRIM, 0.006 * sx)
		for wz in [-1.25, 1.27]:
			_wheel(st, Vector3(sx * 0.80, 0.31, wz), sx)
	# windscreen and rear screen on the sloping faces
	_quad(st, Vector3(-0.68, 1.01, 0.96), Vector3(0.68, 1.01, 0.96), Vector3(0.64, 1.37, 0.33), Vector3(-0.64, 1.37, 0.33), Vector3(0, 0.87, 0.5).normalized(), GLASS, 0.0, 0.012)
	_quad(st, Vector3(0.66, 0.99, -1.86), Vector3(-0.66, 0.99, -1.86), Vector3(-0.62, 1.37, -1.53), Vector3(0.62, 1.37, -1.53), Vector3(0, 0.66, -0.75).normalized(), GLASS, 0.0, 0.012)
	# lamps, grille, number plates
	for sx in [-1.0, 1.0]:
		_quad(st, Vector3(sx * 0.5, 0.62, 2.0), Vector3(sx * 0.78, 0.62, 1.97), Vector3(sx * 0.78, 0.78, 1.9), Vector3(sx * 0.5, 0.78, 1.93), Vector3(0, 0.2, 1).normalized(), LAMP, 0.0, 0.012)
		_quad(st, Vector3(sx * 0.52, 0.70, -2.0), Vector3(sx * 0.8, 0.70, -1.98), Vector3(sx * 0.8, 0.90, -1.93), Vector3(sx * 0.52, 0.90, -1.95), Vector3(0, 0.15, -1).normalized(), TAIL, 0.0, 0.012)
	_quad(st, Vector3(-0.42, 0.40, 2.0), Vector3(0.42, 0.40, 2.0), Vector3(0.42, 0.56, 2.0), Vector3(-0.42, 0.56, 2.0), Vector3(0, 0, 1), TRIM, 0.0, 0.012)
	_quad(st, Vector3(-0.24, 0.44, 2.0), Vector3(0.24, 0.44, 2.0), Vector3(0.24, 0.54, 2.0), Vector3(-0.24, 0.54, 2.0), Vector3(0, 0, 1), Color(0.8, 0.8, 0.78, 0), 0.0, 0.02)
	_quad(st, Vector3(0.24, 0.50, -2.0), Vector3(-0.24, 0.50, -2.0), Vector3(-0.24, 0.60, -2.0), Vector3(0.24, 0.60, -2.0), Vector3(0, 0, -1), Color(0.75, 0.62, 0.08, 0), 0.0, 0.02)
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mesh.surface_set_material(0, mat)
	return mesh

func _side(p: Vector2, sx: float, hw: float) -> Vector3:
	return Vector3(sx * (hw - (0.07 if p.y > 1.0 else 0.0)), p.y, p.x)

func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, nrm: Vector3, col: Color) -> void:
	if (b - a).cross(c - a).dot(nrm) > 0.0:        # Godot's front faces are clockwise
		var t := b
		b = c
		c = t
	for v in [a, b, c]:
		st.set_normal(nrm)
		st.set_color(col)
		st.add_vertex(v)

func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, nrm: Vector3, col: Color, dx := 0.0, lift := 0.0) -> void:
	var o := Vector3(dx, 0, 0) + nrm * lift
	_tri(st, a + o, b + o, c + o, nrm, col)
	_tri(st, a + o, c + o, d + o, nrm, col)

func _wheel(st: SurfaceTool, c: Vector3, sx: float) -> void:
	var r := 0.31
	var w := 0.11
	var segs := 10
	for k in segs:
		var a0 := TAU * k / segs
		var a1 := TAU * (k + 1) / segs
		var p0 := Vector3(0, sin(a0), cos(a0)) * r
		var p1 := Vector3(0, sin(a1), cos(a1)) * r
		var xo := Vector3(sx * w, 0, 0)
		_tri(st, c + xo, c + xo + p0, c + xo + p1, Vector3(sx, 0, 0), TYRE)                        # outer face
		_tri(st, c + xo + p0 * 0.55, c + xo + p1 * 0.55, c + xo * 1.05, Vector3(sx, 0, 0), Color(0.42, 0.43, 0.45, 0))   # hub cap
		_quad(st, c - xo + p0, c + xo + p0, c + xo + p1, c - xo + p1, (p0 + p1).normalized(), TYRE)   # tread

# ------------------------------------------------------------------ street dressing (British suburb reference)
## Wheelie bins beside drives, street trees at the back of the pavement, and a few cars parked at the far
## kerb, along built-up streets.
func _dress(world: WorldData, lib: MeshLib) -> void:
	var bins: Array = []
	var bin_cols: Array = []
	var kerb: Array = []
	var kerb_cols: Array = []
	var trees := {}
	var tmeshes: Array = []
	tree_stats = {}
	if lib != null:
		for nm in ["tree_broad_0", "tree_broad_1", "tree_broad_2"]:
			if lib.tree_variants.has(nm):
				for v in lib.tree_variants[nm]:
					tmeshes.append(v["near"])
			elif lib.near.has(nm):
				tmeshes.append(lib.near[nm])
	var bin_paints := [Color(0.10, 0.11, 0.12), Color(0.05, 0.17, 0.09), Color(0.10, 0.11, 0.12), Color(0.06, 0.10, 0.24), Color(0.20, 0.12, 0.07)]
	var bin_kinds: Array = []     # (5 Dec 2026) the paint's index: which pixel wheelie bin (models.gd meta "wheelie_bins")
	for side in [-1.0, 1.0]:
		var drops: Array = world.pave_drops(side)
		var vox_on: bool = lib != null and lib.has_meta("voxel_types") and not (lib.get_meta("voxel_types") as Dictionary).is_empty()
		for d in drops:
			if int(d[2]) != 1 or vox_on:
				continue
			var h := hash(int(float(d[0]) * 10.0) * 17 + int(side) * 3)
			if h % 100 >= 55 or HdIndustry.frontage(world, float(d[0]), side):
				continue
			for j in (1 + (h >> 8) % 2):
				var sb: float = float(d[0]) - 0.75 - 0.68 * j
				var pose := world.pose_at(sb)
				var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP)
				var p: Vector3 = (pose["pos"] as Vector3) + right * side * (float(pose["half_width"]) + world.verge_at(sb, side) + WorldData.PAVE_W - 0.4)
				p.y = (pose["pos"] as Vector3).y + 0.13
				var nose: Vector3 = -right * side
				bins.append(Transform3D(Basis(Vector3.UP, atan2(nose.x, nose.z) + (float((h >> (10 + j)) % 50) / 50.0 - 0.5) * 0.3), p))
				bin_cols.append(bin_paints[(h >> (4 + 3 * j)) % bin_paints.size()])
				bin_kinds.append((h >> (4 + 3 * j)) % bin_paints.size())
		# street trees, clear of drives and crossings (pave_drops), bus stops and side-road mouths. Never on the
		# paving (owner, 29 Nov 2026: "No trees in pavement but they can appear on verges"): centred on a grass
		# verge between kerb and footway where there is one >= VERGE_TREE wide, else (GARDEN_SHARE of the time)
		# in the front garden behind the footway. They used to stand at the back of the pavement, on the paving.
		var stops: Array = []
		for bs in world.get_meta("bus_stops", []):
			if float(bs["side"]) == side:
				stops.append(float(bs["s"]))
		var s := 14.0 + float(hash(int(side) + 5) % 20)
		while s < world.length - 12.0 and not tmeshes.is_empty():
			var h2 := hash(int(s) * 13 + int(side) * 101)
			if world.zone_at(s, side) == 2 and world.pavement_at(s, side) and not world.on_bridge(s) 					and not world.in_turnaround(s) and not world.in_flare(s) and not _near_drop(drops, s, 3.0) 					and not _near_arm(world, s, 10.0) and not _near_s(stops, s, 14.0):
				tree_stats["places"] = int(tree_stats.get("places", 0)) + 1
				var pose2 := world.pose_at(s)
				var right2: Vector3 = (pose2["flat_forward"] as Vector3).cross(Vector3.UP)
				var hw2: float = pose2["half_width"]
				var vg := world.verge_at(s, side)
				var hgt := 5.0 + float(h2 % 100) / 100.0 * 2.6
				var where := ""
				if HdIndustry.frontage(world, s, side):
					continue      # (an industrial yard: hd_industry.gd)
				var off := 0.0
				if vg >= VERGE_TREE:
					where = "verge"
					off = hw2 + 0.1 + vg * 0.5
				elif (h2 >> 9) % 100 < GARDEN_SHARE:
					where = "garden"
					off = hw2 + vg + WorldData.PAVE_W + GARDEN_BACK
					hgt *= 0.8
				if where != "":
					var p2: Vector3 = (pose2["pos"] as Vector3) + right2 * side * off
					p2.y = (pose2["pos"] as Vector3).y + WorldData.KERB_H if where == "verge" else world.height_at(p2.x, p2.z)
					if on_paving(world, p2.x, p2.z) or world.on_arms(world.arms_between(s, s), p2.x, p2.z) or (where == "garden" and (world.on_road(p2.x, p2.z, 1.0) or world.in_box(p2.x, p2.z, 3.0))):
						tree_stats["refused"] = int(tree_stats.get("refused", 0)) + 1
					else:
						tree_stats[where] = int(tree_stats.get(where, 0)) + 1
						if int(tree_stats[where]) <= 6:      # (for test pictures: where the first ones are)
							tree_stats[where + "_km"] = str(tree_stats.get(where + "_km", "")) + " %.2f" % (s / 1000.0)
						var tm: Mesh = tmeshes[(h2 >> 7) % tmeshes.size()]
						if not trees.has(tm):
							trees[tm] = []
						(trees[tm] as Array).append(Transform3D(Basis.from_scale(Vector3(hgt, hgt, hgt)), p2))
			s += 24.0 + float(h2 % 19)
	# a few cars parked at the far kerb (the side the rider is not on), facing their own way
	var far := -world.lane_side
	var sk := 30.0
	while sk < world.length - 30.0:
		var h3 := hash(int(sk) * 29 + 11)
		var pose3 := world.pose_at(sk)
		var hw3: float = pose3["half_width"]
		if hw3 >= 3.2 and world.zone_at(sk, far) == 2 and world.pavement_at(sk, far) and not world.on_bridge(sk) 				and not world.in_turnaround(sk, 30.0) and not world.in_flare(sk) and world.arms_between(sk - 18.0, sk + 18.0).is_empty():
			var flat3: Vector3 = pose3["flat_forward"]
			var right3 := flat3.cross(Vector3.UP)
			var p3: Vector3 = (pose3["pos"] as Vector3) + right3 * far * (hw3 - 1.0)
			p3.y += 0.02
			var nose3 := -flat3 if far * world.lane_side < 0.0 else flat3
			kerb.append(Transform3D(Basis(Vector3.UP, atan2(nose3.x, nose3.z)), p3))
			kerb_cols.append(PAINTS[(h3 >> 3) % PAINTS.size()])
			if not old_cars:
				_add_car(_kind_of(h3 >> 9), kerb[kerb.size() - 1], _paint_of(h3 >> 3), sk)
		sk += 55.0 + float(h3 % 70)
	# Pixel-art wheelie bins (5 Dec 2026, models.gd slot wheelie_bin) in the same colours as the painted ones: black,
	# green, black, blue, brown. Without them, the bins made in code.
	var pxb: Dictionary = lib.get_meta("wheelie_bins", {}) if lib != null and lib.has_meta("wheelie_bins") else {}
	if pxb.has("black"):
		var names := ["black", "green", "black", "blue", "brown"]
		var groups := {}
		for i in bins.size():
			var nm: String = names[int(bin_kinds[i]) % names.size()]
			if not pxb.has(nm):
				nm = "black"
			if not groups.has(nm):
				groups[nm] = []
			(groups[nm] as Array).append(bins[i])
		for nm in groups:
			_place(pxb[nm], groups[nm], [])
	else:
		_place(_bin_mesh(), bins, bin_cols)
	if old_cars:
		_place(_mesh, kerb, kerb_cols)
	for tm2 in trees:
		_place(tm2, trees[tm2], [])
	print("HD-2D street dressing: %d bins, %d kerbside cars, %d street trees" % [bins.size(), kerb.size(), trees.values().reduce(func(a, b): return a + (b as Array).size(), 0)])
	print("HD-2D street trees: %d places, %d on verges (first at km%s), %d in gardens (first at km%s), %d refused (paving / road), 0 on paving" % [
		int(tree_stats.get("places", 0)), int(tree_stats.get("verge", 0)), tree_stats.get("verge_km", " -"),
		int(tree_stats.get("garden", 0)), tree_stats.get("garden_km", " -"), int(tree_stats.get("refused", 0))])

## A side road's junction within pad metres of s (either side of the road).
func _near_arm(world: WorldData, s: float, pad: float) -> bool:
	for a in world.arms_between(s, s):
		if absf(float(a["s"]) - s) < pad:
			return true
	return false

func _near_s(list: Array, s: float, pad: float) -> bool:
	for v in list:
		if absf(float(v) - s) < pad:
			return true
	return false

## Is (x, z) on a town pavement's walking surface (kerb to the back of the footway, any pass of a road the
## pavement belongs to), or in a junction box? A grass verge between kerb and footway at least VERGE_TREE wide
## is NOT paving (0.4 m clear of the kerb and 0.3 m of the footway). Used for street trees here and for the
## builder's trees and bushes in scatter.gd. First-pass route samples within PAVE_REACH are looked up in a grid
## kept on the world (meta "hd_pave_grid").
const PAVE_REACH := 7.5
const PAVE_CELL := 8.0
static func on_paving(world: WorldData, x: float, z: float, margin := 0.3) -> bool:
	if world.route_n < 3:
		return false
	if world.in_box(x, z, 0.5) and world.on_road(x, z, WorldData.PAVE_W + 3.5):
		return true
	if not world.has_meta("hd_pave_grid"):
		var g := {}
		for i in world.route_n:
			var b := i * WorldData.ROUTE_STRIDE
			if world.route[b + 6] > 0.5:
				continue
			var reach := world.route[b + 4] + PAVE_REACH
			for cx in range(int(floor((world.route[b] - reach) / PAVE_CELL)), int(floor((world.route[b] + reach) / PAVE_CELL)) + 1):
				for cz in range(int(floor((world.route[b + 2] - reach) / PAVE_CELL)), int(floor((world.route[b + 2] + reach) / PAVE_CELL)) + 1):
					var key := Vector2i(cx, cz)
					if not g.has(key):
						g[key] = PackedInt32Array()
					var arr: PackedInt32Array = g[key]
					arr.append(i)
					g[key] = arr
		world.set_meta("hd_pave_grid", g)
	var grid: Dictionary = world.get_meta("hd_pave_grid")
	var cell = grid.get(Vector2i(int(floor(x / PAVE_CELL)), int(floor(z / PAVE_CELL))))
	if cell == null:
		return false
	var best := -1
	var bd := 1e18
	for i in (cell as PackedInt32Array):
		var b := i * WorldData.ROUTE_STRIDE
		var d := (world.route[b] - x) * (world.route[b] - x) + (world.route[b + 2] - z) * (world.route[b + 2] - z)
		if d < bd:
			bd = d
			best = i
	if best < 0:
		return false
	var s := float(world.route[best * WorldData.ROUTE_STRIDE + 7])
	var pose := world.pose_at(s)
	var flat: Vector3 = pose["flat_forward"]
	var rel: Vector3 = Vector3(x, 0, z) - (pose["pos"] as Vector3) * Vector3(1, 0, 1)
	s = clampf(s + rel.dot(flat), 0.0, world.length)
	pose = world.pose_at(s)
	flat = pose["flat_forward"]
	rel = Vector3(x, 0, z) - (pose["pos"] as Vector3) * Vector3(1, 0, 1)
	var lat := rel.dot(flat.cross(Vector3.UP))
	var side := 1.0 if lat > 0.0 else -1.0
	var a := absf(lat) - float(pose["half_width"])
	if not world.pavement_at(s, side):
		return false
	var vg := world.verge_at(s, side)
	if a < -0.1 or a > vg + WorldData.PAVE_W + margin:
		return false
	if vg >= VERGE_TREE and a >= 0.4 and a <= vg - 0.3:
		return false
	return true

func _near_drop(drops: Array, s: float, pad: float) -> bool:
	for d in drops:
		if s > float(d[0]) - pad and s < float(d[1]) + pad:
			return true
	return false

func _place(mesh: Mesh, xf: Array, cols: Array) -> void:
	if _w != null and not _w.j_owner.is_empty():
		# a journey section: only what stands on its own tiles
		var kx: Array = []
		var kc: Array = []
		for i in xf.size():
			var o: Vector3 = (xf[i] as Transform3D).origin
			if _w.owns_xz(o.x, o.z):
				kx.append(xf[i])
				if not cols.is_empty():
					kc.append(cols[i])
		xf = kx
		cols = kc
	if xf.is_empty() or mesh == null:
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = not cols.is_empty()
	mm.mesh = mesh
	mm.instance_count = xf.size()
	for i in xf.size():
		mm.set_instance_transform(i, xf[i])
		if not cols.is_empty():
			mm.set_instance_custom_data(i, cols[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	add_child(mmi)

## A wheelie bin: 0.56 wide, 1.05 tall, front to +Z; the body takes the instance's colour.
func _bin_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w0 := 0.24
	var w1 := 0.28
	var d0 := 0.28
	var d1 := 0.34
	var top := 0.94
	var lo := [Vector3(-w0, 0.04, -d0), Vector3(w0, 0.04, -d0), Vector3(w0, 0.04, d0), Vector3(-w0, 0.04, d0)]
	var hi := [Vector3(-w1, top, -d1), Vector3(w1, top, -d1), Vector3(w1, top, d1), Vector3(-w1, top, d1)]
	for i in 4:
		var j := (i + 1) % 4
		var nrm: Vector3 = ((lo[i] + lo[j]) * 0.5 * Vector3(1, 0, 1)).normalized()
		_quad(st, lo[i], lo[j], hi[j], hi[i], nrm, BODY)
	# the lid: a slab a little wider, darker rim
	var l0 := Vector3(-0.30, top, -0.36)
	var l1 := Vector3(0.30, top + 0.09, 0.39)
	var lid := Color(0.8, 0.8, 0.8, 1)
	_quad(st, Vector3(l0.x, l1.y, l0.z), Vector3(l1.x, l1.y, l0.z), Vector3(l1.x, l1.y, l1.z), Vector3(l0.x, l1.y, l1.z), Vector3.UP, lid)
	_quad(st, Vector3(l0.x, l0.y, l1.z), Vector3(l1.x, l0.y, l1.z), Vector3(l1.x, l1.y, l1.z), Vector3(l0.x, l1.y, l1.z), Vector3(0, 0, 1), lid)
	_quad(st, Vector3(l0.x, l0.y, l0.z), Vector3(l1.x, l0.y, l0.z), Vector3(l1.x, l1.y, l0.z), Vector3(l0.x, l1.y, l0.z), Vector3(0, 0, -1), lid)
	for sx in [-1.0, 1.0]:
		var x: float = l1.x * sx
		_quad(st, Vector3(x, l0.y, l0.z), Vector3(x, l0.y, l1.z), Vector3(x, l1.y, l1.z), Vector3(x, l1.y, l0.z), Vector3(sx, 0, 0), lid)
		_wheel_small(st, Vector3(sx * 0.27, 0.09, -0.27), sx)
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mesh.surface_set_material(0, mat)
	return mesh

func _wheel_small(st: SurfaceTool, c: Vector3, sx: float) -> void:
	for k in 6:
		var a0 := TAU * k / 6
		var a1 := TAU * (k + 1) / 6
		_tri(st, c, c + Vector3(0, sin(a0), cos(a0)) * 0.09, c + Vector3(0, sin(a1), cos(a1)) * 0.09, Vector3(sx, 0, 0), TYRE)
