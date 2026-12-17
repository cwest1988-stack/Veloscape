class_name SkyEnv
extends Node3D
## Sky with procedural clouds, sun position/colour from time of day, fog/aerial perspective, post FX.

var sun: DirectionalLight3D
var env: Environment
var sky_mat: ShaderMaterial   # shaders/sky_physical.gdshader (realistic lighting step 1)
const SKY_SHADER := preload("res://shaders/sky_physical.gdshader")
var world_env: WorldEnvironment
var holo := false
var vr_colour := Color(0.25, 0.85, 1.0)   # the holo style's glow (main.gd: the HUD accent); tints the void a little
var _hours := 15.0
var _cover := 0.4
## The time of year (main.gd _apply_season; 0 = 1 March, 1 = 1 June, 2 = 1 September, 3 = 1 December): the sun's
## height and how far round it swings follow it (owner, 5 Dec 2026: seasonal everything; a low winter sun).
static var season := 1.5
var _base_fog := 0.0003
var night_k := 0.0            # 0 day .. 1 full night (also the shader global "night")
signal night_changed(k: float)
## Where the moon stands at night (it is the directional light then): high in the south-east.
const MOON_DIR := Vector3(0.42, 0.62, 0.66)
const MOON_ENERGY := 0.14
const MOON_COLOUR := Color(0.62, 0.72, 1.0)

## HD-2D light, R1 review (29 Nov 2026): shade was crushed to near-black (Y 14-19 on shaded brick against 47-59
## for the reference's deepest porch shade), shadows went olive from the grass-coloured ground in the sky's
## radiance, SSAO drew soft halos and smooth ramps under the eaves, and the soft shadow filter's jitter left a
## speckle of single pixels on part-shadowed walls. Now, by default:
## - a FILL: ambient light is part sky (FILL_SKY) and part a flat, slightly cool colour (FILL_COLOUR x FILL_ENERGY),
##   so shade sits at about a third of the lit face (pixel-art shade: one readable tone, not black). NOTE: with
##   the sky contribution at 1.0 Godot ignores ambient_light_energy (the old 1.8 did nothing by day);
## - neutral bounce: the sky shader's ground below the horizon is grey in the light it gives (bounce_color),
##   green only where the sky is seen;
## - no SSAO, and hard sun shadows (blur 0 + the hard filter: no per-pixel jitter).
## - the sun (the KEY) a little weaker by day, so with the fill a lit wall comes out about as bright as before
##   while the shade comes up (sky_physical's `sun_k` keeps the sky itself drawn as for the full sun).
## Switches: --light=r1 puts the R1 light back (for the owner's A/B); --fill=E / --fill-sky=S / --key=K try other
## fills and sun strengths; --grade=ref the reference-like grade (owner's call, spec left the grade out):
## saturation 1.02, brighter exposure (frame mean Y ~85, p10 >= 30), slightly softer contrast.
const FILL_SKY := 0.5
const FILL_COLOUR := Color(0.86, 0.88, 0.94)
const FILL_ENERGY := 0.30
const KEY := 1.0
const NIGHT_AMBIENT := Color(0.030, 0.040, 0.070)
const LOW_FILL := Color(0.716, 0.814, 0.92)     # low power mode's fill light (stands in for the sky + the flat fill)
const LOW_FILL_ENERGY := 0.36
const LOW_FOG := Color(0.70, 0.78, 0.86)      # ... and its haze colour (the sky near the horizon on a clear afternoon)
const LOW_FOG_CURVE := 1.2
const LOW_AERIAL := 0.0
const LOW_HAZE := Vector3(1.0, 0.02, 0.09)     # the sky's foot in the haze colour: strength, full below / none above (sine of the height)
const LOW_EXPOSURE := 1.09
var light_r1 := false
var grade := ""
var fill_energy := FILL_ENERGY
var fill_sky := FILL_SKY
var key_k := KEY

static func _user_arg(key: String, dflt: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + key + "="):
			return a.trim_prefix("--" + key + "=")
	return dflt

