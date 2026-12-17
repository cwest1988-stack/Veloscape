extends Node3D
## Pheasants on country lanes (owner, 20 Nov 2026: "little ways to improve immersiveness, very symbolic
## to britains roads"). Now and then one to three pheasants (cocks copper with a green head and a white
## collar, hens mottled buff) stand on the road ahead out in the country, out of sight (SPAWN_AHEAD on).
## They peck about; when the rider comes (SCARE m, further at speed) they first RUN up the road ahead
## of the bike, as pheasants do, then burst up with whirring wings, glide low off over the hedge to
## one side and are gone. Not in towns or on open moor. main.gd calls update() each ride frame;
## --no-pheasants turns them off, --pheasants-soon puts the first ones straight away.
## Use with preload (no class_name).

const SPAWN_AHEAD := Vector2(120.0, 200.0)
const GAP := Vector2(900.0, 2600.0)        # m ridden between groups
const SCARE := 20.0                        # m (+ 0.7 s of travel)
const MAX_GROUPS := 2
const SHADER := preload("res://shaders/pheasant.gdshader")

var world: WorldData
var _mesh_cock: ArrayMesh
var _mesh_hen: ArrayMesh
var _groups: Array = []
var _next_s := -1.0
var _last_s := -1.0
var _wraps := 0
var _soon := false
var _rng := RandomNumberGenerator.new()

func setup(w: WorldData) -> void:
	world = w
	for g in _groups:
		for b in g["birds"]:
			(b["mmi"] as Node).queue_free()
	_groups.clear()
	_next_s = -1.0
	_last_s = -1.0
	_wraps = 0
	_rng.seed = 7171
	if _mesh_cock == null:
		var mat := ShaderMaterial.new()
		mat.shader = SHADER
		_mesh_cock = _pheasant_mesh(0.50)
		_mesh_cock.surface_set_material(0, mat)
		_mesh_hen = _pheasant_mesh(0.30)
		_mesh_hen.surface_set_material(0, mat)

func update(s: float, rider_pos: Vector3, speed: float, dt: float) -> void:
	if world == null:
		return
	if world.closed and _last_s >= 0.0 and s < _last_s - world.length * 0.5:
		_wraps += 1
	_last_s = s
	var od := s + _wraps * world.length
	if _next_s < 0.0:
		_next_s = od + _rng.randf_range(300.0, 1200.0)
		if OS.get_cmdline_user_args().has("--pheasants-soon"):
			_next_s = od
			_soon = true
	if od + SPAWN_AHEAD.x > _next_s and _groups.size() < MAX_GROUPS:
		var at := od + _rng.randf_range(SPAWN_AHEAD.x, SPAWN_AHEAD.y)
		if _soon:
			_soon = false
			at = od + 32.0                # testing: in front of the camera, just outside SCARE
		var at_s := fposmod(at, world.length) if world.closed else at
		if (at_s < world.length - 5.0 or world.closed) and _spawn(at_s):
			print("Pheasants: on the road at km %.2f" % (at_s / 1000.0))
			_next_s = at + _rng.randf_range(GAP.x, GAP.y)
		else:
			_next_s = at + 150.0          # not here (a town, the moor, a bridge): try a little further on
	var keep: Array = []
	for g in _groups:
		if _step_group(g, rider_pos, speed, dt):
			keep.append(g)
		else:
			for b in g["birds"]:
				(b["mmi"] as Node).queue_free()
	_groups = keep

func _spawn(at: float) -> bool:
	if world.on_bridge(at) or world.in_turnaround(at, 15.0) or world.in_roundabout_stretch(at, 30.0):
		return false
	for side in [-1.0, 1.0]:
		var z := world.zone_at(at, side)
		if z == WorldData.ZONE_TOWN or z == WorldData.ZONE_UPLAND:
			return false
	var pose := world.pose_at(at)
	var c: Vector3 = pose["pos"]
	var fwd: Vector3 = pose["flat_forward"]
	var right := fwd.cross(Vector3.UP).normalized()
	var hw: float = pose["half_width"]
	var r := _rng.randf()
	var n := 1 if r < 0.55 else (2 if r < 0.85 else 3)
	var birds: Array = []
	var lat0 := _rng.randf_range(-0.6, 0.6) * hw
	for k in n:
		var cock := k == 0 and _rng.randf() < 0.7 or _rng.randf() < 0.25
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = _mesh_cock if cock else _mesh_hen
		mm.instance_count = 1
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		add_child(mmi)
		var lat := clampf(lat0 + _rng.randfn(0.0, 0.8), -hw + 0.3, hw - 0.3)
		var p := c + right * lat + fwd * _rng.randfn(0.0, 2.5)
		p.y = c.y + 0.05
		birds.append({"mmi": mmi, "p": p, "yaw": _rng.randf() * TAU, "state": 0, "t": _rng.randf() * 3.0,
			"cock": cock, "walk": _rng.randf_range(0.5, 2.5), "peck": 0.0, "run": _rng.randf_range(1.0, 2.6),
			"v": Vector3.ZERO, "flap": 0.0, "fly_t": 0.0, "sc": _rng.randf_range(0.92, 1.08), "seed": _rng.randf()})
	_groups.append({"birds": birds, "fwd": fwd, "right": right})
	return true

