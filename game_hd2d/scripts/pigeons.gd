extends Node3D
## Pigeons on the road (owner, 19 Nov 2026: "add random pigeons that flock on the road and fly away
## when approaching"). Now and then a flock of 5-18 pigeons is put on the road ahead, out of sight
## (SPAWN_AHEAD metres on), more often in towns. They walk about and peck; when the rider gets close
## (SCARE metres, further when riding fast) they take off one after another, flapping hard, climbing
## and wheeling off to the side, and are gone a few seconds later. main.gd calls update() each ride frame.
## Use with preload (no class_name).

const SPAWN_AHEAD := Vector2(150.0, 240.0)   # m ahead of the rider a flock appears
const GAP_TOWN := Vector2(250.0, 700.0)      # m between flocks in built-up areas
const GAP_RURAL := Vector2(700.0, 1800.0)    # ... and elsewhere
const SCARE := 14.0                           # m: they go when the rider is this close (+ 0.9 s at speed)
const MAX_FLOCKS := 3
const SHADER := preload("res://shaders/pigeon.gdshader")

var world: WorldData
var _mesh: ArrayMesh
var _mat: ShaderMaterial
var _flocks: Array = []        # [{mmi, birds: [...], s}]
var _next_s := -1.0     # where the next flock is due, in distance ridden (laps counted), not route position
var _last_s := -1.0
var _wraps := 0         # lap lines crossed (s jumps back to 0 on a loop)
var _rng := RandomNumberGenerator.new()

func setup(w: WorldData) -> void:
	world = w
	for f in _flocks:
		(f["mmi"] as Node).queue_free()
	_flocks.clear()
	_next_s = -1.0
	_last_s = -1.0
	_wraps = 0
	_rng.seed = 4242
	if _mesh == null:
		_mesh = _pigeon_mesh()
		_mat = ShaderMaterial.new()
		_mat.shader = SHADER
		_mesh.surface_set_material(0, _mat)

func update(s: float, rider_pos: Vector3, speed: float, dt: float) -> void:
	if world == null:
		return
	# Scheduled on the distance ridden: route position s goes back to 0 at each lap line, and with a due
	# point beyond the end of the lap no flock ever came again after the first lap.
	if world.closed and _last_s >= 0.0 and s < _last_s - world.length * 0.5:
		_wraps += 1
	_last_s = s
	var od := s + _wraps * world.length
	if _next_s < 0.0:
		_next_s = od + _rng.randf_range(60.0, 400.0)
		if OS.get_cmdline_user_args().has("--pigeons-soon"):
			_next_s = od      # testing: the first flock straight away (SPAWN_AHEAD on)
	if od + SPAWN_AHEAD.x > _next_s and _flocks.size() < MAX_FLOCKS:
		var at := od + _rng.randf_range(SPAWN_AHEAD.x, SPAWN_AHEAD.y)
		var at_s := fposmod(at, world.length) if world.closed else at
		print("Pigeons: a flock on the road at km %.2f" % (at_s / 1000.0))
		if at_s < world.length - 5.0 or world.closed:
			_spawn(at_s)
		var town := world.zone_at(at_s, -1.0) == WorldData.ZONE_TOWN or world.zone_at(at_s, 1.0) == WorldData.ZONE_TOWN
		var g := GAP_TOWN if town else GAP_RURAL
		_next_s = at + _rng.randf_range(g.x, g.y)
	var keep: Array = []
	for f in _flocks:
		if _step_flock(f, rider_pos, speed, dt):
			keep.append(f)
		else:
			(f["mmi"] as Node).queue_free()
	_flocks = keep