func setup(preset: Dictionary, hours: float, cloud_cover: float) -> void:
	light_r1 = _user_arg("light", "") == "r1"
	grade = _user_arg("grade", "")
	fill_energy = float(_user_arg("fill", str(FILL_ENERGY)))
	fill_sky = float(_user_arg("fill-sky", str(FILL_SKY)))
	key_k = 1.0 if light_r1 else float(_user_arg("key", str(KEY)))
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = bool(preset.get("shadows", true))
	# Two shadow layers on High and below: measured on the owner's RX 9060 at 4K (19 Nov 2026), the
	# four-layer 600 m shadows drew the scenery four times over (~15 M more triangles a frame).
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if int(preset.get("shadow_splits", 4)) == 2 else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = preset["shadow_dist"]
	sun.directional_shadow_split_1 = 0.05
	sun.directional_shadow_split_2 = 0.15
	sun.directional_shadow_split_3 = 0.4
	sun.directional_shadow_blend_splits = true
	# testing: --shadow-test=splits:dist:blend (e.g. 2:400:0) to measure what the sun's shadows cost
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shadow-test="):
			var v := a.trim_prefix("--shadow-test=").split(":")
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if v[0] == "2" else (DirectionalLight3D.SHADOW_ORTHOGONAL if v[0] == "1" else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
			sun.directional_shadow_max_distance = float(v[1])
			sun.directional_shadow_blend_splits = v[2] == "1"
			if v[0] == "0":
				sun.shadow_enabled = false
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.2
	sun.shadow_blur = 1.2
	if not light_r1:
		# HD-2D: hard sun shadows. The soft filter rotates its taps per screen pixel, so a wall in part shadow
		# was a checker of lit and shaded pixels (25% lone pixels on the render house, R1); hard, it is one edge.
		sun.shadow_blur = 0.0
		RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD)
	if not light_r1 and not OS.get_cmdline_user_args().has("--shadow-old"):
		_road_shadows()
	add_child(sun)

	sky_mat = ShaderMaterial.new()
	sky_mat.shader = SKY_SHADER
	sky_mat.set_shader_parameter("cloud_tex", _cloud_panorama(cloud_cover))
	if light_r1:
		# (ground_color's default in sky_physical.gdshader: get_shader_parameter gives null for a uniform never set)
		sky_mat.set_shader_parameter("bounce_color", Color(0.17, 0.19, 0.11))
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	sky.radiance_size = Sky.RADIANCE_SIZE_256

	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.0
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 1.5 / float(preset["view"])
	_base_fog = env.fog_density
	env.fog_aerial_perspective = 0.75
	env.fog_sun_scatter = 0.2
	env.fog_sky_affect = 0.25
	env.ssao_enabled = preset["ssao"] and light_r1   # HD-2D: off (soft halos and eaves ramps over the texels)
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.6
	env.ssao_detail = 0.4
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.3
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.16
	env.adjustment_contrast = 1.07
	if preset["volumetric"]:
		env.volumetric_fog_enabled = true
		env.volumetric_fog_density = 0.0012
		env.volumetric_fog_length = 180.0
		env.volumetric_fog_anisotropy = 0.6
		env.volumetric_fog_sky_affect = 0.0
	# testing: --env-test=ssao,vol (each 0 / 1) to measure what ambient occlusion and volumetric fog cost
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--env-test="):
			var v := a.trim_prefix("--env-test=").split(",")
			env.ssao_enabled = v[0] == "1"
			env.volumetric_fog_enabled = v.size() > 1 and v[1] == "1"
	world_env = WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	set_time(hours, cloud_cover)

## Sun path for a mid-latitude summer-ish day: rises in the east (+X), peaks south (+Z), sets west.
## "holo" = dark VR void around the revealed corridor; otherwise a normal sky.
func set_style(is_holo: bool) -> void:
	holo = is_holo
	set_time(_hours, _cover)

