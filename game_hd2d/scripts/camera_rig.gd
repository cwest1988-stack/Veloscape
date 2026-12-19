class_name CameraRig
extends Camera3D
## Chase / first-person / side / drone cameras that follow the rider smoothly and never dip into terrain.

enum Mode { CHASE, FIRST_PERSON, SIDE, DRONE, CUSTOM }
# Owner, 3 Dec 2026: "i want to keep it fixed to 2 angles so we can try and make it look like a pixel character by
# style choices": the ride has two views, straight behind (CHASE) and square on to the rider's right side (SIDE, no
# slow orbit any more: lock_side). First person and drone are still here (--camera=first|drone, the menu's drone) but
# out of the C key / Camera button cycle. CUSTOM allows placing & locking the camera anywhere via the bike computer.
var lock_side := true
const MODE_NAMES := ["Chase", "First person", "Side", "Drone", "Custom"]

var mode := Mode.CHASE
var custom_dist := 6.6
var custom_height := 2.0
var custom_side := 0.0
var custom_yaw := 0.0       # degrees around rider: 0 = behind, +90 = right side, -90 = left side, 180 = front
var custom_locked := false
var zoom := 1.0
var _pos := Vector3.ZERO
var _look := Vector3.ZERO
var _inited := false
var orbit := 0.0
var _dir := Vector3.FORWARD   # chase: the direction the camera looks along, turning after the rider
var _lift := 0.0              # chase: smoothed height of the rider
const CHASE_TURN := 3.2       # 1/s: how quickly the chase camera swings round behind the rider
# Testing the HD-2D pixel textures for shimmer (build spec C11 / criterion 12): --cam-drift=V slides the chase
# camera sideways at V m/s (towards the rider's right; negative = left) from its usual place, pure
# translation, starting --cam-drift-after=<s> after the camera first follows (default 0). Ride with --power=0,
# so only the camera moves.
var drift := 0.0
var _cam_from := Vector2(1e9, 0)        # testing: --cam-look=x,z,dist,up,fx,fz (look from towards fx, fz)
var _cam_look := Vector4(1e9, 0, 0, 0)   # testing: --cam-look=x,z[,dist[,up]] (hd_industry pictures)
var drift_after := 0.0
var _drift_t := 0.0
## Testing (9 Dec 2026, road-marking tours): > 0 = a map view from this many metres straight above the rider, the riding
## direction to the right of the picture and the nearside (left) kerb at the top; no depth blur. main.gd --jtour-cams=top.
var top_h := 0.0
var fixed_eye := Vector3.INF     # testing (main --jtour-cams=eye): a camera placed at fixed_eye looking at fixed_at
var fixed_at := Vector3.ZERO
# Chase framing A/B for the owner (R1 review, 29 Nov 2026; the default is unchanged): --chase-side=<m> how far the
# camera sits out from the rider towards the middle of the road (1.5 today; ~2.75 sees the rider about three
# quarters from behind, like the reference), --chase-pitch=<deg> tilts the view up (+4: a strip of sky over the houses).
var chase_side := 0.0   # owner, 3 Dec 2026: "camera directly behind the rider (not slight offset)"; was 1.5
var chase_pitch := 0.0