func _spawn(at: float) -> void:
	if world.on_bridge(at) or world.in_turnaround(at, 10.0):
		return
	var pose := world.pose_at(at)
	var c: Vector3 = pose["pos"]
	var fwd: Vector3 = pose["flat_forward"]
	var right := fwd.cross(Vector3.UP).normalized()
	var hw: float = pose["half_width"]
	var n := _rng.randi_range(5, 18)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = _mesh
	mm.instance_count = n
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mmi)
	var birds: Array = []
	var centre_off := _rng.randf_range(-0.5, 0.5) * hw
	for k in n:
		var lat := clampf(centre_off + _rng.randfn(0.0, hw * 0.35), -hw + 0.3, hw - 0.3)
		var p := c + right * lat + fwd * _rng.randfn(0.0, 2.2)
		p.y = c.y + 0.06                                   # on the crowned road
		var g := _rng.randf()
		var col := Color(0.45, 0.47, 0.52)                  # blue-grey feral pigeon
		if g < 0.12:
			col = Color(0.78, 0.76, 0.72)                   # pale
		elif g < 0.22:
			col = Color(0.36, 0.27, 0.22)                   # chequered brown
		elif g < 0.3:
			col = Color(0.20, 0.20, 0.22)                   # dark
		col = col * _rng.randf_range(0.9, 1.08)
		birds.append({"p": p, "yaw": _rng.randf() * TAU, "v": Vector3.ZERO, "state": 0, "t": _rng.randf() * 3.0,
			"delay": _rng.randf_range(0.0, 0.45), "col": col, "peck": 0.0, "walk": _rng.randf_range(0.5, 2.5),
			"flap": _rng.randf() * TAU, "sc": _rng.randf_range(0.9, 1.1), "gone": 0.0})
	_flocks.append({"mmi": mmi, "birds": birds, "fwd": fwd, "right": right})

## One frame of a flock; false once every bird has flown out of sight.
func _step_flock(f: Dictionary, rider: Vector3, speed: float, dt: float) -> bool:
	var mm: MultiMesh = (f["mmi"] as MultiMeshInstance3D).multimesh
	var alive := false
	var scare := SCARE + speed * 0.9
	var right: Vector3 = f["right"]
	var fwd: Vector3 = f["fwd"]
	for i in (f["birds"] as Array).size():
		var b: Dictionary = f["birds"][i]
		var p: Vector3 = b["p"]
		var spread := 0.0
		var flap := 0.0
		var peck := 0.0
		b["t"] = float(b["t"]) + dt
		var d := Vector2(p.x - rider.x, p.z - rider.z).length()
		if int(b["state"]) == 0:
			if d < scare:
				b["state"] = 1
				if not f.get("told", false):
					f["told"] = true
					print("Pigeons: take off, rider %.1f m away at %.1f m/s (%d birds)" % [d, speed, (f["birds"] as Array).size()])
			else:
				# walking about and pecking
				b["walk"] = float(b["walk"]) - dt
				if float(b["walk"]) < 0.0:
					b["walk"] = _rng.randf_range(0.6, 2.8)
					b["yaw"] = float(b["yaw"]) + _rng.randf_range(-1.2, 1.2)
					b["peck"] = _rng.randf_range(0.4, 1.4)
				if float(b["peck"]) > 0.0:
					b["peck"] = float(b["peck"]) - dt
					peck = 0.035 * maxf(sin(float(b["t"]) * 14.0), 0.0)
				else:
					var y := float(b["yaw"])
					p += Vector3(sin(y), 0, cos(y)) * 0.25 * dt
					peck = 0.012 * absf(sin(float(b["t"]) * 9.0))     # head bob as it walks
		if int(b["state"]) == 1:
			b["delay"] = float(b["delay"]) - dt
			if float(b["delay"]) <= 0.0:
				b["state"] = 2
				# away from the rider's line: to the side it is on, forward, and up
				var lat := (p - rider).dot(right)
				var side := signf(lat) if absf(lat) > 0.3 else (1.0 if _rng.randf() < 0.5 else -1.0)
				var dir := (right * side * _rng.randf_range(0.6, 1.0) + fwd * _rng.randf_range(0.3, 1.0)).normalized()
				b["v"] = dir * _rng.randf_range(5.5, 8.5) + Vector3.UP * _rng.randf_range(2.5, 3.8)
		if int(b["state"]) == 2:
			var v: Vector3 = b["v"]
			v.y = maxf(v.y - 0.25 * dt, 0.8)                   # keeps climbing, more gently
			b["v"] = v
			p += v * dt
			b["yaw"] = atan2(v.x, v.z)
			b["flap"] = float(b["flap"]) + dt * TAU * 8.5
			spread = 1.0
			flap = 0.9 * sin(float(b["flap"]))
			b["gone"] = float(b["gone"]) + dt
		b["p"] = p
		if float(b["gone"]) < 7.0:
			alive = true
		var pitch := -0.25 if int(b["state"]) == 2 else 0.0
		var basis := Basis(Vector3.UP, float(b["yaw"])) * Basis(Vector3.RIGHT, pitch)
		mm.set_instance_transform(i, Transform3D(basis.scaled(Vector3.ONE * float(b["sc"])), p))
		mm.set_instance_color(i, b["col"])
		mm.set_instance_custom_data(i, Color(spread, flap, peck, 0.0))
	return alive