## The sun's direction at a time of day: up from 05:30 to 20:30 (as before), and below the horizon
## through the night (lowest at 01:00), so the evening and morning twilights come out of the sky shader.
static func sun_dir(hours: float) -> Vector3:
	var h := fposmod(hours, 24.0)
	var elev: float
	var az: float
	if h >= 5.5 and h <= 20.5:
		var day := (h - 5.5) / 15.0
		# Noon height through the year at ~53 deg N: ~60 deg at midsummer (season 1.22), ~14 deg at midwinter.
		# The day keeps its 05:30-20:30 span (the time of day is a setting, not the clock).
		var decl := 23.44 * sin(TAU * (season - 0.22) / 4.0)
		elev = deg_to_rad(lerpf(-2.0, 37.0 + decl, sin(day * PI)))
		var swing := PI * (0.5 + 0.22 * decl / 23.44)       # a winter sun swings less far round the sky
		az = lerpf(-swing, swing, day)                     # 0 = south
	else:
		var f := fposmod(h - 20.5, 24.0) / 9.0             # 20:30 -> 05:30
		elev = deg_to_rad(-2.0 - 22.0 * sin(f * PI))
		az = lerpf(PI * 0.55, PI * 1.45, f)
	return Vector3(sin(-az) * cos(elev) * -1.0, sin(elev), cos(az) * cos(elev)).normalized()

## The holo void's horizon glow and its faint clouds take a hint of the VR colour.
func set_holo_tint(c: Color) -> void:
	if sky_mat == null:
		return
	sky_mat.set_shader_parameter("holo_horizon", Color(0.012, 0.016, 0.024).lerp(c * 0.06, 0.45))
	sky_mat.set_shader_parameter("holo_cloud", Color(0.3, 0.35, 0.4).lerp(c, 0.5))

