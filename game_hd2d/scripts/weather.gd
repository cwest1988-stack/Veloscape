extends Node3D
## Weather for a ride (owner, 20 Nov 2026: "then add weather"; from the British-roads list: drizzle
## and valley mist). Settings.weather: "auto" (picked at each ride start, by the season: British
## weather, so grey and damp more often than not), "clear", "cloudy", "drizzle", "mist";
## --weather=<kind> for one run.
##  - cloudy: a full grey sky (SkyEnv cloud cover 0.85).
##  - drizzle: low cloud, fine rain streaks round the camera (GPU particles that stay in the world as
##    the camera moves through them), the road wet with puddles (shader global "wetness", read by
##    road.gdshader like winter's wet), a little haze.
##  - mist: pale volumetric fog within VOL_LEN m of the camera (the holo void beyond is untouched),
##    thickest in the valleys: its density eases from full at the lowest point of the route to
##    0.4 of it MIST_RISE m above it, from the rider's height each frame; the road damp.
## main.gd: setup() at ride start, clouds() into SkyEnv.set_time, apply_env() after every set_time,
## update() every ride frame. Use with preload (no class_name).

const VOL_LEN := 140.0
const MIST_DENSITY := 0.10
const MIST_RISE := 70.0
const DRIZZLE_HAZE := 0.006
const KINDS := ["clear", "cloudy", "drizzle", "mist", "snow"]
const NAMES := {"clear": "Clear", "cloudy": "Cloudy", "drizzle": "Drizzle", "mist": "Valley mist", "snow": "Snowfall"}

var kind := "clear"
var _wanted := "auto"
var _rain: GPUParticles3D
var _snow: GPUParticles3D
var _env: Environment
var _vol0 := {}            # the preset's own volumetric fog, put back when the weather clears
var _lo := 0.0             # lowest / highest road on the route
var _hi := 100.0
var _mist_k := 1.0

## Pick the ride's weather (season: 0 spring .. 3 winter) and get ready for this world.
func setup(world: WorldData, season: float, wanted: String) -> void:
	_wanted = wanted
	kind = wanted
	if not KINDS.has(kind):
		var sea := fposmod(season, 4.0)
		var is_winter := sea >= 2.88 and sea < 3.94
		var winter := 1.0 - minf(absf(sea - 3.3), absf(sea + 0.7)) / 1.5     # 1 in midwinter, 0 by midsummer
		winter = clampf(winter, 0.0, 1.0)
		var w := {"clear": lerpf(0.38, 0.14, winter), "cloudy": 0.24 if is_winter else 0.32,
			"drizzle": 0.06 if is_winter else lerpf(0.16, 0.28, winter),
			"mist": 0.08 if is_winter else lerpf(0.14, 0.20, winter),
			"snow": 0.56 if is_winter else 0.0}
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		var total := 0.0
		for k in KINDS:
			total += float(w[k])
		var r: float = rng.randf() * total
		kind = "clear"
		for k in KINDS:
			r -= float(w[k])
			if r <= 0.0:
				kind = k
				break
	_lo = 1e9
	_hi = -1e9
	var step := maxf(20.0, world.length / 400.0)
	var s := 0.0
	while s <= world.length:
		var y: float = (world.pose_at(s)["pos"] as Vector3).y
		_lo = minf(_lo, y)
		_hi = maxf(_hi, y)
		s += step
	_sync_particles()

func _sync_particles() -> void:
	RenderingServer.global_shader_parameter_set("wetness", {"drizzle": 1.0, "mist": 0.35, "snow": 0.25}.get(kind, 0.0))
	if kind == "drizzle":
		_make_rain()
	elif _rain != null:
		_rain.queue_free()
		_rain = null
	if kind == "snow":
		_make_snow()
	elif _snow != null:
		_snow.queue_free()
		_snow = null

## Live season switch mid-ride: toggle snowfall smoothly when in auto weather mode.
func set_season(season: float) -> void:
	if _wanted != "auto" and KINDS.has(_wanted):
		return
	var sea := fposmod(season, 4.0)
	var is_winter := sea >= 2.88 and sea < 3.94
	if is_winter and kind != "snow":
		kind = "snow"
		_sync_particles()
	elif not is_winter and kind == "snow":
		kind = "clear"
		_sync_particles()

## Cloud cover for SkyEnv.set_time, from the setting's own.
func clouds(base: float) -> float:
	match kind:
		"cloudy":
			return maxf(base, 0.85)
		"drizzle":
			return 0.97
		"mist":
			return maxf(base, 0.75)
		"snow":
			return maxf(base, 0.80)
	return base