## HD-2D tilt-shift by DEPTH (owner, 28 Nov 2026: "add tilt shift like 2.5 games do"; R1 review, 29 Nov 2026: the
## screen-height blur in retro_screen.gdshader softened the first row of houses and almost every suburb roof, which
## read as a filter laid over the picture). Now nothing nearer than the rider's distance + TILT_SHARP m is touched,
## whatever its height on the screen; beyond that the blur grows to `tilt_px` (pixels at 1080p) over TILT_REACH m.
## A full-screen quad just in front of this camera reads the opaque picture and its depth; it draws first of the
## see-through things (render priority -128), so water and glass go on top of it. Taps nearer than the blur they
## would bring are left out, so a sharp house never smears into the blurred street behind it. The engine's own
## depth of field (_lens) can add softer far and near blur with --dof.
## --tilt-mode=depth (default) | screen (main.gd: the screen-height blur, made gentle) | old (exactly the R1 look:
## screen-height, 8 px) ; --tilt=N blur in px at 1080p for whichever mode (0 = off). The compatibility renderer
## falls back to "screen".
const TILT_SHARP := 20.0
const CHASE_FOCUS_EXTRA := 7.0 # Keep nearby facades crisp before the distant blur starts.
const TILT_REACH := 50.0
const TILT_DEFAULT := {"depth": 6.0, "screen": 3.5, "old": 8.0}
var tilt_mode := "depth"
var tilt_px := float(TILT_DEFAULT["depth"])
var _tilt_mi: MeshInstance3D
var _tilt_mat: ShaderMaterial
const TILT_SHADER := """
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D scr : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D dep : hint_depth_texture, filter_nearest, repeat_disable;
uniform float strength = 5.0;   // full blur, px at 1080p
uniform float focus = 8.0;      // m: the rider's distance from the camera
uniform float sharp = 20.0;     // m beyond the rider still untouched
uniform float reach = 50.0;     // m over which the blur grows to full

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);   // (a 2 x 2 quad: the whole screen)
}

float coc(vec2 uv, mat4 ip, float s) {
	float d = textureLod(dep, uv, 0.0).r;
	vec4 v = ip * vec4(uv * 2.0 - 1.0, d, 1.0);
	return s * smoothstep(focus + sharp, focus + sharp + reach, -v.z / v.w);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 px = 1.0 / VIEWPORT_SIZE;
	float s = strength * VIEWPORT_SIZE.y / 1080.0;
	float r = coc(uv, INV_PROJECTION_MATRIX, s);
	if (r < 0.5) {
		discard;                        // in focus: the picture stays exactly as drawn
	}
	vec3 acc = textureLod(scr, uv, 0.0).rgb;
	float wsum = 1.0;
	float lod = clamp(log2(r * 0.35), 0.0, 2.0);
	for (int i = 0; i < 16; i++) {      // 16 taps on a golden-angle spiral, as the screen-height version
		float a = float(i) * 2.399963;
		float rr = sqrt((float(i) + 0.5) / 16.0) * r;
		vec2 t = uv + vec2(cos(a), sin(a)) * rr * px;
		float w = clamp(coc(t, INV_PROJECTION_MATRIX, s) - rr + 1.0, 0.0, 1.0);   // (a nearer, sharper tap: left out)
		acc += textureLod(scr, t, lod).rgb * w;
		wsum += w;
	}
	ALBEDO = acc / wsum;
	ALPHA = 1.0;
}
"""

## HD-2D lens: a long lens from higher up (the ground's pixels show, the scene stacks up like a diorama)
## and a tilt-shift depth of field: sharp round the rider, soft in front and beyond.
# Low power mode keeps this depth blur (owner, 4 Dec 2026: "The blur is part of the charm to make it look like a 2.5d
# world"), one quality step down: built-in chip, 720 lines, GPU ms a frame: none 25.9, low 26.8 (speckled), MEDIUM 27.3
# (looks like high), high 28.2. Circle is the cheap shape here (half resolution): hexagon 42.0, box 36.6 at high.
# The depth tilt-shift on top (camera_rig TILT_SHADER) would be another 2.5 ms for little more: low power leaves it out.
const LOW_DOF_QUALITY := int(RenderingServer.DOF_BLUR_QUALITY_MEDIUM)
var _no_dof := true
const HD_FOV := 40.0
func _lens(focus: Vector3) -> void:
	var first := mode == Mode.FIRST_PERSON
	fov = 62.0 if first else HD_FOV
	var at := attributes as CameraAttributesPractical
	if at == null:
		return
	var d := global_position.distance_to(focus)
	var far_focus := d + (CHASE_FOCUS_EXTRA if mode == Mode.CHASE else 0.0)
	if _tilt_mi != null:
		_tilt_mi.visible = not first and tilt_px > 0.0
		_tilt_mat.set_shader_parameter("focus", far_focus)
	at.dof_blur_far_enabled = not first and not _no_dof
	at.dof_blur_near_enabled = not first and not _no_dof
	at.dof_blur_far_distance = far_focus + 18.0
	at.dof_blur_far_transition = 45.0
	at.dof_blur_near_distance = maxf(d - 3.0, 0.5)
	at.dof_blur_near_transition = 3.0
	if mode == Mode.DRONE:
		# from 30 m up and back, the houses between the camera and the rider (18-28 m away) sat inside the near
		# blur although the tilt-shift's sharp band crosses them: their roofs smeared (criterion 14). The near blur
		# starts at half the distance instead, for things right under the camera.
		at.dof_blur_near_distance = maxf(d * 0.45, 0.5)
		at.dof_blur_near_transition = d * 0.15

