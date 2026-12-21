extends Node3D
## One reusable ambient cyclist. No race, timing, collision or trainer state.
const COLOURS := [Color("ed4b36"), Color("ffbf24"), Color("00ada2"), Color("9454cd"), Color("297adc"), Color("ff638f")]
const CLEARANCE := 45.0
var rng := RandomNumberGenerator.new()
var cyclist: Rider
var wait_s := 0.0
var gap := 0.0
var cruise := 0.0
var rpm := 0.0
var speed := 0.0
var _last_s := 0.0
var _kit := -1
var _jerseys: Array[Texture2D] = []

func _ready() -> void:
	rng.randomize()
	cyclist = Rider.new()
	cyclist.skip_custom_body = true
	cyclist.crank_steps = 12
	cyclist.visible = false
	add_child(cyclist)
	for colour in COLOURS:
		_jerseys.append(cyclist._jersey_texture(colour, Color.WHITE))
	reset()

func reset() -> void:
	cyclist.visible = false
	wait_s = rng.randf_range(1.0, 5.0)

func _new_kit() -> void:
	_kit = (_kit + rng.randi_range(1, COLOURS.size() - 1)) % COLOURS.size()
	var colour: Color = COLOURS[_kit]
	var mats := cyclist.mats
	mats.jersey.albedo_texture = _jerseys[_kit]
	mats.sleeve.albedo_color = colour
	mats.trim.albedo_color = Color.WHITE
	mats.shorts.albedo_color = Color("172135")
	mats.frame.albedo_color = colour.darkened(0.2)
	mats.helmet.set_shader_parameter("paint", Color.WHITE if rng.randf() < 0.5 else Color("212535"))
	mats.helmet.set_shader_parameter("accent", colour)

# The reversed road line would lead the rider the wrong way around a ring.
# Check the entire encounter once, including both sides of a loop seam.
func _crosses_ring(world: WorldData, s: float) -> bool:
	for turn in world.turnarounds:
		if _overlap(world, s, turn.s0, turn.s1):
			return true
	for rb in world.roundabouts:
		for span in rb.get("passes", []):
			if span is Array and span.size() >= 4 and _overlap(world, s, span[2], span[3]):
				return true
	return false

func _overlap(world: WorldData, s: float, a: float, b: float) -> bool:
	var start := s - CLEARANCE
	if world.closed:
		var shift := floorf((b - start) / world.length) * world.length
		a -= shift
		b -= shift
	return b >= start and a <= s + gap

func tick(world: WorldData, s: float, keep_left: bool, dt: float) -> void:
	if not cyclist.visible:
		wait_s -= dt
		if wait_s > 0.0:
			return
		var room := world.length - s if not world.closed else world.length - CLEARANCE
		if room < 65.0:
			return
		gap = rng.randf_range(65.0, minf(115.0, room))
		if _crosses_ring(world, s):
			wait_s = 3.0
			return
		cruise = rng.randf_range(6.0, 10.5)
		speed = cruise
		rpm = rng.randf_range(72.0, 97.0)
		_new_kit()
		cyclist.visible = true
	else:
		# Relative separation stays continuous across the lap seam.
		var travelled := s - _last_s
		if world.closed and travelled < -world.length * 0.5:
			travelled += world.length
		gap -= travelled + speed * dt
		if gap < -CLEARANCE or gap > 120.0 or (not world.closed and s + gap < 0.0):
			cyclist.visible = false
			wait_s = rng.randf_range(10.0, 38.0)
			return
	_last_s = s
	var route_s := fposmod(s + gap, world.length) if world.closed else s + gap
	var pose := world.pose_at(route_s)
	var right := (pose.flat_forward as Vector3).cross(Vector3.UP)
	var offset := float(pose.half_width) * WorldData.LANE * (1.0 if keep_left else -1.0)
	var pos: Vector3 = pose.pos + right * offset + Vector3.UP * 0.03
	cyclist.look_at_from_position(pos, pos - pose.forward, Vector3.UP)
	var grade := -float(pose.grade)
	speed = move_toward(speed, clampf(cruise - 42.0 * grade, 3.0, 16.0), 1.6 * dt)
	var coast := grade < -0.045 and speed > 10.0
	cyclist.animate({"speed": speed, "cadence": 0.0 if coast else rpm, "coasting": coast,
		"curvature": -RidePhysics.curvature(world, route_s), "climb": 1.0 if grade > 0.04 else 0.0,
		"effort": 0.75, "tuck": 0.6 if coast else 0.0}, dt)
