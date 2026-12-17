extends Node3D
## VR edge effects for the holo world style, where the generated world meets the void ahead:
## a scanning light curtain across the corridor at its leading edge, and sparks rising off the
## ground line there (they stay where they were emitted, drifting up out of the freshly
## materialised world as it passes). The surfaces themselves assemble voxel by voxel in their
## shaders (reveal.gdshaderinc reveal_materialise / reveal_build).
## Use via preload("res://scripts/reveal_fx.gd"); main.gd calls update() every frame.

const CURTAIN_SHADER := preload("res://shaders/scan_curtain.gdshader")
const CURTAIN_H := 12.0
const ARCH_SPRING := 0.45   # springing height of the arch as a fraction of CURTAIN_H (legs below)

const SIDE_AT := [-10.0, 10.0, 30.0, 50.0]   # side emitters, metres from the rider along the road
const SIDE_LEN := 20.0

var _curtain: MeshInstance3D
var _sparks: GPUParticles3D
var _spark_mat: ParticleProcessMaterial
var _side: Array = []      # [{node: GPUParticles3D, side: +-1, at: metres}]
var _grad: Gradient        # the sparks' and motes' colour, bright core to faded edge

func _ready() -> void:
	_curtain = MeshInstance3D.new()
	_curtain.mesh = _arch_mesh()
	var cm := ShaderMaterial.new()
	cm.shader = CURTAIN_SHADER
	_curtain.material_override = cm
	_curtain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_curtain)

	_spark_mat = ParticleProcessMaterial.new()
	_spark_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_spark_mat.emission_box_extents = Vector3(10.0, 0.15, 1.2)
	_spark_mat.direction = Vector3(0, 1, 0)
	_spark_mat.spread = 14.0
	_spark_mat.initial_velocity_min = 0.6
	_spark_mat.initial_velocity_max = 2.4
	_spark_mat.gravity = Vector3(0, 0.5, 0)
	_spark_mat.damping_min = 0.3
	_spark_mat.damping_max = 0.8
	_spark_mat.scale_min = 0.5
	_spark_mat.scale_max = 1.3
	var grad := Gradient.new()
	grad.set_color(0, Color(0.7, 1.0, 1.0, 1.0))
	grad.set_color(1, Color(0.2, 0.7, 1.0, 0.0))
	_grad = grad
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	_spark_mat.color_ramp = ramp
	_sparks = GPUParticles3D.new()
	_sparks.process_material = _spark_mat
	_sparks.amount = 260
	_sparks.lifetime = 1.8
	_sparks.local_coords = false
	_sparks.visibility_aabb = AABB(Vector3(-40, -10, -40), Vector3(80, 40, 80))
	var dot := QuadMesh.new()
	dot.size = Vector2(0.07, 0.07)
	var dm := StandardMaterial3D.new()
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	dm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	dm.vertex_color_use_as_albedo = true
	dm.albedo_color = Color(1.6, 1.6, 1.6)
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dot.material = dm
	_sparks.draw_pass_1 = dot
	_sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sparks.emitting = false
	add_child(_sparks)
	# Floaty bits along both sides of the corridor: slow motes wobbling up off the edge.
	var fm := ParticleProcessMaterial.new()
	fm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	fm.emission_box_extents = Vector3(0.6, 0.3, SIDE_LEN * 0.5)
	fm.direction = Vector3(0, 1, 0)
	fm.spread = 25.0
	fm.initial_velocity_min = 0.15
	fm.initial_velocity_max = 0.7
	fm.gravity = Vector3(0, 0.22, 0)
	fm.damping_min = 0.1
	fm.damping_max = 0.3
	fm.scale_min = 0.4
	fm.scale_max = 1.6
	fm.turbulence_enabled = true
	fm.turbulence_noise_strength = 0.6
	fm.turbulence_noise_scale = 3.0
	fm.color_ramp = ramp
	for sd in [-1.0, 1.0]:
		for at in SIDE_AT:
			var p := GPUParticles3D.new()
			p.process_material = fm
			p.amount = 55
			p.lifetime = 2.6
			p.local_coords = false
			p.visibility_aabb = AABB(Vector3(-20, -10, -20), Vector3(40, 30, 40))
			p.draw_pass_1 = dot
			p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			p.emitting = false
			add_child(p)
			_side.append({"node": p, "side": sd, "at": at})
	visible = false