func _step_group(g: Dictionary, rider: Vector3, speed: float, dt: float) -> bool:
	var alive := false
	var scare := SCARE + speed * 0.7
	var fwd: Vector3 = g["fwd"]
	var right: Vector3 = g["right"]
	for b in g["birds"]:
		var p: Vector3 = b["p"]
		var spread := 0.0
		var flap := 0.0
		var bob := 0.0
		var pitch := 0.0
		b["t"] = float(b["t"]) + dt
		var d := Vector2(p.x - rider.x, p.z - rider.z).length()
		var st := int(b["state"])
		if st == 0:
			if d < scare:
				b["state"] = 1
				if not g.get("told", false):
					g["told"] = true
					print("Pheasants: off up the road, rider %.1f m away" % d)
			else:
				b["walk"] = float(b["walk"]) - dt
				if float(b["walk"]) < 0.0:
					b["walk"] = _rng.randf_range(0.8, 3.0)
					b["yaw"] = float(b["yaw"]) + _rng.randf_range(-1.0, 1.0)
					b["peck"] = _rng.randf_range(0.5, 1.6)
				if float(b["peck"]) > 0.0:
					b["peck"] = float(b["peck"]) - dt
					bob = 0.06 * maxf(sin(float(b["t"]) * 11.0), 0.0)
				else:
					var y := float(b["yaw"])
					p += Vector3(sin(y), 0, cos(y)) * 0.3 * dt
					bob = 0.015 * absf(sin(float(b["t"]) * 7.0))
		elif st == 1:
			# running away up the road in front of the bike, drifting towards the verge
			var away := (Vector3(p.x - rider.x, 0, p.z - rider.z)).normalized()
			var dir := (fwd * 0.85 + away * 0.3 + right * signf((p - rider).dot(right) + 0.01) * 0.25).normalized()
			var spd := clampf(speed * 0.55, 3.0, 5.5)
			p += dir * spd * dt
			b["yaw"] = lerp_angle(float(b["yaw"]), atan2(dir.x, dir.z), minf(1.0, dt * 10.0))
			bob = 0.03 * absf(sin(float(b["t"]) * 16.0))
			pitch = 0.15
			b["run"] = float(b["run"]) - dt
			if float(b["run"]) <= 0.0 or d < 5.0:
				b["state"] = 2
				var lat := (p - rider).dot(right)
				var side := signf(lat) if absf(lat) > 0.2 else (1.0 if _rng.randf() < 0.5 else -1.0)
				var fdir := (right * side * _rng.randf_range(0.7, 1.0) + fwd * _rng.randf_range(0.4, 0.9)).normalized()
				b["v"] = fdir * _rng.randf_range(6.0, 8.5) + Vector3.UP * _rng.randf_range(3.5, 4.5)
		else:
			# whirring take-off, then a long low glide
			b["fly_t"] = float(b["fly_t"]) + dt
			var v: Vector3 = b["v"]
			var ft := float(b["fly_t"])
			if ft < 1.3:
				v.y = maxf(v.y - 1.2 * dt, 1.2)
				b["flap"] = float(b["flap"]) + dt * TAU * 13.0
				flap = 0.85 * sin(float(b["flap"]))
			else:
				v.y = maxf(v.y - 1.5 * dt, -0.4)
				flap = -0.12 + 0.05 * sin(ft * 3.0)
			b["v"] = v
			p += v * dt
			b["yaw"] = atan2(v.x, v.z)
			spread = 1.0
			pitch = -0.2 if ft < 1.3 else 0.0
		b["p"] = p
		if float(b["fly_t"]) < 7.0:
			alive = true
		var basis := Basis(Vector3.UP, float(b["yaw"])) * Basis(Vector3.RIGHT, pitch)
		var mm: MultiMesh = (b["mmi"] as MultiMeshInstance3D).multimesh
		mm.set_instance_transform(0, Transform3D(basis.scaled(Vector3.ONE * float(b["sc"])), p))
		mm.set_instance_color(0, Color(float(b["seed"]), 0, 0, 1.0 if b["cock"] else 0.0))
		mm.set_instance_custom_data(0, Color(spread, flap, bob, 0.0))
	return alive

