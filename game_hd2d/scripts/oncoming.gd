extends Node3D
## One reusable ambient cyclist. No race, timing, collision or trainer state.
# Garage v14, rendered by the player's SpriteRider pass (tools/bake_oncoming.gd).
const KITS := ["pixel_f_canyon_aeroad", "pixel_m_canyon_aeroad", "pixel_f_supersix_54", "pixel_m_supersix_54"]
# Each row holds two elevations. Mirror the opposite approach to keep the
# sheets within 2048 px and spend more of the rows on the chase view.
const YAWS := [0, 5, 10, 15, 20, 25, 30, 36, 44, 55, 70, 90, 110, 135, 160, 180]
const CENTRE := 0.92
const SPAN := 2.6 * 112.0 / 127.75
const STEPS := 8
const CLEARANCE := 45.0
var rng := RandomNumberGenerator.new()
var cyclist: Node3D
var wait_s := 0.0
var gap := 0.0
var cruise := 0.0
var rpm := 0.0
var speed := 0.0
var _last_s := 0.0
var _kit := -1
var _sheets: Array[Texture2D] = []
var _sprite: Sprite3D
var _shadow: Sprite3D
var _phase := 0.0
var _lean := 0.0

func _ready() -> void:
	rng.randomize()
	cyclist = Node3D.new()
	add_child(cyclist)
	_sprite = Sprite3D.new()
	_sprite.hframes = STEPS * 2
	_sprite.vframes = YAWS.size()
	_sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	_sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	_sprite.alpha_scissor_threshold = 0.22
	_sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cyclist.add_child(_sprite)
	# The camera-facing picture is depth biased. Cast from a road-aligned
	# side silhouette instead so the shadow stays under both tyres.
	_shadow = _sprite.duplicate() as Sprite3D
	_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	cyclist.add_child(_shadow)
	for kit in KITS:
		var path := Settings.assets_dir().path_join("models_hd2d/oncoming/%s.png" % kit)
		var img := Image.load_from_file(path)
		if img == null or img.is_empty():
			continue
		img.fix_alpha_edges()
		img.generate_mipmaps()
		_sheets.append(ImageTexture.create_from_image(img))
	reset()

func reset() -> void:
	cyclist.visible = false
	wait_s = rng.randf_range(1.0, 5.0)

func _new_kit() -> void:
	if _kit < 0 or _sheets.size() == 1:
		_kit = rng.randi_range(0, _sheets.size() - 1)
	else:
		_kit = (_kit + rng.randi_range(1, _sheets.size() - 1)) % _sheets.size()
	_sprite.texture = _sheets[_kit]
	_sprite.pixel_size = SPAN * _sprite.hframes / _sprite.texture.get_width()
	_shadow.texture = _sprite.texture
	_shadow.pixel_size = _sprite.pixel_size
	_phase = rng.randf()
	_lean = 0.0

# The camera is about 2 m high, typically 4 m across the road from the
# oncoming lane. Match the sightline to the tyres, including road grade.
static func elevation(yaw: float, high: int) -> float:
	if high == 0:
		return 0.0
	return clampf(atan(0.5 * sin(yaw)), deg_to_rad(3.0), deg_to_rad(19.0))

func _animate(coast: bool, curvature: float, dt: float) -> void:
	if not coast:
		_phase = fposmod(_phase + rpm * dt / 60.0, 1.0)
	_lean = lerpf(_lean, clampf(atan(speed * speed * curvature / 9.81), -0.32, 0.32), 1.0 - exp(-4.0 * dt))
	var cam := get_viewport().get_camera_3d()
	var roll := Basis(Vector3.FORWARD, _lean)
	var eye := roll.inverse() * cyclist.to_local(cam.global_position) if cam else Vector3.FORWARD * 20.0
	var angle := atan2(-eye.x, -eye.z)
	var row := 0
	while row + 1 < YAWS.size() and absf(rad_to_deg(angle)) > (YAWS[row] + YAWS[row + 1]) * 0.5:
		row += 1
	var pitch := atan2(eye.y, Vector2(eye.x, eye.z).length())
	var high := int(pitch > elevation(deg_to_rad(YAWS[row]), 1) * 0.5)
	_sprite.flip_h = angle < 0.0 and row > 0 and row < YAWS.size() - 1
	_sprite.frame_coords = Vector2i(high * STEPS + floori(_phase * STEPS), row)
	_shadow.frame_coords = Vector2i(floori(_phase * STEPS), YAWS.find(90))
	_shadow.basis = roll * Basis(Vector3.UP, -PI * 0.5)
	_shadow.position = roll * Vector3.UP * CENTRE
	# Keep the figure vertical in bike space. Offset the centre so the
	# projected midpoint of the two baked tyre contacts sits on the road.
	var baked := elevation(deg_to_rad(YAWS[row]), high)
	var facing := Basis(Vector3.UP, angle + PI)
	var centre := Vector3.UP * CENTRE
	var ray := eye - centre
	var dist := maxf(ray.length(), 0.01)
	var tilt := atan2(ray.y, Vector2(ray.x, ray.z).length())
	facing = facing * Basis(Vector3.RIGHT, -tilt)
	centre += facing.y * CENTRE * (cos(baked) - cos(tilt))
	# Same depth allowance as the player sprite. Scaling about the camera
	# preserves the projected size while keeping the near tyre above asphalt.
	var pull := minf(0.78 * absf(cos(angle)) + 0.08, dist * 0.25)
	var scale_factor := 1.0 - pull / dist
	_sprite.basis = (roll * facing).scaled(Vector3.ONE * scale_factor)
	_sprite.position = roll * eye.lerp(centre, scale_factor)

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
	if _sheets.is_empty():
		return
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
	_animate(coast, -RidePhysics.curvature(world, route_s), dt)