func set_time(hours: float, cloud_cover: float) -> void:
	_hours = hours
	_cover = cloud_cover
	var to_sun := sun_dir(hours)
	# Night (owner, 17 Nov 2026: "enable a night mode with light etc."): from the sun 1.7 deg up to
	# 6 deg down (civil twilight) the day fades out; the moon then takes over as the one light.
	night_k = 1.0 - smoothstep(-0.10, 0.03, to_sun.y)
	RenderingServer.global_shader_parameter_set("night", night_k)
	sky_mat.set_shader_parameter("sun_dir", to_sun)
	sky_mat.set_shader_parameter("moon_dir", MOON_DIR.normalized())
	sky_mat.set_shader_parameter("night", night_k)
	var light_dir := to_sun if to_sun.y > 0.0 else MOON_DIR.normalized()
	sun.look_at_from_position(Vector3.ZERO, -light_dir, Vector3.UP if absf(light_dir.y) < 0.99 else Vector3.FORWARD)
	var low := 1.0 - smoothstep(0.0, 0.45, to_sun.y)
	# Sunlight through the atmosphere (the same Rayleigh / Mie air as the sky shader, at a third of
	# its depth so a high sun stays near white): warm in the morning and evening, red at sunset.
	var tr := sun_transmittance(to_sun.y)
	var peak := maxf(tr.x, maxf(tr.y, tr.z))
	var sun_col := Color(tr.x / peak, tr.y / peak, tr.z / peak)
	sun.light_color = sun_col
	var lum := (tr.x * 0.3 + tr.y * 0.59 + tr.z * 0.11)
	sun.light_energy = SUN_NOON * sqrt(clampf(lum, 0.02, 1.0)) * smoothstep(-0.03, 0.04, to_sun.y) \
		* lerpf(1.0, 0.5, cloud_cover * cloud_cover) * key_k
	sky_mat.set_shader_parameter("sun_k", key_k)
	if to_sun.y <= 0.0:
		sun.light_color = MOON_COLOUR
		sun.light_energy = MOON_ENERGY * night_k * lerpf(1.0, 0.35, cloud_cover)
	sky_mat.set_shader_parameter("cloud_alpha", clampf(0.35 + cloud_cover * 0.8, 0.0, 1.0))
	sky_mat.set_shader_parameter("overcast", clampf((cloud_cover - 0.45) / 0.55, 0.0, 1.0))
	sky_mat.set_shader_parameter("holo", holo)
	var horizon := Color(0.68, 0.78, 0.90).lerp(Color(0.95, 0.70, 0.52), low * 0.8)
	horizon = horizon.lerp(Color(0.62, 0.66, 0.70), cloud_cover * 0.5)
	env.fog_light_color = horizon.lerp(Color(0.8, 0.82, 0.85), 0.25)
	env.fog_density = _base_fog
	env.fog_aerial_perspective = 0.75
	# Ambient light and reflections come from the sky's radiance in BOTH styles: in holo the sky
	# shader draws the void behind the corridor but still lights it with the daylight sky.
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.glow_intensity = 0.8       # HD-2D: light blooms
	env.glow_bloom = 0.10
	env.glow_hdr_threshold = 1.0
	env.tonemap_exposure = 1.3      # HD-2D: a bright picture, shade that is soft rather than black
	env.ambient_light_energy = 1.8
	if not light_r1:
		# the fill (see FILL_SKY): half sky light, half a flat slightly cool light from everywhere
		env.ambient_light_sky_contribution = fill_sky
		env.ambient_light_color = FILL_COLOUR
		env.ambient_light_energy = fill_energy
	if grade == "ref":
		env.tonemap_exposure = 1.3 * GRADE_REF_EXPOSURE
		env.adjustment_saturation = 1.02
		env.adjustment_contrast = 1.0
	if night_k > 0.0 and not holo:
		# Night: a faint blue moonlit ambient instead of the (black) sky's, the eye adapted (exposure
		# up), dark blue haze, and the lamps blooming.
		if light_r1:
			env.ambient_light_color = NIGHT_AMBIENT
			env.ambient_light_sky_contribution = lerpf(1.0, 0.0, night_k)
		else:
			# (from the day's fill to exactly the old night ambient: colour, energy 1.8, no sky)
			env.ambient_light_color = FILL_COLOUR.lerp(NIGHT_AMBIENT, night_k)
			env.ambient_light_energy = lerpf(fill_energy, 1.8, night_k)
			env.ambient_light_sky_contribution = lerpf(fill_sky, 0.0, night_k)
		env.fog_light_color = env.fog_light_color.lerp(Color(0.012, 0.016, 0.028), night_k)
		env.fog_density = _base_fog * lerpf(1.0, 0.7, night_k)
		env.tonemap_exposure = lerpf(1.0, 1.9, night_k)
		env.glow_intensity = lerpf(0.35, 0.7, night_k)
		env.glow_bloom = lerpf(0.04, 0.02, night_k)
		env.glow_hdr_threshold = lerpf(1.3, 0.9, night_k)
	if Settings.lp("g"):
		env.glow_enabled = false       # low power mode: no bloom pass
		env.tonemap_exposure *= float(_user_arg("lp-exp", str(LOW_EXPOSURE)))    # (the bloom added a little light everywhere)
	if Settings.lp("a"):
		# low power mode: a flat fill light instead of the sky's radiance, no sky reflections, a plain haze colour
		# (three cube-map reads less on every pixel of the scene)
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = LOW_FILL
		env.ambient_light_energy = LOW_FILL_ENERGY
		env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
		env.fog_aerial_perspective = float(_user_arg("lp-aerial", str(LOW_AERIAL)))    # how much of the sky's own colour the haze takes
		env.fog_sun_scatter = 0.0
		var lf := _user_arg("lp-fill", "").split_floats(",")      # testing: --lp-fill=r,g,b,energy  --lp-fogc=r,g,b
		if lf.size() == 4:
			env.ambient_light_color = Color(lf[0], lf[1], lf[2])
			env.ambient_light_energy = lf[3]
		env.fog_light_color = LOW_FOG
		var lc := _user_arg("lp-fogc", "").split_floats(",")
		if lc.size() == 3:
			env.fog_light_color = Color(lc[0], lc[1], lc[2])
		# ... and the foot of the sky takes the same colour (sky_physical.gdshader `low_haze`): far hills are fully in haze
		# at the end of the shorter view and stood against the sky as pale cut-outs. --lp-haze=strength,full,none (0 = off)
		var hz := _user_arg("lp-haze", "%f,%f,%f" % [LOW_HAZE.x, LOW_HAZE.y, LOW_HAZE.z]).split_floats(",")
		if hz.size() == 3:
			var hc := env.fog_light_color
			hc.a = hz[0]
			sky_mat.set_shader_parameter("low_haze", hc)
			sky_mat.set_shader_parameter("low_haze_y", Vector2(hz[1], hz[2]))
	night_changed.emit(night_k)
	if holo:
		# Deep space-like void (drawn by the sky shader); the corridor keeps its daylight.
		env.fog_light_color = Color(0.008, 0.012, 0.018).lerp(vr_colour * 0.04, 0.5)
		env.fog_density = _base_fog * 1.6
		env.fog_aerial_perspective = 0.0
		env.glow_intensity = 0.85
		env.glow_bloom = 0.12
		env.glow_hdr_threshold = 0.9
	# Low power mode's shorter view (Settings.lp("r")): the usual haze thickens with 1.5 / view, which at 450 m turned
	# everything beyond ~100 m milky. Instead the haze follows the normal lite view's out to about 200 m and then closes
	# completely over the nearer far edge (depth fog: (distance / view) ^ LOW_FOG_CURVE). --lp-fog=curve,end x,most (0 = off)
	# TRAP: assigning Environment.fog_mode resets fog_density to 1.0 (Godot 4.7.2, even to the mode it already has: the
	# whole picture went grey in the normal modes), so it is only assigned on a real change, and the density after it.
	var lp_fog := PackedFloat64Array()
	if Settings.lp("r") and not holo:
		lp_fog = _user_arg("lp-fog", "%f,1.0,1.0" % LOW_FOG_CURVE).split_floats(",")
	if lp_fog.size() == 3 and lp_fog[0] > 0.0:
		if env.fog_mode != Environment.FOG_MODE_DEPTH:
			env.fog_mode = Environment.FOG_MODE_DEPTH
		env.fog_depth_begin = 0.0
		env.fog_depth_end = 1.5 / maxf(_base_fog, 1e-6) * lp_fog[1]
		env.fog_depth_curve = lp_fog[0]
		env.fog_density = lp_fog[2]
	elif env.fog_mode != Environment.FOG_MODE_EXPONENTIAL:
		var fd := env.fog_density
		env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
		env.fog_density = fd
	# Testing only (15 Dec 2026, voxel pack pictures): --studio = light closer to the model studio's: a third of the
	# haze, no bloom, no extra saturation, a brighter even fill and lighter shadows. Nothing changes without it.
	if not holo and night_k < 0.5 and OS.get_cmdline_user_args().has("--studio"):
		env.fog_density = _base_fog * 0.35
		env.glow_enabled = false
		env.adjustment_saturation = 1.0
		env.ambient_light_energy = maxf(env.ambient_light_energy, 0.65)
		sun.shadow_opacity = 0.7

