extends Node3D
## Sheep that run from the rider (owner, 19 Nov 2026: "add some interactiveness, make sheep flock close
## to road then run away as you get closest"). Scatter hands every sheep within NEAR_ROAD of the road to
## one of these per tile (the rest stay static instances); it is a child of the tile node, so it goes
## when the tile does. Each sheep grazes (now and then a step and a slow turn); when the rider comes
## within SCARE metres while moving it bolts away from the rider - never towards the road - with a
## bounding gait, the flock (sheep within FLOCK_R of each other) running the same way, then slows
## and settles once the rider is RELAX metres away. main.gd sets `rider_pos` / `rider_speed` each frame.
## Use with preload (no class_name).

const NEAR_ROAD := 26.0     # m beyond the road edge: sheep closer than this are live
const SCARE := 26.0         # m: the rider this close (and moving) sets a sheep running
const RELAX := 45.0         # m: it slows down again once the rider is this far
const RUN_SPEED := 5.5      # m/s flat out
const FLOCK_R := 9.0        # m: sheep this close run as one
const BOUND_HZ := 2.6       # bounds a second at full speed

static var rider_pos := Vector3(1e9, 0, 1e9)
static var rider_speed := 0.0

var world: WorldData
var _mmis: Array = []       # one MultiMeshInstance3D per model variant
var _sheep: Array = []      # [{p: Vector3 (tile-local), yaw, s (scale), v (speed), dir: Vector2, mi, idx, t, col}]
var _origin := Vector3.ZERO
var _rng := RandomNumberGenerator.new()
var _awake := false
var _told := false

## buf: the sheep's MultiMesh buffer (16 floats each, tile-local), variants: the meshes, which: per sheep
## the variant index.
func setup(w: WorldData, origin: Vector3, buf: PackedFloat32Array, n: int, variants: Array, which: PackedInt32Array) -> void:
	world = w
	_origin = origin
	_rng.seed = int(origin.x * 13.0 + origin.z * 7.0)
	var per: Array = []
	for v in variants.size():
		per.append([])
	for k in n:
		var o := k * 16
		var basis := Basis(Vector3(buf[o], buf[o + 4], buf[o + 8]), Vector3(buf[o + 1], buf[o + 5], buf[o + 9]),
			Vector3(buf[o + 2], buf[o + 6], buf[o + 10]))
		var sc := basis.get_scale().x
		var fwd := -basis.z.normalized()
		var sh := {"p": Vector3(buf[o + 3], buf[o + 7], buf[o + 11]), "yaw": atan2(fwd.x, fwd.z), "s": sc, "v": 0.0,
			"dir": Vector2.ZERO, "t": _rng.randf() * 10.0, "col": Color(buf[o + 12], buf[o + 13], buf[o + 14], buf[o + 15]),
			"next_step": _rng.randf_range(2.0, 9.0), "mi": which[k], "idx": (per[which[k]] as Array).size()}
		(per[which[k]] as Array).append(sh)
		_sheep.append(sh)
	for v in variants.size():
		var cnt := (per[v] as Array).size()
		if cnt == 0:
			_mmis.append(null)
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = variants[v]
		mm.instance_count = cnt
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.visibility_range_end = 350.0
		add_child(mmi)
		_mmis.append(mmi)
	for sh in _sheep:
		_write(sh, 0.0)

func _write(sh: Dictionary, bob: float) -> void:
	var mmi: MultiMeshInstance3D = _mmis[sh["mi"]]
	if mmi == null:
		return
	var pitch := -0.12 * bob            # nose up on the way up a bound
	var b := Basis(Vector3.UP, float(sh["yaw"])) * Basis(Vector3.RIGHT, pitch)
	b = b.scaled(Vector3.ONE * float(sh["s"]))
	# (the models face -Z; yaw 0 = facing +Z in the builder's frame, so turn half a circle)
	b = b * Basis(Vector3.UP, PI)
	var p: Vector3 = sh["p"] + Vector3(0, 0.18 * bob, 0)
	mmi.multimesh.set_instance_transform(int(sh["idx"]), Transform3D(b, p))
	mmi.multimesh.set_instance_color(int(sh["idx"]), sh["col"])

