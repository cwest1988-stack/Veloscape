extends Node3D
## Garage v14. Each GLB contains a complete rider, bike and animated skeleton.
const BIKES := {"supersix_54":"Cannondale", "rb_road":"Classic_Steel", "canyon_endurace":"Canyon",
	"canyon_ultimate":"Canyon_Ultimate", "canyon_aeroad":"Canyon_Aeroad",
	"ribble_ultra_slr":"Ribble_Ultra_SLR", "ribble_ultra_road":"Ribble_Ultra_Road",
	"specialized_tarmac_sl9":"Specialized_Tarmac_SL9", "specialized_aethos_2":"Specialized_Aethos_2", "specialized_roubaix":"Specialized_Roubaix",
	"kinesis_aithein":"Kinesis", "wilier":"Wilier", "gif_road":"Classic_Steel"}
const PAINT := ["Endurace","Ultimate","Aeroad","RibbleUltra","RibbleRoad","TarmacSL9","Aethos2","Roubaix","Bianco","Ballistec","Original","Aithein"]
const R := 0.341
const SPAN := 0.9858
const SITTING := "Ride_Seated"
const STANDING := "Ride_OutOfSaddle"
const START := "Start_FootDown_to_Ride"
const STOP := "Coast_to_Stop"
const REST := "Stopped_FootDown"
const IDLE := "Garage_Idle"
const FREE := "Coast"
const RISE := "Seated_to_OutOfSaddle"
const SIT := "OutOfSaddle_to_Seated"
const EASE := "Ride_to_Coast"
const NEXT := {START:SITTING, RISE:STANDING, SIT:SITTING, EASE:FREE, STOP:REST}
const SEASON_KIT_SHADER := preload("res://shaders/rider_kit_season.gdshader")
var player: AnimationPlayer
var rig: Skeleton3D
var wheels: Array[int] = []
var head: int
var frame_bone: int = -1
var clip := ""
var phase := 0.0
var display := false
var roll := 0.0

func build(host, preview: bool) -> bool:
	var sex := "Female" if Settings.rider_model == "pixel_f" else "Male"
	var model := "%s_%s.glb" % [BIKES[Settings.bike_model], sex]
	var path := Settings.data_root().path_join("assets/models/garage_v14").path_join(model)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if not FileAccess.file_exists(path) or doc.append_from_file(path, state) != OK:
		push_warning("Missing Garage model " + path)
		return false
	var scene := doc.generate_scene(state) as Node3D
	if scene == null:
		return false
	add_child(scene)
	var rigs := scene.find_children("*", "Skeleton3D", true, false)
	var players := scene.find_children("*", "AnimationPlayer", true, false)
	if rigs.is_empty() or players.is_empty():
		return false
	rig = rigs[0]
	player = players[0]
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	wheels = [rig.find_bone("RearWheel"),rig.find_bone("FrontWheel")]
	head = rig.find_bone("Head")
	frame_bone = rig.find_bone("Frame")
	if -1 in wheels or head < 0:
		return false
	for key in [IDLE, REST, START, SITTING, STANDING, RISE, SIT, FREE, EASE, STOP]:
		if not player.has_animation(key):
			return false
	# The source origin is the rear contact point. Our road runs toward -Z.
	rotation.y = PI * 0.5
	position.z = 0.41
	display = preview
	for mi in scene.find_children("*", "MeshInstance3D", true, false):
		_dress(mi, host)
	print("Garage v14: ", model, "  ", player.get_animation_list().size(), " clips")
	return true

func wheel_contacts() -> Array:
	return [{"parent":self, "hub":Vector3(0,R,0), "radius":R},
		{"parent":self, "hub":Vector3(SPAN,R,0), "radius":R}]

func crown() -> Vector3:
	return rig.global_transform * rig.get_bone_global_pose(head).origin + Vector3.UP * 0.22