const SUN_NOON := 1.35   # sun light energy with the sun high in a clear sky
const GRADE_REF_EXPOSURE := 1.2   # --grade=ref: exposure x this (frame mean Y ~85 at km 8.62, 18:24)
## Optical depth of the air towards the sun, relative to the zenith: the sky shader's Rayleigh + Mie
## coefficients (rayleigh 2.0 x (0.26, 0.41, 0.58) e-4 x 8400 m, Mie 10 x 0.005 x 4.34e-4 x 1250 m)
## at a third of their depth, so a high sun is near white, ~45 deg slightly warm, ~10 deg orange.
const SUN_TAU := Vector3(0.152, 0.236, 0.332)

## Fraction of sunlight (r, g, b) left after crossing the air, for the sun at sin(elevation) = y,
## relative to an overhead sun.
static func sun_transmittance(y: float) -> Vector3:
	var zen := rad_to_deg(acos(clampf(y, -1.0, 1.0)))
	var mass := 1.0 / (cos(deg_to_rad(minf(zen, 90.0))) + 0.15 * pow(maxf(93.885 - zen, 0.01), -1.253))
	var extra := maxf(mass - 1.0, 0.0)
	return Vector3(exp(-SUN_TAU.x * extra), exp(-SUN_TAU.y * extra), exp(-SUN_TAU.z * extra))

