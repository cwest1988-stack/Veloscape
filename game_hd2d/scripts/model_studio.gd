extends Node3D
## Model studio (test tool): draws any glTF / GLB / FBX model from four fixed views (front, side,
## top and a 3/4 view) on a metric grid into one contact sheet, and prints its size and triangle
## count. Models are shown as stored (their own units and orientation, +Y up), moved so the base
## sits on y = 0 and the middle is over the origin. Use it to see a new asset's scale, which way it
## faces and where it touches the ground before deciding how the game should place it.
##
##     python tools/model_shots.py --out <dir> <model file or folder> [...] [--tile 640]
## (raw: godot --path game -- --model-shots=<existing dir> "--models=<path>;<path>;..." --model-tile=640)
##
## Output: <dir>/<name>.png (name = the file's folder for Meshy exports, else the file name) and a
## line per model in the log: "MODEL <name>: size x y z, tris, surfaces, textures".
## Views: front = seen from -Z (looking along +Z), side = seen from +X, top = seen from above with
## -Z at the top of the picture. Grid lines every 0.1 and 0.5 units; the dark line is y = 0.

const GRID_SHADER := "
shader_type spatial;
render_mode unshaded, cull_disabled;
uniform vec3 bg : source_color = vec3(0.60, 0.64, 0.70);
uniform float unit = 0.1;
varying vec3 wp;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec3 n = abs(normalize(cross(dFdx(wp), dFdy(wp))));
	vec2 p = n.x > 0.9 ? wp.zy : (n.y > 0.9 ? wp.xz : wp.xy);
	vec2 fw = max(fwidth(p), vec2(1e-6));
	vec2 g1 = abs(fract(p / unit + 0.5) - 0.5) * unit / fw;
	vec2 g5 = abs(fract(p / (unit * 5.0) + 0.5) - 0.5) * unit * 5.0 / fw;
	float l1 = 1.0 - clamp(min(g1.x, g1.y), 0.0, 1.0);
	float l5 = 1.0 - clamp(min(g5.x, g5.y) - 0.4, 0.0, 1.0);
	vec3 c = mix(bg, bg * 0.9, l1);
	c = mix(c, bg * 0.72, l5);
	if (n.y < 0.5) {
		float gy = abs(wp.y) / max(fwidth(wp.y), 1e-6);
		c = mix(c, vec3(0.08, 0.08, 0.1), 1.0 - clamp(gy - 1.0, 0.0, 1.0));
	}
	ALBEDO = c;
}
"

var args := {}
var out_dir := ""
var tile := 640
var _stage: Node3D
var _vps: Array = []

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	out_dir = str(args.get("model-shots", ""))
	tile = clampi(int(args.get("model-tile", "640")), 240, 1600)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.60, 0.64, 0.70)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.78, 0.8, 0.84)
	e.ambient_light_energy = 0.8
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.environment = e
	add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-50, 35, 0)
	add_child(key)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-25, -150, 0)
	fill.light_energy = 0.45
	add_child(fill)
	_run.call_deferred()

static func _find_model(path: String) -> String:
	if DirAccess.dir_exists_absolute(path):
		var d := DirAccess.open(path)
		for f in d.get_files():
			if f.get_extension().to_lower() in ["glb", "gltf", "fbx"]:
				return path.path_join(f)
		return ""
	return path