## World transform of the bike frame including animated lateral pedalling rock + corner lean.
func frame_world_transform(host_bike: Node3D) -> Transform3D:
	if rig == null or frame_bone < 0:
		return host_bike.global_transform if host_bike != null else global_transform
	# Frame is a root bone (parent == -1): get_bone_pose() is live immediately after player.seek(),
	# whereas get_bone_global_pose() lags until Skeleton3D's deferred update.
	var pose: Transform3D = rig.get_bone_pose(frame_bone)
	if rig.get_bone_parent(frame_bone) >= 0:
		rig.force_update_bone_child_transform(frame_bone)
		pose = rig.get_bone_global_pose(frame_bone)
	var rest: Transform3D = rig.get_bone_global_rest(frame_bone)
	var delta_world: Transform3D = rig.global_transform * pose * rest.inverse() * rig.global_transform.inverse()
	return delta_world * (host_bike.global_transform if host_bike != null else global_transform)

func _dress(mi: MeshInstance3D, host) -> void:
	var mesh := mi.mesh
	if mesh == null:
		return
	# Tag Rider mesh Body vertices with arm/leg bone masks so Autumn & Winter show long sleeves & tights.
	var is_rider := mi.name == "Rider"
	if is_rider and rig != null:
		_tag_seasonal_limbs(mi)
		mesh = mi.mesh
	# Capture exact BibShorts and Jersey base colours so long sleeves & tights match seamlessly.
	var bib_col: Color = host.KIT_COLOURS.get("black", Color(0.05, 0.05, 0.06))
	var jer_col: Color = host.JERSEYS.get(Settings.jersey_color, Color(0.10, 0.30, 0.75))
	for i in mesh.get_surface_count():
		var m0 := mesh.surface_get_material(i) as StandardMaterial3D
		if m0 == null:
			continue
		if m0.resource_name == "BibShorts":
			bib_col = m0.albedo_color if Settings.shorts_color == "black" else host.KIT_COLOURS.get(Settings.shorts_color, m0.albedo_color)
		elif m0.resource_name == "Jersey":
			jer_col = host.JERSEYS.get(Settings.jersey_color, m0.albedo_color)
	var pat_cols: Array = host.jersey_pattern_colours() if Settings.jersey_pattern != "plain" else [jer_col, Color.WHITE, bib_col]
	var pat_kind: int = Settings.JERSEY_PATTERNS.find(Settings.jersey_pattern) if Settings.jersey_pattern != "plain" else 0
	if pat_kind < 0:
		pat_kind = 0
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i) as StandardMaterial3D
		if m == null:
			continue
		var tag := m.resource_name
		var colour := m.albedo_color
		match tag:
			"Jersey":
				if Settings.jersey_pattern != "plain":
					mi.set_surface_override_material(i, _pattern(host.jersey_pattern_colours()))
					continue
				colour = host.JERSEYS.get(Settings.jersey_color, colour)
			"Body", "Body2", "Body_2":
				colour = host.SKINS.get(Settings.skin_tone, colour)
				if is_rider:
					mi.set_surface_override_material(i, _seasonal_kit_mat(false, colour, pat_cols, pat_kind, bib_col, m.roughness))
					continue
			"Helmet", "LipEdge":
				colour = host.JERSEYS.get(Settings.helmet_color, colour)
			"BibShorts":
				if Settings.shorts_color != "black":
					colour = host.KIT_COLOURS.get(Settings.shorts_color, colour)
			"Socks", "Cuff":
				colour = host.KIT_COLOURS.get(Settings.sock_color, colour)
				if is_rider:
					mi.set_surface_override_material(i, _seasonal_kit_mat(true, colour, pat_cols, pat_kind, bib_col, m.roughness))
					continue
			"Shoes", "Boot", "Lace":
				colour = host.KIT_COLOURS.get(Settings.shoe_color, colour)
			"Sidewall":
				colour = Color("c18c56") if Settings.tyre_wall == "tan" else Color("222636")
			"Lens", "Cobalt", "Azure", "Mirror", "Flash":
				if Settings.glasses == "none":
					mi.visible = false
				colour = host.LENSES.get(Settings.glasses, colour)
			"Glasses", "Temple", "Tips":
				colour = host.KIT_COLOURS.get(Settings.glasses_frame, colour)
			_:
				if tag in PAINT:
					colour = host.KIT_COLOURS.get(Settings.frame_color, colour)
		if colour != m.albedo_color:
			var tinted := m.duplicate() as StandardMaterial3D
			tinted.albedo_color = colour
			mi.set_surface_override_material(i, tinted)
	if mesh.get_surface_count() > 0 and mesh.surface_get_material(0).resource_name == "Tyre":
		_resize_rims(mi)