func _ready() -> void:
	var at := CameraAttributesPractical.new()
	at.dof_blur_amount = 0.09
	attributes = at
	_no_dof = not OS.get_cmdline_user_args().has("--dof")
	# (the default low quality leaves a faint screen-door pattern over the whole picture)
	var dof_q := int(RenderingServer.DOF_BLUR_QUALITY_HIGH)
	var dof_s := int(RenderingServer.DOF_BOKEH_CIRCLE)
	if Settings.low():
		dof_q = LOW_DOF_QUALITY
		_no_dof = _no_dof or OS.get_cmdline_user_args().has("--lp-no-dof")
	if OS.get_cmdline_user_args().has("--no-dof"):      # testing (15 Dec 2026): no depth-of-field blur at all
		_no_dof = true
	for a in OS.get_cmdline_user_args():      # testing: --dof-quality=0..3 (very low .. high), --dof-shape=0..2 (box, hexagon, circle)
		if a.begins_with("--dof-quality="):
			dof_q = clampi(int(a.trim_prefix("--dof-quality=")), 0, 3)
		elif a.begins_with("--dof-shape="):
			dof_s = clampi(int(a.trim_prefix("--dof-shape=")), 0, 2)
	RenderingServer.camera_attributes_set_dof_blur_quality(dof_q as RenderingServer.DOFBlurQuality, false)
	RenderingServer.camera_attributes_set_dof_blur_bokeh_shape(dof_s as RenderingServer.DOFBokehShape)
	fov = 62.0
	near = 0.1
	far = 9000.0
	# Testing: --cam-zoom=6 pulls the cameras far back (e.g. drone views of distant terrain LOD).
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--cam-zoom="):
			zoom = clampf(float(a.trim_prefix("--cam-zoom=")), 0.2, 20.0)
		elif a.begins_with("--cam-drift="):
			drift = float(a.trim_prefix("--cam-drift="))
		elif a.begins_with("--cam-drift-after="):
			drift_after = float(a.trim_prefix("--cam-drift-after="))
		elif a.begins_with("--cam-look="):
			var cl := a.trim_prefix("--cam-look=").split_floats(",")
			_cam_look = Vector4(cl[0], cl[1], cl[2] if cl.size() > 2 else 70.0, cl[3] if cl.size() > 3 else 25.0)
			if cl.size() > 5:
				_cam_from = Vector2(cl[4], cl[5])
		elif a.begins_with("--chase-side="):
			chase_side = float(a.trim_prefix("--chase-side="))
		elif a.begins_with("--chase-pitch="):
			chase_pitch = float(a.trim_prefix("--chase-pitch="))
		elif a.begins_with("--tilt-mode="):
			tilt_mode = a.trim_prefix("--tilt-mode=")
	if not TILT_DEFAULT.has(tilt_mode):
		tilt_mode = "depth"
	if tilt_mode == "depth" and Settings.lp("t"):
		tilt_mode = "screen"            # low power mode: the screen-height blur (no depth read, no second screen copy)
	if tilt_mode == "depth" and RenderingServer.get_current_rendering_method() == "gl_compatibility":
		tilt_mode = "screen"
	tilt_px = TILT_DEFAULT[tilt_mode]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--tilt="):
			tilt_px = float(a.trim_prefix("--tilt="))
	if tilt_mode == "depth":
		_tilt_mat = ShaderMaterial.new()
		var sh := Shader.new()
		sh.code = TILT_SHADER
		_tilt_mat.shader = sh
		_tilt_mat.render_priority = Material.RENDER_PRIORITY_MIN
		_tilt_mat.set_shader_parameter("strength", tilt_px)
		_tilt_mat.set_shader_parameter("sharp", TILT_SHARP)
		_tilt_mat.set_shader_parameter("reach", TILT_REACH)
		_tilt_mi = MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(2, 2)
		_tilt_mi.mesh = qm
		_tilt_mi.material_override = _tilt_mat
		_tilt_mi.extra_cull_margin = 16384.0          # (never culled: the vertex shader puts it on the screen)
		_tilt_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_tilt_mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_tilt_mi.visible = false
		add_child(_tilt_mi)

func cycle() -> String:
	if custom_locked:
		return "Locked (Custom)"
	mode = Mode.SIDE if mode == Mode.CHASE else Mode.CHASE
	_inited = false
	return MODE_NAMES[mode]


func set_preset(preset: String) -> String:
	if custom_locked and preset != "custom":
		custom_locked = false
	match preset:
		"chase":
			mode = Mode.CHASE
		"side":
			mode = Mode.SIDE
		"custom":
			if mode != Mode.CUSTOM:
				snap_custom_from_current()
			mode = Mode.CUSTOM
	_inited = false
	return MODE_NAMES[mode]


