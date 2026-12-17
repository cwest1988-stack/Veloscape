extends Node3D
## Full roadworks sites (owner, 20 Nov 2026: "do full road works, just be careful, if its an out and back
## route dont include them, only on a closed loop"). Only on closed loops (world.kind "loop"): on an
## out-and-back the rider comes back along the other lane, where the works are. The works always close
## the OTHER lane, so the rider's own lane stays clear (his line keeps 0.8 m off the centre cones):
##  - a cone taper for oncoming traffic into the closed lane and a line of cones down the centre line,
##    a short taper at the rider's end;
##  - red-and-white barriers round the dig: a dug pit in the lane and a spoil heap;
##  - portable traffic lights at each end (the rider's shows green, the oncoming red);
##  - for both directions: the man-digging triangle with its "Road works" plate 150 m before, the
##    temporary-signals triangle 80 m before, "End of road works" 40 m after.
## Sites: about one per 6 km (at least one on a loop over 3 km, at most 3, 2 km apart) on straight,
## wide enough road (half width >= 2.7 m), clear of side roads, junction boxes, crossings, signals, bus
## stops, bridges, roundabouts and second passes. Sign faces: assets/textures/roadworks
## (tools/make_roadworks_signs.py). main.gd builds it after the crossings; --no-road-props skips it.
## Use with preload (no class_name).

const CONE_H := 0.75
const SPAN_BEFORE := 170.0          # m of road before the works the site needs clear (signs)
const SPAN_AFTER := 170.0

var world: WorldData
var _lib: MeshLib
var _tex: SharedTextures
var _mats := {}
var _cone_mesh: Mesh = null
var _cones: Array = []
var sites: Array = []

