extends RefCounted
## Web first visit (owner, 3 Dec 2026: "smoother frame rate ... happy for a longer first wait as long as the loading
## screen is accurate"). A browser compiles each shader the first time something drawn with it reaches the screen,
## and that frame waits for it: the first view of the world stood still for ~33 s, the first chase view for ~33 s
## more, so the loading bar sat at one place for half a minute at a time. Instead, while the main camera draws only
## LAYER (main.gd `_compile_pass`), every kind of thing in the world (mesh format x materials x MultiMesh or not,
## Label3D / Sprite3D / particles) is copied once in front of the camera on that layer, a few per frame, and the
## bar counts them: the compiling is spread over many short frames and the real view then finds it done.
## A kind compiled once is never copied again (`done`), so each tour stop only does what is new there.

const LAYER := 1 << 19

var done := {}
var _holder: Node3D
var _live: Array = []

## Things under `root` of a kind not compiled yet, one per kind (marked as done here). `mask` = the camera's own
## cull mask: what it never draws (the rider's 3D body, drawn into the sprite's viewport) is left out.
func collect(root: Node, mask: int) -> Array:
	var out: Array = []
	_walk(root, out, mask)
	return out

func _walk(n: Node, out: Array, mask: int) -> void:
	if n == _holder:
		return
	if n is SubViewport and (n as SubViewport).own_world_3d:
		return                       # a world of its own (garage preview): not this camera's
	if n is CanvasItem:
		return                       # UI: drawn by the canvas, not the 3D camera
	if n is GeometryInstance3D and ((n as GeometryInstance3D).layers & mask) != 0:
		var k := key_of(n)
		if k != "" and not done.has(k):
			done[k] = true
			out.append(n)
	for c in n.get_children():
		_walk(c, out, mask)

static func _mat_key(m: Material) -> String:
	if m == null:
		return "-"
	if m is ShaderMaterial:
		var sh: Shader = (m as ShaderMaterial).shader
		return "S" + str(sh.get_instance_id() if sh != null else 0)
	return "M" + str(m.get_instance_id())

static func _fmt(mesh: Mesh, i: int) -> String:
	return str(mesh.surface_get_format(i)) if mesh is ArrayMesh else mesh.get_class()

static func key_of(gi: GeometryInstance3D) -> String:
	var ov := _mat_key(gi.material_overlay) if gi.material_overlay != null else ""
	if gi is MeshInstance3D:
		var mi := gi as MeshInstance3D
		if mi.mesh == null:
			return ""
		var k := "MI" + ov
		for i in mi.mesh.get_surface_count():
			k += "|" + _mat_key(mi.get_active_material(i)) + "/" + _fmt(mi.mesh, i)
		return k
	if gi is MultiMeshInstance3D:
		var mm := (gi as MultiMeshInstance3D).multimesh
		if mm == null or mm.mesh == null:
			return ""
		var k := "MM" + str(mm.transform_format) + str(mm.use_colors) + str(mm.use_custom_data) + ov
		for i in mm.mesh.get_surface_count():
			var m: Material = gi.material_override if gi.material_override != null else mm.mesh.surface_get_material(i)
			k += "|" + _mat_key(m) + "/" + _fmt(mm.mesh, i)
		return k
	if gi is Label3D or gi is Sprite3D:
		var sb := gi as SpriteBase3D
		return "SB" + gi.get_class() + str(sb.billboard) + str(sb.alpha_cut) + str(sb.shaded) + str(sb.double_sided) \
			+ str(sb.no_depth_test) + _mat_key(gi.material_override) + ov
	if gi is GPUParticles3D:
		var p := gi as GPUParticles3D
		var k := "P" + _mat_key(p.process_material) + ov
		for i in p.draw_passes:
			var dm := p.get_draw_pass_mesh(i)
			if dm != null:
				for j in dm.get_surface_count():
					k += "|" + _mat_key(dm.surface_get_material(j)) + "/" + _fmt(dm, j)
		return k
	return ""