func _run() -> void:
	if out_dir == "" or not DirAccess.dir_exists_absolute(out_dir):
		push_error("model studio: --model-shots=<dir> must be an existing folder")
		get_tree().quit(1)
		return
	var count := 0
	for raw in str(args.get("models", "")).split(";", false):
		var path := _find_model(str(raw).strip_edges().replace("\\", "/").trim_suffix("/"))
		if path == "" or not FileAccess.file_exists(path):
			print("MODEL not found: ", raw)
			continue
		var fbx := path.get_extension().to_lower() == "fbx"
		var doc: GLTFDocument = FBXDocument.new() if fbx else GLTFDocument.new()
		var state: GLTFState = FBXState.new() if fbx else GLTFState.new()
		state.base_path = path.get_base_dir()
		# (flag 64, as the game: no mesh compression, so the HD-2D kit's UV2 keeps its floats)
		if doc.append_from_file(path, state, CustomModels.GLTF_FLAGS) != OK:
			print("MODEL could not be read: ", path)
			continue
		var scene := doc.generate_scene(state)
		var mesh := CustomModels._merge(scene)
		scene.free()
		if mesh != null:
			CustomModels._attach_texture(mesh, path)   # <model>.png beside it, as the game does
		if mesh == null or mesh.get_surface_count() == 0:
			print("MODEL has no mesh: ", path)
			continue
		var mname := path.get_file().get_basename()
		if mname.to_lower() in ["meshy_ai_model", "model", "scene"]:
			mname = path.get_base_dir().get_file()
		if mname.begins_with("veg_"):
			# Seasonal vegetation kit: the season shader at VELOSCAPE_SEASON (0..4, default summer).
			var se := OS.get_environment("VELOSCAPE_SEASON")
			RenderingServer.global_shader_parameter_set("season", float(se) if se != "" else 1.5)
			for si in mesh.get_surface_count():
				mesh.surface_set_material(si, CustomModels._season_material(true))
		if mname.begins_with("kit_"):
			# House-kit model: the game's kit material with one finish (VELOSCAPE_KIT_FINISH =
			# "wall,roof,door,secondary", default red brick, red tile, blue door, cream render).
			var fin := OS.get_environment("VELOSCAPE_KIT_FINISH")
			var parts := (fin if fin != "" else "0,0,1,3").split(",")
			var km := CustomModels._kit_material().duplicate() as ShaderMaterial
			km.set_shader_parameter("fixed_finish", Vector4(1.0, (float(parts[0]) + 0.5) / 16.0,
				(float(parts[1]) + 0.5) / 16.0, (float(parts[2]) * 16.0 + float(parts[3]) + 0.5) / 256.0))
			for si in mesh.get_surface_count():
				mesh.surface_set_material(si, km)
		var aabb := mesh.get_aabb()
		var tex := []
		var alpha := false
		for i in mesh.get_surface_count():
			var bm := mesh.surface_get_material(i) as BaseMaterial3D
			if bm != null:
				if bm.albedo_texture:
					tex.append("%dx%d" % [bm.albedo_texture.get_width(), bm.albedo_texture.get_height()])
				alpha = alpha or bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
		var info := "size %.3f x %.3f x %.3f (x y z), min %s, %d tris, %d surfaces, textures %s%s" % [
			aabb.size.x, aabb.size.y, aabb.size.z, str(aabb.position.snappedf(0.001)), CustomModels._tris(mesh),
			mesh.get_surface_count(), ",".join(tex), ", cut-out" if alpha else ""]
		print("MODEL %s: %s" % [mname, info])
		_build_stage(mesh, aabb, mname, info)
		await get_tree().process_frame
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var sheet := Image.create(tile * 2, tile * 2, false, Image.FORMAT_RGBA8)
		for i in _vps.size():
			var img: Image = (_vps[i] as SubViewport).get_texture().get_image()
			img.convert(Image.FORMAT_RGBA8)
			sheet.blit_rect(img, Rect2i(0, 0, tile, tile), Vector2i((i % 2) * tile, (i / 2) * tile))
		sheet.save_png(out_dir.path_join(mname + ".png"))
		count += 1
	print("MODEL STUDIO DONE: %d sheets in %s" % [count, out_dir])
	get_tree().quit()