func snap_custom_from_current() -> void:
	if mode == Mode.SIDE:
		custom_dist = 10.5
		custom_height = 4.2
		custom_side = 0.0
		custom_yaw = 90.0
	elif mode == Mode.DRONE:
		custom_dist = 18.0
		custom_height = 11.0
		custom_side = 3.0
		custom_yaw = 20.0
	elif mode != Mode.CUSTOM:
		custom_dist = 6.6
		custom_height = 2.0
		custom_side = 0.0
		custom_yaw = 0.0
	mode = Mode.CUSTOM


func nudge_custom(action: String, scale := 1.0) -> bool:
	if custom_locked:
		return false
	if mode != Mode.CUSTOM:
		snap_custom_from_current()
	match action:
		"up":
			custom_height = clampf(custom_height + 0.45 * scale, 0.7, 18.0)
		"down":
			custom_height = clampf(custom_height - 0.45 * scale, 0.7, 18.0)
		"left":
			custom_side = clampf(custom_side - 0.55 * scale, -10.0, 10.0)
		"right":
			custom_side = clampf(custom_side + 0.55 * scale, -10.0, 10.0)
		"twist_left":
			custom_yaw = wrapf(custom_yaw - 10.0 * scale, -180.0, 180.0)
		"twist_right":
			custom_yaw = wrapf(custom_yaw + 10.0 * scale, -180.0, 180.0)
		"zoom_in":
			custom_dist = clampf(custom_dist - 0.65 * scale, 2.2, 24.0)
		"zoom_out":
			custom_dist = clampf(custom_dist + 0.65 * scale, 2.2, 24.0)
		_:
			return false
	return true


func set_custom_locked(locked: bool) -> void:
	if locked and mode != Mode.CUSTOM:
		snap_custom_from_current()
	custom_locked = locked


func reset_custom() -> void:
	custom_locked = false
	custom_dist = 6.6
	custom_height = 2.0
	custom_side = 0.0
	custom_yaw = 0.0
	mode = Mode.CHASE
	_inited = false


func get_custom_state() -> Dictionary:
	return {
		"mode": MODE_NAMES[mode].to_lower(),
		"dist": snappedf(custom_dist, 0.05),
		"height": snappedf(custom_height, 0.05),
		"side": snappedf(custom_side, 0.05),
		"yaw": snappedf(custom_yaw, 0.5),
		"locked": custom_locked,
	}


func apply_custom_state(d: Dictionary) -> void:
	if d.is_empty():
		return
	custom_dist = clampf(float(d.get("dist", 6.6)), 2.2, 24.0)
	custom_height = clampf(float(d.get("height", 2.0)), 0.7, 18.0)
	custom_side = clampf(float(d.get("side", 0.0)), -10.0, 10.0)
	custom_yaw = wrapf(float(d.get("yaw", 0.0)), -180.0, 180.0)
	custom_locked = bool(d.get("locked", false))
	var saved_mode := str(d.get("mode", "chase")).to_lower()
	if custom_locked or saved_mode == "custom":
		mode = Mode.CUSTOM
		_inited = false
	elif saved_mode == "side":
		mode = Mode.SIDE
		_inited = false
	elif saved_mode == "chase":
		mode = Mode.CHASE
		_inited = false

## A journey moved the whole scene by d (journey.gd, at a section's cut): the camera's smoothing goes with it.
func shift(d: Vector3) -> void:
	_pos += d
	_look += d
	global_position += d