## Bake vertex colour tags onto Rider "Body" surfaces from skeleton arm/leg bone weights
## (R = arm skin, G = leg skin, B = normalized forearm progress from elbow to wrist).
func _tag_seasonal_limbs(mi: MeshInstance3D) -> void:
	var arm_bones := {}
	for bn in ["ElbowR", "SleeveR", "ArmR", "ElbowL", "SleeveL", "ArmL"]:
		var id := rig.find_bone(bn)
		if id >= 0:
			arm_bones[id] = true
	var leg_bones := {}
	for bn in ["KneeR", "ThighR", "CalfR", "KneeL", "ThighL", "CalfL"]:
		var id := rig.find_bone(bn)
		if id >= 0:
			leg_bones[id] = true
	if arm_bones.is_empty() and leg_bones.is_empty():
		return
	var glove_l := rig.find_bone("GloveL")
	var glove_r := rig.find_bone("GloveR")
	var elbow_l := rig.find_bone("ElbowL")
	var elbow_r := rig.find_bone("ElbowR")
	var arm_l := rig.find_bone("ArmL")
	var sleeve_l := rig.find_bone("SleeveL")
	var gl_p := rig.get_bone_global_rest(glove_l).origin if glove_l >= 0 else Vector3.ZERO
	var gr_p := rig.get_bone_global_rest(glove_r).origin if glove_r >= 0 else Vector3.ZERO
	var el_p := rig.get_bone_global_rest(elbow_l).origin if elbow_l >= 0 else Vector3.ZERO
	var er_p := rig.get_bone_global_rest(elbow_r).origin if elbow_r >= 0 else Vector3.ZERO
	var src := mi.mesh
	var result := ArrayMesh.new()
	for s in src.get_surface_count():
		var a := src.surface_get_arrays(s)
		var mat := src.surface_get_material(s)
		var tag := mat.resource_name if mat != null else ""
		if tag in ["Body", "Body2", "Body_2"] and a[Mesh.ARRAY_BONES] != null and a[Mesh.ARRAY_WEIGHTS] != null:
			var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = a[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
			var cols := PackedColorArray()
			cols.resize(v.size())
			var stride := int(bones.size() / max(v.size(), 1))
			for vi in v.size():
				var aw := 0.0
				var lw := 0.0
				var is_left := false
				for k in stride:
					var bid := bones[vi * stride + k]
					var bw := weights[vi * stride + k]
					if bw <= 0.001:
						continue
					if arm_bones.has(bid):
						aw += bw
						if bid == elbow_l or bid == arm_l or bid == sleeve_l:
							is_left = true
					elif leg_bones.has(bid):
						lw += bw
				var arm_t := 0.0
				if aw > 0.45:
					var ep := el_p if is_left else er_p
					var gp := gl_p if is_left else gr_p
					var seg := gp - ep
					var slen := maxf(seg.length(), 0.05)
					arm_t = clampf(0.35 + (v[vi] - ep).dot(seg / slen) / slen * 0.65, 0.0, 1.0)
				cols[vi] = Color(1.0 if aw > 0.45 else 0.0, 1.0 if lw > 0.45 else 0.0, arm_t, 1.0)
			a[Mesh.ARRAY_COLOR] = cols
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
		result.surface_set_material(s, mat)
	mi.mesh = result

func _seasonal_kit_mat(is_sock: bool, base_c: Color, pat_cols: Array, pat_kind: int, bib_c: Color, rough: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = SEASON_KIT_SHADER
	mat.set_shader_parameter("is_sock_part", is_sock)
	mat.set_shader_parameter("base_col", base_c)
	mat.set_shader_parameter("jersey_base", pat_cols[0])
	mat.set_shader_parameter("jersey_stripe", pat_cols[1])
	mat.set_shader_parameter("jersey_accent", pat_cols[2])
	mat.set_shader_parameter("pattern_kind", pat_kind)
	mat.set_shader_parameter("tights_col", bib_c)
	mat.set_shader_parameter("base_roughness", rough)
	return mat

# Remap the inner lip, decals and spoke ends around each axle. Leave the tyre
# and the outer edge of the rim fixed so the contact points stay on the road.
func _resize_rims(mi: MeshInstance3D) -> void:
	var result := ArrayMesh.new()
	var src := mi.mesh
	var depth := Settings.wheel_depth_mm() / 1000.0
	var overrides := []
	for s in src.get_surface_count():
		overrides.append(mi.get_surface_override_material(s))
		var a := src.surface_get_arrays(s)
		var tag := src.surface_get_material(s).resource_name
		if tag in ["Rim","Spoke","Edge","Alloy","Slate","Zipp"]:
			var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = a[Mesh.ARRAY_BONES]
			for i in v.size():
				var id := bones[4*i]
				if id != 1 and id != 2:
					continue
				var hub := Vector3(SPAN if id == 1 else 0.0, R, v[i].z)
				var ray := v[i] - hub
				var r := ray.length()
				if r > 0.25:
					var delta := clampf((0.3165-r)/0.035, 0.0, 1.0)
					v[i] += ray.normalized() * delta * (0.035-depth)
			a[Mesh.ARRAY_VERTEX] = v
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
		result.surface_set_material(s, src.surface_get_material(s))
	mi.mesh = result
	for s in overrides.size():
		mi.set_surface_override_material(s, overrides[s])

func _pattern(colours: Array) -> Material:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_disabled;
uniform vec3 base : source_color;
uniform vec3 stripe : source_color;
uniform vec3 accent : source_color;
uniform int kind;
void fragment() {
	float h = UV.y;
	vec3 c = base;
	if (kind == 1 && fract(h*5.) < .33) c = stripe;
	if (kind == 2 && abs(h-.62) < .105) c = stripe;
	if (kind == 3 && abs(h-.5-(UV.x-.5)*.88) < .10) c = stripe;
	if (kind == 4) {
		if (h < .24 || h > .85) c = accent;
		if (abs(h-.60)<.135 || abs(h-.24)<.025) c = stripe;
	}
	ALBEDO = c;
	ROUGHNESS = .8;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("base", colours[0])
	mat.set_shader_parameter("stripe", colours[1])
	mat.set_shader_parameter("accent", colours[2])
	mat.set_shader_parameter("kind", Settings.JERSEY_PATTERNS.find(Settings.jersey_pattern))
	return mat

func _change(next: String, at := 0.0) -> void:
	clip = next
	phase = at
	player.play(clip)

func step(cad: float, speed: float, coast: bool, stand: float, dt: float, fixed := -1.0) -> void:
	var stopped := speed < 0.35 and (coast or cad < 5.0)
	var free := coast or cad < 3.0
	if display:
		if clip != IDLE:
			_change(IDLE)
	elif fixed >= 0.0:
		_change(STANDING if stand >= 0.5 else SITTING, fixed)
	elif clip == "" or clip == IDLE:
		_change(REST if stopped else (FREE if free else SITTING))
	elif stopped and clip != REST and clip != STOP:
		_change(STOP)
	elif not stopped and clip == STOP:
		_change(START if phase > 0.6 else (FREE if free else SITTING))
	elif not stopped and clip == REST:
		_change(START)
	elif clip == FREE and not free:
		_change(SITTING)
	var length := player.get_animation(clip).length
	var rate := 1.0/length
	if clip in [SITTING,STANDING,RISE,SIT]:
		rate = maxf(cad/60.0, 1.3 if free else 0.35)
	elif clip == STOP:
		rate = 1.5
	elif clip == START:
		rate = 1.2
	phase += dt * rate
	if phase >= 1.0:
		phase = fposmod(phase,1.0)
		# These clips meet with the cranks level. Switch at the end of a
		# revolution so a change of posture never resets the pedal stroke.
		if NEXT.has(clip):
			_change(NEXT[clip], phase)
		elif clip == SITTING and (free or stand > 0.55):
			_change(EASE if free else RISE, phase)
		elif clip == STANDING and (free or stand < 0.45):
			_change(SIT, phase)
	player.seek(phase * player.get_animation(clip).length, true)
	# Preserve the baked lateral sway, replacing only the wheel spin.
	if not display:
		roll = fposmod(roll + speed * dt / R, TAU)
		for bone in wheels:
			var q := rig.get_bone_pose_rotation(bone)
			var twist := Quaternion(0,0,q.z,q.w).normalized()
			rig.set_bone_pose_rotation(bone, q * twist.inverse() * Quaternion(Vector3.BACK, -roll))