# ------------------------------------------------------------------------------------- the mesh
## A pheasant facing +Z, about 0.35 m to the back plus a tail of `tail` m (cock 0.5, hen 0.3).
## UV.x = 1 on the head and neck; UV.y = part (see pheasant.gdshader); UV2.x = wing side.
static func _pheasant_mesh(tail: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_ellipsoid(st, Vector3(0, 0.25, 0.0), Vector3(0.085, 0.08, 0.16), 0.0, 0.0, 10, 6)        # body
	_ellipsoid(st, Vector3(0, 0.26, 0.10), Vector3(0.075, 0.08, 0.08), 0.0, 0.0, 8, 5)        # breast
	_ellipsoid(st, Vector3(0, 0.33, 0.16), Vector3(0.033, 0.07, 0.033), 1.0, 2.0, 8, 5)       # neck
	_ellipsoid(st, Vector3(0, 0.355, 0.155), Vector3(0.038, 0.012, 0.038), 1.0, 5.0, 8, 3)    # collar
	_ellipsoid(st, Vector3(0, 0.40, 0.19), Vector3(0.032, 0.033, 0.045), 1.0, 2.0, 8, 5)      # head
	for side: float in [-1.0, 1.0]:
		_ellipsoid(st, Vector3(0.022 * side, 0.405, 0.205), Vector3(0.012, 0.02, 0.022), 1.0, 4.0, 6, 4)   # red face
	_ellipsoid(st, Vector3(0, 0.395, 0.24), Vector3(0.008, 0.008, 0.02), 1.0, 3.0, 5, 3)      # beak
	# the long tail: two narrow tapering feathers, a little raised
	var t0 := Vector3(0, 0.27, -0.13)
	var t1 := t0 + Vector3(0, 0.05, -tail)
	for side: float in [-1.0, 1.0]:
		_tri(st, t0 + Vector3(0.025 * side, 0.0, 0.0), t1 + Vector3(0.006 * side, 0, 0), t0 + Vector3(0.0, 0.01, 0.0), 0.0, 6.0, 0.0)
		_tri(st, t0 + Vector3(0.025 * side, 0.0, 0.0), t1 + Vector3(0.006 * side, 0, 0), t1, 0.0, 6.0, 0.0)
	# wings: broad and rounded
	for side: float in [-1.0, 1.0]:
		var sh := Vector3(0.06 * side, 0.30, 0.02)
		var a := sh + Vector3(0, 0, 0.08)
		var b := sh + Vector3(0.22 * side, 0.01, 0.01)
		var c := sh + Vector3(0.36 * side, 0.0, -0.07)
		var d := sh + Vector3(0.13 * side, 0.0, -0.15)
		_tri(st, sh, a, b, 0.0, 1.0, side)
		_tri(st, sh, b, d, 0.0, 1.0, side)
		_tri(st, b, c, d, 0.0, 1.0, side)
	for side: float in [-1.0, 1.0]:
		var top := Vector3(0.03 * side, 0.18, 0.02)
		_tri(st, top, top + Vector3(0.01, -0.18, 0.02), top + Vector3(-0.01, -0.18, 0.02), 0.0, 3.0, 0.0)
	st.generate_normals()
	return st.commit()

static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, head: float, part: float, side: float) -> void:
	for q in [a, b, c, a, c, b]:
		st.set_uv(Vector2(head, part))
		st.set_uv2(Vector2(side, 0))
		st.add_vertex(q)

static func _ellipsoid(st: SurfaceTool, c: Vector3, r: Vector3, head: float, part: float, seg: int, rings: int) -> void:
	for i in rings:
		var v0 := PI * i / rings
		var v1 := PI * (i + 1) / rings
		for j in seg:
			var u0 := TAU * j / seg
			var u1 := TAU * (j + 1) / seg
			var p := func(u: float, v: float) -> Vector3:
				return c + Vector3(sin(v) * cos(u) * r.x, cos(v) * r.y, sin(v) * sin(u) * r.z)
			var a: Vector3 = p.call(u0, v0)
			var b: Vector3 = p.call(u1, v0)
			var cc: Vector3 = p.call(u1, v1)
			var d: Vector3 = p.call(u0, v1)
			for q in [a, cc, b, a, d, cc]:
				st.set_uv(Vector2(head, part))
				st.set_uv2(Vector2(0, 0))
				st.add_vertex(q)