func _build_stage(mesh: ArrayMesh, aabb: AABB, mname: String, info: String) -> void:
	if _stage != null:
		_stage.queue_free()
	for v in _vps:
		(v as Node).queue_free()
	_vps.clear()
	_stage = Node3D.new()
	add_child(_stage)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var c := aabb.get_center()
	mi.position = Vector3(-c.x, -aabb.position.y, -c.z)
	_stage.add_child(mi)
	var big := maxf(maxf(aabb.size.x, aabb.size.y), aabb.size.z)
	var unit := 0.1
	if big > 8.0:
		unit = 1.0
	elif big < 0.4:
		unit = 0.01
	var sh := Shader.new()
	sh.code = GRID_SHADER
	var gm := ShaderMaterial.new()
	gm.shader = sh
	gm.set_shader_parameter("unit", unit)
	var mid := Vector3(0, aabb.size.y * 0.5, 0)
	var house := mname.begins_with("kit_")    # house kit: street front (+Z) and two close 3/4 views
	var defs := [
		[Vector3(0, mid.y, big * (-1.5 if house else 1.5)), Vector3(90, 0, 0), 1 << 10],      # behind for the front view
		[Vector3(-big * 1.5, mid.y, 0), Vector3(0, 0, 90), 1 << 11],     # behind for the side view
		[Vector3(0, -0.0005 * big, 0), Vector3(0, 0, 0), 1 << 12],       # ground
	]
	for d in defs:
		var bd := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(big * 8.0, big * 8.0)
		bd.mesh = pm
		bd.material_override = gm
		bd.position = d[0]
		bd.rotation_degrees = d[1]
		bd.layers = d[2]
		bd.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_stage.add_child(bd)
	var size := big * 1.3
	var views := [
		["front (seen from -Z)", mid + Vector3(0, 0, -big * 4.0), Vector3.UP, 1 | (1 << 10), true],
		["side (seen from +X)", mid + Vector3(big * 4.0, 0, 0), Vector3.UP, 1 | (1 << 11), true],
		["top (-Z up the picture)", mid + Vector3(0, big * 4.0, 0), Vector3.FORWARD, 1 | (1 << 12), true],
		["3/4", mid + Vector3(big * 1.7, big * 1.0, -big * 2.1), Vector3.UP, 1 | (1 << 12), false],
	]
	if "--model-back" in OS.get_cmdline_user_args():   # the 3/4 view from the +Z side instead
		views[3] = ["3/4 from +Z", mid + Vector3(big * 1.7, big * 1.0, big * 2.1), Vector3.UP, 1 | (1 << 12), false]
	if house:
		views[0] = ["street front (seen from +Z)", mid + Vector3(0, 0, big * 4.0), Vector3.UP, 1 | (1 << 10), true]
		views[2] = ["close, front left", mid + Vector3(-big * 0.75, -big * 0.12, big * 1.05), Vector3.UP, 1 | (1 << 12), false]
		views[3] = ["close, front right", mid + Vector3(big * 0.75, -big * 0.05, big * 1.05), Vector3.UP, 1 | (1 << 12), false]
	for k in views.size():
		var v: Array = views[k]
		var vp := SubViewport.new()
		vp.size = Vector2i(tile, tile)
		vp.msaa_3d = Viewport.MSAA_4X
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		add_child(vp)
		var cam := Camera3D.new()
		vp.add_child(cam)
		cam.near = big * 0.02
		cam.far = big * 40.0
		cam.cull_mask = v[3]
		if v[4]:
			cam.projection = Camera3D.PROJECTION_ORTHOGONAL
			cam.size = size
		else:
			cam.fov = 36.0
		cam.look_at_from_position(v[1], mid, v[2])
		cam.current = true
		var cl := CanvasLayer.new()
		vp.add_child(cl)
		var lab := Label.new()
		lab.position = Vector2(8, 6)
		lab.add_theme_font_size_override("font_size", maxi(13, tile / 42))
		lab.add_theme_color_override("font_color", Color(0.05, 0.05, 0.08))
		lab.text = str(v[0]) + ("   %s\n%s\ngrid %s / %s units" % [mname, info, str(unit), str(unit * 5.0)] if k == 0 else "")
		lab.autowrap_mode = TextServer.AUTOWRAP_WORD
		lab.custom_minimum_size = Vector2(tile - 16, 0)
		cl.add_child(lab)
		_vps.append(vp)
