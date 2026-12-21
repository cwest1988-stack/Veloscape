extends Node3D
## One reusable ambient cyclist. No race, timing, collision or trainer state.
# Garage v14, rendered by the player's SpriteRider pass (tools/bake_oncoming.gd).
const KITS := ["pixel_f_canyon_aeroad", "pixel_m_canyon_aeroad", "pixel_f_supersix_54", "pixel_m_supersix_54"]
const VIEWS := 16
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
var _phase := 0.0
var _lean := 0.0

func _ready() -> void:
	rng.randomize()
	cyclist = Node3D.new()
	add_child(cyclist)
	_sprite = Sprite3D.new()
	_sprite.hframes = STEPS
	_sprite.vframes = VIEWS
	_sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	_sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	_sprite.alpha_scissor_threshold = 0.22
	_sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	cyclist.add_child(_sprite)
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
	_sprite.pixel_size = 2.6 * STEPS / _sprite.texture.get_width()
	_phase = rng.randf()
	_lean = 0.0

func _animate(coast: bool, curvature: float, dt: float) -> void:
	if not coast:
		_phase = fposmod(_phase + rpm * dt / 60.0, 1.0)
	_lean = lerpf(_lean, clampf(atan(speed * speed * curvature / 9.81), -0.32, 0.32), 1.0 - exp(-4.0 * dt))
	# Yaw around the bike's local up axis, retaining the slope and tyre contact.
	var cam := get_viewport().get_camera_3d()
	var ray := cyclist.to_local(cam.global_position) if cam else Vector3.FORWARD
	var angle := atan2(-ray.x, -ray.z)
	var row := posmod(roundi(angle * VIEWS / TAU), VIEWS)
	_sprite.frame_coords = Vector2i(floori(_phase * STEPS), row)
	var roll := Basis(Vector3.FORWARD, _lean)
	_sprite.basis = roll * Basis(Vector3.UP, angle + PI)
	_sprite.position = roll * Vector3.UP * 0.92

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