func _process(dt: float) -> void:
	if world == null or _sheep.is_empty():
		return
	var rp := rider_pos - _origin
	var r2 := Vector2(rp.x, rp.z)
	# nothing to do while the rider is far away and every sheep is standing still
	var near_any := false
	for sh in _sheep:
		if Vector2(sh["p"].x, sh["p"].z).distance_to(r2) < RELAX + 20.0:
			near_any = true
			break
	if not near_any and not _awake:
		return
	_awake = false
	dt = minf(dt, 0.1)
	# 1. who is scared: running away from the rider, the flock picking one direction
	for sh in _sheep:
		var p2 := Vector2(sh["p"].x, sh["p"].z)
		var dist := p2.distance_to(r2)
		if dist < SCARE and rider_speed > 1.5:
			if float(sh["v"]) <= 0.0 and not _told:
				_told = true
				print("Sheep: a flock of %d bolts at (%.0f, %.0f)" % [_sheep.size(), sh["p"].x + _origin.x, sh["p"].z + _origin.z])
			var away := (p2 - r2).normalized()
			sh["dir"] = (sh["dir"] as Vector2).lerp(away, 0.15).normalized() if (sh["dir"] as Vector2).length() > 0.1 else away
			sh["v"] = minf(float(sh["v"]) + 9.0 * dt, RUN_SPEED * (1.0 - 0.3 * clampf(dist / SCARE, 0.0, 1.0)) + 1.5)
		elif dist > RELAX or rider_speed < 0.5:
			sh["v"] = maxf(float(sh["v"]) - 2.5 * dt, 0.0)
	for sh in _sheep:          # flock: take the running neighbours' way
		if float(sh["v"]) <= 0.0:
			continue
		var p2 := Vector2(sh["p"].x, sh["p"].z)
		var acc := Vector2.ZERO
		for o in _sheep:
			if o != sh and float(o["v"]) > 0.5 and Vector2(o["p"].x, o["p"].z).distance_to(p2) < FLOCK_R:
				acc += o["dir"]
		if acc.length() > 0.1:
			sh["dir"] = ((sh["dir"] as Vector2) * 0.7 + acc.normalized() * 0.3).normalized()
	# 2. move
	for sh in _sheep:
		var v := float(sh["v"])
		sh["t"] = float(sh["t"]) + dt
		if v <= 0.01:
			# grazing: now and then a step forward and a slow turn
			sh["next_step"] = float(sh["next_step"]) - dt
			if float(sh["next_step"]) < 0.0:
				sh["next_step"] = _rng.randf_range(3.0, 10.0)
				sh["yaw"] = float(sh["yaw"]) + _rng.randf_range(-0.6, 0.6)
				var f := Vector2(sin(float(sh["yaw"])), cos(float(sh["yaw"]))) * 0.35
				_try_move(sh, f)
				_write(sh, 0.0)
			continue
		_awake = true
		var d2: Vector2 = sh["dir"]
		var step := d2 * v * dt
		if not _try_move(sh, step):
			# blocked (the road, a building...): swing round and keep going
			sh["dir"] = d2.rotated(0.9 if _rng.randf() < 0.5 else -0.9)
		var want := atan2(d2.x, d2.y)
		sh["yaw"] = lerp_angle(float(sh["yaw"]), want, clampf(6.0 * dt, 0.0, 1.0))
		var bob := absf(sin(float(sh["t"]) * PI * BOUND_HZ)) * clampf(v / RUN_SPEED, 0.0, 1.0)
		_write(sh, bob)

## Move a sheep by `step` (tile-local x, z) unless that takes it onto a road; it follows the ground.
func _try_move(sh: Dictionary, step: Vector2) -> bool:
	var p: Vector3 = sh["p"]
	var nx := p.x + step.x
	var nz := p.z + step.y
	var wx := nx + _origin.x
	var wz := nz + _origin.z
	if world.on_road(wx, wz, 1.2) or world.in_box(wx, wz, 1.0) or world.on_turnaround(wx, wz):
		return false
	var h := world.height_at(wx, wz) - _origin.y
	if absf(h - p.y) > 0.6:
		return false                    # a wall bank or a ditch: not that way
	sh["p"] = Vector3(nx, h, nz)
	return true