## Art-style test looks (main.gd --look=; 15 Nov 2026, for the owner to choose a style from
## pictures). Called after set_time / set_style. Returns the screen filter settings for that look.
##   ps2        late-PS2 realism: warm afternoon, thicker haze, softer shadows, chunky colour
##   painterly  bright, flat, soft light, saturated, painted-patch filter
##   atmos      golden hour: low warm sun, strong haze and sun glow, bloom, distant blur
func apply_look(look: String) -> Dictionary:
	var cam_attr := CameraAttributesPractical.new()
	world_env.camera_attributes = cam_attr
	match look:
		"ps2":
			set_time(16.2, 0.35)
			env.fog_density = _base_fog * 2.4
			env.fog_aerial_perspective = 0.9
			env.fog_sun_scatter = 0.35
			env.fog_light_color = env.fog_light_color.lerp(Color(0.86, 0.80, 0.70), 0.35)
			sun.shadow_blur = 2.5
			env.ambient_light_energy = 1.15
			env.glow_intensity = 0.45
			env.glow_bloom = 0.06
			return {"strength": 1.0, "tint": Vector3(1.04, 1.0, 0.92), "saturation": 0.9, "contrast": 1.08,
				"lift": 0.03, "posterize": 40.0, "paint_radius": 0.0, "scale": 0.62}
		"painterly":
			set_time(13.0, 0.25)
			env.fog_density = _base_fog * 1.6
			env.fog_aerial_perspective = 0.95
			sun.light_energy *= 0.85
			sun.shadow_blur = 4.0
			env.ambient_light_energy = 1.45
			env.ssao_intensity = 1.0
			env.glow_intensity = 0.5
			env.glow_bloom = 0.08
			return {"strength": 0.0, "tint": Vector3(1.02, 1.01, 0.97), "saturation": 1.28, "contrast": 0.94,
				"lift": 0.05, "posterize": 0.0, "paint_radius": 4.0, "scale": 1.0}
		"atmos":
			set_time(19.1, 0.3)
			env.fog_density = _base_fog * 3.2
			env.fog_aerial_perspective = 1.0
			env.fog_sun_scatter = 0.75
			sun.light_energy = maxf(sun.light_energy, 0.9)
			env.glow_intensity = 0.9
			env.glow_bloom = 0.18
			env.glow_hdr_threshold = 0.95
			cam_attr.dof_blur_far_enabled = true
			cam_attr.dof_blur_far_distance = 140.0
			cam_attr.dof_blur_far_transition = 260.0
			cam_attr.dof_blur_amount = 0.06
			return {"strength": 0.0, "tint": Vector3(1.05, 0.99, 0.9), "saturation": 1.05, "contrast": 1.06,
				"lift": 0.0, "posterize": 0.0, "paint_radius": 0.0, "scale": 1.0}
	return {}

## Equirectangular cloud texture: noise projected onto a flat cloud layer so clouds
## shrink and thin towards the horizon like the real thing.
func _cloud_panorama(cover: float) -> ImageTexture:
	var w := 1024
	var h := 512
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1, 0))
	var fn := FastNoiseLite.new()
	fn.seed = 1234
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.fractal_type = FastNoiseLite.FRACTAL_FBM
	fn.fractal_octaves = 5
	fn.frequency = 0.9
	var detail := FastNoiseLite.new()
	detail.seed = 99
	detail.frequency = 4.0
	detail.fractal_octaves = 3
	var thresh := lerpf(0.35, -0.25, cover)
	for y in range(0, h / 2):
		var lat := (0.5 - (y + 0.5) / h) * PI       # +PI/2 at top
		var sy := sin(lat)
		if sy < 0.02:
			continue
		var cy := cos(lat)
		for x in w:
			var lon := ((x + 0.5) / w) * TAU
			var dx := cos(lon) * cy
			var dz := sin(lon) * cy
			var px := dx / sy
			var pz := dz / sy
			var n := fn.get_noise_2d(px, pz) + detail.get_noise_2d(px, pz) * 0.25
			var a := clampf((n - thresh) * 2.4, 0.0, 1.0)
			a *= smoothstep(0.02, 0.18, sy)
			if a > 0.0:
				var shade := 0.82 + 0.18 * clampf(n * 1.5, 0.0, 1.0)
				img.set_pixel(x, y, Color(shade, shade, shade * 1.02, a))
	return ImageTexture.create_from_image(img)

## Real-time global illumination (owner, 19 Nov 2026: "add the lighting suggestion"; Settings.gi):
## Godot's SDFGI - light bouncing off the ground, hedges, walls and houses into the shadows and onto the
## rider, and sky light blocked under trees and between buildings. Its cascades follow the camera;
## Beyond its cascades the sky's ambient light does as before.
## testing: --gi-test=cascades:cell (e.g. 3:0.8)
func _gi_test(k: int, dflt: float) -> float:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--gi-test="):
			var v := a.trim_prefix("--gi-test=").split(":")
			if v.size() > k:
				return float(v[k])
	return dflt