# ------------------------------------------------------------------------------------- the mesh
## A feral pigeon about 0.32 m long, facing +Z: body, breast, head, beak, tail fan and two wings.
## UV.x = 1 on the head; UV.y = part (0 body, 1 wing, 2 head / neck, 3 beak / eye); UV2.x = wing side.
static func _pigeon_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_ellipsoid(st, Vector3(0, 0.11, 0.0), Vector3(0.055, 0.05, 0.11), 0.0, 0.0, 10, 6)       # body
	_ellipsoid(st, Vector3(0, 0.115, 0.06), Vector3(0.05, 0.052, 0.06), 0.0, 0.0, 8, 5)      # breast
	_ellipsoid(st, Vector3(0, 0.175, 0.10), Vector3(0.028, 0.03, 0.032), 1.0, 2.0, 8, 5)     # head
	_ellipsoid(st, Vector3(0, 0.15, 0.085), Vector3(0.026, 0.035, 0.026), 1.0, 2.0, 6, 4)    # neck
	_ellipsoid(st, Vector3(0, 0.172, 0.135), Vector3(0.006, 0.006, 0.014), 1.0, 3.0, 5, 3)   # beak
	# tail fan
	var t0 := Vector3(0, 0.115, -0.09)
	_tri(st, t0 + Vector3(-0.02, 0, 0), t0 + Vector3(-0.04, -0.01, -0.11), t0 + Vector3(0.04, -0.01, -0.11), 0.0, 1.0, 0.0)
	_tri(st, t0 + Vector3(-0.02, 0, 0), t0 + Vector3(0.04, -0.01, -0.11), t0 + Vector3(0.02, 0, 0), 0.0, 1.0, 0.0)
	# wings: from the shoulder out (open), the tip swept back
	for side: float in [-1.0, 1.0]:
		var sh := Vector3(0.03 * side, 0.135, -0.02)
		var a := sh + Vector3(0, 0, 0.05)
		var b := sh + Vector3(0.16 * side, 0.005, 0.0)
		var c := sh + Vector3(0.30 * side, 0.0, -0.09)
		var d := sh + Vector3(0.10 * side, 0.0, -0.11)
		_tri(st, sh, a, b, 0.0, 1.0, side)
		_tri(st, sh, b, d, 0.0, 1.0, side)
		_tri(st, b, c, d, 0.0, 1.0, side)
	# legs: two little pink sticks
	for side: float in [-1.0, 1.0]:
		var top := Vector3(0.018 * side, 0.07, 0.01)
		_tri(st, top, top + Vector3(0.006, -0.07, 0.01), top + Vector3(-0.006, -0.07, 0.01), 0.0, 1.0, 0.0)
	st.generate_normals()
	return st.commit()

static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, head: float, part: float, side: float) -> void:
	for q in [a, b, c, a, c, b]:              # both faces (thin parts)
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