func follow(rider_pos: Vector3, forward: Vector3, world: WorldData, dt: float) -> void:
	if fixed_eye != Vector3.INF:
		global_position = fixed_eye
		look_at(fixed_at, Vector3.UP)
		return
	var flat := Vector3(forward.x, 0, forward.z).normalized()
	var right := flat.cross(Vector3.UP)
	_lens(rider_pos + Vector3.UP * 0.9)
	if top_h > 0.0:
		var at := attributes as CameraAttributesPractical
		if at != null:
			at.dof_blur_far_enabled = false
			at.dof_blur_near_enabled = false
		if _tilt_mi != null:
			_tilt_mi.visible = false
		look_at_from_position(rider_pos + Vector3.UP * top_h, rider_pos, -right)
		return
	var target: Vector3
	var look: Vector3
	var rate := 4.0
	match mode:
		Mode.CHASE:
			# Fixed distance behind the rider, along a direction that turns after them. It used to
			# chase a point in the world, so it fell back with speed, lurched forward whenever the
			# rider braked for a bend and slid sideways through it.
			if not _inited:
				_dir = flat
				_lift = rider_pos.y
			var ang := _dir.signed_angle_to(flat, Vector3.UP)
			_dir = _dir.rotated(Vector3.UP, ang * (1.0 - exp(-CHASE_TURN * dt))).normalized()
			_lift = lerpf(_lift, rider_pos.y, 1.0 - exp(-6.0 * dt))
			var base := Vector3(rider_pos.x, _lift, rider_pos.z)
			# over the middle of the road, a little behind and above: the rider large and to the kerb
			# side of the picture, the street running away to a horizon near the top
			var mid := _dir.cross(Vector3.UP) * (-world.lane_side * chase_side)
			# owner, 30 Nov 2026: "move the position of the chase camera so its lower down" (was 3.3 + 0.4 = 3.7 m up)
			# owner, 3 Dec 2026: "also move camera down slightly" (was 2.0 + 0.4 = 2.4 m up)
			_pos = base + mid - _dir * 6.6 * zoom + Vector3.UP * (1.6 + 0.4 * zoom)
			_look = base + mid + _dir * 5.5 + Vector3.UP * 0.8
			if chase_pitch != 0.0:
				# (turned about the camera's right-hand axis: + looks up)
				_look = _pos + (_look - _pos).rotated(_dir.cross(Vector3.UP).normalized(), deg_to_rad(chase_pitch))
			if drift != 0.0:
				_drift_t += dt
				var side := _dir.cross(Vector3.UP) * (drift * maxf(_drift_t - drift_after, 0.0))
				_pos += side
				_look += side
			_inited = true
			var gy := world.height_at(_pos.x, _pos.z)
			if _pos.y < gy + 1.2:
				_pos.y = gy + 1.2
			look_at_from_position(_pos, _look, Vector3.UP)
			return
		Mode.FIRST_PERSON:
			target = rider_pos + forward * -0.35 + Vector3.UP * 1.55
			look = rider_pos + forward * 25.0 + Vector3.UP * 1.1
			rate = 18.0
		Mode.SIDE:
			if lock_side:        # sprite-sheet rider: square on to the rider's right side, no drift or lag
				orbit = 0.0
				rate = 30.0
			else:
				orbit += dt * 0.05
			var side := (right * cos(orbit) - flat * sin(orbit)).normalized()
			target = rider_pos + side * 10.5 * zoom + Vector3.UP * 4.2
			look = rider_pos + Vector3.UP * 0.9
		Mode.DRONE:
			target = rider_pos - flat * 26.0 * zoom + right * 10.0 + Vector3.UP * 16.0 * zoom
			look = rider_pos + flat * 20.0
			rate = 1.6
		Mode.CUSTOM:
			if not _inited:
				_dir = flat
				_lift = rider_pos.y
			var ang_c := _dir.signed_angle_to(flat, Vector3.UP)
			_dir = _dir.rotated(Vector3.UP, ang_c * (1.0 - exp(-CHASE_TURN * dt))).normalized()
			_lift = lerpf(_lift, rider_pos.y, 1.0 - exp(-6.0 * dt))
			var base_c := Vector3(rider_pos.x, _lift, rider_pos.z)
			# Orbit ray around rider: 0 deg = behind (-_dir), +90 deg = right side, 180 deg = front
			var orbit_dir := (-_dir).rotated(Vector3.UP, deg_to_rad(custom_yaw)).normalized()
			var view_fwd := (-orbit_dir).normalized()
			var view_right := view_fwd.cross(Vector3.UP).normalized()
			target = base_c + orbit_dir * (custom_dist * zoom) + view_right * custom_side + Vector3.UP * custom_height
			look = base_c + view_right * (custom_side * 0.65) + Vector3.UP * 0.95
			rate = 12.0
	if not _inited:
		_pos = target
		_look = look
		_inited = true
	var k := 1.0 - exp(-rate * dt)
	_pos = _pos.lerp(target, k)
	_look = _look.lerp(look, 1.0 - exp(-rate * 1.5 * dt))
	var ground := world.height_at(_pos.x, _pos.z)
	if _pos.y < ground + 1.2:
		_pos.y = ground + 1.2
	if _cam_look.x < 1e8:     # testing: --cam-look=x,z[,dist[,up]] looks at that world point from the rider's side
		var tp := Vector3(_cam_look.x, world.height_at(_cam_look.x, _cam_look.y), _cam_look.y)
		var away := Vector3(rider_pos.x - tp.x, 0.0, rider_pos.z - tp.z).normalized()
		if _cam_from.x < 1e8:
			away = Vector3(_cam_from.x - tp.x, 0.0, _cam_from.y - tp.z).normalized()
		look_at_from_position(tp + away * _cam_look.z + Vector3.UP * _cam_look.w, tp, Vector3.UP)
		return
	look_at_from_position(_pos, _look, Vector3.UP)