## After SkyEnv.set_time (which resets the fog): the weather's haze and mist.
func apply_env(sky: SkyEnv) -> void:
	_env = sky.env
	if _vol0.is_empty():
		_vol0 = {"on": _env.volumetric_fog_enabled, "density": _env.volumetric_fog_density,
			"length": _env.volumetric_fog_length, "albedo": _env.volumetric_fog_albedo,
			"aniso": _env.volumetric_fog_anisotropy, "sky": _env.volumetric_fog_sky_affect,
			"inject": _env.volumetric_fog_ambient_inject}
	_restore_vol()
	if kind == "drizzle" or kind == "mist":
		_env.volumetric_fog_enabled = true
		_env.volumetric_fog_length = VOL_LEN
		_env.volumetric_fog_sky_affect = 0.0
		_env.volumetric_fog_anisotropy = 0.2
		_env.volumetric_fog_ambient_inject = 0.7      # lit by the grey sky too, so it reads pale, not dark
		var night := sky.night_k
		_env.volumetric_fog_albedo = Color(0.82, 0.84, 0.86).lerp(Color(0.10, 0.11, 0.14), night)
		_env.volumetric_fog_density = DRIZZLE_HAZE if kind == "drizzle" else MIST_DENSITY * _mist_k
		if not sky.holo:
			_env.fog_density *= 1.8 if kind == "drizzle" else 2.6
			_env.fog_light_color = _env.fog_light_color.lerp(Color(0.62, 0.64, 0.67), 0.6)

func _restore_vol() -> void:
	_env.volumetric_fog_enabled = _vol0["on"]
	_env.volumetric_fog_density = _vol0["density"]
	_env.volumetric_fog_length = _vol0["length"]
	_env.volumetric_fog_albedo = _vol0["albedo"]
	_env.volumetric_fog_anisotropy = _vol0["aniso"]
	_env.volumetric_fog_sky_affect = _vol0["sky"]
	_env.volumetric_fog_ambient_inject = _vol0["inject"]

## Each ride frame: the rain follows the camera; the mist thins as the road climbs out of the valley.
func update(cam_pos: Vector3, rider_y: float, _dt: float) -> void:
	if _rain != null:
		_rain.global_position = cam_pos + Vector3(0, 9.0, 0)
	if _snow != null:
		_snow.global_position = cam_pos + Vector3(0, 10.0, 0)
	if kind == "mist" and _env != null:
		var rise := clampf((rider_y - _lo) / maxf(MIST_RISE, 1.0), 0.0, 1.0)
		_mist_k = lerpf(1.0, 0.4, smoothstep(0.0, 1.0, rise))
		_env.volumetric_fog_density = MIST_DENSITY * _mist_k

## A journey moved the whole scene by d (journey.gd, at a section's cut): the drops, which stay where they are in the
## world, start again round the camera (preprocess fills the air at once).
func shifted(d: Vector3) -> void:
	if _rain != null:
		_rain.global_position += d
		_rain.restart()
	if _snow != null:
		_snow.global_position += d
		_snow.restart()

## The weather is over (back to the menu): fog, wet road and rain as the settings have them.
func clear_all() -> void:
	RenderingServer.global_shader_parameter_set("wetness", 0.0)
	if _env != null and not _vol0.is_empty():
		_restore_vol()
	kind = "clear"

func _make_rain() -> void:
	if _rain != null:
		return
	_rain = GPUParticles3D.new()
	_rain.amount = 9000
	_rain.lifetime = 1.6
	_rain.preprocess = 1.6
	_rain.local_coords = false            # drops stay in the world as the camera moves through them
	_rain.visibility_aabb = AABB(Vector3(-30, -30, -30), Vector3(60, 45, 60))
	_rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(16, 1, 16)
	pm.direction = Vector3(0.12, -1, 0.05)
	pm.spread = 3.0
	pm.initial_velocity_min = 6.5
	pm.initial_velocity_max = 8.0
	pm.gravity = Vector3(0, -2.0, 0)
	_rain.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.004, 0.16)          # drizzle: fine, short streaks
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.80, 0.84, 0.90, 0.22)
	m.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	m.billboard_keep_scale = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	q.material = m
	_rain.draw_pass_1 = q
	add_child(_rain)

func _make_snow() -> void:
	if _snow != null:
		return
	_snow = GPUParticles3D.new()
	_snow.amount = 3600
	_snow.lifetime = 5.5
	_snow.preprocess = 4.5
	_snow.local_coords = false
	_snow.visibility_aabb = AABB(Vector3(-34, -22, -34), Vector3(68, 38, 68))
	_snow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(22, 3, 22)
	pm.direction = Vector3(0.28, -1.0, 0.14)
	pm.spread = 22.0
	pm.initial_velocity_min = 1.6
	pm.initial_velocity_max = 2.8
	pm.gravity = Vector3(0.2, -0.35, 0.1)
	pm.scale_min = 0.7
	pm.scale_max = 1.6
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.85
	pm.turbulence_noise_scale = 3.5
	_snow.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.055, 0.055)       # crisp pixel-art snowflake squares
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.95, 0.98, 1.0, 0.88)
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.billboard_keep_scale = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	q.material = m
	_snow.draw_pass_1 = q
	add_child(_snow)