func set_gi(on: bool) -> void:
	if env == null:
		return
	env.sdfgi_enabled = on
	if not on:
		return
	env.sdfgi_use_occlusion = true
	env.sdfgi_read_sky_light = true
	# 2 coarse cascades (1.6 m cells): 4 x 0.4 m gave 14-19 frames over 33 ms in 40 s (the cascades
	# re-voxelise as the rider moves), 2 x 1.6 m gave 2, for broad bounce light only.
	env.sdfgi_cascades = int(_gi_test(0, 2))
	env.sdfgi_min_cell_size = _gi_test(1, 1.6)
	env.sdfgi_y_scale = Environment.SDFGI_Y_SCALE_75_PERCENT
	env.sdfgi_bounce_feedback = 0.3
	env.sdfgi_energy = 0.8          # 1.0 tinted far walls cyan under the strong blue sky
	# Spread the work out: the cascades move with the rider, and the defaults updated so much at once
	# that a 40 s ride had 14 frames over 33 ms.
	RenderingServer.environment_set_sdfgi_ray_count(RenderingServer.ENV_SDFGI_RAY_COUNT_16)
	RenderingServer.environment_set_sdfgi_frames_to_converge(RenderingServer.ENV_SDFGI_CONVERGE_IN_30_FRAMES)
	RenderingServer.environment_set_sdfgi_frames_to_update_light(RenderingServer.ENV_SDFGI_UPDATE_LIGHT_IN_16_FRAMES)
	env.sdfgi_normal_bias = 1.1
	env.sdfgi_probe_bias = 1.1

## Screen-space reflections, for winter's puddles (main._apply_season: on when the road is wet and the
## quality preset already runs SSAO, i.e. High and up). Off otherwise: they cost frame time.
func set_wet_reflections(on: bool) -> void:
	if env == null:
		return
	env.ssr_enabled = on
	env.ssr_max_steps = 48
	env.ssr_fade_in = 0.12
	env.ssr_fade_out = 2.5
	env.ssr_depth_tolerance = 0.3

## Shadows across the road (owner, 30 Nov 2026: "can see the blocks rendering as large shadow in front of me" ... "its a
## shadow across the road"). The tree shadows ahead were drawn from the far shadow splits with the hard filter: big
## stair-stepped texels (Ultra: 40-120 m in a split ~9 cm a texel, 120-320 m ~25 cm) that re-cut themselves into
## finer steps at each split as the rider came nearer. Now (--shadow-old: as before):
## - the road ahead to ~80 m sits in the first two splits (Ultra 30 / 80 / 240 m; two-split presets: the first split
##   reaches 80 m instead of 17 m),
## - the hard filter stays (crisp pixel edges); with the finer texels its steps are small,
## - the shadow atlas 8192 (16-bit) instead of 4096: every split's texels half the size,
## - the shadows fade out over the last 30% of the shadow distance instead of ending in a line,
## - splits blended (they were already).
func _road_shadows() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shadow-test="):
			return
	var dist: float = sun.directional_shadow_max_distance
	if sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS:
		sun.directional_shadow_split_1 = clampf(30.0 / dist, 0.02, 0.2)
		sun.directional_shadow_split_2 = clampf(80.0 / dist, sun.directional_shadow_split_1 + 0.02, 0.4)
		sun.directional_shadow_split_3 = clampf(240.0 / dist, sun.directional_shadow_split_2 + 0.05, 0.7)
	else:
		sun.directional_shadow_split_1 = clampf(80.0 / dist, 0.05, 0.5)
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_fade_start = 0.7
	# (a soft filter with blur 0.35 was tried: +1.4 ms GPU at 1600x900 and a stippled edge on every shadow, worse for
	# the pixel look; --shadow-soft brings it back)
	if OS.get_cmdline_user_args().has("--shadow-soft"):
		sun.shadow_blur = float(_user_arg("shadow-blur", "0.35"))
		RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	RenderingServer.directional_shadow_atlas_set_size(int(_user_arg("shadow-atlas", "8192")), true)