## For the log: the node (and its parent) and the shaders it is drawn with.
static func describe(gi: GeometryInstance3D) -> String:
	var mats: Array = []
	if gi.material_override != null:
		mats.append(gi.material_override)
	elif gi is MeshInstance3D and (gi as MeshInstance3D).mesh != null:
		for i in (gi as MeshInstance3D).mesh.get_surface_count():
			mats.append((gi as MeshInstance3D).get_active_material(i))
	elif gi is MultiMeshInstance3D and (gi as MultiMeshInstance3D).multimesh != null and (gi as MultiMeshInstance3D).multimesh.mesh != null:
		var m := (gi as MultiMeshInstance3D).multimesh.mesh
		for i in m.get_surface_count():
			mats.append(m.surface_get_material(i))
	var names := PackedStringArray()
	for m in mats:
		if m is ShaderMaterial and (m as ShaderMaterial).shader != null:
			names.append((m as ShaderMaterial).shader.resource_path.get_file())
		elif m != null:
			names.append((m as Material).get_class())
	var par: String = str(gi.get_parent().name) if gi.get_parent() != null else ""
	return "%s/%s %s [%s]" % [par, gi.name, gi.get_class(), ", ".join(names)]

## Draws these things once, in front of `cam`, on LAYER (the caller restricts the camera to it).
func show(cam: Camera3D, items: Array) -> void:
	if _holder == null or not is_instance_valid(_holder):
		_holder = Node3D.new()
		_holder.name = "ShaderWarm"
		cam.add_child(_holder)
		_holder.position = Vector3(0.0, 0.0, -4.0)
	for i in items.size():
		var src: GeometryInstance3D = items[i]
		if not is_instance_valid(src):
			continue
		var c := _copy(src)
		if c == null:
			continue
		c.layers = LAYER
		c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		c.visibility_range_begin = 0.0
		c.visibility_range_end = 0.0
		c.extra_cull_margin = 16384.0          # never culled, whatever its shader does to the vertices
		_holder.add_child(c)
		# shrunk to fit ~1 m, spread a little so each is on screen
		var ab := c.get_aabb()
		var sc := 1.0 / maxf(0.001, maxf(ab.size.x, maxf(ab.size.y, ab.size.z)))
		c.scale = Vector3.ONE * sc
		c.position = Vector3((i % 4) * 0.6 - 0.9, ((i >> 2) % 3) * 0.6 - 0.6, 0.0) - ab.get_center() * sc
		_live.append(c)

## Frees what `show` put up (after the frame that drew it).
func clear() -> void:
	for c in _live:
		if is_instance_valid(c):
			c.queue_free()
	_live.clear()

func free_all() -> void:
	clear()
	if _holder != null and is_instance_valid(_holder):
		_holder.queue_free()
	_holder = null

static func _copy(src: GeometryInstance3D) -> GeometryInstance3D:
	var c: GeometryInstance3D
	if src is MeshInstance3D:
		var mi := src as MeshInstance3D
		var m := MeshInstance3D.new()
		m.mesh = mi.mesh
		for i in mi.get_surface_override_material_count():
			m.set_surface_override_material(i, mi.get_surface_override_material(i))
		c = m
	elif src is MultiMeshInstance3D:
		var smm := (src as MultiMeshInstance3D).multimesh
		var mm := MultiMesh.new()
		mm.transform_format = smm.transform_format
		mm.use_colors = smm.use_colors
		mm.use_custom_data = smm.use_custom_data
		mm.mesh = smm.mesh
		mm.instance_count = 1
		if mm.transform_format == MultiMesh.TRANSFORM_3D:
			mm.set_instance_transform(0, Transform3D.IDENTITY)
		else:
			mm.set_instance_transform_2d(0, Transform2D.IDENTITY)
		if mm.use_colors:
			mm.set_instance_color(0, Color(1, 1, 1, 1))
		if mm.use_custom_data:
			mm.set_instance_custom_data(0, Color(0, 0, 0, 0))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		c = mmi
	elif src is SpriteBase3D or src is GPUParticles3D:
		c = src.duplicate(0) as GeometryInstance3D
		if c == null:
			return null
		for ch in c.get_children():
			ch.free()
		if c is GPUParticles3D:
			(c as GPUParticles3D).emitting = true
			(c as GPUParticles3D).visibility_aabb = AABB(Vector3(-50, -50, -50), Vector3(100, 100, 100))
	else:
		return null
	c.material_override = src.material_override
	c.material_overlay = src.material_overlay
	c.transparency = src.transparency
	return c