## Unit arch opening (x -0.5..0.5, y 0..1, in the XY plane): vertical legs up to ARCH_SPRING, then
## an elliptical top. Filled, so the curtain is an arch-shaped portal; UV.x runs across, UV.y is the
## height. scan_curtain.gdshader works out the arch outline from the same formula for the rim glow.
static func _arch_mesh() -> ArrayMesh:
	const NX := 64
	const NY := 16
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var normals := PackedVector3Array()
	var idx := PackedInt32Array()
	for ix in NX + 1:
		var u := float(ix) / NX
		var x := u - 0.5
		var top := ARCH_SPRING + (1.0 - ARCH_SPRING) * sqrt(maxf(0.0, 1.0 - 4.0 * x * x))
		for iy in NY + 1:
			var y := top * float(iy) / NY
			verts.append(Vector3(x, y, 0))
			uvs.append(Vector2(u, 1.0 - y))   # UV.y = 1 at the ground, like the old quad
			normals.append(Vector3(0, 0, 1))
	for ix in NX:
		for iy in NY:
			var a := ix * (NY + 1) + iy
			var b := a + NY + 1
			idx.append_array([a, a + 1, b, b, a + 1, b + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m

## s: rider's route distance; side/ahead: the reveal corridor's settings; active: riding/paused.
## The VR colour (main.gd: the HUD accent colour): the arch's glow and the sparks.
func set_colour(c: Color) -> void:
	(_curtain.material_override as ShaderMaterial).set_shader_parameter("tint", c.lerp(Color.WHITE, 0.12))
	_grad.set_color(0, c.lerp(Color.WHITE, 0.6))
	_grad.set_color(1, Color(c.r, c.g, c.b, 0.0))

func update(world: WorldData, s: float, holo: bool, side: float, ahead: float, active: bool) -> void:
	var on := holo and active and world != null
	visible = on
	_sparks.emitting = on
	for e in _side:
		(e["node"] as GPUParticles3D).emitting = on
	if not on:
		return
	# Side motes: each emitter sits on the corridor edge at its distance along the road.
	for e in _side:
		var ss: float = s + float(e["at"])
		if world.closed:
			ss = fposmod(ss, world.length)
		ss = clampf(ss, 0.0, world.length)
		var sp := world.pose_at(ss)
		var sf3: Vector3 = sp["flat_forward"]
		var sr := sf3.cross(Vector3.UP)
		var edge: Vector3 = sp["pos"] + sr * float(e["side"]) * (float(sp["half_width"]) + side) + Vector3(0, 0.4, 0)
		(e["node"] as GPUParticles3D).global_transform = Transform3D(Basis(sr, Vector3.UP, -sf3), edge)
	var sf := s + ahead
	if world.closed:
		sf = fposmod(sf, world.length)
	elif sf > world.length:
		visible = false
		_sparks.emitting = false
		return
	var pose := world.pose_at(sf)
	var flat: Vector3 = pose["flat_forward"]
	var right := flat.cross(Vector3.UP)
	var hw: float = pose["half_width"]
	var width := 2.0 * (hw + side) + 4.0
	var base: Vector3 = pose["pos"] - Vector3(0, 0.6, 0)
	_curtain.global_transform = Transform3D(Basis(right * width, Vector3.UP * CURTAIN_H, flat), base)
	(_curtain.material_override as ShaderMaterial).set_shader_parameter("size", Vector2(width, CURTAIN_H))
	(_curtain.material_override as ShaderMaterial).set_shader_parameter("spring", ARCH_SPRING)
	_sparks.global_transform = Transform3D(Basis(right, Vector3.UP, right.cross(Vector3.UP)), base + Vector3(0, 0.5, 0))
	_spark_mat.emission_box_extents = Vector3(width * 0.45, 0.15, 1.2)