func build(w: WorldData, models: CustomModels, lib: MeshLib, tex: SharedTextures) -> void:
	for c in get_children():
		c.queue_free()
	sites.clear()
	world = w
	_lib = lib
	_tex = tex
	if world == null or not world.closed or world.kind != "loop" or world.length < 3000.0:
		return
	if models != null and models.has("cone"):
		_cone_mesh = models.variants["cone"][0]["near"]
	_make_mats()
	var want := clampi(int(world.length / 6000.0), 1, 3)
	var s := 700.0 + 900.0 * _h(world.length, 3.0)
	while s < world.length - SPAN_AFTER - 100.0 and sites.size() < want:
		var L := 36.0 + 34.0 * _h(s, 1.0)
		if _site_ok(s, L):
			_site(s, L)
			sites.append(s)
			s += maxf(2000.0, world.length / float(want) * 0.8)
		else:
			s += 40.0
	if not _cones.is_empty() and _cone_mesh != null:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _cone_mesh
		mm.instance_count = _cones.size()
		for i in _cones.size():
			mm.set_instance_transform(i, _cones[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.visibility_range_end = 320.0
		add_child(mmi)
	print("Roadworks: %d sites at km %s" % [sites.size(), ", ".join(sites.map(func(x): return "%.2f" % (x / 1000.0)))])

static func _h(a: float, b := 0.0) -> float:
	return fposmod(sin(a * 12.9898 + b * 78.233) * 43758.5453, 1.0)

func _make_mats() -> void:
	_mats["black"] = _lib._props(0, Color(0.06, 0.06, 0.06), _tex)
	_mats["grey"] = _lib._props(0, Color(0.55, 0.56, 0.57), _tex)
	_mats["yellow"] = _lib._props(0, Color(0.95, 0.68, 0.05), _tex)
	_mats["track"] = _lib._props(0, Color(0.12, 0.12, 0.12), _tex)
	_mats["glass"] = _lib._props(0, Color(0.10, 0.13, 0.15), _tex)
	_mats["pit"] = _lib._props(0, Color(0.22, 0.16, 0.10), _tex)
	_mats["soil"] = _lib._props(2, Color(0.42, 0.32, 0.22), _tex)
	var img := Image.create(128, 16, false, Image.FORMAT_RGB8)
	for y in 16:
		for x in 128:
			var k := int(floor((x + y) / 16.0)) % 2
			img.set_pixel(x, y, Color(0.85, 0.06, 0.05) if k == 0 else Color(0.96, 0.96, 0.95))
	img.generate_mipmaps()
	var st: ShaderMaterial = _lib._props(9, Color(1, 1, 1), _tex)
	st.set_shader_parameter("detail_tex", ImageTexture.create_from_image(img))
	_mats["stripes"] = st
	for k in ["rw_triangle", "rw_lights", "rw_plate", "rw_end"]:
		var path := Settings.assets_dir().path_join("textures/roadworks/%s.png" % k)
		if FileAccess.file_exists(path):
			var im := Image.load_from_file(path)
			im.convert(Image.FORMAT_RGB8)
			im.generate_mipmaps()
			var m: ShaderMaterial = _lib._props(9, Color(1, 1, 1), _tex)
			m.set_shader_parameter("detail_tex", ImageTexture.create_from_image(im))
			_mats[k] = m
	for c in [["lamp_red", Color(1.0, 0.08, 0.05)], ["lamp_green", Color(0.1, 1.0, 0.35)], ["lamp_off", Color(0.05, 0.05, 0.05)]]:
		var sm := StandardMaterial3D.new()
		sm.albedo_color = c[1] if c[0] != "lamp_off" else Color(0.08, 0.08, 0.08)
		if c[0] != "lamp_off":
			sm.emission_enabled = true
			sm.emission = c[1]
			sm.emission_energy_multiplier = 2.5
		_mats[c[0]] = sm

# ------------------------------------------------------------------------------- where
func _site_ok(s0: float, L: float) -> bool:
	var a := s0 - SPAN_BEFORE
	var b := s0 + L + SPAN_AFTER
	if a < 50.0 or b > world.length - 50.0:
		return false
	var q := a
	while q <= b:
		if world.on_bridge(q) or world.in_turnaround(q, 30.0) or world.in_roundabout_stretch(q, 30.0) or world.in_flare(q):
			return false
		if _dup(q):
			return false
		if q > s0 - 40.0 and q < s0 + L + 40.0:
			if float(world.pose_at(q)["half_width"]) < 2.7 or absf(world.curvature_at(q)) > 1.0 / 180.0:
				return false
		q += 10.0
	if not world.arms_between(s0 - 50.0, s0 + L + 50.0).is_empty():
		return false
	var avoid: Array = []
	for bx in world.junction_boxes:
		avoid.append(float(bx["s"]))
	var plan = world.get_meta("xings") if world.has_meta("xings") else {}
	if plan is Dictionary:
		for k in ["crossings", "signals"]:
			for c in plan.get(k, []):
				avoid.append(float(c["s"]))
	for bs in world.get_meta("bus_stops", []):
		avoid.append(float(bs["s"]))
	for v in avoid:
		if v > s0 - 120.0 and v < s0 + L + 120.0:
			return false
	return true

func _dup(s: float) -> bool:
	var i := clampi(int(s / world.spacing), 0, world.route_n - 1)
	return world.route[i * WorldData.ROUTE_STRIDE + 6] > 0.5

# ------------------------------------------------------------------------------- building it
## A point on the road at distance s, u metres right of the centre line, on the crowned surface.
func _P(s: float, u: float) -> Vector3:
	var po := world.pose_at(s)
	var f: Vector3 = po["flat_forward"]
	var r := f.cross(Vector3.UP).normalized()
	var hw: float = po["half_width"]
	return (po["pos"] as Vector3) + r * u + Vector3.UP * (0.05 * (1.0 - clampf(absf(u) / maxf(hw, 0.5), 0.0, 1.0)))

func _G(s: float, u: float) -> Vector3:
	var p := _P(s, u)
	p.y = maxf(world.height_at(p.x, p.z), p.y - 0.4)
	return p

func _cone(s: float, u: float) -> void:
	var p := _P(s, u)
	var f: Vector3 = world.pose_at(s)["flat_forward"]
	var z := f.rotated(Vector3.UP, _h(s, u) * TAU)
	var x := Vector3.UP.cross(z).normalized()
	_cones.append(Transform3D(Basis(x * CONE_H, Vector3.UP * CONE_H, z * CONE_H), p + Vector3(0, 0.005, 0)))

func _site(s0: float, L: float) -> void:
	var ws := -world.lane_side                       # the closed lane: the other one
	var hw: float = world.pose_at(s0)["half_width"]
	var uc := ws * 0.45                              # the centre cones, just inside the closed lane
	var ue := ws * (hw - 0.3)
	# cones: oncoming taper (their approach is from beyond the far end), the line, the rider's-end taper
	var k := 0
	while k <= 6:
		_cone(s0 + L + 18.0 * (1.0 - k / 6.0), lerpf(ue, uc, k / 6.0))
		k += 1
	var q := s0
	while q < s0 + L:
		_cone(q, uc)
		q += 3.0
	for j in 3:
		_cone(s0 - 8.0 + j * 2.7, lerpf(ue, uc, j / 3.0))
	var st_bar := _st()
	var st_post := _st()
	var ub := ws * 0.95                              # barriers just inside the cones
	var a := s0 + 3.0
	while a < s0 + L - 3.0:
		_barrier(st_bar, st_post, _P(a, ub), _P(minf(a + 2.0, s0 + L - 3.0), ub))
		a += 2.1
	for sb: float in [s0 + 3.0, s0 + L - 3.0]:
		_barrier(st_bar, st_post, _P(sb, ub), _P(sb, ws * (hw - 0.2)))
	# the dig: a pit in the lane and a spoil heap beyond it
	var st_pit := _st()
	var p0 := s0 + L * 0.28
	var p1 := s0 + L * 0.55
	var u0 := ws * 1.3
	var u1 := ws * (hw - 0.5)
	var c0 := _P(p0, u0) + Vector3.UP * 0.012
	var c1 := _P(p1, u0) + Vector3.UP * 0.012
	var c2 := _P(p1, u1) + Vector3.UP * 0.012
	var c3 := _P(p0, u1) + Vector3.UP * 0.012
	MeshLib._quad(st_pit, c0, c1, c2, c3, Vector3.UP)
	_commit(st_pit, _mats["pit"], false)
	var st_soil := _st()
	_heap(st_soil, _P(s0 + L * 0.72, ws * (hw * 0.6 + 0.4)), world.pose_at(s0)["flat_forward"], 3.2, 1.6, 0.85)
	_commit(st_soil, _mats["soil"], true)
	# (no digger: removed at the owner's request, 20 Nov 2026; _digger() is kept but not called)
	_commit(st_bar, _mats["stripes"], false)
	_commit(st_post, _mats["black"], true)
	# portable traffic lights: the rider's at his end on his verge (green), the oncoming at theirs (red)
	_lights(_G(s0 - 10.0, -ws * (hw + 0.7)), world.pose_at(s0 - 10.0)["flat_forward"], true)
	_lights(_G(s0 + L + 22.0, ws * (hw + 0.7)), -(world.pose_at(s0 + L + 22.0)["flat_forward"] as Vector3), false)
	# signs for both directions
	for dir: float in [1.0, -1.0]:
		var side := -ws if dir > 0.0 else ws          # each direction's own nearside verge
		var start := s0 if dir > 0.0 else s0 + L
		var face := func(sq: float) -> Vector3: return -(world.pose_at(sq)["flat_forward"] as Vector3) * dir
		var s1 := start - dir * 150.0
		_sign(_G(s1, side * (hw + 0.9)), face.call(s1), "rw_triangle", "rw_plate")
		var s2 := start - dir * 80.0
		_sign(_G(s2, side * (hw + 0.9)), face.call(s2), "rw_lights", "")
		var s3 := (s0 + L if dir > 0.0 else s0) + dir * 40.0
		_sign(_G(s3, side * (hw + 0.9)), face.call(s3), "", "rw_end")

func _barrier(st_bar: SurfaceTool, st_post: SurfaceTool, a: Vector3, b: Vector3) -> void:
	var along := b - a
	var len_m := along.length()
	if len_m < 0.3:
		return
	var d := along / len_m
	var n := d.cross(Vector3.UP).normalized()
	for p: Vector3 in [a, b]:
		MeshLib._box(st_post, p + Vector3(-0.025, 0.0, -0.025), p + Vector3(0.025, 1.05, 0.025))
		MeshLib._box(st_post, p + Vector3(-0.2, 0.0, -0.2), p + Vector3(0.2, 0.06, 0.2))      # rubber foot
	for h: float in [0.55, 0.95]:
		for side: float in [-1.0, 1.0]:
			var o := n * side * 0.03
			var p0 := a + Vector3.UP * (h - 0.075) + o
			var p1 := b + Vector3.UP * (h - 0.075) + o
			var p2 := b + Vector3.UP * (h + 0.075) + o
			var p3 := a + Vector3.UP * (h + 0.075) + o
			var nn := n * side
			MeshLib._tri(st_bar, p0, p1, p2, nn, Vector2(0, 1), Vector2(len_m / 1.1, 1), Vector2(len_m / 1.1, 0))
			MeshLib._tri(st_bar, p0, p2, p3, nn, Vector2(0, 1), Vector2(len_m / 1.1, 0), Vector2(0, 0))

func _heap(st: SurfaceTool, c: Vector3, f: Vector3, length: float, width: float, height: float) -> void:
	var r := f.cross(Vector3.UP).normalized()
	var rings := 6
	var segs := 14
	var pts: Array = []
	for i in rings + 1:
		var t := float(i) / rings
		var row: Array = []
		for j in segs:
			var a := TAU * j / segs
			var rr := (1.0 - t * t) * (0.9 + 0.2 * _h(float(i * 31 + j), 4.0))
			row.append(c + f * cos(a) * length * 0.5 * rr + r * sin(a) * width * 0.5 * rr + Vector3.UP * (height * t - 0.05))
		pts.append(row)
	for i in rings:
		for j in segs:
			var j2 := (j + 1) % segs
			var a0: Vector3 = pts[i][j]
			var a1: Vector3 = pts[i][j2]
			var b0: Vector3 = pts[i + 1][j]
			var b1: Vector3 = pts[i + 1][j2]
			var nrm := ((a1 - a0).cross(b0 - a0)).normalized()
			if nrm.y < 0.0:
				nrm = -nrm
			MeshLib._quad(st, a0, a1, b1, b0, nrm)

## A small tracked excavator built of boxes: tracks, turntable, body and cab, boom and stick down
## into the pit, a bucket.
func _digger(p: Vector3, f: Vector3, ws: float) -> void:
	var r := f.cross(Vector3.UP).normalized()
	var face := -r * ws                              # the arm reaches across the lane, towards the pit side
	var st_y := _st()
	var st_t := _st()
	var st_g := _st()
	for side: float in [-1.0, 1.0]:
		_obox(st_t, p + face.cross(Vector3.UP).normalized() * side * 0.55 + Vector3.UP * 0.22, face * 0.9, Vector3.UP * 0.22, face.cross(Vector3.UP).normalized() * 0.15)
	var body := p + Vector3.UP * 0.78
	_obox(st_y, body, face * 0.75, Vector3.UP * 0.3, face.cross(Vector3.UP).normalized() * 0.62)
	var cab := body + Vector3.UP * 0.62 - face * 0.15 + face.cross(Vector3.UP).normalized() * 0.28
	_obox(st_y, cab, face * 0.38, Vector3.UP * 0.35, face.cross(Vector3.UP).normalized() * 0.3)
	_obox(st_g, cab + face * 0.39, face * 0.01, Vector3.UP * 0.25, face.cross(Vector3.UP).normalized() * 0.24)
	var shoulder := body + face * 0.6 + Vector3.UP * 0.2
	var elbow := shoulder + face * 1.3 + Vector3.UP * 1.0
	var tip := elbow + face * 0.9 - Vector3.UP * 1.55
	_beam(st_y, shoulder, elbow, 0.14)
	_beam(st_y, elbow, tip, 0.11)
	_obox(st_t, tip + Vector3.UP * 0.12, face * 0.18, Vector3.UP * 0.18, face.cross(Vector3.UP).normalized() * 0.3)
	_commit(st_y, _mats["yellow"], true)
	_commit(st_t, _mats["track"], true)
	_commit(st_g, _mats["glass"], false)

func _beam(st: SurfaceTool, a: Vector3, b: Vector3, w: float) -> void:
	var d := b - a
	var side := d.cross(Vector3.UP).normalized()
	var up := side.cross(d).normalized()
	_obox(st, (a + b) * 0.5, d * 0.5, up * w, side * w * 0.8)

## A portable traffic signal on its stand facing `face`; go = green lit (else red).
func _lights(base: Vector3, face: Vector3, go: bool) -> void:
	var st := _st()
	var f := Vector3(face.x, 0, face.z).normalized()
	var r := f.cross(Vector3.UP).normalized()
	MeshLib._box(st, base + Vector3(-0.04, 0, -0.04), base + Vector3(0.04, 2.6, 0.04))
	_obox(st, base + Vector3.UP * 0.1, r * 0.45, Vector3.UP * 0.1, f * 0.35)               # trailer base / weights
	var head := base + Vector3.UP * 2.55 + f * 0.06
	_obox(st, head, r * 0.2, Vector3.UP * 0.55, f * 0.12)
	_commit(st, _mats["black"], true)
	for k in 3:
		var lit := (k == 2 and go) or (k == 0 and not go)
		var mi := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.11
		sm.height = 0.22
		mi.mesh = sm
		mi.material_override = _mats["lamp_green" if (lit and go) else ("lamp_red" if lit else "lamp_off")]
		mi.position = head + Vector3.UP * (0.34 - k * 0.34) + f * 0.12
		add_child(mi)

## A sign on a post: a triangle (texture rw_*) above a plate, either may be "".
func _sign(base: Vector3, face: Vector3, tri: String, plate: String) -> void:
	var f := Vector3(face.x, 0, face.z).normalized()
	var rt := (-f).cross(Vector3.UP).normalized()        # the viewer's right
	var st_p := _st()
	MeshLib._box(st_p, base + Vector3(-0.035, -0.3, -0.035), base + Vector3(0.035, 2.4, 0.035))
	_commit(st_p, _mats["grey"], true)
	var y := 1.5
	if plate != "" and _mats.has(plate):
		var hgt := 0.32 if plate == "rw_plate" else 0.42
		var c := base + Vector3.UP * y + f * 0.05
		var st := _st()
		var a := c - rt * 0.45
		var b := c + rt * 0.45
		MeshLib._tri(st, a, b, b + Vector3.UP * hgt, f, Vector2(0, 1), Vector2(1, 1), Vector2(1, 0))
		MeshLib._tri(st, a, b + Vector3.UP * hgt, a + Vector3.UP * hgt, f, Vector2(0, 1), Vector2(1, 0), Vector2(0, 0))
		_commit(st, _mats[plate], false)
		y += hgt + 0.06
	if tri != "" and _mats.has(tri):
		var c2 := base + Vector3.UP * y + f * 0.05
		var st2 := _st()
		var w := 0.9
		var top := c2 + Vector3.UP * (w * 0.866)
		MeshLib._tri(st2, c2 - rt * w * 0.5, c2 + rt * w * 0.5, top, f,
			Vector2(16.0 / 512.0, 472.0 / 512.0), Vector2(496.0 / 512.0, 472.0 / 512.0), Vector2(0.5, 18.0 / 512.0))
		_commit(st2, _mats[tri], false)
		var stb := _st()                              # plain grey back
		MeshLib._tri(stb, c2 - rt * w * 0.5 - f * 0.01, c2 + rt * w * 0.5 - f * 0.01, top - f * 0.01, -f)
		_commit(stb, _mats["grey"], false)

static func _obox(st: SurfaceTool, cen: Vector3, ax: Vector3, ay: Vector3, az: Vector3) -> void:
	var p := []
	for sz in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sx in [-1.0, 1.0]:
				p.append(cen + ax * sx + ay * sy + az * sz)
	MeshLib._quad(st, p[0], p[2], p[6], p[4], -ax.normalized())
	MeshLib._quad(st, p[1], p[5], p[7], p[3], ax.normalized())
	MeshLib._quad(st, p[0], p[4], p[5], p[1], -ay.normalized())
	MeshLib._quad(st, p[2], p[3], p[7], p[6], ay.normalized())
	MeshLib._quad(st, p[0], p[1], p[3], p[2], -az.normalized())
	MeshLib._quad(st, p[4], p[6], p[7], p[5], az.normalized())

static func _st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st

func _commit(st: SurfaceTool, mat: Material, shadows: bool) -> void:
	var mesh := st.commit()
	if mesh == null or mesh.get_surface_count() == 0:
		return
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
